using module ..\modules\Classes.psm1

# Three double claims that were already on master before PR #420 and were tracked separately by owner ruling (2026-11-22): two cards book one licence, and OutputWriter sums every Tier 2 card.
#
# WHAT THIS FILE HOLDS, through the REAL chain (Build-UserContext, the whole scenario set in order, Build-UserRow) on synthetic contoso seats:
#   P1  085-SuiteInversion beside a booked whole-account shared-mailbox route (025-NonHumanPremium's switch to Exchange Online Plan 2, 020-SharedMailbox's removal and its netted swap): 085 stands down
#   P2  180-E5VoiceShelfware and its twin 250-AudioConfShelfware beside 070-DuplicateDetection's removal claim on the E5 they would swap for its no-PSTN twin: both stand down, SKU-precise
#   P3  085-SuiteInversion's E5 consolidation and 105-TeamsPhone's Teams Phone swap on one standalone Teams Phone licence (owner ruling 2026-11-23): the increment model, the row books the better route once,
#       and the remediation proposal names the action that delivers the total -- the swap where it is worth more, the consolidation where it is
#
# CONTROLS vs REGRESSIONS. A test marked (control) passes on master e044aea, before this change: it is there so that the change cannot satisfy the regressions by deleting what must stay. Every other test
# fails on master. The file sets the invariant culture for its whole run, the one the product writes card figures with.
#
# HOW THE SEATS ARE BUILT. Every seat goes through the real Build-UserContext over synthetic lookups: UserType makes IsGuest, the mailbox type makes IsSharedMailbox, the litigation-hold lookup makes
# IsLitigationHold, the mailbox report row makes the size; AnnualCost and EffectiveSkuSet come from product code. PstnData on means the tenant holds an authoritative call log with zero calls.

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\TagDisplay.psm1" -Force -DisableNameChecking
    $script:dcpRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:dcpOldCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
    [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
    # The instant every seat is built at: its sign-in dates are 20 days before it, so no seat turns dormant as the wall clock moves on.
    $script:dcpNow = [datetime]::new(2026, 11, 21, 0, 0, 0, [System.DateTimeKind]::Utc)
    $script:dcpSku = Initialize-SkuData -ScriptRoot $script:dcpRoot -WarningAction SilentlyContinue 6>$null
    Import-Module "$PSScriptRoot\..\modules\TargetLicense.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force -DisableNameChecking
    $script:dcpActions = Import-RemediationActions -Path (Join-Path $script:dcpRoot 'remediation\RemediationActions.json')
    $script:dcpScenarios = @(Import-Scenarios -Path (Join-Path $script:dcpRoot 'scenarios'))
    if ($script:dcpScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:dcpScenarios.Count)" }
    $script:dcpMoney = 'Estimated Annual Savings (EUR)'
    $script:dcpRuns = @{}

    # One seat as the audit builds it: the REAL Build-UserContext over synthetic lookups (contoso.com). -Active gives a person at work (mail sent and read, Teams chats and meetings unless -NoTeams, no calls); without it
    # the seat receives mail and reads none (a shared mailbox's usual shape).
    function script:New-DcpSeat {
        param(
            [Parameter(Mandatory)][string[]]$Skus,
            [ValidateSet('Guest', 'Member')][string]$UserType = 'Member',
            [ValidateSet('SharedMailbox', 'UserMailbox', 'RoomMailbox', 'EquipmentMailbox')][string]$Mailbox = 'SharedMailbox',
            [switch]$Hold,
            [int]$MailboxMb = 10,
            [ValidateSet('Enterprise', 'Business')][string]$Family = 'Enterprise',
            [bool]$Pstn = $true,
            [switch]$Mdo,
            [switch]$Ca,
            [switch]$Active,
            [switch]$NoTeams,
            # Office on the web and no desktop or phone app: the use 080 and 081 ask for.
            [switch]$Web,
            [switch]$AutoExpandingArchive,
            [switch]$Disabled,
            # No sign-in on record at all: a room account 160 puts its licenses forward on.
            [switch]$NeverSignedIn
        )
        $upn = 'seat@contoso.com'
        $thresholds = @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        $entra = @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true }
        $exo = @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
        $inventory = @{
            LkpUserObj = @{}; UserLicenseMap = @{}; UserDisabledPlansMap = @{}; LkpSignIn = @{}; SignInDataLoaded = $true
            LkpMailboxType = @{}; LkpLitigationHold = @{}; LkpArchiveStatus = @{}; LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpRecipientType = @{}; RecipientSweepLoaded = $true; LkpArchiveSizeMB = @{}; LkpCrossPremisesArchive = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        $inventory.LkpUserObj[$upn] = [pscustomobject]@{ DisplayName = $upn; Department = 'Sales'; UserType = $UserType; AccountEnabled = (-not $Disabled); CreatedDateTime = '2020-01-15T00:00:00Z' }
        $inventory.UserLicenseMap[$upn] = ($Skus -join '; ')
        $inventory.UserDisabledPlansMap[$upn] = @()
        $inventory.LkpMailboxType[$upn] = $Mailbox
        if ($Hold) { $inventory.LkpLitigationHold[$upn] = $true }
        if ($AutoExpandingArchive) { $inventory.LkpAutoExpandingArchive[$upn] = $true }
        $signIn = $script:dcpNow.AddDays(-20).ToString('yyyy-MM-ddTHH:mm:ssZ')
        if (-not $NeverSignedIn) { $inventory.LkpSignIn[$upn] = @{ lastSignInDateTime = $signIn; lastNonInteractiveSignInDateTime = $signIn } }
        $lookups = @{ ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' }
        if ($Active) {
            $lookups.Email[$upn] = [pscustomobject]@{ 'Send Count' = 40; 'Receive Count' = 300; 'Read Count' = 200 }
            if (-not $NoTeams) { $lookups.Teams[$upn] = [pscustomobject]@{ 'Team Chat Message Count' = 30; 'Private Chat Message Count' = 20; 'Call Count' = 0; 'Meeting Count' = 5; 'Meetings Organized Count' = 0 } }
        } else {
            $lookups.Email[$upn] = [pscustomobject]@{ 'Send Count' = 0; 'Receive Count' = 300; 'Read Count' = 0 }
        }
        if ($Web) { $lookups.M365App[$upn] = [pscustomobject]@{ 'Word (Windows)' = 'No'; 'Word (Mac)' = 'No'; 'Word (Mobile)' = 'No'; 'Word (Web)' = 'Yes' } }
        $lookups.Mailbox[$upn] = [pscustomobject]@{ 'Storage Used (Byte)' = ([int64]$MailboxMb * 1MB); 'Item Count' = 10; 'Has Archive' = 'False' }
        $available = [System.Collections.Generic.List[string]]::new()
        foreach ($token in @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')) { $available.Add($token) }
        $tenant = @{
            AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:dcpSku; ReportPeriod = 'D90'; InactiveSignInDays = 90; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; Lookups = $lookups; ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true
            TenantFamily = $Family; ManagedDevicesLoaded = $true; ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
        }
        if ($Pstn) {
            $available.Add('PstnData')
            $tenant.PstnCallProfile = @{ $upn = @{ Domestic = 0; International = 0; Unknown = 0; Total = 0; Conference = 0; DirectRouting = 0 } }
            $tenant.PstnDataComplete = $true; $tenant.PstnDirectRoutingLoaded = $true; $tenant.PstnDirectRoutingComplete = $true; $tenant.PstnWindowDays = 90
        }
        $tenant.AvailableData = [string[]]$available.ToArray()
        $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -EntraData $entra -ExoData $exo -SkuData $script:dcpSku -Thresholds $thresholds -Now $script:dcpNow
        if ($null -eq $ctx) { throw "Build-UserContext returned no context for $upn" }
        # The policy scope the orchestrator's batch sets: the base seat's contract is '' and not $null.
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''; $ctx.MdoCoverageNonBuiltIn = $false
        if ($Mdo) { $ctx.MdoPolicyCoverage = 'Standard Preset'; $ctx.MdoCoverageNonBuiltIn = $true; $ctx.MdoSharedDomainOk = $true; $ctx.MdoPolicySummary = 'Safe Links' }
        if ($Ca) { $ctx.CaPolicies = 'Require MFA'; $ctx.MatchedScopedCaPolicy = $true }
        # The seat is what it says it is, or the test fails here and not three assertions later.
        if ([bool]$ctx.IsGuest -ne ($UserType -eq 'Guest')) { throw "the seat is not a $UserType -- IsGuest reads $($ctx.IsGuest)" }
        if ([bool]$ctx.IsSharedMailbox -ne ($Mailbox -eq 'SharedMailbox')) { throw "the seat is not a $Mailbox -- IsSharedMailbox reads $($ctx.IsSharedMailbox)" }
        if ([bool]$ctx.IsRoomOrEquipment -ne ($Mailbox -in @('RoomMailbox', 'EquipmentMailbox'))) { throw "the seat is not a $Mailbox -- IsRoomOrEquipment reads $($ctx.IsRoomOrEquipment)" }
        if ([bool]$ctx.UsesWeb -ne [bool]$Web -or $ctx.UsesDesktop -or $ctx.UsesMobile) { throw 'the seat''s app use is not what was asked for' }
        if ([bool]$ctx.AutoExpandingArchive -ne [bool]$AutoExpandingArchive) { throw "the seat's auto-expanding archive is not $([bool]$AutoExpandingArchive)" }
        if ([bool]$ctx.IsAccountEnabled -eq [bool]$Disabled) { throw "the seat's sign-in state is not what was asked for" }
        if ([bool]$ctx.IsLitigationHold -ne [bool]$Hold) { throw "the seat's hold is not $([bool]$Hold) -- IsLitigationHold reads $($ctx.IsLitigationHold)" }
        return @{ Ctx = $ctx; Tenant = $tenant; Inventory = $inventory }
    }
    # The whole scenario set in its real order, then the real row. A scenario that threw would read as "no card", so a thrown scenario fails the run here.
    function script:Invoke-DcpSet {
        param($Seat)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:dcpScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat, which would read as no card' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        return @{ Seat = $Seat; Recs = $recs; Row = $row }
    }
    # A seat and its run, built once per key (several Its read the same seat).
    function script:Get-DcpRun {
        param([string]$Key, [hashtable]$Spec)
        if (-not $script:dcpRuns.ContainsKey($Key)) { $script:dcpRuns[$Key] = Invoke-DcpSet -Seat (New-DcpSeat @Spec) }
        return $script:dcpRuns[$Key]
    }
    function script:Get-DcpCards {
        param($Run, [string]$Tag)
        return @($Run.Recs | Where-Object { $_.Tag -eq $Tag })
    }
    function script:Get-DcpFlagged {
        param($Rec)
        if ($null -ne $Rec.Metadata -and $Rec.Metadata.ContainsKey('FlaggedSkus')) { return [string[]]$Rec.Metadata['FlaggedSkus'] }
        return
    }
    # The row's money, asserted present and a [decimal] before its value (a [decimal] cast of a blank cell reads 0 and passes a typed-zero check).
    function script:Assert-DcpRowMoney {
        param($Row, [decimal]$Amount, [string]$Where)
        $Row.PSObject.Properties[$script:dcpMoney] | Should -Not -BeNullOrEmpty -Because "$Where : the row carries the '$($script:dcpMoney)' column"
        $Row.$($script:dcpMoney) | Should -BeOfType ([decimal])
        $Row.$($script:dcpMoney) | Should -Be $Amount -Because "$Where : the row books $($Row.$($script:dcpMoney)) as '$($Row.'Savings Breakdown')'"
    }
    # A card's own saving: present, a [decimal], then the value.
    function script:Assert-DcpSaving {
        param($Rec, [decimal]$Amount, [string]$Where)
        $Rec | Should -Not -BeNullOrEmpty -Because "$Where : the card is there"
        $Rec.Savings | Should -BeOfType ([decimal])
        $Rec.Savings | Should -Be $Amount -Because "$Where : $($Rec.Tag) books $($Rec.Savings)"
    }
    # The row's Savings Breakdown as tag -> amount (positive cards only, as OutputWriter writes it).
    function script:Get-DcpBreakdown {
        param($Row)
        $map = [ordered]@{}
        foreach ($pair in ("$($Row.'Savings Breakdown')" -split ';' | Where-Object { $_ })) {
            $parts = $pair -split '=', 2
            $map[$parts[0].Trim()] = [decimal]::Parse($parts[1], [System.Globalization.CultureInfo]::InvariantCulture)
        }
        return $map
    }
    # One scenario's own Evaluate, on a seat, beside hand-built prior cards (the engine's shape: tag -> list of recs).
    function script:Invoke-DcpScenario {
        param([string]$File, $Seat, [hashtable]$Prior = @{})
        $def = & (Join-Path $script:dcpRoot "scenarios\$File")
        $priorResults = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($k in $Prior.Keys) { $list = [System.Collections.Generic.List[Recommendation]]::new(); foreach ($r in @($Prior[$k])) { $list.Add($r) }; $priorResults[$k] = $list }
        return @(& $def.Evaluate $Seat.Ctx $priorResults $Seat.Tenant | Where-Object { $null -ne $_ })
    }
    # Rows as the post-processors read them (a CSV round trip, every cell text), then the plan the engine builds from them with its own action data and the run's catalogue.
    function script:Get-DcpPlan {
        param($Rows)
        $csvRows = @($Rows | ConvertTo-Csv -NoTypeInformation | ConvertFrom-Csv)
        return Build-RemediationPlan -UserRows $csvRows -ActionData $script:dcpActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:dcpSku
    }
    function script:Get-DcpPackages {
        param($Plan)
        return @(foreach ($phase in @($Plan.Phases)) { foreach ($package in @($phase.Packages)) { $package } })
    }
    # A 070 card as the scenario stamps it: the claimed licenses, the provider of each and the hit sentence of each.
    function script:New-DcpDuplicate {
        param([hashtable]$CoveredBy, [decimal]$Savings, [string]$Tag = 'DUPLICATE')
        $rec = New-DcpPrior -Tag $Tag -Savings $Savings -Flagged @($CoveredBy.Keys | Sort-Object)
        $hits = [ordered]@{}
        foreach ($license in @($CoveredBy.Keys | Sort-Object)) { $hits[$license] = "$license (fully covered by $($CoveredBy[$license]))" }
        $rec.Metadata['CoveredBy'] = $CoveredBy.Clone(); $rec.Metadata['ClaimHits'] = $hits
        $rec.Text = "Redundant with suite: $(@($hits.Values) -join '; '). The redundant SKU(s) may be candidates for removal. Annual overlap cost: $([char]0x20AC)$($Savings.ToString('N2', [cultureinfo]::InvariantCulture))."
        return $rec
    }
    function script:New-DcpPriorSet {
        param($Rec)
        $set = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
        $list = [System.Collections.Generic.List[Recommendation]]::new(); $list.Add($Rec); $set[$Rec.Tag] = $list
        return , $set
    }
    function script:New-DcpPrior {
        param([string]$Tag, [decimal]$Savings, [string[]]$Flagged = @())
        $rec = [Recommendation]::new()
        $rec.Tag = $Tag; $rec.Savings = $Savings; $rec.Tier = 2; $rec.Confidence = 'High'; $rec.Text = 'prior'
        if ($Flagged.Count -gt 0) { $rec.Metadata = @{ FlaggedSkus = [string[]]$Flagged } }
        return $rec
    }
}

AfterAll {
    if ($script:dcpOldCulture) { [System.Threading.Thread]::CurrentThread.CurrentCulture = $script:dcpOldCulture }
}

Describe 'P1 -- 085 stands down beside a booked whole-account shared-mailbox route (020, 025) -- 2026-11-23' {
    BeforeAll {
        # No seat here holds Teams Phone any more: 020 and 025 are held beside that license (finding 32), so nothing would be booked to stand down
        # beside. The consolidation 085 would claim is the Defender and Purview Suites on Microsoft 365 E3 (no Teams) instead.
        # The two seats of the brief, past 50 GB so 020 sends them to its retain branch (Savings 0) and 025 books the switch to Exchange Online Plan 2.
        $script:dcpP1 = @{
            GuestE3   = @{ Skus = @('Microsoft_365_E3_(no_Teams)', 'IDENTITY_THREAT_PROTECTION', 'INFORMATION_PROTECTION_COMPLIANCE'); UserType = 'Guest'; MailboxMb = 61440; Ca = $true }
            MemberM3  = @{ Skus = @('Microsoft_365_E3_(no_Teams)', 'IDENTITY_THREAT_PROTECTION', 'INFORMATION_PROTECTION_COMPLIANCE'); MailboxMb = 61440 }
            # 020's netted Tier 2 card (a small mailbox in a Defender for Office 365 policy's scope: the licence replaced by a standalone Defender for Office 365 P1): it stamps no licences, so only a tag-level stand-down sees it.
            Netted020 = @{ Skus = @('Microsoft_365_E3_(no_Teams)', 'IDENTITY_THREAT_PROTECTION', 'INFORMATION_PROTECTION_COMPLIANCE'); Mdo = $true }
            # 020's Tier 1 removal (a small mailbox, no policy): the row was already capped by the Tier 1 replace; the breakdown was not.
            Removal020 = @{ Skus = @('Microsoft_365_E3_(no_Teams)', 'IDENTITY_THREAT_PROTECTION', 'INFORMATION_PROTECTION_COMPLIANCE') }
            # Controls: a held shared mailbox (020's hold key books 0, 025 returns before pricing) and a person.
            HeldControl = @{ Skus = @('Microsoft_365_E3_(no_Teams)', 'IDENTITY_THREAT_PROTECTION', 'INFORMATION_PROTECTION_COMPLIANCE'); Hold = $true }
            PersonControl = @{ Skus = @('ENTERPRISEPACK', 'MCOEV', 'POWER_BI_PRO'); Mailbox = 'UserMailbox'; Active = $true }
        }
    }

    It 'a guest shared mailbox past 50 GB (Microsoft 365 E3 no Teams + Defender and Purview Suites, Conditional Access in scope): 025 books 686.76 - 82.80 - 76.92 = 527.04 and 085 books nothing (its own 47.76 would make it 574.80)' {
        $run = Get-DcpRun -Key 'p1/guestE3' -Spec $script:dcpP1.GuestE3
        $run.Seat.Ctx.AnnualCost | Should -Be (686.76d)
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'NON_HUMAN_PREMIUM')[0]) -Amount 527.04d -Where 'guest E3 60 GB'
        @(Get-DcpCards $run 'SUITE_INVERSION').Count | Should -Be 0 -Because 'the whole-account switch to Plan 2 already prices the suite 085 would consolidate'
        @(Get-DcpCards $run 'E5_CONSOLIDATION').Count | Should -Be 0 -Because 'the card stands down whole, the zero arm included'
        Assert-DcpRowMoney -Row $run.Row -Amount 527.04d -Where 'guest E3 60 GB'
    }

    It 'a member shared mailbox past 50 GB (the same licenses, no policy in scope): 025 books 686.76 - 82.80 = 603.96 and 085 books nothing' {
        $run = Get-DcpRun -Key 'p1/memberM3' -Spec $script:dcpP1.MemberM3
        $run.Seat.Ctx.AnnualCost | Should -Be (686.76d)
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'NON_HUMAN_PREMIUM')[0]) -Amount 603.96d -Where 'member M365 E3 60 GB'
        @(Get-DcpCards $run 'SUITE_INVERSION').Count | Should -Be 0
        Assert-DcpRowMoney -Row $run.Row -Amount 603.96d -Where 'member M365 E3 60 GB'
    }

    It '020''s replacement with a standalone Defender for Office 365 P1 (in that policy''s scope) books 686.76 - 20.76 = 666.00 alone' {
        $run = Get-DcpRun -Key 'p1/netted020' -Spec $script:dcpP1.Netted020
        $shared = @(Get-DcpCards $run 'SHARED_MAILBOX')[0]
        Assert-DcpSaving -Rec $shared -Amount 666.00d -Where '020 netted'
        $shared.Tier | Should -Be 2 -Because 'this is the netted Tier 2 arm, whose card OutputWriter sums with the others'
        @(Get-DcpFlagged $shared).Count | Should -Be 0 -Because 'the netted arm stamps nothing, so only a tag-level stand-down sees it'
        @(Get-DcpCards $run 'SUITE_INVERSION').Count | Should -Be 0
        Assert-DcpRowMoney -Row $run.Row -Amount 666d -Where '020 netted'
    }

    It '020''s Tier 1 removal: the row stays the account cost and the Savings Breakdown no longer lists 085 beside it' {
        $run = Get-DcpRun -Key 'p1/removal020' -Spec $script:dcpP1.Removal020
        $shared = @(Get-DcpCards $run 'SHARED_MAILBOX')[0]
        Assert-DcpSaving -Rec $shared -Amount 686.76d -Where '020 removal'
        $shared.Tier | Should -Be 1
        Assert-DcpRowMoney -Row $run.Row -Amount 686.76d -Where '020 removal'
        $bd = Get-DcpBreakdown -Row $run.Row
        @($bd.Keys) | Should -Be @('SHARED_MAILBOX') -Because "the breakdown reads '$($run.Row.'Savings Breakdown')'"
    }

    It '(control) a held shared mailbox: 020 books 0 under its hold key and 025 returns before pricing, so 085 still books 47.76' {
        $run = Get-DcpRun -Key 'p1/held' -Spec $script:dcpP1.HeldControl
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'SHARED_MAILBOX_HOLD')[0]) -Amount 0 -Where 'held'
        @(Get-DcpCards $run 'NON_HUMAN_PREMIUM').Count | Should -Be 0
        $si = @(Get-DcpCards $run 'SUITE_INVERSION')[0]
        Assert-DcpSaving -Rec $si -Amount 47.76d -Where 'held'
        @(Get-DcpFlagged $si) | Should -Be @('IDENTITY_THREAT_PROTECTION', 'INFORMATION_PROTECTION_COMPLIANCE', 'Microsoft_365_E3_(no_Teams)')
        Assert-DcpRowMoney -Row $run.Row -Amount 47.76d -Where 'held'
    }

    It '(control) a person (user mailbox) holding the same stack: 085 books 58.68' {
        $run = Get-DcpRun -Key 'p1/person' -Spec $script:dcpP1.PersonControl
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'SUITE_INVERSION')[0]) -Amount 58.68d -Where 'person'
        Assert-DcpRowMoney -Row $run.Row -Amount 58.68d -Where 'person'
    }

    It 'savings-aware, each route on its own: a booked SHARED_MAILBOX or NON_HUMAN_PREMIUM stands 085 down, the same card at 0 leaves it live (085''s own Evaluate on the held seat)' {
        $heldSpec = $script:dcpP1.HeldControl
        $seat = New-DcpSeat @heldSpec
        foreach ($tag in 'SHARED_MAILBOX', 'NON_HUMAN_PREMIUM') {
            @(Invoke-DcpScenario -File '085-SuiteInversion.ps1' -Seat $seat -Prior @{ $tag = @(New-DcpPrior -Tag $tag -Savings 100) }).Count | Should -Be 0 -Because "$tag booked"
            $live = @(Invoke-DcpScenario -File '085-SuiteInversion.ps1' -Seat $seat -Prior @{ $tag = @(New-DcpPrior -Tag $tag -Savings 0) })
            @($live).Count | Should -Be 1 -Because "$tag at 0 claims nothing"
            $live[0].Tag | Should -Be 'SUITE_INVERSION'
            $live[0].Savings | Should -Be (47.76d)
        }
        # Neither route present: the card books (the same seat, no prior).
        @(Invoke-DcpScenario -File '085-SuiteInversion.ps1' -Seat $seat)[0].Savings | Should -Be (47.76d)
    }
}

Describe 'P2 -- 180 and its twin 250 stand down beside 070''s removal claim on the E5 they would swap -- 2026-11-23' {
    BeforeAll {
        $script:dcpP2 = @{
            # A person at work on E5 + E5 with Calling Minutes + Visio: 070 removes the E5 (the Calling Minutes suite carries it), 095 books the idle Visio, and the swap rode on both.
            Visio      = @{ Skus = @('SPE_E5', 'SPE_E5_CALLINGMINUTES', 'VISIOCLIENT'); Mailbox = 'UserMailbox'; Active = $true }
            # The brief's seat: a guest shared mailbox on hold, 60 GB, Teams Phone + E5 with Calling Minutes + E5 (row already capped; the breakdown over-summed).
            GuestHold  = @{ Skus = @('MCOEV', 'SPE_E5_CALLINGMINUTES', 'SPE_E5'); UserType = 'Guest'; Hold = $true; MailboxMb = 61440 }
            MemberPhone = @{ Skus = @('SPE_E5', 'SPE_E5_CALLINGMINUTES', 'MCOEV'); Mailbox = 'UserMailbox'; Active = $true }
            # No call log: 180's proxy arm books 0, a swap of a licence 070 removes is void advice either way.
            NoPstn     = @{ Skus = @('SPE_E5', 'SPE_E5_CALLINGMINUTES', 'AAD_PREMIUM_P2'); Mailbox = 'UserMailbox'; Active = $true; Pstn = $false }
            # Control: no second E5, so 070 claims nothing and the swap books.
            Control    = @{ Skus = @('SPE_E5', 'VISIOCLIENT'); Mailbox = 'UserMailbox'; Active = $true }
        }
    }

    It 'E5 + E5 with Calling Minutes + Visio: 070 732.48 and the idle Visio 104.40 book, neither swap card does, and the row is 836.88 (was 888.48, the account cost, by the cap)' {
        $run = Get-DcpRun -Key 'p2/visio' -Spec $script:dcpP2.Visio
        $run.Seat.Ctx.AnnualCost | Should -Be (888.48d)
        $dup = @(Get-DcpCards $run 'DUPLICATE')[0]
        Assert-DcpSaving -Rec $dup -Amount 732.48d -Where 'visio'
        @(Get-DcpFlagged $dup) | Should -Be @('SPE_E5')
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'INACTIVE_ADDON')[0]) -Amount 104.4d -Where 'visio'
        @(Get-DcpCards $run 'E5_VOICE').Count | Should -Be 0 -Because '070 removes the E5 this card would swap'
        @(Get-DcpCards $run 'AUDIO_CONF_SHELFWARE').Count | Should -Be 0 -Because '250 offers the same swap and only stood down for 180''s booked card; it carries the same guard'
        Assert-DcpRowMoney -Row $run.Row -Amount 836.88d -Where 'visio'
    }

    It 'the guest shared mailbox on hold (Teams Phone + E5 with Calling Minutes + E5): the row stays 836.88 and the Savings Breakdown lists 070 alone' {
        $run = Get-DcpRun -Key 'p2/guestHold' -Spec $script:dcpP2.GuestHold
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'DUPLICATE')[0]) -Amount 836.88d -Where 'guest hold'
        @(Get-DcpCards $run 'E5_VOICE').Count | Should -Be 0
        @(Get-DcpCards $run 'AUDIO_CONF_SHELFWARE').Count | Should -Be 0
        Assert-DcpRowMoney -Row $run.Row -Amount 836.88d -Where 'guest hold'
        @((Get-DcpBreakdown -Row $run.Row).Keys) | Should -Be @('DUPLICATE') -Because "the breakdown reads '$($run.Row.'Savings Breakdown')'"
    }

    It 'a member on E5 + E5 with Calling Minutes + Teams Phone: the Savings Breakdown lists 070 alone at the row''s 836.88' {
        $run = Get-DcpRun -Key 'p2/memberPhone' -Spec $script:dcpP2.MemberPhone
        @(Get-DcpCards $run 'E5_VOICE').Count | Should -Be 0
        Assert-DcpRowMoney -Row $run.Row -Amount 836.88d -Where 'member phone'
        @((Get-DcpBreakdown -Row $run.Row).Keys) | Should -Be @('DUPLICATE')
    }

    It 'without a call log 180''s proxy card (Savings 0) is withdrawn too: swapping a licence 070 removes is void advice at any figure' {
        $run = Get-DcpRun -Key 'p2/noPstn' -Spec $script:dcpP2.NoPstn
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'DUPLICATE')[0]) -Amount 842.16d -Where 'no PSTN'
        @(Get-DcpCards $run 'E5_VOICE').Count | Should -Be 0
        @(Get-DcpCards $run 'AUDIO_CONF_SHELFWARE').Count | Should -Be 0
        Assert-DcpRowMoney -Row $run.Row -Amount 842.16d -Where 'no PSTN'
    }

    It '(control) E5 + Visio with no second E5: 070 claims nothing and 180 books its swap, 77.28, beside the idle Visio' {
        $run = Get-DcpRun -Key 'p2/control' -Spec $script:dcpP2.Control
        @(Get-DcpCards $run 'DUPLICATE').Count | Should -Be 0
        $voice = @(Get-DcpCards $run 'E5_VOICE')[0]
        Assert-DcpSaving -Rec $voice -Amount 77.28d -Where 'control'
        @(Get-DcpFlagged $voice) | Should -Be @('SPE_E5')
        Assert-DcpRowMoney -Row $run.Row -Amount 181.68d -Where 'control'
    }

    It 'SKU-precise, through each card''s own Evaluate on the control seat: a claim on the picked E5 stands 180 and 250 down, a claim on another licence leaves them booking' {
        $controlSpec = $script:dcpP2.Control
        $seat = New-DcpSeat @controlSpec
        foreach ($tag in 'DUPLICATE', 'DUPLICATE_REVIEW') {
            @(Invoke-DcpScenario -File '180-E5VoiceShelfware.ps1' -Seat $seat -Prior @{ $tag = @(New-DcpPrior -Tag $tag -Savings 732.48 -Flagged @('SPE_E5')) }).Count | Should -Be 0 -Because "$tag on SPE_E5 (180)"
            @(Invoke-DcpScenario -File '250-AudioConfShelfware.ps1' -Seat $seat -Prior @{ $tag = @(New-DcpPrior -Tag $tag -Savings 732.48 -Flagged @('SPE_E5')) }).Count | Should -Be 0 -Because "$tag on SPE_E5 (250)"
        }
        $other = @{ DUPLICATE = @(New-DcpPrior -Tag 'DUPLICATE' -Savings 521.88 -Flagged @('ENTERPRISEPREMIUM')) }
        $voice = @(Invoke-DcpScenario -File '180-E5VoiceShelfware.ps1' -Seat $seat -Prior $other)
        $voice.Count | Should -Be 1
        $voice[0].Savings | Should -Be (77.28d)
        $audio = @(Invoke-DcpScenario -File '250-AudioConfShelfware.ps1' -Seat $seat -Prior $other)
        $audio.Count | Should -Be 1 -Because '250 books the swap when neither 180 nor 070 claims the E5'
        $audio[0].Savings | Should -Be (77.28d)
    }
}

Describe 'P3 -- 085''s consolidation and 105''s Teams Phone swap on one Teams Phone licence: the row books the better route once, the proposal names it (owner ruling 2026-11-23)' {
    BeforeAll {
        $script:dcpE = [string][char]0x20AC
        $script:dcpPhoneLead = "Shared Mailbox has Teams Phone ($($script:dcpE)8.70/mo) but non-human accounts only need Teams Shared Devices ($($script:dcpE)2.50/mo)."
        $script:dcpP3 = @{
            # The first seat of the ruling: the swap (74.40) is worth more than the consolidation (27.36).
            SwapWins   = @{ Skus = @('MCOEV', 'INFORMATION_PROTECTION_COMPLIANCE', 'Microsoft_365_E3_(no_Teams)'); Hold = $true }
            # The richer seat: the consolidation (152.16) is worth more than the swap.
            SuiteWins  = @{ Skus = @('MCOEV', 'IDENTITY_THREAT_PROTECTION', 'INFORMATION_PROTECTION_COMPLIANCE', 'Microsoft_365_E3_(no_Teams)'); Hold = $true }
            # The brief's guest seat: Teams Phone + Entra ID P2 + Microsoft 365 E3 (no Teams), Conditional Access in scope; 125's guest route books after both and nets them.
            Guest      = @{ Skus = @('MCOEV', 'AAD_PREMIUM_P2', 'Microsoft_365_E3_(no_Teams)'); UserType = 'Guest'; Hold = $true; Ca = $true }
            # The owner's control: 085 does not claim the Teams Phone licence (its card books 0 and stamps nothing), so 105 books its normal saving.
            Control    = @{ Skus = @('Microsoft_365_E3_(no_Teams)', 'MCOEV'); Hold = $true }
        }
        $script:dcpSwapDef = $script:dcpActions.Actions['TEAMS_PHONE_RIGHTSIZE']
        $script:dcpSuiteDef = $script:dcpActions.Actions['SUITE_INVERSION']
        $script:dcpFallback = 'This estimate includes more than the Teams Phone change. Review the account-level recommendations before acting on the full amount.'
    }

    It 'the swap is worth more (Microsoft 365 E3 no Teams + Teams Phone + Purview Suite, on hold): 085 books 27.36, 105 books the 47.04 difference and says so, the row is 74.40 (was 101.76)' {
        $run = Get-DcpRun -Key 'p3/swapWins' -Spec $script:dcpP3.SwapWins
        $si = @(Get-DcpCards $run 'SUITE_INVERSION')[0]
        Assert-DcpSaving -Rec $si -Amount 27.36d -Where 'swap wins'
        @(Get-DcpFlagged $si) | Should -Contain 'MCOEV' -Because '085 absorbs the Teams Phone licence, so its stamp names it'
        $swap = @(Get-DcpCards $run 'TEAMS_PHONE_RIGHTSIZE')[0]
        Assert-DcpSaving -Rec $swap -Amount 47.04d -Where 'swap wins'
        @(Get-DcpFlagged $swap) | Should -Be @('MCOEV')
        $swap.Text | Should -BeExactly ("$($script:dcpPhoneLead) The Suite Inversion assessment on this account puts forward $($script:dcpE)27.36/yr by consolidating the suite and its add-ons into one E5 license, this Teams Phone license included." +
            " The swap and the consolidation are alternative uses of the same Teams Phone license, and the swap alone saves $($script:dcpE)74.40/yr, so only the $($script:dcpE)47.04/yr difference is booked here." +
            " Savings: $($script:dcpE)3.92/mo ($($script:dcpE)47.04/yr).")
        Assert-DcpRowMoney -Row $run.Row -Amount 74.4d -Where 'swap wins'
    }

    It 'the swap is worth more: the proposal files the account under the swap with the whole 74.40 and the swap''s own step, never under the consolidation' {
        $run = Get-DcpRun -Key 'p3/swapWins' -Spec $script:dcpP3.SwapWins
        $packages = @(Get-DcpPackages (Get-DcpPlan @($run.Row)))
        $packages.Count | Should -Be 1 -Because "one package per account; got: $(($packages | ForEach-Object { $_.Action }) -join ' | ')"
        $packages[0].Action | Should -BeExactly $script:dcpSwapDef.Action
        $packages[0].SavingsEUR | Should -Be (74.4d)
        $packages[0].Steps | Should -BeExactly $script:dcpSwapDef.Steps -Because 'the swap alone delivers the total, so the package says the swap''s own step and nothing more'
        "$($packages[0].Steps)" | Should -Not -BeLike "*$($script:dcpSuiteDef.Steps)*"
        @($packages[0].Users).Count | Should -Be 1
        @($packages[0].Users)[0].Contains('PairedStep') | Should -BeFalse -Because 'two alternatives on one licence are not a second action'
    }

    It 'the consolidation is worth more (Defender Suite + Purview Suite beside it): 085 books 152.16, 105 stays visible at 0 for comparison and stamps nothing, the row is 152.16 (was 226.56)' {
        $run = Get-DcpRun -Key 'p3/suiteWins' -Spec $script:dcpP3.SuiteWins
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'SUITE_INVERSION')[0]) -Amount 152.16d -Where 'suite wins'
        $swap = @(Get-DcpCards $run 'TEAMS_PHONE_RIGHTSIZE')[0]
        Assert-DcpSaving -Rec $swap -Amount 0 -Where 'suite wins'
        @(Get-DcpFlagged $swap).Count | Should -Be 0 -Because 'a card at 0 claims no licence'
        $swap.Text | Should -BeExactly ("$($script:dcpPhoneLead) Swapping it would otherwise save about $($script:dcpE)74.40/yr, shown for comparison only and not booked here." +
            " The Suite Inversion assessment on this account puts forward $($script:dcpE)152.16/yr by consolidating the suite and its add-ons into one E5 license, this Teams Phone license included." +
            " The swap and the consolidation are alternative uses of the same Teams Phone license, and the consolidation saves more.")
        $swap.Text | Should -Not -Match 'Savings:' -Because 'no booking-voice money sentence on a card that books nothing'
        Assert-DcpRowMoney -Row $run.Row -Amount 152.16d -Where 'suite wins'
        $packages = @(Get-DcpPackages (Get-DcpPlan @($run.Row)))
        $packages.Count | Should -Be 1
        $packages[0].Action | Should -BeExactly $script:dcpSuiteDef.Action -Because 'the consolidation is the selected action'
        $packages[0].SavingsEUR | Should -Be (152.16d)
        $packages[0].Steps | Should -BeExactly $script:dcpSuiteDef.Steps
    }

    It 'the brief''s guest seat (Teams Phone + Entra ID P2 + E3 no Teams, Conditional Access): 105 books the 62.16 difference over 085''s 12.24, 125 is held over the telephone service (finding 32), so the row is 74.40' {
        $run = Get-DcpRun -Key 'p3/guest' -Spec $script:dcpP3.Guest
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'SUITE_INVERSION')[0]) -Amount 12.24d -Where 'guest'
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'TEAMS_PHONE_RIGHTSIZE')[0]) -Amount 62.16d -Where 'guest'
        $guestCard = @(Get-DcpCards $run 'GUEST_REVIEW')[0]
        Assert-DcpSaving -Rec $guestCard -Amount 0 -Where 'guest (held)'
        $guestCard.Metadata['RemediationIneligible'] | Should -BeTrue
        Assert-DcpRowMoney -Row $run.Row -Amount 74.40d -Where 'guest'
        $packages = @(Get-DcpPackages (Get-DcpPlan @($run.Row)))
        $packages.Count | Should -Be 1
        $packages[0].Action | Should -BeExactly $script:dcpSwapDef.Action
        $packages[0].Steps | Should -BeExactly $script:dcpSwapDef.Steps -Because 'the held guest route adds no amount the swap would not deliver'
    }

    It '(control) 085 claims no Teams Phone licence (E3 no Teams + Teams Phone: its card books 0): 105 books its whole 74.40 with the text it always had, and the proposal is the plain swap' {
        $run = Get-DcpRun -Key 'p3/control' -Spec $script:dcpP3.Control
        $e5c = @(Get-DcpCards $run 'E5_CONSOLIDATION')[0]
        Assert-DcpSaving -Rec $e5c -Amount 0 -Where 'control'
        @(Get-DcpFlagged $e5c).Count | Should -Be 0
        $swap = @(Get-DcpCards $run 'TEAMS_PHONE_RIGHTSIZE')[0]
        Assert-DcpSaving -Rec $swap -Amount 74.40d -Where 'control'
        $swap.Text | Should -BeExactly "$($script:dcpPhoneLead) Savings: $($script:dcpE)6.20/mo ($($script:dcpE)74.40/yr)."
        @(Get-DcpFlagged $swap) | Should -Be @('MCOEV')
        Assert-DcpRowMoney -Row $run.Row -Amount 74.4d -Where 'control'
        $packages = @(Get-DcpPackages (Get-DcpPlan @($run.Row)))
        $packages.Count | Should -Be 1
        $packages[0].Action | Should -BeExactly $script:dcpSwapDef.Action
        $packages[0].Steps | Should -BeExactly $script:dcpSwapDef.Steps
    }

    It 'only a BOOKED 085 card whose stamp names the Teams Phone licence makes the swap an increment (105''s own Evaluate on the control seat)' {
        $controlSpec = $script:dcpP3.Control
        $seat = New-DcpSeat @controlSpec
        $plain = "$($script:dcpPhoneLead) Savings: $($script:dcpE)6.20/mo ($($script:dcpE)74.40/yr)."
        $cases = @(
            @{ Name = 'booked, stamp without the Teams Phone licence'; Prior = (New-DcpPrior -Tag 'SUITE_INVERSION' -Savings 50 -Flagged @('INFORMATION_PROTECTION_COMPLIANCE', 'Microsoft_365_E3_(no_Teams)')); Expect = 74.40; Plain = $true }
            @{ Name = 'at 0, stamp naming it'; Prior = (New-DcpPrior -Tag 'SUITE_INVERSION' -Savings 0 -Flagged @('MCOEV', 'Microsoft_365_E3_(no_Teams)')); Expect = 74.40; Plain = $true }
            @{ Name = 'booked, no stamp'; Prior = (New-DcpPrior -Tag 'SUITE_INVERSION' -Savings 50); Expect = 74.40; Plain = $true }
            @{ Name = 'booked 50, stamp naming it'; Prior = (New-DcpPrior -Tag 'SUITE_INVERSION' -Savings 50 -Flagged @('MCOEV', 'Microsoft_365_E3_(no_Teams)')); Expect = 24.40; Plain = $false }
            @{ Name = 'booked exactly the swap, stamp naming it'; Prior = (New-DcpPrior -Tag 'SUITE_INVERSION' -Savings 74.40 -Flagged @('MCOEV')); Expect = 0; Plain = $false }
        )
        foreach ($case in $cases) {
            $recs = @(Invoke-DcpScenario -File '105-TeamsPhone.ps1' -Seat $seat -Prior @{ SUITE_INVERSION = @($case.Prior) } | Where-Object { $_.Tag -eq 'TEAMS_PHONE_RIGHTSIZE' })
            $recs.Count | Should -Be 1 -Because $case.Name
            $recs[0].Savings | Should -Be ((ConvertTo-StableDecimal $case.Expect)) -Because $case.Name
            if ($case.Plain) { $recs[0].Text | Should -BeExactly $plain -Because $case.Name }
            else { $recs[0].Text | Should -BeLike '*are alternative uses of the same Teams Phone license*' -Because $case.Name }
            @(Get-DcpFlagged $recs[0]).Count | Should -Be $(if ($case.Expect -gt 0) { 1 } else { 0 }) -Because "$($case.Name): the stamp follows the figure"
        }
    }

    It 'the engine reads 105''s own words: without the marker sentence the pair is filed under the consolidation, beside an Entra ID P2 downgrade the folded swap gets the two-action step on 74.40 + 32.76' {
        $run = Get-DcpRun -Key 'p3/swapWins' -Spec $script:dcpP3.SwapWins
        $marker = 'are alternative uses of the same Teams Phone license'
        "$($run.Row.Assessment)" | Should -BeLike "*$marker*" -Because 'non-vacuity: the real row carries the marker'
        # The same row with the marker sentence's words changed: no fold, so the first earning tag (the consolidation) files it.
        $noMarker = $run.Row | Select-Object *
        $noMarker.Assessment = "$($run.Row.Assessment)".Replace($marker, 'are two options for the same Teams Phone license')
        $pk = @(Get-DcpPackages (Get-DcpPlan @($noMarker)))
        $pk[0].Action | Should -BeExactly $script:dcpSuiteDef.Action
        # The same row with an independent Entra ID P2 downgrade beside the pair (a hand-written third card, as the paired step's tests write it).
        $withP2 = $run.Row | Select-Object *
        $withP2.'All Tags' = "$($run.Row.'All Tags');ENTRA_P2_DOWNGRADE"
        $withP2.Assessment = "$($run.Row.Assessment) | Entra ID P2 downgrade."
        $withP2.'Savings Breakdown' = "$($run.Row.'Savings Breakdown');ENTRA_P2_DOWNGRADE=32.76"
        $withP2.'Estimated Annual Savings (EUR)' = 107.16d
        $pk2 = @(Get-DcpPackages (Get-DcpPlan @($withP2)))
        $pk2.Count | Should -Be 1
        $pk2[0].Action | Should -BeExactly $script:dcpSwapDef.Action
        $p2Def = $script:dcpActions.Actions['ENTRA_P2_DOWNGRADE']
        $pk2[0].Steps | Should -BeExactly "$($script:dcpSwapDef.Steps); this package also carries $($p2Def.Action) on every account in it (EUR 32.76 per account): $($p2Def.Steps); each account in this package books EUR 107.16 in all, $($script:dcpSwapDef.Action) (EUR 74.40) plus $($p2Def.Action) (EUR 32.76), counted once"
        # An earlier earning card (026's add-on reclaim, Priority 26) files the account before either card of the pair: the rule moves only an account the consolidation files.
        $earlier = $run.Row | Select-Object *
        $earlier.'All Tags' = "NON_HUMAN_ADDON;$($run.Row.'All Tags')"
        $earlier.Assessment = "Add-on reclaim. | $($run.Row.Assessment)"
        $earlier.'Savings Breakdown' = "NON_HUMAN_ADDON=145.20;$($run.Row.'Savings Breakdown')"
        $earlier.'Estimated Annual Savings (EUR)' = 219.6d
        $pk3 = @(Get-DcpPackages (Get-DcpPlan @($earlier)))
        $pk3.Count | Should -Be 1
        $pk3[0].Action | Should -BeExactly $script:dcpActions.Actions['NON_HUMAN_ADDON'].Action
    }

    It 'the marker the engine keys on is 105''s literal, word for word (read off both files'' syntax trees)' {
        $readLiteral = {
            param([string]$Path, [string]$Name)
            $tokens = $null; $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
            $errors.Count | Should -Be 0 -Because "$Path parses"
            return $ast
        }
        $scenarioAst = & $readLiteral (Join-Path $script:dcpRoot 'scenarios\105-TeamsPhone.ps1') ''
        $assign = @($scenarioAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$alternativeMarker105' }, $true))
        $assign.Count | Should -Be 1
        $scenarioMarker = $assign[0].Right.Expression.Value
        $engineAst = & $readLiteral (Join-Path $script:dcpRoot 'modules\RemediationEngine.psm1') ''
        $pairAssign = @($engineAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$alternativePair' }, $true))
        $pairAssign.Count | Should -Be 1
        $markerPair = @($pairAssign[0].Right.Expression.KeyValuePairs | Where-Object { $_.Item1.Value -eq 'Marker' })
        $markerPair.Count | Should -Be 1
        $engineMarker = $markerPair[0].Item2.PipelineElements[0].Expression.Value
        $scenarioMarker | Should -Not -BeNullOrEmpty
        $engineMarker | Should -BeExactly $scenarioMarker
    }
}

Describe 'P4 -- 090 stands down beside 070''s removal claim on the suite it would swap for its no-Teams edition -- 2026-12-05' {
    BeforeAll {
        # A person at work with no Teams activity at all, the seat 090 speaks to.
        $script:dcpP4Seat = @{ Mailbox = 'UserMailbox'; Active = $true; NoTeams = $true }
    }

    It 'E5 beside E5 with Calling Minutes + <AddOn>: 070 books <Duplicate> and 090 books nothing on that E5' -ForEach @(
        @{ AddOn = 'VISIOCLIENT'; Duplicate = '732.48' }
        @{ AddOn = 'MCOEV'; Duplicate = '836.88' }
        @{ AddOn = 'AAD_PREMIUM_P2'; Duplicate = '842.16' }
    ) {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('SPE_E5', 'SPE_E5_CALLINGMINUTES', $AddOn) @script:dcpP4Seat)
        $run.Seat.Ctx.TeamsTotal | Should -Be 0
        $card070 = @(Get-DcpCards $run 'DUPLICATE')[0]
        Assert-DcpSaving -Rec $card070 -Amount ([decimal]::Parse($Duplicate, [cultureinfo]::InvariantCulture)) -Where "E5 co-hold + $AddOn"
        @(Get-DcpFlagged $card070) | Should -Contain 'SPE_E5'
        # Register item 38: 090 reads the license that stays (the edition with Calling Minutes), which has no edition without Teams and is held over its telephone service.
        $swap = @(Get-DcpCards $run 'TEAMS_UNBUNDLING')
        $swap.Count | Should -Be 1
        $swap[0].Savings | Should -Be 0 -Because 'the E5 070 puts forward for removal is not swapped, and the license that stays is held'
        @(Get-DcpFlagged $swap[0]) | Should -Not -Contain 'SPE_E5'
        $breakdown = Get-DcpBreakdown $run.Row
        $breakdown.Contains('TEAMS_UNBUNDLING') | Should -BeFalse
        @($run.Recs | Where-Object { $_.Savings -gt 0 -and @(Get-DcpFlagged $_) -contains 'SPE_E5' }).Count | Should -Be 1 -Because 'one card books the E5'
    }

    It '(control) one E5 and no duplicate: 090 books the no-Teams swap' {
        # Desktop apps in use: on a mail-only account 256's standalone Exchange plan books more and takes the license over (register item 38, P8 below).
        $seat = New-DcpSeat -Skus @('SPE_E5') @script:dcpP4Seat
        $seat.Ctx.UsesDesktop = $true
        $run = Invoke-DcpSet -Seat $seat
        @(Get-DcpCards $run 'EXO_ONLY_DOWNGRADE').Count | Should -Be 0
        @(Get-DcpCards $run 'DUPLICATE').Count | Should -Be 0
        $card = @(Get-DcpCards $run 'TEAMS_UNBUNDLING')[0]
        Assert-DcpSaving -Rec $card -Amount ([math]::Round(((Get-SkuMonthlyPrice 'SPE_E5') - (Get-SkuMonthlyPrice 'Microsoft_365_E5_(no_Teams)')) * 12, 2)) -Where 'single E5'
        $card.Savings | Should -BeGreaterThan 0
    }

    It '(control) 070''s claim on another licence of the seat leaves the swap of the E5 live' {
        # Not Teams Phone: beside that license 090 is held over the telephone service (finding 32).
        $seat = New-DcpSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') @script:dcpP4Seat
        $seat.Ctx.UsesDesktop = $true   # not mail-only: see the control above
        $run = Invoke-DcpSet -Seat $seat
        @(Get-DcpFlagged (@(Get-DcpCards $run 'DUPLICATE')[0])) | Should -Be @('AAD_PREMIUM_P2')
        @(Get-DcpCards $run 'TEAMS_UNBUNDLING').Count | Should -Be 1
        @(Get-DcpCards $run 'TEAMS_UNBUNDLING')[0].Savings | Should -BeGreaterThan 0
    }

    It '090''s own Evaluate beside a <Tag> card stamping <Flagged> at <Savings>: <Cards> card(s)' -ForEach @(
        @{ Tag = 'DUPLICATE'; Flagged = 'SPE_E5'; Savings = '732.48'; Cards = 0 }
        @{ Tag = 'DUPLICATE_REVIEW'; Flagged = 'SPE_E5'; Savings = '732.48'; Cards = 0 }
        @{ Tag = 'DUPLICATE'; Flagged = 'SPE_E5'; Savings = '0'; Cards = 0 }
        @{ Tag = 'DUPLICATE'; Flagged = 'MCOEV'; Savings = '104.40'; Cards = 1 }
        @{ Tag = 'DUPLICATE'; Flagged = 'SPE_E3'; Savings = '476.04'; Cards = 1 }
    ) {
        $seat = New-DcpSeat -Skus @('SPE_E5') @script:dcpP4Seat
        $prior = @{ $Tag = New-DcpPrior -Tag $Tag -Savings ([decimal]::Parse($Savings, [cultureinfo]::InvariantCulture)) -Flagged @($Flagged) }
        @(Invoke-DcpScenario -File '090-TeamsUnbundling.ps1' -Seat $seat -Prior $prior).Count | Should -Be $Cards
    }

    It 'Business Premium beside the Business Premium donation license, <Teams> Teams use: 070 removes the SPB, and neither 090 nor 260''s downgrade books on it' -ForEach @(
        @{ Teams = 'without'; NoTeams = $true }
        @{ Teams = 'with'; NoTeams = $false }
    ) {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('SPB', 'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)') -Mailbox UserMailbox -Active -NoTeams:$NoTeams)
        $card070 = @(Get-DcpCards $run 'DUPLICATE')[0]
        Assert-DcpSaving -Rec $card070 -Amount 229.20d -Where 'SPB beside the donation license'
        @(Get-DcpFlagged $card070) | Should -Contain 'SPB'
        @(Get-DcpCards $run 'TEAMS_UNBUNDLING').Count | Should -Be 0
        @(Get-DcpCards $run 'BIZ_PREMIUM_WASTE').Count | Should -Be 0 -Because 'a Standard downgrade of the removed Business Premium is void'
        Assert-DcpRowMoney $run.Row 229.20d 'SPB beside the donation license'
    }

    It 'the same pair with Purview Suite for Business and nothing deployed, <Teams> Teams use: the downgrade is withheld and the unused add-on is still booked' -ForEach @(
        @{ Teams = 'without'; NoTeams = $true }
        @{ Teams = 'with'; NoTeams = $false }
    ) {
        $seat = New-DcpSeat -Skus @('SPB', 'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)', 'M365_PURVIEW_SUITE_BUSINESS') -Mailbox UserMailbox -Active -NoTeams:$NoTeams
        $seat.Tenant.ComplianceData = @{ Loaded = $true; HasAnyPurviewConfig = $false; DlpPoliciesLoaded = $true; SensitivityLabelsLoaded = $true; RetentionPoliciesLoaded = $true }
        $run = Invoke-DcpSet -Seat $seat
        @(Get-DcpFlagged (@(Get-DcpCards $run 'DUPLICATE')[0])) | Should -Contain 'SPB'
        @(Get-DcpCards $run 'BIZ_PREMIUM_WASTE').Count | Should -Be 0
        $purview = @(Get-DcpCards $run 'BIZ_PURVIEW_WASTE')
        $purview.Count | Should -Be 1
        $yearly = [math]::Round([decimal](Get-SkuMonthlyPrice 'M365_PURVIEW_SUITE_BUSINESS') * 12, 2)
        $yearly | Should -BeGreaterThan 0
        Assert-DcpSaving -Rec $purview[0] -Amount ([decimal]$yearly) -Where 'the unused Purview Suite beside the removed Business Premium'
    }

    It 'the same pair with Defender Suite for Business: its note, which books nothing, still reports' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('SPB', 'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)', 'M365_DEFENDER_SUITE_BUSINESS') @script:dcpP4Seat)
        $notes = @(Get-DcpCards $run 'BIZ_PREMIUM_WASTE')
        $notes.Count | Should -Be 1
        $notes[0].Savings | Should -Be 0
        $notes[0].Text | Should -BeLike '*Defender Suite for Business*'
        $packages = Get-DcpPackages (Get-DcpPlan @($run.Row))
        @($packages | Where-Object { $_.Action -eq 'Remove suite-covered standalone licenses' }).Count | Should -Be 1 -Because 'non-vacuity: the plan holds the removal'
        @($packages | Where-Object { $_.Action -eq 'Downgrade Business Premium to Standard' }).Count | Should -Be 0 -Because 'a note that books nothing must not list the account for the downgrade'
        $controlSeat = New-DcpSeat -Skus @('SPB') -Mailbox UserMailbox -Active
        # A complete, empty DLP read: without one a move that removes the Exchange DLP right is held (audit finding 37).
        $controlSeat.Tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
        $control = Invoke-DcpSet -Seat $controlSeat
        @(Get-DcpPackages (Get-DcpPlan @($control.Row)) | Where-Object { $_.Action -eq 'Downgrade Business Premium to Standard' }).Count | Should -Be 1 -Because 'control: the downgrade package carries that name'
    }

    It 'the same pair beside Microsoft 365 E5 and Purview Suite for Business, <Teams> Teams use: 070 removes the Purview Suite and 260 does not book it again' -ForEach @(
        @{ Teams = 'without'; NoTeams = $true }
        @{ Teams = 'with'; NoTeams = $false }
    ) {
        $seat = New-DcpSeat -Skus @('SPB', 'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)', 'SPE_E5', 'M365_PURVIEW_SUITE_BUSINESS') -Mailbox UserMailbox -Active -NoTeams:$NoTeams
        $seat.Tenant.ComplianceData = @{ Loaded = $true; HasAnyPurviewConfig = $false; DlpPoliciesLoaded = $true; SensitivityLabelsLoaded = $true; RetentionPoliciesLoaded = $true }
        $run = Invoke-DcpSet -Seat $seat
        $removed = @($run.Recs | Where-Object { $_.Tag -in 'DUPLICATE', 'DUPLICATE_REVIEW' } | ForEach-Object { Get-DcpFlagged $_ })
        $removed | Should -Contain 'M365_PURVIEW_SUITE_BUSINESS'
        $removed | Should -Contain 'SPB'
        @(Get-DcpCards $run 'BIZ_PURVIEW_WASTE').Count | Should -Be 0
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'DUPLICATE')[0]) -Amount 301.20d -Where 'the removal of the Business Premium and the Purview Suite'
        (Get-DcpBreakdown $run.Row).Contains('BIZ_PURVIEW_WASTE') | Should -BeFalse
        # Register item 38: without Teams use 090 now reads the E5 that stays (the Business Premium listed first is the one 070 removes) and books its swap, 93.48; with Teams use 180's swap, 77.28.
        if ($NoTeams) { Assert-DcpRowMoney $run.Row 394.68d 'the removal once, beside 090''s swap of the E5 that stays' }
        else { Assert-DcpRowMoney $run.Row 378.48d 'the removal once, beside 180''s swap of the E5 that stays' }
    }

    It '260''s Purview finding, compliance <State>, beside a <Tag> card stamping <Flagged>: <Cards> card(s)' -ForEach @(
        @{ Tag = 'DUPLICATE'; Flagged = 'M365_PURVIEW_SUITE_BUSINESS'; State = 'measured empty'; Cards = 0 }
        @{ Tag = 'DUPLICATE_REVIEW'; Flagged = 'M365_PURVIEW_SUITE_BUSINESS'; State = 'measured empty'; Cards = 0 }
        @{ Tag = 'DUPLICATE'; Flagged = 'M365_PURVIEW_SUITE_BUSINESS'; State = 'not collected'; Cards = 0 }
        @{ Tag = 'DUPLICATE'; Flagged = 'M365_PURVIEW_SUITE_BUSINESS'; State = 'deployed without E5 DLP'; Cards = 0 }
        @{ Tag = 'DUPLICATE'; Flagged = 'MCOEV'; State = 'measured empty'; Cards = 1 }
        @{ Tag = 'DUPLICATE'; Flagged = 'MCOEV'; State = 'not collected'; Cards = 1 }
        @{ Tag = 'DUPLICATE'; Flagged = 'MCOEV'; State = 'deployed without E5 DLP'; Cards = 1 }
    ) {
        $loaded = @{ DlpPoliciesLoaded = $true; SensitivityLabelsLoaded = $true; RetentionPoliciesLoaded = $true }
        $compliance = switch ($State) {
            'measured empty' { $loaded + @{ Loaded = $true; HasAnyPurviewConfig = $false } }
            'not collected' { @{} }
            'deployed without E5 DLP' { $loaded + @{ Loaded = $true; HasAnyPurviewConfig = $true; DlpHasE5Coverage = $false } }
        }
        $seat = New-DcpSeat -Skus @('SPB', 'M365_PURVIEW_SUITE_BUSINESS') @script:dcpP4Seat
        $seat.Tenant.ComplianceData = $compliance
        $prior = @{ $Tag = New-DcpPrior -Tag $Tag -Savings 120d -Flagged @($Flagged) }
        @(Invoke-DcpScenario -File '260-BizPremiumSecurityWaste.ps1' -Seat $seat -Prior $prior | Where-Object { $_.Tag -like 'BIZ_PURVIEW_*' }).Count | Should -Be $Cards
    }

    It '260''s own Evaluate on a Business Premium seat beside a <Tag> card stamping <Flagged> at <Savings>: <Cards> card(s)' -ForEach @(
        @{ Tag = 'DUPLICATE'; Flagged = 'SPB'; Savings = '229.20'; Cards = 0 }
        @{ Tag = 'DUPLICATE_REVIEW'; Flagged = 'SPB'; Savings = '229.20'; Cards = 0 }
        @{ Tag = 'DUPLICATE'; Flagged = 'SPB'; Savings = '0'; Cards = 0 }
        @{ Tag = 'DUPLICATE'; Flagged = 'MCOEV'; Savings = '104.40'; Cards = 1 }
    ) {
        $seat = New-DcpSeat -Skus @('SPB') @script:dcpP4Seat
        # A complete, empty DLP read: without one a move that removes the Exchange DLP right is held (audit finding 37).
        $seat.Tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
        $prior = @{ $Tag = New-DcpPrior -Tag $Tag -Savings ([decimal]::Parse($Savings, [cultureinfo]::InvariantCulture)) -Flagged @($Flagged) }
        $found = @(Invoke-DcpScenario -File '260-BizPremiumSecurityWaste.ps1' -Seat $seat -Prior $prior | Where-Object { $_ })
        $found.Count | Should -Be $Cards
        if ($Cards) { $found[0].Savings | Should -BeGreaterThan 0 }
    }

    It 'Office 365 E3 beside Office 365 E5 with EMS E3 and Windows E3: 185 takes the removed E3 out of its stack, says so, and books nothing' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('ENTERPRISEPACK', 'ENTERPRISEPREMIUM', 'EMS', 'WIN10_PRO_ENT_SUB') @script:dcpP4Seat)
        @(Get-DcpFlagged (@(Get-DcpCards $run 'DUPLICATE')[0])) | Should -Contain 'ENTERPRISEPACK'
        @(Get-DcpCards $run 'TEAMS_UNBUNDLING' | Where-Object { $_.Savings -gt 0 -or @(Get-DcpFlagged $_) -contains 'ENTERPRISEPACK' }).Count | Should -Be 0 -Because 'no swap of the removed E3, and the swap of the E5 that stays is taken over by 256 (register item 38)'
        $bundle = @(Get-DcpCards $run 'BUNDLE')
        $bundle.Count | Should -Be 1
        $bundle[0].Savings | Should -Be 0
        $bundle[0].Text | Should -BeLike '*The figures here exclude Office 365 E3, whose cost is already carried*'
    }

    It '(control) the E3 stack without Office 365 E5, on an account that uses Teams: 185 books the consolidation' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB') -Mailbox UserMailbox -Active)
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'BUNDLE')[0]) -Amount 69.12d -Where 'the whole E3 stack'
    }

    It 'Office 365 E5 without audio conferencing listed before Office 365 E5, with EMS E5 and Windows E5, on an account that uses Teams: 090 books nothing and 185 consolidates the stack that stays' {
        # With Teams use since register item 38: without it 090 now reads the E5 that stays and 256 takes that license over (P8 below pins that seat).
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('ENTERPRISEPREMIUM_NOPSTNCONF', 'ENTERPRISEPREMIUM', 'EMSPREMIUM', 'WIN10_VDA_E5') -Mailbox UserMailbox -Active)
        @(Get-DcpFlagged (@(Get-DcpCards $run 'DUPLICATE')[0])) | Should -Be @('ENTERPRISEPREMIUM_NOPSTNCONF')
        @(Get-DcpCards $run 'TEAMS_UNBUNDLING').Count | Should -Be 0
        $bundle = @(Get-DcpCards $run 'BUNDLE')[0]
        Assert-DcpSaving -Rec $bundle -Amount 148.56d -Where 'the stack that stays'
        @(Get-DcpFlagged $bundle) | Should -Contain 'ENTERPRISEPREMIUM'
        @(Get-DcpFlagged $bundle) | Should -Not -Contain 'ENTERPRISEPREMIUM_NOPSTNCONF'
    }

    It '(released reader) legacy mail protocols only, E3 beside E5: no swap of the removed E3, the E5 that stays goes to an Exchange plan once, and the row stays under the account''s cost' {
        $seat = New-DcpSeat -Skus @('SPE_E3', 'SPE_E5') @script:dcpP4Seat
        # A completed DLP read with no policy: unread, a suite or Plan 2 downgrade is held (Get-LoaExchangeDlpGate).
        $seat.Tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0; DlpUserScope = @{}; DlpSenderGroups = @{}; SensitivityLabelsLoaded = $false; RetentionPoliciesLoaded = $false }
        $seat.Ctx.EmailApp = [pscustomobject]@{ 'POP3 App' = 'True' }
        $run = Invoke-DcpSet -Seat $seat
        # Register item 38: 090 now reads the E5 that stays, so 130 stands down for its booked swap, and 256 then takes that E5 over at the figure 130 booked before.
        @(Get-DcpCards $run 'TEAMS_UNBUNDLING' | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0
        @(Get-DcpCards $run 'LEGACY_SERVICE' | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'DUPLICATE')[0]) -Amount 476.04d -Where 'the E3 070 removes'
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'EXO_ONLY_DOWNGRADE')[0]) -Amount 690.48d -Where 'the E5 moved to an Exchange plan'
        Assert-DcpRowMoney $run.Row 1166.52d 'legacy-only E3 beside E5'
        [decimal]$run.Seat.Ctx.AnnualCost | Should -Be 1208.52d
    }

    It '(released reader) legacy mail protocols only, E5 beside E5 with Calling Minutes: 130 is live at 0, held over the telephone service' {
        $seat = New-DcpSeat -Skus @('SPE_E5', 'SPE_E5_CALLINGMINUTES') @script:dcpP4Seat
        $seat.Ctx.EmailApp = [pscustomobject]@{ 'POP3 App' = 'True' }
        $run = Invoke-DcpSet -Seat $seat
        @(Get-DcpCards $run 'TEAMS_UNBUNDLING' | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0   # held on the license that stays (register item 38)
        $legacy = @(Get-DcpCards $run 'LEGACY_SERVICE')
        $legacy.Count | Should -Be 1
        $legacy[0].Savings | Should -Be 0
        $legacy[0].Metadata['RemediationIneligible'] | Should -BeTrue -Because 'the calling minutes are a telephone service (finding 32)'
        Assert-DcpRowMoney $run.Row 732.48d 'legacy-only E5 beside E5 with Calling Minutes'
    }

    It 'Microsoft 365 E3 and E5 in the order <Order>, desktop apps in use: 070 removes the E3 and 090 swaps the E5 that stays (the known limit closed by register item 38)' -ForEach @(
        @{ Order = 'E3, E5'; Skus = @('SPE_E3', 'SPE_E5') }
        @{ Order = 'E5, E3'; Skus = @('SPE_E5', 'SPE_E3') }
    ) {
        $seat = New-DcpSeat -Skus $Skus @script:dcpP4Seat
        $seat.Ctx.UsesDesktop = $true
        $run = Invoke-DcpSet -Seat $seat
        @(Get-DcpFlagged (@(Get-DcpCards $run 'DUPLICATE')[0])) | Should -Contain 'SPE_E3'
        $swap = @(Get-DcpCards $run 'TEAMS_UNBUNDLING')
        $swap.Count | Should -Be 1
        Assert-DcpSaving -Rec $swap[0] -Amount 93.48d -Where "the E5 that stays ($Order)"
        Get-DcpFlagged $swap[0] | Should -Be @('SPE_E5')
        @($run.Recs | Where-Object { $_.Savings -gt 0 -and @(Get-DcpFlagged $_) -contains 'SPE_E3' }).Count | Should -Be 1
    }
}

# Register items 36, 41 and 44 (owner decisions 2026-12-30). Three more cases of two cards on one account's licenses, through the same real chain.
#   P5  085-SuiteInversion takes as its base the first E3 that 070 has not put forward (item 41): no consolidation of a license on its way out, and no dependence on the order of the license list
#   P6  070 beside Microsoft Entra Suite (item 44): the Suite never makes a standalone Entra ID P1 a duplicate, and a standalone P2 only where another license that stays supplies Entra ID P1
#   P7  a booked move of the suite that makes a license a duplicate withdraws 070's claim on that license (item 36): it stays with the new plan and still supplies what it includes
Describe 'P5 -- 085 builds its consolidation on an E3 that 070 has not put forward (register item 41) -- 2026-12-30' {
    BeforeAll {
        # A person who uses the desktop apps, so that neither 255 nor 080 proposes a smaller plan and the row holds 070 and 085 alone.
        function script:Get-DcpDeskRun {
            param([string]$Key, [string[]]$Skus)
            if (-not $script:dcpRuns.ContainsKey($Key)) {
                $seat = New-DcpSeat -Skus $Skus -Mailbox UserMailbox -Active
                $seat.Ctx.UsesDesktop = $true; $seat.Ctx.NoDesktopApps = $false; $seat.Ctx.DesktopApps = [string[]]@('Word'); $seat.Ctx.HasWindowsAppUsage = $true
                $script:dcpRuns[$Key] = Invoke-DcpSet -Seat $seat
            }
            return $script:dcpRuns[$Key]
        }
        # Every license a booked card stamps, with the cards that stamp it: a license under two tags is claimed twice.
        function script:Get-DcpDoubleClaims {
            param($Run)
            $byLicense = @{}
            foreach ($rec in @($Run.Recs | Where-Object { $_.Savings -gt 0 })) {
                foreach ($license in @(Get-DcpFlagged $rec)) { if (-not $byLicense.ContainsKey($license)) { $byLicense[$license] = @() }; $byLicense[$license] += $rec.Tag }
            }
            return @($byLicense.Keys | Where-Object { @($byLicense[$_] | Select-Object -Unique).Count -gt 1 } | Sort-Object)
        }
    }
    It 'Office 365 E3 + Teams Phone + Power BI Pro + Microsoft 365 E3, listed <Order>: 070 books the Office 365 E3 (330.96), 085 books nothing on it, and the row is 330.96 (was 389.64 with Office 365 first)' -ForEach @(
        @{ Order = 'Office 365 first'; Key = 'p5-o'; Skus = @('ENTERPRISEPACK', 'MCOEV', 'POWER_BI_PRO', 'SPE_E3') }
        @{ Order = 'Microsoft 365 first'; Key = 'p5-m'; Skus = @('SPE_E3', 'ENTERPRISEPACK', 'MCOEV', 'POWER_BI_PRO') }
    ) {
        $run = Get-DcpDeskRun -Key $Key -Skus $Skus
        $duplicate = Get-DcpCards $run 'DUPLICATE'
        $duplicate.Count | Should -Be 1
        Assert-DcpSaving $duplicate[0] 330.96d $Order
        Get-DcpFlagged $duplicate[0] | Should -Be @('ENTERPRISEPACK')
        (Get-DcpCards $run 'SUITE_INVERSION').Count | Should -Be 0 -Because 'a consolidation built on the Office 365 E3 would book a license 070 already removes'
        # What stays is Microsoft 365 E3 + Teams Phone + Power BI Pro, 60.47 a month against 61.04 for Microsoft 365 E5: the consolidation is shown at 0, on the E3 that stays.
        $shown = Get-DcpCards $run 'E5_CONSOLIDATION'
        $shown.Count | Should -Be 1
        Assert-DcpSaving $shown[0] 0d $Order
        $shown[0].Text | Should -Match '^Holds Microsoft 365 E3 plus 2 add-ons'
        Get-DcpDoubleClaims $run | Should -BeNullOrEmpty
        Assert-DcpRowMoney $run.Row 330.96d $Order
    }
    It '(control) without the Microsoft 365 E3 nothing is put forward as a duplicate and 085 books its 58.68 on the Office 365 E3' {
        $run = Get-DcpDeskRun -Key 'p5-control' -Skus @('ENTERPRISEPACK', 'MCOEV', 'POWER_BI_PRO')
        (Get-DcpCards $run 'DUPLICATE').Count | Should -Be 0
        $inversion = Get-DcpCards $run 'SUITE_INVERSION'
        $inversion.Count | Should -Be 1
        Assert-DcpSaving $inversion[0] 58.68d 'the control'
        Get-DcpFlagged $inversion[0] | Should -Contain 'ENTERPRISEPACK'
        Assert-DcpRowMoney $run.Row 58.68d 'the control'
    }
    It '085''s own Evaluate on the control seat beside a 070 card stamping <Flagged>: <Cards> card(s)' -ForEach @(
        @{ Flagged = 'ENTERPRISEPACK'; Cards = 0 }
        @{ Flagged = 'VISIOCLIENT'; Cards = 1 }
    ) {
        $seat = (Get-DcpDeskRun -Key 'p5-control' -Skus @('ENTERPRISEPACK', 'MCOEV', 'POWER_BI_PRO')).Seat
        $found = Invoke-DcpScenario -File '085-SuiteInversion.ps1' -Seat $seat -Prior @{ DUPLICATE = (New-DcpPrior -Tag 'DUPLICATE' -Savings 330.96d -Flagged @($Flagged)) }
        $found.Count | Should -Be $Cards -Because 'only a claim on the E3 itself takes the base away; with its one E3 claimed there is no base that stays'
    }
}

Describe 'P6 -- 070 beside Microsoft Entra Suite: the Suite needs an Entra ID P1 base and includes neither P1 nor P2 (register item 44) -- 2026-12-30' {
    BeforeAll {
        function script:Get-DcpPersonRun {
            param([string]$Key, [string[]]$Skus, [hashtable]$More = @{})
            return Get-DcpRun -Key $Key -Spec (@{ Skus = $Skus; Mailbox = 'UserMailbox'; Active = $true } + $More)
        }
    }
    It '<Suite> + Entra ID P2 on Office 365 E1, no other Entra ID P1: 070 puts nothing forward and 200 books the step down to P1, 32.76 (070 booked the whole P2, 109.68, beside ENTRA_SUITE)' -ForEach @(
        @{ Suite = 'ENTRA_SUITE' }
        @{ Suite = 'Microsoft_Entra_Suite' }
    ) {
        $run = Get-DcpPersonRun -Key "p6-p2-$Suite" -Skus @('STANDARDPACK', $Suite, 'AAD_PREMIUM_P2')
        (Get-DcpCards $run 'DUPLICATE').Count | Should -Be 0 -Because 'the P2 is the only Entra ID P1 base the Suite has on this account'
        $stepDown = Get-DcpCards $run 'ENTRA_P2_DOWNGRADE'
        $stepDown.Count | Should -Be 1
        Assert-DcpSaving $stepDown[0] 32.76d $Suite
        Assert-DcpRowMoney $run.Row 32.76d $Suite
    }
    It '<Suite> + Entra ID P1 + Entra ID P2: the P1 stays as the base and only the P2 is put forward, 109.68 (070 booked both, 186.60, beside ENTRA_SUITE)' -ForEach @(
        @{ Suite = 'ENTRA_SUITE' }
        @{ Suite = 'Microsoft_Entra_Suite' }
    ) {
        $run = Get-DcpPersonRun -Key "p6-p1p2-$Suite" -Skus @('STANDARDPACK', $Suite, 'AAD_PREMIUM_P2', 'AAD_PREMIUM')
        $duplicate = Get-DcpCards $run 'DUPLICATE'
        $duplicate.Count | Should -Be 1
        Assert-DcpSaving $duplicate[0] 109.68d $Suite
        Get-DcpFlagged $duplicate[0] | Should -Be @('AAD_PREMIUM_P2')
        $duplicate[0].Text | Should -BeLike '*Microsoft Entra ID P2 (not needed beside Microsoft Entra Suite, whose Entra ID P1 base Microsoft Entra ID P1 provides)*'
        $duplicate[0].Metadata['EntraBaseSupplier'] | Should -Be 'AAD_PREMIUM'
        (Get-DcpCards $run 'ENTRA_P2_DOWNGRADE').Count | Should -Be 0 -Because '200 stands down for 070''s claim on the same P2'
        Assert-DcpRowMoney $run.Row 109.68d $Suite
    }
    It '<Suite> + Entra ID P1 alone: the P1 is the Suite''s base and no card puts it forward (070 booked 76.92 beside ENTRA_SUITE)' -ForEach @(
        @{ Suite = 'ENTRA_SUITE' }
        @{ Suite = 'Microsoft_Entra_Suite' }
    ) {
        $run = Get-DcpPersonRun -Key "p6-p1-$Suite" -Skus @('STANDARDPACK', $Suite, 'AAD_PREMIUM')
        (Get-DcpCards $run 'DUPLICATE').Count | Should -Be 0
        Assert-DcpRowMoney $run.Row 0d $Suite
    }
    It 'the P1 that would be the base is switched off: it supplies nothing, so the P2 is not put forward' {
        $seat = New-DcpSeat -Skus @('STANDARDPACK', 'ENTRA_SUITE', 'AAD_PREMIUM_P2', 'AAD_PREMIUM') -Mailbox UserMailbox -Active
        $seat.Tenant.UserDisabledPlansMap['seat@contoso.com'] = [string[]]@('AAD_PREMIUM')
        $cards = Invoke-DcpScenario -File '070-DuplicateDetection.ps1' -Seat $seat
        @($cards | Where-Object { @(Get-DcpFlagged $_) -contains 'AAD_PREMIUM_P2' }).Count | Should -Be 0
    }
    It 'the Entra ID P2 is never its own Entra ID P1 base, also where the catalogue gives it a row that names the plan' {
        $script:dcpSku.SuiteIncludes.ContainsKey('AAD_PREMIUM_P2') | Should -BeFalse -Because 'the shipped catalogue has no row for it; this test adds one for its own run'
        $script:dcpSku.SuiteIncludes['AAD_PREMIUM_P2'] = @('AAD_PREMIUM')
        try {
            $seat = New-DcpSeat -Skus @('STANDARDPACK', 'ENTRA_SUITE', 'AAD_PREMIUM_P2') -Mailbox UserMailbox -Active
            $cards = @(Invoke-DcpScenario -File '070-DuplicateDetection.ps1' -Seat $seat)
            @($cards | Where-Object { @(Get-DcpFlagged $_) -contains 'AAD_PREMIUM_P2' }).Count | Should -Be 0
        } finally {
            [void]$script:dcpSku.SuiteIncludes.Remove('AAD_PREMIUM_P2')
        }
    }
    It '(control) <Base> + ENTRA_SUITE + Entra ID P2: <Base> supplies Entra ID P1, so the P2 is put forward at 109.68 as before, now naming that base' -ForEach @(
        @{ Base = 'EMS'; Name = 'Enterprise Mobility + Security E3'; Skus = @('STANDARDPACK', 'EMS', 'ENTRA_SUITE', 'AAD_PREMIUM_P2') }
        @{ Base = 'SPB'; Name = 'Microsoft 365 Business Premium'; Skus = @('SPB', 'ENTRA_SUITE', 'AAD_PREMIUM_P2') }
    ) {
        $seat = New-DcpSeat -Skus $Skus -Mailbox UserMailbox -Active
        $cards = @(Invoke-DcpScenario -File '070-DuplicateDetection.ps1' -Seat $seat | Where-Object { $_.Tag -eq 'DUPLICATE' })
        $cards.Count | Should -Be 1
        Assert-DcpSaving $cards[0] 109.68d $Base
        Get-DcpFlagged $cards[0] | Should -Be @('AAD_PREMIUM_P2')
        $cards[0].Text | Should -BeLike "*whose Entra ID P1 base $Name provides)*"
    }
    It 'the base that is named is one that stays: Microsoft 365 E3 + EMS + the Suite + Entra ID P2 names Microsoft 365 E3, never the EMS this card puts forward itself' {
        $run = Get-DcpPersonRun -Key 'p6-supplier-stays' -Skus @('SPE_E3', 'EMS', 'ENTRA_SUITE', 'AAD_PREMIUM_P2') -More @{ MailboxMb = 60000 }
        $duplicate = Get-DcpCards $run 'DUPLICATE'
        $duplicate.Count | Should -Be 1
        Assert-DcpSaving $duplicate[0] 240.72d 'the supplier that stays'
        Get-DcpFlagged $duplicate[0] | Should -Be @('EMS', 'AAD_PREMIUM_P2')
        $duplicate[0].Metadata['EntraBaseSupplier'] | Should -Be 'SPE_E3'
        $duplicate[0].Text | Should -BeLike '*whose Entra ID P1 base Microsoft 365 E3 provides)*'
    }
    It 'a Teams Rooms license is no Entra ID P1 base for a person: Office 365 E1 + Teams Rooms Pro + the Suite + Entra ID P2 puts no P2 forward' {
        $script:dcpSku.SuiteIncludes['Microsoft_Teams_Rooms_Pro'] | Should -Contain 'AAD_PREMIUM' -Because 'the Rooms row carries the plan, so only the device rule keeps it from being a base'
        $run = Get-DcpPersonRun -Key 'p6-rooms' -Skus @('STANDARDPACK', 'Microsoft_Teams_Rooms_Pro', 'ENTRA_SUITE', 'AAD_PREMIUM_P2')
        @($run.Recs | Where-Object { $_.Savings -gt 0 -and @(Get-DcpFlagged $_) -contains 'AAD_PREMIUM_P2' -and $_.Tag -ne 'ENTRA_P2_DOWNGRADE' }).Count | Should -Be 0
        (Get-DcpCards $run 'DUPLICATE').Count | Should -Be 0
    }
    It '(control) Entra ID Governance beside the Suite is still a duplicate, 73.20: the Suite includes governance' {
        $run = Get-DcpPersonRun -Key 'p6-governance' -Skus @('STANDARDPACK', 'ENTRA_SUITE', 'ENTRA_ID_GOVERNANCE')
        $duplicate = Get-DcpCards $run 'DUPLICATE'
        $duplicate.Count | Should -Be 1
        Assert-DcpSaving $duplicate[0] 73.20d 'governance'
        Get-DcpFlagged $duplicate[0] | Should -Be @('ENTRA_ID_GOVERNANCE')
    }
    It 'Microsoft 365 E3 + <Suite> + Entra ID P2 with E1-shaped use: 255 moves the E3 that supplies the Suite''s P1 base, so the P2 stays as the base and the row is 255''s 371.64 alone' -ForEach @(
        @{ Suite = 'ENTRA_SUITE' }
        @{ Suite = 'Microsoft_Entra_Suite' }
    ) {
        $run = Get-DcpPersonRun -Key "p6-moved-$Suite" -Skus @('SPE_E3', $Suite, 'AAD_PREMIUM_P2')
        (Get-DcpCards $run 'DUPLICATE').Count | Should -Be 0
        $note = Get-DcpCards $run 'DUPLICATE_NOTE'
        $note.Count | Should -Be 1
        Assert-DcpSaving $note[0] 0d $Suite
        $note[0].Metadata['KeptWithMovedPlan'] | Should -Be @('AAD_PREMIUM_P2')
        $note[0].Metadata.ContainsKey('EntraBaseSupplier') | Should -BeFalse
        Assert-DcpRowMoney $run.Row 371.64d $Suite
    }
}

Describe 'P7 -- a booked move of the suite that makes a license a duplicate withdraws 070''s claim on that license (register item 36) -- 2026-12-30' {
    BeforeAll {
        function script:Get-DcpPersonRun {
            param([string]$Key, [string[]]$Skus, [hashtable]$More = @{})
            return Get-DcpRun -Key $Key -Spec (@{ Skus = $Skus; Mailbox = 'UserMailbox'; Active = $true } + $More)
        }
    }
    It 'Microsoft 365 E3 + <Name>, E1-shaped use<Scope>: 255 books 371.64, the <Name> stays with Office 365 E1 and 070 counts nothing for it -- the row is 371.64 (was <Was>)' -ForEach @(
        @{ Name = 'Enterprise Mobility + Security E3'; Scope = ''; Key = 'p7-ems'; Skus = @('SPE_E3', 'EMS'); Kept = 'EMS'; Was = '502.68'; More = @{} }
        @{ Name = 'Microsoft Entra ID P1'; Scope = ''; Key = 'p7-p1'; Skus = @('SPE_E3', 'AAD_PREMIUM'); Kept = 'AAD_PREMIUM'; Was = '448.56'; More = @{} }
        @{ Name = 'Intune'; Scope = ''; Key = 'p7-intune'; Skus = @('SPE_E3', 'INTUNE_A'); Kept = 'INTUNE_A'; Was = '454.44'; More = @{} }
        @{ Name = 'Enterprise Mobility + Security E3'; Scope = ', Conditional Access in scope'; Key = 'p7-ca'; Skus = @('SPE_E3', 'EMS'); Kept = 'EMS'; Was = '425.76'; More = @{ Ca = $true } }
    ) {
        $run = Get-DcpPersonRun -Key $Key -Skus $Skus -More $More
        $move = Get-DcpCards $run 'E3_TO_E1'
        $move.Count | Should -Be 1
        Assert-DcpSaving $move[0] 371.64d $Key
        (Get-DcpCards $run 'DUPLICATE').Count | Should -Be 0
        $note = Get-DcpCards $run 'DUPLICATE_NOTE'
        $note.Count | Should -Be 1
        Assert-DcpSaving $note[0] 0d $Key
        $note[0].Confidence | Should -Be 'Review'
        $note[0].Category | Should -Be 'Duplicate Review'
        $note[0].Priority | Should -Be 282
        $note[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'a license that stays is claimed by no card'
        $note[0].Metadata.ContainsKey('CoveredBy') | Should -BeFalse
        $note[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $note[0].Metadata['KeptWithMovedPlan'] | Should -Be @($Kept)
        $note[0].Text | Should -BeExactly "$Name is redundant only while Microsoft 365 E3 stays on this account. The assessment that proposes moving Microsoft 365 E3 to Office 365 E1 keeps it with the new plan, because Office 365 E1 does not cover what Microsoft 365 E3 covers today. No saving is counted for it here."
        $run.Row.'Savings Breakdown' | Should -Be 'E3_TO_E1=371.64'
        Assert-DcpRowMoney $run.Row 371.64d $Key
    }
    It 'with Conditional Access in scope the EMS that stays supplies Entra ID P1: 255 nets no replacement and says another license provides it' {
        $run = Get-DcpPersonRun -Key 'p7-ca' -Skus @('SPE_E3', 'EMS') -More @{ Ca = $true }
        $move = (Get-DcpCards $run 'E3_TO_E1')[0]
        $move.Text | Should -BeLike '*Another license on this account already provides Microsoft Entra ID P1*'
        $move.Text | Should -Not -BeLike '*has been netted out*'
    }
    It 'the short summary of the EUR 0 note and of a taken-over card never says the audit could not establish which license supplies a service' {
        if (-not (Get-Module AssessmentText)) { Import-Module (Join-Path $script:dcpRoot 'modules\AssessmentText.psm1') -DisableNameChecking }
        $say = { param($Run, $Card) & (Get-Module AssessmentText) { param($c, $r, $w) Get-LoaFindingText -Context $c -Recommendation $r -Ordinal 1 -Row $w -ReportPeriod 'D90' -Evidence @{} } $Run.Seat.Ctx $Card $Run.Row }
        $run = Get-DcpPersonRun -Key 'p7-ems' -Skus @('SPE_E3', 'EMS')
        $note = (Get-DcpCards $run 'DUPLICATE_NOTE')[0]
        $text = (& $say $run $note | Out-String)
        $text | Should -Not -BeNullOrEmpty
        $text | Should -Not -Match 'could not establish which license supplies'
        $text | Should -Match 'Check the conditions in the Duplicate Review finding before considering any change\.'
        $two = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('Microsoft_365_E3_(no_Teams)', 'Office_365_E3_(no_Teams)') -Mailbox UserMailbox -Active -NoTeams)
        $taken = @(Get-DcpCards $two 'E3_TO_E1' | Where-Object { $_.Metadata.ContainsKey('TakenOverBy') })
        $taken.Count | Should -Be 1
        $takenText = (& $say $two $taken[0] | Out-String)
        $takenText | Should -Not -Match 'Consider (a move|moving) to Office 365 E1'
        $takenText | Should -Not -BeNullOrEmpty
        $takenText | Should -Not -Match 'could not establish which license supplies'
    }
    # Review of 2026-12-31: 070 names the biggest suite as the provider of every license it covers. Where a license that STAYS covers the claimed one too, the claim is not
    # withdrawn with the suite: it stays, under the provider that stays.
    It 'Microsoft 365 E3 + EMS E3 + Entra ID P1: the EMS stays with Office 365 E1 and still includes Entra ID P1, so 070 keeps the P1 (76.92) under the EMS -- the row is 448.56' {
        $script:dcpSku.SuiteIncludes['EMS'] | Should -Contain 'AAD_PREMIUM'
        $run = Get-DcpPersonRun -Key 'p7-ems-p1' -Skus @('SPE_E3', 'EMS', 'AAD_PREMIUM')
        $move = Get-DcpCards $run 'E3_TO_E1'
        $move.Count | Should -Be 1
        Assert-DcpSaving $move[0] 371.64d 'the move'
        $move[0].Metadata.ContainsKey('PendingKeptDuplicates') | Should -BeFalse -Because 'the working key leaves the card when it is settled'
        (Get-DcpCards $run 'DUPLICATE_NOTE').Count | Should -Be 0
        $duplicate = Get-DcpCards $run 'DUPLICATE'
        $duplicate.Count | Should -Be 1
        Assert-DcpSaving $duplicate[0] 76.92d 'the P1 that the EMS still covers'
        Get-DcpFlagged $duplicate[0] | Should -Be @('AAD_PREMIUM')
        $duplicate[0].Metadata['CoveredBy']['AAD_PREMIUM'] | Should -Be 'EMS'
        $duplicate[0].Metadata['CoveredBy'].ContainsKey('EMS') | Should -BeFalse
        $duplicate[0].Metadata['KeptWithMovedPlan'] | Should -Be @('EMS')
        $duplicate[0].Text | Should -BeLike 'Redundant with suite: Microsoft Entra ID P1 (included in Enterprise Mobility + Security E3). *'
        $duplicate[0].Text | Should -Not -BeLike '*included in Microsoft 365 E3*' -Because 'the Microsoft 365 E3 is the license the other card moves away'
        $duplicate[0].Text | Should -BeLike '* Enterprise Mobility + Security E3 stays with the plan another assessment for this account proposes (Office 365 E1)*'
        Assert-DcpRowMoney $run.Row 448.56d 'E3 + EMS + P1'
    }
    It '(control) the same three licenses with Entra ID P1 switched off on the EMS: nothing that stays covers the P1, so both stay and 070 counts nothing (371.64)' {
        $seat = New-DcpSeat -Skus @('SPE_E3', 'EMS', 'AAD_PREMIUM') -Mailbox UserMailbox -Active
        $off = [System.Collections.Generic.HashSet[string]]::new([string[]]@('AAD_PREMIUM'), [StringComparer]::OrdinalIgnoreCase)
        $seat.Tenant.UserLicenseOffTokensMap = @{ $seat.Ctx.UPN = @{ EMS = $off } }
        $run = Invoke-DcpSet -Seat $seat
        Assert-DcpSaving (Get-DcpCards $run 'E3_TO_E1')[0] 371.64d 'the move'
        (Get-DcpCards $run 'DUPLICATE').Count | Should -Be 0
        $note = Get-DcpCards $run 'DUPLICATE_NOTE'
        $note.Count | Should -Be 1
        @($note[0].Metadata['KeptWithMovedPlan'] | Sort-Object) | Should -Be @('AAD_PREMIUM', 'EMS')
        Assert-DcpRowMoney $run.Row 371.64d 'E3 + EMS with its P1 off + P1'
    }
    It 'a provider that stays is asked only with the account: <Case> -> kept <Kept>, under another provider <Moved>' -ForEach @(
        @{ Case = 'the EMS stays and covers the P1'; Held = @('SPE_E3', 'EMS', 'AAD_PREMIUM'); Claimed = @{ EMS = 'SPE_E3'; AAD_PREMIUM = 'SPE_E3' }; Kept = 'EMS'; Moved = 'AAD_PREMIUM=EMS' }
        @{ Case = 'no account is passed'; Held = $null; Claimed = @{ EMS = 'SPE_E3'; AAD_PREMIUM = 'SPE_E3' }; Kept = 'AAD_PREMIUM,EMS'; Moved = '' }
        @{ Case = 'the only other cover is a Teams Rooms license'; Held = @('SPE_E3', 'Microsoft_Teams_Rooms_Pro', 'AAD_PREMIUM'); Claimed = @{ AAD_PREMIUM = 'SPE_E3' }; Kept = 'AAD_PREMIUM'; Moved = '' }
        @{ Case = 'the only other cover is the Entra Suite'; Held = @('SPE_E3', 'ENTRA_SUITE', 'AAD_PREMIUM'); Claimed = @{ AAD_PREMIUM = 'SPE_E3' }; Kept = 'AAD_PREMIUM'; Moved = '' }
        @{ Case = 'the other cover is itself claimed by a booked card'; Held = @('SPE_E3', 'EMS', 'AAD_PREMIUM'); Claimed = @{ AAD_PREMIUM = 'SPE_E3' }; Kept = 'AAD_PREMIUM'; Moved = ''; AlsoClaimed = 'EMS' }
    ) {
        $script:dcpSku.SuiteIncludes['Microsoft_Teams_Rooms_Pro'] | Should -Contain 'AAD_PREMIUM'
        $script:dcpSku.SuiteIncludes['ENTRA_SUITE'] | Should -Contain 'AAD_PREMIUM'
        $card = New-DcpDuplicate -CoveredBy $Claimed -Savings 100d
        $card.Metadata['ClaimHits'] = [ordered]@{}
        foreach ($sku in $Claimed.Keys) { $card.Metadata['ClaimHits'][$sku] = "$(Resolve-SkuFriendlyName $sku) (included in Microsoft 365 E3)" }
        $priors = New-DcpPriorSet $card
        if ($AlsoClaimed) {
            $other = [Recommendation]::new(); $other.Tag = 'INACTIVE_ADDON'; $other.Savings = 10d; $other.Tier = 2; $other.Metadata = @{ FlaggedSkus = [string[]]@($AlsoClaimed) }
            $priors['INACTIVE_ADDON'] = [System.Collections.Generic.List[Recommendation]]::new(); $priors['INACTIVE_ADDON'].Add($other)
        }
        $gotMoved = @{}
        $more = @{}
        if ($null -ne $Held) { $more = @{ Ctx = [pscustomobject]@{ UPN = 'p@contoso.test'; SkuList = [string[]]$Held }; Tenant = @{}; Reattributed = $gotMoved } }
        $gotKept = Get-LoaDuplicateClaimsOnMovedSuite -PriorResults $priors -MovedSku 'SPE_E3' -TargetSku 'STANDARDPACK' -SkuData $script:dcpSku @more
        (@($gotKept | Sort-Object) -join ',') | Should -Be $Kept
        (@($gotMoved.Keys | Sort-Object | ForEach-Object { "$_=$($gotMoved[$_])" }) -join ',') | Should -Be $Moved
    }
    It 'a claim that waits for a plan to be switched back on is never handed to another provider (its sentence is not the plain form)' {
        $card = New-DcpDuplicate -CoveredBy @{ AAD_PREMIUM = 'SPE_E3' } -Savings 76.92d
        $card.Metadata['ClaimHits'] = [ordered]@{ AAD_PREMIUM = 'Microsoft Entra ID P1 (included in Microsoft 365 E3, whose Microsoft Entra ID P1 plan is switched off for this user)' }
        $moved = @{}
        $kept = Get-LoaDuplicateClaimsOnMovedSuite -PriorResults (New-DcpPriorSet $card) -MovedSku 'SPE_E3' -TargetSku 'STANDARDPACK' -SkuData $script:dcpSku -Ctx ([pscustomobject]@{ UPN = 'p@contoso.test'; SkuList = [string[]]@('SPE_E3', 'EMS', 'AAD_PREMIUM') }) -Tenant @{} -Reattributed $moved
        ($kept -join ',') | Should -Be 'AAD_PREMIUM'
        $moved.Count | Should -Be 0
    }
    # 070's sentences about ONE claimed license leave the card with that license's claim (review of 2026-12-31).
    It 'a reduced duplicate card drops the switch-on sentence of the license that stays and keeps the other license''s (<Case>)' -ForEach @(
        @{ Case = 'the only switch-on license stays'; Plans = [ordered]@{ AAD_PREMIUM = @('Microsoft Entra ID P1') }; Before = ' Switch that plan back on before removing Microsoft Entra ID P1, which provides the service until then.'; After = '' }
        @{ Case = 'one of two switch-on licenses stays'; Plans = [ordered]@{ AAD_PREMIUM = @('Microsoft Entra ID P1'); INTUNE_A = @('Intune') }; Before = ' Switch those plans back on before removing Microsoft Entra ID P1 and Intune, which provide those services until then.'; After = ' Switch that plan back on before removing Intune, which provides the service until then.' }
    ) {
        $flagged = [string[]]@(@($Plans.Keys) + 'ENTERPRISEPACK')
        $card = [Recommendation]::new(); $card.Tag = 'DUPLICATE'; $card.Savings = 500d; $card.Tier = 2; $card.Confidence = 'Review'
        $hits = [ordered]@{}; foreach ($sku in $flagged) { $hits[$sku] = "$(Resolve-SkuFriendlyName $sku) (hit)" }
        $card.Text = "Redundant with suite: $(@($hits.Values) -join '; ').$Before The redundant SKU(s) may be candidates for removal. Annual overlap cost: $([char]0x20AC)500.00."
        $card.Metadata = @{ FlaggedSkus = $flagged; CoveredBy = @{}; ClaimHits = $hits; ClaimNotes = @{ SwitchOn = $Before; SwitchOnPlans = $Plans; Governance = '' } }
        Set-LoaDuplicateClaimKept -PriorResults (New-DcpPriorSet $card) -Skus @('AAD_PREMIUM') -MovedSku 'SPE_E3' -TargetSku 'STANDARDPACK'
        $card.Text | Should -Not -BeLike '*before removing Microsoft Entra ID P1*'
        $card.Text | Should -BeLike '* Microsoft Entra ID P1 stays with the plan another assessment for this account proposes (Office 365 E1)*'
        if ($After) { $card.Text | Should -BeLike "*).$After The redundant SKU(s)*" } else { $card.Text | Should -BeLike '*). The redundant SKU(s)*'; $card.Text | Should -Not -BeLike '*Switch th*' }
        $card.Metadata['ClaimNotes']['SwitchOn'] | Should -Be $After
    }
    It 'the switch-on sentence written again is 070''s own sentence for the licenses that are left' {
        $source = Get-Content -LiteralPath (Join-Path $script:dcpRoot 'scenarios\070-DuplicateDetection.ps1') -Raw
        $helper = Get-Content -LiteralPath (Join-Path $script:dcpRoot 'modules\Helpers.psm1') -Raw
        $source | Should -Match ([regex]::Escape('$switchOnNote070 = " Switch $planWord070 back on before removing $removeList070, which $provides070 $service070 until then."'))
        $helper | Should -Match ([regex]::Escape('$newSwitch = " Switch $planWord back on before removing $removeList, which $provides $service until then."'))
    }
    It 'a reduced duplicate card drops the Governance sentence about the standalone Entra ID P2 when that P2 stays (kept <Kept> -> sentence present <Present>)' -ForEach @(
        @{ Kept = 'AAD_PREMIUM_P2'; Present = $false }
        @{ Kept = 'EMS'; Present = $true }
    ) {
        $governance = ' The Microsoft Entra ID Governance license on this account keeps its Entra ID P1/P2 prerequisite through the Entra ID P2 that Microsoft 365 E5 already bundles, so removing the standalone P2 does not affect it.'
        $flagged = [string[]]@('AAD_PREMIUM_P2', 'EMS', 'ENTERPRISEPACK')
        $card = [Recommendation]::new(); $card.Tag = 'DUPLICATE'; $card.Savings = 500d; $card.Tier = 2; $card.Confidence = 'High'
        $hits = [ordered]@{}; foreach ($sku in $flagged) { $hits[$sku] = "$(Resolve-SkuFriendlyName $sku) (hit)" }
        $card.Text = "Redundant with suite: $(@($hits.Values) -join '; '). The redundant SKU(s) may be candidates for removal.$governance Annual overlap cost: $([char]0x20AC)500.00."
        $card.Metadata = @{ FlaggedSkus = $flagged; CoveredBy = @{}; ClaimHits = $hits; ClaimNotes = @{ SwitchOn = ''; SwitchOnPlans = [ordered]@{}; Governance = $governance } }
        Set-LoaDuplicateClaimKept -PriorResults (New-DcpPriorSet $card) -Skus @($Kept) -MovedSku 'SPE_E5' -TargetSku 'EXCHANGESTANDARD'
        $card.Text.Contains('so removing the standalone P2 does not affect it') | Should -Be $Present
    }
    # Second review of 2026-12-31: a standalone Entra ID P2 that stays claimed under another provider keeps the Governance sentence, which then has to name that provider.
    It 'the Governance sentence names the provider that stays when the standalone Entra ID P2 is claimed under it (<Case>)' -ForEach @(
        @{ Case = 'another license kept'; Flagged = @('AAD_PREMIUM_P2', 'EMSPREMIUM'); KeptSkus = @('EMSPREMIUM'); Form = 'bundles'; Want = 'provider' }
        @{ Case = 'nothing kept'; Flagged = @('AAD_PREMIUM_P2'); KeptSkus = @(); Form = 'bundles'; Want = 'provider' }
        @{ Case = 'a sentence in another form leaves the card'; Flagged = @('AAD_PREMIUM_P2'); KeptSkus = @(); Form = 'once'; Want = 'gone' }
    ) {
        $e5 = Resolve-SkuFriendlyName 'SPE_E5'; $ems = Resolve-SkuFriendlyName 'EMSPREMIUM'
        $governance = if ($Form -eq 'bundles') { " The Microsoft Entra ID Governance license on this account keeps its Entra ID P1/P2 prerequisite through the Entra ID P2 that $e5 already bundles, so removing the standalone P2 does not affect it." }
                      else { " Once $e5's Entra ID P2 plan is back on, the Microsoft Entra ID Governance license on this account keeps its Entra ID P1/P2 prerequisite through that plan, so removing the standalone P2 does not affect it." }
        $card = [Recommendation]::new(); $card.Tag = 'DUPLICATE'; $card.Savings = 500d; $card.Tier = 2; $card.Confidence = 'High'
        $hits = [ordered]@{}; foreach ($sku in $Flagged) { $hits[$sku] = "$(Resolve-SkuFriendlyName $sku) (included in $e5)" }
        $card.Text = "Redundant with suite: $(@($hits.Values) -join '; '). The redundant SKU(s) may be candidates for removal.$governance Annual overlap cost: $([char]0x20AC)500.00."
        $card.Metadata = @{ FlaggedSkus = [string[]]$Flagged; CoveredBy = @{ AAD_PREMIUM_P2 = 'SPE_E5' }; ClaimHits = $hits; ClaimNotes = @{ SwitchOn = ''; SwitchOnPlans = [ordered]@{}; Governance = $governance } }
        Set-LoaDuplicateClaimKept -PriorResults (New-DcpPriorSet $card) -Skus ([string[]]$KeptSkus) -MovedSku 'SPE_E5' -TargetSku 'EXCHANGESTANDARD' -Reattributed @{ AAD_PREMIUM_P2 = 'EMSPREMIUM' }
        $card.Tag | Should -Be 'DUPLICATE'
        $card.Metadata['FlaggedSkus'] | Should -Contain 'AAD_PREMIUM_P2'
        $card.Metadata['CoveredBy']['AAD_PREMIUM_P2'] | Should -Be 'EMSPREMIUM'
        $card.Text | Should -Match ([regex]::Escape("Microsoft Entra ID P2 (included in $ems)"))
        $card.Text | Should -Not -Match ([regex]::Escape($e5 + ' already bundles')) -Because 'the suite named there is the one the other card moves away'
        $card.Text | Should -Not -Match ([regex]::Escape("Once $e5"))
        if ($Want -eq 'provider') {
            $card.Text | Should -Match ([regex]::Escape("keeps its Entra ID P1/P2 prerequisite through the Entra ID P2 that $ems already bundles, so removing the standalone P2 does not affect it."))
            $card.Metadata['ClaimNotes']['Governance'] | Should -BeExactly $governance.Replace($e5, $ems)
        } else {
            $card.Text | Should -Not -Match 'so removing the standalone P2 does not affect it'
            $card.Metadata['ClaimNotes']['Governance'] | Should -Be ''
        }
    }
    It '070 stamps the two sentences and the plans each switch-on license waits for (Metadata.ClaimNotes), and a card with no such sentence stamps them empty' {
        $seat = New-DcpSeat -Skus @('SPE_E3', 'EMS') -Mailbox UserMailbox -Active
        $def = & (Join-Path $script:dcpRoot 'scenarios\070-DuplicateDetection.ps1')
        $card = @(& $def.Evaluate $seat.Ctx @{} $seat.Tenant | Where-Object { $null -ne $_ })[0]
        $card.Metadata['ClaimNotes'] | Should -BeOfType ([hashtable])
        $card.Metadata['ClaimNotes']['SwitchOn'] | Should -Be ''
        $card.Metadata['ClaimNotes']['Governance'] | Should -Be ''
        $card.Metadata['ClaimNotes']['SwitchOnPlans'].Count | Should -Be 0
        $off = [System.Collections.Generic.HashSet[string]]::new([string[]]@('AAD_PREMIUM'), [StringComparer]::OrdinalIgnoreCase)
        $held = New-DcpSeat -Skus @('SPE_E3', 'AAD_PREMIUM') -Mailbox UserMailbox -Active
        $held.Tenant.UserLicenseOffTokensMap = @{ $held.Ctx.UPN = @{ SPE_E3 = $off } }
        $waits = @(& $def.Evaluate $held.Ctx @{} $held.Tenant | Where-Object { $null -ne $_ })[0]
        $waits.Metadata['ClaimNotes']['SwitchOn'] | Should -BeLike ' Switch that plan back on before removing Microsoft Entra ID P1, which provides the service until then.'
        $waits.Text.Contains($waits.Metadata['ClaimNotes']['SwitchOn']) | Should -BeTrue
        @($waits.Metadata['ClaimNotes']['SwitchOnPlans'].Keys) | Should -Be @('AAD_PREMIUM')
    }
    It '(control) the same licenses where 255 books nothing (mailbox past 50 GB): 070''s claim on the EMS stands, 131.04' {
        $run = Get-DcpPersonRun -Key 'p7-control' -Skus @('SPE_E3', 'EMS') -More @{ MailboxMb = 60000 }
        (Get-DcpCards $run 'E3_TO_E1').Count | Should -Be 0
        (Get-DcpCards $run 'DUPLICATE_NOTE').Count | Should -Be 0
        $duplicate = Get-DcpCards $run 'DUPLICATE'
        $duplicate.Count | Should -Be 1
        Assert-DcpSaving $duplicate[0] 131.04d 'the control'
        Get-DcpFlagged $duplicate[0] | Should -Be @('EMS')
        Assert-DcpRowMoney $run.Row 131.04d 'the control'
    }
    It '(control) 255 shows the move at EUR 0 (Exchange data not verified): a move that is not booked withdraws nothing, and 070''s 131.04 stands' {
        $seat = New-DcpSeat -Skus @('SPE_E3', 'EMS') -Mailbox UserMailbox -Active
        $seat.Tenant.ExoConnected = $false; $seat.Tenant.ExoDataPopulated = $false
        $run = Invoke-DcpSet -Seat $seat
        $move = Get-DcpCards $run 'E3_TO_E1'
        $move.Count | Should -Be 1
        Assert-DcpSaving $move[0] 0d 'the unbooked move'
        $duplicate = Get-DcpCards $run 'DUPLICATE'
        $duplicate.Count | Should -Be 1
        Assert-DcpSaving $duplicate[0] 131.04d 'the unbooked move'
        Get-DcpFlagged $duplicate[0] | Should -Be @('EMS')
        (Get-DcpCards $run 'DUPLICATE_NOTE').Count | Should -Be 0
        Assert-DcpRowMoney $run.Row 131.04d 'the unbooked move'
    }
    It 'the Entra Suite''s base: the P2 is kept only when the moved license is the named supplier and the target carries no Entra ID P1 or P2 (moved <Moved>, target <Target> -> <Expected>)' -ForEach @(
        @{ Moved = 'SPE_E3'; Target = 'STANDARDPACK'; Expected = 'AAD_PREMIUM_P2' }
        @{ Moved = 'EMS'; Target = 'STANDARDPACK'; Expected = '' }
        @{ Moved = 'SPE_E3'; Target = 'SPE_E5'; Expected = '' }
        @{ Moved = 'SPE_E3'; Target = 'SPB'; Expected = '' }
    ) {
        $script:dcpSku.SuiteIncludes['SPE_E5'] | Should -Contain 'AAD_PREMIUM_P2'
        $script:dcpSku.SuiteIncludes['SPB'] | Should -Contain 'AAD_PREMIUM'
        $card = New-DcpDuplicate -CoveredBy @{ AAD_PREMIUM_P2 = 'ENTRA_SUITE' } -Savings 109.68d
        $card.Metadata['EntraBaseSupplier'] = 'SPE_E3'
        $kept = Get-LoaDuplicateClaimsOnMovedSuite -PriorResults (New-DcpPriorSet $card) -MovedSku $Moved -TargetSku $Target -SkuData $script:dcpSku
        ($kept -join ',') | Should -Be $Expected
    }
    It '256 hands on the claim a license that stays still covers: EMS is kept with the Exchange plan, Entra ID P1 stays claimed under the EMS' {
        $seat = New-DcpSeat -Skus @('Microsoft_365_E3_(no_Teams)', 'EMS', 'AAD_PREMIUM') -Mailbox UserMailbox -Active -NoTeams
        $card = New-DcpDuplicate -CoveredBy @{ EMS = 'Microsoft_365_E3_(no_Teams)'; AAD_PREMIUM = 'Microsoft_365_E3_(no_Teams)' } -Savings 207.96d
        $card.Metadata['ClaimHits'] = [ordered]@{ AAD_PREMIUM = 'Microsoft Entra ID P1 (included in Microsoft 365 E3 (no Teams))'; EMS = 'Enterprise Mobility + Security E3 (fully covered by Microsoft 365 E3 (no Teams))' }
        Resolve-SkuFriendlyName 'Microsoft_365_E3_(no_Teams)' | Should -Be 'Microsoft 365 E3 (no Teams)'
        $def = & (Join-Path $script:dcpRoot 'scenarios\256-ExoOnlyDowngrade.ps1')
        $found = @(& $def.Evaluate $seat.Ctx (New-DcpPriorSet $card) $seat.Tenant | Where-Object { $null -ne $_ })
        $found.Count | Should -Be 1
        $pending = $found[0].Metadata['PendingKeptDuplicates']
        $pending | Should -Not -BeNullOrEmpty
        @($pending['Skus']) | Should -Be @('EMS')
        $pending['Reattributed']['AAD_PREMIUM'] | Should -Be 'EMS'
    }
    It '256 with Conditional Access in scope: the EMS that stays supplies Entra ID P1, so the Exchange-only move nets no replacement (395.16, as without the policy)' {
        $seat = New-DcpSeat -Skus @('Microsoft_365_E3_(no_Teams)', 'EMS') -Mailbox UserMailbox -Active -NoTeams -Ca
        $card = New-DcpDuplicate -CoveredBy @{ EMS = 'Microsoft_365_E3_(no_Teams)' } -Savings 131.04d
        $def = & (Join-Path $script:dcpRoot 'scenarios\256-ExoOnlyDowngrade.ps1')
        $found = @(& $def.Evaluate $seat.Ctx (New-DcpPriorSet $card) $seat.Tenant | Where-Object { $null -ne $_ })
        $found.Count | Should -Be 1
        Assert-DcpSaving $found[0] 395.16d '256 with a policy in scope'
    }
    It 'a second E3 beside the moved one stays a duplicate: Microsoft 365 E3 + EMS + Office 365 E3 books the Office 365 E3 (330.96) and the move (371.64), and the EMS stays' {
        $run = Get-DcpPersonRun -Key 'p7-partial' -Skus @('SPE_E3', 'EMS', 'ENTERPRISEPACK')
        $duplicate = Get-DcpCards $run 'DUPLICATE'
        $duplicate.Count | Should -Be 1
        Assert-DcpSaving $duplicate[0] 330.96d 'the partial card'
        Get-DcpFlagged $duplicate[0] | Should -Be @('ENTERPRISEPACK')
        @($duplicate[0].Metadata['CoveredBy'].Keys) | Should -Be @('ENTERPRISEPACK')
        $duplicate[0].Metadata['KeptWithMovedPlan'] | Should -Be @('EMS')
        $duplicate[0].Text | Should -BeExactly "Redundant with suite: Office 365 E3 (fully covered by Microsoft 365 E3). The redundant SKU(s) may be candidates for removal. Enterprise Mobility + Security E3 stays with the plan another assessment for this account proposes (Office 365 E1), which does not cover what Microsoft 365 E3 covers today, and is not counted here. Annual overlap cost: $([char]0x20AC)330.96."
        Assert-DcpRowMoney $run.Row 702.60d 'the partial card'
    }
    It 'which claims a move keeps: provider <Provider>, target <Target>, card at <Savings> -> <Expected>' -ForEach @(
        @{ Provider = 'SPE_E3'; Target = 'STANDARDPACK'; Savings = 131.04d; Class = @('SPE_E3'); Expected = 'EMS' }
        @{ Provider = 'SPE_E5'; Target = 'STANDARDPACK'; Savings = 131.04d; Class = @('SPE_E3'); Expected = '' }
        @{ Provider = 'SPE_E3'; Target = 'STANDARDPACK'; Savings = 0; Class = @('SPE_E3'); Expected = '' }
        @{ Provider = 'SPE_E3'; Target = 'SPE_E5'; Savings = 131.04d; Class = @('SPE_E3'); Expected = '' }
        @{ Provider = 'SPE_E3'; Target = 'STANDARDPACK'; Savings = 131.04d; Class = @('SPE_E3', 'EMS'); Expected = '' }
        @{ Provider = 'SPE_E3'; Target = 'NO_SUCH_PLAN'; Savings = 131.04d; Class = @('SPE_E3'); Expected = 'EMS' }
    ) {
        $prior = New-DcpPriorSet (New-DcpDuplicate -CoveredBy @{ EMS = $Provider } -Savings $Savings)
        $kept = Get-LoaDuplicateClaimsOnMovedSuite -PriorResults $prior -MovedSku 'SPE_E3' -TargetSku $Target -SkuData $script:dcpSku -SuiteClass $Class
        , $kept | Should -BeOfType ([string[]])
        ($kept -join ',') | Should -Be $Expected
    }
    It 'a license the target names is still covered after the move: a standalone Teams license beside Microsoft 365 E3 stays a duplicate when the E3 goes to Office 365 E1' {
        $script:dcpSku.SuiteIncludes['STANDARDPACK'] | Should -Contain 'TEAMS1'
        $prior = New-DcpPriorSet (New-DcpDuplicate -CoveredBy @{ TEAMS1 = 'SPE_E3'; EMS = 'SPE_E3' } -Savings 200)
        $kept = Get-LoaDuplicateClaimsOnMovedSuite -PriorResults $prior -MovedSku 'SPE_E3' -TargetSku 'STANDARDPACK' -SkuData $script:dcpSku
        ($kept -join ',') | Should -Be 'EMS'
    }
    It 'withdrawing one of two claims prices the card again over what remains and leaves the other claim whole' {
        $card = New-DcpDuplicate -CoveredBy @{ EMS = 'SPE_E3'; VISIOCLIENT = 'SPE_E3' } -Savings 287.04d
        $prior = New-DcpPriorSet $card
        Set-LoaDuplicateClaimKept -PriorResults $prior -Skus @('EMS') -MovedSku 'SPE_E3' -TargetSku 'STANDARDPACK'
        $card.Tag | Should -Be 'DUPLICATE'
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be 156.00d
        Get-DcpFlagged $card | Should -Be @('VISIOCLIENT')
        $card.Text | Should -BeExactly "Redundant with suite: VISIOCLIENT (fully covered by SPE_E3). The redundant SKU(s) may be candidates for removal. Enterprise Mobility + Security E3 stays with the plan another assessment for this account proposes (Office 365 E1), which does not cover what Microsoft 365 E3 covers today, and is not counted here. Annual overlap cost: $([char]0x20AC)156.00."
        $prior.ContainsKey('DUPLICATE') | Should -BeTrue
        $prior.ContainsKey('DUPLICATE_NOTE') | Should -BeFalse
    }
    It 'withdrawing every claim files the card under the note tag, so a later card reads no duplicate removal' {
        $card = New-DcpDuplicate -CoveredBy @{ EMS = 'SPE_E3' } -Savings 131.04d -Tag 'DUPLICATE_REVIEW'
        $prior = New-DcpPriorSet $card
        Set-LoaDuplicateClaimKept -PriorResults $prior -Skus @('EMS') -MovedSku 'SPE_E3' -TargetSku 'STANDARDPACK'
        $card.Tag | Should -Be 'DUPLICATE_NOTE'
        $prior.ContainsKey('DUPLICATE_REVIEW') | Should -BeFalse
        @($prior['DUPLICATE_NOTE']).Count | Should -Be 1
        Test-SkuClaimedByPrior -PriorResults $prior -Tags @('DUPLICATE', 'DUPLICATE_REVIEW', 'DUPLICATE_NOTE') -Sku 'EMS' | Should -BeFalse
    }
    It 'no kept license, no change: the card is left as 070 wrote it' {
        $card = New-DcpDuplicate -CoveredBy @{ EMS = 'SPE_E3' } -Savings 131.04d
        $before = $card.Text
        Set-LoaDuplicateClaimKept -PriorResults (New-DcpPriorSet $card) -Skus @() -MovedSku 'SPE_E3' -TargetSku 'STANDARDPACK'
        Set-LoaDuplicateClaimKept -PriorResults (New-DcpPriorSet $card) -Skus @('VISIOCLIENT') -MovedSku 'SPE_E3' -TargetSku 'STANDARDPACK'
        $card.Savings | Should -Be 131.04d
        $card.Text | Should -BeExactly $before
        Get-DcpFlagged $card | Should -Be @('EMS')
    }
    It '256''s own Evaluate on a mail-only Microsoft 365 E3 (no Teams) + EMS seat beside 070''s card: a booked Exchange-only move withdraws the claim on the EMS' {
        $seat = New-DcpSeat -Skus @('Microsoft_365_E3_(no_Teams)', 'EMS') -Mailbox UserMailbox -Active -NoTeams
        $card = New-DcpDuplicate -CoveredBy @{ EMS = 'Microsoft_365_E3_(no_Teams)' } -Savings 131.04d
        $def = & (Join-Path $script:dcpRoot 'scenarios\256-ExoOnlyDowngrade.ps1')
        $prior = New-DcpPriorSet $card
        $cards = @(& $def.Evaluate $seat.Ctx $prior $seat.Tenant | Where-Object { $null -ne $_ })
        $cards.Count | Should -Be 1
        $cards[0].Savings | Should -BeGreaterThan 0 -Because 'the withdrawal follows a booked move only'
        $card.Tag | Should -Be 'DUPLICATE' -Because 'the scenario only asks; the engine settles it after its hold steps'
        Complete-LoaMoveClaim -Rec $cards[0] -PriorResults $prior | Should -BeTrue
        $cards[0].Metadata.ContainsKey('PendingKeptDuplicates') | Should -BeFalse
        $card.Tag | Should -Be 'DUPLICATE_NOTE'
        $card.Savings | Should -Be 0
        $card.Metadata['KeptWithMovedPlan'] | Should -Be @('EMS')
        $card.Text | Should -BeLike '*moving Microsoft 365 E3 (no Teams) to Exchange Online (Plan 1) keeps it with the new plan*'
    }
    It '(control) 256 beside the same card on a seat where it books nothing (no mail read or sent): the claim stands' {
        $seat = New-DcpSeat -Skus @('Microsoft_365_E3_(no_Teams)', 'EMS') -Mailbox UserMailbox -Active -NoTeams
        $seat.Ctx.EmailTotal = 0
        $card = New-DcpDuplicate -CoveredBy @{ EMS = 'Microsoft_365_E3_(no_Teams)' } -Savings 131.04d
        $def = & (Join-Path $script:dcpRoot 'scenarios\256-ExoOnlyDowngrade.ps1')
        $cards = @(& $def.Evaluate $seat.Ctx (New-DcpPriorSet $card) $seat.Tenant | Where-Object { $null -ne $_ })
        @($cards | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0
        $card.Tag | Should -Be 'DUPLICATE'
        $card.Savings | Should -Be 131.04d
    }
}

# Register item 38 (owner decision 2026-12-30, relayed): 255 and 090 pick the first suite 070 has not put forward; 256, which runs last, takes a suite over only where it books MORE
# than the 255 or 090 card on that suite, and that card then becomes a EUR 0 note. Where 256 books less or nothing, the earlier card keeps its saving.
Describe 'P8 -- one suite is counted once between 255, 090 and 256, whatever the order of the license list (register item 38) -- 2026-12-30' {
    BeforeAll {
        $script:dcpP8Mail = @{ Mailbox = 'UserMailbox'; Active = $true; NoTeams = $true }
        function script:Assert-DcpTakenOver {
            param($Card, [string]$Where)
            $Card | Should -Not -BeNullOrEmpty -Because "$Where : the earlier card is still filed, as a note"
            $Card.Savings | Should -Be 0
            $Card.Tier | Should -Be 2 -Because 'a Tier-1 card at 0 is filled with the whole annual cost by the row builder'
            $Card.Confidence | Should -Be 'Review'
            $Card.Priority | Should -Be 282 -Because 'a note must not win the row from the card that books'
            $Card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
            $Card.Metadata.ContainsKey('SwapTargetSku') | Should -BeFalse
            $Card.Metadata['RemediationIneligible'] | Should -BeTrue
            $Card.Metadata['TakenOverBy'] | Should -Be 'EXO_ONLY_DOWNGRADE'
            $Card.Text | Should -BeLike '*is also assessed for a move to a standalone Exchange Online plan, which saves more than the change considered here.*'
            $Card.Text | Should -Not -Match 'Potential|would save|/mo|/yr'
        }
        function script:Assert-DcpOneClaimPerLicense {
            param($Run)
            $claimed = @($Run.Recs | Where-Object { $_.Savings -gt 0 } | ForEach-Object { Get-DcpFlagged $_ })
            $claimed.Count | Should -BeGreaterThan 0
            @($claimed | Group-Object | Where-Object { $_.Count -gt 1 }).Count | Should -Be 0 -Because "no license is claimed twice ($($claimed -join ', '))"
        }
    }

    It 'two E3 suites without Teams, mail only, in the order <Order>: 070 removes the Office 365 E3 and 256 moves the Microsoft 365 E3, row 632.64' -ForEach @(
        @{ Order = 'Microsoft 365 first'; Skus = @('Microsoft_365_E3_(no_Teams)', 'Office_365_E3_(no_Teams)') }
        @{ Order = 'Office 365 first'; Skus = @('Office_365_E3_(no_Teams)', 'Microsoft_365_E3_(no_Teams)') }
    ) {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus $Skus @script:dcpP8Mail)
        $dup = @(Get-DcpCards $run 'DUPLICATE')[0]
        Assert-DcpSaving -Rec $dup -Amount 237.48d -Where "the Office 365 E3 ($Order)"
        Get-DcpFlagged $dup | Should -Be @('Office_365_E3_(no_Teams)')
        $exo = @(Get-DcpCards $run 'EXO_ONLY_DOWNGRADE')
        $exo.Count | Should -Be 1
        Assert-DcpSaving -Rec $exo[0] -Amount 395.16d -Where "the Microsoft 365 E3 to an Exchange plan ($Order)"
        Get-DcpFlagged $exo[0] | Should -Be @('Microsoft_365_E3_(no_Teams)')
        $exo[0].Metadata.ContainsKey('PendingTakeOver') | Should -BeFalse -Because 'working data leaves the card in the engine'
        $exo[0].Metadata.ContainsKey('TakeOverTargetSku') | Should -BeFalse
        Assert-DcpTakenOver -Card (@(Get-DcpCards $run 'E3_TO_E1')[0]) -Where $Order
        (Get-DcpBreakdown $run.Row).Contains('E3_TO_E1') | Should -BeFalse
        Assert-DcpOneClaimPerLicense $run
        Assert-DcpRowMoney $run.Row 632.64d "two no-Teams E3 suites, mail only ($Order)"
    }

    It 'Microsoft 365 E3 and Office 365 E3 with Teams, mail only, in the order <Order>: 256 takes the Microsoft 365 E3 over from 090, row 765.00' -ForEach @(
        @{ Order = 'Microsoft 365 first'; Skus = @('SPE_E3', 'ENTERPRISEPACK') }
        @{ Order = 'Office 365 first'; Skus = @('ENTERPRISEPACK', 'SPE_E3') }
    ) {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus $Skus @script:dcpP8Mail)
        $dup = @(Get-DcpCards $run 'DUPLICATE')[0]
        Assert-DcpSaving -Rec $dup -Amount 330.96d -Where "the Office 365 E3 ($Order)"
        Get-DcpFlagged $dup | Should -Be @('ENTERPRISEPACK')
        $exo = @(Get-DcpCards $run 'EXO_ONLY_DOWNGRADE')
        $exo.Count | Should -Be 1
        Assert-DcpSaving -Rec $exo[0] -Amount 434.04d -Where "the Microsoft 365 E3 to an Exchange plan ($Order)"
        Get-DcpFlagged $exo[0] | Should -Be @('SPE_E3')
        Assert-DcpTakenOver -Card (@(Get-DcpCards $run 'TEAMS_UNBUNDLING')[0]) -Where $Order
        @(Get-DcpCards $run 'E3_TO_E1').Count | Should -Be 0
        (Get-DcpBreakdown $run.Row).Contains('TEAMS_UNBUNDLING') | Should -BeFalse
        Assert-DcpOneClaimPerLicense $run
        Assert-DcpRowMoney $run.Row 765.00d "E3 suites with Teams, mail only ($Order)"
    }

    It 'the same two no-Teams suites on an account that uses Teams, in the order <Order>: 255 moves the Microsoft 365 E3 that 070 leaves, row 604.08' -ForEach @(
        @{ Order = 'Microsoft 365 first'; Skus = @('Microsoft_365_E3_(no_Teams)', 'Office_365_E3_(no_Teams)') }
        @{ Order = 'Office 365 first'; Skus = @('Office_365_E3_(no_Teams)', 'Microsoft_365_E3_(no_Teams)') }
    ) {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus $Skus -Mailbox UserMailbox -Active)
        $move = @(Get-DcpCards $run 'E3_TO_E1')
        $move.Count | Should -Be 1
        Assert-DcpSaving -Rec $move[0] -Amount 366.60d -Where "the Microsoft 365 E3 to Office 365 E1 ($Order)"
        Get-DcpFlagged $move[0] | Should -Be @('Microsoft_365_E3_(no_Teams)')
        @(Get-DcpCards $run 'EXO_ONLY_DOWNGRADE').Count | Should -Be 0 -Because 'the account is not mail only'
        Assert-DcpOneClaimPerLicense $run
        Assert-DcpRowMoney $run.Row 604.08d "two no-Teams E3 suites with Teams use ($Order)"
    }

    It '(control) two suites, mail only, 5 GB stored in OneDrive: 256 cannot book the take-over, so 255 keeps its license and its 366.60 beside 070''s removal of the other suite' {
        $seat = New-DcpSeat -Skus @('Microsoft_365_E3_(no_Teams)', 'Office_365_E3_(no_Teams)') @script:dcpP8Mail
        $seat.Ctx.ODUsedBytes = [long](5GB); $seat.Ctx.ODStorageMB = 5120
        $run = Invoke-DcpSet -Seat $seat
        $duplicate = @(Get-DcpCards $run 'DUPLICATE')
        $duplicate.Count | Should -Be 1 -Because 'without 070''s claim on a second suite 256 returns before it reads the OneDrive'
        Get-DcpFlagged $duplicate[0] | Should -Be @('Office_365_E3_(no_Teams)')
        $move = @(Get-DcpCards $run 'E3_TO_E1')
        $move.Count | Should -Be 1
        Assert-DcpSaving -Rec $move[0] -Amount 366.60d -Where 'the move to Office 365 E1, which keeps OneDrive'
        $move[0].Priority | Should -Be 255
        $move[0].Metadata.ContainsKey('TakenOverBy') | Should -BeFalse
        Get-DcpFlagged $move[0] | Should -Be @('Microsoft_365_E3_(no_Teams)')
        @(Get-DcpCards $run 'EXO_ONLY_DOWNGRADE').Count | Should -Be 0 -Because 'a card at EUR 0 takes nothing over and is not written beside the booked move'
        # The mechanism: the same seat with an empty OneDrive is taken over by 256.
        $empty = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('Microsoft_365_E3_(no_Teams)', 'Office_365_E3_(no_Teams)') @script:dcpP8Mail)
        @(Get-DcpCards $empty 'EXO_ONLY_DOWNGRADE' | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 1 -Because 'the stored OneDrive data is what stops the take-over above'
        @(Get-DcpCards $empty 'E3_TO_E1')[0].Metadata.ContainsKey('TakenOverBy') | Should -BeTrue
    }

    # Owner, 2026-12-30 (decision 15, answer B): the take-over is limited to accounts where 070 put a second suite forward. The general rule is register item 54.
    It '(control) one mail-only <Suite> and no second suite: the earlier <Tag> card keeps it at <Amount>, as before, and 256 writes nothing' -ForEach @(
        @{ Suite = 'Microsoft_365_E3_(no_Teams)'; Amount = '366.60'; Tag = 'E3_TO_E1' }
        @{ Suite = 'SPE_E3'; Amount = '38.88'; Tag = 'TEAMS_UNBUNDLING' }
        @{ Suite = 'ENTERPRISEPACK'; Amount = '93.48'; Tag = 'TEAMS_UNBUNDLING' }
        @{ Suite = 'SPE_E5'; Amount = '93.48'; Tag = 'TEAMS_UNBUNDLING' }
    ) {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @($Suite) @script:dcpP8Mail)
        $money = [decimal]::Parse($Amount, [cultureinfo]::InvariantCulture)
        $earlier = @(Get-DcpCards $run $Tag)
        $earlier.Count | Should -Be 1
        Assert-DcpSaving -Rec $earlier[0] -Amount $money -Where "mail-only $Suite"
        $earlier[0].Metadata.ContainsKey('TakenOverBy') | Should -BeFalse
        @(Get-DcpCards $run 'EXO_ONLY_DOWNGRADE').Count | Should -Be 0
        Assert-DcpRowMoney $run.Row $money "mail-only $Suite"
    }

    It 'the two no-Teams suites with EMS E3, mail only: the sentence about the EMS that stays names the plan of the card that now owns the suite' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('Microsoft_365_E3_(no_Teams)', 'Office_365_E3_(no_Teams)', 'EMS') @script:dcpP8Mail)
        $dup = @(Get-DcpCards $run 'DUPLICATE')[0]
        Get-DcpFlagged $dup | Should -Be @('Office_365_E3_(no_Teams)')
        $dup.Metadata['KeptWithMovedPlan'] | Should -Be @('EMS')
        $dup.Text | Should -BeLike '*stays with the plan another assessment for this account proposes (Exchange Online (Plan 1)), which does not cover*'
        $dup.Text | Should -Not -BeLike '*proposes (Office 365 E1*'
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'EXO_ONLY_DOWNGRADE')[0]) -Amount 395.16d -Where 'the Microsoft 365 E3 to an Exchange plan'
        Assert-DcpRowMoney $run.Row 632.64d 'two no-Teams suites with EMS E3, mail only'
    }

    It 'Office 365 E5 without audio conferencing beside Office 365 E5, EMS E5 and Windows E5, mail only: the E5 that stays goes to an Exchange plan once, row 1,001.76' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('ENTERPRISEPREMIUM_NOPSTNCONF', 'ENTERPRISEPREMIUM', 'EMSPREMIUM', 'WIN10_VDA_E5') @script:dcpP8Mail)
        Get-DcpFlagged (@(Get-DcpCards $run 'DUPLICATE')[0]) | Should -Be @('ENTERPRISEPREMIUM_NOPSTNCONF')
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'EXO_ONLY_DOWNGRADE')[0]) -Amount 479.88d -Where 'the Office 365 E5 that stays'
        Assert-DcpTakenOver -Card (@(Get-DcpCards $run 'TEAMS_UNBUNDLING')[0]) -Where 'Office 365 E5'
        Assert-DcpOneClaimPerLicense $run
        Assert-DcpRowMoney $run.Row 1001.76d 'Office 365 E5 pair, mail only'
        [decimal]$run.Row.($script:dcpMoney) | Should -BeLessOrEqual ([decimal]$run.Seat.Ctx.AnnualCost)
    }

    It '256''s own Evaluate beside a <Tag> card on <Flagged> at <Savings>, 070''s claim on <Second>: <Cards> card(s), take-over asked: <Asked>' -ForEach @(
        @{ Tag = 'E3_TO_E1'; Flagged = 'Microsoft_365_E3_(no_Teams)'; Savings = '366.60'; Second = 'Office_365_E3_(no_Teams)'; Cards = 1; Asked = $true }
        @{ Tag = 'E3_TO_E1'; Flagged = 'Microsoft_365_E3_(no_Teams)'; Savings = '366.60'; Second = 'none'; Cards = 0; Asked = $false }
        @{ Tag = 'E3_TO_E1'; Flagged = 'Microsoft_365_E3_(no_Teams)'; Savings = '366.60'; Second = 'VISIOCLIENT'; Cards = 0; Asked = $false }
        @{ Tag = 'E3_TO_E1'; Flagged = 'Microsoft_365_E3_(no_Teams)'; Savings = '395.16'; Second = 'Office_365_E3_(no_Teams)'; Cards = 0; Asked = $false }
        @{ Tag = 'E3_TO_E1'; Flagged = 'Microsoft_365_E3_(no_Teams)'; Savings = '400.00'; Second = 'Office_365_E3_(no_Teams)'; Cards = 0; Asked = $false }
        @{ Tag = 'TEAMS_UNBUNDLING'; Flagged = 'Microsoft_365_E3_(no_Teams)'; Savings = '38.88'; Second = 'Office_365_E3_(no_Teams)'; Cards = 1; Asked = $true }
        @{ Tag = 'TEAMS_UNBUNDLING'; Flagged = 'Microsoft_365_E3_(no_Teams)'; Savings = '38.88'; Second = 'none'; Cards = 0; Asked = $false }
        @{ Tag = 'TEAMS_UNBUNDLING'; Flagged = 'Microsoft_365_E3_(no_Teams)'; Savings = '500.00'; Second = 'Office_365_E3_(no_Teams)'; Cards = 0; Asked = $false }
        @{ Tag = 'E3_TO_E1'; Flagged = 'Microsoft_365_E3_(no_Teams)'; Savings = '0'; Second = 'none'; Cards = 1; Asked = $false }
        @{ Tag = 'E3_TO_E1'; Flagged = 'SPE_E3'; Savings = '371.64'; Second = 'none'; Cards = 1; Asked = $false }
        @{ Tag = 'SUITE_INVERSION'; Flagged = 'Microsoft_365_E3_(no_Teams)'; Savings = '10.00'; Second = 'Office_365_E3_(no_Teams)'; Cards = 0; Asked = $false }
    ) {
        $seat = New-DcpSeat -Skus @('Microsoft_365_E3_(no_Teams)', 'Office_365_E3_(no_Teams)', 'VISIOCLIENT') @script:dcpP8Mail
        $earlier = New-DcpPrior -Tag $Tag -Savings ([decimal]::Parse($Savings, [cultureinfo]::InvariantCulture)) -Flagged @($Flagged)
        $priors = @{ $Tag = $earlier }
        # 070's card: without a claim on the Office 365 E3, 256 itself reads that suite (the first in its own order of preference is the priced one listed first).
        if ($Second -ne 'none') { $priors['DUPLICATE'] = New-DcpPrior -Tag 'DUPLICATE' -Savings 237.48d -Flagged @($Second) }
        else { $seat = New-DcpSeat -Skus @('Microsoft_365_E3_(no_Teams)', 'VISIOCLIENT') @script:dcpP8Mail }
        if ($Second -eq 'VISIOCLIENT') { $seat = New-DcpSeat -Skus @('Microsoft_365_E3_(no_Teams)', 'VISIOCLIENT') @script:dcpP8Mail }
        $found = @(Invoke-DcpScenario -File '256-ExoOnlyDowngrade.ps1' -Seat $seat -Prior $priors)
        $found.Count | Should -Be $Cards
        if ($Cards) {
            Assert-DcpSaving -Rec $found[0] -Amount 395.16d -Where "256 beside $Tag at $Savings"
            $found[0].Metadata.ContainsKey('PendingTakeOver') | Should -Be $Asked
            if ($Asked) { @($found[0].Metadata['PendingTakeOver'])[0] | Should -Be $earlier; $found[0].Metadata['TakeOverTargetSku'] | Should -Be 'EXCHANGESTANDARD' }
        }
        $earlier.Savings | Should -Be ([decimal]::Parse($Savings, [cultureinfo]::InvariantCulture)) -Because 'the scenario only asks; the engine settles it'
    }

    It 'the engine step, later card at <Later> beside an earlier card at <Earlier>: filed <Filed>, earlier card booked afterwards: <Stays>' -ForEach @(
        @{ Later = '395.16'; Earlier = '366.60'; Filed = $true; Stays = $false }
        @{ Later = '366.60'; Earlier = '366.60'; Filed = $false; Stays = $true }
        @{ Later = '0'; Earlier = '366.60'; Filed = $false; Stays = $true }
        @{ Later = '100.00'; Earlier = '366.60'; Filed = $false; Stays = $true }
    ) {
        $earlier = New-DcpPrior -Tag 'E3_TO_E1' -Savings ([decimal]::Parse($Earlier, [cultureinfo]::InvariantCulture)) -Flagged @('SPE_E3')
        $later = New-DcpPrior -Tag 'EXO_ONLY_DOWNGRADE' -Savings ([decimal]::Parse($Later, [cultureinfo]::InvariantCulture)) -Flagged @('SPE_E3')
        $later.Metadata['PendingTakeOver'] = @($earlier)
        $later.Metadata['TakeOverTargetSku'] = 'EXCHANGESTANDARD'
        $prior = New-DcpPriorSet $earlier
        Complete-LoaMoveClaim -Rec $later -PriorResults $prior | Should -Be $Filed
        $later.Metadata.ContainsKey('PendingTakeOver') | Should -BeFalse
        $later.Metadata.ContainsKey('TakeOverTargetSku') | Should -BeFalse
        ($earlier.Savings -gt 0) | Should -Be $Stays
        if ($Stays) { Get-DcpFlagged $earlier | Should -Be @('SPE_E3'); $earlier.Metadata.ContainsKey('TakenOverBy') | Should -BeFalse }
        else { Assert-DcpTakenOver -Card $earlier -Where 'the engine step' }
    }

    It 'the engine step leaves a card without a request as it is, and a held mover withdraws no duplicate claim' {
        $plain = New-DcpPrior -Tag 'EXO_ONLY_DOWNGRADE' -Savings 100d -Flagged @('SPE_E3')
        Complete-LoaMoveClaim -Rec $plain -PriorResults (New-DcpPriorSet $plain) | Should -BeTrue
        $plain.Savings | Should -Be 100d
        $dup = New-DcpDuplicate -CoveredBy @{ EMS = 'SPE_E3' } -Savings 131.04d
        $held = New-DcpPrior -Tag 'E3_TO_E1' -Savings 0d -Flagged @()
        $held.Metadata['PendingKeptDuplicates'] = @{ Skus = [string[]]@('EMS'); MovedSku = 'SPE_E3'; TargetSku = 'STANDARDPACK' }
        Complete-LoaMoveClaim -Rec $held -PriorResults (New-DcpPriorSet $dup) | Should -BeTrue
        $held.Metadata.ContainsKey('PendingKeptDuplicates') | Should -BeFalse
        $dup.Tag | Should -Be 'DUPLICATE'
        $dup.Savings | Should -Be 131.04d
        $booked = New-DcpPrior -Tag 'E3_TO_E1' -Savings 371.64d -Flagged @('SPE_E3')
        $booked.Metadata['PendingKeptDuplicates'] = @{ Skus = [string[]]@('EMS'); MovedSku = 'SPE_E3'; TargetSku = 'STANDARDPACK' }
        Complete-LoaMoveClaim -Rec $booked -PriorResults (New-DcpPriorSet $dup) | Should -BeTrue
        $dup.Tag | Should -Be 'DUPLICATE_NOTE' -Because 'control: a booked mover does withdraw it'
    }

    It '255''s and 090''s own Evaluate with the first suite put forward by 070: each reads the suite that stays, and none when both are put forward' {
        $seat255 = New-DcpSeat -Skus @('Office_365_E3_(no_Teams)', 'Microsoft_365_E3_(no_Teams)') -Mailbox UserMailbox -Active
        $one = @{ DUPLICATE = New-DcpPrior -Tag 'DUPLICATE' -Savings 237.48d -Flagged @('Office_365_E3_(no_Teams)') }
        $found = @(Invoke-DcpScenario -File '255-E3ToE1Downgrade.ps1' -Seat $seat255 -Prior $one)
        $found.Count | Should -Be 1
        Get-DcpFlagged $found[0] | Should -Be @('Microsoft_365_E3_(no_Teams)')
        $both = @{ DUPLICATE = New-DcpPrior -Tag 'DUPLICATE' -Savings 600d -Flagged @('Office_365_E3_(no_Teams)', 'Microsoft_365_E3_(no_Teams)') }
        @(Invoke-DcpScenario -File '255-E3ToE1Downgrade.ps1' -Seat $seat255 -Prior $both).Count | Should -Be 0
        $seat090 = New-DcpSeat -Skus @('ENTERPRISEPACK', 'SPE_E3') @script:dcpP8Mail
        $one = @{ DUPLICATE = New-DcpPrior -Tag 'DUPLICATE' -Savings 330.96d -Flagged @('ENTERPRISEPACK') }
        $found = @(Invoke-DcpScenario -File '090-TeamsUnbundling.ps1' -Seat $seat090 -Prior $one)
        $found.Count | Should -Be 1
        Get-DcpFlagged $found[0] | Should -Be @('SPE_E3')
        $both = @{ DUPLICATE = New-DcpPrior -Tag 'DUPLICATE' -Savings 800d -Flagged @('ENTERPRISEPACK', 'SPE_E3') }
        @(Invoke-DcpScenario -File '090-TeamsUnbundling.ps1' -Seat $seat090 -Prior $both).Count | Should -Be 0
    }

    # Seat sweep of register item 38 (run on head 6afcab3c, 2027-01-01): 080 prices its frontline move on its own first suite. Where 070 removes that suite as a duplicate, the
    # frontline plan is proposed for the person, and 255 or 090 on the suite that stays would propose a second plan for the same person (552.84 became 807.00 on a stack of 807.00).
    It '<File> beside a <Tag> card at <Frontline> on <Flagged>, 070''s <Duplicate> claim on <Claimed>: <Cards> card(s) (<Why>)' -ForEach @(
        @{ File = '255-E3ToE1Downgrade.ps1'; Tag = 'FRONTLINE'; Frontline = 221.88d; Flagged = 'ENTERPRISEPACK'; Duplicate = 'DUPLICATE'; Claimed = 'ENTERPRISEPACK'; Cards = 0; Why = 'the frontline plan is proposed for the person' }
        @{ File = '255-E3ToE1Downgrade.ps1'; Tag = 'FRONTLINE_RESCUE'; Frontline = 195.36d; Flagged = 'ENTERPRISEPACK'; Duplicate = 'DUPLICATE'; Claimed = 'ENTERPRISEPACK'; Cards = 0; Why = 'the rescue plan is proposed for the person' }
        @{ File = '255-E3ToE1Downgrade.ps1'; Tag = 'FRONTLINE'; Frontline = 221.88d; Flagged = 'ENTERPRISEPACK'; Duplicate = 'DUPLICATE_REVIEW'; Claimed = 'ENTERPRISEPACK'; Cards = 0; Why = 'a duplicate under review is a claim too' }
        @{ File = '255-E3ToE1Downgrade.ps1'; Tag = 'FRONTLINE'; Frontline = 0d; Flagged = 'ENTERPRISEPACK'; Duplicate = 'DUPLICATE'; Claimed = 'ENTERPRISEPACK'; Cards = 1; Why = 'control: a frontline card that books nothing is no claim' }
        @{ File = '255-E3ToE1Downgrade.ps1'; Tag = 'FRONTLINE'; Frontline = 221.88d; Flagged = 'SPE_E5'; Duplicate = 'DUPLICATE'; Claimed = 'ENTERPRISEPACK'; Cards = 1; Why = 'control: a frontline card on a license 070 did not put forward' }
        @{ File = '255-E3ToE1Downgrade.ps1'; Tag = 'FRONTLINE_BLOCKED'; Frontline = 221.88d; Flagged = 'ENTERPRISEPACK'; Duplicate = 'DUPLICATE'; Claimed = 'ENTERPRISEPACK'; Cards = 1; Why = 'control: only the two booking frontline tags are read' }
        @{ File = '090-TeamsUnbundling.ps1'; Tag = 'FRONTLINE'; Frontline = 221.88d; Flagged = 'ENTERPRISEPACK'; Duplicate = 'DUPLICATE'; Claimed = 'ENTERPRISEPACK'; Cards = 0; Why = 'the frontline plan is proposed for the person' }
        @{ File = '090-TeamsUnbundling.ps1'; Tag = 'FRONTLINE_RESCUE'; Frontline = 195.36d; Flagged = 'ENTERPRISEPACK'; Duplicate = 'DUPLICATE'; Claimed = 'ENTERPRISEPACK'; Cards = 0; Why = 'the rescue plan is proposed for the person' }
        @{ File = '090-TeamsUnbundling.ps1'; Tag = 'FRONTLINE'; Frontline = 221.88d; Flagged = 'ENTERPRISEPACK'; Duplicate = 'DUPLICATE_REVIEW'; Claimed = 'ENTERPRISEPACK'; Cards = 0; Why = 'a duplicate under review is a claim too' }
        @{ File = '090-TeamsUnbundling.ps1'; Tag = 'FRONTLINE'; Frontline = 0d; Flagged = 'ENTERPRISEPACK'; Duplicate = 'DUPLICATE'; Claimed = 'ENTERPRISEPACK'; Cards = 1; Why = 'control: a frontline card that books nothing is no claim' }
        @{ File = '090-TeamsUnbundling.ps1'; Tag = 'FRONTLINE'; Frontline = 221.88d; Flagged = 'SPE_E5'; Duplicate = 'DUPLICATE'; Claimed = 'ENTERPRISEPACK'; Cards = 1; Why = 'control: a frontline card on a license 070 did not put forward' }
        @{ File = '090-TeamsUnbundling.ps1'; Tag = 'FRONTLINE_BLOCKED'; Frontline = 221.88d; Flagged = 'ENTERPRISEPACK'; Duplicate = 'DUPLICATE'; Claimed = 'ENTERPRISEPACK'; Cards = 1; Why = 'control: only the two booking frontline tags are read' }
    ) {
        $seat = if ($File -like '255*') { New-DcpSeat -Skus @('ENTERPRISEPACK', 'SPE_E3') -Mailbox UserMailbox -Active } else { New-DcpSeat -Skus @('ENTERPRISEPACK', 'SPE_E3') @script:dcpP8Mail }
        $prior = @{ $Duplicate = New-DcpPrior -Tag $Duplicate -Savings 330.96d -Flagged @($Claimed) }
        $prior[$Tag] = New-DcpPrior -Tag $Tag -Savings $Frontline -Flagged @($Flagged)
        $found = @(Invoke-DcpScenario -File $File -Seat $seat -Prior $prior)
        $found.Count | Should -Be $Cards -Because $Why
        if ($Cards -eq 1) {
            Get-DcpFlagged $found[0] | Should -Be @('SPE_E3') -Because 'the card that stays is on the suite 070 leaves'
            $found[0].Savings | Should -BeGreaterThan 0 -Because 'the control is a booked card: a card at 0 would not show that the stand-down is what removes it'
        }
    }

    It '256''s own Evaluate with <AddOn>, where it ends at EUR 0: beside a booked 255 card on its suite it writes no card' -ForEach @(
        @{ AddOn = 'MCOEV'; Marker = 'TeamsPhoneBlockedSkus' }
        @{ AddOn = 'CPC_E_2C_4GB_64GB'; Marker = 'FlaggedSkus' }
    ) {
        # With 070's claim on a second suite, so that the take-over is open at all and the EUR 0 exit is what ends it.
        $seat = New-DcpSeat -Skus @('Microsoft_365_E3_(no_Teams)', 'Office_365_E3_(no_Teams)', $AddOn) @script:dcpP8Mail
        $alone = @(Invoke-DcpScenario -File '256-ExoOnlyDowngrade.ps1' -Seat $seat -Prior @{ DUPLICATE = (New-DcpPrior -Tag 'DUPLICATE' -Savings 237.48d -Flagged @('Office_365_E3_(no_Teams)')) })
        $alone.Count | Should -Be 1 -Because 'control: without the earlier card this exit writes its EUR 0 card'
        $alone[0].Savings | Should -Be 0
        $alone[0].Metadata.ContainsKey($Marker) | Should -BeTrue
        $earlier = New-DcpPrior -Tag 'E3_TO_E1' -Savings 366.60d -Flagged @('Microsoft_365_E3_(no_Teams)')
        @(Invoke-DcpScenario -File '256-ExoOnlyDowngrade.ps1' -Seat $seat -Prior @{ E3_TO_E1 = $earlier; DUPLICATE = (New-DcpPrior -Tag 'DUPLICATE' -Savings 237.48d -Flagged @('Office_365_E3_(no_Teams)')) }).Count | Should -Be 0
        $earlier.Savings | Should -Be 366.60d
    }

    It 'Invoke-Scenarios files no take-over card that books <Later> beside an earlier card at 300, and files one that books more' -ForEach @(
        @{ Later = 200; Filed = 0; EarlierAfter = 300 }
        @{ Later = 300; Filed = 0; EarlierAfter = 300 }
        @{ Later = 400; Filed = 1; EarlierAfter = 0 }
    ) {
        $seat = New-DcpSeat -Skus @('SPE_E3') @script:dcpP8Mail
        $amount = [decimal]$Later
        $first = @{ Tag = 'E3_TO_E1'; Category = 'First'; Tier = 2; Confidence = 'Medium'; Priority = 1; DependsOn = @()
            Evaluate = { param($ctx, $priorResults, $tenant) $r = [Recommendation]::new(); $r.Tag = 'E3_TO_E1'; $r.Savings = [decimal]300; $r.Text = 'first'; $r.Metadata['FlaggedSkus'] = [string[]]@('SPE_E3'); return $r } }
        $second = @{ Tag = 'EXO_ONLY_DOWNGRADE'; Category = 'Second'; Tier = 2; Confidence = 'Medium'; Priority = 2; DependsOn = @()
            Evaluate = { param($ctx, $priorResults, $tenant) $r = [Recommendation]::new(); $r.Tag = 'EXO_ONLY_DOWNGRADE'; $r.Savings = $amount; $r.Text = 'second'; $r.Metadata['FlaggedSkus'] = [string[]]@('SPE_E3'); $r.Metadata['PendingTakeOver'] = @($priorResults['E3_TO_E1']); return $r }.GetNewClosure() }
        $third = @{ Tag = 'OVERLAPPING'; Category = 'Third'; Tier = 2; Confidence = 'Review'; Priority = 3; DependsOn = @()
            Evaluate = { param($ctx, $priorResults, $tenant) $r = [Recommendation]::new(); $r.Tag = 'OVERLAPPING'; $r.Savings = [decimal]0; $r.Text = "seen:$($priorResults.ContainsKey('EXO_ONLY_DOWNGRADE'))"; return $r } }
        $recs = @(Invoke-Scenarios -Scenarios @($first, $second, $third) -Context $seat.Ctx -TenantContext $seat.Tenant)
        @($recs | Where-Object Tag -eq 'EXO_ONLY_DOWNGRADE').Count | Should -Be $Filed
        @($recs | Where-Object Tag -eq 'E3_TO_E1')[0].Savings | Should -Be ([decimal]$EarlierAfter)
        @($recs | Where-Object Tag -eq 'OVERLAPPING')[0].Text | Should -Be "seen:$([bool]$Filed)" -Because 'a card that is not filed is no prior result for later cards either'
    }
}

Describe 'P9 -- 080 prices its frontline move on a suite that 070 has not put forward, whatever the order of the license list (register items 70 and 72) -- 2027-01-01' {
    BeforeAll {
        $script:dcpP9Web = @{ Mailbox = 'UserMailbox'; Active = $true; NoTeams = $true; Web = $true }
        $script:dcpP9Frontline = @('FRONTLINE', 'FRONTLINE_RESCUE')
        # The tags 180, 250, 185, 190 and 260 book under: each moves a suite to another plan, so beside a booked frontline move it would be a second plan for one person.
        $script:dcpP9OtherMoves = @('E5_VOICE', 'AUDIO_CONF_SHELFWARE', 'BUNDLE', 'E3_TO_E1', 'E1_TO_BASIC', 'E3_TO_BP', 'BIZ_PREMIUM_WASTE', 'TEAMS_UNBUNDLING')
    }

    It '<First> + <Second>, Office on the web only: 070 removes <Claimed>, 080 moves <Moved>, and both list orders book <Row>' -ForEach @(
        @{ First = 'ENTERPRISEPACK'; Second = 'SPE_E3'; Claimed = 'ENTERPRISEPACK'; Moved = 'SPE_E3'; Front = '340.44'; Row = '671.40' }
        @{ First = 'ENTERPRISEPACK'; Second = 'SPE_E5'; Claimed = 'ENTERPRISEPACK'; Moved = 'SPE_E5'; Front = '596.88'; Row = '927.84' }
        @{ First = 'SPE_E3'; Second = 'SPE_E5'; Claimed = 'SPE_E3'; Moved = 'SPE_E5'; Front = '596.88'; Row = '1072.92' }
        @{ First = 'ENTERPRISEPACK'; Second = 'ENTERPRISEPREMIUM'; Claimed = 'ENTERPRISEPACK'; Moved = 'ENTERPRISEPREMIUM'; Front = '386.28'; Row = '717.24' }
        @{ First = 'O365_BUSINESS_PREMIUM'; Second = 'SPB'; Claimed = 'O365_BUSINESS_PREMIUM'; Moved = 'SPB'; Front = '121.56'; Row = '274.44' }
        @{ First = 'Office_365_E3_(no_Teams)'; Second = 'Microsoft_365_E3_(no_Teams)'; Claimed = 'Office_365_E3_(no_Teams)'; Moved = 'Microsoft_365_E3_(no_Teams)'; Front = '335.40'; Row = '572.88' }
        @{ First = 'Office_365_E3_(no_Teams)'; Second = 'ENTERPRISEPACK'; Claimed = 'Office_365_E3_(no_Teams)'; Moved = 'ENTERPRISEPACK'; Front = '195.36'; Row = '432.84' }
    ) {
        foreach ($skus in @(@($First, $Second), @($Second, $First))) {
            $where = $skus -join ' + '
            $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus $skus @script:dcpP9Web)
            Get-DcpFlagged (@(Get-DcpCards $run 'DUPLICATE')[0]) | Should -Be @($Claimed) -Because "$where : 070 puts this one forward"
            $frontCards = @($run.Recs | Where-Object { $_.Tag -in $script:dcpP9Frontline })
            $frontCards.Count | Should -Be 1 -Because "$where : one frontline card"
            Get-DcpFlagged $frontCards[0] | Should -Be @($Moved) -Because "$where : the move is priced on the suite that stays"
            Assert-DcpSaving -Rec $frontCards[0] -Amount ([decimal]::Parse($Front, [cultureinfo]::InvariantCulture)) -Where $where
            @($run.Recs | Where-Object { $_.Savings -gt 0 -and $_.Tag -in $script:dcpP9OtherMoves } | ForEach-Object Tag) | Should -BeNullOrEmpty -Because "$where : the frontline plan is the one plan proposed for the person"
            Assert-DcpRowMoney $run.Row ([decimal]::Parse($Row, [cultureinfo]::InvariantCulture)) $where
        }
    }

    It '080''s own Evaluate on Office 365 E3 + Microsoft 365 E3 with <Duplicate> on <Claimed>: it moves <Moved>' -ForEach @(
        @{ Duplicate = 'DUPLICATE'; Claimed = @('ENTERPRISEPACK'); Moved = 'SPE_E3' }
        @{ Duplicate = 'DUPLICATE_REVIEW'; Claimed = @('ENTERPRISEPACK'); Moved = 'SPE_E3' }
        @{ Duplicate = 'DUPLICATE'; Claimed = @('ENTERPRISEPACK', 'SPE_E3'); Moved = '' }
        @{ Duplicate = 'DUPLICATE'; Claimed = @('VISIOCLIENT'); Moved = 'ENTERPRISEPACK' }
        @{ Duplicate = 'INACTIVE_ADDON'; Claimed = @('ENTERPRISEPACK'); Moved = 'ENTERPRISEPACK' }
    ) {
        $seat = New-DcpSeat -Skus @('ENTERPRISEPACK', 'SPE_E3') @script:dcpP9Web
        $found = @(Invoke-DcpScenario -File '080-FrontlinePipeline.ps1' -Seat $seat -Prior @{ $Duplicate = New-DcpPrior -Tag $Duplicate -Savings 330.96d -Flagged $Claimed })
        if ($Moved) {
            $found.Count | Should -Be 1
            $found[0].Savings | Should -BeGreaterThan 0
            Get-DcpFlagged $found[0] | Should -Be @($Moved)
        } else { $found.Count | Should -Be 0 -Because 'no suite stays to be moved' }
    }

    It '(control) one suite: <Suite> keeps its frontline card at <Front>' -ForEach @(
        @{ Suite = 'ENTERPRISEPACK'; Front = '195.36' }
        @{ Suite = 'SPE_E3'; Front = '340.44' }
        @{ Suite = 'SPE_E5'; Front = '596.88' }
    ) {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @($Suite) @script:dcpP9Web)
        Assert-DcpRowMoney $run.Row ([decimal]::Parse($Front, [cultureinfo]::InvariantCulture)) $Suite
    }
}

Describe 'P10 -- a license that the room card 160 books is not booked again by 232''s Intune Suite check or by 210 (register item 60) -- 2027-01-01' {
    BeforeAll {
        # A room account with sign-in blocked and no sign-in on record: the state in which 160 books. Past 50 GB it keeps the license that carries Exchange Online Plan 2.
        $script:dcpP10Room = @{ Mailbox = 'RoomMailbox'; Disabled = $true; NeverSignedIn = $true }
    }

    It '(a) Microsoft 365 E5 + Intune Suite, 60 GB: 160 books the Intune Suite once and the voice swap of the E5 that stays is beside it, row 181.68' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('SPE_E5', 'INTUNE_SUITE') -MailboxMb 61440 @script:dcpP10Room)
        $room = @(Get-DcpCards $run 'ROOM_EQUIPMENT')[0]
        Get-DcpFlagged $room | Should -Be @('INTUNE_SUITE')
        Assert-DcpSaving -Rec $room -Amount 104.40d -Where 'the room card'
        @(Get-DcpCards $run 'INTUNE_SUITE_OVERLAP').Count | Should -Be 0 -Because 'the room card already books the Intune Suite'
        Assert-DcpRowMoney $run.Row 181.68d 'room, E5 + Intune Suite, 60 GB'
    }

    It '(a) Microsoft 365 E5 + Intune Suite, small mailbox: 160 books the whole stack and the Savings Breakdown names nothing else' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('SPE_E5', 'INTUNE_SUITE') @script:dcpP10Room)
        Assert-DcpRowMoney $run.Row 836.88d 'room, E5 + Intune Suite'
        @((Get-DcpBreakdown -Row $run.Row).Keys) | Should -Be @('ROOM_EQUIPMENT') -Because "the breakdown reads '$($run.Row.'Savings Breakdown')'"
    }

    It '(a) <Base> + Intune Suite: the EUR 0 overlap note is not written beside a room card that removes the Intune Suite' -ForEach @(@{ Base = 'SPE_E3' }, @{ Base = 'EMS' }) {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @($Base, 'INTUNE_SUITE') @script:dcpP10Room)
        Get-DcpFlagged (@(Get-DcpCards $run 'ROOM_EQUIPMENT')[0]) | Should -Contain 'INTUNE_SUITE'
        @(Get-DcpCards $run 'INTUNE_SUITE_OVERLAP').Count | Should -Be 0
    }

    It '(a, control) an enabled room with a recent sign-in: 160 books nothing, so 232 still books the Intune Suite' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('SPE_E5', 'INTUNE_SUITE') -Mailbox RoomMailbox)
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'ROOM_EQUIPMENT')[0]) -Amount 0 -Where 'the room card'
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'INTUNE_SUITE_OVERLAP')[0]) -Amount 104.40d -Where 'the overlap card'
    }

    It '(b) Exchange Online Plan 2 + Exchange Online Archiving for Exchange Server, <Why>: the archive license is booked once, row 31.20' -ForEach @(
        @{ Why = '60 GB'; More = @{ MailboxMb = 61440 } }
        @{ Why = 'an auto-expanding archive'; More = @{ AutoExpandingArchive = $true } }
    ) {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE') @More @script:dcpP10Room)
        $room = @(Get-DcpCards $run 'ROOM_EQUIPMENT')[0]
        Get-DcpFlagged $room | Should -Be @('EXCHANGEARCHIVE')
        Assert-DcpSaving -Rec $room -Amount 31.20d -Where 'the room card'
        @(Get-DcpCards $run 'REDUNDANT_ARCHIVE').Count | Should -Be 0 -Because 'the room card already books the archive license'
        Assert-DcpRowMoney $run.Row 31.20d "room, Plan 2 + archive, $Why"
    }

    It '(b, control) the same licenses on hold: 160 books nothing, so 210 still books the archive license' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE') -Hold @script:dcpP10Room)
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'ROOM_EQUIPMENT')[0]) -Amount 0 -Where 'the room card'
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'REDUNDANT_ARCHIVE')[0]) -Amount 31.20d -Where 'the archive card'
        Assert-DcpRowMoney $run.Row 31.20d 'room on hold'
    }

    It '<File>''s own Evaluate beside a ROOM_EQUIPMENT card at <Savings> on <Flagged>: <Cards> card(s)' -ForEach @(
        @{ File = '232-EntraSuiteOverlap.ps1'; Skus = @('SPE_E5', 'INTUNE_SUITE'); Savings = 104.40d; Flagged = 'INTUNE_SUITE'; Cards = 0 }
        @{ File = '232-EntraSuiteOverlap.ps1'; Skus = @('SPE_E5', 'INTUNE_SUITE'); Savings = 0d; Flagged = 'INTUNE_SUITE'; Cards = 1 }
        @{ File = '232-EntraSuiteOverlap.ps1'; Skus = @('SPE_E5', 'INTUNE_SUITE'); Savings = 732.48d; Flagged = 'SPE_E5'; Cards = 1 }
        @{ File = '210-ArchiveWaste.ps1'; Skus = @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE'); Savings = 31.20d; Flagged = 'EXCHANGEARCHIVE'; Cards = 0 }
        @{ File = '210-ArchiveWaste.ps1'; Skus = @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE'); Savings = 0d; Flagged = 'EXCHANGEARCHIVE'; Cards = 1 }
        @{ File = '210-ArchiveWaste.ps1'; Skus = @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE'); Savings = 104.40d; Flagged = 'VISIOCLIENT'; Cards = 1 }
    ) {
        $seat = New-DcpSeat -Skus $Skus @script:dcpP10Room
        $found = @(Invoke-DcpScenario -File $File -Seat $seat -Prior @{ ROOM_EQUIPMENT = New-DcpPrior -Tag 'ROOM_EQUIPMENT' -Savings $Savings -Flagged @($Flagged) })
        $found.Count | Should -Be $Cards
        if ($Cards) { $found[0].Savings | Should -BeGreaterThan 0 -Because 'the control is a booked card' }
    }
}

Describe 'P11 -- 080 withdraws 070''s claim on a license that the plan it moves to does not cover (register item 74, the rule of item 36) -- 2027-01-01' {
    BeforeAll {
        $script:dcpP11Web = @{ Mailbox = 'UserMailbox'; Active = $true; NoTeams = $true; Web = $true }
        # An archive above 50 GB, every size measured: the rescue plan and Microsoft 365 F3 both compete.
        function script:New-DcpLargeArchiveSeat {
            param([string[]]$Skus, [hashtable]$Scope)
            $seat = New-DcpSeat -Skus $Skus @Scope @script:dcpP11Web
            $seat.Ctx.ArchiveSizeMB = [decimal]60000; $seat.Ctx.ODStorageMB = [decimal]10
            $seat.Ctx.MissingDataSources = @($seat.Ctx.MissingDataSources | Where-Object { $_ -notin 'ArchiveSize', 'OneDriveUsage' })
            return $seat
        }
    }

    It '<Skus>, Office on the web only: the <Kept> stays with <Target>, no card books it, and the row is <Row>' -ForEach @(
        @{ Skus = 'SPE_E3,EMS'; Kept = 'EMS'; Target = 'STANDARDPACK'; Row = '340.44' }
        @{ Skus = 'SPE_E3,AAD_PREMIUM'; Kept = 'AAD_PREMIUM'; Target = 'STANDARDPACK'; Row = '340.44' }
        @{ Skus = 'SPE_E3,INTUNE_A'; Kept = 'INTUNE_A'; Target = 'STANDARDPACK'; Row = '340.44' }
        @{ Skus = 'SPE_E5,EMS'; Kept = 'EMS'; Target = 'STANDARDPACK'; Row = '596.88' }
        @{ Skus = 'SPE_E5,EMSPREMIUM'; Kept = 'EMSPREMIUM'; Target = 'STANDARDPACK'; Row = '596.88' }
        @{ Skus = 'SPB,AAD_PREMIUM'; Kept = 'AAD_PREMIUM'; Target = 'O365_BUSINESS_ESSENTIALS'; Row = '121.56' }
        # 230 runs after 080 and called these three covered by the suite that leaves: 109.68, 20.76 and 51.60 more.
        @{ Skus = 'SPE_E5,AAD_PREMIUM_P2'; Kept = 'AAD_PREMIUM_P2'; Target = 'STANDARDPACK'; Row = '596.88' }
        @{ Skus = 'SPE_E5,ATP_ENTERPRISE'; Kept = 'ATP_ENTERPRISE'; Target = 'STANDARDPACK'; Row = '596.88' }
        @{ Skus = 'SPE_E5,THREAT_INTELLIGENCE'; Kept = 'THREAT_INTELLIGENCE'; Target = 'STANDARDPACK'; Row = '596.88' }
        # 240 and 232 named the E5 that leaves as well (145.20 and 58.08 more), and 210 wrote its note on the archive license.
        @{ Skus = 'SPE_E5,POWER_BI_PRO'; Kept = 'POWER_BI_PRO'; Target = 'STANDARDPACK'; Row = '596.88' }
        # 240 reads the departmental license too (register item 23): it asks for the license held, not for the commercial part number.
        @{ Skus = 'SPE_E5,POWER_BI_PRO_DEPT'; Kept = 'POWER_BI_PRO_DEPT'; Target = 'STANDARDPACK'; Row = '596.88' }
        @{ Skus = 'SPE_E5,ENTRA_ID_GOVERNANCE,AAD_PREMIUM_P2'; Kept = 'AAD_PREMIUM_P2'; Target = 'STANDARDPACK'; Row = '596.88' }
        # The archive add-on that stays is not bought again (31.20), so this row keeps master's figure.
        @{ Skus = 'SPE_E5,EXCHANGEARCHIVE_ADDON'; Kept = 'EXCHANGEARCHIVE_ADDON'; Target = 'STANDARDPACK'; Row = '628.08' }
    ) {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus ($Skus -split ',') @script:dcpP11Web)
        $move = @(Get-DcpCards $run 'FRONTLINE_RESCUE')
        $move.Count | Should -Be 1
        $move[0].Metadata['PlanTargetSku'] | Should -Be $Target
        $move[0].Metadata.ContainsKey('PendingKeptDuplicates') | Should -BeFalse -Because 'the engine settles the working key'
        @(Get-DcpCards $run 'DUPLICATE').Count | Should -Be 0
        $note = @(Get-DcpCards $run 'DUPLICATE_NOTE')
        $note.Count | Should -Be 1
        $note[0].Metadata['KeptWithMovedPlan'] | Should -Be @($Kept)
        @($run.Recs | Where-Object { $_.Savings -gt 0 -and @(Get-DcpFlagged $_) -contains $Kept } | ForEach-Object Tag) | Should -BeNullOrEmpty -Because 'a license that stays is claimed by no card'
        foreach ($tag in 'DEFENDER_OVERLAP', 'ENTRA_BUNDLE', 'PBI_PRO_WASTE', 'REDUNDANT_ARCHIVE') { @(Get-DcpCards $run $tag).Count | Should -Be 0 -Because "the suite that $tag reasons from is the one that goes" }
        Assert-DcpRowMoney $run.Row ([decimal]::Parse($Row, [cultureinfo]::InvariantCulture)) $Skus
    }

    It 'beside Microsoft 365 F3 the <Kept> of <Skus><Why> is not booked by a later card: row <Row>' -ForEach @(
        @{ Skus = 'SPB,EXCHANGEENTERPRISE'; Kept = 'EXCHANGEENTERPRISE'; Why = ', no mail activity (275: 82.80)'; Quiet = $true; Row = '120.12' }
        @{ Skus = 'SPE_E3,EXCHANGESTANDARD'; Kept = 'EXCHANGESTANDARD'; Why = ' (205: 21.24)'; Quiet = $false; Row = '366.96' }
        @{ Skus = 'SPE_E3,O365_BUSINESS_ESSENTIALS'; Kept = 'O365_BUSINESS_ESSENTIALS'; Why = ' (081, a second frontline plan: 32.28)'; Quiet = $false; Row = '366.96' }
    ) {
        $seat = New-DcpSeat -Skus ($Skus -split ',') @script:dcpP11Web
        $seat.Ctx.ArchiveStatus = 'None'; $seat.Ctx.ODStorageMB = [decimal]10
        $seat.Ctx.MissingDataSources = @($seat.Ctx.MissingDataSources | Where-Object { $_ -notin 'ArchiveSize', 'OneDriveUsage' })
        if ($Quiet) { $seat.Ctx.EmailTotal = 0; $seat.Ctx.EmailRead = 0 }
        $run = Invoke-DcpSet -Seat $seat
        @(Get-DcpCards $run 'FRONTLINE').Count | Should -Be 1
        @(Get-DcpCards $run 'DUPLICATE_NOTE')[0].Metadata['KeptWithMovedPlan'] | Should -Be @($Kept)
        foreach ($tag in 'EXO_SHELFWARE', 'EXO_KIOSK', 'FRONTLINE_DOWNGRADE') { @(Get-DcpCards $run $tag).Count | Should -Be 0 -Because "the $Kept stays" }
        Assert-DcpRowMoney $run.Row ([decimal]::Parse($Row, [cultureinfo]::InvariantCulture)) $Skus
    }

    It '<File>''s own Evaluate beside a 070 note that keeps <Kept>: <Cards> card(s)' -ForEach @(
        foreach ($case in @(
                @{ File = '210-ArchiveWaste.ps1'; Skus = @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE'); Own = 'EXCHANGEARCHIVE' }
                @{ File = '230-DefenderOverlap.ps1'; Skus = @('SPE_E5', 'THREAT_INTELLIGENCE'); Own = 'THREAT_INTELLIGENCE' }
                @{ File = '232-EntraSuiteOverlap.ps1'; Skus = @('SPE_E5', 'ENTRA_ID_GOVERNANCE', 'AAD_PREMIUM_P2'); Own = 'AAD_PREMIUM_P2' }
                @{ File = '240-PowerBIProWaste.ps1'; Skus = @('SPE_E5', 'POWER_BI_PRO'); Own = 'POWER_BI_PRO' }
                @{ File = '240-PowerBIProWaste.ps1'; Skus = @('SPE_E5', 'POWER_BI_PRO_DEPT'); Own = 'POWER_BI_PRO_DEPT' }
            )) {
            @{ File = $case.File; Skus = $case.Skus; Kept = $case.Own; Cards = 0 }
            @{ File = $case.File; Skus = $case.Skus; Kept = 'VISIOCLIENT'; Cards = 1 }
        }
    ) {
        $note = New-DcpPrior -Tag 'DUPLICATE_NOTE' -Savings 0
        $note.Metadata = @{ KeptWithMovedPlan = [string[]]@($Kept) }
        @(Invoke-DcpScenario -File $File -Seat (New-DcpSeat -Skus $Skus @script:dcpP11Web) -Prior @{ DUPLICATE_NOTE = $note }).Count | Should -Be $Cards
    }

    It 'Test-SkuKeptWithMovedPlan reads the stamp on a <Tag> card, by license' -ForEach @(@{ Tag = 'DUPLICATE' }, @{ Tag = 'DUPLICATE_REVIEW' }, @{ Tag = 'DUPLICATE_NOTE' }) {
        $card = New-DcpPrior -Tag $Tag -Savings 10 -Flagged @('EMS')
        Test-SkuKeptWithMovedPlan -PriorResults (New-DcpPriorSet $card) -Sku 'AAD_PREMIUM' | Should -BeFalse -Because 'no stamp'
        $card.Metadata['KeptWithMovedPlan'] = [string[]]@('AAD_PREMIUM')
        Test-SkuKeptWithMovedPlan -PriorResults (New-DcpPriorSet $card) -Sku 'AAD_PREMIUM' | Should -BeTrue
        Test-SkuKeptWithMovedPlan -PriorResults (New-DcpPriorSet $card) -Sku 'EMS' | Should -BeFalse -Because 'a license the card still claims is not one that stays'
        Test-SkuKeptWithMovedPlan -PriorResults $null -Sku 'AAD_PREMIUM' | Should -BeFalse
    }

    It 'a second suite stays a duplicate: Office 365 E3 + Microsoft 365 E3 + EMS, in <Order> order, books 330.96 + 340.44 = 671.40 and counts nothing for the EMS' -ForEach @(
        @{ Order = 'one'; List = @('ENTERPRISEPACK', 'SPE_E3', 'EMS') }
        @{ Order = 'the other'; List = @('EMS', 'SPE_E3', 'ENTERPRISEPACK') }
    ) {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus $List @script:dcpP11Web)
        $duplicate = @(Get-DcpCards $run 'DUPLICATE')
        $duplicate.Count | Should -Be 1
        Get-DcpFlagged $duplicate[0] | Should -Be @('ENTERPRISEPACK')
        Assert-DcpSaving $duplicate[0] 330.96d 'the second suite'
        Assert-DcpRowMoney $run.Row 671.40d ($List -join ' + ')
    }

    It 'a license that one that stays still covers keeps its claim: Microsoft 365 E3 + EMS + Entra ID P1 books the P1 (76.92) under the EMS, 417.36 in all' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('SPE_E3', 'EMS', 'AAD_PREMIUM') @script:dcpP11Web)
        $duplicate = @(Get-DcpCards $run 'DUPLICATE')
        $duplicate.Count | Should -Be 1
        Get-DcpFlagged $duplicate[0] | Should -Be @('AAD_PREMIUM')
        $duplicate[0].Metadata['CoveredBy']['AAD_PREMIUM'] | Should -Be 'EMS'
        Assert-DcpRowMoney $run.Row 417.36d 'E3 + EMS + P1'
    }

    It 'the license that stays is not bought again: <Skus> in scope of <Scope> needs <Bought> and books <Row>' -ForEach @(
        @{ Skus = 'SPE_E3,EMS'; Scope = 'Conditional Access and Defender for Office 365'; Bought = 'ATP_ENTERPRISE'; Row = '319.68' }
        @{ Skus = 'SPB,AAD_PREMIUM'; Scope = 'Conditional Access and Defender for Office 365'; Bought = 'ATP_ENTERPRISE'; Row = '100.80' }
        @{ Skus = 'SPB,ATP_ENTERPRISE'; Scope = 'Conditional Access and Defender for Office 365'; Bought = 'AAD_PREMIUM'; Row = '44.64' }
        # The control: Intune does not include Entra ID P1, so both replacements stay in the price.
        @{ Skus = 'SPE_E3,INTUNE_A'; Scope = 'Conditional Access and Defender for Office 365'; Bought = 'AAD_PREMIUM,ATP_ENTERPRISE'; Row = '242.76' }
    ) {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus ($Skus -split ',') -Ca -Mdo @script:dcpP11Web)
        $move = @(Get-DcpCards $run 'FRONTLINE_RESCUE')
        $move.Count | Should -Be 1
        (@($move[0].Metadata['ExchangeTargetSkus'] | Where-Object { $_ -in 'AAD_PREMIUM', 'ATP_ENTERPRISE' } | Sort-Object) -join ',') | Should -Be $Bought
        Assert-DcpRowMoney $run.Row ([decimal]::Parse($Row, [cultureinfo]::InvariantCulture)) $Skus
    }

    It 'asked of the plan the card names: beside Microsoft 365 F3 the <Kept> of <Skus> is <Outcome>' -ForEach @(
        # Enterprise Mobility + Security E3 carries Intune Plan 2, Remote Help and Advanced Analytics, and Microsoft 365 F3 does not.
        @{ Skus = 'SPE_E3,EMS'; Kept = 'EMS'; Outcome = 'not covered, so it stays'; Stays = $true }
        @{ Skus = 'SPE_E3,INTUNE_A'; Kept = 'INTUNE_A'; Outcome = 'still covered, so 070 keeps its claim'; Stays = $false }
        @{ Skus = 'SPE_E3,AAD_PREMIUM'; Kept = 'AAD_PREMIUM'; Outcome = 'still covered, so 070 keeps its claim'; Stays = $false }
        @{ Skus = 'SPE_E5,EMSPREMIUM'; Kept = 'EMSPREMIUM'; Outcome = 'not covered, so it stays'; Stays = $true }
        @{ Skus = 'SPE_E5,AAD_PREMIUM_P2'; Kept = 'AAD_PREMIUM_P2'; Outcome = 'not covered, so it stays'; Stays = $true }
    ) {
        $seat = New-DcpSeat -Skus ($Skus -split ',') @script:dcpP11Web
        $seat.Ctx.ArchiveStatus = 'None'; $seat.Ctx.ODStorageMB = [decimal]10
        $seat.Ctx.MissingDataSources = @($seat.Ctx.MissingDataSources | Where-Object { $_ -notin 'ArchiveSize', 'OneDriveUsage' })
        $run = Invoke-DcpSet -Seat $seat
        $move = @(Get-DcpCards $run 'FRONTLINE')
        $move.Count | Should -Be 1
        $move[0].Metadata['PlanTargetSku'] | Should -Be 'SPE_F1'
        $move[0].Savings | Should -BeGreaterThan 0
        $claimed = @($run.Recs | Where-Object { $_.Savings -gt 0 -and @(Get-DcpFlagged $_) -contains $Kept })
        $claimed.Count | Should -Be $(if ($Stays) { 0 } else { 1 })
    }

    It 'beside Microsoft 365 F3 a Defender for Office 365 license that stays is not priced again: <Skus>, Defender policies in scope, books <Row>' -ForEach @(
        @{ Skus = 'SPE_E3,ATP_ENTERPRISE'; Row = '366.96'; Released = $true }
        # The control: the E3 alone owes the replacement (20.76).
        @{ Skus = 'SPE_E3'; Row = '346.20'; Released = $false }
    ) {
        $seat = New-DcpSeat -Skus ($Skus -split ',') -Mdo @script:dcpP11Web
        $seat.Ctx.ArchiveStatus = 'None'; $seat.Ctx.ODStorageMB = [decimal]10
        $seat.Ctx.MissingDataSources = @($seat.Ctx.MissingDataSources | Where-Object { $_ -notin 'ArchiveSize', 'OneDriveUsage' })
        $run = Invoke-DcpSet -Seat $seat
        $move = @(Get-DcpCards $run 'FRONTLINE')
        $move.Count | Should -Be 1
        $move[0].Metadata['PlanTargetSku'] | Should -Be 'SPE_F1'
        ($move[0].Text -match 'already provides Defender for Office 365') | Should -Be $Released
        @(Get-DcpCards $run 'DUPLICATE').Count | Should -Be 0
        Assert-DcpRowMoney $run.Row ([decimal]::Parse($Row, [cultureinfo]::InvariantCulture)) $Skus
    }

    # Owner decision 87: Microsoft's Modern Work Plan Comparison (Enterprise), footnote 2, ties the suites for frontline workers to a frontline plan. The names are read
    # from the catalogue (data/M365SkuData.json and data/M365SkuPricing.csv), so a frontline add-on added later is asked here too.
    It 'decision 87, every frontline add-on in the catalogue: Microsoft 365 E5 + <AddOn>, moved to Office 365 E1, never keeps the add-on' -ForEach @(
        $data = Get-Content -LiteralPath "$PSScriptRoot\..\data\M365SkuData.json" -Raw | ConvertFrom-Json -AsHashtable
        $priced = @(Import-Csv -LiteralPath "$PSScriptRoot\..\data\M365SkuPricing.csv" -Header 'Part', 'Price' | ForEach-Object Part)
        @($data.skuFriendlyNames.Keys) + @($data.suiteIncludes.Keys) + $priced | Where-Object { $_ -match '_FLW$|^SPE_F5_' } | Sort-Object -Unique | ForEach-Object { @{ AddOn = $_ } }
    ) {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('SPE_E5', $AddOn) @script:dcpP11Web)
        $move = @(Get-DcpCards $run 'FRONTLINE_RESCUE')
        $move.Count | Should -Be 1
        $move[0].Metadata['PlanTargetSku'] | Should -Be 'STANDARDPACK'
        @($run.Recs | Where-Object { @($_.Metadata['KeptWithMovedPlan']) -contains $AddOn }).Count | Should -Be 0
    }

    It 'decision 87, the class is closed: every catalogue name that says frontline is an add-on the part number tells, a plan, or the one license named here' {
        $data = Get-Content -LiteralPath (Join-Path $script:dcpRoot 'data\M365SkuData.json') -Raw | ConvertFrom-Json -AsHashtable
        $priced = @(Import-Csv -LiteralPath (Join-Path $script:dcpRoot 'data\M365SkuPricing.csv') | ForEach-Object SkuPartNumber)
        $said = @(@($data.skuFriendlyNames.Keys) + @($data.suiteIncludes.Keys) + $priced | Sort-Object -Unique | Where-Object { "$_ $($data.skuFriendlyNames[$_])" -match 'frontline|first ?line|FLW|deskless|\bF[1-5]\b' })
        @($said | Where-Object { $_ -match '_FLW$|^SPE_F5_' }).Count | Should -BeGreaterOrEqual 13 -Because 'the catalogue was read'
        # Plans and standalone workload licenses, and Defender for Endpoint F2 under its second part number, which 070 does not put forward.
        @($said | Where-Object { $_ -notmatch '_FLW$|^SPE_F5_' } | Sort-Object) | Should -Be @(@('DESKLESSPACK', 'DESKLESSPACK_USGOV_GCCHIGH', 'EXCHANGEDESKLESS', 'M365_F1', 'M365_F1_COMM', 'M365_F1_GOV',
            'Microsoft_365_F1_EEA_(no_Teams)', 'Microsoft_365_F3_EEA_(no_Teams)', 'Microsoft_Defender_for_Endpoint_F2', 'Office_365_F3_EEA_(no_Teams)', 'SHAREPOINTDESKLESS', 'SPE_F1') | Sort-Object)
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('SPE_E5', 'Microsoft_Defender_for_Endpoint_F2') @script:dcpP11Web)
        @($run.Recs | Where-Object { @(Get-DcpFlagged $_) -contains 'Microsoft_Defender_for_Endpoint_F2' }).Count | Should -Be 0
    }

    It 'decision 87: <Skus> to Office 365 E1, 070 keeps its claim on the <AddOn>: row <Row>, and <Scoped> with Conditional Access and Defender policies in scope' -ForEach @(
        @{ Skus = 'SPE_E5,SPE_F5_SEC'; AddOn = 'SPE_F5_SEC'; Row = '685.68'; Scoped = '588.00' }
        @{ Skus = 'SPE_E5,SPE_F5_SECCOMP'; AddOn = 'SPE_F5_SECCOMP'; Row = '740.88'; Scoped = '643.20' }
        @{ Skus = 'SPE_E5,SPE_F5_COMP'; AddOn = 'SPE_F5_COMP'; Row = '685.68'; Scoped = '588.00' }
        @{ Skus = 'SPE_E5,M365_SECURITY_COMPLIANCE_FOR_FLW'; AddOn = 'M365_SECURITY_COMPLIANCE_FOR_FLW'; Row = '776.88'; Scoped = '679.20' }
        @{ Skus = 'SPE_E5,DEFENDER_SUITE_FLW'; AddOn = 'DEFENDER_SUITE_FLW'; Row = '668.88'; Scoped = '571.20' }
        @{ Skus = 'SPE_E5,MDO_P2_FLW'; AddOn = 'MDO_P2_FLW'; Row = '656.88'; Scoped = '559.20' }
        @{ Skus = 'SPE_E5,DEFENDER_ENDPOINT_P2_FLW'; AddOn = 'DEFENDER_ENDPOINT_P2_FLW'; Row = '659.28'; Scoped = '561.60' }
    ) {
        foreach ($case in @(@{ Scope = @{}; Amount = $Row; Bought = '' }, @{ Scope = @{ Ca = $true; Mdo = $true }; Amount = $Scoped; Bought = 'AAD_PREMIUM,ATP_ENTERPRISE' })) {
            $scope = $case.Scope
            $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus ($Skus -split ',') @scope @script:dcpP11Web)
            $move = @(Get-DcpCards $run 'FRONTLINE_RESCUE')
            $move.Count | Should -Be 1
            $move[0].Metadata['PlanTargetSku'] | Should -Be 'STANDARDPACK'
            (@($move[0].Metadata['ExchangeTargetSkus'] | Where-Object { $_ -in 'AAD_PREMIUM', 'ATP_ENTERPRISE' } | Sort-Object) -join ',') | Should -Be $case.Bought
            @($run.Recs | Where-Object { $_.Savings -gt 0 -and @(Get-DcpFlagged $_) -contains $AddOn } | ForEach-Object Tag) | Should -Be @('DUPLICATE')
            Assert-DcpRowMoney $run.Row ([decimal]::Parse($case.Amount, [cultureinfo]::InvariantCulture)) $Skus
        }
    }

    It 'decision 87, (control) beside Microsoft 365 F3 the <AddOn> of Microsoft 365 E5 stays: no card books it, row 623.40' -ForEach @(
        'SPE_F5_SEC', 'SPE_F5_SECCOMP', 'SPE_F5_COMP', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'DEFENDER_SUITE_FLW', 'MDO_P2_FLW', 'DEFENDER_ENDPOINT_P2_FLW' | ForEach-Object { @{ AddOn = $_ } }
    ) {
        $seat = New-DcpSeat -Skus @('SPE_E5', $AddOn) @script:dcpP11Web
        $seat.Ctx.ArchiveStatus = 'None'; $seat.Ctx.ODStorageMB = [decimal]10
        $seat.Ctx.MissingDataSources = @($seat.Ctx.MissingDataSources | Where-Object { $_ -notin 'ArchiveSize', 'OneDriveUsage' })
        $run = Invoke-DcpSet -Seat $seat
        @(Get-DcpCards $run 'FRONTLINE')[0].Metadata['PlanTargetSku'] | Should -Be 'SPE_F1'
        @(Get-DcpCards $run 'DUPLICATE_NOTE')[0].Metadata['KeptWithMovedPlan'] | Should -Be @($AddOn)
        @($run.Recs | Where-Object { $_.Savings -gt 0 -and @(Get-DcpFlagged $_) -contains $AddOn }).Count | Should -Be 0
        Assert-DcpRowMoney $run.Row 623.40d $AddOn
    }

    It 'decision 87, (control) Microsoft 365 F1 is a frontline plan too: the <AddOn> of an unused Microsoft 365 E5 stays beside it, row 699.72' -ForEach @(
        @{ AddOn = 'SPE_F5_SEC' }, @{ AddOn = 'DEFENDER_SUITE_FLW' }
    ) {
        $seat = New-DcpSeat -Skus @('SPE_E5', $AddOn) -MailboxMb 1 @script:dcpP11Web
        $seat.Ctx.ArchiveStatus = 'None'; $seat.Ctx.ODStorageMB = [decimal]0; $seat.Ctx.EmailTotal = 0; $seat.Ctx.EmailRead = 0
        $seat.Ctx.Email = [pscustomobject]@{ 'Send Count' = 0; 'Receive Count' = 0; 'Read Count' = 0 }
        $seat.Ctx.OneDrive = [pscustomobject]@{ 'Viewed Or Edited File Count' = 0; 'Synced File Count' = 0; 'Shared Internally File Count' = 0; 'Shared Externally File Count' = 0 }
        $seat.Ctx.MissingDataSources = @($seat.Ctx.MissingDataSources | Where-Object { $_ -notin 'ArchiveSize', 'OneDriveUsage' })
        $run = Invoke-DcpSet -Seat $seat
        @(Get-DcpCards $run 'FRONTLINE')[0].Metadata['PlanTargetSku'] | Should -Be 'M365_F1'
        @(Get-DcpCards $run 'DUPLICATE_NOTE')[0].Metadata['KeptWithMovedPlan'] | Should -Be @($AddOn)
        @($run.Recs | Where-Object { $_.Savings -gt 0 -and @(Get-DcpFlagged $_) -contains $AddOn }).Count | Should -Be 0
        Assert-DcpRowMoney $run.Row 699.72d $AddOn
    }

    It 'decision 87, one rescue and two candidate plans: with a large archive and both policies in scope Microsoft 365 F3 wins, the <AddOn> stays with it, and no Defender for Office 365 is bought' -ForEach @(
        @{ AddOn = 'SPE_F5_SEC' }, @{ AddOn = 'DEFENDER_SUITE_FLW' }
    ) {
        $seat = New-DcpSeat -Skus @('SPE_E5', $AddOn) -Ca -Mdo @script:dcpP11Web
        $seat.Ctx.ArchiveSizeMB = [decimal]60000; $seat.Ctx.ODStorageMB = [decimal]10
        $seat.Ctx.MissingDataSources = @($seat.Ctx.MissingDataSources | Where-Object { $_ -notin 'ArchiveSize', 'OneDriveUsage' })
        $run = Invoke-DcpSet -Seat $seat
        $move = @(Get-DcpCards $run 'FRONTLINE_RESCUE')
        $move.Count | Should -Be 1
        $move[0].Metadata['PlanTargetSku'] | Should -Be 'SPE_F1'
        @($move[0].Metadata['ExchangeTargetSkus']) | Should -Be @('SPE_F1', 'EXCHANGEARCHIVE_ADDON')
        @(Get-DcpCards $run 'DUPLICATE_NOTE')[0].Metadata['KeptWithMovedPlan'] | Should -Be @($AddOn)
        Assert-DcpRowMoney $run.Row 592.20d $AddOn
    }

    It 'decision 87: an add-on that goes covers nothing. Microsoft 365 E5 + Defender Suite (FLW) + Entra ID P2 to Office 365 E1: the suite is booked, the P2 stays, row 668.88' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('SPE_E5', 'DEFENDER_SUITE_FLW', 'AAD_PREMIUM_P2') @script:dcpP11Web)
        $duplicate = @(Get-DcpCards $run 'DUPLICATE')
        $duplicate.Count | Should -Be 1
        Get-DcpFlagged $duplicate[0] | Should -Be @('DEFENDER_SUITE_FLW')
        $duplicate[0].Metadata['KeptWithMovedPlan'] | Should -Be @('AAD_PREMIUM_P2')
        Assert-DcpRowMoney $run.Row 668.88d 'E5 + Defender Suite (FLW) + P2'
    }

    # The frontline plans this card moves a suite without Teams to have part numbers of their own.
    It 'decision 87, a suite without Teams: the <AddOn> of Microsoft 365 E5 (no Teams) <Outcome> with <Target>, row <Row>' -ForEach @(
        @{ AddOn = 'SPE_F5_SEC'; Archive = 'unread'; Target = 'Office_365_E1_(no_Teams)'; Outcome = 'is booked by 070'; Row = '626.04' }
        @{ AddOn = 'SPE_F5_SEC'; Archive = 'none'; Target = 'Microsoft_365_F3_EEA_(no_Teams)'; Outcome = 'stays'; Row = '541.56' }
        @{ AddOn = 'DEFENDER_SUITE_FLW'; Archive = 'unread'; Target = 'Office_365_E1_(no_Teams)'; Outcome = 'is booked by 070'; Row = '609.24' }
        @{ AddOn = 'DEFENDER_SUITE_FLW'; Archive = 'none'; Target = 'Microsoft_365_F3_EEA_(no_Teams)'; Outcome = 'stays'; Row = '541.56' }
    ) {
        $seat = New-DcpSeat -Skus @('Microsoft_365_E5_(no_Teams)', $AddOn) @script:dcpP11Web
        if ($Archive -eq 'none') {
            $seat.Ctx.ArchiveStatus = 'None'; $seat.Ctx.ODStorageMB = [decimal]10
            $seat.Ctx.MissingDataSources = @($seat.Ctx.MissingDataSources | Where-Object { $_ -notin 'ArchiveSize', 'OneDriveUsage' })
        }
        $run = Invoke-DcpSet -Seat $seat
        $move = @(Get-DcpCards $run 'FRONTLINE') + @(Get-DcpCards $run 'FRONTLINE_RESCUE')
        $move.Count | Should -Be 1
        $move[0].Metadata['PlanTargetSku'] | Should -Be $Target
        @($run.Recs | Where-Object { $_.Savings -gt 0 -and @(Get-DcpFlagged $_) -contains $AddOn }).Count | Should -Be $(if ($Archive -eq 'none') { 0 } else { 1 })
        Assert-DcpRowMoney $run.Row ([decimal]::Parse($Row, [cultureinfo]::InvariantCulture)) $AddOn
    }

    # Owner decision 97: an account whose archive needs expanded capacity has two candidate plans, and the one that leaves the whole account the larger saving wins.
    It 'decision 97, <Skus><In>: <Plan> wins on the account''s total (<Row>, the other plan <Other>) though the card alone saves more with the other plan' -ForEach @(
        @{ Skus = 'SPE_E3,AAD_PREMIUM'; In = ''; Scope = @{}; Plan = 'SPE_F1'; Card = '335.76'; Row = '412.68'; Other = '340.44' }
        @{ Skus = 'SPE_E3,INTUNE_A'; In = ''; Scope = @{}; Plan = 'SPE_F1'; Card = '335.76'; Row = '418.56'; Other = '340.44' }
        @{ Skus = 'SPE_E5,SPE_F5_SECCOMP'; In = ''; Scope = @{}; Plan = 'STANDARDPACK'; Card = '596.88'; Row = '740.88'; Other = '623.40' }
        @{ Skus = 'SPE_E5,M365_SECURITY_COMPLIANCE_FOR_FLW'; In = ', both policies in scope'; Scope = @{ Ca = $true; Mdo = $true }; Plan = 'STANDARDPACK'; Card = '499.20'; Row = '679.20'; Other = '623.40' }
    ) {
        $run = Invoke-DcpSet -Seat (script:New-DcpLargeArchiveSeat ($Skus -split ',') $Scope)
        $move = @(Get-DcpCards $run 'FRONTLINE_RESCUE')
        $move.Count | Should -Be 1
        $move[0].Metadata['PlanTargetSku'] | Should -Be $Plan
        $move[0].Savings | Should -Be ([decimal]::Parse($Card, [cultureinfo]::InvariantCulture))
        @(Get-DcpCards $run 'DUPLICATE').Count | Should -Be 1
        Assert-DcpRowMoney $run.Row ([decimal]::Parse($Row, [cultureinfo]::InvariantCulture)) $Skus
    }

    It 'decision 97, (control) equal account totals keep the plan whose card saves more: <Skus> with <License> at <Price> a month is <Row> either way, and <Plan> stays the choice' -ForEach @(
        # Office 365 E1: 596.88 and the Intune stays. Microsoft 365 F3: 592.20 + 4.68 for the Intune it covers.
        @{ Skus = 'SPE_E5,INTUNE_A'; License = 'INTUNE_A'; Price = '0.39'; Scope = @{}; Plan = 'STANDARDPACK'; Row = '596.88' }
        # Microsoft 365 F3: 623.40 and the add-on stays. Office 365 E1: 499.20 + 124.20 for the add-on.
        @{ Skus = 'SPE_E5,SPE_F5_SECCOMP'; License = 'SPE_F5_SECCOMP'; Price = '10.35'; Scope = @{ Ca = $true; Mdo = $true }; Plan = 'SPE_F1'; Row = '623.40' }
    ) {
        $prices = $script:dcpSku.MonthlyPrices; $saved = $prices[$License]
        try {
            $prices[$License] = [decimal]::Parse($Price, [cultureinfo]::InvariantCulture)
            $run = Invoke-DcpSet -Seat (script:New-DcpLargeArchiveSeat ($Skus -split ',') $Scope)
            @(Get-DcpCards $run 'FRONTLINE_RESCUE')[0].Metadata['PlanTargetSku'] | Should -Be $Plan
            Assert-DcpRowMoney $run.Row ([decimal]::Parse($Row, [cultureinfo]::InvariantCulture)) $Skus
        } finally { $prices[$License] = $saved }
    }

    # The engine holds a card afterwards: on recent Copilot use (Microsoft 365 F3 always, Office 365 E1 where each app is also used on the web) and on Azure Virtual Desktop
    # access rights (Office 365 E1 has none, Microsoft 365 F3 has). A held plan books nothing, so the account totals are not compared and the plan is the one chosen before.
    It 'decision 97 is not asked where the engine will hold one of the plans: <Skus>, <Case>, moves to <Plan> and the row is <Row>' -ForEach @(
        @{ Skus = 'SPE_E3,INTUNE_A'; Case = 'Copilot in Word'; Copilot = $true; Avd = ''; Scope = @{}; Plan = 'STANDARDPACK'; Row = '340.44' }
        # The F5 add-on keeps the archive with Microsoft 365 F3, which makes that held plan the larger card saving.
        @{ Skus = 'SPE_E5,SPE_F5_COMP'; Case = 'Copilot in Word'; Copilot = $true; Avd = ''; Scope = @{}; Plan = 'STANDARDPACK'; Row = '685.68' }
        @{ Skus = 'SPE_E3,MCOSTANDARD'; Case = 'Azure Virtual Desktop in use, both policies in scope'; Copilot = $false; Avd = 'InUse'; Scope = @{ Ca = $true; Mdo = $true }; Plan = 'SPE_F1'; Row = '315.00' }
        @{ Skus = 'SPE_E3,MCOSTANDARD'; Case = 'Azure Virtual Desktop not read, both policies in scope'; Copilot = $false; Avd = 'Unknown'; Scope = @{ Ca = $true; Mdo = $true }; Plan = 'SPE_F1'; Row = '315.00' }
        @{ Skus = 'SPE_E3,INTUNE_A'; Case = '(control) Azure Virtual Desktop set up and not used'; Copilot = $false; Avd = 'NoUse'; Scope = @{}; Plan = 'SPE_F1'; Row = '418.56' }
        @{ Skus = 'SPE_E3,INTUNE_A,WIN10_VDA_E3'; Case = '(control) Azure Virtual Desktop in use and another license keeps the right'; Copilot = $false; Avd = 'InUse'; Scope = @{}; Plan = 'SPE_F1'; Row = '418.56' }
    ) {
        $seat = script:New-DcpLargeArchiveSeat ($Skus -split ',') $Scope
        if ($Copilot) {
            $day = $script:dcpNow.AddDays(-10).ToString('yyyy-MM-dd')
            $seat.Ctx.CopilotUsage = [pscustomobject]@{ 'Report Refresh Date' = $day; 'Report Period' = '90'; 'User Principal Name' = $seat.Ctx.UPN; 'Last Activity Date' = $day; 'Word Copilot Last Activity Date' = $day }
        }
        if ($Avd -eq 'Unknown') { $seat.Tenant.AvdEvidence = @{ Loaded = $false } }
        elseif ($Avd) { $seat.Tenant.AvdEvidence = @{ Loaded = $true; AppPresent = $true; SignInsRead = $true; SignInsComplete = $true; OtherUserSignIns = $(if ($Avd -eq 'InUse') { 3 } else { 0 }); WindowDays = 30 } }
        # The list of switched-off plans per license: without it no license is verified to keep the right.
        $seat.Tenant.UserLicenseOffTokensMap = @{ $seat.Ctx.UPN = @{} }
        $run = Invoke-DcpSet -Seat $seat
        $move = @(Get-DcpCards $run 'FRONTLINE_RESCUE')
        $move.Count | Should -Be 1 -Because 'the card stays booked'
        $move[0].Metadata['PlanTargetSku'] | Should -Be $Plan
        Assert-DcpRowMoney $run.Row ([decimal]::Parse($Row, [cultureinfo]::InvariantCulture)) $Skus
    }

    It 'the archive that a frontline compliance add-on keeps is not bought again: <Skus>, large archive, both policies in scope, row <Row>' -ForEach @(
        @{ Skus = 'SPE_E5,SPE_F5_COMP'; Row = '602.64'; Dropped = '' }
        # 070 puts the archiving add-on forward because the F5 add-on includes it: the move may not buy what 070 says to remove.
        @{ Skus = 'SPE_E5,SPE_F5_COMP,EXCHANGEARCHIVE_ADDON'; Row = '633.84'; Dropped = 'EXCHANGEARCHIVE_ADDON' }
    ) {
        $run = Invoke-DcpSet -Seat (script:New-DcpLargeArchiveSeat ($Skus -split ',') @{ Ca = $true; Mdo = $true })
        $move = @(Get-DcpCards $run 'FRONTLINE_RESCUE')
        $move.Count | Should -Be 1
        @($move[0].Metadata['ExchangeTargetSkus']) | Should -Be @('SPE_F1', 'ATP_ENTERPRISE')
        $move[0].Metadata['ArchiveCapacityBasis'] | Should -Be 'RetainedModernEoa'
        @($move[0].Metadata['RequiredArchiveSkus']) | Should -Be @('SPE_F5_COMP')
        $move[0].Text | Should -BeLike '*through the verified retained Microsoft 365 F5 Compliance Add-on;*The retained Microsoft 365 F5 Compliance Add-on includes Exchange Online Archiving, so no separate archiving add-on is needed.*'
        $move[0].Text | Should -Not -BeLike '*Online Archiving add-on*'
        (@($run.Recs | Where-Object { $_.Tag -eq 'DUPLICATE' } | ForEach-Object { Get-DcpFlagged $_ }) -join ',') | Should -Be $Dropped
        Assert-DcpRowMoney $run.Row ([decimal]::Parse($Row, [cultureinfo]::InvariantCulture)) $Skus
    }

    It '(control) the archive plan of the frontline compliance add-on is switched off: it keeps no archive, so Microsoft 365 F3 would need the archiving add-on and Office 365 E1 wins with 588.00' {
        $seat = script:New-DcpLargeArchiveSeat @('SPE_E5', 'SPE_F5_COMP') @{ Ca = $true; Mdo = $true }
        $seat.Tenant.UserDisabledPlansMap[$seat.Ctx.UPN] = @('EXCHANGE_ARCHIVE')
        $run = Invoke-DcpSet -Seat $seat
        $move = @(Get-DcpCards $run 'FRONTLINE_RESCUE')
        $move[0].Metadata['PlanTargetSku'] | Should -Be 'STANDARDPACK'
        $move[0].Metadata['ArchiveCapacityBasis'] | Should -Be 'PurchasedModernEoa'
        @($move[0].Metadata['ExchangeTargetSkus']) | Should -Contain 'EXCHANGEARCHIVE_ADDON'
        Assert-DcpRowMoney $run.Row 588.00d 'E5 + F5 Compliance, archive plan off'
    }

    It 'a move that is not booked (no hold answer this run) changes nothing: 070 keeps its claim on the EMS' {
        $seat = New-DcpSeat -Skus @('SPE_E3', 'EMS') @script:dcpP11Web
        $seat.Tenant.ExoDataPopulated = $false; $seat.Tenant.ExoConnected = $false
        $seat.Ctx.MailboxType = ''
        $run = Invoke-DcpSet -Seat $seat
        @($run.Recs | Where-Object { $_.Tag -in 'FRONTLINE', 'FRONTLINE_RESCUE' -and $_.Savings -gt 0 }).Count | Should -Be 0
        $duplicate = @(Get-DcpCards $run 'DUPLICATE')
        $duplicate.Count | Should -Be 1
        Get-DcpFlagged $duplicate[0] | Should -Be @('EMS')
    }

    It '(control) with no move of the suite 230 and 070 decide as before: Microsoft 365 E5 + <Extra>, e-mail only, books the <Extra> once' -ForEach @(
        @{ Extra = 'AAD_PREMIUM_P2' }
        @{ Extra = 'THREAT_INTELLIGENCE' }
    ) {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('SPE_E5', $Extra) -Mailbox UserMailbox -Active -NoTeams)
        @($run.Recs | Where-Object { $_.Savings -gt 0 -and @(Get-DcpFlagged $_) -contains $Extra }).Count | Should -Be 1
    }
}

Describe 'P13 -- 070 says that a frontline add-on cannot be kept with the plan a booked 080 card proposes (owner decisions 87 and 99) -- 2027-01-02' {
    BeforeAll {
        if (-not (Get-Module AssessmentText)) { Import-Module (Join-Path $script:dcpRoot 'modules\AssessmentText.psm1') -DisableNameChecking }
        # Office on the web only, archive not read: with Microsoft 365 E5 card 080 books the move to Office 365 E1.
        function script:New-DcpWebSeat {
            param([string[]]$Skus, [string]$Off)
            $seat = New-DcpSeat -Skus $Skus -Mailbox UserMailbox -Active -NoTeams -Web
            if ($Off) {
                $map = @{ $seat.Ctx.UPN = @{ SPE_E5 = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Off), [StringComparer]::OrdinalIgnoreCase) } }
                $seat.Tenant.UserLicenseOffTokensMap = $map; $seat.Inventory.UserLicenseOffTokensMap = $map
            }
            return $seat
        }
        # The run with the short summary of the customer report beside it.
        function script:Get-DcpReviewed {
            param($Seat)
            $Seat.Tenant.IncludeAssessmentText = $true
            $run = Invoke-DcpSet -Seat $Seat
            $evidence = New-LoaPresentationEvidence -Tenant $Seat.Tenant -Inventory $Seat.Inventory -SharePointLoaded $true
            $run.Summary = [string](New-LoaAssessmentPresentation -Context $Seat.Ctx -Recommendations $run.Recs -Row $run.Row -Evidence $evidence).Summary
            return $run
        }
        $script:dcpEuro = [string][char]0x20AC
        $script:dcpNewWords = 'cannot be kept|\(today |Consider releasing'
    }

    It '<Form>: <Skus><With>' -ForEach @(
        @{ Form = 'one add-on'; Skus = 'SPE_E5,SPE_F5_SEC'; With = ''; Off = ''; Tag = 'DUPLICATE'; Amount = '88.80'
            Card = 'Redundant with suite: Microsoft 365 F5 Security Add-on (today fully covered by Microsoft 365 E5). Consider releasing it: it is not needed beside Microsoft 365 E5 and cannot be kept with Office 365 E1, the plan another assessment proposes.'
            Summary = 'Consider releasing Microsoft 365 F5 Security Add-on: it is not needed today and cannot be kept with Office 365 E1.' }
        @{ Form = 'two add-ons'; Skus = 'SPE_E5,SPE_F5_SEC,DEFENDER_ENDPOINT_P2_FLW'; With = ''; Off = ''; Tag = 'DUPLICATE'; Amount = '151.20'
            Card = 'Redundant with suite: Defender for Endpoint F2 (FLW) (today included in Microsoft 365 E5); Microsoft 365 F5 Security Add-on (today fully covered by Microsoft 365 E5). Consider releasing them: they are not needed beside Microsoft 365 E5 and cannot be kept with Office 365 E1, the plan another assessment proposes.'
            Summary = 'Consider releasing Defender for Endpoint F2 (FLW) and Microsoft 365 F5 Security Add-on: they are not needed today and cannot be kept with Office 365 E1.' }
        @{ Form = 'three add-ons'; Skus = 'SPE_E5,SPE_F5_SEC,DEFENDER_ENDPOINT_P2_FLW,MDO_P2_FLW'; With = ''; Off = ''; Tag = 'DUPLICATE'; Amount = '211.20'
            Card = 'Redundant with suite: Defender for Endpoint F2 (FLW) (today included in Microsoft 365 E5); Defender for Office 365 F2 (FLW) (today included in Microsoft 365 E5); Microsoft 365 F5 Security Add-on (today fully covered by Microsoft 365 E5). Consider releasing them: they are not needed beside Microsoft 365 E5 and cannot be kept with Office 365 E1, the plan another assessment proposes.'
            Summary = 'Consider releasing Defender for Endpoint F2 (FLW), Defender for Office 365 F2 (FLW) and Microsoft 365 F5 Security Add-on: they are not needed today and cannot be kept with Office 365 E1.' }
        @{ Form = 'an add-on and another license'; Skus = 'SPE_E5,SPE_F5_SEC,MCOSTANDARD'; With = ''; Off = ''; Tag = 'DUPLICATE'; Amount = '171.60'
            Card = 'Redundant with suite: Skype for Business Online (Plan 2) (included in Microsoft 365 E5); Microsoft 365 F5 Security Add-on (today fully covered by Microsoft 365 E5). The redundant SKU(s) may be candidates for removal. Microsoft 365 F5 Security Add-on cannot be kept with Office 365 E1, the plan another assessment proposes.'
            Summary = 'Keep services covered by Skype for Business Online (Plan 2) enabled in the retained plan. Consider releasing Microsoft 365 F5 Security Add-on: it is not needed today and cannot be kept with Office 365 E1.' }
        @{ Form = 'coverage not fully verified'; Skus = 'SPE_E5,SPE_F5_SEC,CONTOSO_UNKNOWN'; With = ', an unknown license'; Off = ''; Tag = 'DUPLICATE_REVIEW'; Amount = '88.80'
            Card = 'Likely redundant with suite: Microsoft 365 F5 Security Add-on (fully covered by Microsoft 365 E5). User also has unmapped SKU(s) -- review coverage manually before removing. Microsoft 365 F5 Security Add-on cannot be kept with Office 365 E1, the plan another assessment proposes.'
            Summary = 'The audit found overlapping coverage for Microsoft 365 F5 Security Add-on. Releasing it depends on keeping each required service enabled in the retained plan. Microsoft 365 F5 Security Add-on cannot be kept with Office 365 E1. Some license coverage could not be verified.' }
        @{ Form = 'coverage not fully verified'; Skus = 'SPE_E5,SPE_F5_SEC'; With = ', a plan of the suite switched off'; Off = 'THREAT_INTELLIGENCE'; Tag = 'DUPLICATE'; Amount = '88.80'
            Card = 'Redundant with suite: Microsoft 365 F5 Security Add-on (fully covered by Microsoft 365 E5, whose Microsoft Defender for Office 365 (Plan 2) plan is switched off for this user). Switch that plan back on before removing Microsoft 365 F5 Security Add-on, which provides the service until then. The redundant SKU(s) may be candidates for removal. Microsoft 365 F5 Security Add-on cannot be kept with Office 365 E1, the plan another assessment proposes.'
            Summary = 'Keep services covered by Microsoft 365 F5 Security Add-on enabled in the retained plan. Microsoft 365 F5 Security Add-on cannot be kept with Office 365 E1.' }
    ) {
        $run = Get-DcpReviewed (New-DcpWebSeat -Skus ($Skus -split ',') -Off $Off)
        $move = @(Get-DcpCards $run 'FRONTLINE_RESCUE')
        $move.Count | Should -Be 1
        $move[0].Metadata['PlanTargetSku'] | Should -Be 'STANDARDPACK'
        $move[0].Metadata.ContainsKey('PendingKeptDuplicates') | Should -BeFalse -Because 'the engine settles the working key'
        $duplicate = @(Get-DcpCards $run $Tag)
        $duplicate.Count | Should -Be 1
        $duplicate[0].Text | Should -BeExactly "$Card Annual overlap cost: $($script:dcpEuro)$Amount."
        Assert-DcpSaving $duplicate[0] ([decimal]::Parse($Amount, [cultureinfo]::InvariantCulture)) 'the claim is not changed by its words'
        $run.Summary.StartsWith("$Summary ", [StringComparison]::Ordinal) | Should -BeTrue -Because "the summary opens with it, but reads: $($run.Summary)"
    }

    It 'beside a license that stays with the new plan the card names the add-on, never "it": Microsoft 365 E5 + F5 Security + EMS E3' {
        # The dashboard shows a sentence that starts with "Consider" last, where "it" would read as the EMS that stays.
        $run = Get-DcpReviewed (New-DcpWebSeat -Skus @('SPE_E5', 'SPE_F5_SEC', 'EMS'))
        @(Get-DcpCards $run 'DUPLICATE')[0].Text | Should -BeExactly ('Redundant with suite: Microsoft 365 F5 Security Add-on (today fully covered by Microsoft 365 E5). The redundant SKU(s) may be candidates for removal. ' +
            'Enterprise Mobility + Security E3 stays with the plan another assessment for this account proposes (Office 365 E1), which does not cover what Microsoft 365 E5 covers today, and is not counted here. ' +
            "Microsoft 365 F5 Security Add-on cannot be kept with Office 365 E1, the plan another assessment proposes. Annual overlap cost: $($script:dcpEuro)88.80.")
        $run.Summary | Should -BeLike 'Consider releasing Microsoft 365 F5 Security Add-on: it is not needed today and cannot be kept with Office 365 E1. *'
    }

    It 'a summary of two findings names only the other license as covered elsewhere: Office 365 E5 + Defender for Office 365 F2 + Skype' {
        $run = Get-DcpReviewed (New-DcpWebSeat -Skus @('ENTERPRISEPREMIUM', 'MDO_P2_FLW', 'MCOSTANDARD'))
        $run.Summary | Should -BeLike ('The audit found overlapping coverage for Skype for Business Online (Plan 2). Releasing it depends on keeping each required service enabled in the retained plan. ' +
            'Consider releasing Defender for Office 365 F2 (FLW): it is not needed today and cannot be kept with Office 365 E1. *')
    }

    # Every other path keeps the old text, byte for byte.
    It '(control) <Case>: the words of 070 do not change' -ForEach @(
        @{ Case = 'no move of the suite'; Skus = 'SPE_E5,SPE_F5_SEC'; How = 'NoWeb'; Booked = $false
            Card = 'Redundant with suite: Microsoft 365 F5 Security Add-on (fully covered by Microsoft 365 E5). The redundant SKU(s) may be candidates for removal. Annual overlap cost: {0}88.80.' }
        @{ Case = 'the move is not booked (no hold answer this run)'; Skus = 'SPE_E5,SPE_F5_SEC'; How = 'NoExo'; Booked = $false
            Card = 'Redundant with suite: Microsoft 365 F5 Security Add-on (fully covered by Microsoft 365 E5). The redundant SKU(s) may be candidates for removal. Annual overlap cost: {0}88.80.' }
        @{ Case = 'the engine sets the move to EUR 0 after 080 returned it (Azure Virtual Desktop in use)'; Skus = 'SPE_E5,SPE_F5_SEC'; How = 'Avd'; Booked = $false
            Card = 'Redundant with suite: Microsoft 365 F5 Security Add-on (fully covered by Microsoft 365 E5). The redundant SKU(s) may be candidates for removal. Annual overlap cost: {0}88.80.' }
        @{ Case = 'the move is booked and the license is not a frontline add-on'; Skus = 'SPE_E5,MCOSTANDARD'; How = ''; Booked = $true
            Card = 'Redundant with suite: Skype for Business Online (Plan 2) (included in Microsoft 365 E5). The redundant SKU(s) may be candidates for removal. Annual overlap cost: {0}82.80.' }
    ) {
        $seat = New-DcpWebSeat -Skus ($Skus -split ',')
        if ($How -eq 'NoWeb') { $seat = New-DcpSeat -Skus ($Skus -split ',') -Mailbox UserMailbox -Active -NoTeams }
        if ($How -eq 'NoExo') { $seat.Tenant.ExoDataPopulated = $false; $seat.Tenant.ExoConnected = $false; $seat.Ctx.MailboxType = '' }
        if ($How -eq 'Avd') { $seat.Tenant.AvdEvidence = @{ Loaded = $true; AppPresent = $true; SignInsRead = $true; SignInsComplete = $true; OtherUserSignIns = 3; WindowDays = 30 } }
        $run = Get-DcpReviewed $seat
        if ($How -eq 'Avd') {
            $held = @(Get-DcpCards $run 'FRONTLINE_BLOCKED')
            $held.Count | Should -Be 1 -Because 'the card is there, without a saving'
            $held[0].Metadata.ContainsKey('PendingKeptDuplicates') | Should -BeFalse
        }
        (@($run.Recs | Where-Object { $_.Tag -in 'FRONTLINE', 'FRONTLINE_RESCUE' -and $_.Savings -gt 0 }).Count -gt 0) | Should -Be $Booked
        $duplicate = @(Get-DcpCards $run 'DUPLICATE')
        $duplicate.Count | Should -Be 1
        $duplicate[0].Text | Should -BeExactly ($Card -f $script:dcpEuro)
        $duplicate[0].Metadata.ContainsKey('NotWithMovedPlan') | Should -BeFalse
        $run.Summary | Should -Not -Match $script:dcpNewWords
    }

    It '(control) beside Microsoft 365 F3, a frontline plan, the add-on stays and no card says that it cannot be kept' {
        $seat = New-DcpWebSeat -Skus @('SPE_E5', 'SPE_F5_SEC')
        $seat.Ctx.ArchiveStatus = 'None'; $seat.Ctx.ODStorageMB = [decimal]10
        $seat.Ctx.MissingDataSources = @($seat.Ctx.MissingDataSources | Where-Object { $_ -notin 'ArchiveSize', 'OneDriveUsage' })
        $run = Get-DcpReviewed $seat
        @(Get-DcpCards $run 'FRONTLINE')[0].Metadata['PlanTargetSku'] | Should -Be 'SPE_F1'
        @(Get-DcpCards $run 'DUPLICATE_NOTE').Count | Should -Be 1
        @($run.Recs | Where-Object { $_.Text -match $script:dcpNewWords }).Count | Should -Be 0
        $run.Summary | Should -Not -Match $script:dcpNewWords
    }

    # Owner decision 103: the add-on can be used with a frontline plan that stays, so the text is the one without decision 99. The claim stays as it was (register item 84).
    It 'a frontline plan that takes the add-on stays (<Stays>): the words of 070 do not change, row <Row>: <Skus>' -ForEach @(
        @{ Stays = 'Microsoft 365 F3'; Skus = 'SPE_E5,SPE_F1,SPE_F5_SEC'; Name = 'Microsoft 365 F5 Security Add-on'; Beside = ''; Amount = '88.80'; Row = 685.68d }
        @{ Stays = 'Microsoft 365 F3, held first'; Skus = 'SPE_F1,SPE_E5,SPE_F5_SEC'; Name = 'Microsoft 365 F5 Security Add-on'; Beside = ''; Amount = '88.80'; Row = 697.32d }
        @{ Stays = 'Microsoft 365 F3 without Teams'; Skus = 'SPE_E5,Microsoft_365_F3_EEA_(no_Teams),SPE_F5_SEC'; Name = 'Microsoft 365 F5 Security Add-on'; Beside = ''; Amount = '88.80'; Row = 685.68d }
        @{ Stays = 'Microsoft 365 F1'; Skus = 'SPE_E5,M365_F1,SPE_F5_SEC'; Name = 'Microsoft 365 F5 Security Add-on'; Beside = ''; Amount = '88.80'; Row = 685.68d }
        @{ Stays = 'Microsoft 365 F3'; Skus = 'SPE_E5,SPE_F1,DEFENDER_SUITE_FLW'; Name = 'Microsoft 365 Defender Suite (FLW)'; Beside = ''; Amount = '72.00'; Row = 668.88d }
        # 070 put EMS E3 forward and the move keeps it (register item 74), so its sentence is on the card.
        @{ Stays = 'Office 365 F3 with EMS E3'; Skus = 'SPE_E5,DESKLESSPACK,EMS,SPE_F5_SEC'; Name = 'Microsoft 365 F5 Security Add-on'; Amount = '88.80'; Row = 685.68d
            Beside = ' Enterprise Mobility + Security E3 stays with the plan another assessment for this account proposes (Office 365 E1), which does not cover what Microsoft 365 E5 covers today, and is not counted here.' }
    ) {
        $run = Get-DcpReviewed (New-DcpWebSeat -Skus ($Skus -split ','))
        $move = @(Get-DcpCards $run 'FRONTLINE_RESCUE')
        $move.Count | Should -Be 1
        Assert-DcpSaving $move[0] 596.88d 'the move to Office 365 E1 is booked'
        $move[0].Metadata.ContainsKey('PendingKeptDuplicates') | Should -BeFalse -Because 'the engine settles the working key'
        $duplicate = @(Get-DcpCards $run 'DUPLICATE')
        $duplicate.Count | Should -Be 1
        $duplicate[0].Text | Should -BeExactly "Redundant with suite: $Name (fully covered by Microsoft 365 E5). The redundant SKU(s) may be candidates for removal.$Beside Annual overlap cost: $($script:dcpEuro)$Amount."
        Assert-DcpSaving $duplicate[0] ([decimal]::Parse($Amount, [cultureinfo]::InvariantCulture)) 'the claim stands'
        $duplicate[0].Metadata.ContainsKey('NotWithMovedPlan') | Should -BeFalse
        $run.Summary | Should -BeLike "Keep services covered by $Name enabled in the retained plan. *"
        $run.Summary | Should -Not -Match $script:dcpNewWords
        Assert-DcpRowMoney $run.Row $Row $Skus
    }

    It '(control) <Case>: 070 still says that the add-on cannot be kept with <Plan>' -ForEach @(
        @{ Case = 'Office 365 F3 without EMS E3 does not take the add-on'; Skus = 'SPE_E5,DESKLESSPACK,SPE_F5_SEC'; Plan = 'Office 365 E1' }
        @{ Case = 'EMS E3 leaves with the suite (Cloud PC, Microsoft 365 E3 covers it), so Office 365 F3 no longer takes it'; Skus = 'SPE_E5,DESKLESSPACK,EMS,SPE_F5_SEC,CPC_E_2C_8GB_128GB'; Plan = 'Microsoft 365 E3' }
        @{ Case = 'Exchange Online Kiosk is not such a plan'; Skus = 'SPE_E5,EXCHANGEDESKLESS,SPE_F5_SEC'; Plan = 'Office 365 E1' }
    ) {
        $run = Get-DcpReviewed (New-DcpWebSeat -Skus ($Skus -split ','))
        @(Get-DcpCards $run 'DUPLICATE')[0].Text | Should -BeLike "*cannot be kept with $Plan, the plan another assessment proposes. Annual overlap cost: *"
        $run.Summary | Should -BeLike "*Consider releasing Microsoft 365 F5 Security Add-on: it is not needed today and cannot be kept with $Plan. *"
    }

    It 'an add-on that another suite covers is not named: its claim does not rest on the suite that moves' {
        $card = [Recommendation]::new()
        $card.Tag = 'DUPLICATE'; $card.Savings = 88.80; $card.Confidence = 'High'
        $card.Text = "Redundant with suite: Microsoft 365 F5 Security Add-on (fully covered by Microsoft 365 E5). The redundant SKU(s) may be candidates for removal. Annual overlap cost: $($script:dcpEuro)88.80."
        $card.Metadata = @{ FlaggedSkus = [string[]]@('SPE_F5_SEC'); CoveredBy = @{ SPE_F5_SEC = 'SPE_E5' }; ClaimHits = [ordered]@{ SPE_F5_SEC = 'Microsoft 365 F5 Security Add-on (fully covered by Microsoft 365 E5)' } }
        $before = $card.Text
        $say = { param($Moved) & (Get-Module Helpers) { param($p, $m) Set-LoaDuplicateClaimNotWithTarget -PriorResults $p -Skus @('SPE_F5_SEC') -MovedSku $m -TargetSku 'STANDARDPACK' } @{ DUPLICATE = @($card) } $Moved }
        & $say 'ENTERPRISEPREMIUM'
        $card.Text | Should -BeExactly $before
        & $say 'SPE_E5'
        $card.Text | Should -BeLike '*(today fully covered by Microsoft 365 E5). Consider releasing it: *' -Because 'the same call with the suite that does move changes it'
    }
}

Describe 'P12 -- a Business Basic that 195 consolidates with the desktop apps license is not booked again by 090 or 256 (register item 56, owner decision 71 option A) -- 2027-01-01' {
    BeforeAll {
        $script:dcpP12Mail = @{ Mailbox = 'UserMailbox'; Active = $true; NoTeams = $true }
        $script:dcpP12Pair = @('O365_BUSINESS_ESSENTIALS', 'O365_BUSINESS')
    }

    It '<Skus>, no Teams use<Why>: 195 books the pair once, 090 is a EUR 0 note, 256 writes no card, row 62.16' -ForEach @(
        @{ Skus = 'O365_BUSINESS_ESSENTIALS,O365_BUSINESS'; Why = ''; More = @{} }
        @{ Skus = 'O365_BUSINESS,O365_BUSINESS_ESSENTIALS'; Why = ' (the other order)'; More = @{} }
        @{ Skus = 'SMB_BUSINESS_ESSENTIALS,O365_BUSINESS'; Why = ' (the legacy spelling)'; More = @{} }
        @{ Skus = 'O365_BUSINESS_ESSENTIALS,O365_BUSINESS'; Why = ', Business tenant'; More = @{ Family = 'Business' } }
        @{ Skus = 'O365_BUSINESS_ESSENTIALS,O365_BUSINESS'; Why = ', Office on the web'; More = @{ Web = $true } }
        @{ Skus = 'O365_BUSINESS_ESSENTIALS,O365_BUSINESS'; Why = ', on hold'; More = @{ Hold = $true } }
    ) {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus ($Skus -split ',') @script:dcpP12Mail @More)
        $bundle = @(Get-DcpCards $run 'FRANKENSTEIN_BUNDLE')
        $bundle.Count | Should -Be 1
        Assert-DcpSaving -Rec $bundle[0] -Amount 62.16d -Where 'the consolidation'
        @(Get-DcpFlagged $bundle[0] | Sort-Object) | Should -Be @($Skus -split ',' | Sort-Object) -Because 'the card names the two licenses it replaces'
        $bundle[0].Metadata.ContainsKey('PendingTakeOver') | Should -BeFalse -Because 'working data leaves the card in the engine'
        $swap = @(Get-DcpCards $run 'TEAMS_UNBUNDLING')
        $swap.Count | Should -Be 1 -Because 'the earlier card is still filed, as a note'
        $swap[0].Savings | Should -Be 0
        $swap[0].Tier | Should -Be 2 -Because 'a Tier-1 card at 0 is filled with the whole annual cost by the row builder'
        $swap[0].Confidence | Should -Be 'Review'
        $swap[0].Priority | Should -Be 282 -Because 'a note must not win the row from the card that books'
        foreach ($key in 'FlaggedSkus', 'SwapTargetSku') { $swap[0].Metadata.ContainsKey($key) | Should -BeFalse -Because "a note claims nothing ($key)" }
        $swap[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $swap[0].Metadata['TakenOverBy'] | Should -Be 'FRANKENSTEIN_BUNDLE'
        $swap[0].Text | Should -BeLike '*is also assessed for one combined plan together with the separate desktop apps license, which saves more than the change considered here.*'
        $swap[0].Text | Should -Not -Match 'Exchange Online plan|Potential|would save|/mo|/yr'
        @(Get-DcpCards $run 'EXO_ONLY_DOWNGRADE').Count | Should -Be 0 -Because '256 would move the Business Basic that this card already replaces'
        Assert-DcpRowMoney $run.Row 62.16d "$Skus$Why"
        @((Get-DcpBreakdown -Row $run.Row).Keys) | Should -Be @('FRANKENSTEIN_BUNDLE')
    }

    It 'Business Basic without Teams + Apps for business, mail only: 256 does not book the Business Basic beside 195, row 67.44' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('Microsoft_365_Business_Basic_EEA_(no_Teams)', 'O365_BUSINESS') @script:dcpP12Mail)
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'FRANKENSTEIN_BUNDLE')[0]) -Amount 67.44d -Where 'the consolidation'
        @(Get-DcpCards $run 'EXO_ONLY_DOWNGRADE').Count | Should -Be 0
        @(Get-DcpCards $run 'TEAMS_UNBUNDLING').Count | Should -Be 0
        Assert-DcpRowMoney $run.Row 67.44d 'Basic without Teams + Apps'
    }

    It 'with Exchange Online Plan 1 beside the pair: 070 keeps its claim on the Exchange plan, row 104.16' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @($script:dcpP12Pair + 'EXCHANGESTANDARD') @script:dcpP12Mail)
        Get-DcpFlagged (@(Get-DcpCards $run 'DUPLICATE')[0]) | Should -Be @('EXCHANGESTANDARD')
        Assert-DcpRowMoney $run.Row 104.16d 'Basic + Apps + Exchange Online Plan 1'
    }

    It 'the remediation plan holds the consolidation and no Teams swap' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus $script:dcpP12Pair @script:dcpP12Mail)
        $names = @(Get-DcpPackages (Get-DcpPlan @($run.Row)) | ForEach-Object { $_.Action })
        $names | Should -Contain 'Consolidate Basic + Apps to Standard'
        $names | Should -Not -Contain 'Swap to Teams-free suite (EEA)'
    }

    It '(control) <Why>: row <Row>' -ForEach @(
        @{ Why = 'Teams in use, so 090 has no card'; Skus = @('O365_BUSINESS_ESSENTIALS', 'O365_BUSINESS'); More = @{ Mailbox = 'UserMailbox'; Active = $true }; Row = 62.16d; Tag = 'FRANKENSTEIN_BUNDLE' }
        @{ Why = 'Business Basic alone, so 195 has no card and 090 keeps its saving'; Skus = @('O365_BUSINESS_ESSENTIALS'); More = @{ Mailbox = 'UserMailbox'; Active = $true; NoTeams = $true }; Row = 17.64d; Tag = 'TEAMS_UNBUNDLING' }
    ) {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus $Skus @More)
        Assert-DcpSaving -Rec (@(Get-DcpCards $run $Tag)[0]) -Amount $Row -Where $Why
        Assert-DcpRowMoney $run.Row $Row $Why
    }

    It '195''s own Evaluate beside a TEAMS_UNBUNDLING card at <Savings> on <Flagged>: asks for the take-over = <Asked>' -ForEach @(
        @{ Savings = 17.64d; Flagged = 'O365_BUSINESS_ESSENTIALS'; Asked = $true }
        @{ Savings = 0d; Flagged = 'O365_BUSINESS_ESSENTIALS'; Asked = $false }
        @{ Savings = 17.64d; Flagged = 'SPE_E3'; Asked = $false }
    ) {
        $earlier = New-DcpPrior -Tag 'TEAMS_UNBUNDLING' -Savings $Savings -Flagged @($Flagged)
        $found = @(Invoke-DcpScenario -File '195-FrankensteinSuite.ps1' -Seat (New-DcpSeat -Skus $script:dcpP12Pair @script:dcpP12Mail) -Prior @{ TEAMS_UNBUNDLING = $earlier })
        $found.Count | Should -Be 1
        Assert-DcpSaving -Rec $found[0] -Amount 62.16d -Where 'the consolidation'
        $found[0].Metadata.ContainsKey('PendingTakeOver') | Should -Be $Asked
        if ($Asked) { @($found[0].Metadata['PendingTakeOver'])[0] | Should -Be $earlier }
    }

    It '195''s own Evaluate beside a booked frontline move of the Business Basic (081): EUR 0, names no license and takes nothing over' {
        $prior = @{ FRONTLINE_DOWNGRADE = New-DcpPrior -Tag 'FRONTLINE_DOWNGRADE' -Savings 43.68d -Flagged @('O365_BUSINESS_ESSENTIALS'); TEAMS_UNBUNDLING = New-DcpPrior -Tag 'TEAMS_UNBUNDLING' -Savings 17.64d -Flagged @('O365_BUSINESS_ESSENTIALS') }
        $found = @(Invoke-DcpScenario -File '195-FrankensteinSuite.ps1' -Seat (New-DcpSeat -Skus $script:dcpP12Pair @script:dcpP12Mail) -Prior $prior)
        $found.Count | Should -Be 1
        $found[0].Savings | Should -Be 0
        foreach ($key in 'FlaggedSkus', 'PendingTakeOver') { $found[0].Metadata.ContainsKey($key) | Should -BeFalse -Because "a card that books nothing claims nothing ($key)" }
    }

    It 'the engine step: an earlier card that books <Earlier> against 62.16 <Outcome>' -ForEach @(
        @{ Earlier = 62.15d; Outcome = 'becomes the note'; Filed = $true }
        @{ Earlier = 62.16d; Outcome = 'keeps the license and the consolidation is not filed'; Filed = $false }
    ) {
        $card = New-DcpPrior -Tag 'TEAMS_UNBUNDLING' -Savings $Earlier -Flagged @('O365_BUSINESS_ESSENTIALS')
        $later = @(Invoke-DcpScenario -File '195-FrankensteinSuite.ps1' -Seat (New-DcpSeat -Skus $script:dcpP12Pair @script:dcpP12Mail) -Prior @{ TEAMS_UNBUNDLING = $card })[0]
        Complete-LoaMoveClaim -Rec $later -PriorResults (New-DcpPriorSet $card) | Should -Be $Filed
        $card.Metadata.ContainsKey('TakenOverBy') | Should -Be $Filed
        $card.Savings | Should -Be $(if ($Filed) { 0 } else { $Earlier })
    }

    It '256''s own Evaluate beside a FRANKENSTEIN_BUNDLE card at <Savings> on <Flagged>: <Cards> card(s)' -ForEach @(
        @{ Savings = 62.16d; Flagged = 'O365_BUSINESS_ESSENTIALS'; Cards = 0 }
        @{ Savings = 0d; Flagged = 'O365_BUSINESS_ESSENTIALS'; Cards = 1 }
        @{ Savings = 62.16d; Flagged = 'SPE_E3'; Cards = 1 }
    ) {
        $found = @(Invoke-DcpScenario -File '256-ExoOnlyDowngrade.ps1' -Seat (New-DcpSeat -Skus $script:dcpP12Pair @script:dcpP12Mail) -Prior @{ FRANKENSTEIN_BUNDLE = New-DcpPrior -Tag 'FRANKENSTEIN_BUNDLE' -Savings $Savings -Flagged @($Flagged) })
        $found.Count | Should -Be $Cards
        if ($Cards) { Assert-DcpSaving -Rec $found[0] -Amount 34.44d -Where 'the control is a booked card' }
    }
}

Describe 'The seat sweep grid holds a seat for every pair of this file -- 2026-11-23' {
    It 'the seven stacks are in tools/SeatSweep.Grid.psd1 by name, and the shared-mailbox shapes they need (past 50 GB, on hold, the netted swap) are there too' {
        $grid = Import-PowerShellDataFile -Path (Join-Path $script:dcpRoot 'tools\SeatSweep.Grid.psd1') -SkipLimitCheck
        $have = @($grid.Stacks | ForEach-Object { @($_) -join '+' })
        $want = @(
            'ENTERPRISEPACK+MCOEV+POWER_BI_PRO'
            'Microsoft_365_E3_(no_Teams)+MCOEV+IDENTITY_THREAT_PROTECTION'
            'SPE_E5+SPE_E5_CALLINGMINUTES+MCOEV'
            'SPE_E5+SPE_E5_CALLINGMINUTES+VISIOCLIENT'
            'Microsoft_365_E3_(no_Teams)+MCOEV+IDENTITY_THREAT_PROTECTION+INFORMATION_PROTECTION_COMPLIANCE'
            'Microsoft_365_E3_(no_Teams)+MCOEV'
            'Microsoft_365_E3_(no_Teams)+MCOEV+AAD_PREMIUM_P2'
        )
        $want.Count | Should -Be 7
        foreach ($stack in $want) { $have | Should -Contain $stack -Because "the sweep needs the stack $stack" }
        # Register items 36, 41 and 44 (2026-12-30): the stack of each rule. Item 36's and the first of item 44's were on the grid already.
        foreach ($stack in 'SPE_E3+EMS', 'ENTERPRISEPACK+MCOEV+POWER_BI_PRO+SPE_E3', 'ENTRA_SUITE+AAD_PREMIUM_P2', 'ENTRA_SUITE+AAD_PREMIUM_P2+AAD_PREMIUM', 'SPE_E3+ENTRA_SUITE+AAD_PREMIUM_P2',
            'Microsoft_365_E3_(no_Teams)+Office_365_E3_(no_Teams)', 'Office_365_E3_(no_Teams)+Microsoft_365_E3_(no_Teams)', 'SPE_E3+ENTERPRISEPACK', 'ENTERPRISEPACK+SPE_E3') {
            $have | Should -Contain $stack -Because "the sweep needs the stack $stack"
        }
        # Register items 60 and 70 (2027-01-01): the stacks that reach the two rules, and the shape of a disabled room past 50 GB.
        foreach ($stack in 'ENTERPRISEPACK+SPE_E5', 'SPE_E5+ENTERPRISEPACK', 'SPE_E3+SPE_E5', 'O365_BUSINESS_PREMIUM+SPB', 'Office_365_E3_(no_Teams)+ENTERPRISEPACK', 'ENTERPRISEPACK+SPB',
            'SPE_E5+INTUNE_SUITE', 'SPE_E3+INTUNE_SUITE', 'EXCHANGEENTERPRISE+EXCHANGEARCHIVE') {
            $have | Should -Contain $stack -Because "the sweep needs the stack $stack"
        }
        # Register items 56 and 74 (2027-01-01).
        foreach ($stack in 'O365_BUSINESS_ESSENTIALS+O365_BUSINESS', 'Microsoft_365_Business_Basic_EEA_(no_Teams)+O365_BUSINESS', 'SPE_E3+EMS', 'SPE_E3+AAD_PREMIUM', 'SPE_E3+INTUNE_A', 'SPB+AAD_PREMIUM', 'SPE_E5+AAD_PREMIUM_P2') {
            $have | Should -Contain $stack -Because "the sweep needs the stack $stack"
        }
        $grid.Shapes.ContainsKey('roomBigDisabled') | Should -BeTrue -Because 'the shape of a disabled room past 50 GB seats items 60 (a) and (b)'
        foreach ($shape in 'nonGuestSharedMbxBig', 'gSharedMbxBigCa', 'nonGuestSharedMbxHold', 'gSharedMbxHoldCa', 'gSharedMbxMdo', 'nonGuestActive') {
            $grid.Shapes.ContainsKey($shape) | Should -BeTrue -Because "the shape $shape seats these stacks"
        }
    }
}