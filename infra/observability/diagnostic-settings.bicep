// Diagnostic settings that send every resource's logs and metrics to the landing zone's Log Analytics workspace.
// Deployed once per resource group that holds the resources. Empty names are skipped.
targetScope = 'resourceGroup'

@description('Log Analytics workspace resource ID.')
param logAnalyticsWorkspaceId string

@description('Foundry (Cognitive Services) account names in this resource group.')
param cognitiveAccountNames string[] = []

@description('Key Vault name.')
param keyVaultName string = ''

@description('Cosmos DB account name.')
param cosmosName string = ''

@description('AI Search service name.')
param searchName string = ''

@description('Storage account name (blob service logs).')
param storageName string = ''

@description('App Configuration store name.')
param appConfigName string = ''

@description('Container registry name.')
param registryName string = ''

var allLogs = [
  {
    categoryGroup: 'allLogs'
    enabled: true
  }
]
var allMetrics = [
  {
    category: 'AllMetrics'
    enabled: true
  }
]

resource cognitiveAccounts 'Microsoft.CognitiveServices/accounts@2025-06-01' existing = [for name in cognitiveAccountNames: {
  name: name
}]

resource cognitiveDiagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = [for (name, i) in cognitiveAccountNames: {
  name: 'to-log-analytics'
  scope: cognitiveAccounts[i]
  properties: {
    workspaceId: logAnalyticsWorkspaceId
    logs: allLogs
    metrics: allMetrics
  }
}]

resource keyVault 'Microsoft.KeyVault/vaults@2024-11-01' existing = if (!empty(keyVaultName)) {
  name: keyVaultName
}

resource keyVaultDiagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = if (!empty(keyVaultName)) {
  name: 'to-log-analytics'
  scope: keyVault
  properties: {
    workspaceId: logAnalyticsWorkspaceId
    logs: allLogs
    metrics: allMetrics
  }
}

resource cosmos 'Microsoft.DocumentDB/databaseAccounts@2025-04-15' existing = if (!empty(cosmosName)) {
  name: cosmosName
}

resource cosmosDiagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = if (!empty(cosmosName)) {
  name: 'to-log-analytics'
  scope: cosmos
  properties: {
    workspaceId: logAnalyticsWorkspaceId
    logAnalyticsDestinationType: 'Dedicated'
    logs: allLogs
    metrics: [
      {
        category: 'Requests'
        enabled: true
      }
    ]
  }
}

resource search 'Microsoft.Search/searchServices@2025-05-01' existing = if (!empty(searchName)) {
  name: searchName
}

resource searchDiagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = if (!empty(searchName)) {
  name: 'to-log-analytics'
  scope: search
  properties: {
    workspaceId: logAnalyticsWorkspaceId
    logs: allLogs
    metrics: allMetrics
  }
}

resource storage 'Microsoft.Storage/storageAccounts@2025-01-01' existing = if (!empty(storageName)) {
  name: storageName
}

resource blobService 'Microsoft.Storage/storageAccounts/blobServices@2025-01-01' existing = if (!empty(storageName)) {
  parent: storage
  name: 'default'
}

resource blobDiagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = if (!empty(storageName)) {
  name: 'to-log-analytics'
  scope: blobService
  properties: {
    workspaceId: logAnalyticsWorkspaceId
    logs: allLogs
    metrics: [
      {
        category: 'Transaction'
        enabled: true
      }
    ]
  }
}

resource appConfig 'Microsoft.AppConfiguration/configurationStores@2024-05-01' existing = if (!empty(appConfigName)) {
  name: appConfigName
}

resource appConfigDiagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = if (!empty(appConfigName)) {
  name: 'to-log-analytics'
  scope: appConfig
  properties: {
    workspaceId: logAnalyticsWorkspaceId
    logs: allLogs
    metrics: allMetrics
  }
}

resource registry 'Microsoft.ContainerRegistry/registries@2023-07-01' existing = if (!empty(registryName)) {
  name: registryName
}

resource registryDiagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = if (!empty(registryName)) {
  name: 'to-log-analytics'
  scope: registry
  properties: {
    workspaceId: logAnalyticsWorkspaceId
    logs: allLogs
    metrics: allMetrics
  }
}
