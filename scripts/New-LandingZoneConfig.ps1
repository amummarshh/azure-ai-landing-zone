<#
.SYNOPSIS
Stage 0, configure. Creates a deployment folder, deployments/<name>/, with the deployment's landing-zone.yaml:
  - the wizard (default) asks the questions that describe your environment and writes the file;
  - -FromTemplate copies one of the templates into the folder as its landing-zone.yaml, plus an env file for your IDs,
    for you to edit. The templates in config/ are never changed:
      full                     config/landing-zone.example.yaml, every setting with a comment
      existing-hub             config/examples/existing-hub.yaml
      existing-spoke           config/examples/existing-spoke.yaml
      dedicated-gateway        config/examples/dedicated-gateway.yaml
      per-environment-gateway  config/examples/per-environment-gateway.yaml
Press Enter to accept the [default] shown. Every script then takes -Config <name>.

Each landing zone gets its own folder, and an existing folder is never overwritten: you need a deployment's file to
update or delete that landing zone. deployments/ is git-ignored, so no Git command can change or remove it either.

.EXAMPLE
./scripts/New-LandingZoneConfig.ps1 -Name contoso
./scripts/New-LandingZoneConfig.ps1 -Name contoso -FromTemplate full
./scripts/New-LandingZoneConfig.ps1 -Name contoso -FromTemplate dedicated-gateway
#>
param(
    [string]$Name,
    # 'example' is the earlier name of 'full', still accepted.
    [ValidateSet('full', 'existing-hub', 'existing-spoke', 'dedicated-gateway', 'per-environment-gateway', 'example')]
    [string]$FromTemplate
)
. "$PSScriptRoot/common.ps1"
. "$PSScriptRoot/lib/Config.ps1"
Import-YamlModule

function Get-NewDeploymentFolder([string]$Wanted, [string]$Default) {
    # Asks until the name is valid and its folder doesn't exist yet. Never returns an existing folder.
    $existing = @(Get-DeploymentConfigs | ForEach-Object { $_.name })
    if ($existing.Count) { Write-Host "    Existing deployments (kept as they are): $($existing -join ', ')" }
    $n = $Wanted
    while ($true) {
        if (-not $n) {
            $suggest = $Default; $i = 2
            while (Test-Path (Join-Path (Get-DeploymentsDir) $suggest)) { $suggest = "$Default-$i"; $i++ }
            $n = Read-Host "Deployment name, the folder deployments/<name>/ (lowercase letters, digits, hyphens) [$suggest]"
            if ([string]::IsNullOrWhiteSpace($n)) { $n = $suggest }
            $n = $n.Trim()
        }
        $dir = Join-Path (Get-DeploymentsDir) $n
        if (-not (Test-DeploymentName $n)) { Write-Host "    '$n': use 2 to 31 lowercase letters, digits or hyphens, starting with a letter or digit." -ForegroundColor Yellow }
        elseif (Test-Path $dir) { Write-Host "    deployments/$n already exists and is never overwritten: it is another landing zone's configuration. Choose another name." -ForegroundColor Yellow }
        else { return $dir }
        if ($Wanted) { throw "Nothing was created: -Name $n can't be used (see above). Choose another -Name." }
        $n = ''
    }
}

if ($FromTemplate) {
    $dir = Get-NewDeploymentFolder $Name 'ailz'
    if ($FromTemplate -eq 'example') { $FromTemplate = 'full' }
    $srcRel = if ($FromTemplate -eq 'full') { 'config/landing-zone.example.yaml' } else { "config/examples/$FromTemplate.yaml" }
    $src = Join-Path (Get-RepoRoot) $srcRel
    New-Item -ItemType Directory -Path $dir | Out-Null
    $yaml = (Get-Content $src -Raw) -replace '(?m)^# yaml-language-server: \$schema=\S+', '# yaml-language-server: $$schema=../../config/landing-zone.schema.json'
    if ($yaml -notmatch 'yaml-language-server') { $yaml = "# yaml-language-server: `$schema=../../config/landing-zone.schema.json`n" + $yaml }
    Set-Content -Path (Join-Path $dir 'landing-zone.yaml') -Value $yaml -NoNewline -Encoding utf8NoBOM
    Copy-Item (Join-Path (Get-RepoRoot) 'config/landing-zone.env.example') (Join-Path $dir 'landing-zone.env')
    $n = Split-Path $dir -Leaf
    Write-Ok "Created deployments/$n/ with your own copies of the $FromTemplate template:"
    Write-Host "    deployments/$n/landing-zone.yaml   copied from $srcRel (the template itself is unchanged)"
    Write-Host "    deployments/$n/landing-zone.env    copied from config/landing-zone.env.example"
    Write-Host 'Next:' -ForegroundColor Green
    Write-Host "    1. Edit your configuration (every setting is explained in config/landing-zone.example.yaml):  code deployments/$n/landing-zone.yaml" -ForegroundColor Green
    Write-Host "    2. Fill in your IDs and emails between the quotes:  code deployments/$n/landing-zone.env" -ForegroundColor Green
    Write-Host "    3. Prepare Azure:  ./scripts/Initialize-Prerequisites.ps1 -Config $n" -ForegroundColor Green
    return
}

function Ask([string]$Question, [string]$Default = '') {
    $suffix = if ($Default) { " [$Default]" } else { '' }
    $a = Read-Host "$Question$suffix"
    if ([string]::IsNullOrWhiteSpace($a)) { return $Default }
    return $a.Trim()
}
function AskChoice([string]$Question, [string[]]$Choices, [string]$Default) {
    while ($true) {
        $a = Ask "$Question ($($Choices -join ' / '))" $Default
        if ($Choices -contains $a) { return $a }
        Write-Host "    Please answer one of: $($Choices -join ', ')" -ForegroundColor Yellow
    }
}
function AskYesNo([string]$Question, [bool]$Default) {
    $a = AskChoice $Question @('y', 'n') $(if ($Default) { 'y' } else { 'n' })
    return $a -eq 'y'
}
function AskSubscription([string]$Question, [string]$Default) {
    while ($true) {
        $a = Ask $Question $Default
        if ($a -match '^[0-9a-fA-F-]{36}$') { return $a }
        Write-Host '    Enter a subscription ID (GUID). List yours with: az account list -o table' -ForegroundColor Yellow
    }
}

$account = Invoke-AzCli account show -AllowFailure
$me = Invoke-AzCli ad signed-in-user show -AllowFailure
Write-Host ''
Write-Host 'Azure AI Landing Zone: configuration wizard' -ForegroundColor Cyan
Write-Host 'Answer each question, or press Enter for the default in brackets.'

# ---- General ----------------------------------------------------------------------------------------------------
Write-Step 'General'
$cfg = [ordered]@{ version = 1 }
$cfg.tenantId = Ask 'Microsoft Entra tenant ID' "$($account.tenantId)"
while ($true) {
    # Checked here, not only by the pre-check: the name goes into every resource name, and longer names break the
    # AI Gateway (24) and Key Vault limits.
    $cfg.workload = Ask 'Workload short name, used in resource names (2-6 lowercase letters or digits)' 'ailz'
    if ($cfg.workload -cmatch '^[a-z0-9]{2,6}$') { break }
    Write-Host "    '$($cfg.workload)' has $($cfg.workload.Length) characters. Use 2 to 6 lowercase letters or digits, for example ailz2." -ForegroundColor Yellow
}
# The folder is chosen now, not at the end: a name already taken is refused before you answer everything else.
$dir = Get-NewDeploymentFolder $Name $cfg.workload
$Path = Join-Path $dir 'landing-zone.yaml'
$cfg.tags = [ordered]@{ costCenter = (Ask 'Cost center tag' 'ai-platform'); owner = (Ask 'Owner tag' 'ai-platform-team') }

# ---- Hub --------------------------------------------------------------------------------------------------------
Write-Step '1. Hub (connectivity)'
Write-Host '    existing = you already have a hub VNet with a firewall and the privatelink DNS zones'
Write-Host '    new      = we deploy a hub (VNet, Azure Firewall, Bastion, private DNS zones)'
Write-Host '    none     = no hub; each environment gets its own firewall, Bastion and DNS zones'
$hubMode = AskChoice 'Hub' @('existing', 'new', 'none') 'new'
$hub = [ordered]@{ mode = $hubMode }
$hubRegion = 'eastus2'
if ($hubMode -eq 'new') {
    $hubSub = AskSubscription 'Connectivity subscription ID for the hub' "$($account.id)"
    $hubRegion = Ask 'Hub region' 'eastus2'
    # The default hub names (rg-hub-<region>, vnet-hub-<region>) don't include the workload. If another landing zone
    # already has a hub under those names in this subscription, deploying would change it, so suggest names with this
    # workload in them instead, and re-ask until the names are free.
    $short = Get-RegionShort $hubRegion
    $names = [ordered]@{ resourceGroup = 'auto'; vnetName = 'auto'; firewall = 'auto'; bastion = 'auto' }
    Write-Host "    ..  checking whether rg-hub-$short is free"
    $owner = Get-HubOwner $hubSub "rg-hub-$short" "vnet-hub-$short" $cfg.workload
    if ($owner) {
        Write-Host "    rg-hub-$short/vnet-hub-$short already exists and belongs to $owner." -ForegroundColor Yellow
        Write-Host '    A new hub with the same names would change that hub, so this landing zone gets its own names:' -ForegroundColor Yellow
        $names = [ordered]@{ resourceGroup = "rg-$($cfg.workload)-hub-$short"; vnetName = "vnet-$($cfg.workload)-hub-$short"
            firewall = "afw-$($cfg.workload)-hub-$short"; bastion = "bas-$($cfg.workload)-hub-$short" }
    }
    while ($true) {
        $rg = Ask 'Hub resource group' $names.resourceGroup
        $vnetName = Ask 'Hub VNet name' $names.vnetName
        $checkRg = Resolve-Name $rg "rg-hub-$short"; $checkVnet = Resolve-Name $vnetName "vnet-hub-$short"
        $taken = Get-HubOwner $hubSub $checkRg $checkVnet $cfg.workload
        if (-not $taken) { break }
        Write-Host "    $checkRg/$checkVnet already exists and belongs to $taken. Enter other names." -ForegroundColor Yellow
        $names.resourceGroup = "rg-$($cfg.workload)-hub-$short"; $names.vnetName = "vnet-$($cfg.workload)-hub-$short"
    }
    if ($names.firewall -ne 'auto') { $names.firewall = Ask 'Firewall name' $names.firewall; $names.bastion = Ask 'Bastion name' $names.bastion }
    $hub.new = [ordered]@{
        subscriptionId = $hubSub
        region         = $hubRegion
        resourceGroup  = $rg
        vnetName       = $vnetName
        addressSpace   = Ask 'Hub address space (/22 or larger)' '10.0.0.0/22'
        firewall       = [ordered]@{ name = $names.firewall; sku = (AskChoice 'Firewall SKU' @('Basic', 'Standard', 'Premium') 'Standard') }
        bastion        = [ordered]@{ name = $names.bastion; sku = (AskChoice 'Bastion SKU' @('Basic', 'Standard') 'Basic') }
    }
} elseif ($hubMode -eq 'existing') {
    $vnetId = Ask 'Resource ID of your hub VNet'
    $hubRegion = Ask 'Hub region' 'eastus2'
    $hub.existing = [ordered]@{
        vnetId                         = $vnetId
        region                         = $hubRegion
        addressSpace                   = Ask 'Hub address space (for overlap checks)'
        firewallPrivateIp              = Ask 'Private IP of the hub firewall'
        privateDnsZonesResourceGroupId = Ask 'Resource ID of the resource group that holds the privatelink DNS zones'
    }
}
$cfg.hub = $hub

# ---- AI Gateway -------------------------------------------------------------------------------------------------
Write-Step '2. AI Gateway'
Write-Host '    hub            = one shared gateway in the hub VNet (default)'
Write-Host '    dedicated      = one shared gateway in its own VNet and subscription, peered to the hub'
Write-Host '    perEnvironment = one gateway in each environment''s spoke'
$placementChoices = if ($hubMode -eq 'none') { @('perEnvironment') } else { @('hub', 'dedicated', 'perEnvironment') }
$placement = AskChoice 'AI Gateway placement' $placementChoices $placementChoices[0]
$gw = [ordered]@{ placement = $placement; name = 'auto'; resourceGroup = 'auto' }
if ($placement -eq 'hub') {
    $gw.hub = [ordered]@{
        subnetName          = 'snet-aigw'
        subnetAddressPrefix = Ask 'Gateway subnet in the hub (auto = 2nd /24 of a new hub; existing hub: a free /24)' $(if ($hubMode -eq 'new') { 'auto' } else { '' })
    }
} elseif ($placement -eq 'dedicated') {
    $netMode = AskChoice 'Gateway VNet' @('new', 'existing') 'new'
    $gw.dedicated = [ordered]@{
        subscriptionId = AskSubscription 'Subscription for the AI Gateway' "$($account.id)"
        region         = Ask 'Gateway region' $hubRegion
        network        = $(if ($netMode -eq 'new') {
                [ordered]@{ mode = 'new'; vnetName = 'auto'; addressSpace = (Ask 'Gateway VNet address space (/23)' '10.5.0.0/23') }
            } else {
                [ordered]@{ mode = 'existing'; vnetId = (Ask 'Resource ID of the existing VNet'); subnetName = 'snet-aigw'; subnetAddressPrefix = (Ask 'Free /24 for the gateway subnet') }
            })
    }
}
$gw.baseline = [ordered]@{
    tokensPerMinutePerCaller   = [int](Ask 'Gateway-wide tokens per minute per caller' '50000')
    requestsPerMinutePerCaller = [int](Ask 'Gateway-wide requests per minute per caller' '300')
    costPerCallerPerDay        = Ask 'Gateway-wide US dollars per caller per day' '20'
    contentSafetySeverity      = AskChoice 'Content safety threshold' @('Low', 'Medium', 'High') 'Medium'
    allowedClientCidrs         = @()
}
$cfg.aiGateway = $gw

# ---- Monitoring -------------------------------------------------------------------------------------------------
Write-Step '3. Monitoring'
$emails = Ask 'Email addresses for alerts and budgets (comma separated, optional)'
$cfg.monitoring = [ordered]@{
    resourceGroup                   = 'auto'
    existingLogAnalyticsWorkspaceId = Ask 'Existing Log Analytics workspace resource ID (Enter to create one)' ''
    retentionInDays                 = [int](Ask 'Log retention in days' '30')
    alertEmails                     = @($emails.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

# ---- Environments -----------------------------------------------------------------------------------------------
Write-Step '4. Environments'
$cfg.environments = [ordered]@{}
$defaults = @{ dev = '10.10.0.0/21'; test = '10.12.0.0/21'; prod = '10.11.0.0/21' }
foreach ($name in 'dev', 'test', 'prod') {
    Write-Host ''
    if (-not (AskYesNo "Do you need a $name environment?" ($name -ne 'test'))) { $cfg.environments[$name] = [ordered]@{ enabled = $false }; continue }
    $e = [ordered]@{ enabled = $true }
    $e.subscriptionId = AskSubscription "  $name subscription ID" "$($account.id)"
    $e.region = Ask "  $name region" $hubRegion
    $spokeMode = AskChoice "  $name spoke VNet" @('new', 'existing') 'new'
    if ($spokeMode -eq 'new') {
        $e.spoke = [ordered]@{ mode = 'new'; resourceGroup = 'auto'; vnetName = (Ask "  $name VNet name" 'auto'); addressSpace = (Ask "  $name address space (/21)" $defaults[$name]) }
    } else {
        $vnetId = Ask "  Resource ID of the existing $name VNet"
        $sn = [ordered]@{}
        foreach ($k in 'agent', 'privateEndpoints') {
            $id = Ask "  Existing '$k' subnet resource ID (Enter to create a new subnet)"
            $sn[$k] = [ordered]@{ id = $id; addressPrefix = $(if ($id) { '' } else { Ask "  Address prefix for the new '$k' subnet" }) }
        }
        $e.spoke = [ordered]@{ mode = 'existing'; existing = [ordered]@{
                vnetId = $vnetId; addressSpace = (Ask '  Address space of that VNet (for overlap checks)')
                peerToHub = (AskYesNo '  Should we create the peering to the hub?' $false)
                linkPrivateDnsZones = (AskYesNo '  Link the hub privatelink DNS zones to this VNet?' $true)
                subnets = $sn } }
    }
    $e.foundry = [ordered]@{
        modelsAccountName = Ask "  Foundry account for $name models" 'auto'
        agentsAccountName = Ask "  Foundry account for $name agents" 'auto'
        projectName       = Ask "  Foundry project name" 'agents'
        models            = [ordered]@{
            primary    = [ordered]@{ deploymentName = 'gpt-5-mini'; modelName = 'gpt-5-mini'; modelVersion = '2025-08-07'; skuName = 'GlobalStandard'; capacity = [int](Ask '  Primary model capacity (K tokens per minute)' '50') }
            failover   = [ordered]@{ deploymentName = 'gpt-5-mini-dz'; modelName = 'gpt-5-mini'; modelVersion = '2025-08-07'; skuName = 'DataZoneStandard'; capacity = [int](Ask '  Failover model capacity' '50') }
            embeddings = [ordered]@{ deploymentName = 'text-embedding-3-large'; modelName = 'text-embedding-3-large'; modelVersion = '1'; skuName = 'GlobalStandard'; capacity = [int](Ask '  Embeddings capacity' '50') }
        }
    }
    $e.data = [ordered]@{ searchSku = (AskChoice '  AI Search SKU' @('basic', 'standard') $(if ($name -eq 'prod') { 'standard' } else { 'basic' })); searchLocation = '' }
    $e.governance = [ordered]@{
        tokensPerMinutePerCaller = [int](Ask '  Tokens per minute per caller' $(if ($name -eq 'prod') { '50000' } else { '20000' }))
        tokensPerDayPerCaller    = [int](Ask '  Tokens per day per caller' $(if ($name -eq 'prod') { '5000000' } else { '1000000' }))
        costPerCallerPerDay      = Ask '  US dollars per caller per day' $(if ($name -eq 'prod') { '50' } else { '5' })
        monthlyBudget            = [int](Ask '  Monthly Azure budget for this environment' $(if ($name -eq 'prod') { '3000' } else { '1500' }))
        contentSafetySeverity    = 'Medium'
    }
    $principals = @()
    if ($me -and (AskYesNo "  Give yourself ($($me.userPrincipalName)) access to $name models and the Foundry project?" $true)) {
        $principals += [ordered]@{ objectId = $me.id; type = 'User' }
    }
    $group = Ask '  Object ID of an Entra group that should also have access (optional)'
    if ($group) { $principals += [ordered]@{ objectId = $group; type = 'Group' } }
    $e.access = [ordered]@{ runtimePrincipals = $principals }
    $e.features = [ordered]@{
        jumpbox                  = AskYesNo '  Deploy a jumpbox (to reach private resources and the Foundry portal)?' ($name -eq 'dev')
        gatewayConnection        = AskYesNo '  Connect the Foundry project to the AI Gateway (prompt agents)?' $true
        modelsProject            = AskYesNo '  Also create a project on the Foundry models resource (playground, evaluations; calls there bypass the gateway)?' $true
        testAliases              = AskYesNo '  Add test aliases (tiny limits) so the smoke tests can prove the 429, 403 and failover?' $true
        containerRegistry        = AskYesNo '  Deploy a Container Registry?' $false
        containerAppsEnvironment = AskYesNo '  Deploy a Container Apps environment?' $false
        autoModelSelection       = AskYesNo '  Add the chat-auto alias: model router picks gpt-5-nano, gpt-5-mini or gpt-5 per prompt (AI Gateway preview)?' $false
        # Written explicitly, off: deleting the landing zone then purges the Key Vault and leaves nothing behind.
        # true would keep a deleted vault (and its name) for 7 days, and can never be turned off again.
        keyVaultPurgeProtection  = $false
    }
    if ($e.features.autoModelSelection) {
        # The two extra chat models behind chat-auto, next to the primary (gpt-5-mini); all three are in model router's pool.
        $e.foundry.models.additional = @(
            [ordered]@{ deploymentName = 'gpt-5-nano'; modelName = 'gpt-5-nano'; modelVersion = '2025-08-07'; skuName = 'GlobalStandard'; capacity = [int](Ask '  gpt-5-nano capacity (K tokens per minute)' '50') }
            [ordered]@{ deploymentName = 'gpt-5'; modelName = 'gpt-5'; modelVersion = '2025-08-07'; skuName = 'GlobalStandard'; capacity = [int](Ask '  gpt-5 capacity (K tokens per minute)' '20') }
        )
        $e.autoModelSelection = [ordered]@{
            objective  = AskChoice '  What should model router optimize for' @('Balanced', 'Quality', 'Cost') 'Balanced'
            precedence = 'modelFirst'
        }
    }
    $vmSize = 'Standard_D2as_v6'
    if ($e.features.jumpbox) {
        # Suggest a size this subscription can actually use in the region (sizes get restricted per subscription).
        Write-Host '    ..  checking which jumpbox VM sizes are available'
        $available = @(Get-AvailableJumpboxSizes $e.region $e.subscriptionId)
        if ($available.Count) { $vmSize = $available[0]; Write-Host "    Available: $($available -join ', ')" }
        else { Write-Host '    Could not list VM sizes; the pre-check will verify the size.' -ForegroundColor Yellow }
        $vmSize = Ask '  Jumpbox VM size' $vmSize
    }
    $e.jumpbox = [ordered]@{ adminUsername = 'azureadmin'; vmSize = $vmSize }
    $cfg.environments[$name] = $e
}

# ---- Write ------------------------------------------------------------------------------------------------------
$header = @"
# yaml-language-server: `$schema=../../config/landing-zone.schema.json
# Azure AI Landing Zone configuration of deployment $(Split-Path $dir -Leaf), written by scripts/New-LandingZoneConfig.ps1 on $(Get-Date -Format 'yyyy-MM-dd').
# Every setting is explained in config/landing-zone.example.yaml. Keep this folder: you need it to update or delete
# this landing zone. Check it with:
#   ./scripts/Test-LandingZoneConfig.ps1 -Config $(Split-Path $dir -Leaf)

"@
# Never overwrite: if the folder appeared while the questions were answered, stop instead.
if (Test-Path $dir) { throw "deployments/$(Split-Path $dir -Leaf) was created by something else meanwhile; nothing was written. Run the wizard again with another name." }
New-Item -ItemType Directory -Path $dir | Out-Null
Set-Content -Path $Path -Value ($header + (ConvertTo-Yaml $cfg)) -Encoding utf8
Write-Host ''
Write-Ok "Configuration written to $Path"
Write-Host "Next: ./scripts/Initialize-Prerequisites.ps1 -Config $(Split-Path $dir -Leaf)" -ForegroundColor Green
