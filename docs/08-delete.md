# 8. Delete

```powershell
# Preview first: lists everything that would be removed, deletes nothing
./scripts/Remove-LandingZone.ps1 -Config config/landing-zone.yaml -Environment dev -WhatIf

# One or more environments (the shared gateway and the hub stay)
./scripts/Remove-LandingZone.ps1 -Config config/landing-zone.yaml -Environment dev

# Everything: all environments, then the shared gateway, the new hub and monitoring
./scripts/Remove-LandingZone.ps1 -Config config/landing-zone.yaml -All
```

The script lists everything it will remove and asks for confirmation: the resource groups, and for each environment what
the landing zone added elsewhere (hub peering, DNS zone links, aliases and model provider on a shared gateway, budget)
and the Foundry accounts it will purge. `-WhatIf` shows that list and stops. Add `-Force` to skip the question (for
automation).

![Previewing a removal with -WhatIf: one environment, then everything](media/delete-preview.svg)

The animation replays the real `-WhatIf` output against this landing zone (subscription IDs and name suffixes replaced).
Nothing was deleted.

## What it removes, in order

![What Remove-LandingZone.ps1 -All does after you confirm, step by step](media/delete-sequence.svg)

A simulation of the script's order on this landing zone's resource groups, not a recording: nothing was deleted to make it.

| Step | Removes | Why this order |
|---|---|---|
| 1 | Hub-side peering and the private DNS zone links of each spoke; in an existing spoke's resource group, the landing zone's private endpoints (`pe-<prefix>-*`) and jumpbox; on a shared gateway, the environment's aliases, backend models and model provider (`foundry-<env>`); the environment's budget. With `-All` and a dedicated gateway VNet: its hub peering and DNS zone links | Things the landing zone added outside its own resource groups |
| 2 | Each environment's `-ai` and `-ops` resource groups, the gateway resource group with placement `perEnvironment`, and with `-All` the shared gateway's resource group | Foundry, data, identities, gateways |
| 3 | **Purges** the Foundry accounts and waits until the agent and AI Gateway subnets are released | Agent Service keeps a `legionservicelink` on the agent subnet until its account is purged, and a deleted gateway holds its subnet for a while; the network can't be deleted before |
| 4 | Each new spoke's `-network` resource group; with `-All`, the hub and monitoring resource groups (monitoring also when you use your own Log Analytics workspace, which lives in your own group) | Network last |
| 5 | Subnets it created in your existing VNets, with their NSGs and route tables; purges soft-deleted Key Vaults; deletes the deployment records | Clean state, names reusable |

## What it never deletes

Anything your configuration marks as `existing`: your hub VNet and firewall, your DNS zones, your spoke VNets and
their own subnets, your Log Analytics workspace. For those it removes only what the landing zone added.

## Timing

20 to 45 minutes. The purge and the subnet release (step 3) can take the longest; the script waits up to 90 minutes.

## Delete by hand (if the script was interrupted)

**Step 1: delete the resource groups of the environment:**

```powershell
az group delete -n rg-ailz-dev-eus2-ai  --subscription <sub> --yes
az group delete -n rg-ailz-dev-eus2-ops --subscription <sub> --yes
```

**Step 2: list the deleted Foundry accounts:**

```powershell
az cognitiveservices account list-deleted --subscription <sub> -o table
```

**Step 3: purge each of them** (this releases the agent subnet; repeat for every account from step 2):

```powershell
az cognitiveservices account purge -l eastus2 -g rg-ailz-dev-eus2-ai -n <account> --subscription <sub>
```

**Step 4: check the agent subnet is free.** Empty output means free; if not, wait a few minutes and check again:

```powershell
az network vnet subnet show -g rg-ailz-dev-eus2-network --vnet-name vnet-ailz-dev-eus2 -n snet-agent --subscription <sub> --query "serviceAssociationLinks[].name"
```

**Step 5: delete the network resource group:**

```powershell
az group delete -n rg-ailz-dev-eus2-network --subscription <sub> --yes
```
