// Layer 4: one environment (dev, test or prod). Deployed once per enabled environment, in that environment's
// subscription. scripts/Deploy-LandingZone.ps1 builds the parameters from config/landing-zone.yaml.
//
//   Network     new spoke (subnets carved from one /21) or subnets in an existing spoke; peering and DNS links to the
//               hub, or (no hub) its own firewall, Bastion and DNS zones
//   Foundry     a models account (the gateway's backend for this environment only) and an agents account with a
//               project, agent standard setup (Cosmos DB, AI Search, Storage) and network injection
//   Gateway     shared placement: this environment's model provider, aliases (chat-<env>, ...) and alias-scoped roles
//               on the shared gateway. perEnvironment placement: a gateway of its own in the spoke
//   Plus        jumpbox, App Insights for agent tracing, diagnostics to the central workspace, a tagged budget
targetScope = 'subscription'

import { modelSettings, mcpServer } from '../modules/types.bicep'
import { foundryZoneKeys } from '../modules/dns-zones.bicep'

// ---------------------------------------------------------------------------------------------------------------
// Parameters
// ---------------------------------------------------------------------------------------------------------------

param environmentName string
param location string
param suffix string
param tags object = {}

@description('Names: networkRg, aiRg, opsRg, gatewayRg, gatewayName, vnetName, hubLinkName, modelsAccount, agentsAccount, projectName, modelsProjectName, appInsights, jumpboxVm.')
param names object

@description('Spoke: mode (new|existing), addressSpace, vnetId (existing), peerToHub, linkDnsZones, subnets (existing).')
param spoke object

@description('Hub: mode (new|existing|none), vnetId, firewallIp, dnsZonesResourceGroupId, bastionSubnetPrefix, jumpboxSubnetRanges.')
param hub object

@description('Gateway: placement, shared, name, resourceGroup, subscriptionId, backendPrincipalIds, backendClientId, mcpServerNames.')
param gateway object

@description('perEnvironment placement only: MCP servers and baseline for the gateway of this environment.')
param mcpServers mcpServer[] = []
param mcpCallsPerMinutePerCaller int = 30
param baseline object = {}

param models modelSettings

@description('tokensPerMinutePerCaller, tokensPerDayPerCaller, costPerCallerPerDay, monthlyBudget, contentSafetySeverity.')
param governance object

@description('jumpbox, gatewayConnection, testAliases, containerRegistry, containerAppsEnvironment.')
param features object

@description('Who may call this environment\'s models and MCP tools.')
param runtimePrincipals array = []

param searchSku string = 'basic'
param searchLocation string = location
param cosmosLocation string = location
param firewallSku string = 'Basic'

@description('Service tags the spoke may reach on TCP 443 through its own firewall (standalone spokes; config: firewall.azureServiceTags).')
@minLength(1)
param firewallAzureServiceTags string[]

@description('Let the jumpbox subnets browse any website through the firewall (config: firewall.jumpboxInternetAccess).')
param firewallJumpboxInternetAccess bool = true

param jumpboxAdminUsername string = 'azureadmin'
@secure()
param jumpboxAdminPassword string = ''
param jumpboxVmSize string = 'Standard_D2as_v6'
@description('Automatic model selection settings: objective (Balanced, Quality, Cost) and precedence (modelFirst, prioritiesFirst).')
param autoModelSelectionSettings object = {}
@description('Jumpbox OS disk type: on a redeploy, the current type of the existing disk (set by the deploy script).')
param jumpboxOsDiskType string = 'StandardSSD_LRS'

param logAnalyticsWorkspaceId string
param budgetContactEmails string[] = []

// ---------------------------------------------------------------------------------------------------------------
// Derived values
// ---------------------------------------------------------------------------------------------------------------

var isStandalone = hub.mode == 'none'
var isNewSpoke = spoke.mode == 'new'
var isShared = bool(gateway.shared)
var envTags = union(tags, { environment: environmentName })
var hasHub = !isStandalone
var hubDnsRgId = string(hub.?dnsZonesResourceGroupId ?? '')
var hubVnetId = string(hub.?vnetId ?? '')
var spokeSpace = string(spoke.?addressSpace ?? '')

var spokeFirewallIp = isNewSpoke && isStandalone ? cidrHost(cidrSubnet(spokeSpace, 26, 16), 3) : ''
var firewallIp = isStandalone ? spokeFirewallIp : string(hub.firewallIp)
var aliasSuffix = isShared ? '-${environmentName}' : ''
var providerName = isShared ? 'foundry-${environmentName}' : 'foundry'
var gatewayRg = isShared ? string(gateway.resourceGroup) : names.gatewayRg
var gatewaySub = isShared ? string(gateway.subscriptionId) : subscription().subscriptionId

// Prefix for this environment's resource names, from the AI resource group name (rg-ailz-dev-eus2-ai -> ailz-dev-eus2-ai).
// Lowercased and without characters that Cosmos DB, Search, Storage and Key Vault names reject, so a custom resource
// group name such as RG-AI_Prod still gives valid names. scripts/lib/Config.ps1 (resourcePrefix) derives the same value.
var aiRgLower = toLower(string(names.aiRg))
var resourcePrefix = replace(replace(replace(replace(startsWith(aiRgLower, 'rg-') ? substring(aiRgLower, 3) : aiRgLower, '_', '-'), '.', '-'), '(', ''), ')', '')
var compactResourcePrefix = replace(resourcePrefix, '-', '')
// Name of the hub-side peering and DNS zone links for this spoke (peer-to-<x>, link-<x>). The VNet name for a new spoke;
// for an existing spoke, the VNet name plus a hash of its ID, because spokes in other subscriptions can share a name.
var hubLinkName = string(names.?hubLinkName ?? names.vnetName)

var tinyTestDeployment = {
  deploymentName: '${models.primary.deploymentName}-tiny'
  modelName: models.primary.modelName
  modelVersion: models.primary.modelVersion
  skuName: models.primary.skuName
  capacity: 1
  supportedEndpoints: models.primary.supportedEndpoints
}
var testAliases = bool(features.?testAliases ?? true)   // on by default in every environment: the smoke tests' governance checks
var modelsProject = bool(features.?modelsProject ?? false)
var additionalModels = models.?additional ?? []
var modelDeployments = concat([ models.primary, models.failover, models.embeddings ], additionalModels, testAliases ? [ tinyTestDeployment ] : [])
// Automatic model selection (AI Gateway preview): the chat-auto alias, where model router picks the model per prompt
// among the primary, failover and additional chat models.
var autoModelSelection = bool(features.?autoModelSelection ?? false)

// ---------------------------------------------------------------------------------------------------------------
// Resource groups
// ---------------------------------------------------------------------------------------------------------------

resource rgNetwork 'Microsoft.Resources/resourceGroups@2024-03-01' = if (isNewSpoke) {
  name: names.networkRg
  location: location
  tags: envTags
}

resource rgAi 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: names.aiRg
  location: location
  tags: envTags
}

resource rgOps 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: names.opsRg
  location: location
  tags: envTags
}

resource rgGateway 'Microsoft.Resources/resourceGroups@2024-03-01' = if (!isShared) {
  name: names.gatewayRg
  location: location
  tags: envTags
}

var networkRgName = isNewSpoke ? names.networkRg : split(spoke.vnetId, '/')[4]

// ---------------------------------------------------------------------------------------------------------------
// Identities and monitoring
// ---------------------------------------------------------------------------------------------------------------

module identities '../core/identities.bicep' = {
  name: 'identities-${suffix}'
  scope: rgOps
  params: {
    // id-<workload>-<env>-<region>-workload; older environments keep their VNet-based names (scripts/lib/Layers.ps1).
    namePrefix: string(names.?identityPrefix ?? names.vnetName)
    location: location
    tags: envTags
  }
}

module appInsights '../observability/app-insights-only.bicep' = {
  name: 'appinsights-${suffix}'
  scope: rgOps
  params: {
    name: names.appInsights
    location: location
    tags: envTags
    logAnalyticsWorkspaceId: logAnalyticsWorkspaceId
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Network: new spoke
// ---------------------------------------------------------------------------------------------------------------

module newSpoke '../network/vnet.bicep' = if (isNewSpoke) {
  name: 'spoke-vnet-${suffix}'
  scope: rgNetwork
  params: {
    vnetName: names.vnetName
    location: location
    tags: envTags
    addressSpace: spokeSpace
    networkMode: isStandalone ? 'standalone' : 'hubSpoke'
    firewallPrivateIp: firewallIp
    hubBastionSubnetPrefix: string(hub.?bastionSubnetPrefix ?? '')
    jumpboxSubnetRanges: hub.?jumpboxSubnetRanges ?? []
  }
}

module spokeFirewall '../network/firewall.bicep' = if (isNewSpoke && isStandalone) {
  name: 'spoke-firewall-${suffix}'
  scope: rgNetwork
  params: {
    firewallName: 'afw-${names.vnetName}'
    location: location
    tags: envTags
    skuTier: firewallSku
    firewallSubnetId: newSpoke!.outputs.firewallSubnetId
    managementSubnetId: newSpoke!.outputs.firewallManagementSubnetId
    sourceAddressRanges: [ spokeSpace ]
    // No hub means a gateway of its own in this spoke (snet-aigw, /24 #1): only it needs the managed Redis rule.
    gatewaySourceRanges: isShared ? [] : [ cidrSubnet(spokeSpace, 24, 1) ]
    allowedServiceTags: firewallAzureServiceTags
    jumpboxInternetAccess: firewallJumpboxInternetAccess
    adminBrowsingSourceRanges: bool(features.?jumpbox ?? false) ? [ cidrSubnet(spokeSpace, 27, 38) ] : []
    logAnalyticsWorkspaceId: logAnalyticsWorkspaceId
  }
}

module spokeBastion '../network/bastion.bicep' = if (isNewSpoke && isStandalone) {
  name: 'spoke-bastion-${suffix}'
  scope: rgNetwork
  params: {
    bastionName: 'bas-${names.vnetName}'
    location: location
    tags: envTags
    bastionSubnetId: newSpoke!.outputs.bastionSubnetId
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Network: existing spoke (create only the subnets the customer asked for)
// ---------------------------------------------------------------------------------------------------------------

var existingSubnets = spoke.?subnets ?? {}
var subnetSpecs = [
  { key: 'agent', name: 'snet-agent', delegation: 'Microsoft.App/environments', needed: true }
  { key: 'privateEndpoints', name: 'snet-pe', delegation: '', needed: true }
  { key: 'gateway', name: 'snet-aigw', delegation: 'Microsoft.App/environments', needed: !isShared }
  { key: 'jumpbox', name: 'snet-jumpbox', delegation: '', needed: bool(features.?jumpbox ?? false) }
]
var subnetsToCreate = isNewSpoke ? [] : filter(subnetSpecs, s => s.needed && empty(existingSubnets[?s.key].?id ?? '') && !empty(existingSubnets[?s.key].?addressPrefix ?? ''))

// One at a time: Azure rejects concurrent subnet changes on the same VNet (AnotherOperationInProgress).
@batchSize(1)
module createdSubnets '../network/subnet.bicep' = [for s in subnetsToCreate: {
  name: 'subnet-${s.key}-${suffix}'
  scope: resourceGroup(networkRgName)
  params: {
    vnetName: last(split(spoke.vnetId, '/'))
    subnetName: s.name
    addressPrefix: existingSubnets[s.key].addressPrefix
    location: location
    delegation: s.delegation
    defaultRouteNextHopIp: s.key == 'privateEndpoints' ? '' : firewallIp
    tags: envTags
  }
}]

func subnetIdFor(isNew bool, newId string, existing object, key string, vnetId string, name string) string =>
  isNew ? newId : (!empty(existing[?key].?id ?? '') ? existing[key].id : '${vnetId}/subnets/${name}')

var vnetId = isNewSpoke ? newSpoke!.outputs.vnetId : string(spoke.vnetId)
var agentSubnetId = subnetIdFor(isNewSpoke, isNewSpoke ? newSpoke!.outputs.agentSubnetId : '', existingSubnets, 'agent', vnetId, 'snet-agent')
var peSubnetId = subnetIdFor(isNewSpoke, isNewSpoke ? newSpoke!.outputs.privateEndpointSubnetId : '', existingSubnets, 'privateEndpoints', vnetId, 'snet-pe')
var gatewaySubnetId = subnetIdFor(isNewSpoke, isNewSpoke ? newSpoke!.outputs.gatewaySubnetId : '', existingSubnets, 'gateway', vnetId, 'snet-aigw')
var jumpboxSubnetId = subnetIdFor(isNewSpoke, isNewSpoke ? newSpoke!.outputs.jumpboxSubnetId : '', existingSubnets, 'jumpbox', vnetId, 'snet-jumpbox')
var appsSubnetId = isNewSpoke ? newSpoke!.outputs.appsSubnetId : ''

// ---------------------------------------------------------------------------------------------------------------
// Network: hub peering and private DNS
// ---------------------------------------------------------------------------------------------------------------

var peer = hasHub && bool(spoke.?peerToHub ?? isNewSpoke)

module spokeToHub '../network/hub-peering.bicep' = if (peer) {
  name: 'peer-to-hub-${suffix}'
  scope: resourceGroup(networkRgName)
  dependsOn: [
    newSpoke
    rgNetwork
  ]
  params: {
    localVnetName: names.vnetName
    remoteVnetId: hubVnetId
  }
}

module hubToSpoke '../network/hub-peering.bicep' = if (peer) {
  name: 'peer-hub-${names.vnetName}'
  scope: resourceGroup(hasHub ? split(hubVnetId, '/')[2] : subscription().subscriptionId, hasHub ? split(hubVnetId, '/')[4] : names.aiRg)
  params: {
    localVnetName: hasHub ? last(split(hubVnetId, '/')) : ''
    remoteVnetId: vnetId
    peeringName: 'peer-to-${hubLinkName}'
  }
}

module dnsStandalone '../network/private-dns.bicep' = if (isStandalone) {
  name: 'private-dns-${suffix}'
  scope: rgNetwork
  params: {
    createZones: true
    spokeVnetId: vnetId
    tags: envTags
  }
}

module dnsHub '../network/private-dns.bicep' = if (hasHub) {
  name: 'private-dns-${names.vnetName}'
  scope: resourceGroup(hasHub ? split(hubDnsRgId, '/')[2] : subscription().subscriptionId, hasHub ? split(hubDnsRgId, '/')[4] : names.aiRg)
  params: {
    createZones: false
    spokeVnetId: vnetId
    linkVnet: isNewSpoke || bool(spoke.?linkDnsZones ?? true)
    linkName: 'link-${hubLinkName}'
    tags: envTags
  }
}

var zoneIds = isStandalone ? dnsStandalone!.outputs.zoneIds : dnsHub!.outputs.zoneIds

module jumpbox '../network/jumpbox.bicep' = if (bool(features.?jumpbox ?? false)) {
  name: 'jumpbox-${suffix}'
  scope: resourceGroup(networkRgName)
  dependsOn: [
    rgNetwork
    createdSubnets
  ]
  params: {
    vmName: names.jumpboxVm
    location: location
    tags: envTags
    subnetId: jumpboxSubnetId
    vmSize: jumpboxVmSize
    osDiskType: jumpboxOsDiskType
    adminUsername: jumpboxAdminUsername
    adminPassword: jumpboxAdminPassword
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Foundry: agent data, models account, agents account, private endpoints
// ---------------------------------------------------------------------------------------------------------------

module agentData '../data/agent-standard-setup.bicep' = {
  name: 'agent-data-${suffix}'
  scope: rgAi
  params: {
    namePrefix: resourcePrefix
    compactPrefix: compactResourcePrefix
    uniqueSuffix: suffix
    location: location
    tags: envTags
    searchSku: searchSku
    searchLocation: searchLocation
    cosmosLocation: cosmosLocation
    storageSku: environmentName == 'prod' ? 'Standard_ZRS' : 'Standard_LRS'
  }
}

module agentDataEndpoints '../security/private-networking.bicep' = {
  name: 'pe-agent-data-${suffix}'
  scope: resourceGroup(networkRgName)
  dependsOn: [
    rgNetwork
    createdSubnets
  ]
  params: {
    namePrefix: 'pe-${resourcePrefix}'
    location: location
    tags: envTags
    subnetId: peSubnetId
    zoneIds: zoneIds
    targets: [
      { name: 'cosmos', resourceId: agentData.outputs.cosmosId, groupId: 'Sql', dnsZoneKeys: [ 'cosmos' ] }
      { name: 'search', resourceId: agentData.outputs.searchId, groupId: 'searchService', dnsZoneKeys: [ 'search' ] }
      { name: 'st-agent-blob', resourceId: agentData.outputs.storageId, groupId: 'blob', dnsZoneKeys: [ 'blob' ] }
    ]
  }
}

module foundryModels '../core/foundry-models.bicep' = {
  name: 'foundry-models-${suffix}'
  scope: rgAi
  params: {
    accountName: names.modelsAccount
    location: location
    tags: envTags
    deployments: modelDeployments
    contentSafetySeverity: string(governance.?contentSafetySeverity ?? 'Medium')
    projectName: modelsProject ? string(names.?modelsProjectName ?? 'models') : ''
  }
}

module agentLandingZone '../core/agent-landing-zone.bicep' = {
  name: 'agent-lz-${suffix}'
  scope: rgAi
  dependsOn: [
    agentDataEndpoints
  ]
  params: {
    namePrefix: resourcePrefix
    accountNameOverride: names.agentsAccount
    compactPrefix: compactResourcePrefix
    uniqueSuffix: suffix
    location: location
    tags: envTags
    agentSubnetId: agentSubnetId
    appsSubnetId: appsSubnetId
    spokeVnetId: vnetId
    extraDnsLinkVnetIds: hasHub ? [ hubVnetId ] : []
    logAnalyticsWorkspaceId: logAnalyticsWorkspaceId
    cosmosName: agentData.outputs.cosmosName
    searchName: agentData.outputs.searchName
    storageName: agentData.outputs.storageName
    projectName: names.projectName
    deployContainerRegistry: bool(features.?containerRegistry ?? false)
    deployContainerAppsEnvironment: bool(features.?containerAppsEnvironment ?? false) && isNewSpoke
    keyVaultPurgeProtection: bool(features.?keyVaultPurgeProtection ?? false)
    projectUserGroupIds: []
  }
}

module platformEndpoints '../security/private-networking.bicep' = {
  name: 'pe-platform-${suffix}'
  scope: resourceGroup(networkRgName)
  dependsOn: [
    rgNetwork
    createdSubnets
  ]
  params: {
    namePrefix: 'pe-${resourcePrefix}'
    location: location
    tags: envTags
    subnetId: peSubnetId
    zoneIds: zoneIds
    targets: concat(
      [
        { name: 'aif-models', resourceId: foundryModels.outputs.accountId, groupId: 'account', dnsZoneKeys: foundryZoneKeys }
        { name: 'aif-agents', resourceId: agentLandingZone.outputs.accountId, groupId: 'account', dnsZoneKeys: foundryZoneKeys }
        { name: 'kv', resourceId: agentLandingZone.outputs.keyVaultId, groupId: 'vault', dnsZoneKeys: [ 'vault' ] }
      ],
      bool(features.?containerRegistry ?? false)
        ? [ { name: 'cr', resourceId: agentLandingZone.outputs.registryId, groupId: 'registry', dnsZoneKeys: [ 'acr' ] } ]
        : []
    )
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Gateway: a gateway of its own (perEnvironment) or the shared gateway
// ---------------------------------------------------------------------------------------------------------------

module ownGateway '../core/ai-gateway.bicep' = if (!isShared) {
  name: 'ai-gateway-${suffix}'
  scope: rgGateway
  // For an existing spoke, snet-aigw may be created by createdSubnets; gatewaySubnetId is only a string built from
  // the VNet ID, so it creates no dependency by itself.
  dependsOn: [
    createdSubnets
  ]
  params: {
    gatewayName: names.gatewayName
    location: location
    tags: envTags
    backendIdentityId: identities.outputs.gatewayBackendIdentityId
    integrationSubnetId: gatewaySubnetId
  }
}

module ownMcp '../tools/mcp-servers.bicep' = if (!isShared) {
  name: 'mcp-servers-${suffix}'
  scope: rgGateway
  params: {
    gatewayName: !isShared ? ownGateway!.outputs.gatewayName : ''
    servers: mcpServers
    callsPerMinutePerCaller: mcpCallsPerMinutePerCaller
  }
}

module ownBaseline '../governance/gateway-baseline.bicep' = if (!isShared) {
  name: 'gateway-baseline-${suffix}'
  scope: rgGateway
  params: {
    tokensPerMinutePerCaller: int(baseline.?tokensPerMinutePerCaller ?? 50000)
    requestsPerMinutePerCaller: int(baseline.?requestsPerMinutePerCaller ?? 300)
    costPerCallerPerDay: string(baseline.?costPerCallerPerDay ?? '20')
    contentSafetySeverity: string(baseline.?contentSafetySeverity ?? 'Medium')
    allowedClientCidrs: baseline.?allowedClientCidrs ?? []
  }
}

#disable-next-line BCP081
resource sharedGateway 'Microsoft.ApiManagement/aigateways@2026-11-01' existing = if (isShared) {
  name: string(gateway.name)
  scope: resourceGroup(gatewaySub, gatewayRg)
}

var gatewayName = isShared ? string(gateway.name) : names.gatewayName
#disable-next-line BCP081
var gatewayUrl = isShared ? 'https://${sharedGateway!.properties.frontend.defaultHostname}' : ownGateway!.outputs.gatewayUrl
var gatewayId = isShared ? sharedGateway!.id : ownGateway!.outputs.gatewayId
var mcpServerNames = isShared ? gateway.mcpServerNames : map(mcpServers, s => s.name)

module backendRbac '../security/backend-rbac.bicep' = {
  name: 'backend-rbac-${suffix}'
  scope: rgAi
  params: {
    foundryAccountName: foundryModels.outputs.accountName
    gatewayPrincipalIds: isShared
      ? gateway.backendPrincipalIds
      : [ identities.outputs.gatewayBackendPrincipalId, ownGateway!.outputs.gatewayPrincipalId ]
  }
}

module modelProvider '../core/model-provider.bicep' = {
  name: 'model-provider-${environmentName}-${suffix}'
  scope: resourceGroup(gatewaySub, gatewayRg)
  dependsOn: [
    backendRbac
    ownGateway
  ]
  params: {
    gatewayName: gatewayName
    providerName: providerName
    foundryEndpoint: foundryModels.outputs.endpoint
    foundryAccountId: foundryModels.outputs.accountId
    backendIdentityClientId: isShared ? string(gateway.backendClientId) : identities.outputs.gatewayBackendClientId
    deployments: modelDeployments
    deploymentIds: foundryModels.outputs.deploymentIds
    tokensPerMinutePerCaller: int(governance.?tokensPerMinutePerCaller ?? 20000)
    contentSafetySeverity: string(governance.?contentSafetySeverity ?? 'Medium')
  }
}

module aliases '../core/model-aliases.bicep' = {
  name: 'model-aliases-${environmentName}-${suffix}'
  scope: resourceGroup(gatewaySub, gatewayRg)
  params: {
    gatewayName: gatewayName
    modelIds: modelProvider.outputs.modelIds
    primaryModel: models.primary.deploymentName
    failoverModel: models.failover.deploymentName
    embeddingsModel: models.embeddings.deploymentName
    tinyTestModel: testAliases ? tinyTestDeployment.deploymentName : ''
    tokensPerDayPerCaller: int(governance.?tokensPerDayPerCaller ?? 1000000)
    costPerCallerPerDay: string(governance.?costPerCallerPerDay ?? '5')
    testAliases: testAliases
    aliasSuffix: aliasSuffix
    primaryModelName: models.primary.modelName
    failoverModelName: models.failover.modelName
    additionalModels: map(additionalModels, m => { deploymentName: m.deploymentName, modelName: m.modelName })
    autoModelSelection: autoModelSelection
    autoObjective: any(autoModelSelectionSettings.?objective ?? 'Balanced')
    autoPrecedence: any(autoModelSelectionSettings.?precedence ?? 'modelFirst')
  }
}

var principalsForRuntime = concat(
  map(runtimePrincipals, p => {
    principalId: string(p.objectId)
    principalType: string(p.?type ?? 'User')
  }),
  [
    { principalId: identities.outputs.workloadPrincipalId, principalType: 'ServicePrincipal' }
  ],
  bool(features.?gatewayConnection ?? false)
    ? [ { principalId: agentLandingZone.outputs.projectPrincipalId, principalType: 'ServicePrincipal' } ]
    : []
)

module runtimeRbac '../security/runtime-rbac.bicep' = {
  name: 'runtime-rbac-${environmentName}-${suffix}'
  scope: resourceGroup(gatewaySub, gatewayRg)
  dependsOn: [
    ownMcp
  ]
  params: {
    gatewayName: gatewayName
    principals: any(principalsForRuntime)
    scopeToAssets: isShared
    aliasNames: aliases.outputs.aliasNames
    mcpServerNames: mcpServerNames
  }
}

// People listed in runtimePrincipals also build agents in the project.
module projectUsers '../security/foundry-project-users.bicep' = {
  name: 'project-users-${suffix}'
  scope: rgAi
  params: {
    accountName: agentLandingZone.outputs.accountName
    principals: any(map(runtimePrincipals, p => {
      principalId: string(p.objectId)
      principalType: string(p.?type ?? 'User')
    }))
  }
}

// With features.modelsProject, the same people also work in the models project (playground, evaluations).
module modelsProjectUsers '../security/foundry-project-users.bicep' = if (modelsProject) {
  name: 'models-project-users-${suffix}'
  scope: rgAi
  params: {
    accountName: foundryModels.outputs.accountName
    principals: any(map(runtimePrincipals, p => {
      principalId: string(p.objectId)
      principalType: string(p.?type ?? 'User')
    }))
  }
}

module gatewayConnection '../integration/agent-gateway-connection.bicep' = if (bool(features.?gatewayConnection ?? false)) {
  name: 'agent-gateway-connection-${suffix}'
  scope: rgAi
  dependsOn: [
    runtimeRbac
  ]
  params: {
    accountName: agentLandingZone.outputs.accountName
    projectName: agentLandingZone.outputs.projectName
    gatewayId: gatewayId
    gatewayUrl: gatewayUrl
    // The gateway's own region: a shared gateway can be in another region than this environment.
    gatewayLocation: isShared ? sharedGateway!.location : location
    aliases: concat([
      {
        alias: aliases.outputs.chatAlias
        modelName: models.primary.modelName
        modelVersion: models.primary.modelVersion
      }
    ], autoModelSelection ? [
      {
        alias: aliases.outputs.autoAlias
        modelName: models.primary.modelName
        modelVersion: models.primary.modelVersion
      }
    ] : [])
  }
}

module tracing '../integration/project-appinsights-connection.bicep' = {
  name: 'project-tracing-${suffix}'
  scope: rgAi
  params: {
    accountName: agentLandingZone.outputs.accountName
    projectName: agentLandingZone.outputs.projectName
    appInsightsId: appInsights.outputs.id
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Diagnostics and budget
// ---------------------------------------------------------------------------------------------------------------

module diagnostics '../observability/diagnostic-settings.bicep' = {
  name: 'diagnostics-ai-${suffix}'
  scope: rgAi
  dependsOn: [
    platformEndpoints
  ]
  params: {
    logAnalyticsWorkspaceId: logAnalyticsWorkspaceId
    cognitiveAccountNames: [
      foundryModels.outputs.accountName
      agentLandingZone.outputs.accountName
    ]
    keyVaultName: agentLandingZone.outputs.keyVaultName
    cosmosName: agentData.outputs.cosmosName
    searchName: agentData.outputs.searchName
    storageName: agentData.outputs.storageName
    registryName: bool(features.?containerRegistry ?? false) ? last(split(agentLandingZone.outputs.registryId, '/')) : ''
  }
}

module budget '../governance/cost-budgets.bicep' = {
  name: 'budget-${environmentName}-${suffix}'
  params: {
    budgetName: 'budget-${resourcePrefix}'
    amount: int(governance.?monthlyBudget ?? 0)
    contactEmails: budgetContactEmails
    environmentTag: environmentName
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Outputs (scripts/Invoke-SmokeTest.ps1 reads them)
// ---------------------------------------------------------------------------------------------------------------

output ENVIRONMENT_NAME string = environmentName
output AZURE_LOCATION string = location
output NETWORK_MODE string = isStandalone ? 'standalone' : 'hubSpoke'
output GATEWAY_PLACEMENT string = string(gateway.placement)
output RG_NETWORK string = networkRgName
output RG_AI string = rgAi.name
output RG_OPS string = rgOps.name
output RG_GATEWAY string = gatewayRg
output AI_GATEWAY_NAME string = gatewayName
output AI_GATEWAY_ID string = gatewayId
output AI_GATEWAY_URL string = gatewayUrl
output AI_GATEWAY_MODELS_ENDPOINT string = '${gatewayUrl}/default/models/openai/v1'
output AI_GATEWAY_PRINCIPAL_ID string = isShared ? '' : ownGateway!.outputs.gatewayPrincipalId
output AI_GATEWAY_ALIASES array = aliases.outputs.aliasNames
output AI_GATEWAY_CHAT_ALIAS string = aliases.outputs.chatAlias
output AI_GATEWAY_AUTO_ALIAS string = aliases.outputs.autoAlias
output AI_GATEWAY_ALIAS_SUFFIX string = aliasSuffix
output AI_GATEWAY_MCP_ENDPOINTS object = toObject(mcpServerNames, n => n, n => '${gatewayUrl}/default/toolservers/${n}/mcp')
output AI_GATEWAY_BASELINE_POLICIES array = isShared ? [] : ownBaseline!.outputs.policies
output FOUNDRY_MODELS_ACCOUNT string = foundryModels.outputs.accountName
output FOUNDRY_MODELS_ENDPOINT string = foundryModels.outputs.endpoint
output FOUNDRY_MODELS_PROJECT_ENDPOINT string = foundryModels.outputs.projectEndpoint
output FOUNDRY_AGENTS_ACCOUNT string = agentLandingZone.outputs.accountName
output FOUNDRY_PROJECT_NAME string = agentLandingZone.outputs.projectName
output FOUNDRY_PROJECT_ENDPOINT string = agentLandingZone.outputs.projectEndpoint
output FOUNDRY_GATEWAY_CONNECTION string = bool(features.?gatewayConnection ?? false) ? gatewayConnection!.outputs.connectionName : ''
output APPLICATION_INSIGHTS_ID string = appInsights.outputs.id
output KEY_VAULT_NAME string = agentLandingZone.outputs.keyVaultName
output SPOKE_VNET_ID string = vnetId
output FIREWALL_PRIVATE_IP string = firewallIp
output TEST_ALIASES_ENABLED bool = testAliases
output PROJECT_PRINCIPAL_ID string = agentLandingZone.outputs.projectPrincipalId
output WORKLOAD_PRINCIPAL_ID string = identities.outputs.workloadPrincipalId
output JUMPBOX_VM string = bool(features.?jumpbox ?? false) ? names.jumpboxVm : ''
