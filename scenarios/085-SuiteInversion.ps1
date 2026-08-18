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
        # Suppress if already flagged for removal by Tier 1. Task B6 (closes the PR #99
        # final-review asymmetry): the four dormancy-family tags (DORMANT/DORMANT_ADMIN/
        # AUTOMATION_ACCOUNT/NEVER_SIGNED_IN) now go through Test-FullCostRemovalClaimed
        # instead of a blanket ContainsKey check -- several 030/040 emitters produce
        # Savings=0 cards under these same tags (e.g. 040's admin AUTOMATION_ACCOUNT
        # branches), and tag-presence-only matching silently suppressed this scenario's
        # own genuinely savings-bearing finding with nothing replacing it. NO_ACTIVITY/
        # BACKGROUND_SYNC/ONBOARDING_WATCH stay blanket ContainsKey checks -- a separate,
        # deliberate convention (050-NoActivity's own removal claim and the never-signed-in
        # grace-band watch), untouched by this fix.
        if ((Test-FullCostRemovalClaimed $priorResults) -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }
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

        # BF-077 (same-seat class a): 080-FrontlinePipeline (Priority 80, runs first) prices a
        # DOWNGRADE of this very E3 seat -- F3/F1, or an E1/Business Basic FRONTLINE_RESCUE --
        # while this scenario prices an UPGRADE of the same seat to E5. Opposite directions on
        # one licence, both Tier 2, so OutputWriter SUMS them and the report shows a seat being
        # simultaneously right-sized down and consolidated up.
        #
        # SAVINGS-AWARE (cross-cutting rule 1): 080 stamps FlaggedSkus on FRONTLINE_BLOCKED
        # too, and those cards are always Savings=0 hedges rather than claims on the seat --
        # the `Savings -gt 0` filter drops them for free, which is why FRONTLINE_BLOCKED needs
        # no separate mention here.
        #
        # SKU-PRECISE against the base this scenario actually picked, mirroring
        # 090-TeamsUnbundling.ps1:156-163: both scenarios scan SkuList independently and emit
        # at most one rec, so on a two-suite co-hold they can land on DIFFERENT seats, and a
        # positive 080 claim about the other suite must not delete this finding.
        $frontlineClaimedSkus085 = @()
        foreach ($frontKey085 in @('FRONTLINE', 'FRONTLINE_RESCUE')) {
            if ($priorResults.ContainsKey($frontKey085)) {
                $frontlineClaimedSkus085 += @($priorResults[$frontKey085] | Where-Object { $_.Savings -gt 0 } |
                    ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
            }
        }
        if ($frontlineClaimedSkus085 -contains $hasE3) { return $null }
        $matchedAddons = @($ctx.SkuList | Where-Object { $_ -in $e5AddOns })
        # Cubic (PR #83 round 4, P1): single-claimant rule. An add-on whose euros an earlier
        # scenario already claimed via Metadata.FlaggedSkus (070's duplicate-coverage pass --
        # e.g. a co-held EMSPREMIUM covering a standalone Entra P2 -- or 026's non-human
        # add-on reclaim, both Priority < 85) must not be counted into $currentCombined and
        # the consolidation delta below, or the same euros get booked twice. Excluding it
        # here recomputes every downstream figure; if nothing unclaimed remains, the
        # scenario stands down entirely (the Count gate below).
        $paidAddons = @($matchedAddons | Where-Object {
            (Get-SkuMonthlyPrice $_) -gt 0 -and
            -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW', 'NON_HUMAN_ADDON') -Sku $_)
        })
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

        # Cubic (PR #83 round 2, P1): the E5 family has many spellings (calling-minutes,
        # no-Teams, EEA, HUB, EDU A5 -- 15 for the M365 family alone); a hardcoded list
        # drifts. PlanCapabilityAliases is the repo's existing "spelling X is-a SPE_E5"
        # source of truth -- resolve both the target and each held SKU to their anchor
        # and defer whenever any held SKU lands on the target's anchor.
        $pcAliases085 = if ($tenant.SkuData -and $tenant.SkuData.PlanCapabilityAliases) { $tenant.SkuData.PlanCapabilityAliases } else { @{} }
        $targetAnchor = if ($pcAliases085.ContainsKey($e5Target)) { $pcAliases085[$e5Target] } else { $e5Target }
        $targetAlreadyHeld = @($ctx.SkuList | Where-Object {
            $held = $_
            $heldAnchor = if ($pcAliases085.ContainsKey($held)) { $pcAliases085[$held] } else { $held }
            $heldAnchor -eq $targetAnchor
        } | Where-Object { $_ -ne $hasE3 }).Count -gt 0
        if ($targetAlreadyHeld) { return $null }

        $e5Name = Resolve-SkuFriendlyName $e5Target
        $baseCost = Get-SkuMonthlyPrice $hasE3
        $e5Cost = Get-SkuMonthlyPrice $e5Target

        # Family-aware absorbed set (hoisted above the price-guard in Batch 2 so every
        # branch -- including the price-guard's E5_CONSOLIDATION note -- can disclose what
        # the target does NOT absorb): M365 E5 bundles the whole e5AddOns list, so every
        # paid add-on is absorbed (byte-identical to the prior behaviour). Office 365 E5
        # bundles only a subset, so count only the add-ons the target actually carries
        # (SuiteIncludes) -- else there is no honest same-family consolidation and we do
        # not fire (that gate stays BELOW the price-guard, in its original position).
        $isM365Family = $e5Target -in @('SPE_E5', 'MICROSOFT365_E5', 'Microsoft_365_E5_(no_Teams)')
        # Resolve each held add-on through SkuCoverageAliases before the membership check
        # (same idiom as 195/070) so an add-on held under an alias part number still
        # matches the target's canonical SuiteIncludes entry (CodeRabbit, self-review).
        $suiteIncludes085 = if ($tenant.SkuData.SuiteIncludes) { $tenant.SkuData.SuiteIncludes } else { @{} }
        $targetIncludes = if ($suiteIncludes085.ContainsKey($e5Target)) { @($suiteIncludes085[$e5Target]) } else { @() }
        $aliases085 = if ($tenant.SkuData -and $tenant.SkuData.SkuCoverageAliases) { $tenant.SkuData.SkuCoverageAliases } else { @{} }
        if ($isM365Family) {
            $absorbedAddons = $paidAddons
        } else {
            $absorbedAddons = @($paidAddons | Where-Object {
                $sku = $_
                $canonical = if ($aliases085.ContainsKey($sku)) { $aliases085[$sku] } else { $null }
                ($targetIncludes -contains $sku) -or ($canonical -and $targetIncludes -contains $canonical)
            })
        }

        # Batch 2 (co-held disclosure): classify every OTHER held paid SKU against the E5
        # target so the card names what survives the consolidation as separate cost ("a
        # single licence" was silent about it), and what the target would additionally
        # supersede: a held suite whose components the target fully bundles (e.g. EMS
        # under M365 E5), or -- cubic PR #83 round 3 -- a paid standalone the target covers
        # directly or via alias (e.g. MDO_P2_FLW -> THREAT_INTELLIGENCE); silently dropping
        # the latter from both notes let the card claim a "single" licence without naming
        # that SKU's fate. Free/zero-priced SKUs are excluded.
        $uncoveredSurvivors = [System.Collections.Generic.List[string]]::new()
        $supersededCoHeld = [System.Collections.Generic.List[string]]::new()
        foreach ($heldSku in $ctx.SkuList) {
            if ($heldSku -eq $hasE3) { continue }
            if ($absorbedAddons -contains $heldSku) { continue }
            if ((Get-SkuMonthlyPrice $heldSku) -le 0) { continue }
            $canonicalHeld = if ($aliases085.ContainsKey($heldSku)) { $aliases085[$heldSku] } else { $null }
            if (($targetIncludes -contains $heldSku) -or ($canonicalHeld -and $targetIncludes -contains $canonicalHeld)) {
                # Covered standalone: same fate as a superseded suite, same 070 deference.
                if (-not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW', 'NON_HUMAN_ADDON') -Sku $heldSku)) {
                    [void]$supersededCoHeld.Add((Resolve-SkuFriendlyName $heldSku))
                }
                continue
            }
            # Suite-covers-suite (070-DuplicateDetection's Pass-2 idiom): a held suite whose
            # every (alias-resolved) component the target bundles is superseded, not
            # surviving. Skip the extra-consolidation sentence when 070 already claimed the
            # suite (DUPLICATE/DUPLICATE_REVIEW FlaggedSkus) -- its euros are already spoken
            # for on that card, and repeating the claim here would double-message.
            if ($suiteIncludes085.ContainsKey($heldSku)) {
                $childComponents = @($suiteIncludes085[$heldSku])
                $allCovered = $childComponents.Count -gt 0
                foreach ($comp in $childComponents) {
                    $compCanonical = if ($aliases085.ContainsKey($comp)) { $aliases085[$comp] } else { $null }
                    if (-not (($targetIncludes -contains $comp) -or ($compCanonical -and $targetIncludes -contains $compCanonical))) { $allCovered = $false; break }
                }
                if ($allCovered) {
                    if (-not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW', 'NON_HUMAN_ADDON') -Sku $heldSku)) {
                        [void]$supersededCoHeld.Add((Resolve-SkuFriendlyName $heldSku))
                    }
                    continue
                }
            }
            [void]$uncoveredSurvivors.Add((Resolve-SkuFriendlyName $heldSku))
        }
        $uncoveredNote = if ($uncoveredSurvivors.Count -gt 0) {
            " Not absorbed by $e5Name and remaining as separate cost: $($uncoveredSurvivors -join '; ')."
        } else { "" }
        $supersededNote = if ($supersededCoHeld.Count -gt 0) {
            $supIsVerb = if ($supersededCoHeld.Count -gt 1) { 'are' } else { 'is' }
            $supRef = if ($supersededCoHeld.Count -gt 1) { 'them' } else { 'it' }
            " Additionally, the co-held $($supersededCoHeld -join ' and ') $supIsVerb fully contained in $e5Name -- consolidating would supersede $supRef as well (noted for completeness; no savings figure is claimed for $supRef here)."
        } else { "" }
        $consolidationPhrase = if ($uncoveredSurvivors.Count -gt 0) {
            "consolidating the base and the absorbed add-ons into one $e5Name licence"
        } else {
            "consolidating to a single $e5Name licence"
        }

        # Price-guard (repo convention 106/232/026): when the held base or its family E5 target is
        # not in the price catalogue, the delta cannot be quantified -- surface a Review note with
        # no invented figure rather than a garbage delta off a 0 price.
        # Cubic (PR #83 round 2, Finding 4): the opening sentence previously attributed
        # ALL $paidAddons to the target ("that a same-family $e5Name would typically
        # consolidate") while $uncoveredNote (built from the SAME $absorbedAddons split
        # used below the guard) could simultaneously name some of those very add-ons as
        # remaining separate -- a direct contradiction inside one card. The opening now
        # names only what $absorbedAddons actually says the target absorbs; the
        # non-absorbing O365-family case (nothing absorbed) gets a neutral opening that
        # makes no absorption claim at all.
        if ($baseCost -le 0 -or $e5Cost -le 0) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'E5_CONSOLIDATION'
            if ($absorbedAddons.Count -gt 0) {
                $absorbedOnlyFriendly = ($absorbedAddons | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
                $rec.Text = "Holds $(Resolve-SkuFriendlyName $hasE3) plus paid add-on(s) that a same-family $e5Name would absorb ($absorbedOnlyFriendly). The current suite or its $e5Name target is not in the price catalogue, so the delta could not be quantified -- review whether consolidating to $e5Name is worthwhile once current pricing is confirmed.$uncoveredNote$supersededNote"
            } else {
                $allAddonFriendly = ($paidAddons | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
                $rec.Text = "Holds $(Resolve-SkuFriendlyName $hasE3) plus $($paidAddons.Count) paid add-on(s) ($allAddonFriendly). The current suite or its $e5Name target is not in the price catalogue, so whether a same-family consolidation is worthwhile could not be assessed -- review once current pricing is confirmed.$uncoveredNote$supersededNote"
            }
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            return $rec
        }

        # O365-family no-absorption gate (kept BELOW the price-guard, its original position):
        # for an Office 365 E5 target that carries none of the held add-ons there is no honest
        # same-family consolidation, so we do not fire. Moving this above the price-guard would
        # silently drop the price-guard rec for an O365-family holder with an unpriced base and
        # zero absorbed add-ons, so it must stay here (self-review 2026-07).
        if (-not $isM365Family -and $absorbedAddons.Count -lt 1) { return $null }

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
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $hasE3) plus $($absorbedAddons.Count) add-on(s) ($addonFriendly) that $e5Name already bundles, totalling $([char]0x20AC)$($currentCombined.ToString('N2'))/mo. $e5Name is $([char]0x20AC)$($e5Cost.ToString('N2'))/mo -- consider $consolidationPhrase.$uncoveredNote$supersededNote"
            $rec.Savings = $annualSave
            # Single-claimant metadata (2026-07-20 deep review Slice 1 CRITICAL fix): name
            # the absorbed add-ons this savings-bearing rec claimed so a later scenario
            # (095-Shelfware) can defer SKU-precisely instead of double-booking the same
            # add-on's euros as INACTIVE_ADDON shelfware. Deliberately set ONLY on this
            # savings-bearing branch -- the E5_CONSOLIDATION branches below never book real
            # savings for these add-ons and must not claim them away from a real reclaim.
            #
            # THE BASE IS NAMED TOO (cubic PR #165). $delta above is (base + absorbed add-ons)
            # - E5, so the base licence's euros are inside this figure exactly as the add-ons'
            # are, and acting on this card replaces the base outright -- the same relationship
            # 185-BundleConsolidation already stamps for all three of its stack members. Until
            # now the stamp named only the add-ons, so 090-TeamsUnbundling had nothing
            # base-shaped to match and had to defer on the bare tag, deleting its own
            # no-Teams saving on a seat whose OTHER suite this card claimed.
            #
            # Blast radius, measured rather than assumed: the only Test-SkuClaimedByPrior
            # caller that lists SUITE_INVERSION is 095-Shelfware (095:63), and it asks only
            # about $expensiveStandalone add-on partnumbers -- no suite base can ever be the
            # -Sku argument there, so the widening is inert for it. The set-valued
            # Get-PriorClaimedSkus (125-GuestReview's netting) does see the extra entry and
            # will subtract the base's list price from a guest's residual baseline; that is
            # the same treatment 185's stack members already get there, and 125:115-120
            # documents the resulting under-commit as the intended direction.
            $rec.Metadata = @{ FlaggedSkus = [string[]](@($absorbedAddons) + @($hasE3)) }
        } else {
            $rec.Tag = 'E5_CONSOLIDATION'
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $hasE3) plus $($absorbedAddons.Count) add-on(s) ($addonFriendly) that $e5Name already bundles, at $([char]0x20AC)$($currentCombined.ToString('N2'))/mo. $e5Name is $([char]0x20AC)$($e5Cost.ToString('N2'))/mo -- not cheaper, but review whether $consolidationPhrase would simplify management.$uncoveredNote$supersededNote"
            $rec.Savings = 0
        }
        $rec.Confidence = 'High'; $rec.Tier = 2
        return $rec
    }
}
