// Gateway-wide baseline policies (lab 09). They apply to every model and MCP server, including ones added later.
// Asset policies can make limits tighter for one asset but can't loosen the baseline.
//
// Gateway scope policies live in properties.policies of the gateway's default workspace, which accepts PATCH but
// not PUT, so ARM templates can't own it. This module builds the policy array as code and returns it as an output;
// scripts/Invoke-PostDeployment.ps1 merges it into the workspace with a PATCH, keeping any other policy types.
targetScope = 'resourceGroup'

import { tokenLimitPolicy } from 'token-limits.bicep'
import { requestRateLimitPolicy } from 'request-rate-limits.bicep'
import { costLimitPolicy } from 'cost-budgets.bicep'
import { gatewayContentSafetyPolicy } from '../security/content-safety.bicep'

@description('Tokens per minute per caller across all models.')
param tokensPerMinutePerCaller int

@description('Requests per minute per caller on every model and MCP server.')
param requestsPerMinutePerCaller int

@description('US dollars per caller per day across all models.')
param costPerCallerPerDay string

@description('Content safety threshold.')
param contentSafetySeverity string

@description('CIDR ranges allowed to call the gateway runtime. Empty turns the IP filter off.')
param allowedClientCidrs string[] = []

var ipFilter = empty(allowedClientCidrs)
  ? []
  : [
      {
        type: 'ipFilter'
        action: 'Allow'
        cidrRanges: allowedClientCidrs
        scope: 'workspace'
      }
    ]

var policies = concat(
  [
    tokenLimitPolicy(tokensPerMinutePerCaller, 'minute', 'workspace')
    requestRateLimitPolicy(requestsPerMinutePerCaller, 'minute', 'workspace')
    costLimitPolicy(guid(resourceGroup().id, 'baseline-costLimit'), costPerCallerPerDay, 'day', 'workspace')
    gatewayContentSafetyPolicy(contentSafetySeverity, 'resource')
  ],
  ipFilter
)

@description('Policies to merge into the default workspace. Each type replaces a policy of the same type.')
output policies array = policies
