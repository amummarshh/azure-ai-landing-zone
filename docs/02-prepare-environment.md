# 2. Prepare the environment

You do these steps once per tenant (identities, Azure DevOps) or once per region (hub). Each script is idempotent:
running it again changes nothing that is already in place.

## 2.1 Clone the repository

```powershell
git clone https://github.com/<you>/azure-ai-landing-zone.git
cd azure-ai-landing-zone
az login --tenant <tenant-id>
```

## 2.2 Deploy the hub (hubSpoke mode)

Skip this step if your platform team already runs a hub. Then you need its VNet resource ID, the firewall's private
IP and the resource group that holds the private DNS zones; put them in `hub` in `params/<env>.bicepparam`, and make
sure the firewall allows the FQDNs in `infra/network/firewall.bicep`, **including TCP 6380 to `AzureCloud`** (the AI Gateway keeps its token-limit counters in a managed Redis; without it token limits never trigger).

Otherwise, deploy the prerequisite hub into the connectivity subscription:

```powershell
# Optional preview first
./scripts/bootstrap/02-Deploy-Hub.ps1 -ConnectivitySubscriptionId <connectivity-subscription-id> -WhatIf
# Deploy (about 15 minutes)
./scripts/bootstrap/02-Deploy-Hub.ps1 -ConnectivitySubscriptionId <connectivity-subscription-id>
```

It creates `rg-hub-eus2` with:

| Resource | Name | Notes |
|---|---|---|
| VNet | `vnet-hub-eus2`, 10.0.0.0/22 | Firewall, firewall management, Bastion and DevOps pool subnets |
| Azure Firewall | `afw-hub-eus2` (Basic) | Always 10.0.0.4. Spokes route 0.0.0.0/0 to it |
| Firewall policy | `afwp-afw-hub-eus2` | Allows Azure service tags on 443 and an FQDN allow list |
| Bastion | `bas-hub-eus2` (Basic) | Reaches jumpboxes in peered spokes |
| NAT gateway | `ng-hub-eus2` | Fixed egress IP for the DevOps pool agents |
| Private DNS zones | 9 `privatelink.*` zones | Linked to the hub; each spoke deployment links its own VNet |
| Log Analytics | `log-hub-eus2` | Firewall logs |

The script prints the firewall IP. If it isn't `10.0.0.4`, update `hub.firewallPrivateIp` in the parameters files.

## 2.3 Create the identities

```powershell
./scripts/bootstrap/03-New-Identities.ps1 `
  -DevSubscriptionId <landing-zone-subscription-id> `
  -ConnectivitySubscriptionId <connectivity-subscription-id>
```

| Object | Name | Purpose |
|---|---|---|
| Entra group | `sg-ailz-dev-aigw-users` | Members may call models and MCP tools through the gateway. Add app team groups or workload identities to it |
| App registration | `sp-ailz-pipeline` | The pipeline's Azure identity. No secret: Azure DevOps signs in with workload identity federation |
| Role | Contributor on the landing zone subscription | Create resources |
| Role | Role Based Access Control Administrator, constrained | Create role assignments, except Owner, User Access Administrator and RBAC Administrator |
| Role | Network Contributor on `rg-hub-eus2` | Hub-side peering and DNS zone links |

You and the pipeline identity are added to the group so both can run the smoke tests. Write down the values the
script prints: `RUNTIME_ACCESS_GROUP_ID`, `PIPELINE_CLIENT_ID`, `PIPELINE_OBJECT_ID`.

## 2.4 Push the code to GitHub

```powershell
gh auth login
gh repo create <you>/azure-ai-landing-zone --private --source . --push
```

## 2.5 (Optional) Set up Azure DevOps

Skip this section if you deploy from your machine with the scripts in [Deploy from your machine](03-deploy.md). Everything
in the landing zone works without Azure DevOps; the pipeline only automates the same scripts.

1. Create an organization at <https://dev.azure.com> (free) if you don't have one. Sign in with an account in the
   same Microsoft Entra tenant as your subscriptions. Then in **Organization settings > Microsoft Entra**, confirm
   that the organization is connected to that tenant.
2. Make sure the organization can run one self-hosted parallel job (the free tier includes one; see
   **Organization settings > Parallel jobs**). The Managed DevOps Pool uses self-hosted jobs, so you don't need the
   Microsoft-hosted free grant.
3. Run the setup script. It asks for the jumpbox password, which it stores as a secret pipeline variable:

```powershell
./scripts/bootstrap/04-Initialize-AzureDevOps.ps1 `
  -OrganizationUrl https://dev.azure.com/<org> `
  -GitHubRepository <you>/azure-ai-landing-zone `
  -DevSubscriptionId <landing-zone-subscription-id> `
  -ConnectivitySubscriptionId <connectivity-subscription-id> `
  -PipelineClientId <PIPELINE_CLIENT_ID> -PipelineObjectId <PIPELINE_OBJECT_ID> `
  -RuntimeAccessGroupId <RUNTIME_ACCESS_GROUP_ID> `
  -JumpboxAdminUsername azureadmin `
  -BudgetContactEmails 'platform-team@contoso.com' `
  -GitHubToken (Read-Host -AsSecureString 'GitHub token with repo scope (or press Enter to create the pipeline by hand)')
```

| Created in Azure DevOps | Name |
|---|---|
| Project | `ai-landing-zone` |
| Service connection (workload identity federation) | `sc-ailz-dev` |
| Federated credential on `sp-ailz-pipeline` | `ado-ai-landing-zone-dev` |
| Environments | `dev`, `prod` (prod requires your approval) |
| Variable group | `ailz-dev` |
| Managed DevOps Pool (Azure, hub) and agent pool (Azure DevOps) | `mdp-ailz` |
| GitHub service connection and pipeline | `github`, `ailz-dev` |

If you didn't give a GitHub token, create the pipeline by hand: **Pipelines > New pipeline > GitHub > select the repo
> Existing Azure Pipelines YAML file > `/pipelines/azure-pipelines.yml`**, name it `ailz-dev`, then save without
running and run the script again so it authorizes the pipeline.

Next: [deploy from your machine](03-deploy.md), or optionally [with the pipeline](04-pipeline.md).
