// The AI Gateway (lab 01) with:
//   - a system-assigned identity (telemetry export) and the user-assigned gateway-backend identity (Foundry calls)
//   - private routing (lab 18): outbound calls leave through snet-aigw, so the gateway reaches Foundry's private
//     endpoints. The subnet is delegated to Microsoft.App/environments and dedicated to this gateway.
//   - an optional inbound private endpoint (lab 18). It is a preview that needs Microsoft to approve the
//     Microsoft.Network/AllowPrivateEndpoints feature for the subscription; leave it off until then.
// The resource type is newer than the Bicep type catalog, hence the BCP081 suppressions.
targetScope = 'resourceGroup'

@description('Gateway name, max 24 characters. Its first 10 characters start the runtime host name.')
@maxLength(24)
param gatewayName string

@description('Region. Must offer AI Gateway and match the integration subnet region.')
param location string = resourceGroup().location

@description('Tags.')
param tags object = {}

@description('Resource ID of the user-assigned identity the Foundry provider uses.')
param backendIdentityId string

@description('Resource ID of snet-aigw for private routing. Empty keeps outbound calls public.')
param integrationSubnetId string

@description('Create the inbound private endpoint.')
param inboundPrivateEndpoint bool = false

@description('Resource ID of the private endpoint subnet, for the inbound private endpoint.')
param privateEndpointSubnetId string = ''

@description('VNets to link to the gateway private DNS zone, for example the spoke and the hub.')
param privateDnsLinkVnetIds string[] = []

@description('Existing private DNS zone for gateway host names, shared by gateways in the same region. Empty creates one.')
param privateDnsZoneId string = ''

#disable-next-line BCP081
resource gateway 'Microsoft.ApiManagement/aigateways@2026-11-01' = {
  name: gatewayName
  location: location
  tags: tags
  identity: {
    type: 'SystemAssigned, UserAssigned'
    userAssignedIdentities: {
      '${backendIdentityId}': {}
    }
  }
  properties: empty(integrationSubnetId) ? {} : {
    backend: {
      subnet: {
        id: integrationSubnetId
      }
    }
  }
}

var hostName = string(gateway.properties.frontend.defaultHostname)

module inboundEndpoint '../modules/gateway-private-endpoint.bicep' = if (inboundPrivateEndpoint) {
  name: take('pe-gateway-${gatewayName}', 64)
  params: {
    gatewayId: gateway.id
    gatewayHostName: hostName
    location: location
    tags: tags
    subnetId: privateEndpointSubnetId
    linkVnetIds: privateDnsLinkVnetIds
    existingZoneId: privateDnsZoneId
  }
}

output gatewayId string = gateway.id
output gatewayName string = gateway.name
output gatewayHostName string = hostName
output gatewayUrl string = 'https://${hostName}'
output gatewayPrincipalId string = gateway.identity.principalId
output modelsEndpoint string = 'https://${hostName}/default/models/openai/v1'
