# 250-AudioConfShelfware.ps1 - E5 Audio Conferencing entitlement unused
# Matrix: E5 includes full Teams Audio Conferencing (PSTN dial-in); E3 does not
# PSTN authority (review 2026-07 M1): when CallRecords.Read.All is granted,
# modules/PstnCollection.psm1 exposes $tenant.PstnCallProfile (getPstnCalls) and the
# orchestrator advertises the 'PstnData' AvailableData token -- the same source 105/106
# key on. getPstnCalls includes Audio Conferencing dial-in/dial-out rows (callType
# conf_in/conf_out), folded into a per-user Conference counter (Task 7). Run-review item H
# (2026-07-24): idleness keys on that Conference counter specifically -- calling-plan and
# Direct Routing calls are trunk phone calls that never draw on Audio Conferencing, so they
# no longer suppress this finding (they are disclosed as context). Without PstnData the
# Teams meeting/call proxy remains as fallback (it over-suppresses: VoIP-only meeting
# organizers never touch PSTN dial-in).
@{
    Tag = 'AUDIO_CONF_SHELFWARE'; Category = 'Inactive Audio Conferencing'; Tier = 2; Confidence = 'Medium'; Priority = 250
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }

        # Only E5 suites with Audio Conferencing included. DR-010 (PR-2 Task 18): the three
        # no-Teams/EEA E5 spellings that still bundle MCOMEETADV added -- the
        # "without_Audio_Conferencing" variants stay excluded (nothing to right-size).
        #
        # BF-072: the 500-seat HUB twin of O365_w/o_Teams_Bundle_M5 joins the list. 230 and
        # 285 already carry it; this file and 180 did not, so a HUB-M5-only holder produced
        # no card from either. Its MCOMEETADV content was originally an INFERENCE (the
        # spelling had no suiteIncludes row until BF-135/PR 2 filled it; the row now confirms
        # MCOMEETADV) -- it aliases to SPE_E5 and its non-HUB twin
        # carries MCOMEETADV + MCOEV with TEAMS1 absent. NO EURO MOVES: both HUB spellings
        # are unpriced, so the savings branch's own price guard routes them to the
        # informational Savings=0 card.
        $e5Suites = @('SPE_E5','MICROSOFT365_E5','ENTERPRISEPREMIUM',
                      'Microsoft_365_E5_(no_Teams)','O365_w/o_Teams_Bundle_M5',
                      'O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB',
                      'Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes')
        # DR-010: no-Teams bases map to their own no-Teams without-AC twin (RC4 class --
        # SPE_E5_NOPSTNCONF would silently re-bundle Teams). The with-Calling-Minutes
        # spelling has NO entry on purpose: no no-Teams-with-Calling-Minutes-without-AC
        # variant exists, so it takes the informational savings-0 branch below.
        # (Hoisted above the SKU pick for the cubic P2 mapped-preferred selection.)
        $noAudioMap = @{ 'ENTERPRISEPREMIUM' = 'ENTERPRISEPREMIUM_NOPSTNCONF'; 'SPE_E5' = 'SPE_E5_NOPSTNCONF'; 'MICROSOFT365_E5' = 'SPE_E5_NOPSTNCONF'
                         'Microsoft_365_E5_(no_Teams)' = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing'
                         'O365_w/o_Teams_Bundle_M5'    = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing'
                         'O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB' = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing_(500_seats_min)_HUB' }
        # cubic PR #95 P2: on a multi-E5 co-hold, prefer a candidate with a downgrade
        # target -- a bare first-match could pick the unmapped with-Calling-Minutes
        # spelling and degrade a real savings finding to the informational branch.
        #
        # BF-072 extends that preference by one tier, and it is not cosmetic: the HUB entry
        # added above is MAPPED but its target is UNPRICED, so a mapped-only preference would
        # let a HUB co-hold win the pick from a genuinely swappable SPE_E5 and re-open the
        # very P2 bug the tier below was written to close. Prefer a candidate whose target is
        # actually priced, then any mapped candidate, then the first candidate. Every target
        # mapped before this change is priced, so tiers 1 and 2 select identically today.
        $e5Candidates = @($ctx.SkuList | Where-Object { $_ -in $e5Suites })
        $userE5 = $e5Candidates | Where-Object { $noAudioMap.ContainsKey($_) -and (Get-SkuMonthlyPrice $noAudioMap[$_]) -gt 0 } | Select-Object -First 1
        if (-not $userE5) { $userE5 = $e5Candidates | Where-Object { $noAudioMap.ContainsKey($_) } | Select-Object -First 1 }
        if (-not $userE5) { $userE5 = $e5Candidates | Select-Object -First 1 }
        if (-not $userE5) { return $null }

        # PSTN authority: PstnCallProfile (getPstnCalls) folds Audio Conferencing dial-in/
        # dial-out rows (callType conf_in/conf_out) into a per-user Conference counter (Task 7).
        # Run-review item H (2026-07-24): idleness keys on that Conference counter, NOT on the
        # profile Total (calling-plan calls) or the Direct Routing count -- phone calls do not
        # use Audio Conferencing. Zero conference dial-in on a complete log = confirmed-idle
        # entitlement, regardless of how many phone calls or VoIP-only Teams meetings the user
        # has; calling activity is disclosed as context below.
        $pstnAvailable = ($tenant -and $tenant.ContainsKey('AvailableData') -and
                          @($tenant.AvailableData) -contains 'PstnData' -and
                          $tenant.ContainsKey('PstnCallProfile'))
        # Provenance, captured BEFORE the completeness gate below can flip $pstnAvailable
        # back to $false: "the records were never collected" and "they were collected but
        # truncated" are different facts about this run, and naming the wrong one is a false
        # claim when the data does exist. 180:196-198 (Task B2) draws the same distinction
        # for the same reason; the proxy arm's verify note at the bottom reads this flag.
        $pstnCollected250 = $pstnAvailable
        $pstnCallCtx = ""
        if ($pstnAvailable) {
            $pstnProfile = $null
            if ($tenant.PstnCallProfile.ContainsKey($ctx.UPN)) { $pstnProfile = $tenant.PstnCallProfile[$ctx.UPN] }
            # Run-review item H (2026-07-24): Audio Conferencing idleness keys on CONFERENCE
            # dial-in (getPstnCalls conf_in/conf_out rows -> the profile's Conference counter,
            # Task 7), NOT on any PSTN telephony. A calling-plan or Direct Routing call is a
            # trunk phone call and proves nothing about meeting dial-in -- the only thing the
            # Audio Conferencing entitlement buys -- so it must NOT suppress this finding. On a
            # Direct-Routing tenant the old combined (Total + DirectRouting) suppression masked
            # idle entitlements on every phone-active user. Calling activity is DISCLOSED below
            # as context, never suppression. 250 keeps its own inline read (not the shared
            # Test-HasPstnEvidence helper, which answers the "any telephony" question).
            # Total includes conf rows; on the fire path Conference==0 so Total is calling-only
            # by arithmetic -- never "fix" this by subtracting (Task 7 naming-care note). An
            # absent DirectRouting key reads as 0 (legacy/DR-not-collected).
            $pstnConf  = if ($pstnProfile) { [int]$pstnProfile.Conference } else { 0 }
            $pstnTotal = if ($pstnProfile) { [int]$pstnProfile.Total } else { 0 }
            $pstnDr    = if ($pstnProfile) { [int]$pstnProfile.DirectRouting } else { 0 }
            # Real conference dial-in usage means the entitlement is in use -- partial data
            # proves presence, so this fires BEFORE the completeness gate (a truncated log can
            # still carry a genuine conf row).
            if ($pstnConf -gt 0) { return $null }
            # Paging-truncation / DR-completeness guard (PR #84 cubic finding, extended by
            # Finding 1, cubic PR #108 round 2): only the POSITIVE-usage suppression above moved
            # to Conference (item H). The ABSENCE/proxy fall-through KEEPS the conservative
            # combined gate -- a zero conference count proves dial-in absence only when the FULL
            # PSTN picture was collected: the calling-plan log complete (Test-PstnDataComplete,
            # CP-only) AND the Direct Routing log both loaded and complete. When any piece is
            # missing (a truncated CP or DR log) it degrades to the Teams meeting/call proxy
            # exactly as before, so 250's pinned proxy-fallback tests stay intact.
            $pstnComplete = Test-PstnDataComplete -Tenant $tenant
            $drLoaded     = (-not $tenant.ContainsKey('PstnDirectRoutingLoaded'))   -or ($tenant.PstnDirectRoutingLoaded   -eq $true)
            $drComplete   = (-not $tenant.ContainsKey('PstnDirectRoutingComplete')) -or ($tenant.PstnDirectRoutingComplete -ne $false)
            # Disclose any real phone calls as CONTEXT only (consumed by the authoritative card;
            # the proxy branch keeps its own meeting/call wording).
            $pstnCallParts = @()
            if ($pstnTotal -gt 0) { $pstnCallParts += "$pstnTotal calling-plan/PSTN call$(if ($pstnTotal -ne 1) {'s'})" }
            if ($pstnDr -gt 0 -and $drLoaded) { $pstnCallParts += "$pstnDr Direct Routing call$(if ($pstnDr -ne 1) {'s'})" }
            if ($pstnCallParts.Count -gt 0) { $pstnCallCtx = " The user does place phone calls ($($pstnCallParts -join ', ') in the window), but phone calls do not use Audio Conferencing -- only meeting dial-in does, and none was recorded." }
            if (-not ($pstnComplete -and $drLoaded -and $drComplete)) { $pstnAvailable = $false }
        }
        if (-not $pstnAvailable) {
            # No PSTN data - use Teams calls + meetings organized as conservative proxy
            if ($ctx.TeamsCalls -gt 0 -or $ctx.TeamsMeetingsOrganized -gt 0) { return $null }
        }

        # BF-082 (same-seat class a): 020-SharedMailbox prices the WHOLE account -- its
        # netted MDO-in-scope branch books (AnnualCost - MDO P1) on the very E5 suite this
        # no-Audio-Conferencing swap right-sizes -- so both being Tier 2 makes OutputWriter
        # SUM a swap delta on top of a figure that already removed the licence.
        # SAVINGS-AWARE: SHARED_MAILBOX_HOLD / SHARED_MAILBOX_RETAIN are separate,
        # always-Savings=0 keys; a mailbox whose licence must be retained still has a live
        # Audio Conferencing question. Tag-keyed by necessity (020 stamps no FlaggedSkus).
        #
        # Its NON_HUMAN_PREMIUM sibling below deliberately stays PRESENCE-based, diverging
        # from the tracker's "make both savings-aware" note: that one is a class-c
        # advice-void case, not a double-count one. 025 fires only for a shared mailbox /
        # room / equipment account, and Audio Conferencing dial-in is a capability such an
        # account cannot use in the first place, so the finding is void at any savings level
        # -- exactly as 060's Test-DisabledForRemoval guard is presence-based because 010
        # implies the account is disabled at any savings level (PR #151 precedent).
        if ($priorResults.ContainsKey('SHARED_MAILBOX') -and
            (@($priorResults['SHARED_MAILBOX'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }

        # Suppress when contradictory scenarios already fired (mirrors 180-E5VoiceShelfware --
        # TEAMS_UNBUNDLING swaps to a Teams-less E5 variant, NON_HUMAN_PREMIUM targets a
        # non-suite mailbox license; both are mutually exclusive SKU-swap targets for the
        # same license as the Audio Conferencing no-PSTN swap below).
        if ($priorResults.ContainsKey('NON_HUMAN_PREMIUM')) { return $null }
        # EX-11 FOLLOW-UP (CodeRabbit on #228, reproduced before fixing): the guard above USED
        # to cover rooms, because 025 claimed the whole account on a room at Priority 25. This
        # release makes 025 shared-mailbox-only and hands rooms to 160-RoomEquipment, so that
        # line stopped protecting this scenario's room population and nothing replaced it.
        # Measured on a room holding SPE_E5 with authoritative confirmed-zero PSTN: 160 booked
        # EUR 732.48 to remove the licence outright while this scenario booked EUR 77.28 to
        # swap it for the no-Audio-Conferencing twin -- two mutually exclusive targets for one
        # seat, both Tier 2, summed at OutputWriter.psm1:89 to EUR 809.76 against an account
        # that only costs EUR 732.48 a year.
        # SAVINGS-AWARE and SKU-PRECISE against $userE5, exactly like the TEAMS_UNBUNDLING
        # guard below: 160 stamps only the priced non-room SKUs its own figure carries, and a
        # blocked/hold room books 0 and keeps the licence -- there the swap is still a live
        # alternative and must not be suppressed.
        $roomClaimedSkus250 = if ($priorResults.ContainsKey('ROOM_EQUIPMENT')) {
            @($priorResults['ROOM_EQUIPMENT'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }
        if ($roomClaimedSkus250 -contains $userE5) { return $null }
        # BF-138: TEAMS_UNBUNDLING was a bare ContainsKey. 090 stamps the spelling it looked
        # at on EVERY arm, including the informational one it takes when the held SKU has no
        # no-Teams twin (SPE_E5_CALLINGMINUTES is in its trigger list with no map entry) --
        # and that arm books Savings = 0 and leaves the licence exactly where it was. A card
        # that keeps the licence cannot claim it, and on a Calling-Minutes + SPE_E5 co-hold
        # the zero card was deleting this scenario's real EUR 77.28/yr swap on the OTHER seat.
        #
        # SAVINGS-AWARE and SKU-PRECISE against $userE5 (picked at :56-59, above this guard),
        # the same shape as the BUNDLE and FRONTLINE guards below. 090 emits at most one rec,
        # about the FIRST Teams-bundled spelling in SkuList order, which need not be the E5
        # this scenario priced.
        $teamsUnbundlingClaimedSkus250 = if ($priorResults.ContainsKey('TEAMS_UNBUNDLING')) {
            @($priorResults['TEAMS_UNBUNDLING'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }
        if ($teamsUnbundlingClaimedSkus250 -contains $userE5) { return $null }

        # BF-104: 185-BundleConsolidation (Priority 185, runs first) proposes replacing this
        # user's Office 365 E5 with a unified Microsoft 365 E5 bundle, while this scenario
        # proposes swapping the same E5 for its no-Audio-Conferencing twin. One seat, two
        # different destination SKUs, two cards that read as contradictory advice.
        #
        # TEXT COHERENCE ONLY -- this moves no money, and saying so is the point. 185's E5
        # branch selects ENTERPRISEPREMIUM for exactly this population, and
        # M365SkuPricing.csv prices ENTERPRISEPREMIUM and its ENTERPRISEPREMIUM_NOPSTNCONF
        # twin identically at 43.49, so this scenario's own delta is 0 there and it emits the
        # informational Savings=0 variant. The guard exists so the customer is not handed two
        # incompatible suite swaps for one licence, not to protect euros.
        #
        # SAVINGS-AWARE anyway, matching the SHARED_MAILBOX guard above and the standing
        # idiom (215:104-108), so a future Savings=0 BUNDLE hedge could never suppress this.
        #
        # SKU-PRECISE (cubic PR #165): 185 stamps Metadata.FlaggedSkus naming the three
        # licences its figure consumes, and a seat can hold this scenario's E5 alongside a
        # SEPARATE complete E3 trio (Office 365 E3 + EMS + Windows E3) that 185 books first.
        # A BUNDLE card about that E3 seat says nothing about this E5's Audio Conferencing
        # entitlement, so match 185's own stamp against the E5 selected at :39 rather than
        # treating every positive BUNDLE card as covering this licence.
        $bundleClaimedSkus250 = if ($priorResults.ContainsKey('BUNDLE')) {
            @($priorResults['BUNDLE'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }
        if ($bundleClaimedSkus250 -contains $userE5) { return $null }

        # BF-067 / BF-093 (twin of the guard 180-E5VoiceShelfware now carries -- same defect,
        # same fix, and MORE money at stake here because this scenario books $annualSave on
        # both arms while 180's proxy arm books 0 since BF-085).
        #
        # FRONTLINE_BLOCKED DROPPED, not made savings-aware: all ten of 080's emissions of it
        # book Savings = 0 and every one KEEPS the source suite, so it can neither
        # double-count nor void an Audio Conferencing swap -- and a `Savings -gt 0` filter over
        # a tag that is 0 by construction is a guard that can never fire. The removal is the
        # fix; see 180's fuller note and the sibling reasoning at 090:177-179 / 085:53-56.
        # This file already documents the presence-vs-savings distinction at :139-147 and keeps
        # NON_HUMAN_PREMIUM presence-based as a deliberate class-(c) case -- it simply never
        # revisited this leg.
        #
        # FRONTLINE / FRONTLINE_RESCUE stay, savings-aware and SKU-PRECISE against $userE5
        # (picked at :56-59, above this guard -- no move needed here, unlike in 180). 080 emits
        # at most one rec about its own $userPremiumSku, so on a two-suite co-hold a positive
        # claim about the OTHER suite must not delete this E5's finding. Same idiom as the
        # BUNDLE guard directly above.
        $frontlineClaimedSkus250 = @()
        foreach ($frontKey250 in @('FRONTLINE', 'FRONTLINE_RESCUE')) {
            if ($priorResults.ContainsKey($frontKey250)) {
                $frontlineClaimedSkus250 += @($priorResults[$frontKey250] | Where-Object { $_.Savings -gt 0 } |
                    ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
            }
        }
        if ($frontlineClaimedSkus250 -contains $userE5) { return $null }

        # BF-154: E5_VOICE was the last term of the Tier-1-removal chain below, as a bare
        # ContainsKey -- and it does not belong in that chain at all. 180-E5VoiceShelfware
        # proposes the same No-PSTN swap this scenario does (for SPE_E5/MICROSOFT365_E5 it
        # even resolves the IDENTICAL target, SPE_E5_NOPSTNCONF), so when it BOOKS, the two
        # cards are literally the same euros and the defer is right. But since BF-085 its
        # VoIP-proxy arm books 0 and stays unstamped, because a Teams VoIP/video call count
        # cannot establish Audio Conferencing dial-in either way -- and 180's trigger list and
        # proxy predicate are byte-identical to this file's, so on every tenant without a
        # complete getPstnCalls log that zero card preceded, and silently deleted, this
        # scenario's own card.
        #
        # SAVINGS-AWARE and SKU-PRECISE against $userE5 (picked at :56-59, above this guard --
        # no move needed here, unlike in 180), the same shape as the TEAMS_UNBUNDLING, BUNDLE
        # and FRONTLINE guards above.
        $e5VoiceClaimedSkus250 = if ($priorResults.ContainsKey('E5_VOICE')) {
            @($priorResults['E5_VOICE'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }
        if ($e5VoiceClaimedSkus250 -contains $userE5) { return $null }

        # 070'S DUPLICATE CLAIM ON THE PICKED E5 (2026-11-23, one of the three double claims tracked after PR #420): the twin of 180's guard of the same name. 070 puts this E5 forward for
        # REMOVAL when another held licence covers it, and this card would swap the same licence for its no-PSTN twin. 180 now stands down beside that claim, so the E5_VOICE guard above stops
        # firing for this seat and this card would book the same swap 180 used to book beside the removal -- the 180/250 pair is individually load-bearing, so both carry the predicate.
        # SKU-PRECISE against $userE5 and -HoldSafe, as every claim read in this file.
        if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $userE5 -HoldSafe) { return $null }

        # Suppress if already flagged for Tier 1 removal
        #
        # SHARED_MBX_CANDIDATE joins the chain via Test-SharedMbxConversionClaimed
        # (2026-09-03 same-seat sweep): 040/030 emit it INSTEAD OF the DORMANT /
        # NEVER_SIGNED_IN parents named here. This scenario had been shielded by accident --
        # its E5_VOICE guard above stood down for it, and 180 was itself suppressed on the
        # dormancy tags -- so the moment 180 learned the candidate, 12 seats surfaced here
        # instead. The 180/250 pair is documented as individually load-bearing for exactly
        # this reason; a defer added to one of them has to be added to both. The helper's
        # SAVINGS-AWARE default applies: a hedged candidate books nothing and leaves this
        # swap live -- see its docstring.
        #
        # GUEST_REVIEW (2 seats) is here for the mirror-image reason: 125-GuestReview books
        # the guest's residual whole stack but runs at Priority 125, BEFORE this scenario, so
        # its Get-PriorClaimedSkus netting cannot see this card's claim and it emits no tag this
        # chain sees. SAVINGS-AWARE (class-(a) rule): 125's free-SKU and
        # unpriced-dependency arms book 0, and there this swap still stands.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if ((Test-DormancyRemovalPresent $priorResults -HoldSafe) -or $priorResults.ContainsKey('DISABLED_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            (Test-SharedMbxConversionClaimed $priorResults) -or
            $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }
        if ($priorResults.ContainsKey('GUEST_REVIEW') -and
            (@($priorResults['GUEST_REVIEW'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up): 130 books this whole
        # stack against one Exchange plan, Audio Conferencing included. Measured on the seat
        # sweep's legacy-protocol shapes: on the PSTN-measured seats this card stood down for 180's
        # booked E5_VOICE, and with 180 now standing down beside a booked LEGACY_SERVICE, removing
        # this line released 162 cards booking 12,519.36 -- the same euros 180 had booked there.
        # (On the PSTN-unmeasured seats it was already a Review/0 card.) The 180/250 pair is
        # individually load-bearing (see above), so both carry the same predicate. Savings-aware.
        if (Test-LegacyServiceReplacementBooked $priorResults) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): the same pair
        # beside 135's Mail Contact conversion, which frees this whole stack -- 180 stands down beside a
        # booked one, so this card carries the same predicate. Savings-aware.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-ForwardingReclaimBooked $priorResults -HoldSafe) { return $null }

        $e5Name = Resolve-SkuFriendlyName $userE5
        $e5Price = Get-SkuMonthlyPrice $userE5
        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        # RC6 ord 81: getPstnCalls is hard-capped at 90 days regardless of -ReportPeriod
        # (PstnCollection.psm1 Get-PstnCallWindow) -- on a D180 run the PSTN-basis sentence
        # falsely claimed a 180-day zero-usage window when the real evidence only covers 90.
        # Use the REAL queried window (threaded via Get-PstnData -> orchestrator), not the
        # raw ReportPeriod token. The ActivityData-based fallback genuinely follows
        # -ReportPeriod, so it keeps using $rpDays unchanged.
        $pstnWindowDays = if ($tenant -and $tenant.ContainsKey('PstnWindowDays')) { $tenant.PstnWindowDays } else { 90 }
        # State the actual evidence basis: on the PSTN log the user may legitimately place
        # phone calls (calling plan / Direct Routing) or organize VoIP meetings -- the
        # AUTHORITATIVE claim is zero Audio Conferencing dial-in, not zero telephony (item H).
        # Any calling activity is disclosed via $pstnCallCtx. The proxy fallback still speaks
        # to Teams meetings/calls. Both strings end with a period so the templates below just
        # append the next sentence.
        $usageCtx = if ($pstnAvailable) {
            "no Audio Conferencing dial-in was recorded in the PSTN call log in the last $pstnWindowDays days.$pstnCallCtx"
        } else {
            "organized 0 meetings and made 0 Teams calls in the last $rpDays days."
        }
        # Map each E5 family to its no-PSTN-conferencing variant (SPE_E5 was previously
        # unmapped, zeroing out real savings).
        # ($noAudioMap hoisted above the SKU pick -- see the cubic P2 comment there.)
        $noAudioSku = if ($noAudioMap.ContainsKey($userE5)) { $noAudioMap[$userE5] } else { $null }
        $noAudioPrice = if ($noAudioSku) { Get-SkuMonthlyPrice $noAudioSku } else { [decimal]0 }
        $annualSave = if ($noAudioSku) { [math]::Round(($e5Price - $noAudioPrice) * 12, 2) } else { [decimal]0 }
        # Only emit the savings-bearing variant when there is a real positive delta --
        # identically-priced variants (e.g. ENTERPRISEPREMIUM vs its NOPSTN twin) would
        # otherwise produce "savings: EUR 0.00" text.
        # Adversarial-review MEDIUM: an unpriced held SKU (e.g. the with-Calling-Minutes
        # spelling, no pricing row) must not render a factually false "(EUR 0.00/mo)" --
        # omit the price parenthetical entirely (232's price-guard convention).
        $e5PriceLabel = if ($e5Price -gt 0) { " ($([char]0x20AC)$($e5Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo)" } else { "" }
        # Round-4 PR 1 (owner decision) -- the VoIP-proxy arm books nothing.
        #
        # This scenario and 180-E5VoiceShelfware reached OPPOSITE money verdicts on
        # byte-identical evidence: the same seven-spelling trigger list, the same
        # `TeamsCalls -gt 0 -or TeamsMeetingsOrganized -gt 0` predicate, and on the E5-family
        # spellings the same swap target. 180 has booked 0 on that evidence since BF-085,
        # with the reasoning stated at 180:206-210 -- a Teams VoIP/video call count and a
        # meeting-organizer count cannot establish Audio Conferencing DIAL-IN either way, so
        # the delta is not a figure the audit can stand behind. This scenario booked it at
        # Medium anyway. BF-154's fix is what releases that population to customers, so the
        # inconsistency would have been rendered rather than hidden; the repo's every prior
        # call on this question (BF-085 itself, RC6 ord 62/63, PR #111's MCOMEETADV branch in
        # 095) ranks evidence honesty above booked volume.
        #
        # The AUTHORITATIVE arm is UNTOUCHED: a complete getPstnCalls log with a zero
        # Conference counter is a confirmed absence of dial-in, and that still books at
        # Medium and still stamps.
        #
        # Only the arm that BOOKED money changes. The informational (zero-delta) branch
        # below already books nothing and makes no dial-in claim beyond the measured
        # counters it prints, so it needs no demotion -- a scope boundary, pinned by test.
        $acProxyOnly250 = -not $pstnAvailable
        $acConfidence250 = 'Medium'
        # Provenance-correct verify note, mirroring 180:199-203 rather than asserting the
        # records were absent when they were merely truncated.
        $acVerifyNote250 = if ($pstnCollected250) {
            " PSTN call records were collected but incomplete for this run, so this finding rests on the Teams meeting and call counts as a proxy -- verify actual dial-in conferencing usage before switching."
        } else {
            " PSTN call records were not available, so this finding rests on the Teams meeting and call counts as a proxy -- verify actual dial-in conferencing usage before switching."
        }
        if ($noAudioSku -and $noAudioPrice -gt 0 -and $annualSave -gt 0) {
            $noAudioName = Resolve-SkuFriendlyName $noAudioSku
            # The figure stays visible either way -- on the proxy path it is rendered as the
            # conditional it always was (the 215-WindowsLicenseWaste RC1 / 265-F3ToF1 RC1 /
            # 180:212 wording precedent), never in the booking voice.
            $acSavingsClaim250 = if ($acProxyOnly250) {
                "A confirmed downgrade would reduce spend by $([char]0x20AC)$($annualSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr.$acVerifyNote250"
            } else {
                "Potential annual savings: $([char]0x20AC)$($annualSave.ToString('N2', [cultureinfo]::InvariantCulture))"
            }
            if ($acProxyOnly250) { $acConfidence250 = 'Review' }
            $rec = [Recommendation]::new()
            $rec.Text = "Holds $e5Name$e5PriceLabel but $usageCtx If PSTN dial-in capability is not required, $noAudioName ($([char]0x20AC)$($noAudioPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) may be a better fit. $acSavingsClaim250"
            $rec.Savings = if ($acProxyOnly250) { [decimal]0 } else { $annualSave }
            if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Source=$userE5; Target=$noAudioSku; Comparison=$annualSave; Proxy=$acProxyOnly250; Days=$pstnWindowDays } }
            # BF-146 producer stamp (batch-B class (b)). Inside the priced-delta guard on
            # purpose: this is the only arm that books euros, and it books them against the
            # ONE E5 spelling picked at :56-59 (priced-target-preferred). A consumer deferring
            # to AUDIO_CONF_SHELFWARE must be able to tell that seat from a second co-held
            # suite -- the same SKU-precision this file already demands of its own BUNDLE and
            # FRONTLINE guards above. The informational else-branch below books 0 and stays
            # unstamped: no card, no claim.
            #
            # Round-4 PR 1: keyed on the FIGURE rather than on the branch, exactly as 180:227
            # already is. The proxy arm above lives inside this same priced-delta guard but
            # books 0, and an unbooked card claims nothing -- so a consumer deferring to
            # AUDIO_CONF_SHELFWARE (256:125-128) reads no claim there and keeps its own
            # alternative alive.
            if ($rec.Savings -gt 0) {
                $rec.Metadata.FlaggedSkus = [string[]]@($userE5)
                $rec.Metadata.PpuBaseSwap = @{ Source = $userE5; Target = $noAudioSku }
            }
        } else {
            $rec = [Recommendation]::new()
            $rec.Text = "Holds $e5Name$e5PriceLabel which includes Teams Audio Conferencing (PSTN dial-in), but $usageCtx If Audio Conferencing is not required, a license without this entitlement may be worth considering."
            $rec.Savings = 0
        }
        $rec.Confidence = $acConfidence250; $rec.Tier = 2
        return $rec
    }
}
