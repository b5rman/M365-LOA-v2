using module ..\modules\Classes.psm1

# Scenario 070 and a Teams Rooms licence: two owner rulings of 2026-11-21 (the rooms follow-ups, items 1 and 3).
#
# FOLLOW-UP 1 -- A TEAMS ROOMS LICENCE PROVIDES NOTHING TO A PERSON. A Teams Rooms licence is a DEVICE licence. Teams Rooms Pro can cover the room device (a room mailbox:
# ctx.IsRoomOrEquipment); its presence on the same account is insufficient to establish coverage for a PERSON (every other mailbox kind, shared mailboxes included). Scenario 070
# used to read a standalone Entra ID P1, Intune, Teams Phone or Audio Conferencing beside a Rooms licence as "included in Microsoft Teams Rooms Pro" and booked its price at High on a
# person's account. Now a Rooms licence provides a licence that is not a Rooms licence only on a room device: one guard in the candidate loop, above BOTH passes, so Pass 1 (a part
# number, a coverage alias), the held path (a plan switched off on the Rooms licence) and Pass 2 (a child suite, the all-plans-disabled arm) are covered by position. A user suite on the
# account still triggers the normal detection and names itself.
#
# FOLLOW-UP 3 -- LEGACY ROOMS PREMIUM BESIDE CURRENT ROOMS PRO IS A POSSIBLE TRANSITION. MTR_PREM (Teams Rooms Premium, withdrawn from sale on 2022-09-06) beside a current Teams Rooms Pro
# licence used to book "Teams Rooms Pro fully covered by Teams Rooms Premium" (416.40 a year, High). Microsoft lets a legacy licence run until its subscription ends and an overlap is expected
# while rooms move over, so neither licence of such a pair is ever put forward as a duplicate of the other and the account gets ONE Savings-0 review note (tag DUPLICATE_NOTE, Priority 282, the
# informational band) whatever the mailbox is. The two roles are read through Helpers' Test-SkuIsTeamsRoomsLegacyPremium and Test-SkuIsTeamsRoomsProCurrent, two roles inside the one set of
# Teams Rooms part numbers, so scenario 070 keeps no list of its own (tests/Scenario070Order.Tests.ps1, test D, pins that).
#
# HOW THE SEATS ARE BUILT. Every seat goes through the REAL Build-UserContext over synthetic lookups (contoso.com names), so IsRoomOrEquipment, EffectiveSkuSet and AnnualCost come from
# product code; the scenario set runs in its real order (Import-Scenarios / Invoke-Scenarios) and the row is the real Build-UserRow. "070 alone" passes only the DUPLICATE scenario. The two
# switched-off maps a real run builds (the flat set and the per-licence map) come from SkuInventory's OWN builders.
#
# CONTROLS vs REGRESSIONS. A test or assertion marked (control) passes on the code from before these rulings (master 3420ad0): it is there so that a change cannot satisfy the regressions by
# deleting what 070 must keep doing (a room still gets Entra ID P1 beside Rooms Pro, a user suite still claims a standalone, Rooms vs Rooms is still compared). Every other test fails on that
# code; each one that mixes a control with a decisive assertion is red there through the decisive one.

BeforeAll {
    # Every module this file needs, imported here so it passes when run alone. Helpers' catalogue and price state is built AFTER the imports (as the post-processors do), so every price reads
    # what the shipped list says whatever ran before.
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:rf70InventoryModule = Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -DisableNameChecking -PassThru
    $script:rf70Root = (Resolve-Path "$PSScriptRoot\..").Path
    # The instant every seat is built at: its sign-in dates are 20 days before it, so no seat turns dormant as the wall clock moves on.
    $script:rf70Now = [datetime]::new(2026, 11, 21, 0, 0, 0, [System.DateTimeKind]::Utc)
    $script:rf70Sku = Initialize-SkuData -ScriptRoot $script:rf70Root -WarningAction SilentlyContinue 6>$null
    $script:rf70Scenarios = @(Import-Scenarios -Path (Join-Path $script:rf70Root 'scenarios'))
    $script:rf70Duplicate = @($script:rf70Scenarios | Where-Object { $_.Tag -eq 'DUPLICATE' })
    if ($script:rf70Duplicate.Count -ne 1) { throw "expected one scenario tagged DUPLICATE, found $($script:rf70Duplicate.Count)" }
    $script:rf70DupTags = @('DUPLICATE', 'DUPLICATE_REVIEW')
    $script:rf70MoneyColumn = 'Estimated Annual Savings (EUR)'
    # The catalogue as shipped, read off disk: the display names are what the two roles are pinned against.
    $script:rf70Json = Get-Content -LiteralPath (Join-Path $script:rf70Root 'data\M365SkuData.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $script:rf70Names = @($script:rf70Json.skuFriendlyNames.PSObject.Properties | ForEach-Object { [string]$_.Name })
    # The owner's wording of the transition note, with the two names of a seat inserted: three sentences, each one self-contained (the dashboard splits at a full stop followed by a capital, and a
    # pronoun-led sentence would become its own orphan bullet).
    function script:Get-Rf70TransitionText {
        param([string]$Legacy, [string]$Current)
        return "Review possible Teams Rooms license transition -- this account holds both $(Resolve-SkuFriendlyName $Legacy), a legacy license, and $(Resolve-SkuFriendlyName $Current). Microsoft lets a legacy Teams Rooms license run until its subscription ends, and an overlap is expected while rooms move to the current license, so neither license is put forward as redundant here and no saving is counted. Consider confirming when the legacy subscription expires and whether the move to $(Resolve-SkuFriendlyName $Current) is complete before releasing either license."
    }

    # The two switched-off maps a real run builds, from SkuInventory's OWN helpers. $Off maps a held part number to the plan tokens switched off on THAT licence (plan names equal the catalogue
    # tokens; MCOEV, MCOMEETADV, INTUNE_A, AAD_PREMIUM and the Intune tokens of Enterprise Mobility + Security are those plans' names too).
    function script:Get-Rf70OffMaps {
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
        $module = $script:rf70InventoryModule
        $planToId = & $module { param($namesArg, $suiteArg) Get-LoaPlanNameToStringIdMap -ServicePlanNames $namesArg -SuiteIncludes $suiteArg } $names.ToArray() $script:rf70Sku.SuiteIncludes
        $offMap = & $module { param($assignedArg, $plansArg, $mapArg, $partsArg, $suiteArg) Get-LoaUserLicenseOffTokenMap -AssignedLicenses $assignedArg -SkuIdToServicePlans $plansArg -PlanNameToStringId $mapArg -SkuIdToPartNumber $partsArg -SuiteIncludes $suiteArg } $assigned.ToArray() $plansBySku $planToId $partBySku $script:rf70Sku.SuiteIncludes
        $flatSet = & $module { param($assignedArg, $plansArg, $mapArg, $partsArg, $suiteArg) Get-LoaUserDisabledPlanSet -AssignedLicenses $assignedArg -SkuIdToServicePlans $plansArg -PlanNameToStringId $mapArg -SkuIdToPartNumber $partsArg -SuiteIncludes $suiteArg } $assigned.ToArray() $plansBySku $planToId $partBySku $script:rf70Sku.SuiteIncludes
        # non-vacuity: SkuInventory's own maps record every token as switched off, on that licence and in the flat set
        foreach ($sku in @($Off.Keys)) {
            foreach ($token in @($Off[$sku])) {
                if (-not $flatSet.Contains($token)) { throw "SkuInventory's flat set does not record $token as switched off" }
                if (-not ($offMap.ContainsKey($sku) -and $offMap[$sku].Contains($token))) { throw "SkuInventory's per-licence map does not record $token as switched off on $sku" }
            }
        }
        return @{ OffMap = $offMap; Flat = $flatSet }
    }

    # One seat as the audit builds it: the REAL Build-UserContext over synthetic lookups. $Off (part number -> switched-off tokens) gives the seat the two maps exactly as SkuInventory hands them to
    # the orchestrator (the flat set always; the per-licence map unless -PerLicence is $false, as an inventory from before the map supplies it). $SkuData lets a test hand the seat its own catalogue.
    function script:New-Rf70Seat {
        param(
            [Parameter(Mandatory)][string[]]$Skus,
            [ValidateSet('RoomMailbox', 'UserMailbox', 'SharedMailbox', 'EquipmentMailbox')][string]$Mailbox = 'RoomMailbox',
            [hashtable]$Off = $null,
            [bool]$PerLicence = $true,
            [hashtable]$SkuData = $script:rf70Sku
        )
        $isRoomKind = ($Mailbox -in @('RoomMailbox', 'EquipmentMailbox'))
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
            $maps = Get-Rf70OffMaps -Skus $Skus -Off $Off
            $inventory.UserDisabledPlansMap[$upn] = $maps.Flat
            if ($PerLicence) { $inventory.UserLicenseOffTokensMap = @{ $upn = $maps.OffMap } }
        }
        $inventory.LkpMailboxType[$upn] = $Mailbox
        $inventory.LkpSignIn[$upn] = @{ lastSignInDateTime = '2026-11-01T00:00:00Z'; lastNonInteractiveSignInDateTime = '2026-11-01T00:00:00Z' }
        $lookups = @{ ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' }
        $lookups.Email[$upn] = if ($isRoomKind) { [pscustomobject]@{ 'Send Count' = 0; 'Receive Count' = 0; 'Read Count' = 0 } } else { [pscustomobject]@{ 'Send Count' = 25; 'Receive Count' = 120; 'Read Count' = 90 } }
        $lookups.Mailbox[$upn] = [pscustomobject]@{ 'Storage Used (Byte)' = (10 * 1MB); 'Item Count' = 10; 'Has Archive' = 'False' }
        $tenant = @{
            SkuData = $SkuData; AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 90; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; Lookups = $lookups; ExoConnected = $true; ExoDataPopulated = $true
        }
        # A run has the per-license map, empty where no plan is off: without it no license that stays is shown to keep the telephone service (finding 32).
        $tenant.UserLicenseOffTokensMap = if ($inventory.ContainsKey('UserLicenseOffTokensMap')) { $inventory.UserLicenseOffTokensMap } else { @{} }
        $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -EntraData $entra -ExoData $exo -SkuData $SkuData -Thresholds $thresholds -Now $script:rf70Now
        if ($null -eq $ctx) { throw "Build-UserContext returned no context for $upn" }
        if ([bool]$ctx.IsRoomOrEquipment -ne $isRoomKind) { throw "the seat is not a ${Mailbox} -- IsRoomOrEquipment reads $($ctx.IsRoomOrEquipment)" }
        return @{ Ctx = $ctx; Tenant = $tenant; Inventory = $inventory }
    }
    # 070 alone: only the DUPLICATE scenario. A scenario that threw would read as "no card", so a thrown scenario fails the run here.
    function script:Invoke-Rf70Alone {
        param($Seat)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:rf70Duplicate -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'scenario 070 threw on this seat, which would read as no card' }
        return @{ Recs = $recs }
    }
    # The whole scenario set in its real order, then the real row.
    function script:Invoke-Rf70Set {
        param($Seat)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:rf70Scenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat, which would read as no card' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        return @{ Recs = $recs; Row = $row }
    }
    # The cards of the given tags of a run, in tag order, as a leading-comma array (an empty or one-item result stays an array).
    function script:Get-Rf70Cards {
        param($Recs, [string[]]$Tags)
        return , @($Recs | Where-Object { $_.Tag -in $Tags } | Sort-Object -Stable -Property Tag)
    }
    function script:Get-Rf70Flagged {
        param($Rec)
        if ($null -ne $Rec.Metadata -and $Rec.Metadata.ContainsKey('FlaggedSkus')) { return (@($Rec.Metadata['FlaggedSkus']) -join ',') }
        return ''
    }
    function script:Get-Rf70Texts {
        param($Recs)
        return (@($Recs | ForEach-Object { "$($_.Tag): $($_.Text)" }) -join ' | ')
    }
    function script:Get-Rf70Annual {
        param([string]$Sku)
        return [math]::Round([decimal](Get-SkuMonthlyPrice $Sku) * 12, 2)
    }
    # The tags of a row's 'All Tags' cell, one per element.
    function script:Get-Rf70RowTags {
        param($Row)
        return @("$($Row.'All Tags')" -split '\s*;\s*' | Where-Object { $_ })
    }
    # The row's money, asserted present and a [decimal] before its value (a [decimal] cast of a blank cell reads 0 and passes a typed-zero check).
    function script:Assert-Rf70Row {
        param($Row, [decimal]$Amount, [string]$Where)
        $Row.PSObject.Properties[$script:rf70MoneyColumn] | Should -Not -BeNullOrEmpty -Because "$Where : the row carries the '$($script:rf70MoneyColumn)' column"
        $Row.$($script:rf70MoneyColumn) | Should -BeOfType ([decimal])
        $Row.$($script:rf70MoneyColumn) | Should -Be $Amount -Because "$Where : the row books $($Row.$($script:rf70MoneyColumn)) as '$($Row.'Savings Breakdown')'"
    }
    # No DUPLICATE or DUPLICATE_REVIEW card, and (given the row) no DUPLICATE in its tags or its savings breakdown and a row amount that is the sum of what the other cards book.
    function script:Assert-Rf70NoDuplicate {
        param($Recs, $Row = $null, [string]$Where)
        $dups = Get-Rf70Cards -Recs $Recs -Tags $script:rf70DupTags
        $dups.Count | Should -Be 0 -Because "$Where : no DUPLICATE or DUPLICATE_REVIEW card: $(Get-Rf70Texts $Recs)"
        if ($null -ne $Row) {
            @(Get-Rf70RowTags $Row | Where-Object { $_ -in $script:rf70DupTags }).Count | Should -Be 0 -Because "$Where : the row's tags carry no DUPLICATE: $($Row.'All Tags')"
            "$($Row.'Savings Breakdown')" | Should -Not -Match 'DUPLICATE' -Because "$Where : the row's savings breakdown carries no DUPLICATE: $($Row.'Savings Breakdown')"
            $Row.PSObject.Properties[$script:rf70MoneyColumn] | Should -Not -BeNullOrEmpty
            $Row.$($script:rf70MoneyColumn) | Should -BeOfType ([decimal])
        }
    }
    # Two runs hold the same DUPLICATE / DUPLICATE_REVIEW cards: the same tags, and for each the same figure, confidence, tier, stamp and text.
    function script:Assert-Rf70SameDuplicateCards {
        param($Run, $Twin, [string]$Where)
        $cards = Get-Rf70Cards -Recs $Run.Recs -Tags $script:rf70DupTags
        $twinCards = Get-Rf70Cards -Recs $Twin.Recs -Tags $script:rf70DupTags
        (@($cards | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly (@($twinCards | ForEach-Object { $_.Tag }) -join ',') -Because "$Where : the same cards as the twin without the Rooms licence: $(Get-Rf70Texts $Run.Recs)"
        for ($index = 0; $index -lt $cards.Count; $index++) {
            $card = $cards[$index]; $twinCard = $twinCards[$index]
            $card.Savings | Should -BeOfType ([decimal])
            $card.Savings | Should -Be ([decimal]$twinCard.Savings) -Because "$Where : $($card.Tag) books what the twin books"
            $card.Confidence | Should -BeExactly $twinCard.Confidence -Because "$Where : $($card.Tag) confidence"
            $card.Tier | Should -Be $twinCard.Tier -Because "$Where : $($card.Tag) tier"
            (Get-Rf70Flagged $card) | Should -BeExactly (Get-Rf70Flagged $twinCard) -Because "$Where : $($card.Tag) stamps what the twin stamps"
            $card.Text | Should -BeExactly $twinCard.Text -Because "$Where : $($card.Tag) says what the twin says"
        }
    }
    # A deep copy of a catalogue: hashtables, generic dictionaries, HashSets and arrays are copied (comparers kept); anything else is a value or a string and is shared. A test that changes a
    # catalogue changes its OWN copy.
    function script:Copy-Rf70Value {
        param($Value)
        if ($null -eq $Value -or $Value -is [string]) { return $Value }
        if ($Value -is [hashtable]) {
            $copy = @{}
            foreach ($key in @($Value.Keys)) { $copy[$key] = Copy-Rf70Value -Value $Value[$key] }
            return $copy
        }
        $valueType = $Value.GetType()
        if ($valueType.IsGenericType -and ($valueType.GetGenericTypeDefinition() -eq [System.Collections.Generic.HashSet`1] -or $valueType.GetGenericTypeDefinition() -eq [System.Collections.Generic.Dictionary`2])) {
            return , [System.Activator]::CreateInstance($valueType, @($Value, $Value.Comparer))
        }
        if ($Value -is [array]) { return , @(foreach ($item in $Value) { Copy-Rf70Value -Value $item }) }
        return $Value
    }
    # A prior-results dictionary as Invoke-Scenarios builds it (tag -> list of recs), from simple specs; for a test that runs 070's Evaluate against chosen earlier cards.
    function script:New-Rf70Priors {
        param([hashtable[]]$Specs)
        $priors = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($spec in $Specs) {
            $rec = [Recommendation]::new()
            $rec.Tag = [string]$spec.Tag; $rec.Savings = [decimal]$spec.Savings; $rec.Tier = [int]$spec.Tier
            if (-not $priors.ContainsKey($rec.Tag)) { $priors[$rec.Tag] = [System.Collections.Generic.List[Recommendation]]::new() }
            $priors[$rec.Tag].Add($rec)
        }
        return , $priors
    }
    # What Helpers' set literal holds, read through the parser (the parse must be clean): the string constants of the one @( ... ) list assigned to the named script variable, in file order, and
    # the number of elements that list has (equal when every element is a constant).
    function script:Get-Rf70SetLiteral {
        param([string]$VariablePath)
        $path = Join-Path $script:rf70Root 'modules\Helpers.psm1'
        $tokens = $null; $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0 -Because 'Helpers parses without errors'
        $assignments = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $node.Left.VariablePath.UserPath -eq $VariablePath }, $true))
        $assignments.Count | Should -Be 1 -Because "Helpers assigns `$$VariablePath exactly once"
        $lists = @($assignments[0].Right.FindAll({ param($node) $node -is [System.Management.Automation.Language.ArrayExpressionAst] }, $true))
        $lists.Count | Should -Be 1 -Because 'the set is built from exactly one @( ... ) list of part numbers'
        $literals = @($lists[0].FindAll({ param($node) $node -is [System.Management.Automation.Language.ArrayLiteralAst] }, $true))
        $literals.Count | Should -Be 1 -Because 'the list is one comma-separated literal'
        $constants = @($lists[0].FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { [string]$_.Value })
        return @{ Constants = $constants; ElementCount = $literals[0].Elements.Count }
    }
    # The string constant a script variable is assigned (the legacy Premium's one part number), read through the parser.
    function script:Get-Rf70ScalarLiteral {
        param([string]$VariablePath)
        $path = Join-Path $script:rf70Root 'modules\Helpers.psm1'
        $tokens = $null; $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0 -Because 'Helpers parses without errors'
        $assignments = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $node.Left.VariablePath.UserPath -eq $VariablePath }, $true))
        $assignments.Count | Should -Be 1 -Because "Helpers assigns `$$VariablePath exactly once"
        $constants = @($assignments[0].Right.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { [string]$_.Value })
        return $constants
    }

    # -- the real dashboard chain (the way tests/KioskAlreadyHeld.Tests.ps1 and tests/CardWordingRender.Tests.ps1 run it) --
    # The rows go to a CSV, M365-Heatmap.ps1 emits its page from it, and cleanBody / extractAmount / styleNotes / formatRecBody / formatRec are lifted out of the EMITTED page and run in node, so the
    # splitter, the advisory partition and the chip extractor act on the card as they do for a reader.
    function script:Get-Rf70JsBlock {
        param([string]$Html, [string]$Start, [string]$End)
        $from = $Html.IndexOf($Start, [StringComparison]::Ordinal)
        if ($from -lt 0) { throw "Rendered heatmap did not contain: $Start" }
        $to = $Html.IndexOf($End, $from, [StringComparison]::Ordinal)
        if ($to -lt $from) { throw "Rendered heatmap did not contain, after '$Start': $End" }
        return $Html.Substring($from, $to - $from)
    }
    # (Callers wrap these in @(...): the result is unrolled on the way out, and under strict mode .Count of a bare string is an error.)
    function script:Get-Rf70Bullets {
        param([string]$Card)
        return @([regex]::Matches($Card, '<li style="margin-bottom:4px;line-height:1.5">(?<text>.*?)</li>') |
            ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
    }
    # Every row of $Rows (name -> the row Build-UserRow wrote) rendered; name -> the card's HTML.
    function script:Invoke-Rf70Render {
        param([hashtable]$Rows, [string]$Folder)
        New-Item -ItemType Directory -Force -Path $Folder | Out-Null
        @($Rows.Values) | Export-Csv -LiteralPath (Join-Path $Folder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        & (Join-Path $script:rf70Root 'postprocess\M365-Heatmap.ps1') -OutputFolder $Folder *> $null
        $htmlPath = Get-ChildItem -LiteralPath $Folder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1 -ExpandProperty FullName
        if (-not $htmlPath) { throw 'Heatmap emitted no HTML' }
        $html = Get-Content -Raw -LiteralPath $htmlPath
        $jobs = [System.Collections.Generic.List[object]]::new()
        foreach ($name in $Rows.Keys) {
            $row = $Rows[$name]
            $jobs.Add([ordered]@{ name = $name; text = [string]$row.Assessment; tags = @($row.'All Tags' -split ';\s*' | Where-Object { $_ }); category = [string]$row.'Assessment Category' })
        }
        $inputPath = Join-Path $Folder 'cases.json'
        $outputPath = Join-Path $Folder 'cards.json'
        [System.IO.File]::WriteAllText($inputPath, ($jobs | ConvertTo-Json -Depth 5 -AsArray), [System.Text.UTF8Encoding]::new($false))
        $js = @(
            Get-Rf70JsBlock $html 'const TAG_DISPLAY_LABELS =' 'const TAG_ROUTE_MAP ='
            Get-Rf70JsBlock $html 'const TAG_LABEL_STYLE_MAP =' 'function showTab('
            Get-Rf70JsBlock $html 'function escHtml(s)' '// ---- Universal sortable'
            Get-Rf70JsBlock $html 'function cleanBody(s)' 'function renderSubAlerts('
            Get-Rf70JsBlock $html 'function extractAmount(body)' 'const REC_LABEL_COLORS'
            Get-Rf70JsBlock $html 'function styleNotes(html)' '// TAG_DISPLAY_LABELS is declared'
            Get-Rf70JsBlock $html 'function getTagLabelStyle(tag)' '// Render a segment body'
            Get-Rf70JsBlock $html 'function formatRecBody(body)' 'function formatRec(raw, tags, category)'
            Get-Rf70JsBlock $html 'function formatRec(raw, tags, category)' 'function renderDashboard('
            "const fs = require('fs');"
            "const jobs = JSON.parse(fs.readFileSync($($inputPath | ConvertTo-Json -Compress), 'utf8'));"
            'const out = {};'
            'for (const j of jobs) { out[j.name] = formatRec(j.text, j.tags, j.category); }'
            "fs.writeFileSync($($outputPath | ConvertTo-Json -Compress), JSON.stringify(out), 'utf8');"
        ) -join "`n"
        $scriptPath = Join-Path $Folder 'render-cards.js'
        [System.IO.File]::WriteAllText($scriptPath, $js, [System.Text.UTF8Encoding]::new($false))
        $raw = (& node $scriptPath 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0) { throw "formatRec failed in node: $raw" }
        $rendered = [System.IO.File]::ReadAllText($outputPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $cards = @{}
        foreach ($card in $rendered.PSObject.Properties) { $cards[$card.Name] = [string]$card.Value }
        return $cards
    }
}

# ====================================================================================================================================================
Describe 'The two roles inside the Teams Rooms set -- the legacy Premium and the current Pro spellings' {
    It 'both predicates are exported by Helpers and answer a [bool]' {
        foreach ($name in 'Test-SkuIsTeamsRoomsLegacyPremium', 'Test-SkuIsTeamsRoomsProCurrent') {
            (Get-Command -Module Helpers -Name $name -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty -Because "$name is exported: scenario 070 runs in the orchestrator's scope and cannot call a private function"
        }
        Test-SkuIsTeamsRoomsLegacyPremium -Sku 'MTR_PREM' | Should -BeOfType ([bool])
        Test-SkuIsTeamsRoomsLegacyPremium -Sku 'SPE_E5' | Should -BeOfType ([bool])
        Test-SkuIsTeamsRoomsProCurrent -Sku 'Microsoft_Teams_Rooms_Pro' | Should -BeOfType ([bool])
        Test-SkuIsTeamsRoomsProCurrent -Sku 'SPE_E5' | Should -BeOfType ([bool])
    }

    It 'the legacy role is exactly the catalogue part numbers whose display name says Teams Rooms Premium -- MTR_PREM alone -- and the predicate and Helpers'' constant agree' {
        $catalogueLegacy = @($script:rf70Json.skuFriendlyNames.PSObject.Properties | Where-Object { [string]$_.Value -match 'Teams Rooms Premium' } | ForEach-Object { [string]$_.Name } | Sort-Object)
        $catalogueLegacy.Count | Should -Be 1 -Because "the catalogue names one licence Teams Rooms Premium; a second one must join Helpers' constant: $($catalogueLegacy -join ', ')"
        $catalogueLegacy[0] | Should -BeExactly 'MTR_PREM'
        $script:rf70Names.Count | Should -BeGreaterThan 600 -Because 'non-vacuity: every part number the catalogue names is asked'
        $legacyTrue = @($script:rf70Names | Where-Object { Test-SkuIsTeamsRoomsLegacyPremium -Sku $_ } | Sort-Object)
        ($legacyTrue -join ',') | Should -BeExactly ($catalogueLegacy -join ',') -Because 'the predicate is true exactly for the catalogue part numbers whose display name says Teams Rooms Premium'
        # the constant, read off Helpers' syntax tree: one string constant, the same part number
        $constants = @(Get-Rf70ScalarLiteral -VariablePath 'script:TeamsRoomsLegacyPremiumSku')
        $constants.Count | Should -Be 1
        $constants[0] | Should -BeExactly $catalogueLegacy[0]
        # the retired chip says the same of it: it is a legacy licence (a catalogue fact, not a name guess)
        $script:rf70Json.retiredSkus.PSObject.Properties['MTR_PREM'] | Should -Not -BeNullOrEmpty -Because 'the catalogue lists MTR_PREM among the licences Microsoft withdrew from sale'
    }

    It 'the current Pro role is exactly the four catalogue part numbers whose display name starts Microsoft Teams Rooms Pro, and the predicate and Helpers'' set literal agree' {
        $catalogueNames = @($script:rf70Json.skuFriendlyNames.PSObject.Properties | Where-Object { [string]$_.Value -match '^Microsoft Teams Rooms Pro' } | ForEach-Object { [string]$_.Name } | Sort-Object)
        $catalogueNames.Count | Should -Be 4 -Because "four spellings start Microsoft Teams Rooms Pro today; a fifth must join Helpers' set: $($catalogueNames -join ', ')"
        $expected = @('Microsoft_Teams_Rooms_Pro', 'Microsoft_Teams_Rooms_Pro_FAC', 'Microsoft_Teams_Rooms_Pro_GCC', 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing')
        ($catalogueNames -join ',') | Should -BeExactly (($expected | Sort-Object) -join ',')
        $trueNames = @($script:rf70Names | Where-Object { Test-SkuIsTeamsRoomsProCurrent -Sku $_ } | Sort-Object)
        ($trueNames -join ',') | Should -BeExactly ($catalogueNames -join ',') -Because 'the predicate is true exactly for the catalogue part numbers whose display name starts Microsoft Teams Rooms Pro'
        $literal = Get-Rf70SetLiteral -VariablePath 'script:TeamsRoomsProCurrentSkus'
        $literalCount = @($literal.Constants).Count
        $literal.ElementCount | Should -Be 4 -Because 'the set literal has four elements'
        $literalCount | Should -Be 4 -Because "and every element is a string constant: $(@($literal.Constants) -join ', ')"
        ([System.Collections.Generic.HashSet[string]]::new([string[]]@($literal.Constants), [StringComparer]::OrdinalIgnoreCase)).Count | Should -Be 4 -Because 'no part number is listed twice'
        ((@($literal.Constants) | Sort-Object) -join ',') | Should -BeExactly ($catalogueNames -join ',') -Because 'the literal is exactly the catalogue part numbers whose display name starts Microsoft Teams Rooms Pro'
    }

    It 'both roles sit inside the one set of Teams Rooms part numbers, are disjoint, and Standard, Basic and Teams Shared Devices are in neither' {
        $legacy = @($script:rf70Names | Where-Object { Test-SkuIsTeamsRoomsLegacyPremium -Sku $_ })
        $pro = @($script:rf70Names | Where-Object { Test-SkuIsTeamsRoomsProCurrent -Sku $_ })
        $legacy.Count | Should -Be 1
        $pro.Count | Should -Be 4
        foreach ($name in @($legacy) + @($pro)) { Test-SkuIsTeamsRoomsLicense -Sku $name | Should -BeTrue -Because "$name is a role inside the one set of Teams Rooms part numbers" }
        @($legacy | Where-Object { $_ -in $pro }).Count | Should -Be 0 -Because 'a part number is the legacy Premium or a current Pro, never both'
        foreach ($other in 'MEETING_ROOM', 'MEETING_ROOM_NOAUDIOCONF', 'MEETING_ROOM_GOV', 'MEETING_ROOM_GOV_NOAUDIOCONF', 'Microsoft_Teams_Rooms_Basic', 'Microsoft_Teams_Rooms_Basic_without_Audio_Conferencing', 'Microsoft_Teams_Rooms_Basic_FAC', 'MCOCAP', 'MCOCAP_FACULTY', 'MCOCAP_GOV', 'SPE_E5') {
            Test-SkuIsTeamsRoomsLegacyPremium -Sku $other | Should -BeFalse -Because "$other is not the legacy Premium"
            Test-SkuIsTeamsRoomsProCurrent -Sku $other | Should -BeFalse -Because "$other is not a current Pro licence"
        }
    }

    It 'both predicates ignore case, surrounding whitespace and zero-width characters, and answer false for a blank or null part number' {
        $zeroWidthSpace = [string][char]0x200B
        $byteOrderMark = [string][char]0xFEFF
        foreach ($spelling in @('mtr_prem', 'MTR_PREM', '  MTR_PREM  ', "`tMTR_PREM`t", ('MTR' + $zeroWidthSpace + '_PREM'), ($byteOrderMark + 'MTR_PREM'), ($zeroWidthSpace + $byteOrderMark + ' MTR_PREM'))) {
            Test-SkuIsTeamsRoomsLegacyPremium -Sku $spelling | Should -BeTrue -Because "the legacy Premium is read through the same cleaning as the one set: '$spelling'"
        }
        foreach ($spelling in @('microsoft_teams_rooms_pro', 'MICROSOFT_TEAMS_ROOMS_PRO', '  Microsoft_Teams_Rooms_Pro_GCC  ', ('Microsoft_Teams_Rooms_Pro' + $zeroWidthSpace), ($byteOrderMark + 'Microsoft_Teams_Rooms_Pro_FAC'))) {
            Test-SkuIsTeamsRoomsProCurrent -Sku $spelling | Should -BeTrue -Because "a current Pro spelling is read through the same cleaning as the one set: '$spelling'"
        }
        foreach ($blank in @($null, '', '   ', "`t")) {
            Test-SkuIsTeamsRoomsLegacyPremium -Sku $blank | Should -BeFalse
            Test-SkuIsTeamsRoomsProCurrent -Sku $blank | Should -BeFalse
        }
        foreach ($near in @('MTR_PREM2', 'XMTR_PREM', 'MTR PREM', 'Microsoft_Teams_Rooms_Pro_X', 'Microsoft_Teams_Rooms', 'XMicrosoft_Teams_Rooms_Pro')) {
            Test-SkuIsTeamsRoomsLegacyPremium -Sku $near | Should -BeFalse
            Test-SkuIsTeamsRoomsProCurrent -Sku $near | Should -BeFalse
        }
    }
}

# ====================================================================================================================================================
Describe 'Scenario 070 -- a Teams Rooms licence provides nothing to a person -- owner ruling 2026-11-21 (follow-up 1)' {
    It 'A1: a person holding <Rooms> beside the standalone <Addon> is not told the add-on is redundant (070 alone and the whole set, both assignment orders), while a room still is (the pair)' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Addon = 'AAD_PREMIUM' }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Addon = 'INTUNE_A' }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Addon = 'MCOEV' }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Addon = 'MCOMEETADV' }
        @{ Rooms = 'MEETING_ROOM'; Addon = 'INTUNE_A' }
        @{ Rooms = 'MEETING_ROOM'; Addon = 'MCOEV' }
        @{ Rooms = 'MEETING_ROOM'; Addon = 'MCOMEETADV' }
        @{ Rooms = 'MTR_PREM'; Addon = 'AAD_PREMIUM' }
        @{ Rooms = 'MTR_PREM'; Addon = 'INTUNE_A' }
        @{ Rooms = 'MTR_PREM'; Addon = 'MCOEV' }
        @{ Rooms = 'MTR_PREM'; Addon = 'MCOMEETADV' }
    ) {
        # non-vacuity: the Rooms row carries the add-on's plan (a part number and a catalogue token for these four), and the add-on is priced
        @($script:rf70Sku.SuiteIncludes[$Rooms]) | Should -Contain $Addon -Because "the $Rooms row carries $Addon, so before the ruling 070 read the standalone as included in it"
        [decimal](Get-SkuMonthlyPrice $Addon) | Should -BeGreaterThan 0 -Because "$Addon is priced, so a claim on it books money"
        $annual = Get-Rf70Annual $Addon
        # THE PAIR (control): the same SKUs on a ROOM -- today's behaviour stays: the Rooms licence is the provider and the add-on is put forward at its price
        $roomRun = Invoke-Rf70Alone (New-Rf70Seat -Skus @($Rooms, 'EXCHANGESTANDARD', $Addon) -Mailbox RoomMailbox)
        $roomCards = Get-Rf70Cards -Recs $roomRun.Recs -Tags $script:rf70DupTags
        $roomCards.Count | Should -Be 1 -Because "a room beside $Rooms is told $Addon is included: $(Get-Rf70Texts $roomRun.Recs)"
        $roomCards[0].Tag | Should -BeExactly 'DUPLICATE'
        $roomCards[0].Confidence | Should -BeExactly 'High'
        (Get-Rf70Flagged $roomCards[0]) | Should -BeExactly $Addon
        $roomCards[0].Savings | Should -BeOfType ([decimal])
        $roomCards[0].Savings | Should -Be $annual
        $roomCards[0].Text | Should -Match ('\(included in ' + [regex]::Escape((Resolve-SkuFriendlyName $Rooms)) + '\)')
        # THE PERSON: nothing, in either assignment order
        foreach ($skus in @(@($Rooms, 'EXCHANGESTANDARD', $Addon), @($Addon, 'EXCHANGESTANDARD', $Rooms))) {
            $where = "person holding $($skus -join ' + ')"
            $alone = Invoke-Rf70Alone (New-Rf70Seat -Skus $skus -Mailbox UserMailbox)
            Assert-Rf70NoDuplicate -Recs $alone.Recs -Where "$where, 070 alone"
            $set = Invoke-Rf70Set (New-Rf70Seat -Skus $skus -Mailbox UserMailbox)
            Assert-Rf70NoDuplicate -Recs $set.Recs -Row $set.Row -Where "$where, the whole set"
            # the row books what the other cards book and not a cent of 070's: the add-on's annual figure is not in the breakdown
            $others = [decimal](($set.Recs | Where-Object { $_.Tier -le 2 } | Measure-Object -Property Savings -Sum).Sum)
            Assert-Rf70Row -Row $set.Row -Amount $others -Where "$where : the row is exactly what the cards book, and no card of 070 is among them"
        }
    }

    It 'A1c: Teams Rooms Standard carries no Entra ID P1 in its row, so beside a standalone Entra ID P1 nobody is flagged -- a person or a room (control)' {
        @($script:rf70Sku.SuiteIncludes['MEETING_ROOM']) | Should -Not -Contain 'AAD_PREMIUM' -Because 'non-vacuity: the Standard row has no Entra ID P1, which is why this pair never fired'
        foreach ($mailbox in 'UserMailbox', 'RoomMailbox') {
            $run = Invoke-Rf70Alone (New-Rf70Seat -Skus @('MEETING_ROOM', 'EXCHANGESTANDARD', 'AAD_PREMIUM') -Mailbox $mailbox)
            Assert-Rf70NoDuplicate -Recs $run.Recs -Where "$mailbox holding Teams Rooms Standard + Entra ID P1"
        }
    }

    It 'A2: the held path -- <Token> switched off on the Rooms licence (per-licence map) beside the standalone <Token>: a person is told nothing, a room still gets the Review card (the pair)' -ForEach @(
        @{ Token = 'AAD_PREMIUM' }
        @{ Token = 'INTUNE_A' }
        @{ Token = 'MCOEV' }
    ) {
        $off = @{ 'Microsoft_Teams_Rooms_Pro' = @($Token) }
        $skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', $Token)
        # the room (control): the held phase puts the standalone forward at Review, the Rooms plan to be switched back on first
        $roomRun = Invoke-Rf70Alone (New-Rf70Seat -Skus $skus -Mailbox RoomMailbox -Off $off)
        $roomCards = Get-Rf70Cards -Recs $roomRun.Recs -Tags $script:rf70DupTags
        $roomCards.Count | Should -Be 1 -Because "the held phase puts the standalone forward on a room: $(Get-Rf70Texts $roomRun.Recs)"
        $roomCards[0].Confidence | Should -BeExactly 'Review'
        (Get-Rf70Flagged $roomCards[0]) | Should -BeExactly $Token
        $roomCards[0].Text | Should -Match 'plan is switched off for this user'
        $roomCards[0].Text | Should -Match 'Switch that plan back on before removing'
        # the person, the per-licence map and the flat set alike
        foreach ($perLicence in $true, $false) {
            $where = "person, Teams Rooms Pro with $Token switched off, " + $(if ($perLicence) { 'per-licence map' } else { 'flat set' })
            $alone = Invoke-Rf70Alone (New-Rf70Seat -Skus $skus -Mailbox UserMailbox -Off $off -PerLicence $perLicence)
            Assert-Rf70NoDuplicate -Recs $alone.Recs -Where "$where, 070 alone"
            $set = Invoke-Rf70Set (New-Rf70Seat -Skus $skus -Mailbox UserMailbox -Off $off -PerLicence $perLicence)
            Assert-Rf70NoDuplicate -Recs $set.Recs -Row $set.Row -Where "$where, the whole set"
        }
    }

    It 'A3: THE PAIR -- the same SKUs, a different beneficiary: Teams Rooms Pro + Entra ID P1 books 76.92 naming Teams Rooms Pro on a room, and nothing on a person' {
        $p1Annual = Get-Rf70Annual 'AAD_PREMIUM'
        $p1Annual | Should -Be (76.92d) -Because '6.41 x 12, derived from the live price map'
        $skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', 'AAD_PREMIUM')
        $room = Invoke-Rf70Set (New-Rf70Seat -Skus $skus -Mailbox RoomMailbox)
        $person = Invoke-Rf70Set (New-Rf70Seat -Skus $skus -Mailbox UserMailbox)
        $roomCards = Get-Rf70Cards -Recs $room.Recs -Tags $script:rf70DupTags
        $roomCards.Count | Should -Be 1
        $roomCards[0].Savings | Should -Be $p1Annual
        $roomCards[0].Text | Should -Match 'Microsoft Entra ID P1 \(included in Microsoft Teams Rooms Pro\)'
        $room.Row.'Savings Breakdown' | Should -Match 'DUPLICATE=76\.92' -Because 'the room row books the standalone P1 through 070'
        Assert-Rf70NoDuplicate -Recs $person.Recs -Row $person.Row -Where 'the person on the same SKUs'
        $person.Row.'Savings Breakdown' | Should -Not -Match '76\.92' -Because "the person's row carries no Entra ID P1 figure from 070: $($person.Row.'Savings Breakdown')"
    }

    It 'A3b: the mailbox kind decides -- <Kind> <Verdict>' -ForEach @(
        @{ Kind = 'RoomMailbox'; Flagged = $true; Verdict = 'keeps the Rooms licence as a provider: the standalone Entra ID P1 is put forward (control)' }
        @{ Kind = 'EquipmentMailbox'; Flagged = $true; Verdict = 'keeps the Rooms licence as a provider: the standalone Entra ID P1 is put forward (control)' }
        @{ Kind = 'UserMailbox'; Flagged = $false; Verdict = 'does not: an ordinary mailbox is a person' }
        @{ Kind = 'SharedMailbox'; Flagged = $false; Verdict = 'does not: a shared mailbox is no room device either' }
    ) {
        $run = Invoke-Rf70Alone (New-Rf70Seat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', 'AAD_PREMIUM') -Mailbox $Kind)
        $cards = Get-Rf70Cards -Recs $run.Recs -Tags $script:rf70DupTags
        if ($Flagged) {
            $cards.Count | Should -Be 1 -Because "a $Kind keeps the Rooms licence as a provider: $(Get-Rf70Texts $run.Recs)"
            (Get-Rf70Flagged $cards[0]) | Should -BeExactly 'AAD_PREMIUM'
        } else {
            $cards.Count | Should -Be 0 -Because "a $Kind is not a room device: $(Get-Rf70Texts $run.Recs)"
        }
    }

    It 'A4: a user suite on the account still triggers the normal detection and names itself -- E3 beside Rooms Pro and a standalone Entra ID P1; EMS beside Rooms Pro and a standalone Intune, both orders (control)' {
        $cases = @(
            @{ Skus = @('SPE_E3', 'Microsoft_Teams_Rooms_Pro', 'AAD_PREMIUM'); Addon = 'AAD_PREMIUM'; Suite = 'SPE_E3'; Annual = 76.92d }
            @{ Skus = @('AAD_PREMIUM', 'Microsoft_Teams_Rooms_Pro', 'SPE_E3'); Addon = 'AAD_PREMIUM'; Suite = 'SPE_E3'; Annual = 76.92d }
            @{ Skus = @('EMS', 'Microsoft_Teams_Rooms_Pro', 'INTUNE_A', 'EXCHANGESTANDARD'); Addon = 'INTUNE_A'; Suite = 'EMS'; Annual = 82.8d }
            @{ Skus = @('INTUNE_A', 'EXCHANGESTANDARD', 'Microsoft_Teams_Rooms_Pro', 'EMS'); Addon = 'INTUNE_A'; Suite = 'EMS'; Annual = 82.8d }
        )
        # AAD_PREMIUM 6.41 and INTUNE_A 6.90 a month in the price list, times 12
        (Get-Rf70Annual 'AAD_PREMIUM') | Should -Be (76.92d)
        (Get-Rf70Annual 'INTUNE_A') | Should -Be (82.8d)
        @($script:rf70Sku.SuiteIncludes['EMS']) | Should -Contain 'INTUNE_A' -Because 'non-vacuity: the Enterprise Mobility + Security row carries Intune'
        foreach ($case in $cases) {
            $where = "person holding $($case.Skus -join ' + ')"
            $run = Invoke-Rf70Alone (New-Rf70Seat -Skus $case.Skus -Mailbox UserMailbox)
            $cards = Get-Rf70Cards -Recs $run.Recs -Tags $script:rf70DupTags
            $cards.Count | Should -Be 1 -Because "$where : the user suite claims the standalone: $(Get-Rf70Texts $run.Recs)"
            (Get-Rf70Flagged $cards[0]) | Should -BeExactly $case.Addon
            $cards[0].Savings | Should -BeOfType ([decimal])
            $cards[0].Savings | Should -Be $case.Annual
            $cards[0].Confidence | Should -BeExactly 'High'
            $cards[0].Text | Should -Match ('\(included in ' + [regex]::Escape((Resolve-SkuFriendlyName $case.Suite)) + '\)') -Because "$where : the card names the user suite"
            $cards[0].Text | Should -Not -Match 'Teams Rooms' -Because "$where : the card never names the Rooms licence"
        }
    }

    It 'A5: provider disabled -- Microsoft 365 E3 with its own Entra ID P1 plan switched off beside Rooms Pro and a standalone P1 reads exactly like the person without the Rooms licence (the per-licence map, then the flat set)' {
        $off = @{ 'SPE_E3' = @('AAD_PREMIUM') }
        # per-licence map: the held path names Microsoft 365 E3 at Review with the switch-on sentence; with the Rooms licence on the account it used to be claimed live by the Rooms licence, at High
        $run = Invoke-Rf70Alone (New-Rf70Seat -Skus @('SPE_E3', 'Microsoft_Teams_Rooms_Pro', 'AAD_PREMIUM') -Mailbox UserMailbox -Off $off)
        $twin = Invoke-Rf70Alone (New-Rf70Seat -Skus @('SPE_E3', 'AAD_PREMIUM') -Mailbox UserMailbox -Off $off)
        $twinCards = Get-Rf70Cards -Recs $twin.Recs -Tags $script:rf70DupTags
        $twinCards.Count | Should -Be 1 -Because "non-vacuity: the twin without a Rooms licence takes the held path: $(Get-Rf70Texts $twin.Recs)"
        $twinCards[0].Confidence | Should -BeExactly 'Review'
        $twinCards[0].Text | Should -Match 'whose Microsoft Entra ID P1 plan is switched off for this user'
        $twinCards[0].Text | Should -Match 'Switch that plan back on before removing Microsoft Entra ID P1'
        Assert-Rf70SameDuplicateCards -Run $run -Twin $twin -Where 'per-licence map'
        $cards = Get-Rf70Cards -Recs $run.Recs -Tags $script:rf70DupTags
        $cards[0].Text | Should -Not -Match 'Teams Rooms' -Because 'the card names Microsoft 365 E3, never the Rooms licence'
        # flat set: nobody provides the P1 live and there is no held phase -- both read alike (control: this half passes before the ruling too)
        $flat = Invoke-Rf70Alone (New-Rf70Seat -Skus @('SPE_E3', 'Microsoft_Teams_Rooms_Pro', 'AAD_PREMIUM') -Mailbox UserMailbox -Off $off -PerLicence $false)
        $flatTwin = Invoke-Rf70Alone (New-Rf70Seat -Skus @('SPE_E3', 'AAD_PREMIUM') -Mailbox UserMailbox -Off $off -PerLicence $false)
        Assert-Rf70SameDuplicateCards -Run $flat -Twin $flatTwin -Where 'flat set'
    }

    It 'A6: provider already claimed -- Microsoft 365 E5 + EMS + Rooms Pro + a standalone Entra ID P1: EMS is covered by E5 and the P1 is named as included in E5, exactly as for the person without the Rooms licence (control)' {
        $run = Invoke-Rf70Alone (New-Rf70Seat -Skus @('SPE_E5', 'EMS', 'Microsoft_Teams_Rooms_Pro', 'AAD_PREMIUM') -Mailbox UserMailbox)
        $twin = Invoke-Rf70Alone (New-Rf70Seat -Skus @('SPE_E5', 'EMS', 'AAD_PREMIUM') -Mailbox UserMailbox)
        $twinCards = Get-Rf70Cards -Recs $twin.Recs -Tags $script:rf70DupTags
        $twinCards.Count | Should -Be 1
        $twinCards[0].Text | Should -Match 'Microsoft Entra ID P1 \(included in Microsoft 365 E5\)'
        $twinCards[0].Text | Should -Match 'Enterprise Mobility \+ Security E3 \(fully covered by Microsoft 365 E5\)'
        Assert-Rf70SameDuplicateCards -Run $run -Twin $twin -Where 'E5 + EMS + Rooms Pro + P1'
        (Get-Rf70Cards -Recs $run.Recs -Tags $script:rf70DupTags)[0].Text | Should -Not -Match 'Teams Rooms'
    }

    It 'A7: sort order -- a Rooms licence that sorts FIRST as a suite candidate must not stop a genuine user suite: with three of EMS''s six plans switched off Teams Rooms Pro (four plans) outranks it, and the standalone P1 is still named as included in EMS, never in the Rooms licence (both maps, both assignment orders)' {
        $emsOff = @('INTUNE_P2', 'INTUNE_REMOTE_HELP', 'INTUNE_ADVANCED_ANALYTICS')
        # non-vacuity: the Rooms licence has more enabled plans than the suite, so it is processed first
        $roomsEnabled = @($script:rf70Sku.SuiteIncludes['Microsoft_Teams_Rooms_Pro']).Count
        $emsEnabled = @($script:rf70Sku.SuiteIncludes['EMS'] | Where-Object { $_ -notin $emsOff }).Count
        $roomsEnabled | Should -BeGreaterThan $emsEnabled -Because 'the fixture bites only while the Rooms licence sorts before the suite'
        @($script:rf70Sku.SuiteIncludes['EMS']) | Should -Contain 'AAD_PREMIUM'
        foreach ($perLicence in $true, $false) {
            foreach ($skus in @(@('EMS', 'Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', 'AAD_PREMIUM'), @('AAD_PREMIUM', 'EXCHANGESTANDARD', 'Microsoft_Teams_Rooms_Pro', 'EMS'))) {
                $where = "person holding $($skus -join ' + ') with three EMS plans off, " + $(if ($perLicence) { 'per-licence map' } else { 'flat set' })
                $run = Invoke-Rf70Alone (New-Rf70Seat -Skus $skus -Mailbox UserMailbox -Off @{ 'EMS' = $emsOff } -PerLicence $perLicence)
                $twin = Invoke-Rf70Alone (New-Rf70Seat -Skus @($skus | Where-Object { $_ -ne 'Microsoft_Teams_Rooms_Pro' }) -Mailbox UserMailbox -Off @{ 'EMS' = $emsOff } -PerLicence $perLicence)
                $twinCards = Get-Rf70Cards -Recs $twin.Recs -Tags $script:rf70DupTags
                $twinCards.Count | Should -Be 1 -Because "$where : non-vacuity, the twin without the Rooms licence names EMS: $(Get-Rf70Texts $twin.Recs)"
                $twinCards[0].Text | Should -Match 'Microsoft Entra ID P1 \(included in Enterprise Mobility \+ Security E3\)'
                Assert-Rf70SameDuplicateCards -Run $run -Twin $twin -Where $where
                (Get-Rf70Cards -Recs $run.Recs -Tags $script:rf70DupTags)[0].Text | Should -Not -Match 'Teams Rooms' -Because "$where : the standalone is named in the user suite"
            }
        }
    }

    It 'A8: the all-plans-disabled arm -- Enterprise Mobility + Security with EVERY plan of its row switched off beside Rooms Pro is not called likely redundant with the Rooms licence on a person (per-licence map and flat set); on a room it still is (control)' {
        $emsAll = @('INTUNE_A', 'AAD_PREMIUM', 'RIGHTSMANAGEMENT', 'INTUNE_P2', 'INTUNE_REMOTE_HELP', 'INTUNE_ADVANCED_ANALYTICS')
        @($script:rf70Sku.SuiteIncludes['EMS']).Count | Should -Be $emsAll.Count -Because 'non-vacuity: the switched-off list is the whole EMS row'
        foreach ($perLicence in $true, $false) {
            $where = $(if ($perLicence) { 'per-licence map' } else { 'flat set' })
            # the room (control): the arm is live and names the Rooms licence
            $roomRun = Invoke-Rf70Alone (New-Rf70Seat -Skus @('EMS', 'Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Mailbox RoomMailbox -Off @{ 'EMS' = $emsAll } -PerLicence $perLicence)
            $roomCards = Get-Rf70Cards -Recs $roomRun.Recs -Tags $script:rf70DupTags
            $roomCards.Count | Should -Be 1 -Because "$where : on a room the arm names the Rooms licence: $(Get-Rf70Texts $roomRun.Recs)"
            $roomCards[0].Text | Should -Match 'likely redundant with Microsoft Teams Rooms Pro -- all of its service plans are disabled for this user'
            (Get-Rf70Flagged $roomCards[0]) | Should -BeExactly 'EMS'
            # the person: nothing, and the same as the twin without the Rooms licence (nothing)
            $run = Invoke-Rf70Alone (New-Rf70Seat -Skus @('EMS', 'Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Mailbox UserMailbox -Off @{ 'EMS' = $emsAll } -PerLicence $perLicence)
            Assert-Rf70NoDuplicate -Recs $run.Recs -Where "$where, person"
            $set = Invoke-Rf70Set (New-Rf70Seat -Skus @('EMS', 'Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Mailbox UserMailbox -Off @{ 'EMS' = $emsAll } -PerLicence $perLicence)
            Assert-Rf70NoDuplicate -Recs $set.Recs -Row $set.Row -Where "$where, person, the whole set"
        }
    }

    It 'A9: two Teams Rooms licences and a standalone Intune on a person -- neither is a provider of it; on a room Teams Rooms Standard (the cheaper of the two equal providers) still is (control)' {
        $skus = @('Microsoft_Teams_Rooms_Pro', 'MEETING_ROOM', 'INTUNE_A', 'EXCHANGESTANDARD')
        $room = Invoke-Rf70Alone (New-Rf70Seat -Skus $skus -Mailbox RoomMailbox)
        $roomCards = Get-Rf70Cards -Recs $room.Recs -Tags $script:rf70DupTags
        $roomCards.Count | Should -Be 1
        $roomCards[0].Text | Should -Match 'Intune \(included in Microsoft Teams Rooms Standard\)'
        $person = Invoke-Rf70Alone (New-Rf70Seat -Skus $skus -Mailbox UserMailbox)
        Assert-Rf70NoDuplicate -Recs $person.Recs -Where 'person holding two Teams Rooms licences and a standalone Intune'
    }

    It 'A10: coverage aliases (SYNTHETIC catalogue) -- a standalone whose alias, or alias''s alias, lands on a plan the Rooms row carries is not put forward on a person (Pass 1 by position); on a room it is (control)' -ForEach @(
        @{ Hops = 1 }
        @{ Hops = 2 }
    ) {
        # The real catalogue has no coverage alias that reaches a Rooms plan, so the alias is SYNTHETIC: Power Bi Pro (priced) is aliased to Teams Phone, which the Teams Rooms Pro row carries.
        @($script:rf70Sku.SuiteIncludes['Microsoft_Teams_Rooms_Pro']) | Should -Contain 'MCOEV'
        $script:rf70Sku.SkuCoverageAliases.ContainsKey('POWER_BI_PRO') | Should -BeFalse -Because 'the real catalogue has no such alias'
        [decimal](Get-SkuMonthlyPrice 'POWER_BI_PRO') | Should -BeGreaterThan 0
        $clone = Copy-Rf70Value -Value $script:rf70Sku
        if ($Hops -eq 1) { $clone.SkuCoverageAliases['POWER_BI_PRO'] = 'MCOEV' }
        else { $clone.SkuCoverageAliases['POWER_BI_PRO'] = 'SYNTHETIC_HOP'; $clone.SkuCoverageAliases['SYNTHETIC_HOP'] = 'MCOEV' }
        $script:rf70Sku.SkuCoverageAliases.ContainsKey('POWER_BI_PRO') | Should -BeFalse -Because 'the real catalogue is untouched by the synthetic one'
        $skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', 'POWER_BI_PRO')
        $roomRun = Invoke-Rf70Alone (New-Rf70Seat -Skus $skus -Mailbox RoomMailbox -SkuData $clone)
        $roomCards = Get-Rf70Cards -Recs $roomRun.Recs -Tags $script:rf70DupTags
        $roomCards.Count | Should -Be 1 -Because "non-vacuity, a room reaches Pass 1 through the alias ($Hops hop(s)): $(Get-Rf70Texts $roomRun.Recs)"
        (Get-Rf70Flagged $roomCards[0]) | Should -BeExactly 'POWER_BI_PRO'
        $roomCards[0].Text | Should -Match 'included in Microsoft Teams Rooms Pro'
        $person = Invoke-Rf70Alone (New-Rf70Seat -Skus $skus -Mailbox UserMailbox -SkuData $clone)
        Assert-Rf70NoDuplicate -Recs $person.Recs -Where "person, alias of $Hops hop(s)"
    }

    It 'A11: Pass 2 (SYNTHETIC catalogue) -- a child suite whose whole row lies inside the Rooms row is not called fully covered by the Rooms licence on a person; on a room it is (control)' {
        # Power Bi Pro is given a row of two plans the Teams Rooms Pro row carries; the real catalogue has no non-Rooms licence with such a row.
        $clone = Copy-Rf70Value -Value $script:rf70Sku
        $clone.SuiteIncludes['POWER_BI_PRO'] = @('INTUNE_A', 'AAD_PREMIUM')
        $script:rf70Sku.SuiteIncludes.ContainsKey('POWER_BI_PRO') | Should -BeFalse -Because 'the real catalogue has no row for it'
        $skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', 'POWER_BI_PRO')
        $roomRun = Invoke-Rf70Alone (New-Rf70Seat -Skus $skus -Mailbox RoomMailbox -SkuData $clone)
        $roomCards = Get-Rf70Cards -Recs $roomRun.Recs -Tags $script:rf70DupTags
        $roomCards.Count | Should -Be 1 -Because "non-vacuity, a room reaches Pass 2: $(Get-Rf70Texts $roomRun.Recs)"
        $roomCards[0].Text | Should -Match 'Power BI Pro \(fully covered by Microsoft Teams Rooms Pro\)'
        $person = Invoke-Rf70Alone (New-Rf70Seat -Skus $skus -Mailbox UserMailbox -SkuData $clone)
        Assert-Rf70NoDuplicate -Recs $person.Recs -Where 'person, a child suite inside the Rooms row'
    }

    It 'A12: the Governance sentence cannot name a Rooms licence on a person (SYNTHETIC catalogue: the Rooms row also carries Entra ID P2); on a room it does (control)' {
        # No real Rooms row carries Entra ID P2, so the Rooms Pro row is SYNTHETICALLY given the plan: the standalone P2 is then covered by the Rooms licence, and the Governance sentence names its provider.
        @($script:rf70Sku.SuiteIncludes['Microsoft_Teams_Rooms_Pro']) | Should -Not -Contain 'AAD_PREMIUM_P2' -Because 'the real Rooms row has no Entra ID P2'
        $clone = Copy-Rf70Value -Value $script:rf70Sku
        $clone.SuiteIncludes['Microsoft_Teams_Rooms_Pro'] = @($clone.SuiteIncludes['Microsoft_Teams_Rooms_Pro']) + 'AAD_PREMIUM_P2'
        [decimal](Get-SkuMonthlyPrice 'ENTRA_ID_GOVERNANCE') | Should -BeGreaterThan 0 -Because 'non-vacuity: the Governance licence is priced and is held'
        $skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE')
        $roomRun = Invoke-Rf70Alone (New-Rf70Seat -Skus $skus -Mailbox RoomMailbox -SkuData $clone)
        $roomCards = Get-Rf70Cards -Recs $roomRun.Recs -Tags $script:rf70DupTags
        $roomCards.Count | Should -Be 1 -Because "non-vacuity, a room reaches the Governance sentence: $(Get-Rf70Texts $roomRun.Recs)"
        $roomCards[0].Text | Should -Match 'keeps its Entra ID P1/P2 prerequisite through the Entra ID P2 that Microsoft Teams Rooms Pro already bundles'
        $person = Invoke-Rf70Alone (New-Rf70Seat -Skus $skus -Mailbox UserMailbox -SkuData $clone)
        Assert-Rf70NoDuplicate -Recs $person.Recs -Where 'person, Entra ID P2 and Governance beside the Rooms licence'
        (@($person.Recs | Where-Object { $_.Text -match 'Teams Rooms' }).Count) | Should -Be 0 -Because 'no 070 card of a person names a Rooms licence'
    }

    It 'A13: Rooms vs Rooms is still compared (control) -- Teams Rooms Pro with its Entra ID P1 plan switched off is fully covered by Teams Rooms Standard, on a room and on a person' {
        $off = @{ 'Microsoft_Teams_Rooms_Pro' = @('AAD_PREMIUM') }
        foreach ($mailbox in 'RoomMailbox', 'UserMailbox') {
            $run = Invoke-Rf70Alone (New-Rf70Seat -Skus @('Microsoft_Teams_Rooms_Pro', 'MEETING_ROOM') -Mailbox $mailbox -Off $off)
            $cards = Get-Rf70Cards -Recs $run.Recs -Tags $script:rf70DupTags
            $cards.Count | Should -Be 1 -Because "$mailbox : one Rooms licence is compared with another: $(Get-Rf70Texts $run.Recs)"
            $cards[0].Confidence | Should -BeExactly 'High'
            (Get-Rf70Flagged $cards[0]) | Should -BeExactly 'Microsoft_Teams_Rooms_Pro'
            $cards[0].Savings | Should -BeOfType ([decimal])
            $cards[0].Savings | Should -Be (Get-Rf70Annual 'Microsoft_Teams_Rooms_Pro')
            $cards[0].Text | Should -Match 'Microsoft Teams Rooms Pro \(fully covered by Microsoft Teams Rooms Standard\)'
        }
    }
}

# ====================================================================================================================================================
Describe 'Scenario 070 -- the legacy Teams Rooms Premium beside a current Teams Rooms Pro is a possible transition, not a duplicate -- owner ruling 2026-11-21 (follow-up 3)' {
    It 'B1: <Kind> holding the legacy Premium and Rooms Pro (<Order>): no duplicate card names either licence, nothing is stamped, ONE review note carries the owner''s wording, it books 0, and the row is the note alone' -ForEach @(
        @{ Kind = 'RoomMailbox'; Order = 'Premium first'; Skus = @('MTR_PREM', 'Microsoft_Teams_Rooms_Pro') }
        @{ Kind = 'RoomMailbox'; Order = 'Pro first'; Skus = @('Microsoft_Teams_Rooms_Pro', 'MTR_PREM') }
        @{ Kind = 'UserMailbox'; Order = 'Premium first'; Skus = @('MTR_PREM', 'Microsoft_Teams_Rooms_Pro') }
        @{ Kind = 'UserMailbox'; Order = 'Pro first'; Skus = @('Microsoft_Teams_Rooms_Pro', 'MTR_PREM') }
    ) {
        $expectedText = Get-Rf70TransitionText -Legacy 'MTR_PREM' -Current 'Microsoft_Teams_Rooms_Pro'
        foreach ($mode in 'alone', 'set') {
            $where = "$Kind $($Skus -join ' + '), $mode"
            $seat = New-Rf70Seat -Skus $Skus -Mailbox $Kind
            $run = if ($mode -eq 'alone') { Invoke-Rf70Alone $seat } else { Invoke-Rf70Set $seat }
            Assert-Rf70NoDuplicate -Recs $run.Recs -Row $(if ($mode -eq 'set') { $run.Row } else { $null }) -Where $where
            # nothing is stamped as redundant: no card of the run holds either Rooms licence in its FlaggedSkus
            $stamped = @($run.Recs | ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { @($_.Metadata['FlaggedSkus']) } })
            ($stamped -contains 'MTR_PREM') | Should -BeFalse -Because "$where : no card stamps the legacy Premium: $(Get-Rf70Texts $run.Recs)"
            ($stamped -contains 'Microsoft_Teams_Rooms_Pro') | Should -BeFalse -Because "$where : no card stamps Teams Rooms Pro: $(Get-Rf70Texts $run.Recs)"
            $notes = Get-Rf70Cards -Recs $run.Recs -Tags @('DUPLICATE_NOTE')
            $notes.Count | Should -Be 1 -Because "$where : exactly one review note: $(Get-Rf70Texts $run.Recs)"
            $note = $notes[0]
            $note.Text | Should -BeExactly $expectedText -Because "$where : the owner's wording, both names from the held spellings"
            $note.Text | Should -Match 'Review possible Teams Rooms license transition'
            $note.Text | Should -Match 'Teams Rooms Premium, a legacy license, and Microsoft Teams Rooms Pro'
            $note.Text | Should -Match 'neither license is put forward as redundant here and no saving is counted'
            $note.Text | Should -Match 'Consider confirming when the legacy subscription expires and whether the move to Microsoft Teams Rooms Pro is complete'
            $note.Savings | Should -BeOfType ([decimal])
            $note.Savings | Should -Be ([decimal]0)
            $note.Confidence | Should -BeExactly 'Review'
            $note.Tier | Should -Be 2
            $note.Priority | Should -BeOfType ([int])
            $note.Priority | Should -Be 282 -Because 'the informational band above 281-OverlappingLicense, so a Savings-0 note never wins the primary slot over a card that books money'
            $note.Category | Should -BeExactly 'Duplicate Review' -Because 'never 070''s default Duplicate Coverage: that dashboard tile reads "Standalone covered by suite", the opposite of the note'
            $note.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because "$where : the note claims no licence, so no later card stands down for it"
            if ($mode -eq 'set') {
                $run.Row.'Assessment Category' | Should -BeExactly 'Duplicate Review' -Because "$where : alone, the note is the row's primary category, and it is not Duplicate Coverage"
                # Audit finding 24: a user mailbox with data on an account whose only licenses are Teams Rooms licenses also takes the EUR 0 workload-data advisory. It never names the row.
                $expectedRowTags = if ($Kind -eq 'UserMailbox') { 'DUPLICATE_NOTE,WORKLOAD_DATA_RISK' } else { 'DUPLICATE_NOTE' }
                (@(Get-Rf70RowTags $run.Row) -join ',') | Should -BeExactly $expectedRowTags
                Assert-Rf70Row -Row $run.Row -Amount ([decimal]0) -Where $where
                "$($run.Row.'Savings Breakdown')" | Should -BeExactly '' -Because "$where : nothing is booked"
            }
        }
    }

    It 'B2: a room holding the legacy Premium, Teams Rooms Pro and Microsoft 365 E5 books the E5 alone (732.48, it was 1,148.88) -- the note is there and does not win the primary slot' {
        $e5Annual = Get-Rf70Annual 'SPE_E5'
        $e5Annual | Should -Be (732.48d) -Because '61.04 x 12, derived from the live price map'
        foreach ($skus in @(@('MTR_PREM', 'Microsoft_Teams_Rooms_Pro', 'SPE_E5'), @('Microsoft_Teams_Rooms_Pro', 'SPE_E5', 'MTR_PREM'))) {
            $where = "room holding $($skus -join ' + ')"
            $run = Invoke-Rf70Set (New-Rf70Seat -Skus $skus -Mailbox RoomMailbox)
            Assert-Rf70NoDuplicate -Recs $run.Recs -Row $run.Row -Where $where
            Assert-Rf70Row -Row $run.Row -Amount $e5Annual -Where $where
            $run.Row.'Savings Breakdown' | Should -BeExactly 'ROOM_EQUIPMENT=732.48'
            $run.Row.'Assessment Category' | Should -BeExactly 'Room/Equipment' -Because "$where : the note (Priority 282) does not win over the card that books money"
            $notes = Get-Rf70Cards -Recs $run.Recs -Tags @('DUPLICATE_NOTE')
            $notes.Count | Should -Be 1 -Because "$where : the note is present: $(Get-Rf70Texts $run.Recs)"
            $notes[0].Savings | Should -Be ([decimal]0)
            $winner = Get-WinningRecommendation -Recommendations $run.Recs
            $winner.Tag | Should -BeExactly 'ROOM_EQUIPMENT' -Because "$where : the winning rec is the card that books money"
            $roomCards = Get-Rf70Cards -Recs $run.Recs -Tags @('ROOM_EQUIPMENT')
            $roomCards.Count | Should -Be 1
            $roomCards[0].Savings | Should -Be $e5Annual
            (Get-Rf70Flagged $roomCards[0]) | Should -BeExactly 'SPE_E5'
        }
    }

    It 'B3a: EUR 0 does not suppress a valid saving -- a room with the legacy Premium, Rooms Pro and a standalone Entra ID P1: the P1 is still put forward at 76.92 (the Rooms licence stays a provider on a room) AND the note is there' {
        $p1Annual = Get-Rf70Annual 'AAD_PREMIUM'
        foreach ($skus in @(@('MTR_PREM', 'Microsoft_Teams_Rooms_Pro', 'AAD_PREMIUM'), @('AAD_PREMIUM', 'Microsoft_Teams_Rooms_Pro', 'MTR_PREM'))) {
            $where = "room holding $($skus -join ' + ')"
            $run = Invoke-Rf70Alone (New-Rf70Seat -Skus $skus -Mailbox RoomMailbox)
            $dups = Get-Rf70Cards -Recs $run.Recs -Tags $script:rf70DupTags
            $dups.Count | Should -Be 1 -Because "$where : $(Get-Rf70Texts $run.Recs)"
            (Get-Rf70Flagged $dups[0]) | Should -BeExactly 'AAD_PREMIUM' -Because "$where : only the P1 is put forward, neither Rooms licence"
            $dups[0].Savings | Should -BeOfType ([decimal])
            $dups[0].Savings | Should -Be $p1Annual
            $dups[0].Text | Should -Match 'Microsoft Entra ID P1 \(included in Microsoft Teams Rooms Pro\)'
            (Get-Rf70Cards -Recs $run.Recs -Tags @('DUPLICATE_NOTE')).Count | Should -Be 1 -Because "$where : the note is there beside the saving"
        }
    }

    It 'B3b: EUR 0 does not suppress a valid saving -- a person with the legacy Premium, Rooms Pro, Microsoft 365 E3 and a standalone Entra ID P1: the P1 is put forward at 76.92 through E3 AND the note is there' {
        $p1Annual = Get-Rf70Annual 'AAD_PREMIUM'
        foreach ($skus in @(@('MTR_PREM', 'Microsoft_Teams_Rooms_Pro', 'SPE_E3', 'AAD_PREMIUM'), @('AAD_PREMIUM', 'SPE_E3', 'Microsoft_Teams_Rooms_Pro', 'MTR_PREM'))) {
            $where = "person holding $($skus -join ' + ')"
            $run = Invoke-Rf70Alone (New-Rf70Seat -Skus $skus -Mailbox UserMailbox)
            $dups = Get-Rf70Cards -Recs $run.Recs -Tags $script:rf70DupTags
            $dups.Count | Should -Be 1 -Because "$where : $(Get-Rf70Texts $run.Recs)"
            (Get-Rf70Flagged $dups[0]) | Should -BeExactly 'AAD_PREMIUM' -Because "$where : only the P1 is put forward, neither Rooms licence"
            $dups[0].Savings | Should -BeOfType ([decimal])
            $dups[0].Savings | Should -Be $p1Annual
            $dups[0].Text | Should -Match 'Microsoft Entra ID P1 \(included in Microsoft 365 E3\)'
            $dups[0].Text | Should -Not -Match 'Teams Rooms'
            (Get-Rf70Cards -Recs $run.Recs -Tags @('DUPLICATE_NOTE')).Count | Should -Be 1 -Because "$where : the note is there beside the saving"
        }
    }

    It 'B4: <Name> -- no transition note and no duplicate card (control), on a room and on a person' -ForEach @(
        @{ Name = 'Teams Rooms Standard beside Teams Rooms Pro'; Skus = @('MEETING_ROOM', 'Microsoft_Teams_Rooms_Pro') }
        @{ Name = 'Teams Rooms Pro beside Teams Rooms Pro without Audio Conferencing'; Skus = @('Microsoft_Teams_Rooms_Pro', 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing') }
        @{ Name = 'the legacy Premium alone'; Skus = @('MTR_PREM') }
        @{ Name = 'the legacy Premium beside Teams Rooms Standard (a pair with the legacy Premium is never a duplicate, and the note needs a current Pro)'; Skus = @('MTR_PREM', 'MEETING_ROOM') }
        @{ Name = 'Teams Rooms Basic beside Teams Rooms Pro'; Skus = @('Microsoft_Teams_Rooms_Basic', 'Microsoft_Teams_Rooms_Pro') }
        @{ Name = 'the legacy Premium beside Teams Rooms Basic'; Skus = @('MTR_PREM', 'Microsoft_Teams_Rooms_Basic') }
    ) {
        foreach ($mailbox in 'RoomMailbox', 'UserMailbox') {
            $run = Invoke-Rf70Alone (New-Rf70Seat -Skus $Skus -Mailbox $mailbox)
            $run.Recs.Count | Should -Be 0 -Because "$mailbox holding $($Skus -join ' + '): no card of 070 at all: $(Get-Rf70Texts $run.Recs)"
        }
    }

    It 'B5: the note names the held current Pro spelling -- <Pro> -- and a legacy Premium beside it is a transition for every one of the four' -ForEach @(
        @{ Pro = 'Microsoft_Teams_Rooms_Pro' }
        @{ Pro = 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing' }
        @{ Pro = 'Microsoft_Teams_Rooms_Pro_FAC' }
        @{ Pro = 'Microsoft_Teams_Rooms_Pro_GCC' }
    ) {
        foreach ($mailbox in 'RoomMailbox', 'UserMailbox') {
            $run = Invoke-Rf70Alone (New-Rf70Seat -Skus @('MTR_PREM', $Pro) -Mailbox $mailbox)
            $notes = Get-Rf70Cards -Recs $run.Recs -Tags @('DUPLICATE_NOTE')
            $notes.Count | Should -Be 1 -Because "$mailbox holding MTR_PREM + ${Pro}: $(Get-Rf70Texts $run.Recs)"
            $notes[0].Text | Should -BeExactly (Get-Rf70TransitionText -Legacy 'MTR_PREM' -Current $Pro)
            Assert-Rf70NoDuplicate -Recs $run.Recs -Where "$mailbox holding MTR_PREM + $Pro"
        }
    }

    It 'B5b: with two current Pro spellings held, the first in part number order is named, whichever order they were assigned' {
        foreach ($skus in @(@('MTR_PREM', 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing', 'Microsoft_Teams_Rooms_Pro'), @('Microsoft_Teams_Rooms_Pro', 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing', 'MTR_PREM'), @('Microsoft_Teams_Rooms_Pro_GCC', 'MTR_PREM', 'Microsoft_Teams_Rooms_Pro'))) {
            $run = Invoke-Rf70Alone (New-Rf70Seat -Skus $skus -Mailbox RoomMailbox)
            $notes = Get-Rf70Cards -Recs $run.Recs -Tags @('DUPLICATE_NOTE')
            $notes.Count | Should -Be 1 -Because "room holding $($skus -join ' + '): $(Get-Rf70Texts $run.Recs)"
            $notes[0].Text | Should -BeExactly (Get-Rf70TransitionText -Legacy 'MTR_PREM' -Current 'Microsoft_Teams_Rooms_Pro') -Because 'the plain Teams Rooms Pro sorts first among the current Pro spellings'
        }
    }

    It 'B6: the MDO rollout caveat is unchanged, and both notes may co-exist on one account (DUPLICATE, the MDO note, the transition note, in that order)' {
        $skus = @('MTR_PREM', 'Microsoft_Teams_Rooms_Pro', 'SPE_E3', 'ATP_ENTERPRISE')
        $twinSkus = @('SPE_E3', 'ATP_ENTERPRISE')
        foreach ($mailbox in 'RoomMailbox', 'UserMailbox') {
            $run = Invoke-Rf70Alone (New-Rf70Seat -Skus $skus -Mailbox $mailbox)
            $twin = Invoke-Rf70Alone (New-Rf70Seat -Skus $twinSkus -Mailbox $mailbox)
            $twinNotes = Get-Rf70Cards -Recs $twin.Recs -Tags @('DUPLICATE_NOTE')
            $twinNotes.Count | Should -Be 1 -Because "$mailbox : non-vacuity, the twin without the Rooms licences carries the MDO caveat: $(Get-Rf70Texts $twin.Recs)"
            $twinNotes[0].Text | Should -Match 'December 2025 packaging update adds MDO P1'
            $notes = Get-Rf70Cards -Recs $run.Recs -Tags @('DUPLICATE_NOTE')
            $notes.Count | Should -Be 2 -Because "$mailbox : the MDO caveat and the transition note: $(Get-Rf70Texts $run.Recs)"
            $notes[0].Text | Should -BeExactly $twinNotes[0].Text -Because "$mailbox : the MDO caveat is byte-equal to the twin's"
            $notes[0].Priority | Should -Be 70 -Because 'the MDO caveat keeps the scenario priority'
            $notes[1].Text | Should -BeExactly (Get-Rf70TransitionText -Legacy 'MTR_PREM' -Current 'Microsoft_Teams_Rooms_Pro')
            $notes[1].Priority | Should -Be 282
            # emission order: the DUPLICATE card first, then the MDO caveat, then the transition note
            (@($run.Recs | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly 'DUPLICATE,DUPLICATE_NOTE,DUPLICATE_NOTE'
            (Get-Rf70Flagged (Get-Rf70Cards -Recs $run.Recs -Tags $script:rf70DupTags)[0]) | Should -BeExactly 'ATP_ENTERPRISE'
        }
    }

    It 'B7: <Gate> -- 070 returns nothing, not even the note, though the seat holds the legacy Premium and Rooms Pro (it is behind every early return); the same seat without the gate gets the note (control)' -ForEach @(
        @{ Gate = 'the account is not licensed'; Unlicensed = $true; Priors = @() }
        @{ Gate = '010 claimed the account for removal (DISABLED_ACCOUNT)'; Unlicensed = $false; Priors = @(@{ Tag = 'DISABLED_ACCOUNT'; Savings = 300; Tier = 1 }) }
        @{ Gate = '050 fired (NO_ACTIVITY, a presence-based defer)'; Unlicensed = $false; Priors = @(@{ Tag = 'NO_ACTIVITY'; Savings = 0; Tier = 1 }) }
        @{ Gate = '050 fired (BACKGROUND_SYNC, a presence-based defer)'; Unlicensed = $false; Priors = @(@{ Tag = 'BACKGROUND_SYNC'; Savings = 0; Tier = 1 }) }
        @{ Gate = '040 booked a full-cost removal (DORMANT)'; Unlicensed = $false; Priors = @(@{ Tag = 'DORMANT'; Savings = 300; Tier = 1 }) }
        @{ Gate = '020 booked a whole-account shared-mailbox claim (SHARED_MAILBOX)'; Unlicensed = $false; Priors = @(@{ Tag = 'SHARED_MAILBOX'; Savings = 300; Tier = 2 }) }
        @{ Gate = '025 booked a whole-account claim (NON_HUMAN_PREMIUM)'; Unlicensed = $false; Priors = @(@{ Tag = 'NON_HUMAN_PREMIUM'; Savings = 300; Tier = 2 }) }
    ) {
        $skus = @('MTR_PREM', 'Microsoft_Teams_Rooms_Pro')
        $expectedText = Get-Rf70TransitionText -Legacy 'MTR_PREM' -Current 'Microsoft_Teams_Rooms_Pro'
        $def = $script:rf70Duplicate[0]
        # control: the seat with no gate gets the note
        $open = New-Rf70Seat -Skus $skus -Mailbox RoomMailbox
        $openRecs = @(& $def.Evaluate $open.Ctx (New-Rf70Priors -Specs @()) $open.Tenant | Where-Object { $null -ne $_ })
        $openRecs.Count | Should -Be 1 -Because 'non-vacuity: the same seat with no gate gets the transition note'
        $openRecs[0].Text | Should -BeExactly $expectedText
        # the gate
        $seat = New-Rf70Seat -Skus $skus -Mailbox RoomMailbox
        if ($Unlicensed) { $seat.Ctx.IsLicensed = $false }
        $recs = @(& $def.Evaluate $seat.Ctx (New-Rf70Priors -Specs $Priors) $seat.Tenant | Where-Object { $null -ne $_ })
        $recs.Count | Should -Be 0 -Because "$Gate : the note is behind every early return of 070: $(Get-Rf70Texts $recs)"
    }

    It 'B8: the note is rendered through the real dashboard splitter as three whole-sentence bullets, none over 40 words, none starting on a pronoun -- each sentence of the owner''s wording is one bullet' {
        # The chain turns the note's ' -- ' into a comma and puts the fact sentence before the two advisory ones (Review..., Consider...); the test reads what the chain renders, in the order it renders.
        $seat = New-Rf70Seat -Skus @('MTR_PREM', 'Microsoft_Teams_Rooms_Pro') -Mailbox RoomMailbox
        $run = Invoke-Rf70Set $seat
        $row = $run.Row
        $row.'User Principal Name' = 'transition@contoso.com'
        $cards = Invoke-Rf70Render -Rows @{ 'transition' = $row } -Folder (Join-Path $TestDrive 'render-note')
        $bullets = @(Get-Rf70Bullets $cards['transition'])
        $bullets.Count | Should -Be 3 -Because "the three sentences of the note are three bullets: $($bullets -join ' || ')"
        foreach ($bullet in $bullets) {
            $bullet | Should -CMatch '^[A-Z0-9]' -Because "a bullet opens on a capital or a digit: $bullet"
            $bullet | Should -Match '[.!?]$' -Because "a bullet is a whole sentence: $bullet"
            $bullet | Should -Not -Match '^(This|That|It|These|Those|They)\b' -Because "a pronoun-led sentence would be an orphan bullet: $bullet"
            @($bullet -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "a bullet stays within the 40-word budget: $bullet"
        }
        # each sentence of the wording is exactly one bullet, whatever the order the chain puts them in
        $sentences = @(
            '^Review possible Teams Rooms license transition\W+this account holds both Teams Rooms Premium, a legacy license, and Microsoft Teams Rooms Pro\.$'
            '^Microsoft lets a legacy Teams Rooms license run until its subscription ends, and an overlap is expected while rooms move to the current license, so neither license is put forward as redundant here and no saving is counted\.$'
            '^Consider confirming when the legacy subscription expires and whether the move to Microsoft Teams Rooms Pro is complete before releasing either license\.$'
        )
        foreach ($sentence in $sentences) {
            @($bullets | Where-Object { $_ -match $sentence }).Count | Should -Be 1 -Because "exactly one bullet is the sentence $sentence -- the bullets: $($bullets -join ' || ')"
        }
    }

    It 'B9a: the pair guard in both directions and both passes (SYNTHETIC price and alias) -- <Case>: never a duplicate, the note only' -ForEach @(
        @{ Case = 'the legacy Premium (priced 30) is the cheaper provider and Rooms Pro is covered by it (Pass 2)'; Price = 30; Skus = @('MTR_PREM', 'Microsoft_Teams_Rooms_Pro'); Aliases = @{} }
        @{ Case = 'Rooms Pro is the cheaper provider and the legacy Premium (priced 40) is covered by it (Pass 2)'; Price = 40; Skus = @('MTR_PREM', 'Microsoft_Teams_Rooms_Pro'); Aliases = @{} }
        @{ Case = 'Rooms Pro is the provider and the legacy Premium (priced 40) reaches its row through a coverage alias (Pass 1)'; Price = 40; Skus = @('MTR_PREM', 'Microsoft_Teams_Rooms_Pro'); Aliases = @{ 'MTR_PREM' = 'MCOEV' } }
        @{ Case = 'the legacy Premium is the provider and Rooms Pro without Audio Conferencing (no row) reaches its row through a coverage alias (Pass 1)'; Price = 40; Skus = @('MTR_PREM', 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing'); Aliases = @{ 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing' = 'MCOEV' } }
    ) {
        # On the real catalogue the legacy Premium has no price row (so it can only ever be the provider) and no coverage alias names a Teams Rooms part number, so the guard's two directions and its
        # reach over Pass 1 are shown on a SYNTHETIC catalogue: the Premium is given a price (the shared price map is changed and put back) and a coverage alias onto a plan the Rooms Pro row carries.
        $prices = $script:rf70Sku.MonthlyPrices
        $prices.ContainsKey('MTR_PREM') | Should -BeFalse -Because 'precondition: the real catalogue has no price row for the legacy Premium'
        $clone = Copy-Rf70Value -Value $script:rf70Sku
        foreach ($alias in @($Aliases.Keys)) { $clone.SkuCoverageAliases[$alias] = $Aliases[$alias] }
        $script:rf70Sku.SkuCoverageAliases.ContainsKey('MTR_PREM') | Should -BeFalse -Because 'the real catalogue is untouched by the synthetic one'
        try {
            $prices['MTR_PREM'] = [decimal]$Price
            foreach ($mailbox in 'RoomMailbox', 'UserMailbox') {
                foreach ($order in @($Skus, @($Skus[1], $Skus[0]))) {
                    $run = Invoke-Rf70Alone (New-Rf70Seat -Skus $order -Mailbox $mailbox -SkuData $clone)
                    Assert-Rf70NoDuplicate -Recs $run.Recs -Where "$mailbox holding $($order -join ' + '): $Case"
                    (Get-Rf70Cards -Recs $run.Recs -Tags @('DUPLICATE_NOTE')).Count | Should -Be 1 -Because "$mailbox : the note is there: $(Get-Rf70Texts $run.Recs)"
                }
            }
        } finally {
            [void]$prices.Remove('MTR_PREM')
        }
        $prices.ContainsKey('MTR_PREM') | Should -BeFalse -Because 'the price state is restored'
    }

    It 'B9b: the held path of the legacy pair -- the Premium with its Entra ID P1 plan switched off beside Pro, and Pro with its plan switched off beside the Premium (per-licence map): never a duplicate, the note only' -ForEach @(
        @{ Off = @{ 'MTR_PREM' = @('AAD_PREMIUM') }; Name = 'Premium plan off' }
        @{ Off = @{ 'Microsoft_Teams_Rooms_Pro' = @('AAD_PREMIUM') }; Name = 'Pro plan off' }
    ) {
        foreach ($mailbox in 'RoomMailbox', 'UserMailbox') {
            $run = Invoke-Rf70Alone (New-Rf70Seat -Skus @('MTR_PREM', 'Microsoft_Teams_Rooms_Pro') -Mailbox $mailbox -Off $Off)
            Assert-Rf70NoDuplicate -Recs $run.Recs -Where "$mailbox, $Name"
            (Get-Rf70Cards -Recs $run.Recs -Tags @('DUPLICATE_NOTE')).Count | Should -Be 1 -Because "$mailbox, $Name : the note is there: $(Get-Rf70Texts $run.Recs)"
        }
    }

    It 'B10: the note is read by nobody -- a room with the legacy Premium, Rooms Pro and E5 reads exactly like the room without the Premium for every card except the note' {
        $run = Invoke-Rf70Set (New-Rf70Seat -Skus @('MTR_PREM', 'Microsoft_Teams_Rooms_Pro', 'SPE_E5') -Mailbox RoomMailbox)
        $twin = Invoke-Rf70Set (New-Rf70Seat -Skus @('Microsoft_Teams_Rooms_Pro', 'SPE_E5') -Mailbox RoomMailbox)
        (Get-Rf70Cards -Recs $twin.Recs -Tags @('DUPLICATE_NOTE')).Count | Should -Be 0 -Because 'non-vacuity: the twin has no note'
        $cardsOf = { param($recs) @($recs | Where-Object { $_.Tag -ne 'DUPLICATE_NOTE' } | Sort-Object -Stable -Property Tag) }
        $mine = & $cardsOf $run.Recs
        $theirs = & $cardsOf $twin.Recs
        (@($mine | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly (@($theirs | ForEach-Object { $_.Tag }) -join ',')
        for ($index = 0; $index -lt $mine.Count; $index++) {
            $mine[$index].Savings | Should -Be ([decimal]$theirs[$index].Savings) -Because "$($mine[$index].Tag) books what the twin books"
            $mine[$index].Confidence | Should -BeExactly $theirs[$index].Confidence
            $mine[$index].Text | Should -BeExactly $theirs[$index].Text -Because "$($mine[$index].Tag) says what the twin says"
            (Get-Rf70Flagged $mine[$index]) | Should -BeExactly (Get-Rf70Flagged $theirs[$index])
        }
        Assert-Rf70Row -Row $run.Row -Amount ([decimal]$twin.Row.$($script:rf70MoneyColumn)) -Where 'the legacy Premium adds not a cent to the room'
        $run.Row.'Savings Breakdown' | Should -BeExactly $twin.Row.'Savings Breakdown'
    }
}

Describe 'Scenario 070 -- the transition note on the dashboard: the Duplicate Review tile, never the Duplicate Coverage tile -- review finding 2026-11-22' {
    BeforeAll {
        # Two rows through the real chain: a person holding only the legacy Premium and Rooms Pro (the note is the row's only card) and a person with a genuine duplicate
        # (Microsoft 365 E3 beside a standalone Entra ID P1), the control that the Duplicate Coverage tile still lists what it is for.
        $script:rf70TileNote = Invoke-Rf70Set (New-Rf70Seat -Skus @('MTR_PREM', 'Microsoft_Teams_Rooms_Pro') -Mailbox 'UserMailbox')
        $script:rf70TileDup = Invoke-Rf70Set (New-Rf70Seat -Skus @('SPE_E3', 'AAD_PREMIUM') -Mailbox 'UserMailbox')
        $heatDir = Join-Path $TestDrive 'rf70-tiles'
        New-Item -ItemType Directory -Path $heatDir -Force | Out-Null
        $oldCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
            @($script:rf70TileNote.Row, $script:rf70TileDup.Row) | Export-Csv -Path (Join-Path $heatDir 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $oldCulture }
        & (Join-Path $script:rf70Root 'postprocess\M365-Heatmap.ps1') -OutputFolder $heatDir *> $null
        $htmlFile = Get-ChildItem $heatDir -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1
        if (-not $htmlFile) { throw 'the heatmap produced no HTML file' }
        $tilesMatch = [regex]::Match((Get-Content $htmlFile.FullName -Raw), 'const TILES\s*=\s*(\[.*?\]);')
        if (-not $tilesMatch.Success) { throw 'no TILES array in the heatmap' }
        $script:rf70Tiles = @($tilesMatch.Groups[1].Value | ConvertFrom-Json)
    }

    It 'the two rows are what the tiles are asked about: the note alone under Duplicate Review, the genuine duplicate under Duplicate Coverage' {
        $script:rf70TileNote.Row.'Assessment Category' | Should -BeExactly 'Duplicate Review'
        (@(Get-Rf70RowTags $script:rf70TileNote.Row) -join ',') | Should -BeExactly 'DUPLICATE_NOTE,WORKLOAD_DATA_RISK' -Because 'audit finding 24: the user mailbox holds data and no held license carries a mailbox plan; the advisory never names the row'
        $script:rf70TileDup.Row.'Assessment Category' | Should -BeExactly 'Duplicate Coverage'
        @(Get-Rf70RowTags $script:rf70TileDup.Row) | Should -Contain 'DUPLICATE'
    }

    It 'the Duplicate Coverage tile ("Standalone covered by suite") lists the genuine duplicate alone; the note''s account is on the Duplicate Review tile, once' {
        $coverage = @($script:rf70Tiles | Where-Object { $_.label -eq 'Duplicate Coverage' })
        $coverage.Count | Should -Be 1 -Because (($script:rf70Tiles | ForEach-Object { $_.label }) -join ' | ')
        $coverage[0].users | Should -Be 1 -Because 'the account whose only card says neither licence is redundant is not a standalone covered by a suite'
        ('Duplicate Review' -match $coverage[0].key) | Should -BeFalse
        $review = @($script:rf70Tiles | Where-Object { $_.label -eq 'Duplicate Review' })
        $review.Count | Should -Be 1 -Because "one tile of that name, not a second auto-tile for the category: $(($script:rf70Tiles | ForEach-Object { $_.label }) -join ' | ')"
        $review[0].users | Should -Be 1
        [decimal]$review[0].savings | Should -Be 0
        $review[0].key | Should -BeExactly '^duplicate.review$'
    }

    It 'the tag tables know the second category: DUPLICATE_NOTE resolves as the primary tag of a Duplicate Review row and of a Duplicate Coverage row' {
        $display = Get-LoaTagDisplay
        @($display.CategoryMap['DUPLICATE_NOTE']) | Should -Contain 'Duplicate Review'
        @($display.CategoryMap['DUPLICATE_NOTE']) | Should -Contain 'Duplicate Coverage' -Because 'the Defender caveat note keeps the scenario''s default category'
        (Get-LoaPrimaryTag -AllTags 'DUPLICATE_NOTE' -Category 'Duplicate Review') | Should -BeExactly 'DUPLICATE_NOTE'
    }
}

# AUDIT FINDING 35 (2026-12-18) -- SCENARIO 185 BESIDE A TEAMS ROOMS LICENCE, IN PRODUCTION ORDER. The consolidation card (185) compares the plans of every co-held licence with the target
# bundle. The row of Teams Rooms Pro lies wholly inside Microsoft 365 E5's, so 185 listed the device licence as one the bundle would supersede. 070 runs first and claims the standalone
# Power BI Pro through Office 365 E5; 185 then keeps its own figure, names the Rooms licence as retained for its device and names no licence 070 already claimed. The seat is a PERSON: on a room
# mailbox scenario 160 speaks for the stack first (where it books the stack, 185 has no priced card; where it hedges at EUR 0, 185 keeps its priced card). Text and money are pinned in separate tests: the money did not move, so only the sentence test is red on master 7f627bd.
Describe 'Scenario 185 after 070 -- a Teams Rooms licence beside the E5 stack is retained for its device, and Power BI Pro is counted once -- audit finding 35' {
    BeforeAll {
        $script:f35Stack = @('ENTERPRISEPREMIUM', 'EMSPREMIUM', 'WIN10_VDA_E5')
        $script:f35Retained = " The co-held $(Resolve-SkuFriendlyName 'Microsoft_Teams_Rooms_Pro') belongs to a meeting-room device, so it is retained for its device as a separate cost and the bundle does not replace it."
    }
    It 'SENTENCE (<Order>): the one BUNDLE card ends on the retained sentence, names the Rooms licence once and names neither Power BI Pro nor a superseded licence' -ForEach @(
        @{ Order = 'the Rooms licence assigned last'; Skus = @('ENTERPRISEPREMIUM', 'EMSPREMIUM', 'WIN10_VDA_E5', 'POWER_BI_PRO', 'Microsoft_Teams_Rooms_Pro') }
        @{ Order = 'the Rooms licence assigned first'; Skus = @('Microsoft_Teams_Rooms_Pro', 'POWER_BI_PRO', 'ENTERPRISEPREMIUM', 'EMSPREMIUM', 'WIN10_VDA_E5') }
    ) {
        $run = Invoke-Rf70Set (New-Rf70Seat -Skus $Skus -Mailbox 'UserMailbox')
        $twin = Invoke-Rf70Set (New-Rf70Seat -Skus @($Skus | Where-Object { $_ -ne 'Microsoft_Teams_Rooms_Pro' }) -Mailbox 'UserMailbox')
        $bundle = Get-Rf70Cards -Recs $run.Recs -Tags @('BUNDLE')
        $twinBundle = Get-Rf70Cards -Recs $twin.Recs -Tags @('BUNDLE')
        $bundle.Count | Should -Be 1 -Because "one BUNDLE card: $(Get-Rf70Texts $run.Recs)"
        $twinBundle.Count | Should -Be 1 -Because 'the twin without the Rooms licence has its card too (non-vacuity)'
        $bundle[0].Text | Should -BeExactly "$($twinBundle[0].Text)$($script:f35Retained)" -Because 'the Rooms licence adds its own sentence to the twin''s card and changes nothing else'
        $roomsName = Resolve-SkuFriendlyName 'Microsoft_Teams_Rooms_Pro'
        ([regex]::Matches($bundle[0].Text, [regex]::Escape($roomsName))).Count | Should -Be 1
        $bundle[0].Text | Should -Not -Match 'would supersede' -Because 'the only covered standalone is on 070''s card, and a device licence is never superseded by a user bundle'
        $bundle[0].Text | Should -Not -Match ([regex]::Escape((Resolve-SkuFriendlyName 'POWER_BI_PRO')))
        @($run.Recs | Where-Object { $_.Tag -ne 'BUNDLE' -and "$($_.Text)" -match [regex]::Escape($roomsName) }).Count | Should -Be 0 -Because "no other card speaks about the Rooms licence: $(Get-Rf70Texts $run.Recs)"
    }
    It 'MONEY (<Order>): 185 books 148.56 funded by the three stack members, 070 books Power BI Pro once (145.20), nothing claims the Rooms licence and the row is 293.76, as for the twin without it' -ForEach @(
        @{ Order = 'the Rooms licence assigned last'; Skus = @('ENTERPRISEPREMIUM', 'EMSPREMIUM', 'WIN10_VDA_E5', 'POWER_BI_PRO', 'Microsoft_Teams_Rooms_Pro') }
        @{ Order = 'the Rooms licence assigned first'; Skus = @('Microsoft_Teams_Rooms_Pro', 'POWER_BI_PRO', 'ENTERPRISEPREMIUM', 'EMSPREMIUM', 'WIN10_VDA_E5') }
    ) {
        $run = Invoke-Rf70Set (New-Rf70Seat -Skus $Skus -Mailbox 'UserMailbox')
        $twin = Invoke-Rf70Set (New-Rf70Seat -Skus @($Skus | Where-Object { $_ -ne 'Microsoft_Teams_Rooms_Pro' }) -Mailbox 'UserMailbox')
        $bundle = Get-Rf70Cards -Recs $run.Recs -Tags @('BUNDLE')
        $bundle.Count | Should -Be 1
        $bundle[0].Savings | Should -BeOfType ([decimal])
        $bundle[0].Savings | Should -Be (148.56d)
        $bundle[0].Confidence | Should -BeExactly 'High'
        (@(@($bundle[0].Metadata['FlaggedSkus']) | Sort-Object) -join ',') | Should -BeExactly (@($script:f35Stack | Sort-Object) -join ',') -Because 'only the stack funds the figure'
        $powerBi = @($run.Recs | Where-Object { $_.Savings -gt 0 -and (Get-Rf70Flagged $_) -split ',' -contains 'POWER_BI_PRO' })
        $powerBi.Count | Should -Be 1 -Because "Power BI Pro is claimed once: $(Get-Rf70Texts $run.Recs)"
        $powerBi[0].Tag | Should -BeExactly 'DUPLICATE'
        $powerBi[0].Savings | Should -Be (Get-Rf70Annual 'POWER_BI_PRO')
        (Get-Rf70Annual 'POWER_BI_PRO') | Should -Be (145.20d)
        @($run.Recs | Where-Object { @((Get-Rf70Flagged $_) -split ',' | Where-Object { $_ -and (Test-SkuIsTeamsRoomsLicense -Sku $_) }).Count -gt 0 }).Count | Should -Be 0 -Because 'no card stamps the Rooms licence'
        Assert-Rf70Row -Row $run.Row -Amount (293.76d) -Where 'the seat with the Rooms licence'
        Assert-Rf70Row -Row $twin.Row -Amount (293.76d) -Where 'the twin without the Rooms licence'
        "$($run.Row.'Savings Breakdown')" | Should -BeExactly "$($twin.Row.'Savings Breakdown')"
    }
}
