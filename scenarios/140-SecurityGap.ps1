# 140-SecurityGap.ps1 - Security & Compliance coverage gaps and upsells
# Source: M365-LOA.ps1 lines 5505-5635
@{
    Tag = 'SECURITY_GAP'; Category = 'Security Gap'; Tier = 3; Confidence = 'Review'; Priority = 140
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if (-not $ctx.Capabilities) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }
        # Kiosk-shape accounts (covered by 028-DeviceAccount) are not productivity
        # users; Defender-stack gap analysis does not apply.
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $userCaps = $ctx.Capabilities
        $businessNoSecurity = $tenant.SkuData.BusinessNoSecurity
        $businessPremiumSkus = $tenant.SkuData.BusinessPremiumSkus

        $onBusinessNoSec = @($ctx.SkuList | Where-Object { $_ -in $businessNoSecurity }).Count -gt 0
        # BF-053: held-OR-canonical here too. This and $isSPB below answer the SAME question and
        # keeping them in agreement is the whole premise of that fix -- widening only one would
        # have re-created the disagreement in the opposite direction.
        $onBusinessPrem  = @($ctx.SkuList | Where-Object {
            ($_ -in $businessPremiumSkus) -or
            ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $businessPremiumSkus)
        }).Count -gt 0

        $hasFullDefenderStack = ($userCaps.MdoP2 -and $userCaps.MdeP2OrBusiness -and $userCaps.Mdi -and $userCaps.MdcApps)
        $hasAnyDefenderCap = ($userCaps.MdoP1 -or $userCaps.MdoP2 -or $userCaps.MdeP1 -or $userCaps.MdeP2OrBusiness)
        $hasFlwDefender = @($ctx.SkuList | Where-Object { $_ -in $tenant.SkuData.FlwDefenderSkus }).Count -gt 0

        # 2026-07-16/17: fork labeling / broken-premise guard, cubic rounds 2-3. A security-
        # investment ask on an account already claimed for license removal or conversion
        # contradicts that claim's premise. Trigger tags are the removal/conversion routes
        # that land in priorResults before Priority 140 (dormancy family 030/040/050,
        # shared-mailbox conversion 040, mail-contact conversion 135). ONBOARDING_WATCH and
        # STALE_SIGNIN stay excluded (no removal proposed). Savings-aware (cubic round 3,
        # same idiom as 256's TEAMS_UNBUNDLING deference): several of these tags also carry
        # retained/review-only branches with Savings=0 (e.g. hold-blocked dormant accounts
        # whose card says the license must be KEPT) -- only a prior rec that actually booked
        # savings constitutes a proposed removal/conversion, so tag presence alone must not
        # trigger the retention note.
        # LEGACY_SERVICE (2026-10-03, the opposite-Exchange-routes follow-up, round 2): 130's
        # booked replacement converts this account's whole stack to one Exchange plan, so the note
        # is true beside it -- and since 135's conversion books 0 beside a booked 130 (it stays as a
        # comparison), without this term the note vanished from 40 sweep seats where it still held.
        # GUEST_REVIEW (2026-10-04): 125's guest review proposes replacing or removing this account's
        # licences, so the note is true beside it too -- and beside a booked guest review 130 now
        # books nothing, so on a guest using POP3, IMAP or SMTP the note had vanished with 130's
        # booked replacement (68 sweep seats). Savings-aware like every term here.
        $dgRemovalTags = @('DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'NO_ACTIVITY',
            'BACKGROUND_SYNC', 'NEVER_SIGNED_IN', 'SHARED_MBX_CANDIDATE', 'FORWARDING_MAILBOX', 'LEGACY_SERVICE',
            'GUEST_REVIEW')
        $dgRemovalClaimed = $false
        foreach ($dgTag in $dgRemovalTags) {
            if ($priorResults.ContainsKey($dgTag) -and
                @($priorResults[$dgTag] | Where-Object { $_.Savings -gt 0 }).Count -gt 0) { $dgRemovalClaimed = $true; break }
        }
        $dormancyGapNote = if ($dgRemovalClaimed) {
            "A separate assessment already proposes removing or converting this account's license -- the options below apply only if the account is retained with its own license. "
        } else { "" }

        # SECURITY_GAP ("no protection at all") is only meaningful when the user's stack
        # doesn't already deliver full Defender coverage -- gated on $hasFullDefenderStack.
        # DEFENDER_REVIEW (below) is evaluated independently of this gate -- see its comment
        # block for why a full-stack user is exactly the case that should NOT be excluded.
        if (-not $hasFullDefenderStack) {
            # No protection at all
            if ($onBusinessNoSec -and -not $hasAnyDefenderCap -and -not $onBusinessPrem -and -not $hasFlwDefender) {
                # Task C9 (item 11): a subject built from a ';'-joined list took a singular
                # verb regardless of how many SKUs were joined ("Basic; Standard includes no
                # ..."). $bizSku now carries its own verb, agreeing with the actual count.
                $bizNames = @($ctx.SkuList | Where-Object { $_ -in $businessNoSecurity } | ForEach-Object { Resolve-SkuFriendlyName $_ })
                # Task C9 fix wave 1 (FIX 3): natural-English join for any count -- plain
                # "-join ' and '" renders "A and B and C" for 3+ SKUs. Not currently reachable
                # (the matched SKU family is effectively mutually exclusive per tenant
                # edition), but trivially wrong if that ever changes. 1- and 2-item output
                # stays byte-identical (a 1-item array joined with any separator collapses to
                # the single element regardless of separator -- existing tests pin both).
                $bizJoined = if ($bizNames.Count -le 2) {
                    $bizNames -join ' and '
                } else {
                    "$($bizNames[0..($bizNames.Count - 2)] -join ', ') and $($bizNames[-1])"
                }
                $bizSku = if ($bizNames.Count -gt 1) { "$bizJoined include" } else { "$bizJoined includes" }
                # Defender Suite for Business is an add-on to Microsoft 365 Business Premium ONLY.
                # Recommending it for Business Basic/Standard users is misleading -- those users
                # must first upgrade to Business Premium. List standalone Defender for Business
                # as the directly-attachable option, and surface the upgrade path explicitly.
                # Batch 3 Item 8: one exposure clause so 167 SKU-identical cards become
                # individually gradable. RC2: device half gates on tenant.ManagedDevicesLoaded,
                # email half on the ActivityData token. EmailTotal counts email ACTIONS -- the
                # text must not claim "received".
                $sgDevicesLoaded = $tenant -and $tenant.ContainsKey('ManagedDevicesLoaded') -and $tenant.ManagedDevicesLoaded
                $sgActivityLoaded = $tenant -and $tenant.AvailableData -contains 'ActivityData'
                $sgExposureParts = @()
                if ($sgDevicesLoaded) { $sgExposureParts += "$($ctx.ManagedDeviceCount) Intune-enrolled device$(if ($ctx.ManagedDeviceCount -eq 1) { '' } else { 's' })" }
                if ($sgActivityLoaded) { $sgExposureParts += "$(Get-LoaCountPhrase -Count $ctx.EmailTotal -Singular 'email action') in the period" }
                $sgExposureNote = if ($sgExposureParts.Count -gt 0) { " Exposure for this user: $($sgExposureParts -join ', ')." } else { "" }
                # Batch 3 Item 11b (inverted from the spec: 110 runs before 140, so the
                # cross-reference must live HERE, looking back at 110's tag). Bundling claim
                # verified against M365SkuData.json (M365_DEFENDER_SUITE_BUSINESS SuiteIncludes
                # contains AAD_PREMIUM_P2) and its planCapabilities entry (EntraIdTier = "P2").
                # Plan B item 4 (collapse): the standalone "Defender Suite requires Business
                # Premium base / Option 1 is the prerequisite" Note that used to sit in
                # $rec.Text unconditionally is folded into THIS cross-ref -- the Suite is only
                # load-bearing on the joint-resolution path (RISK_CA co-fired). When RISK_CA
                # did NOT fire, $sgRiskCaNote stays "" and the Suite is not mentioned at all
                # (the :94 anti-upsell rule -- Option 1/Option 2 already give both remedy halves).
                # This note is now self-contained: it names the Suite once (no "named above"),
                # cites Option 1 once, and states the base-license prerequisite the dropped
                # Note used to carry.
                # 2026-07-27 deliverable review (Bruno): compressed (~68 -> ~45 words); the
                # base-license prerequisite is implied by "Option 1 plus" (Option 1 IS the
                # Business Premium upgrade) and "review the two assessments jointly" dropped.
                # Both PR #111 pinned substrings survive verbatim: 'includes Entra ID P2' and
                # 'standalone Entra ID P2 is not additionally needed'.
                $sgRiskCaNote = if ($priorResults.ContainsKey('RISK_CA_COMPLIANCE')) {
                    " Related: this user also has a separately-assessed identity-protection gap (risk-based Conditional Access without Entra ID P2). Option 1 plus the Microsoft Defender Suite for Business Premium add-on -- which includes Entra ID P2 -- would resolve both gaps; with that route, standalone Entra ID P2 is not additionally needed."
                } else { "" }
                $rec = [Recommendation]::new()
                $rec.Tag = 'SECURITY_GAP'
                # RC7 ordinal 50: Option 2 previously named only Defender for Business, which
                # is endpoint-only (Microsoft Learn mdb-overview/mdb-faq) -- a customer choosing
                # it alone would still have the email half of the stated gap (no endpoint OR
                # email threat protection) wide open. Now names the email-side standalone
                # remedy (MDO P1) alongside it so both halves of the gap have a path.
                # Task C2 (item 7): the sentence splitter is (?<=[.!?])\s+(?=[A-Z]) -- a
                # sentence starting "(1)" can never split since "(" is not [A-Z]. Reshaped
                # from "Options: (1) ... or (2) ..." into two Option N: sentences so each
                # remedy renders as its own bullet.
                # 2026-07-26 factual correction: this said the SKU "includes no endpoint or
                # email threat protection". The email half was wrong -- per Microsoft Learn
                # ("All subscriptions in Microsoft 365 for business include the built-in
                # security features for all cloud mailboxes against malware, spam, and
                # phishing (spoofing) in email"), every Exchange Online plan carries the
                # built-in rung of the MDO ladder (built-in -> P1 -> P2), on by default. The
                # customer's mail IS being filtered today; the genuine gap is the P1 layer
                # (Safe Links, Safe Attachments, impersonation protection, real-time
                # detections). Claiming zero protection is both untrue and easy for an admin
                # to disprove in one look at the portal, which discredits the finding.
                # The "Defender for Business alone covers endpoints only, not email" sentence
                # is CORRECT and deliberately kept WHERE THE PITCH EXISTS: MDB is an endpoint
                # solution (Learn: "threats on devices"), which is exactly why Option 2 needs
                # MDO P1 too. Not to be confused with the Defender SUITE for Business Premium
                # add-on, which does include MDO P2 -- that is the separate note further below.
                #
                # 2026-07-27 deliverable review (Bruno): the exposure line said "0 Intune-
                # enrolled devices" while Option 2 pitched buying an ENDPOINT product for those
                # non-existent endpoints. With a MEASURED zero ($sgDevicesLoaded and count 0),
                # Option 2 now leads with the email half and turns Defender for Business into a
                # verify-first clause -- 0 enrolled devices does not prove no devices exist
                # (BYOD/unmanaged estates are invisible to Intune), so the endpoint question is
                # redirected, not dismissed. The clarifier sentence renders only where DfB is
                # actually pitched (the PR #119 KEEP guard protects the FACT, not an
                # unconditional render). Unmeasured devices keep the full pitch (RC2).
                #
                # B6 (PR-A coherence): MDO P1 is mailbox-layer protection, so pitching it on an
                # account Microsoft 365 hosts no mailbox for contradicts the same assessment's
                # own mailbox-location finding. BOTH arms pitch it, and a no-cloud-mailbox
                # account can reach EITHER, so both are gated -- gating one would leave the
                # contradiction live on the other path. Test-NoCloudMailbox is POSITIVE form,
                # so 'Unknown' (sweep failed / -SkipEXO) and every pre-#125 fixture keep the
                # unchanged pitch. The ENDPOINT half survives in both arms: endpoints exist
                # regardless of where the mailbox lives, and deleting that remedy would trade
                # one wrong claim for a missing one. TEXT-ONLY -- ComplianceCost is hard-set
                # to 0 on this card either way.
                $sgNoMailbox140 = Test-NoCloudMailbox -Ctx $ctx
                $sgMdoNaSentence140 = "This account has no Exchange Online mailbox, so mailbox-layer protection such as MDO P1 does not apply to it."
                $sgZeroDevices = $sgDevicesLoaded -and $ctx.ManagedDeviceCount -eq 0
                $sgOption2 = if ($sgZeroDevices) {
                    if ($sgNoMailbox140) {
                        "Option 2: Defender for Business would add endpoint protection, but no Intune-enrolled devices were found for this user -- verify whether unmanaged devices are in use before adding endpoint licensing. $sgMdoNaSentence140"
                    } else {
                        "Option 2: add standalone MDO P1 for email. Defender for Business would add endpoint protection, but no Intune-enrolled devices were found for this user -- verify whether unmanaged devices are in use before adding endpoint licensing."
                    }
                } elseif ($sgNoMailbox140) {
                    # The PR #119 KEEP guard protects the FACT that Defender for Business is
                    # endpoint-only, and it still renders here because DfB is still pitched.
                    "Option 2: add standalone Defender for Business for endpoints. Defender for Business alone covers endpoints only, not email. $sgMdoNaSentence140"
                } else {
                    "Option 2: add standalone Defender for Business for endpoints, plus standalone MDO P1 for email. Defender for Business alone covers endpoints only, not email."
                }
                # IMPORTANT 4 (PR-A final wave): B6 gated Option 2's MDO P1 pitch but left
                # Option 1 selling it unconditionally in the SAME rec.Text -- rendered as
                # bullets the reader sees the not-applicable note and the upsell side by side.
                # B6's own rationale (gating one arm leaves the contradiction live on the
                # other) reaches Option 1 too. MINIMUM CHANGE: the Business Premium option and
                # every other thing it adds stay; only the mailbox-layer item drops on the
                # path where Microsoft 365 hosts no mailbox for it to protect.
                $sgOption1 = if ($sgNoMailbox140) {
                    'Option 1: upgrade to Microsoft 365 Business Premium, which adds Defender for Business, Intune and Entra ID P1.'
                } else {
                    'Option 1: upgrade to Microsoft 365 Business Premium, which adds Defender for Business, MDO P1, Intune and Entra ID P1.'
                }
                $rec.Text = "$dormancyGapNote$bizSku only the built-in mailbox protection (anti-spam, anti-malware, spoof protection) and no managed endpoint security. $sgOption1 $sgOption2$sgExposureNote$sgRiskCaNote"
                $rec.ComplianceCost = 0; $rec.Confidence = 'Review'; $rec.Tier = 3
                $results.Add($rec)
            }
        }

        # DEFENDER_REVIEW: arbitrage analysis on stacked standalone Defender add-ons.
        #
        # An LOA is about right-sizing and reclaim, not security upsell. The previous
        # logic fired DEFENDER_REVIEW for any user with partial Defender coverage
        # (~658 firings on one reference tenant) and recommended adding the
        # missing capabilities -- pure upsell framing with no number to act on.
        #
        # New logic: only fire when the user holds >=2 atomic Defender add-ons stacked
        # on a base where Defender Suite consolidation is realistic (M365 E3 / SPB).
        # Compute the actual arbitrage between the stack cost and the equivalent
        # Defender Suite cost, and surface the delta as a real LOA finding.
        #
        # Deliberately evaluated OUTSIDE the $hasFullDefenderStack gate above: a user
        # whose stacked standalone add-ons already deliver full-stack coverage (e.g. E3 +
        # MDATP_XPLAT + THREAT_INTELLIGENCE + ATA + ADALLOM_STANDALONE, all four add-ons
        # present) is exactly the biggest consolidation win in this scenario -- paying for
        # 4 separate add-ons instead of one suite. The prior nesting inside
        # `if (-not $hasFullDefenderStack)` excluded that user from ever being considered,
        # suppressing the single largest arbitrage case this scenario exists to find.
        # $hasFullDefenderStack remains the correct gate for SECURITY_GAP only (the "you're
        # missing coverage" finding legitimately should not fire when coverage is complete).
        #
        # Users on Business Basic / Standard / EXO Plan 1 with stacked add-ons: no
        # consolidation path without a base upgrade, so don't fire here -- that's
        # out of LOA scope. Users on SPB/E3 with 0-1 add-ons: nothing to arbitrage,
        # don't fire (drops the previous upsell-noise firings).
        # SKU partnumbers per Microsoft Learn licensing-service-plan-reference.
        # MDE_LITE is a service-plan name (not a user-purchasable SKU), so it never
        # appears in $ctx.SkuList -- the actual P1 SKU is DEFENDER_ENDPOINT_P1.
        $atomicDefenderAddOns = @(
            'MDATP_XPLAT', 'WIN_DEF_ATP', 'DEFENDER_ENDPOINT_P1', 'DEFENDER_ENDPOINT_P2',
            'ATP_ENTERPRISE', 'THREAT_INTELLIGENCE',
            'ATA',
            'ADALLOM_STANDALONE', 'ADALLOM_O365',
            'AAD_PREMIUM_P2'
        )
        # Single-claimant vs 070-DuplicateDetection (Priority 70, runs first): the
        # E3-family suiteIncludes carry ATP_ENTERPRISE since the July 2026 packaging
        # flip, so 070 routinely flags the standalone MDO P1 next to E3 at full cost
        # (with its own rollout-timing caveat). Counting a 070-claimed add-on into this
        # arbitrage stack booked the same euros twice AND framed a remove-as-redundant
        # SKU as consolidation material. Exclude per SKU -- mirrors 230-DefenderOverlap's
        # identical defer on the same SKU (external-review money batch, 2026-07-12).
        # NON_HUMAN_PREMIUM (2026-10-05, found by the same-seat guard on this round's Defender
        # stack): 025's whole-account downgrade of a retained shared mailbox to Exchange Online
        # Plan 2 books the whole priced stack less Plan 2 and stamps every priced licence on it,
        # these add-ons included (only on its booked arm), so consolidating them counted the
        # same euros again -- 590.64 + 72.60 on a 673.44 stack (28 sweep seats). Per SKU, the
        # way 230 reads the same stamp.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        $userAddOns = @($ctx.SkuList | Where-Object {
            $_ -in $atomicDefenderAddOns -and
            -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW', 'NON_HUMAN_PREMIUM') -Sku $_ -HoldSafe)
        })
        # Already-owns guard: a user who already holds a consolidation-target suite
        # must not be told to buy one, and 230-DefenderOverlap (Priority 230) claims
        # the leftover standalone add-ons its capability map covers as redundant with
        # that suite -- firing the arbitrage here on top would double-claim the same
        # add-on euros (same bug class as PR #5's 085/140 fix). KEEP-IN-SYNC with the
        # consolidation targets this scenario recommends plus their EMS-E5 variant.
        # DEFENDER_SUITE_FLW's component list is identical to SPE_F5_SEC's (M365SkuData.json)
        # so it is listed alongside it. M365_SECURITY_COMPLIANCE_FOR_FLW is NOT listed yet,
        # although since 2026-10-03 its row carries Entra ID P2, Defender for Identity and
        # Defender for Cloud Apps beside MDO and MDE (Microsoft Learn's service plan
        # reference): every security plan SPE_F5_SECCOMP's row carries except MDE_LITE.
        # Listing it changes which seats get this arbitrage and waits for its own sweep.
        # Meanwhile 070 puts a standalone Entra ID P2, Defender for Identity or Defender for
        # Cloud Apps beside it forward as a duplicate first, and the filter on $userAddOns
        # above leaves a SKU a DUPLICATE claim names out of that array.
        $coveringSuites = @('IDENTITY_THREAT_PROTECTION', 'IDENTITY_THREAT_PROTECTION_FOR_EMS_E5',
                            'M365_DEFENDER_SUITE_BUSINESS', 'SPE_F5_SEC', 'SPE_F5_SECCOMP', 'DEFENDER_SUITE_FLW')
        $ownsCoveringSuite = @($ctx.SkuList | Where-Object { $_ -in $coveringSuites }).Count -gt 0
        # Single-claimant: when 085-SuiteInversion (Priority 85) already fired a
        # savings-bearing SUITE_INVERSION on this user, the full-E5 upgrade claim
        # subsumes the same stacked add-on euros this arbitrage would claim --
        # firing both double-counts overlapping savings. E5_CONSOLIDATION (085's
        # savings=0 variant) is deliberately NOT deferred to: it is a no-savings
        # consolidation note, and the mini-suite arbitrage remains the actionable
        # savings option alongside it (both-options directive).
        # BF-083 (same-seat class a): 080-FrontlinePipeline (Priority 80, runs first) prices
        # replacing this user's E3-family base with F3/F1 -- or with an E1/Business Basic
        # FRONTLINE_RESCUE -- while this arbitrage prices consolidating the add-ons that sit
        # ON TOP of that base into a Defender/Entra mini-suite. Both are Tier 2 and
        # OutputWriter SUMS them, so one seat books two overlapping stacks; worse, the
        # arbitrage's own premise is a Microsoft 365 E3 base that 080's card proposes to
        # take away. SAVINGS-AWARE, matching the SUITE_INVERSION rationale beside it: a
        # Savings=0 080 hedge (FRONTLINE_BLOCKED is not even in this list) is not a claim on
        # the seat and must leave the arbitrage live.
        #
        # SCOPED TO THIS GATE ONLY, never to the early-return block at the top of the file.
        # SECURITY_GAP is a coverage finding with no savings of its own -- it tells a user
        # what protection they lack, which stays true whichever base licence they end up on
        # -- and it is this scenario's high-population output (222 users on the reference
        # run). Hoisting the guard would silently delete all of them.
        #
        # SKU-PRECISE (cubic PR #165), and the test therefore sits below, next to the base
        # this arbitrage actually depends on: 080 stamps Metadata.FlaggedSkus naming the ONE
        # premium suite it priced, and a seat can hold two (e.g. Business Premium plus an
        # E3). The premise this guard protects is "the base my mini-suite attaches to is
        # being replaced" -- a positive 080 claim on some OTHER suite leaves that premise
        # intact, and suppressing here would delete a real consolidation. Collected at the
        # gate, applied at the arm.
        $frontlineClaimedSkus140 = @()
        foreach ($frontKey140 in @('FRONTLINE', 'FRONTLINE_RESCUE')) {
            if ($priorResults.ContainsKey($frontKey140)) {
                $frontlineClaimedSkus140 += @($priorResults[$frontKey140] | Where-Object { $_.Savings -gt 0 } |
                    ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
            }
        }
        # LEGACY_SERVICE (2026-10-03, the opposite-Exchange-routes follow-up; round 3, Fable): 130
        # books this whole stack, the Defender add-ons included, against one Exchange plan, so the
        # consolidation delta beside it books euros that replacement already counts -- E3 + four
        # Defender add-ons read 631.44 + 72.60 on a 673.44 stack. Savings-aware, and scoped to this
        # arm for the reason above: SECURITY_GAP books nothing and stays.
        $legacyReplacementBooked140 = Test-LegacyServiceReplacementBooked $priorResults
        # GUEST_REVIEW (2026-10-04, the guest review beside the legacy-protocol replacement): 125 books
        # replacing this whole stack, the Defender add-ons included, and runs first; its increment arm
        # stamps no FlaggedSkus, so nothing nets it here. The consolidation delta beside it counted
        # the same euros again -- the 631.44 + 72.60 above, on a guest seat -- on every guest seat the
        # v0.9.230 release sweep put this arm on (228 seats). On a guest on POP3, 130 now books nothing
        # beside the guest review, which released this arm there. Savings-aware and scoped to this
        # arm, like the term above.
        $guestReviewBooked140 = $priorResults.ContainsKey('GUEST_REVIEW') -and
            (@($priorResults['GUEST_REVIEW'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135's Mail
        # Contact conversion frees this whole stack, the Defender add-ons included, and runs first, so
        # the consolidation delta beside it counted the same euros again. Savings-aware and scoped to
        # this arm, like the two terms above.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        $forwardingReclaimBooked140 = Test-ForwardingReclaimBooked $priorResults -HoldSafe
        # FULL REMOVAL (2026-10-05, the stand-downs beside a booked whole-account route): a booked
        # dormancy removal (040's DORMANT, DORMANT_ADMIN or AUTOMATION_ACCOUNT, 030's NEVER_SIGNED_IN,
        # either one's shared-mailbox conversion) or 050's flat NO_ACTIVITY / BACKGROUND_SYNC removal
        # takes this whole stack away, the Defender add-ons included, and runs first. The Tier-1
        # replace kept the row right (E3 + four Defender add-ons: DORMANT 673.44 beside 72.60, row
        # 673.44), but the Savings Breakdown summed past the licence and the two cards advised
        # incompatible things -- remove the licence, and consolidate its add-ons (40 sweep seats:
        # beside DORMANT 24, DORMANT_ADMIN 8, NEVER_SIGNED_IN 8).
        # Test-AnyFullRemovalClaimed rather than Test-FullCostRemovalClaimed: a flat 050 removal takes
        # the licence away exactly like a dormancy removal. The two move the same 40 sweep seats -- no
        # grid seat puts 050's flat removal beside this arm; the same-seat guard's background-sync
        # shape does. 050's RIGHT-SIZE arms (Metadata.NoActRightsizeSave) keep a cheaper base and
        # carve every add-on out of their own figure, so they are not a claim on these euros and
        # Test-AnyFullRemovalClaimed reads them as no claim. Whether this arm stands down beside one
        # was decided 2026-10-09 (owner ruling C; the BF-051 ruling that keeps the other cards'
        # NO_ACTIVITY defers presence-based is unchanged): it does, through $rightSizeReplacesBase140
        # below, beside a BOOKED right-size whose target (Metadata.RightSizeTargetSku) is not an
        # E3-family base, because the Defender Suite this arm proposes attaches to the base that
        # right-size replaces. The Cloud PC arm's target is an E3 spelling, so the suite still fits
        # and this arm stays beside it; a right-size that books nothing keeps the base; an absent
        # target stamp reads as replacing the base (fail closed: suppress). Savings-aware like the
        # terms above: an admin's base DORMANT card, 040's Savings-0 admin AUTOMATION_ACCOUNT cards
        # and a hedged or blocked shared-mailbox conversion book 0 and leave this arm live. Scoped
        # to this arm only; SECURITY_GAP books nothing and keeps its note.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        $fullRemovalBooked140 = Test-AnyFullRemovalClaimed $priorResults -HoldSafe
        # RIGHT-SIZE (2026-10-09, owner ruling C): the Microsoft 365 E3 bases the E3 Defender Suite
        # attaches to, hoisted here from the arm below (its BF-054 note explains why the list is
        # exact and literal) so the stand-down term reads the very list the arm tests its base with.
        $e3DefenderSuiteBases = @(
            'SPE_E3', 'MICROSOFT365_E3', 'Microsoft_365_E3',
            'Microsoft_365_E3_(no_Teams)', 'Microsoft_365_E3_EEA_(no_Teams)_Unattended_License',
            'O365_w/o Teams Bundle_M3', 'O365_w/o Teams Bundle_M3_(500_seats_min)_HUB',
            'SPE_E3_RPA1'
        )
        # A booked 050 right-size (Savings above 0 with the hatch) stamps the licence it proposes in
        # Metadata.RightSizeTargetSku. A flat removal carries no hatch and is $fullRemovalBooked140's;
        # a right-size that books 0 (blocked, hedged, no figure) leaves the base in place. Exact,
        # case-insensitive membership in the list above, never an alias hop; an absent stamp reads as
        # a target outside it, so the unknown case suppresses.
        $rightSizeReplacesBase140 = $false
        foreach ($rsTag140 in 'NO_ACTIVITY', 'BACKGROUND_SYNC') {
            if (-not $priorResults.ContainsKey($rsTag140)) { continue }
            foreach ($rs140 in @($priorResults[$rsTag140])) {
                $rsMeta140 = $rs140.PSObject.Properties['Metadata']
                $isRightSize140 = ($rsMeta140 -and ($rsMeta140.Value -is [System.Collections.IDictionary]) -and $rsMeta140.Value.ContainsKey('NoActRightsizeSave'))
                if (-not $isRightSize140 -or -not ($rs140.Savings -gt 0)) { continue }
                $rsTarget140 = if ($rsMeta140.Value.ContainsKey('RightSizeTargetSku')) { [string]$rsMeta140.Value['RightSizeTargetSku'] } else { '' }
                if ($rsTarget140 -notin $e3DefenderSuiteBases) { $rightSizeReplacesBase140 = $true }
            }
        }
        # SHARED_MAILBOX (2026-10-05, found by the same-seat guard on this round's Defender stack):
        # 020's shared-mailbox removal takes this whole stack away, the add-ons included -- its
        # Tier-1 arm the whole licence, its Tier-2 arm the licence less the Defender for Office 365
        # P1 add-on it keeps -- and none of the terms above reads it. Beside the Tier-2 arm the
        # consolidation counted the same euros again: 652.68 + 72.60 on a 673.44 stack. Savings-
        # aware, the 230 / 240 idiom: SHARED_MAILBOX_HOLD and SHARED_MAILBOX_RETAIN are separate
        # keys where the licence stays, and a SHARED_MAILBOX card at 0 claims nothing.
        $sharedMailboxBooked140 = $priorResults.ContainsKey('SHARED_MAILBOX') -and
            (@($priorResults['SHARED_MAILBOX'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)
        if ($userAddOns.Count -ge 2 -and -not $ownsCoveringSuite -and -not $priorResults.ContainsKey('SUITE_INVERSION') -and -not $legacyReplacementBooked140 -and -not $guestReviewBooked140 -and -not $forwardingReclaimBooked140 -and -not $rightSizeReplacesBase140 -and -not $fullRemovalBooked140 -and -not $sharedMailboxBooked140) {
            # Microsoft 365 E3 family only. The E3 "Microsoft Defender Suite" add-on
            # (IDENTITY_THREAT_PROTECTION) requires Microsoft 365 E3 as its base --
            # confirmed via Microsoft Learn (Defender XDR prerequisites; "Microsoft
            # Defender Experts for XDR" eligibility table; Microsoft 365 for enterprise
            # overview), which consistently describe the add-on as "Microsoft 365 E3 +
            # Microsoft Defender Suite" and never mention Office 365 E3 as a qualifying
            # base. ENTERPRISEPACK (Office 365 E3 -- productivity + compliance only, no
            # Windows/EMS/Defender components) is deliberately excluded from this match:
            # it is NOT a valid Defender Suite base, even though it is a legitimate
            # sibling arbitrage SKU elsewhere in this codebase.
            #
            # BF-054 [owner decisions 2026-08-17, all final]. This was a case-insensitive
            # PREFIX regex, '^(SPE_E3|MICROSOFT365_E3|Microsoft_365_E3)'. Deciding
            # eligibility by how a partnumber happens to START was wrong in BOTH money
            # directions:
            #   IN (the money bug): 'O365_w/o Teams Bundle_M3' and its 500-seat HUB twin are
            #     genuine Microsoft 365 E3 (EEA, no Teams) -- both alias to SPE_E3 -- but they
            #     start 'O365_', so real E3 holders were never offered this consolidation.
            #   OUT: SPE_E3_USGOV_DOD / SPE_E3_USGOV_GCCHIGH were admitted by the '^SPE_E3'
            #     prefix. The sovereign clouds do not sell the commercial Defender Suite
            #     add-on, so dropping them removes bookings that were never real.
            #   OUT: Microsoft_365_E3_Extra_Features was admitted by the '^Microsoft_365_E3'
            #     prefix. It is an add-on carrying no base plans (Learn f5b15d67) and six
            #     other sites in this repo already exclude it -- house precedent, applied
            #     here for the same reason.
            #   OUT (unchanged, must not regress): M365EDU_A3_FACULTY/_STUDENT. Education has
            #     its own SKU family and its own A3 -> A5 path.
            # Deliberately an explicit literal list (shape follows 085:36), NOT
            # Resolve-SkuCanonicalBase -- the EDU spellings alias to SPE_E3, so the hop would
            # admit exactly what the fourth decision excludes -- and NOT SkuData.E3Suites,
            # which carries ENTERPRISEPACK and the O365 family (pinned OUT of this arm) plus
            # EDU, while missing the HUB and RPA1 spellings entirely.
            # Matching is now exact rather than by prefix; PowerShell's -in is
            # case-insensitive for strings, so the old pattern's case tolerance is preserved.
            # The list itself ($e3DefenderSuiteBases) is defined above this arm's gate since
            # 2026-10-09, where the right-size stand-down reads it too.
            # Held members kept (not just a boolean): the BF-083 guard below has to know
            # WHICH base this arm rests on before it can ask whether 080 claimed that base.
            $e3BasesHeld140 = @($ctx.SkuList | Where-Object { $_ -in $e3DefenderSuiteBases })
            $isE3 = $e3BasesHeld140.Count -gt 0
            # BF-053: this was a bare `-contains 'SPB'` while :22 above already answers the
            # SAME question from $businessPremiumSkus. The two disagreed, so a no-Teams
            # Business Premium holder passed $onBusinessPrem, got $suiteSku = $null here, and
            # the whole consolidation branch was skipped -- a savings-bearing DEFENDER_REVIEW
            # that never fired.
            # Reusing the list is necessary but NOT sufficient: $businessPremiumSkus
            # (Helpers.psm1) carries three spellings while the catalogue has a FOURTH real one,
            # `Microsoft_365_ Business_ Premium_(no Teams)` (note the spaces), fully modelled in
            # M365SkuData.json and aliased to SPB. Resolving held-OR-canonical picks it up for
            # free and makes this arm consistent with the $isFSeries arm below, instead of
            # trading one incomplete literal list for another.
            $spbBasesHeld140 = @($ctx.SkuList | Where-Object {
                ($_ -in $businessPremiumSkus) -or
                ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $businessPremiumSkus)
            })
            $isSPB = $spbBasesHeld140.Count -gt 0
            # F-series leg (PR2): the F5 Security Add-on attaches to Microsoft 365 F1
            # and F3 bases -- verified 2026-07-04 against Microsoft's licensing news
            # ("new F5 Security and Compliance offer") and the Teams add-on licensing
            # doc. Repo partnumbers: M365_F1/M365_F1_COMM (M365 F1) and SPE_F1 (the
            # String ID for Microsoft 365 F3). DESKLESSPACK (Office 365 F3) is
            # deliberately excluded -- the eligibility statement names Microsoft 365
            # F1/F3 only. SPE_F5_SECCOMP (adds the Purview side) is a follow-up for
            # users also stacking compliance standalones, not built here.
            # BF-053 (second arm): the eligibility POLICY above is deliberate, but the three
            # literals were not the full set of SPELLINGS for it --
            # Microsoft_365_F1_EEA_(no_Teams) aliases to M365_F1 and
            # Microsoft_365_F3_EEA_(no_Teams) aliases to SPE_F1, so both sat squarely inside
            # the intended families while being invisible to the test. Resolved
            # held-OR-canonical, which can only widen. The DESKLESSPACK exclusion survives
            # for free rather than needing a special case: Office_365_F3_EEA_(no_Teams)
            # resolves to DESKLESSPACK, which is not in this list.
            $fSeriesBases = @('SPE_F1', 'M365_F1', 'M365_F1_COMM')
            $fBasesHeld140 = @($ctx.SkuList | Where-Object {
                ($_ -in $fSeriesBases) -or
                ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $fSeriesBases)
            })
            $isFSeries = $fBasesHeld140.Count -gt 0
            $suiteSku = $null
            $suiteName = $null
            $armBasesHeld140 = @()
            if ($isE3) {
                $suiteSku  = 'IDENTITY_THREAT_PROTECTION'
                $suiteName = 'Microsoft Defender Suite (E3 base)'
                $armBasesHeld140 = $e3BasesHeld140
            } elseif ($isSPB) {
                $suiteSku  = 'M365_DEFENDER_SUITE_BUSINESS'
                $suiteName = 'Defender Suite for Business Premium'
                $armBasesHeld140 = $spbBasesHeld140
            } elseif ($isFSeries) {
                $suiteSku  = 'SPE_F5_SEC'
                $suiteName = "$(Resolve-SkuFriendlyName 'SPE_F5_SEC') (F1/F3 base)"
                $armBasesHeld140 = $fBasesHeld140
            }
            # BF-083, SKU-precise half (collection block at the gate above carries the
            # reasoning): stand down only when 080 priced a replacement for the very base
            # this arm's mini-suite attaches to. The arms are checked in the same
            # E3 -> Business Premium -> F-series order that selected $suiteSku, so the
            # comparison is always against the base actually in play.
            if ($suiteSku -and @($armBasesHeld140 | Where-Object { $frontlineClaimedSkus140 -contains $_ }).Count -gt 0) {
                $suiteSku = $null
            }
            if ($suiteSku) {
                # Suite-vs-stack capability map (internal tracking -- not user-visible text).
                # Friendly product names for $stackNames are resolved via Resolve-SkuFriendlyName
                # (reads M365SkuData.json -- single source of truth, no hardcoded names to drift).
                # MDATP_XPLAT and WIN_DEF_ATP both deliver the WINDEFATP service plan
                # (full MDE feature set), so both cover the Suite's MDE-P2 capability.
                # DEFENDER_ENDPOINT_P1 only delivers MDE_LITE (P1 features) -- does NOT
                # cover MDE-P2, so leaving it out of the cover-map is intentional.
                # ADALLOM_O365 (Office 365 Cloud App Security) is only a SUBSET of full
                # Microsoft Defender for Cloud Apps -- confirmed via Microsoft Learn
                # (power-bi/guidance/powerbi-implementation-planning-defender-for-cloud-apps
                # #licensing-requirements). Mapping it as full MDCA coverage would hide a
                # genuine capability upgrade from the gain-analysis, so it is intentionally
                # left OUT of $atomicCovers (partial/subset coverage, not full) -- it still
                # counts toward $stackAnnual (the user is still paying for it) but never
                # suppresses the "Defender for Cloud Apps" entry in $gainCaps.
                $suiteCapsOrder = @('Defender for Office 365 P2','Defender for Identity','Defender for Cloud Apps','Defender for Endpoint P2','Entra ID P2')
                $atomicCovers = @{
                    'THREAT_INTELLIGENCE' = 'Defender for Office 365 P2'
                    'MDATP_XPLAT'         = 'Defender for Endpoint P2'
                    'WIN_DEF_ATP'         = 'Defender for Endpoint P2'
                    # DEFENDER_ENDPOINT_P2: carried by this repo's own alias table
                    # (M365SkuData.json skuCoverageAliases -> WIN_DEF_ATP) and E5AddOns
                    # list; a matching String ID row was NOT locatable in the Learn
                    # licensing-service-plan-reference on 2026-07-04 -- kept for
                    # internal consistency (inert if the partnumber never occurs).
                    'DEFENDER_ENDPOINT_P2' = 'Defender for Endpoint P2'
                    'ATA'                 = 'Defender for Identity'
                    'ADALLOM_STANDALONE'  = 'Defender for Cloud Apps'
                    # ADALLOM_O365 (O365 Cloud App Security) intentionally NOT mapped here --
                    # it is only a partial/subset of full Defender for Cloud Apps, so it must
                    # not suppress the MDCA capability gain (see comment above).
                    'AAD_PREMIUM_P2'      = 'Entra ID P2'
                }
                [decimal]$stackAnnual = 0
                $stackNames = @()
                $alreadyCovered = [System.Collections.Generic.HashSet[string]]::new()
                foreach ($a in $userAddOns) {
                    $price = [decimal](Get-SkuMonthlyPrice $a)
                    if ($price -gt 0) {
                        $stackAnnual += [math]::Round($price * 12, 2)
                        $stackNames  += Resolve-SkuFriendlyName $a
                    }
                    if ($atomicCovers.ContainsKey($a)) { [void]$alreadyCovered.Add($atomicCovers[$a]) }
                }
                $gainCaps = @($suiteCapsOrder | Where-Object { -not $alreadyCovered.Contains($_) })
                $gainCapsText = if ($gainCaps.Count -gt 0) { $gainCaps -join ', ' } else { 'no additional capabilities beyond what the current stack already provides' }
                [decimal]$suitePrice  = [decimal](Get-SkuMonthlyPrice $suiteSku)
                [decimal]$suiteAnnual = [math]::Round($suitePrice * 12, 2)
                # Only fire on positive arbitrage -- consolidating saves real money.
                # Negative-arbitrage (suite costs more than the stack) is upsell framing
                # with no LOA action attached, so it's intentionally suppressed -- see
                # the comment block above on the original 658-firing noise problem this
                # scenario was rewritten to eliminate.
                if ($stackAnnual -gt 0 -and $suiteAnnual -gt 0 -and $stackNames.Count -ge 2) {
                    $delta = [math]::Round($stackAnnual - $suiteAnnual, 2)
                    if ($delta -gt 0) {
                        $E = [char]0x20AC
                        $gainPhrase = if ($gainCaps.Count -gt 0) { "and adds $gainCapsText" } else { 'with no new capabilities lost' }
                        $rec = [Recommendation]::new()
                        $rec.Tag      = 'DEFENDER_REVIEW'
                        $rec.Category = 'Defender Coverage Review'
                        $rec.Tier     = 2
                        $rec.ComplianceCost = 0
                        $rec.Text       = "Defender add-on stack: $($stackNames -join ' + ') = $E$($stackAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr. $suiteName ($E$($suiteAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr) covers the same capabilities $gainPhrase. Consolidating saves $E$($delta.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
                        $rec.Savings    = $delta
                        $rec.Confidence = 'High'
                        $results.Add($rec)
                    }
                }
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
