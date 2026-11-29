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
@description('The four model deployments the landing zone publishes.')
type modelSettings = {
  @description('Primary chat model. The chat alias prefers it.')
  primary: modelDeployment

  @description('Failover chat model in the same region, from a different quota pool. The chat alias falls back to it.')
  failover: modelDeployment

  @description('Embeddings model, published behind the embeddings alias.')
  embeddings: modelDeployment
}

@export()
@description('Hub settings, used only when networkMode is hubSpoke. The hub comes from bootstrap/hub.bicep or your own connectivity subscription.')
type hubSettings = {
  @description('Resource ID of the hub virtual network.')
  vnetResourceId: string

  @description('Private IP address of the hub firewall. Spoke subnets route 0.0.0.0/0 to it.')
  firewallPrivateIp: string

  @description('Resource ID of the resource group that holds the private DNS zones, for example the hub resource group.')
  privateDnsZoneResourceGroupId: string
}

@export()
@description('Gateway governance defaults. Every value is per caller identity unless noted.')
type governanceSettings = {
  @description('Tokens per minute per caller on each backend model.')
  tokensPerMinutePerCaller: int

  @description('Tokens per day per caller on each alias.')
  tokensPerDayPerCaller: int

  @description('Requests per minute per caller on every model and MCP server (gateway baseline).')
  requestsPerMinutePerCaller: int

  @description('MCP tool calls per minute per caller on each MCP server.')
  mcpCallsPerMinutePerCaller: int

  @description('US dollars per caller per day on the chat alias. A string so it can hold decimals.')
  costPerCallerPerDay: string

  @description('US dollars per day across all models, for each caller (gateway baseline).')
  gatewayCostPerCallerPerDay: string

  @description('Monthly Azure spend budget for the whole subscription, in the billing currency.')
  subscriptionMonthlyBudget: int

  @description('Content safety threshold: the lowest severity that is blocked. Low is strictest.')
  contentSafetySeverity: ('Low' | 'Medium' | 'High')

  @description('CIDR ranges allowed to call the gateway runtime. Empty turns the IP filter off.')
  allowedClientCidrs: string[]
}

@export()
@description('Optional components.')
type featureFlags = {
  @description('Deploy a Premium Azure Container Registry with a private endpoint for workload images.')
  containerRegistry: bool

  @description('Deploy an internal Container Apps environment for workloads.')
  containerAppsEnvironment: bool

  @description('Deploy an App Configuration store that publishes the landing zone endpoints for apps. Optional: nothing in the landing zone reads it.')
  appConfiguration: bool

  @description('Deploy a Windows jumpbox in the spoke, reachable through Bastion.')
  jumpbox: bool

  @description('Create an inbound private endpoint for the gateway. Needs Microsoft approval of the AllowPrivateEndpoints feature.')
  gatewayInboundPrivateEndpoint: bool

  @description('Connect the Foundry agents project to the gateway (lab 32, Emerging).')
  gatewayConnection: bool

  @description('Deploy dev-only aliases with tiny limits that the smoke tests use to prove 429, 403 and failover. Never in prod.')
  testAliases: bool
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
