<#
.SYNOPSIS
Stage 8, delete. Removes what Deploy-LandingZone.ps1 created, in reverse order. Never deletes resources the
configuration marks as existing (your hub, your spoke VNets, your Log Analytics workspace): for those it removes only
what the landing zone added (peerings, DNS zone links, subnets it created).

  -Environment dev,prod   remove these environments only. On a shared gateway, their model provider, aliases and
                          roles are removed from the gateway; the gateway stays.
  -All                    remove every environment, then the shared gateway, the new hub and monitoring.

Soft-deleted Foundry accounts and this landing zone's Key Vaults are purged so names can be reused (a vault with
purge protection, as in prod, is kept by Azure until its retention period ends).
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
        # Only what the landing zone created: the hub-side peering exists when it peered the spoke (always for a new
        # spoke, spoke.existing.peerToHub for an existing one) and is named peer-to-<spoke VNet>. A peering your
        # network team made to an existing spoke is left alone.
        if ($e.spokeMode -eq 'new' -or $e.peerToHub) {
            $hubPeerings = @(Invoke-AzCli network vnet peering list --subscription $plan.hub.vnetId.Split('/')[2] -g $plan.hub.vnetId.Split('/')[4] `
                    --vnet-name (Split-Path $plan.hub.vnetId -Leaf) --query '[].{id:id, name:name, remote:remoteVirtualNetwork.id}' -AllowFailure | Where-Object { $_ })
            # -eq is case-insensitive: Azure doesn't always return resource IDs in the casing they were created with.
            $x.peerings = @($hubPeerings | Where-Object { $_.remote -eq $e.vnetId -and $_.name -eq "peer-to-$($e.vnetName)" } | ForEach-Object { $_.id })
        }
        # DNS zone links likewise: only when the landing zone linked the spoke (new spoke, or linkPrivateDnsZones).
        if ($plan.hub.dnsZonesResourceGroupId -and ($e.spokeMode -eq 'new' -or $e.linkDnsZones)) {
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
    Write-Host "      and purges soft-deleted Key Vaults that were in $($e.aiRg) (only that resource group)"
}
# -WhatIf always stops here, even with -Force: -Force only skips the confirmation question.
if ($WhatIfPreference) { $PSCmdlet.ShouldProcess("$($groups.Count) resource groups and the items above", 'Delete') | Out-Null; return }
if (-not $Force -and -not $PSCmdlet.ShouldProcess("$($groups.Count) resource groups and the items above", 'Delete')) { return }

# Every delete and purge reports what really happened, and the run ends with the list of what failed.
$problems = [System.Collections.Generic.List[string]]::new()
function Invoke-Removal([string]$Done, [string]$Failed, [scriptblock]$Command) {
    $out = & $Command 2>&1
    if ($LASTEXITCODE -eq 0) { if ($Done) { Write-Ok $Done }; return $true }
    $msg = @($out | ForEach-Object { "$_".Trim() } | Where-Object { $_ }) | Select-Object -First 1
    Write-Warn "$Failed$(if ($msg) { ": $msg" })"
    $script:problems.Add($Failed)
    return $false
}
function Get-DeletedFoundryAccounts([string]$Subscription) {
    try { return @(Invoke-AzCli cognitiveservices account list-deleted --subscription $Subscription --query '[].name' | Where-Object { $_ }) }
    catch {
        Write-Warn "Could not list soft-deleted Foundry accounts in $Subscription, so none were purged: $($_.Exception.Message)"
        $script:problems.Add("Could not list soft-deleted Foundry accounts in $Subscription (purge them by hand)")
        return @()
    }
}
function Get-CreatedSubnetNames($Environment) {
    # Subnets the landing zone added to an existing spoke: given as an addressPrefix, without an id.
    $names = @{ agent = 'snet-agent'; privateEndpoints = 'snet-pe'; gateway = 'snet-aigw'; jumpbox = 'snet-jumpbox' }
    if ($Environment.spokeMode -ne 'existing') { return @() }
    return @(foreach ($k in 'agent', 'privateEndpoints', 'gateway', 'jumpbox') {
            if (-not (Get-Value $Environment.existingSubnets "$k.id") -and (Get-Value $Environment.existingSubnets "$k.addressPrefix")) { $names[$k] }
        })
}

function Remove-Ids([string[]]$Ids) {
    foreach ($id in $Ids | Where-Object { $_ }) {
        Invoke-Removal "Deleted $(("$id" -split '/')[-1])" "Could not delete $(("$id" -split '/')[-1])" { az resource delete --ids $id --only-show-errors } | Out-Null
    }
}

# ---- Per environment: what the landing zone added outside its own resource groups ------------------------------
foreach ($e in $targets) {
    Write-Step "Environment $($e.name)"
    $x = $extras[$e.name]
    Remove-Ids @($x.peerings)
    $linked = 0
    foreach ($z in $x.dnsZones) {
        if (Invoke-Removal '' "Could not delete DNS zone link link-$($e.vnetName) from $z" {
                az network private-dns link vnet delete --subscription $x.dnsSub -g $x.dnsRg -z $z -n "link-$($e.vnetName)" --yes --only-show-errors }) { $linked++ }
    }
    if ($x.dnsZones.Count -and $linked -eq $x.dnsZones.Count) { Write-Ok "Deleted DNS zone link link-$($e.vnetName) from $linked zones" }
    if ($gwId) {
        foreach ($a in $x.aliases) {
            Invoke-Removal "Deleted alias $a" "Could not delete alias $a" { az rest --method delete --url "https://management.azure.com$gwId/workspaces/default/aliases/$a`?$api" --only-show-errors } | Out-Null
        }
        $prov = "https://management.azure.com$gwId/workspaces/default/modelProviders/foundry-$($e.name)"
        $models = Invoke-AzCli rest --method get --url "$prov/models?$api" --query 'value[].id' -AllowFailure
        foreach ($m in @($models) | Where-Object { $_ }) {
            Invoke-Removal '' "Could not delete model $(("$m" -split '/')[-1]) of foundry-$($e.name)" { az rest --method delete --url "https://management.azure.com$m`?$api" --only-show-errors } | Out-Null
        }
        if ($x.provider) {
            Invoke-Removal "Removed model provider foundry-$($e.name) from $($plan.gateway.name)" "Could not remove model provider foundry-$($e.name)" { az rest --method delete --url "$prov`?$api" --only-show-errors } | Out-Null
        }
    }
    foreach ($name in Get-CreatedSubnetNames $e) {
        Write-Warn "Subnet $name in $($e.vnetName) was created by the landing zone; it is deleted with its resources once they are gone."
    }
    if (Invoke-AzCli consumption budget show --budget-name $x.budget --subscription $e.subscriptionId -AllowFailure) {
        Invoke-Removal "Deleted budget $($x.budget)" "Could not delete budget $($x.budget)" { az consumption budget delete --budget-name $x.budget --subscription $e.subscriptionId --only-show-errors } | Out-Null
    }
}

# ---- Resource groups, in two waves ----------------------------------------------------------------------------
# Foundry Agent Service network injection keeps a service association link (legionservicelink) on the agent subnet
# until the agents account is PURGED. So: delete the Foundry resource groups, purge the accounts, wait for the link
# to go, and only then delete the network resource groups.
function Remove-Groups($List, [string]$Label) {
    Write-Step "$Label (in parallel)"
    $accepted = @(foreach ($g in $List) {
            if ((& az group exists -n $g.rg --subscription $g.sub) -ne 'true') { continue }
            # A lock or a missing permission makes the delete fail at once: report it instead of waiting an hour.
            if (Invoke-Removal '' "Could not delete resource group $($g.rg)" { az group delete -n $g.rg --subscription $g.sub --yes --no-wait --only-show-errors }) { $g }
        })
    foreach ($g in $accepted) {
        try {
            Wait-Until -Description "deletion of $($g.rg)" -TimeoutSeconds 3600 -IntervalSeconds 30 -Condition { (& az group exists -n $g.rg --subscription $g.sub) -eq 'false' } | Out-Null
            Write-Ok "$($g.rg) deleted"
        } catch {
            Write-Warn "$($g.rg): $($_.Exception.Message)"
            $script:problems.Add("Resource group $($g.rg) was not deleted within an hour")
        }
    }
}
$networkRgs = @($targets | Where-Object spokeMode -eq 'new' | ForEach-Object networkRg)
$wave1 = @($groups | Where-Object { $_.rg -notin $networkRgs -and $_.rg -ne $plan.hub.resourceGroup -and $_.rg -ne $plan.monitoring.resourceGroup -and $_.rg -ne $plan.gateway.resourceGroup })
$wave2 = @($groups | Where-Object { $_ -notin $wave1 })
Remove-Groups $wave1 'Foundry, data and operations resource groups'

Write-Step 'Purge the Foundry accounts (releases the agent subnet)'
foreach ($e in $targets) {
    $deleted = Get-DeletedFoundryAccounts $e.subscriptionId
    foreach ($name in $e.agentsAccount, $e.modelsAccount) {
        if ($name -notin $deleted) { continue }
        Invoke-Removal "Purged $name" "Could not purge Foundry account $name" { az cognitiveservices account purge -l $e.region -g $e.aiRg -n $name --subscription $e.subscriptionId --only-show-errors } | Out-Null
    }
}
foreach ($e in $targets) {
    $agentSubnet = if ($e.spokeMode -eq 'new') { "$($e.vnetId)/subnets/snet-agent" } else { Get-Value $e.existingSubnets 'agent.id' "$($e.vnetId)/subnets/snet-agent" }
    try {
        Wait-Until -Description "release of the agent subnet of $($e.name)" -TimeoutSeconds 5400 -IntervalSeconds 60 -Condition {
            $links = Invoke-AzCli network vnet subnet show --ids $agentSubnet --query 'serviceAssociationLinks[].name' -AllowFailure
            -not @($links | Where-Object { $_ }).Count
        } | Out-Null
        Write-Ok "Agent subnet of $($e.name) is free"
    } catch {
        Write-Warn "Agent subnet of $($e.name): $($_.Exception.Message)"
        $script:problems.Add("The agent subnet of $($e.name) was not released; its network resource group may not delete")
    }
}
Remove-Groups $wave2 'Network, gateway, hub and monitoring resource groups'

# ---- Subnets the landing zone created in existing VNets -------------------------------------------------------
foreach ($e in $targets) {
    foreach ($name in Get-CreatedSubnetNames $e) {
        Invoke-Removal "Deleted subnet $name from $($e.vnetName)" "Could not delete subnet $name from $($e.vnetName)" { az network vnet subnet delete --ids "$($e.vnetId)/subnets/$name" --only-show-errors } | Out-Null
    }
}
if ($All -and $plan.gateway.placement -eq 'hub' -and $plan.hub.mode -eq 'existing') {
    Invoke-Removal "Deleted the AI Gateway subnet from your hub ($($plan.gateway.subnetName))" "Could not delete the AI Gateway subnet $($plan.gateway.subnetName) from your hub" {
        az network vnet subnet delete --ids $plan.gateway.subnetId --only-show-errors } | Out-Null
}

# ---- Purge soft-deleted resources -----------------------------------------------------------------------------
Write-Step 'Purge soft-deleted resources'
foreach ($e in $targets) {
    # Foundry accounts not purged above (for example when the agent subnet wait was skipped).
    $deleted = Get-DeletedFoundryAccounts $e.subscriptionId
    foreach ($name in $e.modelsAccount, $e.agentsAccount) {
        if ($name -notin $deleted) { continue }
        Invoke-Removal "Purged Foundry account $name" "Could not purge Foundry account $name" { az cognitiveservices account purge -l $e.region -g $e.aiRg -n $name --subscription $e.subscriptionId --only-show-errors } | Out-Null
    }
    # Only vaults that were in this environment's AI resource group. Matching on the environment tag alone would
    # also purge other teams' vaults tagged environment=dev in a shared subscription, and a purge can't be undone.
    $vaults = @(Invoke-AzCli keyvault list-deleted --subscription $e.subscriptionId --query '[].{name:name, id:properties.vaultId, protected:properties.purgeProtectionEnabled}' -AllowFailure | Where-Object { $_ })
    $mine = @($vaults | Where-Object { $_.id -like "/subscriptions/$($e.subscriptionId)/resourceGroups/$($e.aiRg)/providers/*" })
    foreach ($v in $mine) {
        # Purge protection (on for prod) makes a purge impossible by design: not a problem, just say so.
        if ($v.protected) { Write-Host "    ..  Key Vault $($v.name) has purge protection: Azure keeps it until its retention period ends, then removes it" ; continue }
        Invoke-Removal "Purged Key Vault $($v.name)" "Could not purge Key Vault $($v.name)" { az keyvault purge -n $v.name --subscription $e.subscriptionId --only-show-errors } | Out-Null
    }
    $dep = Get-DeploymentNameFor $plan "env-$($e.name)"
    if (Invoke-AzCli deployment sub show -n $dep --subscription $e.subscriptionId --query name -AllowFailure) {
        Invoke-Removal '' "Could not delete the deployment record $dep" { az deployment sub delete -n $dep --subscription $e.subscriptionId --only-show-errors } | Out-Null
    }
}
if ($All) {
    foreach ($l in @(@{ n = 'platform'; s = $plan.gateway.subscriptionId }, @{ n = 'connectivity'; s = $plan.hub.subscriptionId }, @{ n = 'monitoring'; s = $plan.monitoring.subscriptionId }, @{ n = 'insights'; s = $plan.monitoring.subscriptionId })) {
        if (-not $l.s) { continue }
        $dep = Get-DeploymentNameFor $plan $l.n
        if (Invoke-AzCli deployment sub show -n $dep --subscription $l.s --query name -AllowFailure) {
            Invoke-Removal '' "Could not delete the deployment record $dep" { az deployment sub delete -n $dep --subscription $l.s --only-show-errors } | Out-Null
        }
    }
}

Write-Host ''
if ($problems.Count) {
    Write-Host "Removal finished with $($problems.Count) problem(s) to check:" -ForegroundColor Yellow
    $problems | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
    exit 1
}
Write-Host 'Removal complete.' -ForegroundColor Green
