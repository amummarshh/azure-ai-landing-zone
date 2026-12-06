<#
.SYNOPSIS
Removes the Foundry hosted agent: the agent's gateway role, the agent with all its versions (active sessions end), and
its images in the registry (unless -KeepImages). The project, the registry and the project's pull role stay: they
belong to the landing zone. Runs from your machine or the jumpbox: from outside the network the Foundry calls are
relayed through the jumpbox (Azure Run Command); the images can only be deleted from inside the network.

.EXAMPLE
./scripts/agents/Remove-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod
#>
param(
    [string]$Config = "$PSScriptRoot/../../config/landing-zone.yaml",
    [string]$Environment,
    [string]$Name = 'ailz-hosted-agent',
    [string]$ApiVersion = 'v1',
    [switch]$KeepImages,
    [switch]$Yes
)
. "$PSScriptRoot/../common.ps1"
. "$PSScriptRoot/../lib/Config.ps1"
. "$PSScriptRoot/lib/AgentCommon.ps1"

$ctx = Get-AgentContext $Config $Environment
$project = $ctx.ProjectEndpoint
$headers = @{ Authorization = "Bearer $(Get-Token $script:FoundryScope)" }
Write-Step "Remove Foundry hosted agent $Name ($($ctx.Environment))"
$access = Get-ProjectAccess $ctx $headers
try {
    $agentUrl = "$project/agents/$($Name)?api-version=$ApiVersion"
    $a = (Invoke-ProjectRequests $ctx $access @(@{ method = 'GET'; url = $agentUrl; select = @('name', 'instance_identity.principal_id') }))[0]
    if (-not (Confirm-Step "Delete hosted agent $Name (all versions)$(if (-not $KeepImages) { ' and its images' })?" -Yes:$Yes)) { Write-Host 'Nothing removed.'; return }
    if ($a.status -eq 200) {
        $principal = "$(Get-RV $a 'instance_identity.principal_id')"
        if ($principal) {
            Remove-RoleIfPresent $principal (Get-AliasScope $ctx $ctx.ChatAlias) $ctx.GatewaySubscription
            Remove-RoleIfPresent $principal (Get-ToolServerScope $ctx 'learn') $ctx.GatewaySubscription
        }
        # force=true also ends its sessions (active or idle ones block the delete with 409 until they expire).
        $d = (Invoke-ProjectRequests $ctx $access @(@{ method = 'DELETE'; url = "$agentUrl&force=true" }))[0]
        if ($d.status -ge 300 -or $d.status -eq 0) { throw "Deleting the agent returned $($d.status): $($d.error)" }
        Write-Ok "Hosted agent $Name deleted"
    } else { Write-Ok "Hosted agent $Name doesn't exist" }
} finally { Stop-JumpboxIfStarted $ctx }

if (-not $KeepImages -and $ctx.Registry) {
    Remove-RegistryImages $ctx 'agents/hosted-agent'
}
Write-Host ''
Write-Host 'Hosted agent removed.' -ForegroundColor Green
