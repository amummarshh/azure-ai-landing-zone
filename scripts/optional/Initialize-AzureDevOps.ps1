<#
.SYNOPSIS
Sets up Azure DevOps to deploy a landing zone with Azure Pipelines (docs/11-azure-pipelines.md). Idempotent: run it
once, then again for each new deployment folder (it adds that deployment's variable group and environments).

  1. Project (created if missing)
  2. Azure service connection sc-ailz with workload identity federation (no secret), and the matching federated
     credential on the pipeline's app registration
  3. Checks that the pipeline's identity can deploy and assign roles in every subscription the configuration uses;
     with -GrantAccess, gives it Owner where it can't (you must be Owner there)
  4. Environments with approvals: ailz-shared (before the first deployment), one per landing zone environment (all
     but dev need approval) and ailz-teardown (before any deletion)
  5. Variable group ailz-<deployment> with the values of deployments/<deployment>/landing-zone.env (the jumpbox
     password as a secret)
  6. Optional: a Managed DevOps Pool in your network (-PoolSubnetId); otherwise the pipelines use Microsoft-hosted agents
  7. The pipelines ailz-deploy, ailz-teardown and ailz-pull-request from your GitHub repository (with -GitHubToken;
     otherwise it prints the steps to create them in the portal), and their permissions

Requirements: you are an administrator of the Azure DevOps organization, the organization is connected to your
Microsoft Entra tenant, and you are signed in with az login to that tenant. Create the pipeline's app registration
first (az ad app create --display-name ailz-pipeline; az ad sp create --id <appId>). Its service principal needs Owner,
or Contributor plus Role Based Access Control Administrator, on every subscription of the landing zone: -GrantAccess
gives it Owner for you.

.EXAMPLE
./scripts/optional/Initialize-AzureDevOps.ps1 -Config contoso -OrganizationUrl https://dev.azure.com/contoso `
  -GitHubRepository contoso/azure-ai-landing-zone -PipelineClientId 00000000-0000-0000-0000-000000000000
#>
param(
    # The deployment (deployments/<name>/): its landing-zone.yaml names the subscriptions and environments, its
    # landing-zone.env holds the values for the variable group.
    [string]$Config = '',
    [Parameter(Mandatory)][string]$OrganizationUrl,
    # <owner>/<repository> on GitHub: your private copy, where deployments/<name>/landing-zone.yaml is committed.
    [Parameter(Mandatory)][string]$GitHubRepository,
    # Application (client) ID of the pipeline's app registration.
    [Parameter(Mandatory)][string]$PipelineClientId,
    [string]$ProjectName = 'ai-landing-zone',
    [string]$ServiceConnectionName = 'sc-ailz',
    [string]$Branch = 'main',
    # Who approves (user principal name). Default: you.
    [string]$Approver,
    # Environments that deploy without approval.
    [string[]]$NoApproval = @('dev'),
    # Resource ID of a subnet delegated to Microsoft.DevOpsInfrastructure/pools: creates a Managed DevOps Pool there.
    [string]$PoolSubnetId,
    [string]$PoolName = 'mdp-ailz',
    # Give the pipeline's identity Owner on every subscription of the configuration where it lacks access.
    [switch]$GrantAccess,
    [securestring]$JumpboxAdminPassword,
    # A GitHub personal access token (repo, admin:repo_hook) to create the GitHub connection and the pipelines.
    [securestring]$GitHubToken
)
. "$PSScriptRoot/../common.ps1"
. "$PSScriptRoot/../lib/Config.ps1"
$Config = Resolve-LandingZoneConfigPath $Config

$deployment = Get-DeploymentLabel $Config
if ($deployment -eq $Config) { throw 'Use a deployment folder (deployments/<name>/landing-zone.yaml): the variable group is named after it.' }
$plan = Get-LandingZonePlan -Path $Config
$missing = @(Get-MissingEnvVars)
if ($missing.Count) { throw "These values are not set in $(Get-EnvFilePath $Config): $($missing -join ', '). The variable group needs them." }

$OrganizationUrl = $OrganizationUrl.TrimEnd('/')
$adoResource = '499b84ac-1321-427f-aa17-267ca6975798'
$tenantId = Invoke-AzCli account show --query tenantId
$variableGroupName = "ailz-$deployment"
$envNames = @($plan.environments | ForEach-Object { $_.name })
$adoEnvironments = @('ailz-shared') + $envNames + @('ailz-teardown')

# Invoke-RestMethod, not az rest: on Windows az is a batch file, and cmd.exe cuts an unquoted URL at its first '&'.
$adoToken = $null
function Invoke-Ado {
    param([string]$Method = 'get', [Parameter(Mandatory)][string]$Path, [object]$Body, [string]$ApiVersion = '7.1', [string]$BaseUrl = $OrganizationUrl)
    if (-not $script:adoToken) { $script:adoToken = Invoke-AzCli account get-access-token --resource $adoResource --query accessToken }
    $sep = if ($Path.Contains('?')) { '&' } else { '?' }
    $request = @{
        Method  = $Method
        Uri     = "$BaseUrl/$Path$($sep)api-version=$ApiVersion"
        Headers = @{ Authorization = "Bearer $script:adoToken"; Accept = 'application/json'; 'X-TFS-FedAuthRedirect' = 'Suppress' }
    }
    if ($null -ne $Body) {
        $request.Body = $Body | ConvertTo-Json -Depth 20
        $request.ContentType = 'application/json; charset=utf-8'
    }
    try { $response = Invoke-RestMethod @request }
    catch {
        $detail = if ($_.ErrorDetails) { $_.ErrorDetails.Message } else { $_.Exception.Message }
        throw "Azure DevOps $($Method.ToUpper()) $($request.Uri) failed: $detail"
    }
    # A sign-in page instead of JSON: this account can't use the organization.
    if ($response -is [string] -and $response -match '<html') {
        throw "$OrganizationUrl didn't accept your Azure sign-in. Run az login with an account that is an administrator of the organization."
    }
    return $response
}

Write-Step "Deployment $deployment"
Write-Ok "Workload $($plan.workload); environments: $($envNames -join ', ')"

Write-Step 'Azure DevOps CLI'
if (-not (Invoke-AzCli extension show --name azure-devops -AllowFailure)) { Invoke-AzCli extension add --name azure-devops | Out-Null }
& az devops configure --defaults organization=$OrganizationUrl project=$ProjectName *> $null
Write-Ok $OrganizationUrl

Write-Step "Project $ProjectName"
try { $project = Invoke-Ado -Path "_apis/projects/$ProjectName" } catch { $project = $null }
if (-not $project) {
    $project = Invoke-AzCli devops project create --name $ProjectName --visibility private --description 'Azure AI Landing Zone with AI Gateway'
}
Write-Ok "Project ID $($project.id)"

Write-Step "Service connection $ServiceConnectionName (workload identity federation, no secret)"
# Its default subscription is the first environment's; the scripts name every subscription explicitly.
$defaultSub = @($plan.environments)[0].subscriptionId
$endpoint = (Invoke-Ado -Path "$ProjectName/_apis/serviceendpoint/endpoints?endpointNames=$ServiceConnectionName").value | Select-Object -First 1
if (-not $endpoint) {
    $subName = Invoke-AzCli account show --subscription $defaultSub --query name
    $endpoint = Invoke-Ado -Method post -Path '_apis/serviceendpoint/endpoints' -Body @{
        name                             = $ServiceConnectionName
        type                             = 'AzureRM'
        url                              = 'https://management.azure.com/'
        isShared                         = $false
        isReady                          = $true
        data                             = @{ subscriptionId = $defaultSub; subscriptionName = $subName; environment = 'AzureCloud'; scopeLevel = 'Subscription'; creationMode = 'Manual' }
        authorization                    = @{ scheme = 'WorkloadIdentityFederation'; parameters = @{ tenantid = $tenantId; serviceprincipalid = $PipelineClientId } }
        serviceEndpointProjectReferences = @(@{ projectReference = @{ id = $project.id; name = $ProjectName }; name = $ServiceConnectionName })
    }
}
$issuer = $endpoint.authorization.parameters.workloadIdentityFederationIssuer
$subject = $endpoint.authorization.parameters.workloadIdentityFederationSubject
$existingCred = Invoke-AzCli ad app federated-credential list --id $PipelineClientId --query "[?subject=='$subject'] | [0]"
if (-not $existingCred) {
    $file = New-TemporaryFile
    @{ name = "ado-$ProjectName-$ServiceConnectionName"; issuer = $issuer; subject = $subject; audiences = @('api://AzureADTokenExchange') } |
        ConvertTo-Json | Set-Content $file -Encoding utf8
    try { Invoke-AzCli ad app federated-credential create --id $PipelineClientId --parameters "@$file" | Out-Null } finally { Remove-Item $file }
}
Write-Ok "Federated credential on the pipeline's app (subject $subject)"

Write-Step "The pipeline's access to the subscriptions"
$spId = Invoke-AzCli ad sp show --id $PipelineClientId --query id
$subs = @(@($plan.hub.subscriptionId, $plan.gateway.subscriptionId, $plan.monitoring.subscriptionId) + @($plan.environments | ForEach-Object { $_.subscriptionId }) |
    Where-Object { $_ } | Select-Object -Unique)
$accessProblems = 0
foreach ($s in $subs) {
    $roles = @(Invoke-AzCli role assignment list --assignee $spId --scope "/subscriptions/$s" --include-inherited --query '[].roleDefinitionName' -AllowFailure)
    $canDeploy = $roles -contains 'Owner' -or $roles -contains 'Contributor'
    $canAssign = $roles -contains 'Owner' -or $roles -contains 'Role Based Access Control Administrator' -or $roles -contains 'User Access Administrator'
    if ($canDeploy -and $canAssign) { Write-Ok "$s : $($roles -join ', ')" }
    elseif ($GrantAccess) {
        # By object ID and principal type: a service principal created a minute ago may not be visible to Graph lookups yet.
        Invoke-AzCli role assignment create --assignee-object-id $spId --assignee-principal-type ServicePrincipal --role Owner --scope "/subscriptions/$s" | Out-Null
        Write-Ok "$s : Owner (granted now)"
    }
    else {
        $accessProblems++
        Write-Warn "$s : the pipeline can't $(if (-not $canDeploy) { 'deploy' } else { 'assign roles' }) here ($(if ($roles) { $roles -join ', ' } else { 'no roles' })). Run this script again with -GrantAccess (you must be Owner there), or ask an Owner to run:"
        Write-Host "      az role assignment create --assignee-object-id $spId --assignee-principal-type ServicePrincipal --role Owner --scope /subscriptions/$s"
    }
}

Write-Step 'Environments and approvals'
$me = Invoke-AzCli ad signed-in-user show
$approverUpn = if ($Approver) { $Approver } else { $me.userPrincipalName }
# Organization identities live on the vssps host.
$vsspsUrl = $OrganizationUrl -replace 'https://dev.azure.com/', 'https://vssps.dev.azure.com/'
$identity = (Invoke-Ado -BaseUrl $vsspsUrl -Path "_apis/identities?searchFilter=General&filterValue=$([uri]::EscapeDataString($approverUpn))").value | Select-Object -First 1
if (-not $identity) { throw "$approverUpn isn't a member of $OrganizationUrl. Add them, or pass -Approver." }
$environmentIds = @{}
foreach ($envName in $adoEnvironments) {
    $adoEnvironment = (Invoke-Ado -Path "$ProjectName/_apis/distributedtask/environments?name=$envName").value | Select-Object -First 1
    if (-not $adoEnvironment) { $adoEnvironment = Invoke-Ado -Method post -Path "$ProjectName/_apis/distributedtask/environments" -Body @{ name = $envName; description = "AI landing zone: $envName" } }
    $environmentIds[$envName] = $adoEnvironment.id
    if ($envName -in $NoApproval) { Write-Ok "$envName (no approval)"; continue }
    $checks = Invoke-Ado -Path "$ProjectName/_apis/pipelines/checks/configurations?resourceType=environment&resourceId=$($adoEnvironment.id)" -ApiVersion '7.1-preview.1'
    if (-not ($checks.value | Where-Object { $_.type.name -eq 'Approval' })) {
        $instructions = switch ($envName) {
            'ailz-shared' { 'Read the what-if of the Preview stage before approving.' }
            'ailz-teardown' { 'Read the list of the Check stage: approving deletes it.' }
            default { "Read the results of the earlier environments before approving $envName." }
        }
        Invoke-Ado -Method post -Path "$ProjectName/_apis/pipelines/checks/configurations" -ApiVersion '7.1-preview.1' -Body @{
            type     = @{ id = '8C6F20A7-A545-4486-9777-F762FAFE0D4D'; name = 'Approval' }
            settings = @{
                approvers = @(@{ id = $identity.id; displayName = $identity.providerDisplayName }); executionOrder = 'anyOrder'; minRequiredApprovers = 1
                instructions = $instructions; blockedApprovers = @(); requesterCannotBeApprover = $false
            }
            resource = @{ type = 'environment'; id = "$($adoEnvironment.id)" }
            timeout  = 43200
        } | Out-Null
    }
    Write-Ok "$envName (approval by $approverUpn)"
}

Write-Step "Variable group $variableGroupName"
# The same names as the env file: Azure Pipelines gives non-secret variables to the scripts as environment variables,
# and landing-zone.yaml reads them as ${env:AILZ_...}. The secret one is mapped in pipelines/templates/run.yml.
$values = Read-EnvFile (Get-EnvFilePath $Config)
$needsJumpbox = [bool]($plan.environments | Where-Object { [bool](Get-Value $_.features 'jumpbox' $false) })
$password = $null
if ($JumpboxAdminPassword) { $password = [System.Net.NetworkCredential]::new('', $JumpboxAdminPassword).Password }
elseif ($values.ContainsKey('AILZ_JUMPBOX_PASSWORD')) { $password = $values['AILZ_JUMPBOX_PASSWORD'] }
elseif ($needsJumpbox) { $password = [System.Net.NetworkCredential]::new('', (Read-Host -AsSecureString 'Jumpbox administrator password (12+ chars, upper, lower, digit, symbol)')).Password }
if ($password) {
    # Azure's rule for a VM administrator password: 12 to 123 characters, three of the four kinds.
    $kinds = @('[a-z]', '[A-Z]', '[0-9]', '[^a-zA-Z0-9]' | Where-Object { $password -cmatch $_ }).Count
    if ($password.Length -lt 12 -or $password.Length -gt 123 -or $kinds -lt 3) {
        throw 'Azure would refuse this jumpbox password: use 12 to 123 characters with at least three of lower case, upper case, digit, symbol. Run this script again.'
    }
}
# AILZ_DEPLOYMENT keeps the group from being empty when the configuration has no env file (the wizard writes the IDs
# into landing-zone.yaml).
$variables = @{ AILZ_DEPLOYMENT = @{ value = $deployment } }
foreach ($k in $values.Keys) { if ($k -ne 'AILZ_JUMPBOX_PASSWORD') { $variables[$k] = @{ value = $values[$k] } } }
if ($password) { $variables['AILZ_JUMPBOX_PASSWORD'] = @{ value = $password; isSecret = $true } }
$vgBody = @{
    name                           = $variableGroupName
    type                           = 'Vsts'
    description                    = "Values of deployments/$deployment/landing-zone.env"
    variables                      = $variables
    variableGroupProjectReferences = @(@{ name = $variableGroupName; projectReference = @{ id = $project.id; name = $ProjectName } })
}
$vg = (Invoke-Ado -Path "$ProjectName/_apis/distributedtask/variablegroups?groupName=$variableGroupName").value | Select-Object -First 1
if ($vg) { $vg = Invoke-Ado -Method put -Path "_apis/distributedtask/variablegroups/$($vg.id)" -Body $vgBody }
else { $vg = Invoke-Ado -Method post -Path '_apis/distributedtask/variablegroups' -Body $vgBody }
$password = $null
Write-Ok "$($variables.Count) values$(if ($variables.ContainsKey('AILZ_JUMPBOX_PASSWORD')) { ' (AILZ_JUMPBOX_PASSWORD is secret)' })"

$queue = $null
if ($PoolSubnetId) {
    Write-Step "Managed DevOps Pool $PoolName"
    $devOpsInfraSp = Invoke-AzCli ad sp show --id '31687f79-5e43-4c1e-8c63-d9f4bff5cf8b' --query id
    $subnet = Invoke-AzCli network vnet subnet show --ids $PoolSubnetId -AllowFailure
    if (-not $subnet) { throw "Agent subnet not found: $PoolSubnetId" }
    if (-not ($subnet.delegations | Where-Object { $_.serviceName -eq 'Microsoft.DevOpsInfrastructure/pools' })) {
        throw "Subnet $($subnet.name) must be delegated to Microsoft.DevOpsInfrastructure/pools."
    }
    # Long option names only: Invoke-AzCli is an advanced function, so PowerShell would take a short option such as -p
    # as one of its own common parameters instead of passing it to az.
    Invoke-AzCli deployment group create --subscription $PoolSubnetId.Split('/')[2] --resource-group $PoolSubnetId.Split('/')[4] --name devops-pool `
        --template-file (Resolve-Path "$PSScriptRoot/../../bootstrap/devops-pool.bicep") `
        --parameters organizationUrl=$OrganizationUrl poolName=$PoolName subnetId=$PoolSubnetId devOpsInfrastructurePrincipalId=$devOpsInfraSp `
        "projectNames=[`"$ProjectName`"]" | Out-Null
    $queue = Wait-Until -Description "agent pool $PoolName in $ProjectName" -TimeoutSeconds 600 -Condition {
        (Invoke-Ado -Path "$ProjectName/_apis/distributedtask/queues?queueName=$PoolName").value | Select-Object -First 1
    }
    Write-Ok "Agent pool ${PoolName}: in the run form, set Agent pool to $PoolName"
}

Write-Step 'Pipelines'
$definitions = [ordered]@{ 'ailz-deploy' = 'pipelines/azure-pipelines.yml'; 'ailz-teardown' = 'pipelines/teardown.yml'; 'ailz-pull-request' = 'pipelines/pull-request.yml' }
$existing = @((Invoke-Ado -Path "$ProjectName/_apis/pipelines").value)
$ghEndpoint = $null
$created = @{}
foreach ($name in $definitions.Keys) {
    $p = $existing | Where-Object { $_.name -eq $name } | Select-Object -First 1
    if (-not $p -and $GitHubToken) {
        if (-not $ghEndpoint) {
            $ghEndpoint = (Invoke-Ado -Path "$ProjectName/_apis/serviceendpoint/endpoints?endpointNames=github").value | Select-Object -First 1
            if (-not $ghEndpoint) {
                $env:AZURE_DEVOPS_EXT_GITHUB_PAT = [System.Net.NetworkCredential]::new('', $GitHubToken).Password
                try { $ghEndpoint = Invoke-AzCli devops service-endpoint github create --name github --github-url "https://github.com/$GitHubRepository" }
                finally { Remove-Item Env:AZURE_DEVOPS_EXT_GITHUB_PAT }
                Invoke-AzCli devops service-endpoint update --id $ghEndpoint.id --enable-for-all false | Out-Null
            }
        }
        $p = Invoke-AzCli pipelines create --name $name --repository $GitHubRepository --repository-type github `
            --branch $Branch --yml-path $definitions[$name] --service-connection $ghEndpoint.id --skip-first-run true
    }
    if ($p) { $created[$name] = $p; Write-Ok "$name (id $($p.id)): $($definitions[$name])" }
    else { Write-Warn "$name not created yet: Pipelines > New pipeline > GitHub > $GitHubRepository > Existing Azure Pipelines YAML file > /$($definitions[$name]). Save it (don't run), name it $name, then run this script again." }
}

if ($created.Count) {
    Write-Step 'Pipeline permissions'
    $resources = @(@{ type = 'endpoint'; id = $endpoint.id }, @{ type = 'variablegroup'; id = "$($vg.id)" }) +
        @($adoEnvironments | ForEach-Object { @{ type = 'environment'; id = "$($environmentIds[$_])" } })
    if ($queue) { $resources += @{ type = 'queue'; id = "$($queue.id)" } }
    $ids = @($created.Keys | Where-Object { $_ -ne 'ailz-pull-request' } | ForEach-Object { @{ id = $created[$_].id; authorized = $true } })
    foreach ($r in $resources) {
        Invoke-Ado -Method patch -Path "$ProjectName/_apis/pipelines/pipelinePermissions/$($r.type)/$($r.id)" -ApiVersion '7.1-preview.1' `
            -Body @{ pipelines = $ids } | Out-Null
    }
    if ($ghEndpoint) {
        Invoke-Ado -Method patch -Path "$ProjectName/_apis/pipelines/pipelinePermissions/endpoint/$($ghEndpoint.id)" -ApiVersion '7.1-preview.1' `
            -Body @{ pipelines = @($created.Values | ForEach-Object { @{ id = $_.id; authorized = $true } }) } | Out-Null
    }
    Write-Ok "ailz-deploy and ailz-teardown may use the service connection, the variable group $variableGroupName and the environments"
}

Write-Host ''
if ($accessProblems) { Write-Warn "The pipeline can't deploy to $accessProblems subscription(s) yet: give it the roles above before you run it." }
Write-Host "Azure DevOps is ready: $OrganizationUrl/$ProjectName" -ForegroundColor Green
Write-Host "Next: commit deployments/$deployment/landing-zone.yaml (git add -f; never the .env) and push it to $GitHubRepository," -ForegroundColor Green
Write-Host "then Pipelines > ailz-deploy > Run pipeline, Deployment: $deployment." -ForegroundColor Green
