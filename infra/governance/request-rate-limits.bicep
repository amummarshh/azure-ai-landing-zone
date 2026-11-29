// Request rate limits (labs 05 and 31). Callers over a limit get 429 with Retry-After.
// Gateway scope uses a named period (minute). Asset policies on MCP servers use an ISO 8601 duration of 1 to 300
// seconds, as the portal writes them.

@export()
@description('requestRateLimit policy with a named period, for gateway scope or aliases.')
func requestRateLimitPolicy(count int, period ('minute' | 'hour' | 'day'), scope string) object => union(
  {
    type: 'requestRateLimit'
    count: count
    period: period
    counterKey: [
      'identity'
    ]
  },
  empty(scope) ? {} : { scope: scope }
)

@export()
@description('requestRateLimit policy with a period in seconds (1 to 300), for MCP servers.')
func requestRateLimitSecondsPolicy(count int, periodSeconds int) object => {
  type: 'requestRateLimit'
  count: count
  period: 'PT${periodSeconds}S'
  counterKey: [
    'identity'
  ]
}
