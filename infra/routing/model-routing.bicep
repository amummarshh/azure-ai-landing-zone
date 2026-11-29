// Alias routing (lab 22). An alias lists backend models with a priority (0 to 100, lower is preferred) and a weight
// (1 to 100, share of traffic among backends with the same priority).
//   priority: the primary takes all traffic; the secondary is used only when the primary is excluded (failover).
//   weighted: both share priority 0 and split traffic by weight, for canary rollouts.

@export()
@description('Backend model list for an alias with a primary and a secondary model.')
func routedBackends(primaryModelId string, secondaryModelId string, strategy ('priority' | 'weighted'), secondaryWeight int) array => strategy == 'weighted'
  ? [
      {
        resourceId: primaryModelId
        priority: 0
        weight: 100 - secondaryWeight
      }
      {
        resourceId: secondaryModelId
        priority: 0
        weight: secondaryWeight
      }
    ]
  : [
      {
        resourceId: primaryModelId
        priority: 0
        weight: 1
      }
      {
        resourceId: secondaryModelId
        priority: 1
        weight: 1
      }
    ]

@export()
@description('Backend model list for an alias with one model.')
func singleBackend(modelId string) array => [
  {
    resourceId: modelId
  }
]
