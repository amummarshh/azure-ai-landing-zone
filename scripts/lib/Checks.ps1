# Azure checks for the pre-check (scripts/Test-LandingZoneConfig.ps1): is every resource the landing zone deploys
# offered in its region, allowed for the subscription, within quota, and is its global name free? Dot-source after
# common.ps1 and lib/Config.ps1. Every function only reads from Azure.
#
# AI Search capacity has no API: Test-SearchCapacity finds it by creating a temporary service, then deleting it. That is
# the only function here that creates anything. If capacity runs out between the pre-check and the deployment,
# Deploy-LandingZone.ps1 explains the failure (lib/Layers.ps1, Show-DeploymentFailures).

Set-StrictMode -Version Latest

function ConvertTo-RegionName([string]$Name) { return ($Name -replace '\s', '').ToLowerInvariant() }

$script:ProviderCache = @{}
function Get-ResourceTypeRegions([string]$SubscriptionId, [string]$Namespace, [string]$Type) {
    # Regions where the resource type is offered to the subscription (normalized: eastus2), or $null if unknown.
    $key = "$SubscriptionId|$Namespace"
    if (-not $script:ProviderCache.ContainsKey($key)) {
        $script:ProviderCache[$key] = Invoke-AzCli provider show -n $Namespace --subscription $SubscriptionId --query 'resourceTypes[].{t:resourceType, l:locations}' -AllowFailure
    }
    $entry = @($script:ProviderCache[$key]) | Where-Object { $_ -and $_.t -eq $Type } | Select-Object -First 1
    if (-not $entry) { return $null }
    return @($entry.l | ForEach-Object { ConvertTo-RegionName $_ })
}

function Test-ResourceOffered([string]$SubscriptionId, [string]$Namespace, [string]$Type, [string]$Region) {
    # $true, $false, or $null when the provider couldn't be read (not registered yet, or no access).
    $regions = Get-ResourceTypeRegions $SubscriptionId $Namespace $Type
    if ($null -eq $regions) { return $null }
    return (ConvertTo-RegionName $Region) -in $regions
}

function Get-NearbyRegions([string]$Region) {
    # Regions to suggest when one is short of capacity, nearest first.
    $near = @{
        eastus = 'eastus2', 'centralus', 'northcentralus'; eastus2 = 'eastus', 'centralus', 'southcentralus'
        centralus = 'eastus2', 'northcentralus', 'southcentralus'; northcentralus = 'centralus', 'eastus', 'eastus2'
        southcentralus = 'centralus', 'eastus2', 'westus3'; westus = 'westus2', 'westus3'; westus2 = 'westus3', 'westus'
        westus3 = 'westus2', 'southcentralus'; canadacentral = 'canadaeast', 'eastus'; canadaeast = 'canadacentral'
        swedencentral = 'northeurope', 'westeurope'; westeurope = 'northeurope', 'swedencentral', 'francecentral'
        northeurope = 'westeurope', 'swedencentral', 'uksouth'; uksouth = 'westeurope', 'northeurope'
        francecentral = 'westeurope', 'germanywestcentral'; germanywestcentral = 'westeurope', 'francecentral'
        switzerlandnorth = 'germanywestcentral', 'westeurope'; norwayeast = 'swedencentral', 'northeurope'
        australiaeast = 'australiasoutheast'; japaneast = 'japanwest', 'koreacentral'; southeastasia = 'eastasia'
    }
    $r = ConvertTo-RegionName $Region
    if ($near.ContainsKey($r)) { return @($near[$r]) }
    return @()
}

function Get-CosmosRegionAccess([string]$SubscriptionId, [string]$Region) {
    # Cosmos DB limits new accounts per subscription in busy regions. Returns $true (allowed), $false, or $null.
    $locs = Invoke-AzCli rest --method get --url "https://management.azure.com/subscriptions/$SubscriptionId/providers/Microsoft.DocumentDB/locations?api-version=2024-05-15" `
        --query 'value[].{name:name, regular:properties.isSubscriptionRegionAccessAllowedForRegular}' -AllowFailure
    $match = @($locs) | Where-Object { $_ -and (ConvertTo-RegionName $_.name) -eq (ConvertTo-RegionName $Region) } | Select-Object -First 1
    if (-not $match -or $null -eq $match.regular) { return $null }
    return [bool]$match.regular
}

function Get-CosmosAllowedRegions([string]$SubscriptionId) {
    $locs = Invoke-AzCli rest --method get --url "https://management.azure.com/subscriptions/$SubscriptionId/providers/Microsoft.DocumentDB/locations?api-version=2024-05-15" `
        --query 'value[?properties.isSubscriptionRegionAccessAllowedForRegular].name' -AllowFailure
    return @($locs | Where-Object { $_ } | ForEach-Object { ConvertTo-RegionName $_ })
}

function Test-RegionHasZones([string]$SubscriptionId, [string]$Region) {
    # The firewall and its public IPs use availability zones 1, 2 and 3.
    $zones = Invoke-AzCli rest --method get --url "https://management.azure.com/subscriptions/$SubscriptionId/locations?api-version=2022-12-01" `
        --query "value[?name=='$(ConvertTo-RegionName $Region)'] | [0].availabilityZoneMappings" -AllowFailure
    if ($null -eq $zones) { return $false }
    return @($zones).Count -ge 3
}

function Get-Prop($Object, [string]$Name) {
    # StrictMode-safe property read: az returns some fields only when they have a value.
    if ($null -eq $Object -or -not $Object.PSObject.Properties[$Name]) { return $null }
    return $Object.$Name
}

function Invoke-AzRestPost([string]$Url, [hashtable]$Body) {
    # JSON on the command line is mangled by az.cmd on Windows (it strips the quotes), so send the body from a file.
    $file = New-TemporaryFile
    try {
        $Body | ConvertTo-Json -Compress | Set-Content -Path $file -Encoding utf8NoBOM
        return Invoke-AzCli rest --method post --url $Url --body "@$file" --headers 'Content-Type=application/json' -AllowFailure
    } finally { Remove-Item $file -ErrorAction SilentlyContinue }
}

function Test-GlobalName([string]$SubscriptionId, [string]$Kind, [string]$Name) {
    # Is a globally unique name free? Returns [pscustomobject]@{ available = $true/$false/$null; reason = '...' }.
    $result = $null
    switch ($Kind) {
        'storage' {
            $r = Invoke-AzCli storage account check-name --name $Name --subscription $SubscriptionId -AllowFailure
            if ($r) { $result = @{ available = [bool](Get-Prop $r nameAvailable); reason = "$((Get-Prop $r reason)) $((Get-Prop $r message))".Trim() } }
        }
        'keyVault' {
            $r = Invoke-AzCli keyvault check-name --name $Name --subscription $SubscriptionId -AllowFailure
            if ($r) { $result = @{ available = [bool](Get-Prop $r nameAvailable); reason = "$((Get-Prop $r reason)) $((Get-Prop $r message))".Trim() } }
        }
        'cosmos' {
            $r = Invoke-AzCli cosmosdb check-name-exists --name $Name --subscription $SubscriptionId -AllowFailure
            if ($null -ne $r) { $result = @{ available = -not [bool]$r; reason = 'the name is in use' } }
        }
        'registry' {
            $r = Invoke-AzCli acr check-name --name $Name --subscription $SubscriptionId -AllowFailure
            if ($r) { $result = @{ available = [bool](Get-Prop $r nameAvailable); reason = "$((Get-Prop $r reason)) $((Get-Prop $r message))".Trim() } }
        }
        'search' {
            $r = Invoke-AzRestPost "https://management.azure.com/subscriptions/$SubscriptionId/providers/Microsoft.Search/checkNameAvailability?api-version=2023-11-01" @{ name = $Name; type = 'searchServices' }
            if ($r) { $result = @{ available = [bool](Get-Prop $r nameAvailable); reason = "$((Get-Prop $r reason)) $((Get-Prop $r message))".Trim() } }
        }
        'foundry' {
            $r = Invoke-AzRestPost "https://management.azure.com/subscriptions/$SubscriptionId/providers/Microsoft.CognitiveServices/checkDomainAvailability?api-version=2024-10-01" @{ subdomainName = $Name; type = 'Microsoft.CognitiveServices/accounts'; kind = 'AIServices' }
            if ($r) { $result = @{ available = [bool](Get-Prop $r isSubdomainAvailable); reason = ("$((Get-Prop $r reason))" -split '\. ')[0] } }
        }
    }
    if (-not $result) { return [pscustomobject]@{ available = $null; reason = 'could not check' } }
    return [pscustomobject]$result
}

function Get-VmFamilyHeadroom([string]$SubscriptionId, [string]$Region, [string]$Size) {
    # Free vCPUs in the size's family and in the region total. $null when unknown.
    $sku = Invoke-AzCli vm list-skus -l $Region --size $Size --resource-type virtualMachines --subscription $SubscriptionId `
        --query "[?name=='$Size'] | [0].{family:family, caps:capabilities}" -AllowFailure
    if (-not $sku) { return $null }
    $vcpus = [int](@($sku.caps | Where-Object { $_.name -eq 'vCPUs' } | Select-Object -First 1).value)
    $usage = @(Invoke-AzCli vm list-usage -l $Region --subscription $SubscriptionId --query '[].{n:name.value, c:currentValue, l:limit}' -AllowFailure)
    $fam = $usage | Where-Object { $_ -and $_.n -eq $sku.family } | Select-Object -First 1
    $total = $usage | Where-Object { $_ -and $_.n -eq 'cores' } | Select-Object -First 1
    if (-not $fam -or -not $total) { return $null }
    return [pscustomobject]@{
        family = $sku.family; vcpus = $vcpus
        familyFree = [int]$fam.l - [int]$fam.c; totalFree = [int]$total.l - [int]$total.c
    }
}

function Get-PublicIpHeadroom([string]$SubscriptionId, [string]$Region) {
    $u = @(Invoke-AzCli network list-usages -l $Region --subscription $SubscriptionId --query "[?name.value=='PublicIPAddresses'].{c:currentValue, l:limit}" -AllowFailure)
    if (-not $u -or -not $u[0]) { return $null }
    return [int]$u[0].l - [int]$u[0].c
}

function Test-Interactive {
    # Someone at the keyboard who can confirm an alternative. Pipelines (Azure DevOps, GitHub Actions) never are.
    if ($env:TF_BUILD -or $env:GITHUB_ACTIONS -or $env:CI) { return $false }
    return [Environment]::UserInteractive -and -not [Console]::IsInputRedirected
}

function Get-CandidateRegions([string]$Current, [string]$EnvironmentRegion, [string[]]$Alternatives) {
    # Regions to try for a resource that may live outside the environment's region (AI Search, Cosmos DB): the configured
    # one first, then the environment's, then data.alternativeRegions (or the nearest regions when that is empty).
    $alt = if (@($Alternatives | Where-Object { $_ }).Count) { $Alternatives } else { Get-NearbyRegions $EnvironmentRegion }
    return @(@($Current, $EnvironmentRegion) + @($alt) | Where-Object { $_ } | ForEach-Object { ConvertTo-RegionName $_ } | Select-Object -Unique)
}

function Get-ExistingResourceLocation([string]$SubscriptionId, [string]$ResourceGroup, [string]$Type, [string]$Name) {
    # Region of a resource this landing zone already deployed, or $null. Its region can't change after creation.
    $loc = Invoke-AzCli resource show --ids "/subscriptions/$SubscriptionId/resourceGroups/$ResourceGroup/providers/$Type/$Name" --query location -AllowFailure
    if ($loc) { return ConvertTo-RegionName "$loc" }
    return $null
}

$script:ProbeCacheHours = 12
function Get-ProbeCachePath { return Join-Path $PSScriptRoot '../../.generated/capacity-tests.json' }

function Remove-CapacityProbeGroups([string]$SubscriptionId, [string]$Workload) {
    # Test resource groups an interrupted pre-check left behind (tag ailz-capacity-probe=<workload>).
    $groups = @(Invoke-AzCli group list --subscription $SubscriptionId --tag "ailz-capacity-probe=$Workload" --query '[].name' -AllowFailure | Where-Object { $_ })
    foreach ($g in $groups) { & az group delete -n $g --subscription $SubscriptionId --yes --no-wait --only-show-errors 2>$null | Out-Null }
    return $groups.Count
}

function Test-SearchCapacity([string]$SubscriptionId, [string]$Region, [string]$Sku, [string]$Workload) {
    # Does the region have AI Search capacity for this SKU? Creates a temporary service (1 replica, 1 partition, no
    # public access) in its own resource group; Azure accepts or refuses it within seconds. Then deletes the group. Costs a
    # few cents; takes about 3 minutes. A success is remembered for 12 hours in .generated/capacity-tests.json.
    # Returns [pscustomobject]@{ ok = $true / $false (no capacity) / $null (couldn't test); detail = '...' }.
    $region = ConvertTo-RegionName $Region
    $key = "$SubscriptionId|$region|$Sku"
    $cachePath = Get-ProbeCachePath
    $cache = @{}
    if (Test-Path $cachePath) { try { $cache = Get-Content $cachePath -Raw | ConvertFrom-Json -AsHashtable } catch { $cache = @{} } }
    if ($cache.ContainsKey($key) -and ((Get-Date) - [datetime]$cache[$key]).TotalHours -lt $script:ProbeCacheHours) {
        return [pscustomobject]@{ ok = $true; detail = "has capacity (tested $([datetime]$cache[$key]); kept for $($script:ProbeCacheHours) hours)" }
    }

    $rand = -join ((1..6) | ForEach-Object { 'abcdefghijklmnopqrstuvwxyz0123456789'[(Get-Random -Maximum 36)] })
    $rg = "rg-$Workload-capacity-test-$rand"
    $name = "srchtest$Workload$rand"
    Write-Host "    ..  Testing AI Search ($Sku) capacity in ${region}: creating a temporary service $name, deleted right after (about 3 min)"
    try {
        $out = & az group create -n $rg -l $region --subscription $SubscriptionId --tags "ailz-capacity-probe=$Workload" --only-show-errors -o none 2>&1
        if ($LASTEXITCODE -ne 0) { return [pscustomobject]@{ ok = $null; detail = "could not create the test resource group: $((($out | Out-String).Trim() -split "`n")[0])" } }
        $out = & az search service create -n $name -g $rg -l $region --sku $Sku --partition-count 1 --replica-count 1 `
            --public-network-access disabled --subscription $SubscriptionId --no-wait --only-show-errors -o none 2>&1
        if ($LASTEXITCODE -ne 0) {
            $msg = ($out | Out-String).Trim()
            if ($msg -match 'InsufficientResourcesAvailable|out of the resources|capacity') { return [pscustomobject]@{ ok = $false; detail = 'no capacity (InsufficientResourcesAvailable)' } }
            return [pscustomobject]@{ ok = $null; detail = ($msg -split "`n")[0] }
        }
        # Azure refuses the create request itself when the region has no capacity (seen: InsufficientResourcesAvailable
        # at once). Once accepted, capacity is allocated; a full Standard provisioning can take 20 minutes, so don't wait
        # for it: watch 2 minutes for an early failure, then count it as capacity.
        $started = Get-Date
        while (((Get-Date) - $started).TotalSeconds -lt 120) {
            Start-Sleep -Seconds 20
            $st = Invoke-AzCli search service show -n $name -g $rg --subscription $SubscriptionId --query '{p:provisioningState, d:statusDetails}' -AllowFailure
            $state = "$(Get-Prop $st 'p')"
            if ($state -eq 'failed') {
                return [pscustomobject]@{ ok = $false; detail = "no capacity (the test service failed: $("$(Get-Prop $st 'd')".Trim()))" }
            }
            if ($state -eq 'succeeded') { break }
        }
        $cache[$key] = (Get-Date).ToString('o')
        New-Item -ItemType Directory -Force -Path (Split-Path $cachePath) | Out-Null
        $cache | ConvertTo-Json | Set-Content -Path $cachePath -Encoding utf8NoBOM
        return [pscustomobject]@{ ok = $true; detail = 'has capacity (Azure accepted a test service; deleted again)' }
    } finally {
        # Deleting the group deletes the test service. --no-wait: the pre-check doesn't wait for it.
        & az group delete -n $rg --subscription $SubscriptionId --yes --no-wait --only-show-errors 2>$null | Out-Null
    }
}
