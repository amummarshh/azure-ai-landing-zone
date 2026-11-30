<#
.SYNOPSIS
Records the "Configure monitoring" terminal demo as docs/media/monitor-configure.cast and renders
docs/media/monitor-configure.svg.

Replays real output from this landing zone (2026-11-30), with IDs, names and the user replaced by fictitious values
(data/monitor-configure.json): the monitoring settings, the insights layer deployment, and what it deployed.

.EXAMPLE
./tools/recordings/Record-MonitorConfigureDemo.ps1
./tools/recordings/Record-MonitorConfigureDemo.ps1 -Speed 0.5
#>
param([double]$Speed = 0.6, [switch]$NoRender)
$ErrorActionPreference = 'Stop'
$media = (Resolve-Path "$PSScriptRoot/../../docs/media").Path
$cast = Join-Path $media 'monitor-configure.cast'
$d = Get-Content "$PSScriptRoot/data/monitor-configure.json" -Raw | ConvertFrom-Json

$prompt = 'PS C:\azure-ai-landing-zone> '
$e = [char]27; $c = @{ cyan = "$e[36m"; green = "$e[32m"; yellow = "$e[33m"; gray = "$e[90m"; bold = "$e[1m"; reset = "$e[0m" }
$events = [System.Collections.Generic.List[string]]::new(); $script:clock = 0.3
function Out([string]$Text, [double]$Delay = 0.05) { $script:clock += $Delay / $Speed; $events.Add((ConvertTo-Json -Compress @([math]::Round($script:clock, 3), 'o', $Text))) }
function Prompt { Out "$($c.bold)$prompt$($c.reset)" 0.6 }
function Typed([string]$Text) { foreach ($ch in $Text.ToCharArray()) { Out "$ch" 0.03 } }
function Comment([string]$Text) { Prompt; Out "$($c.gray)# $Text$($c.reset)" 0.2; Out "`r`n" 2.5 }
function Replay([string]$Command, [string]$Output, [double]$LineDelay = 0.3, [double]$Pause = 4) {
    Prompt; Typed $Command; Out "`r`n" 0.5
    foreach ($l in ($Output -split "`r?`n")) {
        $color = if ($l -match '^==>') { $c.cyan } elseif ($l -match '^\s+OK\s|complete') { $c.green } elseif ($l -match '^\s+dashboard:|^\s+enabled:|^\s+name: auto\s+#') { $c.yellow } elseif ($l -match '^\s*#|^-+(\s+-+)*$') { $c.gray } else { '' }
        $delay = if ($l -match '^==> Deploying layer') { 4 } else { $LineDelay }
        Out ($(if ($color) { "$color$l$($c.reset)" } else { $l }) + "`r`n") $delay
    }
    Out '' $Pause
}

Comment 'Step 6: monitoring. Configure it in config/landing-zone.yaml (monitoring section)'
Replay 'Get-Content config/landing-zone.yaml | Select-Object -Skip 98 -First 11' $d.config 0.35 6
Comment 'dashboard.enabled adds the dashboard; alertEmails receive alerts and budget notifications'
Comment 'Deploy or update monitoring only: the insights layer, about 2 minutes'
Replay './scripts/Deploy-LandingZone.ps1 -Config config/landing-zone.yaml -Layer insights' $d.deploy 0.3 5
Comment 'What it deployed in rg-ailz-monitor-eus2: the dashboard...'
Replay 'az resource list -g rg-ailz-monitor-eus2 --resource-type Microsoft.Portal/dashboards --query "[].{Name:name, Title:tags.\"hidden-title\", Location:location}" -o table' $d.dashboards 0.4 4
Comment '...three workbooks for drill-down...'
Replay 'az resource list -g rg-ailz-monitor-eus2 --resource-type Microsoft.Insights/workbooks --query "[].{Title:tags.\"hidden-title\"}" -o table' $d.workbooks 0.4 4
Comment '...and the alerts: gateway rejections, firewall denies, and per environment Foundry health'
Replay 'az resource list -g rg-ailz-monitor-eus2 --query "[?type==''Microsoft.Insights/metricalerts'' || type==''Microsoft.Insights/scheduledqueryrules''].name" -o tsv' $d.alerts 0.4 5
Comment 'Open it: Azure portal > Dashboard > Browse all dashboards > AI Landing Zone - Monitoring'
Out '' 3

$h = @{ version = 2; width = 140; height = 32; timestamp = 1764460800; title = 'Configure monitoring'; env = @{ SHELL = 'pwsh'; TERM = 'xterm-256color' } } | ConvertTo-Json -Compress
Set-Content -Path $cast -Value (@($h) + $events) -Encoding utf8
Write-Host "Recorded $cast ($([math]::Round($script:clock)) s)"
if (-not $NoRender) {
    $svg = Join-Path $media 'monitor-configure.svg'
    $work = Join-Path ([IO.Path]::GetTempPath()) 'ailz-svgterm'; New-Item -ItemType Directory -Force $work | Out-Null
    Push-Location $work
    try { & npx -y svg-term-cli@2.1.1 --in $cast --out $svg --window --width 140 --height 32 } finally { Pop-Location }
    Write-Host "Rendered $svg ($([math]::Round((Get-Item $svg).Length / 1KB)) KB)"
}
