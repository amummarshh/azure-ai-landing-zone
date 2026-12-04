// Dedicated VNet for a shared AI Gateway (aiGateway.placement = dedicated):
//   snet-aigw  /24 #0  gateway private routing (Microsoft.App/environments), 0.0.0.0/0 to the hub firewall
//   snet-pe    /24 #1  private endpoints (for example the gateway's inbound private endpoint)
targetScope = 'resourceGroup'

param vnetName string
param location string = resourceGroup().location
param addressSpace string
param gatewaySubnetName string = 'snet-aigw'
param gatewaySubnetPrefix string = cidrSubnet(addressSpace, 24, 0)
@description('Hub firewall IP. Empty adds no route table.')
param firewallPrivateIp string = ''
param tags object = {}

resource nsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: 'nsg-${vnetName}-${gatewaySubnetName}'
  location: location
  tags: tags
  properties: {
    securityRules: []
  }
}

resource nsgPe 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: 'nsg-${vnetName}-snet-pe'
  location: location
  tags: tags
  properties: {
    securityRules: []
  }
}

resource routes 'Microsoft.Network/routeTables@2024-05-01' = if (!empty(firewallPrivateIp)) {
  name: 'rt-${vnetName}'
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
          nextHopIpAddress: firewallPrivateIp
        }
      }
    ]
  }
}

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
    subnets: [
      {
        name: gatewaySubnetName
        properties: {
          addressPrefix: gatewaySubnetPrefix
          networkSecurityGroup: { id: nsg.id }
          routeTable: empty(firewallPrivateIp) ? null : { id: routes.id }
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
      {
        name: 'snet-pe'
        properties: {
          addressPrefix: cidrSubnet(addressSpace, 24, 1)
          networkSecurityGroup: { id: nsgPe.id }
          defaultOutboundAccess: false
        }
      }
    ]
  }
}

output vnetId string = vnet.id
output gatewaySubnetId string = '${vnet.id}/subnets/${gatewaySubnetName}'
output privateEndpointSubnetId string = '${vnet.id}/subnets/snet-pe'
