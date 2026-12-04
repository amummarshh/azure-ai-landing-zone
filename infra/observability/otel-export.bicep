// The gateway's OpenTelemetry exporter (lab 13): metrics, logs and traces go to the OTLP endpoints of the
// Application Insights component, with the recommended token claims (tenant, object, app) as attributes so usage
// can be charged back per caller.
//
// The Bicep layers don't deploy this file (scripts/Invoke-PostDeployment.ps1 does). Azure creates the component's OTLP endpoints and Data Collection Rule a few
// minutes after the component, and the gateway's identity needs Monitoring Metrics Publisher on that rule first.
// scripts/Invoke-PostDeployment.ps1 waits for both, then deploys this file into the gateway resource group.
targetScope = 'resourceGroup'

@description('Name of the gateway in this resource group.')
param gatewayName string

@description('Resource ID of the Application Insights component with OTLP ingestion on.')
param appInsightsId string

@description('Exporter name. The portal names it appinsights.')
param exporterName string = 'appinsights'

@description('Capture prompt and response payloads. Off: they can be sensitive and add volume.')
param payloadCapture bool = false

#disable-next-line BCP081
resource gateway 'Microsoft.ApiManagement/aigateways@2026-11-01' existing = {
  name: gatewayName
}

#disable-next-line BCP081
resource workspace 'Microsoft.ApiManagement/aigateways/workspaces@2026-11-01' existing = {
  parent: gateway
  name: 'default'
}

resource appInsights 'Microsoft.Insights/components@2020-02-02' existing = {
  name: last(split(appInsightsId, '/'))
  scope: resourceGroup(split(appInsightsId, '/')[2], split(appInsightsId, '/')[4])
}

// The OTLP properties are not in the Bicep types for this API version yet.
var otlp = any(appInsights.properties)

#disable-next-line BCP081
resource exporter 'Microsoft.ApiManagement/aigateways/workspaces/telemetryExporters@2026-11-01' = {
  parent: workspace
  name: exporterName
  properties: {
    telemetryExporterType: 'OpenTelemetry'
    payloadCapture: payloadCapture
    openTelemetry: {
      metricsEndpoint: {
        url: otlp.OTLPMetricsEndpoint
      }
      logsEndpoint: {
        url: otlp.OTLPLogsEndpoint
      }
      tracesEndpoint: {
        url: otlp.OTLPTracesEndpoint
      }
    }
    authentication: {
      managedIdentity: {
        resource: 'https://monitor.azure.com'
      }
    }
    telemetry: {
      attributes: [
        {
          source: { kind: 'claims', value: 'tid' }
          signals: [ 'logs', 'traces', 'metrics' ]
        }
        {
          source: { kind: 'claims', value: 'oid' }
          signals: [ 'logs', 'traces', 'metrics' ]
        }
        {
          source: { kind: 'claims', value: 'appid' }
          signals: [ 'logs', 'traces' ]
        }
        {
          source: { kind: 'claims', value: 'azp' }
          signals: [ 'logs', 'traces' ]
        }
      ]
    }
  }
}

output exporterId string = exporter.id
