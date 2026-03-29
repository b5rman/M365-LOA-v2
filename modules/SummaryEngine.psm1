# SummaryEngine.psm1 — Executive summary generation for M365-LOA v0.8
# Produces M365_ExecutiveSummary CSV from accumulated per-user results.

using module .\Classes.psm1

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
        [Parameter()][int]$InactiveSignInDays = 30
    )

    $execRows = [System.Collections.Generic.List[PSCustomObject]]::new()

    # ── Helper to add a row ──
    $addRow = { param($tier, $category, $users, $amount, $pct)
        $execRows.Add([PSCustomObject]@{
            Tier = $tier; Category = $category; Users = $users
            'Annual Amount (EUR)' = $amount; 'Pct of Spend' = $pct
        })
    }

    # ── Compute totals from user rows ──
    $totalUsers = $UserRows.Count
    $licensedRows = @($UserRows | Where-Object { $_.'Assigned Licenses' -ne '[UNLICENSED]' -and $_.'Assigned Licenses' -ne '[NOT IN DIRECTORY]' })
    $totalAnnualSpend = ($licensedRows | Measure-Object -Property 'Annual License Cost (EUR)' -Sum).Sum
    if (-not $totalAnnualSpend) { $totalAnnualSpend = 0 }
    $totalAnnualSpend = [math]::Round($totalAnnualSpend, 2)

    $totalSavings = ($UserRows | Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum
    if (-not $totalSavings) { $totalSavings = 0 }

    # ── Category-based counters (group by Recommendation Category) ──
    $catGroups = $UserRows | Where-Object { $_.'Recommendation Category' -and $_.'Recommendation Category' -ne 'No Findings' -and $_.'Recommendation Category' -ne 'Unlicensed' } |
        Group-Object 'Recommendation Category'
    $catLookup = @{}
    foreach ($g in $catGroups) {
        $catLookup[$g.Name] = @{
            Count = $g.Count
            Savings = [math]::Round(($g.Group | Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum, 2)
        }
    }
    $catCount = { param($name) if ($catLookup.ContainsKey($name)) { $catLookup[$name].Count } else { 0 } }
    $catSavings = { param($name) if ($catLookup.ContainsKey($name)) { $catLookup[$name].Savings } else { 0 } }

    # ── Unassigned license pool ──
    $unassignedPool = [System.Collections.Generic.List[PSCustomObject]]::new()
    $unassignedPoolTotal = [decimal]0
    if ($SubscribedSkus) {
        foreach ($sku in $SubscribedSkus) {
            $total = $sku.PrepaidUnits.Enabled + $sku.PrepaidUnits.Warning
            $consumed = $sku.ConsumedUnits
            $unassigned = $total - $consumed
            if ($unassigned -le 0) { continue }
            if ($sku.CapabilityStatus -ne 'Enabled') { continue }
            if ($sku.AppliesTo -eq 'Company') { continue }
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

    $totalMoneyOnTable = [math]::Round($totalSavings + $unassignedPoolTotal, 2)
    # Total spend includes unassigned pool waste (matches monolith: totalMonthlySpend*12 + unassigned)
    $totalAnnualSpendWithPool = [math]::Round($totalAnnualSpend + $unassignedPoolTotal, 2)
    $wastePercentage = if ($totalAnnualSpendWithPool -gt 0) { [math]::Round($totalMoneyOnTable / $totalAnnualSpendWithPool * 100, 1) } else { 0 }

    # ── Overview ──
    if ($TenantDisplayName) { & $addRow "Overview" "Tenant" $TenantDisplayName "" "" }
    & $addRow "Overview" "Total Annual M365 Spend" $totalUsers $totalAnnualSpendWithPool "100.0%"
    & $addRow "Overview" "Estimated Optimization Potential" "" $totalMoneyOnTable "$wastePercentage%"

    # ── Tier 1 ──
    & $addRow "Tier 1" "Dormant Accounts (no sign-in >$InactiveSignInDays days)" (& $catCount "Dormant") (& $catSavings "Dormant") ""
    & $addRow "Tier 1" "Disabled Accounts (sign-in blocked)" (& $catCount "Disabled Account") (& $catSavings "Disabled Account") ""
    & $addRow "Tier 1" "Zero M365 Usage (no app activity in period)" (& $catCount "No Activity") (& $catSavings "No Activity") ""
    & $addRow "Tier 1" "Unused Premium Add-Ons (Visio/Project/PBI Pro)" (& $catCount "Inactive Add-On") (& $catSavings "Inactive Add-On") ""
    & $addRow "Tier 1" "Copilot Reclaim (zero usage & zero readiness)" (& $catCount "Copilot Reclaim") (& $catSavings "Copilot Reclaim") ""
    & $addRow "Tier 1" "Copilot At Risk (zero usage, active in M365)" (& $catCount "Copilot Watchlist") (& $catSavings "Copilot Watchlist") ""
    & $addRow "Tier 1" "Shared Mailbox (no license needed under 50 GB)" (& $catCount "Shared Mailbox") (& $catSavings "Shared Mailbox") ""
    & $addRow "Tier 1" "Never Signed In (no Entra sign-in record)" (& $catCount "Never Signed In") (& $catSavings "Never Signed In") ""
    & $addRow "Tier 1" "Guest Users with Paid Licenses" (& $catCount "Guest Account Review") (& $catSavings "Guest Account Review") ""
    & $addRow "Tier 1" "Non-Human Premium (shared/room on premium suite)" (& $catCount "Non-Human Account Review") (& $catSavings "Non-Human Account Review") ""
    & $addRow "Tier 1" "Duplicate Licenses (standalone included in suite)" ((& $catCount "Duplicate Coverage") + (& $catCount "Duplicate Assignment")) ((& $catSavings "Duplicate Coverage") + (& $catSavings "Duplicate Assignment")) ""
    & $addRow "Tier 1" "Exchange Shelfware (standalone EXO, zero email)" (& $catCount "Exchange Shelfware") (& $catSavings "Exchange Shelfware") ""

    $tier1Savings = ($UserRows | Where-Object { $_.'Recommendation Category' -in @('Dormant','Disabled Account','No Activity','Inactive Add-On','Copilot Reclaim','Shared Mailbox','Duplicate Coverage','Duplicate Assignment','Never Signed In','Inactive Hold','Exchange Shelfware') } |
        Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum
    if (-not $tier1Savings) { $tier1Savings = 0 }
    $tier1Pct = if ($totalAnnualSpendWithPool -gt 0) { [math]::Round($tier1Savings / $totalAnnualSpendWithPool * 100, 1) } else { 0 }
    & $addRow "Tier 1" "TIER 1 SUBTOTAL" "" ([math]::Round($tier1Savings, 2)) "$tier1Pct%"

    # Unassigned licenses
    foreach ($uLic in ($SubscribedSkus | Sort-Object SkuPartNumber)) {
        $total = $uLic.PrepaidUnits.Enabled + $uLic.PrepaidUnits.Warning
        $unassigned = $total - $uLic.ConsumedUnits
        if ($unassigned -gt 0) {
            $friendly = Resolve-SkuFriendlyName $uLic.SkuPartNumber
            & $addRow "Tier 1" "Unassigned Licenses: $friendly ($unassigned/$total)" $unassigned "" ""
        }
    }

    # ── Tier 2 ──
    & $addRow "Tier 2" "E3/E5 to Frontline F1/F3 (web/mobile only users)" (& $catCount "Frontline Right-Sizing") (& $catSavings "Frontline Right-Sizing") ""
    & $addRow "Tier 2" "Business Standard to Basic (no desktop apps used)" (& $catCount "Business Downgrade") (& $catSavings "Business Downgrade") ""
    & $addRow "Tier 2" "Exchange Plan 2 to Plan 1 (mailbox under 50 GB)" (& $catCount "EXO Right-Sizing") (& $catSavings "EXO Right-Sizing") ""
    & $addRow "Tier 2" "E3 + Add-Ons to E5 Upgrade (cheaper as E5)" (& $catCount "Suite Inversion") (& $catSavings "Suite Inversion") ""
    & $addRow "Tier 2" "O365+EMS+Windows to M365 Bundle (cheaper combined)" (& $catCount "Bundle Consolidation") (& $catSavings "Bundle Consolidation") ""
    & $addRow "Tier 2" "O365 E1 to Business Basic (same features, lower cost)" (& $catCount "License Arbitrage") (& $catSavings "License Arbitrage") ""
    & $addRow "Tier 2" "Inactive Audio Conferencing (0 calls/meetings)" (& $catCount "Inactive Audio Conferencing") (& $catSavings "Inactive Audio Conferencing") ""
    & $addRow "Tier 2" "Web-Only Mailbox (EXO Plan 1, <2 GB)" (& $catCount "Exchange Kiosk") (& $catSavings "Exchange Kiosk") ""
    & $addRow "Tier 2" "E3 to E1 (web/mobile only, mailbox <50 GB)" (& $catCount "E3 to E1 Review") (& $catSavings "E3 to E1 Review") ""
    & $addRow "Tier 2" "F3 to F1 (empty mailbox & OneDrive)" (& $catCount "F3 to F1 Review") (& $catSavings "F3 to F1 Review") ""
    & $addRow "Tier 2" "Apps Enterprise to Apps Business (under 300-seat cap)" (& $catCount "License Arbitrage") 0 ""
    & $addRow "Tier 2" "Standalone Desktop Apps (web/mobile only)" (& $catCount "Standalone Apps Review") "" ""
    & $addRow "Tier 2" "Bundle Consolidation (a la carte → suite)" (& $catCount "Bundle Opportunity") (& $catSavings "Bundle Opportunity") ""
    & $addRow "Tier 2" "Business Premium Inversion (Standard + add-ons)" (& $catCount "Frankenstein Suite") (& $catSavings "Frankenstein Suite") ""
    & $addRow "Tier 2" "Windows License Waste (no Windows activation)" (& $catCount "Windows License Waste") "" ""
    & $addRow "Tier 2" "E5 Voice Review (0 PSTN calls)" (& $catCount "Inactive Audio Conferencing") "" ""

    $tier2Savings = ($UserRows | Where-Object {
        $_.'Estimated Annual Savings (EUR)' -gt 0 -and
        $_.'Recommendation Category' -notin @('Dormant','Disabled Account','No Activity','Inactive Add-On','Copilot Reclaim','Copilot Watchlist','Shared Mailbox','Duplicate Coverage','Duplicate Assignment','Never Signed In','Inactive Hold','Exchange Shelfware','No Findings','Unlicensed','Copilot Active')
    } | Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum
    if (-not $tier2Savings) { $tier2Savings = 0 }
    $tier2Pct = if ($totalAnnualSpendWithPool -gt 0) { [math]::Round($tier2Savings / $totalAnnualSpendWithPool * 100, 1) } else { 0 }
    & $addRow "Tier 2" "TIER 2 SUBTOTAL" "" ([math]::Round($tier2Savings, 2)) "$tier2Pct%"

    # ── Pool Waste ──
    foreach ($p in $unassignedPool) {
        $poolPct = if ($totalAnnualSpendWithPool -gt 0) { "$([math]::Round($p.AnnualWaste / $totalAnnualSpendWithPool * 100, 1))%" } else { "" }
        & $addRow "Pool" "$($p.FriendlyName) ($($p.Unassigned)/$($p.Total) unassigned)" $p.Unassigned $p.AnnualWaste $poolPct
    }
    if ($unassignedPool.Count -gt 0) {
        & $addRow "Pool" "POOL WASTE TOTAL" "" ([math]::Round($unassignedPoolTotal, 2)) ""
    }

    # ── Tenant-Level ──
    & $addRow "Tenant" "Overlapping Assignments (same SKU via direct + group)" (& $catCount "Duplicate Assignment") "" ""
    & $addRow "Tenant" "Intune Entitlement Unused (0 enrolled devices)" (& $catCount "Intune Shelfware") "" ""
    & $addRow "Tenant" "Inactive Teams Entitlement (Without Teams SKU)" (& $catCount "Inactive Teams Entitlement") (& $catSavings "Inactive Teams Entitlement") ""

    # ── Teams Rooms Basic vs Pro optimization ──
    $teamsRoomsProSkus   = @('Microsoft_Teams_Rooms_Pro','MEETING_ROOM','MTR_PREM')
    $teamsRoomsBasicSkus = @('Microsoft_Teams_Rooms_Basic')
    $teamsRoomsProConsumed = 0; $teamsRoomsBasicConsumed = 0; [decimal]$teamsRoomsProMonthly = 0
    foreach ($sku in $SubscribedSkus) {
        if ($sku.SkuPartNumber -in $teamsRoomsProSkus -and $sku.CapabilityStatus -eq 'Enabled') {
            $teamsRoomsProConsumed += $sku.ConsumedUnits
            $teamsRoomsProMonthly += (Get-SkuMonthlyPrice $sku.SkuPartNumber) * $sku.ConsumedUnits
        }
        if ($sku.SkuPartNumber -in $teamsRoomsBasicSkus -and $sku.CapabilityStatus -eq 'Enabled') {
            $teamsRoomsBasicConsumed += $sku.ConsumedUnits
        }
    }
    $eligibleDowngrades = [math]::Max(0, [math]::Min($teamsRoomsProConsumed, 25 - $teamsRoomsBasicConsumed))
    if ($eligibleDowngrades -gt 0) {
        $proPerUnit = if ($teamsRoomsProConsumed -gt 0) { $teamsRoomsProMonthly / $teamsRoomsProConsumed } else { 0 }
        $teamsRoomsAnnualSavings = [math]::Round($proPerUnit * $eligibleDowngrades * 12, 2)
        & $addRow "Tenant" "Teams Rooms: $eligibleDowngrades of $teamsRoomsProConsumed Pro can use free Basic ($teamsRoomsBasicConsumed/25 Basic slots used)" $eligibleDowngrades $teamsRoomsAnnualSavings ""
    }

    # ── Business 300-seat cap warning ──
    $businessFamilySkus = @("O365_BUSINESS","O365_BUSINESS_ESSENTIALS","O365_BUSINESS_PREMIUM",
        "SMB_BUSINESS","SMB_BUSINESS_ESSENTIALS","SMB_BUSINESS_PREMIUM","SPB",
        "M365_BUSINESS_BASIC","M365_BUSINESS_STANDARD")
    $bizFamilyConsumed = 0; $bizFamilyDetails = [System.Collections.Generic.List[string]]::new()
    foreach ($sku in $SubscribedSkus) {
        if ($sku.SkuPartNumber -in $businessFamilySkus -and $sku.ConsumedUnits -gt 0) {
            $bizFamilyConsumed += $sku.ConsumedUnits
            $bizFamilyDetails.Add("$(Resolve-SkuFriendlyName $sku.SkuPartNumber): $($sku.ConsumedUnits)")
        }
    }
    if ($bizFamilyConsumed -ge 255) {
        $familyPct = [math]::Round(($bizFamilyConsumed / 300) * 100)
        $bizDetailStr = $bizFamilyDetails -join '; '
        & $addRow "Tenant" "BUSINESS 300-SEAT WARNING: $bizFamilyConsumed/300 used (${familyPct}%) - $bizDetailStr. Plan migration to Enterprise before hitting the cap." $bizFamilyConsumed "" ""
    }

    # ── Product-Specific ──
    & $addRow "Product" "Teams Phone Without Calling Plan (verify PSTN route)" (& $catCount "Teams Phone Review") "" ""
    & $addRow "Product" "Entra P2 to P1 (no admin roles, no PIM, no risk CA)" (& $catCount "Entra P2 Downgrade") "" ""
    & $addRow "Product" "Premium Add-On Unused (no activity detected)" (& $catCount "Premium Add-On Review") "" ""
    & $addRow "Product" "Defender Add-On Overlap (redundant with suite)" (& $catCount "Defender Overlap") "" ""
    & $addRow "Product" "Power BI Pro Overlap (included in E5)" (& $catCount "Power BI Pro Overlap") "" ""
    & $addRow "Product" "Stale App Activation (activated, zero usage)" (& $catCount "Stale App Activation") "" ""
    & $addRow "Product" "Business Premium Security Unused" (& $catCount "Business Premium Review") "" ""

    & $addRow "Product" "Visio Seeded Overlap (Plan 1 alongside suite)" (& $catCount "Visio Overlap") "" ""
    & $addRow "Product" "Archive Add-On Waste (redundant or unprovisioned)" (& $catCount "Archive Waste") "" ""
    & $addRow "Product" "OneDrive Kiosk Risk (F1/F3 near 2 GB ceiling)" (& $catCount "OneDrive Kiosk Risk") "" ""
    & $addRow "Product" "SharePoint Underutilization (E3/E5 zero SP)" (& $catCount "SharePoint Underutilization") "" ""
    & $addRow "Product" "External Sharing Review (DLP gap)" (& $catCount "External Sharing Review") "" ""

    # ── Copilot ──
    $cpTotal = (& $catCount "Copilot Active") + (& $catCount "Copilot Watchlist") + (& $catCount "Copilot Reclaim")
    & $addRow "Copilot" "Total Copilot Holders" $cpTotal "" ""
    & $addRow "Copilot" "Active Users (Copilot usage detected)" (& $catCount "Copilot Active") "" ""
    & $addRow "Copilot" "Watchlist (zero Copilot, active M365)" (& $catCount "Copilot Watchlist") (& $catSavings "Copilot Watchlist") ""
    & $addRow "Copilot" "Reclaim (zero Copilot, zero M365)" (& $catCount "Copilot Reclaim") (& $catSavings "Copilot Reclaim") ""

    # ── Cloud PC ──
    & $addRow "Cloud PC" "Dormant Cloud PC (0 hours in 90 days)" (& $catCount "Dormant Cloud PC") "" ""
    & $addRow "Cloud PC" "Cloud PC Review (< 10 hours in 90 days)" (& $catCount "Cloud PC Review") "" ""

    # ── Risk ──
    & $addRow "Risk" "Dormant Admin Accounts" (& $catCount "Dormant Admin Review") "" ""
    & $addRow "Risk" "Automation Accounts" (& $catCount "Automation Account") "" ""
    & $addRow "Risk" "Legacy Service Accounts" (& $catCount "Legacy Service Account") "" ""
    & $addRow "Risk" "Forwarding-Only Mailbox (replace with Mail Contact)" (& $catCount "Forwarding Mailbox Review") "" ""
    & $addRow "Risk" "Mailbox Storage Warning" (& $catCount "Mailbox Storage Warning") "" ""
    & $addRow "Risk" "OneDrive Storage Warning" (& $catCount "OneDrive Storage Warning") "" ""

    & $addRow "Risk" "Never Signed In (provisioned, no sign-in)" (& $catCount "Never Signed In") "" ""
    & $addRow "Risk" "Viral/Exploratory SKU Alongside Paid Suite" (& $catCount "Viral Cleanup") "" ""
    & $addRow "Risk" "Room/Equipment on Premium Suite" (& $catCount "Room/Equipment") "" ""
    & $addRow "Risk" "Unlicensed Data Risk (orphaned mailbox/OneDrive)" (& $catCount "Unlicensed Data Risk") "" ""

    # ── Admin/Compliance ──
    & $addRow "Admin" "Licensing Compliance Gap (Total)" (& $catCount "Licensing Compliance Gap") "" ""
    & $addRow "Admin" "License Assignment Errors" (& $catCount "License Error") "" ""
    & $addRow "Admin" "Admin Review (productivity SKU on admin-only)" (& $catCount "Admin Review") "" ""

    # ── Security Posture ──
    $secNone = @($UserRows | Where-Object { $_.'Security Coverage' -eq 'None' -and $_.'Assigned Licenses' -ne '[UNLICENSED]' }).Count
    $secBasic = @($UserRows | Where-Object { $_.'Security Coverage' -eq 'Basic' }).Count
    $secAdv = @($UserRows | Where-Object { $_.'Security Coverage' -eq 'Advanced' }).Count
    $secE5 = @($UserRows | Where-Object { $_.'Security Coverage' -eq 'E5-equivalent' }).Count
    & $addRow "Posture" "Security: None" $secNone "" ""
    & $addRow "Posture" "Security: Basic" $secBasic "" ""
    & $addRow "Posture" "Security: Advanced" $secAdv "" ""
    & $addRow "Posture" "Security: E5-equivalent" $secE5 "" ""

    $compNone = @($UserRows | Where-Object { $_.'Compliance Coverage' -eq 'None' -and $_.'Assigned Licenses' -ne '[UNLICENSED]' }).Count
    $compBasic = @($UserRows | Where-Object { $_.'Compliance Coverage' -eq 'Basic' }).Count
    $compAdv = @($UserRows | Where-Object { $_.'Compliance Coverage' -eq 'Advanced' }).Count
    $compE5 = @($UserRows | Where-Object { $_.'Compliance Coverage' -eq 'E5-equivalent' }).Count
    & $addRow "Posture" "Compliance: None" $compNone "" ""
    & $addRow "Posture" "Compliance: Basic" $compBasic "" ""
    & $addRow "Posture" "Compliance: Advanced" $compAdv "" ""
    & $addRow "Posture" "Compliance: E5-equivalent" $compE5 "" ""

    # ── Subscription Alerts ──
    if ($SkuInventoryData.LkpSubscription) {
        foreach ($partNum in $SkuInventoryData.LkpSubscription.Keys) {
            $sub = $SkuInventoryData.LkpSubscription[$partNum]
            $daysLeft = if ($sub.NextLifecycle) { try { [int]((Get-Date $sub.NextLifecycle) - (Get-Date)).TotalDays } catch { 999 } } else { 999 }
            if ($daysLeft -le 90 -or $sub.Status -ne 'Enabled') {
                $friendly = Resolve-SkuFriendlyName $partNum
                $skuObj = $SubscribedSkus | Where-Object { $_.SkuPartNumber -eq $partNum } | Select-Object -First 1
                $seats = if ($skuObj) { "$($skuObj.ConsumedUnits)/$($skuObj.PrepaidUnits.Enabled + $skuObj.PrepaidUnits.Warning)" } else { "" }
                & $addRow "Sub" $friendly $seats $sub.Status "${daysLeft}d"
            }
        }
    }

    # ── Disclaimer ──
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
    $SummaryRows | Export-Csv -Path $csvPath -NoTypeInformation -Encoding UTF8
    Write-Log "M365_ExecutiveSummary CSV written: $($SummaryRows.Count) rows -> $csvPath"
    Write-Host "  M365_ExecutiveSummary: $($SummaryRows.Count) rows -> $csvPath" -ForegroundColor Green
    return $csvPath
}

Export-ModuleMember -Function Build-ExecutiveSummary, Export-ExecutiveSummaryCsv
