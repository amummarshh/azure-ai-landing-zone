<#
.SYNOPSIS
Records the "Step 3: run the prerequisites script" terminal demo as docs/media/prerequisites.cast and renders it to
docs/media/prerequisites.svg. The output is the real output of Initialize-Prerequisites.ps1 (a new machine where Bicep and
the aigateway extension were missing, then a second run), with every ID and the user replaced by fictitious values.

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
$e = [char]27; $c = @{ cyan = "$e[36m"; green = "$e[32m"; yellow = "$e[33m"; red = "$e[31m"; gray = "$e[90m"; bold = "$e[1m"; reset = "$e[0m" }

$events = [System.Collections.Generic.List[string]]::new(); $script:clock = 0.3
function Out([string]$Text, [double]$Delay = 0.05) { $script:clock += $Delay / $Speed; $events.Add((ConvertTo-Json -Compress @([math]::Round($script:clock, 3), 'o', $Text))) }
function Prompt { Out "$($c.bold)$prompt$($c.reset)" 0.6 }
function Typed([string]$Text) { foreach ($ch in $Text.ToCharArray()) { Out "$ch" 0.035 } }
function Comment([string]$Text) { Prompt; Out "$($c.gray)# $Text$($c.reset)" 0.2; Out "`r`n" 2.5 }
function Line([string]$Text, [double]$Delay = 0.3) {
    $color = if ($Text -match '^==>') { $c.cyan } elseif ($Text -match '^\s+OK\s') { $c.green } elseif ($Text -match '^\s+\.\.\s') { $c.yellow } elseif ($Text -match 'are met') { $c.green } elseif ($Text -match '^\s+XX\s') { $c.red } else { '' }
    Out ($(if ($color) { "$color$Text$($c.reset)" } else { $Text }) + "`r`n") $Delay
}
function Command([string]$Text) { Prompt; Typed $Text; Out "`r`n" 0.5 }
function Answer([string]$Question, [string]$Reply) { Out "        $Question [y] yes / [n] no: " 0.4; Out '' 1.6; Typed $Reply; Out "`r`n" 0.4 }

# Real output of Initialize-Prerequisites.ps1 (2026-12-05): a new machine where Bicep and the aigateway extension are
# missing, then a second run. IDs and the user are fictitious.
function Run-FirstTime {
    Command './scripts/Initialize-Prerequisites.ps1 -Config config/landing-zone.yaml'
    Line ''
    Line '==> Tools' 0.6
    Line '    OK  PowerShell 7: PowerShell 7.6.10'
    Line '    OK  Azure CLI: Azure CLI 2.94.0'
    Line '    ..  Bicep: not installed' 0.6
    Answer 'Install Bicep for you?' 'y'
    Line 'Installing Bicep CLI v0.49.2...' 2.0
    Line '    OK  Bicep: Bicep CLI version 0.49.2 (b34271ac51)' 1.0
    Line "    ..  Azure CLI extension: aigateway is not installed (the scripts use it for the AI Gateway; it's a preview extension, installed with Microsoft's installer https://aka.ms/aigateway-cli-install-ps)" 0.6
    Answer 'Download and run the installer for you?' 'y'
    Line "Installed 'aigateway' 1.0.0b34 successfully." 3.0
    Line '    OK  Azure CLI extension: aigateway 1.0.0b34' 1.0
    Line '    OK  On-demand CLI extensions: installed when a command needs them'
    Line '    OK  PowerShell module: powershell-yaml 0.4.11'
    Line '    OK  PowerShell module: Pester 6.2.0'
    Line ''
    Line '==> Configuration config/landing-zone.yaml' 0.8
    Line '    OK  Configuration: loaded; 1 environment(s): prod'
    Line ''
    Line '==> Sign-in' 0.8
    Line "    OK  Azure sign-in: signed in as $($fake.UPN) to tenant $($fake.TENANT)" 1.2
    Line ''
    Line '==> Resource providers' 0.8
    Line '    OK  Providers in Contoso-Connectivity: all 18 registered' 1.2
    Line '    OK  Providers in Contoso-Corp: all 18 registered' 1.2
    Report @('Bicep                    Fixed  Bicep CLI version 0.49.2 (b34271ac51)', 'Azure CLI extension      Fixed  aigateway 1.0.0b34') '(2 fixed now)'
}
function Run-Again {
    Command './scripts/Initialize-Prerequisites.ps1 -Config config/landing-zone.yaml'
    Line ''
    Line '==> Tools' 0.6
    Line '    OK  PowerShell 7: PowerShell 7.6.10'
    Line '    OK  Azure CLI: Azure CLI 2.94.0'
    Line '    OK  Bicep: Bicep CLI version 0.49.2 (b34271ac51)'
    Line '    OK  Azure CLI extension: aigateway 1.0.0b34'
    Line '    OK  On-demand CLI extensions: installed when a command needs them'
    Line '    OK  PowerShell module: powershell-yaml 0.4.11'
    Line '    OK  PowerShell module: Pester 6.2.0'
    Line ''
    Line '==> Configuration config/landing-zone.yaml' 0.8
    Line '    OK  Configuration: loaded; 1 environment(s): prod'
    Line ''
    Line '==> Sign-in' 0.8
    Line "    OK  Azure sign-in: signed in as $($fake.UPN) to tenant $($fake.TENANT)" 1.2
    Line ''
    Line '==> Resource providers' 0.8
    Line '    OK  Providers in Contoso-Connectivity: all 18 registered' 1.2
    Line '    OK  Providers in Contoso-Corp: all 18 registered' 1.2
    Report @('Bicep                    Ready  Bicep CLI version 0.49.2 (b34271ac51)', 'Azure CLI extension      Ready  aigateway 1.0.0b34') ''
}
function Report([string[]]$Changed, [string]$Note) {
    Line ''
    Line '==> Report' 0.8
    Line ''
    Line 'Item                     Status Detail' 0.2
    Line '----                     ------ ------' 0.1
    Line 'PowerShell 7             Ready  PowerShell 7.6.10' 0.15
    Line 'Azure CLI                Ready  Azure CLI 2.94.0' 0.15
    foreach ($l in $Changed) { Line $l 0.15 }
    Line 'On-demand CLI extensions Ready  installed when a command needs them' 0.15
    Line 'PowerShell module        Ready  powershell-yaml 0.4.11' 0.15
    Line 'PowerShell module        Ready  Pester 6.2.0' 0.15
    Line 'Configuration            Ready  loaded; 1 environment(s): prod' 0.15
    Line "Azure sign-in            Ready  signed in as $($fake.UPN)" 0.15
    Line 'Providers in Contoso-... Ready  all 18 registered' 0.15
    Line 'Providers in Contoso-... Ready  all 18 registered' 0.15
    Line ''
    $n = if ($Note) { " $Note" } else { '' }
    Line "All 11 prerequisites are met$n. Next: ./scripts/Test-LandingZoneConfig.ps1 -Config <file>" 0.8
    Out '' 4
}

Comment 'Step 3: the prerequisites script (after az login)'
Comment 'Checks every item; asks before fixing anything that is missing'
Run-FirstTime
Comment 'Safe to run again: everything is ready now'
Run-Again
Comment 'Next: the pre-check (guide 03)'
Out '' 3

$header = @{ version = 2; width = 132; height = 34; timestamp = 1764460800; title = 'Run the prerequisites script'; env = @{ SHELL = 'pwsh'; TERM = 'xterm-256color' } } | ConvertTo-Json -Compress
Set-Content -Path $cast -Value (@($header) + $events) -Encoding utf8
Write-Host "Recorded $cast ($([math]::Round($script:clock)) s)"

if (-not $NoRender) {
    $svg = Join-Path $media 'prerequisites.svg'
    $work = Join-Path ([IO.Path]::GetTempPath()) 'ailz-svgterm'; New-Item -ItemType Directory -Force $work | Out-Null
    Push-Location $work
    try { & npx -y svg-term-cli@2.1.1 --in $cast --out $svg --window --width 132 --height 34 } finally { Pop-Location }
    Write-Host "Rendered $svg ($([math]::Round((Get-Item $svg).Length / 1KB)) KB)"
}
