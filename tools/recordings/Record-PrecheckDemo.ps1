<#
.SYNOPSIS
Records the "Pre-check" terminal demo as docs/media/precheck.cast and renders docs/media/precheck.svg.
The output below is the real output of Test-LandingZoneConfig.ps1 against this landing zone (2026-11-30), with the
subscription and tenant IDs replaced by fictitious values: a quick offline check, a full check that finds a real
problem (the jumpbox VM size became restricted in the region), and the full check again after fixing it.

.EXAMPLE
./tools/recordings/Record-PrecheckDemo.ps1
./tools/recordings/Record-PrecheckDemo.ps1 -Speed 0.5
#>
param([double]$Speed = 0.6, [switch]$NoRender)
$ErrorActionPreference = 'Stop'
$media = (Resolve-Path "$PSScriptRoot/../../docs/media").Path
$cast = Join-Path $media 'precheck.cast'
$prompt = 'PS C:\azure-ai-landing-zone> '
$e = [char]27; $c = @{ cyan = "$e[36m"; green = "$e[32m"; yellow = "$e[33m"; red = "$e[31m"; gray = "$e[90m"; bold = "$e[1m"; reset = "$e[0m" }
$events = [System.Collections.Generic.List[string]]::new(); $script:clock = 0.3
function Out([string]$Text, [double]$Delay = 0.05) { $script:clock += $Delay / $Speed; $events.Add((ConvertTo-Json -Compress @([math]::Round($script:clock, 3), 'o', $Text))) }
function Prompt { Out "$($c.bold)$prompt$($c.reset)" 0.6 }
function Typed([string]$Text) { foreach ($ch in $Text.ToCharArray()) { Out "$ch" 0.035 } }
function Comment([string]$Text) { Prompt; Out "$($c.gray)# $Text$($c.reset)" 0.2; Out "`r`n" 2.5 }
function Replay([string]$Command, [string]$Output) {
    Prompt; Typed $Command; Out "`r`n" 0.5
    foreach ($l in ($Output -split "`n")) {
        $color = if ($l -match '^==>') { $c.cyan } elseif ($l -match '^\s+OK\s') { $c.green } elseif ($l -match '^\s+XX\s|FAILED') { $c.red } elseif ($l -match '^\s+(!!|\.\.)\s') { $c.yellow } elseif ($l -match 'PASSED|passed') { $c.green } else { '' }
        $delay = if ($l -match '^==>') { 0.9 } elseif ($l -match '^\s+XX\s') { 1.5 } else { 0.35 }
        Out ($(if ($color) { "$color$l$($c.reset)" } else { $l }) + "`r`n") $delay
    }
    Out '' 5
}

$offline = @"

==> Configuration: config/landing-zone.yaml
    OK  Values loaded from config/landing-zone.env
    OK  Hub: new
    OK  AI Gateway: hub (aigw-ailz-eus2 in rg-ailz-aigw-eus2)
    OK  Environment dev: new spoke 10.10.0.0/21, eastus2, models aif-ailz-dev-eus2-models-7kq2d
    OK  Environment prod: new spoke 10.11.0.0/21, eastus2, models aif-ailz-prod-eus2-models-m4xpe

==> Address plan
    OK  No overlap across 3 ranges: hub 10.0.0.0/22; dev spoke 10.10.0.0/21; prod spoke 10.11.0.0/21

Configuration checks passed (Azure checks skipped).
"@
$failing = @"

==> Configuration: config/landing-zone.yaml
    OK  Values loaded from config/landing-zone.env
    OK  Hub: new
    OK  AI Gateway: hub (aigw-ailz-eus2 in rg-ailz-aigw-eus2)
    OK  Environment dev: new spoke 10.10.0.0/21, eastus2, models aif-ailz-dev-eus2-models-7kq2d
    OK  Environment prod: new spoke 10.11.0.0/21, eastus2, models aif-ailz-prod-eus2-models-m4xpe

==> Address plan
    OK  No overlap across 3 ranges: hub 10.0.0.0/22; dev spoke 10.10.0.0/21; prod spoke 10.11.0.0/21

==> Access
    OK  Subscription 7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b : User Access Administrator, Owner, Foundry User
    OK  Subscription 4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e : User Access Administrator, Owner, Foundry User

==> Regions, capacity and quota
    OK  AI Gateway is offered in eastus2
    OK  dev: OpenAI.GlobalStandard.text-embedding-3-large needs 100 (all environments in this subscription and region), 1800 free
    OK  dev: OpenAI.DataZoneStandard.gpt-5-mini needs 100 (all environments in this subscription and region), 570 free
    OK  dev: OpenAI.GlobalStandard.gpt-5-mini needs 100 (all environments in this subscription and region), 1899 free
    XX  dev: VM size Standard_D2as_v6 is restricted in eastus2 (NotAvailableForSubscription). Pick another jumpbox.vmSize or region.
    OK  prod: OpenAI.GlobalStandard.text-embedding-3-large needs 100 (all environments in this subscription and region), 1800 free
    OK  prod: OpenAI.DataZoneStandard.gpt-5-mini needs 100 (all environments in this subscription and region), 570 free
    OK  prod: OpenAI.GlobalStandard.gpt-5-mini needs 100 (all environments in this subscription and region), 1899 free

Pre-check FAILED: 1 error(s) to fix before deploying.
"@
$fixed = @"

==> Configuration: config\landing-zone.yaml
    OK  Values loaded from config/landing-zone.env
    OK  Hub: new
    OK  AI Gateway: hub (aigw-ailz-eus2 in rg-ailz-aigw-eus2)
    OK  Environment dev: new spoke 10.10.0.0/21, eastus2, models aif-ailz-dev-eus2-models-7kq2d
    OK  Environment prod: new spoke 10.11.0.0/21, eastus2, models aif-ailz-prod-eus2-models-m4xpe

==> Address plan
    OK  No overlap across 3 ranges: hub 10.0.0.0/22; dev spoke 10.10.0.0/21; prod spoke 10.11.0.0/21

==> Access
    OK  Subscription 7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b : User Access Administrator, Owner, Foundry User
    OK  Subscription 4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e : User Access Administrator, Owner, Foundry User

==> Regions, capacity and quota
    OK  AI Gateway is offered in eastus2
    OK  dev: OpenAI.GlobalStandard.text-embedding-3-large needs 100 (all environments in this subscription and region), 1800 free
    OK  dev: OpenAI.DataZoneStandard.gpt-5-mini needs 100 (all environments in this subscription and region), 570 free
    OK  dev: OpenAI.GlobalStandard.gpt-5-mini needs 100 (all environments in this subscription and region), 1899 free
    OK  dev: jumpbox size Standard_D2s_v6 is available
    OK  prod: OpenAI.GlobalStandard.text-embedding-3-large needs 100 (all environments in this subscription and region), 1800 free
    OK  prod: OpenAI.DataZoneStandard.gpt-5-mini needs 100 (all environments in this subscription and region), 570 free
    OK  prod: OpenAI.GlobalStandard.gpt-5-mini needs 100 (all environments in this subscription and region), 1899 free

Pre-check PASSED. Next: ./scripts/Deploy-LandingZone.ps1 -Config <file> -WhatIf
"@

Comment 'Pre-check: catch problems in seconds, before a one-hour deployment'
Comment '1) Quick offline check of the file: values, names, address plan'
Replay './scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml -SkipAzureChecks' $offline
Comment '2) Full check: adds your roles, region, model quota and VM capacity'
Replay './scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml' $failing
Comment 'The jumpbox size is restricted here. Fix it in config/landing-zone.yaml:'
Comment '   environments.dev.jumpbox.vmSize: Standard_D2as_v6  ->  Standard_D2s_v6'
Comment '3) Run the full check again'
Replay './scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml' $fixed
Comment 'PASSED: next, preview the deployment with -WhatIf (guide 04)'
Out '' 3

$header = @{ version = 2; width = 132; height = 32; timestamp = 1764460800; title = 'Run the pre-check'; env = @{ SHELL = 'pwsh'; TERM = 'xterm-256color' } } | ConvertTo-Json -Compress
Set-Content -Path $cast -Value (@($header) + $events) -Encoding utf8
Write-Host "Recorded $cast ($([math]::Round($script:clock)) s)"
if (-not $NoRender) {
    $svg = Join-Path $media 'precheck.svg'
    $work = Join-Path ([IO.Path]::GetTempPath()) 'ailz-svgterm'; New-Item -ItemType Directory -Force $work | Out-Null
    Push-Location $work
    try { & npx -y svg-term-cli@2.1.1 --in $cast --out $svg --window --width 132 --height 32 } finally { Pop-Location }
    Write-Host "Rendered $svg ($([math]::Round((Get-Item $svg).Length / 1KB)) KB)"
}