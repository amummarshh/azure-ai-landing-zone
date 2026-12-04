// Layer 3: AI platform (shared AI Gateway). Deployed when aiGateway.placement is hub or dedicated.
//   placement = hub        the gateway's private routing subnet is in the hub VNet (created by the connectivity
//                          layer for a new hub, or here for an existing hub)
//   placement = dedicated  the gateway gets its own VNet (new or existing), peered to the hub and routed through
//                          the hub firewall
// Also: the gateway's user-assigned backend identity, the MCP servers, and the gateway-wide baseline policy list.
// Each environment layer then adds its own model provider, aliases and roles to this gateway.
targetScope = 'subscription'

import { mcpServer } from '../modules/types.bicep'

param location string
param resourceGroupName string
param gatewayName string

@allowed([
  'hub'
  'dedicated'
])
param placement string

@description('Subnet for the gateway private routing.')
param subnetName string
param subnetPrefix string

@description('hub placement: create the subnet in an existing hub VNet (false when the connectivity layer made it).')
param createSubnetInExistingVnet bool = false

@description('Existing VNet that receives the subnet (existing hub, or existing dedicated VNet).')
param existingVnetId string = ''

@description('dedicated placement with a new VNet: name and address space. The 2nd /24 is for private endpoints.')
param dedicatedVnetName string = ''
param dedicatedAddressSpace string = ''

@description('Hub details, for routing, peering and DNS zone links.')
param hubVnetId string = ''
param hubFirewallIp string = ''
param hubDnsZonesResourceGroupId string = ''

@description('MCP servers federated behind the gateway.')
param mcpServers mcpServer[]
param mcpCallsPerMinutePerCaller int

@description('Gateway-wide baseline policies.')
param tokensPerMinutePerCaller int
param requestsPerMinutePerCaller int
param costPerCallerPerDay string
param contentSafetySeverity string
param allowedClientCidrs string[] = []

param tags object = {}

var dedicatedNew = placement == 'dedicated' && !empty(dedicatedVnetName)

// ARM evaluates the scope of a module even when its condition is false, and split('', '/')[2] fails. So each scope
// below falls back to this subscription and resource group when its resource ID is empty.
func scopeSub(resourceId string) string => empty(resourceId) ? subscription().subscriptionId : split(resourceId, '/')[2]
func scopeRg(resourceId string, fallback string) string => empty(resourceId) ? fallback : split(resourceId, '/')[4]

resource rg 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: resourceGroupName
  location: location
  tags: tags
}

// ---- Network -----------------------------------------------------------------------------------------------------

module subnetInExistingVnet '../network/subnet.bicep' = if (createSubnetInExistingVnet) {
  name: 'aigw-subnet-${uniqueString(existingVnetId, subnetName)}'
  scope: resourceGroup(scopeSub(existingVnetId), scopeRg(existingVnetId, resourceGroupName))
  params: {
    vnetName: empty(existingVnetId) ? 'none' : last(split(existingVnetId, '/'))
    subnetName: subnetName
    addressPrefix: subnetPrefix
    location: location
    delegation: 'Microsoft.App/environments'
    defaultRouteNextHopIp: hubFirewallIp
    tags: tags
  }
}

module dedicatedVnet '../network/gateway-vnet.bicep' = if (dedicatedNew) {
  name: 'aigw-vnet'
  scope: rg
  params: {
    vnetName: dedicatedVnetName
    location: location
    addressSpace: dedicatedAddressSpace
    gatewaySubnetName: subnetName
    gatewaySubnetPrefix: subnetPrefix
    firewallPrivateIp: hubFirewallIp
    tags: tags
  }
}

module peerToHub '../network/hub-peering.bicep' = if (dedicatedNew && !empty(hubVnetId)) {
  name: 'aigw-peer-to-hub'
  scope: rg
  params: {
    localVnetName: dedicatedVnetName
    remoteVnetId: hubVnetId
  }
  dependsOn: [
    dedicatedVnet
  ]
}

module peerFromHub '../network/hub-peering.bicep' = if (dedicatedNew && !empty(hubVnetId)) {
  name: 'aigw-peer-from-hub-${uniqueString(gatewayName)}'
  scope: resourceGroup(scopeSub(hubVnetId), scopeRg(hubVnetId, resourceGroupName))
  params: {
    localVnetName: last(split(hubVnetId, '/'))
    remoteVnetId: dedicatedNew ? dedicatedVnet!.outputs.vnetId : ''
  }
}

module dnsLinks '../network/private-dns.bicep' = if (dedicatedNew && !empty(hubDnsZonesResourceGroupId)) {
  name: 'aigw-dns-links-${uniqueString(gatewayName)}'
  scope: resourceGroup(scopeSub(hubDnsZonesResourceGroupId), scopeRg(hubDnsZonesResourceGroupId, resourceGroupName))
  params: {
    createZones: false
    spokeVnetId: dedicatedNew ? dedicatedVnet!.outputs.vnetId : ''
    tags: tags
  }
}

var vnetIdForSubnet = dedicatedNew ? dedicatedVnet!.outputs.vnetId : (!empty(existingVnetId) ? existingVnetId : hubVnetId)
var gatewaySubnetId = '${vnetIdForSubnet}/subnets/${subnetName}'

// ---- Gateway -----------------------------------------------------------------------------------------------------

module identities '../core/identities.bicep' = {
  name: 'aigw-identities'
  scope: rg
  params: {
    namePrefix: gatewayName
    location: location
    tags: tags
  }
}

module gateway '../core/ai-gateway.bicep' = {
  name: 'aigw-${gatewayName}'
  scope: rg
  dependsOn: [
    subnetInExistingVnet
    dedicatedVnet
  ]
  params: {
    gatewayName: gatewayName
    location: location
    tags: tags
    backendIdentityId: identities.outputs.gatewayBackendIdentityId
    integrationSubnetId: gatewaySubnetId
  }
}

module mcp '../tools/mcp-servers.bicep' = {
  name: 'aigw-mcp-servers'
  scope: rg
  params: {
    gatewayName: gateway.outputs.gatewayName
    servers: mcpServers
    callsPerMinutePerCaller: mcpCallsPerMinutePerCaller
  }
}

module baseline '../governance/gateway-baseline.bicep' = {
  name: 'aigw-baseline'
  scope: rg
  params: {
    tokensPerMinutePerCaller: tokensPerMinutePerCaller
    requestsPerMinutePerCaller: requestsPerMinutePerCaller
    costPerCallerPerDay: costPerCallerPerDay
    contentSafetySeverity: contentSafetySeverity
    allowedClientCidrs: allowedClientCidrs
  }
}

output gatewayId string = gateway.outputs.gatewayId
output gatewayName string = gateway.outputs.gatewayName
output gatewayUrl string = gateway.outputs.gatewayUrl
output gatewayModelsEndpoint string = gateway.outputs.modelsEndpoint
output gatewayPrincipalId string = gateway.outputs.gatewayPrincipalId
output gatewayResourceGroup string = rg.name
output backendIdentityPrincipalId string = identities.outputs.gatewayBackendPrincipalId
output backendIdentityClientId string = identities.outputs.gatewayBackendClientId
output gatewaySubnetId string = gatewaySubnetId
output gatewayVnetId string = vnetIdForSubnet
output mcpEndpoints object = mcp.outputs.mcpEndpoints
output mcpServerNames array = [for s in mcpServers: s.name]
output baselinePolicies array = baseline.outputs.policies
