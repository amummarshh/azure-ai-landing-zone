<#
.SYNOPSIS
Records the "Step 3: run the prerequisites script" terminal demo as docs/media/prerequisites.cast and renders it to
docs/media/prerequisites.svg. The output is the real output of Initialize-Prerequisites.ps1 from this landing zone's
deployment, with every ID and the user replaced by fictitious values.

.EXAMPLE
./tools/recordings/Record-PrerequisitesDemo.ps1             # normal pace
./tools/recordings/Record-PrerequisitesDemo.ps1 -Speed 0.5  # slower
#>
param(
    [double]$Speed = 0.6,
    [switch]$NoRender
)
$ErrorActionPreference = 'Stop'
$media = (Resolve-Path "$PSScriptRoot/../../docs/media").Path
$cast = Join-Path $media 'prerequisites.cast'

$fake = @{ TENANT = '5e8a1c2d-3b4f-4a6e-9c0d-1f2e3a4b5c6d'; HUB = '7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b'; CORP = '4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e'; UPN = 'engineer@contoso.com' }
$prompt = 'PS C:\azure-ai-landing-zone> '
$e = [char]27; $c = @{ cyan = "$e[36m"; green = "$e[32m"; yellow = "$e[33m"; gray = "$e[90m"; bold = "$e[1m"; reset = "$e[0m" }

$events = [System.Collections.Generic.List[string]]::new(); $script:clock = 0.3
function Out([string]$Text, [double]$Delay = 0.05) { $script:clock += $Delay / $Speed; $events.Add((ConvertTo-Json -Compress @([math]::Round($script:clock, 3), 'o', $Text))) }
function Prompt { Out "$($c.bold)$prompt$($c.reset)" 0.6 }
function Typed([string]$Text) { foreach ($ch in $Text.ToCharArray()) { Out "$ch" 0.035 } }
function Comment([string]$Text) { Prompt; Out "$($c.gray)# $Text$($c.reset)" 0.2; Out "`r`n" 2.5 }
function Line([string]$Text, [double]$Delay = 0.3) {
    $color = if ($Text -match '^==>') { $c.cyan } elseif ($Text -match '^\s+OK\s') { $c.green } elseif ($Text -match '^\s+\.\.\s') { $c.yellow } elseif ($Text -match 'are ready') { $c.green } else { '' }
    Out ($(if ($color) { "$color$Text$($c.reset)" } else { $Text }) + "`r`n") $Delay
}
function Command([string]$Text) { Prompt; Typed $Text; Out "`r`n" 0.5 }

function Run-Prerequisites([switch]$FirstRun) {
    Command './scripts/Initialize-Prerequisites.ps1 -Config config/landing-zone.yaml'
    Line ''
    Line '==> Tools' 0.6
    Line '    OK  PowerShell 7.6.10'
    Line '    OK  Azure CLI 2.93.0'
    Line '    OK  Bicep CLI version 0.48.1'
    Line '    OK  Azure CLI extension aigateway'
    Line '    OK  PowerShell module powershell-yaml'
    Line '    OK  PowerShell module Pester'
    Line ''
    Line '==> Configuration config/landing-zone.yaml' 0.8
    Line "    OK  Signed in as $($fake.UPN) to tenant $($fake.TENANT)" 1.2
    Line ''
    Line '==> Resource providers' 0.8
    if ($FirstRun) {
        Line "    ..  registering Microsoft.DevTestLab in $($fake.HUB)" 1.5
        Out '' 3.5   # registration takes a minute or two in reality
    }
    Line "    OK  17 providers registered in $($fake.HUB)" 1.2
    Line "    OK  17 providers registered in $($fake.CORP)" 1.2
    Line ''
    Line 'Prerequisites are ready. Next: ./scripts/Test-LandingZoneConfig.ps1 -Config <file>' 0.8
    Out '' 4
}

Comment 'Step 3: run the prerequisites script (after az login)'
Comment 'Checks tools and sign-in, registers resource providers'
Run-Prerequisites -FirstRun
Comment 'Missing providers are registered once (can take minutes)'
Comment 'Safe to run again: nothing left to register'
Run-Prerequisites
Comment 'Next: the pre-check (guide 03)'
Out '' 3

$header = @{ version = 2; width = 110; height = 30; timestamp = 1764460800; title = 'Run the prerequisites script'; env = @{ SHELL = 'pwsh'; TERM = 'xterm-256color' } } | ConvertTo-Json -Compress
Set-Content -Path $cast -Value (@($header) + $events) -Encoding utf8
Write-Host "Recorded $cast ($([math]::Round($script:clock)) s)"

if (-not $NoRender) {
    $svg = Join-Path $media 'prerequisites.svg'
    $work = Join-Path ([IO.Path]::GetTempPath()) 'ailz-svgterm'; New-Item -ItemType Directory -Force $work | Out-Null
    Push-Location $work
    try { & npx -y svg-term-cli@2.1.1 --in $cast --out $svg --window --width 110 --height 30 } finally { Pop-Location }
    Write-Host "Rendered $svg ($([math]::Round((Get-Item $svg).Length / 1KB)) KB)"
}
