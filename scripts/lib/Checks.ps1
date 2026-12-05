# Azure checks for the pre-check (scripts/Test-LandingZoneConfig.ps1): is every resource the landing zone deploys
# offered in its region, allowed for the subscription, within quota, and is its global name free? Dot-source after
# common.ps1 and lib/Config.ps1. Every function only reads from Azure.
#
# What Azure doesn't expose in advance can't be checked here: momentary regional capacity (for example AI Search
# "InsufficientResourcesAvailable"). Deploy-LandingZone.ps1 explains those failures when they happen (lib/Layers.ps1,
# Show-DeploymentFailures).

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
