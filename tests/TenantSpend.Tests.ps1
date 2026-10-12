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
    #   ok@       Microsoft 365 E3, enabled                                     -- the control
    #   disdyn@   DISABLED, Microsoft 365 E3 + Dynamics 365 Sales Enterprise    -- 010 books the E3 cost; the Dynamics 91.00 x 12 is not in it
    #   dispbi@   DISABLED, Microsoft 365 E3 + Power BI Pro                     -- CONTROL: an ordinary add-on IS in the cost 010 books
    #   discis@   DISABLED, Microsoft 365 E3 + the Customer Insights base plan  -- a tenant plan on a seat (the #356 review's case)
    #   dynonly@  enabled, Business Central Essentials alone                    -- no assessable cost at all
    #   dyn2@     enabled, Microsoft 365 E3 + Dynamics 365 Sales Enterprise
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
    $tenant = @{ SkuData = $script:tsSkuData; AvailableData = @('ActivityData'); UserDisabledPlansMap = @{}; ExoConnected = $false }
    $script:tsContexts = @{}
    $script:tsRecs = @{}
    $script:tsRows = [System.Collections.Generic.List[object]]::new()
    foreach ($upn in $script:tsAccounts.Keys) {
        $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inv -EntraData @{ AdminRoles = @{}; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
            -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} } -SkuData $script:tsSkuData -Thresholds $thresholds
        $recs = @(Invoke-Scenarios -Scenarios $script:tsScenarios -Context $ctx -TenantContext $tenant)
        $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $inv
        $script:tsContexts[$upn] = $ctx
        $script:tsRecs[$upn] = $recs
        $script:tsRows.Add($row)
    }
    function script:Get-TsRow { param([string]$Upn) @($script:tsRows | Where-Object { $_.'User Principal Name' -eq $Upn })[0] }

    # Independent arithmetic from the price list (never from the code under test).
    $script:tsP = $script:tsSkuData.MonthlyPrices
    $script:tsE3 = [math]::Round([decimal]$script:tsP['SPE_E3'] * 12, 2)
    $script:tsPbi = [math]::Round([decimal]$script:tsP['POWER_BI_PRO'] * 12, 2)
    $script:tsDynSales = [math]::Round([decimal]$script:tsP['DYN365_ENTERPRISE_SALES'] * 12, 2)
    $script:tsDynEss = [math]::Round([decimal]$script:tsP['DYN365_BUSCENTRAL_ESSENTIAL'] * 12, 2)
}

Describe 'TenantSpend -- one tenant through every surface' {

    Context 'the per-user path: Build-UserContext -> scenarios -> the CSV row' {
        It 'the price list holds the figures the rest of this file recomputes from (non-vacuity)' {
            $script:tsE3 | Should -Be 476.04
            $script:tsPbi | Should -Be 145.20
            $script:tsDynSales | Should -Be 1092.00
            $script:tsDynEss | Should -Be 831.60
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

        It 'THE POINT: the whole-account card on a disabled account books the Microsoft 365 E3 cost and never the Dynamics licence or the tenant plan' {
            # 010 raises DISABLED_ACCOUNT_REVIEW here (the audit did not verify the mailbox); the figure is the same AnnualCost either way.
            foreach ($upn in @('disdyn@contoso.com', 'discis@contoso.com')) {
                $card = @($script:tsRecs[$upn] | Where-Object { $_.Tier -eq 1 -and $_.Savings -gt 0 })
                $card.Count | Should -Be 1 -Because "non-vacuity: 010 books a Tier 1 card on $upn"
                $card[0].Savings | Should -Be $script:tsE3 -Because "${upn}: the card books the assessable cost (it booked 18,152.04 beside the tenant plan when that price was per-user)"
                (Get-TsRow $upn).'Estimated Annual Savings (EUR)' | Should -Be $script:tsE3
            }
            # CONTROL: the card on the account with an ordinary add-on books the add-on too, so the exclusion is the cost split's doing.
            $control = @($script:tsRecs['dispbi@contoso.com'] | Where-Object { $_.Tier -eq 1 -and $_.Savings -gt 0 })
            $control.Count | Should -Be 1
            $control[0].Savings | Should -Be ($script:tsE3 + $script:tsPbi)
        }

        It 'no row books more than its own assessable cost, and the Dynamics-only account books nothing' {
            foreach ($row in $script:tsRows) {
                [decimal]$row.'Estimated Annual Savings (EUR)' | Should -BeLessOrEqual ([decimal]$row.'Annual License Cost (EUR)') -Because $row.'User Principal Name'
            }
            (Get-TsRow 'dynonly@contoso.com').'Estimated Annual Savings (EUR)' | Should -Be 0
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
            function script:Get-TsAmount { param([string]$Tier, [string]$Category) [decimal](@($script:tsSummary | Where-Object { $_.Tier -eq $Tier -and $_.Category -eq $Category })[0].'Annual Amount (EUR)') }
            $script:tsStorage = [math]::Round([decimal]$script:tsP['SHAREPOINTSTORAGE'] * 12 * 1000, 2)
            $script:tsPlan = [math]::Round([decimal]$script:tsP['DYN365_CUSTOMER_INSIGHTS_BASE'] * 12 * 1, 2)
            $script:tsTenantLevel = $script:tsStorage + $script:tsPlan
            $script:tsUnassessed = 2 * $script:tsDynSales + $script:tsDynEss
            # The assessable cost of every account, the Dynamics licence's unassigned seats (3 x 91.00 x 12) and E3's three spare seats (8 bought less the 5 held) are the pool.
            $script:tsAssessable = 5 * $script:tsE3 + $script:tsPbi
            $script:tsPool = [math]::Round(3 * [decimal]$script:tsP['DYN365_ENTERPRISE_SALES'] * 12 + 3 * [decimal]$script:tsP['SPE_E3'] * 12, 2)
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
            $script:tsTotal | Should -Be 30081.12 -Because 'non-vacuity: the independent sum, from the price list'
            Get-TsAmount 'Overview' 'Total Annual M365 Spend' | Should -Be $script:tsTotal
        }

        It 'the Dynamics licence''s spare seats are in the pool; the tenant-level subscriptions are not (they are counted once, in the Spend rows)' {
            $pool = @($script:tsSummary | Where-Object { $_.Tier -eq 'Pool' -and $_.Category -notmatch 'TOTAL' } | ForEach-Object { $_.Category })
            $pool | Should -Contain 'Dynamics 365 for Sales Enterprise Edition (3/5 unassigned)'
            @($pool | Where-Object { $_ -like '*Extra File Storage*' -or $_ -like '*Customer Insights*' }).Count | Should -Be 0
            Get-TsAmount 'Pool' 'POOL WASTE TOTAL' | Should -Be $script:tsPool
            Get-TsAmount 'Spend' 'TENANT-LEVEL SUBSCRIPTIONS TOTAL' | Should -Be $script:tsTenantLevel
            Get-TsAmount 'Spend' 'Unassessed app licences (Dynamics 365): 3 account(s)' | Should -Be $script:tsUnassessed
        }

        It 'the headline is the user savings + the pool and nothing else: the Spend rows are not savings, and the reconciliation holds with them present' {
            $headline = Get-TsAmount 'Overview' 'Estimated Optimization Potential'
            $userSavings = [decimal]($script:tsRowArray | Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum
            $headline | Should -Be ($userSavings + $script:tsPool)
            $tier1 = Get-TsAmount 'Tier 1' 'TIER 1 SUBTOTAL'
            $tier2 = Get-TsAmount 'Tier 2' 'TIER 2 SUBTOTAL'
            $otherRow = @($script:tsSummary | Where-Object { $_.Category -like 'OTHER SAVINGS*' })
            $other = 0; if ($otherRow.Count -gt 0) { $other = [decimal]$otherRow[0].'Annual Amount (EUR)' }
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
            @(& $line ('^    Pool waste total\s+: ' + [regex]::Escape($e + $script:tsPool.ToString('N2', $en)) + '/yr')).Count | Should -Be 1
        }

        It 'the real AssessmentDoc parser reads the .txt back into the same subscriptions, total and Dynamics accounts' {
            $docSrc = Get-Content -LiteralPath (Join-Path $script:tsRoot 'M365-AssessmentDoc.ps1') -Raw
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
            $r.spendNotAssessed.total | Should -Be ($script:tsEuro + $script:tsTenantLevel.ToString('N2', [System.Globalization.CultureInfo]::GetCultureInfo('en-US')))
            $r.totalAnnualSpend | Should -Be ($script:tsEuro + $script:tsTotal.ToString('N2', [System.Globalization.CultureInfo]::GetCultureInfo('en-US')))
        }

        It 'the heatmap''s Total Annual Spend KPI on the page is the same bill, and its savings KPI is the headline' {
            $heatmap = Join-Path $script:tsRoot 'M365-Heatmap.ps1'
            & $heatmap -OutputFolder $script:tsFolder *> $null
            $html = Get-ChildItem $script:tsFolder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1
            $html | Should -Not -BeNullOrEmpty -Because 'the heatmap produced its page'
            $text = Get-Content -LiteralPath $html.FullName -Raw
            $m = [regex]::Match($text, '(?s)<div class="label">Total Annual Spend</div>\s*<div class="value">([^<]*)</div>')
            $m.Success | Should -BeTrue
            $m.Groups[1].Value | Should -Be ('&euro;' + [string]::Format('{0:N0}', $script:tsTotal) + '/yr')
            $s = [regex]::Match($text, '(?s)<div class="label">Potential Annual Savings</div>\s*<div class="value">([^<]*)</div>')
            $s.Success | Should -BeTrue
            $headline = [decimal](@($script:tsSummary | Where-Object { $_.Category -eq 'Estimated Optimization Potential' })[0].'Annual Amount (EUR)')
            $s.Groups[1].Value | Should -Be ('&euro;' + [string]::Format('{0:N0}', $headline) + '/yr')
        }
    }
}
