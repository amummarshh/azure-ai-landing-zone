# Demos: configure and deploy the landing zone

Three short demos, one per way to create `config/landing-zone.yaml`. Each one then continues with the same
deployment: prerequisites, deploy, and the dev smoke tests with their report. Each section below has:

- the **terminal animation** already in this repository (also shown in [Configure](02-configure.md)). The deployment
  part replays the output of a real deployment, with fictitious IDs and the hour of waiting shortened;
- a **recording script** to produce the narrated video: scenes, what's on screen, the exact commands, and the
  narration text;
- the **link** to the recorded video, once it exists.

---

## Demo 1: Configure with the wizard (about 6 minutes)

![Configure with the wizard](media/configure-wizard.svg)

**Link:** *to be added after recording*

| # | Scene (on screen) | Action | Narration |
|---|---|---|---|
| 1 | Title card: "Azure AI Landing Zone: configure with the wizard" | — | "In this video you'll describe your environment by answering a short wizard. It writes the one configuration file every script reads." |
| 2 | VS Code, repository open, terminal panel | `az login --tenant <tenant-id>` | "Sign in to your tenant first; the wizard uses your sign-in to suggest your tenant and subscription." |
| 3 | Terminal | `./scripts/New-LandingZoneConfig.ps1` | "Start the wizard. Press Enter to accept the default in brackets." |
| 4 | General questions | Enter, `ailz`, Enter, Enter | "The workload name, here ailz, appears in every resource name." |
| 5 | Hub section, options explained on screen | `new`, connectivity subscription, `eastus2`, Enter, Enter, `10.0.0.0/22`, `Standard`, `Basic` | "Do you have a hub? New means we deploy one: VNet, firewall, Bastion and private DNS. Existing uses yours. None means each environment is self-contained." |
| 6 | AI Gateway section | `hub`, then Enter for the limits | "Hub placement runs one shared gateway in the hub. Dev and prod are separated by their own aliases and roles." |
| 7 | Monitoring | your team's email, Enter, Enter | "The alert email also enables the Azure budgets." |
| 8 | Dev environment | `y`, subscription, region, `new`, address space `10.10.0.0/21`, Enter for names and capacity, yes to access, jumpbox, gateway connection and test aliases | "Each environment gets its own spoke and its own Foundry accounts. Test aliases are for the smoke tests in dev only." |
| 9 | Test and prod | `n` for test; `y` for prod with `10.11.0.0/21`, no jumpbox, no test aliases | "Answer no for environments you don't need yet." |
| 10 | "Configuration written to config/landing-zone.yaml" | Open the file in VS Code, scroll | "Here's the file. You can still edit it; VS Code checks it against the schema as you type." |
| 11 | Terminal | `./scripts/Initialize-Prerequisites.ps1 -Config config/landing-zone.yaml` | "First the prerequisites. It checks tools, sign-in and the resource providers in every subscription, one item at a time, and asks before fixing anything that is missing." |
| 12 | Terminal | `./scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml` | "Then the pre-check. It validates the file and your Azure environment, including real capacity. If something has no capacity, it offers the next option and saves it when you say yes." |
| 13 | Terminal | `./scripts/Deploy-LandingZone.ps1 -Config config/landing-zone.yaml` | "Now deploy. One command deploys every layer: monitoring, the hub, the AI Gateway, each environment, the insights, then the gateway baseline policies. It takes about an hour; add -WhatIf first to preview." |
| 14 | Terminal | `./scripts/Invoke-SmokeTest.ps1 -Config config/landing-zone.yaml -Environment dev` | "The smoke tests prove the gateway, private access, content filter, limits, failover and MCP tools, and write an evidence report." |
| 15 | The PDF report | Open `test-results/smoke-report-*.pdf` | "Seventeen passed. The report is your deployment evidence. Next: monitoring." |

---

## Demo 2: Configure from the full template (about 3 minutes)

![Configure from the template](media/configure-template.svg)

**Link:** *to be added after recording*

| # | Scene (on screen) | Action | Narration |
|---|---|---|---|
| 1 | Title card: "Azure AI Landing Zone: configure from the template" | — | "If you prefer to edit the file yourself, start from the full template: every setting is there with a comment." |
| 2 | Terminal | `Copy-Item config/landing-zone.example.yaml config/landing-zone.yaml` | "Copy the template to landing-zone.yaml, the file the scripts read." |
| 3 | Terminal, then the env file in VS Code | `Copy-Item config/landing-zone.env.example config/landing-zone.env`, fill in fictitious IDs | "Your subscription IDs, tenant and alert email go in the env file. Git ignores it, so they're never committed." |
| 4 | VS Code: `config/landing-zone.yaml`, hub section | Ctrl+Space after `mode:` shows `new`, `existing`, `none` | "With the YAML extension, Ctrl+Space shows the allowed values, and hovering explains each setting." |
| 5 | VS Code: type `mode: exsting` | The red underline appears; hover shows the error; fix it | "Typos are underlined in red before you ever deploy." |
| 6 | VS Code: aiGateway and environments sections | Change `placement`, an `addressSpace`, a model `capacity` | "Pick the gateway placement, then fill in each environment." |
| 7 | Terminal | `./scripts/Initialize-Prerequisites.ps1 -Config config/landing-zone.yaml` | "First the prerequisites. It checks tools, sign-in and the resource providers in every subscription, one item at a time, and asks before fixing anything that is missing." |
| 8 | Terminal | `./scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml` | "Then the pre-check: if something has no capacity, it offers the next option and saves it when you say yes." |
| 9 | Terminal | `./scripts/Deploy-LandingZone.ps1 -Config config/landing-zone.yaml` | "Now deploy. One command deploys every layer: monitoring, the hub, the AI Gateway, each environment, the insights, then the gateway baseline policies. It takes about an hour; add -WhatIf first to preview." |
| 10 | Terminal | `./scripts/Invoke-SmokeTest.ps1 -Config config/landing-zone.yaml -Environment dev` | "The smoke tests prove the gateway, private access, content filter, limits, failover and MCP tools, and write an evidence report." |
| 11 | The PDF report | Open `test-results/smoke-report-*.pdf` | "Seventeen passed. The report is your deployment evidence. Next: monitoring." |

---

## Demo 3: Configure from an example (about 3 minutes)

![Configure from an example](media/configure-example.svg)

**Link:** *to be added after recording*

| # | Scene (on screen) | Action | Narration |
|---|---|---|---|
| 1 | Title card: "Azure AI Landing Zone: configure from an example" | — | "If your situation matches a common scenario, start from a ready-made example." |
| 2 | Terminal | `Get-ChildItem config/examples -Name` | "Four examples: existing hub, existing spoke, dedicated gateway, and a gateway per environment." |
| 3 | Terminal | `Copy-Item config/examples/existing-hub.yaml config/landing-zone.yaml` | "This customer already has a hub, so we start from existing-hub." |
| 4 | VS Code: the hub section of the copied file | Replace `vnetId`, `firewallPrivateIp`, `privateDnsZonesResourceGroupId`, `subnetAddressPrefix` | "Replace the hub values with your own: the hub VNet, its firewall IP, the DNS zone resource group, and a free /24 for the gateway." |
| 5 | Terminal and VS Code | `Copy-Item config/landing-zone.env.example config/landing-zone.env`, fill in | "Fill in the env file with your subscriptions and email." |
| 6 | Terminal | `./scripts/Initialize-Prerequisites.ps1 -Config config/landing-zone.yaml` | "First the prerequisites. It checks tools, sign-in and the resource providers in every subscription, one item at a time, and asks before fixing anything that is missing." |
| 7 | Terminal | `./scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml` | "Then the pre-check. With an existing hub it also lists the firewall rules your hub must allow." |
| 8 | Terminal | `./scripts/Deploy-LandingZone.ps1 -Config config/landing-zone.yaml` | "Now deploy. One command deploys every layer: monitoring, the hub, the AI Gateway, each environment, the insights, then the gateway baseline policies. It takes about an hour; add -WhatIf first to preview." |
| 9 | Terminal | `./scripts/Invoke-SmokeTest.ps1 -Config config/landing-zone.yaml -Environment dev` | "The smoke tests prove the gateway, private access, content filter, limits, failover and MCP tools, and write an evidence report." |
| 10 | The PDF report | Open `test-results/smoke-report-*.pdf` | "Seventeen passed. The report is your deployment evidence. Next: monitoring." |

---

## Regenerating the terminal animations

The animations are recordings of the real scripts, run in a throw-away copy of the repository with fictitious IDs
(Azure sign-in lookups are stubbed, so no real tenant or user appears):

```powershell
./tools/recordings/Record-ConfigureDemos.ps1                       # writes docs/media/configure-*.cast
npx svg-term-cli@2.1.1 --in docs/media/configure-wizard.cast --out docs/media/configure-wizard.svg --window --width 118 --height 32
```

Re-run them after changing the wizard or the configuration files, so the animations stay accurate.
