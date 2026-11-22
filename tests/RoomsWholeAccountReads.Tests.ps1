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
# mailbox get none of the three cards (160 owns the room), so the person's reading is never consulted for a room.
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
            [Parameter(Mandatory)][string[]]$Skus,
            [Parameter(Mandatory)][string]$Shape,
            [string[]]$ExtraTraits = @(),
            [hashtable]$Off = $null
        )
        $grid = $script:rwaGrid
        if (-not $grid.Shapes.ContainsKey($Shape)) { throw "the grid has no shape '$Shape'" }
        $traits = @($grid.Shapes[$Shape]) + @($ExtraTraits | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $upn = [string]$grid.Base.UPN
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
        $tenant = @{}
        foreach ($key in @($grid.Tenant.Keys)) { $tenant[$key] = Copy-RwaPlain -Value $grid.Tenant[$key] }
        $tenant.SkuData = $script:rwaSku
        $tenant.TenantFamily = 'Enterprise'
        $tenant.Lookups = @{ Activations = @{} }
        $tenant.UserLicenseOffTokensMap = @{}
        if ($null -ne $maps) {
            $tenant.UserDisabledPlansMap = @{ $upn = $maps.Flat }
            $tenant.UserLicenseOffTokensMap = @{ $upn = $maps.OffMap }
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
        param([Parameter(Mandatory)][string[]]$Skus, [Parameter(Mandatory)][string]$Shape, [string[]]$ExtraTraits = @(), [hashtable]$Off = $null)
        $offKey = if ($null -eq $Off) { '' } else { (@($Off.Keys | Sort-Object | ForEach-Object { "$_=" + (@($Off[$_]) -join ',') }) -join ';') }
        $key = "$($Skus -join '+')|$Shape|$($ExtraTraits -join ',')|$offKey"
        if (-not $script:rwaRuns.ContainsKey($key)) { $script:rwaRuns[$key] = Invoke-RwaSet (New-RwaSeat -Skus $Skus -Shape $Shape -ExtraTraits $ExtraTraits -Off $Off) }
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
        param($Run, $Twin, [string[]]$Tags, [string]$Where)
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
            $card.Text | Should -BeExactly $twinCard.Text -Because "$Where : $($card.Tag) says what the twin says"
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
        }
        @($script:rwaSku.SuiteIncludes['Microsoft_Teams_Rooms_Pro']) | Should -Contain 'AAD_PREMIUM'
        @($script:rwaSku.SuiteIncludes['MTR_PREM']) | Should -Contain 'AAD_PREMIUM'
        @($script:rwaSku.SuiteIncludes['MEETING_ROOM']) | Should -Not -Contain 'AAD_PREMIUM' -Because 'Teams Rooms Standard names Intune and no Entra ID P1: its seats are the control of every pair below'
        @($script:rwaSku.SuiteIncludes['MEETING_ROOM']) | Should -Contain 'INTUNE_A'
    }
}

Describe 'Scenario 260 on a person holding Business Premium beside a Teams Rooms licence -- the downgrade reads the licences that cover the person (follow-up to PR #419, 2026-11-22)' {
    # Business Premium to Business Standard strips Entra ID P1 (any Conditional Access policy the person is in scope of relies on it) and Defender for Office 365. Where the person depends on either, its
    # replacement is netted out of the saving, unless the licence being removed never supplied it: Business Premium's own plan can be switched off. THE REGRESSION is that case beside Teams Rooms Pro
    # or the legacy Premium: the account's set held the P1 of the Rooms licence, the term read it as the source, no licence that covers the person survived, and on the shipped price list the netting
    # (Entra ID P1) exceeds the whole saving, so the card was withdrawn. The twin books it.

    It 'Business Premium''s own Entra ID P1 plan switched off beside <Rooms>: the card is the twin''s (<Where>, <Amount> at <Confidence>)' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Where = 'Conditional Access tenant-wide and a Defender policy in scope'; Shape = 'nonGuestActiveCaWideMdo'; Extra = @(); Amount = [decimal]55.56; Confidence = 'Review' }
        @{ Rooms = 'MTR_PREM'; Where = 'Conditional Access tenant-wide and a Defender policy in scope'; Shape = 'nonGuestActiveCaWideMdo'; Extra = @(); Amount = [decimal]55.56; Confidence = 'Review' }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Where = 'Conditional Access tenant-wide alone'; Shape = 'nonGuestActive'; Extra = @('caTenantWide'); Amount = [decimal]76.32; Confidence = 'Medium' }
        @{ Rooms = 'MTR_PREM'; Where = 'Conditional Access tenant-wide alone'; Shape = 'nonGuestActive'; Extra = @('caTenantWide'); Amount = [decimal]76.32; Confidence = 'Medium' }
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
        $offCard = Assert-RwaCard -Run $offTwin -Tag 'BIZ_PREMIUM_WASTE' -Amount ([decimal]55.56) -Confidence 'Review' -Where "$label with its own P1 off (twin)"
        $offCard.Savings | Should -BeGreaterThan 0
    }

    It 'Teams Rooms Standard carries no Entra ID P1 in its row, so its seat reads as the twin with the plan off or on (control)' {
        foreach ($state in @(
                @{ Shape = 'nonGuestActiveCaWideMdo'; Extra = @(); Amount = [decimal]55.56; Confidence = 'Review' }
                @{ Shape = 'nonGuestActive'; Extra = @('caTenantWide'); Amount = [decimal]76.32; Confidence = 'Medium' }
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
        @{ State = 'on'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Off = $null; Amount = [decimal]55.56; Confidence = 'Review' }
        @{ State = 'on'; Rooms = 'MTR_PREM'; Off = $null; Amount = [decimal]55.56; Confidence = 'Review' }
        @{ State = 'on'; Rooms = 'MEETING_ROOM'; Off = $null; Amount = [decimal]55.56; Confidence = 'Review' }
        @{ State = 'switched off'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Off = @{ 'SPB' = @('ATP_ENTERPRISE') }; Amount = [decimal]76.32; Confidence = 'Medium' }
        @{ State = 'switched off'; Rooms = 'MTR_PREM'; Off = @{ 'SPB' = @('ATP_ENTERPRISE') }; Amount = [decimal]76.32; Confidence = 'Medium' }
        @{ State = 'switched off'; Rooms = 'MEETING_ROOM'; Off = @{ 'SPB' = @('ATP_ENTERPRISE') }; Amount = [decimal]76.32; Confidence = 'Medium' }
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
        $twinCard = Assert-RwaCard -Run $twin -Tag 'BIZ_PREMIUM_WASTE' -Amount ([decimal]55.56) -Confidence 'Review' -Where "$label (twin: SPB + EMS)"
        $twinCard.Text | Should -Match ([regex]::Escape($script:rwaEntraSurvivorSentence)) -Because 'the live wording the Rooms regressions deny: EMS is a user licence that stays'
        $run = Get-RwaRun -Skus @('SPB', 'EMS', $Rooms) -Shape 'nonGuestActiveCaWideMdo' -Off $off
        $null = Assert-RwaCard -Run $run -Tag 'BIZ_PREMIUM_WASTE' -Amount ([decimal]55.56) -Confidence 'Review' -Where $label
        Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('BIZ_PREMIUM_WASTE') -Where $label
        Assert-RwaRow -Run $run -Amount ([decimal]55.56) -Where $label
    }
}

Describe 'Scenario 025 on a shared mailbox holding a premium suite beside a Teams Rooms licence -- the switch to Exchange Online (Plan 2) nets the P1 only the mailbox''s own licences supply (follow-up to PR #419, 2026-11-22)' {
    # The card replaces the account's whole priced stack with Exchange Online (Plan 2), which carries no Entra ID P1: where the mailbox is in Conditional Access scope the replacement is netted, if the
    # suite supplies the P1. A shared mailbox is no room device, so (owner ruling 2026-11-21) the P1 in a Rooms row is not the mailbox's and no Rooms licence is read as keeping it -- the settled
    # controls below. THE REGRESSION is the same shape as 260, and wider because this scenario has no source-row term: a suite that supplies NO P1 -- its own plan switched off, or a row that names none
    # (Office 365 E3) -- beside a Rooms licence, where the account's set held the Rooms licence's P1 and the card netted a replacement for a P1 the switch does not take away. The unpriced Premium is
    # outside the card's claim and stays on the account; the priced Pro is inside the figure.

    It 'a suite that supplies no Entra ID P1 (<Why>) beside the unpriced <Rooms>: the figure and the card are the twin''s (<Base>, <Amount>)' -ForEach @(
        @{ Base = 'SPE_E3'; Rooms = 'MTR_PREM'; Off = @{ 'SPE_E3' = @('AAD_PREMIUM') }; Why = 'its own plan switched off'; Amount = [decimal]372.48 }
        @{ Base = 'SPE_E5'; Rooms = 'MTR_PREM'; Off = @{ 'SPE_E5' = @('AAD_PREMIUM') }; Why = 'its own plan switched off'; Amount = [decimal]628.92 }
        @{ Base = 'ENTERPRISEPACK'; Rooms = 'MTR_PREM'; Off = $null; Why = 'its row names none, Office 365 E3'; Amount = [decimal]227.40 }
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
        @{ Base = 'SPE_E3'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Off = @{ 'SPE_E3' = @('AAD_PREMIUM') }; Why = 'its own plan switched off'; TwinAmount = [decimal]372.48 }
        @{ Base = 'SPE_E5'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Off = @{ 'SPE_E5' = @('AAD_PREMIUM') }; Why = 'its own plan switched off'; TwinAmount = [decimal]628.92 }
        @{ Base = 'ENTERPRISEPACK'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Off = $null; Why = 'its row names none, Office 365 E3'; TwinAmount = [decimal]227.40 }
    ) {
        $label = "$Base ($Why) + $Rooms, shared mailbox, a Conditional Access policy in scope"
        $roomsAnnual = Get-RwaRoomsAnnual -Rooms $Rooms
        $roomsAnnual | Should -Be ([decimal]416.40) -Because 'non-vacuity: Teams Rooms Pro is priced (34.70 a month), so it is inside the whole-account figure the card books'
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
        $card = Assert-RwaCard -Run $run -Tag 'NON_HUMAN_PREMIUM' -Amount ([decimal]372.48 + $roomsAnnual) -Confidence 'High' -Where $label
        $card.Text | Should -Not -Match $script:rwaNettedP1Needle
        Assert-RwaRow -Run $run -Amount ([decimal]372.48 + $roomsAnnual) -Where $label
        (Get-RwaCards -Recs $twin.Recs -Tags @('NON_HUMAN_PREMIUM'))[0].Savings | Should -Be ([decimal]372.48)
    }

    It 'THE SETTLED CONTROLS: <Base> beside the unpriced Teams Rooms Premium nets the Entra ID P1 replacement with a Conditional Access policy in scope (<WithCa>) and none with Conditional Access collected and the mailbox outside it (<WithoutCa>) (control)' -ForEach @(
        @{ Base = 'SPE_E3'; WithCa = [decimal]295.56; WithoutCa = [decimal]372.48 }
        @{ Base = 'SPE_E5'; WithCa = [decimal]552.00; WithoutCa = [decimal]628.92 }
    ) {
        $rooms = 'MTR_PREM'
        $p1Annual = [math]::Round([decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM') * 12, 2)
        $p1Annual | Should -Be ([decimal]76.92) -Because '6.41 x 12, from the live price map'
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
        $twinCard = Assert-RwaCard -Run $twin -Tag 'NON_HUMAN_PREMIUM' -Amount ([decimal]316.32) -Confidence 'High' -Where "$label (twin)"
        $card = Assert-RwaCard -Run $run -Tag 'NON_HUMAN_PREMIUM' -Amount ([decimal]316.32 + $roomsAnnual) -Confidence 'High' -Where $label
        $card.Text | Should -Not -Match 'Defender for Office 365 \(MDO P1\)' -Because "$label : no Defender replacement is netted on the twin, so none on the seat -- $($card.Text)"
        Assert-RwaRow -Run $run -Amount ([decimal]316.32 + $roomsAnnual) -Where $label
    }
}

Describe 'Scenario 080 on a person who uses the web and mobile apps only, holding a premium suite beside a Teams Rooms licence -- the rescue reads the licences that cover the person (follow-up to PR #419, 2026-11-22)' {
    # The archive rescue moves the seat to a cheaper plan that carries no Entra ID P1 or Defender for Office 365, and prices what the person depends on back into the target. The Entra ID P1 term has two
    # halves: the removed suite's OWN row (so Office 365 E3, whose row names no P1, never owes it) and the set of licences that supply P1 today. THE REGRESSION: with the suite's own P1 plan switched
    # off, the set half was satisfied by the P1 of a Rooms licence, and the target was priced with a P1 the downgrade does not take away. The standard path (the F3 target) nets Defender only.

    It 'the suite''s own Entra ID P1 plan switched off beside <Rooms>: the archive rescue books the twin''s figure (<Base>, <Amount>)' -ForEach @(
        @{ Base = 'SPE_E3'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Amount = [decimal]319.68 }
        @{ Base = 'SPE_E3'; Rooms = 'MTR_PREM'; Amount = [decimal]319.68 }
        @{ Base = 'SPE_E5'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Amount = [decimal]576.12 }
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
        @{ Base = 'SPE_E3'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Amount = [decimal]242.76 }
        @{ Base = 'SPE_E3'; Rooms = 'MTR_PREM'; Amount = [decimal]242.76 }
        @{ Base = 'SPE_E3'; Rooms = 'MEETING_ROOM'; Amount = [decimal]242.76 }
        @{ Base = 'SPE_E5'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Amount = [decimal]499.20 }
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
        $null = Assert-RwaCard -Run $run -Tag 'FRONTLINE_RESCUE' -Amount ([decimal]319.68) -Confidence 'Medium' -Where $label
        Assert-RwaEqualsTwin -Run $run -Twin $twin -Tags @('FRONTLINE_RESCUE') -Where $label
        Assert-RwaRow -Run $run -Amount ([decimal]319.68) -Where $label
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
        @{ State = 'on'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Path = 'rescue'; Off = $null; Tag = 'FRONTLINE_RESCUE'; Amount = [decimal]242.76 }
        @{ State = 'switched off'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Path = 'rescue'; Off = @{ 'SPE_E3' = @('ATP_ENTERPRISE') }; Tag = 'FRONTLINE_RESCUE'; Amount = [decimal]263.52 }
        @{ State = 'switched off'; Rooms = 'MTR_PREM'; Path = 'rescue'; Off = @{ 'SPE_E3' = @('ATP_ENTERPRISE') }; Tag = 'FRONTLINE_RESCUE'; Amount = [decimal]263.52 }
        @{ State = 'switched off'; Rooms = 'MEETING_ROOM'; Path = 'rescue'; Off = @{ 'SPE_E3' = @('ATP_ENTERPRISE') }; Tag = 'FRONTLINE_RESCUE'; Amount = [decimal]263.52 }
        @{ State = 'on'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Path = 'standard'; Off = $null; Tag = 'FRONTLINE'; Amount = [decimal]346.20 }
        @{ State = 'on'; Rooms = 'MTR_PREM'; Path = 'standard'; Off = $null; Tag = 'FRONTLINE'; Amount = [decimal]346.20 }
        @{ State = 'switched off'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Path = 'standard'; Off = @{ 'SPE_E3' = @('ATP_ENTERPRISE') }; Tag = 'FRONTLINE'; Amount = [decimal]366.96 }
        @{ State = 'switched off'; Rooms = 'MTR_PREM'; Path = 'standard'; Off = @{ 'SPE_E3' = @('ATP_ENTERPRISE') }; Tag = 'FRONTLINE'; Amount = [decimal]366.96 }
        @{ State = 'switched off'; Rooms = 'MEETING_ROOM'; Path = 'standard'; Off = @{ 'SPE_E3' = @('ATP_ENTERPRISE') }; Tag = 'FRONTLINE'; Amount = [decimal]366.96 }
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
