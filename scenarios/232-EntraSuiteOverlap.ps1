# 232-EntraSuiteOverlap.ps1 - Entra Suite / Intune Suite / Governance overlap detection
# Source: M365-LOA.ps1 lines 5606-5648
# Detects: standalone Entra Governance redundant with Entra Suite,
#          Entra P2+Governance -> Entra Suite consolidation, Intune Suite overlap
@{
    Tag = 'ENTRA_SUITE_OVERLAP'; Category = 'Entra Suite Overlap'; Tier = 2; Confidence = 'High'; Priority = 232
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer to 010 when it claimed this account for license removal (not SHARED_MAILBOX_HOLD).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Defer to 050-NoActivity (Priority 50): a user already flagged for FULL license
        # removal (zero workload activity) must not also get a partial overlap-removal rec.
        # Audit finding 31: a card 050 held over recent Copilot use is no reason to stand down; this saving reads licenses, not use.
        if (Test-LoaIdleCardPresent $priorResults) { return $null }
        # Task D2 (2026-07-20 deep review Slice 2): a full-cost Tier-1 removal (030/040)
        # already claims the user's entire AnnualCost, so a partial overlap-removal rec on
        # the same row would be contradictory.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-FullCostRemovalClaimed $priorResults -HoldSafe) { return $null }

        # GUEST_REVIEW and SHARED_MAILBOX (2026-09-03 same-seat sweep, fix round): two
        # whole-account removal claims this chain cannot see. 125-GuestReview books the
        # guest's residual stack but runs at Priority 125, ahead of this scenario's 232, so
        # neither its Get-PriorClaimedSkus netting nor a tag above can reach here;
        # 020-SharedMailbox removes the licence on both its safe-removal (Tier 1) and
        # MDO-netted (Tier 2) arms. Either way the Entra or Intune Suite licence this card
        # consolidates sits inside a stack another card removes -- measured at EUR 104.40
        # beside a EUR 836.88 shared-mailbox removal, and EUR 58.08 beside a EUR 140.88 guest
        # reclaim. The guest half is also a regression of the 050 hand-off: on a MEMBER the
        # NO_ACTIVITY term above suppresses this card, and guests no longer reach 050 at all.
        #
        # NON_HUMAN_PREMIUM (2026-09-06) is the third, on the seat 020 RETAINS rather than
        # removes: an enabled shared mailbox too big for 020 to unlicense (or with an active
        # archive) keeps its licence at Savings 0, and 025-NonHumanPremium then books a
        # whole-account downgrade to Exchange Online Plan 2 whose figure is the whole priced
        # stack less Plan 2. Checks 1, 2 and 3 are all the same class against that figure --
        # every priced licence on the seat is inside it, so the Entra or Intune Suite this
        # card consolidates is too. Measured: INTUNE_SUITE_OVERLAP 104.40 beside 025 on
        # Microsoft 365 E5 plus Intune Suite. 070 has carried this defer since PR #151
        # (BF-015), which is why nobody writes the DUPLICATE stamp on that seat.
        #
        # A1/B2 (owner-accepted 2026-09-06): this is a SCENARIO-LEVEL return, so the two
        # Savings-0 REVIEW arms go with it -- Check 3's E3/EMS arm ("review whether
        # Endpoint Privilege Management, Cloud PKI, Enterprise Application Management and
        # Tunnel for MAM are in active use") and Check 2's own zero fork. The
        # double-booking argument above does not cover a card that books nothing, so the
        # justification is the SAME judgement the owner accepted for 230's disabled-plan
        # review card: the add-on leaves with the stack 025 replaces, so whether its
        # remaining unique capabilities are in use is no longer a question anyone has to
        # answer. Both losses are disclosed in the release note and pinned by a test, so a
        # future change to either is deliberate.
        #
        # LANDMINE, recorded rather than fixed (A3): this term is TAG-WIDE, while Checks 1
        # and 3 can price off an internal SHORT-FORM fallback row when the held long-form
        # spelling has none. 025 stamps and prices only SKUs whose own
        # Get-SkuMonthlyPrice is above zero, so on a seat holding an unpriced long-form
        # spelling 025's figure would NOT contain that licence and this stand-down would be
        # wrong. Unreachable while M365SkuPricing.csv prices both spellings of
        # ENTRA_ID_GOVERNANCE and INTUNE_SUITE (no other governance spelling has a fallback:
        # without a price it books nothing here either). If it ever bites, make those two checks
        # SKU-precise against 025's stamp the way 230's per-SKU guard already is.
        #
        # ALL THREE SAVINGS-AWARE, the 070/BF-015 idiom, and each has a real Savings-0 arm
        # that must stay live: 020's HOLD/RETAIN keys keep the licence, 125's free-SKU and
        # unpriced-dependency arms book nothing, and 025's zero arms (an unpriced Plan 2
        # target, an unpriced premium SOURCE, or a stack no dearer than Plan 2) claim
        # nothing. So 025's containment is CONDITIONAL rather than unconditional: it books
        # only when the suite it replaces is priced (its unpriced-source arm claims nothing).
        #
        # Placed here, ahead of all three checks: Checks 1 and 2 are mutually exclusive on
        # $hasEntraSuite and Check 3 appends after the loop, so an early return is safe and
        # the later ENTRA_BUNDLE tag mutation is unaffected.
        foreach ($claimTag232 in 'GUEST_REVIEW', 'SHARED_MAILBOX', 'NON_HUMAN_PREMIUM') {
            if (-not $priorResults.ContainsKey($claimTag232)) { continue }
            if (@($priorResults[$claimTag232] | Where-Object { $_.Savings -gt 0 }).Count -gt 0) { return $null }
        }
        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up; 36 measured seats):
        # 130 books this whole stack against one Exchange plan, every Entra and Intune licence on
        # it included, so all three checks below would book euros that replacement already
        # counts. Savings-aware; same placement rule as the loop above.
        if (Test-LegacyServiceReplacementBooked $priorResults) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135's Mail
        # Contact conversion frees this whole stack, every Entra and Intune licence on it included,
        # so all three checks below would book euros the conversion already counts. Savings-aware;
        # same placement rule.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-ForwardingReclaimBooked $priorResults -HoldSafe) { return $null }

        # ROOM_EQUIPMENT (2026-12-31, seat sweep): 160 puts the licenses on a room or equipment account
        # forward for removal, books them in full and stamps each one it priced. A governance license or
        # an Entra ID P2 it names is not booked again by Checks 1 and 2, nor an Intune Suite by Check 3 (measured: 73.20 beside 160's
        # 182.28 on an account costing 182.28). Same reader as 180 and 250. SAVINGS-AWARE: a room card at
        # 0 keeps the license, so the overlap stays live. Read per license, not as a return: a license
        # 160 left out of its figure keeps its card.
        $roomClaimedSkus232 = if ($priorResults.ContainsKey('ROOM_EQUIPMENT')) {
            @($priorResults['ROOM_EQUIPMENT'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # Detect Entra-related SKUs. Real Graph skuPartNumbers are the long-form
        # 'Microsoft_Entra_Suite' / 'Microsoft_Entra_ID_Governance' / 'Microsoft_Intune_Suite'
        # (see M365SkuData.json friendlyNames + suiteIncludes); the short-form 'ENTRA_SUITE' /
        # 'ENTRA_ID_GOVERNANCE' / 'INTUNE_SUITE' tokens are the internal keys those long-form
        # SKUs expand into via suiteIncludes, surfaced on ctx.EffectiveSkuSet by UserContext.
        # Check both EffectiveSkuSet (post-suite-expansion) and raw SkuList (covers either the
        # short-form appearing directly, or EffectiveSkuSet not being populated) so this fires
        # on live tenant data instead of only on invented literals.
        #
        # Register item 24 (owner, 2026-12-30): every spelling of both products is read, from the
        # shared lists plus the long forms those lists do not hold. Membership is held OR canonical;
        # the price, the name and the FlaggedSkus stamp stay on the HELD spelling.
        $skuData232 = if ($tenant.SkuData) { $tenant.SkuData } else { @{} }
        $entraSuiteSkus232 = @('Microsoft_Entra_Suite') + $(if ($skuData232.ContainsKey('EntraSuiteSkus')) { $skuData232.EntraSuiteSkus } else { @('ENTRA_SUITE', 'ENTRA_SUITE_FLW') })
        $entraGovSkus232 = @('Microsoft_Entra_ID_Governance') + $(if ($skuData232.ContainsKey('EntraGovSkus')) { $skuData232.EntraGovSkus } else {
            @('ENTRA_ID_GOVERNANCE', 'ENTRA_ID_GOVERNANCE_P2', 'ENTRA_ID_GOVERNANCE_FLW', 'ENTRA_ID_GOVERNANCE_P2_FLW') })
        # The two spellings of the full product. They sort first and keep the name the card has always used.
        $standardGovSkus232 = @('ENTRA_ID_GOVERNANCE', 'Microsoft_Entra_ID_Governance')
        # The governance step-ups. Microsoft Learn (Entra ID Governance licensing fundamentals): they
        # require a product with Entra ID P2. The full and the Frontline license need only P1 or P2.
        $govStepUpSkus232 = @('ENTRA_ID_GOVERNANCE_P2', 'ENTRA_ID_GOVERNANCE_P2_FLW')

        $heldSuiteSkus = @($ctx.SkuList | Where-Object { $_ -in $entraSuiteSkus232 -or (Resolve-SkuCanonicalBase -Sku $_ -SkuData $skuData232) -in $entraSuiteSkus232 })
        # The effective set also covers the Suite Step-Up, whose suiteIncludes row carries ENTRA_SUITE.
        $inclusiveSuite = $ctx.EffectiveSkuSet -and $ctx.EffectiveSkuSet.Contains('ENTRA_SUITE')
        $hasEntraSuite = $inclusiveSuite -or $heldSuiteSkus.Count -gt 0

        # Governance is read from the raw SkuList only. EffectiveSkuSet already contains
        # ENTRA_ID_GOVERNANCE for Suite holders via suiteIncludes expansion (see M365SkuData.json), so
        # it is true for a user who only ever bought Suite, while Check 1 flags a redundant DUAL
        # purchase and Check 2 prices a license the user holds.
        #
        # BF-081: keep the HELD spelling rather than a bare boolean. Both the price lookup and the
        # single-claimant guard below need to know WHICH partnumber this user actually holds --
        # 070-DuplicateDetection stamps Metadata.FlaggedSkus with the held spelling, so a guard
        # hardcoded to the short form would silently miss every other holder.
        $heldGov232 = @($ctx.SkuList | ForEach-Object {
            $base = if ($_ -in $entraGovSkus232) { $_ } else { Resolve-SkuCanonicalBase -Sku $_ -SkuData $skuData232 }
            if ($base -in $entraGovSkus232) {
                $isStandard = $base -in $standardGovSkus232
                [PSCustomObject]@{
                    Sku = $_; IsStandard = $isStandard; NeedsP2 = $base -in $govStepUpSkus232
                    Name = if ($isStandard) { 'Entra ID Governance' } else { Resolve-SkuFriendlyName $_ }
                }
            }
        } | Sort-Object -Property @{ Expression = 'IsStandard'; Descending = $true } -Stable)
        $hasEntraP2 = @($ctx.SkuList | Where-Object { $_ -eq 'AAD_PREMIUM_P2' }).Count -gt 0
        $hasIntuneSuite = ($ctx.EffectiveSkuSet -and $ctx.EffectiveSkuSet.Contains('INTUNE_SUITE')) -or
            @($ctx.SkuList | Where-Object { $_ -in @('INTUNE_SUITE', 'Microsoft_Intune_Suite') -or $_ -match '^INTUNE_SUITE' }).Count -gt 0

        # Check 1: Entra Governance + Entra Suite = redundant (Suite includes Governance)
        #
        # BF-081 (same-seat class b): 070-DuplicateDetection (Priority 70, runs first) already
        # covers part of these pairs -- ENTRA_SUITE's suiteIncludes carries ENTRA_ID_GOVERNANCE and
        # ENTRA_ID_GOVERNANCE_P2, so it flags the standalone license in both the short and the long
        # spelling. Both were MEASURED claiming the full EUR 73.20 while this
        # check booked the same EUR 73.20 again: EUR 146.40 against a EUR 73.20 licence, with two
        # cards giving the same advice. So each held governance license is asked about on its own
        # (Test-SkuClaimedByPrior on the HELD spelling): one 070 claimed is left to 070, and a 070
        # claim on some other redundant licence leaves this finding intact.
        # The amount is the governance license alone. No Entra ID P2 beside the suite is claimed here.
        if ($hasEntraSuite) {
            $suiteName232 = if ($inclusiveSuite -or @($heldSuiteSkus | Where-Object { $_ -in @('ENTRA_SUITE', 'Microsoft_Entra_Suite') }).Count -gt 0) { 'Entra Suite' } else { Resolve-SkuFriendlyName $heldSuiteSkus[0] }
            foreach ($gov in $heldGov232) {
                # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
                if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $gov.Sku -HoldSafe) { continue }
                if ($roomClaimedSkus232 -contains $gov.Sku) { continue }
                # Price off the HELD partnumber. Only the two spellings of the full product share a
                # price: the other products cost less, so borrowing its row would overstate them.
                $govMonthly = Get-SkuMonthlyPrice $gov.Sku
                if ($govMonthly -le 0 -and $gov.IsStandard) { $govMonthly = Get-SkuMonthlyPrice "ENTRA_ID_GOVERNANCE" }
                $govAnnual = [math]::Round($govMonthly * 12, 2)
                $rec = [Recommendation]::new()
                $rec.Tag = 'ENTRA_SUITE_OVERLAP'; $rec.Tier = 2
                if ($govAnnual -gt 0) {
                    $rec.Text = "User has both $suiteName232 and standalone $($gov.Name). Entra Suite natively includes Governance -- the standalone license is redundant. Annual overlap cost: $([char]0x20AC)$($govAnnual.ToString('N2', [cultureinfo]::InvariantCulture))"
                    $rec.Savings = $govAnnual; $rec.Confidence = 'High'
                    # Producer contract (cross-cutting rule): a scenario that prices ONE named SKU
                    # out of the user's stack must say which, so later single-claimant guards can
                    # be SKU-precise about it instead of keying on this scenario's tag.
                    $rec.Metadata = @{ FlaggedSkus = [string[]]@($gov.Sku) }
                } else {
                    # No price: say so, book nothing and stamp nothing. Priority 282 keeps a card at
                    # zero from heading a row over a card with an amount.
                    $rec.Text = "User has both $suiteName232 and standalone $($gov.Name). Entra Suite natively includes Governance, so the standalone license may be redundant. No price is known for it, so no savings are counted here."
                    $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Priority = 282
                }
                $results.Add($rec)
            }
        }

        # BF-130: the 200 ENTRA_P2_DOWNGRADE claim is read BEFORE Check 2 builds its text so
        # the savings figure is rendered in the booking voice only when it is booked. The
        # post-hoc loop below still zeroes/demotes and appends the disclosure; this flag only
        # decides the VOICE of the figure ("Potential savings:" vs "would otherwise save
        # about"), the same switch PR #168 applied to 195's FRANKENSTEIN_BUNDLE and 210's
        # REDUNDANT_ARCHIVE -- a booked-sounding amount one sentence before "no savings are
        # counted here" read as a contradiction to both reviewers.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        $p2DowngradeClaimed232 = Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('ENTRA_P2_DOWNGRADE') -Sku 'AAD_PREMIUM_P2' -HoldSafe
        # Lane C, C-Unknown (owner 2026-11-07, "232 fallback closed"): when 200 withheld its downgrade of this account's Entra ID P2 because the governance
        # evidence was left open (its card carries Metadata.GovernanceUnresolved and no stamp), Check 2's consolidation of that same Entra ID P2 rests on the
        # same unresolved evidence: it follows 200 -- Savings 0, Review, the gap disclosed -- so withdrawing 200's claim can never move the unsupported saving
        # into this card. Read here, before Check 2 builds its text, so the figure is worded in the conditional voice from the start (the BF-130 rule). Checks 1
        # and 3 have an independent justification and are untouched.
        $govUnresolved232 = $false
        if ($priorResults -and $priorResults.ContainsKey('ENTRA_P2_DOWNGRADE')) {
            foreach ($prior232 in @($priorResults['ENTRA_P2_DOWNGRADE'])) {
                if ($null -eq $prior232 -or $null -eq $prior232.PSObject.Properties['Metadata']) { continue }
                $meta232 = $prior232.Metadata
                if ($meta232 -is [System.Collections.IDictionary] -and ([System.Collections.IDictionary]$meta232).Contains('GovernanceUnresolved') -and $meta232['GovernanceUnresolved'] -eq $true) { $govUnresolved232 = $true }
            }
        }
        $conditionalVoice232 = $p2DowngradeClaimed232 -or $govUnresolved232
        # Check 2: Entra P2 + Governance without Suite -> consolidate.
        # Microsoft Entra Suite requires a Microsoft Entra ID P1 subscription as its base
        # (docs: /office365/servicedescriptions/azure-active-directory#microsoft-entra-suite,
        # /entra/fundamentals/licensing#microsoft-entra-licensing-options). Standalone
        # AAD_PREMIUM_P2 already carries the P1 service plan (P2 is a superset of P1), so if
        # the user's ONLY P1-or-higher source is that P2 SKU, swapping it for standalone
        # Entra Suite would drop the tenant's required P1 base for this user. Guard: check
        # whether any OTHER SkuList entry besides AAD_PREMIUM_P2 already provides Entra ID
        # P1 or P2 (E3, Business Premium, EMS, etc.) before recommending the bare Suite swap.
        # Single-claimant: 230-DefenderOverlap (Priority 230) claims the standalone P2's
        # full cost when a held suite already bundles Entra P2 (FlaggedSkus names it).
        # The consolidation rec below would claim overlapping euros AND give
        # contradictory advice (buy Entra Suite vs remove the redundant P2).
        # 070-DuplicateDetection (Priority 70) claims the same standalone P2 the same way -- its
        # Pass 1 flags AAD_PREMIUM_P2 whenever a held suite's own suiteIncludes row carries it (every
        # E5-family, EMS E5, Defender Suite and F5 Security spelling) and stamps it on DUPLICATE /
        # DUPLICATE_REVIEW with Savings > 0 by construction (070:90 skips unpriced SKUs). 230's own
        # per-add-on loop has deferred to that stamp since PR #24 (230:241), so on these seats 230
        # emits nothing, 200 skips (Test-SkuBundlesEntraP2), and the DEFENDER_OVERLAP term alone was
        # reading "not claimed": measured 109.68 (070) + 58.08 (this card) on one 109.68 license,
        # identical on every priced P2-bundling spelling. Same idiom as the 230 term, NOT the 200
        # zero-and-demote below: once the standalone P2 is removed the residual Entra spend is
        # Governance alone at 6.10/mo, and the Entra Suite at 10.40/mo is a cost increase, so there is
        # nothing left to consolidate. SKU-precise on purpose: a 070 claim on some OTHER redundant
        # license (an Entra ID P1 under Microsoft 365 E3, say) leaves this consolidation live.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        # A held governance step-up requires that Entra ID P2, so on such a seat the P2 is not offered
        # for consolidation at all: acting on it would leave the step-up without its prerequisite.
        # With a full and a Frontline license both held, the full one is priced (it sorts first).
        $bundleGov232 = $heldGov232 | Select-Object -First 1
        $stepUpNeedsP2 = @($heldGov232 | Where-Object { $_.NeedsP2 }).Count -gt 0
        # Once 160 removes the P2 or the governance license there is nothing left to consolidate.
        $roomClaimedPair232 = $roomClaimedSkus232 -contains 'AAD_PREMIUM_P2' -or ($bundleGov232 -and $roomClaimedSkus232 -contains $bundleGov232.Sku)
        # Register item 74: a booked move of the suite (080 runs before this card) withdrew 070's claim on the Entra ID P2, which then stays as the account's Entra ID P1. The suite that
        # $otherP1Skus would count as the other P1 source is the one that goes, so the P2 is not offered for the swap to the bare Entra Suite, as before.
        $p2KeptWithMove232 = Test-SkuKeptWithMovedPlan -PriorResults $priorResults -Sku 'AAD_PREMIUM_P2'
        if ($hasEntraP2 -and $bundleGov232 -and -not $stepUpNeedsP2 -and -not $roomClaimedPair232 -and -not $hasEntraSuite -and -not $p2KeptWithMove232 -and
            -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DEFENDER_OVERLAP', 'DUPLICATE', 'DUPLICATE_REVIEW') -Sku 'AAD_PREMIUM_P2' -HoldSafe)) {
            $otherP1Skus = @($ctx.SkuList | Where-Object {
                $_ -ne 'AAD_PREMIUM_P2' -and (Get-PlanCapabilities $_) -and
                (Get-PlanCapabilities $_).EntraIdTier -in @('P1', 'P2')
            })
            $hasOtherP1Source = $otherP1Skus.Count -gt 0

            $p2Price = Get-SkuMonthlyPrice "AAD_PREMIUM_P2"
            $govPrice = Get-SkuMonthlyPrice $bundleGov232.Sku
            if ($govPrice -le 0 -and $bundleGov232.IsStandard) { $govPrice = Get-SkuMonthlyPrice "ENTRA_ID_GOVERNANCE" }
            $combinedCost = $p2Price + $govPrice

            if ($hasOtherP1Source) {
                # P1 base is covered elsewhere -- the bare Suite consolidation is safe.
                $suitePrice = Get-SkuMonthlyPrice "ENTRA_SUITE"
                if ($suitePrice -gt 0 -and $combinedCost -gt $suitePrice) {
                    $savings = [math]::Round(($combinedCost - $suitePrice) * 12, 2)
                    $figureSentence232 = if ($conditionalVoice232) { " Consolidating would otherwise save about $([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/yr." } else { " Potential savings: $([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/yr." }
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'ENTRA_BUNDLE'
                    $rec.Text = "Entra ID P2 ($([char]0x20AC)$($p2Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) + $($bundleGov232.Name) ($([char]0x20AC)$($govPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) = $([char]0x20AC)$($combinedCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo. Consolidating into Entra Suite ($([char]0x20AC)$($suitePrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) -- which includes Entra ID Governance, Entra ID Protection, Entra Internet Access and Entra Private Access -- is an option.$figureSentence232"
                    $rec.Savings = $savings; $rec.Confidence = 'High'; $rec.Tier = 2
                    $results.Add($rec)
                }
            } else {
                # This standalone P2 is the user's only Entra ID P1 source. Entra Suite
                # requires a P1 base, so the documented correct product path is the
                # Suite Step-Up add-on for Entra ID P2 (keeps the underlying P2/P1 in
                # place and layers Suite features on top) rather than the bare Suite SKU.
                $stepUpPrice = Get-SkuMonthlyPrice "Microsoft_Entra_Suite_Step_Up_for_Microsoft_Entra_ID_P2"
                # BF-034 (owner decision, Bruno 2026-08-17): the card's own text below says the
                # Step-Up "keeps the existing P2 in place", so the customer KEEPS the P2 and
                # replaces only the standalone Governance license. Both the gate and the
                # arithmetic therefore compare the Step-Up against $govPrice ALONE. Comparing
                # against $combinedCost booked the retained P2's cost as a saving (a EUR 109.68/yr
                # overstatement at today's 9.14/mo P2) and, worse, let a Step-Up priced ABOVE
                # Governance still clear the gate -- rendering positive savings at Confidence
                # High on a net cost INCREASE. ($combinedCost stays in the rec text below: it is
                # the customer's current Entra spend, which is a true statement either way.)
                # PRICED SINCE 2026-10-11 (the Step-Up 7.80, Governance 6.10): a bare P2 + Governance
                # seat gets the sign-inversion arm below -- Review / Savings 0, the Step-Up named, no
                # "Potential savings" -- because the Step-Up costs MORE than the Governance licence it
                # would replace. Before the price the 0.00 placeholder failed the -gt 0 half instead,
                # to the same card; the savings arm is reachable only if Governance is ever priced
                # above the Step-Up. -gt not -ge on both halves (drift guard in Scenarios.Tests.ps1).
                if ($stepUpPrice -gt 0 -and $govPrice -gt $stepUpPrice) {
                    $savings = [math]::Round(($govPrice - $stepUpPrice) * 12, 2)
                    $figureSentence232 = if ($conditionalVoice232) { " Consolidating would otherwise save about $([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/yr." } else { " Potential savings: $([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/yr." }
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'ENTRA_BUNDLE'
                    $rec.Text = "Entra ID P2 ($([char]0x20AC)$($p2Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) + $($bundleGov232.Name) ($([char]0x20AC)$($govPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) = $([char]0x20AC)$($combinedCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo. This is the user's only Entra ID P1 source, and Microsoft Entra Suite requires a P1 base -- the Microsoft Entra Suite Step-Up add-on for Entra ID P2 ($([char]0x20AC)$($stepUpPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) keeps the existing P2 in place and layers on Suite features (Internet Access, Private Access) without dropping the P1 prerequisite.$figureSentence232"
                    $rec.Savings = $savings; $rec.Confidence = 'High'; $rec.Tier = 2
                    $results.Add($rec)
                } else {
                    # Step-Up pricing unavailable, or the Step-Up costs the same as or more than
                    # standalone Governance (7.80 against 6.10 at the shipped prices; the -gt gate
                    # above sends an equal price here too) -- surface the prerequisite as a Review
                    # note instead of silently dropping the finding or recommending an unpriced,
                    # equal-priced or dearer swap.
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'ENTRA_BUNDLE'
                    # PR S6 (assessment-text plan, Task 7): 45-word rendered run-on -- the
                    # P1-source caveat and the Step-Up option are two facts and now read as
                    # two sentences. The zero-fork voice (BF-130/D9) lives on the OTHER
                    # branches of this file and is untouched here; this arm books nothing and
                    # quotes no figure, so no money wording moves.
                    $rec.Text = "Entra ID P2 ($([char]0x20AC)$($p2Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) + $($bundleGov232.Name) ($([char]0x20AC)$($govPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) = $([char]0x20AC)$($combinedCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo. This is the user's only Entra ID P1 source, so Microsoft Entra Suite (which requires a P1 base) is not a direct swap. Consolidating via the Microsoft Entra Suite Step-Up add-on for Entra ID P2 may be worth reviewing with current Step-Up pricing before acting."
                    $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                    $results.Add($rec)
                }
            }
        }

        # BF-016: 200-EntraP2Downgrade (Priority 200, runs first) may already have claimed
        # this same standalone AAD_PREMIUM_P2 for a P2->P1 downgrade. That is an ALTERNATIVE
        # treatment of the one license, not an independent saving -- both scenarios are
        # Tier 2, so OutputWriter summed the two deltas onto a single row (a real stack of
        # AAD_PREMIUM_P2 + ENTRA_ID_GOVERNANCE + SPE_E3 booked 32.76 + 58.08 against a
        # 182.88 Entra spend).
        #
        # Deliberately NOT the full suppression used for the DEFENDER_OVERLAP claim above:
        # that case is void by construction (230 removes the P2 outright, leaving nothing to
        # consolidate), whereas a P2->P1 DOWNGRADE leaves the Governance + P1 stack intact,
        # so Suite consolidation remains a genuine option the reader should still see. Same
        # shape as 145 <-> 195's BIZ_PREMIUM_INVERSION (PR #128): opposite-direction
        # alternatives on one seat, where the card stays visible and only the arithmetic and
        # confidence change. Consequence, accepted: the smaller of the two savings is the one
        # booked, consistent with the single-claimant convention's under-commit direction.
        #
        # BF-034 note (no behaviour change): now that the Step-Up leg's arithmetic claims only
        # the Governance license's euros, that leg no longer overlaps 200's AAD_PREMIUM_P2
        # claim at all, so this blanket demote is over-conservative rather than strictly
        # necessary for it. Deliberately left as-is -- it errs in the under-commit direction,
        # and the bare-Suite leg above (which genuinely drops the P2) still needs it.
        if ($p2DowngradeClaimed232) {
            foreach ($entraRec in $results) {
                # Check 2 is the only producer of ENTRA_BUNDLE, and it cannot co-fire with
                # Check 1 (that needs $hasEntraSuite, this needs -not $hasEntraSuite), so the
                # tag identifies exactly the recs whose euros overlap 200's claim.
                if ($entraRec.Tag -ne 'ENTRA_BUNDLE') { continue }
                $entraRec.Savings = 0
                $entraRec.Confidence = 'Review'
                $entraRec.Text += " A separate assessment already covers this Entra ID P2 license as a downgrade to Entra ID P1. The two are alternative treatments of the same license, so no savings are counted here -- review both before deciding which route fits."
            }
        }

        # Lane C: Check 2's consolidation follows 200's withheld downgrade of the same Entra ID P2 (see $govUnresolved232 above). Zeroed and demoted like the
        # BF-016 fork above, with rec Priority 282 so a zero card never becomes the headline over a booked one (the primary-category rule), and the gap the
        # governance reader names (Helpers' Get-EntraGovernanceText; never "absent"). ENTRA_BUNDLE is Check 2's only tag, so Checks 1 and 3 are untouched.
        if ($govUnresolved232) {
            $govGap232 = (Get-EntraGovernanceText -State (Get-EntraGovernanceState -Ctx $ctx -Tenant $tenant)).Gap
            if ($govGap232 -eq '') { $govGap232 = ' Whether this account depends on an Entra ID governance feature could not be assessed.' }
            foreach ($entraRec in $results) {
                if ($entraRec.Tag -ne 'ENTRA_BUNDLE') { continue }
                $entraRec.Savings = 0
                $entraRec.Confidence = 'Review'
                $entraRec.Priority = 282
                $entraRec.Text += "$govGap232 The consolidation of this Entra ID P2 is not counted here either until that can be assessed."
            }
        }

        # Check 3: Intune Suite add-on overlap, split by base suite (packaging 2026).
        # Microsoft's summer 2026 update folds Intune Plan 2 + Remote Help + Advanced
        # Analytics into M365 E3/E5 and EMS E3/E5, and additionally EPM + Cloud PKI +
        # Enterprise App Management into M365 E5 -- so next to M365 E5 the Intune Suite
        # add-on is redundant except Microsoft Tunnel for MAM (savings-bearing Medium),
        # while next to M365 E3 / EMS it still uniquely provides EPM, Cloud PKI, EAM,
        # and Tunnel (savings-0 review). O365 E3/E5 include no Intune at all -- the old
        # blanket "E3/E5" rec fired there too, which was misleading; deliberately silent.
        if ($hasIntuneSuite) {
            # Price and claim off the HELD partnumber (mirrors 095's held-literal rule);
            # fall back to the internal INTUNE_SUITE row when the long form is unpriced.
            $heldIntuneSku = @($ctx.SkuList | Where-Object { $_ -in @('INTUNE_SUITE', 'Microsoft_Intune_Suite') -or $_ -match '^INTUNE_SUITE' }) | Select-Object -First 1
            if (-not $heldIntuneSku) { $heldIntuneSku = 'INTUNE_SUITE' }
            $intSuitePrice = Get-SkuMonthlyPrice $heldIntuneSku
            if ($intSuitePrice -le 0) { $intSuitePrice = Get-SkuMonthlyPrice "INTUNE_SUITE" }
            $intSuiteAnnual = [math]::Round($intSuitePrice * 12, 2)

            # Belt-and-braces single-claimant guard: skip when an earlier scenario
            # (070 suite-covers-suite) already claimed the held Intune Suite SKU.
            # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
            $intuneSuiteClaimed = Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $heldIntuneSku -HoldSafe
            # Register item 60 (2027-01-01): a booked room card (160) that names the held Intune Suite owns it here too, as in Checks 1 and 2.
            # Measured on a room with sign-in blocked, Microsoft 365 E5 beside it: 104.40 counted twice, row 286.08 in place of 181.68.
            if ($roomClaimedSkus232 -contains $heldIntuneSku) { $intuneSuiteClaimed = $true }

            # Single canonical M365 E5-family list shared with 100-CopilotAdoption and
            # (as the M365-E5 subset of its own broader list) 230-DefenderOverlap --
            # CodeRabbit PR23 caught the prior hand-duplicated 7-entry list silently
            # missing the EEA/calling-minutes/no-audio-conf variants.
            $m365E5Suites = if ($tenant.SkuData -and $tenant.SkuData.ContainsKey('M365E5FamilySkus')) { $tenant.SkuData.M365E5FamilySkus } else {
                @('SPE_E5', 'MICROSOFT365_E5', 'SPE_E5_NOPSTNCONF', 'SPE_E5_CALLINGMINUTES',
                  'Microsoft_365_E5_(no_Teams)', 'O365_w/o_Teams_Bundle_M5', 'DEVELOPERPACK_E5',
                  'Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes',
                  'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing',
                  'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing_(500_seats_min)_HUB',
                  'Microsoft_365_E5_without_Audio_Conferencing')
            }
            # DR-020c (PR-2 Task 18): Unattended-License / HUB M3 spellings added -- each is
            # an M365 E3-family variant (SPE_E3 per planCapabilityAliases), so the 2026
            # packaging's Intune Plan 2 / Remote Help / Advanced Analytics fold-in applies to
            # them identically. Microsoft_365_E3_Extra_Features deliberately absent
            # (adversarial-review HIGH): Learn shows it is an add-on with NO Intune service
            # plan -- claiming the fold-in for it would be a false capability statement.
            $m365E3EmsSuites = @('SPE_E3', 'MICROSOFT365_E3', 'Microsoft_365_E3_(no_Teams)',
                                 'O365_w/o Teams Bundle_M3',
                                 'Microsoft_365_E3_EEA_(no_Teams)_Unattended_License',
                                 'O365_w/o Teams Bundle_M3_(500_seats_min)_HUB',
                                 'EMS', 'EMSPREMIUM')
            $onM365E5 = @($ctx.SkuList | Where-Object { $_ -in $m365E5Suites }).Count -gt 0
            $onM365E3orEms = @($ctx.SkuList | Where-Object { $_ -in $m365E3EmsSuites }).Count -gt 0

            if (-not $intuneSuiteClaimed -and $onM365E5) {
                $rec = [Recommendation]::new()
                $rec.Tag = 'INTUNE_SUITE_OVERLAP'
                $rec.Category = 'Intune Suite Overlap'
                if ($intSuiteAnnual -gt 0) {
                    $rec.Text = "Intune Suite add-on ($([char]0x20AC)$($intSuitePrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo, $([char]0x20AC)$($intSuiteAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr) assigned alongside Microsoft 365 E5, which includes Intune Plan 2, Remote Help, Advanced Analytics, Endpoint Privilege Management, Cloud PKI, and Enterprise Application Management as of Microsoft's summer 2026 packaging update. The add-on's only remaining unique capability is Microsoft Tunnel for Mobile Application Management -- review whether Tunnel for MAM is deployed for this user; if not, the add-on may be removable. Potential annual savings: $([char]0x20AC)$($intSuiteAnnual.ToString('N2', [cultureinfo]::InvariantCulture))"
                    $rec.Savings = $intSuiteAnnual; $rec.Confidence = 'Medium'; $rec.Tier = 2
                } else {
                    # Price guard: no priced row for the held partnumber -- present the
                    # same finding without a savings figure rather than claim EUR 0.00.
                    $rec.Text = "Intune Suite add-on assigned alongside Microsoft 365 E5, which includes Intune Plan 2, Remote Help, Advanced Analytics, Endpoint Privilege Management, Cloud PKI, and Enterprise Application Management as of Microsoft's summer 2026 packaging update. The add-on's only remaining unique capability is Microsoft Tunnel for Mobile Application Management -- review whether Tunnel for MAM is deployed for this user; if not, the add-on may be removable."
                    $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                }
                $rec.Metadata = @{ FlaggedSkus = [string[]]@($heldIntuneSku) }
                $results.Add($rec)
            } elseif (-not $intuneSuiteClaimed -and $onM365E3orEms) {
                $rec = [Recommendation]::new()
                $rec.Tag = 'INTUNE_SUITE_OVERLAP'
                $rec.Category = 'Intune Suite Overlap'
                # Price guard mirrors the E5 leg above: an unpriced held partnumber must
                # not render as "EUR 0.00/mo, EUR 0.00/yr".
                $priceClause = if ($intSuiteAnnual -gt 0) { "Intune Suite add-on ($([char]0x20AC)$($intSuitePrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo, $([char]0x20AC)$($intSuiteAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr)" } else { "Intune Suite add-on" }
                $rec.Text = "$priceClause assigned alongside a suite that includes Intune Plan 2, Remote Help, and Advanced Analytics as of Microsoft's summer 2026 packaging update. The add-on still uniquely provides Endpoint Privilege Management, Cloud PKI, Enterprise Application Management, and Microsoft Tunnel for MAM -- review whether those capabilities are in active use before deciding whether the add-on earns its cost."
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                $rec.Metadata = @{ FlaggedSkus = [string[]]@($heldIntuneSku) }
                $results.Add($rec)
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
