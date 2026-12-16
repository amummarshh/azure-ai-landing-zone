<#
.SYNOPSIS
Stage 1, prerequisites. Checks your machine and every subscription named in the deployment's landing-zone.yaml, item by item:

  Tools          PowerShell 7, Azure CLI 2.75+, Bicep, the aigateway CLI extension, on-demand CLI extensions,
                 the powershell-yaml and Pester modules
  Configuration  the file loads and every ${env:...} value is set
  Sign-in        signed in to Azure, to the configured tenant; every subscription in the file is visible
  Providers      the resource providers the landing zone uses are registered in every subscription
  Hub feature    with a new hub, Microsoft.Network/AllowBringYourOwnPublicIpAddress is registered in its subscription
                 (some subscriptions refuse the firewall and Bastion public IPs without it)

For each missing item it says what is missing and asks whether to fix it for you ([y] yes / [n] no). At the end it
prints a report of every item: Ready, Fixed, Declined (with the command to do it yourself) or Action needed.
Safe to run any number of times. Run the pre-check next.

.PARAMETER Yes
Fix every missing item without asking (signing in still needs you).

.PARAMETER NonInteractive
Don't ask and don't change anything: only report. Pipelines are always non-interactive.

.PARAMETER ToolsOnly
Check (and with -Yes install) only the tools and modules, then stop. Each pipeline job runs this first.

.EXAMPLE
./scripts/Initialize-Prerequisites.ps1 -Config contoso
#>
param(
    [string]$Config = '',
    [switch]$Yes,
    [switch]$NonInteractive,
    [switch]$ToolsOnly
)

# Everything up to the PowerShell 7 check also runs in Windows PowerShell 5.1, so a customer who starts the script
# there is offered PowerShell 7 instead of seeing an error. Keep this part free of PowerShell 7-only syntax.

$script:Report = New-Object System.Collections.Generic.List[object]
$script:ProviderList = 'Microsoft.ApiManagement', 'Microsoft.CognitiveServices', 'Microsoft.App', 'Microsoft.DocumentDB', 'Microsoft.Search',
    'Microsoft.Storage', 'Microsoft.KeyVault', 'Microsoft.ContainerRegistry', 'Microsoft.Network', 'Microsoft.Compute',
    'Microsoft.DevTestLab', 'Microsoft.OperationalInsights', 'Microsoft.Insights', 'Microsoft.Monitor', 'Microsoft.AlertsManagement',
    'Microsoft.ManagedIdentity', 'Microsoft.Consumption', 'Microsoft.Portal'

function Write-Section([string]$Title) { Write-Host ''; Write-Host "==> $Title" -ForegroundColor Cyan }

function Add-Result([string]$Item, [string]$Status, [string]$Detail) {
    # Status: Ready (was already fine), Fixed (fixed now), Declined (you said no), Action needed, Failed.
    $script:Report.Add([pscustomobject]@{ Item = $Item; Status = $Status; Detail = $Detail })
    $mark = 'XX'; $color = 'Red'
    if ($Status -eq 'Ready' -or $Status -eq 'Fixed') { $mark = 'OK'; $color = 'Green' }
    elseif ($Status -eq 'Declined') { $mark = '!!'; $color = 'Yellow' }
    Write-Host "    $mark  ${Item}: $Detail" -ForegroundColor $color
}

function Test-CanAsk {
    if ($NonInteractive -or $env:TF_BUILD -or $env:GITHUB_ACTIONS -or $env:CI) { return $false }
    return [Environment]::UserInteractive -and -not [Console]::IsInputRedirected
}

function Confirm-Fix([string]$Question) {
    # 'yes', 'no', or 'cannot' (nobody to ask: pipeline or -NonInteractive). -Yes answers yes.
    if ($NonInteractive) { return 'cannot' }
    if ($Yes) { Write-Host "        $Question yes (-Yes)"; return 'yes' }
    if (-not (Test-CanAsk)) { return 'cannot' }
    while ($true) {
        $a = Read-Host "        $Question [y] yes / [n] no"
        if ($a -match '^\s*y(es)?\s*$') { return 'yes' }
        if ($a -match '^\s*n(o)?\s*$') { return 'no' }
    }
}

function Invoke-Fix {
    <#
    One missing item: say what's missing, ask, fix, then check that it worked.
    $Fix does the work (its output is shown). $Verify returns a description when the item is now fine, else $null.
    Returns $true when the item is fine afterwards.
    #>
    param([string]$Item, [string]$Problem, [string]$Question, [scriptblock]$Fix, [scriptblock]$Verify, [string]$Manual)
    Write-Host "    ..  ${Item}: $Problem" -ForegroundColor Yellow
    $answer = Confirm-Fix $Question
    if ($answer -ne 'yes') {
        $status = 'Action needed'; if ($answer -eq 'no') { $status = 'Declined' }
        Add-Result $Item $status "$Problem. To do it yourself: $Manual"
        return $false
    }
    $err = $null
    try { & $Fix } catch { $err = $_.Exception.Message }
    $done = $null
    try { $done = & $Verify } catch { $done = $null }
    if ($done) { Add-Result $Item 'Fixed' $done; return $true }
    $why = ''; if ($err) { $why = ": $(($err -split "`n")[0])" }
    Add-Result $Item 'Failed' "the fix didn't work$why. To do it yourself: $Manual"
    return $false
}

function Update-SessionPath {
    # Programs just installed by winget are on the PATH of new terminals, not of this one.
    if ($env:OS -eq 'Windows_NT') {
        $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
    }
}

function Get-PackageManager {
    if (Get-Command winget -ErrorAction SilentlyContinue) { return 'winget' }
    # winget lives in WindowsApps, which some shells leave off the PATH.
    if ($env:LOCALAPPDATA) {
        $apps = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'
        if (Test-Path (Join-Path $apps 'winget.exe')) { $env:Path = "$env:Path;$apps"; return 'winget' }
    }
    if (Get-Command brew -ErrorAction SilentlyContinue) { return 'brew' }
    return $null
}

function Show-Report {
    Write-Section 'Report'
    $script:Report | Format-Table @{ n = 'Item'; e = { $_.Item } }, @{ n = 'Status'; e = { $_.Status } }, @{ n = 'Detail'; e = { $_.Detail } } -Wrap | Out-Host
    $open = @($script:Report | Where-Object { $_.Status -ne 'Ready' -and $_.Status -ne 'Fixed' })
    $fixed = @($script:Report | Where-Object { $_.Status -eq 'Fixed' }).Count
    if (-not $open.Count) {
        $note = ''; if ($fixed) { $note = " ($fixed fixed now)" }
        if ($ToolsOnly) { Write-Host "All $($script:Report.Count) tools are ready$note." -ForegroundColor Green; exit 0 }
        Write-Host "All $($script:Report.Count) prerequisites are met$note. Next: ./scripts/Test-LandingZoneConfig.ps1 -Config $(if ($Config) { Get-DeploymentLabel $Config } else { '<name>' })" -ForegroundColor Green
        exit 0
    }
    Write-Host "$($open.Count) of $($script:Report.Count) prerequisites still need your action:" -ForegroundColor Red
    foreach ($o in $open) { Write-Host "  - $($o.Item): $($o.Detail)" -ForegroundColor Red }
    Write-Host 'Do these, then run this script again.' -ForegroundColor Red
    exit 1
}

# ---- 1. PowerShell 7 -----------------------------------------------------------------------------------------------
Write-Section 'Tools'
if ($PSVersionTable.PSVersion.Major -lt 7) {
    $pm = Get-PackageManager
    $manual = 'install PowerShell 7 (https://aka.ms/powershell), open a new terminal, run pwsh, then this script again'
    if ($pm -eq 'winget') { $manual = 'winget install --id Microsoft.PowerShell -e --source winget; then open a new terminal, run pwsh, and this script again' }
    $installed = $false
    if ($pm) {
        $installed = Invoke-Fix -Item 'PowerShell 7' -Problem "this is PowerShell $($PSVersionTable.PSVersion); the landing zone scripts need 7 or later" `
            -Question 'Install PowerShell 7 for you?' -Manual $manual -Fix {
                if ($pm -eq 'winget') { & winget install --id Microsoft.PowerShell -e --source winget --accept-package-agreements --accept-source-agreements | Out-Host }
                else { & brew install --cask powershell | Out-Host }
                Update-SessionPath
            } -Verify { if (Get-Command pwsh -ErrorAction SilentlyContinue) { 'installed' } }
    } else {
        Add-Result 'PowerShell 7' 'Action needed' "this is PowerShell $($PSVersionTable.PSVersion); the landing zone scripts need 7 or later. To do it yourself: $manual"
    }
    # The other checks need PowerShell 7 itself, so stop here.
    if ($installed) { Write-Host ''; Write-Host 'PowerShell 7 is installed. Open a new terminal, run pwsh, and run this script again for the other prerequisites.' -ForegroundColor Green }
    Show-Report
}
Add-Result 'PowerShell 7' 'Ready' "PowerShell $($PSVersionTable.PSVersion)"

. "$PSScriptRoot/common.ps1"
. "$PSScriptRoot/lib/Config.ps1"
$ErrorActionPreference = 'Continue'   # this script reports problems item by item instead of stopping at the first

function Get-AzVersion {
    if (-not (Get-Command az -ErrorAction SilentlyContinue)) { return $null }
    $v = & az version --only-show-errors -o json 2>$null | ConvertFrom-Json -ErrorAction SilentlyContinue
    if ($v) { return [version]$v.'azure-cli' }
    return $null
}

# ---- 2. Azure CLI --------------------------------------------------------------------------------------------------
$pm = Get-PackageManager
$azManual = 'install the Azure CLI: https://aka.ms/installazurecli'
if ($pm -eq 'winget') { $azManual = 'winget install --id Microsoft.AzureCLI -e --source winget' } elseif ($pm -eq 'brew') { $azManual = 'brew install azure-cli' }
$azOk = $false
if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    if ($pm) {
        $azOk = Invoke-Fix -Item 'Azure CLI' -Problem 'not installed' -Question 'Install the Azure CLI for you?' -Manual $azManual -Fix {
            if ($pm -eq 'winget') { & winget install --id Microsoft.AzureCLI -e --source winget --accept-package-agreements --accept-source-agreements | Out-Host }
            else { & brew install azure-cli | Out-Host }
            Update-SessionPath
        } -Verify { $v = Get-AzVersion; if ($v) { "Azure CLI $v installed" } }
    } else { Add-Result 'Azure CLI' 'Action needed' "not installed. To do it yourself: $azManual" }
} else { $azOk = $true }

if ($azOk) {
    $v = Get-AzVersion
    if ($v -and $v -lt [version]'2.75.0') {
        $azOk = Invoke-Fix -Item 'Azure CLI version' -Problem "version $v is older than 2.75 (the aigateway extension needs 2.75)" -Question 'Upgrade the Azure CLI for you?' -Manual 'az upgrade' `
            -Fix { & az upgrade --yes --all --only-show-errors | Out-Host } `
            -Verify { $n = Get-AzVersion; if ($n -and $n -ge [version]'2.75.0') { "Azure CLI $n" } }
    } elseif ($v) { Add-Result 'Azure CLI' 'Ready' "Azure CLI $v" }
}

# ---- 3. Bicep and Azure CLI extensions -----------------------------------------------------------------------------
if ($azOk) {
    $bicep = { $b = & az bicep version --only-show-errors 2>$null; if ($LASTEXITCODE -eq 0 -and $b) { (@($b) -join ' ').Trim() } }
    $now = & $bicep
    if ($now) { Add-Result 'Bicep' 'Ready' $now }
    else {
        Invoke-Fix -Item 'Bicep' -Problem 'not installed' -Question 'Install Bicep for you?' -Manual 'az bicep install' `
            -Fix { & az bicep install --only-show-errors | Out-Host } -Verify $bicep | Out-Null
    }

    # aigateway is a preview extension that isn't in the Azure CLI extension index (az extension add --name fails).
    # Microsoft's installer (Azure/ai-gateway on GitHub) downloads a pinned wheel, checks its SHA-256 and installs it.
    $ext = { $e = & az extension show --name aigateway --query version -o tsv --only-show-errors 2>$null; if ($LASTEXITCODE -eq 0 -and $e) { "aigateway $e" } }
    $installerUrl = 'https://aka.ms/aigateway-cli-install-ps'
    $now = & $ext
    if ($now) { Add-Result 'Azure CLI extension' 'Ready' $now }
    else {
        Invoke-Fix -Item 'Azure CLI extension' -Problem "aigateway is not installed (the scripts use it for the AI Gateway; it's a preview extension, installed with Microsoft's installer $installerUrl)" `
            -Question 'Download and run the installer for you?' -Manual "irm $installerUrl | iex" -Fix {
                $tmp = Join-Path ([System.IO.Path]::GetTempPath()) "aigateway-install-$([guid]::NewGuid().ToString('N')).ps1"
                try {
                    Invoke-WebRequest -Uri $installerUrl -OutFile $tmp -UseBasicParsing -ErrorAction Stop
                    # A separate process, so the installer's settings don't touch this session.
                    & (Get-Process -Id $PID).Path -NoProfile -File $tmp | Out-Host
                } finally { Remove-Item $tmp -ErrorAction SilentlyContinue }
            } -Verify $ext | Out-Null
    }

    $dyn = { $d = & az config get extension.use_dynamic_install --query value -o tsv --only-show-errors 2>$null; if ($d -eq 'yes_without_prompt') { 'installed when a command needs them' } }
    $now = & $dyn
    if ($now) { Add-Result 'On-demand CLI extensions' 'Ready' $now }
    else {
        Invoke-Fix -Item 'On-demand CLI extensions' -Problem 'the Azure CLI asks before installing an extension a command needs (for example azure-devops for the optional DevOps bootstrap)' `
            -Question 'Let it install them without asking?' -Manual 'az config set extension.use_dynamic_install=yes_without_prompt extension.dynamic_install_allow_preview=true' `
            -Fix { & az config set extension.use_dynamic_install=yes_without_prompt extension.dynamic_install_allow_preview=true --only-show-errors | Out-Host } -Verify $dyn | Out-Null
    }
}

# ---- 4. PowerShell modules -----------------------------------------------------------------------------------------
foreach ($m in @(@{ n = 'powershell-yaml'; v = '0.4.0'; why = 'reads the configuration file' }, @{ n = 'Pester'; v = '5.5.0'; why = 'runs the smoke tests' })) {
    $has = { param($mod) $x = Get-Module -ListAvailable $mod.n | Where-Object { $_.Version -ge [version]$mod.v } | Sort-Object Version -Descending | Select-Object -First 1; if ($x) { "$($mod.n) $($x.Version)" } }
    $now = & $has $m
    if ($now) { Add-Result 'PowerShell module' 'Ready' $now; continue }
    $mod = $m
    Invoke-Fix -Item 'PowerShell module' -Problem "$($m.n) $($m.v) or later is not installed ($($m.why))" -Question "Install $($m.n) for you (current user only)?" `
        -Manual "Install-Module $($m.n) -MinimumVersion $($m.v) -Scope CurrentUser. Behind a proxy or without access to the PowerShell Gallery: Save-Module on another machine and copy it to your modules folder" `
        -Fix { Install-Module $mod.n -MinimumVersion $mod.v -Scope CurrentUser -Force -SkipPublisherCheck -AllowClobber -ErrorAction Stop } `
        -Verify { & $has $mod } | Out-Null
}
if ($ToolsOnly) { Show-Report }

# ---- 5. Configuration ----------------------------------------------------------------------------------------------
Write-Section 'Configuration'
$plan = $null
if (-not (Get-Module -ListAvailable powershell-yaml)) {
    Add-Result 'Configuration' 'Action needed' 'not read: it needs the powershell-yaml module (above)'
} else {
    try {
        $Config = Resolve-LandingZoneConfigPath $Config
        $plan = Get-LandingZonePlan -Path $Config
        $missingVars = @(Get-MissingEnvVars)
        if ($missingVars.Count) { Add-Result 'Configuration' 'Action needed' "these values are not set: $($missingVars -join ', '). Fill them in $(Get-EnvFilePath $Config)" }
        else { Add-Result 'Configuration' 'Ready' "$(Get-DeploymentLabel $Config) loaded; $(@($plan.environments).Count) environment(s): $(($plan.environments | ForEach-Object { $_.name }) -join ', ')" }
    } catch { Add-Result 'Configuration' 'Action needed' "$(($_.Exception.Message -split "`n")[0]) Create one with ./scripts/New-LandingZoneConfig.ps1 -Name <name>" }
}

# ---- 6. Sign-in ----------------------------------------------------------------------------------------------------
Write-Section 'Sign-in'
$signedIn = $false
if ($azOk) {
    $tenant = ''; if ($plan -and $plan.tenantId) { $tenant = "$($plan.tenantId)" }
    $account = { & az account show --query '{user:user.name, tenant:tenantId}' -o json --only-show-errors 2>$null | ConvertFrom-Json -ErrorAction SilentlyContinue }
    $acct = & $account
    $loginArgs = @('login'); if ($tenant) { $loginArgs += @('--tenant', $tenant) }
    $right = { $a = & $account; if ($a -and (-not $tenant -or $a.tenant -eq $tenant)) { "signed in as $($a.user) to tenant $($a.tenant)" } }
    if ($acct -and (-not $tenant -or $acct.tenant -eq $tenant)) { Add-Result 'Azure sign-in' 'Ready' (& $right); $signedIn = $true }
    else {
        $problem = 'not signed in to Azure'
        if ($acct) { $problem = "signed in to tenant $($acct.tenant), but the configuration uses $tenant" }
        if ($Yes -and -not (Test-CanAsk)) { Add-Result 'Azure sign-in' 'Action needed' "$problem. Signing in needs you: az $($loginArgs -join ' ')" }
        else {
            $signedIn = Invoke-Fix -Item 'Azure sign-in' -Problem $problem -Question "Sign in now (az $($loginArgs -join ' '); a browser opens)?" -Manual "az $($loginArgs -join ' ')" `
                -Fix { & az @loginArgs --only-show-errors -o none } -Verify $right
        }
    }
}

# ---- 7. Subscriptions and resource providers -----------------------------------------------------------------------
Write-Section 'Resource providers'
if ($signedIn -and $plan) {
    $subs = @(@($plan.hub.subscriptionId, $plan.gateway.subscriptionId, $plan.monitoring.subscriptionId) + @($plan.environments | ForEach-Object { $_.subscriptionId }) |
        Where-Object { $_ } | Select-Object -Unique)
    foreach ($s in $subs) {
        $name = & az account show --subscription $s --query name -o tsv --only-show-errors 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $name) {
            Add-Result "Subscription $s" 'Action needed' 'not visible to your account: ask for access (Owner, or Contributor plus Role Based Access Control Administrator), or fix the ID in the configuration'
            continue
        }
        $states = @{}
        foreach ($p in @(& az provider list --subscription $s --query '[].{n:namespace, s:registrationState}' -o json --only-show-errors 2>$null | ConvertFrom-Json)) { $states[$p.n] = $p.s }
        $missing = @($script:ProviderList | Where-Object { $states[$_] -ne 'Registered' })
        $item = "Providers in $name"
        if (-not $missing.Count) { Add-Result $item 'Ready' "all $($script:ProviderList.Count) registered"; continue }
        $sub = $s; $want = $missing; $script:registerErrors = @{}
        Invoke-Fix -Item $item -Problem "$($missing.Count) of $($script:ProviderList.Count) not registered: $($missing -join ', ')" `
            -Question 'Register them for you? (once per subscription; it changes nothing else)' `
            -Manual "az provider register -n <name> --subscription $s for each (needs Contributor or Owner: the */register/action permission)" -Fix {
                foreach ($ns in $want) {
                    $out = & az provider register -n $ns --subscription $sub --only-show-errors 2>&1
                    if ($LASTEXITCODE -ne 0) { $script:registerErrors[$ns] = (($out | Out-String).Trim() -split "`n")[0] }
                }
                # Registration runs in the background in Azure; wait for it (usually 1-5 minutes).
                $pending = @($want | Where-Object { -not $script:registerErrors.ContainsKey($_) })
                $started = Get-Date
                while ($pending.Count -and ((Get-Date) - $started).TotalMinutes -lt 15) {
                    Write-Host "        registering: $($pending -join ', ')"
                    Start-Sleep -Seconds 20
                    $pending = @($pending | Where-Object { (& az provider show -n $_ --subscription $sub --query registrationState -o tsv --only-show-errors 2>$null) -ne 'Registered' })
                }
            } -Verify {
                $left = @($want | Where-Object { (& az provider show -n $_ --subscription $sub --query registrationState -o tsv --only-show-errors 2>$null) -ne 'Registered' })
                if (-not $left.Count) { "registered $($want.Count): $($want -join ', ')" }
                else {
                    foreach ($ns in $left) {
                        $why = $script:registerErrors[$ns]
                        if ($why -match 'AuthorizationFailed|does not have authorization') { $why = 'you lack the */register/action permission: ask a subscription Owner or Contributor to register it' }
                        elseif ($why -match 'RequestDisallowedByPolicy') { $why = 'an Azure Policy blocks it: ask your platform team' }
                        elseif (-not $why) { $why = 'still registering after 15 minutes: run this script again later' }
                        Write-Host "        $ns : $why" -ForegroundColor Red
                    }
                    $null
                }
            } | Out-Null
    }
    # The new hub's public IPs (Azure Firewall, Bastion). Some subscriptions refuse them with
    # SubscriptionNotRegisteredForFeature until Microsoft.Network/AllowBringYourOwnPublicIpAddress is registered.
    $hubSub = $plan.hub.subscriptionId
    if ($plan.hub.mode -eq 'new' -and $hubSub -and $subs -contains $hubSub) {
        $feature = 'AllowBringYourOwnPublicIpAddress'
        $featureState = { & az feature show --namespace Microsoft.Network --name $feature --subscription $hubSub --query properties.state -o tsv --only-show-errors 2>$null }
        $hubName = & az account show --subscription $hubSub --query name -o tsv --only-show-errors 2>$null
        $item = "Public IP feature in $hubName"
        $state = & $featureState
        if ($state -eq 'Registered') { Add-Result $item 'Ready' "Microsoft.Network/$feature registered" }
        else {
            if (-not $state) { $state = 'NotRegistered' }
            Invoke-Fix -Item $item -Problem "Microsoft.Network/$feature is $state (the hub's firewall and Bastion public IPs need it)" `
                -Question 'Register it for you? (once per subscription; it changes nothing else)' `
                -Manual "az feature register --namespace Microsoft.Network --name $feature --subscription $hubSub, wait until az feature show reports Registered, then az provider register --namespace Microsoft.Network --subscription $hubSub" -Fix {
                    & az feature register --namespace Microsoft.Network --name $feature --subscription $hubSub --only-show-errors -o none
                    if ($LASTEXITCODE -ne 0) { throw 'az feature register failed (needs Contributor or Owner on the subscription)' }
                    # Registration runs in the background in Azure; wait for it, then apply it to the provider.
                    $started = Get-Date
                    while ((& $featureState) -ne 'Registered' -and ((Get-Date) - $started).TotalMinutes -lt 15) {
                        Write-Host "        registering Microsoft.Network/$feature"
                        Start-Sleep -Seconds 20
                    }
                    & az provider register --namespace Microsoft.Network --subscription $hubSub --only-show-errors -o none
                } -Verify {
                    $now = & $featureState
                    if ($now -eq 'Registered') { "registered Microsoft.Network/$feature" }
                    else {
                        Write-Host "        Microsoft.Network/$feature is $now after 15 minutes. Run this script again later; if it stays Pending, open an Azure support request" -ForegroundColor Red
                        $null
                    }
                } | Out-Null
        }
    }
} else {
    Add-Result 'Resource providers' 'Action needed' 'not checked: needs the configuration and an Azure sign-in (above)'
}

Show-Report
