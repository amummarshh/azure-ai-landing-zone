<#
.SYNOPSIS
Proves the agent path: Foundry project -> gateway connection -> AI Gateway -> Foundry model. Run it on the jumpbox
(the agents project is private), signed in with `az login` as a user listed in environments.<env>.access.runtimePrincipals
(directly or through a group), which grants access to the environment's models and project.

  1. Model call through the project's gateway connection:
     POST <project>/openai/v1/responses with model <connection>/chat (lab 32 "Code" track)
  2. Prompt agent: creates an agent on <connection>/chat, asks it a question, then deletes it

.EXAMPLE
./tests/private/Test-PromptAgent.ps1 -Config contoso -Environment prod
./tests/private/Test-PromptAgent.ps1 -Config contoso -Environment prod -Alias chat-auto-prod
#>
param(
    [string]$Config = '',
    [string]$Environment,
    [string]$DeploymentName,   # instead of -Config/-Environment: the environment's deployment, for example ailz-env-prod
    [string]$SubscriptionId,
    [string]$Alias,
    [string]$AgentApiVersion = '2025-11-15-preview'
)
. "$PSScriptRoot/../../scripts/common.ps1"
. "$PSScriptRoot/../../scripts/lib/Config.ps1"
. "$PSScriptRoot/../../scripts/lib/Layers.ps1"
# The environment's deployment and subscription come from the configuration (like every other script);
# -DeploymentName and -SubscriptionId override them.
if (-not $DeploymentName) {
    $Config = Resolve-LandingZoneConfigPath $Config   # a deployment name (deployments/<name>/) or a .yaml path
    $plan = Get-LandingZonePlan -Path $Config
    $e = if ($Environment) { $plan.environments | Where-Object { $_.name -eq $Environment } | Select-Object -First 1 } else { $plan.environments | Select-Object -First 1 }
    if (-not $e) { throw "Environment '$Environment' is not enabled in $Config." }
    $DeploymentName = Get-DeploymentNameFor $plan "env-$($e.name)"
    if (-not $SubscriptionId) { $SubscriptionId = $e.subscriptionId }
}

$o = Get-DeploymentOutputs -DeploymentName $DeploymentName -SubscriptionId $SubscriptionId
$project = $o.FOUNDRY_PROJECT_ENDPOINT
if (-not $Alias) { $Alias = $o.AI_GATEWAY_CHAT_ALIAS }
$model = "$($o.FOUNDRY_GATEWAY_CONNECTION)/$Alias"
if (-not $o.FOUNDRY_GATEWAY_CONNECTION) { throw 'features.gatewayConnection is off; there is no project connection to test.' }
$token = & az account get-access-token --scope 'https://ai.azure.com/.default' --query accessToken -o tsv
$headers = @{ Authorization = "Bearer $token"; 'Content-Type' = 'application/json' }
$failed = 0

function Read-Text($response) {
    $json = $response.Content | ConvertFrom-Json -Depth 30
    (($json.output | Where-Object type -eq 'message').content | Where-Object type -eq 'output_text').text -join ' '
}

Write-Step "1. Model call through the gateway connection ($model)"
$body = @{ model = $model; input = 'In one sentence, what does an AI gateway do for an app team?' } | ConvertTo-Json
$r = Invoke-WebRequest -Method Post -Uri "$project/openai/v1/responses" -Headers $headers -Body $body -SkipHttpErrorCheck -TimeoutSec 120
if ([int]$r.StatusCode -eq 200) { Write-Ok "200: $(Read-Text $r)" } else { $failed++; Write-Warn "$($r.StatusCode): $($r.Content)" }

Write-Step '2. Prompt agent on the gateway model'
$agentName = "ailz-smoke-$(Get-Random -Maximum 99999)"
$agentBody = @{
    definition = @{ kind = 'prompt'; model = $model; instructions = 'You answer in one short sentence.' }
} | ConvertTo-Json -Depth 5
$a = Invoke-WebRequest -Method Post -Uri "$project/agents/$agentName/versions?api-version=$AgentApiVersion" -Headers $headers -Body $agentBody -SkipHttpErrorCheck
if ([int]$a.StatusCode -ge 300) {
    $failed++
    Write-Warn "Creating the agent returned $($a.StatusCode): $($a.Content)"
    Write-Warn "If the API version moved, rerun with -AgentApiVersion <version>, or create the agent in the portal (docs/05-test-and-report.md, section 'Prompt agent in the Foundry portal')."
} else {
    Write-Ok "Agent $agentName created"
    $ask = @{
        input      = 'Why route an agent''s model calls through a gateway?'
        agent_reference = @{ name = $agentName; type = 'agent_reference' }
    } | ConvertTo-Json -Depth 5
    $ar = Invoke-WebRequest -Method Post -Uri "$project/openai/v1/responses" -Headers $headers -Body $ask -SkipHttpErrorCheck -TimeoutSec 120
    if ([int]$ar.StatusCode -eq 200) { Write-Ok "Agent answered: $(Read-Text $ar)" } else { $failed++; Write-Warn "$($ar.StatusCode): $($ar.Content)" }
    Invoke-WebRequest -Method Delete -Uri "$project/agents/$($agentName)?api-version=$AgentApiVersion" -Headers $headers -SkipHttpErrorCheck | Out-Null
    Write-Ok "Agent $agentName deleted"
}

Write-Host ''
if ($failed) { Write-Host "$failed check(s) failed." -ForegroundColor Red; exit 1 }
Write-Host 'The prompt agent reaches its model through the AI Gateway.' -ForegroundColor Green
