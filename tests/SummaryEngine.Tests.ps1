# SummaryEngine.Tests.ps1 -- Pester tests for SummaryEngine.psm1
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force

    # Initialize SKU data so Get-SkuMonthlyPrice / Resolve-SkuFriendlyName work
    $null = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."

    function New-MockUserRow {
        param(
            [string]$UPN = 'user@contoso.com',
            [string]$Category = 'No Findings',
            [decimal]$AnnualCost = 0,
            [decimal]$Savings = 0,
            [string]$Licenses = 'Microsoft 365 E3',
            [string]$Recommendation = '',
            [string]$SecurityCoverage = 'Basic',
            [string]$ComplianceCoverage = 'Basic',
            [string]$MailboxType = 'UserMailbox',
            [string]$UserType = 'Member',
            [string]$AdminRoles = '',
            [string]$LitigationHold = '',
            [string]$Department = '',
            [string]$MissingSources = '',
            [string]$Tags = '',
            [string]$Breakdown,
            # The two audit-log columns the Copilot buckets read (CSV columns 109-121 hold them; Build-UserRow writes them for a Copilot holder). Like
            # 'Savings Breakdown' they are added ONLY when the caller passes them, so every earlier fixture keeps the older-CSV shape (no such column)
            # and exercises the property-guarded read. [object] on purpose: an in-memory row holds an [int] or '', a row imported from the CSV holds text.
            [object]$CopilotDays,
            [object]$CopilotInteractions,
            # 'Assessment Tier' (CSV column 95, the winning card's Tier: '1', '2', '3' or '' for an account with no card).
            # Since the owner decision of 2026-11-08 the TIER 1 / TIER 2 SUBTOTALS read this cell, not the category, and a
            # money-bearing row without a valid tier is a validation failure. A fixture that does not pass -Tier gets the
            # tier its category conventionally carried before that decision (the old Tier 1 list -> '1', the compliance
            # categories -> '3', 'No Findings' / 'Unlicensed' -> '', everything else -> '2'), so the older fixtures keep
            # the subtotals they were written against. A test ABOUT the tier rule passes -Tier explicitly.
            [object]$Tier
        )
        if (-not $PSBoundParameters.ContainsKey('Tier')) {
            # 2026-11-09 (Fable polish on PR #401, agreed, extended by the code check of the display-rows PR): Shelfware,
            # Duplicate Coverage, Non-Human Account Review and Copilot Reclaim left this list -- 095, 070, 025 and 100 emit
            # Tier 2 in every arm, so a fixture without -Tier now gets the tier the real card writes. Shared Mailbox Candidate
            # stays: 030's and 040's whole-licence fork is Tier 1 (only the MDO-netted fork is Tier 2), and a fixture row
            # booking the whole cost is that fork.
            $Tier = if ($Category -in @('Dormant','Dormant Admin Review','Disabled Account','No Activity','Background Sync Only','Shared Mailbox','Shared Mailbox Candidate','Automation Account','Never Signed In','Exchange Shelfware','Guest Account Review','Teams Standalone Shelfware')) { '1' }
                    elseif ($Category -in @('Compliance Gap','Security Gap','Licensing Compliance Gap','Unlicensed CA Scope','Shared Mailbox Compliance')) { '3' }
                    elseif ($Category -in @('No Findings','Unlicensed')) { '' }
                    else { '2' }
        }
        $row = [PSCustomObject]@{
            'User Principal Name'            = $UPN
            'Assessment Category'            = $Category
            'Annual License Cost (EUR)'      = $AnnualCost
            'Estimated Annual Savings (EUR)' = $Savings
            'Assigned Licenses'              = $Licenses
            'Assessment'                     = $Recommendation
            'Security Coverage'              = $SecurityCoverage
            'Compliance Coverage'            = $ComplianceCoverage
            'Mailbox Type'                   = $MailboxType
            'User Type'                      = $UserType
            'Admin Roles'                    = $AdminRoles
            'Litigation Hold'                = $LitigationHold
            'Department'                     = $Department
            'Missing Data Sources'           = $MissingSources
            'All Tags'                       = $Tags
            'Assessment Tier'                = $Tier
        }
        # 'Savings Breakdown' is CSV column 98 (OutputWriter:154-160). It is added ONLY when
        # the caller asks for it, so every pre-BF-152 fixture keeps the trimmed-CSV shape and
        # exercises the back-compat fallback path -- the same property-guard the engine uses.
        if ($PSBoundParameters.ContainsKey('Breakdown')) {
            $row | Add-Member -NotePropertyName 'Savings Breakdown' -NotePropertyValue $Breakdown
        }
        if ($PSBoundParameters.ContainsKey('CopilotInteractions')) {
            $row | Add-Member -NotePropertyName 'Copilot Interactions' -NotePropertyValue $CopilotInteractions
        }
        if ($PSBoundParameters.ContainsKey('CopilotDays')) {
            $row | Add-Member -NotePropertyName 'Copilot Days Active' -NotePropertyValue $CopilotDays
        }
        $row
    }

    function New-MockSubscribedSku {
        param(
            [string]$SkuPartNumber = 'SPE_E3',
            [int]$Enabled = 100,
            [int]$Warning = 0,
            # Real subscribedSkus carries Suspended alongside Enabled/Warning. It was absent
            # here while nothing read it; the 300-cap row counts it, so the mock must have it.
            [int]$Suspended = 0,
            [int]$Consumed = 80,
            [string]$CapabilityStatus = 'Enabled',
            [string]$AppliesTo = 'User'
        )
        [PSCustomObject]@{
            SkuPartNumber    = $SkuPartNumber
            PrepaidUnits     = [PSCustomObject]@{ Enabled = $Enabled; Warning = $Warning; Suspended = $Suspended }
            ConsumedUnits    = $Consumed
            CapabilityStatus = $CapabilityStatus
            AppliesTo        = $AppliesTo
        }
    }

    # The inventory as the collector writes it for licences whose every seat is paid. The unassigned pool counts only the
    # seats the subscriptions show to be paid, so a fixture that expects pool money hands these over.
    function New-PaidInventory {
        param($Skus)
        $map = @{}
        foreach ($sku in @($Skus)) {
            $seats = [int]($sku.PrepaidUnits.Enabled + $sku.PrepaidUnits.Warning)
            $map[$sku.SkuPartNumber] = @{ Status = 'Enabled'; IsTrial = $false; TotalLicenses = $seats; TrialLicenses = 0; PaidLicenses = $seats; UnclassifiedSubscriptions = 0; ListComplete = $true }
        }
        @{ LkpSubscription = $map }
    }
}

# ════════════════════════════════════════════════════════════════
# Build-ExecutiveSummary
# ════════════════════════════════════════════════════════════════

Describe 'Build-ExecutiveSummary' {

    It 'Returns array of PSCustomObjects with expected columns' {
        $rows = @(
            (New-MockUserRow -UPN 'a@contoso.com' -AnnualCost 400 -Category 'No Findings')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $result | Should -Not -BeNullOrEmpty
        $first = $result[0]
        $first.PSObject.Properties.Name | Should -Contain 'Tier'
        $first.PSObject.Properties.Name | Should -Contain 'Category'
        $first.PSObject.Properties.Name | Should -Contain 'Users'
        $first.PSObject.Properties.Name | Should -Contain 'Annual Amount (EUR)'
        $first.PSObject.Properties.Name | Should -Contain 'Pct of Spend'
    }

    It 'Tier 1 subtotal includes all Tier 1 categories' {
        $rows = @(
            (New-MockUserRow -UPN 'dormant@c.com' -AnnualCost 400 -Savings 400 -Category 'Dormant')
            (New-MockUserRow -UPN 'disabled@c.com' -AnnualCost 300 -Savings 300 -Category 'Disabled Account')
            (New-MockUserRow -UPN 'noact@c.com' -AnnualCost 200 -Savings 200 -Category 'No Activity')
            (New-MockUserRow -UPN 'shared@c.com' -AnnualCost 400 -Savings 400 -Category 'Shared Mailbox')
            (New-MockUserRow -UPN 'never@c.com' -AnnualCost 400 -Savings 400 -Category 'Never Signed In')
            (New-MockUserRow -UPN 'addon@c.com' -AnnualCost 120 -Savings 120 -Category 'Shelfware')
            (New-MockUserRow -UPN 'dup@c.com' -AnnualCost 100 -Savings 100 -Category 'Duplicate Coverage')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $tier1Sub = $result | Where-Object { $_.Tier -eq 'Tier 1' -and $_.Category -eq 'TIER 1 SUBTOTAL' }
        $tier1Sub | Should -Not -BeNullOrEmpty
        # 400+300+200+400+400 = 1700; the Shelfware and Duplicate Coverage rows carry the tier their cards write (2) since
        # 2026-11-09, so their 120 + 100 is Tier 2 money.
        $tier1Sub.'Annual Amount (EUR)' | Should -Be 1700
        ($result | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -eq 'TIER 2 SUBTOTAL' }).'Annual Amount (EUR)' | Should -Be 220
    }

    It 'Guest Account Review savings are included in Tier 1 subtotal' {
        $rows = @(
            (New-MockUserRow -UPN 'guest@c.com' -AnnualCost 400 -Savings 400 -Category 'Guest Account Review' -UserType 'Guest')
            (New-MockUserRow -UPN 'dormant@c.com' -AnnualCost 300 -Savings 300 -Category 'Dormant')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $tier1Sub = $result | Where-Object { $_.Tier -eq 'Tier 1' -and $_.Category -eq 'TIER 1 SUBTOTAL' }
        $tier1Sub | Should -Not -BeNullOrEmpty
        # Guest Account Review (400) + Dormant (300) = 700
        $tier1Sub.'Annual Amount (EUR)' | Should -Be 700
    }

    It 'Unassigned license pool waste is calculated correctly' {
        $rows = @(
            (New-MockUserRow -UPN 'a@c.com' -AnnualCost 400 -Category 'No Findings')
        )
        $sku = New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 100 -Consumed 80
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory @($sku)) -SubscribedSkus @($sku)

        # SPE_E3 has 20 unassigned; price looked up via Get-SkuMonthlyPrice
        $price = Get-SkuMonthlyPrice 'SPE_E3'
        $expectedPoolWaste = [math]::Round($price * 12 * 20, 2)

        if ($price -gt 0) {
            $poolRow = $result | Where-Object { $_.Tier -eq 'Pool' -and $_.Category -match 'POOL WASTE TOTAL' }
            $poolRow | Should -Not -BeNullOrEmpty
            $poolRow.'Annual Amount (EUR)' | Should -Be $expectedPoolWaste
        }
    }

    It 'Total optimization potential = Tier 1 + Tier 2 + Pool waste' {
        $rows = @(
            (New-MockUserRow -UPN 'dormant@c.com' -AnnualCost 400 -Savings 400 -Category 'Dormant')
            (New-MockUserRow -UPN 'frontline@c.com' -AnnualCost 400 -Savings 200 -Category 'Frontline Right-Sizing')
        )
        $sku = New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 50 -Consumed 48
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory @($sku)) -SubscribedSkus @($sku)

        $price = Get-SkuMonthlyPrice 'SPE_E3'
        $poolWaste = [math]::Round($price * 12 * 2, 2)
        $expectedTotal = [math]::Round(400 + 200 + $poolWaste, 2)

        $optRow = $result | Where-Object { $_.Category -eq 'Estimated Optimization Potential' }
        $optRow | Should -Not -BeNullOrEmpty
        $optRow.'Annual Amount (EUR)' | Should -Be $expectedTotal
    }

    It 'BUSINESS 300-SEAT WARNING counts an EEA no-Teams Business variant (external-review money batch 2026-07-12)' {
        # This list was an independent literal mirror of the orchestrator's old inline
        # Business-family regex, which was widened via the new Get-TenantFamilyInfo (EEA
        # no-Teams Business variants) -- a stale mirror here would let this warning
        # silently disagree with the arbitrage-eligibility seat count for the same tenant.
        $rows = @((New-MockUserRow -UPN 'a@c.com' -AnnualCost 400 -Category 'No Findings'))
        # Provisioned basis: Enabled is what the cap counts. Consumed is deliberately LOWER
        # and deliberately IGNORED -- if the count ever slips back to assignment this reads
        # 260 instead of 360 and the test fails, which is the point.
        $sku1 = New-MockSubscribedSku -SkuPartNumber 'M365_BUSINESS_STANDARD' -Enabled 260 -Consumed 200
        $sku2 = New-MockSubscribedSku -SkuPartNumber 'Microsoft_365_Business_Standard_EEA_(no_Teams)' -Enabled 100 -Consumed 60
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory @($sku1, $sku2)) -SubscribedSkus @($sku1, $sku2)
        $warnRow = $result | Where-Object { $_.Category -match 'BUSINESS 300-SEAT WARNING' }
        $warnRow | Should -Not -BeNullOrEmpty
        $warnRow.Users | Should -Be 360
    }

    Context 'BUSINESS 300-SEAT WARNING -- EX-06 trio-only count + F6/F10 wording (spec-lane-E-bizcap 4.5)' {
        # EX-06 (BUGS/expert-answers-2026-08-29.md): the aggregate 300 cap names only the
        # Business Basic/Standard/Premium trio; Apps for Business sits outside it under its
        # own commerce-blocked cap. F6: the aggregate has a purchase-time enforcement gap,
        # so the warning is COMPLIANCE EXPOSURE wording -- never a purchases-will-fail claim.

        It 'Fires at trio >= 255 with the F6 compliance-exposure sentence and never a purchases-will-fail claim' {
            $rows = @((New-MockUserRow -UPN 'a@c.com' -AnnualCost 400 -Category 'No Findings'))
            # EXACTLY the boundary (CodeRabbit on #229): at 260 a mutation of the gate from
            # -ge 255 to -ge 260 still fires and this test still passes, so the number it
            # names is not the number it proves. 255 is the first value that must fire.
            # Enabled IS the boundary now. Consumed is far below it on purpose: a revert to
            # the assignment basis reads 10 and does not fire at all.
            $sku = New-MockSubscribedSku -SkuPartNumber 'M365_BUSINESS_STANDARD' -Enabled 255 -Consumed 10
            $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory @($sku)) -SubscribedSkus @($sku)
            $warnRow = $result | Where-Object { $_.Category -match 'BUSINESS 300-SEAT WARNING' }
            $warnRow | Should -Not -BeNullOrEmpty
            $warnRow.Users | Should -Be 255
            $warnRow.Category | Should -Match 'contractual across Business Basic/Standard/Premium combined'
            $warnRow.Category | Should -Match 'reserves the right to enforce'
            $warnRow.Category | Should -Match 'a further purchase may well succeed'
            # BASIS PIN, inverted by the 2026-08-31 licensing-expert confirmation: the cap is
            # on PROVISIONED seats ('provisioned for 250 seats ... eligible to provision only
            # 50 more'), so the label must say provisioned and must NOT say assigned. The old
            # pin asserted the opposite and was correct for the old arithmetic.
            $warnRow.Category | Should -Match '255/300 seats provisioned'
            $warnRow.Category | Should -Not -Match '/300 assigned'
            # F6 negative pin: the whole exec summary, not just this row.
            foreach ($r in $result) { $r.Category | Should -Not -Match 'purchases will fail' }
        }

        It 'Does NOT fire at trio = 250 even when Apps for Business pushes the old combined sum past 255 (the EX-06 test; kills mutant M1)' {
            # Pre-split behavior: 250 trio + 60 Apps = 310 -> warning fired. Apps seats do
            # not consume trio headroom (F10), so the trio-only 250 stays under the 255 bar.
            $rows = @((New-MockUserRow -UPN 'a@c.com' -AnnualCost 400 -Category 'No Findings'))
            # Trio PROVISIONED = 250, under the 255 bar. Apps provisioned = 100: if Apps ever
            # leaked into the trio count this reads 350 and fires, which is mutant M1.
            $trio = New-MockSubscribedSku -SkuPartNumber 'M365_BUSINESS_STANDARD' -Enabled 250 -Consumed 250
            $apps = New-MockSubscribedSku -SkuPartNumber 'O365_BUSINESS' -Enabled 100 -Consumed 60
            $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory @($trio, $apps)) -SubscribedSkus @($trio, $apps)
            $warnRow = $result | Where-Object { $_.Category -match 'BUSINESS 300-SEAT WARNING' }
            $warnRow | Should -BeNullOrEmpty
        }

        It 'Renders the trial clause only when a trial-flagged trio subscription exists, and quotes no seat figure (F10 + EX-22; kills mutant M4)' {
            $rows = @((New-MockUserRow -UPN 'a@c.com' -AnnualCost 400 -Category 'No Findings'))
            $trialSku = New-MockSubscribedSku -SkuPartNumber 'M365_BUSINESS_STANDARD' -Enabled 100 -Consumed 60
            $paidSku  = New-MockSubscribedSku -SkuPartNumber 'O365_BUSINESS_PREMIUM' -Enabled 300 -Consumed 200
            # Lifecycle-map entry shape = Add-SubscriptionToLifecycleMap's (SkuInventory.psm1).
            $inv = @{ LkpSubscription = @{ 'M365_BUSINESS_STANDARD' = @{ Status = 'Enabled'; IsTrial = $true; TotalLicenses = 100 } } }
            $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData $inv -SubscribedSkus @($trialSku, $paidSku)
            $warnRow = $result | Where-Object { $_.Category -match 'BUSINESS 300-SEAT WARNING' }
            $warnRow | Should -Not -BeNullOrEmpty
            $warnRow.Category | Should -Match 'At least one of these subscriptions is a trial; its seats lapse when the trial expires unless it is converted to a paid subscription'

            # Absence control: same seats, no trial flag anywhere -> no trial clause.
            $resultNoTrial = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory @($trialSku, $paidSku)) -SubscribedSkus @($trialSku, $paidSku)
            $warnRowNoTrial = $resultNoTrial | Where-Object { $_.Category -match 'BUSINESS 300-SEAT WARNING' }
            $warnRowNoTrial | Should -Not -BeNullOrEmpty
            $warnRowNoTrial.Category | Should -Not -Match 'is a trial'
        }

        It 'Quotes no trial-seat count on a mixed paid+trial SKU -- the shape the lifecycle map cannot count (EX-22)' {
            # THE REGRESSION THIS PINS: IsTrial is sticky per SKU (SkuInventory.psm1:44 ORs
            # it across every subscription of a partnumber) and subscribedSkus returns one
            # aggregate row per SKU, so 200 paid + 60 trial Business Standard seats arrive
            # as ONE flag on ONE ConsumedUnits=260 row. The earlier draft added that 260 and
            # told the customer 260 seats would lapse when only 60 do. No figure may be
            # derived from ConsumedUnits here -- the flag supports a fact, not a count.
            $rows = @((New-MockUserRow -UPN 'a@c.com' -AnnualCost 400 -Category 'No Findings'))
            $mixed = New-MockSubscribedSku -SkuPartNumber 'M365_BUSINESS_STANDARD' -Enabled 300 -Consumed 260
            $inv = @{ LkpSubscription = @{ 'M365_BUSINESS_STANDARD' = @{ Status = 'Enabled'; IsTrial = $true; TotalLicenses = 300 } } }
            $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData $inv -SubscribedSkus @($mixed)
            $warnRow = $result | Where-Object { $_.Category -match 'BUSINESS 300-SEAT WARNING' }
            $warnRow | Should -Not -BeNullOrEmpty
            $warnRow.Category | Should -Match 'At least one of these subscriptions is a trial'
            # No trial-seat quantity, in any spelling. '260/300 assigned' is the cap
            # headline and is unaffected -- these pin the TRIAL clause only.
            $warnRow.Category | Should -Not -Match '\d+\s+seats?\s+(is|are)\s+trial'
            $warnRow.Category | Should -Not -Match 'trial-covered'
            $warnRow.Category | Should -Not -Match 'Of these,'
        }

        It 'Names Apps-for-Business seats as outside the trio cap in one neutral clause, never a separate warning row' {
            $rows = @((New-MockUserRow -UPN 'a@c.com' -AnnualCost 400 -Category 'No Findings'))
            # Trio PROVISIONED = 260 (the figure asserted below). Apps provisioned = 100:
            # if Apps leaked into the trio count the Users cell reads 360.
            $trio = New-MockSubscribedSku -SkuPartNumber 'M365_BUSINESS_STANDARD' -Enabled 260 -Consumed 260
            # The Apps CLAUSE still quotes assigned seats -- Apps has its own separate cap
            # and its basis was not in scope for this change (filed).
            $apps = New-MockSubscribedSku -SkuPartNumber 'O365_BUSINESS' -Enabled 100 -Consumed 40
            $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory @($trio, $apps)) -SubscribedSkus @($trio, $apps)
            $warnRows = @($result | Where-Object { $_.Category -match 'BUSINESS 300-SEAT WARNING' })
            $warnRows.Count | Should -Be 1 -Because 'the Apps-for-Business per-SKU cap is commerce-blocked -- an unfireable separate check is banned dead code (F10)'
            $warnRows[0].Users | Should -Be 260 -Because 'Apps seats must not inflate the trio Users figure'
            $warnRows[0].Category | Should -Match '40 Microsoft 365 Apps for Business seats sit outside this cap under a separate 300-seat limit'
            # The filter above matches only the trio headline, so a NEW separate Apps cap row
            # would leave that count at 1 and slip through (CodeRabbit on #229). Count cap
            # WARNING rows across the whole result instead.
            # Case-INSENSITIVE by design. An earlier version of this pin matched '300-SEAT'
            # with no 'WARNING', which DID collide with the trio row's own prose ("a separate
            # 300-seat limit") and failed against correct output. The fix for that was adding
            # WARNING to the pattern -- at which point case-sensitivity became not just
            # unnecessary but harmful, because a future row titled "Apps for Business 300-seat
            # warning" would evade -cmatch and leave this count at 1 (CodeRabbit on #229,
            # correcting a rationale that had outlived the problem it described).
            @($result | Where-Object { $_.Category -match '300-seat warning' }).Count |
                Should -Be 1 -Because 'exactly one cap warning row may exist, in any casing'
            # And say the thing directly: no warning row may be ABOUT Apps for Business.
            @($result | Where-Object {
                $_.Category -match 'warning' -and $_.Category -match 'Apps for Business' -and
                $_.Category -notmatch '^BUSINESS 300-SEAT WARNING'
            }).Count | Should -Be 0 -Because 'the Apps clause rides the trio row; it never gets a warning row of its own'
        }
    }

    It 'Arbitrage views count distinct tags, not the shared License Arbitrage category (audit #9); the category row carries the whole (2026-11-09)' {
        # 190-Arbitrage emits E1_TO_BASIC / E3_TO_E1 / APPS_ARBITRAGE but all inherit
        # Category='License Arbitrage'. The E1->Basic and Apps->Business VIEWS (Tier 'Tier 2 view'
        # since the owner decision of 2026-11-09) must count their OWN tag, not the whole category;
        # the one 'License Arbitrage' partition row under Tier 2 carries both accounts and both figures.
        $rows = @(
            (New-MockUserRow -UPN 'e1@c.com'   -AnnualCost 300 -Savings 50 -Category 'License Arbitrage' -Tags 'E1_TO_BASIC')
            (New-MockUserRow -UPN 'apps@c.com' -AnnualCost 200 -Savings 40 -Category 'License Arbitrage' -Tags 'APPS_ARBITRAGE')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $e1Row   = $result | Where-Object { $_.Tier -eq 'Tier 2 view' -and $_.Category -match 'O365 E1 to Business Basic' }
        $appsRow = $result | Where-Object { $_.Tier -eq 'Tier 2 view' -and $_.Category -match 'Apps Enterprise to Apps Business' }
        $e1Row.Users   | Should -Be 1 -Because 'only the E1_TO_BASIC user belongs on this row'
        $appsRow.Users | Should -Be 1 -Because 'only the APPS_ARBITRAGE user belongs on this row'
        # Savings must also isolate per tag (not sum the whole 'License Arbitrage' category).
        $e1Row.'Annual Amount (EUR)'   | Should -Be 50 -Because 'only E1_TO_BASIC savings belong here, not APPS_ARBITRAGE'
        $appsRow.'Annual Amount (EUR)' | Should -Be 40 -Because 'only APPS_ARBITRAGE savings belong here'
        $catRow = @($result | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'License Arbitrage (*' })
        $catRow.Count | Should -Be 1 -Because 'one partition row for the category, under Tier 2'
        $catRow[0].Users | Should -Be 2
        (ConvertTo-StableDecimal $catRow[0].'Annual Amount (EUR)') | Should -Be ([decimal]90) -Because 'the category row books both accounts whole; the views are the per-tag detail'
    }

    It 'Stale Sign-In exec row is count-only -- STALE_SIGNIN is unconditionally Savings=0, so any euro there is another finding''s money (run-review item B, PR #100 Watchlist precedent)' {
        # One user whose PRIMARY category is 'Stale Sign-In' but who carries 116.52 of
        # savings from a co-fired SECONDARY finding. The Stale Sign-In exec row must show
        # the user count but NO euros -- STALE_SIGNIN itself never books savings.
        $rows = @(
            (New-MockUserRow -UPN 'stale@c.com' -AnnualCost 300 -Savings 116.52 -Category 'Stale Sign-In' -Tags 'STALE_SIGNIN;FORWARDING_MAILBOX')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $stale = $result | Where-Object { $_.Category -match '^Stale Sign-In' }
        $stale.Users | Should -Be 1
        $stale.'Annual Amount (EUR)' | Should -BeIn @('', $null) -Because 'STALE_SIGNIN is Savings=0; any euro here belongs to another finding'
    }

    It 'Audio Conferencing exec row names its E5-bundled scope so standalone add-on findings are not sought here (run-review item C)' {
        # 250-AudioConfShelfware emits AUDIO_CONF_SHELFWARE ONLY for E5-BUNDLED Audio
        # Conferencing; the standalone MCOMEETADV add-on is 095's INACTIVE_ADDON territory
        # (PR #111). The old bare label 'Inactive Audio Conferencing (0 calls/meetings)' read
        # as covering every MCOMEETADV seat; the new label scopes it to the E5-bundled slice.
        $rows = @(
            (New-MockUserRow -UPN 'ac@c.com' -AnnualCost 546 -Savings 30 -Category 'Inactive Audio Conferencing' -Tags 'AUDIO_CONF_SHELFWARE')
        )
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        @($summary | Where-Object { $_.Category -eq 'Inactive Audio Conferencing (E5-bundled; standalone add-ons under Unused Premium Add-Ons)' }).Count | Should -Be 1
        @($summary | Where-Object { $_.Category -eq 'Inactive Audio Conferencing (0 calls/meetings)' }).Count | Should -Be 0
    }

    It 'Handles empty UserRows gracefully' {
        $rows = @(
            (New-MockUserRow -UPN 'only@c.com' -AnnualCost 0 -Category 'No Findings' -Licenses '[UNLICENSED]')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $result | Should -Not -BeNullOrEmpty
        # Overview row should exist with zero spend
        $spendRow = $result | Where-Object { $_.Category -eq 'Total Annual M365 Spend' }
        $spendRow | Should -Not -BeNullOrEmpty
        $spendRow.'Annual Amount (EUR)' | Should -Be 0
    }

    # -- Sprint 1: tag-based counting (counts come from 'All Tags', not primary category) --

    It 'Counts a finding demoted to secondary via the All Tags column' {
        # User whose PRIMARY category is Compliance Gap but who ALSO carries EXO_KIOSK.
        # The old $catCount "Exchange Kiosk Candidate" returned 0; tag-based counting finds it.
        $rows = @(
            (New-MockUserRow -UPN 'kiosk@c.com' -AnnualCost 96 -Savings 0 -Category 'Compliance Gap' -Tags 'CA_MDO_COMBINED; EXO_KIOSK')
            (New-MockUserRow -UPN 'kiosk2@c.com' -AnnualCost 96 -Savings 0 -Category 'Compliance Gap' -Tags 'EXO_KIOSK')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $kioskRow = $result | Where-Object { $_.Category -match 'Web-Only Mailbox' }
        $kioskRow.Users | Should -Be 2
    }

    It 'Multi-tag rows count distinct users without double-counting' {
        # One user carries two of the unlicensed-data tags -> counted once.
        $rows = @(
            (New-MockUserRow -UPN 'orphan@c.com' -AnnualCost 0 -Category 'Compliance Gap' -Tags 'UNLICENSED_DATA; UNLICENSED_OD_DATA')
            (New-MockUserRow -UPN 'orphan2@c.com' -AnnualCost 0 -Category 'Dormant' -Tags 'INACTIVE_MAILBOX_FREE')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $udRow = $result | Where-Object { $_.Category -match 'Unlicensed Data Risk' }
        $udRow.Users | Should -Be 2
    }

    It 'Emits a Never Activated row counted from the NEVER_ACTIVATED tag' {
        $rows = @(
            (New-MockUserRow -UPN 'na1@c.com' -AnnualCost 400 -Savings 400 -Category 'Never Activated' -Tags 'NEVER_ACTIVATED')
            (New-MockUserRow -UPN 'na2@c.com' -AnnualCost 400 -Savings 400 -Category 'Compliance Gap' -Tags 'CA_MDO_COMBINED; NEVER_ACTIVATED')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $naRow = $result | Where-Object { $_.Category -match 'Never Activated' }
        $naRow | Should -Not -BeNullOrEmpty
        $naRow.Users | Should -Be 2
    }

    It 'Excludes free/zero-price SKUs from the Tier 1 Unassigned list' {
        $skus = @(
            (New-MockSubscribedSku -SkuPartNumber 'STREAM' -Enabled 1000000 -Consumed 0)   # free, price 0
            (New-MockSubscribedSku -SkuPartNumber 'SPB' -Enabled 280 -Consumed 260)          # paid Business Premium
        )
        $rows = @( (New-MockUserRow -UPN 'a@c.com' -AnnualCost 400 -Category 'No Findings') )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus
        $unassigned = $result | Where-Object { $_.Category -match '^Unassigned Licenses:' }
        ($unassigned | Where-Object { $_.Category -match 'STREAM|Stream' }) | Should -BeNullOrEmpty
        ($unassigned | Where-Object { $_.Category -match 'Business Premium|SPB' }) | Should -Not -BeNullOrEmpty
    }

    # -- Batch 3 FIX 3: E3_TO_BP itemized Tier 2 row --
    It 'Emits an itemized Tier 2 view for E3_TO_BP (M365 E3 to Business Premium), matching the E1_TO_BASIC/E3_TO_E1 pattern' {
        $rows = @(
            (New-MockUserRow -UPN 'e3bp@c.com' -AnnualCost 300 -Savings 90 -Category 'License Arbitrage' -Tags 'E3_TO_BP')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $e3bpRow = $result | Where-Object { $_.Category -eq 'M365 E3 to Business Premium (<300 seats, cheaper)' }
        $e3bpRow | Should -Not -BeNullOrEmpty
        # The four per-tag arbitrage rows are DETAIL VIEWS after the Tier 2 subtotal since 2026-11-09 (owner decision):
        # non-additive, under Tier 'Tier 2 view'; the category's money is the 'License Arbitrage' partition row.
        $e3bpRow.Tier  | Should -Be 'Tier 2 view'
        $e3bpRow.Users | Should -Be 1
        $e3bpRow.'Annual Amount (EUR)' | Should -Be 90
    }

    It 'Counts FRONTLINE_DOWNGRADE users under the Frontline Downgrade exec row (tag-based)' {
        $rows = @(
            (New-MockUserRow -UPN 'fd1@c.com' -AnnualCost 105 -Savings 60 -Category 'Frontline Downgrade' -Tags 'FRONTLINE_DOWNGRADE')
            (New-MockUserRow -UPN 'fd2@c.com' -AnnualCost 76  -Savings 32 -Category 'Frontline Downgrade' -Tags 'FRONTLINE_DOWNGRADE')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $row = $result | Where-Object { $_.Category -eq 'E1/Business Basic to Frontline F1/F3 (web/mobile only)' }
        $row | Should -Not -BeNullOrEmpty
        [int]$row.Users | Should -Be 2
    }

    It 'E3_TO_BP itemized savings do not double-count into the Tier 2 subtotal' {
        # The user's savings were already included in TIER 2 SUBTOTAL before this fix
        # (E3_TO_BP's Category isn't in the tier1/Tier-2-exclusion lists) -- itemizing it
        # as its own visible row must not change that subtotal.
        $rows = @(
            (New-MockUserRow -UPN 'e3bp@c.com' -AnnualCost 300 -Savings 90 -Category 'License Arbitrage' -Tags 'E3_TO_BP')
            (New-MockUserRow -UPN 'other@c.com' -AnnualCost 300 -Savings 50 -Category 'Frontline Right-Sizing')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $tier2Sub = $result | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -eq 'TIER 2 SUBTOTAL' }
        $tier2Sub | Should -Not -BeNullOrEmpty
        # 90 (E3_TO_BP) + 50 (Frontline) = 140 -- both rows counted exactly once each.
        $tier2Sub.'Annual Amount (EUR)' | Should -Be 140
    }
}

# ════════════════════════════════════════════════════════════════
# Export-OptimizationSummaryText
# ════════════════════════════════════════════════════════════════

Describe 'Export-OptimizationSummaryText' {

    BeforeAll {
        # Build minimal mock data used across multiple tests
        $script:mockUserRows = @(
            (New-MockUserRow -UPN 'dormant@c.com' -AnnualCost 400 -Savings 400 -Category 'Dormant' -Recommendation 'DORMANT (no sign-in >30d)')
            (New-MockUserRow -UPN 'frontline@c.com' -AnnualCost 400 -Savings 200 -Category 'Frontline Right-Sizing' -Recommendation 'FRONTLINE CANDIDATE | web-only')
            (New-MockUserRow -UPN 'guest@c.com' -AnnualCost 200 -Savings 200 -Category 'Guest Account Review' -UserType 'Guest' -Recommendation 'GUEST ACCOUNT waste')
            (New-MockUserRow -UPN 'clean@c.com' -AnnualCost 400 -Category 'No Findings')
        )
        $script:mockSummaryRows = Build-ExecutiveSummary -UserRows $script:mockUserRows -SkuInventoryData @{}
    }

    It 'audit narrative for <case> with <count> remaining issues' -ForEach @(
        @{ case='recovery'; count=0; state='Recovered'; planned=39; done=39 }
        @{ case='one issue'; count=1; state='Recovered'; planned=39; done=39 }
        @{ case='several'; count=3; state='Recovered'; planned=3; done=3 }
        @{ case='partial'; count=3; state='Partial'; planned=39; done=18 }
        @{ case='no full slice'; count=1; state='Partial'; planned=3; done=0 }
        @{ case='late fault'; count=1; state='Fault'; planned=39; done=39 }
        @{ case='verified quiet'; count=0; state='Complete'; planned=39; done=39 }
        @{ case='unverified'; count=1; state='Unverified'; planned=39; done=39 }
        @{ case='skipped'; count=0; state='NotRequested'; planned=0; done=0 }
        @{ case='refused'; count=1; state='Unavailable'; planned=0; done=0 }
        @{ case='no data'; count=3; state='Failed'; planned=39; done=0 }
    ) {
        $issues = [Collections.Generic.List[string]]::new()
        for ($i=0; $i -lt $count; $i++) { $issues.Add("Independent cause $i") }
        $outcome = @{ State=$state; Planned=$planned; Drained=$done; CompleteFamilies=3; RecoveredSubmission=$state -eq 'Recovered' }
        $opts = @{ UserRows=$script:mockUserRows; SummaryRows=$script:mockSummaryRows; OutputFolder=$TestDrive; SkippedWarnings=$issues }
        $path = Export-OptimizationSummaryText @opts -AuditLogOutcome $outcome
        $text = Get-Content $path -Raw
        $text | Should -Not -Match 'ensure the required Graph API permissions|throttled|Recorded activity is available|of \d+ searches completed'
        [regex]::Matches($text,'(?m)^  \[WARN\]').Count | Should -Be $count
        if ($count) { $text | Should -Match "DATA COLLECTION WARNINGS \($count issue" }
        else { $text | Should -Not -Match 'DATA COLLECTION WARNINGS' }
        $line = switch ($state) {
            'Recovered' { "All $planned audit-log searches completed across three activity families after an initial submission delay." }
            'Partial' { "$done of $planned audit-log searches were read completely. Any recorded activity is kept, but missing activity cannot establish that a service was unused." }
        }
        if ($line) {
            [regex]::Matches($text,[regex]::Escape($line)).Count | Should -Be 1
            $text | Should -Match ([regex]::Escape($line) + '\s+={10,}\s+ASSESSMENT DISTRIBUTION:')
            $line | Should -Not -Match ':\s*\d+$'
        } else {
            $text | Should -Not -Match 'initial submission delay|of \d+ audit-log searches were read completely'
        }
    }

    It 'Output file is created at expected path' {
        $outPath = Export-OptimizationSummaryText `
            -UserRows $script:mockUserRows `
            -SummaryRows $script:mockSummaryRows `
            -OutputFolder $TestDrive `
            -Timestamp 'TEST001'
        $outPath | Should -Not -BeNullOrEmpty
        Test-Path $outPath | Should -BeTrue
        $outPath | Should -BeLike "*M365_OptimizationSummary_TEST001.txt"
    }

    It 'Contains all required sections' {
        $outPath = Export-OptimizationSummaryText `
            -UserRows $script:mockUserRows `
            -SummaryRows $script:mockSummaryRows `
            -OutputFolder $TestDrive `
            -Timestamp 'TEST002'
        $content = Get-Content $outPath -Raw

        $content | Should -Match 'EXECUTIVE FINANCIAL SUMMARY'
        $content | Should -Match 'QUICK WINS'
        $content | Should -Match 'ACCOUNT & ROLE FLAGS'
        $content | Should -Match 'ACTIVITY-BASED FLAGS'
        $content | Should -Match 'RIGHT-SIZING OPPORTUNITIES'
        $content | Should -Match 'PRODUCT-SPECIFIC FLAGS'
        $content | Should -Match 'COPILOT RECLAIM PIPELINE'
        $content | Should -Match 'LICENSING COMPLIANCE'
        $content | Should -Match 'ASSESSMENT DISTRIBUTION'
        $content | Should -Match 'FILES:'
        $content | Should -Match 'PRICING DISCLAIMER'
        $content | Should -Match 'NOTES:'
    }

    It 'Contains MANUAL AUDIT CHECKLIST when LOA_RulePack_M365.json exists' {
        $rulePackDir = Join-Path $TestDrive 'subdir'
        New-Item -Path $rulePackDir -ItemType Directory -Force | Out-Null
        New-Item -Path (Join-Path $TestDrive 'data') -ItemType Directory -Force | Out-Null
        $rulePackPath = Join-Path $TestDrive 'data\LOA_RulePack_M365.json'
        $rulePackContent = @{
            docs = @(
                @{ id = 'DOC001'; title = 'Test Doc'; url = 'https://example.com' }
            )
            rules = @(
                @{
                    id = 'R001'
                    title = 'Test Manual Rule'
                    category = 'Security'
                    confidence = @{ base = 'High' }
                    manualCheck = @('Step 1: Check portal', 'Step 2: Verify config')
                    references = @('DOC001')
                }
            )
        } | ConvertTo-Json -Depth 5
        $rulePackContent | Out-File -FilePath $rulePackPath -Encoding utf8NoBOM

        $outPath = Export-OptimizationSummaryText `
            -UserRows $script:mockUserRows `
            -SummaryRows $script:mockSummaryRows `
            -OutputFolder $rulePackDir `
            -Timestamp 'TEST003'
        $content = Get-Content $outPath -Raw

        $content | Should -Match 'MANUAL AUDIT CHECKLIST'
        $content | Should -Match 'Test Manual Rule'
        $content | Should -Match 'Step 1: Check portal'
    }

    It 'Tier 1 and Tier 2 subtotals appear in output' {
        $outPath = Export-OptimizationSummaryText `
            -UserRows $script:mockUserRows `
            -SummaryRows $script:mockSummaryRows `
            -OutputFolder $TestDrive `
            -Timestamp 'TEST004'
        $content = Get-Content $outPath -Raw

        $content | Should -Match 'Tier 1 Subtotal'
        $content | Should -Match 'Tier 2 Subtotal'
    }

    It 'uses the overview spend once as the subtotal percentage denominator when it already includes pool waste' {
        $rows = @(
            (New-MockUserRow -UPN 'dormant@c.com' -AnnualCost 500 -Savings 100 -Category 'Dormant'),
            (New-MockUserRow -UPN 'frontline@c.com' -AnnualCost 500 -Savings 200 -Category 'Frontline Right-Sizing')
        )
        $sku = New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 2 -Consumed 1
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory @($sku)) -SubscribedSkus @($sku)
        $overview = $summary | Where-Object Category -eq 'Total Annual M365 Spend'
        $overview.'Annual Amount (EUR)' | Should -Be (1476.04d)

        $path = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary `
            -SkuInventoryData (New-PaidInventory @($sku)) -SubscribedSkus @($sku) -OutputFolder $TestDrive -Timestamp 'POOLDENOM1'
        $content = Get-Content $path -Raw

        $content | Should -Match 'Tier 1 Subtotal\s+:.*100[.,]00/yr\s+\(6[.,]8%\)'
        $content | Should -Match 'Tier 2 Subtotal\s+:.*200[.,]00/yr\s+\(13[.,]5%\)'
        $content | Should -Match 'Pool waste total\s+:.*476[.,]04/yr\s+\(32[.,]3%\)'
        $content | Should -Match 'Total annual spend\s+:.*1[.,]476[.,]04'
    }

    It 'keeps subtotal and pool percentages zero-safe when overview spend is zero or null' -TestCases @(
        @{ Stamp='POOLDENOMZERO'; Spend=[decimal]0 },
        @{ Stamp='POOLDENOMNULL'; Spend=$null }
    ) {
        param($Stamp, $Spend)
        $rows = @(
            (New-MockUserRow -UPN 'dormant@c.com' -AnnualCost 500 -Savings 100 -Category 'Dormant'),
            (New-MockUserRow -UPN 'frontline@c.com' -AnnualCost 500 -Savings 200 -Category 'Frontline Right-Sizing')
        )
        $sku = New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 2 -Consumed 1
        $summary = @(
            [pscustomobject]@{ Tier='Overview'; Category='Total Annual M365 Spend'; Users=1; 'Annual Amount (EUR)'=$Spend; 'Pct of Spend'='100.0%' },
            [pscustomobject]@{ Tier='Overview'; Category='Estimated Optimization Potential'; Users=1; 'Annual Amount (EUR)'=576.04d; 'Pct of Spend'='39.0%' }
        )

        $path = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary `
            -SkuInventoryData (New-PaidInventory @($sku)) -SubscribedSkus @($sku) -OutputFolder $TestDrive -Timestamp $Stamp
        $content = Get-Content $path -Raw

        $content | Should -Match 'Tier 1 Subtotal\s+:.*100[.,]00/yr\s+\(0%\)'
        $content | Should -Match 'Tier 2 Subtotal\s+:.*200[.,]00/yr\s+\(0%\)'
        $content | Should -Match 'Pool waste total\s+:.*476[.,]04/yr\s+\(0%\)'
    }

    It 'Handles empty UserRows (no crash, produces header + zeros)' {
        $emptyRows = @(
            (New-MockUserRow -UPN 'only@c.com' -AnnualCost 0 -Category 'No Findings' -Licenses '[UNLICENSED]')
        )
        $emptySummary = Build-ExecutiveSummary -UserRows $emptyRows -SkuInventoryData @{}

        $outPath = Export-OptimizationSummaryText `
            -UserRows $emptyRows `
            -SummaryRows $emptySummary `
            -OutputFolder $TestDrive `
            -Timestamp 'TEST005'
        $outPath | Should -Not -BeNullOrEmpty
        Test-Path $outPath | Should -BeTrue

        $content = Get-Content $outPath -Raw
        $content | Should -Match 'M365 LICENSE ASSESSMENT SUMMARY'
        $content | Should -Match 'EXECUTIVE FINANCIAL SUMMARY'
        # Spend should be zero
        $content | Should -Match '0[,.]00'
    }

    It 'EUR formatting produces Euro sign and two-decimal numbers' {
        $outPath = Export-OptimizationSummaryText `
            -UserRows $script:mockUserRows `
            -SummaryRows $script:mockSummaryRows `
            -OutputFolder $TestDrive `
            -Timestamp 'TEST006'
        # Read with explicit UTF-8 encoding to preserve Euro sign
        $content = [System.IO.File]::ReadAllText($outPath, [System.Text.Encoding]::UTF8)

        # Verify the Euro sign (U+20AC) appears
        $content | Should -Match '\u20AC'
        # At least one formatted number like "400.00" or "400,00" should appear
        $content | Should -Match '\d+[.,]\d{2}'
    }

    # -- Batch 3 FIX 2: Frontline candidates cost derives from the FRONTLINE tag --
    It 'Frontline candidates cost is nonzero and matches the FRONTLINE-tagged user''s annual cost' {
        # Regression: the old prose regex '(^|\| )FRONTLINE CANDIDATE' never matches the
        # advisory-tone rec text, so this line always showed EUR0.00.
        $flRows = @(
            (New-MockUserRow -UPN 'fl@c.com' -AnnualCost 456.78 -Savings 200 `
                -Category 'Frontline Right-Sizing' -Tags 'FRONTLINE' `
                -Recommendation 'Web/mobile-only usage on a premium suite -- consider F3.')
        )
        $flSummary = Build-ExecutiveSummary -UserRows $flRows -SkuInventoryData @{}
        $outPath = Export-OptimizationSummaryText `
            -UserRows $flRows -SummaryRows $flSummary `
            -OutputFolder $TestDrive -Timestamp 'TEST008'
        $content = Get-Content $outPath -Raw
        $content | Should -Match 'Frontline candidates'
        # Two distinct "Frontline candidates" lines exist in the report: the "Right-sizing
        # potential" section's EUR-amount line (this fix) and a separate count-only line
        # under RIGHT-SIZING OPPORTUNITIES ("Frontline candidates (E3/E5) : N <- ..."). Match
        # the EUR-amount line specifically via its distinguishing "users)" suffix.
        $flCostLine = ($content -split "`r?`n") | Where-Object { $_ -match 'Frontline candidates\s*:.*users\)' }
        $flCostLine | Should -Not -BeNullOrEmpty
        $flCostLine | Should -Not -Match 'EUR0[.,]00'
        $flCostLine | Should -Match '456[.,]78'
    }

    It 'FRONTLINE_RESCUE-only users are excluded from the Frontline candidates cost figure' {
        # Population must match $frontlineCandidate's count (FRONTLINE tag only, not
        # FRONTLINE_RESCUE) -- otherwise the count and cost figures disagree.
        $rescueRows = @(
            (New-MockUserRow -UPN 'rescue@c.com' -AnnualCost 999.00 -Savings 0 `
                -Category 'Frontline Right-Sizing' -Tags 'FRONTLINE_RESCUE' `
                -Recommendation 'Archive mailbox detected -- rescue path applies.')
        )
        $rescueSummary = Build-ExecutiveSummary -UserRows $rescueRows -SkuInventoryData @{}
        $outPath = Export-OptimizationSummaryText `
            -UserRows $rescueRows -SummaryRows $rescueSummary `
            -OutputFolder $TestDrive -Timestamp 'TEST009'
        $content = Get-Content $outPath -Raw
        $flCostLine = ($content -split "`r?`n") | Where-Object { $_ -match 'Frontline candidates\s*:.*users\)' }
        $flCostLine | Should -Not -BeNullOrEmpty
        $flCostLine | Should -Not -Match '999[.,]00'
        # 0 FRONTLINE-tagged users -> "(0 users)", cost figure reads 0.00 regardless of
        # which currency glyph the console encoding renders it with.
        $flCostLine | Should -Match '\(0 users\)'
        $flCostLine | Should -Match '0[.,]00'
    }

    It 'Forwarding mailbox count derives from the FORWARDING_MAILBOX tag' {
        # Counts now come from the structured 'All Tags' column, not advisory rec prose.
        # Three forwarding mailboxes -> one review line showing 3: one that books, one held with nothing booked, and one whose
        # saving and category are another card's (audit finding 29). A row lists a tag once however often it is written.
        $fwdRows = @(
            (New-MockUserRow -UPN 'fwd@c.com' -AnnualCost 200 -Savings 200 `
                -Category 'Forwarding Mailbox' -Tags 'FORWARDING_MAILBOX' `
                -Recommendation 'Mailbox auto-forwards all mail with no interactive sign-in')
            (New-MockUserRow -UPN 'fwd2@c.com' -AnnualCost 200 -Savings 0 `
                -Category 'Forwarding Mailbox' -Tags 'FORWARDING_MAILBOX' `
                -Recommendation 'Mailbox forwards all mail with low exchange activity')
            (New-MockUserRow -UPN 'fwd3@c.com' -AnnualCost 200 -Savings 38.88 `
                -Category 'Inactive Teams Entitlement' -Tags 'TEAMS_UNBUNDLING; FORWARDING_MAILBOX; FORWARDING_MAILBOX' `
                -Recommendation 'Swap to the edition without Teams')
        )
        $fwdSummary = Build-ExecutiveSummary -UserRows $fwdRows -SkuInventoryData @{}

        $outPath = Export-OptimizationSummaryText `
            -UserRows $fwdRows `
            -SummaryRows $fwdSummary `
            -OutputFolder $TestDrive `
            -Timestamp 'TEST007'
        $content = Get-Content $outPath -Raw

        $content | Should -Match 'Mailbox forwarding review\s*:\s*3'
        $content | Should -Not -Match 'Forwarding mailbox waste|exist only to relay mail'
        @($fwdSummary | Where-Object { $_.Category -eq 'Mailbox Forwarding Review' }).Count | Should -Be 1
        @($fwdSummary | Where-Object { $_.Category -eq 'Mailbox Forwarding Review' })[0].Users | Should -Be 3
        ($fwdSummary | Out-String -Width 400) | Should -Not -Match 'replace with Mail Contact'
    }
}

# ════════════════════════════════════════════════════════════════
# Export-DeltaReport (Batch 3 FIX 1: locale-robust money parsing)
# ════════════════════════════════════════════════════════════════

Describe 'Export-DeltaReport money-cell parsing (culture-invariant, audit crit-gap style)' {
    function script:New-DeltaCsv {
        param([string]$Path, [string]$CostCellString)
        # Written via Export-Csv (not raw string concatenation) so a comma-decimal cost
        # cell like '1234,56' or '1.234,56' is correctly quoted -- an unquoted raw CSV
        # line would let Import-Csv split the embedded comma into an extra column and
        # corrupt every column after it, which is a fixture bug, not a source bug.
        [PSCustomObject]@{
            'User Principal Name'       = 'user@contoso.com'
            'Display Name'              = 'Test User'
            'Assigned Licenses'         = 'Microsoft 365 E3'
            'Annual License Cost (EUR)' = $CostCellString
            'Assessment Category'       = 'No Findings'
            'Dormant Account'           = 'False'
            'Exchange Intensity'        = 'Low'
            'Teams Intensity'           = 'Low'
            'OneDrive Intensity'        = 'Low'
            'SharePoint Intensity'      = 'Low'
        } | Export-Csv -Path $Path -NoTypeInformation -Encoding utf8NoBOM
    }

    # Test-side helper: parse a CSV-emitted decimal cell for ASSERTION purposes only. The
    # value under test (Export-DeltaReport's own $deltaParseDecimal) is culture-invariant
    # by design -- but Export-Csv/Import-Csv themselves render/read [decimal] typed values
    # using the CURRENT thread culture (this host runs en-BE, comma-decimal), so a plain
    # [decimal] cast here would misparse regardless of whether the source fix is correct.
    # Parse with NumberStyles.Any against the CURRENT culture (matching what Export-Csv
    # wrote), which is orthogonal to the InvariantCulture parsing $deltaParseDecimal does
    # on the STRING cell it reads from the prior-run CSV.
    function script:ParseInv([string]$s) {
        [decimal]::Parse($s, [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::CurrentCulture)
    }

    It 'Parses a European comma-decimal prior cost cell correctly (not 100x inflated)' {
        $priorCsv = Join-Path $TestDrive 'prior-eu.csv'
        New-DeltaCsv -Path $priorCsv -CostCellString '1234,56'
        $currentRows = @([PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com'; 'Annual License Cost (EUR)' = '1234,56' })
        $result = Export-DeltaReport -PriorReportPath $priorCsv -CurrentRows $currentRows -OutputFolder $TestDrive -Timestamp 'DELTA001'
        $csvOut = Import-Csv $result
        (ParseInv $csvOut[0].'Prior Annual Cost (EUR)') | Should -Be 1234.56d
        (ParseInv $csvOut[0].'Cost Delta (EUR)') | Should -Be 0
    }

    It 'Parses a European dot-thousands + comma-decimal prior cost cell correctly' {
        $priorCsv = Join-Path $TestDrive 'prior-eu-thousands.csv'
        New-DeltaCsv -Path $priorCsv -CostCellString '1.234,56'
        $currentRows = @([PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com'; 'Annual License Cost (EUR)' = '1234.56' })
        $result = Export-DeltaReport -PriorReportPath $priorCsv -CurrentRows $currentRows -OutputFolder $TestDrive -Timestamp 'DELTA002'
        $csvOut = Import-Csv $result
        (ParseInv $csvOut[0].'Prior Annual Cost (EUR)') | Should -Be 1234.56d
        # Never the 100x-inflated wrong value a naive [decimal] cast under a European
        # host culture (or a bare culture-invariant parse of "1.234,56") could produce.
        (ParseInv $csvOut[0].'Prior Annual Cost (EUR)') | Should -Not -Be 123456
    }

    It 'Parses a plain US-style comma-thousands cost cell correctly' {
        $priorCsv = Join-Path $TestDrive 'prior-us.csv'
        New-DeltaCsv -Path $priorCsv -CostCellString '1,234.56'
        $currentRows = @([PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com'; 'Annual License Cost (EUR)' = '1234.56' })
        $result = Export-DeltaReport -PriorReportPath $priorCsv -CurrentRows $currentRows -OutputFolder $TestDrive -Timestamp 'DELTA003'
        $csvOut = Import-Csv $result
        (ParseInv $csvOut[0].'Prior Annual Cost (EUR)') | Should -Be 1234.56d
    }

    It 'Treats an empty prior cost cell as 0 without throwing' {
        $priorCsv = Join-Path $TestDrive 'prior-empty.csv'
        New-DeltaCsv -Path $priorCsv -CostCellString ''
        $currentRows = @([PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com'; 'Annual License Cost (EUR)' = '100.00' })
        { $script:deltaResult = Export-DeltaReport -PriorReportPath $priorCsv -CurrentRows $currentRows -OutputFolder $TestDrive -Timestamp 'DELTA004' } | Should -Not -Throw
        $csvOut = Import-Csv $script:deltaResult
        (ParseInv $csvOut[0].'Prior Annual Cost (EUR)') | Should -Be 0
        (ParseInv $csvOut[0].'Cost Delta (EUR)') | Should -Be 100.00
    }

    It 'reads the legacy Recommendation Category header from a pre-rename prior CSV (normalize-on-import)' {
        $priorCsv = Join-Path $TestDrive 'prior-legacy-header.csv'
        [PSCustomObject]@{
            'User Principal Name'       = 'legacy@contoso.com'
            'Display Name'              = 'Legacy User'
            'Assigned Licenses'         = 'Microsoft 365 E3'
            'Annual License Cost (EUR)' = '100.00'
            'Recommendation Category'   = 'Dormant'
            'Dormant Account'           = 'True'
        } | Export-Csv -Path $priorCsv -NoTypeInformation -Encoding utf8NoBOM
        $currentRows = @([PSCustomObject]@{
            'User Principal Name' = 'legacy@contoso.com'
            'Assessment Category'  = 'Dormant'
        })
        $result = Export-DeltaReport -PriorReportPath $priorCsv -CurrentRows $currentRows -OutputFolder $TestDrive -Timestamp 'DELTA-LEGACY'
        $csvOut = Import-Csv $result
        # Import-Csv yields the boolean as its CSV-serialized string form -- Pester's
        # Should -Be is type-sensitive (unlike PowerShell's own -eq operator), so compare
        # against the literal 'False' string rather than the $false boolean.
        $csvOut[0].'Assessment Changed' | Should -Be 'False'
    }
}

# ════════════════════════════════════════════════════════════════
# Exec/delta CSV formula-injection sanitization (DR-019a)
# ════════════════════════════════════════════════════════════════

Describe 'Export-ExecutiveSummaryCsv / Export-DeltaReport -- CSV formula-injection sanitization (DR-019a)' {
    It 'Quote-prefixes a formula-leading tenant display-name cell in the exec-summary CSV' {
        # TenantDisplayName flows into a Users-column cell via Build-ExecutiveSummary's own
        # "Overview"/"Tenant" row (in SummaryEngine.psm1) -- it is Entra/customer-supplied
        # free text, exactly the class of untrusted value ConvertTo-CsvSafeRows already
        # guards for the SkuInventory/LicenseGroups/ServicePlanDetail Export-Csv paths.
        $rows = @(
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Tenant'; Users = '=HYPERLINK("http://evil.example","click")'; 'Annual Amount (EUR)' = ''; 'Pct of Spend' = '' }
        )
        $result = Export-ExecutiveSummaryCsv -SummaryRows $rows -OutputFolder $TestDrive -Timestamp 'SAN-EXEC'
        $csvOut = Import-Csv $result
        $csvOut[0].Users | Should -Be "'=HYPERLINK(""http://evil.example"",""click"")"
    }

    It 'Quote-prefixes a formula-leading display-name cell in the delta CSV' {
        $priorCsv = Join-Path $TestDrive 'prior-san.csv'
        [PSCustomObject]@{
            'User Principal Name'       = 'other@contoso.com'
            'Display Name'              = 'Harmless Prior User'
            'Assigned Licenses'         = 'Microsoft 365 E3'
            'Annual License Cost (EUR)' = '100.00'
            'Assessment Category'       = 'No Findings'
            'Dormant Account'           = 'False'
        } | Export-Csv -Path $priorCsv -NoTypeInformation -Encoding utf8NoBOM

        # 'Display Name' on the CURRENT side is Entra-sourced, untrusted free text -- a
        # crafted display name reaches the delta CSV's 'Display Name' column verbatim today.
        $currentRows = @([PSCustomObject]@{
            'User Principal Name' = 'attacker@contoso.com'
            'Display Name'        = '=cmd|''/c calc''!A1'
        })
        $result = Export-DeltaReport -PriorReportPath $priorCsv -CurrentRows $currentRows -OutputFolder $TestDrive -Timestamp 'SAN-DELTA'
        $csvOut = Import-Csv $result
        $row = $csvOut | Where-Object { $_.'User Principal Name' -eq 'attacker@contoso.com' }
        $row.'Display Name' | Should -Be "'=cmd|'/c calc'!A1"
    }
}

Describe 'Build-ExecutiveSummary -- headline reconciliation' {

    It 'surfaces an OTHER SAVINGS row so Tier 1 + Tier 2 + Other equals Estimated Optimization Potential' {
        # A Compliance-Gap-primary row that also carries a secondary reclaim: its savings sit
        # in the headline total but in NEITHER tier subtotal (Tier 1 by category, Tier 2
        # excludes 'Compliance Gap'). The reconciliation row must capture that remainder.
        $rows = @(
            (New-MockUserRow -UPN 'dormant@c.com'   -AnnualCost 400 -Savings 400 -Category 'Dormant')          # Tier 1
            (New-MockUserRow -UPN 'rightsize@c.com'  -AnnualCost 300 -Savings 100 -Category 'EXO Right-Sizing')  # Tier 2
            (New-MockUserRow -UPN 'compgap@c.com'    -AnnualCost 200 -Savings  60 -Category 'Compliance Gap')     # residual
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $optPot = $result | Where-Object { $_.Category -eq 'Estimated Optimization Potential' }
        $tier1  = $result | Where-Object { $_.Category -eq 'TIER 1 SUBTOTAL' }
        $tier2  = $result | Where-Object { $_.Category -eq 'TIER 2 SUBTOTAL' }
        $other  = $result | Where-Object { $_.Category -like 'OTHER SAVINGS*' }

        $tier1.'Annual Amount (EUR)' | Should -Be 400
        $tier2.'Annual Amount (EUR)' | Should -Be 100
        $other | Should -Not -BeNullOrEmpty
        $other.'Annual Amount (EUR)' | Should -Be 60
        # The flagship number provably adds up (no pool in this fixture).
        ($tier1.'Annual Amount (EUR)' + $tier2.'Annual Amount (EUR)' + $other.'Annual Amount (EUR)') |
            Should -Be $optPot.'Annual Amount (EUR)'
    }

    It 'emits no OTHER SAVINGS row when the tier subtotals already reconcile' {
        $rows = @(
            (New-MockUserRow -UPN 'dormant@c.com'  -AnnualCost 400 -Savings 400 -Category 'Dormant')
            (New-MockUserRow -UPN 'rightsize@c.com' -AnnualCost 300 -Savings 100 -Category 'EXO Right-Sizing')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        ($result | Where-Object { $_.Category -like 'OTHER SAVINGS*' }) | Should -BeNullOrEmpty
    }
}

# ════════════════════════════════════════════════════════════════
# Copilot adoption -- tag-based counting (not primary-category-only)
# ════════════════════════════════════════════════════════════════

Describe 'Copilot adoption -- tag-based counting (not primary-category-only)' {
    It 'Counts a Copilot Active user whose primary category is a higher-priority finding (undercounting bug)' {
        # 100-CopilotAdoption's Priority (100) loses the primary-category slot to a
        # higher-priority scenario (e.g. 070-DuplicateDetection, Priority 70) whenever both
        # fire on the same user -- COPILOT_ACTIVE still lands in 'All Tags' as a secondary
        # tag. $catCount (primary-category-only) makes such a user invisible to the Copilot
        # adoption rows; $tagCount (structured 'All Tags' union) must not.
        $rows = @(
            (New-MockUserRow -UPN 'a@c.com' -Category 'Duplicate Coverage' -Savings 50 -Tags 'DUPLICATE;COPILOT_ACTIVE')
            (New-MockUserRow -UPN 'b@c.com' -Category 'Copilot Active' -Tags 'COPILOT_ACTIVE')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $activeRow = $result | Where-Object { $_.Tier -eq 'Copilot' -and $_.Category -eq 'Active Users (Copilot use confirmed)' }
        $activeRow.Users | Should -Be 2
    }

    It 'Total Copilot Holders reflects the tag-based union across Active/Watchlist/Reclaim, not just primary-category winners' {
        $rows = @(
            (New-MockUserRow -UPN 'a@c.com' -Category 'Duplicate Coverage' -Savings 50 -Tags 'DUPLICATE;COPILOT_ACTIVE')
            (New-MockUserRow -UPN 'b@c.com' -Category 'Admin Review' -Tags 'ADMIN_REVIEW;COPILOT_WATCHLIST')
            (New-MockUserRow -UPN 'c@c.com' -Category 'Copilot Reclaim' -Savings 300 -Tags 'COPILOT_RECLAIM')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $totalRow = $result | Where-Object { $_.Tier -eq 'Copilot' -and $_.Category -eq 'Total Copilot Holders' }
        $totalRow.Users | Should -Be 3
    }

    It 'Watchlist and Reclaim rows also count secondary-tag holders (regression companion to Active)' {
        $rows = @(
            (New-MockUserRow -UPN 'a@c.com' -Category 'Admin Review' -Tags 'ADMIN_REVIEW;COPILOT_WATCHLIST')
            (New-MockUserRow -UPN 'b@c.com' -Category 'Never Signed In' -Savings 100 -Tags 'NEVER_SIGNED_IN;COPILOT_RECLAIM')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $watchRow = $result | Where-Object { $_.Tier -eq 'Copilot' -and $_.Category -eq 'Watchlist (Copilot adoption to review)' }
        $reclaimRow = $result | Where-Object { $_.Tier -eq 'Copilot' -and $_.Category -eq 'Reclaim (no use in the report period)' }
        $watchRow.Users | Should -Be 1
        $reclaimRow.Users | Should -Be 1
    }

    It 'Export-OptimizationSummaryText COPILOT RECLAIM PIPELINE section counts by tag, not primary category' {
        # CodeRabbit's follow-up on this same undercount: the .txt narrative's standalone
        # "COPILOT RECLAIM PIPELINE" section (a pure adoption dashboard, mirroring the CSV's
        # 'Copilot' tier) reused the same primary-category-only $copilotActive/$copilotAtRisk/
        # $copilotReclaim variables that also feed reconciled Tier-1/Cost-Analysis subtotals.
        $rows = @(
            (New-MockUserRow -UPN 'a@c.com' -Category 'Duplicate Coverage' -Savings 50 -Tags 'DUPLICATE;COPILOT_ACTIVE')
            (New-MockUserRow -UPN 'b@c.com' -Category 'Admin Review' -Tags 'ADMIN_REVIEW;COPILOT_WATCHLIST')
        )
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $outPath = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -OutputFolder $TestDrive -Timestamp 'CPPIPE01'
        $content = Get-Content $outPath -Raw
        $content | Should -Match 'KEEP \(active usage\)\s*:\s*1\b'
        $content | Should -Match 'WATCHLIST \(at risk\)\s*:\s*1\b'
    }

    It 'Tier 1 "Copilot Reclaim" row and its subtotal stay primary-category-based (must NOT double-count a secondary tag)' {
        # Unlike the standalone Copilot tier/pipeline (pure informational dashboards), Tier 1's
        # own "Copilot Reclaim" row is a genuine partition member of the reconciled Tier 1
        # subtotal -- exactly like every sibling category row (Dormant, Disabled Account, etc).
        # If a user's PRIMARY category is something else (here: Admin Review, Tier 2) but they
        # also carry a secondary COPILOT_RECLAIM tag, switching this row to tag-based counting
        # would double-book their savings into BOTH Tier 2 (via their real primary) and Tier 1
        # (via the secondary tag) -- breaking the Tier1+Tier2+Other+Pool reconciliation.
        $rows = @(
            (New-MockUserRow -UPN 'a@c.com' -AnnualCost 300 -Category 'Admin Review' -Savings 100 -Tags 'ADMIN_REVIEW;COPILOT_RECLAIM')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        # The row sits in the Tier 2 section since 2026-11-09 (100's card is Tier 2); it still counts primaries only.
        $tier1CopilotRow = @($result | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Copilot Reclaim*' })
        $tier1CopilotRow.Count | Should -Be 1
        $tier1Sub = $result | Where-Object { $_.Tier -eq 'Tier 1' -and $_.Category -eq 'TIER 1 SUBTOTAL' }
        $tier2Sub = $result | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -eq 'TIER 2 SUBTOTAL' }
        $tier1CopilotRow[0].Users | Should -Be 0 -Because 'the user''s PRIMARY category is Admin Review, not Copilot Reclaim'
        $tier1Sub.'Annual Amount (EUR)' | Should -Be 0
        $tier2Sub.'Annual Amount (EUR)' | Should -Be 100 -Because 'the 100 is already counted once via Admin Review -- must not also land in Tier 1'
    }

    It 'Standalone Copilot tier Reclaim/Watchlist savings show the tagged user''s full row amount when Copilot is a secondary tag (documented $tagSavings behavior, not inflation)' {
        # $tagSavings (used elsewhere in this file too, e.g. E1_TO_BASIC) sums each distinct
        # tagged user's WHOLE row savings once -- it does not attempt to attribute a
        # per-tag slice of a multi-tag row. For a user whose primary category is already
        # savings-bearing (e.g. Dormant, Tier 1) and who also carries a secondary
        # COPILOT_RECLAIM tag, the standalone Copilot tier's informational Reclaim row
        # shows that SAME full amount -- expected, not a double-count, since this row is
        # never summed into any reconciled subtotal (unlike Tier 1's own Copilot Reclaim
        # row, locked down in the previous test).
        $rows = @(
            (New-MockUserRow -UPN 'a@c.com' -AnnualCost 400 -Category 'Dormant' -Savings 400 -Tags 'DORMANT;COPILOT_RECLAIM')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $copilotReclaimRow = $result | Where-Object { $_.Tier -eq 'Copilot' -and $_.Category -eq 'Reclaim (no use in the report period)' }
        $copilotReclaimRow.'Annual Amount (EUR)' | Should -Be 400
        $copilotReclaimRow.Users | Should -Be 1
    }

    It 'Export-OptimizationSummaryText COPILOT RECLAIM PIPELINE reclaim savings match the same tagged-user amount (CSV/txt agree)' {
        $rows = @(
            (New-MockUserRow -UPN 'a@c.com' -AnnualCost 400 -Category 'Dormant' -Savings 400 -Tags 'DORMANT;COPILOT_RECLAIM')
        )
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $outPath = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -OutputFolder $TestDrive -Timestamp 'CPPIPE02'
        $content = Get-Content $outPath -Raw
        $content | Should -Match 'RECLAIM \(no recent use\)\s*:\s*1\b'
        $content | Should -Match 'Reclaim savings\s*:\s*.400[.,]00'
    }
}

# ================================================================
# PR 3 (audit-log Copilot intensity), Task 5 -- the Copilot audit-log state row, the day buckets and their .txt twins
# ================================================================
# The orchestrator reads the tenant-wide state of the Purview audit log's copilot family ONCE (Helpers' Get-AuditLogCopilotSummaryState) and hands it to
# both generators. UNREAD (the default) writes NOTHING: no state row, no bucket row, no .txt line -- the only differences from the release before PR 3 are
# the words the Watchlist labels lost (the exec category and two .txt lines; review findings R3 and Q1). MEASURED writes the state row and four day buckets,
# OBSERVED the state row with its reason and two buckets (one observed day could hide twenty unread ones, so no bounded range is ever asserted). The buckets
# run over the holders the 'Total Copilot Holders' row counts (the tag-based union) and read 'Copilot Days Active' / 'Copilot Interactions' as a digits-only
# count: a blank is UNREAD, never a zero (`0 -eq ''` is $true). Rows are built by hand where a case needs a cell no writer produces (text, a negative number,
# a missing column) and by the real Build-UserRow where the column NAMES are the point.
Describe 'Copilot audit log -- the state row, the day buckets and the .txt twins (PR 3, Task 5)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\TagDisplay.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking

        # Nine rows: seven holders (a COPILOT_ACTIVE / COPILOT_WATCHLIST / COPILOT_RECLAIM tag, a secondary one included) and two that are not.
        #   Measured: no active day h0 | 1-2 days h1 h2 | 3 or more h3 h7 | usage unread hb (interactions beside a BLANK day count: the undated holder) and hx (no column)
        #   Observed: activity observed h1 h2 h3 h7 hb | usage unread h0 (interactions 0) and hx (no column)
        #   Not holders: np (prerequisite only) and nh (no Copilot tag) carry audit columns that must never be counted.
        $script:cpaRows = @(
            (New-MockUserRow -UPN 'h0@c.com' -Category 'Copilot Reclaim' -Savings 312 -Tags 'COPILOT_RECLAIM' -CopilotDays 0 -CopilotInteractions 0)
            (New-MockUserRow -UPN 'h1@c.com' -Category 'Copilot Active' -Tags 'COPILOT_ACTIVE' -CopilotDays 1 -CopilotInteractions 4)
            (New-MockUserRow -UPN 'h2@c.com' -Category 'Copilot Active' -Tags 'COPILOT_ACTIVE' -CopilotDays '2' -CopilotInteractions '9')
            (New-MockUserRow -UPN 'h3@c.com' -Category 'Copilot At Risk' -Tags 'COPILOT_WATCHLIST' -CopilotDays 3 -CopilotInteractions 12)
            (New-MockUserRow -UPN 'h7@c.com' -Category 'Dormant' -Tags 'DORMANT;COPILOT_ACTIVE' -CopilotDays 7 -CopilotInteractions 30)
            (New-MockUserRow -UPN 'hb@c.com' -Category 'Copilot At Risk' -Tags 'COPILOT_WATCHLIST' -CopilotDays '' -CopilotInteractions 3)
            (New-MockUserRow -UPN 'hx@c.com' -Category 'Copilot Reclaim' -Tags 'COPILOT_RECLAIM')
            (New-MockUserRow -UPN 'np@c.com' -Category 'Copilot Prerequisite' -Tags 'COPILOT_PREREQUISITE' -CopilotDays 4 -CopilotInteractions 8)
            (New-MockUserRow -UPN 'nh@c.com' -Category 'Dormant' -Tags 'DORMANT' -CopilotDays 5 -CopilotInteractions 40)
        )
        # The block's three real holders (one of each tag, 312 on the reclaim) with audit columns that would bucket them, so the Unread cases prove the columns are ignored.
        $script:cpaThree = @(
            (New-MockUserRow -UPN 'a@c.com' -Category 'Copilot Active' -Tags 'COPILOT_ACTIVE' -CopilotDays 1 -CopilotInteractions 4)
            (New-MockUserRow -UPN 'b@c.com' -Category 'Copilot At Risk' -Tags 'COPILOT_WATCHLIST' -CopilotDays 3 -CopilotInteractions 12)
            (New-MockUserRow -UPN 'c@c.com' -Category 'Copilot Reclaim' -Savings 312 -Tags 'COPILOT_RECLAIM' -CopilotDays 0 -CopilotInteractions 0)
        )
        # MASTER's block (4254313) for those three holders in the invariant culture: the lines the Unread state must still write, less the two Watchlist wordings.
        $script:cpaMasterBlock = @(
            'COPILOT RECLAIM PIPELINE:'
            '  Total Copilot license holders  : 3'
            '  +-- Properly licensed           : 3'
            '  +-- KEEP (active usage)         : 1 <- Copilot activity detected across M365 apps'
            '  +-- WATCHLIST (at risk)         : 1 <- zero Copilot activity but active in M365 workloads (enablement candidate)'
            '  +-- RECLAIM (no recent use)     : 1 <- no Copilot use and no workload activity in the report period; candidate for reassignment'
            '  +-- Prerequisite missing        : 0 <- Copilot assigned without qualifying base license'
            '  +-- Copilot Studio              : 0 <- admin/developer tool, separate from productivity Copilot'
            ('  Reclaim savings                : ' + [string][char]0x20AC + '312.00/yr  (immediate -- no use in the report period)')
            '  Watchlist (at risk)             : 1 users  (zero Copilot usage but active in M365 workloads -- enablement candidates)'
        )

        function Get-CpTier { param($Summary) @($Summary | Where-Object { $_.Tier -eq 'Copilot' }) }
        function Get-CpRow { param($Summary, [string]$Category) @(Get-CpTier $Summary | Where-Object { $_.Category -ceq $Category }) }
        function Get-CpCategoryList { param($Summary) ((Get-CpTier $Summary).Category -join ' | ') }
        function Get-CpRowText { param($Summary) (@($Summary | ForEach-Object { "$($_.Tier)|$($_.Category)|$($_.Users)|$($_.'Annual Amount (EUR)')|$($_.'Pct of Spend')" }) -join "`n") }
        # Builds the exec rows and the .txt for one fixture, in the invariant culture, and cuts out the COPILOT RECLAIM PIPELINE block (to the first blank line).
        function New-CpaOutput {
            param([object[]]$Rows, [hashtable]$AuditArgs = @{}, [string]$Stamp)
            $originalCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
                $summary = Build-ExecutiveSummary -UserRows $Rows -SkuInventoryData @{} @AuditArgs
                $path = Export-OptimizationSummaryText -UserRows $Rows -SummaryRows $summary -OutputFolder $TestDrive -Timestamp $Stamp @AuditArgs
            }
            finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $originalCulture }
            $lines = @(Get-Content -LiteralPath $path -Encoding UTF8)
            $header = [array]::IndexOf($lines, 'COPILOT RECLAIM PIPELINE:')
            $block = [System.Collections.Generic.List[string]]::new()
            if ($header -ge 0) { for ($i = $header; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim() -eq '') { break }; $block.Add($lines[$i]) } }
            [PSCustomObject]@{ Summary = $summary; Lines = $lines; Block = @($block) }
        }
    }

    # ---- Measured ----
    It 'Measured: the state row and the four day buckets follow the Reclaim row, over the seven holders and nothing else' {
        $summary = Build-ExecutiveSummary -UserRows $script:cpaRows -SkuInventoryData @{} -CopilotAuditState 'Measured' -CopilotAuditWindow 'in the last 90 days'
        (Get-CpCategoryList $summary) | Should -BeExactly (@(
                'Total Copilot Holders'
                'Active Users (Copilot use confirmed)'
                'Watchlist (Copilot adoption to review)'
                'Reclaim (no use in the report period)'
                'Copilot audit log: measured in the last 90 days'
                'Copilot holders with no active day'
                'Copilot holders with 1-2 active days'
                'Copilot holders with 3 or more active days'
                'Copilot holders with usage unread'
            ) -join ' | ')
        $state = @(Get-CpRow $summary 'Copilot audit log: measured in the last 90 days')
        $state.Count | Should -Be 1
        $state[0].Users | Should -BeOfType ([string]) -Because 'the state row is count-only: a blank, never a 0'
        $state[0].Users | Should -BeExactly ''
        $state[0].'Annual Amount (EUR)' | Should -BeExactly ''
        $state[0].'Pct of Spend' | Should -BeExactly ''
        $expectedCounts = [ordered]@{
            'Copilot holders with no active day'         = 1
            'Copilot holders with 1-2 active days'       = 2
            'Copilot holders with 3 or more active days' = 2
            'Copilot holders with usage unread'          = 2
        }
        foreach ($label in $expectedCounts.Keys) {
            $row = @(Get-CpRow $summary $label)
            $row.Count | Should -Be 1 -Because $label
            $row[0].Users | Should -BeOfType ([int]) -Because "$label is a count"
            $row[0].Users | Should -Be $expectedCounts[$label] -Because $label
            $row[0].'Annual Amount (EUR)' | Should -BeExactly '' -Because "$label is count-only"
        }
        $total = @(Get-CpRow $summary 'Total Copilot Holders')[0].Users
        $total | Should -Be 7 -Because 'seven rows carry one of the three holder tags (h7 as a secondary tag), the prerequisite-only row and the untagged row do not'
        (($expectedCounts.Values | Measure-Object -Sum).Sum) | Should -Be $total -Because 'every holder is in exactly one bucket'
    }

    It 'Measured: every bucket row of the state is written whatever its count, with an [int] count' {
        $rows = @(New-MockUserRow -UPN 'only@c.com' -Category 'Copilot Active' -Tags 'COPILOT_ACTIVE' -CopilotDays 3 -CopilotInteractions 9)
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} -CopilotAuditState 'Measured' -CopilotAuditWindow 'in the last 90 days'
        foreach ($case in @(
                @{ Label = 'Copilot holders with no active day'; Count = 0 }
                @{ Label = 'Copilot holders with 1-2 active days'; Count = 0 }
                @{ Label = 'Copilot holders with 3 or more active days'; Count = 1 }
                @{ Label = 'Copilot holders with usage unread'; Count = 0 })) {
            $row = @(Get-CpRow $summary $case.Label)
            $row.Count | Should -Be 1 -Because "$($case.Label) is written even at 0"
            $row[0].Users | Should -BeOfType ([int])
            $row[0].Users | Should -Be $case.Count -Because $case.Label
        }
    }

    It 'Measured: a day count is a digits-only count -- <Cell> is read into: <Bucket>' -ForEach @(
        @{ Cell = ''; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = $null; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = ' '; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = 'abc'; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = '-1'; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = '1.5'; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = '2.0'; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = '3.00'; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = '1,2'; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = '0'; Bucket = 'Copilot holders with no active day' }
        @{ Cell = 0; Bucket = 'Copilot holders with no active day' }
        @{ Cell = '1'; Bucket = 'Copilot holders with 1-2 active days' }
        @{ Cell = 2; Bucket = 'Copilot holders with 1-2 active days' }
        @{ Cell = ' 3 '; Bucket = 'Copilot holders with 3 or more active days' }
        @{ Cell = '12'; Bucket = 'Copilot holders with 3 or more active days' }
    ) {
        $rows = @(New-MockUserRow -UPN 'one@c.com' -Category 'Copilot Active' -Tags 'COPILOT_ACTIVE' -CopilotDays $Cell -CopilotInteractions 5)
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} -CopilotAuditState 'Measured' -CopilotAuditWindow 'in the last 90 days'
        $bucketLabels = @('Copilot holders with no active day', 'Copilot holders with 1-2 active days', 'Copilot holders with 3 or more active days', 'Copilot holders with usage unread')
        foreach ($label in $bucketLabels) {
            $row = @(Get-CpRow $summary $label)
            $row.Count | Should -Be 1
            $row[0].Users | Should -Be $(if ($label -ceq $Bucket) { 1 } else { 0 }) -Because "the holder belongs in '$Bucket' alone, never also in '$label'"
        }
    }

    It 'Measured: a CSV from before the audit columns existed reads every holder as unread (the column is absent, not zero)' {
        $rows = @(
            (New-MockUserRow -UPN 'a@c.com' -Category 'Copilot Active' -Tags 'COPILOT_ACTIVE')
            (New-MockUserRow -UPN 'b@c.com' -Category 'Copilot At Risk' -Tags 'COPILOT_WATCHLIST')
            (New-MockUserRow -UPN 'c@c.com' -Category 'Copilot Reclaim' -Tags 'COPILOT_RECLAIM')
        )
        $rows[0].PSObject.Properties['Copilot Days Active'] | Should -BeNullOrEmpty -Because 'non-vacuity: the fixture really has no such column'
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} -CopilotAuditState 'Measured' -CopilotAuditWindow 'in the last 90 days'
        @(Get-CpRow $summary 'Copilot holders with usage unread')[0].Users | Should -Be 3
        @(Get-CpRow $summary 'Copilot holders with no active day')[0].Users | Should -Be 0 -Because 'an absent column is not a measured zero'
        @(Get-CpRow $summary 'Copilot holders with 1-2 active days')[0].Users | Should -Be 0
        @(Get-CpRow $summary 'Copilot holders with 3 or more active days')[0].Users | Should -Be 0
    }

    It 'a holder is counted once: two rows for one user principal name fall in ONE bucket, so the buckets still add up to Total Copilot Holders' {
        $rows = @(
            (New-MockUserRow -UPN 'twice@c.com' -Category 'Copilot Active' -Tags 'COPILOT_ACTIVE' -CopilotDays 1 -CopilotInteractions 4)
            (New-MockUserRow -UPN 'twice@c.com' -Category 'Copilot At Risk' -Tags 'COPILOT_WATCHLIST' -CopilotDays 5 -CopilotInteractions 9)
            (New-MockUserRow -UPN 'other@c.com' -Category 'Copilot Reclaim' -Tags 'COPILOT_RECLAIM' -CopilotDays 0 -CopilotInteractions 0)
        )
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} -CopilotAuditState 'Measured' -CopilotAuditWindow 'in the last 90 days'
        $total = @(Get-CpRow $summary 'Total Copilot Holders')[0].Users
        $total | Should -Be 2 -Because 'the tag-based union counts a user once'
        $bucketSum = 0
        foreach ($label in 'Copilot holders with no active day', 'Copilot holders with 1-2 active days', 'Copilot holders with 3 or more active days', 'Copilot holders with usage unread') {
            $bucketSum += @(Get-CpRow $summary $label)[0].Users
        }
        $bucketSum | Should -Be $total -Because 'a user in two rows is one holder in one bucket (the first row)'
    }

    # ---- Observed ----
    It 'Observed (<Reason>): the state row names its reason, two buckets follow, and NO Measured bucket is written' -ForEach @(
        @{ Reason = 'period incomplete' }
        @{ Reason = 'coverage not confirmed' }
    ) {
        $summary = Build-ExecutiveSummary -UserRows $script:cpaRows -SkuInventoryData @{} -CopilotAuditState 'Observed' -CopilotAuditReason $Reason -CopilotAuditWindow 'in the last 90 days'
        (Get-CpCategoryList $summary) | Should -BeExactly (@(
                'Total Copilot Holders'
                'Active Users (Copilot use confirmed)'
                'Watchlist (Copilot adoption to review)'
                'Reclaim (no use in the report period)'
                "Copilot audit log: observed ($Reason)"
                "Copilot holders with activity observed ($Reason)"
                'Copilot holders with usage unread'
            ) -join ' | ')
        @(Get-CpTier $summary | Where-Object { $_.Category -match 'active day|active days' }).Count | Should -Be 0 -Because 'a Measured-only bucket in the Observed state would assert a bounded range'
        $state = @(Get-CpRow $summary "Copilot audit log: observed ($Reason)")
        $state[0].Users | Should -BeOfType ([string])
        $state[0].Users | Should -BeExactly ''
        $observed = @(Get-CpRow $summary "Copilot holders with activity observed ($Reason)")
        $observed[0].Users | Should -BeOfType ([int])
        $observed[0].Users | Should -Be 5 -Because 'h1 h2 h3 h7 and hb carry a positive interaction count (hb has no day count: the days are not read in this state)'
        $unread = @(Get-CpRow $summary 'Copilot holders with usage unread')
        $unread[0].Users | Should -BeOfType ([int])
        $unread[0].Users | Should -Be 2 -Because 'h0 holds 0 interactions and hx has no column'
        $totalHolders = @(Get-CpRow $summary 'Total Copilot Holders')[0].Users
        ($observed[0].Users + $unread[0].Users) | Should -Be $totalHolders -Because 'every holder is in exactly one of the two buckets'
    }

    It 'Observed: interactions are a digits-only count -- <Cell> is read into: <Bucket>' -ForEach @(
        @{ Cell = ''; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = $null; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = '0'; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = 0; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = 'abc'; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = '-4'; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = '2.5'; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = '2.0'; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = '3.00'; Bucket = 'Copilot holders with usage unread' }
        @{ Cell = '1'; Bucket = 'Copilot holders with activity observed (period incomplete)' }
        @{ Cell = 12; Bucket = 'Copilot holders with activity observed (period incomplete)' }
        @{ Cell = ' 7 '; Bucket = 'Copilot holders with activity observed (period incomplete)' }
    ) {
        # The day count is set to 5 on every case: the Observed state must not read it.
        $rows = @(New-MockUserRow -UPN 'one@c.com' -Category 'Copilot At Risk' -Tags 'COPILOT_WATCHLIST' -CopilotDays 5 -CopilotInteractions $Cell)
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} -CopilotAuditState 'Observed' -CopilotAuditReason 'period incomplete'
        foreach ($label in @('Copilot holders with activity observed (period incomplete)', 'Copilot holders with usage unread')) {
            $row = @(Get-CpRow $summary $label)
            $row.Count | Should -Be 1
            $row[0].Users | Should -Be $(if ($label -ceq $Bucket) { 1 } else { 0 }) -Because "the holder belongs in '$Bucket' alone"
        }
    }

    It 'a state row without a reason or a window carries no empty parentheses and no trailing space' {
        $measured = Build-ExecutiveSummary -UserRows $script:cpaRows -SkuInventoryData @{} -CopilotAuditState 'Measured'
        @(Get-CpRow $measured 'Copilot audit log: measured').Count | Should -Be 1
        $observed = Build-ExecutiveSummary -UserRows $script:cpaRows -SkuInventoryData @{} -CopilotAuditState 'Observed'
        @(Get-CpRow $observed 'Copilot audit log: observed').Count | Should -Be 1
        @(Get-CpRow $observed 'Copilot holders with activity observed').Count | Should -Be 1
    }

    # ---- Unread ----
    It 'Unread (the defaults): the Tier Copilot category list equals a literal of master''s four labels, with the renamed Watchlist label' {
        $summary = Build-ExecutiveSummary -UserRows $script:cpaRows -SkuInventoryData @{}
        (Get-CpCategoryList $summary) | Should -BeExactly (@(
                'Total Copilot Holders'
                'Active Users (Copilot use confirmed)'
                'Watchlist (Copilot adoption to review)'
                'Reclaim (no use in the report period)'
            ) -join ' | ') -Because 'master wrote exactly four Copilot rows, and the Watchlist one is the only label that changed (N4, N8)'
        @($summary | Where-Object { $_.Category -match 'audit log|Copilot holders with' }).Count | Should -Be 0
        @($summary | Where-Object { $_.Category -ceq 'Watchlist (zero Copilot, active M365)' }).Count | Should -Be 0 -Because 'the label that claimed "zero Copilot" is gone'
    }

    It 'Unread is nothing at all: the reason and the window change nothing, and a state the function does not know reads as Unread (rows and .txt) -- <Name>' -ForEach @(
        @{ Name = 'Unread with a reason and a window'; AuditArgs = @{ CopilotAuditState = 'Unread'; CopilotAuditReason = 'period incomplete'; CopilotAuditWindow = 'in the last 90 days' } }
        @{ Name = 'an unknown state'; AuditArgs = @{ CopilotAuditState = 'Bogus'; CopilotAuditReason = 'period incomplete'; CopilotAuditWindow = 'in the last 90 days' } }
        @{ Name = 'a blank state'; AuditArgs = @{ CopilotAuditState = ''; CopilotAuditReason = 'coverage not confirmed'; CopilotAuditWindow = 'in the last 90 days' } }
    ) {
        $default = New-CpaOutput -Rows $script:cpaRows -Stamp 'CPAUNR0'
        $variant = New-CpaOutput -Rows $script:cpaRows -AuditArgs $AuditArgs -Stamp 'CPAUNR1'
        (Get-CpRowText $variant.Summary) | Should -BeExactly (Get-CpRowText $default.Summary)
        ($variant.Block -join "`n") | Should -BeExactly ($default.Block -join "`n")
        $variant.Lines.Count | Should -Be $default.Lines.Count -Because 'not one line of the .txt more or less'
        @($variant.Lines | Where-Object { $_ -match 'Audit log\s*:|Holders, ' }).Count | Should -Be 0
    }

    It 'the state names are compared exactly: <State> is not a name the function knows, so it reads as Unread (rows and .txt)' -ForEach @(
        @{ State = 'measured'; Exact = 'Measured' }
        @{ State = ' Measured'; Exact = 'Measured' }
        @{ State = 'Measured '; Exact = 'Measured' }
        @{ State = 'MEASURED'; Exact = 'Measured' }
        @{ State = 'observed'; Exact = 'Observed' }
        @{ State = ' Observed'; Exact = 'Observed' }
        @{ State = 'Observed '; Exact = 'Observed' }
        @{ State = 'OBSERVED'; Exact = 'Observed' }
    ) {
        $default = New-CpaOutput -Rows $script:cpaRows -Stamp 'CPAEXACT'
        $variant = New-CpaOutput -Rows $script:cpaRows -AuditArgs @{ CopilotAuditState = $State; CopilotAuditReason = 'period incomplete'; CopilotAuditWindow = 'in the last 90 days' } -Stamp 'CPAEXACT'
        (Get-CpRowText $variant.Summary) | Should -BeExactly (Get-CpRowText $default.Summary) -Because "'$State' is not 'Measured' or 'Observed' spelled exactly"
        @($variant.Summary | Where-Object { $_.Category -match '^Copilot audit log|^Copilot holders with' }).Count | Should -Be 0
        ($variant.Block -join "`n") | Should -BeExactly ($default.Block -join "`n")
        # Non-vacuity: the exact spelling of the same state does write its rows through the same call.
        $exact = New-CpaOutput -Rows $script:cpaRows -AuditArgs @{ CopilotAuditState = $Exact; CopilotAuditReason = 'period incomplete'; CopilotAuditWindow = 'in the last 90 days' } -Stamp 'CPAEXACT'
        @($exact.Summary | Where-Object { $_.Category -match '^Copilot audit log' }).Count | Should -Be 1 -Because "'$Exact' is read as the state"
    }

    It 'the audit rows and lines are ADDITIONS: in the state <Name> every other exec row and every other .txt line is the Unread one' -ForEach @(
        @{ Name = 'Measured'; AuditArgs = @{ CopilotAuditState = 'Measured'; CopilotAuditWindow = 'in the last 90 days' } }
        @{ Name = 'Observed'; AuditArgs = @{ CopilotAuditState = 'Observed'; CopilotAuditReason = 'coverage not confirmed'; CopilotAuditWindow = 'in the last 90 days' } }
    ) {
        # The same timestamp for both runs: the .txt lists its own file names (a FILES section), and each call reads its file back before the next overwrites it.
        $unread = New-CpaOutput -Rows $script:cpaRows -Stamp "CPAADD$Name"
        $audited = New-CpaOutput -Rows $script:cpaRows -AuditArgs $AuditArgs -Stamp "CPAADD$Name"
        $unreadRows = @($unread.Summary | Where-Object { $_.Category -notmatch '^Copilot audit log|^Copilot holders with' })
        $auditedRows = @($audited.Summary | Where-Object { $_.Category -notmatch '^Copilot audit log|^Copilot holders with' })
        $unreadRows.Count | Should -BeGreaterThan 50 -Because 'non-vacuity: the whole executive summary was compared, not the Copilot tier alone'
        (Get-CpRowText $auditedRows) | Should -BeExactly (Get-CpRowText $unreadRows) -Because 'no subtotal, headline or other row reads the audit rows'
        $auditedRows.Count | Should -BeLessThan @($audited.Summary).Count -Because 'non-vacuity: the audited run did write audit rows'
        # The .txt without its audit lines and without its date line (the second line) is the Unread .txt.
        $unreadLines = @($unread.Lines | Select-Object -Skip 2 | Where-Object { $_ -notmatch '^  \+-- (Audit log|Holders, )' })
        $auditedLines = @($audited.Lines | Select-Object -Skip 2 | Where-Object { $_ -notmatch '^  \+-- (Audit log|Holders, )' })
        $unreadLines.Count | Should -BeGreaterThan 100
        ($auditedLines -join "`n") | Should -BeExactly ($unreadLines -join "`n")
        $audited.Lines.Count | Should -BeGreaterThan $unread.Lines.Count
    }

    It 'Unread: the .txt block equals master''s lines amended by exactly the two named Watchlist wording changes (N4, N8)' {
        # The two permitted differences, each named; everything else in the block is master's line for line.
        $permitted = @(
            @{ Difference = 'R3, Q1 (N8): the tree WATCHLIST line reads "Copilot adoption to review" in place of "zero Copilot activity ... (enablement candidate)"'
                Master = '  +-- WATCHLIST (at risk)         : 1 <- zero Copilot activity but active in M365 workloads (enablement candidate)'
                Now = '  +-- WATCHLIST (at risk)         : 1 <- Copilot adoption to review' }
            @{ Difference = 'R3, Q1 (N8): the trailing Watchlist line reads "(Copilot adoption to review, ...)" in place of "(zero Copilot usage ... -- enablement candidates)"'
                Master = '  Watchlist (at risk)             : 1 users  (zero Copilot usage but active in M365 workloads -- enablement candidates)'
                Now = '  Watchlist (at risk)             : 1 users  (Copilot adoption to review)' }
        )
        $expected = [System.Collections.Generic.List[string]]::new([string[]]$script:cpaMasterBlock)
        foreach ($difference in $permitted) {
            $at = $expected.IndexOf($difference.Master)
            $at | Should -BeGreaterOrEqual 0 -Because "master's literal holds the line for: $($difference.Difference)"
            $expected[$at] = $difference.Now
        }
        $output = New-CpaOutput -Rows $script:cpaThree -Stamp 'CPAUNR2'
        $output.Block.Count | Should -Be 10 -Because 'non-vacuity: the header and nine lines were found'
        ($output.Block -join "`n") | Should -BeExactly ($expected -join "`n")
    }

    It 'Unread: the Tier 1 Copilot rows and the Copilot lines of the two .txt cost lists equal master''s literals amended by exactly the three named wording differences (owner decision 2026-10-24, ledger I3-5)' {
        $euro = [string][char]0x20AC
        # MASTER's (4254313) Tier 1 Copilot categories and its four Copilot lines of the .txt (the TIER 1 Quick Wins list and the Identified waste list each carry the reclaim line and the at-risk
        # line) for the holders of $script:cpaThree: one reclaim holder booking 312.00 and one watchlist holder booking nothing. The three permitted differences, each named; every other
        # category and line -- the Reclaim ones included, which the decision leaves alone -- is master's.
        $masterRowCategories = @('Copilot Reclaim (zero usage & zero readiness)', 'Copilot At Risk (zero usage, active in M365)')
        $reclaimLine = "    Copilot reclaim (zero usage/readiness) : ${euro}312.00  (1 users)"
        $atRiskLine = "    Copilot at risk (zero usage, active)   : ${euro}0.00  (1 users)  [advisory -- not in subtotal]"
        $masterTxtLines = @($reclaimLine, $atRiskLine, $reclaimLine, $atRiskLine)
        # Since 2026-11-09 (owner decision: the display rows follow each row's tier) the at-risk row sits in the TIER 2 section as
        # a count row -- 100's watchlist card books 0 at Tier 2 -- and the two generators share one row builder, so the TIER list
        # lines read "(N accounts)" and a count-only line names the residual; the Identified-waste at-risk line lost the
        # "[advisory -- not in subtotal]" tail, which PR #401 made false. Those are the differences named below beside I3-5's.
        # Audit finding 31: the Reclaim population can hold a person whose last Copilot use lies before the report period, so its labels
        # say "no use in the report period" in place of "zero usage & zero readiness".
        $permitted = @(
            @{ Difference = 'finding 31: the exec row of the Reclaim population'
                Master = $masterRowCategories[0]
                Now = 'Copilot Reclaim (no use in the report period)' }
            @{ Difference = 'I3-5 (1): the exec row reads "(Copilot adoption to review)" in place of "(zero usage, active in M365)"'
                Master = $masterRowCategories[1]
                Now = 'Copilot At Risk (Copilot adoption to review)' }
            @{ Difference = '2026-11-09: the TIER list reclaim line (now in the TIER 2 list, the card''s tier) counts "(1 accounts)" (the shared row builder)'
                Master = $reclaimLine
                Now = "    Copilot reclaim (no use in the report period) : ${euro}312.00  (1 accounts)"
                Txt = $true }
            @{ Difference = 'finding 31: the Identified waste line of the Reclaim population'
                Master = $reclaimLine
                Now = "    Copilot reclaim (no use in the report period) : ${euro}312.00  (1 users)"
                Txt = $true }
            @{ Difference = 'I3-5 (2) + 2026-11-09: the TIER list .txt line reads "Copilot at risk (Copilot adoption to review)" and, the card booking 0, is the count-only review line that names the residual'
                Master = $atRiskLine
                Now = "    Copilot at risk (Copilot adoption to review) : 1 accounts (review -- booked savings, if any, are on this tier's 'Savings from other findings' line)"
                Txt = $true }
            @{ Difference = 'I3-5 (3) + 2026-11-09: the Identified waste .txt line reads the same neutral label, count-only, without the "[advisory -- not in subtotal]" tail'
                Master = $atRiskLine
                Now = "    Copilot at risk (Copilot adoption to review) : 1 users (review -- booked savings, if any, are on the Tier 2 'Savings from other findings' line)"
                Txt = $true }
        )
        $expectedCategories = [System.Collections.Generic.List[string]]::new([string[]]$masterRowCategories)
        $expectedTxt = [System.Collections.Generic.List[string]]::new([string[]]$masterTxtLines)
        foreach ($difference in $permitted) {
            if ($difference.ContainsKey('Txt')) {
                # the FIRST line still equal to master's literal (master's two at-risk lines are identical, so each difference takes the next one that is still master's)
                $at = $expectedTxt.IndexOf($difference.Master)
                $at | Should -BeGreaterOrEqual 0 -Because "master's literal still holds a line for: $($difference.Difference)"
                $expectedTxt[$at] = $difference.Now
            }
            else {
                $at = $expectedCategories.IndexOf($difference.Master)
                $at | Should -BeGreaterOrEqual 0 -Because "master's literal holds the category for: $($difference.Difference)"
                $expectedCategories[$at] = $difference.Now
            }
            $difference.Now | Should -Not -BeExactly $difference.Master -Because "non-vacuity: $($difference.Difference)"
        }
        $output = New-CpaOutput -Rows $script:cpaThree -Stamp 'CPAUNR3'
        # Both Copilot rows sit in the Tier 2 section since 2026-11-09 (the rows follow the card's tier; 100's cards are all Tier 2); file order is unchanged.
        $tier1Copilot = @($output.Summary | Where-Object { $_.Tier -in @('Tier 1', 'Tier 2') -and $_.Category -like 'Copilot *' })
        ($tier1Copilot.Category -join "`n") | Should -BeExactly ($expectedCategories -join "`n")
        @($tier1Copilot | Where-Object { $_.Category -like 'Copilot Reclaim*' })[0].Tier | Should -Be 'Tier 2' -Because '100''s reclaim card is Tier 2 in the scenario code'
        @($tier1Copilot | Where-Object { $_.Category -like 'Copilot At Risk*' })[0].Tier | Should -Be 'Tier 2'
        @($tier1Copilot | Where-Object { $_.Category -like 'Copilot At Risk*' })[0].Users | Should -Be 1
        $actualTxt = @($output.Lines | Where-Object { $_ -match '^\s+Copilot (reclaim|at risk) ' })
        $actualTxt.Count | Should -Be 4 -Because 'non-vacuity: both cost lists were found, two lines each'
        ($actualTxt -join "`n") | Should -BeExactly ($expectedTxt -join "`n")
    }

    # ---- the .txt twins ----
    It '.txt Measured: the audit lines follow the Copilot Studio line and precede the Reclaim line, each with its count and one clause' {
        $output = New-CpaOutput -Rows $script:cpaRows -AuditArgs @{ CopilotAuditState = 'Measured'; CopilotAuditWindow = 'in the last 90 days' } -Stamp 'CPAMEAS'
        $studio = @($output.Block | Where-Object { $_ -like '*Copilot Studio*' })
        $studio.Count | Should -Be 1
        $at = [array]::IndexOf($output.Block, $studio[0])
        (@($output.Block[($at + 1)..($at + 5)]) -join "`n") | Should -BeExactly ((@(
                    '  +-- Audit log                   : measured in the last 90 days'
                    '  +-- Holders, no active day      : 1 <- a measured zero: no Copilot interaction in the window'
                    '  +-- Holders, 1-2 active days    : 2 <- Copilot interactions dated on 1-2 days'
                    '  +-- Holders, 3 or more active days : 2 <- Copilot interactions dated on 3 or more days'
                    "  +-- Holders, usage unread       : 2 <- the log could not date every interaction, the holder's count could not be read, or the holder is a guest, whose zero is not read"
                ) -join "`n"))
        $output.Block[$at + 6] | Should -BeLike '  Reclaim savings*' -Because 'the audit lines are tree lines: they sit with the tree, above the two summary lines'
        $output.Block.Count | Should -Be 15
    }

    It '.txt Observed (<Reason>): the state line and the two audit lines follow the Copilot Studio line' -ForEach @(
        @{ Reason = 'period incomplete'
            Lines = @(
                '  +-- Audit log                   : observed (period incomplete)'
                '  +-- Holders, activity observed  : 5 <- Copilot interactions in the collected portions of the window, no day range asserted'
                '  +-- Holders, usage unread       : 2 <- no Copilot interaction recorded in the collected portions of the window (not a measured zero), or an unread count') }
        @{ Reason = 'coverage not confirmed'
            Lines = @(
                '  +-- Audit log                   : observed (coverage not confirmed)'
                '  +-- Holders, activity observed  : 5 <- Copilot interactions in the window, coverage not confirmed, no day range asserted'
                '  +-- Holders, usage unread       : 2 <- no Copilot interaction recorded in the window, coverage not confirmed (not a measured zero), or an unread count') }
    ) {
        $output = New-CpaOutput -Rows $script:cpaRows -AuditArgs @{ CopilotAuditState = 'Observed'; CopilotAuditReason = $Reason; CopilotAuditWindow = 'in the last 90 days' } -Stamp "CPAOBS$($Reason.Length)"
        $studio = @($output.Block | Where-Object { $_ -like '*Copilot Studio*' })
        $at = [array]::IndexOf($output.Block, $studio[0])
        (@($output.Block[($at + 1)..($at + 3)]) -join "`n") | Should -BeExactly ($Lines -join "`n")
        $output.Block[$at + 4] | Should -BeLike '  Reclaim savings*'
        @($output.Block | Where-Object { $_ -match 'active day' }).Count | Should -Be 0 -Because 'no Measured bucket in the Observed state'
    }

    It '.txt notes -- <Name>: only the Measured "no active day" note claims a measured zero; the Observed usage-unread note is a log reading ("not a measured zero") and no other bucket note asserts an absence' -ForEach @(
        @{ Name = 'Measured'; AuditArgs = @{ CopilotAuditState = 'Measured'; CopilotAuditWindow = 'in the last 90 days' } }
        @{ Name = 'Observed (period incomplete)'; AuditArgs = @{ CopilotAuditState = 'Observed'; CopilotAuditReason = 'period incomplete' } }
        @{ Name = 'Observed (coverage not confirmed)'; AuditArgs = @{ CopilotAuditState = 'Observed'; CopilotAuditReason = 'coverage not confirmed' } }
    ) {
        $output = New-CpaOutput -Rows $script:cpaRows -AuditArgs $AuditArgs -Stamp "CPANOTE$($Name.Length)"
        $notes = [ordered]@{}
        foreach ($line in @($output.Block | Where-Object { $_ -match '^  \+-- Holders, ' })) {
            $parts = $line -split ' <- ', 2
            $parts.Count | Should -Be 2 -Because "'$line' has a note"
            $labelText = ($parts[0] -replace '^  \+-- ', '') -replace '\s*:\s*\d+\s*$', ''
            $notes[$labelText] = $parts[1]
        }
        $notes.Count | Should -BeGreaterThan 1 -Because 'non-vacuity: the bucket notes were found'
        foreach ($label in $notes.Keys) {
            $note = $notes[$label]
            if ($label -ceq 'Holders, no active day') {
                $note | Should -BeLike 'a measured zero:*' -Because 'a stamped 0 exists only when the absence predicate holds (complete read, coverage confirmed), so this bucket may say so'
            }
            else {
                $note | Should -Not -Match '(?<!not a )measured zero' -Because "'$label' does not rest on a measured zero"
                $note | Should -Not -Match '^no Copilot interaction in ' -Because "'$label' must not assert an absence the state cannot establish"
                $note | Should -Not -Match '(?i)\bnone\b|\bnever\b' -Because "'$label' names no absence"
            }
        }
        if ($Name -like 'Observed*') {
            $notes['Holders, usage unread'] | Should -BeLike 'no Copilot interaction recorded in *(not a measured zero), or an unread count' -Because 'the Observed usage-unread note says what the log held and that it is not a measured zero'
        }
    }

    It '.txt twin, same gate as the CSV rows -- <Name>: the lines exist exactly when the rows do, and each line''s count is its row''s count' -ForEach @(
        @{ Name = 'Unread'; AuditArgs = @{}; Rows = 0; Lines = 0 }
        @{ Name = 'Measured'; AuditArgs = @{ CopilotAuditState = 'Measured'; CopilotAuditWindow = 'in the last 90 days' }; Rows = 5; Lines = 5 }
        @{ Name = 'Observed'; AuditArgs = @{ CopilotAuditState = 'Observed'; CopilotAuditReason = 'period incomplete' }; Rows = 3; Lines = 3 }
    ) {
        $output = New-CpaOutput -Rows $script:cpaRows -AuditArgs $AuditArgs -Stamp "CPAGATE$Name"
        $auditRows = @(Get-CpTier $output.Summary | Where-Object { $_.Category -match '^Copilot audit log|^Copilot holders with' })
        $auditRows.Count | Should -Be $Rows
        $auditLines = @($output.Block | Where-Object { $_ -match '^  \+-- (Audit log|Holders, )' })
        $auditLines.Count | Should -Be $Lines
        # The bucket rows (every audit row but the state row) and the bucket lines (every audit line but the state line) pair up in order, count for count.
        $bucketRows = @($auditRows | Where-Object { $_.Category -notmatch '^Copilot audit log' })
        $bucketLines = @($auditLines | Where-Object { $_ -notmatch '^  \+-- Audit log' })
        $bucketLines.Count | Should -Be $bucketRows.Count
        for ($i = 0; $i -lt $bucketRows.Count; $i++) {
            $bucketLines[$i] | Should -Match ":\s*$($bucketRows[$i].Users) <- " -Because "line $($i + 1) is the count of '$($bucketRows[$i].Category)'"
        }
    }

    It '.txt twin: the audit lines use the block''s label column (the colon at the same place), a longer label keeps one space before it' {
        $output = New-CpaOutput -Rows $script:cpaRows -AuditArgs @{ CopilotAuditState = 'Measured'; CopilotAuditWindow = 'in the last 90 days' } -Stamp 'CPAALIGN'
        $studio = @($output.Block | Where-Object { $_ -like '*Copilot Studio*' })[0]
        $column = $studio.IndexOf(':')
        $column | Should -Be 34 -Because 'non-vacuity: the block''s own column'
        $auditLines = @($output.Block | Where-Object { $_ -match '^  \+-- (Audit log|Holders, )' })
        $auditLines.Count | Should -Be 5
        foreach ($line in $auditLines) {
            $label = ($line -replace '^  \+-- ', '') -replace '\s*:.*$', ''
            if ($label.Length -lt 28) { $line.IndexOf(':') | Should -Be $column -Because "'$label' is padded to the block's column" }
            else { $line | Should -Match ([regex]::Escape($label) + ' : ') -Because "'$label' is longer than the column and keeps one space before the colon" }
        }
    }

    # ---- the signature and the column names ----
    It 'both generators declare -CopilotAuditState, -CopilotAuditReason and -CopilotAuditWindow as strings defaulting to Unread, blank and blank' {
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path "$PSScriptRoot\..\modules\SummaryEngine.psm1").Path, [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0
        $expected = [ordered]@{ CopilotAuditState = 'Unread'; CopilotAuditReason = ''; CopilotAuditWindow = '' }
        foreach ($functionName in 'Build-ExecutiveSummary', 'Export-OptimizationSummaryText') {
            $definition = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $functionName }, $true))
            $definition.Count | Should -Be 1 -Because $functionName
            foreach ($parameterName in $expected.Keys) {
                $parameterAst = @($definition[0].Body.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq $parameterName })
                $parameterAst.Count | Should -Be 1 -Because "$functionName declares -$parameterName"
                $parameterAst[0].StaticType | Should -Be ([string]) -Because "$functionName -$parameterName is a string, never a bool"
                $parameterAst[0].DefaultValue | Should -BeOfType ([System.Management.Automation.Language.StringConstantExpressionAst])
                $parameterAst[0].DefaultValue.Value | Should -BeExactly $expected[$parameterName] -Because "$functionName -$parameterName defaults to '$($expected[$parameterName])'"
            }
        }
    }

    It 'reads the columns Build-UserRow writes: a real Copilot holder row lands in the 1-2 day bucket (Measured) and the activity-observed bucket (Observed)' {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'real@contoso.com'
        $ctx.DisplayName = 'Real'
        $ctx.CaPolicies = ''
        $ctx.RiskPolicies = ''
        $ctx.MdoPolicyCoverage = ''
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot')
        $ctx.AnnualCost = 717.00
        $ctx.CopilotInteractions = 12
        $ctx.CopilotDaysActive = 2
        $rec = [Recommendation]::new()
        $rec.Tag = 'COPILOT_ACTIVE'
        $rec.Category = 'Copilot Active'
        $rec.Text = 'Microsoft 365 Copilot license assigned, active in: Teams.'
        $rec.Savings = 0
        $rec.Confidence = 'High'
        $rec.Tier = 2
        $rec.Priority = 100
        $row = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory $rec.Category -SkuInventoryData @{}
        $row.PSObject.Properties['Copilot Days Active'] | Should -Not -BeNullOrEmpty -Because 'the writer''s column name is the reader''s'
        $row.'Copilot Days Active' | Should -Be 2
        $row.'Copilot Interactions' | Should -Be 12
        $measured = Build-ExecutiveSummary -UserRows @($row) -SkuInventoryData @{} -CopilotAuditState 'Measured' -CopilotAuditWindow 'in the last 90 days'
        @(Get-CpRow $measured 'Copilot holders with 1-2 active days')[0].Users | Should -Be 1
        @(Get-CpRow $measured 'Copilot holders with usage unread')[0].Users | Should -Be 0 -Because 'a column the reader could not find would leave every holder here'
        $observed = Build-ExecutiveSummary -UserRows @($row) -SkuInventoryData @{} -CopilotAuditState 'Observed' -CopilotAuditReason 'period incomplete'
        @(Get-CpRow $observed 'Copilot holders with activity observed (period incomplete)')[0].Users | Should -Be 1
        @(Get-CpRow $observed 'Copilot holders with usage unread')[0].Users | Should -Be 0
    }
}

# ════════════════════════════════════════════════════════════════
# CSV / .txt narrative consistency -- final-review fix wave (2026-07-20)
# ════════════════════════════════════════════════════════════════
# Task A6c fixed four money-display defects in Build-ExecutiveSummary (the exec CSV) but
# Export-OptimizationSummaryText (the .txt narrative, same file) re-derives the same
# figures through separate local variables -- three of the four disagreed between CSV
# and the customer Word doc (M365-AssessmentDoc.ps1 regex-parses the .txt). This block
# pins CSV/.txt agreement structurally so the two can never silently drift again.

Describe 'CSV / .txt narrative consistency -- final-review fix wave' {

    BeforeAll {
        function Get-TxtCurrencyAmount {
            param([string]$Content, [string]$LabelPattern)
            if ($Content -match "$LabelPattern\s*:\s*.(\d+)[.,](\d{2})") {
                return (ConvertTo-StableDecimal "$($Matches[1]).$($Matches[2])")
            }
            throw "Label pattern not found in .txt content: $LabelPattern"
        }

        $script:consistencyRows = @(
            # (a) Teams Standalone Shelfware primary user with Savings -- must join Tier 1
            # in BOTH the CSV and the .txt (twin of finding #14).
            (New-MockUserRow -UPN 'tss@c.com'    -AnnualCost 100 -Savings 100 -Category 'Teams Standalone Shelfware' -Tags 'TEAMS_STANDALONE_SHELFWARE')
            # (b) Device Account Review + Intune Device Reclaim users -- the Device-Account line
            # must sum BOTH categories in the .txt, matching the CSV row exactly (finding #12).
            (New-MockUserRow -UPN 'dev@c.com'    -AnnualCost 80  -Savings 80  -Category 'Device Account Review' -Tags 'DEVICE_ACCOUNT')
            (New-MockUserRow -UPN 'intune@c.com' -AnnualCost 40  -Savings 40  -Category 'Intune Device Reclaim' -Tags 'INTUNE_DEVICE_STALE')
            # (c) COPILOT_WATCHLIST-tagged user whose real, already-counted-elsewhere money
            # comes from a DIFFERENT primary category (Admin Review) -- reproduces the old bug
            # where the .txt's tagSavings(@('COPILOT_WATCHLIST')) rendered this Admin Review
            # money a SECOND time as "Watchlist at-risk spend", even though COPILOT_WATCHLIST
            # itself is unconditionally Savings=0.
            (New-MockUserRow -UPN 'watch@c.com'  -AnnualCost 75  -Savings 75  -Category 'Admin Review' -Tags 'ADMIN_REVIEW;COPILOT_WATCHLIST')
        )
        $script:consistencySummary = Build-ExecutiveSummary -UserRows $script:consistencyRows -SkuInventoryData @{}
        $script:consistencyOutPath = Export-OptimizationSummaryText -UserRows $script:consistencyRows -SummaryRows $script:consistencySummary -OutputFolder $TestDrive -Timestamp 'TXTSYNC01'
        $script:consistencyContent = Get-Content $script:consistencyOutPath -Raw
    }

    It 'txt Tier 1 Subtotal equals the CSV TIER 1 SUBTOTAL amount' {
        $csvTier1 = ($script:consistencySummary | Where-Object { $_.Category -eq 'TIER 1 SUBTOTAL' }).'Annual Amount (EUR)'
        $txtTier1 = Get-TxtCurrencyAmount -Content $script:consistencyContent -LabelPattern 'Tier 1 Subtotal'
        $csvTier1 | Should -Be 100 -Because 'only the Teams Standalone Shelfware row is a Tier-1 category in this fixture'
        $txtTier1 | Should -Be $csvTier1
    }

    It 'txt Tier 2 Subtotal equals the CSV TIER 2 SUBTOTAL amount' {
        $csvTier2 = ($script:consistencySummary | Where-Object { $_.Category -eq 'TIER 2 SUBTOTAL' }).'Annual Amount (EUR)'
        $txtTier2 = Get-TxtCurrencyAmount -Content $script:consistencyContent -LabelPattern 'Tier 2 Subtotal'
        $csvTier2 | Should -Be 195 -Because 'Device Account Review (80) + Intune Device Reclaim (40) + Admin Review (75), none of which are Tier-1 categories'
        $txtTier2 | Should -Be $csvTier2
    }

    It 'txt Device-Account line amount equals the CSV Device Account / Stale Intune row Amount' {
        $csvDeviceRow = $script:consistencySummary | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Device Account*Stale Intune*' }
        $csvDeviceRow | Should -Not -BeNullOrEmpty
        # 2026-11-09: 028's DEVICE_ACCOUNT card books 0 (the scenario never assigns Savings) and routes 'info', so the 80 on
        # that fixture row is a co-fired finding's money and sits on the Tier 2 residual line; the row books the 226 half.
        $csvDeviceRow.'Annual Amount (EUR)' | Should -Be 40 -Because 'Intune Device Reclaim (40); the Device Account Review primary is review-only, its 80 is the residual line''s'
        $txtDevice = Get-TxtCurrencyAmount -Content $script:consistencyContent -LabelPattern 'Device account / Stale Intune device reclaim'
        $txtDevice | Should -Be $csvDeviceRow.'Annual Amount (EUR)'
        $script:consistencyContent | Should -Match 'Device account / Stale Intune device reclaim\s*:\s*.\d+[.,]\d{2}\s*\(2 accounts\)'
        $residual = @($script:consistencySummary | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Savings from other findings on review-only accounts*' })
        $residual.Count | Should -Be 1
        (ConvertTo-StableDecimal $residual[0].'Annual Amount (EUR)') | Should -Be ([decimal]155) -Because 'the Device Account Review 80 and the Admin Review 75 are review-only primaries'' co-fired money'
        $txtResidual = Get-TxtCurrencyAmount -Content $script:consistencyContent -LabelPattern 'Savings from other findings on review-only accounts'
        $txtResidual | Should -Be ([decimal]155)
    }

    It 'txt Watchlist line carries no EUR amount (COPILOT_WATCHLIST is unconditionally Savings=0, matching the CSV row)' {
        # Matches the COPILOT RECLAIM PIPELINE summary line specifically (distinct from the
        # "+-- WATCHLIST (at risk)" per-item breakdown line a few lines above it).
        $watchMatch = [regex]::Match($script:consistencyContent, '(?im)^\s*Watchlist \(at risk\)\s*:.*$')
        $watchMatch.Success | Should -BeTrue
        $watchLine = $watchMatch.Value
        $watchLine | Should -Not -Match '\d[.,]\d{2}' -Because 'no currency amount should ever be rendered on this line -- it would always be someone else''s (already-counted) money'
        $watchLine | Should -Match '\b1 users?\b'
    }
}

# ════════════════════════════════════════════════════════════════
# PR A (2026-07-24): .txt "Other savings" reconciliation line
# ════════════════════════════════════════════════════════════════
# Build-ExecutiveSummary emits an OTHER SAVINGS row (PR #27) so Tier 1 + Tier 2 + Other +
# Pool reconciles exactly to the Estimated Optimization Potential headline -- but the .txt
# narrative had no equivalent line, so its visible subtotals did not reconcile for a reader
# auditing the .txt alone. This pins the new .txt line against the CSV's own OTHER SAVINGS
# amount (same idiom as the "CSV / .txt narrative consistency" block above).

Describe 'Export-OptimizationSummaryText -- Other savings reconciliation line (PR A)' {

    It 'txt "Other savings" line equals the CSV OTHER SAVINGS amount for a Tier-3-primary user with secondary reclaim' {
        $rows = @(
            (New-MockUserRow -UPN 'other@c.com' -AnnualCost 150 -Savings 150 -Category 'Compliance Gap' -Tags 'COMPLIANCE_GAP;RISK_CA_COMPLIANCE')
        )
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $outPath = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -OutputFolder $TestDrive -Timestamp 'OTHERSAV01'
        $content = Get-Content $outPath -Raw

        $csvOtherRow = $summary | Where-Object { $_.Category -like 'OTHER SAVINGS*' }
        $csvOtherRow | Should -Not -BeNullOrEmpty
        $csvOtherRow.'Annual Amount (EUR)' | Should -Be 150 -Because 'Compliance Gap is neither a Tier-1 nor Tier-2 category, so its whole savings falls to OTHER SAVINGS'

        $content | Should -Match 'Other savings'
        if ($content -match 'Other savings[^:]*:\s*.(\d+)[.,](\d{2})') {
            $txtOther = (ConvertTo-StableDecimal "$($Matches[1]).$($Matches[2])")
        } else {
            throw "'Other savings' line not found in the expected EUR N,NN format"
        }
        $txtOther | Should -Be $csvOtherRow.'Annual Amount (EUR)'
    }

    It 'txt "Other savings" line does not render when there is nothing to reconcile (clean tenant, no spurious line)' {
        $rows = @((New-MockUserRow -UPN 'clean@c.com' -Category 'No Findings'))
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $outPath = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -OutputFolder $TestDrive -Timestamp 'OTHERSAV02'
        $content = Get-Content $outPath -Raw
        $content | Should -Not -Match 'Other savings'
    }

    # Fix wave 1 (review findings 1+2): the two tests above both omit -SubscribedSkus from
    # BOTH generator calls, so the pool loop in each short-circuits over an empty array and
    # never runs -- they only ever exercised the tier-category exclusion sets, never the pool
    # handling the "Other savings" figure is supposed to stay independent of. These two tests
    # pass a REAL -SubscribedSkus fixture with genuine unassigned-seat pool waste to exercise
    # that path, and prove the .txt figure no longer depends on the optional parameter at all.

    It 'txt "Other savings" line equals the CSV OTHER SAVINGS amount when the pool loop has real unassigned-seat waste (exercises the pool path, not the empty-array short-circuit)' {
        $rows = @(
            (New-MockUserRow -UPN 'other2@c.com' -AnnualCost 150 -Savings 150 -Category 'Compliance Gap' -Tags 'COMPLIANCE_GAP;RISK_CA_COMPLIANCE')
        )
        $sku = New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 100 -Consumed 80
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory @($sku)) -SubscribedSkus @($sku)

        $csvOtherRow = $summary | Where-Object { $_.Category -like 'OTHER SAVINGS*' }
        $csvOtherRow | Should -Not -BeNullOrEmpty
        $csvOtherRow.'Annual Amount (EUR)' | Should -Be 150 -Because 'Compliance Gap is neither Tier 1 nor Tier 2, so its whole savings falls to OTHER SAVINGS'

        # Confirms the fixture genuinely produces pool waste -- guards against this test
        # silently degrading back into the empty-array short-circuit it exists to avoid.
        $poolRow = $summary | Where-Object { $_.Tier -eq 'Pool' -and $_.Category -eq 'POOL WASTE TOTAL' }
        $poolRow | Should -Not -BeNullOrEmpty
        $poolRow.'Annual Amount (EUR)' | Should -BeGreaterThan 0 -Because 'SPE_E3 has 20 unassigned seats at a real list price'

        $outPath = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -SkuInventoryData (New-PaidInventory @($sku)) -SubscribedSkus @($sku) -OutputFolder $TestDrive -Timestamp 'OTHERSAV03'
        $content = Get-Content $outPath -Raw
        if ($content -match 'Other savings[^:]*:\s*.(\d+)[.,](\d{2})') {
            $txtOther = (ConvertTo-StableDecimal "$($Matches[1]).$($Matches[2])")
        } else {
            throw "'Other savings' line not found in the expected EUR N,NN format"
        }
        $txtOther | Should -Be $csvOtherRow.'Annual Amount (EUR)'
    }

    It 'txt "Other savings" amount is independent of -SubscribedSkus -- omitting it from the .txt call produces the SAME figure as passing the real pool fixture' {
        $rows = @(
            (New-MockUserRow -UPN 'other3@c.com' -AnnualCost 150 -Savings 150 -Category 'Compliance Gap' -Tags 'COMPLIANCE_GAP;RISK_CA_COMPLIANCE')
        )
        $sku = New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 100 -Consumed 80
        # SummaryRows genuinely carries real pool waste (built WITH the fixture) -- this is
        # what an actual audit run's SummaryRows looks like regardless of what the .txt call
        # below receives.
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory @($sku)) -SubscribedSkus @($sku)

        # Correct production call: -SubscribedSkus passed identically to both generators.
        $outPathWith = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -SkuInventoryData (New-PaidInventory @($sku)) -SubscribedSkus @($sku) -OutputFolder $TestDrive -Timestamp 'OTHERSAV04A'
        $contentWith = Get-Content $outPathWith -Raw
        if ($contentWith -match 'Other savings[^:]*:\s*.(\d+)[.,](\d{2})') {
            $txtOtherWith = (ConvertTo-StableDecimal "$($Matches[1]).$($Matches[2])")
        } else {
            throw "'Other savings' line not found in the expected EUR N,NN format (with -SubscribedSkus)"
        }

        # -SubscribedSkus OMITTED from the .txt call -- the exact unenforced-invariant gap
        # this fix closes. Pre-fix, this silently produced a WRONG pool-inflated figure
        # instead of an absent one. Post-fix the .txt total is summed directly from
        # $UserRows, so it must not depend on this parameter at all.
        $outPathWithout = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -OutputFolder $TestDrive -Timestamp 'OTHERSAV04B'
        $contentWithout = Get-Content $outPathWithout -Raw
        if ($contentWithout -match 'Other savings[^:]*:\s*.(\d+)[.,](\d{2})') {
            $txtOtherWithout = (ConvertTo-StableDecimal "$($Matches[1]).$($Matches[2])")
        } else {
            throw "'Other savings' line not found in the expected EUR N,NN format (without -SubscribedSkus)"
        }

        $txtOtherWithout | Should -Be $txtOtherWith -Because 'the .txt total must be summed directly from $UserRows, independent of the optional pool parameter'
        $txtOtherWithout | Should -Be 150
    }
}

# ════════════════════════════════════════════════════════════════
# PR A (2026-07-24): honest add-on / frontline-descriptor labels
# ════════════════════════════════════════════════════════════════
# The Tier-1 shelfware row's parenthetical named only Visio/Project/PBI Pro, but standalone
# Audio Conferencing (MCOMEETADV) reclaims have landed in this same row since PR #113 item C
# -- the old label lied by omission. The Frontline-downgrade descriptor separately overstated
# the population as strictly "mailbox under 2 GB", when the count also includes blocked and
# review-only cases.

Describe 'Build-ExecutiveSummary -- Unused Premium Add-Ons label names Audio Conf (PR A)' {
    It 'the shelfware row (Tier 2 since 2026-11-09) label reads "(Visio/Project/PBI/Audio Conf)", not the old "(Visio/Project/PBI Pro)"' {
        $rows = @((New-MockUserRow -UPN 'sw@c.com' -Category 'Shelfware' -Tags 'INACTIVE_ADDON' -Savings 50 -AnnualCost 50))
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $row = $summary | Where-Object { $_.Category -like 'Unused Premium Add-Ons*' }
        $row | Should -Not -BeNullOrEmpty
        $row.Category | Should -Be 'Unused Premium Add-Ons (Visio/Project/PBI/Audio Conf)' -Because 'standalone MCOMEETADV reclaims land in this row since PR #113 item C -- the old parenthetical omitted Audio Conf'
    }
}

Describe 'Export-OptimizationSummaryText -- Frontline downgrade descriptor no longer overstates the count (PR A)' {
    It 'E1/Basic -> Frontline F3/F1 descriptor reads the new wording, not the old "mailbox under 2 GB" qualifier' {
        $rows = @((New-MockUserRow -UPN 'fd@c.com' -Category 'Frontline Downgrade' -Tags 'FRONTLINE_DOWNGRADE' -Savings 40 -AnnualCost 40))
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $outPath = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -OutputFolder $TestDrive -Timestamp 'FRONTDESC01'
        $content = Get-Content $outPath -Raw
        $content | Should -Match 'E1/Basic -> Frontline F3/F1\s*:\s*\d+\s*<-\s*web/mobile-only E1/Basic holders -- count includes blocked and review-only cases'
        $content | Should -Not -Match 'E1 or Business Basic, web/mobile only, mailbox under 2 GB'
    }
}

# ════════════════════════════════════════════════════════════════
# Subscription alerts -- no fabricated day counts, no zero-seat noise
# ════════════════════════════════════════════════════════════════

Describe 'Subscription alerts -- no fabricated day counts, no zero-seat noise' {
    BeforeAll {
        # A single 'No Findings' row -- these tests only exercise the Sub-tier rows, which
        # are independent of per-user data, but UserRows is a mandatory non-empty array.
        $script:emptyUserRows = @(New-MockUserRow -Category 'No Findings')
    }

    It 'Build-ExecutiveSummary suppresses a non-Enabled sub with zero assigned seats (nothing actionable)' {
        # Suspended/LockedOut subs never carry a NextLifecycle date (SkuInventory.psm1's
        # Add-SubscriptionToLifecycleMap only aggregates it for active-status subs). With
        # zero users assigned there is nothing to act on -- this must not surface at all.
        $skuData = @{
            LkpSubscription = @{
                'TEAMS_PREMIUM_DEPT' = @{ Status = 'Suspended'; NextLifecycle = $null; IsTrial = $false }
            }
        }
        $subscribedSkus = @(New-MockSubscribedSku -SkuPartNumber 'TEAMS_PREMIUM_DEPT' -Enabled 0 -Warning 0 -Consumed 0)
        $result = Build-ExecutiveSummary -UserRows $script:emptyUserRows -SkuInventoryData $skuData -SubscribedSkus $subscribedSkus
        ($result | Where-Object { $_.Tier -eq 'Sub' }) | Should -BeNullOrEmpty
    }

    It 'Build-ExecutiveSummary keeps a LockedOut sub WITH assigned seats, without a fabricated day count' {
        $skuData = @{
            LkpSubscription = @{
                'SPE_E3' = @{ Status = 'LockedOut'; NextLifecycle = $null; IsTrial = $false }
            }
        }
        $subscribedSkus = @(New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 0 -Warning 0 -Consumed 22)
        $result = Build-ExecutiveSummary -UserRows $script:emptyUserRows -SkuInventoryData $skuData -SubscribedSkus $subscribedSkus
        $subRow = $result | Where-Object { $_.Tier -eq 'Sub' }
        $subRow | Should -Not -BeNullOrEmpty
        $subRow.'Annual Amount (EUR)' | Should -Be 'LockedOut'
        $subRow.'Pct of Spend' | Should -Be 'N/A'
        $subRow.Users | Should -Be '22/0'
    }

    It 'Build-ExecutiveSummary still shows a real day count for an Enabled sub renewing soon (regression: known-date path unaffected)' {
        $skuData = @{
            LkpSubscription = @{
                'O365_BUSINESS_PREMIUM' = @{ Status = 'Enabled'; NextLifecycle = (Get-Date).AddDays(18).ToString('o'); IsTrial = $false }
            }
        }
        $subscribedSkus = @(New-MockSubscribedSku -SkuPartNumber 'O365_BUSINESS_PREMIUM' -Enabled 228 -Warning 0 -Consumed 207)
        $result = Build-ExecutiveSummary -UserRows $script:emptyUserRows -SkuInventoryData $skuData -SubscribedSkus $subscribedSkus
        $subRow = $result | Where-Object { $_.Tier -eq 'Sub' }
        $subRow.'Pct of Spend' | Should -Match '^\d+d$'
        $subRow.'Pct of Spend' | Should -Not -Be 'N/A'
    }

    It 'Export-OptimizationSummaryText suppresses a non-Enabled sub with zero assigned seats' {
        $skuData = @{
            LkpSubscription = @{
                'PROJECT_PLAN3_DEPT' = @{ Status = 'Suspended'; NextLifecycle = $null; IsTrial = $false }
            }
        }
        $subscribedSkus = @(New-MockSubscribedSku -SkuPartNumber 'PROJECT_PLAN3_DEPT' -Enabled 0 -Warning 0 -Consumed 0)
        $summary = Build-ExecutiveSummary -UserRows $script:emptyUserRows -SkuInventoryData @{}
        $outPath = Export-OptimizationSummaryText -UserRows $script:emptyUserRows -SummaryRows $summary `
            -OutputFolder $TestDrive -Timestamp 'SUBTEST01' -SkuInventoryData $skuData -SubscribedSkus $subscribedSkus
        $content = Get-Content $outPath -Raw
        # The static legend line ("SKUs in Warning/Suspended/LockedOut status are flagged...")
        # always mentions the word 'Suspended' -- assert on the actual per-SKU alert line
        # instead, which must not appear at all for a zero-seat suppressed subscription.
        $friendly = Resolve-SkuFriendlyName 'PROJECT_PLAN3_DEPT'
        $content | Should -Not -Match ([regex]::Escape("$friendly`: Suspended"))
    }

    It 'Export-OptimizationSummaryText surfaces a LockedOut sub WITH assigned seats using "no renewal date" wording, not a fabricated day count' {
        $skuData = @{
            LkpSubscription = @{
                'SPE_E3' = @{ Status = 'LockedOut'; NextLifecycle = $null; IsTrial = $false }
            }
        }
        $subscribedSkus = @(New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 0 -Warning 0 -Consumed 22)
        $summary = Build-ExecutiveSummary -UserRows $script:emptyUserRows -SkuInventoryData @{}
        $outPath = Export-OptimizationSummaryText -UserRows $script:emptyUserRows -SummaryRows $summary `
            -OutputFolder $TestDrive -Timestamp 'SUBTEST02' -SkuInventoryData $skuData -SubscribedSkus $subscribedSkus
        $content = Get-Content $outPath -Raw
        $content | Should -Match 'LockedOut, no renewal date \(22 users? assigned\)'
        $content | Should -Not -Match '999d remaining'
    }

    It 'Export-OptimizationSummaryText marks a trial subscription with "(Trial)", matching the CSV wording' {
        # Build-ExecutiveSummary already appends '(Trial)' to Status; the .txt narrative must
        # show the same fact for the same subscription -- CodeRabbit caught this diverging.
        $skuData = @{
            LkpSubscription = @{
                'FLOW_PER_USER' = @{ Status = 'Enabled'; NextLifecycle = (Get-Date).AddDays(11).ToString('o'); IsTrial = $true }
            }
        }
        $subscribedSkus = @(New-MockSubscribedSku -SkuPartNumber 'FLOW_PER_USER' -Enabled 4 -Warning 0 -Consumed 4)
        $summary = Build-ExecutiveSummary -UserRows $script:emptyUserRows -SkuInventoryData @{}
        $outPath = Export-OptimizationSummaryText -UserRows $script:emptyUserRows -SummaryRows $summary `
            -OutputFolder $TestDrive -Timestamp 'SUBTEST03' -SkuInventoryData $skuData -SubscribedSkus $subscribedSkus
        $content = Get-Content $outPath -Raw
        $content | Should -Match 'Enabled \(Trial\),\s*\d+d remaining'
    }

    It 'Export-OptimizationSummaryText words an overdue-but-Enabled subscription as "expired Nd ago", not "-Nd remaining"' {
        # A subscription can show Status='Enabled' with a NextLifecycle already in the past
        # (e.g. renewal processing lag) -- $daysLeft goes negative and still passes the <=90
        # filter. "-3d remaining" reads as nonsense; word it like the heatmap already does
        # for the same case ("expired Nd ago").
        $skuData = @{
            LkpSubscription = @{
                'SPE_E3' = @{ Status = 'Enabled'; NextLifecycle = (Get-Date).AddDays(-3).ToString('o'); IsTrial = $false }
            }
        }
        $subscribedSkus = @(New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 35 -Warning 0 -Consumed 35)
        $summary = Build-ExecutiveSummary -UserRows $script:emptyUserRows -SkuInventoryData @{}
        $outPath = Export-OptimizationSummaryText -UserRows $script:emptyUserRows -SummaryRows $summary `
            -OutputFolder $TestDrive -Timestamp 'SUBTEST04' -SkuInventoryData $skuData -SubscribedSkus $subscribedSkus
        $content = Get-Content $outPath -Raw
        $content | Should -Match 'Enabled, expired \d+d ago'
        $content | Should -Not -Match '-\d+d remaining'
    }

    It 'Build-ExecutiveSummary keeps the raw signed day count in the CSV (heatmap regex-parses this field -- do not reword it)' {
        # The CSV's 'Pct of Spend' column is a machine-readable field the heatmap re-derives
        # $days from via a strip-non-digit regex. Rewording it (e.g. "expired 3d") would drop
        # the leading '-' and silently flip the heatmap's sign interpretation.
        $skuData = @{
            LkpSubscription = @{
                'SPE_E3' = @{ Status = 'Enabled'; NextLifecycle = (Get-Date).AddDays(-3).ToString('o'); IsTrial = $false }
            }
        }
        $subscribedSkus = @(New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 35 -Warning 0 -Consumed 35)
        $result = Build-ExecutiveSummary -UserRows $script:emptyUserRows -SkuInventoryData $skuData -SubscribedSkus $subscribedSkus
        $subRow = $result | Where-Object { $_.Tier -eq 'Sub' }
        $subRow.'Pct of Spend' | Should -Match '^-\d+d$'
    }
}

# ================================================================
# Tag-based Users counting sweep (2026-07-13) -- primary-category-only
# counters chronically undercounted rows whose scenario priority is too
# low to win the primary slot (GUEST_REVIEW at 125 read 0 of 2 on a real
# run; BIZ_DOWNGRADE at 145 read 0 of 40). The Users column of demotable
# rows switches to $tagCount; MONEY columns and the Tier 1/2 subtotals
# stay primary-based (the reconciliation partition -- PR #27/#31 locks).
# ================================================================

Describe 'Exec summary tag-based Users sweep (demoted findings must be counted)' {

    It 'Guest row counts a GUEST_REVIEW user whose primary went to a higher-priority finding' {
        $rows = @(
            (New-MockUserRow -UPN 'guest1@ext.com' -UserType 'Guest' -AnnualCost 104 -Savings 104 -Category 'Dormant' -Tags 'DORMANT; GUEST_REVIEW')
            (New-MockUserRow -UPN 'guest2@ext.com' -UserType 'Guest' -AnnualCost 104 -Savings 104 -Category 'Stale Sign-In' -Tags 'STALE_SIGNIN; GUEST_REVIEW')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $guestRow = $result | Where-Object { $_.Category -eq 'Guest Users with Paid Licenses' }
        $guestRow.Users | Should -Be 2
    }

    It 'Guest row money stays primary-based (demoted user euros belong to their primary row)' {
        # The euros of a Dormant-primary guest are booked under Dormant -- the Guest row
        # showing them too would double-book across Tier 1 display rows.
        $rows = @(
            (New-MockUserRow -UPN 'guest1@ext.com' -UserType 'Guest' -AnnualCost 104 -Savings 104 -Category 'Dormant' -Tags 'DORMANT; GUEST_REVIEW')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $guestRow = $result | Where-Object { $_.Category -eq 'Guest Users with Paid Licenses' }
        $guestRow.Users | Should -Be 1
        (ConvertTo-StableDecimal $guestRow.'Annual Amount (EUR)') | Should -Be ([decimal]0)
        $dormantRow = $result | Where-Object { $_.Category -like 'Dormant Accounts*' }
        (ConvertTo-StableDecimal $dormantRow.'Annual Amount (EUR)') | Should -Be ([decimal]104)
    }

    It 'Business Downgrade row counts demoted BIZ_DOWNGRADE / BIZ_BASIC_REVIEW users' {
        $rows = @(
            (New-MockUserRow -UPN 'bd1@c.com' -AnnualCost 150 -Savings 70 -Category 'Security Gap' -Tags 'SECURITY_GAP; BIZ_DOWNGRADE')
            (New-MockUserRow -UPN 'bd2@c.com' -AnnualCost 150 -Savings 0 -Category 'Compliance Gap' -Tags 'CA_COMPLIANCE; BIZ_BASIC_REVIEW')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $bdRow = $result | Where-Object { $_.Category -like 'Business Standard to Basic*' }
        $bdRow.Users | Should -Be 2
    }

    It 'Business Premium Inversion row counts all 195 variants via tags (incl. demoted)' {
        $rows = @(
            (New-MockUserRow -UPN 'bpi@c.com' -AnnualCost 300 -Savings 50 -Category 'Security Gap' -Tags 'SECURITY_GAP; BIZ_PREMIUM_INVERSION')
            (New-MockUserRow -UPN 'ff@c.com' -AnnualCost 120 -Savings 30 -Category 'Frankenstein Suite' -Tags 'FRANKENSTEIN_FRONTLINE')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $bpiRow = $result | Where-Object { $_.Category -like 'Business Premium Inversion*' }
        $bpiRow.Users | Should -Be 2
    }

    It 'Teams Unbundling row counts demoted TEAMS_UNBUNDLING users' {
        $rows = @(
            (New-MockUserRow -UPN 'tu1@c.com' -AnnualCost 400 -Savings 88 -Category 'Teams Unbundling' -Tags 'TEAMS_UNBUNDLING')
            (New-MockUserRow -UPN 'tu2@c.com' -AnnualCost 400 -Savings 88 -Category 'Admin Review' -Tags 'ADMIN_REVIEW; TEAMS_UNBUNDLING')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $tuRow = $result | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Teams Unbundling*' }
        $tuRow.Users | Should -Be 2
    }

    It 'Device Account row counts INTUNE_DEVICE_STALE users its title always claimed (226 carries category Intune Device Reclaim)' {
        $rows = @(
            (New-MockUserRow -UPN 'kiosk@c.com' -AnnualCost 22 -Savings 0 -Category 'Device Account Review' -Tags 'DEVICE_ACCOUNT')
            (New-MockUserRow -UPN 'stale@c.com' -AnnualCost 22 -Savings 22 -Category 'Intune Device Reclaim' -Tags 'INTUNE_DEVICE_STALE')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $daRow = $result | Where-Object { $_.Category -like 'Device Account*' }
        $daRow.Users | Should -Be 2
        # Finding #12: Amount used to read catSavings('Device Account Review') ONLY --
        # 226's own euros book under category 'Intune Device Reclaim', so the row's title
        # claimed both reclaim types but the money column silently dropped 226's half.
        (ConvertTo-StableDecimal $daRow.'Annual Amount (EUR)') | Should -Be ([decimal]22) -Because '226 books its euros under Intune Device Reclaim, not Device Account Review'
    }

    It 'Emits a Teams Phone / Calling Plan row counting all 105/106 tags' {
        # B3: the Amount is the col-98 slice sum over the row's own four tags. tp2's 74 is
        # DORMANT money (a Tier-1 reclaim that co-fired with TEAMS_PHONE_RIGHTSIZE, which
        # booked nothing on that row) and must not print here.
        $rows = @(
            (New-MockUserRow -UPN 'tp1@c.com' -AnnualCost 104 -Savings 0 -Category 'Teams Phone Review' -Tags 'TEAMS_PHONE' -Breakdown '')
            (New-MockUserRow -UPN 'tp2@c.com' -AnnualCost 104 -Savings 74 -Category 'Dormant' -Tags 'DORMANT; TEAMS_PHONE_RIGHTSIZE' -Breakdown 'DORMANT=74.00')
            (New-MockUserRow -UPN 'tp3@c.com' -AnnualCost 250 -Savings 124 -Category 'Calling Plan Right-Sizing' -Tags 'PSTN_RIGHTSIZE' -Breakdown 'PSTN_RIGHTSIZE=124.00')
            (New-MockUserRow -UPN 'tp4@c.com' -AnnualCost 104 -Savings 104 -Category 'Teams Phone Review' -Tags 'CALLING_PLAN_SHELFWARE' -Breakdown 'CALLING_PLAN_SHELFWARE=104.00')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $tpRow = $result | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Teams Phone*' }
        $tpRow | Should -Not -BeNullOrEmpty
        $tpRow.Users | Should -Be 4
        # Money = the four tags' own slices (tp3 124 + tp4 104); tp2's DORMANT slice is not theirs
        (ConvertTo-StableDecimal $tpRow.'Annual Amount (EUR)') | Should -Be ([decimal]228)
    }

    It 'Admin-section Compliance Gap total counts demoted compliance tags' {
        $rows = @(
            (New-MockUserRow -UPN 'cg1@c.com' -AnnualCost 96 -Category 'Compliance Gap' -Tags 'RISK_CA_COMPLIANCE')
            (New-MockUserRow -UPN 'cg2@c.com' -AnnualCost 96 -Category 'Security Gap' -Tags 'SECURITY_GAP; RISK_CA_COMPLIANCE')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $cgRow = $result | Where-Object { $_.Tier -eq 'Admin' -and $_.Category -like 'Licensing Compliance Gap*' }
        $cgRow.Users | Should -Be 2
    }

    It 'Compliance Gap total keeps FRONTLINE_COMPLIANCE and CPC_PREREQUISITE holders (self-review catch)' {
        # 082/150 carry category 'Licensing Compliance Gap' under their OWN tags -- the old
        # catCount counted them via the category, so the tag list must include both.
        $rows = @(
            (New-MockUserRow -UPN 'fc@c.com' -AnnualCost 96 -Category 'Licensing Compliance Gap' -Tags 'FRONTLINE_COMPLIANCE')
            (New-MockUserRow -UPN 'cp@c.com' -AnnualCost 500 -Category 'Licensing Compliance Gap' -Tags 'CPC_PREREQUISITE')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $cgRow = $result | Where-Object { $_.Tier -eq 'Admin' -and $_.Category -like 'Licensing Compliance Gap*' }
        $cgRow.Users | Should -Be 2
    }

    It 'Compliance Gap total counts UNATTENDED_HUMAN_USE holders (EX-10, 2026-08-29)' {
        # 274-UnattendedRpaReview's compliance tag carries its OWN category ('Unattended
        # License Compliance'), so neither the pre-existing tag list nor a category count
        # picked it up -- the new finding was invisible in the exec summary. Count-only:
        # the tag books ComplianceCost 0 by design, so it must add users and no money.
        $rows = @(
            (New-MockUserRow -UPN 'ua1@c.com' -AnnualCost 1008 -Category 'Unattended License Compliance' -Tags 'UNATTENDED_HUMAN_USE')
            (New-MockUserRow -UPN 'ua2@c.com' -AnnualCost 96 -Category 'Dormant' -Tags 'DORMANT; UNATTENDED_HUMAN_USE')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $cgRow = $result | Where-Object { $_.Tier -eq 'Admin' -and $_.Category -like 'Licensing Compliance Gap*' }
        $cgRow | Should -Not -BeNullOrEmpty
        $cgRow.Users | Should -Be 2 -Because 'the tag index must see the demoted secondary carrier too'
        # COUNT-ONLY IS PART OF THE CONTRACT, so assert it. Without this the test still passes
        # if the tag starts contributing an amount -- and the only amount available on these
        # rows is the seat's annual COST, which is not a compliance investment and would be
        # money this finding never claimed. The two fixtures carry 1008 and 96 precisely so a
        # regression here cannot hide behind a zero.
        $cgRow.'Annual Amount (EUR)' | Should -BeNullOrEmpty -Because 'EX-10 books ComplianceCost 0: pricing the proper user subscription would be an invented figure'
    }

    It 'Export-OptimizationSummaryText surfaces UNATTENDED_HUMAN_USE too (CodeRabbit #230: the two surfaces must agree)' {
        # The .txt/Word LICENSING COMPLIANCE section derives from its OWN tag lists, so adding
        # the tag to the exec CSV alone left a tenant whose only compliance finding was
        # unattended use reading "Licensing check flags: 0 total" while the CSV reported the
        # user. Both the sub-line and the total are pinned; the non-vacuity control below
        # proves the section can print a zero, so a hard-coded "1" could not pass both.
        $rows = @(
            (New-MockUserRow -UPN 'ua1@c.com' -AnnualCost 1008 -Category 'Unattended License Compliance' -Tags 'UNATTENDED_HUMAN_USE')
        )
        $txt = Get-Content (Export-OptimizationSummaryText -UserRows $rows `
            -SummaryRows (Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}) `
            -OutputFolder $TestDrive -Timestamp 'UNATT01') -Raw
        $txt | Should -Match 'Unattended license in use\s*:\s*1' -Because 'the finding must be visible on its own line, not folded into a total'
        $txt | Should -Match 'Licensing check flags\s*:\s*1 total' -Because 'and it must reach the total the exec CSV already counts it in'

        $none = @( (New-MockUserRow -UPN 'x@c.com' -AnnualCost 96 -Category 'Dormant' -Tags 'DORMANT') )
        $txtNone = Get-Content (Export-OptimizationSummaryText -UserRows $none `
            -SummaryRows (Build-ExecutiveSummary -UserRows $none -SkuInventoryData @{}) `
            -OutputFolder $TestDrive -Timestamp 'UNATT02') -Raw
        $txtNone | Should -Match 'Unattended license in use\s*:\s*0' -Because 'non-vacuity: the line really tracks the tag rather than printing a constant'
        $txtNone | Should -Match 'Licensing check flags\s*:\s*0 total'
    }

    It 'UNATTENDED_COHOLD alone does NOT count as a compliance gap (only the compliance tag joins the row)' {
        # 274's hygiene tag is a Savings-0 Review observation, not a licensing gap -- the
        # discriminator that keeps the row from becoming "every unattended holder".
        $rows = @(
            (New-MockUserRow -UPN 'uc1@c.com' -AnnualCost 1008 -Category 'Unattended License Review' -Tags 'UNATTENDED_COHOLD')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $cgRow = $result | Where-Object { $_.Tier -eq 'Admin' -and $_.Category -like 'Licensing Compliance Gap*' }
        $cgRow | Should -Not -BeNullOrEmpty -Because 'Build-ExecutiveSummary emits this row unconditionally, so a zero here is a real measured zero'
        $cgRow.Users | Should -Be 0
    }

    It 'LICENSE_ERROR-only users count in License Assignment Errors, deliberately NOT in Duplicate Licenses' {
        # 281's LICENSE_ERROR shares the scenario-default 'Overlapping License' category, so
        # the old catCount incidentally counted a failed assignment as a "Duplicate License".
        # The tag switch makes the exclusion deliberate: the finding has its own Admin row.
        $rows = @(
            (New-MockUserRow -UPN 'err@c.com' -AnnualCost 96 -Category 'Overlapping License' -Tags 'LICENSE_ERROR')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $dupRow = $result | Where-Object { $_.Category -like 'Duplicate Licenses*' }
        $dupRow.Users | Should -Be 0
        $errRow = $result | Where-Object { $_.Category -like 'License Assignment Errors*' }
        $errRow.Users | Should -Be 1
    }

    It 'Tier 1 and Tier 2 subtotals stay primary-based when tags are demoted (reconciliation lock)' {
        # A Security-Gap-primary user carrying BIZ_DOWNGRADE must contribute savings to
        # neither tier subtotal via the Business Downgrade row -- only via OTHER SAVINGS.
        $rows = @(
            (New-MockUserRow -UPN 'bd1@c.com' -AnnualCost 150 -Savings 70 -Category 'Security Gap' -Tags 'SECURITY_GAP; BIZ_DOWNGRADE')
            (New-MockUserRow -UPN 'd1@c.com' -AnnualCost 104 -Savings 104 -Category 'Dormant' -Tags 'DORMANT')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $t1 = $result | Where-Object { $_.Category -eq 'TIER 1 SUBTOTAL' }
        (ConvertTo-StableDecimal $t1.'Annual Amount (EUR)') | Should -Be ([decimal]104)
        $potential = $result | Where-Object { $_.Category -eq 'Estimated Optimization Potential' }
        (ConvertTo-StableDecimal $potential.'Annual Amount (EUR)') | Should -Be ([decimal]174)
    }
}

# ================================================================
# Exec-summary display accuracy fixes (2026-07-20, verified findings #12/#13/#14/#3)
# ================================================================

Describe 'Windows License Waste row shows its savings amount (finding #13)' {
    It 'Windows License Waste is a money-showing Tier-2 peer, not blank like the Product section' {
        $rows = @(
            (New-MockUserRow -UPN 'ww@c.com' -AnnualCost 90 -Savings 90 -Category 'Windows License Waste' -Tags 'WINDOWS_WASTE')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $wwRow = $result | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Windows License Waste*' }
        $wwRow | Should -Not -BeNullOrEmpty
        $wwRow.Users | Should -Be 1
        (ConvertTo-StableDecimal $wwRow.'Annual Amount (EUR)') | Should -Be ([decimal]90)
    }
}

Describe 'Product section stays count-only by design (decision D7)' {
    It 'A Product-section row shows no Amount even when its underlying finding carries real savings' {
        # Contrast the Windows License Waste fix above: WINDOWS_WASTE was an ISOLATED
        # blank-amount gap among money-showing Tier-2 peers. The 'Product' section
        # (in Build-ExecutiveSummary) is a uniform, documented count-only convention (decision D7) --
        # this fixture proves the blank is deliberate (non-zero savings still renders
        # blank), not an artifact of an all-zero-savings fixture.
        $rows = @(
            (New-MockUserRow -UPN 'sa@c.com' -AnnualCost 60 -Savings 60 -Category 'Stale App Activation' -Tags 'STALE_ACTIVATION')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $saRow = $result | Where-Object { $_.Tier -eq 'Product' -and $_.Category -like 'Stale App Activation*' }
        $saRow | Should -Not -BeNullOrEmpty
        $saRow.Users | Should -Be 1
        $saRow.'Annual Amount (EUR)' | Should -BeNullOrEmpty -Because 'the Product section is documented count-only, even when real savings exist'
    }

    It 'the SharePoint row says what it counts: every holder of SharePoint Plan 2, a standalone license included (register item 48)' {
        $rows = @(
            (New-MockUserRow -UPN 'suite@c.com' -AnnualCost 476.04 -Category 'SharePoint Underutilization' -Tags 'SPO_PLAN_MISMATCH')
            (New-MockUserRow -UPN 'standalone@c.com' -AnnualCost 100 -Category 'SharePoint Underutilization' -Tags 'SPO_PLAN_MISMATCH')
        )
        $spRows = @(Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} | Where-Object { $_.Tier -eq 'Product' -and $_.Category -like 'SharePoint Underutilization*' })
        $spRows.Count | Should -Be 1
        $spRows[0].Category | Should -BeExactly 'SharePoint Underutilization (SharePoint Plan 2, activity zero or unknown)'
        $spRows[0].Users | Should -Be 2
    }

    It 'Product section source carries the count-only convention comment (D7 documentation requirement)' {
        $source = Get-Content (Join-Path $PSScriptRoot '..' 'modules' 'SummaryEngine.psm1') -Raw
        $source | Should -Match 'D7' -Because 'the Product section blank-amount convention must be documented in source, not left implicit'
    }
}

Describe 'Teams Standalone Shelfware gets a named Tier-1 row (finding #14)' {
    It 'A sole-paid-SKU 091 holder gets a named Tier-1 row and its euros move out of TIER 2 SUBTOTAL' {
        # Before this fix, 'Teams Standalone Shelfware' was absent from both the Tier-1
        # display list AND the $tier1Savings inclusion filter -- the rec is Tier=1 in its
        # own scenario (091, PR #93 sole-paid-SKU shape) but its euros landed anonymously
        # in TIER 2 SUBTOTAL (not excluded from that filter either) with no named row
        # anywhere. CRITICAL invariant: Tier1 + Tier2 + Other + Pool must still reconcile
        # exactly to Estimated Optimization Potential after the partition changes.
        $rows = @(
            (New-MockUserRow -UPN 'teams091@c.com' -AnnualCost 88.80 -Savings 88.80 -Category 'Teams Standalone Shelfware' -Tags 'TEAMS_STANDALONE_SHELFWARE')
            (New-MockUserRow -UPN 'rightsize@c.com' -AnnualCost 300 -Savings 100 -Category 'EXO Right-Sizing' -Tags 'EXO_RIGHTSIZE')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}

        $tssRow = $result | Where-Object { $_.Tier -eq 'Tier 1' -and $_.Category -like 'Teams Standalone Shelfware*' }
        $tssRow | Should -Not -BeNullOrEmpty -Because 'finding #14 was that no named row existed anywhere for this Tier-1 category'
        $tssRow.Users | Should -Be 1
        (ConvertTo-StableDecimal $tssRow.'Annual Amount (EUR)') | Should -Be (88.8d)

        $tier1 = $result | Where-Object { $_.Category -eq 'TIER 1 SUBTOTAL' }
        $tier2 = $result | Where-Object { $_.Category -eq 'TIER 2 SUBTOTAL' }
        $otherRow = $result | Where-Object { $_.Category -like 'OTHER SAVINGS*' }
        $optPot = $result | Where-Object { $_.Category -eq 'Estimated Optimization Potential' }

        (ConvertTo-StableDecimal $tier1.'Annual Amount (EUR)') | Should -Be (88.8d) -Because 'Teams Standalone Shelfware money must now sit in Tier 1'
        (ConvertTo-StableDecimal $tier2.'Annual Amount (EUR)') | Should -Be ([decimal]100) -Because 'the same euros must no longer double-count in Tier 2'
        $otherAmount = if ($otherRow) { (ConvertTo-StableDecimal $otherRow.'Annual Amount (EUR)') } else { [decimal]0 }
        $otherAmount | Should -Be ([decimal]0)

        # Reconciliation invariant (no pool in this fixture).
        ((ConvertTo-StableDecimal $tier1.'Annual Amount (EUR)') + (ConvertTo-StableDecimal $tier2.'Annual Amount (EUR)') + $otherAmount) |
            Should -Be ((ConvertTo-StableDecimal $optPot.'Annual Amount (EUR)'))
    }
}

Describe 'Copilot Watchlist and arbitrage row money attribution (finding #3, narrow scope)' {
    It 'Watchlist row shows count only -- COPILOT_WATCHLIST is unconditionally Savings=0/Hygiene, so any amount shown was always someone ELSE''s money' {
        $rows = @(
            (New-MockUserRow -UPN 'wl@c.com' -AnnualCost 400 -Category 'Automation Account' -Savings 400 -Tags 'AUTOMATION_ACCOUNT;COPILOT_WATCHLIST')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $watchRow = $result | Where-Object { $_.Tier -eq 'Copilot' -and $_.Category -eq 'Watchlist (Copilot adoption to review)' }
        $watchRow.Users | Should -Be 1
        $watchRow.'Annual Amount (EUR)' | Should -BeNullOrEmpty -Because 'the 400 belongs to Automation Account, not to the always-Savings-0 Watchlist tag'
    }

    It 'Reclaim row is untouched (regression-locked intent, PR #31 -- do not touch)' {
        $rows = @(
            (New-MockUserRow -UPN 'a@c.com' -AnnualCost 400 -Category 'Dormant' -Savings 400 -Tags 'DORMANT;COPILOT_RECLAIM')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $copilotReclaimRow = $result | Where-Object { $_.Tier -eq 'Copilot' -and $_.Category -eq 'Reclaim (no use in the report period)' }
        $copilotReclaimRow.'Annual Amount (EUR)' | Should -Be 400
    }

    It 'Trimmed CSV without column 98 keeps the whole-row arbitrage attribution (BF-152 back-compat fallback)' {
        # BF-152 replaced $tagSavings with $tagSliceSavings on the four arbitrage rows, but a
        # CSV trimmed of column 98 ('Savings Breakdown') carries no per-tag slices to sum, so
        # the engine falls back to the pre-BF-152 whole-row behaviour rather than silently
        # reporting 0 for every arbitrage row. This fixture omits the column deliberately.
        $rows = @(
            (New-MockUserRow -UPN 'arb@c.com' -AnnualCost 200 -Savings 90 -Category 'License Arbitrage' -Tags 'E1_TO_BASIC;INACTIVE_ADDON')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $e1Row = $result | Where-Object { $_.Tier -eq 'Tier 2 view' -and $_.Category -like 'O365 E1 to Business Basic*' }
        $addOnRow = $result | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Unused Premium Add-Ons*' }

        (ConvertTo-StableDecimal $e1Row.'Annual Amount (EUR)') | Should -Be ([decimal]90) -Because 'with no slices available the fallback attributes the whole row to E1_TO_BASIC'
        $addOnRow.Users | Should -Be 1 -Because 'tagCount picks up the secondary INACTIVE_ADDON tag'
        $addOnRow.'Annual Amount (EUR)' | Should -BeNullOrEmpty -Because 'catSavings keys on primary category (License Arbitrage here, not Shelfware), so the row now renders count-only rather than asserting a zero'
    }
}

Describe 'ACCOUNT & ROLE FLAGS inventory lines carry their basis (2026-07-13)' {

    It 'Shared mailboxes line shows total AND licensed count so deliverables visibly reconcile' {
        # docx said "Shared mailboxes: 3" (inventory) while xlsx/heatmap/exec showed 1
        # (licensed finding) -- both correct, different bases. The line now carries both.
        $rows = @(
            (New-MockUserRow -UPN 'sm1@c.com' -MailboxType 'SharedMailbox' -Licenses 'STANDARDPACK' -AnnualCost 104 -Savings 104 -Category 'Shared Mailbox' -Tags 'SHARED_MAILBOX')
            (New-MockUserRow -UPN 'sm2@c.com' -MailboxType 'SharedMailbox' -Licenses '[UNLICENSED]' -Category 'Unlicensed')
            (New-MockUserRow -UPN 'sm3@c.com' -MailboxType 'SharedMailbox' -Licenses '[UNLICENSED]' -Category 'Unlicensed')
        )
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $outPath = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary `
            -OutputFolder $TestDrive -Timestamp 'BASIS01' -SkuInventoryData @{} -SubscribedSkus @()
        $content = Get-Content $outPath -Raw
        $content | Should -Match 'Shared mailboxes\s+: 3 \(1 licensed\)'
    }

    It 'All-unlicensed shared mailboxes render (0 licensed) without a false finding implication' {
        $rows = @(
            (New-MockUserRow -UPN 'sm2@c.com' -MailboxType 'SharedMailbox' -Licenses '[UNLICENSED]' -Category 'Unlicensed')
        )
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $outPath = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary `
            -OutputFolder $TestDrive -Timestamp 'BASIS02' -SkuInventoryData @{} -SubscribedSkus @()
        $content = Get-Content $outPath -Raw
        $content | Should -Match 'Shared mailboxes\s+: 1 \(0 licensed\)'
    }
}

Describe 'Advisory tone in .txt narrative (rename-PR2)' {
    # Source-invariant: the exec-summary .txt narrative still carried four directive-tone
    # lines (leftover from before the advisory-tone-only house rule was enforced elsewhere).
    # Asserted against the module SOURCE, not rendered output, per this suite's convention
    # for static wording checks (see SkippedWarningsGuard.Tests.ps1's source-shape idiom) --
    # these four lines are simple literal AppendLine strings, no per-user branching to drive.

    BeforeAll {
        $script:summaryEngineSource = Get-Content "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Raw
    }

    It 'Does not contain the directive "should only have Entra ID" phrasing' {
        $script:summaryEngineSource | Should -Not -Match 'should only have Entra ID'
    }

    It 'Does not contain the directive "should be removed" phrasing' {
        $script:summaryEngineSource | Should -Not -Match 'should be removed'
    }

    It 'Does not contain the directive "Reduce seat count at next renewal or assign to users" phrasing' {
        $script:summaryEngineSource | Should -Not -Match 'Reduce seat count at next renewal or assign to users'
    }

    It 'Carries the advisory TENANT POOL note replacement (split across its two AppendLine calls, matching the original layout)' {
        $script:summaryEngineSource | Should -Match ([regex]::Escape('Note: The seats counted above are paid but unused. Consider whether to reduce'))
        $script:summaryEngineSource | Should -Match ([regex]::Escape('the seat count at the next renewal or assign them to users. Included in Estimated Optimization Potential total.'))
    }

    It 'Carries the advisory ACCOUNT & ROLE FLAGS admin-accounts line replacement' {
        $script:summaryEngineSource | Should -Match ([regex]::Escape('Admin accounts               : $adminCount   <- consider limiting to Entra ID P1/P2'))
    }

    It 'Carries the advisory NOTES admin-role-detection bullet replacement' {
        $script:summaryEngineSource | Should -Match ([regex]::Escape('admin accounts are candidates for Entra ID P1/P2-only licensing,'))
    }

    It 'Carries the advisory NOTES overlapping-license bullet replacement' {
        $script:summaryEngineSource | Should -Match ([regex]::Escape('the direct assignment may be redundant and is a candidate for review.'))
    }
}

# ============================================================
# BF-025 -- see the matching block in Scenarios.Tests.ps1 for the full rationale.
# This one lives here because it needs New-MockUserRow / Build-ExecutiveSummary. It derives
# 226's category from the SCENARIO SOURCE rather than hardcoding a literal, which is the
# whole point: the other tests in this file build rows by hand with a literal category and
# therefore stay green even if SummaryEngine's catSavings term is left on the dead string.
# ============================================================
Describe 'BF-025 -- the exec-summary device row follows 226 category' {
    BeforeAll {
        $script:seScenarioDir  = "$PSScriptRoot\..\scenarios"
    }

    It 'BF-025 lockstep: the exec-summary device row reads 226 category, derived not hardcoded' {
        # THE GUARD THE HAND-BUILT FIXTURES CANNOT PROVIDE. The row is built from the
        # scenario's OWN Category value, so if SummaryEngine's catSavings term is left
        # pointing at the dead string the euros vanish and this fails.
        $s226 = Get-Content (Join-Path $script:seScenarioDir '226-IntuneDeviceStale.ps1') -Raw
        # The -match OPERATOR, not Should -Match: the Pester assertion does not populate
        # $Matches, so reading $Matches[1] after it indexes into null.
        ($s226 -match "Category\s*=\s*'([^']+)'") | Should -BeTrue -Because 'non-vacuity: the scenario source must be readable'
        $cat226 = $Matches[1]
        $cat226 | Should -Not -BeNullOrEmpty
        $rows = @(
            (New-MockUserRow -UPN 'dev@c.com'   -AnnualCost 80 -Savings 80 -Category 'Device Account Review' -Tags 'DEVICE_ACCOUNT')
            (New-MockUserRow -UPN 'stale@c.com' -AnnualCost 40 -Savings 40 -Category $cat226               -Tags 'INTUNE_DEVICE_STALE')
        )
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $row = $summary | Where-Object { $_.Category -like 'Device Account*' } | Select-Object -First 1
        $row | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the exec row must exist'
        # 2026-11-09: the row reads 226's category by name (a stale term would still drop the 40); 028's own primary
        # routes 'info' (the card books 0), so the 80 on that fixture row is co-fired money on the Tier 2 residual line.
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be ([decimal]40) `
            -Because "the row books $cat226 (40); a stale term for 226's category would silently drop it"
        [int]$row.Users | Should -Be 2 -Because 'the count is tag-based and covers both carriers'
        $residual = @($summary | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Savings from other findings on review-only accounts*' })
        $residual.Count | Should -Be 1
        (ConvertTo-StableDecimal $residual[0].'Annual Amount (EUR)') | Should -Be ([decimal]80) -Because 'the Device Account Review primary is review-only'
    }

}

# ════════════════════════════════════════════════════════════════
# BF-142 -- the zero-usage exec rows span BOTH categories after the split
# ════════════════════════════════════════════════════════════════
# 050-NoActivity's BACKGROUND_SYNC recs now carry their own Assessment Category
# ('Background Sync Only') so the heatmap can attribute their euros to the right
# lens. Every reconciled figure here is primary-category-partitioned, so each site
# that named 'No Activity' must name both categories or the split silently moves
# money out of the Tier-1 row, the Tier-1 subtotal, and into OTHER SAVINGS (or,
# worse, into the Tier-2 subtotal, double-booking it). Mirrors the two-category
# precedent already used by the Teams Phone row (its two-catSavings sum in Build-ExecutiveSummary).
Describe 'BF-142 -- Zero M365 Usage exec figures are invariant across the Background Sync category split' {

    BeforeAll {
        # Same three users and the same euros in both shapes -- only the Category of the
        # background-sync row differs. Every figure below must be byte-identical.
        $script:bf142Pre = @(
            (New-MockUserRow -UPN 'noact@c.com' -AnnualCost 150 -Savings 150 -Category 'No Activity' -Tags 'NO_ACTIVITY')
            (New-MockUserRow -UPN 'sync@c.com'  -AnnualCost 200 -Savings 200 -Category 'No Activity' -Tags 'BACKGROUND_SYNC')
            (New-MockUserRow -UPN 'front@c.com' -AnnualCost 400 -Savings 100 -Category 'Frontline Right-Sizing' -Tags 'FRONTLINE')
        )
        $script:bf142Post = @(
            (New-MockUserRow -UPN 'noact@c.com' -AnnualCost 150 -Savings 150 -Category 'No Activity' -Tags 'NO_ACTIVITY')
            (New-MockUserRow -UPN 'sync@c.com'  -AnnualCost 200 -Savings 200 -Category 'Background Sync Only' -Tags 'BACKGROUND_SYNC')
            (New-MockUserRow -UPN 'front@c.com' -AnnualCost 400 -Savings 100 -Category 'Frontline Right-Sizing' -Tags 'FRONTLINE')
        )
        $script:bf142PreSum  = Build-ExecutiveSummary -UserRows $script:bf142Pre  -SkuInventoryData @{}
        $script:bf142PostSum = Build-ExecutiveSummary -UserRows $script:bf142Post -SkuInventoryData @{}

        function script:Get-Bf142Row {
            param($Rows, [string]$Tier, [string]$CategoryLike)
            $Rows | Where-Object { $_.Tier -eq $Tier -and $_.Category -like $CategoryLike } | Select-Object -First 1
        }
    }

    It 'The Tier 1 Zero M365 Usage row counts both categories users' {
        $pre  = Get-Bf142Row -Rows $script:bf142PreSum  -Tier 'Tier 1' -CategoryLike 'Zero M365 Usage*'
        $post = Get-Bf142Row -Rows $script:bf142PostSum -Tier 'Tier 1' -CategoryLike 'Zero M365 Usage*'
        $pre  | Should -Not -BeNullOrEmpty
        $post | Should -Not -BeNullOrEmpty
        $pre.Users | Should -Be 2 -Because 'the pre-split shape is the control -- both users sat under one category'
        $post.Users | Should -Be $pre.Users -Because 'splitting the category must not drop the background-sync user from the zero-usage row'
    }

    It 'The Tier 1 Zero M365 Usage row sums both categories savings' {
        $pre  = Get-Bf142Row -Rows $script:bf142PreSum  -Tier 'Tier 1' -CategoryLike 'Zero M365 Usage*'
        $post = Get-Bf142Row -Rows $script:bf142PostSum -Tier 'Tier 1' -CategoryLike 'Zero M365 Usage*'
        (ConvertTo-StableDecimal $pre.'Annual Amount (EUR)')  | Should -Be 350 -Because 'control: 150 + 200'
        (ConvertTo-StableDecimal $post.'Annual Amount (EUR)') | Should -Be ((ConvertTo-StableDecimal $pre.'Annual Amount (EUR)'))
    }

    It 'The Tier 1 and Tier 2 subtotals are unchanged by the split' {
        $preT1  = Get-Bf142Row -Rows $script:bf142PreSum  -Tier 'Tier 1' -CategoryLike 'TIER 1 SUBTOTAL'
        $postT1 = Get-Bf142Row -Rows $script:bf142PostSum -Tier 'Tier 1' -CategoryLike 'TIER 1 SUBTOTAL'
        (ConvertTo-StableDecimal $preT1.'Annual Amount (EUR)')  | Should -Be 350
        (ConvertTo-StableDecimal $postT1.'Annual Amount (EUR)') | Should -Be ((ConvertTo-StableDecimal $preT1.'Annual Amount (EUR)')) -Because 'the background-sync reclaim is still a full-cost Tier 1 finding'

        $preT2  = Get-Bf142Row -Rows $script:bf142PreSum  -Tier 'Tier 2' -CategoryLike 'TIER 2 SUBTOTAL'
        $postT2 = Get-Bf142Row -Rows $script:bf142PostSum -Tier 'Tier 2' -CategoryLike 'TIER 2 SUBTOTAL'
        (ConvertTo-StableDecimal $preT2.'Annual Amount (EUR)')  | Should -Be 100
        (ConvertTo-StableDecimal $postT2.'Annual Amount (EUR)') | Should -Be ((ConvertTo-StableDecimal $preT2.'Annual Amount (EUR)')) -Because 'a category left out of the Tier 1 list falls into Tier 2 and double-books'
    }

    It 'No OTHER SAVINGS reconciliation row appears after the split' {
        # Tier 1 + Tier 2 already account for every euro here. A stray OTHER SAVINGS row
        # is the visible symptom of a category that fell out of both subtotal lists.
        $preOther  = $script:bf142PreSum  | Where-Object { $_.Category -like '*OTHER SAVINGS*' }
        $postOther = $script:bf142PostSum | Where-Object { $_.Category -like '*OTHER SAVINGS*' }
        $preOther  | Should -BeNullOrEmpty -Because 'control shape reconciles exactly'
        $postOther | Should -BeNullOrEmpty -Because 'the split must not orphan the background-sync euros'
    }

    It 'The .txt narrative zero-usage line is unchanged by the split' {
        $prePath = Export-OptimizationSummaryText -UserRows $script:bf142Pre -SummaryRows $script:bf142PreSum `
            -OutputFolder $TestDrive -Timestamp 'BF142PRE'
        $postPath = Export-OptimizationSummaryText -UserRows $script:bf142Post -SummaryRows $script:bf142PostSum `
            -OutputFolder $TestDrive -Timestamp 'BF142POST'
        $preLine  = @(Get-Content $prePath  | Where-Object { $_ -match 'Zero M365 usage \(no app activity\)' }) | Select-Object -First 1
        $postLine = @(Get-Content $postPath | Where-Object { $_ -match 'Zero M365 usage \(no app activity\)' }) | Select-Object -First 1
        $preLine  | Should -Not -BeNullOrEmpty
        # Amount rendering is culture-dependent (N2 -- '350.00' or '350,00'), so pin the
        # digits and the flagged count rather than a separator.
        $preLine  | Should -Match '350' -Because 'control: the .txt reads the same two-category population'
        $preLine  | Should -Match '\(2 accounts\)' -Because 'control: both users sat under one category'
        $postLine | Should -Be $preLine
    }

    It 'The .txt Tier 1 / Tier 2 subtotal lines are unchanged by the split' {
        # Export-OptimizationSummaryText keeps its OWN $tier1Cats list, independent of
        # Build-ExecutiveSummary's. A category added to one and not the other moves money
        # between the two narrative subtotals with no visible error.
        $prePath = Export-OptimizationSummaryText -UserRows $script:bf142Pre -SummaryRows $script:bf142PreSum `
            -OutputFolder $TestDrive -Timestamp 'BF142PRE2'
        $postPath = Export-OptimizationSummaryText -UserRows $script:bf142Post -SummaryRows $script:bf142PostSum `
            -OutputFolder $TestDrive -Timestamp 'BF142POST2'
        foreach ($label in @('Tier 1 Subtotal', 'Tier 2 Subtotal', 'Total identified waste')) {
            $rx = [regex]::Escape($label)
            $preL  = @(Get-Content $prePath  | Where-Object { $_ -match $rx }) | Select-Object -First 1
            $postL = @(Get-Content $postPath | Where-Object { $_ -match $rx }) | Select-Object -First 1
            $preL  | Should -Not -BeNullOrEmpty -Because "the control narrative must contain a '$label' line for this to mean anything"
            $postL | Should -Be $preL -Because "'$label' must not move when the background-sync rows change category"
        }
    }
}

Describe 'BF-152 -- arbitrage display rows book only their own tag slice (column 98)' {

    BeforeAll {
        # Column 98 'Savings Breakdown' is 'TAG=amount;TAG=amount' over the recs that booked
        # Savings > 0, invariant-culture decimals, RAW pre-cap (OutputWriter:154-160).
        # 'arb@c.com'  -- E1_TO_BASIC books 90, an unrelated INACTIVE_ADDON books 50.
        # 'noslice@c.com' -- carries E3_TO_E1 as a secondary tag that booked nothing.
        # 'legacy@c.com'  -- trimmed CSV shape (no column 98 at all).
        $script:bf152Rows = @(
            (New-MockUserRow -UPN 'arb@c.com' -AnnualCost 300 -Savings 140 -Category 'License Arbitrage' `
                -Tags 'E1_TO_BASIC;INACTIVE_ADDON' -Breakdown 'E1_TO_BASIC=90.00;INACTIVE_ADDON=50.00')
            (New-MockUserRow -UPN 'noslice@c.com' -AnnualCost 400 -Savings 400 -Category 'Dormant' `
                -Tags 'DORMANT;E3_TO_E1' -Breakdown 'DORMANT=400.00')
            (New-MockUserRow -UPN 'bp@c.com' -AnnualCost 500 -Savings 260 -Category 'License Arbitrage' `
                -Tags 'E3_TO_BP;INACTIVE_ADDON' -Breakdown 'E3_TO_BP=210.00;INACTIVE_ADDON=50.00')
            (New-MockUserRow -UPN 'apps@c.com' -AnnualCost 160 -Savings 130 -Category 'License Arbitrage' `
                -Tags 'APPS_ARBITRAGE;INACTIVE_ADDON' -Breakdown 'APPS_ARBITRAGE=64.80;INACTIVE_ADDON=65.20')
        )
        $script:bf152Sum = Build-ExecutiveSummary -UserRows $script:bf152Rows -SkuInventoryData @{}

        # The four per-tag arbitrage rows are DETAIL VIEWS after the Tier 2 subtotal since 2026-11-09 (Tier 'Tier 2 view');
        # their slice reads are unchanged.
        function script:Get-Bf152Row {
            param([string]$CategoryLike)
            $script:bf152Sum | Where-Object { $_.Tier -eq 'Tier 2 view' -and $_.Category -like $CategoryLike } | Select-Object -First 1
        }
    }

    It 'E1 to Business Basic shows only the E1_TO_BASIC slice, not the whole row' {
        $row = Get-Bf152Row -CategoryLike 'O365 E1 to Business Basic*'
        $row | Should -Not -BeNullOrEmpty
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be ([decimal]90) -Because 'the other 50 belongs to the co-fired INACTIVE_ADDON finding on the same row'
        $row.Users | Should -Be 1 -Because 'the Users column stays tag-based and must not move'
    }

    It 'A tag that booked nothing on the row contributes 0, not the row total' {
        $row = Get-Bf152Row -CategoryLike 'E3 to E1*'
        $row | Should -Not -BeNullOrEmpty
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be ([decimal]0) -Because 'E3_TO_E1 has no slice on that row -- the 400 is the Dormant reclaim'
        $row.Users | Should -Be 1 -Because 'the user still carries the tag, so the count is unchanged'
    }

    It 'E3 to Business Premium shows its own slice' {
        $row = Get-Bf152Row -CategoryLike 'M365 E3 to Business Premium*'
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be ([decimal]210) -Because 'the row total is 260 -- the extra 50 is a co-fired add-on reclaim'
    }

    It 'Apps arbitrage shows its own slice and parses invariant-culture decimals' {
        $row = Get-Bf152Row -CategoryLike 'Apps Enterprise to Apps Business*'
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be (64.8d) -Because 'the 65.20 belongs to a co-fired add-on finding'
    }

    It 'Mixes slice rows and trimmed rows without column 98 in one run' {
        # A trimmed row falls back to its whole-row savings; a column-98 row contributes only
        # its slice. Both must land on the same display row.
        $mixed = @(
            (New-MockUserRow -UPN 'arb@c.com' -AnnualCost 300 -Savings 140 -Category 'License Arbitrage' `
                -Tags 'E1_TO_BASIC;INACTIVE_ADDON' -Breakdown 'E1_TO_BASIC=90.00;INACTIVE_ADDON=50.00')
            (New-MockUserRow -UPN 'legacy@c.com' -AnnualCost 200 -Savings 60 -Category 'License Arbitrage' -Tags 'E1_TO_BASIC')
        )
        $sum = Build-ExecutiveSummary -UserRows $mixed -SkuInventoryData @{}
        $row = $sum | Where-Object { $_.Tier -eq 'Tier 2 view' -and $_.Category -like 'O365 E1 to Business Basic*' } | Select-Object -First 1
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be ([decimal]150) -Because '90 from the slice plus the trimmed row''s whole 60'
        $row.Users | Should -Be 2
    }

    It 'A present-but-empty column 98 contributes 0 rather than falling back to the row total' {
        # An empty cell is a MEASURED answer: no rec on that row booked Savings > 0. Falling
        # back there would re-import the very whole-row attribution BF-152 removes.
        $rows = @(
            (New-MockUserRow -UPN 'empty@c.com' -AnnualCost 300 -Savings 120 -Category 'Compliance Gap' -Tags 'COMPLIANCE_GAP;E1_TO_BASIC' -Breakdown '')
        )
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $row = $sum | Where-Object { $_.Tier -eq 'Tier 2 view' -and $_.Category -like 'O365 E1 to Business Basic*' } | Select-Object -First 1
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be ([decimal]0)
    }

    It 'The .txt narrative arbitrage lines agree with the exec CSV rows' {
        $txtPath = Export-OptimizationSummaryText -UserRows $script:bf152Rows -SummaryRows $script:bf152Sum `
            -OutputFolder $TestDrive -Timestamp 'BF152TXT'
        $e1Line   = @(Get-Content $txtPath | Where-Object { $_ -match 'O365 E1 -> Biz Basic' })   | Select-Object -First 1
        $e3E1Line = @(Get-Content $txtPath | Where-Object { $_ -match ' E3 -> E1 \(' })          | Select-Object -First 1
        $bpLine   = @(Get-Content $txtPath | Where-Object { $_ -match 'M365 E3 -> Biz Premium' }) | Select-Object -First 1
        $appsLine = @(Get-Content $txtPath | Where-Object { $_ -match 'Apps Enterprise -> Apps Business' }) | Select-Object -First 1
        $e1Line   | Should -Not -BeNullOrEmpty
        # N2 rendering is culture-dependent ('90.00' or '90,00'), so pin the digits only.
        $e1Line   | Should -Match '90[.,]00' -Because 'the .txt twin must show the slice, not the 140 row total'
        $e1Line   | Should -Not -Match '140[.,]00'
        $e3E1Line | Should -Match '0[.,]00'
        $e3E1Line | Should -Not -Match '400[.,]00'
        $bpLine   | Should -Match '210[.,]00'
        $appsLine | Should -Match '64[.,]80'
    }

    It 'The Copilot Reclaim row deliberately keeps the whole-row PR #31 behaviour (recorded scope decision)' {
        # BF-152 changed EXACTLY the four arbitrage rows. $tagSavings itself is untouched, so
        # the Copilot rows still sum the tag-carrier's whole row. Pinned so a future sweep of
        # the helper has to make that call deliberately.
        $rows = @(
            (New-MockUserRow -UPN 'cp@c.com' -AnnualCost 400 -Savings 400 -Category 'Dormant' `
                -Tags 'DORMANT;COPILOT_RECLAIM' -Breakdown 'DORMANT=400.00')
        )
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $row = $sum | Where-Object { $_.Tier -eq 'Copilot' -and $_.Category -eq 'Reclaim (no use in the report period)' } | Select-Object -First 1
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be ([decimal]400)
    }
}

# ================================================================
# BF-173 / BF-172 -- exec + .txt display rows for Frontline, Teams Unbundling
# and Cloud PC. Fixture idiom follows the BF-152 Describe above: 'Savings Breakdown'
# is CSV column 98 ('TAG=amount;TAG=amount', invariant-culture, RAW pre-cap) and is
# added to a fixture row only when -Breakdown is passed, so omitting it exercises the
# trimmed-CSV fallback exactly as a real trimmed export would.
# ================================================================

Describe 'BF-173 -- Frontline / Teams Unbundling / Cloud PC display rows book only their own tag slices' {

    BeforeAll {
        # 'vlada@c.com' is the measured repro from run 20260828_174043: primary category
        # Teams Unbundling, whole row 486.24, of which only 33.84 is TEAMS_UNBUNDLING money --
        # the other 452.40 is a co-fired Cloud PC never-signed-in reclaim.
        # 'iris@c.com' is the mirror-image defect: a FRONTLINE_RESCUE slice on a row whose
        # PRIMARY is Stale Sign-In, so $catSavings("Frontline Right-Sizing") never saw it.
        # 'dorm@c.com' is a Tier-1 control so the subtotal invariance test has both tiers.
        $script:bf173Rows = @(
            (New-MockUserRow -UPN 'vlada@c.com' -AnnualCost 600 -Savings 486.24 -Category 'Teams Unbundling' `
                -Tags 'TEAMS_UNBUNDLING; CPC_NEVER_SIGNED_IN' -Breakdown 'TEAMS_UNBUNDLING=33.84;CPC_NEVER_SIGNED_IN=452.40')
            (New-MockUserRow -UPN 'iris@c.com' -AnnualCost 300 -Savings 27.12 -Category 'Stale Sign-In' `
                -Tags 'STALE_SIGNIN; FRONTLINE_RESCUE' -Breakdown 'FRONTLINE_RESCUE=27.12')
            (New-MockUserRow -UPN 'fl@c.com' -AnnualCost 400 -Savings 120 -Category 'Frontline Right-Sizing' `
                -Tags 'FRONTLINE' -Breakdown 'FRONTLINE=120.00')
            (New-MockUserRow -UPN 'cpc@c.com' -AnnualCost 500 -Savings 200 -Category 'Cloud PC Review' `
                -Tags 'CPC_LOW_USAGE' -Breakdown 'CPC_LOW_USAGE=200.00')
            (New-MockUserRow -UPN 'dorm@c.com' -AnnualCost 400 -Savings 400 -Category 'Dormant' `
                -Tags 'DORMANT' -Breakdown 'DORMANT=400.00')
        )
        $script:bf173Sum = Build-ExecutiveSummary -UserRows $script:bf173Rows -SkuInventoryData @{}

        function script:Get-Bf173Row {
            param([string]$Tier, [string]$CategoryLike)
            $script:bf173Sum | Where-Object { $_.Tier -eq $Tier -and $_.Category -like $CategoryLike } | Select-Object -First 1
        }
    }

    # 2026-11-09 (owner decision D-1): the Teams Unbundling, Cloud PC and Frontline rows are PARTITION rows now -- each
    # books the whole rows of the accounts whose primary category it names, at the section's tier, so the three figures
    # plus the residual line add up to TIER 2 SUBTOTAL to the cent. The per-tag slice reads BF-173 introduced live on
    # in the detail views (License Arbitrage) and in the heatmap tiles' secondary chips; the pins below say what each
    # row books under the partition rule and where the money that left it went.
    It 'The Teams Unbundling row books the whole row of its primary account (486.24), the Cloud PC slice on it included (partition rule 2026-11-09)' {
        $row = Get-Bf173Row -Tier 'Tier 2' -CategoryLike 'Teams Unbundling*'
        $row | Should -Not -BeNullOrEmpty
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be (486.24d) -Because 'the row is the booked saving of its Teams-Unbundling-primary account; the 452.40 Cloud PC slice rides it (partition rule)'
        $row.Users | Should -Be 1 -Because 'the Users column stays tag-based and must not move'
    }

    It 'The Cloud PC Reclaim / Downsize row books its own primary accounts only (200.00): the demoted carrier''s slice is on its primary''s row' {
        $row = Get-Bf173Row -Tier 'Tier 2' -CategoryLike 'Cloud PC Reclaim / Downsize*'
        $row | Should -Not -BeNullOrEmpty -Because 'the Tier-2 row must exist'
        # 200.00 (cpc@c.com, primary Cloud PC Review); vlada's 452.40 is booked on the Teams Unbundling row, once.
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be ([decimal]200.00)
        [int]$row.Users | Should -Be 2 -Because 'both a demoted and a primary Cloud PC carrier count (the count stays tag-based)'
    }

    It 'The Frontline row books its primary accounts (120.00); the rescue slice on a Stale-Sign-In primary is the residual line''s' {
        $row = Get-Bf173Row -Tier 'Tier 2' -CategoryLike 'E3/E5 to Frontline*'
        $row | Should -Not -BeNullOrEmpty
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be ([decimal]120.00) -Because 'iris''s 27.12 sits on a review-only (Stale Sign-In) primary, so it is residual money, named on its own line'
        $row.Users | Should -Be 2 -Because 'the count covers both tag carriers'
        $residual = Get-Bf173Row -Tier 'Tier 2' -CategoryLike 'Savings from other findings on review-only accounts*'
        $residual | Should -Not -BeNullOrEmpty
        (ConvertTo-StableDecimal $residual.'Annual Amount (EUR)') | Should -Be (27.12d)
        $residual.Users | Should -Be 1
    }

    It 'The tenant-level Inactive Teams Entitlement twin shows the same figure as its Tier-2 row' {
        $tier2 = Get-Bf173Row -Tier 'Tier 2' -CategoryLike 'Teams Unbundling*'
        $tenant = Get-Bf173Row -Tier 'Tenant' -CategoryLike 'Inactive Teams Entitlement*'
        $tenant | Should -Not -BeNullOrEmpty
        (ConvertTo-StableDecimal $tenant.'Annual Amount (EUR)') | Should -Be ((ConvertTo-StableDecimal $tier2.'Annual Amount (EUR)')) -Because 'two rows describing one finding must not disagree about its money'
    }

    It 'The Cloud PC section rows stay count-only -- the money lives on the Tier-2 row' {
        $dormant = Get-Bf173Row -Tier 'Cloud PC' -CategoryLike 'Dormant Cloud PC*'
        $review  = Get-Bf173Row -Tier 'Cloud PC' -CategoryLike 'Cloud PC Review*'
        $dormant | Should -Not -BeNullOrEmpty
        $review  | Should -Not -BeNullOrEmpty
        $dormant.'Annual Amount (EUR)' | Should -BeNullOrEmpty
        $review.'Annual Amount (EUR)'  | Should -BeNullOrEmpty
        $dormant.Users | Should -Be 1
        $review.Users  | Should -Be 1
    }

    It 'Neither subtotal moves -- slices are display-only (BF-152 "never read a slice into a subtotal" contract)' {
        # Expected values are derived HERE from the fixture rows using the documented
        # residual semantics, not by importing the pre-change code:
        #   Tier 1 = sum of whole-row savings over rows whose Assessment Category is in the
        #            Tier-1 inclusion list -> only dorm@c.com ('Dormant') = 400.00
        #   Tier 2 = sum of whole-row savings over rows with Savings > 0 whose category is
        #            NOT excluded -> vlada 486.24 + iris 27.12 + fl 120.00 + cpc 200.00
        # Both are whole-row sums: a slice figure (33.84 / 147.12 / 652.40) must never appear.
        $t1 = Get-Bf173Row -Tier 'Tier 1' -CategoryLike 'TIER 1 SUBTOTAL'
        $t2 = Get-Bf173Row -Tier 'Tier 2' -CategoryLike 'TIER 2 SUBTOTAL'
        (ConvertTo-StableDecimal $t1.'Annual Amount (EUR)') | Should -Be ([decimal]400.00)
        (ConvertTo-StableDecimal $t2.'Annual Amount (EUR)') | Should -Be (833.36d)
    }

    It 'Trimmed CSV rows without column 98 keep the whole-row fallback on all three converted rows' {
        # A CSV trimmed of 'Savings Breakdown' carries no slices, so the three-state guard in
        # Get-LoaTagSliceIndex routes those rows through LegacyTagUsers and the display rows
        # fall back to whole-row money rather than silently reporting 0.
        $trimmed = @(
            (New-MockUserRow -UPN 'legacytu@c.com' -AnnualCost 400 -Savings 88 -Category 'Teams Unbundling' -Tags 'TEAMS_UNBUNDLING')
            (New-MockUserRow -UPN 'legacyfl@c.com' -AnnualCost 400 -Savings 60 -Category 'Frontline Right-Sizing' -Tags 'FRONTLINE')
            (New-MockUserRow -UPN 'legacycpc@c.com' -AnnualCost 500 -Savings 452.40 -Category 'Dormant Cloud PC' -Tags 'CPC_DORMANT')
        )
        $sum = Build-ExecutiveSummary -UserRows $trimmed -SkuInventoryData @{}
        $tu  = $sum | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Teams Unbundling*' } | Select-Object -First 1
        $fl  = $sum | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'E3/E5 to Frontline*' } | Select-Object -First 1
        $cpc = $sum | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Cloud PC Reclaim / Downsize*' } | Select-Object -First 1
        (ConvertTo-StableDecimal $tu.'Annual Amount (EUR)')  | Should -Be ([decimal]88)
        (ConvertTo-StableDecimal $fl.'Annual Amount (EUR)')  | Should -Be ([decimal]60)
        (ConvertTo-StableDecimal $cpc.'Annual Amount (EUR)') | Should -Be (452.4d)
    }

    It 'A present-but-empty column 98 contributes 0 to the new Cloud PC row rather than the row total' {
        # Measured answer: the row exported the column and nothing on it booked savings.
        $rows = @(
            (New-MockUserRow -UPN 'emptycpc@c.com' -AnnualCost 500 -Savings 300 -Category 'Compliance Gap' -Tags 'COMPLIANCE_GAP;CPC_DORMANT' -Breakdown '')
        )
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $cpc = $sum | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Cloud PC Reclaim / Downsize*' } | Select-Object -First 1
        # 2026-11-09: a carrier whose money is booked on another row (here a Tier 3 compliance primary) leaves the
        # cell BLANK -- the euros sit elsewhere -- never a figure of its own.
        "$($cpc.'Annual Amount (EUR)')" | Should -BeExactly ''
        $cpc.Users | Should -Be 1 -Because 'the user still carries the tag'
    }

    It 'The .txt narrative lines agree with their exec CSV rows' {
        $txtPath = Export-OptimizationSummaryText -UserRows $script:bf173Rows -SummaryRows $script:bf173Sum `
            -OutputFolder $TestDrive -Timestamp 'BF173TXT'
        $lines = Get-Content $txtPath
        $flLine  = @($lines | Where-Object { $_ -match 'E3/E5 -> Frontline F1/F3' })   | Select-Object -First 1
        $tuLine  = @($lines | Where-Object { $_ -match 'Teams Unbundling \(zero Teams on bundled suite\)' }) | Select-Object -First 1
        $cpcLine = @($lines | Where-Object { $_ -match 'Cloud PC reclaim / downsize' }) | Select-Object -First 1
        $flLine  | Should -Not -BeNullOrEmpty
        $tuLine  | Should -Not -BeNullOrEmpty
        $cpcLine | Should -Not -BeNullOrEmpty -Because 'the new Tier-2 money line must exist on the .txt surface too'
        # N2 rendering is culture-dependent ('120.00' or '120,00'), so pin the digits only. The .txt prints the exec rows
        # (one builder since 2026-11-09), so these are the partition figures pinned on the CSV above.
        $flLine  | Should -Match '120[.,]00'
        $tuLine  | Should -Match '486[.,]24'
        $cpcLine | Should -Match '200[.,]00'
        $flLine  | Should -Match '\(2 accounts\)'
        $tuLine  | Should -Match '\(1 accounts\)'
        $cpcLine | Should -Match '\(2 accounts\)'
        $resLine = @($lines | Where-Object { $_ -match 'Savings from other findings on review-only accounts' }) | Select-Object -First 1
        $resLine | Should -Not -BeNullOrEmpty -Because 'the residual line names the rescue slice on the Stale-Sign-In primary'
        $resLine | Should -Match '27[.,]12'
    }

    It 'BF-172 -- no Cloud PC exec row or .txt Cloud PC line claims a 90-day window' {
        # Scoped to the Cloud PC surfaces on purpose: other sections legitimately mention
        # 90-day windows for data sources that DO follow -ReportPeriod (activity reports).
        # The aggregated Cloud PC connection report is sent select/top/skip only -- no
        # timespan filter -- so no window claim about its hours can be true.
        $cpcExecRows = @($script:bf173Sum | Where-Object { $_.Tier -eq 'Cloud PC' -or $_.Category -like '*Cloud PC*' })
        $cpcExecRows.Count | Should -BeGreaterThan 0
        foreach ($r in $cpcExecRows) {
            $r.Category | Should -Not -Match '90\s*days'
            $r.Category | Should -Not -Match '90d'
        }
        ($cpcExecRows | Where-Object { $_.Category -like 'Dormant Cloud PC*' }).Category |
            Should -Be 'Dormant Cloud PC (0 connected hours in the report window)'

        $txtPath = Export-OptimizationSummaryText -UserRows $script:bf173Rows -SummaryRows $script:bf173Sum `
            -OutputFolder $TestDrive -Timestamp 'BF172TXT'
        $lines = Get-Content $txtPath
        $cpcLines = @($lines | Where-Object { $_ -match 'Cloud PC' })
        $cpcLines.Count | Should -BeGreaterThan 0
        foreach ($l in $cpcLines) {
            $l | Should -Not -Match '90\s*days'
            $l | Should -Not -Match '90d'
        }
        # The legend also stopped claiming every user in the row never connected: the row
        # covers CPC_DORMANT (connected before, nothing in the window) as well.
        $legend = @($lines | Where-Object { $_ -match 'Dormant Cloud PC \(0 hrs\)' }) | Select-Object -First 1
        $legend | Should -Not -BeNullOrEmpty
        $legend | Should -Match 'no recorded Cloud PC connection time'
        $legend | Should -Not -Match 'never connected'
    }

    It 'BF-172 -- no Cloud PC rule in LOA_RulePack_M365.json claims a 90-day window (CodeRabbit PR #212: the templates are currently rendered by nothing, but stale window claims in the catalogue are the drift this scan exists to stop)' {
        $rpPath = Join-Path $PSScriptRoot '..\data\LOA_RulePack_M365.json'
        $rpRaw = Get-Content $rpPath -Raw
        $rpRaw.Length | Should -BeGreaterThan 0
        # -AsHashtable + foreach, NOT a pipeline over PSObject.Properties.Value: the
        # pipeline ENUMERATES an array property's elements, so '$_ -is [array]' never
        # sees the array itself and the scan silently found zero rules (caught by the
        # non-vacuity assert below on this test's own first run).
        $rp = $rpRaw | ConvertFrom-Json -AsHashtable
        $cpcRules = [System.Collections.Generic.List[object]]::new()
        foreach ($kv in $rp.GetEnumerator()) {
            if ($kv.Value -is [System.Collections.IList]) {
                foreach ($rule in $kv.Value) {
                    if ($rule -is [System.Collections.IDictionary] -and $rule.Contains('id') -and (($rule | ConvertTo-Json -Depth 6) -match 'Cloud PC')) {
                        [void]$cpcRules.Add($rule)
                    }
                }
            }
        }
        $cpcRules.Count | Should -BeGreaterThan 0
        foreach ($r in $cpcRules) {
            $flat = $r | ConvertTo-Json -Depth 6
            $flat | Should -Not -Match '90\s*days'
            $flat | Should -Not -Match '\b90d\b'
        }
    }
}

# ================================================================
# B3 (run 20260903_100239) -- Tier 1 / Tier 2 display rows book only their own tag slices.
# Fixture idiom follows BF-152/BF-173: 'Savings Breakdown' is CSV column 98
# ('TAG=amount;TAG=amount', invariant-culture, RAW pre-cap) and is added to a fixture row
# only when -Breakdown is passed, so omitting it exercises the trimmed-CSV fallback.
# ================================================================

Describe 'B3 -- Duplicate / Shared Mailbox / Non-Human Premium / Teams Phone / Admin Review rows stop relabelling other findings'' money' {

    BeforeAll {
        # Every row below is the measured shape from run 20260903_100239 (UPNs replaced):
        #  (a) danny  -- 'Cloud PC Review' primary, whole row 392.40 = a CPC_LOW_USAGE slice,
        #      and he ALSO carries OVERLAPPING. Used to print on the Duplicate Licenses row.
        #      On the reference run this row's primary was 'Overlapping License', because
        #      that scenario sat at Priority 115 and outranked 150 with a EUR 0 hygiene
        #      card; it is now 281, so 150's CPC_LOW_USAGE rec wins the primary slot and
        #      this is the POST-fix production shape (CPC_LOW_USAGE never overrides
        #      rec.Category, so it inherits 150's default 'Cloud PC Review').
        #  (b) oliver -- 'Duplicate Coverage' primary, 165.96 = DUPLICATE 20.76 + PBI_SHELFWARE 145.20.
        #  (c) anna / personal -- 'Shared Mailbox' primary on 020's RETAIN card, 146.40 each =
        #      025's NON_HUMAN_PREMIUM slice. Used to print as "2 users / 292.80" under a
        #      'no license needed' label while the Non-Human Premium row read 0.
        #  (d) sofie  -- 'Teams Phone Review' primary (TEAMS_PHONE books 0), 145.20 = PBI_SHELFWARE.
        #  (e) kim    -- 'Admin Review' primary (ADMIN_REVIEW books 0), 145.20 = PBI_OVERLAP.
        #  (f) smx    -- a REAL removable shared mailbox: the control that proves the Shared
        #      Mailbox row still fires when 020's SHARED_MAILBOX card books money.
        #  (g) dorm   -- Tier-1 control with no overlap, so the subtotal pin has plain rows too.
        $script:b3Rows = @(
            (New-MockUserRow -UPN 'danny@c.com' -AnnualCost 1200 -Savings 392.40 -Category 'Cloud PC Review' `
                -Tags 'CPC_LOW_USAGE; OVERLAPPING' -Breakdown 'CPC_LOW_USAGE=392.40')
            (New-MockUserRow -UPN 'oliver@c.com' -AnnualCost 600 -Savings 165.96 -Category 'Duplicate Coverage' `
                -Tags 'DUPLICATE; PBI_SHELFWARE' -Breakdown 'DUPLICATE=20.76;PBI_SHELFWARE=145.20')
            (New-MockUserRow -UPN 'anna@c.com' -AnnualCost 195.36 -Savings 146.40 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' `
                -Tags 'SHARED_MAILBOX_RETAIN; NON_HUMAN_PREMIUM' -Breakdown 'NON_HUMAN_PREMIUM=146.40')
            (New-MockUserRow -UPN 'personal@c.com' -AnnualCost 195.36 -Savings 146.40 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' `
                -Tags 'SHARED_MAILBOX_RETAIN; NON_HUMAN_PREMIUM' -Breakdown 'NON_HUMAN_PREMIUM=146.40')
            (New-MockUserRow -UPN 'sofie@c.com' -AnnualCost 400 -Savings 145.20 -Category 'Teams Phone Review' `
                -Tags 'TEAMS_PHONE; PBI_SHELFWARE' -Breakdown 'PBI_SHELFWARE=145.20')
            (New-MockUserRow -UPN 'kim@c.com' -AnnualCost 500 -Savings 145.20 -Category 'Admin Review' -AdminRoles 'Global Administrator' `
                -Tags 'ADMIN_REVIEW; OVERLAPPING; PBI_OVERLAP' -Breakdown 'PBI_OVERLAP=145.20')
            (New-MockUserRow -UPN 'smx@c.com' -AnnualCost 104 -Savings 104 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' `
                -Tags 'SHARED_MAILBOX' -Breakdown 'SHARED_MAILBOX=104.00')
            (New-MockUserRow -UPN 'dorm@c.com' -AnnualCost 400 -Savings 400 -Category 'Dormant' `
                -Tags 'DORMANT' -Breakdown 'DORMANT=400.00')
        )
        $script:b3Sum = Build-ExecutiveSummary -UserRows $script:b3Rows -SkuInventoryData @{}

        function script:Get-B3Row {
            param([string]$Tier, [string]$CategoryLike)
            $script:b3Sum | Where-Object { $_.Tier -eq $Tier -and $_.Category -like $CategoryLike } | Select-Object -First 1
        }
    }

    # 2026-11-09 (owner decision D-1): the Duplicate Licenses, Non-Human Premium and Teams Phone rows are PARTITION rows
    # -- each books the whole rows of its own primary accounts at the section's tier -- and the money of review-only
    # primaries (020's RETAIN card, TEAMS_PHONE, ADMIN_REVIEW: all route 'info') is the residual line's. The pins say what
    # each row books now and where every euro of the fixture went; B3's "never another finding's money" stays true in
    # the sense that matters: no euro is booked twice and none is booked under a review finding.
    It '(a)+(b) Duplicate Licenses (Tier 2 since 2026-11-09) books oliver''s whole row and counts the 070 tags only' {
        $row = Get-B3Row -Tier 'Tier 2' -CategoryLike 'Duplicate Licenses*'
        $row | Should -Not -BeNullOrEmpty
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be (165.96d) -Because 'oliver is the one Duplicate-Coverage primary: his row books 165.96 (DUPLICATE 20.76 + a Power BI slice 145.20), once, here'
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Not -Be (558.36d) -Because 'danny''s 392.40 is a Cloud-PC-Review primary''s and stays on that row (the B3 defect summed both categories)'
        $row.Users | Should -Be 1 -Because 'OVERLAPPING carriers (danny, kim) are not duplicate licences -- they keep their own Tenant row'
    }

    It '(a) The Cloud PC row carries the slice the Duplicate row used to print' {
        # Tag-based (BF-173), so danny's figures here are unchanged by the 115 -> 281
        # renumber -- only which of his two findings wins the primary slot moved.
        $row = Get-B3Row -Tier 'Tier 2' -CategoryLike 'Cloud PC Reclaim / Downsize*'
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be (392.4d)
        $row.Users | Should -Be 1
    }

    It '(b)+(d) The Power BI row counts both PBI_SHELFWARE carriers and books nothing: their euros are on oliver''s Duplicate row and on the residual line' {
        $row = Get-B3Row -Tier 'Tier 2' -CategoryLike 'Power BI Pro Unused*'
        "$($row.'Annual Amount (EUR)')" | Should -BeExactly '' -Because 'no account has Power BI Activity Review as its primary; oliver''s 145.20 is booked on his Duplicate row, sofie''s on the residual line (TEAMS_PHONE is review-only)'
        $row.Users | Should -Be 2
        $residual = Get-B3Row -Tier 'Tier 2' -CategoryLike 'Savings from other findings on review-only accounts*'
        $residual | Should -Not -BeNullOrEmpty
        (ConvertTo-StableDecimal $residual.'Annual Amount (EUR)') | Should -Be (290.4d) -Because 'sofie (Teams Phone Review) 145.20 + kim (Admin Review) 145.20: the Tier 2 review-only primaries'' co-fired money'
        $residual.Users | Should -Be 2
    }

    It '(c) Shared Mailbox counts and books ONLY the removable SHARED_MAILBOX finding' {
        $row = Get-B3Row -Tier 'Tier 1' -CategoryLike 'Shared Mailbox (no license*'
        $row | Should -Not -BeNullOrEmpty
        $row.Users | Should -Be 1 -Because 'smx is the only SHARED_MAILBOX carrier; the two RETAIN rows are told to keep the licence'
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be ([decimal]104) -Because 'the two 146.40 figures are 025 NON_HUMAN_PREMIUM slices, not shared-mailbox removals'
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Not -Be (396.8d) -Because 'the whole-row catSavings("Shared Mailbox") figure is exactly the B3 defect'
    }

    It '(c) Non-Human Premium (Tier 2 since 2026-11-09) counts by tag and books nothing: the two retained mailboxes'' euros are the Tier 1 residual line''s' {
        $row = Get-B3Row -Tier 'Tier 2' -CategoryLike 'Non-Human Premium*'
        $row | Should -Not -BeNullOrEmpty
        $row.Users | Should -Be 2 -Because '025 never wins primary against 020, so the carriers are counted by tag'
        "$($row.'Annual Amount (EUR)')" | Should -BeExactly '' -Because 'anna and personal are Shared Mailbox primaries on 020''s RETAIN card (review-only): their 292.80 is residual money, not this row''s'
        $residual1 = Get-B3Row -Tier 'Tier 1' -CategoryLike 'Savings from other findings on review-only accounts*'
        $residual1 | Should -Not -BeNullOrEmpty
        (ConvertTo-StableDecimal $residual1.'Annual Amount (EUR)') | Should -Be (292.8d)
        $residual1.Users | Should -Be 2
    }

    It '(d) Teams Phone / Calling Plan Review is review-only on this fixture: counted, blank, the Power BI money on the residual line' {
        $row = Get-B3Row -Tier 'Tier 2' -CategoryLike 'Teams Phone / Calling*'
        $row | Should -Not -BeNullOrEmpty
        $row.Users | Should -Be 1
        # sofie's primary is TEAMS_PHONE, which books 0 and routes 'info': the row's only account is review-only, so the
        # cell is blank and her 145.20 is named on the Tier 2 residual line. A calling-plan or right-size primary (a
        # savings route) would print its figure here, 0.00 included (see the trimmed-CSV It below).
        "$($row.'Annual Amount (EUR)')" | Should -BeExactly '' -Because 'the 145.20 on that row is PBI_SHELFWARE money on a review-only primary'
    }

    It '(e) Admin Review is count-only -- ADMIN_REVIEW books 0 by construction, so any euro here was someone else''s' {
        $row = Get-B3Row -Tier 'Tier 2' -CategoryLike 'Admin Review (admin*'
        $row | Should -Not -BeNullOrEmpty
        $row.Users | Should -Be 1
        # [decimal]0 -eq '' is $true in PowerShell, so -Be '' would not catch a 0-coercion.
        $row.'Annual Amount (EUR)' | Should -BeOfType [string] -Because 'the Stale Sign-In idiom: a tag that never books money gets no euro cell'
        $row.'Annual Amount (EUR)' | Should -BeExactly ''
    }

    It '(e) 060-AdminReview never assigns Savings -- the premise of the count-only row (source pin)' {
        # If 060 ever books money the row must become slice-based; this pin makes that a
        # deliberate decision instead of a silent zero on a real figure.
        $src = Get-Content (Join-Path $PSScriptRoot '..' 'scenarios' '060-AdminReview.ps1') -Raw
        $src.Length | Should -BeGreaterThan 0
        $codeLines = @(($src -split "`r?`n") | Where-Object { $_ -notmatch '^\s*#' })
        $codeLines.Count | Should -BeGreaterThan 10
        @($codeLines | Where-Object { $_ -match '\.Savings\s*=' }).Count | Should -Be 0
    }

    It 'OVERLAPPING keeps its own count-only Tenant row -- it left the Duplicate row, it did not vanish' {
        $row = Get-B3Row -Tier 'Tenant' -CategoryLike 'Overlapping Assignments*'
        $row | Should -Not -BeNullOrEmpty
        $row.Users | Should -Be 2 -Because 'danny and kim carry OVERLAPPING'
        $row.'Annual Amount (EUR)' | Should -BeOfType [string]
    }

    It 'The RETAIN/HOLD exclusion is live: a row carrying SHARED_MAILBOX beside a retain tag is not counted (synthetic shape)' {
        # 020 returns exactly one card per shared mailbox, so SHARED_MAILBOX and a retain
        # tag never co-occur on a real row today. The exclusion exists for the day they do,
        # and this is the shape that makes it falsifiable: drop the exclusion and both
        # synthetic rows count.
        $rows = @(
            (New-MockUserRow -UPN 'both1@c.com' -AnnualCost 104 -Savings 0 -Category 'Shared Mailbox' -Tags 'SHARED_MAILBOX; SHARED_MAILBOX_RETAIN' -Breakdown '')
            (New-MockUserRow -UPN 'both2@c.com' -AnnualCost 104 -Savings 0 -Category 'Shared Mailbox' -Tags 'SHARED_MAILBOX; SHARED_MAILBOX_HOLD' -Breakdown '')
            (New-MockUserRow -UPN 'plain@c.com' -AnnualCost 104 -Savings 104 -Category 'Shared Mailbox' -Tags 'SHARED_MAILBOX' -Breakdown 'SHARED_MAILBOX=104.00')
        )
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $row = $sum | Where-Object { $_.Tier -eq 'Tier 1' -and $_.Category -like 'Shared Mailbox (no license*' } | Select-Object -First 1
        $row.Users | Should -Be 1 -Because 'only the plain carrier is removable; the CONTROL proves the row still counts a real one'
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be ([decimal]104)
    }

    It 'Neither subtotal nor the headline moves -- slices are display-only (BF-152 contract), pinned to values derived from the fixture' {
        # Derived HERE from the fixture rows with the documented partition semantics, never
        # from a captured copy of the previous code (that comparison goes vacuous the moment
        # the change merges):
        #   Tier 1 = whole-row savings over rows whose Assessment Category is in the Tier-1
        #            inclusion list: oliver (Duplicate Coverage) 165.96 + anna 146.40 +
        #            personal 146.40 + smx 104 (Shared Mailbox) + dorm (Dormant) 400 = 962.76
        #   Tier 2 = whole-row savings, Savings > 0, category not excluded: danny (Cloud PC
        #            Review) 392.40 + sofie (Teams Phone Review) 145.20 + kim (Admin Review)
        #            145.20 = 682.80
        #   Headline = every row's savings (no pool passed) = 1645.56
        # danny's 392.40 moved from Tier 1 to Tier 2 with the 115 -> 281 renumber: his
        # primary is now 150's Cloud-PC-Review card, which genuinely earns the money, instead
        # of the EUR 0 overlap note that used to outrank it and carry the euros into Quick
        # Wins. Nothing about the money changed -- only which subtotal describes it.
        # None of the slice figures the display rows now print (20.76 / 104 / 292.80 / 0)
        # may appear in any of the three.
        $t1 = Get-B3Row -Tier 'Tier 1' -CategoryLike 'TIER 1 SUBTOTAL'
        $t2 = Get-B3Row -Tier 'Tier 2' -CategoryLike 'TIER 2 SUBTOTAL'
        $hl = $script:b3Sum | Where-Object { $_.Category -eq 'Estimated Optimization Potential' } | Select-Object -First 1
        # 2026-11-09: the fixture builder gives a Duplicate Coverage row the tier its card writes (2), so oliver's 165.96 is
        # Tier 2 money: Tier 1 = dorm 400 + anna 146.40 + personal 146.40 + smx 104 = 796.80; Tier 2 = 682.80 + 165.96.
        (ConvertTo-StableDecimal $t1.'Annual Amount (EUR)') | Should -Be (796.8d)
        (ConvertTo-StableDecimal $t2.'Annual Amount (EUR)') | Should -Be (848.76d)
        (ConvertTo-StableDecimal $hl.'Annual Amount (EUR)') | Should -Be (1645.56d)
        $other = Get-B3Row -Tier 'Other' -CategoryLike 'OTHER SAVINGS*'
        $other | Should -BeNullOrEmpty -Because 'Tier 1 + Tier 2 already reconcile to the headline on this fixture'
    }

    It 'An Overlapping-License primary carrying another finding''s money lands in NEITHER subtotal and surfaces as OTHER SAVINGS' {
        # This shape can no longer occur in production: 281-OverlappingLicense books Savings 0
        # on both arms and now sits above every money-booking scenario, so a row with euros
        # cannot have it as primary. The test pins the LOUD direction if it ever returns --
        # 'Overlapping License' left the Tier-1 inclusion lists but stays in BOTH Tier-2
        # exclusion lists, which is the 'Compliance Gap' / 'Copilot At Risk' treatment: the
        # euros join no subtotal and appear explicitly in the OTHER SAVINGS reconciliation
        # row rather than silently inflating Quick Wins (which is exactly what run
        # 20260903_135829 showed, 568.80 of Cloud PC downsize money read as a Tier-1 figure).
        $rows = @($script:b3Rows) + @(
            (New-MockUserRow -UPN 'legacy@c.com' -AnnualCost 1200 -Savings 392.40 -Category 'Overlapping License' `
                -Tags 'OVERLAPPING; CPC_LOW_USAGE' -Breakdown 'CPC_LOW_USAGE=392.40')
        )
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $t1 = $sum | Where-Object { $_.Tier -eq 'Tier 1' -and $_.Category -like 'TIER 1 SUBTOTAL' } | Select-Object -First 1
        $t2 = $sum | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'TIER 2 SUBTOTAL' } | Select-Object -First 1
        $hl = $sum | Where-Object { $_.Category -eq 'Estimated Optimization Potential' } | Select-Object -First 1
        # Owner decision 2026-11-08: the subtotals follow the row's own tier. 281's card is Tier 2, so the
        # Cloud PC euros riding its row are Tier 2 money now; before that decision the category sat on an
        # exclusion list and the 392.40 fell to OTHER SAVINGS (and before run 20260903_135829 to Tier 1).
        (ConvertTo-StableDecimal $t1.'Annual Amount (EUR)') | Should -Be (796.8d) -Because 'the synthetic row must not join Quick Wins -- 1189.20 would be the pre-fix figure on this fixture'
        (ConvertTo-StableDecimal $t2.'Annual Amount (EUR)') | Should -Be (1241.16d) -Because 'the row says Tier 2, so its 392.40 joins the 848.76 (682.80 + oliver''s Tier 2 Duplicate row); 848.76 alone is the exclusion-list figure'
        (ConvertTo-StableDecimal $hl.'Annual Amount (EUR)') | Should -Be (2037.96d) -Because '1645.56 + the synthetic 392.40: the headline sums every row regardless of category'
        $other = $sum | Where-Object { $_.Tier -eq 'Other' -and $_.Category -like 'OTHER SAVINGS*' } | Select-Object -First 1
        $other | Should -BeNullOrEmpty -Because 'Tier 1 + Tier 2 reconcile to the headline again, so there is no remainder to name'
    }

    It 'The .txt TIER 1 / TIER 2 subtotal lines place the Overlapping-License row exactly as the exec CSV does (twin pin)' {
        # Both generators read Get-LoaTierSubtotal, so the row's Tier 2 euros land in the .txt's
        # Tier 2 subtotal too (owner decision 2026-11-08). This It is what fails if one generator
        # ever grows its own reading again.
        $rows = @($script:b3Rows) + @(
            (New-MockUserRow -UPN 'legacy@c.com' -AnnualCost 1200 -Savings 392.40 -Category 'Overlapping License' `
                -Tags 'OVERLAPPING; CPC_LOW_USAGE' -Breakdown 'CPC_LOW_USAGE=392.40')
        )
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $txtPath = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $sum `
            -OutputFolder $TestDrive -Timestamp 'B3OVL'
        $lines = Get-Content $txtPath
        $t1Line = @($lines | Where-Object { $_ -match 'Tier 1 Subtotal' }) | Select-Object -First 1
        $t2Line = @($lines | Where-Object { $_ -match 'Tier 2 Subtotal' }) | Select-Object -First 1
        $t1Line | Should -Not -BeNullOrEmpty
        $t2Line | Should -Not -BeNullOrEmpty
        # N2 rendering is culture-dependent ('962.76' or '962,76'), so pin the digits only.
        $t1Line | Should -Match '796[.,]80'
        $t1Line | Should -Not -Match '1[.,]?189[.,]20' -Because 'a Tier-2 row never joins Quick Wins, whatever its category'
        $t2Line | Should -Match '1[.,]?241[.,]16' -Because 'the row says Tier 2, so its 392.40 is Tier 2 money in the .txt as in the CSV'
        $t2Line | Should -Not -Match '848[.,]76' -Because '848.76 is the exclusion-list figure, which left the 392.40 unattributed'
    }

    It 'The .txt twins print the same figures as the exec CSV rows' {
        $txtPath = Export-OptimizationSummaryText -UserRows $script:b3Rows -SummaryRows $script:b3Sum `
            -OutputFolder $TestDrive -Timestamp 'B3TXT'
        $lines = Get-Content $txtPath
        $dupLine   = @($lines | Where-Object { $_ -match 'Duplicate licenses \(standalone in suite\)' })   | Select-Object -First 1
        $smLine    = @($lines | Where-Object { $_ -match 'Shared mailbox \(no license needed <50 GB\)' }) | Select-Object -First 1
        $nhLine    = @($lines | Where-Object { $_ -match 'Non-human premium \(shared/room on premium\)' }) | Select-Object -First 1
        $adminLine = @($lines | Where-Object { $_ -match 'Admin review \(admin on paid productivity SKU\)' }) | Select-Object -First 1
        $t1Line    = @($lines | Where-Object { $_ -match 'Tier 1 Subtotal' }) | Select-Object -First 1
        $t2Line    = @($lines | Where-Object { $_ -match 'Tier 2 Subtotal' }) | Select-Object -First 1
        foreach ($l in @($dupLine, $smLine, $nhLine, $adminLine, $t1Line, $t2Line)) { $l | Should -Not -BeNullOrEmpty }
        # N2 rendering is culture-dependent ('165.96' or '165,96'), so pin the digits only. The lines are the exec rows'
        # twins by construction (one builder since 2026-11-09): the partition figures pinned on the CSV above.
        $dupLine   | Should -Match '165[.,]96'
        $dupLine   | Should -Not -Match '558[.,]36'
        $dupLine   | Should -Match '\(1 accounts\)'
        $smLine    | Should -Match '104[.,]00'
        $smLine    | Should -Not -Match '396[.,]80'
        $smLine    | Should -Match '\(1 accounts\)'
        $nhLine    | Should -Not -Match '292[.,]80' -Because 'the retained mailboxes'' euros are the Tier 1 residual line''s'
        $nhLine    | Should -Match '\b2 accounts\b'
        $adminLine | Should -Not -Match '\d[.,]\d{2}' -Because 'count-only: no currency amount may ever render on this line'
        $adminLine | Should -Match '\b1 accounts\b'
        $adminLine | Should -Match "booked savings, if any, are on this tier's 'Savings from other findings' line"
        $resLines  = @($lines | Where-Object { $_ -match 'Savings from other findings on review-only accounts' })
        $resLines.Count | Should -Be 2 -Because 'one residual line per tier section on this fixture: Tier 1 (the two retained mailboxes) and Tier 2 (sofie and kim)'
        $resLines[0] | Should -Match '292[.,]80'
        $resLines[1] | Should -Match '290[.,]40'
        # .txt twins of the exec-CSV subtotals: danny's 392.40 sits in Tier 2 since the
        # 115 -> 281 renumber (see the derivation in the subtotal It above); oliver's 165.96 is Tier 2 (his card's tier).
        $t1Line    | Should -Match '796[.,]80'
        $t1Line    | Should -Not -Match '1[.,]?189[.,]20' -Because 'the EUR 0 overlap note no longer carries a Cloud PC downsize into Quick Wins'
        $t2Line    | Should -Match '848[.,]76'
        # QUICK WINS twins of the same counts
        $qwDup = @($lines | Where-Object { $_ -match 'Duplicate suite coverage\s*:\s*1\b' })
        $qwDup.Count | Should -Be 1 -Because 'OVERLAPPING carriers no longer inflate the duplicate-coverage count (they have their own line)'
        $qwOvl = @($lines | Where-Object { $_ -match 'Overlapping license assign\.\s*:\s*2\b' })
        $qwOvl.Count | Should -Be 1
        $qwNh = @($lines | Where-Object { $_ -match 'Non-human account waste\s*:\s*2\b' })
        $qwNh.Count | Should -Be 1
    }

    It 'The COST ANALYSIS Shared-mailbox lines and their Total identified waste stay primary-partition (a slice is never read into a total)' {
        $txtPath = Export-OptimizationSummaryText -UserRows $script:b3Rows -SummaryRows $script:b3Sum `
            -OutputFolder $TestDrive -Timestamp 'B3COST'
        $lines = Get-Content $txtPath
        $costLine = @($lines | Where-Object { $_ -match 'Shared mailbox \(no license needed\)\s*:' }) | Select-Object -First 1
        $dgLine   = @($lines | Where-Object { $_ -match 'Shared mailbox on a premium suite \(downgrade\)\s*:' }) | Select-Object -First 1
        $totalLine = @($lines | Where-Object { $_ -match 'Total identified waste' }) | Select-Object -First 1
        $costLine | Should -Not -BeNullOrEmpty
        $dgLine   | Should -Not -BeNullOrEmpty
        # B10: the one 'Shared Mailbox' primary partition (anna 146.40 + personal 146.40 +
        # smx 104 = 396.80 whole-row) now renders as two labels -- smx on the removal line,
        # the two NON_HUMAN_PREMIUM carriers on the downgrade line -- each still whole-row.
        $costLine  | Should -Match '104[.,]00'
        $costLine  | Should -Match '\(1 flagged\)'
        $costLine  | Should -Not -Match '396[.,]80' -Because 'the pre-B10 line put the two downgrades under a no-license-needed label'
        $dgLine    | Should -Match '292[.,]80'
        $dgLine    | Should -Match '\(2 flagged\)'
        # dorm 400 + shared-mailbox category 396.80 = 796.80 (no dormant/disabled/no-activity/shelfware/copilot rows)
        $totalLine | Should -Match '796[.,]80'
    }

    It 'A trimmed CSV (no column 98) keeps the whole-row fallback on every converted money row' {
        $trimmed = @(
            (New-MockUserRow -UPN 'ldup@c.com' -AnnualCost 300 -Savings 100 -Category 'Duplicate Coverage' -Tags 'DUPLICATE')
            (New-MockUserRow -UPN 'lsm@c.com' -AnnualCost 104 -Savings 104 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' -Tags 'SHARED_MAILBOX')
            (New-MockUserRow -UPN 'lnh@c.com' -AnnualCost 195.36 -Savings 146.40 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' -Tags 'SHARED_MAILBOX_RETAIN; NON_HUMAN_PREMIUM')
            (New-MockUserRow -UPN 'ltp@c.com' -AnnualCost 104 -Savings 104 -Category 'Teams Phone Review' -Tags 'CALLING_PLAN_SHELFWARE')
            (New-MockUserRow -UPN 'ladm@c.com' -AnnualCost 500 -Savings 75 -Category 'Admin Review' -Tags 'ADMIN_REVIEW')
        )
        $sum = Build-ExecutiveSummary -UserRows $trimmed -SkuInventoryData @{}
        $dup = $sum | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Duplicate Licenses*' } | Select-Object -First 1
        $sm  = $sum | Where-Object { $_.Tier -eq 'Tier 1' -and $_.Category -like 'Shared Mailbox (no license*' } | Select-Object -First 1
        $nh  = $sum | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Non-Human Premium*' } | Select-Object -First 1
        $tp  = $sum | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Teams Phone / Calling*' } | Select-Object -First 1
        $adm = $sum | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Admin Review (admin*' } | Select-Object -First 1
        # The partition rows never needed column 98: they book whole rows by primary category (2026-11-09).
        (ConvertTo-StableDecimal $dup.'Annual Amount (EUR)') | Should -Be ([decimal]100)
        $dup.Users | Should -Be 1
        (ConvertTo-StableDecimal $sm.'Annual Amount (EUR)')  | Should -Be ([decimal]104) -Because 'the RETAIN row is excluded from the count and is a review-only primary'
        $sm.Users | Should -Be 1
        "$($nh.'Annual Amount (EUR)')" | Should -BeExactly '' -Because 'the retained mailbox is a review-only Shared Mailbox primary: its 146.40 is the Tier 1 residual line''s'
        $nh.Users | Should -Be 1
        (ConvertTo-StableDecimal $tp.'Annual Amount (EUR)')  | Should -Be ([decimal]104) -Because 'CALLING_PLAN_SHELFWARE books its own money (a savings route), so the Teams Phone Review primary''s row is partition money'
        # Admin Review has no money to fall back to: a whole-row fallback there would
        # re-import exactly the relabel this fix removes (the 75 is not ADMIN_REVIEW money).
        $adm.'Annual Amount (EUR)' | Should -BeOfType [string]
        $adm.Users | Should -Be 1
    }

    It 'A present-but-empty column 98 contributes 0 on the converted rows rather than the row total (three-state contract)' {
        $rows = @(
            (New-MockUserRow -UPN 'edup@c.com' -AnnualCost 300 -Savings 120 -Category 'Compliance Gap' -Tags 'COMPLIANCE_GAP; DUPLICATE' -Breakdown '')
            (New-MockUserRow -UPN 'enh@c.com' -AnnualCost 300 -Savings 120 -Category 'Compliance Gap' -Tags 'COMPLIANCE_GAP; NON_HUMAN_PREMIUM' -Breakdown '')
            (New-MockUserRow -UPN 'esm@c.com' -AnnualCost 300 -Savings 120 -Category 'Compliance Gap' -Tags 'COMPLIANCE_GAP; SHARED_MAILBOX' -Breakdown '')
            (New-MockUserRow -UPN 'etp@c.com' -AnnualCost 300 -Savings 120 -Category 'Compliance Gap' -Tags 'COMPLIANCE_GAP; PSTN_RIGHTSIZE' -Breakdown '')
        )
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        foreach ($like in @('Duplicate Licenses*', 'Non-Human Premium*', 'Shared Mailbox (no license*', 'Teams Phone / Calling*')) {
            $row = $sum | Where-Object { $_.Category -like $like } | Select-Object -First 1
            $row | Should -Not -BeNullOrEmpty
            # 2026-11-09: a tag carrier whose money is booked on another row (here a Tier 3 compliance primary) leaves
            # the cell BLANK -- the euros sit elsewhere; the Tier 3 money is the Other section's.
            "$($row.'Annual Amount (EUR)')" | Should -BeExactly '' -Because "$like -- the carrier's money is booked under its compliance primary"
            $row.Users | Should -Be 1 -Because "$like -- the user still carries the tag"
        }
    }
}

# ================================================================
# B10 (run 20260903_100239) -- the COST ANALYSIS shared-mailbox line splits by tag
# ================================================================
# "Shared mailbox (no license needed): EUR X (N flagged)" summed whole-row savings over the
# PRIMARY category 'Shared Mailbox'. On the reference run that read 292,80 (2) for two
# RETAINED mailboxes whose money is 025's Business Premium -> Exchange Online Plan 2
# downgrade (SHARED_MAILBOX_RETAIN; NON_HUMAN_PREMIUM), while the B3-fixed TIER 1 row read
# 0,00. The money is real and feeds "Total identified waste", so the fix splits the LABEL
# over the same partition: rows without NON_HUMAN_PREMIUM stay on the removal line, rows with
# it move to "Shared mailbox on a premium suite (downgrade)"; both halves are whole-row money
# (never a column-98 slice -- this block feeds a summed total) and add back to the category
# sum by construction. Every fixture below carries a column-98 slice that DIFFERS from the
# whole-row figure, so a slice-reading mutant prints a different number on the line AND
# moves the total.

Describe 'B10 -- the COST ANALYSIS shared-mailbox line splits by tag, same total' {

    BeforeAll {
        function script:Get-B10Lines {
            param([array]$Rows, [string]$Stamp)
            $sum = Build-ExecutiveSummary -UserRows $Rows -SkuInventoryData @{}
            $txtPath = Export-OptimizationSummaryText -UserRows $Rows -SummaryRows $sum -OutputFolder $TestDrive -Timestamp $Stamp
            $lines = Get-Content $txtPath
            @{
                Remove    = @($lines | Where-Object { $_ -match 'Shared mailbox \(no license needed\)\s*:' })
                Downgrade = @($lines | Where-Object { $_ -match 'Shared mailbox on a premium suite \(downgrade\)\s*:' })
                Total     = @($lines | Where-Object { $_ -match 'Total identified waste' })
                # Only the COST ANALYSIS 'Identified waste' block: TIER 1 and the ACCOUNT flags
                # carry their own 'Shared mailbox' lines (different labels, different bases).
                Cost      = @($lines | Where-Object { $_ -match 'Shared mailbox' } |
                    Where-Object { $i = [array]::IndexOf($lines, $_); $i -gt [array]::IndexOf($lines, ($lines | Where-Object { $_ -match 'Identified waste \(annual\):' } | Select-Object -First 1)) -and $i -lt [array]::IndexOf($lines, ($lines | Where-Object { $_ -match 'Total identified waste' } | Select-Object -First 1)) })
            }
        }
        # First money token on a line as a decimal, culture-proof for figures under 1000
        # (N2 renders '146.40' or '146,40'; every fixture stays under the thousands separator).
        function script:Get-B10Amount {
            param([string]$Line)
            $m = [regex]::Match($Line, '(\d+)[.,](\d{2})')
            $m.Success | Should -BeTrue -Because "a money line must carry an amount: '$Line'"
            (ConvertTo-StableDecimal $m.Groups[1].Value) + ((ConvertTo-StableDecimal $m.Groups[2].Value) / 100)
        }
        # (a) one plain removable shared mailbox + one RETAIN/NON_HUMAN_PREMIUM downgrade + a
        # Dormant control so the total has a non-shared-mailbox member. The downgrade row's
        # slices (100.00 + 46.40) deliberately do NOT equal its whole-row 146.40 on any single tag.
        $script:b10RowsA = @(
            (New-MockUserRow -UPN 'plain@c.com' -AnnualCost 120 -Savings 120 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' `
                -Tags 'SHARED_MAILBOX' -Breakdown 'SHARED_MAILBOX=120.00')
            (New-MockUserRow -UPN 'retain@c.com' -AnnualCost 195.36 -Savings 146.40 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' `
                -Tags 'SHARED_MAILBOX_RETAIN; NON_HUMAN_PREMIUM' -Breakdown 'NON_HUMAN_PREMIUM=100.00;PBI_SHELFWARE=46.40')
            (New-MockUserRow -UPN 'dorm@c.com' -AnnualCost 400 -Savings 400 -Category 'Dormant' -Tags 'DORMANT' -Breakdown 'DORMANT=400.00')
        )
        # (b) the reference-run shape: two RETAIN + NON_HUMAN_PREMIUM rows, no removable one.
        $script:b10RowsB = @(
            (New-MockUserRow -UPN 'anna@c.com' -AnnualCost 195.36 -Savings 146.40 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' `
                -Tags 'SHARED_MAILBOX_RETAIN; NON_HUMAN_PREMIUM' -Breakdown 'NON_HUMAN_PREMIUM=100.00;PBI_SHELFWARE=46.40')
            (New-MockUserRow -UPN 'personal@c.com' -AnnualCost 195.36 -Savings 146.40 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' `
                -Tags 'SHARED_MAILBOX_RETAIN; NON_HUMAN_PREMIUM' -Breakdown 'NON_HUMAN_PREMIUM=100.00;PBI_SHELFWARE=46.40')
            (New-MockUserRow -UPN 'dorm@c.com' -AnnualCost 400 -Savings 400 -Category 'Dormant' -Tags 'DORMANT' -Breakdown 'DORMANT=400.00')
        )
        $script:b10A = Get-B10Lines -Rows $script:b10RowsA -Stamp 'B10A'
        $script:b10B = Get-B10Lines -Rows $script:b10RowsB -Stamp 'B10B'
    }

    It '(a) a plain SHARED_MAILBOX row stays on the removal line and a NON_HUMAN_PREMIUM carrier moves to the downgrade line, both whole-row' {
        $script:b10A.Remove.Count    | Should -Be 1
        $script:b10A.Downgrade.Count | Should -Be 1
        $script:b10A.Remove[0]    | Should -Match '120[.,]00'
        $script:b10A.Remove[0]    | Should -Match '\(1 flagged\)'
        $script:b10A.Downgrade[0] | Should -Match '146[.,]40' -Because 'whole-row money, not the 100.00 NON_HUMAN_PREMIUM slice'
        $script:b10A.Downgrade[0] | Should -Match '\(1 flagged\)'
        $script:b10A.Downgrade[0] | Should -Not -Match '100[.,]00'
    }

    It '(a) the two lines add back to the category sum, and Total identified waste is the pre-split figure derived from the fixture' {
        # Derived by hand from the fixture, never captured from the previous code:
        #   category 'Shared Mailbox' whole-row = 120 + 146.40 = 266.40
        #   total = 266.40 + Dormant 400 = 666.40 (no disabled/no-activity/shelfware/copilot rows)
        $remove    = Get-B10Amount $script:b10A.Remove[0]
        $downgrade = Get-B10Amount $script:b10A.Downgrade[0]
        ($remove + $downgrade) | Should -Be (266.4d)
        $script:b10A.Total.Count | Should -Be 1
        (Get-B10Amount $script:b10A.Total[0]) | Should -Be (666.4d)
        (Get-B10Amount $script:b10A.Total[0]) | Should -Be ($remove + $downgrade + 400) -Because 'the split moved the label, not the money'
    }

    It '(b) the reference-run shape prints a measured 0 (0 flagged) on the removal line and 292.80 (2 flagged) on the downgrade line' {
        $script:b10B.Remove.Count    | Should -Be 1
        $script:b10B.Downgrade.Count | Should -Be 1
        $script:b10B.Remove[0]    | Should -Match '\b0[.,]00'
        $script:b10B.Remove[0]    | Should -Match '\(0 flagged\)'
        $script:b10B.Remove[0]    | Should -Not -Match '292[.,]80' -Because 'the pre-B10 line put both downgrades under "no license needed"'
        $script:b10B.Downgrade[0] | Should -Match '292[.,]80'
        $script:b10B.Downgrade[0] | Should -Match '\(2 flagged\)'
        $script:b10B.Downgrade[0] | Should -Not -Match '200[.,]00' -Because 'a column-98 slice read (2 x 100.00) must never enter this block'
    }

    It '(b) Total identified waste is unchanged by the split (whole-row 292.80 + Dormant 400)' {
        (Get-B10Amount $script:b10B.Total[0]) | Should -Be (692.8d)
        (Get-B10Amount $script:b10B.Total[0]) | Should -Not -Be ([decimal]600) -Because 'a slice-summed shared-mailbox figure (200) would move the total'
    }

    It '(c) a trimmed CSV without the All Tags column renders ONE neutral unsplit line -- absence of tag evidence never classifies a mailbox as removable (Sol)' {
        $trimmed = @($script:b10RowsA | Select-Object -ExcludeProperty 'All Tags')
        ($trimmed | Where-Object { $_.PSObject.Properties['All Tags'] }).Count | Should -Be 0 -Because 'non-vacuity: the column must really be absent'
        $sum = Build-ExecutiveSummary -UserRows $trimmed -SkuInventoryData @{}
        $txtPath = Export-OptimizationSummaryText -UserRows $trimmed -SummaryRows $sum -OutputFolder $TestDrive -Timestamp 'B10C'
        $txt = Get-Content $txtPath -Raw
        $txt | Should -Match 'Shared mailbox \(removal or downgrade\)  : \S+266[.,]40  \(2 flagged\)'
        $txt | Should -Not -Match 'Shared mailbox \(no license needed\)'
        $txt | Should -Not -Match 'on a premium suite \(downgrade\)'
        $txt | Should -Match 'Total identified waste    : \S+666[.,]40'
    }
    It 'CONTROL: with All Tags present but no NON_HUMAN_PREMIUM carrier the downgrade line is omitted and a HOLD carrier moves to the retained line (audit finding 12)' {
        $rows = @(
            (New-MockUserRow -UPN 'p1@c.com' -AnnualCost 120 -Savings 120 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' -Tags 'SHARED_MAILBOX' -Breakdown 'SHARED_MAILBOX=120.00')
            (New-MockUserRow -UPN 'p2@c.com' -AnnualCost 104 -Savings 0 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' -Tags 'SHARED_MAILBOX_HOLD' -Breakdown '')
        )
        $r = Get-B10Lines -Rows $rows -Stamp 'B10CTRL'
        $r.Downgrade.Count | Should -Be 0
        $r.Remove.Count    | Should -Be 1
        $r.Remove[0] | Should -Match '120[.,]00'
        # Until audit finding 12 the removal line counted the HOLD carrier too (2 flagged), which disagreed with the Tier 1 line:
        # a held mailbox keeps its licence, so it now has the retained line and the removal line counts the one removable mailbox.
        $r.Remove[0] | Should -Match '\(1 flagged\)' -Because 'a HOLD carrier keeps its licence and is not "no license needed"'
    }

    It 'the split is over the PRIMARY partition only: a NON_HUMAN_PREMIUM carrier on another primary enters neither line nor the total' {
        # 025 can win primary on its own (no 020 card) -- that row belongs to the Non-Human
        # Premium exec row, not to this block, exactly as before the split.
        $rows = $script:b10RowsA + @(
            (New-MockUserRow -UPN 'room@c.com' -AnnualCost 195.36 -Savings 146.40 -Category 'Non-Human Account Review' -MailboxType 'RoomMailbox' `
                -Tags 'NON_HUMAN_PREMIUM' -Breakdown 'NON_HUMAN_PREMIUM=146.40')
        )
        $r = Get-B10Lines -Rows $rows -Stamp 'B10PART'
        $r.Downgrade[0] | Should -Match '\(1 flagged\)'
        (Get-B10Amount $r.Downgrade[0]) | Should -Be (146.4d)
        (Get-B10Amount $r.Total[0]) | Should -Be (666.4d) -Because 'the room row was never in the Shared Mailbox category sum'
    }

    It 'the tag read uses the file''s split idiom: separator spacing and a mid-list position do not change the attribution' {
        $rows = @(
            (New-MockUserRow -UPN 'sp@c.com' -AnnualCost 195.36 -Savings 146.40 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' `
                -Tags 'SHARED_MAILBOX_RETAIN;NON_HUMAN_PREMIUM ;STORAGE_WARNING' -Breakdown 'NON_HUMAN_PREMIUM=100.00;PBI_SHELFWARE=46.40')
            (New-MockUserRow -UPN 'near@c.com' -AnnualCost 120 -Savings 120 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' `
                -Tags 'SHARED_MAILBOX; NON_HUMAN_PREMIUM_X' -Breakdown 'SHARED_MAILBOX=120.00')
        )
        $r = Get-B10Lines -Rows $rows -Stamp 'B10SPLIT'
        $r.Downgrade.Count | Should -Be 1
        $r.Downgrade[0] | Should -Match '\(1 flagged\)' -Because 'a whole-token match: NON_HUMAN_PREMIUM_X is not the tag'
        (Get-B10Amount $r.Downgrade[0]) | Should -Be (146.4d)
        $r.Remove[0] | Should -Match '\(1 flagged\)'
        (Get-B10Amount $r.Remove[0]) | Should -Be ([decimal]120)
    }

    It 'the removal line renders before the downgrade line inside the Identified waste block, and keeps its pre-B10 padding' {
        $cost = $script:b10A.Cost
        $cost.Count | Should -Be 2
        $cost[0] | Should -Match 'no license needed'
        $cost[1] | Should -Match 'premium suite \(downgrade\)'
        # The removal line keeps its pre-B10 padding (colon at the block's shared column).
        $cost[0] | Should -Match '^    Shared mailbox \(no license needed\)     : '
    }
}

# ================================================================
# MDO tenant-level compliance notices (EX-01 / EX-15)
# ================================================================
# Two informational count-only "Tenant" rows in the BUSINESS 300-SEAT WARNING's shape:
# count in Users, Amount ALWAYS "" -- OUTSIDE every reconciled subtotal. EX-15 renders
# only when the Safe Attachments SPO/OneDrive/Teams toggle was READ and is ON (an
# unloaded read must never render as a determination); EX-01 renders on any MDO-scoped
# shared-mailbox count > 0 (ruling F2: additive licensing, no delegate discount).

Describe 'MDO tenant-level compliance notices (EX-01 / EX-15)' {

    BeforeAll {
        # Shared fixture rich enough that the reconciled sections all render (a Tier-1
        # money row via Dormant + an unassigned-seat pool SKU), so the invariance test
        # below compares real money rows, not an empty summary.
        function New-ExMdoFixtureRows {
            @(
                New-MockUserRow -UPN 'd1@contoso.com' -Category 'Dormant' -AnnualCost 420 -Savings 420 -Tags 'DORMANT'
                New-MockUserRow -UPN 'ok@contoso.com' -Category 'No Findings' -AnnualCost 420
            )
        }
        function New-ExMdoFixtureSkus {
            @( New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 10 -Consumed 8 )
        }
    }

    Context 'EX-15 workload-protection notice' {

        It 'Renders with the discriminator fragment when loaded + enabled + count > 0 -- Tenant tier, count in Users, empty Amount' {
            $result = Build-ExecutiveSummary -UserRows (New-ExMdoFixtureRows) -SkuInventoryData (New-PaidInventory (New-ExMdoFixtureSkus)) `
                -SubscribedSkus (New-ExMdoFixtureSkus) `
                -AtpPolicyLoaded $true -AtpSpoTeamsOdbEnabled $true -SpoAccessNoMdoCount 3

            $row = @($result | Where-Object { $_.Category -like 'MDO WORKLOAD-PROTECTION NOTICE:*' })
            $row.Count | Should -Be 1
            $row[0].Tier  | Should -BeExactly 'Tenant'
            $row[0].Users | Should -Be 3
            $row[0].'Annual Amount (EUR)' | Should -BeExactly '' -Because 'informational rows are count-only, never money-bearing'
            # Contractual claim + upper-bound framing + BOTH options, per the F9 ruling.
            $row[0].Category | Should -BeLike '*3 licensed users*'
            $row[0].Category | Should -BeLike '*licensing terms*'
            $row[0].Category | Should -BeLike '*upper bound*'
            $row[0].Category | Should -BeLike '*Options: license the remaining population (MDO P1) or disable the workload protection.*'
        }

        It 'MEDIUM-7 -- carries the reclaim-overlap caveat as CONTEXT without changing the count (ruling F9)' {
            # On the reference run 2/2 of the counted seats were already booked for full
            # reclaim (Dormant / No Activity), so the row must not read as "buy N licences"
            # while the same report recommends removing those very seats. F9 forbids
            # activity SHRINKING the count, not disclosing the overlap.
            $result = Build-ExecutiveSummary -UserRows (New-ExMdoFixtureRows) -SkuInventoryData (New-PaidInventory (New-ExMdoFixtureSkus)) `
                -SubscribedSkus (New-ExMdoFixtureSkus) `
                -AtpPolicyLoaded $true -AtpSpoTeamsOdbEnabled $true -SpoAccessNoMdoCount 3

            $row = @($result | Where-Object { $_.Category -like 'MDO WORKLOAD-PROTECTION NOTICE:*' })
            $row[0].Category | Should -BeLike '*may also be recommended for removal or downgrade elsewhere in this report*'
            # The COUNT is untouched by the caveat -- that is the F9 line.
            $row[0].Users | Should -Be 3
            $row[0].Category | Should -BeLike '*3 licensed users*'
        }

        It 'Count of 1 renders the singular noun phrase (no "1 users" class)' {
            $result = Build-ExecutiveSummary -UserRows (New-ExMdoFixtureRows) -SkuInventoryData @{} `
                -AtpPolicyLoaded $true -AtpSpoTeamsOdbEnabled $true -SpoAccessNoMdoCount 1
            $row = @($result | Where-Object { $_.Category -like 'MDO WORKLOAD-PROTECTION NOTICE:*' })
            $row.Count | Should -Be 1
            $row[0].Category | Should -BeLike '*1 licensed user with*'
            $row[0].Category | Should -Not -BeLike '*1 licensed users*'
        }

        It 'ABSENT when the toggle is measured OFF, even with a nonzero count' {
            $result = Build-ExecutiveSummary -UserRows (New-ExMdoFixtureRows) -SkuInventoryData @{} `
                -AtpPolicyLoaded $true -AtpSpoTeamsOdbEnabled $false -SpoAccessNoMdoCount 3
            @($result | Where-Object { $_.Category -like 'MDO WORKLOAD-PROTECTION NOTICE:*' }).Count | Should -Be 0
        }

        It 'ABSENT when the toggle read is UNLOADED, even with enabled=true and a nonzero count (unmeasured never renders as a determination)' {
            # M1 discriminator: a mutant that drops the $AtpPolicyLoaded conjunct renders
            # the row here and fails this control.
            $result = Build-ExecutiveSummary -UserRows (New-ExMdoFixtureRows) -SkuInventoryData @{} `
                -AtpPolicyLoaded $false -AtpSpoTeamsOdbEnabled $true -SpoAccessNoMdoCount 3
            @($result | Where-Object { $_.Category -like 'MDO WORKLOAD-PROTECTION NOTICE:*' }).Count | Should -Be 0
        }

        It 'ABSENT when the shortfall count is 0' {
            $result = Build-ExecutiveSummary -UserRows (New-ExMdoFixtureRows) -SkuInventoryData @{} `
                -AtpPolicyLoaded $true -AtpSpoTeamsOdbEnabled $true -SpoAccessNoMdoCount 0
            @($result | Where-Object { $_.Category -like 'MDO WORKLOAD-PROTECTION NOTICE:*' }).Count | Should -Be 0
        }
    }

    Context 'EX-01 shared-mailbox notice' {

        It 'Renders when the scoped-shared count > 0 -- names the count, the missing-entitlement qualifier and the AVAILABLE supply, empty Amount' {
            $result = Build-ExecutiveSummary -UserRows (New-ExMdoFixtureRows) -SkuInventoryData (New-PaidInventory (New-ExMdoFixtureSkus)) `
                -SubscribedSkus (New-ExMdoFixtureSkus) `
                -MdoScopedSharedCount 2 -MdoUnassignedUnits 8

            $row = @($result | Where-Object { $_.Category -like 'MDO SHARED-MAILBOX NOTICE:*' })
            $row.Count | Should -Be 1
            $row[0].Tier  | Should -BeExactly 'Tenant'
            $row[0].Users | Should -Be 2
            $row[0].'Annual Amount (EUR)' | Should -BeExactly ''
            $row[0].Category | Should -BeLike '*2 shared mailboxes in scope of Defender for Office 365 policies*'
            # HIGH-1: the row must say the counted mailboxes hold NO entitlement of their
            # own -- otherwise it also indicts the ones already licensed correctly.
            $row[0].Category | Should -BeLike '*carrying no Defender for Office 365 entitlement*'
            $row[0].Category | Should -BeLike '*in addition to user licensing*'
            $row[0].Category | Should -BeLike '*8 unassigned Defender-bearing seats currently available in the tenant*'
            $row[0].Category | Should -BeLike '*Options: assign or purchase enough MDO entitlements to cover these mailboxes, or exclude them from the MDO policies.*'
        }

        It 'HIGH-1 -- the supply figure is stated as AVAILABLE seats, never as a prepaid total' {
            # The shipped row read "(tenant holds 299 MDO-bearing seats in total)" on a
            # tenant with 8 free seats and ~47 short: the two figures were not comparable
            # and the reader concluded "compliant". A total-framing must not come back.
            $result = Build-ExecutiveSummary -UserRows (New-ExMdoFixtureRows) -SkuInventoryData @{} `
                -MdoScopedSharedCount 55 -MdoUnassignedUnits 8
            $row = @($result | Where-Object { $_.Category -like 'MDO SHARED-MAILBOX NOTICE:*' })
            $row[0].Category | Should -BeLike '*8 unassigned Defender-bearing seats*'
            $row[0].Category | Should -Not -BeLike '*in total*'
            $row[0].Category | Should -Not -BeLike '*tenant holds*'
        }

        It 'A fully consumed pool renders 0 available -- the shortfall is legible, not hidden' {
            $result = Build-ExecutiveSummary -UserRows (New-ExMdoFixtureRows) -SkuInventoryData @{} `
                -MdoScopedSharedCount 4 -MdoUnassignedUnits 0
            $row = @($result | Where-Object { $_.Category -like 'MDO SHARED-MAILBOX NOTICE:*' })
            $row.Count | Should -Be 1
            $row[0].Category | Should -BeLike '*0 unassigned Defender-bearing seats currently available*'
        }

        It 'Count of 1 renders the singular noun phrases on both figures' {
            $result = Build-ExecutiveSummary -UserRows (New-ExMdoFixtureRows) -SkuInventoryData @{} `
                -MdoScopedSharedCount 1 -MdoUnassignedUnits 1
            $row = @($result | Where-Object { $_.Category -like 'MDO SHARED-MAILBOX NOTICE:*' })
            $row.Count | Should -Be 1
            $row[0].Category | Should -BeLike '*1 shared mailbox in scope*'
            $row[0].Category | Should -BeLike '*1 unassigned Defender-bearing seat currently available*'
            $row[0].Category | Should -Not -BeLike '*1 unassigned Defender-bearing seats*'
        }

        It 'ABSENT when the scoped-shared count is 0' {
            $result = Build-ExecutiveSummary -UserRows (New-ExMdoFixtureRows) -SkuInventoryData @{} `
                -MdoScopedSharedCount 0 -MdoUnassignedUnits 8
            @($result | Where-Object { $_.Category -like 'MDO SHARED-MAILBOX NOTICE:*' }).Count | Should -Be 0
        }
    }

    Context 'Back-compat and reconciliation invariance' {

        It 'A call without any of the new parameters renders neither notice row (back-compat defaults)' {
            $result = Build-ExecutiveSummary -UserRows (New-ExMdoFixtureRows) -SkuInventoryData (New-PaidInventory (New-ExMdoFixtureSkus)) `
                -SubscribedSkus (New-ExMdoFixtureSkus)
            @($result | Where-Object { $_.Category -like 'MDO *NOTICE:*' }).Count | Should -Be 0
        }

        It 'RECONCILIATION INVARIANCE: every non-notice row is byte-identical with and without the two notice rows (M2 discriminator)' {
            $rows = New-ExMdoFixtureRows
            $skus = New-ExMdoFixtureSkus
            $with = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus `
                -AtpPolicyLoaded $true -AtpSpoTeamsOdbEnabled $true -SpoAccessNoMdoCount 3 `
                -MdoScopedSharedCount 2 -MdoUnassignedUnits 8
            $without = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus

            $serialize = { param($r) @($r | ForEach-Object {
                "$($_.Tier)|$($_.Category)|$($_.Users)|$($_.'Annual Amount (EUR)')|$($_.'Pct of Spend')"
            }) }
            $withLines    = & $serialize $with
            $withoutLines = & $serialize $without

            # Non-vacuity: the shared fixture really produces reconciled money rows.
            ($withoutLines -join "`n") | Should -BeLike '*POOL WASTE TOTAL*'
            ($withoutLines -join "`n") | Should -Match 'Tier 1'

            $withNonNotice = @($withLines | Where-Object { $_ -notlike 'Tenant|MDO WORKLOAD-PROTECTION NOTICE:*' -and $_ -notlike 'Tenant|MDO SHARED-MAILBOX NOTICE:*' })
            ($withNonNotice -join "`n") | Should -BeExactly ($withoutLines -join "`n") -Because 'the notices are informational -- no reconciled subtotal may move'

            # The only delta is exactly the two Tenant notice rows -- and a mutant that
            # writes the count into the Amount column (M2) breaks the Amount pin here.
            $delta = @($withLines | Where-Object { $_ -notin $withoutLines })
            $delta.Count | Should -Be 2
            foreach ($d in $delta) {
                $d | Should -BeLike 'Tenant|MDO *NOTICE:*'
                ($d -split '\|')[3] | Should -BeExactly '' -Because 'Amount stays empty on both notice rows'
            }
        }
    }
}

# ================================================================
# EX-01 / EX-15 narrative twins in the .txt (LICENSING COMPLIANCE)
# ================================================================
# The exec CSV those two rows live in reaches NO customer deliverable: M365-AssessmentDoc.ps1
# parses only M365_OptimizationSummary_*.txt, M365-SummaryXLS.ps1 deletes the Executive
# Summary tab, and the heatmap filters exec rows by Tier and reads exactly one 'Tenant' row
# (the Teams Rooms TENANT RIGHT-SIZING TOTAL, 2026-10-11 -- neither of these two). So each
# row has a narrative twin in Export-OptimizationSummaryText's LICENSING COMPLIANCE section
# -- the one section whose lines the Word report actually renders.
#
# Three things are pinned here, in increasing order of what they protect:
#   1. Presence/absence per gate state, including every unmeasured control.
#   2. GATE PARITY -- a behavioural matrix comparing the CSV row and the .txt line across
#      the whole gate-state space, so neither side can move alone (wording-independent:
#      it compares presence, not text, and would survive any rewording of either surface).
#   3. THE POINT OF THE FEATURE -- the real, currently-shipped M365-AssessmentDoc.ps1 parse
#      block, extracted between literal ASCII anchors and executed over the real .txt, lands
#      both twins in $result.compliance (which generate-report.js renders as the 'Licensing
#      Compliance' key/value table) while leaving every other parsed field untouched.

Describe 'EX-01 / EX-15 narrative twins in the .txt (LICENSING COMPLIANCE)' {

    BeforeAll {
        function New-ExTxtFixtureRows {
            @(
                New-MockUserRow -UPN 'd1@contoso.com' -Category 'Dormant' -AnnualCost 420 -Savings 420 -Tags 'DORMANT'
                New-MockUserRow -UPN 'ok@contoso.com' -Category 'No Findings' -AnnualCost 420
            )
        }

        # Writes a real .txt through the shipped writer and returns its lines. -Extra
        # (never $Args -- that name is an automatic variable) carries the notice
        # parameters under test; omitting it exercises the back-compat defaults.
        function New-ExTxtLines {
            param([hashtable]$Extra = @{}, [string]$Stamp = 'EXTXT00')
            $rows = New-ExTxtFixtureRows
            $call = @{
                UserRows          = $rows
                SummaryRows       = (Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{})
                OutputFolder      = $TestDrive
                Timestamp         = $Stamp
                TenantDisplayName = 'Contoso'
            }
            foreach ($k in $Extra.Keys) { $call[$k] = $Extra[$k] }
            Get-Content -LiteralPath (Export-OptimizationSummaryText @call) -Encoding UTF8
        }

        # The two twin lines, located by their LABEL only -- deliberately not by their prose,
        # so a reworded notice still passes and only a moved/renamed row fails.
        # EVERY call site wraps this in @(): a single-element array is UNWRAPPED on return,
        # and $hit[0] on a bare string yields its first CHARACTER, which silently turns a
        # content assertion into a one-space comparison (it fails, but for the wrong reason,
        # and .Count still reads 1 so a presence check looks fine).
        function Get-ExTxtLine {
            param([AllowEmptyCollection()][string[]]$Lines, [ValidateSet('15', '01')][string]$Which)
            $pattern = if ($Which -eq '15') { '^\s*MDO workload protection\s*:' } else { '^\s*MDO shared mailbox scope\s*:' }
            @($Lines | Where-Object { $_ -match $pattern })
        }
    }

    Context 'EX-15 workload-protection twin' {

        It 'Renders when loaded + enabled + count > 0, inside the LICENSING COMPLIANCE section, carrying the contractual claim, the upper-bound framing and BOTH options' {
            $lines = New-ExTxtLines -Stamp 'EXTXT01' -Extra @{
                AtpPolicyLoaded = $true; AtpSpoTeamsOdbEnabled = $true; SpoAccessNoMdoCount = 3
            }
            $hit = @(Get-ExTxtLine -Lines $lines -Which '15')
            $hit.Count | Should -Be 1

            # It must sit UNDER the LICENSING COMPLIANCE header and BEFORE the next section
            # header -- that placement is what routes it into $result.compliance.
            $secIdx  = [array]::FindIndex([string[]]$lines, [Predicate[string]] { param($l) $l -match '^LICENSING COMPLIANCE\s*\(' })
            $nextIdx = [array]::FindIndex([string[]]$lines, $secIdx + 1, [Predicate[string]] { param($l) $l -match '^DATA QUALITY:' })
            $secIdx  | Should -BeGreaterThan -1
            $nextIdx | Should -BeGreaterThan $secIdx
            $lineIdx = [array]::IndexOf([string[]]$lines, $hit[0])
            $lineIdx | Should -BeGreaterThan $secIdx
            $lineIdx | Should -BeLessThan $nextIdx

            $hit[0] | Should -BeLike '*3 licensed users with SharePoint/OneDrive access but no Defender for Office 365 entitlement*'
            $hit[0] | Should -BeLike '*licensing terms require every user with such access to be MDO-licensed*'
            $hit[0] | Should -BeLike '*upper bound*'
            $hit[0] | Should -BeLike '*may also be recommended for removal or downgrade elsewhere in this report*'
            $hit[0] | Should -BeLike '*Options: license the remaining population (MDO P1), or disable the workload protection.*'
        }

        It 'Count of 1 renders the singular noun phrase (no "1 licensed users" class)' {
            $lines = New-ExTxtLines -Stamp 'EXTXT02' -Extra @{
                AtpPolicyLoaded = $true; AtpSpoTeamsOdbEnabled = $true; SpoAccessNoMdoCount = 1
            }
            $hit = @(Get-ExTxtLine -Lines $lines -Which '15')
            $hit.Count | Should -Be 1
            $hit[0] | Should -BeLike '*1 licensed user with*'
            $hit[0] | Should -Not -BeLike '*1 licensed users*'
        }

        It 'ABSENT when the toggle is measured OFF, even with a nonzero count' {
            $lines = New-ExTxtLines -Stamp 'EXTXT03' -Extra @{
                AtpPolicyLoaded = $true; AtpSpoTeamsOdbEnabled = $false; SpoAccessNoMdoCount = 3
            }
            @(Get-ExTxtLine -Lines $lines -Which '15').Count | Should -Be 0
        }

        It 'ABSENT when the toggle read is UNLOADED, even with enabled=true and a nonzero count (unmeasured never renders as a determination)' {
            # Mutation M-A discriminator: dropping the $AtpPolicyLoaded conjunct from the
            # .txt gate renders the line here and fails this control.
            $lines = New-ExTxtLines -Stamp 'EXTXT04' -Extra @{
                AtpPolicyLoaded = $false; AtpSpoTeamsOdbEnabled = $true; SpoAccessNoMdoCount = 3
            }
            @(Get-ExTxtLine -Lines $lines -Which '15').Count | Should -Be 0
        }

        It 'ABSENT when the shortfall count is 0' {
            $lines = New-ExTxtLines -Stamp 'EXTXT05' -Extra @{
                AtpPolicyLoaded = $true; AtpSpoTeamsOdbEnabled = $true; SpoAccessNoMdoCount = 0
            }
            @(Get-ExTxtLine -Lines $lines -Which '15').Count | Should -Be 0
        }
    }

    Context 'EX-01 shared-mailbox twin' {

        It 'Renders when the scoped-shared count > 0 -- names the count, the missing-entitlement qualifier, the AVAILABLE supply and BOTH options' {
            $lines = New-ExTxtLines -Stamp 'EXTXT06' -Extra @{ MdoScopedSharedCount = 2; MdoUnassignedUnits = 8 }
            $hit = @(Get-ExTxtLine -Lines $lines -Which '01')
            $hit.Count | Should -Be 1
            $hit[0] | Should -BeLike '*2 shared mailboxes in scope of Defender for Office 365 policies*'
            $hit[0] | Should -BeLike '*carrying no Defender for Office 365 entitlement*'
            $hit[0] | Should -BeLike '*in addition to user licensing*'
            $hit[0] | Should -BeLike '*8 unassigned Defender-bearing seats currently available in the tenant*'
            $hit[0] | Should -BeLike '*Options: assign or purchase enough MDO entitlements to cover these mailboxes, or exclude them from the MDO policies.*'
            # HIGH-1 twin: the supply figure is AVAILABLE seats, never a prepaid total.
            $hit[0] | Should -Not -BeLike '*in total*'
            $hit[0] | Should -Not -BeLike '*tenant holds*'
        }

        It 'Count of 1 renders the singular noun phrases on both figures' {
            $lines = New-ExTxtLines -Stamp 'EXTXT07' -Extra @{ MdoScopedSharedCount = 1; MdoUnassignedUnits = 1 }
            $hit = @(Get-ExTxtLine -Lines $lines -Which '01')
            $hit.Count | Should -Be 1
            $hit[0] | Should -BeLike '*1 shared mailbox in scope*'
            $hit[0] | Should -BeLike '*1 unassigned Defender-bearing seat currently available*'
            $hit[0] | Should -Not -BeLike '*1 unassigned Defender-bearing seats*'
        }

        It 'A fully consumed pool renders 0 available -- the shortfall stays legible' {
            $lines = New-ExTxtLines -Stamp 'EXTXT08' -Extra @{ MdoScopedSharedCount = 4; MdoUnassignedUnits = 0 }
            $hit = @(Get-ExTxtLine -Lines $lines -Which '01')
            $hit.Count | Should -Be 1
            $hit[0] | Should -BeLike '*0 unassigned Defender-bearing seats currently available*'
        }

        It 'ABSENT when the scoped-shared count is 0' {
            # Mutation M-B discriminator: relaxing the .txt gate to -ge 0 renders the line
            # here (with a "0 shared mailboxes" claim) and fails this control.
            $lines = New-ExTxtLines -Stamp 'EXTXT09' -Extra @{ MdoScopedSharedCount = 0; MdoUnassignedUnits = 8 }
            @(Get-ExTxtLine -Lines $lines -Which '01').Count | Should -Be 0
        }
    }

    Context 'Back-compat' {

        It 'A call without any of the new parameters renders neither twin (defaults), and the section itself is unchanged' {
            $lines = New-ExTxtLines -Stamp 'EXTXT10'
            @(Get-ExTxtLine -Lines $lines -Which '15').Count | Should -Be 0
            @(Get-ExTxtLine -Lines $lines -Which '01').Count | Should -Be 0
            # Non-vacuity: the section really did render, so "absent" means absent, not
            # "the whole section vanished".
            @($lines | Where-Object { $_ -match '^LICENSING COMPLIANCE\s*\(' }).Count | Should -Be 1
            @($lines | Where-Object { $_ -match '^\s*License assignment errors\s*:' }).Count | Should -Be 1
        }
    }

    Context 'GATE PARITY -- the twin and the exec CSV row can never drift apart' {

        It 'Across the whole gate-state space, the .txt line is present exactly when the exec CSV row is' {
            # Behavioural, not textual: it compares PRESENCE on both surfaces, so rewording
            # either one leaves it green while any gate change on either side breaks it.
            # Each state below flips exactly one conjunct away from the all-on case.
            $states = @(
                @{ Name = 'all on';        L = $true;  E = $true;  S = 3; M = 2 }
                @{ Name = 'toggle off';    L = $true;  E = $false; S = 3; M = 2 }
                @{ Name = 'unloaded';      L = $false; E = $true;  S = 3; M = 2 }
                @{ Name = 'spo count 0';   L = $true;  E = $true;  S = 0; M = 2 }
                @{ Name = 'shared count 0';L = $true;  E = $true;  S = 3; M = 0 }
                @{ Name = 'all off';       L = $false; E = $false; S = 0; M = 0 }
            )
            $rows = New-ExTxtFixtureRows
            $seen15 = @(); $seen01 = @()
            $i = 0
            foreach ($st in $states) {
                $i++
                $csv = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} `
                    -AtpPolicyLoaded $st.L -AtpSpoTeamsOdbEnabled $st.E `
                    -SpoAccessNoMdoCount $st.S -MdoScopedSharedCount $st.M -MdoUnassignedUnits 8
                $lines = New-ExTxtLines -Stamp ("EXPAR{0:00}" -f $i) -Extra @{
                    AtpPolicyLoaded = $st.L; AtpSpoTeamsOdbEnabled = $st.E
                    SpoAccessNoMdoCount = $st.S; MdoScopedSharedCount = $st.M; MdoUnassignedUnits = 8
                }

                $csv15 = @($csv | Where-Object { $_.Category -like 'MDO WORKLOAD-PROTECTION NOTICE:*' }).Count -gt 0
                $csv01 = @($csv | Where-Object { $_.Category -like 'MDO SHARED-MAILBOX NOTICE:*' }).Count -gt 0
                $txt15 = @(Get-ExTxtLine -Lines $lines -Which '15').Count -gt 0
                $txt01 = @(Get-ExTxtLine -Lines $lines -Which '01').Count -gt 0

                $txt15 | Should -Be $csv15 -Because "EX-15 gates must agree on state '$($st.Name)'"
                $txt01 | Should -Be $csv01 -Because "EX-01 gates must agree on state '$($st.Name)'"
                $seen15 += $csv15; $seen01 += $csv01
            }
            # Non-vacuity: a matrix in which one surface never fires would pass trivially.
            ($seen15 | Where-Object { $_ }).Count | Should -BeGreaterThan 0
            ($seen15 | Where-Object { -not $_ }).Count | Should -BeGreaterThan 0
            ($seen01 | Where-Object { $_ }).Count | Should -BeGreaterThan 0
            ($seen01 | Where-Object { -not $_ }).Count | Should -BeGreaterThan 0
        }

        It 'The legacy Dynamics 365 Marketing notice (2026-10-12) joins the matrix: its .txt twin is present exactly when its exec CSV row is, over holders 0 / 1 / 2 and a look-alike spelling' {
            # Same behavioural idiom as the matrix above (presence on both surfaces, never wording), with its own gate: the number of
            # accounts whose 'Assigned Licenses' holds the part number D365_MARKETING_USER, counted from the user rows by both writers.
            $mk = {
                param($Upn, $Licenses)
                New-MockUserRow -UPN $Upn -AnnualCost 420 -Licenses $Licenses
            }
            $states = @(
                @{ Name = 'two holders'; Rows = @((& $mk 'm1@contoso.com' 'SPB; D365_MARKETING_USER'), (& $mk 'm2@contoso.com' 'D365_MARKETING_USER'), (& $mk 'ok@contoso.com' 'SPE_E3')) }
                @{ Name = 'one holder';  Rows = @((& $mk 'm1@contoso.com' 'D365_MARKETING_USER'), (& $mk 'ok@contoso.com' 'SPE_E3')) }
                @{ Name = 'no holder';   Rows = @((& $mk 'ok@contoso.com' 'SPE_E3')) }
                @{ Name = 'look-alike';  Rows = @((& $mk 'x@contoso.com' 'D365_MARKETING_USER_PLUS; SPE_E3')) }
            )
            $seenOn = 0; $seenOff = 0; $i = 0
            foreach ($st in $states) {
                $i++
                $csv = Build-ExecutiveSummary -UserRows $st.Rows -SkuInventoryData @{}
                $path = Export-OptimizationSummaryText -UserRows $st.Rows -SummaryRows $csv -OutputFolder $TestDrive -Timestamp ("EXLM{0:00}" -f $i)
                $lines = @(Get-Content -LiteralPath $path -Encoding UTF8)
                $csvHas = @($csv | Where-Object { $_.Category -like 'Legacy Dynamics 365 Marketing user licences:*' }).Count -gt 0
                $txtHas = @($lines | Where-Object { $_ -match '^\s*Legacy Marketing licences\s*:' }).Count -gt 0
                $txtHas | Should -Be $csvHas -Because "the legacy Marketing gates must agree on state '$($st.Name)'"
                if ($csvHas) { $seenOn++ } else { $seenOff++ }
            }
            $seenOn | Should -BeGreaterThan 0 -Because 'non-vacuity: a matrix in which neither surface fires would pass trivially'
            $seenOff | Should -BeGreaterThan 0
        }
    }

    Context 'THE POINT -- the twins reach the Word document through the real AssessmentDoc parser' {

        BeforeAll {
            # Same idiom as tests/AssessmentDoc.Tests.ps1's Invoke-TilesBlockFixture: pull the
            # REAL, currently-shipped parse code out of M365-AssessmentDoc.ps1 between two
            # unique ASCII-only literal anchors (IndexOf, not regex) and run it, so this proves
            # the shipped behaviour rather than a hand-written stand-in. The block DECLARES
            # $result itself, so it is DOT-sourced (`.`, not `&`) -- under `&` the hashtable
            # would be created in the child scope and never come back.
            function script:Invoke-AssessmentDocParse {
                # [AllowEmptyString()] is load-bearing: a real summary .txt contains blank
                # separator lines, and a Mandatory [string[]] rejects the whole argument on
                # the first empty element ("cannot bind ... because it is an empty string").
                param([Parameter(Mandatory)][AllowEmptyString()][string[]]$TxtLines)
                $docSrc = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-AssessmentDoc.ps1" -Raw
                $startMarker = 'function Get-LineValue([string]$line) {'
                $endMarker   = '$heatmapHtml = Resolve-LoaRunCompanion -AnchorPath $SummaryFile'
                $si = $docSrc.IndexOf($startMarker)
                $ei = $docSrc.IndexOf($endMarker)
                if ($si -lt 0 -or $ei -le $si) {
                    throw 'Could not locate the .txt parse block anchors in M365-AssessmentDoc.ps1 -- source shape changed, update this test harness'
                }
                $CustomerName = 'FixtureCo'   # the block seeds $result.customerName from it
                $lines = $TxtLines
                . ([scriptblock]::Create("Set-StrictMode -Version Latest`n" + $docSrc.Substring($si, $ei - $si)))
                return $result
            }
        }

        It 'HARNESS NON-VACUITY: the extracted block is the real parser -- it populates the pre-existing compliance rows too' {
            $parsed = Invoke-AssessmentDocParse -TxtLines (New-ExTxtLines -Stamp 'EXDOC00')
            @($parsed.compliance | Where-Object { $_[0] -eq 'Conditional Access (no P1)' }).Count | Should -Be 1
            $parsed.tenantId | Should -BeExactly 'Contoso'
        }

        It 'BOTH twins land in $result.compliance as key/value rows -- the field generate-report.js renders as the "Licensing Compliance" table' {
            $lines = New-ExTxtLines -Stamp 'EXDOC01' -Extra @{
                AtpPolicyLoaded = $true; AtpSpoTeamsOdbEnabled = $true; SpoAccessNoMdoCount = 3
                MdoScopedSharedCount = 2; MdoUnassignedUnits = 8
            }
            $parsed = Invoke-AssessmentDocParse -TxtLines $lines

            $r15 = @($parsed.compliance | Where-Object { $_[0] -eq 'MDO workload protection' })
            $r01 = @($parsed.compliance | Where-Object { $_[0] -eq 'MDO shared mailbox scope' })
            $r15.Count | Should -Be 1 -Because 'a label carrying a colon, or a value not starting with a digit, would drop the row entirely'
            $r01.Count | Should -Be 1

            # kvTable() renders any row whose value is non-empty, so the whole narrative
            # reaches the document -- the parser's own '<-' split is a no-op (it splits on
            # U+2190 while SummaryEngine writes ASCII '<-').
            $r15[0][1] | Should -BeLike '3 licensed users*'
            $r15[0][1] | Should -BeLike '*licensing terms require every user with such access to be MDO-licensed*'
            $r15[0][1] | Should -BeLike '*upper bound*'
            $r15[0][1] | Should -BeLike '*Options: license the remaining population (MDO P1), or disable the workload protection.*'
            $r01[0][1] | Should -BeLike '2 shared mailboxes*'
            $r01[0][1] | Should -BeLike '*8 unassigned Defender-bearing seats currently available in the tenant*'
            $r01[0][1] | Should -BeLike '*Options: assign or purchase enough MDO entitlements to cover these mailboxes, or exclude them from the MDO policies.*'
        }

        It 'NO COLLISION: every other parsed field is byte-identical with and without the twins' {
            # The twins carry no ':<euro>' text (so the Tier 1/Tier 2 money parsers cannot see
            # them) and start with neither a section-header token nor 'Tenant:' (so they cannot
            # be swallowed as a header or clobber the tenant id).
            $base = New-ExTxtLines -Stamp 'EXDOC02'
            $with = New-ExTxtLines -Stamp 'EXDOC03' -Extra @{
                AtpPolicyLoaded = $true; AtpSpoTeamsOdbEnabled = $true; SpoAccessNoMdoCount = 3
                MdoScopedSharedCount = 2; MdoUnassignedUnits = 8
            }
            $pBase = Invoke-AssessmentDocParse -TxtLines $base
            $pWith = Invoke-AssessmentDocParse -TxtLines $with

            $fingerprint = {
                param($p)
                @(
                    "tenantId=$($p.tenantId)"
                    "spend=$($p.totalAnnualSpend)"
                    "pot=$($p.optimizationPotential)"
                    "potExact=$($p.optimizationPotentialExact)"
                    "pct=$($p.optimizationPct)"
                    "other=$($p.otherSavings)"
                    "t1sub=$($p.tier1.subtotal)"
                    "t2sub=$($p.tier2.subtotal)"
                    "t1=$(@($p.tier1.items | ForEach-Object { "$($_.category)/$($_.amount)/$($_.count)" }) -join ';')"
                    "t2=$(@($p.tier2.items | ForEach-Object { "$($_.category)/$($_.amount)/$($_.count)" }) -join ';')"
                    "pool=$($p.poolWaste.total)/$(@($p.poolWaste.items | ForEach-Object { $_.sku }) -join ';')"
                    "acct=$(@($p.accountFlags | ForEach-Object { "$($_[0])=$($_[1])" }) -join ';')"
                    "activity=$(@($p.activityFlags | ForEach-Object { "$($_[0])=$($_[1])" }) -join ';')"
                    "quick=$(@($p.quickWins | ForEach-Object { "$($_[0])=$($_[1])" }) -join ';')"
                    "rs=$(@($p.rightSizing | ForEach-Object { "$($_[0])=$($_[1])" }) -join ';')"
                    "subs=$(@($p.subscriptionAlerts | ForEach-Object { "$($_.sku)/$($_.status)/$($_.days)" }) -join ';')"
                    "recdist=$(@($p.recDistribution | ForEach-Object { "$($_.category)=$($_.count)" }) -join ';')"
                    "cloudpc=$(@($p.cloudPc | ForEach-Object { "$($_[0])=$($_[1])" }) -join ';')"
                    "copilot=$($p.copilot.totalHolders)/$($p.copilot.activeCount)/$($p.copilot.watchlistCount)/$($p.copilot.reclaimCount)"
                    "depts=$(@($p.departments | ForEach-Object { "$($_.name)/$($_.users)/$($_.cost)" }) -join ';')"
                ) -join "`n"
            }
            $fpBase = & $fingerprint $pBase
            # Non-vacuity: the fixture really populates these fields, so "identical" is a
            # claim about real content rather than about two empty strings.
            $fpBase | Should -BeLike '*tenantId=Contoso*'
            $fpBase | Should -Match 'acct=\w'
            & $fingerprint $pWith | Should -BeExactly $fpBase

            # ... and the ONLY delta anywhere in the parse is the two new compliance rows.
            $cBase = @($pBase.compliance | ForEach-Object { "$($_[0])||$($_[1])" })
            $cWith = @($pWith.compliance | ForEach-Object { "$($_[0])||$($_[1])" })
            $delta = @($cWith | Where-Object { $_ -notin $cBase })
            $delta.Count | Should -Be 2
            @($cBase | Where-Object { $_ -notin $cWith }).Count | Should -Be 0
        }

        It 'the Purview twin lands in $result.compliance -- the field generate-report.js renders as the Licensing Compliance table' {
            $lines = New-ExTxtLines -Stamp 'PVDOC01' -Extra @{
                PurviewDlpCount = 0; PurviewLabelCount = 0; PurviewRetentionCount = 0
            }
            $parsed = Invoke-AssessmentDocParse -TxtLines $lines
            $row = @($parsed.compliance | Where-Object { $_[0] -eq 'Purview deployment' })
            $row.Count | Should -Be 1 -Because 'a label carrying a colon, or a value not starting with a digit, drops the row entirely -- the COMPLIANCE parser in M365-AssessmentDoc.ps1 requires ":\s*\d+" and its zero-count skip drops a bare 0'
            $row[0][1] | Should -BeLike '0 DLP policies*'
            $row[0][1] | Should -BeLike '*labels only when active*'
        }

        It 'a NON-DLP-leading line still reaches the Word payload (labels-only, retention-only)' {
            # The other parser test uses D=0, so the value always led with '0 DLP policies'.
            # M365-AssessmentDoc.ps1's COMPLIANCE test needs ':\s*\d+' -- if the labels or retention clause
            # ever stopped leading with a digit, the .txt line would still be PRESENT (so the
            # parity matrix stays green) while the Word row vanished. Isolate each axis.
            $cases = @(
                @{ Stamp = 'PVDOC03'; D = -1; L = 0;  R = -1; Lead = '0 sensitivity labels*' }
                @{ Stamp = 'PVDOC04'; D = -1; L = -1; R = 0;  Lead = '0 retention policies*' }
            )
            foreach ($c in $cases) {
                $lines = New-ExTxtLines -Stamp $c.Stamp -Extra @{
                    PurviewDlpCount = $c.D; PurviewLabelCount = $c.L; PurviewRetentionCount = $c.R
                }
                $parsed = Invoke-AssessmentDocParse -TxtLines $lines
                $row = @($parsed.compliance | Where-Object { $_[0] -eq 'Purview deployment' })
                $row.Count | Should -Be 1 -Because "the $($c.Stamp) shape must survive the real parser, not just appear in the .txt"
                $row[0][1] | Should -BeLike $c.Lead -Because 'the captured value must lead with a digit'
            }
        }

        It 'a DEPLOYED tenant contributes no Purview row to the Word payload' {
            $lines = New-ExTxtLines -Stamp 'PVDOC02' -Extra @{
                PurviewDlpCount = 3; PurviewLabelCount = 5; PurviewRetentionCount = 1
            }
            $parsed = Invoke-AssessmentDocParse -TxtLines $lines
            @($parsed.compliance | Where-Object { $_[0] -eq 'Purview deployment' }).Count | Should -Be 0
        }
    }
}


Describe 'Posture rows survive the entitlement suffix on coverage cells' {
    # OutputWriter now emits 'Advanced (entitlement)' rather than a bare 'Advanced'. The six
    # posture counters ($secBasic/$secAdv/$secE5 and $compBasic/$compAdv/$compE5 in SummaryEngine.psm1) read those cells; left on
    # -eq they would all silently drop to zero and six executive-summary rows would read 0.
    # A grep anchored on "Coverage'] -eq" misses them entirely -- they are written
    # $_.'Security Coverage' -eq, with no bracket.
    It 'counts suffixed coverage values' {
        $rows = @(
            (New-MockUserRow -UPN 'a@x.com' -SecurityCoverage 'Advanced (entitlement)' -ComplianceCoverage 'Advanced (entitlement)'),
            (New-MockUserRow -UPN 'b@x.com' -SecurityCoverage 'E5-equivalent (entitlement)' -ComplianceCoverage 'Basic (entitlement)')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        (($result | Where-Object { $_.Tier -eq 'Posture' -and $_.Category -eq 'Security: Advanced' }).Users) | Should -Be 1
        (($result | Where-Object { $_.Tier -eq 'Posture' -and $_.Category -eq 'Security: E5-equivalent' }).Users) | Should -Be 1
        (($result | Where-Object { $_.Tier -eq 'Posture' -and $_.Category -eq 'Compliance: Advanced' }).Users) | Should -Be 1
        (($result | Where-Object { $_.Tier -eq 'Posture' -and $_.Category -eq 'Compliance: Basic' }).Users) | Should -Be 1
    }

    It 'still counts the legacy unsuffixed form (back-compat for a trimmed or older CSV)' {
        $rows = @((New-MockUserRow -UPN 'a@x.com' -SecurityCoverage 'Advanced' -ComplianceCoverage 'Advanced'))
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        (($result | Where-Object { $_.Tier -eq 'Posture' -and $_.Category -eq 'Security: Advanced' }).Users) | Should -Be 1
    }

    It 'does not let Advanced swallow E5-equivalent or vice versa' {
        $rows = @((New-MockUserRow -UPN 'a@x.com' -SecurityCoverage 'E5-equivalent (entitlement)' -ComplianceCoverage 'None'))
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        (($result | Where-Object { $_.Tier -eq 'Posture' -and $_.Category -eq 'Security: Advanced' }).Users) | Should -Be 0
        (($result | Where-Object { $_.Tier -eq 'Posture' -and $_.Category -eq 'Security: E5-equivalent' }).Users) | Should -Be 1
    }
}

Describe 'Unused Premium Add-Ons is counted, not priced at zero' {
    # Run 20260831_081535: the sole INACTIVE_ADDON carrier had primary category
    # 'Shared Mailbox Candidate', so the row's tag-based count said 1 while its
    # category-based money said 0 -- printing "1 user / EUR 0,00" for a finding whose own
    # Savings Breakdown reads INACTIVE_ADDON=145.20. A printed zero asserts there is no
    # money here. Blank says the euros sit elsewhere, which is the treatment the Copilot
    # Watchlist row already gets. Blank contributes nothing to $tier1Total (derived
    # independently in Export-OptimizationSummaryText), so reconciliation is untouched.
    It 'renders count-only when the euros are booked under another primary finding' {
        $rows = @(
            (New-MockUserRow -UPN 'c@x.com' -AnnualCost 588.48 -Savings 588.48 `
                -Category 'Shared Mailbox Candidate' -Tags 'SHARED_MBX_CANDIDATE;INACTIVE_ADDON' `
                -Breakdown 'SHARED_MBX_CANDIDATE=567.72;INACTIVE_ADDON=145.20')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        # Tier 2 since 2026-11-09 (095's card is Tier 2; the rows follow the card's tier).
        $addOnRow = $result | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Unused Premium Add-Ons*' }
        $addOnRow.Users | Should -Be 1
        $addOnRow.'Annual Amount (EUR)' | Should -BeNullOrEmpty -Because 'a printed 0 claims the finding is worth nothing; it is worth 145.20, booked elsewhere'
    }

    It 'CONTROL: still prints the amount when the category genuinely books money' {
        $rows = @(
            (New-MockUserRow -UPN 'd@x.com' -AnnualCost 145.20 -Savings 145.20 `
                -Category 'Shelfware' -Tags 'INACTIVE_ADDON' -Breakdown 'INACTIVE_ADDON=145.20')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $addOnRow = $result | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Unused Premium Add-Ons*' }
        (ConvertTo-StableDecimal $addOnRow.'Annual Amount (EUR)') | Should -Be (145.2d)
    }

    It 'keeps the Category label byte-identical (pinned by the ''shelfware row label'' It of this file)' {
        $rows = @((New-MockUserRow -UPN 'c@x.com' -Category 'Shared Mailbox Candidate' -Tags 'INACTIVE_ADDON'))
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $addOnRow = $result | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Unused Premium Add-Ons*' }
        $addOnRow.Category | Should -Be 'Unused Premium Add-Ons (Visio/Project/PBI/Audio Conf)' -Because 'the explanatory wording belongs in the .txt zero branch, not in a pinned label'
    }

    It 'does not disturb the Tier 1 subtotal' {
        # TWO rows on purpose. With a single capped row the expected subtotal (588.48) is
        # also what several WRONG summing methods land on -- including one that
        # double-counts the add-on slice against the cap, which is the exact failure class
        # this change is about. Adding a second, differently-categorised Tier-1 row makes
        # the expected total a genuine sum that an accidental match is unlikely to hit.
        $rows = @(
            (New-MockUserRow -UPN 'c@x.com' -AnnualCost 588.48 -Savings 588.48 `
                -Category 'Shared Mailbox Candidate' -Tags 'SHARED_MBX_CANDIDATE;INACTIVE_ADDON' `
                -Breakdown 'SHARED_MBX_CANDIDATE=567.72;INACTIVE_ADDON=145.20'),
            (New-MockUserRow -UPN 'e@x.com' -AnnualCost 100 -Savings 100 `
                -Category 'Dormant' -Tags 'DORMANT' -Breakdown 'DORMANT=100.00')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        # The whole-cost Shared Mailbox Candidate row is 030/040's Tier 1 fork, so 588.48 + the Dormant 100 is the Tier 1
        # subtotal; a blanked display cell touches no subtotal.
        $sub = ($result | Where-Object { $_.Tier -eq 'Tier 1' -and $_.Category -match 'SUBTOTAL' }).'Annual Amount (EUR)'
        (ConvertTo-StableDecimal $sub) | Should -Be (688.48d) -Because 'the subtotal sums per-user rows by their own tier and must be unaffected by a blanked display cell'
    }

    It 'a NEGATIVE category total is shown, not softened into the count-only wording' {
        # The condition is -ne 0, not -gt 0. Compliance netting can in principle drive a
        # category total below zero, and a negative is a real figure the reader must see --
        # blanking it would report actual money movement as "may be attributed elsewhere".
        $rows = @(
            (New-MockUserRow -UPN 'f@x.com' -AnnualCost 100 -Savings -25 `
                -Category 'Shelfware' -Tags 'INACTIVE_ADDON' -Breakdown 'INACTIVE_ADDON=-25.00')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $addOnRow = $result | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Unused Premium Add-Ons*' }
        $addOnRow.'Annual Amount (EUR)' | Should -Not -BeNullOrEmpty -Because 'only an exact zero means nothing was booked under this category'
        # Assert the VALUE, not just non-emptiness: a regression writing 0, or a positive
        # figure, or the absolute value, would all pass a non-empty check while reporting
        # the wrong money.
        (ConvertTo-StableDecimal $addOnRow.'Annual Amount (EUR)') | Should -Be ([decimal]-25)
    }
}

Describe 'PURVIEW DEPLOYMENT NOTICE' {
    # The tenant's Purview CONFIGURATION state, collected on every run since
    # ComplianceCollection existed and dropped every time, while the per-user column reports
    # ENTITLEMENT. Built to PR #227's shape: optional params defaulting to emit-nothing, a
    # narrative twin, and a behavioural parity matrix so the two surfaces cannot diverge.
    BeforeAll {
        # ONE list, checked against BOTH surfaces. An exec-only pin leaves the narrative free
        # to carry the banned claim -- and the narrative is the string the Word report renders.
        # Extend this list; never fork it.
        $script:pvBannedClaims = @(
            'covered by the current licensing',
            'already covers',
            'already paid for',
            'are already licensed',
            'the compliance tier'
        )
        function script:Get-PvRow { param($Result) @($Result | Where-Object { $_.Category -like 'PURVIEW DEPLOYMENT NOTICE:*' }) }
        function script:New-PvSummary {
            param($D = -1, $L = -1, $R = -1, $Rows)
            if (-not $Rows) { $Rows = @((New-MockUserRow -UPN 'a@x.com')) }
            Build-ExecutiveSummary -UserRows $Rows -SkuInventoryData @{} -PurviewDlpCount $D -PurviewLabelCount $L -PurviewRetentionCount $R
        }
    }

    It 'emits nothing when no counts are supplied (back-compat: every pre-existing caller)' {
        $result = Build-ExecutiveSummary -UserRows @((New-MockUserRow -UPN 'a@x.com')) -SkuInventoryData @{}
        (Get-PvRow $result).Count | Should -Be 0
    }

    It 'emits one row when all three workloads measured zero' {
        $row = Get-PvRow (New-PvSummary -D 0 -L 0 -R 0)
        $row.Count | Should -Be 1
        $row[0].Category | Should -Match 'no DLP policies'
        $row[0].Category | Should -Match 'no sensitivity labels'
        $row[0].Category | Should -Match 'no retention policies'
        $row[0].'Annual Amount (EUR)' | Should -BeNullOrEmpty -Because 'a count-only notice must never enter a subtotal'
    }

    It 'names ONLY the workloads actually measured (RC2: an unmeasured one is not a zero)' {
        $row = Get-PvRow (New-PvSummary -D 0 -L -1 -R -1)
        $row.Count | Should -Be 1
        $row[0].Category | Should -Match 'no DLP policies'
        $row[0].Category | Should -Not -Match 'sensitivity labels'
        $row[0].Category | Should -Not -Match 'retention policies'
    }

    It 'stays silent when Purview IS deployed' {
        (Get-PvRow (New-PvSummary -D 3 -L 5 -R 1)).Count | Should -Be 0
    }

    It 'emits for the deployed-in-part case, naming only the empty workloads' {
        $row = Get-PvRow (New-PvSummary -D 3 -L 0 -R 0)
        $row.Count | Should -Be 1
        $row[0].Category | Should -Not -Match 'no DLP policies'
        $row[0].Category | Should -Match 'no sensitivity labels'
    }

    It 'makes NO claim about what the licensing covers' {
        $row = Get-PvRow (New-PvSummary -D 0 -L 0 -R 0)
        $row.Count | Should -Be 1
        foreach ($banned in $script:pvBannedClaims) {
            $row[0].Category | Should -Not -Match ([regex]::Escape($banned)) -Because 'emission reads configuration counts only and never entitlement, so any coverage claim is unsupported -- on a tenant with no qualifying Purview entitlement it would tell the customer they own what they must buy'
        }
    }

    It 'disturbs no subtotal' {
        $rows = @((New-MockUserRow -UPN 'a@x.com' -AnnualCost 400 -Savings 400 -Category 'Dormant' -Tags 'DORMANT'))
        $without = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $with    = New-PvSummary -D 0 -L 0 -R 0 -Rows $rows
        $sub = { param($r,$t) ($r | Where-Object { $_.Tier -eq $t -and $_.Category -match 'SUBTOTAL' }).'Annual Amount (EUR)' }
        (& $sub $with 'Tier 1') | Should -BeExactly (& $sub $without 'Tier 1')
        (& $sub $with 'Tier 2') | Should -BeExactly (& $sub $without 'Tier 2')
        # Pool and Optimization Potential too -- the original pair left two of the four money
        # figures unchecked. Compare EVERY row carrying an amount, so a new figure added later
        # is covered without anyone remembering to extend this list.
        $amounts = { param($r) @($r | Where-Object { $_.'Annual Amount (EUR)' -ne '' -and $null -ne $_.'Annual Amount (EUR)' } |
                                 ForEach-Object { $_.Category + '||' + $_.'Annual Amount (EUR)' }) }
        $aWith = & $amounts $with; $aWithout = & $amounts $without
        $aWith.Count | Should -Be $aWithout.Count -Because 'the notice must add no money-bearing row'
        ($aWith -join '~')  | Should -BeExactly ($aWithout -join '~') -Because 'no amount anywhere may move'
        $aWithout.Count | Should -BeGreaterThan 0 -Because 'a fixture with no amounts at all would make this vacuous'
    }

    Context 'narrative twin' {
        BeforeAll {
            # -OmitParams is LOAD-BEARING: without it this helper always BOUND -1, so the
            # back-compat test exercised the sentinel and never the DEFAULT. A -1 -> 0 default
            # change on Export-OptimizationSummaryText would then have stayed green while every
            # pre-existing caller began printing a confirmed zero on unmeasured data.
            function script:New-PvTxt {
                param($D = -1, $L = -1, $R = -1, [string]$Stamp, [switch]$OmitParams)
                $rows = @((New-MockUserRow -UPN 'a@x.com'))
                $sum  = @{ UserRows = $rows; SkuInventoryData = @{} }
                $txt  = @{ UserRows = $rows; OutputFolder = $TestDrive; Timestamp = $Stamp }
                if (-not $OmitParams) {
                    foreach ($h in @($sum, $txt)) {
                        $h['PurviewDlpCount'] = $D; $h['PurviewLabelCount'] = $L; $h['PurviewRetentionCount'] = $R
                    }
                }
                $txt['SummaryRows'] = Build-ExecutiveSummary @sum
                ,@(Get-Content -LiteralPath (Export-OptimizationSummaryText @txt) -Encoding UTF8)
            }
        }

        It 'writes a DIGIT-LEADING line the Word parser can capture' {
            $lines = New-PvTxt -D 0 -L 0 -R 0 -Stamp 'PVTXT01'
            $hit = @($lines | Where-Object { $_ -match '^\s*Purview deployment\s*:' })
            $hit.Count | Should -Be 1
            $hit[0] | Should -Match ':\s*\d+' -Because 'the COMPLIANCE parser in M365-AssessmentDoc.ps1 captures a line only when it matches this'
        }

        It 'writes nothing when the parameters are OMITTED (the real back-compat path)' {
            $lines = New-PvTxt -Stamp 'PVTXT02' -OmitParams
            @($lines | Where-Object { $_ -match 'Purview deployment' }).Count | Should -Be 0
        }

        It 'the NARRATIVE makes no licensing claim either' {
            $lines = New-PvTxt -D 0 -L 0 -R 0 -Stamp 'PVTXT03'
            $hit = @($lines | Where-Object { $_ -match '^\s*Purview deployment\s*:' })
            $hit.Count | Should -Be 1
            foreach ($banned in $script:pvBannedClaims) {
                $hit[0] | Should -Not -Match ([regex]::Escape($banned)) -Because 'the narrative is the string the Word report renders -- an exec-only pin leaves the customer-facing surface unguarded'
            }
        }

        It 'sits inside LICENSING COMPLIANCE, which is what routes it into the compliance payload' {
            $lines = New-PvTxt -D 0 -L 0 -R 0 -Stamp 'PVTXT04'
            $sec  = [array]::FindIndex([string[]]$lines, [Predicate[string]] { param($l) $l -match '^LICENSING COMPLIANCE\s*\(' })
            $next = [array]::FindIndex([string[]]$lines, $sec + 1, [Predicate[string]] { param($l) $l -match '^DATA QUALITY:' })
            $idx  = [array]::FindIndex([string[]]$lines, [Predicate[string]] { param($l) $l -match '^\s*Purview deployment\s*:' })
            $sec  | Should -BeGreaterThan -1
            $next | Should -BeGreaterThan $sec
            $idx  | Should -BeGreaterThan $sec
            $idx  | Should -BeLessThan $next
        }

        It 'PARITY MATRIX: the .txt line is present exactly when the exec CSV row is' {
            # BEHAVIOURAL, not textual: it compares PRESENCE on both surfaces, so rewording
            # either leaves it green while any gate change on either side breaks it.
            # -1 = not measured, 0 = measured zero, >0 = deployed. Each state moves one axis.
            $states = @(
                @{ Name = 'all measured zero';       D =  0; L =  0; R =  0; Expect = $true  }
                @{ Name = 'dlp deployed only';       D =  3; L =  0; R =  0; Expect = $true  }
                @{ Name = 'labels deployed only';    D =  0; L =  5; R =  0; Expect = $true  }
                @{ Name = 'retention deployed only'; D =  0; L =  0; R =  1; Expect = $true  }
                @{ Name = 'dlp unmeasured, rest 0';  D = -1; L =  0; R =  0; Expect = $true  }
                # PER-AXIS ISOLATION is load-bearing. Without a state where each workload is
                # the ONLY measured zero, flipping that one gate on either surface leaves the
                # other two parts still rendering and parity still holds -- mutation-proven:
                # with only the dlp-isolated state present, breaking the LABEL gate passed.
                @{ Name = 'only dlp measured zero';  D =  0; L = -1; R = -1; Expect = $true  }
                @{ Name = 'only labels measured 0';  D = -1; L =  0; R = -1; Expect = $true  }
                @{ Name = 'only retention meas. 0';  D = -1; L = -1; R =  0; Expect = $true  }
                @{ Name = 'all deployed';            D =  3; L =  5; R =  1; Expect = $false }
                @{ Name = 'all unmeasured';          D = -1; L = -1; R = -1; Expect = $false }
                @{ Name = 'deployed + unmeasured';   D =  3; L = -1; R = -1; Expect = $false }
                @{ Name = 'two measured 0, one unm'; D =  0; L =  0; R = -1; Expect = $true  }
                @{ Name = 'one measured 0, two unm'; D = -1; L =  0; R = -1; Expect = $true  }
            )
            $rows = @((New-MockUserRow -UPN 'a@x.com'))
            $seen = @()
            $i = 0
            foreach ($st in $states) {
                $i++
                $stamp = 'PVPAR{0:00}' -f $i
                $csv = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} -PurviewDlpCount $st.D -PurviewLabelCount $st.L -PurviewRetentionCount $st.R
                $out = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $csv -OutputFolder $TestDrive -Timestamp $stamp -PurviewDlpCount $st.D -PurviewLabelCount $st.L -PurviewRetentionCount $st.R
                $txt = @(Get-Content -LiteralPath $out -Encoding UTF8)
                $hasRow  = @($csv | Where-Object { $_.Category -like 'PURVIEW DEPLOYMENT NOTICE:*' }).Count -gt 0
                $hasLine = @($txt | Where-Object { $_ -match '^\s*Purview deployment\s*:' }).Count -gt 0
                $hasRow  | Should -Be $st.Expect -Because "exec gate must hold on state '$($st.Name)'"
                $hasLine | Should -Be $hasRow    -Because "both surfaces must agree on state '$($st.Name)' -- a row without its narrative twin reaches no customer deliverable"
                $seen += $hasRow
            }
            # Non-vacuity: a matrix that never fires (or always fires) proves nothing.
            ($seen | Where-Object { $_ }).Count      | Should -BeGreaterThan 0
            ($seen | Where-Object { -not $_ }).Count | Should -BeGreaterThan 0
        }
    }
}

Describe 'BUSINESS 300-SEAT WARNING -- provisioned basis (licensing-expert confirmation 2026-08-31)' {
    # The cap is on PROVISIONED licences, not assigned ones: "if an organization is
    # provisioned for 250 seats ... eligible to provision only 50 more seats ... tenant limit
    # of 300 provisioned licenses" (Business Premium FAQ; office-365-plan-options footnote 1).
    # Summing ConsumedUnits measured a different quantity and failed in BOTH directions.
    BeforeAll {
        $script:capRows = @((New-MockUserRow -UPN 'a@c.com' -AnnualCost 400 -Category 'No Findings'))
        function script:Get-CapRow {
            param($Skus, $Lkp = @{})
            $r = Build-ExecutiveSummary -UserRows $script:capRows -SkuInventoryData @{ LkpSubscription = $Lkp } -SubscribedSkus $Skus
            @($r | Where-Object { $_.Category -match 'BUSINESS 300-SEAT WARNING' })
        }
    }

    It 'THE SILENT BREACH: 300 purchased / 0 assigned now fires (it was structurally invisible)' {
        # The defect that motivated the change. The old loop gated on ConsumedUnits -gt 0, so a
        # fully-purchased, nothing-assigned tenant -- at the cap, next seat refused -- produced
        # no row at all. An audit missing a real breach is worse than one raising a false alarm.
        $sku = New-MockSubscribedSku -SkuPartNumber 'SPB' -Enabled 300 -Consumed 0
        $row = Get-CapRow @($sku)
        $row.Count | Should -Be 1 -Because 'the cap counts purchased seats; nothing being assigned yet is irrelevant to it'
        $row[0].Users | Should -Be 300
        $row[0].Category | Should -Match 'at the 300-seat limit'
    }

    It 'THE FALSE ALARM DIRECTION: assignment alone no longer triggers it' {
        # 260 assigned but only 200 provisioned cannot be a cap problem -- you cannot exceed a
        # purchase limit by assigning. (Over-assignment is a different finding entirely.)
        $sku = New-MockSubscribedSku -SkuPartNumber 'SPB' -Enabled 200 -Consumed 260
        Get-CapRow @($sku) | Should -BeNullOrEmpty
    }

    It 'counts grace/warning seats as provisioned' {
        # Expert answer 2: users keep full access in grace, the seats stay attached, and both
        # commerce and auditors treat them as live provisioned licences.
        $sku = New-MockSubscribedSku -SkuPartNumber 'SPB' -Enabled 200 -Warning 60 -Consumed 200
        $row = Get-CapRow @($sku)
        $row.Count | Should -Be 1
        $row[0].Users | Should -Be 260 -Because 'grace-state seats still occupy the cap'
    }

    Context 'ghost inventory -- suspended seats' {
        It 'counts suspended seats toward the cap and names the cleanup lever' {
            # Excluding them reports headroom commerce will refuse: a customer reading 260/300
            # who buys 30 is blocked at seat 291 by seats nobody is using.
            $sku = New-MockSubscribedSku -SkuPartNumber 'SPB' -Enabled 260 -Suspended 50 -Consumed 260
            $row = Get-CapRow @($sku)
            $row.Count | Should -Be 1
            $row[0].Users | Should -Be 310 -Because 'suspended seats keep occupying provisioning quota until the subscription is deleted'
            $row[0].Category | Should -Match 'over the 300-seat limit'
            $row[0].Category | Should -Match '50 of these seats sit on a suspended subscription'
            $row[0].Category | Should -Match 'releases them at no cost'
        }

        It 'does NOT sell an Enterprise move when dead inventory alone breaches the cap' {
            # The misdiagnosis this branch exists to prevent: 260 live + 50 dead is a deletion,
            # not a business case for E3.
            $sku = New-MockSubscribedSku -SkuPartNumber 'SPB' -Enabled 260 -Suspended 50 -Consumed 260
            $row = Get-CapRow @($sku)
            $row[0].Category | Should -Match 'Without them the tenant stands at 260/300'
            $row[0].Category | Should -Match 'recoverable inventory rather than a reason to move to an Enterprise plan'
        }

        It 'CONTROL: a genuine breach on LIVE seats gets no recoverable-inventory framing' {
            # 310 live seats is a real cap problem. Offering a free cleanup there would be false
            # reassurance -- the clause must be absent, not merely reworded.
            $sku = New-MockSubscribedSku -SkuPartNumber 'SPB' -Enabled 310 -Consumed 310
            $row = Get-CapRow @($sku)
            $row.Count | Should -Be 1
            $row[0].Users | Should -Be 310
            $row[0].Category | Should -Not -Match 'suspended subscription'
            $row[0].Category | Should -Not -Match 'recoverable inventory'
        }
    }

    Context 'trial seats (EX-22 closed)' {
        It 'quotes a real trial figure when the lifecycle map carries one' {
            # subscribedSkus returns ONE aggregate row per SKU and cannot separate trial from
            # paid; /directory/subscriptions carries totalLicenses and isTrial per SUBSCRIPTION,
            # which is what Add-SubscriptionToLifecycleMap's TrialLicenses now accumulates.
            $sku = New-MockSubscribedSku -SkuPartNumber 'SPB' -Enabled 280 -Consumed 280
            $row = Get-CapRow @($sku) @{ 'SPB' = @{ IsTrial = $true; TrialLicenses = 25 } }
            $row.Count | Should -Be 1
            $row[0].Category | Should -Match '25 seats are on a trial subscription and count toward the limit while provisioned'
            $row[0].Category | Should -Match 'lapse when the trial expires'
        }

        It 'falls back to the no-figure sentence when the map carries no trial seat count' {
            # A pre-EX-22 lifecycle map or a trimmed fixture. Name the fact, never invent a
            # number -- the historical defect was quoting ConsumedUnits as if it were trial seats.
            $sku = New-MockSubscribedSku -SkuPartNumber 'SPB' -Enabled 280 -Consumed 280
            $row = Get-CapRow @($sku) @{ 'SPB' = @{ IsTrial = $true } }
            $row.Count | Should -Be 1
            $row[0].Category | Should -Match 'At least one of these subscriptions is a trial'
            $row[0].Category | Should -Not -Match 'seats are on a trial subscription'
        }
    }

    It 'the per-SKU breakdown uses the SAME basis as the headline' {
        # If the parts are assigned seats while the headline is provisioned, the breakdown does
        # not sum to the figure above it and the card reads as arithmetic nonsense.
        $sku = New-MockSubscribedSku -SkuPartNumber 'SPB' -Enabled 300 -Consumed 12
        $row = Get-CapRow @($sku)
        $row[0].Category | Should -Match 'Microsoft 365 Business Premium: 300'
        $row[0].Category | Should -Not -Match 'Microsoft 365 Business Premium: 12'
    }

    It 'the free Business Center portal SKU no longer counts toward the cap' {
        # $bizPattern's bare '^MICROSOFT_BUSINESS' matched MICROSOFT_BUSINESS_CENTER, a free
        # portal SKU on both known-free lists. The expert confirmed the family is exactly
        # Basic/Standard/Premium, which is the set the sentence already claimed.
        $center = New-MockSubscribedSku -SkuPartNumber 'MICROSOFT_BUSINESS_CENTER' -Enabled 60 -Consumed 60
        $trio   = New-MockSubscribedSku -SkuPartNumber 'SPB' -Enabled 250 -Consumed 250
        Get-CapRow @($center, $trio) | Should -BeNullOrEmpty -Because '250 trio seats are under the bar; only the free SKU pushed it over'
    }
}

Describe 'Licensing check flags total includes the tag it prints beneath itself' {
    # The .txt printed "Frontline desktop breach : N" as an INDENTED SUB-LINE of the
    # "Licensing check flags: N total" figure, while the total omitted that tag. A tenant
    # whose only compliance finding was frontline breaches read "0 total" with a non-zero
    # number underneath -- the block breaking the invariant its own neighbouring comment
    # states, that the sub-lines are the members summing into the total.
    BeforeAll {
        function script:Get-FlcLines {
            param([string[]]$Tags, [string]$Stamp)
            # UNIQUE UPN PER ROW is load-bearing: $tagCount counts DISTINCT USERS, so deriving
            # the address from the tag collapsed three frontline rows into one user and the
            # sub-line read 1. Caught by this Describe's own non-vacuity assertion.
            $i = 0
            $rows = @($Tags | ForEach-Object {
                $i++
                New-MockUserRow -UPN "u$i@c.com" -Category 'Compliance Gap' -Tags $_
            })
            $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
            $out = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $sum -OutputFolder $TestDrive -Timestamp $Stamp
            ,@(Get-Content -LiteralPath $out -Encoding UTF8)
        }
        function script:Get-FlcNum {
            param([string[]]$Lines, [string]$Label)
            $hit = @($Lines | Where-Object { $_ -match "^\s*$Label\s*:" })
            if ($hit.Count -ne 1) { return -1 }
            if ($hit[0] -match ':\s*(\d+)') { return [int]$Matches[1] }
            return -1
        }
    }

    It 'a frontline-only tenant does not read "0 total" with a number underneath' {
        $lines = Get-FlcLines -Tags @('FRONTLINE_COMPLIANCE','FRONTLINE_COMPLIANCE','FRONTLINE_COMPLIANCE') -Stamp 'FLC01'
        $sub   = Get-FlcNum -Lines $lines -Label 'Frontline desktop breach'
        $total = Get-FlcNum -Lines $lines -Label 'Licensing check flags'
        $sub | Should -Be 3 -Because 'the fixture must actually produce the sub-line, or this proves nothing'
        $total | Should -BeGreaterOrEqual $sub -Because 'a total printed above its own sub-line cannot be smaller than it'
        $total | Should -Be 3
    }

    It 'the frontline count is ADDED to the other members, not substituted for them' {
        # A mutation that swapped the tag list for @('FRONTLINE_COMPLIANCE') alone would pass
        # the test above. Mixing populations is what separates addition from replacement.
        $lines = Get-FlcLines -Tags @('FRONTLINE_COMPLIANCE','PIM_COMPLIANCE','CA_COMPLIANCE') -Stamp 'FLC02'
        Get-FlcNum -Lines $lines -Label 'Licensing check flags' | Should -Be 3
    }

    It 'CONTROL: a tenant with no frontline breach is unchanged' {
        $lines = Get-FlcLines -Tags @('PIM_COMPLIANCE','CA_COMPLIANCE') -Stamp 'FLC03'
        Get-FlcNum -Lines $lines -Label 'Licensing check flags' | Should -Be 2
        Get-FlcNum -Lines $lines -Label 'Frontline desktop breach' | Should -Be 0
    }
}

Describe 'Licensing check Conditional Access line is licensed-only' {
    # the reference tenant 20260901_104006: 149 CA flags, 115 unlicensed. The "no P1" line read as a
    # buy-P1 backlog. 110 already zeroes ComplianceCost on unlicensed and tells the
    # reader not to buy P1 -- the total must not add those into the same number.
    It 'unlicensed CA does not inflate Conditional Access (no P1)' {
        $rows = @(
            (New-MockUserRow -UPN 'lic@c.com' -Licenses 'SPE_E3' -Category 'Compliance Gap' -Tags 'CA_COMPLIANCE')
            (New-MockUserRow -UPN 'u1@c.com' -Licenses '[UNLICENSED]' -Category 'Unlicensed CA Scope' -Tags 'CA_COMPLIANCE')
            (New-MockUserRow -UPN 'u2@c.com' -Licenses '[UNLICENSED]' -Category 'Unlicensed CA Scope' -Tags 'CA_MDO_COMBINED')
        )
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $txt = Get-Content (Export-OptimizationSummaryText -UserRows $rows `
            -SummaryRows $sum `
            -OutputFolder $TestDrive -Timestamp 'CASPLIT01') -Encoding UTF8
        $caLine = @($txt | Where-Object { $_ -match '^\s*Conditional Access \(no P1\)\s*:' })
        $caLine.Count | Should -Be 1
        $caLine[0] | Should -Match ':\s*1\s*<-'
        $unlicLine = @($txt | Where-Object { $_ -match '^\s*Unlicensed in CA scope\s*:' })
        $unlicLine.Count | Should -Be 1
        $unlicLine[0] | Should -Match ':\s*2\s*<-'
        $total = @($txt | Where-Object { $_ -match '^\s*Licensing check flags\s*:' })[0]
        $total | Should -Match ':\s*3 total'
        $caCsv = @($sum | Where-Object { $_.Category -eq 'Conditional Access without P1 (licensed)' })
        $unlicCsv = @($sum | Where-Object { $_.Category -eq 'Unlicensed in CA scope' })
        $caCsv.Count | Should -Be 1
        [int]$caCsv[0].Users | Should -Be 1
        $unlicCsv.Count | Should -Be 1
        [int]$unlicCsv[0].Users | Should -Be 2
    }

    It 'a licensed-only CA tenant does not print a non-zero unlicensed-in-CA line' {
        $rows = @(
            (New-MockUserRow -UPN 'lic@c.com' -Licenses 'SPE_E3' -Category 'Compliance Gap' -Tags 'CA_COMPLIANCE')
        )
        $txt = Get-Content (Export-OptimizationSummaryText -UserRows $rows `
            -SummaryRows (Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}) `
            -OutputFolder $TestDrive -Timestamp 'CASPLIT02') -Encoding UTF8
        $unlicLine = @($txt | Where-Object { $_ -match '^\s*Unlicensed in CA scope\s*:' })[0]
        $unlicLine | Should -Match ':\s*0'
        $caLine = @($txt | Where-Object { $_ -match '^\s*Conditional Access \(no P1\)\s*:' })[0]
        $caLine | Should -Match ':\s*1\s*<-'
    }
}

Describe 'Executive summary CSV amounts are rounded, not binary floats' {
    It 'Duplicate Licenses amount is a 2-decimal decimal, not a binary float' {
        # Adding two category sums as [double] is how the the reference tenant exec CSV printed
        # 413,15999999999997. $addRow must store a rounded decimal before write.
        # B3: the row reads the DUPLICATE/DUPLICATE_REVIEW tags only, so the second summand
        # is a second DUPLICATE carrier (trimmed rows -> whole-row fallback, still [double]s).
        $rows = @(
            (New-MockUserRow -UPN 'dup@c.com' -Category 'Duplicate Coverage' -Savings ([double]206.58) -AnnualCost 300 -Tags 'DUPLICATE')
            (New-MockUserRow -UPN 'dup2@c.com' -Category 'Duplicate Coverage' -Savings ([double]206.58) -AnnualCost 300 -Tags 'DUPLICATE_REVIEW')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $dup = $result | Where-Object { $_.Category -like 'Duplicate Licenses*' }
        $dup.'Annual Amount (EUR)' | Should -BeOfType [decimal]
        $dup.'Annual Amount (EUR)' | Should -Be (413.16d)
        $csv = Export-ExecutiveSummaryCsv -SummaryRows $result -OutputFolder $TestDrive -Timestamp 'FLOAT01'
        $raw = Get-Content -LiteralPath $csv -Raw
        $raw | Should -Not -Match '99999'
    }

    It 'a blank amount stays blank (a row whose only accounts book their money elsewhere is not coerced to 0.00)' {
        # 2026-11-09: the add-ons row is blank when its carriers' money is booked on other rows (here a Dormant primary
        # carrying INACTIVE_ADDON), and a plain 0.00 when it has nothing at all -- the same rule as every fixed row.
        $rows = @( (New-MockUserRow -UPN 'd@c.com' -Category 'Dormant' -Savings 104 -AnnualCost 104 -Tags 'DORMANT; INACTIVE_ADDON') )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $shelf = @($result | Where-Object { $_.Category -like 'Unused Premium Add-Ons*' })
        $shelf.Count | Should -Be 1
        # [decimal]0 -eq '' is $true in PowerShell, so -Be '' would not catch a 0-coercion.
        $shelf[0].'Annual Amount (EUR)' | Should -BeOfType [string]
        $shelf[0].'Annual Amount (EUR)' | Should -BeExactly ''
        $shelf[0].Users | Should -Be 1
        $empty = @((Build-ExecutiveSummary -UserRows @((New-MockUserRow -UPN 'e@c.com' -Category 'Dormant' -Savings 104 -AnnualCost 104 -Tags 'DORMANT')) -SkuInventoryData @{}) |
            Where-Object { $_.Category -like 'Unused Premium Add-Ons*' })
        $empty.Count | Should -Be 1
        $empty[0].'Annual Amount (EUR)' | Should -BeOfType [decimal] -Because 'an empty fixed row prints 0.00 like its siblings'
        $empty[0].Users | Should -Be 0
    }

    It 'Sub-tier StatusDisplay strings pass through -- LockedOut is not a money amount' {
        $skuData = @{
            LkpSubscription = @{
                'SPE_E3' = @{ Status = 'LockedOut'; NextLifecycle = $null; IsTrial = $false }
            }
        }
        $subscribedSkus = @(New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 0 -Warning 0 -Consumed 22)
        $result = Build-ExecutiveSummary -UserRows @(New-MockUserRow -Category 'No Findings') `
            -SkuInventoryData $skuData -SubscribedSkus $subscribedSkus
        $subRow = $result | Where-Object { $_.Tier -eq 'Sub' }
        $subRow.'Annual Amount (EUR)' | Should -Be 'LockedOut'
    }

    It 'Sub-tier trial suffix stays text -- Enabled (Trial) is not cast to decimal' {
        $skuData = @{
            LkpSubscription = @{
                'FLOW_PER_USER' = @{ Status = 'Enabled'; NextLifecycle = (Get-Date).AddDays(11).ToString('o'); IsTrial = $true }
            }
        }
        $subscribedSkus = @(New-MockSubscribedSku -SkuPartNumber 'FLOW_PER_USER' -Enabled 4 -Warning 0 -Consumed 4)
        $result = Build-ExecutiveSummary -UserRows @(New-MockUserRow -Category 'No Findings') `
            -SkuInventoryData $skuData -SubscribedSkus $subscribedSkus
        $subRow = $result | Where-Object { $_.Tier -eq 'Sub' }
        $subRow.'Annual Amount (EUR)' | Should -Be 'Enabled (Trial)'
    }
}

Describe 'DATA QUALITY missing-sources count excludes expected unlicensed gaps' {
    It 'excludes only a trimmed exact ArchiveSize marker from licensed missing-source rows' {
        $rows = @(
            (New-MockUserRow -UPN 'archive-only@c.com' -Licenses 'SPE_E3' -AnnualCost 96 -MissingSources 'ArchiveSize' -Category 'Dormant')
            (New-MockUserRow -UPN 'archive-whitespace@c.com' -Licenses 'SPE_E3' -AnnualCost 96 -MissingSources '  ArchiveSize  ' -Category 'Dormant')
            (New-MockUserRow -UPN 'mixed@c.com' -Licenses 'SPE_E3' -AnnualCost 96 -MissingSources 'OneDriveUsage; ArchiveSize' -Category 'Dormant')
            (New-MockUserRow -UPN 'similar@c.com' -Licenses 'SPE_E3' -AnnualCost 96 -MissingSources 'ArchiveSizePending' -Category 'Dormant')
            (New-MockUserRow -UPN 'case-variant@c.com' -Licenses 'SPE_E3' -AnnualCost 96 -MissingSources 'archivesize' -Category 'Dormant')
        )
        $txt = Get-Content (Export-OptimizationSummaryText -UserRows $rows `
            -SummaryRows (Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}) `
            -OutputFolder $TestDrive -Timestamp 'DQ-ARCHIVE-SIZE') -Raw

        $txt | Should -Match 'Users with missing sources\s*:\s*3 <- per-user report rows absent'
    }

    It 'unlicensed users with no usage-report row are not counted as a collection failure' {
        $rows = @(
            (New-MockUserRow -UPN 'u1@c.com' -Licenses '[UNLICENSED]' -MissingSources 'ActiveUserDetail; EmailActivity' -Category 'Unlicensed')
            (New-MockUserRow -UPN 'u2@c.com' -Licenses '[UNLICENSED]' -MissingSources 'ActiveUserDetail; M365AppPlatform' -Category 'Unlicensed')
            (New-MockUserRow -UPN 'lic@c.com' -Licenses 'SPE_E3' -AnnualCost 96 -Category 'Dormant' -Tags 'DORMANT')
        )
        $txt = Get-Content (Export-OptimizationSummaryText -UserRows $rows `
            -SummaryRows (Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}) `
            -OutputFolder $TestDrive -Timestamp 'DQ01') -Raw
        $txt | Should -Match 'Users with missing sources\s*:\s*0(?!\s*<-)'
        $txt | Should -Not -Match 'one or more report sources unavailable'
        $txt | Should -Not -Match 'per-user report rows absent'
    }

    It 'a licensed user with a missing usage-report row is still counted' {
        $rows = @(
            (New-MockUserRow -UPN 'u1@c.com' -Licenses '[UNLICENSED]' -MissingSources 'ActiveUserDetail' -Category 'Unlicensed')
            (New-MockUserRow -UPN 'lic@c.com' -Licenses 'SPE_E3' -AnnualCost 96 -MissingSources 'OneDriveUsage' -Category 'Dormant' -Tags 'DORMANT')
        )
        $txt = Get-Content (Export-OptimizationSummaryText -UserRows $rows `
            -SummaryRows (Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}) `
            -OutputFolder $TestDrive -Timestamp 'DQ02') -Raw
        $txt | Should -Match 'Users with missing sources\s*:\s*1 <- per-user report rows absent'
        $txt | Should -Not -Match 'one or more report sources unavailable'
    }

    It 'not-in-directory users with no usage-report row are not counted as a collection failure' {
        $rows = @(
            (New-MockUserRow -UPN 'ghost@c.com' -Licenses '[NOT IN DIRECTORY]' -MissingSources 'ActiveUserDetail' -Category 'Unlicensed')
            (New-MockUserRow -UPN 'lic@c.com' -Licenses 'SPE_E3' -AnnualCost 96 -Category 'Dormant' -Tags 'DORMANT')
        )
        $txt = Get-Content (Export-OptimizationSummaryText -UserRows $rows `
            -SummaryRows (Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}) `
            -OutputFolder $TestDrive -Timestamp 'DQ03') -Raw
        $txt | Should -Match 'Users with missing sources\s*:\s*0(?!\s*<-)'
        $txt | Should -Not -Match 'one or more report sources unavailable'
        $txt | Should -Not -Match 'per-user report rows absent'
    }
}

Describe 'Export-ExecutiveSummaryCsv writes a UTF-8 BOM for Excel' {
    It 'starts with EF BB BF so Windows Excel keeps the euro sign' {
        $rows = @(
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Tenant'; Users = 'Contoso'; 'Annual Amount (EUR)' = 12.34d; 'Pct of Spend' = '' }
        )
        $path = Export-ExecutiveSummaryCsv -SummaryRows $rows -OutputFolder $TestDrive -Timestamp 'BOM-EXEC'
        $bytes = [System.IO.File]::ReadAllBytes($path)
        @($bytes[0], $bytes[1], $bytes[2]) | Should -Be @(0xEF, 0xBB, 0xBF)
    }
}

Describe 'Task 6 -- Power BI activity rows' {
    BeforeAll {
        $script:pbiRows = @(
            (New-MockUserRow -UPN 'free@c.com' -Category 'Power BI Activity Review' -AnnualCost 145.20 -Savings 145.20 `
                -Tags 'PBI_VIEWER_FREE' -Breakdown 'PBI_VIEWER_FREE=145.20')
            (New-MockUserRow -UPN 'blocked@c.com' -Category 'Power BI Activity Review' -AnnualCost 145.20 -Savings 0 `
                -Tags 'PBI_VIEWER_BLOCKED' -Breakdown '')
            # The zero-events verdict -- the OTHER tag in the Tier-2 row's list and the sole
            # feeder of the Product "Unused" row. Without it, removing PBI_SHELFWARE from
            # either list changed nothing this Describe could see.
            (New-MockUserRow -UPN 'shelf@c.com' -Category 'Power BI Activity Review' -AnnualCost 145.20 -Savings 145.20 `
                -Tags 'PBI_SHELFWARE' -Breakdown 'PBI_SHELFWARE=145.20')
        )
        $script:pbiSum = Build-ExecutiveSummary -UserRows $script:pbiRows -SkuInventoryData @{}
    }

    It 'The Tier-2 Power BI activity row books both savings-bearing tags, not the blocked user''s zero savings' {
        # Mutation: drop PBI_SHELFWARE (or PBI_VIEWER_FREE) from the Tier-2 row's tag lists
        # -> Users falls to 1 and the amount to 145.20, which this It fails on.
        $row = $script:pbiSum | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Power BI Pro Unused / Viewer on Capacity*' } | Select-Object -First 1
        $row | Should -Not -BeNullOrEmpty
        $row.Users | Should -Be 2 -Because 'free@c.com and shelf@c.com each carry one of the two booked tags; blocked@c.com carries neither'
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be (290.4d)
    }

    It 'The Product row for the zero-events verdict counts only the shelfware user' {
        # The Product section is count-only by design (Amount stays ''), so this row is the
        # only place PBI_SHELFWARE is reported on its own.
        $row = $script:pbiSum | Where-Object { $_.Tier -eq 'Product' -and $_.Category -like 'Power BI Pro Unused (*' } | Select-Object -First 1
        $row | Should -Not -BeNullOrEmpty
        $row.Users | Should -Be 1 -Because 'only shelf@c.com carries PBI_SHELFWARE'
        # WORDING (CodeRabbit round 1): "no activity in the log window" read as a full
        # window even when the collection was truncated.
        $row.Category | Should -Be 'Power BI Pro Unused (no activity recorded in the collected log)'
    }

    It 'The Tenant opportunity row counts the blocked viewer but books no euros' {
        # WORDING (CodeRabbit round 1): three of the seven blocker causes are evidence gaps
        # (no workspace id on the events, a workspace missing from the inventory, a capacity
        # the admin API did not return), so "who would be Free on F64+/P capacity" promised a
        # determination this count does not carry.
        $row = $script:pbiSum | Where-Object { $_.Tier -eq 'Tenant' -and $_.Category -like 'Power BI viewers whose content is not confirmed*' } | Select-Object -First 1
        $row | Should -Not -BeNullOrEmpty
        $row.Category | Should -Be 'Power BI viewers whose content is not confirmed on F64+/P capacity (Free candidates if capacity is added and workspaces moved)'
        $row.Users | Should -Be 1 -Because 'only blocked@c.com carries PBI_VIEWER_BLOCKED'
        $row.'Annual Amount (EUR)' | Should -BeNullOrEmpty -Because 'the capacity-purchase opportunity is deliberately not booked'
    }

    It 'The blocked-viewer Product row states a non-confirmation, never a measured negative, and never prescribes a licence' {
        $row = $script:pbiSum | Where-Object { $_.Tier -eq 'Product' -and $_.Category -like 'Power BI Viewer not Free-eligible*' } | Select-Object -First 1
        $row | Should -Not -BeNullOrEmpty
        $row.Category | Should -Be 'Power BI Viewer not Free-eligible (content not confirmed on F64+/P capacity)'
        $row.Users | Should -Be 1
        # The retired wording asserted the content IS not on qualifying capacity.
        @($script:pbiSum | Where-Object { $_.Category -like '*still needs Pro*' }).Count | Should -Be 0
        # And the wording before it named the licence the seat keeps -- wrong for the
        # Premium Per User blocker, which requires PPU rather than Pro (CodeRabbit round 2).
        @($script:pbiSum | Where-Object { $_.Category -match '(?i)keep(s)? Pro' }).Count | Should -Be 0
    }

    It 'Estimated Optimization Potential does not include the blocked user''s Pro price' {
        $opt = $script:pbiSum | Where-Object { $_.Category -eq 'Estimated Optimization Potential' } | Select-Object -First 1
        $opt | Should -Not -BeNullOrEmpty
        (ConvertTo-StableDecimal $opt.'Annual Amount (EUR)') | Should -Be (290.4d) -Because 'blocked@c.com books Savings=0 on its own row -- the tenant-level opportunity row never feeds this total'
    }

    It 'The .txt twin renders the three count lines and the Tier-2 money line' {
        $txtPath = Export-OptimizationSummaryText -UserRows $script:pbiRows -SummaryRows $script:pbiSum `
            -OutputFolder $TestDrive -Timestamp 'PBIACT6TXT'
        $lines = Get-Content $txtPath
        $unusedLine  = @($lines | Where-Object { $_ -match 'Power BI Pro unused \(activity log\)' })  | Select-Object -First 1
        $freeLine    = @($lines | Where-Object { $_ -match 'Power BI viewer on capacity \(Free\)' })  | Select-Object -First 1
        $blockedLine = @($lines | Where-Object { $_ -match 'Power BI viewer not Free-eligible' })      | Select-Object -First 1
        $tier2Line   = @($lines | Where-Object { $_ -match 'Power BI Pro unused / viewer on capacity' }) | Select-Object -First 1
        $unusedLine  | Should -Not -BeNullOrEmpty
        $freeLine    | Should -Not -BeNullOrEmpty
        $blockedLine | Should -Not -BeNullOrEmpty
        $tier2Line   | Should -Not -BeNullOrEmpty
        $unusedLine  | Should -Match ':\s*1\b'
        $freeLine    | Should -Match ':\s*1\b'
        $blockedLine | Should -Match ':\s*1\b'
        # The .txt twins carry the same corrected wording as the CSV rows.
        $unusedLine  | Should -Match 'no activity recorded in the collected log'
        $blockedLine | Should -Match 'not confirmed on F64\+/P capacity'
        # N2 rendering is culture-dependent ('290.40' or '290,40') -- pin the digits only.
        $tier2Line | Should -Match '290[.,]40'
        $tier2Line | Should -Match '\(2 accounts\)'
    }

    It 'The NOTES block names the Fabric tenant-setting prerequisite and the F64+/P capacity rule' {
        $txtPath = Export-OptimizationSummaryText -UserRows $script:pbiRows -SummaryRows $script:pbiSum `
            -OutputFolder $TestDrive -Timestamp 'PBIACT6NOTES'
        $txt = Get-Content $txtPath -Raw
        $txt | Should -Match 'Service principals can access read-only admin APIs'
        $txt | Should -Match 'up to 27 days'
        $txt | Should -Match 'F64\+ or Premium P'
        $txt | Should -Not -Match 'Graph Reports cannot distinguish creator from consumer'
    }

    It 'The .txt Tier-2 line books the UNION of the two tags, not their sum, when one user carries both' {
        # 176 fires at most one rec per user today, so PBI_SHELFWARE/PBI_VIEWER_FREE are
        # exclusive on every real run and the plain sum ($pbiActivityUnused + $pbiViewerFree)
        # happens to equal the union -- the fixture above can't tell the two forms apart. This
        # one carries a user with BOTH tags in 'All Tags' so the two forms diverge: sum counts
        # her twice (2+2=4), the union (matching the CSV row in Build-ExecutiveSummary) counts her once (3).
        $bothRows = @(
            (New-MockUserRow -UPN 'both@c.com' -Category 'Power BI Activity Review' -AnnualCost 145.20 -Savings 145.20 `
                -Tags 'PBI_SHELFWARE;PBI_VIEWER_FREE' -Breakdown 'PBI_SHELFWARE=145.20')
            (New-MockUserRow -UPN 'shelfonly@c.com' -Category 'Power BI Activity Review' -AnnualCost 145.20 -Savings 145.20 `
                -Tags 'PBI_SHELFWARE' -Breakdown 'PBI_SHELFWARE=145.20')
            (New-MockUserRow -UPN 'freeonly@c.com' -Category 'Power BI Activity Review' -AnnualCost 145.20 -Savings 145.20 `
                -Tags 'PBI_VIEWER_FREE' -Breakdown 'PBI_VIEWER_FREE=145.20')
        )
        $bothSum = Build-ExecutiveSummary -UserRows $bothRows -SkuInventoryData @{}
        $txtPath = Export-OptimizationSummaryText -UserRows $bothRows -SummaryRows $bothSum `
            -OutputFolder $TestDrive -Timestamp 'PBIACT6UNION'
        $lines = Get-Content $txtPath
        $tier2Line = @($lines | Where-Object { $_ -match 'Power BI Pro unused / viewer on capacity' }) | Select-Object -First 1
        $tier2Line | Should -Not -BeNullOrEmpty
        $tier2Line | Should -Match '\(3 accounts\)' -Because 'both@c.com/shelfonly@c.com/freeonly@c.com is 3 distinct users -- a mutation back to the plain sum renders 4 (both@c.com counted under each tag)'
        $tier2Line | Should -Not -Match '\(4 users\)'
    }
}

Describe 'A4 -- PBI_UNLICENSED_CONSUMER reaches both summary surfaces' {
    BeforeAll {
        $script:a4Rows = @(
            (New-MockUserRow -UPN 'consumer@c.com' -Category 'Licensing Compliance Gap' -AnnualCost 400 -Savings 0 `
                -Tags 'PBI_UNLICENSED_CONSUMER')
            (New-MockUserRow -UPN 'clean@c.com' -Category 'No Findings' -AnnualCost 400 -Savings 0)
        )
        $script:a4Exec = Build-ExecutiveSummary -UserRows $script:a4Rows -SkuInventoryData @{}
    }

    It 'the tag joins the Licensing Compliance Gap TOTAL row' {
        # MUTATION: drop 'PBI_UNLICENSED_CONSUMER' from the union at the total row and this
        # reads 0 -- the exact divergence that let UNATTENDED_HUMAN_USE reach the CSV while
        # the .txt reported "0 total".
        $total = $script:a4Exec | Where-Object { $_.Category -eq 'Licensing Compliance Gap (Total)' } | Select-Object -First 1
        $total | Should -Not -BeNullOrEmpty
        [int]$total.Users | Should -Be 1
    }

    It 'the tag gets its own Admin row, count-only, naming a QUALIFYING license rather than Pro' {
        # CodeRabbit PR #244: 177 costs a Premium Per User workspace's consumer at the PPU rate
        # and its card asks for PPU, so "without a Pro license" both excluded a population the
        # row counts and named the wrong remedy for it. MUTATION: put "without a Pro license"
        # back and the lookup below finds no row.
        $own = $script:a4Exec | Where-Object { $_.Category -eq 'Power BI consumers without a qualifying Power BI license (shared capacity)' } | Select-Object -First 1
        $own | Should -Not -BeNullOrEmpty
        $own.Tier | Should -Be 'Admin'
        [int]$own.Users | Should -Be 1
        $own.'Annual Amount (EUR)' | Should -Be '' -Because 'the Admin/Compliance section is count-only by decision D7'
    }

    It 'the .txt licensing-check total and its own sub-line both count the tag' {
        $txtPath = Export-OptimizationSummaryText -UserRows $script:a4Rows -SummaryRows $script:a4Exec `
            -OutputFolder $TestDrive -Timestamp 'A4PBITXT'
        $lines = Get-Content $txtPath
        $totalLine = @($lines | Where-Object { $_ -match 'Licensing check flags' }) | Select-Object -First 1
        $totalLine | Should -Match ': 1 total' -Because 'the sub-lines are the members summing into this figure'
        $subLine = @($lines | Where-Object { $_ -match 'Power BI \(no Pro/PPU\)' }) | Select-Object -First 1
        $subLine | Should -Not -BeNullOrEmpty
        $subLine | Should -Match ':\s*1' -Because 'the AssessmentDoc parser captures a compliance line only on a digit after the colon'
        $subLine | Should -Match 'shared-capacity Power BI content with no Power BI license'
    }

    It 'CONTROL: with no such tag both surfaces read zero rather than omitting the lines' {
        $noneRows = @((New-MockUserRow -UPN 'clean@c.com' -Category 'No Findings' -AnnualCost 400 -Savings 0))
        $exec = Build-ExecutiveSummary -UserRows $noneRows -SkuInventoryData @{}
        $own = $exec | Where-Object { $_.Category -eq 'Power BI consumers without a qualifying Power BI license (shared capacity)' } | Select-Object -First 1
        $own | Should -Not -BeNullOrEmpty
        [int]$own.Users | Should -Be 0
        $txtPath = Export-OptimizationSummaryText -UserRows $noneRows -SummaryRows $exec `
            -OutputFolder $TestDrive -Timestamp 'A4PBINONE'
        @(Get-Content $txtPath | Where-Object { $_ -match 'Power BI \(no Pro/PPU\)' }) | Select-Object -First 1 | Should -Match ':\s*0'
    }
}

Describe 'A4 -- the Power BI guest tenant notice (Q2)' {
    BeforeAll {
        $script:a4gRows = @((New-MockUserRow -UPN 'clean@c.com' -Category 'No Findings' -AnnualCost 400 -Savings 0))
    }

    It 'renders on both surfaces at a positive count, with the home-tenant caveat and no euro figure' {
        $exec = Build-ExecutiveSummary -UserRows $script:a4gRows -SkuInventoryData @{} -PbiGuestConsumerCount 3
        $row = $exec | Where-Object { $_.Category -like 'POWER BI GUEST NOTICE:*' } | Select-Object -First 1
        $row | Should -Not -BeNullOrEmpty
        $row.Tier | Should -Be 'Tenant'
        [int]$row.Users | Should -Be 3
        $row.Category | Should -Match '3 guest accounts'
        $row.Category | Should -Match 'can be assigned by their home tenant'
        $row.Category | Should -Not -Match ':\s*EUR' -Because 'a count-only tenant row must stay invisible to the money parsers'
        $txtPath = Export-OptimizationSummaryText -UserRows $script:a4gRows -SummaryRows $exec `
            -OutputFolder $TestDrive -Timestamp 'A4GUEST3' -PbiGuestConsumerCount 3
        $line = @(Get-Content $txtPath | Where-Object { $_ -match 'Power BI guest consumers' }) | Select-Object -First 1
        $line | Should -Not -BeNullOrEmpty
        $line | Should -Match ':\s*3 guest accounts' -Because 'a digit must follow the colon or the AssessmentDoc parser drops the line'
        $line | Should -Match 'can come from their home tenant'
    }

    It 'agrees at a count of one (Get-LoaCountPhrase, no "1 guest accounts")' {
        $exec = Build-ExecutiveSummary -UserRows $script:a4gRows -SkuInventoryData @{} -PbiGuestConsumerCount 1
        $row = $exec | Where-Object { $_.Category -like 'POWER BI GUEST NOTICE:*' } | Select-Object -First 1
        $row.Category | Should -Match '1 guest account acted'
        $row.Category | Should -Not -Match '1 guest accounts'
    }

    It 'is absent at the -1 unmeasured default AND at a measured 0 (pinned decision)' {
        # -1 is "the Power BI activity log was not collected"; 0 is measured-and-empty. Both
        # suppress: a notice reading "0 guest accounts" is noise, not information.
        foreach ($n in @(-1, 0)) {
            $exec = Build-ExecutiveSummary -UserRows $script:a4gRows -SkuInventoryData @{} -PbiGuestConsumerCount $n
            @($exec | Where-Object { $_.Category -like 'POWER BI GUEST NOTICE:*' }) |
                Should -BeNullOrEmpty -Because "count $n must render no row"
            $txtPath = Export-OptimizationSummaryText -UserRows $script:a4gRows -SummaryRows $exec `
                -OutputFolder $TestDrive -Timestamp "A4GUEST$([math]::Abs($n))X" -PbiGuestConsumerCount $n
            @(Get-Content $txtPath | Where-Object { $_ -match 'Power BI guest consumers' }) |
                Should -BeNullOrEmpty -Because "count $n must render no .txt twin either"
        }
    }

    It 'BACK-COMPAT: a caller that passes nothing renders no row on either surface' {
        $exec = Build-ExecutiveSummary -UserRows $script:a4gRows -SkuInventoryData @{}
        @($exec | Where-Object { $_.Category -like 'POWER BI GUEST NOTICE:*' }) | Should -BeNullOrEmpty
        $txtPath = Export-OptimizationSummaryText -UserRows $script:a4gRows -SummaryRows $exec `
            -OutputFolder $TestDrive -Timestamp 'A4GUESTDEF'
        @(Get-Content $txtPath | Where-Object { $_ -match 'Power BI guest consumers' }) | Should -BeNullOrEmpty
    }

    It 'the two surfaces gate IDENTICALLY across the whole count range (parity matrix)' {
        # The house rule for every tenant notice in this module: if either side moves alone,
        # the customer Word document and the exec CSV disagree about the same tenant.
        foreach ($n in @(-5, -1, 0, 1, 2, 50)) {
            $exec = Build-ExecutiveSummary -UserRows $script:a4gRows -SkuInventoryData @{} -PbiGuestConsumerCount $n
            $csvHas = @($exec | Where-Object { $_.Category -like 'POWER BI GUEST NOTICE:*' }).Count -gt 0
            $txtPath = Export-OptimizationSummaryText -UserRows $script:a4gRows -SummaryRows $exec `
                -OutputFolder $TestDrive -Timestamp "A4PARITY$([math]::Abs($n))" -PbiGuestConsumerCount $n
            $txtHas = @(Get-Content $txtPath | Where-Object { $_ -match 'Power BI guest consumers' }).Count -gt 0
            $txtHas | Should -Be $csvHas -Because "count $n must render on both surfaces or neither"
            $csvHas | Should -Be ($n -gt 0) -Because "count $n renders only when positive"
        }
    }
}

Describe 'B1 -- 178 Power BI PPU rows reach both summary surfaces' {
    BeforeAll {
        # One mock row per emitted tag (the A4 / Task 6 fixture idiom). The two savings-bearing
        # verdicts carry a col-98 'Savings Breakdown' slice, because the Tier-2 row is
        # slice-based: a carrier whose euros booked under another primary must still show its
        # true PPU portion. PBI_PPU_UNRESOLVED is always Savings 0 -- an evidence gap -- so it
        # feeds a Product count row and nothing else.
        $script:ppuRows = @(
            (New-MockUserRow -UPN 'shelf@c.com' -Category 'Power BI PPU Activity Review' -AnnualCost 249.60 -Savings 249.60 `
                -Tags 'PBI_PPU_SHELFWARE' -Breakdown 'PBI_PPU_SHELFWARE=249.60')
            (New-MockUserRow -UPN 'topro@c.com' -Category 'Power BI PPU Activity Review' -AnnualCost 249.60 -Savings 104.40 `
                -Tags 'PBI_PPU_TO_PRO' -Breakdown 'PBI_PPU_TO_PRO=104.40')
            (New-MockUserRow -UPN 'gap@c.com' -Category 'Power BI PPU Activity Review' -AnnualCost 249.60 -Savings 0 `
                -Tags 'PBI_PPU_UNRESOLVED' -Breakdown '')
            (New-MockUserRow -UPN 'clean@c.com' -Category 'No Findings' -AnnualCost 400 -Savings 0)
        )
        $script:ppuSum = Build-ExecutiveSummary -UserRows $script:ppuRows -SkuInventoryData @{}
        $script:ppuTier2Label = 'Power BI PPU Right-Sizing (unused, or no Premium Per User workspace used)'
    }

    It 'The Tier-2 row books both savings-bearing tags from their own slices, and not the evidence gap' {
        # MUTATION: drop either tag from the Tier-2 row's tag lists -> Users falls to 1 and the
        # amount to that tag's slice alone, which this It fails on.
        $row = $script:ppuSum | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -eq $script:ppuTier2Label } | Select-Object -First 1
        $row | Should -Not -BeNullOrEmpty
        [int]$row.Users | Should -Be 2 -Because 'shelf@c.com and topro@c.com carry the two booked tags; gap@c.com carries neither'
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be ([decimal]354.00)
    }

    It 'It is its OWN row -- the Power BI Pro activity row does not absorb it' {
        # Premium Per User is a different licence at a different price, and 176 exits on a PPU
        # co-hold so the two populations never overlap. Folding them would report one figure
        # for two licences.
        $pro = $script:ppuSum | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Power BI Pro Unused / Viewer on Capacity*' } | Select-Object -First 1
        $pro | Should -Not -BeNullOrEmpty
        [int]$pro.Users | Should -Be 0 -Because 'no row here carries a Power BI Pro activity tag'
        $script:ppuTier2Label | Should -Not -BeLike 'Power BI Pro*'
    }

    It 'The three Product rows count one tag each, count-only by decision D7' -ForEach @(
        @{ Label = 'Power BI PPU Unused (no activity recorded in the collected log)'; Upn = 'shelf@c.com' }
        @{ Label = 'Power BI PPU to Pro (no Premium Per User workspace used)'; Upn = 'topro@c.com' }
        @{ Label = 'Power BI PPU unclassified (workspace capacity mode could not be read)'; Upn = 'gap@c.com' }
    ) {
        $row = $script:ppuSum | Where-Object { $_.Tier -eq 'Product' -and $_.Category -eq $Label } | Select-Object -First 1
        $row | Should -Not -BeNullOrEmpty -Because "the row for $Upn's tag must exist"
        [int]$row.Users | Should -Be 1
        $row.'Annual Amount (EUR)' | Should -Be '' -Because 'the Product section is count-only by decision D7'
    }

    It 'Estimated Optimization Potential carries the two booked figures and not the gap' {
        $opt = $script:ppuSum | Where-Object { $_.Category -eq 'Estimated Optimization Potential' } | Select-Object -First 1
        $opt | Should -Not -BeNullOrEmpty
        (ConvertTo-StableDecimal $opt.'Annual Amount (EUR)') | Should -Be ([decimal]354.00) -Because 'gap@c.com books Savings=0 on its own row'
    }

    It 'The .txt twin renders the Tier-2 money line and the three count lines' {
        $txtPath = Export-OptimizationSummaryText -UserRows $script:ppuRows -SummaryRows $script:ppuSum `
            -OutputFolder $TestDrive -Timestamp 'B1PPUTXT'
        $lines = Get-Content $txtPath
        $tier2Line  = @($lines | Where-Object { $_ -match 'Power BI PPU right-sizing \(unused / no PPU work\)' }) | Select-Object -First 1
        $unusedLine = @($lines | Where-Object { $_ -match 'Power BI PPU unused \(activity log\)' })   | Select-Object -First 1
        $toProLine  = @($lines | Where-Object { $_ -match 'Power BI PPU to Pro' })                    | Select-Object -First 1
        $gapLine    = @($lines | Where-Object { $_ -match 'Power BI PPU unclassified' })              | Select-Object -First 1
        $tier2Line  | Should -Not -BeNullOrEmpty
        $unusedLine | Should -Not -BeNullOrEmpty
        $toProLine  | Should -Not -BeNullOrEmpty
        $gapLine    | Should -Not -BeNullOrEmpty
        # N2 rendering is culture-dependent ('354.00' or '354,00') -- pin the digits only.
        $tier2Line  | Should -Match '354[.,]00'
        $tier2Line  | Should -Match '\(2 accounts\)'
        $unusedLine | Should -Match ':\s*1\b'
        $toProLine  | Should -Match ':\s*1\b'
        $gapLine    | Should -Match ':\s*1\b'
    }

    It 'CSV and .txt must never disagree -- the same figure and the same user count on both' {
        # The module's own comment on this pair says exactly that. Enforced rather than
        # trusted: the two lines are built from separate expressions, so either can move alone.
        $row = $script:ppuSum | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -eq $script:ppuTier2Label } | Select-Object -First 1
        $txtPath = Export-OptimizationSummaryText -UserRows $script:ppuRows -SummaryRows $script:ppuSum `
            -OutputFolder $TestDrive -Timestamp 'B1PPUAGREE'
        $tier2Line = @(Get-Content $txtPath | Where-Object { $_ -match 'Power BI PPU right-sizing \(unused / no PPU work\)' }) | Select-Object -First 1
        $tier2Line | Should -Not -BeNullOrEmpty
        $digits = ((ConvertTo-StableDecimal $row.'Annual Amount (EUR)')).ToString('N2') -replace '[^\d]', ''
        (($tier2Line -replace '[^\d]', '') -match $digits) | Should -BeTrue -Because "the .txt line must carry the CSV amount $($row.'Annual Amount (EUR)')"
        $tier2Line | Should -Match "\($([int]$row.Users) accounts\)"
    }

    It 'Both surfaces count the UNION of the two tags, not their sum, when one user carries both' {
        # 178 fires at most one rec per user today, so the two tags are exclusive on every real
        # run and a plain sum happens to equal the union -- the fixture above cannot tell the
        # forms apart. This one carries a user with BOTH tags so they diverge: the sum counts
        # her twice (3), the union counts her once (2).
        $bothRows = @(
            (New-MockUserRow -UPN 'both@c.com' -Category 'Power BI PPU Activity Review' -AnnualCost 249.60 -Savings 249.60 `
                -Tags 'PBI_PPU_SHELFWARE;PBI_PPU_TO_PRO' -Breakdown 'PBI_PPU_SHELFWARE=249.60')
            (New-MockUserRow -UPN 'shelfonly@c.com' -Category 'Power BI PPU Activity Review' -AnnualCost 249.60 -Savings 249.60 `
                -Tags 'PBI_PPU_SHELFWARE' -Breakdown 'PBI_PPU_SHELFWARE=249.60')
        )
        $bothSum = Build-ExecutiveSummary -UserRows $bothRows -SkuInventoryData @{}
        $row = $bothSum | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -eq $script:ppuTier2Label } | Select-Object -First 1
        [int]$row.Users | Should -Be 2
        $txtPath = Export-OptimizationSummaryText -UserRows $bothRows -SummaryRows $bothSum `
            -OutputFolder $TestDrive -Timestamp 'B1PPUUNION'
        $tier2Line = @(Get-Content $txtPath | Where-Object { $_ -match 'Power BI PPU right-sizing \(unused / no PPU work\)' }) | Select-Object -First 1
        $tier2Line | Should -Match '\(2 accounts\)' -Because 'a mutation back to the plain sum renders 3'
        $tier2Line | Should -Not -Match '\(3 accounts\)'
    }

    It 'CONTROL: with no such tag every row and line reads zero rather than disappearing' {
        $noneRows = @((New-MockUserRow -UPN 'clean@c.com' -Category 'No Findings' -AnnualCost 400 -Savings 0))
        $exec = Build-ExecutiveSummary -UserRows $noneRows -SkuInventoryData @{}
        $row = $exec | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -eq $script:ppuTier2Label } | Select-Object -First 1
        $row | Should -Not -BeNullOrEmpty
        [int]$row.Users | Should -Be 0
        foreach ($label in @(
            'Power BI PPU Unused (no activity recorded in the collected log)'
            'Power BI PPU to Pro (no Premium Per User workspace used)'
            'Power BI PPU unclassified (workspace capacity mode could not be read)'
        )) {
            $p = $exec | Where-Object { $_.Tier -eq 'Product' -and $_.Category -eq $label } | Select-Object -First 1
            $p | Should -Not -BeNullOrEmpty
            [int]$p.Users | Should -Be 0
        }
        $txtPath = Export-OptimizationSummaryText -UserRows $noneRows -SummaryRows $exec `
            -OutputFolder $TestDrive -Timestamp 'B1PPUNONE'
        @(Get-Content $txtPath | Where-Object { $_ -match 'Power BI PPU unused \(activity log\)' }) |
            Select-Object -First 1 | Should -Match ':\s*0'
    }
}

Describe 'PR C (C3) -- the Power BI capacity-trade tenant row prices the trade on the MEASURED population' {
    BeforeAll {
        $script:c3Rows = @((New-MockUserRow -UPN 'clean@c.com' -Category 'No Findings' -AnnualCost 400 -Savings 0))
        # The SAME object Helpers holds: Initialize-SkuData returns its module-scope $script:SkuData
        # by reference, so removing a key from THIS MonthlyPrices map is exactly what
        # Get-SkuMonthlyPrice sees afterwards (the 095 S5 mutate-and-restore idiom in
        # Scenarios.Tests.ps1). Re-initialising here is what the cg28 catalogue Describe in
        # Helpers.Tests.ps1 does too.
        $script:c3Sku   = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        $script:c3Inv   = [System.Globalization.CultureInfo]::InvariantCulture
        $script:c3Lead  = 'Power BI view-only seats on shared capacity:'

        function script:Get-C3Exec {
            param([int]$N, [int]$State)
            return (Build-ExecutiveSummary -UserRows $script:c3Rows -SkuInventoryData @{} `
                -PbiCapacityCandidateCount $N -PbiQualifyingCapacityState $State)
        }
        function script:Get-C3Row {
            param([int]$N, [int]$State)
            $exec = Get-C3Exec -N $N -State $State
            return ($exec | Where-Object { $_.Tier -eq 'Tenant' -and $_.Category -like "$($script:c3Lead)*" } | Select-Object -First 1)
        }
        function script:Get-C3TxtLine {
            param([int]$N, [int]$State, [string]$OutputFolder, [string]$Stamp)
            $exec = Get-C3Exec -N $N -State $State
            $txtPath = Export-OptimizationSummaryText -UserRows $script:c3Rows -SummaryRows $exec `
                -OutputFolder $OutputFolder -Timestamp $Stamp `
                -PbiCapacityCandidateCount $N -PbiQualifyingCapacityState $State
            return (@(Get-Content $txtPath | Where-Object { $_ -like "*$($script:c3Lead)*" }) | Select-Object -First 1)
        }
        function script:Invoke-C3WithoutPrices {
            # Removes the named price rows for the duration of $Body and restores them in
            # finally -- INCLUDING the absent case, so the helper cannot leave a key behind
            # (the 095 S5 symmetric-restore idiom).
            param([string[]]$Skus, [scriptblock]$Body)
            $saved = @{}
            foreach ($s in $Skus) {
                if ($script:c3Sku.MonthlyPrices.ContainsKey($s)) { $saved[$s] = $script:c3Sku.MonthlyPrices[$s] }
            }
            try {
                foreach ($s in $Skus) { [void]$script:c3Sku.MonthlyPrices.Remove($s) }
                & $Body
            } finally {
                foreach ($s in $Skus) {
                    if ($saved.ContainsKey($s)) { $script:c3Sku.MonthlyPrices[$s] = $saved[$s] }
                    else                        { [void]$script:c3Sku.MonthlyPrices.Remove($s) }
                }
            }
        }
        function script:Format-C3Money([decimal]$v) { return ('EUR ' + $v.ToString('N2', $script:c3Inv)) }
    }

    It 'renders at N=3 / state 0: Users 3, Amount BLANK, the Pro euros in prose only' {
        $row = Get-C3Row -N 3 -State 0
        $row | Should -Not -BeNullOrEmpty
        $row.Tier | Should -Be 'Tenant'
        [int]$row.Users | Should -Be 3
        # MUTANT: pass $proAnnualTotal (435.60) as the Amount argument -> this pin fails.
        # Count-only by contract: the euros belong to no subtotal and to no per-user card.
        $row.'Annual Amount (EUR)' | Should -Be ''
        $row.'Pct of Spend' | Should -Be ''
        $pro = Get-SkuMonthlyPrice 'POWER_BI_PRO'
        $pro | Should -BeGreaterThan ([decimal]0) -Because 'the shipped price list carries Power BI Pro'
        $expectedAnnual = [math]::Round(3 * $pro * 12, 2)
        $row.Category | Should -Match ([regex]::Escape("(about $(Format-C3Money $expectedAnnual)/yr in Pro licenses)"))
        $row.Category | Should -Match '435\.60' -Because 'Pro 12.10 x 12 x 3 on the shipped list'
        $row.Category | Should -Match '^Power BI view-only seats on shared capacity: 3 seats hold Power BI Pro only to view content that a free license could view on F64\+ or Premium capacity'
        # Never the booking voice on a count-only row, and invisible to the money parsers.
        $row.Category | Should -Not -Match 'Potential savings'
        $row.Category | Should -Not -Match 'would save'
        $row.Category | Should -Not -Match ':\s*EUR'
    }

    It 'state 0 on the LIVE price list: both break-even clauses, Z and Z2 DERIVED from the same price reads' {
        $pro = Get-SkuMonthlyPrice 'POWER_BI_PRO'
        $f64 = Get-SkuMonthlyPrice 'FABRIC_F64'
        $res = Get-SkuMonthlyPrice 'FABRIC_F64_RESERVED'
        $f64 | Should -BeGreaterThan ([decimal]0) -Because 'FABRIC_F64 ships priced'
        $res | Should -BeGreaterThan ([decimal]0) -Because 'FABRIC_F64_RESERVED ships priced'
        $z  = [long][math]::Ceiling($f64 / $pro)
        $z2 = [long][math]::Ceiling($res / $pro)
        $expectedTail = ". Fabric F64, the smallest capacity that qualifies view-only users for Fabric (Free), lists at about $(Format-C3Money $f64)/month pay-as-you-go, so it pays for itself from $(Get-LoaCountPhrase -Count $z -Singular 'such seat') (about $(Format-C3Money $res)/month on a one- or three-year reservation, or $(Get-LoaCountPhrase -Count $z2 -Singular 'seat'))."
        $row = Get-C3Row -N 3 -State 0
        $row.Category | Should -Match ([regex]::Escape($expectedTail) + '$')
        $row.Category | Should -Not -Match 'not in the current price list'
        $row.Category | Should -Not -Match 'already owns'
        # Monthly on BOTH sides: a mutant dividing the annual F64 figure by the monthly Pro price
        # (or the reverse) moves Z by a factor of 12 and the exact tail above fails.
        $z | Should -BeGreaterThan 1
        $z2 | Should -BeLessThan $z -Because 'the reservation lists below pay-as-you-go'
    }

    It 'state 0 with NEITHER F64 row priced: names the missing price row, no break-even, no reservation' {
        Invoke-C3WithoutPrices -Skus @('FABRIC_F64', 'FABRIC_F64_RESERVED') -Body {
            (Get-SkuMonthlyPrice 'FABRIC_F64') | Should -Be ([decimal]0) -Because 'the row really is gone for the call'
            (Get-SkuMonthlyPrice 'FABRIC_F64_RESERVED') | Should -Be ([decimal]0)
            $row = Get-C3Row -N 3 -State 0
            $row | Should -Not -BeNullOrEmpty
            $row.Category | Should -Match ([regex]::Escape('. No qualifying capacity was found in this tenant, and the Fabric F64 capacity price is not in the current price list.') + '$')
            $row.Category | Should -Match '435\.60' -Because 'the Pro parenthetical is independent of the F64 price'
            $row.Category | Should -Not -Match 'pays for itself'
            $row.Category | Should -Not -Match 'reservation'
            $row.Category | Should -Not -Match 'EUR 0\.00' -Because 'an absent price row is named, never rendered as a zero'
        }
        (Get-SkuMonthlyPrice 'FABRIC_F64') | Should -BeGreaterThan ([decimal]0) -Because 'the finally block restored the row'
        (Get-SkuMonthlyPrice 'FABRIC_F64_RESERVED') | Should -BeGreaterThan ([decimal]0)
    }

    It 'state 0 with only the reservation row missing: the pay-as-you-go clause alone, no parenthetical' {
        Invoke-C3WithoutPrices -Skus @('FABRIC_F64_RESERVED') -Body {
            $pro = Get-SkuMonthlyPrice 'POWER_BI_PRO'
            $f64 = Get-SkuMonthlyPrice 'FABRIC_F64'
            $z   = [long][math]::Ceiling($f64 / $pro)
            $row = Get-C3Row -N 3 -State 0
            $row.Category | Should -Match ([regex]::Escape("lists at about $(Format-C3Money $f64)/month pay-as-you-go, so it pays for itself from $(Get-LoaCountPhrase -Count $z -Singular 'such seat').") + '$')
            $row.Category | Should -Not -Match 'reservation'
            $row.Category | Should -Not -Match 'price list'
        }
        (Get-SkuMonthlyPrice 'FABRIC_F64_RESERVED') | Should -BeGreaterThan ([decimal]0) -Because 'restored'
    }

    It 'state 1: the tenant already owns qualifying capacity -- no break-even, no price-list sentence' {
        $row = Get-C3Row -N 3 -State 1
        $row | Should -Not -BeNullOrEmpty
        $row.Category | Should -Match ([regex]::Escape('in Pro licenses). The tenant already owns qualifying capacity, so moving that content there is the lever.') + '$')
        $row.Category | Should -Not -Match 'Fabric F64,'
        $row.Category | Should -Not -Match 'pays for itself'
        $row.Category | Should -Not -Match 'price list'
        $row.'Annual Amount (EUR)' | Should -Be ''
    }

    It 'state -1: the seat fact alone -- nothing about capacity ownership (MUTANT: -1 read as 0 renders the F64 sentence)' {
        $row = Get-C3Row -N 3 -State -1
        $row | Should -Not -BeNullOrEmpty
        $row.Category | Should -Match ([regex]::Escape('in Pro licenses).') + '$')
        $row.Category | Should -Not -Match 'Fabric F64,'
        $row.Category | Should -Not -Match 'already owns'
        $row.Category | Should -Not -Match 'price list'
        $row.Category | Should -Not -Match 'pays for itself'
        $row.Category | Should -Not -Match 'No qualifying capacity'
    }

    It 'agrees at a count of one (Get-LoaCountPhrase + verb agreement, no "1 seats hold")' {
        $row = Get-C3Row -N 1 -State 1
        $row.Category | Should -Match ([regex]::Escape('capacity: 1 seat holds Power BI Pro only'))
        $row.Category | Should -Not -Match '1 seats'
        $row.Category | Should -Not -Match '1 seat hold '
        [int]$row.Users | Should -Be 1
    }

    It 'N=0 and N=-1 render no row on either surface, in every capacity state' {
        foreach ($n in @(0, -1)) {
            foreach ($state in @(-1, 0, 1)) {
                (Get-C3Row -N $n -State $state) | Should -BeNullOrEmpty -Because "count $n / state $state must render no row"
                (Get-C3TxtLine -N $n -State $state -OutputFolder $TestDrive -Stamp "C3NONE$([math]::Abs($n))S$([math]::Abs($state))") |
                    Should -BeNullOrEmpty -Because "count $n / state $state must render no .txt twin either"
            }
        }
    }

    It 'the .txt twin carries the IDENTICAL sentence for the same inputs (one builder, two surfaces)' {
        foreach ($state in @(-1, 0, 1)) {
            $row  = Get-C3Row -N 3 -State $state
            $line = Get-C3TxtLine -N 3 -State $state -OutputFolder $TestDrive -Stamp "C3TWIN$([math]::Abs($state))"
            $line | Should -Not -BeNullOrEmpty
            $line.Trim() | Should -BeExactly $row.Category -Because "state $state must read the same on both surfaces"
            $line | Should -Match ':\s*3 seats' -Because 'a digit must follow the colon or the AssessmentDoc parser drops the line'
            $line | Should -Not -Match ':\s*EUR'
        }
    }

    It 'the count-only row above it is byte-identical (label pinned) and still books nothing' {
        $exec = Get-C3Exec -N 3 -State 0
        $countOnly = $exec | Where-Object { $_.Tier -eq 'Tenant' -and $_.Category -like 'Power BI viewers whose content is not confirmed*' } | Select-Object -First 1
        $countOnly | Should -Not -BeNullOrEmpty
        $countOnly.Category | Should -BeExactly 'Power BI viewers whose content is not confirmed on F64+/P capacity (Free candidates if capacity is added and workspaces moved)'
        $countOnly.'Annual Amount (EUR)' | Should -BeNullOrEmpty
        # ORDER: the priced row sits directly after the count-only one.
        $cats = @($exec | ForEach-Object { $_.Category })
        $i = [array]::IndexOf($cats, $countOnly.Category)
        $cats[$i + 1] | Should -BeLike "$($script:c3Lead)*"
    }

    It 'BACK-COMPAT: a caller that passes nothing renders no row on either surface' {
        $exec = Build-ExecutiveSummary -UserRows $script:c3Rows -SkuInventoryData @{}
        @($exec | Where-Object { $_.Category -like "$($script:c3Lead)*" }) | Should -BeNullOrEmpty
        $txtPath = Export-OptimizationSummaryText -UserRows $script:c3Rows -SummaryRows $exec `
            -OutputFolder $TestDrive -Timestamp 'C3DEFAULT'
        @(Get-Content $txtPath | Where-Object { $_ -like "*$($script:c3Lead)*" }) | Should -BeNullOrEmpty
    }

    It 'the two surfaces gate IDENTICALLY across the count x state matrix (parity)' {
        foreach ($n in @(-5, -1, 0, 1, 3, 40)) {
            foreach ($state in @(-1, 0, 1)) {
                $csvHas = $null -ne (Get-C3Row -N $n -State $state)
                $txtHas = $null -ne (Get-C3TxtLine -N $n -State $state -OutputFolder $TestDrive -Stamp "C3PAR$([math]::Abs($n))S$([math]::Abs($state))")
                $txtHas | Should -Be $csvHas -Because "count $n / state $state must render on both surfaces or neither"
                $csvHas | Should -Be ($n -gt 0) -Because "count $n renders only when positive, whatever the capacity state"
            }
        }
    }
}

Describe 'Disabled accounts -- the paid / free-SKU-only split is counted, not hard-coded (2026-10-01)' {
    # The split used to be hard-coded (free 0, paid = all): a tenant whose disabled accounts all
    # held free SKUs only read "license cost is wasted" for every one of them.
    BeforeAll {
        $script:daFree = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$script:daFree.Add('FLOW_FREE')
        [void]$script:daFree.Add('POWER_BI_STANDARD')
        $script:daRows = @(
            (New-MockUserRow -UPN 'paid@c.com' -Category 'Disabled Account' -AnnualCost 229.20 -Savings 229.20 -Licenses 'SPB; FLOW_FREE' -Tags 'DISABLED_ACCOUNT')
            (New-MockUserRow -UPN 'free1@c.com' -Category 'Disabled Account' -Licenses 'FLOW_FREE' -Tags 'DISABLED_ACCOUNT')
            (New-MockUserRow -UPN 'free2@c.com' -Category 'Disabled Account' -Licenses 'power_bi_standard' -Tags 'DISABLED_SHARED_MAILBOX')
            (New-MockUserRow -UPN 'unpriced@c.com' -Category 'Disabled Account' -Licenses 'TEST_UNPRICED_PAID_SKU' -Tags 'DISABLED_ACCOUNT')
        )
        function script:Get-DaSummaryText {
            param($Rows, $SkuInventoryData, [string]$Ts)
            $summary = Build-ExecutiveSummary -UserRows $Rows -SkuInventoryData @{}
            $p = Export-OptimizationSummaryText -UserRows $Rows -SummaryRows $summary -OutputFolder $TestDrive -Timestamp $Ts -SkuInventoryData $SkuInventoryData
            Get-Content $p -Raw
        }
    }

    It 'counts a disabled account as free-SKU-only only when every licence it holds is on the free list' {
        # free2 holds the free SKU in lower case: the set is OrdinalIgnoreCase, while an array copy
        # of it (the if-expression trap) would compare case-sensitively.
        $t = Get-DaSummaryText -Rows $script:daRows -SkuInventoryData @{ FreeSkuSet = $script:daFree } -Ts 'DASPLIT1'
        $t | Should -Match '\(2 paid, 2 free-SKU-only\)'
        $t | Should -Match 'Disabled accounts \(paid SKU\) : 2 '
        $t | Should -Match 'Disabled accounts \(free SKU\) : 2 '
    }

    It 'a disabled account with no licence in its cell counts as paid, never as free-only' {
        # "Every licence it holds is free" is vacuously true of an empty cell. 010 never gives
        # such a row the Disabled Account primary today (it returns on an unlicensed account),
        # so this pins the guard for any other producer.
        $row = New-MockUserRow -UPN 'empty@c.com' -Category 'Disabled Account' -Licenses '' -Tags 'DISABLED_ACCOUNT'
        $t = Get-DaSummaryText -Rows @($row) -SkuInventoryData @{ FreeSkuSet = $script:daFree } -Ts 'DASPLIT4'
        $t | Should -Match '\(1 paid, 0 free-SKU-only\)'
    }

    It 'an unpriced licence counts as paid, never as free' {
        $t = Get-DaSummaryText -Rows @($script:daRows[3]) -SkuInventoryData @{ FreeSkuSet = $script:daFree } -Ts 'DASPLIT2'
        $t | Should -Match '\(1 paid, 0 free-SKU-only\)'
    }

    It 'without a readable free list nothing is classified as free (the previous all-paid reading)' {
        $t = Get-DaSummaryText -Rows $script:daRows -SkuInventoryData @{} -Ts 'DASPLIT3'
        $t | Should -Match '\(4 paid, 0 free-SKU-only\)'
        $t | Should -Match 'Disabled accounts \(free SKU\) : 0 '
    }
}

Describe 'Disabled accounts -- a name is a label: named-but-unpriced is paid, trial-named is free (free-SKU-only count)' {
    # The count reads "free" through Test-SkuRecognisedFree, the predicate 010's card and
    # Get-PaidSkuStack use, so the summary line and the cards cannot disagree. Real catalogue
    # spellings; non-vacuity asserted below.
    BeforeAll {
        $script:nfCat = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        foreach ($s in @('DYN365_BUSCENTRAL_PREMIUM', 'TEAMS_COMMERCIAL_TRIAL')) {
            $script:nfCat.FriendlyNames.ContainsKey($s) | Should -BeTrue -Because "non-vacuity: $s is a named part number"
            $script:nfCat.MonthlyPrices.ContainsKey($s) | Should -BeFalse -Because "non-vacuity: $s has no price row"
        }
        $script:nfCat.MonthlyPrices['TEAMS_EXPLORATORY'] | Should -Be 0 -Because 'non-vacuity: TEAMS_EXPLORATORY carries an explicit 0.00 row'
        $script:nfFree = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($s in @($script:nfCat.FreeSkuSet)) { [void]$script:nfFree.Add($s) }
        function script:Get-NfSummaryText {
            param($Rows, $SkuInventoryData, [string]$Ts)
            $summary = Build-ExecutiveSummary -UserRows $Rows -SkuInventoryData @{}
            $outFile = Export-OptimizationSummaryText -UserRows $Rows -SummaryRows $summary -OutputFolder $TestDrive -Timestamp $Ts -SkuInventoryData $SkuInventoryData
            Get-Content $outFile -Raw
        }
        function script:New-NfRow {
            param([string]$Upn, [string]$Licenses)
            New-MockUserRow -UPN $Upn -Category 'Disabled Account' -Licenses $Licenses -Tags 'DISABLED_ACCOUNT'
        }
    }

    It 'a named licence with no price row counts as PAID, never free-SKU-only' {
        $rows = @(New-NfRow -Upn 'named@c.com' -Licenses 'DYN365_BUSCENTRAL_PREMIUM')
        $t = Get-NfSummaryText -Rows $rows -SkuInventoryData @{ FreeSkuSet = $script:nfFree } -Ts 'NFSPLIT1'
        $t | Should -Match '\(1 paid, 0 free-SKU-only\)'
    }

    It 'a trial-named licence and an explicit 0.00 row count as free-SKU-only' {
        $rows = @(
            (New-NfRow -Upn 'trial@c.com' -Licenses 'TEAMS_COMMERCIAL_TRIAL')
            (New-NfRow -Upn 'zero@c.com' -Licenses 'TEAMS_EXPLORATORY')
            (New-NfRow -Upn 'both@c.com' -Licenses 'TEAMS_COMMERCIAL_TRIAL; TEAMS_EXPLORATORY')
            (New-NfRow -Upn 'mixed@c.com' -Licenses 'TEAMS_COMMERCIAL_TRIAL; DYN365_BUSCENTRAL_PREMIUM')
        )
        $t = Get-NfSummaryText -Rows $rows -SkuInventoryData @{ FreeSkuSet = $script:nfFree } -Ts 'NFSPLIT2'
        $t | Should -Match '\(1 paid, 3 free-SKU-only\)'
    }

    It 'a licence whose product NAME says Trial or Free counts as free-SKU-only (POWER_BI_STANDARD_FACULTY, MS_TEAMS_IW), and a name without those words does not' {
        # SMB_APPS ("Business Apps (free)") was the first of these until 2026-10-11, when it got an explicit
        # 0.00 row: it is in the inventory free set now, which the 0.00-row It above covers.
        foreach ($s in @('POWER_BI_STANDARD_FACULTY', 'MS_TEAMS_IW')) {
            $script:nfCat.FriendlyNames[$s] | Should -Match '(?i)\btrial\b|\bfree\b' -Because "non-vacuity: the product name of $s says so"
            $script:nfCat.MonthlyPrices.ContainsKey($s) | Should -BeFalse -Because "non-vacuity: $s has no price row"
            $script:nfFree.Contains($s) | Should -BeFalse -Because "non-vacuity: $s is not in the inventory free set, only its name frees it"
        }
        $rows = @(
            (New-NfRow -Upn 'apps@c.com' -Licenses 'POWER_BI_STANDARD_FACULTY')
            (New-NfRow -Upn 'teams@c.com' -Licenses 'MS_TEAMS_IW')
            (New-NfRow -Upn 'named@c.com' -Licenses 'DYN365_BUSCENTRAL_PREMIUM')
        )
        $t = Get-NfSummaryText -Rows $rows -SkuInventoryData @{ FreeSkuSet = $script:nfFree } -Ts 'NFSPLIT9'
        $t | Should -Match '\(1 paid, 2 free-SKU-only\)'
    }

    It 'a positive price beats a free-set entry: a paid suite wrongly listed as free is still paid' {
        $wrong = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$wrong.Add('SPE_E3')
        $rows = @(New-NfRow -Upn 'e3@c.com' -Licenses 'SPE_E3')
        $t = Get-NfSummaryText -Rows $rows -SkuInventoryData @{ FreeSkuSet = $wrong } -Ts 'NFSPLIT3'
        $t | Should -Match '\(1 paid, 0 free-SKU-only\)'
    }

    It 'the run''s OWN free set stays the free list: a 0.00-row licence the inventory does not list counts as paid' {
        $small = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$small.Add('FLOW_FREE')
        $script:nfFree.Contains('TEAMS_EXPLORATORY') | Should -BeTrue -Because 'non-vacuity: the full set lists it'
        $rows = @(New-NfRow -Upn 'zero@c.com' -Licenses 'TEAMS_EXPLORATORY')
        $t = Get-NfSummaryText -Rows $rows -SkuInventoryData @{ FreeSkuSet = $small } -Ts 'NFSPLIT7'
        $t | Should -Match '\(1 paid, 0 free-SKU-only\)'
        $t2 = Get-NfSummaryText -Rows $rows -SkuInventoryData @{ FreeSkuSet = $script:nfFree } -Ts 'NFSPLIT8'
        $t2 | Should -Match '\(0 paid, 1 free-SKU-only\)'
    }

    It 'an unreadable free set classifies nothing as free, a trial name included' {
        $rows = @(
            (New-NfRow -Upn 'trial@c.com' -Licenses 'TEAMS_COMMERCIAL_TRIAL')
            (New-NfRow -Upn 'zero@c.com' -Licenses 'TEAMS_EXPLORATORY')
        )
        $t = Get-NfSummaryText -Rows $rows -SkuInventoryData @{} -Ts 'NFSPLIT4'
        $t | Should -Match '\(2 paid, 0 free-SKU-only\)'
    }

    It 'an inventory catalogue with no price list recognises nothing as free (the load gate, reached through the summary)' {
        $rows = @(
            (New-NfRow -Upn 'trial@c.com' -Licenses 'TEAMS_COMMERCIAL_TRIAL')
            (New-NfRow -Upn 'zero@c.com' -Licenses 'TEAMS_EXPLORATORY')
        )
        $t = Get-NfSummaryText -Rows $rows -SkuInventoryData @{ FreeSkuSet = $script:nfFree; SkuData = @{ MonthlyPrices = @{} } } -Ts 'NFSPLIT5'
        $t | Should -Match '\(2 paid, 0 free-SKU-only\)'
        # non-vacuity: the same rows read free once the price list is the real one
        $t2 = Get-NfSummaryText -Rows $rows -SkuInventoryData @{ FreeSkuSet = $script:nfFree; SkuData = $script:nfCat } -Ts 'NFSPLIT6'
        $t2 | Should -Match '\(0 paid, 2 free-SKU-only\)'
    }
}

Describe 'Exec CSV amounts always carry two decimals (2026-10-01)' {
    It 'an OTHER SAVINGS of 229.2 is written 229.20, never 229.2' {
        $rows = @( (New-MockUserRow -UPN 'other@c.com' -AnnualCost 229.2 -Savings 229.2 -Category 'Compliance Gap' -Tags 'COMPLIANCE_GAP') )
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $other = @($summary | Where-Object { $_.Category -like 'OTHER SAVINGS*' })[0]
        $other | Should -Not -BeNullOrEmpty -Because 'non-vacuity: Compliance Gap savings fall to OTHER SAVINGS'
        $other.'Annual Amount (EUR)' | Should -BeOfType [decimal]
        $other.'Annual Amount (EUR)'.ToString([cultureinfo]::InvariantCulture) | Should -BeExactly '229.20'
        $other.'Annual Amount (EUR)'.ToString([cultureinfo]'nl-BE') | Should -BeExactly '229,20'
    }

    It 'every numeric amount in the exec rows renders with exactly two decimals' {
        $rows = @(
            (New-MockUserRow -UPN 'a@c.com' -AnnualCost 100.5 -Savings 100.5 -Category 'Dormant' -Tags 'DORMANT')
            (New-MockUserRow -UPN 'b@c.com' -AnnualCost 80 -Savings 0 -Category 'No Findings')
            (New-MockUserRow -UPN 'c@c.com' -AnnualCost 12.3 -Savings 12.3 -Category 'Compliance Gap' -Tags 'COMPLIANCE_GAP')
        )
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $amounts = @($summary | Where-Object { $_.'Annual Amount (EUR)' -is [decimal] })
        $amounts.Count | Should -BeGreaterThan 3 -Because 'non-vacuity: the overview, tier and subtotal rows carry decimals'
        foreach ($a in $amounts) {
            $a.'Annual Amount (EUR)'.ToString([cultureinfo]::InvariantCulture) | Should -Match '^-?\d+\.\d{2}$' -Because "row '$($a.Category)'"
        }
    }
}

Describe 'Per-server licences leave the unassigned-seat pool (2026-10-01)' {
    # Microsoft Defender for Endpoint Server is licensed per onboarded server ("Separate license
    # required for each OSE"), so Graph's consumedUnits stays 0 whatever it covers.
    BeforeAll {
        $script:psSkus = @(
            (New-MockSubscribedSku -SkuPartNumber 'MDATP_Server' -Enabled 8 -Consumed 0)
            (New-MockSubscribedSku -SkuPartNumber 'SPB' -Enabled 47 -Consumed 44)
        )
        $script:psRows = @( (New-MockUserRow -UPN 'u@c.com' -AnnualCost 229.20 -Category 'No Findings' -Licenses 'SPB') )
    }

    It 'the exec pool rows and total count the user licence and never the server licence' {
        $summary = Build-ExecutiveSummary -UserRows $script:psRows -SkuInventoryData (New-PaidInventory $script:psSkus) -SubscribedSkus $script:psSkus
        $pool = @($summary | Where-Object { $_.Tier -eq 'Pool' -and $_.Category -notmatch 'TOTAL' })
        $pool.Count | Should -Be 1
        $pool[0].Category | Should -Match '^Microsoft 365 Business Premium \(3/47 unassigned\)$'
        $expected = [math]::Round((Get-SkuMonthlyPrice 'SPB') * 12 * 3, 2)
        @($summary | Where-Object { $_.Category -eq 'POOL WASTE TOTAL' })[0].'Annual Amount (EUR)' | Should -Be $expected
        @($summary | Where-Object { $_.Category -eq 'Estimated Optimization Potential' })[0].'Annual Amount (EUR)' | Should -Be $expected
        # Every tier, not only Pool: the Tier-1 "Unassigned Licenses" list is a fourth
        # unassigned-seat computation (round-1 review). CONTROL: the user licence keeps its row.
        # The name is resolved, not typed: a catalogue rename must not let the row back unseen.
        $serverName = Resolve-SkuFriendlyName 'MDATP_Server'
        $serverName | Should -Not -BeNullOrEmpty
        @($summary | Where-Object { "$($_.Category)".Contains($serverName) }).Count | Should -Be 0
        @($summary | Where-Object { $_.Tier -eq 'Tier 1' -and $_.Category -eq 'Unassigned Licenses: Microsoft 365 Business Premium (3/47)' }).Count | Should -Be 1
    }

    It 'CONTROL -- a per-user licence in the same shape (8 seats, none assigned) is still booked' {
        $skus = @( (New-MockSubscribedSku -SkuPartNumber 'MDATP_XPLAT' -Enabled 8 -Consumed 0) )
        $summary = Build-ExecutiveSummary -UserRows $script:psRows -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus
        @($summary | Where-Object { $_.Tier -eq 'Pool' -and $_.Category -notmatch 'TOTAL' }).Count | Should -Be 1
        @($summary | Where-Object { $_.Category -eq 'POOL WASTE TOTAL' })[0].'Annual Amount (EUR)' | Should -Be ([math]::Round((Get-SkuMonthlyPrice 'MDATP_XPLAT') * 12 * 8, 2))
    }

    It 'the narrative summary keeps the server licence out of the pool and names it on its own line' {
        $summary = Build-ExecutiveSummary -UserRows $script:psRows -SkuInventoryData (New-PaidInventory $script:psSkus) -SubscribedSkus $script:psSkus
        $p = Export-OptimizationSummaryText -UserRows $script:psRows -SummaryRows $summary -OutputFolder $TestDrive -Timestamp 'PERSRV1' -SkuInventoryData (New-PaidInventory $script:psSkus) -SubscribedSkus $script:psSkus
        $t = Get-Content $p -Raw
        $t | Should -Match 'Microsoft 365 Business Premium: 3/47 unassigned'
        $t | Should -Not -Match 'Defender for Endpoint Server: \d+/\d+ unassigned'
        $t | Should -Match 'UNASSIGNED LICENSES \(3 seats across 1 SKU\(s\)\)'
        $t | Should -Match 'SERVER LICENSES -- licensed per onboarded server, so not counted as waste:'
        $t | Should -Match 'Microsoft Defender for Endpoint Server: 8 license\(s\) -- compare with the onboarded-server count in Microsoft Defender'
        # The two properties the Word generator's narrative parser relies on (M365-AssessmentDoc.ps1):
        # its line items carry a ': EUR' amount, and it switches sections on the word "unassigned".
        $lines = @($t -split "`r?`n" | Where-Object { $_ -match 'SERVER LICENSES|onboarded-server count' })
        $lines.Count | Should -Be 2
        foreach ($l in $lines) { $l | Should -Not -Match ([regex]::Escape([string][char]0x20AC)) }
        @($lines | Where-Object { $_ -match 'SERVER LICENSES' })[0] | Should -Not -Match '(?i)unassigned'
    }

    It 'the server line lists an Enabled subscription with units only, like the pool beside it' {
        foreach ($s in @(
                (New-MockSubscribedSku -SkuPartNumber 'MDATP_Server' -Enabled 0 -Consumed 0)
                (New-MockSubscribedSku -SkuPartNumber 'MDATP_Server' -Enabled 0 -Warning 8 -Consumed 0 -CapabilityStatus 'Warning')
                (New-MockSubscribedSku -SkuPartNumber 'MDATP_Server' -Enabled 8 -Consumed 0 -CapabilityStatus 'Suspended')
                (New-MockSubscribedSku -SkuPartNumber 'MDATP_Server' -Enabled 8 -Consumed 0 -AppliesTo 'Company'))) {
            $skus = @($s, (New-MockSubscribedSku -SkuPartNumber 'SPB' -Enabled 47 -Consumed 44))
            $summary = Build-ExecutiveSummary -UserRows $script:psRows -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus
            $p = Export-OptimizationSummaryText -UserRows $script:psRows -SummaryRows $summary -OutputFolder $TestDrive -Timestamp "PERSRV3$($s.CapabilityStatus)$($s.PrepaidUnits.Enabled)" -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus
            $t = Get-Content $p -Raw
            $t | Should -Not -Match 'SERVER LICENSES' -Because "status $($s.CapabilityStatus), applies to $($s.AppliesTo), $($s.PrepaidUnits.Enabled) enabled seat(s)"
            $t | Should -Match 'Microsoft 365 Business Premium: 3/47 unassigned' -Because 'non-vacuity: the pool block still prints'
        }
    }

    It 'a tenant whose only idle seats are server licences prints no pool block, only the server line' {
        $skus = @( (New-MockSubscribedSku -SkuPartNumber 'MDATP_Server' -Enabled 8 -Consumed 0) )
        $summary = Build-ExecutiveSummary -UserRows $script:psRows -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus
        @($summary | Where-Object { $_.Tier -eq 'Pool' }).Count | Should -Be 0
        $p = Export-OptimizationSummaryText -UserRows $script:psRows -SummaryRows $summary -OutputFolder $TestDrive -Timestamp 'PERSRV2' -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus
        $t = Get-Content $p -Raw
        $t | Should -Not -Match 'TENANT POOL'
        $t | Should -Match 'Microsoft Defender for Endpoint Server: 8 license\(s\)'
    }
}

# ================================================================
# Teams Rooms Pro to Basic joins Estimated Optimization Potential (owner decision 2026-10-11)
# ================================================================
# The exec CSV printed a Teams Rooms saving on its own Tenant row that no reconciled figure counted: the headline,
# the reconciliation and every consumer that rebuilds the headline ignored it. It now joins the headline beside the
# unassigned-seat pool (both are tenant-level euros no user row books), and a TENANT RIGHT-SIZING TOTAL row carries
# it into the reconciliation: Tier 1 + Tier 2 + Other + Pool + Tenant right-sizing = Estimated Optimization Potential.
# Every expected figure below is derived HERE from the fixture, never from the code under test.

Describe 'Build-ExecutiveSummary -- Teams Rooms Pro to Basic joins Estimated Optimization Potential (2026-10-11)' {

    BeforeAll {
        # User rows: a Tier 1 row (420), a Tier 2 row (100) and a Compliance-Gap-primary row (60) that falls to OTHER
        # SAVINGS, so all four user-side terms of the reconciliation are non-zero.
        function script:New-RmRows {
            @(
                (New-MockUserRow -UPN 'dormant@contoso.com'   -AnnualCost 420 -Savings 420 -Category 'Dormant'          -Tags 'DORMANT')
                (New-MockUserRow -UPN 'rightsize@contoso.com' -AnnualCost 300 -Savings 100 -Category 'EXO Right-Sizing' -Tags 'EXO_RIGHTSIZE')
                (New-MockUserRow -UPN 'compgap@contoso.com'   -AnnualCost 200 -Savings 60  -Category 'Compliance Gap'   -Tags 'COMPLIANCE_GAP')
            )
        }
        # The Rooms subscriptions are fully assigned (Enabled = Consumed), so they add no unassigned-seat pool of their
        # own: the only pool is the 20 spare SPE_E3 seats, and the Rooms term is the only thing the SKUs add.
        function script:New-RmSkus {
            param([int]$Pro = 3, [int]$Basic = 0, [string]$ProPart = 'Microsoft_Teams_Rooms_Pro')
            $list = @(New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 100 -Consumed 80)
            if ($Pro -gt 0)   { $list += New-MockSubscribedSku -SkuPartNumber $ProPart -Enabled $Pro -Consumed $Pro }
            if ($Basic -gt 0) { $list += New-MockSubscribedSku -SkuPartNumber 'Microsoft_Teams_Rooms_Basic' -Enabled $Basic -Consumed $Basic }
            return , $list
        }
        function script:Get-RmRow {
            param($Rows, [string]$Tier, [string]$Category)
            @($Rows | Where-Object { $_.Tier -eq $Tier -and $_.Category -eq $Category }) | Select-Object -First 1
        }
        function script:Get-RmAmount {
            param($Rows, [string]$Tier, [string]$Category)
            $row = Get-RmRow -Rows $Rows -Tier $Tier -Category $Category
            if (-not $row) { throw "no $Tier row named '$Category'" }
            (ConvertTo-StableDecimal $row.'Annual Amount (EUR)')
        }

        $script:rmUser   = (ConvertTo-StableDecimal (420 + 100 + 60))
        $script:rmPool   = [math]::Round((ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'SPE_E3')) * 12 * 20, 2)
        $script:rmRooms  = (ConvertTo-StableDecimal (3 * 34.70 * 12))
        $script:rmWith   = Build-ExecutiveSummary -UserRows (New-RmRows) -SkuInventoryData (New-PaidInventory (New-RmSkus)) -SubscribedSkus (New-RmSkus)
        $script:rmWithout = Build-ExecutiveSummary -UserRows (New-RmRows) -SkuInventoryData (New-PaidInventory (New-RmSkus -Pro 0)) -SubscribedSkus (New-RmSkus -Pro 0)
    }

    It 'the headline is user rows + unassigned pool + the Rooms amount (CONTROL: without the Rooms SKUs it is the first two)' {
        $script:rmPool | Should -BeGreaterThan 0 -Because 'non-vacuity: the fixture really has a pool'
        $script:rmRooms | Should -Be (1249.2d) -Because 'non-vacuity: 3 Pro rooms at 34.70 a month, a year'
        Get-RmAmount $script:rmWith 'Overview' 'Estimated Optimization Potential' | Should -Be ($script:rmUser + $script:rmPool + $script:rmRooms)
        Get-RmAmount $script:rmWithout 'Overview' 'Estimated Optimization Potential' | Should -Be ($script:rmUser + $script:rmPool)
    }

    It 'reconciles: Tier 1 + Tier 2 + Other + Pool + Tenant right-sizing = the headline, and OTHER SAVINGS does not absorb the Rooms amount' {
        $tier1 = Get-RmAmount $script:rmWith 'Tier 1' 'TIER 1 SUBTOTAL'
        $tier2 = Get-RmAmount $script:rmWith 'Tier 2' 'TIER 2 SUBTOTAL'
        $other = Get-RmAmount $script:rmWith 'Other' 'OTHER SAVINGS (Tier-3-primary rows with secondary reclaim)'
        $pool  = Get-RmAmount $script:rmWith 'Pool' 'POOL WASTE TOTAL'
        $rooms = Get-RmAmount $script:rmWith 'Tenant' 'TENANT RIGHT-SIZING TOTAL'
        $tier1 | Should -Be 420
        $tier2 | Should -Be 100
        $other | Should -Be 60 -Because 'the Rooms amount is not a user row: OTHER SAVINGS stays totalSavings - (Tier 1 + Tier 2)'
        $pool  | Should -Be $script:rmPool
        $rooms | Should -Be $script:rmRooms
        ($tier1 + $tier2 + $other + $pool + $rooms) | Should -Be (Get-RmAmount $script:rmWith 'Overview' 'Estimated Optimization Potential')
    }

    It 'TENANT RIGHT-SIZING TOTAL is a Tenant row (never Pool) with an empty Users cell and its share of spend, directly after the descriptive row' {
        $total = Get-RmRow $script:rmWith 'Tenant' 'TENANT RIGHT-SIZING TOTAL'
        $total | Should -Not -BeNullOrEmpty
        $total.Tier | Should -BeExactly 'Tenant' -Because 'the heatmap parses Tier Pool rows as SKU pseudo-rows'
        $total.Users | Should -BeExactly ''
        $spend = Get-RmAmount $script:rmWith 'Overview' 'Total Annual M365 Spend'
        $total.'Pct of Spend' | Should -BeExactly "$([math]::Round($script:rmRooms / $spend * 100, 1))%"
        $names = @($script:rmWith | ForEach-Object { $_.Category })
        $lead = $names.IndexOf('Teams Rooms: 3 of 3 Pro can use free Basic (0/25 Basic slots used)')
        $lead | Should -BeGreaterThan -1
        $names[$lead + 1] | Should -BeExactly 'TENANT RIGHT-SIZING TOTAL'
    }

    It 'the spend denominator does not move: the Pro seats are consumed seats already inside Total Annual M365 Spend' {
        $with = Get-RmAmount $script:rmWith 'Overview' 'Total Annual M365 Spend'
        $without = Get-RmAmount $script:rmWithout 'Overview' 'Total Annual M365 Spend'
        $with | Should -Be $without
        $with | Should -Be ([math]::Round((ConvertTo-StableDecimal (420 + 300 + 200)) + $script:rmPool, 2)) -Because 'user licence costs + the pool, nothing for Rooms'
    }

    It 'the descriptive row keeps its lead and carries the same amount as the total' {
        $row = Get-RmRow $script:rmWith 'Tenant' 'Teams Rooms: 3 of 3 Pro can use free Basic (0/25 Basic slots used)'
        $row | Should -Not -BeNullOrEmpty
        $row.Users | Should -Be 3
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be $script:rmRooms
    }

    It 'a Pro spelling with no list price is named on the row and left out of the amount, headline and total alike' {
        (Get-SkuMonthlyPrice 'MTR_PREM') | Should -Be 0 -Because 'non-vacuity: Teams Rooms Premium has no price row'
        $skus = @(New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 100 -Consumed 80) +
                @(New-MockSubscribedSku -SkuPartNumber 'Microsoft_Teams_Rooms_Pro' -Enabled 3 -Consumed 3) +
                @(New-MockSubscribedSku -SkuPartNumber 'MTR_PREM' -Enabled 2 -Consumed 2)
        $sum = Build-ExecutiveSummary -UserRows (New-RmRows) -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus
        $lead = 'Teams Rooms: 5 of 5 Pro can use free Basic (0/25 Basic slots used) -- 2 room(s) on a retired Rooms licence with no list price are counted in the rooms but not in the amount'
        $row = Get-RmRow $sum 'Tenant' $lead
        $row | Should -Not -BeNullOrEmpty -Because 'the lead counts all five rooms and the suffix names the two with no price'
        $row.Users | Should -Be 5
        (ConvertTo-StableDecimal $row.'Annual Amount (EUR)') | Should -Be $script:rmRooms -Because 'only the three priced rooms are valued, at 34.70'
        Get-RmAmount $sum 'Tenant' 'TENANT RIGHT-SIZING TOTAL' | Should -Be $script:rmRooms
        Get-RmAmount $sum 'Overview' 'Estimated Optimization Potential' | Should -Be ($script:rmUser + $script:rmPool + $script:rmRooms)
        # CONTROL: the all-priced tenant's lead has no suffix.
        @($script:rmWith | Where-Object { $_.Category -like 'Teams Rooms:*' -and $_.Category -like '*retired Rooms licence*' }).Count | Should -Be 0
    }

    It 'a tenant whose Pro rooms are all unpriced prints the row count-only (blank amount) and books nothing' {
        $skus = @(New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 100 -Consumed 80) +
                @(New-MockSubscribedSku -SkuPartNumber 'MTR_PREM' -Enabled 2 -Consumed 2)
        $sum = Build-ExecutiveSummary -UserRows (New-RmRows) -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus
        $row = @($sum | Where-Object { $_.Category -like 'Teams Rooms:*' }) | Select-Object -First 1
        $row | Should -Not -BeNullOrEmpty -Because 'the rooms are still counted'
        $row.Users | Should -Be 2
        $row.'Annual Amount (EUR)' | Should -BeExactly '' -Because 'a printed zero would assert there is nothing here'
        Get-RmRow $sum 'Tenant' 'TENANT RIGHT-SIZING TOTAL' | Should -BeNullOrEmpty
        Get-RmAmount $sum 'Overview' 'Estimated Optimization Potential' | Should -Be ($script:rmUser + $script:rmPool)
    }

    It 'no Pro room, or no free Basic slot, prints neither Rooms row and adds nothing to the headline' {
        $noPro = Build-ExecutiveSummary -UserRows (New-RmRows) -SkuInventoryData (New-PaidInventory (New-RmSkus -Pro 0 -Basic 5)) -SubscribedSkus (New-RmSkus -Pro 0 -Basic 5)
        $full  = Build-ExecutiveSummary -UserRows (New-RmRows) -SkuInventoryData (New-PaidInventory (New-RmSkus -Pro 3 -Basic 25)) -SubscribedSkus (New-RmSkus -Pro 3 -Basic 25)
        foreach ($sum in @($noPro, $full)) {
            @($sum | Where-Object { $_.Category -like 'Teams Rooms:*' -or $_.Category -eq 'TENANT RIGHT-SIZING TOTAL' }).Count | Should -Be 0
            Get-RmAmount $sum 'Overview' 'Estimated Optimization Potential' | Should -Be ($script:rmUser + $script:rmPool)
        }
        # CONTROL: one free slot left puts the rooms back.
        $one = Build-ExecutiveSummary -UserRows (New-RmRows) -SkuInventoryData (New-PaidInventory (New-RmSkus -Pro 3 -Basic 24)) -SubscribedSkus (New-RmSkus -Pro 3 -Basic 24)
        Get-RmAmount $one 'Tenant' 'TENANT RIGHT-SIZING TOTAL' | Should -Be ((ConvertTo-StableDecimal (1 * 34.70d * 12)))
    }

    It 'no other Tenant row joins the reconciliation: the Tenant Teams Unbundling twin carries money and stays outside it' {
        $rows = @(New-RmRows) + @(New-MockUserRow -UPN 'tu@contoso.com' -AnnualCost 500 -Savings 150 -Category 'Teams Unbundling' -Tags 'TEAMS_UNBUNDLING')
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory (New-RmSkus)) -SubscribedSkus (New-RmSkus)
        $twin = Get-RmRow $sum 'Tenant' 'Inactive Teams Entitlement (Without Teams SKU)'
        (ConvertTo-StableDecimal $twin.'Annual Amount (EUR)') | Should -Be 150 -Because 'non-vacuity: a Tenant row that prints money must not be summed into the reconciliation'
        $tier1 = Get-RmAmount $sum 'Tier 1' 'TIER 1 SUBTOTAL'
        $tier2 = Get-RmAmount $sum 'Tier 2' 'TIER 2 SUBTOTAL'
        $other = Get-RmAmount $sum 'Other' 'OTHER SAVINGS (Tier-3-primary rows with secondary reclaim)'
        $pool  = Get-RmAmount $sum 'Pool' 'POOL WASTE TOTAL'
        $rooms = Get-RmAmount $sum 'Tenant' 'TENANT RIGHT-SIZING TOTAL'
        $tier2 | Should -Be 250 -Because 'the 150 booked under Teams Unbundling is in Tier 2 once'
        ($tier1 + $tier2 + $other + $pool + $rooms) | Should -Be (Get-RmAmount $sum 'Overview' 'Estimated Optimization Potential')
    }

    It 'the MDO notices still change nothing but themselves on a tenant with a Rooms amount (the total row stays in both)' {
        $with = Build-ExecutiveSummary -UserRows (New-RmRows) -SkuInventoryData (New-PaidInventory (New-RmSkus)) -SubscribedSkus (New-RmSkus) `
            -AtpPolicyLoaded $true -AtpSpoTeamsOdbEnabled $true -SpoAccessNoMdoCount 3 -MdoScopedSharedCount 2 -MdoUnassignedUnits 8
        $without = $script:rmWith
        $serialize = { param($r) @($r | ForEach-Object { "$($_.Tier)|$($_.Category)|$($_.Users)|$($_.'Annual Amount (EUR)')|$($_.'Pct of Spend')" }) }
        $withLines = & $serialize $with
        $withoutLines = & $serialize $without
        ($withoutLines -join "`n") | Should -BeLike '*Tenant|TENANT RIGHT-SIZING TOTAL|*' -Because 'non-vacuity: the Rooms total is in the baseline'
        $withNonNotice = @($withLines | Where-Object { $_ -notlike 'Tenant|MDO *NOTICE:*' })
        ($withNonNotice -join "`n") | Should -BeExactly ($withoutLines -join "`n")
        @($withLines | Where-Object { $_ -like 'Tenant|MDO *NOTICE:*' }).Count | Should -Be 2
    }

    Context 'Export-OptimizationSummaryText -- the TENANT RIGHT-SIZING block narrates the Rooms amount' {

    BeforeAll {
        # Euro text out of a .txt line, whatever the host culture: the last separator followed by two digits is the
        # decimal one, every other separator is a thousands separator.
        function script:ConvertFrom-RmTxtEuro {
            param([string]$Text)
            $m = [regex]::Match($Text, '^(?<int>[\d.,]*?)(?:[.,](?<dec>\d{2}))?$')
            if (-not $m.Success) { throw "not an amount: $Text" }
            $int = $m.Groups['int'].Value -replace '[.,]', ''
            $dec = if ($m.Groups['dec'].Success) { $m.Groups['dec'].Value } else { '00' }
            [decimal]::Parse("$int.$dec", [System.Globalization.CultureInfo]::InvariantCulture)
        }
        function script:Get-RmTxtAmount {
            param([string]$Content, [string]$Pattern)
            $m = [regex]::Match($Content, $Pattern)
            if (-not $m.Success) { throw "pattern not found in the .txt: $Pattern" }
            ConvertFrom-RmTxtEuro $m.Groups[1].Value
        }
        function script:New-RmTxtRows {
            @(
                (New-MockUserRow -UPN 'dormant@contoso.com'   -AnnualCost 420 -Savings 420 -Category 'Dormant'          -Tags 'DORMANT')
                (New-MockUserRow -UPN 'rightsize@contoso.com' -AnnualCost 300 -Savings 100 -Category 'EXO Right-Sizing' -Tags 'EXO_RIGHTSIZE')
                (New-MockUserRow -UPN 'compgap@contoso.com'   -AnnualCost 200 -Savings 60  -Category 'Compliance Gap'   -Tags 'COMPLIANCE_GAP')
            )
        }
        function script:New-RmTxtSkus {
            param([int]$Pro = 3, [int]$Basic = 0)
            $list = @(New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 100 -Consumed 80)
            if ($Pro -gt 0)   { $list += New-MockSubscribedSku -SkuPartNumber 'Microsoft_Teams_Rooms_Pro' -Enabled $Pro -Consumed $Pro }
            if ($Basic -gt 0) { $list += New-MockSubscribedSku -SkuPartNumber 'Microsoft_Teams_Rooms_Basic' -Enabled $Basic -Consumed $Basic }
            return , $list
        }
        function script:Get-RmTxt {
            param([int]$Pro = 3, [int]$Basic = 0, [string]$Stamp, [switch]$OmitSkus)
            $rows = New-RmTxtRows
            $skus = New-RmTxtSkus -Pro $Pro -Basic $Basic
            $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus
            $path = if ($OmitSkus) {
                Export-OptimizationSummaryText -UserRows $rows -SummaryRows $sum -OutputFolder $TestDrive -Timestamp $Stamp
            } else {
                Export-OptimizationSummaryText -UserRows $rows -SummaryRows $sum -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus -OutputFolder $TestDrive -Timestamp $Stamp
            }
            @{ Summary = $sum; Text = (Get-Content $path -Raw) }
        }
        $script:rmTxt = Get-RmTxt -Stamp 'RMTXT01'
    }

    It 'prints the block: header, the room line with the euro amount and the slots used, and the Included note' {
        $t = $script:rmTxt.Text
        $t | Should -Match '(?m)^  TENANT RIGHT-SIZING -- Teams Rooms:\r?$'
        $t | Should -Match '(?m)^    Teams Rooms Pro to Basic: 3 of 3 rooms -- .[\d.,]+/yr \(0/25 free Basic slots used\)\r?$'
        $t | Should -Match '(?m)^    Note: Teams Rooms Basic is free for up to 25 certified devices per tenant\. Included in Estimated Optimization Potential total\.\r?$'
    }

    It 'the .txt amount is the exec CSV total, to the cent' {
        $csv = Get-RmAmount $script:rmTxt.Summary 'Tenant' 'TENANT RIGHT-SIZING TOTAL'
        $txt = Get-RmTxtAmount $script:rmTxt.Text 'Teams Rooms Pro to Basic: \d+ of \d+ rooms -- \D([\d.,]+?)/yr'
        $txt | Should -Be $csv
        $txt | Should -Be (1249.2d)
    }

    It 'the visible .txt lines sum to the headline: Tier 1 + Tier 2 + Other + Pool + Rooms (the PR A invariant, with the fifth term)' {
        $t = $script:rmTxt.Text
        $headline = Get-RmTxtAmount $t 'Estimated Optimization Potential\s*:\s*\D([\d.,]+?)\s+\('
        $tier1 = Get-RmTxtAmount $t 'Tier 1 Subtotal\s*:\s*\D([\d.,]+?)/yr'
        $tier2 = Get-RmTxtAmount $t 'Tier 2 Subtotal\s*:\s*\D([\d.,]+?)/yr'
        $other = Get-RmTxtAmount $t 'Other savings[^:]*:\s*\D([\d.,]+?)/yr'
        $pool  = Get-RmTxtAmount $t 'Pool waste total\s*:\s*\D([\d.,]+?)/yr'
        $rooms = Get-RmTxtAmount $t 'Teams Rooms Pro to Basic: \d+ of \d+ rooms -- \D([\d.,]+?)/yr'
        $other | Should -Be 60 -Because 'non-vacuity: the fixture has an Other-savings line'
        $pool | Should -BeGreaterThan 0 -Because 'non-vacuity: the fixture has a pool line'
        ($tier1 + $tier2 + $other + $pool + $rooms) | Should -Be $headline
    }

    It 'the block follows the pool block and precedes the cost analysis, and its header carries none of the words the Word parser switches sections on' {
        $t = $script:rmTxt.Text
        $poolIdx  = $t.IndexOf('Pool waste total')
        $roomsIdx = $t.IndexOf('TENANT RIGHT-SIZING -- Teams Rooms:')
        $costIdx  = $t.IndexOf('COST ANALYSIS')
        $poolIdx | Should -BeGreaterThan -1
        $roomsIdx | Should -BeGreaterThan $poolIdx
        $costIdx | Should -BeGreaterThan $roomsIdx
        'TENANT RIGHT-SIZING -- Teams Rooms:' | Should -Not -Match 'TIER|UNASSIGNED|TENANT POOL|Cost by Department'
    }

    It 'renders no block without a Rooms amount: no Rooms SKUs, no free Basic slot, or an unpriced-only tenant (CONTROL: the block is there above)' {
        (Get-RmTxt -Pro 0 -Stamp 'RMTXT02').Text | Should -Not -Match 'TENANT RIGHT-SIZING'
        (Get-RmTxt -Pro 3 -Basic 25 -Stamp 'RMTXT03').Text | Should -Not -Match 'TENANT RIGHT-SIZING'
        $skus = @(New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 100 -Consumed 80) + @(New-MockSubscribedSku -SkuPartNumber 'MTR_PREM' -Enabled 2 -Consumed 2)
        $rows = New-RmTxtRows
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus
        $path = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $sum -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus -OutputFolder $TestDrive -Timestamp 'RMTXT04'
        (Get-Content $path -Raw) | Should -Not -Match 'TENANT RIGHT-SIZING'
    }

    It 'like the pool block, the Rooms block needs -SubscribedSkus: omitted, both blocks are absent while the headline (read from the CSV) still carries both terms' {
        $omit = Get-RmTxt -Stamp 'RMTXT05' -OmitSkus
        $omit.Text | Should -Not -Match 'TENANT RIGHT-SIZING'
        $omit.Text | Should -Not -Match 'TENANT POOL'
        $headline = Get-RmTxtAmount $omit.Text 'Estimated Optimization Potential\s*:\s*\D([\d.,]+?)\s+\('
        $headline | Should -Be (Get-RmAmount $omit.Summary 'Overview' 'Estimated Optimization Potential')
        $headline | Should -BeGreaterThan 580 -Because 'the headline still includes the pool and the Rooms term the omitted blocks would have narrated'
    }

    It 'a Pro spelling with no price is named in a second Note line, so "5 of 5 rooms" is not read as five valued rooms (CONTROL: the all-priced block above has no such line)' {
        $skus = @(New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 100 -Consumed 80) +
                @(New-MockSubscribedSku -SkuPartNumber 'Microsoft_Teams_Rooms_Pro' -Enabled 3 -Consumed 3) +
                @(New-MockSubscribedSku -SkuPartNumber 'MTR_PREM' -Enabled 2 -Consumed 2)
        $rows = New-RmTxtRows
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus
        $path = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $sum -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus -OutputFolder $TestDrive -Timestamp 'RMTXT06'
        $t = Get-Content $path -Raw
        $t | Should -Match '(?m)^    Teams Rooms Pro to Basic: 5 of 5 rooms -- .[\d.,]+/yr \(0/25 free Basic slots used\)\r?$'
        $t | Should -Match '(?m)^    Note: 2 room\(s\) on a retired Rooms licence with no list price are counted in the rooms but not in the amount\.\r?$'
        Get-RmTxtAmount $t 'Teams Rooms Pro to Basic: \d+ of \d+ rooms -- \D([\d.,]+?)/yr' | Should -Be (1249.2d) -Because 'only the three priced rooms are valued'
        $script:rmTxt.Text | Should -Not -Match 'retired Rooms licence'
    }
    }
}

# ================================================================
# Spend counted, not assessed (owner decision 2026-10-12)
# ================================================================
# Two kinds of real money were invisible in every total: the Dynamics 365 app licences (priced now, kept out of every per-user cost
# because the audit collects no Dynamics usage) and the tenant-level subscriptions (storage, capacity, one plan, shared Cloud PCs:
# bought, never assigned, so price x consumed read 0.00). Total Annual M365 Spend now carries both; the headline (Estimated
# Optimization Potential) carries neither, because neither is a saving.
Describe 'Build-ExecutiveSummary -- Total Annual M365 Spend counts the Dynamics 365 app licences and the tenant-level subscriptions (2026-10-12)' {

    BeforeAll {
        function script:New-SpRow {
            param([string]$UPN, [string]$Category = 'No Findings', [decimal]$AnnualCost = 0, [decimal]$Savings = 0, [string]$Tags = '',
                  [string]$Licenses = 'Microsoft 365 E3', $Unassessed = $null)
            $row = New-MockUserRow -UPN $UPN -Category $Category -AnnualCost $AnnualCost -Savings $Savings -Tags $Tags -Licenses $Licenses
            if ($null -ne $Unassessed) { $row | Add-Member -NotePropertyName 'Unassessed Licence Cost (EUR)' -NotePropertyValue ((ConvertTo-StableDecimal $Unassessed)) }
            $row
        }
        # Three savings rows (Tier 1 420, Tier 2 100, Other 60) and two accounts that hold a Dynamics 365 app licence beside Microsoft 365 E3.
        function script:New-SpRows {
            param([switch]$NoColumn)
            $dyn = if ($NoColumn) { $null } else { 1092.00 }
            @(
                (New-SpRow -UPN 'dormant@contoso.com'   -Category 'Dormant'          -AnnualCost 420 -Savings 420 -Tags 'DORMANT' -Unassessed $(if ($NoColumn) { $null } else { 0 }))
                (New-SpRow -UPN 'rightsize@contoso.com' -Category 'EXO Right-Sizing' -AnnualCost 300 -Savings 100 -Tags 'EXO_RIGHTSIZE' -Unassessed $(if ($NoColumn) { $null } else { 0 }))
                (New-SpRow -UPN 'compgap@contoso.com'   -Category 'Compliance Gap'   -AnnualCost 200 -Savings 60  -Tags 'COMPLIANCE_GAP' -Unassessed $(if ($NoColumn) { $null } else { 0 }))
                (New-SpRow -UPN 'dyn1@contoso.com' -AnnualCost 476.04 -Licenses 'SPE_E3; DYN365_ENTERPRISE_SALES' -Unassessed $dyn)
                (New-SpRow -UPN 'dyn2@contoso.com' -AnnualCost 476.04 -Licenses 'SPE_E3; DYN365_ENTERPRISE_SALES' -Unassessed $dyn)
            )
        }
        # Microsoft 365 E3 with 20 spare seats (the pool), 1,000 GB of extra file storage and 20 Dataverse database units (tenant-level,
        # priced), 5 Dataverse log units (tenant-level, NO price), and the Dynamics licence fully assigned (no pool of its own).
        function script:New-SpSkus {
            param([switch]$NoTenantLevel)
            $list = @(New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 100 -Consumed 80) +
                    @(New-MockSubscribedSku -SkuPartNumber 'DYN365_ENTERPRISE_SALES' -Enabled 2 -Consumed 2)
            if (-not $NoTenantLevel) {
                $list += New-MockSubscribedSku -SkuPartNumber 'SHAREPOINTSTORAGE' -Enabled 1000 -Consumed 0 -AppliesTo 'Company'
                $list += New-MockSubscribedSku -SkuPartNumber 'CDS_DB_CAPACITY' -Enabled 20 -Consumed 0 -AppliesTo 'Company'
                $list += New-MockSubscribedSku -SkuPartNumber 'CDS_LOG_CAPACITY' -Enabled 5 -Consumed 0 -AppliesTo 'Company'
            }
            return , $list
        }
        function script:Get-SpAmount {
            param($Rows, [string]$Tier, [string]$Category)
            $row = @($Rows | Where-Object { $_.Tier -eq $Tier -and $_.Category -eq $Category }) | Select-Object -First 1
            if (-not $row) { throw "no $Tier row named '$Category'" }
            (ConvertTo-StableDecimal $row.'Annual Amount (EUR)')
        }
        $script:spAssessable = (ConvertTo-StableDecimal (420 + 300 + 200 + 476.04 + 476.04))
        $script:spUnassessed = (ConvertTo-StableDecimal (2 * 1092.00))
        $script:spStorage    = [math]::Round((ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'SHAREPOINTSTORAGE')) * 12 * 1000, 2)
        $script:spDataverse  = [math]::Round((ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'CDS_DB_CAPACITY')) * 12 * 20, 2)
        $script:spTenant     = $script:spStorage + $script:spDataverse
        $script:spPool       = [math]::Round((ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'SPE_E3')) * 12 * 20, 2)
        $script:spUser       = (ConvertTo-StableDecimal (420 + 100 + 60))
        $script:spWith       = Build-ExecutiveSummary -UserRows (New-SpRows) -SkuInventoryData (New-PaidInventory (New-SpSkus)) -SubscribedSkus (New-SpSkus)
    }

    It 'the fixture amounts are what the price list says (non-vacuity for every figure below)' {
        $script:spStorage | Should -Be 2160.00 -Because '0.18 x 12 x 1000 GB'
        $script:spDataverse | Should -Be 8328.00 -Because '34.70 x 12 x 20'
        $script:spPool | Should -Be 9520.80d -Because '39.67 x 12 x 20 spare seats'
        (ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'DYN365_ENTERPRISE_SALES')) * 12 | Should -Be 1092.00
    }

    It 'Total Annual M365 Spend = the assessable cost + the Dynamics licences + the tenant-level subscriptions + the pool' {
        Get-SpAmount $script:spWith 'Overview' 'Total Annual M365 Spend' | Should -Be ($script:spAssessable + $script:spUnassessed + $script:spTenant + $script:spPool)
        Get-SpAmount $script:spWith 'Overview' 'Total Annual M365 Spend' | Should -Be 24064.88d
    }

    It 'CONTROL: each term moves the total by exactly its own amount (the column, the tenant-level SKUs, both, neither)' {
        $base = $script:spAssessable + $script:spPool
        $noTenant = Build-ExecutiveSummary -UserRows (New-SpRows) -SkuInventoryData (New-PaidInventory (New-SpSkus -NoTenantLevel)) -SubscribedSkus (New-SpSkus -NoTenantLevel)
        $noColumn = Build-ExecutiveSummary -UserRows (New-SpRows -NoColumn) -SkuInventoryData (New-PaidInventory (New-SpSkus)) -SubscribedSkus (New-SpSkus)
        $neither  = Build-ExecutiveSummary -UserRows (New-SpRows -NoColumn) -SkuInventoryData (New-PaidInventory (New-SpSkus -NoTenantLevel)) -SubscribedSkus (New-SpSkus -NoTenantLevel)
        Get-SpAmount $noTenant 'Overview' 'Total Annual M365 Spend' | Should -Be ($base + $script:spUnassessed)
        Get-SpAmount $noColumn 'Overview' 'Total Annual M365 Spend' | Should -Be ($base + $script:spTenant) -Because 'an older CSV without the column reads 0 for it'
        Get-SpAmount $neither 'Overview' 'Total Annual M365 Spend' | Should -Be $base -Because 'this is the figure the audit printed before the change'
    }

    It 'the headline does NOT move: nothing here is a saving (Estimated Optimization Potential is the user rows + the pool, with and without the two terms)' {
        $neither = Build-ExecutiveSummary -UserRows (New-SpRows -NoColumn) -SkuInventoryData (New-PaidInventory (New-SpSkus -NoTenantLevel)) -SubscribedSkus (New-SpSkus -NoTenantLevel)
        Get-SpAmount $script:spWith 'Overview' 'Estimated Optimization Potential' | Should -Be ($script:spUser + $script:spPool)
        Get-SpAmount $neither 'Overview' 'Estimated Optimization Potential' | Should -Be ($script:spUser + $script:spPool)
        # Only its percentage has the larger spend underneath it.
        $pctWith = ($script:spWith | Where-Object { $_.Category -eq 'Estimated Optimization Potential' }).'Pct of Spend'
        $pctWithout = ($neither | Where-Object { $_.Category -eq 'Estimated Optimization Potential' }).'Pct of Spend'
        $pctWith | Should -Be "$([math]::Round(($script:spUser + $script:spPool) / 24064.88 * 100, 1))%"
        $pctWithout | Should -Not -Be $pctWith
    }

    It 'emits the Spend rows in order: each priced tenant-level subscription (largest first), a count-only row for the unpriced one, the total, then the Dynamics row' {
        $spend = @($script:spWith | Where-Object { $_.Tier -eq 'Spend' })
        $spend.Count | Should -Be 5
        $spend[0].Category | Should -Be 'Tenant-level subscription: Dataverse Database Capacity'
        $spend[0].Users | Should -Be 20 -Because 'Users = the prepaid units'
        (ConvertTo-StableDecimal $spend[0].'Annual Amount (EUR)') | Should -Be 8328.00
        $spend[0].'Pct of Spend' | Should -Be "$([math]::Round(8328.00 / 24064.88 * 100, 1))%"
        $spend[1].Category | Should -Be 'Tenant-level subscription: Office 365 Extra File Storage'
        $spend[1].Users | Should -Be 1000
        (ConvertTo-StableDecimal $spend[1].'Annual Amount (EUR)') | Should -Be 2160.00
        $spend[2].Category | Should -Be 'Tenant-level subscription: Dataverse Log Capacity (no list price)'
        $spend[2].Users | Should -Be 5
        $spend[2].'Annual Amount (EUR)' | Should -Be '' -Because 'count-only: a printed zero would assert there is nothing here'
        $spend[3].Category | Should -Be 'TENANT-LEVEL SUBSCRIPTIONS TOTAL'
        (ConvertTo-StableDecimal $spend[3].'Annual Amount (EUR)') | Should -Be 10488.00
        $spend[3].Users | Should -Be ''
        $spend[4].Category | Should -Be 'Unassessed app licences (Dynamics 365): 2 account(s)'
        $spend[4].Users | Should -Be 2 -Because 'Users = the accounts whose column is above zero, not the five rows'
        (ConvertTo-StableDecimal $spend[4].'Annual Amount (EUR)') | Should -Be 2184.00
        $spend[4].'Pct of Spend' | Should -Be "$([math]::Round(2184.00 / 24064.88 * 100, 1))%"
    }

    It 'sits OUTSIDE the savings reconciliation: Tier 1 + Tier 2 + Other + Pool + Tenant right-sizing still equals the headline, with the Spend rows present' {
        $tier1 = Get-SpAmount $script:spWith 'Tier 1' 'TIER 1 SUBTOTAL'
        $tier2 = Get-SpAmount $script:spWith 'Tier 2' 'TIER 2 SUBTOTAL'
        $other = Get-SpAmount $script:spWith 'Other' 'OTHER SAVINGS (Tier-3-primary rows with secondary reclaim)'
        $pool  = Get-SpAmount $script:spWith 'Pool' 'POOL WASTE TOTAL'
        @($script:spWith | Where-Object { $_.Tier -eq 'Spend' }).Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the Spend rows are there'
        @($script:spWith | Where-Object { $_.Category -eq 'TENANT RIGHT-SIZING TOTAL' }).Count | Should -Be 0 -Because 'no Rooms term in this fixture'
        $tier1 | Should -Be 420
        $tier2 | Should -Be 100
        $other | Should -Be 60
        $pool | Should -Be $script:spPool
        ($tier1 + $tier2 + $other + $pool) | Should -Be (Get-SpAmount $script:spWith 'Overview' 'Estimated Optimization Potential')
        # No Spend amount leaks into a subtotal or the pool: both subtotals and the pool are what they are without the terms.
        $neither = Build-ExecutiveSummary -UserRows (New-SpRows -NoColumn) -SkuInventoryData (New-PaidInventory (New-SpSkus -NoTenantLevel)) -SubscribedSkus (New-SpSkus -NoTenantLevel)
        foreach ($c in @(@('Tier 1', 'TIER 1 SUBTOTAL'), @('Tier 2', 'TIER 2 SUBTOTAL'), @('Pool', 'POOL WASTE TOTAL'))) {
            Get-SpAmount $script:spWith $c[0] $c[1] | Should -Be (Get-SpAmount $neither $c[0] $c[1]) -Because $c[1]
        }
    }

    It 'the block appears only when one of the two terms is above zero: an older CSV on a tenant with no tenant-level subscription, or only an UNPRICED one, has no Spend row' {
        $none = Build-ExecutiveSummary -UserRows (New-SpRows -NoColumn) -SkuInventoryData (New-PaidInventory (New-SpSkus -NoTenantLevel)) -SubscribedSkus (New-SpSkus -NoTenantLevel)
        @($none | Where-Object { $_.Tier -eq 'Spend' }).Count | Should -Be 0
        $noTenantSkus = New-SpSkus -NoTenantLevel
        $unpricedOnly = Build-ExecutiveSummary -UserRows (New-SpRows -NoColumn) -SkuInventoryData @{} -SubscribedSkus (@($noTenantSkus) + @(New-MockSubscribedSku -SkuPartNumber 'CDS_LOG_CAPACITY' -Enabled 5 -Consumed 0 -AppliesTo 'Company'))
        @($unpricedOnly | Where-Object { $_.Tier -eq 'Spend' }).Count | Should -Be 0 -Because 'a count-only row alone is not a spend block'
        # CONTROL: the Dynamics term alone, and the tenant term alone, each produce their own rows and not the other's.
        $dynOnly = Build-ExecutiveSummary -UserRows (New-SpRows) -SkuInventoryData (New-PaidInventory (New-SpSkus -NoTenantLevel)) -SubscribedSkus (New-SpSkus -NoTenantLevel)
        @($dynOnly | Where-Object { $_.Tier -eq 'Spend' } | ForEach-Object { $_.Category }) | Should -Be @('Unassessed app licences (Dynamics 365): 2 account(s)')
        $tenantOnly = Build-ExecutiveSummary -UserRows (New-SpRows -NoColumn) -SkuInventoryData (New-PaidInventory (New-SpSkus)) -SubscribedSkus (New-SpSkus)
        @($tenantOnly | Where-Object { $_.Tier -eq 'Spend' -and $_.Category -like 'Unassessed*' }).Count | Should -Be 0
        @($tenantOnly | Where-Object { $_.Tier -eq 'Spend' -and $_.Category -eq 'TENANT-LEVEL SUBSCRIPTIONS TOTAL' }).Count | Should -Be 1
    }

    It 'a tenant-level subscription that is not Enabled, holds no units, or is free (WINDOWS_STORE, 0.00) is in no Spend row' {
        $skus = @(New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 100 -Consumed 100) +
                @(New-MockSubscribedSku -SkuPartNumber 'SHAREPOINTSTORAGE' -Enabled 1000 -Consumed 0 -AppliesTo 'Company' -CapabilityStatus 'Suspended') +
                @(New-MockSubscribedSku -SkuPartNumber 'CDS_DB_CAPACITY' -Enabled 0 -Consumed 0 -AppliesTo 'Company') +
                @(New-MockSubscribedSku -SkuPartNumber 'WINDOWS_STORE' -Enabled 10000 -Consumed 40 -AppliesTo 'Company')
        $r = Build-ExecutiveSummary -UserRows (New-SpRows -NoColumn) -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus
        @($r | Where-Object { $_.Tier -eq 'Spend' }).Count | Should -Be 0
        # CONTROL: the same subscription Enabled is counted.
        $on = Build-ExecutiveSummary -UserRows (New-SpRows -NoColumn) -SkuInventoryData @{} -SubscribedSkus @(New-MockSubscribedSku -SkuPartNumber 'SHAREPOINTSTORAGE' -Enabled 1000 -Consumed 0 -AppliesTo 'Company')
        Get-SpAmount $on 'Spend' 'TENANT-LEVEL SUBSCRIPTIONS TOTAL' | Should -Be 2160.00
    }

    It 'the pool: a priced Dynamics user licence with spare seats enters it like any paid licence; a tenant-level subscription never does, by the catalogue list or by the flag' {
        $skus = @(
            (New-MockSubscribedSku -SkuPartNumber 'DYN365_ENTERPRISE_SALES' -Enabled 5 -Consumed 2)
            (New-MockSubscribedSku -SkuPartNumber 'SHAREPOINTSTORAGE' -Enabled 1000 -Consumed 0 -AppliesTo 'Company')
            (New-MockSubscribedSku -SkuPartNumber 'Windows_365_S_2vCPU_4GB_64GB' -Enabled 10 -Consumed 0 -AppliesTo 'User')
            (New-MockSubscribedSku -SkuPartNumber 'POWER_BI_PRO' -Enabled 10 -Consumed 0 -AppliesTo 'User')
        )
        $r = Build-ExecutiveSummary -UserRows (New-SpRows -NoColumn) -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus
        $pool = @($r | Where-Object { $_.Tier -eq 'Pool' -and $_.Category -notmatch 'TOTAL' } | ForEach-Object { $_.Category })
        $pool | Should -Contain 'Dynamics 365 for Sales Enterprise Edition (3/5 unassigned)' -Because 'a priced Dynamics user licence is a paid user licence the tenant owns and nobody holds'
        $pool | Should -Contain 'Power BI Pro (10/10 unassigned)' -Because 'CONTROL: an ordinary user-level licence enters it'
        @($pool | Where-Object { $_ -like 'Office 365 Extra File Storage*' }).Count | Should -Be 0 -Because 'flagged Company'
        @($pool | Where-Object { $_ -like 'Windows 365 Shared Use*' }).Count | Should -Be 0 -Because 'the catalogue names it tenant-level even where Graph says User: it is counted once, in the tenant spend'
        Get-SpAmount $r 'Pool' 'POOL WASTE TOTAL' | Should -Be ([math]::Round((91.00 * 12 * 3) + (12.10 * 12 * 10), 2))
        # The same two subscriptions are in the tenant-level spend, not the pool.
        @($r | Where-Object { $_.Tier -eq 'Spend' -and $_.Category -like '*Windows 365 Shared Use*' }).Count | Should -Be 1
        # The Tier-1 'Unassigned Licenses' display rows follow the same rule.
        $unassigned = @($r | Where-Object { $_.Category -like 'Unassigned Licenses:*' } | ForEach-Object { $_.Category })
        $unassigned | Should -Contain 'Unassigned Licenses: Dynamics 365 for Sales Enterprise Edition (3/5)'
        @($unassigned | Where-Object { $_ -like '*Extra File Storage*' -or $_ -like '*Shared Use*' }).Count | Should -Be 0
    }

    It 'the text export keeps the same pool: a tenant-level subscription is not an UNASSIGNED LICENSES line and not a pool line (catalogue list or flag)' {
        $skus = @(
            (New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 100 -Consumed 100)
            (New-MockSubscribedSku -SkuPartNumber 'SHAREPOINTSTORAGE' -Enabled 1000 -Consumed 0 -AppliesTo 'Company')
            (New-MockSubscribedSku -SkuPartNumber 'Windows_365_S_2vCPU_4GB_64GB' -Enabled 10 -Consumed 0 -AppliesTo 'User')
            (New-MockSubscribedSku -SkuPartNumber 'POWER_BI_PRO' -Enabled 10 -Consumed 0 -AppliesTo 'User')
        )
        $rows = New-SpRows -NoColumn
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus
        $path = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $sum -SkuInventoryData (New-PaidInventory $skus) -SubscribedSkus $skus -OutputFolder $TestDrive -Timestamp 'TSPOOL01'
        $text = Get-Content -LiteralPath $path -Raw
        $text | Should -Match '(?m)^    Power BI Pro: 10/10 unassigned' -Because 'CONTROL: an ordinary user-level licence is a line'
        $text | Should -Not -Match '(?m)^    Office 365 Extra File Storage: \d+/\d+ unassigned'
        $text | Should -Not -Match '(?m)^    Windows 365 Shared Use[^:]*: \d+/\d+ unassigned'
    }
}

Describe 'Export-OptimizationSummaryText -- the SPEND COUNTED, NOT ASSESSED block narrates the Spend rows (2026-10-12)' {

    BeforeAll {
        function script:New-SpTxtRow {
            param([string]$UPN, [decimal]$AnnualCost = 476.04, [decimal]$Unassessed = 0, [string]$Licenses = 'SPE_E3')
            $row = New-MockUserRow -UPN $UPN -AnnualCost $AnnualCost -Licenses $Licenses
            $row | Add-Member -NotePropertyName 'Unassessed Licence Cost (EUR)' -NotePropertyValue $Unassessed
            $row
        }
        function script:Get-SpTxt {
            param([object[]]$Rows, [object[]]$Skus, [string]$Stamp, [string]$Culture = 'en-US')
            $orig = [System.Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo($Culture)
                $sum = Build-ExecutiveSummary -UserRows $Rows -SkuInventoryData (New-PaidInventory $Skus) -SubscribedSkus $Skus
                $path = Export-OptimizationSummaryText -UserRows $Rows -SummaryRows $sum -SkuInventoryData (New-PaidInventory $Skus) -SubscribedSkus $Skus -OutputFolder $TestDrive -Timestamp $Stamp
            } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $orig }
            [pscustomobject]@{ Summary = $sum; Lines = @(Get-Content -LiteralPath $path -Encoding UTF8) }
        }
        $script:spxRows = @(
            (New-SpTxtRow -UPN 'dyn1@contoso.com' -Unassessed 1092.00 -Licenses 'SPE_E3; DYN365_ENTERPRISE_SALES')
            (New-SpTxtRow -UPN 'dyn2@contoso.com' -Unassessed 1092.00 -Licenses 'SPE_E3; DYN365_ENTERPRISE_SALES')
            (New-SpTxtRow -UPN 'plain@contoso.com')
        )
        $script:spxSkus = @(
            (New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 3 -Consumed 3)
            (New-MockSubscribedSku -SkuPartNumber 'DYN365_ENTERPRISE_SALES' -Enabled 2 -Consumed 2)
            (New-MockSubscribedSku -SkuPartNumber 'SHAREPOINTSTORAGE' -Enabled 1000 -Consumed 0 -AppliesTo 'Company')
            (New-MockSubscribedSku -SkuPartNumber 'CDS_DB_CAPACITY' -Enabled 20 -Consumed 0 -AppliesTo 'Company')
        )
        $script:spxEuro = [string][char]0x20AC
    }

    It 'writes the block verbatim: the header, the subscriptions with their units and yearly amount, the total with its share, the Dynamics line and the Note' {
        $t = Get-SpTxt -Rows $script:spxRows -Skus $script:spxSkus -Stamp 'TSTXT01'
        $e = $script:spxEuro
        $total = 3 * 476.04 + 2184.00 + 10488.00
        $pct = [math]::Round(10488.00 / $total * 100, 1)
        $i = [array]::IndexOf($t.Lines, '  SPEND COUNTED, NOT ASSESSED:')
        $i | Should -BeGreaterThan -1
        $t.Lines[$i + 1] | Should -BeExactly '    Tenant-level subscriptions (bought for the tenant, never a per-user cost):'
        $t.Lines[$i + 2] | Should -BeExactly "      Dataverse Database Capacity: 20 unit(s) -- ${e}8,328.00/yr"
        $t.Lines[$i + 3] | Should -BeExactly "      Office 365 Extra File Storage: 1000 unit(s) -- ${e}2,160.00/yr"
        $t.Lines[$i + 4] | Should -BeExactly "      Tenant-level subscriptions total : ${e}10,488.00/yr  ($pct%)"
        $t.Lines[$i + 5] | Should -BeExactly "    Dynamics 365 user licences: 2 account(s) -- ${e}2,184.00/yr counted in spend; no assessment books them (no Dynamics usage is collected)"
        $t.Lines[$i + 6] | Should -BeExactly '    Note: these amounts are inside Total Annual M365 Spend and in no saving.'
        # The headline the .txt prints carries the amounts the block names.
        $totalText = ((ConvertTo-StableDecimal $total)).ToString('N2', [System.Globalization.CultureInfo]::GetCultureInfo('en-US'))
        @($t.Lines | Where-Object { $_ -match "^  Total Annual M365 Spend\s+: ${e}$([regex]::Escape($totalText))$" }).Count | Should -Be 1
    }

    It 'sits after the TENANT RIGHT-SIZING block when the tenant has one, after the pool otherwise, and before the next section; blank-line separated' {
        $skus = $script:spxSkus + @(New-MockSubscribedSku -SkuPartNumber 'Microsoft_Teams_Rooms_Pro' -Enabled 3 -Consumed 3) + @(New-MockSubscribedSku -SkuPartNumber 'POWER_BI_PRO' -Enabled 10 -Consumed 0)
        $t = Get-SpTxt -Rows $script:spxRows -Skus $skus -Stamp 'TSTXT02'
        $pool = [array]::IndexOf($t.Lines, '  TENANT POOL -- Unassigned License Waste:')
        $rooms = [array]::IndexOf($t.Lines, '  TENANT RIGHT-SIZING -- Teams Rooms:')
        $spend = [array]::IndexOf($t.Lines, '  SPEND COUNTED, NOT ASSESSED:')
        $cost = [array]::IndexOf($t.Lines, 'COST ANALYSIS (EUR):')
        ($pool -gt -1 -and $rooms -gt $pool -and $spend -gt $rooms -and $cost -gt $spend) | Should -BeTrue -Because "pool $pool, rooms $rooms, spend $spend, cost $cost"
        $t.Lines[$spend - 1] | Should -BeExactly '' -Because 'a blank line separates it from the block before'
        # Without the Rooms SKU and the pool it follows the Tier 2 lines directly.
        $plain = Get-SpTxt -Rows $script:spxRows -Skus $script:spxSkus -Stamp 'TSTXT03'
        $tier2 = ([array]::IndexOf($plain.Lines, '  TIER 2 -- Right-Sizing Opportunities:'))
        $tier2 | Should -BeGreaterThan -1
        [array]::IndexOf($plain.Lines, '  SPEND COUNTED, NOT ASSESSED:') | Should -BeGreaterThan $tier2
        [array]::IndexOf($plain.Lines, '  TENANT POOL -- Unassigned License Waste:') | Should -Be -1
    }

    It 'CONTROL: no block when neither term is above zero; the tenant-level lines alone, or the Dynamics line alone, when only one is' {
        $none = Get-SpTxt -Rows @((New-SpTxtRow -UPN 'plain@contoso.com')) -Skus @(New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 3 -Consumed 3) -Stamp 'TSTXT04'
        @($none.Lines | Where-Object { $_ -match 'SPEND COUNTED' }).Count | Should -Be 0
        $tenantOnly = Get-SpTxt -Rows @((New-SpTxtRow -UPN 'plain@contoso.com')) -Skus $script:spxSkus -Stamp 'TSTXT05'
        @($tenantOnly.Lines | Where-Object { $_ -match '^    Dynamics 365 user licences:' }).Count | Should -Be 0
        @($tenantOnly.Lines | Where-Object { $_ -match '^      Tenant-level subscriptions total' }).Count | Should -Be 1
        $dynOnly = Get-SpTxt -Rows $script:spxRows -Skus @(New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 3 -Consumed 3) -Stamp 'TSTXT06'
        @($dynOnly.Lines | Where-Object { $_ -match '^    Tenant-level subscriptions \(' }).Count | Should -Be 0
        @($dynOnly.Lines | Where-Object { $_ -match '^    Dynamics 365 user licences: 2 account' }).Count | Should -Be 1
    }

    It 'GATE PARITY: the block is present exactly when the exec CSV carries Spend rows, over the whole gate-state space' {
        $states = @(
            @{ Name = 'both';          Rows = $script:spxRows; Skus = $script:spxSkus }
            @{ Name = 'Dynamics only'; Rows = $script:spxRows; Skus = @($script:spxSkus[0], $script:spxSkus[1]) }
            @{ Name = 'tenant only';   Rows = @((New-SpTxtRow -UPN 'plain@contoso.com')); Skus = $script:spxSkus }
            @{ Name = 'neither';       Rows = @((New-SpTxtRow -UPN 'plain@contoso.com')); Skus = @($script:spxSkus[0]) }
            @{ Name = 'unpriced only'; Rows = @((New-SpTxtRow -UPN 'plain@contoso.com')); Skus = @($script:spxSkus[0], (New-MockSubscribedSku -SkuPartNumber 'CDS_LOG_CAPACITY' -Enabled 5 -Consumed 0 -AppliesTo 'Company')) }
        )
        $seenOn = 0; $seenOff = 0; $i = 0
        foreach ($st in $states) {
            $i++
            $t = Get-SpTxt -Rows $st.Rows -Skus $st.Skus -Stamp ("TSPAR{0:00}" -f $i)
            $csvHas = @($t.Summary | Where-Object { $_.Tier -eq 'Spend' }).Count -gt 0
            $txtHas = @($t.Lines | Where-Object { $_ -match '^  SPEND COUNTED, NOT ASSESSED:' }).Count -gt 0
            $txtHas | Should -Be $csvHas -Because "state '$($st.Name)'"
            if ($csvHas) { $seenOn++ } else { $seenOff++ }
        }
        $seenOn | Should -BeGreaterThan 0 -Because 'non-vacuity: some state emits'
        $seenOff | Should -BeGreaterThan 0 -Because 'non-vacuity: some state does not'
    }

    It 'a subscription name that carries a section word is hyphenated, so no reader of the .txt takes it for a section' {
        InModuleScope Helpers { $script:SkuData.MonthlyPrices['DYN365_MARKETING_CONTACT_ADDON'] = [decimal]1.00 }
        try {
            $skus = @((New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 3 -Consumed 3), (New-MockSubscribedSku -SkuPartNumber 'DYN365_MARKETING_CONTACT_ADDON' -Enabled 5 -Consumed 0 -AppliesTo 'Company'))
            $t = Get-SpTxt -Rows @((New-SpTxtRow -UPN 'plain@contoso.com')) -Skus $skus -Stamp 'TSTXT07'
        } finally {
            InModuleScope Helpers { [void]$script:SkuData.MonthlyPrices.Remove('DYN365_MARKETING_CONTACT_ADDON') }
        }
        @($t.Lines | Where-Object { $_ -match 'Addnl Contacts Tier-1: 5 unit\(s\) --' }).Count | Should -Be 1
        @($t.Lines | Where-Object { $_ -match 'Tier 1' -and $_ -match 'Addnl Contacts' }).Count | Should -Be 0
        # CONTROL: the exec CSV keeps the catalogue's own spelling -- no reader of that file switches on a word.
        @($t.Summary | Where-Object { $_.Tier -eq 'Spend' -and $_.Category -eq 'Tenant-level subscription: Dynamics 365 for Marketing Addnl Contacts Tier 1' }).Count | Should -Be 1
    }
}

Describe 'Legacy Dynamics 365 Marketing user licences -- the tenant row and its narrative twin (2026-10-12)' {

    BeforeAll {
        function script:New-LmRow {
            param([string]$UPN, [string]$Licenses)
            New-MockUserRow -UPN $UPN -AnnualCost 100 -Licenses $Licenses
        }
        function script:Get-LmLines {
            param([object[]]$Rows, [string]$Stamp)
            $sum = Build-ExecutiveSummary -UserRows $Rows -SkuInventoryData @{}
            $path = Export-OptimizationSummaryText -UserRows $Rows -SummaryRows $sum -OutputFolder $TestDrive -Timestamp $Stamp
            [pscustomobject]@{ Summary = $sum; Lines = @(Get-Content -LiteralPath $path -Encoding UTF8) }
        }
        # Both writers over a catalogue TEXT, run through the real Initialize-SkuData (the retirement month is read from the module-scope
        # catalogue); the shipped catalogue is put back at once, so no other It sees the one built here.
        $script:lmRoot = (Resolve-Path "$PSScriptRoot\..").Path
        function script:Get-LmLinesOverCatalogue {
            param([string]$CatalogueText, [string]$Stamp)
            $file = Join-Path $TestDrive "M365SkuData.$Stamp.json"
            [System.IO.File]::WriteAllText($file, $CatalogueText, [System.Text.UTF8Encoding]::new($false))
            try {
                $null = Initialize-SkuData -ScriptRoot $script:lmRoot -SkuDataPath $file -WarningAction SilentlyContinue 6> $null
                return (Get-LmLines -Rows $script:lmRows -Stamp $Stamp)
            } finally {
                $null = Initialize-SkuData -ScriptRoot $script:lmRoot -WarningAction SilentlyContinue 6> $null
            }
        }
        $script:lmRows = @(
            (New-LmRow -UPN 'm1@contoso.com' -Licenses 'SPB; D365_MARKETING_USER')
            (New-LmRow -UPN 'm2@contoso.com' -Licenses 'D365_MARKETING_USER; AAD_PREMIUM')
            (New-LmRow -UPN 'm3@contoso.com' -Licenses 'D365_MARKETING_USER_PLUS; SPE_E3')
            (New-LmRow -UPN 'plain@contoso.com' -Licenses 'SPE_E3')
        )
    }

    It 'the exec row is a count-only Tenant row in the EX-15 shape: the count in Users, the Amount empty, the sentence the expert ruled' {
        $r = Get-LmLines -Rows $script:lmRows -Stamp 'TSLM01'
        $row = @($r.Summary | Where-Object { $_.Category -like 'Legacy Dynamics 365 Marketing user licences:*' })
        $row.Count | Should -Be 1
        $row[0].Tier | Should -BeExactly 'Tenant'
        $row[0].Users | Should -Be 2 -Because 'two accounts hold the part number; a look-alike spelling (D365_MARKETING_USER_PLUS) is not it'
        $row[0].'Annual Amount (EUR)' | Should -Be ''
        $row[0].Category | Should -BeExactly 'Legacy Dynamics 365 Marketing user licences: 2 account(s) hold Dynamics 365 for Marketing USL (retired 09/2023), a licence Microsoft no longer renews since September 2025; user access is tenant-level under Customer Insights -- review at renewal'
    }

    It 'the narrative twin is a LICENSING COMPLIANCE line in the shape the parser keeps: no colon in the label, a digit right after the colon, no money' {
        $r = Get-LmLines -Rows $script:lmRows -Stamp 'TSLM02'
        $sectionAt = [array]::IndexOf(@($r.Lines | ForEach-Object { $_ -match '^LICENSING COMPLIANCE\s*\(' }), $true)
        $lineAt = [array]::IndexOf(@($r.Lines | ForEach-Object { $_ -match '^\s*Legacy Marketing licences\s*:' }), $true)
        $sectionAt | Should -BeGreaterThan -1
        $lineAt | Should -BeGreaterThan $sectionAt -Because 'it lives inside LICENSING COMPLIANCE, the one section that reaches the Word document'
        $r.Lines[$lineAt] | Should -BeExactly '  Legacy Marketing licences    : 2 account(s) hold Dynamics 365 for Marketing USL (retired 09/2023), a licence Microsoft no longer renews since September 2025 <- user access is tenant-level under Customer Insights -- review at renewal'
        $r.Lines[$lineAt] | Should -Match ':\s*\d+' -Because 'the AssessmentDoc COMPLIANCE parser keeps a line only when a digit follows the colon'
        $r.Lines[$lineAt] | Should -Not -Match (':\s*[^\s\d]*' + [string][char]0x20AC) -Because 'count-only: no money after a colon'
    }

    It 'books nothing: the row sits outside every reconciled figure (the same tenant without a holder has the same Tier, Pool and headline rows)' {
        $with = (Get-LmLines -Rows $script:lmRows -Stamp 'TSLM03').Summary
        $without = (Get-LmLines -Rows @($script:lmRows[3]) -Stamp 'TSLM04').Summary
        foreach ($c in @('TIER 1 SUBTOTAL', 'TIER 2 SUBTOTAL', 'Estimated Optimization Potential')) {
            (@($with | Where-Object { $_.Category -eq $c })[0].'Annual Amount (EUR)') | Should -Be (@($without | Where-Object { $_.Category -eq $c })[0].'Annual Amount (EUR)') -Because $c
        }
    }

    It 'CONTROL -- a catalogue without retiredSkus (an older one) leaves both texts exactly as they read before the key existed (2026-10-13)' {
        $text = [System.IO.File]::ReadAllText((Join-Path $script:lmRoot 'data\M365SkuData.json'))
        $stripped = [regex]::Replace($text, '(?s)\s*"retiredSkus":\s*\{.*?\},', '')
        $stripped | Should -Not -Match 'retiredSkus' -Because 'non-vacuity: the key was removed'
        $r = Get-LmLinesOverCatalogue -CatalogueText $stripped -Stamp 'TSLM05'
        $row = @($r.Summary | Where-Object { $_.Category -like 'Legacy Dynamics 365 Marketing user licences:*' })
        $row.Count | Should -Be 1 -Because 'the notice itself does not depend on the catalogue key'
        $row[0].Category | Should -BeExactly 'Legacy Dynamics 365 Marketing user licences: 2 account(s) hold Dynamics 365 for Marketing USL, a licence Microsoft no longer renews since September 2025; user access is tenant-level under Customer Insights -- review at renewal'
        $lineAt = [array]::IndexOf(@($r.Lines | ForEach-Object { $_ -match '^\s*Legacy Marketing licences\s*:' }), $true)
        $lineAt | Should -BeGreaterThan -1
        $r.Lines[$lineAt] | Should -BeExactly '  Legacy Marketing licences    : 2 account(s) hold Dynamics 365 for Marketing USL, a licence Microsoft no longer renews since September 2025 <- user access is tenant-level under Customer Insights -- review at renewal'
    }

    It 'the month is the catalogue''s, not the code''s: a catalogue that dates the licence differently moves both texts together, right after the part number' {
        $text = [System.IO.File]::ReadAllText((Join-Path $script:lmRoot 'data\M365SkuData.json'))
        $moved = $text.Replace('"D365_MARKETING_USER": "2023-09-01"', '"D365_MARKETING_USER": "2024-02-15"')
        $moved | Should -Not -BeExactly $text -Because 'non-vacuity: the date was changed'
        $r = Get-LmLinesOverCatalogue -CatalogueText $moved -Stamp 'TSLM06'
        $row = @($r.Summary | Where-Object { $_.Category -like 'Legacy Dynamics 365 Marketing user licences:*' })
        $row.Count | Should -Be 1
        $row[0].Category | Should -BeLike '*: 2 account(s) hold Dynamics 365 for Marketing USL (retired 02/2024), a licence Microsoft no longer renews since September 2025;*'
        $lineAt = [array]::IndexOf(@($r.Lines | ForEach-Object { $_ -match '^\s*Legacy Marketing licences\s*:' }), $true)
        $lineAt | Should -BeGreaterThan -1
        $r.Lines[$lineAt] | Should -BeLike '*: 2 account(s) hold Dynamics 365 for Marketing USL (retired 02/2024), a licence Microsoft no longer renews since September 2025 <- *'
    }
}

# ================================================================
# PR 3, Task 9 -- the Copilot watchlist wording END TO END (owner decision 2026-10-24, ledger I3-5; the pair plan Task 5 deferred)
# ================================================================
# Being on the Copilot watchlist never establishes ZERO Copilot use: the usage report may be unavailable, or the confirmed audit log may show Copilot activity. So no label of the population
# says "zero usage" or calls its holders enablement candidates, on any run, and the evidence distinctions live in the card's supporting text, in the owner's phrases. This pins it through
# the WHOLE chain, not through one function: the REAL Evaluate of scenario 100 on a seat the REAL stamper (Set-AuditLogContextFields) stamped, the REAL Build-UserRow, the REAL
# Build-ExecutiveSummary and Export-OptimizationSummaryText (fed the state Get-AuditLogCopilotSummaryState reads, the way the orchestrator feeds them) and the REAL parse loop lifted out of
# M365-AssessmentDoc.ps1 (anchor to anchor, the way tests/AssessmentDoc.Tests.ps1 lifts it; no HTML is present, so the counts and items come from the .txt alone). Four seats:
#   A  an idle Copilot holder the CONFIRMED audit log shows interacting (no verified prompt), the usage report downloaded    -> state Measured, WATCHLIST at Medium
#   B  the same holder on a run whose Copilot usage report never downloaded (no CopilotData token)                            -> state Measured, WATCHLIST at Review, Savings 0
#   C  a plain holder who works in M365, nothing confirmed, no audit key at all                                                -> state Unread, WATCHLIST at Medium
#   D  (control) an idle holder, nothing confirmed                                                                              -> state Unread, COPILOT_RECLAIM: the words the scan hunts DO appear
Describe 'The Copilot watchlist wording end to end -- scenario 100, Build-UserRow, both summary generators and the Word parser (PR 3, Task 9)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
        $script:wlRoot = (Resolve-Path "$PSScriptRoot\..").Path
        $script:wlSku = Initialize-SkuData -ScriptRoot $script:wlRoot -WarningAction SilentlyContinue
        $script:wlScenario = @(Import-Scenarios -Path (Join-Path $script:wlRoot 'scenarios') | Where-Object { $_._SourceFile -like '*100-CopilotAdoption.ps1' })
        if ($script:wlScenario.Count -ne 1) { throw "expected one scenario 100, found $($script:wlScenario.Count)" }
        $script:wlDocSource = [System.IO.File]::ReadAllText((Join-Path $script:wlRoot 'postprocess\M365-AssessmentDoc.ps1'))
        $script:wlUpn = 'wlseat@contoso.com'
        $script:wlDash = [string][char]0x2014   # the " -- " the parser puts between a count and its note ("$count -- $note")
        # The words that call a holder a non-user or an enablement candidate. The Reclaim population legitimately carries "zero" words (it IS zero Copilot and zero M365), so a scan runs over
        # the lines of the Copilot surfaces and must find them on Reclaim lines ONLY; seat D proves the scan sees them there.
        $script:wlBanned = '(?i)zero usage|zero Copilot|no Copilot use|no use in the report period|non-user|non-adopter|enablement candidate|candidate for enablement'

        function script:New-WlSeat {
            param([string[]]$Skus = @('SPE_E3', 'Microsoft_365_Copilot'), [bool]$Active)
            $ctx = [UserContext]::new()
            $ctx.UPN = $script:wlUpn; $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
            [decimal]$monthly = 0
            $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($sku in $Skus) {
                [void]$ctx.EffectiveSkuSet.Add($sku)
                foreach ($token in @(@($script:wlSku.SuiteIncludes[$sku]) | Where-Object { $_ })) { [void]$ctx.EffectiveSkuSet.Add($token) }
                $monthly += (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $sku))
            }
            $ctx.SkuList = [string[]]$Skus
            $ctx.AssignedSkus = ($Skus -join '; ')
            $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
            $ctx.LicenseFriendly = ($Skus -join '+')
            $ctx.UnknownSkus = [string[]]@(Get-LoaUnknownSkus -SkuList $Skus -SkuData $script:wlSku)
            $ctx.HasUnknownSku = $ctx.UnknownSkus.Count -gt 0
            $ctx.SignInDataLoaded = $true; $ctx.LastSignIn = '2025-03-01'; $ctx.DaysSinceSignIn = 10
            $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''; $ctx.ForwardingTarget = ''
            $ctx.MailboxType = 'UserMailbox'; $ctx.MailboxLocation = 'Cloud'; $ctx.MailboxSizeMB = 10
            $ctx.HasExchangeEntitlement = $true
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $script:wlUpn }
            $ctx.MissingDataSources = [string[]]@()
            $ctx.CopilotUsage = $null
            if ($Active) {
                $ctx.HasAnyActivity = $true; $ctx.EmailSend = 5; $ctx.EmailReceive = 7; $ctx.EmailRead = 4; $ctx.EmailTotal = 12; $ctx.TeamsChatMsg = 3
            }
            else {
                $ctx.HasAnyActivity = $false; $ctx.EmailSend = 0; $ctx.EmailReceive = 0; $ctx.EmailRead = 0; $ctx.EmailTotal = 0; $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            }
            return $ctx
        }

        # The tenant: -WithCopilotData is the usage report's token (absent = the report never downloaded); -AuditEntry puts a stamped audit collection on it (every family loaded, complete and
        # observed over 90 days, the coverage stated) and -Confirmed says which families are confirmed. Without -AuditEntry there is no audit key at all (a tenant as before the collector).
        function script:New-WlTenant {
            param([bool]$WithCopilotData, $AuditEntry = $null, [string[]]$Confirmed = @())
            $available = @('SignInData', 'ActivityData', 'ActivationsData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            if ($WithCopilotData) { $available += 'CopilotData' }
            $tenant = @{
                AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:wlSku; AvailableData = [string[]]$available; ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true
                BusinessFamilyProvisioned = 0; UserDisabledPlansMap = @{}; Lookups = @{ Activations = @{} }
            }
            if ($null -ne $AuditEntry) {
                $family = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90; RecordCount = 1 }
                $tenant.AuditLogLoaded = $true
                $tenant.AuditLogComplete = $true
                $tenant.AuditLogWindowDays = 90
                $tenant.AuditLogDaysRead = 90
                $tenant.AuditLogProfile = @{ $script:wlUpn = $AuditEntry }
                $tenant.AuditLogFamilies = @{ powerapps = $family; flow = $family; copilot = $family }
                $tenant.AuditLogIngestionEnabled = $true
                $tenant.AuditLogCoverageConfirmed = $true
                $tenant.AuditLogConfirmedFamilies = [string[]]$Confirmed
            }
            return $tenant
        }

        # The parse loop of M365-AssessmentDoc.ps1, lifted from its first helper function to the heatmap-override comment and run under StrictMode exactly as the script runs it.
        function script:Invoke-WlParse {
            param([string[]]$TxtLines)
            $startIdx = $script:wlDocSource.IndexOf('function Get-LineValue([string]$line) {')
            $endIdx = $script:wlDocSource.IndexOf('Override financial data from HTML heatmap')
            if ($startIdx -lt 0 -or $endIdx -lt 0 -or $endIdx -le $startIdx) {
                throw 'Could not locate the .txt parse loop anchors in M365-AssessmentDoc.ps1 -- source shape changed, update this harness'
            }
            $blockText = $script:wlDocSource.Substring($startIdx, $endIdx - $startIdx)
            $lines = @($TxtLines)
            $CustomerName = 'Contoso'
            $sb = [scriptblock]::Create("Set-StrictMode -Version Latest`n" + $blockText + "`n`$result")
            & $sb
        }

        # One holder through the whole chain. The audit state the generators get is the one the orchestrator reads (Get-AuditLogCopilotSummaryState over the tenant).
        function script:New-WlRun {
            param([string]$Stamp, $Seat, [hashtable]$Tenant)
            Set-AuditLogContextFields -Ctx $Seat -Upn $script:wlUpn -Tenant $Tenant
            $recs = @(Invoke-Scenarios -Scenarios $script:wlScenario -Context $Seat -TenantContext $Tenant)
            $row = Build-UserRow -Context $Seat -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData @{}
            $state = Get-AuditLogCopilotSummaryState -Tenant $Tenant
            $auditArgs = @{ CopilotAuditState = $state.State; CopilotAuditReason = $state.Reason; CopilotAuditWindow = $state.Window }
            $originalCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
                $summary = Build-ExecutiveSummary -UserRows @($row) -SkuInventoryData @{} @auditArgs
                $path = Export-OptimizationSummaryText -UserRows @($row) -SummaryRows $summary -OutputFolder $TestDrive -Timestamp $Stamp @auditArgs
            }
            finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $originalCulture }
            $lines = @(Get-Content -LiteralPath $path -Encoding UTF8)
            [PSCustomObject]@{ Recs = $recs; Row = $row; State = $state; Summary = $summary; Lines = $lines; Parsed = (Invoke-WlParse -TxtLines $lines) }
        }

        # What the Watchlist population is called on every surface, as one text: the two exec rows, the .txt lines and the Word items that name it.
        function script:Get-WlSignature {
            param($Run)
            $parts = [System.Collections.Generic.List[string]]::new()
            foreach ($rowOfSummary in @($Run.Summary | Where-Object { $_.Category -like 'Copilot At Risk*' -or ($_.Tier -eq 'Copilot' -and $_.Category -like 'Watchlist*') })) { $parts.Add("exec|$($rowOfSummary.Tier)|$($rowOfSummary.Category)|$($rowOfSummary.Users)") }
            foreach ($line in @($Run.Lines | Where-Object { $_ -match '(?i)copilot at risk|watchlist' })) { $parts.Add("txt|$line") }
            foreach ($item in @($Run.Parsed.copilot.items | Where-Object { $_[0] -match '(?i)watchlist' })) { $parts.Add("word|$($item[0])|$($item[1])") }
            return ($parts -join "`n")
        }

        $interaction = @{ CopilotInteractions = 8; CopilotDaysActive = 3; CopilotDaysVerified = $true; CopilotHosts = 'Teams 8'; CopilotGroundedInteractions = 0; CopilotPrompts = ''; CopilotPromptsVerified = $false }
        $script:wlRuns = @{}
        $script:wlRuns['A'] = New-WlRun -Stamp 'WLE2EA' -Seat (New-WlSeat -Active $false) -Tenant (New-WlTenant -WithCopilotData $true -AuditEntry $interaction -Confirmed @('copilot'))
        $script:wlRuns['B'] = New-WlRun -Stamp 'WLE2EB' -Seat (New-WlSeat -Active $false) -Tenant (New-WlTenant -WithCopilotData $false -AuditEntry $interaction -Confirmed @('copilot'))
        $script:wlRuns['C'] = New-WlRun -Stamp 'WLE2EC' -Seat (New-WlSeat -Active $true) -Tenant (New-WlTenant -WithCopilotData $true)
        $script:wlRuns['D'] = New-WlRun -Stamp 'WLE2ED' -Seat (New-WlSeat -Active $false) -Tenant (New-WlTenant -WithCopilotData $true)
    }

    It 'the harness runs the real chain: each seat wrote ONE card, the audit state is the one the orchestrator reads, and the rows, lines and items exist (non-vacuity of everything below)' {
        foreach ($case in @(
                @{ Key = 'A'; Tag = 'COPILOT_WATCHLIST'; State = 'Measured' }
                @{ Key = 'B'; Tag = 'COPILOT_WATCHLIST'; State = 'Measured' }
                @{ Key = 'C'; Tag = 'COPILOT_WATCHLIST'; State = 'Unread' }
                @{ Key = 'D'; Tag = 'COPILOT_RECLAIM'; State = 'Unread' })) {
            $run = $script:wlRuns[$case.Key]
            @($run.Recs).Count | Should -Be 1 -Because "seat $($case.Key) wrote exactly one card through the real Evaluate"
            $run.Recs[0].Tag | Should -BeExactly $case.Tag -Because "seat $($case.Key)"
            $run.State.State | Should -BeExactly $case.State -Because "seat $($case.Key): the state the orchestrator would read"
            $run.Row.'All Tags' | Should -BeExactly $case.Tag -Because "seat $($case.Key): the row Build-UserRow wrote"
            @($run.Summary).Count | Should -BeGreaterThan 20 -Because "seat $($case.Key): the executive summary rows exist"
            @($run.Lines).Count | Should -BeGreaterThan 20 -Because "seat $($case.Key): the .txt lines exist"
            $run.Parsed.copilot.totalHolders | Should -Be 1 -Because "seat $($case.Key): the lifted parser read the pipeline block"
        }
    }

    It 'seat <Name>: the card is COPILOT_WATCHLIST at <Confidence> and Savings 0, and carries the owner''s phrases for its arm -- no "zero" anywhere in it' -ForEach @(
        @{ Name = 'A'; Confidence = 'Medium'; Must = @('assigned, and the user is active in M365 workloads. No Copilot activity recorded in the usage report. The audit log shows 8 Copilot interactions observed in the last 90 days. None of the Copilot interactions is a verified prompt. Candidate for enablement/training before reclaiming.'); MustNot = @('could not be measured') }
        @{ Name = 'B'; Confidence = 'Review'; Must = @('assigned; user is active in M365 workloads. The audit log shows 8 Copilot interactions observed in the last 90 days. None of the Copilot interactions is a verified prompt. Copilot usage could not be measured from the usage report (the Copilot usage report was unavailable) -- verify actual usage before treating this as a training candidate.'); MustNot = @('No Copilot activity recorded') }
        @{ Name = 'C'; Confidence = 'Medium'; Must = @('No Copilot activity recorded in the usage report. Candidate for enablement/training before reclaiming.'); MustNot = @('could not be measured', 'audit log') }
    ) {
        $card = $script:wlRuns[$Name].Recs[0]
        $card.Tag | Should -BeExactly 'COPILOT_WATCHLIST'
        $card.Category | Should -BeExactly 'Copilot At Risk'
        $card.Savings | Should -Be 0
        $card.Tier | Should -Be 2
        $card.Confidence | Should -BeExactly $Confidence
        foreach ($phrase in $Must) { $card.Text | Should -BeLike "*$phrase*" -Because "seat ${Name}: the owner's phrase for its arm" }
        foreach ($phrase in $MustNot) { $card.Text | Should -Not -BeLike "*$phrase*" -Because "seat ${Name}: that phrase belongs to the other arm" }
        $card.Text | Should -Not -Match '(?i)\bzero\b' -Because "seat ${Name}: being on the watchlist establishes no zero use"
        (ConvertTo-StableDecimal $script:wlRuns[$Name].Row.'Estimated Annual Savings (EUR)') | Should -Be 0 -Because "seat ${Name}: the row books nothing"
    }

    It 'seat <Name>: the executive summary calls the population "Copilot adoption to review" on both rows that name it, and only the Reclaim rows carry the zero-usage words (state <State>)' -ForEach @(
        @{ Name = 'A'; State = 'Measured' }
        @{ Name = 'B'; State = 'Measured' }
        @{ Name = 'C'; State = 'Unread' }
    ) {
        $run = $script:wlRuns[$Name]
        # Tier 2 since 2026-11-09: the watchlist card books 0 at Tier 2, so its row sits in the Tier 2 section as a count row.
        $tier1 = @($run.Summary | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Copilot At Risk*' })
        $tier1.Count | Should -Be 1
        $tier1[0].Category | Should -BeExactly 'Copilot At Risk (Copilot adoption to review)'
        $tier1[0].Users | Should -Be 1
        $watch = @($run.Summary | Where-Object { $_.Tier -eq 'Copilot' -and $_.Category -like 'Watchlist*' })
        $watch.Count | Should -Be 1
        $watch[0].Category | Should -BeExactly 'Watchlist (Copilot adoption to review)'
        $watch[0].Users | Should -Be 1
        $copilotRows = @($run.Summary | Where-Object { $_.Category -match '(?i)copilot|watchlist' })
        $flagged = @($copilotRows | Where-Object { $_.Category -match $script:wlBanned })
        $flagged.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the scan sees the words -- the Reclaim rows carry them'
        @($flagged | Where-Object { $_.Category -notmatch 'Reclaim' }).Count | Should -Be 0 -Because "seat ${Name}: no row but a Reclaim row calls a Copilot holder a non-user or an enablement candidate"
        $stateRows = @($run.Summary | Where-Object { $_.Category -like 'Copilot audit log:*' })
        if ($State -eq 'Measured') {
            $stateRows.Count | Should -Be 1
            $stateRows[0].Category | Should -BeExactly 'Copilot audit log: measured in the last 90 days'
        }
        else { $stateRows.Count | Should -Be 0 -Because 'the Unread state writes no audit row' }
    }

    It 'seat <Name>: the .txt calls the population "Copilot adoption to review" on all four lines that name it, and only Reclaim lines carry the zero-usage words (state <State>)' -ForEach @(
        @{ Name = 'A'; State = 'Measured' }
        @{ Name = 'B'; State = 'Measured' }
        @{ Name = 'C'; State = 'Unread' }
    ) {
        $run = $script:wlRuns[$Name]
        $atRisk = @($run.Lines | Where-Object { $_ -match '^\s+Copilot at risk ' })
        $atRisk.Count | Should -Be 2 -Because 'one line in the TIER 2 list and one in the Identified waste list'
        # Both are count-only since 2026-11-09 (the card books 0; co-fired money is the residual line's): the TIER list
        # line through the shared row builder, the Identified-waste line in its own words, neither with the retired
        # "[advisory -- not in subtotal]" tail.
        $atRisk[0] | Should -BeExactly "    Copilot at risk (Copilot adoption to review) : 1 accounts (review -- booked savings, if any, are on this tier's 'Savings from other findings' line)"
        $atRisk[1] | Should -BeExactly "    Copilot at risk (Copilot adoption to review) : 1 users (review -- booked savings, if any, are on the Tier 2 'Savings from other findings' line)"
        @($run.Lines | Where-Object { $_ -ceq '  +-- WATCHLIST (at risk)         : 1 <- Copilot adoption to review' }).Count | Should -Be 1
        @($run.Lines | Where-Object { $_ -ceq '  Watchlist (at risk)             : 1 users  (Copilot adoption to review)' }).Count | Should -Be 1
        # ... plus the assessment-category count line "  Copilot At Risk: 1" (the category keeps its name; that line is a count, not a label of the population)
        @($run.Lines | Where-Object { $_ -ceq '  Copilot At Risk: 1' }).Count | Should -Be 1
        $watchLines = @($run.Lines | Where-Object { $_ -match '(?i)copilot at risk|watchlist' })
        $watchLines.Count | Should -Be 5 -Because 'the two cost-list lines, the pipeline tree line, the trailing summary line and the category count line'
        foreach ($line in $watchLines) { $line | Should -Not -Match $script:wlBanned -Because "seat ${Name}: $line" }
        $copilotLines = @($run.Lines | Where-Object { $_ -match '(?i)copilot|watchlist|reclaim' })
        $flagged = @($copilotLines | Where-Object { $_ -match $script:wlBanned })
        $flagged.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the scan sees the words -- the Reclaim lines carry them'
        @($flagged | Where-Object { $_ -notmatch '(?i)reclaim' }).Count | Should -Be 0 -Because "seat ${Name}: no line but a Reclaim line calls a Copilot holder a non-user or an enablement candidate"
        @($run.Lines | Where-Object { $_ -match '^  \+-- Audit log ' }).Count | Should -Be $(if ($State -eq 'Measured') { 1 } else { 0 }) -Because 'the audit state line exists exactly outside the Unread state'
    }

    It 'seat <Name>: the Word report''s parsed Copilot items call the population "Copilot adoption to review" and only the Reclaim items carry the zero-usage words (state <State>)' -ForEach @(
        @{ Name = 'A'; State = 'Measured' }
        @{ Name = 'B'; State = 'Measured' }
        @{ Name = 'C'; State = 'Unread' }
    ) {
        $parsed = $script:wlRuns[$Name].Parsed
        $parsed.copilot.totalHolders | Should -Be 1
        $parsed.copilot.watchlistCount | Should -Be 1
        $parsed.copilot.activeCount | Should -Be 0
        $parsed.copilot.reclaimCount | Should -Be 0
        $items = @($parsed.copilot.items)
        $watchItems = @($items | Where-Object { $_[0] -match '(?i)watchlist' })
        $watchItems.Count | Should -Be 2 -Because 'the tree line and the trailing summary line, each once'
        $watchItems[0][0] | Should -BeExactly 'WATCHLIST (at risk)'
        $watchItems[0][1] | Should -BeExactly "1 $($script:wlDash) Copilot adoption to review"
        $watchItems[1][0] | Should -BeExactly 'Watchlist (at risk)'
        $watchItems[1][1] | Should -BeExactly '1 users  (Copilot adoption to review)'
        $flagged = @($items | Where-Object { "$($_[0]) $($_[1])" -match $script:wlBanned })
        $flagged.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the scan sees the words -- the RECLAIM item carries them'
        @($flagged | Where-Object { $_[0] -notmatch '(?i)reclaim' }).Count | Should -Be 0 -Because "seat ${Name}: no item but a Reclaim item calls a Copilot holder a non-user or an enablement candidate"
        $stateItems = @($items | Where-Object { $_[0] -ceq 'Audit log' })
        if ($State -eq 'Measured') {
            $stateItems.Count | Should -Be 1
            $stateItems[0][1] | Should -BeExactly 'measured in the last 90 days'
        }
        else { $stateItems.Count | Should -Be 0 -Because 'the Unread state writes no audit item' }
    }

    It 'the watchlist is named the same on every surface whatever the usage report and the audit state say: seats A, B and C give one signature (rows, lines and items), so the label never follows the evidence' {
        $signature = Get-WlSignature -Run $script:wlRuns['A']
        $signature | Should -Not -BeNullOrEmpty
        @($signature -split "`n").Count | Should -Be 9 -Because 'non-vacuity: two exec rows, five .txt lines (the four labelled ones and the category count line) and two Word items were collected'
        (Get-WlSignature -Run $script:wlRuns['B']) | Should -BeExactly $signature -Because 'a usage report that never downloaded changes the card, not the name of the population'
        (Get-WlSignature -Run $script:wlRuns['C']) | Should -BeExactly $signature -Because 'an Unread audit state and no audit key at all change the card, not the name of the population'
    }

    It 'CONTROL (seat D, an idle holder nothing confirmed): the Reclaim population keeps labels that say it has no use, within the report period since audit finding 31' {
        $run = $script:wlRuns['D']
        $run.Recs[0].Tag | Should -BeExactly 'COPILOT_RECLAIM'
        $run.Recs[0].Savings | Should -BeGreaterThan 0
        @($run.Summary | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -ceq 'Copilot Reclaim (no use in the report period)' }).Count | Should -Be 1 -Because '100''s reclaim card is Tier 2, so its row sits in the Tier 2 section since 2026-11-09'
        @($run.Summary | Where-Object { $_.Tier -eq 'Copilot' -and $_.Category -ceq 'Reclaim (no use in the report period)' }).Count | Should -Be 1
        @($run.Lines | Where-Object { $_ -match '^\s+Copilot reclaim \(no use in the report period\) ' }).Count | Should -Be 2
        @($run.Lines | Where-Object { $_ -match 'RECLAIM \(no recent use\)\s+: 1 <- no Copilot use and no workload activity in the report period' }).Count | Should -Be 1
        $reclaimItem = @($run.Parsed.copilot.items | Where-Object { $_[0] -ceq 'RECLAIM (no recent use)' })
        $reclaimItem.Count | Should -Be 1
        $reclaimItem[0][1] | Should -Match $script:wlBanned -Because 'non-vacuity of every scan above: this is a surface that DOES carry the words'
        # ... and the watchlist rows of a run with no watchlist holder are the neutral ones with a count of 0, not the old labels
        @($run.Summary | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -ceq 'Copilot At Risk (Copilot adoption to review)' }).Count | Should -Be 1
        @($run.Summary | Where-Object { $_.Category -like '*zero usage, active in M365*' -or $_.Category -like 'Watchlist (zero Copilot*' }).Count | Should -Be 0
    }
}

# ================================================================
# Lane B (B2, 2026-11-03): the Intune app-protection leg reaches the headline as booked. 255 (Microsoft 365 E3 to Office 365 E1) and 260 (Business Premium to Business
# Standard) run for real, their cards go through Build-UserRow, and the rows through Build-ExecutiveSummary: a PRESENT card books its NET (Intune Plan 1 deducted once), a card
# the evidence withholds (UNKNOWN) or whose saving the deduction consumes books 0 and is still counted as a user of its category, and the tiers still add up to the headline.
# ================================================================
Describe 'Build-ExecutiveSummary -- the Intune app-protection leg: the netted figure is counted, a withheld card counts as 0, and Tier 1 + Tier 2 + Other still equal the headline (Lane B, B2)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
        $script:lbsScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")

        function script:New-LbsEvidence {
            param([Parameter(Mandatory)][string]$Shape, [string]$Upn)
            $ci = [StringComparer]::OrdinalIgnoreCase
            $ev = @{
                Family = 'IntuneAppProtection'; Loaded = $true; Complete = $true; FailureReason = ''; UnreadSources = [string[]]@()
                PolicyCount = 1; TypeCounts = @{}; UnsupportedTypes = [string[]]@(); ScopeComplete = $true
                AllUsersPolicyExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
                CoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
                PossiblyCoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
                RegistrationsRead = $true
            }
            switch ($Shape) {
                'Absent'       { $ev.PolicyCount = 0 }
                'Covered'      { [void]$ev.CoveredUpns.Add($Upn.ToLowerInvariant()) }
                'UnknownScope' { $ev.Complete = $false; $ev.FailureReason = 'MissingScope'; $ev.PolicyCount = 0; $ev.ScopeComplete = $false }
                default { throw "unknown evidence shape $Shape" }
            }
            return $ev
        }
        function script:New-LbsContext {
            param([string]$Upn, [string]$Sku)
            $ctx = [UserContext]::new()
            $ctx.UPN = $Upn; $ctx.DisplayName = 'Test User'; $ctx.Department = 'IT'; $ctx.UserType = 'Member'
            $ctx.IsAccountEnabled = $true; $ctx.IsLicensed = $true
            $ctx.AssignedSkus = $Sku; $ctx.LicenseFriendly = (Resolve-SkuFriendlyName $Sku); $ctx.SkuList = @($Sku)
            $ctx.MonthlyCost = (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $Sku)); $ctx.AnnualCost = [math]::Round($ctx.MonthlyCost * 12, 2)
            foreach ($field in 'LicenseAssignmentPath', 'LicenseGroups', 'LicenseErrors', 'AdminRoles', 'AdminPrivilegeLevel', 'PimEligibleRoles', 'PimActiveRoles', 'RiskPolicies', 'MdoPolicyCoverage', 'ActivatedPlatforms',
                'ActivatedProducts', 'EmailClientsStr', 'TeamsPlatStr', 'ArchiveStatus', 'MissingDataSourcesStr', 'CopilotActiveApps', 'CpcStatus', 'MailboxType', 'OverlappingSkus') { $ctx.$field = '' }
            $ctx.DesktopApps = @(); $ctx.WebApps = @(); $ctx.MobileApps = @(); $ctx.HasUnknownSku = $false; $ctx.AutoExpandingArchive = $false
            $ctx.UsesDesktop = $false; $ctx.MailboxSizeMB = 5000; $ctx.ManagedDeviceCount = 0
            return $ctx
        }
        # One user: the real scenario, the real row. -Evidence '' is a tenant the collector never saw.
        function script:Get-LbsRow {
            param([string]$Upn, [string]$Sku, [ValidateSet('E3_TO_E1', 'BIZ_PREMIUM_WASTE')][string]$Tag, [string]$Evidence = '')
            $ctx = New-LbsContext -Upn $Upn -Sku $Sku
            $tenant = @{
                AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = (& (Get-Module Helpers) { $script:SkuData })
                AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
                ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
                UserDisabledPlansMap = @{}; Lookups = @{ Activations = @{} }; ManagedDevicesLoaded = $true
                # A completed DLP read with no policy: unread, a suite or Plan 2 downgrade is held (Get-LoaExchangeDlpGate).
                ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0; DlpUserScope = @{}; DlpSenderGroups = @{}; SensitivityLabelsLoaded = $false; RetentionPoliciesLoaded = $false }
            }
            if ($Evidence) { $tenant.IntuneAppProtection = New-LbsEvidence -Shape $Evidence -Upn $Upn }
            $recs = @(Invoke-Scenarios -Scenarios @($script:lbsScenarios | Where-Object { $_.Tag -eq $Tag }) -Context $ctx -TenantContext $tenant)
            $recs.Count | Should -Be 1 -Because "$Tag writes its card for $Upn in every state"
            $skuInventory = @{ LkpCloudPcType = @{}; LkpCloudPcLastActive = @{}; LkpCloudPcDeviceName = @{}; CloudLicensingData = $null; UserDisabledPlansMap = @{} }
            return (Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $skuInventory)
        }
        function script:Get-LbsSummaryRow {
            param($Summary, [string]$Category)
            $found = @($Summary | Where-Object { $_.Category -eq $Category })
            $found.Count | Should -Be 1 -Because "the summary has exactly one '$Category' row"
            return $found[0]
        }
        $script:lbsGross255 = [math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK')) * 12, 2)
        $script:lbsNet255 = [math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK') - (Get-SkuMonthlyPrice 'INTUNE_A')) * 12, 2)
        $script:lbsGross260 = [math]::Round(((Get-SkuMonthlyPrice 'SPB') - (Get-SkuMonthlyPrice 'O365_BUSINESS_PREMIUM')) * 12, 2)
    }

    It 'books the NET of the PRESENT 255 card, counts the withheld 260 and 255 cards as 0, and the tiers add up to the headline' {
        $rows = @(
            (Get-LbsRow -Upn 'netted@contoso.com' -Sku 'SPE_E3' -Tag 'E3_TO_E1' -Evidence 'Covered')
            (Get-LbsRow -Upn 'withheld260@contoso.com' -Sku 'SPB' -Tag 'BIZ_PREMIUM_WASTE' -Evidence 'UnknownScope')
            (Get-LbsRow -Upn 'withheld255@contoso.com' -Sku 'SPE_E3' -Tag 'E3_TO_E1' -Evidence 'UnknownScope')
        )
        $rows[0].'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $rows[0].'Estimated Annual Savings (EUR)' | Should -Be $script:lbsNet255
        $rows[1].'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $rows[1].'Estimated Annual Savings (EUR)' | Should -Be 0
        $rows[2].'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $rows[2].'Estimated Annual Savings (EUR)' | Should -Be 0
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $headline = Get-LbsSummaryRow $summary 'Estimated Optimization Potential'
        $tier1 = Get-LbsSummaryRow $summary 'TIER 1 SUBTOTAL'
        $tier2 = Get-LbsSummaryRow $summary 'TIER 2 SUBTOTAL'
        $headline.'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        $headline.'Annual Amount (EUR)' | Should -Be $script:lbsNet255 -Because 'the netted figure is counted and the two withheld cards add nothing'
        $tier2.'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        $tier2.'Annual Amount (EUR)' | Should -Be $script:lbsNet255
        $tier1.'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        $tier1.'Annual Amount (EUR)' | Should -Be 0
        @($summary | Where-Object { $_.Category -like 'OTHER SAVINGS*' }).Count | Should -Be 0 -Because 'the tier subtotals already reconcile'
        ($tier1.'Annual Amount (EUR)' + $tier2.'Annual Amount (EUR)') | Should -Be $headline.'Annual Amount (EUR)'
        # the category row counts both E3 cards as users of it (the count is tag-based) and books the net once
        $e3 = Get-LbsSummaryRow $summary 'E3 to E1 (no desktop app use, mailbox <50 GB)'
        $e3.Users | Should -Be 2
        $e3.'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        $e3.'Annual Amount (EUR)' | Should -Be $script:lbsNet255
        (Get-LbsSummaryRow $summary 'Business Premium Security Unused').Users | Should -Be 1 -Because 'the withheld 260 card is still counted where it is shown'
    }

    It 'CONTROL: the same three seats before the collector ran book master''s figures (255 the whole pair twice, 260 the whole pair), so the evidence is what moved the headline' {
        $rows = @(
            (Get-LbsRow -Upn 'netted@contoso.com' -Sku 'SPE_E3' -Tag 'E3_TO_E1')
            (Get-LbsRow -Upn 'withheld260@contoso.com' -Sku 'SPB' -Tag 'BIZ_PREMIUM_WASTE')
            (Get-LbsRow -Upn 'withheld255@contoso.com' -Sku 'SPE_E3' -Tag 'E3_TO_E1')
        )
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $headline = Get-LbsSummaryRow $summary 'Estimated Optimization Potential'
        $expected = [math]::Round(2 * $script:lbsGross255 + $script:lbsGross260, 2)
        $headline.'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        $headline.'Annual Amount (EUR)' | Should -Be $expected
        (Get-LbsSummaryRow $summary 'TIER 2 SUBTOTAL').'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        (Get-LbsSummaryRow $summary 'TIER 2 SUBTOTAL').'Annual Amount (EUR)' | Should -Be $expected
        $expected | Should -BeGreaterThan $script:lbsNet255 -Because 'non-vacuity: the evidence takes money out of the headline'
    }

    It 'a PRESENT 260 card (the visible zero card) and an ABSENT 255 card (master''s figure, nothing deducted) reconcile the same way: 0 and the whole pair' {
        $rows = @(
            (Get-LbsRow -Upn 'zero260@contoso.com' -Sku 'SPB' -Tag 'BIZ_PREMIUM_WASTE' -Evidence 'Covered')
            (Get-LbsRow -Upn 'absent255@contoso.com' -Sku 'SPE_E3' -Tag 'E3_TO_E1' -Evidence 'Absent')
        )
        $rows[0].'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $rows[0].'Estimated Annual Savings (EUR)' | Should -Be 0
        $rows[0].'Assessment Category' | Should -BeExactly 'Business Premium Review' -Because 'the zero card stays visible'
        $rows[1].'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $rows[1].'Estimated Annual Savings (EUR)' | Should -Be $script:lbsGross255
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $headline = Get-LbsSummaryRow $summary 'Estimated Optimization Potential'
        $headline.'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        $headline.'Annual Amount (EUR)' | Should -Be $script:lbsGross255 -Because 'only the 255 card books, and with the policies absent nothing is deducted'
        ((Get-LbsSummaryRow $summary 'TIER 1 SUBTOTAL').'Annual Amount (EUR)' + (Get-LbsSummaryRow $summary 'TIER 2 SUBTOTAL').'Annual Amount (EUR)') | Should -Be $headline.'Annual Amount (EUR)'
    }
}

# ================================================================
# Lane B (B2, round 2, 2026-11-03): the 256 card (EXO_ONLY_DOWNGRADE, an email-only holder of an Intune-bearing suite swapped for a standalone Exchange plan) follows the same rule, and
# reaches the headline as booked: a PRESENT card books its NET (Intune Plan 1 deducted once), a card the evidence withholds (UNKNOWN) or whose saving the deduction consumes books 0 and is
# still a visible row, and Tier 1 + Tier 2 + Other still equal the headline. The cards run for real (the real Evaluate, the real Build-UserRow).
# ================================================================
Describe 'Build-ExecutiveSummary -- the Intune app-protection leg of the 256 card: the netted figure is counted, a withheld or consumed card counts as 0, and Tier 1 + Tier 2 + Other still equal the headline (Lane B, B2 round 2)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
        $script:lbtSku = (& (Get-Module Helpers) { $script:SkuData })
        $script:lbtScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")

        function script:New-LbtEvidence {
            param([Parameter(Mandatory)][string]$Shape, [string]$Upn)
            $ci = [StringComparer]::OrdinalIgnoreCase
            $ev = @{
                Family = 'IntuneAppProtection'; Loaded = $true; Complete = $true; FailureReason = ''; UnreadSources = [string[]]@()
                PolicyCount = 1; TypeCounts = @{}; UnsupportedTypes = [string[]]@(); ScopeComplete = $true
                AllUsersPolicyExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
                CoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
                PossiblyCoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
                RegistrationsRead = $true
            }
            switch ($Shape) {
                'Absent'       { $ev.PolicyCount = 0 }
                'Covered'      { [void]$ev.CoveredUpns.Add($Upn.ToLowerInvariant()) }
                'UnknownScope' { $ev.Complete = $false; $ev.FailureReason = 'MissingScope'; $ev.PolicyCount = 0; $ev.ScopeComplete = $false }
                default { throw "unknown evidence shape $Shape" }
            }
            return $ev
        }
        # An account that shows email activity only (the 256 shape), holding one suite.
        function script:New-LbtContext {
            param([string]$Upn, [string]$Sku)
            $ctx = [UserContext]::new()
            $ctx.UPN = $Upn; $ctx.DisplayName = 'Test User'; $ctx.Department = 'IT'; $ctx.UserType = 'Member'
            $ctx.IsAccountEnabled = $true; $ctx.IsLicensed = $true
            $ctx.AssignedSkus = $Sku; $ctx.LicenseFriendly = (Resolve-SkuFriendlyName $Sku); $ctx.SkuList = @($Sku)
            $ctx.MonthlyCost = (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $Sku)); $ctx.AnnualCost = [math]::Round($ctx.MonthlyCost * 12, 2)
            foreach ($field in 'LicenseAssignmentPath', 'LicenseGroups', 'LicenseErrors', 'AdminRoles', 'AdminPrivilegeLevel', 'PimEligibleRoles', 'PimActiveRoles', 'RiskPolicies', 'MdoPolicyCoverage', 'ActivatedPlatforms',
                'ActivatedProducts', 'EmailClientsStr', 'TeamsPlatStr', 'ArchiveStatus', 'MissingDataSourcesStr', 'CopilotActiveApps', 'CpcStatus', 'MailboxType', 'OverlappingSkus') { $ctx.$field = '' }
            $ctx.DesktopApps = @(); $ctx.WebApps = @(); $ctx.MobileApps = @(); $ctx.HasUnknownSku = $false; $ctx.AutoExpandingArchive = $false
            $ctx.ActiveUser = 'row'; $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false
            $ctx.SPTotal = 0; $ctx.ODTotal = 0; $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false; $ctx.ArchiveStatus = 'None'; $ctx.MailboxSizeMB = 1000; $ctx.ManagedDeviceCount = 0
            return $ctx
        }
        # One user: the real scenario, the real row. -Evidence '' is a tenant the collector never saw.
        function script:Get-LbtRow {
            param([string]$Upn, [string]$Sku, [string]$Evidence = '')
            $ctx = New-LbtContext -Upn $Upn -Sku $Sku
            $tenant = @{
                AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:lbtSku
                AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
                ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
                UserDisabledPlansMap = @{}; Lookups = @{ Activations = @{} }
                # A complete, empty DLP read: without one a move that removes the Exchange DLP right is held (audit finding 37).
                ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            }
            if ($Evidence) { $tenant.IntuneAppProtection = New-LbtEvidence -Shape $Evidence -Upn $Upn }
            $recs = @(Invoke-Scenarios -Scenarios @($script:lbtScenarios | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }) -Context $ctx -TenantContext $tenant)
            $recs.Count | Should -Be 1 -Because "EXO_ONLY_DOWNGRADE writes its card for $Upn in every state"
            $skuInventory = @{ LkpCloudPcType = @{}; LkpCloudPcLastActive = @{}; LkpCloudPcDeviceName = @{}; CloudLicensingData = $null; UserDisabledPlansMap = @{} }
            return (Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $skuInventory)
        }
        function script:Get-LbtSummaryRow {
            param($Summary, [string]$Category)
            $found = @($Summary | Where-Object { $_.Category -eq $Category })
            $found.Count | Should -Be 1 -Because "the summary has exactly one '$Category' row"
            return $found[0]
        }
        $script:lbtGross = [math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'EXCHANGESTANDARD')) * 12, 2)
        $script:lbtNet = [math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'EXCHANGESTANDARD') - (Get-SkuMonthlyPrice 'INTUNE_A')) * 12, 2)
        $script:lbtGrossBp = [math]::Round(((Get-SkuMonthlyPrice 'SPB') - (Get-SkuMonthlyPrice 'EXCHANGESTANDARD')) * 12, 2)
        $script:lbtNetBp = [math]::Round(((Get-SkuMonthlyPrice 'SPB') - (Get-SkuMonthlyPrice 'EXCHANGESTANDARD') - (Get-SkuMonthlyPrice 'INTUNE_A')) * 12, 2)
    }

    It 'books the NET of the PRESENT cards (a Microsoft 365 E3 and a Business Premium holder), counts the withheld ones as 0, and the tiers add up to the headline' {
        $rows = @(
            (Get-LbtRow -Upn 'netted@contoso.com' -Sku 'SPE_E3' -Evidence 'Covered')
            (Get-LbtRow -Upn 'nettedbp@contoso.com' -Sku 'SPB' -Evidence 'Covered')
            (Get-LbtRow -Upn 'withheld@contoso.com' -Sku 'SPE_E3' -Evidence 'UnknownScope')
            (Get-LbtRow -Upn 'withheldbp@contoso.com' -Sku 'SPB' -Evidence 'UnknownScope')
        )
        foreach ($i in 0..3) { $rows[$i].'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal]) -Because "row $i" }
        $rows[0].'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $rows[0].'Estimated Annual Savings (EUR)' | Should -Be $script:lbtNet
        $rows[1].'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $rows[1].'Estimated Annual Savings (EUR)' | Should -Be $script:lbtNetBp
        $rows[2].'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $rows[2].'Estimated Annual Savings (EUR)' | Should -Be 0
        $rows[3].'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $rows[3].'Estimated Annual Savings (EUR)' | Should -Be 0
        foreach ($i in 0..3) { $rows[$i].'Assessment Category' | Should -BeExactly 'Exchange-Only Downgrade' -Because "row $i : the withheld cards stay visible where they are shown" }
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $headline = Get-LbtSummaryRow $summary 'Estimated Optimization Potential'
        $tier1 = Get-LbtSummaryRow $summary 'TIER 1 SUBTOTAL'
        $tier2 = Get-LbtSummaryRow $summary 'TIER 2 SUBTOTAL'
        $expected = [math]::Round($script:lbtNet + $script:lbtNetBp, 2)
        $headline.'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        $headline.'Annual Amount (EUR)' | Should -Be $expected -Because 'the two netted figures are counted and the two withheld cards add nothing'
        $tier2.'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        $tier2.'Annual Amount (EUR)' | Should -Be $expected
        $tier1.'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        $tier1.'Annual Amount (EUR)' | Should -Be 0
        @($summary | Where-Object { $_.Category -like 'OTHER SAVINGS*' }).Count | Should -Be 0 -Because 'the tier subtotals already reconcile'
        ($tier1.'Annual Amount (EUR)' + $tier2.'Annual Amount (EUR)') | Should -Be $headline.'Annual Amount (EUR)'
    }

    It 'CONTROL: the same four seats before the collector ran book master''s figures (the whole swap), so the evidence is what moved the headline' {
        $rows = @(
            (Get-LbtRow -Upn 'netted@contoso.com' -Sku 'SPE_E3')
            (Get-LbtRow -Upn 'nettedbp@contoso.com' -Sku 'SPB')
            (Get-LbtRow -Upn 'withheld@contoso.com' -Sku 'SPE_E3')
            (Get-LbtRow -Upn 'withheldbp@contoso.com' -Sku 'SPB')
        )
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $headline = Get-LbtSummaryRow $summary 'Estimated Optimization Potential'
        $expected = [math]::Round(2 * $script:lbtGross + 2 * $script:lbtGrossBp, 2)
        $headline.'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        $headline.'Annual Amount (EUR)' | Should -Be $expected
        (Get-LbtSummaryRow $summary 'TIER 2 SUBTOTAL').'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        (Get-LbtSummaryRow $summary 'TIER 2 SUBTOTAL').'Annual Amount (EUR)' | Should -Be $expected
        $expected | Should -BeGreaterThan ([math]::Round($script:lbtNet + $script:lbtNetBp, 2)) -Because 'non-vacuity: the evidence takes money out of the headline'
    }

    It 'a card whose saving the deduction consumes (a SYNTHETIC price for Intune Plan 1) and an ABSENT card (master''s figure, nothing deducted) reconcile the same way: 0 and the whole swap' {
        $saved = $script:lbtSku.MonthlyPrices['INTUNE_A']
        try {
            $script:lbtSku.MonthlyPrices['INTUNE_A'] = [decimal]100.00
            $zero = Get-LbtRow -Upn 'zero@contoso.com' -Sku 'SPE_E3' -Evidence 'Covered'
        } finally { $script:lbtSku.MonthlyPrices['INTUNE_A'] = $saved }
        $absent = Get-LbtRow -Upn 'absent@contoso.com' -Sku 'SPE_E3' -Evidence 'Absent'
        $zero.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $zero.'Estimated Annual Savings (EUR)' | Should -Be 0
        $zero.'Assessment Category' | Should -BeExactly 'Exchange-Only Downgrade' -Because 'the zero card stays visible'
        $absent.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $absent.'Estimated Annual Savings (EUR)' | Should -Be $script:lbtGross
        $summary = Build-ExecutiveSummary -UserRows @($zero, $absent) -SkuInventoryData @{}
        $headline = Get-LbtSummaryRow $summary 'Estimated Optimization Potential'
        $headline.'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        $headline.'Annual Amount (EUR)' | Should -Be $script:lbtGross -Because 'only the ABSENT card books, and with the policies absent nothing is deducted'
        ((Get-LbtSummaryRow $summary 'TIER 1 SUBTOTAL').'Annual Amount (EUR)' + (Get-LbtSummaryRow $summary 'TIER 2 SUBTOTAL').'Annual Amount (EUR)') | Should -Be $headline.'Annual Amount (EUR)'
    }
}

# ================================================================
# Lane B (B2, per-account ruling of 2026-11-07): THE OWNER'S REGRESSION FIXTURE. An all-users app-protection policy whose exclusion group returns page 1 (zed) and fails on page 2
# leaves the reach of every account the fetched portion does not name UNRESOLVED, and an unfinished read establishes no reach (B-Unknown): 255, 256 and 260 run TOGETHER through the real
# Invoke-Scenarios on the real scenario files, every card they write books 0 at Review with no claim stamp, and the rows, the headline and TIER 2 SUBTOTAL book 0. The evidence is built by the REAL
# collector (Get-IntuneAppProtectionEvidence) on a mocked Graph, never by hand. Controls in the same Describe: the account the read named as excluded (rule 2: resolved despite the partial
# read) books the NOT-RUN figure, an account a SECOND fully read all-users policy reaches (rule 3) books the netted figure, a filtered assignment (rule 4) books the full figure at Review with
# its stamp, and the same seats with no evidence book master's figures.
# ================================================================
Describe 'The owner''s regression fixture -- an all-users policy whose exclusion group fails on page 2: the account missing from the fetched portion books nothing, the account the read named stays resolved (Lane B, B2, per account)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\EntraCollection.psm1" -Force -DisableNameChecking
        $script:yurSku = (& (Get-Module Helpers) { $script:SkuData })
        $script:yurScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
        $script:yurTags = @('E3_TO_E1', 'EXO_ONLY_DOWNGRADE', 'BIZ_PREMIUM_WASTE')
        $script:yurPrice = (ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'INTUNE_A'))

        # -- the mocked Graph: a routing table of global state (a mock runs in module scope and cannot see this file's $script: variables) --
        function script:New-YurError {
            $exception = [System.Exception]::new('ZZCANARY-error')
            Add-Member -InputObject $exception -NotePropertyName Response -NotePropertyValue ([pscustomobject]@{ StatusCode = 500 })
            [System.Management.Automation.ErrorRecord]::new($exception, 'YurTest', [System.Management.Automation.ErrorCategory]::NotSpecified, $null)
        }
        function script:Get-YurGroupUri {
            param([string]$Id, [int]$Page = 1)
            if ($Page -le 1) { return 'v1.0/groups/' + $Id + '/transitiveMembers/microsoft.graph.user?$select=userPrincipalName&$top=999&$count=true' }
            return 'https://graph.microsoft.com/v1.0/groups/' + $Id + '/transitiveMembers/microsoft.graph.user?$select=userPrincipalName&$top=999&$skiptoken=p' + $Page
        }
        function script:Set-YurGroup {
            # -Members are served one to a page; -FailAtPage N makes page N throw (the read stops there).
            param([string]$Id, [string[]]$Members, [int]$FailAtPage = 0)
            $pageCount = [math]::Max($Members.Count, $FailAtPage)
            for ($page = 1; $page -le $pageCount; $page++) {
                if ($page -eq $FailAtPage) { $global:LoaYurRoutes[(Get-YurGroupUri -Id $Id -Page $page)] = New-YurError; continue }
                $route = @{ value = @(@{ userPrincipalName = $Members[$page - 1] }) }
                if ($page -lt $pageCount) { $route['@odata.nextLink'] = (Get-YurGroupUri -Id $Id -Page ($page + 1)) }
                $global:LoaYurRoutes[(Get-YurGroupUri -Id $Id -Page $page)] = $route
            }
        }
        function script:New-YurAssign {
            param([string]$Kind, [string]$GroupId = '', [string]$FilterType = 'none')
            $target = @{ '@odata.type' = "#microsoft.graph.$Kind"; deviceAndAppManagementAssignmentFilterType = $FilterType; deviceAndAppManagementAssignmentFilterId = $null }
            if ($GroupId -ne '') { $target['groupId'] = $GroupId }
            @{ id = 'ZZCANARY-assignment'; target = $target }
        }
        function script:Build-YurEvidence {
            # -Policies: one table per policy -- Type (the OData type's short name), Id, Assignments. Everything else the collector reads answers with an empty list.
            param([Parameter(Mandatory)][hashtable[]]$Policies, [Parameter(Mandatory)][scriptblock]$Groups)
            $typeUri = @{
                iosManagedAppProtection               = 'beta/deviceAppManagement/iosManagedAppProtections?$expand=assignments'
                androidManagedAppProtection           = 'beta/deviceAppManagement/androidManagedAppProtections?$expand=assignments'
                targetedManagedAppConfiguration       = 'beta/deviceAppManagement/targetedManagedAppConfigurations?$expand=assignments'
                mdmWindowsInformationProtectionPolicy = 'beta/deviceAppManagement/mdmWindowsInformationProtectionPolicies?$expand=assignments'
                defaultManagedAppProtection           = 'beta/deviceAppManagement/defaultManagedAppProtections'
            }
            Reset-LoaGroupMembershipState -Access Granted
            $global:LoaYurRoutes = @{}
            $global:LoaYurRoutes['v1.0/deviceAppManagement/managedAppPolicies'] = @{ value = @($Policies | ForEach-Object { @{ id = $_.Id; '@odata.type' = "#microsoft.graph.$($_.Type)" } }) }
            $global:LoaYurRoutes['beta/deviceAppManagement/windowsManagedAppProtections?$expand=assignments'] = @{ value = @() }
            foreach ($type in $typeUri.Keys) {
                $global:LoaYurRoutes[$typeUri[$type]] = @{ value = @($Policies | Where-Object { $_.Type -eq $type } | ForEach-Object { @{ id = $_.Id; '@odata.type' = "#microsoft.graph.$($_.Type)"; isAssigned = $true; assignments = @($_.Assignments) } }) }
            }
            $global:LoaYurRoutes['v1.0/deviceAppManagement/managedAppRegistrations?$expand=appliedPolicies'] = @{ value = @() }
            & $Groups
            $all = @(Get-IntuneAppProtectionEvidence -IdToUpn @{} *>&1)
            return @($all | Where-Object { $_ -is [hashtable] })[0]
        }
        & (Get-Module Helpers) {
            function script:Get-MgContext { @{ Environment='Fixture' } }
            function script:Get-MgEnvironment { param($Name) @{ Name=$Name; GraphEndpoint='https://graph.microsoft.com' } }
        }
        Mock Invoke-GraphWithRetry -ModuleName Helpers {
            if (-not $global:LoaYurRoutes.ContainsKey([string]$Uri)) { throw "ZZ-yur-unrouted $Uri" }
            $route = $global:LoaYurRoutes[[string]$Uri]
            if ($route -is [System.Management.Automation.ErrorRecord]) { throw $route }
            , $route
        }
        Mock Write-Log -ModuleName EntraCollection { }

        $g1 = 'aaaaaaaa-aaaa-aaaa-aaaa-000000000001'; $g2 = 'aaaaaaaa-aaaa-aaaa-aaaa-000000000002'; $g3 = 'aaaaaaaa-aaaa-aaaa-aaaa-000000000003'
        # World A (the owner's fixture): ONE all-users policy; its exclusion group returns page 1 = zed and FAILS on page 2.
        $script:yurWorldA = Build-YurEvidence -Policies @(
            @{ Type = 'targetedManagedAppConfiguration'; Id = 'P-T-1'; Assignments = @((New-YurAssign allLicensedUsersAssignmentTarget), (New-YurAssign exclusionGroupAssignmentTarget $g1)) }
        ) -Groups { Set-YurGroup -Id $g1 -Members @('zed@contoso.com', 'yuri@contoso.com') -FailAtPage 2 }
        # World B: the same policy beside a SECOND all-users policy (iOS) whose exclusion group was read to its end and holds yuri only.
        $script:yurWorldB = Build-YurEvidence -Policies @(
            @{ Type = 'targetedManagedAppConfiguration'; Id = 'P-T-1'; Assignments = @((New-YurAssign allLicensedUsersAssignmentTarget), (New-YurAssign exclusionGroupAssignmentTarget $g1)) }
            @{ Type = 'iosManagedAppProtection'; Id = 'P-I-1'; Assignments = @((New-YurAssign allLicensedUsersAssignmentTarget), (New-YurAssign exclusionGroupAssignmentTarget $g2)) }
        ) -Groups { Set-YurGroup -Id $g1 -Members @('zed@contoso.com', 'yuri@contoso.com') -FailAtPage 2; Set-YurGroup -Id $g2 -Members @('yuri@contoso.com') }
        # World C: ONE policy assigned to a group through a FILTERED assignment, the scope read to its end.
        $script:yurWorldC = Build-YurEvidence -Policies @(
            @{ Type = 'iosManagedAppProtection'; Id = 'P-I-2'; Assignments = @(New-YurAssign groupAssignmentTarget $g3 'include') }
        ) -Groups { Set-YurGroup -Id $g3 -Members @('filtered@contoso.com') }
        # World D (review finding): World A beside a SECOND policy (iOS) that reaches yuri through a FILTERED include read to its end. The all-users
        # policy may still reach yuri for certain once its exclusions are read, so the filter must not let the full figure through (rule 1 before rule 4).
        $g4 = 'aaaaaaaa-aaaa-aaaa-aaaa-000000000004'
        $script:yurWorldD = Build-YurEvidence -Policies @(
            @{ Type = 'targetedManagedAppConfiguration'; Id = 'P-T-1'; Assignments = @((New-YurAssign allLicensedUsersAssignmentTarget), (New-YurAssign exclusionGroupAssignmentTarget $g1)) }
            @{ Type = 'iosManagedAppProtection'; Id = 'P-I-3'; Assignments = @(New-YurAssign groupAssignmentTarget $g4 'include') }
        ) -Groups { Set-YurGroup -Id $g1 -Members @('zed@contoso.com', 'yuri@contoso.com') -FailAtPage 2; Set-YurGroup -Id $g4 -Members @('yuri@contoso.com') }

        # World E (Codex review of PR #397): ONE all-users policy whose target is FILTERED, its exclusion group read to its end (it excludes yuri). A filter leaves the
        # reach indeterminate on a COMPLETE read, so an account it does not exclude is possibly covered, never covered for certain.
        $g5 = 'aaaaaaaa-aaaa-aaaa-aaaa-000000000005'
        $script:yurWorldE = Build-YurEvidence -Policies @(
            @{ Type = 'targetedManagedAppConfiguration'; Id = 'P-T-5'; Assignments = @((New-YurAssign allLicensedUsersAssignmentTarget -FilterType 'include'), (New-YurAssign exclusionGroupAssignmentTarget $g5)) }
        ) -Groups { Set-YurGroup -Id $g5 -Members @('yuri@contoso.com') }

        function script:New-YurContext {
            param([string]$Upn, [string]$Sku, [switch]$Idle)
            $ctx = [UserContext]::new()
            $ctx.UPN = $Upn; $ctx.DisplayName = 'Test User'; $ctx.Department = 'IT'; $ctx.UserType = 'Member'
            $ctx.IsAccountEnabled = $true; $ctx.IsLicensed = $true
            $ctx.AssignedSkus = $Sku; $ctx.LicenseFriendly = (Resolve-SkuFriendlyName $Sku); $ctx.SkuList = @($Sku)
            $ctx.MonthlyCost = (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $Sku)); $ctx.AnnualCost = [math]::Round($ctx.MonthlyCost * 12, 2)
            foreach ($field in 'LicenseAssignmentPath', 'LicenseGroups', 'LicenseErrors', 'AdminRoles', 'AdminPrivilegeLevel', 'PimEligibleRoles', 'PimActiveRoles', 'RiskPolicies', 'MdoPolicyCoverage', 'ActivatedPlatforms',
                'ActivatedProducts', 'EmailClientsStr', 'TeamsPlatStr', 'ArchiveStatus', 'MissingDataSourcesStr', 'CopilotActiveApps', 'CpcStatus', 'MailboxType', 'OverlappingSkus') { $ctx.$field = '' }
            $ctx.DesktopApps = @(); $ctx.WebApps = @(); $ctx.MobileApps = @(); $ctx.HasUnknownSku = $false; $ctx.AutoExpandingArchive = $false
            $ctx.ActiveUser = 'row'; $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false
            $ctx.SPTotal = 0; $ctx.ODTotal = 0; $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false; $ctx.ArchiveStatus = 'None'; $ctx.MailboxSizeMB = 1000; $ctx.ManagedDeviceCount = 0
            # -Idle: no email either, so 256 (an email-only card) stays out of the way and 260 reaches its card on a Business Premium seat
            if ($Idle) { $ctx.EmailTotal = 0; $ctx.HasAnyActivity = $false }
            return $ctx
        }
        # One seat through 255, 256 and 260 TOGETHER (the real files, in priority order), then the real row. -Evidence $null is a tenant the collector never saw.
        function script:Get-YurSeat {
            param([string]$Upn, [string]$Sku, $Evidence = $null, [switch]$Idle)
            $ctx = New-YurContext -Upn $Upn -Sku $Sku -Idle:$Idle
            $tenant = @{
                AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:yurSku
                AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
                ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
                UserDisabledPlansMap = @{}; Lookups = @{ Activations = @{} }; ManagedDevicesLoaded = $true
                # A completed DLP read with no policy: unread, a suite or Plan 2 downgrade is held (Get-LoaExchangeDlpGate).
                ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0; DlpUserScope = @{}; DlpSenderGroups = @{}; SensitivityLabelsLoaded = $false; RetentionPoliciesLoaded = $false }
            }
            if ($null -ne $Evidence) { $tenant.IntuneAppProtection = $Evidence }
            $recs = @(Invoke-Scenarios -Scenarios @($script:yurScenarios | Where-Object { $_.Tag -in $script:yurTags } | Sort-Object { [int]$_.Priority }) -Context $ctx -TenantContext $tenant)
            $skuInventory = @{ LkpCloudPcType = @{}; LkpCloudPcLastActive = @{}; LkpCloudPcDeviceName = @{}; CloudLicensingData = $null; UserDisabledPlansMap = @{} }
            $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $skuInventory
            $state = Get-IntuneAppProtectionState -Ctx $ctx -Tenant $tenant
            return @{ Recs = $recs; Row = $row; Scope = $state.Scope; State = $state.State }
        }
        function script:Get-YurSummaryRow {
            param($Summary, [string]$Category)
            $found = @($Summary | Where-Object { $_.Category -eq $Category })
            $found.Count | Should -Be 1 -Because "the summary has exactly one '$Category' row"
            return $found[0]
        }
        function script:Get-YurStamp { param($Rec) if ($Rec.Metadata.ContainsKey('FlaggedSkus')) { return (@($Rec.Metadata.FlaggedSkus) -join ',') } return '' }
        # the seats of the fixture: yuri (missing from the fetched portion of the failed exclusion group) on both licences, and the NOT-RUN twin of each
        $script:yurTwinE3 = Get-YurSeat -Upn 'yuri@contoso.com' -Sku 'SPE_E3'
        $script:yurTwinSpb = Get-YurSeat -Upn 'yuri@contoso.com' -Sku 'SPB'
        $script:yurE3 = Get-YurSeat -Upn 'yuri@contoso.com' -Sku 'SPE_E3' -Evidence $script:yurWorldA
        $script:yurSpb = Get-YurSeat -Upn 'yuri@contoso.com' -Sku 'SPB' -Evidence $script:yurWorldA
        $script:yurTwinIdleSpb = Get-YurSeat -Upn 'yuri@contoso.com' -Sku 'SPB' -Idle
        $script:yurIdleSpb = Get-YurSeat -Upn 'yuri@contoso.com' -Sku 'SPB' -Evidence $script:yurWorldA -Idle
    }
    AfterAll { Remove-Variable -Name 'LoaYurRoutes' -Scope Global -ErrorAction SilentlyContinue }

    It 'the evidence is the REAL collector''s: the all-users policy is no all-users entry, the open policy knows only zed, and nobody is named' {
        $e = $script:yurWorldA
        $e | Should -BeOfType ([hashtable])
        $e.Complete | Should -BeTrue
        $e.ScopeComplete | Should -BeFalse -Because 'an exclusion group was not read to its end'
        $e.AllUsersPolicyExclusions.Count | Should -Be 0
        @($e.UnresolvedAllExcept | ForEach-Object { (@($_ | Sort-Object)) -join '+' }) | Should -Be @('zed@contoso.com')
        $e.UnresolvedUpns.Count | Should -Be 0
        $e.CoveredUpns.Count | Should -Be 0
    }

    It 'YURI on <Sku>: the reach is Unresolved, and 255, 256 and 260 run together write only cards that book 0 at Review with no claim stamp (non-vacuity: the NOT-RUN twin books)' -ForEach @(
        @{ Sku = 'SPE_E3'; Key = 'yurE3'; Twin = 'yurTwinE3'; MustFire = 'E3_TO_E1' }
        @{ Sku = 'SPB'; Key = 'yurSpb'; Twin = 'yurTwinSpb'; MustFire = 'EXO_ONLY_DOWNGRADE' }
        @{ Sku = 'SPB (no email, 260 reaches its card)'; Key = 'yurIdleSpb'; Twin = 'yurTwinIdleSpb'; MustFire = 'BIZ_PREMIUM_WASTE' }
    ) {
        $seat = Get-Variable -Name $Key -Scope Script -ValueOnly
        $twin = Get-Variable -Name $Twin -Scope Script -ValueOnly
        $seat.Scope | Should -BeExactly 'Unresolved' -Because 'yuri is missing from the fetched portion of the exclusion group'
        @($twin.Recs | Where-Object { $_.Tag -eq $MustFire }).Count | Should -Be 1 -Because 'non-vacuity: the seat reaches the card without the evidence'
        @($twin.Recs | Where-Object { $_.Tag -eq $MustFire })[0].Savings | Should -BeGreaterThan 0 -Because 'non-vacuity: and the card books there'
        @($seat.Recs | Where-Object { $_.Tag -eq $MustFire }).Count | Should -Be 1
        foreach ($rec in @($seat.Recs | Where-Object { $_.Tag -in $script:yurTags })) {
            $rec.Savings | Should -BeOfType ([decimal])
            $rec.Savings | Should -Be 0 -Because "$($rec.Tag): an unfinished read establishes no reach, so no saving is booked"
            $rec.Confidence | Should -BeExactly 'Review' -Because $rec.Tag
            (Get-YurStamp $rec) | Should -BeExactly '' -Because "$($rec.Tag): a card that books nothing claims no licence"
            $rec.Text | Should -BeLike '*whether one applies to this account could not be established because their assignments or group members were only partly read. Rerun before acting on this downgrade.*' -Because "$($rec.Tag) names the gap"
            $rec.Text | Should -Match 'would be worth about .[0-9.,]+/yr -- shown for comparison only, not booked here\.' -Because "$($rec.Tag): the figure is a comparison"
            $rec.Text | Should -Not -Match 'Potential annual savings' -Because "$($rec.Tag): no label the euro badge matches"
        }
    }

    It 'the rows and the headline book 0 for yuri on both licences: Savings typed [decimal] 0, Estimated Optimization Potential and TIER 2 SUBTOTAL 0, and the rows are still visible cards' {
        $rows = @($script:yurE3.Row, $script:yurSpb.Row, $script:yurIdleSpb.Row)
        foreach ($row in $rows) {
            $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $row.'Estimated Annual Savings (EUR)' | Should -Be 0
            $row.'Assessment' | Should -Not -BeNullOrEmpty -Because 'the card stays visible'
        }
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $headline = Get-YurSummaryRow $summary 'Estimated Optimization Potential'
        $tier2 = Get-YurSummaryRow $summary 'TIER 2 SUBTOTAL'
        $headline.'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        $headline.'Annual Amount (EUR)' | Should -Be 0
        $tier2.'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        $tier2.'Annual Amount (EUR)' | Should -Be 0
        # control (non-vacuity): the twins of the same seats, before the collector ran, put money in the headline
        $twinSummary = Build-ExecutiveSummary -UserRows @($script:yurTwinE3.Row, $script:yurTwinSpb.Row, $script:yurTwinIdleSpb.Row) -SkuInventoryData @{}
        (Get-YurSummaryRow $twinSummary 'Estimated Optimization Potential').'Annual Amount (EUR)' | Should -BeGreaterThan 0
    }

    It 'CONTROL, rule 2: zed, the account the read NAMED as excluded, is resolved despite the partial read (NotCovered) and books exactly what the NOT-RUN seat books, card for card' -ForEach @(
        @{ Sku = 'SPE_E3'; Twin = 'yurTwinE3'; Idle = $false }
        @{ Sku = 'SPB'; Twin = 'yurTwinSpb'; Idle = $false }
        @{ Sku = 'SPB (no email)'; Twin = 'yurTwinIdleSpb'; Idle = $true }
    ) {
        $seat = Get-YurSeat -Upn 'zed@contoso.com' -Sku ($Sku -replace ' .*$', '') -Evidence $script:yurWorldA -Idle:$Idle
        $twin = Get-Variable -Name $Twin -Scope Script -ValueOnly
        $seat.Scope | Should -BeExactly 'NotCovered'
        @($seat.Recs).Count | Should -Be @($twin.Recs).Count
        for ($i = 0; $i -lt @($seat.Recs).Count; $i++) {
            $seat.Recs[$i].Tag | Should -BeExactly $twin.Recs[$i].Tag
            $seat.Recs[$i].Savings | Should -BeOfType ([decimal])
            $seat.Recs[$i].Savings | Should -Be $twin.Recs[$i].Savings -Because 'one failed group read does not make every account Unknown'
            $seat.Recs[$i].Confidence | Should -BeExactly $twin.Recs[$i].Confidence
            (Get-YurStamp $seat.Recs[$i]) | Should -BeExactly (Get-YurStamp $twin.Recs[$i])
        }
        $seat.Row.'Estimated Annual Savings (EUR)' | Should -Be $twin.Row.'Estimated Annual Savings (EUR)'
        $seat.Row.'Estimated Annual Savings (EUR)' | Should -BeGreaterThan 0 -Because 'non-vacuity: the seat books'
    }

    It 'CONTROL, rule 3: an account a SECOND, fully read all-users policy reaches is Covered and books the NET figure (Intune Plan 1 deducted once), though a failed group sits beside it' -ForEach @(
        @{ Sku = 'SPE_E3'; Twin = 'yurTwinE3'; Idle = $false }
        @{ Sku = 'SPB'; Twin = 'yurTwinSpb'; Idle = $false }
        @{ Sku = 'SPB (no email)'; Twin = 'yurTwinIdleSpb'; Idle = $true }
    ) {
        $seat = Get-YurSeat -Upn 'covered@contoso.com' -Sku ($Sku -replace ' .*$', '') -Evidence $script:yurWorldB -Idle:$Idle
        $twin = Get-Variable -Name $Twin -Scope Script -ValueOnly
        $seat.Scope | Should -BeExactly 'Covered' -Because 'the iOS policy reaches everyone but yuri, and its exclusions were read to the end'
        $booked = @($seat.Recs | Where-Object { $_.Tag -in $script:yurTags })
        $booked.Count | Should -BeGreaterThan 0
        foreach ($rec in $booked) {
            $twinRec = @($twin.Recs | Where-Object { $_.Tag -eq $rec.Tag })
            $twinRec.Count | Should -Be 1
            $net = [math]::Round($twinRec[0].Savings - 12 * $script:yurPrice, 2)
            $expected = if ($net -gt 0) { $net } else { [decimal]0 }
            $rec.Savings | Should -BeOfType ([decimal])
            $rec.Savings | Should -Be $expected -Because "$($rec.Tag): the twin's $($twinRec[0].Savings) less Intune Plan 1 (12 x $($script:yurPrice)), once"
            $rec.Confidence | Should -BeExactly 'Review'
        }
        # the account the SECOND policy excludes is open for the first (its open entry does not name it): Unresolved, not covered by a policy that excludes it
        (Get-YurSeat -Upn 'yuri@contoso.com' -Sku ($Sku -replace ' .*$', '') -Evidence $script:yurWorldB -Idle:$Idle).Scope | Should -BeExactly 'Unresolved'
    }

    It 'CONTROL, rule 4: a FILTERED assignment read to its end keeps the figure at Review WITH the claim stamp, and says a policy exists' {
        $seat = Get-YurSeat -Upn 'filtered@contoso.com' -Sku 'SPE_E3' -Evidence $script:yurWorldC
        $seat.Scope | Should -BeExactly 'PossiblyCovered'
        $e3 = @($seat.Recs | Where-Object { $_.Tag -eq 'E3_TO_E1' })
        $e3.Count | Should -Be 1
        $twinE3 = @($script:yurTwinE3.Recs | Where-Object { $_.Tag -eq 'E3_TO_E1' })[0]
        $e3[0].Savings | Should -BeOfType ([decimal])
        $e3[0].Savings | Should -Be $twinE3.Savings -Because 'a reach left open on a COMPLETE read keeps the figure'
        $e3[0].Savings | Should -BeGreaterThan 0
        $e3[0].Confidence | Should -BeExactly 'Review'
        (Get-YurStamp $e3[0]) | Should -BeExactly (Get-YurStamp $twinE3)
        (Get-YurStamp $e3[0]) | Should -Not -BeExactly '' -Because 'non-vacuity: the twin stamps its claim'
        $e3[0].Text | Should -BeLike '*An Intune app protection policy exists in this tenant*'
    }

    It 'CONTROL, rule 4 for a FILTERED ALL-USERS policy read in full (Codex review): an account it does not exclude keeps the twin''s full figure at Review with its claim stamp, through 255, 256 and 260 together and the row; the account it excludes is NotCovered' -ForEach @(
        @{ Sku = 'SPE_E3'; Twin = 'yurTwinE3'; Idle = $false; MustFire = 'E3_TO_E1' }
        @{ Sku = 'SPB'; Twin = 'yurTwinSpb'; Idle = $false; MustFire = 'EXO_ONLY_DOWNGRADE' }
        @{ Sku = 'SPB (no email)'; Twin = 'yurTwinIdleSpb'; Idle = $true; MustFire = 'BIZ_PREMIUM_WASTE' }
    ) {
        $e = $script:yurWorldE
        $e.ScopeComplete | Should -BeTrue
        $e.AllUsersPolicyExclusions.Count | Should -Be 0 -Because 'a filtered all-users policy is not certain for anybody'
        $e.PossibleAllUsersExclusions.Count | Should -Be 1
        $skuName = ($Sku -replace ' .*$', '')
        $seat = Get-YurSeat -Upn 'filtered@contoso.com' -Sku $skuName -Evidence $e -Idle:$Idle
        $twin = Get-Variable -Name $Twin -Scope Script -ValueOnly
        $seat.Scope | Should -BeExactly 'PossiblyCovered'
        $card = @($seat.Recs | Where-Object { $_.Tag -eq $MustFire })
        $twinCard = @($twin.Recs | Where-Object { $_.Tag -eq $MustFire })
        $card.Count | Should -Be 1
        $twinCard.Count | Should -Be 1 -Because 'non-vacuity: the NOT-RUN twin reaches the card'
        $card[0].Savings | Should -BeOfType ([decimal])
        $card[0].Savings | Should -Be $twinCard[0].Savings -Because 'a reach left open on a COMPLETE read keeps the figure'
        $card[0].Savings | Should -BeGreaterThan 0
        $card[0].Confidence | Should -BeExactly 'Review'
        (Get-YurStamp $card[0]) | Should -BeExactly (Get-YurStamp $twinCard[0])
        if ($MustFire -eq 'E3_TO_E1') { (Get-YurStamp $card[0]) | Should -Not -BeExactly '' -Because 'non-vacuity: 255 stamps its claim (256 and 260 stamp none)' }
        $card[0].Text | Should -BeLike '*An Intune app protection policy exists in this tenant*'
        $seat.Row.'Estimated Annual Savings (EUR)' | Should -Be $twin.Row.'Estimated Annual Savings (EUR)' -Because 'the row books the full figure'
        $excluded = Get-YurSeat -Upn 'yuri@contoso.com' -Sku $skuName -Evidence $e -Idle:$Idle
        $excluded.Scope | Should -BeExactly 'NotCovered' -Because 'the policy excludes her and every list was read to its end'
    }

    It 'REVIEW FINDING, rule 1 before rule 4: yuri, whose reach the unfinished read left open, books nothing although another policy''s FILTERED assignment possibly reaches her' {
        $world = $script:yurWorldD
        @($world.PossiblyCoveredUpns) | Should -Be @('yuri@contoso.com') -Because 'non-vacuity: the filtered policy does reach her'
        $seat = Get-YurSeat -Upn 'yuri@contoso.com' -Sku 'SPE_E3' -Evidence $world
        $seat.Scope | Should -BeExactly 'Unresolved'
        @($seat.Recs | Where-Object { $_.Tag -eq 'E3_TO_E1' }).Count | Should -Be 1 -Because 'non-vacuity: the card fires and is shown (a swallowed error would leave no card and a 0 row)'
        foreach ($rec in @($seat.Recs | Where-Object { $_.Tag -in $script:yurTags })) {
            $rec.Savings | Should -BeOfType ([decimal])
            $rec.Savings | Should -Be 0 -Because "$($rec.Tag): the all-users policy may reach her for certain once its exclusions are read"
            (Get-YurStamp $rec) | Should -BeExactly ''
        }
        $seat.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $seat.Row.'Estimated Annual Savings (EUR)' | Should -Be 0
        $summary = Build-ExecutiveSummary -UserRows @($seat.Row) -SkuInventoryData @{}
        (Get-YurSummaryRow $summary 'Estimated Optimization Potential').'Annual Amount (EUR)' | Should -Be 0
    }

    It 'CONTROL: the NOT-RUN seats book master''s figures (the whole pair), the evidence being what moved the headline' {
        foreach ($twin in @($script:yurTwinE3, $script:yurTwinSpb, $script:yurTwinIdleSpb)) {
            $twin.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $twin.Row.'Estimated Annual Savings (EUR)' | Should -BeGreaterThan 0
            $twin.State | Should -BeExactly 'NotRun' -Because 'no IntuneAppProtection key: the collector never ran'
        }
    }
}

# =====================================================================================================================
# The executive summary and its .txt twin -- the cards a licence's per-window grace holds back (Lane D, 2026-11-03, D3 part 3)
#
# 095, 176 and 178 hold a recently changed licence back: the card stays at Savings 0 with its tag, and the row's 'Savings Breakdown' (column
# 98) names no figure for it. The summary books money from two places -- the per-user figure of the user's PRIMARY category (the Tier 1 row
# 'Unused Premium Add-Ons') and the per-tag slices of column 98 (the Tier 2 rows 'Power BI Pro Unused ...' and 'Power BI PPU Right-Sizing')
# -- and adds both into 'Estimated Optimization Potential'. A held-back card therefore adds 0 to all three and to the headline, while the COUNT
# columns (Users, and the Product rows) count tags and so count the held-back user. OWNER RULING 2026-11-07 (PR #396): a held-back user STAYS counted
# as a review, the way the Savings-0 review cards these scenarios already wrote are (095's activations-unavailable hedge, 176's truncated-log card),
# which the Its below set beside it; the held-back card books EUR 0 and its text says what is unresolved. Counting and deduplication stay as they are.
# The cards are the REAL Evaluate of 095, 176 and 178 on seats whose licence dates come from the REAL Get-LoaLicenseStateEvidence, through the
# real Build-UserRow; the controls are the same seats with the licence 400 days old.
# =====================================================================================================================
Describe 'Build-ExecutiveSummary and its .txt twin -- a card a licence''s per-window grace holds back adds 0 to every amount and the headline, and is counted like the other Savings-0 cards (Lane D, 2026-11-03)' {
    BeforeAll {

        # -- the kit: REAL cards of 095, 176 and 178 on seats whose licence dates come from the REAL Get-LoaLicenseStateEvidence, through the real Build-UserRow --
        # (a test file that imported none of the modules below gets Helpers here; one that did keeps its own instance)
        if (-not (Get-Command Initialize-SkuData -ErrorAction SilentlyContinue)) { Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -DisableNameChecking }
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
        $script:gdRoot = (Resolve-Path "$PSScriptRoot\..").Path
        $script:gdSku = Initialize-SkuData -ScriptRoot $script:gdRoot -WarningAction SilentlyContinue
        $script:gdDefs = @(Import-Scenarios -Path (Join-Path $script:gdRoot 'scenarios') | Where-Object { $_._SourceFile -like '*095-Shelfware.ps1' -or $_._SourceFile -like '*176-PowerBiActivityRightsize.ps1' -or $_._SourceFile -like '*178-PowerBiPpuActivityReview.ps1' })
        if ($script:gdDefs.Count -ne 3) { throw "expected scenarios 095, 176 and 178, found $($script:gdDefs.Count)" }
        # The audit run's one instant: every licence's age is measured back from it.
        $script:gdRun = [datetime]::new(2026, 11, 3, 12, 0, 0, [System.DateTimeKind]::Utc)

        # A licensed, enabled member who is active elsewhere (120 emails, 45 Teams actions), holding $Skus. $Ages: part number -> how many days ago that licence's own
        # state changed, written into the evidence by the real builder (a licence without an age has no row: its date is unknown).
        function script:New-GdSeat {
            param([string]$Upn, [string[]]$Skus, [hashtable]$Ages)
            $ctx = [UserContext]::new()
            $ctx.UPN = $Upn; $ctx.DisplayName = 'Contoso User'; $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true; $ctx.UserType = 'Member'
            [decimal]$monthly = 0
            foreach ($sku in $Skus) { $monthly += (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $sku)) }
            $ctx.SkuList = [string[]]$Skus
            $ctx.AssignedSkus = ($Skus -join '; ')
            $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
            $ctx.LicenseFriendly = ($Skus -join '+')
            $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:gdSku.SuiteIncludes -DisabledPlans $null
            $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
            $ctx.UnknownSkus = [string[]]@(Get-LoaUnknownSkus -SkuList $Skus -SkuData $script:gdSku)
            $ctx.HasUnknownSku = $ctx.UnknownSkus.Count -gt 0
            $ctx.SignInDataLoaded = $true; $ctx.LastSignIn = '2026-10-25'; $ctx.DaysSinceSignIn = 9
            $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''; $ctx.ForwardingTarget = ''
            $ctx.MailboxType = 'UserMailbox'; $ctx.MailboxLocation = 'Cloud'; $ctx.MailboxSizeMB = 1500
            $ctx.HasExchangeEntitlement = $true; $ctx.HasTeamsEntitlement = $true
            $ctx.HasAnyActivity = $true; $ctx.EmailTotal = 120; $ctx.TeamsTotal = 45
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $Upn }
            $ctx.MissingDataSources = [string[]]@()
            $rows = [System.Collections.Generic.List[object]]::new()
            $partOf = @{}
            $number = 0
            foreach ($part in $Ages.Keys) {
                $number++
                $skuId = '00000000-0000-0000-0000-{0:D12}' -f $number
                $partOf[$skuId] = $part
                $stamp = $script:gdRun.Subtract([timespan]::FromTicks([long][math]::Round([double]$Ages[$part] * [timespan]::TicksPerDay))).ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
                $rows.Add(@{ skuId = $skuId; assignedByGroup = $null; state = 'Active'; error = 'None'; lastUpdatedDateTime = $stamp })
            }
            $ctx.LicenseStateAsOfUtc = $script:gdRun
            $ctx.LicenseStateBySku = (Get-LoaLicenseStateEvidence -AssignmentStates $rows.ToArray() -SkuIdToPartNumber $partOf -AsOfUtc $script:gdRun)
            return $ctx
        }
        # The tenant: the reports 095 reads; -Pbi adds the Power BI activity token and a COMPLETE 27-day log in which this account did nothing (176's and 178's shape).
        function script:New-GdTenant {
            param([string]$Upn, [switch]$Pbi, [string[]]$DropToken = @(), [switch]$Truncated)
            $t = @{
                AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:gdSku; TenantFamily = 'Enterprise'; ReportPeriod = 'D90'; InactiveSignInDays = 30
                AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'M365AppUsageData')
                Lookups = @{ Activations = @{} }; UserLicenseOffTokensMap = @{}; UserDisabledPlansMap = @{ $Upn = @() }
                ExoConnected = $true; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
            }
            if ($Pbi) {
                $t.AvailableData = [string[]]@(@($t.AvailableData) + 'PbiActivityData')
                $t.PbiActivityLoaded = $true; $t.PbiActivityComplete = $true; $t.PbiActivityWindowDays = 27; $t.PbiActivityDaysRead = 28
                $t.PbiActivityProfile = @{}; $t.PbiDatasetMap = @{}; $t.PbiWorkspaceMapComplete = $true; $t.HasQualifyingPbiCapacity = $true
                $t.PbiWorkspaceMap = @{ 'ws-f64' = @{ Name = 'Contoso Sales'; CapacityId = 'cap-1'; Sku = 'F64'; CapacityState = 'Active'; AllowsFreeViewers = $true; IsPpu = $false; IsTrial = $false; IsUnresolvedCapacity = $false; Type = 'Workspace'; IsShared = $true } }
            }
            if ($Truncated) { $t.PbiActivityComplete = $false; $t.PbiActivityDaysRead = 12 }
            $t.AvailableData = [string[]]@($t.AvailableData | Where-Object { $_ -notin $DropToken })
            return $t
        }
        # One seat through the real chain: the scenario's REAL Evaluate (via the engine), then the row Build-UserRow writes for what it returned.
        function script:New-GdUser {
            param([string]$Upn, [string[]]$Skus, [hashtable]$Ages, [ValidateSet('095', '176', '178')][string]$Scenario, [string[]]$DropToken = @(), [switch]$Truncated, [object[]]$ExtraRecs = @())
            $ctx = New-GdSeat -Upn $Upn -Skus $Skus -Ages $Ages
            $tenant = New-GdTenant -Upn $Upn -Pbi:($Scenario -ne '095') -DropToken $DropToken -Truncated:$Truncated
            $def = @($script:gdDefs | Where-Object { $_._SourceFile -like "*$Scenario-*" })
            $recs = @(Invoke-Scenarios -Scenarios $def -Context $ctx -TenantContext $tenant)
            if ($recs.Count -eq 0) { throw "$Upn : scenario $Scenario wrote no card" }
            $recs = @($recs) + @($ExtraRecs | Where-Object { $null -ne $_ })
            $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData @{}
            return [PSCustomObject]@{ Recs = $recs; Row = $row; Ctx = $ctx }
        }
        $tpSeat = @{ Skus = @('SPE_E3', 'Microsoft_Teams_Premium'); Part = 'Microsoft_Teams_Premium'; Scenario = '095' }
        $proSeat = @{ Skus = @('SPE_E3', 'POWER_BI_PRO'); Part = 'POWER_BI_PRO'; Scenario = '176' }
        $ppuSeat = @{ Skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER'); Part = 'PBI_PREMIUM_PER_USER'; Scenario = '178' }
        # One user per card form at the given age (days).
        $script:sgRows = @{}
        foreach ($age in @(5, 400)) {
            $kind = if ($age -eq 5) { 'held' } else { 'booked' }
            foreach ($seat in @($tpSeat, $proSeat, $ppuSeat)) {
                $name = "$($seat.Scenario)-$kind"
                $script:sgRows[$name] = (New-GdUser -Upn "$name@contoso.com" -Skus $seat.Skus -Ages @{ $seat.Part = $age } -Scenario $seat.Scenario)
            }
        }
        # The Savings-0 cards these scenarios wrote before the rule (mature licences): 095's activations-unavailable hedge and 176's truncated-log card.
        $script:sgRows['095-hedge'] = New-GdUser -Upn '095-hedge@contoso.com' -Skus @('SPE_E3', 'VISIOCLIENT') -Ages @{ VISIOCLIENT = 400 } -Scenario '095' -DropToken @('ActivationsData')
        $script:sgRows['176-hedge'] = New-GdUser -Upn '176-hedge@contoso.com' -Skus @('SPE_E3', 'POWER_BI_PRO') -Ages @{ POWER_BI_PRO = 400 } -Scenario '176' -Truncated
        # A finding of a later priority that books money on the same row, as a scenario after 095 would leave it.
        $stub = [Recommendation]::new()
        $stub.Tag = 'E3_TO_E1'; $stub.Category = 'E3 to E1 Review'; $stub.Priority = 255; $stub.Tier = 2; $stub.Confidence = 'Review'; $stub.Savings = [decimal]50; $stub.Text = 'stub'
        $script:sgRows['095-held-stub'] = New-GdUser -Upn '095-held-stub@contoso.com' -Skus $tpSeat.Skus -Ages @{ Microsoft_Teams_Premium = 5 } -Scenario '095' -ExtraRecs @($stub)
        $script:sgRows['095-hedge-stub'] = New-GdUser -Upn '095-hedge-stub@contoso.com' -Skus @('SPE_E3', 'VISIOCLIENT') -Ages @{ VISIOCLIENT = 400 } -Scenario '095' -DropToken @('ActivationsData') -ExtraRecs @($stub)
        $script:sgRows['176-held-stub'] = New-GdUser -Upn '176-held-stub@contoso.com' -Skus $proSeat.Skus -Ages @{ POWER_BI_PRO = 5 } -Scenario '176' -ExtraRecs @($stub)
        $script:sgRows['178-held-stub'] = New-GdUser -Upn '178-held-stub@contoso.com' -Skus $ppuSeat.Skus -Ages @{ PBI_PREMIUM_PER_USER = 5 } -Scenario '178' -ExtraRecs @($stub)
        $script:sgClean = New-MockUserRow -UPN 'clean@contoso.com' -Category 'No Findings' -AnnualCost 400 -Savings 0

        $script:sgAddOns = 'Unused Premium Add-Ons (Visio/Project/PBI/Audio Conf)'
        $script:sgPro = 'Power BI Pro Unused / Viewer on Capacity -> Fabric (Free)'
        $script:sgPpu = 'Power BI PPU Right-Sizing (unused, or no Premium Per User workspace used)'
        $script:sgProAnnual = [math]::Round((ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'POWER_BI_PRO')) * 12, 2)
        $script:sgPpuAnnual = [math]::Round((ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'PBI_PREMIUM_PER_USER')) * 12, 2)
        $script:sgTpAnnual = [math]::Round((ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'Microsoft_Teams_Premium')) * 12, 2)

        # The summary rows and the .txt lines of a set of users, in the invariant culture (the .txt formats every euro with the host's N2).
        function script:New-SgRun {
            param([string[]]$Keys, [string]$Stamp)
            $userRows = @(foreach ($key in $Keys) { $script:sgRows[$key].Row }) + @($script:sgClean)
            $originalCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
                $summary = Build-ExecutiveSummary -UserRows $userRows -SkuInventoryData @{}
                $path = Export-OptimizationSummaryText -UserRows $userRows -SummaryRows $summary -OutputFolder $TestDrive -Timestamp $Stamp
            }
            finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $originalCulture }
            return [PSCustomObject]@{ Summary = $summary; Lines = @(Get-Content -LiteralPath $path -Encoding UTF8) }
        }
        function script:Get-SgRow {
            param($Run, [string]$Tier, [string]$Category)
            $found = @($Run.Summary | Where-Object { $_.Tier -eq $Tier -and $_.Category -ceq $Category })
            if ($found.Count -ne 1) { throw "expected one summary row '$Tier / $Category', found $($found.Count)" }
            return $found[0]
        }
        function script:Get-SgHeadline {
            param($Run)
            $found = @($Run.Summary | Where-Object { $_.Category -ceq 'Estimated Optimization Potential' })
            if ($found.Count -ne 1) { throw "expected one headline row, found $($found.Count)" }
            return $found[0]
        }
        function script:Get-SgLines {
            param($Run, [string]$Pattern)
            return , @($Run.Lines | Where-Object { $_ -match $Pattern })
        }
        $script:sgHeld = New-SgRun -Keys @('095-held', '176-held', '178-held') -Stamp 'SGHELD'
        $script:sgBooked = New-SgRun -Keys @('095-booked', '176-booked', '178-booked') -Stamp 'SGBOOKED'
        $script:sgMixed = New-SgRun -Keys @('095-held', '176-held', '178-held', '095-booked', '176-booked', '178-booked') -Stamp 'SGMIXED'
        $script:sgHedge = New-SgRun -Keys @('095-hedge', '176-hedge') -Stamp 'SGHEDGE'
    }

    It 'the harness: each user wrote the card it is named for -- held back at Savings 0 and the control booking -- and the hedge users book nothing (non-vacuity of every pin below)' {
        foreach ($case in @(
                @{ Key = '095-held'; Tag = 'INACTIVE_ADDON'; Held = $true }
                @{ Key = '176-held'; Tag = 'PBI_SHELFWARE'; Held = $true }
                @{ Key = '178-held'; Tag = 'PBI_PPU_SHELFWARE'; Held = $true }
                @{ Key = '095-booked'; Tag = 'INACTIVE_ADDON'; Held = $false }
                @{ Key = '176-booked'; Tag = 'PBI_SHELFWARE'; Held = $false }
                @{ Key = '178-booked'; Tag = 'PBI_PPU_SHELFWARE'; Held = $false })) {
            $user = $script:sgRows[$case.Key]
            @($user.Recs).Count | Should -Be 1 -Because "$($case.Key) : one card"
            $user.Recs[0].Tag | Should -BeExactly $case.Tag
            $user.Recs[0].Savings | Should -BeOfType ([decimal])
            $user.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            if ($case.Held) {
                $user.Recs[0].Metadata['GraceDeferred'] | Should -Be $true -Because "$($case.Key) : held back"
                $user.Recs[0].Savings | Should -Be 0
                $user.Row.'Estimated Annual Savings (EUR)' | Should -Be 0
            } else {
                $user.Recs[0].Metadata.ContainsKey('GraceDeferred') | Should -BeFalse -Because "$($case.Key) : the control is not held back"
                $user.Recs[0].Savings | Should -BeGreaterThan 0
            }
        }
        foreach ($key in @('095-hedge', '176-hedge')) {
            $script:sgRows[$key].Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $script:sgRows[$key].Row.'Estimated Annual Savings (EUR)' | Should -Be 0 -Because "$key : the existing Savings-0 card"
            $script:sgRows[$key].Recs[0].Metadata.ContainsKey('GraceDeferred') | Should -BeFalse
        }
    }

    # 2026-11-09: the add-ons row sits in the Tier 2 section (095's card is Tier 2) and, like every partition row, prints a
    # MEASURED 0.00 when its own accounts booked nothing (a held-back or hedged card) -- the old row-specific blank at zero
    # is gone; blank now means "the row's accounts book their money elsewhere".
    It 'CONTROL: the same three users with the licence 400 days old book the three figures, in the three rows and in the headline' {
        (Get-SgRow $script:sgBooked 'Tier 2' $script:sgAddOns).'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        (Get-SgRow $script:sgBooked 'Tier 2' $script:sgAddOns).'Annual Amount (EUR)' | Should -Be $script:sgTpAnnual
        (Get-SgRow $script:sgBooked 'Tier 2' $script:sgPro).'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        (Get-SgRow $script:sgBooked 'Tier 2' $script:sgPro).'Annual Amount (EUR)' | Should -Be $script:sgProAnnual
        (Get-SgRow $script:sgBooked 'Tier 2' $script:sgPpu).'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        (Get-SgRow $script:sgBooked 'Tier 2' $script:sgPpu).'Annual Amount (EUR)' | Should -Be $script:sgPpuAnnual
        (Get-SgHeadline $script:sgBooked).'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        (Get-SgHeadline $script:sgBooked).'Annual Amount (EUR)' | Should -Be ($script:sgTpAnnual + $script:sgProAnnual + $script:sgPpuAnnual) -Because 'the headline is the sum of the three booked figures'
    }

    It 'users with held-back cards add 0 to the Unused Premium Add-Ons amount and to the two Power BI amounts (a typed 0.00 on all three since 2026-11-09) and to the headline' {
        $addOns = (Get-SgRow $script:sgHeld 'Tier 2' $script:sgAddOns).'Annual Amount (EUR)'
        $addOns | Should -BeOfType ([decimal]) -Because 'the held-back card is the row''s own primary and booked nothing: a measured zero, like the two Power BI rows'
        $addOns | Should -Be 0
        (Get-SgRow $script:sgHeld 'Tier 1' 'TIER 1 SUBTOTAL').'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        (Get-SgRow $script:sgHeld 'Tier 1' 'TIER 1 SUBTOTAL').'Annual Amount (EUR)' | Should -Be 0
        (Get-SgRow $script:sgHeld 'Tier 2' $script:sgPro).'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        (Get-SgRow $script:sgHeld 'Tier 2' $script:sgPro).'Annual Amount (EUR)' | Should -Be 0
        (Get-SgRow $script:sgHeld 'Tier 2' $script:sgPpu).'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        (Get-SgRow $script:sgHeld 'Tier 2' $script:sgPpu).'Annual Amount (EUR)' | Should -Be 0
        (Get-SgRow $script:sgHeld 'Tier 2' 'TIER 2 SUBTOTAL').'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        (Get-SgRow $script:sgHeld 'Tier 2' 'TIER 2 SUBTOTAL').'Annual Amount (EUR)' | Should -Be 0
        (Get-SgHeadline $script:sgHeld).'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        (Get-SgHeadline $script:sgHeld).'Annual Amount (EUR)' | Should -Be 0 -Because 'a tenant whose only findings are held back shows no saving'
    }

    It 'beside booked users the held-back ones change no amount and not the headline: the mixed tenant shows exactly the booked tenant''s figures' {
        foreach ($case in @(@{ Tier = 'Tier 2'; Category = $script:sgAddOns }, @{ Tier = 'Tier 2'; Category = $script:sgPro }, @{ Tier = 'Tier 2'; Category = $script:sgPpu },
                @{ Tier = 'Tier 1'; Category = 'TIER 1 SUBTOTAL' }, @{ Tier = 'Tier 2'; Category = 'TIER 2 SUBTOTAL' })) {
            $mixed = (Get-SgRow $script:sgMixed $case.Tier $case.Category).'Annual Amount (EUR)'
            $booked = (Get-SgRow $script:sgBooked $case.Tier $case.Category).'Annual Amount (EUR)'
            $mixed | Should -BeOfType ([decimal]) -Because "$($case.Category) : present and typed"
            $mixed | Should -Be $booked -Because "$($case.Category) : the held-back users add nothing"
            # Since 2026-11-08 the subtotals follow each card's own tier, and since 2026-11-09 so do the display rows:
            # 095's INACTIVE_ADDON card is Tier 2, so the 'Unused Premium Add-Ons' row sits in the Tier 2 section and
            # TIER 1 SUBTOTAL is 0 on both tenants here. The non-vacuity check holds for the four rows that carry money;
            # the Tier 1 subtotal is pinned equal (0 = 0) and typed.
            if ($case.Category -ne 'TIER 1 SUBTOTAL') {
                $mixed | Should -BeGreaterThan 0 -Because "$($case.Category) : non-vacuity, there is a booked figure to add to"
            } else {
                $booked | Should -Be 0 -Because 'all three cards are Tier 2, so no Tier 1 money exists on the booked tenant either'
            }
        }
        (Get-SgRow $script:sgMixed 'Tier 2' 'TIER 2 SUBTOTAL').'Annual Amount (EUR)' | Should -Be ($script:sgTpAnnual + $script:sgProAnnual + $script:sgPpuAnnual) -Because 'the three Tier-2 cards'' money is the whole Tier 2 subtotal'
        (Get-SgHeadline $script:sgMixed).'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        (Get-SgHeadline $script:sgMixed).'Annual Amount (EUR)' | Should -Be (Get-SgHeadline $script:sgBooked).'Annual Amount (EUR)'
    }

    It 'OWNER RULING 2026-11-07: the COUNT columns count tags, so a held-back user stays counted as a review, its card books EUR 0 -- like the Savings-0 cards these scenarios already wrote (095''s activations-unavailable hedge, 176''s truncated-log card)' {
        # held back only: one user in each row, no amount
        [int](Get-SgRow $script:sgHeld 'Tier 2' $script:sgAddOns).Users | Should -Be 1
        [int](Get-SgRow $script:sgHeld 'Tier 2' $script:sgPro).Users | Should -Be 1
        [int](Get-SgRow $script:sgHeld 'Tier 2' $script:sgPpu).Users | Should -Be 1
        # beside the booked users: counted too (two users in each row, one amount)
        [int](Get-SgRow $script:sgMixed 'Tier 2' $script:sgAddOns).Users | Should -Be 2
        [int](Get-SgRow $script:sgMixed 'Tier 2' $script:sgPro).Users | Should -Be 2
        [int](Get-SgRow $script:sgMixed 'Tier 2' $script:sgPpu).Users | Should -Be 2
        # the Product rows (count-only by decision D7) count them as well
        [int](Get-SgRow $script:sgHeld 'Product' 'Power BI Pro Unused (no activity recorded in the collected log)').Users | Should -Be 1
        [int](Get-SgRow $script:sgHeld 'Product' 'Power BI PPU Unused (no activity recorded in the collected log)').Users | Should -Be 1
        # the existing Savings-0 cards are counted the same way, in the same rows, with the same blank or typed zero
        [int](Get-SgRow $script:sgHedge 'Tier 2' $script:sgAddOns).Users | Should -Be 1 -Because 'the activations-unavailable hedge is counted in the same row'
        (Get-SgRow $script:sgHedge 'Tier 2' $script:sgAddOns).'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        (Get-SgRow $script:sgHedge 'Tier 2' $script:sgAddOns).'Annual Amount (EUR)' | Should -Be 0 -Because 'and shows the same measured zero (2026-11-09: one rule for every partition row)'
        [int](Get-SgRow $script:sgHedge 'Tier 2' $script:sgPro).Users | Should -Be 1 -Because 'the truncated-log card is counted in the same row'
        (Get-SgRow $script:sgHedge 'Tier 2' $script:sgPro).'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        (Get-SgRow $script:sgHedge 'Tier 2' $script:sgPro).'Annual Amount (EUR)' | Should -Be 0 -Because 'and shows the same typed zero'
    }

    It 'OWNER RULING 2026-11-07: a held-back card stays counted as a review while its final row and the executive summary book zero' {
        # (a) the review COUNT counts the held-back user: 095 in the add-ons row, 176 and 178 in their own rows (one user each, held-back-only tenant)
        [int](Get-SgRow $script:sgHeld 'Tier 2' $script:sgAddOns).Users | Should -Be 1 -Because '095 held back: counted as a review'
        [int](Get-SgRow $script:sgHeld 'Tier 2' $script:sgPro).Users | Should -Be 1 -Because '176 held back: counted as a review'
        [int](Get-SgRow $script:sgHeld 'Tier 2' $script:sgPpu).Users | Should -Be 1 -Because '178 held back: counted as a review'
        [int](Get-SgRow $script:sgHeld 'Product' 'Power BI PPU Unused (no activity recorded in the collected log)').Users | Should -Be 1 -Because '178 held back: counted in the Product row'
        # (b) the final row of each held-back user books a typed zero, and the card behind it is held back at Savings 0
        foreach ($key in @('095-held', '176-held', '178-held')) {
            $script:sgRows[$key].Recs[0].Metadata['GraceDeferred'] | Should -Be $true -Because "$key : non-vacuity, the card is held back"
            $script:sgRows[$key].Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal]) -Because "$key : present and typed"
            $script:sgRows[$key].Row.'Estimated Annual Savings (EUR)' | Should -Be 0 -Because "$key : the held-back card books EUR 0"
        }
        # (c) the executive summary headline is a typed zero for the held-back-only tenant, with the three users counted in the review rows above
        (Get-SgHeadline $script:sgHeld).'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        (Get-SgHeadline $script:sgHeld).'Annual Amount (EUR)' | Should -Be 0 -Because 'a tenant whose only findings are held back shows no saving'
    }

    It 'OWNER RULING 2026-11-07: a held-back user stays counted as a review, its card books EUR 0 -- a held-back card that is its row''s primary finding carries the row''s other euros under Unused Premium Add-Ons -- exactly as the Savings-0 hedge does (the Tier 1 amount follows the user''s primary category, and the .txt says so)' {
        $held = New-SgRun -Keys @('095-held-stub') -Stamp 'SGSTUBHELD'
        $hedge = New-SgRun -Keys @('095-hedge-stub') -Stamp 'SGSTUBHEDGE'
        foreach ($key in @('095-held-stub', '095-hedge-stub')) {
            $script:sgRows[$key].Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $script:sgRows[$key].Row.'Estimated Annual Savings (EUR)' | Should -Be 50 -Because "$key : only the other finding books"
            $script:sgRows[$key].Row.'Assessment Category' | Should -BeExactly 'Shelfware' -Because "$key : the Savings-0 add-on card is the primary finding (priority 95 against 255)"
        }
        (Get-SgRow $held 'Tier 2' $script:sgAddOns).'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        (Get-SgRow $held 'Tier 2' $script:sgAddOns).'Annual Amount (EUR)' | Should -Be 50
        (Get-SgRow $held 'Tier 2' $script:sgAddOns).'Annual Amount (EUR)' | Should -Be (Get-SgRow $hedge 'Tier 2' $script:sgAddOns).'Annual Amount (EUR)' -Because 'the same as the hedge card'
        [int](Get-SgRow $held 'Tier 2' $script:sgAddOns).Users | Should -Be ([int](Get-SgRow $hedge 'Tier 2' $script:sgAddOns).Users)
        (Get-SgHeadline $held).'Annual Amount (EUR)' | Should -Be 50 -Because 'the headline books the other finding once'
        (Get-SgHeadline $held).'Annual Amount (EUR)' | Should -Be (Get-SgHeadline $hedge).'Annual Amount (EUR)'
    }

    It 'a held-back Power BI card beside another finding that books money: each Power BI row books its primary account''s booked saving (the other finding''s 50, once), and the E3 to E1 view shows the slices (owner decision 2026-11-09, D-1)' {
        $run = New-SgRun -Keys @('176-held-stub', '178-held-stub') -Stamp 'SGSLICE'
        foreach ($key in @('176-held-stub', '178-held-stub')) {
            $script:sgRows[$key].Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $script:sgRows[$key].Row.'Estimated Annual Savings (EUR)' | Should -Be 50 -Because "$key : only the other finding books"
            $script:sgRows[$key].Row.'Savings Breakdown' | Should -BeExactly 'E3_TO_E1=50.00' -Because "$key : the held-back card has no slice"
        }
        # The held-back card is still the row's primary (a savings route), so the row is a partition row and books the
        # account's whole saving: the 50 the E3 to E1 card earned on it. Each euro appears once in the two sections' rows
        # (the E3 to E1 row after the subtotal is a non-additive view of the same slices).
        $pro = Get-SgRow $run 'Tier 2' $script:sgPro
        $pro.'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        $pro.'Annual Amount (EUR)' | Should -Be 50 -Because 'the Power BI Pro row books its primary account''s saving, the 50 a co-fired card earned (partition rule)'
        [int]$pro.Users | Should -Be 1
        $ppu = Get-SgRow $run 'Tier 2' $script:sgPpu
        $ppu.'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        $ppu.'Annual Amount (EUR)' | Should -Be 50 -Because 'and so does the Premium Per User row'
        [int]$ppu.Users | Should -Be 1
        $other = Get-SgRow $run 'Tier 2 view' 'E3 to E1 (no desktop app use, mailbox <50 GB)'
        $other.'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        $other.'Annual Amount (EUR)' | Should -Be 100 -Because 'the view shows the E3_TO_E1 slices of both accounts; it is outside the additive rows'
        (Get-SgRow $run 'Tier 2' 'TIER 2 SUBTOTAL').'Annual Amount (EUR)' | Should -Be 100 -Because 'the two partition rows add up to the subtotal; the view is not added'
        (Get-SgHeadline $run).'Annual Amount (EUR)' | Should -Be 100 -Because 'once, in the headline'
        $euro = [string][char]0x20AC
        (Get-SgLines $run '^\s+Power BI Pro unused / viewer on capacity\s+:')[0] | Should -Match ":\s+$([regex]::Escape($euro))50\.00\s+\(1 accounts\)"
        (Get-SgLines $run '^\s+Power BI PPU right-sizing \(unused / no PPU work\)\s+:')[0] | Should -Match ":\s+$([regex]::Escape($euro))50\.00\s+\(1 accounts\)"
    }

    It 'the .txt twin agrees: held-back users print a zero amount (or the count-only line) and count one user in each line, beside booked users it prints the booked amounts and counts both, and the headline is the same as the CSV''s' {
        $euro = [string][char]0x20AC
        # held back only
        (Get-SgLines $script:sgHeld '^\s+Estimated Optimization Potential\s+:').Count | Should -Be 1
        (Get-SgLines $script:sgHeld '^\s+Estimated Optimization Potential\s+:')[0] | Should -Match ":\s+$([regex]::Escape($euro))0\.00\s+\(0%"
        # The TIER list line (the first match) prints the exec row: a measured 0.00 and the count. The Identified-waste list
        # keeps its own count-only wording for the add-ons at zero, so only the first line is pinned to the row format.
        $addOnLines = Get-SgLines $script:sgHeld '^\s+Unused premium add-ons\s+:'
        $addOnLines.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the line is there'
        $addOnLines[0] | Should -Match ":\s+$([regex]::Escape($euro))0\.00\s+\(1 accounts\)" -Because 'the held-back card is the row''s own primary: a measured zero (2026-11-09)'
        $proLine = Get-SgLines $script:sgHeld '^\s+Power BI Pro unused / viewer on capacity\s+:'
        $proLine.Count | Should -Be 1
        $proLine[0] | Should -Match ":\s+$([regex]::Escape($euro))0\.00\s+\(1 accounts\)"
        $ppuLine = Get-SgLines $script:sgHeld '^\s+Power BI PPU right-sizing \(unused / no PPU work\)\s+:'
        $ppuLine.Count | Should -Be 1
        $ppuLine[0] | Should -Match ":\s+$([regex]::Escape($euro))0\.00\s+\(1 accounts\)"
        # beside the booked users
        (Get-SgLines $script:sgMixed '^\s+Estimated Optimization Potential\s+:')[0] | Should -Match ":\s+$([regex]::Escape($euro))$(($script:sgTpAnnual + $script:sgProAnnual + $script:sgPpuAnnual).ToString('N2', [System.Globalization.CultureInfo]::InvariantCulture))\s+\("
        (Get-SgLines $script:sgMixed '^\s+Unused premium add-ons\s+:')[0] | Should -Match ":\s+$([regex]::Escape($euro))$($script:sgTpAnnual.ToString('N2', [System.Globalization.CultureInfo]::InvariantCulture))\s+\(2 accounts\)"
        (Get-SgLines $script:sgMixed '^\s+Power BI Pro unused / viewer on capacity\s+:')[0] | Should -Match ":\s+$([regex]::Escape($euro))$($script:sgProAnnual.ToString('N2', [System.Globalization.CultureInfo]::InvariantCulture))\s+\(2 accounts\)"
        (Get-SgLines $script:sgMixed '^\s+Power BI PPU right-sizing \(unused / no PPU work\)\s+:')[0] | Should -Match ":\s+$([regex]::Escape($euro))$($script:sgPpuAnnual.ToString('N2', [System.Globalization.CultureInfo]::InvariantCulture))\s+\(2 accounts\)"
        # the CSV and the .txt print the same headline
        $csvHeadline = (Get-SgHeadline $script:sgMixed).'Annual Amount (EUR)'
        (Get-SgLines $script:sgMixed '^\s+Estimated Optimization Potential\s+:')[0] | Should -Match ([regex]::Escape($csvHeadline.ToString('N2', [System.Globalization.CultureInfo]::InvariantCulture)))
    }
}

# ════════════════════════════════════════════════════════════════
# The Tier 1 / Tier 2 subtotals follow the cards (2026-11-08)
# ════════════════════════════════════════════════════════════════
# The owner's run of 2026-11-08 (dev tenant, aggregates only): TIER 2 SUBTOTAL 1,324.80 with every
# Tier 2 line at 0,00 or blank. The 1,324.80 was two 'Dormant Admin Review' rows at 662.40 each --
# 040's DORMANT_ADMIN card, Tier 1 and the admin's whole licence -- whose category was missing from
# all three copies of the Tier 1 list, so the euros fell into the Tier 2 residual with no line naming
# them. The same run booked 020's Defender for Office 365 swap (Tier 2, 641.64 on a 662.40 licence)
# inside TIER 1 SUBTOTAL and under the Tier 1 "no license needed" line. Amounts below are the run's.
Describe 'Tier subtotals follow each account card''s own tier -- owner decision 2026-11-08' {

    BeforeAll {
        function script:New-TierRow {
            param([string]$UPN, [string]$Category, [decimal]$Cost, [decimal]$Savings, [string]$Tags, [string]$Breakdown, [string]$Tier)
            New-MockUserRow -UPN $UPN -Category $Category -AnnualCost $Cost -Savings $Savings -Tags $Tags -Breakdown $Breakdown -Tier $Tier
        }
        function script:Get-TierLine {
            param($Rows, [string]$Tier, [string]$CategoryLike)
            @($Rows | Where-Object { $_.Tier -eq $Tier -and $_.Category -like $CategoryLike })
        }
        function script:Get-TierAmount {
            param($Row)
            if ($null -eq $Row -or "$($Row.'Annual Amount (EUR)')" -eq '') { return [decimal]0 }
            (ConvertTo-StableDecimal $Row.'Annual Amount (EUR)')
        }
        # The four figures the reconciliation is made of, read off the exec rows.
        function script:Get-Subtotals {
            param($Sum)
            $other = Get-TierLine $Sum 'Other' 'OTHER SAVINGS*'
            @{
                T1       = Get-TierAmount (Get-TierLine $Sum 'Tier 1' 'TIER 1 SUBTOTAL')[0]
                T2       = Get-TierAmount (Get-TierLine $Sum 'Tier 2' 'TIER 2 SUBTOTAL')[0]
                Other    = $(if ($other.Count -gt 0) { Get-TierAmount $other[0] } else { [decimal]0 })
                Headline = Get-TierAmount (Get-TierLine $Sum 'Overview' 'Estimated Optimization Potential')[0]
            }
        }
        # A .txt money cell in any culture: '1.324,80' / '1,324.80' -> 1324.80 (always two decimals).
        function script:ConvertFrom-TxtAmount {
            param([string]$Text)
            $digits = $Text -replace '[^\d]', ''
            if ($digits -eq '') { throw "no amount in '$Text'" }
            (ConvertTo-StableDecimal $digits) / 100
        }
        function script:Get-TxtAmount {
            param([string]$Content, [string]$LabelRegex)
            $m = [regex]::Match($Content, '(?m)^\s*' + $LabelRegex + '\s*:\s*\S([\d.,]+)')
            if (-not $m.Success) { throw "line '$LabelRegex' not found" }
            ConvertFrom-TxtAmount $m.Groups[1].Value
        }

        # (a) The 2026-11-08 run's shape: two dormant admins (Tier 1, 662.40 each) and one Tier 2 control.
        $script:dar = @(
            (New-TierRow -UPN 'adm1@c.com' -Category 'Dormant Admin Review' -Cost 662.40 -Savings 662.40 -Tags 'DORMANT_ADMIN' -Breakdown 'DORMANT_ADMIN=662.40' -Tier '1')
            (New-TierRow -UPN 'adm2@c.com' -Category 'Dormant Admin Review' -Cost 662.40 -Savings 662.40 -Tags 'DORMANT_ADMIN' -Breakdown 'DORMANT_ADMIN=662.40' -Tier '1')
            (New-TierRow -UPN 'exo@c.com'  -Category 'EXO Right-Sizing'     -Cost 300    -Savings 100    -Tags 'EXO_RIGHTSIZE' -Breakdown 'EXO_RIGHTSIZE=100.00' -Tier '2')
        )
        $script:darSum = Build-ExecutiveSummary -UserRows $script:dar -SkuInventoryData @{}

        # (b) 020's two booking arms: the Defender swap (Tier 2, 641.64) and a removal (Tier 1, 104).
        $script:smx = @(
            (New-TierRow -UPN 'swap@c.com'   -Category 'Shared Mailbox' -Cost 662.40 -Savings 641.64 -Tags 'SHARED_MAILBOX' -Breakdown 'SHARED_MAILBOX=641.64' -Tier '2')
            (New-TierRow -UPN 'remove@c.com' -Category 'Shared Mailbox' -Cost 104    -Savings 104    -Tags 'SHARED_MAILBOX' -Breakdown 'SHARED_MAILBOX=104.00' -Tier '1')
        )
        $script:smxSum = Build-ExecutiveSummary -UserRows $script:smx -SkuInventoryData @{}

        # (c) The five categories whose cards carry BOTH tiers, each once at Tier 1 (the control the
        # old category list got right) and once at Tier 2 (the card the list booked as Tier 1), plus an
        # ordinary Tier 1 and an ordinary Tier 2 row. On the category convention TIER 1 SUBTOTAL read
        # every old-list row, 2,409.04, and TIER 2 SUBTOTAL only the Exchange right-size, 100.
        $script:mixed = @(
            (New-TierRow -UPN 'tss1@c.com' -Category 'Teams Standalone Shelfware' -Cost 88.80  -Savings 88.80  -Tags 'TEAMS_STANDALONE_SHELFWARE' -Breakdown 'TEAMS_STANDALONE_SHELFWARE=88.80' -Tier '1')
            (New-TierRow -UPN 'tss2@c.com' -Category 'Teams Standalone Shelfware' -Cost 400    -Savings 54.96  -Tags 'TEAMS_STANDALONE_SHELFWARE' -Breakdown 'TEAMS_STANDALONE_SHELFWARE=54.96' -Tier '2')
            (New-TierRow -UPN 'dis1@c.com' -Category 'Disabled Account'           -Cost 300    -Savings 300    -Tags 'DISABLED_ACCOUNT' -Breakdown 'DISABLED_ACCOUNT=300.00' -Tier '1')
            (New-TierRow -UPN 'dis2@c.com' -Category 'Disabled Account'           -Cost 300    -Savings 279.24 -Tags 'DISABLED_ACCOUNT' -Breakdown 'DISABLED_ACCOUNT=279.24' -Tier '2')
            (New-TierRow -UPN 'smc1@c.com' -Category 'Shared Mailbox Candidate'   -Cost 104    -Savings 104    -Tags 'SHARED_MBX_CANDIDATE' -Breakdown 'SHARED_MBX_CANDIDATE=104.00' -Tier '1')
            (New-TierRow -UPN 'smc2@c.com' -Category 'Shared Mailbox Candidate'   -Cost 104    -Savings 83.24  -Tags 'SHARED_MBX_CANDIDATE' -Breakdown 'SHARED_MBX_CANDIDATE=83.24' -Tier '2')
            (New-TierRow -UPN 'noa1@c.com' -Category 'No Activity'                -Cost 500    -Savings 500    -Tags 'NO_ACTIVITY' -Breakdown 'NO_ACTIVITY=500.00' -Tier '1')
            (New-TierRow -UPN 'noa2@c.com' -Category 'No Activity'                -Cost 900    -Savings 452.40 -Tags 'NO_ACTIVITY' -Breakdown 'NO_ACTIVITY=452.40' -Tier '2')
            (New-TierRow -UPN 'nhp1@c.com' -Category 'Non-Human Account Review'   -Cost 195.36 -Savings 146.40 -Tags 'NON_HUMAN_PREMIUM' -Breakdown 'NON_HUMAN_PREMIUM=146.40' -Tier '2')
            (New-TierRow -UPN 'ord1@c.com' -Category 'Dormant'                    -Cost 400    -Savings 400    -Tags 'DORMANT' -Breakdown 'DORMANT=400.00' -Tier '1')
            (New-TierRow -UPN 'ord2@c.com' -Category 'EXO Right-Sizing'           -Cost 300    -Savings 100    -Tags 'EXO_RIGHTSIZE' -Breakdown 'EXO_RIGHTSIZE=100.00' -Tier '2')
        )
        $script:mixedSum = Build-ExecutiveSummary -UserRows $script:mixed -SkuInventoryData @{}
    }

    It 'books the Dormant Admin Review rows in TIER 1 SUBTOTAL under a named Tier 1 line, and the Tier 2 residual holds only what a Tier 2 line names' {
        $t1 = Get-TierLine $script:darSum 'Tier 1' 'TIER 1 SUBTOTAL'
        $t2 = Get-TierLine $script:darSum 'Tier 2' 'TIER 2 SUBTOTAL'
        $line = Get-TierLine $script:darSum 'Tier 1' 'Dormant Admin Review*'
        $exo = Get-TierLine $script:darSum 'Tier 2' 'Exchange Plan 2 to Plan 1*'
        $t1.Count | Should -Be 1
        $t2.Count | Should -Be 1
        $line.Count | Should -Be 1 -Because 'PR #400 gave the category its own Tier 1 line; it stays'
        $line[0].Users | Should -Be 2
        (Get-TierAmount $line[0]) | Should -Be (1324.8d)
        (Get-TierAmount $t1[0]) | Should -Be (1324.8d) -Because '040 books DORMANT_ADMIN at Tier 1 with the admin''s whole licence, and the rows say Tier 1'
        (Get-TierAmount $t2[0]) | Should -Be ([decimal]100) -Because 'the residual holds only the right-sizing the Exchange line names'
        (Get-TierAmount $t2[0]) | Should -Be (Get-TierAmount $exo[0]) -Because 'every euro in TIER 2 SUBTOTAL here has a Tier 2 line that names it'
    }

    It 'keeps Tier 1 + Tier 2 + Other equal to the headline' {
        foreach ($sum in @($script:darSum, $script:smxSum, $script:mixedSum)) {
            $s = Get-Subtotals $sum
            ($s.T1 + $s.T2 + $s.Other) | Should -Be $s.Headline -Because 'every booked euro belongs to exactly one subtotal and the total does not move'
        }
        (Get-Subtotals $script:darSum).Headline | Should -Be (1424.8d)
        (Get-Subtotals $script:mixedSum).Headline | Should -Be (2509.04d)
    }

    It 'books each of the five mixed-tier categories by the row''s own tier, beside the ordinary Tier 1 and Tier 2 controls' {
        $s = Get-Subtotals $script:mixedSum
        $s.T1 | Should -Be (1392.8d) -Because 'the five Tier-1 controls (88.80 + 300 + 104 + 500) and the Dormant row (400); on the category convention it read 2,409.04'
        $s.T2 | Should -Be (1116.24d) -Because 'the five Tier-2 cards (54.96 + 279.24 + 83.24 + 452.40 + 146.40) and the Exchange right-size (100); on the category convention it read 100'
        $s.Other | Should -Be ([decimal]0) -Because 'no Tier-3 row here'
    }

    It 'books 020''s Defender swap in TIER 2 SUBTOTAL under its own Tier 2 line, and the Tier 1 "no license needed" line keeps only the removal' {
        $s = Get-Subtotals $script:smxSum
        $s.T1 | Should -Be ([decimal]104) -Because 'only the removal row says Tier 1'
        $s.T2 | Should -Be (641.64d) -Because 'the swap row says Tier 2'
        $remove = Get-TierLine $script:smxSum 'Tier 1' 'Shared Mailbox (no license needed*'
        $remove.Count | Should -Be 1
        $remove[0].Users | Should -Be 1 -Because 'the swap keeps a licence, so it is not "no license needed"'
        (Get-TierAmount $remove[0]) | Should -Be ([decimal]104)
        $swap = Get-TierLine $script:smxSum 'Tier 2' 'Shared Mailbox to Defender for Office 365 P1 add-on*'
        $swap.Count | Should -Be 1
        $swap[0].Users | Should -Be 1
        (Get-TierAmount $swap[0]) | Should -Be (641.64d)
        (Get-TierAmount $swap[0]) | Should -Be $s.T2 -Because 'the swap line names every euro the residual holds here'
        $s.Other | Should -Be ([decimal]0)
    }

    It 'books a Shared Mailbox row by its tier even when the swap display predicate does not match it (the PR #400 exception is gone)' {
        # A retained mailbox whose euros are 025's downgrade, at Tier 2: PR #400 kept it in Tier 1 by the
        # category convention; now its tier decides. The swap DISPLAY line still does not count it (it is
        # not a swap), and a Tier-2 row with no money changes nothing.
        $retain = New-TierRow -UPN 'ret@c.com' -Category 'Shared Mailbox' -Cost 195.36 -Savings 146.40 -Tags 'SHARED_MAILBOX_RETAIN; NON_HUMAN_PREMIUM' -Breakdown 'NON_HUMAN_PREMIUM=146.40' -Tier '2'
        $both = New-TierRow -UPN 'both@c.com' -Category 'Shared Mailbox' -Cost 104 -Savings 0 -Tags 'SHARED_MAILBOX; SHARED_MAILBOX_RETAIN' -Breakdown '' -Tier '2'
        $remove = New-TierRow -UPN 'rm@c.com' -Category 'Shared Mailbox' -Cost 104 -Savings 104 -Tags 'SHARED_MAILBOX' -Breakdown 'SHARED_MAILBOX=104.00' -Tier '1'
        $sum = Build-ExecutiveSummary -UserRows @($retain, $both, $remove) -SkuInventoryData @{}
        $s = Get-Subtotals $sum
        $s.T1 | Should -Be ([decimal]104) -Because 'on the category convention it read 250.40'
        $s.T2 | Should -Be (146.4d) -Because 'the retained mailbox''s row says Tier 2'
        (Get-TierLine $sum 'Tier 2' 'Shared Mailbox to Defender*')[0].Users | Should -Be 0 -Because 'a retain row is not a swap, whatever its tier'
        $removeLine = (Get-TierLine $sum 'Tier 1' 'Shared Mailbox (no license needed*')[0]
        $removeLine.Users | Should -Be 1
        (Get-TierAmount $removeLine) | Should -Be ([decimal]104)
    }

    It 'puts a Tier 3 row''s money in the OTHER SAVINGS row and in neither subtotal, on the CSV and in the .txt' {
        $rows = @(
            (New-TierRow -UPN 'sg@c.com' -Category 'Security Gap' -Cost 150 -Savings 70  -Tags 'SECURITY_GAP; BIZ_DOWNGRADE' -Breakdown 'BIZ_DOWNGRADE=70.00' -Tier '3')
            (New-TierRow -UPN 'd1@c.com' -Category 'Dormant'      -Cost 104 -Savings 104 -Tags 'DORMANT' -Breakdown 'DORMANT=104.00' -Tier '1')
            (New-TierRow -UPN 'x1@c.com' -Category 'EXO Right-Sizing' -Cost 300 -Savings 100 -Tags 'EXO_RIGHTSIZE' -Breakdown 'EXO_RIGHTSIZE=100.00' -Tier '2')
        )
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $s = Get-Subtotals $sum
        $s.T1 | Should -Be ([decimal]104)
        $s.T2 | Should -Be ([decimal]100) -Because 'a compliance card''s secondary euros are not a Tier 2 saving of that account'
        $s.Other | Should -Be ([decimal]70) -Because 'the Tier-3 row''s euros are the reconciliation row, named'
        $s.Headline | Should -Be ([decimal]274)
        # 2026-11-09: the Tier 3 groups print by category under Tier 'Other', before the total they add up to.
        $sgRow = Get-TierLine $sum 'Other' 'Security Gap'
        $sgRow.Count | Should -Be 1
        (Get-TierAmount $sgRow[0]) | Should -Be ([decimal]70)
        $sgRow[0].Users | Should -Be 1
        $txt = Get-Content (Export-OptimizationSummaryText -UserRows $rows -SummaryRows $sum -OutputFolder $TestDrive -Timestamp 'TIERT3') -Raw
        (Get-TxtAmount $txt 'Tier 1 Subtotal') | Should -Be ([decimal]104)
        (Get-TxtAmount $txt 'Tier 2 Subtotal') | Should -Be ([decimal]100)
        (Get-TxtAmount $txt 'Other savings \(Tier-3-primary users'' secondary reclaim\)') | Should -Be ([decimal]70)
    }

    It 'refuses a money-bearing row whose tier is blank, invalid or absent, naming the category and count and never the account' {
        $blank = New-TierRow -UPN 'blank@c.com' -Category 'Dormant Admin Review' -Cost 662.40 -Savings 662.40 -Tags 'DORMANT_ADMIN' -Breakdown 'DORMANT_ADMIN=662.40' -Tier ''
        $ok    = New-TierRow -UPN 'ok@c.com' -Category 'Dormant' -Cost 400 -Savings 400 -Tags 'DORMANT' -Breakdown 'DORMANT=400.00' -Tier '1'
        $err = $null
        try { Build-ExecutiveSummary -UserRows @($ok, $blank) -SkuInventoryData @{} | Out-Null } catch { $err = $_ }
        $err | Should -Not -BeNullOrEmpty -Because 'a money row with no tier cannot be placed, and the category must not be used to guess'
        $err.Exception.Message | Should -Match 'Dormant Admin Review \[tier \(blank\)\] x1'
        $err.Exception.Message | Should -Not -Match 'blank@c\.com' -Because 'the failure names categories and counts, never an account'
        $err.Exception.Message | Should -Match 'never inferred from the category'

        # -ExpectedMessage is a wildcard, where '[tier 4]' is a character class: match the text with a regex instead.
        $bad = New-TierRow -UPN 'bad@c.com' -Category 'EXO Right-Sizing' -Cost 300 -Savings 100 -Tags 'EXO_RIGHTSIZE' -Breakdown 'EXO_RIGHTSIZE=100.00' -Tier '4'
        $err = $null
        try { Build-ExecutiveSummary -UserRows @($ok, $bad) -SkuInventoryData @{} | Out-Null } catch { $err = $_ }
        $err | Should -Not -BeNullOrEmpty -Because '4 is not a tier'
        $err.Exception.Message | Should -Match 'EXO Right-Sizing \[tier 4\] x1'

        $noCol = New-TierRow -UPN 'nocol@c.com' -Category 'Dormant' -Cost 400 -Savings 400 -Tags 'DORMANT' -Breakdown 'DORMANT=400.00' -Tier '1'
        $noCol.PSObject.Properties.Remove('Assessment Tier')
        $noCol.PSObject.Properties['Assessment Tier'] | Should -BeNullOrEmpty -Because 'control: the column is really gone from this row'
        $err = $null
        try { Build-ExecutiveSummary -UserRows @($ok, $noCol) -SkuInventoryData @{} | Out-Null } catch { $err = $_ }
        $err | Should -Not -BeNullOrEmpty -Because 'a row without the column is a row without a tier'
        $err.Exception.Message | Should -Match 'Dormant \[tier \(blank\)\] x1'

        # The .txt generator reads the same function and refuses the same rows.
        $sumOk = Build-ExecutiveSummary -UserRows @($ok) -SkuInventoryData @{}
        $err = $null
        try { Export-OptimizationSummaryText -UserRows @($ok, $blank) -SummaryRows $sumOk -OutputFolder $TestDrive -Timestamp 'TIERBAD' | Out-Null } catch { $err = $_ }
        $err | Should -Not -BeNullOrEmpty -Because 'both generators read Get-LoaTierSubtotal'
        $err.Exception.Message | Should -Match 'Dormant Admin Review \[tier \(blank\)\] x1'
    }

    It 'never validates a row with no money: a blank-tier row at 0 and the No Findings / Unlicensed rows pass through' {
        $rows = @(
            (New-TierRow -UPN 'held@c.com' -Category 'Entra P2 Downgrade' -Cost 393.12 -Savings 0 -Tags 'ENTRA_P2_DOWNGRADE' -Breakdown '' -Tier '')
            (New-MockUserRow -UPN 'nf@c.com' -Category 'No Findings' -AnnualCost 400)
            (New-MockUserRow -UPN 'ul@c.com' -Category 'Unlicensed' -AnnualCost 0)
            (New-TierRow -UPN 'd1@c.com' -Category 'Dormant' -Cost 104 -Savings 104 -Tags 'DORMANT' -Breakdown 'DORMANT=104.00' -Tier '1')
        )
        $rows[1].'Assessment Tier' | Should -Be '' -Because 'control: the fixture gives an account with no card a blank tier, as OutputWriter does'
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $s = Get-Subtotals $sum
        $s.T1 | Should -Be ([decimal]104)
        $s.T2 | Should -Be ([decimal]0)
        $s.Other | Should -Be ([decimal]0)
        $s.Headline | Should -Be ([decimal]104)
    }

    It 'prints the same subtotals and the named lines in the .txt narrative' {
        $txtDar = Get-Content (Export-OptimizationSummaryText -UserRows $script:dar -SummaryRows $script:darSum -OutputFolder $TestDrive -Timestamp 'TIERDAR01') -Raw
        (Get-TxtAmount $txtDar 'Tier 1 Subtotal') | Should -Be (1324.8d)
        (Get-TxtAmount $txtDar 'Tier 2 Subtotal') | Should -Be ([decimal]100)
        (Get-TxtAmount $txtDar 'Dormant admin accounts \(no interactive sign-in >\d+d\)') | Should -Be (1324.8d)

        $txtSmx = Get-Content (Export-OptimizationSummaryText -UserRows $script:smx -SummaryRows $script:smxSum -OutputFolder $TestDrive -Timestamp 'TIERSMX01') -Raw
        (Get-TxtAmount $txtSmx 'Tier 1 Subtotal') | Should -Be ([decimal]104)
        (Get-TxtAmount $txtSmx 'Tier 2 Subtotal') | Should -Be (641.64d)
        (Get-TxtAmount $txtSmx 'Shared mailbox \(no license needed <50 GB\)') | Should -Be ([decimal]104)
        (Get-TxtAmount $txtSmx 'Shared mailbox -> Defender for Office 365 P1 add-on \(<50 GB\)') | Should -Be (641.64d)
        (Get-TxtAmount $txtSmx 'Total identified waste') | Should -Be (745.64d)

        $txtMixed = Get-Content (Export-OptimizationSummaryText -UserRows $script:mixed -SummaryRows $script:mixedSum -OutputFolder $TestDrive -Timestamp 'TIERMIX01') -Raw
        (Get-TxtAmount $txtMixed 'Tier 1 Subtotal') | Should -Be (1392.8d)
        (Get-TxtAmount $txtMixed 'Tier 2 Subtotal') | Should -Be (1116.24d)
    }

    It 'keeps no Tier 1 category list in SummaryEngine.psm1 and reads the tier inside Get-LoaTierSubtotal' {
        $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..' 'modules' 'SummaryEngine.psm1'), [ref]$null, [ref]$errs)
        $errs | Should -BeNullOrEmpty
        # The old partition: an array literal holding two Tier 1 categories (three copies before PR #400, one
        # after it). None may remain: a list is the convention the owner retired.
        $copies = @($ast.FindAll({
            param($n)
            if ($n -isnot [System.Management.Automation.Language.ArrayLiteralAst]) { return $false }
            $vals = @($n.Elements | Where-Object { $_ -is [System.Management.Automation.Language.StringConstantExpressionAst] } | ForEach-Object { $_.Value })
            ('Never Signed In' -in $vals) -and ('Shared Mailbox Candidate' -in $vals)
        }, $true))
        $copies.Count | Should -Be 0 -Because 'the subtotals partition by each row''s tier; a category list would be a second, drifting rule'
        $listVars = @($ast.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.VariableExpressionAst] -and ($n.VariablePath.UserPath -replace '^(script|global|local|private):', '') -in @('LoaTier1Categories', 'LoaSubtotalExcludedCategories')
        }, $true))
        $listVars.Count | Should -Be 0 -Because 'neither PR #400 list survives, under any scope prefix'
        $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-LoaTierSubtotal' }, $true)
        $fn | Should -Not -BeNullOrEmpty
        $strings = @($fn.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { $_.Value })
        $strings | Should -Contain 'Assessment Tier' -Because 'the reader keys on the row''s tier cell'
        $strings | Should -Contain 'Estimated Annual Savings (EUR)' -Because 'and sums the row''s booked saving, whole'
    }
}

# ════════════════════════════════════════════════════════════════
# The display rows follow each account card's own tier (owner decision 2026-11-09)
# ════════════════════════════════════════════════════════════════
# Owner, 2026-11-09: "Categories containing only one tier appear under that tier. Categories containing
# multiple tiers get separate rows under the relevant sections, with counts and savings calculated from
# the accounts in each tier. Tier 3 savings appear under Other savings." and "Choose one residual line per
# tier section. ... Each money-bearing account contributes exactly once: to its category-and-tier partition
# row when its primary route is savings or compliance, or to its tier's shared residual when its primary
# route is info. Every required partition row is emitted once; review counts remain visible."
# The fixture below is the owner's shape in miniature: a category at both tiers, a one-tier category, three
# review-only primaries carrying other findings' money, both Shared Mailbox arms, a Tier 3 row, a category
# no fixed row names, and a zero-money review row.
Describe 'The display rows follow each account card''s own tier -- owner decision 2026-11-09' {

    BeforeAll {
        function script:New-DrRow {
            param([string]$UPN, [string]$Category, [string]$Tier, [decimal]$Savings, [string]$Tags)
            New-MockUserRow -UPN $UPN -Category $Category -AnnualCost 500 -Savings $Savings -Tags $Tags -Tier $Tier
        }
        function script:Get-DrRows {
            param($Sum, [string]$Tier, [string]$CategoryLike)
            @($Sum | Where-Object { $_.Tier -eq $Tier -and $_.Category -like $CategoryLike })
        }
        function script:Get-DrAmount {
            param($Row)
            if ($null -eq $Row -or "$($Row.'Annual Amount (EUR)')" -eq '') { return $null }
            (ConvertTo-StableDecimal $Row.'Annual Amount (EUR)')
        }
        # The acceptance rule, read off the emitted rows: the additive rows of a section (everything under its Tier
        # value but the SUBTOTAL, the residual line included) sum to the SUBTOTAL; the Other rows sum to OTHER SAVINGS.
        function script:Assert-DrReconciles {
            param($Sum)
            foreach ($t in '1', '2') {
                $sub = (Get-DrRows $Sum "Tier $t" "TIER $t SUBTOTAL")[0]
                $rows = @(Get-DrRows $Sum "Tier $t" '*' | Where-Object { $_.Category -ne "TIER $t SUBTOTAL" -and $_.Category -notlike 'Unassigned Licenses:*' })
                [decimal]$sumRows = 0
                foreach ($r in $rows) { $a = Get-DrAmount $r; if ($null -ne $a) { $sumRows += $a } }
                $sumRows | Should -Be ((ConvertTo-StableDecimal $sub.'Annual Amount (EUR)')) -Because "Tier $t : partition rows + residual = SUBTOTAL, to the cent"
            }
            $otherTotal = Get-DrRows $Sum 'Other' 'OTHER SAVINGS*'
            $otherRows = @(Get-DrRows $Sum 'Other' '*' | Where-Object { $_.Category -notlike 'OTHER SAVINGS*' })
            [decimal]$sumOther = 0
            foreach ($r in $otherRows) { $a = Get-DrAmount $r; if ($null -ne $a) { $sumOther += $a } }
            $expectedOther = if ($otherTotal.Count -gt 0) { (ConvertTo-StableDecimal $otherTotal[0].'Annual Amount (EUR)') } else { [decimal]0 }
            $sumOther | Should -Be $expectedOther -Because 'the Tier 3 rows + their residual = OTHER SAVINGS'
        }
        $script:drRows = @(
            (New-DrRow 'a1@c.com' 'Disabled Account'   '1' 300.00 'DISABLED_ACCOUNT')
            (New-DrRow 'a2@c.com' 'Disabled Account'   '2'  40.00 'DISABLED_SHARED_MAILBOX')
            (New-DrRow 'a3@c.com' 'Shelfware'          '2'  60.00 'INACTIVE_ADDON')
            (New-DrRow 'a4@c.com' 'Admin Review'       '2'  25.00 'ADMIN_REVIEW; INACTIVE_ADDON')
            (New-DrRow 'a5@c.com' 'Shared Mailbox'     '2'  42.00 'SHARED_MAILBOX')
            (New-DrRow 'a6@c.com' 'Shared Mailbox'     '2'  90.00 'SHARED_MAILBOX_RETAIN; NON_HUMAN_PREMIUM')
            (New-DrRow 'a7@c.com' 'Shared Mailbox'     '1' 104.40 'SHARED_MAILBOX')
            (New-DrRow 'a8@c.com' 'Security Gap'       '3'  70.00 'SECURITY_GAP; INACTIVE_ADDON')
            (New-DrRow 'a9@c.com' 'Brand New Category' '2'  11.00 'SOME_NEW_TAG')
            (New-DrRow 'b1@c.com' 'Copilot At Risk'    '2'   5.00 'COPILOT_WATCHLIST; DUPLICATE')
            (New-DrRow 'b2@c.com' 'No Findings'        ''    0    '')
            (New-DrRow 'b3@c.com' 'Never Signed In'    '2'   0    'NEVER_SIGNED_IN')
        )
        $script:drSum = Build-ExecutiveSummary -UserRows $script:drRows -SkuInventoryData @{}
        $script:drTxt = Get-Content (Export-OptimizationSummaryText -UserRows $script:drRows -SummaryRows $script:drSum -OutputFolder $TestDrive -Timestamp 'DISPROWS1')
    }

    It 'a category with accounts at both tiers prints one row per section, each with that tier''s accounts and money (Disabled Account)' {
        $t1 = Get-DrRows $script:drSum 'Tier 1' 'Disabled Accounts*'
        $t2 = Get-DrRows $script:drSum 'Tier 2' 'Disabled Accounts*'
        $t1.Count | Should -Be 1
        $t2.Count | Should -Be 1
        $t1[0].Users | Should -Be 1
        (Get-DrAmount $t1[0]) | Should -Be ([decimal]300)
        $t2[0].Users | Should -Be 1
        (Get-DrAmount $t2[0]) | Should -Be ([decimal]40) -Because 'the Tier 2 arm (010''s netted Defender card) books under Tier 2, where its money is'
        $t1[0].Category | Should -BeExactly $t2[0].Category -Because 'the twin keeps the label; the Tier column tells them apart'
    }

    It 'a one-tier category appears under its tier only: Shelfware under Tier 2, no Tier 1 row (owner: "categories containing only one tier appear under that tier")' {
        (Get-DrRows $script:drSum 'Tier 2' 'Unused Premium Add-Ons*').Count | Should -Be 1
        (Get-DrRows $script:drSum 'Tier 1' 'Unused Premium Add-Ons*').Count | Should -Be 0
        $row = (Get-DrRows $script:drSum 'Tier 2' 'Unused Premium Add-Ons*')[0]
        (Get-DrAmount $row) | Should -Be ([decimal]60) -Because 'a3 is the one Shelfware primary; a4''s INACTIVE_ADDON money rides an Admin Review primary and is the residual''s'
        $row.Users | Should -Be 3 -Because 'the count keeps the existing rule: every INACTIVE_ADDON carrier (a3, a4, a8), whatever their primary'
    }

    It 'review-only primaries keep their count rows blank and feed ONE residual line per section, which counts them as an overlapping subset' {
        foreach ($like in @('Admin Review (admin*', 'Copilot At Risk*')) {
            $row = Get-DrRows $script:drSum 'Tier 2' $like
            $row.Count | Should -Be 1 -Because "$like : the review row stays"
            $row[0].Users | Should -Be 1 -Because "$like : review counts remain visible"
            "$($row[0].'Annual Amount (EUR)')" | Should -BeExactly '' -Because "$like : a review finding is never presented as a saving"
        }
        $res = Get-DrRows $script:drSum 'Tier 2' 'Savings from other findings on review-only accounts*'
        $res.Count | Should -Be 1 -Because 'one residual line per section'
        (Get-DrAmount $res[0]) | Should -Be ([decimal]120) -Because 'Admin Review 25 + the retained shared mailbox 90 + Copilot At Risk 5: the info-route primaries'' co-fired money'
        $res[0].Users | Should -Be 3 -Because 'the money-bearing review-only accounts; b3 (no money) is not one of them'
        $res[0].Category | Should -BeExactly 'Savings from other findings on review-only accounts (3 accounts, an overlapping subset of the rows above)'
        (Get-DrRows $script:drSum 'Tier 1' 'Savings from other findings*').Count | Should -Be 0 -Because 'no Tier 1 account is review-only here'
    }

    It 'a money-bearing category no fixed row names gets a row named after it, and never the residual (the catch-all guard: an unmapped tag routes savings)' {
        $row = Get-DrRows $script:drSum 'Tier 2' 'Brand New Category'
        $row.Count | Should -Be 1
        $row[0].Users | Should -Be 1
        (Get-DrAmount $row[0]) | Should -Be ([decimal]11)
        (Get-DrAmount (Get-DrRows $script:drSum 'Tier 2' 'Savings from other findings*')[0]) | Should -Be ([decimal]120) -Because 'the residual did not absorb the unmapped category''s 11'
    }

    It 'a zero-money account at Tier 2 of a Tier 1 category prints a twin counted with a measured 0.00 (Never Signed In, 030''s hold-blocked arm: its own finding, booking nothing)' {
        $row = Get-DrRows $script:drSum 'Tier 2' 'Never Signed In*'
        $row.Count | Should -Be 1
        $row[0].Users | Should -Be 1
        $row[0].'Annual Amount (EUR)' | Should -BeOfType [decimal] -Because 'the account''s own finding is the primary (a savings route) and booked 0: a measured zero, not a review blank'
        (ConvertTo-StableDecimal $row[0].'Annual Amount (EUR)') | Should -Be ([decimal]0)
        (Get-DrRows $script:drSum 'Tier 1' 'Never Signed In*').Count | Should -Be 0 -Because 'no Never Signed In account sits at Tier 1 here, so the fixed row leaves its home section rather than printing an empty line beside its twin'
    }

    It 'Tier 3 money prints by category under Tier ''Other'' before the OTHER SAVINGS total it adds up to' {
        $sg = Get-DrRows $script:drSum 'Other' 'Security Gap'
        $sg.Count | Should -Be 1
        (Get-DrAmount $sg[0]) | Should -Be ([decimal]70)
        $sg[0].Users | Should -Be 1
        $total = Get-DrRows $script:drSum 'Other' 'OTHER SAVINGS*'
        $total.Count | Should -Be 1
        (Get-DrAmount $total[0]) | Should -Be ([decimal]70)
        $all = @($script:drSum)
        $all.IndexOf($sg[0]) | Should -BeLessThan $all.IndexOf($total[0])
        (Get-DrRows $script:drSum 'Tier 2' 'OTHER SAVINGS*').Count | Should -Be 0 -Because 'the total left the Tier 2 section (D-2)'
    }

    It 'the two Shared Mailbox arms: the removal row counts and books the Tier 1 SHARED_MAILBOX carriers, the Defender swap row the Tier 2 ones minus RETAIN, and the retained mailbox''s money is residual' {
        $remove = Get-DrRows $script:drSum 'Tier 1' 'Shared Mailbox (no license needed*'
        $remove.Count | Should -Be 1
        $remove[0].Users | Should -Be 1
        (Get-DrAmount $remove[0]) | Should -Be (104.4d)
        $swap = Get-DrRows $script:drSum 'Tier 2' 'Shared Mailbox to Defender*'
        $swap.Count | Should -Be 1
        $swap[0].Users | Should -Be 1 -Because 'a5 only: a6 carries SHARED_MAILBOX_RETAIN'
        (Get-DrAmount $swap[0]) | Should -Be ([decimal]42)
        (Get-DrRows $script:drSum 'Tier 2' 'Shared Mailbox (no license needed*').Count | Should -Be 0 -Because 'each arm prints in its own section only'
        (Get-DrRows $script:drSum 'Tier 1' 'Shared Mailbox to Defender*').Count | Should -Be 0
    }

    It 'the additive rows of each section plus its residual equal the SUBTOTAL to the cent, the Other rows equal OTHER SAVINGS, and the views are outside every sum' {
        Assert-DrReconciles $script:drSum
        (Get-DrRows $script:drSum 'Tier 1 view' '*').Count | Should -Be 0 -Because 'no Tier 1 view exists today'
        $views = Get-DrRows $script:drSum 'Tier 2 view' '*'
        $views.Count | Should -Be 6 -Because 'the header row and the five detail views (four License Arbitrage tags and the Frontline rescue alternative)'
        $views[0].Category | Should -BeExactly 'Detail views -- overlap with totals; do not add'
        "$($views[0].Users)" | Should -BeExactly ''
        "$($views[0].'Annual Amount (EUR)')" | Should -BeExactly ''
        $all = @($script:drSum)
        $sub2 = (Get-DrRows $script:drSum 'Tier 2' 'TIER 2 SUBTOTAL')[0]
        $all.IndexOf($views[0]) | Should -BeGreaterThan $all.IndexOf($sub2) -Because 'the views follow the subtotal they must not be added to'
    }

    It 'a tag carrier at the other tier never spawns a twin row: a Dormant account carrying INACTIVE_ADDON leaves one add-ons row, blank, under Tier 2' {
        $rows = @((New-DrRow 'd@c.com' 'Dormant' '1' 104 'DORMANT; INACTIVE_ADDON'))
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $addOns = @($sum | Where-Object { $_.Category -like 'Unused Premium Add-Ons*' })
        $addOns.Count | Should -Be 1
        $addOns[0].Tier | Should -Be 'Tier 2'
        $addOns[0].Users | Should -Be 1
        "$($addOns[0].'Annual Amount (EUR)')" | Should -BeExactly '' -Because 'the carrier''s money is booked on the Dormant row'
        Assert-DrReconciles $sum
    }

    It 'a held-back card that is its row''s primary prints a measured 0.00, a review-only primary a blank: 0 is an answer, blank says the euros sit elsewhere' {
        $rows = @(
            (New-DrRow 'h@c.com' 'Shelfware'    '2' 0 'INACTIVE_ADDON')
            (New-DrRow 'r@c.com' 'Admin Review' '2' 0 'ADMIN_REVIEW')
        )
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $addOns = (Get-DrRows $sum 'Tier 2' 'Unused Premium Add-Ons*')[0]
        $addOns.'Annual Amount (EUR)' | Should -BeOfType [decimal]
        (ConvertTo-StableDecimal $addOns.'Annual Amount (EUR)') | Should -Be ([decimal]0)
        $adm = (Get-DrRows $sum 'Tier 2' 'Admin Review (admin*')[0]
        "$($adm.'Annual Amount (EUR)')" | Should -BeExactly ''
        (Get-DrRows $sum 'Tier 2' 'Savings from other findings*').Count | Should -Be 0 -Because 'a review-only account without money adds no residual line'
    }

    It 'the .txt prints the same rows: both Disabled lines, the residual line, the Other block and the [view] lines after the Tier 2 subtotal' {
        # The EXECUTIVE FINANCIAL SUMMARY part only: the COST ANALYSIS list further down has lines of its own.
        $allLines = @($script:drTxt)
        $costAt = [array]::FindIndex($allLines, [Predicate[string]] { param($l) $l -match '^COST ANALYSIS' })
        $costAt | Should -BeGreaterThan 0
        $lines = @($allLines[0..($costAt - 1)])
        $disabled = @($lines | Where-Object { $_ -match '^\s+Disabled accounts \(sign-in blocked\)\s*:' })
        $disabled.Count | Should -Be 2 -Because 'one line per section'
        $disabled[0] | Should -Match '300[.,]00\s+\(1 accounts\)'
        $disabled[1] | Should -Match '40[.,]00\s+\(1 accounts\)'
        $t1Head = [array]::IndexOf($lines, '  TIER 1 -- Quick Wins:')
        $t2Head = [array]::IndexOf($lines, '  TIER 2 -- Right-Sizing Opportunities:')
        $t1Head | Should -BeGreaterThan -1
        $t2Head | Should -BeGreaterThan $t1Head
        [array]::IndexOf($lines, $disabled[0]) | Should -BeLessThan $t2Head
        [array]::IndexOf($lines, $disabled[1]) | Should -BeGreaterThan $t2Head
        $res = @($lines | Where-Object { $_ -match '^\s+Savings from other findings on review-only accounts\s*:' })
        $res.Count | Should -Be 1
        $res[0] | Should -Match '120[.,]00\s+\(3 accounts, an overlapping subset of the rows above\)'
        $sub2 = @($lines | Where-Object { $_ -match '^\s+Tier 2 Subtotal\s*:' })
        $sub2.Count | Should -Be 1
        [array]::IndexOf($lines, $res[0]) | Should -BeLessThan ([array]::IndexOf($lines, $sub2[0])) -Because 'the residual is additive: before the subtotal'
        $viewHead = @($lines | Where-Object { $_ -eq '    Detail views -- overlap with totals; do not add:' })
        $viewHead.Count | Should -Be 1
        [array]::IndexOf($lines, $viewHead[0]) | Should -BeGreaterThan ([array]::IndexOf($lines, $sub2[0]))
        @($lines | Where-Object { $_ -match '^\s+\[view\] ' }).Count | Should -Be 5
        $sg = @($lines | Where-Object { $_ -match '^\s+Security Gap\s*:' })
        $sg.Count | Should -Be 1
        $sg[0] | Should -Match '70[.,]00\s+\(1 accounts\)'
        $other = @($lines | Where-Object { $_ -match '^\s+Other savings \(' })
        $other.Count | Should -Be 1
        [array]::IndexOf($lines, $sg[0]) | Should -BeLessThan ([array]::IndexOf($lines, $other[0]))
        $adm = @($lines | Where-Object { $_ -match '^\s+Admin review \(admin on paid productivity SKU\)\s*:' })
        $adm.Count | Should -Be 1
        $adm[0] | Should -Match ":\s+1 accounts \(review -- booked savings, if any, are on this tier's 'Savings from other findings' line\)"
    }

    It 'a tagged row counts every carrier of its finding on its home section and that tier''s carriers on a twin (Guest Account Review at both tiers)' {
        $rows = @(
            (New-DrRow 'g1@c.com' 'Guest Account Review' '1' 104 'GUEST_REVIEW')
            (New-DrRow 'g2@c.com' 'Guest Account Review' '2'  30 'GUEST_REVIEW')
            (New-DrRow 'g3@c.com' 'Dormant'              '1' 400 'DORMANT; GUEST_REVIEW')
        )
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $homeRow = Get-DrRows $sum 'Tier 1' 'Guest Users with Paid Licenses'
        $twin = Get-DrRows $sum 'Tier 2' 'Guest Users with Paid Licenses'
        $homeRow.Count | Should -Be 1
        $twin.Count | Should -Be 1
        $homeRow[0].Users | Should -Be 3 -Because 'the existing rule on the home row: every GUEST_REVIEW carrier, the demoted one included'
        (Get-DrAmount $homeRow[0]) | Should -Be ([decimal]104) -Because 'the Tier 1 guest primary; g3''s 400 is the Dormant row''s'
        $twin[0].Users | Should -Be 1 -Because 'the twin counts the carriers at its own tier only, so the two rows never repeat one figure'
        (Get-DrAmount $twin[0]) | Should -Be ([decimal]30)
        Assert-DrReconciles $sum
    }

    It 'an empty fixed row prints once, at its home section (the checklist stays): Shared Mailbox Candidate under Tier 1, Unused Premium Add-Ons under Tier 2' {
        # No Shared Mailbox Candidate account in the fixture: the row prints as 0 / 0.00 under Tier 1 (030/040's whole-licence
        # fork is Tier 1; only the MDO-netted fork is Tier 2, which prints on a twin when such accounts exist) and nowhere else.
        $smc1 = Get-DrRows $script:drSum 'Tier 1' 'Shared Mailbox Candidate*'
        $smc1.Count | Should -Be 1
        $smc1[0].Users | Should -Be 0
        $smc1[0].'Annual Amount (EUR)' | Should -BeOfType [decimal]
        (Get-DrRows $script:drSum 'Tier 2' 'Shared Mailbox Candidate*').Count | Should -Be 0
        # and a Tier 2 home row with accounts prints there only (Shelfware: a3 and the carriers)
        (Get-DrRows $script:drSum 'Tier 2' 'Unused Premium Add-Ons*').Count | Should -Be 1
        (Get-DrRows $script:drSum 'Tier 1' 'Unused Premium Add-Ons*').Count | Should -Be 0
    }

    It 'a money row without a valid tier still stops both generators before any display row is built, with the validation message' {
        $rows = @((New-DrRow 'x@c.com' 'Dormant' '' 104 'DORMANT'))
        # -SummaryRows is Mandatory, so an EMPTY array would be refused by the binder before any code runs (a throw that proves
        # nothing); a real Overview row gets the generator to Get-LoaTierSubtotal, whose message is what both must raise.
        $summaryStub = @([PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = 1; 'Annual Amount (EUR)' = 500; 'Pct of Spend' = '100.0%' })
        foreach ($call in @(
                { Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} },
                { Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summaryStub -OutputFolder $TestDrive -Timestamp 'DRTHROW' })) {
            $msg = ''
            try { & $call | Out-Null } catch { $msg = $_.Exception.Message }
            $msg | Should -Match 'never inferred from the category' -Because 'the throw is Get-LoaTierSubtotal''s validation, not a binder error'
        }
    }

    It 'the .txt says why a cell is blank: carriers booked elsewhere, review-only accounts, or both (one true sentence each)' {
        # carriers only: a Dormant primary carrying INACTIVE_ADDON -- the money is on the Dormant row, not on any residual
        $carriers = @((New-DrRow 'd@c.com' 'Dormant' '1' 104 'DORMANT; INACTIVE_ADDON'))
        $sumC = Build-ExecutiveSummary -UserRows $carriers -SkuInventoryData @{}
        $txtC = @(Get-Content (Export-OptimizationSummaryText -UserRows $carriers -SummaryRows $sumC -OutputFolder $TestDrive -Timestamp 'DRBLANKC'))
        $lineC = @($txtC | Where-Object { $_ -match '^\s+Unused premium add-ons\s*:' }) | Select-Object -First 1
        $lineC | Should -BeExactly "    Unused premium add-ons : 1 accounts (counted here; their savings are booked on the row of each account's main finding, or on the 'Savings from other findings' line of that account's own tier when that finding is a review)"
        @($txtC | Where-Object { $_ -match '^\s+Savings from other findings on review-only accounts\s*:' }).Count | Should -Be 0 -Because 'no review-only account, no residual line: the old sentence pointed at a line that was not there (the Identified-waste Copilot line names the Tier 2 line in its own words and is not a residual line)'
        # review only: an Admin Review primary carrying another finding's money
        $review = @((New-DrRow 'a@c.com' 'Admin Review' '2' 25 'ADMIN_REVIEW; INACTIVE_ADDON'))
        $sumR = Build-ExecutiveSummary -UserRows $review -SkuInventoryData @{}
        $txtR = @(Get-Content (Export-OptimizationSummaryText -UserRows $review -SummaryRows $sumR -OutputFolder $TestDrive -Timestamp 'DRBLANKR'))
        $lineR = @($txtR | Where-Object { $_ -match '^\s+Admin review \(admin on paid productivity SKU\)\s*:' }) | Select-Object -First 1
        $lineR | Should -BeExactly "    Admin review (admin on paid productivity SKU) : 1 accounts (review -- booked savings, if any, are on this tier's 'Savings from other findings' line)"
        @($txtR | Where-Object { $_ -match '^\s+Savings from other findings on review-only accounts\s*:' }).Count | Should -Be 1 -Because 'and that line exists'
        # the same fixture's add-ons line is a carriers blank whose carrier's main finding IS a review: the sentence's second clause is what makes it true
        $lineRa = @($txtR | Where-Object { $_ -match '^\s+Unused premium add-ons\s*:' }) | Select-Object -First 1
        $lineRa | Should -BeExactly "    Unused premium add-ons : 1 accounts (counted here; their savings are booked on the row of each account's main finding, or on the 'Savings from other findings' line of that account's own tier when that finding is a review)"
        # both: a Teams Phone review primary (info) at Tier 2 beside a Tier 1 Dormant account carrying a calling-plan tag
        $mixed = @(
            (New-DrRow 's@c.com' 'Teams Phone Review' '2' 145.20 'TEAMS_PHONE; PBI_SHELFWARE')
            (New-DrRow 'd@c.com' 'Dormant' '1' 104 'DORMANT; PSTN_RIGHTSIZE')
        )
        $sumM = Build-ExecutiveSummary -UserRows $mixed -SkuInventoryData @{}
        $rowM = @($sumM | Where-Object { $_.Tier -eq 'Tier 2' -and $_.Category -like 'Teams Phone / Calling*' })
        $rowM.Count | Should -Be 1
        $rowM[0].Users | Should -Be 2
        "$($rowM[0].'Annual Amount (EUR)')" | Should -BeExactly ''
        $txtM = @(Get-Content (Export-OptimizationSummaryText -UserRows $mixed -SummaryRows $sumM -OutputFolder $TestDrive -Timestamp 'DRBLANKM'))
        $lineM = @($txtM | Where-Object { $_ -match '^\s+Teams Phone / Calling Plan review' }) | Select-Object -First 1
        $lineM | Should -BeExactly "    Teams Phone / Calling Plan review (unused or oversized PSTN) : 2 accounts (review-only accounts and carriers of this finding; their savings are on the 'Savings from other findings' line of each account's own tier or on the row of its main finding)"
        # cross-tier: an Admin Review Tier 2 primary carrying a paid-guest finding (060 has no guest filter, 125 does not yield
        # to an ADMIN_REVIEW prior). The Tier 1 Guest home row counts it (carriers at every tier); its money is the TIER 2
        # residual's, and Tier 1 prints no residual -- so the sentence must name the account's own tier, not this section's.
        $cross = @((New-DrRow 'g@c.com' 'Admin Review' '2' 60 'ADMIN_REVIEW; GUEST_REVIEW'))
        $sumX = Build-ExecutiveSummary -UserRows $cross -SkuInventoryData @{}
        @(Get-DrRows $sumX 'Tier 1' 'Guest Users with Paid Licenses*').Count | Should -Be 1 -Because 'the home row counts its carrier'
        @(Get-DrRows $sumX 'Tier 1' 'Savings from other findings*').Count | Should -Be 0 -Because 'no Tier 1 review-only account'
        @(Get-DrRows $sumX 'Tier 2' 'Savings from other findings*').Count | Should -Be 1 -Because 'the money is on the carrier''s own tier'
        $txtX = @(Get-Content (Export-OptimizationSummaryText -UserRows $cross -SummaryRows $sumX -OutputFolder $TestDrive -Timestamp 'DRBLANKX'))
        $t1Start = [array]::IndexOf($txtX, @($txtX | Where-Object { $_ -match '^\s+TIER 1 --' })[0])
        $t2Start = [array]::IndexOf($txtX, @($txtX | Where-Object { $_ -match '^\s+TIER 2 --' })[0])
        $t1Start | Should -BeGreaterOrEqual 0
        $t2Start | Should -BeGreaterThan $t1Start
        $tier1Lines = @($txtX[$t1Start..($t2Start - 1)])
        $lineX = @($tier1Lines | Where-Object { $_ -match '^\s+Guest with paid license\s*:' }) | Select-Object -First 1
        $lineX | Should -BeExactly "    Guest with paid license : 1 accounts (counted here; their savings are booked on the row of each account's main finding, or on the 'Savings from other findings' line of that account's own tier when that finding is a review)"
        @($tier1Lines | Where-Object { $_ -match '^\s+Savings from other findings on review-only accounts\s*:' }).Count | Should -Be 0 -Because 'the Tier 1 section has no residual line: "this tier''s" would have pointed at nothing'
        @($txtX[$t2Start..($txtX.Count - 1)] | Where-Object { $_ -match '^\s+Savings from other findings on review-only accounts\s*:' }).Count | Should -Be 1
    }

    It 'the partition reader resolves the primary tag against the row''s own category: a Power BI Activity Review account whose All Tags lead with DATA_GAP books its money on the Power BI row, not on the residual (Codex on PR #402)' {
        # 150 emits DATA_GAP (info) at Priority 282 BEFORE 176 emits PBI_SHELFWARE (savings) at 176 whenever the Cloud PC
        # hours API fails for a tenant; the card is Power BI Activity Review. The order proxy read DATA_GAP and would have
        # printed the row blank with its 103.20 on the Tier 2 residual. Both emission orders must agree.
        $rows = @(
            (New-DrRow 'p1@c.com' 'Power BI Activity Review' '2' 103.20 'DATA_GAP; PBI_SHELFWARE')
            (New-DrRow 'p2@c.com' 'Power BI Activity Review' '2' 103.20 'PBI_SHELFWARE; DATA_GAP')
        )
        $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $pbi = @(Get-DrRows $sum 'Tier 2' 'Power BI Pro Unused*')
        $pbi.Count | Should -Be 1
        $pbi[0].Users | Should -Be 2
        Get-DrAmount $pbi[0] | Should -Be 206.40d
        @(Get-DrRows $sum 'Tier 2' 'Savings from other findings*').Count | Should -Be 0 -Because 'no info-route PRIMARY here: DATA_GAP leads All Tags by file order only'
        Assert-DrReconciles $sum
        # the same two tags on a row whose card IS Data Gap (Tier 3; the money is a co-fired finding's) stay a residual
        $gap = @((New-DrRow 'g1@c.com' 'Data Gap' '3' 50 'DATA_GAP; PBI_SHELFWARE'))
        $sumG = Build-ExecutiveSummary -UserRows $gap -SkuInventoryData @{}
        $resG = @(Get-DrRows $sumG 'Other' 'Savings from other findings*')
        $resG.Count | Should -Be 1
        Get-DrAmount $resG[0] | Should -Be 50
    }

    It 'a session holding a TagDisplay without -Category gets it reloaded by the import guard, so the partition reader binds (cubic P1 on PR #402; child pwsh)' {
        # The guard must probe the CAPABILITY, not the name: a stale Get-LoaPrimaryTag is present but cannot bind -Category.
        # The session is set up as the test file's BeforeAll does (Helpers, SKU data) with the stale function defined FIRST;
        # the guard imports TagDisplay into SummaryEngine's own scope, so the parameter is read there, not in the caller's.
        $repo = (Resolve-Path "$PSScriptRoot\..").Path
        $script = @"
function global:Get-LoaPrimaryTag { param([string]`$AllTags) return 'STALE' }
Import-Module '$repo\modules\Helpers.psm1' -Force -DisableNameChecking 3>`$null
Import-Module '$repo\modules\SummaryEngine.psm1' -Force -DisableNameChecking 3>`$null
`$null = Initialize-SkuData -ScriptRoot '$repo' 6>`$null
'STALE_IN_SESSION=' + (-not (Get-Command Get-LoaPrimaryTag).Parameters.ContainsKey('Category'))
'HASCATEGORY=' + (& (Get-Module SummaryEngine) { (Get-Command Get-LoaPrimaryTag).Parameters.ContainsKey('Category') })
`$row = [PSCustomObject]@{ 'User Principal Name' = 'x@c.com'; 'Assessment Category' = 'Power BI Activity Review'; 'Assessment Tier' = '2'; 'Estimated Annual Savings (EUR)' = '103.20'; 'All Tags' = 'DATA_GAP; PBI_SHELFWARE'; 'Annual License Cost (EUR)' = '500' }
try { `$sum = Build-ExecutiveSummary -UserRows @(`$row) -SkuInventoryData @{} 6>`$null; 'BUILD=ok rows=' + @(`$sum).Count } catch { 'BUILD=throw ' + `$_.Exception.Message }
"@
        $out = @(pwsh -NoProfile -NonInteractive -Command $script 2>&1 | ForEach-Object { "$_" })
        $joined = $out -join "`n"
        $joined | Should -Match 'STALE_IN_SESSION=True' -Because "non-vacuity: the session really holds a Get-LoaPrimaryTag without -Category; child output: $($out -join ' | ')"
        $joined | Should -Match 'HASCATEGORY=True' -Because "the guard reloads TagDisplay into the module when the visible one lacks -Category; child output: $($out -join ' | ')"
        $joined | Should -Match 'BUILD=ok' -Because "Get-LoaCategoryTierPartition's -Category call binds; child output: $($out -join ' | ')"
    }

    It 'no category list decides a section: the two readers key on the row''s tier and on TagDisplay''s route map (AST pin)' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot\..\modules\SummaryEngine.psm1", [ref]$null, [ref]$null)
        $part = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-LoaCategoryTierPartition' }, $true)
        $part | Should -Not -BeNullOrEmpty
        $partStrings = @($part.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { $_.Value })
        $partStrings | Should -Contain 'Assessment Tier'
        $partStrings | Should -Contain 'info' -Because 'the residual is the info route of TagDisplay''s map'
        @($part.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Get-LoaPrimaryTag' }, $true)).Count | Should -Be 1 -Because 'one primary-tag reader, shared with the heatmap'
        @($part.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.MemberExpressionAst] -and "$($n.Member)" -eq 'RouteMap' }, $true)).Count | Should -BeGreaterOrEqual 1
        $table = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-LoaTierDisplayTable' }, $true)
        $table | Should -Not -BeNullOrEmpty
        foreach ($gen in 'Build-ExecutiveSummary', 'Export-OptimizationSummaryText') {
            $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $gen }, $true)
            @($fn.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Get-LoaTierDisplayTable' }, $true)).Count | Should -Be 1 -Because "$gen prints the one builder's rows"
        }
    }
}

Describe 'The executive summary converts its double amounts the .NET 10 way (Bugbot on PR #427)' {
    # Measure-Object -Sum returns a [double]. The summary's row helper rounds every amount to cents, which hides the binary
    # tail .NET 11 (PowerShell 7.7) keeps when it converts a double to a decimal -- except at a cent midpoint: a 2.675
    # is the double 2.67499999999999982236431605997495353221893310546875, which .NET 10's [decimal] makes 2.675 (rounded
    # to even: 2.68) and .NET 11's makes 2.674999... (2.67). The helper converts through ConvertTo-StableDecimal, so the
    # cent is the same on every runtime. The Frontline rescue view's whole-row sum is a [decimal] like its siblings.
    It 'rounds a cent-midpoint potential the way PowerShell 7.6 did, on this runtime too' {
        $rows = @(New-MockUserRow -UPN 'mid@contoso.com' -AnnualCost 100 -Savings 2.675d -Category 'Dormant' -Tags 'DORMANT')
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $row = @($result | Where-Object { $_.Tier -eq 'Overview' -and $_.Category -eq 'Estimated Optimization Potential' })[0]
        $row | Should -Not -BeNullOrEmpty
        $row.'Annual Amount (EUR)' | Should -BeOfType ([decimal])
        $row.'Annual Amount (EUR)'.ToString([System.Globalization.CultureInfo]::InvariantCulture) | Should -BeExactly '2.68'
    }

    It 'gives the Frontline rescue view a [decimal] whole-row amount, rounded as before' {
        $rows = @(New-MockUserRow -UPN 'rescue@contoso.com' -AnnualCost 300 -Savings 249.6d -Category 'Frontline Right-Sizing' -Tags 'FRONTLINE_RESCUE')
        $views = InModuleScope SummaryEngine -Parameters @{ Rows = $rows } {
            param($Rows)
            @(Get-LoaTierDisplayTable -UserRows $Rows -InactiveSignInDays 90 | Where-Object { $_.Kind -eq 'view' })
        }
        $frontline = @($views | Where-Object { $_.TxtLabel -like 'F-License blocked*' })[0]
        $frontline | Should -Not -BeNullOrEmpty
        $frontline.Amount | Should -BeOfType ([decimal])
        $frontline.Amount | Should -Be 249.6d
        $frontline.Amount.ToString('N2', [System.Globalization.CultureInfo]::InvariantCulture) | Should -BeExactly '249.60'
    }
}


# ================================================================
# Audit finding 12 -- the COST ANALYSIS shared-mailbox lines agree with the Tier 1 line on what is removable
# ================================================================
# Cost Analysis printed "Shared mailbox (no license needed)" as the whole 'Shared Mailbox' category minus the premium
# downgrades and the Defender swaps. That remainder still held 020's RETAIN and HOLD cards, which keep the licence and which
# the Tier 1 line ("no license needed <50 GB") already leaves out, so the two sections counted different mailboxes. Those
# cards now get a line of their own, with whatever money their rows carry. All parts are whole-row money, they add back to
# the category sum, and Total identified waste is unchanged (the label moved, not the money). Synthetic data only.

Describe 'Finding 12 -- Cost Analysis counts only the removable shared mailboxes on the removal line' {
    BeforeAll {
        function script:Get-F12Text {
            param([array]$Rows, [string]$Stamp)
            $sum = Build-ExecutiveSummary -UserRows $Rows -SkuInventoryData @{}
            $path = Export-OptimizationSummaryText -UserRows $Rows -SummaryRows $sum -OutputFolder $TestDrive -Timestamp $Stamp
            , @(Get-Content $path)
        }
        function script:Get-F12Line {
            param([string[]]$Lines, [string]$Pattern)
            , @($Lines | Where-Object { $_ -match $Pattern })
        }
        # First money token on a line, culture-proof for figures under 1000.
        function script:Get-F12Amount {
            param([string]$Line)
            $m = [regex]::Match($Line, '(\d+)[.,](\d{2})')
            $m.Success | Should -BeTrue -Because "a money line must carry an amount: '$Line'"
            (ConvertTo-StableDecimal $m.Groups[1].Value) + ((ConvertTo-StableDecimal $m.Groups[2].Value) / 100)
        }
        # One removal, one hold at 0, one retained mailbox with a separately priced add-on claim (50.00), one premium
        # downgrade (146.40) and one Defender swap (Tier 2, 90.00), plus a Dormant control.
        $script:f12Rows = @(
            (New-MockUserRow -UPN 'remove@c.com' -AnnualCost 120 -Savings 120 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' -Tier 1 `
                -Tags 'SHARED_MAILBOX' -Breakdown 'SHARED_MAILBOX=120.00')
            (New-MockUserRow -UPN 'hold@c.com' -AnnualCost 120 -Savings 0 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' -Tier 1 `
                -Tags 'SHARED_MAILBOX_HOLD')
            (New-MockUserRow -UPN 'retain@c.com' -AnnualCost 120 -Savings 50 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' -Tier 2 `
                -Tags 'SHARED_MAILBOX_RETAIN; INACTIVE_ADDON' -Breakdown 'INACTIVE_ADDON=50.00')
            (New-MockUserRow -UPN 'premium@c.com' -AnnualCost 195.36 -Savings 146.40 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' -Tier 2 `
                -Tags 'SHARED_MAILBOX_RETAIN; NON_HUMAN_PREMIUM' -Breakdown 'NON_HUMAN_PREMIUM=146.40')
            (New-MockUserRow -UPN 'swap@c.com' -AnnualCost 120 -Savings 90 -Category 'Shared Mailbox' -MailboxType 'SharedMailbox' -Tier 2 `
                -Tags 'SHARED_MAILBOX' -Breakdown 'SHARED_MAILBOX=90.00')
            (New-MockUserRow -UPN 'dorm@c.com' -AnnualCost 400 -Savings 400 -Category 'Dormant' -Tags 'DORMANT' -Breakdown 'DORMANT=400.00')
        )
        $script:f12 = Get-F12Text -Rows $script:f12Rows -Stamp 'F12A'
    }

    It 'the removal line counts the one removable mailbox, as the Tier 1 line does' {
        $remove = Get-F12Line $script:f12 'Shared mailbox \(no license needed\)\s*:'
        $remove.Count | Should -Be 1
        $remove[0] | Should -Match '\(1 flagged\)' -Because 'the hold and the retained mailbox keep their licence'
        (Get-F12Amount $remove[0]) | Should -Be (120d)
        $tier1 = Get-F12Line $script:f12 'Shared mailbox \(no license needed <50 GB\)'
        $tier1.Count | Should -Be 1
        $tier1[0] | Should -Match '\b1\b'
    }

    It 'the retained and held mailboxes have their own line, with their whole-row money' {
        $kept = Get-F12Line $script:f12 'Shared mailbox retained or on hold \(license kept\)\s*:'
        $kept.Count | Should -Be 1
        $kept[0] | Should -Match '\(2 flagged\)'
        (Get-F12Amount $kept[0]) | Should -Be (50d) -Because 'the add-on claim on the retained mailbox is shown, not dropped'
    }

    It 'the downgrade and the swap parts are unchanged and nothing is counted twice' {
        $downgrade = Get-F12Line $script:f12 'Shared mailbox on a premium suite \(downgrade\)\s*:'
        $downgrade.Count | Should -Be 1
        $downgrade[0] | Should -Match '\(1 flagged\)'
        (Get-F12Amount $downgrade[0]) | Should -Be (146.4d)
        $swap = Get-F12Line $script:f12 'Shared mailbox -> Defender for Office 365 P1 add-on : '
        $swap.Count | Should -Be 1
        $swap[0] | Should -Match '\(1 flagged\)'
        (Get-F12Amount $swap[0]) | Should -Be (90d)
    }

    It 'the four parts add back to the category sum and Total identified waste is the pre-split figure' {
        # By hand: 120 + 0 + 50 + 146.40 + 90 = 406.40 for the category, plus Dormant 400 = 806.40.
        $total = Get-F12Line $script:f12 'Total identified waste'
        $total.Count | Should -Be 1
        (Get-F12Amount $total[0]) | Should -Be (806.4d)
        $parts = 120d + 0d + 50d + 146.4d + 90d
        $parts | Should -Be (406.4d)
    }

    It 'a run with no retained or held mailbox prints no extra line' {
        $rows = @($script:f12Rows | Where-Object { $_.'User Principal Name' -in 'remove@c.com', 'dorm@c.com' })
        $text = Get-F12Text -Rows $rows -Stamp 'F12B'
        (Get-F12Line $text 'retained or on hold').Count | Should -Be 0
        (Get-F12Line $text 'Shared mailbox \(no license needed\)\s*:')[0] | Should -Match '\(1 flagged\)'
    }

    It 'only retained or held mailboxes: the removal line reads a measured 0 and the other line holds them' {
        $rows = @($script:f12Rows | Where-Object { $_.'User Principal Name' -in 'hold@c.com', 'retain@c.com', 'dorm@c.com' })
        $text = Get-F12Text -Rows $rows -Stamp 'F12C'
        $remove = Get-F12Line $text 'Shared mailbox \(no license needed\)\s*:'
        $remove[0] | Should -Match '\(0 flagged\)'
        (Get-F12Amount $remove[0]) | Should -Be (0d)
        (Get-F12Line $text 'retained or on hold')[0] | Should -Match '\(2 flagged\)'
    }
}
