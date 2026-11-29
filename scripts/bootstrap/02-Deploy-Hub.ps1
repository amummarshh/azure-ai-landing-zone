<#
.SYNOPSIS
Deploys the prerequisite hub (bootstrap/hub.bicep) into the connectivity subscription: hub VNet, firewall, Bastion,
NAT gateway for the DevOps pool, and the central private DNS zones. Skip it if a hub already exists.

.EXAMPLE
./scripts/bootstrap/02-Deploy-Hub.ps1 -ConnectivitySubscriptionId <id> -Location eastus2
#>
param(
    [Parameter(Mandatory)][string]$ConnectivitySubscriptionId,
    [string]$Location = 'eastus2',
    [string]$ParametersFile = "$PSScriptRoot/../../bootstrap/hub.bicepparam",
    [switch]$WhatIf
)
. "$PSScriptRoot/../common.ps1"

$template = Resolve-Path "$PSScriptRoot/../../bootstrap/hub.bicep"
$common = @('--subscription', $ConnectivitySubscriptionId, '-l', $Location, '-f', $template, '-p', $ParametersFile, '-n', "hub-$Location")

if ($WhatIf) {
    Write-Step 'What-if for the hub'
    & az deployment sub what-if @common
    exit $LASTEXITCODE
}

Write-Step 'Deploying the hub (about 10 minutes: the firewall and Bastion take the longest)'
Invoke-AzCli deployment sub create @common | Out-Null
$outputs = Get-DeploymentOutputs -DeploymentName "hub-$Location" -SubscriptionId $ConnectivitySubscriptionId
Write-Ok "Hub VNet         $($outputs.HUB_VNET_ID)"
Write-Ok "Firewall IP      $($outputs.HUB_FIREWALL_PRIVATE_IP)"
Write-Ok "NAT public IP    $($outputs.HUB_NAT_PUBLIC_IP) (DevOps pool egress)"
if ($outputs.HUB_FIREWALL_PRIVATE_IP -ne '10.0.0.4') {
    Write-Warn "The firewall IP is not 10.0.0.4. Update hub.firewallPrivateIp in params/*.bicepparam."
}
