<#
.SYNOPSIS
Deploys the Container App agent: a Microsoft Agent Framework agent with a web chat (agents/container-app-agent), on the
environment's internal Container Apps environment. The agent calls the AI Gateway alias (for example chat-prod) with
the spoke's workload managed identity, which already has AI Gateway Models User on that alias.

  1. Lets the workload identity pull from the environment's private registry (AcrPull, managed identity tokens)
  2. Builds the image into the private registry (opens it to the Azure build service for the build only; asks first)
  3. Creates or updates the container app (1 replica, 0.5 vCPU, 1 GiB) and prints its private URL

-Backend chooses what the web chat talks to:
  gateway       (default) the agent in the app calls the AI Gateway alias with the workload identity
  hosted-agent  the chat talks to the Foundry hosted agent (deploy it first with Deploy-HostedAgent.ps1); the
                workload identity gets the Foundry User role on the agents account to call it

Needs environments.<env>.features.containerRegistry and containerAppsEnvironment: true. Run it from the jumpbox or
your machine; the chat itself is reachable only inside the network (open it on the jumpbox).

.EXAMPLE
./scripts/agents/Deploy-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod
#>
param(
    [string]$Config = "$PSScriptRoot/../../config/landing-zone.yaml",
    [string]$Environment,
    [ValidatePattern('^[a-z][a-z0-9-]{1,30}[a-z0-9]$')][string]$Name = 'ailz-chat-agent',
    [string]$Tag = (Get-Date -Format 'yyyyMMdd-HHmmss'),
    [ValidateSet('gateway', 'hosted-agent')][string]$Backend = 'gateway',
    [string]$HostedAgentName = 'ailz-hosted-agent',
    [switch]$SkipBuild,
    [ValidateRange(0, 50)][int]$KeepImages = 3,   # after a build, keep only the newest N images (0 = keep all)
    [switch]$Yes
)
. "$PSScriptRoot/../common.ps1"
. "$PSScriptRoot/../lib/Config.ps1"
. "$PSScriptRoot/lib/AgentCommon.ps1"

Write-Step "Container App agent: $Name"
$ctx = Get-AgentContext $Config $Environment
if (-not $ctx.ContainerAppsEnvId) { throw "No Container Apps environment in $($ctx.ResourceGroup). Set environments.$($ctx.Environment).features.containerAppsEnvironment: true and deploy the environment." }
if (-not $ctx.Registry) { throw "No container registry in $($ctx.ResourceGroup). Set environments.$($ctx.Environment).features.containerRegistry: true and deploy the environment." }
if (-not $ctx.WorkloadIdentity) { throw "No workload identity in $($ctx.OpsResourceGroup)." }
Write-Ok "Environment $($ctx.Environment): chat backend $(if ($Backend -eq 'hosted-agent') { "hosted agent $HostedAgentName" } else { "gateway alias $($ctx.ChatAlias)" }), registry $($ctx.Registry.name), identity $($ctx.WorkloadIdentity.name)"

Write-Step 'Registry access for the workload identity'
Enable-RegistryArmTokens $ctx
Grant-RoleOnce $ctx.WorkloadIdentity.principalId 'AcrPull' $ctx.Registry.id $ctx.SubscriptionId
$learnUrl = if ($Backend -eq 'gateway') { Get-LearnMcpUrl $ctx } else { $null }
if ($learnUrl) {
    Write-Step 'Microsoft Learn tool (the gateway''s learn MCP server)'
    Grant-RoleOnce $ctx.WorkloadIdentity.principalId 'AI Gateway Tools User' (Get-ToolServerScope $ctx 'learn') $ctx.GatewaySubscription
}
if ($Backend -eq 'hosted-agent') {
    Write-Step "Access to the hosted agent $HostedAgentName"
    Grant-RoleOnce $ctx.WorkloadIdentity.principalId $script:FoundryUserRoleId $ctx.AgentsAccountId $ctx.SubscriptionId
    Write-Ok 'The chat will talk to the hosted agent (deploy it first with Deploy-HostedAgent.ps1)'
}

$appId = "/subscriptions/$($ctx.SubscriptionId)/resourceGroups/$($ctx.ResourceGroup)/providers/Microsoft.App/containerApps/$Name"
$image = "agents/container-app-agent:$Tag"
if ($SkipBuild) {
    $image = Invoke-AzCli resource show --ids $appId --api-version 2024-03-01 --query 'properties.template.containers[0].image' -AllowFailure
    if (-not $image) { throw "-SkipBuild: the app $Name doesn't exist yet, so there is no image to reuse. Run without -SkipBuild." }
    Write-Ok "Reusing image $image"
} else {
    $image = Invoke-PrivateAcrBuild -Context $ctx -Image $image -SourceDir (Resolve-Path "$PSScriptRoot/../../agents/container-app-agent").Path -Yes:$Yes -KeepImages $KeepImages
}

Write-Step "Container app $Name"
$uami = $ctx.WorkloadIdentity.id
$app = @{
    location   = $ctx.Region
    tags       = @{ 'ailz-agent' = 'container-app'; environment = $ctx.Environment }
    identity   = @{ type = 'UserAssigned'; userAssignedIdentities = @{ $uami = @{} } }
    properties = @{
        environmentId       = $ctx.ContainerAppsEnvId
        workloadProfileName = 'Consumption'
        configuration       = @{
            activeRevisionsMode = 'Single'
            # external = reachable from the VNet; the environment itself is internal, so never from the internet.
            ingress             = @{ external = $true; targetPort = 8000; transport = 'auto'; allowInsecure = $false }
            registries          = @(@{ server = $ctx.Registry.loginServer; identity = $uami })
        }
        template            = @{
            containers = @(@{
                    name      = 'agent'
                    image     = $image
                    resources = @{ cpu = 0.5; memory = '1Gi' }
                    env       = @(
                        @{ name = 'BACKEND'; value = $Backend }
                        @{ name = 'GATEWAY_MODELS_ENDPOINT'; value = $ctx.GatewayEndpoint }
                        @{ name = 'MODEL_ALIAS'; value = $ctx.ChatAlias }
                        @{ name = 'PROJECT_ENDPOINT'; value = $ctx.ProjectEndpoint }
                        @{ name = 'HOSTED_AGENT_NAME'; value = $HostedAgentName }
                        @{ name = 'MCP_LEARN_URL'; value = "$learnUrl" }
                        @{ name = 'AZURE_CLIENT_ID'; value = $ctx.WorkloadIdentity.clientId }
                    )
                    probes    = @(@{ type = 'Readiness'; httpGet = @{ path = '/healthz'; port = 8000 }; periodSeconds = 10 })
                })
            # One replica: the chat keeps conversations in memory.
            scale      = @{ minReplicas = 1; maxReplicas = 1 }
        }
    }
}
$file = New-TemporaryFile
try {
    $app | ConvertTo-Json -Depth 12 | Set-Content $file -Encoding utf8NoBOM
    Invoke-AzCli rest --method put --url "https://management.azure.com$($appId)?api-version=2024-03-01" --body "@$file" --headers 'Content-Type=application/json' | Out-Null
} finally { Remove-Item $file -ErrorAction SilentlyContinue }

$started = Get-Date
do {
    Start-Sleep -Seconds 15
    $s = Invoke-AzCli resource show --ids $appId --api-version 2024-03-01 --query '{state:properties.provisioningState, fqdn:properties.configuration.ingress.fqdn, revision:properties.latestRevisionName}' -AllowFailure
    $state = "$(Get-Prop $s 'state')"
    Write-Host "    ..  $state ($([int]((Get-Date) - $started).TotalSeconds) s)"
} while ($state -in @('InProgress', 'Updating', 'Creating', '') -and ((Get-Date) - $started).TotalMinutes -lt 15)
if ($state -ne 'Succeeded') { throw "The container app ended in state '$state'. Check: Azure portal > $Name > Revisions and replicas > Console logs." }

$url = "https://$($s.fqdn)"
Write-Ok "Container app $Name is running (revision $($s.revision))"
$jumpbox = if ($ctx.Jumpbox) { "Azure portal > VM $($ctx.Jumpbox.name) > Connect > Bastion, then open the URL in Edge" } else { 'from a machine inside the network' }
Write-UsageBlock 'Your web chat' @(
    , @('URL', $url)
    , @('Talks to', $(if ($Backend -eq 'hosted-agent') { "the Foundry hosted agent $HostedAgentName (which calls the AI Gateway)" } else { "the AI Gateway alias $($ctx.ChatAlias)$(if ($learnUrl) { ', with the Microsoft Learn tool (learn)' })" }))
    , @('Open it', "on the jumpbox (the address is private): $jumpbox")
    , @('Test it', "from here: ./scripts/agents/Test-ContainerAppAgent.ps1 -Config <file> -Environment $($ctx.Environment)")
    , @('Remove it', "./scripts/agents/Remove-ContainerAppAgent.ps1 -Config <file> -Environment $($ctx.Environment)")
)
