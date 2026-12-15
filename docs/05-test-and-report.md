# 5. Test and report

## All the ways to test

| What you want to prove | How | Where |
|---|---|---|
| The whole landing zone works: resources, private Foundry, gateway policies, limits (429, 403), failover, content filter, MCP tools | **Smoke test** | [Automated smoke tests](#automated-smoke-tests) |
| Another alias passes the same checks, for example `chat-auto-<env>` | Smoke test with **`-ChatAlias`** | [Choose the chat alias](#choose-the-chat-alias) |
| Which model answers on `chat-auto-<env>`, and how the limits react | **Call an alias yourself** from your machine | [Call an alias yourself](#call-an-alias-yourself) |
| Agents reach their models only through the gateway (hosted, Container App, prompt agent) | **Agent tests**; `-Alias` picks the alias | [Agents](10-agents.md) |
| The network is private: names resolve to private IPs, Foundry refuses direct calls, egress goes through the firewall | **Tests from inside the network** | [Tests from inside the network](#tests-from-inside-the-network-jumpbox) |
| The calls show up: per alias, per caller, which model answered, 429s | **Dashboard** *AI Landing Zone - Monitoring* | [Monitor](06-monitor.md) |

## Automated smoke tests

One environment at a time. Dev:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config <name> -Environment dev
```

Example, for the deployment `contoso`:

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config contoso -Environment dev
```

Prod:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config <name> -Environment prod
```

Example, for the deployment `contoso`:

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config contoso -Environment prod
```

Run them as a user listed in that environment's `access.runtimePrincipals`. They call the gateway's public endpoint
with your Microsoft Entra token and read Azure Resource Manager, so they work from your own machine. The calls from
the gateway to Foundry stay private.

![Running the dev smoke tests, then reading the report and the evidence of the token-limit test](media/test-and-report.svg)

The animation replays a real run against this landing zone (IDs and names are fictitious): the dev smoke tests,
paced by each test's real duration (shortened), the result **17 passed, 0 failed, 2 skipped**, the first lines of the
report, and the evidence of test 13: four calls answered with 200, the fifth refused with **429** and `Retry-After`.

The earlier form of the command also works: `-DeploymentName ailz-dev` means `-Environment dev`.

### Choose the chat alias

By default the chat tests use `chat-<env>`. `-ChatAlias` runs them against another alias of
the environment, for example the automatic model selection alias:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config <name> -Environment prod -ChatAlias chat-auto-prod
```

Example, for the deployment `contoso`:

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config contoso -Environment prod -ChatAlias chat-auto-prod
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
| 8 | Model access | Chat alias (`chat-<env>`, or the `-ChatAlias` alias) with an Entra token | `200` with an answer; prints which model answered |
| 9 | Model access | Embeddings | Skipped by design |
| 10 | Model access | Jailbreak prompt | `400` from the content filter |
| 11 | Automatic model selection (`chat-auto`) | Alias settings | `autoModelSelection.objective` as configured, at least two models, `tokenLimit` and `costLimit`; prints the models it chooses among |
| 12–13 | Automatic model selection | An easy and a hard prompt | `200`, answered by one of the alias's models (printed). Model router decides: with `Balanced` both may go to the small model |
| 14 | Automatic model selection | Jailbreak prompt | `400` from the content filter |
| 15 | **Isolation** (shared gateway) | This environment's identities hold roles only on its own aliases | No role on another environment's aliases |
| 16 | **Isolation** (shared gateway) | Call **another environment's** chat alias | `403`: roles are scoped to each environment's aliases |
| 17 | Governance (test aliases) | Token limit | `429` with `Retry-After` |
| 18 | Governance (test aliases) | Cost budget | `403` |
| 19 | Governance (test aliases) | Failover | All `200` while the primary throttles |
| 20–23 | MCP | Session, `learn_*` tools, blocked tool refused, allowed tool runs | `200`, names, `isError: true`, results |

Governance tests run where `features.testAliases: true`, the default in every environment. If you set it to `false`,
they're skipped, and the report says so. Tests 11–14 run only where `features.autoModelSelection: true`, and 15–16
only when several environments share one gateway. A prod-only landing zone with `chat-auto` ends with
**20 passed, 0 failed, 3 skipped** (embeddings and the two isolation tests).

### The HTTP status codes the tests trigger

Most smoke tests send real calls to the gateway, and several are built to be refused: a call with no token, a
jailbreak prompt, a call to another environment's alias, a burst on a test alias with a tiny limit. Each refusal
comes back with a specific HTTP status code. The test passes when it gets the code it expected, because that code
proves a protection is working. The same codes appear on the dashboard and in the report, and your apps will see
them in real traffic.

**Success (2xx)**

| Code | Meaning | Triggered by | What it means for you |
|---|---|---|---|
| **200** OK | The request worked and the answer came back. | Tests 8, 12–13, 19, 20–23 | Apps and agents reach the models through the gateway with their Entra identity, and failover keeps answering while the primary model throttles. |
| **202** Accepted | The request was accepted and is still being worked on. | Not a smoke test; agent calls | Usually agent runs: the run starts and finishes in the background, and the client checks back for the result. This is not an error. |

**Client-side errors (4xx): something about the request**

| Code | Meaning | Triggered by | What it means for you |
|---|---|---|---|
| **400** Bad Request | The request is wrong or was refused. | Tests 10 and 14 (jailbreak prompt) | The content filter blocks harmful prompts before they reach the model. In real traffic, a 400 can also mean a wrong parameter, a prompt too long for the model or an unsupported option: check the error message the client got. |
| **401** Unauthorized | No valid sign-in or key. | Test 7 (no token) | Nobody can call the models anonymously. In real traffic: a missing, wrong or expired key or token. Check the Entra ID token the app sends to the gateway. |
| **403** Forbidden | Signed in, but not allowed. | Test 16 (another environment's alias), test 18 (cost budget) | Each environment can use only its own aliases, and a spending budget stops calls once it's used. In real traffic: the identity has no role on the alias (*AI Gateway Models User*), the budget is spent, or the network blocks the call (private endpoint or firewall). |
| **429** Too Many Requests | Throttled: the limit was reached. | Test 17 (token limit) | The gateway's limits protect the models and your quota from one noisy caller. In real traffic: the model deployment's tokens-per-minute or requests-per-minute quota, or a gateway limit, was reached. The client should wait for the time in `Retry-After` and try again. If it happens often, raise the capacity or quota, or spread the load across models. |

**Server-side errors (5xx): something along the way**

| Code | Meaning | Triggered by | What it means for you |
|---|---|---|---|
| **504** Gateway Timeout | The gateway waited too long for the model's answer and gave up. | Not a smoke test; real traffic | A long generation (large output, a reasoning model, a slow agent run) or a slow or unreachable backend. Retry, lower the output size, or check the network path to the model. The smoke test retries a 5xx answer once, because a gateway path that has just started can answer 503 the first time. |

On the dashboard ([Monitor](06-monitor.md)), **Throttled** counts the 429 responses, **Errors** counts every other
code from 400 up, and 200 and 202 count as successful requests. After a smoke test run, the dashboard shows a few
throttled requests and errors: those are the tests above, not a problem.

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

## Call an alias yourself

To see an alias at work, for example which model `chat-auto-<env>` picks for different prompts, call the gateway
from your machine: its endpoint is public and accepts only Microsoft Entra tokens. You need *AI Gateway Models User*
on the alias (everyone in `access.runtimePrincipals` has it). Replace `ailz3` with your workload name and the
subscription with your environment's.

**Step 1.** A token for the AI Gateway:

```powershell
$token = az account get-access-token --scope https://ai.gateway.azure.com/.default --query accessToken -o tsv
```

**Step 2.** The gateway's model endpoint, from the environment's deployment. Azure changes the letter case of output
names (`aI_GATEWAY_MODELS_ENDPOINT`), so this reads them case-insensitively:

```powershell
$o = az deployment sub show -n ailz3-env-prod --subscription <environment subscription ID> --query properties.outputs -o json | ConvertFrom-Json -AsHashtable; $gw = ($o.GetEnumerator() | Where-Object { $_.Key -ieq 'AI_GATEWAY_MODELS_ENDPOINT' }).Value.value
```

**Step 3.** Check it: a URL ending in `/default/models/openai/v1`.

```powershell
$gw
```

**Step 4.** Four prompts from easy to hard on `chat-auto-prod`; each line shows the model that answered:

```powershell
'Say hi.', 'Summarize what an API gateway does in one sentence.', 'Write a Python function that merges overlapping intervals, with tests.', 'Prove that there are infinitely many primes of the form 4k+3, rigorously, then explain where the proof fails for 4k+1.' | ForEach-Object { $r = Invoke-RestMethod -Method Post -Uri "$gw/chat/completions" -Headers @{ Authorization = "Bearer $token" } -ContentType 'application/json' -Body (@{ model = 'chat-auto-prod'; messages = @(@{ role = 'user'; content = $_ }) } | ConvertTo-Json -Depth 5); '{0,-24} <- {1}' -f $r.model, $_.Substring(0, [math]::Min(60, $_.Length)) }
```

Example of the format (an illustration, not a recorded run):

```text
gpt-5-nano-2025-08-07    <- Say hi.
gpt-5-nano-2025-08-07    <- Summarize what an API gateway does in one sentence.
gpt-5-mini-2025-08-07    <- Write a Python function that merges overlapping intervals,
gpt-5-2025-08-07         <- Prove that there are infinitely many primes of the form 4k+
```

Model router decides per prompt, so your lines can differ. `objective: Quality` sends more prompts to stronger
models, `Cost` to cheaper ones (change it in the configuration, then deploy the environment layer).

**Step 5 (optional).** Any other alias: replace `chat-auto-prod` with `chat-prod` (always `gpt-5-mini`, or its
failover). To see the token limit trip, six calls on `test-token-limit-prod`, which allows 50 tokens a minute:

```powershell
1..6 | ForEach-Object { (Invoke-WebRequest -Method Post -Uri "$gw/chat/completions" -Headers @{ Authorization = "Bearer $token" } -ContentType 'application/json' -SkipHttpErrorCheck -Body (@{ model = 'test-token-limit-prod'; messages = @(@{ role = 'user'; content = 'Say hello.' }) } | ConvertTo-Json -Depth 5)).StatusCode }
```

Expected: `200` first, then `429`.

**Step 6 (optional).** The embeddings alias returns a vector (3072 numbers):

```powershell
$e = Invoke-RestMethod -Method Post -Uri "$gw/embeddings" -Headers @{ Authorization = "Bearer $token" } -ContentType 'application/json' -Body (@{ model = 'embeddings-prod'; input = 'Azure AI landing zone' } | ConvertTo-Json); $e.data[0].embedding.Count
```

| Alias | What it is | Expected when you call it |
|---|---|---|
| `chat-<env>` | The chat alias for apps and agents | `200`, answered by the primary model (the failover model when the primary throttles) |
| `chat-auto-<env>` | Automatic model selection (with `features.autoModelSelection`) | `200`, answered by the model model router picked |
| `embeddings-<env>` | Embeddings | A vector |
| `test-token-limit-<env>` | Test only: 50 tokens a minute | `429` after the first calls |
| `test-cost-limit-<env>` | Test only: a $0.000001 daily budget | `403` once used |
| `test-failover-<env>` | Test only: a 1K-tokens-a-minute primary with a backup | `200` even under a burst |

## Tests from inside the network (jumpbox)

These prove what can only be seen from inside: that names resolve to private addresses and the firewall filters
outbound traffic. Connect to the jumpbox with Bastion (Azure portal › VM › **Connect** › **Bastion**), open PowerShell 7,
and follow these steps.

**Step 1.** Get the code and sign in:

```powershell
git clone https://github.com/amummarshh/azure-ai-landing-zone.git; cd azure-ai-landing-zone
```

```powershell
az login
```

**Step 2.** Copy your `deployments/contoso/landing-zone.yaml` and `deployments/contoso/landing-zone.env` from your machine into `config/` on the
jumpbox (Bastion supports copy and paste of text): the tests read the environment from them.

**Step 3.** The network checks:

**Command** (`<name>` is your deployment's name):

```powershell
./tests/private/Test-PrivateNetwork.ps1 -Config <name> -Environment prod
```

Example, for the deployment `contoso`:

```powershell
./tests/private/Test-PrivateNetwork.ps1 -Config contoso -Environment prod
```

**Step 4.** A model call and a prompt agent through the project's gateway connection (`-Alias chat-auto-prod` to use
automatic model selection):

**Command** (`<name>` is your deployment's name):

```powershell
./tests/private/Test-PromptAgent.ps1 -Config <name> -Environment prod
```

Example, for the deployment `contoso`:

```powershell
./tests/private/Test-PromptAgent.ps1 -Config contoso -Environment prod
```

| Script | Checks |
|---|---|
| `Test-PrivateNetwork.ps1` | Every PaaS name resolves to a private IP in the spoke; Foundry refuses direct calls (Entra or key) that bypass the gateway; egress is filtered by the firewall (the example.com check is skipped while `firewall.jumpboxInternetAccess` lets the jumpbox browse) |
| `Test-PromptAgent.ps1` | A model call through the project's gateway connection, then a prompt agent created on the gateway model, asked a question, and deleted |

## Prompt agent in the Foundry portal

On the jumpbox: open `https://ai.azure.com` › project **agents** of the environment › **Agents** › **New agent** ›
**Model** › under **Connections** pick **AI Gateway · `<gateway>-model-gateway`** with `chat-<env>` (or
`chat-auto-<env>`, when it exists) › **Save** › ask a question. The call appears in the gateway's monitoring under the project's identity.

Next: [Monitor](06-monitor.md).
