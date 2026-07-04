# 085-SuiteInversion.ps1 - E3 + add-ons -> E5 upgrade opportunity
# Source: M365-LOA.ps1 lines 4662-4687
@{
    Tag = 'SUITE_INVERSION'; Category = 'Suite Inversion'; Tier = 2; Confidence = 'High'; Priority = 85
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer when 010 has claimed this account for license REMOVAL (DISABLED_ACCOUNT /
        # DISABLED_ACCOUNT_REVIEW / DISABLED_SHARED_MAILBOX / INACTIVE_HOLD) -- a right-
        # sizing rec on top would contradict it and double-claim savings. NOT suppressed
        # for SHARED_MAILBOX_HOLD: a disabled shared mailbox kept licensed for a hold
        # still benefits from add-on reclaims (the base license stays). Replaces the old
        # blanket -not IsAccountEnabled, which over-suppressed the hold case.
        if (Test-DisabledForRemoval $priorResults) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }
        # Suppress if already flagged for removal by Tier 1
        if ($priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN')) { return $null }
        # E3Suites (tenant.SkuData) includes EDU SKUs (M365EDU_A3_FACULTY/M365EDU_A3_STUDENT).
        # This scenario's comparison target is hardcoded to the commercial SPE_E5 SKU -- for
        # an EDU tenant the real consolidation path is A3 -> A5, not commercial M365 E5, and
        # EDU SKUs are typically absent from M365SkuPricing.csv entirely (Get-SkuMonthlyPrice
        # would return 0 for the A3 side, producing a spurious/meaningless delta). Exclude EDU
        # SKUs from the E3-suite match here rather than building a full A3->A5 path.
        $e3Suites = @($tenant.SkuData.E3Suites | Where-Object { $_ -notlike 'M365EDU_*' })
        $e5AddOns = $tenant.SkuData.E5AddOns
        $hasE3 = $ctx.SkuList | Where-Object { $_ -in $e3Suites } | Select-Object -First 1
        if (-not $hasE3) { return $null }
        $matchedAddons = @($ctx.SkuList | Where-Object { $_ -in $e5AddOns })
        $paidAddons = @($matchedAddons | Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 })
        if ($paidAddons.Count -lt 1) { return $null }
        # Display and cost use $paidAddons only -- zero-priced/promotional E5 add-ons would
        # inflate the displayed count and list free SKU names in customer-facing text.
        $addonFriendly = ($paidAddons | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
        [decimal]$addonCostSum = 0
        foreach ($a in $paidAddons) { $addonCostSum += Get-SkuMonthlyPrice $a }
        $currentCombined = (Get-SkuMonthlyPrice $hasE3) + $addonCostSum
        $e5Cost = Get-SkuMonthlyPrice "SPE_E5"
        $delta = [math]::Round($currentCombined - $e5Cost, 2)
        $rec = [Recommendation]::new()
        if ($delta -gt 0) {
            $rec.Tag = 'SUITE_INVERSION'
            $annualSave = [math]::Round($delta * 12, 2)
            $rec.Text = "Has $(Resolve-SkuFriendlyName $hasE3) + $($paidAddons.Count) E5-included add-on(s) ($addonFriendly) totalling $([char]0x20AC)$($currentCombined.ToString('N2'))/mo. Full M365 E5 costs $([char]0x20AC)$($e5Cost.ToString('N2'))/mo -- upgrading to M365 E5 saves $([char]0x20AC)$($delta.ToString('N2'))/mo ($([char]0x20AC)$($annualSave.ToString('N2'))/yr)."
            $rec.Savings = $annualSave
        } else {
            $rec.Tag = 'E5_CONSOLIDATION'
            $rec.Text = "Has $(Resolve-SkuFriendlyName $hasE3) + $($paidAddons.Count) add-on(s) ($addonFriendly) at $([char]0x20AC)$($currentCombined.ToString('N2'))/mo. E5 is $([char]0x20AC)$($e5Cost.ToString('N2'))/mo -- not cheaper, but consolidates to a single SKU."
            $rec.Savings = 0
        }
        $rec.Confidence = 'High'; $rec.Tier = 2
        return $rec
    }
}
