<#
.SYNOPSIS
Records the three "Configure" terminal demos (wizard, template, example) as asciicast files, by running the real
scripts in a throw-away copy of the repository with fictitious IDs. Azure CLI sign-in lookups are stubbed, so no real
tenant, subscription or user appears. Output: docs/media/configure-*.cast (convert to SVG with Render-Recordings.ps1).

.EXAMPLE
./tools/recordings/Record-ConfigureDemos.ps1
#>
param(
    [string]$OutputDirectory = "$PSScriptRoot/../../docs/media"
)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path "$PSScriptRoot/../..").Path
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$OutputDirectory = (Resolve-Path $OutputDirectory).Path
$shownRoot = 'C:\azure-ai-landing-zone'

# ---- Fictitious identities ---------------------------------------------------------------------------------------
$fake = [ordered]@{
    TENANT = '5e8a1c2d-3b4f-4a6e-9c0d-1f2e3a4b5c6d'
    HUB    = '7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b'
    CORP   = '4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e'
    USER   = '3c5e7a90-2b4d-4f6a-9e8c-1b3d5f7a9c1e'
    UPN    = 'engineer@contoso.com'
}

# ---- asciicast writer ---------------------------------------------------------------------------------------------
$script:events = $null; $script:clock = 0.0
$ansi = @{ cyan = "`e[36m"; green = "`e[32m"; yellow = "`e[33m"; red = "`e[31m"; gray = "`e[90m"; bold = "`e[1m"; reset = "`e[0m" }
function Start-Cast { $script:events = [System.Collections.Generic.List[string]]::new(); $script:clock = 0.3 }
function Add-Out([string]$Text, [double]$Delay = 0.05) {
    $script:clock += $Delay
    $script:events.Add((ConvertTo-Json -Compress @($script:clock, 'o', $Text)))
}
function Add-Typed([string]$Text, [double]$PerChar = 0.035) { foreach ($c in $Text.ToCharArray()) { Add-Out "$c" $PerChar } }
function Add-Prompt { Add-Out "$($ansi.bold)PS $shownRoot>$($ansi.reset) " 0.6 }
function Add-Comment([string]$Text) { Add-Prompt; Add-Out "$($ansi.gray)# $Text$($ansi.reset)" 0.2; Add-Out "`r`n" 0.9 }
function Add-Line([string]$Line) {
    $color = if ($Line -match '^==>') { $ansi.cyan } elseif ($Line -match '^\s+OK\s') { $ansi.green } elseif ($Line -match '^\s+XX\s') { $ansi.red } elseif ($Line -match '^\s+!!\s|^\s+\.\.\s') { $ansi.yellow } elseif ($Line -match 'PASSED|passed|written to') { $ansi.green } else { '' }
    Add-Out ($(if ($color) { "$color$Line$($ansi.reset)" } else { $Line }) + "`r`n") 0.06
}
function Save-Cast([string]$Name, [string]$Title) {
    $header = @{ version = 2; width = 118; height = 32; timestamp = 1764460800; title = $Title; env = @{ SHELL = 'pwsh'; TERM = 'xterm-256color' } } | ConvertTo-Json -Compress
    Set-Content -Path (Join-Path $OutputDirectory $Name) -Value (@($header) + $script:events) -Encoding utf8
    Write-Host "Recorded $Name ($([math]::Round($script:clock)) s)"
}

# ---- Sandbox copy of the repository ------------------------------------------------------------------------------
$sandbox = Join-Path ([IO.Path]::GetTempPath()) "ailz-rec-$(Get-Random)"
New-Item -ItemType Directory $sandbox | Out-Null
foreach ($d in 'config', 'scripts', 'infra') { Copy-Item (Join-Path $repo $d) (Join-Path $sandbox $d) -Recurse }
Remove-Item (Join-Path $sandbox 'config/landing-zone.yaml'), (Join-Path $sandbox 'config/landing-zone.env') -ErrorAction SilentlyContinue

function Invoke-Sandboxed([scriptblock]$Block) {
    # Runs a block in the sandbox with fictitious environment values and a stub for 'az' sign-in lookups.
    Push-Location $sandbox
    $saved = @{}
    foreach ($v in 'AILZ_TENANT_ID', 'AILZ_HUB_SUBSCRIPTION_ID', 'AILZ_CORP_SUBSCRIPTION_ID', 'AILZ_OPERATOR_OBJECT_ID', 'AILZ_ALERT_EMAIL', 'AILZ_DEV_SUBSCRIPTION_ID', 'AILZ_PROD_SUBSCRIPTION_ID') {
        $saved[$v] = [Environment]::GetEnvironmentVariable($v); [Environment]::SetEnvironmentVariable($v, $null)
    }
    function global:az {
        $global:LASTEXITCODE = 0
        $a = $args -join ' '
        if ($a -like 'account show*') { return (@{ tenantId = $fake.TENANT; id = $fake.CORP; name = 'contoso-landing-zone'; user = @{ name = $fake.UPN; type = 'user' } } | ConvertTo-Json) }
        if ($a -like 'ad signed-in-user show*') { return (@{ id = $fake.USER; userPrincipalName = $fake.UPN } | ConvertTo-Json) }
        if ($a -like 'version*') { return '{"azure-cli":"2.93.0"}' }
        $global:LASTEXITCODE = 0; return ''
    }
    try {
        $out = & $Block *>&1 | ForEach-Object { "$_" }
    } finally {
        Remove-Item function:global:az -ErrorAction SilentlyContinue
        foreach ($v in $saved.Keys) { [Environment]::SetEnvironmentVariable($v, $saved[$v]) }
        Pop-Location
    }
    return @($out | ForEach-Object { $_.Replace($sandbox, $shownRoot).Replace(($sandbox -replace '\\', '/'), $shownRoot) })
}

function Add-Command([string]$Command, [scriptblock]$Block, [int]$MaxLines = 40) {
    Add-Prompt; Add-Typed $Command; Add-Out "`r`n" 0.4
    if ($Block) {
        $lines = Invoke-Sandboxed $Block
        foreach ($l in ($lines | Select-Object -First $MaxLines)) { Add-Line $l }
    }
}

$envContent = @"
AILZ_TENANT_ID=$($fake.TENANT)
AILZ_HUB_SUBSCRIPTION_ID=$($fake.HUB)
AILZ_CORP_SUBSCRIPTION_ID=$($fake.CORP)
AILZ_OPERATOR_OBJECT_ID=$($fake.USER)
AILZ_ALERT_EMAIL=ai-platform-team@contoso.com
AILZ_DEV_SUBSCRIPTION_ID=$($fake.CORP)
AILZ_PROD_SUBSCRIPTION_ID=$($fake.CORP)
"@

# =====================================================================================================================
# 1. Wizard
# =====================================================================================================================
Start-Cast
Add-Comment 'Option A: the wizard asks the questions and writes config/landing-zone.yaml'
$answers = [System.Collections.Generic.Queue[string]]::new()
@(
    '', 'ailz', '', '',                           # tenant (default), workload, tags
    'new', $fake.HUB, 'eastus2', '', '', '10.0.0.0/22', 'Standard', 'Basic',   # hub
    'hub', '', '', '', '', '',                    # gateway placement, subnet (auto), baseline (defaults)
    'ai-platform-team@contoso.com', '', '',       # monitoring
    'y', $fake.CORP, 'eastus2', 'new', '', '10.10.0.0/21', '', '', '', '', '', '', 'basic', '', '', '', '', 'y', '', 'y', 'y', 'y', 'n', 'n',   # dev
    'n',                                          # test
    'y', $fake.CORP, 'eastus2', 'new', '', '10.11.0.0/21', '', '', '', '', '', '', 'standard', '', '', '', '', 'y', '', 'n', 'y', 'n', 'n'    # prod
) | ForEach-Object { $answers.Enqueue($_) }
$global:ReplayAnswers = $answers
Add-Command './scripts/New-LandingZoneConfig.ps1' {
    function global:Read-Host([string]$Prompt, [switch]$AsSecureString) {
        $a = if ($global:ReplayAnswers.Count) { $global:ReplayAnswers.Dequeue() } else { '' }
        Write-Host "`u{1}ASK|$Prompt|$a"
        return $a
    }
    try { & ./scripts/New-LandingZoneConfig.ps1 -Path config/landing-zone.yaml } finally { Remove-Item function:global:Read-Host -ErrorAction SilentlyContinue }
} -MaxLines 500
# Re-type the answers so they look typed
$typed = [System.Collections.Generic.List[string]]::new()
foreach ($e in $script:events) {
    $o = ($e | ConvertFrom-Json)[2]
    if ($o -match "^\x1b\[[0-9;]*m?`u{1}ASK\|(.*)\|(.*)\x1b\[0m\r\n$" -or $o -match "^`u{1}ASK\|(.*)\|(.*)\r\n$") { $typed.Add("ASK`t$($Matches[1])`t$($Matches[2])") } else { $typed.Add("RAW`t$e") }
}
Start-Cast
foreach ($t in $typed) {
    $p = $t.Split("`t", 3)
    if ($p[0] -eq 'ASK') { Add-Out "$($p[1]): " 0.35; if ($p[2]) { Add-Typed $p[2] 0.05 } else { Add-Out '' 0.3 }; Add-Out "`r`n" 0.25 }
    else { $o = ($p[1] | ConvertFrom-Json); Add-Out $o[2] ([double]0.04) }
}
Add-Command './scripts/Test-LandingZoneConfig.ps1 -SkipAzureChecks' {
    Set-Content config/landing-zone.env $envContent
    & ./scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml -SkipAzureChecks
}
Add-Out '' 2
Save-Cast 'configure-wizard.cast' 'Configure with the wizard'

# =====================================================================================================================
# 2. Full template
# =====================================================================================================================
Remove-Item (Join-Path $sandbox 'config/landing-zone.yaml'), (Join-Path $sandbox 'config/landing-zone.env') -ErrorAction SilentlyContinue
Start-Cast
Add-Comment 'Option B: start from the full template'
Add-Command 'Copy-Item config/landing-zone.example.yaml config/landing-zone.yaml' { Copy-Item config/landing-zone.example.yaml config/landing-zone.yaml }
Add-Command 'Copy-Item config/landing-zone.env.example config/landing-zone.env' { Copy-Item config/landing-zone.env.example config/landing-zone.env }
Add-Comment 'Fill in config/landing-zone.env with your tenant, subscriptions, object ID and alert email'
Add-Command 'Get-Content config/landing-zone.env | Select-String "^AILZ_(TENANT|HUB|CORP|OPERATOR|ALERT)"' {
    Set-Content config/landing-zone.env $envContent
    Get-Content config/landing-zone.env | Select-String '^AILZ_(TENANT|HUB|CORP|OPERATOR|ALERT)'
}
Add-Comment 'Edit config/landing-zone.yaml in VS Code: hub, AI Gateway placement, environments (Ctrl+Space for suggestions)'
Add-Command 'Select-String "^\s+(mode|placement|addressSpace):" config/landing-zone.yaml' {
    Select-String '^\s+(mode|placement|addressSpace):' config/landing-zone.yaml | ForEach-Object { "  line $($_.LineNumber): $($_.Line.Trim())" }
}
Add-Command './scripts/Test-LandingZoneConfig.ps1 -SkipAzureChecks' { & ./scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml -SkipAzureChecks }
Add-Out '' 2
Save-Cast 'configure-template.cast' 'Configure from the template'

# =====================================================================================================================
# 3. Example
# =====================================================================================================================
Remove-Item (Join-Path $sandbox 'config/landing-zone.yaml'), (Join-Path $sandbox 'config/landing-zone.env') -ErrorAction SilentlyContinue
Start-Cast
Add-Comment 'Option B: start from an example close to your scenario'
Add-Command 'Get-ChildItem config/examples -Name' { Get-ChildItem config/examples -Name }
Add-Command 'Copy-Item config/examples/existing-hub.yaml config/landing-zone.yaml' { Copy-Item config/examples/existing-hub.yaml config/landing-zone.yaml }
Add-Comment 'Replace the hub VNet ID, firewall IP and DNS resource group with your own hub''s values'
Add-Command 'Select-String "vnetId|firewallPrivateIp|privateDnsZones|subnetAddressPrefix" config/landing-zone.yaml' {
    Select-String 'vnetId|firewallPrivateIp|privateDnsZones|subnetAddressPrefix' config/landing-zone.yaml | ForEach-Object { "  line $($_.LineNumber): $($_.Line.Trim())" }
}
Add-Command 'Copy-Item config/landing-zone.env.example config/landing-zone.env' { Copy-Item config/landing-zone.env.example config/landing-zone.env }
Add-Comment 'Fill in config/landing-zone.env, then check the configuration'
Add-Command './scripts/Test-LandingZoneConfig.ps1 -SkipAzureChecks' {
    Set-Content config/landing-zone.env $envContent
    & ./scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml -SkipAzureChecks
}
Add-Out '' 2
Save-Cast 'configure-example.cast' 'Configure from an example'

Remove-Item $sandbox -Recurse -Force
