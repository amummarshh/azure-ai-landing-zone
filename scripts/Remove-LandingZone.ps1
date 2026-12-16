<#
.SYNOPSIS
Stage 8, delete. Removes what Deploy-LandingZone.ps1 created, in reverse order. Never deletes resources the
configuration marks as existing (your hub, your spoke VNets, your Log Analytics workspace): for those it removes only
what the landing zone added (peerings, DNS zone links, subnets it created).

  -Environment dev,prod   remove these environments only. On a shared gateway, their model provider, aliases and
                          roles are removed from the gateway; the gateway stays.
  -All                    remove every environment, then the shared gateway, the new hub and monitoring.

Soft-deleted Foundry accounts and this landing zone's Key Vaults are purged, so nothing is left and the names can be
reused at once. Only a vault deployed with features.keyVaultPurgeProtection: true can't be purged: Azure keeps it for
its retention period (7 days), then removes it.
Shows the deployment and everything it will delete, then asks you to type the deployment's workload name
(unless -Force is given), so a habitual "y" in the wrong window can't delete a landing zone.

.EXAMPLE
./scripts/Remove-LandingZone.ps1 -Config contoso -Environment dev
./scripts/Remove-LandingZone.ps1 -Config contoso -All
(contoso = the deployment's name: deployments/contoso/landing-zone.yaml)
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [string]$Config = '',
    [string[]]$Environment,
    [switch]$All,
    [switch]$Force
)
. "$PSScriptRoot/common.ps1"
. "$PSScriptRoot/lib/Config.ps1"
$Config = Resolve-LandingZoneConfigPath $Config   # a deployment name (deployments/<name>/) or a .yaml path
. "$PSScriptRoot/lib/Layers.ps1"

if (-not $All -and -not $Environment) { throw 'Give -Environment <names> or -All.' }
$plan = Get-LandingZonePlan -Path $Config
$unknown = @($Environment | Where-Object { $_ -and $_ -notin @($plan.environments | ForEach-Object { $_.name }) })
if ($unknown.Count) { throw "Not an enabled environment in ${Config}: $($unknown -join ', '). Enabled: $(@($plan.environments | ForEach-Object { $_.name }) -join ', ')." }
$targets = if ($All) { @($plan.environments) } else { @($plan.environments | Where-Object { $_.name -in $Environment }) }

$label = Get-DeploymentLabel $Config
$planSubs = @(@($plan.hub.subscriptionId, $plan.gateway.subscriptionId, $plan.monitoring.subscriptionId) + @($targets | ForEach-Object { $_.subscriptionId }) | Where-Object { $_ } | Sort-Object -Unique)
Write-Step "Deployment $label"
Write-Host "    configuration  $Config"
Write-Host "    workload       $($plan.workload)"
Write-Host "    subscriptions  $($planSubs -join ', ')"
# Reading what to remove takes about a minute (several Azure queries): say so, so it doesn't look stuck.
Write-Step 'Finding what to remove (1 to 2 minutes; nothing is deleted yet)'

$groups = [System.Collections.Generic.List[object]]::new()
foreach ($e in $targets) {
    if ($e.spokeMode -eq 'new') { $groups.Add([pscustomobject]@{ sub = $e.subscriptionId; rg = $e.networkRg }) }
    $groups.Add([pscustomobject]@{ sub = $e.subscriptionId; rg = $e.aiRg })
    $groups.Add([pscustomobject]@{ sub = $e.subscriptionId; rg = $e.opsRg })
    if (-not $plan.gateway.shared) { $groups.Add([pscustomobject]@{ sub = $e.subscriptionId; rg = $e.gatewayResourceGroup }) }
}
if ($All) {
    if ($plan.gateway.shared) { $groups.Add([pscustomobject]@{ sub = $plan.gateway.subscriptionId; rg = $plan.gateway.resourceGroup }) }
    if ($plan.hub.mode -eq 'new') { $groups.Add([pscustomobject]@{ sub = $plan.hub.subscriptionId; rg = $plan.hub.resourceGroup }) }
    # The monitoring layer always creates this group (gateway Application Insights, action group, workbooks, alerts,
    # dashboard). With your own Log Analytics workspace, that workspace is in your own group and is not touched;
    # if your workspace happens to be in this very group, the group is kept.
    $ws = "$($plan.monitoring.existingWorkspaceId)"
    $wsInGroup = $ws -and $ws.Split('/')[2] -eq $plan.monitoring.subscriptionId -and $ws.Split('/')[4] -eq $plan.monitoring.resourceGroup
    if ($wsInGroup) { Write-Warn "Keeping $($plan.monitoring.resourceGroup): it holds your Log Analytics workspace. Delete the landing zone's resources in it by hand." }
    else { $groups.Add([pscustomobject]@{ sub = $plan.monitoring.subscriptionId; rg = $plan.monitoring.resourceGroup }) }
}

# ---- Everything else the landing zone added for each environment, outside its own resource groups (read-only) ----
function Get-HubPeeringIds([string]$RemoteVnetId, [string]$PeeringName) {
    $hubPeerings = @(Invoke-AzCli network vnet peering list --subscription $plan.hub.vnetId.Split('/')[2] -g $plan.hub.vnetId.Split('/')[4] `
            --vnet-name (Split-Path $plan.hub.vnetId -Leaf) --query '[].{id:id, name:name, remote:remoteVirtualNetwork.id}' -AllowFailure | Where-Object { $_ })
    # -eq is case-insensitive: Azure doesn't always return resource IDs in the casing they were created with.
    return @($hubPeerings | Where-Object { $_.remote -eq $RemoteVnetId -and $_.name -eq $PeeringName } | ForEach-Object { $_.id })
}
function Get-HubDnsZonesWithLink([string]$LinkName) {
    # DNS zone links are child resources: az resource list doesn't return them, so look zone by zone.
    $dnsSub = $plan.hub.dnsZonesResourceGroupId.Split('/')[2]; $dnsRg = $plan.hub.dnsZonesResourceGroupId.Split('/')[4]
    return @(foreach ($z in @(Invoke-AzCli network private-dns zone list --subscription $dnsSub -g $dnsRg --query '[].name' -AllowFailure | Where-Object { $_ })) {
            $link = Invoke-AzCli network private-dns link vnet list --subscription $dnsSub -g $dnsRg -z $z --query "[?name=='$LinkName'].name" -AllowFailure
            if (@($link | Where-Object { $_ }).Count) { $z }
        })
}
function Get-CreatedSubnetNames($Environment) {
    # Subnets the landing zone added to an existing spoke: given as an addressPrefix, without an id.
    $names = @{ agent = 'snet-agent'; privateEndpoints = 'snet-pe'; gateway = 'snet-aigw'; jumpbox = 'snet-jumpbox' }
    if ($Environment.spokeMode -ne 'existing') { return @() }
    return @(foreach ($k in 'agent', 'privateEndpoints', 'gateway', 'jumpbox') {
            if (-not (Get-Value $Environment.existingSubnets "$k.id") -and (Get-Value $Environment.existingSubnets "$k.addressPrefix")) { $names[$k] }
        })
}

# Subnets the landing zone added to VNets it doesn't own, each with the NSG and route table that network/subnet.bicep
# made for it (nsg-<vnet>-<subnet>, rt-<vnet>-<subnet>, in the VNet's resource group).
$createdSubnets = [System.Collections.Generic.List[object]]::new()
foreach ($e in $targets) {
    foreach ($name in Get-CreatedSubnetNames $e) { $createdSubnets.Add([pscustomobject]@{ vnetId = $e.vnetId; name = $name }) }
}
# -All: what the shared AI Gateway added outside its own resource group.
$gatewayExtras = [ordered]@{ peerings = @(); dnsZones = @(); dnsLink = $null }
if ($All -and $plan.gateway.shared) {
    $g = $plan.gateway
    if ($g.placement -eq 'hub' -and $plan.hub.mode -eq 'existing' -and $g.subnetPrefix) {
        $createdSubnets.Add([pscustomobject]@{ vnetId = $plan.hub.vnetId; name = $g.subnetName })
    }
    if ($g.placement -eq 'dedicated' -and $g.networkMode -eq 'existing' -and $g.subnetPrefix -and $g.vnetId) {
        $createdSubnets.Add([pscustomobject]@{ vnetId = $g.vnetId; name = $g.subnetName })
    }
    if ($g.placement -eq 'dedicated' -and $g.networkMode -eq 'new' -and $plan.hub.vnetId) {
        Write-Host '    ..  AI Gateway network: hub peering and DNS zone links'
        # The new gateway VNet goes with the gateway resource group; its hub-side peering and DNS zone links don't.
        $gatewayExtras.peerings = @(Get-HubPeeringIds $g.vnetId "peer-to-$($g.vnetName)")
        if ($plan.hub.dnsZonesResourceGroupId) {
            $gatewayExtras.dnsLink = "link-$($g.vnetName)"
            $gatewayExtras.dnsZones = @(Get-HubDnsZonesWithLink $gatewayExtras.dnsLink)
        }
    }
}

$api = 'api-version=2026-11-01'
$gwId = if ($plan.gateway.shared) { "/subscriptions/$($plan.gateway.subscriptionId)/resourceGroups/$($plan.gateway.resourceGroup)/providers/Microsoft.ApiManagement/aigateways/$($plan.gateway.name)" } else { $null }
$extras = @{}
foreach ($e in $targets) {
    Write-Host "    ..  environment $($e.name): hub peering, DNS zone links, AI Gateway aliases and model provider"
    $x = [ordered]@{ peerings = @(); dnsZones = @(); dnsSub = $null; dnsRg = $null; dnsLink = "link-$($e.hubLinkName)"; aliases = @(); provider = $false
        budget = "budget-$($e.resourcePrefix)"; spokeResources = @() }
    if ($plan.hub.mode -ne 'none' -and $plan.hub.vnetId -and $e.vnetId) {
        # Only what the landing zone created: the hub-side peering exists when it peered the spoke (always for a new
        # spoke, spoke.existing.peerToHub for an existing one) and is named peer-to-<hubLinkName>. A peering your
        # network team made to an existing spoke is left alone.
        if ($e.spokeMode -eq 'new' -or $e.peerToHub) {
            $x.peerings = @(Get-HubPeeringIds $e.vnetId "peer-to-$($e.hubLinkName)")
        }
        # DNS zone links likewise: only when the landing zone linked the spoke (new spoke, or linkPrivateDnsZones).
        if ($plan.hub.dnsZonesResourceGroupId -and ($e.spokeMode -eq 'new' -or $e.linkDnsZones)) {
            $x.dnsSub = $plan.hub.dnsZonesResourceGroupId.Split('/')[2]; $x.dnsRg = $plan.hub.dnsZonesResourceGroupId.Split('/')[4]
            $x.dnsZones = @(Get-HubDnsZonesWithLink $x.dnsLink)
        }
    }
    if ($e.spokeMode -eq 'existing' -and $e.vnetId) {
        # An existing spoke's resource group is yours and is never deleted, but the landing zone put its private
        # endpoints (pe-<prefix>-*) and the jumpbox there. They must go before the subnets they use can be deleted.
        $inRg = @(Invoke-AzCli resource list --subscription $e.subscriptionId -g $e.networkRg --query '[].{id:id, name:name, type:type}' -AllowFailure | Where-Object { $_ })
        $x.spokeResources = @($inRg | Where-Object {
                ($_.type -eq 'Microsoft.Network/privateEndpoints' -and $_.name -like "pe-$($e.resourcePrefix)-*") -or
                ($_.type -eq 'Microsoft.Compute/virtualMachines' -and $_.name -eq $e.jumpboxVm) -or
                ($_.type -eq 'Microsoft.Network/networkInterfaces' -and $_.name -eq "nic-$($e.jumpboxVm)") -or
                ($_.type -eq 'Microsoft.Compute/disks' -and $_.name -like "$($e.jumpboxVm)*") -or
                ($_.type -eq 'Microsoft.DevTestLab/schedules' -and $_.name -eq "shutdown-computevm-$($e.jumpboxVm)")
            })
    }
    if ($gwId) {
        $x.aliases = @(Invoke-AzCli rest --method get --url "https://management.azure.com$gwId/workspaces/default/aliases?$api" --query "value[?ends_with(name, '-$($e.name)')].name" -AllowFailure | Where-Object { $_ })
        $x.provider = [bool](Invoke-AzCli rest --method get --url "https://management.azure.com$gwId/workspaces/default/modelProviders/foundry-$($e.name)?$api" --query name -AllowFailure)
    }
    $extras[$e.name] = $x
}
Write-Ok 'Found everything. The list follows'

Write-Step 'This removes'
$groups | ForEach-Object { Write-Host "    resource group $($_.rg)  (subscription $($_.sub))" }
foreach ($e in $targets) {
    $x = $extras[$e.name]
    Write-Host "    environment $($e.name), outside its resource groups:"
    if ($x.peerings.Count) { Write-Host "      hub peering $((@($x.peerings) | ForEach-Object { Split-Path $_ -Leaf }) -join ', ')" }
    if ($x.dnsZones.Count) { Write-Host "      DNS zone link $($x.dnsLink) in $($x.dnsZones.Count) private DNS zones" }
    if ($x.spokeResources.Count) { Write-Host "      in your spoke resource group $($e.networkRg): $((@($x.spokeResources) | ForEach-Object { $_.name }) -join ', ')" }
    if ($x.aliases.Count) { Write-Host "      AI Gateway aliases $($x.aliases -join ', ')" }
    if ($x.provider) { Write-Host "      AI Gateway model provider foundry-$($e.name) and its models" }
    Write-Host "      budget $($x.budget) (if it exists)"
    Write-Host "      then purges Foundry accounts $($e.agentsAccount), $($e.modelsAccount)"
    Write-Host "      and purges soft-deleted Key Vaults that were in $($e.aiRg) (only that resource group)"
}
if ($gatewayExtras.peerings.Count) { Write-Host "    AI Gateway VNet: hub peering $((@($gatewayExtras.peerings) | ForEach-Object { Split-Path $_ -Leaf }) -join ', ')" }
if ($gatewayExtras.dnsZones.Count) { Write-Host "    AI Gateway VNet: DNS zone link $($gatewayExtras.dnsLink) in $($gatewayExtras.dnsZones.Count) private DNS zones" }
foreach ($s in $createdSubnets) { Write-Host "    subnet $($s.name) in $(Split-Path $s.vnetId -Leaf), with its NSG and route table" }
# -WhatIf always stops here, even with -Force: -Force only skips the confirmation question.
if ($WhatIfPreference) { $PSCmdlet.ShouldProcess("$($groups.Count) resource groups and the items above", 'Delete') | Out-Null; return }
if (-not $Force) {
    # Typed confirmation: the workload name of this deployment, not a y/n.
    Write-Host ''
    # Keys pressed while the list was being built (it takes a minute) would answer the question at once: drop them.
    try { if (-not [Console]::IsInputRedirected) { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } } catch { }
    # An empty answer asks again; any other answer that isn't the workload name deletes nothing.
    $answer = ''
    for ($try = 0; $try -lt 3 -and -not "$answer".Trim(); $try++) {
        $answer = Read-Host "    To delete these from deployment $label, type its workload name ($($plan.workload))"
    }
    if ("$answer".Trim() -cne $plan.workload) { Write-Host '    Nothing was deleted.' -ForegroundColor Yellow; return }
}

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
function Remove-FoundryAccounts([object[]]$Accounts) {
    # Purges soft-deleted Foundry accounts (each has sub, region, rg, name) and waits until they are gone. Starts every
    # purge first (az cognitiveservices account purge would wait for each one in silence), then prints the elapsed time
    # every 2 minutes: Azure can need 20 minutes or more for an agents account, because it removes its Agent Service too.
    $pending = [System.Collections.Generic.List[object]]::new()
    foreach ($a in $Accounts) {
        if ($a.purging) { Write-Ok "$($a.name) is already being purged (started earlier)"; $pending.Add($a); continue }
        $url = "https://management.azure.com/subscriptions/$($a.sub)/providers/Microsoft.CognitiveServices/locations/$($a.region)/resourceGroups/$($a.rg)/deletedAccounts/$($a.name)?api-version=2024-10-01"
        if (Invoke-Removal "Purge of $($a.name) started" "Could not purge Foundry account $($a.name)" { az rest --method delete --url $url --only-show-errors }) { $pending.Add($a) }
    }
    $start = Get-Date; $lastNote = Get-Date; $lastPoll = Get-Date; $timeout = 90
    while ($pending.Count) {
        Start-Sleep -Seconds 30
        Write-SleepNote $lastPoll; $lastPoll = Get-Date
        $minutes = [int]((Get-Date) - $start).TotalMinutes
        foreach ($sub in @($pending | ForEach-Object { $_.sub } | Select-Object -Unique)) {
            $states = & az cognitiveservices account list-deleted --subscription $sub --query '[].[name, properties.provisioningState]' -o tsv --only-show-errors 2>$null
            if ($LASTEXITCODE -ne 0) { continue }   # can't tell right now: ask again at the next poll
            $state = @{}; foreach ($line in @($states) | Where-Object { $_ }) { $n, $v = "$line" -split "`t"; $state[$n] = $v }
            foreach ($a in @($pending | Where-Object { $_.sub -eq $sub })) {
                if (-not $state.ContainsKey($a.name)) { Write-Ok "Purged $($a.name) ($minutes min)"; $pending.Remove($a) | Out-Null }
                elseif ($state[$a.name] -ne 'Deleting' -and $minutes -ge 5) {
                    Write-Warn "The purge of $($a.name) stopped (state $($state[$a.name]))"
                    $script:problems.Add("Foundry account $($a.name) was not purged"); $pending.Remove($a) | Out-Null
                }
            }
        }
        if ($pending.Count -and $minutes -ge $timeout) {
            foreach ($a in $pending) { Write-Warn "$($a.name) is still being purged after $timeout min"; $script:problems.Add("Foundry account $($a.name) was not purged within $timeout minutes") }
            return
        }
        if ($pending.Count -and ((Get-Date) - $lastNote).TotalMinutes -ge 2) {
            Write-Host "    ..  $minutes min: Azure is still purging $(@($pending | ForEach-Object { $_.name }) -join ', ') (an agents account can take 20 minutes or more)"
            $lastNote = Get-Date
        }
    }
}
function Remove-Ids([string[]]$Ids) {
    foreach ($id in $Ids | Where-Object { $_ }) {
        Invoke-Removal "Deleted $(("$id" -split '/')[-1])" "Could not delete $(("$id" -split '/')[-1])" { az resource delete --ids $id --only-show-errors } | Out-Null
    }
}
function Remove-HubDnsLinks([string]$LinkName, [string[]]$Zones) {
    if (-not @($Zones | Where-Object { $_ }).Count) { return }
    $dnsSub = $plan.hub.dnsZonesResourceGroupId.Split('/')[2]; $dnsRg = $plan.hub.dnsZonesResourceGroupId.Split('/')[4]
    # Each one takes Azure about half a minute: start them all, then wait for all together.
    $pending = [System.Collections.Generic.List[string]]::new()
    foreach ($z in $Zones | Where-Object { $_ }) {
        if (Invoke-Removal '' "Could not delete DNS zone link $LinkName from $z" {
                az network private-dns link vnet delete --subscription $dnsSub -g $dnsRg -z $z -n $LinkName --yes --no-wait --only-show-errors }) { $pending.Add($z) }
    }
    $started = $pending.Count; $start = Get-Date; $timeout = 15
    while ($pending.Count) {
        foreach ($z in @($pending)) {
            $left = & az network private-dns link vnet list --subscription $dnsSub -g $dnsRg -z $z --query "[?name=='$LinkName'].name" -o tsv --only-show-errors 2>$null
            if ($LASTEXITCODE -eq 0 -and -not "$left".Trim()) { $pending.Remove($z) | Out-Null }
        }
        if (-not $pending.Count) { break }
        if (((Get-Date) - $start).TotalMinutes -ge $timeout) {
            foreach ($z in $pending) { Write-Warn "DNS zone link $LinkName is still in $z after $timeout min"; $script:problems.Add("DNS zone link $LinkName was not deleted from $z within $timeout minutes") }
            return
        }
        Start-Sleep -Seconds 10
    }
    if ($started -and $started -eq @($Zones | Where-Object { $_ }).Count) { Write-Ok "Deleted DNS zone link $LinkName from $started zones" }
}
function Write-SleepNote([datetime]$LastPoll) {
    # The polls are 30 seconds apart. A much longer gap means this computer was asleep or the session paused: say so,
    # so the elapsed minutes that follow aren't mistaken for Azure being slow (Azure kept deleting meanwhile).
    $gap = [int]((Get-Date) - $LastPoll).TotalMinutes
    if ($gap -ge 5) { Write-Warn "This computer was asleep or paused for about $gap min: the times below include that. Azure kept deleting meanwhile." }
}

function Wait-SubnetReleased([string]$SubnetId, [string]$Label) {
    # Agent Service and AI Gateway keep a service association link on their delegated subnet for a while after their
    # resource is gone; the subnet (and its VNet) can't be deleted until it is released. Prints the elapsed time and
    # what still holds the subnet every 2 minutes, so a long wait doesn't look stuck.
    if (-not (Invoke-AzCli network vnet subnet show --ids $SubnetId --query id -AllowFailure)) { return }
    $start = Get-Date; $lastNote = [datetime]::MinValue; $timeout = 90; $lastPoll = Get-Date
    while ($true) {
        Write-SleepNote $lastPoll; $lastPoll = Get-Date
        $links = @(Invoke-AzCli network vnet subnet show --ids $SubnetId --query 'serviceAssociationLinks[].name' -AllowFailure | Where-Object { $_ })
        $minutes = [int]((Get-Date) - $start).TotalMinutes
        if (-not $links.Count) { Write-Ok "$Label is free$(if ($minutes) { " (after $minutes min)" })"; return }
        if ($minutes -ge $timeout) {
            Write-Warn "${Label}: still held by $($links -join ', ') after $timeout min"
            $script:problems.Add("$Label was not released; its VNet or subnet may not delete")
            return
        }
        if (((Get-Date) - $lastNote).TotalMinutes -ge 2) {
            Write-Host "    ..  $minutes min: $Label still held by $($links -join ', ') (released after the purge; can take up to $timeout min)"
            $lastNote = Get-Date
        }
        Start-Sleep -Seconds 30
    }
}

# ---- Per environment: what the landing zone added outside its own resource groups ------------------------------
foreach ($e in $targets) {
    Write-Step "Environment $($e.name)"
    $x = $extras[$e.name]
    Remove-Ids @($x.peerings)
    Remove-HubDnsLinks $x.dnsLink @($x.dnsZones)
    # Private endpoints first (they hold snet-pe), then the jumpbox VM, then what it leaves (NIC, disk, schedule).
    $order = @('Microsoft.Network/privateEndpoints', 'Microsoft.Compute/virtualMachines', 'Microsoft.Network/networkInterfaces', 'Microsoft.Compute/disks', 'Microsoft.DevTestLab/schedules')
    foreach ($t in $order) { Remove-Ids @($x.spokeResources | Where-Object type -eq $t | ForEach-Object { $_.id }) }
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
    if (Invoke-AzCli consumption budget show --budget-name $x.budget --subscription $e.subscriptionId -AllowFailure) {
        Invoke-Removal "Deleted budget $($x.budget)" "Could not delete budget $($x.budget)" { az consumption budget delete --budget-name $x.budget --subscription $e.subscriptionId --only-show-errors } | Out-Null
    }
}
if ($gatewayExtras.peerings.Count -or $gatewayExtras.dnsZones.Count) {
    Write-Step 'AI Gateway VNet: hub peering and DNS zone links'
    Remove-Ids @($gatewayExtras.peerings)
    Remove-HubDnsLinks $gatewayExtras.dnsLink @($gatewayExtras.dnsZones)
}

# ---- Resource groups, in two waves ----------------------------------------------------------------------------
# Foundry Agent Service network injection keeps a service association link (legionservicelink) on the agent subnet
# until the agents account is PURGED, and an AI Gateway keeps one on its subnet for a while after it is deleted. So:
# delete the Foundry, data, operations and gateway resource groups, purge the accounts, wait for the subnets to be
# released, and only then delete the network, hub and monitoring resource groups.
function Remove-Groups($List, [string]$Label) {
    Write-Step "$Label (in parallel)"
    $accepted = @(foreach ($g in $List) {
            if ((& az group exists -n $g.rg --subscription $g.sub) -ne 'true') { continue }
            # A lock or a missing permission makes the delete fail at once: report it instead of waiting an hour.
            if (Invoke-Removal "Deletion of $($g.rg) started" "Could not delete resource group $($g.rg)" { az group delete -n $g.rg --subscription $g.sub --yes --no-wait --only-show-errors }) { $g }
        })
    # Wait for all of them together. Each group is reported as soon as it is gone, and every 2 minutes a progress line
    # shows the elapsed time and how many resources are still left in each remaining group.
    $pending = [System.Collections.Generic.List[object]]::new(); $accepted | ForEach-Object { $pending.Add($_) }
    $start = Get-Date; $lastNote = Get-Date; $timeout = 60; $lastPoll = Get-Date
    while ($pending.Count) {
        Start-Sleep -Seconds 30
        Write-SleepNote $lastPoll; $lastPoll = Get-Date
        foreach ($g in @($pending)) {
            if ((& az group exists -n $g.rg --subscription $g.sub) -eq 'false') {
                Write-Ok "$($g.rg) deleted ($([int]((Get-Date) - $start).TotalMinutes) min)"
                $pending.Remove($g) | Out-Null
            }
        }
        $minutes = [int]((Get-Date) - $start).TotalMinutes
        if ($pending.Count -and $minutes -ge $timeout) {
            foreach ($g in $pending) {
                Write-Warn "$($g.rg) is still being deleted after $timeout min"
                $script:problems.Add("Resource group $($g.rg) was not deleted within $timeout minutes")
            }
            return
        }
        if ($pending.Count -and ((Get-Date) - $lastNote).TotalMinutes -ge 2) {
            $status = @(foreach ($g in $pending) {
                    $left = & az resource list -g $g.rg --subscription $g.sub --query 'length([])' -o tsv --only-show-errors 2>$null
                    if ($LASTEXITCODE -eq 0 -and "$left" -match '^\d+$') { "$($g.rg) ($left resources left)" } else { $g.rg }
                })
            Write-Host "    ..  $minutes min: deleting $($status -join ', ')"
            $lastNote = Get-Date
        }
    }
}
$networkRgs = @($targets | Where-Object spokeMode -eq 'new' | ForEach-Object { $_.networkRg })
$wave1 = @($groups | Where-Object { $_.rg -notin $networkRgs -and $_.rg -ne $plan.hub.resourceGroup -and $_.rg -ne $plan.monitoring.resourceGroup })
$wave2 = @($groups | Where-Object { $_ -notin $wave1 })
Remove-Groups $wave1 'Foundry, data, operations and gateway resource groups'

Write-Step 'Purge the Foundry accounts (releases the agent subnet)'
foreach ($e in $targets) {
    $deleted = Get-DeletedFoundryAccounts $e.subscriptionId
    # A purge an earlier run started (for example one interrupted by sleep) shows as 'Deleting': Azure refuses a
    # second purge until it ends (RequestConflict). It releases the subnet on its own; the wait below covers it.
    $purging = @(Invoke-AzCli cognitiveservices account list-deleted --subscription $e.subscriptionId --query "[?properties.provisioningState=='Deleting'].name" -AllowFailure | Where-Object { $_ })
    Remove-FoundryAccounts @(foreach ($name in $e.agentsAccount, $e.modelsAccount) {
            if ($name -in $deleted) { @{ name = $name; sub = $e.subscriptionId; region = $e.region; rg = $e.aiRg; purging = ($name -in $purging) } }
        })
}
foreach ($e in $targets) {
    $agentSubnet = if ($e.spokeMode -eq 'new') { "$($e.vnetId)/subnets/snet-agent" } else { Get-Value $e.existingSubnets 'agent.id' "$($e.vnetId)/subnets/snet-agent" }
    Wait-SubnetReleased $agentSubnet "the agent subnet of $($e.name)"
    if (-not $plan.gateway.shared) {
        $gatewaySubnet = if ($e.spokeMode -eq 'new') { "$($e.vnetId)/subnets/snet-aigw" } else { Get-Value $e.existingSubnets 'gateway.id' "$($e.vnetId)/subnets/snet-aigw" }
        Wait-SubnetReleased $gatewaySubnet "the AI Gateway subnet of $($e.name)"
    }
}
# A shared gateway's subnet in a VNet that isn't deleted with the gateway resource group (hub, or your own VNet).
if ($All -and $plan.gateway.shared -and -not ($plan.gateway.placement -eq 'dedicated' -and $plan.gateway.networkMode -eq 'new')) {
    Wait-SubnetReleased $plan.gateway.subnetId 'the AI Gateway subnet'
}
Remove-Groups $wave2 'Network, hub and monitoring resource groups'

# ---- Subnets the landing zone created in existing VNets, then their NSGs and route tables ---------------------
foreach ($sn in $createdSubnets) {
    $vnetName = Split-Path $sn.vnetId -Leaf
    $parts = $sn.vnetId.Split('/'); $sub = $parts[2]; $rg = $parts[4]
    if (-not (Invoke-AzCli network vnet subnet show --ids "$($sn.vnetId)/subnets/$($sn.name)" --query id -AllowFailure)) { continue }
    if (Invoke-Removal "Deleted subnet $($sn.name) from $vnetName" "Could not delete subnet $($sn.name) from $vnetName" {
            az network vnet subnet delete --ids "$($sn.vnetId)/subnets/$($sn.name)" --only-show-errors }) {
        foreach ($r in @(
                @{ id = "/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Network/networkSecurityGroups/nsg-$vnetName-$($sn.name)" },
                @{ id = "/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Network/routeTables/rt-$vnetName-$($sn.name)" })) {
            if (Invoke-AzCli resource show --ids $r.id --query id -AllowFailure) { Remove-Ids @($r.id) }
        }
    }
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
        # Purge protection (features.keyVaultPurgeProtection) makes a purge impossible by design: not a problem, just say so.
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

# Resource groups Azure creates for some resources and doesn't always remove with them: the Container Apps
# environment's ME_<environment>_<resource group>_<region>, and Application Insights' ai_<name>_<id>_managed. Matched
# by this landing zone's exact names, so nothing else is touched.
Write-Step 'Resource groups Azure created for these resources'
$patterns = @(foreach ($e in $targets) { "ME_*_$($e.aiRg)_*"; "ai_$($e.appInsightsName)_*_managed" })
$gatewayAppInsights = "$($plan.monitoring.gatewayAppInsights)"
if ($All -and $gatewayAppInsights) { $patterns += "ai_$($gatewayAppInsights)_*_managed" }
$leftovers = @(foreach ($s in @($groups | ForEach-Object { $_.sub } | Select-Object -Unique)) {
        foreach ($n in @(Invoke-AzCli group list --subscription $s --query '[].name' -AllowFailure)) {
            if (@($patterns | Where-Object { $n -like $_ }).Count) { [pscustomobject]@{ rg = $n; sub = $s } }
        }
    })
if (-not $leftovers.Count) { Write-Ok 'None left' }
foreach ($g in $leftovers) {
    Invoke-Removal "Deletion of $($g.rg) started (Azure created it for this landing zone)" "Could not delete resource group $($g.rg)" { az group delete -n $g.rg --subscription $g.sub --yes --no-wait --only-show-errors } | Out-Null
}

Write-Host ''
if ($problems.Count) {
    Write-Host "Removal finished with $($problems.Count) problem(s) to check:" -ForegroundColor Yellow
    $problems | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
    exit 1
}
Write-Host 'Removal complete.' -ForegroundColor Green
