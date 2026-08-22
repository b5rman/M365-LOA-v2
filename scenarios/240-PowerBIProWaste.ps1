# 240-PowerBIProWaste.ps1 - Standalone Power BI Pro redundant with E5
# Matrix: M365 E5 includes Power BI Pro
@{
    Tag = 'PBI_PRO_WASTE'; Category = 'Power BI Pro Overlap'; Tier = 2; Confidence = 'High'; Priority = 240
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer when 010 has claimed this account for license REMOVAL (DISABLED_ACCOUNT /
        # DISABLED_ACCOUNT_REVIEW / DISABLED_SHARED_MAILBOX / INACTIVE_HOLD) -- a redundant
        # add-on rec would contradict it and double-claim savings. NOT suppressed for
        # SHARED_MAILBOX_HOLD: a disabled shared mailbox kept licensed for a hold still
        # benefits from removing a redundant add-on (the base license stays).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Defer to 050-NoActivity (Priority 50): a user already flagged for FULL license
        # removal (zero workload activity) must not also get a partial Pro-removal rec.
        if ($priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC')) { return $null }
        # A full-cost Tier-1 removal (030/040) already claims the whole AnnualCost, Pro's
        # euros included (review 2026-07 S5) -- see Test-FullCostRemovalClaimed's docstring.
        if (Test-FullCostRemovalClaimed $priorResults) { return $null }
        if ($ctx.SkuList.Count -lt 2) { return $null }

        # E5 suites that include Power BI Pro (canonical list -- verified against
        # M365SkuData.json planCapabilityAliases; covers EEA/no-Teams/no-PSTN variants)
        $pbiProSuites = $tenant.SkuData.PbiProBearingSuites
        $hasE5 = @($ctx.SkuList | Where-Object { $_ -in $pbiProSuites }).Count -gt 0
        if (-not $hasE5) { return $null }

        # Standalone Power BI Pro
        $hasPbiPro = @($ctx.SkuList | Where-Object { $_ -eq 'POWER_BI_PRO' }).Count -gt 0
        if (-not $hasPbiPro) { return $null }

        # Single-claimant rule for the standalone Pro's savings: defer when an earlier
        # scenario already claimed it -- 070 DUPLICATE/DUPLICATE_REVIEW (FlaggedSkus
        # metadata names POWER_BI_PRO when SuiteIncludes covers it), 095 INACTIVE_ADDON
        # (FlaggedSkus names it when the generic shelfware branch claimed it as
        # zero-activity), or 175 PBI_OVERLAP (its Path 3 claims the Pro cost and now
        # names POWER_BI_PRO in FlaggedSkus; Path 2 cannot have fired here because it
        # requires the user NOT to hold standalone Pro). The non-human claims defer
        # too: 026 NON_HUMAN_ADDON names the Pro when it reclaims it on a shared/room
        # account, and 025 NON_HUMAN_PREMIUM's whole-account downgrade (BF-134) stamps
        # every priced held SKU -- Pro included -- so its booked claim stands down this
        # reclaim as well. Without this, the same Pro license was counted up to three
        # times in per-user savings. The PBI_OVERLAP check was tag-level before 175
        # carried FlaggedSkus -- now SKU-precise like the rest, so a hypothetical
        # future PBI_OVERLAP claiming a different SKU cannot over-suppress this
        # scenario.
        if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW', 'INACTIVE_ADDON', 'PBI_OVERLAP', 'NON_HUMAN_ADDON', 'NON_HUMAN_PREMIUM') -Sku 'POWER_BI_PRO') { return $null }

        $pbiPrice = Get-SkuMonthlyPrice 'POWER_BI_PRO'
        $pbiAnnual = [math]::Round($pbiPrice * 12, 2)

        $rec = [Recommendation]::new()
        $rec.Text = "Standalone Power BI Pro ($([char]0x20AC)$($pbiPrice.ToString('N2'))/mo) assigned alongside an E5 suite that already includes Power BI Pro. The standalone license appears redundant -- removing it may be worth considering. Potential annual savings: $([char]0x20AC)$($pbiAnnual.ToString('N2'))"
        $rec.Savings = $pbiAnnual; $rec.Confidence = 'High'; $rec.Tier = 2
        return $rec
    }
}
