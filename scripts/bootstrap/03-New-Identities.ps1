<#
.SYNOPSIS
Creates the Microsoft Entra objects the landing zone needs. Idempotent.
  - Group sg-<prefix>-<env>-aigw-users: members may call the gateway (AI Gateway Models User and Tools User)
  - App registration sp-<prefix>-pipeline: the Azure Pipelines deployment identity (workload identity federation;
    04-Initialize-AzureDevOps.ps1 adds the federated credential)
  - Role assignments for the pipeline identity:
      dev subscription:  Contributor + Role Based Access Control Administrator (constrained to non-privileged roles)
      hub resource group: Network Contributor (peering and DNS zone links)
  - Adds you and the pipeline identity to the group, so both can run the smoke tests

.EXAMPLE
./scripts/bootstrap/03-New-Identities.ps1 -DevSubscriptionId <id> -ConnectivitySubscriptionId <id>
#>
param(
    [Parameter(Mandatory)][string]$DevSubscriptionId,
    [string]$ConnectivitySubscriptionId,
    [string]$HubResourceGroup = 'rg-hub-eus2',
    [string]$Prefix = 'ailz',
    [string]$EnvironmentName = 'dev'
)
. "$PSScriptRoot/../common.ps1"

$groupName = "sg-$Prefix-$EnvironmentName-aigw-users"
$appName = "sp-$Prefix-pipeline"

Write-Step "Entra group $groupName"
$group = Invoke-AzCli ad group list --display-name $groupName --query '[0]'
if (-not $group) {
    $group = Invoke-AzCli ad group create --display-name $groupName --mail-nickname $groupName `
        --description "Callers of the $Prefix $EnvironmentName AI Gateway (models and MCP tools)."
}
Write-Ok "Group object ID: $($group.id)"

Write-Step "App registration $appName"
$app = Invoke-AzCli ad app list --display-name $appName --query '[0]'
if (-not $app) { $app = Invoke-AzCli ad app create --display-name $appName --sign-in-audience AzureADMyOrg }
$sp = Invoke-AzCli ad sp list --filter "appId eq '$($app.appId)'" --query '[0]'
if (-not $sp) { $sp = Invoke-AzCli ad sp create --id $app.appId }
Write-Ok "Client ID: $($app.appId)  Object ID: $($sp.id)"

Write-Step 'Role assignments for the pipeline identity'
# RBAC Administrator, limited so the pipeline can't grant Owner, User Access Administrator or RBAC Administrator.
$rbacAdmin = 'f58310d9-a9f6-439a-9e8d-f62e7b41a168'
$blocked = '8e3af657-a8ff-443c-a75c-2fe8c4bcb635, 18d7d88d-d35e-4fb5-a5c3-7773c20a72d9, f58310d9-a9f6-439a-9e8d-f62e7b41a168'
$condition = "((!(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})) OR (@Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAllValues:GuidNotEquals {$blocked})) AND ((!(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})) OR (@Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAllValues:GuidNotEquals {$blocked}))"
$assignments = @(
    @{ Role = 'Contributor'; Scope = "/subscriptions/$DevSubscriptionId"; Condition = $null }
    @{ Role = $rbacAdmin; Scope = "/subscriptions/$DevSubscriptionId"; Condition = $condition }
)
if ($ConnectivitySubscriptionId) {
    $assignments += @{ Role = 'Network Contributor'; Scope = "/subscriptions/$ConnectivitySubscriptionId/resourceGroups/$HubResourceGroup"; Condition = $null }
}
foreach ($a in $assignments) {
    $existing = Invoke-AzCli role assignment list --assignee $sp.id --scope $a.Scope --role $a.Role --query '[0].id'
    if (-not $existing) {
        $cmd = @('role', 'assignment', 'create', '--assignee-object-id', $sp.id, '--assignee-principal-type', 'ServicePrincipal', '--role', $a.Role, '--scope', $a.Scope)
        if ($a.Condition) { $cmd += @('--condition', $a.Condition, '--condition-version', '2.0') }
        Invoke-AzCli @cmd | Out-Null
    }
    Write-Ok "$($a.Role) on $($a.Scope)"
}

Write-Step "Group members"
$me = Invoke-AzCli ad signed-in-user show
foreach ($member in @($me.id, $sp.id)) {
    $isMember = Invoke-AzCli ad group member check --group $group.id --member-id $member --query value
    if (-not $isMember) { Invoke-AzCli ad group member add --group $group.id --member-id $member | Out-Null }
}
Write-Ok "You and $appName are members of $groupName"

Write-Host ''
Write-Host 'Save these values; the pipeline and params/*.bicepparam read them:' -ForegroundColor Green
[pscustomobject]@{
    RUNTIME_ACCESS_GROUP_ID = $group.id
    PIPELINE_CLIENT_ID      = $app.appId
    PIPELINE_OBJECT_ID      = $sp.id
    TENANT_ID               = (Invoke-AzCli account show --query tenantId)
} | Format-List
