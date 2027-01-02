# 256-ExoOnlyDowngrade.ps1 - Suite user with email-only activity -> standalone Exchange Online
# Defer-to-all design: every other suite right-sizer that could plausibly claim the same
# email-only profile runs at a lower Priority and is checked here first. The 2026-07-05
# adversarial final-branch review found the FIRST verified deference set (080/090/145/190/255)
# still missed five real double-claim/contradiction scenarios -- 130 (LEGACY_SERVICE: same
# target Exchange Plan 1), 135 (FORWARDING_MAILBOX: contradictory Mail-Contact-vs-downgrade
# advice), 040's SHARED_MBX_CANDIDATE sub-tag (emitted INSTEAD OF plain DORMANT, the exact
# sub-tag trap this file's own dormancy comment warned about), 085 (SUITE_INVERSION /
# E5_CONSOLIDATION -- the original "085 confirmed non-overlapping" claim assumed an
# email-only user won't hold paid E5 add-ons, which nothing enforces), and 180 (E5_VOICE, on
# an E5 user with Teams disabled so 090 never engages) -- plus one REVERSE-direction
# collision fixed in 260-BizPremiumSecurityWaste.ps1 (a later scenario must defer to this
# one too, not just the other way around) and two data-correctness fixes:
# Test-SkuClaimedByPrior against 070-DuplicateDetection's suite-covers-suite claims (the
# exact class PR3's final review blocked on for 091), and removing O365_BUSINESS/
# SMB_BUSINESS from the suite gate (apps-only SKUs with no Exchange service plan at all --
# wholesale-copied from Helpers' $businessNoSecurity, whose "Business family without
# security add-ons" meaning differs from this file's "suite that actually provides a
# mailbox"). 195/205/265/276 remain confirmed non-overlapping (F-series SKU or an
# already-standalone SKU that a suite-holding, email-only user would not have).
@{
    Tag = 'EXO_ONLY_DOWNGRADE'; Category = 'Exchange-Only Downgrade'; Tier = 2; Confidence = 'Medium'; Priority = 256
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (Test-DisabledForRemoval $priorResults) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment -or $ctx.IsPhoneResource) { return $null }
        if ($ctx.IsAdmin -and -not $ctx.IsLowPrivAdmin) { return $null }
        # Audit finding 07: a high-privilege role whose holders are not all known could apply to this account (a low-privilege admin included), so
        # nothing shows the account may take this change. An unread low-privilege role alone does not stop it.
        if (Test-LoaAdminStatusUnresolved -Ctx $ctx -HighPrivilegeOnly) { return $null }
        if (-not $ctx.ActiveUser) { return $null }

        # Dormancy deference (full correct set -- 040 emits DORMANT_ADMIN/AUTOMATION_ACCOUNT/
        # SHARED_MBX_CANDIDATE INSTEAD OF plain DORMANT for those sub-cases; DEVICE_ACCOUNT
        # covers kiosk fleets). SHARED_MBX_CANDIDATE added 2026-07-05: a dormant receive-only
        # mailbox (EmailReceive>100 drives EmailTotal>0/HasAnyActivity=true) passed every gate
        # below and got a suite-to-Exchange delta booked on top of 040's full-cost
        # shared-mailbox-conversion claim.
        #
        # That term is STAMP-aware (-IncludeHedged), joining 090-TeamsUnbundling and
        # 260-BizPremiumSecurityWaste as the third and last opt-in, and it was a bare
        # ContainsKey until this round -- which happened to behave correctly and for the
        # wrong reason. The rationale is 090's exactly: this scenario's swap moves the seat
        # to a STANDALONE EXCHANGE plan, which strips Teams. On a telephony-hedged seat --
        # the account holds a phone licence and the call log was never collected, so
        # 040/030 withhold the conversion figure -- recommending a change that removes
        # Teams while "is there a live phone line here" is unanswered is exactly the advice
        # 090 must not give either. Standing down there is RIGHT, so it is now explicit
        # rather than incidental. Contrast the savings-aware default used by every other
        # consumer, whose remedies keep the phone licence.
        if ($priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('STALE_SIGNIN') -or $priorResults.ContainsKey('DEVICE_ACCOUNT') -or
            (Test-SharedMbxConversionClaimed $priorResults -IncludeHedged)) { return $null }
        # GUEST_REVIEW (2026-09-04, same-seat class a). Surfaced when 185-BundleConsolidation's
        # own stand-down on a booked whole-account replacement released THIS scenario on the
        # same seat -- 185 had been claiming the suite and this file's SKU-precise BUNDLE
        # defer (below, at the suite pick) read that stamp and stood down. It is ALSO
        # pre-existing on single-suite stacks, where 185 never fired at all.
        #
        # 125-GuestReview's netted arm replaces the WHOLE stack with a cheaper one and its
        # Tier-1 arms remove it outright, so a standalone-Exchange swap for the suite is a
        # second destination for one seat. Measured on an email-only licensed guest whose
        # Teams plan is not entitled (so 090-TeamsUnbundling does not claim the suite first,
        # which is what kept this invisible): GUEST_REVIEW 503.16 beside EXO_ONLY_DOWNGRADE
        # 288.96 on a 545.16 a-la-carte trio, and 434.04 beside 434.04 on a 476.04 SPE_E3 --
        # the row clamped to the stack in both cases, which is what hid the size of it.
        #
        # SAVINGS-AWARE, matching 260:121's term on the same tag: 125's free-SKU and
        # unpriced-dependency arms book 0, and there this downgrade is still a live option.
        #
        # TAG-LEVEL, and it SUPERSEDES v0.9.212's treatment of 125's Tier-1 arms, where this
        # card was kept and its figure netted down through the survivor pool below instead.
        # No row ever double-booked there (a Tier-1 figure REPLACES the summed Tier-2 total
        # rather than joining it), but the card was advice that contradicted a removal of the
        # whole stack, and 185/215 stand down on that same arm. The netting itself is
        # untouched and still reached by every other stamped claim -- see the rebaselined
        # SHAPE 3/4 Its in tests/Scenarios.Tests.ps1 for the mechanism and its figures.
        if ($priorResults.ContainsKey('GUEST_REVIEW') -and
            (@($priorResults['GUEST_REVIEW'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }

        # Defer to every other suite right-sizer already claiming this user's savings --
        # verified 2026-07-05 by reading each scenario's actual fire conditions/tags/Savings
        # logic directly. LEGACY_SERVICE (130) and FORWARDING_MAILBOX (135) both recommend the
        # same standalone-Exchange-class target for an overlapping population; SUITE_INVERSION/
        # E5_CONSOLIDATION (085) recommend the OPPOSITE move (upgrade to E5) for a suite +
        # paid-E5-add-on holder, mirroring 255's own "defer to the authoritative E5 path"
        # precedent; E5_VOICE (180) claims Teams-voice shelfware savings on an E5 user whose
        # Teams service plan may be disabled (so 090 never engages and its deference never
        # fires) -- all five were missing from the original design note.
        #
        # BF-138 lifted FIVE of these terms out of this list -- FRONTLINE, FRONTLINE_RESCUE,
        # FRONTLINE_BLOCKED, E3_TO_E1 and E5_VOICE -- because their producers now stamp
        # Metadata.FlaggedSkus and every one of them prices exactly ONE licence. The claimed
        # sets are collected below beside $bundleClaimedSkus256 and tested against $userSuite
        # once the suite pick exists; FRONTLINE_BLOCKED is DROPPED rather than made
        # savings-aware (all ten of 080's emissions book 0 and keep the source suite, so a
        # `Savings -gt 0` term over it could never fire -- the G+H rule that a guard must be
        # able to fail).
        #
        # BF-160 lifted a sixth term, E5_CONSOLIDATION, and DROPPED it for the same reason
        # FRONTLINE_BLOCKED was dropped: 085-SuiteInversion emits it on both of its
        # non-booking exits (085:242, 085:291), always at Savings = 0 and never stamped, so
        # no savings-aware or SKU-precise form of it could ever fire and the bare form was
        # pure deletion. Its own card says the E5 move is "not cheaper" and KEEPS the suite,
        # which makes this standalone-Exchange swap a live ALTERNATIVE rather than void
        # advice -- the reading 200:91-95 already records for this tag. SUITE_INVERSION, its
        # co-located twin, does claim and IS stamped (085:289), so it moved to the SKU-precise
        # set below instead. Everything still listed here stays PRESENCE-based deliberately:
        # 130/135/145/190's legs are contradictory-advice cases rather than double-count ones,
        # and their producers stamp nothing this scenario could match on.
        if ($priorResults.ContainsKey('BIZ_DOWNGRADE') -or
            $priorResults.ContainsKey('E1_TO_BASIC') -or
            $priorResults.ContainsKey('E3_TO_BP') -or $priorResults.ContainsKey('APPS_ARBITRAGE') -or
            $priorResults.ContainsKey('LEGACY_SERVICE') -or $priorResults.ContainsKey('FORWARDING_MAILBOX')) { return $null }
        # BF-158: the LAST of this scenario's five suite-swap defers still tested tag-wide.
        # The `Savings -gt 0` filter is load-bearing and stays (090 fires TEAMS_UNBUNDLING at
        # Savings=0 on its unpriced/no-map-entry fallback, which keeps the licence), but the
        # SKU test was missing: 090 takes the FIRST Teams-bundled entry in SkuList order
        # (090:186) while this scenario takes the first USABLE suite (:311-314) -- two
        # different selection algorithms over one SkuList, so on a co-hold they can land on
        # different seats and a claim on the other one must not delete this card. Since register
        # item 38 the booked 090 card that names the picked suite is read below the pick, in the
        # $takeOver256 loop (savings-aware and SKU-precise, as here).
        # BF-160 consumer half: SUITE_INVERSION prices consolidating a base suite plus its
        # paid add-ons INTO an E5, and 085:289 stamps that base alongside the absorbed
        # add-ons. When the base IS the suite this scenario priced, the two are mutually
        # exclusive replacements for one licence; when it is a different suite on the same
        # seat, this finding stands. Same collect-here / test-after-the-pick placement rule
        # as its four siblings (090:112-115 is the reference idiom).
        $suiteInversionClaimedSkus256 = if ($priorResults.ContainsKey('SUITE_INVERSION')) {
            @($priorResults['SUITE_INVERSION'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }
        # BF-138: 080-FrontlinePipeline proposes an F3/F1 replacement for the SAME suite this
        # scenario would swap for a standalone Exchange plan. SAVINGS-AWARE (a hedged 080 card
        # retains the licence, so the alternative stands) and SKU-PRECISE against $userSuite --
        # 080 emits at most one rec about its own first premium suite that 070 has not put forward, which on a
        # two-suite co-hold need not be the suite this scenario priced. Collected here with
        # the sibling tag guards; tested below, where the pick exists.
        #
        # Reachability, stated rather than implied: 080 requires web/mobile or Teams-device
        # evidence and this scenario's gate excludes every one of those signals, so against the
        # REAL 080 these terms cannot fire today. They are kept as belt-and-braces against gate
        # drift for the same reason the FRONTLINE_DOWNGRADE guard below is (see its note), and
        # they are exercised with stubs.
        $frontlineClaimedSkus256 = @()
        foreach ($frontKey256 in @('FRONTLINE', 'FRONTLINE_RESCUE')) {
            if ($priorResults.ContainsKey($frontKey256)) {
                $frontlineClaimedSkus256 += @($priorResults[$frontKey256] | Where-Object { $_.Savings -gt 0 } |
                    ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
            }
        }
        # BF-138/BF-146: 180-E5VoiceShelfware swaps ONE selected E5 for its No-PSTN twin.
        # SAVINGS-AWARE matters here and is not a formality: since BF-085 its VoIP-proxy arm
        # books 0 (the proxy cannot establish dial-in either way), so on a tenant without
        # getPstnCalls data the blanket form was deleting this card on the strength of a
        # hedge that leaves the E5 in place. SKU-PRECISE for the two-suite co-hold.
        $e5VoiceClaimedSkus256 = if ($priorResults.ContainsKey('E5_VOICE')) {
            @($priorResults['E5_VOICE'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }
        # BF-138/BF-146: 255-E3ToE1Downgrade prices the FIRST held E3Suites spelling. A seat
        # can hold an Office 365 E1 alongside that E3 -- this scenario would price the E1 --
        # and a claim on the E3 says nothing about it. Since register item 38 the booked 255 card
        # that names the picked suite is read below the pick, in the $takeOver256 loop.
        # Savings-aware defer to 250-AudioConfShelfware (Priority 250, runs first) -- added
        # 2026-07-12 (external-review money batch): both scenarios propose mutually
        # exclusive swap targets for the SAME E5 license (E5 without Audio Conferencing vs
        # standalone Exchange), and both booking Tier-2 savings double-counted the
        # audio-conf delta. The 090 interceptor normally keeps them apart, but a user 090
        # never engages for (e.g. Teams service plan disabled, so HasTeamsEntitlement is
        # false -- the same hole the E5_VOICE defer above closes) reaches both. 250's
        # informational savings-0 variant carries no euros to protect, so 256 still fires
        # alongside it (both-options) -- mirrors the TEAMS_UNBUNDLING idiom directly above.
        #
        # BF-146 consumer half: 250 now stamps the ONE E5 spelling its priced-delta arm books
        # (its own mapped-and-priced-target-preferred pick), so the savings-aware test gains
        # SKU-precision. A seat holding two suites -- 250's Audio Conferencing swap on the E5,
        # this scenario's standalone-Exchange swap on the E3 -- keeps both findings. Collected
        # here beside its siblings; tested below, where $userSuite exists.
        $audioConfClaimedSkus256 = if ($priorResults.ContainsKey('AUDIO_CONF_SHELFWARE')) {
            @($priorResults['AUDIO_CONF_SHELFWARE'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }
        # BF-021: 081-BusinessToFrontline (Priority 81) proposes an F3/F1 replacement for the
        # SAME seat this scenario would swap to a standalone Exchange plan -- two different
        # replacement SKUs whose targets even disagree about Teams (F3 bundles it, a standalone
        # Exchange plan has none), and both recs are Tier 2 so OutputWriter SUMS them. This tag
        # was never added when 081 arrived in PR #111.
        #
        # The overlap is narrow BY CONSTRUCTION -- 081 needs web/mobile or Teams-device signals
        # while this scenario excludes UsesWeb/UsesMobile, so TeamsUsesWeb/TeamsUsesMobile was
        # the only way through, and the gate fix below closes even that. The deference stays as
        # belt-and-braces against future gate drift: it costs nothing and the failure mode it
        # prevents is double-booked euros.
        #
        # SAVINGS-AWARE, mirroring the TEAMS_UNBUNDLING idiom directly above (and
        # 090-TeamsUnbundling.ps1:66-68 / 190-Arbitrage.ps1:56-57 for this exact tag): 081 also
        # emits Review/Savings=0 cards when it is BLOCKED (archive, hold, oversize mailbox,
        # price inversion, EXO unverified). Those are hedges, not claims on the seat, and must
        # not suppress a still-valid downgrade (PR #142 rule).
        if ($priorResults.ContainsKey('FRONTLINE_DOWNGRADE')) {
            $fdHasSavings = @($priorResults['FRONTLINE_DOWNGRADE'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0
            if ($fdHasSavings) { return $null }
        }

        # BF-104: 185-BundleConsolidation (Priority 185, runs first) proposes folding this
        # user's Office 365 suite + EMS + Windows stack into a unified Microsoft 365 bundle;
        # this scenario proposes replacing the same suite with a standalone Exchange Online
        # plan. Two different destination SKUs for one seat, both Tier 2, so OutputWriter
        # SUMS them -- and the two cards give the reader opposite advice about the suite.
        #
        # LOAD-BEARING, not belt-and-braces: ENTERPRISEPACK and ENTERPRISEPREMIUM are in
        # this scenario's own suite gate as well as 185's a-la-carte triggers, and the
        # interceptors this scenario already leans on do not cover the shape -- 090's
        # TEAMS_UNBUNDLING needs HasTeamsEntitlement (false whenever the Teams plan is
        # disabled, the same hole the E5_VOICE defer above exists for) and 080's storage
        # guard excludes any mailbox over 2 GB.
        #
        # SAVINGS-AWARE, mirroring the TEAMS_UNBUNDLING/AUDIO_CONF_SHELFWARE idioms above.
        #
        # SKU-PRECISE, and therefore EVALUATED BELOW rather than here (cubic PR #165): 185
        # stamps Metadata.FlaggedSkus naming the three licences its figure consumes, and this
        # scenario's own suite pick is a per-seat decision made further down. A seat holding
        # two qualifying suites -- one folded into a bundle by 185, one still on this
        # scenario's standalone-Exchange path -- must keep the second finding. The claimed
        # set is collected here, where the sibling tag guards live; the test that uses it sits
        # immediately after $userSuite is resolved, since there is nothing to compare against
        # until then.
        $bundleClaimedSkus256 = if ($priorResults.ContainsKey('BUNDLE')) {
            @($priorResults['BUNDLE'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }

        # Suite gate -- E1/E3/E5/Business Basic/Standard/Premium families. F-series
        # deliberately excluded (already has its own cheaper bundled Exchange Kiosk tier).
        # Lists copied verbatim 2026-07-05 from modules/Helpers.psm1 $e3Suites/
        # $businessNoSecurity/$businessPremiumSkus/$businessStandardSkus (KEEP-IN-SYNC).
        # PR #95 follow-up sync (decision A, 2026-07-19): the HUB-channel M3 spelling added
        # (a genuine M365 E3, SPE_E3 per planCapabilityAliases). Helpers' other new entry,
        # Microsoft_365_E3_EEA_(no_Teams)_Unattended_License, is deliberately EXCLUDED from
        # this scenario: the license exists for unattended Office Apps automation (RPA), and
        # that usage is invisible to every activity report this tool collects -- an
        # "email-only" reading is structurally unreliable there, and a standalone-Exchange
        # downgrade would strip the entitlement the SKU was bought for.
        $e3Suites = @("SPE_E3","ENTERPRISEPACK","MICROSOFT365_E3","M365EDU_A3_FACULTY","M365EDU_A3_STUDENT",
                      "Microsoft_365_E3_(no_Teams)","O365_w/o Teams Bundle_M3",
                      "O365_w/o Teams Bundle_M3_(500_seats_min)_HUB",
                      "O365_w/o_Teams_Bundle_E3","Office_365_E3_(no_Teams)")
        # BF-107: E5-family membership is resolved through the ALIAS HOP, not a literal list.
        # The old @("SPE_E5","ENTERPRISEPREMIUM","MICROSOFT365_E5") matched 3 of the 20 E5
        # spellings the catalogue knows. 18 planCapabilityAliases entries resolve to SPE_E5 or
        # ENTERPRISEPREMIUM; MICROSOFT365_E5 is one of them and was already a literal, so 17
        # spellings -- the no-Teams, EEA, HUB, Calling-Minutes, NOPSTNCONF and
        # without-Audio-Conferencing variants, DEVELOPERPACK_E5, the EDU A5 trio and the
        # Office 365 E5 no-Teams bundles -- never reached this card at all.
        #
        # Deliberately NOT a catalogue list, unlike $e3Suites' Helpers KEEP-IN-SYNC twin:
        # Initialize-SkuData exports E3Suites and PremiumSuites but no E5 equivalent, and
        # SkuData.M365E5FamilySkus is the M365-family half ONLY (it carries no
        # ENTERPRISEPREMIUM / Office 365 E5 spelling and no EDU A5 spelling), so keying on it
        # would silently drop the O365 side this scenario has always covered.
        #
        # HELD-OR-CANONICAL (190-Arbitrage.ps1:213-217's idiom): the held spelling is tested
        # FIRST, so the widening can only ever ADD matches and a future spelling that never
        # reaches the alias map still matches on its own name.
        #
        # MICROSOFT365_E5 STAYS IN THE LITERAL SET even though the hop resolves it to SPE_E5,
        # and the redundancy is the point (cubic round 2): the hop subsumes it only while
        # PlanCapabilityAliases is PRESENT. Resolve-SkuCanonicalBase is null-safe by design --
        # an absent or trimmed alias map returns the held partnumber unchanged -- so on a
        # degraded catalogue the most common modern E5 spelling would drop out of the gate
        # entirely where the old literal caught it. A literal guarantee is not traded for a
        # catalogue dependency. Costless here: no alias VALUE is MICROSOFT365_E5 (verified),
        # so the canonical-side test gains nothing from the extra member and the set is read
        # nowhere but the candidate predicate below.
        $e5Canonicals = @("SPE_E5","ENTERPRISEPREMIUM","MICROSOFT365_E5")
        # O365_BUSINESS/SMB_BUSINESS ("Microsoft 365 Apps for Business") deliberately EXCLUDED
        # here despite being in Helpers' own $businessNoSecurity: they have no suiteIncludes
        # entry at all (apps-only, no Exchange service plan -- 278-BundleOpportunity.ps1
        # classifies them as standalone APP SKUs) -- "downgrade to standalone Exchange" is
        # incoherent for a SKU that never provided a mailbox. Found 2026-07-05.
        $businessNoSecurity = @("O365_BUSINESS_ESSENTIALS","SMB_BUSINESS_ESSENTIALS",
                                "O365_BUSINESS_PREMIUM","SMB_BUSINESS_PREMIUM",
                                "M365_BUSINESS_BASIC","M365_BUSINESS_STANDARD",
                                "Microsoft_365_Business_Basic_(no Teams)",
                                "Microsoft_365_Business_Basic_EEA_(no_Teams)",
                                "MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS",
                                "Microsoft_365_Business_Standard_EEA_(no_Teams)",
                                "Office_365_w/o_Teams_Bundle_Business_Standard")
        $businessPremiumSkus = @("SPB","Office_365_w/o_Teams_Bundle_Business_Premium",
                                "Microsoft_365_Business_Premium_(no_Teams)")
        $businessStandardSkus = @("O365_BUSINESS_PREMIUM","SMB_BUSINESS_PREMIUM",
                                  "M365_BUSINESS_STANDARD",
                                  "Microsoft_365_Business_Standard_EEA_(no_Teams)",
                                  "MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS",
                                  "Office_365_w/o_Teams_Bundle_Business_Standard")
        $exoOnlySuites = @("STANDARDPACK") + $e3Suites + $businessNoSecurity + $businessPremiumSkus + $businessStandardSkus
        # The unattended-automation exclusion 190/255/270/271 carry, and that this file
        # already applies to the E3 family by omitting the spelling from $e3Suites (PR #153):
        # unattended Apps usage is invisible to every activity report collected here, so an
        # "email-only" reading of such a licence is structurally unreliable. No E5-family
        # unattended spelling exists TODAY -- every unattended spelling in the alias map
        # resolves to SPE_E3, which this predicate does not admit -- so the term is forward
        # cover for a spelling Microsoft has not shipped, and a test injects one rather than
        # leaving it as unfalsifiable code.
        # Written LOWERCASE on purpose: -notmatch is case-insensitive, and the source-scan
        # pin in tests/Scenarios.Tests.ps1 ("the Unattended spelling never appears on a CODE
        # line of 256") bans the full literal here. That pin's intent is that the spelling is
        # never ADMITTED; an exclusion term serves that intent, spelling it out would trip it.
        #
        # Single-claimant: skip a suite already claimed by 070-DuplicateDetection's
        # suite-covers-suite pass (Metadata.FlaggedSkus) -- the same class of double-claim
        # PR3's final review blocked 091 on. Found 2026-07-05.
        # Register item 38: the suites 070 put forward are kept apart ($claimedSuites256), because a take-over further down is limited to accounts that hold one.
        $heldSuites256 = @($ctx.SkuList | Where-Object {
            ($_ -in $exoOnlySuites) -or
            (($_ -notmatch 'unattended') -and (
                ($_ -in $e5Canonicals) -or
                ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $e5Canonicals)))
        })
        $claimedSuites256 = @($heldSuites256 | Where-Object { Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE','DUPLICATE_REVIEW') -Sku $_ })
        $suiteCandidates = @($heldSuites256 | Where-Object { $_ -notin $claimedSuites256 })
        # USABLE-PREFERRED pick, not a bare first-match (190-Arbitrage.ps1:218-248's idiom) --
        # and REQUIRED by the widening above rather than an optional polish. Before BF-107 the
        # E5 half of this gate was three priced, fully described spellings, so SkuList order
        # could not decide anything material. Widening it admits spellings that are unpriced
        # (SPE_E5_CALLINGMINUTES, the EDU A5 trio) or carry no bundle detail of their own --
        # and EVERYTHING downstream hangs off this one pick: the displayed price, the netting,
        # the Plan 1/Plan 2 target routing, the suite named to the customer and the
        # FlaggedSkus stamp a later scenario defers on. An unusable spelling sorting earlier
        # than a priced one would silently degrade a real, money-bearing finding into a
        # figure-free Review card.
        #
        # "Usable" = has a price AND has bundle detail. The price is Get-SkuMonthlyPrice, the
        # same call that computes the delta below; the bundle detail is read held-first then
        # canonical, the same way the compliance netting and the Cloud PC block below read it.
        # The bundle leg matters on its own: a priced spelling with no bundle detail anywhere
        # would net nothing and book the full un-netted delta.
        #
        # DELIBERATELY NOT re-ranked: among candidates that ARE usable, SkuList order still
        # decides, so this is a FILTER on 190's idiom and not its sort. 190 sorts because its
        # Business Premium target varies per source, making the delta the only correct key;
        # here the standalone-Exchange target is chosen from user facts and is identical for
        # every candidate, so there is no per-source delta question to settle -- and SkuList
        # order among usable suites is a contract in its own right, pinned by the PR #159
        # tests that vary a Business Premium / Office 365 E1 co-hold's ORDER to prove which
        # seat 256 priced and therefore whether 260's SKU-precise defer fires. Sorting would
        # collapse both of those cases onto one answer and silently void that guard.
        #
        # The fallback keeps the pre-BF-107 fail-closed behaviour exactly: when nothing is
        # usable, take the first candidate anyway and let the price guards below render the
        # honest figure-free Review card -- never a silent drop, which for this population can
        # leave the row with no assessment at all (BF-026 class).
        #
        # NOTE: the Cloud PC block near the end of this scriptblock recomputes exactly this
        # bundle-detail test for its own wording verb. Consolidating the two is behaviour-
        # neutral but out of scope for BF-107, which deliberately leaves that block untouched.
        $siHasEntry = {
            param([string]$s)
            $si = if ($tenant.ContainsKey('SkuData') -and $tenant.SkuData) { $tenant.SkuData.SuiteIncludes } else { $null }
            if (-not $si) { return $false }
            if ($si.ContainsKey($s)) { return $true }
            $canon = Resolve-SkuCanonicalBase -Sku $s -SkuData $tenant.SkuData
            return (($canon -ne $s) -and $si.ContainsKey($canon))
        }
        $userSuite = @($suiteCandidates |
            Where-Object { (& $siHasEntry $_) -and (Get-SkuMonthlyPrice $_) -gt 0 }) |
            Select-Object -First 1
        if (-not $userSuite) { $userSuite = $suiteCandidates | Select-Object -First 1 }
        if (-not $userSuite) { return $null }
        # BF-104 (see the $bundleClaimedSkus256 collection block above for the full rationale):
        # defer only when 185 booked a bundle consolidation for THE SUITE THIS SCENARIO PRICED.
        # Placed here because the pick is what the claim has to be compared against -- the
        # earlier, tag-wide form deleted this card for a seat whose OTHER suite 185 claimed.
        if ($bundleClaimedSkus256 -contains $userSuite) { return $null }
        # Register item 56: 195 already books this Business Basic in its consolidation with the desktop apps license onto Business Standard (62.16, beside 34.44 here). Savings-aware: a card of 195
        # that books nothing leaves this route open.
        $consolidated256 = if ($priorResults.ContainsKey('FRANKENSTEIN_BUNDLE')) { Get-PriorClaimedSkus -PriorResults @{ FRANKENSTEIN_BUNDLE = $priorResults['FRANKENSTEIN_BUNDLE'] } } else { @() }
        if ($consolidated256 -contains $userSuite) { return $null }
        # BF-138 / BF-146, same placement rule and same reason (see each collection block
        # above): 080, 180, 255 and 250 each price ONE licence and stamp it, so each claim is
        # tested against the suite THIS scenario priced rather than against the tag alone.
        if ($frontlineClaimedSkus256 -contains $userSuite) { return $null }
        if ($e5VoiceClaimedSkus256 -contains $userSuite) { return $null }
        # Register item 38 (owner decisions 2026-12-30): on an account where 070 put a SECOND suite forward, a BOOKED E3 to E1 move (255) or Teams swap (090) of this suite no longer
        # ends this card here. This scenario runs after both and prices the same license against a standalone Exchange plan: where it books MORE than they do, it takes the license
        # over and their cards become EUR 0 notes; where it books less, or nothing, it writes no card and their saving stands (every return below). The cards are collected here and
        # settled at the end. On every other account the earlier card keeps the suite, as before (the general rule is register item 54, not built).
        $takeOver256 = [System.Collections.Generic.List[object]]::new()
        foreach ($takeTag256 in 'E3_TO_E1', 'TEAMS_UNBUNDLING') {
            if (-not $priorResults.ContainsKey($takeTag256)) { continue }
            foreach ($takeCard256 in @($priorResults[$takeTag256])) {
                if ($takeCard256.Savings -gt 0 -and $takeCard256.Metadata -and $takeCard256.Metadata.ContainsKey('FlaggedSkus') -and @($takeCard256.Metadata.FlaggedSkus) -contains $userSuite) { $takeOver256.Add($takeCard256) }
            }
        }
        if ($takeOver256.Count -gt 0 -and $claimedSuites256.Count -eq 0) { return $null }
        # AUDIT FINDING 27: an E3_TO_E1 card that books nothing because the stored OneDrive data is not shown to fit Office 365 E1 names its suite
        # (Metadata.OneDriveFitBlockedSku). A standalone Exchange plan carries no OneDrive at all, so this scenario would only add a second EUR 0
        # storage card for the same suite: it stands down on THAT marker and suite, never on every zeroed E3_TO_E1 card (the hedged ones keep it live).
        $e3ToE1StorageBlockedSkus256 = if ($priorResults.ContainsKey('E3_TO_E1')) {
            @($priorResults['E3_TO_E1'] | ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('OneDriveFitBlockedSku')) { [string]$_.Metadata['OneDriveFitBlockedSku'] } })
        } else { @() }
        if ($e3ToE1StorageBlockedSkus256 -contains $userSuite) { return $null }
        # Audit finding 37: an E3 to E1 card held back over the Exchange DLP right names its suite the same way. A standalone
        # Exchange plan is that downgrade again, so this scenario stands down rather than book what the card held back.
        $e3ToE1DlpBlockedSkus256 = if ($priorResults.ContainsKey('E3_TO_E1')) {
            @($priorResults['E3_TO_E1'] | ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('ExchangeDlpBlockedSkus')) { $_.Metadata['ExchangeDlpBlockedSkus'] } })
        } else { @() }
        if ($e3ToE1DlpBlockedSkus256 -contains $userSuite) { return $null }
        if ($audioConfClaimedSkus256 -contains $userSuite) { return $null }
        # Audit finding 32: a Teams swap held back over the telephone service names its suite the same way. A standalone Exchange
        # plan takes the same Teams away, so the reason is said once.
        $phoneBlockedSkus256 = if ($priorResults.ContainsKey('TEAMS_UNBUNDLING')) {
            @($priorResults['TEAMS_UNBUNDLING'] | ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('TeamsPhoneBlockedSkus')) { $_.Metadata['TeamsPhoneBlockedSkus'] } })
        } else { @() }
        if ($phoneBlockedSkus256 -contains $userSuite) { return $null }
        # BF-158 / BF-160, same placement rule and same reason: 090 and 085 each price ONE
        # licence and stamp it, so each claim is tested against the suite THIS scenario
        # priced rather than against the tag alone.
        if ($suiteInversionClaimedSkus256 -contains $userSuite) { return $null }
        # BF-107 (cubic P2): the fail-closed fallback above can hand back a PRICED candidate
        # whose bundle composition is unestablishable -- no suiteIncludes row of its own AND
        # none via its canonical. The netting below then finds nothing to net (every
        # bundles* flag false) and the confident branch books the FULL GROSS delta: the same
        # "unknown must not read as bundles-nothing" rule (PR #153) that Part 3's canonical
        # fallback closes for the KNOWN-canonical case, still open on this path.
        #
        # So the unusable state is CARRIED rather than discarded: an unknown bundle makes a
        # netted figure undefensible, so the rec is routed to the Review/Savings=0 arm with a
        # sentence saying why. Computed off the SELECTED suite rather than off which branch
        # picked it -- a suite that came through the usable filter is known by construction,
        # so the one expression answers both paths.
        #
        # It COMPOSES with the unpriced case rather than duplicating it: an unpriced suite
        # already reaches that arm through netAnnualSave = 0, and if its bundle detail IS
        # known (the HUB-channel M3 spelling, today's only entry-less real member) nothing
        # about its card changes.
        #
        # No live blast radius: every member of this scenario's trigger set resolves bundle
        # detail today, held or canonical (verified against the catalogue). This is a
        # structural guard for the spelling that has not shipped yet.
        $suiteBundleKnown = [bool](& $siHasEntry $userSuite)

        # Genuinely email-only: some email activity, and zero Teams, desktop apps, web/mobile
        # Office app usage, SharePoint, or OneDrive. Narrower than 080/145/190/255's
        # "web/mobile-only" gate (which still allows SharePoint/OneDrive/web-Teams usage) by
        # design -- this scenario's whole premise is "nothing but email." EmailTotal must be
        # positive and UsesWeb/UsesMobile must be false: HasAnyActivity is also true for a
        # zero-email user whose only signal is Office web/mobile app usage (found 2026-07-05),
        # and a standalone Exchange plan would drop the very workload (Office web apps) such
        # a user actually relies on.
        #
        # BF-021: this is a SUPPRESSION gate, so a signal it cannot see does not merely weaken
        # the finding -- it FAILS TO SUPPRESS, and a Teams user is offered a plan that drops
        # Teams entirely. Two verified holes, both now covered:
        #  - TeamsUsesDesktop/Web/Mobile come from the teamsDeviceUsage report
        #    (UserContext.psm1:249-280), a DIFFERENT report from the teamsActivity counters
        #    TeamsTotal sums. A Teams lurker (reads channels, posts nothing, joins no meeting)
        #    has device flags true and TeamsTotal 0 -- real client usage, invisible here.
        #  - TeamsMeetingsOrganized is NOT one of TeamsTotal's four summands
        #    (UserContext.psm1:193 = chat + private chat + calls + meetings ATTENDED), so a
        #    user whose only Teams footprint is organizing meetings read as zero.
        #
        # PR #158 (cubic round 3) -- a THIRD hole in the same gate, and the reason the term
        # below reads the platform STRING rather than more booleans: TeamsPlatStr is the union
        # of every platform column the teamsDeviceUsage report carries, and ChromeOS was the one
        # platform that added itself to that string while setting NO TeamsUses* boolean. So a
        # Chrome-OS-only Teams user arrived here with all three flags $false and was offered a
        # plan that drops the Teams client they demonstrably use.
        #
        # BF-060 has since fixed the root cause: 'Used Chrome OS' now sets TeamsUsesWeb
        # (UserContext.psm1:273 -- Web and NOT Desktop, because Microsoft ships no ChromeOS
        # Teams desktop client, so a Desktop flag would render false sentences in 040/145 and
        # move money through 190's E3->BP desktop gate). All seven platform columns therefore
        # set a boolean today.
        #
        # The TeamsPlatStr term below is KEPT and stays LOAD-BEARING: it is the structural guard
        # for any FUTURE platform column added to UserContext.psm1:253-274 without its boolean --
        # exactly the defect BF-060 was. Do not read it as dead code and do not remove it.
        # Audit log (PR 3, plan decision D2, owner-approved 2026-10-24): a Microsoft 365 Copilot interaction the CONFIRMED audit log shows hosted in Teams is Teams activity too,
        # so the gate's last term reads Helpers' Get-AuditLogCopilotHostCount for the exact host label Teams (never the aggregated Chat label, never a substring), which is 0
        # wherever the log cannot speak (an unconfirmed family, an unloaded collection), so an unread seat keeps today's gate and the term can only withdraw a card.
        if ($ctx.TeamsTotal -gt 0 -or $ctx.UsesDesktop -or $ctx.UsesWeb -or $ctx.UsesMobile -or
            $ctx.SPTotal -gt 0 -or $ctx.ODTotal -gt 0 -or
            $ctx.TeamsUsesDesktop -or $ctx.TeamsUsesWeb -or $ctx.TeamsUsesMobile -or
            ($ctx.TeamsPlatStr -and $ctx.TeamsPlatStr -ne '') -or
            $ctx.TeamsMeetingsOrganized -gt 0 -or
            (Get-LoaCopilotUse -Usage $ctx.CopilotUsage).TeamsNotIdle -or   # audit finding 31: the usage report's Teams date, one that cannot be placed included
            ((Get-AuditLogCopilotHostCount -Ctx $ctx -Tenant $tenant -Host 'Teams') -gt 0)) { return $null }
        if ($ctx.EmailTotal -le 0) { return $null }
        # Audit finding 32 (owner decision 2026-12-14): a recorded telephone call contradicts "email only" whatever licenses
        # stay. The Teams counters above never see a PSTN or Direct Routing call. One call on a partial log is enough.
        $pstnEvidence256 = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
        if ($pstnEvidence256.Authoritative -and $pstnEvidence256.HasUsage) { return $null }

        # PR #158 (cubic finding 6) -- SUPERSEDES the RC2 note this replaces, which read: "a
        # failed teamsDeviceUsage download leaves all three flags $false, so the gate simply
        # reverts to its pre-BF-021 behaviour ... money-safe either way, since every path here
        # only ever SUPPRESSES". That reasoning was wrong about the direction of the risk. The
        # gate above only suppresses, true -- but a FAILURE to suppress is exactly the harm:
        # UserContext leaves TeamsUses{Desktop,Web,Mobile} $false for EVERY user when the
        # teamsDeviceUsage report did not load, so the widened gate reads three unmeasured
        # inputs as confirmed zeros and offers a Teams lurker a standalone Exchange plan that
        # drops Teams entirely. This scenario's whole premise is "nothing but email", and that
        # premise requires KNOWING the Teams clients were absent, not merely not seeing them
        # (RC2: unmeasured is not zero).
        #
        # SUPPRESSION rather than a hedge, mirroring DependsOn-gating semantics: teamsDeviceUsage
        # is deliberately NOT one of the four core reports behind the 'ActivityData' token
        # (Helpers.psm1 Get-AvailableDataTokens), so DependsOn cannot express this and the check
        # has to live here. A hedged card would still be recommending a swap on an unread input.
        #
        # BF-109 -- the check reads the REPORT-level token, not the per-user one. PR #158
        # shipped it as `@($ctx.MissingDataSources) -contains 'TeamsDeviceUsage'`, but
        # UserContext.psm1:293 stamps that token whenever THIS USER has no teamsDeviceUsage
        # row -- 2,071 of 3,420 rows carried it on the 20260814 reference run. A user with no
        # Teams activity legitimately has no device row, so per-user absence on a LOADED
        # report is a measured zero (the quiet-tenant convention this repo applies to every
        # other report), not missing data. Keying on it silenced this scenario for roughly
        # 60% of the tenant -- including precisely the email-only population it exists for --
        # and compounded with the TeamsPlatStr term above, which needs a device row PRESENT
        # to say anything. The report-level token distinguishes the two states the per-user
        # one conflates: withheld = the download failed and nobody's client usage was
        # measured (the genuine RC2 case the suppression above is about), present = the
        # report was read and this user's silence in it is a real answer.
        $tdReportLoaded = $tenant -and $tenant.ContainsKey('AvailableData') -and
                          (@($tenant.AvailableData) -contains 'TeamsDeviceData')
        if (-not $tdReportLoaded) { return $null }

        # BF-139 -- the SAME defect, the same shape, on the other half of the same gate.
        # UsesDesktop/UsesWeb/UsesMobile come from the m365AppDetail report, and UserContext
        # leaves all three $false for EVERY user when that report did not download. The gate
        # above only ever SUPPRESSES, so an unread input does not weaken the finding -- it
        # FAILS TO SUPPRESS, and a real Office web-apps user is offered a standalone Exchange
        # plan that drops the very workload they rely on. This scenario's premise is "nothing
        # but email", and that premise requires KNOWING the Office clients were absent rather
        # than merely not seeing them (RC2: unmeasured is not zero).
        #
        # SUPPRESSION rather than a hedge, for the reason stated above for teamsDeviceUsage:
        # m365AppDetail is not one of the four core reports behind the 'ActivityData' token
        # (Helpers.psm1 Get-AvailableDataTokens), so DependsOn cannot express this, and a
        # hedged card would still be recommending a swap on an unread input. (Contrast
        # 255-E3ToE1Downgrade, which hedges on the same token: its "no desktop" gate is the
        # finding's own premise rather than a suppression term, so a Review/Savings=0 card
        # there still says something true.)
        #
        # BF-109 -- REPORT-level token, never ctx.M365App or the per-user 'M365AppPlatform'
        # missing-data token: a user with no desktop app usage legitimately has no
        # m365AppDetail row, and per-user absence on a LOADED report is a measured zero. That
        # population is precisely this scenario's target, so keying on the per-user signal
        # would silence it for the people it exists for -- the exact regression BF-109 fixed
        # on the teamsDeviceUsage guard directly above.
        $m365AppReportLoaded = $tenant -and $tenant.ContainsKey('AvailableData') -and
                               (@($tenant.AvailableData) -contains 'M365AppUsageData')
        if (-not $m365AppReportLoaded) { return $null }

        # Activations-based confidence demotion (mirrors 080-FrontlinePipeline's pattern):
        # a desktop Office activation that exists but shows zero recent USE in the activity
        # window is a real signal the activity report alone can't see. Field names copied
        # verbatim from 080's activation loop ('Product Type'/'Windows'/'Mac').
        $activationsVerifiable = ($tenant.ContainsKey('AvailableData') -and @($tenant.AvailableData) -contains 'ActivationsData')
        $hasDesktopActivation = $false
        $lookups = if ($tenant.ContainsKey('Lookups')) { $tenant.Lookups } else { $null }
        if ($lookups -and $lookups.Activations -and $lookups.Activations.ContainsKey($ctx.UPN)) {
            foreach ($ar in $lookups.Activations[$ctx.UPN]) {
                if ($ar.'Product Type' -match 'Office|Microsoft 365 Apps|M365 Apps') {
                    if (([int]($ar.'Windows' -as [int]) + [int]($ar.'Mac' -as [int])) -gt 0) { $hasDesktopActivation = $true }
                }
            }
        }
        $activationsUncertain = (-not $activationsVerifiable) -or $hasDesktopActivation

        # DR-014 (deep-review Task 6): whether Exchange Online was connected this run --
        # gates both the archive/hold routing below and the Plan-2-alternative disclosure
        # appended near the end of this scriptblock.
        $exoVerified = Test-ExoDataVerified -Tenant $tenant -Ctx $ctx

        # Archive/hold routing: Plan 1 (EXCHANGESTANDARD) supports neither Litigation Hold
        # nor Exchange Online Archiving, and its mailbox limit is 50 GB -- any of these push
        # the target to Plan 2 (EXCHANGEENTERPRISE) instead.
        $plan2Why = [System.Collections.Generic.List[string]]::new()
        # A confirmed hold leads the list; a marker that establishes nothing is named LAST (below), where its longer words read cleanly.
        $hold256 = Get-LoaHoldWording -Ctx $ctx
        if ($hold256 -and $hold256.Confirmed) { [void]$plan2Why.Add($(if ($hold256.Literal) { "an active litigation hold" } else { $hold256.AHold })) }
        # DR-014 (deep-review Task 6): two-field archive idiom (RC3/275/205 precedent) --
        # ArchiveStatus alone must also route to Plan 2. HasArchiveMailbox by itself missed an
        # archive surfaced only via ArchiveStatus=='Active', silently recommending Plan 1 for a
        # mailbox whose archive would be stripped by the downgrade.
        if ($ctx.HasArchiveMailbox -or ($ctx.ArchiveStatus -eq 'Active')) { [void]$plan2Why.Add("an active archive mailbox") }
        # BF-029: the 50000 MB trigger is DELIBERATELY below Exchange Online Plan 1's real
        # 51200 MB (50 GB) ceiling -- a mailbox that close to the wall should not be routed
        # onto a plan it is about to outgrow. But 50000 MB is 48.83 GB, so for the whole
        # 50000-51199 band the old single phrase asserted the mailbox was AT a limit it is
        # still below. Only the verb was wrong: split it the way
        # 130-LegacyServiceAccount.ps1:126 already does for the same quota
        # ("exceeds"/"approaches"). Deliberately NOT routed through Get-MailboxQuotaGB -- that
        # helper answers "what is this USER's mailbox ceiling" from their SkuList (MAXing over
        # the Business-family 100 GB overrides), a different question from "what does the
        # Exchange Online Plan 1 target cap at".
        if ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -ge 50000) {
            $mbxLimitPhrase = if ($ctx.MailboxSizeMB -ge 51200) {
                "a mailbox at or above the 50 GB Plan 1 limit"
            } else {
                "a mailbox approaching the 50 GB Plan 1 limit"
            }
            [void]$plan2Why.Add($mbxLimitPhrase)
        } elseif (($null -eq $ctx.MailboxSizeMB) -and (@($ctx.MissingDataSources) -contains 'MailboxUsage')) {
            # BF-022c: an UNMEASURED mailbox size used to add nothing here, so it routed to
            # the cheaper Plan 1 target and booked the LARGER delta at Confidence Medium --
            # and because that needs no EXO failure, the unverified-EXO disclosure block near
            # the end of this scriptblock never fired either. Entirely silent overstatement.
            # The twin scenario zeroes on this exact state (255-E3ToE1Downgrade, BF-037).
            #
            # Direction is FAIL CLOSED -- the same idiom this file already leans on for
            # Test-SkuBundlesCpcPrereq below ("failing CLOSED on an unknown spelling"):
            # route to Plan 2, the target achievable under ANY true size. Plan 2's 100 GB
            # ceiling matches or exceeds every source suite's own mailbox quota (verified
            # against SkuData.MailboxQuotaOverrideGB: the Business family's 100 GB is the
            # maximum, Enterprise defaults to 50 GB), so it cannot be outgrown by a size we
            # could not read, and its delta is the SMALLER of the two -- under-commit by
            # construction. Plan 1 would be a bet on a number nobody measured.
            #
            # TOKEN-FORM predicate (080-FrontlinePipeline/081-BusinessToFrontline): a bare
            # null is NOT enough. Null WITHOUT the MailboxUsage missing-data token means
            # measured-absent, a different state -- near-impossible for this EmailTotal>0
            # population, but widening the leg to every null would change behaviour for a
            # population this fix never examined, so bare-null keeps today's Plan 1 path.
            #
            # This ALSO bypasses the unverified-EXO disclosure block below (via $needsPlan2),
            # which is correct rather than incidental: Plan 2 carries the litigation-hold and
            # archive entitlements AND the 100 GB ceiling, so once it is the target there is
            # no unverified ambiguity left to disclose -- the same argument the DR-014 block
            # already makes for the hold/archive routing, now extended to size.
            [void]$plan2Why.Add("a mailbox whose size could not be measured this run")
        }
        $markerOnly256 = [bool]($hold256 -and -not $hold256.Confirmed)
        if ($markerOnly256) { [void]$plan2Why.Add($hold256.AHold) }
        $needsPlan2 = ($plan2Why.Count -gt 0)
        $targetSku = if ($needsPlan2) { 'EXCHANGEENTERPRISE' } else { 'EXCHANGESTANDARD' }
        # The marker's words make the reason long, so its Plan 1 fact is a sentence of its own.
        $routingJoin256 = if ($markerOnly256) { '.' } else { ' --' }
        $routingNote = if ($needsPlan2) { " Plan 2 is the suggested target because the user has $($plan2Why -join ' and ')$routingJoin256 Exchange Online Plan 1 supports neither holds nor archiving and caps at 50 GB." } else { "" }

        $currentPrice = Get-SkuMonthlyPrice $userSuite
        $targetPrice = Get-SkuMonthlyPrice $targetSku
        # Audit finding 37: Exchange Online Plan 1 carries no Exchange DLP right, so this move removes the one the suite
        # supplies unless a license that stays keeps it. A Plan 2 target keeps it and is not asked.
        $dlpGate256 = Get-LoaExchangeDlpMoveGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userSuite) -TargetSkus @($targetSku)
        $dlpBlocked256 = [bool]$dlpGate256.Blocked
        $grossDelta = $currentPrice - $targetPrice

        # Compliance add-on netting (mirrors 255-E3ToE1Downgrade's pattern), driven by the
        # suite's REAL bundled components (tenant.SkuData.SuiteIncludes -- the same source of
        # truth 070-DuplicateDetection uses) rather than a hardcoded per-tier bucket. Found
        # 2026-07-05: the original hardcoded isE5Tier/isModernE3Tier buckets both (a) skipped
        # SPB (Business Premium) entirely, understating savings by the AAD_PREMIUM + ATP_
        # ENTERPRISE it genuinely bundles, and (b) wrongly netted AAD_PREMIUM_P2 out for
        # ENTERPRISEPREMIUM (Office 365 E5), which per M365SkuData.json bundles NO Entra ID
        # SKU at all -- ($isE5Tier -eq $true for ENTERPRISEPREMIUM) understated its savings and
        # asserted a bundling fact the tenant's licensing does not support.
        [decimal]$compAddon = 0; $complianceNote = ""
        # BF-107 (the money half): held-first, then the CANONICAL fallback -- the same shape
        # the Cloud PC block near the end of this scriptblock already uses for its "is the
        # bundle known" test. A priced spelling with no suiteIncludes row of its OWN read as
        # "bundles nothing", so every netting leg below skipped and the card booked the FULL
        # un-netted delta. That is PR #153's "unknown must not read as bundles-nothing" rule
        # landing directly on the money path: Microsoft_365_E5_EEA_(no_Teams)_without_Audio_
        # Conferencing is priced at 53.25 and HAD no row of its own before BF-135/PR 2 filled
        # it (the fallback still serves M365_E5_SUITE_COMPONENTS -- deliberately left rowless,
        # see the Helpers.Tests BF-135 drift-guard allowlist -- plus any future rowless
        # spelling), while its canonical SPE_E5
        # carries AAD_PREMIUM_P2 + ATP_ENTERPRISE -- EUR 10.87/mo, EUR 130.44/yr of netting
        # silently dropped.
        #
        # The direction is safe by construction: the fallback can only ever ADD components,
        # so it can only ever ADD netting, so it can only ever REDUCE the booked figure --
        # an under-commit, never an overstatement. And it is the FAMILY answer used for a
        # CAPABILITY read, which 255-E3ToE1Downgrade establishes as correct (contrast the
        # Teams-position axis in 190/265, where the family answer is wrong in the dangerous
        # direction and the held spelling must be read alone).
        [string[]]$suiteComponents = @()
        $si256 = if ($tenant.ContainsKey('SkuData') -and $tenant.SkuData) { $tenant.SkuData.SuiteIncludes } else { $null }
        if ($si256) {
            if ($si256.ContainsKey($userSuite)) {
                $suiteComponents = $si256[$userSuite]
            } else {
                $canon256 = Resolve-SkuCanonicalBase -Sku $userSuite -SkuData $tenant.SkuData
                if (($canon256 -ne $userSuite) -and $si256.ContainsKey($canon256)) { $suiteComponents = $si256[$canon256] }
            }
        }
        $bundlesEntraP2 = $suiteComponents -contains 'AAD_PREMIUM_P2'
        $bundlesEntraP1 = (-not $bundlesEntraP2) -and ($suiteComponents -contains 'AAD_PREMIUM')
        $bundlesMdo = $suiteComponents -contains 'ATP_ENTERPRISE'

        # FU-13: the survivor conjunct 080's GUARD-1 rescue and 260 already carry (PR #188).
        # Netting a replacement answers "what does this seat LOSE by moving to a standalone
        # Exchange plan", and a seat that draws Entra ID P1 from a co-held EMS, or Defender for
        # Office 365 from a co-held Office 365 E3, loses nothing -- subtracting a replacement
        # that was never owed UNDERSTATES the saving by the whole add-on price. Asked PER NETTED
        # TOKEN, because these capabilities come from different licences, and on the identity leg
        # the token is whichever tier the SOURCE actually bundles: a P2-bundling suite is only
        # released by a surviving P2 (the helper's satisfier map lets a kept P2 satisfy a P1
        # question, never the reverse). Fails CLOSED to "no survivor" -- keep netting, understate.
        #
        # A licence a prior card already books for REMOVAL cannot be a survivor (the PR #188
        # DO-NOT-SHIP class): 070 runs first and books a standalone AAD_PREMIUM / ATP_ENTERPRISE
        # as redundant-with-suite, and releasing this netting on the strength of that same
        # licence would leave the seat with neither, while OutputWriter sums both recs on one
        # row. ASSIGN then filter -- piping Get-PriorClaimedSkus nests the leading-comma array
        # (PR #165 contract). The claimed set is savings-aware but STAMP-wide, which can only
        # flip survives true->false (keep netting) -- money-safe in the understating direction.
        $disabledPlans256 = if ($tenant -and $tenant.ContainsKey('UserDisabledPlansMap') -and $tenant.UserDisabledPlansMap -and
                                $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) { $tenant.UserDisabledPlansMap[$ctx.UPN] } else { $null }
        $claimedSkus256 = Get-PriorClaimedSkus -PriorResults $priorResults
        # Register item 36 (owner decision 2026-12-30; twin of 255): a licence 070 put forward only because THIS suite covers it, and that the standalone Exchange plan does not
        # cover, is no duplicate once the suite is moved. It stays with the new plan, so it is a survivor here; where this card books, 070's claim on it is withdrawn at the
        # return below. The suite class is the membership test of $suiteCandidates without its claim filter: a second suite beside this one is not such a licence.
        $suiteClass256 = @($ctx.SkuList | Where-Object {
            ($_ -in $exoOnlySuites) -or
            (($_ -notmatch 'unattended') -and (
                ($_ -in $e5Canonicals) -or
                ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $e5Canonicals)))
        })
        $reattributed256 = @{}   # a claim another licence that stays still covers: it stays claimed, under that provider
        $keptDuplicates256 = Get-LoaDuplicateClaimsOnMovedSuite -PriorResults $priorResults -MovedSku $userSuite -TargetSku $targetSku -SkuData $tenant.SkuData -SuiteClass $suiteClass256 -Ctx $ctx -Tenant $tenant -Reattributed $reattributed256
        $survivorPool256 = @($ctx.SkuList | Where-Object { $_ -notin $claimedSkus256 -or $_ -in $keptDuplicates256 })
        $entraToken256 = if ($bundlesEntraP2) { 'AAD_PREMIUM_P2' } else { 'AAD_PREMIUM' }
        $survivesEntra256 = Test-ComplianceTokenSurvives -SkuList $survivorPool256 -RemovedSku $userSuite -Token $entraToken256   -SkuData $tenant.SkuData -DisabledPlans $disabledPlans256
        $survivesMdo256   = Test-ComplianceTokenSurvives -SkuList $survivorPool256 -RemovedSku $userSuite -Token 'ATP_ENTERPRISE' -SkuData $tenant.SkuData -DisabledPlans $disabledPlans256

        # BF-022a: the CA netting leg below reads ctx.CaPolicies alone. A failed Entra CA
        # fetch empties that field for EVERY user, so the leg silently skips and the note it
        # would have produced never renders -- the $compAddon -gt 0 guard is precisely what
        # makes the failure invisible. This follows the ENTRA-FETCH convention, not the
        # EXO-not-connected one: 200-EntraP2Downgrade.ps1 states it ("a failed fetch is a
        # one-run hiccup on a signal that's independently re-checked every audit run, not a
        # structurally-unverifiable premise") and 260-BizPremiumSecurityWaste.ps1's BF-038
        # fix is the reference implementation -- HEDGE IN TEXT, keep the money. Contrast
        # BF-022b directly below, where the unmeasured signal chooses the AMOUNT and so must
        # fail closed instead. Sentence is copied verbatim from 255-E3ToE1Downgrade's
        # $caUnknownNote and stays CAPITALISED: both dashboards split prose into bullets on
        # (?<=[.!?])\s+(?=[A-Z0-9]), so a lowercase-initial sentence is glued onto the
        # previous bullet (the PR #107 class). Surfaced on BOTH branch texts and deliberately
        # OUTSIDE the $compAddon guard -- the whole point is that the netting did not happen.
        $caLoaded256 = if ($tenant -and $tenant.ContainsKey('CaDataLoaded')) { [bool]$tenant.CaDataLoaded } else { $true }
        # Audit finding 07: a Conditional Access policy names a role whose holders are not all known. Confirmed for no policy, the account may still need the
        # Entra ID plan this change takes away, so the change is not proposed; beside a surviving plan the card says what is open (Get-LoaCaUncheckedSentence), beside a confirmed scope it nets as always.
        if (Test-LoaCaScopeUnresolved -Ctx $ctx) {
            if (($bundlesEntraP1 -or $bundlesEntraP2) -and [string]::IsNullOrWhiteSpace([string]$ctx.CaPolicies) -and -not $survivesEntra256) { return $null }
        }
        $caUnknownNote256 = if ($bundlesEntraP1 -or $bundlesEntraP2) { Get-LoaCaUncheckedSentence -Ctx $ctx -CaLoaded $caLoaded256 } else { "" }

        # BF-022b: ctx.MdoCoverageNonBuiltIn is EXO-sourced -- on a -SkipEXO or failed-EXO
        # run it is $false for EVERY user, indistinguishable from genuinely-not-covered
        # (modules/Helpers.psm1's Get-MdoDependencyFinding says so in the repo's own words).
        # The old bare gate therefore skipped the netting silently and OVERSTATED savings by
        # the whole MDO P1 replacement cost. Fail the netting CLOSED (owner decision, Bruno
        # 2026-08-17: net it, rather than route the rec to Savings=0) -- but a netting the
        # reader cannot account for is its own defect, so the precaution flag below makes the
        # card state the basis.
        $mdoNettedAsPrecaution = $false
        # PR #158 (cubic finding 7 + its round-2 sibling, LATENT today): the MDO netting
        # protects the figure only while ATP_ENTERPRISE has a price row. With none,
        # Get-SkuMonthlyPrice returns 0, the netting adds nothing, and the rec books the FULL
        # un-netted delta -- the exact overstatement BF-022b existed to remove, silently
        # reinstated by a missing CSV row.
        #
        # The guard covers BOTH bases the netting branch runs on, because the wrong is the same
        # on each: never book a figure computed from a price we do not have, however the
        # dependency was established. A MEASURED MdoCoverageNonBuiltIn is if anything the worse
        # half -- the replacement cost is then a CONFIRMED obligation, not a precaution, and it
        # is reachable on a Plan-1-routed rec too, where the BF-022d block near the end of this
        # scriptblock (which only fires on an UNVERIFIED run) never gets the chance to zero
        # anything. Only the DISCLOSURE is basis-aware: the reader must be told which fact the
        # missing price applies to, and a measured reading must not be narrated as unverified.
        $caPrice256 = 0d
        $mdoUnpricedNoSaving = $false
        $mdoUnpricedMeasured = $false
        if ($bundlesEntraP1 -or $bundlesEntraP2 -or $bundlesMdo) {
            $depParts = [System.Collections.Generic.List[string]]::new()
            if (($bundlesEntraP1 -or $bundlesEntraP2) -and $ctx.CaPolicies -and $ctx.CaPolicies -ne '' -and -not $survivesEntra256) {
                $p1Sku = $entraToken256
                $caPrice256 = Get-SkuMonthlyPrice $p1Sku
                $compAddon += $caPrice256
                # This list names only costs actually deducted, including mixed Defender cases.
                if ($caPrice256 -gt 0) { [void]$depParts.Add("Conditional Access") }
            }
            if ($bundlesMdo -and ($ctx.MdoCoverageNonBuiltIn -or -not $exoVerified) -and -not $survivesMdo256) {
                $mdoPrice256 = Get-SkuMonthlyPrice 'ATP_ENTERPRISE'
                $compAddon += $mdoPrice256
                [void]$depParts.Add("Defender for Office 365 coverage")
                # Derived from the amount ACTUALLY added, never from the branch alone: an
                # unpriced ATP_ENTERPRISE row would add 0, and a sentence claiming a netting
                # that moved no money is the same class of false statement this fix removes.
                # Both flags spelled out (inside this branch -not MdoCoverageNonBuiltIn
                # already implies -not $exoVerified) so a future edit to the gate cannot
                # silently repurpose the sentence.
                $mdoNettedAsPrecaution = ($mdoPrice256 -gt 0) -and (-not $ctx.MdoCoverageNonBuiltIn) -and (-not $exoVerified)
                # Priced the other way round, and on the BRANCH ALONE: whichever basis brought
                # execution here, the netting was required and could not be applied, so no
                # figure is defensible. The basis is recorded separately because it selects the
                # wording only -- never the outcome.
                $mdoUnpricedNoSaving = ($mdoPrice256 -le 0)
                $mdoUnpricedMeasured = [bool]$ctx.MdoCoverageNonBuiltIn
            }
            if ($compAddon -gt 0) {
                $complianceNote = " Note: $(Resolve-SkuFriendlyName $userSuite) also bundles identity and security add-ons ($($depParts -join ' and ')) not included in a standalone Exchange plan; that cost ($([char]0x20AC)$($compAddon.ToString('N2', [cultureinfo]::InvariantCulture))/mo) has been netted out of any savings estimate."
                # A card held over the DLP right prints no figure, so nothing was netted out of one.
                if ($dlpBlocked256) {
                    $complianceNote = " Note: $(Resolve-SkuFriendlyName $userSuite) also bundles identity and security add-ons ($($depParts -join ' and ')) not included in a standalone Exchange plan, so replacement add-ons would be needed to keep those."
                }
            }
        }
        # LANE B (B2, round 2) -- THE INTUNE APP-PROTECTION LEG. A standalone Exchange plan carries no Intune: where the suite does, this swap ends an account's app protection (MAM,
        # which needs no enrolment) or costs Intune Plan 1 to keep it, exactly as 255's and 260's downgrades do -- and without this leg that unchecked dependency came back through THIS
        # route the moment 255 or 260 withheld its card. Helpers' Get-IntuneAppProtectionLeg reads the evidence and the licences for the suite this scenario PRICED ($userSuite) and the plan
        # it routes to ($targetSku, Plan 1 or Plan 2: neither carries Intune); a suite whose own row has no INTUNE_A gets a leg with no kind, and nothing below differs from master by a
        # byte. Read HERE, after the Entra ID P1 / Defender for Office 365 netting ($compAddon is final) and before the notes that point at the figure, because whether the card quotes a
        # figure at all is decided first (the zero-fork rule). It is APPLIED further down, after every blocker (the Cloud PC card returns before it), so it never revives or rewords one.
        $licenseOff256 = Get-LoaUserLicenseOffEntry -Ctx $ctx -Tenant $tenant
        # Round 3 (B1): Intune Plan 1 is set against a saving only where the saving was MEASURED, and a saving is measured only from a PRICED source. An unpriced suite (the HUB-channel M3 spelling,
        # the education A3 spellings) leaves $grossDelta negative -- the price of the target with nothing to subtract it from -- and a negative number is no saving to compare a cost with: the leg
        # then states what keeping Intune takes and nets and compares nothing (Kind NeedsPlan1). Money does not move: such a seat books nothing here on master either.
        $mamMonthly256 = if ($currentPrice -gt 0) { [decimal]($grossDelta - $compAddon) } else { $null }
        $mamLeg256 = Get-IntuneAppProtectionLeg -Ctx $ctx -Tenant $tenant -RemovedSku $userSuite -TargetSku $targetSku -SurvivorPool $survivorPool256 -DisabledPlans $disabledPlans256 -LicenseOffTokens $licenseOff256 -MonthlyBefore $mamMonthly256
        $mamKind256 = [string]$mamLeg256.Kind
        $mamWithhold256 = [bool]$mamLeg256.Withhold
        $mamNoFigure256 = ($mamKind256 -eq 'Zero' -or $mamKind256 -eq 'NoPrice')
        $mamForcesReview256 = ([bool]$mamLeg256.Review -or $mamWithhold256)
        $mamNote256 = Get-IntuneAppProtectionSentence -Leg $mamLeg256 -TargetName (Resolve-SkuFriendlyName $targetSku)
        # Round 3 (B2): a sentence that says "netted out of the savings figure" needs a card that prints that figure. The review arm prints none (master's own figure-free cards: the activations
        # report missing, the desktop activation, Defender for Office 365 unpriced, an unknown bundle), so there a netted account reads the figure-free sentence instead (NeedsPlan1: what keeping
        # Intune takes, nothing netted); every other kind, and every card with no leg, reads the same words as $mamNote256.
        $mamNoteNoFigure256 = Get-IntuneAppProtectionSentence -Leg $mamLeg256 -TargetName (Resolve-SkuFriendlyName $targetSku) -NoFigure
        # The Intune Plan 1 cost the Plan 2 comparison nets too: only where the primary figure is netted (a Zero or NoPrice card quotes no figure, an UNKNOWN one books nothing).
        $mamDeduction256 = if ($mamKind256 -eq 'Netted') { [decimal]$mamLeg256.MonthlyPrice } else { [decimal]0 }

        # AUDIT FINDING 26 -- STORED ONEDRIVE DATA. A standalone Exchange plan carries no OneDrive, and the activity gate above reads file ACTIONS only: a drive nobody touched in the
        # window can still hold years of files. Decided HERE, once, from the raw bytes and file count (Helpers' Get-LoaOneDriveStorageState; never the rounded ODStorageMB, which reads 0
        # under 52,429 bytes) and from the licences that STAY: the survivor pool less the suite this scenario priced, plus the target (Get-LoaOneDriveSupplier).
        #   Occupied:        booked only when a licence that stays supplies OneDrive at a stated capacity the measured bytes fit (equal fits). Files with unread bytes cannot be shown to fit.
        #   SeatUnmeasured:  booked only when a licence that stays supplies at least the capacity of the suite being removed, and that capacity is exact: a "1 TB or more"
        #                    suite (Office 365 E3 / E5, Microsoft 365 E3 / E5) may allow more than its floor, so on an unmeasured drive nothing that stays is shown to match it.
        #   VerifiedEmpty:   nothing to protect; the card is master's bytes.
        #   NoRow / FeedGap: the booking stands and the card says storage could not be verified (owner decision 2026-12-02).
        # APPLIED below by joining $wouldBook256 and the confident arm's condition, like $mdoUnpricedNoSaving: no early return, no zeroing after the fact.
        $odState256 = Get-LoaOneDriveStorageState -Ctx $ctx
        $odStayPool256 = [System.Collections.Generic.List[string]]::new()
        # EVERY entry spelled like the priced suite leaves the pool: an account listed with the same suite twice must not read the removed licence as its own keeper.
        foreach ($odSku256 in $survivorPool256) {
            if ($odSku256 -eq $userSuite) { continue }
            [void]$odStayPool256.Add($odSku256)
        }
        [void]$odStayPool256.Add($targetSku)
        $odKeeper256 = Get-LoaOneDriveSupplier -SkuList $odStayPool256 -SkuData $tenant.SkuData -DisabledPlans $disabledPlans256 -LicenseOffTokens $licenseOff256
        $odKeeperSized256 = ($odKeeper256.State -eq 'Entitled' -and $null -ne $odKeeper256.CapacityBytes)
        $odBlocked256 = $false
        if ($odState256 -eq 'Occupied') {
            # The null guard is load-bearing: a bare ($null -le capacity) is true.
            $odBlocked256 = -not ($odKeeperSized256 -and $null -ne $ctx.ODUsedBytes -and $ctx.ODUsedBytes -le $odKeeper256.CapacityBytes)
        } elseif ($odState256 -eq 'SeatUnmeasured') {
            $odSource256 = Get-LoaOneDriveSupplier -SkuList @($userSuite) -SkuData $tenant.SkuData -DisabledPlans $disabledPlans256 -LicenseOffTokens $licenseOff256
            $odBlocked256 = -not ($odKeeperSized256 -and $null -ne $odSource256.CapacityBytes -and -not $odSource256.CapacityIsFloor -and $odKeeper256.CapacityBytes -ge $odSource256.CapacityBytes)
        }
        # Own capitalised sentences (the bullet splitter). Bytes in the invariant culture; "files" only where a file count was measured, "stored data" where only the bytes are known.
        $odNote256 = ""
        if ($odBlocked256) {
            $odFiles256 = if ($null -ne $ctx.ODFileCount -and $ctx.ODFileCount -gt 0) { Get-LoaCountPhrase -Count $ctx.ODFileCount -Singular 'file' } else { '' }
            # Exact bytes, not GB as 010 / 040 / 125 print sizes: this card must be able to say "1 byte", which a rounded size shows as 0.
            $odMeasured256 = if ($odState256 -ne 'Occupied' -and $null -ne $ctx.ODUsedBytes) {
                " The OneDrive file count could not be read for this account, so stored data cannot be ruled out."
            } elseif ($odState256 -ne 'Occupied') {
                " OneDrive storage could not be read for this account, so stored data cannot be ruled out."
            } elseif ($null -ne $ctx.ODUsedBytes -and $ctx.ODUsedBytes -gt 0) {
                " This account's OneDrive holds $($ctx.ODUsedBytes.ToString('N0', [cultureinfo]::InvariantCulture)) $(if ($ctx.ODUsedBytes -eq 1) { 'byte' } else { 'bytes' })$(if ($odFiles256) { " in $odFiles256" } else { ' of stored data' })."
            } elseif ($null -eq $ctx.ODUsedBytes) {
                " This account's OneDrive holds $odFiles256, and the stored size could not be read."
            } else {
                " This account's OneDrive holds $odFiles256."
            }
            $odNote256 = "$odMeasured256 A standalone Exchange Online plan includes no OneDrive, and no license that stays on this account is shown to hold that data. Migrate or retain it before any change."
        } elseif ($odState256 -eq 'Occupied') {
            $odNote256 = " Another license on this account ($(Resolve-SkuFriendlyName $odKeeper256.SupplierSku)) keeps OneDrive for the data stored there."
        }
        # The disclosure is spliced into the confident arm's text only (also where the Intune leg then withholds that arm's figure); the review arm never carries it.
        # An unmeasured drive that passes because a licence that stays is as large as the one removed carries the same sentence; the clause naming that licence is added
        # further down ($odKeeperClause256), only where the card books.
        $odDisclosure256 = if ($odState256 -eq 'NoRow' -or $odState256 -eq 'FeedGap' -or ($odState256 -eq 'SeatUnmeasured' -and -not $odBlocked256)) {
            " OneDrive storage could not be verified for this account."
        } else { "" }

        # FU-13: when a co-held licence is what released a netting, SAY SO (260's BF-162 rule) --
        # the card otherwise simply falls silent about a capability the standalone Exchange plan
        # demonstrably does not carry, and a reader cannot tell a considered release from a
        # forgotten one. Gated on the survivor being the DECIDING term (in scope / on the basis
        # the netting would have used, source bundles it, something else supplies it afterwards),
        # so it can never narrate a release that did not happen. Its OWN sentences, appended
        # outside $complianceNote for the callout reason documented directly below, and
        # capitalised: both dashboards split prose into bullets on (?<=[.!?])\s+(?=[A-Z0-9]).
        $survivorNote256 = ""
        if (($bundlesEntraP1 -or $bundlesEntraP2) -and $ctx.CaPolicies -and $ctx.CaPolicies -ne '' -and $survivesEntra256) {
            $survivorNote256 += " Another license on this account already provides Microsoft Entra ID P1, so the Conditional Access dependency adds no replacement cost to this change."
        }
        if ($bundlesMdo -and ($ctx.MdoCoverageNonBuiltIn -or -not $exoVerified) -and $survivesMdo256) {
            $survivorNote256 += " Another license on this account already provides Defender for Office 365 (MDO P1), so that protection is not lost by this change."
        }
        # What the replacement cost was netted out of: "the figure" where the card quotes one, and the thing itself where the Intune deduction has consumed the figure (or Intune Plan 1
        # has no price), so the card quotes none. Every card that still quotes a figure keeps master's words, and so does a source without a price: no worth was measured to name.
        $mdoNettedOutOf256 = if ($mamNoFigure256 -and $currentPrice -gt 0) { 'what this downgrade would be worth' } else { 'the figure' }
        # Its OWN sentence, deliberately not folded into $complianceNote: that note opens
        # with the "Note:" callout token, and formatRecBody tags only the sentence carrying
        # the token -- a second sentence inside it renders as a dangling bullet ABOVE its own
        # callout (the fix-wave-2 class). Capitalised for the same bullet-splitter reason as
        # $caUnknownNote256 above. The parenthetical is the CAUSE-NEUTRAL form pinned by the
        # "PR-4 final-review guard" Describe in tests/Scenarios.Tests.ps1, which bans BOTH
        # blame-the-fetch phrasings from rendered scenario text (and, since it is a plain
        # source scan, from comments here too -- do not quote the banned literals back into
        # this file). Reason: Test-ExoDataVerified also reads unverified on a
        # connected-but-empty sweep and on a hybrid tenant's individual on-premises mailbox,
        # where collection DID happen -- only "not available for this account" is true
        # whichever cause applies.
        $mdoPrecautionNote = if ($mdoNettedAsPrecaution) {
            " Defender for Office 365 coverage could not be verified this run (Exchange Online mailbox data is not available for this account), so its replacement cost has been netted out of $mdoNettedOutOf256 as a precaution."
        } else { "" }
        if ($dlpBlocked256 -and $mdoPrecautionNote) {
            $mdoPrecautionNote = " Defender for Office 365 coverage could not be verified this run (Exchange Online mailbox data is not available for this account), so whether a replacement add-on is needed is open."
        }
        # PR #158 (finding 7, widened in round 2): the mutually exclusive twin of the note
        # above -- same disclosure duty, opposite outcome. Names the unpriced partnumber
        # (BF-050 convention: an unpriceable subject means Savings=0 + Review, naming the SKU
        # so the gap is actionable rather than invisible). TWO wordings because the two bases
        # are two different facts: on the measured one the coverage was actually read, so the
        # sentence STATES it and must not borrow the precaution note's "could not be verified"
        # claim about something this run established. Own capitalised sentence either way,
        # same bullet-splitter reason as the note above.
        $mdoUnpricedNote = if (-not $mdoUnpricedNoSaving) {
            ""
        } elseif ($mdoUnpricedMeasured) {
            " This user is in Defender for Office 365 policy scope, but no price is available for $(Resolve-SkuFriendlyName 'ATP_ENTERPRISE'), so no saving is booked."
        } else {
            " Defender coverage is unverified because Exchange Online mailbox data is not available for this account, and no price is available for $(Resolve-SkuFriendlyName 'ATP_ENTERPRISE'), so no saving is booked."
        }

        # Batch 2 (co-held disclosure): a standalone Exchange plan provides no Teams service
        # plan -- a co-held standalone Teams-dependent add-on would lose its required base.
        # ctx.TeamsTotal structurally excludes PSTN calling (RC6 ord 30), so the email-only
        # gate above does not rule out an active desk phone. Confidence is deliberately NOT
        # demoted here (unlike 090): this scenario's confidence is already governed by the
        # activations-uncertainty logic, and the note is disclosure, not a new doubt signal.
        # Cubic (PR #83, Finding 1): extended from 090's fix -- the same false-warning class
        # applies here (another held Teams-capable SKU keeps the add-ons' base alive after
        # the standalone-Exchange swap), so -ReplacedSku suppresses the note identically.
        $exoTeamsAddonNote = Get-TeamsDependentAddonNote -SkuList $ctx.SkuList -SkuData $tenant.SkuData -ReplacedSku $userSuite

        $netDelta = $grossDelta - $compAddon
        # NOTE: the zero MUST be typed [decimal] -- with a bare int 0 the .NET binder can pick
        # the Math.Max(int, int) overload and silently truncate 314.40 to 314 (verified live
        # on this expression shape, PS 7.5).
        $netAnnualSave = [math]::Max([decimal]0, [math]::Round($netDelta * 12, 2))

        $actNote = if ($ctx.EmailTotal -gt 0) { " ($(Get-LoaCountPhrase -Count $ctx.EmailTotal -Singular 'email' -Plural 'emails') in the reporting period)" } else { "" }
        # Price guard on the DISPLAYED holder price (250's cubic-P2-era convention): an
        # unpriced held SKU (e.g. the HUB-channel M3 spelling, no CSP row yet) must omit
        # the parenthetical, never render a factually false "(EUR 0.00/mo)".
        $suitePriceLabel = if ($currentPrice -gt 0) { " ($([char]0x20AC)$($currentPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo)" } else { "" }

        # Audit finding 32: a standalone Exchange plan carries neither Teams nor Phone System. Asked before every card below. The
        # stored-data and DLP reasons stay on the card and keep their own markers.
        $phoneGate256 = Get-LoaTeamsPhoneGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userSuite) -TargetSkus @($targetSku)
        if ($phoneGate256.Blocked) {
            $phoneRec = [Recommendation]::new()
            $phoneRec.Tag = 'EXO_ONLY_DOWNGRADE'
            $phoneRec.Text = "Holds $(Resolve-SkuFriendlyName $userSuite)$suitePriceLabel but shows activity in email only$actNote. A move to a standalone Exchange Online plan is not proposed while the telephone service is open.$($phoneGate256.Note)$(if ($odBlocked256) { $odNote256 })$($dlpGate256.Note)"
            Set-LoaTeamsPhoneHold -Rec $phoneRec -RemovedSkus @($userSuite)
            if ($dlpBlocked256) { $phoneRec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($userSuite) }
            if ($takeOver256.Count -gt 0) { return $null }   # register item 38: a held card takes nothing over
            return $phoneRec
        }

        # BF-020 (this scenario's site of the class fixed for 255/265 in a8f6d59): Windows 365
        # Enterprise (Cloud PC) requires Intune + Entra ID P1 + Windows 10/11 Enterprise
        # (150-CloudPcUtilization.ps1:52-71). A standalone Exchange Online plan includes NONE
        # of them, so where the held suite is what supplies the prerequisites this swap does
        # not merely cost features -- it breaks the Cloud PC assignment, and the delta is not
        # recoverable spend at all (OutputWriter SUMS every fired Tier-2 rec's Savings).
        #
        # Deliberately NOT a blanket `if ($ctx.HasCpcEnterprise) { return $null }`: Office 365
        # E1 (STANDARDPACK), Office 365 E3/E5 (ENTERPRISEPACK/ENTERPRISEPREMIUM) and the
        # Business Basic/Standard family bundle neither prerequisite, so a Cloud PC holder on
        # any of them necessarily sources both from some other SKU this downgrade never
        # touches -- blocking them would silently delete a valid finding for much of the
        # trigger set. Test-SkuBundlesCpcPrereq (Helpers, shared with 255/265) answers exactly
        # "does the HELD suite supply them itself", held-first with a canonical fallback and
        # failing CLOSED on an unknown spelling.
        #
        # Placed AFTER the deference block and after $netAnnualSave/$suitePriceLabel/$actNote
        # so the conditional figure quoted below is the real netted delta, and so a seat
        # already claimed by another right-sizer collects no noise card about a downgrade
        # nobody proposed.
        #
        # A card, never a silent `return $null`: for this population most other scenarios have
        # already returned null, so a silent drop can leave the row with NO assessment (the
        # BF-026 failure class). Shape follows 215-WindowsLicenseWaste.ps1:43-66 and 255's own
        # BF-020 card -- Review + Savings=0 with the conditional figure retained in prose.
        #
        # ctx.HasCpcEnterprise is a MEASURED licence fact (UserContext.psm1 via
        # Test-CpcEnterpriseSku), so this card STATES the determination rather than hedging it.
        #
        # PR #158 (cubic finding 4) -- SURVIVORS, twin of 255's own block. "The source suite
        # supplies the prerequisites" is only half the question: if some OTHER held SKU supplies
        # them too, this swap strips nothing the Cloud PC needs. The bar is ALL THREE legs
        # because a standalone Exchange plan carries none of them, so a co-held EMS (Intune +
        # Entra, no Windows) still leaves the Cloud PC broken. Contrast 265's deliberate
        # one-leg bar, whose F1 target retains Intune and Entra -- do not unify them.
        # BF-163: the HELD-Cloud-PC term is WIDER than ctx.HasCpcEnterprise -- see the twin
        # comment in 255-E3ToE1Downgrade.ps1. That flag answers the EDITION question
        # (Test-CpcEnterpriseSku = CPC_E_ / CPC_LVL_), while this guard asks whether the seat
        # holds a Cloud PC whose licensing prerequisites this swap would strip; Windows 365
        # Frontline / Shared Use (Windows_365_S_*, renamed Windows 365 Flex in May 2026 with
        # licensing unchanged) carries the same three prerequisites and answers the edition
        # test false. Windows 365 BUSINESS stays out -- Learn states it needs no prerequisites.
        # ADDITIVE (`-or`), never a replacement, so a context that sets the flag alone keeps
        # blocking exactly as today.
        # TEXT-ONLY cross-reference for a co-fired E5 consolidation / suite inversion (M4 of
        # the scenario-logic-text audit, owner disposition 2026-11-19). BF-160 correctly
        # dropped the PRESENCE defer on E5_CONSOLIDATION (always Savings=0, keeps the suite),
        # so this card stays live -- but without the sentence 255/190 already carry, the
        # Assessment reads upgrade-to-E5 and Exchange-only downgrade as additive. BYTE-IDENTICAL
        # to $e5Xref255 / $e5Xref190 (twins rule). Leading space outside, trailing space inside.
        # Changes no figure, Confidence, Tier or FlaggedSkus.
        # CONTRACT: ContainsKey('E5_CONSOLIDATION') is forbidden on 256 except on this e5Xref
        # line (BF-138 SOURCE PIN + BF-160 SOURCE PIN). Never put it in the presence chain or
        # a collection/return guard.
        $e5Xref256 = if ($priorResults.ContainsKey('SUITE_INVERSION') -or $priorResults.ContainsKey('E5_CONSOLIDATION')) {
            "A separate E5 consolidation option appears in this assessment -- that option and this downgrade are alternative directions for this account's suite licensing, not additive actions. "
        } else { "" }

        $cpcPrereqHeld256 = @($ctx.SkuList | Where-Object { Test-CpcRequiresSuitePrereq -Sku $_ }).Count -gt 0
        $cpcSourceSupplies = ($ctx.HasCpcEnterprise -or $cpcPrereqHeld256) -and (Test-SkuBundlesCpcPrereq -Sku $userSuite -SkuData $tenant.SkuData)
        # The card names a PRODUCT, so it follows the licence actually held (255's rule).
        $cpcProductName256 = if ($ctx.HasCpcEnterprise) { 'Windows 365 Enterprise (Cloud PC)' } else { 'Windows 365 Frontline / Shared Use (Cloud PC)' }
        $cpcAllPrereqsSurvive = $false
        if ($cpcSourceSupplies) {
            $cpcSurvivors = Get-CpcPrereqSurvivors -SkuList $ctx.SkuList -RemovedSku $userSuite -SkuData $tenant.SkuData
            $cpcAllPrereqsSurvive = $cpcSurvivors.Intune -and $cpcSurvivors.Entra -and $cpcSurvivors.Windows
        }
        if ($cpcSourceSupplies -and -not $cpcAllPrereqsSurvive) {
            $cpcSuiteName = Resolve-SkuFriendlyName $userSuite
            # Round 3 (B3): this card books 0, stays at Review, keeps its stamp and returns before the leg is applied -- none of that moves -- but its PROSE follows the leg, which was read above: the figure it
            # quotes is the one the audit measured for THIS account. Netted: the net after the Intune Plan 1 deduction. Zero / NoPrice: none (the deduction consumed the saving, or Intune Plan 1 has no price).
            # An unpriced source (NeedsPlan1) has no pre-leg figure to quote either. Every other kind leaves the figure as it was (an UNKNOWN read keeps it: the card books nothing, its figure is conditional, and
            # the Unknown sentence after it asks for a rerun before acting). The evidence sentence follows the figure; with no leg (NOT RUN, or a source whose own row carries no Intune) both are empty and the card is master's bytes.
            $cpcFigure256 = $netAnnualSave
            if ($mamKind256 -eq 'Netted') { $cpcFigure256 = [decimal]$mamLeg256.NetAnnual }
            elseif ($mamNoFigure256) { $cpcFigure256 = [decimal]0 }
            $cpcFigureNote = if ($cpcFigure256 -gt 0) {
                " If the Cloud PC dependency is ruled out, the change could free approximately $([char]0x20AC)$($cpcFigure256.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
            } else { "" }
            $cpcMamNote = Get-IntuneAppProtectionSentence -Leg $mamLeg256 -TargetName (Resolve-SkuFriendlyName $targetSku)
            # PR #158 (cubic finding 5), twin of 255's wording block -- see it for the full
            # reasoning. (a) name the Windows prerequisite too where the source entitles it;
            # (b) never render Test-SkuBundlesCpcPrereq's FAIL-CLOSED default as a measured
            # determination. The "known" test needs the canonical fallback the helper itself
            # uses -- an entry-less spelling whose canonical IS described is still known.
            # (BF-107 touch-up: $suiteComponents above CARRIES that fallback now, so this is
            # duplication rather than the capability gap the note used to describe -- see the
            # matching note at the netting read; consolidating is out of scope for BF-107.)
            $cpcSi = if ($tenant.ContainsKey('SkuData') -and $tenant.SkuData) { $tenant.SkuData.SuiteIncludes } else { $null }
            $cpcCapKnown = $false
            if ($cpcSi) {
                if ($cpcSi.ContainsKey($userSuite)) {
                    $cpcCapKnown = $true
                } else {
                    $cpcCanonical = Resolve-SkuCanonicalBase -Sku $userSuite -SkuData $tenant.SkuData
                    $cpcCapKnown = ($cpcCanonical -ne $userSuite) -and $cpcSi.ContainsKey($cpcCanonical)
                }
            }
            $cpcSupplyVerb = if ($cpcCapKnown) { 'supplies' } else { 'appears to supply' }
            $cpcPrereqList = if (Test-SkuEntitlesWindowsEnterprise -Sku $userSuite -SkuData $tenant.SkuData) {
                'Microsoft Intune, Entra ID P1 and Windows 10/11 Enterprise prerequisites'
            } else {
                'Microsoft Intune and Entra ID P1 prerequisites'
            }
            # CAPITALISED, own sentence -- the bullet-splitter rule that governs
            # $caUnknownNote256 / $mdoPrecautionNote above (PR #107 class).
            $cpcUnknownNote = if ($cpcCapKnown) { "" } else {
                " The licensing data available to this audit holds no bundle detail for this spelling, so the dependency could not be confirmed and is assumed as a precaution."
            }
            $cpcRec = [Recommendation]::new()
            $cpcRec.Tag = 'EXO_ONLY_DOWNGRADE'
            # Producer half of the class-(b) double-claim contract: $userSuite is only the
            # FIRST qualifying suite in SkuList, so a claim keyed to the tag alone reads as
            # a claim on every suite the account holds. Naming the SKU lets a consumer tell
            # this seat apart from a co-held one -- 260-BizPremiumSecurityWaste's
            # SKU-precise defer is the current consumer.
            $cpcRec.Metadata.FlaggedSkus = [string[]]@($userSuite)
            # PR S6 (assessment-text plan, Task 7): same 44-word blocker run-on as 255's and
            # 265's twins, split at the same boundary. Facts, hedged verb and conditional
            # prerequisite list all unchanged.
            # e5Xref256 carries its own leading space when open; gate-off (empty) keeps
            # the pre-xref byte string -- no literal space before the interpolation.
            $cpcRec.Text = "Holds $cpcSuiteName$suitePriceLabel but shows activity in email only$actNote. This account also holds $cpcProductName256, and $cpcSuiteName $cpcSupplyVerb its $cpcPrereqList. A standalone Exchange Online plan does not include them, so acting on this downgrade would break the Cloud PC assignment.$cpcUnknownNote Review whether the Cloud PC is still required, or whether its prerequisites would be sourced separately.${e5Xref256}$cpcFigureNote$cpcMamNote"
            if ($tenant -and $tenant['IncludeAssessmentText']) { $cpcRec.Metadata.Presentation = @{ CloudPcBlocked=$true } }
            # No figure beside a held DLP right: the Cloud PC is then not the only open question.
            if ($dlpBlocked256) {
                if ($cpcFigureNote) { $cpcRec.Text = $cpcRec.Text.Replace($cpcFigureNote, '') }
                $cpcRec.Metadata['RemediationIneligible'] = $true
                $cpcRec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($userSuite)
            }
            # The request to check the numbers belongs to a move that is proposed, so not beside a held DLP right.
            $cpcRec.Text += if ($dlpBlocked256) { $dlpGate256.Note } else { "$($dlpGate256.Note)$($phoneGate256.Note)" }
            $cpcRec.Savings = 0
            $cpcRec.Confidence = 'Review'
            $cpcRec.Tier = 2
            if ($takeOver256.Count -gt 0) { return $null }   # register item 38: a card at EUR 0 takes nothing over
            return $cpcRec
        }

        # LANE B (B2, round 2) -- what the Intune leg does to the figure and the card, decided HERE: after every blocker above (the Cloud PC card has returned) and before any sentence that
        # quotes the figure. $netBeforeMam256 is the figure as the Entra ID P1 / Defender for Office 365 netting left it; $wouldBook256 says whether, but for the evidence, the confident card
        # would be written.
        #   NOT RUN, ABSENT, NOT COVERED, POSSIBLE, a licence that keeps Intune: the figure stands (POSSIBLE asks for Review).
        #   Netted:         the loaded Intune Plan 1 price is deducted once from the monthly saving, and the net is booked at Review (the Plan 2 comparison below nets it too).
        #   Zero / NoPrice: nothing is booked (the deduction takes the whole saving, or Intune Plan 1 has no price on file): the review card, no figure and no euro badge (not the "Annual cost"
        #                   sentence of the review arm either), the reason in words.
        #   UNKNOWN:        Savings 0 at Review, no deduction on a guess, the figure only as a comparison sentence.
        $netBeforeMam256 = $netAnnualSave
        $wouldBookBeforeOd256 = ($netAnnualSave -gt 0 -and -not $activationsUncertain -and -not $mdoUnpricedNoSaving -and $suiteBundleKnown)
        # Audit finding 26: stored OneDrive data no remaining licence is shown to hold withholds the booking; $odZeroed256 marks the card that reason alone zeroes.
        $odZeroed256 = ($wouldBookBeforeOd256 -and $odBlocked256)
        $wouldBook256 = ($wouldBookBeforeOd256 -and -not $odBlocked256)
        if ($mamKind256 -eq 'Netted') { $netAnnualSave = [decimal]$mamLeg256.NetAnnual }
        elseif ($mamNoFigure256) { $netAnnualSave = [decimal]0 }
        # A card the evidence zeroes claims no licence; master's own zero cards (the unverified run, the desktop activation, the Cloud PC card) keep the stamp they have.
        $mamZeroed256 = ($wouldBook256 -and ($mamWithhold256 -or $mamNoFigure256))
        # Audit finding 26: why an unmeasured drive does not stop THIS booking. Only on the card that books; a card the Intune leg leaves without a figure has no booking to explain.
        $odKeeperClause256 = if ($odState256 -eq 'SeatUnmeasured' -and $wouldBook256 -and -not $mamZeroed256) {
            " Another license that stays on this account ($(Resolve-SkuFriendlyName $odKeeper256.SupplierSku)) includes at least as much OneDrive storage as the one removed."
        } else { "" }

        $rec = [Recommendation]::new()
        $rec.Tag = 'EXO_ONLY_DOWNGRADE'
        if ($ctx.CaScopeEvidence -and ($bundlesEntraP1 -or $bundlesEntraP2) -and -not $survivesEntra256) {
            $rec.Metadata.CaScopeNote = (Get-LoaCaEvidenceView $ctx).General.Note
            $rec.Metadata.CaReplacement = $caPrice256 -gt 0
        }
        # Same producer contract as the Cloud PC card above -- both exits must stamp, or a
        # consumer's SKU-precise defer silently reads "no claim" on whichever path fired.
        $rec.Metadata.FlaggedSkus = [string[]]@($userSuite)
        if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Target=$targetSku; ReplacementCoverage=($compAddon -gt 0) } }

        # $mdoUnpricedNoSaving forces the else arm rather than zeroing afterwards: the else arm
        # already IS the "review this, no figure" shape (Savings 0, Confidence Review), so
        # reusing it keeps one code path for one meaning instead of a confident-branch text
        # that promises a saving the rec then does not book.
        if ($netAnnualSave -gt 0 -and -not $activationsUncertain -and -not $mdoUnpricedNoSaving -and $suiteBundleKnown -and -not $odBlocked256 -and -not $dlpBlocked256) {
            # Lane B (B2, round 2): an UNKNOWN read withholds the saving, so the figure is a comparison and carries no label the euro badge matches; the evidence sentence stands
            # before the closing sentence either way.
            $moneyTail256 = " Potential annual savings: $([char]0x20AC)$($netAnnualSave.ToString('N2', [cultureinfo]::InvariantCulture))"
            if ($mamWithhold256) { $moneyTail256 = Get-IntuneAppProtectionSentence -Leg $mamLeg256 -Form Conditional -Annual $netBeforeMam256 }
            # Same space contract as 255's ` ${e5Xref255}$moneyTail255`: a literal space before
            # the interpolation, and the money tail trimmed of its own leading space so a
            # gate-on card does not render "actions.  Potential". Gate-off stays a single
            # space before the money sentence (byte-identical to the pre-xref form once the
            # TrimStart undoes moneyTail256's baked-in leading space).
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $userSuite)$suitePriceLabel but shows activity in email only$actNote -- zero Teams, desktop apps, SharePoint, or OneDrive. $(Resolve-SkuFriendlyName $targetSku) ($([char]0x20AC)$($targetPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) may be worth considering.$routingNote$caUnknownNote256$mdoPrecautionNote$complianceNote$survivorNote256$odNote256$odDisclosure256$odKeeperClause256$mamNote256$exoTeamsAddonNote$($dlpGate256.Note)$($phoneGate256.Note) ${e5Xref256}$($moneyTail256.TrimStart())"
            # a deduction, a policy whose reach is open, and an UNKNOWN read are each evidence of less strength than the figure alone
            $rec.Savings = if ($mamWithhold256) { [decimal]0 } else { $netAnnualSave }; $rec.Confidence = if ($mamForcesReview256 -or $phoneGate256.State -eq 'Quiet') { 'Review' } else { 'Medium' }; $rec.Tier = 2
        } else {
            $uncertainNote = if ($hasDesktopActivation) {
                " Desktop Office is activated on at least one Windows/Mac device despite zero desktop app usage in the report window -- a real dependency the activity report cannot see may exist; verify before any change."
            } elseif (-not $activationsVerifiable) {
                " The Office activations report was unavailable for this run, so a desktop Office dependency could not be ruled out -- verify the user's activation count before any change."
            } else { "" }
            $annualCost = [math]::Round($currentPrice * 12, 2)
            # Same guard on the closing figure: no "Annual cost: EUR 0.00" for an unpriced SKU. Lane B (B2, round 2): and none on a card the Intune leg zeroes with no figure (Zero / NoPrice):
            # its reason is in words, as on 255's and 260's, and a euro badge on it (the euro-badge extractor lifts this sentence) would put a figure where the owner's rule wants none. A card
            # master already writes at Savings 0 (this arm for a reason of its own: $wouldBook256 is false) keeps the sentence it always had.
            # Audit finding 26: nor on a card the stored OneDrive data zeroes ($odZeroed256), for the same reason.
            $annualCostNote = if ($currentPrice -gt 0 -and -not ($wouldBook256 -and $mamNoFigure256) -and -not $odZeroed256 -and -not $dlpBlocked256) { " Annual cost: $([char]0x20AC)$($annualCost.ToString('N2', [cultureinfo]::InvariantCulture))." } else { "" }
            # BF-107 (cubic P2) -- the disclosure half of the carry above. Wording follows this
            # file's own $cpcUnknownNote: cause-neutral ("the licensing data available to this
            # audit"), since the spelling being absent from the catalogue is the observable
            # fact whatever the reason. Own CAPITALISED sentence for the bullet-splitter rule
            # that governs $caUnknownNote256 / $mdoPrecautionNote above (PR #107 class).
            # Renders on the unpriced-and-unknown case too, which is correct: there the
            # missing price and the missing bundle detail are two separate reasons no figure
            # is stated, and only this sentence names the second.
            $bundleUnknownNote = if (-not $suiteBundleKnown) {
                " The licensing data available to this audit holds no bundle detail for this license edition, so any identity or security add-ons it includes could not be netted out and no savings figure is stated here."
            } else { "" }
            # $mdoUnpricedNote renders only in this arm by construction -- the flag that sets it
            # is the same flag that forces this arm, so adding it to the confident text above
            # would be dead code.
            # When the xref is open, trim the leading space off $annualCostNote so the
            # trailing space inside $e5Xref256 is the only separator ("actions. Annual…").
            # Gate-off keeps $annualCostNote's own leading space and the pre-xref bytes.
            $annualCostSplice256 = if ($e5Xref256 -and $annualCostNote) { $annualCostNote.TrimStart() } else { $annualCostNote }
            $moveLine256 = if ($dlpBlocked256) {
                "A standalone $(Resolve-SkuFriendlyName $targetSku) carries no Exchange data loss prevention right, so the move is not proposed while this is open."
            } else { "A standalone $(Resolve-SkuFriendlyName $targetSku) may be worth reviewing." }
            $moveLine256 += if ($dlpBlocked256) { $dlpGate256.Note } else { "$($dlpGate256.Note)$($phoneGate256.Note)" }
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $userSuite)$suitePriceLabel but shows activity in email only$actNote. $moveLine256$routingNote$uncertainNote$caUnknownNote256$mdoPrecautionNote$mdoUnpricedNote$bundleUnknownNote$complianceNote$survivorNote256$odNote256$mamNoteNoFigure256$exoTeamsAddonNote${e5Xref256}$annualCostSplice256"
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        }

        if ($mamZeroed256 -or $odZeroed256) { $rec.Metadata.Remove('FlaggedSkus') }
        # Audit finding 26 (roadmap R1): a card that says "migrate or retain the data first" must not feed the Exchange-only remediation package (010's idiom; OutputWriter drops the
        # tag from a row whose every card of it is marked and books nothing).
        if ($odBlocked256) { $rec.Metadata['RemediationIneligible'] = $true }
        # Audit finding 37: a held card claims no license and feeds no remediation package.
        if ($dlpBlocked256) {
            $rec.Metadata.Remove('FlaggedSkus')
            $rec.Metadata['RemediationIneligible'] = $true
            $rec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($userSuite)
        }

        # Task B3 parity review (2026-07-20): NOT consolidated onto the shared
        # Get-HoldDisclosure helper. Two structural reasons: (1) a CONFIRMED hold here is
        # never disclosed via a CAUTION+demote suffix at all -- it silently reroutes the
        # recommendation TARGET from Plan 1 to Plan 2 ($plan2Why/$needsPlan2 above), an
        # entirely different mechanism than the helper's append-a-caution-sentence
        # contract; (2) the unverified-EXO note below is NOT a single fixed sentence --
        # it has four wording variants driven by this scenario's own savings math
        # (whether the confident branch booked a figure, whether a Plan 2 price exists,
        # whether the Plan 2 alternative would actually be worthwhile), none of which the
        # helper's generic text can express. Reusing the helper here would either lose the
        # figure-comparison content or require re-deriving it locally regardless, so the
        # bespoke logic stays.
        #
        # DR-014 (deep-review Task 6): the archive/hold routing that picks the target above
        # assumed IsLitigationHold/ArchiveStatus are confirmed-clear -- on a run where
        # Exchange Online was not connected, UserContext.psm1 defaults those two to
        # false/absent (the "not blocked" default), not a confirmed clean read. (Deliberately
        # NOT including HasArchiveMailbox in that list, as an earlier version of this comment
        # did: it is Graph-sourced via the mailboxUsage report, UserContext.psm1:227-228, not
        # EXO -- which is exactly why the unmeasured-SIZE state needed its own BF-022c leg
        # rather than being covered here.)
        #
        # The disclosure is only meaningful while Plan 1 is the CURRENT target: once anything
        # has already routed the target to Plan 2 -- a hold, an archive, an oversized mailbox,
        # or (since BF-022c) a size that could not be measured at all -- Plan 2 carries the
        # hold and archive entitlements plus the 100 GB ceiling, so it absorbs the ambiguity
        # and there is nothing left to disclose.
        #
        # BF-022d (owner decision, Bruno 2026-08-17 -- SUPERSEDES the original "Savings stays
        # booked at the Plan 1 figure (money/hold policy)" position): the email-only premise
        # IS Graph-measured and independent of EXO, and that is what justifies FIRING the
        # finding at all. But the Plan-1-vs-Plan-2 target choice is precisely what EXO would
        # have verified, and it is the target that sets the AMOUNT -- so an unverified run was
        # booking a figure chosen by an unread input. Both figures still render in prose
        # (computed with the same netting math, never an invented number), Confidence demotes
        # to Review, and Savings books 0 until the hold and archive status is confirmed. The
        # narrowness is the design: this zeroing deliberately does NOT extend to a Plan-2
        # routed rec (see the paragraph above), and the MDO leg's own unverified-EXO exposure
        # is closed at its own site by BF-022b, not here.
        #
        # Adversarial review item 1 (pre-PR, HIGH): this note used to fire unconditionally
        # regardless of which branch above actually fired. The else-branch (activations
        # uncertain, or the Plan 1 delta itself is zero/negative) books Savings=0 and never
        # asserts $netAnnualSave in its own text -- so citing "rather than EUR <netAnnualSave>"
        # referenced a figure the rec never claimed. Gate the two-figure comparison on the
        # CONFIDENT branch actually having booked it ($rec.Savings -gt 0); the else-branch gets
        # a figure-free disclosure instead -- the hold/archive gap is still surfaced, just
        # without inventing a referent for a number nobody promised.
        if ((-not $exoVerified) -and (-not $needsPlan2)) {
            if ($rec.Savings -gt 0) {
                $eur = [char]0x20AC
                $plan2Price = Get-SkuMonthlyPrice 'EXCHANGEENTERPRISE'
                # BF-022d: every variant in this arm had booked a figure, so each must now say
                # it no longer does. Shared tail rather than three edits, and a LOWERCASE
                # continuation of the note's own sentence, never a new capitalised one: fix
                # wave 2 (2026-07-25) pins this note as ONE self-contained callout, because
                # formatRecBody's isCallout tags only the sentence carrying the NOTE: token --
                # a second sentence loses it and renders as a dangling bullet ABOVE its own
                # callout. The capitalisation rule that governs $caUnknownNote256 /
                # $mdoPrecautionNote above therefore INVERTS inside a callout, which is why
                # those two are separate sentences and this one is not.
                $bookingTail = " -- no saving is booked for this account until the hold, retention and archive status is confirmed; verify before acting."
                # cubic round-1 (item 6, 2026-07-19): an unpriced EXCHANGEENTERPRISE row
                # (Get-SkuMonthlyPrice returns 0) would otherwise subtract 0 from the current
                # price below and compute a garbage "Plan 2 saves the full Plan 1 price"
                # delta -- guard against it with a figure-free variant instead (mirrors the
                # price-guard convention already used elsewhere in this codebase, e.g.
                # 275/026/106's unpriced-target branches).
                if ($plan2Price -le 0) {
                    $exoUnverifiedNote = " NOTE: Exchange Online mailbox data is not available for this account, so hold, retention and archive status could not be verified -- if any applies, the correct downgrade target is Exchange Online Plan 2 instead; a Plan 2 savings figure is unavailable because it is not in the current price list$bookingTail"
                } else {
                    $plan2GrossDelta = $currentPrice - $plan2Price
                    # Lane B (B2, round 2): the primary figure is the net of the Intune Plan 1 deduction, so the figure it is compared with is too -- and a Plan 2 figure the deduction consumes
                    # is never quoted (the existing 'may not be worthwhile' variant below says so instead).
                    $plan2NetDelta = $plan2GrossDelta - $compAddon - $mamDeduction256
                    $plan2NetAnnualSave = [math]::Max([decimal]0, [math]::Round($plan2NetDelta * 12, 2))
                    $exoUnverifiedNote = if ($plan2NetAnnualSave -gt 0) {
                        " NOTE: Exchange Online mailbox data is not available for this account, so hold, retention and archive status could not be verified -- if any applies, the correct downgrade target is Exchange Online Plan 2 instead (annual saving approximately $eur$($plan2NetAnnualSave.ToString('N2', [cultureinfo]::InvariantCulture)) rather than $eur$($netAnnualSave.ToString('N2', [cultureinfo]::InvariantCulture)))$bookingTail"
                    } else {
                        " NOTE: Exchange Online mailbox data is not available for this account, so hold, retention and archive status could not be verified; if any applies, downgrading to Exchange Online Plan 2 instead may not be worthwhile at this price difference$bookingTail"
                    }
                }
            } else {
                $exoUnverifiedNote = " NOTE: Exchange Online mailbox data is not available for this account, so hold, retention and archive status could not be verified."
            }
            $rec.Text += $exoUnverifiedNote
            $rec.Confidence = 'Review'
            # ORDER IS LOAD-BEARING: both the arm selection above ($rec.Savings -gt 0) and the
            # note wording read the PRE-zero value, so the zeroing must come last. Moving it
            # above the note construction silently collapses every figure-bearing variant into
            # the figure-free else arm (pinned by mutation).
            if ($rec.Savings -gt 0) { $rec.Savings = 0 }
        }
        # Register item 36: only a BOOKED move withdraws 070's claim on the licences that stay with the standalone Exchange plan (after every zeroing above).
        # Invoke-Scenarios settles it after its hold steps (Helpers' Complete-LoaMoveClaim): a hold can still take this card's saving.
        if (@($keptDuplicates256).Count -gt 0 -or $reattributed256.Count -gt 0) { $rec.Metadata['PendingKeptDuplicates'] = @{ Skus = [string[]]@($keptDuplicates256); MovedSku = [string]$userSuite; TargetSku = [string]$targetSku; Reattributed = $reattributed256 } }
        # Register item 38: beside a booked 255 or 090 card on this suite, only a card that books MORE is written; the engine withdraws theirs once the holds have run.
        if ($takeOver256.Count -gt 0) {
            [decimal]$earlier256 = 0
            foreach ($takeCard256 in $takeOver256) { $earlier256 += [decimal]$takeCard256.Savings }
            if ([decimal]$rec.Savings -le $earlier256) { return $null }
            $rec.Metadata['PendingTakeOver'] = $takeOver256.ToArray()
            $rec.Metadata['TakeOverTargetSku'] = [string]$targetSku
        }
        return $rec
    }
}
