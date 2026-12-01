# Deployment workflow and decision tree

The whole deployment on one page: the decisions you make, what must be in place before each step, the command to
run, and where a failure sends you back.

## Interactive navigator

Walk the workflow step by step. Each step shows your options, what must be in place before **Next** unlocks, and the
exact command. Your answers build a starting `config/landing-zone.yaml`, pick the example file closest to your
scenario, and list the deployment layers that will run, with their typical time. A **map** shows every step.

- **From the repository:** download [`docs/workflow/ai-landing-zone-navigator.html`](workflow/ai-landing-zone-navigator.html)
  and open it in Edge or Chrome. It is one file and works offline; its guide links open the documents next to it.
  (GitHub shows the file's code, not the page.)

`docs/workflow/navigator.src.html` is the same page without the HTML document wrapper; it is the source of the
shareable link.

## The decision tree

```mermaid
flowchart TD
  START([Start]) --> HUB{Do you have a hub?}
  HUB -- "new: we deploy it" --> PLACE{Where does the AI Gateway run?}
  HUB -- "existing: yours" --> PLACE
  HUB -- "none" --> PERENV[Gateway per environment<br/>only option without a hub]
  PLACE -- hub --> ENVS
  PLACE -- dedicated --> ENVS
  PLACE -- perEnvironment --> ENVS
  PERENV --> ENVS{Which environments?<br/>dev · test · prod}
  ENVS --> SPOKE{Spoke per environment?}
  SPOKE -- "new: one /21" --> MON
  SPOKE -- "existing: your VNet" --> MON
  MON{Log Analytics workspace?<br/>new · existing} --> FEAT[Optional features<br/>jumpbox · gateway connection · test aliases dev only]
  FEAT --> HOW{How to write the configuration?}
  HOW -- wizard --> CFG[config/landing-zone.yaml<br/>+ config/landing-zone.env]
  HOW -- template --> CFG
  HOW -- example --> CFG
  CFG --> PRE[/Prerequisites: subscriptions, roles,<br/>quota, tools, env file, hub rules/]
  PRE --> INIT[Initialize-Prerequisites.ps1]
  INIT --> CHECK[Test-LandingZoneConfig.ps1]
  CHECK -- "XX errors" --> CFG
  CHECK -- PASSED --> WHATIF[Deploy-LandingZone.ps1 -WhatIf]
  WHATIF --> DEPLOY[Deploy-LandingZone.ps1]
  DEPLOY -- "a layer failed: fix, re-run" --> DEPLOY
  DEPLOY -- all Succeeded --> AFTER[/Jumpbox password · app team access/]
  AFTER --> TEST[Invoke-SmokeTest.ps1 per environment]
  TEST -- "failed: fix" --> TEST
  TEST -- passed --> REPORT[Evidence report: PDF · HTML · Markdown]
  REPORT --> MONITOR[Dashboard · workbooks · alerts]
  MONITOR --> OPERATE{{Day 2: edit → pre-check → -WhatIf → deploy}}
  OPERATE --> CFG
  OPERATE --> DELETE[Remove-LandingZone.ps1<br/>-WhatIf · -Environment · -All]
```

## What must be in place to move forward

| Stage | Options | Before you continue | Run | Guide |
|---|---|---|---|---|
| 1. Design | Hub `new` / `existing` / `none`; gateway `hub` / `dedicated` / `perEnvironment`; environments; spoke `new` / `existing`; workspace; features | No hub means a gateway per environment. Test aliases in dev only | — | [Architecture](00-architecture.md), [Configure](01-configure.md) |
| 2. Configure | Wizard, full template, or the example closest to your choices | Required values for your choices filled in; IDs in `config/landing-zone.env` | `New-LandingZoneConfig.ps1`, or copy a template | [Configure](01-configure.md) |
| 3. Prerequisites | — | Subscriptions; Owner (or Contributor + RBAC Administrator) in each; quota; object IDs; tools. Existing hub: 9 `privatelink.*` zones, firewall rules (including TCP 6380), a free gateway subnet | `Initialize-Prerequisites.ps1` → "Prerequisites are ready." | [Prerequisites](02-prerequisites.md) |
| 4. Pre-check | Passed, or errors (back to stage 2) | "Pre-check PASSED", no `XX` | `Test-LandingZoneConfig.ps1` | [Pre-check](03-precheck.md) |
| 5. Deploy | Preview, full, or targeted (`-Environment`, `-Layer`) | Preview reviewed; every layer `Succeeded`; jumpbox password changed; app teams added | `Deploy-LandingZone.ps1 -WhatIf`, then without | [Deploy](04-deploy.md) |
| 6. Validate | Passed, or failed (fix and re-run) | Tests pass (skips by design); report kept as the acceptance record | `Invoke-SmokeTest.ps1 -Environment <env>` | [Test and report](05-test-and-report.md) |
| 7. Monitor | — | Dashboard opens; the gateway-subnet deny tile is empty; alert emails arrive | `Deploy-LandingZone.ps1 -Layer insights` | [Monitor](06-monitor.md) |
| 8. Operate | Access, limits, capacity, model, MCP server, environment, IP filter | Every change: edit → pre-check → `-WhatIf` → deploy → smoke test | `Deploy-LandingZone.ps1 -Environment <env> -Layer <layers>` | [Operate](07-operate.md) |
| 9. Delete | Preview, one environment, everything | Preview first; anything marked `existing` is never deleted | `Remove-LandingZone.ps1 -WhatIf` | [Delete](08-delete.md) |

## Deployment layers by choice

| Layer | Runs when | Typical time |
|---|---|---|
| Monitoring | Always | 2 min |
| Connectivity | `hub.mode: new` | 10–15 min |
| AI platform | Placement `hub` or `dedicated` | 3–5 min |
| Environment | Once per enabled environment | 25–40 min each |
| Insights | Always | 2 min |
| Post-deployment | Each gateway | 3–10 min |
