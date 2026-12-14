# Deployments

One folder per landing zone. Each holds everything needed to update or delete that landing zone:

| File | What it is |
|---|---|
| `<name>/landing-zone.yaml` | The landing zone's configuration |
| `<name>/landing-zone.env` | Its IDs and emails, read by the `${env:...}` values in `landing-zone.yaml` |
| `<name>/.generated/` | Layer parameters written by each deploy, for review (rebuilt every run) |

Create a folder with `./scripts/New-LandingZoneConfig.ps1 -Name <name>` (wizard) or
`./scripts/New-LandingZoneConfig.ps1 -Name <name> -FromTemplate example`. An existing folder is never overwritten.
Every script then takes `-Config <name>`.

This folder is git-ignored (except this README): no `git pull`, `reset` or `checkout` can change or delete your
configurations, and your IDs are never committed. **Back it up** (team share, or a private repository; see
[Back up your deployment folder](../docs/02-configure.md#back-up-your-deployment-folder)): without a landing zone's
folder, it's hard to update or delete that landing zone safely.
