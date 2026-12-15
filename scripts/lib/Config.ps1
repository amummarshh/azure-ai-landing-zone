# Loads a deployment's landing-zone.yaml and resolves it into a deployment plan: every name, resource group, subscription,
# address range and cross-layer reference, so the Bicep layers receive explicit values. Dot-source it:
#   . "$PSScriptRoot/lib/Config.ps1"
#   $plan = Get-LandingZonePlan -Path contoso      # deployments/contoso/landing-zone.yaml
#
# Values may reference environment variables as ${env:NAME}, so the file can be committed without IDs.

Set-StrictMode -Version Latest

function Import-YamlModule {
    if (-not (Get-Module -ListAvailable powershell-yaml)) {
        Install-Module powershell-yaml -Scope CurrentUser -Force -AllowClobber | Out-Null
    }
    Import-Module powershell-yaml -ErrorAction Stop
}

# ---------------------------------------------------------------------------------------------------------------
# CIDR helpers
# ---------------------------------------------------------------------------------------------------------------
function ConvertTo-IpInt([string]$Ip) {
    $b = ([System.Net.IPAddress]::Parse($Ip)).GetAddressBytes()
    return ([uint32]$b[0] -shl 24) -bor ([uint32]$b[1] -shl 16) -bor ([uint32]$b[2] -shl 8) -bor [uint32]$b[3]
}
function ConvertFrom-IpInt([uint32]$Value) {
    return '{0}.{1}.{2}.{3}' -f (($Value -shr 24) -band 255), (($Value -shr 16) -band 255), (($Value -shr 8) -band 255), ($Value -band 255)
}
function Get-CidrRange([string]$Cidr) {
    $ip, $bits = $Cidr.Split('/')
    $bits = [int]$bits
    $size = [uint64][math]::Pow(2, 32 - $bits)
    $ipInt = [uint64](ConvertTo-IpInt $ip)
    $start = $ipInt - ($ipInt % $size)
    [pscustomobject]@{ Cidr = $Cidr; Start = [uint64]$start; End = [uint64]$start + $size - 1; Bits = $bits }
}
function Test-CidrOverlap([string]$A, [string]$B) {
    $x = Get-CidrRange $A; $y = Get-CidrRange $B
    return ($x.Start -le $y.End) -and ($y.Start -le $x.End)
}
function Test-CidrContains([string]$Outer, [string]$Inner) {
    $x = Get-CidrRange $Outer; $y = Get-CidrRange $Inner
    return ($y.Start -ge $x.Start) -and ($y.End -le $x.End)
}
function Get-CidrSubnet([string]$Cidr, [int]$NewBits, [int]$Index) {
    # Same as Bicep cidrSubnet(): the Index-th subnet of size /NewBits inside Cidr.
    $r = Get-CidrRange $Cidr
    $size = [uint64][math]::Pow(2, 32 - $NewBits)
    return "$(ConvertFrom-IpInt ([uint32]($r.Start + $size * $Index)))/$NewBits"
}
function Get-CidrHost([string]$Cidr, [int]$Index) {
    # Same as Bicep cidrHost(): Index 0 is the first usable address (.1).
    return ConvertFrom-IpInt ([uint32]((Get-CidrRange $Cidr).Start + 1 + $Index))
}

# ---------------------------------------------------------------------------------------------------------------
# Naming
# ---------------------------------------------------------------------------------------------------------------
$script:RegionShort = @{
    eastus = 'eus'; eastus2 = 'eus2'; westus = 'wus'; westus2 = 'wus2'; westus3 = 'wus3'; centralus = 'cus'
    northcentralus = 'ncus'; southcentralus = 'scus'; swedencentral = 'sdc'; westeurope = 'weu'; northeurope = 'neu'
    uksouth = 'uks'; francecentral = 'frc'; germanywestcentral = 'gwc'; australiaeast = 'aue'; japaneast = 'jpe'
    canadaeast = 'cae'; canadacentral = 'cac'; southeastasia = 'sea'; switzerlandnorth = 'chn'; norwayeast = 'noe'
}
function Get-RegionShort([string]$Region) {
    $r = $Region.ToLower()
    if ($script:RegionShort.ContainsKey($r)) { return $script:RegionShort[$r] }
    return $r
}
# Jumpbox VM sizes in order of preference (2 vCPU, 8 GB). Azure restricts sizes per subscription and region, and
# these restrictions change, so the wizard and the pre-check pick or suggest the first one that is available.
$script:JumpboxVmSizes = @('Standard_D2as_v6', 'Standard_D2s_v6', 'Standard_D2ads_v6', 'Standard_D2as_v7', 'Standard_D2s_v7', 'Standard_D2as_v5', 'Standard_D2s_v5')
function Get-AvailableJumpboxSizes([string]$Region, [string]$SubscriptionId) {
    # The sizes from the list above that this subscription may use in the region, in order of preference.
    $list = ($script:JumpboxVmSizes | ForEach-Object { "'$_'" }) -join ','
    $names = & az vm list-skus -l $Region --subscription $SubscriptionId --resource-type virtualMachines --only-show-errors `
        --query "[?contains([$list], name) && length(restrictions) == ``0``].name" -o tsv 2>$null
    if ($LASTEXITCODE -ne 0) { return @() }
    $available = @($names | Where-Object { $_ })
    return @($script:JumpboxVmSizes | Where-Object { $_ -in $available })
}
function Get-HubOwner([string]$SubscriptionId, [string]$ResourceGroup, [string]$VnetName, [string]$Workload) {
    # Who owns an existing hub VNet, from the <workload>-connectivity deployment records for that resource group.
    # $null when the VNet doesn't exist, or this workload deployed it (in any state: running, failed or succeeded, so a
    # landing zone can always re-run its own hub) and no other landing zone deployed it successfully. Otherwise
    # "landing zone '<other>'", or "another deployment (no landing zone record)". Used by the wizard, the pre-check
    # and the deploy script.
    $vnet = & az network vnet show -g $ResourceGroup -n $VnetName --subscription $SubscriptionId --query id -o tsv --only-show-errors 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $vnet) { return $null }
    $records = @(Invoke-AzCli deployment sub list --subscription $SubscriptionId `
            --query "[?ends_with(name, '-connectivity')].{name:name, state:properties.provisioningState, rg:properties.parameters.resourceGroupName.value, time:properties.timestamp}" -AllowFailure |
            Where-Object { $_ -and "$($_.rg)" -eq $ResourceGroup })
    $mine = @($records | Where-Object { $_.name -eq "$Workload-connectivity" })
    $others = @($records | Where-Object { $_.name -ne "$Workload-connectivity" })
    # The owner is the landing zone that deployed the hub last. Deployment records outlive the hub: a deleted landing
    # zone's old record must not block the landing zone that rebuilt the hub after it.
    $latest = @($records | Where-Object { $_.state -eq 'Succeeded' } | Sort-Object { [datetime]"$($_.time)" } -Descending | Select-Object -First 1)
    if ($latest.Count) {
        if ($latest[0].name -eq "$Workload-connectivity") { return $null }
        return "landing zone '$($latest[0].name -replace '-connectivity$', '')'"
    }
    if ($mine.Count) { return $null }
    if ($others.Count) { return "landing zone '$(($others | ForEach-Object { $_.name -replace '-connectivity$', '' }) -join "', '")'" }
    return 'another deployment (no landing zone record)'
}
function Get-UniqueSuffix([string[]]$Parts) {
    $bytes = [System.Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes(($Parts -join '|').ToLower()))
    $alphabet = 'abcdefghijklmnopqrstuvwxyz0123456789'
    return -join ($bytes[0..4] | ForEach-Object { $alphabet[$_ % 36] })
}
function Resolve-Name($Value, [string]$Default) {
    if ($null -eq $Value -or "$Value" -eq '' -or "$Value" -eq 'auto') { return $Default }
    return "$Value"
}

# ---------------------------------------------------------------------------------------------------------------
# Loading
# ---------------------------------------------------------------------------------------------------------------
# Every landing zone has its own folder: deployments/<name>/ holds its landing-zone.yaml, its landing-zone.env and
# its .generated/ parameters. The folder is git-ignored, so no Git command can overwrite or delete it, and each
# deployment keeps its own subscription IDs: deployment 1 can always be updated or deleted with its own file.
function Get-RepoRoot { return (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path }
function Get-DeploymentsDir { return Join-Path (Get-RepoRoot) 'deployments' }
function Test-DeploymentName([string]$Name) { return $Name -cmatch '^[a-z0-9][a-z0-9-]{1,30}$' }
function Get-DeploymentConfigs {
    # Every deployment folder with a configuration: [{ name, path }].
    $dir = Get-DeploymentsDir
    if (-not (Test-Path $dir)) { return @() }
    return @(Get-ChildItem $dir -Directory | ForEach-Object {
            $p = Join-Path $_.FullName 'landing-zone.yaml'
            if (Test-Path $p) { [pscustomobject]@{ name = $_.Name; path = $p } }
        })
}
function Resolve-LandingZoneConfigPath([string]$Config) {
    <#
    .SYNOPSIS
    Turns -Config into the configuration file's full path.
      -Config contoso                      deployments/contoso/landing-zone.yaml
      -Config path/to/file.yaml            that file (config/landing-zone.yaml, the layout before deployment folders, works too)
      no -Config                           the only deployment; with several, stops and lists them: never guesses
    #>
    $deployments = @(Get-DeploymentConfigs)
    $list = if ($deployments.Count) { "Deployments: $(($deployments | ForEach-Object { $_.name }) -join ', ')." } else { 'There is no deployment yet: create one with ./scripts/New-LandingZoneConfig.ps1 -Name <name>.' }
    if ($Config) {
        if ($Config -notmatch '\.ya?ml$' -and $Config -notmatch '[\\/]') {
            if (-not (Test-DeploymentName $Config)) { throw "'$Config' is not a deployment name (lowercase letters, digits and hyphens) or a .yaml file. $list" }
            $p = Join-Path (Join-Path (Get-DeploymentsDir) $Config) 'landing-zone.yaml'
            if (-not (Test-Path $p)) { throw "No deployment named '$Config' (no $p). $list" }
            return (Resolve-Path $p).Path
        }
        if (Test-Path $Config) { return (Resolve-Path $Config).Path }
        $fromRoot = Join-Path (Get-RepoRoot) $Config
        if (Test-Path $fromRoot) { return (Resolve-Path $fromRoot).Path }
        throw "Configuration file not found: $Config. $list"
    }
    if ($deployments.Count -eq 1) {
        Write-Host "    Deployment $($deployments[0].name) (the only one in deployments/)" -ForegroundColor DarkGray
        return (Resolve-Path $deployments[0].path).Path
    }
    if ($deployments.Count -gt 1) { throw "Several deployments: choose one with -Config <name>. $list" }
    $legacy = Join-Path (Get-RepoRoot) 'config/landing-zone.yaml'
    if (Test-Path $legacy) {
        Write-Host '    Using config/landing-zone.yaml. Move it to its own deployment folder so a Git update can never overwrite it: docs/02-configure.md#one-folder-per-deployment' -ForegroundColor Yellow
        return (Resolve-Path $legacy).Path
    }
    throw "No configuration found. $list"
}
function Get-EnvFilePath([string]$ConfigPath) { return Join-Path (Split-Path $ConfigPath) 'landing-zone.env' }
function Get-GeneratedDir([string]$ConfigPath) {
    # A deployment folder keeps its own .generated/; the older layout (config/landing-zone.yaml) uses the repository's.
    $cfgDir = Split-Path $ConfigPath
    if ($cfgDir -eq (Join-Path (Get-RepoRoot) 'config')) { return Join-Path (Get-RepoRoot) '.generated' }
    return Join-Path $cfgDir '.generated'
}
function Get-ConfigFingerprint([string]$ConfigPath) {
    # SHA-256 of the configuration and its env file: any edit to either changes it.
    $bytes = [IO.File]::ReadAllBytes($ConfigPath)
    $envFile = Get-EnvFilePath $ConfigPath
    if (Test-Path $envFile) { $bytes += [IO.File]::ReadAllBytes($envFile) }
    return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([byte[]]$bytes))
}
# The full pre-check leaves this record when it passes; the deploy skips its own full pre-check only while the record
# is recent and the files are unchanged.
$script:PrecheckValidHours = 24
function Get-PrecheckRecordPath([string]$ConfigPath) { return Join-Path (Get-GeneratedDir $ConfigPath) 'precheck-passed.json' }
function Test-RecentPrecheck([string]$ConfigPath) {
    $p = Get-PrecheckRecordPath $ConfigPath
    if (-not (Test-Path $p)) { return $false }
    try { $r = Get-Content $p -Raw | ConvertFrom-Json -AsHashtable } catch { return $false }
    if (-not $r.ContainsKey('fingerprint') -or -not $r.ContainsKey('time')) { return $false }
    return $r.fingerprint -eq (Get-ConfigFingerprint $ConfigPath) -and ((Get-Date) - [datetime]$r.time).TotalHours -lt $script:PrecheckValidHours
}
function Get-DeploymentLabel([string]$ConfigPath) {
    # deployments/<name>/landing-zone.yaml -> <name>; any other file -> its path.
    $dir = Split-Path $ConfigPath
    if ((Split-Path $dir) -eq (Get-DeploymentsDir)) { return Split-Path $dir -Leaf }
    return $ConfigPath
}
function Read-EnvFile([string]$EnvFile) {
    # KEY=VALUE lines, # comments. Returns the values without touching the session.
    $values = @{}
    if (-not (Test-Path $EnvFile)) { return $values }
    foreach ($line in Get-Content $EnvFile) {
        if ($line -match '^\s*#' -or $line -notmatch '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$') { continue }
        $value = $Matches[2].Trim('"', "'")
        if ($value) { $values[$Matches[1]] = $value }
    }
    return $values
}
function Import-LandingZoneEnv([string]$ConfigPath) {
    # Loads <config folder>/landing-zone.env. Variables you set in the session yourself (a pipeline's variable group)
    # win. Values an earlier env file loaded into this session are removed first: they belong to another deployment,
    # and leaving them would point this configuration at that deployment's subscriptions.
    # The session remembers what it loaded (name and value): a variable is removed only while it still has the value
    # the file gave it, so one you changed yourself is kept.
    $marker = 'LANDINGZONE_ENV_LOADED'
    $previous = [Environment]::GetEnvironmentVariable($marker)
    if ($previous) {
        $old = $previous | ConvertFrom-Json -AsHashtable
        foreach ($k in $old.Keys) { if ([Environment]::GetEnvironmentVariable($k) -ceq $old[$k]) { [Environment]::SetEnvironmentVariable($k, $null) } }
    }
    [Environment]::SetEnvironmentVariable($marker, $null)
    $values = Read-EnvFile (Get-EnvFilePath $ConfigPath)
    $loaded = @{}
    foreach ($name in $values.Keys) {
        if (-not [Environment]::GetEnvironmentVariable($name)) { [Environment]::SetEnvironmentVariable($name, $values[$name]); $loaded[$name] = $values[$name] }
    }
    if ($loaded.Count) { [Environment]::SetEnvironmentVariable($marker, ($loaded | ConvertTo-Json -Compress)) }
}
function Get-ConfigIdentity([string]$ConfigPath) {
    # Workload and subscription IDs of a configuration, read with its own env file only (the session is not used or
    # changed). For the pre-check's "no two deployments share a workload name in the same subscription" check.
    $values = Read-EnvFile (Get-EnvFilePath $ConfigPath)
    $raw = Get-Content $ConfigPath -Raw
    # Subscription IDs that come from a variable its env file doesn't set can't be compared.
    $unresolved = @([regex]::Matches($raw, '(?m)^\s*subscriptionId:\s*"?\$\{env:([A-Za-z_][A-Za-z0-9_]*)\}') | Where-Object { -not $values.ContainsKey($_.Groups[1].Value) }).Count -gt 0
    $text = [regex]::Replace($raw, '\$\{env:([A-Za-z_][A-Za-z0-9_]*)\}', {
            param($m)
            if ($values.ContainsKey($m.Groups[1].Value)) { return $values[$m.Groups[1].Value] }
            return ''
        })
    $workload = if ($text -match '(?m)^workload:\s*"?([A-Za-z0-9]+)') { $Matches[1].ToLower() } else { 'ailz' }
    $subs = @([regex]::Matches($text, '(?m)^\s*subscriptionId:\s*"?([0-9a-fA-F-]{36})') | ForEach-Object { $_.Groups[1].Value.ToLower() } | Sort-Object -Unique)
    return [pscustomobject]@{ path = $ConfigPath; workload = $workload; subscriptions = $subs; unresolved = $unresolved }
}

$script:MissingEnvVars = [System.Collections.Generic.List[string]]::new()
function Expand-EnvPlaceholders([string]$Text) {
    $script:MissingEnvVars.Clear()
    $lines = $Text -split "`n"
    $out = foreach ($line in $lines) {
        # Placeholders in comments don't count.
        $code = $line -replace '(^|\s)#.*$', ''
        [regex]::Replace($line, '\$\{env:([A-Za-z_][A-Za-z0-9_]*)\}', {
                param($m)
                $v = [Environment]::GetEnvironmentVariable($m.Groups[1].Value)
                if ([string]::IsNullOrEmpty($v)) {
                    if ($code.Contains($m.Value) -and -not $script:MissingEnvVars.Contains($m.Groups[1].Value)) { $script:MissingEnvVars.Add($m.Groups[1].Value) }
                    return ''
                }
                return $v
            })
    }
    return $out -join "`n"
}
function Get-MissingEnvVars { return @($script:MissingEnvVars) }
function Get-Value($Object, [string]$Path, $Default = $null) {
    # Safe lookup for nested hashtables: Get-Value $cfg 'hub.new.region' 'eastus2'
    $cur = $Object
    foreach ($p in $Path.Split('.')) {
        if ($null -eq $cur) { return $Default }
        if ($cur -is [System.Collections.IDictionary]) {
            if (-not $cur.Contains($p)) { return $Default }
            $cur = $cur[$p]
        } else { return $Default }
    }
    if ($null -eq $cur -or ($cur -is [string] -and $cur -eq '')) { return $Default }
    return $cur
}
function Set-ConfigValue {
    <#
    .SYNOPSIS
    Sets one value in the YAML configuration file in place, keeping comments and layout. Adds the key (and missing
    parent keys) when it isn't there. Returns the line as written. Used by the pre-check when you confirm an alternative.
    .EXAMPLE
    Set-ConfigValue -Path deployments/contoso/landing-zone.yaml -Keys environments, prod, data, searchLocation -Value centralus
    #>
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string[]]$Keys, [Parameter(Mandatory)][string]$Value)
    $raw = Get-Content -Path $Path -Raw
    $nl = if ($raw -match "`r`n") { "`r`n" } else { "`n" }
    $lines = [System.Collections.Generic.List[string]]::new([string[]]($raw -split "`r?`n"))
    if ($lines.Count -and $lines[$lines.Count - 1] -eq '') { $lines.RemoveAt($lines.Count - 1) }
    $isContent = { param($l) $l -match '\S' -and $l -notmatch '^\s*#' }
    $indentOf = { param($l) $l.Length - $l.TrimStart().Length }
    $start = 0; $end = $lines.Count; $parentIndent = -2
    for ($k = 0; $k -lt $Keys.Count; $k++) {
        $key = $Keys[$k]; $found = -1; $childIndent = -1
        for ($i = $start; $i -lt $end; $i++) {
            if (-not (& $isContent $lines[$i])) { continue }
            $ind = & $indentOf $lines[$i]
            if ($childIndent -lt 0) { $childIndent = $ind }
            if ($ind -eq $childIndent -and $lines[$i] -match "^\s*$([regex]::Escape($key))\s*:(\s|$)") { $found = $i; break }
        }
        if ($found -lt 0) {
            # Missing: add it (and the keys below it) at the end of the parent block.
            if ($childIndent -lt 0) { $childIndent = $parentIndent + 2 }
            $at = $end
            while ($at -gt $start -and -not (& $isContent $lines[$at - 1])) { $at-- }
            $new = @()
            for ($j = $k; $j -lt $Keys.Count; $j++) {
                $pad = ' ' * ($childIndent + 2 * ($j - $k))
                $new += if ($j -eq $Keys.Count - 1) { "$pad$($Keys[$j]): $Value" } else { "$pad$($Keys[$j]):" }
            }
            $lines.InsertRange($at, [string[]]$new)
            $written = $new[-1]
            break
        }
        $line = $lines[$found]
        if ($k -eq $Keys.Count - 1) {
            $m = [regex]::Match($line, '^(\s*[^:#]+:\s*)(.*?)(\s+#.*)?$')
            if ($m.Groups[2].Value -match '\$\{env:') {
                throw "$($Keys -join '.') comes from $($m.Groups[2].Value) in $Path. Set that variable in landing-zone.env instead."
            }
            $written = "$($m.Groups[1].Value.TrimEnd()) $Value$($m.Groups[3].Value)"
            $lines[$found] = $written
            break
        }
        if ($line -match ':\s*[\{\[]') {
            # One-line mapping (primary: { ..., skuName: GlobalStandard, ... }): only its own keys can be set.
            $leaf = [regex]::Escape($Keys[-1])
            if ($k -eq $Keys.Count - 2 -and $line -match "[\{,]\s*$leaf\s*:") {
                $mm = [regex]::Match($line, "([\{,]\s*$leaf\s*:\s*)(""[^""]*""|[^,\}]*?)(\s*[,\}])")
                $lines[$found] = $line.Substring(0, $mm.Index) + $mm.Groups[1].Value + $Value + $mm.Groups[3].Value + $line.Substring($mm.Index + $mm.Length)
                $written = $lines[$found]
                break
            }
            throw "$($Keys[0..$k] -join '.') in $Path is written on one line ({ ... }); change $($Keys -join '.') there by hand."
        }
        # The block of this key: the lines after it that are indented deeper.
        $parentIndent = & $indentOf $line
        $start = $found + 1; $end = $start
        while ($end -lt $lines.Count -and (-not (& $isContent $lines[$end]) -or (& $indentOf $lines[$end]) -gt $parentIndent)) { $end++ }
        # Trailing comments and blank lines belong to the next block.
        while ($end -gt $start -and -not (& $isContent $lines[$end - 1])) { $end-- }
    }
    Set-Content -Path $Path -Value (($lines -join $nl) + $nl) -NoNewline -Encoding utf8NoBOM
    return $written.Trim()
}

function Read-LandingZoneConfig([string]$Path) {
    Import-YamlModule
    if (-not (Test-Path $Path)) { throw "Configuration file not found: $Path. Run ./scripts/New-LandingZoneConfig.ps1 -Name <name> to create one." }
    Import-LandingZoneEnv $Path
    $text = Expand-EnvPlaceholders (Get-Content $Path -Raw)
    return ($text | ConvertFrom-Yaml -Ordered)
}

# ---------------------------------------------------------------------------------------------------------------
# Plan
# ---------------------------------------------------------------------------------------------------------------
function Get-LandingZonePlan {
    param([Parameter(Mandatory)][string]$Path)
    $Path = Resolve-LandingZoneConfigPath $Path
    $cfg = Read-LandingZoneConfig $Path
    $workload = (Get-Value $cfg 'workload' 'ailz').ToLower()
    $tags = Get-Value $cfg 'tags' @{}

    # ---- Hub ------------------------------------------------------------------------------------------------
    $hubMode = Get-Value $cfg 'hub.mode' 'new'
    $hub = [ordered]@{
        mode = $hubMode; subscriptionId = $null; region = $null; resourceGroup = $null; vnetName = $null; vnetId = $null
        addressSpace = $null; firewallPrivateIp = $null; dnsZonesResourceGroupId = $null; firewallName = $null
        firewallSku = $null; bastionName = $null; bastionSku = $null; firewallSubnet = $null; bastionSubnetPrefix = $null
    }
    switch ($hubMode) {
        'new' {
            $region = Get-Value $cfg 'hub.new.region' 'eastus2'
            $short = Get-RegionShort $region
            $space = Get-Value $cfg 'hub.new.addressSpace' '10.0.0.0/22'
            $hub.subscriptionId = Get-Value $cfg 'hub.new.subscriptionId'
            $hub.region = $region
            $hub.resourceGroup = Resolve-Name (Get-Value $cfg 'hub.new.resourceGroup') "rg-hub-$short"
            $hub.vnetName = Resolve-Name (Get-Value $cfg 'hub.new.vnetName') "vnet-hub-$short"
            $hub.addressSpace = $space
            $hub.firewallName = Resolve-Name (Get-Value $cfg 'hub.new.firewall.name') "afw-hub-$short"
            $hub.firewallSku = Get-Value $cfg 'hub.new.firewall.sku' 'Basic'
            $hub.bastionName = Resolve-Name (Get-Value $cfg 'hub.new.bastion.name') "bas-hub-$short"
            $hub.bastionSku = Get-Value $cfg 'hub.new.bastion.sku' 'Basic'
            $hub.firewallSubnet = Get-CidrSubnet $space 26 0
            $hub.firewallPrivateIp = Get-CidrHost $hub.firewallSubnet 3
            $hub.bastionSubnetPrefix = Get-CidrSubnet $space 26 2
            $hub.vnetId = "/subscriptions/$($hub.subscriptionId)/resourceGroups/$($hub.resourceGroup)/providers/Microsoft.Network/virtualNetworks/$($hub.vnetName)"
            $hub.dnsZonesResourceGroupId = "/subscriptions/$($hub.subscriptionId)/resourceGroups/$($hub.resourceGroup)"
        }
        'existing' {
            $vnetId = Get-Value $cfg 'hub.existing.vnetId'
            $hub.vnetId = $vnetId
            $hub.subscriptionId = if ($vnetId) { $vnetId.Split('/')[2] } else { $null }
            $hub.resourceGroup = if ($vnetId) { $vnetId.Split('/')[4] } else { $null }
            $hub.vnetName = if ($vnetId) { $vnetId.Split('/')[-1] } else { $null }
            $hub.region = Get-Value $cfg 'hub.existing.region' 'eastus2'
            $hub.firewallPrivateIp = Get-Value $cfg 'hub.existing.firewallPrivateIp'
            $hub.dnsZonesResourceGroupId = Get-Value $cfg 'hub.existing.privateDnsZonesResourceGroupId'
            $hub.addressSpace = Get-Value $cfg 'hub.existing.addressSpace'
            $hub.bastionSubnetPrefix = Get-Value $cfg 'hub.existing.bastionSubnetPrefix'
        }
        'none' { }
        default { throw "hub.mode must be new, existing or none (found '$hubMode')." }
    }

    # ---- AI Gateway -----------------------------------------------------------------------------------------
    $placement = Get-Value $cfg 'aiGateway.placement' 'hub'
    $gw = [ordered]@{
        placement = $placement; shared = ($placement -in 'hub', 'dedicated'); subscriptionId = $null; region = $null
        resourceGroup = $null; name = $null; networkMode = $null; vnetName = $null; vnetId = $null; addressSpace = $null
        subnetName = $null; subnetPrefix = $null; subnetId = $null; peSubnetPrefix = $null
    }
    $gw.baseline = [ordered]@{
        tokensPerMinutePerCaller   = [int](Get-Value $cfg 'aiGateway.baseline.tokensPerMinutePerCaller' 50000)
        requestsPerMinutePerCaller = [int](Get-Value $cfg 'aiGateway.baseline.requestsPerMinutePerCaller' 300)
        costPerCallerPerDay        = "$(Get-Value $cfg 'aiGateway.baseline.costPerCallerPerDay' '20')"
        contentSafetySeverity      = Get-Value $cfg 'aiGateway.baseline.contentSafetySeverity' 'Medium'
        allowedClientCidrs         = @(Get-Value $cfg 'aiGateway.baseline.allowedClientCidrs' @())
    }
    $gw.mcpCallsPerMinutePerCaller = [int](Get-Value $cfg 'aiGateway.mcpCallsPerMinutePerCaller' 30)
    $gw.mcpServers = @(Get-Value $cfg 'aiGateway.mcpServers' @(
            [ordered]@{ name = 'learn'; displayName = 'Microsoft Learn'; description = 'Search and fetch official Microsoft documentation and code samples.'
                namespace = 'learn'; url = 'https://learn.microsoft.com/api/mcp'; allowedTools = @('*'); blockedTools = @('*code_sample*') }))
    $gw.inboundPrivateEndpoint = [bool](Get-Value $cfg 'aiGateway.inboundPrivateEndpoint' $false)
    if ($gw.shared) {
        if ($placement -eq 'hub') {
            if ($hubMode -eq 'none') { throw 'aiGateway.placement = hub needs a hub (hub.mode new or existing).' }
            $gw.subscriptionId = $hub.subscriptionId
            $gw.region = $hub.region
            $defaultSubnet = if ($hubMode -eq 'new') { Get-CidrSubnet $hub.addressSpace 24 1 } else { $null }
            $gw.subnetName = Get-Value $cfg 'aiGateway.hub.subnetName' 'snet-aigw'
            $gw.subnetPrefix = Resolve-Name (Get-Value $cfg 'aiGateway.hub.subnetAddressPrefix') $defaultSubnet
            $gw.vnetId = $hub.vnetId
            $gw.subnetId = "$($hub.vnetId)/subnets/$($gw.subnetName)"
        } else {
            $gw.subscriptionId = Get-Value $cfg 'aiGateway.dedicated.subscriptionId'
            $gw.region = Get-Value $cfg 'aiGateway.dedicated.region' (Get-Value $hub 'region' 'eastus2')
            $netMode = Get-Value $cfg 'aiGateway.dedicated.network.mode' 'new'
            $gw.networkMode = $netMode
            if ($netMode -eq 'new') {
                $space = Get-Value $cfg 'aiGateway.dedicated.network.addressSpace' '10.5.0.0/23'
                $gw.vnetName = Resolve-Name (Get-Value $cfg 'aiGateway.dedicated.network.vnetName') "vnet-$workload-aigw-$(Get-RegionShort $gw.region)"
                $gw.addressSpace = $space
                $gw.subnetName = 'snet-aigw'
                $gw.subnetPrefix = Get-CidrSubnet $space 24 0
                $gw.peSubnetPrefix = Get-CidrSubnet $space 24 1
            } else {
                $gw.vnetId = Get-Value $cfg 'aiGateway.dedicated.network.vnetId'
                $gw.subnetName = Get-Value $cfg 'aiGateway.dedicated.network.subnetName' 'snet-aigw'
                $gw.subnetPrefix = Get-Value $cfg 'aiGateway.dedicated.network.subnetAddressPrefix'
            }
        }
        $short = Get-RegionShort $gw.region
        $gw.resourceGroup = Resolve-Name (Get-Value $cfg 'aiGateway.resourceGroup') "rg-$workload-aigw-$short"
        $gw.name = Resolve-Name (Get-Value $cfg 'aiGateway.name') "aigw-$workload-$short"
        if (-not $gw.vnetId) {
            $gw.vnetId = "/subscriptions/$($gw.subscriptionId)/resourceGroups/$($gw.resourceGroup)/providers/Microsoft.Network/virtualNetworks/$($gw.vnetName)"
        }
        if (-not $gw.subnetId) { $gw.subnetId = "$($gw.vnetId)/subnets/$($gw.subnetName)" }
    }

    # ---- Environments ---------------------------------------------------------------------------------------
    $envs = @()
    $envCfg = Get-Value $cfg 'environments' @{}
    foreach ($envName in $envCfg.Keys) {
        $e = $envCfg[$envName]
        if (-not [bool](Get-Value $e 'enabled' $true)) { continue }
        $region = Get-Value $e 'region' 'eastus2'
        $short = Get-RegionShort $region
        $base = "$workload-$envName-$short"
        $sub = Get-Value $e 'subscriptionId'
        $suffix = Get-UniqueSuffix @($sub, $workload, $envName, $region)
        $compact = ($base -replace '-', '')
        $spokeMode = Get-Value $e 'spoke.mode' 'new'
        $x = [ordered]@{
            name            = $envName
            subscriptionId  = $sub
            region          = $region
            base            = $base
            suffix          = $suffix
            deploymentName  = "$workload-$envName"
            spokeMode       = $spokeMode
            networkRg       = Resolve-Name (Get-Value $e 'spoke.resourceGroup') "rg-$base-network"
            aiRg            = Resolve-Name (Get-Value $e 'resourceGroups.ai') "rg-$base-ai"
            opsRg           = Resolve-Name (Get-Value $e 'resourceGroups.ops') "rg-$base-ops"
            standalone      = ($hubMode -eq 'none')
            vnetName        = $null
            vnetId          = $null
            addressSpace    = $null
            existingSubnets = @{}
            peerToHub       = $false
            linkDnsZones    = $true
        }
        if ($spokeMode -eq 'new') {
            $x.vnetName = Resolve-Name (Get-Value $e 'spoke.vnetName') "vnet-$base"
            $x.addressSpace = Get-Value $e 'spoke.addressSpace'
            $x.vnetId = "/subscriptions/$sub/resourceGroups/$($x.networkRg)/providers/Microsoft.Network/virtualNetworks/$($x.vnetName)"
            $x.peerToHub = ($hubMode -ne 'none')
        } else {
            $x.vnetId = Get-Value $e 'spoke.existing.vnetId'
            $x.vnetName = if ($x.vnetId) { $x.vnetId.Split('/')[-1] } else { $null }
            $x.networkRg = if ($x.vnetId) { $x.vnetId.Split('/')[4] } else { $x.networkRg }
            $x.addressSpace = Get-Value $e 'spoke.existing.addressSpace'
            $x.existingSubnets = Get-Value $e 'spoke.existing.subnets' @{}
            $x.peerToHub = [bool](Get-Value $e 'spoke.existing.peerToHub' $false)
            $x.linkDnsZones = [bool](Get-Value $e 'spoke.existing.linkPrivateDnsZones' $true)
        }
        # Name of the hub-side peering (peer-to-<x>) and DNS zone links (link-<x>). Existing spokes in other
        # subscriptions can share a VNet name, so theirs carries a hash of the VNet ID. Same value in environment.bicep.
        $x.hubLinkName = if ($spokeMode -eq 'new' -or -not $x.vnetId) { $x.vnetName } else { "$($x.vnetName)-$(Get-UniqueSuffix @($x.vnetId))" }
        # Prefix for resource names, from the AI resource group (rg-ailz-dev-eus2-ai -> ailz-dev-eus2-ai): lowercase,
        # only characters every service accepts. Must match resourcePrefix in infra/layers/environment.bicep.
        $aiRgLower = $x.aiRg.ToLowerInvariant()
        if ($aiRgLower.StartsWith('rg-')) { $aiRgLower = $aiRgLower.Substring(3) }
        $x.resourcePrefix = $aiRgLower.Replace('_', '-').Replace('.', '-').Replace('(', '').Replace(')', '')
        # Globally unique names, so the pre-check can test that they're free. Must match the Bicep: cosmos and search
        # in infra/data/agent-standard-setup.bicep, Key Vault and registry in infra/core/agent-landing-zone.bicep.
        $cp = $x.resourcePrefix.Replace('-', ''); $p = $x.resourcePrefix
        $take = { param($s, [int]$n) $s.Substring(0, [math]::Min($n, $s.Length)) }
        $x.globalNames = [ordered]@{
            keyVault = "kv-$(& $take $cp (24 - 3 - $suffix.Length))$suffix"
            storage  = "st$(& $take $cp (24 - 5 - $suffix.Length))agt$suffix"
            cosmos   = "cosmos-$(& $take $p (44 - 8 - $suffix.Length))-$suffix"
            search   = "srch-$(& $take $p (60 - 6 - $suffix.Length))-$suffix"
            registry = "cr$(& $take $cp (50 - 2 - $suffix.Length))$suffix"
        }
        $x.modelsAccount = Resolve-Name (Get-Value $e 'foundry.modelsAccountName') "aif-$base-models-$suffix"
        # Default matches the name the agents module has always created (aif-<workload>-<env>-<region>-ai-agents-<suffix>),
        # so existing environments keep their account.
        $x.agentsAccount = Resolve-Name (Get-Value $e 'foundry.agentsAccountName') "aif-$base-ai-agents-$suffix"
        $x.projectName = Resolve-Name (Get-Value $e 'foundry.projectName') 'agents'
        $x.modelsProjectName = Resolve-Name (Get-Value $e 'foundry.modelsProjectName') 'models'   # used with features.modelsProject
        $x.models = Get-Value $e 'foundry.models'
        $x.autoModelSelection = [ordered]@{
            objective  = "$(Get-Value $e 'autoModelSelection.objective' 'Balanced')"
            precedence = "$(Get-Value $e 'autoModelSelection.precedence' 'modelFirst')"
        }
        $x.searchSku = Get-Value $e 'data.searchSku' 'basic'
        $x.searchLocation = Get-Value $e 'data.searchLocation' $region
        $x.cosmosLocation = Get-Value $e 'data.cosmosLocation' $region
        # Regions the pre-check may offer when AI Search or Cosmos DB has no capacity in theirs, in order. Empty = the
        # regions nearest the environment's (Get-NearbyRegions in lib/Checks.ps1).
        $x.alternativeRegions = @(Get-Value $e 'data.alternativeRegions' @())
        $x.governance = Get-Value $e 'governance' @{}
        $x.features = Get-Value $e 'features' @{}
        $x.runtimePrincipals = @(Get-Value $e 'access.runtimePrincipals' @())
        $x.jumpboxAdminUsername = Get-Value $e 'jumpbox.adminUsername' 'azureadmin'
        $x.jumpboxVmSize = Get-Value $e 'jumpbox.vmSize' 'Standard_D2as_v6'
        $x.aliasSuffix = if ($gw.shared) { "-$envName" } else { '' }
        $x.compact = $compact
        $x.jumpboxVm = ("vm$($compact)jb").Substring(0, [math]::Min(15, ("vm$($compact)jb").Length))
        $x.appInsightsName = "appi-$base"
        if (-not $gw.shared) {
            $x.gatewayName = "aigw-$base"
            $x.gatewayResourceGroup = "rg-$base-gateway"
            $x.gatewaySubscriptionId = $sub
        } else {
            $x.gatewayName = $gw.name
            $x.gatewayResourceGroup = $gw.resourceGroup
            $x.gatewaySubscriptionId = $gw.subscriptionId
        }
        $envs += [pscustomobject]$x
    }

    # ---- Monitoring -----------------------------------------------------------------------------------------
    # Default: the shared AI Gateway's subscription and region, else the hub's, else (no hub, per-environment
    # gateways) the first enabled environment's. The hub keys always exist (null without a hub), so test values.
    $monSub = Get-Value $cfg 'monitoring.subscriptionId' $(if ($gw.shared) { $gw.subscriptionId } elseif ($hub.subscriptionId) { $hub.subscriptionId } elseif ($envs.Count) { $envs[0].subscriptionId } else { $null })
    $monRegion = Get-Value $cfg 'monitoring.region' $(if ($gw.shared) { $gw.region } elseif ($hub.region) { $hub.region } elseif ($envs.Count) { $envs[0].region } else { 'eastus2' })
    $monShort = Get-RegionShort $monRegion
    $mon = [ordered]@{
        subscriptionId       = $monSub
        region               = $monRegion
        resourceGroup        = Resolve-Name (Get-Value $cfg 'monitoring.resourceGroup') "rg-$workload-monitor-$monShort"
        logAnalyticsName     = Resolve-Name (Get-Value $cfg 'monitoring.logAnalyticsName') "log-$workload-$monShort"
        existingWorkspaceId  = Get-Value $cfg 'monitoring.existingLogAnalyticsWorkspaceId'
        gatewayAppInsights   = "appi-$workload-aigw-$monShort"
        actionGroupName      = "ag-$workload-$monShort"
        alertEmails          = @(Get-Value $cfg 'monitoring.alertEmails' @() | Where-Object { $_ })
        retentionInDays      = [int](Get-Value $cfg 'monitoring.retentionInDays' 30)
        dashboard            = [bool](Get-Value $cfg 'monitoring.dashboard.enabled' $true)
        dashboardName        = Resolve-Name (Get-Value $cfg 'monitoring.dashboard.name') "dash-$workload-$monShort"
    }

    # ---- Firewall policy (every firewall the landing zone creates: the new hub's, and each standalone spoke's) -----
    $fw = [ordered]@{
        azureServiceTags   = @(Get-Value $cfg 'firewall.azureServiceTags' @('AzureCloud', 'AzureActiveDirectory', 'AzureFrontDoor.FirstParty') | Where-Object { $_ })
        snatPrivateTraffic = "$(Get-Value $cfg 'firewall.snatPrivateTraffic' 'auto')".ToLower()
        # Jumpbox subnets may browse any website (HTTP/HTTPS); workloads keep the allow-list.
        jumpboxInternetAccess = [bool](Get-Value $cfg 'firewall.jumpboxInternetAccess' $true)
    }
    # Checked here, not only in the pre-check: a typo must never silently become auto, and an empty list would only
    # fail deep inside the firewall deployment.
    if ($fw.snatPrivateTraffic -notin 'auto', 'true', 'false') { throw "firewall.snatPrivateTraffic must be auto, true or false (found '$($fw.snatPrivateTraffic)')." }
    if (-not $fw.azureServiceTags.Count) { throw 'firewall.azureServiceTags is empty: the workloads could not reach Microsoft Entra ID or Azure services. Remove the key to use the default.' }

    return [pscustomobject]@{
        source       = (Resolve-Path $Path).Path
        tenantId     = Get-Value $cfg 'tenantId'
        workload     = $workload
        tags         = $tags
        hub          = [pscustomobject]$hub
        gateway      = [pscustomobject]$gw
        monitoring   = [pscustomobject]$mon
        firewall     = [pscustomobject]$fw
        environments = $envs
        raw          = $cfg
    }
}
