// Content safety in two layers (lab 08).
//   1. Foundry content filter (RAI policy) on every model deployment. It blocks harmful prompts and completions,
//      jailbreak attempts and protected material today. core/foundry-models.bicep creates it with foundryRaiPolicy().
//   2. Gateway contentSafety policy on every backend model and at gateway scope. At the time of writing the gateway
//      saves this policy but does not block with it yet (lab 08 and 09 notes), so it is declared now and takes effect
//      when the gateway enforces it.
// Severity semantics match in both layers: the value is the lowest severity that is blocked. Low is strictest.

@export()
@description('Gateway contentSafety policy for a backend model or for gateway scope.')
func gatewayContentSafetyPolicy(severity string, scope string) object => union(
  {
    type: 'contentSafety'
    hateSeverity: severity
    violenceSeverity: severity
    sexualSeverity: severity
    selfHarmSeverity: severity
  },
  empty(scope) ? {} : { scope: scope }
)

@export()
@description('Properties of a Foundry RAI policy (Microsoft.CognitiveServices/accounts/raiPolicies) that blocks at the given severity on prompts and completions, and blocks jailbreaks, indirect attacks and protected material.')
func foundryRaiPolicy(severity string) object => {
  basePolicyName: 'Microsoft.DefaultV2'
  mode: 'Blocking'
  contentFilters: concat(
    flatten(map(['Hate', 'Sexual', 'Violence', 'Selfharm'], category => [
      {
        name: category
        severityThreshold: severity
        blocking: true
        enabled: true
        source: 'Prompt'
      }
      {
        name: category
        severityThreshold: severity
        blocking: true
        enabled: true
        source: 'Completion'
      }
    ])),
    [
      {
        name: 'Jailbreak'
        blocking: true
        enabled: true
        source: 'Prompt'
      }
      {
        name: 'Indirect Attack'
        blocking: true
        enabled: true
        source: 'Prompt'
      }
      {
        name: 'Protected Material Text'
        blocking: true
        enabled: true
        source: 'Completion'
      }
      {
        name: 'Protected Material Code'
        blocking: false
        enabled: true
        source: 'Completion'
      }
    ]
  )
}
