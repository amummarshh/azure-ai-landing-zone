<#
.SYNOPSIS
Pre-check: validates a deployment's landing-zone.yaml (deployments/<name>/) and the target Azure environment before
anything is deployed.
Nothing is created or changed. Ends with PASS, or a list of what to fix.

  Configuration  required values for each choice, valid modes, name lengths
  Address plan   no overlap between hub, gateway VNet and spokes; subnets inside their VNets; sizes
  Existing       existing hub, DNS zone resource group and spoke VNets/subnets exist; delegations
  Access         you can deploy and assign roles in every subscription the file names
  Region         AI Gateway is offered; VM capacity for the jumpbox; model quota per environment
  Resources      every deployable resource: offered, allowed, names free, quota, and capacity
  Firewall       for an existing hub: the rules the AI Gateway and the spokes need

When something has no capacity or quota (AI Search, Cosmos DB, the jumpbox size, model quota), the pre-check looks for
alternatives in order (other regions, sizes, deployment types or capacity) and asks you to confirm each one it finds.
A confirmed alternative is written to the configuration file. If you decline them all, the pre-check fails and says how
to request capacity. AI Search capacity can only be found by creating a service: the pre-check creates a temporary one
and deletes it (a few cents, about 3 minutes per region; skipped once AI Search is deployed).

Nothing else is created or changed.

.PARAMETER NonInteractive
Don't ask: report the first alternative found as an error with the value to set (pipelines are always non-interactive).

.PARAMETER AcceptAlternatives
With -NonInteractive (pipelines): use the first alternative found instead of failing, and save it in the file. The
pipeline keeps the changed file with the run; commit it to your repository, or the next run finds it again.

.PARAMETER SkipCapacityTest
Don't create the temporary AI Search service.

.EXAMPLE
./scripts/Test-LandingZoneConfig.ps1 -Config contoso
#>
param(
    [string]$Config = '',
    [switch]$SkipAzureChecks,
    [switch]$NonInteractive,
    [switch]$AcceptAlternatives,
    [switch]$SkipCapacityTest
)
. "$PSScriptRoot/common.ps1"
. "$PSScriptRoot/lib/Config.ps1"
$Config = Resolve-LandingZoneConfigPath $Config   # a deployment name (deployments/<name>/) or a .yaml path
. "$PSScriptRoot/lib/Layers.ps1"
. "$PSScriptRoot/lib/Checks.ps1"

$errors = [System.Collections.Generic.List[string]]::new()
$warnings = [System.Collections.Generic.List[string]]::new()
function Add-Error([string]$m) { $script:errors.Add($m); Write-Host "    XX  $m" -ForegroundColor Red }
function Add-Warning([string]$m) { $script:warnings.Add($m); Write-Warn $m }
function Test-Guid([string]$v) { return $v -match '^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$' }
$interactive = -not $NonInteractive -and (Test-Interactive)

function Resolve-Alternative {
    <#
    The configured value failed ($Problem). Try each option in order; for each one that works, ask to use it. A yes
    writes it to the configuration file and returns the option. When every option fails or is declined, add an error
    with $Advice (how to get capacity) and return $null. Non-interactive: report the first working option as an error.
    Option: @{ name = 'centralus'; check = { param($o) @{ ok = $true/$false/$null; detail = '...' } }; save = @(@{ keys = @(...); value = '...' }) }
    check gets the option itself (scriptblocks see variables when they run, not when they were made).
    #>
    param([string]$Label, [string]$Problem, [object[]]$Options, [string]$Advice)
    Write-Warn "${Label}: $Problem. Looking for an alternative."
    $declined = @(); $failed = @()
    foreach ($o in $Options) {
        $r = & $o.check $o
        if ($r.ok -ne $true) {
            $failed += "$($o.name) ($($r.detail))"
            Write-Host "    ..  $($o.name): $($r.detail)"
            continue
        }
        $saves = ($o.save | ForEach-Object { "$($_.keys -join '.') = $($_.value)" }) -join '; '
        if (-not $interactive -and $AcceptAlternatives) {
            try { foreach ($item in $o.save) { Write-Ok "Saved (-AcceptAlternatives): $(Set-ConfigValue -Path $Config -Keys $item.keys -Value $item.value)" } }
            catch { Add-Error "${Label}: $($o.name) works, but it couldn't be saved: $($_.Exception.Message) Set $saves yourself and run the pre-check again."; return $null }
            if ($env:TF_BUILD) { Write-Host "##vso[task.logissue type=warning]${Label}: $Problem. Used $($o.name) instead and set $saves. Commit this change to $Config." }
            return $o
        }
        if (-not $interactive) {
            Add-Error "${Label}: $Problem. $($o.name) works ($($r.detail)): set $saves in $Config, or run the pre-check in a terminal to confirm it."
            return $null
        }
        Write-Host "    ->  $($o.name): $($r.detail)" -ForegroundColor Cyan
        $answer = Read-Host "        Use it? This sets $saves in $Config. [y] yes / [n] no, look for another"
        if ($answer -match '^\s*y(es)?\s*$') {
            try { foreach ($item in $o.save) { Write-Ok "Saved: $(Set-ConfigValue -Path $Config -Keys $item.keys -Value $item.value)" } }
            catch { Add-Error "${Label}: you chose $($o.name), but it couldn't be saved: $($_.Exception.Message) Set $saves yourself and run the pre-check again."; return $null }
            return $o
        }
        $declined += $o.name
    }
    $tried = @()
    if ($failed.Count) { $tried += "not available: $($failed -join ', ')" }
    if ($declined.Count) { $tried += "declined: $($declined -join ', ')" }
    if (-not $Options.Count) { $tried += 'no alternative to try' }
    Add-Error "${Label}: $Problem, and no alternative was accepted ($($tried -join '; ')). Don't deploy yet: $Advice"
    return $null
}

Write-Step "Configuration: $Config"
try { $plan = Get-LandingZonePlan -Path $Config } catch { Add-Error $_.Exception.Message; exit 1 }
$cfg = $plan.raw
$missing = @(Get-MissingEnvVars)
if ($missing.Count) {
    Add-Error "These variables are used by the configuration but not set: $($missing -join ', '). Fill them in $(Get-EnvFilePath $Config) or set them in this session."
} elseif (Test-Path (Get-EnvFilePath $Config)) {
    Write-Ok "Values loaded from $(Get-EnvFilePath $Config)"
}

if ($plan.workload -notmatch '^[a-z0-9]{2,6}$') { Add-Error "workload '$($plan.workload)' must be 2-6 lowercase letters or digits." }
if (-not (Test-Guid "$($plan.tenantId)")) { Add-Error 'tenantId is missing or not a GUID (set AILZ_TENANT_ID or write it in the file).' }

# ---- Other deployments ----------------------------------------------------------------------------------------------
# Resource names come from the workload name, so two configurations with the same workload in the same subscription
# would deploy, change and delete the same resources. Each deployment folder needs its own workload name there.
$mySubs = @(@($plan.hub.subscriptionId, $plan.gateway.subscriptionId, $plan.monitoring.subscriptionId) + @($plan.environments | ForEach-Object { $_.subscriptionId }) |
        Where-Object { $_ } | ForEach-Object { "$_".ToLower() } | Sort-Object -Unique)
$otherConfigs = @(Get-DeploymentConfigs | ForEach-Object { $_.path })
$legacyConfig = Join-Path (Get-RepoRoot) 'config/landing-zone.yaml'
if (Test-Path $legacyConfig) { $otherConfigs += (Resolve-Path $legacyConfig).Path }
$otherConfigs = @($otherConfigs | Where-Object { $_ -ne $plan.source })
$sameWorkload = 0
foreach ($other in $otherConfigs) {
    $id = Get-ConfigIdentity $other
    if ($id.workload -ne $plan.workload) { continue }
    $sameWorkload++
    $shared = @($id.subscriptions | Where-Object { $_ -in $mySubs })
    if ($shared.Count) {
        Add-Error "Workload '$($plan.workload)' is also used by $(Get-DeploymentLabel $other) in subscription $($shared -join ', '): both would deploy, change and delete the same resources. Give this deployment another workload name. (If that file is an old copy of this one, delete it.)"
    } elseif ($id.unresolved) {
        Add-Warning "$(Get-DeploymentLabel $other) also uses workload '$($plan.workload)', and some of its subscription IDs are not in its landing-zone.env, so they could not be compared. Make sure the two deployments use different subscriptions or different workload names."
    }
}
if (-not $sameWorkload) { Write-Ok "Workload '$($plan.workload)' is not used by any other deployment ($($otherConfigs.Count) other configuration(s) checked)" }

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
    # Key Vault purge protection: off unless set to true.
    $kvProtect = Get-Value $e.features 'keyVaultPurgeProtection' $null
    if ($null -eq $kvProtect) { Write-Ok "$($e.name): Key Vault purge protection off (the default; set features.keyVaultPurgeProtection: false to write it explicitly)" }
    elseif ([bool]$kvProtect) { Add-Warning "$p.features.keyVaultPurgeProtection is true: a deleted Key Vault keeps its name for 7 days, nobody can purge it earlier, and it can never be turned off again." }
    else { Write-Ok "$($e.name): Key Vault purge protection off (deleting the landing zone purges the vault)" }
    # More chat models, and the chat-auto alias (automatic model selection, AI Gateway preview).
    $additional = @(@(Get-Value $e.models 'additional' @()) | Where-Object { $_ })
    $names = @(@('primary', 'failover', 'embeddings' | ForEach-Object { "$(Get-Value $e.models "$_.deploymentName")" }) + @($additional | ForEach-Object { "$($_.deploymentName)" }))
    foreach ($a in $additional) {
        foreach ($f in 'deploymentName', 'modelName', 'modelVersion', 'skuName', 'capacity') { if (-not (Get-Value $a $f)) { Add-Error "$p.foundry.models.additional: an entry has no $f." } }
    }
    $dupes = @($names | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name })
    if ($dupes.Count) { Add-Error "$p.foundry.models: deployment names must be unique ($($dupes -join ', '))." }
    if ([bool](Get-Value $e.features 'autoModelSelection' $false)) {
        $obj = "$($e.autoModelSelection.objective)"; $prec = "$($e.autoModelSelection.precedence)"
        if ($obj -cnotin 'Balanced', 'Quality', 'Cost') { Add-Error "$p.autoModelSelection.objective must be Balanced, Quality or Cost (case-sensitive), not '$obj'." }
        if ($prec -cnotin 'modelFirst', 'prioritiesFirst') { Add-Error "$p.autoModelSelection.precedence must be modelFirst or prioritiesFirst, not '$prec'." }
        if (-not $additional.Count) { Add-Warning "$p.features.autoModelSelection is on but foundry.models.additional is empty: chat-auto has only $(Get-Value $e.models 'primary.modelName') to choose from." }
        # Model router's pool (Microsoft Learn, model router 2025-11-18, November 2026): OpenAI chat models only here,
        # because every model behind one alias must share the API format.
        $pool = 'gpt-6.1-terra', 'gpt-6.1-sol', 'gpt-6-luna', 'gpt-6-sol', 'gpt-6-astra', 'gpt-5.6-luna', 'gpt-5.6-sol', 'gpt-5.6-terra', 'gpt-5.5',
            'gpt-5.4-mini', 'gpt-5.4-nano', 'gpt-5.4', 'gpt-5.2', 'gpt-5.1', 'gpt-5', 'gpt-5-mini', 'gpt-5-nano', 'gpt-4.1', 'gpt-4.1-mini',
            'gpt-4.1-nano', 'gpt-4o', 'gpt-4o-mini'
        $chatModels = @(@("$(Get-Value $e.models 'primary.modelName')") + @($additional | ForEach-Object { "$($_.modelName)" })) | Select-Object -Unique
        $unknown = @($chatModels | Where-Object { $_ -notin $pool })
        if ($unknown.Count) { Add-Warning "$p chat-auto: $($unknown -join ', ') isn't in model router's pool as of November 2026 (learn.microsoft.com/azure/foundry/openai/concepts/model-router-models). Model router can't pick it." }
        else { Write-Ok "$($e.name): chat-auto ($obj) chooses among $($chatModels -join ', ')" }
    }
    if ($e.modelsAccount.Length -gt 64 -or $e.agentsAccount.Length -gt 64) { Add-Error "$p Foundry account names must be 64 characters or less." }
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
$modelSlots = 'primary', 'failover', 'embeddings'
$skuMeaning = @{ GlobalStandard = 'processed in any Azure region'; DataZoneStandard = 'processed within the data zone, for example the US or the EU' }
function Get-ModelKey($Model) { return "OpenAI.$($Model.skuName).$($Model.modelName)" }
function Get-ModelNeed([object[]]$Envs, [string]$Key) {
    # Capacity the landing zone asks for under one quota key, across the environments that share the quota.
    $n = 0
    foreach ($o in $Envs) {
        foreach ($slot in $modelSlots) { if ((Get-ModelKey $o.models[$slot]) -eq $Key) { $n += [int]$o.models[$slot].capacity } }
        foreach ($a in @(@(Get-Value $o.models 'additional' @()) | Where-Object { $_ })) { if ((Get-ModelKey $a) -eq $Key) { $n += [int]$a.capacity } }
        # Test aliases (default on) add a capacity-1 copy of the primary model for the failover test.
        if ([bool](Get-Value $o.features 'testAliases' $true) -and (Get-ModelKey $o.models.primary) -eq $Key) { $n += 1 }
    }
    return $n
}
$ownModelUse = @{}   # per subscription|region: capacity this landing zone's own deployments already use, per quota key
function Get-ModelFree($Usage, [string]$Key, [object[]]$Envs) {
    # Free quota for a key, counting this landing zone's own deployments as free (a rerun redeploys them). $null: no quota entry.
    $row = @($Usage) | Where-Object { $_ -and $_.name.value -eq $Key } | Select-Object -First 1
    if (-not $row) { return $null }
    $own = 0
    foreach ($o in $Envs) {
        $cacheKey = "$($o.subscriptionId)|$($o.modelsAccount)"
        if (-not $ownModelUse.ContainsKey($cacheKey)) {
            $ownModelUse[$cacheKey] = @(Invoke-AzCli cognitiveservices account deployment list -g $o.aiRg -n $o.modelsAccount --subscription $o.subscriptionId `
                    --query '[].{sku:sku.name, model:properties.model.name, cap:sku.capacity}' -AllowFailure | Where-Object { $_ })
        }
        foreach ($d in $ownModelUse[$cacheKey]) { if ("OpenAI.$($d.sku).$($d.model)" -eq $Key) { $own += [int]$d.cap } }
    }
    return [double]$row.limit - [double]$row.currentValue + $own
}
function Test-JumpboxSize($Environment, [string]$Size) {
    $sku = Invoke-AzCli vm list-skus -l $Environment.region --size $Size --resource-type virtualMachines --subscription $Environment.subscriptionId --query "[?name=='$Size'] | [0]" -AllowFailure
    if (-not $sku) { return @{ ok = $false; detail = "not offered in $($Environment.region) for this subscription" } }
    if ($sku.restrictions) { return @{ ok = $false; detail = "restricted in $($Environment.region) ($($sku.restrictions[0].reasonCode))" } }
    $h = Get-VmFamilyHeadroom $Environment.subscriptionId $Environment.region $Size
    if ($h -and ($h.familyFree -lt $h.vcpus -or $h.totalFree -lt $h.vcpus)) {
        return @{ ok = $false; detail = "not enough vCPU quota ($($h.vcpus) needed: $($h.familyFree) free in $($h.family), $($h.totalFree) in the region)" }
    }
    return @{ ok = $true; detail = "available$(if ($h) { ", $($h.familyFree) vCPUs free in $($h.family)" })" }
}

foreach ($e in $plan.environments) {
    $usage = Invoke-AzCli cognitiveservices usage list -l $e.region --subscription $e.subscriptionId -AllowFailure
    # Environments in the same subscription and region share quota.
    $same = @($plan.environments | Where-Object { $_.subscriptionId -eq $e.subscriptionId -and $_.region -eq $e.region })
    $extra = @(@(Get-Value $e.models 'additional' @()) | Where-Object { $_ })
    foreach ($key in @(@($modelSlots | ForEach-Object { Get-ModelKey $e.models[$_] }) + @($extra | ForEach-Object { Get-ModelKey $_ }) | Select-Object -Unique)) {
        $total = Get-ModelNeed $same $key
        $free = Get-ModelFree $usage $key $same
        if ($null -ne $free -and $free -ge $total) { Write-Ok "$($e.name): $key needs $total (all environments in this subscription and region), $free free"; continue }

        # Short: offer the other deployment type, then a lower capacity.
        $slots = @($modelSlots | Where-Object { (Get-ModelKey $e.models[$_]) -eq $key })
        if (-not $slots.Count) {
            # Only additional models use this quota: lower their capacity or request quota (no automatic alternative).
            $a = $extra | Where-Object { (Get-ModelKey $_) -eq $key } | Select-Object -First 1
            Add-Error "$($e.name): $(if ($null -eq $free) { "no quota for $key in $($e.region)" } else { "$key needs $total, only $free free in $($e.region)" }). Lower environments.$($e.name).foundry.models.additional ($($a.deploymentName)) capacity, or request quota: Foundry portal > Operate > Quota, or https://aka.ms/oai/stuquotarequest."
            continue
        }
        $model = $e.models[$slots[0]]
        $mine = 0; foreach ($slot in $slots) { $mine += [int]$e.models[$slot].capacity }
        $options = @()
        foreach ($alt in 'GlobalStandard', 'DataZoneStandard') {
            if ($alt -eq $model.skuName) { continue }
            $altKey = "OpenAI.$alt.$($model.modelName)"
            $altFree = Get-ModelFree $usage $altKey $same
            $altNeed = (Get-ModelNeed $same $altKey) + $mine
            $options += @{
                name   = "$($model.modelName) as $alt"
                result = if ($null -eq $altFree) { @{ ok = $false; detail = "not offered as $alt in $($e.region)" } }
                         elseif ($altFree -ge $altNeed) { @{ ok = $true; detail = "$altFree free, needs $altNeed; $alt is $($skuMeaning[$alt])" } }
                         else { @{ ok = $false; detail = "only $altFree free, needs $altNeed" } }
                check  = { param($o) $o.result }
                save   = @($slots | ForEach-Object { @{ keys = @('environments', $e.name, 'foundry', 'models', $_, 'skuName'); value = $alt } })
                apply  = { param($o) foreach ($item in $o.save) { $e.models[$item.keys[4]].skuName = $item.value } }
            }
        }
        if ($slots.Count -eq 1 -and $null -ne $free) {
            $lower = [int][math]::Floor($free - ($total - $mine))
            $options += @{
                name   = "$($model.modelName) ($($slots[0])) with capacity $lower instead of $mine"
                result = if ($lower -ge 1) { @{ ok = $true; detail = "fits the free quota; fewer tokens per minute ($lower thousand)" } } else { @{ ok = $false; detail = 'no free quota left' } }
                check  = { param($o) $o.result }
                save   = @(@{ keys = @('environments', $e.name, 'foundry', 'models', $slots[0], 'capacity'); value = "$lower" })
                apply  = { param($o) $e.models[$o.save[0].keys[4]].capacity = [int]$o.save[0].value }
            }
        }
        $problem = if ($null -eq $free) { "no quota for $key in $($e.region)" } else { "$key needs $total, only $free free in $($e.region)" }
        $chosen = Resolve-Alternative "$($e.name) models" $problem $options `
            "request quota for $($model.modelName) ($($model.skuName)) in $($e.region): Foundry portal > Operate > Quota, or https://aka.ms/oai/stuquotarequest. Then run the pre-check again."
        if ($chosen) { & $chosen.apply $chosen }
    }
    if ([bool](Get-Value $e.features 'jumpbox' $false)) {
        $r = Test-JumpboxSize $e $e.jumpboxVmSize
        if ($r.ok) { Write-Ok "$($e.name): jumpbox size $($e.jumpboxVmSize) is $($r.detail)" }
        else {
            $options = @(Get-AvailableJumpboxSizes $e.region $e.subscriptionId | Where-Object { $_ -ne $e.jumpboxVmSize } | ForEach-Object {
                    @{ name = "jumpbox size $_"; size = $_; check = { param($o) Test-JumpboxSize $e $o.size }
                       save = @(@{ keys = @('environments', $e.name, 'jumpbox', 'vmSize'); value = $_ }) } })
            $chosen = Resolve-Alternative "$($e.name) jumpbox" "size $($e.jumpboxVmSize) is $($r.detail)" $options `
                "request vCPU quota in $($e.region) (Azure portal > Quotas > Compute), or turn the jumpbox off (environments.$($e.name).features.jumpbox: false)."
            if ($chosen) { $e.jumpboxVmSize = $chosen.size }
        }
    }
}

# ---- Azure: every resource the deployment creates -----------------------------------------------------------
# Offered in its region, allowed for the subscription, availability zones, global names free (or already this
# landing zone's), no soft-deleted resource blocking the name, and quota.
function Test-Offered([string]$Sub, [string]$Namespace, [string]$Type, [string]$Region, [string]$Label) {
    $ok = Test-ResourceOffered $Sub $Namespace $Type $Region
    if ($null -eq $ok) { Add-Warning "${Label}: could not read $Namespace in $Sub (provider not registered yet? run Initialize-Prerequisites.ps1)" }
    elseif (-not $ok) {
        $alt = @(Get-NearbyRegions $Region | Where-Object { Test-ResourceOffered $Sub $Namespace $Type $_ })
        Add-Error "${Label}: $Namespace/$Type is not offered in $Region for this subscription.$(if ($alt.Count) { " Nearby regions that offer it: $($alt -join ', ')." })"
    }
    return [bool]$ok
}
function Test-Name([string]$Sub, [string]$ResourceGroup, [string]$Kind, [string]$Type, [string]$Name, [string]$Label) {
    $r = Test-GlobalName $Sub $Kind $Name
    if ($r.available -eq $true) { return }
    if ($null -eq $r.available) { Add-Warning "${Label}: could not check whether the name $Name is free"; return }
    # Taken: fine when it's this landing zone's own resource (a redeployment, or a deployment that stopped halfway).
    $own = Invoke-AzCli resource show --ids "/subscriptions/$Sub/resourceGroups/$ResourceGroup/providers/$Type/$Name" --query id -AllowFailure
    if ($own) { return }
    if ($Kind -eq 'foundry' -and ($deletedFoundry[$Sub] | Where-Object { $_.name -eq $Name })) { return }
    if ($Kind -eq 'keyVault' -and ($deletedVaults[$Sub] | Where-Object { $_.name -eq $Name })) { return }
    Add-Error "${Label}: the name $Name is already taken ($($r.reason)). It is global across Azure: set resourceGroups.ai (it drives the names) or the account name to something else."
}

Write-Step 'Deployable resources: regions, subscription access, zones, names, quota'
$m = $plan.monitoring
Test-Offered $m.subscriptionId 'Microsoft.OperationalInsights' 'workspaces' $m.region 'Monitoring' | Out-Null
Test-Offered $m.subscriptionId 'Microsoft.Insights' 'components' $m.region 'Monitoring' | Out-Null

# Hubs and standalone spokes: firewall, Bastion and their public IPs (zone-redundant).
$edges = @()
if ($plan.hub.mode -eq 'new') { $edges += [pscustomobject]@{ label = "Hub $($plan.hub.resourceGroup)"; sub = $plan.hub.subscriptionId; region = $plan.hub.region } }
foreach ($e in ($plan.environments | Where-Object { $_.standalone -and $_.spokeMode -eq 'new' })) {
    $edges += [pscustomobject]@{ label = "Spoke of $($e.name)"; sub = $e.subscriptionId; region = $e.region }
}
foreach ($x in $edges) {
    $a = Test-Offered $x.sub 'Microsoft.Network' 'azureFirewalls' $x.region $x.label
    $b = Test-Offered $x.sub 'Microsoft.Network' 'bastionHosts' $x.region $x.label
    if (-not (Test-RegionHasZones $x.sub $x.region)) { Add-Error "$($x.label): $($x.region) has no availability zones, but the firewall and its public IPs are deployed in zones 1, 2 and 3. Use a region with zones." }
    $pip = Get-PublicIpHeadroom $x.sub $x.region
    if ($null -ne $pip -and $pip -lt 3) { Add-Error "$($x.label): only $pip public IP addresses left in $($x.region) (needs 3: firewall, firewall management, Bastion). Request a quota increase." }
    if ($a -and $b) { Write-Ok "$($x.label): firewall and Bastion offered in $($x.region), zones available$(if ($null -ne $pip) { ", $pip public IPs free" })" }
}

# Soft-deleted resources that would block a name, per subscription.
$deletedFoundry = @{}; $deletedVaults = @{}
foreach ($s in @($plan.environments | ForEach-Object { $_.subscriptionId } | Select-Object -Unique)) {
    $deletedFoundry[$s] = @(Invoke-AzCli cognitiveservices account list-deleted --subscription $s --query '[].{name:name, location:location}' -AllowFailure | Where-Object { $_ })
    $deletedVaults[$s] = @(Invoke-AzCli keyvault list-deleted --subscription $s --resource-type vault --query '[].{name:name, protected:properties.purgeProtectionEnabled, purgeDate:properties.scheduledPurgeDate}' -AllowFailure | Where-Object { $_ })
}

foreach ($s in @($plan.environments | ForEach-Object { $_.subscriptionId } | Select-Object -Unique)) {
    $left = Remove-CapacityProbeGroups $s $plan.workload
    if ($left) { Write-Warn "Deleting $left AI Search capacity-test resource group(s) an interrupted pre-check left behind" }
}

# AI Search and Cosmos DB may live outside the environment's region (the Foundry account and the VNet may not). Each
# check gets the candidate as $o; it runs right away, so $s and $e are the current environment's.
$searchCheck = {
    param($o)
    if ((Test-ResourceOffered $s 'Microsoft.Search' 'searchServices' $o.region) -eq $false) { return @{ ok = $false; detail = 'AI Search is not offered there for this subscription' } }
    $t = Test-SearchCapacity $s $o.region $e.searchSku $plan.workload
    return @{ ok = $t.ok; detail = $t.detail }
}
$cosmosCheck = {
    param($o)
    if ((Test-ResourceOffered $s 'Microsoft.DocumentDB' 'databaseAccounts' $o.region) -eq $false) { return @{ ok = $false; detail = 'Cosmos DB is not offered there for this subscription' } }
    $access = Get-CosmosRegionAccess $s $o.region
    if ($access -eq $false) { return @{ ok = $false; detail = "Cosmos DB doesn't allow new accounts there for this subscription right now" } }
    if ($null -eq $access) { return @{ ok = $null; detail = 'could not read Cosmos DB region access' } }
    return @{ ok = $true; detail = 'new Cosmos DB accounts are allowed for this subscription' }
}
function Resolve-DataRegion($Environment, [string]$What, [string]$Type, [string]$Name, [string]$Setting, [scriptblock]$Check, [string]$Advice) {
    # AI Search or Cosmos DB: already deployed (its region can't change), or capacity in the configured region, or an
    # alternative region you confirm. Returns the region to use.
    $label = "Environment $($Environment.name) ($What)"
    $configured = ConvertTo-RegionName "$($Environment.$Setting)"
    $deployedAt = Get-ExistingResourceLocation $Environment.subscriptionId $Environment.aiRg $Type $Name
    if ($deployedAt) {
        if ($deployedAt -ne $configured) { Add-Error "${label}: $Name is already deployed in $deployedAt and can't move. Set environments.$($Environment.name).data.$Setting to $deployedAt." }
        else { Write-Ok "${label}: already deployed in $deployedAt" }
        return $deployedAt
    }
    $first = & $Check @{ region = $configured }
    if ($first.ok -eq $true) { Write-Ok "${label} in ${configured}: $($first.detail)"; return $configured }
    if ($null -eq $first.ok) { Add-Warning "${label} in ${configured}: $($first.detail)"; return $configured }
    $options = @(Get-CandidateRegions $configured $Environment.region $Environment.alternativeRegions | Where-Object { $_ -ne $configured } | ForEach-Object {
            @{ name = "$What in $_"; region = $_; check = $Check; save = @(@{ keys = @('environments', $Environment.name, 'data', $Setting); value = $_ }) } })
    $chosen = Resolve-Alternative $label "${configured}: $($first.detail)" $options $Advice
    if ($chosen) { return $chosen.region }
    return $configured
}

foreach ($e in $plan.environments) {
    $s = $e.subscriptionId; $r = $e.region; $label = "Environment $($e.name)"
    $errorsBefore = $errors.Count
    $offered = @(
        Test-Offered $s 'Microsoft.CognitiveServices' 'accounts' $r "$label (Foundry)"
        Test-Offered $s 'Microsoft.Storage' 'storageAccounts' $r "$label (Storage)"
        Test-Offered $s 'Microsoft.KeyVault' 'vaults' $r "$label (Key Vault)"
        Test-Offered $s 'Microsoft.App' 'managedEnvironments' $r "$label (Agent Service network injection)"
    )
    $registry = [bool](Get-Value $e.features 'containerRegistry' $false)
    if ($registry) { $offered += Test-Offered $s 'Microsoft.ContainerRegistry' 'registries' $r "$label (Container Registry)" }

    # Global names: Foundry accounts (custom subdomains), Key Vault, Storage, Cosmos DB, AI Search, registry.
    $n = $e.globalNames
    Test-Name $s $e.aiRg 'foundry' 'Microsoft.CognitiveServices/accounts' $e.modelsAccount "$label (Foundry models)"
    Test-Name $s $e.aiRg 'foundry' 'Microsoft.CognitiveServices/accounts' $e.agentsAccount "$label (Foundry agents)"
    Test-Name $s $e.aiRg 'keyVault' 'Microsoft.KeyVault/vaults' $n.keyVault "$label (Key Vault)"
    Test-Name $s $e.aiRg 'storage' 'Microsoft.Storage/storageAccounts' $n.storage "$label (Storage)"
    Test-Name $s $e.aiRg 'cosmos' 'Microsoft.DocumentDB/databaseAccounts' $n.cosmos "$label (Cosmos DB)"
    Test-Name $s $e.aiRg 'search' 'Microsoft.Search/searchServices' $n.search "$label (AI Search)"
    if ($registry) { Test-Name $s $e.aiRg 'registry' 'Microsoft.ContainerRegistry/registries' $n.registry "$label (Container Registry)" }

    # Soft-deleted resources with the same name block creation until they're purged.
    foreach ($acct in $e.modelsAccount, $e.agentsAccount) {
        $d = $deletedFoundry[$s] | Where-Object { $_.name -eq $acct } | Select-Object -First 1
        if ($d) { Add-Error "${label}: Foundry account $acct is soft-deleted and blocks the name. Purge it: az cognitiveservices account purge -l $($d.location) -g $($e.aiRg) -n $acct --subscription $s" }
    }
    $v = $deletedVaults[$s] | Where-Object { $_.name -eq $n.keyVault } | Select-Object -First 1
    if ($v -and $v.protected) { Add-Error "${label}: Key Vault $($n.keyVault) is soft-deleted with purge protection; Azure keeps the name until $($v.purgeDate). Set resourceGroups.ai to another name to get a new Key Vault name, or use another workload name." }
    elseif ($v) { Add-Error "${label}: Key Vault $($n.keyVault) is soft-deleted and blocks the name. Purge it: az keyvault purge -n $($n.keyVault) --subscription $s" }

    if ($errors.Count -eq $errorsBefore -and $offered -notcontains $false) { Write-Ok "${label}: Foundry, Storage, Key Vault and Agent Service are offered in $r; names are free or already this landing zone's" }

    # Cosmos DB limits new accounts per subscription in busy regions; there is an API for it.
    $e.cosmosLocation = Resolve-DataRegion $e 'Cosmos DB' 'Microsoft.DocumentDB/databaseAccounts' $n.cosmos 'cosmosLocation' $cosmosCheck `
        "ask Azure support for Cosmos DB access in $(ConvertTo-RegionName $e.cosmosLocation) (Azure portal > Help + support > Create a support request > Service and subscription limits (quotas) > Azure Cosmos DB), or add regions to environments.$($e.name).data.alternativeRegions. Then run the pre-check again."
    # AI Search capacity has no API: a temporary service is created and deleted (unless -SkipCapacityTest).
    if ($SkipCapacityTest -and -not (Get-ExistingResourceLocation $s $e.aiRg 'Microsoft.Search/searchServices' $n.search)) {
        Write-Host "    ..  ${label} (AI Search): capacity test skipped (-SkipCapacityTest). If the deployment reports InsufficientResourcesAvailable, run the pre-check without it."
    } else {
        $e.searchLocation = Resolve-DataRegion $e 'AI Search' 'Microsoft.Search/searchServices' $n.search 'searchLocation' $searchCheck `
            "open an Azure support request for AI Search capacity (Azure portal > Help + support > Create a support request > Service and subscription limits (quotas) > Azure AI Search) naming the region and the SKU ($($e.searchSku)), or add regions to environments.$($e.name).data.alternativeRegions. Then run the pre-check again."
    }
}

Write-Host ''
if ($warnings.Count) { Write-Host "$($warnings.Count) warning(s) to review." -ForegroundColor Yellow }
if ($errors.Count) { Write-Host "Pre-check FAILED: $($errors.Count) error(s) to fix before deploying." -ForegroundColor Red; exit 1 }
# Only a full pre-check counts for the deploy: with Azure checks and the AI Search capacity test.
if (-not $SkipCapacityTest) {
    $record = Get-PrecheckRecordPath $Config
    New-Item -ItemType Directory -Force -Path (Split-Path $record) | Out-Null
    @{ time = (Get-Date).ToString('o'); fingerprint = (Get-ConfigFingerprint $Config) } | ConvertTo-Json | Set-Content $record
}
Write-Host "Pre-check PASSED. Next: ./scripts/Deploy-LandingZone.ps1 -Config $(Get-DeploymentLabel $Config) -WhatIf" -ForegroundColor Green
