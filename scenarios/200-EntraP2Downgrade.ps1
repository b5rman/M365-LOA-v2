# 200-EntraP2Downgrade.ps1 - Standalone Entra ID P2 -> P1 downgrade
# Source: M365-LOA.ps1 lines 5537-5550
@{
    Tag = 'ENTRA_P2_DOWNGRADE'; Category = 'Entra P2 Downgrade'; Tier = 2; Confidence = 'Medium'; Priority = 200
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

        # BF-098: 160-RoomEquipment (Priority 160) owns the resource-account licence question,
        # and its advice is to REMOVE the non-room SKU entirely -- a P2 -> P1 downgrade card is
        # contradictory advice on the same seat AND a double-claim, since both are Tier 2 and
        # OutputWriter sums them (160 books the P2's FULL annual cost, this books the P2 -> P1
        # delta on top: measured +30 pct on a Rooms Pro + P2 room).
        #
        # DELIBERATELY A HARD GATE, NOT A SAVINGS-AWARE ROOM_EQUIPMENT DEFER -- class (c). A
        # room holding ONLY a standalone P2 and no Rooms SKU falls to 160's third branch, which
        # books Savings = 0 while telling the customer to remove the licence entirely; a
        # savings-aware defer would not fire there, i.e. it would fail in precisely the case
        # where the advice conflict is sharpest ("remove it" vs "keep it, cheaper"). Advice
        # void at any savings level = unconditional gate, mirroring 010:21, 030:20, 040:17 and
        # 050:20, which all hard-gate rooms for the same reason. Rooms are also reachable here
        # by construction: 010 skips them so Test-DisabledForRemoval is false, they are not
        # admins and hold no PIM, and 030/040/050 early-return on rooms so the Tier-1
        # suppression below never engages.
        #
        # Shared mailboxes are deliberately NOT gated: a shared mailbox holding a standalone P2
        # is claimed by nothing else (026's add-on list is Copilot/Visio/PBI/Project only), so
        # the downgrade there is real money and not wrong. Filed separately.
        if ($ctx.IsRoomOrEquipment) { return $null }

        $hasStandaloneP2 = $ctx.SkuList -contains "AAD_PREMIUM_P2"
        if (-not $hasStandaloneP2) { return $null }

        # Defer to 230-DefenderOverlap when another held SKU BUNDLES Entra ID P2
        # (M365 E5 family / Defender Suite / EMS E5 / F5 Security / the Firstline
        # Security and Compliance add-on): the standalone P2 is wholly redundant there,
        # so a P2->P1 downgrade is the wrong advice (the user needs neither tier
        # standalone) and would double-claim the euros 230 -- or 070, whose duplicate
        # card reads the same bundle -- books as full removal. Classification lives in
        # Helpers' Test-SkuBundlesEntraP2 (shared with 230 -- single source of truth;
        # a spelling with no Entra tier in its profile answers from its own bundle row);
        # prerequisite products (Entra Suite, Governance) deliberately do NOT count
        # as bundlers there, see the helper's doc comment.
        foreach ($heldSku in $ctx.SkuList) {
            if (Test-SkuBundlesEntraP2 $heldSku) { return $null }
        }

        # Audit finding 07: an account whose admin status this run could not confirm is not shown to be a non-admin, so the card stands down for it too.
        if ($ctx.IsAdmin -or (Test-LoaAdminStatusUnresolved -Ctx $ctx)) { return $null }
        if ($ctx.PimEligibleRoles -or $ctx.PimActiveRoles) { return $null }
        if ($ctx.RiskPolicies) { return $null }
        # Audit finding 07: a risk-based policy that names a role whose holders are not all known may apply to this account, and such a policy needs Entra ID P2.
        if (Test-LoaCaScopeUnresolved -Ctx $ctx -Risk) { return $null }

        # RC2 (finding #69): IsAdmin/PimEligibleRoles/PimActiveRoles/RiskPolicies all
        # ultimately depend on the PIM, admin-role, and CA/Risk Graph fetches in
        # EntraCollection.psm1 -- each fails closed to an empty lookup (with only a log
        # WARN) on a transient Graph error, so "not an admin, no PIM, not in CA scope" is
        # indistinguishable from "we couldn't check." Per Bruno's call: still surface the
        # downgrade (a real savings opportunity should not disappear over a data hiccup),
        # demoted to Review with a caveat naming which check(s) could not be verified --
        # Savings is NOT zeroed here (unlike the EXO-not-connected class of RC2 fixes),
        # since a failed fetch is a one-run hiccup on a signal that's independently
        # re-checked every audit run, not a structurally-unverifiable premise.
        $pimLoaded200   = if ($tenant -and $tenant.ContainsKey('PimDataLoaded'))    { $tenant.PimDataLoaded }    else { $true }
        $adminLoaded200 = if ($tenant -and $tenant.ContainsKey('AdminRolesLoaded')) { $tenant.AdminRolesLoaded } else { $true }
        $caLoaded200    = if ($tenant -and $tenant.ContainsKey('CaDataLoaded'))     { $tenant.CaDataLoaded }    else { $true }
        # Audit finding 07 (owner ruling 2026-12-18) supersedes the paragraph above for the ADMIN-ROLE read only: a failed or incomplete admin-role read
        # withholds this card, exactly as an unread role group does (the stamp Build-UserContext writes, read at the top of this block). The tenant flag is
        # read here as well so the two can never disagree. A failed PIM or Conditional Access read keeps the treatment described above.
        if (-not $adminLoaded200) { return $null }
        $entraFeatureDataAvailable = ($pimLoaded200 -and $caLoaded200)

        # BF-094: 085 (Priority 85) claims this standalone P2's euros ONLY when its E5 target
        # actually absorbs it, so the defer is SKU-PRECISE now instead of tag-wide. 085's
        # absorbed set is family-dependent (085:147-162): an M365-family target bundles the
        # whole e5AddOns list, so AAD_PREMIUM_P2 is absorbed and lands in FlaggedSkus
        # (085:289); an O365-family target (ENTERPRISEPACK -> ENTERPRISEPREMIUM) absorbs only
        # add-ons in its own SuiteIncludes, and ENTERPRISEPREMIUM carries no AAD_PREMIUM_P2 --
        # there SUITE_INVERSION fires about a DIFFERENT add-on (e.g. MCOEV) and the P2 is
        # simply unclaimed. The old blanket ContainsKey deleted that seat's only savings-
        # bearing card. Mirrors 095-Shelfware.ps1:63.
        #
        # E5_CONSOLIDATION is listed for symmetry but is INERT BY CONSTRUCTION, and it is
        # listed rather than made savings-aware for a reason worth recording: both its
        # branches (085:242, 085:293) book Savings = 0 AND 085 stamps FlaggedSkus only on the
        # savings-bearing SUITE_INVERSION branch, so it can never match here. That is also why
        # the tag was WRONG as a blanket ContainsKey: its own text says the E5 move is "not
        # cheaper" or that the delta "could not be quantified", which makes 200's downgrade a
        # live ALTERNATIVE, not void advice -- suppressing it deleted a measured EUR 32.76/yr
        # saving in favour of a card that offers none. Same reading as 026/decision D3 and
        # 070/BF-015: a prior that books 0 is a retain, not a claim.
        #
        # DUPLICATE / DUPLICATE_REVIEW (2026-10-11, the review of the trial ruling's readers; the
        # same defer 232 has carried since PR #264): 070-DuplicateDetection (Priority 70) flags a
        # standalone P2 as a duplicate of a held suite whose bundle row carries it and books the P2's
        # FULL price, stamping it on both tags (Savings > 0 by construction: 070 skips unpriced
        # SKUs). A P2 -> P1 downgrade of a licence another card removes books the same euros again:
        # 142.44 on a 109.68 licence on Entra Suite + standalone P2, a double claim master already
        # books (no seat-sweep stack held the Entra Suite, so none saw it). The Entra Suite is a
        # prerequisite product that Test-SkuBundlesEntraP2 deliberately does not count as a bundler,
        # which is why this card reaches such a seat at all. SKU-precise on purpose: a 070 claim on
        # some OTHER licence (an Entra ID P1 under Microsoft 365 E3, say) leaves the downgrade live.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-SkuClaimedByPrior -PriorResults $priorResults `
                -Tags @('SUITE_INVERSION', 'E5_CONSOLIDATION', 'DUPLICATE', 'DUPLICATE_REVIEW') -Sku 'AAD_PREMIUM_P2' -HoldSafe) { return $null }

        # Lane C (owner decisions 2026-11-02 and 2026-11-07): the Graph governance evidence -- PIM for Groups, PIM activation approvers, access reviews,
        # access packages -- for THIS account (Helpers' Get-EntraGovernanceState). NotRun (the collector has not run) keeps every figure, confidence and
        # sentence of this card exactly as before (evidence first): Get-EntraGovernanceText answers '' for every sentence then.
        $gov200 = Get-EntraGovernanceState -Ctx $ctx -Tenant $tenant
        $govText200 = Get-EntraGovernanceText -State $gov200
        $govOpen200 = $gov200.State -in @('Present', 'Unknown')
        # Zero-savings governance cards carry rec Priority 282 (the Savings-0 informational slot above 281 OVERLAPPING, 150's precedent), so the
        # primary-category rule (Get-WinningRecommendation, lowest Priority wins) never makes one the headline over a card that books money; the scenario
        # order is unchanged and 200 still runs before 232.
        $govCardPriority200 = 282

        # The whole-account route rule (Test-WholeAccountRouteBooked; tests/InformationalBesideRoute.Tests.ps1): beside a booked whole-account route the
        # downgrade ADVICE stands down (the stand-downs below), but a governance dependency -- established, or left open by an unfinished read -- is a RISK of
        # that route (removing the account's licences removes the Entra ID P2 the dependency needs), so it stays as a Savings-0 caveat. Absent and NotRun
        # keep today's silence.
        if ($govOpen200 -and (Test-WholeAccountRouteBooked $priorResults)) {
            $caveat200 = [Recommendation]::new()
            $caveatBody200 = if ($gov200.State -eq 'Present') {
                "$($govText200.Use) Microsoft licensing requires Entra ID P2 or Microsoft Entra ID Governance for that use, so review it before the license is removed."
            } else {
                "$($govText200.Gap) Review that before the license is removed."
            }
            $caveat200.Text = "Another assessment books removing this account's licenses, the standalone Entra ID P2 included.$caveatBody200$($govText200.Azure)"
            $caveat200.Savings = 0; $caveat200.Tier = 2; $caveat200.Confidence = 'Review'; $caveat200.Priority = $govCardPriority200
            # Under Unknown the caveat is 200's withheld downgrade, so it carries the marker 232 follows: Test-WholeAccountRouteBooked reads a hold-blocked
            # removal as a route (default readings), while 232 reads it hold-safe and stays live beside it, and without the marker its consolidation of this
            # same Entra ID P2 would book on the unresolved evidence (Fable review F1).
            if ($gov200.State -eq 'Unknown') { $caveat200.Metadata = @{ GovernanceUnresolved = $true } }
            if ($tenant -and $tenant['IncludeAssessmentText']) { $caveat200.Metadata.Presentation = @{ Governance=$gov200.State } }
            return $caveat200
        }

        # Governance P2 REQUIRES Entra ID P2 (plan-comparison PDF footnote 14). Reaching
        # this point means no other held SKU bundles P2, so this standalone P2 is the
        # prerequisite base -- a P2->P1 downgrade would break the license chain.
        #
        # The Entra Suite Step-Up add-on for Entra ID P2 is the same shape: it is bought on top of
        # Entra ID P2 (Microsoft Entra Product Terms, license prerequisites -- P1 does not qualify),
        # so on P2 + Step-Up this card proposed P2 -> P1 at 32.76/yr, Medium, and would have broken
        # the chain. The bare Entra Suite (ENTRA_SUITE) needs Entra ID P1 only and stays OFF this
        # list: a downgrade to P1 leaves its prerequisite intact. The gap pre-dates the Step-Up's price
        # (the card proposed the downgrade on this pair all along); the seat-sweep stack added with
        # the price (2026-10-11, 7.80) is what made it visible.
        #
        # Register item 61: the Frontline step-up (ENTRA_ID_GOVERNANCE_P2_FLW) needs a product with Entra ID P2 too
        # (Microsoft Learn, Entra ID Governance licensing fundamentals). The full and the Frontline governance
        # licenses accept P1 or P2, so this stays a list of step-ups and not SkuData.EntraGovSkus, which holds all four.
        #
        # Read after the caveat above, never before it: a booked removal takes the Entra ID P2 away from a governance dependency whatever
        # else needs it, so the risk stays. From here on the card proposes or weighs the downgrade, which is void beside a step-up.
        if (@($ctx.SkuList | Where-Object { $_ -in @('ENTRA_ID_GOVERNANCE_P2', 'ENTRA_ID_GOVERNANCE_P2_FLW', 'Microsoft_Entra_ID_Governance_P2', 'Microsoft_Entra_Suite_Step_Up_for_Microsoft_Entra_ID_P2') }).Count -gt 0) { return $null }

        # Suppress when a Tier-1 removal/dormancy rec already covers this user -- a P2->P1
        # downgrade on a license being recommended for removal is contradictory noise.
        # Matches the standard suppression set used by peer right-sizers.
        #
        # SHARED_MBX_CANDIDATE joins the chain via Test-SharedMbxConversionClaimed
        # (2026-09-03 same-seat sweep, 6 measured seats): 040/030 emit it INSTEAD OF the
        # DORMANT / NEVER_SIGNED_IN parents named here, so a mailbox already booked for
        # conversion to an unlicensed shared mailbox also received this downgrade. The
        # helper's SAVINGS-AWARE default applies: a hedged candidate books nothing and leaves
        # this downgrade live -- see its docstring.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if ((Test-DormancyRemovalPresent $priorResults -HoldSafe) -or
            (Test-LoaIdleCardPresent $priorResults) -or   # finding 31: one held over recent Copilot use does not count
            (Test-SharedMbxConversionClaimed $priorResults) -or
            $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }

        # SHARED_MAILBOX (2026-09-03 same-seat sweep, 4 measured seats) and GUEST_REVIEW
        # (2 seats): two more whole-account removal claims on this seat that the dormancy
        # keys above cannot see. 020-SharedMailbox removes the licence on both its
        # safe-removal (Tier 1) and MDO-netted (Tier 2) arms; 125-GuestReview books the
        # guest's residual stack but runs BEFORE this scenario, so it can neither net this
        # figure out of its own nor defer to it. Either way the standalone Entra ID P2 this
        # card would downgrade is inside a stack another card removes.
        #
        # NON_HUMAN_PREMIUM (2026-09-06) is the third, and it is the seat 020's own RETAIN
        # arm hands on rather than removes: on an enabled shared mailbox too big for 020 to
        # unlicense (or with an active archive) 025-NonHumanPremium books a whole-account
        # downgrade to Exchange Online Plan 2, and its figure is the whole priced stack less
        # Plan 2 -- so the standalone Entra ID P2 this card would downgrade is inside it.
        # Measured: 32.76 beside 025 on an oversize shared mailbox holding Microsoft 365 E3
        # plus standalone Entra ID P2. The same class as 230-DefenderOverlap's and 232's own
        # 2026-09-06 stand-downs, and 070 already carried it (PR #151, BF-015).
        #
        # ALL THREE SAVINGS-AWARE, the 070/BF-015 idiom -- and each has a real Savings-0 arm
        # that must stay live: 020's HOLD/RETAIN keys keep the licence (a P2 downgrade on a
        # retained mailbox is still real), 125's unpriced-dependency arm books 0 at
        # Review because it could not quantify the alternative stack, and 025's zero arms
        # (an unpriced Plan 2 target, an unpriced premium SOURCE, or a stack no dearer than
        # Plan 2) book nothing and leave this downgrade live. So 025's containment is
        # CONDITIONAL rather than unconditional: it books only when the suite it replaces is
        # priced (its unpriced-source arm claims nothing), and on an unpriced-suite seat the
        # standalone P2 this card downgrades is worth more than 025's whole figure would be.
        foreach ($claimTag200 in 'SHARED_MAILBOX', 'GUEST_REVIEW', 'NON_HUMAN_PREMIUM') {
            if (-not $priorResults.ContainsKey($claimTag200)) { continue }
            if (@($priorResults[$claimTag200] | Where-Object { $_.Savings -gt 0 }).Count -gt 0) { return $null }
        }
        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up; 108 measured seats):
        # 130 books this whole stack against one Exchange plan, the Entra ID P2 inside it
        # included, so a P2 -> P1 downgrade beside it books the same euros twice. Savings-aware.
        if (Test-LegacyServiceReplacementBooked $priorResults) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135's Mail
        # Contact conversion frees this whole stack, the Entra ID P2 inside it included, so the
        # downgrade beside it books the same euros twice. Savings-aware.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-ForwardingReclaimBooked $priorResults -HoldSafe) { return $null }

        # Get-SkuMonthlyPrice deliberately returns zero for both a missing row and an authored
        # zero-price row.  The loaded MonthlyPrices map preserves that distinction, which matters
        # for a downgrade target: a missing P1 row makes the delta unknowable, while an explicit
        # zero is still a known price and may legitimately produce the full P2 saving.
        $p1PriceKnown = ($tenant -and $tenant.ContainsKey('SkuData') -and
            $tenant.SkuData -and $tenant.SkuData.ContainsKey('MonthlyPrices') -and
            $tenant.SkuData.MonthlyPrices.ContainsKey('AAD_PREMIUM'))
        $p2Price = Get-SkuMonthlyPrice "AAD_PREMIUM_P2"

        # Lane C, complete presence: the account depends on a governance feature that needs Entra ID P2 or ID Governance. Savings 0, no FlaggedSkus stamp (so
        # 232's consolidation, which keeps both, stays free to book on its own evidence), the dependency named feature by feature.
        if ($gov200.State -eq 'Present') {
            $presence200 = [Recommendation]::new()
            $presence200.Text = "Has standalone Entra ID P2 ($([char]0x20AC)$($p2Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo).$($govText200.Use)$($govText200.Requirement)$($govText200.Prerequisite)$($govText200.Azure)"
            $presence200.Savings = 0; $presence200.Tier = 2; $presence200.Confidence = 'Review'; $presence200.Priority = $govCardPriority200
            if ($tenant -and $tenant['IncludeAssessmentText']) { $presence200.Metadata.Presentation = @{ Governance=$gov200.State } }
            return $presence200
        }

        # Lane C, C-Unknown (owner 2026-11-07): the collector ran and an unfinished read leaves this account's dependency open. Savings 0, Confidence Review, the
        # card stays visible, the ACTUAL gap is named (never "absent"), no FlaggedSkus stamp, and Metadata.GovernanceUnresolved tells 232 that its
        # consolidation of this same Entra ID P2 rests on the same unresolved evidence (232 follows: 0 / Review / disclosure). The figure is shown only in the
        # conditional voice ("would otherwise save about"), never the booking voice.
        if ($gov200.State -eq 'Unknown') {
            $unknownFigure200 = ''
            if ($p1PriceKnown) {
                $p1PriceU = Get-SkuMonthlyPrice "AAD_PREMIUM"
                $deltaU = [math]::Round($p2Price - $p1PriceU, 2)
                if ($deltaU -le 0) { return $null }
                $annU = [math]::Round($deltaU * 12, 2)
                $unknownFigure200 = " A downgrade to Entra ID P1 ($([char]0x20AC)$($p1PriceU.ToString('N2', [cultureinfo]::InvariantCulture))/mo) would otherwise save about $([char]0x20AC)$($annU.ToString('N2', [cultureinfo]::InvariantCulture))/yr, and it is not counted until this can be assessed."
            } else {
                $unknownFigure200 = ' The Entra ID P1 price is also missing from the loaded pricing data, so no figure is shown, and no saving is counted until both can be assessed.'
            }
            $unknownChecks200 = ''
            if (-not $entraFeatureDataAvailable) {
                $failedU = [System.Collections.Generic.List[string]]::new()
                if (-not $pimLoaded200) { [void]$failedU.Add('PIM role eligibility') }
                if (-not $caLoaded200) { [void]$failedU.Add('Risk-Based Conditional Access scope') }
                $failedJoinedU = $failedU -join ' and '
                $unknownChecks200 = " $($failedJoinedU.Substring(0,1).ToUpperInvariant())$($failedJoinedU.Substring(1)) could not be verified this run either (Graph fetch failed)."
            }
            $unknown200 = [Recommendation]::new()
            $unknown200.Text = "Has standalone Entra ID P2 ($([char]0x20AC)$($p2Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo).$($govText200.Gap)$unknownChecks200$unknownFigure200$($govText200.Azure)"
            $unknown200.Savings = 0; $unknown200.Tier = 2; $unknown200.Confidence = 'Review'; $unknown200.Priority = $govCardPriority200
            $unknown200.Metadata = @{ GovernanceUnresolved = $true }
            return $unknown200
        }

        if (-not $p1PriceKnown) {
            $rec = [Recommendation]::new()
            $rec.Text = "Has standalone Entra ID P2 and Entra ID P1 is the downgrade target, but the Entra ID P1 price is missing from the loaded pricing data. Savings cannot be calculated; verify the target price and confirm admin role, PIM eligibility, and Risk-Based Conditional Access requirements before downgrading.$($govText200.Absent)$($govText200.Azure)"
            $rec.Savings = 0; $rec.Tier = 2; $rec.Confidence = 'Review'
            return $rec
        }

        $p1Price = Get-SkuMonthlyPrice "AAD_PREMIUM"
        $savings = [math]::Round($p2Price - $p1Price, 2)
        if ($savings -le 0) { return $null }

        $annSavings = [math]::Round($savings * 12, 2)
        # Lane C, complete absence: today's figure, confidence and stamp, plus one sentence naming exactly the features read and the Azure exclusion, set
        # before the money sentence (the dashboards lift a closing "Savings:" sentence into the badge). '' for both while the collector has not run, so the
        # card is byte-identical to before.
        $govInsert200 = "$($govText200.Absent)$($govText200.Azure)"
        $rec = [Recommendation]::new()
        $riskGap = (Get-LoaCaEvidenceView $ctx).Risk.Note
        if ($riskGap) {
            $pimCheck = if (-not $pimLoaded200) { ' Directory role eligibility is also unverified.' }
            $rec.Text = "The account has standalone Entra ID P2. $riskGap$pimCheck A move to Entra ID P1 depends on whether risk-based protection and privileged access still require P2.$govInsert200"
            $rec.Confidence = 'Review'
        } elseif ($entraFeatureDataAvailable) {
            # "(no directory-role PIM eligibility)", not "(no PIM)": this card reads admin roles, directory-role PIM eligibility and activation, and
            # risk-based CA. PIM for Groups, activation approvers, access reviews and access packages are never read, so a bare "no PIM" claimed more
            # than was checked. TEXT ONLY: the figure, the confidence and the stamp below are untouched.
            $rec.Text = "Has standalone Entra ID P2 ($([char]0x20AC)$($p2Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but is not an admin (no directory-role PIM eligibility) and not in scope for Risk-Based CA. A downgrade to Entra ID P1 ($([char]0x20AC)$($p1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) may be worth considering.$govInsert200 Savings: $([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($annSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
            $rec.Confidence = 'Medium'
        } else {
            # Self-review fix: only name a check as a confirmed negative when its OWN fetch
            # actually loaded -- the original wording unconditionally claimed "shows no admin
            # role, no PIM eligibility, and no Risk-Based CA scope" for every partial-failure
            # case, then separately said the failed subset "could not be verified," directly
            # contradicting itself on whichever signal actually failed.
            $confirmedParts = [System.Collections.Generic.List[string]]::new()
            # Directory-role eligibility is what this card reads (see the normal arm above), and "has" gives the clause its verb: the old
            # "no PIM eligibility" also rendered "This account no PIM eligibility ...".
            if ($pimLoaded200) { [void]$confirmedParts.Add('has no directory-role PIM eligibility') }
            [void]$confirmedParts.Add('is not an admin')   # always read: the card is withheld above when it was not
            if ($caLoaded200) { [void]$confirmedParts.Add('is not in scope for Risk-Based CA') }
            $confirmedNote = if ($confirmedParts.Count -gt 0) { "This account $($confirmedParts -join ' and '). " } else { "" }
            $failedChecks = [System.Collections.Generic.List[string]]::new()
            if (-not $pimLoaded200) { [void]$failedChecks.Add('PIM role eligibility') }
            if (-not $caLoaded200) { [void]$failedChecks.Add('Risk-Based Conditional Access scope') }
            # The failed-check list starts a sentence, so it starts with a capital: both dashboards split a body on a stop followed by a capital
            # ((?<=[.!?])\s+(?=[A-Z0-9])), and a lowercase "admin role assignments could not be verified" was glued onto the previous bullet
            # (the PR #107 class; 255's $negFinding capitalises the same way). The items themselves stay as they are. Never empty here: this arm
            # runs only when at least one of the three fetches did not load.
            $failedJoined200 = $failedChecks -join ' and '
            $failedList200 = "$($failedJoined200.Substring(0,1).ToUpperInvariant())$($failedJoined200.Substring(1))"
            $rec.Text = "Has standalone Entra ID P2 ($([char]0x20AC)$($p2Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo). $($confirmedNote)$failedList200 could not be verified this run (Graph fetch failed) -- confirm before downgrading. If clear, Entra ID P1 ($([char]0x20AC)$($p1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) may be worth considering.$govInsert200 Savings: $([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($annSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
            $rec.Confidence = 'Review'
        }
        # BF-016 single-claimant plumbing: name the standalone P2 this rec's euros are
        # booked against, so 232-EntraSuiteOverlap (Priority 232, runs after) can tell that
        # its own Entra Suite consolidation would be an ALTERNATIVE treatment of the very
        # same license rather than an independent saving. Both scenarios are Tier 2, so
        # without this OutputWriter summed the P2->P1 delta and the Suite delta on one row.
        # Reached only past the `if ($savings -le 0) { return $null }` guard above, so the
        # claim always corresponds to real booked savings and can never be vacuous.
        $rec.Savings = $annSavings; $rec.Tier = 2
        $rec.Metadata = @{ FlaggedSkus = [string[]]@('AAD_PREMIUM_P2') }
        if ($riskGap) { $rec.Metadata.CaScopeNote = $riskGap }
        if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Governance=$gov200.State } }
        return $rec
    }
}
