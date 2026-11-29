// User-assigned managed identities (lab 12). They exist before the resources that use them, so role assignments
// can be made in the same deployment and survive a gateway rebuild.
//   gateway-backend: attached to the gateway; the Foundry model provider calls Foundry with it.
//   workload:        for apps and agents in the spoke that call the gateway (AI Gateway Models User and Tools User).
targetScope = 'resourceGroup'

@description('Name prefix, for example ailz-dev-eus.')
param namePrefix string

@description('Region.')
param location string = resourceGroup().location

@description('Tags.')
param tags object = {}

resource gatewayBackend 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: 'id-${namePrefix}-aigw-backend'
  location: location
  tags: tags
}

resource workload 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: 'id-${namePrefix}-workload'
  location: location
  tags: tags
}

output gatewayBackendIdentityId string = gatewayBackend.id
output gatewayBackendPrincipalId string = gatewayBackend.properties.principalId
output gatewayBackendClientId string = gatewayBackend.properties.clientId
output workloadIdentityId string = workload.id
output workloadPrincipalId string = workload.properties.principalId
output workloadClientId string = workload.properties.clientId
