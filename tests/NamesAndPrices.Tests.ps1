# NamesAndPrices.Tests.ps1 -- ten catalogue names, 32 price rows and the Entra Suite Step-Up's price (owner approval 2026-10-11),
# and the code each price forces.
#
# Before: a licence with a name and no price row reads as PAID at an unknown price (adds nothing to the cost, is named on
# cards, makes 070 hedge a duplicate beside it); a 0.00 row reads FREE. Now 22 licences are priced, ten read free, the Entra
# Suite Step-Up for Entra ID P2 is priced 7.80 (it was a 0.00 placeholder), the retired Dynamics Marketing placeholder row is
# gone, and the catalogue names ten more part numbers (tools/Update-SkuFriendlyNames.ps1). A price is a money change, so the
# code that reads these licences moves with it:
#   - the verified-free pattern (two byte-identical copies: the pricing-gap warning and the renewal-alert list) gains seven
#     exact part numbers;
#   - the Step-Up is a PAID identity licence: it joins the identity-only list (050 stays silent on P2 + Step-Up, 030/040 name the
#     held licences) and 200 keeps the P2 it requires; 232's Step-Up arm, with the Step-Up dearer than Governance, books nothing;
#   - Teams Premium: M365_TEAMS_PREMIUM and the departmental spelling join 095's shelfware map and its organiser branch, so 095
#     claims an idle seat first and 100's Copilot overlap stands down on its stamp (one claimant per seat);
#   - the executive summary's Teams Rooms row counts the without-Audio-Conferencing Pro and Basic rooms;
#   - 070 sees Intune Plan 2 beside Microsoft 365 E3 as a priced, understood duplicate.
# The 2026-10-12 follow-up that PR #356's review filed lives here too, on the same harness: 100's Copilot reclaim stands down
# beside a booked shared-mailbox removal (the F4 class, one block further up the scenario).
# Every fixture is synthetic (contoso.com); grid seats are built the way tools/SeatSweep.Worker.ps1 builds them. A scenario that
# stands down returns $null, and @(... Evaluate ...) of a null is ONE element: results are counted NON-NULL.
using module ..\modules\Classes.psm1

Set-StrictMode -Version Latest

Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -DisableNameChecking
Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force -DisableNameChecking

BeforeAll {
    Set-StrictMode -Version Latest
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force -DisableNameChecking
    $script:npRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:npSku = Initialize-SkuData -ScriptRoot $script:npRoot -WarningAction SilentlyContinue
    $script:npGrid = Import-PowerShellDataFile -Path "$PSScriptRoot\..\tools\SeatSweep.Grid.psd1" -SkipLimitCheck
    $script:npScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:npEur = [string][char]0x20AC
    $script:npStepUp = 'Microsoft_Entra_Suite_Step_Up_for_Microsoft_Entra_ID_P2'

    # The 22 new priced rows plus the Step-Up (priced 7.80 in place of its 0.00 placeholder): the owner-approved figures,
    # written out here independently of the file under test. EUR, excluding VAT, retail, annual commitment paid
    # annually, per user per month. The three Customer Insights offers the owner priced are TENANT subscriptions
    # (AppliesTo Company) and stay OUT of the list: Build-UserContext sums every held part number into AnnualCost with
    # no tenant-licence filter, so a per-tenant figure on one holder's row books the whole subscription on that
    # account's removal card (18,152.04 on Microsoft 365 E3 + the base licence, measured in review) -- and the audit
    # collects no Dynamics usage (the Dynamics rule in Get-LoaPricingCoverage). They read as paid at an unknown price.
    $script:npPriced = [ordered]@{
        'ENTRA_ID_GOVERNANCE_FLW'                                   = 4.10d
        'ENTRA_ID_GOVERNANCE_P2'                                    = 3.50d
        'INTUNE_P2'                                                 = 3.50d
        'INTUNE_CLOUD_PKI'                                          = 1.73d
        'INTUNE_EAM'                                                = 1.73d
        'Microsoft_Intune_Advanced_Analytics'                       = 4.30d
        'M365_TEAMS_PREMIUM'                                        = 8.70d
        'Teams_Premium_(for_Departments)'                           = 8.70d
        'MCOPSTN_5'                                                 = 5.20d
        'Microsoft_Teams_Calling_Plan_pay_as_you_go_(country_zone_1)' = 1.73d
        'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing'      = 34.70d
        'MICROSOFT_365_E7'                                          = 91.92d
        'AGENT_365'                                                 = 13.00d
        'VISIO_PLAN1_DEPT'                                          = 4.30d
        'PROJECT_PLAN3_DEPT'                                        = 26.00d
        'PROJECT_PLAN1_DEPT'                                        = 8.70d
        'POWER_BI_PRO_DEPT'                                         = 12.10d
        'PBI_PREMIUM_PER_USER_DEPT'                                 = 20.80d
        'Viva_Glint_Standalone'                                     = 1.73d
        'VIVA_LEARNING'                                             = 3.50d
        'PRIVACY_MANAGEMENT_RISK'                                   = 4.30d
        'PRIVA_RISK_MANAGEMENT'                                     = 4.30d
        'Microsoft_Entra_Suite_Step_Up_for_Microsoft_Entra_ID_P2'   = 7.80d
    }
    # The ten explicit 0.00 rows.
    $script:npFree = @('RMSBASIC', 'MICROSOFT_BUSINESS_CENTER', 'Microsoft_Teams_Rooms_Basic_without_Audio_Conferencing', 'SMB_APPS',
                       'Microsoft_365_E3_Extra_Features', 'M365_E5_SUITE_COMPONENTS', 'Microsoft365_Lighthouse', 'VIRTUAL_AGENT_USL',
                       'MICROSOFT_SUSTAINABILITY_MANAGER_PREMIUM_USL_ADDON', 'Microsoft_Cloud_for_Sustainability_USL')
    # The seven exact part numbers the verified-free pattern gained (RMSBASIC and MICROSOFT_BUSINESS_CENTER were on it already,
    # and the without-Audio-Conferencing Basic room prefix-matches Microsoft_Teams_Rooms_Basic).
    $script:npNewFreeRx = @('SMB_APPS', 'Microsoft_365_E3_Extra_Features', 'M365_E5_SUITE_COMPONENTS', 'Microsoft365_Lighthouse',
                            'VIRTUAL_AGENT_USL', 'MICROSOFT_SUSTAINABILITY_MANAGER_PREMIUM_USL_ADDON', 'Microsoft_Cloud_for_Sustainability_USL')
    # The ten names the refresh tool added, as Microsoft's licensing list writes them (read 2026-10-11).
    $script:npNewNames = [ordered]@{
        'Dynamics_365_Customer_Service_Digital_Messaging_Partner_Sandbox' = 'Dynamics 365 Customer Service Digital Messaging Partner Sandbox'
        'DYN365_MARKETING_APP'                                            = 'Dynamics 365 Marketing App'
        'Microsoft 365 A3 Suite features for faculty'                     = 'Microsoft 365 A3 Suite features for faculty'
        'Microsoft_Copilot_for_Finance_trial'                             = 'Microsoft 365 Copilot for Finance (Preview)'
        'MCOPSTN_5'                                                       = 'Microsoft 365 Domestic Calling Plan (120 min)'
        'Microsoft_Teams_Calling_Plan_pay_as_you_go_(country_zone_1)'     = 'Microsoft Teams Calling Plan pay-as-you-go (country zone 1)'
        'M365_TEAMS_PREMIUM'                                              = 'Microsoft Teams Premium'
        'VIDEO_INTEROP'                                                   = 'Skype Meeting Video Interop for Skype for Business'
        'MICROSOFT_365_E7'                                                = 'Microsoft 365 E7'
        'AGENT_365'                                                       = 'Agent 365'
    }

    # ---- seats: the way tools/SeatSweep.Worker.ps1 builds them, from the grid's Base and a shape's traits ----
    function script:Copy-NpValue {
        param($Value)
        if ($Value -is [hashtable]) {
            $copy = $Value.Clone()
            foreach ($key in @($Value.Keys)) { $copy[$key] = Copy-NpValue -Value $Value[$key] }
            return $copy
        }
        if ($Value -is [array]) { return , @($Value | ForEach-Object { Copy-NpValue -Value $_ }) }
        return $Value
    }
    function script:New-NpSeat {
        param([string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [string]$Family = 'Enterprise', [switch]$Pstn)
        if (-not $script:npGrid.Shapes.ContainsKey($Shape)) { throw "no grid shape '$Shape'" }
        $ctx = [UserContext]::new()
        foreach ($k in $script:npGrid.Base.Keys) { $ctx.$k = $script:npGrid.Base[$k] }
        foreach ($tn in @($script:npGrid.Shapes[$Shape])) {
            $bag = $script:npGrid.Traits[$tn]
            foreach ($k in $bag.Keys) {
                if ($k.StartsWith('_')) { throw "the harness does not model $k ($tn)" }
                $ctx.$k = $bag[$k]
            }
        }
        foreach ($k in $Override.Keys) { $ctx.$k = $Override[$k] }
        $ctx.SkuList = [string[]]$Skus
        # Build-UserContext's cost split (UserContext.psm1, "Per-user cost"), the way the sweep worker applies it: a
        # tenant-level part number contributes to no per-user figure and a Dynamics 365 app licence goes to the
        # unassessed cost instead of AnnualCost.
        $monthly = [decimal]0
        $unassessed = [decimal]0
        $unassessedHeld = [System.Collections.Generic.List[string]]::new()
        foreach ($s in $Skus) {
            if (Test-SkuIsTenantLevel -Sku $s -SkuData $script:npSku) { continue }
            if (Test-SkuIsUnassessedApp -Sku $s -SkuData $script:npSku) { $unassessed += (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $s)); $unassessedHeld.Add($s); continue }
            $monthly += (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $s))
        }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        # Both fields, as Build-UserContext sets them: Get-UnassessedLicenceClause reads the part numbers AND the yearly price, and says
        # nothing when either is missing, so a seat with only the total never rendered the clause in this file's probes.
        $ctx.UnassessedAnnualCost = [math]::Round($unassessed * 12, 2); $ctx.UnassessedSkus = [string[]]@($unassessedHeld)
        $ctx.LicenseFriendly = ($Skus -join '+')
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:npSku.SuiteIncludes -DisabledPlans $null
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        # Build-UserContext derives these two from the held SKUs through ONE helper; 070 reads the flag.
        $ctx.UnknownSkus = @(Get-LoaUnknownSkus -SkuList $Skus -SkuData $script:npSku)
        $ctx.HasUnknownSku = $ctx.UnknownSkus.Count -gt 0
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = @{}
        foreach ($k in $script:npGrid.Tenant.Keys) { $tenant[$k] = Copy-NpValue -Value $script:npGrid.Tenant[$k] }
        $tenant.SkuData = $script:npSku; $tenant.TenantFamily = $Family
        $tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
        $tenant.Lookups = @{ Activations = @{} }; $tenant.UserLicenseOffTokensMap = @{}
        if ($Pstn) {
            # The grid's PstnData axis: the call log was collected and the seat's profile is an authoritative zero.
            $tenant.AvailableData = @($tenant.AvailableData) + 'PstnData'
            foreach ($k in $script:npGrid.TenantWithPstn.Keys) { $tenant[$k] = Copy-NpValue -Value $script:npGrid.TenantWithPstn[$k] }
        }
        return @{ Ctx = $ctx; Tenant = $tenant }
    }
    function script:Get-NpDefinition {
        param([string]$Tag)
        $found = @($script:npScenarios | Where-Object { $_.Tag -eq $Tag })
        if ($found.Count -ne 1) { throw "expected one scenario definition tagged '$Tag', found $($found.Count)" }
        return $found[0]
    }
    # One scenario's REAL Evaluate on a fresh seat, its NON-NULL cards (a scenario that stands down returns $null, and
    # @($null).Count is 1), each tagged the way Invoke-Scenarios tags it when the card leaves its Tag empty.
    function script:Invoke-NpEval {
        param([string]$Def, [string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [hashtable]$Prior = @{}, [switch]$Pstn)
        $definition = Get-NpDefinition -Tag $Def
        $seat = New-NpSeat -Shape $Shape -Skus $Skus -Override $Override -Pstn:$Pstn
        $out = @(& $definition.Evaluate $seat.Ctx $Prior $seat.Tenant | Where-Object { $null -ne $_ })
        foreach ($rec in $out) { if (-not $rec.Tag) { $rec.Tag = $definition.Tag } }
        return , $out
    }
    # Several scenarios in priority order through the engine, so each sees the cards before it.
    function script:Invoke-NpChain {
        param([string[]]$Defs, [string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [object[]]$Stubs = @())
        # Invoke-Scenarios runs them in the order given (Import-Scenarios hands them over sorted), so a stub earlier card goes FIRST.
        $definitions = @($Stubs) + @($Defs | ForEach-Object { Get-NpDefinition -Tag $_ })
        $seat = New-NpSeat -Shape $Shape -Skus $Skus -Override $Override
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $definitions -Context $seat.Ctx -TenantContext $seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw "a scenario threw on $Shape / $($Skus -join '+')" }
        return , $recs
    }
    # An earlier card, as a scenario that ran before would leave it: one rec under $Tag naming $Sku in FlaggedSkus.
    function script:New-NpClaim {
        param([string]$Tag, [string]$Sku, [decimal]$Savings = 100)
        @{
            Tag = $Tag; Category = 'Stub'; Tier = 2; Confidence = 'Medium'; Priority = 1; DependsOn = @()
            Evaluate = {
                param($ctx, $pr, $tenant)
                $r = [Recommendation]::new()
                $r.Tag = $Tag; $r.Text = 'prior stub'; $r.Savings = $Savings; $r.Tier = 2; $r.Confidence = 'Medium'
                $r.Metadata.FlaggedSkus = [string[]]@($Sku)
                return $r
            }.GetNewClosure()
        }
    }
    function script:Get-NpFlagged {
        param($Rec)
        if ($Rec.Metadata -and $Rec.Metadata.ContainsKey('FlaggedSkus')) { return @($Rec.Metadata['FlaggedSkus']) }
        return @()
    }
    # The text of the [regex]'...' literal a variable is assigned in a module, read off disk through the parser.
    function script:Get-NpRegexLiteral {
        param([string]$Path, [string]$Variable)
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
        if ($errors.Count -gt 0) { throw "$Path does not parse" }
        $assigns = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq $Variable }, $true))
        if ($assigns.Count -ne 1) { throw "expected one assignment to $Variable in $Path, found $($assigns.Count)" }
        $literals = @($assigns[0].Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true))
        if ($literals.Count -ne 1) { throw "expected one string literal in the assignment to $Variable, found $($literals.Count)" }
        return [string]$literals[0].Value
    }
    # A subscribedSkus-shaped object and a one-row user table for the executive summary.
    function script:New-NpSubscribedSku {
        param([string]$Part, [int]$Consumed = 1, [int]$Prepaid = 100)
        [PSCustomObject]@{
            SkuPartNumber = $Part; ConsumedUnits = $Consumed; CapabilityStatus = 'Enabled'; AppliesTo = 'User'
            PrepaidUnits = [PSCustomObject]@{ Enabled = $Prepaid; Warning = 0; Suspended = 0 }
            ServicePlans = @([PSCustomObject]@{ AppliesTo = 'User' })
        }
    }
    function script:New-NpUserRow {
        [PSCustomObject]@{
            'User Principal Name' = 'user@contoso.com'; 'Assessment Category' = 'No Findings'; 'Annual License Cost (EUR)' = [decimal]0
            'Estimated Annual Savings (EUR)' = [decimal]0; 'Assigned Licenses' = 'Microsoft 365 E3'; 'Assessment' = ''
            'Security Coverage' = 'Basic'; 'Compliance Coverage' = 'Basic'; 'Mailbox Type' = 'UserMailbox'; 'User Type' = 'Member'
            'Admin Roles' = ''; 'Litigation Hold' = ''; 'Department' = ''; 'Missing Data Sources' = ''; 'All Tags' = ''
        }
    }
    function script:Get-NpRoomsRows {
        param([object[]]$Subscribed)
        $summary = @(Build-ExecutiveSummary -UserRows @(New-NpUserRow) -SkuInventoryData @{} -SubscribedSkus $Subscribed)
        return , @($summary | Where-Object { $_.Category -like 'Teams Rooms:*' })
    }
}

Describe 'Customer license labels' {
    It 'has a product label for every entry in the shipped price list' {
        $missing = @($script:npSku.MonthlyPrices.Keys | Where-Object {
            [string]::IsNullOrWhiteSpace($script:npSku.FriendlyNames[$_]) -or $script:npSku.FriendlyNames[$_] -eq $_
        })
        $missing | Should -BeNullOrEmpty
    }
    It 'keeps product punctuation and group annotations while resolving each code' {
        Format-LoaLicenseList 'SPE_E5; POWER_BI_PRO' 'SPE_E5+POWER_BI_PRO' | Should -BeExactly 'Microsoft 365 E5; Power BI Pro'
        Format-LoaLicenseList 'Enterprise Mobility + Security E3; AAD_PREMIUM (2 plans disabled)' |
            Should -BeExactly 'Enterprise Mobility + Security E3; Microsoft Entra ID P1 (2 plans disabled)'
        Format-LoaLicenseList 'SPE_E5; Unmapped_SKU' | Should -BeExactly 'Microsoft 365 E5; Unmapped_SKU'
        Format-LoaLicenseList '[UNLICENSED]' | Should -BeExactly '[UNLICENSED]'
    }
    It 'resolves archived error evidence without rewriting other identifiers' {
        $errors = 'POWER_BI_PRO: CountViolation; PROJECT_P1: CountViolation'
        $text = Format-LoaLicenseErrorEvidence "X_POWER_BI_PRO: CountViolation | $errors." $errors
        $text | Should -BeExactly "X_POWER_BI_PRO: CountViolation | Power BI Pro: CountViolation; $(Resolve-SkuFriendlyName 'PROJECT_P1'): CountViolation."
    }
}

Describe 'Names and prices 2026-10-11 -- the price list' {
    It 'prices the 22 new licences and the Step-Up at the owner-approved figures, none of them in the free set' {
        $script:npPriced.Count | Should -Be 23 -Because 'non-vacuity: 22 new licences plus the Step-Up'
        $bad = [System.Collections.Generic.List[string]]::new()
        foreach ($sku in $script:npPriced.Keys) {
            $row = $script:npSku.MonthlyPrices.ContainsKey($sku)
            $got = (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $sku))
            if (-not $row) { $bad.Add("$sku has no price row") }
            elseif ($got -ne (ConvertTo-StableDecimal $script:npPriced[$sku])) { $bad.Add("$sku reads $got, approved $($script:npPriced[$sku])") }
            if ($script:npSku.FreeSkuSet.Contains($sku)) { $bad.Add("$sku is priced above zero and still in FreeSkuSet") }
        }
        @($bad) | Should -BeNullOrEmpty -Because ($bad -join '; ')
    }

    It 'gives the Entra Suite Step-Up 7.80 in place of its 0.00 placeholder' {
        $script:npSku.FreeSkuSet.Contains($script:npStepUp) | Should -BeFalse -Because 'a 0.00 row made it free to every scenario'
        (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $script:npStepUp)) | Should -Be (7.8d)
        (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $script:npStepUp)) | Should -BeGreaterThan ((ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'ENTRA_ID_GOVERNANCE'))) `
            -Because 'the Step-Up is dearer than the Governance licence it would replace, which is why 232 books nothing on it'
    }

    It 'gives the ten free licences an explicit 0.00 row, in the free set and recognised free' {
        $script:npFree.Count | Should -Be 10 -Because 'non-vacuity: ten free licences'
        $bad = [System.Collections.Generic.List[string]]::new()
        foreach ($sku in $script:npFree) {
            if (-not $script:npSku.MonthlyPrices.ContainsKey($sku)) { $bad.Add("$sku has no price row"); continue }
            if ((ConvertTo-StableDecimal $script:npSku.MonthlyPrices[$sku]) -ne 0) { $bad.Add("$sku is not 0.00") }
            if (-not $script:npSku.FreeSkuSet.Contains($sku)) { $bad.Add("$sku is not in FreeSkuSet") }
            if (-not (Test-SkuRecognisedFree -Sku $sku -SkuData $script:npSku)) { $bad.Add("$sku is not recognised free") }
        }
        @($bad) | Should -BeNullOrEmpty -Because ($bad -join '; ')
    }

    It 'drops the retired Dynamics Marketing placeholder, keeps MCOPSTNC as the one 0.00 placeholder (Customer Insights is priced at the tenant figure since 2026-10-12), and holds 268 rows' {
        $script:npSku.MonthlyPrices.ContainsKey('DYN365_BUSINESS_MARKETING') | Should -BeFalse -Because 'retired; owner-agreed 2026-10-08'
        # 2026-10-12: Dynamics_365_Customer_Insights was a 0.00 placeholder (unverified); the owner priced it at the Customer
        # Insights plan's per-tenant figure. A priced licence is no longer in the free set.
        (ConvertTo-StableDecimal $script:npSku.MonthlyPrices['Dynamics_365_Customer_Insights']) | Should -Be 1473.00 -Because 'it was a 0.00 placeholder until the owner priced it'
        $script:npSku.FreeSkuSet.Contains('Dynamics_365_Customer_Insights') | Should -BeFalse
        $script:npSku.MonthlyPrices.ContainsKey('MCOPSTNC') | Should -BeTrue -Because 'MCOPSTNC keeps its 0.00 row'
        (ConvertTo-StableDecimal $script:npSku.MonthlyPrices['MCOPSTNC']) | Should -Be 0
        # 232 rows before, +32 new, the Step-Up replaced in place, -1 dropped (263); 2026-10-12: +8 rows (three Dynamics user
        # licences, three Customer Insights offers, two Dataverse capacities; Customer Insights and the extra file storage
        # edited in place; D365_MARKETING_USER already carried its 0.00 row). 2026-10-14: -1, the PURVIEW_SUITE_FLW
        # row (6.00, no source: the part number is on no Microsoft page; the product is F5 Compliance renamed). 2026-10-25: -2,
        # POWER_AUTOMATE_PER_USER (13.00) and POWER_AUTOMATE_PREMIUM (14.00), part numbers on no Microsoft list (owner decision).
        $script:npSku.MonthlyPrices.Count | Should -Be 268
        ($script:npPriced.Count - 1 + $script:npFree.Count) | Should -Be 32 -Because 'non-vacuity: 22 priced + 10 free are the 32 new rows'
        # A licence that lost its row reads as paid at an unknown price, and a Dynamics app is not assessed.
        Test-SkuRecognisedFree -Sku 'DYN365_BUSINESS_MARKETING' -SkuData $script:npSku | Should -BeFalse
        $script:npSku.FreeSkuSet.Contains('DYN365_BUSINESS_MARKETING') | Should -BeFalse
    }

    It 'prices the Customer Insights offers at the tenant figure, and no per-user figure carries it (the #356 review, re-based 2026-10-12)' {
        # A tenant subscription priced per user booked its whole figure on the first holder's whole-account card:
        # Microsoft 365 E3 + the base licence booked 18,152.04 at Tier 1 High on a disabled account when the rows were first
        # put in (476.04 without them). The three rows were kept OUT of the list for that reason. They are IN now, at the
        # owner's figures (1,473.00 and 866.50 per tenant per month), because Build-UserContext keeps a tenant-level part
        # number out of every per-user cost (Test-SkuIsTenantLevel) and SummaryEngine counts the subscription once, in the
        # tenant's spend. The probe: 010 / 040 / 050 on Microsoft 365 E3 + the base licence book the E3 figure only.
        $approved = [ordered]@{ 'DYN365_CUSTOMER_INSIGHTS_BASE' = 1473.00d; 'DYN365_CUSTOMER_INSIGHTS_ATTACH' = 866.50d; 'Dynamics_365_Customer_Insights_Attach_New' = 866.50d }
        foreach ($sku in $approved.Keys) {
            $script:npSku.MonthlyPrices.ContainsKey($sku) | Should -BeTrue -Because "$sku is priced"
            (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $sku)) | Should -Be $approved[$sku]
            Test-SkuRecognisedFree -Sku $sku -SkuData $script:npSku | Should -BeFalse -Because 'priced above zero, never free'
            $script:npSku.FreeSkuSet.Contains($sku) | Should -BeFalse
            Test-SkuIsTenantLevel -Sku $sku -SkuData $script:npSku | Should -BeTrue -Because "$sku is a tenant subscription"
        }
        # The probe, through the real scenarios: the three whole-account cards book the Microsoft 365 E3 figure and nothing of the base licence.
        $e3Annual = [math]::Round((Get-SkuMonthlyPrice 'SPE_E3') * 12, 2)
        $e3Annual | Should -Be 476.04d -Because 'non-vacuity: the figure the cards must stay at'
        # 050 is probed on its flat arm (a stale sign-in books the whole AnnualCost) and, below, on its right-size arm (a recent
        # sign-in), which subtracts the price of every other held licence from MonthlyCost. The tenant plan is not in that cost, so
        # before the class rule of 2026-10-12 (Test-SkuIsAssessable) that arm booked 0 beside the plan where it books 371.64 alone.
        $probes = @(
            @{ Def = 'DISABLED_ACCOUNT'; Shape = 'disabledPlain';   Override = @{} }
            @{ Def = 'DORMANT';          Shape = 'nonGuestDormant'; Override = @{} }
            @{ Def = 'NO_ACTIVITY';      Shape = 'nonGuestNoAct';   Override = @{ DaysSinceSignIn = 200 } }
        )
        foreach ($probe in $probes) {
            $withBase = Invoke-NpEval -Def $probe.Def -Shape $probe.Shape -Skus @('SPE_E3', 'DYN365_CUSTOMER_INSIGHTS_BASE') -Override $probe.Override
            $alone = Invoke-NpEval -Def $probe.Def -Shape $probe.Shape -Skus @('SPE_E3') -Override $probe.Override
            @($alone | Where-Object { $_.Savings -gt 0 }).Count | Should -BeGreaterThan 0 -Because "non-vacuity: $($probe.Def) books on the E3 seat"
            $alone[0].Savings | Should -Be $e3Annual
            $withBase[0].Savings | Should -Be $e3Annual -Because "$($probe.Def) books the E3 figure only beside the tenant plan (it booked 18,152.04 when the plan was a per-user price)"
        }
        # 050's right-size arm: the tenant plan is no add-on to carve out of a cost it is not in, so the arm books what it books alone.
        $rsAlone = Invoke-NpEval -Def 'NO_ACTIVITY' -Shape 'nonGuestNoAct' -Skus @('SPE_E3')
        $rsBase = Invoke-NpEval -Def 'NO_ACTIVITY' -Shape 'nonGuestNoAct' -Skus @('SPE_E3', 'DYN365_CUSTOMER_INSIGHTS_BASE')
        $rsAlone[0].Savings | Should -Be 371.64d -Because 'non-vacuity: the right-size arm books 30.97 a month on the E3 seat'
        $rsBase[0].Savings | Should -Be 371.64d -Because 'the tenant plan is in no cost, so nothing of it is subtracted'
        # CONTROL: a per-user priced add-on beside the same suite does enter the figure, so the exclusion is the tenant-level test's doing.
        $withAddOn = Invoke-NpEval -Def 'DISABLED_ACCOUNT' -Shape 'disabledPlain' -Skus @('SPE_E3', 'POWER_BI_PRO')
        $withAddOn[0].Savings | Should -Be ([math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') + (Get-SkuMonthlyPrice 'POWER_BI_PRO')) * 12, 2))
        # Non-vacuity: the same read on a row that IS in the list answers the opposite.
        $script:npSku.MonthlyPrices.ContainsKey('INTUNE_P2') | Should -BeTrue
    }

    It 'keeps the file''s own format: header, CRLF, two decimals, no duplicate part number, ASCII' {
        $bytes = [System.IO.File]::ReadAllBytes((Join-Path $script:npRoot 'data\M365SkuPricing.csv'))
        $bytes.Count | Should -BeGreaterThan 3
        ($bytes[0] -ne 0xEF) | Should -BeTrue -Because 'no byte-order mark'
        @($bytes | Where-Object { $_ -gt 0x7E }).Count | Should -Be 0 -Because 'ASCII only'
        $text = [System.Text.Encoding]::ASCII.GetString($bytes)
        $text.EndsWith("`r`n") | Should -BeTrue
        $lines = @($text -split "`r`n" | Where-Object { $_ -ne '' })
        $lines[0] | Should -BeExactly 'SkuPartNumber,MonthlyPriceEUR'
        $bad = @($lines | Select-Object -Skip 1 | Where-Object { $_ -notmatch '^[^,]+,\d+\.\d{2}$' })
        $bad | Should -BeNullOrEmpty -Because "rows outside the SkuPartNumber,0.00 shape: $($bad -join ' | ')"
        $keys = @($lines | Select-Object -Skip 1 | ForEach-Object { $_.Split(',')[0].ToLowerInvariant() })
        $keys.Count | Should -Be 268
        @($keys | Select-Object -Unique).Count | Should -Be 268 -Because 'a part number is priced once'
    }
}

Describe 'Names and prices 2026-10-11 -- the catalogue names' {
    It 'names the ten part numbers the refresh tool added, with Microsoft''s text, and the catalogue holds 669 names' {
        $script:npNewNames.Count | Should -Be 10
        $bad = [System.Collections.Generic.List[string]]::new()
        foreach ($sku in $script:npNewNames.Keys) {
            if (-not $script:npSku.FriendlyNames.ContainsKey($sku)) { $bad.Add("$sku is not named"); continue }
            if ($script:npSku.FriendlyNames[$sku] -cne $script:npNewNames[$sku]) { $bad.Add("$sku is named '$($script:npSku.FriendlyNames[$sku])'") }
        }
        @($bad) | Should -BeNullOrEmpty -Because ($bad -join '; ')
        $script:npSku.FriendlyNames['Cross_tenant_user_data_migration'] | Should -BeExactly 'Cross Tenant User Data Migration'
        $script:npSku.FriendlyNames['MDE_LITE'] | Should -BeExactly 'Microsoft Defender for Endpoint Plan 1'
        $script:npSku.FriendlyNames.Count | Should -Be 669 -Because 'the 667 previous entries plus migration and endpoint protection'
    }

    It 'gives the introductory-pricing SKU Microsoft''s introductory name and the current part number the plain one (owner decision 2026-10-08)' {
        $script:npSku.FriendlyNames['Microsoft_Teams_Premium'] | Should -BeExactly 'Microsoft Teams Premium Introductory Pricing'
        $script:npSku.FriendlyNames['M365_TEAMS_PREMIUM'] | Should -BeExactly 'Microsoft Teams Premium'
        (Resolve-SkuFriendlyName 'Microsoft_Teams_Premium') | Should -Not -BeExactly (Resolve-SkuFriendlyName 'M365_TEAMS_PREMIUM') `
            -Because 'the two Teams Premium spellings are told apart on a card'
    }

    It 'prices five of the ten and leaves five unpriced: four paid at an unknown price, the Copilot for Finance trial read free by its marker' {
        $pricedFive = @('MCOPSTN_5', 'Microsoft_Teams_Calling_Plan_pay_as_you_go_(country_zone_1)', 'M365_TEAMS_PREMIUM', 'MICROSOFT_365_E7', 'AGENT_365')
        $unpricedFive = @('Dynamics_365_Customer_Service_Digital_Messaging_Partner_Sandbox', 'DYN365_MARKETING_APP', 'Microsoft 365 A3 Suite features for faculty',
                          'Microsoft_Copilot_for_Finance_trial', 'VIDEO_INTEROP')
        (@($pricedFive) + @($unpricedFive) | Sort-Object) | Should -Be @($script:npNewNames.Keys | Sort-Object) -Because 'non-vacuity: the two lists are the ten'
        foreach ($sku in $pricedFive) { (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $sku)) | Should -BeGreaterThan 0 -Because "$sku is priced" }
        foreach ($sku in $unpricedFive) { $script:npSku.MonthlyPrices.ContainsKey($sku) | Should -BeFalse -Because "$sku stays unpriced" }
        Test-SkuRecognisedFree -Sku 'Microsoft_Copilot_for_Finance_trial' -SkuData $script:npSku | Should -BeTrue -Because 'its part number carries the trial marker'
        $paidUnknown = @($unpricedFive | Where-Object { $_ -ne 'Microsoft_Copilot_for_Finance_trial' })
        foreach ($sku in $paidUnknown) {
            Test-SkuRecognisedFree -Sku $sku -SkuData $script:npSku | Should -BeFalse -Because "$sku is paid at an unknown price"
        }
        @(Get-LoaUnknownSkus -SkuList $paidUnknown -SkuData $script:npSku).Count | Should -Be 4 -Because 'the audit lists each of the four as a licence it holds no data for'
        @(Get-LoaUnknownSkus -SkuList @('Microsoft_Copilot_for_Finance_trial') -SkuData $script:npSku).Count | Should -Be 0
    }

    It 'the refresh tool, run report-only against the shipped catalogue and a CSV of these rows, finds nothing left to add and no Teams Premium name to reconcile, and writes nothing' {
        $rows = [System.Collections.Generic.List[string]]::new()
        $rows.Add('Product_Display_Name,String_Id,GUID,Service_Plan_Name,Service_Plan_Id,Service_Plans_Included_Friendly_Names')
        foreach ($sku in $script:npNewNames.Keys) { $rows.Add(('"{0}","{1}",00000000-0000-0000-0000-000000000000,PLAN,00000000-0000-0000-0000-000000000001,PLAN' -f $script:npNewNames[$sku], $sku)) }
        $rows.Add('"Microsoft Teams Premium Introductory Pricing","Microsoft_Teams_Premium",00000000-0000-0000-0000-000000000000,PLAN,00000000-0000-0000-0000-000000000001,PLAN')
        $csv = Join-Path $TestDrive 'np-licensing.csv'
        [System.IO.File]::WriteAllText($csv, ($rows -join "`r`n") + "`r`n", [System.Text.UTF8Encoding]::new($false))
        $catalogue = Join-Path $script:npRoot 'data\M365SkuData.json'
        $before = (Get-FileHash -LiteralPath $catalogue -Algorithm SHA256).Hash
        $result = & (Join-Path $script:npRoot 'tools\Update-SkuFriendlyNames.ps1') -CsvPath $csv -SkuDataPath $catalogue -PricingPath (Join-Path $script:npRoot 'data\M365SkuPricing.csv') 6>$null 3>$null
        $result.CsvIdCount | Should -Be 11 -Because 'non-vacuity: the ten rows and the Teams Premium row were read'
        @($result.Added).Count | Should -Be 0 -Because 'every one of the ten is in the catalogue already'
        @($result.NameDifferences | Where-Object { $_.Sku -in @('Microsoft_Teams_Premium', 'M365_TEAMS_PREMIUM') }).Count | Should -Be 0 `
            -Because 'the catalogue spells the introductory name the way Microsoft does'
        @($result.NearDuplicates).Count | Should -Be 0
        @($result.Skipped).Count | Should -Be 0
        $result.Applied | Should -BeFalse
        (Get-FileHash -LiteralPath $catalogue -Algorithm SHA256).Hash | Should -Be $before -Because 'a report-only run writes nothing'
    }
}

Describe 'Names and prices 2026-10-11 -- the verified-free pattern keeps its two copies equal' {
    BeforeAll {
        $script:npRxInventory = Get-NpRegexLiteral -Path (Join-Path $script:npRoot 'modules\SkuInventory.psm1') -Variable '$knownFreeRx'
        $script:npRxSummary = Get-NpRegexLiteral -Path (Join-Path $script:npRoot 'modules\SummaryEngine.psm1') -Variable '$_knownFreeRx'
    }
    It 'the pricing-gap warning''s pattern and the renewal-alert list''s pattern are the same text' {
        $script:npRxInventory.Length | Should -BeGreaterThan 200 -Because 'non-vacuity: both literals were really read'
        $script:npRxSummary | Should -BeExactly $script:npRxInventory
    }

    It 'matches the seven new exact part numbers, the without-Audio-Conferencing Basic room by its prefix, and the two it already had' {
        foreach ($rxText in @($script:npRxInventory, $script:npRxSummary)) {
            $rx = [regex]::new($rxText)
            $missed = @((@($script:npNewFreeRx) + @('Microsoft_Teams_Rooms_Basic_without_Audio_Conferencing', 'RMSBASIC', 'MICROSOFT_BUSINESS_CENTER', 'smb_apps')) | Where-Object { -not $rx.IsMatch($_) })
            $missed | Should -BeNullOrEmpty -Because "the pattern must match: $($missed -join ', ')"
        }
    }

    It 'does not match a paid Teams Rooms licence or a variant nobody approved as free (the new names are EXACT part numbers)' {
        foreach ($rxText in @($script:npRxInventory, $script:npRxSummary)) {
            $rx = [regex]::new($rxText)
            foreach ($sku in @('Microsoft_Teams_Rooms_Pro', 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing', 'MEETING_ROOM',
                               'VIRTUAL_AGENT_USL_GCC', 'VIRTUAL_AGENT_USL_AR_USGOV_GCCHIGH', 'SMB_APPS_PREMIUM', 'Microsoft365_Lighthouse_PLUS')) {
                $rx.IsMatch($sku) | Should -BeFalse -Because "$sku is not one of the seven"
            }
        }
    }

    It 'the pricing-gap warning names none of the ten free licences, and still names an unapproved sovereign variant' {
        $skus = @($script:npFree | ForEach-Object { New-NpSubscribedSku -Part $_ -Consumed 3 -Prepaid 5 })
        $skus += New-NpSubscribedSku -Part 'VIRTUAL_AGENT_USL_GCC' -Consumed 2 -Prepaid 2
        $coverage = InModuleScope SkuInventory -Parameters @{ Skus = $skus; Prices = $script:npSku.MonthlyPrices } {
            param($Skus, $Prices)
            Get-LoaPricingCoverage -SubscribedSkus $Skus -MonthlyPrices $Prices
        }
        ($coverage.Gaps -join '; ') | Should -Be 'VIRTUAL_AGENT_USL_GCC (2 assigned)' -Because 'the free licences are silent; the variant with no row of its own is a gap'
        $coverage.NotAssessed.Count | Should -Be 0
    }

    It 'the renewal-alert list skips the free licences and keeps a paid licence, the new paid Teams Rooms spelling and the unapproved sovereign variant' {
        $soon = (Get-Date).AddDays(10).ToString('o')
        $parts = @($script:npFree) + @('SPE_E3', 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing', 'VIRTUAL_AGENT_USL_GCC')
        $lifecycle = @{}
        foreach ($part in $parts) { $lifecycle[$part] = @{ Status = 'Enabled'; NextLifecycle = $soon; IsTrial = $false } }
        $subs = @($parts | ForEach-Object { New-NpSubscribedSku -Part $_ -Consumed 5 })
        $rows = @(InModuleScope SummaryEngine -Parameters @{ Lifecycle = $lifecycle; Subs = $subs } {
            param($Lifecycle, $Subs)
            Get-LoaSubscriptionAlertRows -SkuInventoryData @{ LkpSubscription = $Lifecycle } -SubscribedSkus $Subs
        })
        (@($rows | ForEach-Object { $_.PartNumber } | Sort-Object)) | Should -Be @('Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing', 'SPE_E3', 'VIRTUAL_AGENT_USL_GCC')
    }
}

Describe 'Names and prices 2026-10-11 -- the Entra Suite Step-Up is a paid identity licence' {
    It 'is identity-only alone and beside Entra ID P2 on the real free set, and a workload licence beside it makes the stack mixed' {
        $free = $script:npSku.FreeSkuSet
        $free.Contains($script:npStepUp) | Should -BeFalse -Because 'non-vacuity: priced, so it reaches the identity test as a paid SKU'
        Test-IdentityOnlyLicenseStack -SkuList @($script:npStepUp) -FreeSkuSet $free | Should -BeTrue
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM_P2', $script:npStepUp) -FreeSkuSet $free | Should -BeTrue
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM_P2', 'STANDARDPACK') -FreeSkuSet $free | Should -BeFalse
        Test-IdentityOnlyLicenseStack -SkuList @($script:npStepUp, 'STANDARDPACK') -FreeSkuSet $free | Should -BeFalse
    }

    It '050 stays silent on zero workload activity for the Step-Up alone and for P2 + Step-Up (control: P2 + Office 365 E1 gets its card)' {
        foreach ($skus in @(@($script:npStepUp), @('AAD_PREMIUM_P2', $script:npStepUp))) {
            $recs = Invoke-NpEval -Def 'NO_ACTIVITY' -Shape 'nonGuestNoAct' -Skus $skus
            $recs.Count | Should -Be 0 -Because "non-null cards for $($skus -join ' + ')"
        }
        $control = Invoke-NpEval -Def 'NO_ACTIVITY' -Shape 'nonGuestNoAct' -Skus @('AAD_PREMIUM_P2', 'STANDARDPACK')
        $control.Count | Should -Be 1 -Because 'non-vacuity: the same seat with a workload licence is not silent'
        $control[0].Tag | Should -Be 'NO_ACTIVITY'
    }

    It '050 is silent on Entra ID P2 beside the free Copilot Studio user licence too: a free add-on does not make the stack mixed' {
        $script:npSku.FreeSkuSet.Contains('VIRTUAL_AGENT_USL') | Should -BeTrue -Because 'the explicit 0.00 row is what changed (unpriced, it read as a paid workload licence)'
        (Invoke-NpEval -Def 'NO_ACTIVITY' -Shape 'nonGuestNoAct' -Skus @('AAD_PREMIUM_P2', 'VIRTUAL_AGENT_USL')).Count | Should -Be 0
    }

    It '030 names the held identity licences instead of restating zeros on P2 + Step-Up, and still restates them beside Office 365 E1' {
        $identity = Invoke-NpEval -Def 'NEVER_SIGNED_IN' -Shape 'nonGuestNever' -Skus @('AAD_PREMIUM_P2', $script:npStepUp)
        $identity.Count | Should -BeGreaterThan 0
        $identity[0].Text | Should -Match 'Holds only identity-class paid licenses'
        $identity[0].Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName $script:npStepUp)))
        $identity[0].Text | Should -Not -Match 'emails: 0 sent'
        $identity[0].Savings | Should -Be ([math]::Round(((Get-SkuMonthlyPrice 'AAD_PREMIUM_P2') + (Get-SkuMonthlyPrice $script:npStepUp)) * 12, 2)) -Because 'the Step-Up now adds its price to what the removal frees'
        $mixed = Invoke-NpEval -Def 'NEVER_SIGNED_IN' -Shape 'nonGuestNever' -Skus @('AAD_PREMIUM_P2', 'STANDARDPACK')
        $mixed[0].Text | Should -Match 'emails: 0 sent'
        $mixed[0].Text | Should -Not -Match 'Holds only identity-class paid licenses'
    }
}

Describe 'Names and prices 2026-10-11 -- 200 keeps the Entra ID P2 the Step-Up requires' {
    It 'proposes nothing on P2 + Step-Up, and the P2 -> P1 downgrade on P2 alone (control)' {
        $held = Invoke-NpEval -Def 'ENTRA_P2_DOWNGRADE' -Shape 'nonGuestActive' -Skus @('AAD_PREMIUM_P2', $script:npStepUp)
        $held.Count | Should -Be 0 -Because 'the Step-Up is bought on top of P2, so P1 would break the chain'
        $control = Invoke-NpEval -Def 'ENTRA_P2_DOWNGRADE' -Shape 'nonGuestActive' -Skus @('AAD_PREMIUM_P2')
        $control.Count | Should -Be 1 -Because 'non-vacuity: the same seat without the Step-Up is offered the downgrade'
        $control[0].Tag | Should -Be 'ENTRA_P2_DOWNGRADE'
        $control[0].Savings | Should -Be ([math]::Round(((Get-SkuMonthlyPrice 'AAD_PREMIUM_P2') - (Get-SkuMonthlyPrice 'AAD_PREMIUM')) * 12, 2))
        $control[0].Savings | Should -BeGreaterThan 0
    }

    It 'proposes nothing beside a governance step-up, the Frontline one included, with and without a suite (register item 61)' {
        foreach ($skus in @(
                @('AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_P2'), @('AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_P2_FLW'),
                @('SPE_F1', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_P2_FLW'))) {
            $recs = Invoke-NpEval -Def 'ENTRA_P2_DOWNGRADE' -Shape 'nonGuestActive' -Skus $skus
            $recs.Count | Should -Be 0 -Because "the step-up in $($skus -join ' + ') needs a product with Entra ID P2"
        }
    }

    It 'still proposes the downgrade beside the full and the Frontline governance license, which Entra ID P1 also satisfies' {
        # The catalogue's governance list holds these two beside the step-ups, so reading the whole list would silence a valid downgrade.
        foreach ($skus in @(
                @('AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE'), @('AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_FLW'),
                @('SPE_F1', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_FLW'))) {
            $recs = Invoke-NpEval -Def 'ENTRA_P2_DOWNGRADE' -Shape 'nonGuestActive' -Skus $skus
            $recs.Count | Should -Be 1 -Because "the governance license in $($skus -join ' + ') needs Entra ID P1 or P2"
            $recs[0].Savings | Should -Be ([math]::Round(((Get-SkuMonthlyPrice 'AAD_PREMIUM_P2') - (Get-SkuMonthlyPrice 'AAD_PREMIUM')) * 12, 2))
        }
    }

    It 'still proposes the downgrade beside the bare Entra Suite, which needs Entra ID P1 only' {
        $bare = Invoke-NpEval -Def 'ENTRA_P2_DOWNGRADE' -Shape 'nonGuestActive' -Skus @('AAD_PREMIUM_P2', 'ENTRA_SUITE')
        $bare.Count | Should -Be 1 -Because 'the bare Suite''s prerequisite is P1, which the downgrade leaves intact'
    }
}

Describe 'Names and prices 2026-10-11 -- 232 books nothing on a bare P2 + Governance seat while the Step-Up costs more than Governance' {
    It 'raises the Review card naming the Step-Up, with no savings figure and no booking voice' {
        $recs = Invoke-NpEval -Def 'ENTRA_SUITE_OVERLAP' -Shape 'nonGuestActive' -Skus @('AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE')
        $recs.Count | Should -Be 1
        $recs[0].Tag | Should -Be 'ENTRA_BUNDLE'
        $recs[0].Savings | Should -Be 0
        $recs[0].Confidence | Should -Be 'Review'
        $recs[0].Text | Should -Match 'Step-Up'
        $recs[0].Text | Should -Not -Match 'Potential savings'
        $recs[0].Text | Should -Match ([regex]::Escape($script:npEur + (Get-SkuMonthlyPrice 'ENTRA_ID_GOVERNANCE').ToString('N2', [cultureinfo]::InvariantCulture) + '/mo')) -Because 'the card still states the Governance spend it compares with'
    }
}

Describe 'Names and prices 2026-10-11 -- the executive summary counts the without-Audio-Conferencing Teams Rooms' {
    It 'offers a without-Audio-Conferencing Pro room the free Basic at 34.70 a month, the way it offers a plain Pro room' {
        $plain = Get-NpRoomsRows -Subscribed @(New-NpSubscribedSku -Part 'Microsoft_Teams_Rooms_Pro' -Consumed 1)
        $plain.Count | Should -Be 1 -Because 'non-vacuity: the plain Pro room has its row'
        $plain[0].'Annual Amount (EUR)' | Should -Be (416.4d)
        $rows = Get-NpRoomsRows -Subscribed @(New-NpSubscribedSku -Part 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing' -Consumed 3)
        $rows.Count | Should -Be 1
        $rows[0].Category | Should -BeExactly 'Teams Rooms: 3 of 3 Pro can use free Basic (0/25 Basic slots used)'
        $rows[0].Users | Should -Be 3
        $rows[0].'Annual Amount (EUR)' | Should -Be ([math]::Round(3 * (Get-SkuMonthlyPrice 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing') * 12, 2))
        $rows[0].'Annual Amount (EUR)' | Should -Be (1249.2d)
    }

    It 'counts every Basic room against the 25 free slots: 25 without-Audio-Conferencing Basic rooms leave none to offer (control: 24 leave one)' {
        $pro = New-NpSubscribedSku -Part 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing' -Consumed 2
        $full = Get-NpRoomsRows -Subscribed @($pro, (New-NpSubscribedSku -Part 'Microsoft_Teams_Rooms_Basic_without_Audio_Conferencing' -Consumed 25))
        $full.Count | Should -Be 0 -Because 'a 26th free Basic room does not exist'
        $one = Get-NpRoomsRows -Subscribed @($pro, (New-NpSubscribedSku -Part 'Microsoft_Teams_Rooms_Basic_without_Audio_Conferencing' -Consumed 24))
        $one.Count | Should -Be 1 -Because 'non-vacuity: with a slot left the row is there'
        $one[0].Category | Should -BeExactly 'Teams Rooms: 1 of 2 Pro can use free Basic (24/25 Basic slots used)'
        $one[0].'Annual Amount (EUR)' | Should -Be (416.4d)
        # The two Basic spellings share the one cap.
        $mixed = Get-NpRoomsRows -Subscribed @($pro, (New-NpSubscribedSku -Part 'Microsoft_Teams_Rooms_Basic' -Consumed 15), (New-NpSubscribedSku -Part 'Microsoft_Teams_Rooms_Basic_without_Audio_Conferencing' -Consumed 10))
        $mixed.Count | Should -Be 0 -Because '15 plain and 10 without Audio Conferencing are 25 Basic rooms'
    }
}

Describe 'Names and prices 2026-10-11 -- Teams Premium has one claimant per seat' {
    BeforeAll {
        # One spelling's idle-seat chain: 095 claims it, 100 stands down, the cost is booked once.
        function script:Assert-NpTeamsPremiumClaim {
            param([string]$Sku)
            # Active in email and SharePoint, no Teams activity and no meetings organised: the High-confidence organiser arm.
            $seat = @{ TeamsMeetingsOrganized = 0; TeamsTotal = 0; TeamsChatMsg = 0; TeamsUsesDesktop = $false }
            $recs = Invoke-NpChain -Defs @('INACTIVE_ADDON', 'COPILOT') -Shape 'nonGuestActive' -Skus @('SPE_E3', 'Microsoft_365_Copilot', $Sku) -Override $seat
            $annual = [math]::Round((Get-SkuMonthlyPrice $Sku) * 12, 2)
            $annual | Should -BeGreaterThan 0 -Because 'non-vacuity: the spelling is priced'
            $shelf = @($recs | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' })
            $shelf.Count | Should -Be 1 -Because "095 claims the idle $Sku seat"
            $shelf[0].Savings | Should -Be $annual
            $shelf[0].Confidence | Should -Be 'High'
            (Get-NpFlagged $shelf[0]) | Should -Be @($Sku)
            $shelf[0].Text | Should -Match ([regex]::Escape('Annual cost: ' + $script:npEur + $annual.ToString('N2', [cultureinfo]::InvariantCulture) + '.'))
            @($recs | Where-Object { $_.Tag -eq 'AI_ADDON_OVERLAP' }).Count | Should -Be 0 -Because "100 stands down on 095's claim of $Sku"
            (ConvertTo-StableDecimal @($recs | Where-Object { $_.Tag -in @('INACTIVE_ADDON', 'AI_ADDON_OVERLAP') } | Measure-Object -Property Savings -Sum).Sum) | Should -Be $annual `
                -Because 'the Teams Premium cost is booked once'
            # NON-VACUITY: without 095 in the chain, 100 books the same overlap at the same figure, so the stand-down is the claim's doing.
            $alone = Invoke-NpChain -Defs @('COPILOT') -Shape 'nonGuestActive' -Skus @('SPE_E3', 'Microsoft_365_Copilot', $Sku) -Override $seat
            $overlap = @($alone | Where-Object { $_.Tag -eq 'AI_ADDON_OVERLAP' })
            $overlap.Count | Should -Be 1 -Because "100 alone books the overlap for $Sku"
            $overlap[0].Savings | Should -Be $annual
        }
    }

    It 'claims an idle M365_TEAMS_PREMIUM seat (the current part number) in 095 at the full annual cost and stamps the spelling, and 100''s Copilot overlap stands down on it' {
        Assert-NpTeamsPremiumClaim -Sku 'M365_TEAMS_PREMIUM'
    }

    It 'claims an idle Teams_Premium_(for_Departments) seat in 095 the same way: one claimant per seat whichever spelling is held' {
        Assert-NpTeamsPremiumClaim -Sku 'Teams_Premium_(for_Departments)'
    }

    It 'with meetings organised 095 is silent and 100 raises its Copilot overlap review at Savings 0 (control)' {
        foreach ($sku in @('M365_TEAMS_PREMIUM', 'Teams_Premium_(for_Departments)')) {
            $recs = Invoke-NpChain -Defs @('INACTIVE_ADDON', 'COPILOT') -Shape 'nonGuestActive' -Skus @('SPE_E3', 'Microsoft_365_Copilot', $sku) -Override @{ TeamsMeetingsOrganized = 5 }
            @($recs | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' }).Count | Should -Be 0 -Because "$sku is in use: five meetings organised"
            $review = @($recs | Where-Object { $_.Tag -eq 'AI_OVERLAP_REVIEW' })
            $review.Count | Should -Be 1
            $review[0].Savings | Should -Be 0
            $review[0].Confidence | Should -Be 'Review'
            @($recs | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0
        }
    }

    It 'on a tie in price the pick is the first part number in sort order, so a claim on THAT spelling stands 100 down and a claim on the other does not' {
        # M365_TEAMS_PREMIUM and Microsoft_Teams_Premium are both 8.70. The BF-050 pick sorts by price, then by part number, so
        # 'M365_TEAMS_PREMIUM' leads whatever the SkuList order; 100 asks whether the PICK is claimed.
        (Get-SkuMonthlyPrice 'M365_TEAMS_PREMIUM') | Should -Be (Get-SkuMonthlyPrice 'Microsoft_Teams_Premium') -Because 'non-vacuity: a real tie'
        foreach ($order in @(@('M365_TEAMS_PREMIUM', 'Microsoft_Teams_Premium'), @('Microsoft_Teams_Premium', 'M365_TEAMS_PREMIUM'))) {
            $skus = @('SPE_E3', 'Microsoft_365_Copilot') + $order
            $onPick = Invoke-NpChain -Defs @('COPILOT') -Shape 'nonGuestActive' -Skus $skus -Override @{ TeamsMeetingsOrganized = 0 } -Stubs @(New-NpClaim -Tag 'INACTIVE_ADDON' -Sku 'M365_TEAMS_PREMIUM')
            @($onPick | Where-Object { $_.Tag -eq 'AI_ADDON_OVERLAP' }).Count | Should -Be 0 -Because "the pick (M365_TEAMS_PREMIUM) is claimed, order $($order -join ' / ')"
            $onOther = Invoke-NpChain -Defs @('COPILOT') -Shape 'nonGuestActive' -Skus $skus -Override @{ TeamsMeetingsOrganized = 0 } -Stubs @(New-NpClaim -Tag 'INACTIVE_ADDON' -Sku 'Microsoft_Teams_Premium')
            @($onOther | Where-Object { $_.Tag -eq 'AI_ADDON_OVERLAP' }).Count | Should -Be 1 -Because "the pick is NOT the claimed spelling, order $($order -join ' / ')"
        }
    }

    It 'the standalone map 095 walks holds the current and the departmental spellings, but not the education one' {
        $map = $script:npSku.ExpensiveStandalone
        $map['M365_TEAMS_PREMIUM'] | Should -BeExactly 'Teams Premium'
        $map['Teams_Premium_(for_Departments)'] | Should -BeExactly 'Teams Premium'
        $map['Microsoft_Teams_Premium'] | Should -BeExactly 'Teams Premium'
        $map.ContainsKey('Teams_Premium_for_Faculty') | Should -BeFalse -Because 'education, unpriced'
        foreach ($sku in @($script:npSku.TeamsPremiumSkus | Where-Object { $_ -ne 'Teams_Premium_for_Faculty' })) {
            $map.ContainsKey($sku) | Should -BeTrue -Because "$sku is in the Teams Premium set 100 reads, so 095 must walk it"
        }
    }
}

Describe 'Names and prices 2026-10-11 -- 070 sees Intune Plan 2 beside Microsoft 365 E3 as a priced duplicate' {
    It 'raises DUPLICATE at the Intune Plan 2 annual price at High, not the unmapped-licence review' {
        (Get-SkuMonthlyPrice 'INTUNE_P2') | Should -Be ([decimal]3.50)
        $script:npSku.SuiteIncludes['SPE_E3'] | Should -Contain 'INTUNE_P2' -Because 'non-vacuity: the Microsoft 365 E3 row carries Intune Plan 2'
        $seat = New-NpSeat -Shape 'nonGuestActive' -Skus @('SPE_E3', 'INTUNE_P2')
        $seat.Ctx.HasUnknownSku | Should -BeFalse -Because 'the licence is understood now (it has a price row)'
        $recs = Invoke-NpEval -Def 'DUPLICATE' -Shape 'nonGuestActive' -Skus @('SPE_E3', 'INTUNE_P2')
        $recs.Count | Should -Be 1
        $recs[0].Tag | Should -Be 'DUPLICATE'
        $recs[0].Confidence | Should -Be 'High'
        $recs[0].Savings | Should -Be ([decimal]42.00)
        (Get-NpFlagged $recs[0]) | Should -Be @('INTUNE_P2')
    }
}

Describe 'Names and prices 2026-10-11 -- 105 reads the 120-minute Domestic Calling Plan as a priced calling plan' {
    It 'books the shelfware at the plan''s annual price on authoritative zero PSTN calls, and books nothing at Review where the call log is unmeasured' {
        $price = (ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'MCOPSTN_5'))
        $price | Should -Be (5.2d)
        $script:npSku.CallingPlanSkus.Contains('MCOPSTN_5') | Should -BeTrue -Because 'non-vacuity: the plan was always on 105''s calling-plan list; the price is what opens the card'
        $annual = [math]::Round($price * 12, 2)
        $skus = @('SPE_E5', 'MCOEV', 'MCOPSTN_5')
        $measured = @(Invoke-NpEval -Def 'TEAMS_PHONE' -Shape 'nonGuestActive' -Skus $skus -Pstn | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' })
        $measured.Count | Should -Be 1
        $measured[0].Savings | Should -Be $annual
        $annual | Should -Be (62.4d)
        $measured[0].Confidence | Should -Be 'High'
        (Get-NpFlagged $measured[0]) | Should -Be @('MCOPSTN_5')
        $measured[0].Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'MCOPSTN_5')))
        $measured[0].Text | Should -Match ([regex]::Escape('Annual cost: ' + $script:npEur + $annual.ToString('N2', [cultureinfo]::InvariantCulture) + '.'))
        # No PSTN call log this run: the same seat is Review at Savings 0, the annual cost in the prose.
        $unmeasured = @(Invoke-NpEval -Def 'TEAMS_PHONE' -Shape 'nonGuestActive' -Skus $skus -Override @{ Teams = $true; TeamsCalls = 0 } | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' })
        $unmeasured.Count | Should -Be 1
        $unmeasured[0].Savings | Should -Be 0
        $unmeasured[0].Confidence | Should -Be 'Review'
        $unmeasured[0].Text | Should -Match ([regex]::Escape('Annual cost: ' + $script:npEur + $annual.ToString('N2', [cultureinfo]::InvariantCulture) + '.'))
    }
}

Describe 'Names and prices 2026-10-11 -- 100''s Teams Premium + Copilot overlap stands down beside a booked shared-mailbox removal' {
    BeforeAll {
        # The seat the sweep found once M365_TEAMS_PREMIUM was priced (F4): a shared mailbox holding Business Premium, Copilot
        # Business and the current Teams Premium part number. 020 books the removal of the whole account (Tier 2 542.16 where
        # Defender for Office 365 scope leaves a remainder, Tier 1 562.92 where it does not), the Teams Premium cost is already
        # inside that figure and 095 stands down on the claim; 100's overlap block booked it a second time on top (104.40).
        $script:npF4Skus = @('SPB', 'MICROSOFT_365_COPILOT_FOR_BUSINESS', 'M365_TEAMS_PREMIUM')
        $script:npF4Cards = @('AI_ADDON_OVERLAP', 'AI_OVERLAP_REVIEW')
        $script:npF4Annual = 562.92d
        # A real shared mailbox is a member: the grid trait sharedMbx on a non-guest base, with and without Defender for Office 365 scope.
        $script:npF4Member = @{ IsSharedMailbox = $true; MailboxType = 'SharedMailbox'; LastSignIn = ''; DaysSinceSignIn = ''; EmailReceive = 300; EmailTotal = 300; HasAnyActivity = $true }
        $script:npF4MemberMdo = $script:npF4Member + @{ MdoCoverageNonBuiltIn = $true; MdoPolicyCoverage = 'Standard Preset' }
        # 100 alone on a seat, after an optional SHARED_MAILBOX card carrying $Booked euros ($null: no card before it).
        function script:Get-NpF4Recs {
            param([int]$Meetings, $Booked = $null, [string]$Shape = 'gSharedMbxMdo')
            $stubs = @()
            if ($null -ne $Booked) { $stubs = @(New-NpClaim -Tag 'SHARED_MAILBOX' -Sku 'SPB' -Savings ((ConvertTo-StableDecimal $Booked))) }
            Invoke-NpChain -Defs @('COPILOT') -Shape $Shape -Skus $script:npF4Skus -Override @{ TeamsMeetingsOrganized = $Meetings } -Stubs $stubs
        }
        # The whole scenario set on a seat, the way the sweep worker runs it.
        function script:Invoke-NpAll {
            param($Seat)
            Reset-ScenarioErrorTotal
            $recs = @(Invoke-Scenarios -Scenarios $script:npScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
            if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on an F4 seat' }
            return , $recs
        }
        # The sweep's own over-sum test: the positive Savings of every card of the seat, summed.
        function script:Get-NpPositiveSum {
            param($Recs)
            $sum = [decimal]0
            foreach ($r in $Recs) { if ($r.Savings -gt 0) { $sum += (ConvertTo-StableDecimal $r.Savings) } }
            return $sum
        }
    }

    It 'stands the whole overlap block down beside a BOOKED SHARED_MAILBOX: no AI_ADDON_OVERLAP at 0 meetings organised and no AI_OVERLAP_REVIEW at 3' {
        foreach ($meetings in @(0, 3)) {
            $recs = Get-NpF4Recs -Meetings $meetings -Booked 542.16
            @($recs | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' -and $_.Savings -gt 0 }).Count | Should -Be 1 -Because 'non-vacuity: the removal is booked'
            @($recs | Where-Object { $_.Tag -like 'COPILOT*' }).Count | Should -BeGreaterThan 0 -Because "non-vacuity: 100 ran and kept its other cards ($meetings meetings organised)"
            @($recs | Where-Object { $_.Tag -in $script:npF4Cards }).Count | Should -Be 0 -Because "the overlap premise is moot beside the removal of the account ($meetings meetings organised)"
        }
    }

    It 'keeps the overlap cards where SHARED_MAILBOX books nothing (the licence is retained) and where no card came before (controls)' {
        $annual = [math]::Round((Get-SkuMonthlyPrice 'M365_TEAMS_PREMIUM') * 12, 2)
        $annual | Should -Be (104.4d) -Because 'non-vacuity: the priced arm'
        foreach ($booked in @($null, 0)) {
            $label = if ($null -eq $booked) { 'no card before it' } else { 'a SHARED_MAILBOX card at Savings 0' }
            $organiser = Get-NpF4Recs -Meetings 0 -Booked $booked
            $overlap = @($organiser | Where-Object { $_.Tag -eq 'AI_ADDON_OVERLAP' })
            $overlap.Count | Should -Be 1 -Because "the organiser arm fires beside $label"
            $overlap[0].Savings | Should -Be $annual
            $overlap[0].Confidence | Should -Be 'High'
            $overlap[0].Tier | Should -Be 2
            $organised = Get-NpF4Recs -Meetings 3 -Booked $booked
            $review = @($organised | Where-Object { $_.Tag -eq 'AI_OVERLAP_REVIEW' })
            $review.Count | Should -Be 1 -Because "the review arm fires beside $label"
            $review[0].Savings | Should -Be 0
            $review[0].Confidence | Should -Be 'Review'
        }
    }

    It 'on the eight F4 grid seats the whole scenario set books the Teams Premium cost once: the positive savings never sum past the AnnualCost and no overlap card is raised' {
        foreach ($shape in @('gSharedMbxMdo', 'gSharedMbx')) {
            foreach ($family in @('Enterprise', 'Business')) {
                foreach ($pstn in @($true, $false)) {
                    $label = "$family/pstn=$pstn/$shape"
                    $seat = New-NpSeat -Shape $shape -Skus $script:npF4Skus -Family $family -Pstn:$pstn
                    $seat.Ctx.AnnualCost | Should -Be $script:npF4Annual -Because "non-vacuity: the stack costs 562.92 a year ($label)"
                    $recs = Invoke-NpAll -Seat $seat
                    @($recs | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' -and $_.Savings -gt 0 }).Count | Should -Be 1 -Because "non-vacuity: 020 books the removal ($label)"
                    @($recs | Where-Object { $_.Tag -in $script:npF4Cards }).Count | Should -Be 0 -Because "the overlap block stands down ($label)"
                    (Get-NpPositiveSum -Recs $recs) | Should -BeLessOrEqual $seat.Ctx.AnnualCost -Because "the Savings Breakdown must not over-sum the AnnualCost ($label)"
                }
            }
        }
    }

    It 'the same on a MEMBER shared mailbox, the population a real tenant holds: Tier 1 without Defender scope, Tier 2 with it' {
        $cases = @(
            @{ Name = 'without Defender scope'; Override = $script:npF4Member; Tier = 1 },
            @{ Name = 'with Defender scope'; Override = $script:npF4MemberMdo; Tier = 2 }
        )
        foreach ($case in $cases) {
            $seat = New-NpSeat -Shape 'nonGuestActive' -Skus $script:npF4Skus -Override $case.Override -Pstn
            $recs = Invoke-NpAll -Seat $seat
            $removal = @($recs | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' -and $_.Savings -gt 0 })
            $removal.Count | Should -Be 1 -Because "non-vacuity: 020 books the removal $($case.Name)"
            $removal[0].Tier | Should -Be $case.Tier
            @($recs | Where-Object { $_.Tag -in $script:npF4Cards }).Count | Should -Be 0 -Because "the overlap block stands down $($case.Name)"
            (Get-NpPositiveSum -Recs $recs) | Should -BeLessOrEqual $seat.Ctx.AnnualCost -Because "the Savings Breakdown must not over-sum the AnnualCost $($case.Name)"
        }
    }
}

Describe 'Copilot reclaim 2026-10-12 -- 100''s COPILOT_RECLAIM stands down beside a booked shared-mailbox removal' {
    BeforeAll {
        # The class PR #356's review filed: a shared mailbox holding a Copilot licence with no workload activity and the Copilot
        # usage report loaded. 020 books the removal of the whole account (Tier 1 at the full cost, or the Tier-2 swap that keeps
        # the Defender for Office 365 remainder); 025 returns on the SHARED_MAILBOX key and 026 on the booked figure, so 100's
        # reclaim arm was the only Copilot claimant left and booked the Copilot cost a second time: beside the Tier-1 card the
        # Savings Breakdown over-summed, beside the swap OutputWriter sums the two and caps at the AnnualCost, wiping the
        # remainder 020 promised to leave. The money guard named the dormancy tags, the conversion candidate and 050's cards,
        # never 020's removal. Licence expert ruling 2026-10-11: a Copilot licence on a shared mailbox is always an assignment
        # error, so the removal card harvests it once and the reclaim stands down. SAVINGS-AWARE like the Teams Premium block:
        # 020's hold, oversize and archive branches book 0 and RETAIN the licence (SHARED_MAILBOX_HOLD and SHARED_MAILBOX_RETAIN
        # are separate keys), and there the reclaim is still live.
        $script:cpSkus = @('SPB', 'MICROSOFT_365_COPILOT_FOR_BUSINESS')
        # The two grid seats added for this class: a MEMBER shared mailbox with no mail and no workload activity, without and
        # with Defender for Office 365 scope (020's Tier-1 removal and its Tier-2 swap).
        $script:cpShapes = @('nonGuestSharedMbxIdle', 'nonGuestSharedMbxIdleMdo')
        $script:cpAnnual = [math]::Round((Get-SkuMonthlyPrice 'MICROSOFT_365_COPILOT_FOR_BUSINESS') * 12, 2)
        $script:cpStackAnnual = 458.52d
        # 100 alone on an idle shared mailbox, after an optional earlier card under $Tag carrying $Booked euros ($null: no card).
        function script:Get-CpRecs {
            param([string]$Shape = 'nonGuestSharedMbxIdle', [string]$Tag = 'SHARED_MAILBOX', $Booked = $null,
                  [hashtable]$Override = @{}, $CopilotRow = $null, [switch]$Unmeasured)
            $stubs = @()
            if ($null -ne $Booked) { $stubs = @(New-NpClaim -Tag $Tag -Sku 'SPB' -Savings ((ConvertTo-StableDecimal $Booked))) }
            $definitions = @($stubs) + @(Get-NpDefinition -Tag 'COPILOT')
            $seat = New-NpSeat -Shape $Shape -Skus $script:cpSkus -Override $Override
            # The Copilot usage report did not download this run: the worker's token is withheld.
            if ($Unmeasured) { $seat.Tenant.AvailableData = @($seat.Tenant.AvailableData | Where-Object { $_ -ne 'CopilotData' }) }
            if ($null -ne $CopilotRow) { $seat.Ctx.CopilotUsage = $CopilotRow }
            Reset-ScenarioErrorTotal
            $recs = @(Invoke-Scenarios -Scenarios $definitions -Context $seat.Ctx -TenantContext $seat.Tenant)
            if ((Get-ScenarioErrorTotal) -gt 0) { throw "a scenario threw on $Shape" }
            return , $recs
        }
        # The whole scenario set on a seat, the way the sweep worker runs it (this Describe's own copy, so it runs alone).
        function script:Invoke-CpAll {
            param($Seat)
            Reset-ScenarioErrorTotal
            $recs = @(Invoke-Scenarios -Scenarios $script:npScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
            if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on an idle shared-mailbox seat' }
            return , $recs
        }
        function script:Get-CpPositiveSum {
            param($Recs)
            $sum = [decimal]0
            foreach ($r in $Recs) { if ($r.Savings -gt 0) { $sum += (ConvertTo-StableDecimal $r.Savings) } }
            return $sum
        }
    }

    It 'books the Copilot Business annual cost on an idle shared mailbox with no card before it (control: both grid seats reach the measured reclaim arm)' {
        $script:cpAnnual | Should -BeGreaterThan 0 -Because 'non-vacuity: the Copilot Business licence is priced'
        foreach ($shape in $script:cpShapes) {
            $trait = @($script:npGrid.Shapes[$shape])
            $trait | Should -Contain 'sharedMbx' -Because "$shape is a shared mailbox"
            $trait | Should -Contain 'idleMbx' -Because "$shape has no activity, so 100 reaches the reclaim arm and not the watchlist"
            $trait | Should -Not -Contain 'guest' -Because "$shape is the member population a real tenant holds"
            $recs = Get-CpRecs -Shape $shape
            $reclaim = @($recs | Where-Object { $_.Tag -eq 'COPILOT_RECLAIM' })
            $reclaim.Count | Should -Be 1 -Because "100 alone claims the idle seat ($shape)"
            $reclaim[0].Savings | Should -Be $script:cpAnnual
            $reclaim[0].Confidence | Should -Be 'High'
            $reclaim[0].Text | Should -Match 'zero Copilot activity AND zero M365 workload activity'
            (Get-NpFlagged $reclaim[0]) | Should -Be @('MICROSOFT_365_COPILOT_FOR_BUSINESS')
        }
    }

    It 'stands down beside a BOOKED SHARED_MAILBOX: no COPILOT_RECLAIM and no money card from 100 at either of 020''s figures' {
        # 020's Tier-1 figure on this stack and its Tier-2 swap figure (the stack less the Defender for Office 365 P1 add-on).
        foreach ($booked in @(458.52, 437.76)) {
            foreach ($shape in $script:cpShapes) {
                $recs = Get-CpRecs -Shape $shape -Booked $booked
                @($recs | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' -and $_.Savings -gt 0 }).Count | Should -Be 1 -Because 'non-vacuity: the removal is booked'
                @($recs | Where-Object { $_.Tag -eq 'COPILOT_RECLAIM' }).Count | Should -Be 0 -Because "the removal harvests the Copilot licence once ($shape, $booked booked)"
                @($recs | Where-Object { $_.Tag -ne 'SHARED_MAILBOX' -and $_.Savings -gt 0 }).Count | Should -Be 0 -Because "100 books nothing beside the removal ($shape, $booked booked)"
            }
        }
    }

    It 'keeps the reclaim live where 020 retains the licence: SHARED_MAILBOX at Savings 0, and the hold and retain cards (separate keys, always 0)' {
        foreach ($tag in @('SHARED_MAILBOX', 'SHARED_MAILBOX_HOLD', 'SHARED_MAILBOX_RETAIN')) {
            $recs = Get-CpRecs -Tag $tag -Booked 0
            @($recs | Where-Object { $_.Tag -eq $tag }).Count | Should -Be 1 -Because "non-vacuity: the $tag card came first"
            $reclaim = @($recs | Where-Object { $_.Tag -eq 'COPILOT_RECLAIM' })
            $reclaim.Count | Should -Be 1 -Because "a $tag card at Savings 0 keeps the licence, so the reclaim is still the only claimant"
            $reclaim[0].Savings | Should -Be $script:cpAnnual
            $reclaim[0].Confidence | Should -Be 'High'
        }
    }

    It 'leaves the Savings-0 information cards untouched beside the booked removal: an active Copilot row still gets COPILOT_ACTIVE and a working mailbox still gets COPILOT_WATCHLIST' {
        $row = [PSCustomObject]@{ 'Report Refresh Date' = (Get-Date).ToString('yyyy-MM-dd'); 'Report Period' = '90'; 'Word Copilot Last Activity Date' = (Get-Date).ToUniversalTime().AddDays(-3).ToString('yyyy-MM-dd') }
        $active = Get-CpRecs -Booked 458.52 -CopilotRow $row
        $activeCards = @($active | Where-Object { $_.Tag -eq 'COPILOT_ACTIVE' })
        $activeCards.Count | Should -Be 1 -Because 'the usage trail is an information card, not a money claim'
        $activeCards[0].Savings | Should -Be 0
        $activeCards[0].Text | Should -Match 'active in: Word'
        @($active | Where-Object { $_.Tag -eq 'COPILOT_RECLAIM' }).Count | Should -Be 0
        # The sharedMbx trait's own activity (mail received) beside the booked removal: the watchlist, as PR #356's F4 test pins.
        $working = Get-CpRecs -Booked 458.52 -Override @{ EmailReceive = 300; EmailTotal = 300; HasAnyActivity = $true }
        $watch = @($working | Where-Object { $_.Tag -eq 'COPILOT_WATCHLIST' })
        $watch.Count | Should -Be 1 -Because 'a mailbox with activity is the watchlist, which books nothing'
        $watch[0].Savings | Should -Be 0
        @($working | Where-Object { $_.Tag -eq 'COPILOT_RECLAIM' }).Count | Should -Be 0
    }

    It 'the unmeasured reclaim arm (no Copilot usage report this run) books nothing at Review with no card before it, and stands down beside the booked removal like every other claimant''s' {
        $alone = @(Get-CpRecs -Unmeasured | Where-Object { $_.Tag -eq 'COPILOT_RECLAIM' })
        $alone.Count | Should -Be 1 -Because 'non-vacuity: the unmeasured arm fires on its own'
        $alone[0].Savings | Should -Be 0
        $alone[0].Confidence | Should -Be 'Review'
        $alone[0].Text | Should -Match 'the Copilot usage report was unavailable this run'
        @(Get-CpRecs -Unmeasured -Booked 458.52 | Where-Object { $_.Tag -eq 'COPILOT_RECLAIM' }).Count | Should -Be 0 -Because 'the reclaim advice has no object once the account is going, measured or not'
    }

    It 'on the eight idle shared-mailbox grid seats the whole scenario set books the removal once: no COPILOT_RECLAIM, and the positive savings never sum past the AnnualCost' {
        foreach ($shape in $script:cpShapes) {
            foreach ($family in @('Enterprise', 'Business')) {
                foreach ($pstn in @($true, $false)) {
                    $label = "$family/pstn=$pstn/$shape"
                    $seat = New-NpSeat -Shape $shape -Skus $script:cpSkus -Family $family -Pstn:$pstn
                    $seat.Ctx.AnnualCost | Should -Be $script:cpStackAnnual -Because "non-vacuity: the stack costs 458.52 a year ($label)"
                    $recs = Invoke-CpAll -Seat $seat
                    $removal = @($recs | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' -and $_.Savings -gt 0 })
                    $removal.Count | Should -Be 1 -Because "non-vacuity: 020 books the removal ($label)"
                    $removal[0].Tier | Should -Be $(if ($shape -eq 'nonGuestSharedMbxIdleMdo') { 2 } else { 1 }) -Because "the Defender scope decides the arm ($label)"
                    @($recs | Where-Object { $_.Tag -eq 'COPILOT_RECLAIM' }).Count | Should -Be 0 -Because "the removal harvests the Copilot licence once ($label)"
                    (Get-CpPositiveSum -Recs $recs) | Should -BeLessOrEqual $seat.Ctx.AnnualCost -Because "the Savings Breakdown must not over-sum the AnnualCost ($label)"
                }
            }
        }
    }
}

Describe 'Names and prices 2026-10-11 -- the seat-sweep grid holds the stacks that reach these licences' {
    It 'lists the twelve stacks by name, each naming only licences the catalogue knows' {
        $keys = @($script:npGrid.Stacks | ForEach-Object { @($_) -join '+' })
        $twelve = @(
            "AAD_PREMIUM_P2+$($script:npStepUp)", 'AAD_PREMIUM_P2+ENTRA_ID_GOVERNANCE', 'SPE_E3+INTUNE_P2', 'SPE_E3+PROJECT_PLAN3_DEPT',
            'SPE_E3+POWER_BI_PRO_DEPT', 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing+EXCHANGESTANDARD', 'MICROSOFT_365_E7',
            'SPE_E5+MCOEV+MCOPSTN_5', 'SPE_E3+VIVA_LEARNING', 'SPE_E3+Microsoft_365_E3_Extra_Features', 'AAD_PREMIUM_P2+VIRTUAL_AGENT_USL',
            'M365_E5_SUITE_COMPONENTS')
        $twelve.Count | Should -Be 12
        foreach ($k in $twelve) { $keys | Should -Contain $k }
        foreach ($sku in @($twelve | ForEach-Object { $_.Split('+') } | Sort-Object -Unique)) {
            Test-SkuKnown $sku | Should -BeTrue -Because "$sku must be a catalogue part number for its stack to sweep what it was added for"
        }
    }

    It 'holds the education Fabric (Free) stack, the one seat for the name rule now that Business Apps (free) has its 0.00 row' {
        $keys = @($script:npGrid.Stacks | ForEach-Object { @($_) -join '+' })
        $keys | Should -Contain 'POWER_BI_STANDARD_FACULTY'
        # The licence is free by its NAME only: the product name says Free, and neither a price row, the free set nor the part
        # number does. An education licence; it is a grid seat for the name rule alone, on no card of its own.
        $sku = 'POWER_BI_STANDARD_FACULTY'
        $script:npSku.FriendlyNames[$sku] | Should -Match '(?i)\bfree\b'
        $script:npSku.MonthlyPrices.ContainsKey($sku) | Should -BeFalse -Because 'no price row'
        $script:npSku.FreeSkuSet.Contains($sku) | Should -BeFalse -Because 'not an explicit 0.00 row'
        $sku | Should -Not -Match '(?i)_TRIAL|vTRIAL|_VIRAL$|_FREE$' -Because 'the part number carries no marker'
        Test-SkuRecognisedFree -Sku $sku -SkuData $script:npSku | Should -BeTrue -Because 'the name rule reads it as free'
        Test-SkuKnown $sku | Should -BeTrue
    }
}

Describe 'Names and prices -- the seat builder mirrors Build-UserContext''s cost split, so the Dynamics 365 sentence renders in these probes (2026-10-12)' {
    It 'a seat holding a Dynamics 365 licence and a tenant-level part number carries the held Dynamics part numbers beside their yearly price, and the clause speaks' {
        $seat = New-NpSeat -Shape 'nonGuestActive' -Skus @('SPE_E3', 'DYN365_ENTERPRISE_SALES', 'SHAREPOINTSTORAGE')
        $seat.Ctx.AnnualCost | Should -Be 476.04d -Because 'the suite alone: a Dynamics licence and a tenant part number are in no per-user cost'
        $seat.Ctx.UnassessedAnnualCost | Should -Be 1092.00
        @($seat.Ctx.UnassessedSkus) | Should -Be @('DYN365_ENTERPRISE_SALES') -Because 'the tenant-level part number is in neither figure'
        Get-UnassessedLicenceClause -Ctx $seat.Ctx | Should -BeLike ' The account also holds 1 Dynamics 365 license (*) that this audit counts in spend and does not assess, so it is not in this figure.'
        # CONTROL: the suite alone has nothing to say.
        $plain = New-NpSeat -Shape 'nonGuestActive' -Skus @('SPE_E3')
        @($plain.Ctx.UnassessedSkus).Count | Should -Be 0
        Get-UnassessedLicenceClause -Ctx $plain.Ctx | Should -BeExactly ''
    }
}
