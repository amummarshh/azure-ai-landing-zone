<#
.SYNOPSIS
Stage 1, prerequisites. Prepares your machine and every subscription named in config/landing-zone.yaml:
  - Tools: PowerShell 7, Azure CLI, Bicep, the aigateway CLI extension, the powershell-yaml and Pester modules
  - Sign-in: checks you are signed in to the configured tenant
  - Resource providers: registers everything the landing zone uses, in every subscription in the file
Safe to run any number of times. Run the pre-check next.

.EXAMPLE
./scripts/Initialize-Prerequisites.ps1 -Config config/landing-zone.yaml
#>
param(
    [string]$Config = "$PSScriptRoot/../config/landing-zone.yaml"
)
. "$PSScriptRoot/common.ps1"
. "$PSScriptRoot/lib/Config.ps1"

$failures = [System.Collections.Generic.List[string]]::new()

Write-Step 'Tools'
if ($PSVersionTable.PSVersion.Major -lt 7) { $failures.Add('PowerShell 7 or later is required: winget install Microsoft.PowerShell') } else { Write-Ok "PowerShell $($PSVersionTable.PSVersion)" }
$az = Invoke-AzCli version -AllowFailure
if (-not $az) { $failures.Add('Azure CLI is required: winget install Microsoft.AzureCLI') }
elseif ([version]$az.'azure-cli' -lt [version]'2.70.0') { $failures.Add("Azure CLI 2.70 or later is required (found $($az.'azure-cli')): az upgrade") }
else { Write-Ok "Azure CLI $($az.'azure-cli')" }
& az bicep version *> $null
if ($LASTEXITCODE -ne 0) { & az bicep install *> $null }
Write-Ok ((& az bicep version 2>$null) -join ' ')
foreach ($ext in 'aigateway') {
    if (-not (Invoke-AzCli extension show --name $ext -AllowFailure)) { & az extension add --name $ext --only-show-errors *> $null }
    Write-Ok "Azure CLI extension $ext"
}
& az config set extension.dynamic_install_allow_preview=true extension.use_dynamic_install=yes_without_prompt --only-show-errors *> $null
foreach ($m in @(@{ n = 'powershell-yaml'; v = '0.4.0' }, @{ n = 'Pester'; v = '5.5.0' })) {
    if (-not (Get-Module -ListAvailable $m.n | Where-Object { $_.Version -ge [version]$m.v })) {
        Install-Module $m.n -MinimumVersion $m.v -Scope CurrentUser -Force -SkipPublisherCheck -AllowClobber
    }
    Write-Ok "PowerShell module $($m.n)"
}

Write-Step "Configuration $Config"
$plan = Get-LandingZonePlan -Path $Config
$account = Invoke-AzCli account show
if ($plan.tenantId -and $account.tenantId -ne $plan.tenantId) {
    $failures.Add("Signed in to tenant $($account.tenantId), but the configuration uses $($plan.tenantId). Run: az login --tenant $($plan.tenantId)")
} else { Write-Ok "Signed in as $($account.user.name) to tenant $($account.tenantId)" }

Write-Step 'Resource providers'
$providers = 'Microsoft.ApiManagement', 'Microsoft.CognitiveServices', 'Microsoft.App', 'Microsoft.DocumentDB', 'Microsoft.Search',
    'Microsoft.Storage', 'Microsoft.KeyVault', 'Microsoft.ContainerRegistry', 'Microsoft.Network', 'Microsoft.Compute',
    'Microsoft.DevTestLab', 'Microsoft.OperationalInsights', 'Microsoft.Insights', 'Microsoft.Monitor', 'Microsoft.AlertsManagement',
    'Microsoft.ManagedIdentity', 'Microsoft.Consumption'
# @( ) keeps a list even with one subscription (the pre-check uses the same pattern).
$subs = @(@($plan.hub.subscriptionId, $plan.gateway.subscriptionId, $plan.monitoring.subscriptionId) + @($plan.environments | ForEach-Object subscriptionId) |
    Where-Object { $_ } | Select-Object -Unique)
foreach ($s in $subs) {
    $registered = @(Invoke-AzCli provider list --subscription $s --query "[?registrationState=='Registered'].namespace")
    foreach ($ns in $providers | Where-Object { $registered -notcontains $_ }) {
        Write-Host "    ..  registering $ns in $s"
        Invoke-AzCli provider register -n $ns --subscription $s --wait | Out-Null
    }
    Write-Ok "$($providers.Count) providers registered in $s"
}

Write-Host ''
if ($failures.Count) {
    Write-Host 'Prerequisites are not met:' -ForegroundColor Red
    $failures | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
    exit 1
}
Write-Host 'Prerequisites are ready. Next: ./scripts/Test-LandingZoneConfig.ps1 -Config <file>' -ForegroundColor Green
