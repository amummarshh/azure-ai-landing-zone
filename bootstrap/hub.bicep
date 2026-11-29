// Prerequisite hub for hubSpoke mode, in the connectivity subscription. Skip it if your platform team already runs
// a hub: pass that hub's VNet, firewall IP and DNS zone resource group to params/*.bicepparam instead.
//
//   rg-hub-<region>
//     vnet-hub-<region>      10.0.0.0/22
//       AzureFirewallSubnet            10.0.0.0/26    firewall at 10.0.0.4
//       AzureFirewallManagementSubnet  10.0.0.64/26   Basic firewall only
//       AzureBastionSubnet             10.0.0.128/26
//       snet-devops-pool               10.0.1.0/26    Managed DevOps Pool agents, egress through a NAT gateway
//     Azure Firewall + policy, Azure Bastion, NAT gateway, Log Analytics for hub logs
//     Private DNS zones for every landing zone private endpoint, linked to the hub VNet
//       (each spoke deployment links them to its own VNet)
//
// Deploy:
//   az deployment sub create --subscription <connectivity-sub> -l eastus2 -f bootstrap/hub.bicep -p bootstrap/hub.bicepparam
targetScope = 'subscription'

import { privateDnsZoneNames } from '../infra/modules/dns-zones.bicep'

@description('Region of the hub. Use the landing zone region.')
param location string

@description('Hub address space.')
param hubAddressSpace string = '10.0.0.0/22'

@description('Address ranges of the spokes that may egress through the hub firewall.')
param spokeAddressRanges string[] = [
  '10.10.0.0/16'
]

@description('Jumpbox subnets of the spokes, allowed to browse the Azure and Foundry portals.')
param jumpboxSubnetRanges string[] = [
  '10.10.4.192/27'
  '10.11.4.192/27'
]

@description('Firewall SKU. Basic for dev, Standard or Premium for production.')
@allowed([
  'Basic'
  'Standard'
  'Premium'
])
param firewallSku string = 'Basic'

@description('Tags.')
param tags object = {
  workload: 'connectivity-hub'
}

var regionShort = {
  eastus: 'eus'
  eastus2: 'eus2'
}[?location] ?? location
var hubName = 'hub-${regionShort}'

var subnets = {
  firewall: cidrSubnet(hubAddressSpace, 26, 0)
  firewallManagement: cidrSubnet(hubAddressSpace, 26, 1)
  bastion: cidrSubnet(hubAddressSpace, 26, 2)
  devopsPool: cidrSubnet(hubAddressSpace, 26, 4)
}

resource rg 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: 'rg-${hubName}'
  location: location
  tags: tags
}

module hub 'modules/hub-network.bicep' = {
  name: 'hub-network'
  scope: rg
  params: {
    hubName: hubName
    location: location
    tags: tags
    addressSpace: hubAddressSpace
    subnets: subnets
    zoneNames: map(objectKeys(privateDnsZoneNames), key => privateDnsZoneNames[key])
  }
}

module firewall '../infra/network/firewall.bicep' = {
  name: 'hub-firewall'
  scope: rg
  params: {
    firewallName: 'afw-${hubName}'
    location: location
    tags: tags
    skuTier: firewallSku
    firewallSubnetId: hub.outputs.firewallSubnetId
    managementSubnetId: hub.outputs.firewallManagementSubnetId
    sourceAddressRanges: spokeAddressRanges
    adminBrowsingSourceRanges: jumpboxSubnetRanges
    logAnalyticsWorkspaceId: hub.outputs.logAnalyticsWorkspaceId
  }
}

module bastion '../infra/network/bastion.bicep' = {
  name: 'hub-bastion'
  scope: rg
  params: {
    bastionName: 'bas-${hubName}'
    location: location
    tags: tags
    bastionSubnetId: hub.outputs.bastionSubnetId
    skuName: 'Basic'
  }
}

output HUB_RESOURCE_GROUP string = rg.name
output HUB_RESOURCE_GROUP_ID string = rg.id
output HUB_VNET_ID string = hub.outputs.vnetId
output HUB_FIREWALL_PRIVATE_IP string = firewall.outputs.firewallPrivateIp
output HUB_DEVOPS_POOL_SUBNET_ID string = hub.outputs.devopsPoolSubnetId
output HUB_NAT_PUBLIC_IP string = hub.outputs.natPublicIp
