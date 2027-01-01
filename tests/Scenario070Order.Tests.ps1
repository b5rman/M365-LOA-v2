using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:o70SkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:o70Scenario = Import-Scenarios -Path "$PSScriptRoot\..\scenarios" |
        Where-Object { $_.Tag -eq 'DUPLICATE' }
    $script:o70Tenant = @{ SkuData = $script:o70SkuData; UserDisabledPlansMap = @{} }
    $script:o70Inventory = @{
        LkpCloudPcType = @{}; LkpCloudPcLastActive = @{}; LkpCloudPcDeviceName = @{}
        CloudLicensingData = $null; UserDisabledPlansMap = @{}
    }
}

Describe 'Scenario 070 deterministic equivalent-provider selection' {
    It 'retains the cheaper provider and emits identical EUR 124.80 advice for permutation <Case>' -ForEach @(
        @{ Case = 1; Order = @('SPE_F1', 'SPE_F5_SEC', 'IDENTITY_THREAT_PROTECTION') }
        @{ Case = 2; Order = @('SPE_F1', 'IDENTITY_THREAT_PROTECTION', 'SPE_F5_SEC') }
        @{ Case = 3; Order = @('SPE_F5_SEC', 'SPE_F1', 'IDENTITY_THREAT_PROTECTION') }
        @{ Case = 4; Order = @('SPE_F5_SEC', 'IDENTITY_THREAT_PROTECTION', 'SPE_F1') }
        @{ Case = 5; Order = @('IDENTITY_THREAT_PROTECTION', 'SPE_F1', 'SPE_F5_SEC') }
        @{ Case = 6; Order = @('IDENTITY_THREAT_PROTECTION', 'SPE_F5_SEC', 'SPE_F1') }
    ) {
        $retained = 'SPE_F5_SEC'
        $removed = 'IDENTITY_THREAT_PROTECTION'
        (Get-SkuMonthlyPrice $retained) | Should -BeLessThan (Get-SkuMonthlyPrice $removed) -Because 'functionally equivalent providers retain the cheaper SKU'
        $annual = [math]::Round((Get-SkuMonthlyPrice $removed) * 12, 2)
        $annual | Should -Be (124.8d) -Because 'the expected amount comes from the live price map'

        $ctx = [UserContext]::new()
        $ctx.UPN = 'order@test.invalid'; $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        $ctx.SkuList = $Order
        $ctx.MonthlyCost = [decimal](($Order | ForEach-Object { Get-SkuMonthlyPrice $_ } | Measure-Object -Sum).Sum)
        $ctx.AnnualCost = [math]::Round($ctx.MonthlyCost * 12, 2)

        $results = @(Invoke-Scenarios -Scenarios @($script:o70Scenario) -Context $ctx -TenantContext $script:o70Tenant)
        $dup = @($results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') })

        $dup.Count | Should -Be 1
        @($dup[0].Metadata.FlaggedSkus) | Should -Be @($removed)
        @($dup[0].Metadata.FlaggedSkus) | Should -Not -Contain $retained
        $expectedText = "Redundant with suite: $(Resolve-SkuFriendlyName $removed) (fully covered by $(Resolve-SkuFriendlyName $retained)). The redundant SKU(s) may be candidates for removal. Annual overlap cost: $([char]0x20AC)$($annual.ToString('N2', [cultureinfo]::InvariantCulture))."
        $dup[0].Text | Should -BeExactly $expectedText
        $dup[0].Savings | Should -Be $annual

        $row = Build-UserRow -Context $ctx -Recommendations $results -PrimaryCategory 'Duplicate Coverage' -SkuInventoryData $script:o70Inventory
        [decimal]$row.'Estimated Annual Savings (EUR)' | Should -Be $annual
        $row.'Savings Breakdown' | Should -Be "DUPLICATE=$($annual.ToString('F2', [Globalization.CultureInfo]::InvariantCulture))"
    }

    It 'sorts an absent provider price after known prices while preserving an explicit zero as known' {
        $prices = $script:o70SkuData.MonthlyPrices
        $prices.ContainsKey('SPE_E5') | Should -BeTrue
        $prices.ContainsKey('SPE_E5_CALLINGMINUTES') | Should -BeFalse

        $ctx = [UserContext]::new()
        $ctx.UPN = 'price-order@test.invalid'; $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        $ctx.SkuList = @('SPE_E5_CALLINGMINUTES', 'SPE_E5', 'AAD_PREMIUM')
        $absent = @(& $script:o70Scenario.Evaluate $ctx @{} $script:o70Tenant)[0]
        @($absent.Metadata.FlaggedSkus) | Should -Contain 'AAD_PREMIUM'
        @($absent.Metadata.FlaggedSkus) | Should -Contain 'SPE_E5'
        @($absent.Metadata.FlaggedSkus) | Should -Not -Contain 'SPE_E5_CALLINGMINUTES'
        $absent.Text | Should -Match 'Microsoft Entra ID P1 \(included in Microsoft 365 E5\)'
        $absent.Text | Should -Match 'Microsoft 365 E5 \(fully covered by Microsoft 365 E5 with Calling Minutes\)'
        $absent.Savings | Should -Be (809.4d)

        try {
            $prices['SPE_E5_CALLINGMINUTES'] = [decimal]0
            $zero = @(& $script:o70Scenario.Evaluate $ctx @{} $script:o70Tenant)[0]
            @($zero.Metadata.FlaggedSkus) | Should -Contain 'AAD_PREMIUM'
            @($zero.Metadata.FlaggedSkus) | Should -Contain 'SPE_E5'
            @($zero.Metadata.FlaggedSkus) | Should -Not -Contain 'SPE_E5_CALLINGMINUTES'
            $zero.Text | Should -Match 'Microsoft Entra ID P1 \(included in Microsoft 365 E5 with Calling Minutes\)'
            $zero.Text | Should -Match 'Microsoft 365 E5 \(fully covered by Microsoft 365 E5 with Calling Minutes\)'
            $zero.Savings | Should -Be (809.4d)
        } finally {
            [void]$prices.Remove('SPE_E5_CALLINGMINUTES')
        }
    }
}

Describe 'Scenario 070 does not put a Teams Rooms licence forward beside a user suite -- 2026-11-21' {
    # THE DEFECT, measured on edcf08e through the real scenario set. A Teams Rooms licence is a DEVICE licence. Its catalogue row names four
    # plans (Teams Phone, Audio Conferencing, Intune, Entra ID P1) and Microsoft 365 E5 carries all four, so 070's second pass ("every plan the
    # licence provides is in the other one") put the Rooms licence forward as fully covered by Microsoft 365 E5, at High. On a room mailbox
    # 160-RoomEquipment then put the E5 suite forward (a user suite is not authorized on a room device), and the two cards together booked the
    # room's WHOLE licence cost: Teams Rooms Pro + Microsoft 365 E5 read DUPLICATE 416.40 + ROOM_EQUIPMENT 732.48 = 1,148.88 on a 1,148.88 seat.
    # Microsoft's Teams Rooms licensing page (learn.microsoft.com/microsoftteams/rooms/rooms-licensing, read 2026-11-21) says a shared meeting
    # device requires a Teams Rooms licence and that per-user Microsoft 365 suite licences are not authorized on one; it also says an executive
    # who signs in to a Rooms device with their own account needs a Teams Rooms Pro licence on that account as well, so the rule does not depend
    # on the mailbox type. THE RULE: a Teams Rooms licence is put forward as a duplicate only beside another Teams Rooms licence, whatever the
    # other licence costs and whatever the mailbox is; it stays a PROVIDER (the Entra ID P1 beside Teams Rooms Pro is still put forward).
    # Every seat is built through the real Build-UserContext (synthetic contoso.com names), the scenario set runs in its real order, and the row
    # and the proposal come from the real Build-UserRow and Build-RemediationPlan. "070 alone" passes only the DUPLICATE scenario.
    BeforeAll {
        # Every module this Describe needs, imported here so it passes when run alone. Helpers' catalogue and price state is built AFTER the
        # imports (as the post-processors do), so every price reads what the shipped list says whatever ran before.
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force -DisableNameChecking
        $script:o70rInventoryModule = Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -DisableNameChecking -PassThru
        $script:o70rRoot = (Resolve-Path "$PSScriptRoot\..").Path
        # The instant every seat is built at: its sign-in dates are 20 days before it, so no seat turns dormant as the wall clock moves on.
        $script:o70rNow = [datetime]::new(2026, 11, 21, 0, 0, 0, [System.DateTimeKind]::Utc)
        $script:o70rSku = Initialize-SkuData -ScriptRoot $script:o70rRoot -WarningAction SilentlyContinue 6>$null
        $script:o70rScenarios = @(Import-Scenarios -Path (Join-Path $script:o70rRoot 'scenarios'))
        $script:o70rDuplicate = @($script:o70rScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' })
        if ($script:o70rDuplicate.Count -ne 1) { throw "expected one scenario tagged DUPLICATE, found $($script:o70rDuplicate.Count)" }
        $script:o70rActions = Import-RemediationActions -Path (Join-Path $script:o70rRoot 'remediation\RemediationActions.json')
        # What a Teams Rooms licence IS: every catalogue part number whose display name says Teams Rooms, read off the catalogue and never off
        # the scenario's own list.
        $script:o70rJson = Get-Content -LiteralPath (Join-Path $script:o70rRoot 'data\M365SkuData.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $script:o70rRooms = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($entry in $script:o70rJson.skuFriendlyNames.PSObject.Properties) {
            if ([string]$entry.Value -match 'Teams Rooms') { [void]$script:o70rRooms.Add([string]$entry.Name) }
        }

        # One seat as the audit builds it: the REAL Build-UserContext over synthetic lookups, so IsRoomOrEquipment, EffectiveSkuSet and AnnualCost
        # come from product code. $FlatSet and $OffMap are the two switched-off inputs exactly as SkuInventory hands them to the orchestrator
        # (a flat HashSet of plan tokens, and part number -> HashSet), which passes both on to the tenant context.
        function script:New-O70rSeat {
            param(
                [Parameter(Mandatory)][string[]]$Skus,
                [ValidateSet('RoomMailbox', 'UserMailbox')][string]$Mailbox = 'RoomMailbox',
                $FlatSet = $null,
                $OffMap = $null,
                [hashtable]$SkuData = $script:o70rSku
            )
            $isRoom = ($Mailbox -eq 'RoomMailbox')
            $upn = if ($isRoom) { 'room@contoso.com' } else { 'user@contoso.com' }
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
            $inventory.LkpUserObj[$upn] = [pscustomobject]@{ DisplayName = $upn; Department = $(if ($isRoom) { 'Facilities' } else { 'Sales' }); UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = '2020-01-15T00:00:00Z' }
            $inventory.UserLicenseMap[$upn] = ($Skus -join '; ')
            # Statement form: an if-EXPRESSION would enumerate the HashSet into a case-sensitive Object[].
            $inventory.UserDisabledPlansMap[$upn] = @()
            if ($null -ne $FlatSet) { $inventory.UserDisabledPlansMap[$upn] = $FlatSet }
            if ($null -ne $OffMap) { $inventory.UserLicenseOffTokensMap = @{ $upn = $OffMap } }
            $inventory.LkpMailboxType[$upn] = $Mailbox
            $inventory.LkpSignIn[$upn] = @{ lastSignInDateTime = '2026-11-01T00:00:00Z'; lastNonInteractiveSignInDateTime = '2026-11-01T00:00:00Z' }
            $lookups = @{ ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
            $lookups.ActiveUser[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' }
            $lookups.Email[$upn] = if ($isRoom) { [pscustomobject]@{ 'Send Count' = 0; 'Receive Count' = 0; 'Read Count' = 0 } } else { [pscustomobject]@{ 'Send Count' = 25; 'Receive Count' = 120; 'Read Count' = 90 } }
            $lookups.Mailbox[$upn] = [pscustomobject]@{ 'Storage Used (Byte)' = (10 * 1MB); 'Item Count' = 10; 'Has Archive' = 'False' }
            $tenant = @{
                SkuData = $SkuData; AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
                ReportPeriod = 'D90'; InactiveSignInDays = 90; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
                ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
                UserDisabledPlansMap = $inventory.UserDisabledPlansMap; Lookups = $lookups; ExoConnected = $true; ExoDataPopulated = $true
            }
            # A run has the per-license map, empty where no plan is off: without it no license that stays is shown to keep the telephone service (finding 32).
            $tenant.UserLicenseOffTokensMap = if ($inventory.ContainsKey('UserLicenseOffTokensMap')) { $inventory.UserLicenseOffTokensMap } else { @{} }
            $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -EntraData $entra -ExoData $exo -SkuData $SkuData -Thresholds $thresholds -Now $script:o70rNow
            if ($null -eq $ctx) { throw "Build-UserContext returned no context for $upn" }
            if ([bool]$ctx.IsRoomOrEquipment -ne $isRoom) { throw "the seat is not a ${Mailbox} -- IsRoomOrEquipment reads $($ctx.IsRoomOrEquipment)" }
            return @{ Ctx = $ctx; Tenant = $tenant; Inventory = $inventory }
        }
        # 070 alone: only the DUPLICATE scenario. A scenario that threw would read as "no card", so a thrown scenario fails the run here.
        function script:Invoke-O70rAlone {
            param($Seat)
            Reset-ScenarioErrorTotal
            $recs = @(Invoke-Scenarios -Scenarios $script:o70rDuplicate -Context $Seat.Ctx -TenantContext $Seat.Tenant)
            if ((Get-ScenarioErrorTotal) -gt 0) { throw 'scenario 070 threw on this seat, which would read as no card' }
            return @{ Recs = $recs }
        }
        # The whole scenario set in its real order, then the real row and the real proposal.
        function script:Invoke-O70rSet {
            param($Seat)
            Reset-ScenarioErrorTotal
            $recs = @(Invoke-Scenarios -Scenarios $script:o70rScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
            if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat, which would read as no card' }
            $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
            $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:o70rActions -SkuData $script:o70rSku -Config @{ HourlyRateEUR = [decimal]125 }
            return @{ Recs = $recs; Row = $row; Plan = $plan }
        }
        # Every part number any card stamps in Metadata.FlaggedSkus. The leading comma keeps an empty or one-item result an array.
        function script:Get-O70rFlagged {
            param($Recs)
            $found = [System.Collections.Generic.List[string]]::new()
            foreach ($rec in @($Recs)) {
                if ($rec.Metadata -and $rec.Metadata.ContainsKey('FlaggedSkus')) { foreach ($flaggedSku in @($rec.Metadata['FlaggedSkus'])) { $found.Add([string]$flaggedSku) } }
            }
            return , $found.ToArray()
        }
        function script:Get-O70rAnnual {
            param([string]$Sku)
            return [math]::Round([decimal](Get-SkuMonthlyPrice $Sku) * 12, 2)
        }
        # The DUPLICATE or DUPLICATE_REVIEW cards of a result, and their text for a failure message.
        function script:Get-O70rDuplicates {
            param($Recs)
            return , @($Recs | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') })
        }
        function script:Get-O70rTexts {
            param($Recs)
            return (@($Recs | ForEach-Object { $_.Text }) -join ' | ')
        }
        # No card of any tag puts a Teams Rooms licence forward: the room keeps the licence that makes it a room.
        function script:Assert-O70rNoRoomsClaim {
            param($Recs, [string]$Where)
            $claimed = Get-O70rFlagged $Recs
            $roomsClaimed = @($claimed | Where-Object { $script:o70rRooms.Contains($_) })
            $roomsClaimed.Count | Should -Be 0 -Because "no card may put a Teams Rooms licence forward ($Where): $($roomsClaimed -join ', ') -- $(Get-O70rTexts $Recs)"
        }
        # The row and the proposal of one run, the money claim in one place. Typed zeros: a money column is asserted present and a [decimal]
        # before its value, because [decimal]$x | Should -Be 0 passes on a blank or missing cell.
        function script:Assert-O70rBooked {
            param($Run, [decimal]$Amount, [string]$Breakdown, [string]$PackageTag)
            $column = 'Estimated Annual Savings (EUR)'
            $Run.Row.PSObject.Properties[$column] | Should -Not -BeNullOrEmpty -Because "the row carries the '$column' column"
            $Run.Row.$column | Should -BeOfType ([decimal])
            $Run.Row.$column | Should -Be $Amount -Because "the row books $($Run.Row.$column) as '$($Run.Row.'Savings Breakdown')'"
            $Run.Row.'Savings Breakdown' | Should -BeExactly $Breakdown
            $Run.Plan.Totals.SavingsEUR | Should -BeOfType ([decimal])
            $Run.Plan.Totals.SavingsEUR | Should -Be $Amount -Because 'the proposal total follows the row'
            $moneyPackages = @($Run.Plan.Phases | ForEach-Object { $_.Packages } | Where-Object { [decimal]$_.SavingsEUR -gt 0 })
            $moneyPackages.Count | Should -Be 1 -Because 'exactly one package carries money'
            (@($moneyPackages[0].Tags) -join ',') | Should -BeExactly $PackageTag
            $moneyPackages[0].SavingsEUR | Should -BeOfType ([decimal])
            $moneyPackages[0].SavingsEUR | Should -Be $Amount
            @($Run.Plan.Unplanned).Count | Should -Be 0 -Because 'nothing is stranded in the Unplanned appendix'
        }
        # A room holding one Teams Rooms licence beside Microsoft 365 E5, both priced: 160 books the E5 suite (a user suite is not authorized on a
        # room device) and 070 books nothing -- the row, the card set and the proposal all say so. Used by B, B2 and B4.
        function script:Assert-O70rRoomBooksOnlyE5 {
            param([string[]]$Skus)
            $e5Annual = Get-O70rAnnual 'SPE_E5'
            $e5Annual | Should -Be (732.48d) -Because '61.04 x 12, derived from the live price map'
            foreach ($sku in $Skus) { [decimal](Get-SkuMonthlyPrice $sku) | Should -BeGreaterThan 0 -Because "$sku is priced, so this is an entitlement defect and not a missing-price one" }
            $run = Invoke-O70rSet (New-O70rSeat -Skus $Skus)
            Assert-O70rBooked -Run $run -Amount $e5Annual -Breakdown 'ROOM_EQUIPMENT=732.48' -PackageTag 'ROOM_EQUIPMENT'
            Assert-O70rNoRoomsClaim -Recs $run.Recs -Where ($Skus -join ' + ')
            (Get-O70rDuplicates $run.Recs).Count | Should -Be 0 -Because "no DUPLICATE or DUPLICATE_REVIEW card on this room: $(Get-O70rTexts $run.Recs)"
            $roomCards = @($run.Recs | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' })
            $roomCards.Count | Should -Be 1
            $roomCards[0].Savings | Should -Be $e5Annual
            $roomCards[0].Confidence | Should -BeExactly 'High'
            ((Get-O70rFlagged $roomCards) -join ',') | Should -BeExactly 'SPE_E5'
        }
        # The two switched-off maps a real run builds, from SkuInventory's OWN helpers: $OffSku holds a plan for each of $OffTokens, all switched
        # off, and the plan names equal the catalogue tokens (MCOEV, MCOMEETADV, INTUNE_A and AAD_PREMIUM are those plans' Graph names too).
        function script:Get-O70rOffMaps {
            param([string[]]$Skus, [string]$OffSku, [string[]]$OffTokens)
            $plansBySku = @{}; $partBySku = @{}; $assigned = [System.Collections.Generic.List[hashtable]]::new(); $names = [System.Collections.Generic.List[string]]::new()
            foreach ($sku in $Skus) {
                $isOff = ($sku -eq $OffSku)
                $planObjects = @(if ($isOff) { foreach ($token in $OffTokens) { [pscustomobject]@{ ServicePlanId = "plan-$token"; ServicePlanName = $token } } })
                $plansBySku[$sku] = $planObjects
                $partBySku[$sku] = $sku
                $assigned.Add(@{ skuId = $sku; disabledPlans = @(if ($isOff) { foreach ($token in $OffTokens) { "plan-$token" } }) })
                foreach ($planObject in $planObjects) { $names.Add($planObject.ServicePlanName) }
            }
            $module = $script:o70rInventoryModule
            $planToId = & $module { param($namesArg, $suiteArg) Get-LoaPlanNameToStringIdMap -ServicePlanNames $namesArg -SuiteIncludes $suiteArg } $names.ToArray() $script:o70rSku.SuiteIncludes
            $offMap = & $module { param($assignedArg, $plansArg, $mapArg, $partsArg, $suiteArg) Get-LoaUserLicenseOffTokenMap -AssignedLicenses $assignedArg -SkuIdToServicePlans $plansArg -PlanNameToStringId $mapArg -SkuIdToPartNumber $partsArg -SuiteIncludes $suiteArg } $assigned.ToArray() $plansBySku $planToId $partBySku $script:o70rSku.SuiteIncludes
            $flatSet = & $module { param($assignedArg, $plansArg, $mapArg, $partsArg, $suiteArg) Get-LoaUserDisabledPlanSet -AssignedLicenses $assignedArg -SkuIdToServicePlans $plansArg -PlanNameToStringId $mapArg -SkuIdToPartNumber $partsArg -SuiteIncludes $suiteArg } $assigned.ToArray() $plansBySku $planToId $partBySku $script:o70rSku.SuiteIncludes
            return @{ OffMap = $offMap; Flat = $flatSet }
        }
        # A deep copy of a catalogue: hashtables, generic dictionaries, HashSets and arrays are copied (comparers kept); anything else is a
        # value or a string and is shared. A test that changes a catalogue changes its OWN copy.
        function script:Copy-O70rValue {
            param($Value)
            if ($null -eq $Value -or $Value -is [string]) { return $Value }
            if ($Value -is [hashtable]) {
                $copy = @{}
                foreach ($key in @($Value.Keys)) { $copy[$key] = Copy-O70rValue -Value $Value[$key] }
                return $copy
            }
            $valueType = $Value.GetType()
            if ($valueType.IsGenericType -and ($valueType.GetGenericTypeDefinition() -eq [System.Collections.Generic.HashSet`1] -or $valueType.GetGenericTypeDefinition() -eq [System.Collections.Generic.Dictionary`2])) {
                return , [System.Activator]::CreateInstance($valueType, @($Value, $Value.Comparer))
            }
            if ($Value -is [array]) { return , @(foreach ($item in $Value) { Copy-O70rValue -Value $item }) }
            return $Value
        }
        # What scenario 070's source holds, read through the parser (the parse must be clean): every string constant that is a catalogue Teams Rooms part number (since the
        # 2026-11-21 owner ruling the one set lives in Helpers, so there must be none here) and every call to Helpers' Test-SkuIsTeamsRoomsLicense (the guard's two halves).
        function script:Get-O70rSourcePins {
            $path = Join-Path $script:o70rRoot 'scenarios\070-DuplicateDetection.ps1'
            $tokens = $null; $parseErrors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$parseErrors)
            @($parseErrors).Count | Should -Be 0 -Because 'the scenario file parses without errors'
            $roomsConstants = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $script:o70rRooms.Contains([string]$node.Value) }, $true) |
                    ForEach-Object { [string]$_.Value })
            $predicateCalls = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Test-SkuIsTeamsRoomsLicense' }, $true))
            return @{ RoomsConstants = $roomsConstants; PredicateCalls = $predicateCalls.Count }
        }
        # What Helpers' one set holds, read through the parser (the parse must be clean): the literal assigned to $script:TeamsRoomsLicenseSkus -- exactly one assignment, whose
        # right-hand side holds exactly one @( ... ) list. Returns the string constants of that list in file order and the number of elements the list has (equal when every element
        # is a constant, so an entry that is a variable or an expression cannot hide). Only the list's own quoted constants: ::new and [StringComparer]::OrdinalIgnoreCase are bare
        # words outside it.
        function script:Get-O70rSetLiteral {
            $path = Join-Path $script:o70rRoot 'modules\Helpers.psm1'
            $tokens = $null; $parseErrors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$parseErrors)
            @($parseErrors).Count | Should -Be 0 -Because 'Helpers parses without errors'
            $assignments = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $node.Left.VariablePath.UserPath -eq 'script:TeamsRoomsLicenseSkus' }, $true))
            $assignments.Count | Should -Be 1 -Because 'Helpers assigns $script:TeamsRoomsLicenseSkus exactly once'
            $lists = @($assignments[0].Right.FindAll({ param($node) $node -is [System.Management.Automation.Language.ArrayExpressionAst] }, $true))
            $lists.Count | Should -Be 1 -Because 'the set is built from exactly one @( ... ) list of part numbers'
            $literals = @($lists[0].FindAll({ param($node) $node -is [System.Management.Automation.Language.ArrayLiteralAst] }, $true))
            $literals.Count | Should -Be 1 -Because 'the list is one comma-separated literal'
            $constants = @($lists[0].FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { [string]$_.Value })
            return @{ Constants = $constants; ElementCount = $literals[0].Elements.Count }
        }
    }

    # ---- Controls: what 070 already did, and must keep doing ------------------------------------------------------------------------------

    It 'C1: a Rooms licence beside Microsoft 365 E3 on a room is not a duplicate, and 160 books the E3 suite (control)' {
        $e3Annual = Get-O70rAnnual 'SPE_E3'
        $e3Annual | Should -Be (476.04d) -Because '39.67 x 12, derived from the live price map'
        $run = Invoke-O70rSet (New-O70rSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'SPE_E3'))
        (Get-O70rDuplicates $run.Recs).Count | Should -Be 0 -Because 'Microsoft 365 E3 does not carry the Rooms plans'
        $roomCards = @($run.Recs | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' })
        $roomCards.Count | Should -Be 1
        $roomCards[0].Savings | Should -Be $e3Annual
        ((Get-O70rFlagged $roomCards) -join ',') | Should -BeExactly 'SPE_E3'
        Assert-O70rBooked -Run $run -Amount $e3Annual -Breakdown 'ROOM_EQUIPMENT=476.04' -PackageTag 'ROOM_EQUIPMENT'
    }

    It 'C2: a Rooms licence still PROVIDES -- Entra ID P1 beside Teams Rooms Pro on a room is put forward (control)' {
        $p1Annual = Get-O70rAnnual 'AAD_PREMIUM'
        $p1Annual | Should -Be (76.92d) -Because '6.41 x 12, derived from the live price map'
        $run = Invoke-O70rAlone (New-O70rSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'AAD_PREMIUM'))
        $dups = Get-O70rDuplicates $run.Recs
        $dups.Count | Should -Be 1 -Because 'the Rooms row carries Entra ID P1, so a standalone P1 beside it is redundant'
        $dups[0].Tag | Should -BeExactly 'DUPLICATE'
        $dups[0].Confidence | Should -BeExactly 'High'
        ((Get-O70rFlagged $dups) -join ',') | Should -BeExactly 'AAD_PREMIUM'
        $dups[0].Savings | Should -Be $p1Annual
        $expected = "Redundant with suite: $(Resolve-SkuFriendlyName 'AAD_PREMIUM') (included in $(Resolve-SkuFriendlyName 'Microsoft_Teams_Rooms_Pro')). The redundant SKU(s) may be candidates for removal. Annual overlap cost: $([char]0x20AC)$($p1Annual.ToString('N2', [cultureinfo]::InvariantCulture))."
        $dups[0].Text | Should -BeExactly $expected
        $dups[0].Text | Should -Match 'Microsoft Entra ID P1 \(included in Microsoft Teams Rooms Pro\)'
    }

    It 'C4: an ordinary user keeps the ordinary detection -- Entra ID P2 beside Microsoft 365 E5 is put forward (control)' {
        $p2Annual = Get-O70rAnnual 'AAD_PREMIUM_P2'
        $p2Annual | Should -Be (109.68d) -Because '9.14 x 12, derived from the live price map'
        $seat = New-O70rSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') -Mailbox UserMailbox
        $run = Invoke-O70rAlone $seat
        $dups = Get-O70rDuplicates $run.Recs
        $dups.Count | Should -Be 1
        $dups[0].Tag | Should -BeExactly 'DUPLICATE'
        ((Get-O70rFlagged $dups) -join ',') | Should -BeExactly 'AAD_PREMIUM_P2'
        $dups[0].Savings | Should -Be $p2Annual
        $dups[0].Text | Should -Match 'Microsoft Entra ID P2 \(included in Microsoft 365 E5\)'
    }

    It 'C5: RE-PINNED 2026-11-21 -- the legacy Teams Rooms Premium beside Teams Rooms Pro is a possible transition, not a duplicate' {
        # RE-PINNED (owner ruling of 2026-11-21, follow-up 3 of the Teams Rooms rulings). BEFORE: this test was the control for the half of the rule that lets one Rooms licence be compared with
        # another, and pinned "Teams Rooms Pro (fully covered by Teams Rooms Premium)" at 416.40, High (34.70 x 12): the legacy Premium has Rooms Pro's row and no price, so it could only be the
        # provider. AFTER: Microsoft lets a legacy Teams Rooms licence run until its subscription ends and an overlap is expected while rooms move to the current licence, so when both are assigned
        # 070 neither recommends removing Pro because the Premium appears to cover it nor reverses it and books the Premium as waste: the pair is never a duplicate, in either direction, and the
        # account gets ONE Savings-0 review note (DUPLICATE_NOTE, Review, Tier 2) to confirm when the legacy subscription expires and whether the move is complete. The other half of the old control
        # -- a Rooms licence is still compared with another that is not the legacy Premium -- is pinned in tests/RoomsFollowups070.Tests.ps1 (A13: Pro with its Entra ID P1 plan switched off beside
        # Teams Rooms Standard is fully covered by it, 416.40), and so is the whole transition rule (both mailbox kinds, both assignment orders, the held path, the text).
        (Get-SkuMonthlyPrice 'MTR_PREM') | Should -Be ([decimal]0) -Because 'Teams Rooms Premium has no price row, so it can only be the provider'
        $run = Invoke-O70rAlone (New-O70rSeat -Skus @('MTR_PREM', 'Microsoft_Teams_Rooms_Pro'))
        (Get-O70rDuplicates $run.Recs).Count | Should -Be 0 -Because "the pair is never a duplicate: $(Get-O70rTexts $run.Recs)"
        ((Get-O70rFlagged $run.Recs) -join ',') | Should -BeExactly '' -Because 'no card stamps either Rooms licence'
        $notes = @($run.Recs | Where-Object { $_.Tag -eq 'DUPLICATE_NOTE' })
        $notes.Count | Should -Be 1 -Because 'the account gets one review note'
        $notes[0].Savings | Should -BeOfType ([decimal])
        $notes[0].Savings | Should -Be ([decimal]0)
        $notes[0].Confidence | Should -BeExactly 'Review'
        $notes[0].Tier | Should -Be 2
        $notes[0].Text | Should -Match 'Review possible Teams Rooms license transition'
    }

    # ---- The defect and its variants ------------------------------------------------------------------------------------------------------

    It 'B: the modern room -- Teams Rooms Pro beside Microsoft 365 E5 books only the E5 suite (the decisive regression)' {
        Assert-O70rRoomBooksOnlyE5 -Skus @('Microsoft_Teams_Rooms_Pro', 'SPE_E5')
    }

    It 'A: the original room -- Teams Rooms Standard with Visio and Microsoft 365 E5 with Calling Minutes is not called redundant' {
        $visioAnnual = Get-O70rAnnual 'VISIOCLIENT'
        $visioAnnual | Should -Be ([decimal]156.00) -Because '13.00 x 12, derived from the live price map'
        $run = Invoke-O70rSet (New-O70rSeat -Skus @('MEETING_ROOM', 'VISIOCLIENT', 'SPE_E5_CALLINGMINUTES'))
        Assert-O70rBooked -Run $run -Amount $visioAnnual -Breakdown 'NON_HUMAN_ADDON=156.00' -PackageTag 'NON_HUMAN_ADDON'
        Assert-O70rNoRoomsClaim -Recs $run.Recs -Where 'the original room'
        (Get-O70rDuplicates $run.Recs).Count | Should -Be 0 -Because "no DUPLICATE or DUPLICATE_REVIEW card on this room: $(Get-O70rTexts $run.Recs)"
        @($run.Recs | Where-Object { $_.Text -match 'Teams Rooms Standard \((fully covered|covered|included)' }).Count | Should -Be 0 -Because 'no card says Teams Rooms Standard is covered by or included in the suite'
        $addOns = @($run.Recs | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' })
        $addOns.Count | Should -Be 1
        $addOns[0].Savings | Should -Be $visioAnnual
        ((Get-O70rFlagged $addOns) -join ',') | Should -BeExactly 'VISIOCLIENT'
        $roomCards = @($run.Recs | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' })
        $roomCards.Count | Should -Be 1
        $roomCards[0].Savings | Should -Be ([decimal]0)
        $roomCards[0].Confidence | Should -BeExactly 'Review'
        $roomCards[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'the unpriced suite is named in the text and stamped nowhere'
        $roomCards[0].Text | Should -Match 'also carries Microsoft 365 E5 with Calling Minutes'
    }

    It 'A2: the suite''s price state does not matter (<State>): Teams Rooms Standard is not put forward, a valid duplicate beside it is' -ForEach @(
        @{ State = 'no price row'; Mode = 'none' }
        @{ State = 'an explicit 0.00 row'; Mode = 'zero' }
        @{ State = 'a positive price, SPE_E5''s'; Mode = 'positive' }
    ) {
        $prices = $script:o70rSku.MonthlyPrices
        $prices.ContainsKey('SPE_E5_CALLINGMINUTES') | Should -BeFalse -Because 'precondition: the real catalogue has no price row for Microsoft 365 E5 with Calling Minutes'
        try {
            if ($Mode -eq 'zero') { $prices['SPE_E5_CALLINGMINUTES'] = [decimal]0 }
            if ($Mode -eq 'positive') { $prices['SPE_E5_CALLINGMINUTES'] = [decimal](Get-SkuMonthlyPrice 'SPE_E5') }
            $run = Invoke-O70rAlone (New-O70rSeat -Skus @('MEETING_ROOM', 'VISIOCLIENT', 'SPE_E5_CALLINGMINUTES'))
            $twin = Invoke-O70rAlone (New-O70rSeat -Skus @('MEETING_ROOM', 'VISIOCLIENT', 'SPE_E5_CALLINGMINUTES', 'AAD_PREMIUM'))
        } finally {
            [void]$prices.Remove('SPE_E5_CALLINGMINUTES')
        }
        $prices.ContainsKey('SPE_E5_CALLINGMINUTES') | Should -BeFalse -Because 'the price state is restored'
        $flagged = Get-O70rFlagged $run.Recs
        ($flagged -contains 'MEETING_ROOM') | Should -BeFalse -Because "070 must not put the Rooms licence forward whatever the suite costs: $(Get-O70rTexts $run.Recs)"
        $run.Recs.Count | Should -Be 0
        # The twin proves 070 ran and read the suite live in this price state: the P1 beside it is still put forward, the Rooms licence is not.
        ((Get-O70rFlagged $twin.Recs) -join ',') | Should -BeExactly 'AAD_PREMIUM'
        $twin.Recs[0].Savings | Should -Be (Get-O70rAnnual 'AAD_PREMIUM')
    }

    It 'B2: the order of the two licences does not matter (<Order>)' -ForEach @(
        @{ Order = 'Teams Rooms Pro first'; Skus = @('Microsoft_Teams_Rooms_Pro', 'SPE_E5') }
        @{ Order = 'Microsoft 365 E5 first'; Skus = @('SPE_E5', 'Microsoft_Teams_Rooms_Pro') }
    ) {
        Assert-O70rRoomBooksOnlyE5 -Skus $Skus
    }

    It 'B3: Learn''s executive case -- an ordinary user mailbox holding Teams Rooms Pro and Microsoft 365 E5 is not called redundant' {
        $seat = New-O70rSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'SPE_E5') -Mailbox UserMailbox
        $seat.Ctx.IsRoomOrEquipment | Should -BeFalse -Because 'an ordinary enabled user mailbox, not a room'
        $run = Invoke-O70rAlone $seat
        $flagged = Get-O70rFlagged $run.Recs
        ($flagged -contains 'Microsoft_Teams_Rooms_Pro') | Should -BeFalse -Because "an executive who signs in to a Rooms device needs Teams Rooms Pro on that account as well, whatever the mailbox: $(Get-O70rTexts $run.Recs)"
        $run.Recs.Count | Should -Be 0
        # The twin proves 070 ran on a user mailbox and still puts forward what the suite really duplicates.
        $twin = Invoke-O70rAlone (New-O70rSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'SPE_E5', 'AAD_PREMIUM') -Mailbox UserMailbox)
        ((Get-O70rFlagged $twin.Recs) -join ',') | Should -BeExactly 'AAD_PREMIUM'
        $twin.Recs[0].Savings | Should -Be (Get-O70rAnnual 'AAD_PREMIUM')
    }

    It 'B4: the legacy room -- Teams Rooms Standard beside Microsoft 365 E5 books only the E5 suite' {
        Assert-O70rRoomBooksOnlyE5 -Skus @('MEETING_ROOM', 'SPE_E5')
    }

    It 'B5: a Rooms licence with every plan of its row switched off beside <Suite> (<Path>) is not put forward by the all-plans-disabled arm' -ForEach @(
        @{ Suite = 'SPE_E3'; Path = 'the per-licence map and the flat set, as a real run supplies them'; PerLicence = $true }
        @{ Suite = 'SPE_E3'; Path = 'the flat set alone, as an inventory from before the per-licence map supplies it'; PerLicence = $false }
        @{ Suite = 'SPE_E5'; Path = 'the per-licence map and the flat set, as a real run supplies them'; PerLicence = $true }
        @{ Suite = 'SPE_E5'; Path = 'the flat set alone, as an inventory from before the per-licence map supplies it'; PerLicence = $false }
    ) {
        $rowTokens = @($script:o70rSku.SuiteIncludes['Microsoft_Teams_Rooms_Pro'])
        $rowTokens.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the Teams Rooms Pro row names plans to switch off'
        $skus = @('Microsoft_Teams_Rooms_Pro', $Suite)
        $maps = Get-O70rOffMaps -Skus $skus -OffSku 'Microsoft_Teams_Rooms_Pro' -OffTokens $rowTokens
        # non-vacuity: SkuInventory's own maps record EVERY plan of the row as switched off on the Rooms licence, so the licence has no live plan left
        ($maps.Flat -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue -Because 'the inventory builds the flat set as a case-insensitive HashSet, and the seat must carry exactly that'
        ($maps.OffMap['Microsoft_Teams_Rooms_Pro'] -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue -Because 'the per-licence entry is a HashSet too'
        foreach ($token in $rowTokens) {
            $maps.Flat.Contains($token) | Should -BeTrue -Because "the flat set records $token as switched off"
            $maps.OffMap['Microsoft_Teams_Rooms_Pro'].Contains($token) | Should -BeTrue -Because "the per-licence map records $token as switched off on the Rooms licence"
        }
        $offMapForSeat = $null
        if ($PerLicence) { $offMapForSeat = $maps.OffMap }
        $run = Invoke-O70rAlone (New-O70rSeat -Skus $skus -FlatSet $maps.Flat -OffMap $offMapForSeat)
        $flagged = Get-O70rFlagged $run.Recs
        ($flagged -contains 'Microsoft_Teams_Rooms_Pro') | Should -BeFalse -Because "070 must not put the Rooms licence forward as 'all of its service plans are disabled': $(Get-O70rTexts $run.Recs)"
        (Get-O70rDuplicates $run.Recs).Count | Should -Be 0
    }

    It 'B6: Pass 1 by position (SYNTHETIC catalogue) -- a coverage alias that Microsoft 365 E5 carries does not put a Rooms licence forward' {
        # On the REAL catalogue Pass 1 cannot reach a Rooms licence: no row and no coverage alias names a Teams Rooms part number, and no Teams
        # Rooms part number has a coverage alias. The guard therefore has to sit above Pass 1 by position, which only a synthetic alias can show.
        $script:o70rRooms.Count | Should -Be 12 -Because 'non-vacuity: the catalogue names twelve Teams Rooms part numbers'
        $script:o70rSku.SuiteIncludes.Count | Should -BeGreaterThan 50 -Because 'non-vacuity: the catalogue rows loaded'
        $naming = @(foreach ($row in $script:o70rSku.SuiteIncludes.GetEnumerator()) { foreach ($token in @($row.Value)) { if ($script:o70rRooms.Contains([string]$token)) { "suiteIncludes[$($row.Key)] names $token" } } })
        $naming.Count | Should -Be 0 -Because "no catalogue row names a Teams Rooms part number: $($naming -join '; ')"
        $aliased = @(foreach ($alias in $script:o70rSku.SkuCoverageAliases.GetEnumerator()) { if ($script:o70rRooms.Contains([string]$alias.Key) -or $script:o70rRooms.Contains([string]$alias.Value)) { "$($alias.Key) -> $($alias.Value)" } })
        $aliased.Count | Should -Be 0 -Because "no coverage alias is keyed by or points at a Teams Rooms part number: $($aliased -join '; ')"
        # SYNTHETIC from here: a deep copy of the catalogue in which Teams Rooms Pro is covered by a token Microsoft 365 E5's row carries.
        $aliasTarget = 'MCOEV'
        @($script:o70rSku.SuiteIncludes['SPE_E5']) | Should -Contain $aliasTarget -Because 'the alias target is a token Microsoft 365 E5 carries'
        $clone = Copy-O70rValue -Value $script:o70rSku
        $clone.SkuCoverageAliases['Microsoft_Teams_Rooms_Pro'] = $aliasTarget
        $script:o70rSku.SkuCoverageAliases.ContainsKey('Microsoft_Teams_Rooms_Pro') | Should -BeFalse -Because 'the real catalogue is untouched by the synthetic one'
        $run = Invoke-O70rAlone (New-O70rSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'SPE_E5') -SkuData $clone)
        $flagged = Get-O70rFlagged $run.Recs
        ($flagged -contains 'Microsoft_Teams_Rooms_Pro') | Should -BeFalse -Because "a Rooms licence is not put forward through a coverage alias either (Pass 1): $(Get-O70rTexts $run.Recs)"
        $run.Recs.Count | Should -Be 0
        # The twin proves 070 ran on the synthetic catalogue and still puts forward what the suite really duplicates.
        $twin = Invoke-O70rAlone (New-O70rSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'SPE_E5', 'AAD_PREMIUM') -SkuData $clone)
        ((Get-O70rFlagged $twin.Recs) -join ',') | Should -BeExactly 'AAD_PREMIUM'
    }

    It 'B7: a Rooms licence beside Microsoft 365 E5 with its Teams Phone plan switched off (<Path>) is not put forward' -ForEach @(
        @{ Path = 'the per-licence map and the flat set, as a real run supplies them'; PerLicence = $true }
        @{ Path = 'the flat set alone, as an inventory from before the per-licence map supplies it'; PerLicence = $false }
    ) {
        # B5 switches the Rooms licence's OWN plans off; here it is the PROVIDER's plan. MCOEV (Teams Phone), which the Teams Rooms Pro row names, is
        # switched off on Microsoft 365 E5. Before the guard 070 reached the Rooms licence on this seat by two routes: with the per-licence map its held
        # phase (a suite whose own plan is off covers a standalone only once the plan is back on) put it forward at Review as "fully covered by
        # Microsoft 365 E5, whose Microsoft Teams Phone Standard plan is switched off for this user"; read through the flat set alone the same seat was
        # put forward at High. The guard sits above both phases and both passes, so neither route may reopen it.
        $skus = @('Microsoft_Teams_Rooms_Pro', 'SPE_E5')
        @($script:o70rSku.SuiteIncludes['SPE_E5']) | Should -Contain 'MCOEV' -Because 'non-vacuity: Microsoft 365 E5 carries the Teams Phone plan, so switching it off leaves a plan that E5 holds and does not provide'
        @($script:o70rSku.SuiteIncludes['Microsoft_Teams_Rooms_Pro']) | Should -Contain 'MCOEV' -Because 'non-vacuity: the Teams Rooms Pro row names the same plan, so the held path has a plan to wait for'
        $maps = Get-O70rOffMaps -Skus $skus -OffSku 'SPE_E5' -OffTokens @('MCOEV')
        # non-vacuity: SkuInventory's own maps record MCOEV as switched off on Microsoft 365 E5 and nothing switched off on the Rooms licence
        ($maps.Flat -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue -Because 'the inventory builds the flat set as a case-insensitive HashSet, and the seat must carry exactly that'
        ($maps.OffMap['SPE_E5'] -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue -Because 'the per-licence entry is a HashSet too'
        $maps.Flat.Contains('MCOEV') | Should -BeTrue -Because 'the flat set records MCOEV as switched off'
        $maps.OffMap['SPE_E5'].Contains('MCOEV') | Should -BeTrue -Because 'the per-licence map records MCOEV as switched off on Microsoft 365 E5'
        $roomsOff = if ($maps.OffMap.ContainsKey('Microsoft_Teams_Rooms_Pro')) { @($maps.OffMap['Microsoft_Teams_Rooms_Pro']) } else { @() }
        $roomsOff.Count | Should -Be 0 -Because 'the per-licence map records no switched-off plan on the Rooms licence itself (B5 is the case where it has every one off)'
        $offMapForSeat = $null
        if ($PerLicence) { $offMapForSeat = $maps.OffMap }
        $run = Invoke-O70rAlone (New-O70rSeat -Skus $skus -FlatSet $maps.Flat -OffMap $offMapForSeat)
        Assert-O70rNoRoomsClaim -Recs $run.Recs -Where 'the provider''s Teams Phone plan switched off'
        (Get-O70rDuplicates $run.Recs).Count | Should -Be 0 -Because "no DUPLICATE or DUPLICATE_REVIEW card on this room: $(Get-O70rTexts $run.Recs)"
        if ($PerLicence) {
            # The twin proves the held phase is live for this very off-map on a licence that is NOT a Rooms licence: a standalone Teams Phone licence
            # beside the same Microsoft 365 E5 is put forward at Review, the plan to be switched back on first. It has no Rooms licence on its seat
            # because that licence would provide Teams Phone live itself and claim the standalone first, at High. The flat set has one phase and no
            # held path, so there is no twin for it.
            $twin = Invoke-O70rAlone (New-O70rSeat -Skus @('SPE_E5', 'MCOEV') -FlatSet $maps.Flat -OffMap $maps.OffMap)
            $twinCards = Get-O70rDuplicates $twin.Recs
            $twinCards.Count | Should -Be 1 -Because "the held phase puts the standalone Teams Phone licence forward: $(Get-O70rTexts $twin.Recs)"
            $twinCards[0].Tag | Should -BeExactly 'DUPLICATE'
            $twinCards[0].Confidence | Should -BeExactly 'Review' -Because 'the held path is put forward at Review'
            ((Get-O70rFlagged $twinCards) -join ',') | Should -BeExactly 'MCOEV'
            $twinCards[0].Savings | Should -Be (Get-O70rAnnual 'MCOEV')
            $twinCards[0].Text | Should -Match 'whose Microsoft Teams Phone Standard plan is switched off for this user'
        }
    }

    It 'B8: Pass 1 for a Rooms spelling with no catalogue row (SYNTHETIC catalogue) -- a coverage alias that Microsoft 365 E5 carries does not put it forward' {
        # B6 reaches Pass 1 through a Rooms spelling that HAS a catalogue row. Microsoft Teams Rooms Pro without Audio Conferencing is a Rooms spelling
        # with a price and NO row: it can never be a provider or a Pass 2 child, so only Pass 1 (a coverage alias, or a parent row that names it) can
        # reach it, and a guard that asked for a catalogue row first would let exactly this spelling through. The real catalogue has neither (B6
        # asserts both), so the alias below is SYNTHETIC.
        $roomsSpelling = 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing'
        $script:o70rRooms.Contains($roomsSpelling) | Should -BeTrue -Because 'non-vacuity: the catalogue names it a Teams Rooms part number'
        [decimal](Get-SkuMonthlyPrice $roomsSpelling) | Should -BeGreaterThan 0 -Because 'non-vacuity: it is priced, so Pass 1 can reach it'
        $script:o70rSku.SuiteIncludes.ContainsKey($roomsSpelling) | Should -BeFalse -Because 'non-vacuity: it has no catalogue row'
        # SYNTHETIC from here: a deep copy of the catalogue in which that spelling is covered by a token Microsoft 365 E5's row carries.
        $aliasTarget = 'MCOEV'
        @($script:o70rSku.SuiteIncludes['SPE_E5']) | Should -Contain $aliasTarget -Because 'the alias target is a token Microsoft 365 E5 carries'
        $clone = Copy-O70rValue -Value $script:o70rSku
        $clone.SkuCoverageAliases[$roomsSpelling] = $aliasTarget
        $script:o70rSku.SkuCoverageAliases.ContainsKey($roomsSpelling) | Should -BeFalse -Because 'the real catalogue is untouched by the synthetic one'
        $run = Invoke-O70rAlone (New-O70rSeat -Skus @($roomsSpelling, 'SPE_E5') -SkuData $clone)
        $flagged = Get-O70rFlagged $run.Recs
        ($flagged -contains $roomsSpelling) | Should -BeFalse -Because "a Rooms spelling without a catalogue row is not put forward through a coverage alias either (Pass 1): $(Get-O70rTexts $run.Recs)"
        $run.Recs.Count | Should -Be 0
        # The twin proves 070 ran on the synthetic catalogue and still puts forward what the suite really duplicates.
        $twin = Invoke-O70rAlone (New-O70rSeat -Skus @($roomsSpelling, 'SPE_E5', 'AAD_PREMIUM') -SkuData $clone)
        ((Get-O70rFlagged $twin.Recs) -join ',') | Should -BeExactly 'AAD_PREMIUM'
    }

    It 'C3: a valid duplicate on the same seat survives -- Entra ID P1 beside Microsoft 365 E5 is put forward and the Rooms licence is not' {
        $p1Annual = Get-O70rAnnual 'AAD_PREMIUM'
        $p1Annual | Should -Be (76.92d) -Because '6.41 x 12, derived from the live price map'
        $run = Invoke-O70rAlone (New-O70rSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'SPE_E5', 'AAD_PREMIUM'))
        $dups = Get-O70rDuplicates $run.Recs
        $dups.Count | Should -Be 1 -Because '070 fires on the valid duplicate'
        ((Get-O70rFlagged $dups) -join ',') | Should -BeExactly 'AAD_PREMIUM' -Because "the Rooms licence is not put forward beside it: $(Get-O70rTexts $run.Recs)"
        $dups[0].Savings | Should -Be $p1Annual
        $dups[0].Text | Should -Not -Match 'Teams Rooms'
        $expected = "Redundant with suite: $(Resolve-SkuFriendlyName 'AAD_PREMIUM') (included in $(Resolve-SkuFriendlyName 'SPE_E5')). The redundant SKU(s) may be candidates for removal. Annual overlap cost: $([char]0x20AC)$($p1Annual.ToString('N2', [cultureinfo]::InvariantCulture))."
        $dups[0].Text | Should -BeExactly $expected
    }

    # ---- The closed class ---------------------------------------------------------------------------------------------------------------

    It 'D: the closed class -- Helpers'' one set (its literal and Test-SkuIsTeamsRoomsLicense) is exactly the twelve catalogue Teams Rooms part numbers and no Teams Shared Devices spelling, and 070 keeps no list of its own' {
        # RE-PINNED 2026-11-21 (owner ruling: a Teams Rooms licence is a device licence, so the readers of "what still supplies this to the person" skip it too). The set moved
        # out of this scenario into Helpers so that 070 and those readers ask ONE question, and D pins it three ways. (1) The set's LITERAL, read off Helpers' syntax tree (the
        # assignment to $script:TeamsRoomsLicenseSkus): exactly twelve string constants, no duplicate, equal to the catalogue part numbers whose display name says Teams Rooms, so an
        # entry the catalogue does not name, a duplicate, a missing name or a renamed one fails. (2) The PREDICATE itself, behaviourally, about EVERY part number the catalogue names:
        # true for the twelve, false for the three Teams Shared Devices spellings. (3) Scenario 070's side, by its syntax tree: no list left in 070, and exactly the guard's two
        # calls. Before the move D read the twelve names off 070's own assignment through the parser; (1) is that read, at the set's new home.
        $catalogueRooms = @($script:o70rRooms | Sort-Object)
        $catalogueRooms.Count | Should -Be 12 -Because 'non-vacuity: the catalogue names twelve Teams Rooms part numbers (a thirteenth must join the set)'
        # (1) the literal. A part number the catalogue does not name (added in advance) changes no answer about a catalogue part number, and a duplicate changes none at all (the
        # HashSet collapses it), so the predicate checks below cannot see either; the literal can.
        $literal = Get-O70rSetLiteral
        $literalCount = @($literal.Constants).Count
        $literal.ElementCount | Should -Be 12 -Because 'the set literal has twelve elements'
        $literalCount | Should -Be 12 -Because "and every element is a string constant: $(@($literal.Constants) -join ', ')"
        $distinctNames = [System.Collections.Generic.HashSet[string]]::new([string[]]@($literal.Constants), [StringComparer]::OrdinalIgnoreCase)
        $distinctNames.Count | Should -Be $literalCount -Because "no part number is listed twice: $(@($literal.Constants) -join ', ')"
        ((@($literal.Constants) | Sort-Object) -join ',') | Should -BeExactly ($catalogueRooms -join ',') -Because 'the literal is exactly the catalogue part numbers whose display name says Teams Rooms, with no entry the catalogue does not name'
        # (2) the predicate, about every part number the catalogue names.
        $allNames = @($script:o70rJson.skuFriendlyNames.PSObject.Properties | ForEach-Object { [string]$_.Name })
        $allNames.Count | Should -BeGreaterThan 600 -Because 'non-vacuity: every part number the catalogue names is asked'
        $predicateTrue = @($allNames | Where-Object { Test-SkuIsTeamsRoomsLicense -Sku $_ } | Sort-Object)
        $predicateTrue.Count | Should -Be 12 -Because 'the predicate is true for twelve catalogue part numbers'
        ($predicateTrue -join ',') | Should -BeExactly ($catalogueRooms -join ',') -Because 'the predicate is true exactly for the catalogue part numbers whose display name says Teams Rooms'
        foreach ($name in $catalogueRooms) {
            Test-SkuIsTeamsRoomsLicense -Sku $name | Should -BeTrue -Because "$name's display name says Teams Rooms"
        }
        foreach ($shared in @('MCOCAP', 'MCOCAP_FACULTY', 'MCOCAP_GOV')) {
            $script:o70rJson.skuFriendlyNames.PSObject.Properties[$shared] | Should -Not -BeNullOrEmpty -Because "$shared is a catalogue part number"
            [string]$script:o70rJson.skuFriendlyNames.$shared | Should -Match 'Teams Shared Devices' -Because "$shared is Microsoft Teams Shared Devices, a different product"
            Test-SkuIsTeamsRoomsLicense -Sku $shared | Should -BeFalse -Because "$shared is not a Teams Rooms licence"
        }
        # (3) scenario 070's side.
        $pins = Get-O70rSourcePins
        @($pins.RoomsConstants).Count | Should -Be 0 -Because "scenario 070 keeps no list of Teams Rooms part numbers of its own; it asks Helpers: $(@($pins.RoomsConstants) -join ', ')"
        $pins.PredicateCalls | Should -Be 3 -Because 'the guard has two halves, the candidate is a Teams Rooms licence and the provider is not, and each asks the one predicate; the search for the Entra ID P1 base of Microsoft Entra Suite (register item 44) asks it once more, for a user account'
    }
}
