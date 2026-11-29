// MCP tool controls (lab 05): which tools a server publishes, which ones the gateway refuses to run, and a per-caller
// call rate. Block patterns win over allow patterns. * matches any characters, ? exactly one.

import { requestRateLimitSecondsPolicy } from '../governance/request-rate-limits.bicep'

@export()
@description('toolServer properties for tool allow and block lists and a per-caller rate limit. callsPerMinute 0 adds no rate limit.')
func mcpServerControls(allowedTools string[], blockedTools string[], callsPerMinute int) object => {
  accessState: 'active'
  allowList: allowedTools
  blockList: blockedTools
  policies: callsPerMinute > 0 ? [ requestRateLimitSecondsPolicy(callsPerMinute, 60) ] : []
}
