<#
.SYNOPSIS
Removes the Container App agent: the container app, its images in the registry (unless -KeepImages), and the AcrPull
role Deploy-ContainerAppAgent.ps1 gave the workload identity. The Container Apps environment, the registry and the
identity stay: they belong to the landing zone.

.EXAMPLE
./scripts/agents/Remove-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod
#>
param(
    [string]$Config = "$PSScriptRoot/../../config/landing-zone.yaml",
    [string]$Environment,
    [string]$Name = 'ailz-chat-agent',
    [switch]$KeepImages,
    [switch]$Yes
)
. "$PSScriptRoot/../common.ps1"
. "$PSScriptRoot/../lib/Config.ps1"
. "$PSScriptRoot/lib/AgentCommon.ps1"

$ctx = Get-AgentContext $Config $Environment
$appId = "/subscriptions/$($ctx.SubscriptionId)/resourceGroups/$($ctx.ResourceGroup)/providers/Microsoft.App/containerApps/$Name"
Write-Step "Remove Container App agent $Name ($($ctx.Environment))"
$exists = Invoke-AzCli resource show --ids $appId --api-version 2024-03-01 --query id -AllowFailure
if (-not (Confirm-Step "Delete container app $Name$(if (-not $KeepImages) { ' and its images' })?" -Yes:$Yes)) { Write-Host 'Nothing removed.'; return }

if ($exists) {
    Invoke-AzCli resource delete --ids $appId --api-version 2024-03-01 | Out-Null
    Write-Ok "Container app $Name deleted"
} else { Write-Ok "Container app $Name doesn't exist" }

if (-not $KeepImages -and $ctx.Registry) {
    Remove-RegistryImages $ctx 'agents/container-app-agent'
}

if ($ctx.Registry -and $ctx.WorkloadIdentity) {
    $ids = @(Invoke-AzCli role assignment list --assignee $ctx.WorkloadIdentity.principalId --scope $ctx.Registry.id --role AcrPull --subscription $ctx.SubscriptionId `
            --query "[?scope=='$($ctx.Registry.id)' && description=='ailz-agents'].id" -AllowFailure | Where-Object { $_ })
    foreach ($id in $ids) { & az role assignment delete --ids $id --only-show-errors 2>$null | Out-Null }
    if ($ids.Count) { Write-Ok 'AcrPull for the workload identity removed' }
    # The Foundry User role a -Backend hosted-agent deploy added on the agents account.
    $ids = @(Invoke-AzCli role assignment list --assignee $ctx.WorkloadIdentity.principalId --scope $ctx.AgentsAccountId --subscription $ctx.SubscriptionId `
            --query "[?scope=='$($ctx.AgentsAccountId)' && description=='ailz-agents'].id" -AllowFailure | Where-Object { $_ })
    foreach ($id in $ids) { & az role assignment delete --ids $id --only-show-errors 2>$null | Out-Null }
    if ($ids.Count) { Write-Ok 'Foundry User for the workload identity removed' }
    # Tools User on the gateway's learn server, if the deploy script added it (the landing zone's own is kept).
    $learnScope = Get-ToolServerScope $ctx 'learn'
    $ids = @(Invoke-AzCli role assignment list --assignee $ctx.WorkloadIdentity.principalId --scope $learnScope --subscription $ctx.GatewaySubscription `
            --query "[?scope=='$learnScope' && description=='ailz-agents'].id" -AllowFailure | Where-Object { $_ })
    foreach ($id in $ids) { & az role assignment delete --ids $id --only-show-errors 2>$null | Out-Null }
    if ($ids.Count) { Write-Ok 'Tools User on learn for the workload identity removed' }
}
Write-Host ''
Write-Host 'Container App agent removed.' -ForegroundColor Green
