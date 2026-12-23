using module ..\modules\Classes.psm1

# The whole-account licence reads PR #419 disclosed in scenarios 260, 025 and 080 (2026-11-22, the follow-up to PR #419; owner rulings of 2026-11-21).
#
# THE RULING. A Teams Rooms licence is a DEVICE licence. It can cover a room device (ctx.IsRoomOrEquipment); on any other account (a person, a shared mailbox, a guest) it is not evidence that the
# account holds the plans in its row. PRs #416, #418 and #419 closed every reader of "does a licence that STAYS supply this token": Helpers' Test-ComplianceTokenSurvives and Get-CpcPrereqSurvivors
# skip a Rooms licence, and Get-LoaPersonalEffectiveSkuSet is the account's own set without what only a Rooms licence supplies. PR #419 said what it left: "260's and 025's source-bundle reads and
# 080's netting legs still read the whole account's set". This file is the triage of those reads.
#
# THE TRIAGE (one row per read; "token" is what the read asks about). Reading the whole account's set is right for a spend or inventory question and wrong only as proof that a PERSON's right was
# SUPPLIED, which is what a "source supplies it" term claims.
#   260 held leg, Defender (ATP_ENTERPRISE)         correct as written -- no Teams Rooms row carries the token (the catalogue test below reads every row; nine of the twelve spellings have none), so a Rooms licence cannot make the source.
#   260 held leg, Conditional Access (AAD_PREMIUM)  DEFECT, fixed: Teams Rooms Pro and Premium carry it; with Business Premium's OWN Entra ID P1 plan off the account's set still held it, the term
#                                                   called the Rooms licence the source, conjunct (B) found no survivor and the card was netted to zero (the person without the Rooms licence keeps it).
#   025 source read, Defender                       correct as written -- same catalogue fact.
#   025 source read, Conditional Access             DEFECT, fixed: the same shape on a SHARED MAILBOX, wider (the scenario has no source-row term): a suite with its own P1 plan off, and Office 365 E3
#                                                   whose row names no P1, beside a Rooms licence read the Rooms P1 as the source and netted a P1 the switch does not take away (the unpriced
#                                                   Premium stays on the account, and the P1 of the priced Pro is not the mailbox's under the ruling). The settled controls hold: E3 and E5 beside Premium.
#   025 spend reads (MonthlyCost, the other-licence sentence, the stamp)   correct as written -- they ask what the account pays for; a priced Rooms licence is in the figure and the card names it.
#   080 rescue, Defender                            correct as written -- same catalogue fact.
#   080 rescue, Conditional Access                  DEFECT, fixed: the row term is the removed suite's own row (so a suite whose row lacks P1 is safe) but the set term was satisfied by a Rooms
#                                                   licence when the suite's own P1 plan is off, and the rescue target was priced with an Entra ID P1 the downgrade does not take away.
#   080 standard path, Defender                     correct as written -- same catalogue fact; the path nets no Entra ID P1 (F3 and F1 keep it).
#   the survivor tests of all three (conjunct (B)), the Intune app-protection leg of 260, the Cloud PC prerequisites of 080     already the person's reading since PR #418 (RoomsLicencePersonalProvider).
#
# WHAT IS PINNED. (1) The census: where the whole-account set is still read in the three files, and that the Entra ID P1 reads go through the person's set; the catalogue fact the Defender rows rest on.
# (2) Per scenario, a PAIR of seats holding the same licences -- the account and its twin without the Rooms licence -- with the suite's own plan off (the regression) and on (the control), the
# Rooms licences with a P1 row (Pro, legacy Premium), without one (Standard), and a genuine user licence (EMS) beside the Rooms licence. (3) The room device of each pair: the same licences on a room
# mailbox get none of the three cards (160 owns the room), so the person's reading is never consulted for a room. (4) The owner rulings of 2026-11-22: 025's priced Teams Rooms Pro as one pair of seats,
# and scenario 110's pricing of the Conditional Access gap of an account whose only Entra ID P1 comes with a Teams Rooms licence (the account has the same gap as its twin without the Rooms licence).
# (5) The two findings of the review of that commit: scenario 110 does not take an account with no mailbox object for a known account (B1), and scenario 125 does not take a Teams Rooms licence for
# the supplier of a guest's Entra ID P1 (B2) -- the guest's replacement is priced without it, and the P1 appears once, in the compliance column.
#
# HOW THE SEATS ARE BUILT. The REAL Build-UserContext over synthetic lookups (contoso.com), the grid's own Base seat, Tenant block and trait property bags (tools/SeatSweep.Grid.psd1, read as data), the
# whole scenario set in its real order (Import-Scenarios / Invoke-Scenarios) and the real Build-UserRow. A plan switched off on a licence reaches the seat as a real run delivers it: SkuInventory's OWN
# builders make the flat set and the per-licence map from the licence's plan names. THE TWIN of a Rooms seat is the same seat without the Rooms licence: the account's licences and every plan setting
# the same. A test marked (control) passes on the code from before this change; it is there so the change cannot satisfy the regressions by deleting what must stay.
#
# REACH. The census reads code LINES (comment lines are dropped), so a read moved onto a line of another shape would escape it; the behavioural tests are the guard, the census says where to look.

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:rwaInventoryModule = Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -DisableNameChecking -PassThru
    $script:rwaRoot = (Resolve-Path "$PSScriptRoot\..").Path
    # The lane sentence of 125's guest card about the Entra ID P1 in Conditional Access scope, and the one it becomes (2026-11-22, review finding T1) where the P1 comes ONLY with a Teams Rooms licence and
    # scenario 110 therefore names it at Review and prices nothing. A guest card of such a seat is its twin's card but for that one sentence.
    $script:rwaLaneOld = 'The Entra ID P1 that Conditional Access scope requires is costed by the licensing-compliance assessment of this account.'
    $script:rwaLaneNew = 'The Entra ID P1 that Conditional Access scope requires is named, not priced, by the licensing-compliance assessment of this account until it is confirmed whether this account serves a Teams Rooms device.'
    # The instant every seat is built at: its sign-in dates are before it, so no seat turns dormant as the wall clock moves on.
    $script:rwaNow = [datetime]::new(2026, 11, 21, 0, 0, 0, [System.DateTimeKind]::Utc)
    # Helpers' catalogue and price state is built AFTER the imports (as the post-processors do), so every price reads what the shipped list says whatever ran before.
    $script:rwaSku = Initialize-SkuData -ScriptRoot $script:rwaRoot -WarningAction SilentlyContinue 6>$null
    $script:rwaScenarios = @(Import-Scenarios -Path (Join-Path $script:rwaRoot 'scenarios'))
    if ($script:rwaScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:rwaScenarios.Count)" }
    # The grid is past Import-PowerShellDataFile's size cap and loads only with the switch; the file is read as data and never run.
    $script:rwaGrid = Import-PowerShellDataFile -LiteralPath (Join-Path $script:rwaRoot 'tools\SeatSweep.Grid.psd1') -SkipLimitCheck
    $script:rwaMoneyColumn = 'Estimated Annual Savings (EUR)'
    $script:rwaRuns = @{}
    # Product wording the regressions deny; each use has a live control that still says it, so a reworded sentence turns the control red instead of making the regression vacuous.
    $script:rwaEntraSurvivorSentence = 'Another license on this account already provides Microsoft Entra ID P1'
    $script:rwaNettedP1Needle = 'Conditional Access \(Entra ID P1\)'

    # A deep copy of plain grid data (hashtables and arrays), so no seat reaches the grid's own object.
    function script:Copy-RwaPlain {
        param($Value)
        if ($Value -is [hashtable]) { $copy = @{}; foreach ($key in @($Value.Keys)) { $copy[$key] = Copy-RwaPlain -Value $Value[$key] }; return $copy }
        if ($Value -is [array]) { return , @(foreach ($item in $Value) { Copy-RwaPlain -Value $item }) }
        return $Value
    }

    # The two switched-off maps a real run builds, from SkuInventory's OWN helpers. $Off maps a held part number to the plan tokens switched off on THAT licence (the plan names equal the catalogue
    # tokens for the plans used here: Entra ID P1 is AAD_PREMIUM and Defender for Office 365 is ATP_ENTERPRISE).
    function script:Get-RwaOffMaps {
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
        $module = $script:rwaInventoryModule
        $planToId = & $module { param($namesArg, $suiteArg) Get-LoaPlanNameToStringIdMap -ServicePlanNames $namesArg -SuiteIncludes $suiteArg } $names.ToArray() $script:rwaSku.SuiteIncludes
        $offMap = & $module { param($assignedArg, $plansArg, $mapArg, $partsArg, $suiteArg) Get-LoaUserLicenseOffTokenMap -AssignedLicenses $assignedArg -SkuIdToServicePlans $plansArg -PlanNameToStringId $mapArg -SkuIdToPartNumber $partsArg -SuiteIncludes $suiteArg } $assigned.ToArray() $plansBySku $planToId $partBySku $script:rwaSku.SuiteIncludes
        $flatSet = & $module { param($assignedArg, $plansArg, $mapArg, $partsArg, $suiteArg) Get-LoaUserDisabledPlanSet -AssignedLicenses $assignedArg -SkuIdToServicePlans $plansArg -PlanNameToStringId $mapArg -SkuIdToPartNumber $partsArg -SuiteIncludes $suiteArg } $assigned.ToArray() $plansBySku $planToId $partBySku $script:rwaSku.SuiteIncludes
        # non-vacuity: SkuInventory's own maps record every token as switched off, on that licence and in the flat set
        foreach ($sku in @($Off.Keys)) {
            foreach ($token in @($Off[$sku])) {
                if (-not $flatSet.Contains($token)) { throw "SkuInventory's flat set does not record $token as switched off" }
                if (-not ($offMap.ContainsKey($sku) -and $offMap[$sku].Contains($token))) { throw "SkuInventory's per-licence map does not record $token as switched off on $sku" }
            }
        }
        return @{ OffMap = $offMap; Flat = $flatSet }
    }

    # One seat as the audit builds it: the REAL Build-UserContext over synthetic lookups (a UserMailbox, so the account is a person), then the grid's Base seat and each trait's property bag applied the
    # way the sweep worker applies them (a property assignment on the context), the tenant from the grid's own Tenant block with the Enterprise family. -Off gives the seat the two maps a real run
    # hands the scenarios (the flat set in the inventory and the tenant, the per-licence map in both). A trait that carries a worker op is refused: the plan settings of this file are -Off, stated by each test.
    function script:New-RwaSeat {
        param(
            [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Skus,
            [Parameter(Mandatory)][string]$Shape,
            [string[]]$ExtraTraits = @(),
            [hashtable]$Off = $null,
            [switch]$NoExchange,
            [hashtable]$CtxFields = @{},
            [hashtable]$TenantFields = @{}
        )
        $grid = $script:rwaGrid
        if (-not $grid.Shapes.ContainsKey($Shape)) { throw "the grid has no shape '$Shape'" }
        $traits = @($grid.Shapes[$Shape]) + @($ExtraTraits | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $upn = [string]$grid.Base.UPN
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
            LkpMailboxPrimarySmtp = @{}
        }
        $inventory.LkpUserObj[$upn] = [pscustomobject]@{ DisplayName = $upn; Department = 'Sales'; UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = '2020-01-15T00:00:00Z' }
        $inventory.UserLicenseMap[$upn] = ($Skus -join '; ')
        # Statement form: an if-EXPRESSION would enumerate a HashSet into a case-sensitive Object[].
        $inventory.UserDisabledPlansMap[$upn] = @()
        $maps = $null
        if ($null -ne $Off) {
            $maps = Get-RwaOffMaps -Skus $Skus -Off $Off
            $inventory.UserDisabledPlansMap[$upn] = $maps.Flat
            $inventory.UserLicenseOffTokensMap = @{ $upn = $maps.OffMap }
        }
        $inventory.LkpMailboxType[$upn] = 'UserMailbox'
        $inventory.LkpSignIn[$upn] = @{ lastSignInDateTime = '2026-11-01T00:00:00Z'; lastNonInteractiveSignInDateTime = '2026-11-01T00:00:00Z' }
        $lookups = @{ ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' }
        $lookups.Email[$upn] = [pscustomobject]@{ 'Send Count' = 50; 'Receive Count' = 100; 'Read Count' = 0 }
        $lookups.Mailbox[$upn] = [pscustomobject]@{ 'Storage Used (Byte)' = (1500 * 1MB); 'Item Count' = 10; 'Has Archive' = 'False' }
        $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -EntraData $entra -ExoData $exo -SkuData $script:rwaSku -Thresholds $thresholds -Now $script:rwaNow
        if ($null -eq $ctx) { throw "Build-UserContext returned no context for $upn" }
        if ([bool]$ctx.IsRoomOrEquipment) { throw 'the seat is a room or equipment mailbox before its traits; this file builds the room by trait' }
        foreach ($key in @($grid.Base.Keys)) {
            if ($null -eq $ctx.PSObject.Properties[$key]) { throw "UserContext has no property '$key' (grid Base)" }
            $ctx.$key = $grid.Base[$key]
        }
        $tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false } }
        foreach ($key in @($grid.Tenant.Keys)) { $tenant[$key] = Copy-RwaPlain -Value $grid.Tenant[$key] }
        $tenant.SkuData = $script:rwaSku
        $tenant.TenantFamily = 'Enterprise'
        $tenant.Lookups = @{ Activations = @{} }
        $tenant.UserLicenseOffTokensMap = @{}
        # A complete, empty DLP read: without one a move that removes the Exchange DLP right is held (audit finding 37).
        $tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
        if ($null -ne $maps) {
            $tenant.UserDisabledPlansMap = @{ $upn = $maps.Flat }
            $tenant.UserLicenseOffTokensMap = @{ $upn = $maps.OffMap }
        }
        # Microsoft 365 E5 without a call log is held over its Phone System (finding 32). These seats test what the Rooms license supplies, so
        # that plan is off on the suite.
        if ($Skus -contains 'SPE_E5') {
            $offEntry = @{}
            if ($tenant.UserLicenseOffTokensMap.ContainsKey($upn)) { foreach ($offSku in @($tenant.UserLicenseOffTokensMap[$upn].Keys)) { $offEntry[$offSku] = [string[]]@($tenant.UserLicenseOffTokensMap[$upn][$offSku]) } }
            $offEntry['SPE_E5'] = [string[]]@(@($offEntry['SPE_E5'] | Where-Object { $_ }) + 'MCOEV')
            $tenant.UserLicenseOffTokensMap = @{ $upn = $offEntry }
            if (-not $tenant.ContainsKey('UserDisabledPlansMap')) { $tenant.UserDisabledPlansMap = @{} }
        }
        foreach ($traitName in $traits) {
            if (-not $grid.Traits.ContainsKey($traitName)) { throw "the grid has no trait '$traitName'" }
            $bag = $grid.Traits[$traitName]
            foreach ($key in @($bag.Keys)) {
                if ($key.StartsWith('_')) { throw "trait '$traitName' carries the worker op '$key', which this file does not build (state a plan setting with -Off)" }
                if ($null -eq $ctx.PSObject.Properties[$key]) { throw "UserContext has no property '$key' (trait '$traitName')" }
                $ctx.$key = Copy-RwaPlain -Value $bag[$key]
            }
        }
        $ctx.SkuList = $Skus
        # A run without Exchange (-SkipEXO): none of the Exchange sweeps ran, so the account has no mailbox type, no recipient record and no shared or room flag, and the tenant says Exchange was not read.
        if ($NoExchange) {
            $ctx.MailboxType = ''; $ctx.MailboxLocation = 'Unknown'; $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
            $tenant.ExoConnected = $false; $tenant.ExoDataPopulated = $false
        }
        # Fields a test states outright, after the grid's own (the one place a test departs from the grid: say so in the test).
        foreach ($key in @($CtxFields.Keys)) {
            if ($null -eq $ctx.PSObject.Properties[$key]) { throw "UserContext has no property '$key' (-CtxFields)" }
            $ctx.$key = $CtxFields[$key]
        }
        foreach ($key in @($TenantFields.Keys)) { $tenant[$key] = $TenantFields[$key] }
        return @{ Ctx = $ctx; Tenant = $tenant; Inventory = $inventory }
    }

    # The whole scenario set in its real order, then the real row. A scenario that threw would read as "no card", so a thrown scenario fails the run here.
    function script:Invoke-RwaSet {
        param($Seat)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:rwaScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat, which would read as no card' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        return @{ Recs = $recs; Row = $row; Seat = $Seat; Ctx = $Seat.Ctx }
    }
    # A seat and its run, built once per key (several Its read the same twin).
    function script:Get-RwaRun {
        param([Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Skus, [Parameter(Mandatory)][string]$Shape, [string[]]$ExtraTraits = @(), [hashtable]$Off = $null, [switch]$NoExchange, [hashtable]$CtxFields = @{}, [hashtable]$TenantFields = @{})
        $offKey = if ($null -eq $Off) { '' } else { (@($Off.Keys | Sort-Object | ForEach-Object { "$_=" + (@($Off[$_]) -join ',') }) -join ';') }
        $fieldKey = { param($Table) (@($Table.Keys | Sort-Object | ForEach-Object { "$_=$($Table[$_])" }) -join ';') }
        $key = "$($Skus -join '+')|$Shape|$($ExtraTraits -join ',')|$offKey|nx=$([bool]$NoExchange)|ctx=$(& $fieldKey $CtxFields)|ten=$(& $fieldKey $TenantFields)"
        if (-not $script:rwaRuns.ContainsKey($key)) { $script:rwaRuns[$key] = Invoke-RwaSet (New-RwaSeat -Skus $Skus -Shape $Shape -ExtraTraits $ExtraTraits -Off $Off -NoExchange:$NoExchange -CtxFields $CtxFields -TenantFields $TenantFields) }
        return $script:rwaRuns[$key]
    }
    function script:Get-RwaCards {
        param($Recs, [string[]]$Tags)
        return , @($Recs | Where-Object { $_.Tag -in $Tags } | Sort-Object -Stable -Property Tag)
    }
    function script:Get-RwaFlagged {
        param($Rec)
        if ($null -ne $Rec.Metadata -and $Rec.Metadata.ContainsKey('FlaggedSkus')) { return (@($Rec.Metadata['FlaggedSkus']) -join ',') }
        return ''
    }
    function script:Get-RwaTexts {
        param($Recs)
        return (@($Recs | ForEach-Object { "$($_.Tag): $($_.Text)" }) -join ' | ')
    }
    # The annual price of a Rooms licence as the audit counts it (0 for a licence with no price row).
    function script:Get-RwaRoomsAnnual {
        param([string]$Rooms)
        return [math]::Round([decimal](Get-SkuMonthlyPrice $Rooms) * 12, 2)
    }
    # The row's money, asserted present and a [decimal] before its value (a [decimal] cast of a blank cell reads 0 and passes a typed-zero check).
    function script:Assert-RwaRow {
        param($Run, [decimal]$Amount, [string]$Where)
        $Run.Row.PSObject.Properties[$script:rwaMoneyColumn] | Should -Not -BeNullOrEmpty -Because "$Where : the row carries the '$($script:rwaMoneyColumn)' column"
        $Run.Row.$($script:rwaMoneyColumn) | Should -BeOfType ([decimal])
        $Run.Row.$($script:rwaMoneyColumn) | Should -Be $Amount -Because "$Where : the row books $($Run.Row.$($script:rwaMoneyColumn)) as '$($Run.Row.'Savings Breakdown')'"
    }
    # A seat reads like its twin: the same cards of the given tags, each with the same figure, confidence, tier, stamp and text, byte for byte.
    function script:Assert-RwaEqualsTwin {
        param($Run, $Twin, [string[]]$Tags, [string]$Where, [switch]$LaneToOld)
        $cards = Get-RwaCards -Recs $Run.Recs -Tags $Tags
        $twinCards = Get-RwaCards -Recs $Twin.Recs -Tags $Tags
        (@($cards | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly (@($twinCards | ForEach-Object { $_.Tag }) -join ',') -Because "$Where : the same cards as the twin without the Rooms licence -- $(Get-RwaTexts $Run.Recs)"
        for ($index = 0; $index -lt $cards.Count; $index++) {
            $card = $cards[$index]; $twinCard = $twinCards[$index]
            $card.Savings | Should -BeOfType ([decimal])
            $card.Savings | Should -Be ([decimal]$twinCard.Savings) -Because "$Where : $($card.Tag) books what the twin books"
            $card.Confidence | Should -BeExactly $twinCard.Confidence -Because "$Where : $($card.Tag) confidence"
            $card.Tier | Should -Be $twinCard.Tier -Because "$Where : $($card.Tag) tier"
            (Get-RwaFlagged $card) | Should -BeExactly (Get-RwaFlagged $twinCard) -Because "$Where : $($card.Tag) stamps what the twin stamps"
            # -LaneToOld: the run's card names the P1 as named, not priced (the P1 comes only with its Rooms licence); read as the twin's own sentence the two cards are equal word for word
            $cardText = if ($LaneToOld) { ([string]$card.Text).Replace($script:rwaLaneNew, $script:rwaLaneOld) } else { [string]$card.Text }
            $cardText | Should -BeExactly $twinCard.Text -Because "$Where : $($card.Tag) says what the twin says"
        }
    }
    # The one card of a tag, asserted: present once, a typed figure, its confidence.
    function script:Assert-RwaCard {
        param($Run, [string]$Tag, [decimal]$Amount, [string]$Confidence, [string]$Where)
        $cards = Get-RwaCards -Recs $Run.Recs -Tags @($Tag)
        $cards.Count | Should -Be 1 -Because "$Where : one $Tag card -- $(Get-RwaTexts $Run.Recs)"
        $cards[0].Savings | Should -BeOfType ([decimal])
        $cards[0].Savings | Should -Be $Amount -Because "$Where : the $Tag figure"
        $cards[0].Confidence | Should -BeExactly $Confidence -Because "$Where : the $Tag confidence"
        return $cards[0]
    }
    # The account's own set holds the Entra ID P1 of the Rooms licence (the input the old read took for the source), the twin's holds none (its suite's plan is off), the person's set holds none.
    function script:Assert-RwaRoomsOnlyP1 {
        param($Run, $Twin, [string]$Where)
        $Twin.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeFalse -Because "$Where : non-vacuity, the twin's own plan is switched off and nothing else supplies P1"
        $Run.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeTrue -Because "$Where : non-vacuity, the account's own set holds the P1 of the Rooms licence"
        (Get-LoaPersonalEffectiveSkuSet -Ctx $Run.Ctx -Tenant $Run.Seat.Tenant).Contains('AAD_PREMIUM') | Should -BeFalse -Because "$Where : the set of the licences that cover the account holds none"
    }

    # The held licences whose OWN row, minus what is switched off on THAT licence, still lists Entra ID P1. The account's set is a union over the licences, each row losing only what its own licence has
    # off (Get-LoaEffectiveSkuSet with the per-licence map), so the same call over one licence says which licences effectively supply the token. A Teams Rooms licence is not left out here: telling it
    # from a user licence is the caller's step (Test-SkuIsTeamsRoomsLicense).
    function script:Get-RwaEffectiveP1Bearers {
        param($Run)
        $tenant = $Run.Seat.Tenant
        $flat = $null
        if ($tenant.ContainsKey('UserDisabledPlansMap') -and $tenant.UserDisabledPlansMap -and $tenant.UserDisabledPlansMap.ContainsKey([string]$Run.Ctx.UPN)) { $flat = $tenant.UserDisabledPlansMap[[string]$Run.Ctx.UPN] }
        $perLicence = Get-LoaUserLicenseOffEntry -Ctx $Run.Ctx -Tenant $tenant
        $bearers = [System.Collections.Generic.List[string]]::new()
        foreach ($sku in @($Run.Ctx.SkuList)) {
            $own = Get-LoaEffectiveSkuSet -SkuList @($sku) -SuiteIncludes $script:rwaSku.SuiteIncludes -DisabledPlans $flat -LicenseOffTokens $perLicence
            if ($own.Contains('AAD_PREMIUM')) { $bearers.Add([string]$sku) }
        }
        return , $bearers.ToArray()
    }

    # The Conditional Access card of a Teams Rooms seat against its twin's (owner ruling 2026-11-22). Where the audit knows the account is no room device it is the SAME tag, tier, confidence, priority,
    # category, stamp and both figures as the card of the same account without the Rooms licence, and a text that is the twin's with the ONE Rooms sentence added; the caller reads -Cost from the price map.
    function script:Assert-RwaGapLikeTwin {
        param($Run, $Twin, [string]$Tag, [string]$Rooms, [decimal]$Cost, [string]$Where)
        $caTags = @('CA_COMPLIANCE', 'CA_MDO_COMBINED')
        $cards = Get-RwaCards -Recs $Run.Recs -Tags $caTags
        $cards.Count | Should -Be 1 -Because "$Where : one Conditional Access card -- $(Get-RwaTexts $Run.Recs)"
        $twinCards = Get-RwaCards -Recs $Twin.Recs -Tags $caTags
        $twinCards.Count | Should -Be 1 -Because "$Where : non-vacuity, the twin has its gap card -- $(Get-RwaTexts $Twin.Recs)"
        $card = $cards[0]; $twinCard = $twinCards[0]
        $card.Tag | Should -BeExactly $Tag -Because "$Where : the tag"
        $card.Tag | Should -BeExactly $twinCard.Tag -Because "$Where : the twin's tag"
        $card.Confidence | Should -BeExactly 'High' -Because "$Where : the gap is a finding, not a review"
        $card.Confidence | Should -BeExactly $twinCard.Confidence
        $card.Tier | Should -Be 3
        $card.Tier | Should -Be $twinCard.Tier
        $card.Priority | Should -Be 110 -Because "$Where : the scenario's own priority, not the informational band"
        $card.Priority | Should -Be ([int]$twinCard.Priority)
        $card.Category | Should -BeExactly $twinCard.Category
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be ([decimal]0) -Because "$Where : the card books no saving"
        $card.ComplianceCost | Should -BeOfType ([decimal])
        $card.ComplianceCost | Should -Be $Cost -Because "$Where : the figure of the price map"
        $card.ComplianceCost | Should -Be ([decimal]$twinCard.ComplianceCost) -Because "$Where : the twin's compliance cost"
        (Get-RwaFlagged $card) | Should -BeExactly (Get-RwaFlagged $twinCard)
        $sentence = "The only Entra ID P1 on the account comes with Teams Rooms licensing ($(Format-LicenseNameList -Skus @($Rooms))), which covers the room device and not this account. "
        ([regex]::Matches([string]$card.Text, [regex]::Escape($sentence))).Count | Should -Be 1 -Because "$Where : the Rooms sentence stands once -- $($card.Text)"
        ([string]$card.Text).Replace($sentence, '') | Should -BeExactly ([string]$twinCard.Text) -Because "$Where : the text is the twin's with that one sentence added"
        $column = 'Estimated Compliance Cost (EUR)'
        $Run.Row.PSObject.Properties[$column] | Should -Not -BeNullOrEmpty -Because "$Where : the row carries the '$column' column"
        $Run.Row.$column | Should -BeOfType ([decimal])
        $Run.Row.$column | Should -Be ([decimal]$Twin.Row.$column) -Because "$Where : the row books the twin's compliance cost"
        return $card
    }

    # The GUEST_REVIEW card of a run (scenario 125), asserted present once, its figure typed before any value is compared.
    function script:Get-Rwa125Card {
        param($Run, [string]$Where)
        $cards = Get-RwaCards -Recs $Run.Recs -Tags @('GUEST_REVIEW')
        $cards.Count | Should -Be 1 -Because "$Where : one GUEST_REVIEW card -- $(Get-RwaTexts $Run.Recs)"
        $cards[0].Savings | Should -BeOfType ([decimal])
        return $cards[0]
    }
    # What a guest card says about the licences it would buy instead, with the two sentences that name Entra ID P1 for another reason taken out: the note that Conditional Access scope requires it, and the
    # sentence that says the compliance assessment prices it. What is left names the P1 only where the replacement stack, the inversion sentence or the whole-account route does.
    function script:Get-Rwa125ReplacementText {
        param([string]$Text)
        # the lane sentence of the card names the P1 on purpose, in the form it has where 110 prices it and in the form it has where 110 names it at Review (2026-11-22); neither is a replacement leg
        return $Text.Replace('(requires Entra ID P1)', '').Replace($script:rwaLaneOld, '').Replace($script:rwaLaneNew, '')
    }
}

Describe 'The census -- where the three scenarios still read the account''s whole set, and the catalogue fact the Defender reads rest on' {
    It 'reads the account''s own set for the Defender token only; the Entra ID P1 reads go through the person''s set (260, 025, 080)' {
        $codeOf = {
            param([string]$Name)
            @(Get-Content -LiteralPath (Join-Path $script:rwaRoot "scenarios\$Name") | Where-Object { $_ -notmatch '^\s*#' })
        }
        $code260 = & $codeOf '260-BizPremiumSecurityWaste.ps1'
        $code025 = & $codeOf '025-NonHumanPremium.ps1'
        $code080 = & $codeOf '080-FrontlinePipeline.ps1'
        # non-vacuity: the census reads real code (the three files hold 264, 167 and 608 lines that are not comments)
        $code260.Count | Should -BeGreaterThan 200
        $code025.Count | Should -BeGreaterThan 120
        $code080.Count | Should -BeGreaterThan 450
        # the whole-account set is read on these lines only, and each names the Defender token (a read of any other token would be a new triage row)
        # (a member read, `.EffectiveSkuSet`: Helpers' Get-LoaPersonalEffectiveSkuSet is the person's reading and has no dot before its name)
        $read260 = @($code260 | Where-Object { $_ -match '\.EffectiveSkuSet\b' })
        $read025 = @($code025 | Where-Object { $_ -match '\.EffectiveSkuSet\b' })
        $read080 = @($code080 | Where-Object { $_ -match '\.EffectiveSkuSet\b' })
        $read260.Count | Should -Be 1 -Because (($read260 | ForEach-Object { $_.Trim() }) -join ' | ')
        $read025.Count | Should -Be 1 -Because (($read025 | ForEach-Object { $_.Trim() }) -join ' | ')
        $read080.Count | Should -Be 2 -Because (($read080 | ForEach-Object { $_.Trim() }) -join ' | ')
        foreach ($line in @($read260) + @($read025) + @($read080)) {
            $line | Should -Match 'ATP_ENTERPRISE' -Because "the whole-account set is read for the Defender token only: $($line.Trim())"
            $line | Should -Not -Match 'AAD_PREMIUM' -Because "no whole-account read of Entra ID P1 remains: $($line.Trim())"
        }
        # each Entra ID P1 read takes the person's set, and each file builds that set once from Helpers' reader
        @($code260 | Where-Object { $_ -match "\`$personalSet260\.Contains\('AAD_PREMIUM'\)" }).Count | Should -Be 1
        @($code025 | Where-Object { $_ -match "& \`$srcBundlesToken025 'AAD_PREMIUM' \`$personalSet025\b" }).Count | Should -Be 1
        @($code080 | Where-Object { $_ -match "\`$personalSet080\.Contains\('AAD_PREMIUM'\)" }).Count | Should -Be 1
        @($code260 | Where-Object { $_ -match '\$personalSet260 = Get-LoaPersonalEffectiveSkuSet -Ctx \$ctx -Tenant \$tenant' }).Count | Should -Be 1
        @($code025 | Where-Object { $_ -match '\$personalSet025 = Get-LoaPersonalEffectiveSkuSet -Ctx \$ctx -Tenant \$tenant' }).Count | Should -Be 1
        @($code080 | Where-Object { $_ -match '\$personalSet080 = Get-LoaPersonalEffectiveSkuSet -Ctx \$ctx -Tenant \$tenant' }).Count | Should -Be 1
    }

    It 'no Teams Rooms catalogue row carries Defender for Office 365, so the Defender reads cannot take a Rooms licence for the source; the rows that carry Entra ID P1 and Intune are the ones the triage names' {
        $rooms = @($script:rwaSku.SuiteIncludes.Keys | Where-Object { Test-SkuIsTeamsRoomsLicense -Sku $_ } | Sort-Object)
        $rooms.Count | Should -BeGreaterOrEqual 3 -Because 'non-vacuity: the catalogue has a row for Teams Rooms Pro, Standard and Premium'
        $rooms | Should -Contain 'Microsoft_Teams_Rooms_Pro'
        $rooms | Should -Contain 'MEETING_ROOM'
        $rooms | Should -Contain 'MTR_PREM'
        foreach ($sku in $rooms) {
            @($script:rwaSku.SuiteIncludes[$sku]) | Should -Not -Contain 'ATP_ENTERPRISE' -Because "$sku : a Rooms row that named Defender for Office 365 would make the Defender reads of 260, 025 and 080 a Rooms-licence read (a defect to triage)"
            @($script:rwaSku.SuiteIncludes[$sku]) | Should -Not -Contain 'EXCHANGE_ARCHIVE' -Because "$sku : scenario 125's census clears only the Entra ID P1 answer of a Teams Rooms licence, so a Rooms row that named an archive plan would be an archive read to triage"
            @($script:rwaSku.SuiteIncludes[$sku] | Where-Object { $_ -like 'EXCHANGE*' }).Count | Should -Be 0 -Because "$sku : no Rooms row names an Exchange plan, so holding one gives an account no mailbox -- the premise of review finding B1 on scenario 110's device predicate"
        }
        (Merge-UserCapabilities -SkuList ([string[]]@('Microsoft_Teams_Rooms_Pro')))['EntraIdTier'] | Should -Not -BeIn @('P1', 'P2') -Because 'Teams Rooms Pro has no capability profile: the Entra ID P1 of its row reaches scenario 125''s census through the token leg alone'
        @($script:rwaSku.SuiteIncludes['Microsoft_Teams_Rooms_Pro']) | Should -Contain 'AAD_PREMIUM'
        @($script:rwaSku.SuiteIncludes['MTR_PREM']) | Should -Contain 'AAD_PREMIUM'
        @($script:rwaSku.SuiteIncludes['MEETING_ROOM']) | Should -Not -Contain 'AAD_PREMIUM' -Because 'Teams Rooms Standard names Intune and no Entra ID P1: its seats are the control of every pair below'
        @($script:rwaSku.SuiteIncludes['MEETING_ROOM']) | Should -Contain 'INTUNE_A'
    }

    It '125''s supplier census takes the account''s own set from Helpers'' person reading (left $null when the context has none) and clears the Entra ID P1 answer of a Teams Rooms licence -- review finding B2' {
        $code125 = @(Get-Content -LiteralPath (Join-Path $script:rwaRoot 'scenarios\125-GuestReview.ps1') | Where-Object { $_ -notmatch '^\s*#' })
        # non-vacuity: the census reads real code (the file holds more than 500 lines that are not comments)
        $code125.Count | Should -BeGreaterThan 500
        # Five lines read the set: the census's own, (2026-11-22) the copy of the context that the classification review of a guest with an unplaced Teams Rooms licence hands the arms, whose set is the
        # person's reading of the account for the licences it keeps, and the three of the flag that says the P1 comes ONLY with a Teams Rooms licence (the account's whole set holds it, the copy's person set
        # does not), which compare the two on purpose. The census and the copy ask Helpers' reader and leave a context with no set at $null.
        $setReads = @($code125 | Where-Object { $_ -match '\.EffectiveSkuSet\b' })
        $setReads.Count | Should -Be 5 -Because (($setReads | ForEach-Object { $_.Trim() }) -join ' | ')
        $censusRead = @($setReads | Where-Object { $_ -match '\$guestEffSet125 = ' })
        $censusRead.Count | Should -Be 1 -Because (($setReads | ForEach-Object { $_.Trim() }) -join ' | ')
        $censusRead[0] | Should -Match '\$null -ne \$ctx\.EffectiveSkuSet' -Because 'a context that never built a set stays $null, which filters no token'
        $censusRead[0] | Should -Match '\$guestEffSet125 = Get-LoaPersonalEffectiveSkuSet -Ctx \$ctx -Tenant \$tenant'
        $copyRead = @($setReads | Where-Object { $_ -match '\$guestWithoutRooms125\.EffectiveSkuSet = ' })
        $copyRead.Count | Should -Be 1 -Because (($setReads | ForEach-Object { $_.Trim() }) -join ' | ')
        $copyRead[0] | Should -Match '\$null -ne \$ctx\.EffectiveSkuSet' -Because 'a null set stays null on the copy too'
        $copyRead[0] | Should -Match 'Get-LoaPersonalEffectiveSkuSet -Ctx \$ctx -Tenant \$tenant'
        $flagReads = @($setReads | Where-Object { $_ -notmatch '\$guestEffSet125 = ' -and $_ -notmatch '\$guestWithoutRooms125\.EffectiveSkuSet = ' })
        $flagReads.Count | Should -Be 3 -Because (($setReads | ForEach-Object { $_.Trim() }) -join ' | ')
        ($flagReads -join ' ') | Should -Match '\$null -ne \$guestWithoutRooms125\.EffectiveSkuSet' -Because 'both sets are asked, and a null on either side is no P1'
        ($flagReads -join ' ') | Should -Match '\$ctx\.EffectiveSkuSet\.Contains\(.AAD_PREMIUM.\)' -Because 'the account''s whole set is asked for the P1'
        ($flagReads -join ' ') | Should -Match '\$guestWithoutRooms125\.EffectiveSkuSet\.Contains\(.AAD_PREMIUM.\)' -Because 'and the person''s set the copy carries is asked for it too'
        @($code125 | Where-Object { $_ -match 'Test-SkuIsTeamsRoomsLicense' -and $_ -match '\$_sP1' }).Count | Should -Be 1 -Because 'the census clears the P1 answer of a Rooms licence once, ahead of the list it feeds'
    }
}

Describe 'Scenario 260 on a person holding Business Premium beside a Teams Rooms licence -- the downgrade reads the licences that cover the person (follow-up to PR #419, 2026-11-22)' {
    # Business Premium to Business Standard strips Entra ID P1 (any Conditional Access policy the person is in scope of relies on it) and Defender for Office 365. Where the person depends on either, its
    # replacement is netted out of the saving, unless the licence being removed never supplied it: Business Premium's own plan can be switched off. THE REGRESSION is that case beside Teams Rooms Pro
    # or the legacy Premium: the account's set held the P1 of the Rooms licence, the term read it as the source, no licence that covers the person survived, and on the shipped price list the netting
    # (Entra ID P1) exceeds the whole saving, so the card was withdrawn. The twin books it.

    It 'Business Premium''s own Entra ID P1 plan switched off beside <Rooms>: the card is the twin''s (<Where>, <Amount> at <Confidence>)' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Where = 'Conditional Access tenant-wide and a Defender policy in scope'; Shape = 'nonGuestActiveCaWideMdo'; Extra = @(); Amount = 55.56d; Confidence = 'Review' }
        @{ Rooms = 'MTR_PREM'; Where = 'Conditional Access tenant-wide and a Defender policy in scope'; Shape = 'nonGuestActiveCaWideMdo'; Extra = @(); Amount = 55.56d; Confidence = 'Review' }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Where = 'Conditional Access tenant-wide alone'; Shape = 'nonGuestActive'; Extra = @('caTenantWide'); Amount = 76.32d; Confidence = 'Medium' }
        @{ Rooms = 'MTR_PREM'; Where = 'Conditional Access tenant-wide alone'; Shape = 'nonGuestActive'; Extra = @('caTenantWide'); Amount = 76.32d; Confidence = 'Medium' }
    ) {
        $off = @{ 'SPB' = @('AAD_PREMIUM') }
        $label = "SPB (own Entra ID P1 off) + $Rooms, $Where"
        $run = Get-RwaRun -Skus @('SPB', $Rooms) -Shape $Shape -ExtraTraits $Extra -Off $off
        $twin = Get-RwaRun -Skus @('SPB') -Shape $Shape -ExtraTraits $Extra -Off $off
        Assert-RwaRoomsOnlyP1 -Run $run -Twin $twin -Where $label
        $run.Ctx.IsSharedMailbox | Should -BeFalse
        $run.Ctx.IsRoomOrEquipment | Should -BeFalse -Because "$label : a person's account"
        $run.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because "$label : a Conditional Access policy applies"
        $twinCard = Assert-RwaCard -Run $twin -Tag 'BIZ_PREMIUM_WASTE' -Amount $Amount -Confidence $Confidence -Where "$label (twin)"
        $twinCard.Text | Should -Not -Match ([regex]::Escape($script:rwaEntraSurvivorSentence)) -Because 'nothing else supplies P1 on the twin'
        $card = Assert-RwaCard -Run $run -Tag 'BIZ_PREMIUM_WASTE' -Amount $Amount -Confidence $Confidence -Where $label
        $card.Text | Should -Not -Match ([regex]::Escape($script:rwaEntraSurvivorSentence)) -Because "$label : a Rooms licence is not a licence that keeps the person's Entra ID P1"
        Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('BIZ_PREMIUM_WASTE') -Where $label
        Assert-RwaRow -Run $run -Amount $Amount -Where $label
    }

    It 'Business Premium''s own plan ON, <Rooms>: no card, as on the twin -- the P1 replacement exceeds the saving, which is the netting the plan-off twin does not owe (control)' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro' }
        @{ Rooms = 'MTR_PREM' }
        @{ Rooms = 'MEETING_ROOM' }
    ) {
        $label = "SPB + $Rooms, Conditional Access tenant-wide and a Defender policy in scope"
        $run = Get-RwaRun -Skus @('SPB', $Rooms) -Shape 'nonGuestActiveCaWideMdo'
        $twin = Get-RwaRun -Skus @('SPB') -Shape 'nonGuestActiveCaWideMdo'
        (Get-RwaCards -Recs $twin.Recs -Tags @('BIZ_PREMIUM_WASTE')).Count | Should -Be 0 -Because "$label : the twin's card is netted to nothing"
        (Get-RwaCards -Recs $run.Recs -Tags @('BIZ_PREMIUM_WASTE')).Count | Should -Be 0 -Because "$label : $(Get-RwaTexts $run.Recs)"
        Assert-RwaRow -Run $run -Amount ([decimal]0) -Where $label
        # non-vacuity: the silence is the Entra ID P1 netting -- the same seat with its own plan switched off books
        $offTwin = Get-RwaRun -Skus @('SPB') -Shape 'nonGuestActiveCaWideMdo' -Off @{ 'SPB' = @('AAD_PREMIUM') }
        $offCard = Assert-RwaCard -Run $offTwin -Tag 'BIZ_PREMIUM_WASTE' -Amount (55.56d) -Confidence 'Review' -Where "$label with its own P1 off (twin)"
        $offCard.Savings | Should -BeGreaterThan 0
    }

    It 'Teams Rooms Standard carries no Entra ID P1 in its row, so its seat reads as the twin with the plan off or on (control)' {
        foreach ($state in @(
                @{ Shape = 'nonGuestActiveCaWideMdo'; Extra = @(); Amount = 55.56d; Confidence = 'Review' }
                @{ Shape = 'nonGuestActive'; Extra = @('caTenantWide'); Amount = 76.32d; Confidence = 'Medium' }
            )) {
            $off = @{ 'SPB' = @('AAD_PREMIUM') }
            $label = "SPB (own Entra ID P1 off) + MEETING_ROOM, $($state.Shape) $($state.Extra -join ',')"
            $run = Get-RwaRun -Skus @('SPB', 'MEETING_ROOM') -Shape $state.Shape -ExtraTraits $state.Extra -Off $off
            $twin = Get-RwaRun -Skus @('SPB') -Shape $state.Shape -ExtraTraits $state.Extra -Off $off
            $run.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeFalse -Because "$label : non-vacuity, Standard supplies no P1"
            $null = Assert-RwaCard -Run $run -Tag 'BIZ_PREMIUM_WASTE' -Amount $state.Amount -Confidence $state.Confidence -Where $label
            Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('BIZ_PREMIUM_WASTE') -Where $label
            Assert-RwaRow -Run $run -Amount $state.Amount -Where $label
        }
    }

    It 'the Defender leg: Business Premium''s own Defender plan <State> beside <Rooms> reads as the twin, because no Rooms row carries Defender for Office 365 (<Amount> at <Confidence>)' -ForEach @(
        @{ State = 'on'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Off = $null; Amount = 55.56d; Confidence = 'Review' }
        @{ State = 'on'; Rooms = 'MTR_PREM'; Off = $null; Amount = 55.56d; Confidence = 'Review' }
        @{ State = 'on'; Rooms = 'MEETING_ROOM'; Off = $null; Amount = 55.56d; Confidence = 'Review' }
        @{ State = 'switched off'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Off = @{ 'SPB' = @('ATP_ENTERPRISE') }; Amount = 76.32d; Confidence = 'Medium' }
        @{ State = 'switched off'; Rooms = 'MTR_PREM'; Off = @{ 'SPB' = @('ATP_ENTERPRISE') }; Amount = 76.32d; Confidence = 'Medium' }
        @{ State = 'switched off'; Rooms = 'MEETING_ROOM'; Off = @{ 'SPB' = @('ATP_ENTERPRISE') }; Amount = 76.32d; Confidence = 'Medium' }
    ) {
        # a Defender policy in scope and no Conditional Access policy, so the Defender replacement alone decides the figure
        $label = "SPB (own Defender $State) + $Rooms, a Defender policy in scope"
        $run = Get-RwaRun -Skus @('SPB', $Rooms) -Shape 'nonGuestActive' -ExtraTraits @('mdo') -Off $Off
        $twin = Get-RwaRun -Skus @('SPB') -Shape 'nonGuestActive' -ExtraTraits @('mdo') -Off $Off
        $run.Ctx.EffectiveSkuSet.Contains('ATP_ENTERPRISE') | Should -Be ($null -eq $Off) -Because "$label : the account's own set holds Defender for Office 365 only through Business Premium's own plan"
        $null = Assert-RwaCard -Run $twin -Tag 'BIZ_PREMIUM_WASTE' -Amount $Amount -Confidence $Confidence -Where "$label (twin)"
        $null = Assert-RwaCard -Run $run -Tag 'BIZ_PREMIUM_WASTE' -Amount $Amount -Confidence $Confidence -Where $label
        Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('BIZ_PREMIUM_WASTE') -Where $label
        Assert-RwaRow -Run $run -Amount $Amount -Where $label
    }

    It 'a genuine user licence still counts: Business Premium with its P1 off beside EMS says another licence provides Entra ID P1, and a Rooms licence beside both changes nothing (control)' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro' }
        @{ Rooms = 'MTR_PREM' }
    ) {
        $off = @{ 'SPB' = @('AAD_PREMIUM') }
        $label = "SPB (own Entra ID P1 off) + EMS + $Rooms"
        $twin = Get-RwaRun -Skus @('SPB', 'EMS') -Shape 'nonGuestActiveCaWideMdo' -Off $off
        $twinCard = Assert-RwaCard -Run $twin -Tag 'BIZ_PREMIUM_WASTE' -Amount (55.56d) -Confidence 'Review' -Where "$label (twin: SPB + EMS)"
        $twinCard.Text | Should -Match ([regex]::Escape($script:rwaEntraSurvivorSentence)) -Because 'the live wording the Rooms regressions deny: EMS is a user licence that stays'
        $run = Get-RwaRun -Skus @('SPB', 'EMS', $Rooms) -Shape 'nonGuestActiveCaWideMdo' -Off $off
        $null = Assert-RwaCard -Run $run -Tag 'BIZ_PREMIUM_WASTE' -Amount (55.56d) -Confidence 'Review' -Where $label
        Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('BIZ_PREMIUM_WASTE') -Where $label
        Assert-RwaRow -Run $run -Amount (55.56d) -Where $label
    }
}

Describe 'Scenario 025 on a shared mailbox holding a premium suite beside a Teams Rooms licence -- the switch to Exchange Online (Plan 2) nets the P1 only the mailbox''s own licences supply (follow-up to PR #419, 2026-11-22)' {
    # The card replaces the account's whole priced stack with Exchange Online (Plan 2), which carries no Entra ID P1: where the mailbox is in Conditional Access scope the replacement is netted, if the
    # suite supplies the P1. A shared mailbox is no room device, so (owner ruling 2026-11-21) the P1 in a Rooms row is not the mailbox's and no Rooms licence is read as keeping it -- the settled
    # controls below. THE REGRESSION is the same shape as 260, and wider because this scenario has no source-row term: a suite that supplies NO P1 -- its own plan switched off, or a row that names none
    # (Office 365 E3) -- beside a Rooms licence, where the account's set held the Rooms licence's P1 and the card netted a replacement for a P1 the switch does not take away. The unpriced Premium is
    # outside the card's claim and stays on the account; the priced Pro is inside the figure.

    It 'a suite that supplies no Entra ID P1 (<Why>) beside the unpriced <Rooms>: the figure and the card are the twin''s (<Base>, <Amount>)' -ForEach @(
        @{ Base = 'SPE_E3'; Rooms = 'MTR_PREM'; Off = @{ 'SPE_E3' = @('AAD_PREMIUM') }; Why = 'its own plan switched off'; Amount = 372.48d }
        @{ Base = 'SPE_E5'; Rooms = 'MTR_PREM'; Off = @{ 'SPE_E5' = @('AAD_PREMIUM') }; Why = 'its own plan switched off'; Amount = 628.92d }
        @{ Base = 'ENTERPRISEPACK'; Rooms = 'MTR_PREM'; Off = $null; Why = 'its row names none, Office 365 E3'; Amount = 227.4d }
    ) {
        $label = "$Base ($Why) + $Rooms, shared mailbox, a Conditional Access policy in scope"
        $run = Get-RwaRun -Skus @($Base, $Rooms) -Shape 'nonGuestSharedMbxBigCaMdo' -Off $Off
        $twin = Get-RwaRun -Skus @($Base) -Shape 'nonGuestSharedMbxBigCaMdo' -Off $Off
        $run.Ctx.IsSharedMailbox | Should -BeTrue -Because "$label : a shared mailbox"
        $run.Ctx.IsRoomOrEquipment | Should -BeFalse -Because "$label : not a room device"
        $run.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because "$label : a policy is in scope"
        (Get-SkuMonthlyPrice $Rooms) | Should -Be 0 -Because "$label : non-vacuity, the Premium has no price row, so it stays outside the card's claim and in its pool of licences that stay"
        Assert-RwaRoomsOnlyP1 -Run $run -Twin $twin -Where $label
        $twinCard = Assert-RwaCard -Run $twin -Tag 'NON_HUMAN_PREMIUM' -Amount $Amount -Confidence 'High' -Where "$label (twin)"
        $twinCard.Text | Should -Not -Match $script:rwaNettedP1Needle -Because 'the twin nets no P1: its suite supplies none'
        $card = Assert-RwaCard -Run $run -Tag 'NON_HUMAN_PREMIUM' -Amount $Amount -Confidence 'High' -Where $label
        $card.Text | Should -Not -Match $script:rwaNettedP1Needle -Because "$label : the switch takes no P1 away, so none is netted -- $($card.Text)"
        Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('NON_HUMAN_PREMIUM') -Where $label
        Assert-RwaRow -Run $run -Amount $Amount -Where $label
    }

    It 'a suite that supplies no Entra ID P1 (<Why>) beside the priced <Rooms>: the card books the twin''s figure plus the Rooms licence''s own price, and nets no P1 (<Base>)' -ForEach @(
        @{ Base = 'SPE_E3'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Off = @{ 'SPE_E3' = @('AAD_PREMIUM') }; Why = 'its own plan switched off'; TwinAmount = 372.48d }
        @{ Base = 'SPE_E5'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Off = @{ 'SPE_E5' = @('AAD_PREMIUM') }; Why = 'its own plan switched off'; TwinAmount = 628.92d }
        @{ Base = 'ENTERPRISEPACK'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Off = $null; Why = 'its row names none, Office 365 E3'; TwinAmount = 227.4d }
    ) {
        $label = "$Base ($Why) + $Rooms, shared mailbox, a Conditional Access policy in scope"
        $roomsAnnual = Get-RwaRoomsAnnual -Rooms $Rooms
        $roomsAnnual | Should -Be (416.4d) -Because 'non-vacuity: Teams Rooms Pro is priced (34.70 a month), so it is inside the whole-account figure the card books'
        $run = Get-RwaRun -Skus @($Base, $Rooms) -Shape 'nonGuestSharedMbxBigCaMdo' -Off $Off
        $twin = Get-RwaRun -Skus @($Base) -Shape 'nonGuestSharedMbxBigCaMdo' -Off $Off
        Assert-RwaRoomsOnlyP1 -Run $run -Twin $twin -Where $label
        $twinCard = Assert-RwaCard -Run $twin -Tag 'NON_HUMAN_PREMIUM' -Amount $TwinAmount -Confidence 'High' -Where "$label (twin)"
        $card = Assert-RwaCard -Run $run -Tag 'NON_HUMAN_PREMIUM' -Amount ($TwinAmount + $roomsAnnual) -Confidence 'High' -Where $label
        $card.Text | Should -Not -Match $script:rwaNettedP1Needle -Because "$label : the Rooms licence's P1 is not the mailbox's, so no replacement is netted -- $($card.Text)"
        $card.Text | Should -Match 'Microsoft Teams Rooms Pro' -Because "$label : the card still names the priced Rooms licence among the licences its figure assumes removed (a spend question: what the account pays for)"
        (Get-RwaFlagged $card) | Should -BeExactly ((Get-RwaFlagged $twinCard) + ',' + $Rooms) -Because "$label : the stamp claims every priced licence the figure holds"
        $card.Confidence | Should -BeExactly $twinCard.Confidence
        $card.Tier | Should -Be $twinCard.Tier
        Assert-RwaRow -Run $run -Amount ($TwinAmount + $roomsAnnual) -Where $label
    }

    It 'Teams Rooms Standard carries no Entra ID P1 in its row: with the suite''s P1 off the card is the twin''s plus the Standard licence''s own price (control)' {
        $off = @{ 'SPE_E3' = @('AAD_PREMIUM') }
        $label = 'SPE_E3 (own Entra ID P1 off) + MEETING_ROOM, shared mailbox, a Conditional Access policy in scope'
        $roomsAnnual = Get-RwaRoomsAnnual -Rooms 'MEETING_ROOM'
        $roomsAnnual | Should -Be ([decimal]342.00) -Because 'non-vacuity: Teams Rooms Standard is priced (28.50 a month)'
        $run = Get-RwaRun -Skus @('SPE_E3', 'MEETING_ROOM') -Shape 'nonGuestSharedMbxBigCaMdo' -Off $off
        $twin = Get-RwaRun -Skus @('SPE_E3') -Shape 'nonGuestSharedMbxBigCaMdo' -Off $off
        $run.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeFalse -Because "$label : non-vacuity, Standard supplies no P1"
        $card = Assert-RwaCard -Run $run -Tag 'NON_HUMAN_PREMIUM' -Amount (372.48d + $roomsAnnual) -Confidence 'High' -Where $label
        $card.Text | Should -Not -Match $script:rwaNettedP1Needle
        Assert-RwaRow -Run $run -Amount (372.48d + $roomsAnnual) -Where $label
        (Get-RwaCards -Recs $twin.Recs -Tags @('NON_HUMAN_PREMIUM'))[0].Savings | Should -Be (372.48d)
    }

    It 'THE SETTLED CONTROLS: <Base> beside the unpriced Teams Rooms Premium nets the Entra ID P1 replacement with a Conditional Access policy in scope (<WithCa>) and none with Conditional Access collected and the mailbox outside it (<WithoutCa>) (control)' -ForEach @(
        @{ Base = 'SPE_E3'; WithCa = 295.56d; WithoutCa = 372.48d }
        @{ Base = 'SPE_E5'; WithCa = [decimal]552.00; WithoutCa = 628.92d }
    ) {
        $rooms = 'MTR_PREM'
        $p1Annual = [math]::Round([decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM') * 12, 2)
        $p1Annual | Should -Be (76.92d) -Because '6.41 x 12, from the live price map'
        foreach ($state in @(
                @{ Shape = 'nonGuestSharedMbxBigCaMdo'; Amount = $WithCa; InScope = $true }
                @{ Shape = 'nonGuestSharedMbxBigMdo'; Amount = $WithoutCa; InScope = $false }
            )) {
            $label = "$Base + $rooms, shared mailbox, Conditional Access $(if ($state.InScope) { 'in scope' } else { 'collected, the mailbox outside it' })"
            $run = Get-RwaRun -Skus @($Base, $rooms) -Shape $state.Shape
            $twin = Get-RwaRun -Skus @($Base) -Shape $state.Shape
            $card = Assert-RwaCard -Run $run -Tag 'NON_HUMAN_PREMIUM' -Amount $state.Amount -Confidence 'High' -Where $label
            if ($state.InScope) { $card.Text | Should -Match $script:rwaNettedP1Needle -Because "$label : the replacement is netted and the card says so" }
            else { $card.Text | Should -Not -Match 'Conditional Access' -Because "$label : no Conditional Access dependency is owed" }
            Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('NON_HUMAN_PREMIUM') -Where $label
            Assert-RwaRow -Run $run -Amount $state.Amount -Where $label
        }
        ($WithoutCa - $WithCa) | Should -Be $p1Annual -Because 'across the two seats the whole difference is the Entra ID P1 replacement'
    }

    It 'the suite''s own plan ON beside the priced <Rooms>: the P1 replacement is netted exactly as on the twin, and the figure moves by the Rooms licence''s own price alone (<Base>, <Scope>) (control)' -ForEach @(
        @{ Base = 'SPE_E3'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Scope = 'a Conditional Access policy in scope'; Shape = 'nonGuestSharedMbxBigCaMdo'; InScope = $true }
        @{ Base = 'SPE_E3'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Scope = 'Conditional Access collected, the mailbox outside it'; Shape = 'nonGuestSharedMbxBigMdo'; InScope = $false }
        @{ Base = 'SPE_E3'; Rooms = 'MEETING_ROOM'; Scope = 'a Conditional Access policy in scope'; Shape = 'nonGuestSharedMbxBigCaMdo'; InScope = $true }
        @{ Base = 'SPE_E5'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Scope = 'a Conditional Access policy in scope'; Shape = 'nonGuestSharedMbxBigCaMdo'; InScope = $true }
    ) {
        $label = "$Base + $Rooms, shared mailbox, $Scope"
        $roomsAnnual = Get-RwaRoomsAnnual -Rooms $Rooms
        $run = Get-RwaRun -Skus @($Base, $Rooms) -Shape $Shape
        $twin = Get-RwaRun -Skus @($Base) -Shape $Shape
        $twinCard = (Get-RwaCards -Recs $twin.Recs -Tags @('NON_HUMAN_PREMIUM'))[0]
        $card = Assert-RwaCard -Run $run -Tag 'NON_HUMAN_PREMIUM' -Amount ([decimal]$twinCard.Savings + $roomsAnnual) -Confidence 'High' -Where $label
        ($card.Text -match $script:rwaNettedP1Needle) | Should -Be $InScope -Because "$label : the P1 replacement is netted exactly when a policy is in scope, as on the twin -- $($card.Text)"
        ($twinCard.Text -match $script:rwaNettedP1Needle) | Should -Be $InScope -Because "$label : the twin's own reading"
        Assert-RwaRow -Run $run -Amount ([decimal]$twinCard.Savings + $roomsAnnual) -Where $label
    }

    It 'the Defender leg: the suite''s own Defender plan switched off beside <Rooms> books the twin''s figure plus the Rooms licence''s own price, because no Rooms row carries Defender for Office 365 (SPE_E3, a Conditional Access policy in scope)' -ForEach @(
        @{ Rooms = 'MTR_PREM' }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro' }
        @{ Rooms = 'MEETING_ROOM' }
    ) {
        $off = @{ 'SPE_E3' = @('ATP_ENTERPRISE') }
        $label = "SPE_E3 (own Defender off) + $Rooms, shared mailbox, a Conditional Access policy in scope"
        $roomsAnnual = Get-RwaRoomsAnnual -Rooms $Rooms
        $run = Get-RwaRun -Skus @('SPE_E3', $Rooms) -Shape 'nonGuestSharedMbxBigCaMdo' -Off $off
        $twin = Get-RwaRun -Skus @('SPE_E3') -Shape 'nonGuestSharedMbxBigCaMdo' -Off $off
        $twin.Ctx.EffectiveSkuSet.Contains('ATP_ENTERPRISE') | Should -BeFalse -Because "$label : non-vacuity, the twin's own Defender plan is off"
        $run.Ctx.EffectiveSkuSet.Contains('ATP_ENTERPRISE') | Should -BeFalse -Because "$label : the Rooms licence supplies no Defender for Office 365"
        $twinCard = Assert-RwaCard -Run $twin -Tag 'NON_HUMAN_PREMIUM' -Amount (316.32d) -Confidence 'High' -Where "$label (twin)"
        $card = Assert-RwaCard -Run $run -Tag 'NON_HUMAN_PREMIUM' -Amount (316.32d + $roomsAnnual) -Confidence 'High' -Where $label
        $card.Text | Should -Not -Match 'Defender for Office 365 \(MDO P1\)' -Because "$label : no Defender replacement is netted on the twin, so none on the seat -- $($card.Text)"
        Assert-RwaRow -Run $run -Amount (316.32d + $roomsAnnual) -Where $label
    }
}

Describe 'Owner ruling 2026-11-22 on scenario 025''s priced Teams Rooms Pro -- the deciding question is whether the proposed change removes VALID Entra ID P1 coverage from the mailbox, and a device-scoped P1 never covered a shared mailbox' {
    # THE RULING (owner, 2026-11-22; it settles the one design choice the follow-up to PR #419 made for 025). Scenario 025 replaces the account's whole priced stack with Exchange Online (Plan 2), so a priced
    # Teams Rooms licence counts toward the spend the card removes. Whether the switch owes a Conditional Access (Entra ID P1) replacement is a different question: does it remove VALID P1 coverage from this
    # mailbox. The P1 in a Rooms row is device-scoped (owner ruling 2026-11-21), so on a shared mailbox it was never valid coverage and removing the Rooms licence creates no P1 replacement cost; the P1 of the
    # suite itself is valid coverage, so removing the suite does. The pair, each seat a shared mailbox with a Conditional Access policy in scope:
    #   (i)  SPE_E3 with its OWN Entra ID P1 plan switched off + the PRICED Microsoft_Teams_Rooms_Pro. SPE_E3's row lists Entra ID P1 and the plan switch takes it away, so the Rooms licence is the only
    #        licence that effectively supplies it; it is device-scoped, so the figure is the twin's plus the Rooms licence's own price and nothing is netted for P1.
    #   (ii) the positive control, SPE_E3 with its P1 ON + the unpriced legacy Premium: the suite's own P1 is valid coverage, the switch removes it, and the replacement IS deducted and named.
    # The settled controls and the priced-Pro Its of the Describe above assert the same figures; this Describe adds what they do not: the licence-by-licence reading of who supplies the P1, the sentence that
    # says what is netted, and the card of the mailbox's own Conditional Access licensing gap. That gap is a different statement from the savings figure and is kept apart from it: scenario 110 prices it
    # as it prices the same mailbox without the Rooms licence (owner ruling of the same day, pinned in the Describe below), and no figure of 025 is reduced by it.

    It 'fixture (i), SPE_E3 with its own Entra ID P1 plan off beside the priced Microsoft_Teams_Rooms_Pro: Rooms Pro is the only licence that effectively supplies Entra ID P1, so the switch removes no valid P1 coverage -- 788.88, no P1 replacement in the figure or the text, Rooms Pro in the stamp' {
        $rooms = 'Microsoft_Teams_Rooms_Pro'
        $off = @{ 'SPE_E3' = @('AAD_PREMIUM') }
        $label = 'SPE_E3 (own Entra ID P1 off) + Microsoft_Teams_Rooms_Pro, shared mailbox, a Conditional Access policy in scope'
        $run = Get-RwaRun -Skus @('SPE_E3', $rooms) -Shape 'nonGuestSharedMbxBigCaMdo' -Off $off
        $twin = Get-RwaRun -Skus @('SPE_E3') -Shape 'nonGuestSharedMbxBigCaMdo' -Off $off
        $run.Ctx.IsSharedMailbox | Should -BeTrue -Because "$label : a shared mailbox"
        $run.Ctx.IsRoomOrEquipment | Should -BeFalse -Because "$label : not a room device"
        $run.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because "$label : a policy is in scope"
        # who supplies Entra ID P1, licence by licence: both rows list it, the plan switch takes SPE_E3's away, so the Rooms licence is the only effective bearer
        (@($script:rwaSku.SuiteIncludes['SPE_E3']) -contains 'AAD_PREMIUM') | Should -BeTrue -Because 'non-vacuity: the SPE_E3 row lists Entra ID P1, so it is the plan switch that takes it away'
        (@($script:rwaSku.SuiteIncludes[$rooms]) -contains 'AAD_PREMIUM') | Should -BeTrue -Because 'non-vacuity: the Teams Rooms Pro row lists Entra ID P1'
        Test-SkuIsTeamsRoomsLicense -Sku $rooms | Should -BeTrue -Because 'non-vacuity: Teams Rooms Pro is a Rooms licence, a device licence on this account'
        $bearers = Get-RwaEffectiveP1Bearers -Run $run
        ($bearers -join ',') | Should -BeExactly $rooms -Because "$label : the only held licence that effectively supplies Entra ID P1 is the Rooms licence"
        # so removing the Rooms licence removes no valid P1 coverage: nothing is netted for P1, in the figure or in the text
        $roomsAnnual = Get-RwaRoomsAnnual -Rooms $rooms
        $roomsAnnual | Should -Be (416.4d) -Because 'non-vacuity: Teams Rooms Pro is priced (34.70 a month), so it counts toward the spend removed'
        $twinCard = Assert-RwaCard -Run $twin -Tag 'NON_HUMAN_PREMIUM' -Amount (372.48d) -Confidence 'High' -Where "$label (twin)"
        $card = Assert-RwaCard -Run $run -Tag 'NON_HUMAN_PREMIUM' -Amount (788.88d) -Confidence 'High' -Where $label
        ([decimal]$card.Savings - [decimal]$twinCard.Savings) | Should -Be $roomsAnnual -Because "$label : the whole difference from the twin is the Rooms licence's own price, so no P1 replacement is deducted"
        $card.Text | Should -Not -Match $script:rwaNettedP1Needle -Because "$label : no Conditional Access (Entra ID P1) replacement is named -- $($card.Text)"
        $card.Text | Should -Match 'does not include Defender for Office 365 coverage \(MDO P1\)' -Because "$label : the netting sentence names Defender alone -- $($card.Text)"
        $card.Text | Should -Match 'Microsoft Teams Rooms Pro' -Because "$label : the card names the priced Rooms licence among the licences the figure assumes removed"
        (Get-RwaFlagged $card) | Should -BeExactly "SPE_E3,$rooms" -Because "$label : the stamp claims the Rooms licence"
        Assert-RwaRow -Run $run -Amount (788.88d) -Where $label
    }

    It 'the positive control (ii), SPE_E3 with its own Entra ID P1 plan ON beside the unpriced Teams Rooms Premium: the suite''s P1 is valid coverage, so the switch removes it -- 295.56, the replacement (76.92) is deducted and the card names it (control)' {
        $rooms = 'MTR_PREM'
        $label = 'SPE_E3 (own Entra ID P1 on) + MTR_PREM, shared mailbox, a Conditional Access policy in scope'
        $run = Get-RwaRun -Skus @('SPE_E3', $rooms) -Shape 'nonGuestSharedMbxBigCaMdo'
        $outside = Get-RwaRun -Skus @('SPE_E3', $rooms) -Shape 'nonGuestSharedMbxBigMdo'
        $p1Annual = [math]::Round([decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM') * 12, 2)
        $p1Annual | Should -Be (76.92d) -Because '6.41 x 12, from the live price map'
        $run.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because "$label : a policy is in scope"
        $outside.Ctx.CaPolicies | Should -BeNullOrEmpty -Because "$label : the twin seat has the mailbox outside Conditional Access"
        # valid coverage: the suite's own plan is on, so a USER licence supplies Entra ID P1 to the mailbox; the Rooms licence's P1 is the device's
        $bearers = Get-RwaEffectiveP1Bearers -Run $run
        (@($bearers | Where-Object { -not (Test-SkuIsTeamsRoomsLicense -Sku $_) }) -join ',') | Should -BeExactly 'SPE_E3' -Because "$label : the suite is the user licence that supplies Entra ID P1"
        (Get-LoaPersonalEffectiveSkuSet -Ctx $run.Ctx -Tenant $run.Seat.Tenant).Contains('AAD_PREMIUM') | Should -BeTrue -Because "$label : the licences that cover the mailbox hold Entra ID P1"
        $card = Assert-RwaCard -Run $run -Tag 'NON_HUMAN_PREMIUM' -Amount (295.56d) -Confidence 'High' -Where $label
        $outsideCard = Assert-RwaCard -Run $outside -Tag 'NON_HUMAN_PREMIUM' -Amount (372.48d) -Confidence 'High' -Where "$label, the mailbox outside Conditional Access"
        ([decimal]$outsideCard.Savings - [decimal]$card.Savings) | Should -Be $p1Annual -Because "$label : the whole difference between the two seats is the Entra ID P1 replacement"
        $card.Text | Should -Match 'does not include Conditional Access \(Entra ID P1\) and Defender for Office 365 coverage \(MDO P1\)' -Because "$label : the replacement is named -- $($card.Text)"
        $outsideCard.Text | Should -Not -Match $script:rwaNettedP1Needle -Because "$label : no Conditional Access dependency is owed outside its scope"
        Assert-RwaRow -Run $run -Amount (295.56d) -Where $label
    }

    It 'the mailbox''s own Conditional Access licensing gap is priced on a card of its own, apart from the savings: the fixture books the gap as its twin does (CA_COMPLIANCE at High, the P1 priced) beside 025''s card, which is unchanged at 788.88' {
        $off = @{ 'SPE_E3' = @('AAD_PREMIUM') }
        $rooms = 'Microsoft_Teams_Rooms_Pro'
        $p1Annual = [math]::Round([decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM') * 12, 2)
        $run = Get-RwaRun -Skus @('SPE_E3', $rooms) -Shape 'nonGuestSharedMbxBigCaMdo' -Off $off
        $twin = Get-RwaRun -Skus @('SPE_E3') -Shape 'nonGuestSharedMbxBigCaMdo' -Off $off
        Assert-RwaRoomsOnlyP1 -Run $run -Twin $twin -Where 'the ruling fixture'
        # 025: its figure, stamp and text do not move
        $card = Assert-RwaCard -Run $run -Tag 'NON_HUMAN_PREMIUM' -Amount (788.88d) -Confidence 'High' -Where 'the ruling fixture'
        (Get-RwaFlagged $card) | Should -BeExactly "SPE_E3,$rooms" -Because 'the stamp claims the Rooms licence'
        $card.Text | Should -Not -Match $script:rwaNettedP1Needle -Because 'no P1 replacement is netted in 025''s card'
        ([decimal]$card.Savings - [decimal](Get-RwaCards -Recs $twin.Recs -Tags @('NON_HUMAN_PREMIUM'))[0].Savings) | Should -Be (Get-RwaRoomsAnnual -Rooms $rooms) -Because '788.88 is the twin''s 372.48 plus the Rooms licence''s own price: the gap''s P1 is deducted nowhere'
        # the gap: the twin's card plus the Rooms sentence, priced from the price map
        $null = Assert-RwaGapLikeTwin -Run $run -Twin $twin -Tag 'CA_COMPLIANCE' -Rooms $rooms -Cost $p1Annual -Where 'the ruling fixture'
        # the row: the savings column is 025's figure alone and the compliance column the gap's, each in its own field
        Assert-RwaRow -Run $run -Amount (788.88d) -Where 'the ruling fixture'
        $run.Row.'Estimated Compliance Cost (EUR)' | Should -BeOfType ([decimal])
        $run.Row.'Estimated Compliance Cost (EUR)' | Should -Be $p1Annual -Because 'the P1 is the compliance cost of the account''s own gap'
        $run.Row.'Savings Breakdown' | Should -Match '^NON_HUMAN_PREMIUM=' -Because 'the savings breakdown lists the card that books'
        $run.Row.'Savings Breakdown' | Should -Not -Match 'CA_COMPLIANCE' -Because 'the gap card books no saving'
    }
}

Describe 'Scenario 110 prices the Conditional Access gap of an account whose only Entra ID P1 comes with a Teams Rooms licence exactly as it prices the same account without the Rooms licence -- owner ruling 2026-11-22' {
    # THE RULING (owner, 2026-11-22). When the audit knows the account is not a room device, scenario 110 prices its Conditional Access gap as it prices the same account without the Rooms licence. A Teams
    # Rooms licence is a DEVICE licence: its P1 covers a room device's sign-ins and nobody else's, so a Rooms licence alone is neither P1 for the account nor a reason to doubt who the account is. The audit
    # KNOWS only when it read the account's mailbox type (a person, a shared mailbox); it CANNOT tell when no Exchange sweep ran, when the sweep did not return the account, when the account has no
    # mailbox object (review finding B1, pinned below) or when the mailbox is on-premises -- there the Review card of PR #419 stays, P1 withheld. The card a known account gets is the twin's, through 110's own P1 path (same tag, tier,
    # confidence, priority, category and compliance cost, the price map's figure), with ONE sentence added that names the Rooms licence and says it covers the room device and not this account. The gap
    # is the account's EXISTING gap: removing a Rooms licence creates none, so no saving of 025, 260 or 080 is reduced by it and its figure is in the compliance column only. Every cost suppression of
    # 110 still applies and is pinned below with a Rooms licence present: the room exit, a disabled licensed account, the guest ratio rule, the risk-policy rule (P2 covers P1), a verified empty scope,
    # genuine user P1 and P2, an unentitled mailbox (the Defender legs' cost and Review); a removal another card books (BF-030) is pinned in RoomsFollowupsGapsAndPlan.Tests.ps1, and the unlicensed rule
    # (no compliance cost, its own category) cannot meet a Rooms licence, which makes an account licensed, so its control stands alone here.

    BeforeAll {
        $script:rwaP1Annual = [math]::Round([decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM') * 12, 2)
        $script:rwaMdoAnnual = [math]::Round([decimal](Get-SkuMonthlyPrice 'ATP_ENTERPRISE') * 12, 2)
        $script:rwaP2Annual = [math]::Round([decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM_P2') * 12, 2)
        $script:rwaComplianceColumn = 'Estimated Compliance Cost (EUR)'
    }

    It 'the premises: the three annual figures are the price map''s (Entra ID P1 76.92, Defender for Office 365 Plan 1 20.76, Entra ID P2 109.68), and only Rooms Pro and the legacy Premium carry P1' {
        $script:rwaP1Annual | Should -Be (76.92d) -Because '6.41 x 12, from the live price map'
        $script:rwaMdoAnnual | Should -Be (20.76d) -Because '1.73 x 12, from the live price map'
        $script:rwaP2Annual | Should -Be (109.68d) -Because '9.14 x 12, from the live price map'
        foreach ($rooms in @('Microsoft_Teams_Rooms_Pro', 'MTR_PREM')) { @($script:rwaSku.SuiteIncludes[$rooms]) | Should -Contain 'AAD_PREMIUM' }
        @($script:rwaSku.SuiteIncludes['MEETING_ROOM']) | Should -Not -Contain 'AAD_PREMIUM'
    }

    It 'a person holding <Rooms> beside Exchange Online Plan 1 (<Scope>): the card is the same person''s without it -- <Tag>, High, Tier 3, Priority 110, the price map''s figure -- plus the Rooms sentence' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Scope = 'Conditional Access tenant-wide'; Shape = 'nonGuestActive'; Extra = @('caTenantWide'); Tag = 'CA_COMPLIANCE'; Both = $false }
        @{ Rooms = 'MTR_PREM'; Scope = 'Conditional Access tenant-wide'; Shape = 'nonGuestActive'; Extra = @('caTenantWide'); Tag = 'CA_COMPLIANCE'; Both = $false }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Scope = 'Conditional Access and a Defender policy'; Shape = 'nonGuestActiveCaWideMdo'; Extra = @(); Tag = 'CA_MDO_COMBINED'; Both = $true }
        @{ Rooms = 'MTR_PREM'; Scope = 'Conditional Access and a Defender policy'; Shape = 'nonGuestActiveCaWideMdo'; Extra = @(); Tag = 'CA_MDO_COMBINED'; Both = $true }
    ) {
        $cost = if ($Both) { [math]::Round($script:rwaP1Annual + $script:rwaMdoAnnual, 2) } else { $script:rwaP1Annual }
        $label = "Plan 1 + $Rooms, person, $Scope"
        $run = Get-RwaRun -Skus @('EXCHANGESTANDARD', $Rooms) -Shape $Shape -ExtraTraits $Extra
        $twin = Get-RwaRun -Skus @('EXCHANGESTANDARD') -Shape $Shape -ExtraTraits $Extra
        $run.Ctx.IsRoomOrEquipment | Should -BeFalse -Because "$label : not a room device"
        $run.Ctx.IsSharedMailbox | Should -BeFalse
        $run.Ctx.MailboxType | Should -BeExactly 'UserMailbox' -Because "$label : non-vacuity, the mailbox type was read"
        $run.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because "$label : a policy is in scope"
        $twin.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeFalse -Because "$label : non-vacuity, the twin holds no P1"
        $run.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeTrue -Because "$label : non-vacuity, the Rooms row keeps P1 on the account"
        $card = Assert-RwaGapLikeTwin -Run $run -Twin $twin -Tag $Tag -Rooms $Rooms -Cost $cost -Where $label
        if ($Both) {
            $card.ComplianceCost | Should -Not -Be ([math]::Round(2 * $script:rwaP1Annual + $script:rwaMdoAnnual, 2)) -Because "$label : the Entra ID P1 leg is counted once"
            $card.Text | Should -Match 'but has no Entra ID P1 or MDO P1 entitlement\.' -Because "$label : the combined card's own headline"
        }
        else { $card.Text | Should -Match 'but has no Entra ID P1 entitlement\.' -Because "$label : the CA card's own headline" }
        Assert-RwaRow -Run $run -Amount ([decimal]$twin.Row.'Estimated Annual Savings (EUR)') -Where $label
        @("$($run.Row.'All Tags')" -split '\s*;\s*') | Should -Contain $Tag
    }

    It 'a shared mailbox holding <Rooms> beside Exchange Online Plan 1 with a Conditional Access policy in scope: the card is the same mailbox''s without it, plus the Rooms sentence; the shared-mailbox card keeps the primary slot' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro' }
        @{ Rooms = 'MTR_PREM' }
    ) {
        $label = "Plan 1 + $Rooms, shared mailbox, a Conditional Access policy in scope"
        $run = Get-RwaRun -Skus @('EXCHANGESTANDARD', $Rooms) -Shape 'nonGuestSharedMbxBigCaMdo'
        $twin = Get-RwaRun -Skus @('EXCHANGESTANDARD') -Shape 'nonGuestSharedMbxBigCaMdo'
        $run.Ctx.IsSharedMailbox | Should -BeTrue -Because "$label : a shared mailbox"
        $run.Ctx.MailboxType | Should -BeExactly 'SharedMailbox' -Because "$label : non-vacuity, the mailbox type was read"
        $null = Assert-RwaGapLikeTwin -Run $run -Twin $twin -Tag 'CA_COMPLIANCE' -Rooms $Rooms -Cost $script:rwaP1Annual -Where $label
        $run.Row.'Assessment Category' | Should -BeExactly $twin.Row.'Assessment Category' -Because "$label : the primary slot is the twin's"
        $run.Row.'Assessment Category' | Should -BeExactly 'Shared Mailbox' -Because "$label : the shared-mailbox card (Priority 20) outranks the gap card (110)"
    }

    It 'Teams Rooms Standard carries no Entra ID P1 in its row, so the seat is already its twin and reads as the twin byte for byte (control: <Seat>)' -ForEach @(
        @{ Seat = 'a person'; Shape = 'nonGuestActive'; Extra = @('caTenantWide') }
        @{ Seat = 'a shared mailbox'; Shape = 'nonGuestSharedMbxBigCaMdo'; Extra = @() }
    ) {
        $label = "Plan 1 + MEETING_ROOM, $Seat"
        $run = Get-RwaRun -Skus @('EXCHANGESTANDARD', 'MEETING_ROOM') -Shape $Shape -ExtraTraits $Extra
        $twin = Get-RwaRun -Skus @('EXCHANGESTANDARD') -Shape $Shape -ExtraTraits $Extra
        $run.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeFalse -Because "$label : non-vacuity, Standard supplies no P1"
        Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('CA_COMPLIANCE') -Where $label
        $card = (Get-RwaCards -Recs $run.Recs -Tags @('CA_COMPLIANCE'))[0]
        $card.ComplianceCost | Should -Be $script:rwaP1Annual
        $card.Text | Should -Not -Match 'comes with Teams Rooms licensing' -Because "$label : no Rooms licence supplies P1, so the sentence is not written"
        $run.Row.$($script:rwaComplianceColumn) | Should -BeOfType ([decimal])
        $run.Row.$($script:rwaComplianceColumn) | Should -Be $script:rwaP1Annual
    }

    It 'genuine user coverage is untouched (control: <L>): beside the Rooms licence there is no Conditional Access card and no compliance cost' -ForEach @(
        @{ L = 'Microsoft 365 E3 with its own P1 on'; Skus = @('SPE_E3', 'Microsoft_Teams_Rooms_Pro') }
        @{ L = 'Microsoft 365 E3 beside the legacy Premium'; Skus = @('SPE_E3', 'MTR_PREM') }
        @{ L = 'Enterprise Mobility + Security'; Skus = @('EMS', 'EXCHANGESTANDARD', 'Microsoft_Teams_Rooms_Pro') }
        @{ L = 'a standalone Entra ID P1'; Skus = @('AAD_PREMIUM', 'EXCHANGESTANDARD', 'Microsoft_Teams_Rooms_Pro') }
        @{ L = 'a standalone Entra ID P2'; Skus = @('AAD_PREMIUM_P2', 'EXCHANGESTANDARD', 'Microsoft_Teams_Rooms_Pro') }
    ) {
        $run = Get-RwaRun -Skus $Skus -Shape 'nonGuestActive' -ExtraTraits @('caTenantWide')
        $run.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because "$L : a policy is in scope, so the silence is the licence's"
        $personal = Get-LoaPersonalEffectiveSkuSet -Ctx $run.Ctx -Tenant $run.Seat.Tenant
        ($personal.Contains('AAD_PREMIUM') -or $personal.Contains('AAD_PREMIUM_P2')) | Should -BeTrue -Because "$L : non-vacuity, a user licence supplies P1 or P2"
        (Get-RwaCards -Recs $run.Recs -Tags @('CA_COMPLIANCE', 'CA_MDO_COMBINED')).Count | Should -Be 0 -Because "$L : $(Get-RwaTexts $run.Recs)"
        $run.Row.$($script:rwaComplianceColumn) | Should -BeOfType ([decimal])
        $run.Row.$($script:rwaComplianceColumn) | Should -Be ([decimal]0) -Because "$L : no compliance cost on the row"
    }

    It 'a verified EMPTY Conditional Access scope: <Rooms> beside Plan 1 on an account no policy targets gets no P1 charge (the collection loaded and matched nothing)' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro' }
        @{ Rooms = 'MTR_PREM' }
    ) {
        $run = Get-RwaRun -Skus @('EXCHANGESTANDARD', $Rooms) -Shape 'nonGuestActive'
        $run.Seat.Tenant.CaDataLoaded | Should -BeTrue -Because 'the Conditional Access collection loaded, so the empty scope is a finding and not an unread one'
        $run.Ctx.CaPolicies | Should -BeNullOrEmpty -Because 'no policy targets the account'
        (Get-RwaCards -Recs $run.Recs -Tags @('CA_COMPLIANCE', 'CA_MDO_COMBINED')).Count | Should -Be 0 -Because (Get-RwaTexts $run.Recs)
        $run.Row.$($script:rwaComplianceColumn) | Should -BeOfType ([decimal])
        $run.Row.$($script:rwaComplianceColumn) | Should -Be ([decimal]0)
    }

    It 'a verified room device keeps the room exit: Rooms Pro beside Plan 1 on a room mailbox with a policy in scope has no Conditional Access card and no compliance cost, and its own room card' {
        $run = Get-RwaRun -Skus @('EXCHANGESTANDARD', 'Microsoft_Teams_Rooms_Pro') -Shape 'roomPlain' -ExtraTraits @('ca')
        $run.Ctx.IsRoomOrEquipment | Should -BeTrue
        $run.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because 'a policy is in scope, so the silence is the room exit''s'
        (Get-RwaCards -Recs $run.Recs -Tags @('CA_COMPLIANCE', 'CA_MDO_COMBINED')).Count | Should -Be 0 -Because (Get-RwaTexts $run.Recs)
        (Get-RwaCards -Recs $run.Recs -Tags @('ROOM_EQUIPMENT')).Count | Should -Be 1 -Because (Get-RwaTexts $run.Recs)
        $run.Row.$($script:rwaComplianceColumn) | Should -BeOfType ([decimal])
        $run.Row.$($script:rwaComplianceColumn) | Should -Be ([decimal]0)
        # The exit matters most where no licence supplies P1 (Rooms Pro's own row keeps a room covered): the same licences on a room mailbox with Teams Rooms Standard, whose row carries no P1, give no card either, while a person holding them is in the gap.
        $bare = Get-RwaRun -Skus @('EXCHANGESTANDARD', 'MEETING_ROOM') -Shape 'roomPlain' -ExtraTraits @('ca')
        $person = Get-RwaRun -Skus @('EXCHANGESTANDARD', 'MEETING_ROOM') -Shape 'nonGuestActive' -ExtraTraits @('caTenantWide')
        $bare.Ctx.IsRoomOrEquipment | Should -BeTrue
        $bare.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because 'a policy is in scope'
        $bare.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeFalse -Because 'non-vacuity: no licence on the room supplies P1'
        (Get-RwaCards -Recs $person.Recs -Tags @('CA_COMPLIANCE')).Count | Should -Be 1 -Because "non-vacuity: the same licences on a person are in the gap -- $(Get-RwaTexts $person.Recs)"
        (Get-RwaCards -Recs $bare.Recs -Tags @('CA_COMPLIANCE', 'CA_MDO_COMBINED')).Count | Should -Be 0 -Because "the room exit: a room device is not in the Conditional Access gap -- $(Get-RwaTexts $bare.Recs)"
        $bare.Row.$($script:rwaComplianceColumn) | Should -Be ([decimal]0)
    }

    It 'a disabled licensed account keeps its exit: <Rooms> beside Plan 1 on a disabled account with a policy in scope has no Conditional Access card (010 owns it)' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro' }
        @{ Rooms = 'MTR_PREM' }
    ) {
        $run = Get-RwaRun -Skus @('EXCHANGESTANDARD', $Rooms) -Shape 'disabledPlain' -ExtraTraits @('ca')
        $run.Ctx.IsAccountEnabled | Should -BeFalse
        $run.Ctx.IsLicensed | Should -BeTrue
        $run.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because 'a policy is in scope, so the silence is the exit''s'
        (Get-RwaCards -Recs $run.Recs -Tags @('CA_COMPLIANCE', 'CA_MDO_COMBINED')).Count | Should -Be 0 -Because (Get-RwaTexts $run.Recs)
    }

    It 'a guest holding <Rooms> beside Plan 1 with a policy in scope: the card is the same guest''s without it, plus the Rooms sentence; with the tenant''s guests covered by the ratio rule neither fires (control)' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro' }
        @{ Rooms = 'MTR_PREM' }
    ) {
        $label = "Plan 1 + $Rooms, guest, a Conditional Access policy in scope"
        $run = Get-RwaRun -Skus @('EXCHANGESTANDARD', $Rooms) -Shape 'gActiveCa'
        $twin = Get-RwaRun -Skus @('EXCHANGESTANDARD') -Shape 'gActiveCa'
        $run.Ctx.IsGuest | Should -BeTrue
        $run.Ctx.MailboxType | Should -BeExactly 'UserMailbox' -Because "$label : non-vacuity, the mailbox type was read"
        $null = Assert-RwaGapLikeTwin -Run $run -Twin $twin -Tag 'CA_COMPLIANCE' -Rooms $Rooms -Cost $script:rwaP1Annual -Where $label
        foreach ($skus in @(@('EXCHANGESTANDARD', $Rooms), @('EXCHANGESTANDARD'))) {
            $covered = Get-RwaRun -Skus $skus -Shape 'gActiveCa' -TenantFields @{ B2bGuestsCovered = $true }
            (Get-RwaCards -Recs $covered.Recs -Tags @('CA_COMPLIANCE', 'CA_MDO_COMBINED')).Count | Should -Be 0 -Because "$label : the ratio rule removes the Conditional Access question for a guest -- $($skus -join '+')"
            $covered.Row.$($script:rwaComplianceColumn) | Should -Be ([decimal]0)
        }
    }

    It 'a risk-based policy beside <Rooms>: Entra ID P2 covers P1, so the seat gets the P2 card of its twin and no P1 card (control)' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro' }
        @{ Rooms = 'MTR_PREM' }
    ) {
        $fields = @{ RiskPolicies = 'Test Risk Policy'; MatchedScopedRiskPolicy = $true }
        $run = Get-RwaRun -Skus @('EXCHANGESTANDARD', $Rooms) -Shape 'nonGuestActive' -ExtraTraits @('caTenantWide') -CtxFields $fields
        $twin = Get-RwaRun -Skus @('EXCHANGESTANDARD') -Shape 'nonGuestActive' -ExtraTraits @('caTenantWide') -CtxFields $fields
        (Get-RwaCards -Recs $twin.Recs -Tags @('RISK_CA_COMPLIANCE')).Count | Should -Be 1 -Because "non-vacuity: the twin gets the P2 card -- $(Get-RwaTexts $twin.Recs)"
        (Get-RwaCards -Recs $run.Recs -Tags @('RISK_CA_COMPLIANCE')).Count | Should -Be 1 -Because (Get-RwaTexts $run.Recs)
        (Get-RwaCards -Recs $run.Recs -Tags @('CA_COMPLIANCE', 'CA_MDO_COMBINED')).Count | Should -Be 0 -Because "the P2 card covers P1, so no P1 is charged on top -- $(Get-RwaTexts $run.Recs)"
        Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('RISK_CA_COMPLIANCE') -Where "Plan 1 + $Rooms, a risk-based policy in scope"
        (Get-RwaCards -Recs $run.Recs -Tags @('RISK_CA_COMPLIANCE'))[0].ComplianceCost | Should -Be $script:rwaP2Annual -Because 'the P2 figure of the price map, once'
        $run.Row.$($script:rwaComplianceColumn) | Should -BeOfType ([decimal])
        $run.Row.$($script:rwaComplianceColumn) | Should -Be $script:rwaP2Annual
    }

    It 'the unlicensed rule stands alone (control): an unlicensed account in Conditional Access scope keeps its own category and no compliance cost' {
        $run = Get-RwaRun -Skus @() -Shape 'nonGuestActive' -ExtraTraits @('caTenantWide') -CtxFields @{ IsLicensed = $false }
        $run.Ctx.IsLicensed | Should -BeFalse
        $cards = Get-RwaCards -Recs $run.Recs -Tags @('CA_COMPLIANCE')
        $cards.Count | Should -Be 1 -Because (Get-RwaTexts $run.Recs)
        $cards[0].Category | Should -BeExactly 'Unlicensed CA Scope'
        $cards[0].ComplianceCost | Should -BeOfType ([decimal])
        $cards[0].ComplianceCost | Should -Be ([decimal]0) -Because 'the realistic remedy for a licence-less account is the scope, not a purchase'
        $run.Row.$($script:rwaComplianceColumn) | Should -Be ([decimal]0)
    }

    It 'an unentitled mailbox keeps its cost suppression beside a Rooms licence: Rooms Pro alone with a Conditional Access and a Defender policy gets the combined card at Review with no compliance cost and the note, as the twin holding a licence that carries no mailbox does' {
        $run = Get-RwaRun -Skus @('Microsoft_Teams_Rooms_Pro') -Shape 'nonGuestActiveCaWideMdo'
        $twin = Get-RwaRun -Skus @('OFFICESUBSCRIPTION') -Shape 'nonGuestActiveCaWideMdo'
        foreach ($seat in @($run, $twin)) {
            $seat.Ctx.MailboxType | Should -BeExactly 'UserMailbox' -Because 'a mailbox exists and no held licence entitles one'
            $cards = Get-RwaCards -Recs $seat.Recs -Tags @('CA_MDO_COMBINED')
            $cards.Count | Should -Be 1 -Because (Get-RwaTexts $seat.Recs)
            $cards[0].Confidence | Should -BeExactly 'Review' -Because 'the unentitled-mailbox rule demotes the Defender legs'
            $cards[0].ComplianceCost | Should -BeOfType ([decimal])
            $cards[0].ComplianceCost | Should -Be ([decimal]0) -Because 'buying Defender for Office 365 would pay to protect an object the licence does not cover'
            $cards[0].Text | Should -Match 'entitles no mailbox' -Because 'the note is appended'
        }
        $sentence = "The only Entra ID P1 on the account comes with Teams Rooms licensing ($(Format-LicenseNameList -Skus @('Microsoft_Teams_Rooms_Pro'))), which covers the room device and not this account. "
        $noteStart = ' NOTE: this account has an Exchange Online mailbox'
        $runText = [string](Get-RwaCards -Recs $run.Recs -Tags @('CA_MDO_COMBINED'))[0].Text
        $twinText = [string](Get-RwaCards -Recs $twin.Recs -Tags @('CA_MDO_COMBINED'))[0].Text
        $runText.IndexOf($noteStart) | Should -BeGreaterThan 0 -Because 'the Rooms seat carries the note'
        $twinText.IndexOf($noteStart) | Should -BeGreaterThan 0 -Because 'and so does the twin'
        $runText | Should -Match 'the license it holds \(Microsoft Teams Rooms Pro\) entitles no mailbox' -Because 'the note names the licence the account holds'
        $runText.Substring(0, $runText.IndexOf($noteStart)).Replace($sentence, '') | Should -BeExactly $twinText.Substring(0, $twinText.IndexOf($noteStart)) -Because 'ahead of the note the Rooms seat reads as the twin, plus the one sentence'
        $run.Row.$($script:rwaComplianceColumn) | Should -Be ([decimal]0)
    }

    # REVIEW FINDING B1 on the first draft of this ruling (2026-11-22). The draft took an account with NO MAILBOX OBJECT (ctx.MailboxLocation 'None') for an account known not to be a room device, and priced
    # its gap as a person's. The catalogue row of Teams Rooms Pro names no Exchange plan, so holding that licence gives an account no mailbox, and a missing mailbox object does not separate a device account
    # from a person's; Helpers' Get-LoaMailboxLocation also says 'None' for a Microsoft 365 Group's mailbox and for any recipient that is not a mailbox. The ruling prices an account the audit KNOWS to be a
    # person's or a shared mailbox and keeps the Review card where the beneficiary cannot be established, so these accounts get the Review card of state 3 -- the card of a run without Exchange, byte for byte.
    It 'the premises of finding B1: Get-LoaMailboxLocation says None for a Microsoft 365 Group mailbox, for a recipient that is no mailbox and for an account the loaded recipient sweep has no record of' {
        (Get-LoaMailboxLocation -MailboxType '' -RecipientType 'GroupMailbox' -SweepLoaded $true) | Should -BeExactly 'None' -Because 'a Microsoft 365 Group''s mailbox is not an account''s own'
        (Get-LoaMailboxLocation -MailboxType '' -RecipientType 'MailContact' -SweepLoaded $true) | Should -BeExactly 'None' -Because 'a mail contact is a recipient and no mailbox'
        (Get-LoaMailboxLocation -MailboxType '' -RecipientType '' -SweepLoaded $true) | Should -BeExactly 'None' -Because 'no record at all once the recipient sweep loaded'
        (Get-LoaMailboxLocation -MailboxType '' -RecipientType '' -SweepLoaded $false) | Should -BeExactly 'Unknown' -Because 'control: without the recipient sweep nothing is established'
        (Get-LoaMailboxLocation -MailboxType 'UserMailbox' -RecipientType '' -SweepLoaded $true) | Should -BeExactly 'Cloud' -Because 'control: a mailbox type that was read is the one thing that establishes a mailbox'
    }

    It 'an account with NO mailbox object reads as the account of a run without Exchange (finding B1, <Seat>): the same Review card, P1 withheld, while its twin without the Rooms licence keeps the priced gap' -ForEach @(
        @{ Seat = 'a person'; Shape = 'nonGuestActive'; Extra = @('caTenantWide', 'noMbx'); ExtraNoExchange = @('caTenantWide') }
        @{ Seat = 'a guest'; Shape = 'gNoMbxCa'; Extra = @(); ExtraNoExchange = @() }
    ) {
        $rooms = 'Microsoft_Teams_Rooms_Pro'
        $label = "Rooms Pro alone, $Seat with no mailbox object"
        $run = Get-RwaRun -Skus @($rooms) -Shape $Shape -ExtraTraits $Extra
        $noExchange = Get-RwaRun -Skus @($rooms) -Shape $Shape -ExtraTraits $ExtraNoExchange -NoExchange
        $twin = Get-RwaRun -Skus @('INTUNE_A') -Shape $Shape -ExtraTraits $Extra
        $run.Ctx.MailboxLocation | Should -BeExactly 'None' -Because "$label : non-vacuity, the recipient sweep found no mailbox object"
        $run.Ctx.MailboxType | Should -BeExactly '' -Because "$label : and no mailbox type was read"
        $run.Ctx.IsRoomOrEquipment | Should -BeFalse -Because "$label : false for want of evidence"
        $noExchange.Ctx.MailboxLocation | Should -BeExactly 'Unknown' -Because "$label : non-vacuity, the control is the account of a run without Exchange"
        $run.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeTrue -Because "$label : the account's own set holds the P1 of the Rooms row"
        $cards = Get-RwaCards -Recs $run.Recs -Tags @('CA_COMPLIANCE')
        $cards.Count | Should -Be 1 -Because "$label : $(Get-RwaTexts $run.Recs)"
        $card = $cards[0]
        $card.Confidence | Should -BeExactly 'Review' -Because "$label : the audit cannot say whom the policy protects"
        $card.Tier | Should -Be 3
        $card.Priority | Should -Be 282 -Because "$label : the informational band, so the cost-free card does not win the row's category"
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be ([decimal]0)
        $card.ComplianceCost | Should -BeOfType ([decimal])
        $card.ComplianceCost | Should -Be ([decimal]0) -Because "$label : the P1 amount is withheld"
        $card.Text | Should -Not -Match 'which covers the room device and not this account' -Because "$label : the known-account sentence is not written"
        Assert-RwaEqualsTwin -Run $run -Twin $noExchange -Tags @('CA_COMPLIANCE') -Where $label
        $run.Row.$($script:rwaComplianceColumn) | Should -BeOfType ([decimal])
        $run.Row.$($script:rwaComplianceColumn) | Should -Be ([decimal]0) -Because "$label : the row books no compliance cost"
        # the twin holds no Rooms licence: the same missing mailbox object, and the gap is priced as any account's
        $twin.Ctx.MailboxLocation | Should -BeExactly 'None' -Because "$label : non-vacuity, the twin has no mailbox object either"
        $twin.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeFalse -Because "$label : non-vacuity, the twin holds no P1"
        $twinCards = Get-RwaCards -Recs $twin.Recs -Tags @('CA_COMPLIANCE')
        $twinCards.Count | Should -Be 1 -Because (Get-RwaTexts $twin.Recs)
        $twinCards[0].Confidence | Should -BeExactly 'High' -Because "$label : the gap of an account with no Rooms licence is a finding whatever the mailbox says"
        $twinCards[0].Priority | Should -Be 110
        $twinCards[0].ComplianceCost | Should -BeOfType ([decimal])
        $twinCards[0].ComplianceCost | Should -Be $script:rwaP1Annual -Because "$label : so the Review card above is the Rooms licence's doing, not the missing mailbox's"
    }

    It 'the audit cannot tell a room device from the account (<Case>): the Review card is unchanged -- Review, no P1 amount, Priority 282, the figure only in prose -- and the row books no compliance cost' -ForEach @(
        @{ Case = 'a run without Exchange'; NoExchange = $true; Extra = @(); Fields = @{}; Loc = 'Unknown' }
        @{ Case = 'a person the Exchange sweep did not return'; NoExchange = $false; Extra = @('exoMissed'); Fields = @{}; Loc = 'Cloud' }
        @{ Case = 'a mailbox the recipient sweep places on-premises'; NoExchange = $false; Extra = @(); Fields = @{ MailboxType = ''; MailboxLocation = 'OnPremises' }; Loc = 'OnPremises' }
        @{ Case = 'a recipient that is no mailbox, such as a Microsoft 365 Group mailbox, which also reads None (finding B1)'; NoExchange = $false; Extra = @(); Fields = @{ MailboxType = ''; MailboxLocation = 'None' }; Loc = 'None' }
    ) {
        $run = Get-RwaRun -Skus @('EXCHANGESTANDARD', 'Microsoft_Teams_Rooms_Pro') -Shape 'nonGuestActive' -ExtraTraits (@('caTenantWide') + $Extra) -NoExchange:$NoExchange -CtxFields $Fields
        $run.Ctx.MailboxType | Should -BeExactly '' -Because "$Case : non-vacuity, the mailbox type was not read"
        $run.Ctx.MailboxLocation | Should -BeExactly $Loc -Because "$Case : non-vacuity, the location the case stands for"
        $run.Ctx.IsRoomOrEquipment | Should -BeFalse -Because "$Case : false for want of evidence"
        $cards = Get-RwaCards -Recs $run.Recs -Tags @('CA_COMPLIANCE')
        $cards.Count | Should -Be 1 -Because "$Case : $(Get-RwaTexts $run.Recs)"
        $card = $cards[0]
        $card.Confidence | Should -BeExactly 'Review'
        $card.Tier | Should -Be 3
        $card.Priority | Should -Be 282 -Because "$Case : the informational band, so the cost-free card does not win the row's category"
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be ([decimal]0)
        $card.ComplianceCost | Should -BeOfType ([decimal])
        $card.ComplianceCost | Should -Be ([decimal]0) -Because "$Case : the P1 amount is withheld"
        $card.Text | Should -Match '^User is targeted by 1 Conditional Access policy\. ' -Because "$Case : the review card opens on the policy"
        $card.Text | Should -Match 'The only Entra ID P1 on the account comes with Teams Rooms licensing \(Microsoft Teams Rooms Pro\), so it can cover sign-ins of the room device but is not counted as a person''s entitlement\. ' -Because "$Case : what the audit can establish -- $($card.Text)"
        $card.Text | Should -Match 'Consider confirming whether a person uses this account -- if so, a user license with Entra ID P1 \(about ' -Because "$Case : the figure stands in conditional prose"
        $card.Text | Should -Not -Match 'which covers the room device and not this account' -Because "$Case : the known-account sentence is not written"
        $run.Row.$($script:rwaComplianceColumn) | Should -BeOfType ([decimal])
        $run.Row.$($script:rwaComplianceColumn) | Should -Be ([decimal]0) -Because "$Case : the row books no compliance cost"
    }

    It 'the audit cannot tell, with a Defender policy too: the COMBINED Review card keeps the Defender price and withholds the Entra ID P1 one (<Case>)' -ForEach @(
        @{ Case = 'a run without Exchange'; Skus = @('EXCHANGESTANDARD', 'Microsoft_Teams_Rooms_Pro'); NoExchange = $true; Extra = @() }
        @{ Case = 'an account with no mailbox object (finding B1)'; Skus = @('Microsoft_Teams_Rooms_Pro'); NoExchange = $false; Extra = @('noMbx') }
    ) {
        $run = Get-RwaRun -Skus $Skus -Shape 'nonGuestActiveCaWideMdo' -ExtraTraits $Extra -NoExchange:$NoExchange
        $run.Ctx.MailboxType | Should -BeExactly '' -Because "$Case : non-vacuity, the mailbox type was not read"
        $cards = Get-RwaCards -Recs $run.Recs -Tags @('CA_MDO_COMBINED')
        $cards.Count | Should -Be 1 -Because (Get-RwaTexts $run.Recs)
        $cards[0].Confidence | Should -BeExactly 'Review'
        $cards[0].Priority | Should -Be 110 -Because 'the combined review card keeps the scenario''s priority: it carries the Defender figure'
        $cards[0].ComplianceCost | Should -BeOfType ([decimal])
        $cards[0].ComplianceCost | Should -Be $script:rwaMdoAnnual -Because "$Case : the Defender part is priced once, the P1 part withheld"
        $cards[0].Text | Should -Match 'is not counted as a person''s entitlement'
        $run.Row.$($script:rwaComplianceColumn) | Should -BeOfType ([decimal])
        $run.Row.$($script:rwaComplianceColumn) | Should -Be $script:rwaMdoAnnual
    }

    It 'the gap does not move 260 or 080 (<Seat>): their cards and the row''s savings are unchanged, the compliance column is the twin''s, and the gap card is the twin''s plus the Rooms sentence' -ForEach @(
        @{ Seat = '260: Business Premium with its own P1 off, Conditional Access tenant-wide'; Base = 'SPB'; Shape = 'nonGuestActive'; Extra = @('caTenantWide'); Tag = 'BIZ_PREMIUM_WASTE'; Amount = 76.32d; Confidence = 'Medium' }
        @{ Seat = '080: Microsoft 365 E3 with its own P1 off, the archive rescue'; Base = 'SPE_E3'; Shape = 'exMeasuredArchiveWebCaMdo'; Extra = @(); Tag = 'FRONTLINE_RESCUE'; Amount = 319.68d; Confidence = 'Medium' }
    ) {
        $rooms = 'Microsoft_Teams_Rooms_Pro'
        $off = @{ $Base = @('AAD_PREMIUM') }
        $run = Get-RwaRun -Skus @($Base, $rooms) -Shape $Shape -ExtraTraits $Extra -Off $off
        $twin = Get-RwaRun -Skus @($Base) -Shape $Shape -ExtraTraits $Extra -Off $off
        Assert-RwaRoomsOnlyP1 -Run $run -Twin $twin -Where $Seat
        $null = Assert-RwaCard -Run $run -Tag $Tag -Amount $Amount -Confidence $Confidence -Where $Seat
        Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @($Tag) -Where $Seat
        Assert-RwaRow -Run $run -Amount $Amount -Where $Seat
        $null = Assert-RwaGapLikeTwin -Run $run -Twin $twin -Tag ((Get-RwaCards -Recs $twin.Recs -Tags @('CA_COMPLIANCE', 'CA_MDO_COMBINED'))[0].Tag) -Rooms $rooms -Cost ([decimal](Get-RwaCards -Recs $twin.Recs -Tags @('CA_COMPLIANCE', 'CA_MDO_COMBINED'))[0].ComplianceCost) -Where $Seat
        $run.Row.'Estimated Compliance Cost (EUR)' | Should -Be ([decimal]$twin.Row.'Estimated Compliance Cost (EUR)')
        $run.Row.'Estimated Compliance Cost (EUR)' | Should -BeGreaterThan ([decimal]0) -Because "$Seat : non-vacuity, the gap is priced"
    }
}

Describe 'Scenario 080 on a person who uses the web and mobile apps only, holding a premium suite beside a Teams Rooms licence -- the rescue reads the licences that cover the person (follow-up to PR #419, 2026-11-22)' {
    # The archive rescue moves the seat to a cheaper plan that carries no Entra ID P1 or Defender for Office 365, and prices what the person depends on back into the target. The Entra ID P1 term has two
    # halves: the removed suite's OWN row (so Office 365 E3, whose row names no P1, never owes it) and the set of licences that supply P1 today. THE REGRESSION: with the suite's own P1 plan switched
    # off, the set half was satisfied by the P1 of a Rooms licence, and the target was priced with a P1 the downgrade does not take away. The standard path (the F3 target) nets Defender only.

    It 'the suite''s own Entra ID P1 plan switched off beside <Rooms>: the archive rescue books the twin''s figure (<Base>, <Amount>)' -ForEach @(
        @{ Base = 'SPE_E3'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Amount = 319.68d }
        @{ Base = 'SPE_E3'; Rooms = 'MTR_PREM'; Amount = 319.68d }
        @{ Base = 'SPE_E5'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Amount = 576.12d }
    ) {
        $off = @{ $Base = @('AAD_PREMIUM') }
        $label = "$Base (own Entra ID P1 off) + $Rooms, archive rescue, Conditional Access and a Defender policy in scope"
        $run = Get-RwaRun -Skus @($Base, $Rooms) -Shape 'exMeasuredArchiveWebCaMdo' -Off $off
        $twin = Get-RwaRun -Skus @($Base) -Shape 'exMeasuredArchiveWebCaMdo' -Off $off
        $run.Ctx.IsRoomOrEquipment | Should -BeFalse -Because "$label : a person's account"
        $run.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because "$label : a Conditional Access policy applies"
        Assert-RwaRoomsOnlyP1 -Run $run -Twin $twin -Where $label
        $null = Assert-RwaCard -Run $twin -Tag 'FRONTLINE_RESCUE' -Amount $Amount -Confidence 'Medium' -Where "$label (twin)"
        $null = Assert-RwaCard -Run $run -Tag 'FRONTLINE_RESCUE' -Amount $Amount -Confidence 'Medium' -Where $label
        Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('FRONTLINE_RESCUE') -Where $label
        Assert-RwaRow -Run $run -Amount $Amount -Where $label
    }

    It 'the suite''s own plan ON beside <Rooms>: the Entra ID P1 stays priced into the rescue target, as on the twin (<Base>, <Amount>) (control)' -ForEach @(
        @{ Base = 'SPE_E3'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Amount = 242.76d }
        @{ Base = 'SPE_E3'; Rooms = 'MTR_PREM'; Amount = 242.76d }
        @{ Base = 'SPE_E3'; Rooms = 'MEETING_ROOM'; Amount = 242.76d }
        @{ Base = 'SPE_E5'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Amount = 499.2d }
    ) {
        $label = "$Base + $Rooms, archive rescue, Conditional Access and a Defender policy in scope"
        $run = Get-RwaRun -Skus @($Base, $Rooms) -Shape 'exMeasuredArchiveWebCaMdo'
        $twin = Get-RwaRun -Skus @($Base) -Shape 'exMeasuredArchiveWebCaMdo'
        $null = Assert-RwaCard -Run $twin -Tag 'FRONTLINE_RESCUE' -Amount $Amount -Confidence 'Medium' -Where "$label (twin)"
        $null = Assert-RwaCard -Run $run -Tag 'FRONTLINE_RESCUE' -Amount $Amount -Confidence 'Medium' -Where $label
        Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('FRONTLINE_RESCUE') -Where $label
        Assert-RwaRow -Run $run -Amount $Amount -Where $label
    }

    It 'Teams Rooms Standard carries no Entra ID P1 in its row: with the suite''s P1 off the rescue reads as the twin (control)' {
        $off = @{ 'SPE_E3' = @('AAD_PREMIUM') }
        $label = 'SPE_E3 (own Entra ID P1 off) + MEETING_ROOM, archive rescue'
        $run = Get-RwaRun -Skus @('SPE_E3', 'MEETING_ROOM') -Shape 'exMeasuredArchiveWebCaMdo' -Off $off
        $twin = Get-RwaRun -Skus @('SPE_E3') -Shape 'exMeasuredArchiveWebCaMdo' -Off $off
        $run.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeFalse -Because "$label : non-vacuity, Standard supplies no P1"
        $null = Assert-RwaCard -Run $run -Tag 'FRONTLINE_RESCUE' -Amount (319.68d) -Confidence 'Medium' -Where $label
        Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('FRONTLINE_RESCUE') -Where $label
        Assert-RwaRow -Run $run -Amount (319.68d) -Where $label
    }

    It 'the removed suite''s own row is the other half of the term: Office 365 E3 names no Entra ID P1, so no Entra ID P1 is priced into the rescue beside a Rooms licence either (control)' {
        @($script:rwaSku.SuiteIncludes['ENTERPRISEPACK']) | Should -Not -Contain 'AAD_PREMIUM' -Because 'non-vacuity: Office 365 E3 bundles no Entra ID P1'
        $label = 'ENTERPRISEPACK + Microsoft_Teams_Rooms_Pro, archive rescue, Conditional Access and a Defender policy in scope'
        $run = Get-RwaRun -Skus @('ENTERPRISEPACK', 'Microsoft_Teams_Rooms_Pro') -Shape 'exMeasuredArchiveWebCaMdo'
        $twin = Get-RwaRun -Skus @('ENTERPRISEPACK') -Shape 'exMeasuredArchiveWebCaMdo'
        $run.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeTrue -Because "$label : non-vacuity, the account's own set holds the Rooms P1"
        (Get-RwaCards -Recs $twin.Recs -Tags @('FRONTLINE_RESCUE')).Count | Should -Be 1 -Because "$label : the twin takes the rescue -- $(Get-RwaTexts $twin.Recs)"
        Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('FRONTLINE_RESCUE') -Where $label
    }

    It 'the Defender leg, rescue and standard path: the suite''s own Defender plan <State> beside <Rooms> reads as the twin, because no Rooms row carries Defender for Office 365 (<Tag>, <Amount>)' -ForEach @(
        @{ State = 'on'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Path = 'rescue'; Off = $null; Tag = 'FRONTLINE_RESCUE'; Amount = 242.76d }
        @{ State = 'switched off'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Path = 'rescue'; Off = @{ 'SPE_E3' = @('ATP_ENTERPRISE') }; Tag = 'FRONTLINE_RESCUE'; Amount = 263.52d }
        @{ State = 'switched off'; Rooms = 'MTR_PREM'; Path = 'rescue'; Off = @{ 'SPE_E3' = @('ATP_ENTERPRISE') }; Tag = 'FRONTLINE_RESCUE'; Amount = 263.52d }
        @{ State = 'switched off'; Rooms = 'MEETING_ROOM'; Path = 'rescue'; Off = @{ 'SPE_E3' = @('ATP_ENTERPRISE') }; Tag = 'FRONTLINE_RESCUE'; Amount = 263.52d }
        @{ State = 'on'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Path = 'standard'; Off = $null; Tag = 'FRONTLINE'; Amount = 346.2d }
        @{ State = 'on'; Rooms = 'MTR_PREM'; Path = 'standard'; Off = $null; Tag = 'FRONTLINE'; Amount = 346.2d }
        @{ State = 'switched off'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Path = 'standard'; Off = @{ 'SPE_E3' = @('ATP_ENTERPRISE') }; Tag = 'FRONTLINE'; Amount = 366.96d }
        @{ State = 'switched off'; Rooms = 'MTR_PREM'; Path = 'standard'; Off = @{ 'SPE_E3' = @('ATP_ENTERPRISE') }; Tag = 'FRONTLINE'; Amount = 366.96d }
        @{ State = 'switched off'; Rooms = 'MEETING_ROOM'; Path = 'standard'; Off = @{ 'SPE_E3' = @('ATP_ENTERPRISE') }; Tag = 'FRONTLINE'; Amount = 366.96d }
    ) {
        # the standard path needs the archive question ANSWERED (the grid's own trait that clears the missing-data tokens Build-UserContext leaves), else the seat takes the archive branch.
        # Statement form: an if-EXPRESSION that yields @() would enumerate it into $null.
        $shape = 'exMeasuredArchiveWebCaMdo'
        $extra = @()
        if ($Path -ne 'rescue') { $shape = 'exMeasuredCaMdo'; $extra = @('archiveConfirmedAbsent') }
        $label = "SPE_E3 (own Defender $State) + $Rooms, $Path path"
        $run = Get-RwaRun -Skus @('SPE_E3', $Rooms) -Shape $shape -ExtraTraits $extra -Off $Off
        $twin = Get-RwaRun -Skus @('SPE_E3') -Shape $shape -ExtraTraits $extra -Off $Off
        $run.Ctx.EffectiveSkuSet.Contains('ATP_ENTERPRISE') | Should -Be ($null -eq $Off) -Because "$label : the account's own set holds Defender for Office 365 only through the suite's own plan"
        $null = Assert-RwaCard -Run $twin -Tag $Tag -Amount $Amount -Confidence 'Medium' -Where "$label (twin)"
        $null = Assert-RwaCard -Run $run -Tag $Tag -Amount $Amount -Confidence 'Medium' -Where $label
        Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('FRONTLINE', 'FRONTLINE_RESCUE', 'FRONTLINE_BLOCKED') -Where $label
        Assert-RwaRow -Run $run -Amount $Amount -Where $label
    }
}

Describe 'The room device of each pair -- 260, 025 and 080 hand a room to 160 at their entry, so the person''s reading is never consulted for one' {
    # The room seat would otherwise qualify for every card: it uses the web and mobile apps only and has Exchange activity rows (080), a Defender policy in scope and no policy individually scoped to it
    # (260), and the premium suites each card looks for. What stops each card is its entry gate (a room is neither a person nor a shared mailbox), so a gate that stopped holding would put a card on
    # the room and fail here. The first three seats have NO Conditional Access policy in scope on purpose: with one, 260's card would be netted away on a room even without its gate (a room's
    # personal set is its own set, which holds the Rooms licence's P1), and the seat could not tell the gate from the netting. The last two seats show the tenant-wide case, suite plan off.
    It '<Suite> beside Teams Rooms Pro on a ROOM mailbox: none of the three cards, and the room''s own card removes the suite (<Why>)' -ForEach @(
        @{ Suite = 'SPB'; Off = $null; Extra = @('webOnly', 'exchangeRows', 'mdo'); Ca = $false; Why = 'a Defender policy in scope' }
        @{ Suite = 'SPE_E3'; Off = $null; Extra = @('webOnly', 'exchangeRows', 'mdo'); Ca = $false; Why = 'a Defender policy in scope' }
        @{ Suite = 'SPE_E5'; Off = $null; Extra = @('webOnly', 'exchangeRows', 'mdo'); Ca = $false; Why = 'a Defender policy in scope' }
        @{ Suite = 'SPB'; Off = @{ 'SPB' = @('AAD_PREMIUM') }; Extra = @('webOnly', 'exchangeRows', 'caTenantWide', 'mdo'); Ca = $true; Why = 'tenant-wide Conditional Access, the suite''s own Entra ID P1 plan off' }
        @{ Suite = 'SPE_E3'; Off = @{ 'SPE_E3' = @('AAD_PREMIUM') }; Extra = @('webOnly', 'exchangeRows', 'caTenantWide', 'mdo'); Ca = $true; Why = 'tenant-wide Conditional Access, the suite''s own Entra ID P1 plan off' }
    ) {
        $label = "$Suite + Microsoft_Teams_Rooms_Pro on a room mailbox ($Why)"
        $run = Get-RwaRun -Skus @($Suite, 'Microsoft_Teams_Rooms_Pro') -Shape 'roomPlain' -ExtraTraits $Extra -Off $Off
        $run.Ctx.IsRoomOrEquipment | Should -BeTrue -Because "$label : a room device"
        $run.Ctx.UsesWeb | Should -BeTrue -Because "$label : non-vacuity, web use only (080's gate)"
        $run.Ctx.MatchedScopedCaPolicy | Should -BeFalse -Because "$label : non-vacuity, no policy is individually scoped to the room (260's gate)"
        $run.Ctx.MdoCoverageNonBuiltIn | Should -BeTrue -Because "$label : non-vacuity, a Defender policy is in scope"
        if ($Ca) { $run.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because "$label : a tenant-wide Conditional Access policy applies" }
        else { ([string]$run.Ctx.CaPolicies) | Should -BeNullOrEmpty -Because "$label : no Conditional Access policy is in scope, so 260 would book its Defender-only figure on a room whose gate failed" }
        $run.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeTrue -Because "$label : non-vacuity, the room's own set holds the Rooms P1 -- the device reading for which Rooms coverage stays valid"
        (Get-LoaPersonalEffectiveSkuSet -Ctx $run.Ctx -Tenant $run.Seat.Tenant).Contains('AAD_PREMIUM') | Should -BeTrue -Because "$label : for a room device the personal set is the account's own set"
        (Get-RwaCards -Recs $run.Recs -Tags @('BIZ_PREMIUM_WASTE', 'NON_HUMAN_PREMIUM', 'FRONTLINE', 'FRONTLINE_RESCUE', 'FRONTLINE_BLOCKED')).Count | Should -Be 0 -Because "$label : $(Get-RwaTexts $run.Recs)"
        $roomCards = Get-RwaCards -Recs $run.Recs -Tags @('ROOM_EQUIPMENT')
        $roomCards.Count | Should -Be 1 -Because "$label : 160's card -- $(Get-RwaTexts $run.Recs)"
        $roomCards[0].Savings | Should -BeOfType ([decimal])
        $roomCards[0].Savings | Should -Be ([math]::Round([decimal](Get-SkuMonthlyPrice $Suite) * 12, 2)) -Because "$label : the room keeps its Rooms licence and the suite is what 160 puts forward"
    }
}

Describe 'Scenario 125 reads a Teams Rooms licence as no supplier of a guest''s Entra ID P1 -- review finding B2 on the commit that priced the Conditional Access gap (2026-11-22)' {
    # THE FINDING. Scenario 125 prices a replacement leg exactly where the licences being HANDED BACK supplied a capability the guest needs. Its supplier census asks, per paid licence, whether that licence
    # carries Entra ID P1: through the capability profile, or through a token of its catalogue row that passes the account's own set. Teams Rooms Pro and the legacy Premium name Entra ID P1 in a row and have
    # no profile, so the token leg called a Rooms licence the P1 supplier of a guest, and a guest holding Exchange Online Plan 1 and Teams Rooms Pro in Conditional Access scope booked the whole account less
    # an Entra ID P1 AND a Plan 1 (339.48) while scenario 110 priced the same P1 in the compliance column (76.92): one P1 in two columns, and a replacement priced for coverage the guest never had. By the owner
    # rulings of 2026-11-21 and 2026-11-22 a Teams Rooms licence is a DEVICE licence whose P1 covers a room device and nobody else, so handing it back owes no replacement P1 and the guest's own gap is 110's to
    # price. A guest-typed ROOM that holds one never reaches the census (GUEST_ROOM_REVIEW leaves first). THE FIX is in the census alone -- the Rooms licence's P1 answer is cleared, and its tokens are read
    # through the account's own set (Helpers' Get-LoaPersonalEffectiveSkuSet) -- so every view that reads it tells one story: the whole-account route, the residual route after an earlier card's claim, the
    # covered-outright arm and the sentences that say what is supplied. Each seat is paired with its twin without the Rooms licence, or with a genuine P1 beside it; a test marked (control) passes on the
    # code from before the change.

    BeforeAll {
        $script:rwa125Rooms = 'Microsoft_Teams_Rooms_Pro'
        $script:rwa125Donation = 'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)'
        $script:rwa125RoomsAnnual = [math]::Round([decimal](Get-SkuMonthlyPrice 'Microsoft_Teams_Rooms_Pro') * 12, 2)
        $script:rwa125Plan1 = [math]::Round([decimal](Get-SkuMonthlyPrice 'EXCHANGESTANDARD') * 12, 2)
        $script:rwa125Plan2 = [math]::Round([decimal](Get-SkuMonthlyPrice 'EXCHANGEENTERPRISE') * 12, 2)
        $script:rwa125P1 = [math]::Round([decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM') * 12, 2)
        $script:rwa125Lane = 'The Entra ID P1 that Conditional Access scope requires is costed by the licensing-compliance assessment of this account.'
        $script:rwa125ComplianceColumn = 'Estimated Compliance Cost (EUR)'
    }

    It 'the premises: the figures are the price map''s (Rooms Pro 416.40, Plan 1 42.00, Plan 2 82.80, Entra ID P1 76.92); Teams Rooms Pro has no capability profile, so its P1 reaches the census through the token leg; the donation spelling of Business Premium is a row-only P1 bearer that is no Rooms licence' {
        $script:rwa125RoomsAnnual | Should -Be (416.4d)
        $script:rwa125Plan1 | Should -Be ([decimal]42.00)
        $script:rwa125Plan2 | Should -Be (82.8d)
        $script:rwa125P1 | Should -Be (76.92d)
        @($script:rwaSku.SuiteIncludes[$script:rwa125Rooms]) | Should -Contain 'AAD_PREMIUM'
        (Merge-UserCapabilities -SkuList ([string[]]@($script:rwa125Rooms)))['EntraIdTier'] | Should -Not -BeIn @('P1', 'P2') -Because 'no profile: the census sees the Rooms P1 only through its row token'
        @($script:rwaSku.SuiteIncludes[$script:rwa125Donation]) | Should -Contain 'AAD_PREMIUM'
        (Merge-UserCapabilities -SkuList ([string[]]@($script:rwa125Donation)))['EntraIdTier'] | Should -Not -BeIn @('P1', 'P2') -Because 'no profile either'
        (Test-SkuIsTeamsRoomsLicense -Sku $script:rwa125Donation) | Should -BeFalse
    }

    It 'a guest holding Teams Rooms Pro beside Exchange Online Plan 1 (<Where>): the card books the account less the mailbox plan it needs and no Entra ID P1, and the P1 is priced once -- in the compliance column' -ForEach @(
        @{ Where = 'a user mailbox, a Conditional Access policy in scope'; Shape = 'gActiveCa'; Extra = @(); Plan = 'Exchange Online Plan 1'; Expected = 416.4d; Retained = $false }
        @{ Where = 'a retained guest SHARED mailbox of 58 GB -- the Plan 2 leg --, a Conditional Access policy in scope'; Shape = 'gSharedMbxBig'; Extra = @('ca'); Plan = 'Exchange Online Plan 2'; Expected = 375.6d; Retained = $true }
    ) {
        $rooms = 'Microsoft_Teams_Rooms_Pro'
        $label = "Plan 1 + Rooms Pro, guest, $Where"
        $run = Get-RwaRun -Skus @('EXCHANGESTANDARD', $rooms) -Shape $Shape -ExtraTraits $Extra
        $twin = Get-RwaRun -Skus @('EXCHANGESTANDARD') -Shape $Shape -ExtraTraits $Extra
        $run.Ctx.IsGuest | Should -BeTrue
        $run.Ctx.IsRoomOrEquipment | Should -BeFalse -Because "$label : no room device, so the Rooms licence is no device's licence here"
        $run.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because "$label : a policy is in scope"
        $run.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeTrue -Because "$label : non-vacuity, the account's own set holds the P1 of the Rooms row -- the input the census used to take for a supplier"
        $twin.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeFalse -Because "$label : non-vacuity, the twin holds no P1"
        (Get-LoaPersonalEffectiveSkuSet -Ctx $run.Ctx -Tenant $run.Seat.Tenant).Contains('AAD_PREMIUM') | Should -BeFalse -Because "$label : the licences that cover the account supply none"
        $mailboxPlanAnnual = $script:rwa125Plan1
        if ($Retained) { $mailboxPlanAnnual = $script:rwa125Plan2 }
        $card = Get-Rwa125Card -Run $run -Where $label
        $card.Savings | Should -Be $Expected -Because "$label : $($card.Text)"
        $card.Savings | Should -Be ([math]::Round([decimal]$run.Ctx.AnnualCost - $mailboxPlanAnnual, 2)) -Because "$label : the account's cost less the mailbox plan, and nothing else"
        $card.Confidence | Should -BeExactly 'Review'
        $card.Tier | Should -Be 2
        $card.Text | Should -Match ('review whether replacing with: ' + [regex]::Escape($Plan) + ' \(') -Because "$label : the replacement is the mailbox plan alone -- $($card.Text)"
        (Get-Rwa125ReplacementText $card.Text) | Should -Not -Match 'Entra ID P1' -Because "$label : no Entra ID P1 leg is priced for a licence that supplies none -- $($card.Text)"
        $card.Text | Should -Match ([regex]::Escape($script:rwa125Lane)) -Because "$label : the sentence that says the compliance assessment prices the P1"
        # 110's card for the same guest: the twin's plus the Rooms sentence, the P1 priced once, in the compliance column
        $null = Assert-RwaGapLikeTwin -Run $run -Twin $twin -Tag 'CA_COMPLIANCE' -Rooms $rooms -Cost $script:rwa125P1 -Where $label
        # the row: the savings column is the guest card's figure alone, the compliance column the gap's, each in its own field
        Assert-RwaRow -Run $run -Amount $Expected -Where $label
        $run.Row.$($script:rwa125ComplianceColumn) | Should -BeOfType ([decimal])
        $run.Row.$($script:rwa125ComplianceColumn) | Should -Be $script:rwa125P1 -Because "$label : the P1 appears once, as the compliance cost of the account's own gap"
        if ($Retained) { @("$($run.Row.'All Tags')" -split '\s*;\s*') | Should -Contain 'SHARED_MAILBOX_RETAIN' -Because "$label : 020's retained shared-mailbox card stands beside the guest card" }
    }

    It 'the legacy Premium is read the same way: the guest''s replacement is the mailbox plan alone and no longer prices an Entra ID P1 beside it' {
        $run = Get-RwaRun -Skus @('EXCHANGESTANDARD', 'MTR_PREM') -Shape 'gActiveCa'
        $run.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeTrue -Because 'non-vacuity: the Premium row holds the P1 on the account'
        $card = Get-Rwa125Card -Run $run -Where 'Plan 1 + the legacy Premium, guest'
        $card.Savings | Should -Be ([decimal]0) -Because 'the legacy Premium has no price row, so the account costs what Plan 1 costs and the replacement costs as much'
        $card.Text | Should -Match 'The only replacement this assessment can price -- Exchange Online Plan 1 at ' -Because $card.Text
        (Get-Rwa125ReplacementText $card.Text) | Should -Not -Match 'Entra ID P1' -Because $card.Text
    }

    It 'a genuine user P1 beside Teams Rooms Pro still nets the Entra ID P1 (control: <L>): the guest books its twin''s figure plus the Rooms licence''s own price, and its replacement names the P1' -ForEach @(
        @{ L = 'Microsoft 365 E3 with its own P1 on'; Skus = @('SPE_E3'); Off = $null }
        @{ L = 'Microsoft 365 E3 with its own P1 switched off -- the census''s capability profile does not see the switch (the documented limit of its disabled-plan guard), so the twin and the Rooms seat net the P1 alike'; Skus = @('SPE_E3'); Off = @{ 'SPE_E3' = @('AAD_PREMIUM') } }
        @{ L = 'Enterprise Mobility + Security'; Skus = @('EMS', 'EXCHANGESTANDARD'); Off = $null }
        @{ L = 'a standalone Entra ID P1'; Skus = @('AAD_PREMIUM', 'EXCHANGESTANDARD'); Off = $null }
    ) {
        $rooms = 'Microsoft_Teams_Rooms_Pro'
        $run = Get-RwaRun -Skus (@($Skus) + @($rooms)) -Shape 'gActiveCa' -Off $Off
        $twin = Get-RwaRun -Skus $Skus -Shape 'gActiveCa' -Off $Off
        $run.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because "$L : a policy is in scope"
        $runCard = Get-Rwa125Card -Run $run -Where $L
        $twinCard = Get-Rwa125Card -Run $twin -Where "$L (twin)"
        $runCard.Savings | Should -Be ([decimal]$twinCard.Savings + $script:rwa125RoomsAnnual) -Because "$L : the Rooms licence adds its own price and nothing else -- $($runCard.Text)"
        (Get-Rwa125ReplacementText $runCard.Text) | Should -Match 'Entra ID P1' -Because "$L : a licence that supplies P1 is handed back, so the replacement names it -- $($runCard.Text)"
        (Get-Rwa125ReplacementText $twinCard.Text) | Should -Match 'Entra ID P1' -Because "$L : and so does its twin"
        $runCard.Text | Should -Not -Match ([regex]::Escape($script:rwa125Lane)) -Because "$L : a P1 is supplied, so the compliance assessment is not named for it"
    }

    It 'Teams Rooms Standard carries no Entra ID P1 in its row, so the guest reads as it always did (control)' {
        $run = Get-RwaRun -Skus @('EXCHANGESTANDARD', 'MEETING_ROOM') -Shape 'gActiveCa'
        $twin = Get-RwaRun -Skus @('EXCHANGESTANDARD') -Shape 'gActiveCa'
        $run.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeFalse -Because 'non-vacuity: Standard supplies no P1'
        $card = Get-Rwa125Card -Run $run -Where 'Plan 1 + Rooms Standard, guest'
        $card.Savings | Should -Be ([decimal]342.00) -Because 'the account (384.00) less Plan 1 (42.00)'
        $card.Savings | Should -Be ([decimal](Get-Rwa125Card -Run $twin -Where 'Plan 1, guest (twin)').Savings + (Get-RwaRoomsAnnual -Rooms 'MEETING_ROOM')) -Because 'Standard adds exactly its own price to its twin''s figure'
        (Get-Rwa125ReplacementText $card.Text) | Should -Not -Match 'Entra ID P1' -Because $card.Text
        $card.Text | Should -Match ([regex]::Escape($script:rwa125Lane))
    }

    It 'where no P1 is owed the card is the one it always was (control: <Case>): the account less Plan 1, no Entra ID P1 leg and no lane sentence' -ForEach @(
        @{ Case = 'the tenant''s guests are covered by the ratio rule'; Shape = 'gActiveCa'; Covered = $true; Ca = $true }
        @{ Case = 'no Conditional Access policy is in scope'; Shape = 'gActive'; Covered = $false; Ca = $false }
    ) {
        $fields = @{}
        if ($Covered) { $fields = @{ B2bGuestsCovered = $true } }
        $run = Get-RwaRun -Skus @('EXCHANGESTANDARD', 'Microsoft_Teams_Rooms_Pro') -Shape $Shape -TenantFields $fields
        if ($Ca) { $run.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because "$Case : non-vacuity, a policy is in scope and it is the rule that takes the question away" }
        else { ([string]$run.Ctx.CaPolicies) | Should -BeNullOrEmpty -Because "$Case : no policy is in scope" }
        $card = Get-Rwa125Card -Run $run -Where $Case
        $card.Savings | Should -Be (416.4d) -Because "$Case : $($card.Text)"
        (Get-Rwa125ReplacementText $card.Text) | Should -Not -Match 'Entra ID P1' -Because "$Case : $($card.Text)"
        $card.Text | Should -Not -Match ([regex]::Escape($script:rwa125Lane)) -Because "$Case : no P1 is required, so no sentence names who prices it"
    }

    It 'a guest-typed ROOM that holds a Teams Rooms licence never reaches the census (control): its one card is GUEST_ROOM_REVIEW at Savings 0 and no guest figure is booked' {
        $run = Get-RwaRun -Skus @('EXCHANGESTANDARD', 'Microsoft_Teams_Rooms_Pro') -Shape 'gRoom' -ExtraTraits @('ca')
        $run.Ctx.IsGuest | Should -BeTrue
        $run.Ctx.IsRoomOrEquipment | Should -BeTrue
        $run.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because 'non-vacuity: a policy is in scope'
        (Get-RwaCards -Recs $run.Recs -Tags @('GUEST_REVIEW')).Count | Should -Be 0 -Because (Get-RwaTexts $run.Recs)
        $cards = Get-RwaCards -Recs $run.Recs -Tags @('GUEST_ROOM_REVIEW')
        $cards.Count | Should -Be 1 -Because (Get-RwaTexts $run.Recs)
        $cards[0].Savings | Should -BeOfType ([decimal])
        $cards[0].Savings | Should -Be ([decimal]0)
    }

    It 'a guest with no mailbox object holding Teams Rooms Pro alone is a classification review (2026-11-22), no longer the whole account at Tier 1 with the Rooms licence stamped (416.40): 125 books no guest figure, and 110''s card is still the Review card of finding B1' {
        $rooms = 'Microsoft_Teams_Rooms_Pro'
        $label = 'Rooms Pro alone, guest, no mailbox object'
        $run = Get-RwaRun -Skus @($rooms) -Shape 'gNoMbxCa'
        $twin = Get-RwaRun -Skus @('INTUNE_A') -Shape 'gNoMbxCa'
        $run.Ctx.MailboxLocation | Should -BeExactly 'None' -Because "$label : non-vacuity"
        $run.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeTrue -Because "$label : non-vacuity, the account's own set holds the Rooms P1"
        [decimal]$run.Ctx.AnnualCost | Should -Be (416.4d) -Because "$label : non-vacuity, this is what a Tier-1 re-inflation would book"
        (Get-RwaCards -Recs $run.Recs -Tags @('GUEST_REVIEW')).Count | Should -Be 0 -Because "$label : the Rooms licence is not reclaimed on guest status alone -- $(Get-RwaTexts $run.Recs)"
        $review = Get-RwaCards -Recs $run.Recs -Tags @('GUEST_ROOM_REVIEW')
        $review.Count | Should -Be 1 -Because (Get-RwaTexts $run.Recs)
        $review[0].Savings | Should -BeOfType ([decimal])
        $review[0].Savings | Should -Be ([decimal]0)
        $review[0].Metadata['MailboxEvidence'] | Should -BeExactly 'NoMailboxObject' -Because "$label : the grid's noMbx trait is a loaded run with no mailbox object for the account"
        # the twin without the Rooms licence reads as it always did (its figure is its own cost): the guest claim the Rooms seat no longer makes
        $twinCard = Get-Rwa125Card -Run $twin -Where "$label (twin)"
        $twinCard.Tier | Should -Be 1
        $twinCard.Text | Should -Match 'are not supplied by the licenses held on it'
        # 110: the Review card, P1 withheld -- the compliance column carries nothing, and the row's primary is the guest card
        $caCards = Get-RwaCards -Recs $run.Recs -Tags @('CA_COMPLIANCE')
        $caCards.Count | Should -Be 1 -Because (Get-RwaTexts $run.Recs)
        $caCards[0].Confidence | Should -BeExactly 'Review'
        $caCards[0].Priority | Should -Be 282
        $caCards[0].ComplianceCost | Should -BeOfType ([decimal])
        $caCards[0].ComplianceCost | Should -Be ([decimal]0)
        Assert-RwaRow -Run $run -Amount ([decimal]0) -Where $label
        $run.Row.$($script:rwa125ComplianceColumn) | Should -BeOfType ([decimal])
        $run.Row.$($script:rwa125ComplianceColumn) | Should -Be ([decimal]0)
    }

    It 'a guest on a run without Exchange reads as the twin does (2026-11-22): the guest card is the twin''s own card -- 42.00, the account less the Rooms licence -- and no longer the whole account at 458.40; the classification review stands beside it and 110 keeps its Review card' {
        $rooms = 'Microsoft_Teams_Rooms_Pro'
        $run = Get-RwaRun -Skus @('EXCHANGESTANDARD', $rooms) -Shape 'gActiveCa' -NoExchange
        $twin = Get-RwaRun -Skus @('EXCHANGESTANDARD') -Shape 'gActiveCa' -NoExchange
        $run.Ctx.MailboxType | Should -BeExactly '' -Because 'non-vacuity: no mailbox type was read'
        [decimal]$run.Ctx.AnnualCost | Should -Be (458.4d) -Because 'non-vacuity: the account holds the Rooms licence the guest card used to book'
        $card = Get-Rwa125Card -Run $run -Where 'Plan 1 + Rooms Pro, guest, no Exchange'
        $twinCard = Get-Rwa125Card -Run $twin -Where 'Plan 1, guest, no Exchange'
        $twinCard.Savings | Should -Be ([decimal]$twin.Ctx.AnnualCost)
        $card.Savings | Should -Be ([decimal]42.00) -Because "the account's own cost less the Rooms licence, as the twin's is its own cost: $($card.Text)"
        (Get-RwaCards -Recs $run.Recs -Tags @('GUEST_REVIEW'))[0].Text | Should -Match ([regex]::Escape($script:rwaLaneNew)) -Because 'non-vacuity: the P1 comes only with the Rooms licence here, so 110 names it and prices nothing'
        Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('GUEST_REVIEW') -Where 'Plan 1 + Rooms Pro, guest, no Exchange' -LaneToOld
        $review = Get-RwaCards -Recs $run.Recs -Tags @('GUEST_ROOM_REVIEW')
        $review.Count | Should -Be 1 -Because (Get-RwaTexts $run.Recs)
        $review[0].Metadata['MailboxEvidence'] | Should -BeExactly 'ExchangeNotCollected'
        $caCards = Get-RwaCards -Recs $run.Recs -Tags @('CA_COMPLIANCE')
        $caCards.Count | Should -Be 1
        $caCards[0].Confidence | Should -BeExactly 'Review'
        $caCards[0].ComplianceCost | Should -BeOfType ([decimal])
        $caCards[0].ComplianceCost | Should -Be ([decimal]0)
    }

    It 'the residual route on a seat with no mailbox object (<Seat>) is the F1''s twin plus the classification review (2026-11-22): the Rooms licence(s) are out of the guest assessment, so the guest card books what the F1 alone books and the row is 090''s swap alone' -ForEach @(
        @{ Seat = 'Teams Rooms Pro'; Rooms = @('Microsoft_Teams_Rooms_Pro') }
        @{ Seat = 'Teams Rooms Pro and the legacy Premium'; Rooms = @('Microsoft_Teams_Rooms_Pro', 'MTR_PREM') }
    ) {
        $label = "F1 + $($Rooms -join ' + '), guest, no mailbox object, 090 holding the F1"
        $run = Get-RwaRun -Skus (@('M365_F1') + $Rooms) -Shape 'gNoMbxCa'
        $twin = Get-RwaRun -Skus @('M365_F1') -Shape 'gNoMbxCa'
        $prior = Get-RwaCards -Recs $run.Recs -Tags @('TEAMS_UNBUNDLING')
        $prior.Count | Should -Be 1 -Because "$label : non-vacuity, 090's swap of the F1 stands -- $(Get-RwaTexts $run.Recs)"
        $prior[0].Savings | Should -Be (5.52d)
        (Get-RwaCards -Recs $run.Recs -Tags @('GUEST_ROOM_REVIEW')).Count | Should -Be 1 -Because "$label : $(Get-RwaTexts $run.Recs)"
        Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('GUEST_REVIEW', 'TEAMS_UNBUNDLING') -Where $label
        (Get-Rwa125Card -Run $run -Where $label).Savings | Should -Be ([decimal]0) -Because "$label : the F1 alone books nothing here, as its twin does"
        Assert-RwaRow -Run $run -Amount (5.52d) -Where $label
        Assert-RwaRow -Run $twin -Amount (5.52d) -Where "$label (twin)"
    }

    It 'the residual route reads the same list (<Seat>): a guest on Microsoft 365 F1 beside the Teams Rooms licence(s) on a mailbox the audit read, the F1 swap already put forward by 090, books the Rooms licence in full and names no replacement P1 for it' -ForEach @(
        @{ Seat = 'Teams Rooms Pro'; Rooms = @('Microsoft_Teams_Rooms_Pro') }
        @{ Seat = 'Teams Rooms Pro and the legacy Premium -- through the F1''s live P1 every Rooms row token would pass a filter that only clears one of them'; Rooms = @('Microsoft_Teams_Rooms_Pro', 'MTR_PREM') }
    ) {
        $label = "F1 + $($Rooms -join ' + '), guest, a user mailbox the audit read, 090 holding the F1"
        # the grid's no-mailbox shape (so 090 swaps the F1) with the mailbox type stated outright as read, in the cloud: the one departure from the grid
        $read = @{ MailboxType = 'UserMailbox'; MailboxLocation = 'Cloud' }
        $run = Get-RwaRun -Skus (@('M365_F1') + $Rooms) -Shape 'gNoMbxCa' -CtxFields $read
        $twin = Get-RwaRun -Skus @('M365_F1') -Shape 'gNoMbxCa' -CtxFields $read
        $run.Ctx.MailboxType | Should -BeExactly 'UserMailbox' -Because "$label : non-vacuity, the type is established, so the Rooms licence is handed back like any other"
        $prior = Get-RwaCards -Recs $run.Recs -Tags @('TEAMS_UNBUNDLING')
        $prior.Count | Should -Be 1 -Because "$label : non-vacuity, 090's swap of the F1 is the earlier card the guest card nets -- $(Get-RwaTexts $run.Recs)"
        $prior[0].Savings | Should -BeOfType ([decimal])
        $prior[0].Savings | Should -Be (5.52d)
        $card = Get-Rwa125Card -Run $run -Where $label
        $card.Savings | Should -Be $script:rwa125RoomsAnnual -Because "$label : the Rooms licence handed back owes no P1 -- the F1 keeps its own through 090's swap -- so the increment is its whole price: $($card.Text)"
        $card.Text | Should -Match 'Handing back [^.]*Microsoft Teams Rooms Pro[^.]* while keeping what a separate assessment of Microsoft 365 F1 already puts forward' -Because $card.Text
        $card.Text | Should -Not -Match 'replacing with: Entra ID P1' -Because $card.Text
        Assert-RwaRow -Run $run -Amount (421.92d) -Where $label
        # the twin: the F1's own swap is all there is, and the inverted whole route books nothing
        (Get-Rwa125Card -Run $twin -Where "$label (twin)").Savings | Should -Be ([decimal]0)
        Assert-RwaRow -Run $twin -Amount (5.52d) -Where "$label (twin)"
    }

    It 'a licence whose row names Entra ID P1 and that has no profile is a supplier through its OWN plan alone (<State>): <Why>' -ForEach @(
        @{ State = 'its own P1 switched off'; Off = @{ 'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)' = @('AAD_PREMIUM') }; Expected = 374.4d; Leg = $false; Why = 'the only live P1 is the Rooms licence''s, so no replacement is owed (the account''s set holds the token, the person''s set does not)' }
        @{ State = 'its own P1 on'; Off = $null; Expected = 297.48d; Leg = $true; Why = 'the licence handed back supplies the P1 itself, so the replacement is priced (control)' }
    ) {
        $donation = 'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)'
        $rooms = 'Microsoft_Teams_Rooms_Pro'
        $label = "$donation ($State) + Rooms Pro, guest, a Conditional Access policy in scope"
        $run = Get-RwaRun -Skus @($donation, $rooms) -Shape 'gActiveCa' -Off $Off
        $run.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeTrue -Because "$label : non-vacuity, the account's own set holds the token either way"
        (Get-LoaPersonalEffectiveSkuSet -Ctx $run.Ctx -Tenant $run.Seat.Tenant).Contains('AAD_PREMIUM') | Should -Be $Leg -Because "$label : the person's set holds it only where the donation licence's own plan is on"
        $card = Get-Rwa125Card -Run $run -Where $label
        $card.Savings | Should -Be $Expected -Because "$label : $($card.Text)"
        if ($Leg) { (Get-Rwa125ReplacementText $card.Text) | Should -Match 'Entra ID P1' -Because "$label : $($card.Text)" }
        else { (Get-Rwa125ReplacementText $card.Text) | Should -Not -Match 'Entra ID P1' -Because "$label : $($card.Text)" }
    }

    It 'the copy of the account that an untyped guest''s arms run on takes the person''s set (2026-11-22): a licence whose row names Entra ID P1 and whose own P1 is switched off is no supplier beside a Teams Rooms licence, on a seat with no mailbox object -- the guest card is its twin''s, with no P1 leg' {
        $donation = 'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)'
        $rooms = 'Microsoft_Teams_Rooms_Pro'
        $off = @{ $donation = @('AAD_PREMIUM') }
        $label = "$donation (its own P1 switched off) + Plan 1 + Rooms Pro, guest, no mailbox object, a Conditional Access policy in scope"
        $run = Get-RwaRun -Skus @($donation, 'EXCHANGESTANDARD', $rooms) -Shape 'gNoMbxCa' -Off $off
        $twin = Get-RwaRun -Skus @($donation, 'EXCHANGESTANDARD') -Shape 'gNoMbxCa' -Off $off
        $run.Ctx.MailboxType | Should -BeExactly '' -Because "$label : non-vacuity, the type is blank"
        $run.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeTrue -Because "$label : non-vacuity, the account's own set holds the P1 of the Rooms licence, the input the census would take for a supplier"
        $twin.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeFalse -Because "$label : non-vacuity, the twin's own set holds none"
        (Get-RwaCards -Recs $run.Recs -Tags @('GUEST_ROOM_REVIEW')).Count | Should -Be 1 -Because "$label : the classification card stands -- $(Get-RwaTexts $run.Recs)"
        (Get-RwaCards -Recs $run.Recs -Tags @('GUEST_REVIEW'))[0].Text | Should -Match ([regex]::Escape($script:rwaLaneNew)) -Because "$label : non-vacuity, the P1 comes only with the Rooms licence (the donation licence's own P1 is off)"
        Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('GUEST_REVIEW') -Where $label -LaneToOld
        (Get-Rwa125ReplacementText (Get-Rwa125Card -Run $run -Where $label).Text) | Should -Not -Match 'Entra ID P1' -Because "$label : no P1 leg is priced for a licence whose own P1 is off"
    }

    It 'a context that never built an EffectiveSkuSet keeps filtering no token: the person''s reading hands the census a $null set for it, and a row-only licence is still a supplier (an EMPTY set would say it is not)' {
        $definitions = @($script:rwaScenarios | Where-Object { $_.Tag -eq 'GUEST_REVIEW' })
        $definitions.Count | Should -Be 1
        $evaluate = $definitions[0].Evaluate
        $spelling = 'M365_SECURITY_COMPLIANCE_FOR_FLW'
        $none = New-RwaSeat -Skus @($spelling) -Shape 'gNoMbxCa'
        $none.Ctx.EffectiveSkuSet = $null
        $noneResult = @(& $evaluate $none.Ctx @{} $none.Tenant)
        $noneResult.Count | Should -Be 1 -Because 'one card from a context without a set'
        $noneResult[0].Savings | Should -BeOfType ([decimal])
        $noneResult[0].Savings | Should -Be ([math]::Round([decimal]$none.Ctx.AnnualCost - $script:rwa125P1, 2)) -Because "the add-on's row carries Entra ID P2 and nothing filters the token: $($noneResult[0].Text)"
        $empty = New-RwaSeat -Skus @($spelling) -Shape 'gNoMbxCa'
        $empty.Ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $emptyResult = @(& $evaluate $empty.Ctx @{} $empty.Tenant)
        $emptyResult.Count | Should -Be 1
        $emptyResult[0].Savings | Should -Be ([decimal]$empty.Ctx.AnnualCost) -Because "non-vacuity: an empty set filters the token, so nothing supplies P1 and the card is the whole account: $($emptyResult[0].Text)"
    }

    It 'the netting of a guest on a shared mailbox holding Teams Rooms Pro, Plan 1 and Teams Phone is held over the telephone service with and without a policy in scope (finding 32): <Seat>, the row is the Teams Phone swap alone' -ForEach @(
        @{ Seat = 'a mailbox of 58 GB'; Shape = 'gSharedMbxBig' }
        @{ Seat = 'a mailbox on litigation hold'; Shape = 'gSharedMbxHold' }
    ) {
        foreach ($scoped in @($false, $true)) {
            $extra = @()
            if ($scoped) { $extra = @('ca') }
            $label = "$Seat, Plan 1 + Rooms Pro + Teams Phone, policy in scope: $scoped"
            $run = Get-RwaRun -Skus @('EXCHANGESTANDARD', 'Microsoft_Teams_Rooms_Pro', 'MCOEV') -Shape $Shape -ExtraTraits $extra
            if ($scoped) { $run.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because "$label : non-vacuity" }
            else { ([string]$run.Ctx.CaPolicies) | Should -BeNullOrEmpty -Because "$label : non-vacuity" }
            # Scenario 105's swap keeps the telephone service (Teams Shared Devices includes Teams Phone); the guest route would end it, so that card books nothing.
            $swap = @(Get-RwaCards -Recs $run.Recs -Tags @('TEAMS_PHONE_RIGHTSIZE'))
            $swap.Count | Should -Be 1 -Because "$label : the Teams Phone swap books beside the guest card"
            $swap[0].Savings | Should -BeOfType ([decimal])
            $swap[0].Savings | Should -Be (74.4d) -Because "$label : (8.70 - 2.50) x 12"
            $card = Get-Rwa125Card -Run $run -Where $label
            $card.Savings | Should -BeOfType ([decimal])
            $card.Savings | Should -Be 0 -Because "$label : $($card.Text)"
            $card.Metadata['TeamsPhoneBlockedSkus'] | Should -Contain 'MCOEV'
            Assert-RwaRow -Run $run -Amount 74.4d -Where $label
        }
    }
}
