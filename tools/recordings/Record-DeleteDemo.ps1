<#
.SYNOPSIS
Records the "Delete: preview" terminal demo as docs/media/delete-preview.cast and renders docs/media/delete-preview.svg.

Replays the real -WhatIf output of Remove-LandingZone.ps1 against this landing zone (2026-11-30): one environment,
then everything. -WhatIf only reads; nothing was deleted. Subscription IDs and name suffixes are replaced.
Data: data/delete-whatif.json.

.EXAMPLE
./tools/recordings/Record-DeleteDemo.ps1
./tools/recordings/Record-DeleteDemo.ps1 -Speed 0.5
#>
param([double]$Speed = 0.6, [switch]$NoRender)
$ErrorActionPreference = 'Stop'
$media = (Resolve-Path "$PSScriptRoot/../../docs/media").Path
$cast = Join-Path $media 'delete-preview.cast'
$d = Get-Content "$PSScriptRoot/data/delete-whatif.json" -Raw | ConvertFrom-Json

$prompt = 'PS C:\azure-ai-landing-zone> '
$e = [char]27; $c = @{ cyan = "$e[36m"; green = "$e[32m"; yellow = "$e[33m"; red = "$e[31m"; gray = "$e[90m"; bold = "$e[1m"; reset = "$e[0m" }
$events = [System.Collections.Generic.List[string]]::new(); $script:clock = 0.3
function Out([string]$Text, [double]$Delay = 0.05) { $script:clock += $Delay / $Speed; $events.Add((ConvertTo-Json -Compress @([math]::Round($script:clock, 3), 'o', $Text))) }
function Prompt { Out "$($c.bold)$prompt$($c.reset)" 0.6 }
function Typed([string]$Text) { for ($i = 0; $i -lt $Text.Length; $i += 2) { Out $Text.Substring($i, [math]::Min(2, $Text.Length - $i)) 0.05 } }
function Comment([string]$Text) { Prompt; Out "$($c.gray)# $Text$($c.reset)" 0.2; Out "`r`n" 2.5 }
function Replay([string]$Command, [string]$Output) {
    Prompt; Typed $Command; Out "`r`n" 0.6
    foreach ($l in ($Output -split "`r?`n")) {
        $color = if ($l -match '^==>') { $c.cyan } elseif ($l -match '^\s+resource group') { $c.red } elseif ($l -match '^\s+environment ') { $c.bold } elseif ($l -match 'then purges') { $c.yellow } elseif ($l -match '^What if:') { $c.green } else { '' }
        Out ($(if ($color) { "$color$l$($c.reset)" } else { $l }) + "`r`n") 0.45
    }
    Out '' 6
}

Comment 'Step 8: delete. Preview first: -WhatIf lists everything that would go, and deletes nothing'
Comment 'One environment: its resource groups, plus what the landing zone added for it elsewhere'
Replay './scripts/Remove-LandingZone.ps1 -Config config/landing-zone.yaml -Environment dev -WhatIf' $d.dev
Comment 'The hub, the shared AI Gateway and monitoring stay. Only dev''s aliases leave the gateway'
Comment 'Everything: all environments, then the shared AI Gateway, the hub and monitoring'
Replay './scripts/Remove-LandingZone.ps1 -Config config/landing-zone.yaml -All -WhatIf' $d.all
Comment 'Without -WhatIf it shows the same list and asks to confirm (-Force skips the question)'
Comment 'Never deleted: anything your configuration marks as existing (your hub, VNets, workspace)'
Out '' 3

$h = @{ version = 2; width = 132; height = 34; timestamp = 1764460800; title = 'Delete: preview'; env = @{ SHELL = 'pwsh'; TERM = 'xterm-256color' } } | ConvertTo-Json -Compress
Set-Content -Path $cast -Value (@($h) + $events) -Encoding utf8
Write-Host "Recorded $cast ($([math]::Round($script:clock)) s)"
if (-not $NoRender) {
    $svg = Join-Path $media 'delete-preview.svg'
    $work = Join-Path ([IO.Path]::GetTempPath()) 'ailz-svgterm'; New-Item -ItemType Directory -Force $work | Out-Null
    Push-Location $work
    try { & npx -y svg-term-cli@2.1.1 --in $cast --out $svg --window --width 132 --height 34 } finally { Pop-Location }
    Write-Host "Rendered $svg ($([math]::Round((Get-Item $svg).Length / 1KB)) KB)"
}
