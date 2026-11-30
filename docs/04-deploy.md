# 4. Deploy

One command deploys everything your configuration describes:

```powershell
# 1. Preview (changes nothing)
./scripts/Deploy-LandingZone.ps1 -Config config/landing-zone.yaml -WhatIf

# 2. Deploy
./scripts/Deploy-LandingZone.ps1 -Config config/landing-zone.yaml
```

If any environment has `features.jumpbox: true`, you're asked for the jumpbox password (or set
`$env:AILZ_JUMPBOX_PASSWORD` first). It's passed to Azure through a temporary file that is deleted right after, and is
never written to `.generated/` or Git.

![Deploying: the -WhatIf preview of every layer, then the deployment](media/deploy.svg)

The animation replays real runs against this landing zone (IDs are fictitious): the `-WhatIf` preview, layer by layer,
with a few resources and the summary line of each, then the deployment (about an hour in reality, shortened here).

How to read the preview:

| Symbol | Meaning |
|---|---|
| `+` create | A new resource will be created. Here: a budget per environment, because an alert email was added |
| `!` deploy | The resource is in the templates and will be deployed (created or updated). Re-runs show most resources this way |
| `*` ignore | Exists in Azure but isn't in the templates (for example alerts added by Azure or by policy). Left as is |
| `x` unsupported | What-if can't predict this resource type (for example the AI Gateway's newest sub-resources). It's still deployed |

On a first deployment, the preview stops after the first layer that doesn't exist yet: the later layers need its
outputs (for example the Log Analytics workspace ID), which only a real deployment creates.
## What happens

| # | Layer | Deployment name | Typical time | Creates |
|---|---|---|---|---|
| 1 | Monitoring | `<workload>-monitoring` | 2 min | `rg-<workload>-monitor-<region>`: Log Analytics, gateway Application Insights, alert action group |
| 2 | Connectivity (`hub.mode: new`) | `<workload>-connectivity` | 10–15 min | `rg-hub-<region>`: hub VNet, firewall, Bastion, DNS zones, gateway subnet |
| 3 | AI platform (`hub` / `dedicated`) | `<workload>-platform` | 3–5 min | `rg-<workload>-aigw-<region>`: AI Gateway, backend identity, MCP servers |
| 4 | Environment (each) | `<workload>-env-<name>` | 25–40 min | `rg-<workload>-<env>-<region>-network` / `-ai` / `-ops`: spoke, Foundry ×2, data, private endpoints, jumpbox; plus the environment's provider, aliases and roles on the gateway |
| 5 | Insights | `<workload>-insights` | 2 min | Workbooks and alerts in the monitoring resource group |
| 6 | Post-deployment | (per gateway) | 3–10 min | Gateway baseline policies; OpenTelemetry export to Application Insights |

Each layer's parameters are written to `.generated/<layer>.parameters.json` before it runs, so you can see exactly what
was deployed.

## Partial runs

```powershell
# Only one environment (the other layers already exist)
./scripts/Deploy-LandingZone.ps1 -Config config/landing-zone.yaml -Environment prod -Layer environments,postdeploy

# Only the gateway policies and telemetry again
./scripts/Deploy-LandingZone.ps1 -Config config/landing-zone.yaml -Layer postdeploy
```

`-Layer` accepts `all` (default), `monitoring`, `connectivity`, `platform`, `environments`, `insights`, `postdeploy`.
A partial run reads the outputs of layers that already ran from their deployment records.

## Re-running

Every layer is idempotent: running the command again with the same configuration changes nothing. Change the
configuration, run the pre-check, then deploy again to apply the change. If a layer fails because a new role
assignment hadn't taken effect yet, the script retries it once after two minutes.

## Check the result

```powershell
az deployment sub list --subscription <sub> --query "[?starts_with(name, 'ailz-')].{name:name, state:properties.provisioningState}" -o table
```

Every layer should show `Succeeded`. Then run the [tests](05-test-and-report.md).

## After the first deployment

| To do | How |
|---|---|
| Change the jumpbox password | Azure portal › the VM › **Reset password**, or Ctrl+Alt+End inside the VM |
| Give app teams access | Add their group to `access.runtimePrincipals` of their environment and deploy again |
| Look at the dashboards | [Monitor](06-monitor.md) |

Next: [Test and report](05-test-and-report.md).
