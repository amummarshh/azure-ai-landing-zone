// Workspace-based Application Insights on an existing Log Analytics workspace. otlp turns on OTLP ingestion, which
// the AI Gateway's OpenTelemetry exporter needs.
targetScope = 'resourceGroup'

param name string
param location string = resourceGroup().location
param tags object = {}
param logAnalyticsWorkspaceId string
param otlp bool = false

resource appInsights 'Microsoft.Insights/components@2020-02-02' = {
  name: name
  location: location
  kind: 'web'
  tags: tags
  properties: union(
    {
      Application_Type: 'web'
      WorkspaceResourceId: logAnalyticsWorkspaceId
    },
    otlp ? { AzureMonitorWorkspaceIngestionMode: 'Enabled' } : {}
  )
}

output id string = appInsights.id
output name string = appInsights.name
output connectionString string = appInsights.properties.ConnectionString
