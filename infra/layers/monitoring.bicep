// Layer 1: monitoring foundation. Deployed first so every other layer can send diagnostics here.
//   - Log Analytics workspace for the whole landing zone (or an existing one)
//   - Application Insights for the AI Gateway(s), with OTLP ingestion for the gateway's OpenTelemetry export
//   - Action group that receives the alerts (observability/insights.bicep, deployed by layers/insights.bicep)
targetScope = 'subscription'

@description('Region.')
param location string

@description('Resource group for monitoring resources.')
param resourceGroupName string

@description('Log Analytics workspace name (when creating one).')
param logAnalyticsName string

@description('Resource ID of an existing Log Analytics workspace. Empty creates one.')
param existingLogAnalyticsWorkspaceId string = ''

@description('Application Insights name for the AI Gateway telemetry.')
param gatewayAppInsightsName string

@description('Action group name.')
param actionGroupName string

@description('Email addresses that receive alerts.')
param alertEmails string[] = []

@description('Days to keep logs.')
param retentionInDays int = 30

@description('Tags.')
param tags object = {}

resource rg 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: resourceGroupName
  location: location
  tags: tags
}

module logAnalytics '../observability/application-insights.bicep' = if (empty(existingLogAnalyticsWorkspaceId)) {
  name: 'monitoring-workspace'
  scope: rg
  params: {
    logAnalyticsWorkspaceName: logAnalyticsName
    appInsightsName: gatewayAppInsightsName
    location: location
    tags: tags
    retentionInDays: retentionInDays
  }
}

module appInsightsOnExisting '../observability/app-insights-only.bicep' = if (!empty(existingLogAnalyticsWorkspaceId)) {
  name: 'monitoring-appinsights'
  scope: rg
  params: {
    name: gatewayAppInsightsName
    location: location
    tags: tags
    logAnalyticsWorkspaceId: existingLogAnalyticsWorkspaceId
    otlp: true
  }
}

module actionGroup '../observability/action-group.bicep' = {
  name: 'monitoring-action-group'
  scope: rg
  params: {
    name: actionGroupName
    emails: alertEmails
    tags: tags
  }
}

output logAnalyticsWorkspaceId string = empty(existingLogAnalyticsWorkspaceId) ? logAnalytics!.outputs.logAnalyticsWorkspaceId : existingLogAnalyticsWorkspaceId
output gatewayAppInsightsId string = empty(existingLogAnalyticsWorkspaceId) ? logAnalytics!.outputs.appInsightsId : appInsightsOnExisting!.outputs.id
output actionGroupId string = actionGroup.outputs.id
output resourceGroupName string = rg.name
