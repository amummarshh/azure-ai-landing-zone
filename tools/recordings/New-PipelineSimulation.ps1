<#
.SYNOPSIS
Draws docs/media/pipeline-*.svg: one animated simulation per step of docs/11-azure-pipelines.md. Each is a short
sequence of simulated screens (GitHub, Azure DevOps or PowerShell) with the thing to click outlined and a caption.
Names and IDs are fictitious (contoso). Opacity-only CSS animation, so GitHub plays it as an image.

The screens are drawings, not screenshots: labels follow the real pages, layout is simplified.
#>
param([string]$Only)
$ErrorActionPreference = 'Stop'
$media = (Resolve-Path "$PSScriptRoot/../../docs/media").Path
$inv = [Globalization.CultureInfo]::InvariantCulture
function F([double]$n) { $n.ToString('0.###', $inv) }
function Esc([string]$s) { "$s".Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;') }

$W = 1100; $H = 640; $CapY = 580
$ui = 'Segoe UI,system-ui,-apple-system,sans-serif'; $monoFont = 'Cascadia Mono,Consolas,Menlo,monospace'

# ---- Drawing helpers (each returns SVG text) ----------------------------------------------------------------------
function Txt($x, $y, $s, $size = 14, $fill = '#1f2328', $weight = 400, $anchor = 'start', [switch]$Mono) {
    $ff = if ($Mono) { $monoFont } else { $ui }
    "<text x='$x' y='$y' font-family='$ff' font-size='$size' font-weight='$weight' fill='$fill' text-anchor='$anchor' xml:space='preserve'>$(Esc $s)</text>"
}
function Rect($x, $y, $w, $h, $fill = '#ffffff', $stroke = 'none', $rx = 4, $sw = 1) { "<rect x='$x' y='$y' width='$w' height='$h' rx='$rx' fill='$fill' stroke='$stroke' stroke-width='$sw'/>" }
function Input($x, $y, $w, $label, $value, $hint) {
    $s = (Txt $x $y $label 13 '#323130' 600) + (Rect $x ($y + 8) $w 32 '#ffffff' '#8a8886' 3) + (Txt ($x + 10) ($y + 29) $value 14 '#201f1e')
    if ($hint) { $s += Txt $x ($y + 56) $hint 12 '#605e5c' }
    $s
}
function Btn($x, $y, $w, $text, $kind = 'primary') {
    $fill = @{ primary = '#0078d4'; green = '#1f883d'; secondary = '#ffffff'; danger = '#d13438' }[$kind]
    $fg = if ($kind -eq 'secondary') { '#201f1e' } else { '#ffffff' }
    (Rect $x $y $w 32 $fill $(if ($kind -eq 'secondary') { '#8a8886' } else { 'none' }) 4) + (Txt ($x + $w / 2) ($y + 21) $text 14 $fg 600 'middle')
}
function Check($x, $y, $label, $on) {
    $s = Rect $x ($y - 13) 16 16 $(if ($on) { '#0078d4' } else { '#ffffff' }) '#605e5c' 2
    if ($on) { $s += "<path d='M$($x + 3),$($y - 5) l4,4 l7,-8' stroke='#fff' stroke-width='2' fill='none'/>" }
    $s + (Txt ($x + 26) $y $label 14 '#201f1e')
}
function Radio($x, $y, $label, $on) {
    $s = "<circle cx='$($x + 8)' cy='$($y - 5)' r='8' fill='#fff' stroke='#605e5c' stroke-width='1.5'/>"
    if ($on) { $s += "<circle cx='$($x + 8)' cy='$($y - 5)' r='4.5' fill='#0078d4'/>" }
    $s + (Txt ($x + 26) $y $label 14 '#201f1e')
}
function Hi($x, $y, $w, $h) { "<rect x='$($x - 5)' y='$($y - 5)' width='$($w + 10)' height='$($h + 10)' rx='7' fill='none' stroke='#e3008c' stroke-width='3'/>" }
function Stage($x, $y, $name, $status, $w = 150) {
    $c = @{ ok = '#107c10'; run = '#0078d4'; wait = '#c19c00'; fail = '#d13438'; idle = '#a19f9d' }[$status]
    $label = @{ ok = 'Succeeded'; run = 'Running'; wait = 'Waiting'; fail = 'Failed'; idle = 'Not started' }[$status]
    $s = (Rect $x $y $w 62 '#ffffff' '#c8c6c4' 6) + "<circle cx='$($x + 20)' cy='$($y + 31)' r='10' fill='$c'/>"
    $s += switch ($status) {
        'ok' { "<path d='M$($x + 15),$($y + 31) l4,4 l7,-8' stroke='#fff' stroke-width='2.2' fill='none'/>" }
        'fail' { "<path d='M$($x + 16),$($y + 27) l8,8 M$($x + 24),$($y + 27) l-8,8' stroke='#fff' stroke-width='2.2'/>" }
        'wait' { "<path d='M$($x + 20),$($y + 25) v6 l4,3' stroke='#fff' stroke-width='2' fill='none'/>" }
        'run' { "<circle cx='$($x + 20)' cy='$($y + 31)' r='4' fill='#fff'/>" }
        default { '' }
    }
    $s + (Txt ($x + 38) ($y + 27) $name 14 '#201f1e' 600) + (Txt ($x + 38) ($y + 46) $label 12 $c)
}
function Stages($y, $list) {   # @(@('Validate','ok'), ...) in a row with connectors
    $x = 220; $s = ''
    for ($i = 0; $i -lt $list.Count; $i++) {
        $bw = 138
        if ($i) { $s += "<line x1='$($x - 14)' y1='$($y + 31)' x2='$x' y2='$($y + 31)' stroke='#8a8886' stroke-width='1.5'/>" }
        $s += Stage $x $y $list[$i][0] $list[$i][1] $bw
        $x += $bw + 14
        if ($x + $bw -gt $W - 10 -and $i -lt $list.Count - 1) { $x = 220; $y += 80 }
    }
    $s
}

# ---- Window chrome ------------------------------------------------------------------------------------------------
function Browser($url, $app, $nav, $crumb) {
    $s = (Rect 0 0 $W $CapY '#ffffff' 'none' 0) + (Rect 0 0 $W 40 '#dfe1e5' 'none' 0)
    foreach ($i in 0..2) { $s += "<circle cx='$(18 + $i * 18)' cy='20' r='6' fill='$(@('#ff5f57','#febc2e','#28c840')[$i])'/>" }
    $s += (Rect 90 8 ($W - 180) 24 '#ffffff' 'none' 12) + (Txt 108 25 $url 13 '#3c4043')
    if ($app -eq 'github') {
        $s += (Rect 0 40 $W 50 '#24292f' 'none' 0) + "<circle cx='30' cy='65' r='13' fill='#ffffff'/>" + (Txt 54 71 'GitHub' 16 '#ffffff' 600)
        $s += (Txt ($W - 92) 72 '+ ▾' 16 '#ffffff' 600) + "<circle cx='$($W - 36)' cy='65' r='12' fill='#8c959f'/>"
    } elseif ($app -eq 'ado') {
        $s += (Rect 0 40 $W 46 '#ffffff' 'none' 0) + "<line x1='0' y1='86' x2='$W' y2='86' stroke='#e1dfdd'/>"
        $s += "<rect x='14' y='51' width='24' height='24' rx='4' fill='#0078d4'/>" + (Txt 48 69 'Azure DevOps' 15 '#0078d4' 600)
        if ($crumb) { $s += Txt 170 69 $crumb 14 '#605e5c' }
        $s += "<circle cx='$($W - 30)' cy='63' r='12' fill='#8a8886'/>"
        if ($nav) {
            $s += Rect 0 86 200 ($CapY - 86) '#f3f2f1' 'none' 0
            $items = @('Overview', 'Boards', 'Repos', 'Pipelines', '   Pipelines', '   Environments', '   Library', 'Test Plans', 'Artifacts')
            $yy = 116
            foreach ($it in $items) {
                $sel = $it.Trim() -eq $nav -and ($it.StartsWith(' ') -or $nav -eq 'Pipelines' -and -not $it.StartsWith(' ') -and $false)
                if ($sel) { $s += (Rect 0 ($yy - 18) 200 28 '#e1dfdd' 'none' 0) + (Rect 0 ($yy - 18) 3 28 '#0078d4' 'none' 0) }
                $s += Txt 18 $yy $it 14 '#201f1e' $(if ($sel) { 600 } else { 400 })
                $yy += 32
            }
            $s += Txt 18 ($CapY - 18) '⚙ Project settings' 13 '#605e5c'
        }
    } elseif ($app -eq 'adoorg') {
        $s += (Rect 0 40 $W 46 '#ffffff' 'none' 0) + "<line x1='0' y1='86' x2='$W' y2='86' stroke='#e1dfdd'/>"
        $s += "<rect x='14' y='51' width='24' height='24' rx='4' fill='#0078d4'/>" + (Txt 48 69 'Azure DevOps' 15 '#0078d4' 600)
        if ($crumb) { $s += Txt 170 69 $crumb 14 '#605e5c' }
        if ($nav) {
            $s += Rect 0 86 220 ($CapY - 86) '#f3f2f1' 'none' 0
            $s += Txt 18 114 'Organization settings' 13 '#605e5c' 600
            $yy = 146
            foreach ($it in @('Overview', 'Projects', 'Users', 'Billing', 'Microsoft Entra', 'Policies', 'Parallel jobs', 'Agent pools')) {
                if ($it -eq $nav) { $s += (Rect 0 ($yy - 18) 220 28 '#e1dfdd' 'none' 0) + (Rect 0 ($yy - 18) 3 28 '#0078d4' 'none' 0) }
                $s += Txt 18 $yy $it 14 '#201f1e' $(if ($it -eq $nav) { 600 } else { 400 })
                $yy += 32
            }
        }
    }
    $s
}
function Terminal($lines, $show, $title = 'PowerShell 7') {
    # $lines: strings; a leading 'PS ' line is a command. Colour by prefix: '+' green, '!' yellow, '#' gray.
    $s = (Rect 0 0 $W $CapY '#0c0c0c' 'none' 0) + (Rect 0 0 $W 34 '#2b2b2b' 'none' 0) + (Txt 16 22 $title 13 '#d4d4d4')
    $y = 62
    foreach ($l in @($lines)[0..([math]::Min($show, @($lines).Count) - 1)]) {
        $fill = '#cccccc'; $txt = $l
        if ($l.StartsWith('PS ')) { $fill = '#ffffff' }
        elseif ($l.StartsWith('+')) { $fill = '#16c60c'; $txt = $l.Substring(1) }
        elseif ($l.StartsWith('!')) { $fill = '#f9f1a5'; $txt = $l.Substring(1) }
        elseif ($l.StartsWith('#')) { $fill = '#767676'; $txt = $l.Substring(1) }
        elseif ($l.StartsWith('==>')) { $fill = '#61d6d6' }
        $s += Txt 16 $y $txt 13.5 $fill 400 'start' -Mono
        $y += 21
    }
    $s
}
function TermFrames($lines, $cuts, $captions, $secs = 4.5, $title = 'PowerShell 7') {
    # One frame per cut (number of lines shown), with its caption.
    for ($i = 0; $i -lt $cuts.Count; $i++) { @{ body = (Terminal $lines $cuts[$i] $title); caption = $captions[$i]; secs = $secs } }
}

# ---- One SVG per step -------------------------------------------------------------------------------------------
function Write-Simulation([string]$File, [string]$Title, [object[]]$Frames) {
    $total = ($Frames | Measure-Object -Property secs -Sum).Sum
    $css = [System.Text.StringBuilder]::new(); $body = [System.Text.StringBuilder]::new()
    $t0 = 0.0; $n = 0
    foreach ($f in $Frames) {
        $n++; $t1 = $t0 + $f.secs
        $a = F ($t0 / $total * 100); $a2 = F ([math]::Min(100.0, ($t0 + 0.01) / $total * 100)); $b = F ($t1 / $total * 100); $b2 = F ([math]::Min(100.0, ($t1 + 0.01) / $total * 100))
        if ($n -eq 1) { $null = $css.Append(".f$n{animation:f$n $(F $total)s linear infinite}@keyframes f$n{0%,$b%{opacity:1}$b2%,100%{opacity:0}}") }
        elseif ($n -eq $Frames.Count) { $null = $css.Append(".f$n{opacity:0;animation:f$n $(F $total)s linear infinite}@keyframes f$n{0%,$a%{opacity:0}$a2%,100%{opacity:1}}") }
        else { $null = $css.Append(".f$n{opacity:0;animation:f$n $(F $total)s linear infinite}@keyframes f$n{0%,$a%{opacity:0}$a2%,$b%{opacity:1}$b2%,100%{opacity:0}}") }
        $cap = (Rect 0 $CapY $W ($H - $CapY) '#1b1a19' 'none' 0) + "<circle cx='34' cy='$($CapY + 30)' r='15' fill='#e3008c'/>" +
            (Txt 34 ($CapY + 35) "$n" 14 '#ffffff' 700 'middle') + (Txt 62 ($CapY + 35) $f.caption 15 '#ffffff') +
            (Txt ($W - 16) ($CapY + 35) "$n/$($Frames.Count)  simulated screen" 12 '#a19f9d' 400 'end')
        $null = $body.Append("<g class='f$n'>$($f.body)$cap</g>")
        $t0 = $t1
    }
    $svg = "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 $W $H' width='$W' height='$H' role='img' aria-label='$((Esc $Title).Replace("'", '&apos;'))'><title>$(Esc $Title)</title><style>@media (prefers-reduced-motion: reduce){g{animation:none!important}}$css</style>$body</svg>"
    Set-Content -Path (Join-Path $media $File) -Value $svg -Encoding utf8NoBOM
    Write-Host "Wrote docs/media/$File ($($Frames.Count) screens, $([math]::Round($total)) s)"
}

$steps = [ordered]@{}

# 1. Private copy on GitHub
$steps['pipeline-01-repository.svg'] = @('Make a private copy of the repository on GitHub', @(
    @{ secs = 5; caption = 'Sign in to github.com. Top right: + › Import repository'
        body = (Browser 'github.com' 'github') + (Txt 40 140 'Home' 22 '#1f2328' 600) + (Rect ($W - 250) 92 220 110 '#ffffff' '#d0d7de' 6) +
            (Txt ($W - 234) 122 'New repository' 14) + (Hi ($W - 242) 138 204 26) + (Txt ($W - 234) 156 'Import repository' 14 '#1f2328' 600) + (Txt ($W - 234) 188 'New codespace' 14) }
    @{ secs = 7; caption = "Paste this repository's URL, pick your account, name it, choose Private"
        body = (Browser 'github.com/new/import' 'github') + (Txt 60 130 'Import your project to GitHub' 22 '#1f2328' 600) +
            (Input 60 170 760 'The URL for your source repository *' 'https://github.com/amummarshh/azure-ai-landing-zone.git') +
            (Input 60 250 200 'Owner *' 'contoso ▾') + (Input 290 250 330 'Repository name *' 'azure-ai-landing-zone') +
            (Radio 60 345 'Public: anyone on the internet can see this repository' $false) + (Radio 60 380 'Private: you choose who can see and commit to this repository' $true) +
            (Hi 55 362 520 26) + (Btn 60 420 140 'Begin import' 'green') }
    @{ secs = 4; caption = 'Click Begin import'
        body = (Browser 'github.com/new/import' 'github') + (Txt 60 130 'Import your project to GitHub' 22 '#1f2328' 600) +
            (Radio 60 180 'Private: you choose who can see and commit to this repository' $true) + (Btn 60 220 140 'Begin import' 'green') + (Hi 60 220 140 32) }
    @{ secs = 5; caption = 'Done: your private copy is github.com/<you>/azure-ai-landing-zone'
        body = (Browser 'github.com/contoso/azure-ai-landing-zone/import' 'github') + (Txt 60 140 'Your import is complete.' 22 '#1a7f37' 600) +
            (Txt 60 180 'https://github.com/contoso/azure-ai-landing-zone' 15 '#0969da') + (Rect 60 210 70 24 '#ffffff' '#d0d7de' 12) + (Txt 95 227 'Private' 12 '#59636e' 500 'middle') + (Hi 60 162 420 74) }
))

# 2. Tools on your machine
$l2a = @('PS C:\Users\you> winget install --id Microsoft.PowerShell -e', 'Found PowerShell [Microsoft.PowerShell]', '+Successfully installed',
    'PS C:\Users\you> winget install --id Git.Git -e', 'Found Git [Git.Git]', '+Successfully installed',
    'PS C:\Users\you> winget install --id Microsoft.AzureCLI -e', 'Found Microsoft Azure CLI [Microsoft.AzureCLI]', '+Successfully installed')
$l2b = @('PS C:\Users\you> $PSVersionTable.PSVersion.ToString()', '7.5.4', 'PS C:\Users\you> git --version', 'git version 2.51.0.windows.1',
    'PS C:\Users\you> az version --query ''"azure-cli"'' -o tsv', '2.79.0')
$steps['pipeline-02-tools.svg'] = @('Install the tools on your machine', @(
    @(TermFrames $l2a @(3, 6, 9) @('Start menu: type PowerShell, open Windows PowerShell. Install PowerShell 7', 'Install Git', 'Install the Azure CLI. Then close this window') 4.5 'Windows PowerShell') +
    @(TermFrames $l2b @(6) @('Start menu: open PowerShell 7 (a new window). Check: three version numbers') 6)))

# 3. Get the code and sign in
$l3 = @('PS C:\Users\you> mkdir C:\work; cd C:\work', 'PS C:\work> git clone https://github.com/contoso/azure-ai-landing-zone.git',
    '#A window asks you to sign in to GitHub: sign in (your copy is private).', "Cloning into 'azure-ai-landing-zone'...",
    'PS C:\work> cd azure-ai-landing-zone', 'PS C:\work\azure-ai-landing-zone> ./scripts/Initialize-Prerequisites.ps1 -ToolsOnly', '==> Tools',
    '+    OK  PowerShell 7: PowerShell 7.5.4', '+    OK  Azure CLI: Azure CLI 2.79.0', '+    OK  Bicep: Bicep CLI version 0.38.33',
    '!    ..  Azure CLI extension: aigateway is not installed (the scripts use it for the AI Gateway; ...)', '        Download and run the installer for you? [y] yes / [n] no: y',
    '+    OK  Azure CLI extension: aigateway 1.0.0b36', '+    OK  PowerShell module: powershell-yaml 0.4.12', '+    OK  PowerShell module: Pester 5.7.1', '+All 7 tools are ready (1 fixed now).',
    'PS C:\work\azure-ai-landing-zone> az login', '#A browser opens: sign in with your work account.', '+Signed in as you@contoso.com')
$steps['pipeline-03-code.svg'] = @('Get your private copy on your machine and sign in', @(
    TermFrames $l3 @(5, 10, 16, 19) @('Make a work folder, clone your private copy (your GitHub account in the URL), go into it', 'Check the tools the scripts need', 'Answer y to each item it offers to install. Must end with: tools are ready', 'Sign in to Azure') 5))

# 4a. Deployment folder with the wizard
$l4a = @('PS C:\work\azure-ai-landing-zone> ./scripts/New-LandingZoneConfig.ps1 -Name contoso', '', 'Azure AI Landing Zone: configuration wizard',
    'Answer each question, or press Enter for the default in brackets.', '==> General', 'Microsoft Entra tenant ID [00000000-0000-0000-0000-00000000000a]:',
    'Workload short name, used in resource names (2-6 lowercase letters or digits) [ailz]: ctso', '==> 1. Hub (connectivity)', 'Hub (existing / new / none) [new]: new',
    'Connectivity subscription ID for the hub [00000000-0000-0000-0000-000000000001]:', '#   ... hub, AI Gateway and monitoring questions ...', '==> 4. Environments',
    'Do you need a dev environment? (y / n) [y]: y', '#   ... subscription, region, network, models, limits, access for dev ...', 'Do you need a test environment? (y / n) [n]: n',
    'Do you need a prod environment? (y / n) [y]: y', '+    OK  Configuration written to deployments/contoso/landing-zone.yaml',
    'PS C:\work\azure-ai-landing-zone> ./scripts/Test-LandingZoneConfig.ps1 -Config contoso -SkipAzureChecks', '#   ...', '+Configuration checks passed (Azure checks skipped).')
$steps['pipeline-04a-wizard.svg'] = @('Create the deployment folder with the wizard', @(
    TermFrames $l4a @(7, 13, 17, 20) @('Start the wizard with a name for this landing zone. Enter keeps the default in brackets', 'It asks about the hub, the AI Gateway, monitoring, then each environment', 'It writes deployments/contoso/landing-zone.yaml, with your answers (IDs included)', 'Check the file. Must end with: Configuration checks passed') 5.5))

# 4b. Deployment folder from a template
$l4b = @('PS C:\work\azure-ai-landing-zone> ./scripts/New-LandingZoneConfig.ps1 -Name contoso -FromTemplate full',
    '+    OK  Created deployments/contoso/ with your own copies of the full template:', '    deployments/contoso/landing-zone.yaml   copied from config/landing-zone.example.yaml',
    '    deployments/contoso/landing-zone.env    copied from config/landing-zone.env.example')
$env4 = @('AILZ_TENANT_ID="00000000-0000-0000-0000-00000000000a"', 'AILZ_HUB_SUBSCRIPTION_ID="00000000-0000-0000-0000-000000000001"', 'AILZ_CORP_SUBSCRIPTION_ID="00000000-0000-0000-0000-000000000002"',
    'AILZ_OPERATOR_OBJECT_ID="00000000-0000-0000-0000-000000000003"', 'AILZ_ALERT_EMAIL="ops@contoso.com"', 'AILZ_JUMPBOX_PASSWORD="••••••••••••••"')
$notepad = { param($title, $lines, $hi)
    $s = (Rect 0 0 $W $CapY '#ffffff' 'none' 0) + (Rect 0 0 $W 34 '#f3f3f3' 'none' 0) + (Txt 16 22 $title 13 '#201f1e') + (Txt 16 56 'File   Edit   View' 13 '#323130')
    $y = 92; foreach ($l in $lines) { $s += Txt 16 $y $l 14 '#201f1e' 400 'start' -Mono; $y += 24 }
    $s + $hi }
$l4c = @('PS C:\work\azure-ai-landing-zone> az account show --query tenantId -o tsv', '00000000-0000-0000-0000-00000000000a',
    'PS C:\work\azure-ai-landing-zone> az account list --query "[].{name:name, id:id}" -o table', 'Name              Id', '----------------  ------------------------------------',
    'Connectivity      00000000-0000-0000-0000-000000000001', 'Landing zone      00000000-0000-0000-0000-000000000002', 'PS C:\work\azure-ai-landing-zone> az ad signed-in-user show --query id -o tsv', '00000000-0000-0000-0000-000000000003')
$steps['pipeline-04b-template.svg'] = @('Create the deployment folder from a template', @(
    @(TermFrames $l4b @(4) @('Copy a template into your new folder deployments/contoso/') 5) +
    @(@{ secs = 6; caption = 'Edit landing-zone.yaml: the regions, address ranges, models... (each setting is explained in the file)'
            body = & $notepad 'landing-zone.yaml - Notepad' @('workload: ctso', 'hub:', '  mode: new', '  new:', '    region: eastus2', '    addressSpace: 10.0.0.0/22', 'aiGateway:', '  placement: hub', 'environments:', '  dev:', '    region: eastus2', '  prod:', '    region: eastus2') ((Hi 16 76 200 20) + (Hi 16 172 200 20)) }) +
    @(TermFrames $l4c @(9) @('Find your IDs: the tenant, the subscriptions, and your own object ID') 6) +
    @(@{ secs = 6; caption = 'Fill them in landing-zone.env, between the quotes. Save'
            body = & $notepad 'landing-zone.env - Notepad' $env4 (Hi 12 74 560 144) }) +
    @(TermFrames @('PS C:\work\azure-ai-landing-zone> ./scripts/Test-LandingZoneConfig.ps1 -Config contoso -SkipAzureChecks', '#   ...', '+Configuration checks passed (Azure checks skipped).') @(3) @('Check the files. Must end with: Configuration checks passed') 5)))

# 3. Azure DevOps organization
$steps['pipeline-05-organization.svg'] = @('Create an Azure DevOps organization connected to your Microsoft Entra directory', @(
    @{ secs = 5; caption = 'Open aex.dev.azure.com/me and sign in with the account you use for Azure'
        body = (Browser 'aex.dev.azure.com/me' 'none') + (Txt 550 190 'Azure DevOps' 34 '#0078d4' 600 'middle') + (Txt 550 230 'Plan smarter, collaborate better, and ship faster.' 16 '#323130' 400 'middle') +
            (Btn 470 270 160 'Sign in') + (Hi 470 270 160 32) }
    @{ secs = 6; caption = 'Name the organization, choose where to host it, Continue'
        body = (Browser 'aex.dev.azure.com/me' 'none') + (Txt 300 140 'Get started with Azure DevOps' 24 '#201f1e' 600) +
            (Input 300 190 500 'Name your Azure DevOps organization' 'dev.azure.com/ contoso') + (Input 300 270 500 "We'll host your projects in" 'Central US ▾') +
            (Hi 295 175 510 140) + (Btn 300 350 120 'Continue') }
    @{ secs = 5; caption = "Skip the project, or name it ai-landing-zone. Open Organization settings, bottom left"
        body = (Browser 'dev.azure.com/contoso' 'adoorg' $null 'contoso') + (Txt 60 140 'Create a project to get started' 22 '#201f1e' 600) +
            (Txt 60 175 'Skip this: the setup creates it. If you can''t skip it, name it ai-landing-zone (Private).' 14 '#605e5c') + (Txt 20 ($CapY - 20) '⚙ Organization settings' 14 '#201f1e' 600) + (Hi 14 ($CapY - 40) 200 28) }
    @{ secs = 6; caption = 'Microsoft Entra must show your company directory. If not: Connect directory'
        body = (Browser 'dev.azure.com/contoso/_settings/organizationAad' 'adoorg' 'Microsoft Entra' 'contoso / Settings / Microsoft Entra') + (Txt 260 130 'Microsoft Entra' 22 '#201f1e' 600) +
            (Txt 260 175 'contoso is connected to the Contoso directory (contoso.onmicrosoft.com).' 15) + (Btn 260 200 180 'Disconnect directory' 'secondary') + (Hi 255 155 560 30) }
))

# 4. Hosted agents
$steps['pipeline-06-agents.svg'] = @('Make sure the organization can run pipeline jobs', @(
    @{ secs = 6; caption = 'Organization settings › Parallel jobs. Microsoft-hosted 0 means runs would wait'
        body = (Browser 'dev.azure.com/contoso/_settings/buildqueue' 'adoorg' 'Parallel jobs' 'contoso / Settings / Parallel jobs') + (Txt 260 130 'Parallel jobs' 22 '#201f1e' 600) +
            (Txt 260 175 'Private projects' 16 '#201f1e' 600) + (Txt 260 210 'Microsoft-hosted' 14 '#201f1e' 600) + (Txt 460 210 'Free parallel jobs: 0' 14) + (Txt 660 210 'Paid parallel jobs: 0' 14) + (Btn 880 192 90 'Change' 'secondary') +
            (Hi 455 192 360 26) + (Txt 260 250 'Self-hosted' 14 '#201f1e' 600) + (Txt 460 250 'Free parallel jobs: 1' 14) }
    @{ secs = 6; caption = 'Free: request the grant at aka.ms/azpipelines-parallelism-request (reply by email in a few business days)'
        body = (Browser 'aka.ms/azpipelines-parallelism-request' 'none') + (Txt 200 130 'Azure DevOps Parallelism Request' 22 '#201f1e' 600) +
            (Input 200 170 500 'Name' 'Your name') + (Input 200 240 500 'Email' 'you@contoso.com') + (Input 200 310 500 'Azure DevOps organization name' 'contoso') +
            (Radio 200 395 'Private project' $true) + (Hi 195 155 510 255) + (Btn 200 430 100 'Submit') }
    @{ secs = 6; caption = 'Or right away: Change › Paid parallel jobs 1 › Save (needs Billing set up first)'
        body = (Browser 'dev.azure.com/contoso/_settings/billing' 'adoorg' 'Billing' 'contoso / Settings / Billing') + (Txt 260 130 'Billing' 22 '#201f1e' 600) +
            (Txt 260 175 'Microsoft-hosted CI/CD' 15 '#201f1e' 600) + (Input 260 200 160 'Paid parallel jobs' '1') + (Hi 255 185 170 60) + (Btn 260 290 90 'Save') }
))

# 7. Pipeline identity
$l5 = @("PS C:\work\azure-ai-landing-zone> `$app = az ad app create --display-name ailz-pipeline --query appId -o tsv; az ad sp create --id `$app --query id -o tsv",
    '11111111-2222-3333-4444-555555555555', 'PS C:\work\azure-ai-landing-zone> $app', '00000000-1111-2222-3333-444444444444')
$steps['pipeline-07-identity.svg'] = @("Create the pipeline's identity", @(
    TermFrames $l5 @(2, 4) @("Create the pipeline's app registration and its service principal", "`$app holds its application (client) ID. Keep this window open: Step 9 uses it") 6))

# 6. GitHub token
$steps['pipeline-08-token.svg'] = @('Create a GitHub token for the setup', @(
    @{ secs = 5; caption = 'github.com › your picture › Settings › Developer settings › Personal access tokens › Tokens (classic)'
        body = (Browser 'github.com/settings/tokens' 'github') + (Txt 40 130 'Personal access tokens (classic)' 20 '#1f2328' 600) +
            (Btn ($W - 260) 110 220 'Generate new token ▾' 'secondary') + (Rect ($W - 260) 146 220 60 '#ffffff' '#d0d7de' 6) + (Txt ($W - 248) 168 'Generate new token' 13) +
            (Txt ($W - 248) 194 'Generate new token (classic)' 13 '#1f2328' 600) + (Hi ($W - 256) 178 212 24) }
    @{ secs = 7; caption = 'Note: ailz pipelines. Expiration: 30 days. Tick repo and admin:repo_hook. Generate token'
        body = (Browser 'github.com/settings/tokens/new' 'github') + (Txt 40 130 'New personal access token (classic)' 20 '#1f2328' 600) +
            (Input 40 165 400 'Note' 'ailz pipelines') + (Input 40 240 200 'Expiration' '30 days ▾') + (Txt 40 320 'Select scopes' 14 '#1f2328' 600) +
            (Check 40 350 'repo   Full control of private repositories' $true) + (Check 40 380 'workflow' $false) + (Check 40 410 'admin:repo_hook   Full control of repository hooks' $true) +
            (Hi 35 333 420 87) + (Btn 40 450 150 'Generate token' 'green') }
    @{ secs = 5; caption = 'Copy the token now: GitHub shows it only once'
        body = (Browser 'github.com/settings/tokens' 'github') + (Txt 40 130 'Make sure to copy your personal access token now.' 16 '#1f2328' 600) +
            (Rect 40 150 600 40 '#dafbe1' '#4ac26b' 6) + (Txt 56 176 'ghp_••••••••••••••••••••••••••••••••••••' 14 '#1f2328' 400 'start' -Mono) + (Txt 610 176 '⧉' 18 '#1f2328') + (Hi 600 155 32 30) }
    @{ secs = 5; caption = 'In PowerShell: paste it when asked (it shows as stars)'
        body = (Terminal @("PS C:\work\azure-ai-landing-zone> `$gh = Read-Host -AsSecureString 'GitHub token'", 'GitHub token: ****************************************', 'PS C:\work\azure-ai-landing-zone>') 3) }
))

# 7. The setup script
$l7 = @('PS C:\work\azure-ai-landing-zone> ./scripts/optional/Initialize-AzureDevOps.ps1 -Config contoso `',
    '>>   -OrganizationUrl https://dev.azure.com/contoso -GitHubRepository contoso/azure-ai-landing-zone -PipelineClientId $app -GitHubToken $gh -GrantAccess',
    '==> Deployment contoso', '+    OK  Workload ctso; environments: dev, prod', '==> Project ai-landing-zone', '+    OK  Project ID 1b2c3d4e-0000-0000-0000-000000000000',
    '==> Service connection sc-ailz (workload identity federation, no secret)', "+    OK  Federated credential on the pipeline's app (subject /eid1/c/pub/t/...)",
    "==> The pipeline's access to the subscriptions", '+    OK  00000000-0000-0000-0000-000000000001 : Owner (granted now)', '+    OK  00000000-0000-0000-0000-000000000002 : Owner (granted now)',
    '==> Environments and approvals', '+    OK  ailz-shared (approval by you@contoso.com)', '+    OK  dev (no approval)', '+    OK  prod (approval by you@contoso.com)', '+    OK  ailz-teardown (approval by you@contoso.com)',
    '==> Variable group ailz-contoso', '+    OK  8 values (AILZ_JUMPBOX_PASSWORD is secret)',
    '==> Pipelines', '+    OK  ailz-deploy (id 12): pipelines/azure-pipelines.yml', '+    OK  ailz-teardown (id 13): pipelines/teardown.yml', '+    OK  ailz-pull-request (id 14): pipelines/pull-request.yml',
    '+Azure DevOps is ready: https://dev.azure.com/contoso/ai-landing-zone')
$steps['pipeline-09-setup.svg'] = @('Run the setup script', @(
    TermFrames $l7 @(2, 11, 18, 23) @('Run the setup with your deployment name, organization URL, repository, $app and $gh', 'It creates the project and the sign-in, and gives the pipeline Owner on your subscriptions', 'Environments with approvals; the variable group (your landing-zone.env values, the jumpbox password)', 'The three pipelines. Must end with: Azure DevOps is ready')))

# 8. Check Azure DevOps
$steps['pipeline-10-check.svg'] = @('Check what the setup created in Azure DevOps', @(
    @{ secs = 5; caption = 'dev.azure.com/<organization>/ai-landing-zone › Pipelines: three pipelines'
        body = (Browser 'dev.azure.com/contoso/ai-landing-zone/_build' 'ado' 'Pipelines' 'contoso / ai-landing-zone / Pipelines') + (Txt 230 130 'Pipelines' 22 '#201f1e' 600) +
            (Txt 230 175 'ailz-deploy' 15 '#0078d4' 600) + (Txt 230 215 'ailz-teardown' 15 '#0078d4' 600) + (Txt 230 255 'ailz-pull-request' 15 '#0078d4' 600) +
            (Txt 700 175 'No runs yet' 13 '#605e5c') + (Txt 700 215 'No runs yet' 13 '#605e5c') + (Txt 700 255 'No runs yet' 13 '#605e5c') + (Hi 225 155 400 110) }
    @{ secs = 5; caption = 'Pipelines › Environments: where the approvals are'
        body = (Browser 'dev.azure.com/contoso/ai-landing-zone/_environments' 'ado' 'Environments' 'contoso / ai-landing-zone / Environments') + (Txt 230 130 'Environments' 22 '#201f1e' 600) +
            (Txt 230 175 'ailz-shared' 15) + (Txt 230 210 'dev' 15) + (Txt 230 245 'prod' 15) + (Txt 230 280 'ailz-teardown' 15) +
            (Txt 600 175 'Approval' 13 '#605e5c') + (Txt 600 210 '-' 13 '#605e5c') + (Txt 600 245 'Approval' 13 '#605e5c') + (Txt 600 280 'Approval' 13 '#605e5c') + (Hi 225 155 450 135) }
    @{ secs = 5; caption = 'Pipelines › Library: the variable group with your landing-zone.env values'
        body = (Browser 'dev.azure.com/contoso/ai-landing-zone/_library' 'ado' 'Library' 'contoso / ai-landing-zone / Library') + (Txt 230 130 'Library' 22 '#201f1e' 600) +
            (Txt 230 165 'Variable groups' 14 '#0078d4' 600) + (Txt 230 205 'ailz-contoso' 15 '#201f1e' 600) + (Txt 230 228 'Values of deployments/contoso/landing-zone.env' 13 '#605e5c') + (Hi 225 185 420 52) }
))

# 9. Commit the landing zone file
$l9 = @('PS C:\work\azure-ai-landing-zone> git add -f deployments/contoso/landing-zone.yaml', 'PS C:\work\azure-ai-landing-zone> git commit -m "Landing zone contoso"',
    '[main 1a2b3c4] Landing zone contoso', ' 1 file changed, 241 insertions(+)', ' create mode 100644 deployments/contoso/landing-zone.yaml',
    'PS C:\work\azure-ai-landing-zone> git push', 'To https://github.com/contoso/azure-ai-landing-zone.git', '   9f8e7d6..1a2b3c4  main -> main')
$steps['pipeline-11-commit.svg'] = @('Put the landing zone file in your repository', @(
    @(TermFrames $l9 @(1, 5, 8) @('Add the landing-zone.yaml on purpose (-f): the deployments folder is ignored otherwise', 'Commit it: 1 file changed. Never the landing-zone.env', 'Push it to your private copy')) +
    @(@{ secs = 5; caption = 'On GitHub: deployments/contoso has the landing-zone.yaml, and no .env'
            body = (Browser 'github.com/contoso/azure-ai-landing-zone/tree/main/deployments/contoso' 'github') + (Txt 40 130 'azure-ai-landing-zone / deployments / contoso' 18 '#1f2328' 600) +
                (Rect 40 150 700 44 '#f6f8fa' '#d0d7de' 6) + (Txt 56 177 'Landing zone contoso' 14 '#59636e') + (Rect 40 194 700 40 '#ffffff' '#d0d7de' 0) + (Txt 56 219 'landing-zone.yaml' 14 '#1f2328') + (Hi 40 194 700 40) })
))

# 10. First run: preview only
$form = {
    param($preview)
    (Rect 600 86 500 494 '#ffffff' '#c8c6c4' 0) + (Txt 620 118 'Run pipeline' 20 '#201f1e' 600) + (Txt 620 140 'Select parameters below and manually run the pipeline' 12 '#605e5c') +
    (Input 620 165 200 'Branch/tag' 'main ▾') + (Input 840 165 220 'Deployment (its folder in deployments/)' 'contoso') +
    (Txt 620 245 'Environments to deploy, in order' 13 '#323130' 600) + (Rect 620 253 200 48 '#ffffff' '#8a8886' 3) + (Txt 630 273 '- dev' 13 '#201f1e' 400 'start' -Mono) + (Txt 630 292 '- prod' 13 '#201f1e' 400 'start' -Mono) +
    (Check 620 330 'Stop after the preview (what-if); deploy nothing' $preview) +
    (Input 620 350 440 'When a region has no capacity ...' 'Stop and report the alternative ▾') +
    (Check 620 425 'Run the smoke tests after each environment' $true) + (Check 620 452 'Deploy and test the Foundry hosted agent' $false) + (Check 620 479 'Deploy and test the Container App agent' $false) +
    (Txt 620 508 'Azure service connection: sc-ailz   Agent pool: Azure Pipelines' 12 '#605e5c') + (Btn 990 530 80 'Run')
}
$runPage = {
    param($stages, $extra)
    (Browser 'dev.azure.com/contoso/ai-landing-zone/_build/results?buildId=21' 'ado' 'Pipelines' 'contoso / ai-landing-zone / Pipelines / ailz-deploy') +
    (Txt 230 125 '#20261215.1  Landing zone contoso' 20 '#201f1e' 600) + (Txt 230 148 'Manually run by you   main   Summary   Tests   Extensions' 13 '#605e5c') + (Stages 175 $stages) + $extra
}
$listPage = (Browser 'dev.azure.com/contoso/ai-landing-zone/_build?definitionId=12' 'ado' 'Pipelines' 'contoso / ai-landing-zone / Pipelines / ailz-deploy') +
    (Txt 230 130 'ailz-deploy' 22 '#201f1e' 600) + (Txt 230 170 'Runs   Branches   Analytics' 14 '#605e5c') + (Btn ($W - 160) 108 130 'Run pipeline')
$steps['pipeline-12-preview.svg'] = @('First run: preview only', @(
    @{ secs = 4; caption = 'Pipelines › ailz-deploy › Run pipeline (top right)'; body = $listPage + (Hi ($W - 160) 108 130 32) }
    @{ secs = 7; caption = 'Deployment: your folder name. Environments: one per line. Tick Stop after the preview. Run'
        body = $listPage + (& $form $true) + (Hi 835 150 230 55) + (Hi 615 240 210 66) + (Hi 615 314 400 22) + (Hi 990 530 80 32) }
    @{ secs = 5; caption = 'Each box is a stage. They run one after the other; click one to read its log'
        body = & $runPage @(@('Validate', 'ok'), @('Prerequisites', 'ok'), @('Pre-check', 'run'), @('Preview', 'idle')) '' }
    @{ secs = 7; caption = 'All green. The what-if is on the Extensions tab: what would be created or changed'
        body = & $runPage @(@('Validate', 'ok'), @('Prerequisites', 'ok'), @('Pre-check', 'ok'), @('Preview', 'ok')) ((Hi 497 133 68 22) +
            (Rect 230 260 840 200 '#faf9f8' '#e1dfdd' 4) + (Txt 245 285 'What-if of contoso' 15 '#201f1e' 600) +
            (Txt 245 312 '==> Layer monitoring (ctso-monitoring)' 13 '#201f1e' 400 'start' -Mono) + (Txt 245 334 '  + Microsoft.OperationalInsights/workspaces  log-ctso-eus2' 13 '#107c10' 400 'start' -Mono) +
            (Txt 245 356 '  + Microsoft.Insights/components  appi-ctso-gateway-eus2' 13 '#107c10' 400 'start' -Mono) +
            (Txt 245 386 "!! Layer monitoring isn't deployed yet, so the layers after it can't be previewed" 13 '#8a6d00' 400 'start' -Mono) +
            (Txt 245 416 'What-if complete. Nothing was changed.' 13 '#107c10' 600 'start' -Mono)) }
))

# 11. Deploy and approve
$steps['pipeline-13-deploy.svg'] = @('Deploy: run again and approve', @(
    @{ secs = 6; caption = 'Run pipeline again, this time with Stop after the preview NOT ticked'; body = $listPage + (& $form $false) + (Hi 615 314 400 22) + (Hi 990 530 80 32) }
    @{ secs = 6; caption = 'The run stops before Shared layers and asks for approval: click Review'
        body = & $runPage @(@('Validate', 'ok'), @('Prerequisites', 'ok'), @('Pre-check', 'ok'), @('Preview', 'ok'), @('Shared layers', 'wait'), @('dev', 'idle'), @('prod', 'idle')) (
            (Rect 230 345 840 44 '#fff4ce' '#c19c00' 4) + (Txt 245 372 '1 approval needs your review before this run can continue to Shared layers' 14) + (Btn 970 351 90 'Review' 'secondary') + (Hi 970 351 90 32)) }
    @{ secs = 6; caption = 'Read the what-if first (Extensions tab), then Approve'
        body = & $runPage @(@('Validate', 'ok'), @('Prerequisites', 'ok'), @('Pre-check', 'ok'), @('Preview', 'ok'), @('Shared layers', 'wait'), @('dev', 'idle'), @('prod', 'idle')) (
            (Rect 600 86 500 494 '#ffffff' '#c8c6c4' 0) + (Txt 620 118 'Review' 20 '#201f1e' 600) + (Txt 620 150 'ailz-shared' 15 '#201f1e' 600) +
            (Txt 620 175 'Read the what-if of the Preview stage before approving.' 13 '#605e5c') + (Input 620 200 460 'Comment' 'Checked the what-if') + (Btn 620 270 100 'Approve') + (Btn 730 270 100 'Reject' 'secondary') + (Hi 620 270 100 32)) }
    @{ secs = 6; caption = 'Shared layers, then dev: deploy, smoke tests. Then prod waits for approval: Review › Approve'
        body = & $runPage @(@('Validate', 'ok'), @('Prerequisites', 'ok'), @('Pre-check', 'ok'), @('Preview', 'ok'), @('Shared layers', 'ok'), @('dev', 'ok'), @('prod', 'wait')) (
            (Rect 230 345 840 44 '#fff4ce' '#c19c00' 4) + (Txt 245 372 '1 approval needs your review before this run can continue to prod' 14) + (Btn 970 351 90 'Review' 'secondary') + (Hi 970 351 90 32)) }
    @{ secs = 5; caption = 'Every stage green: the landing zone is deployed and tested'
        body = & $runPage @(@('Validate', 'ok'), @('Prerequisites', 'ok'), @('Pre-check', 'ok'), @('Preview', 'ok'), @('Shared layers', 'ok'), @('dev', 'ok'), @('prod', 'ok')) '' }
))

# 12. Results
$steps['pipeline-14-results.svg'] = @('Find the reports of a run', @(
    @{ secs = 6; caption = 'Summary tab › Related: published. Each artifact downloads as a zip'
        body = & $runPage @(@('Validate', 'ok'), @('Prerequisites', 'ok'), @('Pre-check', 'ok'), @('Preview', 'ok'), @('Shared layers', 'ok'), @('dev', 'ok'), @('prod', 'ok')) (
            (Rect 230 345 840 200 '#ffffff' '#c8c6c4' 4) + (Txt 245 372 'Published artifacts' 15 '#201f1e' 600) +
            (Txt 245 402 'deployment' 14 '#0078d4') + (Txt 245 428 'what-if-1' 14 '#0078d4') + (Txt 245 454 'smoke-report-dev-1' 14 '#0078d4') + (Txt 245 480 'smoke-report-prod-1' 14 '#0078d4') +
            (Txt 560 454 'Markdown, HTML, PDF, JUnit' 13 '#605e5c') + (Hi 240 437 520 50)) }
    @{ secs = 6; caption = 'Tests tab: every smoke test, passed or failed, per environment'
        body = & $runPage @(@('Validate', 'ok'), @('Prerequisites', 'ok'), @('Pre-check', 'ok'), @('Preview', 'ok'), @('Shared layers', 'ok'), @('dev', 'ok'), @('prod', 'ok')) (
            (Hi 458 133 36 22) + (Rect 230 345 840 150 '#ffffff' '#c8c6c4' 4) + (Txt 245 375 'Smoke tests dev' 15 '#201f1e' 600) + (Txt 600 375 '17 passed   0 failed   2 other' 14 '#107c10') +
            (Txt 245 410 'Smoke tests prod' 15 '#201f1e' 600) + (Txt 600 410 '20 passed   0 failed   3 other' 14 '#107c10')) }
))

# 13. Delete
$tdList = (Browser 'dev.azure.com/contoso/ai-landing-zone/_build?definitionId=13' 'ado' 'Pipelines' 'contoso / ai-landing-zone / Pipelines / ailz-teardown') +
    (Txt 230 130 'ailz-teardown' 22 '#201f1e' 600) + (Btn ($W - 160) 108 130 'Run pipeline')
$tdRun = { param($a, $b, $extra) (Browser 'dev.azure.com/contoso/ai-landing-zone/_build/results?buildId=30' 'ado' 'Pipelines' 'contoso / ai-landing-zone / Pipelines / ailz-teardown') +
    (Txt 230 125 '#20261220.1  ailz-teardown' 20 '#201f1e' 600) + (Stages 175 @(@('Check', $a), @('Delete', $b))) + $extra }
$steps['pipeline-15-delete.svg'] = @('Delete with the ailz-teardown pipeline', @(
    @{ secs = 7; caption = 'Pipelines › ailz-teardown › Run pipeline. Choose what to delete and type the workload name'
        body = $tdList + (Rect 600 86 500 494 '#ffffff' '#c8c6c4' 0) + (Txt 620 118 'Run pipeline' 20 '#201f1e' 600) +
            (Input 620 160 440 'Deployment (its folder in deployments/)' 'contoso') + (Input 620 235 440 'What to delete' 'one environment ▾') +
            (Input 620 310 440 'The environment to delete, only when deleting one' 'dev') + (Input 620 385 440 'Type the workload name of the landing zone to delete' 'ctso') +
            (Hi 615 370 450 60) + (Btn 990 530 80 'Run') }
    @{ secs = 6; caption = 'Check lists what would be deleted (nothing is deleted there). Then Review › Approve'
        body = & $tdRun 'ok' 'wait' ((Rect 230 270 840 44 '#fff4ce' '#c19c00' 4) + (Txt 245 297 '1 approval needs your review before this run can continue to Delete' 14) + (Btn 970 276 90 'Review' 'secondary') + (Hi 970 276 90 32)) }
    @{ secs = 5; caption = 'Delete ends with: Removal complete.'
        body = & $tdRun 'ok' 'ok' ((Rect 230 270 840 60 '#0c0c0c' 'none' 4) + (Txt 245 306 'Removal complete.' 14 '#16c60c' 400 'start' -Mono)) }
))

foreach ($k in $steps.Keys) {
    if ($Only -and $k -notlike "*$Only*") { continue }
    Write-Simulation -File $k -Title $steps[$k][0] -Frames @($steps[$k][1] | ForEach-Object { $_ })
}
