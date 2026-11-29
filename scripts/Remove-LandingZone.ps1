<#
.SYNOPSIS
Deletes a landing zone environment: its four resource groups, the hub-side peering and DNS zone links, and the
soft-deleted Foundry accounts, Key Vault and App Configuration store, so the same names can be deployed again.
It does not touch the hub itself. Destructive: it asks for confirmation unless -Force is given.

.EXAMPLE
./scripts/Remove-LandingZone.ps1 -DeploymentName ailz-dev
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)][string]$DeploymentName,
    [switch]$Force
)
. "$PSScriptRoot/common.ps1"

$o = Get-DeploymentOutputs -DeploymentName $DeploymentName
if ($o.ENVIRONMENT_NAME -eq 'prod' -and -not $Force) { throw 'Refusing to remove prod without -Force.' }
$groups = @($o.RG_GATEWAY, $o.RG_AI, $o.RG_OPS, $o.RG_NETWORK)
$location = $o.AZURE_LOCATION

Write-Step "This deletes: $($groups -join ', ')"
if (-not $Force -and -not $PSCmdlet.ShouldProcess(($groups -join ', '), 'Delete resource groups and purge soft-deleted resources')) { return }

if ($o.NETWORK_MODE -eq 'hubSpoke') {
    Write-Step 'Hub-side peering and DNS zone links'
    $spokeName = Split-Path $o.SPOKE_VNET_ID -Leaf
    $peerings = Invoke-AzCli network vnet list --query "[].virtualNetworkPeerings[?remoteVirtualNetwork.id=='$($o.SPOKE_VNET_ID)'][] | [].id" --subscription $env:HUB_SUBSCRIPTION_ID -AllowFailure
    foreach ($id in @($peerings)) { if ($id) { Invoke-AzCli network vnet peering delete --ids $id | Out-Null; Write-Ok "Deleted $id" } }
    $links = Invoke-AzCli resource list --subscription $env:HUB_SUBSCRIPTION_ID --resource-type Microsoft.Network/privateDnsZones/virtualNetworkLinks --query "[?name=='link-$spokeName'].id" -AllowFailure
    foreach ($id in @($links)) { if ($id) { Invoke-AzCli resource delete --ids $id | Out-Null } }
    Write-Ok "Removed DNS zone links named link-$spokeName"
}

Write-Step 'Resource groups (in parallel, about 20 minutes)'
foreach ($g in $groups) { & az group delete -n $g --yes --no-wait --only-show-errors }
foreach ($g in $groups) {
    Wait-Until -Description "deletion of $g" -TimeoutSeconds 3600 -IntervalSeconds 30 -Condition {
        (& az group exists -n $g) -eq 'false'
    } | Out-Null
    Write-Ok "$g deleted"
}

Write-Step 'Purge soft-deleted resources'
foreach ($name in @($o.FOUNDRY_MODELS_ACCOUNT, $o.FOUNDRY_AGENTS_ACCOUNT)) {
    & az cognitiveservices account purge -l $location -g $o.RG_AI -n $name --only-show-errors 2>$null
    Write-Ok "Foundry account $name"
}
& az keyvault purge -n $o.KEY_VAULT_NAME -l $location --only-show-errors 2>$null
Write-Ok "Key Vault $($o.KEY_VAULT_NAME) (skipped if purge protection is on)"
if ($o.APP_CONFIGURATION_ENDPOINT) {
    $storeName = ([uri]$o.APP_CONFIGURATION_ENDPOINT).Host.Split('.')[0]
    & az appconfig purge -n $storeName -l $location --yes --only-show-errors 2>$null
    Write-Ok "App Configuration $storeName"
}

Write-Host ''
Write-Host "Environment $DeploymentName removed." -ForegroundColor Green
