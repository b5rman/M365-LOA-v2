# Both archives use the same SDK boundary. No installed Graph command is available.
param($Root,$Destination)
$ErrorActionPreference='Stop'
$env:PSModulePath=Join-Path $PSHOME 'Modules'
. "$PSScriptRoot/CaConsultantFixtures.ps1"
. "$PSScriptRoot/B1Parity/Transfer.ps1"
foreach ($module in 'Helpers','EntraCollection') {
    Import-Module "$Root/modules/$module.psm1" -DisableNameChecking
}
function Get-MgDirectoryRole {
    param([switch]$All)
    if (!$All) { $unexpected.Add("roles") }
    if ($case -eq 'Role') { @{Id='role';RoleTemplateId=$role;DisplayName='Fixture'} }
}
function Get-MgContext { @{Environment='Global';Scopes=@();AuthType='AppOnly'} }
function Get-MgEnvironment { @{Name='Global';GraphEndpoint='https://graph.microsoft.com'} }
function Invoke-MgGraphRequest {
    param($Method,$Uri,$Headers,$ErrorAction)
    if ($ErrorAction -and $ErrorAction -ne 'Stop') { $unexpected.Add('options') }
    if ($Uri -like '*transitiveMembers/*' -and $Headers.ConsistencyLevel -ne 'eventual') { $unexpected.Add('header') }
    $trace.Add($Uri)
    if ($Method -ne 'GET') { $unexpected.Add('method'); throw 'GET only' }
    if ($Uri -like '*conditionalAccess/policies*') { return @{value=$policies} }
    if ($Uri -like '*directoryRoles/role/members') { return @{value=@(@{'@odata.type'='#microsoft.graph.group';id=$group})} }
    $status=404
    if ($Uri -like '*visibility') {
        if ($case -eq 'Omitted') { return @{id=$group} }
        if ($case -eq 'Unknown') { throw 'PRIVATE-BODY' }
        if ($case -eq 'Successful') { return @{id=$group;visibility='Private'} }
    } elseif ($Uri -like '*/transitiveMembers/$count') {
        if ($case -eq 'Empty') { return 0 }
        if ($case -ne 'MissingCount') { return 2 }
    } elseif ($Uri -like '*transitiveMembers/microsoft.graph.user*') {
        if ($case -eq 'Empty') { return @{value=@();'@odata.count'=0} }
        if ($case -in 'Replay','Recovered','Short') {
            if (@($trace -like '*microsoft.graph.user*').Count -eq 1 -or $case -eq 'Short') {
                return @{value=@(@{userPrincipalName=$fixture.Users[0]});'@odata.count'=2}
            }
            $status=403
        }
        if ($case -in 'Visibility','Unknown','Successful','Omitted','Preloaded','Recovered','MissingCount') {
            return @{value=@(@{userPrincipalName=$fixture.Users[0]},@{userPrincipalName=$fixture.Users[1]});'@odata.count'=2}
        }
        if ($case -eq 'Page' -and $Uri -notlike '*skiptoken*') {
            return @{value=@();'@odata.nextLink'="https://graph.microsoft.com/$Uri&"+'$skiptoken=PRIVATE-BODY'}
        }
    } elseif ($Uri -match '/(roleManagement/directory|deviceManagement|deviceAppManagement|policies/roleManagementPolicies)') {
        return @{value=@()}
    } else { $unexpected.Add('route'); throw 'Unexpected call' }
    throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('PRIVATE-BODY',[Net.Http.HttpResponseMessage]::new([Net.HttpStatusCode]$status))
}
$fixture=Get-CaFixture Granted
$group=([guid]::new(171,0,0,[byte[]]::new(8))).ToString()
$role=([guid]::new(172,0,0,[byte[]]::new(8))).ToString()
$result=@{}
foreach ($case in 'Shared','Role','Replay','Short','Recovered','Visibility','Unknown','Successful','Preloaded','Omitted','Page','MissingCount','Threshold','Empty') {
    $trace=[Collections.Generic.List[string]]::new()
    $unexpected=[Collections.Generic.List[string]]::new()
    $access=if ($case -in 'Visibility','Unknown','Successful','Preloaded','Omitted') {'Missing'} else {'Granted'}
    Reset-LoaGroupMembershipState -Access $access
    if ($case -eq 'Threshold') {
        & (Get-Module Helpers) { param($id) $script:PolicySizeFallback[$id]=$true } $group
    }
    if ($case -eq 'Preloaded') { Set-LoaGroupVisibility @{Id=$group;visibility='Private'} }
    $scope=@{includeUsers=@('All');excludeGroups=@($group.ToUpperInvariant())}
    if ($case -eq 'Empty') {
        $unmapped=([guid]::new(173,0,0,[byte[]]::new(8))).ToString()
        if ($fixture.Inventory.IdToUpn[$unmapped]) { throw 'Expected an unmapped user' }
        $scope.excludeUsers=@($unmapped)
    }
    if ($case -eq 'Role') { $scope=@{includeUsers=@('All');excludeRoles=@($role)} }
    $policies=@(@{id=$fixture.Policies[0].id;displayName='PRIVATE-LABEL';state='enabled';conditions=@{users=$scope}})
    if ($case -eq 'Shared') {
        $policies+=@{id=$fixture.Policies[1].id;displayName='PRIVATE-LABEL';state='enabled';conditions=@{users=@{includeGroups=@($group)};signInRiskLevels=@('high')}}
    }
    $warnings=[Collections.Generic.List[string]]::new()
    $data=Get-EntraData -SkuInventoryData $fixture.Inventory -SkippedWarnings $warnings -WarningAction SilentlyContinue 6>$null
    if ($unexpected.Count -or !$data.CaPolicyListComplete -or !$data.GroupReadEvidence[$group]) { throw "Bad fixture $case $unexpected" }
    $copy=Copy-B1Result $data
    $projection=$copy.GroupReadEvidence[$group].Diagnostic
    if ($projection) {
        Assert-CaProjection $projection
        $copy.GroupReadEvidence[$group].Remove('Diagnostic')
    }
    $result[$case]=@{Existing=$copy;Trace=$trace;Warnings=$warnings;Diagnostic=$projection}
}
$result | ConvertTo-Json -Compress -Depth 60 -WarningAction Stop | Set-Content $Destination
