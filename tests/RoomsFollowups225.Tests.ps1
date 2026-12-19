using module ..\modules\Classes.psm1

# Scenario 225 (INTUNE_SHELFWARE) and a Teams Rooms licence: owner ruling of 2026-11-21 (the rooms follow-ups, item 5; found by the Fable pass on the companion change).
#
# THE RULING. A Teams Rooms licence is a DEVICE licence. Teams Rooms Pro can cover the room device; its presence on the same account does not establish coverage for a PERSON. Scenario 225 has its OWN
# "which licence that stays supplies this" loop (the suppliers of Entra ID P1 and Azure Information Protection P1 that would survive removal of an Enterprise Mobility + Security suite), outside the
# Helpers readers the companion change closed. On a person holding EMS beside Teams Rooms Pro with no enrolled device, its Savings-0 Review card said "Entra ID P1 (supplied by: Microsoft Teams Rooms Pro)
# would survive removal of the suite, as other held licenses supply that workload independently", and beside Microsoft 365 E3 it listed the Rooms licence among the suppliers. 225 returns above for a shared
# mailbox and for a room or equipment mailbox, so every account that reaches the loop is a person: the sentence is false there. A Teams Rooms licence (Helpers' Test-SkuIsTeamsRoomsLicense, the one set) is now
# never a member of the supplier pool, and with no other supplier the card reads exactly as it does on the suite alone. Confidence (Review) and Savings (0) did not move: nothing is booked here.
#
# HOW THE SEATS ARE BUILT. Every seat goes through the REAL Build-UserContext over synthetic lookups (contoso.com names): a member on a user mailbox, the tenant's managed-device inventory loaded with 0
# enrolled devices (ManagedDevicesLoaded true, ManagedDeviceCount 0) -- the shape on which 225's zero-device arm writes this card. The card is asked two ways: through the WHOLE scenario set in its real order
# (Import-Scenarios / Invoke-Scenarios, then the real Build-UserRow), where earlier scenarios (070's duplicate claims, 090, 200) have already stamped licences, and 225 ALONE (an empty priorResults), where it
# reads the held licences and nothing else.
#
# CONTROLS vs REGRESSIONS. A test or assertion marked (control) passes on master 3420ad0, before this ruling: it is there so that a change cannot satisfy the regressions by deleting what 225 must keep
# doing (a genuine user licence that stays is still named as the survivor, a licence another card removes is still not a survivor, and a Rooms spelling with no Entra ID P1 in its row never was one).
# Every other test fails on master; each one that mixes a control with a decisive assertion is red there through the decisive one.

BeforeAll {
    # Every module this file needs, imported here so it passes when run alone. Helpers' catalogue and price state is built AFTER the imports (as the post-processors do).
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:rf225InventoryModule = Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -DisableNameChecking -PassThru
    $script:rf225Root = (Resolve-Path "$PSScriptRoot\..").Path
    # The instant every seat is built at: its sign-in dates are 20 days before it, so no seat turns dormant as the wall clock moves on.
    $script:rf225Now = [datetime]::new(2026, 11, 21, 0, 0, 0, [System.DateTimeKind]::Utc)
    $script:rf225Sku = Initialize-SkuData -ScriptRoot $script:rf225Root -WarningAction SilentlyContinue 6>$null
    $script:rf225Scenarios = @(Import-Scenarios -Path (Join-Path $script:rf225Root 'scenarios'))
    if ($script:rf225Scenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:rf225Scenarios.Count)" }
    $script:rf225Only = @($script:rf225Scenarios | Where-Object { $_.Tag -eq 'INTUNE_SHELFWARE' })
    if ($script:rf225Only.Count -ne 1) { throw "expected one scenario tagged INTUNE_SHELFWARE, found $($script:rf225Only.Count)" }
    $script:rf225Tag = 'INTUNE_SHELFWARE'
    # The tail of the card, from the sentence the survivor wording lives in: the part this ruling can change. The head (who holds what, the app-protection sentence) is the same on every seat.
    $script:rf225TailStart = 'Reclaiming the unused device-management value'
    $script:rf225StripToo = 'Reclaiming the unused device-management value by removing the suite would strip that identity and information-protection coverage too, so review whether those workloads are relied on first. If none of them are needed either, the suite may be a candidate for reclaim once app protection use is reviewed.'
    # The twelve Teams Rooms part numbers, as Helpers' one set names them.
    $script:rf225RoomsSkus = @(
        'Microsoft_Teams_Rooms_Pro', 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing', 'Microsoft_Teams_Rooms_Pro_FAC', 'Microsoft_Teams_Rooms_Pro_GCC',
        'Microsoft_Teams_Rooms_Basic', 'Microsoft_Teams_Rooms_Basic_without_Audio_Conferencing', 'Microsoft_Teams_Rooms_Basic_FAC',
        'MEETING_ROOM', 'MEETING_ROOM_NOAUDIOCONF', 'MEETING_ROOM_GOV', 'MEETING_ROOM_GOV_NOAUDIOCONF', 'MTR_PREM'
    )

    # The two switched-off maps a real run builds, from SkuInventory's OWN helpers ($Off maps a held part number to the plan tokens switched off on THAT licence).
    function script:Get-Rf225OffMaps {
        param([string[]]$Skus, [hashtable]$Off)
        $plansBySku = @{}; $partBySku = @{}; $assigned = [System.Collections.Generic.List[hashtable]]::new(); $names = [System.Collections.Generic.List[string]]::new()
        foreach ($sku in $Skus) {
            $offTokens = if ($Off.ContainsKey($sku)) { @($Off[$sku]) } else { @() }
            $planObjects = @(foreach ($token in $offTokens) { [pscustomobject]@{ ServicePlanId = "plan-$token"; ServicePlanName = $token } })
            $plansBySku[$sku] = $planObjects
            $partBySku[$sku] = $sku
            $assigned.Add(@{ skuId = $sku; disabledPlans = @(foreach ($token in $offTokens) { "plan-$token" }) })
            foreach ($planObject in $planObjects) { $names.Add($planObject.ServicePlanName) }
        }
        $module = $script:rf225InventoryModule
        $planToId = & $module { param($namesArg, $suiteArg) Get-LoaPlanNameToStringIdMap -ServicePlanNames $namesArg -SuiteIncludes $suiteArg } $names.ToArray() $script:rf225Sku.SuiteIncludes
        $offMap = & $module { param($assignedArg, $plansArg, $mapArg, $partsArg, $suiteArg) Get-LoaUserLicenseOffTokenMap -AssignedLicenses $assignedArg -SkuIdToServicePlans $plansArg -PlanNameToStringId $mapArg -SkuIdToPartNumber $partsArg -SuiteIncludes $suiteArg } $assigned.ToArray() $plansBySku $planToId $partBySku $script:rf225Sku.SuiteIncludes
        $flatSet = & $module { param($assignedArg, $plansArg, $mapArg, $partsArg, $suiteArg) Get-LoaUserDisabledPlanSet -AssignedLicenses $assignedArg -SkuIdToServicePlans $plansArg -PlanNameToStringId $mapArg -SkuIdToPartNumber $partsArg -SuiteIncludes $suiteArg } $assigned.ToArray() $plansBySku $planToId $partBySku $script:rf225Sku.SuiteIncludes
        foreach ($sku in @($Off.Keys)) {
            foreach ($token in @($Off[$sku])) {
                if (-not $flatSet.Contains($token)) { throw "SkuInventory's flat set does not record $token as switched off" }
                if (-not ($offMap.ContainsKey($sku) -and $offMap[$sku].Contains($token))) { throw "SkuInventory's per-licence map does not record $token as switched off on $sku" }
            }
        }
        return @{ OffMap = $offMap; Flat = $flatSet }
    }
    # One seat as the audit builds it: the REAL Build-UserContext over synthetic lookups. A person (a member on a user mailbox) unless -Mailbox says otherwise; the managed-device inventory is LOADED
    # and the account has no enrolled device. $Off (part number -> switched-off tokens) gives the seat the two maps exactly as SkuInventory hands them to the orchestrator.
    function script:New-Rf225Seat {
        param(
            [Parameter(Mandatory)][string[]]$Skus,
            [ValidateSet('UserMailbox', 'RoomMailbox', 'SharedMailbox')][string]$Mailbox = 'UserMailbox',
            [hashtable]$Off = $null
        )
        $isRoomKind = ($Mailbox -eq 'RoomMailbox')
        $upn = if ($isRoomKind) { 'room@contoso.com' } else { 'user@contoso.com' }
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
        $inventory.LkpUserObj[$upn] = [pscustomobject]@{ DisplayName = $upn; Department = $(if ($isRoomKind) { 'Facilities' } else { 'Sales' }); UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = '2020-01-15T00:00:00Z' }
        $inventory.UserLicenseMap[$upn] = ($Skus -join '; ')
        # Statement form: an if-EXPRESSION would enumerate the HashSet into a case-sensitive Object[].
        $inventory.UserDisabledPlansMap[$upn] = @()
        if ($null -ne $Off) {
            $maps = Get-Rf225OffMaps -Skus $Skus -Off $Off
            $inventory.UserDisabledPlansMap[$upn] = $maps.Flat
            $inventory.UserLicenseOffTokensMap = @{ $upn = $maps.OffMap }
        }
        $inventory.LkpMailboxType[$upn] = $Mailbox
        $inventory.LkpSignIn[$upn] = @{ lastSignInDateTime = '2026-11-01T00:00:00Z'; lastNonInteractiveSignInDateTime = '2026-11-01T00:00:00Z' }
        $lookups = @{ ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' }
        $lookups.Email[$upn] = if ($isRoomKind) { [pscustomobject]@{ 'Send Count' = 0; 'Receive Count' = 0; 'Read Count' = 0 } } else { [pscustomobject]@{ 'Send Count' = 25; 'Receive Count' = 120; 'Read Count' = 90 } }
        $lookups.Mailbox[$upn] = [pscustomobject]@{ 'Storage Used (Byte)' = (10 * 1MB); 'Item Count' = 10; 'Has Archive' = 'False' }
        $tenant = @{
            SkuData = $script:rf225Sku; AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 90; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; Lookups = $lookups; ExoConnected = $true; ExoDataPopulated = $true
            TenantFamily = 'Enterprise'; ManagedDevicesLoaded = $true
        }
        if ($inventory.ContainsKey('UserLicenseOffTokensMap')) { $tenant.UserLicenseOffTokensMap = $inventory.UserLicenseOffTokensMap }
        $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -EntraData $entra -ExoData $exo -SkuData $script:rf225Sku -Thresholds $thresholds -Now $script:rf225Now
        if ($null -eq $ctx) { throw "Build-UserContext returned no context for $upn" }
        if ([bool]$ctx.IsRoomOrEquipment -ne $isRoomKind) { throw "the seat is not a $Mailbox -- IsRoomOrEquipment reads $($ctx.IsRoomOrEquipment)" }
        if ([int]$ctx.ManagedDeviceCount -ne 0) { throw 'the seat must have no enrolled device' }
        return @{ Ctx = $ctx; Tenant = $tenant; Inventory = $inventory }
    }
    # 225 alone: only the INTUNE_SHELFWARE scenario, so its prior-results are empty. A thrown scenario would read as no card, so it fails the run here.
    function script:Invoke-Rf225Alone {
        param($Seat)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:rf225Only -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'scenario 225 threw on this seat, which would read as no card' }
        return @{ Recs = $recs }
    }
    # The whole scenario set in its real order, then the real row.
    function script:Invoke-Rf225Set {
        param($Seat)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:rf225Scenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat, which would read as no card' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        return @{ Recs = $recs; Row = $row }
    }
    # The one INTUNE_SHELFWARE card of a run: asserted to be exactly one, so a test never reads "no card" as an empty text.
    function script:Get-Rf225Card {
        param($Recs, [string]$Where)
        $cards = @($Recs | Where-Object { $_.Tag -eq $script:rf225Tag })
        $cards.Count | Should -Be 1 -Because "$Where : the Intune shelfware card is emitted once: $((@($Recs | ForEach-Object { $_.Tag })) -join ', ')"
        return $cards[0]
    }
    # The text from the strip / survivor sentence on.
    function script:Get-Rf225Tail {
        param($Card)
        $at = $Card.Text.IndexOf($script:rf225TailStart)
        $at | Should -BeGreaterOrEqual 0 -Because 'the card has the reclaim sentence the survivor wording follows'
        return $Card.Text.Substring($at)
    }
    # Nothing is booked here and the confidence is the suite's (Review): the fields this ruling must not move.
    function script:Assert-Rf225CardFacts {
        param($Card, [string]$Where)
        $Card.Savings | Should -BeOfType ([decimal])
        $Card.Savings | Should -Be 0 -Because "$Where : nothing is booked on this card"
        $Card.Confidence | Should -BeExactly 'Review' -Because "$Where : a suite is demoted to Review"
        $Card.Tier | Should -BeOfType ([int])
        $Card.Tier | Should -Be 2
    }
    # The two ways of asking: the whole set (the real row beside it) and 225 alone.
    function script:Get-Rf225Cards {
        param([string[]]$Skus, [hashtable]$Off = $null)
        $seat = New-Rf225Seat -Skus $Skus -Off $Off
        $set = Invoke-Rf225Set -Seat $seat
        $alone = Invoke-Rf225Alone -Seat $seat
        return @{
            Seat = $seat; Set = $set
            SetCard = (Get-Rf225Card -Recs $set.Recs -Where "full set [$($Skus -join '+')]")
            AloneCard = (Get-Rf225Card -Recs $alone.Recs -Where "225 alone [$($Skus -join '+')]")
        }
    }
    function script:Get-Rf225Flagged {
        param($Recs, [string]$Tag)
        $card = @($Recs | Where-Object { $_.Tag -eq $Tag })
        if ($card.Count -eq 0) { return $null }
        if ($null -ne $card[0].Metadata -and $card[0].Metadata.ContainsKey('FlaggedSkus')) { return (@($card[0].Metadata['FlaggedSkus']) -join ',') }
        return ''
    }
}

Describe '225 -- a Teams Rooms licence is never a supplier that "would survive removal of the suite" (a person holding Enterprise Mobility + Security)' {

    It 'EMS + Teams Rooms Pro, both ways of asking: the card reads exactly as it does on EMS alone -- no Rooms licence named, no survivor note, the strip clause of a suite with no other supplier' {
        $twin = Get-Rf225Cards -Skus @('EMS')
        $twinTail = Get-Rf225Tail -Card $twin.SetCard
        $twinTail | Should -BeExactly $script:rf225StripToo -Because 'the twin: EMS alone, no other supplier'
        (Get-Rf225Tail -Card $twin.AloneCard) | Should -BeExactly $script:rf225StripToo
        $both = Get-Rf225Cards -Skus @('EMS', 'Microsoft_Teams_Rooms_Pro')
        foreach ($mode in @('SetCard', 'AloneCard')) {
            $card = $both[$mode]
            $tail = Get-Rf225Tail -Card $card
            $tail | Should -BeExactly $script:rf225StripToo -Because "$mode : the final sentences are the twin's"
            $card.Text | Should -Not -Match 'supplied by: Microsoft Teams Rooms Pro' -Because "$mode : the Rooms licence supplies nothing to the person"
            $card.Text | Should -Not -Match 'would survive removal of the suite' -Because "$mode : no survival statement without a supplier that stays"
            $card.Text | Should -Not -Match 'Note:'
            $card.Text | Should -BeExactly $twin[$mode].Text -Because "$mode : the whole text is the EMS-only twin's"
            Assert-Rf225CardFacts -Card $card -Where $mode
        }
        # the card is really emitted in the whole set, beside the real row (so the equality above is not a comparison of two absences)
        $both.Set.Row.'All Tags' | Should -Match 'INTUNE_SHELFWARE'
    }

    It 'EMS + Teams Rooms Pro + Exchange Online Plan 1 (a stack that holds a mailbox licence too): the card equals the twin without the Rooms licence' {
        $twin = Get-Rf225Cards -Skus @('EMS', 'EXCHANGESTANDARD')
        $both = Get-Rf225Cards -Skus @('EMS', 'Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD')
        foreach ($mode in @('SetCard', 'AloneCard')) {
            $both[$mode].Text | Should -BeExactly $twin[$mode].Text -Because $mode
            (Get-Rf225Tail -Card $both[$mode]) | Should -BeExactly $script:rf225StripToo -Because $mode
            Assert-Rf225CardFacts -Card $both[$mode] -Where $mode
        }
    }

    It 'EMS beside each of the twelve Teams Rooms part numbers alone: the card is the EMS-only card, never a Rooms licence among the suppliers: <Sku>' -ForEach @(
        @{ Sku = 'Microsoft_Teams_Rooms_Pro' }, @{ Sku = 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing' }, @{ Sku = 'Microsoft_Teams_Rooms_Pro_FAC' }
        @{ Sku = 'Microsoft_Teams_Rooms_Pro_GCC' }, @{ Sku = 'Microsoft_Teams_Rooms_Basic' }, @{ Sku = 'Microsoft_Teams_Rooms_Basic_without_Audio_Conferencing' }
        @{ Sku = 'Microsoft_Teams_Rooms_Basic_FAC' }, @{ Sku = 'MEETING_ROOM' }, @{ Sku = 'MEETING_ROOM_NOAUDIOCONF' }
        @{ Sku = 'MEETING_ROOM_GOV' }, @{ Sku = 'MEETING_ROOM_GOV_NOAUDIOCONF' }, @{ Sku = 'MTR_PREM' }
    ) {
        (Test-SkuIsTeamsRoomsLicense -Sku $Sku) | Should -BeTrue -Because "$Sku is one of the twelve (Helpers' one set)"
        $twin = Get-Rf225Cards -Skus @('EMS')
        $both = Get-Rf225Cards -Skus @('EMS', $Sku)
        foreach ($mode in @('SetCard', 'AloneCard')) {
            $both[$mode].Text | Should -BeExactly $twin[$mode].Text -Because "$mode : EMS + $Sku reads as EMS alone"
            $both[$mode].Text | Should -Not -Match 'supplied by' -Because $mode
        }
    }

    It 'Teams Rooms Standard (MEETING_ROOM) carries no Entra ID P1 in its catalogue row, so it never was a supplier: the card is the twin''s on master too (control)' {
        $twin = Get-Rf225Cards -Skus @('EMS')
        $both = Get-Rf225Cards -Skus @('EMS', 'MEETING_ROOM')
        foreach ($mode in @('SetCard', 'AloneCard')) { $both[$mode].Text | Should -BeExactly $twin[$mode].Text -Because $mode }
    }

    It 'the legacy Teams Rooms Premium (MTR_PREM), whose catalogue row carries Entra ID P1, is not a supplier either' {
        $twin = Get-Rf225Cards -Skus @('EMS')
        $both = Get-Rf225Cards -Skus @('EMS', 'MTR_PREM')
        foreach ($mode in @('SetCard', 'AloneCard')) {
            $both[$mode].Text | Should -Not -Match 'Teams Rooms Premium' -Because "$mode : the legacy Premium is a Rooms licence"
            $both[$mode].Text | Should -BeExactly $twin[$mode].Text -Because $mode
        }
    }

    It 'EMS E5 (EMSPREMIUM) + Teams Rooms Pro: the E5 closing clauses still render correctly -- the card equals the E5-only card' {
        $twin = Get-Rf225Cards -Skus @('EMSPREMIUM')
        $both = Get-Rf225Cards -Skus @('EMSPREMIUM', 'Microsoft_Teams_Rooms_Pro')
        foreach ($mode in @('SetCard', 'AloneCard')) {
            (Get-Rf225Tail -Card $twin[$mode]) | Should -BeExactly $script:rf225StripToo -Because "$mode : the E5 twin"
            $both[$mode].Text | Should -BeExactly $twin[$mode].Text -Because $mode
            $both[$mode].Text | Should -Not -Match 'were not individually checked' -Because "$mode : that clause belongs to a survivor note, and there is no survivor"
            Assert-Rf225CardFacts -Card $both[$mode] -Where $mode
        }
    }
}

Describe '225 -- the suppliers named are what the twin without the Rooms licence names' {

    It 'EMS + Microsoft 365 E3 + Teams Rooms Pro: Entra ID P1 and Azure Information Protection P1 are supplied by Microsoft 365 E3 alone, as on the twin; 070 claims the EMS (covered by E3), never the Rooms licence' {
        $twin = Get-Rf225Cards -Skus @('EMS', 'SPE_E3')
        $both = Get-Rf225Cards -Skus @('EMS', 'SPE_E3', 'Microsoft_Teams_Rooms_Pro')
        $expectedTail = 'Reclaiming the unused device-management value by removing the suite would strip the parts of that coverage not supplied by other held licenses, so review whether those workloads are relied on first. ' +
            'If none of them are needed either, the suite may be a candidate for reclaim once app protection use is reviewed. ' +
            'Note: not all of that coverage would be lost -- Entra ID P1 (supplied by: Microsoft 365 E3) and Azure Information Protection P1 (supplied by: Microsoft 365 E3) would survive removal of the suite, ' +
            'as other held licenses supply those workloads independently -- that accounts for both workloads named above.'
        foreach ($mode in @('SetCard', 'AloneCard')) {
            (Get-Rf225Tail -Card $twin[$mode]) | Should -BeExactly $expectedTail -Because "$mode : the twin names the suite alone"
            (Get-Rf225Tail -Card $both[$mode]) | Should -BeExactly $expectedTail -Because "$mode : the Rooms licence is not a third name"
            $both[$mode].Text | Should -Not -Match 'Teams Rooms Pro'
            Assert-Rf225CardFacts -Card $both[$mode] -Where $mode
        }
        # what 070 claims in the whole set, so the reader knows which card sits beside this one: the EMS (a duplicate of what E3 carries), at the twin's figure
        (Get-Rf225Flagged -Recs $both.Set.Recs -Tag 'DUPLICATE') | Should -BeExactly 'EMS'
        (Get-Rf225Flagged -Recs $twin.Set.Recs -Tag 'DUPLICATE') | Should -BeExactly 'EMS'
    }

    It 'a retained user suite that really supplies the capability is still named: EMS + Business Premium, beside the Rooms licence or without it (positive control, whole set and alone)' {
        $twin = Get-Rf225Cards -Skus @('EMS', 'SPB')
        $both = Get-Rf225Cards -Skus @('EMS', 'SPB', 'Microsoft_Teams_Rooms_Pro')
        # the supplier is genuinely retained in the whole set: no duplicate claim of any kind, so 225's removal-claim filter leaves it
        @($both.Set.Recs | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }).Count | Should -Be 0 -Because 'nothing removes the Business Premium licence'
        foreach ($mode in @('SetCard', 'AloneCard')) {
            $both[$mode].Text | Should -Match 'Entra ID P1 \(supplied by: Microsoft 365 Business Premium\) and Azure Information Protection P1 \(supplied by: Microsoft 365 Business Premium\) would survive removal of the suite' -Because "$mode : the real supplier, named for both workloads"
            $both[$mode].Text | Should -Not -Match 'Teams Rooms' -Because "$mode : and only it"
            $both[$mode].Text | Should -BeExactly $twin[$mode].Text -Because $mode
            Assert-Rf225CardFacts -Card $both[$mode] -Where $mode
        }
    }

    It 'EMS + Entra ID P2 + Teams Rooms Pro: the P2 licence another card DOWNGRADES (200) still supplies P1 and is named, the Rooms licence is not' {
        $twin = Get-Rf225Cards -Skus @('EMS', 'AAD_PREMIUM_P2')
        $both = Get-Rf225Cards -Skus @('EMS', 'AAD_PREMIUM_P2', 'Microsoft_Teams_Rooms_Pro')
        (Get-Rf225Flagged -Recs $both.Set.Recs -Tag 'ENTRA_P2_DOWNGRADE') | Should -BeExactly 'AAD_PREMIUM_P2' -Because 'a downgrade, not a removal: the licence stays as P1'
        @($both.Set.Recs | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }).Count | Should -Be 0
        # in the whole set the downgrade claim is read (a P2 that is swapped for P1 keeps supplying P1 only), and 225 alone has no claim to read, so it credits the P2 as well
        $both.SetCard.Text | Should -Match 'Entra ID P1 \(supplied by: Microsoft Entra ID P2\) would survive removal of the suite' -Because 'full set'
        $both.AloneCard.Text | Should -Match 'Entra ID P1 and P2 \(supplied by: Microsoft Entra ID P2\) would survive removal of the suite' -Because 'alone'
        foreach ($mode in @('SetCard', 'AloneCard')) {
            $both[$mode].Text | Should -Not -Match 'Teams Rooms' -Because $mode
            $both[$mode].Text | Should -BeExactly $twin[$mode].Text -Because "$mode : the twin without the Rooms licence"
        }
    }
}

Describe '225 -- a licence another card removes is still not a survivor, with or without a Rooms licence beside it' {

    It 'EMS + standalone Entra ID P1 + Teams Rooms Pro in the WHOLE set: 070 books the standalone P1 as included in the EMS, so 225 prints its claimed-out note -- the card is the twin''s, and no survivor is named' {
        $twin = Get-Rf225Cards -Skus @('EMS', 'AAD_PREMIUM')
        $both = Get-Rf225Cards -Skus @('EMS', 'AAD_PREMIUM', 'Microsoft_Teams_Rooms_Pro')
        # the trap, pinned as its own behaviour: the standalone P1 is a booked DUPLICATE beside the EMS, on the twin and beside the Rooms licence alike
        (Get-Rf225Flagged -Recs $twin.Set.Recs -Tag 'DUPLICATE') | Should -BeExactly 'AAD_PREMIUM'
        (Get-Rf225Flagged -Recs $both.Set.Recs -Tag 'DUPLICATE') | Should -BeExactly 'AAD_PREMIUM' -Because 'the Rooms licence is neither the claimant nor the claimed'
        $both.SetCard.Text | Should -BeExactly $twin.SetCard.Text -Because 'the whole text is the twin''s'
        $both.SetCard.Text | Should -Match 'Note: Entra ID P1 is also supplied by another license on this account, but that license is itself flagged as redundant elsewhere in this report' -Because 'the claimed-out state, not a survival'
        $both.SetCard.Text | Should -Not -Match 'would survive removal of the suite'
        $both.SetCard.Text | Should -Not -Match 'supplied by:'
        Assert-Rf225CardFacts -Card $both.SetCard -Where 'full set'
    }

    It '225 ALONE on EMS + standalone Entra ID P1 + Teams Rooms Pro: the P1 licence is named and the Rooms licence is not' {
        $twin = Get-Rf225Cards -Skus @('EMS', 'AAD_PREMIUM')
        $both = Get-Rf225Cards -Skus @('EMS', 'AAD_PREMIUM', 'Microsoft_Teams_Rooms_Pro')
        $both.AloneCard.Text | Should -Match 'Entra ID P1 \(supplied by: Microsoft Entra ID P1\) would survive removal of the suite' -Because 'the standalone P1 licence is the supplier, named by its catalogue name'
        $both.AloneCard.Text | Should -Not -Match 'Teams Rooms' -Because 'the Rooms licence is not named beside it'
        $both.AloneCard.Text | Should -BeExactly $twin.AloneCard.Text
        Assert-Rf225CardFacts -Card $both.AloneCard -Where 'alone'
    }

    It '(control) EMS + the standalone AAD_PREMIUM with its own plan switched off on the EMS: 070''s held path still claims it, and 225 names no survivor (the flat-set rule) -- with or without the Rooms licence' {
        $twin = Get-Rf225Cards -Skus @('EMS', 'AAD_PREMIUM') -Off @{ 'EMS' = @('AAD_PREMIUM') }
        $both = Get-Rf225Cards -Skus @('EMS', 'AAD_PREMIUM', 'Microsoft_Teams_Rooms_Pro') -Off @{ 'EMS' = @('AAD_PREMIUM') }
        (Get-Rf225Flagged -Recs $twin.Set.Recs -Tag 'DUPLICATE') | Should -BeExactly 'AAD_PREMIUM'
        (Get-Rf225Flagged -Recs $both.Set.Recs -Tag 'DUPLICATE') | Should -BeExactly 'AAD_PREMIUM'
        foreach ($mode in @('SetCard', 'AloneCard')) {
            $both[$mode].Text | Should -Not -Match 'supplied by:' -Because "$mode : nothing survives"
            $both[$mode].Text | Should -BeExactly $twin[$mode].Text -Because $mode
        }
    }
}

Describe '225 -- the gates in front of the loop and the list it reads from' {

    It '(control) a room mailbox that holds EMS and Teams Rooms Pro gets no Intune shelfware card at all: 225 returns above for a room, so the loop only ever sees a person' {
        $seat = New-Rf225Seat -Skus @('EMS', 'Microsoft_Teams_Rooms_Pro') -Mailbox RoomMailbox
        (Invoke-Rf225Alone -Seat $seat).Recs.Count | Should -Be 0
        @((Invoke-Rf225Set -Seat $seat).Recs | Where-Object { $_.Tag -eq $script:rf225Tag }).Count | Should -Be 0
    }

    It '(control) a shared mailbox that holds EMS and Teams Rooms Pro gets none either' {
        $seat = New-Rf225Seat -Skus @('EMS', 'Microsoft_Teams_Rooms_Pro') -Mailbox SharedMailbox
        (Invoke-Rf225Alone -Seat $seat).Recs.Count | Should -Be 0
    }

    It '(control) scenario 225 keeps no list of Teams Rooms part numbers of its own: no string constant in it names one (the one set is Helpers'')' {
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:rf225Root 'scenarios\225-IntuneShelfware.ps1'), [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0
        $strings = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { $_.Value })
        $strings.Count | Should -BeGreaterThan 20 -Because 'non-vacuity: the scan read the scenario''s strings'
        @($strings | Where-Object { $_ -match '(?i)Teams_Rooms|MEETING_ROOM|MTR_PREM' }).Count | Should -Be 0
    }
}
