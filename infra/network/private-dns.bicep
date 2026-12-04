// Private DNS zones for the landing zone's private endpoints.
//   standalone: creates every zone in this resource group and links it to the spoke VNet.
//   hubSpoke:   uses the zones that already exist in the hub (layers/connectivity.bicep creates them) and only adds a
//               link to the spoke VNet. Deploy this module at the hub zones' resource group in that case.
// Either way, the output maps each zone key from modules/dns-zones.bicep to a zone resource ID.
targetScope = 'resourceGroup'

import { privateDnsZoneNames } from '../modules/dns-zones.bicep'

@description('Create the zones (standalone) or only link existing ones (hubSpoke).')
param createZones bool

@description('Resource ID of the spoke VNet to link.')
param spokeVnetId string

@description('Link the zones to the spoke VNet. false only returns the zone IDs (a spoke whose DNS the customer manages).')
param linkVnet bool = true

@description('Name of the zone links. Must be unique per VNet across the zones: two VNets with the same name in other subscriptions need different link names.')
param linkName string = 'link-${last(split(spokeVnetId, '/'))}'

@description('Tags.')
param tags object = {}

var zoneKeys = objectKeys(privateDnsZoneNames)

resource newZones 'Microsoft.Network/privateDnsZones@2024-06-01' = [for key in zoneKeys: if (createZones) {
  name: privateDnsZoneNames[key]
  location: 'global'
  tags: tags
}]

resource existingZones 'Microsoft.Network/privateDnsZones@2024-06-01' existing = [for key in zoneKeys: if (!createZones) {
  name: privateDnsZoneNames[key]
}]

resource newZoneLinks 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = [for (key, i) in zoneKeys: if (createZones) {
  parent: newZones[i]
  name: linkName
  location: 'global'
  tags: tags
  properties: {
    registrationEnabled: false
    virtualNetwork: {
      id: spokeVnetId
    }
  }
}]

resource existingZoneLinks 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = [for (key, i) in zoneKeys: if (!createZones && linkVnet) {
  parent: existingZones[i]
  name: linkName
  location: 'global'
  tags: tags
  properties: {
    registrationEnabled: false
    virtualNetwork: {
      id: spokeVnetId
    }
  }
}]

output zoneIds object = toObject(zoneKeys, key => key, key => resourceId('Microsoft.Network/privateDnsZones', privateDnsZoneNames[key]))
