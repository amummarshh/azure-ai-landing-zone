// Layer 2: connectivity (new hub). Deployed only when hub.mode = new.
//   - Hub VNet, private DNS zones, Azure Firewall with the landing zone egress rules, Azure Bastion
//   - The AI Gateway subnet in the hub when aiGateway.placement = hub
// Firewall sources are every environment's spoke, the AI Gateway subnet and (dedicated placement) the gateway VNet.
targetScope = 'subscription'

param location string
param resourceGroupName string
param vnetName string
param addressSpace string
param firewallName string
@allowed([
  'Basic'
  'Standard'
  'Premium'
])
param firewallSku string = 'Basic'

@description('Service tags the spokes and the AI Gateway may reach on TCP 443 through the firewall (config: firewall.azureServiceTags).')
@minLength(1)
param firewallAzureServiceTags string[]

@description('Let the jumpbox subnets browse any website through the firewall (config: firewall.jumpboxInternetAccess).')
param firewallJumpboxInternetAccess bool = true

@description('Translate the source address of traffic to private addresses (config: firewall.snatPrivateTraffic). Needed for a dedicated AI Gateway and for a jumpbox reaching other spokes.')
param firewallSnatPrivateTraffic bool = false
param bastionName string
@allowed([
  'Basic'
  'Standard'
])
param bastionSku string = 'Basic'

@description('AI Gateway subnet in the hub (placement = hub). Empty name adds none.')
param gatewaySubnetName string = ''
param gatewaySubnetPrefix string = ''

@description('Address spaces of every spoke that egresses through this hub.')
param spokeAddressRanges string[]

@description('Address ranges of the AI Gateway subnet(s): the hub subnet or the dedicated gateway VNet.')
param gatewayAddressRanges string[] = []

@description('AI Gateway private routing subnets (hub, dedicated or per-environment): the only sources that may reach the managed Redis of the gateway on TCP 6380.')
param gatewayRedisSourceRanges string[] = []

@description('Jumpbox subnets of the spokes: they may browse the Azure and Foundry portals and reach every spoke.')
param jumpboxSubnetRanges string[] = []

@description('Log Analytics workspace for firewall logs.')
param logAnalyticsWorkspaceId string

param tags object = {}

resource rg 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: resourceGroupName
  location: location
  tags: tags
}

module hubVnet '../network/hub-vnet.bicep' = {
  name: 'hub-vnet'
  scope: rg
  params: {
    vnetName: vnetName
    location: location
    addressSpace: addressSpace
    gatewaySubnetName: gatewaySubnetName
    gatewaySubnetPrefix: gatewaySubnetPrefix
    tags: tags
  }
}

var lateralRules = concat(
  empty(jumpboxSubnetRanges)
    ? []
    : [
        {
          name: 'jumpbox-to-spokes'
          sourceAddresses: jumpboxSubnetRanges
          destinationAddresses: spokeAddressRanges
          destinationPorts: [ '443', '3389' ]
        }
      ],
  empty(gatewayAddressRanges)
    ? []
    : [
        {
          name: 'aigw-to-spoke-private-endpoints'
          sourceAddresses: gatewayAddressRanges
          destinationAddresses: spokeAddressRanges
          destinationPorts: [ '443' ]
        }
      ]
)

module firewall '../network/firewall.bicep' = {
  name: 'hub-firewall'
  scope: rg
  params: {
    firewallName: firewallName
    location: location
    tags: tags
    skuTier: firewallSku
    firewallSubnetId: hubVnet.outputs.firewallSubnetId
    managementSubnetId: hubVnet.outputs.firewallManagementSubnetId
    sourceAddressRanges: concat(spokeAddressRanges, gatewayAddressRanges)
    gatewaySourceRanges: gatewayRedisSourceRanges
    allowedServiceTags: firewallAzureServiceTags
    jumpboxInternetAccess: firewallJumpboxInternetAccess
    snatPrivateTraffic: firewallSnatPrivateTraffic
    adminBrowsingSourceRanges: jumpboxSubnetRanges
    lateralRules: lateralRules
    logAnalyticsWorkspaceId: logAnalyticsWorkspaceId
  }
}

module bastion '../network/bastion.bicep' = {
  name: 'hub-bastion'
  scope: rg
  params: {
    bastionName: bastionName
    location: location
    tags: tags
    bastionSubnetId: hubVnet.outputs.bastionSubnetId
    skuName: bastionSku
  }
}

output vnetId string = hubVnet.outputs.vnetId
output firewallPrivateIp string = firewall.outputs.firewallPrivateIp
output firewallId string = firewall.outputs.firewallId
output gatewaySubnetId string = hubVnet.outputs.gatewaySubnetId
output dnsZonesResourceGroupId string = rg.id
