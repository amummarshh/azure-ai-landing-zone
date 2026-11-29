// Production environment. Deploy only through the pipeline's prod stage, after approval. Values that identify your tenant come from environment variables, so this file holds no IDs.
// Set them in your shell before running scripts/Deploy-LandingZone.ps1 (see docs/08-customize.md); the pipeline sets
// them from its variable group. Every other setting is a value in this file.
//
//   SUBSCRIPTION                                 pass -SubscriptionId to Deploy-LandingZone.ps1 (the landing zone subscription)
//   LOCATION                     optional        region, default below
//   SPOKE_ADDRESS_SPACE          optional        spoke /21, default below
//   HUB_VNET_ID                  optional        resource ID of an existing hub VNet (default: the bootstrap hub)
//   HUB_FIREWALL_IP              optional        private IP of the hub firewall (default 10.0.0.4)
//   HUB_DNS_ZONE_RESOURCE_GROUP_ID optional      resource group ID that holds the privatelink.* zones (default: the bootstrap hub RG)
//   NETWORK_MODE              hubSpoke (default) or standalone
//   HUB_SUBSCRIPTION_ID       connectivity subscription that holds bootstrap/hub.bicep (hubSpoke only)
//   RUNTIME_ACCESS_GROUP_ID   object ID of the Entra group allowed to call the gateway
//   DEPLOYER_PRINCIPAL_ID     object ID of the identity running the deployment
//   DEPLOYER_PRINCIPAL_TYPE   User or ServicePrincipal
//   BUDGET_CONTACT_EMAILS     comma-separated addresses for budget alerts
//   JUMPBOX_ADMIN_USERNAME    jumpbox local admin name
//   JUMPBOX_ADMIN_PASSWORD    jumpbox local admin password (secret)
using '../infra/main.bicep'

var hubSubscriptionId = readEnvironmentVariable('HUB_SUBSCRIPTION_ID', '')
var defaultHubResourceGroupId = '/subscriptions/${hubSubscriptionId}/resourceGroups/rg-hub-eus2'
var budgetEmails = readEnvironmentVariable('BUDGET_CONTACT_EMAILS', '')

param prefix = 'ailz'
param environmentName = 'prod'
param location = readEnvironmentVariable('LOCATION', 'eastus2')
param networkMode = readEnvironmentVariable('NETWORK_MODE', 'hubSpoke') == 'standalone' ? 'standalone' : 'hubSpoke'

param hub = {
  vnetResourceId: readEnvironmentVariable('HUB_VNET_ID', '${defaultHubResourceGroupId}/providers/Microsoft.Network/virtualNetworks/vnet-hub-eus2')
  firewallPrivateIp: readEnvironmentVariable('HUB_FIREWALL_IP', '10.0.0.4')
  privateDnsZoneResourceGroupId: readEnvironmentVariable('HUB_DNS_ZONE_RESOURCE_GROUP_ID', defaultHubResourceGroupId)
}

param spokeAddressSpace = readEnvironmentVariable('SPOKE_ADDRESS_SPACE', '10.11.0.0/21')
param firewallSku = 'Basic'

param models = {
  primary: {
    deploymentName: 'gpt-5-mini'
    modelName: 'gpt-5-mini'
    modelVersion: '2025-08-07'
    skuName: 'GlobalStandard'
    capacity: 100
    supportedEndpoints: [
      '/openai/v1/chat/completions'
      '/openai/v1/responses'
    ]
  }
  // Same model and region, separate DataZoneStandard quota pool: throttling on the primary doesn't hit it.
  failover: {
    deploymentName: 'gpt-5-mini-dz'
    modelName: 'gpt-5-mini'
    modelVersion: '2025-08-07'
    skuName: 'DataZoneStandard'
    capacity: 100
    supportedEndpoints: [
      '/openai/v1/chat/completions'
      '/openai/v1/responses'
    ]
  }
  embeddings: {
    deploymentName: 'text-embedding-3-large'
    modelName: 'text-embedding-3-large'
    modelVersion: '1'
    skuName: 'GlobalStandard'
    capacity: 100
    supportedEndpoints: [
      '/openai/v1/embeddings'
    ]
  }
}

param governance = {
  tokensPerMinutePerCaller: 50000
  tokensPerDayPerCaller: 1000000
  requestsPerMinutePerCaller: 120
  mcpCallsPerMinutePerCaller: 30
  costPerCallerPerDay: '5'
  gatewayCostPerCallerPerDay: '10'
  subscriptionMonthlyBudget: 5000
  contentSafetySeverity: 'Medium'
  allowedClientCidrs: []
}

param runtimeAccessGroupObjectId = readEnvironmentVariable('RUNTIME_ACCESS_GROUP_ID')
param deployerPrincipalId = readEnvironmentVariable('DEPLOYER_PRINCIPAL_ID')
param deployerPrincipalType = readEnvironmentVariable('DEPLOYER_PRINCIPAL_TYPE', 'ServicePrincipal') == 'User' ? 'User' : 'ServicePrincipal'
param budgetContactEmails = empty(budgetEmails) ? [] : split(budgetEmails, ',')

param apiKeyApps = []

param features = {
  containerRegistry: true
  containerAppsEnvironment: true
  appConfiguration: false
  jumpbox: false
  gatewayInboundPrivateEndpoint: false
  gatewayConnection: false
  testAliases: false
}

param searchSku = 'standard'
param jumpboxAdminUsername = readEnvironmentVariable('JUMPBOX_ADMIN_USERNAME', 'azureadmin')
param jumpboxAdminPassword = readEnvironmentVariable('JUMPBOX_ADMIN_PASSWORD', '')

param tags = {
  costCenter: 'ai-platform'
  owner: 'ai-platform-team'
}
param jumpboxVmSize = readEnvironmentVariable('JUMPBOX_VM_SIZE', 'Standard_D2as_v6')
param searchLocation = readEnvironmentVariable('SEARCH_LOCATION', '')
