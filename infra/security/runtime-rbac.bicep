// Runtime access to the gateway (labs 10 and 11). Keyless by default: callers send a Microsoft Entra token for
// https://ai.gateway.azure.com and need a data-plane role on the default workspace (all models and MCP servers):
//   AI Gateway Models User  a6b68e3d-a1f0-4c60-8678-237c050cf4ea
//   AI Gateway Tools User   dce03f8d-857f-4e40-a90d-67770fa6ecd2
// Grant roles to groups, not people. Runtime API keys are an exception for clients that can't use Entra; each
// app gets its own key so it has its own counters and can be revoked alone. Templates never output key values.
targetScope = 'resourceGroup'

@description('Name of the gateway in this resource group.')
param gatewayName string

@description('Microsoft Entra principals that may call models and MCP servers.')
param principals {
  principalId: string
  principalType: ('User' | 'Group' | 'ServicePrincipal')
}[]

@description('Apps that get a runtime API key. Empty for Entra-only access.')
param apiKeyApps string[] = []

var roleIds = [
  'a6b68e3d-a1f0-4c60-8678-237c050cf4ea'
  'dce03f8d-857f-4e40-a90d-67770fa6ecd2'
]

#disable-next-line BCP081
resource gateway 'Microsoft.ApiManagement/aigateways@2026-11-01' existing = {
  name: gatewayName
}

#disable-next-line BCP081
resource workspace 'Microsoft.ApiManagement/aigateways/workspaces@2026-11-01' existing = {
  parent: gateway
  name: 'default'
}

var assignments = flatten(map(principals, p => map(roleIds, r => {
  principalId: p.principalId
  principalType: p.principalType
  roleId: r
})))

resource roleAssignments 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for a in assignments: {
  scope: workspace
  name: guid(workspace.id, a.principalId, a.roleId)
  properties: {
    principalId: a.principalId
    principalType: a.principalType
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', a.roleId)
  }
}]

#disable-next-line BCP081
resource apiKeys 'Microsoft.ApiManagement/aigateways/apiKeys@2026-11-01' = [for app in apiKeyApps: {
  parent: gateway
  name: app
  properties: {
    displayName: '${app} runtime key'
  }
}]

output apiKeyNames array = [for (app, i) in apiKeyApps: apiKeys[i].name]
