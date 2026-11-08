# SummaryEngine.psm1 - Executive summary generation for M365-LOA v0.8
# Produces M365_ExecutiveSummary CSV from accumulated per-user results.

using module .\Classes.psm1

function Get-LoaSubscriptionAlertRows {
    <#
    .SYNOPSIS
        Single source of truth for the subscription-lifecycle alert filter and its
        no-fabricated-day-count / zero-seat-noise rules, shared by Build-ExecutiveSummary
        and Export-OptimizationSummaryText (previously duplicated verbatim in both --
        the exact drift risk that let the original 999-day-sentinel bug hide in two places).
    .OUTPUTS
        Array of PSCustomObject: PartNumber, Friendly, Status, IsTrial, HasKnownDate
        (bool), DaysLeft (nullable int), Consumed, Prepaid. Each caller formats its own
        display text from these fields.
    #>
    param(
        [Parameter(Mandatory)][hashtable]$SkuInventoryData,
        [Parameter()][array]$SubscribedSkus = @()
    )
    $rows = [System.Collections.Generic.List[PSCustomObject]]::new()
    if (-not $SkuInventoryData.ContainsKey('LkpSubscription') -or -not $SkuInventoryData.LkpSubscription) { return $rows }

    # Byte-identical to Get-LoaPricingCoverage's $knownFreeRx in SkuInventory.psm1 (2026-10-11: seven exact part numbers
    # added there and here; tests/NamesAndPrices.Tests.ps1 compares the two texts off disk). 2026-10-12: CDS_FILE_CAPACITY
    # and CDS_DB_CAPACITY left both copies -- they are paid Dataverse capacity (1.73 and 34.70 a GB a month), not free.
    $_knownFreeRx = [regex]'(?i)^(FLOW_FREE|POWER_BI_STANDARD|POWER_BI_PRO_TRIAL|TEAMS_FREE|TEAMS_EXPLORATORY|POWERAPPS_VIRAL|FLOW_P2_VIRAL|WINDOWS_STORE|MICROSOFT_REMOTE_ASSIST|RIGHTSMANAGEMENT_ADHOC|STREAM|CCIBOTS_PRIVPREV_VIRAL|CLIPCHAMP|POWER_AUTOMATE_ATTEND_RPA_PLAN|SPZA_IW|MICROSOFT_BUSINESS_CENTER|PHONESYSTEM_VIRTUALUSER|RMSBASIC|POWERAPPS_DEV|Microsoft_Teams_Rooms_Basic|MICROSOFT_LOOP_FREE|FORMS_PRO|CUSTOMER_VOICE_ADDON|COPILOT_.*_VIRAL|SMB_APPS$|Microsoft_365_E3_Extra_Features$|M365_E5_SUITE_COMPONENTS$|Microsoft365_Lighthouse$|VIRTUAL_AGENT_USL$|MICROSOFT_SUSTAINABILITY_MANAGER_PREMIUM_USL_ADDON$|Microsoft_Cloud_for_Sustainability_USL$)'
    foreach ($partNum in $SkuInventoryData.LkpSubscription.Keys) {
        # Skip tenant-level capacity SKUs (Dataverse, etc.) and free/trial SKUs
        $skuObj = $SubscribedSkus | Where-Object { $_.SkuPartNumber -eq $partNum } | Select-Object -First 1
        if ($skuObj -and $skuObj.AppliesTo -eq 'Company') { continue }
        if ($_knownFreeRx.IsMatch($partNum)) { continue }
        $sub = $SkuInventoryData.LkpSubscription[$partNum]
        # Suspended/LockedOut/Expired subs never carry a NextLifecycle date (SkuInventory.psm1's
        # Add-SubscriptionToLifecycleMap only aggregates it for active-status subs), so there is
        # no real countdown to report. DaysLeft stays $null rather than a fabricated 999 --
        # a downstream renderer must never invent a day count that doesn't exist.
        $hasKnownDate = [bool]$sub.NextLifecycle
        $daysLeft = if ($hasKnownDate) { try { [int]((Get-Date $sub.NextLifecycle) - (Get-Date)).TotalDays } catch { $hasKnownDate = $false; $null } } else { $null }
        if (-not (($hasKnownDate -and $daysLeft -le 90) -or $sub.Status -ne 'Enabled')) { continue }
        $consumed = if ($skuObj) { [int]$skuObj.ConsumedUnits } else { 0 }
        # No known date AND nobody assigned = nothing actionable -- pure noise (e.g. a
        # Suspended department add-on with zero consumed seats). A row with assigned
        # seats stays even without a date (users are about to lose access, still real).
        if (-not $hasKnownDate -and $consumed -le 0) { continue }
        $prepaid = if ($skuObj) { $skuObj.PrepaidUnits.Enabled + $skuObj.PrepaidUnits.Warning } else { 0 }
        $isTrial = [bool]$sub.IsTrial
        $rows.Add([PSCustomObject]@{
            PartNumber    = $partNum
            Friendly      = Resolve-SkuFriendlyName $partNum
            Status        = $sub.Status
            # '(Trial)' marker lets callers show it without recomputing IsTrial-based
            # formatting themselves -- both previously duplicated this exact ternary.
            StatusDisplay = if ($isTrial) { "$($sub.Status) (Trial)" } else { $sub.Status }
            IsTrial       = $isTrial
            HasKnownDate  = $hasKnownDate
            DaysLeft      = $daysLeft
            Consumed      = $consumed
            Prepaid       = $prepaid
        })
    }
    return $rows
}

function Get-LoaTagSliceIndex {
    <#
    .SYNOPSIS
        BF-152: single source of truth for per-TAG savings attribution, built from CSV
        column 98 'Savings Breakdown' and shared by Build-ExecutiveSummary and
        Export-OptimizationSummaryText (the $tagCount/$tagSavings pair is already duplicated
        verbatim in both -- parsing logic is not duplicated a third time).
    .DESCRIPTION
        Column 98 is written by OutputWriter.psm1 as 'TAG=amount;TAG=amount' over the recs
        that booked Savings > 0, in 'All Tags' order, with invariant-culture decimals.
        Those slices are RAW: pre-cap and pre-Tier-1-override, so a row's slices can sum to
        MORE than its capped 'Estimated Annual Savings (EUR)'. They are an attribution hint,
        never a reconciling partition -- read them only for per-tag DISPLAY rows, never for
        a subtotal (every subtotal in this module derives independently from categories).

        Rows are property-guarded: a CSV trimmed of column 98 carries no slices at all, so
        those rows are reported separately and their callers fall back to the pre-BF-152
        whole-row behaviour. A row that HAS the column but leaves it empty is a MEASURED
        answer (no rec on that row booked savings) and contributes 0 -- falling back there
        would re-import the whole-row attribution this index exists to remove.
    .OUTPUTS
        Hashtable: SliceTotals (tag -> [decimal] summed across every row that carries
        column 98) and LegacyTagUsers (tag -> HashSet[string] of UPNs whose row LACKS the
        column). Both keyed case-insensitively, matching the $tagUsers index.
    #>
    param(
        [Parameter()][array]$UserRows = @()
    )
    $sliceTotals = @{}
    $legacyTagUsers = @{}
    foreach ($row in $UserRows) {
        if (-not $row) { continue }
        $rowTags = $row.'All Tags'
        if (-not $rowTags) { continue }
        $hasCol98 = ($row.PSObject.Properties.Name -contains 'Savings Breakdown')
        if (-not $hasCol98) {
            $rowUpn = $row.'User Principal Name'
            foreach ($t in ($rowTags -split ';\s*')) {
                $tt = $t.Trim()
                if (-not $tt) { continue }
                if (-not $legacyTagUsers.ContainsKey($tt)) {
                    $legacyTagUsers[$tt] = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                }
                [void]$legacyTagUsers[$tt].Add($rowUpn)
            }
            continue
        }
        $breakdown = $row.'Savings Breakdown'
        if (-not $breakdown) { continue }
        foreach ($pair in ("$breakdown" -split ';')) {
            $pt = $pair.Trim()
            if (-not $pt) { continue }
            $eq = $pt.IndexOf('=')
            if ($eq -lt 1) { continue }
            $pTag = $pt.Substring(0, $eq).Trim()
            $pAmt = $pt.Substring($eq + 1).Trim()
            if (-not $pTag -or -not $pAmt) { continue }
            # Strict invariant parse -- the exact format OutputWriter writes ('0.00'). A
            # locale-guessing reader would mis-split a thousands separator that the writer
            # never emits, so nothing is gained by being lenient here.
            $parsed = [decimal]0
            if (-not [decimal]::TryParse($pAmt, [System.Globalization.NumberStyles]::Float,
                    [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) { continue }
            if (-not $sliceTotals.ContainsKey($pTag)) { $sliceTotals[$pTag] = [decimal]0 }
            $sliceTotals[$pTag] += $parsed
        }
    }
    return @{ SliceTotals = $sliceTotals; LegacyTagUsers = $legacyTagUsers }
}

# -- The per-user subtotal partition (TIER 1 / TIER 2 SUBTOTAL) --
# ONE copy for both generators. Until 2026-11-08 the Tier 1 list was typed out three times (the
# exec CSV's inclusion list, its Tier 2 exclusion list and the .txt's $tier1Cats), and a category
# missing from them landed in the Tier 2 residual with no line naming it: 040's DORMANT_ADMIN card
# (Tier 1, the admin's whole licence) put two 662.40 rows into TIER 2 SUBTOTAL on the owner's
# 2026-11-08 run while every Tier 2 line read 0.
# THE RULE: every category a scenario can emit on a Tier-1 card is in $script:LoaTier1Categories
# (tests/SummaryEngine.Tests.ps1 derives that set from scenarios/ and compares), and the partition
# stays by PRIMARY CATEGORY -- with ONE exception, below. A category here whose cards are Tier 2 as
# well (Teams Standalone Shelfware's co-holder arm, 010's and 030/040's netted Defender arms) still
# books all its rows in Tier 1; 'Non-Human Account Review' (025, a Tier-2 card) is here by the
# same convention. Changing that convention is an owner decision, not this list's.
# $script:LoaSubtotalExcludedCategories feed NEITHER subtotal: their rows' money is another
# finding's and surfaces in OTHER SAVINGS ('Compliance Gap', 'Overlapping License', ...).
$script:LoaTier1Categories = @('Dormant','Dormant Admin Review','Disabled Account','No Activity','Background Sync Only','Shelfware','Copilot Reclaim','Shared Mailbox','Shared Mailbox Candidate','Automation Account','Duplicate Coverage','Never Signed In','Exchange Shelfware','Guest Account Review','Non-Human Account Review','Teams Standalone Shelfware')
$script:LoaSubtotalExcludedCategories = @('No Findings','Unlicensed','Copilot Active','Copilot At Risk','Compliance Gap','Unlicensed CA Scope','Overlapping License')

function Test-LoaSharedMailboxSwapRow {
    <#
    .SYNOPSIS
        True for a row whose primary card is 020's Defender for Office 365 swap: category
        'Shared Mailbox', 'Assessment Tier' 2 and the SHARED_MAILBOX tag.
    .DESCRIPTION
        020 books SHARED_MAILBOX on two arms: the removal (Tier 1, the whole licence) and, on a
        mailbox under 50 GB inside a Defender for Office 365 policy, the swap to a standalone
        Defender P1 add-on (Tier 2, the licence minus the add-on). The swap keeps a licence, so it
        is neither "no license needed" nor a Tier-1 figure: its row joins TIER 2 SUBTOTAL and the
        Tier 2 line that names it. 020's retain and hold arms carry other tags (a retained mailbox
        whose euros are 025's downgrade stays in Tier 1 with 'Non-Human Account Review', see the
        list above). A row without the 'Assessment Tier' column (a CSV from before that column)
        or with any other tier text is NOT a swap row: it keeps the category convention, Tier 1.
    #>
    param([Parameter()][AllowNull()]$Row)
    if ($null -eq $Row) { return $false }
    if ("$($Row.'Assessment Category')" -ne 'Shared Mailbox') { return $false }
    if (-not $Row.PSObject.Properties['Assessment Tier']) { return $false }
    if ("$($Row.'Assessment Tier')".Trim() -ne '2') { return $false }
    if (-not $Row.PSObject.Properties['All Tags']) { return $false }
    # A retain or hold tag beside SHARED_MAILBOX (020 emits one card per mailbox, so no real row
    # has both) keeps the row out: the Tier 1 line already drops it through its own exclusion, and
    # subtracting it a second time there would print a negative.
    $tags = @("$($Row.'All Tags')" -split ';\s*' | ForEach-Object { $_.Trim() })
    if ('SHARED_MAILBOX_RETAIN' -in $tags -or 'SHARED_MAILBOX_HOLD' -in $tags) { return $false }
    return ('SHARED_MAILBOX' -in $tags)
}

function Get-LoaTierSubtotal {
    <#
    .SYNOPSIS
        TIER 1 and TIER 2 SUBTOTAL over the per-user rows, the one reading both generators use.
    .DESCRIPTION
        Tier1 = every row whose 'Assessment Category' is in $script:LoaTier1Categories, except a
        020 swap row (Test-LoaSharedMailboxSwapRow). Tier2 = every row with savings above 0 whose
        category is in neither list, plus the swap rows with savings above 0. The two are disjoint
        and, with OTHER SAVINGS (the excluded categories) and the pool, reconcile exactly to
        Estimated Optimization Potential. Sums are returned unrounded; callers round as before.
    #>
    param([Parameter()][array]$UserRows = @())
    [decimal]$tier1 = 0
    [decimal]$tier2 = 0
    foreach ($row in $UserRows) {
        if ($null -eq $row) { continue }
        $cat = "$($row.'Assessment Category')"
        $sav = [decimal]0
        if (-not [string]::IsNullOrWhiteSpace("$($row.'Estimated Annual Savings (EUR)')")) { $sav = [decimal]$row.'Estimated Annual Savings (EUR)' }
        $isSwap = Test-LoaSharedMailboxSwapRow -Row $row
        if ($cat -in $script:LoaTier1Categories -and -not $isSwap) { $tier1 += $sav; continue }
        if ($cat -in $script:LoaSubtotalExcludedCategories) { continue }
        if ($sav -gt 0) { $tier2 += $sav }
    }
    return @{ Tier1 = $tier1; Tier2 = $tier2 }
}

function Get-LoaSharedMailboxSwapView {
    <#
    .SYNOPSIS
        The 020 swap rows for the display lines: Users, their whole-row Savings (the amount TIER 2
        SUBTOTAL holds for them, so the Tier 2 line names exactly that money) and their
        SHARED_MAILBOX slice (subtracted from the Tier 1 "no license needed" line, which reads
        that tag's slice over every row).
    .DESCRIPTION
        The slice reading mirrors the generators' $tagSliceSavings: a row with column 98 reads its
        SHARED_MAILBOX slice, a row without it falls back to its whole-row savings.
    #>
    param([Parameter()][array]$UserRows = @())
    $rows = @($UserRows | Where-Object { Test-LoaSharedMailboxSwapRow -Row $_ })
    [decimal]$savings = 0
    [decimal]$slice = 0
    foreach ($row in $rows) {
        $sav = [decimal]0
        if (-not [string]::IsNullOrWhiteSpace("$($row.'Estimated Annual Savings (EUR)')")) { $sav = [decimal]$row.'Estimated Annual Savings (EUR)' }
        if ($sav -gt 0) { $savings += $sav }
    }
    $idx = Get-LoaTagSliceIndex -UserRows $rows
    if ($idx.SliceTotals.ContainsKey('SHARED_MAILBOX')) { $slice += $idx.SliceTotals['SHARED_MAILBOX'] }
    if ($idx.LegacyTagUsers.ContainsKey('SHARED_MAILBOX')) {
        foreach ($row in $rows) {
            if ($idx.LegacyTagUsers['SHARED_MAILBOX'].Contains("$($row.'User Principal Name')")) {
                $sav = [decimal]0
                if (-not [string]::IsNullOrWhiteSpace("$($row.'Estimated Annual Savings (EUR)')")) { $sav = [decimal]$row.'Estimated Annual Savings (EUR)' }
                $slice += $sav
            }
        }
    }
    $upns = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($row in $rows) { [void]$upns.Add("$($row.'User Principal Name')") }
    return @{ Users = $upns.Count; Savings = [math]::Round($savings, 2); SharedMailboxSlice = [math]::Round($slice, 2) }
}

# Oxford-comma list join, matching the house style set by the PR #201 language sweep
# (Get-TeamsDependentAddonNote joins with an Oxford 'and', never a bare '; '). One item returns
# itself, two join with ' and ', three or more take the serial comma.
function Join-LoaOxford {
    param([Parameter()][AllowNull()][string[]]$Items)
    $a = @($Items | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($a.Count -eq 0) { return '' }
    if ($a.Count -eq 1) { return $a[0] }
    if ($a.Count -eq 2) { return ($a[0] + ' and ' + $a[1]) }
    return (($a[0..($a.Count-2)] -join ', ') + ', and ' + $a[-1])
}

# PR C (C3): the ONE builder of the Power BI capacity-trade tenant sentence, consumed by both
# Build-ExecutiveSummary (exec CSV row) and Export-OptimizationSummaryText (.txt twin), so the
# two surfaces cannot disagree about the same trade. PRIVATE (not exported); the surfaces are
# pinned through their public outputs. The euros here are PROSE -- never the booking voice --
# because the row is count-only: the seats' savings, if any, belong to the per-user cards, and
# a capacity purchase belongs to no subtotal. CandidateCount is the MEASURED population (a
# NotOnCapacity blocker on a COMPLETE log); CapacityState is -1 unmeasured / 0 measured none /
# 1 measured present, and the unmeasured state says NOTHING about capacity ownership.
# Prices come in from the caller (Get-SkuMonthlyPrice, 0 when the row is absent) and every
# clause is price-guarded: an unpriced Pro drops the annual parenthetical and both break-even
# counts; an unpriced F64 names the missing row instead of inventing a zero. Money renders as
# "EUR " + InvariantCulture N2, the same spelling the per-user cards use.
function Get-LoaPbiCapacityTradeSentence {
    param(
        [Parameter(Mandatory)][int]$CandidateCount,
        [Parameter(Mandatory)][int]$CapacityState,
        [Parameter(Mandatory)][decimal]$ProMonthly,
        [Parameter(Mandatory)][decimal]$F64Monthly,
        [Parameter(Mandatory)][decimal]$F64Reserved
    )
    function Format-LoaTradeMoney([decimal]$Value) {
        return ('EUR ' + $Value.ToString('N2', [System.Globalization.CultureInfo]::InvariantCulture))
    }
    $seatPhrase = Get-LoaCountPhrase -Count $CandidateCount -Singular 'seat'
    # Verb agreement follows the count (the PR-A "1 add-on(s)" class): "1 seat holds", "3 seats hold".
    $holdVerb = if ($CandidateCount -eq 1) { 'holds' } else { 'hold' }
    $s = "Power BI view-only seats on shared capacity: $seatPhrase $holdVerb Power BI Pro only to view content that a free license could view on F64+ or Premium capacity"
    if ($ProMonthly -gt 0) {
        $proAnnualTotal = [math]::Round($CandidateCount * $ProMonthly * 12, 2)
        $s += " (about $(Format-LoaTradeMoney $proAnnualTotal)/yr in Pro licenses)"
    }
    if ($CapacityState -eq 1) {
        $s += '. The tenant already owns qualifying capacity, so moving that content there is the lever.'
    }
    elseif ($CapacityState -eq 0) {
        if ($F64Monthly -gt 0) {
            $s += ". Fabric F64, the smallest capacity that qualifies view-only users for Fabric (Free), lists at about $(Format-LoaTradeMoney $F64Monthly)/month pay-as-you-go"
            # Break-even is monthly on both sides (capacity list price / Pro seat price); it
            # needs a priced Pro, so an unpriced Pro ends the sentence after the list price.
            if ($ProMonthly -gt 0) {
                $breakEven = [long][math]::Ceiling($F64Monthly / $ProMonthly)
                $s += ", so it pays for itself from $(Get-LoaCountPhrase -Count $breakEven -Singular 'such seat')"
                if ($F64Reserved -gt 0) {
                    $breakEvenReserved = [long][math]::Ceiling($F64Reserved / $ProMonthly)
                    $s += " (about $(Format-LoaTradeMoney $F64Reserved)/month on a one- or three-year reservation, or $(Get-LoaCountPhrase -Count $breakEvenReserved -Singular 'seat'))"
                }
            }
            $s += '.'
        }
        else {
            $s += '. No qualifying capacity was found in this tenant, and the Fabric F64 capacity price is not in the current price list.'
        }
    }
    else {
        # Unmeasured capacity ownership: the seat fact alone, nothing about capacity.
        $s += '.'
    }
    return $s
}

function Get-LoaSpendCountedNotAssessed {
    <#
    .SYNOPSIS
        The spend the audit COUNTS in Total Annual M365 Spend and never ASSESSES: the Dynamics 365 app
        licences on the user rows, and the tenant-level subscriptions.
    .DESCRIPTION
        ONE reading shared by Build-ExecutiveSummary (the 'Spend' rows) and Export-OptimizationSummaryText
        (the SPEND COUNTED, NOT ASSESSED block), so the two surfaces cannot disagree about the same tenant.
        Nothing here is a NEW saving: they sit outside the reconciliation (Tier 1 + Tier 2 + Other + Pool + Tenant
        right-sizing = Estimated Optimization Potential), and they are inside the spend figure so the headline's
        percentage has the whole bill underneath it. No scenario books a tenant-level subscription, and none books a
        Dynamics 365 app licence on the strength of Microsoft 365 activity. The ONE exception is the part of the
        Dynamics spend that a whole-account removal resting on sign-in evidence alone has claimed (010 disabled, 030 never
        signed in, 040 dormant; Helpers' Add-UnassessedLicenceClaim): that part is already INSIDE the user rows' savings
        (the claim is in the row, so the reconciliation holds exactly) and is reported beside the spend, never added to it.
          * UnassessedSpend / UnassessedAccounts -- the sum of the user rows' 'Unassessed Licence Cost (EUR)'
            column (Dynamics 365 app licences: the audit collects no Dynamics usage, so no card that rests on
            activity may book them) and the number of rows where it is above zero. Rows without the column (an
            older CSV) read 0.
          * UnassessedClaimed / UnassessedClaimedAccounts -- the sum of the user rows' 'Unassessed Licence Claimed
            (EUR)' column (column 108: the part of column 107 the row books) and the number of rows where it is above
            zero. Rows without the column (an older CSV) read 0. Never part of UnassessedSpend's amount: the spend row
            keeps the counted spend and says, in its label, how much of it is booked.
          * TenantLevel -- each tenant-level subscription (Test-SkuIsTenantLevel: a GB of storage, a
            Dataverse capacity, one plan, a pool of shared Cloud PCs) that is Enabled, holds prepaid units
            (Enabled + Warning) and has a price above zero: FriendlyName, Units, Annual = price x 12 x
            units, largest first. A tenant-level subscription is bought, not assigned, so ConsumedUnits
            plays no part. TenantLevelSpend is their sum.
          * TenantLevelUnpriced -- the Enabled tenant-level subscriptions that hold units and have no price
            above zero and are not recognised free (a 0.00 row such as WINDOWS_STORE is free): visible,
            counted in nothing.
    .PARAMETER UserRows
        The per-user rows (Build-UserRow output or the CSV rows).
    .PARAMETER SubscribedSkus
        The tenant's subscribedSkus objects.
    #>
    param(
        [Parameter()][AllowNull()][object[]]$UserRows = @(),
        [Parameter()][AllowNull()][object[]]$SubscribedSkus = @()
    )
    [decimal]$unassessedSpend = 0
    [int]$unassessedAccounts = 0
    [decimal]$unassessedClaimed = 0
    [int]$unassessedClaimedAccounts = 0
    foreach ($userRow in @($UserRows)) {
        if ($null -eq $userRow) { continue }
        $costProp = $userRow.PSObject.Properties['Unassessed Licence Cost (EUR)']
        if ($null -ne $costProp) {
            $rowCost = [decimal]0
            try { $rowCost = [decimal]$costProp.Value } catch { $rowCost = [decimal]0 }
            if ($rowCost -gt 0) { $unassessedSpend += $rowCost; $unassessedAccounts++ }
        }
        $claimedProp = $userRow.PSObject.Properties['Unassessed Licence Claimed (EUR)']
        if ($null -ne $claimedProp) {
            $rowClaimed = [decimal]0
            try { $rowClaimed = [decimal]$claimedProp.Value } catch { $rowClaimed = [decimal]0 }
            if ($rowClaimed -gt 0) { $unassessedClaimed += $rowClaimed; $unassessedClaimedAccounts++ }
        }
    }

    $tenantLevel = [System.Collections.Generic.List[PSCustomObject]]::new()
    $tenantLevelUnpriced = [System.Collections.Generic.List[PSCustomObject]]::new()
    [decimal]$tenantLevelSpend = 0
    foreach ($tSku in @($SubscribedSkus)) {
        if (-not $tSku) { continue }
        if (-not (Test-SkuIsTenantLevel -Sku $tSku.SkuPartNumber -SubscribedSkus @($tSku))) { continue }
        if ($tSku.CapabilityStatus -ne 'Enabled') { continue }
        $tUnits = $tSku.PrepaidUnits.Enabled + $tSku.PrepaidUnits.Warning
        if ($tUnits -le 0) { continue }
        $tPrice = Get-SkuMonthlyPrice $tSku.SkuPartNumber
        $tName = Resolve-SkuFriendlyName $tSku.SkuPartNumber
        if ($tPrice -gt 0) {
            $tAnnual = [math]::Round($tPrice * 12 * $tUnits, 2)
            $tenantLevel.Add([PSCustomObject]@{ FriendlyName = $tName; Units = $tUnits; Annual = $tAnnual })
            $tenantLevelSpend += $tAnnual
        } elseif (-not (Test-SkuRecognisedFree -Sku $tSku.SkuPartNumber)) {
            $tenantLevelUnpriced.Add([PSCustomObject]@{ FriendlyName = $tName; Units = $tUnits })
        }
    }
    return [PSCustomObject]@{
        UnassessedSpend     = $unassessedSpend
        UnassessedAccounts  = $unassessedAccounts
        UnassessedClaimed   = $unassessedClaimed
        UnassessedClaimedAccounts = $unassessedClaimedAccounts
        TenantLevel         = [PSCustomObject[]]@($tenantLevel | Sort-Object @{ Expression = { $_.Annual }; Descending = $true }, FriendlyName)
        TenantLevelUnpriced = [PSCustomObject[]]@($tenantLevelUnpriced | Sort-Object FriendlyName)
        TenantLevelSpend    = $tenantLevelSpend
    }
}

# The number of user rows that hold the legacy Dynamics 365 Marketing user licence (D365_MARKETING_USER), read from
# 'Assigned Licenses' (a "; "-joined list of part numbers). Microsoft no longer renews the licence (since September
# 2025) and user access to the app is tenant-level under Customer Insights, so a holder is a renewal question, never
# a saving. One reading for the exec-CSV row and its .txt twin.
function Get-LoaLegacyMarketingAccountCount {
    param([Parameter()][AllowNull()][object[]]$UserRows = @())
    [int]$holders = 0
    foreach ($userRow in @($UserRows)) {
        if ($null -eq $userRow) { continue }
        foreach ($token in ("$($userRow.'Assigned Licenses')" -split ';\s*')) {
            if ($token.Trim() -eq 'D365_MARKETING_USER') { $holders++; break }
        }
    }
    return $holders
}

# The parenthetical both legacy Marketing texts (the exec-CSV row and its .txt twin) splice right after the part number:
# " (retired MM/yyyy)", the month Microsoft stopped selling the licence, read from the catalogue's retiredSkus through
# Helpers' Get-SkuRetiredMonth (the module-scope catalogue, as Get-SkuMonthlyPrice is read elsewhere in this file). EMPTY
# when the catalogue does not name the licence (an older M365SkuData.json): both sentences then read exactly as they did
# before the key existed. One reading for both writers, so the twins cannot name different months. The "since September
# 2025" in both sentences is a DIFFERENT fact (the date renewals of the standalone licence closed) and is not in the
# catalogue.
function Get-LoaLegacyMarketingRetiredNote {
    $retiredMonth = Get-SkuRetiredMonth -Sku 'D365_MARKETING_USER'
    if ([string]::IsNullOrEmpty($retiredMonth)) { return '' }
    return " (retired $retiredMonth)"
}

# One CSV cell that should hold a count: a whole number of 0 or more, else $null. A blank cell, a decimal, a negative number and text are all UNREAD, never a
# zero: PowerShell coerces '' to the other operand's type, so `0 -eq ''` is $true and a comparison on the raw cell would put every blank in the zero bucket
# (the PR #208 trap). The cell is read as TEXT through an invariant, digits-only TryParse, so an in-memory row (an [int] or '') and a row imported from the
# CSV (always text) read the same.
function ConvertTo-LoaAuditCount {
    param([AllowNull()]$Value)
    $number = 0
    if ([int]::TryParse("$Value".Trim(), [System.Globalization.NumberStyles]::None, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$number)) { return $number }
    return $null
}

# The Copilot audit-log view (PR 3): the state row, the bucket rows and the .txt twin lines under COPILOT RECLAIM PIPELINE. ONE reading shared by
# Build-ExecutiveSummary and Export-OptimizationSummaryText, so the CSV and the narrative can never count the holders two ways (the pattern of
# Get-LoaSpendCountedNotAssessed). The tenant-wide state is the orchestrator's (Helpers' Get-AuditLogCopilotSummaryState: Unread, Observed with a reason,
# Measured with a window); this function only turns it into rows.
#   Unread, and any value this function does not know: Written = $false and nothing else -- no state row, no bucket row, no .txt line. The state names are
#     compared EXACTLY (case-sensitive, untrimmed): 'measured', ' Measured' and 'MEASURED' are values this function does not know, so they read as Unread.
#     Strict D1: nothing audit-driven is written until a family is confirmed, so on a run where no activity type is confirmed yet the audit adds nothing to
#     either surface.
#   Measured: the log was read completely, its coverage confirmed and the family confirmed, so a day count is a fact. The holders fall into four buckets by
#     the 'Copilot Days Active' column: 0 (no active day), 1 or 2, 3 or more, and BLANK = usage unread. A blank day count beside interactions is how the
#     collector says it could not date every interaction (the day flag of PR 3), so no exact bucket rests on a count the records could not fully date.
#   Observed: the family is confirmed but the read is not a measurement (the period incomplete, or the coverage statement missing), so a day count is only a
#     lower bound and no bounded range may be asserted -- one observed day could hide twenty unread ones. Two buckets: the holders with a positive
#     'Copilot Interactions' (activity observed) and the rest (usage unread). The reason says why the read is not a measurement.
# A holder is a row carrying COPILOT_ACTIVE, COPILOT_WATCHLIST or COPILOT_RECLAIM: the tag-based union the 'Total Copilot Holders' row counts, taken from the
# caller's own tag index so the two cannot disagree, and each holder is counted once. A CSV from before the audit columns existed has neither column: every
# holder reads as unread (a property-guarded read, never an error). Every bucket row of a state is returned whatever its count (the file's idiom) and no bucket
# of the other state is ever returned: a Measured-only row in the Observed state would assert a bounded range.
# Returns a [PSCustomObject]: Written; StateWords ('measured in the last 90 days' or 'observed (period incomplete)': the text after "Copilot audit log: " in the
# CSV and after "Audit log" in the .txt); Buckets, each Category (the CSV label), Users (the count), TxtLabel and TxtNote (the .txt twin's label and one clause).
function Get-LoaCopilotAuditView {
    param(
        [Parameter()][AllowNull()][object[]]$UserRows = @(),
        [Parameter(Mandatory)][hashtable]$TagUsers,
        [Parameter()][string]$State = 'Unread',
        [Parameter()][string]$Reason = '',
        [Parameter()][string]$Window = ''
    )
    # The state names are compared exactly (-ceq, no trim): anything but 'Measured' or 'Observed' -- 'Unread' included -- is Unread, the one answer that adds nothing.
    $isMeasured = ($State -ceq 'Measured')
    $isObserved = ($State -ceq 'Observed')
    $reasonText = "$Reason".Trim()
    $windowText = "$Window".Trim()
    if (-not $isMeasured -and -not $isObserved) {
        return [PSCustomObject]@{ Written = $false; StateWords = ''; Buckets = @() }
    }

    $holders = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($holderTag in @('COPILOT_ACTIVE', 'COPILOT_WATCHLIST', 'COPILOT_RECLAIM')) {
        if ($TagUsers.ContainsKey($holderTag)) { foreach ($holderUpn in $TagUsers[$holderTag]) { [void]$holders.Add($holderUpn) } }
    }
    $counted = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $noActiveDay = 0
    $oneOrTwoDays = 0
    $threeOrMoreDays = 0
    $activityObserved = 0
    $usageUnread = 0
    foreach ($row in @($UserRows)) {
        $upn = "$($row.'User Principal Name')"
        if (-not $holders.Contains($upn) -or -not $counted.Add($upn)) { continue }
        if ($isMeasured) {
            $daysCell = $null
            $daysProperty = $row.PSObject.Properties['Copilot Days Active']
            if ($null -ne $daysProperty) { $daysCell = $daysProperty.Value }
            $days = ConvertTo-LoaAuditCount -Value $daysCell
            if ($null -eq $days) { $usageUnread++ }
            elseif ($days -eq 0) { $noActiveDay++ }
            elseif ($days -le 2) { $oneOrTwoDays++ }
            else { $threeOrMoreDays++ }
        }
        else {
            $interactionsCell = $null
            $interactionsProperty = $row.PSObject.Properties['Copilot Interactions']
            if ($null -ne $interactionsProperty) { $interactionsCell = $interactionsProperty.Value }
            $interactions = ConvertTo-LoaAuditCount -Value $interactionsCell
            if ($null -ne $interactions -and $interactions -gt 0) { $activityObserved++ } else { $usageUnread++ }
        }
    }

    if ($isMeasured) {
        $stateWords = 'measured'
        if ($windowText) { $stateWords = "measured $windowText" }
        $buckets = @(
            [PSCustomObject]@{ Category = 'Copilot holders with no active day'; Users = $noActiveDay; TxtLabel = 'Holders, no active day'
                TxtNote = 'a measured zero: no Copilot interaction in the window' }
            [PSCustomObject]@{ Category = 'Copilot holders with 1-2 active days'; Users = $oneOrTwoDays; TxtLabel = 'Holders, 1-2 active days'
                TxtNote = 'Copilot interactions dated on 1-2 days' }
            [PSCustomObject]@{ Category = 'Copilot holders with 3 or more active days'; Users = $threeOrMoreDays; TxtLabel = 'Holders, 3 or more active days'
                TxtNote = 'Copilot interactions dated on 3 or more days' }
            [PSCustomObject]@{ Category = 'Copilot holders with usage unread'; Users = $usageUnread; TxtLabel = 'Holders, usage unread'
                TxtNote = "the log could not date every interaction, the holder's count could not be read, or the holder is a guest, whose zero is not read" }
        )
    }
    else {
        $stateWords = 'observed'
        $observedLabel = 'Copilot holders with activity observed'
        if ($reasonText) { $stateWords = "observed ($reasonText)"; $observedLabel = "$observedLabel ($reasonText)" }
        # The notes name the part of the window the log was read for; 'period incomplete' is the only reason that narrows it, any other reason (the coverage
        # statement missing) is named after the window. The usage-unread note states a LOG READING and never a zero: no zero is stamped in this state (the
        # absence predicate needs a complete read AND the coverage statement, and 'period incomplete' is the reason even when the coverage is also missing), so
        # what every holder in the bucket has in common is "no positive count": nothing recorded in what was read (not a measured zero), or a count that could
        # not be read. Only the Measured state's 'no active day' bucket rests on a measured zero, and its note says so.
        $portion = 'the window'
        $reasonTail = ''
        if ($reasonText -eq 'period incomplete') { $portion = 'the collected portions of the window' }
        elseif ($reasonText) { $reasonTail = ", $reasonText" }
        $buckets = @(
            [PSCustomObject]@{ Category = $observedLabel; Users = $activityObserved; TxtLabel = 'Holders, activity observed'
                TxtNote = "Copilot interactions in $portion$reasonTail, no day range asserted" }
            [PSCustomObject]@{ Category = 'Copilot holders with usage unread'; Users = $usageUnread; TxtLabel = 'Holders, usage unread'
                TxtNote = "no Copilot interaction recorded in $portion$reasonTail (not a measured zero), or an unread count" }
        )
    }
    return [PSCustomObject]@{ Written = $true; StateWords = $stateWords; Buckets = $buckets }
}

function Build-ExecutiveSummary {
    <#
    .SYNOPSIS
        Generates the executive summary CSV rows from per-user results.
    .PARAMETER UserRows
        Array of PSCustomObject rows (from Build-UserRow / Export-LicenseOptimizationCsv).
    .PARAMETER SkuInventoryData
        Hashtable from Get-TenantSkuInventory.
    .PARAMETER SubscribedSkus
        Array of subscribed SKU objects.
    .PARAMETER TenantDisplayName
        Display name of the tenant.
    .PARAMETER InactiveSignInDays
        Dormancy threshold in days.
    .OUTPUTS
        Array of PSCustomObject rows for the executive summary CSV.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][PSCustomObject[]]$UserRows,
        [Parameter(Mandatory)][hashtable]$SkuInventoryData,
        [Parameter()][array]$SubscribedSkus = @(),
        [Parameter()][string]$TenantDisplayName = "",
        [Parameter()][int]$InactiveSignInDays = 30,
        # EX-15 / EX-01 tenant-level MDO compliance notices (all OPTIONAL with back-compat
        # defaults -- every pre-existing call renders no notice rows). The orchestrator
        # owns every SKU/EffectiveSkuSet read; this function only receives the results.
        [Parameter()][bool]$AtpSpoTeamsOdbEnabled = $false,
        [Parameter()][bool]$AtpPolicyLoaded = $false,
        [Parameter()][int]$SpoAccessNoMdoCount = 0,
        [Parameter()][int]$MdoScopedSharedCount = 0,
        # UNASSIGNED MDO-bearing seats, not prepaid totals -- the requirement count and the
        # supply figure must be comparable or the row reads "compliant" on a short tenant.
        [Parameter()][int]$MdoUnassignedUnits = 0,
        # EX-Purview tenant-level Purview deployment notice. -1 means NOT MEASURED and
        # suppresses that workload's clause; 0 is a MEASURED zero. All three default to -1
        # so every pre-existing caller -- including every test fixture -- renders nothing.
        # A *Loaded-bool pairing was rejected: a missing key reads as $false, which would
        # make an unmeasured workload indistinguishable from a measured zero in the WRONG
        # direction -- accusing a tenant of no Purview on data that was never fetched.
        [Parameter()][int]$PurviewDlpCount = -1,
        [Parameter()][int]$PurviewLabelCount = -1,
        [Parameter()][int]$PurviewRetentionCount = -1,
        # A4 / Q2: guest accounts that acted on shared-capacity Power BI content. 177 does
        # NOT card them -- a guest's Power BI Pro can come from their home tenant, which is
        # invisible to this audit -- so they surface here as one count-only tenant row where
        # the caveat can be stated. -1 means NOT MEASURED (the Power BI activity log was not
        # collected, or the caller predates this parameter) and suppresses the row, exactly
        # like the three Purview counts above; a MEASURED 0 suppresses it too, because a
        # count-only notice reading "0 guest accounts" is noise, not information. The
        # ORCHESTRATOR owns the computation (guest UPNs intersected with profiles whose
        # shared-workspace count is positive) -- this function only receives the result.
        [Parameter()][int]$PbiGuestConsumerCount = -1,
        # PR C (C3): the Power BI capacity-trade tenant row. CandidateCount is the MEASURED
        # population -- PBI_VIEWER_BLOCKED cards whose blocker is NotOnCapacity on a COMPLETE
        # log, counted by the orchestrator from the card's own Metadata facts (Sol verdict 1);
        # -1 unmeasured and 0 both suppress the row. QualifyingCapacityState is an int, NOT a
        # bool: -1 unmeasured / 0 measured none / 1 measured present -- a bool default would
        # read an uncollected log as "no capacity" and price a purchase the tenant may already
        # own (Sol verdict 2). Both default to the unmeasured sentinel so every pre-existing
        # caller and fixture renders no row; the .txt twin gates on the same two values.
        [Parameter()][int]$PbiCapacityCandidateCount = -1,
        [Parameter()][int]$PbiQualifyingCapacityState = -1,
        # PR 3 (audit-log Copilot intensity): the tenant-wide state of the Purview audit log's copilot family, read ONCE by the orchestrator
        # (Helpers' Get-AuditLogCopilotSummaryState) and handed to BOTH generators the way the Purview and Power BI counts travel. 'Unread'
        # (the default) writes NOTHING audit-driven: no state row and no bucket row, whatever the other two parameters say. 'Measured' writes the
        # state row and the four day buckets, 'Observed' the state row (with its reason) and the two observed / unread buckets -- see
        # Get-LoaCopilotAuditView.
        # A string, never a bool: the state has three values and an unknown one reads as Unread, the only answer that adds nothing.
        [Parameter()][string]$CopilotAuditState = 'Unread',
        [Parameter()][string]$CopilotAuditReason = '',
        [Parameter()][string]$CopilotAuditWindow = ''
    )

    $execRows = [System.Collections.Generic.List[PSCustomObject]]::new()

    # -- Helper to add a row --
    $addRow = { param($tier, $category, $users, $amount, $pct)
        # Round numeric amounts here, not at each caller: adding two already-rounded
        # [double] category sums (Duplicate Coverage + Overlapping License) produced
        # 413.15999999999997 in the customer exec CSV. Blank stays blank so
        # informational rows are not coerced to 0.00. Sub-tier rows pass
        # StatusDisplay ("LockedOut", "Enabled (Trial)") through this column --
        # those strings must not be cast to decimal.
        $amtOut = $amount
        if ($null -ne $amount -and $amount -isnot [string]) {
            # + 0.00d pads the decimal to two places: Round keeps the scale it was given, so a
            # 229.2 rendered "229,2" in the customer exec CSV beside "705,96" (2026-10-01).
            $amtOut = [math]::Round([decimal]$amount, 2) + 0.00d
        }
        $execRows.Add([PSCustomObject]@{
            Tier = $tier; Category = $category; Users = $users
            'Annual Amount (EUR)' = $amtOut; 'Pct of Spend' = $pct
        })
    }

    # -- Compute totals from user rows --
    $totalUsers = $UserRows.Count
    $licensedRows = @($UserRows | Where-Object { $_.'Assigned Licenses' -ne '[UNLICENSED]' -and $_.'Assigned Licenses' -ne '[NOT IN DIRECTORY]' })
    $totalAnnualSpend = ($licensedRows | Measure-Object -Property 'Annual License Cost (EUR)' -Sum).Sum
    if (-not $totalAnnualSpend) { $totalAnnualSpend = 0 }
    $totalAnnualSpend = [math]::Round($totalAnnualSpend, 2)
    # Two terms the audit COUNTS and does not ASSESS join the spend (Get-LoaSpendCountedNotAssessed): the Dynamics
    # 365 app licences ('Unassessed Licence Cost (EUR)' on the user rows) and the tenant-level subscriptions, which
    # no user row carries. 'Annual License Cost (EUR)' is the ASSESSABLE cost, so without them the bill read short.
    # Nothing here is a saving, so the headline below is untouched; only its percentage has a larger spend under it.
    $spendNotAssessed = Get-LoaSpendCountedNotAssessed -UserRows $UserRows -SubscribedSkus $SubscribedSkus
    $totalAnnualSpend = [math]::Round($totalAnnualSpend + $spendNotAssessed.UnassessedSpend + $spendNotAssessed.TenantLevelSpend, 2)

    $totalSavings = ($UserRows | Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum
    if (-not $totalSavings) { $totalSavings = 0 }

    # -- Category-based counters (group by Assessment Category) --
    $catGroups = $UserRows | Where-Object { $_.'Assessment Category' -and $_.'Assessment Category' -ne 'No Findings' -and $_.'Assessment Category' -ne 'Unlicensed' } |
        Group-Object 'Assessment Category'
    $catLookup = @{}
    foreach ($g in $catGroups) {
        $catLookup[$g.Name] = @{
            Count = $g.Count
            Savings = [math]::Round(($g.Group | Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum, 2)
        }
    }
    $catCount = { param($name) if ($catLookup.ContainsKey($name)) { $catLookup[$name].Count } else { 0 } }
    $catSavings = { param($name) if ($catLookup.ContainsKey($name)) { $catLookup[$name].Savings } else { 0 } }

    # -- Tag-based distinct-user counter --
    # The 'Assessment Category' column only holds each user's PRIMARY (lowest-priority-
    # number) category, so a low-priority finding that loses the primary contest (e.g. an
    # EXO_KIOSK candidate whose primary became 'Compliance Gap') was invisible to $catCount.
    # The previous $tagCount matched ALL-CAPS prose ('DORMANT CLOUD PC' etc.) that the
    # advisory-tone rec text no longer contains, so it returned 0 for every tenant.
    # $tagCount now counts DISTINCT users carrying ANY of the given structured tags from
    # the 'All Tags' column (the same source the heatmap uses) -- multi-tag rows union
    # without double-counting a user.
    $tagUsers = @{}
    $tagUsersLicensed = @{}
    $tagUsersUnlicensed = @{}
    foreach ($_u in $UserRows) {
        $_at = $_u.'All Tags'
        if (-not $_at) { continue }
        $_upn = $_u.'User Principal Name'
        $_lic = "$($_u.'Assigned Licenses')"
        $_isLic = ($_lic -ne '[UNLICENSED]' -and $_lic -ne '[NOT IN DIRECTORY]')
        foreach ($_t in ($_at -split ';\s*')) {
            $_tt = $_t.Trim()
            if (-not $_tt) { continue }
            if (-not $tagUsers.ContainsKey($_tt)) {
                $tagUsers[$_tt] = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            }
            [void]$tagUsers[$_tt].Add($_upn)
            $_dest = if ($_isLic) { $tagUsersLicensed } else { $tagUsersUnlicensed }
            if (-not $_dest.ContainsKey($_tt)) {
                $_dest[$_tt] = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            }
            [void]$_dest[$_tt].Add($_upn)
        }
    }
    $tagCount = {
        param([string[]]$tags)
        $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($t in $tags) {
            if ($tagUsers.ContainsKey($t)) { foreach ($x in $tagUsers[$t]) { [void]$set.Add($x) } }
        }
        $set.Count
    }
    $tagCountLicensed = {
        param([string[]]$tags)
        $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($t in $tags) {
            if ($tagUsersLicensed.ContainsKey($t)) { foreach ($x in $tagUsersLicensed[$t]) { [void]$set.Add($x) } }
        }
        $set.Count
    }
    $tagCountUnlicensed = {
        param([string[]]$tags)
        $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($t in $tags) {
            if ($tagUsersUnlicensed.ContainsKey($t)) { foreach ($x in $tagUsersUnlicensed[$t]) { [void]$set.Add($x) } }
        }
        $set.Count
    }
    # B3: distinct users carrying ANY of $tags and NONE of $excluded. The Shared Mailbox
    # display row counts 020's removable SHARED_MAILBOX carriers only -- a row that also
    # carries SHARED_MAILBOX_RETAIN or SHARED_MAILBOX_HOLD is told to KEEP the licence and
    # must not be counted under a "no license needed" label. Same union-then-subtract
    # shape as $tagCount so the two can never disagree about who carries a tag.
    $tagCountExcluding = {
        param([string[]]$tags, [string[]]$excluded)
        $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($t in $tags) {
            if ($tagUsers.ContainsKey($t)) { foreach ($x in $tagUsers[$t]) { [void]$set.Add($x) } }
        }
        foreach ($t in $excluded) {
            if ($tagUsers.ContainsKey($t)) { foreach ($x in $tagUsers[$t]) { [void]$set.Remove($x) } }
        }
        $set.Count
    }
    # Tag-based savings sum (parallel to $tagCount): sums each distinct user's row savings
    # ONCE across the given tags. Needed where one Category covers several distinct savings
    # tags (e.g. 'License Arbitrage' = E1_TO_BASIC + E3_TO_E1 + E3_TO_BP + APPS_ARBITRAGE) so
    # a per-tag display row shows ITS OWN savings, not the whole category's (audit #9).
    $tagSavings = {
        param([string[]]$tags)
        $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($t in $tags) {
            if ($tagUsers.ContainsKey($t)) { foreach ($x in $tagUsers[$t]) { [void]$set.Add($x) } }
        }
        if ($set.Count -eq 0) { return 0 }
        [math]::Round((($UserRows | Where-Object { $set.Contains("$($_.'User Principal Name')") } |
            Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum + 0), 2)
    }
    # BF-152: per-TAG savings sum. $tagSavings above books each tag-carrier's WHOLE row, so a
    # display row for one tag could print euros a co-fired finding on the same row earned --
    # and the same euros could show on both a $catSavings row and a $tagSavings row. This
    # helper reads CSV column 98's per-rec slices instead (see Get-LoaTagSliceIndex for the
    # format and the RAW pre-cap caveat) and sums only the named tag's own slices.
    # Rows from a CSV trimmed of column 98 have no slices, so they fall back to $tagSavings'
    # whole-row behaviour -- the repo's back-compat idiom, and better than reporting 0.
    # Deliberately NOT applied to $tagSavings itself: its Copilot-row consumers keep the
    # PR #31 whole-row semantics (recorded scope decision, pinned by test).
    $tagSliceIndex = Get-LoaTagSliceIndex -UserRows $UserRows
    $tagSliceSavings = {
        param([string[]]$tags)
        [decimal]$sum = 0
        foreach ($t in $tags) {
            if ($tagSliceIndex.SliceTotals.ContainsKey($t)) { $sum += $tagSliceIndex.SliceTotals[$t] }
        }
        $legacy = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($t in $tags) {
            if ($tagSliceIndex.LegacyTagUsers.ContainsKey($t)) {
                foreach ($x in $tagSliceIndex.LegacyTagUsers[$t]) { [void]$legacy.Add($x) }
            }
        }
        if ($legacy.Count -gt 0) {
            $sum += (($UserRows | Where-Object { $legacy.Contains("$($_.'User Principal Name')") } |
                Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum + 0)
        }
        [math]::Round($sum, 2)
    }

    # -- Unassigned license pool --
    $unassignedPool = [System.Collections.Generic.List[PSCustomObject]]::new()
    $unassignedPoolTotal = [decimal]0
    if ($SubscribedSkus) {
        foreach ($sku in $SubscribedSkus) {
            if (-not $sku) { continue }
            $total = $sku.PrepaidUnits.Enabled + $sku.PrepaidUnits.Warning
            $consumed = $sku.ConsumedUnits
            $unassigned = $total - $consumed
            if ($unassigned -le 0) { continue }
            if ($sku.CapabilityStatus -ne 'Enabled') { continue }
            # A tenant-level subscription never enters the pool (licence data cannot show whether a capacity is
            # used); it is counted once, in the spend (Get-LoaSpendCountedNotAssessed). The catalogue list and
            # the subscription's own AppliesTo flag decide together (Test-SkuIsTenantLevel), so a part number
            # that is in only one of them cannot be counted in the spend AND the pool.
            if (Test-SkuIsTenantLevel -Sku $sku.SkuPartNumber -SubscribedSkus @($sku)) { continue }
            # Licensed per onboarded server: consumedUnits never counts those, so its "unassigned"
            # seats are no evidence of waste (Test-SkuIsPerServerLicense).
            if (Test-SkuIsPerServerLicense -Sku $sku.SkuPartNumber) { continue }
            $price = Get-SkuMonthlyPrice $sku.SkuPartNumber
            if ($price -le 0) { continue }
            $annualWaste = [math]::Round($price * 12 * $unassigned, 2)
            $unassignedPool.Add([PSCustomObject]@{
                FriendlyName = Resolve-SkuFriendlyName $sku.SkuPartNumber
                Total = $total; Unassigned = $unassigned; AnnualWaste = $annualWaste
            })
            $unassignedPoolTotal += $annualWaste
        }
    }

    # -- Teams Rooms Pro -> Basic: the second tenant-level amount in the headline (owner decision 2026-10-11) --
    # Until then the saving was printed on its own Tenant row and counted in NO reconciled figure, so the exec
    # CSV showed a tenant saving the headline did not. It now joins Estimated Optimization Potential beside the
    # unassigned-seat pool: both are tenant-level euros that no per-user row books. NO DOUBLE COUNT with the
    # per-room cards: 160-RoomEquipment books only the NON-room licences a room holds ($userNonRoomSkus), and
    # its "Option 1/2 ... Teams Rooms Basic" prose is Savings 0, so no user row ever books a Rooms Pro licence's
    # own cost and nothing needs netting. Read ONCE, here, through the helper the remediation plan shares
    # (Get-TeamsRoomsBasicOpportunity), and used again by the Tenant rows and the reconciliation further down.
    $teamsRooms = Get-TeamsRoomsBasicOpportunity -Skus $SubscribedSkus
    $totalMoneyOnTable = [math]::Round($totalSavings + $unassignedPoolTotal + $teamsRooms.AnnualSavings, 2)
    # Total spend includes unassigned pool waste (matches monolith: totalMonthlySpend*12 + unassigned).
    # The Rooms amount does NOT move this denominator: the Pro seats are consumed seats, already inside
    # $totalAnnualSpend.
    $totalAnnualSpendWithPool = [math]::Round($totalAnnualSpend + $unassignedPoolTotal, 2)
    $wastePercentage = if ($totalAnnualSpendWithPool -gt 0) { [math]::Round($totalMoneyOnTable / $totalAnnualSpendWithPool * 100, 1) } else { 0 }

    # -- Overview --
    if ($TenantDisplayName) { & $addRow "Overview" "Tenant" $TenantDisplayName "" "" }
    & $addRow "Overview" "Total Annual M365 Spend" $totalUsers $totalAnnualSpendWithPool "100.0%"
    & $addRow "Overview" "Estimated Optimization Potential" "" $totalMoneyOnTable "$wastePercentage%"

    # -- Tier 1 --
    & $addRow "Tier 1" "Dormant Accounts (no sign-in >$InactiveSignInDays days)" (& $catCount "Dormant") (& $catSavings "Dormant") ""
    # 040's DORMANT_ADMIN card (Tier 1, the admin's whole licence; the admin's base DORMANT card books
    # 0) carries its own category, so the Dormant row above never read it and, until 2026-11-08, no
    # Tier 1 line named it and its euros sat in TIER 2 SUBTOTAL. Primary partition, like the Dormant
    # row: 039 outranks every other money card on the account, so count and money are one population.
    & $addRow "Tier 1" "Dormant Admin Review (admin account, no interactive sign-in >$InactiveSignInDays days)" (& $catCount "Dormant Admin Review") (& $catSavings "Dormant Admin Review") ""
    & $addRow "Tier 1" "Disabled Accounts (sign-in blocked)" (& $catCount "Disabled Account") (& $catSavings "Disabled Account") ""
    # BF-142: 050-NoActivity's BACKGROUND_SYNC arms now carry their own Category
    # ('Background Sync Only') so the dashboards can attribute their euros to the sync lens
    # rather than to "no app activity in period". This display row still covers the whole
    # zero-usage population, so it sums BOTH categories -- the two-category precedent from
    # the Teams Phone row (the two-catSavings sum further down this function). Count and money must move together, or the row's Users
    # and Amount describe different populations.
    & $addRow "Tier 1" "Zero M365 Usage (no app activity in period)" ((& $catCount "No Activity") + (& $catCount "Background Sync Only")) ((& $catSavings "No Activity") + (& $catSavings "Background Sync Only")) ""
    # Tag-based Users sweep (2026-07-13): the Users column of every row whose scenario
    # can LOSE the primary-category contest (priority > ~50, or emitted alongside
    # higher-priority findings) counts DISTINCT users via $tagCount -- a real run showed
    # GUEST_REVIEW (priority 125) reading 0 of 2 and BIZ_DOWNGRADE (145) 0 of 40. The
    # MONEY columns deliberately stay $catSavings (primary-partition): a demoted user's
    # euros are booked once under their primary row, with OTHER SAVINGS reconciling the
    # remainder -- switching money to tags would double-book across display rows (the
    # PR #31 Copilot precedent). Never-demoted high-priority rows (Dormant/Disabled/
    # Never Signed In/No Activity/Automation) keep $catCount, where tag- and
    # primary-based counts are identical by construction. B3 (run 20260903_100239)
    # moved Shared Mailbox / Non-Human Premium / Duplicate Licenses / Teams Phone to the
    # col-98 slice read -- see the notes beside each row.
    # PR A (2026-07-24): parenthetical widened -- standalone MCOMEETADV (Audio Conferencing)
    # reclaims have landed under the Shelfware/INACTIVE_ADDON category since PR #113 item C
    # (095-Shelfware.ps1's dedicated MCOMEETADV branch); the old "PBI Pro" wording lied by
    # omission for those users.
    # Count is tag-based, money is category-based. Under the single-claimant rule a user's
    # INACTIVE_ADDON euros are usually booked under a DIFFERENT primary category (the capped
    # row total), leaving this row printing "N users / 0.00" for a finding worth real money --
    # run 20260831_081535 printed "1 user / EUR 0,00" for a EUR 145.20 idle Power BI Pro seat.
    # A printed zero asserts there is nothing here; blank says the euros sit elsewhere, which
    # is exactly the treatment the Copilot Watchlist row already gets. Blank contributes
    # nothing to $tier1Total (derived independently in Export-OptimizationSummaryText), so reconciliation is untouched.
    # The LABEL stays byte-identical -- it is pinned, and the explanatory wording belongs in
    # the .txt zero branch where no pin constrains it.
    # The test is -ne 0, NOT -gt 0: compliance netting can in principle drive a category
    # total negative, and a negative is a real figure that must be shown, not softened into
    # "may be attributed elsewhere". Only an exact zero means "nothing booked under this
    # category", which is the one case the blank is for.
    $shelfwareSavings = & $catSavings "Shelfware"
    & $addRow "Tier 1" "Unused Premium Add-Ons (Visio/Project/PBI/Audio Conf)" (& $tagCount @('INACTIVE_ADDON')) $(if ($shelfwareSavings -ne 0) { $shelfwareSavings } else { "" }) ""
    & $addRow "Tier 1" "Copilot Reclaim (zero usage & zero readiness)" (& $catCount "Copilot Reclaim") (& $catSavings "Copilot Reclaim") ""
    # The category name stays (it is the assessment category); only the parenthesis changed (owner decision 2026-10-24, ledger I3-5): the WATCHLIST population holds the
    # holders whose usage report was never downloaded and the holders the confirmed audit log shows using Copilot, so no label may say "zero usage". The same words are on
    # the dashboard's tile, subtitle and guide entry and on the two .txt lines below; the Reclaim label above is untouched.
    & $addRow "Tier 1" "Copilot At Risk (Copilot adoption to review, active in M365)" (& $catCount "Copilot At Risk") (& $catSavings "Copilot At Risk") ""
    # B3 (run 20260903_100239): this label promises the REMOVABLE finding (020's
    # SHARED_MAILBOX card), but $catCount/$catSavings("Shared Mailbox") booked every row
    # whose PRIMARY is that category -- including 020's SHARED_MAILBOX_RETAIN cards, which
    # say the opposite, and the co-fired 025 NON_HUMAN_PREMIUM money riding on those rows
    # (two RETAIN rows printed here as "2 users / 292.80" while every euro was 025's SPB ->
    # EXO Plan 2 delta). Users = carriers of SHARED_MAILBOX minus any RETAIN/HOLD carrier;
    # Amount = the SHARED_MAILBOX slice only (Get-LoaTagSliceIndex three-state contract).
    # DISPLAY ONLY -- the Tier 1 subtotal below still partitions by primary category.
    # 2026-11-08: 020's Defender for Office 365 swap also books under SHARED_MAILBOX, at Tier 2 and
    # keeping a licence, so its rows ($sharedMbxSwap, Get-LoaSharedMailboxSwapView) leave this line --
    # users and slice both -- and get their own Tier 2 line below; their money left TIER 1 SUBTOTAL too.
    $sharedMbxSwap = Get-LoaSharedMailboxSwapView -UserRows $UserRows
    & $addRow "Tier 1" "Shared Mailbox (no license needed under 50 GB)" ((& $tagCountExcluding @('SHARED_MAILBOX') @('SHARED_MAILBOX_RETAIN','SHARED_MAILBOX_HOLD')) - $sharedMbxSwap.Users) ((& $tagSliceSavings @('SHARED_MAILBOX')) - $sharedMbxSwap.SharedMailboxSlice) ""
    & $addRow "Tier 1" "Never Signed In (no Entra sign-in record)" (& $catCount "Never Signed In") (& $catSavings "Never Signed In") ""
    & $addRow "Tier 1" "Shared Mailbox Candidate (UserMailbox acting as group endpoint)" (& $catCount "Shared Mailbox Candidate") (& $catSavings "Shared Mailbox Candidate") ""
    & $addRow "Tier 1" "Automation Account (service-account UPN pattern or non-interactive auth)" (& $catCount "Automation Account") (& $catSavings "Automation Account") ""
    & $addRow "Tier 1" "Guest Users with Paid Licenses" (& $tagCount @('GUEST_REVIEW')) (& $catSavings "Guest Account Review") ""
    # B3: 025 (Priority 25) never wins the primary slot against 020 (Priority 20) on a
    # shared mailbox, so the primary-category read printed "0 users / 0" for a finding
    # the .txt QUICK WINS already counted by tag. Tag-based count + own slice (the PR #31
    # Copilot-row precedent); the euros this row shows are the ones the Shared Mailbox
    # row above no longer relabels.
    & $addRow "Tier 1" "Non-Human Premium (shared/room on premium suite)" (& $tagCount @('NON_HUMAN_PREMIUM')) (& $tagSliceSavings @('NON_HUMAN_PREMIUM')) ""
    # LICENSE_ERROR deliberately excluded: it shares 281's default category (the old
    # catCount incidentally counted it here) but a failed assignment is not a duplicate
    # license -- it has its own "License Assignment Errors" row in the Admin section.
    # B3: OVERLAPPING is 281's direct+group hygiene tag (always Savings 0) with its own
    # count-only Tenant row below; it is not a duplicate licence and must not feed this
    # label. The old $catSavings sum over BOTH categories printed 734.76 on run
    # 20260903_100239, of which 20.76 was DUPLICATE money -- the rest was a PBI_SHELFWARE
    # slice and two CPC_LOW_USAGE slices riding on Overlapping-License-primary rows
    # (that scenario was Priority 115 until 2026-09-03, so a EUR 0 hygiene card outranked
    # 150 and won primary over a Cloud PC downsize -- it is now 281 and cannot). Users and
    # Amount describe one population: the 070 tags.
    & $addRow "Tier 1" "Duplicate Licenses (standalone included in suite)" (& $tagCount @('DUPLICATE','DUPLICATE_REVIEW')) (& $tagSliceSavings @('DUPLICATE','DUPLICATE_REVIEW')) ""
    & $addRow "Tier 1" "Exchange Shelfware (standalone EXO, zero email)" (& $tagCount @('EXO_SHELFWARE')) (& $catSavings "Exchange Shelfware") ""
    # Finding #14 (2026-07-20): 'Teams Standalone Shelfware' (091 -- Tier=1 in its
    # full-reclaim branch, which fires only when the standalone Teams SKU is the user's
    # SOLE paid SKU, PR #93; co-holder branches emit Tier 2 with partial savings under
    # the SAME category, and like every sibling row here the partition is by primary
    # CATEGORY, not per-rec Tier) had no named display row anywhere and was absent from
    # the $tier1Savings inclusion list below, so its euros landed anonymously in TIER 2
    # SUBTOTAL despite the rec's own Tier=1. Now has its own row, matching every
    # sibling Tier-1 category.
    & $addRow "Tier 1" "Teams Standalone Shelfware (standalone Teams SKU with no measured Teams usage)" (& $tagCount @('TEAMS_STANDALONE_SHELFWARE')) (& $catSavings "Teams Standalone Shelfware") ""

    # Note: "Copilot At Risk" is intentionally excluded from the Tier 1 subtotal.
    # It is advisory only (savings=0 by design), matching v0.7 behavior.
    # 'Shared Mailbox Candidate' and 'Automation Account' added to Tier 1 -- both
    # are full-reclaim recommendations (Tier=1 in their scenarios) so they belong
    # in the Quick Wins subtotal alongside Never Signed In etc.
    # 'Background Sync Only' added (BF-142): 050's abandoned-device arm is Tier=1 and books
    # the full AnnualCost, so it belongs here exactly as it did while it shared the
    # 'No Activity' category. Omitting it would ALSO have added its euros to $tier2Savings
    # below (a -notin list), double-booking them across both subtotals.
    # 'Overlapping License' REMOVED (run 20260903_135829): 281-OverlappingLicense books
    # Savings 0 on both arms, so every euro on such a primary belongs to a co-fired finding
    # -- 568.80 of Tier-2 Cloud PC downsize money read as Quick Wins on that run. It stays in
    # the Tier-2 exclusion list below, which is the 'Compliance Gap' / 'Copilot At Risk'
    # treatment: never in a subtotal, and any money that ever lands on such a primary
    # surfaces LOUDLY in the OTHER SAVINGS reconciliation row instead of joining Quick Wins.
    # 2026-11-08: both lists and the 020 swap exception live at module scope
    # ($script:LoaTier1Categories, Get-LoaTierSubtotal), shared with Export-OptimizationSummaryText;
    # 'Dormant Admin Review' joined them.
    $tierSubtotals = Get-LoaTierSubtotal -UserRows $UserRows
    $tier1Savings = $tierSubtotals.Tier1
    $tier1Pct = if ($totalAnnualSpendWithPool -gt 0) { [math]::Round($tier1Savings / $totalAnnualSpendWithPool * 100, 1) } else { 0 }
    & $addRow "Tier 1" "TIER 1 SUBTOTAL" "" ([math]::Round($tier1Savings, 2)) "$tier1Pct%"

    # Unassigned licenses -- paid, enabled, per-user SKUs only. Mirrors the Pool-Waste
    # filter so the Tier 1 list does not surface free/trial/tenant-capacity SKUs as
    # "waste" (e.g. Microsoft Stream 1,000,000/1,000,000, Fabric (Free), Power Automate
    # Free, 10k-seat developer/trial SKUs) -- those carry no list price and are noise. A
    # licence counted per onboarded server is skipped too, as in the pool
    # (Test-SkuIsPerServerLicense): its "unassigned" seats are not unassigned.
    foreach ($uLic in ($SubscribedSkus | Sort-Object SkuPartNumber)) {
        if ($uLic.CapabilityStatus -ne 'Enabled') { continue }
        if (Test-SkuIsTenantLevel -Sku $uLic.SkuPartNumber -SubscribedSkus @($uLic)) { continue }
        if (Test-SkuIsPerServerLicense -Sku $uLic.SkuPartNumber) { continue }
        if ((Get-SkuMonthlyPrice $uLic.SkuPartNumber) -le 0) { continue }
        $total = $uLic.PrepaidUnits.Enabled + $uLic.PrepaidUnits.Warning
        $unassigned = $total - $uLic.ConsumedUnits
        if ($unassigned -gt 0) {
            $friendly = Resolve-SkuFriendlyName $uLic.SkuPartNumber
            & $addRow "Tier 1" "Unassigned Licenses: $friendly ($unassigned/$total)" $unassigned "" ""
        }
    }

    # -- Tier 2 --
    # BF-173 (2026-08-28): the Amount switches from $catSavings to the per-tag slice sum so
    # that it describes the SAME population as the Users column beside it. $catSavings books
    # the WHOLE row of every user whose PRIMARY category is 'Frontline Right-Sizing', which
    # both smuggles co-fired findings' euros onto this row and drops a Frontline slice earned
    # by a user whose primary went elsewhere (run 20260828_174043: a FRONTLINE_RESCUE slice of
    # 27.12 sat on a Stale-Sign-In-primary row and reached no exec row at all, while the row
    # showed 10 tag carriers against money summed over 9 primary rows). Slices are RAW pre-cap
    # and DISPLAY-ONLY -- the Tier 2 subtotal below still derives independently (BF-152
    # contract). Tag list is deliberately identical to the Users column's.
    & $addRow "Tier 2" "E3/E5 to Frontline F1/F3 (web/mobile only users)" (& $tagCount @('FRONTLINE','FRONTLINE_RESCUE','FRONTLINE_BLOCKED')) (& $tagSliceSavings @('FRONTLINE','FRONTLINE_RESCUE','FRONTLINE_BLOCKED')) ""
    & $addRow "Tier 2" "Business Standard to Basic (no desktop apps used)" (& $tagCount @('BIZ_DOWNGRADE','BIZ_BASIC_REVIEW')) (& $catSavings "Business Downgrade") ""
    & $addRow "Tier 2" "Exchange Plan 2 to Plan 1 (mailbox under 50 GB)" (& $tagCount @('EXO_RIGHTSIZE')) (& $catSavings "EXO Right-Sizing") ""
    # 2026-11-08: 020's Defender for Office 365 swap (Tier 2: the licence goes, a Defender P1 add-on
    # keeps the protection) had no line of its own; it rode the Tier 1 "no license needed" line and
    # TIER 1 SUBTOTAL. Amount = the swap rows' whole-row savings, i.e. exactly what TIER 2 SUBTOTAL
    # holds for them (Get-LoaTierSubtotal), so the residual never carries this money unnamed.
    & $addRow "Tier 2" "Shared Mailbox to Defender for Office 365 P1 add-on (under 50 GB, in a Defender policy)" $sharedMbxSwap.Users $sharedMbxSwap.Savings ""
    & $addRow "Tier 2" "E3 + Add-Ons to E5 Upgrade (cheaper as E5)" (& $tagCount @('SUITE_INVERSION','E5_CONSOLIDATION')) (& $catSavings "Suite Inversion") ""
    & $addRow "Tier 2" "O365+EMS+Windows to M365 Bundle (cheaper combined)" (& $tagCount @('BUNDLE')) (& $catSavings "Bundle Consolidation") ""
    & $addRow "Tier 2" "O365 E1 to Business Basic (same features, lower cost)" (& $tagCount @('E1_TO_BASIC')) (& $tagSliceSavings @('E1_TO_BASIC')) ""
    # run-review item C (2026-07-24): 250-AudioConfShelfware emits AUDIO_CONF_SHELFWARE
    # ONLY for E5-BUNDLED Audio Conferencing; the standalone MCOMEETADV add-on is 095's
    # INACTIVE_ADDON territory (rolled into the Tier-1 'Unused Premium Add-Ons' row). The
    # old bare label read as covering every MCOMEETADV seat on the fresh live run -- the
    # scope note keeps the reader from hunting standalone add-on findings here.
    & $addRow "Tier 2" "Inactive Audio Conferencing (E5-bundled; standalone add-ons under Unused Premium Add-Ons)" (& $tagCount @('AUDIO_CONF_SHELFWARE')) (& $catSavings "Inactive Audio Conferencing") ""
    # Teams Phone / Calling Plan row (2026-07-13): 105/106 findings previously had NO exec
    # row at all (22 users on the run that surfaced it).
    # B3 (run 20260903_100239): Amount is the slice sum over the SAME four tags the Users
    # column counts. The former primary-partition sum printed 145.20 here for a
    # PBI_SHELFWARE slice on a Teams-Phone-Review-primary row (TEAMS_PHONE itself books 0;
    # the calling-plan and right-size tags are the ones that can carry money). Display
    # only -- the Tier 2 subtotal derives independently.
    & $addRow "Tier 2" "Teams Phone / Calling Plan Review (unused or oversized PSTN)" (& $tagCount @('TEAMS_PHONE','TEAMS_PHONE_RIGHTSIZE','CALLING_PLAN_SHELFWARE','PSTN_RIGHTSIZE')) (& $tagSliceSavings @('TEAMS_PHONE','TEAMS_PHONE_RIGHTSIZE','CALLING_PLAN_SHELFWARE','PSTN_RIGHTSIZE')) ""
    & $addRow "Tier 2" "Web-Only Mailbox (EXO Plan 1, <2 GB)" (& $tagCount @('EXO_KIOSK')) (& $catSavings "Exchange Kiosk Candidate") ""
    & $addRow "Tier 2" "E3 to E1 (web/mobile only, mailbox <50 GB)" (& $tagCount @('E3_TO_E1')) (& $tagSliceSavings @('E3_TO_E1')) ""
    & $addRow "Tier 2" "M365 E3 to Business Premium (<300 seats, cheaper)" (& $tagCount @('E3_TO_BP')) (& $tagSliceSavings @('E3_TO_BP')) ""
    & $addRow "Tier 2" "F3 to F1 (empty mailbox & OneDrive)" (& $tagCount @('F3_TO_F1')) (& $catSavings "F3 to F1 Review") ""
    & $addRow "Tier 2" "E1/Business Basic to Frontline F1/F3 (web/mobile only)" (& $tagCount @('FRONTLINE_DOWNGRADE')) (& $catSavings "Frontline Downgrade") ""
    & $addRow "Tier 2" "Never Activated (license assigned, zero activations)" (& $tagCount @('NEVER_ACTIVATED')) (& $catSavings "Never Activated") ""
    & $addRow "Tier 2" "Apps Enterprise to Apps Business (under 300-seat cap)" (& $tagCount @('APPS_ARBITRAGE')) (& $tagSliceSavings @('APPS_ARBITRAGE')) ""
    & $addRow "Tier 2" "Standalone Desktop Apps (web/mobile only)" (& $tagCount @('STANDALONE_APPS')) "" ""
    & $addRow "Tier 2" "Bundle Consolidation (a la carte -> suite)" (& $tagCount @('BUNDLE_OPPORTUNITY')) (& $catSavings "Bundle Opportunity") ""
    & $addRow "Tier 2" "Business Premium Inversion (Standard + add-ons)" (& $tagCount @('FRANKENSTEIN','FRANKENSTEIN_FRONTLINE','FRANKENSTEIN_BUNDLE','BIZ_PREMIUM_INVERSION')) (& $catSavings "Frankenstein Suite") ""
    # Finding #13 (2026-07-20): this was the one isolated blank-amount gap among Tier-2
    # money-showing peers -- 'Windows License Waste' never reached catSavings, so the
    # row showed a count with no euros next to every sibling row that does. Fixed.
    & $addRow "Tier 2" "Windows License Waste (no Windows activation)" (& $tagCount @('WINDOWS_WASTE')) (& $catSavings "Windows License Waste") ""
    & $addRow "Tier 2" "E5 Voice Review (0 PSTN calls)" (& $tagCount @('E5_VOICE')) (& $catSavings "E5 Voice Review") ""
    # BF-173 (2026-08-28): same conversion as the Frontline row above -- count and money must
    # cover the same population. The measured case on run 20260828_174043: a TEAMS_UNBUNDLING-
    # primary row also carrying CPC_NEVER_SIGNED_IN booked its whole 486.24 here, of which
    # 452.40 was Cloud PC money; the 27 tag carriers' own TEAMS_UNBUNDLING slices sum to
    # 913.68, not the 1,196.88 $catSavings reported. Display-only, subtotal untouched.
    & $addRow "Tier 2" "Teams Unbundling (zero Teams activity on bundled suite)" (& $tagCount @('TEAMS_UNBUNDLING')) (& $tagSliceSavings @('TEAMS_UNBUNDLING')) ""
    # 226-IntuneDeviceStale's tags carry their own category, so catCount('Device Account
    # Review') never counted the stale-device half of this row's own title; the tag set
    # finally matches what the label claims. Finding #12 (2026-07-20): the Amount had the
    # identical gap -- 226's own euros book under that separate category, never read by
    # catSavings('Device Account Review') alone -- fixed with the same two-category sum
    # idiom (see the Zero M365 Usage row).
    # BF-025 (2026-08-16): the second term was 'Intune Shelfware', which is 225's category
    # (Intune assigned, ZERO enrolled devices) -- the opposite population to 226's. Renaming
    # 226's category to 'Intune Device Reclaim' means this term must be REPLACED, never
    # added alongside: keeping the old string would sum 225-primary rows' euros into a row
    # whose $tagCount does not count those users, which is the count-vs-money mismatch
    # finding #12 fixed in the other direction. It is invisible only because 225 books 0.
    & $addRow "Tier 2" "Device Account / Stale Intune device reclaim" (& $tagCount @('DEVICE_ACCOUNT','INTUNE_DEVICE_STALE','INTUNE_DEVICE_NEVER_SYNCED')) ((& $catSavings "Device Account Review") + (& $catSavings "Intune Device Reclaim")) ""
    # BF-173 / run-analysis observation (2026-08-28): 150-CloudPcUtilization's reclaim and
    # downsize findings had NO named exec row anywhere -- on run 20260828_174043 EUR 2,714.40
    # of Cloud PC money sat inside the TIER 2 SUBTOTAL with nothing naming it (2,262.00 under
    # the 'Dormant Cloud PC' category plus 452.40 hidden inside the Teams Unbundling row). The
    # 'Cloud PC' section rows further down stay COUNT-ONLY by design; this is the money row.
    # Slice-based for the same reason as the two rows above (BF-152 arbitrage precedent): a
    # carrier whose euros booked under another primary still shows its true Cloud PC portion.
    # DISPLAY ONLY -- it changes no subtotal (both subtotals derive from $UserRows directly).
    & $addRow "Tier 2" "Cloud PC Reclaim / Downsize (dormant, never-used, or low-usage Cloud PC)" (& $tagCount @('CPC_DORMANT','CPC_NEVER_SIGNED_IN','CPC_LOW_USAGE')) (& $tagSliceSavings @('CPC_DORMANT','CPC_NEVER_SIGNED_IN','CPC_LOW_USAGE')) ""
    # Task 6 (Power BI activity-log right-sizing): 176's Pro reclaim (zero activity in the
    # collected window) and its capacity-viewer-to-Free swap are both real per-user savings
    # bearing tags -- slice-based for the same reason as the two rows above, so a carrier
    # whose euros booked under another primary still shows its true Power BI portion. A
    # PBI_SHELFWARE card booked at 0 (truncated log, or unpriced) contributes 0 by construction.
    & $addRow "Tier 2" "Power BI Pro Unused / Viewer on Capacity -> Fabric (Free)" (& $tagCount @('PBI_SHELFWARE','PBI_VIEWER_FREE')) (& $tagSliceSavings @('PBI_SHELFWARE','PBI_VIEWER_FREE')) ""
    # B1 (178-PowerBiPpuActivityReview): its OWN row, not folded into the Pro row above --
    # Premium Per User is a different licence at a different price (EUR 20.80/mo vs 12.10),
    # and the two populations never overlap (176 exits on a PPU co-hold). Slice-based for
    # the same reason as its neighbours, so a carrier whose euros booked under another
    # primary still shows its true PPU portion. PBI_PPU_UNRESOLVED is deliberately absent:
    # it is always Savings 0 (an evidence gap), and counting it here would inflate the user
    # figure beside a money column it contributes nothing to.
    & $addRow "Tier 2" "Power BI PPU Right-Sizing (unused, or no Premium Per User workspace used)" (& $tagCount @('PBI_PPU_SHELFWARE','PBI_PPU_TO_PRO')) (& $tagSliceSavings @('PBI_PPU_SHELFWARE','PBI_PPU_TO_PRO')) ""
    # B3 (run 20260903_100239): ADMIN_REVIEW is unconditionally Savings=0 (060 never
    # assigns Savings -- its card asks the reader to restructure an admin's working
    # habits, not to reclaim a licence), so any euro figure here was always a co-fired
    # secondary finding's money (a PBI_OVERLAP slice on the run that surfaced it). Count-
    # only, mirroring the Stale Sign-In row below; a slice read that can never be non-zero
    # would be unfalsifiable, and its trimmed-CSV fallback would re-import the relabel.
    & $addRow "Tier 2" "Admin Review (admin account on paid productivity SKU)" (& $tagCount @('ADMIN_REVIEW')) "" ""
    & $addRow "Tier 2" "Forwarding Mailbox (forward-only or low-activity forwarding)" (& $tagCount @('FORWARDING_MAILBOX')) (& $catSavings "Forwarding Mailbox") ""
    & $addRow "Tier 2" "Non-Human Add-On (Copilot/Visio/PBI/Project on shared/room)" (& $tagCount @('NON_HUMAN_ADDON')) (& $catSavings "Non-Human Add-On") ""
    # run-review item B (2026-07-24): STALE_SIGNIN is unconditionally Savings=0
    # (040-Dormant.ps1 sets $rec.Savings = 0 on the card), so the $catSavings figure shown
    # here was ALWAYS a co-fired secondary finding's euros (e.g. an idle add-on reclaim on a
    # stale-primary row) -- never this tag's own money. Count-only, mirroring the Copilot
    # Watchlist row. The Tier-2 SUBTOTAL is computed independently and unchanged.
    & $addRow "Tier 2" "Stale Sign-In (workload activity but no recent sign-in)" (& $tagCount @('STALE_SIGNIN')) "" ""

    # 'Compliance Gap' is excluded from the Tier 2 subtotal: it is a Tier 3 category
    # (compliance-cost focus) and any savings on those rows come from secondary recs --
    # they would inflate the displayed Tier 2 total without a matching display line.
    # 'Teams Standalone Shelfware' excluded here too (finding #14, 2026-07-20): it now
    # joins the $tier1Savings inclusion list above, so it must be excluded from Tier 2's
    # sum or its euros would double-count across both subtotals and break the
    # Tier1+Tier2+Other+Pool reconciliation invariant.
    # 'Background Sync Only' excluded for the same reason (BF-142) -- it joins the Tier 1
    # inclusion list above.
    # 'Overlapping License' KEPT here after it left the Tier-1 inclusion list above (run
    # 20260903_135829): 281 books Savings 0, so any euro on such a primary is another
    # finding's, and it must feed NEITHER subtotal -- exactly the 'Compliance Gap' rule.
    # 2026-11-08: Get-LoaTierSubtotal (above) -- the same exclusions, plus 020's swap rows.
    $tier2Savings = $tierSubtotals.Tier2
    $tier2Pct = if ($totalAnnualSpendWithPool -gt 0) { [math]::Round($tier2Savings / $totalAnnualSpendWithPool * 100, 1) } else { 0 }
    & $addRow "Tier 2" "TIER 2 SUBTOTAL" "" ([math]::Round($tier2Savings, 2)) "$tier2Pct%"

    # -- Reconciliation --
    # Savings on rows whose PRIMARY category is neither a Tier 1 category nor counted in the
    # Tier 2 subtotal (e.g. a 'Compliance Gap'-primary row that also carries a secondary
    # reclaim) are in $totalSavings -- and therefore in the headline Estimated Optimization
    # Potential -- but in NEITHER subtotal above. Surface that remainder explicitly so
    # Tier 1 + Tier 2 + Other + Pool + Tenant right-sizing reconciles exactly to Estimated Optimization
    # Potential (no silent under-sum a customer auditing the columns would catch). Emitted only when
    # non-zero so a clean tenant shows no spurious line. The fifth term, the Teams Rooms Pro -> Basic
    # amount, is NOT in $totalSavings (it is a tenant-level figure, not a user row): $otherSavings below
    # is computed from $totalSavings alone and must never absorb it, or the TENANT RIGHT-SIZING TOTAL row
    # further down would be counted twice.
    $otherSavings = [math]::Round($totalSavings - ($tier1Savings + $tier2Savings), 2)
    if ($otherSavings -gt 0) {
        $otherPct = if ($totalAnnualSpendWithPool -gt 0) { [math]::Round($otherSavings / $totalAnnualSpendWithPool * 100, 1) } else { 0 }
        & $addRow "Tier 2" "OTHER SAVINGS (Tier-3-primary rows with secondary reclaim)" "" $otherSavings "$otherPct%"
    }

    # -- Pool Waste --
    foreach ($p in $unassignedPool) {
        $poolPct = if ($totalAnnualSpendWithPool -gt 0) { "$([math]::Round($p.AnnualWaste / $totalAnnualSpendWithPool * 100, 1))%" } else { "" }
        & $addRow "Pool" "$($p.FriendlyName) ($($p.Unassigned)/$($p.Total) unassigned)" $p.Unassigned $p.AnnualWaste $poolPct
        # Note: per-device Intune sub-bullets (assigned-but-stale / never-synced) were
        # previously rendered here but caused a double-count -- those licenses are ASSIGNED
        # (not unassigned) and the per-user reclaim savings are already counted in the
        # Tier 2 "Device account / Stale Intune device reclaim" line. The Unassigned
        # Licenses tile must only show truly-unassigned seats.
    }
    if ($unassignedPool.Count -gt 0) {
        & $addRow "Pool" "POOL WASTE TOTAL" "" ([math]::Round($unassignedPoolTotal, 2)) ""
    }

    # -- Spend counted, not assessed (owner decision 2026-10-12) --
    # Tier 'Spend': the money inside Total Annual M365 Spend that no scenario books -- bar one part, below. The heatmap filters
    # its rows by Tier and ignores this one, the Word report reads the .txt twin (SPEND COUNTED, NOT ASSESSED), the workbook
    # copies the rows as they are. The rows sit OUTSIDE the savings reconciliation by construction: none of them feeds
    # $tier1Savings, $tier2Savings, $otherSavings, the pool or the Rooms term, and the headline is not one of the terms
    # -- pinned by test. One row per priced tenant-level subscription, their total, one row for the Dynamics 365 app
    # licences, and a count-only row (empty Amount) for an Enabled tenant-level subscription with no list price. The
    # block appears only when one of the two spend terms is above zero.
    # THE PART THAT IS BOOKED (owner decision 2026-10-12, the second one): a whole-account removal that rests on sign-in
    # evidence alone claims the Dynamics 365 licence of an account that is dead on every channel, so part of the Dynamics
    # spend IS in the user rows' savings (and so in the Tier 1 subtotal and the headline, through the rows). The row keeps
    # its amount -- the counted spend, which is what the Total Annual M365 Spend above holds -- and its label says how much
    # of it is booked for removal and on how many accounts. Nothing is added to the reconciliation: the claim is inside the rows.
    if ($spendNotAssessed.UnassessedSpend -gt 0 -or $spendNotAssessed.TenantLevelSpend -gt 0) {
        $spendPct = { param($amount) if ($totalAnnualSpendWithPool -gt 0) { "$([math]::Round($amount / $totalAnnualSpendWithPool * 100, 1))%" } else { "" } }
        foreach ($tl in $spendNotAssessed.TenantLevel) {
            & $addRow "Spend" "Tenant-level subscription: $($tl.FriendlyName)" $tl.Units $tl.Annual (& $spendPct $tl.Annual)
        }
        foreach ($tu in $spendNotAssessed.TenantLevelUnpriced) {
            & $addRow "Spend" "Tenant-level subscription: $($tu.FriendlyName) (no list price)" $tu.Units "" ""
        }
        if (@($spendNotAssessed.TenantLevel).Count -gt 0) {
            & $addRow "Spend" "TENANT-LEVEL SUBSCRIPTIONS TOTAL" "" $spendNotAssessed.TenantLevelSpend (& $spendPct $spendNotAssessed.TenantLevelSpend)
        }
        if ($spendNotAssessed.UnassessedSpend -gt 0) {
            $dynamicsSpendLabel = "Unassessed app licences (Dynamics 365): $($spendNotAssessed.UnassessedAccounts) account(s)"
            if ($spendNotAssessed.UnassessedClaimed -gt 0) {
                $dynamicsSpendLabel += ", of which $([char]0x20AC)$($spendNotAssessed.UnassessedClaimed.ToString('N2'))/yr on $($spendNotAssessed.UnassessedClaimedAccounts) disabled, dormant or never-signed-in account(s) is booked for removal"
            }
            & $addRow "Spend" $dynamicsSpendLabel $spendNotAssessed.UnassessedAccounts $spendNotAssessed.UnassessedSpend (& $spendPct $spendNotAssessed.UnassessedSpend)
            # The booked part again, in a row of its own: the label above says it for a person, this row is what a machine reads (the heatmap's spend
            # tooltip), so no reader has to take a number out of a label's tail. Present only when a sign-in route booked part of the Dynamics spend.
            if ($spendNotAssessed.UnassessedClaimed -gt 0) {
                & $addRow "Spend" "Dynamics 365 app licences booked for removal: $($spendNotAssessed.UnassessedClaimedAccounts) account(s)" $spendNotAssessed.UnassessedClaimedAccounts $spendNotAssessed.UnassessedClaimed (& $spendPct $spendNotAssessed.UnassessedClaimed)
            }
        }
    }

    # -- Tenant-Level --
    & $addRow "Tenant" "Overlapping Assignments (same SKU via direct + group)" (& $tagCount @('OVERLAPPING')) "" ""
    & $addRow "Tenant" "Intune Entitlement Unused (0 enrolled devices)" (& $tagCount @('INTUNE_SHELFWARE')) "" ""
    # BF-173: twin of the Tier-2 'Teams Unbundling' row above -- same tag, same slice sum, so
    # the two rows cannot disagree about the same finding's money.
    & $addRow "Tenant" "Inactive Teams Entitlement (Without Teams SKU)" (& $tagCount @('TEAMS_UNBUNDLING')) (& $tagSliceSavings @('TEAMS_UNBUNDLING')) ""
    # Task 6: count-only BY DESIGN -- Amount stays "" because this is a tenant-level
    # opportunity conditional on a capacity purchase and a workspace move, neither of which
    # this audit can confirm; those euros are deliberately NOT added to Estimated
    # Optimization Potential (contrast the per-user PBI_VIEWER_FREE reclaim above, which IS
    # booked because the capacity already exists today).
    & $addRow "Tenant" "Power BI viewers whose content is not confirmed on F64+/P capacity (Free candidates if capacity is added and workspaces moved)" (& $tagCount @('PBI_VIEWER_BLOCKED')) "" ""
    # PR C (C3): the PRICED twin of the count-only row above, on the MEASURED population only
    # (Sol verdict 1) -- the orchestrator counts PBI_VIEWER_BLOCKED cards whose blocker is
    # NotOnCapacity on a COMPLETE log; PPU, trial, inactive-capacity, evidence-gap and
    # truncated-log viewers stay in the row above and out of this one. -1 (unmeasured) and 0
    # both suppress. The euros are PROSE inside the sentence: Amount stays "" (count-only,
    # never a subtotal member -- a capacity purchase is a tenant decision, not a per-user
    # saving) and the seats' own savings, if any, belong to the per-user cards. The sentence
    # is built by the one private builder the .txt twin also calls, so the two cannot drift.
    if ($PbiCapacityCandidateCount -gt 0) {
        $pbiTradeSentence = Get-LoaPbiCapacityTradeSentence -CandidateCount $PbiCapacityCandidateCount `
            -CapacityState $PbiQualifyingCapacityState `
            -ProMonthly (Get-SkuMonthlyPrice 'POWER_BI_PRO') `
            -F64Monthly (Get-SkuMonthlyPrice 'FABRIC_F64') `
            -F64Reserved (Get-SkuMonthlyPrice 'FABRIC_F64_RESERVED')
        & $addRow "Tenant" $pbiTradeSentence $PbiCapacityCandidateCount "" ""
    }

    # -- Teams Rooms Basic vs Pro optimization (computed above, beside the headline) --
    # The descriptive row keeps its lead and its place. The amount it prints is the SAME figure as the headline
    # term below it: TENANT RIGHT-SIZING TOTAL is the one Tenant row INSIDE the reconciliation (Tier 1 + Tier 2
    # + Other + Pool + this = Estimated Optimization Potential), and the only Tenant row the heatmap reads --
    # it takes the amount from that row and the room count from this one. Both stay Tier 'Tenant', never
    # 'Pool': the heatmap parses Pool rows as SKU pseudo-rows. A tenant whose Pro rooms are all unpriced prints
    # this row with a blank amount (count-only: a printed zero would assert there is nothing here) and no total.
    if ($teamsRooms.EligibleDowngrades -gt 0) {
        $roomsLead = "Teams Rooms: $($teamsRooms.EligibleDowngrades) of $($teamsRooms.ProConsumed) Pro can use free Basic ($($teamsRooms.BasicConsumed)/25 Basic slots used)"
        if (@($teamsRooms.UnpricedProSpellings).Count -gt 0) {
            $roomsLead += " -- $($teamsRooms.ProConsumed - $teamsRooms.PricedProConsumed) room(s) on a retired Rooms licence with no list price are counted in the rooms but not in the amount"
        }
        $roomsAmount = if ($teamsRooms.AnnualSavings -gt 0) { $teamsRooms.AnnualSavings } else { "" }
        & $addRow "Tenant" $roomsLead $teamsRooms.EligibleDowngrades $roomsAmount ""
        if ($teamsRooms.AnnualSavings -gt 0) {
            $roomsPct = if ($totalAnnualSpendWithPool -gt 0) { [math]::Round($teamsRooms.AnnualSavings / $totalAnnualSpendWithPool * 100, 1) } else { 0 }
            & $addRow "Tenant" "TENANT RIGHT-SIZING TOTAL" "" $teamsRooms.AnnualSavings "$roomsPct%"
        }
    }

    # -- Business 300-seat cap warning --
    # External-review money batch (2026-07-12): this list was an independent literal
    # mirror of the orchestrator's old inline Business-family regex (Invoke-M365LOA.ps1),
    # which was since widened via the new Get-TenantFamilyInfo (EEA no-Teams Business
    # variants, MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS, etc.) -- leaving this mirror
    # stale would have let the exec-summary's own "N/300" warning silently disagree with
    # the arbitrage-eligibility seat count computed for the same tenant. CodeRabbit
    # (PR #49): a KEEP-IN-SYNC comment on a duplicated regex is a weaker guarantee than a
    # shared source of truth -- Get-TenantFamilyInfo now exposes MatchedBusinessSkus
    # precisely so this function can consume it as the single source of truth for "is
    # this SKU Business-family" while still building its own per-SKU friendly-name
    # breakdown text (which the helper's aggregate count alone doesn't provide).
    # EX-06 (rulings F6/F10, 2026-08-29): MatchedBusinessSkus is TRIO-ONLY (Business
    # Basic/Standard/Premium) since the Get-TenantFamilyInfo split -- Apps for Business
    # has its own separate, commerce-blocked 300 cap and no longer inflates this count.
    # -SkuData matches Invoke-M365LOA.ps1's contract: without it $aliases is empty, so only the
    # HELD spelling is tested and a partnumber that matches only through PlanCapabilityAliases
    # would be counted by the orchestrator and missed here. Latent today (all 18 catalogue trio
    # spellings match on the held form) -- passed so the two copies cannot diverge later.
    $tfSkuData = if ($SkuInventoryData -is [hashtable] -and $SkuInventoryData.ContainsKey('SkuData')) { $SkuInventoryData.SkuData } else { $null }
    $tfWarnInfo = if ($null -ne $tfSkuData) { Get-TenantFamilyInfo -SubscribedSkus $SubscribedSkus -SkuData $tfSkuData }
                  else { Get-TenantFamilyInfo -SubscribedSkus $SubscribedSkus }
    # (MatchedBusinessSkus is the CONSUMED-basis list; the cap row reads the provisioned one.)
    # Trial contribution (F10): assigned trial seats are already inside ConsumedUnits, so
    # the arithmetic needs nothing -- but the warning names them, because commerce happily
    # provisions trials past the aggregate and they lapse at trial expiry. Trial flags come
    # from the subscription lifecycle map (Add-SubscriptionToLifecycleMap's IsTrial),
    # property-guarded for trimmed fixtures that carry no LkpSubscription.
    #
    # NO SEAT FIGURE HERE, BY CONTRACT (EX-22, review finding on this branch): the lifecycle
    # map cannot yield a trial-seat count. IsTrial is STICKY PER SKU -- SkuInventory.psm1:44
    # merges every subscription of a partnumber into one entry and ORs the flag -- and
    # subscribedSkus returns one aggregate row per SKU, so a tenant with 200 paid + 60 trial
    # Business Standard seats has exactly one flag and one ConsumedUnits=260. Adding
    # ConsumedUnits here therefore claimed 260 trial seats when only 60 lapse, and on a
    # single-subscription trial SKU it would name every seat of it. The flag answers only
    # "is at least one active subscription of this SKU a trial", so that is all the clause
    # states. A real count needs a trial-only seat field on the lifecycle map (EX-22,
    # filed separately) -- do NOT reintroduce a figure derived from ConsumedUnits.
    $lkpSubForWarn = if ($SkuInventoryData.ContainsKey('LkpSubscription') -and $SkuInventoryData.LkpSubscription -is [hashtable]) { $SkuInventoryData.LkpSubscription } else { @{} }
    # The per-SKU breakdown follows the SAME basis as the headline, or the parts do not sum
    # to the whole on screen. It therefore iterates the PROVISIONED match list -- the
    # consumed list omits a subscription with nothing assigned, which is exactly the shape
    # this warning now exists to catch.
    $bizHasTrialSub = $false
    $bizFamilyDetails = [System.Collections.Generic.List[string]]::new()
    $bizProvisionedSkus = @($tfWarnInfo.MatchedBusinessProvisionedSkus)
    foreach ($sku in $SubscribedSkus) {
        if ($sku.SkuPartNumber -in $bizProvisionedSkus) {
            $pre = $sku.PrepaidUnits
            # SAME defensive parse as the collector (Helpers.psm1's TryParse block). A raw
            # [int] cast on a non-numeric value throws and aborts the WHOLE executive summary,
            # where Get-TenantFamilyInfo -- computing this identical figure -- tolerates it as 0.
            $seats = 0
            if ($null -ne $pre) {
                $pEn = 0; $pWa = 0; $pSu = 0
                [void][int]::TryParse([string]$pre.Enabled,   [ref]$pEn)
                [void][int]::TryParse([string]$pre.Warning,   [ref]$pWa)
                [void][int]::TryParse([string]$pre.Suspended, [ref]$pSu)
                $seats = $pEn + $pWa + $pSu
            }
            if ($seats -le 0) { continue }
            $bizFamilyDetails.Add("$(Resolve-SkuFriendlyName $sku.SkuPartNumber): $seats")
            $subEntry = if ($lkpSubForWarn.ContainsKey([string]$sku.SkuPartNumber)) { $lkpSubForWarn[[string]$sku.SkuPartNumber] } else { $null }
            if ($subEntry -is [hashtable] -and $subEntry.ContainsKey('IsTrial') -and $subEntry.IsTrial -eq $true) {
                $bizHasTrialSub = $true
            }
        }
    }
    # ---- BUSINESS 300-SEAT WARNING: provisioned basis ----
    # Microsoft's cap is on PROVISIONED licences, confirmed in the Business Premium FAQ and
    # the office-365-plan-options footnote: "if an organization is provisioned for 250 seats
    # ... eligible to provision only 50 more seats ... tenant limit of 300 provisioned
    # licenses". Summing ConsumedUnits measured ASSIGNMENT, which is a different quantity --
    # it warned a tenant at 260 assigned / 270 purchased (30 under the cap) and stayed SILENT
    # at 300 purchased / 200 assigned, where the exposure is real and commerce will refuse
    # the next seat. Silence on a real breach is the failure that matters in a compliance
    # tool, so the basis moved.
    #
    # SUSPENDED SEATS COUNT toward the raw figure and are ALSO named separately. They keep
    # occupying the tenant's provisioning quota until the subscription is cancelled or
    # tombstoned, so excluding them reports headroom commerce will refuse -- a customer who
    # reads "260/300" and tries to buy 30 gets blocked at seat 291. But they are recoverable
    # for free by deleting the subscription, so the card must offer that lever rather than
    # let the tenant conclude it needs an Enterprise step-up.
    #
    # Trial seats count too (the contractual term is "may not provision more than 300 user
    # subscription licenses" -- no carve-out for trials), and are disclosed because they
    # lapse. The figure comes from the lifecycle map's TrialLicenses, which EX-22 added:
    # subscribedSkus returns ONE aggregate row per SKU and cannot separate trial from paid,
    # but /directory/subscriptions carries totalLicenses and isTrial per SUBSCRIPTION.
    $bizProvisioned       = [int]$tfWarnInfo.BizFamilyProvisioned
    $bizActiveProvisioned = [int]$tfWarnInfo.BizFamilyActiveProvisioned
    $bizSuspendedSeats    = [int]$tfWarnInfo.BizFamilySuspended
    $bizTrialSeats = 0
    foreach ($pn in @($tfWarnInfo.MatchedBusinessProvisionedSkus)) {
        $subEntry = if ($lkpSubForWarn.ContainsKey([string]$pn)) { $lkpSubForWarn[[string]$pn] } else { $null }
        if ($subEntry -is [hashtable] -and $subEntry.ContainsKey('TrialLicenses')) {
            $bizTrialSeats += [int]$subEntry.TrialLicenses
        }
    }

    if ($bizProvisioned -ge 255) {
        $familyPct    = [math]::Round(($bizProvisioned / 300) * 100)
        $bizDetailStr = $bizFamilyDetails -join '; '

        # GHOST INVENTORY: dead seats alone push the tenant to or past the cap. Diagnosing
        # that as a genuine need for Enterprise would sell an upgrade to fix a deletion.
        # THE TEST IS WHETHER CLEANUP ACTUALLY HELPS: the anti-upsell sentence is true iff
        # deleting the dead subscription leaves the tenant UNDER the cap. Three reviewers each
        # found a different boundary defect in the previous form
        # (suspended>0 -and provisioned -gt 300 -and active -le 300), all reproduced:
        #   active 300 + 50 susp -> it FIRED, promising recoverable headroom that cleanup does
        #     not give (300/300 afterwards is still at the cap);
        #   260 active + 40 susp (provisioned exactly 300) -> it did NOT fire, withholding the
        #     reassurance in precisely the case it was written for;
        #   active 301 + 50 susp -> neither clause fired, yet the card still said the seats are
        #     released 'at no cost', inviting the reader to think a deletion resolves a breach
        #     that survives it.
        $bizCleanupResolves = ($bizSuspendedSeats -gt 0 -and $bizProvisioned -ge 300 -and $bizActiveProvisioned -lt 300)

        # THREE states, not two: at exactly 300 the tenant is AT the cap and the next seat is
        # refused, which 'approaching' invites them to try.
        $capState = if ($bizProvisioned -gt 300) { 'over the 300-seat limit' }
                    elseif ($bizProvisioned -eq 300) { 'at the 300-seat limit, with no room to provision another Business seat' }
                    else { 'approaching the 300-seat limit' }
        $bizWarnText = "BUSINESS 300-SEAT WARNING: $bizProvisioned/300 seats provisioned (${familyPct}%) -- $bizDetailStr. This tenant is $capState. The limit is contractual across Business Basic/Standard/Premium combined, counted on seats PROVISIONED rather than assigned, and Microsoft reserves the right to enforce it. Purchasing is checked per subscription rather than across the family, so a further purchase may well succeed -- that is the exposure, not a safeguard."

        if ($bizSuspendedSeats -gt 0) {
            $bizWarnText += " $(Get-LoaCountPhrase -Count $bizSuspendedSeats -Singular 'of these seats sits' -Plural 'of these seats sit') on a suspended subscription. Those seats still occupy provisioned inventory until the subscription is cancelled or deleted, and cancelling it releases them at no cost."
            if ($bizCleanupResolves) {
                $bizWarnText += " Without them the tenant stands at $bizActiveProvisioned/300, so this is recoverable inventory rather than a reason to move to an Enterprise plan."
            } elseif ($bizActiveProvisioned -ge 300) {
                # Cleanup helps but does not resolve. Saying only 'releases them at no cost'
                # here reads as a fix for a breach that survives the deletion.
                $bizWarnText += " Live seats alone are already $bizActiveProvisioned/300, so cancelling it recovers inventory but does not on its own bring the tenant back under the limit."
            } else {
                $bizWarnText += " Live seats alone are $bizActiveProvisioned/300."
            }
        }
        if ($bizTrialSeats -gt 0) {
            $bizWarnText += " $(Get-LoaCountPhrase -Count $bizTrialSeats -Singular 'seat is' -Plural 'seats are') on a trial subscription and count toward the limit while provisioned; they lapse when the trial expires unless it is converted to a paid subscription."
        } elseif ($bizHasTrialSub) {
            # The map answered "at least one trial" but carried no seat figure (a pre-EX-22
            # lifecycle map, or a trimmed fixture). Name the fact, never invent a number.
            $bizWarnText += " At least one of these subscriptions is a trial; its seats lapse when the trial expires unless it is converted to a paid subscription."
        }
        if ($tfWarnInfo.AppsForBusinessConsumed -gt 0) {
            # Optional Apps-for-Business context clause (spec 2.2): a neutral note only --
            # its per-SKU 300 cap is commerce-blocked, so no separate warning row exists.
            $bizWarnText += " $(Get-LoaCountPhrase -Count $tfWarnInfo.AppsForBusinessConsumed -Singular 'Microsoft 365 Apps for Business seat sits' -Plural 'Microsoft 365 Apps for Business seats sit') outside this cap under a separate 300-seat limit."
        }
        & $addRow "Tenant" $bizWarnText $bizProvisioned "" ""
    }

    # -- MDO tenant-level compliance notices (EX-15 / EX-01) --
    # Informational count-only rows in the BUSINESS 300-SEAT WARNING's "Tenant" shape:
    # count in Users, Amount ALWAYS "" -- these sit OUTSIDE every reconciled subtotal
    # (Tier 1 / Tier 2 / Pool / Optimization Potential are byte-identical with and
    # without them; pinned by test). The one Tenant row INSIDE the reconciliation is the
    # Teams Rooms TENANT RIGHT-SIZING TOTAL above (2026-10-11); every other Tenant row,
    # these two included, stays outside it -- pinned by test (the reconciliation holds with the
    # Tenant Teams Unbundling twin, which prints money, left out of it).
    # THE EXEC CSV REACHES NO CUSTOMER DELIVERABLE: M365-AssessmentDoc.ps1 parses only the
    # .txt narrative, M365-SummaryXLS.ps1 deletes the Executive Summary tab, and the heatmap
    # filters exec rows by Tier and reads exactly one 'Tenant' row, that Rooms total (a
    # tile and its KPI term). So each row below has a narrative
    # TWIN in Export-OptimizationSummaryText's LICENSING COMPLIANCE section (same file), and
    # the twin's gates are the SAME conditions as the row's -- pinned by a behavioural
    # parity matrix in tests/SummaryEngine.Tests.ps1 so the two can never drift apart.
    # (The pre-existing BUSINESS 300-SEAT WARNING above still has no twin -- separate gap,
    # deliberately out of scope here.)
    # EX-15 (expert follow-up F9): renders ONLY when the toggle was actually READ and is
    # ON -- an unloaded read is silence, never a determination that everything is
    # compliant. The count is the contractual upper bound (ACCESS entitlement, not
    # activity -- the orchestrator's counter comment carries the ruling).
    # MEDIUM-7: the counted population overlaps this report's own reclaim findings (on the
    # reference run 2/2 of the counted seats were already booked Dormant / No Activity), so
    # the row names that overlap as CONTEXT. Ruling F9 forbids activity SHRINKING the count,
    # not disclosing it -- the count is unchanged and this row books no money, so nothing
    # double-counts (110's BF-030 class, adapted: no cost to zero here, only a caveat).
    if ($AtpPolicyLoaded -and $AtpSpoTeamsOdbEnabled -and $SpoAccessNoMdoCount -gt 0) {
        $spoUserPhrase = Get-LoaCountPhrase -Count $SpoAccessNoMdoCount -Singular 'licensed user'
        & $addRow "Tenant" "MDO WORKLOAD-PROTECTION NOTICE: Safe Attachments for SharePoint/OneDrive/Teams is enabled tenant-wide -- $spoUserPhrase with SharePoint/OneDrive access but no Defender for Office 365 entitlement. Microsoft's licensing terms require every user with such access to be MDO-licensed while this protection is on (upper bound: access entitlement, not measured activity). Some of the counted seats may also be recommended for removal or downgrade elsewhere in this report -- settling those first reduces the population to license. Options: license the remaining population (MDO P1) or disable the workload protection." $SpoAccessNoMdoCount "" ""
    }
    # EX-01 (expert ruling F2): the MDO licensing scenarios are ADDITIVE -- a fully
    # MDO-licensed DELEGATE never discounts a scoped shared mailbox. That is about OTHER
    # accounts' licences: the orchestrator's counter excludes a mailbox holding its OWN
    # MDO-bearing licence, which is the compliant configuration F2 prescribes. The supply
    # figure is UNASSIGNED seats, never prepaid totals -- the two must be comparable or a
    # tenant that is ~47 entitlements short reads as compliant.
    if ($MdoScopedSharedCount -gt 0) {
        $mdoSharedPhrase = Get-LoaCountPhrase -Count $MdoScopedSharedCount -Singular 'shared mailbox' -Plural 'shared mailboxes'
        $mdoPoolPhrase   = Get-LoaCountPhrase -Count $MdoUnassignedUnits -Singular 'unassigned Defender-bearing seat'
        & $addRow "Tenant" "MDO SHARED-MAILBOX NOTICE: $mdoSharedPhrase in scope of Defender for Office 365 policies and carrying no Defender for Office 365 entitlement -- Microsoft's licensing terms require each to hold one in addition to user licensing ($mdoPoolPhrase currently available in the tenant). Options: assign or purchase enough MDO entitlements to cover these mailboxes, or exclude them from the MDO policies." $MdoScopedSharedCount "" ""
    }

    # PURVIEW DEPLOYMENT: these three counts are collected on every run and were, before
    # this, never surfaced anywhere -- while the per-user Compliance Coverage column reads
    # "Advanced (entitlement)" off SKU capability alone. Only a workload actually MEASURED
    # (-1 = unmeasured) is named: a failed collection must never render as a confirmed zero.
    #
    # NO LICENSING CLAIM. Emission reads configuration counts only and never touches
    # entitlement, so this row must not say the named controls are covered, already paid for,
    # or licensed. On a tenant with no qualifying Purview entitlement that would tell the
    # customer they own what they would have to buy. A banned-phrase test pins BOTH surfaces.
    #
    # It is an INVENTORY, not an assessment: a positive count means a policy object exists.
    # NOT UNIFORM ACROSS THE THREE, which is why the text names the difference instead of
    # claiming enforcement is ignored: ComplianceCollection.psm1:454 drops DISABLED labels
    # before counting, while DLP (:493) and retention (:505) count raw. So one abandoned test
    # DLP policy suppresses the DLP clause, but five disabled labels do not suppress the label
    # clause -- they were never counted. A blanket "does not assess enforcement" claim was
    # 2/3 true and is exactly the kind of small falsehood this notice exists to avoid.
    $pvParts = @()
    if ($PurviewDlpCount -eq 0)       { $pvParts += 'no DLP policies' }
    if ($PurviewLabelCount -eq 0)     { $pvParts += 'no sensitivity labels' }
    if ($PurviewRetentionCount -eq 0) { $pvParts += 'no retention policies' }
    if ($pvParts.Count -gt 0) {
        $pvPhrase = Join-LoaOxford -Items $pvParts
        & $addRow "Tenant" "PURVIEW DEPLOYMENT NOTICE: $pvPhrase are configured in this tenant. This counts policy objects that exist -- labels only when active, DLP and retention whether enabled or not -- and does not assess how any of them are scoped. The per-user compliance column reports what each license entitles an account to, not what is deployed. Options: compare the two, then decide whether these controls are wanted here, and whether the licensing matches that answer." "" "" ""
    }

    # POWER BI GUEST CONSUMERS (A4 / Q2). 177 excludes guests from its per-user card because
    # a guest's Power BI Pro can be assigned by their HOME tenant, which this audit cannot
    # see -- so the population is reported as a count with that caveat stated, and no cost is
    # priced against it. Suppressed at -1 (the activity log was not collected, or a caller
    # that predates the parameter) AND at a measured 0: a notice reading "0 guest accounts"
    # tells the reader nothing they did not already assume.
    if ($PbiGuestConsumerCount -gt 0) {
        $pbiGuestPhrase = Get-LoaCountPhrase -Count $PbiGuestConsumerCount -Singular 'guest account'
        & $addRow "Tenant" "POWER BI GUEST NOTICE: $pbiGuestPhrase acted on Power BI content in workspaces on shared capacity, which a free license cannot consume -- and none of them holds a Power BI Pro or Premium Per User license in this tenant. A guest's Power BI license can be assigned by their home tenant instead, which this audit cannot see, so this is a population to confirm rather than a measured gap. Options: confirm licensing with the guest's home organisation, assign Power BI Pro here, move that content to F64+ or Premium capacity, or remove the guest's access to it." $PbiGuestConsumerCount "" ""
    }

    # LEGACY DYNAMICS 365 MARKETING USER LICENCES (expert ruling 2026-10-12). D365_MARKETING_USER is the per-user licence
    # of the old Marketing app: Microsoft stopped renewing it in September 2025, the 0.00 row in the price list reads it
    # as free, and user access to the app is tenant-level under the Customer Insights plan. A count-only Tenant row in
    # the EX-15 shape (count in Users, Amount empty): it books nothing and sits outside every reconciled figure. Its
    # narrative twin is in Export-OptimizationSummaryText's LICENSING COMPLIANCE section, gated on the same count.
    $legacyMarketingAccounts = Get-LoaLegacyMarketingAccountCount -UserRows $UserRows
    if ($legacyMarketingAccounts -gt 0) {
        $legacyMarketingRetired = Get-LoaLegacyMarketingRetiredNote
        & $addRow "Tenant" "Legacy Dynamics 365 Marketing user licences: $legacyMarketingAccounts account(s) hold D365_MARKETING_USER$legacyMarketingRetired, a licence Microsoft no longer renews since September 2025; user access is tenant-level under Customer Insights -- review at renewal" $legacyMarketingAccounts "" ""
    }

    # -- Product-Specific --
    # Decision D7 (2026-07-20, finding #13): every row in this section is DELIBERATELY
    # count-only -- Amount is always "" here, even for rows whose underlying tag books
    # real per-user savings (e.g. STALE_ACTIVATION, ARCHIVE_WASTE). This section is an
    # informational product-level dashboard, not a partition member of any reconciled
    # subtotal (contrast the money-showing Tier 1/Tier 2 sections above). Do not "fix"
    # individual rows here to show money one at a time -- if this ever needs euros, do
    # it uniformly across the whole section in one pass, not row by row.
    & $addRow "Product" "Teams Phone Without Calling Plan (verify PSTN route)" (& $tagCount @('TEAMS_PHONE','TEAMS_PHONE_RIGHTSIZE','CALLING_PLAN_SHELFWARE')) "" ""
    & $addRow "Product" "Entra P2 to P1 (no admin roles, no PIM, no risk CA)" (& $tagCount @('ENTRA_P2_DOWNGRADE')) "" ""
    & $addRow "Product" "Premium Add-On Unused (no activity detected)" (& $tagCount @('PBI_REVIEW')) "" ""
    & $addRow "Product" "Power BI Pro Unused (no activity recorded in the collected log)" (& $tagCount @('PBI_SHELFWARE')) "" ""
    & $addRow "Product" "Power BI Viewer on F64+/P capacity (Free if semantic model confirmed)" (& $tagCount @('PBI_VIEWER_FREE')) "" ""
    & $addRow "Product" "Power BI Viewer not Free-eligible (content not confirmed on F64+/P capacity)" (& $tagCount @('PBI_VIEWER_BLOCKED')) "" ""
    # B1: count-only, like every row in this section (decision D7 above).
    & $addRow "Product" "Power BI PPU Unused (no activity recorded in the collected log)" (& $tagCount @('PBI_PPU_SHELFWARE')) "" ""
    & $addRow "Product" "Power BI PPU to Pro (no Premium Per User workspace used)" (& $tagCount @('PBI_PPU_TO_PRO')) "" ""
    & $addRow "Product" "Power BI PPU unclassified (workspace capacity mode could not be read)" (& $tagCount @('PBI_PPU_UNRESOLVED')) "" ""
    & $addRow "Product" "Defender Add-On Overlap (redundant with suite)" (& $tagCount @('DEFENDER_OVERLAP')) "" ""
    & $addRow "Product" "Power BI Pro Overlap (included in E5)" (& $tagCount @('PBI_PRO_WASTE','PBI_OVERLAP')) "" ""
    & $addRow "Product" "Stale App Activation (activated, zero usage)" (& $tagCount @('STALE_ACTIVATION')) "" ""
    & $addRow "Product" "Business Premium Security Unused" (& $tagCount @('BIZ_PREMIUM_WASTE','BIZ_PURVIEW_WASTE','BIZ_PURVIEW_REVIEW')) "" ""

    & $addRow "Product" "Visio Seeded Overlap (Plan 1 alongside suite)" (& $tagCount @('VISIO_SEEDED')) "" ""
    & $addRow "Product" "Archive Add-On Waste (redundant or unprovisioned)" (& $tagCount @('ARCHIVE_WASTE','REDUNDANT_ARCHIVE','OVER_LICENSED_ARCHIVE')) "" ""
    & $addRow "Product" "OneDrive Kiosk Risk (F1/F3 near 2 GB ceiling)" (& $tagCount @('OD_KIOSK_WASTE')) "" ""
    & $addRow "Product" "SharePoint Underutilization (E3/E5 zero SP)" (& $tagCount @('SPO_PLAN_MISMATCH')) "" ""
    & $addRow "Product" "External Sharing Review (DLP gap)" (& $tagCount @('EXTERNAL_SHARING')) "" ""

    # -- Copilot --
    # $catCount (primary-category-only) undercounts here: 100-CopilotAdoption (Priority 100)
    # frequently loses the primary-category slot to a higher-priority scenario on the same
    # user (e.g. 070-DuplicateDetection), so a genuine Copilot Active/Watchlist/Reclaim tag
    # sat invisible in the secondary 'All Tags' column. $tagCount (the same structured-tag
    # union the heatmap uses) counts every holder regardless of which scenario won primary.
    $cpTotal = & $tagCount @('COPILOT_ACTIVE', 'COPILOT_WATCHLIST', 'COPILOT_RECLAIM')
    & $addRow "Copilot" "Total Copilot Holders" $cpTotal "" ""
    & $addRow "Copilot" "Active Users (Copilot usage detected)" (& $tagCount @('COPILOT_ACTIVE')) "" ""
    # Finding #3 (2026-07-20, narrow scope): COPILOT_WATCHLIST is unconditionally
    # Savings=0/Hygiene (100-CopilotAdoption.ps1 sets $rec.Savings = 0 on every branch),
    # so the $tagSavings figure previously shown here was ALWAYS some other finding's
    # euros (e.g. a co-fired Automation Account reclaim), never the Watchlist tag's own
    # money. Count-only now. Reclaim stays untouched -- regression-locked, PR #31.
    # The label asserts nothing about the usage report (PR 3, review findings R3 and Q1): the WATCHLIST population also holds the holders the
    # audit log shows interacting without a verified prompt and the holders whose usage report was never downloaded (100's unmeasured arm,
    # a Review card that asks for the usage to be verified and asserts no non-use), so no aggregate line may say "zero Copilot" or call them
    # enablement candidates. The dashboard reads this category and the pre-PR-3 one (an older exec CSV).
    & $addRow "Copilot" "Watchlist (Copilot adoption to review, active M365)" (& $tagCount @('COPILOT_WATCHLIST')) "" ""
    & $addRow "Copilot" "Reclaim (zero Copilot, zero M365)" (& $tagCount @('COPILOT_RECLAIM')) (& $tagSavings @('COPILOT_RECLAIM')) ""
    # The Purview audit log's view of the same holders (PR 3). Count-only, like every row of this tier (no Amount, no subtotal): a state row that says
    # how much of the log was read, then the buckets of Get-LoaCopilotAuditView over the holders $cpTotal counts. Written ONLY outside the Unread
    # state, so a run on which no activity type is confirmed yet writes none of it; the .txt twin under COPILOT RECLAIM PIPELINE reads the same
    # function with the same gate. The dashboard reads the state row by its 'Copilot audit log:' prefix.
    $cpAuditRows = Get-LoaCopilotAuditView -UserRows $UserRows -TagUsers $tagUsers -State $CopilotAuditState -Reason $CopilotAuditReason -Window $CopilotAuditWindow
    if ($cpAuditRows.Written) {
        & $addRow "Copilot" "Copilot audit log: $($cpAuditRows.StateWords)" "" "" ""
        foreach ($cpAuditBucket in $cpAuditRows.Buckets) {
            & $addRow "Copilot" $cpAuditBucket.Category $cpAuditBucket.Users "" ""
        }
    }

    # -- Cloud PC --
    # BF-172 (2026-08-28): these labels used to claim '90 days'. The aggregated Cloud PC
    # connection report is requested with select/top/skip ONLY -- no timespan filter -- so it
    # follows neither -ReportPeriod nor any window this tool chooses, and Microsoft's own
    # utilization doc describes the device-list 'Time connected' hours as covering the last
    # four weeks. A '0 hours in 90 days' label overstated the dormancy evidence roughly 3x.
    # Wording now matches the RC6 card texts in 150-CloudPcUtilization and the heatmap.
    # Count-only BY DESIGN -- the money lives on the Tier-2 'Cloud PC Reclaim / Downsize' row.
    & $addRow "Cloud PC" "Dormant Cloud PC (0 connected hours in the report window)" (& $tagCount @('CPC_DORMANT','CPC_NEVER_SIGNED_IN')) "" ""
    & $addRow "Cloud PC" "Cloud PC Review (< 10 connected hours in the report window)" (& $tagCount @('CPC_LOW_USAGE')) "" ""

    # -- Risk --
    & $addRow "Risk" "Dormant Admin Accounts" (& $catCount "Dormant Admin Review") "" ""
    & $addRow "Risk" "Automation Accounts" (& $catCount "Automation Account") "" ""
    & $addRow "Risk" "Legacy Service Accounts" (& $tagCount @('LEGACY_SERVICE')) "" ""
    & $addRow "Risk" "Forwarding-Only Mailbox (replace with Mail Contact)" (& $tagCount @('FORWARDING_MAILBOX')) "" ""
    & $addRow "Risk" "Mailbox Storage Warning" (& $tagCount @('MAILBOX_STORAGE')) "" ""
    & $addRow "Risk" "Archive Storage Warning" (& $tagCount @('ARCHIVE_STORAGE')) "" ""
    & $addRow "Risk" "OneDrive Storage Warning" (& $tagCount @('ONEDRIVE_STORAGE')) "" ""

    & $addRow "Risk" "Never Signed In (provisioned, no sign-in)" (& $catCount "Never Signed In") "" ""
    & $addRow "Risk" "Viral/Exploratory SKU Alongside Paid Suite" (& $tagCount @('VIRAL_CLEANUP')) "" ""
    & $addRow "Risk" "Room/Equipment on Premium Suite" (& $tagCount @('ROOM_EQUIPMENT')) "" ""
    & $addRow "Risk" "Unlicensed Data Risk (orphaned mailbox/OneDrive)" (& $tagCount @('UNLICENSED_DATA','UNLICENSED_OD_DATA','INACTIVE_MAILBOX_FREE')) "" ""

    # -- Admin/Compliance --
    # Tag-based: 110's tags survive whatever category override the rec carries (e.g.
    # 'Shared Mailbox Compliance') AND count users whose primary went to a lower-number
    # scenario -- a real run showed 10 of 46 compliance-gap holders missing here.
    # FRONTLINE_COMPLIANCE (082) and CPC_PREREQUISITE (150) carry category 'Licensing
    # Compliance Gap', which the old catCount version counted -- they must stay in the
    # total (self-review catch: the first draft dropped both).
    # UNATTENDED_HUMAN_USE (274, EX-10) joins the list for the same reason: it is a
    # compliance-lane finding (its own category 'Unattended License Compliance'), so
    # neither the tag list nor a category count would have picked it up and the new
    # finding was invisible in the exec summary. Count-only like its siblings -- the tag
    # books ComplianceCost 0 by design (pricing the proper user subscription would be an
    # invented figure), so it adds users here and no money anywhere.
    # PBI_UNLICENSED_CONSUMER (177, A4) joins the list for the same reason UNATTENDED_HUMAN_USE
    # did: it is a compliance-lane finding under this very category, and a tag that reaches one
    # surface but not the other is the divergence this module's history is made of. Count-only
    # like its siblings -- the ComplianceCost it books is an investment ask, not savings, and
    # this whole section is count-only by decision D7.
    & $addRow "Admin" "Licensing Compliance Gap (Total)" (& $tagCount @('COMPLIANCE_GAP','PIM_COMPLIANCE','RISK_CA_COMPLIANCE','CA_COMPLIANCE','MDO_COMPLIANCE','CA_MDO_COMBINED','FRONTLINE_COMPLIANCE','CPC_PREREQUISITE','UNATTENDED_HUMAN_USE','PBI_UNLICENSED_CONSUMER')) "" ""
    # "qualifying", not "Pro": 177 prices a Premium Per User workspace's consumer at the PPU
    # rate and its card asks for a PPU license, so a label naming Pro alone would put a PPU
    # holder inside a population they are not in -- and would name the wrong remedy for the
    # PPU consumers who ARE in it.
    & $addRow "Admin" "Power BI consumers without a qualifying Power BI license (shared capacity)" (& $tagCount @('PBI_UNLICENSED_CONSUMER')) "" ""
    & $addRow "Admin" "Conditional Access without P1 (licensed)" (& $tagCountLicensed @('CA_COMPLIANCE','CA_MDO_COMBINED','RISK_CA_COMPLIANCE')) "" ""
    & $addRow "Admin" "Unlicensed in CA scope" (& $tagCountUnlicensed @('CA_COMPLIANCE','CA_MDO_COMBINED','RISK_CA_COMPLIANCE')) "" ""
    & $addRow "Admin" "License Assignment Errors" (& $tagCount @('LICENSE_ERROR')) "" ""
    & $addRow "Admin" "Admin Review (productivity SKU on admin-only)" (& $tagCount @('ADMIN_REVIEW')) "" ""

    # -- Security Posture --
    $secNone = @($UserRows | Where-Object { $_.'Security Coverage' -eq 'None' -and $_.'Assigned Licenses' -ne '[UNLICENSED]' }).Count
    $secBasic = @($UserRows | Where-Object { $_.'Security Coverage' -like 'Basic*' }).Count
    $secAdv = @($UserRows | Where-Object { $_.'Security Coverage' -like 'Advanced*' }).Count
    $secE5 = @($UserRows | Where-Object { $_.'Security Coverage' -like 'E5-equivalent*' }).Count
    & $addRow "Posture" "Security: None" $secNone "" ""
    & $addRow "Posture" "Security: Basic" $secBasic "" ""
    & $addRow "Posture" "Security: Advanced" $secAdv "" ""
    & $addRow "Posture" "Security: E5-equivalent" $secE5 "" ""

    $compNone = @($UserRows | Where-Object { $_.'Compliance Coverage' -eq 'None' -and $_.'Assigned Licenses' -ne '[UNLICENSED]' }).Count
    $compBasic = @($UserRows | Where-Object { $_.'Compliance Coverage' -like 'Basic*' }).Count
    $compAdv = @($UserRows | Where-Object { $_.'Compliance Coverage' -like 'Advanced*' }).Count
    $compE5 = @($UserRows | Where-Object { $_.'Compliance Coverage' -like 'E5-equivalent*' }).Count
    & $addRow "Posture" "Compliance: None" $compNone "" ""
    & $addRow "Posture" "Compliance: Basic" $compBasic "" ""
    & $addRow "Posture" "Compliance: Advanced" $compAdv "" ""
    & $addRow "Posture" "Compliance: E5-equivalent" $compE5 "" ""

    # -- Subscription Alerts --
    foreach ($alert in (Get-LoaSubscriptionAlertRows -SkuInventoryData $SkuInventoryData -SubscribedSkus $SubscribedSkus)) {
        $seats = "$($alert.Consumed)/$($alert.Prepaid)"
        # StatusDisplay's '(Trial)' marker lets the heatmap split warning-tier
        # (trial/suspended) from informational-tier (healthy auto-renewal) without a schema change
        $daysDisplay = if ($alert.HasKnownDate) { "$($alert.DaysLeft)d" } else { 'N/A' }
        & $addRow "Sub" $alert.Friendly $seats $alert.StatusDisplay $daysDisplay
    }

    # -- Disclaimer --
    & $addRow "" "DISCLAIMER: All cost figures are indicative estimates based on public Microsoft list prices (EUR). Actual costs may differ due to EA/CSP/volume pricing. Copilot usage and Cloud PC analytics rely on Microsoft Graph BETA APIs." "" "" ""

    return @($execRows)
}

function Export-ExecutiveSummaryCsv {
    <#
    .SYNOPSIS
        Writes the M365_ExecutiveSummary CSV.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][PSCustomObject[]]$SummaryRows,
        [Parameter(Mandatory)][string]$OutputFolder,
        [Parameter()][string]$Timestamp = (Get-Date -Format 'yyyyMMdd_HHmmss')
    )

    $csvPath = Join-Path $OutputFolder "M365_ExecutiveSummary_$Timestamp.csv"
    # DR-019a: TenantDisplayName (Entra/customer-supplied free text) reaches this CSV's
    # "Overview"/"Tenant" row verbatim -- sanitize the same way SkuInventory/LicenseGroups/
    # ServicePlanDetail already do (ConvertTo-CsvSafeRows, Helpers.psm1).
    (ConvertTo-CsvSafeRows -Rows $SummaryRows) | Export-Csv -Path $csvPath -NoTypeInformation -Encoding utf8BOM
    Write-Log "M365_ExecutiveSummary CSV written: $($SummaryRows.Count) rows -> $csvPath"
    Write-Host "  M365_ExecutiveSummary: $($SummaryRows.Count) rows -> $csvPath" -ForegroundColor Green
    return $csvPath
}

function Export-OptimizationSummaryText {
    <#
    .SYNOPSIS
        Writes the M365_OptimizationSummary_*.txt narrative file.
    .DESCRIPTION
        Generates a structured text summary matching the v0.7 monolith's 25+ section format.
        Derives all counters from user row data since v0.8 does not have inline accumulators.
        Required by M365-AssessmentDoc.ps1 for Word report generation.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][PSCustomObject[]]$UserRows,
        [Parameter(Mandatory)][PSCustomObject[]]$SummaryRows,
        [Parameter(Mandatory)][string]$OutputFolder,
        [Parameter()][string]$TenantDisplayName = "",
        [Parameter()][string]$ReportPeriod = "D90",
        [Parameter()][int]$InactiveSignInDays = 30,
        [Parameter()][string]$Timestamp = (Get-Date -Format 'yyyyMMdd_HHmmss'),
        [Parameter()][hashtable]$SkuInventoryData = @{},
        [Parameter()][PSCustomObject[]]$SubscribedSkus = @(),
        [Parameter()][System.Collections.Generic.List[string]]$SkippedWarnings,
        # EX-15 / EX-01 narrative twins of the two tenant-level MDO notice rows in
        # Build-ExecutiveSummary. Same parameter names, same types, same back-compat
        # defaults as there -- every pre-existing caller and fixture renders no twin.
        # The gates below MUST stay identical to that function's; a behavioural parity
        # matrix in tests/SummaryEngine.Tests.ps1 fails if either side moves alone.
        [Parameter()][bool]$AtpSpoTeamsOdbEnabled = $false,
        [Parameter()][bool]$AtpPolicyLoaded = $false,
        [Parameter()][int]$SpoAccessNoMdoCount = 0,
        [Parameter()][int]$MdoScopedSharedCount = 0,
        [Parameter()][int]$MdoUnassignedUnits = 0,
        # EX-Purview tenant-level Purview deployment notice. -1 means NOT MEASURED and
        # suppresses that workload's clause; 0 is a MEASURED zero. All three default to -1
        # so every pre-existing caller -- including every test fixture -- renders nothing.
        # A *Loaded-bool pairing was rejected: a missing key reads as $false, which would
        # make an unmeasured workload indistinguishable from a measured zero in the WRONG
        # direction -- accusing a tenant of no Purview on data that was never fetched.
        [Parameter()][int]$PurviewDlpCount = -1,
        [Parameter()][int]$PurviewLabelCount = -1,
        [Parameter()][int]$PurviewRetentionCount = -1,
        # A4 / Q2 narrative twin of Build-ExecutiveSummary's guest tenant row. Same name,
        # same type, same -1 default, and the same two suppression states (-1 unmeasured,
        # 0 measured-and-empty) -- the parity matrix fails if either side moves alone.
        [Parameter()][int]$PbiGuestConsumerCount = -1,
        # PR C (C3) narrative twin of Build-ExecutiveSummary's capacity-trade tenant row. Same
        # names, same types, same -1 defaults, same gate (CandidateCount > 0) and the SAME
        # sentence through the one private builder -- the parity and identity pins fail if
        # either side moves alone.
        [Parameter()][int]$PbiCapacityCandidateCount = -1,
        [Parameter()][int]$PbiQualifyingCapacityState = -1,
        # PR 3 narrative twin of Build-ExecutiveSummary's Copilot audit-log rows. Same names, same types, same defaults, and the SAME rows through the one
        # private builder (Get-LoaCopilotAuditView) -- the gate is the builder's, so the .txt lines exist exactly when the CSV rows do. 'Unread' (the default)
        # writes nothing.
        [Parameter()][string]$CopilotAuditState = 'Unread',
        [Parameter()][string]$CopilotAuditReason = '',
        [Parameter()][string]$CopilotAuditWindow = ''
    )

    $sb = [System.Text.StringBuilder]::new()
    $E = [char]0x20AC  # Euro sign

    # ── Helper: count users by primary category ──
    $catCount = { param($name)
        @($UserRows | Where-Object { $_.'Assessment Category' -eq $name }).Count
    }
    $catSavings = { param($name)
        $sum = ($UserRows | Where-Object { $_.'Assessment Category' -eq $name } | Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum
        if (-not $sum) { 0 } else { [math]::Round($sum, 2) }
    }
    # Tag-based helpers. The legacy $tagCount/$tagSavings matched ALL-CAPS prose
    # ('FRONTLINE CANDIDATE', 'E1 DOWNGRADE', etc.) that the advisory-tone rec text no
    # longer contains, so every tag-derived line in this report read 0. They now resolve
    # against the structured 'All Tags' column (the heatmap's source of truth). $tagUserSet
    # maps each tag to the set of UPNs that carry it; counts/savings union over a tag list
    # without double-counting a user.
    $tagUserSet = @{}
    $tagUserSetLicensed = @{}
    $tagUserSetUnlicensed = @{}
    foreach ($_u in $UserRows) {
        $_at = $_u.'All Tags'
        if (-not $_at) { continue }
        $_upn = $_u.'User Principal Name'
        $_lic = "$($_u.'Assigned Licenses')"
        $_isLic = ($_lic -ne '[UNLICENSED]' -and $_lic -ne '[NOT IN DIRECTORY]')
        foreach ($_t in ($_at -split ';\s*')) {
            $_tt = $_t.Trim()
            if (-not $_tt) { continue }
            if (-not $tagUserSet.ContainsKey($_tt)) {
                $tagUserSet[$_tt] = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            }
            [void]$tagUserSet[$_tt].Add($_upn)
            $_dest = if ($_isLic) { $tagUserSetLicensed } else { $tagUserSetUnlicensed }
            if (-not $_dest.ContainsKey($_tt)) {
                $_dest[$_tt] = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            }
            [void]$_dest[$_tt].Add($_upn)
        }
    }
    # Count of distinct users carrying ANY of the given structured tags. The union is built
    # inline from $tagUserSet (a plain hashtable reachable via the function scope chain) --
    # invoking a sibling scriptblock from within another scriptblock does not reliably resolve.
    $tagCount = {
        param([string[]]$tags)
        $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($t in $tags) {
            if ($tagUserSet.ContainsKey($t)) { foreach ($x in $tagUserSet[$t]) { [void]$set.Add($x) } }
        }
        $set.Count
    }
    $tagCountLicensed = {
        param([string[]]$tags)
        $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($t in $tags) {
            if ($tagUserSetLicensed.ContainsKey($t)) { foreach ($x in $tagUserSetLicensed[$t]) { [void]$set.Add($x) } }
        }
        $set.Count
    }
    $tagCountUnlicensed = {
        param([string[]]$tags)
        $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($t in $tags) {
            if ($tagUserSetUnlicensed.ContainsKey($t)) { foreach ($x in $tagUserSetUnlicensed[$t]) { [void]$set.Add($x) } }
        }
        $set.Count
    }
    # B3 twin of Build-ExecutiveSummary's $tagCountExcluding (Shared Mailbox TIER 1 line):
    # carriers of ANY of $tags minus carriers of ANY of $excluded.
    $tagCountExcluding = {
        param([string[]]$tags, [string[]]$excluded)
        $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($t in $tags) {
            if ($tagUserSet.ContainsKey($t)) { foreach ($x in $tagUserSet[$t]) { [void]$set.Add($x) } }
        }
        foreach ($t in $excluded) {
            if ($tagUserSet.ContainsKey($t)) { foreach ($x in $tagUserSet[$t]) { [void]$set.Remove($x) } }
        }
        $set.Count
    }
    # Sum of per-user Estimated Annual Savings over distinct users carrying any of the tags.
    # (Savings are per-user capped/blended -- this is illustrative detail; the authoritative
    # figures are the Tier subtotals computed separately by category filter.)
    $tagSavings = {
        param([string[]]$tags)
        $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($t in $tags) {
            if ($tagUserSet.ContainsKey($t)) { foreach ($x in $tagUserSet[$t]) { [void]$set.Add($x) } }
        }
        if ($set.Count -eq 0) { return 0 }
        $sum = ($UserRows | Where-Object { $set.Contains($_.'User Principal Name') } |
            Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum
        if (-not $sum) { 0 } else { [math]::Round($sum, 2) }
    }
    # BF-152 twin of Build-ExecutiveSummary's own $tagSliceSavings -- the four arbitrage
    # narrative lines below must show the same figure their exec-CSV rows do. Per-tag slices
    # from CSV column 98 (Get-LoaTagSliceIndex owns the parsing and the RAW pre-cap caveat);
    # rows from a CSV trimmed of that column fall back to the whole-row $tagSavings shape.
    $tagSliceIndexTxt = Get-LoaTagSliceIndex -UserRows $UserRows
    $tagSliceSavings = {
        param([string[]]$tags)
        [decimal]$sum = 0
        foreach ($t in $tags) {
            if ($tagSliceIndexTxt.SliceTotals.ContainsKey($t)) { $sum += $tagSliceIndexTxt.SliceTotals[$t] }
        }
        $legacy = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($t in $tags) {
            if ($tagSliceIndexTxt.LegacyTagUsers.ContainsKey($t)) {
                foreach ($x in $tagSliceIndexTxt.LegacyTagUsers[$t]) { [void]$legacy.Add($x) }
            }
        }
        if ($legacy.Count -gt 0) {
            $sum += (($UserRows | Where-Object { $legacy.Contains("$($_.'User Principal Name')") } |
                Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum + 0)
        }
        [math]::Round($sum, 2)
    }

    # ── Totals from SummaryRows ──
    $overviewSpend = ($SummaryRows | Where-Object { $_.Category -eq 'Total Annual M365 Spend' } | Select-Object -First 1)
    $overviewOpt   = ($SummaryRows | Where-Object { $_.Category -eq 'Estimated Optimization Potential' } | Select-Object -First 1)
    $totalAnnualSpend = if ($overviewSpend) { [decimal]$overviewSpend.'Annual Amount (EUR)' } else { 0 }
    # The headline is read from the exec CSV, so it already carries the Teams Rooms Pro -> Basic amount and the
    # unassigned-seat pool: the TENANT POOL and TENANT RIGHT-SIZING blocks below narrate those two terms when
    # -SubscribedSkus is passed (the orchestrator passes it to both generators), exactly as the pool does.
    $totalMoneyOnTable = if ($overviewOpt) { [decimal]$overviewOpt.'Annual Amount (EUR)' } else { 0 }
    $wastePercentage = if ($overviewOpt) { $overviewOpt.'Pct of Spend' -replace '%$','' } else { "0" }
    $totalMonthlySpend = [math]::Round($totalAnnualSpend / 12, 2)

    $totalUsers = $UserRows.Count
    $licensedRows = @($UserRows | Where-Object { $_.'Assigned Licenses' -ne '[UNLICENSED]' -and $_.'Assigned Licenses' -ne '[NOT IN DIRECTORY]' })
    $unlicensed = $totalUsers - $licensedRows.Count

    # ── Category-level counters ──
    $dormantCount    = & $catCount "Dormant"
    $disabledCount   = & $catCount "Disabled Account"
    # BF-142: two-category sum, the .txt twin of Build-ExecutiveSummary's Zero M365 Usage
    # row. 050's BACKGROUND_SYNC arms carry 'Background Sync Only' so the dashboards
    # can attribute their euros to the sync lens; this narrative counter still describes the
    # whole zero-usage population and also feeds $totalIdentifiedWaste below.
    $noActivityCount = (& $catCount "No Activity") + (& $catCount "Background Sync Only")
    $shelfwareCount  = & $catCount "Shelfware"
    # Tag-based twin of the above, used ONLY by the two "Unused premium add-ons" display
    # lines so the .txt agrees with the CSV row (which counts by tag). $shelfwareCount
    # itself must NOT be reassigned -- it has a third consumer at the "Shelfware
    # (confirmed)" line, which is a confirmed-finding count and correctly stays on the
    # narrower category basis.
    $shelfwareTagCount = & $tagCount @('INACTIVE_ADDON')
    $copilotReclaim  = & $catCount "Copilot Reclaim"
    $copilotAtRisk   = & $catCount "Copilot At Risk"
    $copilotActive   = & $catCount "Copilot Active"
    $sharedMbxCat    = & $catCount "Shared Mailbox"
    $neverSignedIn   = & $catCount "Never Signed In"
    # B3 (run 20260903_100239): the 070 tags only -- OVERLAPPING (281, always Savings 0)
    # has its own "Overlapping license assign." QUICK WINS line and is not duplicate
    # coverage. Twin of the exec-CSV Duplicate Licenses row (count AND money).
    $duplicateCov    = & $tagCount @('DUPLICATE','DUPLICATE_REVIEW')

    $dormantSav      = & $catSavings "Dormant"
    $disabledSav     = & $catSavings "Disabled Account"
    $noActivitySav   = (& $catSavings "No Activity") + (& $catSavings "Background Sync Only")
    $shelfwareSav    = & $catSavings "Shelfware"
    $copilotReclaimSav  = & $catSavings "Copilot Reclaim"
    $copilotAtRiskSav = & $catSavings "Copilot At Risk"
    $sharedMbxSav    = & $catSavings "Shared Mailbox"
    $duplicateSav    = & $tagSliceSavings @('DUPLICATE','DUPLICATE_REVIEW')
    # B10 (run 20260903_100239): the COST ANALYSIS shared-mailbox line splits by tag over the
    # SAME primary partition $sharedMbxSav/$sharedMbxCat already sum. A 'Shared Mailbox'
    # primary whose 'All Tags' carries NON_HUMAN_PREMIUM is a RETAINED mailbox (020 keeps the
    # licence) whose money is 025's premium-suite -> Exchange Online Plan 2 downgrade -- on
    # that run two such rows printed 292,80 under a "no license needed" label while the
    # (B3-fixed) TIER 1 row read 0,00. Whole-row money on BOTH halves, never a column-98
    # slice (this block feeds the summed "Total identified waste"). $sharedMbxSav stays the
    # category sum BY CONSTRUCTION: the downgrade half is measured over the partition and the
    # removal half is the remainder, so the two halves always add back to it. A trimmed CSV
    # without 'All Tags' has no tag to split on, so every row stays on the removal line.
    $hasNonHumanPremiumTag = {
        param($row)
        if (-not $row.PSObject.Properties['All Tags']) { return $false }
        foreach ($t in ("$($row.'All Tags')" -split ';\s*')) {
            if ($t.Trim() -eq 'NON_HUMAN_PREMIUM') { return $true }
        }
        $false
    }
    # 2026-11-08: 020's Defender for Office 365 swap rows (Test-LoaSharedMailboxSwapRow) are a THIRD
    # part of the same partition: the licence goes but a Defender P1 add-on is bought, so they are
    # neither "no license needed" nor 025's downgrade. Kept out of the downgrade rows so the three
    # parts stay disjoint and still add back to $sharedMbxSav.
    $sharedMbxSwap = Get-LoaSharedMailboxSwapView -UserRows $UserRows
    $sharedMbxDowngradeRows = @($UserRows | Where-Object {
        $_.'Assessment Category' -eq 'Shared Mailbox' -and (& $hasNonHumanPremiumTag $_) -and -not (Test-LoaSharedMailboxSwapRow -Row $_)
    })
    $sharedMbxDowngradeCat = $sharedMbxDowngradeRows.Count
    $sharedMbxDowngradeSav = ($sharedMbxDowngradeRows | Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum
    $sharedMbxDowngradeSav = if (-not $sharedMbxDowngradeSav) { 0 } else { [math]::Round($sharedMbxDowngradeSav, 2) }
    $sharedMbxRemoveCat    = $sharedMbxCat - $sharedMbxDowngradeCat - $sharedMbxSwap.Users
    $sharedMbxRemoveSav    = [math]::Round($sharedMbxSav - $sharedMbxDowngradeSav - $sharedMbxSwap.Savings, 2)
    # Sol (PR review): a trimmed CSV with NO 'All Tags' column carries no evidence for the
    # split, and absence of evidence must not classify every retained mailbox as removable.
    # When the column is absent the block renders ONE unsplit line under a neutral label.
    $sharedMbxTagsMeasured = (@($UserRows | Where-Object { $_.PSObject.Properties['All Tags'] }).Count -gt 0)
    # B3: the TIER 1 "Shared mailbox (no license needed <50 GB)" line is the .txt twin of
    # the exec-CSV row and reads the REMOVABLE finding only (SHARED_MAILBOX carriers minus
    # RETAIN/HOLD carriers, SHARED_MAILBOX slice). $sharedMbxCat/$sharedMbxSav above stay
    # primary-partition BY DESIGN: they feed the COST ANALYSIS "Total identified waste"
    # sum, and a slice must never be read into a total (Get-LoaTagSliceIndex contract).
    # 2026-11-08: minus 020's swap rows, users and slice, as on the exec CSV's row.
    $sharedMbxRemovableCount = (& $tagCountExcluding @('SHARED_MAILBOX') @('SHARED_MAILBOX_RETAIN','SHARED_MAILBOX_HOLD')) - $sharedMbxSwap.Users
    $sharedMbxRemovableSav   = [math]::Round((& $tagSliceSavings @('SHARED_MAILBOX')) - $sharedMbxSwap.SharedMailboxSlice, 2)
    $dormantAdminSav         = & $catSavings "Dormant Admin Review"
    $dormantAdminCat         = & $catCount   "Dormant Admin Review"

    # $copilotReclaim/$copilotAtRisk/$copilotActive/$copilotReclaimSav/$copilotAtRiskSav above
    # are primary-category-only BY DESIGN -- they are genuine partition members of the
    # reconciled Tier 1 "Quick Wins" row and the "COST ANALYSIS" total (both sum by primary
    # category; switching them to tag-based counting would double-book a user whose primary
    # category is something else but who also carries a secondary Copilot tag). The standalone
    # "COPILOT RECLAIM PIPELINE" section below is a pure adoption dashboard (mirrors the CSV's
    # non-reconciled 'Copilot' tier) and gets its OWN tag-based counters so it agrees with that
    # CSV section, without touching anything that feeds a reconciled subtotal.
    $copilotActiveTag      = & $tagCount @('COPILOT_ACTIVE')
    $copilotAtRiskTag      = & $tagCount @('COPILOT_WATCHLIST')
    $copilotReclaimTag     = & $tagCount @('COPILOT_RECLAIM')
    $copilotReclaimSavTag  = & $tagSavings @('COPILOT_RECLAIM')
    # $copilotAtRiskSavTag intentionally NOT computed: COPILOT_WATCHLIST is unconditionally
    # Savings=0 (100-CopilotAdoption.ps1), so a tag-based tagSavings sum here would only ever
    # be someone ELSE's money from a co-fired tag on the same user -- mirrors the CSV's own
    # Watchlist row (in Build-ExecutiveSummary), which renders count-only with no Amount.

    # -- Tag-level counters (from the structured 'All Tags' column) --
    # Patterns that have no corresponding structured tag (pure rec-text sub-classifications
    # such as "No Outlook desktop") are set to 0 -- they were text-fragment heuristics that
    # the advisory-tone rewrite removed; no tag captures them.
    $dormantTier1Count   = & $tagCount @('DORMANT')
    $dormantAdminCount   = & $tagCount @('DORMANT_ADMIN')
    $automationCount     = & $tagCount @('AUTOMATION_ACCOUNT')
    $legacyServiceCount  = & $tagCount @('LEGACY_SERVICE')
    $coldStorageCount    = & $tagCount @('COLD_STORAGE')
    $bgSyncCount         = & $tagCount @('BACKGROUND_SYNC')
    $lowExchangeCount    = & $tagCount @('LOW_EXCHANGE')
    $frontlineCandidate  = & $tagCount @('FRONTLINE')
    $frontlineBlocked    = & $tagCount @('FRONTLINE_BLOCKED')
    $frontlineRescue     = & $tagCount @('FRONTLINE_RESCUE')
    $frontlineReview     = 0   # FRONTLINE review vs candidate was a confidence/text distinction, not a separate tag
    $frontlineAddonBloat = & $tagCount @('FRANKENSTEIN_FRONTLINE')
    $businessDowngrade   = & $tagCount @('BIZ_DOWNGRADE','BIZ_BASIC_REVIEW')
    $e1Downgrade         = & $tagCount @('E1_TO_BASIC')
    $o365E3Downgrade     = & $tagCount @('E3_TO_E1')
    $e3ToBP              = & $tagCount @('E3_TO_BP')
    $e5VoiceWaste        = & $tagCount @('E5_VOICE')
    $appArbitrage        = & $tagCount @('APPS_ARBITRAGE')
    $ppuArbitrage        = & $tagCount @('PBI_OVERLAP')
    $exoKioskDowngrade   = & $tagCount @('EXO_KIOSK')
    $bizPremInversion    = & $tagCount @('BIZ_PREMIUM_INVERSION')
    # SUITE_INVERSION (savings>0 upgrade) and E5_CONSOLIDATION (break-even) are mutually
    # exclusive per user, so the two counts sum to the union without double-counting.
    $e5Upgrade           = & $tagCount @('SUITE_INVERSION')
    $e5Consolidation     = & $tagCount @('E5_CONSOLIDATION')
    $suiteInversion      = $e5Upgrade + $e5Consolidation
    $bundleConsolidation = & $tagCount @('BUNDLE')
    $teamsUnbundling     = & $tagCount @('TEAMS_UNBUNDLING')
    $exoPlan2Review      = & $tagCount @('EXO_RIGHTSIZE')
    $overlapping         = & $tagCount @('OVERLAPPING')
    $guestAccountWaste   = & $tagCount @('GUEST_REVIEW')
    $nonHumanWaste       = & $tagCount @('NON_HUMAN_PREMIUM')
    $intuneSuiteWaste    = & $tagCount @('INTUNE_SUITE_OVERLAP')
    $windowsLicenseWaste = & $tagCount @('WINDOWS_WASTE')
    $overLicensedArchive = & $tagCount @('OVER_LICENSED_ARCHIVE')
    $redundantArchive    = & $tagCount @('REDUNDANT_ARCHIVE')
    $intuneShelfware     = & $tagCount @('INTUNE_SHELFWARE')
    $mdmMamWaste         = 0  # no dedicated scenario yet in v0.8
    $forwardingWaste     = & $tagCount @('FORWARDING_MAILBOX')
    $forwardingReview    = 0   # forward-only vs low-activity split was text-based, not tagged
    # The paid / free-SKU-only split of the 'Disabled Account' primaries (2026-10-01). It
    # used to be hard-coded (free 0, paid = all), so a tenant whose disabled accounts all held
    # free SKUs only read "license cost is wasted" for every one of them. A row is
    # free-SKU-only when EVERY licence it holds is recognised free (Test-SkuRecognisedFree: an
    # explicit 0.00 price row, a trial / free sign-up part number, or a product name that says
    # Trial / Free / Viral -- the same predicate 010's card, 125's free path and Get-PaidSkuStack's
    # FlaggedSkus claim use, so the count, those cards and the claim agree). Any other unpriced
    # licence counts as paid (the repo's settled reading; an unpriced trial is free by the owner's
    # 2026-10-09 ruling), and an unreadable FreeSkuSet classifies nothing as free -- the previous
    # all-paid reading.
    # Statement form, never `$x = if (...) { $set }`: an if-EXPRESSION enumerates the HashSet into
    # an Object[] (case-sensitive .Contains, and an empty set collapses to $null).
    $disabledFreeSkuSet = $null
    if ($SkuInventoryData -and $SkuInventoryData.ContainsKey('FreeSkuSet')) { $disabledFreeSkuSet = $SkuInventoryData['FreeSkuSet'] }
    # The price list the predicate's load gate and positive-price test read. The inventory
    # Get-TenantSkuInventory returns carries only the free set, no catalogue, so unless a caller
    # supplies one (a trimmed fixture) the predicate falls back to Helpers' module catalogue -- the
    # object the orchestrator initialised and the inventory's free set was built from. The run's own
    # free set is passed through, so it stays the free list this count reads.
    $disabledCatalogue = $null
    if ($SkuInventoryData -and $SkuInventoryData.ContainsKey('SkuData') -and $SkuInventoryData['SkuData'] -is [System.Collections.IDictionary]) { $disabledCatalogue = $SkuInventoryData['SkuData'] }
    $disabledFreeSku     = 0
    if ($null -ne $disabledFreeSkuSet) {
        $disabledFreeSku = @($UserRows | Where-Object { $_.'Assessment Category' -eq 'Disabled Account' } | Where-Object {
            $heldSkus = @("$($_.'Assigned Licenses')" -split ';\s*' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            $heldSkus.Count -gt 0 -and @($heldSkus | Where-Object { -not (Test-SkuRecognisedFree -Sku $_ -SkuData $disabledCatalogue -FreeSkuSet $disabledFreeSkuSet) }).Count -eq 0
        }).Count
    }
    $disabledPaid        = $disabledCount - $disabledFreeSku
    $phoneNoPlan         = & $tagCount @('TEAMS_PHONE')
    $callingPlanWaste    = & $tagCount @('CALLING_PLAN_SHELFWARE')
    $aiAddonOverlap      = & $tagCount @('AI_ADDON_OVERLAP')
    $aiOverlapReview     = & $tagCount @('AI_OVERLAP_REVIEW')
    $entraSuiteOverlap   = & $tagCount @('ENTRA_SUITE_OVERLAP','ENTRA_BUNDLE','INTUNE_SUITE_OVERLAP')
    $copilotPrereq       = & $tagCount @('COPILOT_PREREQUISITE')
    $copilotStudioUsers  = & $tagCount @('COPILOT_STUDIO')
    $shelfwareReview     = & $tagCount @('INACTIVE_ADDON')
    $pbiProReview        = & $tagCount @('PBI_REVIEW','PBI_PRO_WASTE')
    # Task 6 (Power BI activity-log right-sizing) -- the three activity-log verdicts, kept
    # separate from $pbiProReview above (175 Path 1's SKU-only capacity review, a different
    # population and a different data source).
    $pbiActivityUnused   = & $tagCount @('PBI_SHELFWARE')
    $pbiViewerFree       = & $tagCount @('PBI_VIEWER_FREE')
    $pbiViewerBlocked    = & $tagCount @('PBI_VIEWER_BLOCKED')
    # B1 (178-PowerBiPpuActivityReview): the three Premium Per User verdicts, kept separate
    # from the Pro ones above -- a different licence, a different price, and 176 exits on a
    # PPU co-hold so the two populations never overlap.
    $pbiPpuUnused        = & $tagCount @('PBI_PPU_SHELFWARE')
    $pbiPpuToPro         = & $tagCount @('PBI_PPU_TO_PRO')
    $pbiPpuUnresolved    = & $tagCount @('PBI_PPU_UNRESOLVED')
    $mailboxStorageWarn  = & $tagCount @('MAILBOX_STORAGE')
    $archiveStorageWarn  = & $tagCount @('ARCHIVE_STORAGE')
    $oneDriveStorageWarn = & $tagCount @('ONEDRIVE_STORAGE')
    $unlicensedWithData  = & $tagCount @('UNLICENSED_DATA','UNLICENSED_OD_DATA','INACTIVE_MAILBOX_FREE')
    $seededVisioOverlap  = & $tagCount @('VISIO_SEEDED')
    $e5DataHoarder       = 0   # 'inactive hold with license' was a text variant of INACTIVE_HOLD
    $inactiveHold        = & $tagCount @('INACTIVE_HOLD')
    $viralCleanup        = & $tagCount @('VIRAL_CLEANUP')
    $highRiskSharing     = & $tagCount @('EXTERNAL_SHARING')
    $noDesktopCount      = & $tagCount @('WEB_MOBILE_ONLY')
    $mobileOnly          = 0   # text sub-classification, no tag
    $noOutlookDesktop    = 0   # text sub-classification, no tag
    $teamsNoDesktop      = 0   # text sub-classification, no tag
    $standaloneAppsWaste = & $tagCount @('STANDALONE_APPS')
    $f3ToF1Downgrade     = & $tagCount @('F3_TO_F1')
    $frontlineDowngrade  = & $tagCount @('FRONTLINE_DOWNGRADE')
    $entraP2Downgrade    = & $tagCount @('ENTRA_P2_DOWNGRADE')
    $odPlan2Waste        = 0   # no OneDrive Plan 2 scenario in v0.8
    $bizPremSecReview    = & $tagCount @('BIZ_PREMIUM_WASTE')
    $securityGap         = & $tagCount @('SECURITY_GAP','DEFENDER_REVIEW')
    $defenderUpsell      = & $tagCount @('DEFENDER_REVIEW')
    $purviewUpsell       = & $tagCount @('COMPLIANCE_COVERAGE')
    # UNATTENDED_HUMAN_USE (274, EX-10) is counted in the TOTAL as well as on its own
    # sub-line: the exec CSV's 'Licensing Compliance Gap (Total)' row already counts it, and
    # a tag that reaches one surface but not the other is exactly the divergence this
    # module's history is made of. A tenant whose only compliance finding was unattended use
    # read 'Licensing check flags: 0 total' in the .txt and Word summary while the CSV
    # reported the user.
    # FRONTLINE_COMPLIANCE IS NOW IN THIS TOTAL. It renders as an indented sub-line of this
    # very figure (the "Frontline desktop breach" line), so a tenant whose only compliance finding was 3 frontline breaches
    # read "Licensing check flags: 0 total" with "3" printed underneath it -- the block
    # violating the invariant its own neighbouring comment states, that the sub-lines are the
    # members summing into the total.
    #
    # TWO tags are still missing and are STILL deliberately left: COMPLIANCE_GAP (the generic
    # one, and the largest population) and CPC_PREREQUISITE. Neither has a sub-line here, so
    # adding them moves a customer-visible number with nothing on screen to corroborate it --
    # a different change, needing its own reasoning about what the total is for. Filed.
    # PBI_UNLICENSED_CONSUMER (177, A4) is counted in the TOTAL as well as on its own
    # sub-line below, for the reason the two tags above it were added: this figure's
    # neighbouring comment states the invariant that the sub-lines are the members summing
    # into it, and a tenant whose only compliance finding was Power BI consumption would
    # otherwise read "Licensing check flags: 0 total" with a positive figure underneath.
    $licensingCheck      = & $tagCount @('CA_COMPLIANCE','CA_MDO_COMBINED','MDO_COMPLIANCE','PIM_COMPLIANCE','RISK_CA_COMPLIANCE','UNATTENDED_HUMAN_USE','FRONTLINE_COMPLIANCE','PBI_UNLICENSED_CONSUMER')
    $licensingCheckCA    = & $tagCountLicensed @('CA_COMPLIANCE','CA_MDO_COMBINED','RISK_CA_COMPLIANCE')
    $licensingCheckCAUnlicensed = & $tagCountUnlicensed @('CA_COMPLIANCE','CA_MDO_COMBINED','RISK_CA_COMPLIANCE')
    $licensingCheckMDO   = & $tagCount @('MDO_COMPLIANCE','CA_MDO_COMBINED')
    $licensingCheckPIM   = & $tagCount @('PIM_COMPLIANCE')
    $licensingCheckFrontline = & $tagCount @('FRONTLINE_COMPLIANCE')
    $licensingCheckUnattended = & $tagCount @('UNATTENDED_HUMAN_USE')
    $licensingCheckPbiConsumer = & $tagCount @('PBI_UNLICENSED_CONSUMER')
    $licenseErrors       = & $tagCount @('LICENSE_ERROR')
    # Unlicensed / not-in-directory users have no Graph usage-report row. That is
    # the expected state, not a collection failure -- counting them here made a
    # clean the reference tenant run read "290 users -- one or more report sources unavailable"
    # when 235 of those were unlicensed. Licensed rows with a missing source still
    # count. The suffix that claimed a fetch failure is gone: a missing per-user
    # row is not the same as a report that did not download.
    $missingSourceUsers  = @($UserRows | Where-Object {
        $missingSources = @([string]$_.'Missing Data Sources' -split ';' |
            ForEach-Object { $_.Trim() } |
            Where-Object { $_ -and $_ -cne 'ArchiveSize' })
        $missingSources.Count -gt 0 -and
        $_.'Assigned Licenses' -ne '[UNLICENSED]' -and
        $_.'Assigned Licenses' -ne '[NOT IN DIRECTORY]'
    }).Count
    $dataGapUsers        = & $tagCount @('DATA_GAP')

    # ── Unassigned license pool (must precede tier subtotals that reference $totalAnnualSpendWithPool) ──
    $unassignedPool = [System.Collections.Generic.List[PSCustomObject]]::new()
    [decimal]$unassignedPoolTotal = 0
    [int]$totalUnassignedSeats = 0
    # Per-server licences (Test-SkuIsPerServerLicense) are named on their own line below the
    # pool instead of being counted in it.
    $serverLicenseSkus = [System.Collections.Generic.List[PSCustomObject]]::new()
    if ($SubscribedSkus) {
        foreach ($sku in $SubscribedSkus) {
            if (-not $sku) { continue }
            $total = $sku.PrepaidUnits.Enabled + $sku.PrepaidUnits.Warning
            $consumed = $sku.ConsumedUnits
            # Above the per-server branch, so the server line lists the same population the
            # pool would have counted it in: an Enabled, per-user subscription.
            if ($sku.CapabilityStatus -ne 'Enabled') { continue }
            # Same rule as Build-ExecutiveSummary's pool: a tenant-level subscription is counted in the spend, once.
            if (Test-SkuIsTenantLevel -Sku $sku.SkuPartNumber -SubscribedSkus @($sku)) { continue }
            if (Test-SkuIsPerServerLicense -Sku $sku.SkuPartNumber) {
                if ($total -gt 0) {
                    $serverLicenseSkus.Add([PSCustomObject]@{ FriendlyName = Resolve-SkuFriendlyName $sku.SkuPartNumber; Total = $total })
                }
                continue
            }
            $unassigned = $total - $consumed
            if ($unassigned -le 0) { continue }
            $price = Get-SkuMonthlyPrice $sku.SkuPartNumber
            if ($price -le 0) { continue }
            $annualWaste = [math]::Round($price * 12 * $unassigned, 2)
            $unassignedPool.Add([PSCustomObject]@{
                FriendlyName = Resolve-SkuFriendlyName $sku.SkuPartNumber
                Total = $total; Unassigned = $unassigned; AnnualWaste = $annualWaste
                UnassignedPct = [math]::Round(($unassigned / $total) * 100, 0)
            })
            $unassignedPoolTotal += $annualWaste
            $totalUnassignedSeats += $unassigned
        }
    }
    # Build-ExecutiveSummary's overview spend already includes this same pool. Reuse the
    # rendered overview total as the percentage denominator instead of adding the pool twice.
    # A missing/zero overview remains the existing zero-safe 0% case.
    $totalAnnualSpendWithPool = [math]::Round([decimal]$totalAnnualSpend, 2)
    $poolPercentage = if ($totalAnnualSpendWithPool -gt 0) { [math]::Round($unassignedPoolTotal / $totalAnnualSpendWithPool * 100, 1) } else { 0 }

    # ── Tier 1 / Tier 2 subtotals ──
    # 'Shared Mailbox Candidate' and 'Automation Account' added to Tier 1 -- both
    # are full-reclaim categories (Tier=1 in their scenarios) belonging in Quick Wins.
    # 'Teams Standalone Shelfware' added (twin of Build-ExecutiveSummary's row and $tier1Savings list, finding
    # #14 2026-07-20): 091's full-reclaim branch is Tier=1, so it belongs in Quick Wins like
    # every sibling Tier-1 category, and MUST also be excluded from $tier2Total below
    # or its euros would double-count across both subtotals.
    # 'Background Sync Only' added (BF-142, twin of Build-ExecutiveSummary's $tier1Savings inclusion list): 050's
    # abandoned-device arm is Tier=1 full-cost. $tier2Total below derives from this list,
    # so the exclusion follows automatically.
    # 'Overlapping License' REMOVED (run 20260903_135829, twin of Build-ExecutiveSummary's
    # $tier1Savings inclusion list): 281-OverlappingLicense books Savings 0 on both arms, so
    # every euro on such a primary is a co-fired finding's. $tier2Total below derives from
    # this list as an EXCLUSION, so the category is named EXPLICITLY in the appended array
    # there -- dropping it from both would move the same euros into Tier 2 instead of leaving
    # them in OTHER SAVINGS, which is the 'Compliance Gap' treatment this rule follows.
    # 2026-11-08: the list, the exclusions and 020's swap exception are the module-scope ones
    # Build-ExecutiveSummary reads (Get-LoaTierSubtotal) -- one copy, so the two subtotals the CSV
    # and this text print can never drift apart again. 'Dormant Admin Review' joined the list.
    $txtTierSubtotals = Get-LoaTierSubtotal -UserRows $UserRows
    $tier1Total = [math]::Round($txtTierSubtotals.Tier1, 2)
    $tier1Pct = if ($totalAnnualSpendWithPool -gt 0) { [math]::Round($tier1Total / $totalAnnualSpendWithPool * 100, 1) } else { 0 }

    # 'Compliance Gap' excluded -- Tier 3 category; savings on those rows come from
    # secondary recs and would inflate Tier 2 without a matching display line.
    $tier2Total = [math]::Round($txtTierSubtotals.Tier2, 2)
    $tier2Pct = if ($totalAnnualSpendWithPool -gt 0) { [math]::Round($tier2Total / $totalAnnualSpendWithPool * 100, 1) } else { 0 }

    # ── Tier 2 individual savings ──
    # BF-173: slice sum over the same three tags the line's Users figure counts (see the
    # note beside $teamsUnbundlingSavings below).
    $frontlineSavings         = & $tagSliceSavings @('FRONTLINE','FRONTLINE_RESCUE','FRONTLINE_BLOCKED')
    $businessBasicSavings     = & $catSavings "Business Downgrade"
    $exoPlan2Savings          = & $catSavings "EXO Right-Sizing"
    $e5UpgradeSavings         = (& $catSavings "Suite Inversion")
    $bundleConsolidationSavings = & $catSavings "Bundle Consolidation"
    # BF-152: these four are the .txt twins of the exec-CSV arbitrage rows and switch to the
    # per-tag slice sum for the same reason -- a whole-row sum here printed euros that
    # belonged to co-fired findings. The remaining $tagSavings readers below (PBI_OVERLAP /
    # EXO_KIOSK / BIZ_PREMIUM_INVERSION) are deliberately NOT switched: their exec-CSV
    # siblings use $catSavings, so changing them here would break the .txt <-> CSV agreement
    # this batch is fixing. Tracked as a follow-up question, not changed here.
    # BF-173 (2026-08-28) narrowed that list: FRONTLINE_RESCUE left it because the Frontline
    # Tier-2 line above is now slice-based over all three FRONTLINE* tags. $frontlineRescueSavings
    # below feeds the SEPARATE 'F-License blocked -> E1/Basic alternative' narrative line, which
    # has no exec-CSV twin at all, so it keeps its whole-row shape (FU-09 territory).
    $e1DowngradeSavings       = & $tagSliceSavings @('E1_TO_BASIC')
    $o365E3DowngradeSavings   = & $tagSliceSavings @('E3_TO_E1')
    $e3DowngradeSavings       = & $tagSliceSavings @('E3_TO_BP')
    $e5VoiceSavings           = & $catSavings "Inactive Audio Conferencing"
    $appArbitrageSavings      = & $tagSliceSavings @('APPS_ARBITRAGE')
    $ppuArbitrageSavings      = & $tagSavings @('PBI_OVERLAP')
    $exoKioskSavings          = & $tagSavings @('EXO_KIOSK')
    $bizPremInversionSavings  = & $tagSavings @('BIZ_PREMIUM_INVERSION')
    $frontlineRescueSavings   = & $tagSavings @('FRONTLINE_RESCUE')
    # BF-173 (2026-08-28): .txt twins of the exec-CSV rows converted in Build-ExecutiveSummary.
    # Money is the per-tag slice sum and the count is tag-based, so each line's euros and its
    # user count describe one population -- and the .txt agrees with its CSV row. $catSavings
    # booked the whole row of every primary carrier (which smuggled a co-fired Cloud PC slice
    # into the Teams Unbundling figure on run 20260828_174043) and $catCount missed carriers
    # demoted out of the primary slot. $frontlineRowCount is a SEPARATE counter from
    # $frontlineCandidate on purpose: that one means 'FRONTLINE tag only' and is what the
    # RIGHT-SIZING / Frontline-candidates lines below deliberately report.
    $teamsUnbundlingSavings   = & $tagSliceSavings @('TEAMS_UNBUNDLING')
    $teamsUnbundlingCount     = & $tagCount   @('TEAMS_UNBUNDLING')
    $frontlineRowCount        = & $tagCount   @('FRONTLINE','FRONTLINE_RESCUE','FRONTLINE_BLOCKED')
    # New Tier-2 Cloud PC line (run-analysis observation, 2026-08-28): 150's reclaim/downsize
    # money had no named line on either surface. Slice-based, display only -- $tier2Total above
    # is computed independently and is unaffected.
    $cpcReclaimSav            = & $tagSliceSavings @('CPC_DORMANT','CPC_NEVER_SIGNED_IN','CPC_LOW_USAGE')
    $cpcReclaimCount          = & $tagCount   @('CPC_DORMANT','CPC_NEVER_SIGNED_IN','CPC_LOW_USAGE')
    # Task 6: .txt twin of the exec-CSV Tier-2 Power BI activity row above.
    $pbiActivitySav           = & $tagSliceSavings @('PBI_SHELFWARE','PBI_VIEWER_FREE')
    # B1: .txt twin of the exec-CSV Tier-2 Power BI PPU row. Same two tags, same slices --
    # PBI_PPU_UNRESOLVED is excluded on both surfaces (always Savings 0).
    $pbiPpuSav                = & $tagSliceSavings @('PBI_PPU_SHELFWARE','PBI_PPU_TO_PRO')
    # Categories that previously had no displayed line item but DO contribute to the Tier subtotals.
    $neverSignedInSav         = & $catSavings "Never Signed In"
    $sharedMbxCandSav         = & $catSavings "Shared Mailbox Candidate"
    $sharedMbxCandCount       = & $catCount   "Shared Mailbox Candidate"
    $automationSav            = & $catSavings "Automation Account"
    $automationCatCount       = & $catCount   "Automation Account"
    $guestPaidSav             = & $catSavings "Guest Account Review"
    $guestPaidCount           = & $catCount   "Guest Account Review"
    # B3: tag + slice, twin of the exec-CSV Non-Human Premium row -- 025 never wins the
    # primary slot against 020 on a shared mailbox, so the category read was always 0.
    $nonHumanSav              = & $tagSliceSavings @('NON_HUMAN_PREMIUM')
    $nonHumanCount            = & $tagCount   @('NON_HUMAN_PREMIUM')
    $exoShelfwareSav          = & $catSavings "Exchange Shelfware"
    $exoShelfwareCount        = & $catCount   "Exchange Shelfware"
    # Twin of Build-ExecutiveSummary's Teams Standalone Shelfware row -- same tagCount/catSavings idiom.
    $teamsStandaloneShelfwareSav   = & $catSavings "Teams Standalone Shelfware"
    $teamsStandaloneShelfwareCount = & $tagCount   @('TEAMS_STANDALONE_SHELFWARE')
    # Mirrors Build-ExecutiveSummary's "Device Account / Stale Intune device reclaim" row
    # exactly: 226-IntuneDeviceStale's tags carry their own category, so
    # catCount/catSavings('Device Account Review') alone misses that half of both the
    # count and the euros. Same two-category-sum idiom.
    # BF-025: this second term must stay in lockstep with its twin in Build-ExecutiveSummary -- it was
    # 'Intune Shelfware' (225's ZERO-device category) and is now 226's own
    # 'Intune Device Reclaim'. A test pins the .txt figure to the CSV figure, so the two
    # sites move together or that pin fails.
    $deviceAcctSav            = (& $catSavings "Device Account Review") + (& $catSavings "Intune Device Reclaim")
    $deviceAcctCount          = & $tagCount   @('DEVICE_ACCOUNT','INTUNE_DEVICE_STALE','INTUNE_DEVICE_NEVER_SYNCED')
    # B3: count-only twin of the exec-CSV Admin Review row (ADMIN_REVIEW is unconditionally
    # Savings=0, so a euro figure here was always another finding's money).
    $adminReviewCount         = & $tagCount   @('ADMIN_REVIEW')
    $forwardingSav            = & $catSavings "Forwarding Mailbox"
    $forwardingCount          = & $catCount   "Forwarding Mailbox"
    $nonHumanAddonSav         = & $catSavings "Non-Human Add-On"
    $nonHumanAddonCount       = & $catCount   "Non-Human Add-On"

    # ── Inactive mailbox count ──
    $inactiveMailboxCount = @($UserRows | Where-Object {
        $_.'Assigned Licenses' -eq '[UNLICENSED]' -and
        ($_.'Litigation Hold' -eq $true -or $_.'Litigation Hold' -eq 'True')
    }).Count

    # ── Account counters ──
    $adminCount = @($UserRows | Where-Object { $_.'Admin Roles' -and $_.'Admin Roles' -ne '' }).Count
    $sharedMbxCount = @($UserRows | Where-Object { $_.'Mailbox Type' -eq 'SharedMailbox' }).Count
    # Licensed subset shown alongside the inventory total (2026-07-13): the docx rendered
    # "Shared mailboxes: 3" while the xlsx/heatmap/exec CSV showed the 1 LICENSED finding --
    # both correct on different bases, but a customer cross-reading the deliverables can't
    # tell that without the basis on the line.
    $sharedMbxLicensed = @($UserRows | Where-Object { $_.'Mailbox Type' -eq 'SharedMailbox' -and $_.'Assigned Licenses' -ne '[UNLICENSED]' -and $_.'Assigned Licenses' -ne '[NOT IN DIRECTORY]' }).Count
    $litHoldCount = @($UserRows | Where-Object { $_.'Litigation Hold' -eq $true -or $_.'Litigation Hold' -eq 'True' }).Count
    $roomCount = @($UserRows | Where-Object { $_.'Mailbox Type' -in @('RoomMailbox','EquipmentMailbox') }).Count
    $guestCount = @($UserRows | Where-Object { $_.'User Type' -eq 'Guest' }).Count
    $guestsLicensed = @($UserRows | Where-Object { $_.'User Type' -eq 'Guest' -and $_.'Assigned Licenses' -ne '[UNLICENSED]' }).Count

    # ── Subscription warnings ──
    $subWarnings = [System.Collections.Generic.List[string]]::new()
    foreach ($alert in (Get-LoaSubscriptionAlertRows -SkuInventoryData $SkuInventoryData -SubscribedSkus $SubscribedSkus)) {
        # StatusDisplay's '(Trial)' marker matches Build-ExecutiveSummary's CSV output, so the
        # same subscription reads identically across the CSV and the .txt/Word report.
        if ($alert.HasKnownDate -and $alert.DaysLeft -lt 0) {
            # A still-Enabled sub can have a NextLifecycle already in the past (e.g. renewal
            # processing lag) -- "-3d remaining" reads as nonsense; match the heatmap's
            # existing "expired Nd ago" wording for the same case.
            $subWarnings.Add("  $($alert.Friendly)`: $($alert.StatusDisplay), expired $([Math]::Abs($alert.DaysLeft))d ago")
        } elseif ($alert.HasKnownDate) {
            $subWarnings.Add("  $($alert.Friendly)`: $($alert.StatusDisplay), $($alert.DaysLeft)d remaining")
        } else {
            $userWord = if ($alert.Consumed -eq 1) { 'user' } else { 'users' }
            $subWarnings.Add("  $($alert.Friendly)`: $($alert.StatusDisplay), no renewal date ($($alert.Consumed) $userWord assigned)")
        }
    }

    # ── Group-based licensing inventory ──
    $groupLicenseInventory = @()
    if ($SkuInventoryData.ContainsKey('GroupLicenseInventory') -and $SkuInventoryData.GroupLicenseInventory) {
        $groupLicenseInventory = @($SkuInventoryData.GroupLicenseInventory)
    }

    # ── Unmapped suites / reference-only ──
    $unmappedSuites = 0
    $referenceOnlyItems = 0
    if ($SkuInventoryData.ContainsKey('SkuData') -and $SkuInventoryData.SkuData.ContainsKey('SuiteIncludes')) {
        $tenantPartNumbers = @()
        if ($SubscribedSkus) { $tenantPartNumbers = @($SubscribedSkus | ForEach-Object { $_.SkuPartNumber }) }
        $suiteMap = $SkuInventoryData.SkuData.SuiteIncludes
        foreach ($key in $suiteMap.Keys) {
            if ($key -in $tenantPartNumbers) {
                # mapped and present -- OK
            } else {
                $referenceOnlyItems++
            }
        }
        # Count tenant SKUs that look like suites but are not in the mapping
        $premiumSuitePattern = 'SPE_E[35]|SPE_F|ENTERPRISEPACK|ENTERPRISEPREMIUM|SPB$|O365_BUSINESS_PREMIUM|M365_BUSINESS'
        foreach ($pn in $tenantPartNumbers) {
            if ($pn -match $premiumSuitePattern -and -not $suiteMap.ContainsKey($pn)) {
                $unmappedSuites++
            }
        }
    }

    # ── Department cost breakdown ──
    $deptCostLines = [System.Collections.Generic.List[string]]::new()
    $deptGroups = $licensedRows | Where-Object { $_.'Department' -and $_.'Department' -ne '' } |
        Group-Object 'Department'
    $deptSorted = $deptGroups | ForEach-Object {
        $deptCost = ($_.Group | Measure-Object -Property 'Annual License Cost (EUR)' -Sum).Sum
        if (-not $deptCost) { $deptCost = 0 }
        [PSCustomObject]@{ Name = $_.Name; Count = $_.Count; Cost = [math]::Round($deptCost, 2) }
    } | Sort-Object Cost -Descending | Select-Object -First 15
    foreach ($d in $deptSorted) {
        $deptCostLines.Add("  $($d.Name): $($d.Count) users, $E$($d.Cost.ToString('N2'))/yr")
    }

    # ── Frontline cost (annual cost of affected users) ──
    # Was matching ALL-CAPS prose ('FRONTLINE CANDIDATE') that the advisory-tone rec text no
    # longer contains -- always evaluated to 0/empty. Resolved against the structured
    # 'All Tags' column via $tagUserSet (same union-index pattern as $tagCount/$tagSavings
    # above), scoped to the FRONTLINE tag ONLY so the cost figure matches the exact same user
    # set as $frontlineCandidate (the count printed alongside it on the same summary line).
    $frontlineCostSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    if ($tagUserSet.ContainsKey('FRONTLINE')) { foreach ($x in $tagUserSet['FRONTLINE']) { [void]$frontlineCostSet.Add($x) } }
    $frontlineCost = if ($frontlineCostSet.Count -eq 0) { 0 } else {
        ($UserRows | Where-Object { $frontlineCostSet.Contains($_.'User Principal Name') } |
            Measure-Object -Property 'Annual License Cost (EUR)' -Sum).Sum
    }
    if (-not $frontlineCost) { $frontlineCost = 0 }

    # ── Data collection warnings from SkuInventoryData ──
    $dataWarnings = [System.Collections.Generic.List[string]]::new()
    if ($SkippedWarnings -and $SkippedWarnings.Count -gt 0) {
        foreach ($w in $SkippedWarnings) { [void]$dataWarnings.Add($w) }
    }

    # ── Load manual audit checklist from LOA_RulePack_M365.json ──
    $manualRules = @()
    $rulePackDocs = @{}
    $rulePackPath = Join-Path (Split-Path $OutputFolder -Parent) 'data\LOA_RulePack_M365.json'
    if (-not (Test-Path $rulePackPath)) {
        # Fall back to the data folder at the repository root (this module sits in modules/)
        $rulePackPath = Join-Path $PSScriptRoot "..\data\LOA_RulePack_M365.json"
    }
    if (Test-Path $rulePackPath) {
        try {
            $rulePackJson = Get-Content $rulePackPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($rulePackJson.docs) {
                foreach ($doc in $rulePackJson.docs) {
                    $rulePackDocs[$doc.id] = $doc
                }
            }
            if ($rulePackJson.rules) {
                $manualRules = @($rulePackJson.rules | Where-Object { $_.manualCheck -and $_.manualCheck.Count -gt 0 })
            }
        } catch {
            Write-Log "Could not load LOA_RulePack_M365.json: $($_.Exception.Message)" -Level WARN
        }
    }

    # ══════════════════════════════════════════════════════════════════
    # BUILD THE SUMMARY TEXT
    # ══════════════════════════════════════════════════════════════════

    # ── HEADER ──
    [void]$sb.AppendLine("M365 LICENSE ASSESSMENT SUMMARY")
    [void]$sb.AppendLine("$(Get-Date -Format 'yyyy-MM-dd')")
    [void]$sb.AppendLine("Report Period: $ReportPeriod")
    if ($TenantDisplayName) { [void]$sb.AppendLine("Tenant: $TenantDisplayName") }
    [void]$sb.AppendLine("================================================================")
    [void]$sb.AppendLine("NOTE: All cost figures are INDICATIVE estimates based on public Microsoft")
    [void]$sb.AppendLine("list prices (EUR). Actual costs may differ due to EA/CSP/volume pricing.")
    [void]$sb.AppendLine("================================================================")
    [void]$sb.AppendLine("")

    # ── EXECUTIVE FINANCIAL SUMMARY ──
    [void]$sb.AppendLine("EXECUTIVE FINANCIAL SUMMARY")
    [void]$sb.AppendLine("  Total Annual M365 Spend      : $E$($totalAnnualSpend.ToString('N2'))")
    [void]$sb.AppendLine("  Estimated Optimization Potential   : $E$($totalMoneyOnTable.ToString('N2'))  ($wastePercentage% of annual spend)")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("  NOTE: Users may appear in multiple categories below (e.g. a dormant account")
    [void]$sb.AppendLine("  can also have a compliance gap). The `"Assessment Distribution`" section")
    [void]$sb.AppendLine("  shows the single primary category assigned to each user.")
    [void]$sb.AppendLine("")

    # ── TIER 1 ──
    [void]$sb.AppendLine("  TIER 1 -- Quick Wins:")
    [void]$sb.AppendLine("    Dormant accounts (no sign-in >${InactiveSignInDays}d)     : $E$($dormantSav.ToString('N2'))  ($dormantTier1Count flagged, $dormantCount primary)")
    # 2026-11-08: twin of the exec CSV's 'Dormant Admin Review' row (040's Tier-1 DORMANT_ADMIN card).
    [void]$sb.AppendLine("    Dormant admin accounts (no interactive sign-in >${InactiveSignInDays}d) : $E$($dormantAdminSav.ToString('N2'))  ($dormantAdminCat flagged)")
    [void]$sb.AppendLine("    Disabled accounts (sign-in blocked)    : $E$($disabledSav.ToString('N2'))  ($disabledPaid paid, $disabledFreeSku free-SKU-only)")
    [void]$sb.AppendLine("    Zero M365 usage (no app activity)      : $E$($noActivitySav.ToString('N2'))  ($noActivityCount flagged)")
    if ($shelfwareSav -ne 0) {
        [void]$sb.AppendLine("    Unused premium add-ons                 : $E$($shelfwareSav.ToString('N2'))  ($shelfwareTagCount flagged)")
    } else {
        # Deliberately hedged: a zero Shelfware category total can also arise from the
        # per-user savings cap, from compliance netting, or from a tag that books nothing
        # anywhere. "may be attributed" is true in all of those; the confident form is not.
        [void]$sb.AppendLine("    Unused premium add-ons                 : $shelfwareTagCount flagged (no separate amount is shown here; amounts may be attributed to each user's primary finding)")
    }
    [void]$sb.AppendLine("    Copilot reclaim (zero usage/readiness) : $E$($copilotReclaimSav.ToString('N2'))  ($copilotReclaim users)")
    # Owner decision 2026-10-24 (ledger I3-5): the label says "Copilot adoption to review", never "zero usage" -- the watchlist holds holders whose usage report was never
    # downloaded and holders the confirmed audit log shows using Copilot. The label is longer than this block's colon column, so it keeps ONE space before the colon (as
    # the longer labels around it do); every other line of the block is byte for byte what it was.
    [void]$sb.AppendLine("    Copilot at risk (Copilot adoption to review) : $E$($copilotAtRiskSav.ToString('N2'))  ($copilotAtRisk users)  [advisory -- not in subtotal]")
    [void]$sb.AppendLine("    Shared mailbox (no license needed <50 GB) : $E$($sharedMbxRemovableSav.ToString('N2'))  ($sharedMbxRemovableCount flagged)")
    [void]$sb.AppendLine("    Never signed in (no Entra sign-in record) : $E$($neverSignedInSav.ToString('N2'))  ($neverSignedIn flagged)")
    [void]$sb.AppendLine("    Shared mailbox candidate (UserMbx as group endpoint) : $E$($sharedMbxCandSav.ToString('N2'))  ($sharedMbxCandCount flagged)")
    [void]$sb.AppendLine("    Automation account (service-account pattern) : $E$($automationSav.ToString('N2'))  ($automationCatCount flagged)")
    [void]$sb.AppendLine("    Guest with paid license            : $E$($guestPaidSav.ToString('N2'))  ($guestPaidCount flagged)")
    [void]$sb.AppendLine("    Non-human premium (shared/room on premium) : $E$($nonHumanSav.ToString('N2'))  ($nonHumanCount flagged)")
    [void]$sb.AppendLine("    Exchange shelfware (zero email)    : $E$($exoShelfwareSav.ToString('N2'))  ($exoShelfwareCount flagged)")
    [void]$sb.AppendLine("    Duplicate licenses (standalone in suite)  : $E$($duplicateSav.ToString('N2'))  ($duplicateCov flagged)")
    [void]$sb.AppendLine("    Teams standalone shelfware (no measured Teams usage) : $E$($teamsStandaloneShelfwareSav.ToString('N2'))  ($teamsStandaloneShelfwareCount flagged)")
    [void]$sb.AppendLine("    ----------------------------------------")
    [void]$sb.AppendLine("    Tier 1 Subtotal             : $E$($tier1Total.ToString('N2'))/yr  ($tier1Pct%)")
    [void]$sb.AppendLine("")

    # ── UNASSIGNED LICENSES ──
    if ($unassignedPool.Count -gt 0) {
        [void]$sb.AppendLine("  UNASSIGNED LICENSES ($totalUnassignedSeats seats across $($unassignedPool.Count) SKU(s)):")
        foreach ($uLic in $unassignedPool) {
            [void]$sb.AppendLine("    $($uLic.FriendlyName): $($uLic.Unassigned)/$($uLic.Total) unassigned")
        }
        [void]$sb.AppendLine("")
    }

    # ── TIER 2 ──
    [void]$sb.AppendLine("  TIER 2 -- Right-Sizing Opportunities:")
    [void]$sb.AppendLine("    E3/E5 -> Frontline F1/F3 (web/mobile only)       : $E$($frontlineSavings.ToString('N2'))  ($frontlineRowCount users)")
    [void]$sb.AppendLine("    Biz Standard -> Basic (no desktop apps used)      : $E$($businessBasicSavings.ToString('N2'))  ($businessDowngrade users)")
    [void]$sb.AppendLine("    Exchange Plan 2 -> Plan 1 (mailbox <50 GB)        : $E$($exoPlan2Savings.ToString('N2'))  ($exoPlan2Review users)")
    # 2026-11-08: twin of the exec CSV's Tier 2 swap row (020's Defender for Office 365 arm).
    [void]$sb.AppendLine("    Shared mailbox -> Defender for Office 365 P1 add-on (<50 GB) : $E$($sharedMbxSwap.Savings.ToString('N2'))  ($($sharedMbxSwap.Users) users)")
    [void]$sb.AppendLine("    E3 + Add-Ons -> E5 Upgrade (cheaper as E5)        : $E$($e5UpgradeSavings.ToString('N2'))  ($suiteInversion users: $e5Upgrade inversion + $e5Consolidation consolidation)")
    [void]$sb.AppendLine("    O365+EMS+Windows -> M365 Bundle (cheaper combined): $E$($bundleConsolidationSavings.ToString('N2'))  ($bundleConsolidation users)")
    [void]$sb.AppendLine("    O365 E1 -> Biz Basic (same features, lower cost)  : $E$($e1DowngradeSavings.ToString('N2'))  ($e1Downgrade users)")
    [void]$sb.AppendLine("    O365 E3 -> E1 (web/mobile only, mailbox <50 GB)   : $E$($o365E3DowngradeSavings.ToString('N2'))  ($o365E3Downgrade users)")
    [void]$sb.AppendLine("    M365 E3 -> Biz Premium (<300 seats, cheaper)      : $E$($e3DowngradeSavings.ToString('N2'))  ($e3ToBP users)")
    [void]$sb.AppendLine("    Inactive Audio Conferencing (E5-bundled)           : $E$($e5VoiceSavings.ToString('N2'))  ($e5VoiceWaste flagged; standalone add-ons under Unused Premium Add-Ons)")
    [void]$sb.AppendLine("    Apps Enterprise -> Apps Business (<300 seats)      : $E$($appArbitrageSavings.ToString('N2'))  ($appArbitrage users)")
    [void]$sb.AppendLine("    PBI PPU Standalone -> Add-On (Pro from suite)     : $E$($ppuArbitrageSavings.ToString('N2'))  ($ppuArbitrage users)")
    [void]$sb.AppendLine("    Web-Only Mailbox (EXO Plan 1, <2 GB)              : $E$($exoKioskSavings.ToString('N2'))  ($exoKioskDowngrade users)")
    [void]$sb.AppendLine("    Biz Std + Add-Ons -> Premium (cheaper)            : $E$($bizPremInversionSavings.ToString('N2'))  ($bizPremInversion users)")
    [void]$sb.AppendLine("    F-License blocked -> E1/Basic alternative         : $E$($frontlineRescueSavings.ToString('N2'))  ($frontlineRescue users)")
    [void]$sb.AppendLine("    Teams Unbundling (zero Teams on bundled suite)    : $E$($teamsUnbundlingSavings.ToString('N2'))  ($teamsUnbundlingCount users)")
    [void]$sb.AppendLine("    Device account / Stale Intune device reclaim     : $E$($deviceAcctSav.ToString('N2'))  ($deviceAcctCount users)")
    [void]$sb.AppendLine("    Cloud PC reclaim / downsize (dormant/low usage)  : $E$($cpcReclaimSav.ToString('N2'))  ($cpcReclaimCount users)")
    # Union-safe count (matches the CSV row in Build-ExecutiveSummary): 176-PowerBiActivityRightsize emits at
    # most one rec per user so PBI_SHELFWARE/PBI_VIEWER_FREE are exclusive today and the plain
    # sum equals the union, but the two surfaces must never disagree if that ever changes.
    [void]$sb.AppendLine("    Power BI Pro unused / viewer on capacity         : $E$($pbiActivitySav.ToString('N2'))  ($(& $tagCount @('PBI_SHELFWARE','PBI_VIEWER_FREE')) users)")
    # B1: union-safe count for the same reason as the row above -- 178 emits at most one rec
    # per user so the two tags are exclusive today, but the two surfaces must never disagree
    # if that ever changes.
    [void]$sb.AppendLine("    Power BI PPU right-sizing (unused / no PPU work) : $E$($pbiPpuSav.ToString('N2'))  ($(& $tagCount @('PBI_PPU_SHELFWARE','PBI_PPU_TO_PRO')) users)")
    [void]$sb.AppendLine("    Admin review (admin on paid productivity SKU)     : $adminReviewCount users (hygiene review -- no savings booked under this finding)")
    [void]$sb.AppendLine("    Forwarding mailbox                                : $E$($forwardingSav.ToString('N2'))  ($forwardingCount users)")
    [void]$sb.AppendLine("    Non-human add-on (Copilot/Visio/PBI/Project)      : $E$($nonHumanAddonSav.ToString('N2'))  ($nonHumanAddonCount users)")
    # run-review item B (2026-07-24): count-only, mirrors the CSV row (Build-ExecutiveSummary's Stale Sign-In row).
    # STALE_SIGNIN is unconditionally Savings=0, so any euro figure here was always a
    # co-fired secondary finding's money. The Tier 2 Subtotal is computed independently.
    $staleSignInCount = & $catCount   "Stale Sign-In"
    [void]$sb.AppendLine("    Stale Sign-In (workload activity, no recent SI)   : $staleSignInCount users (hygiene review -- no savings booked under this finding)")
    [void]$sb.AppendLine("    ----------------------------------------")
    [void]$sb.AppendLine("    Tier 2 Subtotal             : $E$($tier2Total.ToString('N2'))/yr  ($tier2Pct%)")

    # PR A (2026-07-24): narrate the exec CSV's OTHER SAVINGS reconciliation row (PR #27)
    # so the .txt's visible lines + subtotals sum to the Estimated Optimization Potential.
    # Fix wave 1 (review finding 1): this used to derive the pool-EXCLUDED total indirectly
    # as $totalMoneyOnTable - $unassignedPoolTotal, where $unassignedPoolTotal is recomputed
    # from the OPTIONAL -SubscribedSkus param -- correctness silently depended on the caller
    # passing -SubscribedSkus identically to BOTH generators, and omitting it produced a
    # WRONG figure rather than an absent one. $UserRows is Mandatory here, so instead sum
    # savings directly from it, exactly mirroring Build-ExecutiveSummary's own $totalSavings
    # -- this is now independent of the pool parameter entirely.
    $txtTotalSavingsNoPool = ($UserRows | Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum
    if (-not $txtTotalSavingsNoPool) { $txtTotalSavingsNoPool = 0 }
    $txtOtherSavings = [math]::Round($txtTotalSavingsNoPool - ($tier1Total + $tier2Total), 2)
    if ($txtOtherSavings -gt 0) {
        $otherPctTxt = if ($totalAnnualSpendWithPool -gt 0) { [math]::Round($txtOtherSavings / $totalAnnualSpendWithPool * 100, 1) } else { 0 }
        [void]$sb.AppendLine("    Other savings (Tier-3/hygiene-primary users' secondary reclaim) : $E$($txtOtherSavings.ToString('N2'))/yr  ($otherPctTxt%) -- included in Estimated Optimization Potential")
    }
    [void]$sb.AppendLine("")

    # ── TENANT POOL ──
    $poolWarnings = @($unassignedPool | Where-Object { $_.AnnualWaste -gt 0 })
    if ($poolWarnings.Count -gt 0) {
        [void]$sb.AppendLine("  TENANT POOL -- Unassigned License Waste:")
        foreach ($pw in $poolWarnings) {
            [void]$sb.AppendLine("    $($pw.FriendlyName): $($pw.Unassigned)/$($pw.Total) unassigned ($($pw.UnassignedPct)%) -- $E$($pw.AnnualWaste.ToString('N2'))/yr")
        }
        [void]$sb.AppendLine("    ----------------------------------------")
        [void]$sb.AppendLine("    Pool waste total              : $E$($unassignedPoolTotal.ToString('N2'))/yr  ($poolPercentage%)")
        [void]$sb.AppendLine("    Note: Unassigned licenses are paid but unused. Consider whether to reduce")
        [void]$sb.AppendLine("    the seat count at the next renewal or assign them to users. Included in Estimated Optimization Potential total.")
    }
    # ── TENANT RIGHT-SIZING (Teams Rooms Pro -> Basic) ──
    # Narrative twin of the exec CSV's TENANT RIGHT-SIZING TOTAL row: the Word report never sees a Tenant row, so
    # without this block the headline above would carry an amount no visible .txt line names. Same helper, same
    # gate (amount > 0) as the CSV. The header avoids every word M365-AssessmentDoc.ps1 switches sections on
    # (TIER 1/2, UNASSIGNED LICENSES, TENANT POOL, Cost by Department); its parser reads the first line below in
    # the EXEC section, and the Note line is skipped there by its "Note:" prefix.
    $roomsTxt = Get-TeamsRoomsBasicOpportunity -Skus $SubscribedSkus
    if ($roomsTxt.AnnualSavings -gt 0) {
        if ($poolWarnings.Count -gt 0) { [void]$sb.AppendLine("") }
        [void]$sb.AppendLine("  TENANT RIGHT-SIZING -- Teams Rooms:")
        [void]$sb.AppendLine("    Teams Rooms Pro to Basic: $($roomsTxt.EligibleDowngrades) of $($roomsTxt.ProConsumed) rooms -- $E$($roomsTxt.AnnualSavings.ToString('N2'))/yr ($($roomsTxt.BasicConsumed)/25 free Basic slots used)")
        [void]$sb.AppendLine("    Note: Teams Rooms Basic is free for up to 25 certified devices per tenant. Included in Estimated Optimization Potential total.")
        # The exec CSV's descriptive row says this after its lead ("N of M Pro ... -- K room(s) ..."); here the room count and
        # the amount sit in one line, so without the sentence "5 of 5 rooms" would read as five rooms valued at the amount.
        if (@($roomsTxt.UnpricedProSpellings).Count -gt 0) {
            [void]$sb.AppendLine("    Note: $($roomsTxt.ProConsumed - $roomsTxt.PricedProConsumed) room(s) on a retired Rooms licence with no list price are counted in the rooms but not in the amount.")
        }
    }
    # -- SPEND COUNTED, NOT ASSESSED --
    # Narrative twin of the exec CSV's 'Spend' rows (same helper, same gate): the Word report never sees an exec row, so
    # the Total Annual M365 Spend above would carry amounts no visible .txt line names. The header avoids every word
    # M365-AssessmentDoc.ps1 switches sections on (TIER 1/2, UNASSIGNED LICENSES, TENANT POOL, Cost by Department); its
    # parser reads the three line shapes below in the EXEC section, and the Note line is skipped there by its "Note:"
    # prefix. A tenant-level subscription's name is data: a name that carries a switch word (the catalogue spells
    # "Addnl Contacts Tier 1") is written with a hyphen so it cannot flip the parser's section.
    $spendTxt = Get-LoaSpendCountedNotAssessed -UserRows $UserRows -SubscribedSkus $SubscribedSkus
    if ($spendTxt.UnassessedSpend -gt 0 -or $spendTxt.TenantLevelSpend -gt 0) {
        if ($poolWarnings.Count -gt 0 -or $roomsTxt.AnnualSavings -gt 0) { [void]$sb.AppendLine("") }
        [void]$sb.AppendLine("  SPEND COUNTED, NOT ASSESSED:")
        if (@($spendTxt.TenantLevel).Count -gt 0) {
            [void]$sb.AppendLine("    Tenant-level subscriptions (bought for the tenant, never a per-user cost):")
            foreach ($tlTxt in $spendTxt.TenantLevel) {
                $tlName = ("$($tlTxt.FriendlyName)" -replace '(?i)\b(tier) ([12])\b', '$1-$2') -replace '(?i)\b(unassigned) (licenses)\b', '$1-$2' -replace '(?i)\b(tenant) (pool)\b', '$1-$2'
                [void]$sb.AppendLine("      ${tlName}: $($tlTxt.Units) unit(s) -- $E$($tlTxt.Annual.ToString('N2'))/yr")
            }
            $tlPctTxt = if ($totalAnnualSpendWithPool -gt 0) { [math]::Round($spendTxt.TenantLevelSpend / $totalAnnualSpendWithPool * 100, 1) } else { 0 }
            [void]$sb.AppendLine("      Tenant-level subscriptions total : $E$($spendTxt.TenantLevelSpend.ToString('N2'))/yr  ($tlPctTxt%)")
        }
        if ($spendTxt.UnassessedSpend -gt 0) {
            # The head of the line is the one M365-AssessmentDoc.ps1 parses (anchored on "Dynamics 365 user licences: N account(s) -- EUR X/yr"),
            # so it is byte-identical in every variant; only the tail says whether a sign-in route booked part of the counted spend. The booked
            # part has a line of its own just below, which the parser reads: a parser that read a tail would make every wording change a parser change.
            $dynamicsTxtTail = if ($spendTxt.UnassessedClaimed -le 0) {
                "no assessment books them (no Dynamics usage is collected)"
            } elseif ($spendTxt.UnassessedClaimed -ge $spendTxt.UnassessedSpend) {
                "$E$($spendTxt.UnassessedClaimed.ToString('N2'))/yr of it on $($spendTxt.UnassessedClaimedAccounts) disabled, dormant or never-signed-in account(s) is booked for removal (no Dynamics usage is collected)"
            } else {
                "$E$($spendTxt.UnassessedClaimed.ToString('N2'))/yr of it on $($spendTxt.UnassessedClaimedAccounts) disabled, dormant or never-signed-in account(s) is booked for removal, the rest is not assessed (no Dynamics usage is collected)"
            }
            [void]$sb.AppendLine("    Dynamics 365 user licences: $($spendTxt.UnassessedAccounts) account(s) -- $E$($spendTxt.UnassessedSpend.ToString('N2'))/yr counted in spend; $dynamicsTxtTail")
            if ($spendTxt.UnassessedClaimed -gt 0) {
                [void]$sb.AppendLine("    Dynamics 365 user licences booked for removal: $($spendTxt.UnassessedClaimedAccounts) account(s) -- $E$($spendTxt.UnassessedClaimed.ToString('N2'))/yr (disabled, dormant or never signed in)")
            }
        }
        if ($spendTxt.UnassessedClaimed -gt 0) {
            [void]$sb.AppendLine("    Note: these amounts are inside Total Annual M365 Spend and in no saving, apart from the Dynamics 365 amount booked for removal above.")
        } else {
            [void]$sb.AppendLine("    Note: these amounts are inside Total Annual M365 Spend and in no saving.")
        }
    }
    # Kept OUT of the pool block above: M365-AssessmentDoc.ps1 parses that block for its pool
    # table, and its line items are the ': ... EUR' lines -- this one carries no amount. The
    # header also avoids the word the parser switches sections on ("unassigned").
    if ($serverLicenseSkus.Count -gt 0) {
        [void]$sb.AppendLine("")
        [void]$sb.AppendLine("  SERVER LICENSES -- licensed per onboarded server, so not counted as waste:")
        foreach ($sl in $serverLicenseSkus) {
            [void]$sb.AppendLine("    $($sl.FriendlyName): $($sl.Total) license(s) -- compare with the onboarded-server count in Microsoft Defender")
        }
    }
    [void]$sb.AppendLine("================================================================")
    [void]$sb.AppendLine("")

    # ── COST ANALYSIS ──
    [void]$sb.AppendLine("COST ANALYSIS (EUR):")
    [void]$sb.AppendLine("  Total monthly spend         : $E$($totalMonthlySpend.ToString('N2'))")
    [void]$sb.AppendLine("  Total annual spend          : $E$($totalAnnualSpend.ToString('N2'))")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("  Identified waste (annual):")
    [void]$sb.AppendLine("    Dormant accounts (no sign-in >${InactiveSignInDays}d)     : $E$($dormantSav.ToString('N2'))  ($dormantTier1Count flagged, $dormantCount primary)")
    [void]$sb.AppendLine("    Disabled accounts (sign-in blocked)    : $E$($disabledSav.ToString('N2'))  ($disabledPaid paid, $disabledFreeSku free-SKU-only)")
    [void]$sb.AppendLine("    Zero M365 usage (no app activity)      : $E$($noActivitySav.ToString('N2'))  ($noActivityCount flagged)")
    if ($shelfwareSav -ne 0) {
        [void]$sb.AppendLine("    Unused premium add-ons                 : $E$($shelfwareSav.ToString('N2'))  ($shelfwareTagCount flagged)")
    } else {
        # Deliberately hedged: a zero Shelfware category total can also arise from the
        # per-user savings cap, from compliance netting, or from a tag that books nothing
        # anywhere. "may be attributed" is true in all of those; the confident form is not.
        [void]$sb.AppendLine("    Unused premium add-ons                 : $shelfwareTagCount flagged (no separate amount is shown here; amounts may be attributed to each user's primary finding)")
    }
    [void]$sb.AppendLine("    Copilot reclaim (zero usage/readiness) : $E$($copilotReclaimSav.ToString('N2'))  ($copilotReclaim users)")
    # The same neutral label as the TIER 1 line above (owner decision 2026-10-24, ledger I3-5), one space before the colon.
    [void]$sb.AppendLine("    Copilot at risk (Copilot adoption to review) : $E$($copilotAtRiskSav.ToString('N2'))  ($copilotAtRisk users)  [advisory -- not in subtotal]")
    # B10: two lines over the one 'Shared Mailbox' primary partition (see the derivation
    # above). The removal line always renders (it IS the pre-B10 line for a run with no
    # NON_HUMAN_PREMIUM carrier); the downgrade line renders only when that finding exists,
    # so a run or a trimmed CSV without one reads exactly as before.
    if (-not $sharedMbxTagsMeasured) {
        [void]$sb.AppendLine("    Shared mailbox (removal or downgrade)  : $E$($sharedMbxSav.ToString('N2'))  ($sharedMbxCat flagged)")
    } else {
    [void]$sb.AppendLine("    Shared mailbox (no license needed)     : $E$($sharedMbxRemoveSav.ToString('N2'))  ($sharedMbxRemoveCat flagged)")
    }
    if ($sharedMbxTagsMeasured -and $sharedMbxDowngradeCat -gt 0) {
        [void]$sb.AppendLine("    Shared mailbox on a premium suite (downgrade) : $E$($sharedMbxDowngradeSav.ToString('N2'))  ($sharedMbxDowngradeCat flagged)")
    }
    # 2026-11-08: the third part (020's Defender swap), rendered only when such a row exists.
    if ($sharedMbxTagsMeasured -and $sharedMbxSwap.Users -gt 0) {
        [void]$sb.AppendLine("    Shared mailbox -> Defender for Office 365 P1 add-on : $E$($sharedMbxSwap.Savings.ToString('N2'))  ($($sharedMbxSwap.Users) flagged)")
    }
    [void]$sb.AppendLine("    ----------------------------------------")
    # $sharedMbxSav (the whole category) stays in the total -- B10 split the LABEL, not the money.
    $totalIdentifiedWaste = [math]::Round($dormantSav + $disabledSav + $noActivitySav + $shelfwareSav + $copilotReclaimSav + $sharedMbxSav, 2)
    [void]$sb.AppendLine("    Total identified waste    : $E$($totalIdentifiedWaste.ToString('N2'))/yr (excl. duplicate coverage)")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("  Right-sizing potential (annual cost of affected users):")
    [void]$sb.AppendLine("    Frontline candidates      : $E$([math]::Round($frontlineCost, 2).ToString('N2'))  ($frontlineCandidate users)")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("  Cost by Department (top 15):")
    foreach ($line in $deptCostLines) { [void]$sb.AppendLine($line) }
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("================================================================")
    [void]$sb.AppendLine("")

    # ── QUICK WINS ──
    [void]$sb.AppendLine("QUICK WINS:")
    [void]$sb.AppendLine("  Disabled accounts (paid SKU) : $disabledPaid <- sign-in blocked, license cost is wasted")
    [void]$sb.AppendLine("  Disabled accounts (free SKU) : $disabledFreeSku <- free SKU only, no cost impact; review for account hygiene")
    [void]$sb.AppendLine("  Overlapping license assign.  : $overlapping  <- same SKU direct + group (redundant)")
    [void]$sb.AppendLine("  Duplicate suite coverage     : $duplicateCov <- standalone already included in suite")
    [void]$sb.AppendLine("  Guest account waste          : $guestAccountWaste <- external/guest users with paid licenses")
    [void]$sb.AppendLine("  Non-human account waste      : $nonHumanWaste <- shared/room mailboxes on premium suites")
    [void]$sb.AppendLine("  Intune Suite waste           : $intuneSuiteWaste <- redundant Intune add-ons (included in E3/E5 since late 2025)")
    [void]$sb.AppendLine("  Windows license waste        : $windowsLicenseWaste <- standalone Windows E3/E5 on Mac/Mobile-only users")
    [void]$sb.AppendLine("  Over-licensed archive        : $overLicensedArchive <- Exchange Online Archiving add-on unused (small mailbox, no archive)")
    [void]$sb.AppendLine("  Intune shelfware (0 devices) : $intuneShelfware <- Intune/EMS entitlement but zero enrolled devices in Intune")
    [void]$sb.AppendLine("  MDM/MAM waste (web-only)     : $mdmMamWaste <- Intune/EMS entitlement on web-only users (no devices to manage)")
    [void]$sb.AppendLine("  Forwarding mailbox waste      : $forwardingWaste <- paid license only used for mail forwarding; consider whether a Mail Contact or transport rule may suffice")
    [void]$sb.AppendLine("  Forwarding mailbox review     : $forwardingReview <- active user with forward-only config and low exchange activity")
    [void]$sb.AppendLine("")

    # ── ACCOUNT & ROLE FLAGS ──
    [void]$sb.AppendLine("ACCOUNT & ROLE FLAGS:")
    [void]$sb.AppendLine("  Total users analyzed         : $totalUsers")
    [void]$sb.AppendLine("  Unlicensed users             : $unlicensed")
    [void]$sb.AppendLine("  Admin accounts               : $adminCount   <- consider limiting to Entra ID P1/P2")
    [void]$sb.AppendLine("  Guest users with licenses    : $guestsLicensed <- verify if guests need paid licenses")
    [void]$sb.AppendLine("  Shared mailboxes             : $sharedMbxCount ($sharedMbxLicensed licensed) <- licensed ones may not need a license (under 50 GB)")
    [void]$sb.AppendLine("  Litigation Hold (active)     : $litHoldCount <- review whether the account can be deleted to trigger free Inactive Mailbox conversion")
    [void]$sb.AppendLine("  Inactive mailboxes (free)    : $inactiveMailboxCount <- unlicensed + litigation hold = free archival for eDiscovery")
    [void]$sb.AppendLine("  Room/Equipment mailboxes     : $roomCount <- only need a Room license")
    [void]$sb.AppendLine("")

    # ── ACTIVITY-BASED FLAGS ──
    [void]$sb.AppendLine("ACTIVITY-BASED FLAGS:")
    [void]$sb.AppendLine("  Dormant (no sign-in ${InactiveSignInDays}d)  : $dormantTier1Count  <- strongest signal for license removal")
    [void]$sb.AppendLine("  Dormant admin accounts       : $dormantAdminCount <- admin + dormant = high security risk")
    [void]$sb.AppendLine("  Automation accounts          : $automationCount <- dormant interactively but active non-interactive sign-in (scripts/tasks)")
    [void]$sb.AppendLine("  Legacy service accounts      : $legacyServiceCount <- email via POP3/IMAP4/SMTP only, no modern clients (scan-to-email/scripts)")
    [void]$sb.AppendLine("  Never signed in (licensed)   : $neverSignedIn <- no sign-in on record, verify account usage")
    [void]$sb.AppendLine("  NO activity in period        : $noActivityCount  <- review for potential license removal")
    [void]$sb.AppendLine("  Expensive cold storage       : $coldStorageCount <- 0 activity + large mailbox/OneDrive -- paying premium to store data")
    [void]$sb.AppendLine("  Background sync only         : $bgSyncCount <- 0 interactive activity but OneDrive syncing (abandoned device)")
    [void]$sb.AppendLine("  Low Exchange usage (licensed): $lowExchangeCount")
    [void]$sb.AppendLine("")

    # ── RIGHT-SIZING OPPORTUNITIES (expanded) ──
    [void]$sb.AppendLine("RIGHT-SIZING OPPORTUNITIES:")
    [void]$sb.AppendLine("  Frontline candidates (E3/E5) : $frontlineCandidate <- premium suite but only web/mobile usage")
    [void]$sb.AppendLine("  Frontline blocked (archive)  : $frontlineBlocked <- fits frontline profile but archive mailbox prevents downgrade")
    [void]$sb.AppendLine("  Business Basic candidates    : $businessDowngrade <- Business Standard but only web/mobile usage")
    [void]$sb.AppendLine("  E1 -> Business Basic arbitrage : $e1Downgrade <- O365 E1 costs more than Business Basic for identical capabilities")
    [void]$sb.AppendLine("  O365 E3 -> E1 downgrade        : $o365E3Downgrade <- O365 E3 but web/mobile only, no desktop apps, mailbox < 50 GB")
    [void]$sb.AppendLine("  E3 -> Business Premium         : $e3ToBP <- M365 E3 under 300-seat cap, mailbox < 50 GB, cheaper as Business Premium")
    [void]$sb.AppendLine("  Inactive Audio Conferencing    : $e5VoiceWaste <- E5-bundled variant: full E5 but 0 calls and 0 meetings organized; standalone add-on findings are listed under Unused Premium Add-Ons")
    [void]$sb.AppendLine("  Apps Ent -> Apps Business       : $appArbitrage <- Apps for Enterprise under 300-seat cap, identical to cheaper Apps for Business")
    [void]$sb.AppendLine("  PBI PPU -> PPU Add-On           : $ppuArbitrage <- standalone PPU on users who already get Pro from suite; consider consolidating to add-on")
    [void]$sb.AppendLine("  OneDrive Plan 2 -> Plan 1      : $odPlan2Waste <- standalone OneDrive Plan 2 (unlimited) but using < 900 GB (Plan 1 1 TB suffices)")
    [void]$sb.AppendLine("  Entra P2 -> P1 downgrade       : $entraP2Downgrade <- standalone Entra P2 but no admin roles, no PIM, no risk-based CA")
    [void]$sb.AppendLine("  Web-Only Mailbox               : $exoKioskDowngrade <- standalone Exchange Plan 1 but web-only email access and < 2 GB mailbox")
    [void]$sb.AppendLine("  Std -> Business Premium         : $bizPremInversion <- Business Standard + security/compliance add-ons exceed Business Premium price")
    [void]$sb.AppendLine("  Biz Premium security review    : $bizPremSecReview <- Business Premium + Defender Suite for Business -- verify advanced capabilities justify add-on")
    [void]$sb.AppendLine("  Frontline rescue               : $frontlineRescue <- F3 blocked (archive) but web/mobile only -- rescue to E1 or Business Basic")
    [void]$sb.AppendLine("  Standalone apps waste        : $standaloneAppsWaste <- desktop app SKU but only web/mobile usage")
    [void]$sb.AppendLine("  F3 to F1 downgrade           : $f3ToF1Downgrade <- F3 user with empty mailbox/OneDrive")
    [void]$sb.AppendLine("  E1/Basic -> Frontline F3/F1  : $frontlineDowngrade <- web/mobile-only E1/Basic holders -- count includes blocked and review-only cases")
    [void]$sb.AppendLine("  Frontline add-on bloat       : $frontlineAddonBloat <- F-series base + add-ons exceed Business Premium/E3 cost")
    [void]$sb.AppendLine("  No desktop app users         : $noDesktopCount <- candidates for web-only / F-license")
    [void]$sb.AppendLine("  Mobile-only app users        : $mobileOnly  <- candidates for frontline license")
    [void]$sb.AppendLine("  No Outlook desktop users     : $noOutlookDesktop <- may not need Outlook desktop license")
    [void]$sb.AppendLine("  Teams no-desktop users       : $teamsNoDesktop <- candidates for F-license")
    [void]$sb.AppendLine("  E5 suite inversions           : $e5Upgrade <- E3 + add-ons exceed E5 price -- upgrade saves money")
    [void]$sb.AppendLine("  E5 consolidation              : $e5Consolidation   <- E3 + add-ons at break-even -- simplifies to 1 SKU")
    [void]$sb.AppendLine("  Bundle consolidation          : $bundleConsolidation <- O365+EMS+Windows separately = cheaper as M365 bundle")
    [void]$sb.AppendLine("  Inactive Teams Entitlement     : $teamsUnbundling <- bundled suite with 0 Teams activity; consider `"Without Teams`" variant")
    [void]$sb.AppendLine("  EXO Plan 2 downgrade         : $exoPlan2Review <- mailbox under 50 GB, Plan 1 may suffice")
    [void]$sb.AppendLine("")

    # ── PRODUCT-SPECIFIC FLAGS ──
    [void]$sb.AppendLine("PRODUCT-SPECIFIC FLAGS:")
    [void]$sb.AppendLine("  Shelfware (confirmed)       : $shelfwareCount <- expensive license, no desktop/mobile app activity detected")
    [void]$sb.AppendLine("  Shelfware (review)          : $shelfwareReview <- web-only activity detected, verify if standalone license is needed")
    [void]$sb.AppendLine("  Teams Phone PSTN review      : $phoneNoPlan <- Teams Phone SKU, no Microsoft Calling Plan (may use Direct Routing/Operator Connect)")
    [void]$sb.AppendLine("  Calling Plan waste            : $callingPlanWaste <- paid Calling Plan (MCOPSTN) but 0 Teams calls in report period")
    [void]$sb.AppendLine("  AI add-on overlap (definitive): $aiAddonOverlap <- Teams Premium + Copilot, 0 meetings organized; review whether Premium is still needed")
    [void]$sb.AppendLine("  AI overlap review (soft)       : $aiOverlapReview <- Teams Premium + Copilot, has meetings -- check webinar need")
    [void]$sb.AppendLine("  Entra Suite overlap          : $entraSuiteOverlap <- standalone P2/Governance redundant under Entra Suite")
    [void]$sb.AppendLine("")

    # ── COPILOT RECLAIM PIPELINE ── (pure adoption dashboard -- uses the tag-based counters,
    # NOT the primary-category $copilotActive/$copilotAtRisk/$copilotReclaim above, so this
    # section agrees with the CSV's 'Copilot' tier for the same tenant. $copilotPrereq/
    # $copilotStudioUsers are already tag-based.)
    $copilotTotal = $copilotActiveTag + $copilotAtRiskTag + $copilotReclaimTag + $copilotPrereq
    $copilotProperly = $copilotActiveTag + $copilotAtRiskTag + $copilotReclaimTag
    [void]$sb.AppendLine("COPILOT RECLAIM PIPELINE:")
    [void]$sb.AppendLine("  Total Copilot license holders  : $copilotTotal")
    [void]$sb.AppendLine("  +-- Properly licensed           : $copilotProperly")
    [void]$sb.AppendLine("  +-- KEEP (active usage)         : $copilotActiveTag <- Copilot activity detected across M365 apps")
    # The two WATCHLIST lines are neutral (PR 3, review findings R3 and Q1): the population also holds the holders the audit log shows interacting without a
    # verified prompt and the holders whose usage report never downloaded (100's unmeasured arm asks for the usage to be verified and asserts no non-use), so
    # no aggregate line may say "zero Copilot" or call them enablement candidates. The parser (M365-AssessmentDoc.ps1) reads the counts off the labels, which
    # did not change.
    [void]$sb.AppendLine("  +-- WATCHLIST (at risk)         : $copilotAtRiskTag <- Copilot adoption to review, active in M365 workloads")
    [void]$sb.AppendLine("  +-- RECLAIM (no readiness)      : $copilotReclaimTag <- zero Copilot AND zero workload activity; candidate for reassignment")
    [void]$sb.AppendLine("  +-- Prerequisite missing        : $copilotPrereq <- Copilot assigned without qualifying base license")
    [void]$sb.AppendLine("  +-- Copilot Studio              : $copilotStudioUsers <- admin/developer tool, separate from productivity Copilot")
    # The Purview audit log's view of the same holders (PR 3), straight after the last tree line and only outside the Unread state: the builder's gate is the
    # CSV rows' gate. The label column is the block's own (28 wide, the colon at the same place); a longer label keeps one space before the colon. The parser
    # reads the state line through an explicit branch (its words after the colon are no count) and the bucket lines through the tree pattern.
    $cpAuditTxt = Get-LoaCopilotAuditView -UserRows $UserRows -TagUsers $tagUserSet -State $CopilotAuditState -Reason $CopilotAuditReason -Window $CopilotAuditWindow
    if ($cpAuditTxt.Written) {
        [void]$sb.AppendLine("  +-- $('Audit log'.PadRight(28)): $($cpAuditTxt.StateWords)")
        foreach ($cpAuditTxtBucket in $cpAuditTxt.Buckets) {
            $cpAuditTxtPad = [math]::Max(28, $cpAuditTxtBucket.TxtLabel.Length + 1)
            [void]$sb.AppendLine("  +-- $($cpAuditTxtBucket.TxtLabel.PadRight($cpAuditTxtPad)): $($cpAuditTxtBucket.Users) <- $($cpAuditTxtBucket.TxtNote)")
        }
    }
    [void]$sb.AppendLine("  Reclaim savings                : $E$($copilotReclaimSavTag.ToString('N2'))/yr  (immediate -- no usage, no readiness)")
    [void]$sb.AppendLine("  Watchlist (at risk)             : $copilotAtRiskTag users  (Copilot adoption to review, active in M365 workloads)")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("  Power BI Pro (Premium Cap.)  : $pbiProReview <- consumers may use Free; creators/publishers still need Pro")
    [void]$sb.AppendLine("  Power BI Pro unused (activity log) : $pbiActivityUnused <- no activity recorded in the collected log (up to 27 days)")
    [void]$sb.AppendLine("  Power BI viewer on capacity (Free) : $pbiViewerFree <- view-only, all viewed workspaces on qualifying F64+/P capacity, Free if the semantic model is confirmed")
    [void]$sb.AppendLine("  Power BI viewer not Free-eligible  : $pbiViewerBlocked <- view-only, content not confirmed on F64+/P capacity")
    [void]$sb.AppendLine("  Power BI PPU unused (activity log) : $pbiPpuUnused <- Premium Per User assigned, no activity recorded in the collected log")
    [void]$sb.AppendLine("  Power BI PPU to Pro                : $pbiPpuToPro <- activity recorded, but none of it in a Premium Per User workspace")
    [void]$sb.AppendLine("  Power BI PPU unclassified          : $pbiPpuUnresolved <- a workspace it used could not be read from the inventory, so the license question stays open")
    [void]$sb.AppendLine("  Mailbox storage warnings     : $mailboxStorageWarn <- Plan 1/Plan 2 mailbox approaching storage limit")
    [void]$sb.AppendLine("  Archive storage warnings     : $archiveStorageWarn <- measured archive capacity and entitlement review")
    [void]$sb.AppendLine("  OneDrive storage warnings    : $oneDriveStorageWarn <- Business/E1 OneDrive approaching 1 TB limit")
    [void]$sb.AppendLine("  Unlicensed with data         : $unlicensedWithData <- unlicensed user with mailbox/OneDrive data at risk of deletion")
    [void]$sb.AppendLine("  Seeded Visio overlap          : $seededVisioOverlap <- Visio Plan 1 redundant with built-in Visio web app in E3/E5")
    [void]$sb.AppendLine("  E5 data hoarder               : $e5DataHoarder <- expensive license retained needlessly for litigation hold (free Inactive Mailbox)")
    [void]$sb.AppendLine("  Inactive hold (cheap SKU)    : $inactiveHold <- cheaper license on held mailbox; review whether account deletion would trigger free Inactive Mailbox conversion")
    [void]$sb.AppendLine("  Viral/exploratory cleanup    : $viralCleanup <- free trial SKUs alongside paid suites (provisioning conflict risk)")
    [void]$sb.AppendLine("  High risk sharing             : $highRiskSharing <- heavy external file sharing without DLP/Purview coverage")
    [void]$sb.AppendLine("")

    # ── CLOUD PC UTILIZATION ──
    $cpcDormant = & $tagCount @('CPC_DORMANT','CPC_NEVER_SIGNED_IN')
    $cpcReview  = & $tagCount @('CPC_LOW_USAGE')
    if ($cpcDormant -gt 0 -or $cpcReview -gt 0) {
        [void]$sb.AppendLine("CLOUD PC UTILIZATION:")
        # BF-172 (2026-08-28): the window claim ('90d') was fabricated -- the aggregated Cloud
        # PC report carries no timespan filter (see the Cloud PC note in Build-ExecutiveSummary).
        # The 'never connected' legend was also wrong for the row as a whole: it covers
        # CPC_DORMANT (connected once, nothing recorded in the window) as well as
        # CPC_NEVER_SIGNED_IN, and only 2 of 7 on run 20260828_174043 had never connected.
        [void]$sb.AppendLine("  Dormant Cloud PC (0 hrs)      : $cpcDormant <- no recorded Cloud PC connection time; review whether the assignment is still needed")
        [void]$sb.AppendLine("  Cloud PC Review (< 10 hrs)    : $cpcReview <- very low Cloud PC usage; review whether the assignment is still justified")
        [void]$sb.AppendLine("")
    }

    # ── LICENSING COMPLIANCE ──
    [void]$sb.AppendLine("LICENSING COMPLIANCE (evidence-driven):")
    [void]$sb.AppendLine("  Licensing check flags        : $licensingCheck total")
    [void]$sb.AppendLine("    Conditional Access (no P1) : $licensingCheckCA <- licensed users in CA policy scope without Entra ID P1")
    [void]$sb.AppendLine("    Unlicensed in CA scope     : $licensingCheckCAUnlicensed$(if ($licensingCheckCAUnlicensed -gt 0) { ' <- no licence to buy P1 against; exclude from policy or license the account' } else { '' })")
    [void]$sb.AppendLine("    MDO (no entitlement)       : $licensingCheckMDO <- users in MDO policy scope without Defender for Office 365")
    [void]$sb.AppendLine("    PIM (no P2)                : $licensingCheckPIM <- users with PIM roles without Entra ID P2")
    [void]$sb.AppendLine("    Frontline desktop breach   : $licensingCheckFrontline <- F1/F3 users with desktop Office activations (audit risk)")
    [void]$sb.AppendLine("    Unattended license in use  : $licensingCheckUnattended <- unattended/RPA-only accounts showing a person's own use")
    # Names BOTH qualifying licenses, for the reason its exec-CSV twin above does. The label
    # column is fixed-width here, so it is the compact "(no Pro/PPU)" rather than the CSV row's
    # prose; the trailing explanation already said "no Power BI license" and is unchanged.
    [void]$sb.AppendLine("    Power BI (no Pro/PPU)      : $licensingCheckPbiConsumer <- accounts acting on shared-capacity Power BI content with no Power BI license")
    [void]$sb.AppendLine("  License assignment errors    : $licenseErrors <- group-based licensing failures (insufficient seats, conflicts)")
    # -- EX-15 / EX-01 tenant-level MDO notices: the narrative twins of the two exec-CSV
    # "Tenant" rows in Build-ExecutiveSummary (same file). They live HERE, in LICENSING
    # COMPLIANCE, because this is the one section that reaches the customer Word document:
    # M365-AssessmentDoc.ps1 flips $currentSection on '^LICENSING COMPLIANCE\s*\(' and
    # captures every ':\s*\d+' line below it into $result.compliance, which
    # generate-report.js renders as the 'Licensing Compliance' key/value table (whose own
    # standing Note already offers the exclude-from-policy alternative these rows name).
    # SHAPE IS LOAD-BEARING, three ways:
    #   1. The label carries NO colon -- the parser splits on the FIRST ':' and everything
    #      after it becomes the table's value cell.
    #   2. A digit must follow that colon or the line is not captured at all; the count
    #      phrase leads the value, so the cell is grammatical at a count of 1 (the parser's
    #      own '<-' split is a no-op -- it splits on U+2190 while this file writes ASCII --
    #      so the whole explanation rides into the cell verbatim; probe-verified).
    #   3. Neither line may start with a section-header token ('Tenant:', 'NOTE:',
    #      'SUBSCRIPTION WARNINGS', ...) or it would be swallowed as a header/tenant id.
    # These are TENANT-level facts, so they sit at the section's own 2-space indent, never
    # under the 4-space "Licensing check flags" group whose members sum into that total.
    # Deliberately count-only and money-free: no ':\s*EUR' text, so the Tier 1/Tier 2 money
    # parsers cannot see them.
    if ($AtpPolicyLoaded -and $AtpSpoTeamsOdbEnabled -and $SpoAccessNoMdoCount -gt 0) {
        $txtSpoPhrase = Get-LoaCountPhrase -Count $SpoAccessNoMdoCount -Singular 'licensed user'
        [void]$sb.AppendLine("  MDO workload protection      : $txtSpoPhrase with SharePoint/OneDrive access but no Defender for Office 365 entitlement <- Safe Attachments for SharePoint/OneDrive/Teams is enabled tenant-wide, and Microsoft's licensing terms require every user with such access to be MDO-licensed while that protection is on. The count follows access entitlement, not measured activity, so it is an upper bound -- some of these seats may also be recommended for removal or downgrade elsewhere in this report. Options: license the remaining population (MDO P1), or disable the workload protection.")
    }
    if ($MdoScopedSharedCount -gt 0) {
        $txtSharedPhrase = Get-LoaCountPhrase -Count $MdoScopedSharedCount -Singular 'shared mailbox' -Plural 'shared mailboxes'
        $txtPoolPhrase   = Get-LoaCountPhrase -Count $MdoUnassignedUnits -Singular 'unassigned Defender-bearing seat'
        [void]$sb.AppendLine("  MDO shared mailbox scope     : $txtSharedPhrase in scope of Defender for Office 365 policies and carrying no Defender for Office 365 entitlement <- Microsoft's licensing terms require each to hold one in addition to user licensing ($txtPoolPhrase currently available in the tenant). Options: assign or purchase enough MDO entitlements to cover these mailboxes, or exclude them from the MDO policies.")
    }

    # A4 / Q2 twin of Build-ExecutiveSummary's POWER BI GUEST NOTICE row. Tenant-level, so
    # it sits at the section's own 2-space indent rather than under the 4-space "Licensing
    # check flags" group whose members sum into that total -- a guest is deliberately NOT in
    # that total, since 177 emits no tag for one. Same shape contract as the two MDO notices
    # above: no colon in the label, a digit immediately after the colon, no section-header
    # token in the lead, and no ':\s*EUR' anywhere so the money parsers cannot see it.
    if ($PbiGuestConsumerCount -gt 0) {
        $txtPbiGuestPhrase = Get-LoaCountPhrase -Count $PbiGuestConsumerCount -Singular 'guest account'
        [void]$sb.AppendLine("  Power BI guest consumers     : $txtPbiGuestPhrase on Power BI content in workspaces on shared capacity, with no Power BI license in this tenant <- a free license cannot consume shared-capacity content, but a guest's Power BI license can come from their home tenant, which this audit cannot see. Options: confirm licensing with the guest's home organisation, assign Power BI Pro here, move that content to F64+ or Premium capacity, or remove the guest's access to it.")
    }

    # PR C (C3) twin of Build-ExecutiveSummary's capacity-trade tenant row: the IDENTICAL
    # sentence from the one private builder (an identity pin compares the two surfaces
    # verbatim), at the section's own 2-space indent like the guest twin above. Same shape
    # contract: the only colon precedes a digit (the seat count), no ':\s*EUR' anywhere --
    # the euros sit inside "(about EUR ...)" and "lists at about EUR ...", which no money
    # parser reads -- so the AssessmentDoc COMPLIANCE parser keeps the line and the Tier
    # money parsers never see it.
    if ($PbiCapacityCandidateCount -gt 0) {
        $txtPbiTrade = Get-LoaPbiCapacityTradeSentence -CandidateCount $PbiCapacityCandidateCount `
            -CapacityState $PbiQualifyingCapacityState `
            -ProMonthly (Get-SkuMonthlyPrice 'POWER_BI_PRO') `
            -F64Monthly (Get-SkuMonthlyPrice 'FABRIC_F64') `
            -F64Reserved (Get-SkuMonthlyPrice 'FABRIC_F64_RESERVED')
        [void]$sb.AppendLine("  $txtPbiTrade")
    }

    # Twin of Build-ExecutiveSummary's LEGACY DYNAMICS 365 MARKETING row: same helper, same gate (a count above zero),
    # at the section's own 2-space indent. The same shape contract as the notices above: no colon in the label, a
    # digit immediately after the colon, no section-header token in the lead, no ':\s*EUR' anywhere.
    $txtLegacyMarketing = Get-LoaLegacyMarketingAccountCount -UserRows $UserRows
    if ($txtLegacyMarketing -gt 0) {
        $legacyMarketingRetired = Get-LoaLegacyMarketingRetiredNote
        [void]$sb.AppendLine("  Legacy Marketing licences    : $txtLegacyMarketing account(s) hold D365_MARKETING_USER$legacyMarketingRetired, a licence Microsoft no longer renews since September 2025 <- user access is tenant-level under Customer Insights -- review at renewal")
    }

    # DIGIT-LEADING BY CONTRACT: M365-AssessmentDoc.ps1's COMPLIANCE test captures a line only
    # when it matches ':\s*\d+', and its -ne '0' skip drops it when the value is exactly '0'. Leading
    # with "no DLP policies..." would be silently dropped -- the exact failure PR #227 fixed.
    # Gates KEPT IDENTICAL to Build-ExecutiveSummary's; a behavioural parity matrix fails if
    # either side moves alone. Placement inside LICENSING COMPLIANCE is what routes it into
    # $result.compliance.
    $pvTxtParts = @()
    if ($PurviewDlpCount -eq 0)       { $pvTxtParts += '0 DLP policies' }
    if ($PurviewLabelCount -eq 0)     { $pvTxtParts += '0 sensitivity labels' }
    if ($PurviewRetentionCount -eq 0) { $pvTxtParts += '0 retention policies' }
    if ($pvTxtParts.Count -gt 0) {
        $pvTxtPhrase = (Join-LoaOxford -Items $pvTxtParts) + ' configured'
        [void]$sb.AppendLine("  Purview deployment           : $pvTxtPhrase <- a count of policy objects that exist -- labels only when active, DLP and retention whether enabled or not -- and not an assessment of how any of them are scoped. The per-user compliance column reports what each license entitles an account to, not what is deployed. Options: compare the two, then decide whether these controls are wanted here, and whether the licensing matches that answer.")
    }
    [void]$sb.AppendLine("")

    # ── DATA QUALITY ──
    [void]$sb.AppendLine("DATA QUALITY:")
    [void]$sb.AppendLine("  Users with missing sources  : $missingSourceUsers$(if ($missingSourceUsers -gt 0) { ' <- per-user report rows absent' } else { '' })")
    # DATA_GAP is the Cloud PC usage-collection gap, not an unrecognised SKU: the licence is
    # named and priced, the usage API is what did not answer. The old label had never been seen
    # by a customer because the card could not fire until the collection failure became
    # detectable -- so this is the first run where it would have been read, and read wrongly.
    [void]$sb.AppendLine("  Cloud PC usage not collected: $dataGapUsers$(if ($dataGapUsers -gt 0) { ' <- Cloud PC utilization could not be assessed for these users' } else { '' })")
    [void]$sb.AppendLine("  Frontline REVIEW (data gap) : $frontlineReview$(if ($frontlineReview -gt 0) { ' <- missing M365 app platform data' } else { '' })")
    $businessReview = & $tagCount @('BIZ_BASIC_REVIEW')
    [void]$sb.AppendLine("  Business REVIEW (data gap)  : $businessReview$(if ($businessReview -gt 0) { ' <- missing M365 app platform data' } else { '' })")
    [void]$sb.AppendLine("")

    # ── RUNTIME MAPPING VALIDATION ──
    [void]$sb.AppendLine("RUNTIME MAPPING VALIDATION:")
    [void]$sb.AppendLine("  Unmapped suites in tenant   : $unmappedSuites")
    [void]$sb.AppendLine("  Reference-only items (OK)   : $referenceOnlyItems$(if ($referenceOnlyItems -gt 0) { ' <- mapping entries for SKUs not in this tenant (expected)' } else { '' })")
    [void]$sb.AppendLine("")

    # ── SECURITY & COMPLIANCE UPSELL ──
    [void]$sb.AppendLine("SECURITY & COMPLIANCE UPSELL:")
    [void]$sb.AppendLine("  No Defender protection       : $securityGap  <- Business Basic/Standard without any protection")
    [void]$sb.AppendLine("  Defender Suite upsell        : $defenderUpsell <- Business Premium -> add Defender Suite add-on")
    [void]$sb.AppendLine("  Purview upsell               : $purviewUpsell <- no advanced compliance add-on detected")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("")

    # ── SUBSCRIPTION WARNINGS ──
    if ($subWarnings.Count -gt 0) {
        [void]$sb.AppendLine("SUBSCRIPTION WARNINGS ($($subWarnings.Count) SKU(s) expiring within 90d or non-Enabled):")
        foreach ($sw in $subWarnings) { [void]$sb.AppendLine($sw) }
        [void]$sb.AppendLine("")
    }

    # ── GROUP-BASED LICENSING INVENTORY ──
    [void]$sb.AppendLine("================================================================")
    if ($groupLicenseInventory.Count -gt 0) {
        [void]$sb.AppendLine("GROUP-BASED LICENSING INVENTORY:")
        foreach ($g in $groupLicenseInventory) {
            $_gMembers = if ([int]$g.'Member Count' -lt 0) { 'unknown' } else { $g.'Member Count' }
            [void]$sb.AppendLine("  $($g.'Group Name') [$($g.'Membership Type'), $_gMembers members]: $($g.'Assigned Licenses')")
        }
    }

    # ── ASSESSMENT DISTRIBUTION ──
    [void]$sb.AppendLine("================================================================")
    [void]$sb.AppendLine("ASSESSMENT DISTRIBUTION:")
    $catGroups = $UserRows | Where-Object { $_.'Assessment Category' -and $_.'Assessment Category' -ne 'No Findings' -and $_.'Assessment Category' -ne 'Unlicensed' } |
        Group-Object 'Assessment Category' | Sort-Object Count -Descending
    foreach ($g in $catGroups) {
        [void]$sb.AppendLine("  $($g.Name): $($g.Count)")
    }
    [void]$sb.AppendLine("")

    # ── FILES ──
    [void]$sb.AppendLine("================================================================")
    [void]$sb.AppendLine("FILES:")
    [void]$sb.AppendLine("  [1] M365_LicenseOptimization_$Timestamp.csv   -- main per-user report with assessments")
    [void]$sb.AppendLine("  [2] M365_ServicePlanDetail_$Timestamp.csv     -- granular SKU/service-plan per user")
    [void]$sb.AppendLine("  [3] M365_SkuInventory_$Timestamp.csv          -- tenant-level license inventory")
    [void]$sb.AppendLine("  [4] This summary file")
    [void]$sb.AppendLine("  [5] M365_ExecutiveSummary_$Timestamp.csv      -- executive financial summary (Estimated Optimization Potential)")
    [void]$sb.AppendLine("  [6] M365_LicenseOptimization_$Timestamp.xlsx  -- Excel workbook (if ImportExcel installed)")
    [void]$sb.AppendLine("  [7] M365_LicenseDelta_$Timestamp.csv          -- delta comparison (if -PriorReportPath specified)")
    [void]$sb.AppendLine("")

    # ── PRICING DISCLAIMER ──
    [void]$sb.AppendLine("PRICING DISCLAIMER:")
    [void]$sb.AppendLine("  All cost figures in this report are INDICATIVE estimates based on publicly available")
    [void]$sb.AppendLine("  Microsoft list prices (EUR). Actual costs may differ due to Enterprise Agreement (EA)")
    [void]$sb.AppendLine("  pricing, volume discounts, CSP partner margins, regional variations, promotional rates,")
    [void]$sb.AppendLine("  or contract-specific terms. Treat all financial figures as directional guidance for")
    [void]$sb.AppendLine("  prioritization -- not as exact billing amounts. Always verify against your actual")
    [void]$sb.AppendLine("  Microsoft invoice or licensing agreement before making financial commitments.")
    [void]$sb.AppendLine("")

    # ── NOTES ──
    [void]$sb.AppendLine("NOTES:")
    [void]$sb.AppendLine("  - Usage data has ~48h reporting latency.")
    [void]$sb.AppendLine("  - Intensity thresholds are configurable via parameters. Current:")
    [void]$sb.AppendLine("      Exchange: Low < 50, High > 500")
    [void]$sb.AppendLine("      Teams:    Low < 20, High > 200")
    [void]$sb.AppendLine("      OneDrive: Low < 10, High > 100")
    [void]$sb.AppendLine("      SharePoint: Low < 10, High > 100")
    [void]$sb.AppendLine("  - Dormant threshold: no interactive sign-in for $InactiveSignInDays days.")
    [void]$sb.AppendLine("  - The `"No Desktop Apps`" flag means the user used M365 apps (Word/Excel/etc.)")
    [void]$sb.AppendLine("    via web and/or mobile but NEVER on a Windows or Mac desktop client in the report period.")
    [void]$sb.AppendLine("  - `"No Outlook Desktop`" = user accesses email via OWA and/or mobile Outlook but never via Outlook desktop client.")
    [void]$sb.AppendLine("  - `"Teams No Desktop`" = user accesses Teams via web/mobile but not via desktop client.")
    [void]$sb.AppendLine("  - Mailbox Size and OneDrive Storage help identify data that must be migrated before removal.")
    [void]$sb.AppendLine("  - Sign-in activity uses the beta Graph API -- requires AuditLog.Read.All permission.")
    [void]$sb.AppendLine("  - Mailbox type detection requires the ExchangeOnlineManagement module (optional).")
    [void]$sb.AppendLine("    Shared mailboxes under 50 GB do not need a license; over 50 GB they need one for")
    [void]$sb.AppendLine("    auto-expanding archive. Room/Equipment mailboxes only need a Room license.")
    [void]$sb.AppendLine("  - Admin role detection: admin accounts are candidates for Entra ID P1/P2-only licensing,")
    [void]$sb.AppendLine("    not full productivity suites. Consider using a separate daily-driver account for productivity.")
    [void]$sb.AppendLine("  - License Assignment Path uses the beta API licenseAssignmentStates property.")
    [void]$sb.AppendLine("    `"Overlapping`" means the same SKU is assigned both directly and via group --")
    [void]$sb.AppendLine("    the direct assignment may be redundant and is a candidate for review.")
    [void]$sb.AppendLine("  - Duplicate Coverage: if a user has a suite (e.g. M365 E3) AND a standalone SKU that")
    [void]$sb.AppendLine("    the suite already includes (e.g. Exchange Online Plan 2), the standalone is redundant.")
    [void]$sb.AppendLine("  - E5 Upgrade: if a user has E3 + E5-only add-ons (MDO P2, Defender for Endpoint P2,")
    [void]$sb.AppendLine("    Defender for Identity, Defender for Cloud Apps, Teams Phone, Audio Conf, PBI Pro, Entra P2,")
    [void]$sb.AppendLine("    Defender Suite/Purview Suite bundles), consolidating to E5 is often cheaper.")
    [void]$sb.AppendLine("    Note: MDO P1 is being added to E3 starting Summer 2026. MDE P1 is already included in E3.")
    [void]$sb.AppendLine("  - Shelfware: Visio, Project, Power BI Pro, and Teams Premium are expensive per-user licenses.")
    [void]$sb.AppendLine("    Visio/Project use product-specific activation data (not generic Office app usage).")
    [void]$sb.AppendLine("    Teams Premium uses Teams meeting activity. Power BI uses general app/SharePoint activity.")
    [void]$sb.AppendLine("    Verify actual usage before renewal.")
    [void]$sb.AppendLine("  - Teams Phone: a Teams Phone SKU without a Microsoft Calling Plan is flagged for review.")
    [void]$sb.AppendLine("    Most enterprises use Direct Routing (SBC) or Operator Connect instead of Microsoft Calling")
    [void]$sb.AppendLine("    Plans -- these PSTN routes are not detectable via licensing data. Verify with the Teams")
    [void]$sb.AppendLine("    administrator whether a PSTN route is configured before removing the Teams Phone license.")
    [void]$sb.AppendLine("  - Copilot: flagged for adoption monitoring. Active users get an ROI note; inactive")
    [void]$sb.AppendLine("    users are flagged for reallocation. Copilot requires a qualifying base license")
    [void]$sb.AppendLine("    (E3/E5/Business Standard/Premium) -- users without one are flagged as PREREQUISITE MISSING.")
    [void]$sb.AppendLine("    Copilot Studio is tracked separately as an admin/developer tool (not productivity metrics).")
    [void]$sb.AppendLine("  - Power BI Pro + Premium Capacity: when the tenant owns Power BI Premium Capacity,")
    [void]$sb.AppendLine("    report consumers (viewers) can use the Free license. However, creators and publishers")
    [void]$sb.AppendLine("    who build reports, publish to workspaces, or use dataflows STILL require Pro.")
    [void]$sb.AppendLine("    When the Fabric tenant setting 'Service principals can access read-only admin APIs' is")
    [void]$sb.AppendLine("    enabled for the audit app, the Power BI activity log (up to 27 days) classifies authors")
    [void]$sb.AppendLine("    vs viewers; without it the SKU-only review above remains.")
    [void]$sb.AppendLine("    Viewers become Free-eligible only when every viewed workspace is on F64+ or Premium P")
    [void]$sb.AppendLine("    capacity (PPU and trial capacity do not qualify).")
    [void]$sb.AppendLine("  - EXO Plan 2 vs Plan 1: Plan 2 provides 100 GB mailbox + In-Place Hold. If the")
    [void]$sb.AppendLine("    user's mailbox is under 50 GB and usage is not high, Plan 1 (50 GB) may suffice.")
    [void]$sb.AppendLine("  - Frontline (F1/F3): users on E3/E5/Business Premium who only use web and mobile")
    [void]$sb.AppendLine("    apps (no desktop) are candidates for a cheaper frontline license.")
    [void]$sb.AppendLine("  - Mailbox Storage Warning: Plan 1 mailboxes approaching 50 GB (90%+) and Plan 2/E3/E5")
    [void]$sb.AppendLine("    primary mailboxes approaching 100 GB (90%+) risk mail flow stoppage. Auto-expanding")
    [void]$sb.AppendLine("    archive only applies to the archive mailbox, NOT the primary mailbox.")
    [void]$sb.AppendLine("  - OneDrive Storage Warning: Business and E1 plans cap OneDrive at 1 TB. When usage")
    [void]$sb.AppendLine("    exceeds 93%, sync breaks. Standalone OneDrive Plan 2 is End of Sale (June 2026).")
    [void]$sb.AppendLine("    E3/E5 suites provide up to 5 TB (requires minimum 5 licensed users).")
    [void]$sb.AppendLine("  - Unlicensed With Data: users without a license but with existing mailbox or OneDrive")
    [void]$sb.AppendLine("    data. Mailbox data is deleted 30 days after license removal; OneDrive is archived after 93 days (read-only at 60) -- back up or convert to shared mailbox.")
    [void]$sb.AppendLine("  - Disabled Accounts: accounts with sign-in blocked but still holding a license are")
    [void]$sb.AppendLine("    candidates for license removal. If the mailbox is on Litigation Hold,")
    [void]$sb.AppendLine("    deleting the user account while the hold is active converts it to a free")
    [void]$sb.AppendLine("    Inactive Mailbox that retains all content for eDiscovery.")
    [void]$sb.AppendLine("    Disabled accounts with only free SKUs (EUR 0 cost) are flagged for hygiene, not waste.")
    [void]$sb.AppendLine("  - Forwarding Mailbox Waste: mailboxes with auto-forwarding configured (ForwardingAddress")
    [void]$sb.AppendLine("    or ForwardingSmtpAddress) where the user is dormant or has no activity. These mailboxes")
    [void]$sb.AppendLine("    exist only to relay mail and can be replaced by a free Mail Contact, shared mailbox,")
    [void]$sb.AppendLine("    or Exchange transport rule -- eliminating the license cost entirely.")
    [void]$sb.AppendLine("  - Business 300-Seat Limit: Business-family SKUs (Business Basic/Standard/Premium)")
    [void]$sb.AppendLine("    share a contractual 300-seat limit, counted on seats PROVISIONED rather than")
    [void]$sb.AppendLine("    assigned -- suspended and trial seats occupy it too. Purchasing is checked per")
    [void]$sb.AppendLine("    subscription, so a further purchase may still succeed; that is the exposure.")
    [void]$sb.AppendLine("  - Subscription lifecycle data (expiry, status) is fetched from /v1.0/directory/subscriptions.")
    [void]$sb.AppendLine("    SKUs in Warning/Suspended/LockedOut status are flagged in the summary.")
    [void]$sb.AppendLine("  - Cloud Licensing API (beta) provides trial subscription detection, assignment error")
    [void]$sb.AppendLine("    surfacing, and capacity queue (waiting member) tracking. Requires CloudLicensing.Read")
    [void]$sb.AppendLine("    permission (CloudLicensing.Read.All). Gracefully skipped if not consented.")
    [void]$sb.AppendLine("  - Cloud PC (Windows 365) usage data: fetched via beta API (CloudPC.Read.All permission).")
    [void]$sb.AppendLine("    Shows total connected hours over the report's own recent window (the Cloud PC report is")
    [void]$sb.AppendLine("    not scoped by -ReportPeriod), last active time, and device type per Cloud PC.")
    [void]$sb.AppendLine("    Users with CPC/W365 licenses but zero connection time are flagged as DORMANT CLOUD PC.")
    [void]$sb.AppendLine("    Users with very low usage (under 10 recorded hours) are flagged as CLOUD PC REVIEW.")
    [void]$sb.AppendLine("    Gracefully skipped if no CPC/W365 SKUs exist in the tenant or permission is not granted.")
    [void]$sb.AppendLine("  - Plan capabilities matrix (sourced from Microsoft Modern Work Plan Comparison docs)")
    [void]$sb.AppendLine("    drives enhanced right-sizing: frontline assessments now show specific cost savings,")
    [void]$sb.AppendLine("    mailbox/OneDrive compatibility notes, and target license assessments.")
    [void]$sb.AppendLine("  - Business Standard to Basic downgrade: users on Business Standard who only use web/mobile")
    [void]$sb.AppendLine("    apps are flagged as candidates for downgrade to Business Basic with EUR savings.")
    [void]$sb.AppendLine("  - Guest users (UserType=Guest) with paid licenses are flagged for review.")
    [void]$sb.AppendLine("  - SKU friendly names are mapped from M365SkuData.json (if present).")
    [void]$sb.AppendLine("    Unknown SKUs fall back to their raw SkuPartNumber value and are flagged with 'DATA GAP'.")
    [void]$sb.AppendLine("  - SKU pricing is loaded from M365SkuPricing.csv (or -PricingCsvPath), then M365SkuData.json")
    [void]$sb.AppendLine("    overrides on top. Unknown SKUs get EUR 0.00 and 'Pricing Known = False'")
    [void]$sb.AppendLine("    in the SKU inventory. Use -ForceSkuRefresh to abort if external data is missing or stale.")
    [void]$sb.AppendLine("  - If UPNs appear hashed, the tenant privacy setting may not have been updated.")
    [void]$sb.AppendLine("    Re-run without -KeepHashedUPNs (default behavior unhides UPNs automatically).")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("")

    # ── DATA COLLECTION WARNINGS ──
    if ($dataWarnings.Count -gt 0) {
        [void]$sb.AppendLine("DATA COLLECTION WARNINGS ($($dataWarnings.Count) issue(s)):")
        foreach ($dw in $dataWarnings) { [void]$sb.AppendLine("  [WARN] $dw") }
        [void]$sb.AppendLine("  Some columns or assessments may be incomplete due to the above errors.")
        [void]$sb.AppendLine("  Review the warnings and ensure the required Graph API permissions are granted.")
        [void]$sb.AppendLine("")
    }

    # ── MANUAL AUDIT CHECKLIST ──
    if ($manualRules.Count -eq 0) {
        [void]$sb.AppendLine("MANUAL AUDIT CHECKLIST: Not available.")
        if (-not (Test-Path $rulePackPath)) {
            [void]$sb.AppendLine("  LOA_RulePack_M365.json was not found. Place it in the repository's data folder.")
        } else {
            [void]$sb.AppendLine("  LOA_RulePack_M365.json was loaded but contained no manual check items.")
        }
        [void]$sb.AppendLine("")
    }
    if ($manualRules.Count -gt 0) {
        [void]$sb.AppendLine("MANUAL AUDIT CHECKLIST ($($manualRules.Count) items):")
        [void]$sb.AppendLine("  The following checks require portal access and cannot be fully automated.")
        foreach ($rule in $manualRules) {
            [void]$sb.AppendLine("")
            [void]$sb.AppendLine("  [$($rule.id)] $($rule.title)")
            [void]$sb.AppendLine("    Category: $($rule.category) | Confidence: $($rule.confidence.base)")
            if ($rule.manualCheck -and $rule.manualCheck.Count -gt 0) {
                foreach ($step in $rule.manualCheck) {
                    [void]$sb.AppendLine("    -> $step")
                }
            }
            if ($rule.references -and $rule.references.Count -gt 0) {
                foreach ($refId in $rule.references) {
                    if ($rulePackDocs.ContainsKey($refId)) {
                        $doc = $rulePackDocs[$refId]
                        [void]$sb.AppendLine("    Doc: $($doc.title) -- $($doc.url)")
                    }
                }
            }
        }
    }

    # ── Write file ──
    $summaryFile = Join-Path $OutputFolder "M365_OptimizationSummary_$Timestamp.txt"
    $sb.ToString() | Out-File -FilePath $summaryFile -Encoding utf8NoBOM
    Write-Log "M365_OptimizationSummary written: $summaryFile"
    Write-Host "  M365_OptimizationSummary: $summaryFile" -ForegroundColor Green
    return $summaryFile
}

function Export-DeltaReport {
    <#
    .SYNOPSIS
        Generates a delta comparison CSV between prior and current audit runs.
    .DESCRIPTION
        Compares user-level license assignments, costs, assessments, dormancy,
        and workload intensity between two LicenseOptimization CSV files.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$PriorReportPath,
        [Parameter(Mandatory)][PSCustomObject[]]$CurrentRows,
        [Parameter(Mandatory)][string]$OutputFolder,
        [Parameter()][string]$Timestamp = (Get-Date -Format 'yyyyMMdd_HHmmss')
    )

    # KEEP IN SYNC with ConvertTo-RemDecimal (modules/RemediationEngine.psm1) / Parse-Decimal
    # (M365-Heatmap.ps1): locale-robust money-cell parser. A bare [decimal] cast on a prior-run
    # CSV cell silently mis-parses under a European host culture -- [decimal]"1234,56" reads as
    # 123456 (100x inflated), not 1234.56, with no exception thrown. Ported inline (not called
    # cross-module) because SummaryEngine.Tests.ps1 imports this module in isolation from
    # ExcelWriter.psm1/RemediationEngine.psm1.
    $deltaParseDecimal = {
        param([string]$s)
        $s = ("$s" -replace "[$([char]0x20AC) ]", '').Trim()
        if (-not $s) { return [decimal]0 }
        $v = [decimal]0
        if ($s -match '^-?[\d.]+,\d{1,2}$') {
            $s2 = $s -replace '\.', '' -replace ',', '.'
            if ([decimal]::TryParse($s2, [System.Globalization.NumberStyles]::Any,
                [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $v }
        }
        $s = $s -replace ',', ''
        if ([decimal]::TryParse($s, [System.Globalization.NumberStyles]::Any,
            [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $v }
        return [decimal]0
    }

    if (-not (Test-Path $PriorReportPath)) {
        Write-Log "Prior report not found: $PriorReportPath" -Level WARN
        return $null
    }

    $priorRows = @(Import-Csv -Path $PriorReportPath)

    # Normalize-on-import (2026-07-18): a prior CSV saved before the Recommendation->Assessment
    # column rename still has the legacy header. Alias it once here so the rest of the function
    # only ever sees the new name -- without this, the $getSafe lookup silently reads "" for
    # every pre-rename row and 'Assessment Changed' would report universal drift.
    if ($priorRows.Count -gt 0 -and
        $priorRows[0].PSObject.Properties['Recommendation Category'] -and
        -not $priorRows[0].PSObject.Properties['Assessment Category']) {
        foreach ($pr in $priorRows) {
            Add-Member -InputObject $pr -MemberType NoteProperty -Name 'Assessment Category' `
                -Value $pr.'Recommendation Category'
        }
        Write-Log "Prior report uses pre-rename column headers -- normalized on import" -Level INFO
    }

    Write-Host "  Prior report: $($priorRows.Count) users loaded from $PriorReportPath" -ForegroundColor Green

    # Build lookups by UPN
    $priorByUpn = @{}
    foreach ($pr in $priorRows) {
        $prUpn = $pr.'User Principal Name'
        if ($prUpn) { $priorByUpn[$prUpn] = $pr }
    }
    $currentByUpn = @{}
    foreach ($cr in $CurrentRows) {
        $crUpn = $cr.'User Principal Name'
        if ($crUpn) { $currentByUpn[$crUpn] = $cr }
    }

    # Union all UPNs
    $allDeltaUpns = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($k in $priorByUpn.Keys)   { [void]$allDeltaUpns.Add($k) }
    foreach ($k in $currentByUpn.Keys) { [void]$allDeltaUpns.Add($k) }

    # Safe column access helper
    $getSafe = {
        param([PSCustomObject]$Row, [string]$Col)
        if ($null -eq $Row) { return "" }
        if ($Col -in $Row.PSObject.Properties.Name) { return $Row.$Col } else { return "" }
    }

    $wasteCategories = @("Disabled Account","Dormant","No Activity","Never Signed In",
                          "Shelfware","Shared Mailbox","Overlapping License","Duplicate Coverage")

    $deltaRows = [System.Collections.Generic.List[PSCustomObject]]::new()

    foreach ($dupn in $allDeltaUpns) {
        $prior   = if ($priorByUpn.ContainsKey($dupn))   { $priorByUpn[$dupn] }   else { $null }
        $current = if ($currentByUpn.ContainsKey($dupn)) { $currentByUpn[$dupn] } else { $null }

        $changeType = if     (-not $prior)  { "New" }
                      elseif (-not $current) { "Removed" }
                      else                   { "Existing" }

        $priorLic   = & $getSafe $prior   'Assigned Licenses'
        $currentLic = & $getSafe $current 'Assigned Licenses'
        $licChanged = ($priorLic -ne $currentLic)

        $priorCostStr   = & $getSafe $prior   'Annual License Cost (EUR)'
        $currentCostStr = & $getSafe $current 'Annual License Cost (EUR)'
        $priorCost   = if ($priorCostStr)   { & $deltaParseDecimal $priorCostStr }   else { [decimal]0 }
        $currentCost = if ($currentCostStr) { & $deltaParseDecimal $currentCostStr } else { [decimal]0 }
        $costDelta   = [math]::Round($currentCost - $priorCost, 2)

        $priorRecCat   = & $getSafe $prior   'Assessment Category'
        $currentRecCat = & $getSafe $current 'Assessment Category'
        $recChanged    = ($priorRecCat -ne $currentRecCat)

        $priorDormant   = & $getSafe $prior   'Dormant Account'
        $currentDormant = & $getSafe $current 'Dormant Account'
        $becameDormant  = ($priorDormant -ne 'True' -and $currentDormant -eq 'True')
        $becameActive   = ($priorDormant -eq 'True' -and $currentDormant -ne 'True' -and $changeType -ne "Removed")

        $deltaRows.Add([PSCustomObject]@{
            'User Principal Name'            = $dupn
            'Display Name'                   = if ($current) { & $getSafe $current 'Display Name' } else { & $getSafe $prior 'Display Name' }
            'Change Type'                    = $changeType
            'Prior Licenses'                 = $priorLic
            'Current Licenses'               = $currentLic
            'License Changed'                = $licChanged
            'Prior Annual Cost (EUR)'        = $priorCost
            'Current Annual Cost (EUR)'      = $currentCost
            'Cost Delta (EUR)'               = $costDelta
            'Prior Assessment Category'      = $priorRecCat
            'Current Assessment Category'    = $currentRecCat
            'Assessment Changed'             = $recChanged
            'Prior Dormant'                  = $priorDormant
            'Current Dormant'                = $currentDormant
            'Became Dormant'                 = $becameDormant
            'Became Active'                  = $becameActive
            'Prior Exchange Intensity'       = & $getSafe $prior   'Exchange Intensity'
            'Current Exchange Intensity'     = & $getSafe $current 'Exchange Intensity'
            'Prior Teams Intensity'          = & $getSafe $prior   'Teams Intensity'
            'Current Teams Intensity'        = & $getSafe $current 'Teams Intensity'
            'Prior OneDrive Intensity'       = & $getSafe $prior   'OneDrive Intensity'
            'Current OneDrive Intensity'     = & $getSafe $current 'OneDrive Intensity'
            'Prior SharePoint Intensity'     = & $getSafe $prior   'SharePoint Intensity'
            'Current SharePoint Intensity'   = & $getSafe $current 'SharePoint Intensity'
            'Prior Account Enabled'          = & $getSafe $prior   'Account Enabled'
            'Current Account Enabled'        = & $getSafe $current 'Account Enabled'
        })
    }

    $deltaFile = Join-Path $OutputFolder "M365_LicenseDelta_$Timestamp.csv"
    # DR-019a: 'Display Name' (and other string columns) carry Entra-sourced, untrusted
    # free text from both the prior CSV and the caller's CurrentRows -- sanitize the same
    # way SkuInventory/LicenseGroups/ServicePlanDetail already do (ConvertTo-CsvSafeRows).
    (ConvertTo-CsvSafeRows -Rows $deltaRows) | Export-Csv -Path $deltaFile -NoTypeInformation -Encoding utf8BOM
    Write-Log "M365_LicenseDelta CSV written: $($deltaRows.Count) rows -> $deltaFile"
    Write-Host "  M365_LicenseDelta: $($deltaRows.Count) comparison rows -> $deltaFile" -ForegroundColor Green
    return $deltaFile
}

Export-ModuleMember -Function Build-ExecutiveSummary, Export-ExecutiveSummaryCsv, Export-OptimizationSummaryText, Export-DeltaReport
