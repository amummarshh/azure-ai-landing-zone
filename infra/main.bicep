// Azure AI Landing Zone: the Agent Landing Zone foundation with a dedicated AI Gateway in front of every model.
//
// Deploy at subscription scope:
//   az deployment sub create -l <region> -f infra/main.bicep -p params/dev.bicepparam -n ailz-dev
// Then run scripts/Invoke-PostDeployment.ps1 (gateway baseline policies and OpenTelemetry export), and
// scripts/Invoke-SmokeTest.ps1 to prove the controls work.
//
// Resource groups:
//   rg-<base>-network   spoke VNet, NSGs, route table, private endpoints, (standalone) firewall, Bastion, DNS zones
//   rg-<base>-ai        Foundry models account, Foundry agents account and project, agent data, Key Vault, ACR
//   rg-<base>-gateway   AI Gateway with providers, aliases, MCP servers and policies
//   rg-<base>-ops       identities, Log Analytics, Application Insights, App Configuration
targetScope = 'subscription'

import { modelSettings, hubSettings, governanceSettings, featureFlags, mcpServer } from 'modules/types.bicep'
import { foundryZoneKeys } from 'modules/dns-zones.bicep'

// ---------------------------------------------------------------------------------------------------------------
// Parameters
// ---------------------------------------------------------------------------------------------------------------

@description('Short workload prefix, letters and digits, max 6 characters.')
@minLength(2)
@maxLength(6)
param prefix string = 'ailz'

@description('Environment name.')
@allowed([
  'dev'
  'test'
  'prod'
])
param environmentName string

@description('Region for every resource. Must offer AI Gateway, Foundry Agent Service and the models.')
param location string

@description('standalone: the spoke has its own firewall, Bastion and private DNS zones. hubSpoke: peer to an existing hub that provides them.')
@allowed([
  'standalone'
  'hubSpoke'
])
param networkMode string

@description('Hub settings. Required when networkMode is hubSpoke.')
param hub hubSettings?

@description('Spoke address space, /21. Must not overlap the hub or your network.')
param spokeAddressSpace string = '10.10.0.0/21'

@description('Firewall SKU in standalone mode.')
@allowed([
  'Basic'
  'Standard'
  'Premium'
])
param firewallSku string = 'Basic'

@description('Models the gateway publishes.')
param models modelSettings

@description('Gateway governance defaults.')
param governance governanceSettings

@description('Object ID of the Microsoft Entra group whose members may call the gateway. Created by scripts/bootstrap.')
param runtimeAccessGroupObjectId string

@description('Object ID of the identity that runs this deployment, for data-plane writes during deployment.')
param deployerPrincipalId string

@description('Principal type of the deploying identity.')
@allowed([
  'User'
  'ServicePrincipal'
])
param deployerPrincipalType string = 'ServicePrincipal'

@description('Email addresses that receive the subscription budget alerts.')
param budgetContactEmails string[] = []

@description('MCP servers federated behind the gateway.')
param mcpServers mcpServer[] = [
  {
    name: 'learn'
    displayName: 'Microsoft Learn'
    description: 'Search and fetch official Microsoft documentation and code samples.'
    namespace: 'learn'
    url: 'https://learn.microsoft.com/api/mcp'
    allowedTools: [
      '*'
    ]
    blockedTools: [
      '*code_sample*'
    ]
  }
]

@description('Apps that get a runtime API key. Leave empty for Entra-only access.')
param apiKeyApps string[] = []

@description('Optional components.')
param features featureFlags

@description('Region for AI Search. Empty uses location. Set it when the region is out of Search capacity.')
param searchLocation string = ''

@description('AI Search SKU for the agent standard setup.')
@allowed([
  'basic'
  'standard'
])
param searchSku string = 'basic'

@description('Jumpbox VM size. Pick one with capacity in your region and subscription.')
param jumpboxVmSize string = 'Standard_D2as_v6'

@description('Jumpbox administrator name.')
param jumpboxAdminUsername string = 'azureadmin'

@secure()
@description('Jumpbox administrator password. Required when features.jumpbox is true. Pass it at deployment time.')
param jumpboxAdminPassword string = ''

@description('Extra tags for every resource group and resource.')
param tags object = {}

// ---------------------------------------------------------------------------------------------------------------
// Names
// ---------------------------------------------------------------------------------------------------------------

var regionShortNames = {
  eastus: 'eus'
  eastus2: 'eus2'
  westus2: 'wus2'
  westus: 'wus'
  centralus: 'cus'
  northcentralus: 'ncus'
  southcentralus: 'scus'
  swedencentral: 'sdc'
  westeurope: 'weu'
  northeurope: 'neu'
  uksouth: 'uks'
  francecentral: 'frc'
  australiaeast: 'aue'
  japaneast: 'jpe'
  canadaeast: 'cae'
  southeastasia: 'sea'
}
var regionShort = regionShortNames[?location] ?? location
var base = toLower('${prefix}-${environmentName}-${regionShort}')
var compactBase = replace(base, '-', '')
var uniqueSuffix = take(uniqueString(subscription().id, base), 5)
var isStandalone = networkMode == 'standalone'
var isProd = environmentName == 'prod'

var allTags = union(
  {
    workload: 'ai-landing-zone'
    environment: environmentName
    networkMode: networkMode
  },
  tags
)

var hubVnetId = hub.?vnetResourceId ?? ''
var hubSubscriptionId = isStandalone ? subscription().subscriptionId : split(hubVnetId, '/')[2]
var hubResourceGroup = isStandalone ? 'rg-${base}-network' : split(hubVnetId, '/')[4]
var hubDnsZoneRgId = hub.?privateDnsZoneResourceGroupId ?? ''

var spokeFirewallIp = cidrHost(cidrSubnet(spokeAddressSpace, 26, 16), 3)
var firewallIp = isStandalone ? spokeFirewallIp : hub!.firewallPrivateIp

var tinyTestDeployment = {
  deploymentName: '${models.primary.deploymentName}-tiny'
  modelName: models.primary.modelName
  modelVersion: models.primary.modelVersion
  skuName: models.primary.skuName
  capacity: 1
  supportedEndpoints: models.primary.supportedEndpoints
}
var modelDeployments = concat(
  [
    models.primary
    models.failover
    models.embeddings
  ],
  features.testAliases ? [ tinyTestDeployment ] : []
)

// ---------------------------------------------------------------------------------------------------------------
// Resource groups
// ---------------------------------------------------------------------------------------------------------------

resource rgNetwork 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: 'rg-${base}-network'
  location: location
  tags: allTags
}

resource rgAi 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: 'rg-${base}-ai'
  location: location
  tags: allTags
}

resource rgGateway 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: 'rg-${base}-gateway'
  location: location
  tags: allTags
}

resource rgOps 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: 'rg-${base}-ops'
  location: location
  tags: allTags
}

// ---------------------------------------------------------------------------------------------------------------
// Identities and observability
// ---------------------------------------------------------------------------------------------------------------

module identities 'core/identities.bicep' = {
  name: 'identities-${uniqueSuffix}'
  scope: rgOps
  params: {
    namePrefix: base
    location: location
    tags: allTags
  }
}

module monitoring 'observability/application-insights.bicep' = {
  name: 'monitoring-${uniqueSuffix}'
  scope: rgOps
  params: {
    logAnalyticsWorkspaceName: 'log-${base}'
    appInsightsName: 'appi-${base}'
    location: location
    tags: allTags
    retentionInDays: isProd ? 90 : 30
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Network
// ---------------------------------------------------------------------------------------------------------------

module spoke 'network/vnet.bicep' = {
  name: 'spoke-vnet-${uniqueSuffix}'
  scope: rgNetwork
  params: {
    vnetName: 'vnet-${base}'
    location: location
    tags: allTags
    addressSpace: spokeAddressSpace
    networkMode: networkMode
    firewallPrivateIp: firewallIp
  }
}

module spokeFirewall 'network/firewall.bicep' = if (isStandalone) {
  name: 'spoke-firewall-${uniqueSuffix}'
  scope: rgNetwork
  params: {
    firewallName: 'afw-${base}'
    location: location
    tags: allTags
    skuTier: firewallSku
    firewallSubnetId: spoke.outputs.firewallSubnetId
    managementSubnetId: spoke.outputs.firewallManagementSubnetId
    sourceAddressRanges: [
      spokeAddressSpace
    ]
    adminBrowsingSourceRanges: features.jumpbox ? [ cidrSubnet(spokeAddressSpace, 27, 38) ] : []
    logAnalyticsWorkspaceId: monitoring.outputs.logAnalyticsWorkspaceId
  }
}

module spokeBastion 'network/bastion.bicep' = if (isStandalone) {
  name: 'spoke-bastion-${uniqueSuffix}'
  scope: rgNetwork
  params: {
    bastionName: 'bas-${base}'
    location: location
    tags: allTags
    bastionSubnetId: spoke.outputs.bastionSubnetId
  }
}

module spokeToHub 'network/hub-peering.bicep' = if (!isStandalone) {
  name: 'peer-spoke-hub-${uniqueSuffix}'
  scope: rgNetwork
  params: {
    localVnetName: spoke.outputs.vnetName
    remoteVnetId: hubVnetId
  }
}

module hubToSpoke 'network/hub-peering.bicep' = if (!isStandalone) {
  name: 'peer-hub-${base}-${uniqueSuffix}'
  scope: resourceGroup(hubSubscriptionId, hubResourceGroup)
  params: {
    localVnetName: last(split(hubVnetId, '/'))
    remoteVnetId: spoke.outputs.vnetId
  }
}

module dnsStandalone 'network/private-dns.bicep' = if (isStandalone) {
  name: 'private-dns-${uniqueSuffix}'
  scope: rgNetwork
  params: {
    createZones: true
    spokeVnetId: spoke.outputs.vnetId
    tags: allTags
  }
}

module dnsHub 'network/private-dns.bicep' = if (!isStandalone) {
  name: 'private-dns-${base}-${uniqueSuffix}'
  scope: resourceGroup(isStandalone ? subscription().subscriptionId : split(hubDnsZoneRgId, '/')[2], isStandalone ? rgNetwork.name : split(hubDnsZoneRgId, '/')[4])
  params: {
    createZones: false
    spokeVnetId: spoke.outputs.vnetId
    tags: allTags
  }
}

var zoneIds = isStandalone ? dnsStandalone!.outputs.zoneIds : dnsHub!.outputs.zoneIds

module jumpbox 'network/jumpbox.bicep' = if (features.jumpbox) {
  name: 'jumpbox-${uniqueSuffix}'
  scope: rgNetwork
  params: {
    vmName: take('vm${compactBase}jb', 15)
    location: location
    tags: allTags
    subnetId: spoke.outputs.jumpboxSubnetId
    vmSize: jumpboxVmSize
    adminUsername: jumpboxAdminUsername
    adminPassword: jumpboxAdminPassword
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Agent Landing Zone
// ---------------------------------------------------------------------------------------------------------------

module agentData 'data/agent-standard-setup.bicep' = {
  name: 'agent-data-${uniqueSuffix}'
  scope: rgAi
  params: {
    namePrefix: base
    compactPrefix: compactBase
    uniqueSuffix: uniqueSuffix
    location: location
    tags: allTags
    searchSku: searchSku
    searchLocation: empty(searchLocation) ? location : searchLocation
    storageSku: isProd ? 'Standard_ZRS' : 'Standard_LRS'
  }
}

// Agent Service network injection resolves its data services through private endpoints, so they come first.
module agentDataEndpoints 'security/private-networking.bicep' = {
  name: 'pe-agent-data-${uniqueSuffix}'
  scope: rgNetwork
  params: {
    namePrefix: 'pe-${base}'
    location: location
    tags: allTags
    subnetId: spoke.outputs.privateEndpointSubnetId
    zoneIds: zoneIds
    targets: [
      {
        name: 'cosmos'
        resourceId: agentData.outputs.cosmosId
        groupId: 'Sql'
        dnsZoneKeys: [ 'cosmos' ]
      }
      {
        name: 'search'
        resourceId: agentData.outputs.searchId
        groupId: 'searchService'
        dnsZoneKeys: [ 'search' ]
      }
      {
        name: 'st-agent-blob'
        resourceId: agentData.outputs.storageId
        groupId: 'blob'
        dnsZoneKeys: [ 'blob' ]
      }
    ]
  }
}

module foundryModels 'core/foundry-models.bicep' = {
  name: 'foundry-models-${uniqueSuffix}'
  scope: rgAi
  params: {
    accountName: 'aif-${base}-models-${uniqueSuffix}'
    location: location
    tags: allTags
    deployments: modelDeployments
    contentSafetySeverity: governance.contentSafetySeverity
  }
}

module agentLandingZone 'core/agent-landing-zone.bicep' = {
  name: 'agent-lz-${uniqueSuffix}'
  scope: rgAi
  dependsOn: [
    agentDataEndpoints
  ]
  params: {
    namePrefix: base
    compactPrefix: compactBase
    uniqueSuffix: uniqueSuffix
    location: location
    tags: allTags
    agentSubnetId: spoke.outputs.agentSubnetId
    appsSubnetId: spoke.outputs.appsSubnetId
    spokeVnetId: spoke.outputs.vnetId
    extraDnsLinkVnetIds: isStandalone ? [] : [ hubVnetId ]
    logAnalyticsWorkspaceId: monitoring.outputs.logAnalyticsWorkspaceId
    cosmosName: agentData.outputs.cosmosName
    searchName: agentData.outputs.searchName
    storageName: agentData.outputs.storageName
    deployContainerRegistry: features.containerRegistry
    deployContainerAppsEnvironment: features.containerAppsEnvironment
    keyVaultPurgeProtection: isProd
    projectUserGroupIds: [
      runtimeAccessGroupObjectId
    ]
  }
}

var platformEndpointTargets = concat(
  [
    {
      name: 'aif-models'
      resourceId: foundryModels.outputs.accountId
      groupId: 'account'
      dnsZoneKeys: foundryZoneKeys
    }
    {
      name: 'aif-agents'
      resourceId: agentLandingZone.outputs.accountId
      groupId: 'account'
      dnsZoneKeys: foundryZoneKeys
    }
    {
      name: 'kv'
      resourceId: agentLandingZone.outputs.keyVaultId
      groupId: 'vault'
      dnsZoneKeys: [ 'vault' ]
    }
  ],
  features.appConfiguration
    ? [
        {
          name: 'appcs'
          resourceId: appConfiguration!.outputs.storeId
          groupId: 'configurationStores'
          dnsZoneKeys: [ 'appconfig' ]
        }
      ]
    : [],
  features.containerRegistry
    ? [
        {
          name: 'cr'
          resourceId: agentLandingZone.outputs.registryId
          groupId: 'registry'
          dnsZoneKeys: [ 'acr' ]
        }
      ]
    : []
)

module platformEndpoints 'security/private-networking.bicep' = {
  name: 'pe-platform-${uniqueSuffix}'
  scope: rgNetwork
  params: {
    namePrefix: 'pe-${base}'
    location: location
    tags: allTags
    subnetId: spoke.outputs.privateEndpointSubnetId
    zoneIds: zoneIds
    targets: platformEndpointTargets
  }
}

// ---------------------------------------------------------------------------------------------------------------
// AI Gateway
// ---------------------------------------------------------------------------------------------------------------

module gateway 'core/ai-gateway.bicep' = {
  name: 'ai-gateway-${uniqueSuffix}'
  scope: rgGateway
  params: {
    gatewayName: 'aigw-${base}'
    location: location
    tags: allTags
    backendIdentityId: identities.outputs.gatewayBackendIdentityId
    integrationSubnetId: spoke.outputs.gatewaySubnetId
    inboundPrivateEndpoint: features.gatewayInboundPrivateEndpoint
    privateEndpointSubnetId: spoke.outputs.privateEndpointSubnetId
    privateDnsLinkVnetIds: isStandalone ? [ spoke.outputs.vnetId ] : [ spoke.outputs.vnetId, hubVnetId ]
  }
}

module backendRbac 'security/backend-rbac.bicep' = {
  name: 'backend-rbac-${uniqueSuffix}'
  scope: rgAi
  params: {
    foundryAccountName: foundryModels.outputs.accountName
    gatewayPrincipalIds: [
      identities.outputs.gatewayBackendPrincipalId
      gateway.outputs.gatewayPrincipalId
    ]
  }
}

module modelProvider 'core/model-provider.bicep' = {
  name: 'model-provider-${uniqueSuffix}'
  scope: rgGateway
  dependsOn: [
    backendRbac
  ]
  params: {
    gatewayName: gateway.outputs.gatewayName
    foundryEndpoint: foundryModels.outputs.endpoint
    foundryAccountId: foundryModels.outputs.accountId
    backendIdentityClientId: identities.outputs.gatewayBackendClientId
    deployments: modelDeployments
    deploymentIds: foundryModels.outputs.deploymentIds
    tokensPerMinutePerCaller: governance.tokensPerMinutePerCaller
    contentSafetySeverity: governance.contentSafetySeverity
  }
}

module aliases 'core/model-aliases.bicep' = {
  name: 'model-aliases-${uniqueSuffix}'
  scope: rgGateway
  params: {
    gatewayName: gateway.outputs.gatewayName
    modelIds: modelProvider.outputs.modelIds
    primaryModel: models.primary.deploymentName
    failoverModel: models.failover.deploymentName
    embeddingsModel: models.embeddings.deploymentName
    tinyTestModel: features.testAliases ? tinyTestDeployment.deploymentName : ''
    tokensPerDayPerCaller: governance.tokensPerDayPerCaller
    costPerCallerPerDay: governance.costPerCallerPerDay
    testAliases: features.testAliases
  }
}

module mcp 'tools/mcp-servers.bicep' = {
  name: 'mcp-servers-${uniqueSuffix}'
  scope: rgGateway
  params: {
    gatewayName: gateway.outputs.gatewayName
    servers: mcpServers
    callsPerMinutePerCaller: governance.mcpCallsPerMinutePerCaller
  }
}

module runtimeRbac 'security/runtime-rbac.bicep' = {
  name: 'runtime-rbac-${uniqueSuffix}'
  scope: rgGateway
  params: {
    gatewayName: gateway.outputs.gatewayName
    principals: concat(
      [
        {
          principalId: runtimeAccessGroupObjectId
          principalType: 'Group'
        }
        {
          principalId: identities.outputs.workloadPrincipalId
          principalType: 'ServicePrincipal'
        }
      ],
      features.gatewayConnection
        ? [
            {
              principalId: agentLandingZone.outputs.projectPrincipalId
              principalType: 'ServicePrincipal'
            }
          ]
        : []
    )
    apiKeyApps: apiKeyApps
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Integration
// ---------------------------------------------------------------------------------------------------------------

module gatewayConnection 'integration/agent-gateway-connection.bicep' = if (features.gatewayConnection) {
  name: 'agent-gateway-connection-${uniqueSuffix}'
  scope: rgAi
  dependsOn: [
    aliases
  ]
  params: {
    accountName: agentLandingZone.outputs.accountName
    projectName: agentLandingZone.outputs.projectName
    gatewayId: gateway.outputs.gatewayId
    gatewayUrl: gateway.outputs.gatewayUrl
    gatewayLocation: location
    aliases: [
      {
        alias: 'chat'
        modelName: models.primary.modelName
        modelVersion: models.primary.modelVersion
      }
    ]
  }
}

module appConfiguration 'integration/app-configuration.bicep' = if (features.appConfiguration) {
  name: 'app-configuration-${uniqueSuffix}'
  scope: rgOps
  params: {
    storeName: 'appcs-${base}-${uniqueSuffix}'
    location: location
    tags: allTags
    deployerPrincipalId: deployerPrincipalId
    deployerPrincipalType: deployerPrincipalType
    readerPrincipalIds: [
      identities.outputs.workloadPrincipalId
    ]
    purgeProtection: isProd
    settings: {
      AIGW_URL: gateway.outputs.gatewayUrl
      AIGW_MODELS_ENDPOINT: gateway.outputs.modelsEndpoint
      AIGW_TOKEN_SCOPE: 'https://ai.gateway.azure.com/.default'
      AIGW_CHAT_ALIAS: 'chat'
      AIGW_EMBEDDINGS_ALIAS: 'embeddings'
      AIGW_MCP_ENDPOINTS: string(mcp.outputs.mcpEndpoints)
      FOUNDRY_PROJECT_ENDPOINT: agentLandingZone.outputs.projectEndpoint
      FOUNDRY_GATEWAY_CONNECTION: features.gatewayConnection ? gatewayConnection!.outputs.connectionName : ''
      APPLICATIONINSIGHTS_CONNECTION_STRING: monitoring.outputs.appInsightsConnectionString
      WORKLOAD_IDENTITY_CLIENT_ID: identities.outputs.workloadClientId
    }
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Governance
// ---------------------------------------------------------------------------------------------------------------

module baseline 'governance/gateway-baseline.bicep' = {
  name: 'gateway-baseline-${uniqueSuffix}'
  scope: rgGateway
  params: {
    tokensPerMinutePerCaller: governance.tokensPerMinutePerCaller
    requestsPerMinutePerCaller: governance.requestsPerMinutePerCaller
    costPerCallerPerDay: governance.gatewayCostPerCallerPerDay
    contentSafetySeverity: governance.contentSafetySeverity
    allowedClientCidrs: governance.allowedClientCidrs
  }
}

module budget 'governance/cost-budgets.bicep' = {
  name: 'budget-${uniqueSuffix}'
  params: {
    budgetName: 'budget-${base}'
    amount: governance.subscriptionMonthlyBudget
    contactEmails: budgetContactEmails
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Diagnostics
// ---------------------------------------------------------------------------------------------------------------

module aiDiagnostics 'observability/diagnostic-settings.bicep' = {
  name: 'diagnostics-ai-${uniqueSuffix}'
  scope: rgAi
  dependsOn: [
    platformEndpoints
  ]
  params: {
    logAnalyticsWorkspaceId: monitoring.outputs.logAnalyticsWorkspaceId
    cognitiveAccountNames: [
      foundryModels.outputs.accountName
      agentLandingZone.outputs.accountName
    ]
    keyVaultName: agentLandingZone.outputs.keyVaultName
    cosmosName: agentData.outputs.cosmosName
    searchName: agentData.outputs.searchName
    storageName: agentData.outputs.storageName
    registryName: features.containerRegistry ? last(split(agentLandingZone.outputs.registryId, '/')) : ''
  }
}

module opsDiagnostics 'observability/diagnostic-settings.bicep' = {
  name: 'diagnostics-ops-${uniqueSuffix}'
  scope: rgOps
  params: {
    logAnalyticsWorkspaceId: monitoring.outputs.logAnalyticsWorkspaceId
    appConfigName: features.appConfiguration ? appConfiguration!.outputs.storeName : ''
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Outputs (read by scripts/Invoke-PostDeployment.ps1 and scripts/Invoke-SmokeTest.ps1)
// ---------------------------------------------------------------------------------------------------------------

output AZURE_LOCATION string = location
output ENVIRONMENT_NAME string = environmentName
output NETWORK_MODE string = networkMode
output RG_NETWORK string = rgNetwork.name
output RG_AI string = rgAi.name
output RG_GATEWAY string = rgGateway.name
output RG_OPS string = rgOps.name
output AI_GATEWAY_NAME string = gateway.outputs.gatewayName
output AI_GATEWAY_ID string = gateway.outputs.gatewayId
output AI_GATEWAY_URL string = gateway.outputs.gatewayUrl
output AI_GATEWAY_MODELS_ENDPOINT string = gateway.outputs.modelsEndpoint
output AI_GATEWAY_PRINCIPAL_ID string = gateway.outputs.gatewayPrincipalId
output AI_GATEWAY_ALIASES array = aliases.outputs.aliasNames
output AI_GATEWAY_MCP_ENDPOINTS object = mcp.outputs.mcpEndpoints
output AI_GATEWAY_BASELINE_POLICIES array = baseline.outputs.policies
output FOUNDRY_MODELS_ACCOUNT string = foundryModels.outputs.accountName
output FOUNDRY_MODELS_ENDPOINT string = foundryModels.outputs.endpoint
output FOUNDRY_AGENTS_ACCOUNT string = agentLandingZone.outputs.accountName
output FOUNDRY_PROJECT_ENDPOINT string = agentLandingZone.outputs.projectEndpoint
output FOUNDRY_GATEWAY_CONNECTION string = features.gatewayConnection ? gatewayConnection!.outputs.connectionName : ''
output APPLICATION_INSIGHTS_ID string = monitoring.outputs.appInsightsId
output LOG_ANALYTICS_WORKSPACE_ID string = monitoring.outputs.logAnalyticsWorkspaceId
output APP_CONFIGURATION_ENDPOINT string = features.appConfiguration ? appConfiguration!.outputs.endpoint : ''
output KEY_VAULT_NAME string = agentLandingZone.outputs.keyVaultName
output SPOKE_VNET_ID string = spoke.outputs.vnetId
output FIREWALL_PRIVATE_IP string = firewallIp
output TEST_ALIASES_ENABLED bool = features.testAliases
