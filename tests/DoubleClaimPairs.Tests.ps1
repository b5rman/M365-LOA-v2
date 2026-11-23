using module ..\modules\Classes.psm1

# Three double claims that were already on master before PR #420 and were tracked separately by owner ruling (2026-11-22): two cards book one licence, and OutputWriter sums every Tier 2 card.
#
# WHAT THIS FILE HOLDS, through the REAL chain (Build-UserContext, the whole scenario set in order, Build-UserRow) on synthetic contoso seats:
#   P1  085-SuiteInversion beside a booked whole-account shared-mailbox route (025-NonHumanPremium's switch to Exchange Online Plan 2, 020-SharedMailbox's removal and its netted swap): 085 stands down
#   P2  180-E5VoiceShelfware and its twin 250-AudioConfShelfware beside 070-DuplicateDetection's removal claim on the E5 they would swap for its no-PSTN twin: both stand down, SKU-precise
#
# CONTROLS vs REGRESSIONS. A test marked (control) passes on master e044aea, before this change: it is there so that the change cannot satisfy the regressions by deleting what must stay. Every other test
# fails on master. The file sets the invariant culture for its whole run (the product formats a figure with the current culture).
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

    # One seat as the audit builds it: the REAL Build-UserContext over synthetic lookups (contoso.com). -Active gives a person at work (mail sent and read, Teams chats and meetings, no calls); without it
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
            [switch]$Active
        )
        $upn = 'seat@contoso.com'
        $thresholds = @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        $entra = @{ AdminRoles = @{}; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true }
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
            $lookups.Teams[$upn] = [pscustomobject]@{ 'Team Chat Message Count' = 30; 'Private Chat Message Count' = 20; 'Call Count' = 0; 'Meeting Count' = 5; 'Meetings Organized Count' = 0 }
        } else {
            $lookups.Email[$upn] = [pscustomobject]@{ 'Send Count' = 0; 'Receive Count' = 300; 'Read Count' = 0 }
        }
        $lookups.Mailbox[$upn] = [pscustomobject]@{ 'Storage Used (Byte)' = ([int64]$MailboxMb * 1MB); 'Item Count' = 10; 'Has Archive' = 'False' }
        $available = [System.Collections.Generic.List[string]]::new()
        foreach ($token in @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')) { $available.Add($token) }
        $tenant = @{
            SkuData = $script:dcpSku; ReportPeriod = 'D90'; InactiveSignInDays = 90; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; Lookups = $lookups; ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true
            TenantFamily = $Family; ManagedDevicesLoaded = $true; ComplianceData = @{}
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
        # The two seats of the brief, past 50 GB so 020 sends them to its retain branch (Savings 0) and 025 books the switch to Exchange Online Plan 2.
        $script:dcpP1 = @{
            GuestE3   = @{ Skus = @('MCOEV', 'ENTERPRISEPACK', 'POWER_BI_PRO'); UserType = 'Guest'; MailboxMb = 61440; Ca = $true }
            MemberM3  = @{ Skus = @('MCOEV', 'TEAMS1', 'Microsoft_365_E3_(no_Teams)', 'IDENTITY_THREAT_PROTECTION'); MailboxMb = 61440 }
            # 020's netted Tier 2 card (a small mailbox in a Defender for Office 365 policy's scope: the licence replaced by a standalone Defender for Office 365 P1): it stamps no licences, so only a tag-level stand-down sees it.
            Netted020 = @{ Skus = @('MCOEV', 'ENTERPRISEPACK', 'POWER_BI_PRO'); Mdo = $true }
            # 020's Tier 1 removal (a small mailbox, no policy): the row was already capped by the Tier 1 replace; the breakdown was not.
            Removal020 = @{ Skus = @('MCOEV', 'ENTERPRISEPACK', 'POWER_BI_PRO') }
            # Controls: a held shared mailbox (020's hold key books 0, 025 returns before pricing) and a person.
            HeldControl = @{ Skus = @('Microsoft_365_E3_(no_Teams)', 'IDENTITY_THREAT_PROTECTION', 'INFORMATION_PROTECTION_COMPLIANCE'); Hold = $true }
            PersonControl = @{ Skus = @('ENTERPRISEPACK', 'MCOEV', 'POWER_BI_PRO'); Mailbox = 'UserMailbox'; Active = $true }
        }
    }

    It 'a guest shared mailbox past 50 GB (Office 365 E3 + Teams Phone + Power BI Pro, Conditional Access in scope): 025 books 497.76 and 085 books nothing (was 556.44 on 580.56)' {
        $run = Get-DcpRun -Key 'p1/guestE3' -Spec $script:dcpP1.GuestE3
        $run.Seat.Ctx.AnnualCost | Should -Be ([decimal]580.56)
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'NON_HUMAN_PREMIUM')[0]) -Amount 497.76 -Where 'guest E3 60 GB'
        @(Get-DcpCards $run 'SUITE_INVERSION').Count | Should -Be 0 -Because 'the whole-account switch to Plan 2 already prices the suite 085 would consolidate'
        @(Get-DcpCards $run 'E5_CONSOLIDATION').Count | Should -Be 0 -Because 'the card stands down whole, the zero arm included'
        Assert-DcpRowMoney -Row $run.Row -Amount 497.76 -Where 'guest E3 60 GB'
    }

    It 'a member shared mailbox past 50 GB (Microsoft 365 E3 no Teams + Teams + Teams Phone + Defender Suite): 025 books 583.56 and 085 books nothing (was 610.92 on 666.36)' {
        $run = Get-DcpRun -Key 'p1/memberM3' -Spec $script:dcpP1.MemberM3
        $run.Seat.Ctx.AnnualCost | Should -Be ([decimal]666.36)
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'NON_HUMAN_PREMIUM')[0]) -Amount 583.56 -Where 'member M365 E3 60 GB'
        @(Get-DcpCards $run 'SUITE_INVERSION').Count | Should -Be 0
        Assert-DcpRowMoney -Row $run.Row -Amount 583.56 -Where 'member M365 E3 60 GB'
    }

    It '020''s replacement with a standalone Defender for Office 365 P1 (in that policy''s scope) books 559.80 alone; the row was capped at the account cost 580.56 before' {
        $run = Get-DcpRun -Key 'p1/netted020' -Spec $script:dcpP1.Netted020
        $shared = @(Get-DcpCards $run 'SHARED_MAILBOX')[0]
        Assert-DcpSaving -Rec $shared -Amount 559.80 -Where '020 netted'
        $shared.Tier | Should -Be 2 -Because 'this is the netted Tier 2 arm, whose card OutputWriter sums with the others'
        @(Get-DcpFlagged $shared).Count | Should -Be 0 -Because 'the netted arm stamps nothing, so only a tag-level stand-down sees it'
        @(Get-DcpCards $run 'SUITE_INVERSION').Count | Should -Be 0
        Assert-DcpRowMoney -Row $run.Row -Amount 559.80 -Where '020 netted'
    }

    It '020''s Tier 1 removal: the row stays the account cost and the Savings Breakdown no longer lists 085 beside it' {
        $run = Get-DcpRun -Key 'p1/removal020' -Spec $script:dcpP1.Removal020
        $shared = @(Get-DcpCards $run 'SHARED_MAILBOX')[0]
        Assert-DcpSaving -Rec $shared -Amount 580.56 -Where '020 removal'
        $shared.Tier | Should -Be 1
        Assert-DcpRowMoney -Row $run.Row -Amount 580.56 -Where '020 removal'
        $bd = Get-DcpBreakdown -Row $run.Row
        @($bd.Keys) | Should -Be @('SHARED_MAILBOX') -Because "the breakdown reads '$($run.Row.'Savings Breakdown')'"
    }

    It '(control) a held shared mailbox: 020 books 0 under its hold key and 025 returns before pricing, so 085 still books 47.76' {
        $run = Get-DcpRun -Key 'p1/held' -Spec $script:dcpP1.HeldControl
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'SHARED_MAILBOX_HOLD')[0]) -Amount 0 -Where 'held'
        @(Get-DcpCards $run 'NON_HUMAN_PREMIUM').Count | Should -Be 0
        $si = @(Get-DcpCards $run 'SUITE_INVERSION')[0]
        Assert-DcpSaving -Rec $si -Amount 47.76 -Where 'held'
        @(Get-DcpFlagged $si) | Should -Be @('IDENTITY_THREAT_PROTECTION', 'INFORMATION_PROTECTION_COMPLIANCE', 'Microsoft_365_E3_(no_Teams)')
        Assert-DcpRowMoney -Row $run.Row -Amount 47.76 -Where 'held'
    }

    It '(control) a person (user mailbox) holding the same stack: 085 books 58.68' {
        $run = Get-DcpRun -Key 'p1/person' -Spec $script:dcpP1.PersonControl
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'SUITE_INVERSION')[0]) -Amount 58.68 -Where 'person'
        Assert-DcpRowMoney -Row $run.Row -Amount 58.68 -Where 'person'
    }

    It 'savings-aware, each route on its own: a booked SHARED_MAILBOX or NON_HUMAN_PREMIUM stands 085 down, the same card at 0 leaves it live (085''s own Evaluate on the held seat)' {
        $heldSpec = $script:dcpP1.HeldControl
        $seat = New-DcpSeat @heldSpec
        foreach ($tag in 'SHARED_MAILBOX', 'NON_HUMAN_PREMIUM') {
            @(Invoke-DcpScenario -File '085-SuiteInversion.ps1' -Seat $seat -Prior @{ $tag = @(New-DcpPrior -Tag $tag -Savings 100) }).Count | Should -Be 0 -Because "$tag booked"
            $live = @(Invoke-DcpScenario -File '085-SuiteInversion.ps1' -Seat $seat -Prior @{ $tag = @(New-DcpPrior -Tag $tag -Savings 0) })
            @($live).Count | Should -Be 1 -Because "$tag at 0 claims nothing"
            $live[0].Tag | Should -Be 'SUITE_INVERSION'
            $live[0].Savings | Should -Be ([decimal]47.76)
        }
        # Neither route present: the card books (the same seat, no prior).
        @(Invoke-DcpScenario -File '085-SuiteInversion.ps1' -Seat $seat)[0].Savings | Should -Be ([decimal]47.76)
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
        $run.Seat.Ctx.AnnualCost | Should -Be ([decimal]888.48)
        $dup = @(Get-DcpCards $run 'DUPLICATE')[0]
        Assert-DcpSaving -Rec $dup -Amount 732.48 -Where 'visio'
        @(Get-DcpFlagged $dup) | Should -Be @('SPE_E5')
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'INACTIVE_ADDON')[0]) -Amount 104.40 -Where 'visio'
        @(Get-DcpCards $run 'E5_VOICE').Count | Should -Be 0 -Because '070 removes the E5 this card would swap'
        @(Get-DcpCards $run 'AUDIO_CONF_SHELFWARE').Count | Should -Be 0 -Because '250 offers the same swap and only stood down for 180''s booked card; it carries the same guard'
        Assert-DcpRowMoney -Row $run.Row -Amount 836.88 -Where 'visio'
    }

    It 'the guest shared mailbox on hold (Teams Phone + E5 with Calling Minutes + E5): the row stays 836.88 and the Savings Breakdown lists 070 alone' {
        $run = Get-DcpRun -Key 'p2/guestHold' -Spec $script:dcpP2.GuestHold
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'DUPLICATE')[0]) -Amount 836.88 -Where 'guest hold'
        @(Get-DcpCards $run 'E5_VOICE').Count | Should -Be 0
        @(Get-DcpCards $run 'AUDIO_CONF_SHELFWARE').Count | Should -Be 0
        Assert-DcpRowMoney -Row $run.Row -Amount 836.88 -Where 'guest hold'
        @((Get-DcpBreakdown -Row $run.Row).Keys) | Should -Be @('DUPLICATE') -Because "the breakdown reads '$($run.Row.'Savings Breakdown')'"
    }

    It 'a member on E5 + E5 with Calling Minutes + Teams Phone: the Savings Breakdown lists 070 alone at the row''s 836.88' {
        $run = Get-DcpRun -Key 'p2/memberPhone' -Spec $script:dcpP2.MemberPhone
        @(Get-DcpCards $run 'E5_VOICE').Count | Should -Be 0
        Assert-DcpRowMoney -Row $run.Row -Amount 836.88 -Where 'member phone'
        @((Get-DcpBreakdown -Row $run.Row).Keys) | Should -Be @('DUPLICATE')
    }

    It 'without a call log 180''s proxy card (Savings 0) is withdrawn too: swapping a licence 070 removes is void advice at any figure' {
        $run = Get-DcpRun -Key 'p2/noPstn' -Spec $script:dcpP2.NoPstn
        Assert-DcpSaving -Rec (@(Get-DcpCards $run 'DUPLICATE')[0]) -Amount 842.16 -Where 'no PSTN'
        @(Get-DcpCards $run 'E5_VOICE').Count | Should -Be 0
        @(Get-DcpCards $run 'AUDIO_CONF_SHELFWARE').Count | Should -Be 0
        Assert-DcpRowMoney -Row $run.Row -Amount 842.16 -Where 'no PSTN'
    }

    It '(control) E5 + Visio with no second E5: 070 claims nothing and 180 books its swap, 77.28, beside the idle Visio' {
        $run = Get-DcpRun -Key 'p2/control' -Spec $script:dcpP2.Control
        @(Get-DcpCards $run 'DUPLICATE').Count | Should -Be 0
        $voice = @(Get-DcpCards $run 'E5_VOICE')[0]
        Assert-DcpSaving -Rec $voice -Amount 77.28 -Where 'control'
        @(Get-DcpFlagged $voice) | Should -Be @('SPE_E5')
        Assert-DcpRowMoney -Row $run.Row -Amount 181.68 -Where 'control'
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
        $voice[0].Savings | Should -Be ([decimal]77.28)
        $audio = @(Invoke-DcpScenario -File '250-AudioConfShelfware.ps1' -Seat $seat -Prior $other)
        $audio.Count | Should -Be 1 -Because '250 books the swap when neither 180 nor 070 claims the E5'
        $audio[0].Savings | Should -Be ([decimal]77.28)
    }
}
