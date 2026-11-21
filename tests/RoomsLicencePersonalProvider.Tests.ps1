using module ..\modules\Classes.psm1

# A Teams Rooms licence is not the licence that keeps a PERSON's Intune app protection or Entra ID P1 once a suite is removed -- owner ruling 2026-11-21.
#
# THE RULING. On a person's mailbox, a Teams Rooms licence alone is insufficient evidence that personal Intune app protection or Entra ID P1 survives the removal
# of Microsoft 365 E3 or E5. Teams Rooms Pro can cover the room DEVICE; its presence on the same account does not establish coverage for the person. A Teams
# Rooms licence is a device licence: its catalogue row names Intune, Entra ID P1, Teams Phone and Audio Conferencing, and those plans belong to the room.
#
# THE CLOSED CLASS. Every reader of "does a licence that STAYS on the account still supply this to the USER": Helpers' Test-ComplianceTokenSurvives (and through
# it Get-IntuneAppProtectionLeg and scenarios 025, 080, 190, 255, 256 and 260) and Get-CpcPrereqSurvivors. Both skip a Teams Rooms licence (one set,
# Test-SkuIsTeamsRoomsLicense, which scenario 070 asks too). The room device keeps its reading: Get-SkuTokenSupply and Test-SkuCarriesArchiveAddOnBase (scenario
# 160's per-licence oracle) pass -IncludeDeviceLicenses and answer exactly as before.
#
# WHAT THIS FILE HOLDS. (1) The predicate. (2) The two readers, unit by unit, with the room oracle beside them. (3) The whole scenario set on a PERSON's seat, built
# the way the seat sweep builds it (the grid's own Base seat and trait property bags, the app-protection evidence converted by the sweep worker's own converter
# from the grid's own plain data), run through the real Build-UserContext, the real scenario set in its real order and the real Build-UserRow: every Rooms seat
# must read exactly like its twin without the Rooms licence. (4) The positive control: a genuine user licence that stays (Business Premium + EMS) still releases
# the netting and still says so.
#
# CONTROLS vs REGRESSIONS. A test marked (control) passes on master as well; it is there so that a change cannot satisfy the regressions by deleting what a genuine
# survivor does. The room-oracle pins of the third Describe (what a Teams Rooms licence supplies to the ROOM) and the Rooms Standard row of the 080 test (its row carries no
# Entra ID P1) pass on master too. Every other test fails on the code from before the ruling.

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
        $tenant = @{}
        foreach ($key in @($grid.Tenant.Keys)) { $tenant[$key] = Copy-RlpPlain -Value $grid.Tenant[$key] }
        $tenant.SkuData = $script:rlpSku
        $tenant.TenantFamily = 'Enterprise'
        $tenant.Lookups = @{ Activations = @{} }
        $tenant.UserLicenseOffTokensMap = @{}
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
        return Invoke-RlpSet (New-RlpShapeSeat -Skus $Skus -Shape $Shape)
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
        @{ Base = 'SPE_E3'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Shape = 'nonGuestEmailOnlyMamCovered'; Tag = 'E3_TO_E1'; Amount = [decimal]288.84 }
        @{ Base = 'SPE_E3'; Rooms = 'MEETING_ROOM'; Shape = 'nonGuestEmailOnlyMamCovered'; Tag = 'E3_TO_E1'; Amount = [decimal]288.84 }
        @{ Base = 'SPE_E3'; Rooms = 'MTR_PREM'; Shape = 'nonGuestEmailOnlyMamCovered'; Tag = 'E3_TO_E1'; Amount = [decimal]288.84 }
        @{ Base = 'SPE_E3'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Shape = 'nonGuestEmailOnlyHoldMamCovered'; Tag = 'EXO_ONLY_DOWNGRADE'; Amount = [decimal]310.44 }
        @{ Base = 'SPE_E5'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Shape = 'nonGuestEmailOnlyMamCovered'; Tag = 'EXO_ONLY_DOWNGRADE'; Amount = [decimal]607.68 }
        @{ Base = 'SPE_E5'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Shape = 'nonGuestEmailOnlyHoldMamCovered'; Tag = 'EXO_ONLY_DOWNGRADE'; Amount = [decimal]566.88 }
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
        @{ Rooms = 'Microsoft_Teams_Rooms_Pro'; Coverage = 'no app-protection evidence'; Traits = @('emailOnly', 'ca'); Tags = 'E3_TO_E1'; Amount = [decimal]294.72 }
        @{ Rooms = 'MTR_PREM'; Coverage = 'no app-protection evidence'; Traits = @('emailOnly', 'ca'); Tags = 'E3_TO_E1'; Amount = [decimal]294.72 }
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
        @{ Base = 'SPE_E3'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Amount = [decimal]242.76 }
        @{ Base = 'SPE_E3'; Rooms = 'MTR_PREM'; Amount = [decimal]242.76 }
        @{ Base = 'SPE_E3'; Rooms = 'MEETING_ROOM'; Amount = [decimal]242.76 }
        @{ Base = 'SPE_E5'; Rooms = 'Microsoft_Teams_Rooms_Pro'; Amount = [decimal]499.20 }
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
        $controlCards[0].Savings | Should -Be ([decimal]371.64) -Because 'EMS and the Windows entitlement are user licences that stay: nothing the Cloud PC needs is lost'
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
            $genuineCards[0].Savings | Should -Be ([decimal]76.32) -Because "$shape : EMS is a user licence that keeps the person's Intune and Entra ID P1, so Business Premium to Business Standard books its full 76.32"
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
        $cards[0].Savings | Should -Be ([decimal]187.20) -Because 'EMS is a user licence that stays: it keeps Intune whoever the policy reaches, so nothing is withheld and nothing is netted'
        $cards[0].Confidence | Should -BeExactly 'Medium'
        (Get-RlpFlagged $cards[0]) | Should -BeExactly 'SPB'
        $cards[0].Text | Should -Match ([regex]::Escape($script:rlpIntuneSurvivorSentence)) -Because 'the live wording the Rooms regressions deny'
        Assert-RlpRow -Run $run -Amount ([decimal]187.20) -Where 'SPB + EMS'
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
            $cards[0].Savings | Should -Be ([decimal]187.20) -Because "$($traits -join '+'): EMS keeps the person's Entra ID P1"
            $cards[0].Text | Should -Match ([regex]::Escape($script:rlpEntraSurvivorSentence)) -Because "$($traits -join '+'): the sentence is true here: another licence (EMS) provides Entra ID P1"
        }
    }

    It 'a Rooms licence BESIDE a genuine survivor changes nothing: Business Premium + EMS + Teams Rooms Pro reads like Business Premium + EMS (control)' {
        $run = Invoke-RlpShape -Skus @('SPB', 'EMS', 'Microsoft_Teams_Rooms_Pro') -Shape 'nonGuestEmailOnlyMamUnknownScope'
        $twin = Invoke-RlpShape -Skus @('SPB', 'EMS') -Shape 'nonGuestEmailOnlyMamUnknownScope'
        Assert-RlpEqualsTwin -Run $run -Twin $twin -Tags $script:rlpClassTags -Where 'SPB + EMS + Rooms Pro'
        $cards = Get-RlpCards -Recs $run.Recs -Tags $script:rlpClassTags
        $cards.Count | Should -Be 1
        $cards[0].Savings | Should -Be ([decimal]187.20)
    }
}
