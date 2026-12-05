<#
.SYNOPSIS
Removes the Foundry hosted agent: the agent's gateway role, the agent with all its versions (active sessions end), and
its images in the registry (unless -KeepImages). The project, the registry and the project's pull role stay: they
belong to the landing zone. Run it on the jumpbox: the Foundry project is private.

.EXAMPLE
./scripts/agents/Remove-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod
#>
param(
    [string]$Config = "$PSScriptRoot/../../config/landing-zone.yaml",
    [string]$Environment,
    [string]$Name = 'ailz-hosted-agent',
    [string]$ApiVersion = 'v1',
    [switch]$KeepImages,
    [switch]$Yes
)
. "$PSScriptRoot/../common.ps1"
. "$PSScriptRoot/../lib/Config.ps1"
. "$PSScriptRoot/lib/AgentCommon.ps1"

$ctx = Get-AgentContext $Config $Environment
$project = $ctx.ProjectEndpoint
$headers = @{ Authorization = "Bearer $(Get-Token $script:FoundryScope)" }
Write-Step "Remove Foundry hosted agent $Name ($($ctx.Environment))"
Assert-ProjectReachable $project $headers
try { $a = Invoke-WebRequest -Uri "$project/agents/$($Name)?api-version=$ApiVersion" -Headers $headers -TimeoutSec 30 -SkipHttpErrorCheck }
catch { throw "Can't reach the Foundry project ($($_.Exception.Message)). It is private: run this on the jumpbox." }
if (-not (Confirm-Step "Delete hosted agent $Name (all versions)$(if (-not $KeepImages) { ' and its images' })?" -Yes:$Yes)) { Write-Host 'Nothing removed.'; return }

if ([int]$a.StatusCode -eq 200) {
    $agent = $a.Content | ConvertFrom-Json -Depth 20
    $principal = if ($agent.PSObject.Properties['instance_identity']) { $agent.instance_identity.principal_id } else { $null }
    if ($principal) { Remove-RoleIfPresent $principal (Get-AliasScope $ctx $ctx.ChatAlias) $ctx.GatewaySubscription }
    $d = Invoke-WebRequest -Method Delete -Uri "$project/agents/$($Name)?api-version=$ApiVersion" -Headers $headers -SkipHttpErrorCheck
    if ([int]$d.StatusCode -ge 300) { throw "Deleting the agent returned $($d.StatusCode): $($d.Content)" }
    Write-Ok "Hosted agent $Name deleted"
} else { Write-Ok "Hosted agent $Name doesn't exist" }

if (-not $KeepImages -and $ctx.Registry) {
    & az acr repository delete -n $ctx.Registry.name --repository agents/hosted-agent --subscription $ctx.SubscriptionId --yes --only-show-errors 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) { Write-Ok 'Images agents/hosted-agent deleted' } else { Write-Warn 'Images not deleted (or none left); they cost a few cents a month.' }
}
Write-Host ''
Write-Host 'Hosted agent removed.' -ForegroundColor Green
