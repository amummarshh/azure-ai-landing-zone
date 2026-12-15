# Shared helpers for the landing zone scripts. Dot-source it: . "$PSScriptRoot/common.ps1"
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Azure Pipelines leaves $(NAME) as literal text when a variable group lacks NAME (for example a secret mapped with
# env: AILZ_JUMPBOX_PASSWORD: $(AILZ_JUMPBOX_PASSWORD)). Treat such values as not set.
if ($env:TF_BUILD) {
    Get-ChildItem env: | Where-Object { $_.Name -like 'AILZ_*' -and $_.Value -match '^\$\([A-Za-z0-9_.]+\)$' } | ForEach-Object { Remove-Item "env:$($_.Name)" }
}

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

function Invoke-HeadlessPrint {
    <#
    .SYNOPSIS
    Prints a page to PDF with a headless Edge or Chrome, and returns $true when the PDF was written.
    Headless Edge sometimes keeps running after it has written the PDF; waiting for it to exit (& msedge ... | Out-Null)
    then hangs forever. So: print to a new temporary file, stop waiting once that file stops growing, stop the browser,
    and move the file into place (an older PDF at the same path is replaced only by a complete new one).
    .EXAMPLE
    Invoke-HeadlessPrint -Browser $edge -Url $fileUri -Pdf "$base.pdf"
    #>
    param(
        [Parameter(Mandatory)][string]$Browser,
        [Parameter(Mandatory)][string]$Url,
        [Parameter(Mandatory)][string]$Pdf,
        [string[]]$ExtraArguments = @(),
        [int]$TimeoutSeconds = 120
    )
    $tmp = Join-Path ([IO.Path]::GetTempPath()) "ailz-print-$([guid]::NewGuid().ToString('N')).pdf"
    # Start-Process joins the arguments with spaces, so quote the ones that can contain spaces.
    $arguments = @('--headless=new', '--disable-gpu', '--no-pdf-header-footer') + $ExtraArguments + @("""--print-to-pdf=$tmp""", """$Url""")
    $start = @{ FilePath = $Browser; ArgumentList = ($arguments -join ' '); PassThru = $true }
    # On Linux a headless browser fills the log with errors that don't matter: keep them out of it.
    $errorLog = $null
    if (-not $IsWindows) { $errorLog = "$tmp.log"; $start.RedirectStandardError = $errorLog }
    $process = Start-Process @start
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $lastSize = -1
    while (-not $process.HasExited -and (Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 1
        if (Test-Path $tmp) {
            $size = (Get-Item $tmp).Length
            if ($size -gt 0 -and $size -eq $lastSize) { break }
            $lastSize = $size
        }
    }
    if (-not $process.HasExited) { try { $process.Kill($true) } catch { } }
    if ($errorLog) { Remove-Item $errorLog -ErrorAction SilentlyContinue }
    if (-not (Test-Path $tmp) -or (Get-Item $tmp).Length -eq 0) { Remove-Item $tmp -ErrorAction SilentlyContinue; return $false }
    Move-Item -Path $tmp -Destination $Pdf -Force
    return $true
}
