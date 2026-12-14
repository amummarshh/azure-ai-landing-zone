<#
.SYNOPSIS
Removes the Container App agent: its web chat (the container app), its images in the registry when run inside the
network (unless -KeepImages), and the roles Deploy-ContainerAppAgent.ps1 gave the workload identity that no other web
chat needs. The Container Apps environment, the registry and the identity stay: they belong to the landing zone.

.EXAMPLE
./scripts/agents/Remove-ContainerAppAgent.ps1 -Config contoso -Environment prod
#>
param(
    [string]$Config = '',
    [string]$Environment,
    [string]$Name = 'ailz-chat-agent',
    [switch]$KeepImages,
    [switch]$Yes
)
. "$PSScriptRoot/../common.ps1"
. "$PSScriptRoot/../lib/Config.ps1"
$Config = Resolve-LandingZoneConfigPath $Config   # a deployment name (deployments/<name>/) or a .yaml path
. "$PSScriptRoot/lib/AgentCommon.ps1"

$ctx = Get-AgentContext $Config $Environment
Write-Step "Remove Container App agent $Name ($($ctx.Environment))"
if (-not (Confirm-Step "Delete container app $Name$(if (-not $KeepImages) { ' and its images' })?" -Yes:$Yes)) { Write-Host 'Nothing removed.'; return }

Remove-ChatApp $ctx $Name
if (-not $KeepImages -and $ctx.Registry) { Remove-RegistryImages $ctx 'agents/container-app-agent' }
# The hosted agent's chat (if any) may still need some of the roles.
Remove-UnusedWorkloadRoles $ctx (Get-HostedChatName 'ailz-hosted-agent')
Write-Host ''
Write-Host 'Container App agent removed.' -ForegroundColor Green
