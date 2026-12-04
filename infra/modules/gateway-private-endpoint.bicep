// Inbound private endpoint for the AI Gateway (lab 18, preview). Its private DNS zone follows the gateway's host
// name, for example privatelink.eastus-01.ai.gateway.azure.com, so this module takes the host name as a parameter.
targetScope = 'resourceGroup'

@description('Resource ID of the gateway.')
param gatewayId string

@description('Runtime host name of the gateway.')
param gatewayHostName string

@description('Region.')
param location string = resourceGroup().location

@description('Tags.')
param tags object = {}

@description('Resource ID of the private endpoint subnet.')
param subnetId string

@description('VNets to link to the zone. Only used when this module creates the zone.')
param linkVnetIds string[]

@description('Resource ID of an existing private DNS zone for the gateway host names (privatelink.<region>-<stamp>.ai.gateway.azure.com). Every gateway in the same region and stamp shares that zone name, and a VNet can be linked to only one zone of a name, so a second gateway must reuse the zone of the first. Empty creates the zone here.')
param existingZoneId string = ''

var zoneName = 'privatelink.${join(skip(split(gatewayHostName, '.'), 1), '.')}'
var createZone = empty(existingZoneId)

resource zone 'Microsoft.Network/privateDnsZones@2024-06-01' = if (createZone) {
  name: zoneName
  location: 'global'
  tags: tags
}

resource links 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = [for vnetId in (createZone ? linkVnetIds : []): {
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

module endpoint 'private-endpoint.bicep' = {
  name: take('pe-gw-${uniqueString(gatewayId)}', 64)
  params: {
    name: 'pe-${last(split(gatewayId, '/'))}'
    location: location
    tags: tags
    subnetId: subnetId
    targetResourceId: gatewayId
    groupId: 'Gateway'
    privateDnsZoneIds: [
      createZone ? zone.id : existingZoneId
    ]
  }
}

output zoneName string = zoneName
output zoneId string = createZone ? zone.id : existingZoneId
