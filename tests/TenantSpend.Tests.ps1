# TenantSpend.Tests.ps1 -- the cross-surface pins for "priced and counted, never assessed" (owner decision 2026-10-12).
#
# Two kinds of real money were invisible in every total the audit printed:
#   (A) the Dynamics 365 app licences, deliberately unpriced because the audit collects no Dynamics usage (a priced one inside AnnualCost
#       would let a whole-account card that rests on Microsoft 365 activity alone book the licence of someone who works only in Dynamics);
#   (B) the tenant-level subscriptions (extra file storage per GB, Dataverse capacity, one plan, shared Cloud PCs): "consumed" by nobody,
#       so price x consumed read 0.00 -- and a tenant price on one holder's row booked the whole subscription on that account's removal
#       card (18,152.04 at Tier 1 on Microsoft 365 E3 + the Customer Insights base plan, measured in the review of PR #356).
# Both are now PRICED and COUNTED -- in the user row's new column, in the spend, in the pool where a user licence has spare seats, in the
# SKU inventory and the KPI -- while NO assessment books them. The unit pins live beside the code (Helpers, UserContext, OutputWriter,
# SummaryEngine, SkuInventory, ExcelWriter, AssessmentDoc, HeatmapHtml, SeatSweep); this file follows ONE synthetic tenant through every
# surface and checks that they all print the same bill: Build-UserContext -> Invoke-Scenarios -> Build-UserRow -> the CSVs ->
# Build-ExecutiveSummary -> the .txt -> the AssessmentDoc parser -> the heatmap's KPI. Every fixture is synthetic (contoso.com).
#
# THE SECOND DECISION OF THE DAY (2026-10-12): a whole-account removal that rests on sign-in evidence alone claims the Dynamics licence of an
# account that is dead on every channel (Helpers' Add-UnassessedLicenceClaim; 010 disabled, 030 never signed in, 040 dormant). The bill is the
# same -- the licence was already in the spend through column 107 -- but part of it is now a saving, inside the user rows. In THIS fixture three
# accounts claim: the disabled holder (010; the Exchange sweep did not return it, so DISABLED_ACCOUNT_REVIEW) and the two ENABLED holders
# (030: the fixture loads sign-in data and nobody has signed in), so every Dynamics euro of the spend is claimed. The partly claimed case, where
# some of it is not, is built in the tests that need it. The arithmetic is spelled out where a figure moved: the spend does not, the savings
# grow by exactly the Dynamics cost the three claim (3,015.60), and the reconciliation still holds because the claim is INSIDE the rows.
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\GraphCollection.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force -DisableNameChecking
    $script:tsRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:tsSkuData = Initialize-SkuData -ScriptRoot $script:tsRoot -WarningAction SilentlyContinue 6> $null
    $script:tsScenarios = @(Import-Scenarios -Path (Join-Path $script:tsRoot 'scenarios'))
    $script:tsEuro = [string][char]0x20AC

    function script:New-TsSubscribed {
        param([string]$Part, [int]$Enabled, [int]$Consumed, [string]$AppliesTo = 'User', [string]$CapabilityStatus = 'Enabled')
        [PSCustomObject]@{
            SkuPartNumber = $Part; SkuId = "id-$Part"; ConsumedUnits = $Consumed; CapabilityStatus = $CapabilityStatus; AppliesTo = $AppliesTo
            PrepaidUnits = [PSCustomObject]@{ Enabled = $Enabled; Warning = 0; Suspended = 0 }
            ServicePlans = @()
        }
    }

    # One tenant. Six accounts:
    #   ok@       Microsoft 365 E3, enabled                                     -- the control (no Dynamics licence; 030 books the E3 cost, no sign-in on record)
    #   disdyn@   DISABLED, Microsoft 365 E3 + Dynamics 365 Sales Enterprise    -- 010 books the E3 cost AND claims the Dynamics 91.00 x 12 (a disabled account is dead on every channel)
    #   dispbi@   DISABLED, Microsoft 365 E3 + Power BI Pro                     -- CONTROL: an ordinary add-on IS in the cost 010 books
    #   discis@   DISABLED, Microsoft 365 E3 + the Customer Insights base plan  -- a tenant plan on a seat (the #356 review's case); a tenant plan is never claimed
    #   dynonly@  enabled, Business Central Essentials alone                    -- no assessable cost at all; 030's zero-cost leg claims the licence (831.60)
    #   dyn2@     enabled, Microsoft 365 E3 + Dynamics 365 Sales Enterprise     -- 030 books the E3 cost AND claims the Dynamics 91.00 x 12
    $script:tsAccounts = [ordered]@{
        'ok@contoso.com'      = @{ Licenses = 'SPE_E3';                                       Enabled = $true  }
        'disdyn@contoso.com'  = @{ Licenses = 'SPE_E3; DYN365_ENTERPRISE_SALES';              Enabled = $false }
        'dispbi@contoso.com'  = @{ Licenses = 'SPE_E3; POWER_BI_PRO';                         Enabled = $false }
        'discis@contoso.com'  = @{ Licenses = 'SPE_E3; DYN365_CUSTOMER_INSIGHTS_BASE';        Enabled = $false }
        'dynonly@contoso.com' = @{ Licenses = 'DYN365_BUSCENTRAL_ESSENTIAL';                  Enabled = $true  }
        'dyn2@contoso.com'    = @{ Licenses = 'SPE_E3; DYN365_ENTERPRISE_SALES';              Enabled = $true  }
    }
    # Microsoft 365 E3 is held by the FIVE accounts above (8 bought, 5 consumed: three spare seats) and Power BI Pro is fully assigned; the Dynamics Sales licence has
    # three spare seats (a pool line: a priced USER licence the tenant owns and nobody holds); the tenant-level subscriptions are bought, not assigned.
    $script:tsSubscribed = @(
        (New-TsSubscribed 'SPE_E3' 8 5)
        (New-TsSubscribed 'POWER_BI_PRO' 1 1)
        (New-TsSubscribed 'DYN365_ENTERPRISE_SALES' 5 2)
        (New-TsSubscribed 'DYN365_BUSCENTRAL_ESSENTIAL' 1 1)
        (New-TsSubscribed 'SHAREPOINTSTORAGE' 1000 0 'Company')
        (New-TsSubscribed 'DYN365_CUSTOMER_INSIGHTS_BASE' 1 0 'Company')
    )

    function script:New-TsInventory {
        $upns = @($script:tsAccounts.Keys)
        $inv = @{
            LkpUserObj = @{}; UserLicenseMap = @{}; UserDisabledPlansMap = @{}
            LkpSignIn = @{}; SignInDataLoaded = $true
            LkpMailboxType = @{}; LkpLitigationHold = @{}; LkpArchiveStatus = @{}
            LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}
            LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}
            SubscribedSkus = $script:tsSubscribed
        }
        foreach ($upn in $upns) {
            $a = $script:tsAccounts[$upn]
            $inv.LkpUserObj[$upn] = [PSCustomObject]@{ DisplayName = $upn; Department = 'IT'; UserType = 'Member'; AccountEnabled = $a.Enabled }
            $inv.UserLicenseMap[$upn] = $a.Licenses
        }
        # Every seat of these licences is paid: the pool counts only the seats the subscriptions show to be paid.
        $inv.LkpSubscription = @{}
        foreach ($sku in $script:tsSubscribed) {
            $seats = $sku.PrepaidUnits.Enabled
            $inv.LkpSubscription[$sku.SkuPartNumber] = @{ Status = 'Enabled'; IsTrial = $false; TotalLicenses = $seats; TrialLicenses = 0; PaidLicenses = $seats; UnclassifiedSubscriptions = 0; ListComplete = $true }
        }
        return $inv
    }
    function script:New-TsLookups {
        $l = @{
            ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}
            EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{}
        }
        foreach ($upn in $script:tsAccounts.Keys) {
            $l.ActiveUser[$upn] = [PSCustomObject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' }
        }
        return $l
    }

    # The whole per-user path the orchestrator runs: context -> scenarios -> primary category -> CSV row.
    $inv = New-TsInventory
    $lookups = New-TsLookups
    $thresholds = @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
    $tenant = @{ SkuData = $script:tsSkuData; AvailableData = @('ActivityData'); UserDisabledPlansMap = @{}; ExoConnected = $false; ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() } }
    $script:tsContexts = @{}
    $script:tsRecs = @{}
    $script:tsRows = [System.Collections.Generic.List[object]]::new()
    foreach ($upn in $script:tsAccounts.Keys) {
        $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inv -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
            -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} } -SkuData $script:tsSkuData -Thresholds $thresholds
        $recs = @(Invoke-Scenarios -Scenarios $script:tsScenarios -Context $ctx -TenantContext $tenant)
        $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $inv
        $script:tsContexts[$upn] = $ctx
        $script:tsRecs[$upn] = $recs
        $script:tsRows.Add($row)
    }
    function script:Get-TsRow { param([string]$Upn) @($script:tsRows | Where-Object { $_.'User Principal Name' -eq $Upn })[0] }

    # The rows of a CSV a run BEFORE the claim existed would have written (the second fix round): no column 108, and every row's savings -- and the Savings Breakdown
    # slice that carried the claim -- at the figure its card booked WITHOUT the licence. A claim adds the licence's yearly price to the claiming card's figure and to
    # nothing else, so the pre-claim figure is the row's savings less the row's claimed amount (column 108), and the same amount comes off the claiming slice.
    function script:ConvertTo-TsLegacyRows {
        param([object[]]$Rows)
        $claimTags = @('NEVER_SIGNED_IN', 'DORMANT', 'DORMANT_ADMIN', 'DISABLED_ACCOUNT', 'DISABLED_ACCOUNT_REVIEW', 'INACTIVE_HOLD')
        $inv = [System.Globalization.CultureInfo]::InvariantCulture
        foreach ($row in $Rows) {
            $claimed = (ConvertTo-StableDecimal $row.'Unassessed Licence Claimed (EUR)')
            $copy = $row | Select-Object -Property * -ExcludeProperty 'Unassessed Licence Claimed (EUR)'
            $copy.'Estimated Annual Savings (EUR)' = (ConvertTo-StableDecimal $row.'Estimated Annual Savings (EUR)') - $claimed
            $left = $claimed
            $slices = [System.Collections.Generic.List[string]]::new()
            foreach ($pair in @(([string]$row.'Savings Breakdown') -split ';' | Where-Object { $_ })) {
                $tag, $amount = $pair -split '=', 2
                [decimal]$value = [decimal]::Parse($amount, $inv)
                if ($left -gt 0 -and $tag -in $claimTags) { $take = [Math]::Min($value, $left); $value -= $take; $left -= $take }
                if ($value -gt 0) { $slices.Add(('{0}={1}' -f $tag, $value.ToString('0.00', $inv))) }
            }
            if ($left -ne 0) { throw "the claimed amount of $($row.'User Principal Name') is not inside a claiming slice of its Savings Breakdown" }
            $copy.'Savings Breakdown' = $slices -join ';'
            $copy
        }
    }

    # Independent arithmetic from the price list (never from the code under test).
    $script:tsP = $script:tsSkuData.MonthlyPrices
    $script:tsE3 = [math]::Round((ConvertTo-StableDecimal $script:tsP['SPE_E3']) * 12, 2)
    $script:tsPbi = [math]::Round((ConvertTo-StableDecimal $script:tsP['POWER_BI_PRO']) * 12, 2)
    $script:tsDynSales = [math]::Round((ConvertTo-StableDecimal $script:tsP['DYN365_ENTERPRISE_SALES']) * 12, 2)
    $script:tsDynEss = [math]::Round((ConvertTo-StableDecimal $script:tsP['DYN365_BUSCENTRAL_ESSENTIAL']) * 12, 2)
}

Describe 'TenantSpend -- one tenant through every surface' {

    Context 'the per-user path: Build-UserContext -> scenarios -> the CSV row' {
        It 'the price list holds the figures the rest of this file recomputes from (non-vacuity)' {
            $script:tsE3 | Should -Be 476.04d
            $script:tsPbi | Should -Be 145.20d
            $script:tsDynSales | Should -Be 1092.00
            $script:tsDynEss | Should -Be 831.6d
        }

        It 'every account''s Annual License Cost is the ASSESSABLE cost, and the Dynamics price is in the new column, beside it' {
            (Get-TsRow 'ok@contoso.com').'Annual License Cost (EUR)' | Should -Be $script:tsE3
            (Get-TsRow 'ok@contoso.com').'Unassessed Licence Cost (EUR)' | Should -Be 0
            foreach ($upn in @('disdyn@contoso.com', 'dyn2@contoso.com')) {
                (Get-TsRow $upn).'Annual License Cost (EUR)' | Should -Be $script:tsE3 -Because "$upn holds a Dynamics licence beside the suite"
                (Get-TsRow $upn).'Unassessed Licence Cost (EUR)' | Should -Be $script:tsDynSales
            }
            (Get-TsRow 'dynonly@contoso.com').'Annual License Cost (EUR)' | Should -Be 0
            (Get-TsRow 'dynonly@contoso.com').'Unassessed Licence Cost (EUR)' | Should -Be $script:tsDynEss
            # The tenant plan on a seat contributes to NEITHER figure.
            (Get-TsRow 'discis@contoso.com').'Annual License Cost (EUR)' | Should -Be $script:tsE3
            (Get-TsRow 'discis@contoso.com').'Unassessed Licence Cost (EUR)' | Should -Be 0
            # CONTROL: an ordinary add-on is summed into the assessable cost.
            (Get-TsRow 'dispbi@contoso.com').'Annual License Cost (EUR)' | Should -Be ($script:tsE3 + $script:tsPbi)
        }

        It 'THE POINT: the whole-account card on a disabled account books the Microsoft 365 E3 cost and never the tenant plan; beside a Dynamics licence it books that too, because a disabled account is dead on every channel' {
            # 010 raises DISABLED_ACCOUNT_REVIEW here (the audit did not verify the mailbox); the figure is the same AnnualCost either way.
            $plan = @($script:tsRecs['discis@contoso.com'] | Where-Object { $_.Tier -eq 1 -and $_.Savings -gt 0 })
            $plan.Count | Should -Be 1 -Because 'non-vacuity: 010 books a Tier 1 card on the tenant-plan seat'
            $plan[0].Savings | Should -Be $script:tsE3 -Because 'the card books the assessable cost (it booked 18,152.04 beside the tenant plan when that price was per-user); a tenant plan is never claimed'
            (Get-TsRow 'discis@contoso.com').'Estimated Annual Savings (EUR)' | Should -Be $script:tsE3
            (Get-TsRow 'discis@contoso.com').'Unassessed Licence Claimed (EUR)' | Should -Be 0
            $dyn = @($script:tsRecs['disdyn@contoso.com'] | Where-Object { $_.Tier -eq 1 -and $_.Savings -gt 0 })
            $dyn.Count | Should -Be 1 -Because 'non-vacuity: 010 books a Tier 1 card on the Dynamics holder'
            $dyn[0].Tag | Should -Be 'DISABLED_ACCOUNT_REVIEW'
            $dyn[0].Savings | Should -Be ($script:tsE3 + $script:tsDynSales) -Because '476.04 + 1,092.00 = 1,568.04: the licence is claimed into the card'
            $dyn[0].Savings | Should -Be 1568.04d
            @($dyn[0].Metadata['FlaggedSkus']) | Should -Be @('SPE_E3', 'DYN365_ENTERPRISE_SALES') -Because 'the claim stamp is the whole paid stack plus the licence'
            (Get-TsRow 'disdyn@contoso.com').'Estimated Annual Savings (EUR)' | Should -Be 1568.04d
            (Get-TsRow 'disdyn@contoso.com').'Unassessed Licence Claimed (EUR)' | Should -Be $script:tsDynSales
            # CONTROL: the card on the account with an ordinary add-on books the add-on too, so the exclusion of the tenant plan is the cost split's doing.
            $control = @($script:tsRecs['dispbi@contoso.com'] | Where-Object { $_.Tier -eq 1 -and $_.Savings -gt 0 })
            $control.Count | Should -Be 1
            $control[0].Savings | Should -Be ($script:tsE3 + $script:tsPbi)
        }

        It 'three accounts claim their Dynamics licence -- the disabled holder through 010, the two enabled holders through 030 -- and every other row claims nothing' {
            $claimers = @{ 'disdyn@contoso.com' = $script:tsDynSales; 'dyn2@contoso.com' = $script:tsDynSales; 'dynonly@contoso.com' = $script:tsDynEss }
            foreach ($upn in $claimers.Keys) {
                $row = Get-TsRow $upn
                (ConvertTo-StableDecimal $row.'Unassessed Licence Claimed (EUR)') | Should -Be $claimers[$upn] -Because "$upn claims the whole of its Dynamics cost"
                (ConvertTo-StableDecimal $row.'Unassessed Licence Claimed (EUR)') | Should -Be ((ConvertTo-StableDecimal $row.'Unassessed Licence Cost (EUR)')) -Because 'column 108 is the part of column 107 the row books'
                (ConvertTo-StableDecimal $row.'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $row.'Annual License Cost (EUR)') + $claimers[$upn]) -Because "$upn : the assessable cost plus the claimed licence"
            }
            (Get-TsRow 'dyn2@contoso.com').'All Tags' | Should -Be 'NEVER_SIGNED_IN'
            (Get-TsRow 'dynonly@contoso.com').'All Tags' | Should -Be 'NEVER_SIGNED_IN'
            (Get-TsRow 'dynonly@contoso.com').'Estimated Annual Savings (EUR)' | Should -Be $script:tsDynEss -Because 'the zero-cost leg of 030 books the licence it claims: 0 + 69.30 x 12'
            foreach ($upn in @('ok@contoso.com', 'dispbi@contoso.com', 'discis@contoso.com')) {
                (Get-TsRow $upn).'Unassessed Licence Claimed (EUR)' | Should -Be 0 -Because "$upn holds no Dynamics app licence"
            }
        }

        It 'a row books at most its assessable cost plus the Dynamics cost it claims (column 108), and a row that claims nothing books at most its assessable cost' {
            foreach ($row in $script:tsRows) {
                $ceiling = (ConvertTo-StableDecimal $row.'Annual License Cost (EUR)') + (ConvertTo-StableDecimal $row.'Unassessed Licence Claimed (EUR)')
                (ConvertTo-StableDecimal $row.'Estimated Annual Savings (EUR)') | Should -BeLessOrEqual $ceiling -Because $row.'User Principal Name'
                if ((ConvertTo-StableDecimal $row.'Unassessed Licence Claimed (EUR)') -eq 0) {
                    (ConvertTo-StableDecimal $row.'Estimated Annual Savings (EUR)') | Should -BeLessOrEqual ((ConvertTo-StableDecimal $row.'Annual License Cost (EUR)')) -Because "$($row.'User Principal Name') claims nothing, so the old cap stands"
                }
            }
        }

        It 'a priced Dynamics licence is understood: the account holds no unknown licence, so a duplicate beside it would not be hedged' {
            foreach ($upn in @('disdyn@contoso.com', 'dyn2@contoso.com', 'dynonly@contoso.com')) {
                $script:tsContexts[$upn].HasUnknownSku | Should -BeFalse -Because $upn
                @($script:tsContexts[$upn].UnknownSkus).Count | Should -Be 0
            }
        }
    }

    Context 'the tenant-level surfaces: the SKU inventory, the executive summary, the .txt' {
        BeforeAll {
            $script:tsFolder = Join-Path $TestDrive 'tenant-spend-run'
            New-Item -ItemType Directory -Path $script:tsFolder -Force | Out-Null
            $script:tsStamp = '20261012_000000'
            $script:tsInv = New-TsInventory
            $script:tsRowArray = @($script:tsRows)
            # en-US pins the strings the narrative prints; the CSVs are written and read in the same culture.
            $orig = [System.Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('en-US')
                $script:tsUserCsv = Export-LicenseOptimizationCsv -Rows $script:tsRowArray -OutputFolder $script:tsFolder -Timestamp $script:tsStamp
                $script:tsSkuCsv = Export-SkuInventoryCsv -SubscribedSkus $script:tsSubscribed -SkuInventoryData $script:tsInv -OutputFolder $script:tsFolder -Timestamp $script:tsStamp
                $script:tsSummary = Build-ExecutiveSummary -UserRows $script:tsRowArray -SkuInventoryData $script:tsInv -SubscribedSkus $script:tsSubscribed
                $script:tsSummaryCsv = Export-ExecutiveSummaryCsv -SummaryRows $script:tsSummary -OutputFolder $script:tsFolder -Timestamp $script:tsStamp
                $script:tsTxtPath = Export-OptimizationSummaryText -UserRows $script:tsRowArray -SummaryRows $script:tsSummary -SubscribedSkus $script:tsSubscribed `
                    -OutputFolder $script:tsFolder -Timestamp $script:tsStamp -SkuInventoryData $script:tsInv
            } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $orig }
            $script:tsTxt = @(Get-Content -LiteralPath $script:tsTxtPath -Encoding UTF8)
            function script:Get-TsAmount { param([string]$Tier, [string]$Category) (ConvertTo-StableDecimal (@($script:tsSummary | Where-Object { $_.Tier -eq $Tier -and $_.Category -eq $Category })[0].'Annual Amount (EUR)')) }
            $script:tsStorage = [math]::Round((ConvertTo-StableDecimal $script:tsP['SHAREPOINTSTORAGE']) * 12 * 1000, 2)
            $script:tsPlan = [math]::Round((ConvertTo-StableDecimal $script:tsP['DYN365_CUSTOMER_INSIGHTS_BASE']) * 12 * 1, 2)
            $script:tsTenantLevel = $script:tsStorage + $script:tsPlan
            $script:tsUnassessed = 2 * $script:tsDynSales + $script:tsDynEss
            # The assessable cost of every account, the Dynamics licence's unassigned seats (3 x 91.00 x 12) and E3's three spare seats (8 bought less the 5 held) are the pool.
            $script:tsAssessable = 5 * $script:tsE3 + $script:tsPbi
            $script:tsPool = [math]::Round(3 * (ConvertTo-StableDecimal $script:tsP['DYN365_ENTERPRISE_SALES']) * 12 + 3 * (ConvertTo-StableDecimal $script:tsP['SPE_E3']) * 12, 2)
            $script:tsTotal = $script:tsAssessable + $script:tsUnassessed + $script:tsTenantLevel + $script:tsPool
        }

        It 'the SKU inventory CSV prices a tenant-level subscription at price x 12 x the units it holds, and a user-level one at price x consumed' {
            $csv = Import-Csv -LiteralPath $script:tsSkuCsv
            $cult = [System.Globalization.CultureInfo]::GetCultureInfo('en-US')
            $annual = { param($Part) [decimal]::Parse((@($csv | Where-Object { $_.SkuPartNumber -eq $Part })[0].'Annual Total Cost (EUR)'), $cult) }
            (& $annual 'SHAREPOINTSTORAGE') | Should -Be $script:tsStorage
            (& $annual 'DYN365_CUSTOMER_INSIGHTS_BASE') | Should -Be $script:tsPlan
            (& $annual 'DYN365_ENTERPRISE_SALES') | Should -Be (2 * $script:tsDynSales) -Because 'a user-level subscription: price x the 2 seats assigned'
            (& $annual 'SPE_E3') | Should -Be (5 * $script:tsE3) -Because 'a user-level subscription: price x the 5 seats assigned (the five SPE_E3 accounts)'
        }

        It 'Total Annual M365 Spend is the assessable cost + the Dynamics licences + the tenant-level subscriptions + the pool, to the cent' {
            # Assessable 2,525.40 (five Microsoft 365 E3 at 476.04 and one Power BI Pro at 145.20) + the Dynamics licences 3,015.60
            # (2 x 1,092.00 + 831.60) + the tenant-level subscriptions 19,836.00 (1,000 GB at 2.16 + the plan at 17,676.00) + the pool
            # 4,704.12 (3 spare Dynamics seats at 1,092.00 + 3 spare E3 seats at 476.04: 8 bought, 5 held). Sum: 2,525.40 + 3,015.60 +
            # 19,836.00 + 4,704.12 = 30,081.12.
            $script:tsTotal | Should -Be 30081.12d -Because 'non-vacuity: the independent sum, from the price list'
            Get-TsAmount 'Overview' 'Total Annual M365 Spend' | Should -Be $script:tsTotal
            # UNCHANGED by the claims (the second decision of 2026-10-12): the Dynamics cost was already in the spend through column 107, and a claim moves
            # the SAVINGS, not the bill. The three claimers add 3,015.60 to the rows' savings and nothing to the 30,081.12.
            Get-TsAmount 'Overview' 'Total Annual M365 Spend' | Should -Be 30081.12d -Because 'the bill is the same bill'
        }

        It 'the Dynamics licence''s spare seats are in the pool; the tenant-level subscriptions are not (they are counted once, in the Spend rows)' {
            $pool = @($script:tsSummary | Where-Object { $_.Tier -eq 'Pool' -and $_.Category -notmatch 'TOTAL' } | ForEach-Object { $_.Category })
            $pool | Should -Contain 'Dynamics 365 for Sales Enterprise Edition (3/5 unassigned)'
            @($pool | Where-Object { $_ -like '*Extra File Storage*' -or $_ -like '*Customer Insights*' }).Count | Should -Be 0
            Get-TsAmount 'Pool' 'POOL WASTE TOTAL' | Should -Be $script:tsPool
            Get-TsAmount 'Spend' 'TENANT-LEVEL SUBSCRIPTIONS TOTAL' | Should -Be $script:tsTenantLevel
            # The row keeps the COUNTED spend as its amount and says in its label how much of it is booked for removal (here all of it: the three holders claim).
            $en = [System.Globalization.CultureInfo]::GetCultureInfo('en-US')
            $label = 'Unassessed app licences (Dynamics 365): 3 account(s), of which ' + $script:tsEuro + $script:tsUnassessed.ToString('N2', $en) + '/yr on 3 disabled, dormant or never-signed-in account(s) is booked for removal'
            Get-TsAmount 'Spend' $label | Should -Be $script:tsUnassessed
        }

        It 'the headline is the user savings + the pool and nothing else: the Spend rows are not savings, and the reconciliation holds with them present' {
            $headline = Get-TsAmount 'Overview' 'Estimated Optimization Potential'
            $userSavings = (ConvertTo-StableDecimal ($script:tsRowArray | Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum)
            $headline | Should -Be ($userSavings + $script:tsPool)
            # BY HAND (the second decision of 2026-10-12). The six rows book: ok@ 476.04 + disdyn@ 1,568.04 (476.04 + 1,092.00) + dispbi@ 621.24 (476.04 + 145.20)
            # + discis@ 476.04 + dynonly@ 831.60 (0 + 831.60) + dyn2@ 1,568.04 (476.04 + 1,092.00) = 5,541.00. Before the claims it was 2,525.40, so the
            # savings grew by 3,015.60 = 1,092.00 + 831.60 + 1,092.00, exactly the Dynamics cost the three claimers hold. With the pool (4,704.12) the
            # headline is 10,245.12; and Tier 1 holds every row (all six primaries are Tier 1), so the TIER 1 SUBTOTAL is 5,541.00.
            $userSavings | Should -Be 5541.00
            ($script:tsAssessable + $script:tsUnassessed) | Should -Be 5541.00 -Because 'the independent sum: 2,525.40 assessable + 3,015.60 claimed'
            $headline | Should -Be 10245.12d
            Get-TsAmount 'Tier 1' 'TIER 1 SUBTOTAL' | Should -Be 5541.00
            $tier1 = Get-TsAmount 'Tier 1' 'TIER 1 SUBTOTAL'
            $tier2 = Get-TsAmount 'Tier 2' 'TIER 2 SUBTOTAL'
            $otherRow = @($script:tsSummary | Where-Object { $_.Category -like 'OTHER SAVINGS*' })
            $other = 0; if ($otherRow.Count -gt 0) { $other = (ConvertTo-StableDecimal $otherRow[0].'Annual Amount (EUR)') }
            ($tier1 + $tier2 + $other + (Get-TsAmount 'Pool' 'POOL WASTE TOTAL')) | Should -Be $headline
            @($script:tsSummary | Where-Object { $_.Tier -eq 'Spend' }).Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the Spend rows are in the summary being reconciled'
        }

        It 'the .txt prints the same bill: the headline line, the SPEND COUNTED, NOT ASSESSED block, and the pool block agree with the exec summary' {
            $e = $script:tsEuro
            $en = [System.Globalization.CultureInfo]::GetCultureInfo('en-US')
            $line = { param($Pattern) @($script:tsTxt | Where-Object { $_ -match $Pattern }) }
            @(& $line ('^  Total Annual M365 Spend\s+: ' + [regex]::Escape($e + $script:tsTotal.ToString('N2', $en)) + '$')).Count | Should -Be 1
            @(& $line '^  SPEND COUNTED, NOT ASSESSED:').Count | Should -Be 1
            @(& $line ('^      Office 365 Extra File Storage: 1000 unit\(s\) -- ' + [regex]::Escape($e + $script:tsStorage.ToString('N2', $en)) + '/yr$')).Count | Should -Be 1
            @(& $line ('^      Tenant-level subscriptions total : ' + [regex]::Escape($e + $script:tsTenantLevel.ToString('N2', $en)) + '/yr')).Count | Should -Be 1
            @(& $line ('^    Dynamics 365 user licences: 3 account\(s\) -- ' + [regex]::Escape($e + $script:tsUnassessed.ToString('N2', $en)) + '/yr counted in spend')).Count | Should -Be 1
            # ... and the rest of that line says how much of the counted spend is booked: here all of it (the three holders claim), so there is no "rest".
            @(& $line ('^    Dynamics 365 user licences: 3 account\(s\) -- ' + [regex]::Escape($e + $script:tsUnassessed.ToString('N2', $en)) + '/yr counted in spend; ' + [regex]::Escape($e + $script:tsUnassessed.ToString('N2', $en)) + '/yr of it on 3 disabled, dormant or never-signed-in account\(s\) is booked for removal \(no Dynamics usage is collected\)$')).Count | Should -Be 1
            @(& $line '^    Note: these amounts are inside Total Annual M365 Spend and in no saving, apart from the Dynamics 365 amount booked for removal above\.$').Count | Should -Be 1 -Because 'a Note that said "in no saving" would be false of the booked part'
            @(& $line ('^    Pool waste total\s+: ' + [regex]::Escape($e + $script:tsPool.ToString('N2', $en)) + '/yr')).Count | Should -Be 1
        }

        It 'the Dynamics amount that a sign-in route BOOKS has a Spend row and a .txt line of its own, for a machine to read: the claimed amount and the number of accounts, beside the counted spend and never instead of it (the first fix round)' {
            $e = $script:tsEuro
            $en = [System.Globalization.CultureInfo]::GetCultureInfo('en-US')
            $row = @($script:tsSummary | Where-Object { $_.Tier -eq 'Spend' -and $_.Category -like 'Dynamics 365 app licences booked for removal:*' })
            $row.Count | Should -Be 1
            $row[0].Category | Should -Be 'Dynamics 365 app licences booked for removal: 3 account(s)'
            $row[0].Users | Should -Be 3
            (ConvertTo-StableDecimal $row[0].'Annual Amount (EUR)') | Should -Be $script:tsUnassessed -Because 'the three holders claim, so the whole counted Dynamics spend is booked'
            $row[0].'Pct of Spend' | Should -Be ([math]::Round($script:tsUnassessed / $script:tsTotal * 100, 1).ToString($en) + '%') -Because 'the spend percentage, like its neighbours'
            # it stands directly after the counted row, in the Spend tier, and the counted row keeps its amount
            $spend = @($script:tsSummary | Where-Object { $_.Tier -eq 'Spend' })
            $countedAt = [array]::IndexOf(@($spend | ForEach-Object { $_.Category }), @($spend | Where-Object { $_.Category -like 'Unassessed app licences (Dynamics 365):*' })[0].Category)
            $countedAt | Should -BeGreaterOrEqual 0
            $spend[$countedAt + 1].Category | Should -Be $row[0].Category
            (ConvertTo-StableDecimal $spend[$countedAt].'Annual Amount (EUR)') | Should -Be $script:tsUnassessed
            # the .txt: one line, directly after the counted line
            $line = '    Dynamics 365 user licences booked for removal: 3 account(s) -- ' + $e + $script:tsUnassessed.ToString('N2', $en) + '/yr (disabled, dormant or never signed in)'
            @($script:tsTxt | Where-Object { $_ -ceq $line }).Count | Should -Be 1
            $countedLine = [array]::FindIndex([string[]]@($script:tsTxt), [Predicate[string]]{ param($l) $l.StartsWith('    Dynamics 365 user licences: ') })
            $countedLine | Should -BeGreaterOrEqual 0
            $script:tsTxt[$countedLine + 1] | Should -BeExactly $line
            # NOT a saving of its own and NOT spend: the bill and the reconciliation are the ones the neighbouring pins hold
            Get-TsAmount 'Overview' 'Total Annual M365 Spend' | Should -Be $script:tsTotal
            (Get-TsAmount 'Overview' 'Estimated Optimization Potential') | Should -Be 10245.12d
        }

        It 'a tenant where no sign-in route booked any of it (a CSV from a run before the claim existed: no column 108, every row at the savings its card booked without the licence) has neither the row nor the line, the spend is the same bill, and the headline is the current one less the claimed total (the second fix round)' {
            $e = $script:tsEuro
            $en = [System.Globalization.CultureInfo]::GetCultureInfo('en-US')
            $claimedTotal = $script:tsUnassessed        # 3,015.60: what the three claimers add to the rows' savings
            $legacyRows = @(ConvertTo-TsLegacyRows $script:tsRowArray)
            # NON-VACUITY: the fixture really is pre-claim. No row has column 108; each row is its current savings less its own claimed amount; the claiming
            # slices lost exactly the claim (a Dynamics-only account's slice is gone: it booked nothing before the claim existed); the others are untouched.
            $legacyRows.Count | Should -Be $script:tsRowArray.Count
            @($legacyRows | Where-Object { $_.PSObject.Properties['Unassessed Licence Claimed (EUR)'] }).Count | Should -Be 0 -Because 'the older CSV has no column 108'
            foreach ($row in $script:tsRowArray) {
                $legacy = @($legacyRows | Where-Object { $_.'User Principal Name' -eq $row.'User Principal Name' })[0]
                (ConvertTo-StableDecimal $legacy.'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $row.'Estimated Annual Savings (EUR)') - (ConvertTo-StableDecimal $row.'Unassessed Licence Claimed (EUR)')) -Because "$($row.'User Principal Name') : its savings are the claim-free figure"
            }
            ((ConvertTo-StableDecimal (ConvertTo-StableDecimal ($legacyRows | Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum))) | Should -Be $script:tsAssessable -Because 'by hand: 2,525.40, the assessable cost the six accounts book with nothing claimed'
            (@($legacyRows | Where-Object { $_.'User Principal Name' -eq 'disdyn@contoso.com' })[0]).'Savings Breakdown' | Should -Be 'DISABLED_ACCOUNT_REVIEW=476.04' -Because 'the claiming slice lost the claim'
            (@($legacyRows | Where-Object { $_.'User Principal Name' -eq 'dynonly@contoso.com' })[0]).'Savings Breakdown' | Should -Be '' -Because 'the Dynamics-only account booked nothing before the claim existed'
            (@($legacyRows | Where-Object { $_.'User Principal Name' -eq 'ok@contoso.com' })[0]).'Savings Breakdown' | Should -Be (Get-TsRow 'ok@contoso.com').'Savings Breakdown' -Because 'a row that claims nothing is untouched'
            $orig = [System.Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = $en
                $summary = Build-ExecutiveSummary -UserRows $legacyRows -SkuInventoryData $script:tsInv -SubscribedSkus $script:tsSubscribed
                $folder = Join-Path $TestDrive 'tenant-spend-legacy'; New-Item -ItemType Directory -Path $folder -Force | Out-Null
                $txtPath = Export-OptimizationSummaryText -UserRows $legacyRows -SummaryRows $summary -SubscribedSkus $script:tsSubscribed -OutputFolder $folder -Timestamp '20261012_000002' -SkuInventoryData $script:tsInv
            } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $orig }
            $txt = @(Get-Content -LiteralPath $txtPath -Encoding UTF8)
            $amount = { param($Tier, $Category) (ConvertTo-StableDecimal (@($summary | Where-Object { $_.Tier -eq $Tier -and $_.Category -eq $Category })[0].'Annual Amount (EUR)')) }
            @($summary | Where-Object { $_.Category -like 'Dynamics 365 app licences booked for removal:*' }).Count | Should -Be 0
            @($txt | Where-Object { $_ -like '*booked for removal*' }).Count | Should -Be 0
            $dyn = @($summary | Where-Object { $_.Tier -eq 'Spend' -and $_.Category -like 'Unassessed app licences (Dynamics 365):*' })
            $dyn.Count | Should -Be 1 -Because 'non-vacuity: the counted row is there'
            $dyn[0].Category | Should -Be 'Unassessed app licences (Dynamics 365): 3 account(s)'
            @($txt | Where-Object { $_ -ceq ('    Dynamics 365 user licences: 3 account(s) -- ' + $e + $script:tsUnassessed.ToString('N2', $en) + '/yr counted in spend; no assessment books them (no Dynamics usage is collected)') }).Count | Should -Be 1
            # the spend is the same bill with and without the claim: the claim moves the savings, not the spend
            (& $amount 'Overview' 'Total Annual M365 Spend') | Should -Be $script:tsTotal
            # THE DERIVATION: the headline of a run before the claim existed is the current headline less exactly what the claimers add (3,015.60), and the reconciliation holds
            $headlineCurrent = Get-TsAmount 'Overview' 'Estimated Optimization Potential'
            $headlineLegacy = & $amount 'Overview' 'Estimated Optimization Potential'
            $headlineLegacy | Should -Be ($headlineCurrent - $claimedTotal) -Because 'headline(legacy) == headline(current) - claimed total'
            $headlineLegacy | Should -Be 7229.52d -Because 'by hand: 2,525.40 of rows + the pool 4,704.12'
            (& $amount 'Tier 1' 'TIER 1 SUBTOTAL') | Should -Be ((Get-TsAmount 'Tier 1' 'TIER 1 SUBTOTAL') - $claimedTotal)
            (& $amount 'Tier 1' 'TIER 1 SUBTOTAL') | Should -Be 2525.4d
            $otherRow = @($summary | Where-Object { $_.Category -like 'OTHER SAVINGS*' })
            $other = 0; if ($otherRow.Count -gt 0) { $other = (ConvertTo-StableDecimal $otherRow[0].'Annual Amount (EUR)') }
            ((& $amount 'Tier 1' 'TIER 1 SUBTOTAL') + (& $amount 'Tier 2' 'TIER 2 SUBTOTAL') + $other + (& $amount 'Pool' 'POOL WASTE TOTAL')) | Should -Be $headlineLegacy -Because 'the reconciliation holds on the older CSV too'
        }

        It 'the partly claimed case: an active Dynamics holder that no card claims stays in the counted spend only, the row label says how much is booked and on how many accounts, and the .txt says the rest is not assessed' {
            # The fixture's three Dynamics holders all claim; this adds a fourth that is healthy (no finding, so no claim). Built through the real row
            # builder: a context that holds the licence and no recommendation.
            $active = [UserContext]::new()
            $active.UPN = 'active@contoso.com'; $active.DisplayName = 'Active'; $active.Department = 'IT'; $active.UserType = 'Member'
            $active.IsAccountEnabled = $true; $active.IsLicensed = $true; $active.AssignedSkus = 'SPE_E3; DYN365_ENTERPRISE_SALES'
            $active.SkuList = [string[]]@('SPE_E3', 'DYN365_ENTERPRISE_SALES'); $active.LicenseFriendly = 'Microsoft 365 E3; Dynamics 365 Sales Enterprise'
            $active.AnnualCost = (ConvertTo-StableDecimal $script:tsE3); $active.MonthlyCost = [math]::Round((ConvertTo-StableDecimal $script:tsE3) / 12, 2)
            $active.UnassessedAnnualCost = (ConvertTo-StableDecimal $script:tsDynSales); $active.UnassessedSkus = [string[]]@('DYN365_ENTERPRISE_SALES')
            $active.DesktopApps = @(); $active.WebApps = @(); $active.MobileApps = @()
            $activeRow = Build-UserRow -Context $active -Recommendations @() -PrimaryCategory '' -SkuInventoryData @{}
            $activeRow.'Unassessed Licence Cost (EUR)' | Should -Be $script:tsDynSales -Because 'non-vacuity: the holder is in the counted spend'
            $activeRow.'Unassessed Licence Claimed (EUR)' | Should -Be 0 -Because 'non-vacuity: and no card claims it'
            $rows = @($script:tsRowArray) + @($activeRow)
            $orig = [System.Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('en-US')
                $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData $script:tsInv -SubscribedSkus $script:tsSubscribed
                $partialFolder = Join-Path $TestDrive 'tenant-spend-partial'; New-Item -ItemType Directory -Path $partialFolder -Force | Out-Null
                $txtPath = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -SubscribedSkus $script:tsSubscribed -OutputFolder $partialFolder -Timestamp '20261012_000001' -SkuInventoryData $script:tsInv
            } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $orig }
            $en = [System.Globalization.CultureInfo]::GetCultureInfo('en-US')
            $counted = $script:tsUnassessed + $script:tsDynSales          # 3,015.60 + 1,092.00 = 4,107.60, on four accounts
            $claimed = $script:tsUnassessed                                # 3,015.60, on three
            $dynRow = @($summary | Where-Object { $_.Tier -eq 'Spend' -and $_.Category -like 'Unassessed app licences (Dynamics 365):*' })
            $dynRow.Count | Should -Be 1
            $dynRow[0].Category | Should -Be ('Unassessed app licences (Dynamics 365): 4 account(s), of which ' + $script:tsEuro + $claimed.ToString('N2', $en) + '/yr on 3 disabled, dormant or never-signed-in account(s) is booked for removal')
            (ConvertTo-StableDecimal $dynRow[0].'Annual Amount (EUR)') | Should -Be $counted -Because 'the row keeps the COUNTED spend as its amount'
            $dynRow[0].Users | Should -Be 4
            $txt = @(Get-Content -LiteralPath $txtPath -Encoding UTF8)
            $e = $script:tsEuro
            @($txt | Where-Object { $_ -ceq ('    Dynamics 365 user licences: 4 account(s) -- ' + $e + $counted.ToString('N2', $en) + '/yr counted in spend; ' + $e + $claimed.ToString('N2', $en) + '/yr of it on 3 disabled, dormant or never-signed-in account(s) is booked for removal, the rest is not assessed (no Dynamics usage is collected)') }).Count |
                Should -Be 1
            # The booked part has a row and a line of its own (the first fix round): the CLAIMED part on the claiming accounts, never the counted spend.
            $bookedRow = @($summary | Where-Object { $_.Tier -eq 'Spend' -and $_.Category -like 'Dynamics 365 app licences booked for removal:*' })
            $bookedRow.Count | Should -Be 1
            $bookedRow[0].Category | Should -Be 'Dynamics 365 app licences booked for removal: 3 account(s)'
            $bookedRow[0].Users | Should -Be 3
            (ConvertTo-StableDecimal $bookedRow[0].'Annual Amount (EUR)') | Should -Be $claimed -Because 'the three claiming holders, not the four holders the counted spend covers'
            @($txt | Where-Object { $_ -ceq ('    Dynamics 365 user licences booked for removal: 3 account(s) -- ' + $e + $claimed.ToString('N2', $en) + '/yr (disabled, dormant or never signed in)') }).Count | Should -Be 1
            # the reconciliation still holds: the claim is inside the rows, the unclaimed holder adds nothing to the savings
            $headline = (ConvertTo-StableDecimal (@($summary | Where-Object { $_.Category -eq 'Estimated Optimization Potential' })[0].'Annual Amount (EUR)'))
            $headline | Should -Be 10245.12d -Because 'the active holder books nothing'
            $tier1 = (ConvertTo-StableDecimal (@($summary | Where-Object { $_.Tier -eq 'Tier 1' -and $_.Category -eq 'TIER 1 SUBTOTAL' })[0].'Annual Amount (EUR)'))
            $tier1 | Should -Be 5541.00
            # CONTROL: the same rows without the claimed column (an older CSV) read 0 claimed, so the label is the old one and the line the old one.
            $legacyRows = @(ConvertTo-TsLegacyRows $rows)
            $legacy = Build-ExecutiveSummary -UserRows $legacyRows -SkuInventoryData $script:tsInv -SubscribedSkus $script:tsSubscribed
            @($legacy | Where-Object { $_.Tier -eq 'Spend' -and $_.Category -eq 'Unassessed app licences (Dynamics 365): 4 account(s)' }).Count | Should -Be 1
            (ConvertTo-StableDecimal (@($legacy | Where-Object { $_.Category -eq 'Estimated Optimization Potential' })[0].'Annual Amount (EUR)')) | Should -Be ($headline - $claimed) -Because 'the older CSV books what the run before the claim booked: the headline less the claimed 3,015.60 (the active holder claims nothing)'
        }

        It 'the remediation plan books the same euros as the headline, claims included: Totals.SavingsEUR = the user rows (claims inside them) + the pool (child process, Set-StrictMode -Version Latest)' {
            $repo = $script:tsRoot
            $script = @'
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath '__REPO__'
Import-Module ./modules/Helpers.psm1 -Force -DisableNameChecking
Import-Module ./modules/TargetLicense.psm1 -Force -DisableNameChecking
Import-Module ./modules/RemediationEngine.psm1 -Force -DisableNameChecking
$null = Initialize-SkuData -ScriptRoot (Get-Location).Path -WarningAction SilentlyContinue 6> $null
$inv = [System.Globalization.CultureInfo]::InvariantCulture
$rows = @(Import-Csv -LiteralPath '__USERS__')
$skus = @(Import-Csv -LiteralPath '__SKUS__')
$ad = Import-RemediationActions -Path './remediation/RemediationActions.json'
$plan = Build-RemediationPlan -UserRows $rows -SkuRows $skus -ActionData $ad -Config @{ HourlyRateEUR = [decimal]125 }
"PLAN=$(([decimal]$plan.Totals.SavingsEUR).ToString($inv))"
'@ -replace '__REPO__', $repo -replace '__USERS__', $script:tsUserCsv -replace '__SKUS__', $script:tsSkuCsv
            $tmp = Join-Path ([System.IO.Path]::GetTempPath()) "loa_ts_plan_$([guid]::NewGuid().ToString('N')).ps1"
            try {
                Set-Content -LiteralPath $tmp -Value $script -Encoding UTF8
                $out = & pwsh -NoProfile -File $tmp 2>&1
                $joined = ($out | ForEach-Object { "$_" }) -join "`n"
                $m = [regex]::Match($joined, 'PLAN=(?<p>[\d.]+)')
                $m.Success | Should -BeTrue -Because "the child process must report its figure. Output was:`n$joined"
                $headline = Get-TsAmount 'Overview' 'Estimated Optimization Potential'
                [decimal]::Parse($m.Groups['p'].Value, [System.Globalization.CultureInfo]::InvariantCulture) | Should -Be $headline -Because 'the plan total and the headline are the same euros: 5,541.00 in the rows (3,015.60 of it claimed) + 4,704.12 in the pool'
            } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
        }

        It 'the real AssessmentDoc parser reads the .txt back into the same subscriptions, total and Dynamics accounts' {
            $docSrc = Get-Content -LiteralPath (Join-Path $script:tsRoot 'postprocess\M365-AssessmentDoc.ps1') -Raw
            $startIdx = $docSrc.IndexOf('function Get-LineValue([string]$line) {')
            $endIdx = $docSrc.IndexOf('Override financial data from HTML heatmap')
            $startIdx | Should -BeGreaterThan -1
            $endIdx | Should -BeGreaterThan $startIdx
            $lines = $script:tsTxt
            $CustomerName = 'Contoso'
            $sb = [scriptblock]::Create("Set-StrictMode -Version Latest`n" + $docSrc.Substring($startIdx, $endIdx - $startIdx) + "`n`$result")
            $r = & $sb
            $r.spendNotAssessed | Should -Not -BeNullOrEmpty
            @($r.spendNotAssessed.items | ForEach-Object { $_.name }) | Should -Be @('Dynamics 365 Customer Insights Standalone', 'Office 365 Extra File Storage') -Because 'largest yearly amount first'
            $r.spendNotAssessed.items[1].units | Should -Be '1000'
            $r.spendNotAssessed.dynamics.accounts | Should -Be '3'
            $r.spendNotAssessed.dynamics.amount | Should -Be ($script:tsEuro + $script:tsUnassessed.ToString('N2', [System.Globalization.CultureInfo]::GetCultureInfo('en-US'))) -Because 'the parser keeps reading the COUNTED amount off the head of the line, whatever the tail says about what is booked'
            $r.spendNotAssessed.total | Should -Be ($script:tsEuro + $script:tsTenantLevel.ToString('N2', [System.Globalization.CultureInfo]::GetCultureInfo('en-US')))
            $r.totalAnnualSpend | Should -Be ($script:tsEuro + $script:tsTotal.ToString('N2', [System.Globalization.CultureInfo]::GetCultureInfo('en-US')))
        }

        It 'the heatmap''s Total Annual Spend KPI on the page is the same bill, and its savings KPI is the headline' {
            $heatmap = Join-Path $script:tsRoot 'postprocess\M365-Heatmap.ps1'
            & $heatmap -OutputFolder $script:tsFolder *> $null
            $html = Get-ChildItem $script:tsFolder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1
            $html | Should -Not -BeNullOrEmpty -Because 'the heatmap produced its page'
            $text = Get-Content -LiteralPath $html.FullName -Raw
            $m = [regex]::Match($text, '(?s)<div class="label">Total Annual Spend</div>\s*<div class="value">([^<]*)</div>')
            $m.Success | Should -BeTrue
            $m.Groups[1].Value | Should -Be ('&euro;' + [string]::Format([cultureinfo]::InvariantCulture, '{0:N0}', $script:tsTotal) + '/yr')
            $s = [regex]::Match($text, '(?s)<div class="label">Potential Annual Savings</div>\s*<div class="value">([^<]*)</div>')
            $s.Success | Should -BeTrue
            $headline = (ConvertTo-StableDecimal (@($script:tsSummary | Where-Object { $_.Category -eq 'Estimated Optimization Potential' })[0].'Annual Amount (EUR)'))
            $s.Groups[1].Value | Should -Be ('&euro;' + [string]::Format([cultureinfo]::InvariantCulture, '{0:N0}', $headline) + '/yr')
        }
    }
}
