// Shared user-defined types for the landing zone templates. Import them with:
//   import { modelDeployment, hubSettings, governanceSettings, featureFlags, mcpServer } from '../modules/types.bicep'

@export()
@description('A Foundry model deployment that the gateway publishes.')
type modelDeployment = {
  @description('Deployment name in Foundry. It is also the backend model name in the gateway.')
  deploymentName: string

  @description('Model name, for example gpt-5-mini.')
  modelName: string

  @description('Model version, for example 2025-08-07.')
  modelVersion: string

  @description('Deployment SKU, for example GlobalStandard or DataZoneStandard.')
  skuName: string

  @description('Capacity in thousands of tokens per minute.')
  @minValue(1)
  capacity: int

  @description('Gateway endpoints the model supports.')
  supportedEndpoints: string[]
}

@export()
@description('The three model deployments the landing zone publishes.')
type modelSettings = {
  @description('Primary chat model. The chat alias prefers it.')
  primary: modelDeployment

  @description('Failover chat model in the same region, from a different quota pool. The chat alias falls back to it.')
  failover: modelDeployment

  @description('Embeddings model, published behind the embeddings alias.')
  embeddings: modelDeployment

  @description('More chat models, deployed and published on the gateway. With features.autoModelSelection they join the chat-auto alias, where model router picks one per prompt.')
  additional: modelDeployment[]?
}

@export()
@description('A remote MCP server federated behind the gateway.')
type mcpServer = {
  @description('Name in the gateway. It becomes part of the endpoint URL and cannot be changed.')
  name: string

  @description('Display name in the portal catalog.')
  displayName: string

  @description('What the tools do.')
  description: string

  @description('Tool name prefix.')
  namespace: string

  @description('Streamable HTTP URL of the backend MCP server.')
  url: string

  @description('Tool name patterns to publish. * matches any characters.')
  allowedTools: string[]

  @description('Tool name patterns the gateway refuses to run. They win over allowedTools.')
  blockedTools: string[]
}

@export()
@description('A private endpoint to create.')
type privateEndpointTarget = {
  @description('Short name used in the private endpoint name, for example kv.')
  name: string

  @description('Resource ID of the target resource.')
  resourceId: string

  @description('Private link group ID, for example vault or account.')
  groupId: string

  @description('Keys into the private DNS zone map, for example [\'vault\'].')
  dnsZoneKeys: string[]
}
