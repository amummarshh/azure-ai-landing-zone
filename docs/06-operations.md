# 6. Operate

## Onboard an app team

1. Add the team's Entra group (or its app's managed identity) to `sg-ailz-<env>-aigw-users`, or add it to
   `runtime-rbac.bicep` principals for a separate assignment.
2. Give the team the settings from App Configuration (label `agent-lz`): `AIGW_MODELS_ENDPOINT`,
   `AIGW_TOKEN_SCOPE`, `AIGW_CHAT_ALIAS`, `AIGW_EMBEDDINGS_ALIAS`, `AIGW_MCP_ENDPOINTS`.
3. Apps use any OpenAI-compatible SDK with the base URL `AIGW_MODELS_ENDPOINT` and an Entra token for
   `https://ai.gateway.azure.com/.default`, and send the alias as the model name.
4. A client that can't use Entra gets a runtime API key: add its name to `apiKeyApps`, deploy, then read the key with
   `az aigateway api-key list-secrets -g rg-ailz-dev-eus2-gateway --gateway-name aigw-ailz-dev-eus2 -n <app>`.

## Change limits, models or routing

Edit `params/<env>.bicepparam`, open a pull request, and merge after the what-if review. Where each setting lives:

| Change | File |
|---|---|
| Limits and budgets | `governance` in the parameters file; policy shapes in `infra/governance/*.bicep` |
| Gateway-wide baseline | `infra/governance/gateway-baseline.bicep` (applied by `Invoke-PostDeployment.ps1`) |
| Models and capacity | `models` in the parameters file |
| Alias routing and failover rules | `infra/core/model-aliases.bicep`, `infra/routing/*.bicep` |
| MCP servers and tool lists | `mcpServers` in `infra/main.bicep` or the parameters file |
| Content filter | `governance.contentSafetySeverity`; filter shape in `infra/security/content-safety.bicep` |
| Firewall egress | `allowedFqdns` in `infra/network/firewall.bicep`; redeploy the hub or the standalone spoke |

## Tear down

```powershell
./scripts/Remove-LandingZone.ps1 -DeploymentName ailz-dev
```

It deletes the four resource groups and the hub-side peering and DNS links, then purges the soft-deleted Foundry
accounts, Key Vault and App Configuration store, so the same names can be deployed again. The hub stays. To remove
the hub too: `az group delete -n rg-hub-eus2 --subscription <connectivity-subscription-id>`.

## Costs

Approximate monthly cost of an idle dev environment in East US 2 (retail prices, before model tokens):

| Item | Approx. per month |
|---|---|
| Azure Firewall Basic (hub) | $290 |
| Bastion Basic (hub) | $140 |
| AI Search Basic | $75 |
| Private endpoints (about 10) | $75 |
| Cosmos DB (provisioned by the capability host) | $25 to $60 |
| Jumpbox, shut down at 19:00 | $30 to $70 |
| NAT gateway, App Configuration Standard, Log Analytics | $80 |
| Managed DevOps Pool agents | per job minute |

Model tokens are billed per use. The gateway's per-caller budgets and the subscription budget alert keep them in check.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `SkuNotAvailable` for the jumpbox | The VM size has no capacity for your subscription in the region. Change `vmSize` in `infra/network/jumpbox.bicep`, or set `features.jumpbox = false` |
| `InsufficientResourcesAvailable` on `srch-*` ("the region is currently out of the resources") | AI Search has no capacity in the region right now. Set `$env:SEARCH_LOCATION` to a nearby region (for example `eastus` for `eastus2`) and deploy again; the private endpoint stays in the spoke. Or retry later |
| The Foundry or Azure portal doesn't load on the jumpbox | The portal website and sign-in are public Microsoft sites, reached through the firewall; only your resources are private. The rule `jumpbox-portal-browsing` (`adminBrowsingSourceRanges` in `infra/network/firewall.bicep`) allows them for the jumpbox subnet only. Add your jumpbox subnet to `jumpboxSubnetRanges` in `bootstrap/hub.bicep` if you changed the spoke range |
| Token limits never return 429 (cost limits work) | With private routing the gateway sends all outbound traffic through the firewall, and its token counters use a managed Azure Cache for Redis on **TCP 6380**. Allow the spoke ranges to `AzureCloud` on 6380 and the FQDN `misecfg.msidentity.com` (rule `aigw-managed-redis` in `infra/network/firewall.bicep`). Check the firewall logs for denies from `snet-aigw` |
| `MODEL_QUOTA` / `InsufficientQuota` on a deployment | Lower `capacity` in the parameters file or request quota in the Foundry portal |
| 403 on an App Configuration key-value during the first deployment | The new App Configuration Data Owner role hadn't propagated. The deploy script retries once; run it again if needed |
| 401/403 from the gateway in smoke tests | You or the pipeline identity aren't in `sg-ailz-<env>-aigw-users`, or your token predates the membership. Run `az login` again |
| Telemetry step times out | Application Insights hasn't created its OTLP endpoints yet. Run `Invoke-PostDeployment.ps1` again later |
| Capability host fails with a network error | The agent subnet can't resolve or reach Cosmos DB, Search or Storage. Check the private endpoints and the DNS zone links to the spoke VNet |
| Gateway calls fail with 5xx after private networking changes | The gateway reaches Foundry through `snet-aigw`. Check the Foundry private endpoint and the `privatelink.cognitiveservices.azure.com` zone link |
| Pipeline queues forever | The pipeline isn't authorized for the pool or there's no free self-hosted parallel job. Run `04-Initialize-AzureDevOps.ps1` again, and check **Organization settings > Parallel jobs** |
| `SubscriptionNotRegisteredForFeature ... AllowPrivateEndpoints` | `features.gatewayInboundPrivateEndpoint` is on before Microsoft approved it. Set it to `false` |
