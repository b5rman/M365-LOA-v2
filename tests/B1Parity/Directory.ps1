. "$PSScriptRoot/Fixtures.ps1"

# Stub only the two Graph transports. Rejections are recorded before throwing because
# the real resolver catches a failed size request, and the collectors can catch page failures.
function Invoke-B1Reply($Method,$Uri,$Headers,[switch]$Size) {
    $d = $global:B1Directory
    try {
        $path = Get-B1Endpoint '/v1.0/' ([string]$Uri) { Get-MgContext } { param($name) Get-MgEnvironment -Name $name }
    } catch { $d.Unexpected.Add('origin'); throw }
    if ($Method -ne 'GET') { $d.Unexpected.Add('method'); throw 'GET only' }
    if ($path -match '/groups/([^/]+)/transitiveMembers/(.+)$') {
        $group=$d.ByKey[$Matches[1]]
        $tail=$Matches[2]
        if (!$group) { $d.Unexpected.Add('group'); throw 'Unknown group' }
        $name=$group.Name
        $query=([uri]$path).Query.TrimStart('?')
        $fields=if ($Headers) {
            foreach ($k in $Headers.Keys | Sort-Object) { "$($k.ToLowerInvariant())=$($Headers[$k])" }
        }
        $details="|query=$query|headers=$($fields -join '&')"
        $members=$group.Members
        if (!$d.Consent -and $group.Visibility -eq 'HiddenMembership') { $members=@() }
        if ($Size -and $tail -eq '$count' -and $Headers.ConsistencyLevel -eq 'eventual') {
            $d.Requests.Add("size:$name$details")
            if ($group.Mode -eq 'Large') { return 10001 }
            return $members.Count
        }
        if (!$Size -and $tail -like 'microsoft.graph.user*') {
            $page = if ($path -like '*skiptoken=second') { 2 } else { 1 }
            $key="page:${name}:$page"
            $d.Requests.Add("$key$details")
            if ($d.Attempts[$key]) { $d.Retries++ } else { $d.Pages++ }
            $d.Attempts[$key]++
            if ($group.Mode -eq 'Fail' -or ($group.Mode -eq 'Partial' -and $page -eq 2)) { throw 'Scheduled page failure' }
            $reply=@{}
            if ($page -eq 1 -and $group.Mode -in 'Partial','Continued') {
                $reply['@odata.nextLink']="$path&`$skiptoken=second"
                $members = @(if ($group.Mode -eq 'Partial') { 1 })
            }
            $reply.value=@(foreach ($i in $members) { @{ userPrincipalName=$d.Users[$i-1] } })
            $reply['@odata.count']=if ($group.Mode -in 'Partial','Continued') { $group.Members.Count } else { $reply.value.Count }
            if ($group.Mode -eq 'Shortfall') { $reply['@odata.count']++ }
            return $reply
        }
    }
    if (!$Size -and $path -match '/directoryRoles/role/members$') {
        return @{ value=@(
            @{'@odata.type'='#microsoft.graph.group'; id=$d.Groups.roleMembers.Key}
            @{'@odata.type'='#microsoft.graph.user'; userPrincipalName=$d.Users[2]}
        ) }
    }
    if (!$Size -and $path -match '/identity/conditionalAccess/policies\?') {
        if ($d.Shape -eq 'Unavailable' -or $d.FailPolicyList) { throw 'Scheduled policy failure' }
        return @{ value=$d.Policies.ToArray() }
    }
    if (!$Size -and $path -match '/(roleManagement/directory/(roleDefinitions|roleEligibilityScheduleInstances|roleAssignmentScheduleInstances)|deviceManagement/managedDevices|deviceAppManagement/(managedAppPolicies|windowsManagedAppProtections|managedAppRegistrations|iosManagedAppProtections|androidManagedAppProtections|targetedManagedAppConfigurations|windowsInformationProtectionPolicies|mdmWindowsInformationProtectionPolicies|defaultManagedAppProtections))(\?|$)') {
        return @{ value=@() }
    }
    $d.Unexpected.Add(($path -split '\?')[0] -replace '^https://[^/]+','')
    throw 'Unexpected offline request'
}

function global:Get-MgDirectoryRole {
    param([switch]$All)
    if (!$global:B1Directory.AdminRolesLoaded) { throw 'Scheduled role listing failure' }
    if ($global:B1Directory.Shape -eq 'Roles') {
        [pscustomobject]@{ Id='role'; RoleTemplateId=$global:B1Directory.Template; DisplayName='Synthetic Role' }
    }
}
function global:Get-MgContext {
    @{ AuthType='AppOnly'; Environment='Global'; Scopes=@(if ($global:B1Directory.Consent) { 'Member.Read.Hidden' }) }
}
function global:Get-MgEnvironment {
    param($Name)
    if ($Name -eq 'Global') { @{ Name=$Name; GraphEndpoint='https://graph.microsoft.com' } }
}
function global:Invoke-MgGraphRequest { param($Method,$Uri,$Headers) Invoke-B1Reply $Method $Uri $Headers -Size }
function global:Invoke-GraphWithRetry { param($Method,$Uri,$Headers) Invoke-B1Reply $Method $Uri $Headers }
function global:Get-AtpPolicyForO365 { [pscustomobject]@{ EnableATPForSPOTeamsODB=$false } }
function global:Get-ATPBuiltInProtectionRule {}
function global:Get-ATPProtectionPolicyRule {}
function global:Get-SafeAttachmentRule {}
function global:Get-AntiPhishRule {}
function global:Get-EXORecipient { param($Identity) @{ ExternalDirectoryObjectId=$global:B1Directory.Groups[$Identity].Key } }
function global:Get-SafeLinksRule {
    if ($global:B1Directory.Shape -eq 'Unavailable') { throw 'Scheduled Safe Links failure' }
    [pscustomobject]@{ Name='Scope'; State='Enabled'; SentToMemberOf=@('target'); ExceptIfSentToMemberOf=@('exception') }
}
