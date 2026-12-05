<#
.SYNOPSIS
Deploys a Foundry hosted agent (agents/hosted-agent): a Microsoft Agent Framework agent that Foundry runs as a
container in the environment's agents project. Its model calls go to the AI Gateway alias (for example chat-prod) with
the agent's own Microsoft Entra identity.

  1. Lets the project pull from the environment's private registry (Container Registry Repository Reader)
  2. Builds the image into the private registry (opens it to the Azure build service for the build only; asks first)
  3. Creates the hosted agent (or a new version of it) and waits until it is active
  4. Gives the agent's identity AI Gateway Models User on the chat alias

Run it on the jumpbox: the Foundry project is private. Needs environments.<env>.features.containerRegistry: true.
Hosted agents are a Foundry preview feature (regions: see docs/10-agents.md).

.EXAMPLE
./scripts/agents/Deploy-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod
#>
param(
    [string]$Config = "$PSScriptRoot/../../config/landing-zone.yaml",
    [string]$Environment,
    [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9-]{0,62}$')][string]$Name = 'ailz-hosted-agent',
    [string]$Tag = (Get-Date -Format 'yyyyMMdd-HHmmss'),
    [ValidateSet('0.5', '1', '2')][string]$Cpu = '1',
    [string]$ApiVersion = 'v1',
    [switch]$Yes
)
. "$PSScriptRoot/../common.ps1"
. "$PSScriptRoot/../lib/Config.ps1"
. "$PSScriptRoot/lib/AgentCommon.ps1"

Write-Step "Foundry hosted agent: $Name"
$ctx = Get-AgentContext $Config $Environment
if (-not $ctx.Registry) { throw "No container registry in $($ctx.ResourceGroup). Set environments.$($ctx.Environment).features.containerRegistry: true and deploy the environment." }
$project = $ctx.ProjectEndpoint
Write-Ok "Project $project, gateway alias $($ctx.ChatAlias), registry $($ctx.Registry.name)"

# The project endpoint is private: fail early, with the reason, when this isn't run inside the network.
$token = Get-Token $script:FoundryScope
$headers = @{ Authorization = "Bearer $token"; 'Content-Type' = 'application/json' }
Assert-ProjectReachable $project $headers
try { Invoke-WebRequest -Uri "$project/agents?api-version=$ApiVersion" -Headers $headers -TimeoutSec 30 -SkipHttpErrorCheck | Out-Null }
catch { throw "Can't reach the Foundry project ($($_.Exception.Message)). It is private: run this on the jumpbox." }

Write-Step 'Registry access for the project'
Enable-RegistryArmTokens $ctx
$role = 'Container Registry Repository Reader'
if (-not (Invoke-AzCli role definition list --name $role --query '[0].id' -AllowFailure)) { $role = 'AcrPull' }
Grant-RoleOnce $ctx.ProjectPrincipalId $role $ctx.Registry.id $ctx.SubscriptionId

$image = Invoke-PrivateAcrBuild -Context $ctx -Image "agents/hosted-agent:$Tag" -SourceDir (Resolve-Path "$PSScriptRoot/../../agents/hosted-agent").Path -Yes:$Yes

Write-Step "Hosted agent $Name"
$memory = @{ '0.5' = '1Gi'; '1' = '2Gi'; '2' = '4Gi' }[$Cpu]
$definition = @{
    kind                    = 'hosted'
    container_configuration = @{ image = $image }
    cpu                     = $Cpu
    memory                  = $memory
    protocol_versions       = @(@{ protocol = 'responses'; version = '2.0.0' })
    environment_variables   = @{ GATEWAY_MODELS_ENDPOINT = $ctx.GatewayEndpoint; MODEL_ALIAS = $ctx.ChatAlias; PYTHONNOUSERSITE = '1' }
}
$existing = Invoke-WebRequest -Uri "$project/agents/$($Name)?api-version=$ApiVersion" -Headers $headers -SkipHttpErrorCheck
if ([int]$existing.StatusCode -eq 200) {
    $r = Invoke-WebRequest -Method Post -Uri "$project/agents/$Name/versions?api-version=$ApiVersion" -Headers $headers -Body (@{ definition = $definition } | ConvertTo-Json -Depth 8) -SkipHttpErrorCheck
} else {
    $r = Invoke-WebRequest -Method Post -Uri "$project/agents?api-version=$ApiVersion" -Headers $headers -Body (@{ name = $Name; definition = $definition } | ConvertTo-Json -Depth 8) -SkipHttpErrorCheck
}
if ([int]$r.StatusCode -ge 300) { throw "Creating the hosted agent returned $($r.StatusCode): $($r.Content)" }
$created = $r.Content | ConvertFrom-Json -Depth 20
$version = if ($created.PSObject.Properties['version']) { $created.version } elseif ($created.PSObject.Properties['versions']) { $created.versions.latest.version } else { '1' }
Write-Ok "Version $version created; Foundry is pulling the image and starting it"

$started = Get-Date
do {
    Start-Sleep -Seconds 20
    $headers.Authorization = "Bearer $(Get-Token $script:FoundryScope)"
    $v = Invoke-WebRequest -Uri "$project/agents/$Name/versions/$($version)?api-version=$ApiVersion" -Headers $headers -SkipHttpErrorCheck
    $status = if ([int]$v.StatusCode -eq 200) { ($v.Content | ConvertFrom-Json -Depth 20).status } else { "HTTP $($v.StatusCode)" }
    Write-Host "    ..  $status ($([int]((Get-Date) - $started).TotalSeconds) s)"
} while ($status -in @('creating', 'updating', 'HTTP 404') -and ((Get-Date) - $started).TotalMinutes -lt 20)
if ($status -ne 'active') { throw "The hosted agent ended in status '$status': $($v.Content)" }
Write-Ok "Hosted agent $Name version $version is active"

Write-Step "Gateway access for the agent's identity"
$agent = (Invoke-WebRequest -Uri "$project/agents/$($Name)?api-version=$ApiVersion" -Headers $headers).Content | ConvertFrom-Json -Depth 20
$principal = if ($agent.PSObject.Properties['instance_identity']) { $agent.instance_identity.principal_id } else { $null }
if (-not $principal) { throw "The agent has no instance_identity.principal_id yet: $($agent | ConvertTo-Json -Depth 5 -Compress)" }
Grant-RoleOnce $principal 'AI Gateway Models User' (Get-AliasScope $ctx $ctx.ChatAlias) $ctx.GatewaySubscription
Write-Ok "Agent identity $principal may call $($ctx.ChatAlias) (role assignments can take a few minutes to apply)"

Write-Host ''
Write-Host "Hosted agent $Name is ready. Next: ./scripts/agents/Test-HostedAgent.ps1 -Config <file> -Environment $($ctx.Environment)" -ForegroundColor Green
