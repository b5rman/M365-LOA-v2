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
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }
        # E3Suites (tenant.SkuData) includes EDU SKUs (M365EDU_A3_FACULTY/M365EDU_A3_STUDENT).
        # The E5 comparison target is family/variant-mapped ($e5TargetMap below), but no EDU
        # target is mapped -- for an EDU tenant the real consolidation path is A3 -> A5, not
        # commercial M365 E5, and EDU SKUs are typically absent from M365SkuPricing.csv entirely
        # (Get-SkuMonthlyPrice would return 0 for the A3 side, producing a spurious/meaningless
        # delta). Exclude EDU SKUs from the E3-suite match rather than building an A3->A5 path.
        $e3Suites = @($tenant.SkuData.E3Suites | Where-Object { $_ -notlike 'M365EDU_*' })
        $e5AddOns = $tenant.SkuData.E5AddOns
        $hasE3 = $ctx.SkuList | Where-Object { $_ -in $e3Suites } | Select-Object -First 1
        if (-not $hasE3) { return $null }
        $matchedAddons = @($ctx.SkuList | Where-Object { $_ -in $e5AddOns })
        $paidAddons = @($matchedAddons | Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 })
        if ($paidAddons.Count -lt 1) { return $null }

        # RC4: the E5 comparison target must match the held base's FAMILY *and* Teams/no-Teams
        # VARIANT, not a hardcoded commercial M365 E5. An Office 365 E3 (ENTERPRISEPACK) holder
        # consolidates to Office 365 E5 (ENTERPRISEPREMIUM); the no-Teams M365 variant to its
        # no-Teams M365 E5 counterpart; the EEA no-Teams Office 365 E3 variants to the no-Teams
        # Office 365 E5. That no-Teams O365 E5 SKU is unpriced, so those holders fall into the
        # price-guard below (a Review note naming the correct no-Teams target) -- we must NOT point
        # a customer who deliberately unbundled Teams at a with-Teams suite (ENTERPRISEPREMIUM),
        # which would silently reverse the unbundling (self-review 2026-07-10).
        $e5TargetMap = @{
            'SPE_E3'                      = 'SPE_E5'
            'MICROSOFT365_E3'             = 'SPE_E5'
            'Microsoft_365_E3_(no_Teams)' = 'Microsoft_365_E5_(no_Teams)'
            'O365_w/o Teams Bundle_M3'    = 'Microsoft_365_E5_(no_Teams)'
            'ENTERPRISEPACK'              = 'ENTERPRISEPREMIUM'
            'O365_w/o_Teams_Bundle_E3'    = 'Office_365_w/o_Teams_Bundle_E5'
            'Office_365_E3_(no_Teams)'    = 'Office_365_w/o_Teams_Bundle_E5'
        }
        $e5Target = if ($e5TargetMap.ContainsKey($hasE3)) { $e5TargetMap[$hasE3] } else { 'SPE_E5' }
        $e5Name = Resolve-SkuFriendlyName $e5Target
        $baseCost = Get-SkuMonthlyPrice $hasE3
        $e5Cost = Get-SkuMonthlyPrice $e5Target

        # Price-guard (repo convention 106/232/026): when the held base or its family E5 target is
        # not in the price catalogue, the delta cannot be quantified -- surface a Review note with
        # no invented figure rather than a garbage delta off a 0 price.
        if ($baseCost -le 0 -or $e5Cost -le 0) {
            $allAddonFriendly = ($paidAddons | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
            $rec = [Recommendation]::new()
            $rec.Tag = 'E5_CONSOLIDATION'
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $hasE3) plus $($paidAddons.Count) paid add-on(s) ($allAddonFriendly) that a same-family $e5Name would typically consolidate. The current suite or its $e5Name target is not in the price catalogue, so the delta could not be quantified -- review whether consolidating to $e5Name is worthwhile once current pricing is confirmed."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            return $rec
        }

        # Family-aware absorbed set: M365 E5 bundles the whole e5AddOns list, so every paid add-on
        # is absorbed (byte-identical to the prior behaviour). Office 365 E5 bundles only a subset,
        # so count only the add-ons the target actually carries (SuiteIncludes) -- else there is no
        # honest same-family consolidation and we do not fire.
        $isM365Family = $e5Target -in @('SPE_E5', 'MICROSOFT365_E5', 'Microsoft_365_E5_(no_Teams)')
        if ($isM365Family) {
            $absorbedAddons = $paidAddons
        } else {
            # Resolve each held add-on through SkuCoverageAliases before the membership check
            # (same idiom as 195/070) so an add-on held under an alias part number (e.g.
            # WIN_DEF_ATP vs DEFENDER_ENDPOINT_P2) still matches the target's canonical SuiteIncludes
            # entry rather than being silently dropped from the absorbed set (CodeRabbit, self-review).
            $targetIncludes = @($tenant.SkuData.SuiteIncludes[$e5Target])
            $aliases085 = if ($tenant.SkuData -and $tenant.SkuData.SkuCoverageAliases) { $tenant.SkuData.SkuCoverageAliases } else { @{} }
            $absorbedAddons = @($paidAddons | Where-Object {
                $sku = $_
                $canonical = if ($aliases085.ContainsKey($sku)) { $aliases085[$sku] } else { $null }
                ($targetIncludes -contains $sku) -or ($canonical -and $targetIncludes -contains $canonical)
            })
            if ($absorbedAddons.Count -lt 1) { return $null }
        }

        # Display and cost use $absorbedAddons only -- zero-priced/promotional or non-absorbed E5
        # add-ons must not inflate the displayed count, the list, or the delta.
        $addonFriendly = ($absorbedAddons | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
        [decimal]$addonCostSum = 0
        foreach ($a in $absorbedAddons) { $addonCostSum += Get-SkuMonthlyPrice $a }
        $currentCombined = $baseCost + $addonCostSum
        $delta = [math]::Round($currentCombined - $e5Cost, 2)
        $rec = [Recommendation]::new()
        if ($delta -gt 0) {
            $rec.Tag = 'SUITE_INVERSION'
            $annualSave = [math]::Round($delta * 12, 2)
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $hasE3) plus $($absorbedAddons.Count) add-on(s) ($addonFriendly) that $e5Name already bundles, totalling $([char]0x20AC)$($currentCombined.ToString('N2'))/mo. $e5Name is $([char]0x20AC)$($e5Cost.ToString('N2'))/mo -- consider whether consolidating to a single $e5Name licence (about $([char]0x20AC)$($delta.ToString('N2'))/mo, $([char]0x20AC)$($annualSave.ToString('N2'))/yr lower) is worthwhile, or whether keeping the current suite plus add-ons better fits this user."
            $rec.Savings = $annualSave
        } else {
            $rec.Tag = 'E5_CONSOLIDATION'
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $hasE3) plus $($absorbedAddons.Count) add-on(s) ($addonFriendly) that $e5Name already bundles, at $([char]0x20AC)$($currentCombined.ToString('N2'))/mo. $e5Name is $([char]0x20AC)$($e5Cost.ToString('N2'))/mo -- not cheaper, but review whether consolidating to a single $e5Name licence would simplify management."
            $rec.Savings = 0
        }
        $rec.Confidence = 'High'; $rec.Tier = 2
        return $rec
    }
}
