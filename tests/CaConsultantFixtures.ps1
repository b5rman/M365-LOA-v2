# Test data only. The collector gets the directory through its SDK calls.
function Get-CaFixture([ValidateSet('Granted','Missing','Preloaded')]$Mode) {
    function Get-CaKey([int]$Number) { ([guid]::new($Number,0,0,[byte[]]::new(8))).ToString() }
    $users = @(1..7 | ForEach-Object { "position$_@fixture.invalid" })
    $groups = @{ Missing=Get-CaKey 100; Nested=Get-CaKey 101; Restored=Get-CaKey 102 }
    $inventory = @{
        AllUPNs=$users; SubscribedSkus=@(); SignInDataLoaded=$true; GroupLicenseInventory=@()
        HighPrivRoles=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        RecipientSweepLoaded=$false; MailboxSweepLoaded=$false; CloudLicensingLoaded=$false
    }
    foreach ($key in 'LkpMailboxType','LkpUserObj','LkpSignIn','UserLicenseMap','UserDisabledPlansMap',
        'UserLicenseOffTokensMap','LkpMailboxPrimarySmtp','LkpSmtpToUpn','IdToUpn','LkpLicAssignment',
        'LkpLitigationHold','LkpArchiveStatus','LkpAutoExpandingArchive','LkpForwardingTarget','LkpDeliverAndForward',
        'LkpRecipientType','LkpArchiveSizeMB','LkpCrossPremisesArchive','LkpCloudPcUsageHours','LkpCloudPcStatus',
        'LkpCloudPcDaysSinceSignIn','LkpCloudPcNeverSignedIn','SkuIdToPartNumber','GroupNameCache') {
        $inventory[$key]=@{}
    }
    $lookups=@{}
    foreach ($name in 'ActiveUser','M365App','Email','Teams','OneDrive','SharePoint','Mailbox','EmailApp',
        'ODUsage','TeamsDevice','Activations','CopilotUsage') { $lookups[$name]=@{} }
    foreach ($i in 1..7) {
        $u=$users[$i-1]
        $inventory.IdToUpn[(Get-CaKey $i)]=$u
        $inventory.LkpUserObj[$u]=[pscustomobject]@{
            Id=Get-CaKey $i; DisplayName="Position $i"; UserType=$(if ($i -eq 4) {'Guest'} else {'Member'})
            AccountEnabled=$i -ne 6; CreatedDateTime='2020-01-15T00:00:00Z'
        }
        $inventory.UserLicenseMap[$u]=if ($i -ge 6) { 'ENTERPRISEPACK' } else { 'POWER_BI_PRO' }
        $inventory.UserDisabledPlansMap[$u]=@()
        # Noon, a whole number of days before the frozen clock: the pinned bases rounded a day count, today's code floors it.
        $inventory.LkpSignIn[$u]=@{lastSignInDateTime='2026-12-10T12:00:00Z';lastNonInteractiveSignInDateTime='2026-12-10T12:00:00Z'}
        $inventory.LkpMailboxPrimarySmtp[$u]=$u
        $inventory.LkpSmtpToUpn[$u]=$u
        $lookups.ActiveUser[$u]=[pscustomobject]@{'User Principal Name'=$u;'Is Deleted'='False'}
    }
    # A measured base suite exercises the right-sizing calculation.
    $u=$users[6]
    $lookups.M365App[$u]=[pscustomobject]@{'Word (Web)'='Yes';'Excel (Web)'='Yes'}
    $lookups.Email[$u]=[pscustomobject]@{'Send Count'=40;'Receive Count'=300;'Read Count'=200}
    $lookups.Teams[$u]=[pscustomobject]@{'Team Chat Message Count'=30;'Private Chat Message Count'=20}
    $lookups.Mailbox[$u]=[pscustomobject]@{'Storage Used (Byte)'=10MB;'Item Count'=10;'Has Archive'='False'}
    $policies=@(foreach ($i in 1..10) {
        $scope=@{includeGroups=@();excludeGroups=@();includeUsers=@();excludeUsers=@()}
        switch ($i) {
            1 { $scope.includeUsers=@('All'); $scope.excludeUsers=@(Get-CaKey 3); $scope.excludeGroups=@($groups.Missing) }
            2 { $scope.includeGroups=@($groups.Nested) }
            3 { $scope.includeUsers=@(Get-CaKey 1) }
            4 { $scope.includeUsers=@(Get-CaKey 2) }
            default { $scope.includeUsers=@('All') }
        }
        @{ id=Get-CaKey (200+$i); displayName="Rule $i"; state=$(if ($i -le 4) {'enabled'} else {'disabled'})
           conditions=@{users=$scope} }
    })
    $uses=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    [void]$uses.Add('Exclusion')
    @{
        Mode=$Mode; Users=$users; Inventory=$inventory; Lookups=$lookups; Groups=$groups
        Policies=$policies; AdminRolesLoaded=$true; AdminRolesComplete=$true
        # Existing collector sets stay outside the proposed diagnostic projection.
        ExistingUses=$uses
        Metadata=@{ Direct=$true; Recovery=@{ Status=$null; Attempts=@(1,2); State=$Mode } }
        Access=$(if ($Mode -eq 'Granted') {'Granted'} else {'Missing'})
        Trace=[Collections.Generic.List[object]]::new(); Attempts=@{}
        Denied=[Collections.Generic.List[string]]::new()
    }
}

function Get-CaStubMap {
    @{
        Connection=@'
function Connect-LOA {
    param($Params)
    if (!$Params.KeepHashedUPNs -or !$Params.SkipEXO) { Stop-CaRequest privacy }
    @{TenantDisplayName='Fixture'; ExoConnected=$false; HiddenMembershipAccess=$global:CaTest.Access}
}
function Disconnect-MgGraph {}
function Restore-LOAPrivacySetting { Stop-CaRequest privacy }
'@
        GraphCollection='function Get-GraphReports { @{ReportLoadStatus=@{};copilotTrend=@()} }; function Build-ReportLookups { $global:CaTest.Lookups }'
        SkuInventory=@'
function Get-TenantSkuInventory {
    $d=$global:CaTest
    Set-LoaGroupVisibility @{Id=$d.Groups.Nested;visibility='Private'}
    if ($d.Mode -eq 'Preloaded') { Set-LoaGroupVisibility @{Id=$d.Groups.Missing;visibility='Private'} }
    $d.Inventory
}
'@
        ExoCollection='function Get-ExoData { @{ MdoCoverageByUpn=@{}; MdoPolicyDomains=@{}; MdoAllTenantSources=@{} } }'
        AuditLogCollection='function Get-AuditLogDefaultResult { @{AuditLogProfile=@{}; Families=@{}; AuditLogLoaded=$false} }; function Get-AuditLogConfirmedFamilies { ,@() }'
        PstnCollection='function Get-PstnData { @{UserPstnProfile=@{};PstnDataLoaded=$false} }'
        PbiActivityCollection='function Get-PbiData { Stop-CaRequest pbi }'
        SignInLogCollection='function Get-NiCandidateUpns { ,@() }; function Get-SignInLogData { @{SignInLogLoaded=$false} }; function Get-AvdTenantEvidence { @{Loaded=$true; AppPresent=$false} }'
        ComplianceCollection='function Get-CompliancePosture { @{Loaded=$false; DlpPoliciesLoaded=$false; DlpPolicies=@()} }'
        ExcelWriter='function Export-LicenseOptimizationXlsx { $global:CaTest.Excel++ }'
    }
}

function Assert-CaProjection($Value) {
    if ($null -eq $Value -or $Value -is [string] -or $Value -is [int] -or $Value -is [bool]) { return }
    if ($Value.GetType() -eq [hashtable]) {
        foreach ($v in $Value.Values) { Assert-CaProjection $v }
    } elseif ($Value -is [array]) {
        foreach ($v in $Value) { Assert-CaProjection $v }
    } else { throw 'Unsupported projection type' }
}
