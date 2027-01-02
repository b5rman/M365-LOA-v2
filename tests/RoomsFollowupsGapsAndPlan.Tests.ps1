using module ..\modules\Classes.psm1

# Rooms follow-up 2 (owner ruling of 2026-11-21): the compliance-gap cards and the remediation plan read the entitlement for the right BENEFICIARY.
#
# THE RULING. A Teams Rooms licence is a DEVICE licence. Teams Rooms Pro can cover the room device (a room mailbox: ctx.IsRoomOrEquipment); its presence on the same account is not
# evidence that a PERSON holds the plans in its row (every other mailbox kind, shared mailboxes included). For a requirement on a person a Rooms licence alone neither suppresses a
# genuine user-licensing gap nor justifies a removal on the assumption that personal coverage survives; for a verified room device Rooms coverage stays valid; where the evidence cannot
# establish the beneficiary the audit surfaces a review and withholds the unsupported amount.
#
# WHAT IS PINNED HERE.
#   C1  Helpers' Get-LoaPersonalEffectiveSkuSet -- the ONE reader of "does a licence that covers the person supply this token now": ctx.EffectiveSkuSet without what only a Teams Rooms licence
#       supplies; the account's own set for a room device and for an account that holds no Teams Rooms licence (the equality pin, through the real Build-UserContext over a spread of stacks and
#       plan-off traits).
#   C2  Scenario 110's three states for an account in Conditional Access scope: (1) a licence that covers the person supplies P1 -> no card; (2) no licence supplies it -> the ordinary gap card,
#       byte for byte; (3) only a Teams Rooms licence supplies it -> where the audit read the account's mailbox type (or found that it has no mailbox) the account has the twin's gap, and the card is
#       the twin's gap card plus ONE sentence naming the Rooms licence (owner ruling 2026-11-22); where it cannot tell a room device from the account (no Exchange on the run, a mailbox the sweep did
#       not return, an on-premises one) the SAME tag at Review with the Entra ID P1 amount withheld (on the combined card only the MDO part is priced), its figure only in conditional prose, and no
#       booked badge on the rendered card.
#   C3  TargetLicense's Test-CoHeldProvider never reads a Teams Rooms licence as the co-held provider: the plan's Entra ID P1 add-back and its INTUNE_ENTITLEMENT disclosure on E3 beside a Rooms
#       licence equal the twin's. Get-TeamsDependentAddonNote was traced and needed no change (tested as read).
#   C4  Scenario 150's Cloud PC prerequisites and 050's Conditional Access note read the same set: the Rooms seat reads like its twin without the Rooms licence, no figure moves.
#
# HOW THE SEATS ARE BUILT. Every seat goes through the REAL Build-UserContext over synthetic lookups (contoso.com names), the scenario set runs in its real order (Import-Scenarios /
# Invoke-Scenarios) and the row is the real Build-UserRow; the two switched-off maps a real run builds come from SkuInventory's OWN builders. THE TWIN of a Rooms seat is the same seat without
# the Rooms licence. A test or assertion marked (control) passes on the code from before this change: it is there so the change cannot satisfy the regressions by deleting what must stay.
#
# TEXT. The euro figures in a card are formatted by the product with the invariant culture (N2), so every expected figure here is built the same way from the live price map.

$script:rfcHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:rfcInventoryModule = Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -DisableNameChecking -PassThru
    $script:rfcRoot = (Resolve-Path "$PSScriptRoot\..").Path
    # The instant every seat is built at: its sign-in dates are before it, so no seat turns dormant as the wall clock moves on.
    $script:rfcNow = [datetime]::new(2026, 11, 21, 0, 0, 0, [System.DateTimeKind]::Utc)
    # Helpers' catalogue and price state is built AFTER the imports (as the post-processors do); TargetLicense and the engine come after it, so they resolve the SAME initialised Helpers.
    $script:rfcSku = Initialize-SkuData -ScriptRoot $script:rfcRoot -WarningAction SilentlyContinue 6>$null
    Import-Module "$PSScriptRoot\..\modules\TargetLicense.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force -DisableNameChecking
    $script:rfcActions = Import-RemediationActions -Path (Join-Path $script:rfcRoot 'remediation\RemediationActions.json')
    $script:rfcScenarios = @(Import-Scenarios -Path (Join-Path $script:rfcRoot 'scenarios'))
    if ($script:rfcScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:rfcScenarios.Count)" }
    $script:rfc110 = @($script:rfcScenarios | Where-Object { $_._SourceFile -like '*110-ComplianceGaps.ps1' })
    if ($script:rfc110.Count -ne 1) { throw "expected one scenario file 110-ComplianceGaps.ps1, found $($script:rfc110.Count)" }
    $script:rfcEur = [string][char]0x20AC
    $script:rfcMoneyColumn = 'Estimated Annual Savings (EUR)'
    $script:rfcComplianceColumn = 'Estimated Compliance Cost (EUR)'
    # The two annual figures every expectation is derived from (and pinned once against the shipped price list).
    $script:rfcP1Monthly = [decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM')
    $script:rfcP1Annual = [math]::Round($script:rfcP1Monthly * 12, 2)
    $script:rfcMdoMonthly = [decimal](Get-SkuMonthlyPrice 'ATP_ENTERPRISE')
    $script:rfcMdoAnnual = [math]::Round($script:rfcMdoMonthly * 12, 2)
    $script:rfcRuns = @{}

    # The euro amount as the product writes it: the sign, then invariant N2 of the figure.
    function script:Format-RfcEuro {
        param([decimal]$Amount)
        return "$($script:rfcEur)$($Amount.ToString('N2', [cultureinfo]::InvariantCulture))"
    }

    # The two switched-off maps a real run builds, from SkuInventory's OWN helpers. $Off maps a held part number to the plan tokens switched off on THAT licence (the plan names equal the
    # catalogue tokens for the plans used here).
    function script:Get-RfcOffMaps {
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
        $module = $script:rfcInventoryModule
        $planToId = & $module { param($namesArg, $suiteArg) Get-LoaPlanNameToStringIdMap -ServicePlanNames $namesArg -SuiteIncludes $suiteArg } $names.ToArray() $script:rfcSku.SuiteIncludes
        $offMap = & $module { param($assignedArg, $plansArg, $mapArg, $partsArg, $suiteArg) Get-LoaUserLicenseOffTokenMap -AssignedLicenses $assignedArg -SkuIdToServicePlans $plansArg -PlanNameToStringId $mapArg -SkuIdToPartNumber $partsArg -SuiteIncludes $suiteArg } $assigned.ToArray() $plansBySku $planToId $partBySku $script:rfcSku.SuiteIncludes
        $flatSet = & $module { param($assignedArg, $plansArg, $mapArg, $partsArg, $suiteArg) Get-LoaUserDisabledPlanSet -AssignedLicenses $assignedArg -SkuIdToServicePlans $plansArg -PlanNameToStringId $mapArg -SkuIdToPartNumber $partsArg -SuiteIncludes $suiteArg } $assigned.ToArray() $plansBySku $planToId $partBySku $script:rfcSku.SuiteIncludes
        # non-vacuity: SkuInventory's own maps record every token as switched off, on that licence and in the flat set
        foreach ($sku in @($Off.Keys)) {
            foreach ($token in @($Off[$sku])) {
                if (-not $flatSet.Contains($token)) { throw "SkuInventory's flat set does not record $token as switched off" }
                if (-not ($offMap.ContainsKey($sku) -and $offMap[$sku].Contains($token))) { throw "SkuInventory's per-licence map does not record $token as switched off on $sku" }
            }
        }
        return @{ OffMap = $offMap; Flat = $flatSet }
    }

    # One seat as the audit builds it: the REAL Build-UserContext over synthetic lookups. -Off (part number -> switched-off tokens) gives the seat the two maps exactly as SkuInventory hands them
    # to the orchestrator (the flat set always; the per-licence map unless -PerLicence is $false, the shape of an inventory from before the map). The policy scope the scenarios read is set on the
    # context after the build, as the orchestrator's batch does.
    function script:New-RfcSeat {
        param(
            [Parameter(Mandatory)][string[]]$Skus,
            [ValidateSet('RoomMailbox', 'UserMailbox', 'SharedMailbox', 'EquipmentMailbox')][string]$Mailbox = 'UserMailbox',
            [hashtable]$Off = $null,
            [bool]$PerLicence = $true,
            [string]$CaPolicies = 'Test CA Policy',
            [string]$Mdo = '',
            [string]$Risk = '',
            [string]$Pim = '',
            [switch]$Guest,
            [bool]$B2bCovered = $false,
            [switch]$Quiet,
            [int]$SignInDaysAgo = 20,
            [int]$MailboxMb = 10,
            [switch]$WebApps,
            [switch]$CloudPcLoaded,
            [switch]$NoExchange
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
        $userType = if ($Guest) { 'Guest' } else { 'Member' }
        $inventory.LkpUserObj[$upn] = [pscustomobject]@{ DisplayName = $upn; Department = $(if ($isRoomKind) { 'Facilities' } else { 'Sales' }); UserType = $userType; AccountEnabled = $true; CreatedDateTime = '2020-01-15T00:00:00Z' }
        $inventory.UserLicenseMap[$upn] = ($Skus -join '; ')
        # Statement form: an if-EXPRESSION would enumerate a HashSet into a case-sensitive Object[].
        $inventory.UserDisabledPlansMap[$upn] = @()
        if ($null -ne $Off) {
            $maps = Get-RfcOffMaps -Skus $Skus -Off $Off
            $inventory.UserDisabledPlansMap[$upn] = $maps.Flat
            if ($PerLicence) { $inventory.UserLicenseOffTokensMap = @{ $upn = $maps.OffMap } }
        }
        # -NoExchange is a run with -SkipEXO: no sweep ran, so the account has no mailbox type or recipient record and the tenant says Exchange was not read.
        if ($NoExchange) { $inventory.RecipientSweepLoaded = $false } else { $inventory.LkpMailboxType[$upn] = $Mailbox }
        $signInStamp = $script:rfcNow.AddDays(-$SignInDaysAgo).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $inventory.LkpSignIn[$upn] = @{ lastSignInDateTime = $signInStamp; lastNonInteractiveSignInDateTime = $signInStamp }
        $lookups = @{ ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' }
        if ($WebApps) { $lookups.M365App[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Outlook (Web)' = 'Yes' } }
        $lookups.Email[$upn] = if ($isRoomKind -or $Quiet) { [pscustomobject]@{ 'Send Count' = 0; 'Receive Count' = 0; 'Read Count' = 0 } } else { [pscustomobject]@{ 'Send Count' = 25; 'Receive Count' = 120; 'Read Count' = 90 } }
        $lookups.Mailbox[$upn] = [pscustomobject]@{ 'Storage Used (Byte)' = ($MailboxMb * 1MB); 'Item Count' = 10; 'Has Archive' = 'False' }
        $tenant = @{
            AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:rfcSku; AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 90; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10; TenantFamily = 'Enterprise'
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; Lookups = $lookups; ExoConnected = (-not $NoExchange); ExoDataPopulated = (-not $NoExchange); CaDataLoaded = $true
            B2bGuestsCovered = $B2bCovered
        }
        if ($CloudPcLoaded) { $tenant.CloudPcUsageLoaded = $true }
        if ($inventory.ContainsKey('UserLicenseOffTokensMap')) { $tenant.UserLicenseOffTokensMap = $inventory.UserLicenseOffTokensMap }
        $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -EntraData $entra -ExoData $exo -SkuData $script:rfcSku -Thresholds $thresholds -Now $script:rfcNow
        if ($null -eq $ctx) { throw "Build-UserContext returned no context for $upn" }
        if ([bool]$ctx.IsRoomOrEquipment -ne $isRoomKind) { throw "the seat is not a ${Mailbox} -- IsRoomOrEquipment reads $($ctx.IsRoomOrEquipment)" }
        $ctx.CaPolicies = $CaPolicies
        $ctx.RiskPolicies = ''
        $ctx.MdoPolicyCoverage = $Mdo
        if ($Mdo) { $ctx.MdoCoverageNonBuiltIn = $true; $ctx.MdoSharedDomainOk = $true; $ctx.MdoPolicySummary = 'Safe Links' } else { $ctx.MdoCoverageNonBuiltIn = $false }
        if ($Risk) { $ctx.RiskPolicies = $Risk; $ctx.MatchedScopedRiskPolicy = $true }
        if ($Pim) { $ctx.PimEligibleRoles = $Pim }
        return @{ Ctx = $ctx; Tenant = $tenant; Inventory = $inventory }
    }

    # The whole scenario set in its real order, then the real row. A scenario that threw would read as "no card", so a thrown scenario fails the run here.
    function script:Invoke-RfcSet {
        param($Seat)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:rfcScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat, which would read as no card' }
        $Seat.Ctx.AvdEvidence = Get-LoaAvdEvidenceLabel -Tenant $Seat.Tenant   # as Invoke-M365LOA.ps1 stamps it
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        return @{ Recs = $recs; Row = $row }
    }
    # Scenario 110 alone, behind any number of stub PRIOR cards (a scenario hashtable each), for the branches that read an earlier card's claim.
    function script:Invoke-RfcAlone110 {
        param($Seat, [object[]]$Stubs = @())
        Reset-ScenarioErrorTotal
        $stubTags = @($Stubs | ForEach-Object { $_.Tag })
        $recs = @(Invoke-Scenarios -Scenarios (@($Stubs) + $script:rfc110) -Context $Seat.Ctx -TenantContext $Seat.Tenant | Where-Object { $_.Tag -notin $stubTags })
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'scenario 110 threw on this seat, which would read as no card' }
        return @{ Recs = $recs }
    }
    # A seat and its run, built once per key (several Its read the same seat).
    function script:Get-RfcRun {
        param([string]$Key, [scriptblock]$Build)
        if (-not $script:rfcRuns.ContainsKey($Key)) {
            $seat = & $Build
            $script:rfcRuns[$Key] = @{ Seat = $seat; Run = (Invoke-RfcSet $seat) }
        }
        return $script:rfcRuns[$Key]
    }
    function script:Get-RfcCards {
        param($Recs, [string[]]$Tags)
        return , @($Recs | Where-Object { $_.Tag -in $Tags } | Sort-Object -Stable -Property Tag)
    }
    function script:Get-RfcTexts {
        param($Recs)
        return (@($Recs | ForEach-Object { "$($_.Tag): $($_.Text)" }) -join ' | ')
    }
    function script:Get-RfcFlagged {
        param($Rec)
        if ($null -ne $Rec.Metadata -and $Rec.Metadata.ContainsKey('FlaggedSkus')) { return (@($Rec.Metadata['FlaggedSkus']) -join ',') }
        return ''
    }
    # The row's two money columns, asserted present and a [decimal] before their values (a [decimal] cast of a blank cell reads 0 and passes a typed-zero check).
    function script:Assert-RfcRow {
        param($Run, [decimal]$Savings, [decimal]$Compliance, [string]$Where)
        foreach ($column in @($script:rfcMoneyColumn, $script:rfcComplianceColumn)) {
            $Run.Row.PSObject.Properties[$column] | Should -Not -BeNullOrEmpty -Because "$Where : the row carries the '$column' column"
            $Run.Row.$column | Should -BeOfType ([decimal]) -Because "$Where : '$column' is a typed money cell"
        }
        $Run.Row.$($script:rfcMoneyColumn) | Should -Be $Savings -Because "$Where : the row books $($Run.Row.$($script:rfcMoneyColumn)) as '$($Run.Row.'Savings Breakdown')'"
        $Run.Row.$($script:rfcComplianceColumn) | Should -Be $Compliance -Because "$Where : the row's compliance cost"
    }
    # Two cards say the same thing: tag, tier, confidence, both figures, stamp and text, byte for byte.
    function script:Assert-RfcSameCard {
        param($Card, $Twin, [string]$Where)
        $Card.Tag | Should -BeExactly $Twin.Tag -Because "$Where : the tag"
        $Card.Tier | Should -Be $Twin.Tier -Because "$Where : the tier"
        $Card.Confidence | Should -BeExactly $Twin.Confidence -Because "$Where : the confidence"
        $Card.Savings | Should -BeOfType ([decimal])
        $Card.Savings | Should -Be ([decimal]$Twin.Savings) -Because "$Where : the saving"
        $Card.ComplianceCost | Should -BeOfType ([decimal])
        $Card.ComplianceCost | Should -Be ([decimal]$Twin.ComplianceCost) -Because "$Where : the compliance cost"
        (Get-RfcFlagged $Card) | Should -BeExactly (Get-RfcFlagged $Twin) -Because "$Where : the stamp"
        $Card.Text | Should -BeExactly $Twin.Text -Because "$Where : the text, byte for byte"
    }
    # The one Conditional Access card of a run (CA_COMPLIANCE or CA_MDO_COMBINED), or none.
    function script:Get-RfcCaCards {
        param($Recs)
        return Get-RfcCards -Recs $Recs -Tags @('CA_COMPLIANCE', 'CA_MDO_COMBINED')
    }
    # The sentences of a card the way the dashboards split it, and the word count of each (the bullet budget is 40).
    function script:Get-RfcSentences {
        param([string]$Text)
        return @($Text -csplit '(?<=[.!?])\s+(?=[A-Z0-9])')
    }
    # A state-3 card, asserted whole: tag, review, withheld amount, and the sentences of the owner's wording.
    function script:Assert-RfcReviewCard {
        param($Run, [string]$Tag, [string]$RoomsNames, [decimal]$Cost, [string]$Where)
        $cards = Get-RfcCaCards -Recs $Run.Recs
        $cards.Count | Should -Be 1 -Because "$Where : exactly one Conditional Access card -- $(Get-RfcTexts $Run.Recs)"
        $card = $cards[0]
        $card.Tag | Should -BeExactly $Tag -Because "$Where : the tag state 2 would give it"
        $card.Confidence | Should -BeExactly 'Review' -Because "$Where : a review, not a finding"
        $card.Tier | Should -Be 3
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be ([decimal]0) -Because "$Where : the card books no saving"
        $card.ComplianceCost | Should -BeOfType ([decimal])
        $card.ComplianceCost | Should -Be $Cost -Because "$Where : the Entra ID P1 amount is withheld"
        $text = [string]$card.Text
        $text | Should -Match ('The only Entra ID P1 on the account comes with Teams Rooms licensing \(' + [regex]::Escape($RoomsNames) + '\), so it can cover sign-ins of the room device but is not counted as a person''s entitlement\. ') -Because "$Where : what the audit can establish -- $text"
        $p1Phrase = '\(about ' + [regex]::Escape((Format-RfcEuro $script:rfcP1Monthly)) + '/mo, ' + [regex]::Escape((Format-RfcEuro $script:rfcP1Annual)) + '/yr\)'
        $text | Should -Match ('Consider confirming whether a person uses this account -- if so, a user license with Entra ID P1 ' + $p1Phrase + ' may be needed and is not counted here\.') -Because "$Where : the withheld figure stands in conditional prose -- $text"
        # the booking voice of state 2 and of every priced card is absent
        $text | Should -Not -Match 'Conditional Access requires Entra ID P1' -Because "$Where : no requirement statement"
        $text | Should -Not -Match 'has no Entra ID P1' -Because "$Where : the account is not said to lack P1 outright"
        $text | Should -Not -Match '(?i)potential|estimated compliance cost|annual cost|saves?\b' -Because "$Where : no booking label"
        $text | Should -Not -Match 'Entra ID P1 \([^)]*\) (and MDO P1 \([^)]*\) )?(is|are) required' -Because "$Where : the P1 price is not stated as required"
        # advisory tone and the splitter rules
        $text | Should -Not -Match '^[A-Z_]{3,}:' -Because "$Where : no ALL-CAPS tag prefix"
        foreach ($sentence in (Get-RfcSentences -Text $text)) {
            @($sentence -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "$Where : a bullet of the dashboards is at most 40 words -- $sentence"
            $sentence | Should -Not -Match '^(It|Its|They|Their|This|That|These|Those)\b' -Because "$Where : no sentence opens on a pronoun -- $sentence"
        }
        return $card
    }

    # A state-3 card on an account the audit KNOWS is not a room device (owner ruling 2026-11-22): the gap card of the same account without the Rooms licence -- tag, tier, confidence, both figures, priority,
    # category, stamp -- and a text that is the twin's with ONE sentence added, between the policy names and the requirement, which names the Rooms licence and says it covers the room device and not this account.
    function script:Assert-RfcRoomsGapCard {
        param($Run, $TwinRun, [string]$Tag, [string]$RoomsNames, [decimal]$Cost, [string]$Where)
        $cards = Get-RfcCaCards -Recs $Run.Recs
        $cards.Count | Should -Be 1 -Because "$Where : exactly one Conditional Access card -- $(Get-RfcTexts $Run.Recs)"
        $twinCards = Get-RfcCaCards -Recs $TwinRun.Recs
        $twinCards.Count | Should -Be 1 -Because "$Where : non-vacuity, the twin has its gap card -- $(Get-RfcTexts $TwinRun.Recs)"
        $card = $cards[0]; $twinCard = $twinCards[0]
        $card.Tag | Should -BeExactly $Tag -Because "$Where : the tag"
        $card.Tag | Should -BeExactly $twinCard.Tag -Because "$Where : the twin's tag"
        $card.Confidence | Should -BeExactly 'High' -Because "$Where : the gap is a finding, not a review"
        $card.Confidence | Should -BeExactly $twinCard.Confidence
        $card.Tier | Should -Be 3
        $card.Tier | Should -Be $twinCard.Tier
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be ([decimal]0) -Because "$Where : the card books no saving"
        $card.ComplianceCost | Should -BeOfType ([decimal])
        $card.ComplianceCost | Should -Be $Cost -Because "$Where : the gap is priced from the price map"
        $card.ComplianceCost | Should -Be ([decimal]$twinCard.ComplianceCost) -Because "$Where : the twin's compliance cost"
        $card.Priority | Should -Be ([int]$twinCard.Priority) -Because "$Where : the twin's priority, so the card competes for the row's category as the twin's does"
        $card.Priority | Should -Be 110 -Because "$Where : the scenario's own priority, not the informational band"
        $card.Category | Should -BeExactly $twinCard.Category
        (Get-RfcFlagged $card) | Should -BeExactly (Get-RfcFlagged $twinCard)
        $sentence = "The only Entra ID P1 on the account comes with Teams Rooms licensing ($RoomsNames), which covers the room device and not this account. "
        ([regex]::Matches([string]$card.Text, [regex]::Escape($sentence))).Count | Should -Be 1 -Because "$Where : the sentence that names the Rooms licence stands once -- $($card.Text)"
        ([string]$card.Text).Replace($sentence, '') | Should -BeExactly ([string]$twinCard.Text) -Because "$Where : the text is the twin's with that one sentence added"
        ([string]$card.Text) | Should -Not -Match 'is not counted as a person|Consider confirming whether a person uses this account' -Because "$Where : the Review wording of the undetermined case is absent"
        ([string]$card.Text) | Should -Not -Match '^[A-Z_]{3,}:' -Because "$Where : no ALL-CAPS tag prefix"
        foreach ($part in (Get-RfcSentences -Text ([string]$card.Text))) {
            @($part -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "$Where : a bullet of the dashboards is at most 40 words -- $part"
            $part | Should -Not -Match '^(It|Its|They|Their|This|That|These|Those)\b' -Because "$Where : no sentence opens on a pronoun -- $part"
        }
        return $card
    }
}

Describe 'C1 -- Get-LoaPersonalEffectiveSkuSet: the account''s entitlements without what only a Teams Rooms licence supplies' {
    It 'is exported by Helpers and answers a case-insensitive HashSet, never null (a null context, a null tenant and no arguments included)' {
        (Get-Command -Module Helpers -Name 'Get-LoaPersonalEffectiveSkuSet' -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty
        $seat = New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD')
        $set = Get-LoaPersonalEffectiveSkuSet -Ctx $seat.Ctx -Tenant $seat.Tenant
        ($set -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue
        $set.Comparer.Equals('EXCHANGESTANDARD', 'exchangestandard') | Should -BeTrue -Because 'the comparer ignores case, as Get-LoaEffectiveSkuSet''s does'
        $set.Contains('exchangestandard') | Should -BeTrue
        foreach ($empty in @((Get-LoaPersonalEffectiveSkuSet -Ctx $null -Tenant $null), (Get-LoaPersonalEffectiveSkuSet), (Get-LoaPersonalEffectiveSkuSet -Ctx $seat.Ctx -Tenant $null))) {
            ($null -ne $empty) | Should -BeTrue
            ($empty -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue
        }
        (Get-LoaPersonalEffectiveSkuSet -Ctx $null -Tenant $null).Count | Should -Be 0
    }

    It 'a person holding <Rooms> beside Exchange Online Plan 1 holds exactly Plan 1 for the person; the account''s own set holds the Rooms plans (<Why>)' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Why = 'Rooms Pro: Entra ID P1, Intune, Teams Phone, Audio Conferencing'; HasRow = $true }
        @{ Rooms = 'MTR_PREM'; Why = 'the legacy Premium: the same row as Pro'; HasRow = $true }
        @{ Rooms = 'MEETING_ROOM'; Why = 'Rooms Standard: a row without Entra ID P1'; HasRow = $true }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing'; Why = 'no catalogue row'; HasRow = $false }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro_FAC'; Why = 'no catalogue row'; HasRow = $false }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro_GCC'; Why = 'no catalogue row'; HasRow = $false }
        @{ Rooms = 'Microsoft_Teams_Rooms_Basic'; Why = 'no catalogue row'; HasRow = $false }
        @{ Rooms = 'Microsoft_Teams_Rooms_Basic_without_Audio_Conferencing'; Why = 'no catalogue row'; HasRow = $false }
        @{ Rooms = 'Microsoft_Teams_Rooms_Basic_FAC'; Why = 'no catalogue row'; HasRow = $false }
        @{ Rooms = 'MEETING_ROOM_NOAUDIOCONF'; Why = 'no catalogue row'; HasRow = $false }
        @{ Rooms = 'MEETING_ROOM_GOV'; Why = 'no catalogue row'; HasRow = $false }
        @{ Rooms = 'MEETING_ROOM_GOV_NOAUDIOCONF'; Why = 'no catalogue row'; HasRow = $false }
    ) {
        $script:rfcSku.SuiteIncludes.ContainsKey($Rooms) | Should -Be $HasRow -Because "non-vacuity: the catalogue $(if ($HasRow) { 'has' } else { 'has no' }) row for $Rooms"
        $seat = New-RfcSeat -Skus @($Rooms, 'EXCHANGESTANDARD')
        $seat.Ctx.EffectiveSkuSet.Contains($Rooms) | Should -BeTrue -Because 'non-vacuity: the account''s own set holds the Rooms part number'
        $personal = Get-LoaPersonalEffectiveSkuSet -Ctx $seat.Ctx -Tenant $seat.Tenant
        $personal.SetEquals([string[]]@('EXCHANGESTANDARD')) | Should -BeTrue -Because "$Rooms is a device licence: the person holds Plan 1 and nothing the Rooms licence brings -- $(@($personal) -join ', ')"
        foreach ($token in @($script:rfcSku.SuiteIncludes[$Rooms])) { $personal.Contains([string]$token) | Should -BeFalse -Because "the Rooms row token $token is not the person's" }
        $personal.Contains($Rooms) | Should -BeFalse
    }

    It 'a room device keeps the device reading: the account''s own set, Rooms Pro''s Entra ID P1 and Intune included (<Rooms>)' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Mailbox = 'RoomMailbox' }
        @{ Rooms = 'MTR_PREM'; Mailbox = 'RoomMailbox' }
        @{ Rooms = 'MEETING_ROOM'; Mailbox = 'EquipmentMailbox' }
    ) {
        $seat = New-RfcSeat -Skus @($Rooms, 'EXCHANGESTANDARD') -Mailbox $Mailbox
        $seat.Ctx.IsRoomOrEquipment | Should -BeTrue
        $personal = Get-LoaPersonalEffectiveSkuSet -Ctx $seat.Ctx -Tenant $seat.Tenant
        $personal.SetEquals($seat.Ctx.EffectiveSkuSet) | Should -BeTrue -Because 'for a room device Rooms coverage stays valid'
        $personal.Contains('INTUNE_A') | Should -BeTrue
        if ($Rooms -ne 'MEETING_ROOM') { $personal.Contains('AAD_PREMIUM') | Should -BeTrue -Because "$Rooms carries Entra ID P1 for the room" }
        [object]::ReferenceEquals($personal, $seat.Ctx.EffectiveSkuSet) | Should -BeFalse -Because 'a new set, so no caller can change the context through it'
    }

    It 'a shared mailbox and a guest are not room devices: both read like a person (<Kind>)' -ForEach @(
        @{ Kind = 'shared mailbox'; Mailbox = 'SharedMailbox'; Guest = $false }
        @{ Kind = 'guest'; Mailbox = 'UserMailbox'; Guest = $true }
    ) {
        $seat = if ($Guest) { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Mailbox $Mailbox -Guest } else { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Mailbox $Mailbox }
        $seat.Ctx.IsRoomOrEquipment | Should -BeFalse
        $seat.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeTrue -Because 'non-vacuity: the account''s own set holds the Rooms Entra ID P1'
        $personal = Get-LoaPersonalEffectiveSkuSet -Ctx $seat.Ctx -Tenant $seat.Tenant
        $personal.SetEquals([string[]]@('EXCHANGESTANDARD')) | Should -BeTrue -Because "$Kind : no Rooms plan counts"
    }

    # THE EQUALITY PIN. For an account holding no Teams Rooms licence the answer is the account's own set, so every seat the ruling is not about reads as before. Two legs: against
    # ctx.EffectiveSkuSet, and against Get-LoaEffectiveSkuSet rebuilt from the SKU list with the seat's own two maps (the function Build-UserContext calls). The stacks are real grid stacks,
    # the plan-off traits are the grid's own kinds (a plan switched off on one licence, on two, a carried token), and each runs on both map paths (the per-licence map, and the flat set an
    # inventory from before the map hands over).
    It 'for an account with no Teams Rooms licence the set equals ctx.EffectiveSkuSet and the rebuild: <Stack>, <Trait> (<Paths>)' -ForEach @(
        @{ Stack = @('SPE_E3'); Trait = 'nothing off'; Off = $null }
        @{ Stack = @('SPE_E3'); Trait = 'E3 Entra ID P1 off'; Off = @{ SPE_E3 = @('AAD_PREMIUM') } }
        @{ Stack = @('SPE_E3'); Trait = 'E3 Teams off'; Off = @{ SPE_E3 = @('TEAMS1') } }
        @{ Stack = @('SPE_E5'); Trait = 'nothing off'; Off = $null }
        @{ Stack = @('SPE_E5'); Trait = 'E5 Intune off'; Off = @{ SPE_E5 = @('INTUNE_A') } }
        @{ Stack = @('SPB'); Trait = 'nothing off'; Off = $null }
        @{ Stack = @('SPB', 'EMS'); Trait = 'EMS Entra ID P1 off'; Off = @{ EMS = @('AAD_PREMIUM') } }
        @{ Stack = @('SPE_E3', 'EMS'); Trait = 'both Entra ID P1 off'; Off = @{ SPE_E3 = @('AAD_PREMIUM'); EMS = @('AAD_PREMIUM') } }
        @{ Stack = @('SPE_E3', 'AAD_PREMIUM'); Trait = 'nothing off'; Off = $null }
        @{ Stack = @('ENTERPRISEPACK'); Trait = 'nothing off'; Off = $null }
        @{ Stack = @('STANDARDPACK'); Trait = 'nothing off'; Off = $null }
        @{ Stack = @('EXCHANGESTANDARD'); Trait = 'nothing off'; Off = $null }
        @{ Stack = @('SPE_F1'); Trait = 'nothing off'; Off = $null }
        @{ Stack = @('SPE_E3', 'MCOEV'); Trait = 'nothing off'; Off = $null }
        @{ Stack = @('Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing'); Trait = 'a Rooms spelling is the only licence'; Off = $null; Rooms = $true }
    ) {
        foreach ($perLicence in @($true, $false)) {
            $seat = if ($null -eq $Off) { New-RfcSeat -Skus $Stack } else { New-RfcSeat -Skus $Stack -Off $Off -PerLicence $perLicence }
            $upn = [string]$seat.Ctx.UPN
            $personal = Get-LoaPersonalEffectiveSkuSet -Ctx $seat.Ctx -Tenant $seat.Tenant
            if (-not $Rooms) {
                $personal.SetEquals($seat.Ctx.EffectiveSkuSet) | Should -BeTrue -Because "$($Stack -join '+') / $Trait / perLicence=$perLicence : equals ctx.EffectiveSkuSet"
                # leg two: the rebuild from the SKU list with the seat's own maps
                $flat = if ($seat.Inventory.UserDisabledPlansMap.ContainsKey($upn)) { $seat.Inventory.UserDisabledPlansMap[$upn] } else { $null }
                $own = if ($seat.Inventory.ContainsKey('UserLicenseOffTokensMap') -and $seat.Inventory.UserLicenseOffTokensMap.ContainsKey($upn)) { $seat.Inventory.UserLicenseOffTokensMap[$upn] } else { $null }
                $rebuilt = Get-LoaEffectiveSkuSet -SkuList $seat.Ctx.SkuList -SuiteIncludes $script:rfcSku.SuiteIncludes -DisabledPlans $flat -LicenseOffTokens $own
                $personal.SetEquals($rebuilt) | Should -BeTrue -Because "$($Stack -join '+') / $Trait / perLicence=$perLicence : equals the rebuild Build-UserContext's own call makes"
            } else {
                # a Rooms spelling with no catalogue row alone: nothing for the person
                $personal.Count | Should -Be 0 -Because 'a Rooms licence alone gives the person nothing'
            }
        }
    }

    It 'the traits are not vacuous: the plan-off seats really differ from their plain seat, so the equality above is read across a real change' {
        $plain = New-RfcSeat -Skus @('SPE_E3')
        $off = New-RfcSeat -Skus @('SPE_E3') -Off @{ SPE_E3 = @('AAD_PREMIUM') }
        $plain.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeTrue
        $off.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeFalse -Because 'the switched-off plan takes the token out of the account''s set'
        (Get-LoaPersonalEffectiveSkuSet -Ctx $off.Ctx -Tenant $off.Tenant).Contains('AAD_PREMIUM') | Should -BeFalse
    }

    It 'a hand-built context whose set was written apart from its SKU list is returned as written when no Teams Rooms licence is held (and rebuilt from the list when one is)' {
        $held = [UserContext]::new()
        $held.UPN = 'handbuilt@contoso.com'; $held.SkuList = [string[]]@('SPE_E3')
        $held.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$held.EffectiveSkuSet.Add('AAD_PREMIUM')
        $tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:rfcSku }
        $result = Get-LoaPersonalEffectiveSkuSet -Ctx $held -Tenant $tenant
        $result.SetEquals([string[]]@('AAD_PREMIUM')) | Should -BeTrue -Because 'no Teams Rooms licence: the context''s own set is the answer, not a rebuild that would add the whole E3 row'
        $withRooms = [UserContext]::new()
        $withRooms.UPN = 'handbuilt@contoso.com'; $withRooms.SkuList = [string[]]@('SPE_E3', 'Microsoft_Teams_Rooms_Pro')
        $withRooms.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$withRooms.EffectiveSkuSet.Add('AAD_PREMIUM')
        $rebuilt = Get-LoaPersonalEffectiveSkuSet -Ctx $withRooms -Tenant $tenant
        $rebuilt.Contains('TEAMS1') | Should -BeTrue -Because 'a Teams Rooms licence is held, so the set is rebuilt from the SKU list without it: the E3 row is there'
        $rebuilt.Contains('MCOEV') | Should -BeFalse -Because 'and what only the Rooms licence carries is not'
    }

    It 'honours the licence''s OWN switched-off plans: a plan off on the suite beside a live Rooms licence leaves the person without it; a plan off on the Rooms licence beside a live suite does not' {
        # Microsoft 365 E3 with its Entra ID P1 plan switched off, Teams Rooms Pro live: the account holds P1 (the Rooms row), the person does not; the suite's own Intune is the person's.
        $suiteOff = New-RfcSeat -Skus @('SPE_E3', 'Microsoft_Teams_Rooms_Pro') -Off @{ SPE_E3 = @('AAD_PREMIUM') }
        $suiteOff.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeTrue -Because 'non-vacuity: the Rooms row keeps P1 live on the account'
        $personal = Get-LoaPersonalEffectiveSkuSet -Ctx $suiteOff.Ctx -Tenant $suiteOff.Tenant
        $personal.Contains('AAD_PREMIUM') | Should -BeFalse -Because 'the suite''s own P1 plan is off and the Rooms licence is not the person''s'
        $personal.Contains('INTUNE_A') | Should -BeTrue -Because 'the suite''s Intune is live'
        # the opposite: P1 switched off on the Rooms licence, live on the suite
        $roomsOff = New-RfcSeat -Skus @('SPE_E3', 'Microsoft_Teams_Rooms_Pro') -Off @{ Microsoft_Teams_Rooms_Pro = @('AAD_PREMIUM') }
        $roomsOff.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeTrue -Because 'non-vacuity: the suite keeps P1 live'
        (Get-LoaPersonalEffectiveSkuSet -Ctx $roomsOff.Ctx -Tenant $roomsOff.Tenant).Contains('AAD_PREMIUM') | Should -BeTrue -Because 'a genuine user licence supplies it whatever the Rooms licence does'
        # the flat path (an inventory from before the per-licence map): the flat set takes the token out of EVERY row, the Rooms row included
        $flatOnly = New-RfcSeat -Skus @('SPE_E3', 'Microsoft_Teams_Rooms_Pro') -Off @{ SPE_E3 = @('AAD_PREMIUM') } -PerLicence $false
        $flatOnly.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeFalse -Because 'non-vacuity: the flat filter strips it everywhere'
        (Get-LoaPersonalEffectiveSkuSet -Ctx $flatOnly.Ctx -Tenant $flatOnly.Tenant).Contains('AAD_PREMIUM') | Should -BeFalse
    }

    It 'reads the catalogue of the TENANT it is given: a synthetic row for the suite shows through, and the real one answers with the real tenant' {
        $seat = New-RfcSeat -Skus @('SPE_E3', 'Microsoft_Teams_Rooms_Pro')
        $rows = @{}
        foreach ($key in @($script:rfcSku.SuiteIncludes.Keys)) { $rows[$key] = $script:rfcSku.SuiteIncludes[$key] }
        $rows['SPE_E3'] = @('SYNTHETIC_PLAN')
        $clone = @{}
        foreach ($key in @($script:rfcSku.Keys)) { $clone[$key] = $script:rfcSku[$key] }
        $clone['SuiteIncludes'] = $rows
        $synthetic = Get-LoaPersonalEffectiveSkuSet -Ctx $seat.Ctx -Tenant @{ SkuData = $clone }
        $synthetic.Contains('SYNTHETIC_PLAN') | Should -BeTrue -Because 'the suite''s row is read from the tenant''s catalogue'
        $synthetic.Contains('AAD_PREMIUM') | Should -BeFalse -Because 'and the real E3 row, which carries Entra ID P1, is not what was read'
        (Get-LoaPersonalEffectiveSkuSet -Ctx $seat.Ctx -Tenant $seat.Tenant).Contains('AAD_PREMIUM') | Should -BeTrue -Because 'with the real tenant the E3 row answers'
    }
    It 'never changes the context''s own set, and answers a new object on every call' {
        $seat = New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD')
        $before = @($seat.Ctx.EffectiveSkuSet | Sort-Object) -join ','
        $first = Get-LoaPersonalEffectiveSkuSet -Ctx $seat.Ctx -Tenant $seat.Tenant
        $second = Get-LoaPersonalEffectiveSkuSet -Ctx $seat.Ctx -Tenant $seat.Tenant
        [object]::ReferenceEquals($first, $second) | Should -BeFalse
        [void]$first.Add('MUTATED_BY_A_CALLER')
        (@($seat.Ctx.EffectiveSkuSet | Sort-Object) -join ',') | Should -BeExactly $before
        $second.Contains('MUTATED_BY_A_CALLER') | Should -BeFalse
    }

    It 'never throws on odd shapes: a hashtable context, a context without a SKU list, a tenant that is a custom object, a tenant without maps or catalogue' {
        $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$set.Add('AAD_PREMIUM')
        { Get-LoaPersonalEffectiveSkuSet -Ctx @{ UPN = 'x@contoso.com'; EffectiveSkuSet = $set; SkuList = @('Microsoft_Teams_Rooms_Pro') } -Tenant @{} } | Should -Not -Throw
        $viaTable = Get-LoaPersonalEffectiveSkuSet -Ctx @{ UPN = 'x@contoso.com'; EffectiveSkuSet = $set; SkuList = @('Microsoft_Teams_Rooms_Pro', 'AAD_PREMIUM') } -Tenant @{}
        $viaTable.Contains('AAD_PREMIUM') | Should -BeTrue -Because 'a licence that is not a Rooms licence holds the token'
        { Get-LoaPersonalEffectiveSkuSet -Ctx ([pscustomobject]@{ UPN = 'x@contoso.com' }) -Tenant ([pscustomobject]@{ SkuData = $script:rfcSku }) } | Should -Not -Throw
        $noList = Get-LoaPersonalEffectiveSkuSet -Ctx ([pscustomobject]@{ UPN = 'x@contoso.com'; EffectiveSkuSet = $set }) -Tenant $null
        $noList.Contains('AAD_PREMIUM') | Should -BeTrue -Because 'no SKU list means no Rooms licence is held: the context''s set stands'
        { Get-LoaPersonalEffectiveSkuSet -Ctx ([pscustomobject]@{ UPN = 'x@contoso.com'; SkuList = @('Microsoft_Teams_Rooms_Pro'); EffectiveSkuSet = $set }) -Tenant ([pscustomobject]@{ Other = 1 }) } | Should -Not -Throw
    }
}

Describe 'C2 -- scenario 110 on an account in Conditional Access scope: the Entra ID P1 in three states' {
    It 'the premises: the two annual figures are the shipped price list''s (Entra ID P1 76.92, Defender for Office 365 Plan 1 20.76) and the twin of a Rooms seat is the ordinary gap' {
        $script:rfcP1Annual | Should -Be (76.92d) -Because '6.41 x 12, derived from the live price map'
        $script:rfcMdoAnnual | Should -Be (20.76d) -Because '1.73 x 12, derived from the live price map'
        $twin = Get-RfcRun -Key 'twin-plan1' -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD') }
        $cards = Get-RfcCaCards -Recs $twin.Run.Recs
        $cards.Count | Should -Be 1 -Because (Get-RfcTexts $twin.Run.Recs)
        $cards[0].Tag | Should -BeExactly 'CA_COMPLIANCE'
        $cards[0].Confidence | Should -BeExactly 'High'
        $cards[0].ComplianceCost | Should -Be $script:rfcP1Annual
        Assert-RfcRow -Run $twin.Run -Savings 0 -Compliance $script:rfcP1Annual -Where 'Exchange Online Plan 1 alone'
    }

    # ---- STATE 3: only a Teams Rooms licence supplies the Entra ID P1 ------------------------------------------------------------------------------------------------
    # 2026-11-22 (owner ruling): where the audit KNOWS the account is not a room device -- it read the mailbox type -- the account has the twin's gap and gets the twin's card, priced; the Review card is
    # for the account the audit cannot tell from a room device (tested below with a run that has no Exchange).
    It 'state 3, the mailbox type read: a person holding <Rooms> beside Exchange Online Plan 1 gets the gap card of the same person without it -- High, the P1 annual figure, Priority 110 -- plus one sentence naming the Rooms licence; the row books the compliance cost' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Name = 'Microsoft Teams Rooms Pro' }
        @{ Rooms = 'MTR_PREM'; Name = 'Teams Rooms Premium' }
    ) {
        (Resolve-SkuFriendlyName $Rooms) | Should -BeExactly $Name -Because 'non-vacuity: the name the card prints is the catalogue''s'
        @($script:rfcSku.SuiteIncludes[$Rooms]) | Should -Contain 'AAD_PREMIUM' -Because "non-vacuity: the $Rooms row names Entra ID P1"
        $twin = Get-RfcRun -Key 'twin-plan1' -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD') }
        $r = Get-RfcRun -Key "state3-$Rooms" -Build { New-RfcSeat -Skus @($Rooms, 'EXCHANGESTANDARD') }
        $r.Seat.Ctx.IsRoomOrEquipment | Should -BeFalse
        $r.Seat.Ctx.MailboxType | Should -BeExactly 'UserMailbox' -Because 'non-vacuity: the Exchange sweep returned the mailbox type, so the account is known not to be a room device'
        $r.Seat.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because 'a policy is in scope'
        $null = Assert-RfcRoomsGapCard -Run $r.Run -TwinRun $twin.Run -Tag 'CA_COMPLIANCE' -RoomsNames $Name -Cost $script:rfcP1Annual -Where "$Rooms + Plan 1"
        $r.Run.Recs.Where({ $_.Tag -eq 'CA_COMPLIANCE' })[0].Text | Should -Match '^User is targeted by 1 Conditional Access policy but has no Entra ID P1 entitlement\. CA policy 1 of 1: "Test CA Policy"\. '
        Assert-RfcRow -Run $r.Run -Savings 0 -Compliance $script:rfcP1Annual -Where "$Rooms + Plan 1"
        $r.Run.Row.'Assessment Category' | Should -BeExactly $twin.Run.Row.'Assessment Category' -Because 'the gap card (Priority 110) takes the primary slot from 205''s card exactly as it does on the twin'
        $r.Run.Row.'Assessment Category' | Should -BeExactly 'Compliance Gap'
        @("$($r.Run.Row.'All Tags')" -split '\s*;\s*') | Should -Contain 'CA_COMPLIANCE'
        $r.Run.Row.'Assessment Confidence' | Should -BeExactly 'High'
    }

    It 'state 3, the audit cannot tell a room device from the account (a run without Exchange): a person holding <Rooms> beside Plan 1 keeps the Review card -- under the gap''s tag, at Review, no P1 amount, Priority 282, the figure only in prose; the row books no compliance cost' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Name = 'Microsoft Teams Rooms Pro' }
        @{ Rooms = 'MTR_PREM'; Name = 'Teams Rooms Premium' }
    ) {
        $r = Get-RfcRun -Key "state3-noexo-$Rooms" -Build { New-RfcSeat -Skus @($Rooms, 'EXCHANGESTANDARD') -NoExchange }
        $r.Seat.Ctx.IsRoomOrEquipment | Should -BeFalse -Because 'non-vacuity: false for want of evidence -- no Exchange sweep ran'
        $r.Seat.Ctx.MailboxType | Should -BeExactly '' -Because 'the mailbox type was never read'
        $r.Seat.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because 'a policy is in scope'
        $null = Assert-RfcReviewCard -Run $r.Run -Tag 'CA_COMPLIANCE' -RoomsNames $Name -Cost ([decimal]0) -Where "$Rooms + Plan 1, no Exchange"
        $card = $r.Run.Recs.Where({ $_.Tag -eq 'CA_COMPLIANCE' })[0]
        $card.Text | Should -Match '^User is targeted by 1 Conditional Access policy\. CA policy 1 of 1: "Test CA Policy"\. '
        $card.Category | Should -BeExactly 'Compliance Gap' -Because 'the card keeps the category of the licensed gap; the unlicensed category is for an account with no licence'
        $card.Priority | Should -Be 282 -Because 'a card with no saving and no compliance cost sits in the informational band, so it cannot win the primary slot over a card that books money'
        Assert-RfcRow -Run $r.Run -Savings 0 -Compliance 0 -Where "$Rooms + Plan 1, no Exchange"
        $r.Run.Row.'Assessment Category' | Should -BeExactly 'Exchange Kiosk Candidate' -Because 'the row keeps the category master gave it (205''s card on the Plan 1): the review card, with no saving and no cost, does not take the primary slot'
        @("$($r.Run.Row.'All Tags')" -split '\s*;\s*') | Should -Contain 'CA_COMPLIANCE'
        $r.Run.Row.'Assessment Confidence' | Should -BeExactly 'Review'
    }

    It 'state 3 names every Teams Rooms licence that carries the P1 live, and only those: Pro beside the legacy Premium names both; Pro with its own P1 plan off beside Premium names Premium alone' {
        $twin = Get-RfcRun -Key 'twin-plan1' -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD') }
        $both = Get-RfcRun -Key 'state3-two' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'MTR_PREM', 'EXCHANGESTANDARD') }
        $null = Assert-RfcRoomsGapCard -Run $both.Run -TwinRun $twin.Run -Tag 'CA_COMPLIANCE' -RoomsNames 'Microsoft Teams Rooms Pro and Teams Rooms Premium' -Cost $script:rfcP1Annual -Where 'Pro + Premium'
        $proOff = Get-RfcRun -Key 'state3-proOff' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'MTR_PREM', 'EXCHANGESTANDARD') -Off @{ Microsoft_Teams_Rooms_Pro = @('AAD_PREMIUM') } }
        $proOff.Seat.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeTrue -Because 'non-vacuity: Premium still carries P1 live'
        $null = Assert-RfcRoomsGapCard -Run $proOff.Run -TwinRun $twin.Run -Tag 'CA_COMPLIANCE' -RoomsNames 'Teams Rooms Premium' -Cost $script:rfcP1Annual -Where 'Pro with P1 off + Premium'
        # a Rooms licence with its P1 switched off and nothing else carrying it: the account's own set has no P1 at all -> state 2, the ordinary gap
        $onlyOff = Get-RfcRun -Key 'state2-proOffAlone' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Off @{ Microsoft_Teams_Rooms_Pro = @('AAD_PREMIUM') } }
        $cards = Get-RfcCaCards -Recs $onlyOff.Run.Recs
        $cards.Count | Should -Be 1 -Because (Get-RfcTexts $onlyOff.Run.Recs)
        $cards[0].Confidence | Should -BeExactly 'High' -Because 'P1 is live nowhere, so the account is in the ordinary gap'
        $cards[0].ComplianceCost | Should -Be $script:rfcP1Annual
        $cards[0].Text | Should -Match 'has no Entra ID P1 entitlement'
        $cards[0].Text | Should -Not -Match 'comes with Teams Rooms licensing' -Because 'state 2: no Rooms licence supplies P1, so the sentence naming one is not written'
    }

    # ---- STATE 2: nothing on the account supplies it (the controls) ---------------------------------------------------------------------------------------------------
    It 'state 2 (control): <Rooms> carries no Entra ID P1, so the account is in the ordinary gap -- the card equals the card of the same seat without it, byte for byte, at the full figure and High' -ForEach @(
        @{ Rooms = 'MEETING_ROOM' }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing' }
        @{ Rooms = 'Microsoft_Teams_Rooms_Basic' }
    ) {
        @($script:rfcSku.SuiteIncludes[$Rooms]) | Should -Not -Contain 'AAD_PREMIUM' -Because "non-vacuity: $Rooms carries no Entra ID P1"
        $twin = Get-RfcRun -Key 'twin-plan1' -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD') }
        $r = Get-RfcRun -Key "state2-$Rooms" -Build { New-RfcSeat -Skus @($Rooms, 'EXCHANGESTANDARD') }
        $cards = Get-RfcCaCards -Recs $r.Run.Recs
        $cards.Count | Should -Be 1 -Because (Get-RfcTexts $r.Run.Recs)
        Assert-RfcSameCard -Card $cards[0] -Twin (Get-RfcCaCards -Recs $twin.Run.Recs)[0] -Where "$Rooms + Plan 1"
        $cards[0].Confidence | Should -BeExactly 'High'
        $cards[0].ComplianceCost | Should -Be $script:rfcP1Annual
        $cards[0].Text | Should -Match 'but has no Entra ID P1 entitlement'
        Assert-RfcRow -Run $r.Run -Savings 0 -Compliance $script:rfcP1Annual -Where "$Rooms + Plan 1"
    }

    # ---- STATE 1: a licence that covers the person supplies it --------------------------------------------------------------------------------------------------------
    It 'state 1: a genuine user entitlement beside Rooms Pro leaves the account without a Conditional Access card, and no duplicate is put forward for it (<L>)' -ForEach @(
        @{ L = 'standalone Entra ID P1'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', 'AAD_PREMIUM') }
        @{ L = 'Entra ID P2'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', 'AAD_PREMIUM_P2') }
        @{ L = 'Microsoft 365 E3'; Skus = @('Microsoft_Teams_Rooms_Pro', 'SPE_E3') }
        @{ L = 'Enterprise Mobility + Security'; Skus = @('Microsoft_Teams_Rooms_Pro', 'EMS', 'EXCHANGESTANDARD') }
        @{ L = 'Business Premium'; Skus = @('Microsoft_Teams_Rooms_Pro', 'SPB') }
    ) {
        $r = Get-RfcRun -Key "state1-$($Skus -join '+')" -Build { New-RfcSeat -Skus $Skus }
        (Get-RfcCaCards -Recs $r.Run.Recs).Count | Should -Be 0 -Because "$L : a licence that covers the person supplies P1 -- $(Get-RfcTexts $r.Run.Recs)"
        (Get-RfcCards -Recs $r.Run.Recs -Tags @('DUPLICATE', 'DUPLICATE_REVIEW')).Count | Should -Be 0 -Because "$L : 070 does not put the licence forward as included in Teams Rooms Pro on a person"
        $r.Run.Row.$($script:rfcComplianceColumn) | Should -BeOfType ([decimal])
        $r.Run.Row.$($script:rfcComplianceColumn) | Should -Be ([decimal]0) -Because "$L : no compliance cost on the row"
    }

    It 'the entitlement is SWITCHED OFF: <L> beside Rooms Pro is state 3 again -- its card is the gap card of the same seat without the Rooms licence plus the Rooms sentence' -ForEach @(
        @{ L = 'Microsoft 365 E3 with its Entra ID P1 plan off'; Skus = @('SPE_E3', 'Microsoft_Teams_Rooms_Pro'); TwinSkus = @('SPE_E3'); Off = @{ SPE_E3 = @('AAD_PREMIUM') } }
        @{ L = 'Enterprise Mobility + Security with its Entra ID P1 plan off'; Skus = @('EMS', 'EXCHANGESTANDARD', 'Microsoft_Teams_Rooms_Pro'); TwinSkus = @('EMS', 'EXCHANGESTANDARD'); Off = @{ EMS = @('AAD_PREMIUM') } }
    ) {
        $key = $Skus -join '+'
        $r = Get-RfcRun -Key "off-$key" -Build { New-RfcSeat -Skus $Skus -Off $Off }
        $r.Seat.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeTrue -Because 'non-vacuity: the Rooms row keeps P1 live on the account'
        $twin = Get-RfcRun -Key "off-twin-$key" -Build { New-RfcSeat -Skus $TwinSkus -Off $Off }
        $twin.Seat.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeFalse -Because 'non-vacuity: without the Rooms licence nothing supplies P1'
        $twinCards = Get-RfcCaCards -Recs $twin.Run.Recs
        $twinCards.Count | Should -Be 1 -Because (Get-RfcTexts $twin.Run.Recs)
        $twinCards[0].Confidence | Should -BeExactly 'High'
        $twinCards[0].ComplianceCost | Should -Be $script:rfcP1Annual
        $null = Assert-RfcRoomsGapCard -Run $r.Run -TwinRun $twin.Run -Tag 'CA_COMPLIANCE' -RoomsNames 'Microsoft Teams Rooms Pro' -Cost $script:rfcP1Annual -Where $L
    }

    # ---- THE ROOM DEVICE ----------------------------------------------------------------------------------------------------------------------------------------------
    It 'a verified room device: Rooms coverage stays valid -- no Conditional Access card, no compliance cost, the room card as before' {
        $room = Get-RfcRun -Key 'room-pro' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Mailbox RoomMailbox }
        $room.Seat.Ctx.IsRoomOrEquipment | Should -BeTrue
        $room.Seat.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because 'a policy is in scope, so the silence is the room rule''s and not an empty scope'
        (Get-RfcCaCards -Recs $room.Run.Recs).Count | Should -Be 0 -Because (Get-RfcTexts $room.Run.Recs)
        $cards = Get-RfcCards -Recs $room.Run.Recs -Tags @('ROOM_EQUIPMENT')
        $cards.Count | Should -Be 1 -Because (Get-RfcTexts $room.Run.Recs)
        $planOneAnnual = [math]::Round([decimal](Get-SkuMonthlyPrice 'EXCHANGESTANDARD') * 12, 2)
        $planOneAnnual | Should -Be ([decimal]42.00) -Because 'Exchange Online Plan 1, 3.50 x 12'
        $cards[0].Savings | Should -BeOfType ([decimal])
        $cards[0].Savings | Should -Be $planOneAnnual -Because 'the room card books the non-room licence it holds, as before'
        Assert-RfcRow -Run $room.Run -Savings $planOneAnnual -Compliance 0 -Where 'room device'
    }

    It 'THE PAIR: the same SKUs on a person and on a room device give different answers -- the person the gap card, the room no card and its own room card' {
        $skus = @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD')
        $person = Get-RfcRun -Key 'state3-Microsoft_Teams_Rooms_Pro' -Build { New-RfcSeat -Skus $skus }
        $room = Get-RfcRun -Key 'room-pro' -Build { New-RfcSeat -Skus $skus -Mailbox RoomMailbox }
        (@($person.Seat.Ctx.SkuList) -join '+') | Should -BeExactly (@($room.Seat.Ctx.SkuList) -join '+') -Because 'the same assigned SKUs'
        $person.Seat.Ctx.CaPolicies | Should -BeExactly $room.Seat.Ctx.CaPolicies -Because 'the same policy in scope'
        $person.Seat.Ctx.IsRoomOrEquipment | Should -BeFalse
        $room.Seat.Ctx.IsRoomOrEquipment | Should -BeTrue
        $personCards = Get-RfcCaCards -Recs $person.Run.Recs
        $personCards.Count | Should -Be 1
        $personCards[0].Confidence | Should -BeExactly 'High' -Because 'the mailbox type was read and says person: the Rooms licence is the device''s, so the account has the gap'
        $personCards[0].ComplianceCost | Should -Be $script:rfcP1Annual
        (Get-RfcCaCards -Recs $room.Run.Recs).Count | Should -Be 0 -Because 'the room device is covered by its Rooms licence'
        $personRoomCards = Get-RfcCards -Recs $person.Run.Recs -Tags @('ROOM_EQUIPMENT')
        $roomRoomCards = Get-RfcCards -Recs $room.Run.Recs -Tags @('ROOM_EQUIPMENT')
        $personRoomCards.Count | Should -Be 0 -Because 'a person gets no room card'
        $roomRoomCards.Count | Should -Be 1 -Because 'the room device gets its own room card'
        $person.Run.Row.'Assessment Category' | Should -Not -BeExactly $room.Run.Row.'Assessment Category'
    }

    # ---- A SHARED MAILBOX AND A GUEST: neither is a room device, so both read like a person ----------------------------------------------------------------------------
    It 'a shared mailbox holding Rooms Pro with a policy in scope is no room device: the gap card of the same mailbox without the Rooms licence appears beside the shared-mailbox card, plus the Rooms sentence' {
        $twin = Get-RfcRun -Key 'shared-plan1' -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD') -Mailbox SharedMailbox }
        $shared = Get-RfcRun -Key 'shared-pro' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Mailbox SharedMailbox }
        $shared.Seat.Ctx.IsSharedMailbox | Should -BeTrue
        $shared.Seat.Ctx.IsRoomOrEquipment | Should -BeFalse
        $null = Assert-RfcRoomsGapCard -Run $shared.Run -TwinRun $twin.Run -Tag 'CA_COMPLIANCE' -RoomsNames 'Microsoft Teams Rooms Pro' -Cost $script:rfcP1Annual -Where 'shared mailbox + Rooms Pro'
        $sharedCards = Get-RfcCards -Recs $shared.Run.Recs -Tags @('SHARED_MAILBOX')
        $sharedCards.Count | Should -Be 1 -Because 'scenario 020''s card stands as before'
        $sharedCards[0].Savings | Should -BeOfType ([decimal])
        $sharedCards[0].Savings | Should -BeGreaterThan ([decimal]0)
        $shared.Run.Row.$($script:rfcComplianceColumn) | Should -BeOfType ([decimal])
        $shared.Run.Row.$($script:rfcComplianceColumn) | Should -Be $script:rfcP1Annual -Because 'the row books the gap as the twin''s row does'
        $shared.Run.Row.'Assessment Category' | Should -BeExactly $twin.Run.Row.'Assessment Category' -Because 'the shared-mailbox card keeps the primary slot, as on the twin'
    }

    It 'a guest holding Rooms Pro with a policy in scope is no room device: the gap card of the same guest without the Rooms licence appears beside the guest review, plus the Rooms sentence; with the tenant''s guests covered by the ratio rule neither state fires (control)' {
        $twin = Get-RfcRun -Key 'guest-plan1' -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD') -Guest }
        $guest = Get-RfcRun -Key 'guest-pro' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Guest }
        $guest.Seat.Ctx.IsGuest | Should -BeTrue
        $null = Assert-RfcRoomsGapCard -Run $guest.Run -TwinRun $twin.Run -Tag 'CA_COMPLIANCE' -RoomsNames 'Microsoft Teams Rooms Pro' -Cost $script:rfcP1Annual -Where 'guest + Rooms Pro'
        (Get-RfcCards -Recs $guest.Run.Recs -Tags @('GUEST_REVIEW')).Count | Should -Be 1 -Because 'scenario 125''s card stands as before'
        # The gap card (Priority 110) takes the primary slot from the guest card (Priority 125), exactly as the same guest's ordinary gap does: the row's category is the gap's and its tier 3; the guest card's money stays in the row's savings.
        $guestCard = (Get-RfcCards -Recs $guest.Run.Recs -Tags @('GUEST_REVIEW'))[0]
        $guestCard.Savings | Should -BeOfType ([decimal])
        $guestCard.Savings | Should -BeGreaterThan ([decimal]0) -Because 'non-vacuity: a card that books money is beside the gap card'
        $guest.Run.Row.'Assessment Category' | Should -BeExactly 'Compliance Gap' -Because 'the gap card, at Priority 110, outranks the guest card (125), as the twin''s does'
        $guest.Run.Row.'Assessment Category' | Should -BeExactly $twin.Run.Row.'Assessment Category'
        "$($guest.Run.Row.'Assessment Tier')" | Should -BeExactly '3' -Because 'the row follows the tier of the card that wins the slot'
        $guest.Run.Row.$($script:rfcMoneyColumn) | Should -BeOfType ([decimal])
        $guest.Run.Row.$($script:rfcMoneyColumn) | Should -BeGreaterThan ([decimal]0) -Because 'the guest card''s money is still in the row (the executive summary files it under the tier of the winning card)'
        $guest.Run.Row.$($script:rfcComplianceColumn) | Should -Be $script:rfcP1Annual
        $covered = Get-RfcRun -Key 'guest-pro-covered' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Guest -B2bCovered $true }
        (Get-RfcCaCards -Recs $covered.Run.Recs).Count | Should -Be 0 -Because 'the ratio rule (B2bGuestsCovered) still removes the Conditional Access question for a guest'
        $coveredTwin = Get-RfcRun -Key 'guest-plan1-covered' -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD') -Guest -B2bCovered $true }
        (Get-RfcCaCards -Recs $coveredTwin.Run.Recs).Count | Should -Be 0
    }

    # ---- THE OTHER TERMS OF THE GAP ARE UNCHANGED -----------------------------------------------------------------------------------------------------------------------
    It 'no policy in scope, no card: Rooms Pro + Plan 1 with an empty Conditional Access scope has neither a gap nor a review (the negative that makes the cases above meaningful)' {
        $r = Get-RfcRun -Key 'no-scope-pro' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -CaPolicies '' }
        (Get-RfcCaCards -Recs $r.Run.Recs).Count | Should -Be 0 -Because (Get-RfcTexts $r.Run.Recs)
        $twin = Get-RfcRun -Key 'no-scope-plan1' -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD') -CaPolicies '' }
        (Get-RfcCaCards -Recs $twin.Run.Recs).Count | Should -Be 0
    }

    It 'a Conditional Access policy AND a Defender for Office 365 policy, the mailbox type read: the COMBINED card is the twin''s -- each leg priced once, the Entra ID P1 and the Defender for Office 365 Plan 1 annual figures -- plus the Rooms sentence' {
        $combined = Get-RfcRun -Key 'combined-pro' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Mdo 'Safe Links' }
        $twin = Get-RfcRun -Key 'combined-plan1' -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD') -Mdo 'Safe Links' }
        $legs = [math]::Round($script:rfcP1Annual + $script:rfcMdoAnnual, 2)
        $twinCards = Get-RfcCaCards -Recs $twin.Run.Recs
        $twinCards.Count | Should -Be 1 -Because (Get-RfcTexts $twin.Run.Recs)
        $twinCards[0].Tag | Should -BeExactly 'CA_MDO_COMBINED' -Because 'non-vacuity: the twin''s gap is the combined one'
        $twinCards[0].ComplianceCost | Should -Be $legs -Because 'the combined figure is the P1 and the MDO annual figures, each once'
        $card = Assert-RfcRoomsGapCard -Run $combined.Run -TwinRun $twin.Run -Tag 'CA_MDO_COMBINED' -RoomsNames 'Microsoft Teams Rooms Pro' -Cost $legs -Where 'Rooms Pro + Plan 1 + Defender scope'
        $card.ComplianceCost | Should -Not -Be ([math]::Round(2 * $script:rfcP1Annual + $script:rfcMdoAnnual, 2)) -Because 'the Entra ID P1 leg is counted once, not once for the account and once for the Rooms licence'
        $card.Text | Should -Match '^User is targeted by 1 Conditional Access policy and 1 Defender for Office 365 policy \(policy types: Safe Links\) but has no Entra ID P1 or MDO P1 entitlement\. CA policy 1 of 1: "Test CA Policy"\. ' -Because 'the headline and the policy names are the combined gap card''s'
        $card.Text | Should -Match ('Entra ID P1 \(' + [regex]::Escape((Format-RfcEuro $script:rfcP1Monthly)) + '/mo\) and MDO P1 \(' + [regex]::Escape((Format-RfcEuro $script:rfcMdoMonthly)) + '/mo\) are required -- combined compliance cost: ' + [regex]::Escape((Format-RfcEuro $legs)) + '/yr\. ')
        $card.Text | Should -Match 'Review whether assigning the required licenses or excluding this user from policy scope is the appropriate action\.$'
        Assert-RfcRow -Run $combined.Run -Savings 0 -Compliance $legs -Where 'combined gap card'
    }

    It 'a Conditional Access policy AND a Defender for Office 365 policy, the audit cannot tell a room device from the account (a run without Exchange): the COMBINED Review card keeps the Defender price and withholds the Entra ID P1 one (the state-2 combined figure less the P1 annual figure)' {
        $combined = Get-RfcRun -Key 'combined-pro-noexo' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Mdo 'Safe Links' -NoExchange }
        $twin = Get-RfcRun -Key 'combined-plan1' -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD') -Mdo 'Safe Links' }
        $twinCards = Get-RfcCaCards -Recs $twin.Run.Recs
        $twinCards.Count | Should -Be 1 -Because (Get-RfcTexts $twin.Run.Recs)
        $twinCards[0].Tag | Should -BeExactly 'CA_MDO_COMBINED' -Because 'non-vacuity: the twin''s gap is the combined one'
        $twinCards[0].ComplianceCost | Should -Be ([math]::Round($script:rfcP1Annual + $script:rfcMdoAnnual, 2)) -Because 'the state-2 combined figure is the P1 and the MDO annual figures'
        $card = Assert-RfcReviewCard -Run $combined.Run -Tag 'CA_MDO_COMBINED' -RoomsNames 'Microsoft Teams Rooms Pro' -Cost $script:rfcMdoAnnual -Where 'Rooms Pro + Plan 1 + Defender scope, no Exchange'
        ([math]::Round([decimal]$twinCards[0].ComplianceCost - $script:rfcP1Annual, 2)) | Should -Be ([decimal]$card.ComplianceCost) -Because 'the arithmetic is exact: the state-3 figure is the state-2 figure less the withheld P1 part'
        $card.Text | Should -Match '^User is targeted by 1 Conditional Access policy and 1 Defender for Office 365 policy \(policy types: Safe Links\) but has no MDO P1 entitlement\. CA policy 1 of 1: "Test CA Policy"\. ' -Because 'the Defender half and the policy names are stated as the combined card states them'
        $card.Text | Should -Match ('MDO P1 \(' + [regex]::Escape((Format-RfcEuro $script:rfcMdoMonthly)) + '/mo\) is required -- compliance cost: ' + [regex]::Escape((Format-RfcEuro $script:rfcMdoAnnual)) + '/yr\. ')
        $card.Text | Should -Match 'Review whether assigning MDO P1 or excluding this user from policy scope is the appropriate action\.$'
        Assert-RfcRow -Run $combined.Run -Savings 0 -Compliance $script:rfcMdoAnnual -Where 'combined Review card, no Exchange'
    }

    It 'a hand-built context whose account set holds a P1 that no held Teams Rooms licence carries gets no state-3 card: there is nothing to name, so no claim is made' {
        $seat = New-RfcSeat -Skus @('MEETING_ROOM', 'EXCHANGESTANDARD')
        $seat.Ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeFalse -Because 'non-vacuity: Rooms Standard carries no P1, so the set is made inconsistent below'
        [void]$seat.Ctx.EffectiveSkuSet.Add('AAD_PREMIUM')
        $run = Invoke-RfcAlone110 -Seat $seat
        (Get-RfcCaCards -Recs $run.Recs).Count | Should -Be 0 -Because (Get-RfcTexts $run.Recs)
    }

    It 'the same Teams Rooms licence held twice is named once' {
        $twin = Get-RfcRun -Key 'twin-plan1' -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD') }
        $r = Get-RfcRun -Key 'state3-twice' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') }
        @($r.Seat.Ctx.SkuList | Where-Object { $_ -eq 'Microsoft_Teams_Rooms_Pro' }).Count | Should -Be 2 -Because 'non-vacuity: the licence is held twice'
        $card = Assert-RfcRoomsGapCard -Run $r.Run -TwinRun $twin.Run -Tag 'CA_COMPLIANCE' -RoomsNames 'Microsoft Teams Rooms Pro' -Cost $script:rfcP1Annual -Where 'Rooms Pro held twice'
        ([regex]::Matches([string]$card.Text, 'Microsoft Teams Rooms Pro')).Count | Should -Be 1 -Because 'the licence is named once however many times it is held'
    }
    It 'a Defender for Office 365 policy alone is untouched (control): the MDO card of a Rooms seat equals the twin''s byte for byte' {
        $r = Get-RfcRun -Key 'mdo-only-pro' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -CaPolicies '' -Mdo 'Safe Links' }
        $twin = Get-RfcRun -Key 'mdo-only-plan1' -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD') -CaPolicies '' -Mdo 'Safe Links' }
        $cards = Get-RfcCards -Recs $r.Run.Recs -Tags @('MDO_COMPLIANCE')
        $cards.Count | Should -Be 1 -Because (Get-RfcTexts $r.Run.Recs)
        Assert-RfcSameCard -Card $cards[0] -Twin (Get-RfcCards -Recs $twin.Run.Recs -Tags @('MDO_COMPLIANCE'))[0] -Where 'MDO only'
        $cards[0].ComplianceCost | Should -Be $script:rfcMdoAnnual
        (Get-RfcCaCards -Recs $r.Run.Recs).Count | Should -Be 0
    }

    It 'the risk-policy and PIM predicates cannot be met by a Teams Rooms row and read as before: Rooms Pro + Plan 1 gets the same risk-based and PIM cards as the twin, and a risk policy keeps the P1 card out as it does for the twin (<Case>)' -ForEach @(
        @{ Case = 'a risk-based policy in scope'; Tags = @('RISK_CA_COMPLIANCE'); Risk = 'Test Risk Policy'; Pim = '' }
        @{ Case = 'a PIM role'; Tags = @('PIM_COMPLIANCE'); Risk = ''; Pim = 'Global Reader' }
    ) {
        $r = Get-RfcRun -Key "other-pro-$Case" -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Risk $Risk -Pim $Pim }
        $twin = Get-RfcRun -Key "other-plan1-$Case" -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD') -Risk $Risk -Pim $Pim }
        $twinCards = Get-RfcCards -Recs $twin.Run.Recs -Tags $Tags
        $twinCards.Count | Should -Be 1 -Because "non-vacuity: the twin gets the card -- $(Get-RfcTexts $twin.Run.Recs)"
        $cards = Get-RfcCards -Recs $r.Run.Recs -Tags $Tags
        $cards.Count | Should -Be 1 -Because (Get-RfcTexts $r.Run.Recs)
        Assert-RfcSameCard -Card $cards[0] -Twin $twinCards[0] -Where "Rooms Pro + Plan 1, $Case"
        $cards[0].ComplianceCost | Should -BeGreaterThan ([decimal]0) -Because 'the Entra ID P2 requirement is priced as for the twin'
        # the same Conditional Access cards as the twin: a risk policy makes P2 cover P1 (no card for either seat), a PIM role leaves the P1 question open (state 2 / state 3)
        if ($Tags -contains 'RISK_CA_COMPLIANCE') {
            (Get-RfcCaCards -Recs $r.Run.Recs).Count | Should -Be (Get-RfcCaCards -Recs $twin.Run.Recs).Count -Because 'the P2 recommendation covers P1 for both seats'
            (Get-RfcCaCards -Recs $r.Run.Recs).Count | Should -Be 0
        }
    }

    It 'the catalogue facts these readers rest on: no Teams Rooms row names Entra ID P2, Governance, the Suite, Defender for Office 365, Teams or a Windows entitlement; the row tokens are exactly the five known plans' {
        $roomsRows = @($script:rfcSku.SuiteIncludes.Keys | Where-Object { Test-SkuIsTeamsRoomsLicense -Sku $_ })
        $roomsRows.Count | Should -BeGreaterThan 2 -Because 'non-vacuity: Teams Rooms Pro, Standard and Premium have rows'
        $tokens = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($row in $roomsRows) { foreach ($token in @($script:rfcSku.SuiteIncludes[$row])) { [void]$tokens.Add([string]$token) } }
        foreach ($token in @('AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE', 'ENTRA_ID_GOVERNANCE_P2', 'ENTRA_SUITE', 'ATP_ENTERPRISE', 'THREAT_INTELLIGENCE', 'MDO_P1_FLW', 'MDO_P2_FLW', 'TEAMS1', 'WIN10_PRO_ENT_SUB', 'WIN10_VDA_E3', 'WIN10_VDA_E5')) {
            $tokens.Contains($token) | Should -BeFalse -Because "no Teams Rooms row names $token, so a reader of it needs no personal reading"
        }
        $tokens.SetEquals([string[]]@('MCOEV', 'MCOMEETADV', 'INTUNE_A', 'AAD_PREMIUM', 'MCOSTANDARD')) | Should -BeTrue -Because "a new plan in a Rooms row needs a look at every reader of it: $(@($tokens | Sort-Object) -join ', ')"
        # only Rooms Pro and the legacy Premium carry Entra ID P1; Standard carries none
        @($roomsRows | Where-Object { @($script:rfcSku.SuiteIncludes[$_]) -contains 'AAD_PREMIUM' } | Sort-Object) | Should -Be @('Microsoft_Teams_Rooms_Pro', 'MTR_PREM')
    }

    It 'a seat that another card flags for removal books no compliance cost on any card of state 3 and says so (BF-030, control for the later branches of 110): <Case>' -ForEach @(
        @{ Case = 'the gap card (mailbox type read)'; Mdo = ''; Tag = 'CA_COMPLIANCE'; NoExchange = $false; Confidence = 'High' }
        @{ Case = 'the combined gap card (mailbox type read)'; Mdo = 'Safe Links'; Tag = 'CA_MDO_COMBINED'; NoExchange = $false; Confidence = 'High' }
        @{ Case = 'the review card (no Exchange)'; Mdo = ''; Tag = 'CA_COMPLIANCE'; NoExchange = $true; Confidence = 'Review' }
        @{ Case = 'the combined review card (no Exchange)'; Mdo = 'Safe Links'; Tag = 'CA_MDO_COMBINED'; NoExchange = $true; Confidence = 'Review' }
    ) {
        $stub = @{
            Tag = 'DORMANT'; Category = 'Stub'; Tier = 1; Confidence = 'High'; Priority = 1; DependsOn = @()
            Evaluate = {
                param($ctx, $pr, $tenant)
                $rec = [Recommendation]::new()
                $rec.Tag = 'DORMANT'; $rec.Text = 'prior stub'; $rec.Savings = [decimal]100; $rec.Tier = 1; $rec.Confidence = 'High'
                return $rec
            }
        }
        $seat = New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Mdo $Mdo -NoExchange:$NoExchange
        $run = Invoke-RfcAlone110 -Seat $seat -Stubs @($stub)
        $cards = Get-RfcCaCards -Recs $run.Recs
        $cards.Count | Should -Be 1 -Because "$Case : $(Get-RfcTexts $run.Recs)"
        $cards[0].Tag | Should -BeExactly $Tag
        $cards[0].Confidence | Should -BeExactly $Confidence
        $cards[0].ComplianceCost | Should -BeOfType ([decimal])
        $cards[0].ComplianceCost | Should -Be ([decimal]0) -Because "$Case : a seat on its way out is not priced"
        $cards[0].Text | Should -Match 'This account is also flagged for license removal elsewhere in this assessment, so no compliance cost is booked here' -Because "$Case : the disclosure is appended"
        $cards[0].Text | Should -Match 'The only Entra ID P1 on the account comes with Teams Rooms licensing' -Because "$Case : and the Rooms sentence is kept"
    }
}

Describe 'C2 -- the state-3 cards through the real dashboard chain (node, the emitted page): whole bullets, the figure in prose and never a badge, the advice last' {
    BeforeAll {
        $script:rfcCards = @{}
        $script:rfcRenderCases = @{}
        # Top-level variables are discovery-phase only in Pester 5, so the run phase asks again.
        if ([bool](Get-Command node -ErrorAction SilentlyContinue)) {
            function script:Get-RfcJsBlock {
                param([string]$Html, [string]$Start, [string]$End)
                $from = $Html.IndexOf($Start, [StringComparison]::Ordinal)
                if ($from -lt 0) { throw "Rendered heatmap did not contain: $Start" }
                $to = $Html.IndexOf($End, $from, [StringComparison]::Ordinal)
                if ($to -lt $from) { throw "Rendered heatmap did not contain, after '$Start': $End" }
                return $Html.Substring($from, $to - $from)
            }
            # The cards under test: each is the CA card of a real seat, rendered with its own tag and the row's category.
            $seats = [ordered]@{
                'rfc-ca'           = (Get-RfcRun -Key 'state3-Microsoft_Teams_Rooms_Pro' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') })
                'rfc-combined'     = (Get-RfcRun -Key 'combined-pro' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Mdo 'Safe Links' })
                'rfc-two'          = (Get-RfcRun -Key 'state3-two' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'MTR_PREM', 'EXCHANGESTANDARD') })
                'rfc-ca-und'       = (Get-RfcRun -Key 'state3-noexo-Microsoft_Teams_Rooms_Pro' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -NoExchange })
                'rfc-combined-und' = (Get-RfcRun -Key 'combined-pro-noexo' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Mdo 'Safe Links' -NoExchange })
                'rfc-two-und'      = (Get-RfcRun -Key 'state3-two-noexo' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'MTR_PREM', 'EXCHANGESTANDARD') -NoExchange })
                'rfc-control'      = (Get-RfcRun -Key 'twin-plan1' -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD') })
            }
            $rows = [System.Collections.Generic.List[object]]::new()
            $jobs = [System.Collections.Generic.List[object]]::new()
            foreach ($name in $seats.Keys) {
                $run = $seats[$name].Run
                $card = (Get-RfcCaCards -Recs $run.Recs)[0]
                $row = $run.Row | Select-Object *
                $row.'User Principal Name' = "$name@contoso.com"
                $rows.Add($row)
                $script:rfcRenderCases[$name] = $card
                $jobs.Add([ordered]@{ name = $name; text = [string]$card.Text; tags = @([string]$card.Tag); category = [string]$run.Row.'Assessment Category' })
            }
            # the harness must be able to see a badge: a booked money sentence at the end of a body is lifted out as a chip
            $jobs.Add([ordered]@{ name = 'rfc-synthetic-badge'; text = "Some finding stands here. Estimated compliance cost: $($script:rfcEur)76.92/yr."; tags = @('CA_COMPLIANCE'); category = 'Compliance Gap' })
            $folder = Join-Path $TestDrive 'rfc-render'
            New-Item -ItemType Directory -Force -Path $folder | Out-Null
            $rows | Export-Csv -LiteralPath (Join-Path $folder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
            & "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -OutputFolder $folder *> $null
            $htmlPath = Get-ChildItem -LiteralPath $folder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1 -ExpandProperty FullName
            if (-not $htmlPath) { throw 'Heatmap emitted no HTML' }
            $html = Get-Content -Raw -LiteralPath $htmlPath
            $inputPath = Join-Path $folder 'cases.json'
            $outputPath = Join-Path $folder 'cards.json'
            [System.IO.File]::WriteAllText($inputPath, ($jobs | ConvertTo-Json -Depth 5 -AsArray), [System.Text.UTF8Encoding]::new($false))
            $js = @(
                Get-RfcJsBlock $html 'const TAG_DISPLAY_LABELS =' 'const TAG_ROUTE_MAP ='
                Get-RfcJsBlock $html 'const TAG_LABEL_STYLE_MAP =' 'function showTab('
                Get-RfcJsBlock $html 'function escHtml(s)' '// ---- Universal sortable'
                Get-RfcJsBlock $html 'function cleanBody(s)' 'function renderSubAlerts('
                Get-RfcJsBlock $html 'function extractAmount(body)' 'const REC_LABEL_COLORS'
                Get-RfcJsBlock $html 'function styleNotes(html)' '// TAG_DISPLAY_LABELS is declared'
                Get-RfcJsBlock $html 'function getTagLabelStyle(tag)' '// Render a segment body'
                Get-RfcJsBlock $html 'function formatRecBody(body)' 'function formatRec(raw, tags, category)'
                Get-RfcJsBlock $html 'function formatRec(raw, tags, category)' 'function renderDashboard('
                "const fs = require('fs');"
                "const jobs = JSON.parse(fs.readFileSync($($inputPath | ConvertTo-Json -Compress), 'utf8'));"
                'const out = {};'
                'for (const j of jobs) { out[j.name] = formatRec(j.text, j.tags, j.category); }'
                "fs.writeFileSync($($outputPath | ConvertTo-Json -Compress), JSON.stringify(out), 'utf8');"
            ) -join "`n"
            $scriptPath = Join-Path $folder 'render-cards.js'
            [System.IO.File]::WriteAllText($scriptPath, $js, [System.Text.UTF8Encoding]::new($false))
            $raw = (& node $scriptPath 2>&1 | Out-String)
            if ($LASTEXITCODE -ne 0) { throw "formatRec failed in node: $raw" }
            $rendered = [System.IO.File]::ReadAllText($outputPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            foreach ($card in $rendered.PSObject.Properties) { $script:rfcCards[$card.Name] = [string]$card.Value }
        }
        # Bullets of a rendered card, decoded; the chip text(s) the card carries.
        function script:Get-RfcBullets {
            param([string]$Card)
            return @([regex]::Matches($Card, '<li style="margin-bottom:4px;line-height:1.5">(?<text>.*?)</li>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
        }
        function script:Get-RfcChips {
            param([string]$Card)
            return @([regex]::Matches($Card, 'font-weight:600;padding:2px 8px;border-radius:3px">(?<text>[^<]*)</div>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
        }
    }

    It 'the harness runs: every case rendered, and a booked money sentence at the end DOES render as a badge (so "no badge" below can fail)' -Skip:(-not $script:rfcHasNode) {
        foreach ($name in @('rfc-ca', 'rfc-combined', 'rfc-two', 'rfc-ca-und', 'rfc-combined-und', 'rfc-two-und', 'rfc-control', 'rfc-synthetic-badge')) { $script:rfcCards[$name] | Should -Not -BeNullOrEmpty -Because "$name rendered" }
        @(Get-RfcChips $script:rfcCards['rfc-synthetic-badge']).Count | Should -Be 1 -Because 'extractAmount lifts a trailing "Estimated compliance cost: <amount>" into a chip'
    }

    It '<Case> (the gap card of an account known not to be a room device) renders whole bullets of at most 40 words, none opening on a pronoun, no euro badge, the Rooms sentence in one bullet between the policy name and the requirement, and the advice closing the card' -Skip:(-not $script:rfcHasNode) -ForEach @(
        @{ Case = 'rfc-ca'; RoomsNames = 'Microsoft Teams Rooms Pro'; Requirement = 'Conditional Access requires Entra ID P1 (*'; Advice = 'Review whether assigning Entra ID P1 or excluding this user from the CA policies is the appropriate action.' }
        @{ Case = 'rfc-combined'; RoomsNames = 'Microsoft Teams Rooms Pro'; Requirement = 'Entra ID P1 (*) and MDO P1 (*) are required*'; Advice = 'Review whether assigning the required licenses or excluding this user from policy scope is the appropriate action.' }
        @{ Case = 'rfc-two'; RoomsNames = 'Microsoft Teams Rooms Pro and Teams Rooms Premium'; Requirement = 'Conditional Access requires Entra ID P1 (*'; Advice = 'Review whether assigning Entra ID P1 or excluding this user from the CA policies is the appropriate action.' }
    ) {
        $bullets = Get-RfcBullets $script:rfcCards[$Case]
        $bullets.Count | Should -BeGreaterThan 3 -Because "$Case : the card renders as a bullet list"
        foreach ($bullet in $bullets) {
            $bullet | Should -MatchExactly '^[A-Z0-9]' -Because "$Case : a bullet opens on a capital: $bullet"
            $bullet | Should -Match '[.!?]$' -Because "$Case : a bullet is a whole sentence: $bullet"
            $bullet | Should -Not -Match '^(It|Its|They|Their|This|That|These|Those)\b' -Because "$Case : a pronoun subject must not become its own bullet: $bullet"
            @($bullet -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "$Case : rendered bullet over 40 words: $bullet"
        }
        @(Get-RfcChips $script:rfcCards[$Case]).Count | Should -Be 0 -Because "$Case : the figures stand mid-sentence, so none is lifted out as a booked badge"
        $roomsAt = @(0..($bullets.Count - 1) | Where-Object { $bullets[$_] -like "The only Entra ID P1 on the account comes with Teams Rooms licensing ($RoomsNames), which covers the room device and not this account." })
        $roomsAt.Count | Should -Be 1 -Because "$Case : the sentence naming the Rooms licence is one bullet"
        $nameAt = @(0..($bullets.Count - 1) | Where-Object { $bullets[$_] -like 'CA policy 1 of 1:*' })
        $nameAt.Count | Should -Be 1 -Because "$Case : the policy name keeps its own bullet"
        $requirementAt = @(0..($bullets.Count - 1) | Where-Object { $bullets[$_] -like $Requirement })
        $requirementAt.Count | Should -Be 1 -Because "$Case : the requirement is one bullet"
        $nameAt[0] | Should -BeLessThan $roomsAt[0] -Because "$Case : the Rooms sentence follows the policy name"
        $roomsAt[0] | Should -BeLessThan $requirementAt[0] -Because "$Case : and precedes the requirement"
        $bullets[-1] | Should -BeExactly $Advice -Because "$Case : the advice closes the card"
    }

    It '<Case> (the Review card of an account the audit cannot tell from a room device) renders whole bullets of at most 40 words, none opening on a pronoun, no euro badge, the withheld figure inside one bullet of prose, and the advice closing the card' -Skip:(-not $script:rfcHasNode) -ForEach @(
        @{ Case = 'rfc-ca-und'; Advice = @('Consider confirming whether a person uses this account, if so, a user license with Entra ID P1') }
        @{ Case = 'rfc-combined-und'; Advice = @('Consider confirming whether a person uses this account, if so, a user license with Entra ID P1', 'Review whether assigning MDO P1 or excluding this user from policy scope is the appropriate action.') }
        @{ Case = 'rfc-two-und'; Advice = @('Consider confirming whether a person uses this account, if so, a user license with Entra ID P1') }
    ) {
        $bullets = Get-RfcBullets $script:rfcCards[$Case]
        $bullets.Count | Should -BeGreaterThan 2 -Because "$Case : the card renders as a bullet list"
        foreach ($bullet in $bullets) {
            $bullet | Should -MatchExactly '^[A-Z0-9]' -Because "$Case : a bullet opens on a capital: $bullet"
            $bullet | Should -Match '[.!?]$' -Because "$Case : a bullet is a whole sentence: $bullet"
            $bullet | Should -Not -Match '^(It|Its|They|Their|This|That|These|Those)\b' -Because "$Case : a pronoun subject must not become its own bullet: $bullet"
            @($bullet -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "$Case : rendered bullet over 40 words: $bullet"
        }
        @(Get-RfcChips $script:rfcCards[$Case]).Count | Should -Be 0 -Because "$Case : no figure is lifted out of the review card as a booked badge"
        @($bullets | Where-Object { $_ -match [regex]::Escape((Format-RfcEuro $script:rfcP1Annual)) }).Count | Should -Be 1 -Because "$Case : the P1 annual figure stands in exactly one bullet"
        # the advisory sentences are the LAST bullets, in order
        $tail = @($bullets | Select-Object -Last $Advice.Count)
        for ($index = 0; $index -lt $Advice.Count; $index++) { $tail[$index] | Should -BeLike "$($Advice[$index])*" -Because "$Case : advisory bullet $($index + 1) of $($Advice.Count) closes the card" }
        # a policy-name bullet of the card is its own sentence
        @($bullets | Where-Object { $_ -like 'CA policy 1 of 1:*' }).Count | Should -Be 1 -Because "$Case : the policy name keeps its own bullet"
    }

    It 'the state-2 control renders as before: whole bullets and no badge either (its figure is mid-sentence), so the review card changes the wording and not the shape' -Skip:(-not $script:rfcHasNode) {
        $bullets = Get-RfcBullets $script:rfcCards['rfc-control']
        $bullets.Count | Should -BeGreaterThan 2
        @(Get-RfcChips $script:rfcCards['rfc-control']).Count | Should -Be 0
        @($bullets | Where-Object { $_ -match 'Conditional Access requires Entra ID P1' }).Count | Should -Be 1 -Because 'the state-2 requirement bullet'
        $bullets[-1] | Should -BeLike 'Review whether assigning Entra ID P1*'
    }
}

Describe 'C3 -- TargetLicense: a Teams Rooms licence is never the co-held provider of a plan' {
    It 'Test-CoHeldProvider reads <Rooms> as a provider of none of Entra ID P1, Entra ID P2, Intune, Teams Phone, Defender for Office 365 or the Purview Suite' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro' }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing' }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro_FAC' }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro_GCC' }
        @{ Rooms = 'Microsoft_Teams_Rooms_Basic' }
        @{ Rooms = 'Microsoft_Teams_Rooms_Basic_without_Audio_Conferencing' }
        @{ Rooms = 'Microsoft_Teams_Rooms_Basic_FAC' }
        @{ Rooms = 'MEETING_ROOM' }
        @{ Rooms = 'MEETING_ROOM_NOAUDIOCONF' }
        @{ Rooms = 'MEETING_ROOM_GOV' }
        @{ Rooms = 'MEETING_ROOM_GOV_NOAUDIOCONF' }
        @{ Rooms = 'MTR_PREM' }
    ) {
        $module = Get-Module TargetLicense
        foreach ($plan in @('AAD_PREMIUM', 'AAD_PREMIUM_P2', 'INTUNE_A', 'MCOEV', 'ATP_ENTERPRISE', 'INFORMATION_PROTECTION_COMPLIANCE')) {
            $answer = & $module { param($held, $planArg, $sku) Test-CoHeldProvider -HeldOthers $held -Plan $planArg -SkuData $sku } @($Rooms) $plan $script:rfcSku
            $answer | Should -BeOfType ([bool])
            $answer | Should -BeFalse -Because "$Rooms is a device licence: it does not keep a person's $plan beside the base being replaced"
        }
    }

    It 'the rows are really what the old reading counted: Rooms Pro and Premium name P1 and Intune, Standard names Intune (non-vacuity of the cases above)' {
        foreach ($case in @(@('Microsoft_Teams_Rooms_Pro', 'AAD_PREMIUM'), @('Microsoft_Teams_Rooms_Pro', 'INTUNE_A'), @('MTR_PREM', 'AAD_PREMIUM'), @('MTR_PREM', 'INTUNE_A'), @('MEETING_ROOM', 'INTUNE_A'), @('MEETING_ROOM', 'MCOEV'))) {
            @($script:rfcSku.SuiteIncludes[$case[0]]) | Should -Contain $case[1] -Because "the $($case[0]) row names $($case[1])"
        }
    }

    It 'a genuine user licence still counts, before or after a Rooms licence in the list (control): EMS, a standalone Entra ID P1 and the Purview coverage alias' {
        $module = Get-Module TargetLicense
        foreach ($case in @(
                @{ Held = @('EMS'); Plan = 'AAD_PREMIUM' }, @{ Held = @('EMS'); Plan = 'INTUNE_A' }
                @{ Held = @('Microsoft_Teams_Rooms_Pro', 'EMS'); Plan = 'AAD_PREMIUM' }, @{ Held = @('EMS', 'Microsoft_Teams_Rooms_Pro'); Plan = 'INTUNE_A' }
                @{ Held = @('AAD_PREMIUM'); Plan = 'AAD_PREMIUM' }, @{ Held = @('MTR_PREM', 'AAD_PREMIUM'); Plan = 'AAD_PREMIUM' }
                @{ Held = @('M365_PURVIEW_SUITE_BUSINESS'); Plan = 'INFORMATION_PROTECTION_COMPLIANCE' })) {
            $answer = & $module { param($held, $planArg, $sku) Test-CoHeldProvider -HeldOthers $held -Plan $planArg -SkuData $sku } ([string[]]$case.Held) $case.Plan $script:rfcSku
            $answer | Should -BeOfType ([bool])
            $answer | Should -BeTrue -Because "$($case.Held -join '+') still provides $($case.Plan)"
        }
    }

    It 'the compliance add-back of an E3 -> E1 move beside <Rooms> equals the twin''s: the Entra ID P1 add-on is priced, with the same part and no review (EMS beside it still removes it)' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro' }
        @{ Rooms = 'MEETING_ROOM' }
        @{ Rooms = 'MTR_PREM' }
    ) {
        $module = Get-Module TargetLicense
        $read = {
            param($licences, $sku)
            $row = [pscustomobject]@{ 'Assigned Licenses' = $licences; 'CA Policy Scope' = 'Test CA Policy'; 'MDO Policy Coverage' = ''; 'DLP User Scope' = ''; 'Missing Data Sources' = '' }
            Get-TargetComplianceAddon -UserRow $row -CurrentCanonical 'SPE_E3' -TargetCanonical 'STANDARDPACK' -SkuData $sku
        }
        $twin = & $module $read 'SPE_E3' $script:rfcSku
        $twin.MonthlyEUR | Should -BeOfType ([decimal])
        $twin.MonthlyEUR | Should -Be $script:rfcP1Monthly -Because 'non-vacuity: the twin''s add-back is the Entra ID P1 monthly price'
        $held = & $module $read "SPE_E3; $Rooms" $script:rfcSku
        $held.MonthlyEUR | Should -BeOfType ([decimal])
        $held.MonthlyEUR | Should -Be $twin.MonthlyEUR -Because "$Rooms keeps no personal P1 beside the E3 being replaced"
        (@($held.Parts) -join '|') | Should -BeExactly (@($twin.Parts) -join '|')
        $held.Review | Should -Be $twin.Review
        $held.Notes | Should -BeExactly $twin.Notes
        $genuine = & $module $read "SPE_E3; $Rooms; EMS" $script:rfcSku
        $genuine.MonthlyEUR | Should -Be ([decimal]0) -Because 'control: EMS is a user licence that stays, so nothing is added back'
    }

    It 'the INTUNE_ENTITLEMENT disclosure of an E3 -> E1 move is raised beside Rooms Pro as it is for the twin, and not beside EMS (control)' {
        $module = Get-Module TargetLicense
        $read = {
            param($licences, $sku)
            $row = [pscustomobject]@{ 'Assigned Licenses' = $licences; 'CA Policy Scope' = ''; 'MDO Policy Coverage' = ''; 'DLP User Scope' = ''; 'Missing Data Sources' = ''; 'Risk-based CA Policies' = '' }
            Get-TargetLicenseBlockers -UserRow $row -CandidateTier 'E1' -CurrentTier 'E3' -Family 'Enterprise' -CurrentBaseSku 'SPE_E3' -SkuData $sku
        }
        $twin = & $module $read 'SPE_E3' $script:rfcSku
        @($twin.Codes) | Should -Contain 'INTUNE_ENTITLEMENT' -Because 'non-vacuity: the twin carries the disclosure'
        foreach ($rooms in @('Microsoft_Teams_Rooms_Pro', 'MEETING_ROOM', 'MTR_PREM')) {
            $held = & $module $read "SPE_E3; $rooms" $script:rfcSku
            (@($held.Codes) -join ',') | Should -BeExactly (@($twin.Codes) -join ',') -Because "$rooms : the same codes as the twin"
            $held.Review | Should -BeTrue
            $held.Reason | Should -BeExactly $twin.Reason
        }
        $genuine = & $module $read 'SPE_E3; EMS' $script:rfcSku
        @($genuine.Codes) | Should -Not -Contain 'INTUNE_ENTITLEMENT' -Because 'control: EMS keeps the person''s Intune'
    }

    It 'TargetLicense reaches Test-SkuIsTeamsRoomsLicense from a clean session through its own Helpers guard and, on the real catalogue, reads Rooms Pro as no provider while EMS still is one (no new guard term is needed)' {
        $childPath = Join-Path $TestDrive 'rfc-clean-import.ps1'
        $modPath = (Resolve-Path "$PSScriptRoot\..\modules\TargetLicense.psm1").Path
        $body = @'
'PRE-HELPERS:' + [bool](Get-Module Helpers)
Import-Module '__MODPATH__' -DisableNameChecking -WarningAction SilentlyContinue
& (Get-Module TargetLicense) { 'RESOLVES:' + [bool](Get-Command Test-SkuIsTeamsRoomsLicense -ErrorAction SilentlyContinue) }
& (Get-Module TargetLicense) {
    $sku = Initialize-SkuData -ScriptRoot '__ROOT__' -WarningAction SilentlyContinue 6>$null
    'ROOMS-PRO-NOT-A-PROVIDER:' + (-not (Test-CoHeldProvider -HeldOthers @('Microsoft_Teams_Rooms_Pro') -Plan 'AAD_PREMIUM' -SkuData $sku))
    'EMS-IS-A-PROVIDER:' + (Test-CoHeldProvider -HeldOthers @('EMS') -Plan 'AAD_PREMIUM' -SkuData $sku)
}
'@
        [System.IO.File]::WriteAllText($childPath, $body.Replace('__MODPATH__', $modPath).Replace('__ROOT__', $script:rfcRoot), [System.Text.UTF8Encoding]::new($false))
        $out = Join-Path $TestDrive 'rfc-clean-import.out.txt'
        $process = Start-Process -FilePath 'pwsh' -ArgumentList @('-NoProfile', '-NonInteractive', '-File', $childPath) -RedirectStandardOutput $out -PassThru -WindowStyle Hidden
        if (-not $process.WaitForExit(180000)) { try { $process.Kill($true) } catch { }; throw 'the clean-session child did not finish in 180 seconds' }
        $probe = @(Get-Content -LiteralPath $out)
        $probe | Should -Contain 'PRE-HELPERS:False'
        $probe | Should -Contain 'RESOLVES:True'
        $probe | Should -Contain 'ROOMS-PRO-NOT-A-PROVIDER:True'
        $probe | Should -Contain 'EMS-IS-A-PROVIDER:True'
    }

    It 'Get-TeamsDependentAddonNote reads a co-held Teams Rooms licence as neither a Teams add-on nor a Teams base: the note is the same with and without it (traced, no change needed)' {
        # No Teams Rooms part number is in the phone, calling-plan or Teams Premium sets or starts a Teams-dependent family prefix, and no Rooms row names TEAMS1, so the function cannot read one.
        $roomsNames = @($script:rfcSku.SuiteIncludes.Keys | Where-Object { Test-SkuIsTeamsRoomsLicense -Sku $_ }) + @('Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing', 'MEETING_ROOM_GOV')
        foreach ($rooms in $roomsNames) {
            $script:rfcSku.TeamsPhoneSkus.Contains($rooms) | Should -BeFalse
            $script:rfcSku.CallingPlanSkus.Contains($rooms) | Should -BeFalse
            @($script:rfcSku.TeamsPremiumSkus) | Should -Not -Contain $rooms
            $rooms | Should -Not -BeLike 'MCOEV*'
            $rooms | Should -Not -BeLike 'MCOPSTN*'
            $rooms | Should -Not -BeLike 'MCOMEETADV*'
            @($script:rfcSku.SuiteIncludes[$rooms]) | Should -Not -Contain 'TEAMS1'
        }
        $notes = [System.Collections.Generic.List[string]]::new()
        foreach ($case in @(
                @{ List = @('SPE_E3'); Replaced = 'SPE_E3' }
                @{ List = @('STANDARDPACK', 'MCOEV'); Replaced = 'STANDARDPACK' }
                @{ List = @('STANDARDPACK', 'MCOEV', 'MCOMEETADV'); Replaced = 'STANDARDPACK' })) {
            $without = Get-TeamsDependentAddonNote -SkuList ([string[]]$case.List) -SkuData $script:rfcSku -ReplacedSku $case.Replaced
            foreach ($rooms in @('Microsoft_Teams_Rooms_Pro', 'MEETING_ROOM', 'MTR_PREM')) {
                $with = Get-TeamsDependentAddonNote -SkuList ([string[]]($case.List + $rooms)) -SkuData $script:rfcSku -ReplacedSku $case.Replaced
                $with | Should -BeExactly $without -Because "$($case.List -join '+') + $rooms (replacing $($case.Replaced)): a Rooms licence neither adds a dependent add-on nor keeps a Teams base alive"
            }
            $notes.Add($without)
        }
        @($notes | Where-Object { $_ }).Count | Should -Be 2 -Because 'non-vacuity: the two seats that hold a Teams-dependent add-on have a note, so equality is not two empty strings'
    }
}

Describe 'C3 -- the remediation plan: a Rooms licence beside Microsoft 365 E3 keeps the Entra ID P1 add-back, and the review row joins the plan without an amount' {
    It 'the plan''s licence model of E3 beside <Rooms> equals the twin''s field for field except the licence list: the P1 add-back is priced, the Intune disclosure raised' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro' }
        @{ Rooms = 'MTR_PREM' }
        @{ Rooms = 'MEETING_ROOM' }
    ) {
        $twin = Get-RfcRun -Key 'plan-twin' -Build { New-RfcSeat -Skus @('SPE_E3') -MailboxMb 2500 -WebApps }
        $held = Get-RfcRun -Key "plan-$Rooms" -Build { New-RfcSeat -Skus @('SPE_E3', $Rooms) -MailboxMb 2500 -WebApps }
        $twinRow = $twin.Run.Row | Select-Object *; $twinRow.'User Principal Name' = 'twin@contoso.com'
        $heldRow = $held.Run.Row | Select-Object *; $heldRow.'User Principal Name' = 'rooms@contoso.com'
        $twinPlan = Build-RemediationPlan -UserRows @($twinRow) -ActionData $script:rfcActions -SkuData $script:rfcSku
        $heldPlan = Build-RemediationPlan -UserRows @($heldRow) -ActionData $script:rfcActions -SkuData $script:rfcSku
        $a = @($twinPlan.TargetLicense.Users)[0]
        $b = @($heldPlan.TargetLicense.Users)[0]
        $a.Population | Should -BeExactly 'Assessed' -Because 'non-vacuity: the twin''s row is in the model''s population and has a target'
        $a.TargetTier | Should -BeExactly 'E1'
        $a.ComplianceAddOnMonthlyEUR | Should -BeOfType ([decimal])
        $a.ComplianceAddOnMonthlyEUR | Should -Be $script:rfcP1Monthly -Because 'non-vacuity: the twin''s add-back is the Entra ID P1 price'
        $b.ComplianceAddOnMonthlyEUR | Should -BeOfType ([decimal])
        $b.ComplianceAddOnMonthlyEUR | Should -Be $script:rfcP1Monthly -Because "$Rooms keeps no personal P1: the add-back stays"
        @($b.BlockCodes) | Should -Contain 'INTUNE_ENTITLEMENT' -Because 'the Intune disclosure is raised beside the Rooms licence too'
        $licenceFields = @('UPN', 'RetainedAddOns', 'TargetStack')
        foreach ($property in $a.PSObject.Properties) {
            if ($property.Name -in $licenceFields) { continue }
            (ConvertTo-Json -InputObject $b.($property.Name) -Depth 6 -Compress) | Should -BeExactly (ConvertTo-Json -InputObject $property.Value -Depth 6 -Compress) -Because "$Rooms : the model field $($property.Name) equals the twin's"
        }
        @($b.RetainedAddOns) | Should -Contain $Rooms -Because 'the licence list is the one thing that differs'
        @($b.TargetStack) | Should -Contain $Rooms
        @($a.RetainedAddOns).Count | Should -Be 0
        # the plan's totals and packages are the twin's: the Rooms licence moves nothing but the model's licence list
        $heldPlan.Totals.SavingsEUR | Should -Be $twinPlan.Totals.SavingsEUR
        (@($heldPlan.Phases | ForEach-Object { $_.Packages } | ForEach-Object { "$($_.Action)=$($_.SavingsEUR)" }) -join ';') | Should -BeExactly (@($twinPlan.Phases | ForEach-Object { $_.Packages } | ForEach-Object { "$($_.Action)=$($_.SavingsEUR)" }) -join ';')
    }

    It 'a genuine user licence beside the Rooms licence still removes the add-back (control): E3 + Rooms Pro + EMS has none' {
        $genuine = Get-RfcRun -Key 'plan-genuine' -Build { New-RfcSeat -Skus @('SPE_E3', 'Microsoft_Teams_Rooms_Pro', 'EMS') -MailboxMb 2500 -WebApps }
        $row = $genuine.Run.Row | Select-Object *; $row.'User Principal Name' = 'genuine@contoso.com'
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:rfcActions -SkuData $script:rfcSku
        $model = @($plan.TargetLicense.Users)[0]
        $model.ComplianceAddOnMonthlyEUR | Should -BeOfType ([decimal])
        $model.ComplianceAddOnMonthlyEUR | Should -Be ([decimal]0) -Because 'EMS keeps the person''s Entra ID P1 through the E3 -> E1 move'
    }

    It 'the gap row of an account whose mailbox type was read (Rooms Pro + Plan 1, a policy in scope) joins the compliance lane''s Conditional Access package with the P1 annual figure, as the twin''s row does; the package text is the shipped action''s, claiming no purchase (owner ruling 2026-11-22)' {
        $held = Get-RfcRun -Key 'state3-Microsoft_Teams_Rooms_Pro' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') }
        $twin = Get-RfcRun -Key 'twin-plan1' -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD') }
        $heldRow = $held.Run.Row | Select-Object *; $heldRow.'User Principal Name' = 'rooms@contoso.com'
        $twinRow = $twin.Run.Row | Select-Object *; $twinRow.'User Principal Name' = 'twin@contoso.com'
        $heldPlan = Build-RemediationPlan -UserRows @($heldRow) -ActionData $script:rfcActions -SkuData $script:rfcSku
        $twinPlan = Build-RemediationPlan -UserRows @($twinRow) -ActionData $script:rfcActions -SkuData $script:rfcSku
        $twinPackage = @($twinPlan.ComplianceLane | Where-Object { @($_.Tags) -contains 'CA_COMPLIANCE' })
        $twinPackage.Count | Should -Be 1 -Because 'non-vacuity: the twin''s gap joins the Conditional Access package'
        $twinPackage[0].ComplianceCostEUR | Should -Be $script:rfcP1Annual
        $heldPackage = @($heldPlan.ComplianceLane | Where-Object { @($_.Tags) -contains 'CA_COMPLIANCE' })
        $heldPackage.Count | Should -Be 1 -Because 'the gap row is placed in the same package, so the account is on the consultant''s list'
        @($heldPackage[0].Users | ForEach-Object { $_.UPN }) | Should -Be @('rooms@contoso.com')
        $heldPackage[0].Action | Should -BeExactly $twinPackage[0].Action
        $heldPackage[0].ComplianceCostEUR | Should -BeOfType ([decimal])
        $heldPackage[0].ComplianceCostEUR | Should -Be $script:rfcP1Annual -Because 'the P1 amount is the twin''s: the gap is the account''s own'
        $heldPlan.Totals.ComplianceCostEUR | Should -BeOfType ([decimal])
        $heldPlan.Totals.ComplianceCostEUR | Should -Be $script:rfcP1Annual -Because 'and it is in the plan''s totals'
        $heldPlan.Totals.ComplianceCostEUR | Should -Be $twinPlan.Totals.ComplianceCostEUR
        $heldPlan.Totals.SavingsEUR | Should -Be $twinPlan.Totals.SavingsEUR -Because 'the compliance cost is its own field: no saving moves'
        # the package carries the shipped action's text and no sentence about buying anything
        $heldPackage[0].Steps | Should -BeExactly $script:rfcActions.Actions['CA_COMPLIANCE'].Steps
        ($heldPackage[0].Steps + ' ' + (@($heldPackage[0].Prerequisites) -join ' ')) | Should -Not -Match '(?i)\b(buy|bought|purchase|purchased|order)\b' -Because 'no text of the package claims a purchase'
        @($heldPlan.Unplanned).Count | Should -Be 0 -Because 'nothing falls into the unplanned appendix'
    }

    It 'the Review row of an account the audit cannot tell from a room device (Rooms Pro + Plan 1, no Exchange) joins the same package with NO amount (control)' {
        $held = Get-RfcRun -Key 'state3-noexo-Microsoft_Teams_Rooms_Pro' -Build { New-RfcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -NoExchange }
        $twin = Get-RfcRun -Key 'twin-plan1' -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD') }
        $heldRow = $held.Run.Row | Select-Object *; $heldRow.'User Principal Name' = 'rooms@contoso.com'
        $twinRow = $twin.Run.Row | Select-Object *; $twinRow.'User Principal Name' = 'twin@contoso.com'
        $heldPlan = Build-RemediationPlan -UserRows @($heldRow) -ActionData $script:rfcActions -SkuData $script:rfcSku
        $twinPlan = Build-RemediationPlan -UserRows @($twinRow) -ActionData $script:rfcActions -SkuData $script:rfcSku
        $twinPackage = @($twinPlan.ComplianceLane | Where-Object { @($_.Tags) -contains 'CA_COMPLIANCE' })
        $twinPackage.Count | Should -Be 1 -Because 'non-vacuity: the twin''s gap joins the Conditional Access package'
        $heldPackage = @($heldPlan.ComplianceLane | Where-Object { @($_.Tags) -contains 'CA_COMPLIANCE' })
        $heldPackage.Count | Should -Be 1 -Because 'the review row is placed in the same package, so the account is on the consultant''s list'
        $heldPackage[0].Action | Should -BeExactly $twinPackage[0].Action
        $heldPackage[0].ComplianceCostEUR | Should -BeOfType ([decimal])
        $heldPackage[0].ComplianceCostEUR | Should -Be ([decimal]0) -Because 'the withheld P1 amount is in no compliance-lane investment'
        $heldPlan.Totals.ComplianceCostEUR | Should -BeOfType ([decimal])
        $heldPlan.Totals.ComplianceCostEUR | Should -Be ([decimal]0) -Because 'nor in the plan''s totals'
        @($heldPlan.Unplanned).Count | Should -Be 0 -Because 'nothing falls into the unplanned appendix'
    }

    It 'an unrelated valid action on the same account is preserved: E3 + Rooms Pro + a standalone Entra ID P1 still books 070''s duplicate through the user suite, and the plan''s package carries the twin''s amount' {
        # No web-only use here: 080 would move the E3, and the standalone P1 would stay with the new plan (register item 74).
        $twin = Get-RfcRun -Key 'dup-twin' -Build { New-RfcSeat -Skus @('SPE_E3', 'AAD_PREMIUM') -MailboxMb 2500 }
        $held = Get-RfcRun -Key 'dup-rooms' -Build { New-RfcSeat -Skus @('SPE_E3', 'AAD_PREMIUM', 'Microsoft_Teams_Rooms_Pro') -MailboxMb 2500 }
        $twinCard = Get-RfcCards -Recs $twin.Run.Recs -Tags @('DUPLICATE')
        $twinCard.Count | Should -Be 1 -Because "non-vacuity: the twin's duplicate -- $(Get-RfcTexts $twin.Run.Recs)"
        $heldCard = Get-RfcCards -Recs $held.Run.Recs -Tags @('DUPLICATE')
        $heldCard.Count | Should -Be 1 -Because "the Rooms licence does not hide the duplicate -- $(Get-RfcTexts $held.Run.Recs)"
        $heldCard[0].Savings | Should -BeOfType ([decimal])
        $heldCard[0].Savings | Should -Be $script:rfcP1Annual
        Assert-RfcSameCard -Card $heldCard[0] -Twin $twinCard[0] -Where 'E3 + standalone P1 + Rooms Pro'
        $heldRow = $held.Run.Row | Select-Object *; $heldRow.'User Principal Name' = 'rooms@contoso.com'
        $twinRow = $twin.Run.Row | Select-Object *; $twinRow.'User Principal Name' = 'twin@contoso.com'
        $heldPlan = Build-RemediationPlan -UserRows @($heldRow) -ActionData $script:rfcActions -SkuData $script:rfcSku
        $twinPlan = Build-RemediationPlan -UserRows @($twinRow) -ActionData $script:rfcActions -SkuData $script:rfcSku
        $heldPackage = @($heldPlan.Phases | ForEach-Object { $_.Packages } | Where-Object { @($_.Tags) -contains 'DUPLICATE' })
        $twinPackage = @($twinPlan.Phases | ForEach-Object { $_.Packages } | Where-Object { @($_.Tags) -contains 'DUPLICATE' })
        $twinPackage.Count | Should -Be 1 -Because 'non-vacuity: the twin''s duplicate is a package'
        $heldPackage.Count | Should -Be 1 -Because 'the duplicate is a package for the Rooms account too'
        $heldPackage[0].SavingsEUR | Should -BeOfType ([decimal])
        $heldPackage[0].SavingsEUR | Should -BeGreaterThan ([decimal]0)
        $heldPackage[0].SavingsEUR | Should -Be $twinPackage[0].SavingsEUR -Because 'the package carries the same amount as the twin''s'
    }
}

Describe 'C4 -- scenario 150 (the Cloud PC prerequisites) and scenario 050 (the Conditional Access note) read the same personal set: a Rooms seat reads like its twin, and no figure moves' {
    It '150: the prerequisites of a Cloud PC beside <Rooms> are the twin''s -- Microsoft Intune, Entra ID P1 and Windows are all named as missing, on a card equal to the twin''s byte for byte' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro' }
        @{ Rooms = 'MEETING_ROOM' }
        @{ Rooms = 'MTR_PREM' }
    ) {
        $twin = Get-RfcRun -Key 'c150-twin' -Build { New-RfcSeat -Skus @('CPC_E_2C8GB128GB', 'EXCHANGESTANDARD') -CloudPcLoaded }
        $held = Get-RfcRun -Key "c150-$Rooms" -Build { New-RfcSeat -Skus @('CPC_E_2C8GB128GB', 'EXCHANGESTANDARD', $Rooms) -CloudPcLoaded }
        $twinCards = Get-RfcCards -Recs $twin.Run.Recs -Tags @('CPC_PREREQUISITE')
        $twinCards.Count | Should -Be 1 -Because (Get-RfcTexts $twin.Run.Recs)
        $twinCards[0].Text | Should -Match 'requires Microsoft Intune, Entra ID P1, Windows 10/11 Enterprise as prerequisite license\(s\)' -Because 'non-vacuity: the twin lacks all three'
        $cards = Get-RfcCards -Recs $held.Run.Recs -Tags @('CPC_PREREQUISITE')
        $cards.Count | Should -Be 1 -Because (Get-RfcTexts $held.Run.Recs)
        $cards[0].Text | Should -Match 'requires Microsoft Intune, Entra ID P1, Windows 10/11 Enterprise as prerequisite license\(s\)' -Because "$Rooms is a device licence: the person's Cloud PC still lacks Intune and Entra ID P1"
        Assert-RfcSameCard -Card $cards[0] -Twin $twinCards[0] -Where "Cloud PC + Plan 1 + $Rooms"
        $cards[0].Savings | Should -Be ([decimal]0)
        $cards[0].ComplianceCost | Should -Be ([decimal]0)
        $cards[0].Tier | Should -Be 3
        $cards[0].Confidence | Should -BeExactly 'High'
    }

    It '150 (control): a genuine user licence and a Windows entitlement still count -- EMS leaves only Windows missing, with or without a Rooms licence beside it; a VDA licence leaves Intune and P1 missing; a room device keeps the device reading' {
        $ems = Get-RfcRun -Key 'c150-ems' -Build { New-RfcSeat -Skus @('CPC_E_2C8GB128GB', 'EXCHANGESTANDARD', 'EMS') -CloudPcLoaded }
        $emsRooms = Get-RfcRun -Key 'c150-ems-rooms' -Build { New-RfcSeat -Skus @('CPC_E_2C8GB128GB', 'EXCHANGESTANDARD', 'EMS', 'Microsoft_Teams_Rooms_Pro') -CloudPcLoaded }
        $emsCard = (Get-RfcCards -Recs $ems.Run.Recs -Tags @('CPC_PREREQUISITE'))[0]
        $emsCard.Text | Should -Match 'requires Windows 10/11 Enterprise as prerequisite license\(s\)' -Because 'EMS carries Intune and Entra ID P1'
        $emsRoomsCard = (Get-RfcCards -Recs $emsRooms.Run.Recs -Tags @('CPC_PREREQUISITE'))[0]
        Assert-RfcSameCard -Card $emsRoomsCard -Twin $emsCard -Where 'Cloud PC + EMS + Rooms Pro'
        $vda = Get-RfcRun -Key 'c150-vda' -Build { New-RfcSeat -Skus @('CPC_E_2C8GB128GB', 'EXCHANGESTANDARD', 'WIN10_VDA_E3') -CloudPcLoaded }
        $vdaRooms = Get-RfcRun -Key 'c150-vda-rooms' -Build { New-RfcSeat -Skus @('CPC_E_2C8GB128GB', 'EXCHANGESTANDARD', 'WIN10_VDA_E3', 'Microsoft_Teams_Rooms_Pro') -CloudPcLoaded }
        $vdaCard = (Get-RfcCards -Recs $vda.Run.Recs -Tags @('CPC_PREREQUISITE'))[0]
        $vdaCard.Text | Should -Match 'requires Microsoft Intune, Entra ID P1 as prerequisite license\(s\)'
        Assert-RfcSameCard -Card (Get-RfcCards -Recs $vdaRooms.Run.Recs -Tags @('CPC_PREREQUISITE'))[0] -Twin $vdaCard -Where 'Cloud PC + VDA + Rooms Pro'
        $room = Get-RfcRun -Key 'c150-room' -Build { New-RfcSeat -Skus @('CPC_E_2C8GB128GB', 'EXCHANGESTANDARD', 'Microsoft_Teams_Rooms_Pro') -Mailbox RoomMailbox -CloudPcLoaded }
        $room.Seat.Ctx.IsRoomOrEquipment | Should -BeTrue
        (Get-RfcCards -Recs $room.Run.Recs -Tags @('CPC_PREREQUISITE'))[0].Text | Should -Match 'requires Windows 10/11 Enterprise as prerequisite license\(s\)' -Because 'for a room device the Rooms licence''s Intune and P1 stay valid'
    }

    It '050: a quiet account beside <Rooms> reads like its twin -- the card carries no warning that removing the licence would lose Conditional Access coverage the person holds; the figures are the twin''s' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro' }
        @{ Rooms = 'MTR_PREM' }
    ) {
        $twin = Get-RfcRun -Key 'c050-twin' -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD') -Quiet -SignInDaysAgo 45 }
        $held = Get-RfcRun -Key "c050-$Rooms" -Build { New-RfcSeat -Skus @('EXCHANGESTANDARD', $Rooms) -Quiet -SignInDaysAgo 45 }
        $twinCard = (Get-RfcCards -Recs $twin.Run.Recs -Tags @('NO_ACTIVITY'))
        $twinCard.Count | Should -Be 1 -Because (Get-RfcTexts $twin.Run.Recs)
        $card = (Get-RfcCards -Recs $held.Run.Recs -Tags @('NO_ACTIVITY'))
        $card.Count | Should -Be 1 -Because (Get-RfcTexts $held.Run.Recs)
        $note = 'Conditional Access \(current license provides Entra ID P1\)'
        $twinCard[0].Text | Should -Not -Match $note
        $card[0].Text | Should -Not -Match $note -Because "$Rooms is a device licence: the person holds no Conditional Access coverage that removal would lose"
        $held.Seat.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because 'non-vacuity: a policy is in scope, so the missing note is the P1 reading''s doing'
        $name = Resolve-SkuFriendlyName $Rooms
        $card[0].Text.Replace("; $name", '') | Should -BeExactly $twinCard[0].Text -Because 'the text differs from the twin''s by the licence list alone'
        $card[0].Tier | Should -Be $twinCard[0].Tier
        $card[0].Confidence | Should -BeExactly $twinCard[0].Confidence
        $card[0].Savings | Should -BeOfType ([decimal])
        $card[0].Savings | Should -Be ([decimal]$twinCard[0].Savings)
        $card[0].ComplianceCost | Should -Be ([decimal]$twinCard[0].ComplianceCost)
    }

    It '050 (control): a genuine user licence that provides Entra ID P1 keeps the warning, with or without a Rooms licence beside it' -ForEach @(
        @{ Skus = @('EXCHANGESTANDARD', 'AAD_PREMIUM') }
        @{ Skus = @('EXCHANGESTANDARD', 'EMS') }
        @{ Skus = @('EXCHANGESTANDARD', 'EMS', 'Microsoft_Teams_Rooms_Pro') }
    ) {
        $r = Get-RfcRun -Key "c050-genuine-$($Skus -join '+')" -Build { New-RfcSeat -Skus $Skus -Quiet -SignInDaysAgo 45 }
        $cards = Get-RfcCards -Recs $r.Run.Recs -Tags @('NO_ACTIVITY')
        $cards.Count | Should -Be 1 -Because (Get-RfcTexts $r.Run.Recs)
        $cards[0].Text | Should -Match 'Note: removing this license would remove Conditional Access \(current license provides Entra ID P1\) coverage\. Exclude the user from these policies first, or retain the license\.' -Because "$($Skus -join '+') : a user licence holds the P1 the note speaks of"
    }

    It '050 (control): Microsoft 365 E3 supplies the P1 itself, so beside Rooms Pro the flat-removal card reads exactly as the twin''s and books the twin''s figure plus the Rooms licence''s own annual price' {
        $twin = Get-RfcRun -Key 'c050-e3-twin' -Build { New-RfcSeat -Skus @('SPE_E3') -Quiet -SignInDaysAgo 45 }
        $held = Get-RfcRun -Key 'c050-e3-rooms' -Build { New-RfcSeat -Skus @('SPE_E3', 'Microsoft_Teams_Rooms_Pro') -Quiet -SignInDaysAgo 45 }
        $twinCard = Get-RfcCards -Recs $twin.Run.Recs -Tags @('NO_ACTIVITY')
        $card = Get-RfcCards -Recs $held.Run.Recs -Tags @('NO_ACTIVITY')
        $twinCard.Count | Should -Be 1 -Because (Get-RfcTexts $twin.Run.Recs)
        $card.Count | Should -Be 1 -Because (Get-RfcTexts $held.Run.Recs)
        $card[0].Text | Should -BeExactly $twinCard[0].Text -Because 'E3 provides Entra ID P1 for the person: the warning and everything else read as the twin''s'
        $card[0].Text | Should -Match 'Conditional Access \(current license provides Entra ID P1\)'
        $roomsAnnual = [math]::Round([decimal](Get-SkuMonthlyPrice 'Microsoft_Teams_Rooms_Pro') * 12, 2)
        $card[0].Savings | Should -BeOfType ([decimal])
        $card[0].Savings | Should -Be ([decimal]($twinCard[0].Savings + $roomsAnnual)) -Because 'the whole paid stack is the figure, as before this change: the extra licence''s price and nothing else'
        $card[0].Tier | Should -Be $twinCard[0].Tier
        $card[0].Confidence | Should -BeExactly $twinCard[0].Confidence
    }
}
