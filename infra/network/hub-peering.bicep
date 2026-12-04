// One direction of a VNet peering. The environment and platform layers deploy it twice: spoke to hub in the spoke's
// resource group, and hub to spoke in the hub's resource group (another subscription is fine).
targetScope = 'resourceGroup'

@description('Name of the local VNet in this resource group.')
param localVnetName string

@description('Resource ID of the remote VNet.')
param remoteVnetId string

@description('Peering name. On the hub side it must be unique per remote VNet: two spokes with the same VNet name in other subscriptions need different peering names.')
param peeringName string = 'peer-to-${last(split(remoteVnetId, '/'))}'

@description('Allow traffic forwarded by the remote side, for example by the hub firewall.')
param allowForwardedTraffic bool = true

resource localVnet 'Microsoft.Network/virtualNetworks@2024-05-01' existing = {
  name: localVnetName
}

resource peering 'Microsoft.Network/virtualNetworks/virtualNetworkPeerings@2024-05-01' = {
  parent: localVnet
  name: peeringName
  properties: {
    remoteVirtualNetwork: {
      id: remoteVnetId
    }
    allowVirtualNetworkAccess: true
    allowForwardedTraffic: allowForwardedTraffic
    allowGatewayTransit: false
    useRemoteGateways: false
  }
}

output peeringId string = peering.id
