# 5. Test and report

## Automated smoke tests

One environment at a time. Dev:

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config config/landing-zone.yaml -Environment dev
```

Prod:

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config config/landing-zone.yaml -Environment prod
```

Run them as a user listed in that environment's `access.runtimePrincipals`. They call the gateway's public endpoint
with your Microsoft Entra token and read Azure Resource Manager, so they work from your own machine. The calls from
the gateway to Foundry stay private.

![Running the dev smoke tests, then reading the report and the evidence of the token-limit test](media/test-and-report.svg)

The animation replays a real run against this landing zone (IDs and names are fictitious): the dev smoke tests,
paced by each test's real duration (shortened), the result **17 passed, 0 failed, 2 skipped**, the first lines of the
report, and the evidence of test 13: four calls answered with 200, the fifth refused with **429** and `Retry-After`.

The earlier form of the command also works: `-DeploymentName ailz-dev` means `-Environment dev`.

**Choose the chat alias.** By default the chat tests use `chat-<env>`. `-ChatAlias` runs them against another alias of
the environment, for example the automatic model selection alias:

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config config/landing-zone.yaml -Environment prod -ChatAlias chat-auto-prod
```

Every chat test prints **which model answered**, and the report keeps it as evidence:

```text
Chat tests use the alias chat-auto-prod.
Describing Model access through the gateway
      answered by: gpt-5-nano-2025-08-07  (chat-auto-prod)
  [+] answers on the chat alias with an Entra token 2.1s
```

When the environment has `chat-auto-<env>` (`features.autoModelSelection: true`), the group **Automatic model
selection** runs as well (whatever `-ChatAlias` is): it reads the alias's settings in Azure, sends an easy and a hard
prompt, and shows the model chosen for each.

```text
Describing Automatic model selection (chat-auto)
      chooses among: gpt-5-mini, gpt-5-nano, gpt-5  (objective Balanced)
  [+] is configured with automatic model selection 1.2s
      answered by: gpt-5-nano-2025-08-07  (easy prompt)
  [+] answers an easy prompt and reports which model it chose 1.9s
      answered by: gpt-5-2025-08-07  (hard prompt)
  [+] answers a hard prompt and reports which model it chose 21.4s
  [+] still blocks a jailbreak attempt 0.8s
```

Model router decides per prompt, so the easy and hard prompts usually, not always, go to different models; the tests
pass as long as the model is one of the alias's models.

### What each test proves

| # | Area | Test | Expected |
|---|---|---|---|
| 1 | Resources | Gateway provisioned | `provisioningState = Succeeded` |
| 2 | Resources | Foundry models account private and keyless | `publicNetworkAccess = Disabled`, `disableLocalAuth = true` |
| 3 | Resources | Private endpoints approved | At least 6, all `Approved` |
| 4 | Resources | Gateway baseline policies | `tokenLimit`, `requestRateLimit`, `costLimit` at gateway scope |
| 5 | Resources | Telemetry export | OpenTelemetry exporter `appinsights` on the gateway |
| 6 | Resources | Foundry project connection | Category `ApiManagement` |
| 7 | Model access | No token | `401` |
| 8 | Model access | Chat alias (`chat-<env>` or `chat`) with an Entra token | `200` with an answer, from this environment's Foundry |
| 9 | Model access | Embeddings | Skipped by design |
| 10 | Model access | Jailbreak prompt | `400` from the content filter |
| 11 | **Isolation** (shared gateway) | Call **another environment's** chat alias | `403`: roles are scoped to each environment's aliases |
| 12 | Governance (test aliases) | Token limit | `429` with `Retry-After` |
| 13 | Governance (test aliases) | Cost budget | `403` |
| 14 | Governance (test aliases) | Failover | All `200` while the primary throttles |
| 15–18 | MCP | Session, `learn_*` tools, blocked tool refused, allowed tool runs | `200`, names, `isError: true`, results |
| 19 | Automatic model selection (`chat-auto`) | Alias settings | `autoModelSelection.objective` as configured, at least two models, `tokenLimit` and `costLimit` |
| 20–21 | Automatic model selection | An easy and a hard prompt | `200`, answered by one of the alias's models (shown) |
| 22 | Automatic model selection | Jailbreak prompt | `400` from the content filter |

Governance tests run where `features.testAliases: true`, the default in every environment. If you set it to `false`,
they're skipped, and the report says so. Tests 19–22 run only where `features.autoModelSelection: true`.

## The test report

Every run writes to `test-results/`:

| File | Use |
|---|---|
| `smoke-report-<timestamp>.md` | Plain text, to archive or attach |
| `smoke-report-<timestamp>.html` | The same report, formatted |
| `smoke-report-<timestamp>.pdf` | Created automatically when Microsoft Edge or Google Chrome is installed |
| `smoke-<env>.xml` | JUnit results for pipelines |

The report has:
1. **Header:** date, deployment, environment, subscription, who ran it, gateway URL and totals.
2. **Configuration under test:** hub mode, gateway placement and which environments share it, the spoke, the two Foundry accounts, the chat alias.
3. **Summary:** each test with its expected result and PASS, FAIL or SKIP.
4. **Details:** for each test, every step it ran: the exact `az` command or full HTTP request (access tokens always redacted), the HTTP status and the raw response.

`test-results/` is not committed to Git: the reports contain your subscription and endpoint names. Share the PDF
directly.

## Tests from inside the network (jumpbox)

Connect to the jumpbox with Bastion (Azure portal › VM › **Connect** › **Bastion**), then:

```powershell
git clone https://github.com/<you>/azure-ai-landing-zone.git; cd azure-ai-landing-zone
az login
./tests/private/Test-PrivateNetwork.ps1 -DeploymentName ailz-env-dev -SubscriptionId <sub>
./tests/private/Test-PromptAgent.ps1   -DeploymentName ailz-env-dev -SubscriptionId <sub>
```

| Script | Checks |
|---|---|
| `Test-PrivateNetwork.ps1` | Every PaaS name resolves to a private IP in the spoke; Foundry refuses direct calls (Entra or key) that bypass the gateway; egress is filtered by the firewall |
| `Test-PromptAgent.ps1` | A model call through the project's gateway connection, then a prompt agent created on the gateway model, asked a question, and deleted |

## Prompt agent in the Foundry portal

On the jumpbox: open `https://ai.azure.com` › project **agents** of the environment › **Agents** › **New agent** ›
**Model** › under **Connections** pick **AI Gateway · `<gateway>-model-gateway`** with `chat-<env>` › **Save** › ask a
question. The call appears in the gateway's monitoring under the project's identity.

Next: [Monitor](06-monitor.md).
