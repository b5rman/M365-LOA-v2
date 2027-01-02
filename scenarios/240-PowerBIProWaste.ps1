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
        # Audit finding 31: a card 050 held over recent Copilot use is no reason to stand down; this saving reads licenses, not use.
        if (Test-LoaIdleCardPresent $priorResults) { return $null }
        # A full-cost Tier-1 removal (030/040) already claims the whole AnnualCost, Pro's
        # euros included (review 2026-07 S5) -- see Test-FullCostRemovalClaimed's docstring.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-FullCostRemovalClaimed $priorResults -HoldSafe) { return $null }

        # SHARED_MAILBOX (2026-09-03 same-seat sweep, fix round): 020-SharedMailbox removes
        # the licence outright on its safe-removal arm (Tier 1, whole stack) and on its
        # MDO-netted arm (Tier 2, AnnualCost minus MDO P1), so the standalone Power BI Pro
        # this card reclaims is already inside the figure 020 books -- measured at EUR 877.68
        # beside EUR 145.20 on one shared mailbox. Same reasoning as the 050 and dormancy
        # defers above, for a claim neither of them can see.
        #
        # SAVINGS-AWARE, the 070/BF-015 idiom: SHARED_MAILBOX_HOLD and SHARED_MAILBOX_RETAIN
        # are separate always-Savings-0 keys where the licence STAYS, and a redundant Pro on a
        # retained mailbox is still genuinely reclaimable.
        if ($priorResults.ContainsKey('SHARED_MAILBOX') -and
            (@($priorResults['SHARED_MAILBOX'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up; round 2, Fable): 130
        # books this whole stack, the standalone Pro included, against one Exchange plan, and nets
        # the duplicate card 070 books on the Pro first -- at High while the E5 provides Power BI Pro
        # live, and since 2026-10-06 on 070's held path, at Review, when the E5's own Power BI Pro
        # plan is switched off (SkuInventory's per-licence map; BI_AZURE_P2 maps to POWER_BI_PRO by
        # an explicit entry). Nothing claims the Pro before 130 only where 070 matches nothing: read
        # through the flat set alone with the POWER_BI_PRO token in it (the plan switched off on the
        # E5 and the standalone alike) and Power BI events on a complete log (so 095 claims nothing),
        # it read 835.68 + 145.20 on an 877.68 stack. Savings-aware.
        if (Test-LegacyServiceReplacementBooked $priorResults) { return $null }
        if ($ctx.SkuList.Count -lt 2) { return $null }

        # E5 suites that include Power BI Pro (canonical list -- verified against
        # M365SkuData.json planCapabilityAliases; covers EEA/no-Teams/no-PSTN variants)
        $pbiProSuites = $tenant.SkuData.PbiProBearingSuites
        $hasE5 = @($ctx.SkuList | Where-Object { $_ -in $pbiProSuites }).Count -gt 0
        if (-not $hasE5) { return $null }

        # Standalone Power BI Pro
        $proSku240 = $ctx.SkuList | Where-Object { (Get-LoaCommercialSku -Sku $_) -eq 'POWER_BI_PRO' } | Select-Object -First 1
        $hasPbiPro = [bool]$proSku240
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
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW', 'INACTIVE_ADDON', 'PBI_OVERLAP', 'NON_HUMAN_ADDON', 'NON_HUMAN_PREMIUM') -Sku $proSku240 -HoldSafe) { return $null }
        # Register item 74: the E5 that includes Power BI Pro moves to a smaller plan (080), so the standalone license is not a second copy of it.
        if (Test-SkuKeptWithMovedPlan -PriorResults $priorResults -Sku $proSku240) { return $null }

        $pbiPrice = Get-SkuMonthlyPrice $proSku240
        $proName240 = Resolve-SkuFriendlyName $proSku240
        $pbiAnnual = [math]::Round($pbiPrice * 12, 2)

        # SIG-03 (signal sweep 2026-08-28): the E5's Power BI Pro service plan can be
        # switched off PER-USER, in which case the standalone is the copy actually working
        # and "the E5 already includes it" is unsafe at High. tenant.UserDisabledPlansMap is
        # UPN -> flat OrdinalIgnoreCase set of disabled plan names + suiteIncludes aliases;
        # an absent key is a MEASURED "nothing disabled" (070:45 / 225:68 idiom), and the
        # flat set has no per-SKU attribution, so a hit means "off SOMEWHERE on the account"
        # -- enough to demote the claim, never enough to zero the figure. Same-figure rule
        # (Batch 2): Savings unchanged, only Confidence and the claim move. The Graph plan
        # NAME for Power BI Pro is BI_AZURE_P2 while the suiteIncludes token is POWER_BI_PRO.
        # Since 2026-10-06 SkuInventory's explicit plan entry bridges the two, but the flat set
        # carries the plan name whenever the plan is switched off and the token only while no
        # other held licence provides Power BI Pro live -- beside a live standalone, the plan
        # name alone -- and an inventory built before that entry carries the plan name only.
        # Both are checked here.
        $pbiPlanOff = $false
        if ($tenant.ContainsKey('UserDisabledPlansMap') -and $tenant.UserDisabledPlansMap -and $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) {
            $pbiDisabled = $tenant.UserDisabledPlansMap[$ctx.UPN]
            $pbiPlanOff = $pbiDisabled.Contains('BI_AZURE_P2') -or $pbiDisabled.Contains('POWER_BI_PRO')
        }

        $rec = [Recommendation]::new()
        if ($pbiPlanOff) {
            # Conditional money label (words between "savings" and the colon) deliberately
            # does not chip -- the premise needs a verification step first.
            # Grok (batch-2 review, found on 230's twin sentence -- class fix applied
            # here too): the flat set has no per-SKU attribution, so the card must not
            # commit to either copy being the live one; the earlier "may be the copy
            # actually providing" form was backwards whenever the STANDALONE's own copy
            # was the disabled one, and is pinned -NotMatch.
            $rec.Text = "Standalone $proName240 ($([char]0x20AC)$($pbiPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) assigned alongside an E5 suite whose bundle includes Power BI Pro. The Power BI Pro service plan is switched off on at least one of this account's license assignments; the report cannot tell whether that is the suite's copy or the standalone's own. Verify which copy is active before removing the standalone -- removing it while the suite's copy is the disabled one would remove the account's only active copy. Potential annual savings once the suite's plan is confirmed active: $([char]0x20AC)$($pbiAnnual.ToString('N2', [cultureinfo]::InvariantCulture))"
            $rec.Savings = $pbiAnnual; $rec.Confidence = 'Review'; $rec.Tier = 2
        } else {
            $rec.Text = "Standalone $proName240 ($([char]0x20AC)$($pbiPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) assigned alongside an E5 suite that already includes Power BI Pro. The standalone license appears redundant -- removing it may be worth considering. Potential annual savings: $([char]0x20AC)$($pbiAnnual.ToString('N2', [cultureinfo]::InvariantCulture))"
            $rec.Savings = $pbiAnnual; $rec.Confidence = 'High'; $rec.Tier = 2
        }
        return $rec
    }
}
