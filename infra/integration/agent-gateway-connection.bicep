// Connects the Foundry agents project to the AI Gateway (lab 32, Emerging). Prompt agents in the project then use
// gateway models by the name <connection>/<alias>, for example aigw-ailz-dev-eus-model-gateway/chat, so agent
// traffic gets the gateway's limits, budgets, routing and telemetry. The project's managed identity needs AI Gateway
// Models User on the gateway's default workspace; layers/environment.bicep adds it to security/runtime-rbac.bicep.
targetScope = 'resourceGroup'

@description('Name of the Foundry agents account in this resource group.')
param accountName string

@description('Name of the project.')
param projectName string

@description('Resource ID of the gateway.')
param gatewayId string

@description('Runtime URL of the gateway, https://<host>.')
param gatewayUrl string

@description('Region of the gateway.')
param gatewayLocation string

@description('Aliases to expose in the project, with the model behind each one.')
param aliases {
  alias: string
  modelName: string
  modelVersion: string
}[]

@description('Use the Responses API surface, which prompt agents need.')
param useResponsesApi bool = true

var connectionName = '${last(split(gatewayId, '/'))}-model-gateway'

resource account 'Microsoft.CognitiveServices/accounts@2025-06-01' existing = {
  name: accountName
}

resource project 'Microsoft.CognitiveServices/accounts/projects@2025-06-01' existing = {
  parent: account
  name: projectName
}

var gatewayResource = {
  id: gatewayId
  name: last(split(gatewayId, '/'))
  gatewayUrl: gatewayUrl
  location: gatewayLocation
  subscriptionId: split(gatewayId, '/')[2]
  resourceGroup: split(gatewayId, '/')[4]
}

var models = [for a in aliases: {
  name: a.alias
  properties: {
    model: {
      name: a.modelName
      version: a.modelVersion
      format: 'OpenAI'
    }
  }
}]

resource connection 'Microsoft.CognitiveServices/accounts/projects/connections@2025-06-01' = {
  parent: project
  name: connectionName
  properties: {
    category: 'ApiManagement'
    target: '${gatewayUrl}/default/models/openai/v1'
    #disable-next-line BCP036
    authType: 'ProjectManagedIdentity'
    audience: 'https://azure-api.net/aigateway'
    isSharedToAll: false
    metadata: union(
      {
        apimResourceKind: 'AiGateway'
        apimResource: string(gatewayResource)
        deploymentInPath: 'false'
        inferenceAPIVersion: ''
        models: string(models)
      },
      useResponsesApi ? { upstreamSurface: 'responses' } : {}
    )
  }
}

output connectionName string = connection.name
output foundryModelNames array = [for a in aliases: '${connection.name}/${a.alias}']
