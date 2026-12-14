<#
.SYNOPSIS
Records the three "Configure and deploy" terminal demos (wizard, template, example) as asciicast files, by running the real
scripts in a throw-away copy of the repository with fictitious IDs. Azure CLI sign-in lookups are stubbed, so no real
tenant, subscription or user appears. Output: docs/media/configure-*.cast (convert to SVG with Render-Recordings.ps1).

.EXAMPLE
./tools/recordings/Record-ConfigureDemos.ps1
#>
param(
    [string]$OutputDirectory = "$PSScriptRoot/../../docs/media",

    # Playback speed: 1 = normal, 0.5 = twice as slow, 2 = twice as fast. Also adds a reading pause after each
    # command's output, longer when the command printed more lines.
    [double]$Speed = 0.6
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
    $script:clock += $Delay / $Speed
    $script:events.Add((ConvertTo-Json -Compress @($script:clock, 'o', $Text)))
}
function Add-Typed([string]$Text, [double]$PerChar = 0.035) { foreach ($c in $Text.ToCharArray()) { Add-Out "$c" $PerChar } }
function Add-Prompt { Add-Out "$($ansi.bold)PS $shownRoot>$($ansi.reset) " 0.6 }
function Add-Comment([string]$Text) { Add-Prompt; Add-Out "$($ansi.gray)# $Text$($ansi.reset)" 0.2; Add-Out "`r`n" 2.5 }
function Add-Line([string]$Line) {
    $color = if ($Line -match '^==>') { $ansi.cyan } elseif ($Line -match '^\s+OK\s') { $ansi.green } elseif ($Line -match '^\s+XX\s') { $ansi.red } elseif ($Line -match '^\s+!!\s|^\s+\.\.\s|^\s+\[!\]') { $ansi.yellow } elseif ($Line -match '^\s+\[\+\]') { $ansi.green } elseif ($Line -match 'PASSED|passed|written to|complete\.|are ready') { $ansi.green } else { '' }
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
        $shown = @($lines | Select-Object -First $MaxLines)
        foreach ($l in $shown) { Add-Line $l }
        # Reading pause: 1.5 s plus 0.25 s per printed line, capped at 6 s (before the speed factor).
        Add-Out '' ([math]::Min(6, 1.5 + 0.25 * $shown.Count))
    }
}

# ---- Deployment segment (shared by the three demos) -----------------------------------------------------------------
# Replays the real output of the deployment and smoke tests run on 2026-11-29 (hub placement, dev and prod), with every
# ID, user and path replaced by the fictitious values above and the waiting shortened. A real run takes about an hour.
function Add-Replay([string]$Command, [string]$Text, [double]$LineDelay = 0.06) {
    Add-Prompt; Add-Typed $Command; Add-Out "`r`n" 0.4
    $lines = @($Text -split "`r?`n")
    foreach ($l in $lines) { Add-Line $l; if ($LineDelay -gt 0.06) { Add-Out '' ($LineDelay - 0.06) } }
    Add-Out '' ([math]::Min(6, 1.5 + 0.15 * $lines.Count))
}

function Add-DeploySegment {
    Add-Comment 'Next: deploy. Prerequisites first (tools, sign-in, resource providers in every subscription)'
    Add-Replay './scripts/Initialize-Prerequisites.ps1 -Config config/landing-zone.yaml' @"

==> Tools
    OK  PowerShell 7.6.10
    OK  Azure CLI 2.93.0
    OK  Bicep CLI version 0.48.1
    OK  Azure CLI extension aigateway
    OK  PowerShell module powershell-yaml
    OK  PowerShell module Pester

==> Configuration config/landing-zone.yaml
    OK  Signed in as $($fake.UPN) to tenant $($fake.TENANT)

==> Resource providers
    OK  17 providers registered in $($fake.HUB)
    OK  17 providers registered in $($fake.CORP)

Prerequisites are ready. Next: ./scripts/Test-LandingZoneConfig.ps1 -Config <file>
"@
    Add-Comment 'Run the pre-check without -SkipAzureChecks too: it adds roles, quota, regions and VM capacity'
    Add-Comment 'Deploy everything: about 60 minutes (shortened here). Add -WhatIf first to preview the changes'
    Add-Replay './scripts/Deploy-LandingZone.ps1 -Config config/landing-zone.yaml' @"

==> Configuration config/landing-zone.yaml
    OK  Hub: new | AI Gateway: hub | Environments: dev, prod
    OK  Deploying as User $($fake.UPN)

==> Deploying layer: monitoring (ailz-monitoring in $($fake.HUB))
    OK  Layer monitoring deployed

==> Deploying layer: connectivity (ailz-connectivity in $($fake.HUB))
    OK  Layer connectivity deployed

==> Deploying layer: platform (ailz-platform in $($fake.HUB))
    OK  Layer platform deployed

==> Deploying layer: env-dev (ailz-env-dev in $($fake.CORP))
    OK  Layer env-dev deployed

==> Deploying layer: env-prod (ailz-env-prod in $($fake.CORP))
    OK  Layer env-prod deployed

==> Deploying layer: insights (ailz-insights in $($fake.HUB))
    OK  Layer insights deployed

==> Gateway baseline on aigw-ailz-eus2
    OK  Gateway scope policies: tokenLimit, requestRateLimit, costLimit, contentSafety

==> OpenTelemetry export to appi-ailz-aigw-eus2
    OK  Monitoring Metrics Publisher for aigw-ailz-eus2 on managed-appi-ailz-aigw-eus2-dcr
    OK  aigw-ailz-eus2 sends metrics, logs and traces to Application Insights

Deployment complete. Next: ./scripts/Invoke-SmokeTest.ps1 -Config <file> -Environment <env>
"@ 0.5
    Add-Comment 'Test dev end to end and produce the evidence report (Markdown, HTML, PDF)'
    Add-Replay './scripts/Invoke-SmokeTest.ps1 -Config config/landing-zone.yaml -Environment dev' @"
Pester v6.2.0

Running tests from 1 files.

Describing Landing zone resources
  [+] has a provisioned AI Gateway 3.4s
  [+] keeps the Foundry models account private and keyless 2.5s
  [+] has approved private endpoints only 3s
  [+] applies the gateway baseline policies 2.2s
  [+] exports telemetry to Application Insights 2.3s
  [+] connects the Foundry agents project to the gateway 4.9s

Describing Model access through the gateway
  [+] rejects calls without a token 10.1s
  [+] answers on the chat alias with an Entra token 10.5s
  [!] returns vectors on the embeddings alias is skipped
  [+] blocks a jailbreak attempt with the content filter 4s

Describing Environment isolation on the shared gateway
  [+] grants this environment's identities roles on its own aliases only 7.7s
  [!] refuses a caller of this environment on another environment's chat alias is skipped

Describing Governance enforcement (test aliases)
  [+] returns 429 when the token limit is exceeded 21.9s
  [+] returns 403 when the cost budget is used up 2.5s
  [+] keeps answering when the primary model throttles (failover) 31.7s

Describing MCP tools through the gateway
  [+] initializes an MCP session 30ms
  [+] publishes the Microsoft Learn tools with the learn namespace 52ms
  [+] refuses to run a blocked tool 807ms
  [+] runs an allowed tool 1.36s
Tests completed in 115.76s
Tests Passed: 17, Failed: 0, Skipped: 2, Inconclusive: 0, NotRun: 0

==> Test report
    OK  Text (Markdown): $shownRoot\test-results\smoke-report-20261129-161822.md
    OK  HTML:            $shownRoot\test-results\smoke-report-20261129-161822.html
    OK  PDF:             $shownRoot\test-results\smoke-report-20261129-161822.pdf
"@ 0.35
    Add-Comment 'Done. Open the PDF report; then see docs/06-monitor.md for the workbooks and alerts'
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
Add-Comment 'Option A: the wizard asks the questions and writes deployments/<name>/landing-zone.yaml'
$answers = [System.Collections.Generic.Queue[string]]::new()
@(
    '', 'ailz', '', '', '',                       # tenant (default), workload, deployment name (default), tags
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
    try { & ./scripts/New-LandingZoneConfig.ps1 } finally { Remove-Item function:global:Read-Host -ErrorAction SilentlyContinue }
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
    if ($p[0] -eq 'ASK') { Add-Out "$($p[1]): " 0.4; Add-Out '' 0.5; if ($p[2]) { Add-Typed $p[2] 0.06 } else { Add-Out '' 0.4 }; Add-Out "`r`n" 0.4 }
    else { $o = ($p[1] | ConvertFrom-Json); $text = $o[2]; Add-Out $text ([double]$(if ($text -match '^\x1b\[36m==>') { 2.0 } else { 0.08 })) }
}
Add-Command './scripts/Test-LandingZoneConfig.ps1 -SkipAzureChecks' {
    Set-Content config/landing-zone.env $envContent
    & ./scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml -SkipAzureChecks
}
Add-DeploySegment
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
Add-DeploySegment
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
Add-DeploySegment
Add-Out '' 2
Save-Cast 'configure-example.cast' 'Configure from an example'

Remove-Item $sandbox -Recurse -Force
