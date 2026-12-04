// Cost controls in two layers.
//   1. Gateway costLimit (lab 07): a dollar budget per caller on an alias, or across all models at gateway scope.
//      Callers over budget get 403 LlmCostQuotaExceeded. Use costLimitPolicy() from other templates.
//   2. Azure Consumption budget on the subscription: emails the contacts at 80% actual and 100% forecast spend.
//      layers/environment.bicep deploys this file as a module at subscription scope.
targetScope = 'subscription'

@export()
@description('costLimit policy object. amount is a string so it can hold decimals such as 0.01.')
func costLimitPolicy(id string, amount string, period ('hour' | 'day' | 'week' | 'month' | 'year'), scope string) object => union(
  {
    type: 'costLimit'
    id: id
    amount: json(amount)
    period: period
    counterKey: [
      'identity'
    ]
  },
  empty(scope) ? {} : { scope: scope }
)

@description('Budget name.')
param budgetName string

@description('Monthly amount in the billing currency. 0 skips the budget.')
param amount int

@description('Email addresses that receive budget alerts.')
param contactEmails string[]

@description('Only count resources tagged environment=<value>. Empty counts the whole subscription. Lets several environments share one subscription.')
param environmentTag string = ''

@description('First day of the budget, yyyy-MM-01. Defaults to the first day of the current month.')
param startDate string = '${utcNow('yyyy-MM')}-01'

resource budget 'Microsoft.Consumption/budgets@2023-11-01' = if (amount > 0 && !empty(contactEmails)) {
  name: budgetName
  properties: {
    category: 'Cost'
    amount: amount
    timeGrain: 'Monthly'
    timePeriod: {
      startDate: startDate
    }
    filter: empty(environmentTag) ? null : {
      tags: {
        name: 'environment'
        operator: 'In'
        values: [
          environmentTag
        ]
      }
    }
    notifications: {
      actual80: {
        enabled: true
        operator: 'GreaterThanOrEqualTo'
        threshold: 80
        thresholdType: 'Actual'
        contactEmails: contactEmails
      }
      forecast100: {
        enabled: true
        operator: 'GreaterThanOrEqualTo'
        threshold: 100
        thresholdType: 'Forecasted'
        contactEmails: contactEmails
      }
    }
  }
}
