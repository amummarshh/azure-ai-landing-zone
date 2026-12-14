<#
.SYNOPSIS
Sets up Azure DevOps for the optional landing zone pipeline (pipelines/azure-pipelines.yml). Idempotent. Run it once
per pipeline environment: -EnvironmentName dev, then -EnvironmentName prod.
  1. Project (created if missing)
  2. Azure Resource Manager service connection sc-ailz-<env> with workload identity federation (no secrets), and the
     matching federated credential on the pipeline app registration
  3. Environments dev and prod; prod requires your approval
  4. Variable group ailz-<env> with the AILZ_* values deployments/contoso/landing-zone.yaml reads (the same names as
     deployments/contoso/landing-zone.env), the jumpbox password as a secret
  5. Managed DevOps Pool in the subnet you give (bootstrap/devops-pool.bicep)
  6. GitHub service connection and the pipeline, when a GitHub token is given; otherwise prints the manual steps
  7. Authorizes the pipeline to use the connection, environments, variable group and pool

Requirements: you are an administrator of the Azure DevOps organization, the organization is connected to your
Microsoft Entra tenant, and you are signed in with az login to that tenant. The pipeline app registration's service
principal needs Owner (or Contributor plus Role Based Access Control Administrator) on every subscription in
deployments/contoso/landing-zone.yaml. The agent subnet must exist, delegated to Microsoft.DevOpsInfrastructure/pools.

.EXAMPLE
./scripts/optional/Initialize-AzureDevOps.ps1 -OrganizationUrl https://dev.azure.com/contoso `
  -GitHubRepository myuser/azure-ai-landing-zone -LandingZoneSubscriptionId <id> -ConnectivitySubscriptionId <id> `
  -PipelineClientId <app-id> -PoolSubnetId <subnet-id> -AlertEmail ops@contoso.com
#>
param(
    [Parameter(Mandatory)][string]$OrganizationUrl,
    [Parameter(Mandatory)][string]$GitHubRepository,
    # Subscription of the environments (AILZ_CORP_SUBSCRIPTION_ID); the service connection is scoped to it.
    [Parameter(Mandatory)][Alias('DevSubscriptionId')][string]$LandingZoneSubscriptionId,
    # Hub subscription (AILZ_HUB_SUBSCRIPTION_ID).
    [Parameter(Mandatory)][string]$ConnectivitySubscriptionId,
    [Parameter(Mandatory)][string]$PipelineClientId,
    # Resource ID of the agent subnet, delegated to Microsoft.DevOpsInfrastructure/pools.
    [Parameter(Mandatory)][string]$PoolSubnetId,
    [string]$ProjectName = 'ai-landing-zone',
    [string]$EnvironmentName = 'dev',
    [string]$PoolName = 'mdp-ailz',
    [securestring]$JumpboxAdminPassword,
    # AILZ_ALERT_EMAIL: alerts and budget notifications.
    [Alias('BudgetContactEmails')][string]$AlertEmail = '',
    # AILZ_OPERATOR_OBJECT_ID: the engineer who gets access to the environments. Default: you.
    [string]$OperatorObjectId,
    [securestring]$GitHubToken
)
. "$PSScriptRoot/../common.ps1"

$OrganizationUrl = $OrganizationUrl.TrimEnd('/')
$adoResource = '499b84ac-1321-427f-aa17-267ca6975798'
$tenantId = Invoke-AzCli account show --query tenantId
$serviceConnectionName = "sc-ailz-$EnvironmentName"
$variableGroupName = "ailz-$EnvironmentName"

function Invoke-Ado {
    param([string]$Method = 'get', [Parameter(Mandatory)][string]$Path, [object]$Body, [string]$ApiVersion = '7.1')
    $sep = if ($Path.Contains('?')) { '&' } else { '?' }
    $url = "$OrganizationUrl/$Path$($sep)api-version=$ApiVersion"
    $cmd = @('rest', '--method', $Method, '--url', $url, '--resource', $adoResource)
    if ($null -ne $Body) {
        $file = New-TemporaryFile
        $Body | ConvertTo-Json -Depth 20 | Set-Content -Path $file -Encoding utf8
        $cmd += @('--body', "@$file", '--headers', 'Content-Type=application/json')
    }
    try { return Invoke-AzCli @cmd } finally { if ($file) { Remove-Item $file -ErrorAction SilentlyContinue } }
}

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

Write-Step "Service connection $serviceConnectionName (workload identity federation)"
$endpoints = Invoke-Ado -Path "$ProjectName/_apis/serviceendpoint/endpoints?endpointNames=$serviceConnectionName"
$endpoint = $endpoints.value | Select-Object -First 1
if (-not $endpoint) {
    $subName = Invoke-AzCli account show --subscription $LandingZoneSubscriptionId --query name
    $endpoint = Invoke-Ado -Method post -Path '_apis/serviceendpoint/endpoints' -Body @{
        name                             = $serviceConnectionName
        type                             = 'AzureRM'
        url                              = 'https://management.azure.com/'
        isShared                         = $false
        isReady                          = $true
        data                             = @{
            subscriptionId   = $LandingZoneSubscriptionId
            subscriptionName = $subName
            environment      = 'AzureCloud'
            scopeLevel       = 'Subscription'
            creationMode     = 'Manual'
        }
        authorization                    = @{
            scheme     = 'WorkloadIdentityFederation'
            parameters = @{
                tenantid           = $tenantId
                serviceprincipalid = $PipelineClientId
            }
        }
        serviceEndpointProjectReferences = @(
            @{
                projectReference = @{ id = $project.id; name = $ProjectName }
                name             = $serviceConnectionName
            }
        )
    }
}
$issuer = $endpoint.authorization.parameters.workloadIdentityFederationIssuer
$subject = $endpoint.authorization.parameters.workloadIdentityFederationSubject
Write-Ok "Issuer $issuer"
Write-Ok "Subject $subject"

$credName = "ado-$ProjectName-$EnvironmentName"
$existingCred = Invoke-AzCli ad app federated-credential list --id $PipelineClientId --query "[?subject=='$subject'] | [0]"
if (-not $existingCred) {
    $file = New-TemporaryFile
    @{ name = $credName; issuer = $issuer; subject = $subject; audiences = @('api://AzureADTokenExchange') } |
        ConvertTo-Json | Set-Content $file -Encoding utf8
    Invoke-AzCli ad app federated-credential create --id $PipelineClientId --parameters "@$file" | Out-Null
    Remove-Item $file
}
Write-Ok "Federated credential $credName on the pipeline app"

Write-Step 'Environments'
$me = Invoke-AzCli ad signed-in-user show
$environmentIds = @{}
foreach ($envName in @('dev', 'prod')) {
    $list = Invoke-Ado -Path "$ProjectName/_apis/distributedtask/environments?name=$envName"
    $adoEnvironment = $list.value | Select-Object -First 1
    if (-not $adoEnvironment) { $adoEnvironment = Invoke-Ado -Method post -Path "$ProjectName/_apis/distributedtask/environments" -Body @{ name = $envName; description = "AI landing zone $envName" } }
    $environmentIds[$envName] = $adoEnvironment.id
    Write-Ok "$envName (id $($adoEnvironment.id))"
}
$identity = Invoke-Ado -Path "_apis/identities?searchFilter=General&filterValue=$($me.userPrincipalName)" -ApiVersion '7.1'
$identity = if ($identity.value) { $identity.value[0] } else { $null }
if (-not $identity) {
    # Organization identities live on the vssps host.
    $vsspsUrl = $OrganizationUrl -replace 'https://dev.azure.com/', 'https://vssps.dev.azure.com/'
    $identity = (Invoke-AzCli rest --method get --resource $adoResource --url "$vsspsUrl/_apis/identities?searchFilter=General&filterValue=$($me.userPrincipalName)&api-version=7.1").value[0]
}
$checks = Invoke-Ado -Path "$ProjectName/_apis/pipelines/checks/configurations?resourceType=environment&resourceId=$($environmentIds.prod)" -ApiVersion '7.1-preview.1'
if (-not ($checks.value | Where-Object { $_.type.name -eq 'Approval' })) {
    Invoke-Ado -Method post -Path "$ProjectName/_apis/pipelines/checks/configurations" -ApiVersion '7.1-preview.1' -Body @{
        type     = @{ id = '8C6F20A7-A545-4486-9777-F762FAFE0D4D'; name = 'Approval' }
        settings = @{
            approvers                 = @(@{ id = $identity.id; displayName = $identity.providerDisplayName })
            executionOrder            = 'anyOrder'
            minRequiredApprovers      = 1
            instructions              = 'Review the what-if output of the prod stage before approving.'
            blockedApprovers          = @()
            requesterCannotBeApprover = $false
        }
        resource = @{ type = 'environment'; id = "$($environmentIds.prod)" }
        timeout  = 43200
    } | Out-Null
}
Write-Ok "prod requires approval by $($me.userPrincipalName)"

Write-Step "Variable group $variableGroupName"
$groups = Invoke-Ado -Path "$ProjectName/_apis/distributedtask/variablegroups?groupName=$variableGroupName"
$vg = $groups.value | Select-Object -First 1
if (-not $JumpboxAdminPassword) { $JumpboxAdminPassword = Read-Host -AsSecureString 'Jumpbox administrator password (12+ chars, upper, lower, digit, symbol)' }
$plainPassword = [System.Net.NetworkCredential]::new('', $JumpboxAdminPassword).Password
# The same names as deployments/contoso/landing-zone.env: Azure Pipelines exposes non-secret variables to the scripts as
# environment variables, and deployments/contoso/landing-zone.yaml reads them as ${env:AILZ_...}. Secret variables are not exposed
# automatically, so the templates map AILZ_JUMPBOX_PASSWORD explicitly.
$variables = @{
    AILZ_TENANT_ID            = @{ value = $tenantId }
    AILZ_HUB_SUBSCRIPTION_ID  = @{ value = $ConnectivitySubscriptionId }
    AILZ_CORP_SUBSCRIPTION_ID = @{ value = $LandingZoneSubscriptionId }
    AILZ_OPERATOR_OBJECT_ID   = @{ value = $(if ($OperatorObjectId) { $OperatorObjectId } else { $me.id }) }
    AILZ_ALERT_EMAIL          = @{ value = $AlertEmail }
    AILZ_JUMPBOX_PASSWORD     = @{ value = $plainPassword; isSecret = $true }
}
$vgBody = @{
    name                           = $variableGroupName
    type                           = 'Vsts'
    variables                      = $variables
    variableGroupProjectReferences = @(@{ name = $variableGroupName; projectReference = @{ id = $project.id; name = $ProjectName } })
}
if ($vg) { $vg = Invoke-Ado -Method put -Path "_apis/distributedtask/variablegroups/$($vg.id)" -Body $vgBody }
else { $vg = Invoke-Ado -Method post -Path '_apis/distributedtask/variablegroups' -Body $vgBody }
$plainPassword = $null
Write-Ok "Variable group id $($vg.id) (AILZ_JUMPBOX_PASSWORD is secret)"

Write-Step "Managed DevOps Pool $PoolName"
$devOpsInfraSp = Invoke-AzCli ad sp show --id '31687f79-5e43-4c1e-8c63-d9f4bff5cf8b' --query id
$subnet = Invoke-AzCli network vnet subnet show --ids $PoolSubnetId -AllowFailure
if (-not $subnet) { throw "Agent subnet not found: $PoolSubnetId" }
if (-not ($subnet.delegations | Where-Object { $_.serviceName -eq 'Microsoft.DevOpsInfrastructure/pools' })) {
    throw "Subnet $($subnet.name) must be delegated to Microsoft.DevOpsInfrastructure/pools."
}
# Long option names only: Invoke-AzCli is an advanced function, so PowerShell would take a short option such as -p
# as one of its own common parameters (-PipelineVariable, -ProgressAction) instead of passing it to az.
Invoke-AzCli deployment group create --subscription $PoolSubnetId.Split('/')[2] --resource-group $PoolSubnetId.Split('/')[4] --name devops-pool `
    --template-file (Resolve-Path "$PSScriptRoot/../../bootstrap/devops-pool.bicep") `
    --parameters organizationUrl=$OrganizationUrl poolName=$PoolName subnetId=$PoolSubnetId devOpsInfrastructurePrincipalId=$devOpsInfraSp `
    "projectNames=[`"$ProjectName`"]" | Out-Null
$queue = Wait-Until -Description "agent pool $PoolName in $ProjectName" -TimeoutSeconds 600 -Condition {
    (Invoke-Ado -Path "$ProjectName/_apis/distributedtask/queues?queueName=$PoolName").value | Select-Object -First 1
}
Write-Ok "Agent queue id $($queue.id)"

Write-Step 'Pipeline'
$pipelineName = "ailz-$EnvironmentName"
$pipeline = (Invoke-Ado -Path "$ProjectName/_apis/pipelines").value | Where-Object { $_.name -eq $pipelineName } | Select-Object -First 1
if (-not $pipeline -and $GitHubToken) {
    $ghEndpoint = (Invoke-Ado -Path "$ProjectName/_apis/serviceendpoint/endpoints?endpointNames=github").value | Select-Object -First 1
    if (-not $ghEndpoint) {
        $env:AZURE_DEVOPS_EXT_GITHUB_PAT = [System.Net.NetworkCredential]::new('', $GitHubToken).Password
        $ghEndpoint = Invoke-AzCli devops service-endpoint github create --name github --github-url "https://github.com/$GitHubRepository"
        Remove-Item Env:AZURE_DEVOPS_EXT_GITHUB_PAT
    }
    Invoke-AzCli devops service-endpoint update --id $ghEndpoint.id --enable-for-all false | Out-Null
    $pipeline = Invoke-AzCli pipelines create --name $pipelineName --repository $GitHubRepository --repository-type github `
        --branch main --yml-path pipelines/azure-pipelines.yml --service-connection $ghEndpoint.id --skip-first-run true
}
if ($pipeline) {
    Write-Ok "Pipeline $pipelineName (id $($pipeline.id))"
    Write-Step 'Pipeline permissions'
    $resources = @(
        @{ type = 'endpoint'; id = $endpoint.id }
        @{ type = 'variablegroup'; id = "$($vg.id)" }
        @{ type = 'queue'; id = "$($queue.id)" }
        @{ type = 'environment'; id = "$($environmentIds.dev)" }
        @{ type = 'environment'; id = "$($environmentIds.prod)" }
    )
    foreach ($r in $resources) {
        Invoke-Ado -Method patch -Path "$ProjectName/_apis/pipelines/pipelinePermissions/$($r.type)/$($r.id)" -ApiVersion '7.1-preview.1' `
            -Body @{ pipelines = @(@{ id = $pipeline.id; authorized = $true }) } | Out-Null
        Write-Ok "$($r.type) $($r.id)"
    }
} else {
    Write-Warn 'No pipeline yet. Create it in Azure DevOps:'
    Write-Host "      Pipelines > New pipeline > GitHub > $GitHubRepository > Existing YAML > /pipelines/azure-pipelines.yml"
    Write-Host '      Name it ailz-dev, save, then run this script again to authorize it.'
}

Write-Host ''
Write-Host "Azure DevOps is ready: $OrganizationUrl/$ProjectName" -ForegroundColor Green
