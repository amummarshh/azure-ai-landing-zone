// Adds one subnet to an existing VNet (a customer's hub or spoke), with an optional NSG, route table and delegation.
// Used only for VNets this landing zone doesn't own; never changes the VNet's address space or other subnets.
targetScope = 'resourceGroup'

@description('Name of the existing VNet in this resource group.')
param vnetName string

@description('Subnet name.')
param subnetName string

@description('Subnet address prefix. Must be free inside the VNet.')
param addressPrefix string

@description('Region, for the NSG and route table.')
param location string = resourceGroup().location

@description('Service to delegate the subnet to, for example Microsoft.App/environments. Empty for none.')
param delegation string = ''

@description('Create an NSG for the subnet.')
param createNsg bool = true

@description('Firewall IP to route 0.0.0.0/0 to. Empty adds no route table.')
param defaultRouteNextHopIp string = ''

@description('Private endpoint network policies.')
param privateEndpointNetworkPolicies string = 'Enabled'

param tags object = {}

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' existing = {
  name: vnetName
}

resource nsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = if (createNsg) {
  name: 'nsg-${vnetName}-${subnetName}'
  location: location
  tags: tags
  properties: {
    securityRules: []
  }
}

resource routeTable 'Microsoft.Network/routeTables@2024-05-01' = if (!empty(defaultRouteNextHopIp)) {
  name: 'rt-${vnetName}-${subnetName}'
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
          nextHopIpAddress: defaultRouteNextHopIp
        }
      }
    ]
  }
}

resource subnet 'Microsoft.Network/virtualNetworks/subnets@2024-05-01' = {
  parent: vnet
  name: subnetName
  properties: {
    addressPrefix: addressPrefix
    networkSecurityGroup: createNsg ? { id: nsg.id } : null
    routeTable: empty(defaultRouteNextHopIp) ? null : { id: routeTable.id }
    delegations: empty(delegation) ? [] : [
      {
        name: replace(delegation, '/', '.')
        properties: {
          serviceName: delegation
        }
      }
    ]
    privateEndpointNetworkPolicies: privateEndpointNetworkPolicies
    defaultOutboundAccess: false
  }
}

output id string = subnet.id
