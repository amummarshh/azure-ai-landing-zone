// Publishes the Foundry model deployments through the gateway (labs 02 and 12): one Foundry model provider that
// authenticates with the user-assigned gateway-backend identity, and one backend model per deployment. Each backend
// model carries model-level policies: a per-caller token limit and content safety.
targetScope = 'resourceGroup'

import { modelDeployment } from '../modules/types.bicep'
import { tokenLimitPolicy } from '../governance/token-limits.bicep'
import { gatewayContentSafetyPolicy } from '../security/content-safety.bicep'

@description('Name of the gateway in this resource group.')
param gatewayName string

@description('Model provider name.')
param providerName string = 'foundry'

@description('Endpoint of the Foundry models account.')
param foundryEndpoint string

@description('Resource ID of the Foundry models account.')
param foundryAccountId string

@description('Client ID of the user-assigned identity the gateway calls Foundry with.')
param backendIdentityClientId string

@description('Deployments to publish, in the same order as deploymentIds.')
param deployments modelDeployment[]

@description('Resource IDs of the Foundry deployments.')
param deploymentIds string[]

@description('Tokens per minute per caller on each backend model.')
param tokensPerMinutePerCaller int

@description('Content safety threshold.')
param contentSafetySeverity string

var endpoint = endsWith(foundryEndpoint, '/') ? foundryEndpoint : '${foundryEndpoint}/'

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
resource provider 'Microsoft.ApiManagement/aigateways/workspaces/modelProviders@2026-11-01' = {
  parent: workspace
  name: providerName
  properties: {
    modelProviderType: 'Foundry'
    displayName: 'Foundry models'
    description: 'Landing zone model deployments, called with the gateway-backend managed identity.'
    foundry: {
      endpoint: {
        url: endpoint
      }
      resourceIds: [
        foundryAccountId
      ]
    }
    authentication: {
      managedIdentity: {
        resource: 'https://cognitiveservices.azure.com/'
        clientId: backendIdentityClientId
      }
    }
  }
}

#disable-next-line BCP081
resource models 'Microsoft.ApiManagement/aigateways/workspaces/modelProviders/models@2026-11-01' = [for (d, i) in deployments: {
  parent: provider
  name: d.deploymentName
  properties: {
    displayName: d.deploymentName
    description: '${d.modelName} ${d.modelVersion} (${d.skuName}, ${d.capacity}K TPM)'
    supportedEndpoints: d.supportedEndpoints
    deployment: {
      resourceId: deploymentIds[i]
      modelName: d.deploymentName
      modelVersion: d.modelVersion
    }
    policies: [
      tokenLimitPolicy(tokensPerMinutePerCaller, 'minute', '')
      gatewayContentSafetyPolicy(contentSafetySeverity, '')
    ]
  }
}]

output providerName string = provider.name
output modelIds object = toObject(
  deployments,
  d => d.deploymentName,
  d => resourceId('Microsoft.ApiManagement/aigateways/workspaces/modelProviders/models', gatewayName, 'default', providerName, d.deploymentName)
)
output modelNames array = [for (d, i) in deployments: models[i].name]
