<#
.SYNOPSIS
Deploys a Foundry hosted agent (agents/hosted-agent): a Microsoft Agent Framework agent that Foundry runs as a
container in the environment's agents project. Its model calls go to the AI Gateway alias (for example chat-prod) with
the agent's own Microsoft Entra identity.

  1. Lets the project pull from the environment's private registry (AcrPull; Container Registry Repository Reader on ABAC-mode registries)
  2. Builds the image into the private registry (opens it to the Azure build service for the build only; asks first)
  3. Creates the hosted agent (or a new version of it) and waits until it is active
  4. Gives the agent's identity AI Gateway Models User on the chat alias and, when the gateway publishes the Microsoft
     Learn MCP server, AI Gateway Tools User on it: the agent then searches current Microsoft documentation
  5. Deploys the agent's own web chat (<name>-chat, on the internal Container Apps environment) that talks to it, and
     prints its URL. -NoChat skips it. Remove-HostedAgent.ps1 removes the agent and its chat together.

Runs from your machine. The Foundry project is private: from outside the network its few calls are relayed through
the environment's jumpbox (Azure Run Command; no sign-in to the jumpbox). Needs
environments.<env>.features.containerRegistry: true, and containerAppsEnvironment: true for the web chat.
Hosted agents are a Foundry preview feature (regions: see docs/10-agents.md).

.EXAMPLE
./scripts/agents/Deploy-HostedAgent.ps1 -Config contoso -Environment prod
#>
param(
    [string]$Config = '',
    [string]$Environment,
    [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9-]{0,62}$')][string]$Name = 'ailz-hosted-agent',
    [string]$Tag = (Get-Date -Format 'yyyyMMdd-HHmmss'),
    [ValidateSet('0.5', '1', '2')][string]$Cpu = '1',
    [string]$ApiVersion = 'v1',
    [switch]$SkipBuild,                                 # reuse the current version's image: no build, registry stays closed
    [ValidateRange(0, 50)][int]$KeepVersions = 3,      # keep only the newest N agent versions and images (0 = keep all)
    [switch]$NoChat,                                    # don't deploy the agent's web chat
    [string]$Alias,                                     # the gateway alias the agent calls (default chat-<env>; for example chat-auto-<env>)
    [switch]$Yes
)
. "$PSScriptRoot/../common.ps1"
. "$PSScriptRoot/../lib/Config.ps1"
$Config = Resolve-LandingZoneConfigPath $Config   # a deployment name (deployments/<name>/) or a .yaml path
. "$PSScriptRoot/lib/AgentCommon.ps1"

Write-Step "Foundry hosted agent: $Name"
$ctx = Get-AgentContext $Config $Environment
if (-not $ctx.Registry) { throw "No container registry in $($ctx.ResourceGroup). Set environments.$($ctx.Environment).features.containerRegistry: true and deploy the environment." }
$project = $ctx.ProjectEndpoint
Write-Ok "Project $project, gateway alias $($ctx.ChatAlias), registry $($ctx.Registry.name)"
$alias = Resolve-ModelAlias $ctx $Alias
if ($alias -ne $ctx.ChatAlias) { Write-Ok "The agent calls the gateway alias $alias$(if ($alias -eq $ctx.AutoAlias) { ' (automatic model selection: model router picks the model per prompt)' })" }
$chatName = Get-HostedChatName $Name
$withChat = -not $NoChat
if ($withChat -and -not ($ctx.ContainerAppsEnvId -and $ctx.WorkloadIdentity)) {
    Write-Warn "No web chat: the environment has no Container Apps environment (set features.containerAppsEnvironment: true and deploy it). The agent is deployed without one."
    $withChat = $false
}
if ($withChat -and $chatName -notmatch '^[a-z][a-z0-9-]{1,30}[a-z0-9]$') { throw "The web chat name $chatName isn't a valid container app name (lowercase, at most 32 characters). Use a shorter -Name, or -NoChat." }

# The project is private: from outside the network its calls are relayed through the jumpbox (decided here, before
# anything is built).
$headers = @{ Authorization = "Bearer $(Get-Token $script:FoundryScope)" }
$access = Get-ProjectAccess $ctx $headers

Write-Step 'Registry access for the project'
Enable-RegistryArmTokens $ctx
# Foundry pulls the image with the project's managed identity. On a registry in the classic permissions mode
# (LegacyRegistryPermissions) only AcrPull allows a pull; Container Registry Repository Reader works only in the
# ABAC repository permissions mode (it alone fails with ImageError "Container registry authentication failed").
$mode = "$(Invoke-AzCli acr show -n $ctx.Registry.name --subscription $ctx.SubscriptionId --query roleAssignmentMode -AllowFailure)"
$role = if ($mode -match 'Abac') { 'Container Registry Repository Reader' } else { 'AcrPull' }
Grant-RoleOnce $ctx.ProjectPrincipalId $role $ctx.Registry.id $ctx.SubscriptionId
if ($withChat) {
    # The web chat pulls its image with the workload identity and calls the hosted agent with it.
    Write-Step 'Access for the web chat (workload identity)'
    Grant-RoleOnce $ctx.WorkloadIdentity.principalId 'AcrPull' $ctx.Registry.id $ctx.SubscriptionId
    Grant-RoleOnce $ctx.WorkloadIdentity.principalId $script:FoundryUserRoleId $ctx.AgentsAccountId $ctx.SubscriptionId
}

$agentUrl = "$project/agents/$($Name)?api-version=$ApiVersion"
if ($SkipBuild) {
    # The image of the agent's latest version; only the settings (environment variables, roles) change.
    $cur = (Invoke-ProjectRequests $ctx $access @(@{ method = 'GET'; url = $agentUrl; select = @('versions.latest.definition.container_configuration.image') }))[0]
    $image = "$(Get-RV $cur 'versions.latest.definition.container_configuration.image')"
    if (-not $image) { Stop-JumpboxIfStarted $ctx; throw "-SkipBuild: agent $Name has no image to reuse (HTTP $($cur.status)). Run without -SkipBuild." }
    Write-Ok "Reusing image $image (no build; the registry stays closed)"
} else {
    $chatSource = (Resolve-Path "$PSScriptRoot/../../agents/container-app-agent").Path
    $images = @(Invoke-PrivateAcrBuild -Context $ctx -Image "agents/hosted-agent:$Tag" -SourceDir (Resolve-Path "$PSScriptRoot/../../agents/hosted-agent").Path -Yes:$Yes -KeepImages $KeepVersions `
            -More @($(if ($withChat) { @{ Image = "agents/hosted-agent-chat:$Tag"; SourceDir = $chatSource } })))
    $image = $images[0]
    $chatImage = if ($withChat) { $images[1] } else { $null }
}
if ($withChat -and $SkipBuild) {
    # Reuse the chat's current image too; without one (first deploy with -SkipBuild), build just the chat.
    $chatImage = "$((Get-ChatApp $ctx $chatName).image)"
    if (-not $chatImage) { $chatImage = @(Invoke-PrivateAcrBuild -Context $ctx -Image "agents/hosted-agent-chat:$Tag" -SourceDir (Resolve-Path "$PSScriptRoot/../../agents/container-app-agent").Path -Yes:$Yes -KeepImages $KeepVersions)[0] }
}

Write-Step "Hosted agent $Name"
$memory = @{ '0.5' = '1Gi'; '1' = '2Gi'; '2' = '4Gi' }[$Cpu]
$definition = @{
    kind                    = 'hosted'
    container_configuration = @{ image = $image }
    cpu                     = $Cpu
    memory                  = $memory
    protocol_versions       = @(@{ protocol = 'responses'; version = '2.0.0' })
    environment_variables   = @{ GATEWAY_MODELS_ENDPOINT = $ctx.GatewayEndpoint; MODEL_ALIAS = $alias; PYTHONNOUSERSITE = '1' }
}
# The Microsoft Learn MCP server the gateway publishes: the agent searches current documentation with it.
$learnUrl = Get-LearnMcpUrl $ctx
if ($learnUrl) { $definition.environment_variables.MCP_LEARN_URL = $learnUrl }
try {
    $existing = (Invoke-ProjectRequests $ctx $access @(@{ method = 'GET'; url = $agentUrl; select = @('name') }))[0]
    $createUrl = if ($existing.status -eq 200) { "$project/agents/$Name/versions?api-version=$ApiVersion" } else { "$project/agents?api-version=$ApiVersion" }
    $body = if ($existing.status -eq 200) { @{ definition = $definition } } else { @{ name = $Name; definition = $definition } }
    $r = (Invoke-ProjectRequests $ctx $access @(@{ method = 'POST'; url = $createUrl; body = ($body | ConvertTo-Json -Depth 8 -Compress); select = @('version', 'versions.latest.version', 'status') }))[0]
    if ($r.status -ge 300 -or $r.status -eq 0) { throw "Creating the hosted agent returned $($r.status): $($r.error)" }
    $version = @((Get-RV $r 'version'), (Get-RV $r 'versions.latest.version'), '1') | Where-Object { $_ } | Select-Object -First 1
    Write-Ok "Version $version created; Foundry is pulling the image and starting it (up to 20 min)"

    $results = Invoke-ProjectRequests $ctx $access @(
        @{ method = 'GET'; url = "$project/agents/$Name/versions/$($version)?api-version=$ApiVersion"; select = @('status', 'error.code', 'error.message'); waitPath = 'status'; waitWhile = @('creating', 'updating'); waitMinutes = 20 }
        @{ method = 'GET'; url = $agentUrl; select = @('instance_identity.principal_id') }
    )
    $status = "$(Get-RV $results[0] 'status')"
    if ($status -ne 'active') {
        $why = "$(Get-RV $results[0] 'error.code'): $(Get-RV $results[0] 'error.message')".Trim(': ')
        if (-not $why) { $why = "$($results[0].error)" }
        $hint = if ("$why" -match 'ImageError|registry') { ' Check the project identity''s pull role on the registry (the script grants AcrPull; role changes can take a few minutes), then deploy again.' } else { '' }
        throw "The hosted agent version $version ended '$status': $why.$hint"
    }
    Write-Ok "Hosted agent $Name version $version is active"

    Write-Step "Gateway access for the agent's identity"
    $principal = "$(Get-RV $results[1] 'instance_identity.principal_id')"
    if (-not $principal) { throw "The agent has no instance_identity.principal_id yet (HTTP $($results[1].status)). Run the deploy again in a few minutes." }
    Grant-RoleOnce $principal 'AI Gateway Models User' (Get-AliasScope $ctx $alias) $ctx.GatewaySubscription
    if ($learnUrl) { Grant-RoleOnce $principal 'AI Gateway Tools User' (Get-ToolServerScope $ctx 'learn') $ctx.GatewaySubscription }
    Write-Ok "Agent identity $principal may call $alias$(if ($learnUrl) { ' and the Microsoft Learn tools' }) (role assignments can take a few minutes to apply)"

    if ($KeepVersions -gt 0) {
        # Older versions stay in the agent's history and are never started; keep the history short.
        $list = (Invoke-ProjectRequests $ctx $access @(@{ method = 'GET'; url = "$project/agents/$Name/versions?api-version=$ApiVersion&limit=100"; select = @('data[].version') }))[0]
        $all = @(Get-RV $list 'data[].version' | Where-Object { "$_" -match '^\d+$' } | ForEach-Object { [int]$_ } | Sort-Object -Descending)
        $old = @($all | Select-Object -Skip $KeepVersions | Where-Object { $_ -ne [int]$version })
        if ($old.Count) {
            $del = Invoke-ProjectRequests $ctx $access @($old | ForEach-Object { @{ method = 'DELETE'; url = "$project/agents/$Name/versions/$($_)?api-version=$ApiVersion&force=true" } })
            $gone = @(for ($i = 0; $i -lt $old.Count; $i++) { if ($del[$i].status -lt 300 -and $del[$i].status -gt 0) { $old[$i] } })
            Write-Ok "Old versions removed: $($gone -join ', ') (kept the newest $KeepVersions)"
        }
    }
} finally { Stop-JumpboxIfStarted $ctx }

Write-Ok "Hosted agent $Name is ready"
$chatUrl = $null
if ($withChat) {
    Write-Step "Web chat $chatName (talks to the hosted agent $Name)"
    $chatUrl = Publish-ChatApp -Context $ctx -Name $chatName -Image $chatImage -Backend hosted-agent -HostedAgent $Name -Kind 'hosted-agent-chat'
}
Write-UsageBlock "Use the hosted agent $Name" @(
    , $(if ($chatUrl) { @('Web chat', "$chatUrl  (talks to $Name)") } else { @('Web chat', 'not deployed (-NoChat, or no Container Apps environment)') })
    , @('Open it', "on the jumpbox (the address is private): $(Get-JumpboxHint $ctx). The first answer can take a minute (Foundry starts a session)")
    , @('Test it', "in about 5 minutes (role assignments): ./scripts/agents/Test-HostedAgent.ps1 -Config $(Get-DeploymentLabel $Config) -Environment $($ctx.Environment)")
    , @('Foundry portal', "on the jumpbox: https://ai.azure.com > project $($project.Split('/')[-1]) > Agents > $Name")
    , @('Remove it', "./scripts/agents/Remove-HostedAgent.ps1 -Config $(Get-DeploymentLabel $Config) -Environment $($ctx.Environment)  (the agent and its web chat)")
)
