# 175-PowerBIReview.ps1 - Power BI Pro vs Premium Per User vs Free
# Source: M365-LOA.ps1 lines 5126-5142
# Four paths: (1) Pro + tenant has Premium Capacity -> review creator vs consumer
#             (2) PPU standalone + Pro via suite -> swap to cheaper PPU Add-On
#             (3) PPU + Pro overlap -> remove redundant Pro (stands down on a zero-event
#                 complete activity log -- 178 prices both licences there, B4)
#             (4) PPU + tenant has capacity -> review workspace types (savings=0)
@{
    Tag = 'PBI_REVIEW'; Category = 'Power BI Review'; Tier = 2; Confidence = 'Review'; Priority = 175
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer to 010 when it claimed this account for license removal (not SHARED_MAILBOX_HOLD).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Defer to 050-NoActivity (Priority 50): a user already flagged for FULL license
        # removal (zero workload activity) must not also get a partial PBI right-size rec.
        if ($priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC')) { return $null }
        # A full-cost Tier-1 removal (030/040) already claims the whole AnnualCost, PBI
        # euros included (review 2026-07 S5) -- see Test-FullCostRemovalClaimed's docstring.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-FullCostRemovalClaimed $priorResults -HoldSafe) { return $null }
        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up; found in round 1):
        # 130 books this whole stack, Power BI included, against one Exchange plan, so the overlap
        # paths below book euros that replacement already counts. It shows where the activity log
        # was read and has events, because 095 then leaves the Power BI licences unclaimed: PPU
        # beside Pro on M365 E3 read 828.84 + 145.20 on an 870.84 stack. Savings-aware.
        # A flag, not a return (cubic, round 2): it gates Paths 2, 3 and 4 exactly where 025's
        # whole-account claim does (via $_ppuClaimedByShelfware / $_proClaimedByDup), and leaves
        # Path 1's Savings-0 role review alone, as the BF-134 decision below leaves it beside 025.
        $legacyReplacementBooked175 = Test-LegacyServiceReplacementBooked $priorResults
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135's Mail
        # Contact conversion frees this whole stack, Power BI included, so the same three paths stand
        # down beside a booked one. A flag beside the one above, for the same reason. Savings-aware.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        $forwardingReclaimBooked175 = Test-ForwardingReclaimBooked $priorResults -HoldSafe
        # GUEST_REVIEW (2026-10-05, the stand-downs beside a booked guest review): 125's guest review
        # books replacing this whole stack, Power BI included, and runs first; its increment arm stamps
        # no FlaggedSkus, so nothing nets it here. PPU beside Pro on M365 E3 on an active licensed guest
        # read 828.84 + 145.20 on an 870.84 stack (52 sweep seats). A flag beside the two above, gating
        # the same three paths, for the same reason. Savings-aware: beside a guest review that books
        # nothing the paths stay live.
        $guestReviewBooked175 = $priorResults.ContainsKey('GUEST_REVIEW') -and
            (@($priorResults['GUEST_REVIEW'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)
        # SHARED_MAILBOX (2026-10-05, found by the same-seat guard on this round's Power BI stack):
        # 020's shared-mailbox removal takes this whole stack away, Power BI included -- its Tier-1
        # arm the whole licence, its Tier-2 arm the licence less the Defender for Office 365 P1 add-on
        # it keeps -- and no claim check here reads it. Beside the Tier-2 arm the overlap counted the
        # same euros again: 850.08 + 145.20 on an 870.84 stack. A flag beside the three above, for the
        # same paths. Savings-aware, the 240 idiom: SHARED_MAILBOX_HOLD and SHARED_MAILBOX_RETAIN are
        # separate keys where the licence stays, and a SHARED_MAILBOX card at 0 claims nothing.
        $sharedMailboxBooked175 = $priorResults.ContainsKey('SHARED_MAILBOX') -and
            (@($priorResults['SHARED_MAILBOX'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)
        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # The held part number, the departmental edition included: price, name and stamp are its own.
        $proSku175 = $ctx.SkuList | Where-Object { (Get-LoaCommercialSku -Sku $_) -eq 'POWER_BI_PRO' } | Select-Object -First 1
        $hasPbiPro = [bool]$proSku175
        # PPU String ID per Microsoft Learn is PBI_PREMIUM_PER_USER; the legacy repo
        # literal POWER_BI_PREMIUM_PER_USER is retained for backward compatibility.
        $ppuLiterals = @('POWER_BI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER')
        $matchedPpuSku = $ctx.SkuList | Where-Object { (Get-LoaCommercialSku -Sku $_) -in $ppuLiterals } | Select-Object -First 1
        $hasPbiPPU = [bool]$matchedPpuSku
        # Single-claimant: 095-Shelfware (Priority 95) may have claimed the PPU's full
        # annual cost as zero-activity INACTIVE_ADDON (FlaggedSkus names it). The PPU
        # right-size paths below would double-claim the same euros.
        $_ppuClaimedByShelfware = $false
        if ($hasPbiPPU) {
            # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
            $_ppuClaimedByShelfware = Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('INACTIVE_ADDON', 'NON_HUMAN_ADDON', 'NON_HUMAN_PREMIUM') -Sku $matchedPpuSku -HoldSafe
        }

        # Path 1: Pro + tenant has Premium Capacity - consumers can use Free
        # BF-134 fix round, DELIBERATE: Path 1 is Savings=0 and is gated by NEITHER claim flag,
        # so it still renders its role-review card on a 025-claimed non-human seat. Explicitly
        # decided (not an omission): the same pre-existing asymmetry applies to NON_HUMAN_ADDON
        # claims today, no money moves, and suppressing it is a class-(c) consistency question
        # for its own tracker item rather than a rider on the money fix.
        $hasPbiPremiumCapacity = if ($tenant -and $tenant.ContainsKey('HasPbiPremiumCapacity')) { $tenant.HasPbiPremiumCapacity } else { $false }
        # Task 5 (Power BI activity log): when the Power BI Admin activity events were
        # collected this run, 176-PowerBiActivityRightsize renders the role-based
        # (author/viewer/none) card directly from measured events. This SKU-only
        # "consider the role before deciding" review would only duplicate it, so Path 1
        # stands down when the token is present. Paths 2 and 3 stay -- they are SKU
        # OVERLAPS (PPU beside a suite-supplied Pro, PPU beside a standalone Pro), which
        # no activity reading answers. Path 4 stands down too since B1 (see its own note).
        $pbiActivityMeasured175 = $tenant -and $tenant.ContainsKey('AvailableData') -and (@($tenant.AvailableData) -contains 'PbiActivityData')
        # B4 (run 20260903_100239): on a PPU + standalone-Pro seat with ZERO events on a
        # COMPLETE log, Path 3 stands down and 178 owns the seat. Both licences are shelfware
        # there, and the two cards were giving opposite advice -- this one "PPU is a superset,
        # drop the Pro", 178's "you already hold Pro, drop the PPU" -- each booking half of a
        # stack neither had any evidence the account used. 178 prices BOTH on that shape now.
        # Stand-down BY PREDICATE, not by prior claim: 178 runs at Priority 178, AFTER this
        # file, so a claim-based defer is impossible in this direction. The predicate is the
        # exact zero-event test 178 applies (profile absent from the log, or EventCount 0),
        # plus completeness: a truncated log books nothing in 178, so on that shape Path 3
        # keeps the SKU overlap -- an unmeasured zero must not delete a finding. On ANY event
        # today's partition stands: Path 3 books the redundant Pro, 178 books the PPU delta.
        $pbiZeroEventsComplete175 = $false
        if ($pbiActivityMeasured175) {
            $pbiComplete175 = $tenant.ContainsKey('PbiActivityComplete') -and ($tenant.PbiActivityComplete -eq $true)
            $pbiEvents175 = 0
            if ($tenant.ContainsKey('PbiActivityProfile') -and $tenant.PbiActivityProfile -and $tenant.PbiActivityProfile.ContainsKey($ctx.UPN)) {
                $pbiEntry175 = $tenant.PbiActivityProfile[$ctx.UPN]
                if ($null -ne $pbiEntry175 -and $pbiEntry175.ContainsKey('EventCount') -and $null -ne $pbiEntry175['EventCount']) {
                    # Sol (PR review): a non-numeric count is UNMEASURED, never a zero -- a
                    # TryParse failure leaves the overlap finding in place (fail closed), where
                    # a bare [int] cast would throw and delete every 175 card for the user.
                    $pbiParsed175 = 0
                    if ([int]::TryParse("$($pbiEntry175['EventCount'])", [ref]$pbiParsed175) -and $pbiParsed175 -ge 0) {
                        $pbiEvents175 = $pbiParsed175
                    } else {
                        $pbiComplete175 = $false
                    }
                }
            }
            $pbiZeroEventsComplete175 = $pbiComplete175 -and ($pbiEvents175 -le 0)
        }
        if ($hasPbiPro -and $hasPbiPremiumCapacity -and -not $pbiActivityMeasured175) {
            $pbiProCost = [math]::Round((Get-SkuMonthlyPrice $proSku175) * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'PBI_REVIEW'
            $rec.Text = "Tenant has Power BI Premium Capacity. Report consumers (viewers) can use the Free license, but creators/publishers who build reports, publish to workspaces, or use dataflows still require Pro. Consider this user's role before deciding on a downgrade. Annual cost: $([char]0x20AC)$($pbiProCost.ToString('N2', [cultureinfo]::InvariantCulture))."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $results.Add($rec)
        }

        # Path 2: PPU standalone + Pro via suite -> swap to cheaper PPU Add-On
        $hasProViaSuite = ($ctx.EffectiveSkuSet.Contains("POWER_BI_PRO") -and -not $hasPbiPro)
        if ($hasPbiPPU -and $hasProViaSuite -and -not $_ppuClaimedByShelfware -and -not $legacyReplacementBooked175 -and -not $forwardingReclaimBooked175 -and -not $guestReviewBooked175 -and -not $sharedMailboxBooked175) {
            $ppuPrice = Get-SkuMonthlyPrice $matchedPpuSku
            $ppuAddonPrice = Get-SkuMonthlyPrice "PBI_PREMIUM_PER_USER_ADDON"
            # BF-036: the old fallback INVENTED the add-on price as half the full PPU price when
            # the add-on had no CSV row, then booked (full - invented) as real Savings and printed
            # the invented figure as the swap target's cost. Half is not a Microsoft price, it is
            # a guess -- and it is the SAVINGS-BEARING half of this branch, so the guess reached
            # the money column. An unpriced target now takes a Review/Savings=0 leg naming the
            # gap (repo convention 106/232/026), which is what the rest of the file already does.
            # Idle on the current CSV; this is a landmine fix.
            $ppuAddonPriced = $ppuAddonPrice -gt 0
            $ppuSavings = if ($ppuAddonPriced) { [math]::Round($ppuPrice - $ppuAddonPrice, 2) } else { 0 }
            if (-not $ppuAddonPriced -and $ppuPrice -gt 0) {
                $rec = [Recommendation]::new()
                # PBI_REVIEW, not PBI_OVERLAP (cubic PR #155): PBI_OVERLAP is a savings-lane tag
                # in remediation/RemediationActions.json, so a Savings=0 rec under it would be
                # routed and badged as a savings finding with no money behind it. PBI_REVIEW is
                # this file's own review-only tag, already used at Savings=0 by Paths 1 and 4 for
                # exactly this shape.
                $rec.Tag = 'PBI_REVIEW'
                $rec.Text = "Has full Power BI Premium Per User ($([char]0x20AC)$($ppuPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) and already gets Power BI Pro from their base suite. Swapping to the PPU Add-On, which layers Premium features on top of the included Pro, may be worth considering. No list price is on file for the PPU Add-On, so no saving is quoted here. Note: this account holds the full Premium Per User SKU, not the PPU Add-On -- if keeping both Pro and PPU features is genuinely needed, Pro plus the cheaper PPU Add-On (not full PPU) is Microsoft's sanctioned way to do so; verify how this license was assigned (e.g. group-based licensing) before changing."
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                $rec.Metadata = @{ FlaggedSkus = [string[]]@($matchedPpuSku) }
                $results.Add($rec)
            }
            if ($ppuAddonPriced -and $ppuSavings -gt 0) {
                $ppuAnnSavings = [math]::Round($ppuSavings * 12, 2)
                $rec = [Recommendation]::new()
                $rec.Tag = 'PBI_OVERLAP'
                # RC7 ordinal 61: the old hedge ("Microsoft permits PPU + Pro to coexist
                # intentionally via the PPU add-on billing model") is inapplicable to this
                # path -- $ppuLiterals matches only the FULL PPU SKU, never the distinct
                # PBI_PREMIUM_PER_USER_ADDON literal (priced separately above, never matched
                # into $matchedPpuSku). A user reaching this branch demonstrably holds the
                # FULL PPU SKU, which has no Pro co-hold prerequisite and cannot be the
                # sanctioned add-on-billing arrangement the old hedge described.
                $rec.Text = "Has full Power BI Premium Per User ($([char]0x20AC)$($ppuPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) and already gets Power BI Pro from their base suite. Swapping to the PPU Add-On ($([char]0x20AC)$($ppuAddonPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo), which layers Premium features on top of the included Pro, may be worth considering. Note: this account holds the full Premium Per User SKU, not the PPU Add-On -- if keeping both Pro and PPU features is genuinely needed, Pro + the cheaper PPU Add-On (not full PPU) is Microsoft's sanctioned way to do so; verify how this license was assigned (e.g. group-based licensing) before changing. Potential savings: $([char]0x20AC)$($ppuSavings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($ppuAnnSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
                $rec.Savings = $ppuAnnSavings; $rec.Confidence = 'Review'; $rec.Tier = 2
                # Single-claimant metadata: name the PPU whose delta this path claims
                # so later scenarios can defer SKU-precisely (mirrors 095's plumbing).
                $rec.Metadata = @{ FlaggedSkus = [string[]]@($matchedPpuSku) }
                $results.Add($rec)
            }
        }

        # Path 3: PPU + Pro overlap - PPU is superset of Pro.
        # Single-claimant rule: skip when 070 already flagged the standalone Pro as
        # duplicate-of-suite (FlaggedSkus metadata) -- e.g. an E5 + PPU + Pro user
        # would otherwise have the same Pro cost claimed twice. Also defer when 095
        # already claimed the Pro as zero-activity shelfware -- belt-and-braces: today
        # 095's generic branch and this Path 3 are keyed off the same INACTIVE_ADDON
        # gate that covers the PPU ($_ppuClaimedByShelfware above), but the euros
        # claimed here are the Pro's, not the PPU's, so guard the Pro SKU explicitly
        # in case that data relationship ever drifts.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        $_proClaimedByDup = $hasPbiPro -and (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW', 'INACTIVE_ADDON', 'NON_HUMAN_ADDON', 'NON_HUMAN_PREMIUM') -Sku $proSku175 -HoldSafe)
        # -not $pbiZeroEventsComplete175: B4, see the predicate's own note above.
        if ($hasPbiPPU -and $hasPbiPro -and -not $_proClaimedByDup -and -not $_ppuClaimedByShelfware -and -not $pbiZeroEventsComplete175 -and -not $legacyReplacementBooked175 -and -not $forwardingReclaimBooked175 -and -not $guestReviewBooked175 -and -not $sharedMailboxBooked175) {
            $pbiProCost = [math]::Round((Get-SkuMonthlyPrice $proSku175) * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'PBI_OVERLAP'
            # RC7 ordinal 61: same fix as Path 2 above -- this branch also only ever matches
            # the FULL PPU SKU (never the distinct PBI_PREMIUM_PER_USER_ADDON), so the old
            # "coexist via the PPU add-on billing model" hedge described a scenario the SKU
            # evidence had already ruled out for this population.
            $rec.Text = "User has both $(Resolve-SkuFriendlyName $matchedPpuSku) and $(Resolve-SkuFriendlyName $proSku175). Premium Per User is a superset of Pro, so the separate Pro license appears removable. Note: this account holds the full Premium Per User SKU, not the PPU Add-On -- Microsoft's sanctioned way to keep both Pro and PPU features is Pro + the cheaper PPU Add-On, not the full PPU held here; verify how this license was assigned (e.g. group-based licensing) before removing. Annual savings if independent: $([char]0x20AC)$($pbiProCost.ToString('N2', [cultureinfo]::InvariantCulture))"
            $rec.Savings = $pbiProCost; $rec.Confidence = 'Review'; $rec.Tier = 2
            # Single-claimant metadata: this path claims the standalone Pro's cost --
            # 240-PowerBIProWaste defers SKU-precisely on this (was tag-level before).
            $rec.Metadata = @{ FlaggedSkus = [string[]]@($proSku175) }
            $results.Add($rec)
        }

        # Path 4 (PR2): PPU holder in a tenant with Premium/Fabric capacity, when no
        # other path applies. Verified against Microsoft Learn (2026-07-04): on P-SKUs
        # or Fabric F64+ capacity, report viewers consume with the FREE license and
        # authors need only Pro -- per-user PPU is required only for PPU-type
        # workspaces and PPU-only features. Role and workspace types are unknowable
        # from SKU data alone, so this mirrors Path 1: savings=0, Review (the same
        # epistemic situation must not carry savings -- see AI_OVERLAP_REVIEW
        # precedent). Fires only when Paths 1-3 stayed silent: with an overlap rec
        # already emitted, a third PBI segment is noise, not signal.
        # B1 (2026-09-03): this path's whole content is "role and workspace types are
        # unknowable from SKU data alone, so consider whether this user's workspaces justify
        # PPU". 178-PowerBiPpuActivityReview answers exactly that question from the measured
        # activity log -- which workspaces the account used and whether any is a Premium Per
        # User workspace -- so when the token is present this SKU-only review would only
        # duplicate it with weaker evidence. Same reasoning as Path 1 above, same token read.
        if ($hasPbiPPU -and $hasPbiPremiumCapacity -and -not $_ppuClaimedByShelfware -and -not $pbiActivityMeasured175 -and -not $legacyReplacementBooked175 -and -not $forwardingReclaimBooked175 -and -not $guestReviewBooked175 -and -not $sharedMailboxBooked175 -and $results.Count -eq 0) {
            $ppuMonthly = Get-SkuMonthlyPrice $matchedPpuSku
            $ppuAnnual = [math]::Round($ppuMonthly * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'PBI_REVIEW'
            # RC6 ord 4: "Fabric" was previously unsubstantiable -- Fabric F-SKU capacity is
            # an Azure resource and never appears in subscribedSkus, so no code path here can
            # legitimately claim to have detected it. Reworded to what was actually verified
            # (a genuine Power BI Premium capacity SKU) with Fabric named only as a possible
            # additional signal the reader should check elsewhere.
            $rec.Text = "Tenant subscriptions include Power BI Premium capacity, and this user holds Premium Per User ($([char]0x20AC)$($ppuMonthly.ToString('N2', [cultureinfo]::InvariantCulture))/mo). On capacity-backed workspaces, viewers can consume with the Free license and authors need only Pro -- per-user PPU is required only for PPU-type workspaces and PPU-only features. If the tenant also has Fabric F64+ capacity (an Azure resource not visible in M365 license data), the same principle likely applies -- verify in the Fabric admin portal. Consider whether this user's workspaces justify PPU. Caution: content in PPU workspaces requires PPU for ALL its consumers and must be migrated to capacity before mixing license types, and free viewers need both the report and its semantic model hosted on capacity. Annual cost: $([char]0x20AC)$($ppuAnnual.ToString('N2', [cultureinfo]::InvariantCulture))."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
