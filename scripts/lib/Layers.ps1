# Layer helpers for Deploy-LandingZone.ps1: turn the plan (lib/Config.ps1) into parameters for each Bicep layer,
# run the deployments and read their outputs back. Dot-source after common.ps1 and lib/Config.ps1.

Set-StrictMode -Version Latest

function Get-DeploymentNameFor($Plan, [string]$Layer) { return "$($Plan.workload)-$Layer" }

function Get-ArmTokenObjectId {
    # The object ID (oid) in the Azure Resource Manager access token. Needs no Microsoft Graph permission.
    $token = & az account get-access-token --query accessToken -o tsv 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $token) { return $null }
    try {
        $payload = $token.Split('.')[1].Replace('-', '+').Replace('_', '/'); $payload += '=' * ((4 - $payload.Length % 4) % 4)
        return ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($payload)) | ConvertFrom-Json).oid
    } catch { return $null }
}

function Get-DeployerIdentity {
    $account = Invoke-AzCli account show
    if ($account.user.type -eq 'servicePrincipal') {
        # A pipeline's workload identity usually can't read the directory (az ad sp show needs Microsoft Graph), so
        # read the object ID from the sign-in token first.
        $id = Get-ArmTokenObjectId
        if (-not $id) { $id = Invoke-AzCli ad sp show --id $account.user.name --query id }
        return [pscustomobject]@{ id = $id; type = 'ServicePrincipal'; name = $account.user.name }
    }
    $id = & az ad signed-in-user show --query id -o tsv 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $id) {
        # Microsoft Graph can refuse a cached token (for example continuous access evaluation:
        # TokenCreatedWithOutdatedPolicies). The Azure Resource Manager token carries the same object ID (oid).
        $id = Get-ArmTokenObjectId
        if (-not $id) { throw 'Could not read your object ID. Sign in again: az logout; az login --tenant <tenant-id>' }
        Write-Warn 'Microsoft Graph refused the cached sign-in; using the object ID from your Azure sign-in token. To clear it: az logout; az login.'
    }
    return [pscustomobject]@{ id = $id; type = 'User'; name = $account.user.name }
}

function Get-HubOwnerConflict($Plan) {
    # hub.mode new: the hub's default names (rg-hub-<region>, vnet-hub-<region>) don't include the workload, so a
    # second landing zone in the same subscription and region would redeploy the first one's hub with its own settings.
    # Returns a message when the hub VNet already exists and isn't this landing zone's (see Get-HubOwner); $null when
    # the hub is free or already ours.
    if ($Plan.hub.mode -ne 'new' -or -not $Plan.hub.subscriptionId) { return $null }
    $owner = Get-HubOwner $Plan.hub.subscriptionId $Plan.hub.resourceGroup $Plan.hub.vnetName $Plan.workload
    if (-not $owner) { return $null }
    return "hub.mode new: $($Plan.hub.resourceGroup)/$($Plan.hub.vnetName) already exists and belongs to $owner. Deploying would change that hub. Give this landing zone its own hub (hub.new.resourceGroup, vnetName, firewall.name, bastion.name), or use it with hub.mode existing."
}

function Get-JumpboxPassword {
    if ($env:AILZ_JUMPBOX_PASSWORD) {
        # Azure Pipelines passes $(NAME) through literally when the variable doesn't exist: never use that as a password.
        if ($env:AILZ_JUMPBOX_PASSWORD -match '^\$\(.*\)$') {
            throw "AILZ_JUMPBOX_PASSWORD is '$($env:AILZ_JUMPBOX_PASSWORD)': the pipeline variable it refers to is not defined. Add it (as a secret) to the variable group."
        }
        return $env:AILZ_JUMPBOX_PASSWORD
    }
    if (-not [Environment]::UserInteractive -or $env:TF_BUILD) {
        throw 'No jumpbox password: set AILZ_JUMPBOX_PASSWORD (in a pipeline, as a secret variable).'
    }
    $secure = Read-Host -AsSecureString 'Jumpbox administrator password (12+ characters: upper, lower, digit, symbol)'
    return [System.Net.NetworkCredential]::new('', $secure).Password
}

function ConvertTo-OutputTable($Outputs) {
    $t = @{}
    if ($null -eq $Outputs) { return $t }
    foreach ($p in $Outputs.PSObject.Properties) { $t[$p.Name] = $p.Value.value }
    return $t
}

function Get-LayerOutputs($Plan, [string]$Layer, [string]$SubscriptionId) {
    if (-not $SubscriptionId) { return $null }
    $name = Get-DeploymentNameFor $Plan $Layer
    $d = Invoke-AzCli deployment sub show -n $name --subscription $SubscriptionId --query '{state:properties.provisioningState, outputs:properties.outputs}' -AllowFailure
    if (-not $d -or $d.state -ne 'Succeeded') { return $null }
    return ConvertTo-OutputTable $d.outputs
}

function Get-LayerState($Plan) {
    # Outputs of layers that already ran, so a partial run (-Layer environments) has what it needs.
    $s = [ordered]@{ environments = @{} }
    $s.monitoring = Get-LayerOutputs $Plan 'monitoring' $Plan.monitoring.subscriptionId
    $s.connectivity = if ($Plan.hub.mode -eq 'new') { Get-LayerOutputs $Plan 'connectivity' $Plan.hub.subscriptionId } else { $null }
    $s.platform = if ($Plan.gateway.shared) { Get-LayerOutputs $Plan 'platform' $Plan.gateway.subscriptionId } else { $null }
    foreach ($e in $Plan.environments) { $s.environments[$e.name] = Get-LayerOutputs $Plan "env-$($e.name)" $e.subscriptionId }
    $s.insights = $null
    return $s
}

function Invoke-Layer {
    param($Plan, [string]$Name, [string]$SubscriptionId, [string]$Location, [string]$Template, [hashtable]$Parameters,
        [hashtable]$Secrets = @{}, [switch]$WhatIf)
    # An empty value would be dropped by PowerShell when calling az.cmd, and az would fail with the unclear
    # 'argument --subscription: expected one argument'. Stop here with the real cause instead.
    if ([string]::IsNullOrWhiteSpace($SubscriptionId)) {
        throw "Layer ${Name}: no subscription ID. Set it in $($Plan.source) (or its `${env:...} value in $(Get-EnvFilePath $Plan.source)) and run scripts/Test-LandingZoneConfig.ps1."
    }
    $deployment = Get-DeploymentNameFor $Plan $Name
    $genDir = Get-GeneratedDir $Plan.source
    New-Item -ItemType Directory -Force -Path $genDir | Out-Null
    $paramFile = Join-Path (Resolve-Path $genDir) "$Name.parameters.json"
    $doc = [ordered]@{
        '$schema'      = 'https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#'
        contentVersion = '1.0.0.0'
        parameters     = [ordered]@{}
    }
    foreach ($k in $Parameters.Keys) { $doc.parameters[$k] = @{ value = $Parameters[$k] } }
    $doc | ConvertTo-Json -Depth 30 | Set-Content -Path $paramFile -Encoding utf8

    # Secrets (the jumpbox password) never go in .generated. az can't take them on the command line safely: az is a
    # .cmd file on Windows, so cmd.exe would interpret characters such as & | ^ in the value. They go in a temporary
    # file that exists only while az submits the request: deployments are sent with --no-wait, the file is deleted as
    # soon as Azure has accepted them (seconds), and the layer then waits for the result.
    $usesSecrets = @($Secrets.Keys | Where-Object { (Get-Content $Template -Raw) -match "param $_ " })
    $common = @('--subscription', $SubscriptionId, '-l', $Location, '-f', $Template, '-n', $deployment, '-p', "@$paramFile")

    if ($WhatIf) {
        Write-Step "What-if: $Name ($deployment in $SubscriptionId)"
        $secretFile = New-LayerSecretFile $Secrets $usesSecrets
        try {
            $secretArgs = if ($secretFile) { @('-p', "@$secretFile") } else { @() }
            # Write-Host: show the preview (and let callers capture it) without making it part of this function's
            # return value, which must be the layer outputs only.
            & az deployment sub what-if @common @secretArgs --result-format ResourceIdOnly --only-show-errors 2>&1 | ForEach-Object { Write-Host "$_" }
            if ($LASTEXITCODE -ne 0) {
                Write-Warn 'What-if failed (it can for preview resource types); running preflight validation instead.'
                & az deployment sub validate @common @secretArgs --only-show-errors -o none
                if ($LASTEXITCODE -ne 0) { throw "Validation of layer $Name failed." }
                Write-Ok 'Preflight validation succeeded'
            }
        } finally { Remove-LayerSecretFile $secretFile }
        # Later layers need this layer's outputs. A preview can't create them, so use the outputs of the existing
        # deployment when there is one (null on a first deployment: the caller stops the preview there).
        return Get-LayerOutputs $Plan $Name $SubscriptionId
    }

    Write-Step "Deploying layer: $Name ($deployment in $SubscriptionId)"
    for ($attempt = 1; ; $attempt++) {
        $secretFile = New-LayerSecretFile $Secrets $usesSecrets
        try {
            $secretArgs = if ($secretFile) { @('-p', "@$secretFile") } else { @() }
            & az deployment sub create @common @secretArgs --no-wait --only-show-errors -o none
            $submitted = $LASTEXITCODE
        } finally { Remove-LayerSecretFile $secretFile }
        # Submitting never retries. Exit code 2 is an Azure CLI usage error (a bad or missing argument): nothing
        # reached Azure.
        if ($submitted -eq 2) { throw "Layer ${Name}: the Azure CLI rejected the command (see the error above); nothing was deployed." }
        # Any other non-zero exit: Azure refused the deployment before it started (invalid template, a policy
        # denial, another deployment of this layer still running). Nothing ran, so a retry would fail the same way.
        # Only a deployment that started and then failed is retried below (role assignments still propagating).
        if ($submitted -ne 0) { throw "Layer ${Name}: Azure rejected the deployment before it started (see the error above); nothing was deployed." }
        $provisioningState = Wait-LayerDeployment $deployment $SubscriptionId
        if ($provisioningState -eq 'Succeeded') { break }
        # Show the resources that really failed, with what to change; and don't retry what a retry can't fix
        # (capacity, quota, SKU, policy, names): only role assignments that hadn't applied yet are worth a retry.
        $failures = @(Show-DeploymentFailures $deployment $SubscriptionId)
        $permanent = @($failures | Where-Object { $_.permanent })
        if ($attempt -ge 2 -or $permanent.Count) {
            throw "Layer $Name failed ($provisioningState). Fix the cause above, then run the same command again: finished layers are skipped quickly."
        }
        Write-Warn 'The deployment failed; retrying once in 2 minutes (new role assignments can take minutes to apply).'
        Start-Sleep -Seconds 120
    }
    Write-Ok "Layer $Name deployed"
    return Get-LayerOutputs $Plan $Name $SubscriptionId
}

function Get-FailedOperations([string]$Deployment, [string]$SubscriptionId, [string]$ResourceGroup, [int]$Depth = 0) {
    # The failed resources of a deployment, following nested deployments (modules) down to the real resource.
    if ($Depth -gt 6) { return @() }
    $q = "[?properties.provisioningState=='Failed'].{type:properties.targetResource.resourceType, name:properties.targetResource.resourceName, rg:properties.targetResource.resourceGroup, error:properties.statusMessage}"
    $ops = if ($ResourceGroup) { Invoke-AzCli deployment operation group list -g $ResourceGroup -n $Deployment --subscription $SubscriptionId --query $q -AllowFailure }
    else { Invoke-AzCli deployment operation sub list -n $Deployment --subscription $SubscriptionId --query $q -AllowFailure }
    $result = @()
    foreach ($op in @($ops | Where-Object { $_ })) {
        if ($op.type -eq 'Microsoft.Resources/deployments') {
            $rg = if ($op.PSObject.Properties['rg'] -and $op.rg) { $op.rg } else { $ResourceGroup }
            $inner = @(Get-FailedOperations $op.name $SubscriptionId $rg ($Depth + 1))
            if ($inner.Count) { $result += $inner; continue }
        }
        # statusMessage is { error: { code, message, details } } or { code, message }.
        $e = $op.error; if ($e -and $e.PSObject.Properties['error']) { $e = $e.error }
        $code = if ($e -and $e.PSObject.Properties['code']) { "$($e.code)" } else { '' }
        $msg = if ($e -and $e.PSObject.Properties['message']) { "$($e.message)" } else { "$e" }
        # details can be present but null (@($null) has one item), so check the item itself.
        $d = if ($e -and $e.PSObject.Properties['details']) { $e.details | Where-Object { $_ } | Select-Object -First 1 } else { $null }
        if ($d) {
            if ($d.PSObject.Properties['code']) { $code = "$($d.code)"; $msg = "$($d.message)" }
        }
        $result += [pscustomobject]@{ type = $op.type; name = $op.name; code = $code; message = $msg }
    }
    return $result
}

function Get-FailureHint($Failure) {
    # What to change, and whether a retry can help. Codes from real failures of this landing zone.
    $t = "$($Failure.type)"; $c = "$($Failure.code)"; $m = "$($Failure.message)"
    # agent-data-* is the module with AI Search, Cosmos DB and Storage; AI Search is the one that runs out of capacity.
    # (When its resource group is gone, Azure can't return the inner operation, so recognise the module.)
    $isSearch = $t -like 'Microsoft.Search/*' -or ($t -eq 'Microsoft.Resources/deployments' -and "$($Failure.name)" -like 'agent-data-*')
    if ($c -eq 'InsufficientResourcesAvailable' -and $isSearch) {
        return @{ permanent = $true; clearSearchCapacity = $true; hint = 'AI Search has no capacity in that region right now. Run the pre-check: it tests AI Search capacity again (the remembered results were cleared), then nearby regions, and when you confirm one sets environments.<env>.data.searchLocation. Then deploy again. The private endpoint stays in the spoke.' } }
    if ($t -like 'Microsoft.DocumentDB/*' -and ($c -eq 'ServiceUnavailable' -or $m -match 'high demand')) {
        return @{ permanent = $true; hint = 'Cosmos DB has no capacity for new accounts in that region right now. Run the pre-check: it offers regions where your subscription may create Cosmos DB and, when you confirm one, sets environments.<env>.data.cosmosLocation. Then deploy again.' } }
    if ($c -in 'InsufficientResourcesAvailable', 'ZonalAllocationFailed', 'AllocationFailed', 'OverconstrainedAllocationRequest') {
        return @{ permanent = $true; hint = 'The region has no capacity for this resource right now. Try again later, or use another region (or VM size) for it.' } }
    if ($c -eq 'OperationNotAllowed' -and $m -match 'storage account type change') {
        return @{ permanent = $true; hint = 'The jumpbox OS disk type was changed outside the landing zone (often a cost automation on stopped VMs). Update the code (git pull): the deploy now keeps the existing disk type. Then deploy again.' } }
    if ($c -in 'SkuNotAvailable', 'NotAvailableForSubscription') {
        return @{ permanent = $true; hint = 'This size or SKU is restricted for your subscription in the region. Run the pre-check: it lists sizes you can use.' } }
    if ($c -match 'Quota' -or $m -match 'quota') {
        return @{ permanent = $true; hint = 'A quota is used up. Lower the capacity in the configuration, or request a quota increase (Azure portal > Quotas).' } }
    if ($c -eq 'SubscriptionNotRegisteredForFeature' -and $m -match 'BringYourOwnPublicI[pP]') {
        return @{ permanent = $true; hint = 'The subscription needs the Microsoft.Network/AllowBringYourOwnPublicIpAddress feature for these public IPs. Run ./scripts/Initialize-Prerequisites.ps1: it registers it (or: az feature register --namespace Microsoft.Network --name AllowBringYourOwnPublicIpAddress --subscription <sub>, wait for Registered, then az provider register --namespace Microsoft.Network). Then deploy again.' } }
    if ($c -eq 'RequestDisallowedByPolicy') {
        return @{ permanent = $true; hint = 'An Azure Policy assignment denies this resource. Ask your platform team for an exemption, or change the setting the policy names.' } }
    if ($c -in 'FlagMustBeSetForRestore', 'VaultAlreadyExists', 'CustomDomainInUse' -or $m -match 'soft.?deleted|purge') {
        return @{ permanent = $true; hint = 'A deleted resource with the same name still holds it. Purge it (the pre-check prints the command), then deploy again.' } }
    if ($c -match 'SkuChangeDisallowed|CannotChange|PropertyChangeNotAllowed' ) {
        return @{ permanent = $true; hint = 'This setting can''t be changed on an existing resource. Keep the deployed value, or delete and recreate the resource.' } }
    # "Another operation is in progress on the resource": two changes on one resource at the same time. Temporary.
    if ($c -in 'RequestConflict', 'AnotherOperationInProgress', 'OperationInProgress' -or $m -match 'Another operation is in progress') {
        return @{ permanent = $false; hint = 'Two changes hit the same resource at once; temporary. The script retries once; otherwise run the same command again.' } }
    if ($c -match 'AlreadyExists|NameNotAvailable|Conflict') {
        return @{ permanent = $true; hint = 'The name is taken. Change the name in the configuration (resource names follow workload and resourceGroups).' } }
    if ($c -in 'PrincipalNotFound', 'AuthorizationFailed', 'LinkedAuthorizationFailed', 'AnotherOperationInProgress', 'RetryableError', 'InternalServerError') {
        return @{ permanent = $false; hint = 'Usually temporary (new identities and role assignments take minutes to apply): the script retries once.' } }
    return @{ permanent = $false; hint = '' }
}

function Show-DeploymentFailures([string]$Deployment, [string]$SubscriptionId) {
    # Prints each failed resource, its error and what to do. Returns the failures with .permanent.
    $failures = @(Get-FailedOperations $Deployment $SubscriptionId '')
    foreach ($f in $failures) {
        $h = Get-FailureHint $f
        $f | Add-Member -NotePropertyName permanent -NotePropertyValue $h.permanent
        $msg = ($f.message -split "`n")[0]; if ($msg.Length -gt 300) { $msg = $msg.Substring(0, 300) + '...' }
        Write-Host "    XX  Failed: $($f.type) $($f.name)" -ForegroundColor Red
        Write-Host "        $($f.code): $msg" -ForegroundColor Red
        if ($h.hint) { Write-Host "        Fix: $($h.hint)" -ForegroundColor Yellow }
        # The pre-check remembers a passed AI Search capacity test for 12 hours (.generated/capacity-tests.json). The
        # capacity is gone now, so forget those results: otherwise the next pre-check would pass from memory without
        # testing, and the deploy would fail the same way again.
        if ($h.ContainsKey('clearSearchCapacity') -and $h.clearSearchCapacity) {
            $probeCache = Join-Path $PSScriptRoot '../../.generated/capacity-tests.json'
            if (Test-Path $probeCache) { Remove-Item $probeCache -Force -ErrorAction SilentlyContinue; Write-Host '        The remembered AI Search capacity results were cleared: the next pre-check tests again.' -ForegroundColor Yellow }
            # And this deployment's pre-check record (set by Deploy-LandingZone.ps1): the next deploy runs the full pre-check.
            $rec = Get-Variable -Name PrecheckRecordPath -Scope Script -ValueOnly -ErrorAction SilentlyContinue
            if ($rec -and (Test-Path $rec)) { Remove-Item $rec -Force -ErrorAction SilentlyContinue }
        }
    }
    return $failures
}

function Get-LayerSecretFolder { return Join-Path ([IO.Path]::GetTempPath()) 'ailz-deploy-secrets' }

function New-LayerSecretFile([hashtable]$Secrets, [string[]]$Keys) {
    if (-not $Keys -or -not $Keys.Count) { return $null }
    $dir = Get-LayerSecretFolder
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    # Windows: %TEMP% is already private to the user. Linux and macOS: /tmp is shared, so only the owner may enter.
    if (-not $IsWindows) { [IO.File]::SetUnixFileMode($dir, [IO.UnixFileMode]'UserRead, UserWrite, UserExecute') }
    # A run that was killed (terminal closed, crash) can't delete its file: remove any left over from earlier runs.
    Get-ChildItem $dir -Filter '*.json' -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -lt (Get-Date).AddMinutes(-10) } | Remove-Item -Force -ErrorAction SilentlyContinue
    $file = Join-Path $dir "$([guid]::NewGuid()).json"
    $doc = [ordered]@{
        '$schema'      = 'https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#'
        contentVersion = '1.0.0.0'
        parameters     = [ordered]@{}
    }
    foreach ($k in $Keys) { $doc.parameters[$k] = @{ value = $Secrets[$k] } }
    $doc | ConvertTo-Json -Depth 5 | Set-Content -Path $file -Encoding utf8
    return $file
}

function Remove-LayerSecretFile([string]$File) {
    if ($File) { Remove-Item $File -Force -ErrorAction SilentlyContinue }
}

function Wait-LayerDeployment([string]$Deployment, [string]$SubscriptionId) {
    # Polls a deployment sent with --no-wait until it finishes. Returns Succeeded, Failed or Canceled, and prints
    # the error when it didn't succeed.
    $start = Get-Date; $lastNote = $start; $misses = 0
    while ($true) {
        Start-Sleep -Seconds 20
        $state = & az deployment sub show -n $Deployment --subscription $SubscriptionId --query properties.provisioningState -o tsv --only-show-errors 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $state) {
            if (++$misses -ge 10) { throw "Lost track of deployment $Deployment (az deployment sub show keeps failing)." }
            continue
        }
        $misses = 0
        if ($state -in 'Succeeded', 'Failed', 'Canceled') { break }
        if (((Get-Date) - $lastNote).TotalMinutes -ge 5) {
            Write-Host "    ..  still deploying ($([int]((Get-Date) - $start).TotalMinutes) min, $state)"
            $lastNote = Get-Date
        }
    }
    if ($state -ne 'Succeeded') {
        $err = Invoke-AzCli deployment sub show -n $Deployment --subscription $SubscriptionId --query properties.error -AllowFailure
        if ($err) {
            Write-Warn "$($err.code): $($err.message)"
            # StrictMode: details is not always present.
            $details = if ($err.PSObject.Properties['details']) { @($err.details) } else { @() }
            foreach ($d in $details | Where-Object { $_ }) { Write-Warn "  $($d.code): $($d.message)" }
        }
    }
    return $state
}

# ---------------------------------------------------------------------------------------------------------------
# Parameters per layer
# ---------------------------------------------------------------------------------------------------------------

function Get-JumpboxOsDiskType($Environment) {
    # Azure refuses to change an existing VM's OS disk type through the VM, and an automation (for example a cost
    # policy that moves stopped VMs to Standard HDD) may have changed it since the first deploy. Keep what is there.
    $default = 'StandardSSD_LRS'
    if (-not [bool](Get-Value $Environment.features 'jumpbox' $false)) { return $default }
    $diskId = Invoke-AzCli vm show -g $Environment.networkRg -n $Environment.jumpboxVm --subscription $Environment.subscriptionId `
        --query storageProfile.osDisk.managedDisk.id -AllowFailure
    if (-not $diskId) { return $default }
    $sku = "$(Invoke-AzCli disk show --ids "$diskId" --query sku.name -AllowFailure)"
    if (-not $sku) { return $default }
    if ($sku -ne $default) { Write-Warn "Jumpbox $($Environment.jumpboxVm): its OS disk is $sku (changed outside the landing zone); kept as is." }
    return $sku
}

function Get-JumpboxRange($Environment) {
    if (-not [bool](Get-Value $Environment.features 'jumpbox' $false)) { return $null }
    if ($Environment.spokeMode -eq 'new') { return Get-CidrSubnet $Environment.addressSpace 27 38 }
    return Get-Value $Environment.existingSubnets 'jumpbox.addressPrefix' $null
}

function Get-FirewallSnat($Plan) {
    # Whether the hub firewall translates the source address of traffic to private addresses. Needed when traffic
    # crosses the hub between two VNets that aren't peered with each other: the reply has no route back to the
    # original source, so the firewall must make itself the source. auto turns it on only for a dedicated AI Gateway,
    # whose calls to the spokes' Foundry private endpoints depend on it. A jumpbox reaching another environment's
    # spoke needs it too: set firewall.snatPrivateTraffic: true for that.
    switch ($Plan.firewall.snatPrivateTraffic) {
        'true' { return $true }
        'false' { return $false }
    }
    return $Plan.gateway.placement -eq 'dedicated'
}

function Get-GatewaySubnetRanges($Plan) {
    # The AI Gateway private routing subnets that egress through the hub firewall: only they need TCP 6380 to the
    # gateway's managed Redis. Shared gateway: its subnet. perEnvironment: snet-aigw of each spoke (/24 #1 of a new
    # spoke; the configured prefix of an existing one, else its whole address space).
    if ($Plan.gateway.shared) { return @($Plan.gateway.subnetPrefix | Where-Object { $_ }) }
    return @($Plan.environments | ForEach-Object {
            if ($_.spokeMode -eq 'new' -and $_.addressSpace) { Get-CidrSubnet $_.addressSpace 24 1 }
            elseif (Get-Value $_.existingSubnets 'gateway.addressPrefix') { Get-Value $_.existingSubnets 'gateway.addressPrefix' }
            elseif ($_.addressSpace) { $_.addressSpace }
        } | Where-Object { $_ })
}

function Get-ConnectivityParameters($Plan, $State) {
    $spokes = @($Plan.environments | Where-Object { $_.addressSpace } | ForEach-Object { $_.addressSpace })
    $gatewayRanges = @()
    if ($Plan.gateway.placement -eq 'hub') { $gatewayRanges = @($Plan.gateway.subnetPrefix) }
    elseif ($Plan.gateway.placement -eq 'dedicated' -and $Plan.gateway.addressSpace) { $gatewayRanges = @($Plan.gateway.addressSpace) }
    elseif ($Plan.gateway.placement -eq 'dedicated' -and $Plan.gateway.subnetPrefix) { $gatewayRanges = @($Plan.gateway.subnetPrefix) }
    return @{
        gatewayRedisSourceRanges = @(Get-GatewaySubnetRanges $Plan)
        location                = $Plan.hub.region
        resourceGroupName       = $Plan.hub.resourceGroup
        vnetName                = $Plan.hub.vnetName
        addressSpace            = $Plan.hub.addressSpace
        firewallName            = $Plan.hub.firewallName
        firewallSku             = $Plan.hub.firewallSku
        firewallAzureServiceTags = @($Plan.firewall.azureServiceTags)
        firewallJumpboxInternetAccess = [bool]$Plan.firewall.jumpboxInternetAccess
        firewallSnatPrivateTraffic = Get-FirewallSnat $Plan
        bastionName             = $Plan.hub.bastionName
        bastionSku              = $Plan.hub.bastionSku
        gatewaySubnetName       = $(if ($Plan.gateway.placement -eq 'hub') { $Plan.gateway.subnetName } else { '' })
        gatewaySubnetPrefix     = $(if ($Plan.gateway.placement -eq 'hub') { $Plan.gateway.subnetPrefix } else { '' })
        spokeAddressRanges      = $spokes
        gatewayAddressRanges    = $gatewayRanges
        jumpboxSubnetRanges     = @($Plan.environments | ForEach-Object { Get-JumpboxRange $_ } | Where-Object { $_ })
        logAnalyticsWorkspaceId = $State.monitoring.logAnalyticsWorkspaceId
        tags                    = $Plan.tags
    }
}

function Get-HubFirewallIp($Plan, $State) {
    if ($Plan.hub.mode -eq 'new' -and $State.connectivity) { return $State.connectivity.firewallPrivateIp }
    return "$($Plan.hub.firewallPrivateIp)"
}

function Get-PlatformParameters($Plan, $State) {
    $g = $Plan.gateway
    $isDedicatedNew = $g.placement -eq 'dedicated' -and $g.networkMode -eq 'new'
    return @{
        location                   = $g.region
        resourceGroupName          = $g.resourceGroup
        gatewayName                = $g.name
        placement                  = $g.placement
        subnetName                 = $g.subnetName
        subnetPrefix               = "$($g.subnetPrefix)"
        createSubnetInExistingVnet = (($g.placement -eq 'hub' -and $Plan.hub.mode -eq 'existing') -or ($g.placement -eq 'dedicated' -and $g.networkMode -eq 'existing' -and $g.subnetPrefix))
        existingVnetId             = $(if ($g.placement -eq 'hub') { $Plan.hub.vnetId } elseif (-not $isDedicatedNew) { "$($g.vnetId)" } else { '' })
        dedicatedVnetName          = $(if ($isDedicatedNew) { $g.vnetName } else { '' })
        dedicatedAddressSpace      = $(if ($isDedicatedNew) { $g.addressSpace } else { '' })
        hubVnetId                  = "$($Plan.hub.vnetId)"
        hubFirewallIp              = Get-HubFirewallIp $Plan $State
        hubDnsZonesResourceGroupId = "$($Plan.hub.dnsZonesResourceGroupId)"
        mcpServers                 = $g.mcpServers
        mcpCallsPerMinutePerCaller = $g.mcpCallsPerMinutePerCaller
        tokensPerMinutePerCaller   = $g.baseline.tokensPerMinutePerCaller
        requestsPerMinutePerCaller = $g.baseline.requestsPerMinutePerCaller
        costPerCallerPerDay        = $g.baseline.costPerCallerPerDay
        contentSafetySeverity      = $g.baseline.contentSafetySeverity
        allowedClientCidrs         = $g.baseline.allowedClientCidrs
        tags                       = $Plan.tags
    }
}

function Get-ModelSettings($Models) {
    $endpoints = @{
        primary    = @('/openai/v1/chat/completions', '/openai/v1/responses')
        failover   = @('/openai/v1/chat/completions', '/openai/v1/responses')
        embeddings = @('/openai/v1/embeddings')
    }
    $m = [ordered]@{}
    foreach ($k in 'primary', 'failover', 'embeddings') {
        $src = $Models[$k]
        $m[$k] = [ordered]@{
            deploymentName     = "$($src.deploymentName)"
            modelName          = "$($src.modelName)"
            modelVersion       = "$($src.modelVersion)"
            skuName            = "$($src.skuName)"
            capacity           = [int]$src.capacity
            supportedEndpoints = $endpoints[$k]
        }
    }
    # More chat models (they join chat-auto with features.autoModelSelection).
    $m.additional = @(@(Get-Value $Models 'additional' @()) | Where-Object { $_ } | ForEach-Object {
            [ordered]@{
                deploymentName     = "$($_.deploymentName)"
                modelName          = "$($_.modelName)"
                modelVersion       = "$($_.modelVersion)"
                skuName            = "$($_.skuName)"
                capacity           = [int]$_.capacity
                supportedEndpoints = $endpoints.primary
            } })
    return $m
}

function Get-EnvironmentParameters($Plan, $Environment, $State, $Deployer) {
    $e = $Environment
    $g = $Plan.gateway
    $platform = $State.platform
    $runtime = @($e.runtimePrincipals | Where-Object { $_ -and "$($_.objectId)" } | ForEach-Object {
            @{ objectId = "$($_.objectId)"; type = "$(Get-Value $_ 'type' 'User')" } })
    # A pipeline identity runs the smoke tests after deploying, so it needs the same runtime access.
    if (-not $runtime.Count -or ($Deployer.type -eq 'ServicePrincipal' -and $Deployer.id -notin @($runtime | ForEach-Object { $_.objectId }))) {
        $runtime += @{ objectId = $Deployer.id; type = $Deployer.type }
    }
    # Managed identities are named id-<workload>-<env>-<region>-workload (and -aigw-backend). Environments deployed
    # before that used the VNet name (id-vnet-<...>-workload); keep it there, because a new name would create new
    # identities and leave the existing role assignments on the old ones.
    $identityPrefix = $e.base
    $legacy = & az identity show -g $e.opsRg -n "id-$($e.vnetName)-workload" --subscription $e.subscriptionId --query id -o tsv --only-show-errors 2>$null
    if ($LASTEXITCODE -eq 0 -and $legacy) { $identityPrefix = $e.vnetName }
    $gatewayParam = [ordered]@{ placement = $g.placement; shared = [bool]$g.shared }
    if ($g.shared) {
        if (-not $platform) { throw 'The platform layer has no outputs yet. Deploy it first (-Layer platform).' }
        $gatewayParam.name = $g.name
        $gatewayParam.resourceGroup = $g.resourceGroup
        $gatewayParam.subscriptionId = $g.subscriptionId
        $gatewayParam.backendPrincipalIds = @($platform.backendIdentityPrincipalId, $platform.gatewayPrincipalId)
        $gatewayParam.backendClientId = $platform.backendIdentityClientId
        $gatewayParam.mcpServerNames = @($platform.mcpServerNames)
    }
    return @{
        environmentName      = $e.name
        location             = $e.region
        suffix               = $e.suffix
        tags                 = $Plan.tags
        names                = [ordered]@{
            networkRg     = $e.networkRg
            aiRg          = $e.aiRg
            opsRg         = $e.opsRg
            gatewayRg     = $e.gatewayResourceGroup
            gatewayName   = $e.gatewayName
            vnetName      = $e.vnetName
            identityPrefix = $identityPrefix
            hubLinkName   = $e.hubLinkName
            modelsAccount = $e.modelsAccount
            agentsAccount = $e.agentsAccount
            projectName   = $e.projectName
            modelsProjectName = $e.modelsProjectName
            appInsights   = $e.appInsightsName
            jumpboxVm     = $e.jumpboxVm
        }
        spoke                = [ordered]@{
            mode         = $e.spokeMode
            addressSpace = "$($e.addressSpace)"
            vnetId       = "$($e.vnetId)"
            peerToHub    = [bool]$e.peerToHub
            linkDnsZones = $(if ($e.spokeMode -eq 'existing') { [bool]$e.linkDnsZones } else { $true })
            subnets      = $(if ($e.spokeMode -eq 'existing') { $e.existingSubnets } else { @{} })
        }
        hub                  = [ordered]@{
            mode                    = $Plan.hub.mode
            vnetId                  = "$($Plan.hub.vnetId)"
            firewallIp              = Get-HubFirewallIp $Plan $State
            dnsZonesResourceGroupId = "$($Plan.hub.dnsZonesResourceGroupId)"
            bastionSubnetPrefix     = "$($Plan.hub.bastionSubnetPrefix)"
            jumpboxSubnetRanges     = @($Plan.environments | ForEach-Object { Get-JumpboxRange $_ } | Where-Object { $_ })
        }
        gateway              = $gatewayParam
        mcpServers           = $(if ($g.shared) { @() } else { $g.mcpServers })
        mcpCallsPerMinutePerCaller = $g.mcpCallsPerMinutePerCaller
        baseline             = $g.baseline
        models               = Get-ModelSettings $e.models
        governance           = $e.governance
        features             = $e.features
        runtimePrincipals    = $runtime
        searchSku            = $e.searchSku
        searchLocation       = "$($e.searchLocation)"
        cosmosLocation       = "$($e.cosmosLocation)"
        jumpboxAdminUsername = $e.jumpboxAdminUsername
        jumpboxVmSize        = $e.jumpboxVmSize
        jumpboxOsDiskType    = Get-JumpboxOsDiskType $e
        autoModelSelectionSettings = $e.autoModelSelection
        firewallAzureServiceTags = @($Plan.firewall.azureServiceTags)
        firewallJumpboxInternetAccess = [bool]$Plan.firewall.jumpboxInternetAccess
        logAnalyticsWorkspaceId = $State.monitoring.logAnalyticsWorkspaceId
        budgetContactEmails  = @($Plan.monitoring.alertEmails)
    }
}

function Get-InsightsParameters($Plan, $State) {
    $gatewayRanges = @()
    if ($Plan.gateway.shared -and $Plan.gateway.subnetPrefix) { $gatewayRanges += "$($Plan.gateway.subnetPrefix)" }
    if (-not $Plan.gateway.shared) {
        $gatewayRanges += @($Plan.environments | Where-Object { $_.addressSpace -and $_.spokeMode -eq 'new' } | ForEach-Object { Get-CidrSubnet $_.addressSpace 24 1 })
    }
    $models = @($Plan.environments | ForEach-Object {
            "/subscriptions/$($_.subscriptionId)/resourceGroups/$($_.aiRg)/providers/Microsoft.CognitiveServices/accounts/$($_.modelsAccount)" })
    $models = @($models | Where-Object { Invoke-AzCli resource show --ids $_ --query id -AllowFailure })
    # For the dashboard: which Foundry account belongs to which environment (names as Azure Monitor reports them).
    $foundry = @($Plan.environments | ForEach-Object {
            @{ environment = $_.name; models = "$($_.modelsAccount)"; agents = "$($_.agentsAccount)" } })
    return @{
        location                = $Plan.monitoring.region
        resourceGroupName       = $Plan.monitoring.resourceGroup
        logAnalyticsWorkspaceId = $State.monitoring.logAnalyticsWorkspaceId
        gatewayAppInsightsId    = $State.monitoring.gatewayAppInsightsId
        actionGroupId           = $State.monitoring.actionGroupId
        gatewaySubnetRanges     = @($gatewayRanges)
        modelsAccountIds        = $models
        alertPrefix             = $Plan.workload
        foundryAccounts         = $foundry
        deployDashboard         = [bool]$Plan.monitoring.dashboard
        dashboardName           = $Plan.monitoring.dashboardName
        tags                    = $Plan.tags
    }
}

function Get-Gateways($Plan, $State, [object[]]$Environments = $Plan.environments) {
    # Per-environment gateways: only those of the given environments (Deploy-LandingZone -Environment).
    if ($Plan.gateway.shared) {
        return @([pscustomobject]@{ id = $State.platform.gatewayId; baseline = @($State.platform.baselinePolicies) })
    }
    return @($Environments | Where-Object { $State.environments[$_.name] } | ForEach-Object {
            $o = $State.environments[$_.name]
            [pscustomobject]@{ id = $o.AI_GATEWAY_ID; baseline = @($o.AI_GATEWAY_BASELINE_POLICIES) } })
}
