// One AI Gateway data-plane role for a list of principals, on one alias or one MCP server.
targetScope = 'resourceGroup'

param gatewayName string

@allowed([
  'aliases'
  'toolServers'
])
param assetType string
param assetName string
param roleId string
param principals {
  principalId: string
  principalType: ('User' | 'Group' | 'ServicePrincipal')
}[]

#disable-next-line BCP081
resource gateway 'Microsoft.ApiManagement/aigateways@2026-11-01' existing = {
  name: gatewayName
}

#disable-next-line BCP081
resource workspace 'Microsoft.ApiManagement/aigateways/workspaces@2026-11-01' existing = {
  parent: gateway
  name: 'default'
}

#disable-next-line BCP081
resource alias 'Microsoft.ApiManagement/aigateways/workspaces/aliases@2026-11-01' existing = if (assetType == 'aliases') {
  parent: workspace
  name: assetName
}

#disable-next-line BCP081
resource toolServer 'Microsoft.ApiManagement/aigateways/workspaces/toolServers@2026-11-01' existing = if (assetType == 'toolServers') {
  parent: workspace
  name: assetName
}

resource onAlias 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for p in (assetType == 'aliases' ? principals : []): {
  scope: alias
  name: guid(alias.id, p.principalId, roleId)
  properties: {
    principalId: p.principalId
    principalType: p.principalType
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roleId)
  }
}]

resource onToolServer 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for p in (assetType == 'toolServers' ? principals : []): {
  scope: toolServer
  name: guid(toolServer.id, p.principalId, roleId)
  properties: {
    principalId: p.principalId
    principalType: p.principalType
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roleId)
  }
}]
