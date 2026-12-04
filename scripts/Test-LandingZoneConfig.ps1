<#
.SYNOPSIS
Pre-check: validates config/landing-zone.yaml and the target Azure environment before anything is deployed.
Nothing is created or changed. Ends with PASS, or a list of what to fix.

  Configuration  required values for each choice, valid modes, name lengths
  Address plan   no overlap between hub, gateway VNet and spokes; subnets inside their VNets; sizes
  Existing       existing hub, DNS zone resource group and spoke VNets/subnets exist; delegations
  Access         you can deploy and assign roles in every subscription the file names
  Region         AI Gateway is offered; VM capacity for the jumpbox; model quota per environment
  Firewall       for an existing hub: the rules the AI Gateway and the spokes need

.EXAMPLE
./scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml
#>
param(
    [string]$Config = "$PSScriptRoot/../config/landing-zone.yaml",
    [switch]$SkipAzureChecks
)
. "$PSScriptRoot/common.ps1"
. "$PSScriptRoot/lib/Config.ps1"
. "$PSScriptRoot/lib/Layers.ps1"

$errors = [System.Collections.Generic.List[string]]::new()
$warnings = [System.Collections.Generic.List[string]]::new()
function Add-Error([string]$m) { $script:errors.Add($m); Write-Host "    XX  $m" -ForegroundColor Red }
function Add-Warning([string]$m) { $script:warnings.Add($m); Write-Warn $m }
function Test-Guid([string]$v) { return $v -match '^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$' }

Write-Step "Configuration: $Config"
try { $plan = Get-LandingZonePlan -Path $Config } catch { Add-Error $_.Exception.Message; exit 1 }
$cfg = $plan.raw
$missing = @(Get-MissingEnvVars)
if ($missing.Count) {
    Add-Error "These variables are used by the configuration but not set: $($missing -join ', '). Fill them in config/landing-zone.env (copy config/landing-zone.env.example) or set them in this session."
} elseif (Test-Path (Join-Path (Split-Path $Config) 'landing-zone.env')) {
    Write-Ok 'Values loaded from config/landing-zone.env'
}

if ($plan.workload -notmatch '^[a-z0-9]{2,6}$') { Add-Error "workload '$($plan.workload)' must be 2-6 lowercase letters or digits." }
if (-not (Test-Guid "$($plan.tenantId)")) { Add-Error 'tenantId is missing or not a GUID (set AILZ_TENANT_ID or write it in the file).' }
if (-not $plan.environments.Count) { Add-Error 'No environment is enabled.' }

# ---- Hub ----------------------------------------------------------------------------------------------------
switch ($plan.hub.mode) {
    'new' {
        if (-not (Test-Guid "$($plan.hub.subscriptionId)")) { Add-Error 'hub.new.subscriptionId is missing or not a GUID.' }
        if ((Get-CidrRange $plan.hub.addressSpace).Bits -gt 22) { Add-Error "hub.new.addressSpace $($plan.hub.addressSpace) must be /22 or larger." }
    }
    'existing' {
        if (-not $plan.hub.vnetId) { Add-Error 'hub.existing.vnetId is required.' }
        if (-not $plan.hub.firewallPrivateIp) { Add-Error 'hub.existing.firewallPrivateIp is required (spokes route 0.0.0.0/0 to it).' }
        if (-not $plan.hub.dnsZonesResourceGroupId) { Add-Error 'hub.existing.privateDnsZonesResourceGroupId is required.' }
    }
}
Write-Ok "Hub: $($plan.hub.mode)"

# ---- Gateway ------------------------------------------------------------------------------------------------
$g = $plan.gateway
if ($g.placement -notin 'hub', 'dedicated', 'perEnvironment') { Add-Error "aiGateway.placement must be hub, dedicated or perEnvironment." }
if ($plan.hub.mode -eq 'none' -and $g.placement -ne 'perEnvironment') { Add-Error 'Without a hub (hub.mode none), aiGateway.placement must be perEnvironment.' }
if ($g.shared) {
    if ($g.name.Length -gt 24) { Add-Error "AI Gateway name '$($g.name)' is longer than 24 characters." }
    if (-not (Test-Guid "$($g.subscriptionId)")) { Add-Error 'The AI Gateway subscription is missing (hub placement: the hub subscription; dedicated: aiGateway.dedicated.subscriptionId).' }
    if ($g.placement -eq 'hub' -and $plan.hub.mode -eq 'existing' -and -not $g.subnetPrefix) {
        Add-Error 'aiGateway.hub.subnetAddressPrefix is required for an existing hub: a free /24 (min /27) in the hub VNet.'
    }
    if ($g.placement -eq 'hub' -and $plan.hub.mode -eq 'new' -and -not (Test-CidrContains $plan.hub.addressSpace $g.subnetPrefix)) {
        Add-Error "The gateway subnet $($g.subnetPrefix) is not inside the hub $($plan.hub.addressSpace)."
    }
    if ($g.placement -eq 'dedicated' -and $g.networkMode -eq 'existing') {
        if (-not $g.vnetId) { Add-Error 'aiGateway.dedicated.network.vnetId is required with network mode existing.' }
        if (-not $g.subnetPrefix) {
            Add-Warning 'aiGateway.dedicated.network.subnetAddressPrefix is empty, so the subnet must already exist. Set it anyway: the hub firewall rule for the gateway (TCP 6380, token limits) needs the range.'
        }
    }
}
if ($g.inboundPrivateEndpoint) {
    Add-Error 'aiGateway.inboundPrivateEndpoint is not supported yet (preview; the deployment would ignore it). Remove it or set it to false.'
}
if ($g.placement -eq 'perEnvironment') {
    foreach ($e in $plan.environments) {
        if ($e.gatewayName.Length -gt 24) {
            Add-Error "AI Gateway name '$($e.gatewayName)' for $($e.name) is longer than 24 characters: shorten workload or the environment name, or use a region in the short-name list in scripts/lib/Config.ps1."
        }
    }
}
Write-Ok "AI Gateway: $($g.placement)$(if ($g.shared) { " ($($g.name) in $($g.resourceGroup))" })"

# ---- Monitoring ---------------------------------------------------------------------------------------------
if (-not (Test-Guid "$($plan.monitoring.subscriptionId)")) {
    Add-Error 'The monitoring subscription is missing or not a GUID: set monitoring.subscriptionId (empty means the AI Gateway, hub or first environment subscription, so check those too).'
} else { Write-Ok "Monitoring: $($plan.monitoring.resourceGroup) in $($plan.monitoring.region)" }

# ---- Environments -------------------------------------------------------------------------------------------
$ranges = @()
if ($plan.hub.addressSpace) { $ranges += [pscustomobject]@{ owner = 'hub'; cidr = $plan.hub.addressSpace } }
if ($g.placement -eq 'dedicated' -and $g.addressSpace) { $ranges += [pscustomobject]@{ owner = 'AI Gateway VNet'; cidr = $g.addressSpace } }
foreach ($e in $plan.environments) {
    $p = "environments.$($e.name)"
    if (-not (Test-Guid "$($e.subscriptionId)")) { Add-Error "$p.subscriptionId is missing or not a GUID." }
    if ($e.spokeMode -eq 'new') {
        if (-not $e.addressSpace) { Add-Error "$p.spoke.addressSpace is required." }
        elseif ((Get-CidrRange $e.addressSpace).Bits -gt 21) { Add-Error "$p.spoke.addressSpace $($e.addressSpace) must be /21 or larger." }
    } else {
        if (-not $e.vnetId) { Add-Error "$p.spoke.existing.vnetId is required." }
        # agent and privateEndpoints always; gateway with a gateway of its own; jumpbox when the jumpbox is on.
        $needed = @('agent', 'privateEndpoints')
        if ($g.placement -eq 'perEnvironment') { $needed += 'gateway' }
        if ([bool](Get-Value $e.features 'jumpbox' $false)) { $needed += 'jumpbox' }
        foreach ($k in $needed) {
            $s = Get-Value $e.existingSubnets $k @{}
            if (-not (Get-Value $s 'id') -and -not (Get-Value $s 'addressPrefix')) { Add-Error "$p.spoke.existing.subnets.$k needs an id or an addressPrefix." }
        }
    }
    if ($e.addressSpace) { $ranges += [pscustomobject]@{ owner = "$($e.name) spoke"; cidr = $e.addressSpace } }
    foreach ($m in 'primary', 'failover', 'embeddings') {
        if (-not (Get-Value $e.models "$m.deploymentName")) { Add-Error "$p.foundry.models.$m is incomplete." }
    }
    if ($e.modelsAccount.Length -gt 64 -or $e.agentsAccount.Length -gt 64) { Add-Error "$p Foundry account names must be 64 characters or less." }
    if ($e.name -eq 'prod' -and [bool](Get-Value $e.features 'testAliases' $false)) { Add-Warning 'environments.prod.features.testAliases is on. Turn it off in production.' }
    Write-Ok "Environment $($e.name): $($e.spokeMode) spoke $($e.addressSpace), $($e.region), models $($e.modelsAccount)"
}

Write-Step 'Address plan'
for ($i = 0; $i -lt $ranges.Count; $i++) {
    for ($j = $i + 1; $j -lt $ranges.Count; $j++) {
        if (Test-CidrOverlap $ranges[$i].cidr $ranges[$j].cidr) { Add-Error "Address overlap: $($ranges[$i].owner) $($ranges[$i].cidr) and $($ranges[$j].owner) $($ranges[$j].cidr)." }
    }
}
if (-not ($errors | Where-Object { $_ -like 'Address overlap*' })) { Write-Ok "No overlap across $($ranges.Count) ranges: $(($ranges | ForEach-Object { "$($_.owner) $($_.cidr)" }) -join '; ')" }

if ($SkipAzureChecks -or $errors.Count) {
    Write-Host ''
    if ($errors.Count) { Write-Host "Pre-check FAILED: $($errors.Count) error(s) to fix." -ForegroundColor Red; exit 1 }
    Write-Host 'Configuration checks passed (Azure checks skipped).' -ForegroundColor Green; exit 0
}

# ---- Azure: access ------------------------------------------------------------------------------------------
Write-Step 'Access'
$account = Invoke-AzCli account show
if ($plan.tenantId -and $account.tenantId -ne $plan.tenantId) { Add-Error "You are signed in to tenant $($account.tenantId), not $($plan.tenantId). Run az login --tenant $($plan.tenantId)." }
$me = (Get-DeployerIdentity).id   # no Microsoft Graph permission needed for a pipeline identity
# @( ) keeps a list even with one subscription; otherwise $subs[0] is the first character of the ID.
$subs = @(@($plan.hub.subscriptionId, $g.subscriptionId, $plan.monitoring.subscriptionId) + @($plan.environments | ForEach-Object subscriptionId) |
    Where-Object { $_ } | Select-Object -Unique)
foreach ($s in $subs) {
    # A failed lookup (a brief Azure or sign-in error) must not read as "no roles": retry, then report it as such.
    $roles = $null; $lookupError = ''
    foreach ($try in 1..3) {
        try { $roles = @(Invoke-AzCli role assignment list --assignee $me --subscription $s --include-inherited --include-groups --query '[].roleDefinitionName'); break }
        catch { $lookupError = $_.Exception.Message; if ($try -lt 3) { Start-Sleep -Seconds 5 } }
    }
    if ($null -eq $roles) {
        Add-Error "Subscription $s : could not read your role assignments (after 3 tries). Run the pre-check again; if it repeats, check az login. Error: $(($lookupError -split "`n")[0])"
        continue
    }
    $canDeploy = $roles -contains 'Owner' -or $roles -contains 'Contributor'
    $canAssign = $roles -contains 'Owner' -or $roles -contains 'User Access Administrator' -or $roles -contains 'Role Based Access Control Administrator'
    if ($canDeploy -and $canAssign) { Write-Ok "Subscription $s : $(($roles | Select-Object -Unique) -join ', ')" }
    else { Add-Error "Subscription $s : you need Owner, or Contributor plus Role Based Access Control Administrator (found: $(($roles | Select-Object -Unique) -join ', '))." }
}

# ---- Azure: existing resources ------------------------------------------------------------------------------
if ($plan.hub.mode -eq 'new') {
    Write-Step 'New hub'
    $conflict = Get-HubOwnerConflict $plan
    if ($conflict) { Add-Error $conflict } else { Write-Ok "$($plan.hub.resourceGroup)/$($plan.hub.vnetName) is free or already this landing zone's" }
}
if ($plan.hub.mode -eq 'existing') {
    Write-Step 'Existing hub'
    $hubVnet = Invoke-AzCli network vnet show --ids $plan.hub.vnetId -AllowFailure
    if (-not $hubVnet) { Add-Error "Hub VNet not found: $($plan.hub.vnetId)" } else { Write-Ok "Hub VNet $($hubVnet.name) ($($hubVnet.addressSpace.addressPrefixes -join ', '))" }
    $zones = @(Invoke-AzCli network private-dns zone list --subscription $plan.hub.dnsZonesResourceGroupId.Split('/')[2] -g $plan.hub.dnsZonesResourceGroupId.Split('/')[4] --query '[].name' -AllowFailure)
    $needed = 'privatelink.cognitiveservices.azure.com', 'privatelink.openai.azure.com', 'privatelink.services.ai.azure.com', 'privatelink.documents.azure.com',
        'privatelink.search.windows.net', 'privatelink.blob.core.windows.net', 'privatelink.vaultcore.azure.net', 'privatelink.azconfig.io', 'privatelink.azurecr.io'
    $missing = $needed | Where-Object { $zones -notcontains $_ }
    if ($missing) { Add-Error "Private DNS zones missing in $($plan.hub.dnsZonesResourceGroupId): $($missing -join ', ')" } else { Write-Ok 'All 9 private DNS zones exist' }
    Add-Warning 'Existing hub: make sure the hub firewall allows, from the spokes and the AI Gateway subnet: TCP 443 to AzureCloud, AzureActiveDirectory, AzureFrontDoor.FirstParty; TCP 6380 to AzureCloud (AI Gateway token counters); the FQDN list in infra/network/firewall.bicep; with placement dedicated, SNAT for private ranges. See docs/03-precheck.md.'
}
foreach ($e in ($plan.environments | Where-Object { $_.spokeMode -eq 'existing' })) {
    Write-Step "Existing spoke for $($e.name)"
    $v = Invoke-AzCli network vnet show --ids $e.vnetId -AllowFailure
    if (-not $v) { Add-Error "Spoke VNet not found: $($e.vnetId)"; continue }
    Write-Ok "$($v.name) ($($v.addressSpace.addressPrefixes -join ', '))"
    $agentId = Get-Value $e.existingSubnets 'agent.id'
    if ($agentId) {
        $sn = Invoke-AzCli network vnet subnet show --ids $agentId -AllowFailure
        if (-not $sn) { Add-Error "Agent subnet not found: $agentId" }
        elseif (-not ($sn.delegations | Where-Object { $_.serviceName -eq 'Microsoft.App/environments' })) { Add-Error "Agent subnet $($sn.name) must be delegated to Microsoft.App/environments." }
    }
}

# ---- Azure: region and capacity -----------------------------------------------------------------------------
Write-Step 'Regions, capacity and quota'
# Only regions that host a gateway: the shared gateway's, or every environment's with perEnvironment placement.
$regions = @($(if ($g.shared) { @($g.region) } else { @($plan.environments | ForEach-Object region) }) | Where-Object { $_ } | Select-Object -Unique)
$gwRegions = Invoke-AzCli provider show -n Microsoft.ApiManagement --subscription $subs[0] --query "resourceTypes[?resourceType=='aigateways'].locations | [0]"
$gwNorm = @($gwRegions | ForEach-Object { ($_ -replace ' ', '').ToLower() })
foreach ($r in $regions) {
    if ($gwNorm -contains $r.ToLower()) { Write-Ok "AI Gateway is offered in $r" } else { Add-Error "AI Gateway is not offered in $r." }
}
foreach ($e in $plan.environments) {
    $usage = Invoke-AzCli cognitiveservices usage list -l $e.region --subscription $e.subscriptionId -AllowFailure
    $need = @{}
    foreach ($m in 'primary', 'failover', 'embeddings') {
        $model = $e.models[$m]
        $key = "OpenAI.$($model.skuName).$($model.modelName)"
        $need[$key] = [int]$(if ($need.ContainsKey($key)) { $need[$key] } else { 0 }) + [int]$model.capacity
    }
    # Environments in the same subscription and region share quota.
    $same = @($plan.environments | Where-Object { $_.subscriptionId -eq $e.subscriptionId -and $_.region -eq $e.region })
    foreach ($key in $need.Keys) {
        $total = 0
        foreach ($o in $same) { foreach ($m in 'primary', 'failover', 'embeddings') { if ("OpenAI.$($o.models[$m].skuName).$($o.models[$m].modelName)" -eq $key) { $total += [int]$o.models[$m].capacity } } }
        $row = $usage | Where-Object { $_.name.value -eq $key }
        if (-not $row) { Add-Error "$($e.name): no quota entry $key in $($e.region)."; continue }
        $free = [double]$row.limit - [double]$row.currentValue
        if ($free -ge $total) { Write-Ok "$($e.name): $key needs $total (all environments in this subscription and region), $free free" }
        else { Add-Error "$($e.name): $key needs $total, only $free free in $($e.region). Lower capacity or request quota." }
    }
    if ([bool](Get-Value $e.features 'jumpbox' $false)) {
        $size = $e.jumpboxVmSize
        $sku = Invoke-AzCli vm list-skus -l $e.region --size $size --resource-type virtualMachines --subscription $e.subscriptionId --query "[?name=='$size'] | [0]" -AllowFailure
        if (-not $sku) { Add-Error "$($e.name): VM size $size is not offered in $($e.region) for this subscription. Set jumpbox.vmSize." }
        elseif ($sku.restrictions) {
            $alternatives = @(Get-AvailableJumpboxSizes $e.region $e.subscriptionId)
            $hint = if ($alternatives.Count) { "Set environments.$($e.name).jumpbox.vmSize to one that is available, for example $($alternatives -join ', ')." } else { 'Pick another jumpbox.vmSize or region.' }
            Add-Error "$($e.name): VM size $size is restricted in $($e.region) ($($sku.restrictions[0].reasonCode)). $hint"
        }
        else { Write-Ok "$($e.name): jumpbox size $size is available" }
    }
}

Write-Host ''
if ($warnings.Count) { Write-Host "$($warnings.Count) warning(s) to review." -ForegroundColor Yellow }
if ($errors.Count) { Write-Host "Pre-check FAILED: $($errors.Count) error(s) to fix before deploying." -ForegroundColor Red; exit 1 }
Write-Host 'Pre-check PASSED. Next: ./scripts/Deploy-LandingZone.ps1 -Config <file> -WhatIf' -ForegroundColor Green
