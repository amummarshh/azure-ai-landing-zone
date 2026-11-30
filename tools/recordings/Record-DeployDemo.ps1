<#
.SYNOPSIS
Records the "Deploy" terminal demo as docs/media/deploy.cast and renders docs/media/deploy.svg.

Both runs replay real output from this landing zone, with IDs and the user replaced by fictitious values:
  data/deploy-whatif.txt  the -WhatIf preview (2026-11-30): an excerpt of each layer's resource list and its summary
  data/deploy-run.txt     the deployment (2026-11-29); the hour of waiting is shortened

.EXAMPLE
./tools/recordings/Record-DeployDemo.ps1
./tools/recordings/Record-DeployDemo.ps1 -Speed 0.5
#>
param([double]$Speed = 0.6, [switch]$NoRender)
$ErrorActionPreference = 'Stop'
$media = (Resolve-Path "$PSScriptRoot/../../docs/media").Path
$cast = Join-Path $media 'deploy.cast'
$whatif = Get-Content "$PSScriptRoot/data/deploy-whatif.txt" -Raw
$deploy = Get-Content "$PSScriptRoot/data/deploy-run.txt" -Raw

$prompt = 'PS C:\azure-ai-landing-zone> '
$e = [char]27; $c = @{ cyan = "$e[36m"; green = "$e[32m"; yellow = "$e[33m"; gray = "$e[90m"; bold = "$e[1m"; reset = "$e[0m" }
$events = [System.Collections.Generic.List[string]]::new(); $script:clock = 0.3
function Out([string]$Text, [double]$Delay = 0.05) { $script:clock += $Delay / $Speed; $events.Add((ConvertTo-Json -Compress @([math]::Round($script:clock, 3), 'o', $Text))) }
function Prompt { Out "$($c.bold)$prompt$($c.reset)" 0.6 }
function Typed([string]$Text) { foreach ($ch in $Text.ToCharArray()) { Out "$ch" 0.035 } }
function Comment([string]$Text) { Prompt; Out "$($c.gray)# $Text$($c.reset)" 0.2; Out "`r`n" 2.5 }
function Replay([string]$Command, [string]$Output, [double]$LayerPause) {
    Prompt; Typed $Command; Out "`r`n" 0.5
    foreach ($l in ($Output -split "`r?`n")) {
        $color = if ($l -match '^==>') { $c.cyan } elseif ($l -match '^\s+(OK|\+)\s') { $c.green } elseif ($l -match '^\s+!\s') { $c.yellow } elseif ($l -match '^Resource changes') { $c.bold } elseif ($l -match 'complete') { $c.green } elseif ($l -match '^\s+\.\.\.') { $c.gray } else { '' }
        $delay = if ($l -match '^==> (What-if|Deploying layer)') { $LayerPause } elseif ($l -match '^Resource changes') { 1.2 } else { 0.25 }
        Out ($(if ($color) { "$color$l$($c.reset)" } else { $l }) + "`r`n") $delay
    }
    Out '' 5
}

Comment 'Step 4: deploy. Preview first: -WhatIf shows what would change and changes nothing'
Replay './scripts/Deploy-LandingZone.ps1 -Config config/landing-zone.yaml -WhatIf' $whatif 2.0
Comment 'Legend: ! deploy (create or update), + create (new), * ignore (not in the templates)'
Comment 'Here a re-run adds one budget per environment, because an alert email is now set'
Comment 'Deploy for real: about an hour for everything (shortened here)'
Replay './scripts/Deploy-LandingZone.ps1 -Config config/landing-zone.yaml' $deploy 4.0
Comment 'Re-run one part: -Layer monitoring|connectivity|platform|environments|insights|postdeploy'
Comment 'Next: smoke tests and the report (guide 05)'
Out '' 3

$header = @{ version = 2; width = 132; height = 34; timestamp = 1764460800; title = 'Deploy the landing zone'; env = @{ SHELL = 'pwsh'; TERM = 'xterm-256color' } } | ConvertTo-Json -Compress
Set-Content -Path $cast -Value (@($header) + $events) -Encoding utf8
Write-Host "Recorded $cast ($([math]::Round($script:clock)) s)"
if (-not $NoRender) {
    $svg = Join-Path $media 'deploy.svg'
    $work = Join-Path ([IO.Path]::GetTempPath()) 'ailz-svgterm'; New-Item -ItemType Directory -Force $work | Out-Null
    Push-Location $work
    try { & npx -y svg-term-cli@2.1.1 --in $cast --out $svg --window --width 132 --height 34 } finally { Pop-Location }
    Write-Host "Rendered $svg ($([math]::Round((Get-Item $svg).Length / 1KB)) KB)"
}
