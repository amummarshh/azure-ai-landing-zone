<#
.SYNOPSIS
Records the "Test and report" terminal demo as docs/media/test-and-report.cast and renders
docs/media/test-and-report.svg.

Replays real output from this landing zone (2026-11-30), with IDs, names and the user replaced by fictitious values:
  data/test-run.txt              the dev smoke tests (each test is paced by its real duration, shortened)
  data/test-report-header.txt    the first lines of the report that run wrote
  data/test-report-evidence.txt  the report's evidence for test 13 (token limit: 200, 200, 200, 200, then 429)

.EXAMPLE
./tools/recordings/Record-TestDemo.ps1
./tools/recordings/Record-TestDemo.ps1 -Speed 0.5
#>
param([double]$Speed = 0.6, [switch]$NoRender)
$ErrorActionPreference = 'Stop'
$media = (Resolve-Path "$PSScriptRoot/../../docs/media").Path
$cast = Join-Path $media 'test-and-report.cast'
$run = Get-Content "$PSScriptRoot/data/test-run.txt" -Raw
$header = Get-Content "$PSScriptRoot/data/test-report-header.txt" -Raw
$evidence = Get-Content "$PSScriptRoot/data/test-report-evidence.txt" -Raw
$report = 'test-results/smoke-report-20261130-112535.md'

$prompt = 'PS C:\azure-ai-landing-zone> '
$e = [char]27; $c = @{ cyan = "$e[36m"; green = "$e[32m"; yellow = "$e[33m"; red = "$e[31m"; gray = "$e[90m"; bold = "$e[1m"; reset = "$e[0m" }
$events = [System.Collections.Generic.List[string]]::new(); $script:clock = 0.3
function Out([string]$Text, [double]$Delay = 0.05) { $script:clock += $Delay / $Speed; $events.Add((ConvertTo-Json -Compress @([math]::Round($script:clock, 3), 'o', $Text))) }
function Prompt { Out "$($c.bold)$prompt$($c.reset)" 0.6 }
function Typed([string]$Text) { foreach ($ch in $Text.ToCharArray()) { Out "$ch" 0.035 } }
function Comment([string]$Text) { Prompt; Out "$($c.gray)# $Text$($c.reset)" 0.2; Out "`r`n" 2.5 }
function Show([string]$Line, [double]$Delay = 0.25) {
    $color = if ($Line -match '^- \*\*Expected') { '' } elseif ($Line -match '^==>|^Describing') { $c.cyan } elseif ($Line -match '^\s+(OK\s|\[\+\])') { $c.green } elseif ($Line -match '^\s+\[!\]') { $c.yellow } elseif ($Line -match '^\s+\[-\]') { $c.red } elseif ($Line -match '^Tests Passed') { $c.bold } elseif ($Line -match '\*\*429\*\*|Retry-After|statusCode": 429') { $c.red } elseif ($Line -match '\*\*200\*\*|: PASS$') { $c.green } else { '' }
    Out ($(if ($color) { "$color$Line$($c.reset)" } else { $Line }) + "`r`n") $Delay
}
function Command([string]$Text) { Prompt; Typed $Text; Out "`r`n" 0.5 }

Comment 'Step 5: test the environment end to end and write the evidence report'
Command './scripts/Invoke-SmokeTest.ps1 -Config config/landing-zone.yaml -Environment dev'
foreach ($l in ($run -split "`r?`n")) {
    # Pace each test by its real duration (compressed): a 30-second test takes about 5 seconds here.
    $delay = 0.3
    if ($l -match '^\s+\[[+!-]\] .* ([\d.]+)(ms|s)$') { $sec = if ($Matches[2] -eq 'ms') { [double]$Matches[1] / 1000 } else { [double]$Matches[1] }; $delay = 0.5 + [math]::Min(35, $sec) * 0.15 }
    elseif ($l -match '^Describing') { $delay = 1.2 }
    elseif ($l -match '^Tests Passed') { $delay = 1.0 }
    elseif ($l -match '^==> Test report') { $delay = 2.0 }
    Show $l $delay
}
Out '' 5
Comment '17 passed. 2 skipped by design: embeddings off; this user is allowed in dev and prod'
Comment 'The report: what was tested, where, by whom, and the result'
Command "Get-Content $report -TotalCount 13"
foreach ($l in ($header -split "`r?`n")) { Show $l 0.3 }
Out '' 6
Comment 'Every test keeps its evidence: each request and response (tokens redacted)'
Comment 'Test 13, token limit: 4 calls answered, the 5th refused with 429'
Command "(Get-Content $report) -match '^#### 13|^\*\*Step|Retry-After|statusCode`": 429' | Select-Object -Skip 12 -First 9"
foreach ($l in ($evidence -split "`r?`n")) { Show $l 0.6 }
Out '' 7
Comment 'Open the HTML or PDF version to share it. Prod: -Environment prod'
Comment 'Next: monitor the landing zone (guide 06)'
Out '' 3

$h = @{ version = 2; width = 132; height = 34; timestamp = 1764460800; title = 'Test and report'; env = @{ SHELL = 'pwsh'; TERM = 'xterm-256color' } } | ConvertTo-Json -Compress
Set-Content -Path $cast -Value (@($h) + $events) -Encoding utf8
Write-Host "Recorded $cast ($([math]::Round($script:clock)) s)"
if (-not $NoRender) {
    $svg = Join-Path $media 'test-and-report.svg'
    $work = Join-Path ([IO.Path]::GetTempPath()) 'ailz-svgterm'; New-Item -ItemType Directory -Force $work | Out-Null
    Push-Location $work
    try { & npx -y svg-term-cli@2.1.1 --in $cast --out $svg --window --width 132 --height 34 } finally { Pop-Location }
    Write-Host "Rendered $svg ($([math]::Round((Get-Item $svg).Length / 1KB)) KB)"
}
