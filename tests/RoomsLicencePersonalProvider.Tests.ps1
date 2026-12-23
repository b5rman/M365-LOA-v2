using module ..\modules\Classes.psm1

# A Teams Rooms licence is not the licence that keeps a PERSON's Intune app protection or Entra ID P1 once a suite is removed -- owner ruling 2026-11-21.
#
# THE RULING. On a person's mailbox, a Teams Rooms licence alone is insufficient evidence that personal Intune app protection or Entra ID P1 survives the removal
# of Microsoft 365 E3 or E5. Teams Rooms Pro can cover the room DEVICE; its presence on the same account does not establish coverage for the person. A Teams
# Rooms licence is a device licence: the catalogue rows of Teams Rooms Pro and Premium name Intune, Entra ID P1, Teams Phone and Audio Conferencing (Standard's row
# names Teams Phone, Audio Conferencing and Intune and no Entra ID P1; nine of the twelve spellings have no row), and those plans belong to the room. The same
# holds for a SHARED MAILBOX, which is no room device either (owner ruling 2026-11-21, the last Describe): scenario 025 keeps netting the Entra ID P1 replacement.
#
# THE CLOSED CLASS. Every reader of "does a licence that STAYS on the account still supply this to the USER": Helpers' Test-ComplianceTokenSurvives (and through
# it Get-IntuneAppProtectionLeg and scenarios 025, 080, 190, 255, 256 and 260) and Get-CpcPrereqSurvivors. Both skip a Teams Rooms licence (one set,
# Test-SkuIsTeamsRoomsLicense, which scenario 070 asks too). The room device keeps its reading: Get-SkuTokenSupply and Test-SkuCarriesArchiveAddOnBase (scenario
# 160's per-licence oracle) pass -IncludeDeviceLicenses and answer exactly as before.
#
# WHAT THIS FILE HOLDS. (1) The predicate. (2) The two readers, unit by unit, with the room oracle beside them (the survivor reader's per-licence path included). (3) The
# whole scenario set on a PERSON's seat, built the way the seat sweep builds it (the grid's own Base seat and trait property bags, the app-protection evidence converted by the
# sweep worker's own converter from the grid's own plain data), run through the real Build-UserContext, the real scenario set in its real order and the real Build-UserRow:
# every Rooms seat must read exactly like its twin without the Rooms licence. (4) The positive control: a genuine user licence that stays (Business Premium + EMS) still
# releases the netting and still says so. (5) Scenario 025 on a SHARED MAILBOX holding Teams Rooms Premium: a PAIR of seats, Conditional Access in scope and Conditional Access
# collected with the mailbox outside its scope.
#
# CONTROLS vs REGRESSIONS. A test marked (control) passes on master as well; it is there so that a change cannot satisfy the regressions by deleting what a genuine
# survivor does. The room-oracle pins of the third Describe (what a Teams Rooms licence supplies to the ROOM) and the Rooms Standard row of the 080 test (its row carries no
# Entra ID P1) pass on master too. Every other test fails on the code from before the ruling, except the second seat of the shared-mailbox pair (Conditional Access collected, the
# mailbox outside its scope), which passes there as well and is the control inside that test.
#
# REACH OF THE SYNTAX-TREE PIN. The pin on -IncludeDeviceLicenses (the 'every caller that is not the room oracle' It of the second Describe) reads a literal -IncludeDeviceLicenses
# parameter token on a call to Test-ComplianceTokenSurvives. It cannot see a switch that is splatted (a hashtable or @args) or abbreviated (-IncludeDevice), which PowerShell binds just
# as well, so a scenario that passed the switch in one of those ways would not fail the pin.

BeforeAll {
    # Every module this file needs, imported here so any Describe of it passes when run alone. Helpers' catalogue and price state is built AFTER the imports (as the
    # post-processors do), so every price reads what the shipped list says whatever ran before.
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:rlpRoot = (Resolve-Path "$PSScriptRoot\..").Path
    # The instant every seat is built at: its sign-in dates are 20 days before it, so no seat turns dormant as the wall clock moves on.
    $script:rlpNow = [datetime]::new(2026, 11, 21, 0, 0, 0, [System.DateTimeKind]::Utc)
    $script:rlpSku = Initialize-SkuData -ScriptRoot $script:rlpRoot -WarningAction SilentlyContinue 6>$null
    $script:rlpScenarios = @(Import-Scenarios -Path (Join-Path $script:rlpRoot 'scenarios'))
    if ($script:rlpScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:rlpScenarios.Count)" }

    # The seat sweep's own seat: the grid (Base, Tenant, Traits, Shapes) is read as data, and the app-protection evidence is converted by the sweep worker's own
    # converter, lifted off the worker's syntax tree (the worker is a script with a parameter block and cannot be dot-sourced; the function reads nothing of its state).
    $script:rlpGrid = Import-PowerShellDataFile -LiteralPath (Join-Path $script:rlpRoot 'tools\SeatSweep.Grid.psd1') -SkipLimitCheck
    $workerTokens = $null; $workerErrors = $null
    $workerAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:rlpRoot 'tools\SeatSweep.Worker.ps1'), [ref]$workerTokens, [ref]$workerErrors)
    if (@($workerErrors).Count -gt 0) { throw 'the sweep worker does not parse' }
    $converters = @($workerAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'ConvertTo-SweepIntuneAppProtection' }, $true))
    if ($converters.Count -ne 1) { throw "expected one ConvertTo-SweepIntuneAppProtection in the sweep worker, found $($converters.Count)" }
    $script:rlpConvertMam = [scriptblock]::Create("param(`$Plain, `$Trait)`n" + $converters[0].Extent.Text + "`nConvertTo-SweepIntuneAppProtection -Plain `$Plain -Trait `$Trait")

    # The two sentences the closed class makes false on a Rooms seat. They are product wording, so every use below has a live control (Business Premium + EMS) that
    # still says them: a reworded sentence turns the control red instead of turning the regression vacuous.
    $script:rlpIntuneSurvivorSentence = 'another license on this account keeps providing Intune'
    $script:rlpEntraSurvivorSentence = 'Another license on this account already provides Microsoft Entra ID P1'
    $script:rlpMoneyColumn = 'Estimated Annual Savings (EUR)'
    # The two Exchange-plan downgrades that take Intune and Entra ID P1 away from a person's account.
    $script:rlpClassTags = @('E3_TO_E1', 'EXO_ONLY_DOWNGRADE')

    # A deep copy of plain grid data (hashtables and arrays), so no seat reaches the grid's own object.
    function script:Copy-RlpPlain {
        param($Value)
        if ($Value -is [hashtable]) { $copy = @{}; foreach ($key in @($Value.Keys)) { $copy[$key] = Copy-RlpPlain -Value $Value[$key] }; return $copy }
        if ($Value -is [array]) { return , @(foreach ($item in $Value) { Copy-RlpPlain -Value $item }) }
        return $Value
    }

    # One PERSON's seat as the audit builds it: the REAL Build-UserContext over synthetic lookups (a UserMailbox, so IsRoomOrEquipment is false and the account is a person),
    # then the grid's Base seat and each trait's property bag applied the way the sweep worker applies them (a property assignment on the context), the tenant from the grid's
    # own Tenant block with the Enterprise family, and the app-protection evidence from the trait that states it.
    function script:New-RlpSeat {
        param(
            [Parameter(Mandatory)][string[]]$Skus,
            [Parameter(Mandatory)][string[]]$Traits
        )
        $grid = $script:rlpGrid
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
        # Statement form: an if-EXPRESSION would enumerate a set into a case-sensitive Object[].
        $inventory.UserDisabledPlansMap[$upn] = @()
        $inventory.LkpMailboxType[$upn] = 'UserMailbox'
        $inventory.LkpSignIn[$upn] = @{ lastSignInDateTime = '2026-11-01T00:00:00Z'; lastNonInteractiveSignInDateTime = '2026-11-01T00:00:00Z' }
        $lookups = @{ ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' }
        $lookups.Email[$upn] = [pscustomobject]@{ 'Send Count' = 50; 'Receive Count' = 100; 'Read Count' = 0 }
        $lookups.Mailbox[$upn] = [pscustomobject]@{ 'Storage Used (Byte)' = (1500 * 1MB); 'Item Count' = 10; 'Has Archive' = 'False' }
        $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -EntraData $entra -ExoData $exo -SkuData $script:rlpSku -Thresholds $thresholds -Now $script:rlpNow
        if ($null -eq $ctx) { throw "Build-UserContext returned no context for $upn" }
        if ([bool]$ctx.IsRoomOrEquipment) { throw 'the seat is a room or equipment mailbox; this file builds a PERSON' }
        foreach ($key in @($grid.Base.Keys)) {
            if ($null -eq $ctx.PSObject.Properties[$key]) { throw "UserContext has no property '$key' (grid Base)" }
            $ctx.$key = $grid.Base[$key]
        }
        $tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false } }
        foreach ($key in @($grid.Tenant.Keys)) { $tenant[$key] = Copy-RlpPlain -Value $grid.Tenant[$key] }
        $tenant.SkuData = $script:rlpSku
        # A completed DLP read with no policy: unread, a suite or Plan 2 downgrade is held (Get-LoaExchangeDlpGate).
        $tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0; DlpUserScope = @{}; DlpSenderGroups = @{}; SensitivityLabelsLoaded = $false; RetentionPoliciesLoaded = $false }
        $tenant.TenantFamily = 'Enterprise'
        $tenant.Lookups = @{ Activations = @{} }
        $tenant.UserLicenseOffTokensMap = @{}
        if ($Skus -contains 'SPE_E5') { $tenant.UserLicenseOffTokensMap = @{ ($ctx.UPN) = @{ 'SPE_E5' = [string[]]@('MCOEV') } } }   # its Phone System is off: without a call log the suite is held otherwise (finding 32)
        foreach ($traitName in $Traits) {
            if (-not $grid.Traits.ContainsKey($traitName)) { throw "the grid has no trait '$traitName'" }
            $bag = $grid.Traits[$traitName]
            foreach ($key in @($bag.Keys)) {
                if ($key -eq '_IntuneAppProtection') { $tenant.IntuneAppProtection = & $script:rlpConvertMam (Copy-RlpPlain -Value $bag[$key]) $traitName }
                elseif ($key.StartsWith('_')) { throw "trait '$traitName' carries the worker op '$key', which this file does not build" }
                else {
                    if ($null -eq $ctx.PSObject.Properties[$key]) { throw "UserContext has no property '$key' (trait '$traitName')" }
                    $ctx.$key = Copy-RlpPlain -Value $bag[$key]
                }
            }
        }
        $ctx.SkuList = $Skus
        return @{ Ctx = $ctx; Tenant = $tenant; Inventory = $inventory }
    }

    # A seat of one of the grid's own SHAPES (a shape is a list of trait names), so the seat is the one the sweep measured.
    function script:New-RlpShapeSeat {
        param([Parameter(Mandatory)][string[]]$Skus, [Parameter(Mandatory)][string]$Shape)
        if (-not $script:rlpGrid.Shapes.ContainsKey($Shape)) { throw "the grid has no shape '$Shape'" }
        return New-RlpSeat -Skus $Skus -Traits @($script:rlpGrid.Shapes[$Shape])
    }

    # The whole scenario set in its real order, then the real row. A scenario that threw would read as "no card", so a thrown scenario fails the run here.
    function script:Invoke-RlpSet {
        param($Seat)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:rlpScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat, which would read as no card' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        return @{ Recs = $recs; Row = $row }
    }
    function script:Invoke-RlpShape {
        param([Parameter(Mandatory)][string[]]$Skus, [Parameter(Mandatory)][string]$Shape)
        $seat = New-RlpShapeSeat -Skus $Skus -Shape $Shape
        # Microsoft 365 E5 with its own Phone System plan switched off: without a call log its Exchange-only move is held otherwise (audit finding 32).
        if ($Skus -contains 'SPE_E5') { $seat.Tenant.UserLicenseOffTokensMap = @{ $seat.Ctx.UPN = @{ 'SPE_E5' = @('MCOEV') } } }
        return Invoke-RlpSet $seat
    }

    # The cards of the closed class (or of other tags) of a run, in tag order, as a leading-comma array.
    function script:Get-RlpCards {
        param($Recs, [string[]]$Tags)
        return , @($Recs | Where-Object { $_.Tag -in $Tags } | Sort-Object -Property Tag)
    }
    function script:Get-RlpFlagged {
        param($Rec)
        if ($null -ne $Rec.Metadata -and $Rec.Metadata.ContainsKey('FlaggedSkus')) { return (@($Rec.Metadata['FlaggedSkus']) -join ',') }
        return ''
    }
    function script:Get-RlpTexts {
        param($Recs)
        return (@($Recs | ForEach-Object { "$($_.Tag): $($_.Text)" }) -join ' | ')
    }
    # The row's money, asserted present and a [decimal] before its value (a [decimal] cast of a blank cell reads 0 and passes a typed-zero check).
    function script:Assert-RlpRow {
        param($Run, [decimal]$Amount, [string]$Where)
        $Run.Row.PSObject.Properties[$script:rlpMoneyColumn] | Should -Not -BeNullOrEmpty -Because "$Where : the row carries the '$($script:rlpMoneyColumn)' column"
        $Run.Row.$($script:rlpMoneyColumn) | Should -BeOfType ([decimal])
        $Run.Row.$($script:rlpMoneyColumn) | Should -Be $Amount -Because "$Where : the row books $($Run.Row.$($script:rlpMoneyColumn)) as '$($Run.Row.'Savings Breakdown')'"
    }
    # A seat with a Rooms licence reads like its twin WITHOUT the Rooms licence: the same cards of the given tags, each with the same figure, confidence, tier, stamp and text.
    function script:Assert-RlpEqualsTwin {
        param($Run, $Twin, [string[]]$Tags, [string]$Where)
        $cards = Get-RlpCards -Recs $Run.Recs -Tags $Tags
        $twinCards = Get-RlpCards -Recs $Twin.Recs -Tags $Tags
        (@($cards | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly (@($twinCards | ForEach-Object { $_.Tag }) -join ',') -Because "$Where : the same cards as the twin without the Rooms licence"
        for ($index = 0; $index -lt $cards.Count; $index++) {
            $card = $cards[$index]; $twinCard = $twinCards[$index]
            $card.Savings | Should -BeOfType ([decimal])
            $card.Savings | Should -Be ([decimal]$twinCard.Savings) -Because "$Where : $($card.Tag) books what the twin books"
            $card.Confidence | Should -BeExactly $twinCard.Confidence -Because "$Where : $($card.Tag) confidence"
            $card.Tier | Should -Be $twinCard.Tier -Because "$Where : $($card.Tag) tier"
            (Get-RlpFlagged $card) | Should -BeExactly (Get-RlpFlagged $twinCard) -Because "$Where : $($card.Tag) stamps what the twin stamps"
            $card.Text | Should -BeExactly $twinCard.Text -Because "$Where : $($card.Tag) says what the twin says"
        }
    }
    # No card of the run says another licence on the account keeps providing Intune, or already provides Entra ID P1.
    function script:Assert-RlpNoSurvivorSentence {
        param($Run, [string]$Where)
        foreach ($rec in @($Run.Recs)) {
            $rec.Text | Should -Not -Match ([regex]::Escape($script:rlpIntuneSurvivorSentence)) -Because "$Where : $($rec.Tag) must not say a Rooms licence keeps Intune for the person -- $($rec.Text)"
            $rec.Text | Should -Not -Match ([regex]::Escape($script:rlpEntraSurvivorSentence)) -Because "$Where : $($rec.Tag) must not say a Rooms licence provides Entra ID P1 for the person -- $($rec.Text)"
        }
    }
    # The synthetic catalogue of the oracle tests: a copy of the real one in which the Teams Rooms Pro row also carries Exchange Online Plan 1 (no real Teams Rooms row does).
    function script:New-RlpRoomsBaseCatalogue {
        $rows = @{}
        foreach ($key in @($script:rlpSku.SuiteIncludes.Keys)) { $rows[$key] = $script:rlpSku.SuiteIncludes[$key] }
        $rows['Microsoft_Teams_Rooms_Pro'] = @($rows['Microsoft_Teams_Rooms_Pro']) + 'EXCHANGESTANDARD'
        $clone = @{}
        foreach ($key in @($script:rlpSku.Keys)) { $clone[$key] = $script:rlpSku[$key] }
        $clone['SuiteIncludes'] = $rows
        return $clone
    }
    # A per-licence switched-off map in SkuInventory's own shape (Get-LoaUserLicenseOffTokenMap): part number -> a case-insensitive HashSet of the plans switched off on that licence.
    # This is what the scenarios hand Test-ComplianceTokenSurvives as -LicenseOffTokens (Get-LoaUserLicenseOffEntry); a dictionary there selects the per-licence reading.
    function script:New-RlpOffMap {
        param([Parameter(Mandatory)][hashtable]$Entries)
        $map = @{}
        foreach ($licence in @($Entries.Keys)) {
            $plans = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($plan in @($Entries[$licence])) { [void]$plans.Add([string]$plan) }
            $map[$licence] = $plans
        }
        return $map
    }
}

Describe 'Test-SkuIsTeamsRoomsLicense -- the one set of Teams Rooms part numbers' {
    It 'is exported by Helpers and answers a [bool]' {
        (Get-Command -Module Helpers -Name 'Test-SkuIsTeamsRoomsLicense' -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty
        Test-SkuIsTeamsRoomsLicense -Sku 'Microsoft_Teams_Rooms_Pro' | Should -BeOfType ([bool])
        Test-SkuIsTeamsRoomsLicense -Sku 'SPE_E5' | Should -BeOfType ([bool])
    }

    It 'is true for <Sku>, one of the twelve catalogue Teams Rooms part numbers' -ForEach @(
        @{ Sku = 'Microsoft_Teams_Rooms_Pro' }
        @{ Sku = 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing' }
        @{ Sku = 'Microsoft_Teams_Rooms_Pro_FAC' }
        @{ Sku = 'Microsoft_Teams_Rooms_Pro_GCC' }
        @{ Sku = 'Microsoft_Teams_Rooms_Basic' }
        @{ Sku = 'Microsoft_Teams_Rooms_Basic_without_Audio_Conferencing' }
        @{ Sku = 'Microsoft_Teams_Rooms_Basic_FAC' }
        @{ Sku = 'MEETING_ROOM' }
        @{ Sku = 'MEETING_ROOM_NOAUDIOCONF' }
        @{ Sku = 'MEETING_ROOM_GOV' }
        @{ Sku = 'MEETING_ROOM_GOV_NOAUDIOCONF' }
        @{ Sku = 'MTR_PREM' }
    ) {
        Test-SkuIsTeamsRoomsLicense -Sku $Sku | Should -BeTrue
    }

    It 'is false for Microsoft Teams Shared Devices, for every other licence and for a near miss (<Sku>)' -ForEach @(
        @{ Sku = 'MCOCAP' }
        @{ Sku = 'MCOCAP_FACULTY' }
        @{ Sku = 'MCOCAP_GOV' }
        @{ Sku = 'SPE_E3' }
        @{ Sku = 'SPE_E5' }
        @{ Sku = 'EMS' }
        @{ Sku = 'SPB' }
        @{ Sku = 'AAD_PREMIUM' }
        @{ Sku = 'INTUNE_A' }
        @{ Sku = 'MEETING_ROOM2' }
        @{ Sku = 'XMEETING_ROOM' }
        @{ Sku = 'Microsoft_Teams_Rooms' }
        @{ Sku = 'Microsoft_Teams_Rooms_Pro_X' }
    ) {
        Test-SkuIsTeamsRoomsLicense -Sku $Sku | Should -BeFalse
    }

    It 'ignores case, surrounding whitespace and zero-width characters, as every part-number reader of Helpers does' {
        $zeroWidthSpace = [string][char]0x200B
        $byteOrderMark = [string][char]0xFEFF
        foreach ($spelling in @('microsoft_teams_rooms_pro', 'MICROSOFT_TEAMS_ROOMS_PRO', 'meeting_room', 'Mtr_Prem', '  MTR_PREM  ', "`tMEETING_ROOM`t",
                ('Microsoft_Teams_Rooms_Pro' + $zeroWidthSpace), ($byteOrderMark + 'MEETING_ROOM'), ('MTR' + $zeroWidthSpace + '_PREM'), ($zeroWidthSpace + $byteOrderMark + ' MTR_PREM'))) {
            Test-SkuIsTeamsRoomsLicense -Sku $spelling | Should -BeTrue -Because "[$spelling] is a Teams Rooms part number written another way"
        }
        Test-SkuIsTeamsRoomsLicense -Sku ('MCOCAP' + $zeroWidthSpace) | Should -BeFalse -Because 'stripping a zero-width character does not turn Teams Shared Devices into a Rooms licence'
    }

    It 'is false for a blank, null or whitespace part number, and never throws' {
        foreach ($blank in @($null, '', ' ', "`t", [string][char]0x200B)) {
            { Test-SkuIsTeamsRoomsLicense -Sku $blank } | Should -Not -Throw
            Test-SkuIsTeamsRoomsLicense -Sku $blank | Should -BeFalse
            Test-SkuIsTeamsRoomsLicense -Sku $blank | Should -BeOfType ([bool])
        }
        { Test-SkuIsTeamsRoomsLicense } | Should -Not -Throw
        Test-SkuIsTeamsRoomsLicense | Should -BeFalse
    }
}

Describe 'Test-ComplianceTokenSurvives -- a Teams Rooms licence is not a survivor for a person (owner ruling 2026-11-21)' {
    It 'a <Rooms> licence beside the removed suite does not supply <Token> to the person; the device reading (-IncludeDeviceLicenses) does' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Token = 'AAD_PREMIUM' }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Token = 'INTUNE_A' }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Token = 'MCOEV' }
        @{ Rooms = 'MEETING_ROOM'; Token = 'INTUNE_A' }
        @{ Rooms = 'MEETING_ROOM'; Token = 'MCOEV' }
        @{ Rooms = 'MTR_PREM'; Token = 'AAD_PREMIUM' }
        @{ Rooms = 'MTR_PREM'; Token = 'INTUNE_A' }
        @{ Rooms = 'MTR_PREM'; Token = 'MCOEV' }
    ) {
        # non-vacuity: the Rooms row really carries the token (so the skip, and not the catalogue, is what answers $false)
        @($script:rlpSku.SuiteIncludes[$Rooms]) | Should -Contain $Token -Because "the $Rooms row names $Token"
        $skuList = [string[]]@('SPE_E3', $Rooms)
        $person = Test-ComplianceTokenSurvives -SkuList $skuList -RemovedSku 'SPE_E3' -Token $Token -SkuData $script:rlpSku
        $person | Should -BeOfType ([bool])
        $person | Should -BeFalse -Because "a $Rooms licence is a device licence: it is no evidence that the PERSON keeps $Token"
        $alone = Test-ComplianceTokenSurvives -SkuList ([string[]]@($Rooms)) -RemovedSku '' -Token $Token -SkuData $script:rlpSku
        $alone | Should -BeFalse -Because 'the same, with nothing removed'
        $device = Test-ComplianceTokenSurvives -SkuList $skuList -RemovedSku 'SPE_E3' -Token $Token -SkuData $script:rlpSku -IncludeDeviceLicenses
        $device | Should -BeOfType ([bool])
        $device | Should -BeTrue -Because "for the room device the licence does supply $Token (the room oracle's question)"
    }

    It 'the switch only widens what counts: Teams Rooms Standard carries no Entra ID P1 row, so it supplies none with or without the switch (control)' {
        @($script:rlpSku.SuiteIncludes['MEETING_ROOM']) | Should -Not -Contain 'AAD_PREMIUM' -Because 'non-vacuity: the Standard row has no Entra ID P1'
        Test-ComplianceTokenSurvives -SkuList ([string[]]@('SPE_E3', 'MEETING_ROOM')) -RemovedSku 'SPE_E3' -Token 'AAD_PREMIUM' -SkuData $script:rlpSku | Should -BeFalse
        Test-ComplianceTokenSurvives -SkuList ([string[]]@('SPE_E3', 'MEETING_ROOM')) -RemovedSku 'SPE_E3' -Token 'AAD_PREMIUM' -SkuData $script:rlpSku -IncludeDeviceLicenses | Should -BeFalse
    }

    It 'a genuine user licence still survives without the switch: EMS keeps Entra ID P1 and Intune beside Microsoft 365 E3 (control)' {
        foreach ($token in @('AAD_PREMIUM', 'INTUNE_A')) {
            Test-ComplianceTokenSurvives -SkuList ([string[]]@('SPE_E3', 'EMS')) -RemovedSku 'SPE_E3' -Token $token -SkuData $script:rlpSku | Should -BeTrue -Because "EMS carries $token and is a user licence"
            Test-ComplianceTokenSurvives -SkuList ([string[]]@('SPE_E3', 'EMS')) -RemovedSku 'SPE_E3' -Token $token -SkuData $script:rlpSku -IncludeDeviceLicenses | Should -BeTrue -Because 'the switch never takes a survivor away'
        }
    }

    It 'the Rooms licence is skipped and the rest of the list is still read: EMS after a Rooms licence still survives (control)' {
        foreach ($order in @(@('SPE_E3', 'Microsoft_Teams_Rooms_Pro', 'EMS'), @('SPE_E3', 'EMS', 'Microsoft_Teams_Rooms_Pro'), @('Microsoft_Teams_Rooms_Pro', 'SPE_E3', 'EMS'))) {
            foreach ($token in @('AAD_PREMIUM', 'INTUNE_A')) {
                Test-ComplianceTokenSurvives -SkuList ([string[]]$order) -RemovedSku 'SPE_E3' -Token $token -SkuData $script:rlpSku | Should -BeTrue -Because "$($order -join ' + '): EMS supplies $token whatever sits before it"
            }
        }
    }

    It 'the skip precedes the partnumber read too: a Rooms licence that IS the token (synthetic token) supplies it only to the device' {
        # No Teams Rooms part number is a plan token today, so this is the one way to show that the partnumber path is skipped as well as the bundle path.
        Test-ComplianceTokenSurvives -SkuList ([string[]]@('MEETING_ROOM')) -RemovedSku '' -Token 'MEETING_ROOM' -SkuData $script:rlpSku | Should -BeFalse
        Test-ComplianceTokenSurvives -SkuList ([string[]]@('MEETING_ROOM')) -RemovedSku '' -Token 'MEETING_ROOM' -SkuData $script:rlpSku -IncludeDeviceLicenses | Should -BeTrue
        Test-ComplianceTokenSurvives -SkuList ([string[]]@('AAD_PREMIUM')) -RemovedSku '' -Token 'AAD_PREMIUM' -SkuData $script:rlpSku | Should -BeTrue -Because 'control: the standalone Entra ID P1 licence is a user licence'
    }

    It 'the per-licence path (-LicenseOffTokens) skips a <Rooms> licence too: no <Token> for the person, <Token> for the device (-IncludeDeviceLicenses)' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Token = 'AAD_PREMIUM' }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Token = 'INTUNE_A' }
        @{ Rooms = 'MTR_PREM'; Token = 'AAD_PREMIUM' }
        @{ Rooms = 'MTR_PREM'; Token = 'INTUNE_A' }
    ) {
        # With a dictionary as -LicenseOffTokens the function reads each licence by ITS OWN switched-off plans and never the flat set; that is the call every scenario makes when the
        # inventory has a per-licence map (Get-LoaUserLicenseOffEntry). The skip of a Rooms licence must hold on that path as it does on the flat one: the licence being removed
        # (Microsoft 365 E3) has one plan off, nothing is off on the Rooms licence, the person reading is still False and the device reading still True.
        $licenseOff = New-RlpOffMap -Entries @{ 'SPE_E3' = @('TEAMS1') }
        ($licenseOff -is [System.Collections.IDictionary]) | Should -BeTrue -Because 'non-vacuity: this is the per-licence path (a dictionary), not the flat one'
        @($script:rlpSku.SuiteIncludes['SPE_E3']) | Should -Contain 'TEAMS1' -Because 'non-vacuity: the plan switched off is one that Microsoft 365 E3 really carries'
        @($script:rlpSku.SuiteIncludes[$Rooms]) | Should -Contain $Token -Because "non-vacuity: the $Rooms row names $Token, so the skip and not the catalogue is what answers False"
        $skuList = [string[]]@('SPE_E3', $Rooms)
        $person = Test-ComplianceTokenSurvives -SkuList $skuList -RemovedSku 'SPE_E3' -Token $Token -SkuData $script:rlpSku -LicenseOffTokens $licenseOff
        $person | Should -BeOfType ([bool])
        $person | Should -BeFalse -Because "a $Rooms licence is a device licence on the per-licence path too: it is no evidence that the PERSON keeps $Token"
        $device = Test-ComplianceTokenSurvives -SkuList $skuList -RemovedSku 'SPE_E3' -Token $Token -SkuData $script:rlpSku -LicenseOffTokens $licenseOff -IncludeDeviceLicenses
        $device | Should -BeOfType ([bool])
        $device | Should -BeTrue -Because "for the room device the licence does supply $Token (nothing is switched off on it)"
    }

    It 'the per-licence path still reads every other licence: EMS beside a Rooms licence keeps Entra ID P1 and Intune for the person (control)' {
        $licenseOff = New-RlpOffMap -Entries @{ 'SPE_E3' = @('TEAMS1') }
        ($licenseOff -is [System.Collections.IDictionary]) | Should -BeTrue -Because 'non-vacuity: this is the per-licence path'
        foreach ($token in @('AAD_PREMIUM', 'INTUNE_A')) {
            Test-ComplianceTokenSurvives -SkuList ([string[]]@('SPE_E3', 'Microsoft_Teams_Rooms_Pro', 'EMS')) -RemovedSku 'SPE_E3' -Token $token -SkuData $script:rlpSku -LicenseOffTokens $licenseOff | Should -BeTrue -Because "EMS carries $token and is a user licence, whatever sits beside it"
            Test-ComplianceTokenSurvives -SkuList ([string[]]@('SPE_E3', 'EMS', 'Microsoft_Teams_Rooms_Pro')) -RemovedSku 'SPE_E3' -Token $token -SkuData $script:rlpSku -LicenseOffTokens $licenseOff | Should -BeTrue -Because "EMS carries $token, on either side of the Rooms licence"
        }
    }

    It 'every caller that is not the room oracle asks about the person: no production file passes -IncludeDeviceLicenses except Helpers'' two oracle reads' {
        $allowed = @('Helpers.psm1')
        $offenders = [System.Collections.Generic.List[string]]::new()
        $calls = [System.Collections.Generic.List[string]]::new()
        $productionFiles = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
        foreach ($rootFile in @(Get-ChildItem -LiteralPath $script:rlpRoot -File -Filter '*.ps1')) { $productionFiles.Add($rootFile) }
        foreach ($folder in @('modules', 'scenarios', 'postprocess', 'remediation', 'tools')) {
            $folderPath = Join-Path $script:rlpRoot $folder
            if (-not (Test-Path -LiteralPath $folderPath)) { continue }
            foreach ($folderFile in @(Get-ChildItem -LiteralPath $folderPath -Recurse -File -Include '*.ps1', '*.psm1')) { $productionFiles.Add($folderFile) }
        }
        $productionFiles.Count | Should -BeGreaterThan 80 -Because 'non-vacuity: the modules, the scenarios, the tools, and where present the orchestrator and the post-processors, are all read'
        foreach ($file in $productionFiles) {
            $parseTokens = $null; $parseErrors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$parseTokens, [ref]$parseErrors)
            @($parseErrors).Count | Should -Be 0 -Because "$($file.Name) parses"
            $found = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Test-ComplianceTokenSurvives' }, $true))
            foreach ($call in $found) {
                $withSwitch = @($call.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -eq 'IncludeDeviceLicenses' }).Count -gt 0
                $calls.Add("$($file.Name):$($withSwitch)")
                if ($withSwitch -and $file.Name -notin $allowed) { $offenders.Add($file.Name) }
            }
        }
        $calls.Count | Should -BeGreaterThan 10 -Because 'non-vacuity: the survivor reader has many callers (025, 080, 190, 255, 256, 260 and three Helpers functions)'
        @($calls | Where-Object { $_ -eq 'Helpers.psm1:True' }).Count | Should -Be 2 -Because 'exactly the two oracle reads pass the switch: Get-SkuTokenSupply and Test-SkuCarriesArchiveAddOnBase'
        @($offenders).Count | Should -Be 0 -Because "a scenario that passed the switch would read a Rooms licence as a person's survivor again: $($offenders -join ', ')"
    }
}

Describe 'The room oracle keeps the device reading -- Get-SkuTokenSupply and Test-SkuCarriesArchiveAddOnBase answer as they did before the ruling' {
    It 'Get-SkuTokenSupply says a <Rooms> licence supplies <Token> to the room (<Expect>)' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Token = 'AAD_PREMIUM'; Expect = $true }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Token = 'INTUNE_A'; Expect = $true }
        @{ Rooms = 'MEETING_ROOM'; Token = 'INTUNE_A'; Expect = $true }
        @{ Rooms = 'MEETING_ROOM'; Token = 'AAD_PREMIUM'; Expect = $false }
        @{ Rooms = 'MTR_PREM'; Token = 'AAD_PREMIUM'; Expect = $true }
        @{ Rooms = 'MTR_PREM'; Token = 'INTUNE_A'; Expect = $true }
    ) {
        $supply = Get-SkuTokenSupply -Sku $Rooms -Token $Token -WithSkus ([string[]]@()) -SkuData $script:rlpSku
        $supply.Supplies | Should -BeOfType ([bool])
        $supply.Supplies | Should -Be $Expect -Because "the room oracle reads the $Rooms row: $Token is $(if ($Expect) { 'in' } else { 'not in' }) it"
    }

    It 'Get-SkuTokenSupply still reads an ordinary licence as before (control: EMS supplies Entra ID P1, Microsoft 365 E3 supplies Intune)' {
        (Get-SkuTokenSupply -Sku 'EMS' -Token 'AAD_PREMIUM' -WithSkus ([string[]]@()) -SkuData $script:rlpSku).Supplies | Should -BeTrue
        (Get-SkuTokenSupply -Sku 'SPE_E3' -Token 'INTUNE_A' -WithSkus ([string[]]@()) -SkuData $script:rlpSku).Supplies | Should -BeTrue
        (Get-SkuTokenSupply -Sku 'SPE_E3' -Token 'MCOEV' -WithSkus ([string[]]@()) -SkuData $script:rlpSku).Supplies | Should -BeFalse
    }

    It 'the archive add-on leg counts a Rooms licence as a base for the room (SYNTHETIC catalogue: the Rooms Pro row also carries Exchange Online Plan 1)' {
        # No real Teams Rooms row carries an Exchange plan (the existing Get-SkuTokenSupply tests pin that), so on the real catalogue this seam is invisible; the synthetic
        # row makes both oracle reads show the device reading.
        $clone = New-RlpRoomsBaseCatalogue
        @($clone.SuiteIncludes['Microsoft_Teams_Rooms_Pro']) | Should -Contain 'EXCHANGESTANDARD' -Because 'non-vacuity: the synthetic row names the base plan'
        @($script:rlpSku.SuiteIncludes['Microsoft_Teams_Rooms_Pro']) | Should -Not -Contain 'EXCHANGESTANDARD' -Because 'the real catalogue is untouched by the synthetic one'
        Test-SkuCarriesArchiveAddOnBase -Sku 'Microsoft_Teams_Rooms_Pro' -SkuData $clone | Should -BeTrue
        Test-SkuCarriesArchiveAddOnBase -Sku 'Microsoft_Teams_Rooms_Pro' -SkuData $script:rlpSku | Should -BeFalse -Because 'on the real catalogue no Rooms licence is an archive base'
        $supply = Get-SkuTokenSupply -Sku 'EXCHANGEARCHIVE_ADDON' -Token 'EXCHANGE_ARCHIVE' -WithSkus ([string[]]@('Microsoft_Teams_Rooms_Pro')) -SkuData $clone
        $supply.Supplies | Should -BeTrue -Because 'the add-on beside the room''s own Exchange plan licenses the archive'
        @($supply.BaseSkus) | Should -Be @('Microsoft_Teams_Rooms_Pro')
        (Get-SkuTokenSupply -Sku 'Microsoft_Teams_Rooms_Pro' -Token 'EXCHANGESTANDARD' -WithSkus ([string[]]@()) -SkuData $clone).Supplies | Should -BeTrue -Because 'a plain token read of the synthetic row is the device reading too'
        # control: the person's reader, on the very same synthetic catalogue, still skips the licence
        Test-ComplianceTokenSurvives -SkuList ([string[]]@('SPE_E3', 'Microsoft_Teams_Rooms_Pro')) -RemovedSku 'SPE_E3' -Token 'EXCHANGESTANDARD' -SkuData $clone | Should -BeFalse
    }
}

Describe 'Get-CpcPrereqSurvivors -- a Teams Rooms licence supplies no Cloud PC prerequisite leg (owner ruling 2026-11-21)' {
    It 'a <Rooms> licence beside the removed suite gives no Intune, Entra or Windows leg' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro' }
        @{ Rooms = 'MEETING_ROOM' }
        @{ Rooms = 'MTR_PREM' }
    ) {
        @($script:rlpSku.SuiteIncludes[$Rooms]) | Should -Contain 'INTUNE_A' -Because "non-vacuity: the $Rooms row names Intune, which the old reading counted"
        $legs = Get-CpcPrereqSurvivors -SkuList ([string[]]@('SPE_E3', $Rooms)) -RemovedSku 'SPE_E3' -SkuData $script:rlpSku
        $legs.Intune | Should -BeOfType ([bool])
        $legs.Intune | Should -BeFalse -Because 'a Cloud PC is a person''s, and the Rooms licence keeps the room''s Intune'
        $legs.Entra | Should -BeFalse
        $legs.Windows | Should -BeFalse
    }

    It 'Teams Rooms Pro and Premium carry Entra ID P1 in their rows and still give no Entra leg' {
        foreach ($rooms in @('Microsoft_Teams_Rooms_Pro', 'MTR_PREM')) {
            @($script:rlpSku.SuiteIncludes[$rooms]) | Should -Contain 'AAD_PREMIUM' -Because 'non-vacuity'
            (Get-CpcPrereqSurvivors -SkuList ([string[]]@('SPE_E3', $rooms)) -RemovedSku 'SPE_E3' -SkuData $script:rlpSku).Entra | Should -BeFalse
        }
    }

    It 'EMS still gives the Intune and Entra legs (control), alone and after a Rooms licence in the list' {
        foreach ($list in @(@('SPE_E3', 'EMS'), @('SPE_E3', 'Microsoft_Teams_Rooms_Pro', 'EMS'), @('SPE_E3', 'EMS', 'Microsoft_Teams_Rooms_Pro'))) {
            $legs = Get-CpcPrereqSurvivors -SkuList ([string[]]$list) -RemovedSku 'SPE_E3' -SkuData $script:rlpSku
            $legs.Intune | Should -BeTrue -Because "$($list -join ' + '): EMS carries Intune"
            $legs.Entra | Should -BeTrue -Because "$($list -join ' + '): EMS carries Entra ID P1"
            $legs.Windows | Should -BeFalse -Because 'EMS carries no Windows entitlement'
        }
    }

    It 'a genuine Windows entitlement beside a Rooms licence still gives the Windows leg and nothing else' {
        $legs = Get-CpcPrereqSurvivors -SkuList ([string[]]@('SPE_E3', 'Microsoft_Teams_Rooms_Pro', 'WIN10_VDA_E3')) -RemovedSku 'SPE_E3' -SkuData $script:rlpSku
        $legs.Windows | Should -BeTrue
        $legs.Intune | Should -BeFalse
        $legs.Entra | Should -BeFalse
    }
}

Describe 'A person with a Teams Rooms licence beside Microsoft 365 E3 or E5 reads exactly like the person without it -- through the whole scenario set' {
    # The seats are the sweep's own (see the header), email-only, on a UserMailbox. THE TWIN of a Rooms seat is the same seat with the Rooms licence left out: a Rooms licence
    # on a person's account must change nothing the person's own licences did not already change. The figures below are the twins' (they are the figures the sweep
    # measured on the seats without any Rooms licence, and the Rooms seats equalled them only after the ruling).

    It 'app-protection coverage UNKNOWN: Microsoft 365 E3 beside <Rooms> books nothing from the Exchange-plan downgrades, as the twin does' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro' }
        @{ Rooms = 'MEETING_ROOM' }
        @{ Rooms = 'MTR_PREM' }
    ) {
        foreach ($state in @(
                @{ Shape = 'nonGuestEmailOnlyMamUnknownScope'; Tags = @('E3_TO_E1', 'EXO_ONLY_DOWNGRADE') }
                @{ Shape = 'nonGuestEmailOnlyMamUnknownPaging'; Tags = @('E3_TO_E1', 'EXO_ONLY_DOWNGRADE') }
                @{ Shape = 'nonGuestEmailOnlyMamUnresolved'; Tags = @('E3_TO_E1', 'EXO_ONLY_DOWNGRADE') }
                @{ Shape = 'nonGuestEmailOnlyMamUnresolvedNamed'; Tags = @('E3_TO_E1', 'EXO_ONLY_DOWNGRADE') }
                @{ Shape = 'nonGuestEmailOnlyHoldMamUnknownScope'; Tags = @('EXO_ONLY_DOWNGRADE') }
            )) {
            $where = "SPE_E3 + $Rooms, $($state.Shape)"
            $run = Invoke-RlpShape -Skus @('SPE_E3', $Rooms) -Shape $state.Shape
            $twin = Invoke-RlpShape -Skus @('SPE_E3') -Shape $state.Shape
            # the twin's own reading, pinned: the Exchange-plan downgrade is a Review card at 0.00 that stamps nothing (the coverage could not be read)
            $twinCards = Get-RlpCards -Recs $twin.Recs -Tags $script:rlpClassTags
            (@($twinCards | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly ($state.Tags -join ',') -Because "$where : the twin's cards (non-vacuity)"
            $cards = Get-RlpCards -Recs $run.Recs -Tags $script:rlpClassTags
            (@($cards | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly ($state.Tags -join ',') -Because "$where : the same Exchange-plan cards as the twin -- $(Get-RlpTexts $run.Recs)"
            foreach ($card in $cards) {
                $card.Savings | Should -BeOfType ([decimal])
                $card.Savings | Should -Be ([decimal]0) -Because "$where : $($card.Tag) books nothing while the coverage is unknown"
                $card.Confidence | Should -BeExactly 'Review' -Because "$where : $($card.Tag)"
                (Get-RlpFlagged $card) | Should -BeExactly '' -Because "$where : $($card.Tag) stamps nothing"
            }
            Assert-RlpEqualsTwin -Run $run -Twin $twin -Tags $script:rlpClassTags -Where $where
            Assert-RlpNoSurvivorSentence -Run $run -Where $where
            Assert-RlpRow -Run $run -Amount ([decimal]0) -Where $where
            Assert-RlpRow -Run $twin -Amount ([decimal]0) -Where "$where (twin)"
        }
    }

    It 'app-protection coverage UNKNOWN: Microsoft 365 E5 beside Teams Rooms Pro books nothing from the Exchange-plan downgrade, as the twin does' {
        foreach ($shape in @('nonGuestEmailOnlyMamUnknownScope', 'nonGuestEmailOnlyMamUnknownPaging', 'nonGuestEmailOnlyMamUnresolved', 'nonGuestEmailOnlyMamUnresolvedNamed', 'nonGuestEmailOnlyHoldMamUnknownScope')) {
            $where = "SPE_E5 + Microsoft_Teams_Rooms_Pro, $shape"
            $run = Invoke-RlpShape -Skus @('SPE_E5', 'Microsoft_Teams_Rooms_Pro') -Shape $shape
            $twin = Invoke-RlpShape -Skus @('SPE_E5') -Shape $shape
            $cards = Get-RlpCards -Recs $run.Recs -Tags $script:rlpClassTags
            (@($cards | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly 'EXO_ONLY_DOWNGRADE' -Because "$where : one Exchange-plan card, as the twin -- $(Get-RlpTexts $run.Recs)"
            $cards[0].Savings | Should -BeOfType ([decimal])
            $cards[0].Savings | Should -Be ([decimal]0) -Because "$where : nothing is booked while the coverage is unknown"
            $cards[0].Confidence | Should -BeExactly 'Review' -Because $where
            (Get-RlpFlagged $cards[0]) | Should -BeExactly '' -Because "$where : the card stamps nothing"
            Assert-RlpEqualsTwin -Run $run -Twin $twin -Tags $script:rlpClassTags -Where $where
            Assert-RlpNoSurvivorSentence -Run $run -Where $where
            Assert-RlpRow -Run $run -Amount ([decimal]0) -Where $where
            Assert-RlpRow -Run $twin -Amount ([decimal]0) -Where "$where (twin)"
        }
    }

    It 'app-protection coverage KNOWN to reach the account: the Intune Plan 1 cost stays netted, so the figure and the Review confidence are the twin''s (<Base> beside <Rooms>, <Shape>)' -ForEach @(
        @{ Base = 'SPE_E3'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Shape = 'nonGuestEmailOnlyMamCovered'; Tag = 'E3_TO_E1'; Amount = 288.84d }
        @{ Base = 'SPE_E3'; Rooms = 'MEETING_ROOM'; Shape = 'nonGuestEmailOnlyMamCovered'; Tag = 'E3_TO_E1'; Amount = 288.84d }
        @{ Base = 'SPE_E3'; Rooms = 'MTR_PREM'; Shape = 'nonGuestEmailOnlyMamCovered'; Tag = 'E3_TO_E1'; Amount = 288.84d }
        @{ Base = 'SPE_E3'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Shape = 'nonGuestEmailOnlyHoldMamCovered'; Tag = 'EXO_ONLY_DOWNGRADE'; Amount = 310.44d }
        @{ Base = 'SPE_E5'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Shape = 'nonGuestEmailOnlyMamCovered'; Tag = 'EXO_ONLY_DOWNGRADE'; Amount = 607.68d }
        @{ Base = 'SPE_E5'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Shape = 'nonGuestEmailOnlyHoldMamCovered'; Tag = 'EXO_ONLY_DOWNGRADE'; Amount = 566.88d }
    ) {
        $where = "$Base + $Rooms, $Shape"
        $run = Invoke-RlpShape -Skus @($Base, $Rooms) -Shape $Shape
        $twin = Invoke-RlpShape -Skus @($Base) -Shape $Shape
        $twinCards = Get-RlpCards -Recs $twin.Recs -Tags $script:rlpClassTags
        (@($twinCards | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly $Tag -Because "$where : the twin books one card of this tag (non-vacuity)"
        $twinCards[0].Savings | Should -Be $Amount -Because "$where : the twin's figure"
        $cards = Get-RlpCards -Recs $run.Recs -Tags $script:rlpClassTags
        (@($cards | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly $Tag -Because "$where : $(Get-RlpTexts $run.Recs)"
        $cards[0].Savings | Should -BeOfType ([decimal])
        $cards[0].Savings | Should -Be $Amount -Because "$where : the Rooms licence does not keep the person's Intune, so its price is netted exactly as on the twin"
        $cards[0].Confidence | Should -BeExactly 'Review' -Because $where
        Assert-RlpEqualsTwin -Run $run -Twin $twin -Tags $script:rlpClassTags -Where $where
        Assert-RlpNoSurvivorSentence -Run $run -Where $where
        Assert-RlpRow -Run $run -Amount $Amount -Where $where
    }

    It 'a Conditional Access policy in scope: no card says another licence on the account already provides Entra ID P1, and the P1 replacement is netted as on the twin (<Rooms>, <Coverage>)' -ForEach @(
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Coverage = 'no app-protection evidence'; Traits = @('emailOnly', 'ca'); Tags = 'E3_TO_E1'; Amount = 294.72d }
        @{ Rooms = 'MTR_PREM'; Coverage = 'no app-protection evidence'; Traits = @('emailOnly', 'ca'); Tags = 'E3_TO_E1'; Amount = 294.72d }
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Coverage = 'coverage unknown'; Traits = @('emailOnly', 'ca', 'mamUnknownScope'); Tags = 'E3_TO_E1,EXO_ONLY_DOWNGRADE'; Amount = [decimal]0 }
    ) {
        # Microsoft 365 E3 bundles Entra ID P1, so the Conditional Access dependency is netted -- unless a licence that STAYS supplies P1 (the owner ruling: not a Rooms licence).
        # Every card of the closed class on the seat books $Amount at Review, as the twin's does; where the coverage is unknown that is 0.00 (nothing is booked).
        $where = "SPE_E3 + $Rooms, $Coverage, Conditional Access in scope"
        $run = Invoke-RlpSet (New-RlpSeat -Skus @('SPE_E3', $Rooms) -Traits $Traits)
        $twin = Invoke-RlpSet (New-RlpSeat -Skus @('SPE_E3') -Traits $Traits)
        $twinCards = Get-RlpCards -Recs $twin.Recs -Tags $script:rlpClassTags
        (@($twinCards | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly $Tags -Because "$where : the twin's Exchange-plan cards (non-vacuity)"
        $twinE3Card = @($twinCards | Where-Object { $_.Tag -eq 'E3_TO_E1' })
        $twinE3Card.Count | Should -Be 1
        $twinE3Card[0].Text | Should -Match 'netted out' -Because "$where : non-vacuity, the twin's card is the one that nets the Entra ID P1 replacement (Conditional Access scope is real here): $($twinE3Card[0].Text)"
        $cards = Get-RlpCards -Recs $run.Recs -Tags $script:rlpClassTags
        (@($cards | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly $Tags -Because "$where : $(Get-RlpTexts $run.Recs)"
        foreach ($card in $cards) {
            $card.Savings | Should -BeOfType ([decimal])
            $card.Savings | Should -Be $Amount -Because "$where : $($card.Tag) -- the P1 replacement (EUR 6.41 a month) is netted as on the twin"
            $card.Confidence | Should -BeExactly 'Review' -Because "$where : $($card.Tag)"
        }
        Assert-RlpNoSurvivorSentence -Run $run -Where $where
        Assert-RlpEqualsTwin -Run $run -Twin $twin -Tags $script:rlpClassTags -Where $where
        Assert-RlpRow -Run $run -Amount $Amount -Where $where
    }

    It 'the archive-rescue seat (080): <Base> beside <Rooms> books the twin''s figure, not the figure with the Entra ID P1 replacement left un-netted' -ForEach @(
        @{ Base = 'SPE_E3'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Amount = 242.76d }
        @{ Base = 'SPE_E3'; Rooms = 'MTR_PREM'; Amount = 242.76d }
        @{ Base = 'SPE_E3'; Rooms = 'MEETING_ROOM'; Amount = 242.76d }
        @{ Base = 'SPE_E5'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Amount = 499.2d }
    ) {
        $where = "$Base + $Rooms, exMeasuredArchiveWebCaMdo"
        $run = Invoke-RlpShape -Skus @($Base, $Rooms) -Shape 'exMeasuredArchiveWebCaMdo'
        $twin = Invoke-RlpShape -Skus @($Base) -Shape 'exMeasuredArchiveWebCaMdo'
        $twinCards = Get-RlpCards -Recs $twin.Recs -Tags @('FRONTLINE_RESCUE')
        $twinCards.Count | Should -Be 1 -Because "$where : the twin takes the archive-rescue route (non-vacuity): $(Get-RlpTexts $twin.Recs)"
        $twinCards[0].Savings | Should -Be $Amount -Because "$where : the twin's figure"
        $cards = Get-RlpCards -Recs $run.Recs -Tags @('FRONTLINE_RESCUE')
        $cards.Count | Should -Be 1 -Because "$where : $(Get-RlpTexts $run.Recs)"
        $cards[0].Savings | Should -BeOfType ([decimal])
        $cards[0].Savings | Should -Be $Amount -Because "$where : the Rooms licence does not keep Entra ID P1 for the person, so the replacement is netted as on the twin"
        $cards[0].Confidence | Should -BeExactly 'Medium' -Because $where
        Assert-RlpEqualsTwin -Run $run -Twin $twin -Tags @('FRONTLINE_RESCUE') -Where $where
        Assert-RlpNoSurvivorSentence -Run $run -Where $where
        Assert-RlpRow -Run $run -Amount $Amount -Where $where
    }

    It 'the Cloud PC prerequisites (Get-CpcPrereqSurvivors, through 255 and 256): a Rooms licence beside Microsoft 365 E3 and a Windows entitlement does not unblock the downgrade (the card reads as the twin''s)' {
        # A Cloud PC is a person's. Microsoft 365 E3 supplies Intune, Entra ID P1 and Windows Enterprise for it, so removing E3 breaks the Cloud PC unless the licences that STAY
        # supply all three. A Windows entitlement (the VDA licence) plus a Rooms licence read as all three before the ruling (the Rooms row names Intune and Entra ID P1).
        $traits = @('emailOnly')
        $cloudPc = 'CPC_E_2C8GB128GB'
        $twin = Invoke-RlpSet (New-RlpSeat -Skus @('SPE_E3', $cloudPc, 'WIN10_VDA_E3') -Traits $traits)
        $run = Invoke-RlpSet (New-RlpSeat -Skus @('SPE_E3', $cloudPc, 'Microsoft_Teams_Rooms_Pro', 'WIN10_VDA_E3') -Traits $traits)
        $twinCards = Get-RlpCards -Recs $twin.Recs -Tags $script:rlpClassTags
        (@($twinCards | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly 'E3_TO_E1,EXO_ONLY_DOWNGRADE' -Because "the twin's cards (non-vacuity): $(Get-RlpTexts $twin.Recs)"
        foreach ($card in $twinCards) {
            $card.Savings | Should -Be ([decimal]0) -Because "the twin's $($card.Tag) is blocked by the Cloud PC prerequisites"
            $card.Text | Should -Match 'Windows 365 Enterprise' -Because "non-vacuity: the twin's $($card.Tag) names the Cloud PC dependency"
        }
        $cards = Get-RlpCards -Recs $run.Recs -Tags $script:rlpClassTags
        (@($cards | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly 'E3_TO_E1,EXO_ONLY_DOWNGRADE' -Because (Get-RlpTexts $run.Recs)
        foreach ($card in $cards) {
            $card.Savings | Should -BeOfType ([decimal])
            $card.Savings | Should -Be ([decimal]0) -Because "$($card.Tag): the Rooms licence keeps neither the person's Intune nor Entra ID P1, so the Cloud PC prerequisites do not survive"
            $card.Text | Should -Match 'Windows 365 Enterprise' -Because "$($card.Tag) names the Cloud PC dependency"
        }
        Assert-RlpEqualsTwin -Run $run -Twin $twin -Tags $script:rlpClassTags -Where 'SPE_E3 + Cloud PC + Rooms Pro + Windows entitlement'
        Assert-RlpRow -Run $run -Amount ([decimal]0) -Where 'SPE_E3 + Cloud PC + Rooms Pro + Windows entitlement'
        # control: EMS with the same Windows entitlement DOES keep all three prerequisites, so the downgrade is not blocked
        $control = Invoke-RlpSet (New-RlpSeat -Skus @('SPE_E3', $cloudPc, 'EMS', 'WIN10_VDA_E3') -Traits $traits)
        $controlCards = Get-RlpCards -Recs $control.Recs -Tags @('E3_TO_E1')
        $controlCards.Count | Should -Be 1 -Because (Get-RlpTexts $control.Recs)
        $controlCards[0].Savings | Should -Be (371.64d) -Because 'EMS and the Windows entitlement are user licences that stay: nothing the Cloud PC needs is lost'
        $controlCards[0].Confidence | Should -BeExactly 'Medium'
        $controlCards[0].Text | Should -Not -Match 'Windows 365 Enterprise'
    }

    It 'Business Premium (260): a Rooms licence beside it keeps neither Intune nor Entra ID P1 for the person, so the card reads as Business Premium alone; EMS beside it books (control)' {
        foreach ($shape in @('nonGuestActiveMamUnknownScope', 'nonGuestActiveMamCovered')) {
            $where = "SPB + Microsoft_Teams_Rooms_Pro, $shape"
            $run = Invoke-RlpShape -Skus @('SPB', 'Microsoft_Teams_Rooms_Pro') -Shape $shape
            $twin = Invoke-RlpShape -Skus @('SPB') -Shape $shape
            $twinCards = Get-RlpCards -Recs $twin.Recs -Tags @('BIZ_PREMIUM_WASTE')
            $twinCards.Count | Should -Be 1 -Because "$where : the twin's Business Premium card (non-vacuity): $(Get-RlpTexts $twin.Recs)"
            $twinCards[0].Savings | Should -Be ([decimal]0)
            $cards = Get-RlpCards -Recs $run.Recs -Tags @('BIZ_PREMIUM_WASTE')
            $cards.Count | Should -Be 1 -Because "$where : $(Get-RlpTexts $run.Recs)"
            $cards[0].Savings | Should -BeOfType ([decimal])
            $cards[0].Savings | Should -Be ([decimal]0) -Because "$where : nothing but Business Premium keeps the person's Intune"
            $cards[0].Confidence | Should -BeExactly 'Review' -Because $where
            Assert-RlpEqualsTwin -Run $run -Twin $twin -Tags @('BIZ_PREMIUM_WASTE') -Where $where
            Assert-RlpNoSurvivorSentence -Run $run -Where $where
            Assert-RlpRow -Run $run -Amount ([decimal]0) -Where $where
            # control: EMS beside Business Premium is a user licence that stays, so the same card books and says so
            $genuine = Invoke-RlpShape -Skus @('SPB', 'EMS') -Shape $shape
            $genuineCards = Get-RlpCards -Recs $genuine.Recs -Tags @('BIZ_PREMIUM_WASTE')
            $genuineCards.Count | Should -Be 1 -Because "$shape : $(Get-RlpTexts $genuine.Recs)"
            $genuineCards[0].Savings | Should -Be (76.32d) -Because "$shape : EMS is a user licence that keeps the person's Intune and Entra ID P1, so Business Premium to Business Standard books its full 76.32"
            $genuineCards[0].Confidence | Should -BeExactly 'Medium'
            $genuineCards[0].Text | Should -Match ([regex]::Escape($script:rlpIntuneSurvivorSentence)) -Because 'the live wording the Rooms regression denies'
        }
    }
}

Describe 'POSITIVE CONTROL -- a genuine user licence that stays still releases the netting and still says so (Business Premium + EMS)' {
    It 'Business Premium beside EMS, coverage unknown, email only: the Exchange-plan downgrade books 187.20 at Medium and says another licence keeps Intune (control)' {
        $run = Invoke-RlpShape -Skus @('SPB', 'EMS') -Shape 'nonGuestEmailOnlyMamUnknownScope'
        $cards = Get-RlpCards -Recs $run.Recs -Tags $script:rlpClassTags
        (@($cards | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly 'EXO_ONLY_DOWNGRADE' -Because (Get-RlpTexts $run.Recs)
        $cards[0].Savings | Should -BeOfType ([decimal])
        $cards[0].Savings | Should -Be (187.2d) -Because 'EMS is a user licence that stays: it keeps Intune whoever the policy reaches, so nothing is withheld and nothing is netted'
        $cards[0].Confidence | Should -BeExactly 'Medium'
        (Get-RlpFlagged $cards[0]) | Should -BeExactly 'SPB'
        $cards[0].Text | Should -Match ([regex]::Escape($script:rlpIntuneSurvivorSentence)) -Because 'the live wording the Rooms regressions deny'
        Assert-RlpRow -Run $run -Amount (187.2d) -Where 'SPB + EMS'
        # the twin without EMS (Business Premium alone) books nothing and stays at Review: the difference between the two seats is exactly the genuine survivor
        $twin = Invoke-RlpShape -Skus @('SPB') -Shape 'nonGuestEmailOnlyMamUnknownScope'
        $twinCards = Get-RlpCards -Recs $twin.Recs -Tags $script:rlpClassTags
        $twinCards.Count | Should -Be 1 -Because "Business Premium alone: $(Get-RlpTexts $twin.Recs)"
        $twinCards[0].Savings | Should -Be ([decimal]0) -Because 'nothing keeps Intune but the licence being swapped, and the coverage is unknown'
        $twinCards[0].Confidence | Should -BeExactly 'Review'
        $twinCards[0].Text | Should -Not -Match ([regex]::Escape($script:rlpIntuneSurvivorSentence)) -Because 'no other licence on the account keeps Intune'
    }

    It 'Business Premium beside EMS with a Conditional Access policy in scope: the card still says another licence already provides Entra ID P1, because that licence is EMS (control)' {
        foreach ($traits in @(@('emailOnly', 'ca'), @('emailOnly', 'ca', 'mamUnknownScope'))) {
            $run = Invoke-RlpSet (New-RlpSeat -Skus @('SPB', 'EMS') -Traits $traits)
            $cards = Get-RlpCards -Recs $run.Recs -Tags $script:rlpClassTags
            (@($cards | ForEach-Object { $_.Tag }) -join ',') | Should -BeExactly 'EXO_ONLY_DOWNGRADE' -Because "$($traits -join '+'): $(Get-RlpTexts $run.Recs)"
            $cards[0].Savings | Should -Be (187.2d) -Because "$($traits -join '+'): EMS keeps the person's Entra ID P1"
            $cards[0].Text | Should -Match ([regex]::Escape($script:rlpEntraSurvivorSentence)) -Because "$($traits -join '+'): the sentence is true here: another licence (EMS) provides Entra ID P1"
        }
    }

    It 'a Rooms licence BESIDE a genuine survivor changes nothing: Business Premium + EMS + Teams Rooms Pro reads like Business Premium + EMS (control)' {
        $run = Invoke-RlpShape -Skus @('SPB', 'EMS', 'Microsoft_Teams_Rooms_Pro') -Shape 'nonGuestEmailOnlyMamUnknownScope'
        $twin = Invoke-RlpShape -Skus @('SPB', 'EMS') -Shape 'nonGuestEmailOnlyMamUnknownScope'
        Assert-RlpEqualsTwin -Run $run -Twin $twin -Tags $script:rlpClassTags -Where 'SPB + EMS + Rooms Pro'
        $cards = Get-RlpCards -Recs $run.Recs -Tags $script:rlpClassTags
        $cards.Count | Should -Be 1
        $cards[0].Savings | Should -Be (187.2d)
    }
}

Describe 'Scenario 025 on a shared mailbox holding Teams Rooms Premium beside Microsoft 365 E3 or E5 -- the Entra ID P1 replacement is netted while Conditional Access is in scope, and only then (owner ruling 2026-11-21)' {
    # THE RULING (owner, 2026-11-21): the reading of the Describes above holds for a SHARED MAILBOX too, which is no room device either. The Entra ID P1 in Teams Rooms Premium's row is
    # real, but assigning that SKU to a shared mailbox does not establish that the mailbox qualifies for the device rights, so scenario 025 does not read the Rooms licence as keeping the
    # mailbox's Entra ID P1 and the replacement stays netted. The 76.92 a year (6.41 a month on the price list of 2026-11-21) is a replacement-cost assumption for a mailbox whose
    # Conditional Access dependency the card preserves, never a rule that every shared mailbox needs P1: with Conditional Access COLLECTED and the mailbox OUTSIDE its scope nothing is
    # deducted (the second seat of each pair), and 025's existing precautionary netting for a failed Conditional Access collection is unchanged (it is not exercised here, and scenario
    # 025 itself is not touched by this change).
    #
    # WHY PREMIUM. It is the Rooms licence that reaches the survivor reader on a shared mailbox: 025's survivor pool keeps the licences that are unpriced or not assessable, and Teams
    # Rooms Premium has no price row, while Teams Rooms Pro is priced, so it sits inside the card's own claim and never reaches the reader.
    #
    # THE PAIR. Two seats of the grid's own shapes, identical but for the Conditional Access trait (asserted below): nonGuestSharedMbxBigCaMdo (a policy in scope) and
    # nonGuestSharedMbxBigMdo (Conditional Access collected, no policy in scope for the mailbox). Each is built with the Rooms licence and without it (the twin). WHAT IS COMPARED with
    # the twin: the NON_HUMAN_PREMIUM card's Savings, Confidence, Tier, stamped licences and Text (byte for byte, so the netted add-on sentence and the figure are the twin's) and the row's
    # money. Across the two seats the difference is exactly the Entra ID P1 replacement. The second seat passes on master as well: it is the control inside this test.
    It 'a shared mailbox holding <Base> and Teams Rooms Premium books its twin''s figure: the P1 replacement netted with a Conditional Access policy in scope, none with Conditional Access collected and the mailbox outside it' -ForEach @(
        @{ Base = 'SPE_E3'; WithCa = 295.56d; WithoutCa = 372.48d }
        @{ Base = 'SPE_E5'; WithCa = [decimal]552.00; WithoutCa = 628.92d }
    ) {
        $rooms = 'MTR_PREM'
        # non-vacuity: why Premium is the licence that matters here, and what the replacement costs
        [decimal](Get-SkuMonthlyPrice $rooms) | Should -Be ([decimal]0) -Because 'Teams Rooms Premium has no price row, so scenario 025 leaves it in the pool of licences that stay'
        @($script:rlpSku.SuiteIncludes[$rooms]) | Should -Contain 'AAD_PREMIUM' -Because 'the Premium row names Entra ID P1: the entitlement is real, the question is whose it is'
        $p1Annual = [math]::Round([decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM') * 12, 2)
        $p1Annual | Should -Be (76.92d) -Because '6.41 x 12, derived from the live price map'
        # the pair is a pair: the two grid shapes differ by the Conditional Access trait alone
        $traitsWithCa = @($script:rlpGrid.Shapes['nonGuestSharedMbxBigCaMdo'])
        $traitsWithoutCa = @($script:rlpGrid.Shapes['nonGuestSharedMbxBigMdo'])
        $traitsWithCa | Should -Contain 'ca'
        $traitsWithoutCa | Should -Not -Contain 'ca'
        (@($traitsWithCa | Where-Object { $_ -ne 'ca' }) -join ',') | Should -BeExactly ($traitsWithoutCa -join ',') -Because 'the two seats differ by the Conditional Access trait alone'
        $booked = @{}
        foreach ($state in @(
                @{ Key = 'WithCa'; Shape = 'nonGuestSharedMbxBigCaMdo'; Amount = $WithCa; InScope = $true; Scope = 'a Conditional Access policy in scope' }
                @{ Key = 'WithoutCa'; Shape = 'nonGuestSharedMbxBigMdo'; Amount = $WithoutCa; InScope = $false; Scope = 'Conditional Access collected, the mailbox outside its scope' }
            )) {
            $where = "$Base + $rooms, shared mailbox, $($state.Scope)"
            $seat = New-RlpShapeSeat -Skus @($Base, $rooms) -Shape $state.Shape
            # non-vacuity: a SHARED MAILBOX (not a person's, not a room), Conditional Access COLLECTED on both seats, and a policy in scope on the first one only
            $seat.Ctx.IsSharedMailbox | Should -BeTrue -Because "$where : a shared mailbox"
            $seat.Ctx.IsRoomOrEquipment | Should -BeFalse -Because "$where : not a room device"
            $seat.Tenant.CaDataLoaded | Should -BeTrue -Because "$where : Conditional Access was collected"
            if ($state.InScope) { $seat.Ctx.CaPolicies | Should -Not -BeNullOrEmpty -Because "$where : a policy is in scope" }
            else { ([string]$seat.Ctx.CaPolicies) | Should -BeNullOrEmpty -Because "$where : no policy is in scope for this mailbox" }
            $run = Invoke-RlpSet $seat
            $twin = Invoke-RlpShape -Skus @($Base) -Shape $state.Shape
            $twinCards = Get-RlpCards -Recs $twin.Recs -Tags @('NON_HUMAN_PREMIUM')
            $twinCards.Count | Should -Be 1 -Because "$where : the twin without the Rooms licence books the downgrade (non-vacuity): $(Get-RlpTexts $twin.Recs)"
            $twinCards[0].Savings | Should -BeOfType ([decimal])
            $twinCards[0].Savings | Should -Be $state.Amount -Because "$where : the twin's figure"
            $cards = Get-RlpCards -Recs $run.Recs -Tags @('NON_HUMAN_PREMIUM')
            $cards.Count | Should -Be 1 -Because "$where : $(Get-RlpTexts $run.Recs)"
            $cards[0].Savings | Should -BeOfType ([decimal])
            $cards[0].Savings | Should -Be $state.Amount -Because "$where : the Rooms licence is not read as keeping the mailbox's Entra ID P1, so the P1 replacement is $(if ($state.InScope) { 'netted' } else { 'not owed' }) exactly as on the twin"
            $cards[0].Confidence | Should -BeExactly 'High' -Because $where
            Assert-RlpEqualsTwin -Run $run -Twin $twin -Tags @('NON_HUMAN_PREMIUM') -Where $where
            Assert-RlpRow -Run $run -Amount $state.Amount -Where $where
            # the card names Conditional Access (Entra ID P1) among what the replacement costs exactly when a policy is in scope
            if ($state.InScope) { $cards[0].Text | Should -Match 'does not include Conditional Access \(Entra ID P1\)' -Because "$where : replacing it costs Conditional Access (Entra ID P1), and the card says so" }
            else { $cards[0].Text | Should -Not -Match 'Conditional Access' -Because "$where : no Conditional Access dependency is owed, so the card names none" }
            $booked[$state.Key] = [decimal]$cards[0].Savings
        }
        ($booked['WithoutCa'] - $booked['WithCa']) | Should -Be $p1Annual -Because 'across the two seats the whole difference is the Entra ID P1 replacement'
    }
}
