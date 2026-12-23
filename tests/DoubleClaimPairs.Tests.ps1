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
            [ValidateSet('SharedMailbox', 'UserMailbox')][string]$Mailbox = 'SharedMailbox',
            [switch]$Hold,
            [int]$MailboxMb = 10,
            [ValidateSet('Enterprise', 'Business')][string]$Family = 'Enterprise',
            [bool]$Pstn = $true,
            [switch]$Mdo,
            [switch]$Ca,
            [switch]$Active,
            [switch]$NoTeams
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
        $inventory.LkpUserObj[$upn] = [pscustomobject]@{ DisplayName = $upn; Department = 'Sales'; UserType = $UserType; AccountEnabled = $true; CreatedDateTime = '2020-01-15T00:00:00Z' }
        $inventory.UserLicenseMap[$upn] = ($Skus -join '; ')
        $inventory.UserDisabledPlansMap[$upn] = @()
        $inventory.LkpMailboxType[$upn] = $Mailbox
        if ($Hold) { $inventory.LkpLitigationHold[$upn] = $true }
        $signIn = $script:dcpNow.AddDays(-20).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $inventory.LkpSignIn[$upn] = @{ lastSignInDateTime = $signIn; lastNonInteractiveSignInDateTime = $signIn }
        $lookups = @{ ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' }
        if ($Active) {
            $lookups.Email[$upn] = [pscustomobject]@{ 'Send Count' = 40; 'Receive Count' = 300; 'Read Count' = 200 }
            if (-not $NoTeams) { $lookups.Teams[$upn] = [pscustomobject]@{ 'Team Chat Message Count' = 30; 'Private Chat Message Count' = 20; 'Call Count' = 0; 'Meeting Count' = 5; 'Meetings Organized Count' = 0 } }
        } else {
            $lookups.Email[$upn] = [pscustomobject]@{ 'Send Count' = 0; 'Receive Count' = 300; 'Read Count' = 0 }
        }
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
        @(Get-DcpCards $run 'TEAMS_UNBUNDLING').Count | Should -Be 0 -Because 'the E5 it would swap is the licence 070 puts forward for removal'
        $breakdown = Get-DcpBreakdown $run.Row
        $breakdown.Contains('TEAMS_UNBUNDLING') | Should -BeFalse
        @($run.Recs | Where-Object { $_.Savings -gt 0 -and @(Get-DcpFlagged $_) -contains 'SPE_E5' }).Count | Should -Be 1 -Because 'one card books the E5'
    }

    It '(control) one E5 and no duplicate: 090 books the no-Teams swap' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('SPE_E5') @script:dcpP4Seat)
        @(Get-DcpCards $run 'DUPLICATE').Count | Should -Be 0
        $card = @(Get-DcpCards $run 'TEAMS_UNBUNDLING')[0]
        Assert-DcpSaving -Rec $card -Amount ([math]::Round(((Get-SkuMonthlyPrice 'SPE_E5') - (Get-SkuMonthlyPrice 'Microsoft_365_E5_(no_Teams)')) * 12, 2)) -Where 'single E5'
        $card.Savings | Should -BeGreaterThan 0
    }

    It '(control) 070''s claim on another licence of the seat leaves the swap of the E5 live' {
        # Not Teams Phone: beside that license 090 is held over the telephone service (finding 32).
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') @script:dcpP4Seat)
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
        Assert-DcpRowMoney $run.Row 378.48d 'the removal once, beside 180''s swap of the E5 that stays'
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
        @(Get-DcpCards $run 'TEAMS_UNBUNDLING').Count | Should -Be 0
        $bundle = @(Get-DcpCards $run 'BUNDLE')
        $bundle.Count | Should -Be 1
        $bundle[0].Savings | Should -Be 0
        $bundle[0].Text | Should -BeLike '*The figures here exclude Office 365 E3, whose cost is already carried*'
    }

    It '(control) the E3 stack without Office 365 E5, on an account that uses Teams: 185 books the consolidation' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB') -Mailbox UserMailbox -Active)
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'BUNDLE')[0]) -Amount 69.12d -Where 'the whole E3 stack'
    }

    It 'Office 365 E5 without audio conferencing listed before Office 365 E5, with EMS E5 and Windows E5: 090 books nothing and 185 consolidates the stack that stays' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('ENTERPRISEPREMIUM_NOPSTNCONF', 'ENTERPRISEPREMIUM', 'EMSPREMIUM', 'WIN10_VDA_E5') @script:dcpP4Seat)
        @(Get-DcpFlagged (@(Get-DcpCards $run 'DUPLICATE')[0])) | Should -Be @('ENTERPRISEPREMIUM_NOPSTNCONF')
        @(Get-DcpCards $run 'TEAMS_UNBUNDLING').Count | Should -Be 0
        $bundle = @(Get-DcpCards $run 'BUNDLE')[0]
        Assert-DcpSaving -Rec $bundle -Amount 148.56d -Where 'the stack that stays'
        @(Get-DcpFlagged $bundle) | Should -Contain 'ENTERPRISEPREMIUM'
        @(Get-DcpFlagged $bundle) | Should -Not -Contain 'ENTERPRISEPREMIUM_NOPSTNCONF'
    }

    It '(released reader) legacy mail protocols only, E3 beside E5: with the swap of the removed E3 gone, 130 books its route net of the E3, and the row stays under the account''s cost' {
        $seat = New-DcpSeat -Skus @('SPE_E3', 'SPE_E5') @script:dcpP4Seat
        # A completed DLP read with no policy: unread, a suite or Plan 2 downgrade is held (Get-LoaExchangeDlpGate).
        $seat.Tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0; DlpUserScope = @{}; DlpSenderGroups = @{}; SensitivityLabelsLoaded = $false; RetentionPoliciesLoaded = $false }
        $seat.Ctx.EmailApp = [pscustomobject]@{ 'POP3 App' = 'True' }
        $run = Invoke-DcpSet -Seat $seat
        @(Get-DcpCards $run 'TEAMS_UNBUNDLING').Count | Should -Be 0
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'DUPLICATE')[0]) -Amount 476.04d -Where 'the E3 070 removes'
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'LEGACY_SERVICE')[0]) -Amount 690.48d -Where 'the E5 moved to an Exchange plan'
        Assert-DcpRowMoney $run.Row 1166.52d 'legacy-only E3 beside E5'
        [decimal]$run.Seat.Ctx.AnnualCost | Should -Be 1208.52d
    }

    It '(released reader) legacy mail protocols only, E5 beside E5 with Calling Minutes: 130 is live at 0, held over the telephone service' {
        $seat = New-DcpSeat -Skus @('SPE_E5', 'SPE_E5_CALLINGMINUTES') @script:dcpP4Seat
        $seat.Ctx.EmailApp = [pscustomobject]@{ 'POP3 App' = 'True' }
        $run = Invoke-DcpSet -Seat $seat
        @(Get-DcpCards $run 'TEAMS_UNBUNDLING').Count | Should -Be 0
        $legacy = @(Get-DcpCards $run 'LEGACY_SERVICE')
        $legacy.Count | Should -Be 1
        $legacy[0].Savings | Should -Be 0
        $legacy[0].Metadata['RemediationIneligible'] | Should -BeTrue -Because 'the calling minutes are a telephone service (finding 32)'
        Assert-DcpRowMoney $run.Row 732.48d 'legacy-only E5 beside E5 with Calling Minutes'
    }

    It '(known limit) Microsoft 365 E3 listed before E5: 070 removes the E3, 090 read the E3 and so proposes no swap of the E5 that stays' {
        $run = Invoke-DcpSet -Seat (New-DcpSeat -Skus @('SPE_E3', 'SPE_E5') @script:dcpP4Seat)
        @(Get-DcpFlagged (@(Get-DcpCards $run 'DUPLICATE')[0])) | Should -Contain 'SPE_E3'
        @(Get-DcpCards $run 'TEAMS_UNBUNDLING').Count | Should -Be 0
        @($run.Recs | Where-Object { $_.Savings -gt 0 -and @(Get-DcpFlagged $_) -contains 'SPE_E3' }).Count | Should -Be 1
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
        foreach ($shape in 'nonGuestSharedMbxBig', 'gSharedMbxBigCa', 'nonGuestSharedMbxHold', 'gSharedMbxHoldCa', 'gSharedMbxMdo', 'nonGuestActive') {
            $grid.Shapes.ContainsKey($shape) | Should -BeTrue -Because "the shape $shape seats these stacks"
        }
    }
}