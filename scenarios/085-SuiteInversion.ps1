# 085-SuiteInversion.ps1 - E3 + add-ons -> E5 upgrade opportunity
# Source: M365-LOA.ps1 lines 4662-4687
@{
    Tag = 'SUITE_INVERSION'; Category = 'Suite Inversion'; Tier = 2; Confidence = 'High'; Priority = 85
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Disabled accounts already get a Tier-1/Tier-3 finding from 010 (every disabled+
        # licensed path emits one); a right-sizing rec on top contradicts it and
        # double-claims savings. 010 also emits INACTIVE_HOLD/DISABLED_SHARED_MAILBOX/
        # etc., which the DISABLED_ACCOUNT suppression below never matched.
        if (-not $ctx.IsAccountEnabled) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }
        # Suppress if already flagged for removal by Tier 1
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN')) { return $null }
        $e3Suites = $tenant.SkuData.E3Suites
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
