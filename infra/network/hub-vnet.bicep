// Hub VNet for the connectivity layer, carved from one address space:
//   AzureFirewallSubnet            /26 #0  (firewall at .4)
//   AzureFirewallManagementSubnet  /26 #1  (Basic firewall)
//   AzureBastionSubnet             /26 #2
//   snet-aigw (optional)           /24 #1  AI Gateway private routing, when aiGateway.placement = hub
// plus the private DNS zones for every landing zone private endpoint, linked to the hub. Each environment links the
// same zones to its spoke.
targetScope = 'resourceGroup'

import { privateDnsZoneNames } from '../modules/dns-zones.bicep'

param vnetName string
param location string = resourceGroup().location
param addressSpace string
param tags object = {}

@description('AI Gateway subnet in the hub: name and prefix. Empty name adds none.')
param gatewaySubnetName string = ''
param gatewaySubnetPrefix string = ''

var firewallSubnet = cidrSubnet(addressSpace, 26, 0)
var firewallIp = cidrHost(firewallSubnet, 3)
var withGateway = !empty(gatewaySubnetName)

resource gatewayNsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = if (withGateway) {
  name: 'nsg-${vnetName}-${gatewaySubnetName}'
  location: location
  tags: tags
  properties: {
    securityRules: []
  }
}

resource gatewayRoutes 'Microsoft.Network/routeTables@2024-05-01' = if (withGateway) {
  name: 'rt-${vnetName}-${gatewaySubnetName}'
  location: location
  tags: tags
  properties: {
    disableBgpRoutePropagation: true
    routes: [
      {
        name: 'default-to-firewall'
        properties: {
          addressPrefix: '0.0.0.0/0'
          nextHopType: 'VirtualAppliance'
          nextHopIpAddress: firewallIp
        }
      }
    ]
  }
}

var baseSubnets = [
  {
    name: 'AzureFirewallSubnet'
    properties: {
      addressPrefix: firewallSubnet
    }
  }
  {
    name: 'AzureFirewallManagementSubnet'
    properties: {
      addressPrefix: cidrSubnet(addressSpace, 26, 1)
    }
  }
  {
    name: 'AzureBastionSubnet'
    properties: {
      addressPrefix: cidrSubnet(addressSpace, 26, 2)
    }
  }
]

var gatewaySubnets = withGateway
  ? [
      {
        name: gatewaySubnetName
        properties: {
          addressPrefix: gatewaySubnetPrefix
          networkSecurityGroup: { id: gatewayNsg.id }
          routeTable: { id: gatewayRoutes.id }
          defaultOutboundAccess: false
          delegations: [
            {
              name: 'Microsoft.App.environments'
              properties: {
                serviceName: 'Microsoft.App/environments'
              }
            }
          ]
        }
      }
    ]
  : []

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: vnetName
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [
        addressSpace
      ]
    }
    subnets: concat(baseSubnets, gatewaySubnets)
  }
}

var zoneNames = map(objectKeys(privateDnsZoneNames), key => privateDnsZoneNames[key])

resource zones 'Microsoft.Network/privateDnsZones@2024-06-01' = [for zone in zoneNames: {
  name: zone
  location: 'global'
  tags: tags
}]

resource zoneLinks 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = [for (zone, i) in zoneNames: {
  parent: zones[i]
  name: 'link-${vnet.name}'
  location: 'global'
  properties: {
    registrationEnabled: false
    virtualNetwork: {
      id: vnet.id
    }
  }
}]

output vnetId string = vnet.id
output firewallIp string = firewallIp
output firewallSubnetId string = '${vnet.id}/subnets/AzureFirewallSubnet'
output firewallManagementSubnetId string = '${vnet.id}/subnets/AzureFirewallManagementSubnet'
output bastionSubnetId string = '${vnet.id}/subnets/AzureBastionSubnet'
output gatewaySubnetId string = withGateway ? '${vnet.id}/subnets/${gatewaySubnetName}' : ''
