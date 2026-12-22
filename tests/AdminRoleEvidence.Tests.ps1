using module ..\modules\Classes.psm1

# Audit finding 07: a permanent admin role held through a role-assignable group. Before it, the role loop of Get-EntraData skipped every
# member that is not a user, so the members of such a group were no admins anywhere: not in AdminRoles, not in the role-targeted
# Conditional Access scope, and a priced ordinary-user downgrade could be proposed to a Global Administrator.
#
# The owner's rulings of 2026-12-18 decide what an INCOMPLETE role read does: the holders that were read stay admins; everybody else is
# "not confirmed as a non-admin" (never "an admin"), and the cards that need a confirmed non-admin account, or a definite role-based
# Conditional Access scope, withhold their figure. A complete read, an empty group included, changes nothing.
#
# HOW THE SEATS ARE BUILT. Raw role, group and policy pages go through the real Get-EntraData (the Graph calls mocked per address), the real
# Build-UserContext, the whole scenario set in order, the real row, a CSV round trip, the right-sizing view and the remediation plan. The
# orchestrator's own Conditional Access computation is driven through its real entry point in the last Describe of this file.
#
# A test marked (control) passes on master 4f67e3d: it is there so that the change cannot satisfy the others by removing what must stay.

BeforeAll {
    foreach ($module in 'Helpers', 'EntraCollection', 'ScenarioEngine', 'UserContext', 'OutputWriter', 'TagDisplay', 'TargetLicense', 'RemediationEngine', 'AssessmentText') {
        Import-Module "$PSScriptRoot\..\modules\$module.psm1" -Force -DisableNameChecking
    }
    $script:arRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:arOldCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
    [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
    $script:arNow = [datetime]::new(2026, 12, 1, 0, 0, 0, [System.DateTimeKind]::Utc)
    $script:arSku = Initialize-SkuData -ScriptRoot $script:arRoot -WarningAction SilentlyContinue 6>$null
    $script:arActions = Import-RemediationActions -Path (Join-Path $script:arRoot 'remediation\RemediationActions.json')
    $script:arScenarios = @(Import-Scenarios -Path (Join-Path $script:arRoot 'scenarios'))
    if ($script:arScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:arScenarios.Count)" }

    # The synthetic tenant. Two activated roles, one role-assignable group, four people and a service principal.
    $script:arGaTemplate = '62e90394-69f5-4237-9190-012177145e10'
    $script:arExoTemplate = '29232cdf-9323-42fd-ade2-1d097af3e4de'
    $script:arHelpdeskTemplate = '729827e3-9c14-49f7-bb1b-9608f156bbb8'
    $script:arGroupUri = 'v1.0/groups/group-1/transitiveMembers/microsoft.graph.user?$select=userPrincipalName&$top=999&$count=true'
    $script:arGaUri = 'v1.0/directoryRoles/role-ga/members'
    $script:arExoUri = 'v1.0/directoryRoles/role-exo/members'
    $script:arHelpdeskUri = 'v1.0/directoryRoles/role-helpdesk/members'
    $script:arIds = @{
        '11111111-1111-1111-1111-000000000001' = 'grp@contoso.com'
        '11111111-1111-1111-1111-000000000002' = 'direct@contoso.com'
        '11111111-1111-1111-1111-000000000003' = 'both@contoso.com'
        '11111111-1111-1111-1111-000000000004' = 'out@contoso.com'
    }
    $script:arGaRole = [pscustomobject]@{ Id = 'role-ga'; DisplayName = 'Global Administrator'; RoleTemplateId = $script:arGaTemplate }
    $script:arExoRole = [pscustomobject]@{ Id = 'role-exo'; DisplayName = 'Exchange Administrator'; RoleTemplateId = $script:arExoTemplate }
    $script:arHelpdeskRole = [pscustomobject]@{ Id = 'role-helpdesk'; DisplayName = 'Helpdesk Administrator'; RoleTemplateId = $script:arHelpdeskTemplate }
    function script:New-ArUser { param([string]$Upn) return @{ '@odata.type' = '#microsoft.graph.user'; id = "id-$Upn"; userPrincipalName = $Upn } }
    function script:New-ArGroup { param([string]$Id = 'group-1') return @{ '@odata.type' = '#microsoft.graph.group'; id = $Id } }
    # The Global Administrator member list the brief names: the group first, then a direct holder, a holder on both paths and a non-user.
    $script:arGaMembers = @(
        (New-ArGroup), (New-ArUser 'Direct@Contoso.com'), (New-ArUser 'both@contoso.com'),
        @{ '@odata.type' = '#microsoft.graph.servicePrincipal'; id = 'sp-1'; appId = 'app-1' }
    )
    $script:arGroupMembers = @(@{ userPrincipalName = 'GRP@contoso.com' }, @{ userPrincipalName = 'both@contoso.com' })
    function script:New-ArPolicy {
        param([string]$Name, [string[]]$IncludeUsers = @(), [string[]]$IncludeRoles = @(), [string[]]$ExcludeRoles = @(), [switch]$Risk)
        $conditions = @{ users = @{ includeUsers = $IncludeUsers; includeRoles = $IncludeRoles; excludeRoles = $ExcludeRoles } }
        if ($Risk) { $conditions['signInRiskLevels'] = @('high') }
        return @{ id = "id-$Name"; displayName = $Name; state = 'enabled'; conditions = $conditions }
    }
    $script:arPolicies = @(
        (New-ArPolicy -Name 'Admins MFA' -IncludeRoles $script:arGaTemplate)
        (New-ArPolicy -Name 'Admins risk' -IncludeRoles $script:arGaTemplate -Risk)
        (New-ArPolicy -Name 'Everyone but admins' -IncludeUsers 'All' -ExcludeRoles $script:arGaTemplate)
        (New-ArPolicy -Name 'Everyone' -IncludeUsers 'All')
    )

    # One run of the real collector. -Pages maps a list address to its answer: a list of items (one complete page), a hashtable (a raw page,
    # which may carry a next link) or a scriptblock (called; it may throw). An address the table does not name answers with an empty list.
    function script:Invoke-ArCollector {
        param([object[]]$Roles = @($script:arGaRole), [hashtable]$Pages = @{}, [object[]]$Policies = $script:arPolicies, [switch]$RoleListFails, [switch]$Hidden)
        if (-not $Hidden) { Reset-LoaGroupMembershipState -Access Granted }
        else {
            Reset-LoaGroupMembershipState -Access Missing
            Set-LoaGroupVisibility @{Id='group-1';Visibility='HiddenMembership'}
        }
        $table = @{ $script:arGaUri = $script:arGaMembers; $script:arGroupUri = $script:arGroupMembers }
        foreach ($address in $Pages.Keys) { $table[$address] = $Pages[$address] }
        $global:LoaF07 = @{ Roles = $Roles; RoleListFails = [bool]$RoleListFails; Pages = $table; Policies = $Policies; Calls = [System.Collections.Generic.List[string]]::new() }
        $warnings = [System.Collections.Generic.List[string]]::new()
        $data = Get-EntraData -SkuInventoryData @{ IdToUpn = $script:arIds } -SkippedWarnings $warnings -WarningAction SilentlyContinue 6>$null
        return @{ Data = $data; Warnings = $warnings; Calls = @($global:LoaF07.Calls) }
    }
    function script:Get-ArPolicy { param($Data, [string]$Name)
        $all = @($Data.CaPoliciesScoped) + @($Data.CaPoliciesIncludeAll) + @($Data.RiskPoliciesScoped) + @($Data.RiskPoliciesIncludeAll)
        $found = @($all | Where-Object { $_.Name -eq $Name })
        if ($found.Count -ne 1) { throw "policy '$Name' was returned $($found.Count) times" }
        return $found[0]
    }

    # One seat, built by the real Build-UserContext from a collector answer. The Conditional Access names come from the collector's own
    # policy entries (a member of the include set that is not excluded); the orchestrator's computation is pinned in the last Describe.
    function script:New-ArSeat {
        param(
            [Parameter(Mandatory)][hashtable]$Entra, [string]$Upn = 'out@contoso.com', [string[]]$Skus = @('ENTERPRISEPACK', 'AAD_PREMIUM_P2'),
            [ValidateSet('recent', 'dormant', 'never')][string]$Arm = 'recent', [int]$Receive = 600, [int]$Send = 600, [string[]]$CaOpen = @()
        )
        $key = $Upn.ToLower()
        $thresholds = @{ ExchangeLow = 50; ExchangeHigh = 500; TeamsLow = 20; TeamsHigh = 200; OneDriveLow = 10; OneDriveHigh = 100; SharePointLow = 10; SharePointHigh = 100; InactiveSignInDays = 30 }
        $inventory = @{
            LkpUserObj = @{}; UserLicenseMap = @{}; UserDisabledPlansMap = @{}; LkpSignIn = @{}; SignInDataLoaded = $true; MailboxSweepLoaded = $true
            LkpMailboxType = @{}; LkpLitigationHold = @{}; LkpArchiveStatus = @{}; LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpRecipientType = @{}; RecipientSweepLoaded = $true; LkpArchiveSizeMB = @{}; LkpCrossPremisesArchive = @{}; LkpSmtpToUpn = @{}; LkpRecipientArchiveStatus = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([string[]]@('Global Administrator', 'Exchange Administrator'), [StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        $inventory.LkpUserObj[$key] = [pscustomobject]@{ DisplayName = $key; Department = 'Sales'; UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = '2020-01-15T00:00:00Z' }
        $inventory.UserLicenseMap[$key] = $Skus -join '; '
        $inventory.UserDisabledPlansMap[$key] = @()
        $inventory.LkpMailboxType[$key] = 'UserMailbox'; $inventory.LkpRecipientType[$key] = 'UserMailbox'
        $inventory.LkpArchiveStatus[$key] = 'None'; $inventory.LkpRecipientArchiveStatus[$key] = 'None'
        if ($Arm -ne 'never') {
            $signIn = $script:arNow.AddDays($(if ($Arm -eq 'dormant') { -100 } else { -10 })).ToString('yyyy-MM-ddTHH:mm:ssZ')
            $inventory.LkpSignIn[$key] = @{ lastSignInDateTime = $signIn; lastNonInteractiveSignInDateTime = $signIn }
        }
        $lookups = @{ ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser[$key] = [pscustomobject]@{ 'User Principal Name' = $key; 'Is Deleted' = 'False' }
        $lookups.Email[$key] = [pscustomobject]@{ 'User Principal Name' = $key; 'Send Count' = $Send; 'Receive Count' = $Receive; 'Read Count' = $(if ($Arm -eq 'recent') { 600 } else { 0 }); 'Meeting Created Count' = 0; 'Meeting Interacted Count' = 0 }
        $lookups.Mailbox[$key] = [pscustomobject]@{ 'Storage Used (Byte)' = [int64]200MB; 'Item Count' = 10; 'Has Archive' = 'False' }
        $tenant = @{
            SkuData = $script:arSku; ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; Lookups = $lookups; ExoConnected = $true; ExoDataPopulated = $true
            TenantFamily = 'Enterprise'; ManagedDevicesLoaded = $true; E1ToBasicEligible = $true; E3ToBpEligible = $true; AppsEntToBizEligible = $true; BusinessFamilyConsumed = 0
            PimDataLoaded = [bool]$Entra.PimDataLoaded; AdminRolesLoaded = [bool]$Entra.AdminRolesLoaded; CaDataLoaded = [bool]$Entra.CaDataLoaded
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
        }
        $context = Build-UserContext -UPN $key -Lookups $lookups -SkuInventoryData $inventory -SkuData $script:arSku -Thresholds $thresholds -Now $script:arNow `
            -EntraData $Entra -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
        if ($null -eq $context) { throw 'Build-UserContext returned no context' }
        $inScope = { param($list) @($list | Where-Object { $_.IncludedUpns.Contains($key) -and -not $_.ExcludedUpns.Contains($key) } | ForEach-Object { $_.Name } | Sort-Object) -join '; ' }
        $context.CaPolicies = & $inScope @($Entra.CaPoliciesScoped)
        $context.RiskPolicies = & $inScope @($Entra.RiskPoliciesScoped)
        $context.MdoPolicyCoverage = ''; $context.MdoCoverageNonBuiltIn = $false
        foreach ($kind in $CaOpen) { $context.MissingDataSources += (Get-LoaRoleEvidenceToken -Kind $kind) }
        $context.MissingDataSourcesStr = ($context.MissingDataSources -join '; ')
        if ([bool]$context.IsDormant -ne ($Arm -eq 'dormant')) { throw "the seat is not on the $Arm arm -- IsDormant reads $($context.IsDormant)" }
        return @{ Ctx = $context; Tenant = $tenant; Inventory = $inventory }
    }
    # The whole scenario set in order, then the real row. A scenario that threw would read as "no card".
    function script:Invoke-ArSet {
        param($Seat)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:arScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        return @{ Seat = $Seat; Recs = $recs; Row = $row }
    }
    function script:Get-ArCard { param($Run, [string]$Tag) return @($Run.Recs | Where-Object { $_.Tag -eq $Tag }) }
    function script:Get-ArTags { param($Run) return @($Run.Recs | ForEach-Object { $_.Tag }) }
    function script:Get-ArCsvRow { param($Run) return @($Run.Row | ConvertTo-Csv | ConvertFrom-Csv)[0] }
    # The accounts the remediation plan puts in any package, from the exported CSV text.
    function script:Get-ArPackagedUpns {
        param([object[]]$Runs)
        $csv = @($Runs | ForEach-Object { $_.Row } | ConvertTo-Csv | ConvertFrom-Csv)
        $plan = Build-RemediationPlan -UserRows $csv -ActionData $script:arActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:arSku
        $map = @{}
        foreach ($phase in @($plan.Phases)) { foreach ($package in @($phase.Packages)) { $map[$package.Action] = @($package.Users | ForEach-Object { $_.UPN }) } }
        return $map
    }
    function script:Assert-ArMoney {
        param($Value, [decimal]$Amount, [string]$Because)
        $Value | Should -BeOfType ([decimal]) -Because $Because
        $Value | Should -Be $Amount -Because $Because
    }
    function script:Get-ArPopulation { param($CsvRow) return InModuleScope TargetLicense -Parameters @{ Row = $CsvRow } { Get-UserPopulation -UserRow $Row -SkuData @{} } }
    function script:Get-ArTokens { param($Ctx) return @($Ctx.MissingDataSources | Where-Object { $_ -in 'AdminRoles', 'AdminRolesHighPriv', 'EntraCARoles', 'EntraRiskCARoles' } | Sort-Object) }
}

AfterAll {
    if ($script:arOldCulture) { [System.Threading.Thread]::CurrentThread.CurrentCulture = $script:arOldCulture }
    Remove-Variable -Name LoaF07 -Scope Global -ErrorAction Ignore
}

Describe 'Finding 07 collector: a role held through a group' {
    BeforeEach {
        Mock Get-MgContext -ModuleName Helpers { @{Environment='Global'} }
        Mock Get-MgEnvironment -ModuleName Helpers { @{Name='Global';GraphEndpoint='https://graph.microsoft.com'} }
        Mock Get-MgDirectoryRole -ModuleName EntraCollection {
            if ($global:LoaF07.RoleListFails) { throw 'the role list could not be read' }
            return $global:LoaF07.Roles
        }
        # The collector's own requests (role definitions, PIM, Conditional Access, devices): only the policy list answers with something.
        Mock Invoke-GraphWithRetry -ModuleName EntraCollection {
            if ($Uri -like '*identity/conditionalAccess/policies*') { return @{ value = $global:LoaF07.Policies } }
            return @{ value = @() }
        }
        # Every list read through Read-GraphListComplete: the role member lists and the group.
        Mock Invoke-GraphWithRetry -ModuleName Helpers {
            if ($Uri -like '*conditionalAccess/policies*') { return @{value=$global:LoaF07.Policies} }
            $global:LoaF07.Calls.Add([string]$Uri)
            if (-not $global:LoaF07.Pages.ContainsKey([string]$Uri)) { return @{ value = @() } }
            $answer = $global:LoaF07.Pages[[string]$Uri]
            if ($answer -is [scriptblock]) { return (& $answer) }
            if ($answer -is [System.Collections.IDictionary]) { return $answer }
            return @{ value = @($answer) }
        }
    }

    It 'makes every user of the group a holder, once, beside the direct holders, and leaves the outsider and the service principal out' {
        $run = Invoke-ArCollector
        $data = $run.Data
        @($data.AdminRoles.Keys | Sort-Object) | Should -Be @('both@contoso.com', 'direct@contoso.com', 'grp@contoso.com')
        foreach ($holder in 'grp@contoso.com', 'direct@contoso.com', 'both@contoso.com') {
            @($data.AdminRoles[$holder]) | Should -Be @('Global Administrator') -Because "$holder holds the role once, whatever the number of paths"
        }
        @($data.RoleTemplateMembers[$script:arGaTemplate] | Sort-Object) | Should -Be @('both@contoso.com', 'direct@contoso.com', 'grp@contoso.com')
        $data.AdminRolesLoaded | Should -BeExactly $true
        $data.AdminRolesComplete | Should -BeExactly $true
        @($data.IncompleteRoleNames).Count | Should -Be 0
        @($data.IncompleteRoleTemplates).Count | Should -Be 0
        @($run.Warnings | Where-Object { $_ -match 'Admin role' }).Count | Should -Be 0
    }
    It 'puts the group''s members in the scope of a policy that includes the role, and out of one that excludes it' {
        $data = (Invoke-ArCollector).Data
        foreach ($name in 'Admins MFA', 'Admins risk') {
            $policy = Get-ArPolicy $data $name
            @($policy.IncludedUpns | Sort-Object) | Should -Be @('both@contoso.com', 'direct@contoso.com', 'grp@contoso.com') -Because $name
            $policy.IncludeRolesIncomplete | Should -BeExactly $false
            $policy.ExcludeRolesIncomplete | Should -BeExactly $false
        }
        $excluding = Get-ArPolicy $data 'Everyone but admins'
        @($excluding.ExcludedUpns | Sort-Object) | Should -Be @('both@contoso.com', 'direct@contoso.com', 'grp@contoso.com')
        $excluding.ExcludeRolesIncomplete | Should -BeExactly $false
        @($data.RiskPoliciesScoped | ForEach-Object { $_.Name }) | Should -Be @('Admins risk')
    }
    It 'keeps both role gaps open while only the access-only gap retains an exclusion credit' {
        Reset-LoaGroupMembershipState -Access Missing
        Set-LoaGroupVisibility @{Id='group-1';Visibility='HiddenMembership'}
        try {
            $empty=(Invoke-ArCollector -Hidden -Pages @{ $script:arGroupUri=@{value=@()} }).Data
            $empty.AdminRolesLoaded | Should -BeTrue
            $empty.AdminRolesComplete | Should -BeFalse
            (Get-ArPolicy $empty 'Everyone but admins').ExcludeRolesIncomplete | Should -BeTrue
            $empty.GroupReadEvidence['group-1'].Cause | Should -Be MembershipAccess
            $accounts=[Collections.Generic.HashSet[string]]::new([string[]]@('unresolved'))
            $guests=[Collections.Generic.HashSet[string]]::new()
            $mapped=Get-LoaCaScopeEvidence $empty $accounts $guests
            $mapped.General.unresolved | Should -Match 'Everyone but admins'
            $mapped.Evidence.unresolved.General.Labels | Should -Not -Match 'Everyone but admins'
            (Test-LoaMembershipUnavailable 'group-1') | Should -BeTrue
            $failed=(Invoke-ArCollector -Hidden -Pages @{ $script:arGroupUri={ throw 'refused' } }).Data
            $failed.AdminRolesLoaded | Should -BeTrue
            $failed.AdminRolesComplete | Should -BeFalse
            (Get-ArPolicy $failed 'Everyone but admins').ExcludeRolesIncomplete | Should -BeTrue
            $unread=Get-LoaCaScopeEvidence $failed $accounts $guests
            $unread.General.unresolved | Should -BeExactly 'Everyone'
            $unread.UnknownGeneral.unresolved | Should -BeTrue
        } finally { Reset-LoaGroupMembershipState -Access Granted }
    }
    It 'a group that is refused leaves the role incomplete and keeps the direct holder listed after it' {
        $run = Invoke-ArCollector -Pages @{ $script:arGroupUri = { throw 'refused' } }
        $data = $run.Data
        @($data.AdminRoles.Keys | Sort-Object) | Should -Be @('both@contoso.com', 'direct@contoso.com')
        @($data.RoleTemplateMembers[$script:arGaTemplate] | Sort-Object) | Should -Be @('both@contoso.com', 'direct@contoso.com')
        $data.AdminRolesLoaded | Should -BeExactly $true
        $data.AdminRolesComplete | Should -BeExactly $false
        @($data.IncompleteRoleNames) | Should -Be @('Global Administrator')
        @($data.IncompleteRoleTemplates) | Should -Be @($script:arGaTemplate)
        $data.IncompleteRoleNames.GetType().FullName | Should -Be 'System.String[]'
        $warning = @($run.Warnings | Where-Object { $_ -match '^Admin role membership - incomplete for: Global Administrator\.' })
        $warning.Count | Should -Be 1
        $warning[0] | Should -Match 'were withheld'
    }
    It 'a member that cannot be read at all leaves the role incomplete and keeps the direct holder listed after it' {
        Mock Get-LoaGroupReadEvidence -ModuleName EntraCollection { throw 'unexpected' }
        $data = (Invoke-ArCollector).Data
        @($data.AdminRoles.Keys | Sort-Object) | Should -Be @('both@contoso.com', 'direct@contoso.com')
        $data.AdminRolesLoaded | Should -BeExactly $true
        $data.AdminRolesComplete | Should -BeExactly $false
        @($data.IncompleteRoleNames) | Should -Be @('Global Administrator')
    }
    It 'marks only the policies that name the incomplete role, each on the side that names it' {
        $data = (Invoke-ArCollector -Pages @{ $script:arGroupUri = { throw 'refused' } }).Data
        foreach ($name in 'Admins MFA', 'Admins risk') {
            $policy = Get-ArPolicy $data $name
            $policy.IncludeRolesIncomplete | Should -BeExactly $true -Because $name
            $policy.ExcludeRolesIncomplete | Should -BeExactly $false -Because $name
        }
        $excluding = Get-ArPolicy $data 'Everyone but admins'
        $excluding.ExcludeRolesIncomplete | Should -BeExactly $true
        $excluding.IncludeRolesIncomplete | Should -BeExactly $false
        $plain = Get-ArPolicy $data 'Everyone'
        $plain.ExcludeRolesIncomplete | Should -BeExactly $false
        $plain.IncludeRolesIncomplete | Should -BeExactly $false
    }
    It 'a group whose second page fails keeps the members of its first page and the direct holder after it' {
        $next = 'https://graph.microsoft.com/v1.0/groups/group-1/page2'
        $run = Invoke-ArCollector -Pages @{
            $script:arGroupUri = @{ value = @(@{ userPrincipalName = 'grp@contoso.com' }); '@odata.nextLink' = $next }
            $next              = { throw 'page 2 failed' }
        }
        @($run.Data.AdminRoles.Keys | Sort-Object) | Should -Be @('both@contoso.com', 'direct@contoso.com', 'grp@contoso.com')
        @($run.Data.AdminRoles['grp@contoso.com']) | Should -Be @('Global Administrator')
        $run.Data.AdminRolesComplete | Should -BeExactly $false
        @($run.Data.IncompleteRoleNames) | Should -Be @('Global Administrator')
        $run.Calls | Should -Contain $next
    }
    It 'a role member list whose second page fails keeps the holders of its first page' {
        $next = 'https://graph.microsoft.com/v1.0/directoryRoles/role-ga/members?page=2'
        $run = Invoke-ArCollector -Pages @{
            $script:arGaUri = @{ value = @((New-ArUser 'direct@contoso.com')); '@odata.nextLink' = $next }
            $next           = { throw 'page 2 failed' }
        }
        @($run.Data.AdminRoles.Keys) | Should -Be @('direct@contoso.com')
        $run.Data.AdminRolesComplete | Should -BeExactly $false
        @($run.Data.IncompleteRoleTemplates) | Should -Be @($script:arGaTemplate)
    }
    It 'reads a group shared by two roles once and gives its members both role names' {
        $run = Invoke-ArCollector -Roles @($script:arGaRole, $script:arExoRole) -Pages @{ $script:arExoUri = @((New-ArGroup)) }
        @($run.Calls | Where-Object { $_ -eq $script:arGroupUri }).Count | Should -Be 1
        @($run.Data.AdminRoles['grp@contoso.com'] | Sort-Object) | Should -Be @('Exchange Administrator', 'Global Administrator')
        @($run.Data.AdminRoles['direct@contoso.com']) | Should -Be @('Global Administrator')
        @($run.Data.RoleTemplateMembers[$script:arExoTemplate] | Sort-Object) | Should -Be @('both@contoso.com', 'grp@contoso.com')
        $run.Data.AdminRolesComplete | Should -BeExactly $true
    }
    It 'a refused group shared by two roles leaves both incomplete, still on one read' {
        $run = Invoke-ArCollector -Roles @($script:arGaRole, $script:arExoRole) -Pages @{ $script:arExoUri = @((New-ArGroup)); $script:arGroupUri = { throw 'refused' } }
        @($run.Calls | Where-Object { $_ -eq $script:arGroupUri }).Count | Should -Be 1
        @($run.Data.IncompleteRoleNames) | Should -Be @('Exchange Administrator', 'Global Administrator')
        @($run.Data.IncompleteRoleTemplates | Sort-Object) | Should -Be @($script:arExoTemplate, $script:arGaTemplate)
    }
    It 'a group that was read completely and is empty adds nobody and leaves the role complete' {
        $run = Invoke-ArCollector -Pages @{ $script:arGroupUri = @{ value = @() } }
        @($run.Data.AdminRoles.Keys | Sort-Object) | Should -Be @('both@contoso.com', 'direct@contoso.com')
        $run.Data.AdminRolesComplete | Should -BeExactly $true
        (Get-ArPolicy $run.Data 'Admins MFA').IncludeRolesIncomplete | Should -BeExactly $false
        @($run.Warnings | Where-Object { $_ -match 'Admin role' }).Count | Should -Be 0
    }
    It 'a member that is neither a user nor a group adds nobody and leaves the role complete' {
        $run = Invoke-ArCollector -Pages @{ $script:arGaUri = @(@{ '@odata.type' = '#microsoft.graph.servicePrincipal'; id = 'sp-1' }) }
        $run.Data.AdminRoles.Count | Should -Be 0
        $run.Data.AdminRolesComplete | Should -BeExactly $true
        $run.Calls | Should -Not -Contain 'v1.0/groups/sp-1/transitiveMembers/microsoft.graph.user?$select=userPrincipalName&$top=999&$count=true'
    }
    It 'a holder without a principal name, and a group without an id, leave the role incomplete' {
        foreach ($member in @{ '@odata.type' = '#microsoft.graph.user'; id = 'x' }, @{ '@odata.type' = '#microsoft.graph.group' }, 'not a dictionary') {
            $run = Invoke-ArCollector -Pages @{ $script:arGaUri = @($member, (New-ArUser 'direct@contoso.com')) }
            $run.Data.AdminRolesComplete | Should -BeExactly $false
            @($run.Data.AdminRoles.Keys) | Should -Be @('direct@contoso.com') -Because 'the holder after it is still read'
        }
    }
    It 'an incomplete role does not touch a complete one' {
        $run = Invoke-ArCollector -Roles @($script:arGaRole, $script:arHelpdeskRole) -Pages @{
            $script:arGroupUri = { throw 'refused' }; $script:arHelpdeskUri = @((New-ArUser 'out@contoso.com'))
        } -Policies @((New-ArPolicy -Name 'Helpdesk MFA' -IncludeRoles $script:arHelpdeskTemplate), (New-ArPolicy -Name 'Admins MFA' -IncludeRoles $script:arGaTemplate))
        @($run.Data.IncompleteRoleNames) | Should -Be @('Global Administrator')
        (Get-ArPolicy $run.Data 'Helpdesk MFA').IncludeRolesIncomplete | Should -BeExactly $false
        (Get-ArPolicy $run.Data 'Admins MFA').IncludeRolesIncomplete | Should -BeExactly $true
        @($run.Data.AdminRoles['out@contoso.com']) | Should -Be @('Helpdesk Administrator')
    }
    It 'a role list that cannot be read is not loaded, not complete, and opens every policy that names a role' {
        $run = Invoke-ArCollector -RoleListFails
        $run.Data.AdminRolesLoaded | Should -BeExactly $false
        $run.Data.AdminRolesComplete | Should -BeExactly $false
        $run.Data.AdminRoles.Count | Should -Be 0
        (Get-ArPolicy $run.Data 'Admins MFA').IncludeRolesIncomplete | Should -BeExactly $true
        (Get-ArPolicy $run.Data 'Everyone but admins').ExcludeRolesIncomplete | Should -BeExactly $true
        (Get-ArPolicy $run.Data 'Everyone').ExcludeRolesIncomplete | Should -BeExactly $false
        @($run.Warnings | Where-Object { $_ -match '^Admin role assignments - ' -and $_ -match 'were withheld' }).Count | Should -Be 1
    }

    Context 'through the context, the cards and the row' {
        It 'the group member is an admin on the row and gets no priced Entra ID P2 downgrade' {
            $entra = (Invoke-ArCollector).Data
            $run = Invoke-ArSet (New-ArSeat -Entra $entra -Upn 'grp@contoso.com')
            $run.Seat.Ctx.IsAdmin | Should -BeExactly $true
            $run.Seat.Ctx.AdminPrivilegeLevel | Should -BeExactly 'High'
            $run.Seat.Ctx.RiskPolicies | Should -BeExactly 'Admins risk'
            $run.Seat.Ctx.CaPolicies | Should -BeExactly 'Admins MFA'
            (Get-ArCard $run 'ENTRA_P2_DOWNGRADE').Count | Should -Be 0
            (Get-ArCsvRow $run).'Admin Roles' | Should -BeExactly 'Global Administrator'
            (Get-ArTokens $run.Seat.Ctx).Count | Should -Be 0
        }
        It '(control) the outsider of a completely read tenant keeps the priced Entra ID P2 downgrade' {
            $entra = (Invoke-ArCollector).Data
            $run = Invoke-ArSet (New-ArSeat -Entra $entra)
            $run.Seat.Ctx.IsAdmin | Should -BeExactly $false
            (Get-ArTokens $run.Seat.Ctx).Count | Should -Be 0
            $card = Get-ArCard $run 'ENTRA_P2_DOWNGRADE'
            $card.Count | Should -Be 1
            $card[0].Savings | Should -BeGreaterThan 0
            (Get-ArCsvRow $run).'Missing Data Sources' | Should -Not -Match 'AdminRoles'
        }
        It 'beside a refused group the outsider is not an admin, carries the stamp to the CSV, and gets no Entra ID P2 downgrade' {
            $entra = (Invoke-ArCollector -Pages @{ $script:arGroupUri = { throw 'refused' } }).Data
            $run = Invoke-ArSet (New-ArSeat -Entra $entra)
            $run.Seat.Ctx.IsAdmin | Should -BeExactly $false
            (Get-ArTokens $run.Seat.Ctx) | Should -Be @('AdminRoles', 'AdminRolesHighPriv')
            (Get-ArCard $run 'ENTRA_P2_DOWNGRADE').Count | Should -Be 0
            (Get-ArTags $run) | Should -Not -Contain 'ADMIN_REVIEW'
            $csv = Get-ArCsvRow $run
            $csv.'Admin Roles' | Should -BeNullOrEmpty
            @($csv.'Missing Data Sources' -split ';\s*') | Should -Contain 'AdminRoles'
            $population = InModuleScope TargetLicense -Parameters @{ Row = $csv } { Get-UserPopulation -UserRow $Row -SkuData @{} }
            $population.Population | Should -BeExactly 'NotAssessed'
            $population.NotAssessedReason | Should -Match 'admin role membership'
        }
        It 'beside a refused group the direct holder stays a confirmed admin without a stamp' {
            $entra = (Invoke-ArCollector -Pages @{ $script:arGroupUri = { throw 'refused' } }).Data
            $seat = New-ArSeat -Entra $entra -Upn 'direct@contoso.com'
            $seat.Ctx.IsAdmin | Should -BeExactly $true
            (Get-ArTokens $seat.Ctx).Count | Should -Be 0
        }
        It 'a role list that cannot be read stamps everyone and withholds the Entra ID P2 downgrade' {
            $entra = (Invoke-ArCollector -RoleListFails).Data
            $run = Invoke-ArSet (New-ArSeat -Entra $entra)
            (Get-ArTokens $run.Seat.Ctx) | Should -Be @('AdminRoles', 'AdminRolesHighPriv')
            (Get-ArCard $run 'ENTRA_P2_DOWNGRADE').Count | Should -Be 0
        }
        It 'an empty, completely read group stamps nobody and the outsider keeps the downgrade' {
            $entra = (Invoke-ArCollector -Pages @{ $script:arGroupUri = @{ value = @() } }).Data
            $run = Invoke-ArSet (New-ArSeat -Entra $entra)
            (Get-ArTokens $run.Seat.Ctx).Count | Should -Be 0
            (Get-ArCard $run 'ENTRA_P2_DOWNGRADE').Count | Should -Be 1
        }
    }
}

Describe 'Finding 07 context: who is stamped as not confirmed' {
    BeforeAll {
        function script:New-ArEntra {
            param([hashtable]$Roles = @{}, $Loaded = $true, $Complete = $true, [string[]]$Incomplete = @(), [switch]$NoFlags)
            $entra = @{ AdminRoles = $Roles; PimEligibleRoles = @{}; PimActiveRoles = @{}; PimDataLoaded = $true; CaDataLoaded = $true; CaPoliciesScoped = @(); RiskPoliciesScoped = @() }
            if (-not $NoFlags) { $entra.AdminRolesLoaded = $Loaded; $entra.AdminRolesComplete = $Complete; $entra.IncompleteRoleNames = [string[]]$Incomplete }
            return $entra
        }
        $script:arHelpdesk = @{ 'out@contoso.com' = @('Helpdesk Administrator') }
        $script:arGlobal = @{ 'out@contoso.com' = @('Global Administrator') }
    }
    It '<Name>' -ForEach @(
        @{ Name = '(control) a complete read stamps nobody'; Entra = { New-ArEntra }; Tokens = '' }
        @{ Name = 'an open high-privilege role stamps a plain account with both tokens'; Entra = { New-ArEntra -Complete $false -Incomplete 'Global Administrator' }; Tokens = 'AdminRoles,AdminRolesHighPriv' }
        @{ Name = 'an open low-privilege role stamps a plain account with the admin token only'; Entra = { New-ArEntra -Complete $false -Incomplete 'Helpdesk Administrator' }; Tokens = 'AdminRoles' }
        @{ Name = 'a low-privilege admin beside an open high-privilege role carries both tokens'; Entra = { New-ArEntra -Roles $script:arHelpdesk -Complete $false -Incomplete 'Global Administrator' }; Tokens = 'AdminRoles,AdminRolesHighPriv'; Admin = $true }
        @{ Name = 'a low-privilege admin who holds the only open role carries none'; Entra = { New-ArEntra -Roles $script:arHelpdesk -Complete $false -Incomplete 'Helpdesk Administrator' }; Tokens = ''; Admin = $true }
        @{ Name = 'a low-privilege admin beside another open low-privilege role carries the admin token'; Entra = { New-ArEntra -Roles $script:arHelpdesk -Complete $false -Incomplete 'Helpdesk Administrator', 'Reports Reader' }; Tokens = 'AdminRoles'; Admin = $true }
        @{ Name = 'a known high-privilege admin has nothing left to learn'; Entra = { New-ArEntra -Roles $script:arGlobal -Complete $false -Incomplete 'Exchange Administrator' }; Tokens = ''; Admin = $true }
        @{ Name = 'incomplete without a named role opens every role'; Entra = { New-ArEntra -Complete $false }; Tokens = 'AdminRoles,AdminRolesHighPriv' }
        @{ Name = 'a role list that was not read opens every role, whatever the completeness flag says'; Entra = { New-ArEntra -Loaded $false }; Tokens = 'AdminRoles,AdminRolesHighPriv' }
        @{ Name = 'collector data without the two flags is not read as complete'; Entra = { New-ArEntra -NoFlags }; Tokens = 'AdminRoles,AdminRolesHighPriv' }
        @{ Name = 'a completeness flag stated as text is not read as complete'; Entra = { New-ArEntra -Complete 'True' -Incomplete 'Helpdesk Administrator' }; Tokens = 'AdminRoles' }
        @{ Name = 'a loaded flag stated as text is not read as loaded'; Entra = { New-ArEntra -Loaded 'True' }; Tokens = 'AdminRoles,AdminRolesHighPriv' }
        @{ Name = 'an open role known by its id only counts as high-privilege'; Entra = { New-ArEntra -Complete $false -Incomplete '62e90394-69f5-4237-9190-012177145e10' }; Tokens = 'AdminRoles,AdminRolesHighPriv' }
    ) {
        $seat = New-ArSeat -Entra (& $Entra)
        ((Get-ArTokens $seat.Ctx) -join ',') | Should -BeExactly $Tokens
        $seat.Ctx.IsAdmin | Should -Be ([bool]$Admin) -Because 'unknown is never written as admin, and a known holder stays one'
    }
}

Describe 'Finding 07 holds: 030 and 040 keep their card at EUR 0 while the admin status is open' {
    BeforeAll {
        Mock Get-MgDirectoryRole -ModuleName EntraCollection { return $global:LoaF07.Roles }
        $pageMock = {
            param($Uri)
            [void]$global:LoaF07.Calls.Add([string]$Uri)
            if ($Uri -like '*conditionalAccess/policies*') { return @{ value = $global:LoaF07.Policies } }
            $answer = $global:LoaF07.Pages[[string]$Uri]
            if ($answer -is [scriptblock]) { return (& $answer) }
            if ($answer -is [System.Collections.IDictionary]) { return $answer }
            return @{ value = @($answer) }
        }
        Mock Invoke-GraphWithRetry -ModuleName EntraCollection $pageMock
        Mock Invoke-GraphWithRetry -ModuleName Helpers $pageMock
        $script:arWhole = (Invoke-ArCollector -Policies @()).Data
        $script:arOpen = (Invoke-ArCollector -Policies @() -Pages @{ $script:arGroupUri = { throw 'Forbidden' } }).Data
        $script:arWhole.AdminRolesComplete | Should -BeTrue
        $script:arOpen.AdminRolesComplete | Should -BeFalse
        $script:arHolds = @(
            @{ Name = '040, a dormant account without mail'; Tag = 'DORMANT'; Arm = 'dormant'; Receive = 0; Send = 0 }
            @{ Name = '040, a dormant account that still receives mail'; Tag = 'SHARED_MBX_CANDIDATE'; Arm = 'dormant'; Receive = 150; Send = 0 }
            @{ Name = '030, an account that never signed in and receives mail'; Tag = 'SHARED_MBX_CANDIDATE'; Arm = 'never'; Receive = 150; Send = 0 }
        )
        function script:New-ArHoldRun { param($Case, $Entra, [string]$Upn = 'out@contoso.com')
            return Invoke-ArSet (New-ArSeat -Entra $Entra -Upn $Upn -Skus 'ENTERPRISEPACK' -Arm $Case.Arm -Receive $Case.Receive -Send $Case.Send)
        }
    }
    It '(control) <Name>: books the whole seat on a completely read tenant, and the plan packages it' -ForEach @(
        @{ Name = '040, a dormant account without mail'; Tag = 'DORMANT'; Arm = 'dormant'; Receive = 0; Send = 0 }
        @{ Name = '040, a dormant account that still receives mail'; Tag = 'SHARED_MBX_CANDIDATE'; Arm = 'dormant'; Receive = 150; Send = 0 }
        @{ Name = '030, an account that never signed in and receives mail'; Tag = 'SHARED_MBX_CANDIDATE'; Arm = 'never'; Receive = 150; Send = 0 }
    ) {
        $run = New-ArHoldRun $_ $script:arWhole
        $card = Get-ArCard $run $Tag
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 1
        Assert-ArMoney $card[0].Savings 330.96d 'the whole Office 365 E3 seat'
        Assert-ArMoney $run.Row.'Estimated Annual Savings (EUR)' 330.96d 'the row books the seat'
        ([string](Get-ArCsvRow $run).'Remediation Ineligible Tags') | Should -BeExactly ''
        $packages = Get-ArPackagedUpns @($run)
        @($packages.Values | ForEach-Object { $_ }) | Should -Contain 'out@contoso.com'
    }
    It '<Name>: beside an unread role group the card stays as a Tier 2 review at EUR 0 with no claim' -ForEach @(
        @{ Name = '040, a dormant account without mail'; Tag = 'DORMANT'; Arm = 'dormant'; Receive = 0; Send = 0 }
        @{ Name = '040, a dormant account that still receives mail'; Tag = 'SHARED_MBX_CANDIDATE'; Arm = 'dormant'; Receive = 150; Send = 0 }
        @{ Name = '030, an account that never signed in and receives mail'; Tag = 'SHARED_MBX_CANDIDATE'; Arm = 'never'; Receive = 150; Send = 0 }
    ) {
        $run = New-ArHoldRun $_ $script:arOpen
        $card = Get-ArCard $run $Tag
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 2 -Because 'the row builder fills a Tier 1 zero with the whole annual cost'
        $card[0].Confidence | Should -Be 'Review'
        Assert-ArMoney $card[0].Savings 0d 'held'
        foreach ($key in 'FlaggedSkus', 'SwapTargetSku', 'WholeStackRemovedSkus', 'ExchangeTargetSkus', 'RightSizeTargetSku', 'ClaimsUnassessedCost') { $card[0].Metadata.ContainsKey($key) | Should -BeFalse -Because $key }
        $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $card[0].Text | Should -Match 'could not confirm whether the account holds an administrator role'
        $card[0].Text | Should -MatchExactly '^This change is not proposed while the following is open\. '
        $card[0].Text | Should -Not -Match 'No license change' -Because 'another card on the row may still propose one'
        $card[0].Text | Should -Not -Match 'Potential savings|would save|/yr|/mo|EUR'
        (Get-ArTags $run) | Should -Not -Contain 'ADMIN_REVIEW'
        (Get-ArTags $run) | Should -Not -Contain 'DORMANT_ADMIN'
        $run.Seat.Ctx.IsAdmin | Should -BeFalse
    }
    It '<Name>: the held card alone books nothing a removal or downgrade card could take, and no package holds the account' -ForEach @(
        @{ Name = '040, a dormant account without mail'; Tag = 'DORMANT'; Arm = 'dormant'; Receive = 0; Send = 0; Later = '' }
        @{ Name = '040, a dormant account that still receives mail'; Tag = 'SHARED_MBX_CANDIDATE'; Arm = 'dormant'; Receive = 150; Send = 0; Later = 'TEAMS_UNBUNDLING' }
        @{ Name = '030, an account that never signed in and receives mail'; Tag = 'SHARED_MBX_CANDIDATE'; Arm = 'never'; Receive = 150; Send = 0; Later = 'TEAMS_UNBUNDLING' }
    ) {
        $run = New-ArHoldRun $_ $script:arOpen
        $csv = Get-ArCsvRow $run
        (@(([string]$csv.'Remediation Ineligible Tags') -split '\s*;\s*')) | Should -Contain $Tag
        $booked = @($run.Recs | Where-Object { $_.Savings -gt 0 } | ForEach-Object { $_.Tag })
        # What may still book is a change that keeps the account and its suite: the Teams unbundling a confirmed admin is offered too.
        (@($booked) -join ',') | Should -BeExactly $Later
        foreach ($tag in 'NO_ACTIVITY', 'NEVER_SIGNED_IN', 'E3_TO_E1', 'EXO_ONLY_DOWNGRADE', 'FRONTLINE', 'EXO_KIOSK', 'LEGACY_SERVICE', 'FORWARDING_MAILBOX') { (Get-ArCard $run $tag | Where-Object { $_.Savings -gt 0 }) | Should -BeNullOrEmpty -Because $tag }
        $packages = Get-ArPackagedUpns @($run)
        foreach ($action in $packages.Keys) {
            if ($Later -and $packages[$action] -contains 'out@contoso.com') { $action | Should -Match 'TEAMS|Teams' -Because 'only the Teams change may package this account' }
            elseif (-not $Later) { $packages[$action] | Should -Not -Contain 'out@contoso.com' -Because "package $action" }
        }
        (Get-ArPopulation $csv).Population | Should -BeIn @('NotAssessed', 'Excluded') -Because 'the right-sizing view proposes no target for this account'
    }
    It '<Name>: a confirmed holder of the role keeps the cards of an admin' -ForEach @(
        @{ Name = '040, a dormant account without mail'; Tag = 'DORMANT'; Arm = 'dormant'; Receive = 0; Send = 0 }
    ) {
        $run = New-ArHoldRun $_ $script:arOpen 'direct@contoso.com'
        $run.Seat.Ctx.IsAdmin | Should -BeTrue
        (Get-ArTokens $run.Seat.Ctx).Count | Should -Be 0
        (Get-ArCard $run 'DORMANT').Count | Should -Be 0
        (Get-ArCard $run 'DORMANT_ADMIN').Count | Should -Be 1
        (Get-ArCard $run 'DORMANT_ADMIN')[0].Metadata.ContainsKey('AdminEvidenceHeld') | Should -BeFalse
    }
    It 'a low-privilege admin beside an open high-privilege role keeps the admin card of a dormant account: a known admin is never held as unknown' {
        $roles = @{ 'out@contoso.com' = @('Helpdesk Administrator') }
        $base = @{ AdminRoles = $roles; AdminRolesLoaded = $true; AdminRolesComplete = $true; IncompleteRoleNames = [string[]]@(); PimEligibleRoles = @{}; PimActiveRoles = @{}; PimDataLoaded = $true; CaDataLoaded = $true; CaPoliciesScoped = @(); RiskPoliciesScoped = @() }
        $openHigh = $base.Clone(); $openHigh.AdminRolesComplete = $false; $openHigh.IncompleteRoleNames = [string[]]@('Global Administrator')
        $whole = New-ArHoldRun $script:arHolds[0] $base
        $open = New-ArHoldRun $script:arHolds[0] $openHigh
        ((Get-ArTokens $open.Seat.Ctx) -join ',') | Should -BeExactly 'AdminRoles,AdminRolesHighPriv'
        $card = Get-ArCard $open 'DORMANT_ADMIN'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -BeGreaterThan 0
        Assert-ArMoney $card[0].Savings ([decimal](Get-ArCard $whole 'DORMANT_ADMIN')[0].Savings) 'the same card as on a complete read'
        $card[0].Tier | Should -Be (Get-ArCard $whole 'DORMANT_ADMIN')[0].Tier
        $card[0].Metadata.ContainsKey('AdminEvidenceHeld') | Should -BeFalse
    }
    It 'the reviewed wording of a held card names the open admin question and proposes no change' {
        $run = New-ArHoldRun $script:arHolds[0] $script:arOpen
        $evidence = New-LoaPresentationEvidence -Inventory $run.Seat.Inventory -Tenant $run.Seat.Tenant
        $copy = New-LoaAssessmentPresentation -Context $run.Seat.Ctx -Recommendations ([Recommendation[]]$run.Recs) -Row $run.Row -ReportPeriod 'D90' -Evidence $evidence
        $copy.Status | Should -Not -Be 'Legacy' -Because 'the reviewed text was built, not skipped'
        $copy.Summary | Should -Match 'could not confirm whether the account holds an administrator role'
        "$($copy.Summary) $($copy.Details)" | Should -Not -Match 'before any license change' -Because 'another card on the row may still propose one'
        "$($copy.Summary) $($copy.Details)" | Should -Not -Match 'reassign|Remove the|reclaim'
        $whole = New-ArHoldRun $script:arHolds[0] $script:arWhole
        $control = New-LoaAssessmentPresentation -Context $whole.Seat.Ctx -Recommendations ([Recommendation[]]$whole.Recs) -Row $whole.Row -ReportPeriod 'D90' -Evidence $evidence
        $control.Summary | Should -Not -Match 'administrator role'
    }
    It 'a device account of unknown status keeps its device card, and nothing else on the row changes' {
        $whole = Invoke-ArSet (New-ArSeat -Entra $script:arWhole -Skus 'INTUNE_A_D')
        $open = Invoke-ArSet (New-ArSeat -Entra $script:arOpen -Skus 'INTUNE_A_D')
        (Get-ArCard $whole 'DEVICE_ACCOUNT').Count | Should -Be 1
        ((Get-ArTags $open) -join ',') | Should -BeExactly ((Get-ArTags $whole) -join ',')
        Assert-ArMoney $open.Row.'Estimated Annual Savings (EUR)' ([decimal]$whole.Row.'Estimated Annual Savings (EUR)') 'the same row'
    }
}

Describe 'Finding 07 readers: an unknown policy scope is no cost and no saving' {
    BeforeAll {
        $script:arPlain = @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; IncompleteRoleNames = [string[]]@(); PimEligibleRoles = @{}; PimActiveRoles = @{}; PimDataLoaded = $true; CaDataLoaded = $true; CaPoliciesScoped = @(); RiskPoliciesScoped = @() }
        function script:New-ArScopeRun { param([string[]]$CaOpen = @(), [string]$CaPolicies = '', [string]$RiskPolicies = '', [string[]]$Skus = @('EXCHANGESTANDARD'), [hashtable]$Entra = $script:arPlain, [hashtable]$TenantFlags = @{})
            $seat = New-ArSeat -Entra $Entra -Skus $Skus -CaOpen $CaOpen
            $seat.Ctx.CaPolicies = $CaPolicies; $seat.Ctx.RiskPolicies = $RiskPolicies
            foreach ($flag in $TenantFlags.Keys) { $seat.Tenant[$flag] = $TenantFlags[$flag] }
            return Invoke-ArSet $seat
        }
    }
    It '(control) 110 books the Entra ID P1 cost for an account confirmed in a policy scope' {
        $run = New-ArScopeRun -CaPolicies 'Everyone'
        Assert-ArMoney $run.Row.'Estimated Compliance Cost (EUR)' 76.92d 'Entra ID P1 for a year'
    }
    It '110 books no Entra ID cost on a scope that is only possible, and keeps the cost of a confirmed policy beside it' {
        $open = New-ArScopeRun -CaOpen 'Ca', 'RiskCa'
        Assert-ArMoney $open.Row.'Estimated Compliance Cost (EUR)' 0d 'membership of the role is unknown: no cost rests on it'
        $both = New-ArScopeRun -CaOpen 'Ca', 'RiskCa' -CaPolicies 'Everyone'
        Assert-ArMoney $both.Row.'Estimated Compliance Cost (EUR)' 76.92d 'the confirmed policy still prices'
    }
    It '200 writes no downgrade while <Name>' -ForEach @(
        @{ Name = 'the risk-based scope is open'; CaOpen = @('RiskCa'); Flags = @{} }
        @{ Name = 'the admin roles were not read (this replaces the earlier caveated figure for that one failure)'; CaOpen = @(); Flags = @{ AdminRolesLoaded = $false } }
    ) {
        $run = New-ArScopeRun -Skus 'ENTERPRISEPACK', 'AAD_PREMIUM_P2' -CaOpen $CaOpen -TenantFlags $Flags
        (Get-ArCard $run 'ENTRA_P2_DOWNGRADE').Count | Should -Be 0
    }
    It '(control) 200 keeps its figure at Review and names the unread source when <Name>, as before' -ForEach @(
        @{ Name = 'only the PIM read failed'; Flags = @{ PimDataLoaded = $false }; Says = 'PIM role eligibility could not be verified this run' }
        @{ Name = 'only the Conditional Access read failed'; Flags = @{ CaDataLoaded = $false }; Says = 'Risk-Based Conditional Access scope could not be verified this run' }
    ) {
        $run = New-ArScopeRun -Skus 'ENTERPRISEPACK', 'AAD_PREMIUM_P2' -TenantFlags $Flags
        $card = Get-ArCard $run 'ENTRA_P2_DOWNGRADE'
        $card.Count | Should -Be 1
        Assert-ArMoney $card[0].Savings 32.76d 'the earlier ruling for these two sources is untouched'
        $card[0].Confidence | Should -Be 'Review'
        $card[0].Text | Should -Match $Says
    }
    It '(control) 200 books the downgrade when everything was read' {
        $card = Get-ArCard (New-ArScopeRun -Skus 'ENTERPRISEPACK', 'AAD_PREMIUM_P2') 'ENTRA_P2_DOWNGRADE'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -BeGreaterThan 0
    }
}

Describe 'Finding 07 wording: a card says which Conditional Access check it could not make' {
    It 'writes one sentence for policies that were not collected, another for an open role scope, and none where the account has an answer' {
        $plain = [pscustomobject]@{ MissingDataSources = [string[]]@(); CaPolicies = '' }
        $open = [pscustomobject]@{ MissingDataSources = [string[]]@('EntraCARoles'); CaPolicies = '' }
        $confirmed = [pscustomobject]@{ MissingDataSources = [string[]]@('EntraCARoles'); CaPolicies = 'Admins MFA' }
        $riskOnly = [pscustomobject]@{ MissingDataSources = [string[]]@('EntraRiskCARoles'); CaPolicies = '' }
        $collected = ' Conditional Access policies could not be collected this run, so CA dependency could not be checked.'
        $scope = ' A Conditional Access policy is scoped to an admin role whose membership was not read completely, so the CA dependency of this account could not be checked.'
        (Get-LoaCaUncheckedSentence -Ctx $plain) | Should -BeExactly ''
        (Get-LoaCaUncheckedSentence -Ctx $plain -CaLoaded $false) | Should -BeExactly $collected
        (Get-LoaCaUncheckedSentence -Ctx $open) | Should -BeExactly $scope
        (Get-LoaCaUncheckedSentence -Ctx $open -CaLoaded $false) | Should -BeExactly $collected
        (Get-LoaCaUncheckedSentence -Ctx $confirmed) | Should -BeExactly ''
        (Get-LoaCaUncheckedSentence -Ctx $riskOnly) | Should -BeExactly ''
    }
}
