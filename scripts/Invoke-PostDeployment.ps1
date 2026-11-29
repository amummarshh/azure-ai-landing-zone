<#
.SYNOPSIS
Finishes a landing zone deployment with the two steps ARM templates can't do:
  1. Gateway baseline policies (governance/gateway-baseline.bicep output): merged into the default workspace with a
     PATCH, because the workspace accepts PATCH but not PUT. Policies of other types are kept.
  2. OpenTelemetry export (observability/otel-export.bicep): waits for the Application Insights OTLP endpoints and
     Data Collection Rule, grants the gateway Monitoring Metrics Publisher on the rule, then deploys the exporter.
Idempotent.

.EXAMPLE
./scripts/Invoke-PostDeployment.ps1 -DeploymentName ailz-dev
#>
param(
    [Parameter(Mandatory)][string]$DeploymentName
)
. "$PSScriptRoot/common.ps1"

$o = Get-DeploymentOutputs -DeploymentName $DeploymentName
$apiVersion = '2026-11-01'
$workspaceUrl = "https://management.azure.com$($o.AI_GATEWAY_ID)/workspaces/default?api-version=$apiVersion"

Write-Step "Gateway baseline on $($o.AI_GATEWAY_NAME)"
$current = Invoke-AzCli rest --method get --url $workspaceUrl
$baseline = @($o.AI_GATEWAY_BASELINE_POLICIES)
$baselineTypes = $baseline | ForEach-Object { $_.type }
$existing = @()
if ($current.properties.PSObject.Properties.Name -contains 'policies') {
    $existing = @($current.properties.policies | Where-Object { $_ -and $baselineTypes -notcontains $_.type })
}
$merged = @($existing) + $baseline
$file = New-TemporaryFile
@{ properties = @{ policies = $merged } } | ConvertTo-Json -Depth 20 | Set-Content $file -Encoding utf8
Invoke-AzCli rest --method patch --url $workspaceUrl --body "@$file" --headers 'Content-Type=application/json' | Out-Null
Remove-Item $file
$after = Invoke-AzCli rest --method get --url $workspaceUrl --query 'properties.policies[].type'
Write-Ok "Gateway scope policies: $($after -join ', ')"

Write-Step 'OpenTelemetry export to Application Insights'
$subscriptionId = ($o.APPLICATION_INSIGHTS_ID -split '/')[2]
if ((Invoke-AzCli provider show -n Microsoft.Monitor --subscription $subscriptionId --query registrationState) -ne 'Registered') {
    Invoke-AzCli provider register -n Microsoft.Monitor --subscription $subscriptionId --wait | Out-Null
}
$dcrId = Wait-Until -Description 'the OTLP endpoints of Application Insights' -TimeoutSeconds 900 -Condition {
    Invoke-AzCli resource show --ids $o.APPLICATION_INSIGHTS_ID --api-version 2020-02-02 `
        --query "(properties.OTLPMetricsEndpoint && properties.OTLPLogsEndpoint && properties.OTLPTracesEndpoint) && properties.DataCollectionRuleResourceId || ''"
}
Write-Ok "Data Collection Rule $(Split-Path $dcrId -Leaf)"
$role = 'Monitoring Metrics Publisher'
$assigned = Invoke-AzCli role assignment list --assignee $o.AI_GATEWAY_PRINCIPAL_ID --scope $dcrId --role $role --query '[0].id'
if (-not $assigned) {
    Invoke-AzCli role assignment create --assignee-object-id $o.AI_GATEWAY_PRINCIPAL_ID --assignee-principal-type ServicePrincipal `
        --role $role --scope $dcrId | Out-Null
}
Write-Ok "$role for the gateway on the rule"

$template = Resolve-Path "$PSScriptRoot/../infra/observability/otel-export.bicep"
for ($attempt = 1; ; $attempt++) {
    & az deployment group create -g $o.RG_GATEWAY -n otel-export -f $template `
        -p gatewayName=$($o.AI_GATEWAY_NAME) appInsightsId=$($o.APPLICATION_INSIGHTS_ID) --only-show-errors -o none
    if ($LASTEXITCODE -eq 0) { break }
    if ($attempt -ge 10) { throw 'The telemetry exporter deployment failed. Run this script again in a few minutes.' }
    Write-Warn 'The role assignment may still be propagating; retrying in 30 seconds.'
    Start-Sleep -Seconds 30
}
Write-Ok "The gateway sends metrics, logs and traces to $(Split-Path $o.APPLICATION_INSIGHTS_ID -Leaf)"

Write-Host ''
Write-Host 'Post-deployment complete.' -ForegroundColor Green
