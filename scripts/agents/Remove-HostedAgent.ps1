<#
.SYNOPSIS
Removes the Foundry hosted agent and its web chat: the agent's gateway roles, the agent with all its versions and open
sessions, its web chat (<name>-chat), the roles the deploy gave the workload identity for the chat (unless the
Container App agent's chat still needs them), and the images when run inside the network (unless -KeepImages). The
project, the registry and the project's pull role stay: they belong to the landing zone. Runs from your machine: the
Foundry calls are relayed through the jumpbox (Azure Run Command).

.EXAMPLE
./scripts/agents/Remove-HostedAgent.ps1 -Config contoso -Environment prod
#>
param(
    [string]$Config = '',
    [string]$Environment,
    [string]$Name = 'ailz-hosted-agent',
    [string]$ApiVersion = 'v1',
    [switch]$KeepImages,
    [switch]$Yes
)
. "$PSScriptRoot/../common.ps1"
. "$PSScriptRoot/../lib/Config.ps1"
$Config = Resolve-LandingZoneConfigPath $Config   # a deployment name (deployments/<name>/) or a .yaml path
. "$PSScriptRoot/lib/AgentCommon.ps1"

$ctx = Get-AgentContext $Config $Environment
$project = $ctx.ProjectEndpoint
$headers = @{ Authorization = "Bearer $(Get-Token $script:FoundryScope)" }
Write-Step "Remove Foundry hosted agent $Name ($($ctx.Environment))"
$access = Get-ProjectAccess $ctx $headers
$chatName = Get-HostedChatName $Name
try {
    $agentUrl = "$project/agents/$($Name)?api-version=$ApiVersion"
    $a = (Invoke-ProjectRequests $ctx $access @(@{ method = 'GET'; url = $agentUrl; select = @('name', 'instance_identity.principal_id', 'versions.latest.definition.environment_variables.MODEL_ALIAS') }))[0]
    if (-not (Confirm-Step "Delete hosted agent $Name (all versions), its web chat $chatName$(if (-not $KeepImages) { ' and their images' })?" -Yes:$Yes)) { Write-Host 'Nothing removed.'; return }
    if ($a.status -eq 200) {
        $principal = "$(Get-RV $a 'instance_identity.principal_id')"
        if ($principal) {
            Remove-RoleIfPresent $principal (Get-AliasScope $ctx $ctx.ChatAlias) $ctx.GatewaySubscription
            # Deployed with -Alias (for example chat-auto-<env>): its role on that alias too.
            $used = "$(Get-RV $a 'versions.latest.definition.environment_variables.MODEL_ALIAS')"
            if ($used -and $used -ne $ctx.ChatAlias) { Remove-RoleIfPresent $principal (Get-AliasScope $ctx $used) $ctx.GatewaySubscription }
            Remove-RoleIfPresent $principal (Get-ToolServerScope $ctx 'learn') $ctx.GatewaySubscription
        }
        # force=true also ends its sessions (active or idle ones block the delete with 409 until they expire).
        $d = (Invoke-ProjectRequests $ctx $access @(@{ method = 'DELETE'; url = "$agentUrl&force=true" }))[0]
        if ($d.status -ge 300 -or $d.status -eq 0) { throw "Deleting the agent returned $($d.status): $($d.error)" }
        Write-Ok "Hosted agent $Name deleted"
    } else { Write-Ok "Hosted agent $Name doesn't exist" }
} finally { Stop-JumpboxIfStarted $ctx }

Remove-ChatApp $ctx $chatName
if (-not $KeepImages -and $ctx.Registry) {
    Remove-RegistryImages $ctx 'agents/hosted-agent'
    Remove-RegistryImages $ctx 'agents/hosted-agent-chat'
}
Remove-UnusedWorkloadRoles $ctx $chatName
Write-Host ''
Write-Host 'Hosted agent and its web chat removed.' -ForegroundColor Green
