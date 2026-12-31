using module ..\modules\Classes.psm1

# A provider used as cover must survive (2026-11-22, the follow-up to PR #419; owner ruling 2026-11-22).
#
# THE CONFLICT. Scenario 070 (Priority 70) puts a standalone licence forward as "included in <suite>" and stamps the standalone alone. Scenario 160 (Priority 160) then left that
# standalone out of its own list and, on its two BOOKING arms -- the mixed arm (the room holds a Teams Rooms or other room-permitted licence beside non-room licences) and the
# closed-negative arm (no device can sign in) -- booked the removal of the non-room licences, the PROVIDER among them. One card said the standalone is redundant because the suite
# includes it, the next removed the suite: on a room holding Microsoft 365 E5 and a standalone Entra ID P2 the two cards booked the account's whole cost.
#
# THE RULING. The combined plan may book the removal of the standalone on the basis of the suite only when the suite remains and is a valid provider for the beneficiary. If the plan
# removes the suite, either an INDEPENDENT reason removes the standalone, or a DIFFERENT provider that is retained, enabled and appropriately scoped covers it; otherwise the
# standalone is retained or the dependent saving withheld. Invariant: no selected (booked) action relies solely on a provider another selected (booked) action removes.
#
# THE DESIGN (what is pinned). 070 runs first and cannot know what 160 books, and a booked card is not undone, so 070 records what each claim rests on -- Metadata.CoveredBy, claimed
# part number -> provider -- and 160's two booking arms decide, per claimed licence: (a) a different retained licence supplies it (the room oracle; Metadata.CoveredByRetained);
# (b) else the claimed licence is one 160 would put forward on its own premise (Metadata.IndependentOfProvider); (c) else the room is entitled to keep the standalone and only the
# provider was said to cover it, so the two removals are ALTERNATIVES and the better one is booked once -- the provider is handed back and the standalone stays: 160 books its usual sum
# LESS what 070 already puts forward for the standalone (the increment model of 125-GuestReview; Metadata.AlternativeToClaim, NettedPriorClaim), so the row is the better route and never
# the sum of two. Every other arm books nothing and is unchanged.
#
# HOW THE SEATS ARE BUILT. Every seat goes through the REAL Build-UserContext over synthetic contoso lookups, the scenario set runs in its real order (Import-Scenarios /
# Invoke-Scenarios) and the row is the real Build-UserRow; the plan is the real Build-RemediationPlan. The guard tests run scenario 160 alone behind a stub prior card (a scenario
# hashtable) so that each condition on the claim list is reached by itself. An assertion marked (control) passes on the code from before this change: it is there so the change
# cannot satisfy the new tests by deleting what must stay. Figures are typed ([decimal]) before they are compared, and every euro amount in a card is formatted the way the product
# formats it (N2, invariant culture).

$script:rpsHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:rpsInventoryModule = Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -DisableNameChecking -PassThru
    $script:rpsRoot = (Resolve-Path "$PSScriptRoot\..").Path
    # Set again here: a variable assigned at file level during discovery is not visible while the tests run.
    $script:rpsHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)
    $script:rpsNow = [datetime]::new(2026, 11, 21, 0, 0, 0, [System.DateTimeKind]::Utc)
    # Helpers' catalogue and price state is built AFTER the imports; TargetLicense and the engine come after it, so they resolve the SAME initialised Helpers.
    $script:rpsSku = Initialize-SkuData -ScriptRoot $script:rpsRoot -WarningAction SilentlyContinue 6>$null
    Import-Module "$PSScriptRoot\..\modules\TargetLicense.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force -DisableNameChecking
    $script:rpsActions = Import-RemediationActions -Path (Join-Path $script:rpsRoot 'remediation\RemediationActions.json')
    $script:rpsScenarios = @(Import-Scenarios -Path (Join-Path $script:rpsRoot 'scenarios'))
    if ($script:rpsScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:rpsScenarios.Count)" }
    $script:rps160 = @($script:rpsScenarios | Where-Object { $_._SourceFile -like '*160-RoomEquipment.ps1' })
    if ($script:rps160.Count -ne 1) { throw "expected one scenario file 160-RoomEquipment.ps1, found $($script:rps160.Count)" }
    $script:rpsEur = [string][char]0x20AC
    $script:rpsMoneyColumn = 'Estimated Annual Savings (EUR)'
    $script:rpsRuns = @{}

    function script:Format-RpsEuro {
        param([decimal]$Amount)
        return "$($script:rpsEur)$($Amount.ToString('N2', [cultureinfo]::InvariantCulture))"
    }
    # The annual figure of a held licence, as the cards compute it (monthly price x 12, rounded to the cent).
    function script:Get-RpsAnnual {
        param([string[]]$Skus)
        [decimal]$monthly = 0
        foreach ($sku in $Skus) { $monthly += (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $sku)) }
        return [math]::Round($monthly * 12, 2)
    }
    function script:Get-RpsName { param([string]$Sku) return (Resolve-SkuFriendlyName $Sku) }

    # The two switched-off maps a real run builds, from SkuInventory's OWN helpers ($Off: held part number -> the plan tokens switched off on THAT licence).
    function script:Get-RpsOffMaps {
        param([string[]]$Skus, [hashtable]$Off)
        $plansBySku = @{}; $partBySku = @{}; $assigned = [System.Collections.Generic.List[hashtable]]::new(); $names = [System.Collections.Generic.List[string]]::new()
        foreach ($sku in $Skus) {
            $offTokens = if ($Off.ContainsKey($sku)) { @($Off[$sku]) } else { @() }
            $planObjects = @(foreach ($token in $offTokens) { [pscustomobject]@{ ServicePlanId = "plan-$token"; ServicePlanName = $token } })
            $plansBySku[$sku] = $planObjects; $partBySku[$sku] = $sku
            $assigned.Add(@{ skuId = $sku; disabledPlans = @(foreach ($token in $offTokens) { "plan-$token" }) })
            foreach ($planObject in $planObjects) { $names.Add($planObject.ServicePlanName) }
        }
        $module = $script:rpsInventoryModule
        $planToId = & $module { param($namesArg, $suiteArg) Get-LoaPlanNameToStringIdMap -ServicePlanNames $namesArg -SuiteIncludes $suiteArg } $names.ToArray() $script:rpsSku.SuiteIncludes
        $offMap = & $module { param($assignedArg, $plansArg, $mapArg, $partsArg, $suiteArg) Get-LoaUserLicenseOffTokenMap -AssignedLicenses $assignedArg -SkuIdToServicePlans $plansArg -PlanNameToStringId $mapArg -SkuIdToPartNumber $partsArg -SuiteIncludes $suiteArg } $assigned.ToArray() $plansBySku $planToId $partBySku $script:rpsSku.SuiteIncludes
        $flatSet = & $module { param($assignedArg, $plansArg, $mapArg, $partsArg, $suiteArg) Get-LoaUserDisabledPlanSet -AssignedLicenses $assignedArg -SkuIdToServicePlans $plansArg -PlanNameToStringId $mapArg -SkuIdToPartNumber $partsArg -SuiteIncludes $suiteArg } $assigned.ToArray() $plansBySku $planToId $partBySku $script:rpsSku.SuiteIncludes
        foreach ($sku in @($Off.Keys)) {
            foreach ($token in @($Off[$sku])) {
                if (-not $flatSet.Contains($token)) { throw "SkuInventory's flat set does not record $token as switched off" }
                if (-not ($offMap.ContainsKey($sku) -and $offMap[$sku].Contains($token))) { throw "SkuInventory's per-licence map does not record $token as switched off on $sku" }
            }
        }
        return @{ OffMap = $offMap; Flat = $flatSet }
    }

    # One seat as the audit builds it: the REAL Build-UserContext over synthetic lookups. The room states of scenario 160: -Disabled = sign-in blocked (state 1); -NoSignIn with a
    # creation date from May 2020 on = no record ever (state 2a, the closed negative); -NoSignIn with -Created '' = the absence is not provably complete (state 2b, 160 books nothing);
    # a sign-in record = state 3 (160 books nothing). -Hold / -AutoExp / -MailboxMb / -UnknownSize are the mailbox facts 160's entitlement rule reads.
    function script:New-RpsSeat {
        param(
            [Parameter(Mandatory)][string[]]$Skus,
            [ValidateSet('RoomMailbox', 'UserMailbox', 'SharedMailbox', 'EquipmentMailbox')][string]$Mailbox = 'RoomMailbox',
            [switch]$Disabled, [switch]$NoSignIn, [int]$SignInDaysAgo = 20, [string]$Created = '2024-01-15T00:00:00Z',
            [int]$MailboxMb = 1500, [switch]$UnknownSize, [switch]$Hold, [switch]$AutoExp,
            [hashtable]$Off = $null, [switch]$Pstn, [switch]$NoPstn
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
        $inventory.LkpUserObj[$upn] = [pscustomobject]@{ DisplayName = $upn; Department = $(if ($isRoomKind) { 'Facilities' } else { 'Sales' }); UserType = 'Member'; AccountEnabled = (-not $Disabled); CreatedDateTime = $Created }
        $inventory.UserLicenseMap[$upn] = ($Skus -join '; ')
        # Statement form: an if-EXPRESSION would enumerate a HashSet into a case-sensitive Object[].
        $inventory.UserDisabledPlansMap[$upn] = @()
        if ($null -ne $Off) {
            $maps = Get-RpsOffMaps -Skus $Skus -Off $Off
            $inventory.UserDisabledPlansMap[$upn] = $maps.Flat
            $inventory.UserLicenseOffTokensMap = @{ $upn = $maps.OffMap }
        }
        $inventory.LkpMailboxType[$upn] = $Mailbox
        if ($Hold) { $inventory.LkpLitigationHold[$upn] = $true }
        if ($AutoExp) { $inventory.LkpAutoExpandingArchive[$upn] = $true; $inventory.LkpArchiveStatus[$upn] = 'Active' }
        if (-not $NoSignIn) {
            $stamp = $script:rpsNow.AddDays(-$SignInDaysAgo).ToString('yyyy-MM-ddTHH:mm:ssZ')
            $inventory.LkpSignIn[$upn] = @{ lastSignInDateTime = $stamp; lastNonInteractiveSignInDateTime = $stamp }
        }
        $lookups = @{ ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' }
        $lookups.Email[$upn] = if ($isRoomKind) { [pscustomobject]@{ 'Send Count' = 0; 'Receive Count' = 0; 'Read Count' = 0 } } else { [pscustomobject]@{ 'Send Count' = 25; 'Receive Count' = 120; 'Read Count' = 90 } }
        if (-not $UnknownSize) { $lookups.Mailbox[$upn] = [pscustomobject]@{ 'Storage Used (Byte)' = ($MailboxMb * 1MB); 'Item Count' = 10; 'Has Archive' = 'False' } }
        $tenant = @{
            SkuData = $script:rpsSku; AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 90; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10; TenantFamily = 'Enterprise'
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; Lookups = $lookups; ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true
            B2bGuestsCovered = $false
        }
        if ($inventory.ContainsKey('UserLicenseOffTokensMap')) { $tenant.UserLicenseOffTokensMap = $inventory.UserLicenseOffTokensMap }
        # Two complete call logs with no call, and both switched-off maps, are the default: finding 32 holds an E5 removal that has no call evidence. -NoPstn leaves the log out.
        if (-not $tenant.ContainsKey('UserLicenseOffTokensMap')) { $tenant.UserLicenseOffTokensMap = @{} }
        if ($Pstn -or -not $NoPstn) {
            $tenant.AvailableData = @($tenant.AvailableData) + 'PstnData'
            $tenant.PstnCallProfile = @{ $upn = @{ Domestic = 0; International = 0; Unknown = 0; Total = 0; Conference = 0; DirectRouting = 0 } }
            $tenant.PstnDataComplete = $true; $tenant.PstnDirectRoutingLoaded = $true; $tenant.PstnDirectRoutingComplete = $true; $tenant.PstnWindowDays = 90
        }
        $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -EntraData $entra -ExoData $exo -SkuData $script:rpsSku -Thresholds $thresholds -Now $script:rpsNow
        if ($null -eq $ctx) { throw "Build-UserContext returned no context for $upn" }
        if ([bool]$ctx.IsRoomOrEquipment -ne $isRoomKind) { throw "the seat is not a ${Mailbox} -- IsRoomOrEquipment reads $($ctx.IsRoomOrEquipment)" }
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''; $ctx.MdoCoverageNonBuiltIn = $false
        return @{ Ctx = $ctx; Tenant = $tenant; Inventory = $inventory }
    }

    # The whole scenario set in its real order, then the real row. A scenario that threw would read as "no card", so a thrown scenario fails the run here.
    function script:Invoke-RpsSet {
        param($Seat)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:rpsScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat, which would read as no card' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        return @{ Recs = $recs; Row = $row }
    }
    # Scenario 160 alone behind stub PRIOR cards (a scenario hashtable each), so each condition on the claim list is reached by itself.
    function script:Invoke-Rps160Alone {
        param($Seat, [object[]]$Stubs = @())
        Reset-ScenarioErrorTotal
        $stubTags = @($Stubs | ForEach-Object { $_.Tag })
        $recs = @(Invoke-Scenarios -Scenarios (@($Stubs) + $script:rps160) -Context $Seat.Ctx -TenantContext $Seat.Tenant | Where-Object { $_.Tag -notin $stubTags -or $_.Tag -eq 'ROOM_EQUIPMENT' })
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'scenario 160 threw on this seat, which would read as no card' }
        return @{ Recs = $recs }
    }
    # A stub prior card: tag, figure, stamp, and (unless -NoMetadata) the Metadata the real 070 writes; -CoveredBy is the hashtable written as given (a non-dictionary included). The
    # default figure is above the price of every licence a case claims, so the card's budget limits the netting only where a case sets a lower one.
    function script:New-RpsStub {
        param([string]$Tag = 'DUPLICATE', [decimal]$Savings = 1000, [string[]]$Flagged = @(), $CoveredBy = $null, [switch]$NoCoveredBy, [switch]$NoFlagged, [int]$Priority = 70)
        $stubTag = $Tag; $stubSavings = $Savings; $stubFlagged = $Flagged; $stubCoveredBy = $CoveredBy; $stubNoCoveredBy = [bool]$NoCoveredBy; $stubNoFlagged = [bool]$NoFlagged; $stubPriority = $Priority
        return @{
            Tag = $Tag; Category = 'Duplicate Coverage'; Tier = 2; Confidence = 'High'; Priority = $Priority; DependsOn = @()
            Evaluate = {
                param($ctx, $prior, $tenant)
                $stubRec = [Recommendation]::new()
                $stubRec.Tag = $stubTag; $stubRec.Category = 'Duplicate Coverage'; $stubRec.Text = 'stub'; $stubRec.Savings = $stubSavings; $stubRec.Tier = 2; $stubRec.Confidence = 'High'; $stubRec.Priority = $stubPriority
                if (-not $stubNoFlagged) { $stubRec.Metadata['FlaggedSkus'] = [string[]]$stubFlagged }
                if (-not $stubNoCoveredBy) { $stubRec.Metadata['CoveredBy'] = $stubCoveredBy }
                return $stubRec
            }.GetNewClosure()
        }
    }
    # A seat and its run, built once per key (several Its read the same seat).
    function script:Get-RpsRun {
        param([string]$Key, [scriptblock]$Build)
        if (-not $script:rpsRuns.ContainsKey($Key)) {
            $seat = & $Build
            $script:rpsRuns[$Key] = @{ Seat = $seat; Run = (Invoke-RpsSet $seat) }
        }
        return $script:rpsRuns[$Key]
    }
    function script:Get-RpsCard {
        param($Recs, [string[]]$Tags)
        return @($Recs | Where-Object { $_.Tag -in $Tags }) | Select-Object -First 1
    }
    function script:Get-RpsFlagged {
        param($Rec)
        if ($null -ne $Rec -and $null -ne $Rec.Metadata -and $Rec.Metadata.ContainsKey('FlaggedSkus')) { return [string[]]@($Rec.Metadata['FlaggedSkus']) }
        return [string[]]@()
    }
    function script:Get-RpsMetaKeys {
        param($Rec)
        if ($null -eq $Rec -or $null -eq $Rec.Metadata) { return '' }
        return (@($Rec.Metadata.Keys | Sort-Object) -join ',')
    }
    # The row's money column, asserted present and a [decimal] before its value is read.
    function script:Assert-RpsRowSavings {
        param($Run, [decimal]$Savings, [string]$Where)
        $row = $Run.Run.Row
        $row.PSObject.Properties[$script:rpsMoneyColumn] | Should -Not -BeNullOrEmpty -Because "$Where : the row carries the money column"
        $row.$($script:rpsMoneyColumn) | Should -BeOfType ([decimal]) -Because "$Where : a typed money cell"
        $row.$($script:rpsMoneyColumn) | Should -Be $Savings -Because "$Where : the row books $($row.$($script:rpsMoneyColumn)) as '$($row.'Savings Breakdown')'"
    }
    function script:Assert-RpsMoney {
        param($Rec, [decimal]$Savings, [string]$Where)
        $Rec.Savings | Should -BeOfType ([decimal]) -Because "$Where : a typed figure"
        $Rec.Savings | Should -Be $Savings -Because "$Where : the card's figure"
    }

    # THE INVARIANT as a helper: for every booked DUPLICATE / DUPLICATE_REVIEW claim on the seat (claimed licence -> its provider, from the card's own CoveredBy), the provider is in
    # no booked card's FlaggedSkus, UNLESS the card that books it records a way out for that claimed licence: IndependentOfProvider (the removal rests on 160's own finding),
    # CoveredByRetained with every supplier still held and booked by no card, or AlternativeToClaim -- the two removals are alternatives and the row books the better one once --
    # which counts only with NettedPriorClaim a decimal above zero AND the row equal to the sum of the two cards (-RowSavings is the row's money column; without it that way out is closed).
    # Returns the breaks as text ("X -> P removed by TAG"); empty = the invariant holds.
    # Returns the array with a leading comma: ASSIGN it, then read it; never wrap the call in @() (that nests it).
    function script:Get-RpsBreaks {
        param($Recs, $SkuList, [string]$Remover = '', $RowSavings = $null)
        $breaks = [System.Collections.Generic.List[string]]::new()
        $booked = @($Recs | Where-Object { $_.Savings -gt 0 })
        foreach ($dup in @($booked | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') })) {
            if ($dup.Metadata -isnot [System.Collections.IDictionary] -or -not $dup.Metadata.Contains('CoveredBy') -or -not $dup.Metadata.Contains('FlaggedSkus')) { continue }
            foreach ($claimed in @($dup.Metadata['FlaggedSkus'])) {
                if (-not $dup.Metadata['CoveredBy'].Contains($claimed)) { continue }
                $provider = [string]$dup.Metadata['CoveredBy'][$claimed]
                foreach ($other in $booked) {
                    if ([object]::ReferenceEquals($other, $dup)) { continue }
                    if ($Remover -and $other.Tag -ne $Remover) { continue }
                    if ((Get-RpsFlagged $other) -notcontains $provider) { continue }
                    $independent = ($other.Metadata.Contains('IndependentOfProvider') -and (@($other.Metadata['IndependentOfProvider']) -contains $claimed))
                    $covered = $false
                    if ($other.Metadata.Contains('CoveredByRetained') -and $other.Metadata['CoveredByRetained'].Contains($claimed)) {
                        $suppliers = @($other.Metadata['CoveredByRetained'][$claimed])
                        $allBookedFlags = @($booked | ForEach-Object { Get-RpsFlagged $_ })
                        $covered = ($suppliers.Count -gt 0) -and (@($suppliers | Where-Object { (@($SkuList) -notcontains $_) -or ($allBookedFlags -contains $_) }).Count -eq 0)
                    }
                    $alternative = $false
                    if ($other.Metadata.Contains('AlternativeToClaim') -and (@($other.Metadata['AlternativeToClaim']) -contains $claimed) -and $other.Metadata.Contains('NettedPriorClaim') -and
                        ($other.Metadata['NettedPriorClaim'] -is [decimal]) -and ($other.Metadata['NettedPriorClaim'] -gt [decimal]0) -and ($null -ne $RowSavings) -and
                        ((ConvertTo-StableDecimal $RowSavings) -eq ((ConvertTo-StableDecimal $dup.Savings) + (ConvertTo-StableDecimal $other.Savings)))) { $alternative = $true }
                    if (-not ($independent -or $covered -or $alternative)) { $breaks.Add("$claimed -> $provider removed by $($other.Tag)") }
                }
            }
        }
        return , @($breaks)
    }
    # The sentences 160 adds, restated here from the owner's ruling (the test is the spec): the card writes each with the licence names the catalogue gives.
    function script:Join-RpsNames {
        param([string[]]$Skus)
        $names = @($Skus | ForEach-Object { Get-RpsName $_ })
        if ($names.Count -eq 1) { return $names[0] }
        if ($names.Count -eq 2) { return "$($names[0]) and $($names[1])" }
        if ($names.Count -eq 3) { return "$($names[0]), $($names[1]) and $($names[2])" }
        return "$($names[0]), $($names[1]), $($names[2]) and $($names.Count - 3) more"
    }
    function script:Get-RpsNoteA {
        param([string[]]$Claimed, [string]$Provider, [string[]]$Suppliers)
        $stays = if ($Claimed.Count -eq 1) { 'stays' } else { 'stay' }
        $remains = if ($Suppliers.Count -eq 1) { 'remains' } else { 'remain' }
        $supplies = if ($Suppliers.Count -eq 1) { 'supplies' } else { 'supply' }
        $it = if ($Claimed.Count -eq 1) { 'it' } else { 'them' }
        return " The standalone $(Join-RpsNames $Claimed) $stays covered if $(Get-RpsName $Provider) is removed, because $(Join-RpsNames $Suppliers) $remains on this account and $supplies $it."
    }
    function script:Get-RpsNoteB {
        param([string[]]$Claimed, [string]$Provider)
        $isAre = if ($Claimed.Count -eq 1) { 'is' } else { 'are' }
        $it = if ($Claimed.Count -eq 1) { 'it' } else { 'them' }
        return " The standalone $(Join-RpsNames $Claimed) $isAre also put forward by the duplicate-coverage assessment as included in $(Get-RpsName $Provider). Removing $it here rests on this assessment's finding that a resource account needs none of these licenses, not on that license staying."
    }
    # The sentence an E5 removal carries when two complete call logs show no call (audit finding 32, the owner's wording of 2026-12-14, one sentence since 2026-12-18).
    function script:Get-RpsQuietNote {
        return ' No PSTN or Direct Routing calls were recorded during the period checked, so before switching verify that no assigned telephone number or operational phone service depends on Teams.'
    }
    # Kind (c), first half: the two removals are alternatives (the provider's name, the standalone licences it was said to cover).
    function script:Get-RpsNoteAlt {
        param([string[]]$Claimed, [string]$Provider)
        $it = if ($Claimed.Count -eq 1) { 'it' } else { 'them' }
        return " The duplicate-coverage assessment counts on $(Get-RpsName $Provider) to cover the standalone $(Join-RpsNames $Claimed), and a room is entitled to keep $it, so the two removals are alternatives."
    }
    # Kind (c), second half, in the wording of 125-GuestReview's increment: what the better route frees in total, how much of it 070 already puts forward, what 160 books of the rest.
    function script:Get-RpsNoteIncrement {
        param([string[]]$Route, [string[]]$Kept, [decimal]$Total, [decimal]$Netted)
        return " Removing $(Join-RpsNames $Route) and keeping $(Join-RpsNames $Kept) would free $(Format-RpsEuro $Total)/yr in total. Of that, $(Format-RpsEuro $Netted)/yr is already put forward by the duplicate-coverage assessment, so this assessment books the remaining $(Format-RpsEuro ($Total - $Netted))/yr."
    }

    # -- the real dashboard chain (the way tests/CardWordingRender.Tests.ps1 and tests/KioskAlreadyHeld.Tests.ps1 run it) --
    # The rows go to a CSV, M365-Heatmap.ps1 emits its page from it, and cleanBody / extractAmount / styleNotes / formatRecBody / formatRec are lifted out of the EMITTED page and run in
    # node, so the splitter, the advisory partition and the chip extractor act on the card as they do for a reader.
    function script:Get-RpsJsBlock {
        param([string]$Html, [string]$Start, [string]$End)
        $from = $Html.IndexOf($Start, [StringComparison]::Ordinal)
        if ($from -lt 0) { throw "Rendered heatmap did not contain: $Start" }
        $to = $Html.IndexOf($End, $from, [StringComparison]::Ordinal)
        if ($to -lt $from) { throw "Rendered heatmap did not contain, after '$Start': $End" }
        return $Html.Substring($from, $to - $from)
    }
    function script:Get-RpsBullets {
        param([string]$Card)
        return @([regex]::Matches($Card, '<li style="margin-bottom:4px;line-height:1.5">(?<text>.*?)</li>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
    }
    function script:Get-RpsChips {
        param([string]$Card)
        return @([regex]::Matches($Card, 'font-weight:600;padding:2px 8px;border-radius:3px">(?<text>[^<]*)</div>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
    }
    # Every row of $Rows (name -> the row Build-UserRow wrote for ONE card) rendered; name -> the card's HTML.
    function script:Invoke-RpsRender {
        param([hashtable]$Rows, [string]$Folder)
        New-Item -ItemType Directory -Force -Path $Folder | Out-Null
        @($Rows.Values) | Export-Csv -LiteralPath (Join-Path $Folder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        & (Join-Path $script:rpsRoot 'postprocess\M365-Heatmap.ps1') -OutputFolder $Folder *> $null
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
            Get-RpsJsBlock $html 'const TAG_DISPLAY_LABELS =' 'const TAG_ROUTE_MAP ='
            Get-RpsJsBlock $html 'const TAG_LABEL_STYLE_MAP =' 'function showTab('
            Get-RpsJsBlock $html 'function escHtml(s)' '// ---- Universal sortable'
            Get-RpsJsBlock $html 'function cleanBody(s)' 'function renderSubAlerts('
            Get-RpsJsBlock $html 'function extractAmount(body)' 'const REC_LABEL_COLORS'
            Get-RpsJsBlock $html 'function styleNotes(html)' '// TAG_DISPLAY_LABELS is declared'
            Get-RpsJsBlock $html 'function getTagLabelStyle(tag)' '// Render a segment body'
            Get-RpsJsBlock $html 'function formatRecBody(body)' 'function formatRec(raw, tags, category)'
            Get-RpsJsBlock $html 'function formatRec(raw, tags, category)' 'function renderDashboard('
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
    # The row Build-UserRow writes for ONE card of a seat (160's, so no other tag interferes).
    function script:New-RpsRenderRow {
        param([string]$Name, $Seat, $Rec)
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations @($Rec) -PrimaryCategory (Get-PrimaryCategory -Results @($Rec)) -SkuInventoryData @{}
        $row.'User Principal Name' = "$Name@contoso.com"
        return $row
    }
    # Whole bullets of at most 40 words; no bullet opens on a pronoun, "This", "It" or a euro amount. Returns the longest bullet's word count.
    function script:Measure-RpsBullets {
        param([string]$Card, [string]$Name)
        $bullets = @(Get-RpsBullets $Card)
        if ($bullets.Count -lt 2) { throw "$Name : the card renders as a bullet list (found $($bullets.Count))" }
        $longest = 0
        foreach ($bullet in $bullets) {
            if ($bullet -cnotmatch '^[A-Z0-9]') { throw "$Name : a bullet does not open on a capital or a digit: $bullet" }
            if ($bullet -notmatch '[.!?]$') { throw "$Name : a bullet is not a whole sentence, it does not end in . ! or ?: $bullet" }
            if ($bullet -match "^(It|Its|They|Their|This|That|These|Those)\b|^$([regex]::Escape($script:rpsEur))") { throw "$Name : a bullet opens on a pronoun or a euro amount: $bullet" }
            $words = @($bullet -split '\s+' | Where-Object { $_ }).Count
            if ($words -gt 40) { throw "$Name : rendered bullet over 40 words ($words): $bullet" }
            if ($words -gt $longest) { $longest = $words }
        }
        return $longest
    }
}

# -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
Describe 'Scenario 070 records what each claim rests on -- Metadata CoveredBy' {
    It 'Pass 1 (a coverage the suite''s own row names): the card records the provider of each claimed licence and nothing else moves' {
        $run = Get-RpsRun 'member-e5-p2' { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') -Mailbox UserMailbox }
        $card = Get-RpsCard $run.Run.Recs @('DUPLICATE')
        $card | Should -Not -BeNullOrEmpty
        $card.Tag | Should -BeExactly 'DUPLICATE'
        Assert-RpsMoney $card (Get-RpsAnnual @('AAD_PREMIUM_P2')) 'member E5 + P2'
        $card.Confidence | Should -BeExactly 'High'
        $card.Tier | Should -Be 2
        $card.Priority | Should -Be 70
        (Get-RpsFlagged $card) | Should -Be @('AAD_PREMIUM_P2')
        $card.Metadata.ContainsKey('CoveredBy') | Should -BeTrue
        $card.Metadata['CoveredBy'] -is [System.Collections.IDictionary] | Should -BeTrue
        @($card.Metadata['CoveredBy'].Keys) | Should -Be @('AAD_PREMIUM_P2')
        $card.Metadata['CoveredBy']['AAD_PREMIUM_P2'] | Should -BeOfType ([string])
        $card.Metadata['CoveredBy']['AAD_PREMIUM_P2'] | Should -BeExactly 'SPE_E5'
        (Get-RpsMetaKeys $card) | Should -BeExactly 'ClaimHits,ClaimNotes,CoveredBy,FlaggedSkus' -Because 'the stamp, the provider of each claim, how each claim was found and the sentences that belong to one claim (register item 36) are the only keys'
        $card.Text | Should -BeExactly "Redundant with suite: $(Get-RpsName 'AAD_PREMIUM_P2') (included in $(Get-RpsName 'SPE_E5')). The redundant SKU(s) may be candidates for removal. Annual overlap cost: $(Format-RpsEuro (Get-RpsAnnual @('AAD_PREMIUM_P2')))." -Because '(control) the text is the text of master'
    }

    It 'the held phase (the suite''s own plan switched off): the provider is the suite whose plan is off' {
        $run = Get-RpsRun 'member-e5-p2-held' { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') -Mailbox UserMailbox -Off @{ 'SPE_E5' = @('AAD_PREMIUM_P2') } }
        $card = Get-RpsCard $run.Run.Recs @('DUPLICATE')
        $card.Confidence | Should -BeExactly 'Review' -Because 'non-vacuity: this is the held path (the plan is switched back on first)'
        $card.Text | Should -Match 'whose Microsoft Entra ID P2 plan is switched off for this user' -Because 'non-vacuity: the held-phase sentence'
        @($card.Metadata['CoveredBy'].Keys) | Should -Be @('AAD_PREMIUM_P2')
        $card.Metadata['CoveredBy']['AAD_PREMIUM_P2'] | Should -BeExactly 'SPE_E5'
        (Get-RpsFlagged $card) | Should -Be @('AAD_PREMIUM_P2')
    }

    It 'Pass 2, the suite-covers-suite arm: the covering suite is the provider of the covered suite' {
        $run = Get-RpsRun 'member-e5-ems' { New-RpsSeat -Skus @('SPE_E5', 'EMSPREMIUM') -Mailbox UserMailbox }
        $card = Get-RpsCard $run.Run.Recs @('DUPLICATE')
        $card.Text | Should -Match 'fully covered by' -Because 'non-vacuity: Pass 2''s covered arm'
        (Get-RpsFlagged $card) | Should -Be @('EMSPREMIUM')
        @($card.Metadata['CoveredBy'].Keys) | Should -Be @('EMSPREMIUM')
        $card.Metadata['CoveredBy']['EMSPREMIUM'] | Should -BeExactly 'SPE_E5'
    }

    It 'Pass 2, the all-plans-disabled arm: the provider is recorded there too' {
        $emsTokens = @($script:rpsSku.SuiteIncludes['EMSPREMIUM'])
        $run = Get-RpsRun 'member-e5-ems-off' { New-RpsSeat -Skus @('SPE_E5', 'EMSPREMIUM') -Mailbox UserMailbox -Off @{ 'EMSPREMIUM' = $emsTokens } }
        $card = Get-RpsCard $run.Run.Recs @('DUPLICATE')
        $card.Text | Should -Match 'all of its service plans are disabled for this user' -Because 'non-vacuity: Pass 2''s vacuous arm'
        (Get-RpsFlagged $card) | Should -Be @('EMSPREMIUM')
        @($card.Metadata['CoveredBy'].Keys) | Should -Be @('EMSPREMIUM')
        $card.Metadata['CoveredBy']['EMSPREMIUM'] | Should -BeExactly 'SPE_E5'
    }

    It 'a card with several claims records every one, with the same keys as its stamp, in the stamp''s order; the unmapped-licence variant carries it too' {
        $run = Get-RpsRun 'member-e5-p2-atp' { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2', 'ATP_ENTERPRISE') -Mailbox UserMailbox }
        $card = Get-RpsCard $run.Run.Recs @('DUPLICATE')
        (Get-RpsFlagged $card).Count | Should -Be 2
        @($card.Metadata['CoveredBy'].Keys | Sort-Object) | Should -Be @((Get-RpsFlagged $card) | Sort-Object)
        foreach ($claimed in (Get-RpsFlagged $card)) { $card.Metadata['CoveredBy'][$claimed] | Should -BeExactly 'SPE_E5' }
        $review = Get-RpsRun 'member-e5-p2-unmapped' { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2', 'ZZ_UNMAPPED_LICENCE') -Mailbox UserMailbox }
        $reviewCard = Get-RpsCard $review.Run.Recs @('DUPLICATE_REVIEW')
        $reviewCard | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the unmapped licence turns the card into DUPLICATE_REVIEW'
        (Get-RpsFlagged $reviewCard) | Should -Be @('AAD_PREMIUM_P2')
        $reviewCard.Metadata['CoveredBy']['AAD_PREMIUM_P2'] | Should -BeExactly 'SPE_E5'
    }

    It 'the file writes it at every claim site and states the rule once (a source scan: four adds to the claimed set, four writes, one stamp)' {
        $text = [System.IO.File]::ReadAllText((Join-Path $script:rpsRoot 'scenarios\070-DuplicateDetection.ps1'))
        [regex]::Matches($text, '\$alreadyFlagged\.Add\(\$otherSku\)').Count | Should -Be 4 -Because 'the four claim sites'
        [regex]::Matches($text, '\[void\]\$alreadyFlagged\.Add\(\$otherSku\); \$coveredBy070\[\$otherSku\] = \[string\]\$sku').Count | Should -Be 4 -Because 'each add is followed by the write on the same line'
        [regex]::Matches($text, 'CoveredBy = \$coveredBy070').Count | Should -Be 1 -Because 'one stamp'
    }

    It 'nothing outside scenarios 070 and 160 and the one Helpers reader of register item 36 reads the key (the reader trace: modules, scenarios, postprocess, tools, report)' {
        $hits = [System.Collections.Generic.List[string]]::new()
        foreach ($folder in @('modules', 'scenarios', 'postprocess', 'tools', 'report', 'remediation')) {
            foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $script:rpsRoot $folder) -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.ps1', '.psm1', '.js', '.json') })) {
                # Code only: a line comment (from its first number sign) says "Metadata.CoveredBy" in prose, which is no read.
                $code = (@([System.IO.File]::ReadAllLines($file.FullName) | ForEach-Object { ($_ -split '#', 2)[0] })) -join "`n"
                if ($code -match '''CoveredBy''|"CoveredBy"|\.CoveredBy\b') { $hits.Add($file.Name) }
            }
        }
        @($hits | Sort-Object -Unique) | Should -Be @('160-RoomEquipment.ps1', 'Helpers.psm1') -Because "070 writes it through the variable and the stamp key (no quoted name beside a read); 160 reads it, and since register item 36 Helpers' Get-LoaDuplicateClaimsOnMovedSuite does. Found: $($hits -join ', ')"
    }
}

Describe 'The conflict seats -- a provider another card removes (owner ruling 2026-11-22)' {
    Context 'the owner''s case: a standalone Entra ID P2 included in Microsoft 365 E5, beside the removal of E5 on a room (b, the standalone is independent)' {
        It '<Name>: 070 puts P2 forward as included in E5 and 160 books E5 at its figure, at Review with the telephone sentence; each card says the removal of P2 rests on 160''s own finding, no figure moves' -ForEach @(
            @{ Name = 'no sign-in record ever (state 2a)'; Key = 'owner-2a' }
            @{ Name = 'sign-in blocked and no record (state 1)'; Key = 'owner-1' }
        ) {
            $build = if ($Key -eq 'owner-2a') { { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') -NoSignIn } } else { { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') -Disabled -NoSignIn } }
            $run = Get-RpsRun $Key $build
            $dup = Get-RpsCard $run.Run.Recs @('DUPLICATE')
            $room = Get-RpsCard $run.Run.Recs @('ROOM_EQUIPMENT')
            $p2 = Get-RpsAnnual @('AAD_PREMIUM_P2'); $e5 = Get-RpsAnnual @('SPE_E5')
            $p2 | Should -Be 109.68d -Because 'non-vacuity: the shipped price list'
            $e5 | Should -Be 732.48d -Because 'non-vacuity: the shipped price list'
            Assert-RpsMoney $dup $p2 "$Name 070"
            $dup.Metadata['CoveredBy']['AAD_PREMIUM_P2'] | Should -BeExactly 'SPE_E5'
            Assert-RpsMoney $room $e5 "$Name 160"
            $room.Confidence | Should -BeExactly 'Review' -Because 'E5 includes Phone System: two complete call logs and no call book the removal, but at Review'
            (Get-RpsFlagged $room) | Should -Be @('SPE_E5') -Because 'the stamp is what 160 books: E5 alone'
            @($room.Metadata['IndependentOfProvider']) | Should -Be @('AAD_PREMIUM_P2')
            (Get-RpsMetaKeys $room) | Should -BeExactly 'FlaggedSkus,IndependentOfProvider'
            $room.Text | Should -Match ([regex]::Escape((Get-RpsNoteB @('AAD_PREMIUM_P2') 'SPE_E5') + (Get-RpsQuietNote))) -Because "the sentences, the telephone sentence after them and before the money sentence: $($room.Text)"
            $room.Text.EndsWith(" Potential annual savings: $(Format-RpsEuro $e5)") | Should -BeTrue -Because 'the money sentence stays last'
            ($room.Text.IndexOf('removing it', [StringComparison]::Ordinal) -lt 0) | Should -BeTrue
            Assert-RpsRowSavings $run ($p2 + $e5) "$Name row"
            $run.Run.Row.'Annual License Cost (EUR)' | Should -Be ($p2 + $e5) -Because 'the two cards book the account''s whole cost: both licences go, and the card says the standalone does not depend on the suite staying'
            (Get-RpsBreaks $run.Run.Recs $run.Seat.Ctx.SkuList).Count | Should -Be 0
        }

        It 'the same room where 160 books nothing (no creation date, state 2b): 160''s card is byte for byte the card of master and 070 claims what it claimed (control)' {
            $run = Get-RpsRun 'owner-2b' { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') -NoSignIn -Created '' }
            $room = Get-RpsCard $run.Run.Recs @('ROOM_EQUIPMENT')
            Assert-RpsMoney $room 0 'state 2b'
            $room.Confidence | Should -BeExactly 'Review'
            (Get-RpsMetaKeys $room) | Should -BeExactly '' -Because 'a card that books nothing records nothing'
            $room.Text | Should -BeExactly "RoomMailbox -- resource account holds Microsoft 365 E5. Booking-only resource mailboxes require no license at all. No interactive or non-interactive sign-in is recorded for this account, which is consistent with a booking-only resource. Entra has only recorded interactive sign-ins since April 2020 and non-interactive sign-ins since May 2020, so an earlier device sign-in would not appear here. Review whether a Teams Rooms device uses this account before changing its licensing. A room can also host meetings license-free in bring-your-own-device form -- attendees join from their own laptops with the room's screen and camera as passive peripherals. Option 1: remove the license entirely if this is a booking-only resource with no device. Option 2: replace it with Teams Rooms Basic/Pro if a Teams Rooms device is in use."
            # The two complete quiet call logs of this file's seats let the E5 voice card (180) book beside the one 160 books nothing on: the row is 070's figure and that card's.
            $voice = Get-RpsCard $run.Run.Recs @('E5_VOICE')
            $voice | Should -Not -BeNullOrEmpty -Because 'non-vacuity: 160 stamps nothing here, so the E5 voice card stands'
            Assert-RpsMoney $voice 77.28d 'state 2b E5 voice'
            Assert-RpsRowSavings $run ((Get-RpsAnnual @('AAD_PREMIUM_P2')) + 77.28d) 'state 2b row: 070 and the E5 voice card, nothing of 160'
        }
    }

    Context 'a Business Premium seat: Entra Suite beside a standalone P2 on a room that cannot sign in (b)' {
        # Register item 44 (owner decision 2026-12-30): Microsoft Entra Suite includes neither Entra ID P1 nor P2, so 070 no longer puts the standalone P2 forward beside it.
        # Until then 070 booked the P2 (109.68) and 160 the suite (124.80) with the sentence about its provider. The room card now books both licenses itself: the same whole cost.
        It 'books the suite and the standalone on the room card alone (234.48, the whole cost): 070 puts nothing forward beside Microsoft Entra Suite' {
            $run = Get-RpsRun 'suite-p2-1' { New-RpsSeat -Skus @('ENTRA_SUITE', 'AAD_PREMIUM_P2') -Disabled -NoSignIn }
            @($run.Run.Recs | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW', 'DUPLICATE_NOTE') }).Count | Should -Be 0 -Because 'the Suite does not include Entra ID P2'
            $room = Get-RpsCard $run.Run.Recs @('ROOM_EQUIPMENT')
            Assert-RpsMoney $room 234.48d '160'
            (Get-RpsFlagged $room) | Should -Be @('ENTRA_SUITE', 'AAD_PREMIUM_P2')
            $room.Metadata.ContainsKey('IndependentOfProvider') | Should -BeFalse -Because 'no other card removes a license this one counts on'
            $room.Text | Should -Not -Match ([regex]::Escape((Get-RpsNoteB @('AAD_PREMIUM_P2') 'ENTRA_SUITE')))
            Assert-RpsRowSavings $run 234.48d 'row'
            (Get-RpsBreaks $run.Run.Recs $run.Seat.Ctx.SkuList).Count | Should -Be 0
        }
    }

    Context 'Microsoft 365 E5 beside a standalone Teams Phone licence on a room (c, the room is entitled to keep the standalone and only E5 was said to cover it)' {
        It 'the two cards together would end the telephone service, so 160 is held: 070 books the standalone, 160 books nothing and says why, the row is 070''s own figure, and a quiet period does not release it' {
            $run = Get-RpsRun 'e5-mcoev' { New-RpsSeat -Skus @('SPE_E5', 'MCOEV') -NoSignIn -Created '' -NoPstn }
            $quiet = Get-RpsRun 'e5-mcoev-quiet' { New-RpsSeat -Skus @('SPE_E5', 'MCOEV') -NoSignIn -Created '' }
            $dup = Get-RpsCard $run.Run.Recs @('DUPLICATE')
            $e5 = Get-RpsAnnual @('SPE_E5'); $phone = Get-RpsAnnual @('MCOEV')
            $e5 | Should -Be 732.48d -Because 'non-vacuity: the shipped price list'
            $phone | Should -Be 104.40d -Because 'non-vacuity: the shipped price list'
            Assert-RpsMoney $dup $phone '070'
            $dup.Metadata['CoveredBy']['MCOEV'] | Should -BeExactly 'SPE_E5'
            $expected = "RoomMailbox -- resource account has $(Get-RpsName 'MCOEV') but also carries $(Get-RpsName 'SPE_E5'). Removing the non-room license is not proposed while this is open. The account holds $(Get-RpsName 'MCOEV'). After this change no license on the account is shown to keep Teams or Phone System, which the telephone service needs. Verify the telephone service of this account first."
            foreach ($case in @(@{ Name = 'no call evidence'; Run = $run }, @{ Name = 'two complete quiet call logs'; Run = $quiet })) {
                $room = Get-RpsCard $case.Run.Run.Recs @('ROOM_EQUIPMENT')
                $room | Should -Not -BeNullOrEmpty -Because "$($case.Name) : the card exists"
                Assert-RpsMoney $room 0 "$($case.Name) 160"
                $room.Confidence | Should -BeExactly 'Review'
                $room.Tier | Should -Be 2
                (Get-RpsFlagged $room).Count | Should -Be 0 -Because "$($case.Name) : a held card flags no licence"
                (Get-RpsMetaKeys $room) | Should -BeExactly 'RemediationIneligible,TeamsPhoneBlockedSkus' -Because "$($case.Name) : no alternative is recorded for a card that books nothing"
                $room.Metadata['RemediationIneligible'] | Should -BeTrue
                @($room.Metadata['TeamsPhoneBlockedSkus']) | Should -Be @('SPE_E5')
                $room.Text | Should -BeExactly $expected -Because "$($case.Name) : $($room.Text)"
                $room.Text | Should -Not -Match 'Potential annual savings' -Because 'a held card names no figure'
                $room.Text.Contains($script:rpsEur) | Should -BeFalse -Because 'a held card names no figure'
            }
            # The row is 070's own amount: it removes the standalone only; E5 stays (the telephone service needs it).
            Assert-RpsRowSavings $run $phone 'row: 070 alone (836.88 on master)'
            $run.Run.Row.'Savings Breakdown' | Should -BeExactly 'DUPLICATE=104.40'
            $run.Run.Row.'Annual License Cost (EUR)' | Should -Be ($e5 + $phone)
            $quiet.Run.Row.'Savings Breakdown' | Should -Not -Match 'ROOM_EQUIPMENT' -Because 'the hold is the same after a quiet period'
            $row = (ConvertTo-StableDecimal $run.Run.Row.$($script:rpsMoneyColumn))
            $breaks = Get-RpsBreaks $run.Run.Recs $run.Seat.Ctx.SkuList -RowSavings $row
            $breaks.Count | Should -Be 0 -Because 'no booked card removes E5: the hold is what closes the conflict, not an alternative'
        }

        It 'a room-permitted calling plan with PSTN evidence beside it: 160 is held, so it stamps no E5 and the E5 voice card books again; the calling plan''s own shelfware card and 070''s duplicate are the other money' {
            $run = Get-RpsRun 'e5-mcoev-pstn' { New-RpsSeat -Skus @('SPE_E5', 'MCOEV', 'MCOPSTN_5') -NoSignIn -Pstn }
            $room = Get-RpsCard $run.Run.Recs @('ROOM_EQUIPMENT')
            $phone = Get-RpsAnnual @('MCOEV'); $callingPlan = Get-RpsAnnual @('MCOPSTN_5')
            Assert-RpsMoney $room 0 '160'
            (Get-RpsMetaKeys $room) | Should -BeExactly 'RemediationIneligible,TeamsPhoneBlockedSkus'
            @($room.Metadata['TeamsPhoneBlockedSkus']) | Should -Be @('SPE_E5')
            $room.Metadata.ContainsKey('AlternativeToClaim') | Should -BeFalse
            $voice = Get-RpsCard $run.Run.Recs @('E5_VOICE')
            $voice | Should -Not -BeNullOrEmpty -Because 'non-vacuity: 160 stamps nothing, so 180 no longer stands down for E5'
            Assert-RpsMoney $voice 77.28d '180'
            $shelfware = Get-RpsCard $run.Run.Recs @('CALLING_PLAN_SHELFWARE')
            $shelfware | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the calling plan has no call on record'
            Assert-RpsMoney $shelfware $callingPlan '105'
            Assert-RpsRowSavings $run ($phone + $callingPlan + 77.28d) 'row: 070, the idle calling plan and the E5 voice card; nothing of 160 (899.28 on master)'
            $breaks = Get-RpsBreaks $run.Run.Recs $run.Seat.Ctx.SkuList 'ROOM_EQUIPMENT'
            $breaks.Count | Should -Be 0 -Because 'the held card removes nothing'
        }

        It 'a claim of kind (c) and one of kind (b) on one provider, through the real 070: 160 is held for the Teams Phone licence, so neither is netted nor found independent, and the row is 070''s figure alone' {
            $run = Get-RpsRun 'e5-mcoev-plan2-small' { New-RpsSeat -Skus @('SPE_E5', 'MCOEV', 'EXCHANGEENTERPRISE') -NoSignIn -NoPstn }
            $dup = Get-RpsCard $run.Run.Recs @('DUPLICATE'); $room = Get-RpsCard $run.Run.Recs @('ROOM_EQUIPMENT')
            $phone = Get-RpsAnnual @('MCOEV'); $plan2 = Get-RpsAnnual @('EXCHANGEENTERPRISE')
            @(Get-RpsFlagged $dup) | Should -Be @('EXCHANGEENTERPRISE', 'MCOEV') -Because 'non-vacuity: 070 puts both forward, in part number order'
            Assert-RpsMoney $dup ($phone + $plan2) '070'
            Assert-RpsMoney $room 0 '160'
            $room.Confidence | Should -BeExactly 'Review'
            (Get-RpsMetaKeys $room) | Should -BeExactly 'RemediationIneligible,TeamsPhoneBlockedSkus'
            $room.Metadata.ContainsKey('IndependentOfProvider') | Should -BeFalse
            $room.Text | Should -Match ([regex]::Escape(' Verify the telephone service of this account first.')) -Because "$($room.Text)"
            Assert-RpsRowSavings $run ($phone + $plan2) 'row: 070 alone; E5, Plan 2 and the Teams Phone licence all stay (the room card holds)'
            $row = (ConvertTo-StableDecimal $run.Run.Row.$($script:rpsMoneyColumn))
            $breaks = Get-RpsBreaks $run.Run.Recs $run.Seat.Ctx.SkuList -RowSavings $row
            $breaks.Count | Should -Be 0
        }

        It 'the same three licences on a room whose mailbox is of unknown size: E5 is kept for the Plan 2 it supplies, and the Teams Phone licence holds the card too, so 160 books nothing and records only the hold' {
            $run = Get-RpsRun 'e5-mcoev-plan2-unk' { New-RpsSeat -Skus @('SPE_E5', 'MCOEV', 'EXCHANGEENTERPRISE') -NoSignIn -UnknownSize }
            $room = Get-RpsCard $run.Run.Recs @('ROOM_EQUIPMENT')
            Assert-RpsMoney $room 0 '160'
            $room.Confidence | Should -BeExactly 'Review'
            (Get-RpsMetaKeys $room) | Should -BeExactly 'RemediationIneligible,TeamsPhoneBlockedSkus'
            $room.Text | Should -Match 'nothing else on this account supplies it' -Because 'non-vacuity: the blocked arm, which keeps E5'
            $room.Text | Should -Match ([regex]::Escape(' Verify the telephone service of this account first.')) -Because "$($room.Text)"
        }
    }
    Context 'a Business Premium seat on a room with a mailbox that needs Exchange Online Plan 2, on the closed-negative arm (c)' {
        It '<Name>: the two removals are alternatives, Business Premium is handed back and Plan 2 stays: 160 books the suite less what 070 counts for Plan 2, the row is the suite''s cost (312.00 on master)' -ForEach @(
            @{ Name = 'size not measured'; Key = 'spb-unk' }
            @{ Name = 'a 60 GB mailbox'; Key = 'spb-big' }
        ) {
            $build = if ($Key -eq 'spb-unk') { { New-RpsSeat -Skus @('SPB', 'EXCHANGEENTERPRISE') -NoSignIn -UnknownSize } } else { { New-RpsSeat -Skus @('SPB', 'EXCHANGEENTERPRISE') -NoSignIn -MailboxMb 60000 } }
            $run = Get-RpsRun $Key $build
            $dup = Get-RpsCard $run.Run.Recs @('DUPLICATE'); $room = Get-RpsCard $run.Run.Recs @('ROOM_EQUIPMENT')
            $suite = Get-RpsAnnual @('SPB'); $plan2 = Get-RpsAnnual @('EXCHANGEENTERPRISE')
            $suite | Should -Be 229.20d -Because 'non-vacuity: the shipped price list'
            $plan2 | Should -Be 82.80d -Because 'non-vacuity: the shipped price list'
            (Get-RpsFlagged $dup) | Should -Be @('EXCHANGEENTERPRISE')
            $dup.Metadata['CoveredBy']['EXCHANGEENTERPRISE'] | Should -BeExactly 'SPB'
            Assert-RpsMoney $dup $plan2 "$Name 070"
            Assert-RpsMoney $room ($suite - $plan2) "$Name 160"
            $room.Confidence | Should -BeExactly 'High'
            (Get-RpsFlagged $room) | Should -Be @('SPB')
            @($room.Metadata['AlternativeToClaim']) | Should -Be @('EXCHANGEENTERPRISE')
            $room.Metadata['NettedPriorClaim'] | Should -Be $plan2
            (Get-RpsMetaKeys $room) | Should -BeExactly 'AlternativeToClaim,FlaggedSkus,NettedPriorClaim'
            $expected = (Get-RpsNoteAlt @('EXCHANGEENTERPRISE') 'SPB') + (Get-RpsNoteIncrement @('SPB') @('EXCHANGEENTERPRISE') $suite $plan2)
            $room.Text | Should -Match ([regex]::Escape($expected)) -Because "$Name : $($room.Text)"
            $room.Text.EndsWith(" Potential annual savings: $(Format-RpsEuro ($suite - $plan2))") | Should -BeTrue
            Assert-RpsRowSavings $run $suite "$Name row"
            $row = (ConvertTo-StableDecimal $run.Run.Row.$($script:rpsMoneyColumn))
            $breaks = Get-RpsBreaks $run.Run.Recs $run.Seat.Ctx.SkuList -RowSavings $row
            $breaks.Count | Should -Be 0
        }

        It 'the same pair on a room whose mailbox is measured small is (b): Plan 2 is not justified there, so 160 puts it forward on its own and books the suite' {
            $run = Get-RpsRun 'spb-small' { New-RpsSeat -Skus @('SPB', 'EXCHANGEENTERPRISE') -NoSignIn }
            $room = Get-RpsCard $run.Run.Recs @('ROOM_EQUIPMENT')
            Assert-RpsMoney $room (Get-RpsAnnual @('SPB')) '160'
            @($room.Metadata['IndependentOfProvider']) | Should -Be @('EXCHANGEENTERPRISE')
            Assert-RpsRowSavings $run (Get-RpsAnnual @('SPB', 'EXCHANGEENTERPRISE')) 'row'
        }
    }
    Context 'a Teams Rooms Pro licence stays and covers what the standalone provides (a)' {
        It 'Rooms Pro + E3 + a standalone Entra ID P1: 160 books E3 at its figure, nothing is withheld, the card names Rooms Pro as the licence that keeps covering P1' {
            $run = Get-RpsRun 'pro-e3-p1' { New-RpsSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'SPE_E3', 'AAD_PREMIUM') -NoSignIn -Created '' }
            $dup = Get-RpsCard $run.Run.Recs @('DUPLICATE'); $room = Get-RpsCard $run.Run.Recs @('ROOM_EQUIPMENT')
            $dup.Metadata['CoveredBy']['AAD_PREMIUM'] | Should -BeExactly 'SPE_E3' -Because 'the bigger suite names it first, the Rooms licence stays a provider too'
            Assert-RpsMoney $room (Get-RpsAnnual @('SPE_E3')) '160'
            (Get-RpsFlagged $room) | Should -Be @('SPE_E3')
            @($room.Metadata['CoveredByRetained']['AAD_PREMIUM']) | Should -Be @('Microsoft_Teams_Rooms_Pro')
            (Get-RpsMetaKeys $room) | Should -BeExactly 'CoveredByRetained,FlaggedSkus'
            $room.Text | Should -Match ([regex]::Escape((Get-RpsNoteA @('AAD_PREMIUM') 'SPE_E3' @('Microsoft_Teams_Rooms_Pro'))))
            Assert-RpsRowSavings $run (Get-RpsAnnual @('AAD_PREMIUM', 'SPE_E3')) 'row'
            (Get-RpsBreaks $run.Run.Recs $run.Seat.Ctx.SkuList).Count | Should -Be 0
        }

        It 'Rooms Pro + E5 + Teams Phone: the Rooms licence supplies Teams Phone too, so E5 is booked and the standalone stays covered (a, on a room-permitted claimed licence)' {
            $run = Get-RpsRun 'pro-e5-mcoev' { New-RpsSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'SPE_E5', 'MCOEV') -NoSignIn }
            $room = Get-RpsCard $run.Run.Recs @('ROOM_EQUIPMENT')
            Assert-RpsMoney $room (Get-RpsAnnual @('SPE_E5')) '160'
            @($room.Metadata['CoveredByRetained']['MCOEV']) | Should -Be @('Microsoft_Teams_Rooms_Pro')
            $room.Text | Should -Match ([regex]::Escape((Get-RpsNoteA @('MCOEV') 'SPE_E5' @('Microsoft_Teams_Rooms_Pro'))))
            (Get-RpsBreaks $run.Run.Recs $run.Seat.Ctx.SkuList).Count | Should -Be 0
        }

        It 'a Rooms Pro licence whose Entra ID P1 plan is switched off supplies no P1: the test reads the disabled plan, so (a) does not hold and the standalone is independent (b)' {
            $run = Get-RpsRun 'pro-e3-p1-off' { New-RpsSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'SPE_E3', 'AAD_PREMIUM') -NoSignIn -Created '' -Off @{ 'Microsoft_Teams_Rooms_Pro' = @('AAD_PREMIUM') } }
            $room = Get-RpsCard $run.Run.Recs @('ROOM_EQUIPMENT')
            $room.Metadata.ContainsKey('CoveredByRetained') | Should -BeFalse
            @($room.Metadata['IndependentOfProvider']) | Should -Be @('AAD_PREMIUM')
            Assert-RpsMoney $room (Get-RpsAnnual @('SPE_E3')) '160'
        }
    }

    Context 'two claims at once, and the unmapped-licence card' {
        It 'two standalone licences included in E5, both independent: one plural sentence pair, both recorded, 160''s figure unchanged' {
            $run = Get-RpsRun 'two-claims' { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2', 'ATP_ENTERPRISE') -NoSignIn }
            $dup = Get-RpsCard $run.Run.Recs @('DUPLICATE'); $room = Get-RpsCard $run.Run.Recs @('ROOM_EQUIPMENT')
            $claimed = [string[]](Get-RpsFlagged $dup)
            $claimed.Count | Should -Be 2
            Assert-RpsMoney $room (Get-RpsAnnual @('SPE_E5')) '160'
            @($room.Metadata['IndependentOfProvider']) | Should -Be $claimed -Because 'in the order of 070''s stamp'
            $room.Text | Should -Match ([regex]::Escape((Get-RpsNoteB $claimed 'SPE_E5')))
            (Get-RpsBreaks $run.Run.Recs $run.Seat.Ctx.SkuList).Count | Should -Be 0
        }

        It 'DUPLICATE_REVIEW (the account also holds a licence the catalogue does not map) is read like DUPLICATE' {
            $run = Get-RpsRun 'room-unmapped' { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2', 'ZZ_UNMAPPED_LICENCE') -NoSignIn }
            $room = Get-RpsCard $run.Run.Recs @('ROOM_EQUIPMENT')
            Assert-RpsMoney $room (Get-RpsAnnual @('SPE_E5')) '160 books the priced suite; the unmapped licence has no price'
            @($room.Metadata['IndependentOfProvider']) | Should -Be @('AAD_PREMIUM_P2')
            (Get-RpsFlagged $room) | Should -Be @('SPE_E5')
        }
    }
}

# -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
Describe 'Positive controls and the arms that book nothing -- 160 is what it was where no dependent claim is acted on' {
    It '(control) Rooms Pro + Exchange Online Plan 1 + a standalone Entra ID P1: the provider is the Rooms licence, which stays, so 160''s card is the card of master, byte for byte, with the stamp as its only key' {
        $run = Get-RpsRun 'control-pro-ex1-p1' { New-RpsSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', 'AAD_PREMIUM') -NoSignIn -Created '' }
        $dup = Get-RpsCard $run.Run.Recs @('DUPLICATE'); $room = Get-RpsCard $run.Run.Recs @('ROOM_EQUIPMENT')
        $dup.Metadata['CoveredBy']['AAD_PREMIUM'] | Should -BeExactly 'Microsoft_Teams_Rooms_Pro' -Because 'a Teams Rooms licence stays a provider on a room'
        Assert-RpsMoney $dup 76.92d '070'
        Assert-RpsMoney $room 42.00 '160'
        $room.Confidence | Should -BeExactly 'High'
        (Get-RpsFlagged $room) | Should -Be @('EXCHANGESTANDARD')
        (Get-RpsMetaKeys $room) | Should -BeExactly 'FlaggedSkus'
        $room.Text | Should -BeExactly "RoomMailbox -- resource account has a Teams Rooms license but also carries Exchange Online (Plan 1). The non-room license(s) may be candidates for removal. Potential annual savings: $(Format-RpsEuro 42.00)"
        Assert-RpsRowSavings $run 118.92d 'row'
        (Get-RpsBreaks $run.Run.Recs $run.Seat.Ctx.SkuList).Count | Should -Be 0
    }

    It '(control) the arms that book nothing read the same on a seat with the claim and on the seat without it: <Name>' -ForEach @(
        @{ Name = 'a room on litigation hold (the hold gate)'; Key = 'hold' }
        @{ Name = 'a room with a sign-in on record (state 3)'; Key = 'signin' }
        @{ Name = 'no creation date, so the absence is not provably complete (state 2b)'; Key = 'open2b' }
        @{ Name = 'a 60 GB room whose only suite is kept for the mailbox size (the blocked arm)'; Key = 'blocked' }
    ) {
        $claim = switch ($Key) {
            'hold' { { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') -NoSignIn -Hold } }
            'signin' { { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') } }
            'open2b' { { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') -NoSignIn -Created '' } }
            'blocked' { { New-RpsSeat -Skus @('SPE_E3', 'INTUNE_A') -NoSignIn -MailboxMb 60000 } }
        }
        $twinBuild = switch ($Key) {
            'hold' { { New-RpsSeat -Skus @('SPE_E5') -NoSignIn -Hold } }
            'signin' { { New-RpsSeat -Skus @('SPE_E5') } }
            'open2b' { { New-RpsSeat -Skus @('SPE_E5') -NoSignIn -Created '' } }
            'blocked' { { New-RpsSeat -Skus @('SPE_E3') -NoSignIn -MailboxMb 60000 } }
        }
        $withClaim = Get-RpsRun "ctl-$Key" $claim
        $twin = Get-RpsRun "ctl-$Key-twin" $twinBuild
        (Get-RpsCard $withClaim.Run.Recs @('DUPLICATE')) | Should -Not -BeNullOrEmpty -Because 'non-vacuity: 070 claims the standalone on the seat with the claim'
        (Get-RpsCard $twin.Run.Recs @('DUPLICATE')) | Should -BeNullOrEmpty -Because 'non-vacuity: the twin holds no standalone'
        $card = Get-RpsCard $withClaim.Run.Recs @('ROOM_EQUIPMENT'); $twinCard = Get-RpsCard $twin.Run.Recs @('ROOM_EQUIPMENT')
        $card | Should -Not -BeNullOrEmpty
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be ([decimal]0) -Because 'non-vacuity: the arm books nothing, so no selected action removes the provider'
        $card.Confidence | Should -BeExactly $twinCard.Confidence
        $card.Text | Should -BeExactly $twinCard.Text -Because "the card on the seat with the claim is the card on the seat without it, byte for byte -- $($card.Text)"
        (Get-RpsMetaKeys $card) | Should -BeExactly (Get-RpsMetaKeys $twinCard) -Because 'a card that books nothing records nothing about a claim'
    }

    It '(control) a member account holding the same pair gets no room card and 070''s figure, and the row is the same as ever' {
        $run = Get-RpsRun 'member-e5-p2' { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') -Mailbox UserMailbox }
        (Get-RpsCard $run.Run.Recs @('ROOM_EQUIPMENT')) | Should -BeNullOrEmpty
        $roomBreaks = Get-RpsBreaks $run.Run.Recs $run.Seat.Ctx.SkuList 'ROOM_EQUIPMENT'
        $roomBreaks.Count | Should -Be 0 -Because 'no room card removes E5 there'
        (Get-RpsFlagged (Get-RpsCard $run.Run.Recs @('DUPLICATE'))) | Should -Be @('AAD_PREMIUM_P2')
    }

    It 'the two booking arms ask, and no other arm does (an AST count of the calls to the resolver in 160)' {
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:rpsRoot 'scenarios\160-RoomEquipment.ps1'), [ref]$tokens, [ref]$errors)
        $errors.Count | Should -Be 0
        $calls = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.InvocationOperator -eq 'Ampersand' -and $node.CommandElements[0].Extent.Text -eq '$roomResolveProviders160' }, $true))
        $calls.Count | Should -Be 2 -Because 'the mixed arm and the closed-negative arm'
        $stampCalls = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.InvocationOperator -eq 'Ampersand' -and $node.CommandElements[0].Extent.Text -eq '$roomStampProviders160' }, $true))
        $stampCalls.Count | Should -Be 2 -Because 'each booking arm stamps its booked shape; a shape that books nothing records nothing'
    }
}

# -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
Describe 'The claim list and the retained pool -- every condition reached by itself behind a stub prior card' {
    BeforeAll {
        # The base seat: a room with no sign-in record and a creation date from 2024 (the closed negative), holding Microsoft 365 Business Premium and a standalone Teams Shared Devices
        # licence (MCOCAP), which is room-permitted (160's mixed arm). The stub claims MCOCAP as included in Business Premium: a kind-c seat, the two removals are alternatives and 160 books
        # the suite less the standalone. A Teams Phone licence cannot stand in for it any more (audit finding 32, owner decision 2026-12-15): a separate telephone licence holds the card, so its
        # alternatives are no longer reached with one, and Teams Shared Devices (30.00 a year, no Phone System, no hold) carries the same arithmetic. The stub stands for 070.
        function script:Get-RpsBase160 {
            param([object[]]$Stubs, [string[]]$Skus = @('SPB', 'MCOCAP'), $SeatBuild = $null)
            $seat = if ($null -ne $SeatBuild) { & $SeatBuild } else { New-RpsSeat -Skus $Skus -NoSignIn }
            return (Invoke-Rps160Alone $seat $Stubs)
        }
    }

    It 'the claim as 070 writes it, behind a stub: the provider is booked less the standalone, and the card records the alternative (the base of every case below)' {
        $r = Get-RpsBase160 @((New-RpsStub -Flagged @('MCOCAP') -CoveredBy @{ MCOCAP = 'SPB' }))
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        (Get-RpsAnnual @('MCOCAP')) | Should -Be 30.00d -Because 'non-vacuity: the shipped price list'
        Assert-RpsMoney $room ((Get-RpsAnnual @('SPB')) - (Get-RpsAnnual @('MCOCAP'))) 'base'
        $room.Confidence | Should -BeExactly 'High'
        @($room.Metadata['AlternativeToClaim']) | Should -Be @('MCOCAP')
        $room.Metadata['NettedPriorClaim'] | Should -Be (Get-RpsAnnual @('MCOCAP'))
        # The same arithmetic on Microsoft 365 E5, which includes Phone System: the card books at Review and carries the telephone sentence after the increment.
        $e5 = Get-RpsBase160 @((New-RpsStub -Flagged @('MCOCAP') -CoveredBy @{ MCOCAP = 'SPE_E5' })) @('SPE_E5', 'MCOCAP')
        $e5Room = Get-RpsCard $e5.Recs @('ROOM_EQUIPMENT')
        $total = Get-RpsAnnual @('SPE_E5'); $standalone = Get-RpsAnnual @('MCOCAP')
        Assert-RpsMoney $e5Room ($total - $standalone) 'base on E5'
        $e5Room.Confidence | Should -BeExactly 'Review'
        @($e5Room.Metadata['AlternativeToClaim']) | Should -Be @('MCOCAP')
        $e5Room.Text | Should -Match ([regex]::Escape((Get-RpsNoteAlt @('MCOCAP') 'SPE_E5') + (Get-RpsNoteIncrement @('SPE_E5') @('MCOCAP') $total $standalone) + (Get-RpsQuietNote)))
        $e5Room.Text.EndsWith(" Potential annual savings: $(Format-RpsEuro ($total - $standalone))") | Should -BeTrue
    }
    It 'a prior card that books nothing is no claim (Savings 0): 160 books the provider and records nothing' {
        $r = Get-RpsBase160 @((New-RpsStub -Savings 0 -Flagged @('MCOCAP') -CoveredBy @{ MCOCAP = 'SPB' }))
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        Assert-RpsMoney $room (Get-RpsAnnual @('SPB')) 'Savings 0 prior'
        (Get-RpsMetaKeys $room) | Should -BeExactly 'FlaggedSkus'
    }

    It '<Name>: the claim is not read, so 160 books the provider and records nothing' -ForEach @(
        @{ Name = 'a card with no CoveredBy'; Stub = { New-RpsStub -Flagged @('MCOCAP') -NoCoveredBy } }
        @{ Name = 'a CoveredBy that is a text that holds the claimed part number'; Stub = { New-RpsStub -Flagged @('MCOCAP') -CoveredBy 'MCOCAP' } }
        @{ Name = 'a CoveredBy that is a list holding the claimed part number'; Stub = { New-RpsStub -Flagged @('MCOCAP') -CoveredBy ([System.Collections.Generic.List[string]]@('MCOCAP')) } }
        @{ Name = 'a card with no stamp'; Stub = { New-RpsStub -NoFlagged -CoveredBy @{ MCOCAP = 'SPB' } } }
        @{ Name = 'a claimed licence the stamp does not name'; Stub = { New-RpsStub -Flagged @('AAD_PREMIUM') -CoveredBy @{ MCOCAP = 'SPB' } } }
        @{ Name = 'a provider that is not held on the account'; Stub = { New-RpsStub -Flagged @('MCOCAP') -CoveredBy @{ MCOCAP = 'SPE_E3' } } }
        @{ Name = 'a tag that is not a duplicate card'; Stub = { New-RpsStub -Tag 'DUPLICATE_NOTE' -Flagged @('MCOCAP') -CoveredBy @{ MCOCAP = 'SPB' } } }
    ) {
        $r = Get-RpsBase160 @((& $Stub))
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        Assert-RpsMoney $room (Get-RpsAnnual @('SPB')) $Name
        (Get-RpsMetaKeys $room) | Should -BeExactly 'FlaggedSkus' -Because "$Name : nothing is recorded"
        $room.Text | Should -Not -Match 'duplicate-coverage assessment' -Because "$Name : no sentence"
    }

    It 'DUPLICATE_REVIEW is read like DUPLICATE (the tag list names both)' {
        $r = Get-RpsBase160 @((New-RpsStub -Tag 'DUPLICATE_REVIEW' -Flagged @('MCOCAP') -CoveredBy @{ MCOCAP = 'SPB' }))
        @((Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')).Metadata['AlternativeToClaim']) | Should -Be @('MCOCAP')
    }

    It 'a provider with no price is not booked here, so there is nothing to keep: the card keeps the shape it had (no pricing data) and records nothing' {
        $r = Get-RpsBase160 @((New-RpsStub -Flagged @('MCOCAP') -CoveredBy @{ MCOCAP = 'ZZ_UNPRICED_SUITE' })) @('ZZ_UNPRICED_SUITE', 'MCOCAP')
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        Assert-RpsMoney $room 0 'unpriced provider'
        $room.Text | Should -Match 'no pricing data available for these SKUs' -Because 'the existing zero shape'
        $room.Text | Should -Not -Match 'duplicate-coverage assessment' -Because 'no claim forms for a provider this card does not book, so no sentence about it'
        (Get-RpsMetaKeys $room) | Should -BeExactly ''
    }

    It 'a provider the audit counts aside (a Dynamics 365 licence) is not booked here either, so nothing is kept for it' {
        $r = Get-RpsBase160 @((New-RpsStub -Flagged @('MCOCAP') -CoveredBy @{ MCOCAP = 'DYN365_ENTERPRISE_SALES' })) @('DYN365_ENTERPRISE_SALES', 'MCOCAP')
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        (Get-RpsMetaKeys $room) | Should -BeExactly '' -Because 'non-vacuity: the licence has a price and is not assessed, so it is in neither the sum nor the stamp'
        $room.Text | Should -Not -Match 'duplicate-coverage assessment'
    }

    It 'the alternatives leave the other candidates in the sum: Business Premium and E3 are both booked, less the standalone Business Premium is the alternative to' {
        $r = Get-RpsBase160 @((New-RpsStub -Flagged @('MCOCAP') -CoveredBy @{ MCOCAP = 'SPB' })) @('SPB', 'SPE_E3', 'MCOCAP')
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        $total = Get-RpsAnnual @('SPB', 'SPE_E3'); $phone = Get-RpsAnnual @('MCOCAP')
        Assert-RpsMoney $room ($total - $phone) 'both candidates less the standalone'
        @(Get-RpsFlagged $room | Sort-Object) | Should -Be @('SPB', 'SPE_E3') -Because 'the stamp carries both: the provider stays in it'
        $room.Text | Should -Match ([regex]::Escape((Get-RpsNoteAlt @('MCOCAP') 'SPB')))
        $room.Text | Should -Match ([regex]::Escape((Get-RpsNoteIncrement (Get-RpsFlagged $room) @('MCOCAP') $total $phone)))
        $room.Text.EndsWith(" Potential annual savings: $(Format-RpsEuro ($total - $phone))") | Should -BeTrue -Because 'the money sentence stays last'
        $room.Text | Should -Match 'carries Microsoft 365 Business Premium; Microsoft 365 E3' -Because 'the lead names every candidate'
    }
    It 'a priced candidate does not stay covered by another candidate: a licence this card books is no retained supplier (the pool leaves the candidates out)' {
        $r = Get-RpsBase160 @((New-RpsStub -Flagged @('AAD_PREMIUM') -CoveredBy @{ AAD_PREMIUM = 'SPE_E3' })) @('MCOCAP', 'SPE_E3', 'EMS', 'AAD_PREMIUM')
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        $room.Metadata.ContainsKey('CoveredByRetained') | Should -BeFalse -Because 'Enterprise Mobility + Security carries Entra ID P1 but is booked here too'
        @($room.Metadata['IndependentOfProvider']) | Should -Be @('AAD_PREMIUM')
    }

    It 'a licence a prior card books is no retained supplier either; with that prior at Savings 0 it still is (the pool takes the claims that book money)' {
        $claim = New-RpsStub -Flagged @('AAD_PREMIUM') -CoveredBy @{ AAD_PREMIUM = 'SPE_E3' }
        $booked = Get-RpsBase160 @($claim, (New-RpsStub -Tag 'ZZ_OTHER_CARD' -Savings 25 -Flagged @('Microsoft_Teams_Rooms_Pro') -NoCoveredBy)) @('Microsoft_Teams_Rooms_Pro', 'SPE_E3', 'AAD_PREMIUM')
        $kept = Get-RpsBase160 @($claim, (New-RpsStub -Tag 'ZZ_OTHER_CARD' -Savings 0 -Flagged @('Microsoft_Teams_Rooms_Pro') -NoCoveredBy)) @('Microsoft_Teams_Rooms_Pro', 'SPE_E3', 'AAD_PREMIUM')
        (Get-RpsCard $booked.Recs @('ROOM_EQUIPMENT')).Metadata.ContainsKey('CoveredByRetained') | Should -BeFalse -Because 'the Rooms licence is booked for removal by another card, so it is no survivor'
        @((Get-RpsCard $booked.Recs @('ROOM_EQUIPMENT')).Metadata['IndependentOfProvider']) | Should -Be @('AAD_PREMIUM')
        @((Get-RpsCard $kept.Recs @('ROOM_EQUIPMENT')).Metadata['CoveredByRetained']['AAD_PREMIUM']) | Should -Be @('Microsoft_Teams_Rooms_Pro') -Because '(control) a stamp that books nothing is no claim'
    }

    It 'a licence with no Teams Rooms part and no catalogue place supplies nothing: (a) fails closed, and the standalone is independent' {
        $r = Get-RpsBase160 @((New-RpsStub -Flagged @('ZZ_NO_SUCH_LICENCE') -CoveredBy @{ ZZ_NO_SUCH_LICENCE = 'SPE_E3' })) @('Microsoft_Teams_Rooms_Pro', 'SPE_E3', 'ZZ_NO_SUCH_LICENCE')
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        $room.Metadata.ContainsKey('CoveredByRetained') | Should -BeFalse
        @($room.Metadata['IndependentOfProvider']) | Should -Be @('ZZ_NO_SUCH_LICENCE')
    }

    It 'the claimed licence is read through its coverage aliases: <Name>' -ForEach @(
        @{ Name = 'one hop (alias to Entra ID P1)'; Claimed = 'ZZ_CLAIMED_ONE'; Expect = 'covered' }
        @{ Name = 'two hops (alias, then alias to Entra ID P1)'; Claimed = 'ZZ_CLAIMED_TWO'; Expect = 'covered' }
        @{ Name = 'no alias'; Claimed = 'ZZ_CLAIMED_NONE'; Expect = 'independent' }
    ) {
        $data = @{}
        foreach ($key in $script:rpsSku.Keys) { $data[$key] = $script:rpsSku[$key] }
        $aliases = @{}
        foreach ($key in $script:rpsSku.SkuCoverageAliases.Keys) { $aliases[$key] = $script:rpsSku.SkuCoverageAliases[$key] }
        $aliases['ZZ_CLAIMED_ONE'] = 'AAD_PREMIUM'; $aliases['ZZ_CLAIMED_TWO'] = 'ZZ_HOP_ALIAS'; $aliases['ZZ_HOP_ALIAS'] = 'AAD_PREMIUM'
        $data['SkuCoverageAliases'] = $aliases
        $seat = New-RpsSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'SPE_E3', $Claimed) -NoSignIn
        $seat.Tenant.SkuData = $data
        $r = Invoke-Rps160Alone $seat @((New-RpsStub -Flagged @($Claimed) -CoveredBy @{ $Claimed = 'SPE_E3' }))
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        if ($Expect -eq 'covered') {
            @($room.Metadata['CoveredByRetained'][$Claimed]) | Should -Be @('Microsoft_Teams_Rooms_Pro') -Because "$Name : the Rooms licence supplies Entra ID P1, which the claimed licence stands for"
        } else {
            $room.Metadata.ContainsKey('CoveredByRetained') | Should -BeFalse
            @($room.Metadata['IndependentOfProvider']) | Should -Be @($Claimed)
        }
    }

    It 'an archive add-on kept beside its Plan 1 base for a litigation hold supplies the archive a claimed licence stands for: the base is read from the licences that stay (a)' {
        $data = @{}
        foreach ($key in $script:rpsSku.Keys) { $data[$key] = $script:rpsSku[$key] }
        $aliases = @{}
        foreach ($key in $script:rpsSku.SkuCoverageAliases.Keys) { $aliases[$key] = $script:rpsSku.SkuCoverageAliases[$key] }
        $aliases['ZZ_ARCHIVE_CLAIMED'] = 'EXCHANGE_ARCHIVE'
        $data['SkuCoverageAliases'] = $aliases
        $seat = New-RpsSeat -Skus @('MCOCAP', 'ENTRA_SUITE', 'EXCHANGEARCHIVE_ADDON', 'EXCHANGESTANDARD', 'ZZ_ARCHIVE_CLAIMED') -NoSignIn -Hold
        $seat.Tenant.SkuData = $data
        $r = Invoke-Rps160Alone $seat @((New-RpsStub -Flagged @('ZZ_ARCHIVE_CLAIMED') -CoveredBy @{ ZZ_ARCHIVE_CLAIMED = 'ENTRA_SUITE' }))
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        $room.Text | Should -Match 'is not counted as a removal candidate here' -Because 'non-vacuity: the hold keeps the add-on and its base out of the candidates'
        (Get-RpsFlagged $room) | Should -Be @('ENTRA_SUITE') -Because 'non-vacuity: the suite is what the card books'
        @($room.Metadata['CoveredByRetained']['ZZ_ARCHIVE_CLAIMED']) | Should -Be @('EXCHANGEARCHIVE_ADDON') -Because 'the add-on supplies the archive beside the Plan 1 base that stays'
    }

    It 'two licences covered by one Rooms licence: the sentence is plural for the claimed licences and singular for the one that supplies them' {
        $stub = New-RpsStub -Flagged @('AAD_PREMIUM', 'INTUNE_A') -CoveredBy @{ AAD_PREMIUM = 'SPE_E3'; INTUNE_A = 'SPE_E3' }
        $r = Get-RpsBase160 @($stub) @('Microsoft_Teams_Rooms_Pro', 'SPE_E3', 'AAD_PREMIUM', 'INTUNE_A')
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        $room.Text | Should -Match ([regex]::Escape((Get-RpsNoteA @('AAD_PREMIUM', 'INTUNE_A') 'SPE_E3' @('Microsoft_Teams_Rooms_Pro'))))
        @($room.Metadata['CoveredByRetained'].Keys | Sort-Object) | Should -Be @('AAD_PREMIUM', 'INTUNE_A')
    }

    It 'one licence covered by two Rooms licences: both are named, in the order they are held, and the verbs are plural' {
        $stub = New-RpsStub -Flagged @('INTUNE_A') -CoveredBy @{ INTUNE_A = 'SPE_E3' }
        $r = Get-RpsBase160 @($stub) @('Microsoft_Teams_Rooms_Pro', 'MEETING_ROOM', 'SPE_E3', 'INTUNE_A')
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        $room.Text | Should -Match ([regex]::Escape((Get-RpsNoteA @('INTUNE_A') 'SPE_E3' @('Microsoft_Teams_Rooms_Pro', 'MEETING_ROOM'))))
        @($room.Metadata['CoveredByRetained']['INTUNE_A']) | Should -Be @('Microsoft_Teams_Rooms_Pro', 'MEETING_ROOM')
    }

    It 'a booked closed-negative arm with an alternative books the rest too: Business Premium and the standalone Entra ID P2 are booked, less the Plan 2 the suite is the alternative to' {
        $r = Get-RpsBase160 @((New-RpsStub -Flagged @('EXCHANGEENTERPRISE') -CoveredBy @{ EXCHANGEENTERPRISE = 'SPB' })) @('SPB', 'EXCHANGEENTERPRISE', 'AAD_PREMIUM_P2') -SeatBuild { New-RpsSeat -Skus @('SPB', 'EXCHANGEENTERPRISE', 'AAD_PREMIUM_P2') -NoSignIn -UnknownSize }
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        $total = Get-RpsAnnual @('SPB', 'AAD_PREMIUM_P2'); $plan2 = Get-RpsAnnual @('EXCHANGEENTERPRISE')
        Assert-RpsMoney $room ($total - $plan2) 'the sum less the alternative'
        @(Get-RpsFlagged $room | Sort-Object) | Should -Be @('AAD_PREMIUM_P2', 'SPB')
        @($room.Metadata['AlternativeToClaim']) | Should -Be @('EXCHANGEENTERPRISE')
        $room.Text | Should -Match ([regex]::Escape((Get-RpsNoteAlt @('EXCHANGEENTERPRISE') 'SPB')))
        $room.Text | Should -Match ([regex]::Escape((Get-RpsNoteIncrement (Get-RpsFlagged $room) @('EXCHANGEENTERPRISE') $total $plan2)))
        $room.Text.EndsWith(" Potential annual savings: $(Format-RpsEuro ($total - $plan2))") | Should -BeTrue
    }

    It 'two providers on one card: the one a room-permitted standalone rests on is the alternative, the other is booked with its own sentence, and the sentences run in the order of the claims' {
        $stub = New-RpsStub -Flagged @('MCOCAP', 'ATP_ENTERPRISE') -CoveredBy @{ MCOCAP = 'SPB'; ATP_ENTERPRISE = 'SPE_E3' }
        $r = Get-RpsBase160 @($stub) @('SPB', 'SPE_E3', 'MCOCAP', 'ATP_ENTERPRISE')
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        $total = Get-RpsAnnual @('SPB', 'SPE_E3'); $phone = Get-RpsAnnual @('MCOCAP')
        Assert-RpsMoney $room ($total - $phone) 'both providers less the standalone'
        @(Get-RpsFlagged $room | Sort-Object) | Should -Be @('SPB', 'SPE_E3')
        @($room.Metadata['AlternativeToClaim']) | Should -Be @('MCOCAP')
        @($room.Metadata['IndependentOfProvider']) | Should -Be @('ATP_ENTERPRISE')
        (Get-RpsMetaKeys $room) | Should -BeExactly 'AlternativeToClaim,FlaggedSkus,IndependentOfProvider,NettedPriorClaim'
        $expected = (Get-RpsNoteAlt @('MCOCAP') 'SPB') + (Get-RpsNoteB @('ATP_ENTERPRISE') 'SPE_E3') + (Get-RpsNoteIncrement (Get-RpsFlagged $room) @('MCOCAP') $total $phone)
        $room.Text | Should -Match ([regex]::Escape($expected)) -Because "$($room.Text)"
    }
    It 'one provider, claims of kind (a) and (b): the retained licence is named for the first and the card''s own finding for the second' {
        $stub = New-RpsStub -Flagged @('AAD_PREMIUM', 'ATP_ENTERPRISE') -CoveredBy @{ AAD_PREMIUM = 'SPE_E3'; ATP_ENTERPRISE = 'SPE_E3' }
        $r = Get-RpsBase160 @($stub) @('Microsoft_Teams_Rooms_Pro', 'SPE_E3', 'AAD_PREMIUM', 'ATP_ENTERPRISE')
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        (Get-RpsMetaKeys $room) | Should -BeExactly 'CoveredByRetained,FlaggedSkus,IndependentOfProvider'
        @($room.Metadata['CoveredByRetained']['AAD_PREMIUM']) | Should -Be @('Microsoft_Teams_Rooms_Pro')
        @($room.Metadata['IndependentOfProvider']) | Should -Be @('ATP_ENTERPRISE')
        $expected = (Get-RpsNoteA @('AAD_PREMIUM') 'SPE_E3' @('Microsoft_Teams_Rooms_Pro')) + (Get-RpsNoteB @('ATP_ENTERPRISE') 'SPE_E3')
        $room.Text | Should -Match ([regex]::Escape($expected))
    }

    It 'one provider with claims of kind (c) and (b): the alternative sentence first, then the card''s own finding for the other claim, then the increment' {
        $stub = New-RpsStub -Flagged @('MCOCAP', 'AAD_PREMIUM_P2') -CoveredBy @{ MCOCAP = 'SPB'; AAD_PREMIUM_P2 = 'SPB' }
        $r = Get-RpsBase160 @($stub) @('SPB', 'MCOCAP', 'AAD_PREMIUM_P2')
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        $suite = Get-RpsAnnual @('SPB'); $phone = Get-RpsAnnual @('MCOCAP')
        Assert-RpsMoney $room ($suite - $phone) 'the suite less the standalone only: the standalone P2 is removed on either route'
        (Get-RpsMetaKeys $room) | Should -BeExactly 'AlternativeToClaim,FlaggedSkus,IndependentOfProvider,NettedPriorClaim'
        @($room.Metadata['IndependentOfProvider']) | Should -Be @('AAD_PREMIUM_P2')
        $expected = (Get-RpsNoteAlt @('MCOCAP') 'SPB') + (Get-RpsNoteB @('AAD_PREMIUM_P2') 'SPB') + (Get-RpsNoteIncrement @('SPB') @('MCOCAP') $suite $phone)
        $room.Text | Should -Match ([regex]::Escape($expected)) -Because "$($room.Text)"
    }

    It 'two claims of kind (c) on one provider: both are named and netted, in the order of the stamp' {
        $stub = New-RpsStub -Flagged @('MCOCAP', 'EXCHANGEENTERPRISE') -CoveredBy @{ MCOCAP = 'SPB'; EXCHANGEENTERPRISE = 'SPB' }
        $r = Get-RpsBase160 @($stub) @('SPB', 'MCOCAP', 'EXCHANGEENTERPRISE') -SeatBuild { New-RpsSeat -Skus @('SPB', 'MCOCAP', 'EXCHANGEENTERPRISE') -NoSignIn -UnknownSize }
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        $suite = Get-RpsAnnual @('SPB'); $kept = Get-RpsAnnual @('MCOCAP', 'EXCHANGEENTERPRISE')
        Assert-RpsMoney $room ($suite - $kept) 'the suite less both'
        @($room.Metadata['AlternativeToClaim']) | Should -Be @('MCOCAP', 'EXCHANGEENTERPRISE')
        $room.Metadata['NettedPriorClaim'] | Should -Be $kept
        $expected = (Get-RpsNoteAlt @('MCOCAP', 'EXCHANGEENTERPRISE') 'SPB') + (Get-RpsNoteIncrement @('SPB') @('MCOCAP', 'EXCHANGEENTERPRISE') $suite $kept)
        $room.Text | Should -Match ([regex]::Escape($expected)) -Because "$($room.Text)"
    }

    It 'an unpriced candidate beside the alternative is left out of the figure and the stamp, and a card that books says nothing about pricing' {
        $r = Get-RpsBase160 @((New-RpsStub -Flagged @('MCOCAP') -CoveredBy @{ MCOCAP = 'SPB' })) @('SPB', 'ZZ_UNPRICED_SUITE', 'MCOCAP')
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        Assert-RpsMoney $room ((Get-RpsAnnual @('SPB')) - (Get-RpsAnnual @('MCOCAP'))) 'unpriced leftover'
        (Get-RpsFlagged $room) | Should -Be @('SPB') -Because 'a claim with no money behind it would delete another card''s finding'
        $room.Text | Should -Not -Match 'no pricing data'
        $room.Text | Should -Match 'carries Microsoft 365 Business Premium; ZZ_UNPRICED_SUITE' -Because 'the lead still names every candidate'
        $room.Text | Should -Match ([regex]::Escape((Get-RpsNoteIncrement @('SPB') @('MCOCAP') (Get-RpsAnnual @('SPB')) (Get-RpsAnnual @('MCOCAP'))))) -Because 'the sentence names what the figure carries, never the licence with no price'
    }

    It 'what is netted never exceeds what the card that carries the claim books: a card that books less than the standalone costs nets its own figure' {
        $r = Get-RpsBase160 @((New-RpsStub -Savings 20 -Flagged @('MCOCAP') -CoveredBy @{ MCOCAP = 'SPB' }))
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        $suite = Get-RpsAnnual @('SPB')
        Assert-RpsMoney $room ($suite - 20) 'the budget is the card''s figure'
        $room.Metadata['NettedPriorClaim'] | Should -BeOfType ([decimal])
        $room.Metadata['NettedPriorClaim'] | Should -Be 20
        $room.Text | Should -Match ([regex]::Escape((Get-RpsNoteIncrement @('SPB') @('MCOCAP') $suite 20)))
    }

    It 'two claims on one card share its budget in the order of the stamp: <Name>' -ForEach @(
        @{ Name = 'some of it is left for the second claim'; Budget = 100; Netted = 100; Alternative = @('MCOCAP', 'EXCHANGEENTERPRISE') }
        @{ Name = 'nothing is left, so the second claim is no alternative'; Budget = 30; Netted = 30; Alternative = @('MCOCAP') }
    ) {
        $stub = New-RpsStub -Savings $Budget -Flagged @('MCOCAP', 'EXCHANGEENTERPRISE') -CoveredBy @{ MCOCAP = 'SPB'; EXCHANGEENTERPRISE = 'SPB' }
        $r = Get-RpsBase160 @($stub) @('SPB', 'MCOCAP', 'EXCHANGEENTERPRISE') -SeatBuild { New-RpsSeat -Skus @('SPB', 'MCOCAP', 'EXCHANGEENTERPRISE') -NoSignIn -UnknownSize }
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        Assert-RpsMoney $room ((Get-RpsAnnual @('SPB')) - (ConvertTo-StableDecimal $Netted)) $Name
        @($room.Metadata['AlternativeToClaim']) | Should -Be $Alternative -Because $Name
        $room.Metadata['NettedPriorClaim'] | Should -Be ((ConvertTo-StableDecimal $Netted)) -Because $Name
        $room.Text | Should -Match ([regex]::Escape((Get-RpsNoteAlt $Alternative 'SPB'))) -Because "$Name : the sentence names only the claims that are netted"
    }

    It 'each card is its own budget: a claim is netted within the figure of the card that carries it' {
        $one = New-RpsStub -Tag 'DUPLICATE' -Savings 200 -Flagged @('MCOCAP') -CoveredBy @{ MCOCAP = 'SPB' }
        $two = New-RpsStub -Tag 'DUPLICATE_REVIEW' -Savings 30 -Flagged @('EXCHANGEENTERPRISE') -CoveredBy @{ EXCHANGEENTERPRISE = 'SPB' }
        $r = Get-RpsBase160 @($one, $two) @('SPB', 'MCOCAP', 'EXCHANGEENTERPRISE') -SeatBuild { New-RpsSeat -Skus @('SPB', 'MCOCAP', 'EXCHANGEENTERPRISE') -NoSignIn -UnknownSize }
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        $netted = (Get-RpsAnnual @('MCOCAP')) + 30
        Assert-RpsMoney $room ((Get-RpsAnnual @('SPB')) - $netted) 'the first claim in full, the second within its own card'
        @($room.Metadata['AlternativeToClaim']) | Should -Be @('MCOCAP', 'EXCHANGEENTERPRISE')
        $room.Metadata['NettedPriorClaim'] | Should -Be $netted
    }

    It 'a licence two cards name is netted once, by the first card' {
        $one = New-RpsStub -Tag 'DUPLICATE' -Savings 1000 -Flagged @('MCOCAP') -CoveredBy @{ MCOCAP = 'SPB' }
        $two = New-RpsStub -Tag 'DUPLICATE_REVIEW' -Savings 1000 -Flagged @('MCOCAP') -CoveredBy @{ MCOCAP = 'SPB' }
        $r = Get-RpsBase160 @($one, $two) @('SPB', 'MCOCAP')
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        Assert-RpsMoney $room ((Get-RpsAnnual @('SPB')) - (Get-RpsAnnual @('MCOCAP'))) 'netted once'
        @($room.Metadata['AlternativeToClaim']) | Should -Be @('MCOCAP') -Because 'named once'
    }

    It 'a room-permitted standalone with no price is netted for nothing: no alternative is recorded and the card books the provider whole' {
        $r = Get-RpsBase160 @((New-RpsStub -Flagged @('MCOCAP_GOV') -CoveredBy @{ MCOCAP_GOV = 'SPB' })) @('SPB', 'MCOCAP_GOV')
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        (Get-RpsAnnual @('MCOCAP_GOV')) | Should -Be 0 -Because 'non-vacuity: the licence is a room-permitted spelling the price list does not price'
        $room.Text | Should -Match "has $(Get-RpsName 'MCOCAP_GOV') but also carries $(Get-RpsName 'SPB')" -Because 'non-vacuity: the mixed arm, where the licence is room-permitted'
        Assert-RpsMoney $room (Get-RpsAnnual @('SPB')) 'the whole provider'
        (Get-RpsMetaKeys $room) | Should -BeExactly 'FlaggedSkus'
        $room.Text | Should -Not -Match 'duplicate-coverage assessment'
    }

    It 'where the provider would cost no more than the standalone (a price the catalogue does not hold today), the card books nothing, records no alternative and says no price is missing: <Name>' -ForEach @(
        @{ Name = 'mixed arm, the provider costs as much'; Arm = 'mixed'; Provider = 'SPB'; Price = 2.50; Skus = @('SPB', 'MCOCAP'); Claimed = 'MCOCAP'; Unpriced = $false }
        @{ Name = 'mixed arm, the provider costs less'; Arm = 'mixed'; Provider = 'SPB'; Price = 1.00; Skus = @('SPB', 'MCOCAP'); Claimed = 'MCOCAP'; Unpriced = $false }
        @{ Name = 'mixed arm, the provider costs less and a candidate has no price'; Arm = 'mixed'; Provider = 'SPB'; Price = 1.00; Skus = @('SPB', 'ZZ_UNPRICED_SUITE', 'MCOCAP'); Claimed = 'MCOCAP'; Unpriced = $true }
        @{ Name = 'closed-negative arm, the provider costs as much'; Arm = 'closed'; Provider = 'SPB'; Price = 6.90; Skus = @('SPB', 'EXCHANGEENTERPRISE'); Claimed = 'EXCHANGEENTERPRISE'; Unpriced = $false }
        @{ Name = 'closed-negative arm, the provider costs less'; Arm = 'closed'; Provider = 'SPB'; Price = 1.00; Skus = @('SPB', 'EXCHANGEENTERPRISE'); Claimed = 'EXCHANGEENTERPRISE'; Unpriced = $false }
    ) {
        $prices = $script:rpsSku.MonthlyPrices
        $original = $prices[$Provider]
        $prices[$Provider] = (ConvertTo-StableDecimal $Price)
        try {
            $seatBuild = if ($Arm -eq 'closed') { { New-RpsSeat -Skus @('SPB', 'EXCHANGEENTERPRISE') -NoSignIn -UnknownSize } } else { $null }
            $r = Get-RpsBase160 @((New-RpsStub -Flagged @($Claimed) -CoveredBy @{ $Claimed = $Provider })) $Skus -SeatBuild $seatBuild
        }
        finally { $prices[$Provider] = $original }
        $room = Get-RpsCard $r.Recs @('ROOM_EQUIPMENT')
        Assert-RpsMoney $room 0 "$Name : the booking gate is above zero"
        $room.Confidence | Should -BeExactly 'Review'
        (Get-RpsMetaKeys $room) | Should -BeExactly '' -Because "$Name : a card that books nothing records no alternative and stamps nothing"
        $room.Text | Should -Not -Match 'Potential annual savings'
        $room.Text | Should -Match ([regex]::Escape((Get-RpsNoteAlt @($Claimed) $Provider))) -Because "$Name : the card still says the two removals are alternatives"
        if ($Unpriced) { $room.Text | Should -Match ([regex]::Escape('(no pricing data available for ZZ_UNPRICED_SUITE -- verify cost before acting)')) -Because "$Name : the parenthetical names what has no price" }
        else { $room.Text | Should -Not -Match 'no pricing data' -Because "$Name : the zero comes from the netting, not from a missing price" }
    }
}
# -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
Describe 'The invariant as a helper -- no booked action relies solely on a provider another booked action removes' {
    BeforeAll {
        function script:New-RpsRec {
            param([string]$Tag, [decimal]$Savings, [string[]]$Flagged = @(), [hashtable]$Extra = @{})
            $rec = [Recommendation]::new(); $rec.Tag = $Tag; $rec.Savings = $Savings
            $rec.Metadata['FlaggedSkus'] = [string[]]$Flagged
            foreach ($key in $Extra.Keys) { $rec.Metadata[$key] = $Extra[$key] }
            return $rec
        }
        # The spread of stacks and room states the invariant is asserted over, with no other whole-account removal in play (see the comment at the stacks that are left out).
        $script:rpsSpreadStacks = @(
            'SPE_E5+AAD_PREMIUM_P2', 'SPE_E5+MCOEV', 'ENTRA_SUITE+AAD_PREMIUM_P2', 'EMSPREMIUM+AAD_PREMIUM_P2', 'ENTERPRISEPACK+EMS+AAD_PREMIUM',
            'SPE_F1+EXCHANGEDESKLESS+EXCHANGESTANDARD', 'M365_F1+M365_SECURITY_COMPLIANCE_FOR_FLW+AAD_PREMIUM_P2', 'Microsoft_Teams_Rooms_Pro+SPE_E3+AAD_PREMIUM',
            'Microsoft_Teams_Rooms_Pro+SPE_E5+MCOEV', 'Microsoft_Teams_Rooms_Pro+EXCHANGESTANDARD+AAD_PREMIUM', 'SPB+EXCHANGEENTERPRISE', 'SPB+EXCHANGEARCHIVE_ADDON',
            'SPE_E3+EXCHANGEENTERPRISE', 'SPE_E3+EMS', 'SPE_E5+MCOEV+EXCHANGEENTERPRISE', 'SPB+EXCHANGEENTERPRISE@big'
        )
    }

    It 'the helper can fail: a booked provider with no way out is a break, each of the three ways out is not, and a way out that is not true is a break again' {
        $dup = New-RpsRec 'DUPLICATE' 50 @('MCOEV') @{ CoveredBy = @{ MCOEV = 'SPE_E5' } }
        $removes = New-RpsRec 'ROOM_EQUIPMENT' 700 @('SPE_E5')
        $plain = Get-RpsBreaks @($dup, $removes) @('SPE_E5', 'MCOEV')
        $plain.Count | Should -Be 1
        $plain[0] | Should -BeExactly 'MCOEV -> SPE_E5 removed by ROOM_EQUIPMENT'
        $independent = Get-RpsBreaks @($dup, (New-RpsRec 'ROOM_EQUIPMENT' 700 @('SPE_E5') @{ IndependentOfProvider = [string[]]@('MCOEV') })) @('SPE_E5', 'MCOEV')
        $independent.Count | Should -Be 0
        $retained = New-RpsRec 'ROOM_EQUIPMENT' 700 @('SPE_E5') @{ CoveredByRetained = @{ MCOEV = [string[]]@('Microsoft_Teams_Rooms_Pro') } }
        $covered = Get-RpsBreaks @($dup, $retained) @('SPE_E5', 'MCOEV', 'Microsoft_Teams_Rooms_Pro')
        $covered.Count | Should -Be 0
        $notHeld = Get-RpsBreaks @($dup, $retained) @('SPE_E5', 'MCOEV')
        $notHeld.Count | Should -Be 1 -Because 'the supplier is not held'
        $booked = Get-RpsBreaks @($dup, (New-RpsRec 'ROOM_EQUIPMENT' 700 @('SPE_E5', 'Microsoft_Teams_Rooms_Pro') @{ CoveredByRetained = @{ MCOEV = [string[]]@('Microsoft_Teams_Rooms_Pro') } })) @('SPE_E5', 'MCOEV', 'Microsoft_Teams_Rooms_Pro')
        $booked.Count | Should -Be 1 -Because 'the supplier is booked'
        $zero = Get-RpsBreaks @($dup, (New-RpsRec 'ROOM_EQUIPMENT' 0 @('SPE_E5'))) @('SPE_E5', 'MCOEV')
        $zero.Count | Should -Be 0 -Because 'a card that books nothing removes nothing'
        $zeroDup = Get-RpsBreaks @((New-RpsRec 'DUPLICATE' 0 @('MCOEV') @{ CoveredBy = @{ MCOEV = 'SPE_E5' } }), $removes) @('SPE_E5', 'MCOEV')
        $zeroDup.Count | Should -Be 0 -Because 'a duplicate card that books nothing claims nothing'
        $onlyOther = Get-RpsBreaks @($dup, (New-RpsRec 'E5_VOICE' 77 @('SPE_E5'))) @('SPE_E5', 'MCOEV') 'ROOM_EQUIPMENT'
        $onlyOther.Count | Should -Be 0 -Because 'the filter names the remover'
        # The third way out: the two removals are alternatives. 160 books 650 beside 070's 50, so the row is 700; the amount netted is a decimal above zero.
        $alternative = { param($netted, $claimed) New-RpsRec 'ROOM_EQUIPMENT' 650 @('SPE_E5') @{ AlternativeToClaim = [string[]]@($claimed); NettedPriorClaim = $netted } }
        $allowed = Get-RpsBreaks @($dup, (& $alternative ([decimal]50) 'MCOEV')) @('SPE_E5', 'MCOEV') -RowSavings ([decimal]700)
        $allowed.Count | Should -Be 0 -Because '50 + 650 is the row'
        $noRow = Get-RpsBreaks @($dup, (& $alternative ([decimal]50) 'MCOEV')) @('SPE_E5', 'MCOEV')
        $noRow.Count | Should -Be 1 -Because 'without the row the way out is closed'
        $rowOfTwoRoutes = Get-RpsBreaks @($dup, (& $alternative ([decimal]50) 'MCOEV')) @('SPE_E5', 'MCOEV') -RowSavings ([decimal]750)
        $rowOfTwoRoutes.Count | Should -Be 1 -Because 'a row above the two cards is the sum of two routes'
        $zeroNet = Get-RpsBreaks @($dup, (& $alternative ([decimal]0) 'MCOEV')) @('SPE_E5', 'MCOEV') -RowSavings ([decimal]700)
        $zeroNet.Count | Should -Be 1 -Because 'nothing netted is no alternative'
        $untyped = Get-RpsBreaks @($dup, (& $alternative '50' 'MCOEV')) @('SPE_E5', 'MCOEV') -RowSavings ([decimal]700)
        $untyped.Count | Should -Be 1 -Because 'an amount that is not a decimal is no way out'
        $otherLicence = Get-RpsBreaks @($dup, (& $alternative ([decimal]50) 'AAD_PREMIUM_P2')) @('SPE_E5', 'MCOEV') -RowSavings ([decimal]700)
        $otherLicence.Count | Should -Be 1 -Because 'the alternative must name the claimed licence'
    }
    It 'holds on every seat of the spread: <State> (every stack; each booked duplicate claim names its provider, no booked card removes a provider unless a way out is recorded, and every alternative seat books the better route)' -ForEach @(
        # A stack ending in @big holds a mailbox of 60 GB (the size Plan 2 is kept for) in the states that do not set a size themselves. Alt: whether a real kind (c) seat is reachable in the state:
        # after finding 32 the only claim 070 makes of a room-permitted licence that no telephone hold stops is Plan 2, and 160 books against it only where nothing can sign in (a sign-in
        # on record books nothing for it); a Teams Phone licence holds the card in every state.
        @{ State = 'sign-in blocked and no record (state 1)'; Alt = $true; Build = { param($skus, $mb) New-RpsSeat -Skus $skus -Disabled -NoSignIn -MailboxMb $mb } }
        @{ State = 'no record ever (state 2a)'; Alt = $true; Build = { param($skus, $mb) New-RpsSeat -Skus $skus -NoSignIn -MailboxMb $mb } }
        # Every seat carries two quiet call logs (the seat builder's default), so the E5 voice card (180) books beside 070's claim wherever 160 stamps no E5: it swaps E5 for its twin
        # without Audio Conferencing, and the loop below does not read that swap as a removal of a claim the twin still includes.
        @{ State = 'a sign-in on record (state 3)'; Alt = $false; Build = { param($skus, $mb) New-RpsSeat -Skus $skus -MailboxMb $mb } }
        @{ State = 'a mailbox of unknown size'; Alt = $true; Build = { param($skus, $mb) New-RpsSeat -Skus $skus -NoSignIn -UnknownSize } }
        @{ State = 'a 60 GB mailbox'; Alt = $true; Build = { param($skus, $mb) New-RpsSeat -Skus $skus -NoSignIn -MailboxMb 60000 } }
    ) {
        $claimsSeen = 0
        $alternativesSeen = 0
        $holdsSeen = 0
        $swapsSeen = 0
        $failures = [System.Collections.Generic.List[string]]::new()
        foreach ($stack in $script:rpsSpreadStacks) {
            $big = $stack.EndsWith('@big')
            $seat = & $Build @(($stack -replace '@big$', '') -split '\+') $(if ($big) { 60000 } else { 1500 })
            $run = Invoke-RpsSet $seat
            $dup = Get-RpsCard $run.Recs @('DUPLICATE', 'DUPLICATE_REVIEW')
            if ($null -eq $dup) { continue }
            $claimsSeen++
            $heldRoom = Get-RpsCard $run.Recs @('ROOM_EQUIPMENT')
            if ($null -ne $heldRoom -and $heldRoom.Metadata.ContainsKey('TeamsPhoneBlockedSkus')) { $holdsSeen++ }
            $cb = if ($dup.Metadata.ContainsKey('CoveredBy')) { $dup.Metadata['CoveredBy'] } else { $null }
            $keys = if ($cb -is [System.Collections.IDictionary]) { @($cb.Keys | Sort-Object) } else { @() }
            if (($keys -join ',') -ne ((Get-RpsFlagged $dup | Sort-Object) -join ',')) { $failures.Add("$stack : CoveredBy names [$($keys -join ',')], the stamp [$((Get-RpsFlagged $dup) -join ',')]") }
            $rowSavings = (ConvertTo-StableDecimal $run.Row.$($script:rpsMoneyColumn))
            $found = Get-RpsBreaks $run.Recs $seat.Ctx.SkuList -RowSavings $rowSavings
            foreach ($brk in $found) {
                # E5 voice swaps E5 for SPE_E5_NOPSTNCONF, which includes everything 070 claimed here: the provider is replaced, not taken away.
                if ($brk -match '^(?<claimed>\S+) -> SPE_E5 removed by E5_VOICE$' -and @($script:rpsSku.SuiteIncludes['SPE_E5_NOPSTNCONF']) -contains $Matches['claimed']) { $swapsSeen++; continue }
                $failures.Add("$stack : $brk")
            }
            # The alternatives: 160 books its sum less what 070 puts forward for the standalone, and the row is the better of the two routes -- never the sum of both.
            $room = Get-RpsCard $run.Recs @('ROOM_EQUIPMENT')
            if ($null -ne $room -and $room.Metadata.ContainsKey('AlternativeToClaim')) {
                $alternativesSeen++
                $netted = (ConvertTo-StableDecimal $room.Metadata['NettedPriorClaim'])
                $total = Get-RpsAnnual (Get-RpsFlagged $room)
                $providers = [string[]]@($room.Metadata['AlternativeToClaim'] | ForEach-Object { [string]$dup.Metadata['CoveredBy'][$_] } | Select-Object -Unique)
                $routeA = (ConvertTo-StableDecimal $dup.Savings) + ($total - (Get-RpsAnnual $providers))
                $routeB = ((ConvertTo-StableDecimal $dup.Savings) - $netted) + $total
                $annual = (ConvertTo-StableDecimal $run.Row.'Annual License Cost (EUR)')
                if ((ConvertTo-StableDecimal $room.Savings) -ne ($total - $netted)) { $failures.Add("$stack : 160 books $($room.Savings), not its sum $total less $netted") }
                if ($rowSavings -ne [math]::Min($annual, [math]::Max($routeA, $routeB))) { $failures.Add("$stack : the row $rowSavings is not the better route (keep the provider $routeA, hand it back $routeB, cost $annual)") }
                if (-not ($routeB -gt $routeA)) { $failures.Add("$stack : keeping the provider ($routeA) is not the worse route ($routeB): the premise of the alternatives fails here") }
            }
        }
        $claimsSeen | Should -BeGreaterThan 10 -Because 'non-vacuity: the stacks carry a duplicate claim in this state'
        if ($Alt) { $alternativesSeen | Should -BeGreaterThan 0 -Because 'non-vacuity: a stack of kind (c) is among them in this state' }
        else { $alternativesSeen | Should -Be 0 -Because 'no kind (c) seat is reached in this state: a sign-in on record books nothing against Plan 2, and a Teams Phone licence holds the card' }
        $holdsSeen | Should -BeGreaterThan 0 -Because 'non-vacuity: a stack whose Teams Phone licence holds the card is among them in this state'
        $failures | Should -BeNullOrEmpty -Because "the invariant: $($failures -join ' | ')"
    }
}
# -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
Describe 'The sentences render whole through the real dashboard -- advisory, one fact each, inside the bullet budget' {
    BeforeAll {
        $script:rpsCardCases = [ordered]@{
            'rb-owner'   = { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') -NoSignIn }
            'rb-two'     = { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2', 'ATP_ENTERPRISE') -NoSignIn }
            'rb-keep'    = { New-RpsSeat -Skus @('SPB', 'EXCHANGEENTERPRISE') -NoSignIn -MailboxMb 60000 }
            'rb-keep-cn' = { New-RpsSeat -Skus @('SPB', 'EXCHANGEENTERPRISE') -NoSignIn -UnknownSize }
            'rb-covered' = { New-RpsSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'SPE_E3', 'AAD_PREMIUM') -NoSignIn -Created '' }
            'rb-long'    = { New-RpsSeat -Skus @('Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing', 'M365_F1', 'AAD_PREMIUM') -NoSignIn -Created '' }
        }
        $script:rpsCardRecs = @{}
        $script:rpsCardCards = @{}
        if ($script:rpsHasNode) {
            $rows = [ordered]@{}
            foreach ($name in $script:rpsCardCases.Keys) {
                $seat = & $script:rpsCardCases[$name]
                $run = Invoke-RpsSet $seat
                $rec = Get-RpsCard $run.Recs @('ROOM_EQUIPMENT')
                if ($null -eq $rec) { throw "case $name : no ROOM_EQUIPMENT card" }
                $script:rpsCardRecs[$name] = $rec
                $rows[$name] = New-RpsRenderRow -Name $name -Seat $seat -Rec $rec
            }
            $script:rpsCardCards = Invoke-RpsRender -Rows $rows -Folder (Join-Path $TestDrive 'render')
        }
    }

    It '<Case>: every bullet is a whole sentence of at most 40 words and opens on no pronoun or amount, and the new sentences are bullets of their own, once each' -Skip:(-not $script:rpsHasNode) -ForEach @(
        @{ Case = 'rb-owner'; Expect = 'b'; Claimed = @('AAD_PREMIUM_P2'); Provider = 'SPE_E5' }
        @{ Case = 'rb-two'; Expect = 'b'; Claimed = @('AAD_PREMIUM_P2', 'ATP_ENTERPRISE'); Provider = 'SPE_E5' }
        @{ Case = 'rb-keep'; Expect = 'c'; Claimed = @('EXCHANGEENTERPRISE'); Provider = 'SPB' }
        @{ Case = 'rb-keep-cn'; Expect = 'c'; Claimed = @('EXCHANGEENTERPRISE'); Provider = 'SPB' }
        @{ Case = 'rb-covered'; Expect = 'a'; Claimed = @('AAD_PREMIUM'); Provider = 'SPE_E3' }
    ) {
        $card = $script:rpsCardCards[$Case]
        $rec = $script:rpsCardRecs[$Case]
        Measure-RpsBullets $card $Case | Should -BeLessOrEqual 40
        $bullets = @(Get-RpsBullets $card)
        $sentences = switch ($Expect) {
            'b' { @((Get-RpsNoteB $Claimed $Provider).Trim() -csplit '(?<=[.!?])\s+(?=[A-Z0-9])') }
            'c' {
                $kept = [string[]]@($rec.Metadata['AlternativeToClaim'])
                $total = Get-RpsAnnual (Get-RpsFlagged $rec)
                @(((Get-RpsNoteAlt $Claimed $Provider) + (Get-RpsNoteIncrement (Get-RpsFlagged $rec) $kept $total ((ConvertTo-StableDecimal $rec.Metadata['NettedPriorClaim'])))).Trim() -csplit '(?<=[.!?])\s+(?=[A-Z0-9])')
            }
            'a' { @((Get-RpsNoteA $Claimed $Provider @('Microsoft_Teams_Rooms_Pro')).Trim() -csplit '(?<=[.!?])\s+(?=[A-Z0-9])') }
        }
        $sentences.Count | Should -BeGreaterThan 0
        foreach ($sentence in $sentences) {
            @($bullets | Where-Object { $_ -ceq $sentence }).Count | Should -Be 1 -Because "$Case : '$sentence' is one bullet of its own -- bullets: $($bullets -join ' || ')"
            @($sentence -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "$Case : '$sentence'"
            $sentence | Should -Not -Match '(?i)\b(remove|downgrade to|must|should)\b.*\.$' -Because "$Case : advisory, never directive -- '$sentence'"
        }
        $quietNote = (Get-RpsQuietNote).Trim()
        if ($rec.Text.Contains($quietNote)) {
            foreach ($sentence in @($quietNote -csplit '(?<=[.!?])\s+(?=[A-Z0-9])')) { @($bullets | Where-Object { $_ -ceq $sentence }).Count | Should -Be 1 -Because "$Case : the telephone sentence '$sentence' is one bullet of its own" }
        }
        if ($rec.Savings -gt 0) {
            $rec.Text.EndsWith(" Potential annual savings: $(Format-RpsEuro $rec.Savings)") | Should -BeTrue -Because "$Case : the money sentence stays last"
            @(Get-RpsChips $card) | Should -Be @("Potential annual savings: $(Format-RpsEuro $rec.Savings)") -Because "$Case : the one chip is the card's own figure"
        } else {
            @(Get-RpsChips $card).Count | Should -Be 0 -Because "$Case : a card that books nothing has no euro chip"
        }
    }

    It 'a frontline suite as the provider, beside a Rooms licence with a long name and no catalogue row: the sentence pair stays inside the bullet bar' -Skip:(-not $script:rpsHasNode) {
        $rec = $script:rpsCardRecs['rb-long']
        $rec.Text | Should -Match 'also put forward by the duplicate-coverage assessment|stays covered if' -Because "non-vacuity: the seat reaches a sentence of this change -- $($rec.Text)"
        Measure-RpsBullets $script:rpsCardCards['rb-long'] 'rb-long' | Should -BeLessOrEqual 40
    }
}

# -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
Describe 'Build-RemediationPlan for the seats of this change -- what the plan says before and after' {
    BeforeAll {
        function script:Get-RpsPlan {
            param($Run)
            return (Build-RemediationPlan -UserRows @($Run.Run.Row) -ActionData $script:rpsActions -SkuData $script:rpsSku)
        }
        $script:rpsOrdinaryStep = 'Remove the standalone SKU already included in the assigned suite'
        $script:rpsJointStep = 'Review the account''s listed license changes together; Before removing a license, confirm that any entitlement being relied on is provided by a license the account will retain'
        function script:Get-RpsPackages {
            param($Plan)
            return @($Plan.Phases | ForEach-Object { $_.Packages })
        }
    }

    It 'the owner''s seat: one package, the whole cost, filed under the duplicate action (the single-claimant rule), and the plan''s total is the row (no figure moved)' {
        $run = Get-RpsRun 'owner-2a' { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') -NoSignIn }
        $plan = Get-RpsPlan $run
        $packages = @(Get-RpsPackages $plan)
        $packages.Count | Should -Be 1
        $packages[0].Tags | Should -Contain 'DUPLICATE'
        $packages[0].SavingsEUR | Should -BeOfType ([decimal])
        $packages[0].SavingsEUR | Should -Be (Get-RpsAnnual @('SPE_E5', 'AAD_PREMIUM_P2'))
        $plan.Totals.SavingsEUR | Should -Be $run.Run.Row.$($script:rpsMoneyColumn)
        # Owner ruling 2026-11-22: one package per account and the reconciled amount stay (the package label can hold savings from more than one action on the account), but the step must be
        # safe to follow. The proposal never directs the removal of Entra ID P2 on the strength of an E5 license the same row also puts forward for removal: the step is the review instruction.
        $packages[0].UserCount | Should -Be 1
        $packages[0].Steps | Should -BeExactly $script:rpsJointStep
        $packages[0].Steps | Should -Not -Match 'already included in the assigned suite' -Because 'the suite is among the licenses this row puts forward for removal'
        @($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Steps -match 'already included in the assigned suite' }).Count | Should -Be 0 -Because 'no package of this plan tells the reader to rely on the suite'
    }

    It 'the seat where the two removals were alternatives, now held for the telephone service: one package, 070''s figure alone (the standalone goes, E5 stays), filed under the duplicate action, with the ordinary step' {
        $run = Get-RpsRun 'e5-mcoev' { New-RpsSeat -Skus @('SPE_E5', 'MCOEV') -NoSignIn -Created '' -NoPstn }
        @($run.Run.Recs | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' -and $_.Savings -gt 0 }).Count | Should -Be 0 -Because 'non-vacuity: the room card is held and books nothing on this seat'
        $plan = Get-RpsPlan $run
        $packages = @(Get-RpsPackages $plan)
        $packages.Count | Should -Be 1
        $packages[0].Tags | Should -Contain 'DUPLICATE'
        $packages[0].SavingsEUR | Should -BeOfType ([decimal])
        $packages[0].SavingsEUR | Should -Be 104.40d -Because 'the package removes the duplicate only: the standalone Teams Phone licence, at 070''s figure'
        $plan.Totals.SavingsEUR | Should -Be $run.Run.Row.$($script:rpsMoneyColumn)
        # 160 books no removal beside the duplicate, so the ordinary step stands: the suite it relies on is not among the licenses this row puts forward.
        $packages[0].Steps | Should -BeExactly $script:rpsOrdinaryStep
    }
    It '(control) the room on which 160 books nothing, so E5 genuinely remains: one package under the duplicate action, the standalone''s own figure, and the ordinary duplicate-removal step' {
        # No call logs: the room card is then the telephone hold (it books nothing either way) and the E5 voice card, which needs the logs, stays out of the package.
        $run = Get-RpsRun 'owner-2b-plan' { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') -NoSignIn -Created '' -NoPstn }
        @($run.Run.Recs | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' -and $_.Savings -gt 0 }).Count | Should -Be 0 -Because 'non-vacuity: the room card books nothing on this seat'
        $plan = Get-RpsPlan $run
        $dup = @(Get-RpsPackages $plan | Where-Object { $_.Tags -contains 'DUPLICATE' })
        $dup.Count | Should -Be 1
        $dup[0].SavingsEUR | Should -BeOfType ([decimal])
        $dup[0].SavingsEUR | Should -Be (Get-RpsAnnual @('AAD_PREMIUM_P2'))
        $dup[0].Steps | Should -BeExactly $script:rpsOrdinaryStep
    }
    It '(control) a member account holding E5 and Entra ID P2: the ordinary duplicate-removal step' {
        $run = Get-RpsRun 'member-plan' { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') -Mailbox 'UserMailbox' }
        $dup = @(Get-RpsPackages (Get-RpsPlan $run) | Where-Object { $_.Tags -contains 'DUPLICATE' })
        $dup.Count | Should -Be 1
        $dup[0].Steps | Should -BeExactly $script:rpsOrdinaryStep
    }
    It 'a package holding both kinds of account: one package, the sum of both rows, the ordinary step with the exception counted and then the review instruction' {
        $affected = Get-RpsRun 'owner-2a' { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') -NoSignIn }
        $ordinary = Get-RpsRun 'owner-2b-plan' { New-RpsSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2') -NoSignIn -Created '' -NoPstn }
        $plan = Build-RemediationPlan -UserRows @($ordinary.Run.Row, $affected.Run.Row) -ActionData $script:rpsActions -SkuData $script:rpsSku
        $dup = @(Get-RpsPackages $plan | Where-Object { $_.Tags -contains 'DUPLICATE' })
        $dup.Count | Should -Be 1 -Because 'one package per account, and both accounts are filed under the same action'
        $dup[0].UserCount | Should -Be 2
        $dup[0].SavingsEUR | Should -Be ((ConvertTo-StableDecimal $ordinary.Run.Row.$($script:rpsMoneyColumn)) + (ConvertTo-StableDecimal $affected.Run.Row.$($script:rpsMoneyColumn)))
        $dup[0].Steps | Should -BeExactly "$($script:rpsOrdinaryStep), except on the 1 room or equipment account(s) whose assessment also lists another license for removal; For those accounts: $($script:rpsJointStep)"
    }
    It 'the seat where a Rooms licence covers: the plan is the row, both licences go' {
        $run = Get-RpsRun 'pro-e3-p1' { New-RpsSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'SPE_E3', 'AAD_PREMIUM') -NoSignIn -Created '' }
        $plan = Get-RpsPlan $run
        $plan.Totals.SavingsEUR | Should -Be (Get-RpsAnnual @('AAD_PREMIUM', 'SPE_E3'))
    }
}

# -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
Describe 'The premise of the alternatives -- every licence 160 can book as a provider costs more than everything 070 can put forward against it' {
    BeforeAll {
        $script:rps070 = @($script:rpsScenarios | Where-Object { $_._SourceFile -like '*070-DuplicateDetection.ps1' })
        if ($script:rps070.Count -ne 1) { throw "expected one scenario file 070-DuplicateDetection.ps1, found $($script:rps070.Count)" }
        # What 160 reads as room-permitted: its own patterns and the two catalogue sets.
        function script:Test-RpsRoomPermitted {
            param([string]$Sku)
            foreach ($pattern in @('MEETING_ROOM', 'MTR_PREM', 'MCOCAP', 'Microsoft_Teams_Rooms')) { if ($Sku -match $pattern) { return $true } }
            if ($script:rpsSku.CallingPlanSkus -and $script:rpsSku.CallingPlanSkus.Contains($Sku)) { return $true }
            if ($script:rpsSku.TeamsPhoneSkus -and $script:rpsSku.TeamsPhoneSkus.Contains($Sku)) { return $true }
            return $false
        }
        # Why 160 books the better route without asking which one it is: the other route (keep the provider, remove the standalone) is the better one only where the provider costs no more
        # than the licences 070 puts forward against it. For every priced, assessable licence with a catalogue row that is not room-permitted (the licences 160 books), a room holds it beside every
        # priced licence 160 keeps -- the room-permitted ones that are not Teams Rooms licences (070 never puts a Rooms licence forward beside another kind) and Exchange Online Plan 2 -- and 070,
        # alone on that seat, says what it puts forward against it. A provider whose annual price is not above those licences' annual prices breaks the premise.
        function script:Get-RpsPremiseBreaks {
            $names = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($key in $script:rpsSku.SuiteIncludes.Keys) { [void]$names.Add([string]$key) }
            foreach ($key in $script:rpsSku.MonthlyPrices.Keys) { [void]$names.Add([string]$key) }
            foreach ($key in @($script:rpsSku.CallingPlanSkus)) { [void]$names.Add([string]$key) }
            foreach ($key in @($script:rpsSku.TeamsPhoneSkus)) { [void]$names.Add([string]$key) }
            $kept = @($names | Where-Object {
                    (((Test-RpsRoomPermitted $_) -and ($_ -notmatch 'MEETING_ROOM|MTR_PREM|Microsoft_Teams_Rooms')) -or ($_ -in @('EXCHANGEENTERPRISE', 'EXCHANGE_S_ENTERPRISE'))) -and ((Get-SkuMonthlyPrice $_) -gt 0)
                } | Sort-Object)
            $providers = @($names | Where-Object {
                    (-not (Test-RpsRoomPermitted $_)) -and (Test-SkuIsAssessable -Sku $_) -and ((Get-SkuMonthlyPrice $_) -gt 0) -and $script:rpsSku.SuiteIncludes.ContainsKey($_)
                } | Sort-Object)
            $breaks = [System.Collections.Generic.List[string]]::new()
            $reached = 0
            foreach ($provider in $providers) {
                $seat = New-RpsSeat -Skus (@($provider) + @($kept | Where-Object { $_ -ne $provider })) -NoSignIn
                Reset-ScenarioErrorTotal
                $recs = @(Invoke-Scenarios -Scenarios $script:rps070 -Context $seat.Ctx -TenantContext $seat.Tenant)
                if ((Get-ScenarioErrorTotal) -gt 0) { throw "scenario 070 threw on the seat of $provider" }
                $card = Get-RpsCard $recs @('DUPLICATE', 'DUPLICATE_REVIEW')
                if ($null -eq $card -or -not $card.Metadata.ContainsKey('CoveredBy')) { continue }
                $against = @($card.Metadata['FlaggedSkus'] | Where-Object { ($kept -contains $_) -and ([string]$card.Metadata['CoveredBy'][$_] -eq $provider) })
                if ($against.Count -eq 0) { continue }
                $reached++
                $providerAnnual = Get-RpsAnnual @($provider); $againstAnnual = Get-RpsAnnual $against
                if ($providerAnnual -le $againstAnnual) { $breaks.Add("$provider costs $providerAnnual a year and 070 puts forward $($against -join '+') ($againstAnnual) against it") }
            }
            return @{ Breaks = [string[]]$breaks.ToArray(); Providers = $providers.Count; Reached = $reached; Kept = [string[]]$kept }
        }
        $script:rpsPremise = Get-RpsPremiseBreaks
    }

    It 'on the shipped catalogue no provider 160 can book is cheaper than what 070 puts forward against it (so no code is written for the route that keeps the provider)' {
        $script:rpsPremise.Providers | Should -BeGreaterThan 40 -Because 'non-vacuity: the providers the scan reads'
        $script:rpsPremise.Kept | Should -Contain 'MCOEV' -Because 'non-vacuity: the Teams Phone licence is among the licences kept'
        $script:rpsPremise.Kept | Should -Contain 'EXCHANGEENTERPRISE' -Because 'non-vacuity: so is Plan 2'
        $script:rpsPremise.Kept | Should -Not -Contain 'Microsoft_Teams_Rooms_Pro' -Because 'a Rooms licence is not claimed against a provider that is not one'
        $script:rpsPremise.Reached | Should -BeGreaterThan 8 -Because 'non-vacuity: 070 puts the kept licences forward against a good many providers'
        $script:rpsPremise.Breaks | Should -BeNullOrEmpty -Because "$($script:rpsPremise.Breaks -join ' | ')"
    }

    It 'the check can fail: with Microsoft 365 E5 priced below the Teams Phone licence it covers, it names Microsoft 365 E5, and with the price back it does not' {
        $prices = $script:rpsSku.MonthlyPrices
        $original = $prices['SPE_E5']
        $prices['SPE_E5'] = [decimal]1.00
        try { $cheap = Get-RpsPremiseBreaks }
        finally { $prices['SPE_E5'] = $original }
        @($cheap.Breaks | Where-Object { $_ -like 'SPE_E5 costs*' }).Count | Should -Be 1 -Because "the breaks: $($cheap.Breaks -join ' | ')"
        $prices['SPE_E5'] | Should -Be $original -Because 'the price is back'
        $script:rpsPremise.Breaks | Should -BeNullOrEmpty
    }
}