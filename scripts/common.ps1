# Shared helpers for the landing zone scripts. Dot-source it: . "$PSScriptRoot/common.ps1"
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-AzCli {
    <#
    .SYNOPSIS
    Runs an Azure CLI command, throws on failure, and returns the parsed JSON output (or $null).
    .EXAMPLE
    $sub = Invoke-AzCli account show
    #>
    param(
        [Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments,
        [switch]$AllowFailure
    )
    $output = & az @Arguments --only-show-errors -o json 2>&1
    $exit = $LASTEXITCODE
    $text = ($output | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n"
    if ($exit -ne 0) {
        $err = ($output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] }) -join "`n"
        if ($AllowFailure) { return $null }
        throw "az $($Arguments -join ' ') failed ($exit): $err $text"
    }
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    try { return $text | ConvertFrom-Json -Depth 50 } catch { return $text }
}

function Write-Step([string]$Message) {
    Write-Host ''
    Write-Host "==> $Message" -ForegroundColor Cyan
}

function Write-Ok([string]$Message) {
    Write-Host "    OK  $Message" -ForegroundColor Green
}

function Write-Warn([string]$Message) {
    Write-Host "    !!  $Message" -ForegroundColor Yellow
}

function Get-DeploymentOutputs {
    <#
    .SYNOPSIS
    Returns the outputs of a subscription-scope deployment as a hashtable of name to value.
    #>
    param(
        [Parameter(Mandatory)][string]$DeploymentName,
        [string]$SubscriptionId
    )
    $subArgs = @()
    if ($SubscriptionId) { $subArgs = @('--subscription', $SubscriptionId) }
    $outputs = Invoke-AzCli deployment sub show -n $DeploymentName @subArgs --query properties.outputs
    $result = @{}
    # ARM can return output names with altered casing (for example rG_AI). Every output name of the environment
    # layer (infra/layers/environment.bicep) is upper case, so normalize to that.
    foreach ($p in $outputs.PSObject.Properties) { $result[$p.Name.ToUpperInvariant()] = $p.Value.value }
    return $result
}

function Wait-Until {
    <#
    .SYNOPSIS
    Calls a script block until it returns a truthy value or the timeout passes.
    #>
    param(
        [Parameter(Mandatory)][scriptblock]$Condition,
        [Parameter(Mandatory)][string]$Description,
        [int]$TimeoutSeconds = 900,
        [int]$IntervalSeconds = 15
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        $value = & $Condition
        if ($value) { return $value }
        Write-Host "    ..  waiting for $Description"
        Start-Sleep -Seconds $IntervalSeconds
    }
    throw "Timed out after $TimeoutSeconds seconds waiting for $Description"
}
