// Connects a Foundry project to Application Insights, so agent runs are traced (Foundry portal: Tracing and
// Monitoring). Same connection the portal creates under Management center > Connected resources.
targetScope = 'resourceGroup'

param accountName string
param projectName string
param appInsightsId string

resource account 'Microsoft.CognitiveServices/accounts@2025-06-01' existing = {
  name: accountName
}

resource project 'Microsoft.CognitiveServices/accounts/projects@2025-06-01' existing = {
  parent: account
  name: projectName
}

resource appInsights 'Microsoft.Insights/components@2020-02-02' existing = {
  name: last(split(appInsightsId, '/'))
  scope: resourceGroup(split(appInsightsId, '/')[2], split(appInsightsId, '/')[4])
}

resource connection 'Microsoft.CognitiveServices/accounts/projects/connections@2025-06-01' = {
  parent: project
  name: last(split(appInsightsId, '/'))
  properties: {
    category: 'AppInsights'
    target: appInsightsId
    authType: 'ApiKey'
    isSharedToAll: false
    credentials: {
      key: appInsights.properties.ConnectionString
    }
    metadata: {
      ApiType: 'Azure'
      ResourceId: appInsightsId
    }
  }
}

output connectionName string = connection.name
