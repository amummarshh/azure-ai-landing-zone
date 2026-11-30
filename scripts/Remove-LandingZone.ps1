<#
.SYNOPSIS
Stage 8, delete. Removes what Deploy-LandingZone.ps1 created, in reverse order. Never deletes resources the
configuration marks as existing (your hub, your spoke VNets, your Log Analytics workspace): for those it removes only
what the landing zone added (peerings, DNS zone links, subnets it created).

  -Environment dev,prod   remove these environments only. On a shared gateway, their model provider, aliases and
                          roles are removed from the gateway; the gateway stays.
  -All                    remove every environment, then the shared gateway, the new hub and monitoring.

Soft-deleted Foundry accounts and Key Vaults are purged (unless purge protection is on) so names can be reused.
Asks for confirmation unless -Force is given.

.EXAMPLE
./scripts/Remove-LandingZone.ps1 -Config config/landing-zone.yaml -Environment dev
./scripts/Remove-LandingZone.ps1 -Config config/landing-zone.yaml -All
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [string]$Config = "$PSScriptRoot/../config/landing-zone.yaml",
    [string[]]$Environment,
    [switch]$All,
    [switch]$Force
)
. "$PSScriptRoot/common.ps1"
. "$PSScriptRoot/lib/Config.ps1"
. "$PSScriptRoot/lib/Layers.ps1"

if (-not $All -and -not $Environment) { throw 'Give -Environment <names> or -All.' }
$plan = Get-LandingZonePlan -Path $Config
$targets = if ($All) { @($plan.environments) } else { @($plan.environments | Where-Object { $_.name -in $Environment }) }

$groups = [System.Collections.Generic.List[object]]::new()
foreach ($e in $targets) {
    if ($e.spokeMode -eq 'new') { $groups.Add([pscustomobject]@{ sub = $e.subscriptionId; rg = $e.networkRg }) }
    $groups.Add([pscustomobject]@{ sub = $e.subscriptionId; rg = $e.aiRg })
    $groups.Add([pscustomobject]@{ sub = $e.subscriptionId; rg = $e.opsRg })
    if (-not $plan.gateway.shared) { $groups.Add([pscustomobject]@{ sub = $e.subscriptionId; rg = "rg-$($e.base)-gateway" }) }
}
if ($All) {
    if ($plan.gateway.shared) { $groups.Add([pscustomobject]@{ sub = $plan.gateway.subscriptionId; rg = $plan.gateway.resourceGroup }) }
    if ($plan.hub.mode -eq 'new') { $groups.Add([pscustomobject]@{ sub = $plan.hub.subscriptionId; rg = $plan.hub.resourceGroup }) }
    if (-not $plan.monitoring.existingWorkspaceId) { $groups.Add([pscustomobject]@{ sub = $plan.monitoring.subscriptionId; rg = $plan.monitoring.resourceGroup }) }
}

# ---- Everything else the landing zone added for each environment, outside its own resource groups (read-only) ----
$api = 'api-version=2026-11-01'
$gwId = if ($plan.gateway.shared) { "/subscriptions/$($plan.gateway.subscriptionId)/resourceGroups/$($plan.gateway.resourceGroup)/providers/Microsoft.ApiManagement/aigateways/$($plan.gateway.name)" } else { $null }
$extras = @{}
foreach ($e in $targets) {
    $x = [ordered]@{ peerings = @(); dnsZones = @(); dnsSub = $null; dnsRg = $null; aliases = @(); provider = $false; budget = "budget-$($e.aiRg -replace '^rg-', '')" }
    if ($plan.hub.mode -ne 'none' -and $plan.hub.vnetId -and $e.vnetId) {
        $x.peerings = @(Invoke-AzCli network vnet peering list --subscription $plan.hub.vnetId.Split('/')[2] -g $plan.hub.vnetId.Split('/')[4] `
                --vnet-name (Split-Path $plan.hub.vnetId -Leaf) --query "[?remoteVirtualNetwork.id=='$($e.vnetId)'].id" -AllowFailure | Where-Object { $_ })
        if ($plan.hub.dnsZonesResourceGroupId) {
            # DNS zone links are child resources: az resource list doesn't return them, so look zone by zone.
            $x.dnsSub = $plan.hub.dnsZonesResourceGroupId.Split('/')[2]; $x.dnsRg = $plan.hub.dnsZonesResourceGroupId.Split('/')[4]
            foreach ($z in @(Invoke-AzCli network private-dns zone list --subscription $x.dnsSub -g $x.dnsRg --query '[].name' -AllowFailure | Where-Object { $_ })) {
                $link = Invoke-AzCli network private-dns link vnet list --subscription $x.dnsSub -g $x.dnsRg -z $z --query "[?name=='link-$($e.vnetName)'].name" -AllowFailure
                if (@($link | Where-Object { $_ }).Count) { $x.dnsZones += $z }
            }
        }
    }
    if ($gwId) {
        $x.aliases = @(Invoke-AzCli rest --method get --url "https://management.azure.com$gwId/workspaces/default/aliases?$api" --query "value[?ends_with(name, '-$($e.name)')].name" -AllowFailure | Where-Object { $_ })
        $x.provider = [bool](Invoke-AzCli rest --method get --url "https://management.azure.com$gwId/workspaces/default/modelProviders/foundry-$($e.name)?$api" --query name -AllowFailure)
    }
    $extras[$e.name] = $x
}

Write-Step 'This removes'
$groups | ForEach-Object { Write-Host "    resource group $($_.rg)  (subscription $($_.sub))" }
foreach ($e in $targets) {
    $x = $extras[$e.name]
    Write-Host "    environment $($e.name), outside its resource groups:"
    if ($x.peerings.Count) { Write-Host "      hub peering $((@($x.peerings) | ForEach-Object { Split-Path $_ -Leaf }) -join ', ')" }
    if ($x.dnsZones.Count) { Write-Host "      DNS zone link link-$($e.vnetName) in $($x.dnsZones.Count) private DNS zones" }
    if ($x.aliases.Count) { Write-Host "      AI Gateway aliases $($x.aliases -join ', ')" }
    if ($x.provider) { Write-Host "      AI Gateway model provider foundry-$($e.name) and its models" }
    Write-Host "      budget $($x.budget) (if it exists)"
    Write-Host "      then purges Foundry accounts $($e.agentsAccount), $($e.modelsAccount)"
}
if (-not $Force -and -not $PSCmdlet.ShouldProcess("$($groups.Count) resource groups and the items above", 'Delete')) { return }

function Remove-Ids([string[]]$Ids) { foreach ($id in $Ids | Where-Object { $_ }) { & az resource delete --ids $id --only-show-errors 2>$null; Write-Ok "Deleted $(Split-Path $id -Leaf)" } }

# ---- Per environment: what the landing zone added outside its own resource groups ------------------------------
foreach ($e in $targets) {
    Write-Step "Environment $($e.name)"
    $x = $extras[$e.name]
    Remove-Ids @($x.peerings)
    foreach ($z in $x.dnsZones) { & az network private-dns link vnet delete --subscription $x.dnsSub -g $x.dnsRg -z $z -n "link-$($e.vnetName)" --yes --only-show-errors 2>$null }
    if ($x.dnsZones.Count) { Write-Ok "Deleted DNS zone link link-$($e.vnetName) from $($x.dnsZones.Count) zones" }
    if ($gwId) {
        foreach ($a in $x.aliases) { Invoke-AzCli rest --method delete --url "https://management.azure.com$gwId/workspaces/default/aliases/$a`?$api" -AllowFailure | Out-Null; Write-Ok "Deleted alias $a" }
        $prov = "https://management.azure.com$gwId/workspaces/default/modelProviders/foundry-$($e.name)"
        $models = Invoke-AzCli rest --method get --url "$prov/models?$api" --query 'value[].id' -AllowFailure
        foreach ($m in @($models) | Where-Object { $_ }) { Invoke-AzCli rest --method delete --url "https://management.azure.com$m`?$api" -AllowFailure | Out-Null }
        if ($x.provider) { Invoke-AzCli rest --method delete --url "$prov`?$api" -AllowFailure | Out-Null; Write-Ok "Removed model provider foundry-$($e.name) from $($plan.gateway.name)" }
    }
    if ($e.spokeMode -eq 'existing') {
        foreach ($k in 'agent', 'privateEndpoints', 'gateway', 'jumpbox') {
            if (-not (Get-Value $e.existingSubnets "$k.id") -and (Get-Value $e.existingSubnets "$k.addressPrefix")) {
                $name = @{ agent = 'snet-agent'; privateEndpoints = 'snet-pe'; gateway = 'snet-aigw'; jumpbox = 'snet-jumpbox' }[$k]
                Write-Warn "Subnet $name in $($e.vnetName) was created by the landing zone; it is deleted with its resources once they are gone."
            }
        }
    }
    & az consumption budget delete --budget-name "budget-$($e.aiRg -replace '^rg-', '')" --subscription $e.subscriptionId --only-show-errors 2>$null
}

# ---- Resource groups, in two waves ----------------------------------------------------------------------------
# Foundry Agent Service network injection keeps a service association link (legionservicelink) on the agent subnet
# until the agents account is PURGED. So: delete the Foundry resource groups, purge the accounts, wait for the link
# to go, and only then delete the network resource groups.
function Remove-Groups($List, [string]$Label) {
    Write-Step "$Label (in parallel)"
    foreach ($g in $List) {
        if ((& az group exists -n $g.rg --subscription $g.sub) -eq 'true') { & az group delete -n $g.rg --subscription $g.sub --yes --no-wait --only-show-errors }
    }
    foreach ($g in $List) {
        Wait-Until -Description "deletion of $($g.rg)" -TimeoutSeconds 3600 -IntervalSeconds 30 -Condition { (& az group exists -n $g.rg --subscription $g.sub) -eq 'false' } | Out-Null
        Write-Ok "$($g.rg) deleted"
    }
}
$networkRgs = @($targets | Where-Object spokeMode -eq 'new' | ForEach-Object networkRg)
$wave1 = @($groups | Where-Object { $_.rg -notin $networkRgs -and $_.rg -ne $plan.hub.resourceGroup -and $_.rg -ne $plan.monitoring.resourceGroup -and $_.rg -ne $plan.gateway.resourceGroup })
$wave2 = @($groups | Where-Object { $_ -notin $wave1 })
Remove-Groups $wave1 'Foundry, data and operations resource groups'

Write-Step 'Purge the Foundry accounts (releases the agent subnet)'
foreach ($e in $targets) {
    foreach ($name in $e.agentsAccount, $e.modelsAccount) {
        & az cognitiveservices account purge -l $e.region -g $e.aiRg -n $name --subscription $e.subscriptionId --only-show-errors 2>$null
        Write-Ok "Purged $name"
    }
}
foreach ($e in $targets) {
    $agentSubnet = if ($e.spokeMode -eq 'new') { "$($e.vnetId)/subnets/snet-agent" } else { Get-Value $e.existingSubnets 'agent.id' "$($e.vnetId)/subnets/snet-agent" }
    Wait-Until -Description "release of the agent subnet of $($e.name)" -TimeoutSeconds 5400 -IntervalSeconds 60 -Condition {
        $links = Invoke-AzCli network vnet subnet show --ids $agentSubnet --query 'serviceAssociationLinks[].name' -AllowFailure
        -not @($links | Where-Object { $_ }).Count
    } | Out-Null
    Write-Ok "Agent subnet of $($e.name) is free"
}
Remove-Groups $wave2 'Network, gateway, hub and monitoring resource groups'

# ---- Subnets the landing zone created in existing VNets -------------------------------------------------------
foreach ($e in ($targets | Where-Object { $_.spokeMode -eq 'existing' })) {
    foreach ($k in 'agent', 'privateEndpoints', 'gateway', 'jumpbox') {
        if (-not (Get-Value $e.existingSubnets "$k.id") -and (Get-Value $e.existingSubnets "$k.addressPrefix")) {
            $name = @{ agent = 'snet-agent'; privateEndpoints = 'snet-pe'; gateway = 'snet-aigw'; jumpbox = 'snet-jumpbox' }[$k]
            & az network vnet subnet delete --ids "$($e.vnetId)/subnets/$name" --only-show-errors 2>$null
            Write-Ok "Deleted subnet $name from $($e.vnetName)"
        }
    }
}
if ($All -and $plan.gateway.placement -eq 'hub' -and $plan.hub.mode -eq 'existing') {
    & az network vnet subnet delete --ids $plan.gateway.subnetId --only-show-errors 2>$null
    Write-Ok "Deleted the AI Gateway subnet from your hub ($($plan.gateway.subnetName))"
}

# ---- Purge soft-deleted resources -----------------------------------------------------------------------------
Write-Step 'Purge soft-deleted resources'
foreach ($e in $targets) {
    foreach ($name in $e.modelsAccount, $e.agentsAccount) {
        & az cognitiveservices account purge -l $e.region -g $e.aiRg -n $name --subscription $e.subscriptionId --only-show-errors 2>$null
        Write-Ok "Foundry account $name"
    }
    $vaults = Invoke-AzCli keyvault list-deleted --subscription $e.subscriptionId --query "[?properties.tags.environment=='$($e.name)'].name" -AllowFailure
    foreach ($v in @($vaults) | Where-Object { $_ }) { & az keyvault purge -n $v --subscription $e.subscriptionId --only-show-errors 2>$null; Write-Ok "Key Vault $v" }
    & az deployment sub delete -n (Get-DeploymentNameFor $plan "env-$($e.name)") --subscription $e.subscriptionId --only-show-errors 2>$null
}
if ($All) {
    foreach ($l in @(@{ n = 'platform'; s = $plan.gateway.subscriptionId }, @{ n = 'connectivity'; s = $plan.hub.subscriptionId }, @{ n = 'monitoring'; s = $plan.monitoring.subscriptionId }, @{ n = 'insights'; s = $plan.monitoring.subscriptionId })) {
        if ($l.s) { & az deployment sub delete -n (Get-DeploymentNameFor $plan $l.n) --subscription $l.s --only-show-errors 2>$null }
    }
}

Write-Host ''
Write-Host 'Removal complete.' -ForegroundColor Green
