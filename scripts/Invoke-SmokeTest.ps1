<#
.SYNOPSIS
Runs the smoke tests in tests/smoke against a deployed landing zone, then writes a test report with every command,
HTTP request, status and raw response (tokens redacted) as Markdown, HTML and, when Edge or Chrome is installed, PDF.
Also writes JUnit XML for pipelines. The caller must be a member of the runtime access group
(sg-<prefix>-<env>-aigw-users).

.EXAMPLE
./scripts/Invoke-SmokeTest.ps1 -DeploymentName ailz-dev
# Report files land in ./test-results/
#>
param(
    [Parameter(Mandatory)][string]$DeploymentName,
    [string]$ResultsPath = "$PSScriptRoot/../test-results/smoke.xml",
    [switch]$NoReport
)
. "$PSScriptRoot/common.ps1"

if (-not (Get-Module -ListAvailable Pester | Where-Object { $_.Version -ge [version]'5.5.0' })) {
    Install-Module Pester -MinimumVersion 5.5.0 -Scope CurrentUser -Force -SkipPublisherCheck
}
Import-Module Pester -MinimumVersion 5.5.0

$outputs = Get-DeploymentOutputs -DeploymentName $DeploymentName
$env:AILZ_OUTPUTS_JSON = $outputs | ConvertTo-Json -Depth 20 -Compress

$resultsDir = Split-Path $ResultsPath
New-Item -ItemType Directory -Force -Path $resultsDir | Out-Null
$env:AILZ_EVIDENCE_FILE = Join-Path $resultsDir "evidence-$([guid]::NewGuid().ToString('N')).jsonl"

$config = New-PesterConfiguration
$config.Run.Path = Resolve-Path "$PSScriptRoot/../tests/smoke"
$config.Run.PassThru = $true
$config.Output.Verbosity = 'Detailed'
$config.TestResult.Enabled = $true
$config.TestResult.OutputFormat = 'JUnitXml'
$config.TestResult.OutputPath = $ResultsPath
$result = Invoke-Pester -Configuration $config

if (-not $NoReport) {
    Write-Step 'Test report'
    $report = & "$PSScriptRoot/New-SmokeTestReport.ps1" -PesterResult $result -EvidenceFile $env:AILZ_EVIDENCE_FILE `
        -Outputs $outputs -OutputDirectory (Resolve-Path $resultsDir) -DeploymentName $DeploymentName
    Write-Ok "Text (Markdown): $($report.Markdown)"
    Write-Ok "HTML:            $($report.Html)"
    if ($report.Pdf) { Write-Ok "PDF:             $($report.Pdf)" } else { Write-Warn 'No PDF: Edge or Chrome not found. Open the HTML file and print it to PDF.' }
}
Remove-Item $env:AILZ_EVIDENCE_FILE -ErrorAction SilentlyContinue

exit $result.FailedCount
