<#
.SYNOPSIS
Runs the smoke tests in tests/smoke against one deployed environment, then writes a test report with every command,
HTTP request, status and raw response (tokens redacted) as Markdown, HTML and, when Edge or Chrome is installed, PDF.
Also writes JUnit XML. The caller must be listed in environments.<env>.access.runtimePrincipals (directly or through
a group), which grants AI Gateway Models User on that environment's aliases.

.EXAMPLE
./scripts/Invoke-SmokeTest.ps1 -Config contoso -Environment dev
# Report files land in ./test-results/

.EXAMPLE
./scripts/Invoke-SmokeTest.ps1 -Config contoso -Environment prod -ChatAlias chat-auto-prod
# The chat tests use chat-auto-prod; each answer shows which model replied.

.EXAMPLE
./scripts/Invoke-SmokeTest.ps1 -DeploymentName ailz-dev
# Earlier form, still accepted: ailz-dev or ailz-env-dev both mean -Environment dev.
#>
param(
    [string]$Config = '',
    [string]$Environment,
    [string]$ResultsDirectory = "$PSScriptRoot/../test-results",
    [switch]$NoReport,
    [string]$ChatAlias,   # run the chat tests against another alias, for example chat-auto-prod (default: chat-<env>)
    # Earlier form of the command: the deployment name (ailz-dev or ailz-env-dev). Mapped to -Environment.
    [string]$DeploymentName
)
. "$PSScriptRoot/common.ps1"
. "$PSScriptRoot/lib/Config.ps1"
$Config = Resolve-LandingZoneConfigPath $Config   # a deployment name (deployments/<name>/) or a .yaml path
. "$PSScriptRoot/lib/Layers.ps1"

if (-not $Environment -and $DeploymentName) {
    # <workload>-<env> (earlier design) or <workload>-env-<env> (current deployment name) -> <env>
    $Environment = ($DeploymentName -replace '^[^-]+-', '') -replace '^env-', ''
    Write-Host "    ..  -DeploymentName $DeploymentName means -Environment $Environment. Next time you can run:" -ForegroundColor Yellow
    Write-Host "        ./scripts/Invoke-SmokeTest.ps1 -Config $(Get-DeploymentLabel $Config) -Environment $Environment" -ForegroundColor Yellow
}
if (-not $Environment) { throw 'Name the environment to test, for example: ./scripts/Invoke-SmokeTest.ps1 -Environment dev' }

if (-not (Get-Module -ListAvailable Pester | Where-Object { $_.Version -ge [version]'5.5.0' })) {
    Install-Module Pester -MinimumVersion 5.5.0 -Scope CurrentUser -Force -SkipPublisherCheck
}
Import-Module Pester -MinimumVersion 5.5.0

$plan = Get-LandingZonePlan -Path $Config
$e = $plan.environments | Where-Object name -eq $Environment
if (-not $e) { throw "Environment '$Environment' is not enabled in $Config." }
$deploymentName = Get-DeploymentNameFor $plan "env-$Environment"
$outputs = Get-LayerOutputs $plan "env-$Environment" $e.subscriptionId
if (-not $outputs) { throw "No successful deployment $deploymentName in subscription $($e.subscriptionId). Deploy it first." }
$normalized = @{}
foreach ($k in $outputs.Keys) { $normalized[$k.ToUpperInvariant()] = $outputs[$k] }
$env:AILZ_OUTPUTS_JSON = $normalized | ConvertTo-Json -Depth 20 -Compress
if ($ChatAlias -and $ChatAlias -notin @($normalized['AI_GATEWAY_ALIASES'])) {
    throw "Alias '$ChatAlias' isn't one of this environment's aliases: $(@($normalized['AI_GATEWAY_ALIASES']) -join ', ')."
}
$env:AILZ_CHAT_ALIAS = $ChatAlias
$env:AILZ_AUTO_OBJECTIVE = "$($e.autoModelSelection.objective)"
if ($ChatAlias) { Write-Host "Chat tests use the alias $ChatAlias." -ForegroundColor Cyan }

# Other environments' chat aliases on the same shared gateway: this environment must not be able to call them.
$env:AILZ_OTHER_ALIASES = if ($plan.gateway.shared) {
    (@($plan.environments | Where-Object name -ne $Environment | ForEach-Object { "chat-$($_.name)" }) -join ',')
} else { '' }

# Is the caller also granted on another environment (an operator listed in several)? Then the live isolation call is
# skipped; the role assignment test still runs.
$callerId = (Get-DeployerIdentity).id   # falls back to the sign-in token when Microsoft Graph refuses a cached token
$inOthers = @($plan.environments | Where-Object name -ne $Environment | ForEach-Object { $_.runtimePrincipals } |
        Where-Object { $_ -and "$($_.objectId)" -eq $callerId }).Count -gt 0
$env:AILZ_CALLER_IN_OTHER_ENVS = if ($inOthers) { 'true' } else { 'false' }

New-Item -ItemType Directory -Force -Path $ResultsDirectory | Out-Null
$ResultsDirectory = (Resolve-Path $ResultsDirectory).Path
$env:AILZ_EVIDENCE_FILE = Join-Path $ResultsDirectory "evidence-$([guid]::NewGuid().ToString('N')).jsonl"

$pester = New-PesterConfiguration
$pester.Run.Path = Resolve-Path "$PSScriptRoot/../tests/smoke"
$pester.Run.PassThru = $true
$pester.Output.Verbosity = 'Detailed'
$pester.TestResult.Enabled = $true
$pester.TestResult.OutputFormat = 'JUnitXml'
$pester.TestResult.OutputPath = Join-Path $ResultsDirectory "smoke-$Environment.xml"
# The tests call the Azure CLI without --subscription: run them in this environment's subscription, then put the
# caller's default subscription back.
$previousSubscription = & az account show --query id -o tsv 2>$null
& az account set --subscription $e.subscriptionId
try { $result = Invoke-Pester -Configuration $pester }
finally { if ($previousSubscription) { & az account set --subscription $previousSubscription } }

if (-not $NoReport) {
    Write-Step 'Test report'
    $report = & "$PSScriptRoot/New-SmokeTestReport.ps1" -PesterResult $result -EvidenceFile $env:AILZ_EVIDENCE_FILE `
        -Outputs $normalized -OutputDirectory $ResultsDirectory -DeploymentName $deploymentName -Plan $plan
    Write-Ok "Text (Markdown): $($report.Markdown)"
    Write-Ok "HTML:            $($report.Html)"
    if ($report.Pdf) { Write-Ok "PDF:             $($report.Pdf)" } else { Write-Warn 'No PDF (Edge or Chrome not found, or it could not print). Open the HTML file and print it to PDF.' }
}
Remove-Item $env:AILZ_EVIDENCE_FILE -ErrorAction SilentlyContinue
Remove-Item Env:AILZ_CHAT_ALIAS, Env:AILZ_AUTO_OBJECTIVE -ErrorAction SilentlyContinue
# Result is Failed also when Pester itself failed (for example during discovery) and no test ran; FailedCount would
# be 0 then. A plain 1 also avoids exit codes above 255 wrapping around to 0.
if ($result.Result -ne 'Passed') {
    Write-Host "Smoke tests: $($result.Result) ($($result.FailedCount) failed, $($result.FailedContainersCount) containers failed)." -ForegroundColor Red
    exit 1
}
exit 0
