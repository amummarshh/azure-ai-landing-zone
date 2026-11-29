<#
.SYNOPSIS
Checks tools, sign-in, permissions, resource providers, region support and model quota before any deployment.
Registers missing resource providers. Safe to run any number of times.

.EXAMPLE
./scripts/bootstrap/01-Test-Prerequisites.ps1 -DevSubscriptionId <id> -ConnectivitySubscriptionId <id> -Location eastus2
#>
param(
    [Parameter(Mandatory)][string]$DevSubscriptionId,
    [string]$ConnectivitySubscriptionId,
    [string]$Location = 'eastus2',
    [string]$ParametersFile = "$PSScriptRoot/../../params/dev.bicepparam"
)
. "$PSScriptRoot/../common.ps1"

$failures = [System.Collections.Generic.List[string]]::new()

Write-Step 'Tools'
if ($PSVersionTable.PSVersion.Major -lt 7) { $failures.Add('PowerShell 7 or later is required (pwsh).') } else { Write-Ok "PowerShell $($PSVersionTable.PSVersion)" }
$azVersion = (Invoke-AzCli version).'azure-cli'
if ([version]$azVersion -lt [version]'2.70.0') { $failures.Add("Azure CLI 2.70 or later is required; found $azVersion. Run az upgrade.") } else { Write-Ok "Azure CLI $azVersion" }
& az bicep version *> $null
if ($LASTEXITCODE -ne 0) { & az bicep install *> $null }
Write-Ok ((& az bicep version 2>$null) -join ' ')
if (-not (Invoke-AzCli extension show --name aigateway -AllowFailure)) {
    Write-Host '    ..  installing the aigateway Azure CLI extension'
    & az extension add --name aigateway --only-show-errors *> $null
}
Write-Ok 'aigateway extension'
if (-not (Get-Module -ListAvailable Pester | Where-Object { $_.Version -ge [version]'5.0.0' })) {
    Write-Host '    ..  installing Pester 5 for the smoke tests'
    Install-Module Pester -MinimumVersion 5.5.0 -Scope CurrentUser -Force -SkipPublisherCheck
}
Write-Ok 'Pester 5'

Write-Step 'Sign-in and permissions'
$account = Invoke-AzCli account show
Write-Ok "Signed in to tenant $($account.tenantId) as $($account.user.name)"
$me = Invoke-AzCli ad signed-in-user show -AllowFailure
$subscriptions = @($DevSubscriptionId) + @($ConnectivitySubscriptionId | Where-Object { $_ })
foreach ($sub in $subscriptions) {
    $roles = @(Invoke-AzCli role assignment list --assignee $me.id --subscription $sub --include-inherited --include-groups --query "[?scope=='/subscriptions/$sub' || starts_with('/subscriptions/$sub', scope)].roleDefinitionName")
    if ($roles -contains 'Owner' -or ($roles -contains 'Contributor' -and ($roles -contains 'Role Based Access Control Administrator' -or $roles -contains 'User Access Administrator'))) {
        Write-Ok "Subscription $sub : $($roles -join ', ')"
    } else {
        $failures.Add("On subscription $sub you need Owner, or Contributor plus Role Based Access Control Administrator. Found: $($roles -join ', ')")
    }
}

Write-Step 'Resource providers'
$devProviders = 'Microsoft.ApiManagement', 'Microsoft.CognitiveServices', 'Microsoft.App', 'Microsoft.DocumentDB', 'Microsoft.Search',
    'Microsoft.Storage', 'Microsoft.KeyVault', 'Microsoft.ContainerRegistry', 'Microsoft.AppConfiguration', 'Microsoft.Network',
    'Microsoft.Compute', 'Microsoft.DevTestLab', 'Microsoft.OperationalInsights', 'Microsoft.Insights', 'Microsoft.Monitor',
    'Microsoft.ManagedIdentity', 'Microsoft.Consumption', 'Microsoft.AlertsManagement'
$hubProviders = 'Microsoft.Network', 'Microsoft.Compute', 'Microsoft.OperationalInsights', 'Microsoft.Insights',
    'Microsoft.DevOpsInfrastructure', 'Microsoft.DevCenter'
$plan = @(@{ Sub = $DevSubscriptionId; Providers = $devProviders })
if ($ConnectivitySubscriptionId) { $plan += @{ Sub = $ConnectivitySubscriptionId; Providers = $hubProviders } }
foreach ($item in $plan) {
    foreach ($ns in $item.Providers) {
        $state = Invoke-AzCli provider show -n $ns --subscription $item.Sub --query registrationState
        if ($state -ne 'Registered') {
            Write-Host "    ..  registering $ns on $($item.Sub)"
            Invoke-AzCli provider register -n $ns --subscription $item.Sub --wait | Out-Null
        }
    }
    Write-Ok "$($item.Providers.Count) providers registered on $($item.Sub)"
}

Write-Step "Region $Location"
$gatewayRegions = Invoke-AzCli provider show -n Microsoft.ApiManagement --subscription $DevSubscriptionId --query "resourceTypes[?resourceType=='aigateways'].locations | [0]"
$normalized = $gatewayRegions | ForEach-Object { ($_ -replace ' ', '').ToLower() }
if ($normalized -contains $Location.ToLower()) { Write-Ok "AI Gateway is available in $Location" } else { $failures.Add("AI Gateway is not available in $Location. Available: $($gatewayRegions -join ', ')") }

Write-Step 'Model quota'
$paramText = Get-Content $ParametersFile -Raw
$capacityNeeded = @{
    'OpenAI.GlobalStandard.gpt-5-mini'             = 51
    'OpenAI.DataZoneStandard.gpt-5-mini'           = 50
    'OpenAI.GlobalStandard.text-embedding-3-large' = 50
}
if ($paramText -match 'capacity: 100') { foreach ($k in @($capacityNeeded.Keys)) { $capacityNeeded[$k] = 100 } }
$usage = Invoke-AzCli cognitiveservices usage list -l $Location --subscription $DevSubscriptionId
foreach ($name in $capacityNeeded.Keys) {
    $row = $usage | Where-Object { $_.name.value -eq $name }
    if (-not $row) { $failures.Add("No quota entry $name in $Location."); continue }
    $free = [double]$row.limit - [double]$row.currentValue
    if ($free -ge $capacityNeeded[$name]) { Write-Ok "$name : $free free, $($capacityNeeded[$name]) needed" }
    else { $failures.Add("$name : only $free free in $Location, $($capacityNeeded[$name]) needed. Request quota or lower capacity in the parameters file.") }
}

Write-Step 'Gateway inbound private endpoint (optional preview)'
$feature = Invoke-AzCli feature show --namespace Microsoft.Network --name AllowPrivateEndpoints --subscription $DevSubscriptionId --query properties.state -AllowFailure
if ($feature -eq 'Registered') { Write-Ok 'AllowPrivateEndpoints is Registered: you may set features.gatewayInboundPrivateEndpoint = true' }
else { Write-Warn "AllowPrivateEndpoints is '$feature'. Keep features.gatewayInboundPrivateEndpoint = false until Microsoft approves it (support request: Azure AI Gateway, 'Enable private endpoints for Azure AI Gateway')." }

Write-Host ''
if ($failures.Count -gt 0) {
    Write-Host 'Prerequisites are not met:' -ForegroundColor Red
    $failures | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
    exit 1
}
Write-Host 'All prerequisites are met.' -ForegroundColor Green
