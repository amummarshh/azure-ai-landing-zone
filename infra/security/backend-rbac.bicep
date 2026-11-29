// Backend identity (lab 12): the gateway calls Foundry with the user-assigned gateway-backend identity, which gets
// Foundry User on the models account. The system identity gets the same role so the gateway keeps working if the
// provider is switched to system-assigned. Deployed at the models account's resource group.
targetScope = 'resourceGroup'

@description('Name of the Foundry models account in this resource group.')
param foundryAccountName string

@description('Principal IDs that call Foundry for the gateway.')
param gatewayPrincipalIds string[]

var foundryUserRoleId = '53ca6127-db72-4b80-b1b0-d745d6d5456d'

resource account 'Microsoft.CognitiveServices/accounts@2025-06-01' existing = {
  name: foundryAccountName
}

resource foundryUser 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for principalId in gatewayPrincipalIds: {
  scope: account
  name: guid(account.id, principalId, foundryUserRoleId)
  properties: {
    principalId: principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', foundryUserRoleId)
  }
}]
