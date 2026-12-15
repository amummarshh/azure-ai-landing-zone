<#
.SYNOPSIS
Deploys the Container App agent: a web chat with its own Microsoft Agent Framework agent (agents/container-app-agent),
on the environment's internal Container Apps environment. The agent calls the AI Gateway alias (for example chat-prod)
and, when the gateway publishes it, the Microsoft Learn MCP server, with the spoke's workload managed identity.

  1. Lets the workload identity pull from the environment's private registry (AcrPull, managed identity tokens) and
     call the gateway's Microsoft Learn tools (AI Gateway Tools User on learn, if it doesn't have it yet)
  2. Builds the image into the private registry (opens it to the Azure build service for the build only; asks first)
  3. Creates or updates the container app (1 replica, 0.5 vCPU, 1 GiB) and prints its private URL

The Foundry hosted agent (scenario 1) has its own web chat, deployed and removed with it by Deploy-HostedAgent.ps1.
Needs environments.<env>.features.containerRegistry and containerAppsEnvironment: true. Runs from your machine; the
chat itself is reachable only inside the network (open it on the jumpbox).

.EXAMPLE
./scripts/agents/Deploy-ContainerAppAgent.ps1 -Config contoso -Environment prod
#>
param(
    [string]$Config = '',
    [string]$Environment,
    [ValidatePattern('^[a-z][a-z0-9-]{1,30}[a-z0-9]$')][string]$Name = 'ailz-chat-agent',
    [string]$Tag = (Get-Date -Format 'yyyyMMdd-HHmmss'),
    [switch]$SkipBuild,                           # reuse the app's current image (settings change only)
    [string]$Alias,                               # the gateway alias the agent calls (default chat-<env>; for example chat-auto-<env>)
    [ValidateRange(0, 50)][int]$KeepImages = 3,   # after a build, keep only the newest N images (0 = keep all)
    [switch]$Yes
)
. "$PSScriptRoot/../common.ps1"
. "$PSScriptRoot/../lib/Config.ps1"
$Config = Resolve-LandingZoneConfigPath $Config   # a deployment name (deployments/<name>/) or a .yaml path
. "$PSScriptRoot/lib/AgentCommon.ps1"

Write-Step "Container App agent: $Name"
$ctx = Get-AgentContext $Config $Environment
if (-not $ctx.ContainerAppsEnvId) { throw "No Container Apps environment in $($ctx.ResourceGroup). Set environments.$($ctx.Environment).features.containerAppsEnvironment: true and deploy the environment." }
if (-not $ctx.Registry) { throw "No container registry in $($ctx.ResourceGroup). Set environments.$($ctx.Environment).features.containerRegistry: true and deploy the environment." }
if (-not $ctx.WorkloadIdentity) { throw "No workload identity in $($ctx.OpsResourceGroup)." }
$learnUrl = Get-LearnMcpUrl $ctx
$alias = Resolve-ModelAlias $ctx $Alias
Write-Ok "Environment $($ctx.Environment): gateway alias $alias$(if ($learnUrl) { ' and Microsoft Learn' }), registry $($ctx.Registry.name), identity $($ctx.WorkloadIdentity.name)"

Write-Step 'Access for the workload identity'
Enable-RegistryArmTokens $ctx
Grant-RoleOnce $ctx.WorkloadIdentity.principalId 'AcrPull' $ctx.Registry.id $ctx.SubscriptionId
if ($learnUrl) { Grant-RoleOnce $ctx.WorkloadIdentity.principalId 'AI Gateway Tools User' (Get-ToolServerScope $ctx 'learn') $ctx.GatewaySubscription }

if ($SkipBuild) {
    $image = "$((Get-ChatApp $ctx $Name).image)"
    if (-not $image) { throw "-SkipBuild: the app $Name doesn't exist yet, so there is no image to reuse. Run without -SkipBuild." }
    Write-Ok "Reusing image $image"
} else {
    $image = Invoke-PrivateAcrBuild -Context $ctx -Image "agents/container-app-agent:$Tag" -SourceDir (Resolve-Path "$PSScriptRoot/../../agents/container-app-agent").Path -Yes:$Yes -KeepImages $KeepImages
}

Write-Step "Container app $Name"
$url = Publish-ChatApp -Context $ctx -Name $Name -Image $image -Backend gateway -LearnUrl "$learnUrl" -Kind 'container-app' -ModelAlias $alias
Write-UsageBlock 'Your web chat' @(
    , @('URL', $url)
    , @('Talks to', "the AI Gateway alias $alias$(if ($alias -eq $ctx.AutoAlias) { ' (model router picks the model per message)' })$(if ($learnUrl) { ', with the Microsoft Learn tool (learn)' })")
    , @('Open it', "on the jumpbox (the address is private): $(Get-JumpboxHint $ctx)")
    , @('Test it', "from here: ./scripts/agents/Test-ContainerAppAgent.ps1 -Config $(Get-DeploymentLabel $Config) -Environment $($ctx.Environment)")
    , @('Remove it', "./scripts/agents/Remove-ContainerAppAgent.ps1 -Config $(Get-DeploymentLabel $Config) -Environment $($ctx.Environment)")
)
