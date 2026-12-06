// The Agent Landing Zone core, rebuilt from Azure/agent-landing-zone in plain Bicep:
//   - Foundry account for agents (no model deployments: agents use gateway models through the project connection
//     in integration/agent-gateway-connection.bicep), with Agent Service network injection into snet-agent
//   - Foundry project with standard agent setup: connections and capability hosts on the dedicated Cosmos DB,
//     AI Search and Storage from data/agent-standard-setup.bicep, and the project identity's roles on them
//   - Key Vault (RBAC), optional Premium Container Registry and optional internal Container Apps environment
// Everything is keyless and private. Private endpoints come from security/private-networking.bicep.
targetScope = 'resourceGroup'

@description('Name prefix, for example ailz-dev-eus.')
param namePrefix string

@description('Letters and digits only prefix, for example ailzdeveus.')
param compactPrefix string

@description('Suffix that makes global names unique (5 characters, from scripts/lib/Config.ps1).')
@minLength(5)
@maxLength(5)
param uniqueSuffix string

@description('Region.')
param location string = resourceGroup().location

@description('Tags.')
param tags object = {}

@description('Resource ID of snet-agent, delegated to Microsoft.App/environments.')
param agentSubnetId string

@description('Resource ID of snet-apps, for the Container Apps environment.')
param appsSubnetId string

@description('Resource ID of the spoke VNet, linked to the Container Apps environment private DNS zone.')
param spokeVnetId string

@description('Other VNets to link to the Container Apps environment DNS zone, for example the hub.')
param extraDnsLinkVnetIds string[] = []

@description('Log Analytics workspace resource ID, for the Container Apps environment.')
param logAnalyticsWorkspaceId string

@description('Names of the agent standard setup resources in this resource group.')
param cosmosName string
param searchName string
param storageName string

@description('Project name. App teams see it in the Foundry portal.')
param projectName string = 'agents'

@description('Deploy a Premium Container Registry.')
param deployContainerRegistry bool

@description('Deploy an internal Container Apps environment.')
param deployContainerAppsEnvironment bool

@description('Object IDs of Entra groups that build agents in the project. They get Foundry User on the agents account.')
param projectUserGroupIds string[] = []

@description('Key Vault purge protection: a deleted vault (and its name) is kept for the retention period and cannot be purged. Off by default, so deleting the landing zone leaves nothing; once on, Azure does not allow turning it off.')
param keyVaultPurgeProtection bool = false

@description('Name of the agents Foundry account (foundry.agentsAccountName). Empty: aif-<namePrefix>-agents-<suffix>.')
param accountNameOverride string = ''

var accountName = empty(accountNameOverride) ? 'aif-${namePrefix}-agents-${uniqueSuffix}' : accountNameOverride

// ---------------------------------------------------------------------------------------------------------------
// Shared platform resources
// ---------------------------------------------------------------------------------------------------------------

resource keyVault 'Microsoft.KeyVault/vaults@2024-11-01' = {
  // Global name, max 24: shorten the prefix, never the unique suffix.
  name: 'kv-${take(compactPrefix, 24 - 3 - length(uniqueSuffix))}${uniqueSuffix}'
  location: location
  tags: tags
  properties: {
    tenantId: tenant().tenantId
    sku: {
      family: 'A'
      name: 'standard'
    }
    enableRbacAuthorization: true
    enableSoftDelete: true
    softDeleteRetentionInDays: 7
    enablePurgeProtection: keyVaultPurgeProtection ? true : null
    publicNetworkAccess: 'Disabled'
    networkAcls: {
      defaultAction: 'Deny'
      bypass: 'AzureServices'
    }
  }
}

resource registry 'Microsoft.ContainerRegistry/registries@2023-07-01' = if (deployContainerRegistry) {
  name: 'cr${take(compactPrefix, 50 - 2 - length(uniqueSuffix))}${uniqueSuffix}'
  location: location
  tags: tags
  sku: {
    name: 'Premium'
  }
  properties: {
    adminUserEnabled: false
    publicNetworkAccess: 'Disabled'
    networkRuleBypassOptions: 'AzureServices'
  }
}

resource containerAppsEnvironment 'Microsoft.App/managedEnvironments@2025-01-01' = if (deployContainerAppsEnvironment) {
  name: 'cae-${namePrefix}'
  location: location
  tags: tags
  properties: {
    vnetConfiguration: {
      infrastructureSubnetId: appsSubnetId
      internal: true
    }
    workloadProfiles: [
      {
        name: 'Consumption'
        workloadProfileType: 'Consumption'
      }
    ]
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: reference(logAnalyticsWorkspaceId, '2023-09-01').customerId
        sharedKey: listKeys(logAnalyticsWorkspaceId, '2023-09-01').primarySharedKey
      }
    }
    zoneRedundant: false
  }
}

// An internal environment needs a private DNS zone for its default domain that points at its static IP.
module containerAppsDns '../modules/container-apps-dns.bicep' = if (deployContainerAppsEnvironment) {
  name: 'cae-dns-${uniqueSuffix}'
  params: {
    defaultDomain: containerAppsEnvironment!.properties.defaultDomain
    staticIp: containerAppsEnvironment!.properties.staticIp
    linkVnetIds: concat([spokeVnetId], extraDnsLinkVnetIds)
    tags: tags
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Foundry account and project for agents
// ---------------------------------------------------------------------------------------------------------------

resource cosmos 'Microsoft.DocumentDB/databaseAccounts@2025-04-15' existing = {
  name: cosmosName
}

resource search 'Microsoft.Search/searchServices@2025-05-01' existing = {
  name: searchName
}

resource storage 'Microsoft.Storage/storageAccounts@2025-01-01' existing = {
  name: storageName
}

resource account 'Microsoft.CognitiveServices/accounts@2025-06-01' = {
  name: accountName
  location: location
  tags: tags
  kind: 'AIServices'
  sku: {
    name: 'S0'
  }
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    customSubDomainName: accountName
    allowProjectManagement: true
    disableLocalAuth: true
    publicNetworkAccess: 'Disabled'
    networkAcls: {
      defaultAction: 'Deny'
      bypass: 'AzureServices'
      ipRules: []
      virtualNetworkRules: []
    }
    networkInjections: [
      {
        scenario: 'agent'
        subnetArmId: agentSubnetId
        useMicrosoftManagedNetwork: false
      }
    ]
  }
}

resource project 'Microsoft.CognitiveServices/accounts/projects@2025-06-01' = {
  parent: account
  name: projectName
  location: location
  tags: tags
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    displayName: projectName
    description: 'Agents project of the ${namePrefix} landing zone. Models come from the AI Gateway.'
  }
}

var roles = {
  cosmosDbOperator: '230815da-be43-4aae-9cb4-875f7bd000aa'
  storageBlobDataContributor: 'ba92f5b4-2d11-453d-a403-e96b0029c9fe'
  storageBlobDataOwner: 'b7e6dc6d-f1e8-4753-8033-0f276bb0955b'
  searchIndexDataContributor: '8ebe5a00-799e-43f5-93ac-243d3dce84a7'
  searchServiceContributor: '7ca78c08-252a-4471-8644-bb5ff32d4ba0'
}

resource cosmosOperator 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: cosmos
  name: guid(cosmos.id, project.id, roles.cosmosDbOperator)
  properties: {
    principalId: project.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roles.cosmosDbOperator)
  }
}

resource storageContributor 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: storage
  name: guid(storage.id, project.id, roles.storageBlobDataContributor)
  properties: {
    principalId: project.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roles.storageBlobDataContributor)
  }
}

resource searchIndexContributor 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: search
  name: guid(search.id, project.id, roles.searchIndexDataContributor)
  properties: {
    principalId: project.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roles.searchIndexDataContributor)
  }
}

resource searchServiceContributor 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: search
  name: guid(search.id, project.id, roles.searchServiceContributor)
  properties: {
    principalId: project.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roles.searchServiceContributor)
  }
}

resource cosmosConnection 'Microsoft.CognitiveServices/accounts/projects/connections@2025-06-01' = {
  parent: project
  name: cosmos.name
  dependsOn: [
    cosmosOperator
  ]
  properties: {
    category: 'CosmosDB'
    target: cosmos.properties.documentEndpoint
    authType: 'AAD'
    metadata: {
      ApiType: 'Azure'
      ResourceId: cosmos.id
      location: cosmos.location
    }
  }
}

resource storageConnection 'Microsoft.CognitiveServices/accounts/projects/connections@2025-06-01' = {
  parent: project
  name: storage.name
  dependsOn: [
    storageContributor
    cosmosConnection
  ]
  properties: {
    // AzureStorageAccount works with the capability host; AzureBlob does not.
    category: 'AzureStorageAccount'
    target: storage.properties.primaryEndpoints.blob
    authType: 'AAD'
    metadata: {
      ApiType: 'Azure'
      ResourceId: storage.id
      location: storage.location
    }
  }
}

resource searchConnection 'Microsoft.CognitiveServices/accounts/projects/connections@2025-06-01' = {
  parent: project
  name: search.name
  dependsOn: [
    searchIndexContributor
    searchServiceContributor
    storageConnection
  ]
  properties: {
    category: 'CognitiveSearch'
    target: 'https://${search.name}.search.windows.net/'
    authType: 'AAD'
    metadata: {
      ApiType: 'Azure'
      ResourceId: search.id
      location: search.location
    }
  }
}

// With network injection (networkInjections above), Foundry creates the account-level capability host itself
// (<account>@aml_aiagentservice) with the agent subnet. Creating a second one fails, so only the project-level
// capability host is declared here.
resource projectCapabilityHost 'Microsoft.CognitiveServices/accounts/projects/capabilityHosts@2025-07-01-preview' = {
  parent: project
  name: 'chagent${projectName}'
  dependsOn: [
    cosmosConnection
    storageConnection
    searchConnection
  ]
  properties: {
    capabilityHostKind: 'Agents'
    threadStorageConnections: [
      cosmosConnection.name
    ]
    vectorStoreConnections: [
      searchConnection.name
    ]
    storageConnections: [
      storageConnection.name
    ]
  }
}

// After the capability host exists: data-plane access scoped to the project's own database and containers.
#disable-next-line BCP053
var internalId = string(project.properties.internalId)
var projectWorkspaceId = '${substring(internalId, 0, 8)}-${substring(internalId, 8, 4)}-${substring(internalId, 12, 4)}-${substring(internalId, 16, 4)}-${substring(internalId, 20, 12)}'
var cosmosDataContributorId = '${cosmos.id}/sqlRoleDefinitions/00000000-0000-0000-0000-000000000002'
var cosmosDbScope = '${cosmos.id}/dbs/enterprise_memory'

resource cosmosDataRole 'Microsoft.DocumentDB/databaseAccounts/sqlRoleAssignments@2025-04-15' = {
  parent: cosmos
  name: guid(cosmosDataContributorId, project.id, cosmosDbScope)
  dependsOn: [
    projectCapabilityHost
  ]
  properties: {
    principalId: project.identity.principalId
    roleDefinitionId: cosmosDataContributorId
    scope: cosmosDbScope
  }
}

resource storageOwner 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: storage
  name: guid(storage.id, project.id, roles.storageBlobDataOwner)
  dependsOn: [
    projectCapabilityHost
  ]
  properties: {
    principalId: project.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roles.storageBlobDataOwner)
    conditionVersion: '2.0'
    condition: '((!(ActionMatches{\'Microsoft.Storage/storageAccounts/blobServices/containers/blobs/tags/read\'}) AND !(ActionMatches{\'Microsoft.Storage/storageAccounts/blobServices/containers/blobs/filter/action\'}) AND !(ActionMatches{\'Microsoft.Storage/storageAccounts/blobServices/containers/blobs/tags/write\'})) OR (@Resource[Microsoft.Storage/storageAccounts/blobServices/containers:name] StringStartsWithIgnoreCase \'${projectWorkspaceId}\' AND @Resource[Microsoft.Storage/storageAccounts/blobServices/containers:name] StringLikeIgnoreCase \'*-azureml-agent\'))'
  }
}

output accountId string = account.id
output accountName string = account.name
output projectId string = project.id
output projectName string = project.name
output projectPrincipalId string = project.identity.principalId
output projectEndpoint string = 'https://${accountName}.services.ai.azure.com/api/projects/${projectName}'
output keyVaultId string = keyVault.id
output keyVaultName string = keyVault.name
output registryId string = deployContainerRegistry ? registry.id : ''
output containerAppsEnvironmentId string = deployContainerAppsEnvironment ? containerAppsEnvironment.id : ''

// People who build prompt agents in the project (Foundry portal or SDK). Models still come only from the gateway.
resource projectUsers 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for groupId in projectUserGroupIds: {
  scope: account
  name: guid(account.id, groupId, '53ca6127-db72-4b80-b1b0-d745d6d5456d')
  properties: {
    principalId: groupId
    principalType: 'Group'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '53ca6127-db72-4b80-b1b0-d745d6d5456d')
  }
}]
