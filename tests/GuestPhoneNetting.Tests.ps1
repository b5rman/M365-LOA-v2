using module ..\modules\Classes.psm1

# One Teams Phone licence funds one action -- 105-TeamsPhone and 125-GuestReview on a guest shared mailbox (2026-11-22, the follow-up to PR #419).
#
# THE DEFECT. On an enabled GUEST whose mailbox is a retained SHARED mailbox and who holds a standalone Teams Phone licence (MCOEV), 105's shared-mailbox arm books TEAMS_PHONE_RIGHTSIZE (swap MCOEV for
# Teams Shared Devices, 74.40 a year) and carried NO Metadata.FlaggedSkus, so 125-GuestReview -- which nets only STAMPED priors, in two terms (Get-PriorClaimedSkus for the residual route, the booked
# figure of each stamped prior for the whole-account route) -- could not see it and booked its whole-account route with MCOEV counted at its full 104.40. One licence, two figures. PR #419 raised the
# eight Rooms rows of this file (480.00 -> 554.40 and 489.60 -> 562.80); Microsoft 365 E3 + Teams Phone guests were already like this before it.
#
# THE FIX. 105's shared-mailbox arm, where the card BOOKS, stamps Metadata.FlaggedSkus = MCOEV. 125 is unchanged: its increment model reads the whole route's total, names the Teams Phone card as already put
# forward and books the remainder. The room/equipment arm books nothing and stamps nothing.
#
# WHAT THIS FILE HOLDS, through the REAL chain (Build-UserContext, the whole scenario set in order, Build-UserRow, Build-ExecutiveSummary, Build-RemediationPlan) on synthetic contoso seats:
#   D1  the eight Rooms rows of PR #419, both mailbox paths (an oversized mailbox, a litigation hold), both tenant families, PstnData on and off -- 105's card and stamp, 125's figure and the sentences
#       that name the earlier card, the row, and the arithmetic of the cap (the row leaves exactly the mailbox plan the guest route buys back)
#   D2  Microsoft 365 E3 + Teams Phone on a hold-bound guest shared mailbox, including the pay-as-you-go calling plan with PstnData on (its own 20.76 card survives: an independently removable licence)
#   D3  a MEMBER shared mailbox: 105 still books 74.40 alone, nothing else moves (control)
#   D4  a guest shared mailbox WITHOUT Teams Phone: the guest card and row are byte for byte what they were (control)
#   D5  guests where 105's arm stands down (070 claims MCOEV beside E5; 025 and 020 book): nothing moves (control)
#   D6  the room and equipment arm stays unstamped and at 0 (control)
#   D7  where the swap alone is the better route (Exchange Online Plan 1 + Teams Phone) the guest card books nothing further, and what that releases
#   D8  the executive summary and the remediation plan follow the row for the Rooms-hold, Rooms-big and E3 representatives
#
# CONTROLS vs REGRESSIONS. A test marked (control) passes on master 84e9e2f, before this change: it is there so that the change cannot satisfy the regressions by deleting what must stay. Every other test
# fails on master. The frozen text hashes of the controls were measured on master 84e9e2f UNDER THE INVARIANT CULTURE, which this file sets for its whole run (the product formats a figure with the current
# culture, so a hash measured under another culture would differ): re-pin them deliberately when 125 re-words those cards.
#
# HOW THE SEATS ARE BUILT. Every seat goes through the real Build-UserContext over synthetic lookups: UserType makes IsGuest, the mailbox type makes IsSharedMailbox or IsRoomOrEquipment, the litigation-hold
# lookup makes IsLitigationHold, the mailbox report row makes the size; AnnualCost and EffectiveSkuSet come from product code. PstnData on means the tenant holds an authoritative call log with zero calls.

BeforeAll {
    # Every module this file needs, imported here so it passes when run alone. Helpers' catalogue and price state is built AFTER the imports (as the post-processors do); TargetLicense and the engine come after it so
    # they resolve the SAME initialised Helpers.
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\TagDisplay.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force -DisableNameChecking
    $script:gpnRoot = (Resolve-Path "$PSScriptRoot\..").Path
    # THE INVARIANT CULTURE for the whole file (restored in AfterAll): the card texts hold figures formatted with the current culture, and the frozen hashes below were measured under this one.
    $script:gpnOldCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
    [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
    # The instant every seat is built at: its sign-in dates are 20 days before it, so no seat turns dormant as the wall clock moves on.
    $script:gpnNow = [datetime]::new(2026, 11, 21, 0, 0, 0, [System.DateTimeKind]::Utc)
    $script:gpnSku = Initialize-SkuData -ScriptRoot $script:gpnRoot -WarningAction SilentlyContinue 6>$null
    Import-Module "$PSScriptRoot\..\modules\TargetLicense.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force -DisableNameChecking
    $script:gpnActions = Import-RemediationActions -Path (Join-Path $script:gpnRoot 'remediation\RemediationActions.json')
    $script:gpnScenarios = @(Import-Scenarios -Path (Join-Path $script:gpnRoot 'scenarios'))
    if ($script:gpnScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:gpnScenarios.Count)" }
    $script:gpnE = [string][char]0x20AC
    $script:gpnMoney = 'Estimated Annual Savings (EUR)'
    $script:gpnRuns = @{}
    $script:gpnRooms = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', 'MCOEV')
    $script:gpnPayg = 'Microsoft_Teams_Calling_Plan_pay_as_you_go_(country_zone_1)'
    # The licence name every earlier-card sentence uses, read off the catalogue and pinned once so a renamed catalogue entry fails loudly instead of moving both sides of every sentence check.
    $script:gpnPhoneName = Resolve-SkuFriendlyName 'MCOEV'
    $script:gpnPaygName = Resolve-SkuFriendlyName $script:gpnPayg

    # One seat as the audit builds it: the REAL Build-UserContext over synthetic lookups (contoso.com). A shared mailbox that receives mail and is never read is the default seat.
    function script:New-GpnSeat {
        param(
            [Parameter(Mandatory)][string[]]$Skus,
            [ValidateSet('Guest', 'Member')][string]$UserType = 'Guest',
            [ValidateSet('SharedMailbox', 'RoomMailbox')][string]$Mailbox = 'SharedMailbox',
            [switch]$Hold,
            [int]$MailboxMb = 10,
            [ValidateSet('Enterprise', 'Business')][string]$Family = 'Enterprise',
            [bool]$Pstn = $true,
            [switch]$Mdo,
            [int]$Receive = 300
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
        # Statement form: an if-EXPRESSION would enumerate a set into a case-sensitive Object[].
        $inventory.UserDisabledPlansMap[$upn] = @()
        $inventory.LkpMailboxType[$upn] = $Mailbox
        if ($Hold) { $inventory.LkpLitigationHold[$upn] = $true }
        $signIn = $script:gpnNow.AddDays(-20).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $inventory.LkpSignIn[$upn] = @{ lastSignInDateTime = $signIn; lastNonInteractiveSignInDateTime = $signIn }
        $lookups = @{ ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' }
        $lookups.Email[$upn] = [pscustomobject]@{ 'Send Count' = 0; 'Receive Count' = $Receive; 'Read Count' = 0 }
        $lookups.Mailbox[$upn] = [pscustomobject]@{ 'Storage Used (Byte)' = ([int64]$MailboxMb * 1MB); 'Item Count' = 10; 'Has Archive' = 'False' }
        $available = [System.Collections.Generic.List[string]]::new()
        foreach ($token in @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')) { $available.Add($token) }
        $tenant = @{
            SkuData = $script:gpnSku; ReportPeriod = 'D90'; InactiveSignInDays = 90; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; Lookups = $lookups; ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true
            TenantFamily = $Family; ManagedDevicesLoaded = $true; ComplianceData = @{}
        }
        if ($Pstn) {
            $available.Add('PstnData')
            $tenant.PstnCallProfile = @{ $upn = @{ Domestic = 0; International = 0; Unknown = 0; Total = 0; Conference = 0; DirectRouting = 0 } }
            $tenant.PstnDataComplete = $true; $tenant.PstnDirectRoutingLoaded = $true; $tenant.PstnDirectRoutingComplete = $true; $tenant.PstnWindowDays = 90
        }
        $tenant.AvailableData = [string[]]$available.ToArray()
        $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -EntraData $entra -ExoData $exo -SkuData $script:gpnSku -Thresholds $thresholds -Now $script:gpnNow
        if ($null -eq $ctx) { throw "Build-UserContext returned no context for $upn" }
        # The policy scope the orchestrator's batch sets (none here; Defender for Office 365 scope on request): the base seat's contract is '' and not $null.
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''; $ctx.MdoCoverageNonBuiltIn = $false
        if ($Mdo) { $ctx.MdoPolicyCoverage = 'Standard Preset'; $ctx.MdoCoverageNonBuiltIn = $true; $ctx.MdoSharedDomainOk = $true; $ctx.MdoPolicySummary = 'Safe Links' }
        # The seat is what it says it is, or the test fails here and not three assertions later.
        if ([bool]$ctx.IsGuest -ne ($UserType -eq 'Guest')) { throw "the seat is not a $UserType -- IsGuest reads $($ctx.IsGuest)" }
        if ([bool]$ctx.IsSharedMailbox -ne ($Mailbox -eq 'SharedMailbox')) { throw "the seat is not a $Mailbox -- IsSharedMailbox reads $($ctx.IsSharedMailbox)" }
        if ([bool]$ctx.IsRoomOrEquipment -ne ($Mailbox -eq 'RoomMailbox')) { throw "the seat is not a $Mailbox -- IsRoomOrEquipment reads $($ctx.IsRoomOrEquipment)" }
        if ([bool]$ctx.IsLitigationHold -ne [bool]$Hold) { throw "the seat's hold is not $([bool]$Hold) -- IsLitigationHold reads $($ctx.IsLitigationHold)" }
        return @{ Ctx = $ctx; Tenant = $tenant; Inventory = $inventory }
    }
    # The whole scenario set in its real order, then the real row. A scenario that threw would read as "no card", so a thrown scenario fails the run here.
    function script:Invoke-GpnSet {
        param($Seat)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:gpnScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat, which would read as no card' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        return @{ Seat = $Seat; Recs = $recs; Row = $row }
    }
    # A seat and its run, built once per key (several Its read the same seat).
    function script:Get-GpnRun {
        param([string]$Key, [hashtable]$Spec)
        if (-not $script:gpnRuns.ContainsKey($Key)) { $script:gpnRuns[$Key] = Invoke-GpnSet -Seat (New-GpnSeat @Spec) }
        return $script:gpnRuns[$Key]
    }
    function script:Get-GpnRoomsRun {
        param([string]$Family, [bool]$Pstn, [string]$Route)
        $spec = @{ Skus = $script:gpnRooms; UserType = 'Guest'; Family = $Family; Pstn = $Pstn }
        if ($Route -eq 'big') { $spec.MailboxMb = 60000 } else { $spec.Hold = $true }
        return Get-GpnRun -Key "rooms/$Family/$Pstn/$Route" -Spec $spec
    }
    function script:Get-GpnCard {
        param($Run, [string]$Tag)
        return @($Run.Recs | Where-Object { $_.Tag -eq $Tag }) | Select-Object -First 1
    }
    function script:Get-GpnFlagged {
        param($Rec)
        if ($null -ne $Rec.Metadata -and $Rec.Metadata.ContainsKey('FlaggedSkus')) { return (@($Rec.Metadata['FlaggedSkus']) -join ',') }
        return ''
    }
    function script:Get-GpnTextHash {
        param([string]$Text)
        return [System.BitConverter]::ToString([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes([string]$Text))).Replace('-', '')
    }
    # The euro amount as the product writes it: the sign, then N2 of the figure in the current culture (invariant for this file).
    function script:Format-GpnEuro {
        param([decimal]$Amount)
        return "$($script:gpnE)$($Amount.ToString('N2'))"
    }
    # The row's money, asserted present and a [decimal] before its value (a [decimal] cast of a blank cell reads 0 and passes a typed-zero check).
    function script:Assert-GpnRowMoney {
        param($Row, [decimal]$Amount, [string]$Where)
        $Row.PSObject.Properties[$script:gpnMoney] | Should -Not -BeNullOrEmpty -Because "$Where : the row carries the '$($script:gpnMoney)' column"
        $Row.$($script:gpnMoney) | Should -BeOfType ([decimal])
        $Row.$($script:gpnMoney) | Should -Be $Amount -Because "$Where : the row books $($Row.$($script:gpnMoney)) as '$($Row.'Savings Breakdown')'"
    }
    # A card's own saving: present, a [decimal], then the value.
    function script:Assert-GpnSaving {
        param($Rec, [decimal]$Amount, [string]$Where)
        $Rec | Should -Not -BeNullOrEmpty -Because "$Where : the card is there"
        $Rec.Savings | Should -BeOfType ([decimal])
        $Rec.Savings | Should -Be $Amount -Because "$Where : $($Rec.Tag) books $($Rec.Savings)"
    }
    # The three sentences 125's increment card writes when the whole-account route wins and one earlier card is named: the route sentence (with the earlier card's own figure and the remainder), the
    # money sentence and the disclosure. Built from figures and names, never from the card.
    function script:Get-GpnIncrementSentences {
        param([decimal]$Honest, [decimal]$Prior, [decimal]$Remainder, [string]$Leg, [decimal]$LegMonthly, [string]$Claimed, [bool]$Plural = $false)
        $by = if ($Plural) { "separate assessments of $Claimed" } else { "a separate assessment of $Claimed" }
        $byThose = if ($Plural) { 'separate assessments of those licenses' } else { 'a separate assessment of that license' }
        return @{
            Route      = "Removing every license on this account outright and replacing it with $Leg ($(Format-GpnEuro $LegMonthly)/mo) would free $(Format-GpnEuro $Honest)/yr in total. Of that, $(Format-GpnEuro $Prior)/yr is already put forward by $by, so this assessment books the remaining $(Format-GpnEuro $Remainder)/yr."
            Money      = "Potential savings: $(Format-GpnEuro $Remainder)/yr."
            Disclosure = "The figure above excludes the $(Format-GpnEuro $Prior)/yr already put forward for $Claimed by $byThose; removing every license on this account outright would free $(Format-GpnEuro $Honest)/yr in total."
        }
    }
    # Rows as the post-processors read them: a CSV with every cell as text (the culture is already invariant for this file; the round trip keeps the habit).
    function script:ConvertTo-GpnCsvRows {
        param($Rows)
        return , @($Rows | ConvertTo-Csv -NoTypeInformation | ConvertFrom-Csv)
    }
    function script:Get-GpnExecRows {
        param($Sum, [string]$Tier, [string]$CategoryLike)
        return , @($Sum | Where-Object { $_.Tier -eq $Tier -and $_.Category -like $CategoryLike })
    }
    # An executive row's amount as a decimal: a blank cell is "no figure", and reads 0 for the reconciliation.
    function script:Get-GpnExecAmount {
        param($ExecRow)
        if ($null -eq $ExecRow -or "$($ExecRow.'Annual Amount (EUR)')" -eq '') { return [decimal]0 }
        return [decimal]::Parse("$($ExecRow.'Annual Amount (EUR)')", [System.Globalization.CultureInfo]::InvariantCulture)
    }
    # The packages of a plan, flat: Action, SavingsEUR, UserCount and the UPNs, whichever phase holds them.
    function script:Get-GpnPackages {
        param($Plan)
        return , @(foreach ($phase in @($Plan.Phases)) { foreach ($package in @($phase.Packages)) { $package } })
    }
}

AfterAll {
    [System.Threading.Thread]::CurrentThread.CurrentCulture = $script:gpnOldCulture
}

Describe 'One Teams Phone licence funds one action -- the eight Rooms rows PR 419 raised (a guest shared mailbox holding Teams Rooms Pro, Exchange Online Plan 1 and Teams Phone)' {

    It '(control) the catalogue names the licence the sentences below name, and the Teams Phone swap is the one card this file reads by tag' {
        $script:gpnPhoneName | Should -BeExactly 'Microsoft Teams Phone Standard'
        $script:gpnPaygName | Should -BeExactly 'Microsoft Teams Calling Plan pay-as-you-go (country zone 1)'
        (Get-SkuMonthlyPrice 'MCOEV') | Should -Be 8.70d -Because 'the swap is priced off the shipped list: (8.70 - 2.50) x 12 = 74.40'
        (Get-SkuMonthlyPrice 'MCOCAP') | Should -Be 2.50d
        $script:gpnActions.Actions['TEAMS_PHONE_RIGHTSIZE'].Action | Should -BeExactly 'Right-size Teams Phone seats'
    }

    It '(control) the seat is the sweep seat <Key> -- a guest, a shared mailbox, Rooms Pro + Plan 1 + Teams Phone, AnnualCost 562.80' -ForEach @(
        @{ Key = 'Enterprise/pstn=True/gSharedMbxBig/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Enterprise'; Pstn = $true;  Route = 'big' }, @{ Key = 'Enterprise/pstn=False/gSharedMbxBig/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Enterprise'; Pstn = $false; Route = 'big' }
        @{ Key = 'Business/pstn=True/gSharedMbxBig/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Business';   Pstn = $true;  Route = 'big' }, @{ Key = 'Business/pstn=False/gSharedMbxBig/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Business';   Pstn = $false; Route = 'big' }
        @{ Key = 'Enterprise/pstn=True/gSharedMbxHold/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Enterprise'; Pstn = $true;  Route = 'hold' }, @{ Key = 'Enterprise/pstn=False/gSharedMbxHold/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Enterprise'; Pstn = $false; Route = 'hold' }
        @{ Key = 'Business/pstn=True/gSharedMbxHold/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Business';   Pstn = $true;  Route = 'hold' }, @{ Key = 'Business/pstn=False/gSharedMbxHold/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Business';   Pstn = $false; Route = 'hold' }
    ) {
        # The key is the seat key of the saved synthetic sweep (family / PstnData / shape / stack): its parts must be the parameters this file builds the seat from.
        $parts = $Key -split '/'
        $parts.Count | Should -Be 4
        $parts[0] | Should -BeExactly $Family
        $parts[1] | Should -BeExactly "pstn=$Pstn"
        $parts[2] | Should -BeExactly $(if ($Route -eq 'big') { 'gSharedMbxBig' } else { 'gSharedMbxHold' })
        $parts[3] | Should -BeExactly 'Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'
        $run = Get-GpnRoomsRun -Family $Family -Pstn $Pstn -Route $Route
        $run.Seat.Ctx.AnnualCost | Should -BeOfType ([decimal])
        $run.Seat.Ctx.AnnualCost | Should -Be 562.80d
        (@($run.Seat.Ctx.SkuList) -join '+') | Should -BeExactly $parts[3]
        [bool]$run.Seat.Ctx.IsSharedMailbox | Should -BeTrue
        [bool]$run.Seat.Ctx.IsGuest | Should -BeTrue
        [bool]$run.Seat.Ctx.IsLitigationHold | Should -Be ($Route -eq 'hold')
    }

    It '105 books the swap and NAMES the licence it swaps: <Family> pstn=<Pstn> <Route> -- TEAMS_PHONE_RIGHTSIZE, Tier 2, High, 74.40, FlaggedSkus = MCOEV' -ForEach @(
        @{ Key = 'Enterprise/pstn=True/gSharedMbxBig/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Enterprise'; Pstn = $true;  Route = 'big' }, @{ Key = 'Enterprise/pstn=False/gSharedMbxBig/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Enterprise'; Pstn = $false; Route = 'big' }
        @{ Key = 'Business/pstn=True/gSharedMbxBig/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Business';   Pstn = $true;  Route = 'big' }, @{ Key = 'Business/pstn=False/gSharedMbxBig/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Business';   Pstn = $false; Route = 'big' }
        @{ Key = 'Enterprise/pstn=True/gSharedMbxHold/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Enterprise'; Pstn = $true;  Route = 'hold' }, @{ Key = 'Enterprise/pstn=False/gSharedMbxHold/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Enterprise'; Pstn = $false; Route = 'hold' }
        @{ Key = 'Business/pstn=True/gSharedMbxHold/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Business';   Pstn = $true;  Route = 'hold' }, @{ Key = 'Business/pstn=False/gSharedMbxHold/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Business';   Pstn = $false; Route = 'hold' }
    ) {
        $run = Get-GpnRoomsRun -Family $Family -Pstn $Pstn -Route $Route
        $card = Get-GpnCard -Run $run -Tag 'TEAMS_PHONE_RIGHTSIZE'
        Assert-GpnSaving -Rec $card -Amount 74.40d -Where "$Family pstn=$Pstn $Route"
        $card.Tier | Should -BeOfType ([int])
        $card.Tier | Should -Be 2
        $card.Confidence | Should -BeExactly 'High'
        $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeTrue -Because 'a card that books a figure on a licence names that licence, or the later card that counts the same licence cannot see it'
        @($card.Metadata['FlaggedSkus']).Count | Should -Be 1
        (Get-GpnFlagged $card) | Should -BeExactly 'MCOEV' -Because 'the licence the swap rests on, and no other: a stamp naming a licence the card does not touch is a false claim'
    }

    It '125 books the REMAINDER of the whole-account route and says which card already put the rest forward: <Family> pstn=<Pstn> <Route> -- <Remainder> of <Honest> in total, beside a prior of 74.40' -ForEach @(
        @{ Key = 'Enterprise/pstn=True/gSharedMbxBig/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Enterprise'; Pstn = $true;  Route = 'big';  Honest = 480.00d; Remainder = 405.60d; Leg = 'Exchange Online Plan 2'; LegMonthly = 6.90d }
        @{ Key = 'Enterprise/pstn=False/gSharedMbxBig/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Enterprise'; Pstn = $false; Route = 'big';  Honest = 480.00d; Remainder = 405.60d; Leg = 'Exchange Online Plan 2'; LegMonthly = 6.90d }
        @{ Key = 'Business/pstn=True/gSharedMbxBig/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Business';   Pstn = $true;  Route = 'big';  Honest = 480.00d; Remainder = 405.60d; Leg = 'Exchange Online Plan 2'; LegMonthly = 6.90d }
        @{ Key = 'Business/pstn=False/gSharedMbxBig/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Business';   Pstn = $false; Route = 'big';  Honest = 480.00d; Remainder = 405.60d; Leg = 'Exchange Online Plan 2'; LegMonthly = 6.90d }
        @{ Key = 'Enterprise/pstn=True/gSharedMbxHold/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Enterprise'; Pstn = $true;  Route = 'hold'; Honest = 489.60d; Remainder = 415.20d; Leg = 'Exchange Online Plan 1 + Exchange Online Archiving'; LegMonthly = 6.10d }
        @{ Key = 'Enterprise/pstn=False/gSharedMbxHold/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Enterprise'; Pstn = $false; Route = 'hold'; Honest = 489.60d; Remainder = 415.20d; Leg = 'Exchange Online Plan 1 + Exchange Online Archiving'; LegMonthly = 6.10d }
        @{ Key = 'Business/pstn=True/gSharedMbxHold/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Business';   Pstn = $true;  Route = 'hold'; Honest = 489.60d; Remainder = 415.20d; Leg = 'Exchange Online Plan 1 + Exchange Online Archiving'; LegMonthly = 6.10d }
        @{ Key = 'Business/pstn=False/gSharedMbxHold/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Business';   Pstn = $false; Route = 'hold'; Honest = 489.60d; Remainder = 415.20d; Leg = 'Exchange Online Plan 1 + Exchange Online Archiving'; LegMonthly = 6.10d }
    ) {
        $run = Get-GpnRoomsRun -Family $Family -Pstn $Pstn -Route $Route
        $card = Get-GpnCard -Run $run -Tag 'GUEST_REVIEW'
        Assert-GpnSaving -Rec $card -Amount $Remainder -Where "$Family pstn=$Pstn $Route"
        $card.Tier | Should -Be 2 -Because 'a Tier-1 card at a partial figure would be re-inflated by the row builder'
        $card.Confidence | Should -BeExactly 'Review'
        $sentences = Get-GpnIncrementSentences -Honest $Honest -Prior 74.40d -Remainder $Remainder -Leg $Leg -LegMonthly $LegMonthly -Claimed $script:gpnPhoneName
        $card.Text | Should -Match ([regex]::Escape($sentences.Route)) -Because "the route sentence, with the earlier card named: $($card.Text)"
        $card.Text | Should -Match ([regex]::Escape($sentences.Money)) -Because 'the money sentence carries the remainder'
        $card.Text | Should -Match ([regex]::Escape($sentences.Disclosure)) -Because 'the disclosure the same-seat matrix guard requires on every netted guest card'
        $card.Text | Should -Not -Match 'To maintain policy compliance at lower cost' -Because 'the unclaimed swap wording is gone: the seat has a claim'
    }

    It 'the row is the whole route ONCE: <Family> pstn=<Pstn> <Route> -- <Honest>, the two cards add up to it, nothing is capped and nothing sits above the account cost' -ForEach @(
        @{ Key = 'Enterprise/pstn=True/gSharedMbxBig/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Enterprise'; Pstn = $true;  Route = 'big';  Honest = 480.00d; Breakdown = 'TEAMS_PHONE_RIGHTSIZE=74.40;GUEST_REVIEW=405.60' }
        @{ Key = 'Enterprise/pstn=False/gSharedMbxBig/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Enterprise'; Pstn = $false; Route = 'big';  Honest = 480.00d; Breakdown = 'TEAMS_PHONE_RIGHTSIZE=74.40;GUEST_REVIEW=405.60' }
        @{ Key = 'Business/pstn=True/gSharedMbxBig/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Business';   Pstn = $true;  Route = 'big';  Honest = 480.00d; Breakdown = 'TEAMS_PHONE_RIGHTSIZE=74.40;GUEST_REVIEW=405.60' }
        @{ Key = 'Business/pstn=False/gSharedMbxBig/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Business';   Pstn = $false; Route = 'big';  Honest = 480.00d; Breakdown = 'TEAMS_PHONE_RIGHTSIZE=74.40;GUEST_REVIEW=405.60' }
        @{ Key = 'Enterprise/pstn=True/gSharedMbxHold/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Enterprise'; Pstn = $true;  Route = 'hold'; Honest = 489.60d; Breakdown = 'TEAMS_PHONE_RIGHTSIZE=74.40;GUEST_REVIEW=415.20' }
        @{ Key = 'Enterprise/pstn=False/gSharedMbxHold/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Enterprise'; Pstn = $false; Route = 'hold'; Honest = 489.60d; Breakdown = 'TEAMS_PHONE_RIGHTSIZE=74.40;GUEST_REVIEW=415.20' }
        @{ Key = 'Business/pstn=True/gSharedMbxHold/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Business';   Pstn = $true;  Route = 'hold'; Honest = 489.60d; Breakdown = 'TEAMS_PHONE_RIGHTSIZE=74.40;GUEST_REVIEW=415.20' }
        @{ Key = 'Business/pstn=False/gSharedMbxHold/Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+MCOEV'; Family = 'Business';   Pstn = $false; Route = 'hold'; Honest = 489.60d; Breakdown = 'TEAMS_PHONE_RIGHTSIZE=74.40;GUEST_REVIEW=415.20' }
    ) {
        $run = Get-GpnRoomsRun -Family $Family -Pstn $Pstn -Route $Route
        Assert-GpnRowMoney -Row $run.Row -Amount $Honest -Where "$Family pstn=$Pstn $Route"
        $run.Row.'Savings Breakdown' | Should -BeExactly $Breakdown
        $swap = Get-GpnCard -Run $run -Tag 'TEAMS_PHONE_RIGHTSIZE'
        $guest = Get-GpnCard -Run $run -Tag 'GUEST_REVIEW'
        ([decimal]$swap.Savings + [decimal]$guest.Savings) | Should -Be $Honest -Because 'the two cards sum to the route: no euro is served twice'
        $run.Row.$($script:gpnMoney) | Should -BeLessOrEqual $run.Seat.Ctx.AnnualCost
        $run.Row.'Assessment Category' | Should -BeExactly 'Shared Mailbox' -Because 'the primary category is unchanged: the seat keeps its shared-mailbox card on top'
    }

    It 'the arithmetic of the cap, from the plan the guest route buys back: <Route> -- the account cost less the row is the mailbox plan 125 keeps (<LegAnnual>), so 105 never sits on top of a route that already counts MCOEV' -ForEach @(
        @{ Route = 'big';  LegAnnual = 82.80d; LegSkus = @('EXCHANGEENTERPRISE') }
        @{ Route = 'hold'; LegAnnual = 73.20d; LegSkus = @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') }
    ) {
        $run = Get-GpnRoomsRun -Family 'Enterprise' -Pstn $true -Route $Route
        [decimal]$legMonthly = 0
        foreach ($sku in $LegSkus) { $legMonthly += [decimal](Get-SkuMonthlyPrice $sku) }
        [math]::Round($legMonthly * 12, 2) | Should -Be $LegAnnual -Because 'the leg is priced off the shipped list: Plan 2 = 6.90 a month; Plan 1 + the archiving add-on = 3.50 + 2.60'
        $remaining = [decimal]$run.Seat.Ctx.AnnualCost - [decimal]$run.Row.$($script:gpnMoney)
        $remaining | Should -Be $LegAnnual -Because 'the guest route removes every licence and buys the plan back: the account cost less the row IS that plan'
        # The same seat before the stamp summed 74.40 and the route's whole figure: 480.00 + 74.40 = 554.40 (under the cost, nothing capped) on the oversized mailbox and
        # 489.60 + 74.40 = 564.00 on the hold path, 1.20 above the 562.80 account, where the row builder's cap at the account cost clipped it. The cap was never the defect:
        # on both paths the route already counted MCOEV at its full 104.40, which is why the stamp, and not the cap, is the repair.
        ([decimal]$run.Seat.Ctx.AnnualCost - $LegAnnual) | Should -Be ([decimal]$run.Row.$($script:gpnMoney))
    }
}

Describe 'One Teams Phone licence funds one action -- Microsoft 365 E3 with Teams Phone on a guest shared mailbox under litigation hold' {

    It 'E3 + Teams Phone on hold: <Pstn> -- 105 books and stamps MCOEV, 125 books 432.84 of the route''s 507.24, the row is 507.24' -ForEach @(
        @{ Pstn = $true }, @{ Pstn = $false }
    ) {
        $run = Get-GpnRun -Key "e3hold/$Pstn" -Spec @{ Skus = @('SPE_E3', 'MCOEV'); UserType = 'Guest'; Hold = $true; Pstn = $Pstn }
        $run.Seat.Ctx.AnnualCost | Should -Be 580.44d
        $swap = Get-GpnCard -Run $run -Tag 'TEAMS_PHONE_RIGHTSIZE'
        Assert-GpnSaving -Rec $swap -Amount 74.40d -Where "E3 hold pstn=$Pstn"
        (Get-GpnFlagged $swap) | Should -BeExactly 'MCOEV'
        $guest = Get-GpnCard -Run $run -Tag 'GUEST_REVIEW'
        Assert-GpnSaving -Rec $guest -Amount 432.84d -Where "E3 hold pstn=$Pstn"
        $sentences = Get-GpnIncrementSentences -Honest 507.24d -Prior 74.40d -Remainder 432.84d -Leg 'Exchange Online Plan 1 + Exchange Online Archiving' -LegMonthly 6.10d -Claimed $script:gpnPhoneName
        $guest.Text | Should -Match ([regex]::Escape($sentences.Route))
        $guest.Text | Should -Match ([regex]::Escape($sentences.Disclosure))
        Assert-GpnRowMoney -Row $run.Row -Amount 507.24d -Where "E3 hold pstn=$Pstn"
        $run.Row.'Savings Breakdown' | Should -BeExactly 'TEAMS_PHONE_RIGHTSIZE=74.40;GUEST_REVIEW=432.84'
    }

    It 'E3 + Teams Phone + the pay-as-you-go calling plan, PstnData on: the calling plan''s own 20.76 survives beside the swap -- an independently removable licence -- and 125 books 432.84 of 528.00' {
        $run = Get-GpnRun -Key 'e3holdpayg/True' -Spec @{ Skus = @('SPE_E3', 'MCOEV', $script:gpnPayg); UserType = 'Guest'; Hold = $true; Pstn = $true }
        $run.Seat.Ctx.AnnualCost | Should -Be 601.20d
        $swap = Get-GpnCard -Run $run -Tag 'TEAMS_PHONE_RIGHTSIZE'
        Assert-GpnSaving -Rec $swap -Amount 74.40d -Where 'E3 hold payg pstn=True'
        $plan = Get-GpnCard -Run $run -Tag 'CALLING_PLAN_SHELFWARE'
        Assert-GpnSaving -Rec $plan -Amount 20.76d -Where 'E3 hold payg pstn=True'
        (Get-GpnFlagged $plan) | Should -BeExactly $script:gpnPayg -Because 'the calling plan names its own licence; the swap names MCOEV: two cards, two licences, both survive'
        $guest = Get-GpnCard -Run $run -Tag 'GUEST_REVIEW'
        Assert-GpnSaving -Rec $guest -Amount 432.84d -Where 'E3 hold payg pstn=True'
        # The two earlier cards, in the order Get-PriorClaimedSkus gives (rec priority, then tag ordinally): 95.16 = 20.76 + 74.40 put forward, 528.00 the route.
        $sentences = Get-GpnIncrementSentences -Honest 528.00d -Prior 95.16d -Remainder 432.84d -Leg 'Exchange Online Plan 1 + Exchange Online Archiving' -LegMonthly 6.10d -Claimed "$($script:gpnPaygName); $($script:gpnPhoneName)" -Plural $true
        $guest.Text | Should -Match ([regex]::Escape($sentences.Route))
        $guest.Text | Should -Match ([regex]::Escape($sentences.Disclosure))
        Assert-GpnRowMoney -Row $run.Row -Amount 528.00d -Where 'E3 hold payg pstn=True'
        $run.Row.'Savings Breakdown' | Should -BeExactly 'TEAMS_PHONE_RIGHTSIZE=74.40;CALLING_PLAN_SHELFWARE=20.76;GUEST_REVIEW=432.84'
        ([decimal]$swap.Savings + [decimal]$plan.Savings + [decimal]$guest.Savings) | Should -Be 528.00d -Because '20.76 + 74.40 + 432.84 = the route once'
    }

    It 'the same stack with PstnData off: the calling plan books nothing (its call log is unmeasured), so 125 nets the swap alone and books 453.60 of 528.00' {
        $run = Get-GpnRun -Key 'e3holdpayg/False' -Spec @{ Skus = @('SPE_E3', 'MCOEV', $script:gpnPayg); UserType = 'Guest'; Hold = $true; Pstn = $false }
        @($run.Recs | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' -and $_.Savings -gt 0 }).Count | Should -Be 0
        $guest = Get-GpnCard -Run $run -Tag 'GUEST_REVIEW'
        Assert-GpnSaving -Rec $guest -Amount 453.60d -Where 'E3 hold payg pstn=False'
        Assert-GpnRowMoney -Row $run.Row -Amount 528.00d -Where 'E3 hold payg pstn=False'
        $run.Row.'Savings Breakdown' | Should -BeExactly 'TEAMS_PHONE_RIGHTSIZE=74.40;GUEST_REVIEW=453.60'
    }

    It 'a calling plan with no price books nothing and so claims nothing: the guest card names the Teams Phone licence alone, and the figure is the same as without the plan' {
        $run = Get-GpnRun -Key 'e3holdpstn6/True' -Spec @{ Skus = @('SPE_E3', 'MCOEV', 'MCOPSTN_6'); UserType = 'Guest'; Hold = $true; Pstn = $true }
        $plan = Get-GpnCard -Run $run -Tag 'CALLING_PLAN_SHELFWARE'
        Assert-GpnSaving -Rec $plan -Amount 0d -Where 'E3 hold MCOPSTN_6'
        (Get-GpnFlagged $plan) | Should -BeExactly 'MCOPSTN_6' -Because 'the zero card is stamped (its own convention) and is still no claim'
        $guest = Get-GpnCard -Run $run -Tag 'GUEST_REVIEW'
        Assert-GpnSaving -Rec $guest -Amount 432.84d -Where 'E3 hold MCOPSTN_6'
        $sentences = Get-GpnIncrementSentences -Honest 507.24d -Prior 74.40d -Remainder 432.84d -Leg 'Exchange Online Plan 1 + Exchange Online Archiving' -LegMonthly 6.10d -Claimed $script:gpnPhoneName
        $guest.Text | Should -Match ([regex]::Escape($sentences.Route)) -Because 'one earlier card is named: the Teams Phone swap; the zero calling-plan card is not a claim'
        $guest.Text | Should -Not -Match 'Domestic Calling Plan' -Because 'a card that books nothing is not named as already put forward'
        Assert-GpnRowMoney -Row $run.Row -Amount 507.24d -Where 'E3 hold MCOPSTN_6'
    }
}

Describe 'One Teams Phone licence funds one action -- a member shared mailbox is not a guest (control)' {

    It '(control) <Seat> pstn=<Pstn>: no guest card, 105 alone books, the row is its 74.40 -- the same row as before the stamp' -ForEach @(
        @{ Seat = 'Rooms Pro hold';   Pstn = $true;  Key = 'rooms-hold'; Row = 74.40d; Tags = 'SHARED_MAILBOX_HOLD;TEAMS_PHONE_RIGHTSIZE' }
        @{ Seat = 'Rooms Pro hold';   Pstn = $false; Key = 'rooms-hold'; Row = 74.40d; Tags = 'SHARED_MAILBOX_HOLD;TEAMS_PHONE_RIGHTSIZE' }
        @{ Seat = 'Rooms Pro big';    Pstn = $true;  Key = 'rooms-big';  Row = 74.40d; Tags = 'SHARED_MAILBOX_RETAIN;TEAMS_PHONE_RIGHTSIZE;MAILBOX_STORAGE' }
        @{ Seat = 'Rooms Pro big';    Pstn = $false; Key = 'rooms-big';  Row = 74.40d; Tags = 'SHARED_MAILBOX_RETAIN;TEAMS_PHONE_RIGHTSIZE;MAILBOX_STORAGE' }
        @{ Seat = 'E3 hold';          Pstn = $true;  Key = 'e3-hold';    Row = 74.40d; Tags = 'SHARED_MAILBOX_HOLD;E5_CONSOLIDATION;TEAMS_PHONE_RIGHTSIZE' }
        @{ Seat = 'E3 hold';          Pstn = $false; Key = 'e3-hold';    Row = 74.40d; Tags = 'SHARED_MAILBOX_HOLD;E5_CONSOLIDATION;TEAMS_PHONE_RIGHTSIZE' }
    ) {
        $spec = switch ($Key) {
            'rooms-hold' { @{ Skus = $script:gpnRooms; UserType = 'Member'; Hold = $true; Pstn = $Pstn } }
            'rooms-big'  { @{ Skus = $script:gpnRooms; UserType = 'Member'; MailboxMb = 60000; Pstn = $Pstn } }
            'e3-hold'    { @{ Skus = @('SPE_E3', 'MCOEV'); UserType = 'Member'; Hold = $true; Pstn = $Pstn } }
        }
        $run = Get-GpnRun -Key "member/$Key/$Pstn" -Spec $spec
        @($run.Recs | Where-Object { $_.Tag -eq 'GUEST_REVIEW' }).Count | Should -Be 0 -Because 'a member is not a guest'
        (@($run.Recs | ForEach-Object { $_.Tag }) -join ';') | Should -BeExactly $Tags -Because 'the same cards as before the stamp, in the same order'
        $booking = @($run.Recs | Where-Object { $_.Savings -gt 0 })
        $booking.Count | Should -Be 1 -Because "only the swap books: $(@($run.Recs | ForEach-Object { "$($_.Tag)=$($_.Savings)" }) -join ' ')"
        Assert-GpnSaving -Rec $booking[0] -Amount 74.40d -Where "member $Seat pstn=$Pstn"
        $booking[0].Tag | Should -BeExactly 'TEAMS_PHONE_RIGHTSIZE'
        Assert-GpnRowMoney -Row $run.Row -Amount $Row -Where "member $Seat pstn=$Pstn"
        $run.Row.'Savings Breakdown' | Should -BeExactly 'TEAMS_PHONE_RIGHTSIZE=74.40'
    }

    It 'the card is the same card on a member: it names MCOEV in its stamp whoever holds the licence (105 does not key anything on the account type)' -ForEach @(
        @{ Key = 'rooms-hold' }, @{ Key = 'rooms-big' }, @{ Key = 'e3-hold' }
    ) {
        $spec = switch ($Key) {
            'rooms-hold' { @{ Skus = $script:gpnRooms; UserType = 'Member'; Hold = $true; Pstn = $true } }
            'rooms-big'  { @{ Skus = $script:gpnRooms; UserType = 'Member'; MailboxMb = 60000; Pstn = $true } }
            'e3-hold'    { @{ Skus = @('SPE_E3', 'MCOEV'); UserType = 'Member'; Hold = $true; Pstn = $true } }
        }
        $run = Get-GpnRun -Key "member/$Key/True" -Spec $spec
        $card = Get-GpnCard -Run $run -Tag 'TEAMS_PHONE_RIGHTSIZE'
        Assert-GpnSaving -Rec $card -Amount 74.40d -Where "member $Key"
        (Get-GpnFlagged $card) | Should -BeExactly 'MCOEV'
    }

    It '(control) a member with the pay-as-you-go plan and PstnData on books both cards, the swap and the plan, and nothing nets either: 95.16' {
        $run = Get-GpnRun -Key 'member/e3holdpayg/True' -Spec @{ Skus = @('SPE_E3', 'MCOEV', $script:gpnPayg); UserType = 'Member'; Hold = $true; Pstn = $true }
        Assert-GpnSaving -Rec (Get-GpnCard -Run $run -Tag 'TEAMS_PHONE_RIGHTSIZE') -Amount 74.40d -Where 'member payg'
        Assert-GpnSaving -Rec (Get-GpnCard -Run $run -Tag 'CALLING_PLAN_SHELFWARE') -Amount 20.76d -Where 'member payg'
        Assert-GpnRowMoney -Row $run.Row -Amount 95.16d -Where 'member payg'
        $run.Row.'Savings Breakdown' | Should -BeExactly 'TEAMS_PHONE_RIGHTSIZE=74.40;CALLING_PLAN_SHELFWARE=20.76'
    }
}

Describe 'One Teams Phone licence funds one action -- a guest shared mailbox without Teams Phone is not touched (control)' {

    It '(control) <Seat> pstn=<Pstn>: no Teams Phone card, the guest card is the same text byte for byte, the row is the guest figure' -ForEach @(
        @{ Seat = 'Rooms Pro + Plan 1, hold'; Pstn = $true;  Key = 'rooms-hold'; Figure = 385.20d; Hash = '35284E743DABCAE6E7314008FBB3664CC1FBF7B4FC3BCCA5725073AB4F591C88' }
        @{ Seat = 'Rooms Pro + Plan 1, hold'; Pstn = $false; Key = 'rooms-hold'; Figure = 385.20d; Hash = '35284E743DABCAE6E7314008FBB3664CC1FBF7B4FC3BCCA5725073AB4F591C88' }
        @{ Seat = 'Rooms Pro + Plan 1, big';  Pstn = $true;  Key = 'rooms-big';  Figure = 375.60d; Hash = '0E0413C62699FE320BB77C1A8C63C5A4D0A08171EC9542327162F5DEEB0ECC2F' }
        @{ Seat = 'Rooms Pro + Plan 1, big';  Pstn = $false; Key = 'rooms-big';  Figure = 375.60d; Hash = '0E0413C62699FE320BB77C1A8C63C5A4D0A08171EC9542327162F5DEEB0ECC2F' }
        @{ Seat = 'E3, hold';                 Pstn = $true;  Key = 'e3-hold';    Figure = 402.84d; Hash = '7A2EBE6222F4A4AE2BDFBDCE78CC5D97FD3D0C6408C49171A6EF0D55D06DFC4D' }
        @{ Seat = 'E3, hold';                 Pstn = $false; Key = 'e3-hold';    Figure = 402.84d; Hash = '7A2EBE6222F4A4AE2BDFBDCE78CC5D97FD3D0C6408C49171A6EF0D55D06DFC4D' }
    ) {
        $spec = switch ($Key) {
            'rooms-hold' { @{ Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD'); UserType = 'Guest'; Hold = $true; Pstn = $Pstn } }
            'rooms-big'  { @{ Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD'); UserType = 'Guest'; MailboxMb = 60000; Pstn = $Pstn } }
            'e3-hold'    { @{ Skus = @('SPE_E3'); UserType = 'Guest'; Hold = $true; Pstn = $Pstn } }
        }
        $run = Get-GpnRun -Key "nophone/$Key/$Pstn" -Spec $spec
        @($run.Recs | Where-Object { $_.Tag -eq 'TEAMS_PHONE_RIGHTSIZE' }).Count | Should -Be 0
        $guest = Get-GpnCard -Run $run -Tag 'GUEST_REVIEW'
        Assert-GpnSaving -Rec $guest -Amount $Figure -Where "$Seat pstn=$Pstn"
        $guest.Tier | Should -Be 2
        $guest.Text | Should -Match 'To maintain policy compliance at lower cost' -Because 'the unclaimed swap wording: nothing earlier put anything forward on this stack'
        $guest.Text | Should -Not -Match 'is already put forward by'
        (Get-GpnTextHash $guest.Text) | Should -BeExactly $Hash -Because "the whole text, byte for byte, as master 84e9e2f wrote it: $($guest.Text)"
        Assert-GpnRowMoney -Row $run.Row -Amount $Figure -Where "$Seat pstn=$Pstn"
    }
}

Describe 'One Teams Phone licence funds one action -- where the shared-mailbox swap stands down nothing moves (control)' {

    It '(control) 070 claims MCOEV beside a suite that bundles it (E5 + Teams Phone on hold, pstn=<Pstn>): no swap card, DUPLICATE books and names MCOEV, the guest card and the row are what they were' -ForEach @(
        @{ Pstn = $true }, @{ Pstn = $false }
    ) {
        $run = Get-GpnRun -Key "standdown070/$Pstn" -Spec @{ Skus = @('SPE_E5', 'MCOEV'); UserType = 'Guest'; Hold = $true; Pstn = $Pstn }
        @($run.Recs | Where-Object { $_.Tag -eq 'TEAMS_PHONE_RIGHTSIZE' }).Count | Should -Be 0 -Because '105 defers SKU-precisely to 070 on the very licence it would swap'
        $dup = Get-GpnCard -Run $run -Tag 'DUPLICATE'
        Assert-GpnSaving -Rec $dup -Amount 104.40d -Where 'E5 + Teams Phone'
        (Get-GpnFlagged $dup) | Should -BeExactly 'MCOEV'
        $guest = Get-GpnCard -Run $run -Tag 'GUEST_REVIEW'
        Assert-GpnSaving -Rec $guest -Amount 659.28d -Where 'E5 + Teams Phone'
        (Get-GpnTextHash $guest.Text) | Should -BeExactly '46C47D065E7AF4A82F20C1698652AC1E25A03CDA6E79C9614519F1BC67B5AC80' -Because "master 84e9e2f wrote this card: $($guest.Text)"
        Assert-GpnRowMoney -Row $run.Row -Amount 763.68d -Where 'E5 + Teams Phone'
        $run.Row.'Savings Breakdown' | Should -BeExactly 'DUPLICATE=104.40;GUEST_REVIEW=659.28'
    }

    It '(control) 025 books the whole account of an oversized shared mailbox on E3 (stamping every priced licence, MCOEV included): no swap card, the guest card books 0, the row is 025''s 497.64, pstn=<Pstn>' -ForEach @(
        @{ Pstn = $true }, @{ Pstn = $false }
    ) {
        $run = Get-GpnRun -Key "standdown025/$Pstn" -Spec @{ Skus = @('SPE_E3', 'MCOEV'); UserType = 'Guest'; MailboxMb = 60000; Pstn = $Pstn }
        @($run.Recs | Where-Object { $_.Tag -eq 'TEAMS_PHONE_RIGHTSIZE' }).Count | Should -Be 0
        $premium = Get-GpnCard -Run $run -Tag 'NON_HUMAN_PREMIUM'
        Assert-GpnSaving -Rec $premium -Amount 497.64d -Where 'E3 big'
        (@($premium.Metadata['FlaggedSkus']) -contains 'MCOEV') | Should -BeTrue
        $guest = Get-GpnCard -Run $run -Tag 'GUEST_REVIEW'
        Assert-GpnSaving -Rec $guest -Amount 0d -Where 'E3 big'
        (Get-GpnTextHash $guest.Text) | Should -BeExactly '95420855F3C59C2379657BBF4074F61FA81322F26E60042719796B29E5EE2DB8' -Because "master 84e9e2f wrote this card: $($guest.Text)"
        Assert-GpnRowMoney -Row $run.Row -Amount 497.64d -Where 'E3 big'
    }

    It '(control) 020 books the whole account of a shared mailbox in Defender for Office 365 scope: no swap card and no guest card at all, the row is 020''s 580.44, pstn=<Pstn>' -ForEach @(
        @{ Pstn = $true }, @{ Pstn = $false }
    ) {
        $run = Get-GpnRun -Key "standdown020/$Pstn" -Spec @{ Skus = @('SPE_E3', 'MCOEV', 'ATP_ENTERPRISE'); UserType = 'Guest'; Mdo = $true; Pstn = $Pstn }
        @($run.Recs | Where-Object { $_.Tag -eq 'TEAMS_PHONE_RIGHTSIZE' }).Count | Should -Be 0
        @($run.Recs | Where-Object { $_.Tag -eq 'GUEST_REVIEW' }).Count | Should -Be 0 -Because '125 stands down beside a booked SHARED_MAILBOX'
        Assert-GpnSaving -Rec (Get-GpnCard -Run $run -Tag 'SHARED_MAILBOX') -Amount 580.44d -Where 'E3 + MDO'
        Assert-GpnRowMoney -Row $run.Row -Amount 580.44d -Where 'E3 + MDO'
    }
}

Describe 'One Teams Phone licence funds one action -- the room and equipment arm claims nothing (control)' {

    It '(control) a room mailbox holding Teams Phone gets 105''s Review card at 0 with NO FlaggedSkus key, and its row is 160''s figure alone' {
        $run = Get-GpnRun -Key 'room/mcoev' -Spec @{ Skus = @('EXCHANGESTANDARD', 'MCOEV'); UserType = 'Member'; Mailbox = 'RoomMailbox'; Receive = 0; Pstn = $true }
        $card = Get-GpnCard -Run $run -Tag 'TEAMS_PHONE_RIGHTSIZE'
        Assert-GpnSaving -Rec $card -Amount 0d -Where 'room + Teams Phone'
        $card.Confidence | Should -BeExactly 'Review'
        $card.Tier | Should -Be 2
        $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'a card at 0 claims no licence, and the room arm gives no downgrade advice at all'
        @($run.Recs | Where-Object { $_.Tag -eq 'GUEST_REVIEW' }).Count | Should -Be 0
        Assert-GpnRowMoney -Row $run.Row -Amount 42.00d -Where 'room + Teams Phone'
        $run.Row.'Savings Breakdown' | Should -BeExactly 'ROOM_EQUIPMENT=42.00'
    }
}

Describe 'One Teams Phone licence funds one action -- when the swap alone is the better route the guest card books nothing further' {

    It 'Exchange Online Plan 1 + Teams Phone on an oversized guest shared mailbox, pstn=<Pstn>: the whole route (63.60) is worth less than the swap already put forward (74.40), so 125 books 0 and says so, and the row is the swap -- 74.40, not 138.00' -ForEach @(
        @{ Pstn = $true }, @{ Pstn = $false }
    ) {
        $run = Get-GpnRun -Key "exo1big/$Pstn" -Spec @{ Skus = @('EXCHANGESTANDARD', 'MCOEV'); UserType = 'Guest'; MailboxMb = 60000; Pstn = $Pstn }
        $run.Seat.Ctx.AnnualCost | Should -Be 146.40d
        $swap = Get-GpnCard -Run $run -Tag 'TEAMS_PHONE_RIGHTSIZE'
        Assert-GpnSaving -Rec $swap -Amount 74.40d -Where 'Plan 1 + Teams Phone big'
        (Get-GpnFlagged $swap) | Should -BeExactly 'MCOEV'
        $guest = Get-GpnCard -Run $run -Tag 'GUEST_REVIEW'
        Assert-GpnSaving -Rec $guest -Amount 0d -Where 'Plan 1 + Teams Phone big'
        $guest.Text | Should -Match ([regex]::Escape("would free $(Format-GpnEuro 63.60d)/yr in total, and the separate assessment of $($script:gpnPhoneName) already put forward $(Format-GpnEuro 74.40d)/yr, so nothing further is booked here."))
        Assert-GpnRowMoney -Row $run.Row -Amount 74.40d -Where 'Plan 1 + Teams Phone big'
        $run.Row.$($script:gpnMoney) | Should -BeLessOrEqual $run.Seat.Ctx.AnnualCost
        $run.Row.'Savings Breakdown' | Should -BeExactly 'TEAMS_PHONE_RIGHTSIZE=74.40'
    }

    It 'the disclosed consequence: a guest card that books 0 is no booked route any more, so the storage warning that stood behind it shows (Savings 0), on the oversized mailbox only' {
        $big = Get-GpnRun -Key 'exo1big/True' -Spec @{ Skus = @('EXCHANGESTANDARD', 'MCOEV'); UserType = 'Guest'; MailboxMb = 60000; Pstn = $true }
        $storage = Get-GpnCard -Run $big -Tag 'MAILBOX_STORAGE'
        Assert-GpnSaving -Rec $storage -Amount 0d -Where 'Plan 1 + Teams Phone big'
        $hold = Get-GpnRun -Key 'exo1hold/True' -Spec @{ Skus = @('EXCHANGESTANDARD', 'MCOEV'); UserType = 'Guest'; Hold = $true; Pstn = $true }
        @($hold.Recs | Where-Object { $_.Tag -eq 'MAILBOX_STORAGE' }).Count | Should -Be 0 -Because 'a 10 MB mailbox has nothing to warn about'
        Assert-GpnSaving -Rec (Get-GpnCard -Run $hold -Tag 'GUEST_REVIEW') -Amount 0d -Where 'Plan 1 + Teams Phone hold'
        Assert-GpnRowMoney -Row $hold.Row -Amount 74.40d -Where 'Plan 1 + Teams Phone hold'
    }

    It '(control) Exchange Online Plan 1 alone on the same guest shared mailbox is untouched: no swap card, the whole account 146.40 as before' {
        $run = Get-GpnRun -Key 'exo1plain/True' -Spec @{ Skus = @('EXCHANGESTANDARD'); UserType = 'Guest'; Pstn = $true }
        @($run.Recs | Where-Object { $_.Tag -eq 'TEAMS_PHONE_RIGHTSIZE' }).Count | Should -Be 0
        Assert-GpnRowMoney -Row $run.Row -Amount 42.00d -Where 'Plan 1 alone'
    }
}

Describe 'One Teams Phone licence funds one action -- the executive summary and the remediation plan follow the row' {

    It '<Seat>: the headline is the row, the Tier it sits in carries it, and nothing else on the summary books a euro for this account' -ForEach @(
        @{ Seat = 'Rooms Pro hold'; Key = 'rooms-hold'; Row = 489.60d; Slot = 'Other';  SlotLike = 'OTHER SAVINGS*' }
        @{ Seat = 'Rooms Pro big';  Key = 'rooms-big';  Row = 480.00d; Slot = 'Tier 2'; SlotLike = 'TIER 2 SUBTOTAL' }
        @{ Seat = 'E3 hold + pay-as-you-go plan, PstnData on'; Key = 'e3-hold-payg'; Row = 528.00d; Slot = 'Other'; SlotLike = 'OTHER SAVINGS*' }
        @{ Seat = 'E3 hold'; Key = 'e3-hold'; Row = 507.24d; Slot = 'Other'; SlotLike = 'OTHER SAVINGS*' }
    ) {
        $run = switch ($Key) {
            'rooms-hold'   { Get-GpnRoomsRun -Family 'Enterprise' -Pstn $true -Route 'hold' }
            'rooms-big'    { Get-GpnRoomsRun -Family 'Enterprise' -Pstn $true -Route 'big' }
            'e3-hold-payg' { Get-GpnRun -Key 'e3holdpayg/True' -Spec @{ Skus = @('SPE_E3', 'MCOEV', $script:gpnPayg); UserType = 'Guest'; Hold = $true; Pstn = $true } }
            'e3-hold'      { Get-GpnRun -Key 'e3hold/True' -Spec @{ Skus = @('SPE_E3', 'MCOEV'); UserType = 'Guest'; Hold = $true; Pstn = $true } }
        }
        Assert-GpnRowMoney -Row $run.Row -Amount $Row -Where $Seat
        $sum = @(Build-ExecutiveSummary -UserRows @($run.Row) -SkuInventoryData @{})
        $headline = Get-GpnExecRows -Sum $sum -Tier 'Overview' -CategoryLike 'Estimated Optimization Potential'
        $headline.Count | Should -Be 1
        Get-GpnExecAmount $headline[0] | Should -BeOfType ([decimal])
        Get-GpnExecAmount $headline[0] | Should -Be $Row -Because 'the headline is the row, once'
        $slotRows = Get-GpnExecRows -Sum $sum -Tier $Slot -CategoryLike $SlotLike
        $slotRows.Count | Should -Be 1
        Get-GpnExecAmount $slotRows[0] | Should -Be $Row -Because "the $Slot subtotal carries the account"
        $tier1 = Get-GpnExecAmount (Get-GpnExecRows -Sum $sum -Tier 'Tier 1' -CategoryLike 'TIER 1 SUBTOTAL')[0]
        $tier2 = Get-GpnExecAmount (Get-GpnExecRows -Sum $sum -Tier 'Tier 2' -CategoryLike 'TIER 2 SUBTOTAL')[0]
        $other = Get-GpnExecAmount (Get-GpnExecRows -Sum $sum -Tier 'Other' -CategoryLike 'OTHER SAVINGS*')[0]
        ($tier1 + $tier2 + $other) | Should -Be $Row -Because 'the three subtotals reconcile with the headline for a one-account population'
    }

    It '<Seat>: the remediation plan puts the whole row in ONE package, the Teams Phone package (the first mapped tag of the account), and its total is the row' -ForEach @(
        @{ Seat = 'Rooms Pro hold'; Key = 'rooms-hold'; Row = 489.60d }
        @{ Seat = 'Rooms Pro big';  Key = 'rooms-big';  Row = 480.00d }
        @{ Seat = 'E3 hold + pay-as-you-go plan, PstnData on'; Key = 'e3-hold-payg'; Row = 528.00d }
        @{ Seat = 'E3 hold'; Key = 'e3-hold'; Row = 507.24d }
    ) {
        $run = switch ($Key) {
            'rooms-hold'   { Get-GpnRoomsRun -Family 'Enterprise' -Pstn $true -Route 'hold' }
            'rooms-big'    { Get-GpnRoomsRun -Family 'Enterprise' -Pstn $true -Route 'big' }
            'e3-hold-payg' { Get-GpnRun -Key 'e3holdpayg/True' -Spec @{ Skus = @('SPE_E3', 'MCOEV', $script:gpnPayg); UserType = 'Guest'; Hold = $true; Pstn = $true } }
            'e3-hold'      { Get-GpnRun -Key 'e3hold/True' -Spec @{ Skus = @('SPE_E3', 'MCOEV'); UserType = 'Guest'; Hold = $true; Pstn = $true } }
        }
        $rows = ConvertTo-GpnCsvRows -Rows @($run.Row)
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:gpnActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:gpnSku
        $packages = Get-GpnPackages -Plan $plan
        $packages.Count | Should -Be 1 -Because 'the single-claimant rule: the account joins one package'
        $packages[0].Action | Should -BeExactly 'Right-size Teams Phone seats' -Because 'the first mapped tag of the account, in scenario-priority order, is the swap'
        [decimal]$packages[0].SavingsEUR | Should -Be $Row
        $plan.Totals.SavingsEUR | Should -BeOfType ([decimal])
        $plan.Totals.SavingsEUR | Should -Be $Row -Because 'no account''s plan total is above what the row books'
        $plan.Totals.UserCount | Should -Be 1
        @($plan.Unplanned).Count | Should -Be 0
    }
}
