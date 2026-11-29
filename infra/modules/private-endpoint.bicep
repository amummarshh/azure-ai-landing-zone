// One private endpoint plus its DNS zone group. Called by security/private-networking.bicep for every target.
targetScope = 'resourceGroup'

@description('Private endpoint name.')
param name string

@description('Region. Must match the subnet.')
param location string = resourceGroup().location

@description('Tags.')
param tags object = {}

@description('Resource ID of the private endpoint subnet.')
param subnetId string

@description('Resource ID of the target resource.')
param targetResourceId string

@description('Private link group ID of the target.')
param groupId string

@description('Resource IDs of the private DNS zones to register in.')
param privateDnsZoneIds string[]

resource privateEndpoint 'Microsoft.Network/privateEndpoints@2024-05-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    subnet: {
      id: subnetId
    }
    customNetworkInterfaceName: 'nic-${name}'
    privateLinkServiceConnections: [
      {
        name: groupId
        properties: {
          privateLinkServiceId: targetResourceId
          groupIds: [
            groupId
          ]
        }
      }
    ]
  }
}

resource dnsZoneGroup 'Microsoft.Network/privateEndpoints/privateDnsZoneGroups@2024-05-01' = {
  parent: privateEndpoint
  name: 'default'
  properties: {
    privateDnsZoneConfigs: [for zoneId in privateDnsZoneIds: {
      name: replace(last(split(zoneId, '/')), '.', '-')
      properties: {
        privateDnsZoneId: zoneId
      }
    }]
  }
}

output privateEndpointId string = privateEndpoint.id
