# 4. (Optional) Deploy with Azure Pipelines

> Optional. You can run the whole deployment and the tests from your machine ([Deploy from your machine](03-deploy.md)).
> Use this page when you want pull-request validation, automatic deployment and a prod approval gate.

The code lives on GitHub. Azure Pipelines validates, deploys and tests it. [Prepare the environment](02-prepare-environment.md)
step 2.5 creates everything the pipeline needs.

## Flow

| Stage | Runs on | What it does |
|---|---|---|
| **Validate** | every pull request and push to `main` | `bicep lint` and `bicep build` of every file, what-if against dev |
| **Deploy dev** | push to `main`, manual runs | what-if, `Deploy-LandingZone.ps1`, `Invoke-PostDeployment.ps1` in the `dev` environment |
| **Test dev** | after Deploy dev | `Invoke-SmokeTest.ps1`; results appear on the run's **Tests** tab |
| **Deploy prod** | manual runs with **Deploy to prod** checked | waits for approval on the `prod` environment, then the same steps with `params/prod.bicepparam` |
| **Test prod** | after Deploy prod | smoke tests without the test aliases |

Every job runs on the Managed DevOps Pool `mdp-ailz` in the hub, so the agents reach private endpoints in every
peered spoke and leave through the hub NAT gateway's fixed IP. The pool starts agents on demand and stops them when
idle, so you pay only for job minutes.

## Sign-in without secrets

The `sc-ailz-dev` service connection uses workload identity federation: Azure DevOps issues a token for the pipeline
run, and Microsoft Entra trusts it through the federated credential on `sp-ailz-pipeline`. No client secret is created
or stored.

## Variables

The `ailz-dev` variable group holds what `params/dev.bicepparam` reads:

| Variable | Value |
|---|---|
| `DEV_SUBSCRIPTION_ID` | Landing zone subscription |
| `HUB_SUBSCRIPTION_ID` | Connectivity subscription |
| `RUNTIME_ACCESS_GROUP_ID` | `sg-ailz-dev-aigw-users` object ID |
| `DEPLOYER_PRINCIPAL_ID` / `DEPLOYER_PRINCIPAL_TYPE` | `sp-ailz-pipeline` object ID / `ServicePrincipal` |
| `JUMPBOX_ADMIN_USERNAME` / `JUMPBOX_ADMIN_PASSWORD` | Jumpbox credentials (password is secret) |
| `BUDGET_CONTACT_EMAILS` | Budget alert recipients |
| `LOCATION` | `eastus2` |

## Run it

- **Automatically**: merge a pull request to `main`.
- **Manually**: **Pipelines > ailz-dev > Run pipeline**, choose the network mode, optionally check
  **Deploy to prod after approval**, then **Run**.

When the prod stage is waiting, open the run, review the what-if output of Deploy dev and the dev test results, then
**Review > Approve**.

## Add a prod subscription

1. Run `03-New-Identities.ps1 -DevSubscriptionId <prod-subscription-id> -EnvironmentName prod` to create the prod group
   and grant the pipeline identity roles on the prod subscription (or use a separate app registration).
2. Run `04-Initialize-AzureDevOps.ps1 -EnvironmentName prod -DevSubscriptionId <prod-subscription-id> ...`. It
   creates the `sc-ailz-prod` connection and the `ailz-prod` variable group.
3. Add the prod spoke range to `spokeAddressRanges` in `bootstrap/hub.bicepparam` if it isn't covered, and redeploy the hub.

## Tear down dev

Create a second pipeline from `pipelines/teardown.yml` (name it `ailz-teardown`) and run it by hand. It calls
`scripts/Remove-LandingZone.ps1 -Force`, which refuses prod.
