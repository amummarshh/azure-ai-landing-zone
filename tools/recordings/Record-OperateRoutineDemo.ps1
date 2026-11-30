<#
.SYNOPSIS
Records the "Routine checks" terminal demo as docs/media/operate-routine-checks.cast and renders
docs/media/operate-routine-checks.svg.

Replays real checks against this landing zone (2026-11-30): the smoke-test summary, the weekly AI Gateway queries
(top consumers, 429/403 per day, failovers) and the monthly checks (model quota headroom, the landing zone's budgets).
Caller IDs are replaced. Data: data/operate-routine.json.

.EXAMPLE
./tools/recordings/Record-OperateRoutineDemo.ps1
./tools/recordings/Record-OperateRoutineDemo.ps1 -Speed 0.5
#>
param([double]$Speed = 0.6, [switch]$NoRender)
$ErrorActionPreference = 'Stop'
$media = (Resolve-Path "$PSScriptRoot/../../docs/media").Path
$cast = Join-Path $media 'operate-routine-checks.cast'
$steps = Get-Content "$PSScriptRoot/data/operate-routine.json" -Raw | ConvertFrom-Json

$prompt = 'PS C:\azure-ai-landing-zone> '
$e = [char]27; $c = @{ cyan = "$e[36m"; green = "$e[32m"; yellow = "$e[33m"; red = "$e[31m"; gray = "$e[90m"; bold = "$e[1m"; reset = "$e[0m" }
$events = [System.Collections.Generic.List[string]]::new(); $script:clock = 0.3
function Out([string]$Text, [double]$Delay = 0.05) { $script:clock += $Delay / $Speed; $events.Add((ConvertTo-Json -Compress @([math]::Round($script:clock, 3), 'o', $Text))) }
function Prompt { Out "$($c.bold)$prompt$($c.reset)" 0.6 }
function Typed([string]$Text) { for ($i = 0; $i -lt $Text.Length; $i += 3) { Out $Text.Substring($i, [math]::Min(3, $Text.Length - $i)) 0.06 } }
function Comment([string]$Text) { Prompt; Out "$($c.gray)# $Text$($c.reset)" 0.2; Out "`r`n" 2.5 }

Comment 'Routine checks: after every change, weekly and monthly'
foreach ($s in $steps) {
    if ($s.comment) { Comment $s.comment }
    Prompt; Typed $s.command; Out "`r`n" 0.6
    if ($s.output) {
        foreach ($l in ($s.output -split "`r?`n")) {
            $color = if ($l -match '^-+(\s+-+)*$|TableName') { $c.gray } elseif ($l -match '^Tests Passed') { $c.green } elseif ($l -match '\[\+\]') { $c.green } elseif ($l -match '\[!\]') { $c.yellow } elseif ($l -match '\s(403|429)\s') { $c.yellow } else { '' }
            Out ($(if ($color) { "$color$l$($c.reset)" } else { $l }) + "`r`n") 0.35
        }
        Out '' 4
    }
    if ($s.command -like 'az consumption budget*') {
        Comment 'None yet: the environments were deployed before alertEmails was set.'
        Comment 'Redeploy them (-Layer environments): -WhatIf shows one budget to create per environment.'
    }
    if ($s.command -like '*routing.backend*') { $failoverNext = $true } elseif ($failoverNext) { Comment 'Read it: 30 calls retried on gpt-5-mini after the tiny test primary throttled. Failover works.'; $failoverNext = $false }
}
Comment 'When an alert fires: the alert table in the Monitor guide says what to do.'
Out '' 3

$h = @{ version = 2; width = 150; height = 34; timestamp = 1764460800; title = 'Routine checks'; env = @{ SHELL = 'pwsh'; TERM = 'xterm-256color' } } | ConvertTo-Json -Compress
Set-Content -Path $cast -Value (@($h) + $events) -Encoding utf8
Write-Host "Recorded $cast ($([math]::Round($script:clock)) s)"
if (-not $NoRender) {
    $svg = Join-Path $media 'operate-routine-checks.svg'
    $work = Join-Path ([IO.Path]::GetTempPath()) 'ailz-svgterm'; New-Item -ItemType Directory -Force $work | Out-Null
    Push-Location $work
    try { & npx -y svg-term-cli@2.1.1 --in $cast --out $svg --window --width 150 --height 34 } finally { Pop-Location }
    Write-Host "Rendered $svg ($([math]::Round((Get-Item $svg).Length / 1KB)) KB)"
}
