<#
.SYNOPSIS
Builds the smoke test report from a Pester result and the evidence the tests recorded. Writes:
  smoke-report-<timestamp>.md    plain text (Markdown): summary table, then every test with its expected result,
                                 the exact commands and HTTP requests (tokens redacted), statuses and raw responses
  smoke-report-<timestamp>.html  the same report, styled for reading and printing
  smoke-report-<timestamp>.pdf   when Microsoft Edge or Google Chrome is installed (headless print)
Called by scripts/Invoke-SmokeTest.ps1; you don't need to run it yourself.
#>
param(
    [Parameter(Mandatory)][object]$PesterResult,
    [Parameter(Mandatory)][string]$EvidenceFile,
    [Parameter(Mandatory)][hashtable]$Outputs,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [string]$DeploymentName = 'ailz-dev',
    [object]$Plan
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/common.ps1"

$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss')
$base = Join-Path $OutputDirectory "smoke-report-$stamp"
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null

$evidence = @()
if (Test-Path $EvidenceFile) { $evidence = @(Get-Content $EvidenceFile -Encoding utf8 | Where-Object { $_ } | ForEach-Object { $_ | ConvertFrom-Json }) }
$account = & az account show -o json 2>$null | ConvertFrom-Json

$icons = @{ Passed = 'PASS'; Failed = 'FAIL'; Skipped = 'SKIP'; Inconclusive = 'INCONCLUSIVE'; NotRun = 'NOT RUN' }
$tests = @($PesterResult.Tests)
$fence = '```'

function Get-Expected([string]$path) {
    $e = $evidence | Where-Object { $_.test -eq $path -and $_.kind -eq 'expected' } | Select-Object -First 1
    if ($e) { $e.command } else { 'Not run (skipped by design).' }
}

$md = [System.Collections.Generic.List[string]]::new()
$md.Add('# AI Landing Zone smoke test report')
$md.Add('')
$md.Add('| | |')
$md.Add('|---|---|')
$md.Add("| Date (UTC) | $((Get-Date).ToUniversalTime().ToString('yyyy-MM-dd HH:mm:ss')) |")
$md.Add("| Deployment | ``$DeploymentName`` |")
$md.Add("| Environment | $($Outputs.ENVIRONMENT_NAME), $($Outputs.NETWORK_MODE), $($Outputs.AZURE_LOCATION) |")
$md.Add("| Subscription | $($account.name) |")
$md.Add("| Run by | $($account.user.name) ($($account.user.type)) |")
$md.Add("| AI Gateway | ``$($Outputs.AI_GATEWAY_NAME)``, $($Outputs.AI_GATEWAY_URL) |")
$md.Add("| Foundry models account | ``$($Outputs.FOUNDRY_MODELS_ACCOUNT)`` |")
$md.Add("| Foundry agents project | $($Outputs.FOUNDRY_PROJECT_ENDPOINT) |")
$md.Add("| Result | **$($PesterResult.PassedCount) passed, $($PesterResult.FailedCount) failed, $($PesterResult.SkippedCount) skipped, $($PesterResult.InconclusiveCount) inconclusive** in $([math]::Round($PesterResult.Duration.TotalSeconds)) s |")
$md.Add('')
if ($Plan) {
    $envPlan = $Plan.environments | Where-Object name -eq $Outputs.ENVIRONMENT_NAME
    $md.Add('')
    $md.Add('## Configuration under test')
    $md.Add('')
    $md.Add('| Setting | Value |')
    $md.Add('|---|---|')
    $md.Add("| Hub | $($Plan.hub.mode)$(if ($Plan.hub.vnetName) { ", ``$($Plan.hub.vnetName)`` $($Plan.hub.addressSpace)" }) |")
    $md.Add("| AI Gateway placement | $($Plan.gateway.placement)$(if ($Plan.gateway.shared) { ", shared by: $(($Plan.environments | ForEach-Object name) -join ', ')" }) |")
    $md.Add("| AI Gateway subnet | $($Plan.gateway.subnetPrefix) |")
    if ($envPlan) {
        $md.Add("| Spoke | $($envPlan.spokeMode), ``$($envPlan.vnetName)`` $($envPlan.addressSpace) |")
        $md.Add("| Foundry (models) | ``$($envPlan.modelsAccount)`` (this environment only) |")
        $md.Add("| Foundry (agents) | ``$($envPlan.agentsAccount)``, project ``$($envPlan.projectName)`` |")
        $md.Add("| Chat alias | ``$($Outputs.AI_GATEWAY_CHAT_ALIAS)`` |")
    }
    $md.Add('')
}
$md.Add('Access tokens are never written to this report: every Authorization header is shown as redacted. Long responses are truncated at 4,000 characters.')
$md.Add('')
$md.Add('## Summary')
$md.Add('')
$md.Add('| # | Area | Test | Expected | Result |')
$md.Add('|---|---|---|---|---|')
$i = 0
foreach ($t in $tests) {
    $i++
    $area = ($t.ExpandedPath -split '\.')[0]
    $expected = (Get-Expected $t.ExpandedPath) -replace '\|', '/'
    $md.Add("| $i | $area | $($t.ExpandedName) | $expected | **$($icons["$($t.Result)"])** |")
}
$md.Add('')
$md.Add('## Test details')

$i = 0
$groups = $tests | ForEach-Object { ($_.ExpandedPath -split '\.')[0] } | Select-Object -Unique
foreach ($group in $groups) {
    $md.Add('')
    $md.Add("### $group")
    $setup = @($evidence | Where-Object { $_.test -eq "$group (setup)" -and $_.kind -ne 'expected' })
    if ($setup.Count) {
        $md.Add('')
        $md.Add("#### Setup for this group")
        foreach ($e in $setup) {
            $md.Add('')
            $md.Add("Step at $($e.time) UTC, $($e.kind), status **$($e.status)**")
            $md.Add(''); $md.Add("$fence text"); $md.Add($e.command); $md.Add($fence)
            $md.Add('Response:'); $md.Add(''); $md.Add("$fence text"); $md.Add($(if ($e.response) { $e.response } else { '(empty)' })); $md.Add($fence)
        }
    }
    foreach ($t in ($tests | Where-Object { ($_.ExpandedPath -split '\.')[0] -eq $group })) {
        $i = [array]::IndexOf($tests, $t) + 1
        $md.Add('')
        $md.Add("#### $i. $($t.ExpandedName): $($icons["$($t.Result)"])")
        $md.Add('')
        $md.Add("- **Expected:** $(Get-Expected $t.ExpandedPath)")
        $md.Add("- **Result:** $($t.Result) in $([math]::Round($t.Duration.TotalSeconds, 1)) s")
        if ($t.ErrorRecord -and @($t.ErrorRecord).Count) {
            $md.Add("- **Failure:** $((@($t.ErrorRecord)[0].Exception.Message -replace "`r?`n", ' '))")
        }
        $steps = @($evidence | Where-Object { $_.test -eq $t.ExpandedPath -and $_.kind -ne 'expected' })
        if (-not $steps.Count) {
            $md.Add(''); $md.Add('_No commands for this test (it was skipped, or it checks values captured in the group setup above)._')
            continue
        }
        $n = 0
        foreach ($e in $steps) {
            $n++
            $md.Add('')
            $label = switch ($e.kind) { 'az' { 'Azure CLI' } 'http' { 'HTTP request to the AI Gateway' } 'mcp' { 'MCP request through the AI Gateway' } default { 'Note' } }
            $md.Add("**Step $n** ($label, $($e.time) UTC)$(if ($e.status) { ", status **$($e.status)**" })")
            $md.Add(''); $md.Add("$fence text"); $md.Add($e.command); $md.Add($fence)
            $md.Add('Response:'); $md.Add(''); $md.Add("$fence text"); $md.Add($(if ($e.response) { $e.response } else { '(empty)' })); $md.Add($fence)
        }
    }
}

$mdText = $md -join "`n"
Set-Content -Path "$base.md" -Value $mdText -Encoding utf8

# HTML copy, styled for reading and printing.
$htmlBody = (ConvertFrom-Markdown -InputObject $mdText).Html
$css = @'
body { font-family: "Segoe UI", system-ui, sans-serif; font-size: 13px; color: #1b2430; max-width: 1100px; margin: 24px auto; padding: 0 24px; }
h1 { font-size: 24px; border-bottom: 2px solid #0a5c8a; padding-bottom: 6px; }
h2 { font-size: 19px; margin-top: 32px; color: #0a5c8a; }
h3 { font-size: 16px; margin-top: 28px; border-bottom: 1px solid #d9e0e8; padding-bottom: 4px; }
h4 { font-size: 14px; margin-top: 22px; }
table { border-collapse: collapse; width: 100%; margin: 8px 0; }
th, td { border: 1px solid #d9e0e8; padding: 5px 8px; text-align: left; vertical-align: top; }
th { background: #eef2f6; }
pre { background: #f4f6f9; border: 1px solid #d9e0e8; border-radius: 4px; padding: 8px; white-space: pre-wrap; word-break: break-all; font-size: 11.5px; }
code { font-family: Consolas, "Cascadia Mono", monospace; }
@media print { pre { page-break-inside: auto; } h4 { page-break-after: avoid; } }
'@
$html = "<!doctype html><html><head><meta charset=""utf-8""><title>AI Landing Zone smoke test report</title><style>$css</style></head><body>$htmlBody</body></html>"
$html = $html -replace '<strong>PASS</strong>', '<strong style="color:#1f7a4d">PASS</strong>' `
              -replace '<strong>FAIL</strong>', '<strong style="color:#b42318">FAIL</strong>' `
              -replace '<strong>SKIP</strong>', '<strong style="color:#6b7785">SKIP</strong>'
Set-Content -Path "$base.html" -Value $html -Encoding utf8

# PDF through a headless browser, when one is installed. Each browser is tried in turn.
$browsers = @(@(
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
        '/usr/bin/google-chrome', '/usr/bin/microsoft-edge', '/usr/bin/chromium'
    ) | Where-Object { $_ -and (Test-Path $_) })
$attempts = @($browsers | ForEach-Object { @{ Browser = $_; Arguments = @() } })
# Azure Pipelines' Linux agents can have a browser whose sandbox isn't set up, and it then refuses to start. Only there
# (the machine is thrown away after the job) and only as a last resort, print our own report without the sandbox.
if ($env:TF_BUILD -and -not $IsWindows) {
    $attempts += @($browsers | ForEach-Object { @{ Browser = $_; Arguments = @('--no-sandbox') } })
}
$pdf = $null
# The PDF is a convenience: without it the Markdown and HTML reports are complete, so never fail the tests for it.
try {
    # With file:// in front: on Linux, [uri] doesn't read a plain /path as a file address.
    $fileUri = [uri]::new('file:///' + (Resolve-Path "$base.html").Path.Replace('\', '/').TrimStart('/')).AbsoluteUri
    foreach ($a in $attempts) {
        if (Invoke-HeadlessPrint -Browser $a.Browser -Url $fileUri -Pdf "$base.pdf" -ExtraArguments $a.Arguments) { $pdf = "$base.pdf"; break }
    }
}
catch { Write-Warn "No PDF: $($_.Exception.Message)" }

[pscustomobject]@{
    Markdown = "$base.md"
    Html     = "$base.html"
    Pdf      = $pdf
}
