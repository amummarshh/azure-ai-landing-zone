// Model failover (lab 29). Failure rules are CEL conditions on the backend response. When a rule matches, the
// gateway retries the request on the next backend by selection order and, with excludeFor, keeps the failing
// backend out of the alias for that long. Here the rules cover throttling (429) and server errors (5xx).

@export()
@description('Alias properties that turn on failover: selectionOrder, maxRetryAttempts and failures.')
func failoverSettings(excludeFor string, maxRetryAttempts int) object => {
  selectionOrder: [
    'priority'
  ]
  maxRetryAttempts: maxRetryAttempts
  failures: [
    union(
      { when: '@cel(response != null && response.status_code == 429)' },
      empty(excludeFor) ? {} : { excludeFor: excludeFor }
    )
    union(
      { when: '@cel(response != null && response.status_code >= 500)' },
      empty(excludeFor) ? {} : { excludeFor: excludeFor }
    )
  ]
}
