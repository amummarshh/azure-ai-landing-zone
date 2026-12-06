// Client-facing aliases. Apps send the alias in the request "model" field and never see deployment names, so the
// platform team can change backends without touching apps.
//   chat        primary model at priority 0, failover model at priority 1, fails over on 429 and 5xx (labs 22, 29),
//               daily token limit and daily dollar budget per caller (labs 06, 07)
//   embeddings  embeddings model with a daily token limit (lab 26)
//   chat-auto   (with autoModelSelection, preview) model router picks the model per prompt among the primary, failover
//               and additional chat models (objective Balanced, Quality or Cost); same limits as chat
// With testAliases on (the default, in every environment), three more aliases with tiny limits let the smoke tests prove enforcement:
//   test-token-limit  50 tokens per minute per caller        expect 429
//   test-cost-limit   $0.000001 per caller per day           expect 403
//   test-failover     1K TPM primary, chat model as backup   expect 200 under burst
targetScope = 'resourceGroup'

import { routedBackends, singleBackend } from '../routing/model-routing.bicep'
import { failoverSettings } from '../routing/model-failover.bicep'
import { tokenLimitPolicy } from '../governance/token-limits.bicep'
import { costLimitPolicy } from '../governance/cost-budgets.bicep'

@description('Name of the gateway in this resource group.')
param gatewayName string

@description('Backend model resource IDs keyed by deployment name (core/model-provider.bicep output).')
param modelIds object

@description('Deployment names of the primary, failover and embeddings models.')
param primaryModel string
param failoverModel string
param embeddingsModel string

@description('Deployment name of the 1K TPM test model. Used only with testAliases.')
param tinyTestModel string = ''

@description('Tokens per day per caller on each alias.')
param tokensPerDayPerCaller int

@description('US dollars per caller per day on the chat alias.')
param costPerCallerPerDay string

@description('How long a failing backend stays out of the chat alias, ISO 8601.')
param failoverExcludeFor string = 'PT30S'

@description('Deploy the test aliases (tiny limits, used by the smoke tests).')
param testAliases bool = true

@description('Appended to every alias name, for example -dev on a gateway shared by several environments. Empty for a gateway per environment.')
param aliasSuffix string = ''

@description('Model names (for model router) of the primary and failover deployments.')
param primaryModelName string = ''
param failoverModelName string = ''

@description('More chat models behind chat-auto: { deploymentName, modelName }.')
param additionalModels array = []

@description('Deploy the chat-auto alias with automatic model selection (AI Gateway preview).')
param autoModelSelection bool = false

@description('What model router optimizes for (case-sensitive).')
param autoObjective ('Balanced' | 'Quality' | 'Cost') = 'Balanced'

@description('modelFirst: the best-fit model across all priorities. prioritiesFirst: only among the highest-priority backends.')
param autoPrecedence ('modelFirst' | 'prioritiesFirst') = 'modelFirst'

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
resource chat 'Microsoft.ApiManagement/aigateways/workspaces/aliases@2026-11-01' = {
  parent: workspace
  name: 'chat${aliasSuffix}'
  properties: union(
    {
      description: 'Chat model. Prefers ${primaryModel}; fails over to ${failoverModel} on 429 and 5xx.'
      backendModels: routedBackends(modelIds[primaryModel], modelIds[failoverModel], 'priority', 0)
      policies: [
        tokenLimitPolicy(tokensPerDayPerCaller, 'day', '')
        costLimitPolicy(guid(workspace.id, 'chat${aliasSuffix}', 'costLimit'), costPerCallerPerDay, 'day', '')
      ]
    },
    failoverSettings(failoverExcludeFor, 2)
  )
}

#disable-next-line BCP081
resource embeddings 'Microsoft.ApiManagement/aigateways/workspaces/aliases@2026-11-01' = {
  parent: workspace
  name: 'embeddings${aliasSuffix}'
  properties: {
    description: 'Embeddings model ${embeddingsModel}.'
    backendModels: singleBackend(modelIds[embeddingsModel])
    policies: [
      tokenLimitPolicy(tokensPerDayPerCaller, 'day', '')
    ]
  }
}

#disable-next-line BCP081
resource testTokenLimit 'Microsoft.ApiManagement/aigateways/workspaces/aliases@2026-11-01' = if (testAliases) {
  parent: workspace
  name: 'test-token-limit${aliasSuffix}'
  properties: {
    description: 'Smoke test only: 50 tokens per minute per caller.'
    backendModels: singleBackend(modelIds[primaryModel])
    policies: [
      tokenLimitPolicy(50, 'minute', '')
    ]
  }
}

#disable-next-line BCP081
resource testCostLimit 'Microsoft.ApiManagement/aigateways/workspaces/aliases@2026-11-01' = if (testAliases) {
  parent: workspace
  name: 'test-cost-limit${aliasSuffix}'
  properties: {
    description: 'Smoke test only: a budget of $0.000001 per caller per day.'
    backendModels: singleBackend(modelIds[primaryModel])
    policies: [
      costLimitPolicy(guid(workspace.id, 'test-cost-limit${aliasSuffix}', 'costLimit'), '0.000001', 'day', '')
    ]
  }
}

#disable-next-line BCP081
resource testFailover 'Microsoft.ApiManagement/aigateways/workspaces/aliases@2026-11-01' = if (testAliases && !empty(tinyTestModel)) {
  parent: workspace
  name: 'test-failover${aliasSuffix}'
  properties: union(
    {
      description: 'Smoke test only: 1K TPM primary that throttles quickly, with the chat model as backup.'
      backendModels: routedBackends(modelIds[?tinyTestModel] ?? modelIds[primaryModel], modelIds[primaryModel], 'priority', 0)
    },
    failoverSettings('', 3)
  )
}

var autoModelList = join(concat([ primaryModelName ], map(additionalModels, a => a.modelName)), ', ')

// chat-auto: every chat model at priority 0 (model router picks one per prompt); the failover deployment is the same
// model as the primary, at priority 1, as its backup on 429 and 5xx.
#disable-next-line BCP081
resource chatAuto 'Microsoft.ApiManagement/aigateways/workspaces/aliases@2026-11-01' = if (autoModelSelection) {
  parent: workspace
  name: 'chat-auto${aliasSuffix}'
  // Failover settings first: union() keeps the last value of a property, and failoverSettings() has its own
  // selectionOrder ['priority'], which would drop the autoModelSelection stage ("autoModelSelection and the model
  // stage must be configured together").
  properties: union(
    failoverSettings(failoverExcludeFor, 2),
    {
      description: 'Automatic model selection (${autoObjective}): model router picks ${autoModelList} per prompt.'
      backendModels: concat(
        [
          { resourceId: modelIds[primaryModel], selectorModelName: primaryModelName, priority: 0, weight: 1 }
          { resourceId: modelIds[failoverModel], selectorModelName: failoverModelName, priority: 1, weight: 1 }
        ],
        map(additionalModels, a => { resourceId: modelIds[a.deploymentName], selectorModelName: a.modelName, priority: 0, weight: 1 })
      )
      selectionOrder: autoPrecedence == 'modelFirst' ? [ 'autoModelSelection', 'priority' ] : [ 'priority', 'autoModelSelection' ]
      autoModelSelection: {
        objective: autoObjective
      }
      policies: [
        tokenLimitPolicy(tokensPerDayPerCaller, 'day', '')
        costLimitPolicy(guid(workspace.id, 'chat-auto${aliasSuffix}', 'costLimit'), costPerCallerPerDay, 'day', '')
      ]
    }
  )
}

output aliasNames array = concat(
  [
    chat.name
    embeddings.name
  ],
  autoModelSelection ? [ 'chat-auto${aliasSuffix}' ] : [],
  testAliases ? [ 'test-token-limit${aliasSuffix}', 'test-cost-limit${aliasSuffix}', 'test-failover${aliasSuffix}' ] : []
)
output chatAlias string = chat.name
output autoAlias string = autoModelSelection ? 'chat-auto${aliasSuffix}' : ''
output embeddingsAlias string = embeddings.name
