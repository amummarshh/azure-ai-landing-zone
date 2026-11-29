// Remote MCP servers federated behind the gateway (lab 04), with tool controls from tools/mcp-policies.bicep
// (lab 05). Clients connect to https://<gateway-host>/default/toolservers/<name>/mcp and see tools named
// <namespace>_<tool>. The default list holds the public Microsoft Learn MCP server.
targetScope = 'resourceGroup'

import { mcpServer } from '../modules/types.bicep'
import { mcpServerControls } from 'mcp-policies.bicep'

@description('Name of the gateway in this resource group.')
param gatewayName string

@description('MCP servers to federate.')
param servers mcpServer[]

@description('Tool calls per minute per caller on each server. 0 adds no limit.')
param callsPerMinutePerCaller int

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
resource toolServers 'Microsoft.ApiManagement/aigateways/workspaces/toolServers@2026-11-01' = [for s in servers: {
  parent: workspace
  name: s.name
  properties: union(
    {
      displayName: s.displayName
      description: s.description
      toolServerType: 'mcp'
      endpoints: [
        {
          namespace: s.namespace
          kind: 'mcp'
          mode: 'failClosed'
          mcp: {
            endpoint: {
              url: s.url
            }
            transport: 'streamableHttp'
          }
        }
      ]
    },
    mcpServerControls(s.allowedTools, s.blockedTools, callsPerMinutePerCaller)
  )
}]

#disable-next-line BCP081
var hostName = string(gateway.properties.frontend.defaultHostname)

output mcpEndpoints object = toObject(servers, s => s.name, s => 'https://${hostName}/default/toolservers/${s.name}/mcp')
