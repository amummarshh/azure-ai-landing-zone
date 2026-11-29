// App Configuration store that publishes the landing zone's endpoints, so apps read settings instead of hard-coding
// them. Keys sit under the label agent-lz, for example AIGW_URL and AIGW_CHAT_ALIAS.
//
// The store is private and keyless. ARM writes the key-values through the private link delegation (data plane proxy
// in Pass-through mode), so the deploying identity needs App Configuration Data Owner, granted here. A fresh role
// assignment can take a few minutes to apply; if the first deployment fails on a key-value with 403, run it again.
targetScope = 'resourceGroup'

@description('Store name, globally unique.')
param storeName string

@description('Region.')
param location string = resourceGroup().location

@description('Tags.')
param tags object = {}

@description('Object ID of the identity that runs the deployment.')
param deployerPrincipalId string

@description('Principal type of the deploying identity.')
@allowed([
  'User'
  'ServicePrincipal'
])
param deployerPrincipalType string = 'ServicePrincipal'

@description('Principals that read the settings, for example the workload identity.')
param readerPrincipalIds string[] = []

@description('Settings to publish.')
param settings object

@description('Label of every key-value.')
param label string = 'agent-lz'

@description('Turn on purge protection. Keep true in production; dev uses false so teardown can purge.')
param purgeProtection bool = true

var dataOwnerRoleId = '5ae67dd6-50cb-40e7-96ff-dc2bfa4b606b'
var dataReaderRoleId = '516239f1-63e1-4d78-a4de-a74fb236a071'

resource store 'Microsoft.AppConfiguration/configurationStores@2024-05-01' = {
  name: storeName
  location: location
  tags: tags
  sku: {
    name: 'standard'
  }
  properties: {
    disableLocalAuth: true
    publicNetworkAccess: 'Disabled'
    enablePurgeProtection: purgeProtection
    softDeleteRetentionInDays: 1
    dataPlaneProxy: {
      authenticationMode: 'Pass-through'
      privateLinkDelegation: 'Enabled'
    }
  }
}

resource deployerDataOwner 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!empty(deployerPrincipalId)) {
  scope: store
  name: guid(store.id, deployerPrincipalId, dataOwnerRoleId)
  properties: {
    principalId: deployerPrincipalId
    principalType: deployerPrincipalType
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', dataOwnerRoleId)
  }
}

resource readers 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for principalId in readerPrincipalIds: {
  scope: store
  name: guid(store.id, principalId, dataReaderRoleId)
  properties: {
    principalId: principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', dataReaderRoleId)
  }
}]

resource keyValues 'Microsoft.AppConfiguration/configurationStores/keyValues@2024-05-01' = [for item in items(settings): {
  parent: store
  name: '${item.key}$${label}'
  dependsOn: [
    deployerDataOwner
  ]
  properties: {
    value: string(item.value)
    contentType: 'text/plain'
  }
}]

output storeId string = store.id
output storeName string = store.name
output endpoint string = store.properties.endpoint
