# Troubleshooting

Every entry below happened during real deployments of this landing zone.

| Symptom | Cause | Fix |
|---|---|---|
| `SkuNotAvailable` for the jumpbox | The VM size has no capacity for your subscription in that region | Pick another `jumpbox.vmSize` or region. The pre-check catches it |
| `InsufficientResourcesAvailable` on `srch-*` | AI Search has no capacity in the region at the moment (even if an earlier pre-check passed: capacity changes by the hour) | Run the pre-check again: the failed deploy cleared its remembered result, so it tests again, then nearby regions, and sets `data.searchLocation` when you confirm one. Then deploy again. The private endpoint stays in the spoke |
| `ServiceUnavailable` / "high demand" on `cosmos-*` | Cosmos DB doesn't take new accounts in the region at the moment | Run the pre-check: it offers regions that allow it and sets `data.cosmosLocation` when you confirm one |
| `InsufficientQuota` on a model deployment | Not enough free capacity | Lower `capacity`, or request quota. Environments in the same subscription and region share quota |
| **Token limits never return 429** (cost limits work) | The gateway's token counters live in a managed Redis on **TCP 6380**, and the firewall blocks it | Allow TCP 6380 to `AzureCloud` from the gateway subnet (rule `aigw-managed-redis`). Look for denies from the gateway subnet in the Network workbook |
| The Foundry portal doesn't load on the jumpbox | The portal website and sign-in are public sites reached through the firewall | Allow the jumpbox subnet to the portal FQDNs (rule `jumpbox-portal-browsing`) |
| Foundry project not listed, or "No access", in the portal | Your user has no Foundry User role on the agents account, or it hasn't applied yet | Add yourself to `access.runtimePrincipals`, deploy, wait 5–10 minutes, sign out and in |
| The agent doesn't answer | It's on `model-router` | Pick the model `<gateway>-model-gateway/chat-<env>` under **Connections** |
| `403` from the gateway for your own calls | You're not in the environment's `runtimePrincipals`, you're calling another environment's alias, or your token predates the role | Check the alias name and access list; run `az login` again |
| `The customerSubnet property must match the subnet recorded on the CapabilityHost` | A second account-level capability host was declared | The templates declare only the project capability host; Foundry creates the account one with network injection |
| A spoke's resource group won't delete; `snet-agent` has `legionservicelink` | The agents Foundry account was deleted but not purged | Purge it (`az cognitiveservices account purge ...`); the link goes away, then delete the network. `Remove-LandingZone.ps1` does this in order |
| Private endpoints fail with `property 'search' doesn't exist` | (Fixed) zone map keys and values swapped | Use the current templates |
| What-if returns `InternalServerError` | What-if doesn't fully support the preview `aigateways` type | The deploy script falls back to preflight validation automatically |
| `PUT not supported` on a gateway workspace | The AI Gateway supports only the `default` workspace | Environments are separated by aliases and alias-scoped roles |
| Telemetry step times out | Application Insights hasn't created its OTLP endpoints yet | Run `Deploy-LandingZone.ps1 -Layer postdeploy` again a few minutes later |
| `SubscriptionNotRegisteredForFeature ... AllowBringYourOwnPublicIPAddresses` on `pip-afw-hub-*` and `pip-bas-hub-*` | The connectivity subscription doesn't have the public IP feature registered. Some subscriptions need it even for ordinary public IPs | Run `./scripts/Initialize-Prerequisites.ps1`: it registers `Microsoft.Network/AllowBringYourOwnPublicIpAddress` (singular: the plural name in the error doesn't exist as a feature). Or register it yourself ([Prepare Azure](03-precheck.md)). Then deploy the connectivity layer again |
| `SubscriptionNotRegisteredForFeature ... AllowPrivateEndpoints` | Gateway inbound private endpoints need Microsoft's approval | Leave `aiGateway.inboundPrivateEndpoint: false` until a support request is approved |
| `Unauthorized ... missing Data.All scope` | The token was requested for the wrong audience | Request `https://ai.gateway.azure.com/.default` |

## Where to look

| Question | Where |
|---|---|
| Why did a deployment fail? | `az deployment operation sub list -n <deployment> --subscription <sub> --query "[?properties.provisioningState=='Failed'].properties.statusMessage"`, then the nested deployment it names |
| What did the firewall block? | Network workbook, or Log Analytics: `AZFWApplicationRule \| union AZFWNetworkRule \| where Action == 'Deny'` |
| What did the gateway do with a call? | AI Gateway workbook, or Application Insights traces from the gateway |
| Which parameters were deployed? | `deployments/<name>/.generated/<layer>.parameters.json` |
