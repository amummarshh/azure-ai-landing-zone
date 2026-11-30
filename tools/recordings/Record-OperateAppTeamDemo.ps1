<#
.SYNOPSIS
Records the "How app teams use the landing zone" terminal demo as docs/media/operate-app-teams.cast and renders
docs/media/operate-app-teams.svg.

Replays a real session against this landing zone's dev environment (2026-11-30): read the endpoints from the
deployment outputs, get an Entra token, call chat-dev through the AI Gateway, list and call MCP tools (including a
blocked one), and the Foundry connection prompt agents use. The gateway host name is replaced; tokens are never shown.
Data: data/operate-appteam.json.

.EXAMPLE
./tools/recordings/Record-OperateAppTeamDemo.ps1
./tools/recordings/Record-OperateAppTeamDemo.ps1 -Speed 0.5
#>
param([double]$Speed = 0.6, [switch]$NoRender)
$ErrorActionPreference = 'Stop'
$media = (Resolve-Path "$PSScriptRoot/../../docs/media").Path
$cast = Join-Path $media 'operate-app-teams.cast'
$steps = Get-Content "$PSScriptRoot/data/operate-appteam.json" -Raw | ConvertFrom-Json

$prompt = 'PS C:\my-app> '
$e = [char]27; $c = @{ cyan = "$e[36m"; green = "$e[32m"; yellow = "$e[33m"; red = "$e[31m"; gray = "$e[90m"; bold = "$e[1m"; reset = "$e[0m" }
$events = [System.Collections.Generic.List[string]]::new(); $script:clock = 0.3
function Out([string]$Text, [double]$Delay = 0.05) { $script:clock += $Delay / $Speed; $events.Add((ConvertTo-Json -Compress @([math]::Round($script:clock, 3), 'o', $Text))) }
function Prompt { Out "$($c.bold)$prompt$($c.reset)" 0.6 }
function Typed([string]$Text) { for ($i = 0; $i -lt $Text.Length; $i += 3) { Out $Text.Substring($i, [math]::Min(3, $Text.Length - $i)) 0.06 } }   # 3 characters per frame keeps the SVG small
function Comment([string]$Text) { Prompt; Out "$($c.gray)# $Text$($c.reset)" 0.2; Out "`r`n" 2.5 }

Comment 'An app team in dev: endpoints, a token, a model call and MCP tools, all through the AI Gateway'
Comment '$sub = the landing zone subscription ID (from the platform team)'
foreach ($s in $steps) {
    if ($s.comment) { Comment $s.comment }
    Prompt; Typed $s.command; Out "`r`n" 0.6
    if ($s.output) {
        foreach ($l in ($s.output -split "`r?`n")) {
            $color = if ($l -match '^isError\s*:\s*True|blocked') { $c.red } elseif ($l -match '^https://|^chat-|^learn_|model-gateway$') { $c.green } elseif ($l -match '_tokens') { $c.yellow } else { '' }
            Out ($(if ($color) { "$color$l$($c.reset)" } else { $l }) + "`r`n") 0.3
        }
        Out '' 3.5
    }
}
Comment 'Usage per caller and alias: the dashboard and the AI Gateway workbook (Monitor guide)'
Out '' 3

$h = @{ version = 2; width = 150; height = 34; timestamp = 1764460800; title = 'How app teams use the landing zone'; env = @{ SHELL = 'pwsh'; TERM = 'xterm-256color' } } | ConvertTo-Json -Compress
Set-Content -Path $cast -Value (@($h) + $events) -Encoding utf8
Write-Host "Recorded $cast ($([math]::Round($script:clock)) s)"
if (-not $NoRender) {
    $svg = Join-Path $media 'operate-app-teams.svg'
    $work = Join-Path ([IO.Path]::GetTempPath()) 'ailz-svgterm'; New-Item -ItemType Directory -Force $work | Out-Null
    Push-Location $work
    try { & npx -y svg-term-cli@2.1.1 --in $cast --out $svg --window --width 150 --height 34 } finally { Pop-Location }
    Write-Host "Rendered $svg ($([math]::Round((Get-Item $svg).Length / 1KB)) KB)"
}
