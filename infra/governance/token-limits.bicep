// Token limits (lab 06). Callers over a limit get 429 with Retry-After.
//   Backend model: tokens per minute per caller, protects each Foundry deployment's capacity.
//   Alias:         tokens per day per caller, caps each app's daily usage across the alias's backends.
//   Gateway scope: see governance/gateway-baseline.bicep.
// counterKey identity counts each runtime API key and each Microsoft Entra principal separately.

@export()
@description('tokenLimit policy object.')
func tokenLimitPolicy(count int, period ('minute' | 'hour' | 'day'), scope string) object => union(
  {
    type: 'tokenLimit'
    period: period
    count: count
    counterKey: [
      'identity'
    ]
  },
  empty(scope) ? {} : { scope: scope }
)
