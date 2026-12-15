<#
.SYNOPSIS
Deploys the AI Landing Zone described in a deployment's landing-zone.yaml (deployments/<name>/), layer by layer:

  1. monitoring     Log Analytics, gateway Application Insights, alert action group
  2. connectivity   new hub (hub.mode = new)
  3. platform       shared AI Gateway (aiGateway.placement = hub or dedicated)
  4. environments   one deployment per enabled environment (spoke, Foundry, data, gateway provider and aliases)
  5. insights       Azure Monitor workbooks and alerts
  6. post-deploy    gateway baseline policies and OpenTelemetry export, per gateway

Parameters for every layer are written to the deployment folder's .generated/ so you can review them. Run the pre-check
first:
  ./scripts/Test-LandingZoneConfig.ps1 -Config contoso

.EXAMPLE
./scripts/Deploy-LandingZone.ps1 -Config contoso -WhatIf
./scripts/Deploy-LandingZone.ps1 -Config contoso
./scripts/Deploy-LandingZone.ps1 -Config contoso -Environment dev -Layer environments
(contoso = the deployment's name: deployments/contoso/landing-zone.yaml)
#>
param(
    [string]$Config = '',
    [string[]]$Environment,
    [ValidateSet('all', 'monitoring', 'connectivity', 'platform', 'environments', 'insights', 'postdeploy')]
    [string[]]$Layer = @('all'),
    [switch]$WhatIf
)
. "$PSScriptRoot/common.ps1"
. "$PSScriptRoot/lib/Config.ps1"
$Config = Resolve-LandingZoneConfigPath $Config   # a deployment name (deployments/<name>/) or a .yaml path
. "$PSScriptRoot/lib/Layers.ps1"

$root = Resolve-Path "$PSScriptRoot/.."

# ---- Checks before anything is deployed -----------------------------------------------------------------------
# Skipping the pre-check must not lead to a failed or harmful deploy, so the deploy checks first, before it reads the
# configuration (the full pre-check can save a new region for AI Search or Cosmos DB into the file):
#   - a deploy that creates or changes environments, without a passing full pre-check of these exact files in the
#     last 24 hours: runs the full pre-check (capacity tests, quota, roles, names), and asks the same questions;
#   - otherwise (-WhatIf, other layers only, or a recent pre-check): the quick checks of the file, a few seconds.
# Both include the check that no other deployment uses this workload name in the same subscription.
$label = Get-DeploymentLabel $Config
$runsEnvironments = $Layer -contains 'all' -or $Layer -contains 'environments'
if (-not $WhatIf -and $runsEnvironments -and -not (Test-RecentPrecheck $Config)) {
    Write-Step "Pre-check of $label (no passing pre-check of these files in the last 24 hours)"
    $interactive = [Environment]::UserInteractive -and -not [Console]::IsInputRedirected -and -not $env:TF_BUILD
    & "$PSScriptRoot/Test-LandingZoneConfig.ps1" -Config $Config -NonInteractive:(-not $interactive)
    if ($LASTEXITCODE -ne 0) { throw "The pre-check failed, so nothing was deployed. Fix what it reports, then run the deploy again (or ./scripts/Test-LandingZoneConfig.ps1 -Config $label first)." }
} else {
    $quick = & "$PSScriptRoot/Test-LandingZoneConfig.ps1" -Config $Config -SkipAzureChecks -NonInteractive *>&1
    if ($LASTEXITCODE -ne 0) {
        $quick | Where-Object { "$_" -match '^\s*(XX|!!)\s' } | ForEach-Object { Write-Host "$_" -ForegroundColor $(if ("$_" -match '^\s*XX') { 'Red' } else { 'Yellow' }) }
        throw "The quick checks failed, so nothing was deployed. Fix the lines above, run ./scripts/Test-LandingZoneConfig.ps1 -Config $label (the full pre-check), then deploy again."
    }
    $why = if ($WhatIf) { 'preview' } elseif (-not $runsEnvironments) { 'no environment in this run' } else { 'full pre-check passed in the last 24 hours, files unchanged' }
    Write-Ok "Quick checks passed ($why)"
}
# A deploy that fails because AI Search has no capacity forgets this deployment's pre-check record (lib/Layers.ps1),
# so the next deploy runs the full pre-check again.
$script:PrecheckRecordPath = Get-PrecheckRecordPath $Config

$plan = Get-LandingZonePlan -Path $Config
$missingVars = @(Get-MissingEnvVars)
if ($missingVars.Count) {
    throw "These variables are used by $Config but not set: $($missingVars -join ', '). Fill them in $(Get-EnvFilePath $Config) (or, in a pipeline, the variable group) and run scripts/Test-LandingZoneConfig.ps1."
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
$label = Get-DeploymentLabel $Config
Write-Host 'Deployment complete.' -ForegroundColor Green
Write-Host "Back up $(Split-Path $Config): its landing-zone.yaml and landing-zone.env are what you need to update or delete" -ForegroundColor Yellow
Write-Host 'this landing zone later (docs/02-configure.md#back-up-your-deployment-folder).' -ForegroundColor Yellow
Write-Host "Next: ./scripts/Invoke-SmokeTest.ps1 -Config $label -Environment <env>" -ForegroundColor Green
