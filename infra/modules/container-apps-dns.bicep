// Private DNS for an internal Container Apps environment: a zone named after its default domain with a wildcard
// record to its static IP, linked to the given VNets.
targetScope = 'resourceGroup'

@description('Default domain of the environment.')
param defaultDomain string

@description('Static IP of the environment.')
param staticIp string

@description('VNets to link.')
param linkVnetIds string[]

@description('Tags.')
param tags object = {}

resource zone 'Microsoft.Network/privateDnsZones@2024-06-01' = {
  name: defaultDomain
  location: 'global'
  tags: tags
}

resource wildcard 'Microsoft.Network/privateDnsZones/A@2024-06-01' = {
  parent: zone
  name: '*'
  properties: {
    ttl: 300
    aRecords: [
      {
        ipv4Address: staticIp
      }
    ]
  }
}

resource links 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = [for vnetId in linkVnetIds: {
  parent: zone
  name: 'link-${last(split(vnetId, '/'))}'
  location: 'global'
  properties: {
    registrationEnabled: false
    virtualNetwork: {
      id: vnetId
    }
  }
}]
