<#
.SYNOPSIS
Previews or deploys the landing zone (infra/main.bicep) with a parameters file. Used by engineers locally and by the
pipeline. Environment variables that params/*.bicepparam reads can be set before calling, or passed as parameters.

.EXAMPLE
# Preview
./scripts/Deploy-LandingZone.ps1 -Environment dev -WhatIf
# Deploy, then run post-deployment
./scripts/Deploy-LandingZone.ps1 -Environment dev -PostDeployment
#>
param(
    [ValidateSet('dev', 'test', 'prod')][string]$Environment = 'dev',
    [string]$Location = $(if ($env:LOCATION) { $env:LOCATION } else { 'eastus2' }),
    [ValidateSet('hubSpoke', 'standalone')][string]$NetworkMode = $(if ($env:NETWORK_MODE) { $env:NETWORK_MODE } else { 'hubSpoke' }),
    [string]$SubscriptionId = $env:DEV_SUBSCRIPTION_ID,
    [string]$DeploymentName = "ailz-$Environment",
    [switch]$WhatIf,
    [switch]$PostDeployment
)
. "$PSScriptRoot/common.ps1"

$root = Resolve-Path "$PSScriptRoot/.."
$template = Join-Path $root 'infra/main.bicep'
$parameters = Join-Path $root "params/$Environment.bicepparam"

if ($SubscriptionId) { Invoke-AzCli account set --subscription $SubscriptionId | Out-Null }
$account = Invoke-AzCli account show
Write-Step "Subscription $($account.name) ($($account.id))"

$env:NETWORK_MODE = $NetworkMode
if (-not $env:DEPLOYER_PRINCIPAL_ID) {
    if ($account.user.type -eq 'servicePrincipal') {
        $env:DEPLOYER_PRINCIPAL_ID = Invoke-AzCli ad sp show --id $account.user.name --query id
        $env:DEPLOYER_PRINCIPAL_TYPE = 'ServicePrincipal'
    } else {
        $env:DEPLOYER_PRINCIPAL_ID = Invoke-AzCli ad signed-in-user show --query id
        $env:DEPLOYER_PRINCIPAL_TYPE = 'User'
    }
}
foreach ($name in 'RUNTIME_ACCESS_GROUP_ID', 'DEPLOYER_PRINCIPAL_ID') {
    if (-not (Get-Item "Env:$name" -ErrorAction SilentlyContinue)) { throw "Set `$env:$name first (see docs/03-deploy.md)." }
}
if ($NetworkMode -eq 'hubSpoke' -and -not $env:HUB_SUBSCRIPTION_ID) { throw 'Set $env:HUB_SUBSCRIPTION_ID for hubSpoke mode.' }
Write-Ok "Network mode $NetworkMode, region $Location, deployer $($env:DEPLOYER_PRINCIPAL_TYPE) $($env:DEPLOYER_PRINCIPAL_ID)"

$common = @('deployment', 'sub')
$args2 = @('-l', $Location, '-f', $template, '-p', $parameters, '-n', $DeploymentName)

if ($WhatIf) {
    Write-Step 'What-if'
    & az @common what-if @args2 --result-format ResourceIdOnly --only-show-errors
    if ($LASTEXITCODE -eq 0) { return }
    # What-if can return InternalServerError for preview resource types such as aigateways. Preflight validation
    # still checks the template, permissions, quota and SKU capacity, so fall back to it.
    Write-Warn 'What-if failed; running preflight validation instead.'
    & az @common validate @args2 --only-show-errors -o none
    if ($LASTEXITCODE -ne 0) { throw 'Validation failed.' }
    Write-Ok 'Preflight validation succeeded'
    return
}

Write-Step "Deploying $DeploymentName (first run: about 30 to 45 minutes)"
$attempt = 0
while ($true) {
    $attempt++
    & az @common create @args2 --only-show-errors -o none
    if ($LASTEXITCODE -eq 0) { break }
    if ($attempt -ge 2) { throw "Deployment $DeploymentName failed. See: az deployment operation sub list -n $DeploymentName --query `"[?properties.provisioningState=='Failed']`"" }
    # New role assignments (App Configuration data owner, project roles) can take minutes to apply; one retry covers it.
    Write-Warn 'Deployment failed; retrying once in 2 minutes in case a new role assignment was still propagating.'
    Start-Sleep -Seconds 120
}
Write-Ok 'Deployment succeeded'

if ($PostDeployment) {
    & "$PSScriptRoot/Invoke-PostDeployment.ps1" -DeploymentName $DeploymentName
}
