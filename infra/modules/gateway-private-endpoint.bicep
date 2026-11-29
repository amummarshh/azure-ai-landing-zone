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

@description('VNets to link to the zone.')
param linkVnetIds string[]

var zoneName = 'privatelink.${join(skip(split(gatewayHostName, '.'), 1), '.')}'

resource zone 'Microsoft.Network/privateDnsZones@2024-06-01' = {
  name: zoneName
  location: 'global'
  tags: tags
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
      zone.id
    ]
  }
}

output zoneName string = zone.name
