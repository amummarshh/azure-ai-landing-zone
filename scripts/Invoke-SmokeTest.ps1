<#
.SYNOPSIS
Runs the smoke tests in tests/smoke against a deployed landing zone and writes JUnit results for the pipeline.
The caller must be a member of the runtime access group (sg-<prefix>-<env>-aigw-users).

.EXAMPLE
./scripts/Invoke-SmokeTest.ps1 -DeploymentName ailz-dev
#>
param(
    [Parameter(Mandatory)][string]$DeploymentName,
    [string]$ResultsPath = "$PSScriptRoot/../test-results/smoke.xml"
)
. "$PSScriptRoot/common.ps1"

if (-not (Get-Module -ListAvailable Pester | Where-Object { $_.Version -ge [version]'5.5.0' })) {
    Install-Module Pester -MinimumVersion 5.5.0 -Scope CurrentUser -Force -SkipPublisherCheck
}
Import-Module Pester -MinimumVersion 5.5.0

$outputs = Get-DeploymentOutputs -DeploymentName $DeploymentName
$env:AILZ_OUTPUTS_JSON = $outputs | ConvertTo-Json -Depth 20 -Compress

New-Item -ItemType Directory -Force -Path (Split-Path $ResultsPath) | Out-Null
$config = New-PesterConfiguration
$config.Run.Path = Resolve-Path "$PSScriptRoot/../tests/smoke"
$config.Run.Exit = $true
$config.Output.Verbosity = 'Detailed'
$config.TestResult.Enabled = $true
$config.TestResult.OutputFormat = 'JUnitXml'
$config.TestResult.OutputPath = $ResultsPath
Invoke-Pester -Configuration $config
