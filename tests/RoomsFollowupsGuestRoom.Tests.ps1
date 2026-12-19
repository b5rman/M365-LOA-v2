using module ..\modules\Classes.psm1

# A guest-typed account with a room mailbox: owner ruling of 2026-11-21 (the rooms follow-ups, item 4).
#
# THE RULING. A Teams Rooms licence is a DEVICE licence. Teams Rooms Pro can cover the room device (a room mailbox: ctx.IsRoomOrEquipment); its presence on the same account does not
# establish coverage for a PERSON. An account typed Guest in the directory whose mailbox is a room is a CLASSIFICATION CONFLICT, and guest status alone must not cause a Teams Rooms
# licence to be reclaimed. Scenario 125 (GUEST_REVIEW) used to book the seat's Rooms licence into the guest claim: the whole seat at Tier 1 (Rooms Pro alone: 416.40 a year) or, beside a suite,
# 1,106.88 at Tier 2 next to 160's own 732.48 card for the suite (Rooms Pro + Microsoft 365 E5: a row of 1,148.88, the whole account, where the non-room licence is worth 732.48), and the
# remediation proposal listed the account under "Reclaim guest-account licenses". Now 125 makes NO guest claim on such an account: it returns ONE Savings-0 Tier-2 card under its own tag (GUEST_ROOM_REVIEW, Priority 282,
# category 'Guest Room Classification Review') that names the conflict and asks the reader to confirm whether a Teams Rooms device signs in with the account. The licences that are not
# Teams Rooms licences are then assessed by the scenario that already owns a room account (160-RoomEquipment), on its own evidence.
#
# WHAT THIS FILE HOLDS. (1) The card, 125 alone: its fields, its text, every one of the twelve Teams Rooms part numbers, and the entry gates and controls around it (a guest user mailbox, a
# guest room without a Teams Rooms licence, Teams Shared Devices, a member room, no Exchange). (2) The whole scenario set on the guest-typed room, stack by stack and in both tenant
# families: the seat must read like its member-room twin plus the one card -- no card puts a Teams Rooms licence forward, no Tier-1 card, no row above the cost of what is not a Rooms licence.
# (3) The four fixtures through the whole chain: scenario cards, the real row, the executive partition (the real Build-ExecutiveSummary), the remediation proposal (the real
# Build-RemediationPlan), and the heatmap (the real post-processor). (4) The new tag in every table that names tags. (5) The seat-sweep invariant census (changed once, 2026-11-22: see the header paragraph below).
#
# HOW THE SEATS ARE BUILT. Every seat goes through the REAL Build-UserContext over synthetic lookups (contoso.com names): UserType 'Guest' makes IsGuest, a RoomMailbox / EquipmentMailbox mailbox
# type makes IsRoomOrEquipment, and AnnualCost and EffectiveSkuSet come from product code. The scenario set runs in its real order (Import-Scenarios / Invoke-Scenarios) and the row is the real
# Build-UserRow. "125 alone" passes only the GUEST_REVIEW scenario.
#
# CONTROLS vs REGRESSIONS. A test or assertion marked (control) passes on master 3420ad0, before this ruling: it is there so that a change cannot satisfy the regressions by deleting what 125
# must keep doing (a guest on a user mailbox still takes the guest card, a guest room without a Teams Rooms licence still takes the guest card, a member room is untouched, and the ordinary
# licensed guest of fixture c reads byte for byte as before). Every other test fails on master; each one that mixes a control with a decisive assertion is red there through the decisive one.
# The frozen texts and hashes of the controls were measured on master 3420ad0: re-pin them deliberately when 090, 125 or 160 re-word those cards.
#
# 2026-11-22 (owner rulings: the same card for a guest whose mailbox type the audit did not establish). A guest that holds a Teams Rooms licence and whose mailbox type is BLANK is a classification review
# too: the room gate needs the type, and an account the audit never typed has none. The decision turns on whether the audit established the type -- a completed Exchange sweep does not establish the type of an
# account it left out, and an Exchange Online mail user establishes only the recipient type visible in the cloud. Four ways the type goes unread get the ONE card (the same tag, category, tier, priority and
# instruction), each with its own evidence sentence and Metadata.MailboxEvidence: ExchangeNotCollected, NoMailboxObject, AbsentFromCompletedSweep, OnPremisesMailUser. The Rooms licence is out of every claim, and
# the account's other licences are assessed exactly as the same account without it (the twin) -- the guest card is the twin's card byte for byte, a Tier-1 figure included (OutputWriter honors it as it stands
# and lets it supersede co-fired Tier-2 deltas on the licences it names). Those seats are built by New-RfgSeat -Evidence, through the real Build-UserContext; their Describe is the last but one of this file,
# and the census Describe at the end holds the seat sweep's own check of the one figure that is no longer the AnnualCost. The baseline of these rulings is fc94d87, the commit before them, not master 3420ad0:
# the comment at the top of that Describe says which of its tests pass there.

# Does this machine have node? Read at discovery, so the rendered-chain It below can be skipped without it (as tests/CardWordingRender.Tests.ps1 does).
$script:rfgHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)

BeforeAll {
    # Every module this file needs, imported here so it passes when run alone. Helpers' catalogue and price state is built AFTER the imports (as the post-processors do), so every price reads
    # what the shipped list says whatever ran before.
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\TagDisplay.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\tools\SeatSweep.Compare.psm1" -Force
    $script:rfgRoot = (Resolve-Path "$PSScriptRoot\..").Path
    # The instant every seat is built at: its sign-in dates are 20 days before it, so no seat turns dormant as the wall clock moves on.
    $script:rfgNow = [datetime]::new(2026, 11, 21, 0, 0, 0, [System.DateTimeKind]::Utc)
    $script:rfgSku = Initialize-SkuData -ScriptRoot $script:rfgRoot -WarningAction SilentlyContinue 6>$null
    $script:rfgScenarios = @(Import-Scenarios -Path (Join-Path $script:rfgRoot 'scenarios'))
    if ($script:rfgScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:rfgScenarios.Count)" }
    $script:rfg125 = @($script:rfgScenarios | Where-Object { $_.Tag -eq 'GUEST_REVIEW' })
    if ($script:rfg125.Count -ne 1) { throw "expected one scenario tagged GUEST_REVIEW, found $($script:rfg125.Count)" }
    $script:rfgActions = Import-RemediationActions -Path (Join-Path $script:rfgRoot 'remediation\RemediationActions.json')
    $script:rfgMoney = 'Estimated Annual Savings (EUR)'
    $script:rfgTag = 'GUEST_ROOM_REVIEW'
    $script:rfgCategory = 'Guest Room Classification Review'
    $script:rfgProName = 'Microsoft Teams Rooms Pro'
    # The lane sentence of the guest card about the Entra ID P1 in Conditional Access scope (2026-11-22, review finding T1): where the P1 comes ONLY with a Teams Rooms licence scenario 110 withholds the
    # amount, so the sentence says the P1 is named, not priced; everywhere else it is the sentence it always was.
    $script:rfgLaneNew = 'The Entra ID P1 that Conditional Access scope requires is named, not priced, by the licensing-compliance assessment of this account until it is confirmed whether this account serves a Teams Rooms device.'
    $script:rfgLaneOld = 'The Entra ID P1 that Conditional Access scope requires is costed by the licensing-compliance assessment of this account.'
    $script:rfgLeftOutDefault = 'Teams Rooms licenses on the account are kept out of the guest assessment and no saving is counted for them. '

    # One seat as the audit builds it: the REAL Build-UserContext over synthetic lookups. -Mailbox NoExchange leaves the mailbox-type lookup empty (a run without Exchange).
    function script:New-RfgSeat {
        param(
            [Parameter(Mandatory)][string[]]$Skus,
            [ValidateSet('RoomMailbox', 'UserMailbox', 'SharedMailbox', 'EquipmentMailbox', 'NoExchange')][string]$Mailbox = 'RoomMailbox',
            [ValidateSet('Member', 'Guest')][string]$UserType = 'Guest',
            [ValidateSet('Enterprise', 'Business')][string]$Family = 'Enterprise',
            [string]$Upn = '',
            [ValidateSet('', 'ExchangeNotCollected', 'NoMailboxObject', 'AbsentFromCompletedSweep', 'OnPremisesMailUser')][string]$Evidence = '',
            [switch]$CaScope,
            [switch]$NeverSignedIn,
            [int]$SignInDaysAgo = 20,
            [switch]$Pstn,
            # Microsoft 365 E5 with its own Phone System plan switched off: without a call log its swaps are held otherwise (audit finding 32).
            [switch]$PhoneOff
        )
        # -Evidence (2026-11-22) builds a guest whose mailbox type the audit did not establish, on one of the four paths; the type is blank on all of them.
        if ($Evidence) { $Mailbox = 'NoExchange' }
        $isRoomKind = ($Mailbox -in @('RoomMailbox', 'EquipmentMailbox'))
        if ([string]::IsNullOrWhiteSpace($Upn)) { $Upn = if ($isRoomKind) { 'room@contoso.com' } else { 'user@contoso.com' } }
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
        $inventory.LkpUserObj[$Upn] = [pscustomobject]@{ DisplayName = $Upn; Department = $(if ($isRoomKind) { 'Facilities' } else { 'Sales' }); UserType = $UserType; AccountEnabled = $true; CreatedDateTime = '2020-01-15T00:00:00Z' }
        $inventory.UserLicenseMap[$Upn] = ($Skus -join '; ')
        # Statement form: an if-EXPRESSION would enumerate a set into a case-sensitive Object[].
        $inventory.UserDisabledPlansMap[$Upn] = @()
        if ($Mailbox -ne 'NoExchange') { $inventory.LkpMailboxType[$Upn] = $Mailbox }
        # The four paths as the real Build-UserContext reads them from a run's inventory. ExchangeNotCollected is -SkipEXO: no mailbox sweep and no recipient sweep, and the tenant says Exchange was not read. The other three are a LOADED run whose
        # mailbox sweep returned a colleague's mailbox (so ExoDataPopulated is true) and none for this account; they differ in what the recipient sweep and the Graph mailbox reports say:
        #   NoMailboxObject           the recipient is a guest mail user and no report shows a mailbox -> MailboxLocation None
        #   OnPremisesMailUser        the recipient is a mail user, no report shows a mailbox            -> MailboxLocation OnPremises
        #   AbsentFromCompletedSweep  no recipient record, and a Graph mailbox report shows a mailbox   -> MailboxLocation Cloud
        $exoRan = ($Mailbox -ne 'NoExchange')
        $graphMailbox = $true
        switch ($Evidence) {
            'ExchangeNotCollected' { $inventory.RecipientSweepLoaded = $false }
            'NoMailboxObject' { $exoRan = $true; $inventory.LkpRecipientType[$Upn] = 'GuestMailUser'; $graphMailbox = $false }
            'OnPremisesMailUser' { $exoRan = $true; $inventory.LkpRecipientType[$Upn] = 'MailUser'; $graphMailbox = $false }
            'AbsentFromCompletedSweep' { $exoRan = $true }
        }
        if ($Evidence -and $exoRan) { $inventory.LkpMailboxType['colleague@contoso.com'] = 'UserMailbox' }
        # The last sign-in is $SignInDaysAgo days before the seat's instant (20 days by default: 2026-11-01); a larger figure is a dormant account (the tenant's window is 90 days).
        if (-not $NeverSignedIn) { $signInStamp = $script:rfgNow.AddDays(-$SignInDaysAgo).ToString('yyyy-MM-ddTHH:mm:ssZ'); $inventory.LkpSignIn[$Upn] = @{ lastSignInDateTime = $signInStamp; lastNonInteractiveSignInDateTime = $signInStamp } }
        $lookups = @{ ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser[$Upn] = [pscustomobject]@{ 'User Principal Name' = $Upn; 'Is Deleted' = 'False' }
        if ($graphMailbox) {
            $lookups.Email[$Upn] = if ($isRoomKind) { [pscustomobject]@{ 'Send Count' = 0; 'Receive Count' = 0; 'Read Count' = 0 } } else { [pscustomobject]@{ 'Send Count' = 25; 'Receive Count' = 120; 'Read Count' = 90 } }
            $lookups.Mailbox[$Upn] = [pscustomobject]@{ 'Storage Used (Byte)' = (10 * 1MB); 'Item Count' = 10; 'Has Archive' = 'False' }
        }
        $tenant = @{
            SkuData = $script:rfgSku; AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 90; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; Lookups = $lookups; ExoConnected = $exoRan; ExoDataPopulated = $exoRan
            TenantFamily = $Family
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
        }
        $tenant.UserLicenseOffTokensMap = if ($PhoneOff) { @{ $Upn = @{ 'SPE_E5' = @('MCOEV') } } } else { @{} }
        # -Pstn is the sweep grid's PstnData-on tenant: the call report was read and the seat made no call, so a sign-in card may book a licence that carries telephony (without it 030 and 040 hedge to Savings 0).
        if ($Pstn) {
            $tenant.AvailableData = @($tenant.AvailableData) + 'PstnData'
            $tenant.PstnCallProfile = @{ $Upn = @{ Domestic = 0; International = 0; Unknown = 0; Total = 0; Conference = 0; DirectRouting = 0 } }
            $tenant.PstnDataComplete = $true; $tenant.PstnDirectRoutingLoaded = $true; $tenant.PstnDirectRoutingComplete = $true; $tenant.PstnWindowDays = 90
        }
        $ctx = Build-UserContext -UPN $Upn -Lookups $lookups -SkuInventoryData $inventory -EntraData $entra -ExoData $exo -SkuData $script:rfgSku -Thresholds $thresholds -Now $script:rfgNow
        if ($null -eq $ctx) { throw "Build-UserContext returned no context for $Upn" }
        if ([bool]$ctx.IsRoomOrEquipment -ne $isRoomKind) { throw "the seat is not a $Mailbox -- IsRoomOrEquipment reads $($ctx.IsRoomOrEquipment)" }
        if ([bool]$ctx.IsGuest -ne ($UserType -eq 'Guest')) { throw "the seat is not a $UserType -- IsGuest reads $($ctx.IsGuest)" }
        if ($CaScope) { $ctx.CaPolicies = 'Require MFA'; $ctx.MatchedScopedCaPolicy = $true }
        if ($Evidence) {
            if (-not [string]::IsNullOrWhiteSpace($ctx.MailboxType)) { throw "the $Evidence seat has a mailbox type ($($ctx.MailboxType))" }
            $wantLocation = @{ NoMailboxObject = 'None'; AbsentFromCompletedSweep = 'Cloud'; OnPremisesMailUser = 'OnPremises' }
            if ($wantLocation.ContainsKey($Evidence) -and $ctx.MailboxLocation -ne $wantLocation[$Evidence]) { throw "the $Evidence seat reads MailboxLocation '$($ctx.MailboxLocation)', not '$($wantLocation[$Evidence])'" }
        }
        return @{ Ctx = $ctx; Tenant = $tenant; Inventory = $inventory }
    }
    # Scenario 125 alone. A scenario that threw would read as "no card", so a thrown scenario fails the run here.
    function script:Invoke-RfgAlone {
        param($Seat)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:rfg125 -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'scenario 125 threw on this seat, which would read as no card' }
        return @{ Recs = $recs }
    }
    # The whole scenario set in its real order, then the real row.
    function script:Invoke-RfgSet {
        param($Seat)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:rfgScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat, which would read as no card' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        return @{ Recs = $recs; Row = $row }
    }
    # The cards of the given tags of a run, as a leading-comma array (an empty or one-item result stays an array).
    function script:Get-RfgCards {
        param($Recs, [string[]]$Tags)
        return , @($Recs | Where-Object { $_.Tag -in $Tags })
    }
    function script:Get-RfgFlagged {
        param($Rec)
        if ($null -ne $Rec.Metadata -and $Rec.Metadata.ContainsKey('FlaggedSkus')) { return (@($Rec.Metadata['FlaggedSkus']) -join ',') }
        return ''
    }
    # The pinned text hashes were re-recorded for finding 05b (amounts written with the invariant culture) from master 55f6870 run under the invariant culture, where it wrote the same text
    # this tree writes on every host. Before that they held the same cards with the recording host's separators.
    function script:Get-RfgTextHash {
        param([string]$Text)
        return [System.BitConverter]::ToString([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes([string]$Text))).Replace('-', '')
    }
    # One line per card, for comparing two runs card by card: tag, tier, priority, savings, confidence, stamp and the hash of the whole text.
    # -LaneToOld reads the new lane sentence as the old one (2026-11-22): a guest card whose P1 comes only with a Teams Rooms licence is its twin's card but for that one sentence.
    function script:Get-RfgCardLines {
        param($Recs, [string[]]$ExceptTags = @(), [switch]$LaneToOld)
        return @($Recs | Where-Object { $_.Tag -notin $ExceptTags } | ForEach-Object { $cardText = if ($LaneToOld) { ([string]$_.Text).Replace($script:rfgLaneNew, $script:rfgLaneOld) } else { [string]$_.Text }; "$($_.Tag)|T$($_.Tier)|P$($_.Priority)|$($_.Savings.ToString([cultureinfo]::InvariantCulture))|$($_.Confidence)|$(Get-RfgFlagged $_)|$(Get-RfgTextHash $cardText)" })
    }
    function script:Get-RfgTexts {
        param($Recs)
        return (@($Recs | ForEach-Object { "$($_.Tag): $($_.Text)" }) -join ' | ')
    }
    function script:Get-RfgRoomsAnnual {
        param([string[]]$Skus)
        [decimal]$sum = 0
        foreach ($sku in $Skus) { if (Test-SkuIsTeamsRoomsLicense -Sku $sku) { $sum += [math]::Round([decimal](Get-SkuMonthlyPrice $sku) * 12, 2) } }
        return $sum
    }
    # The row's money, asserted present and a [decimal] before its value (a [decimal] cast of a blank cell reads 0 and passes a typed-zero check).
    function script:Assert-RfgRowMoney {
        param($Row, [decimal]$Amount, [string]$Where)
        $Row.PSObject.Properties[$script:rfgMoney] | Should -Not -BeNullOrEmpty -Because "$Where : the row carries the '$($script:rfgMoney)' column"
        $Row.$($script:rfgMoney) | Should -BeOfType ([decimal])
        $Row.$($script:rfgMoney) | Should -Be $Amount -Because "$Where : the row books $($Row.$($script:rfgMoney)) as '$($Row.'Savings Breakdown')'"
    }
    # A card's own saving: present, a [decimal], then the value.
    function script:Assert-RfgSaving {
        param($Rec, [decimal]$Amount, [string]$Where)
        $Rec | Should -Not -BeNullOrEmpty -Because "$Where : the card is there"
        $Rec.Savings | Should -BeOfType ([decimal])
        $Rec.Savings | Should -Be $Amount -Because "$Where : $($Rec.Tag) books $($Rec.Savings)"
    }
    # The owner's wording of the card with the held licence names and the mailbox kind inserted. Five sentences when another paid licence is held, four when none is: the last one is
    # then not written, and the card says nothing of other licences.
    function script:Get-RfgExpectedText {
        param([string]$Names, [string]$MailboxPhrase = 'a room mailbox', [bool]$OtherPaid = $false)
        $text = "This account is a guest in the directory, but its mailbox is $MailboxPhrase and it holds $Names. " +
            'A Teams Rooms license belongs to a meeting-room device, so guest status alone is not treated as a reason to release it. ' +
            'Teams Rooms licenses on the account are kept out of the guest assessment and no saving is counted for them. ' +
            'Consider confirming whether a Teams Rooms device signs in with this account, and correcting the account type if so.'
        if ($OtherPaid) { $text += ' Other paid licenses on the account are assessed on their own evidence in the room assessment.' }
        return $text
    }
    # The owner's wording of the card for a guest whose mailbox type was not established (2026-11-22): the lead, the evidence sentence of the path, the two sentences about the device licence, the owner's one
    # instruction verbatim, and -- only where a guest card for the other licences follows -- the last sentence. The four evidence sentences are the ones the audit can truthfully say of each path.
    function script:Get-RfgUnreadExpectedText {
        param([string]$Evidence, [string]$Names, [bool]$OtherPaid = $false, [string]$LeftOut = $script:rfgLeftOutDefault)
        $reason = switch ($Evidence) {
            'ExchangeNotCollected' { 'Exchange Online mailbox data was not collected on this run, so the mailbox type of this account was not read.' }
            'NoMailboxObject' { 'Exchange Online returned no mailbox for this account, so its mailbox type was not established.' }
            'AbsentFromCompletedSweep' { 'The Exchange Online mailbox sweep returned mailboxes but none for this account, so its mailbox type was not read.' }
            'OnPremisesMailUser' { 'Exchange Online lists this account as a mail user that is not hosted in Exchange Online, so its mailbox type is not visible from the cloud.' }
            default { throw "no such path: $Evidence" }
        }
        $text = "This account is a guest in the directory and holds $Names. $reason " +
            'A Teams Rooms license belongs to a meeting-room device, so guest status alone is not treated as a reason to release it. ' +
            $LeftOut +
            'Confirm whether this account serves a Teams Rooms device before reclaiming its Rooms license.'
        if ($OtherPaid) { $text += ' The other paid licenses on the account are assessed as they would be on any guest account.' }
        return $text
    }
    # The remediation plan of some real rows (the real Build-RemediationPlan over rows read back from CSV text).
    function script:Get-RfgPlanOf {
        param($Rows)
        $csvRows = ConvertTo-RfgCsvRows -Rows @($Rows)
        return Build-RemediationPlan -UserRows $csvRows -ActionData $script:rfgActions -Config @{ HourlyRateEUR = [decimal]125 }
    }
    # Rows as the post-processors read them: a CSV with every cell as text, written and read under the invariant culture (a decimal comma would change every figure).
    function script:ConvertTo-RfgCsvRows {
        param($Rows)
        $old = [System.Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
            return , @($Rows | ConvertTo-Csv -NoTypeInformation | ConvertFrom-Csv)
        } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $old }
    }
    function script:Get-RfgExecRows {
        param($Sum, [string]$Tier, [string]$CategoryLike)
        return , @($Sum | Where-Object { $_.Tier -eq $Tier -and $_.Category -like $CategoryLike })
    }
    function script:Get-RfgExecAmount {
        param($ExecRow)
        if ($null -eq $ExecRow -or "$($ExecRow.'Annual Amount (EUR)')" -eq '') { return $null }
        return [decimal]$ExecRow.'Annual Amount (EUR)'
    }
    # The packages of a plan, flat: Action, SavingsEUR, UserCount and the UPNs, whichever phase holds them.
    function script:Get-RfgPackages {
        param($Plan)
        return , @(foreach ($phase in @($Plan.Phases)) { foreach ($package in @($phase.Packages)) { $package } })
    }
    function script:Get-RfgPackageUpns {
        param($Package)
        return , @(@($Package.Users) | ForEach-Object { [string]$_.UPN })
    }

    # The four fixtures of the ruling, each as the audit sees it. a and b are guest-typed room mailboxes; c is an ordinary licensed guest on a user mailbox (its card must not move);
    # d is a member room mailbox (its card must not move either). e (2026-11-22) is a guest holding Rooms Pro whose mailbox type the audit did not establish (no mailbox object): the heatmap's tile counts it.
    function script:New-RfgFixtureRun {
        param([ValidateSet('a', 'b', 'c', 'd', 'e')][string]$Name)
        $spec = switch ($Name) {
            'a' { @{ Skus = @('Microsoft_Teams_Rooms_Pro'); Mailbox = 'RoomMailbox'; UserType = 'Guest'; Upn = 'a@contoso.com' } }
            'b' { @{ Skus = @('Microsoft_Teams_Rooms_Pro', 'SPE_E5'); Mailbox = 'RoomMailbox'; UserType = 'Guest'; Upn = 'b@contoso.com' } }
            'c' { @{ Skus = @('SPE_E5'); Mailbox = 'UserMailbox'; UserType = 'Guest'; Upn = 'c@contoso.com' } }
            'd' { @{ Skus = @('Microsoft_Teams_Rooms_Pro', 'SPE_E5'); Mailbox = 'RoomMailbox'; UserType = 'Member'; Upn = 'd@contoso.com' } }
            'e' { @{ Skus = @('Microsoft_Teams_Rooms_Pro'); Mailbox = 'NoExchange'; UserType = 'Guest'; Upn = 'e@contoso.com'; Evidence = 'NoMailboxObject' } }
        }
        $seat = New-RfgSeat -Skus $spec.Skus -Mailbox $spec.Mailbox -UserType $spec.UserType -Upn $spec.Upn -Evidence ([string]$spec.Evidence) -PhoneOff:($Name -eq 'c')
        $run = Invoke-RfgSet -Seat $seat
        return @{ Seat = $seat; Recs = $run.Recs; Row = $run.Row }
    }
    # The sweep run builders of tests/SeatSweep.Tests.ps1: the JSON shape the worker emits, as in-memory objects, so the comparator's own census can be asked.
    function script:New-RfgSweepRec {
        param([string]$Tag, [int]$Tier = 2, [decimal]$Savings = 0, [string]$Confidence = 'Review', [int]$Priority = 100, [string]$FlaggedSkus = '', [string]$Category = 'Cat', [string]$TextHash = 'aaaaaaaaaaaa')
        return [PSCustomObject][ordered]@{
            tag = $Tag; tier = $Tier; savings = $Savings; confidence = $Confidence; priority = $Priority
            flaggedSkus = $FlaggedSkus; hatch = ''; complianceCost = [decimal]0; category = $Category; textHash = $TextHash
        }
    }
    function script:New-RfgSweepSeat {
        param([string]$Shape = 'gRoom', [string]$Stack = 'Microsoft_Teams_Rooms_Pro', [decimal]$Annual = 0, [decimal]$RowSav = 0, [object[]]$Recs = @())
        $recs = @($Recs)
        $tags = @($recs | ForEach-Object { $_.tag })
        $bd = @($recs | Where-Object { $_.savings -gt 0 } | ForEach-Object { '{0}={1:0.00}' -f $_.tag, $_.savings })
        return [PSCustomObject][ordered]@{
            seat = "Enterprise/pstn=True/$Shape/$Stack"; family = 'Enterprise'; pstn = $true; shape = $Shape; stack = $Stack
            annual = $Annual; rowSav = $RowSav; rowComp = [decimal]0
            breakdown = ($bd -join ';'); allTags = ($tags -join ';'); primary = ''; tier = ''
            recs = $recs
        }
    }
    function script:New-RfgSweepRun {
        param([string]$Label, [object[]]$Seats, [hashtable]$Files)
        return [PSCustomObject]@{
            schema = 1; label = $Label; root = "D:\tree-$Label"; generatedUtc = '2026-11-21T00:00:00Z'
            elapsedSeconds = 1.5; scenarioErrors = 0
            grid = [PSCustomObject]@{ path = 'grid.psd1'; families = @('Enterprise'); pstn = @($true); stacks = 1; shapes = 1; seats = @($Seats).Count }
            scenarios = @(
                [PSCustomObject]@{ file = '125-GuestReview.ps1'; tag = 'GUEST_REVIEW'; priority = 125; tier = 1; emits = @('GUEST_REVIEW', 'GUEST_ROOM_REVIEW') }
                [PSCustomObject]@{ file = '160-RoomEquipment.ps1'; tag = 'ROOM_EQUIPMENT'; priority = 160; tier = 2; emits = @('ROOM_EQUIPMENT') }
            )
            files = [PSCustomObject]$Files
            seats = @($Seats)
        }
    }
}

Describe 'GUEST_ROOM_REVIEW -- scenario 125 alone on a guest-typed room mailbox that holds a Teams Rooms licence: the card' {

    It 'is ONE Savings-0 Tier-2 card of its own tag and category: Review, Priority 282, no licence stamped (Rooms Pro alone)' {
        $seat = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro') -Mailbox RoomMailbox -UserType Guest
        $recs = (Invoke-RfgAlone -Seat $seat).Recs
        $recs.Count | Should -Be 1 -Because "125 makes no guest claim at all: $(Get-RfgTexts $recs)"
        $card = $recs[0]
        $card.Tag | Should -BeExactly $script:rfgTag
        $card.Category | Should -BeExactly $script:rfgCategory
        Assert-RfgSaving -Rec $card -Amount 0 -Where 'Rooms Pro alone'
        $card.Tier | Should -BeOfType ([int])
        $card.Tier | Should -Be 2 -Because 'a Tier-1 card at Savings 0 would be re-inflated to the whole AnnualCost by Build-UserRow'
        $card.Confidence | Should -BeExactly 'Review'
        $card.Priority | Should -BeOfType ([int])
        $card.Priority | Should -Be 282 -Because 'the informational band: a Savings-0 card must not win the row''s primary category over a card that books money'
        $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'the card claims no licence, so no later card stands down for it and the Teams Rooms licence is in no stamp'
    }

    It 'says what the ruling says, in the owner''s wording: the whole text of the Rooms Pro card' {
        $seat = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro') -Mailbox RoomMailbox -UserType Guest
        $card = (Invoke-RfgAlone -Seat $seat).Recs[0]
        $card.Text | Should -BeExactly ('This account is a guest in the directory, but its mailbox is a room mailbox and it holds Microsoft Teams Rooms Pro. ' +
            'A Teams Rooms license belongs to a meeting-room device, so guest status alone is not treated as a reason to release it. ' +
            'Teams Rooms licenses on the account are kept out of the guest assessment and no saving is counted for them. ' +
            'Consider confirming whether a Teams Rooms device signs in with this account, and correcting the account type if so.')
    }

    It 'names the licences through the catalogue and adds the sentence about other paid licences only when one is held: <Name>' -ForEach @(
        @{ Name = 'a suite'; Skus = @('Microsoft_Teams_Rooms_Pro', 'SPE_E5'); OtherPaid = $true }
        @{ Name = 'an Exchange plan'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD'); OtherPaid = $true }
        @{ Name = 'a paid add-on that nothing else prices'; Skus = @('Microsoft_Teams_Rooms_Pro', 'AAD_PREMIUM'); OtherPaid = $true }
        @{ Name = 'only a free licence beside the Rooms licence (control of the sentence: nothing is said of other licences)'; Skus = @('Microsoft_Teams_Rooms_Pro', 'FLOW_FREE'); OtherPaid = $false }
        @{ Name = 'two Rooms licences and nothing else'; Skus = @('Microsoft_Teams_Rooms_Pro', 'MEETING_ROOM'); OtherPaid = $false }
    ) {
        $seat = New-RfgSeat -Skus $Skus -Mailbox RoomMailbox -UserType Guest
        $recs = (Invoke-RfgAlone -Seat $seat).Recs
        $recs.Count | Should -Be 1
        $rooms = @($Skus | Where-Object { Test-SkuIsTeamsRoomsLicense -Sku $_ })
        $names = (@($rooms | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ' and ')
        $recs[0].Text | Should -BeExactly (Get-RfgExpectedText -Names $names -OtherPaid $OtherPaid) -Because $Name
    }

    It 'speaks of an equipment mailbox as an equipment mailbox' {
        $seat = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro') -Mailbox EquipmentMailbox -UserType Guest
        $recs = (Invoke-RfgAlone -Seat $seat).Recs
        $recs.Count | Should -Be 1
        $recs[0].Tag | Should -BeExactly $script:rfgTag
        $recs[0].Text | Should -BeExactly (Get-RfgExpectedText -Names $script:rfgProName -MailboxPhrase 'an equipment mailbox')
    }

    It 'fires for each of the twelve Teams Rooms part numbers alone, the free Basic and the unpriced Premium included: <Sku>' -ForEach @(
        @{ Sku = 'Microsoft_Teams_Rooms_Pro' }, @{ Sku = 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing' }, @{ Sku = 'Microsoft_Teams_Rooms_Pro_FAC' }
        @{ Sku = 'Microsoft_Teams_Rooms_Pro_GCC' }, @{ Sku = 'Microsoft_Teams_Rooms_Basic' }, @{ Sku = 'Microsoft_Teams_Rooms_Basic_without_Audio_Conferencing' }
        @{ Sku = 'Microsoft_Teams_Rooms_Basic_FAC' }, @{ Sku = 'MEETING_ROOM' }, @{ Sku = 'MEETING_ROOM_NOAUDIOCONF' }
        @{ Sku = 'MEETING_ROOM_GOV' }, @{ Sku = 'MEETING_ROOM_GOV_NOAUDIOCONF' }, @{ Sku = 'MTR_PREM' }
    ) {
        # the gate is Helpers' one set, not a list of this scenario's: the part number must be in it for this test to mean what it says
        (Test-SkuIsTeamsRoomsLicense -Sku $Sku) | Should -BeTrue -Because "$Sku is one of the twelve"
        $seat = New-RfgSeat -Skus @($Sku) -Mailbox RoomMailbox -UserType Guest
        $run = Invoke-RfgSet -Seat $seat
        $cards = Get-RfgCards -Recs $run.Recs -Tags @($script:rfgTag)
        $cards.Count | Should -Be 1 -Because "$Sku held by a guest-typed room: $(Get-RfgTexts $run.Recs)"
        @($run.Recs | Where-Object { $_.Tag -eq 'GUEST_REVIEW' }).Count | Should -Be 0 -Because "$Sku : no guest claim"
        Assert-RfgRowMoney -Row $run.Row -Amount 0 -Where $Sku
    }

    It 'holds the sentence rules of a card the dashboards split into bullets: ASCII, advisory, no figure, no licence code, every sentence its own' {
        $seat = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'MEETING_ROOM', 'MTR_PREM', 'SPE_E5') -Mailbox RoomMailbox -UserType Guest
        $card = (Invoke-RfgAlone -Seat $seat).Recs[0]
        $card.Tag | Should -BeExactly $script:rfgTag
        $card.Text | Should -Match '^[\x20-\x7E]+$' -Because 'ASCII only'
        $sentences = @($card.Text -split '(?<=[.!?])\s+(?=[A-Z0-9])')
        $sentences.Count | Should -Be 5
        foreach ($sentence in $sentences) {
            $sentence | Should -Match '^[A-Z]' -Because 'each sentence starts with a capital, so the splitter keeps it'
            $sentence | Should -Match '[.]$' -Because 'and ends at a full stop'
            @($sentence -split '\s+').Count | Should -BeLessOrEqual 40 -Because "the 40-word bullet bar: $sentence"
        }
        foreach ($sentence in @($sentences | Select-Object -Skip 1)) { $sentence | Should -Not -Match '^(This|It|That|They|These)\b' -Because "a pronoun-led sentence becomes an orphan bullet: $sentence" }
        $card.Text | Should -Match 'Consider confirming' -Because 'advisory tone'
        $card.Text | Should -Not -Match '(?i)\b(remove|downgrade|reclaim|cancel|delete)\b' -Because 'the assessment presents options, never directives'
        $card.Text | Should -Not -Match '(\u20AC|EUR|\d+[.,]\d{2})' -Because 'no figure and no euro badge'
        $card.Text | Should -Not -Match '(Microsoft_Teams|MEETING_ROOM|MTR_PREM|SPE_E5)' -Because 'licences are named through the catalogue'
        $card.Text | Should -Not -Match '^[A-Z][A-Z_ ]{3,}:' -Because 'no ALL-CAPS tag prefix'
        $card.Text | Should -Match 'their own evidence in the room assessment\.$' -Because 'this seat holds a suite, so the card ends on the sentence about other paid licenses'
    }

    It '(control) a guest-typed room WITHOUT a Teams Rooms licence takes the arms it always took: no new card, the guest card as before' {
        $seat = New-RfgSeat -Skus @('SPE_E5') -Mailbox RoomMailbox -UserType Guest -PhoneOff
        $run = Invoke-RfgSet -Seat $seat
        @($run.Recs | Where-Object { $_.Tag -eq $script:rfgTag }).Count | Should -Be 0 -Because 'a room mailbox alone is not the conflict: the Rooms licence is the other half'
        $guestCards = Get-RfgCards -Recs $run.Recs -Tags @('GUEST_REVIEW')
        $guestCards.Count | Should -Be 1
        Assert-RfgSaving -Rec $guestCards[0] -Amount 690.48d -Where 'guest room, SPE_E5 alone'
        $guestCards[0].Tier | Should -Be 2
        (Get-RfgTextHash $guestCards[0].Text) | Should -BeExactly 'EC486B96264AB97F44B9E576DCCAAE4B4E1D386CB285DA199A80B1B3F0C1C6D6' -Because 'the text is the one master wrote, byte for byte'
        $roomCards = Get-RfgCards -Recs $run.Recs -Tags @('ROOM_EQUIPMENT')
        $roomCards.Count | Should -Be 1
        Assert-RfgSaving -Rec $roomCards[0] -Amount 0 -Where 'guest room, SPE_E5 alone: 160'
        (Get-RfgTextHash $roomCards[0].Text) | Should -BeExactly '0F31CB2EB538C26493D9B2A85ABA4045FAE53A63063C8289AE27A16DC4AAA59D' -Because 'the room card is master''s, byte for byte'
        Assert-RfgRowMoney -Row $run.Row -Amount 690.48d -Where 'guest room, SPE_E5 alone'
    }

    It '(control) Teams Shared Devices (MCOCAP) is not a Teams Rooms licence: a guest-typed room that holds it takes the guest card, held over the shared phone (finding 32)' {
        (Test-SkuIsTeamsRoomsLicense -Sku 'MCOCAP') | Should -BeFalse -Because 'a different product; the one set of the twelve does not name it'
        $seat = New-RfgSeat -Skus @('MCOCAP') -Mailbox RoomMailbox -UserType Guest
        $run = Invoke-RfgSet -Seat $seat
        @($run.Recs | Where-Object { $_.Tag -eq $script:rfgTag }).Count | Should -Be 0
        $guestCards = Get-RfgCards -Recs $run.Recs -Tags @('GUEST_REVIEW')
        $guestCards.Count | Should -Be 1
        $guestCards[0].Text | Should -Match 'The change would remove Microsoft Teams Shared Devices, which serves a call queue, an auto attendant or a shared phone\. Verify the telephone service of this account first\.'
        $guestCards[0].Metadata['RemediationIneligible'] | Should -BeTrue
        Assert-RfgRowMoney -Row $run.Row -Amount 0 -Where 'guest room, MCOCAP alone'
    }

    It '(control) a guest on a USER mailbox that holds Teams Rooms Pro is still the guest card, Tier 1 at the whole cost and stamped: the gate is the room mailbox AND the Rooms licence' {
        $seat = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro') -Mailbox UserMailbox -UserType Guest
        $run = Invoke-RfgSet -Seat $seat
        @($run.Recs | Where-Object { $_.Tag -eq $script:rfgTag }).Count | Should -Be 0
        $guestCards = Get-RfgCards -Recs $run.Recs -Tags @('GUEST_REVIEW')
        $guestCards.Count | Should -Be 1
        Assert-RfgSaving -Rec $guestCards[0] -Amount 416.40d -Where 'guest user mailbox, Rooms Pro'
        $guestCards[0].Tier | Should -Be 1
        (Get-RfgFlagged $guestCards[0]) | Should -BeExactly 'Microsoft_Teams_Rooms_Pro'
        (Get-RfgTextHash $guestCards[0].Text) | Should -BeExactly 'ED2031AF55C915E98330323AA4E7643132184B66E04E0C45097EF3B1469D8020'
        Assert-RfgRowMoney -Row $run.Row -Amount 416.40d -Where 'guest user mailbox, Rooms Pro'
    }

    It 'with no Exchange mailbox type on the run IsRoomOrEquipment reads false for the account, so the ROOM gate does not fire -- and since 2026-11-22 the account is the classification review of a guest whose type was not established, no longer the guest card it was (416.40, Tier 1, the Rooms licence stamped)' {
        $seat = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro') -Mailbox NoExchange -UserType Guest
        $seat.Ctx.IsRoomOrEquipment | Should -BeFalse
        $run = Invoke-RfgSet -Seat $seat
        @($run.Recs | Where-Object { $_.Tag -eq 'GUEST_REVIEW' }).Count | Should -Be 0 -Because (Get-RfgTexts $run.Recs)
        $cards = Get-RfgCards -Recs $run.Recs -Tags @($script:rfgTag)
        $cards.Count | Should -Be 1 -Because (Get-RfgTexts $run.Recs)
        Assert-RfgSaving -Rec $cards[0] -Amount 0 -Where 'guest, no Exchange, Rooms Pro'
        $cards[0].Metadata['MailboxEvidence'] | Should -BeExactly 'ExchangeNotCollected'
        Assert-RfgRowMoney -Row $run.Row -Amount 0 -Where 'guest, no Exchange, Rooms Pro'
    }

    It '(control) the entry gates of 125 come first: a MEMBER room that holds Rooms Pro and an UNLICENSED guest room get no card from this scenario at all' {
        $member = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro') -Mailbox RoomMailbox -UserType Member
        (Invoke-RfgAlone -Seat $member).Recs.Count | Should -Be 0 -Because 'IsGuest is the first gate'
        $unlicensed = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro') -Mailbox RoomMailbox -UserType Guest
        $unlicensed.Ctx.IsLicensed = $false
        (Invoke-RfgAlone -Seat $unlicensed).Recs.Count | Should -Be 0 -Because 'IsLicensed is the second gate'
    }
}

Describe 'GUEST_ROOM_REVIEW -- the whole scenario set on a guest-typed room: the seat reads like its member-room twin plus the one card' {

    # Every stack below is a guest-typed room beside its twin: the SAME licences on a member-typed room. Row is the money both rows book (the room card of 160 is the only card that books on
    # most of these seats, 070's DUPLICATE on the Entra ID P1 and Teams Phone ones). Measured on the tree with the ruling in place; the twin's row is asserted to the same figure.
    It 'stack <Name>, in both tenant families: ONE new card, the twin''s cards untouched, no Teams Rooms licence put forward, no Tier-1 card, no row above the cost of what is not a Rooms licence' -ForEach @(
        @{ Name = 'Rooms Pro'; Skus = @('Microsoft_Teams_Rooms_Pro'); Row = 0d }
        @{ Name = 'Rooms Pro + Microsoft 365 E5'; Skus = @('Microsoft_Teams_Rooms_Pro', 'SPE_E5'); Row = 732.48d }
        @{ Name = 'Rooms Pro + Exchange Online Plan 1'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD'); Row = 42.00d }
        @{ Name = 'Rooms Pro + Microsoft 365 E3'; Skus = @('Microsoft_Teams_Rooms_Pro', 'SPE_E3'); Row = 476.04d }
        @{ Name = 'Rooms Standard + Exchange Online Plan 1'; Skus = @('MEETING_ROOM', 'EXCHANGESTANDARD'); Row = 42.00d }
        @{ Name = 'Rooms Premium (legacy, unpriced) + Microsoft 365 E3'; Skus = @('MTR_PREM', 'SPE_E3'); Row = 476.04d }
        @{ Name = 'Rooms Pro + Entra ID P1 (070 still puts a standalone P1 forward on a room)'; Skus = @('Microsoft_Teams_Rooms_Pro', 'AAD_PREMIUM'); Row = 76.92d }
        @{ Name = 'Rooms Pro + Teams Phone (070 puts it forward on a room)'; Skus = @('Microsoft_Teams_Rooms_Pro', 'MCOEV'); Row = 104.40d }
        @{ Name = 'Rooms Pro + a Dynamics 365 licence (counted, never assessed)'; Skus = @('Microsoft_Teams_Rooms_Pro', 'DYN365_ENTERPRISE_SALES'); Row = 0d }
        @{ Name = 'Rooms Basic (free) + Microsoft 365 E3'; Skus = @('Microsoft_Teams_Rooms_Basic', 'SPE_E3'); Row = 476.04d }
        @{ Name = 'Rooms Pro + Rooms Standard'; Skus = @('Microsoft_Teams_Rooms_Pro', 'MEETING_ROOM'); Row = 0d }
    ) {
        foreach ($family in @('Enterprise', 'Business')) {
            $where = "$Name / $family"
            $guestSeat = New-RfgSeat -Skus $Skus -Mailbox RoomMailbox -UserType Guest -Family $family
            $twinSeat = New-RfgSeat -Skus $Skus -Mailbox RoomMailbox -UserType Member -Family $family
            $guest = Invoke-RfgSet -Seat $guestSeat
            $twin = Invoke-RfgSet -Seat $twinSeat
            @($guest.Recs | Where-Object { $_.Tag -eq $script:rfgTag }).Count | Should -Be 1 -Because "$where : the classification card, once: $(Get-RfgTexts $guest.Recs)"
            @($twin.Recs | Where-Object { $_.Tag -eq $script:rfgTag }).Count | Should -Be 0 -Because "$where : the twin is not a guest"
            @($guest.Recs | Where-Object { $_.Tag -eq 'GUEST_REVIEW' }).Count | Should -Be 0 -Because "$where : no guest claim: $(Get-RfgTexts $guest.Recs)"
            # every other card is the twin's, card by card: tag, tier, priority, saving, confidence, stamp and the whole text
            $guestLines = (Get-RfgCardLines -Recs $guest.Recs -ExceptTags @($script:rfgTag)) -join "`n"
            $twinLines = (Get-RfgCardLines -Recs $twin.Recs) -join "`n"
            $guestLines | Should -BeExactly $twinLines -Because "$where : the guest seat reads like the twin: $(Get-RfgTexts $guest.Recs) VERSUS $(Get-RfgTexts $twin.Recs)"
            # no card puts a Teams Rooms licence forward, and none is Tier 1
            foreach ($rec in @($guest.Recs)) {
                @(@((Get-RfgFlagged $rec) -split ',') | Where-Object { $_ -and (Test-SkuIsTeamsRoomsLicense -Sku $_) }).Count | Should -Be 0 -Because "$where : $($rec.Tag) stamps $(Get-RfgFlagged $rec)"
            }
            @($guest.Recs | Where-Object { $_.Tier -eq 1 }).Count | Should -Be 0 -Because "$where : no Tier-1 card"
            # the row: the twin's money, a pinned figure, and never above the cost of the licences that are not Rooms licences
            Assert-RfgRowMoney -Row $guest.Row -Amount $Row -Where "$where guest"
            Assert-RfgRowMoney -Row $twin.Row -Amount $Row -Where "$where twin"
            [decimal]$ceiling = [decimal]$guestSeat.Ctx.AnnualCost - (Get-RfgRoomsAnnual -Skus $Skus)
            $guest.Row.$($script:rfgMoney) | Should -BeLessOrEqual $ceiling -Because "$where : AnnualCost $($guestSeat.Ctx.AnnualCost) less the Teams Rooms licences' $(Get-RfgRoomsAnnual -Skus $Skus)"
            # the row's tags are the twin's plus the new one, and the primary category is the twin's (the card at 282 never wins a primary slot a money card holds)
            $guestTags = @("$($guest.Row.'All Tags')" -split '\s*;\s*' | Where-Object { $_ -and $_ -ne $script:rfgTag })
            $twinTags = @("$($twin.Row.'All Tags')" -split '\s*;\s*' | Where-Object { $_ })
            ($guestTags -join ';') | Should -BeExactly ($twinTags -join ';') -Because "$where : tags"
            "$($guest.Row.'All Tags')" | Should -Match $script:rfgTag
            $expectedCategory = if ("$($twin.Row.'Assessment Category')" -eq 'No Findings') { $script:rfgCategory } else { "$($twin.Row.'Assessment Category')" }
            "$($guest.Row.'Assessment Category')" | Should -BeExactly $expectedCategory -Because "$where : primary category"
        }
    }
}

Describe 'GUEST_ROOM_REVIEW -- every stack of the sweep grid on a guest-typed room reads like its member-room twin plus the one card' {
    # The release audit over the whole catalogue of stacks, not the eleven above: a booked GUEST_REVIEW stood in front of some 26 later scenarios, so withdrawing it releases them on the seat, and the
    # only honest proof that none of them now books something the member-room twin does not is to ask every stack the sweep grid holds (read as data; the grid file is the sweep's, not this file's).
    # Teams Rooms Pro is added where a stack holds no Teams Rooms licence, because the gate needs one. The ceiling "no row above the cost of what is not a Rooms licence" is NOT asserted here: on three
    # grid stacks (Rooms Pro + E5 + Intune Suite, Rooms Pro + E3 + Entra ID P2 + Governance, Rooms Pro + E3 + the five Defender licences) 160's room card stamps licences a later card (232, 140) also
    # books, on the MEMBER room as well -- a double claim that exists before this ruling and is the room twin's own; what is asserted is that the guest seat books exactly what the twin books.
    It 'every grid stack with Teams Rooms Pro: the card once, every other card the twin''s, no Teams Rooms licence stamped, no Tier-1 card, the twin''s row' {
        $grid = Import-PowerShellDataFile -LiteralPath (Join-Path $script:rfgRoot 'tools\SeatSweep.Grid.psd1') -SkipLimitCheck
        $stacks = @($grid.Stacks)
        $stacks.Count | Should -BeGreaterThan 200 -Because 'non-vacuity: the grid''s stacks were read'
        $offenders = [System.Collections.Generic.List[string]]::new()
        $compared = 0
        foreach ($stack in $stacks) {
            $skus = @($stack | ForEach-Object { [string]$_ })
            if (@($skus | Where-Object { Test-SkuIsTeamsRoomsLicense -Sku $_ }).Count -eq 0) { $skus = @('Microsoft_Teams_Rooms_Pro') + $skus }
            $label = $skus -join '+'
            $guest = Invoke-RfgSet -Seat (New-RfgSeat -Skus $skus -Mailbox RoomMailbox -UserType Guest)
            $twin = Invoke-RfgSet -Seat (New-RfgSeat -Skus $skus -Mailbox RoomMailbox -UserType Member)
            $compared++
            if (@($guest.Recs | Where-Object { $_.Tag -eq $script:rfgTag }).Count -ne 1) { $offenders.Add("$label : the classification card is not there exactly once") }
            if (@($guest.Recs | Where-Object { $_.Tag -eq 'GUEST_REVIEW' }).Count -ne 0) { $offenders.Add("$label : a guest card is booked") }
            if (((Get-RfgCardLines -Recs $guest.Recs -ExceptTags @($script:rfgTag)) -join "`n") -ne ((Get-RfgCardLines -Recs $twin.Recs) -join "`n")) { $offenders.Add("$label : the cards differ from the twin's ($(@($guest.Recs | ForEach-Object { $_.Tag }) -join ',') versus $(@($twin.Recs | ForEach-Object { $_.Tag }) -join ','))") }
            foreach ($rec in @($guest.Recs)) {
                if (@(@((Get-RfgFlagged $rec) -split ',') | Where-Object { $_ -and (Test-SkuIsTeamsRoomsLicense -Sku $_) }).Count -gt 0) { $offenders.Add("$label : $($rec.Tag) stamps a Teams Rooms licence ($(Get-RfgFlagged $rec))") }
                if ($rec.Tier -eq 1) { $offenders.Add("$label : $($rec.Tag) is a Tier-1 card") }
            }
            if ([decimal]$guest.Row.$($script:rfgMoney) -ne [decimal]$twin.Row.$($script:rfgMoney)) { $offenders.Add("$label : the row books $($guest.Row.$($script:rfgMoney)) where the twin books $($twin.Row.$($script:rfgMoney))") }
        }
        $compared | Should -Be $stacks.Count
        ($offenders -join "`n") | Should -BeExactly '' -Because "every grid stack, with Teams Rooms Pro added where absent: $($offenders.Count) offender(s)"
    }
}

Describe 'GUEST_ROOM_REVIEW -- the four fixtures through the chain: scenario cards and the real row' {
    BeforeAll {
        # a: guest-typed room, Rooms Pro only. b: the same with Microsoft 365 E5. c: an ordinary licensed guest on a user mailbox holding E5 (must not move). d: a member room with Rooms Pro and E5 (must not move).
        $script:rfgFx = @{}
        foreach ($name in @('a', 'b', 'c', 'd')) { $script:rfgFx[$name] = New-RfgFixtureRun -Name $name }
    }

    It 'a (guest room, Rooms Pro): one card and nothing else; the row books nothing, is Tier 2 in its own category, with no breakdown' {
        $fx = $script:rfgFx['a']
        @($fx.Recs).Count | Should -Be 1 -Because (Get-RfgTexts $fx.Recs)
        $fx.Recs[0].Tag | Should -BeExactly $script:rfgTag
        Assert-RfgSaving -Rec $fx.Recs[0] -Amount 0 -Where 'a'
        (Get-RfgFlagged $fx.Recs[0]) | Should -BeExactly ''
        Assert-RfgRowMoney -Row $fx.Row -Amount 0 -Where 'a'
        $fx.Row.'Assessment Category' | Should -BeExactly $script:rfgCategory
        $fx.Row.'Assessment Tier' | Should -BeOfType ([int])
        $fx.Row.'Assessment Tier' | Should -Be 2
        $fx.Row.'All Tags' | Should -BeExactly $script:rfgTag
        $fx.Row.'Savings Breakdown' | Should -BeExactly ''
        (Get-PrimaryCategory -Results @($fx.Recs)) | Should -BeExactly $script:rfgCategory
    }

    It 'b (guest room, Rooms Pro + E5): the card, and 160 puts the suite forward on its own evidence -- 732.48 stamped with the suite alone, the Rooms licence in no stamp; the row is the member room''s' {
        $fx = $script:rfgFx['b']
        (@($fx.Recs | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly "$($script:rfgTag),ROOM_EQUIPMENT" -Because (Get-RfgTexts $fx.Recs)
        $room = (Get-RfgCards -Recs $fx.Recs -Tags @('ROOM_EQUIPMENT'))[0]
        Assert-RfgSaving -Rec $room -Amount 732.48d -Where 'b: 160'
        (Get-RfgFlagged $room) | Should -BeExactly 'SPE_E5'
        Assert-RfgSaving -Rec (Get-RfgCards -Recs $fx.Recs -Tags @($script:rfgTag))[0] -Amount 0 -Where 'b: the classification card'
        Assert-RfgRowMoney -Row $fx.Row -Amount 732.48d -Where 'b'
        $fx.Row.'Savings Breakdown' | Should -BeExactly 'ROOM_EQUIPMENT=732.48'
        $fx.Row.'Assessment Category' | Should -BeExactly 'Room/Equipment' -Because 'the card at Priority 282 does not win the primary category over the card that books money'
        $fx.Row.'Assessment Tier' | Should -BeOfType ([int])
        $fx.Row.'Assessment Tier' | Should -Be 2
        $fx.Row.'All Tags' | Should -BeExactly "$($script:rfgTag); ROOM_EQUIPMENT"
        (Get-PrimaryCategory -Results @($fx.Recs)) | Should -BeExactly 'Room/Equipment'
        # the same seat as a member room (fixture d): the room card is the same card, byte for byte
        ((Get-RfgCardLines -Recs $fx.Recs -ExceptTags @($script:rfgTag)) -join "`n") | Should -BeExactly ((Get-RfgCardLines -Recs $script:rfgFx['d'].Recs) -join "`n")
    }

    It 'c (an ordinary licensed guest on a user mailbox, E5) is byte for byte what master wrote: every card and the row (control)' {
        $fx = $script:rfgFx['c']
        (@($fx.Recs | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly 'TEAMS_UNBUNDLING,GUEST_REVIEW' -Because (Get-RfgTexts $fx.Recs)
        $teams = (Get-RfgCards -Recs $fx.Recs -Tags @('TEAMS_UNBUNDLING'))[0]
        $guestCard = (Get-RfgCards -Recs $fx.Recs -Tags @('GUEST_REVIEW'))[0]
        Assert-RfgSaving -Rec $teams -Amount 93.48d -Where 'c: 090'
        Assert-RfgSaving -Rec $guestCard -Amount 597.00d -Where 'c: 125'
        $teams.Tier | Should -Be 2
        $guestCard.Tier | Should -Be 2
        $teams.Confidence | Should -BeExactly 'Medium'
        $guestCard.Confidence | Should -BeExactly 'Review'
        (Get-RfgFlagged $teams) | Should -BeExactly 'SPE_E5'
        (Get-RfgFlagged $guestCard) | Should -BeExactly ''
        (Get-RfgTextHash $teams.Text) | Should -BeExactly '0AD50BBCFBC9AA2B7E277039EC5FE83513324BD77C20C38B45855CF59F7ECBAD'
        (Get-RfgTextHash $guestCard.Text) | Should -BeExactly 'C7F226ECF3780643DE82BC8E6638586524B486A877DC01ECEF45D6BECDFA7EFC'
        Assert-RfgRowMoney -Row $fx.Row -Amount 690.48d -Where 'c'
        $fx.Row.'Savings Breakdown' | Should -BeExactly 'TEAMS_UNBUNDLING=93.48;GUEST_REVIEW=597.00'
        $fx.Row.'Assessment Category' | Should -BeExactly 'Teams Unbundling'
        $fx.Row.'Assessment Tier' | Should -Be 2
        $fx.Row.'All Tags' | Should -BeExactly 'TEAMS_UNBUNDLING; GUEST_REVIEW'
    }

    It 'd (a member room, Rooms Pro + E5) is unchanged: the room card alone, 732.48 (control)' {
        $fx = $script:rfgFx['d']
        (@($fx.Recs | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly 'ROOM_EQUIPMENT' -Because (Get-RfgTexts $fx.Recs)
        Assert-RfgSaving -Rec $fx.Recs[0] -Amount 732.48d -Where 'd: 160'
        (Get-RfgFlagged $fx.Recs[0]) | Should -BeExactly 'SPE_E5'
        (Get-RfgTextHash $fx.Recs[0].Text) | Should -BeExactly '749276FA36CC8627FCD31AD5EDAC163C425D76F2F72241FC9349F58F2D1295AD'
        Assert-RfgRowMoney -Row $fx.Row -Amount 732.48d -Where 'd'
        $fx.Row.'Savings Breakdown' | Should -BeExactly 'ROOM_EQUIPMENT=732.48'
        $fx.Row.'Assessment Category' | Should -BeExactly 'Room/Equipment'
        $fx.Row.'All Tags' | Should -BeExactly 'ROOM_EQUIPMENT'
    }
}

Describe 'GUEST_ROOM_REVIEW -- the executive partition: the guest display row counts the ordinary guest, never the guest-typed room' {
    BeforeAll {
        $script:rfgExecFx = @{}
        foreach ($name in @('a', 'b', 'c', 'd')) { $script:rfgExecFx[$name] = New-RfgFixtureRun -Name $name }
        # Typed rows, as the orchestrator hands them to Build-ExecutiveSummary.
        function script:Get-RfgSummary {
            param([string[]]$Names)
            return , @(Build-ExecutiveSummary -UserRows @($Names | ForEach-Object { $script:rfgExecFx[$_].Row }) -SkuInventoryData @{})
        }
    }

    It 'all four accounts: the guest row at Tier 1 counts c alone and books nothing of its own, no guest row sits at Tier 2, and the room row counts b and d' {
        $sum = Get-RfgSummary -Names @('a', 'b', 'c', 'd')
        $guestT1 = Get-RfgExecRows -Sum $sum -Tier 'Tier 1' -CategoryLike 'Guest Users with Paid Licenses'
        $guestT1.Count | Should -Be 1
        $guestT1[0].Users | Should -Be 1 -Because 'c carries GUEST_REVIEW; a and b carry GUEST_ROOM_REVIEW, a different finding'
        (Get-RfgExecAmount $guestT1[0]) | Should -BeNullOrEmpty -Because 'c''s money is booked on its Teams Unbundling row'
        (Get-RfgExecRows -Sum $sum -Tier 'Tier 2' -CategoryLike 'Guest Users with Paid Licenses').Count | Should -Be 0 -Because 'the Tier-2 guest account of master (b, 1,148.88) is gone'
        $room = Get-RfgExecRows -Sum $sum -Tier 'Tier 2' -CategoryLike 'Room/Equipment'
        $room.Count | Should -Be 1
        $room[0].Users | Should -Be 2
        (Get-RfgExecAmount $room[0]) | Should -BeOfType ([decimal])
        (Get-RfgExecAmount $room[0]) | Should -Be 1464.96d -Because 'b and d: 732.48 each'
        (Get-RfgExecAmount (Get-RfgExecRows -Sum $sum -Tier 'Tier 1' -CategoryLike 'TIER 1 SUBTOTAL')[0]) | Should -Be 0d
        (Get-RfgExecAmount (Get-RfgExecRows -Sum $sum -Tier 'Tier 2' -CategoryLike 'TIER 2 SUBTOTAL')[0]) | Should -Be 2155.44d -Because '1,464.96 for the two room cards + 690.48 for c'
        (Get-RfgExecAmount (Get-RfgExecRows -Sum $sum -Tier 'Overview' -CategoryLike 'Estimated Optimization Potential')[0]) | Should -Be 2155.44d
    }

    It 'a alone books nothing anywhere: no guest count, no subtotal, no potential' {
        $sum = Get-RfgSummary -Names @('a')
        (Get-RfgExecRows -Sum $sum -Tier 'Tier 1' -CategoryLike 'Guest Users with Paid Licenses')[0].Users | Should -Be 0
        (Get-RfgExecRows -Sum $sum -Tier 'Tier 2' -CategoryLike 'Guest Users with Paid Licenses').Count | Should -Be 0
        (Get-RfgExecAmount (Get-RfgExecRows -Sum $sum -Tier 'Tier 1' -CategoryLike 'TIER 1 SUBTOTAL')[0]) | Should -Be 0d
        (Get-RfgExecAmount (Get-RfgExecRows -Sum $sum -Tier 'Tier 2' -CategoryLike 'TIER 2 SUBTOTAL')[0]) | Should -Be 0d
        (Get-RfgExecAmount (Get-RfgExecRows -Sum $sum -Tier 'Overview' -CategoryLike 'Estimated Optimization Potential')[0]) | Should -Be 0d
    }

    It 'b alone is a room account: the room row books 732.48 and no guest row counts it' {
        $sum = Get-RfgSummary -Names @('b')
        (Get-RfgExecRows -Sum $sum -Tier 'Tier 1' -CategoryLike 'Guest Users with Paid Licenses')[0].Users | Should -Be 0
        (Get-RfgExecRows -Sum $sum -Tier 'Tier 2' -CategoryLike 'Guest Users with Paid Licenses').Count | Should -Be 0
        $room = Get-RfgExecRows -Sum $sum -Tier 'Tier 2' -CategoryLike 'Room/Equipment'
        $room[0].Users | Should -Be 1
        (Get-RfgExecAmount $room[0]) | Should -Be 732.48d
        (Get-RfgExecAmount (Get-RfgExecRows -Sum $sum -Tier 'Tier 2' -CategoryLike 'TIER 2 SUBTOTAL')[0]) | Should -Be 732.48d
    }

    It 'c alone and d alone are what they were: c counts on the guest row at Tier 1 and books 690.48 on Tier 2; d is the room row (control)' {
        $sumC = Get-RfgSummary -Names @('c')
        (Get-RfgExecRows -Sum $sumC -Tier 'Tier 1' -CategoryLike 'Guest Users with Paid Licenses')[0].Users | Should -Be 1
        (Get-RfgExecAmount (Get-RfgExecRows -Sum $sumC -Tier 'Tier 2' -CategoryLike 'TIER 2 SUBTOTAL')[0]) | Should -Be 690.48d
        $sumD = Get-RfgSummary -Names @('d')
        (Get-RfgExecRows -Sum $sumD -Tier 'Tier 1' -CategoryLike 'Guest Users with Paid Licenses')[0].Users | Should -Be 0
        (Get-RfgExecAmount (Get-RfgExecRows -Sum $sumD -Tier 'Tier 2' -CategoryLike 'Room/Equipment')[0]) | Should -Be 732.48d
    }
}

Describe 'GUEST_ROOM_REVIEW -- the proposal: the guest-typed room is in no savings package and gains the plan nothing' {
    BeforeAll {
        $script:rfgPlanFx = @{}
        foreach ($name in @('a', 'b', 'c', 'd')) { $script:rfgPlanFx[$name] = New-RfgFixtureRun -Name $name }
        $script:rfgPlanConfig = @{ HourlyRateEUR = [decimal]125 }
        function script:Get-RfgPlan {
            param([string[]]$Names)
            $rows = ConvertTo-RfgCsvRows -Rows @($Names | ForEach-Object { $script:rfgPlanFx[$_].Row })
            return Build-RemediationPlan -UserRows $rows -ActionData $script:rfgActions -Config $script:rfgPlanConfig
        }
        $script:rfgGuestAction = 'Reclaim guest-account licenses'
        $script:rfgRoomAction = 'Right-size resource-account licensing'
        $script:rfgTeamsAction = 'Swap to Teams-free suite (EEA)'
    }

    It '(control) the action names this file reads packages by are the shipped ones, and the new tag maps to no action at all (a zero-saving unmapped tag joins no package)' {
        $script:rfgActions.Actions['GUEST_REVIEW'].Action | Should -BeExactly $script:rfgGuestAction -Because 'else "not in the guest package" below is vacuous'
        $script:rfgActions.Actions['ROOM_EQUIPMENT'].Action | Should -BeExactly $script:rfgRoomAction
        $script:rfgActions.Actions['TEAMS_UNBUNDLING'].Action | Should -BeExactly $script:rfgTeamsAction
        $script:rfgActions.Actions.ContainsKey($script:rfgTag) | Should -BeFalse -Because 'a mapped tag would file the zero-saving row under its action'
    }

    It 'a (guest room, Rooms Pro): no package, no user, nothing unplanned, a total of 0' {
        $plan = Get-RfgPlan -Names @('a')
        (Get-RfgPackages -Plan $plan).Count | Should -Be 0 -Because 'the account is in no savings package'
        $plan.Totals.SavingsEUR | Should -BeOfType ([decimal])
        $plan.Totals.SavingsEUR | Should -Be 0d
        $plan.Totals.UserCount | Should -Be 0
        @($plan.Unplanned).Count | Should -Be 0
    }

    It 'b (guest room, Rooms Pro + E5): the account sits in the room package with 732.48 and NOT in the guest package' {
        $plan = Get-RfgPlan -Names @('b')
        $packages = Get-RfgPackages -Plan $plan
        @($packages | Where-Object { $_.Action -eq $script:rfgGuestAction }).Count | Should -Be 0 -Because 'a guest-typed room is not a guest reclaim'
        $room = @($packages | Where-Object { $_.Action -eq $script:rfgRoomAction })
        $room.Count | Should -Be 1
        ((Get-RfgPackageUpns $room[0]) -join ',') | Should -BeExactly 'b@contoso.com'
        [decimal]$room[0].SavingsEUR | Should -Be 732.48d
        $plan.Totals.SavingsEUR | Should -BeOfType ([decimal])
        $plan.Totals.SavingsEUR | Should -Be 732.48d
        @($plan.Unplanned).Count | Should -Be 0
    }

    It 'c and d are what they were: c in the Teams-free swap package with 690.48, d in the room package with 732.48 (control)' {
        $planC = Get-RfgPlan -Names @('c')
        $packagesC = Get-RfgPackages -Plan $planC
        @($packagesC | Where-Object { $_.Action -eq $script:rfgTeamsAction }).Count | Should -Be 1
        [decimal]@($packagesC | Where-Object { $_.Action -eq $script:rfgTeamsAction })[0].SavingsEUR | Should -Be 690.48d
        $planC.Totals.SavingsEUR | Should -Be 690.48d
        $planD = Get-RfgPlan -Names @('d')
        $roomD = @(Get-RfgPackages -Plan $planD | Where-Object { $_.Action -eq $script:rfgRoomAction })
        $roomD.Count | Should -Be 1
        [decimal]$roomD[0].SavingsEUR | Should -Be 732.48d
        ((Get-RfgPackageUpns $roomD[0]) -join ',') | Should -BeExactly 'd@contoso.com'
    }

    It 'all four together: no guest package, a in no package, the room package holds b and d, and the plan total is the executive summary''s headline' {
        $plan = Get-RfgPlan -Names @('a', 'b', 'c', 'd')
        $packages = Get-RfgPackages -Plan $plan
        @($packages | Where-Object { $_.Action -eq $script:rfgGuestAction }).Count | Should -Be 0
        @($packages | Where-Object { (Get-RfgPackageUpns $_) -contains 'a@contoso.com' }).Count | Should -Be 0 -Because 'a is in no package'
        $room = @($packages | Where-Object { $_.Action -eq $script:rfgRoomAction })
        $room.Count | Should -Be 1
        (((Get-RfgPackageUpns $room[0]) | Sort-Object) -join ',') | Should -BeExactly 'b@contoso.com,d@contoso.com'
        [decimal]$room[0].SavingsEUR | Should -Be 1464.96d
        $plan.Totals.SavingsEUR | Should -Be 2155.44d
        $plan.Totals.UserCount | Should -Be 3
        @($plan.Unplanned).Count | Should -Be 0
        $sum = Build-ExecutiveSummary -UserRows @('a', 'b', 'c', 'd' | ForEach-Object { $script:rfgPlanFx[$_].Row }) -SkuInventoryData @{}
        (Get-RfgExecAmount (Get-RfgExecRows -Sum $sum -Tier 'Overview' -CategoryLike 'Estimated Optimization Potential')[0]) | Should -Be $plan.Totals.SavingsEUR -Because 'the headline and the proposal agree'
    }
}

Describe 'GUEST_ROOM_REVIEW -- the heatmap: its own tile with its own guide, and not the guest tile' {
    BeforeAll {
        $script:rfgHeatFx = @{}
        foreach ($name in @('a', 'b', 'c', 'd', 'e')) { $script:rfgHeatFx[$name] = New-RfgFixtureRun -Name $name }
        $heatDir = Join-Path $TestDrive 'heat'
        New-Item -ItemType Directory -Path $heatDir -Force | Out-Null
        $oldCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
            @('a', 'b', 'c', 'd', 'e' | ForEach-Object { $script:rfgHeatFx[$_].Row }) | Export-Csv -Path (Join-Path $heatDir 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $oldCulture }
        & (Join-Path $script:rfgRoot 'postprocess\M365-Heatmap.ps1') -OutputFolder $heatDir *> $null
        $htmlFile = Get-ChildItem $heatDir -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1
        if (-not $htmlFile) { throw 'the heatmap produced no HTML file' }
        $script:rfgHtml = Get-Content $htmlFile.FullName -Raw
        $tilesMatch = [regex]::Match($script:rfgHtml, 'const TILES\s*=\s*(\[.*?\]);')
        if (-not $tilesMatch.Success) { throw 'no TILES array in the heatmap' }
        $script:rfgTiles = @($tilesMatch.Groups[1].Value | ConvertFrom-Json)
        # The cards of an untyped guest through the REAL dashboard chain (2026-11-22): the page's own formatRec, lifted out of the emitted HTML and run in node, on the REAL card of each path, as the card
        # alone (Rooms Pro alone) and with the sentence about other licences (beside Plan 1). The splitter is the page's, not a copy of it.
        $script:rfgRendered = @{}
        # Top-level variables are discovery-phase only in Pester 5, so the run phase asks again.
        if ([bool](Get-Command node -ErrorAction SilentlyContinue)) {
            $jsBlock = {
                param([string]$Start, [string]$End)
                $from = $script:rfgHtml.IndexOf($Start, [StringComparison]::Ordinal)
                if ($from -lt 0) { throw "the emitted heatmap did not contain: $Start" }
                $to = $script:rfgHtml.IndexOf($End, $from, [StringComparison]::Ordinal)
                if ($to -lt $from) { throw "the emitted heatmap did not contain, after '$Start': $End" }
                return $script:rfgHtml.Substring($from, $to - $from)
            }
            $jobs = [System.Collections.Generic.List[object]]::new()
            foreach ($evidence in @('ExchangeNotCollected', 'NoMailboxObject', 'AbsentFromCompletedSweep', 'OnPremisesMailUser')) {
                foreach ($shape in @(@{ Key = 'alone'; Skus = @('Microsoft_Teams_Rooms_Pro') }, @{ Key = 'beside'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') })) {
                    $cards = @((Invoke-RfgAlone -Seat (New-RfgSeat -Skus $shape.Skus -Evidence $evidence)).Recs | Where-Object { $_.Tag -eq $script:rfgTag })
                    if ($cards.Count -ne 1) { throw "no classification card for $evidence / $($shape.Key)" }
                    $jobs.Add([ordered]@{ name = "$evidence|$($shape.Key)"; text = [string]$cards[0].Text; tags = @($script:rfgTag); category = $script:rfgCategory })
                }
            }
            # the review card where an earlier sign-in card books the Rooms licence (2026-11-22), from the whole scenario set, and the guest card of a Conditional Access seat (the lane sentence)
            foreach ($shape in @(@{ Key = 'claimedAlone'; Skus = @('Microsoft_Teams_Rooms_Pro') }, @{ Key = 'claimedBeside'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') })) {
                $cards = @((Invoke-RfgSet -Seat (New-RfgSeat -Skus $shape.Skus -Evidence NoMailboxObject -NeverSignedIn -Pstn)).Recs | Where-Object { $_.Tag -eq $script:rfgTag })
                if ($cards.Count -ne 1) { throw "no classification card for NoMailboxObject / $($shape.Key)" }
                $jobs.Add([ordered]@{ name = "NoMailboxObject|$($shape.Key)"; text = [string]$cards[0].Text; tags = @($script:rfgTag); category = $script:rfgCategory })
            }
            $laneCards = @((Invoke-RfgSet -Seat (New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Evidence NoMailboxObject -CaScope)).Recs | Where-Object { $_.Tag -eq 'GUEST_REVIEW' })
            if ($laneCards.Count -ne 1) { throw 'no guest card on the lane seat' }
            $jobs.Add([ordered]@{ name = 'lane|guest'; text = [string]$laneCards[0].Text; tags = @('GUEST_REVIEW'); category = 'Guest Account Review' })
            $inputPath = Join-Path $TestDrive 'untyped-cards.json'
            $outputPath = Join-Path $TestDrive 'untyped-rendered.json'
            [System.IO.File]::WriteAllText($inputPath, ($jobs | ConvertTo-Json -Depth 5 -AsArray), [System.Text.UTF8Encoding]::new($false))
            $js = @(
                & $jsBlock 'const TAG_DISPLAY_LABELS =' 'const TAG_ROUTE_MAP ='
                & $jsBlock 'const TAG_LABEL_STYLE_MAP =' 'function showTab('
                & $jsBlock 'function escHtml(s)' '// ---- Universal sortable'
                & $jsBlock 'function cleanBody(s)' 'function renderSubAlerts('
                & $jsBlock 'function extractAmount(body)' 'const REC_LABEL_COLORS'
                & $jsBlock 'function styleNotes(html)' '// TAG_DISPLAY_LABELS is declared'
                & $jsBlock 'function getTagLabelStyle(tag)' '// Render a segment body'
                & $jsBlock 'function formatRecBody(body)' 'function formatRec(raw, tags, category)'
                & $jsBlock 'function formatRec(raw, tags, category)' 'function renderDashboard('
                "const fs = require('fs');"
                "const jobs = JSON.parse(fs.readFileSync($($inputPath | ConvertTo-Json -Compress), 'utf8'));"
                'const out = {};'
                'for (const j of jobs) { out[j.name] = formatRec(j.text, j.tags, j.category); }'
                "fs.writeFileSync($($outputPath | ConvertTo-Json -Compress), JSON.stringify(out), 'utf8');"
            ) -join "`n"
            $scriptPath = Join-Path $TestDrive 'untyped-render.js'
            [System.IO.File]::WriteAllText($scriptPath, $js, [System.Text.UTF8Encoding]::new($false))
            $nodeOutput = (& node $scriptPath 2>&1 | Out-String)
            if ($LASTEXITCODE -ne 0) { throw "formatRec failed in node: $nodeOutput" }
            $renderedCards = [System.IO.File]::ReadAllText($outputPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            foreach ($card in $renderedCards.PSObject.Properties) { $script:rfgRendered[$card.Name] = [string]$card.Value }
            $script:rfgRenderedTexts = @{}
            foreach ($job in $jobs) { $script:rfgRenderedTexts[$job.name] = $job.text }
        }
    }

    It 'the card of an untyped guest renders through the page''s own splitter as whole bullets (<Evidence>, <Shape>): five bullets, six beside another paid licence, none over 40 words, none pronoun-led, no chip, the owner''s instruction a bullet of its own' -Skip:(-not $script:rfgHasNode) -ForEach @(
        @{ Evidence = 'ExchangeNotCollected'; Shape = 'alone'; BulletCount = 5 }
        @{ Evidence = 'ExchangeNotCollected'; Shape = 'beside'; BulletCount = 6 }
        @{ Evidence = 'NoMailboxObject'; Shape = 'alone'; BulletCount = 5 }
        @{ Evidence = 'NoMailboxObject'; Shape = 'beside'; BulletCount = 6 }
        @{ Evidence = 'AbsentFromCompletedSweep'; Shape = 'alone'; BulletCount = 5 }
        @{ Evidence = 'AbsentFromCompletedSweep'; Shape = 'beside'; BulletCount = 6 }
        @{ Evidence = 'OnPremisesMailUser'; Shape = 'alone'; BulletCount = 5 }
        @{ Evidence = 'OnPremisesMailUser'; Shape = 'beside'; BulletCount = 6 }
        @{ Evidence = 'NoMailboxObject'; Shape = 'claimedAlone'; BulletCount = 5 }
        @{ Evidence = 'NoMailboxObject'; Shape = 'claimedBeside'; BulletCount = 6 }
    ) {
        $html = $script:rfgRendered["$Evidence|$Shape"]
        $html | Should -Not -BeNullOrEmpty -Because 'the card rendered'
        $bullets = @([regex]::Matches($html, '<li style="margin-bottom:4px;line-height:1.5">(?<text>.*?)</li>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
        $bullets.Count | Should -Be $BulletCount -Because "$Evidence / $Shape : $($bullets -join ' | ')"
        foreach ($bullet in $bullets) {
            $bullet | Should -MatchExactly '^[A-Z0-9]' -Because "a bullet opens on a capital: $bullet"
            $bullet | Should -Match '[.!?]$' -Because "a bullet is a whole sentence: $bullet"
            @($bullet -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "rendered bullet over 40 words: $bullet"
        }
        foreach ($bullet in @($bullets | Select-Object -Skip 1)) { $bullet | Should -Not -Match '^(It|Its|They|Their|This|That|These|Those)\b' -Because "a pronoun subject must not become its own bullet: $bullet" }
        $bullets | Should -Contain 'Confirm whether this account serves a Teams Rooms device before reclaiming its Rooms license.'
        @([regex]::Matches($html, 'font-weight:600;padding:2px 8px;border-radius:3px">(?<text>[^<]*)</div>')).Count | Should -Be 0 -Because 'no figure, so no euro chip'
        # the bullets are the card's sentences, in order: the page's splitter and the card's own text agree
        ($bullets -join ' ') | Should -BeExactly $script:rfgRenderedTexts["$Evidence|$Shape"]
    }

    It 'the lane sentence of the guest card renders as a bullet of its own through the page''s own splitter: whole, within 40 words, not pronoun-led and with no amount opener' -Skip:(-not $script:rfgHasNode) {
        $html = $script:rfgRendered['lane|guest']
        $html | Should -Not -BeNullOrEmpty -Because 'the card rendered'
        $bullets = @([regex]::Matches($html, '<li style="margin-bottom:4px;line-height:1.5">(?<text>.*?)</li>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
        $bullets | Should -Contain $script:rfgLaneNew -Because ($bullets -join ' | ')
        @($script:rfgLaneNew -split '\s+').Count | Should -BeLessOrEqual 40
        $script:rfgLaneNew | Should -Not -Match '^(This|It|Its|That|They|These|Those)\b'
        $script:rfgLaneNew | Should -Not -Match '^(\p{Sc}|[0-9])'
        $script:rfgLaneNew | Should -Match '^[\x20-\x7E]+$' -Because 'ASCII only'
    }

    It 'the category auto-tiles under its own name and subtitle: the guest-typed room that wins its category (a), the one that carries the tag under another category (b) and the guest whose mailbox type was not established (e)' {
        $tile = @($script:rfgTiles | Where-Object { $_.label -eq $script:rfgCategory })
        $tile.Count | Should -Be 1 -Because (($script:rfgTiles | ForEach-Object { $_.label }) -join ' | ')
        $tile[0].users | Should -Be 3 -Because 'a primary, b a carrier of the tag, e a primary'
        [decimal]$tile[0].savings | Should -Be 0 -Because 'the card books nothing; b''s money is the room tile''s'
        $tile[0].tier | Should -Be 2
        $tile[0].desc | Should -BeExactly 'Guest with a Teams Rooms license, type to confirm' -Because 'the subtitle the heatmap''s auto-tile table carries, not the fallback; it speaks of the licence and the open account type, which fits both the room and the untyped guest'
        (@($tile[0].tags) -join ',') | Should -BeExactly $script:rfgTag
    }

    It 'the guest tile counts the ordinary guest (c) alone and is not split by a Tier-2 guest-typed room: its category key is anchored to Guest Account Review' {
        $tile = @($script:rfgTiles | Where-Object { $_.label -like 'Guest w/ Paid Licenses*' })
        $tile.Count | Should -Be 1 -Because (($tile | ForEach-Object { $_.label }) -join ' | ')
        $tile[0].label | Should -BeExactly 'Guest w/ Paid Licenses'
        $tile[0].users | Should -Be 1 -Because 'only c carries the guest finding'
        $tile[0].key | Should -BeExactly '^guest.account.review$'
        ('Guest Account Review' -match $tile[0].key) | Should -BeTrue -Because 'the category it exists for still matches'
        ($script:rfgCategory -match $tile[0].key) | Should -BeFalse -Because 'the classification card is not a guest holding a paid license to reclaim'
    }

    It 'the room tile counts b and d and carries 1,465 whole euros (732.48 twice); the Assessment Guide has the new category''s entry and badge colour' {
        $tile = @($script:rfgTiles | Where-Object { $_.label -eq 'Room/Equipment' })
        $tile.Count | Should -Be 1
        $tile[0].users | Should -Be 2
        [decimal]$tile[0].savings | Should -Be 1465
        $script:rfgHtml.Contains("'Guest Room Classification Review':'The account is a guest in the directory and holds a Teams Rooms license, and either its mailbox is a room or equipment mailbox or the audit did not establish its mailbox type " +
            "(Exchange Online data was not collected, no mailbox was found for the account, the mailbox results left it out, or it is listed only as a mail user that is not hosted in Exchange Online). " +
            'A Teams Rooms license belongs to a meeting-room device, so guest status alone is not treated as a reason to release it: the Teams Rooms license is kept out of the guest assessment, which counts no saving for it. ') | Should -BeTrue -Because 'the guide names both cases and the four reasons, and says the GUEST assessment counts no saving (an earlier sign-in card may book the licence)'
        $script:rfgGuideEntry = [regex]::Match($script:rfgHtml, "'Guest Room Classification Review':'(?<entry>[^']*)'").Groups['entry'].Value
        $script:rfgGuideEntry | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the entry was found'
        $script:rfgGuideEntry | Should -Not -Match 'no saving is counted for it' -Because 'the unconditional claim is false where a sign-in card books the licence'
        $script:rfgHtml.Contains("On a room or equipment mailbox any other paid license is assessed with the room accounts, on its own evidence; where the mailbox type was not established it is assessed as it would be on any guest account.',") | Should -BeTrue -Because 'and says how the other licences are assessed in each case'
        $script:rfgHtml.Contains("'guest room classification': '#5b89b6'") | Should -BeTrue -Because 'the category''s badge colour is the review colour, not the guest family''s removal colour'
    }
}

Describe 'GUEST_ROOM_REVIEW -- the new tag in every table that names tags' {
    BeforeAll { $script:rfgDisplay = Get-LoaTagDisplay }

    It 'has a display name, a colour, a route and a category, and the route is info: a Savings-0 classification card is never partition money' {
        $script:rfgDisplay.DisplayMap[$script:rfgTag] | Should -BeExactly $script:rfgCategory
        $script:rfgDisplay.ColorAssignment[$script:rfgTag] | Should -BeExactly 'gold'
        $script:rfgDisplay.StyleMap.ContainsKey($script:rfgTag) | Should -BeTrue
        $script:rfgDisplay.RouteMap[$script:rfgTag] | Should -BeExactly 'info'
        (@($script:rfgDisplay.CategoryMap[$script:rfgTag]) -join ',') | Should -BeExactly $script:rfgCategory
    }

    It 'the guest tag keeps its meaning: its own name, route and category (control)' {
        $script:rfgDisplay.DisplayMap['GUEST_REVIEW'] | Should -BeExactly 'Guest User'
        $script:rfgDisplay.RouteMap['GUEST_REVIEW'] | Should -BeExactly 'savings'
        (@($script:rfgDisplay.CategoryMap['GUEST_REVIEW']) -join ',') | Should -BeExactly 'Guest Account Review'
    }

    It 'resolves the winning tag of a row from its own category, so the card at Priority 282 is neither mistaken for the primary beside a money card nor lost when it is alone' {
        (Get-LoaPrimaryTag -AllTags "$($script:rfgTag); ROOM_EQUIPMENT" -Category 'Room/Equipment') | Should -BeExactly 'ROOM_EQUIPMENT'
        (Get-LoaPrimaryTag -AllTags $script:rfgTag -Category $script:rfgCategory) | Should -BeExactly $script:rfgTag
        (Get-LoaPrimaryTag -AllTags "$($script:rfgTag); ROOM_EQUIPMENT" -Category $script:rfgCategory) | Should -BeExactly $script:rfgTag
        # the case only the category map can decide: the tag is not first in 'All Tags' (a rec-level Priority parks it above a later file's tag), and the order proxy would name the other one
        (Get-LoaPrimaryTag -AllTags "ROOM_EQUIPMENT; $($script:rfgTag)" -Category $script:rfgCategory) | Should -BeExactly $script:rfgTag -Because 'the category map says which tag the row''s category belongs to'
    }
}

Describe 'GUEST_ROOM_REVIEW -- a guest whose mailbox type the audit did not establish and who holds a Teams Rooms licence: ONE classification card on each of the four paths, the Rooms licence in no claim (owner rulings 2026-11-22)' {
    # THE RULING. The decision turns on whether the audit established the mailbox type. A completed Exchange sweep does not establish the type of an account it left out, and an Exchange Online mail user
    # establishes only the recipient type visible in the cloud while the on-premises mailbox type stays unknown. So a guest that holds a Teams Rooms licence and whose mailbox type is blank takes the one card
    # of the room gate -- GUEST_ROOM_REVIEW, Savings 0, Tier 2, Review, Priority 282 -- with the owner's one instruction, and its other licences are assessed as the same account without the Rooms licence.
    # THE FOUR PATHS (Metadata.MailboxEvidence), built by New-RfgSeat -Evidence through the real Build-UserContext: ExchangeNotCollected (-SkipEXO), NoMailboxObject (a loaded run, a guest mail user, no mailbox report),
    # AbsentFromCompletedSweep (a loaded run whose mailbox sweep returned a colleague's mailbox and not this one, while a Graph mailbox report shows one), OnPremisesMailUser (a loaded run, the recipient is a mail user).
    # The baseline of this Describe is fc94d87, the commit before the 2026-11-22 rulings. Every test of it fails there (the card did not exist and the Rooms licence was in the guest claim) except the (control) tests,
    # which keep what must stay, and the fixture checks 'the seat is what the path says', which read only the seat that New-RfgSeat builds. The twin of a seat is the same seat without the Rooms licence, on the same path.

    It 'the seat is what the path says (<Evidence>): the type blank, the account no room, and the fields the card reads are the ones Build-UserContext derives from the inventory of that path' -ForEach @(
        @{ Evidence = 'ExchangeNotCollected'; Connected = $false; Populated = $false; Location = '' }
        @{ Evidence = 'NoMailboxObject'; Connected = $true; Populated = $true; Location = 'None' }
        @{ Evidence = 'AbsentFromCompletedSweep'; Connected = $true; Populated = $true; Location = 'Cloud' }
        @{ Evidence = 'OnPremisesMailUser'; Connected = $true; Populated = $true; Location = 'OnPremises' }
    ) {
        $seat = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro') -Evidence $Evidence
        $seat.Ctx.MailboxType | Should -BeExactly ''
        $seat.Ctx.IsRoomOrEquipment | Should -BeFalse
        $seat.Ctx.IsGuest | Should -BeTrue
        $seat.Tenant.ExoConnected | Should -Be $Connected
        $seat.Tenant.ExoDataPopulated | Should -Be $Populated
        if ($Location) { $seat.Ctx.MailboxLocation | Should -BeExactly $Location -Because 'the location Build-UserContext derives from the sweeps and the Graph mailbox reports' }
    }

    It 'Rooms Pro alone (<Evidence>): ONE card -- Savings 0, Tier 2, Review, Priority 282, no stamp, the owner''s text -- no guest card, and the row books nothing although the account costs 416.40' -ForEach @(
        @{ Evidence = 'ExchangeNotCollected'; DataAdvisory = 1 }
        @{ Evidence = 'NoMailboxObject'; DataAdvisory = 0 }
        @{ Evidence = 'AbsentFromCompletedSweep'; DataAdvisory = 1 }
        @{ Evidence = 'OnPremisesMailUser'; DataAdvisory = 0 }
    ) {
        $seat = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro') -Evidence $Evidence
        $run = Invoke-RfgSet -Seat $seat
        [decimal]$seat.Ctx.AnnualCost | Should -Be 416.40d -Because 'non-vacuity: this is what a Tier-1 re-inflation of a zero guest card would book'
        # Audit finding 24 (owner decision 5, 2026-12-03: the same data checks whatever the account state): where a mailbox with measured data may be in Exchange Online
        # and no held license carries a mailbox plan, scenario 155 adds its EUR 0 advisory beside the classification card. It claims nothing and never names the row.
        $dataAdvisories = @($run.Recs | Where-Object { $_.Tag -eq 'WORKLOAD_DATA_RISK' })
        $dataAdvisories.Count | Should -Be $DataAdvisory -Because "Rooms Pro alone / $Evidence : $(Get-RfgTexts $run.Recs)"
        foreach ($advisory in $dataAdvisories) {
            $advisory.Tier | Should -Be 2
            $advisory.Savings | Should -Be ([decimal]0)
            $advisory.Text | Should -Match 'The mailbox type was not established, so verify that it is a user mailbox before assigning a license\.'
        }
        $classification = @($run.Recs | Where-Object { $_.Tag -ne 'WORKLOAD_DATA_RISK' })
        $classification.Count | Should -Be 1 -Because "Rooms Pro alone / $Evidence : $(Get-RfgTexts $run.Recs)"
        $card = $classification[0]
        $card.Tag | Should -BeExactly $script:rfgTag
        $card.Category | Should -BeExactly $script:rfgCategory
        Assert-RfgSaving -Rec $card -Amount 0 -Where "Rooms Pro alone / $Evidence"
        $card.Tier | Should -BeOfType ([int])
        $card.Tier | Should -Be 2 -Because 'a Tier-1 card at Savings 0 would be re-inflated to the whole AnnualCost by Build-UserRow'
        $card.Confidence | Should -BeExactly 'Review'
        $card.Priority | Should -BeOfType ([int])
        $card.Priority | Should -Be 282
        $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'the card claims no licence'
        $card.Metadata['MailboxEvidence'] | Should -BeExactly $Evidence
        $card.Text | Should -BeExactly (Get-RfgUnreadExpectedText -Evidence $Evidence -Names $script:rfgProName)
        @($run.Recs | Where-Object { $_.Tag -eq 'GUEST_REVIEW' }).Count | Should -Be 0 -Because 'no guest claim at all'
        Assert-RfgRowMoney -Row $run.Row -Amount 0 -Where "Rooms Pro alone / $Evidence"
        $run.Row.'Savings Breakdown' | Should -BeExactly ''
        $run.Row.'Assessment Tier' | Should -BeOfType ([int])
        $run.Row.'Assessment Tier' | Should -Be 2
        $run.Row.'Assessment Category' | Should -BeExactly $script:rfgCategory
        $run.Row.'All Tags' | Should -BeExactly $(if ($DataAdvisory) { "$($script:rfgTag); WORKLOAD_DATA_RISK" } else { $script:rfgTag })
        # the proposal: the account is in no package and adds nothing to the plan
        $plan = Get-RfgPlanOf -Rows @($run.Row)
        (Get-RfgPackages -Plan $plan).Count | Should -Be 0 -Because "Rooms Pro alone / $Evidence : the account is in no savings package"
        $plan.Totals.SavingsEUR | Should -BeOfType ([decimal])
        $plan.Totals.SavingsEUR | Should -Be 0d
        $plan.Totals.UserCount | Should -Be 0
        @($plan.Unplanned).Count | Should -Be 0
    }

    It 'Plan 1 + Rooms Pro (<Evidence>): the guest card is the twin''s card byte for byte -- 42.00, stamped with the Plan 1 alone -- the Rooms licence is in no claim, and the row and the proposal book what the twin''s do' -ForEach @(
        @{ Evidence = 'ExchangeNotCollected' }
        @{ Evidence = 'NoMailboxObject' }
        @{ Evidence = 'AbsentFromCompletedSweep' }
        @{ Evidence = 'OnPremisesMailUser' }
    ) {
        $seat = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Evidence $Evidence
        $twinSeat = New-RfgSeat -Skus @('EXCHANGESTANDARD') -Evidence $Evidence
        $run = Invoke-RfgSet -Seat $seat
        $twin = Invoke-RfgSet -Seat $twinSeat
        [decimal]$seat.Ctx.AnnualCost | Should -Be 458.40d -Because 'non-vacuity: the account holds the Rooms licence the guest claim used to include (458.40 on fc94d87)'
        [decimal]$twinSeat.Ctx.AnnualCost | Should -Be 42.00d
        (@($run.Recs | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly "GUEST_REVIEW,$($script:rfgTag)" -Because (Get-RfgTexts $run.Recs)
        $guest = (Get-RfgCards -Recs $run.Recs -Tags @('GUEST_REVIEW'))[0]
        $twinGuest = (Get-RfgCards -Recs $twin.Recs -Tags @('GUEST_REVIEW'))[0]
        Assert-RfgSaving -Rec $guest -Amount 42.00d -Where "Plan 1 + Rooms Pro / $Evidence"
        (Get-RfgCardLines -Recs @($guest)) -join "`n" | Should -BeExactly ((Get-RfgCardLines -Recs @($twinGuest)) -join "`n") -Because "the guest card is the twin's: $($guest.Text) VERSUS $($twinGuest.Text)"
        (Get-RfgFlagged $guest) | Should -BeExactly 'EXCHANGESTANDARD'
        foreach ($rec in @($run.Recs)) {
            @(@((Get-RfgFlagged $rec) -split ',') | Where-Object { $_ -and (Test-SkuIsTeamsRoomsLicense -Sku $_) }).Count | Should -Be 0 -Because "$($rec.Tag) stamps $(Get-RfgFlagged $rec)"
        }
        $guest.Text | Should -Not -Match 'Teams Rooms' -Because 'the card names no Rooms licence as handed back, as the twin''s does not'
        $review = (Get-RfgCards -Recs $run.Recs -Tags @($script:rfgTag))[0]
        Assert-RfgSaving -Rec $review -Amount 0 -Where "Plan 1 + Rooms Pro / $Evidence : the review card"
        $review.Metadata['MailboxEvidence'] | Should -BeExactly $Evidence
        $review.Text | Should -BeExactly (Get-RfgUnreadExpectedText -Evidence $Evidence -Names $script:rfgProName -OtherPaid $true)
        # the row: the twin's figure alone, the Rooms licence's 416.40 in neither the column nor the breakdown
        Assert-RfgRowMoney -Row $run.Row -Amount 42.00d -Where "Plan 1 + Rooms Pro / $Evidence"
        Assert-RfgRowMoney -Row $twin.Row -Amount 42.00d -Where "Plan 1 / $Evidence (twin)"
        $run.Row.'Savings Breakdown' | Should -BeExactly 'GUEST_REVIEW=42.00'
        $run.Row.'All Tags' | Should -BeExactly "GUEST_REVIEW; $($script:rfgTag)"
        $run.Row.'Assessment Category' | Should -BeExactly 'Guest Account Review'
        $run.Row.'Assessment Tier' | Should -Be 1 -Because "the twin's row is Tier 1: $($twin.Row.'Assessment Tier')"
        # the proposal: one guest package of 42.00, the plan's total the row's, the Rooms licence's price in none of it
        $plan = Get-RfgPlanOf -Rows @($run.Row)
        $packages = Get-RfgPackages -Plan $plan
        $packages.Count | Should -Be 1 -Because (($packages | ForEach-Object { "$($_.Action)=$($_.SavingsEUR)" }) -join '; ')
        $packages[0].Action | Should -BeExactly 'Reclaim guest-account licenses'
        [decimal]$packages[0].SavingsEUR | Should -Be 42.00d
        $plan.Totals.SavingsEUR | Should -BeOfType ([decimal])
        $plan.Totals.SavingsEUR | Should -Be 42.00d -Because 'the plan books the row: 42.00, not 458.40'
        @($plan.Unplanned).Count | Should -Be 0
        $planTwin = Get-RfgPlanOf -Rows @($twin.Row)
        $planTwin.Totals.SavingsEUR | Should -Be $plan.Totals.SavingsEUR -Because 'the proposal is the twin''s'
    }

    It 'Microsoft 365 E5 + Rooms Pro (<Evidence>): a Tier-1 guest figure beside 090''s swap of the same suite stays a SUPERSEDE -- the row is the twin''s 732.48, never the guest figure added to the swap (825.96)' -ForEach @(
        @{ Evidence = 'ExchangeNotCollected' }
        @{ Evidence = 'NoMailboxObject' }
        @{ Evidence = 'AbsentFromCompletedSweep' }
        @{ Evidence = 'OnPremisesMailUser' }
    ) {
        $seat = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'SPE_E5') -Evidence $Evidence -PhoneOff
        $twinSeat = New-RfgSeat -Skus @('SPE_E5') -Evidence $Evidence -PhoneOff
        $run = Invoke-RfgSet -Seat $seat
        $twin = Invoke-RfgSet -Seat $twinSeat
        [decimal]$seat.Ctx.AnnualCost | Should -Be 1148.88d
        $swap = (Get-RfgCards -Recs $run.Recs -Tags @('TEAMS_UNBUNDLING'))[0]
        Assert-RfgSaving -Rec $swap -Amount 93.48d -Where "E5 + Rooms Pro / $Evidence : 090's swap"
        $guest = (Get-RfgCards -Recs $run.Recs -Tags @('GUEST_REVIEW'))[0]
        $twinGuest = (Get-RfgCards -Recs $twin.Recs -Tags @('GUEST_REVIEW'))[0]
        Assert-RfgSaving -Rec $guest -Amount 732.48d -Where "E5 + Rooms Pro / $Evidence"
        $guest.Tier | Should -Be 1 -Because 'the twin''s card is Tier 1 and its supersede is what keeps the swap out of the row'
        (Get-RfgCardLines -Recs @($guest)) -join "`n" | Should -BeExactly ((Get-RfgCardLines -Recs @($twinGuest)) -join "`n")
        (Get-RfgFlagged $guest) | Should -BeExactly 'SPE_E5'
        Assert-RfgRowMoney -Row $run.Row -Amount 732.48d -Where "E5 + Rooms Pro / $Evidence"
        Assert-RfgRowMoney -Row $twin.Row -Amount 732.48d -Where "E5 / $Evidence (twin)"
        $plan = Get-RfgPlanOf -Rows @($run.Row)
        $plan.Totals.SavingsEUR | Should -Be 732.48d
    }

    It 'the four reasons are told apart in the card''s text and in Metadata.MailboxEvidence, and no two cards read alike' {
        $texts = @{}
        $evidences = @{}
        foreach ($evidence in @('ExchangeNotCollected', 'NoMailboxObject', 'AbsentFromCompletedSweep', 'OnPremisesMailUser')) {
            $recs = (Invoke-RfgAlone -Seat (New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro') -Evidence $evidence)).Recs
            $recs.Count | Should -Be 1 -Because $evidence
            $texts[$evidence] = $recs[0].Text
            $evidences[$evidence] = $recs[0].Metadata['MailboxEvidence']
        }
        @($texts.Values | Sort-Object -Unique).Count | Should -Be 4 -Because 'four different texts'
        @($evidences.Values | Sort-Object -Unique).Count | Should -Be 4 -Because 'four different Metadata values'
        foreach ($evidence in @($texts.Keys)) { $evidences[$evidence] | Should -BeExactly $evidence }
        $texts['OnPremisesMailUser'] | Should -Match 'is not hosted in Exchange Online' -Because 'the on-premises path says what the cloud sees, and claims no mailbox (a mail user may be an external mail-enabled user)'
        $texts['OnPremisesMailUser'] | Should -Not -Match 'on-premises' -Because 'a mail user is not proof of an on-premises mailbox'
        $texts['ExchangeNotCollected'] | Should -Match 'was not collected on this run'
        $texts['NoMailboxObject'] | Should -Match 'returned no mailbox for this account'
        $texts['AbsentFromCompletedSweep'] | Should -Match 'returned mailboxes but none for this account'
    }

    It 'the evidence is read from the tenant first and the location second (<Case>)' -ForEach @(
        @{ Case = 'Exchange connected but the mailbox sweep returned no mailbox at all (ExoDataPopulated false) is ExchangeNotCollected, whatever the recipient list says'; Evidence = 'OnPremisesMailUser'; Set = @{ ExoDataPopulated = $false }; Remove = ''; Expected = 'ExchangeNotCollected' }
        @{ Case = 'a tenant without the ExoDataPopulated key (the sweep grid''s) reads the location alone: no mailbox object stays NoMailboxObject'; Evidence = 'NoMailboxObject'; Set = @{}; Remove = 'ExoDataPopulated'; Expected = 'NoMailboxObject' }
        @{ Case = 'a tenant without either key (a fixture older than -SkipEXO) reads the location alone: an on-premises mail user stays OnPremisesMailUser'; Evidence = 'OnPremisesMailUser'; Set = @{}; Remove = 'ExoConnected,ExoDataPopulated'; Expected = 'OnPremisesMailUser' }
    ) {
        $seat = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro') -Evidence $Evidence
        foreach ($key in @($Set.Keys)) { $seat.Tenant[$key] = $Set[$key] }
        foreach ($key in @($Remove -split ',' | Where-Object { $_ })) { $seat.Tenant.Remove($key) }
        $recs = (Invoke-RfgAlone -Seat $seat).Recs
        $recs.Count | Should -Be 1 -Because $Case
        $recs[0].Metadata['MailboxEvidence'] | Should -BeExactly $Expected -Because $Case
    }

    It 'the owner''s instruction stands once, verbatim, on every path, and the card keeps the sentence rules of a card the dashboards split into bullets (<Evidence>): ASCII, six sentences, none over 40 words, no pronoun orphan, no figure, no licence code' -ForEach @(
        @{ Evidence = 'ExchangeNotCollected' }
        @{ Evidence = 'NoMailboxObject' }
        @{ Evidence = 'AbsentFromCompletedSweep' }
        @{ Evidence = 'OnPremisesMailUser' }
    ) {
        $owner = 'Confirm whether this account serves a Teams Rooms device before reclaiming its Rooms license.'
        $seat = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'MEETING_ROOM', 'MTR_PREM', 'EXCHANGESTANDARD') -Evidence $Evidence
        $card = (Get-RfgCards -Recs (Invoke-RfgAlone -Seat $seat).Recs -Tags @($script:rfgTag))[0]
        $card | Should -Not -BeNullOrEmpty
        ([regex]::Matches($card.Text, [regex]::Escape($owner))).Count | Should -Be 1 -Because $card.Text
        $card.Text | Should -Match '^[\x20-\x7E]+$' -Because 'ASCII only'
        $sentences = @($card.Text -split '(?<=[.!?])\s+(?=[A-Z0-9])')
        $sentences.Count | Should -Be 6 -Because $card.Text
        foreach ($sentence in $sentences) {
            $sentence | Should -Match '^[A-Z]' -Because 'each sentence starts with a capital, so the splitter keeps it'
            $sentence | Should -Match '[.]$'
            @($sentence -split '\s+').Count | Should -BeLessOrEqual 40 -Because "the 40-word bullet bar: $sentence"
        }
        foreach ($sentence in @($sentences | Select-Object -Skip 1)) { $sentence | Should -Not -Match '^(This|It|That|They|These)\b' -Because "a pronoun-led sentence becomes an orphan bullet: $sentence" }
        $sentences[4] | Should -BeExactly $owner -Because 'the instruction is the fifth sentence, after the evidence and the two sentences about the device licence'
        # the one imperative of the card is the owner's: the rest of the text is advisory and directs no removal
        $card.Text.Replace($owner, '') | Should -Not -Match '(?i)\b(remove|downgrade|reclaim|cancel|delete)\b'
        $card.Text | Should -Not -Match '(\p{Sc}|EUR|\d+[.,]\d{2})' -Because 'no figure and no euro badge'
        $card.Text | Should -Not -Match '(Microsoft_Teams|MEETING_ROOM|MTR_PREM|EXCHANGESTANDARD)' -Because 'licences are named through the catalogue'
        $card.Text | Should -Not -Match '^[A-Z][A-Z_ ]{3,}:' -Because 'no ALL-CAPS tag prefix'
        foreach ($sku in @('Microsoft_Teams_Rooms_Pro', 'MEETING_ROOM', 'MTR_PREM')) { $card.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName $sku))) -Because "the card names $sku through the catalogue" }
        $card.Text | Should -Match 'The other paid licenses on the account are assessed as they would be on any guest account\.$' -Because 'Plan 1 is a paid licence beside the Rooms licences'
    }

    It 'in Conditional Access scope the guest card is the twin''s but for the one lane sentence about the P1 (<Evidence>): Plan 1 + Rooms Pro with a policy in scope reads like Plan 1 alone, and no Teams Rooms licence is stamped' -ForEach @(
        @{ Evidence = 'ExchangeNotCollected' }
        @{ Evidence = 'NoMailboxObject' }
        @{ Evidence = 'AbsentFromCompletedSweep' }
        @{ Evidence = 'OnPremisesMailUser' }
    ) {
        $seat = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Evidence $Evidence -CaScope
        $twinSeat = New-RfgSeat -Skus @('EXCHANGESTANDARD') -Evidence $Evidence -CaScope
        $run = Invoke-RfgSet -Seat $seat
        $twin = Invoke-RfgSet -Seat $twinSeat
        $seat.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because 'non-vacuity: a policy is in scope'
        $guest = Get-RfgCards -Recs $run.Recs -Tags @('GUEST_REVIEW')
        $guest.Count | Should -Be 1 -Because (Get-RfgTexts $run.Recs)
        $twinGuest = Get-RfgCards -Recs $twin.Recs -Tags @('GUEST_REVIEW')
        $twinGuest.Count | Should -Be 1 -Because (Get-RfgTexts $twin.Recs)
        $guest[0].Savings | Should -BeOfType ([decimal])
        $guest[0].Savings | Should -Be ([decimal]$twinGuest[0].Savings) -Because "the twin's figure: $($guest[0].Text)"
        $guest[0].Text | Should -Match ([regex]::Escape($script:rfgLaneNew)) -Because 'the P1 comes only with the Rooms licence here, so 110 names it and prices nothing'
        $twinGuest[0].Text | Should -Match ([regex]::Escape($script:rfgLaneOld)) -Because 'non-vacuity: the twin''s P1 is priced by 110'
        (Get-RfgCardLines -Recs @($guest[0]) -LaneToOld) -join "`n" | Should -BeExactly ((Get-RfgCardLines -Recs @($twinGuest[0])) -join "`n")
        foreach ($rec in @($run.Recs)) {
            @(@((Get-RfgFlagged $rec) -split ',') | Where-Object { $_ -and (Test-SkuIsTeamsRoomsLicense -Sku $_) }).Count | Should -Be 0 -Because "$($rec.Tag) stamps $(Get-RfgFlagged $rec)"
        }
        (Get-RfgCards -Recs $run.Recs -Tags @($script:rfgTag)).Count | Should -Be 1
        [decimal]$run.Row.$($script:rfgMoney) | Should -Be ([decimal]$twin.Row.$($script:rfgMoney)) -Because "the row books the twin's figure: $($run.Row.'Savings Breakdown') VERSUS $($twin.Row.'Savings Breakdown')"
    }

    It '(control) a guest WITHOUT a Teams Rooms licence is the card it was on every path: <Name>, byte for byte' -ForEach @(
        @{ Name = 'Plan 1 alone'; Skus = @('EXCHANGESTANDARD'); Frozen = '24746B534DCC9F56521E786D32626BE7F493C7A3600BB1394F3D6C9F2DE3871E' }
        @{ Name = 'Microsoft 365 E5 alone'; Skus = @('SPE_E5'); Frozen = '07230C76CB0194E2D270A8C1B1A3E8516154E64B170F99E048BBAA1DDB453101' }
    ) {
        $lines = [System.Collections.Generic.List[string]]::new()
        foreach ($evidence in @('ExchangeNotCollected', 'NoMailboxObject', 'AbsentFromCompletedSweep', 'OnPremisesMailUser')) {
            $run = Invoke-RfgSet -Seat (New-RfgSeat -Skus $Skus -Evidence $evidence -PhoneOff)
            @($run.Recs | Where-Object { $_.Tag -eq $script:rfgTag }).Count | Should -Be 0 -Because "$Name / $evidence : no Rooms licence, no classification card"
            $lines.Add("$evidence => " + ((Get-RfgCardLines -Recs $run.Recs) -join ' ## ') + ' => row ' + $run.Row.$($script:rfgMoney).ToString([cultureinfo]::InvariantCulture))
        }
        # the SHA-256 of what the four runs wrote (every card as tag, tier, priority, saving, confidence, stamp and the hash of its text, and the row's money), frozen on fc94d87
        (Get-RfgTextHash ($lines -join "`n")) | Should -BeExactly $Frozen -Because 'the four runs write what fc94d87 wrote'
    }

    It 'the copy of the account carries the capabilities of the licences it keeps (a catalogue where Teams Rooms Pro names an Entra ID P1 profile): the guest card in Conditional Access scope is the twin''s, "requires Entra ID P1" and all' {
        # No Teams Rooms row has a capability profile today, so the account's profile and the copy's are equal on the shipped catalogue; a profile for Rooms Pro is injected (and removed in the finally) to say that
        # the copy's is rebuilt from the licences it KEEPS.
        $script:rfgSku.PlanCapabilities['Microsoft_Teams_Rooms_Pro'] = @{ EntraIdTier = 'P1' }
        try {
            $seat = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Evidence NoMailboxObject -CaScope
            $twinSeat = New-RfgSeat -Skus @('EXCHANGESTANDARD') -Evidence NoMailboxObject -CaScope
            $seat.Ctx.Capabilities['EntraIdTier'] | Should -BeExactly 'P1' -Because 'non-vacuity: the account''s capability profile holds the Rooms licence''s P1'
            $twinSeat.Ctx.Capabilities['EntraIdTier'] | Should -BeExactly 'Free' -Because 'non-vacuity: the twin holds none'
            $guest = (Get-RfgCards -Recs (Invoke-RfgAlone -Seat $seat).Recs -Tags @('GUEST_REVIEW'))[0]
            $twinGuest = (Get-RfgCards -Recs (Invoke-RfgAlone -Seat $twinSeat).Recs -Tags @('GUEST_REVIEW'))[0]
            $twinGuest.Text | Should -Match 'requires Entra ID P1' -Because 'non-vacuity: the twin''s card says the policy needs a P1 the account does not hold'
            (Get-RfgCardLines -Recs @($guest) -LaneToOld) -join "`n" | Should -BeExactly ((Get-RfgCardLines -Recs @($twinGuest)) -join "`n")
        } finally {
            $script:rfgSku.PlanCapabilities.Remove('Microsoft_Teams_Rooms_Pro')
        }
        $script:rfgSku.PlanCapabilities.ContainsKey('Microsoft_Teams_Rooms_Pro') | Should -BeFalse -Because 'the injected profile is gone: no other test sees it'
    }

    It '(control) scenario 110 is unchanged on these seats: the Conditional Access card of Plan 1 + Rooms Pro with a policy in scope is, on every path, the card fc94d87 wrote' {
        $lines = [System.Collections.Generic.List[string]]::new()
        foreach ($evidence in @('ExchangeNotCollected', 'NoMailboxObject', 'AbsentFromCompletedSweep', 'OnPremisesMailUser')) {
            $run = Invoke-RfgSet -Seat (New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Evidence $evidence -CaScope)
            $caCards = Get-RfgCards -Recs $run.Recs -Tags @('CA_COMPLIANCE', 'CA_MDO_COMBINED')
            $caCards.Count | Should -Be 1 -Because "$evidence : non-vacuity, the gap card is there -- $(Get-RfgTexts $run.Recs)"
            $lines.Add("$evidence => " + ((Get-RfgCardLines -Recs $caCards) -join ' ## ') + ' => card compliance ' + $caCards[0].ComplianceCost.ToString([cultureinfo]::InvariantCulture) + ' => row compliance ' + $run.Row.'Estimated Compliance Cost (EUR)'.ToString([cultureinfo]::InvariantCulture))
        }
        # the SHA-256 of what the four runs wrote (the card's tag, tier, priority, saving, confidence, stamp and text hash, its compliance cost, and the row's compliance column), frozen on fc94d87
        (Get-RfgTextHash ($lines -join "`n")) | Should -BeExactly 'B40449D4EB8B94358542B22C13FB0906ABCE4B846EA5396CD81C980DF606E346' -Because 'the four runs write what fc94d87 wrote'
    }

    It '(control) a KNOWN mailbox type is ordinary reclamation: <Name>, the Rooms licence handed back, no classification card' -ForEach @(
        @{ Name = 'a user mailbox, Rooms Pro alone'; Mailbox = 'UserMailbox'; Skus = @('Microsoft_Teams_Rooms_Pro'); Tag = 'GUEST_REVIEW'; Tier = 1; Amount = 416.40d; Stamp = 'Microsoft_Teams_Rooms_Pro' }
        @{ Name = 'a shared mailbox, Rooms Pro alone'; Mailbox = 'SharedMailbox'; Skus = @('Microsoft_Teams_Rooms_Pro'); Tag = 'GUEST_REVIEW'; Tier = 1; Amount = 416.40d; Stamp = 'Microsoft_Teams_Rooms_Pro' }
        @{ Name = 'a user mailbox, Rooms Pro + Plan 1 (the Plan 1 stays as the mailbox plan)'; Mailbox = 'UserMailbox'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD'); Tag = 'GUEST_REVIEW'; Tier = 2; Amount = 416.40d; Stamp = '' }
        @{ Name = 'a shared mailbox, Rooms Pro + Plan 1 (020 removes the whole account)'; Mailbox = 'SharedMailbox'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD'); Tag = 'SHARED_MAILBOX'; Tier = 1; Amount = 458.40d; Stamp = 'Microsoft_Teams_Rooms_Pro,EXCHANGESTANDARD' }
    ) {
        $seat = New-RfgSeat -Skus $Skus -Mailbox $Mailbox -UserType Guest
        $seat.Ctx.MailboxType | Should -BeExactly $Mailbox -Because 'non-vacuity: the type was read'
        $run = Invoke-RfgSet -Seat $seat
        @($run.Recs | Where-Object { $_.Tag -eq $script:rfgTag }).Count | Should -Be 0 -Because "$Name : $(Get-RfgTexts $run.Recs)"
        $cards = Get-RfgCards -Recs $run.Recs -Tags @($Tag)
        $cards.Count | Should -Be 1 -Because "$Name : $(Get-RfgTexts $run.Recs)"
        Assert-RfgSaving -Rec $cards[0] -Amount $Amount -Where $Name
        $cards[0].Tier | Should -Be $Tier
        (Get-RfgFlagged $cards[0]) | Should -BeExactly $Stamp
        Assert-RfgRowMoney -Row $run.Row -Amount $Amount -Where $Name
    }

    It 'the legacy Premium and the Standard are Teams Rooms licences too (<Name>): the same card and the same exclusion' -ForEach @(
        @{ Name = 'the legacy Premium (unpriced) + Plan 1'; Skus = @('MTR_PREM', 'EXCHANGESTANDARD'); Annual = 42.00d; GuestAmount = 42.00d; RoomsSkus = @('MTR_PREM'); OtherPaid = $true }
        @{ Name = 'Rooms Standard + Plan 1'; Skus = @('MEETING_ROOM', 'EXCHANGESTANDARD'); Annual = 384.00d; GuestAmount = 42.00d; RoomsSkus = @('MEETING_ROOM'); OtherPaid = $true }
        @{ Name = 'Rooms Pro + Rooms Standard and nothing else'; Skus = @('Microsoft_Teams_Rooms_Pro', 'MEETING_ROOM'); Annual = 758.40d; GuestAmount = $null; RoomsSkus = @('Microsoft_Teams_Rooms_Pro', 'MEETING_ROOM'); OtherPaid = $false }
    ) {
        $seat = New-RfgSeat -Skus $Skus -Evidence NoMailboxObject
        $run = Invoke-RfgSet -Seat $seat
        [decimal]$seat.Ctx.AnnualCost | Should -Be $Annual -Because 'non-vacuity: the account''s own cost'
        $review = Get-RfgCards -Recs $run.Recs -Tags @($script:rfgTag)
        $review.Count | Should -Be 1 -Because (Get-RfgTexts $run.Recs)
        $roomNames = (@($RoomsSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ' and ')
        $review[0].Text | Should -BeExactly (Get-RfgUnreadExpectedText -Evidence NoMailboxObject -Names $roomNames -OtherPaid $OtherPaid)
        $guestCards = Get-RfgCards -Recs $run.Recs -Tags @('GUEST_REVIEW')
        if ($null -eq $GuestAmount) {
            $guestCards.Count | Should -Be 0 -Because (Get-RfgTexts $run.Recs)
            Assert-RfgRowMoney -Row $run.Row -Amount 0 -Where $Name
        } else {
            $guestCards.Count | Should -Be 1 -Because (Get-RfgTexts $run.Recs)
            Assert-RfgSaving -Rec $guestCards[0] -Amount $GuestAmount -Where $Name
            (Get-RfgFlagged $guestCards[0]) | Should -BeExactly 'EXCHANGESTANDARD'
            Assert-RfgRowMoney -Row $run.Row -Amount $GuestAmount -Where $Name
        }
    }

    It 'the card of an account an earlier card already removes hands the classification card over too (never signed in, the free Rooms Basic beside Plan 1): 030 takes the paid stack, 125 books nothing of its own and the review stands' {
        $seat = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Basic', 'EXCHANGESTANDARD') -Evidence NoMailboxObject -NeverSignedIn
        $run = Invoke-RfgSet -Seat $seat
        $prior = Get-RfgCards -Recs $run.Recs -Tags @('NEVER_SIGNED_IN')
        $prior.Count | Should -Be 1 -Because "non-vacuity: 030's removal is the earlier claim -- $(Get-RfgTexts $run.Recs)"
        $prior[0].Tier | Should -Be 1 -Because (Get-RfgTexts $run.Recs)
        Assert-RfgSaving -Rec $prior[0] -Amount 42.00d -Where 'never signed in: 030'
        $guestCards = Get-RfgCards -Recs $run.Recs -Tags @('GUEST_REVIEW')
        $guestCards.Count | Should -Be 1 -Because (Get-RfgTexts $run.Recs)
        Assert-RfgSaving -Rec $guestCards[0] -Amount 0 -Where 'never signed in: the guest card'
        $guestCards[0].Tier | Should -Be 2 -Because 'a Tier-1 card at Savings 0 would be re-inflated'
        $guestCards[0].Text | Should -Match 'already covered by a separate assessment that proposes removing them'
        $guestCards[0].Text | Should -Not -Match 'Teams Rooms' -Because 'the card says nothing of the Rooms licence'
        $review = Get-RfgCards -Recs $run.Recs -Tags @($script:rfgTag)
        $review.Count | Should -Be 1 -Because (Get-RfgTexts $run.Recs)
        $review[0].Metadata['MailboxEvidence'] | Should -BeExactly 'NoMailboxObject'
        $review[0].Text | Should -BeExactly (Get-RfgUnreadExpectedText -Evidence NoMailboxObject -Names (Resolve-SkuFriendlyName 'Microsoft_Teams_Rooms_Basic') -OtherPaid $true) -Because '030 puts the Plan 1 forward, not the free Rooms licence: no card books the Rooms licence, so the sentence about it stays as it was'
    }

    It 'the executive partition counts the Plan 1 guest and never the Rooms-only one: the guest row at Tier 1 counts one account and books 42.00' {
        $mixed = Invoke-RfgSet -Seat (New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Evidence NoMailboxObject -Upn 'mixed@contoso.com')
        $roomsOnly = Invoke-RfgSet -Seat (New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro') -Evidence NoMailboxObject -Upn 'roomsonly@contoso.com')
        $sum = Build-ExecutiveSummary -UserRows @($mixed.Row, $roomsOnly.Row) -SkuInventoryData @{}
        $guestT1 = Get-RfgExecRows -Sum $sum -Tier 'Tier 1' -CategoryLike 'Guest Users with Paid Licenses'
        $guestT1.Count | Should -Be 1
        $guestT1[0].Users | Should -Be 1 -Because 'the Plan 1 guest carries GUEST_REVIEW; the Rooms-only one carries the classification card, a different finding'
        (Get-RfgExecAmount (Get-RfgExecRows -Sum $sum -Tier 'Overview' -CategoryLike 'Estimated Optimization Potential')[0]) | Should -Be 42.00d -Because 'the headline books the Plan 1 and nothing of the Rooms licences'
    }

    # ---- Two text-only findings of the review of this ruling's first draft (2026-11-22). Neither moves a figure, a tier, a confidence, a tag, a stamp or a priority; each test below pins the figures too. ----
    # T1: the guest card's sentence about the Entra ID P1 said scenario 110 costs it, but where the P1 comes ONLY with a Teams Rooms licence 110 names it at Review and prices nothing.
    # T2: the review card said no saving is counted for the Rooms licence, but an earlier sign-in card (030, 040) books it in full where it books at all.

    It 'T1 the guest card says the Entra ID P1 is named, not priced, where it comes only with a Teams Rooms licence, as scenario 110 does (<Evidence>, <Name>)' -ForEach @(
        @{ Evidence = 'ExchangeNotCollected'; Name = 'Plan 1 + Rooms Pro'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD'); TwinSkus = @('EXCHANGESTANDARD'); GuestAmount = 42.00d }
        @{ Evidence = 'NoMailboxObject'; Name = 'Plan 1 + Rooms Pro'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD'); TwinSkus = @('EXCHANGESTANDARD'); GuestAmount = 42.00d }
        @{ Evidence = 'AbsentFromCompletedSweep'; Name = 'Plan 1 + Rooms Pro'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD'); TwinSkus = @('EXCHANGESTANDARD'); GuestAmount = 42.00d }
        @{ Evidence = 'OnPremisesMailUser'; Name = 'Plan 1 + Rooms Pro'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD'); TwinSkus = @('EXCHANGESTANDARD'); GuestAmount = 42.00d }
        @{ Evidence = 'ExchangeNotCollected'; Name = 'Plan 1 + Power BI Pro + Rooms Pro'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', 'POWER_BI_PRO'); TwinSkus = @('EXCHANGESTANDARD', 'POWER_BI_PRO'); GuestAmount = 187.20d }
        @{ Evidence = 'NoMailboxObject'; Name = 'Plan 1 + Power BI Pro + Rooms Pro'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', 'POWER_BI_PRO'); TwinSkus = @('EXCHANGESTANDARD', 'POWER_BI_PRO'); GuestAmount = 187.20d }
        @{ Evidence = 'AbsentFromCompletedSweep'; Name = 'Plan 1 + Power BI Pro + Rooms Pro'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', 'POWER_BI_PRO'); TwinSkus = @('EXCHANGESTANDARD', 'POWER_BI_PRO'); GuestAmount = 187.20d }
        @{ Evidence = 'OnPremisesMailUser'; Name = 'Plan 1 + Power BI Pro + Rooms Pro'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', 'POWER_BI_PRO'); TwinSkus = @('EXCHANGESTANDARD', 'POWER_BI_PRO'); GuestAmount = 187.20d }
    ) {
        $seat = New-RfgSeat -Skus $Skus -Evidence $Evidence -CaScope
        $twinSeat = New-RfgSeat -Skus $TwinSkus -Evidence $Evidence -CaScope
        $run = Invoke-RfgSet -Seat $seat
        $twin = Invoke-RfgSet -Seat $twinSeat
        $guest = Get-RfgCards -Recs $run.Recs -Tags @('GUEST_REVIEW')
        $guest.Count | Should -Be 1 -Because (Get-RfgTexts $run.Recs)
        # the figures are the ones the card wrote before
        Assert-RfgSaving -Rec $guest[0] -Amount $GuestAmount -Where "$Name / $Evidence"
        $guest[0].Tier | Should -BeOfType ([int])
        $guest[0].Tier | Should -Be 1
        $guest[0].Confidence | Should -BeExactly 'Review'
        $twinGuest = Get-RfgCards -Recs $twin.Recs -Tags @('GUEST_REVIEW')
        $twinGuest.Count | Should -Be 1 -Because (Get-RfgTexts $twin.Recs)
        (Get-RfgFlagged $guest[0]) | Should -BeExactly (Get-RfgFlagged $twinGuest[0]) -Because 'no Teams Rooms licence is stamped: the twin''s stamp'
        # the sentence, once, and the old one gone
        ([regex]::Matches($guest[0].Text, [regex]::Escape($script:rfgLaneNew))).Count | Should -Be 1 -Because $guest[0].Text
        $guest[0].Text | Should -Not -Match 'is costed by the licensing-compliance assessment' -Because 'that sentence is false here: 110 prices nothing'
        # scenario 110's card on the same row: Review, no amount, the P1 named and not counted
        $ca = Get-RfgCards -Recs $run.Recs -Tags @('CA_COMPLIANCE')
        $ca.Count | Should -Be 1 -Because (Get-RfgTexts $run.Recs)
        $ca[0].Confidence | Should -BeExactly 'Review'
        $ca[0].ComplianceCost | Should -BeOfType ([decimal])
        $ca[0].ComplianceCost | Should -Be 0d -Because "$Name / $Evidence : 110 withholds the P1 amount"
        $ca[0].Text | Should -Match 'is not counted here'
        # the twin without the Rooms licence has its P1 priced by 110 (non-vacuity) and the guest card equals it but for the one sentence
        $twinCa = Get-RfgCards -Recs $twin.Recs -Tags @('CA_COMPLIANCE')
        $twinCa[0].ComplianceCost | Should -Be 76.92d -Because 'non-vacuity: the account without the Rooms licence has its P1 priced'
        $twinGuest[0].Text | Should -Match ([regex]::Escape($script:rfgLaneOld))
        (Get-RfgCardLines -Recs @($guest[0]) -LaneToOld) -join "`n" | Should -BeExactly ((Get-RfgCardLines -Recs @($twinGuest[0])) -join "`n")
    }

    It '(control) where the Teams Rooms licence carries no Entra ID P1 (Standard, Basic) 110 prices the gap and the lane sentence stays as it was (<Name>)' -ForEach @(
        @{ Name = 'Plan 1 + Rooms Standard'; Skus = @('MEETING_ROOM', 'EXCHANGESTANDARD') }
        @{ Name = 'Plan 1 + free Rooms Basic'; Skus = @('Microsoft_Teams_Rooms_Basic', 'EXCHANGESTANDARD') }
    ) {
        $run = Invoke-RfgSet -Seat (New-RfgSeat -Skus $Skus -Evidence NoMailboxObject -CaScope)
        $guest = Get-RfgCards -Recs $run.Recs -Tags @('GUEST_REVIEW')
        $guest.Count | Should -Be 1 -Because (Get-RfgTexts $run.Recs)
        $guest[0].Text | Should -Match ([regex]::Escape($script:rfgLaneOld))
        $guest[0].Text | Should -Not -Match ([regex]::Escape($script:rfgLaneNew))
        $ca = Get-RfgCards -Recs $run.Recs -Tags @('CA_COMPLIANCE')
        $ca.Count | Should -Be 1 -Because (Get-RfgTexts $run.Recs)
        $ca[0].ComplianceCost | Should -BeOfType ([decimal])
        $ca[0].ComplianceCost | Should -Be 76.92d -Because '110 prices the P1 here, so the sentence that says so is true'
        $ca[0].Priority | Should -Be 110
        $ca[0].Confidence | Should -BeExactly 'High'
    }

    It '(control) a guest whose mailbox type was read, and one without a Rooms licence, keep the lane sentence as it was (<Name>)' -ForEach @(
        @{ Name = 'a user mailbox, Plan 1 + Rooms Pro'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD'); Mailbox = 'UserMailbox'; Evidence = '' }
        @{ Name = 'no mailbox object, Plan 1 alone'; Skus = @('EXCHANGESTANDARD'); Mailbox = ''; Evidence = 'NoMailboxObject' }
    ) {
        $seat = if ($Evidence) { New-RfgSeat -Skus $Skus -Evidence $Evidence -CaScope } else { New-RfgSeat -Skus $Skus -Mailbox $Mailbox -CaScope }
        $run = Invoke-RfgSet -Seat $seat
        $guest = Get-RfgCards -Recs $run.Recs -Tags @('GUEST_REVIEW')
        $guest.Count | Should -Be 1 -Because (Get-RfgTexts $run.Recs)
        $guest[0].Text | Should -Match ([regex]::Escape($script:rfgLaneOld))
        $guest[0].Text | Should -Not -Match ([regex]::Escape($script:rfgLaneNew))
    }

    It 'T2 where an earlier sign-in card books the Teams Rooms licence the review card says which assessment puts it forward, and no figure moves (<Name>, <Evidence>)' -ForEach @(
        @{ Name = 'Rooms Pro alone, never signed in'; Evidence = 'NoMailboxObject'; Skus = @('Microsoft_Teams_Rooms_Pro'); Never = $true; Days = 0; PriorTag = 'NEVER_SIGNED_IN'; PriorName = 'Never Signed In'; PriorAmount = 416.40d; OtherPaid = $false }
        @{ Name = 'Rooms Pro alone, never signed in'; Evidence = 'OnPremisesMailUser'; Skus = @('Microsoft_Teams_Rooms_Pro'); Never = $true; Days = 0; PriorTag = 'NEVER_SIGNED_IN'; PriorName = 'Never Signed In'; PriorAmount = 416.40d; OtherPaid = $false }
        @{ Name = 'Plan 1 + Rooms Pro, never signed in'; Evidence = 'NoMailboxObject'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD'); Never = $true; Days = 0; PriorTag = 'NEVER_SIGNED_IN'; PriorName = 'Never Signed In'; PriorAmount = 458.40d; OtherPaid = $true }
        @{ Name = 'Plan 1 + Rooms Pro, never signed in'; Evidence = 'OnPremisesMailUser'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD'); Never = $true; Days = 0; PriorTag = 'NEVER_SIGNED_IN'; PriorName = 'Never Signed In'; PriorAmount = 458.40d; OtherPaid = $true }
        @{ Name = 'E5 + Rooms Pro, dormant 200 days'; Evidence = 'NoMailboxObject'; Skus = @('Microsoft_Teams_Rooms_Pro', 'SPE_E5'); Never = $false; Days = 200; PriorTag = 'DORMANT'; PriorName = 'Dormant'; PriorAmount = 1148.88d; OtherPaid = $true }
        @{ Name = 'E5 + Rooms Pro, dormant 200 days'; Evidence = 'OnPremisesMailUser'; Skus = @('Microsoft_Teams_Rooms_Pro', 'SPE_E5'); Never = $false; Days = 200; PriorTag = 'DORMANT'; PriorName = 'Dormant'; PriorAmount = 1148.88d; OtherPaid = $true }
    ) {
        $seat = if ($Never) { New-RfgSeat -Skus $Skus -Evidence $Evidence -NeverSignedIn -Pstn } else { New-RfgSeat -Skus $Skus -Evidence $Evidence -SignInDaysAgo $Days -Pstn }
        $run = Invoke-RfgSet -Seat $seat
        # non-vacuity: the sign-in card books the whole stack, the Rooms licence in its stamp (the figures are what they were)
        $prior = Get-RfgCards -Recs $run.Recs -Tags @($PriorTag)
        $prior.Count | Should -Be 1 -Because (Get-RfgTexts $run.Recs)
        $prior[0].Tier | Should -BeOfType ([int])
        $prior[0].Tier | Should -Be 1
        Assert-RfgSaving -Rec $prior[0] -Amount $PriorAmount -Where "$Name / $Evidence"
        (Get-RfgFlagged $prior[0]) | Should -Match 'Microsoft_Teams_Rooms_Pro' -Because 'the earlier card stamps the Rooms licence'
        Assert-RfgRowMoney -Row $run.Row -Amount $PriorAmount -Where "$Name / $Evidence"
        # the review card: still one card at Savings 0, Tier 2, Priority 282, no stamp; its sentence names the assessment that puts the licence forward
        $review = Get-RfgCards -Recs $run.Recs -Tags @($script:rfgTag)
        $review.Count | Should -Be 1 -Because (Get-RfgTexts $run.Recs)
        Assert-RfgSaving -Rec $review[0] -Amount 0 -Where "$Name / $Evidence : the review card"
        $review[0].Tier | Should -Be 2
        $review[0].Priority | Should -Be 282
        $review[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $leftOut = "Teams Rooms licenses on the account are kept out of the guest assessment, and the $PriorName assessment of this account puts $($script:rfgProName) forward on its own evidence. "
        $review[0].Text | Should -BeExactly (Get-RfgUnreadExpectedText -Evidence $Evidence -Names $script:rfgProName -OtherPaid $OtherPaid -LeftOut $leftOut)
        $review[0].Text | Should -Not -Match 'no saving is counted' -Because 'an earlier card counts one'
        $review[0].Text | Should -Match '^[\x20-\x7E]+$' -Because 'ASCII only'
    }

    It '(control) where no earlier card books the Teams Rooms licence the review card says what it said (<Name>)' -ForEach @(
        @{ Name = 'never signed in, no call report: 030 hedges to Savings 0'; Evidence = 'NoMailboxObject'; Skus = @('Microsoft_Teams_Rooms_Pro'); Pstn = $false; OtherPaid = $false }
        @{ Name = 'never signed in, Exchange data not collected: 030 hedges to Savings 0'; Evidence = 'ExchangeNotCollected'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD'); Pstn = $true; OtherPaid = $true }
        @{ Name = 'never signed in, mailbox results left the account out: 030 hedges to Savings 0'; Evidence = 'AbsentFromCompletedSweep'; Skus = @('Microsoft_Teams_Rooms_Pro'); Pstn = $true; OtherPaid = $false }
    ) {
        $seat = New-RfgSeat -Skus $Skus -Evidence $Evidence -NeverSignedIn -Pstn:$Pstn
        $run = Invoke-RfgSet -Seat $seat
        $signIn = Get-RfgCards -Recs $run.Recs -Tags @('NEVER_SIGNED_IN')
        $signIn.Count | Should -Be 1 -Because (Get-RfgTexts $run.Recs)
        $signIn[0].Savings | Should -BeOfType ([decimal])
        $signIn[0].Savings | Should -Be 0d -Because "non-vacuity: no card books the Rooms licence here -- $(Get-RfgTexts $run.Recs)"
        $review = Get-RfgCards -Recs $run.Recs -Tags @($script:rfgTag)
        $review.Count | Should -Be 1
        $review[0].Text | Should -BeExactly (Get-RfgUnreadExpectedText -Evidence $Evidence -Names $script:rfgProName -OtherPaid $OtherPaid)
    }

    It 'T2 the review card names the assessment by its category, falls back to the sign-in based assessment, speaks of several assessments, names only the licences claimed, and counts no stamp at Savings 0 (earlier cards built by hand, 125 asked directly)' {
        $seat = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'MEETING_ROOM', 'EXCHANGESTANDARD') -Evidence NoMailboxObject
        $pro = 'Microsoft_Teams_Rooms_Pro'; $standard = 'MEETING_ROOM'
        $proName = Resolve-SkuFriendlyName $pro; $standardName = Resolve-SkuFriendlyName $standard
        $prior = {
            param([string]$Tag, [string]$Category, [decimal]$Savings, [string[]]$Stamp)
            $rec = [Recommendation]::new()
            $rec.Tag = $Tag; $rec.Category = $Category; $rec.Tier = 1; $rec.Priority = 30; $rec.Savings = $Savings
            if ($Stamp.Count -gt 0) { $rec.Metadata['FlaggedSkus'] = [string[]]$Stamp }
            return $rec
        }
        $evaluate125 = $script:rfg125[0].Evaluate
        $reviewOf = {
            param($Priors)
            $recs = @(& $evaluate125 $seat.Ctx $Priors $seat.Tenant)
            $cards = @($recs | Where-Object { $_.Tag -eq $script:rfgTag })
            $cards.Count | Should -Be 1 -Because (Get-RfgTexts $recs)
            return [string]$cards[0].Text
        }
        $leftOut = {
            param([string]$Text)
            $m = [regex]::Match($Text, 'Teams Rooms licenses on the account are kept out of the guest assessment[^.]*\.')
            $m.Success | Should -BeTrue -Because $Text
            return ($m.Value + ' ')
        }
        # one assessment, with its category, and the licence it stamps among others (the Plan 1): only the Rooms licence is named
        $one = & $reviewOf @{ 'NEVER_SIGNED_IN' = @(& $prior 'NEVER_SIGNED_IN' 'Never Signed In' 458.40 @($pro, 'EXCHANGESTANDARD')) }
        (& $leftOut $one) | Should -BeExactly "Teams Rooms licenses on the account are kept out of the guest assessment, and the Never Signed In assessment of this account puts $proName forward on its own evidence. "
        # the stamp carries a zero-width character: still the held licence
        $dirty = & $reviewOf @{ 'NEVER_SIGNED_IN' = @(& $prior 'NEVER_SIGNED_IN' 'Never Signed In' 416.40 @(($pro + [char]0x200B))) }
        (& $leftOut $dirty) | Should -BeExactly "Teams Rooms licenses on the account are kept out of the guest assessment, and the Never Signed In assessment of this account puts $proName forward on its own evidence. "
        # no category on the earlier card: the sign-in based assessment
        $blank = & $reviewOf @{ 'DORMANT' = @(& $prior 'DORMANT' '' 416.40 @($pro)) }
        (& $leftOut $blank) | Should -BeExactly "Teams Rooms licenses on the account are kept out of the guest assessment, and the sign-in based assessment of this account puts $proName forward on its own evidence. "
        # two assessments, each putting one Rooms licence forward: the plural sentence names both licences, in the account's own order
        $two = & $reviewOf @{ 'DUPLICATE' = @(& $prior 'DUPLICATE' 'Duplicate Coverage' 120 @($standard)); 'NEVER_SIGNED_IN' = @(& $prior 'NEVER_SIGNED_IN' 'Never Signed In' 416.40 @($pro)) }
        (& $leftOut $two) | Should -BeExactly "Teams Rooms licenses on the account are kept out of the guest assessment, and separate assessments of this account put $proName and $standardName forward on their own evidence. "
        # one assessment that puts forward only one of the two Rooms licences: only that licence is named
        $partial = & $reviewOf @{ 'DUPLICATE' = @(& $prior 'DUPLICATE' 'Duplicate Coverage' 120 @($standard)) }
        (& $leftOut $partial) | Should -BeExactly "Teams Rooms licenses on the account are kept out of the guest assessment, and the Duplicate Coverage assessment of this account puts $standardName forward on its own evidence. "
        # a stamp on a card that books nothing is no claim, and a stamp on a licence that is no Rooms licence of the account is none either
        $zero = & $reviewOf @{ 'FRONTLINE_BLOCKED' = @(& $prior 'FRONTLINE_BLOCKED' 'Frontline' 0 @($pro)) }
        (& $leftOut $zero) | Should -BeExactly $script:rfgLeftOutDefault -Because 'a card that books nothing claims nothing'
        $other = & $reviewOf @{ 'DUPLICATE' = @(& $prior 'DUPLICATE' 'Duplicate Coverage' 120 @('EXCHANGESTANDARD')) }
        (& $leftOut $other) | Should -BeExactly $script:rfgLeftOutDefault -Because 'the Plan 1 is no Teams Rooms licence'
        $none = & $reviewOf @{}
        (& $leftOut $none) | Should -BeExactly $script:rfgLeftOutDefault -Because 'no earlier card at all'
    }
}

Describe 'GUEST_ROOM_REVIEW -- the seat-sweep invariant census: the room card raises neither tier1Guest nor tier1Zero, and the guest card of an untyped guest is the one Tier-1 figure allowed below the AnnualCost' {
    BeforeAll {
        $script:rfgSweepFiles = @{ 'scenarios/125-GuestReview.ps1' = 'h125'; 'scenarios/160-RoomEquipment.ps1' = 'h160'; 'modules/Helpers.psm1' = 'hH' }
        $script:rfgSweepRemoval = @('GUEST_REVIEW', 'DORMANT', 'NO_ACTIVITY')
        # The sweep's own record of REAL cards: the fields the worker writes, read off the real recommendations.
        function script:ConvertTo-RfgSweepRecs {
            param($Recs)
            return @($Recs | ForEach-Object { New-RfgSweepRec -Tag $_.Tag -Tier $_.Tier -Savings $_.Savings -Confidence $_.Confidence -Priority $_.Priority -FlaggedSkus (Get-RfgFlagged $_) -Category $_.Category -TextHash (Get-RfgTextHash $_.Text).Substring(0, 12) })
        }
    }

    It '(i) an ordinary Tier-1 GUEST_REVIEW figure below the AnnualCost still FAILS the census, and one at the AnnualCost passes (control)' {
        $bad = New-RfgSweepRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings 300 -Priority 125
        $ok = New-RfgSweepRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings 416.40 -Priority 125
        $baseline = New-RfgSweepRun -Label 'base' -Seats @((New-RfgSweepSeat -Annual 416.40 -RowSav 416.40 -Recs @($ok))) -Files $script:rfgSweepFiles
        $candidate = New-RfgSweepRun -Label 'cand' -Seats @((New-RfgSweepSeat -Annual 416.40 -RowSav 300 -Recs @($bad))) -Files $script:rfgSweepFiles
        $result = Compare-SeatSweepRuns -Baseline $baseline -Candidate $candidate -RemovalTags $script:rfgSweepRemoval
        @($result.invariants.tier1GuestNotAnnualCost.candidate).Count | Should -Be 1
        $result.invariants.tier1GuestNotAnnualCost.candidate[0].savings | Should -Be 300
        $result.invariants.verdict | Should -BeExactly 'FAIL'
        $same = Compare-SeatSweepRuns -Baseline $baseline -Candidate $baseline -RemovalTags $script:rfgSweepRemoval
        @($same.invariants.tier1GuestNotAnnualCost.candidate).Count | Should -Be 0 -Because 'the control: a Tier-1 guest figure at the AnnualCost is not a violation'
    }

    It '(ii) the REAL classification card of fixtures a and b, at Tier 2 and Savings 0, is no Tier-1 guest figure and no Tier-1 zero' {
        $fxA = New-RfgFixtureRun -Name 'a'
        $fxB = New-RfgFixtureRun -Name 'b'
        $recsA = ConvertTo-RfgSweepRecs -Recs $fxA.Recs
        $recsB = ConvertTo-RfgSweepRecs -Recs $fxB.Recs
        @($recsA | Where-Object { $_.tag -eq $script:rfgTag }).Count | Should -Be 1 -Because 'non-vacuity: the card is in the record'
        $masterA = @((New-RfgSweepRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings 416.40 -Priority 125))
        $baseline = New-RfgSweepRun -Label 'base' -Seats @((New-RfgSweepSeat -Stack 'Microsoft_Teams_Rooms_Pro' -Annual 416.40 -RowSav 416.40 -Recs $masterA)) -Files @{ 'scenarios/125-GuestReview.ps1' = 'h125-before'; 'scenarios/160-RoomEquipment.ps1' = 'h160'; 'modules/Helpers.psm1' = 'hH' }
        $seats = @(
            (New-RfgSweepSeat -Stack 'Microsoft_Teams_Rooms_Pro' -Annual ([decimal]$fxA.Seat.Ctx.AnnualCost) -RowSav ([decimal]$fxA.Row.$($script:rfgMoney)) -Recs $recsA)
            (New-RfgSweepSeat -Stack 'Microsoft_Teams_Rooms_Pro+SPE_E5' -Annual ([decimal]$fxB.Seat.Ctx.AnnualCost) -RowSav ([decimal]$fxB.Row.$($script:rfgMoney)) -Recs $recsB)
        )
        $candidate = New-RfgSweepRun -Label 'cand' -Seats $seats -Files $script:rfgSweepFiles
        $result = Compare-SeatSweepRuns -Baseline $baseline -Candidate $candidate -RemovalTags $script:rfgSweepRemoval
        @($result.invariants.tier1GuestNotAnnualCost.candidate).Count | Should -Be 0
        @($result.invariants.tier1ZeroNoHatch.candidate).Count | Should -Be 0 -Because 'the card is Tier 2: Build-UserRow has nothing to re-inflate'
        @($result.invariants.rowsAboveAnnualCost.candidate).Count | Should -Be 0
    }

    It '(iii) the REAL guest card of a guest whose mailbox type was not established passes the census: a Tier-1 figure BELOW the AnnualCost on a seat that carries the classification card is no violation (the Rooms licence is out of the guest claim, 2026-11-22)' {
        $seat = New-RfgSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Evidence NoMailboxObject
        $fx = Invoke-RfgSet -Seat $seat
        $recs = ConvertTo-RfgSweepRecs -Recs $fx.Recs
        $guestRecs = @($recs | Where-Object { $_.tag -eq 'GUEST_REVIEW' })
        $guestRecs.Count | Should -Be 1 -Because 'non-vacuity: the guest card is in the record'
        $guestRecs[0].tier | Should -Be 1 -Because 'non-vacuity: a Tier-1 figure, the case the census checks'
        [decimal]$guestRecs[0].savings | Should -BeLessThan ([decimal]$seat.Ctx.AnnualCost) -Because 'non-vacuity: the figure is below the AnnualCost'
        @($recs | Where-Object { $_.tag -eq $script:rfgTag }).Count | Should -Be 1 -Because 'non-vacuity: the classification card is in the record'
        $baseline = New-RfgSweepRun -Label 'base' -Seats @((New-RfgSweepSeat -Annual 458.40 -RowSav 458.40 -Recs @((New-RfgSweepRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings 458.40 -Priority 125)))) -Files $script:rfgSweepFiles
        $candidate = New-RfgSweepRun -Label 'cand' -Seats @((New-RfgSweepSeat -Annual ([decimal]$seat.Ctx.AnnualCost) -RowSav ([decimal]$fx.Row.$($script:rfgMoney)) -Recs $recs)) -Files $script:rfgSweepFiles
        $result = Compare-SeatSweepRuns -Baseline $baseline -Candidate $candidate -RemovalTags $script:rfgSweepRemoval
        @($result.invariants.tier1GuestNotAnnualCost.candidate).Count | Should -Be 0
        @($result.invariants.tier1ZeroNoHatch.candidate).Count | Should -Be 0
        @($result.invariants.rowsAboveAnnualCost.candidate).Count | Should -Be 0
    }

    It '(iv) the exemption is the classification-card seat and no wider: the same Tier-1 figure WITHOUT the card fails, a figure ABOVE the AnnualCost fails even WITH it, and below it with the card passes' {
        $below = New-RfgSweepRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings 42 -Priority 125
        $above = New-RfgSweepRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings 500 -Priority 125
        $review = New-RfgSweepRec -Tag $script:rfgTag -Tier 2 -Savings 0 -Priority 282
        $baseline = New-RfgSweepRun -Label 'base' -Seats @((New-RfgSweepSeat -Annual 458.40 -RowSav 458.40 -Recs @((New-RfgSweepRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings 458.40 -Priority 125)))) -Files $script:rfgSweepFiles
        $without = New-RfgSweepRun -Label 'cand' -Seats @((New-RfgSweepSeat -Annual 458.40 -RowSav 42 -Recs @($below))) -Files $script:rfgSweepFiles
        $withoutResult = Compare-SeatSweepRuns -Baseline $baseline -Candidate $without -RemovalTags $script:rfgSweepRemoval
        @($withoutResult.invariants.tier1GuestNotAnnualCost.candidate).Count | Should -Be 1 -Because 'no classification card, so the figure must be the AnnualCost'
        $withoutResult.invariants.verdict | Should -BeExactly 'FAIL'
        $withAbove = New-RfgSweepRun -Label 'cand' -Seats @((New-RfgSweepSeat -Annual 458.40 -RowSav 458.40 -Recs @($above, $review))) -Files $script:rfgSweepFiles
        $aboveResult = Compare-SeatSweepRuns -Baseline $baseline -Candidate $withAbove -RemovalTags $script:rfgSweepRemoval
        @($aboveResult.invariants.tier1GuestNotAnnualCost.candidate).Count | Should -Be 1 -Because 'a figure above the AnnualCost is never excused'
        $withBelow = New-RfgSweepRun -Label 'cand' -Seats @((New-RfgSweepSeat -Annual 458.40 -RowSav 42 -Recs @($below, $review))) -Files $script:rfgSweepFiles
        $belowResult = Compare-SeatSweepRuns -Baseline $baseline -Candidate $withBelow -RemovalTags $script:rfgSweepRemoval
        @($belowResult.invariants.tier1GuestNotAnnualCost.candidate).Count | Should -Be 0 -Because 'below the AnnualCost on a classification-card seat: the Rooms licence is out of the claim'
    }
}
