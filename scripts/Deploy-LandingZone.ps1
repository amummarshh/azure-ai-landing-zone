<#
.SYNOPSIS
Deploys the AI Landing Zone described in config/landing-zone.yaml, layer by layer:

  1. monitoring     Log Analytics, gateway Application Insights, alert action group
  2. connectivity   new hub (hub.mode = new)
  3. platform       shared AI Gateway (aiGateway.placement = hub or dedicated)
  4. environments   one deployment per enabled environment (spoke, Foundry, data, gateway provider and aliases)
  5. insights       Azure Monitor workbooks and alerts
  6. post-deploy    gateway baseline policies and OpenTelemetry export, per gateway

Parameters for every layer are written to .generated/ so you can review them. Run the pre-check first:
  ./scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml

.EXAMPLE
./scripts/Deploy-LandingZone.ps1 -Config config/landing-zone.yaml -WhatIf
./scripts/Deploy-LandingZone.ps1 -Config config/landing-zone.yaml
./scripts/Deploy-LandingZone.ps1 -Config config/landing-zone.yaml -Environment dev -Layer environments
#>
param(
    [string]$Config = "$PSScriptRoot/../config/landing-zone.yaml",
    [string[]]$Environment,
    [ValidateSet('all', 'monitoring', 'connectivity', 'platform', 'environments', 'insights', 'postdeploy')]
    [string[]]$Layer = @('all'),
    [switch]$WhatIf
)
. "$PSScriptRoot/common.ps1"
. "$PSScriptRoot/lib/Config.ps1"
. "$PSScriptRoot/lib/Layers.ps1"

$root = Resolve-Path "$PSScriptRoot/.."
$plan = Get-LandingZonePlan -Path $Config
$missingVars = @(Get-MissingEnvVars)
if ($missingVars.Count) {
    throw "These variables are used by $Config but not set: $($missingVars -join ', '). Fill them in config/landing-zone.env (or, in a pipeline, the variable group) and run scripts/Test-LandingZoneConfig.ps1."
}
$unknown = @($Environment | Where-Object { $_ -and $_ -notin @($plan.environments | ForEach-Object { $_.name }) })
if ($unknown.Count) { throw "Not an enabled environment in ${Config}: $($unknown -join ', '). Enabled: $(@($plan.environments | ForEach-Object { $_.name }) -join ', ')." }
$envs = @($plan.environments | Where-Object { -not $Environment -or $_.name -in $Environment })
$run = { param($name) $Layer -contains 'all' -or $Layer -contains $name }

Write-Step "Configuration $($plan.source)"
Write-Ok "Hub: $($plan.hub.mode) | AI Gateway: $($plan.gateway.placement) | Environments: $(($envs | ForEach-Object { $_.name }) -join ', ')"
# Also checked here, not only in the pre-check: deploying another landing zone's hub would change it.
if (& $run 'connectivity') {
    $hubConflict = Get-HubOwnerConflict $plan
    if ($hubConflict) { throw $hubConflict }
}
$deployer = Get-DeployerIdentity
Write-Ok "Deploying as $($deployer.type) $($deployer.name)"

$secrets = @{}
if ((& $run 'environments') -and ($envs | Where-Object { [bool](Get-Value $_.features 'jumpbox' $false) })) {
    $secrets.jumpboxAdminPassword = Get-JumpboxPassword
}

$state = Get-LayerState -Plan $plan
function Stop-PreviewIfNew([string]$LayerName, $Outputs) {
    # In a preview, later layers are previewed with the outputs of this layer's existing deployment. On a first
    # deployment there are none yet, so the preview ends here.
    if ($WhatIf -and -not $Outputs) {
        Write-Warn "Layer $LayerName isn't deployed yet, so the layers after it can't be previewed (they need its outputs). Deploy it, then preview again."
        Write-Host "`nWhat-if complete. Nothing was changed." -ForegroundColor Green
        exit 0
    }
}

# ---- 1. Monitoring --------------------------------------------------------------------------------------------
if (& $run 'monitoring') {
    $state.monitoring = Invoke-Layer -Plan $plan -Name 'monitoring' -SubscriptionId $plan.monitoring.subscriptionId -Location $plan.monitoring.region `
        -Template "$root/infra/layers/monitoring.bicep" -WhatIf:$WhatIf -Parameters @{
        location                        = $plan.monitoring.region
        resourceGroupName               = $plan.monitoring.resourceGroup
        logAnalyticsName                = $plan.monitoring.logAnalyticsName
        existingLogAnalyticsWorkspaceId = "$($plan.monitoring.existingWorkspaceId)"
        gatewayAppInsightsName          = $plan.monitoring.gatewayAppInsights
        actionGroupName                 = $plan.monitoring.actionGroupName
        alertEmails                     = @($plan.monitoring.alertEmails)
        retentionInDays                 = $plan.monitoring.retentionInDays
        tags                            = $plan.tags
    }
    Stop-PreviewIfNew 'monitoring' $state.monitoring
}

# ---- 2. Connectivity ------------------------------------------------------------------------------------------
if ((& $run 'connectivity') -and $plan.hub.mode -eq 'new') {
    $state.connectivity = Invoke-Layer -Plan $plan -Name 'connectivity' -SubscriptionId $plan.hub.subscriptionId -Location $plan.hub.region `
        -Template "$root/infra/layers/connectivity.bicep" -WhatIf:$WhatIf -Parameters (Get-ConnectivityParameters -Plan $plan -State $state)
    Stop-PreviewIfNew 'connectivity' $state.connectivity
}

# ---- 3. Platform ----------------------------------------------------------------------------------------------
if ((& $run 'platform') -and $plan.gateway.shared) {
    $state.platform = Invoke-Layer -Plan $plan -Name 'platform' -SubscriptionId $plan.gateway.subscriptionId -Location $plan.gateway.region `
        -Template "$root/infra/layers/ai-platform.bicep" -WhatIf:$WhatIf -Parameters (Get-PlatformParameters -Plan $plan -State $state)
    Stop-PreviewIfNew 'platform' $state.platform
}

# ---- 4. Environments ------------------------------------------------------------------------------------------
if (& $run 'environments') {
    foreach ($e in $envs) {
        $state.environments[$e.name] = Invoke-Layer -Plan $plan -Name "env-$($e.name)" -SubscriptionId $e.subscriptionId -Location $e.region `
            -Template "$root/infra/layers/environment.bicep" -WhatIf:$WhatIf -Secrets $secrets `
            -Parameters (Get-EnvironmentParameters -Plan $plan -Environment $e -State $state -Deployer $deployer)
        Stop-PreviewIfNew "env-$($e.name)" $state.environments[$e.name]
    }
}

# ---- 5. Insights ----------------------------------------------------------------------------------------------
if ((& $run 'insights') -and (Test-Path "$root/infra/layers/insights.bicep")) {
    $state.insights = Invoke-Layer -Plan $plan -Name 'insights' -SubscriptionId $plan.monitoring.subscriptionId -Location $plan.monitoring.region `
        -Template "$root/infra/layers/insights.bicep" -WhatIf:$WhatIf -Parameters (Get-InsightsParameters -Plan $plan -State $state)
}

if ($WhatIf) { Write-Host "`nWhat-if complete. Nothing was changed." -ForegroundColor Green; return }

# ---- 6. Post-deployment ---------------------------------------------------------------------------------------
if (& $run 'postdeploy') {
    foreach ($gw in (Get-Gateways -Plan $plan -State $state -Environments $envs)) {
        & "$PSScriptRoot/Invoke-PostDeployment.ps1" -GatewayId $gw.id -BaselinePolicies $gw.baseline `
            -AppInsightsId $state.monitoring.gatewayAppInsightsId
    }
}

Write-Host ''
Write-Host 'Deployment complete. Next: ./scripts/Invoke-SmokeTest.ps1 -Config <file> -Environment <env>' -ForegroundColor Green
