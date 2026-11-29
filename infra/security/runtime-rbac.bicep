// Runtime access to the gateway (labs 10 and 11). Keyless: callers send a Microsoft Entra token for
// https://ai.gateway.azure.com and need a data-plane role:
//   AI Gateway Models User  a6b68e3d-a1f0-4c60-8678-237c050cf4ea  (models and aliases)
//   AI Gateway Tools User   dce03f8d-857f-4e40-a90d-67770fa6ecd2  (MCP servers)
//
// Scope:
//   gateway per environment  -> the default workspace (every asset on that gateway belongs to the environment)
//   shared gateway           -> only this environment's aliases (Models User) and the MCP servers (Tools User), so
//                               dev principals can't call prod aliases and prod principals can't call dev aliases
// Runtime API keys are an exception for clients that can't use Entra. Templates never output key values.
targetScope = 'resourceGroup'

@description('Name of the gateway in this resource group.')
param gatewayName string

@description('Microsoft Entra principals that may call this environment\'s models and MCP servers.')
param principals {
  principalId: string
  principalType: ('User' | 'Group' | 'ServicePrincipal')
}[]

@description('true: assign on the listed aliases and MCP servers only (shared gateway). false: the whole workspace.')
param scopeToAssets bool = false

@description('Aliases of this environment (scopeToAssets).')
param aliasNames string[] = []

@description('MCP servers this environment may use (scopeToAssets).')
param mcpServerNames string[] = []

@description('Apps that get a runtime API key. Empty for Entra-only access.')
param apiKeyApps string[] = []

var modelsUser = 'a6b68e3d-a1f0-4c60-8678-237c050cf4ea'
var toolsUser = 'dce03f8d-857f-4e40-a90d-67770fa6ecd2'

#disable-next-line BCP081
resource gateway 'Microsoft.ApiManagement/aigateways@2026-11-01' existing = {
  name: gatewayName
}

#disable-next-line BCP081
resource workspace 'Microsoft.ApiManagement/aigateways/workspaces@2026-11-01' existing = {
  parent: gateway
  name: 'default'
}

// ---- Gateway per environment: the whole workspace ----------------------------------------------------------------
var workspaceAssignments = scopeToAssets ? [] : flatten(map(principals, p => map([modelsUser, toolsUser], r => {
  principalId: p.principalId
  principalType: p.principalType
  roleId: r
})))

resource onWorkspace 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for a in workspaceAssignments: {
  scope: workspace
  name: guid(workspace.id, a.principalId, a.roleId)
  properties: {
    principalId: a.principalId
    principalType: a.principalType
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', a.roleId)
  }
}]

// ---- Shared gateway: this environment's aliases and the MCP servers ----------------------------------------------
module onAliases 'runtime-rbac-asset.bicep' = [for (alias, i) in (scopeToAssets ? aliasNames : []): {
  name: take('rbac-alias-${alias}-${uniqueString(gatewayName)}', 64)
  params: {
    gatewayName: gatewayName
    assetType: 'aliases'
    assetName: alias
    roleId: modelsUser
    principals: principals
  }
}]

module onMcpServers 'runtime-rbac-asset.bicep' = [for (server, i) in (scopeToAssets ? mcpServerNames : []): {
  name: take('rbac-mcp-${server}-${uniqueString(gatewayName, string(principals))}', 64)
  params: {
    gatewayName: gatewayName
    assetType: 'toolServers'
    assetName: server
    roleId: toolsUser
    principals: principals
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
