<#
.SYNOPSIS
Records the "Pre-check" terminal demo as docs/media/precheck.cast and renders docs/media/precheck.svg.
The output below is the real output of Test-LandingZoneConfig.ps1 against this landing zone (2026-12-05), with the
subscription IDs replaced by fictitious values: a quick offline check; a full check that finds two real problems (the
jumpbox size is restricted, East US 2 is out of AI Search capacity), offers an alternative for each, and saves them
when confirmed; and a rerun that passes.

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
        # A line "?? <answer>" is the end of a question: pause as if reading it, then type the answer.
        if ($l -match '^\?\? (.*)$') { Out '' 1.8; Typed $Matches[1]; Out "`r`n" 0.4; continue }
        $color = if ($l -match '^==>') { $c.cyan } elseif ($l -match '^\s+OK\s') { $c.green } elseif ($l -match '^\s+XX\s|FAILED') { $c.red } elseif ($l -match '^\s+(!!|\.\.)\s') { $c.yellow } elseif ($l -match '^\s+->\s') { $c.cyan } elseif ($l -match 'PASSED|passed') { $c.green } else { '' }
        $delay = if ($l -match '^==>') { 0.9 } elseif ($l -match 'Testing AI Search') { 2.5 } elseif ($l -match '^\s+(XX|!!|->)\s') { 1.2 } else { 0.35 }
        $end = if ($l -match '\[y\] yes / \[n\] no') { '' } else { "`r`n" }
        Out ($(if ($color) { "$color$l$($c.reset)" } else { $l }) + $end) $delay
    }
    Out '' 5
}

$top = @"

==> Configuration: config/landing-zone.yaml
    OK  Values loaded from config/landing-zone.env
    OK  Hub: new
    OK  AI Gateway: hub (aigw-ailz2-eus2 in rg-ailz2-aigw-eus2)
    OK  Monitoring: rg-ailz2-monitor-eus2 in eastus2
    OK  Environment prod: new spoke 10.11.0.0/21, eastus2, models aif-ailz2-prod-eus2-models-375wk

==> Address plan
    OK  No overlap across 2 ranges: hub 10.0.0.0/22; prod spoke 10.11.0.0/21
"@
$azureTop = @"

==> Access
    OK  Subscription 7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b : User Access Administrator, Owner, Foundry User
    OK  Subscription 4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e : User Access Administrator, Owner, Foundry User

==> New hub
    OK  rg-ailz2-hub-eus2/vnet-ailz2-hub-eus2 is free or already this landing zone's

==> Regions, capacity and quota
    OK  AI Gateway is offered in eastus2
    OK  prod: OpenAI.GlobalStandard.gpt-5-mini needs 50 (all environments in this subscription and region), 2000 free
    OK  prod: OpenAI.DataZoneStandard.gpt-5-mini needs 50 (all environments in this subscription and region), 670 free
    OK  prod: OpenAI.GlobalStandard.text-embedding-3-large needs 50 (all environments in this subscription and region), 2000 free
"@
$offline = $top + @"

Configuration checks passed (Azure checks skipped).
"@
$alternatives = $top + $azureTop + "`n" + @"
    !!  prod jumpbox: size Standard_D2as_v6 is restricted in eastus2 (NotAvailableForSubscription). Looking for an alternative.
    ->  jumpbox size Standard_D2s_v6: available, 100 vCPUs free in StandardDsv6Family
        Use it? This sets environments.prod.jumpbox.vmSize = Standard_D2s_v6 in config/landing-zone.yaml. [y] yes / [n] no, look for another: 
?? y
    OK  Saved: vmSize: Standard_D2s_v6

==> Deployable resources: regions, subscription access, zones, names, quota
    OK  Hub rg-ailz2-hub-eus2: firewall and Bastion offered in eastus2, zones available, 1000 public IPs free
    OK  Environment prod: Foundry, Storage, Key Vault and Agent Service are offered in eastus2; names are free or already this landing zone's
    OK  Environment prod (Cosmos DB) in eastus2: new Cosmos DB accounts are allowed for this subscription
    ..  Testing AI Search (standard) capacity in eastus2: creating a temporary service srchtestailz2q4xv65, deleted right after (about 3 min)
    !!  Environment prod (AI Search): eastus2: no capacity (InsufficientResourcesAvailable). Looking for an alternative.
    ..  Testing AI Search (standard) capacity in eastus: creating a temporary service srchtestailz28aq9no, deleted right after (about 3 min)
    ->  AI Search in eastus: has capacity (Azure accepted a test service; deleted again)
        Use it? This sets environments.prod.data.searchLocation = eastus in config/landing-zone.yaml. [y] yes / [n] no, look for another: 
?? y
    OK  Saved: searchLocation: eastus

Pre-check PASSED. Next: ./scripts/Deploy-LandingZone.ps1 -Config <file> -WhatIf
"@
$again = $top + $azureTop + "`n" + @"
    OK  prod: jumpbox size Standard_D2s_v6 is available, 100 vCPUs free in StandardDsv6Family

==> Deployable resources: regions, subscription access, zones, names, quota
    OK  Hub rg-ailz2-hub-eus2: firewall and Bastion offered in eastus2, zones available, 1000 public IPs free
    OK  Environment prod: Foundry, Storage, Key Vault and Agent Service are offered in eastus2; names are free or already this landing zone's
    OK  Environment prod (Cosmos DB) in eastus2: new Cosmos DB accounts are allowed for this subscription
    OK  Environment prod (AI Search) in eastus: has capacity (tested 12/05/2026 04:55:16; kept for 12 hours)

Pre-check PASSED. Next: ./scripts/Deploy-LandingZone.ps1 -Config <file> -WhatIf
"@

Comment 'Pre-check: catch problems before a one-hour deployment'
Comment '1) Quick offline check of the file: values, names, address plan'
Replay './scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml -SkipAzureChecks' $offline
Comment '2) Full check: roles, quota, every resource, and real capacity'
Comment '   When something has no capacity it offers the next option: y saves it'
Replay './scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml' $alternatives
Comment '3) Run it again: the choices are in the file now'
Replay './scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml' $again
Comment 'PASSED: next, preview the deployment with -WhatIf (guide 04)'
Out '' 3

$header = @{ version = 2; width = 150; height = 34; timestamp = 1764460800; title = 'Run the pre-check'; env = @{ SHELL = 'pwsh'; TERM = 'xterm-256color' } } | ConvertTo-Json -Compress
Set-Content -Path $cast -Value (@($header) + $events) -Encoding utf8
Write-Host "Recorded $cast ($([math]::Round($script:clock)) s)"
if (-not $NoRender) {
    $svg = Join-Path $media 'precheck.svg'
    $work = Join-Path ([IO.Path]::GetTempPath()) 'ailz-svgterm'; New-Item -ItemType Directory -Force $work | Out-Null
    Push-Location $work
    try { & npx -y svg-term-cli@2.1.1 --in $cast --out $svg --window --width 150 --height 34 } finally { Pop-Location }
    Write-Host "Rendered $svg ($([math]::Round((Get-Item $svg).Length / 1KB)) KB)"
}