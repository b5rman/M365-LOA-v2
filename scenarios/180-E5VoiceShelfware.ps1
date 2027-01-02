# 180-E5VoiceShelfware.ps1 - E5 Voice shelfware (swap to No-PSTN variant)
# Source: M365-LOA.ps1 lines 5830-5854
@{
    Tag = 'E5_VOICE'; Category = 'E5 Voice Review'; Tier = 2; Confidence = 'Medium'; Priority = 180
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Suppress when contradictory scenarios already fired
        if ($priorResults.ContainsKey('NON_HUMAN_PREMIUM')) { return $null }
        # BF-067 / BF-093: the frontline defer moved DOWN, below the SKU pick -- see the guard
        # after $e5Sku is resolved. It is savings-aware and SKU-precise there, and it no longer
        # names FRONTLINE_BLOCKED at all.
        # BF-155: the TEAMS_UNBUNDLING defer moved DOWN with it, for the same two reasons and
        # by the same precedent -- see the guard beside the frontline one below.
        # Defer when 010 has claimed this account for license REMOVAL (DISABLED_ACCOUNT /
        # DISABLED_ACCOUNT_REVIEW / DISABLED_SHARED_MAILBOX / INACTIVE_HOLD) -- a voice
        # downgrade rec on top would contradict it and double-claim savings. NOT suppressed
        # for SHARED_MAILBOX_HOLD (base license stays licensed for the hold).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Suppress when Tier-1 removal already recommended (voice shelfware is inherent)
        #
        # SHARED_MBX_CANDIDATE joins the chain via Test-SharedMbxConversionClaimed
        # (2026-09-03 same-seat sweep, 12 measured seats): 040/030 emit it INSTEAD OF the
        # DORMANT / NEVER_SIGNED_IN parents named here, so an E5 mailbox already booked for
        # conversion to an unlicensed shared mailbox also collected this no-PSTN swap. The
        # helper's SAVINGS-AWARE default applies: a hedged candidate (the PSTN-unmeasured
        # arm, which cannot cost the conversion yet) books nothing and leaves this swap
        # live, since keeping the E5 for its telephony is exactly what the hedge is about.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if ((Test-DormancyRemovalPresent $priorResults -HoldSafe) -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            (Test-SharedMbxConversionClaimed $priorResults) -or
            $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }

        # SHARED_MAILBOX (2026-09-03 same-seat sweep, 8 measured seats): 020-SharedMailbox
        # removes the licence outright on its safe-removal arm (Tier 1, whole stack) and on
        # its MDO-netted arm (Tier 2, AnnualCost minus MDO P1), so the E5 this scenario
        # would swap for its no-PSTN twin is already gone in both. 026 and 070 already
        # honour those claims; this file did not, and both being Tier 2 means OutputWriter
        # sums them.
        #
        # SAVINGS-AWARE, the 070/BF-015 idiom. SHARED_MAILBOX_HOLD and
        # SHARED_MAILBOX_RETAIN are separate always-Savings-0 keys where the licence STAYS,
        # and on a retained mailbox an unused Audio Conferencing entitlement is still
        # genuinely swappable -- so they must not suppress (026's PR #105 rule).
        #
        # GUEST_REVIEW joins it (4 measured seats, same sweep): 125-GuestReview books the
        # guest's residual whole stack but runs at Priority 125, BEFORE this scenario, so its
        # Get-PriorClaimedSkus netting cannot see this card's claim and it emits no tag the
        # dormancy chain above sees. The pair only became visible in this sweep, because
        # 050-NoActivity used to fire NO_ACTIVITY on an inactive licensed guest and suppress
        # this file through that chain; 125 owns those seats now. Also SAVINGS-AWARE: 125's
        # free-SKU and unpriced-dependency arms book 0, and there this swap still stands.
        foreach ($claimTag180 in 'SHARED_MAILBOX', 'GUEST_REVIEW') {
            if (-not $priorResults.ContainsKey($claimTag180)) { continue }
            if (@($priorResults[$claimTag180] | Where-Object { $_.Savings -gt 0 }).Count -gt 0) { return $null }
        }
        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up; 162 measured seats):
        # 130 books this whole stack against one Exchange plan, so the E5 voice-edition swap
        # books euros that replacement already counts, and 250's Audio Conferencing card (which
        # defers to this one) stands down on the same predicate. Savings-aware.
        if (Test-LegacyServiceReplacementBooked $priorResults) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135's Mail
        # Contact conversion frees this whole stack, so the voice-edition swap beside it books euros the
        # conversion already counts; 250's Audio Conferencing card carries the same predicate, since this
        # card standing down releases it. Savings-aware.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-ForwardingReclaimBooked $priorResults -HoldSafe) { return $null }

        # DR-010 (PR-2 Task 18): the three no-Teams/EEA E5 spellings that still bundle
        # MCOMEETADV join the trigger list.
        #
        # BF-072: the 500-seat HUB twin of O365_w/o_Teams_Bundle_M5 joins them. 230 and 285
        # already carry it; this file and 250 did not, so a HUB-M5-only holder produced no
        # card from either. Its MCOMEETADV content was originally an INFERENCE -- the
        # spelling had no suiteIncludes row until BF-135/PR 2 filled it; the row now confirms
        # MCOMEETADV -- and it aliases to SPE_E5 and its non-HUB twin
        # carries MCOMEETADV + MCOEV with TEAMS1 absent, so the inference is sound and it is
        # the same treatment the already-listed HUB without-AC spelling gets.
        # NO EURO MOVES: both HUB spellings are unpriced, so the price guard below still
        # returns null for them. The point is cross-file consistency and a hole that closes
        # itself the day the catalogue carries verified CSP figures for the HUB channel.
        $e5VoiceSkus = @("SPE_E5","MICROSOFT365_E5","ENTERPRISEPREMIUM",
                         "Microsoft_365_E5_(no_Teams)","O365_w/o_Teams_Bundle_M5",
                         "O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB",
                         "Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes")
        # BF-046: the former $e5NoVoiceSkus list was assigned and never read anywhere in the
        # repo -- both of its literals live on as values in $noVoiceMap below, which is the
        # real (and variant-aware) swap-target source.
        $hasE5Voice = @($ctx.SkuList | Where-Object { $_ -in $e5VoiceSkus }).Count -gt 0
        if (-not $hasE5Voice) { return $null }

        # RC6 ord 63: ctx.TeamsCalls (Teams activity "1:1 Call Count" = VoIP/video, available
        # on ANY Teams license) does not measure the capability this SKU swap removes --
        # Audio Conferencing dial-in for meetings. Use the same PSTN-authority-with-fallback
        # pattern as 250-AudioConfShelfware (the SKU swap's sibling scenario, targeting the
        # identical no-PSTN variant): when the real call log is available, gate on it;
        # otherwise keep the VoIP proxy but demote confidence, since it is an orthogonal
        # metric, not confirmed evidence of Audio Conferencing idleness.
        $pstnEvidence = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
        if ($pstnEvidence.HasUsage) { return $null }  # Using voice features (confirmed or proxy)
        # BF-057: the PROXY path only (Authoritative $false) -- Test-HasPstnEvidence falls back
        # to ctx.TeamsCalls there, and organizing a meeting is exactly what consumes Audio
        # Conferencing dial-in, the capability this swap removes. Sibling 250-AudioConfShelfware
        # (same swap, same no-PSTN target) already treats it that way at :97; without this term
        # the two scenarios disagree about the same evidence for the same recommendation. NOT
        # applied on the authoritative path: the real getPstnCalls log already folds dial-in
        # rows in (Test-HasPstnEvidence's contract), so a confirmed zero there is a confirmed
        # zero, and re-adding a proxy term would override measured data with a weaker signal.
        if (-not $pstnEvidence.Authoritative -and $ctx.TeamsMeetingsOrganized -gt 0) { return $null }

        # DR-010: variant-preserving target map (RC4 class). A no-Teams base maps to its
        # own no-Teams without-Audio-Conferencing twin -- NEVER to SPE_E5_NOPSTNCONF,
        # which would silently re-bundle Teams. The with-Calling-Minutes spelling has NO
        # entry on purpose (no no-Teams-with-Calling-Minutes-without-AC variant exists);
        # its null target keeps the price guard below silent rather than proposing a
        # swap that would drop the calling plan.
        $noVoiceMap = @{
            'ENTERPRISEPREMIUM' = 'ENTERPRISEPREMIUM_NOPSTNCONF'
            'SPE_E5'            = 'SPE_E5_NOPSTNCONF'
            'MICROSOFT365_E5'   = 'SPE_E5_NOPSTNCONF'
            'Microsoft_365_E5_(no_Teams)' = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing'
            'O365_w/o_Teams_Bundle_M5'    = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing'
            'O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB' = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing_(500_seats_min)_HUB'
        }
        # cubic PR #95 P2 (same class as 250): on a multi-E5 co-hold, prefer a candidate
        # with a swap target -- a bare first-match could pick the unmapped
        # with-Calling-Minutes spelling and silently suppress a real E5 Voice finding.
        #
        # BF-072 extends that preference by one tier, and it is not cosmetic: the HUB entry
        # added above is MAPPED but its target is UNPRICED, so a mapped-only preference would
        # let a HUB co-hold win the pick from a genuinely swappable SPE_E5 and re-open the
        # very P2 bug the tier below was written to close. Prefer a candidate whose target is
        # actually priced, then any mapped candidate, then the first candidate. Every target
        # mapped before this change is priced, so tiers 1 and 2 select identically today.
        $e5VoiceCandidates = @($ctx.SkuList | Where-Object { $_ -in $e5VoiceSkus })
        $e5Sku = $e5VoiceCandidates | Where-Object { $noVoiceMap.ContainsKey($_) -and (Get-SkuMonthlyPrice $noVoiceMap[$_]) -gt 0 } | Select-Object -First 1
        if (-not $e5Sku) { $e5Sku = $e5VoiceCandidates | Where-Object { $noVoiceMap.ContainsKey($_) } | Select-Object -First 1 }
        if (-not $e5Sku) { $e5Sku = $e5VoiceCandidates | Select-Object -First 1 }

        # BF-067 / BF-093 -- the frontline defer, rewritten. It used to be a blanket
        # ContainsKey over FRONTLINE / FRONTLINE_RESCUE / FRONTLINE_BLOCKED at the top of the
        # file, and both halves of that were wrong.
        #
        # FRONTLINE_BLOCKED IS DROPPED OUTRIGHT, not made savings-aware (BF-067). All TEN of
        # 080's FRONTLINE_BLOCKED emissions book Savings = 0, Review, Tier 2, and every one of
        # them KEEPS the source suite -- the tag means "this seat is NOT a viable F-series
        # candidate", so nothing about it makes an Audio-Conferencing swap void or
        # double-counted. It is neither class (a) (no euros to double-book) nor class (c) (the
        # advice is not meaningless -- web/mobile-only usage if anything corroborates low
        # dial-in). A `Savings -gt 0` filter over it could NEVER fire, which is the vacuous
        # guard this repo bans; the honest form is removal. Siblings 090:177-179, 085:53-56,
        # 130:47-49, 140:235, 185:139-141 and 260:51 already reason exactly this way -- the
        # old comment here claimed 180 was "the last instance still omitting it", which had
        # stopped being true.
        #
        # FRONTLINE / FRONTLINE_RESCUE stay, but SAVINGS-AWARE (BF-093): those tags book money
        # only when 080 found a real target, and only then is the premium suite actually
        # replaced by an F3/F1/E1/E3 that carries no MCOMEETADV -- both Tier 2, so OutputWriter
        # would SUM two mutually exclusive replacements for one licence. A Savings=0 FRONTLINE
        # or FRONTLINE_RESCUE is an unresolved hedge that leaves the E5 in place, so this swap
        # is still live.
        #
        # SKU-PRECISE, and that is why the guard had to move below the pick: 080 emits at most
        # one rec about ITS OWN $userPremiumSku (first premium suite in SkuList order that 070 has not put forward)
        # while this scenario picks $e5Sku through a three-tier priced-target-preferred scan.
        # On a two-suite co-hold (e.g. SPE_E3 + SPE_E5) those land on different licences, and a
        # positive claim about the E3 must not delete the E5 finding. $e5Sku does not exist at
        # the top of the file, so the guard cannot live there. Idiom copied from 090:186-194.
        $frontlineClaimedSkus180 = @()
        foreach ($frontKey180 in @('FRONTLINE', 'FRONTLINE_RESCUE')) {
            if ($priorResults.ContainsKey($frontKey180)) {
                $frontlineClaimedSkus180 += @($priorResults[$frontKey180] | Where-Object { $_.Savings -gt 0 } |
                    ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
            }
        }
        if ($frontlineClaimedSkus180 -contains $e5Sku) { return $null }

        # EX-11 FOLLOW-UP (CodeRabbit on #228, reproduced before fixing). The bare
        # NON_HUMAN_PREMIUM guard at :10 USED to cover rooms, because 025 claimed the whole
        # account on a room at Priority 25. That release makes 025 shared-mailbox-only and
        # hands rooms to 160-RoomEquipment, so :10 stopped protecting this scenario's room
        # population and nothing replaced it. Measured on a room holding SPE_E5 with
        # authoritative confirmed-zero PSTN: 160 booked EUR 732.48 to remove the licence
        # outright while this scenario booked EUR 77.28 to swap it for the no-PSTN twin --
        # two mutually exclusive targets for one seat, both Tier 2, summed at
        # OutputWriter.psm1:89 to EUR 809.76 on an account costing EUR 732.48 a year.
        # Lives HERE rather than at :10 for the same reason the two guards around it do:
        # $e5Sku does not exist at the top of the file, and a claim about a co-held OTHER
        # suite must not delete this scenario's finding about the E5. Savings-aware because a
        # blocked or held room books 0 and KEEPS the licence, where the swap stays live.
        $roomClaimedSkus180 = if ($priorResults.ContainsKey('ROOM_EQUIPMENT')) {
            @($priorResults['ROOM_EQUIPMENT'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }
        if ($roomClaimedSkus180 -contains $e5Sku) { return $null }

        # BF-155 -- the TEAMS_UNBUNDLING defer, rewritten and RELOCATED here from the top of
        # the file, where it was a bare `ContainsKey(...) { return $null }`. Both halves of
        # that were wrong, and the SKU half is the bigger one.
        #
        # SKU-PRECISE, which is why it had to move: 090-TeamsUnbundling emits at most one rec
        # about the FIRST Teams-bundled spelling in SkuList order (090:186), while this
        # scenario picks $e5Sku at :92-95 through a three-tier priced-target-preferred scan
        # over its own seven E5 spellings. On an ordinary mixed-licence co-hold -- SPE_E3
        # ahead of SPE_E5 -- 090 books a real no-Teams swap on the E3 and the bare tag
        # deleted this scenario's EUR 77.28/yr finding on a licence 090 never looked at.
        # $e5Sku does not exist at the top of the file, so the guard could not live there.
        #
        # SAVINGS-AWARE: 090 stamps on EVERY arm (090:286 sits above its :296 priced/unpriced
        # split), including the informational one it takes when the held spelling has no
        # no-Teams twin -- SPE_E5_CALLINGMINUTES is in its trigger list with no map entry.
        # That arm books 0 and leaves the licence exactly where it was, so it claims nothing
        # and this swap is still live. Both layers are load-bearing here, and each is
        # exercised on its own.
        #
        # Idiom copied verbatim from the frontline guard directly above; sibling consumers
        # 250:153-157 and 255:86-89 carry the same shape for this same tag.
        $teamsUnbundlingClaimedSkus180 = if ($priorResults.ContainsKey('TEAMS_UNBUNDLING')) {
            @($priorResults['TEAMS_UNBUNDLING'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }
        if ($teamsUnbundlingClaimedSkus180 -contains $e5Sku) { return $null }

        # 070'S DUPLICATE CLAIM ON THE PICKED E5 (2026-11-23, one of the three double claims tracked after PR #420). 070-DuplicateDetection (Priority 70) puts a licence forward for REMOVAL
        # when another held licence already covers it -- Microsoft 365 E5 beside the E5 with Calling Minutes, which carries everything E5 does -- and stamps it. Removing that E5 and swapping
        # it for its no-PSTN twin are alternatives on ONE licence, and the removal always frees more, so the swap is void advice beside it AND a second figure on the same licence: OutputWriter
        # sums every Tier 2 card, so this card's 77.28 rode on 070's 732.48 (E5 + E5 with Calling Minutes + Visio: 732.48 + 104.40 Visio shelfware + 77.28, capped at the account's 888.48 where
        # the two real actions free 836.88). SKU-PRECISE against the pick, the idiom of the three guards above and of 105's guard on the same 070 stamp: a claim on ANOTHER held E5 spelling
        # leaves this card's own finding live. A stamp is a claim whatever it books -- 070 advises removing the licence either way, and a swap of a licence on its way out is contradictory
        # advice (the class-(c) reading 105's guard takes too). -HoldSafe as on every claim read in this file (no 070 card carries the hold stamp today).
        if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $e5Sku -HoldSafe) { return $null }

        $e5Price = Get-SkuMonthlyPrice $e5Sku
        $noVoiceSku = if ($noVoiceMap.ContainsKey($e5Sku)) { $noVoiceMap[$e5Sku] } else { $null }
        # Price guard (repo convention 106/232/026): no target, or an unpriced target,
        # must not fall through to a delta computed against 0 -- that would book the
        # base's FULL price as "savings" for a swap target that doesn't exist.
        if (-not $noVoiceSku) { return $null }
        $noVoicePrice = Get-SkuMonthlyPrice $noVoiceSku
        if ($noVoicePrice -le 0) { return $null }
        $savings = [math]::Round($e5Price - $noVoicePrice, 2)
        if ($savings -le 0) { return $null }

        $annSavings = [math]::Round($savings * 12, 2)
        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        $pstnWindowDays = if ($tenant -and $tenant.ContainsKey('PstnWindowDays')) { $tenant.PstnWindowDays } else { 90 }

        # Headline usage claim: state only what was actually measured. Authoritative PSTN
        # data can confirm zero PSTN/conferencing usage even when TeamsCalls (VoIP) is
        # nonzero, so the old blanket "0 Teams calls" framing no longer applies there.
        $usageClaim = if ($pstnEvidence.Authoritative) {
            "no PSTN calls or Audio Conferencing dial-in were recorded in the last $pstnWindowDays days"
        } else {
            "0 Teams calls in the last $rpDays days"
        }

        # RC6 ord 62: meeting/chat counts are informational Teams activity context, not
        # evidence about Audio Conferencing dial-in usage -- never frame them as proof that
        # "voice specifically is unused".
        $voiceCtxParts = [System.Collections.Generic.List[string]]::new()
        if ($ctx.TeamsMeetings -gt 0) { [void]$voiceCtxParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsMeetings -Singular 'meeting')") }
        if ($ctx.TeamsChatMsg -gt 0) { [void]$voiceCtxParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsChatMsg -Singular 'chat message')") }
        if ($pstnEvidence.Authoritative) {
            $voiceCtx = if ($voiceCtxParts.Count -gt 0) { " Other Teams activity: $($voiceCtxParts -join ', ')." } else { "" }
            $verifyNote = ""
            $confidence = 'Medium'
            # BF-085 (twin of 105's second half): the money follows the evidence. The PSTN
            # log confirmed zero dial-in here, so the delta is bookable.
            $bookedSavings = $annSavings
            $savingsClaim = "Savings: $([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($annSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
        } else {
            $voiceCtx = if ($voiceCtxParts.Count -gt 0) {
                " Other Teams activity: $($voiceCtxParts -join ', ') -- this does not confirm whether Audio Conferencing dial-in was used."
            } elseif ($ctx.TeamsTotal -eq 0) {
                # BF-057: "No Teams activity at all" was asserted from TeamsTotal alone, which
                # sums only four counters (UserContext.psm1:193 = chat + private chat + calls +
                # meetings ATTENDED). It excludes TeamsMeetingsOrganized and reads nothing from
                # the teamsDeviceUsage report, so "at all" claimed more than was measured --
                # a Teams lurker or a meetings organizer read as totally silent. Name the
                # counters instead. (Unlike 090/091 this scenario's gate is deliberately NOT
                # widened on device signals: every $noVoiceMap target keeps Teams and strips
                # only Audio Conferencing, so Teams client evidence does not contradict the
                # recommendation and gating on it would suppress correct findings.)
                " No Teams chats, calls or meetings attended were recorded in the report period."
            } else { "" }
            # Task B2: Test-HasPstnEvidence's Authoritative=$false covers two different
            # provenance states -- PSTN data was never collected at all, or it WAS
            # collected but the getPstnCalls paging backstop tripped (truncated). Naming
            # the wrong one as "not available" is a false provenance claim when the data
            # actually exists, just incomplete. $pstnCollected checks presence directly
            # (mirrors the pstnAvailable idiom in 105/250) since Test-PstnDataComplete
            # alone cannot distinguish "never collected" from "collected but truncated" --
            # both read as $false from that helper.
            $pstnCollected = $tenant -and $tenant.ContainsKey('AvailableData') -and
                             (@($tenant.AvailableData) -contains 'PstnData') -and
                             $tenant.ContainsKey('PstnCallProfile')
            $verifyNote = if ($pstnCollected -and -not (Test-PstnDataComplete -Tenant $tenant)) {
                " PSTN call records were collected but incomplete for this run; this finding falls back to the Teams VoIP/video call count as a proxy -- verify actual dial-in conferencing usage before switching."
            } else {
                " PSTN call records were not available; this finding is based on the Teams VoIP/video call count as a proxy for Audio Conferencing usage -- verify actual dial-in conferencing usage before switching."
            }
            $confidence = 'Review'
            # BF-085: this arm's own verify note says the finding rests on a VoIP/video call
            # count that cannot establish Audio Conferencing dial-in either way, so the swap
            # delta is not a claim the audit can stand behind -- book nothing and keep the
            # figure in prose as the conditional it always was (the 215-WindowsLicenseWaste
            # RC1 / 265-F3ToF1 RC1 wording precedent). Confidence stays Review and the
            # verify note is untouched.
            $bookedSavings = [decimal]0
            $savingsClaim = "A confirmed downgrade would reduce spend by $([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($annSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
        }

        $rec = [Recommendation]::new()
        $rec.Text = "Has $(Resolve-SkuFriendlyName $e5Sku) ($([char]0x20AC)$($e5Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but $usageClaim.$voiceCtx The No-PSTN variant ($([char]0x20AC)$($noVoicePrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) may be worth considering. $savingsClaim$verifyNote"
        $rec.Savings = $bookedSavings; $rec.Confidence = $confidence; $rec.Tier = 2
        if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Source=$e5Sku; Target=$noVoiceSku; Comparison=$annSavings; Proxy=(-not $pstnEvidence.Authoritative); Days=$pstnWindowDays } }
        # BF-146 producer stamp (batch-B class (b)). This scenario resolves ONE E5 spelling
        # through the three-tier priced-target-preferred scan at :92-95 and prices only that
        # one, so a consumer deferring to E5_VOICE must be able to match the licence actually
        # claimed -- on a two-suite co-hold a claim about the other seat must not delete its
        # own finding (the same reason this file's OWN frontline guard at :126-133 is
        # SKU-precise against $e5Sku).
        # BOOKED PATH ONLY, keyed on the figure rather than on the branch: the VoIP-proxy arm
        # books 0 by construction since BF-085 (its verify note says the evidence cannot
        # establish dial-in either way), so it claims nothing and stays unstamped.
        if ($bookedSavings -gt 0) {
            $rec.Metadata.FlaggedSkus = [string[]]@($e5Sku)
            $rec.Metadata.PpuBaseSwap = @{ Source = $e5Sku; Target = $noVoiceSku }
        }
        return $rec
    }
}
