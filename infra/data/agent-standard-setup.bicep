// The dedicated data services that Foundry Agent Service standard setup keeps its state in: Cosmos DB for threads,
// AI Search for vector stores, and Storage for files. They belong to the agents project only, so don't share them
// with workloads. All three are keyless and private.
targetScope = 'resourceGroup'

@description('Name prefix, letters and digits only for storage, for example ailzdeveus.')
param compactPrefix string

@description('Name prefix with dashes, for example ailz-dev-eus.')
param namePrefix string

@description('Suffix that makes global names unique (5 characters, from scripts/lib/Config.ps1).')
@minLength(5)
@maxLength(5)
param uniqueSuffix string

@description('Region.')
param location string = resourceGroup().location

@description('Tags.')
param tags object = {}

@description('Region for AI Search. Defaults to the landing zone region. Use a nearby region when the main one is out of Search capacity (InsufficientResourcesAvailable); the private endpoint stays in the spoke.')
param searchLocation string = location

@description('Region for Cosmos DB. Defaults to the landing zone region. Use another region when Cosmos DB does not allow new accounts in the main one for this subscription; the private endpoint stays in the spoke.')
param cosmosLocation string = location

@description('AI Search SKU. basic is enough for dev; use standard in production.')
@allowed([
  'basic'
  'standard'
])
param searchSku string = 'basic'

@description('Storage redundancy. Standard_ZRS in production.')
@allowed([
  'Standard_LRS'
  'Standard_ZRS'
])
param storageSku string = 'Standard_LRS'

resource cosmos 'Microsoft.DocumentDB/databaseAccounts@2025-04-15' = {
  // Global names: the prefix is shortened, never the unique suffix (Cosmos DB max 44, Search max 60, Storage max 24).
  name: 'cosmos-${take(namePrefix, 44 - 8 - length(uniqueSuffix))}-${uniqueSuffix}'
  location: cosmosLocation
  tags: tags
  kind: 'GlobalDocumentDB'
  properties: {
    databaseAccountOfferType: 'Standard'
    consistencyPolicy: {
      defaultConsistencyLevel: 'Session'
    }
    locations: [
      {
        locationName: cosmosLocation
        failoverPriority: 0
        isZoneRedundant: false
      }
    ]
    disableLocalAuth: true
    disableKeyBasedMetadataWriteAccess: true
    publicNetworkAccess: 'Disabled'
    networkAclBypass: 'AzureServices'
    minimalTlsVersion: 'Tls12'
  }
}

resource search 'Microsoft.Search/searchServices@2025-05-01' = {
  name: 'srch-${take(namePrefix, 60 - 6 - length(uniqueSuffix))}-${uniqueSuffix}'
  location: searchLocation
  tags: tags
  sku: {
    name: searchSku
  }
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    replicaCount: 1
    partitionCount: 1
    hostingMode: 'Default'
    disableLocalAuth: true
    publicNetworkAccess: 'disabled'
    networkRuleSet: {
      bypass: 'AzureServices'
      ipRules: []
    }
  }
}

resource storage 'Microsoft.Storage/storageAccounts@2025-01-01' = {
  name: 'st${take(compactPrefix, 24 - 5 - length(uniqueSuffix))}agt${uniqueSuffix}'
  location: location
  tags: tags
  kind: 'StorageV2'
  sku: {
    name: storageSku
  }
  properties: {
    accessTier: 'Hot'
    allowBlobPublicAccess: false
    allowSharedKeyAccess: false
    defaultToOAuthAuthentication: true
    minimumTlsVersion: 'TLS1_2'
    publicNetworkAccess: 'Disabled'
    supportsHttpsTrafficOnly: true
    networkAcls: {
      defaultAction: 'Deny'
      bypass: 'AzureServices'
    }
  }
}

output cosmosId string = cosmos.id
output cosmosName string = cosmos.name
output cosmosEndpoint string = cosmos.properties.documentEndpoint
output searchId string = search.id
output searchName string = search.name
output storageId string = storage.id
output storageName string = storage.name
output storageBlobEndpoint string = storage.properties.primaryEndpoints.blob
