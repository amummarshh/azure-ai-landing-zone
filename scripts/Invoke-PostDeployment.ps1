<#
.SYNOPSIS
Finishes a gateway with the two steps ARM templates can't do. Deploy-LandingZone.ps1 runs it for every gateway.
  1. Gateway baseline policies (governance/gateway-baseline.bicep output): merged into the default workspace with a
     PATCH, because the workspace accepts PATCH but not PUT. Policies of other types are kept.
  2. OpenTelemetry export (observability/otel-export.bicep): waits for the Application Insights OTLP endpoints and
     Data Collection Rule, grants the gateway Monitoring Metrics Publisher on the rule, then deploys the exporter.
Idempotent.

.EXAMPLE
./scripts/Invoke-PostDeployment.ps1 -GatewayId <id> -BaselinePolicies $policies -AppInsightsId <id>
#>
param(
    [Parameter(Mandatory)][string]$GatewayId,
    [object[]]$BaselinePolicies = @(),
    [Parameter(Mandatory)][string]$AppInsightsId
)
. "$PSScriptRoot/common.ps1"

$apiVersion = '2026-11-01'
$gatewayName = Split-Path $GatewayId -Leaf
$gatewaySub = $GatewayId.Split('/')[2]
$gatewayRg = $GatewayId.Split('/')[4]
$workspaceUrl = "https://management.azure.com$GatewayId/workspaces/default?api-version=$apiVersion"

Write-Step "Gateway baseline on $gatewayName"
if ($BaselinePolicies.Count) {
    $current = Invoke-AzCli rest --method get --url $workspaceUrl
    $types = $BaselinePolicies | ForEach-Object { $_.type }
    $existing = @()
    if ($current.properties.PSObject.Properties.Name -contains 'policies') {
        $existing = @($current.properties.policies | Where-Object { $_ -and $types -notcontains $_.type })
    }
    $file = New-TemporaryFile
    @{ properties = @{ policies = @($existing) + @($BaselinePolicies) } } | ConvertTo-Json -Depth 20 | Set-Content $file -Encoding utf8
    Invoke-AzCli rest --method patch --url $workspaceUrl --body "@$file" --headers 'Content-Type=application/json' | Out-Null
    Remove-Item $file
}
$after = Invoke-AzCli rest --method get --url $workspaceUrl --query 'properties.policies[].type'
Write-Ok "Gateway scope policies: $(@($after) -join ', ')"

Write-Step "OpenTelemetry export to $(Split-Path $AppInsightsId -Leaf)"
$aiSub = $AppInsightsId.Split('/')[2]
if ((Invoke-AzCli provider show -n Microsoft.Monitor --subscription $aiSub --query registrationState) -ne 'Registered') {
    Invoke-AzCli provider register -n Microsoft.Monitor --subscription $aiSub --wait | Out-Null
}
$dcrId = Wait-Until -Description 'the OTLP endpoints of Application Insights' -TimeoutSeconds 900 -Condition {
    Invoke-AzCli resource show --ids $AppInsightsId --api-version 2020-02-02 `
        --query "(properties.OTLPMetricsEndpoint && properties.OTLPLogsEndpoint && properties.OTLPTracesEndpoint) && properties.DataCollectionRuleResourceId || ''"
}
$principalId = Invoke-AzCli resource show --ids $GatewayId --api-version $apiVersion --query identity.principalId
$role = 'Monitoring Metrics Publisher'
if (-not (Invoke-AzCli role assignment list --assignee $principalId --scope $dcrId --role $role --query '[0].id')) {
    Invoke-AzCli role assignment create --assignee-object-id $principalId --assignee-principal-type ServicePrincipal --role $role --scope $dcrId | Out-Null
}
Write-Ok "$role for $gatewayName on $(Split-Path $dcrId -Leaf)"

$template = Resolve-Path "$PSScriptRoot/../infra/observability/otel-export.bicep"
for ($attempt = 1; ; $attempt++) {
    & az deployment group create --subscription $gatewaySub -g $gatewayRg -n "otel-export-$gatewayName" -f $template `
        -p gatewayName=$gatewayName appInsightsId=$AppInsightsId --only-show-errors -o none
    if ($LASTEXITCODE -eq 0) { break }
    if ($attempt -ge 10) { throw 'The telemetry exporter deployment failed. Run this script again in a few minutes.' }
    Write-Warn 'The role assignment may still be propagating; retrying in 30 seconds.'
    Start-Sleep -Seconds 30
}
Write-Ok "$gatewayName sends metrics, logs and traces to Application Insights"
