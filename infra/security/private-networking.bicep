// Private endpoints for every PaaS resource in the landing zone, in the spoke's private endpoint subnet. Each
// endpoint registers in the zones from network/private-dns.bicep (spoke zones in standalone mode, hub zones in
// hubSpoke mode). All targets also set publicNetworkAccess to Disabled in their own modules.
//
// The gateway's inbound private endpoint is separate (core/ai-gateway.bicep), because it is a preview that needs
// Microsoft to approve the AllowPrivateEndpoints feature for the subscription.
targetScope = 'resourceGroup'

import { privateEndpointTarget } from '../modules/types.bicep'

@description('Prefix for private endpoint names, for example pe-ailz-dev-eus.')
param namePrefix string

@description('Region.')
param location string = resourceGroup().location

@description('Tags.')
param tags object = {}

@description('Resource ID of the private endpoint subnet.')
param subnetId string

@description('Zone resource IDs keyed as in modules/dns-zones.bicep.')
param zoneIds object

@description('Resources to give a private endpoint.')
param targets privateEndpointTarget[]

module endpoints '../modules/private-endpoint.bicep' = [for t in targets: {
  name: take('pe-${t.name}-${uniqueString(t.resourceId)}', 64)
  params: {
    name: '${namePrefix}-${t.name}'
    location: location
    tags: tags
    subnetId: subnetId
    targetResourceId: t.resourceId
    groupId: t.groupId
    privateDnsZoneIds: [for key in t.dnsZoneKeys: zoneIds[key]]
  }
}]

output privateEndpointIds array = [for (t, i) in targets: endpoints[i].outputs.privateEndpointId]
