// Foundry account that only hosts model deployments; the AI Gateway is its only caller. Key authentication and
// public network access are off, so the gateway reaches it with its managed identity through a private endpoint.
// Agents and apps never call this account directly: they go through the gateway.
//
// Every deployment uses the landing zone's content filter (security/content-safety.bicep).
//
// Optional project (features.modelsProject): a Foundry project on this account, for the Foundry portal's playground,
// evaluations and fine-tuning against these deployments. Calls made there go to the models directly, not through the
// gateway, so only the people in access.runtimePrincipals get Foundry User on this account.
targetScope = 'resourceGroup'

import { modelDeployment } from '../modules/types.bicep'
import { foundryRaiPolicy } from '../security/content-safety.bicep'

@description('Account name. Also the custom subdomain, so it must be globally unique.')
@minLength(2)
@maxLength(64)
param accountName string

@description('Region. The models and SKUs must be available here.')
param location string = resourceGroup().location

@description('Tags.')
param tags object = {}

@description('Model deployments to create.')
param deployments modelDeployment[]

@description('Content filter threshold for every category.')
param contentSafetySeverity string

@description('Name of the content filter policy.')
param raiPolicyName string = 'landing-zone-filter'

@description('Project to create on this account; empty = no project (the default).')
param projectName string = ''

resource account 'Microsoft.CognitiveServices/accounts@2025-06-01' = {
  name: accountName
  location: location
  tags: tags
  kind: 'AIServices'
  sku: {
    name: 'S0'
  }
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    customSubDomainName: accountName
    allowProjectManagement: !empty(projectName)
    disableLocalAuth: true
    publicNetworkAccess: 'Disabled'
    networkAcls: {
      defaultAction: 'Deny'
      bypass: 'AzureServices'
      ipRules: []
      virtualNetworkRules: []
    }
  }
}

resource raiPolicy 'Microsoft.CognitiveServices/accounts/raiPolicies@2025-06-01' = {
  parent: account
  name: raiPolicyName
  properties: foundryRaiPolicy(contentSafetySeverity)
}

@batchSize(1)
resource modelDeployments 'Microsoft.CognitiveServices/accounts/deployments@2025-06-01' = [for d in deployments: {
  parent: account
  name: d.deploymentName
  sku: {
    name: d.skuName
    capacity: d.capacity
  }
  properties: {
    model: {
      format: 'OpenAI'
      name: d.modelName
      version: d.modelVersion
    }
    raiPolicyName: raiPolicy.name
    versionUpgradeOption: 'NoAutoUpgrade'
  }
}]

// After the deployments: an account accepts one change at a time ("Another operation is in progress").
resource project 'Microsoft.CognitiveServices/accounts/projects@2025-06-01' = if (!empty(projectName)) {
  parent: account
  dependsOn: [
    modelDeployments
  ]
  name: empty(projectName) ? 'none' : projectName
  location: location
  tags: tags
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    displayName: projectName
    description: 'Models project: playground and evaluations against this account\'s deployments (not through the AI Gateway).'
  }
}

output accountId string = account.id
output accountName string = account.name
output endpoint string = account.properties.endpoint
output projectName string = empty(projectName) ? '' : project.name
output projectEndpoint string = empty(projectName) ? '' : 'https://${accountName}.services.ai.azure.com/api/projects/${projectName}'
output deploymentIds array = [for (d, i) in deployments: modelDeployments[i].id]
