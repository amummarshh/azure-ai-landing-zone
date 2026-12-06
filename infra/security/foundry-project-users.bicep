// Foundry User on a Foundry account for the people who work in its project (Foundry portal or SDK): the agents
// account (models come only through the AI Gateway) and, with features.modelsProject, the models account.
targetScope = 'resourceGroup'

param accountName string
param principals {
  principalId: string
  principalType: ('User' | 'Group' | 'ServicePrincipal')
}[]

var foundryUser = '53ca6127-db72-4b80-b1b0-d745d6d5456d'

resource account 'Microsoft.CognitiveServices/accounts@2025-06-01' existing = {
  name: accountName
}

resource roles 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for p in principals: {
  scope: account
  name: guid(account.id, p.principalId, foundryUser)
  properties: {
    principalId: p.principalId
    principalType: p.principalType
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', foundryUser)
  }
}]
