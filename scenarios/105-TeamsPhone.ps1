# 105-TeamsPhone.ps1 - Teams Phone PSTN review and calling plan shelfware
# Source: M365-LOA.ps1 lines 4918-4972
@{
    Tag = 'TEAMS_PHONE'; Category = 'Teams Phone Review'; Tier = 2; Confidence = 'Review'; Priority = 105
    DependsOn = @('ActivityData')
    ReviewEvidence = $true
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant, [hashtable]$ReviewFacts)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }

        $teamsPhoneSkus  = $tenant.SkuData.TeamsPhoneSkus
        $callingPlanSkus = $tenant.SkuData.CallingPlanSkus
        # 2026-10-12 (licence expert, 2026-10-11): two subsets of the calling-plan set, built beside it
        # in Initialize-SkuData. Consumption billing (Communications Credits, the legacy PSTN Usage
        # plan) is never priced as shelfware below; a zero-minute plan (pay-as-you-go: a number and
        # 0 minutes) is a route only beside Communications Credits, which are themselves a set
        # member -- so $hasCallingPlan reads true for the pair and false for the plan alone.
        $consumptionCallingPlanSkus = $tenant.SkuData.CallingPlanConsumptionSkus
        $zeroMinuteCallingPlanSkus  = $tenant.SkuData.CallingPlanZeroMinuteSkus
        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # $zeroMinutePlanHeld = the first held pay-as-you-go spelling, or $null. It is read ONLY
        # inside the no-calling-plan block below, where $hasCallingPlan is false by construction,
        # so "held with no minute-granting plan and no Communications Credits" needs no second flag.
        $hasTeamsPhone = $false; $hasCallingPlan = $false; $zeroMinutePlanHeld = $null
        foreach ($sku in $ctx.SkuList) {
            if ($teamsPhoneSkus.Contains($sku))  { $hasTeamsPhone  = $true }
            if ($callingPlanSkus.Contains($sku)) {
                if ($zeroMinuteCallingPlanSkus.Contains($sku)) {
                    if (-not $zeroMinutePlanHeld) { $zeroMinutePlanHeld = $sku }
                } else {
                    $hasCallingPlan = $true
                }
            }
        }

        # NO GUEST_REVIEW TERM HERE, DELIBERATELY, and the reason is worth recording because
        # this scenario DOES co-fire with 125-GuestReview on a licensed guest holding a
        # calling plan (the same-seat matrix, 2026-09-03, measured it on both tenant
        # families) and, through its shared-mailbox arm, on a guest shared mailbox that
        # holds a standalone Teams Phone licence. Two independent reasons a defer would
        # be wrong:
        #
        #  1. It could never fire. Invoke-Scenarios runs scenarios in Priority order, and
        #     this file is Priority 105 against 125's 125 -- $priorResults cannot contain
        #     GUEST_REVIEW when this Evaluate runs. A guard that cannot fail is banned here.
        #  2. It is not a double-claim anyway, because each card of this file that books
        #     euros on a held licence names that licence in Metadata.FlaggedSkus -- the
        #     shared-mailbox TEAMS_PHONE_RIGHTSIZE the held MCOEV, CALLING_PLAN_SHELFWARE
        #     the held calling-plan partnumber (both below) -- and 125 nets every stamped
        #     prior out of its own figure: the claimed licences the guest actually holds
        #     out of its residual (via Get-PriorClaimedSkus), and each stamped prior's
        #     booked amount out of its whole-account route. 125's own disclosure sentence
        #     names the excluded licence and the amount already put forward. That is
        #     PR #165's designed composition, the same one 080-FrontlinePipeline relies on.

        # Teams Phone on non-human accounts
        $hasStandaloneMcoev = @($ctx.SkuList | Where-Object { $_ -eq "MCOEV" }).Count -gt 0
        # 020-SharedMailbox (Priority 20) and 025-NonHumanPremium (Priority 25) both run
        # before this scenario and can independently propose a different, mutually
        # exclusive right-size for the SAME shared-mailbox seat's whole-account cost --
        # 020's netted MDO-in-scope swap (Savings = AnnualCost - MDO P1) and 025's
        # premium-suite-to-EXO-P2 swap both already claim the account's annual cost the
        # same way this MCOEV->MCOCAP swap would; stacking this on top double-claims part
        # of the same euros. SAVINGS-AWARE: 020's SHARED_MAILBOX_HOLD/SHARED_MAILBOX_RETAIN
        # are separate tag keys (always Savings=0) and are deliberately NOT checked here --
        # that exclusion falls out naturally from keying on 'SHARED_MAILBOX' specifically,
        # not from any special-case logic. ContainsKey before the indexer (throws on a
        # missing key).
        $sharedMailboxClaimed = $priorResults.ContainsKey('SHARED_MAILBOX') -and
            (@($priorResults['SHARED_MAILBOX'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)
        $nonHumanPremiumClaimed = $priorResults.ContainsKey('NON_HUMAN_PREMIUM') -and
            (@($priorResults['NON_HUMAN_PREMIUM'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)
        # And SKU-PRECISE against 070-DuplicateDetection's stamp on the very licence this arm
        # would downgrade (the class-(b) idiom 230/240/095/220 use). 070 claims MCOEV whenever a
        # held suite bundles it, and its advice is to REMOVE the standalone -- so a downgrade of
        # that same licence is void advice AND a second figure on one MCOEV. Newly reachable on
        # 2026-09-06: on a retained shared mailbox whose only premium suite is unpriced,
        # 025-NonHumanPremium books nothing, so 070 runs where its claim used to cover this
        # population. Measured before the guard: DUPLICATE 104.40 plus this card's 74.40 on one
        # Teams Phone licence. The room/equipment branch below is deliberately untouched -- it
        # books nothing and gives no downgrade advice.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        $mcoevClaimedByPrior105 = Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku 'MCOEV' -HoldSafe
        if ($hasStandaloneMcoev -and $ctx.IsSharedMailbox -and -not $sharedMailboxClaimed -and -not $nonHumanPremiumClaimed -and -not $mcoevClaimedByPrior105) {
            $mcoevPrice  = Get-SkuMonthlyPrice "MCOEV"
            $sharedPrice = Get-SkuMonthlyPrice "MCOCAP"
            $phoneSaving = [math]::Round($mcoevPrice - $sharedPrice, 2)
            $phoneAnnual = [math]::Round($phoneSaving * 12, 2)
            # Price guard: a SKU missing from the pricing CSV returns 0, which would emit a
            # negative or inflated savings figure (same pattern as the calling-plan path below).
            if ($mcoevPrice -gt 0 -and $phoneSaving -gt 0) {
                $nhType = "Shared Mailbox"
                $rec = [Recommendation]::new()
                $rec.Tag = 'TEAMS_PHONE_RIGHTSIZE'
                $phoneLead105 = "$nhType has Teams Phone ($([char]0x20AC)$($mcoevPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but non-human accounts only need Teams Shared Devices ($([char]0x20AC)$($sharedPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo)."
                $rec.Text = "$phoneLead105 Savings: $([char]0x20AC)$($phoneSaving.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($phoneAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
                $rec.Savings = $phoneAnnual; $rec.Confidence = 'High'; $rec.Tier = 2
                # THE ALTERNATIVE BESIDE 085 (owner ruling 2026-11-23, one of the three double claims tracked after PR #420). 085-SuiteInversion (Priority 85) consolidates the base suite
                # and its add-ons into one E5 license, and when it BOOKS with this Teams Phone licence among the add-ons it absorbs, its stamp names MCOEV. That consolidation and this swap
                # are alternative uses of the same licence -- an E5 already carries Teams Phone, so the consolidation counts this licence's whole price (104.40 today) while the swap keeps a
                # Teams Shared Devices licence and frees 74.40; swapping and then consolidating the rest frees the consolidation's figure less 104.40 plus 74.40, never more than the
                # better of the two alone -- and OutputWriter sums
                # every Tier 2 card, so a held shared mailbox holding Microsoft 365 E3 (no Teams) + Teams Phone + the Purview Suite booked 27.36 + 74.40 = 101.76. The ruling: the row books
                # the better achievable saving ONCE, each route's full net saving taken from the same starting stack. This card books what the swap adds over 085's booked figure (the arm below), never
                # below 0: worth more (74.40 against 27.36) it books the 47.04 difference and the row is the swap's own 74.40; worth less (74.40 against 152.16 on a richer stack) it books
                # 0, stays visible for comparison and stamps nothing, and the row is the consolidation's. ONLY when 085 booked AND its stamp names MCOEV: a 085 card at 0 or one that did
                # not absorb this licence leaves the swap at its whole figure. The remediation proposal files an account whose swap is worth more under this card's package (the condition
                # of the ruling: the proposal names the action that delivers the total) -- RemediationEngine keys that on $alternativeMarker105's words in this card's text, so the
                # sentence carrying them must stay on both arms below, word for word.
                $siBooked105 = [decimal]0
                if ($priorResults.ContainsKey('SUITE_INVERSION')) {
                    foreach ($siRec105 in $priorResults['SUITE_INVERSION']) {
                        if ($siRec105.Savings -gt $siBooked105 -and $siRec105.Metadata -and $siRec105.Metadata.ContainsKey('FlaggedSkus') -and
                            ([string[]]$siRec105.Metadata['FlaggedSkus']) -contains 'MCOEV') { $siBooked105 = [decimal]$siRec105.Savings }
                    }
                }
                if ($siBooked105 -gt 0) {
                    $alternativeMarker105 = 'are alternative uses of the same Teams Phone license'
                    $siSentence105 = " The Suite Inversion assessment on this account puts forward $([char]0x20AC)$($siBooked105.ToString('N2', [cultureinfo]::InvariantCulture))/yr by consolidating the suite and its add-ons into one E5 license, this Teams Phone license included."
                    $increment105 = [math]::Round($phoneAnnual - $siBooked105, 2)
                    if ($increment105 -gt 0) {
                        $incrementMonthly105 = [math]::Round($increment105 / 12, 2)
                        $rec.Text = "$phoneLead105$siSentence105 The swap and the consolidation $alternativeMarker105, and the swap alone saves $([char]0x20AC)$($phoneAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr, so only the $([char]0x20AC)$($increment105.ToString('N2', [cultureinfo]::InvariantCulture))/yr difference is booked here. Savings: $([char]0x20AC)$($incrementMonthly105.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($increment105.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
                        $rec.Savings = $increment105
                    } else {
                        $rec.Text = "$phoneLead105 Swapping it would otherwise save about $([char]0x20AC)$($phoneAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr, shown for comparison only and not booked here.$siSentence105 The swap and the consolidation $alternativeMarker105, and the consolidation saves more."
                        $rec.Savings = [decimal]0
                    }
                }
                # THE STAMP. Where this card books (the price guard above makes the swap positive; beside a better 085 route it books 0), it names the licence its
                # figure rests on, like every other booking card of this scenario. The claim is PARTIAL: the card proposes a
                # swap to Teams Shared Devices, so what it books is the difference between the two prices and never the
                # licence's whole price, and a later card nets this booked figure. 125-GuestReview is the later card that
                # matters: on a guest shared mailbox its whole-account route counts the Teams Phone licence at its full price,
                # and both of its netting terms read stamped priors only, so without this line one licence was counted twice
                # -- this saving beside 125's route over the whole stack. The room/equipment card below books nothing and
                # stamps nothing: a card at 0 claims no licence -- nor does this card when 085's consolidation is the better route above.
                if ($rec.Savings -gt 0) { $rec.Metadata = @{ FlaggedSkus = [string[]]@('MCOEV') } }
                if ($tenant -and $tenant['IncludeAssessmentText'] -and $siBooked105 -gt 0) { $rec.Metadata.Presentation = @{ Swap=$phoneAnnual; Consolidation=$siBooked105; SwapPreferred=($increment105 -gt 0) } }
                $results.Add($rec)
            }
        }
        # RC4: rooms/equipment are a DIFFERENT right-size case -- the Teams Shared Devices (MCOCAP)
        # license is NOT supported on Teams Rooms hardware (the repo rulepack says to move those to
        # Teams Rooms Basic/Pro). The correct target is genuinely ambiguous (a booking-only resource
        # may not need Teams Phone at all; a Teams Rooms device should move to a Teams Rooms plan --
        # Basic is no-cost, Pro costs MORE than Teams Phone Standard), so surface a Review with no
        # positive savings figure rather than the unsupported MCOCAP downgrade.
        if ($hasStandaloneMcoev -and $ctx.IsRoomOrEquipment) {
            $mcoevPrice = Get-SkuMonthlyPrice "MCOEV"
            if ($mcoevPrice -gt 0) {
                $rec = [Recommendation]::new()
                $rec.Tag = 'TEAMS_PHONE_RIGHTSIZE'
                $rec.Text = "This room or equipment account holds Teams Phone Standard ($([char]0x20AC)$($mcoevPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo). The Teams Shared Devices license is not supported on Teams Rooms hardware, so it is not a valid downgrade target here -- the room-device options are Teams Rooms Basic (no additional cost) or Teams Rooms Pro. Whether the Teams Phone entitlement can be reduced depends on the device: a booking-only resource may not need it, while a Teams Rooms device should move to a Teams Rooms plan. Review the device type and its Teams Rooms licensing before changing the phone entitlement."
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                $results.Add($rec)
            }
        }

        # Teams Phone without calling plan
        # RC7 ordinal 35: MCOTEAMS_ESSENTIALS ("Teams Phone with Calling Plan", per this
        # repo's own M365SkuData.json friendly name) bundles its own Microsoft 365 Domestic
        # Calling Plan (MCOPSTN1) at service-plan level alongside MCOEV -- it is absent from
        # $callingPlanSkus (a SKU-level set), so without this check a holder was falsely told
        # "no Microsoft Calling Plan detected." Deliberately a LOCAL override, NOT added to
        # $callingPlanSkus itself -- that shared set also drives CALLING_PLAN_SHELFWARE's
        # pricing loop below, and MCOTEAMS_ESSENTIALS is not a separately-priced standalone
        # calling-plan add-on that scenario should ever price.
        $hasBundledCallingPlan = @($ctx.SkuList | Where-Object { $_ -eq 'MCOTEAMS_ESSENTIALS' }).Count -gt 0
        if ($hasTeamsPhone -and -not $hasCallingPlan -and -not $hasBundledCallingPlan -and -not $ctx.IsSharedMailbox -and -not $ctx.IsRoomOrEquipment) {
            # 2026-07-16: a full-stack reclaim (NEVER_SIGNED_IN etc.) and "this may be a live
            # phone line" are not a customer choice -- the phone-line fact is a SAFETY GATE on
            # the reclaim, most valuable precisely on a dormant account (the resource-line
            # pattern: a working number nobody signs into). Reuses the exact dormancy key set
            # this file's own CALLING_PLAN_SHELFWARE suppression already keys on below.
            #
            # SHARED_MBX_CANDIDATE joins that set (2026-09-03 same-seat sweep): 040/030 emit
            # it INSTEAD OF the DORMANT / NEVER_SIGNED_IN parents named here, so a
            # receive-only mailbox booked for conversion read as "no reclaim claim" and the
            # phone-line safety gate never engaged on exactly the shape it is most valuable
            # for -- a working number on an account somebody is about to unlicense.
            # Test-SharedMbxConversionClaimed is used with its SAVINGS-AWARE default, so a
            # hedged candidate (the PSTN-unmeasured arm) leaves this card exactly as it was.
            # No money moves at this site anyway: every rec in this block is Savings 0.
            $dormancyCoFired = $priorResults.ContainsKey('DORMANT') -or
                $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
                $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
                $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or
                (Test-SharedMbxConversionClaimed $priorResults)
            # SIG-59 (signal sweep 2026-08-28): $dormancyNote is now built AFTER the route
            # block below -- on the authoritative arms the route note has just made a call-log
            # determination, and re-asking "confirm whether a Teams Phone number is assigned"
            # right after it contradicted that determination on the same card. PR #111's
            # recorded preamble collapse is scoped to $tpPreamble; this closes the same gap
            # for the dormancy ask.

            # Batch 3 Item 3: the tool holds the answer to "is a PSTN route configured?" --
            # $tenant.PstnCallProfile. Answer it instead of asking the customer. RC2: only
            # when the PstnData token is present; the ctx.TeamsCalls VoIP figure is NOT PSTN
            # evidence and must never back this claim (RC6 ord-30; see :100-104 below).
            # T1 (PR8): getDirectRoutingCalls IS now collected -- folded into the profile as
            # a DirectRouting count (PstnCollection.psm1) -- so this note now answers the
            # Direct Routing half directly instead of deferring it to the Teams administrator.
            # A confident "no Direct Routing calls" claim is made ONLY when the DR log was
            # actually collected ($tenant.PstnDirectRoutingLoaded); an absent DirectRouting
            # count is ambiguous (collected-and-zero vs DR fetch failed), so without the flag
            # the note keeps the pre-T1 "confirm with the Teams administrator" hedge.
            # Base-rec-local names; the CALLING_PLAN_SHELFWARE block below keeps its own copy.
            $tpPstnAvailable = $tenant -and ($tenant.AvailableData -contains 'PstnData') -and $tenant.ContainsKey('PstnCallProfile')
            $tpRouteNote = ""
            $tpRouteAuthoritative = $false
            $tpCpCount = 0; $tpDrCount = 0; $tpConfCount = 0
            if ($tpPstnAvailable) {
                $tpProfile = if ($tenant.PstnCallProfile.ContainsKey($ctx.UPN)) { $tenant.PstnCallProfile[$ctx.UPN] } else { $null }
                $tpCpCount = if ($tpProfile) { [int]$tpProfile.Total } else { 0 }
                $tpDrCount = if ($tpProfile) { [int]$tpProfile.DirectRouting } else { 0 }
                # PR #221 (CodeRabbit): Total counts conferencing dial-in/out rows too, and
                # :143's own caveat says those rows alone do not prove a phone route -- the
                # dormancy note below needs the Conference counter to discriminate real
                # phone-route usage from conf-only usage (095's ContainsKey idiom; every
                # profile-creation path carries the key per PstnCollection PR #113).
                $tpConfCount = if ($tpProfile -and $tpProfile.ContainsKey('Conference')) { [int]$tpProfile.Conference } else { 0 }
                $tpWindow = if ($tenant.ContainsKey('PstnWindowDays')) { $tenant.PstnWindowDays } else { 90 }
                $tpDrLoaded = $tenant -and ($tenant.PstnDirectRoutingLoaded -eq $true)
                # Finding 2 (cubic PR #108): a confident "0 Direct Routing call records" claim
                # requires the DR log both loaded AND complete -- a truncated DR fetch may hold
                # this user's calls in the unread pages. Absent key = complete (back-compat).
                $tpDrComplete = (-not $tenant.ContainsKey('PstnDirectRoutingComplete')) -or ($tenant.PstnDirectRoutingComplete -ne $false)
                # Paging-truncation guard (PR #84 deferred cubic finding): a truncated log
                # with zero rows for this user does not prove no PSTN route is configured --
                # the missing pages may hold them. Presence (either count -gt 0) is
                # unaffected; only the confident-absence sentence is gated, falling back to
                # no note at all (same as when PstnData itself is unavailable).
                $tpComplete = Test-PstnDataComplete -Tenant $tenant
                if ($tpDrCount -gt 0) {
                    # Direct Routing calls are self-evidence: a route IS configured and in use.
                    $tpCpAlso = if ($tpCpCount -gt 0) { " (plus $tpCpCount call$(if ($tpCpCount -eq 1) { '' } else { 's' }) in Microsoft's PSTN log)" } else { "" }
                    $tpRouteNote = " PSTN route check: $tpDrCount Direct Routing call record$(if ($tpDrCount -eq 1) { '' } else { 's' }) for this user in the last $tpWindow days$tpCpAlso -- a PSTN route IS configured and in use."
                    $tpRouteAuthoritative = $true
                } elseif ($tpCpCount -gt 0) {
                    $tpDrTail = if ($tpDrLoaded -and $tpDrComplete) {
                        "Direct Routing calls are logged separately and none were recorded for this user"
                    } elseif ($tpDrLoaded -and -not $tpDrComplete) {
                        "Direct Routing calls are logged separately; that log was collected but truncated this run, so any Direct Routing calls for this user may not be counted here"
                    } else {
                        "Direct Routing calls are logged separately and are not counted here"
                    }
                    $tpRouteNote = " PSTN route check: $tpCpCount PSTN call record$(if ($tpCpCount -eq 1) { '' } else { 's' }) for this user in the last $tpWindow days -- PSTN usage is present. Note: conferencing dial-in/out rows count here too, and on their own do not prove a phone route; $tpDrTail."
                    $tpRouteAuthoritative = $true
                } elseif ($tpComplete) {
                    if ($tpDrLoaded -and $tpDrComplete) {
                        $tpRouteNote = " PSTN route check: 0 PSTN call records and 0 Direct Routing call records for this user in the last $tpWindow days."
                        $tpRouteAuthoritative = $true
                    } elseif ($tpDrLoaded -and -not $tpDrComplete) {
                        # DR collected but paging-truncated: cannot make a confident DR-zero claim.
                        $tpRouteNote = " PSTN route check: 0 PSTN call records for this user in the last $tpWindow days (Calling Plan / Operator Connect / Teams Phone Mobile). The Direct Routing log was collected but truncated this run -- if Direct Routing is in use, confirm with the Teams administrator; otherwise there is no evidence a PSTN route is in use."
                    } else {
                        $tpRouteNote = " PSTN route check: 0 PSTN call records for this user in the last $tpWindow days (Calling Plan / Operator Connect / Teams Phone Mobile). Direct Routing calls are not captured by this log -- if Direct Routing is in use, confirm with the Teams administrator; otherwise there is no evidence a PSTN route is in use."
                    }
                }
            }

            # Live PSTN route (Direct Routing, or non-conference Calling Plan / Operator Connect
            # / Teams Phone Mobile rows) means "Phone without a Microsoft Calling Plan SKU" is
            # the intended design. Emitting TEAMS_PHONE here made confirmed-OK DR users the
            # primary category on otherwise-healthy seats (the reference tenant: 28 DR users = 28 primary
            # Teams Phone Review). Conference-only rows still do not prove a phone route
            # (PR #221) -- those keep the rec. A co-fired dormancy/reclaim tag keeps the rec
            # as a safety gate so 030/040/050 do not strip Phone off a working number.
            $tpLiveRoute = $tpRouteAuthoritative -and (
                $tpDrCount -gt 0 -or
                ($tpCpCount -gt $tpConfCount)
            )
            if ($tpLiveRoute -and -not $dormancyCoFired) {
                # do not add the TEAMS_PHONE rec; CALLING_PLAN_SHELFWARE below is independent
            } else {
                $rec = [Recommendation]::new()
                # Collapse the stale "If using Direct Routing ... this is valid" hedge only
                # when the route note already carries a complete Direct Routing determination
                # (live route proved, or an authoritative log with DR loaded AND complete).
                # Conference-only PSTN rows set $tpRouteAuthoritative via the CP path even
                # when DR was never loaded or was truncated -- those still need the hedge,
                # because conference rows do not prove a phone route and the DR tail then
                # says the DR log was not counted. Savings/Tier/Confidence are unchanged --
                # 0 calls is not proof of no route; the note keeps its own safety framing.
                # 2026-10-12: a pay-as-you-go plan held without Communications Credits gets its own
                # lead (the plan is there; the minutes are not), on the same two arms as the
                # no-plan lead, whose two sentences stay byte-identical. A plan beside the credits
                # never reaches this block ($hasCallingPlan is true for the pair).
                $tpNoPlanLead = if ($zeroMinutePlanHeld) {
                    "Teams Phone SKU assigned with $(Resolve-SkuFriendlyName $zeroMinutePlanHeld) but no Communications Credits detected. That plan grants a phone number and no calling minutes, so without Communications Credits this account has no outbound calling route on it."
                } else {
                    "Teams Phone SKU assigned but no Microsoft Calling Plan detected."
                }
                $tpNoPlanHedge = if ($zeroMinutePlanHeld) {
                    " If using Direct Routing, Operator Connect, or Teams Phone Mobile, this is valid. If no other PSTN route is configured, review with the Teams administrator whether Communications Credits are needed."
                } else {
                    " If using Direct Routing, Operator Connect, or Teams Phone Mobile, this is valid. If no PSTN route is configured, review with the Teams administrator."
                }
                $tpPreamble = if (
                    $tpLiveRoute -or
                    ($tpRouteAuthoritative -and $tpDrLoaded -and $tpDrComplete)
                ) {
                    $tpNoPlanLead
                } else {
                    "$tpNoPlanLead$tpNoPlanHedge"
                }
                # SIG-59 four-arm dormancy note (see the comment above the route block):
                # NON-CONFERENCE authoritative usage (a Direct Routing call, or CP rows beyond
                # the Conference count) => the log already shows a live line on a dormant
                # account (the resource-line pattern the ask exists to catch) -- state it;
                # authoritative CONF-ONLY rows (PR #221 CodeRabbit: conf rows do not prove a
                # phone route, :143's own caveat) => state what the rows are and KEEP the
                # number-assignment ask; authoritative both-zero => the window recorded no use,
                # but a number can still be assigned unused, so THAT half stays the ask; not
                # authoritative => today's ask verbatim. $tpCpCount/$tpDrCount/$tpConfCount are
                # initialised to 0 above the route block; $tpRouteAuthoritative can only be true
                # when that block ran, so the -and short-circuit keeps this safe.
                $dormancyNote = ""
                if ($dormancyCoFired) {
                    $tpNonConfUsage = ($tpRouteAuthoritative -and (($tpDrCount -gt 0) -or ($tpCpCount -gt $tpConfCount)))
                    $dormancyNote = if ($tpNonConfUsage) {
                        " This account also carries an activity-status finding, yet the call log above shows the line in use -- the shared or resource-line pattern -- so review what the line serves before any license reclaim."
                    } elseif ($tpRouteAuthoritative -and $tpCpCount -gt 0) {
                        " This account also carries an activity-status finding, and the call log above holds only conferencing dial-in/out rows -- not proof of a phone route. Confirm whether a Teams Phone number is assigned and serves a shared or resource line before any license reclaim."
                    } elseif ($tpRouteAuthoritative) {
                        " This account also carries an activity-status finding -- the call log above recorded no use in its window, though a Teams Phone number could still be assigned; confirm before any license reclaim."
                    } else {
                        " This account also carries an activity-status finding -- before any license reclaim, confirm whether a Teams Phone number is assigned and serves a shared or resource line."
                    }
                }
                $rec.Text = "$tpPreamble$tpRouteNote$dormancyNote"
                # Preserve the exact number-protection decision outside the recommendation.
                if ($null -ne $ReviewFacts) { $ReviewFacts[$rec] = @{ NumberProtection=[bool]$dormancyCoFired } }
                if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Live=$tpLiveRoute; Direct=$tpDrCount; Calls=$tpCpCount; Measured=$tpRouteAuthoritative; ZeroMinute=$zeroMinutePlanHeld; Days=$(if ($tpPstnAvailable) { $tpWindow }) } }
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                $results.Add($rec)
            }
        }

        # Calling Plan shelfware (0 calls)
        # Suppress when Tier-1 removal already recommended (calling-plan shelfware is inherent --
        # a dormant/no-activity/never-signed-in user's calling plan cost is already claimed by
        # that scenario's full-license-removal savings; flagging it again here double-claims it).
        # SHARED_MBX_CANDIDATE joins the same set here, and at THIS site the euros matter:
        # the calling plan sits inside the stack the conversion removes, so booking its cost
        # again is the same double-claim this list already exists to prevent -- 6 measured
        # seats. (No GUEST_REVIEW term: see the note beside $hasTeamsPhone above.)
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        $suppressCallingPlanShelfware = (Test-DormancyRemovalPresent $priorResults -HoldSafe) -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('ONBOARDING_WATCH') -or
            (Test-SharedMbxConversionClaimed $priorResults)
        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        # Every held calling plan except the consumption pair (Communications Credits, the PSTN Usage
        # plan: USD 0 idle, never shelfware). The pay-as-you-go fee and the unpriced fixed-fee plans
        # stay in: a zero-call holder's fee is real shelfware, priced or reported as unpriced below.
        $userCallingPlanSkus = @($ctx.SkuList | Where-Object { $callingPlanSkus.Contains($_) -and -not $consumptionCallingPlanSkus.Contains($_) })

        # Zero-PSTN-calls determination. Prefer the authoritative getPstnCalls log (PR5,
        # collected into $tenant.PstnCallProfile) when available -- a calling plan's shelfware
        # condition is "no PSTN calls", which the PSTN call log answers directly. ctx.TeamsCalls
        # is the Teams activity report's 1:1 "Call Count" (VoIP/video participation), NOT a PSTN
        # metric, so the two genuinely diverge; it is only a fallback for when PstnData was not
        # collected (CallRecords.Read.All absent / download failed), where 106 is also skipped.
        # Using PSTN data here also partitions cleanly with 106-PstnCallingPlanRightsize on the
        # same source: 0 PSTN calls -> 105 (remove); domestic-only calls -> 106 (downgrade).
        $pstnAvailable = $tenant -and ($tenant.AvailableData -contains 'PstnData') -and $tenant.ContainsKey('PstnCallProfile')
        $cpDrCount = 0
        if ($pstnAvailable) {
            $cpProfile = if ($tenant.PstnCallProfile.ContainsKey($ctx.UPN)) { $tenant.PstnCallProfile[$ctx.UPN] } else { $null }
            $cpCallCount = if ($cpProfile) { [int]$cpProfile.Total } else { 0 }
            # T1 final-review fix (PR8): Direct Routing is now collected into the same profile
            # (PstnCollection.psm1). DR calls never draw on a Microsoft Calling Plan, so they do
            # NOT change the shelfware determination or savings -- but a DR-active user's card
            # must not read a flat "0 PSTN calls" claim their own collected call log contradicts
            # (the user places PSTN calls; they just route over the customer's own SBC). The
            # count feeds a disclosure note + a scoped basis label below. Absent key reads 0.
            $cpDrCount = if ($cpProfile) { [int]$cpProfile.DirectRouting } else { 0 }
            # Paging-truncation guard (PR #84 deferred cubic finding): zero rows for this
            # user on a truncated PSTN log is not authoritative for absence -- fall back to
            # the existing Teams-calls proxy/hedged path exactly as if PstnData were
            # unavailable. Presence ($cpCallCount -gt 0) is unaffected.
            $cpComplete = Test-PstnDataComplete -Tenant $tenant
            if ($cpCallCount -le 0 -and -not $cpComplete) {
                $pstnAvailable = $false
                $noPstnCalls = ($ctx.Teams -and $ctx.TeamsCalls -eq 0)
                $callBasis = 'Teams calls'
            } else {
                $noPstnCalls = ($cpCallCount -le 0)
                $callBasis = 'PSTN calls'
            }
        } else {
            $noPstnCalls = ($ctx.Teams -and $ctx.TeamsCalls -eq 0)
            $callBasis = 'Teams calls'
        }

        # BF-106 (same-seat class a): 020-SharedMailbox and 025-NonHumanPremium both price
        # the WHOLE account -- 020's netted swap books (AnnualCost - MDO P1) and 025 books
        # (MonthlyCost - EXO Plan 2) * 12 -- so the calling plan's own euros are already
        # inside their figure. Both scenarios are Tier 2, so OutputWriter SUMS this rec on
        # top of theirs and the same plan is paid for twice in the savings column. Reuses
        # the SAVINGS-AWARE variables the MCOEV branch above already computes (:35-38): a
        # blocked prior (SHARED_MAILBOX_HOLD / SHARED_MAILBOX_RETAIN are separate tag keys,
        # always Savings=0) claims nothing and must leave this finding live.
        if ($userCallingPlanSkus.Count -gt 0 -and $noPstnCalls -and -not $suppressCallingPlanShelfware -and
            -not $sharedMailboxClaimed -and -not $nonHumanPremiumClaimed) {
            # Teams activity context: is the user active in Teams but just not calling?
            $cpCtxParts = [System.Collections.Generic.List[string]]::new()
            if ($ctx.TeamsMeetings -gt 0) { [void]$cpCtxParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsMeetings -Singular 'meeting')") }
            if ($ctx.TeamsChatMsg -gt 0) { [void]$cpCtxParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsChatMsg -Singular 'chat message')") }
            $cpCtxNote = if ($cpCtxParts.Count -gt 0) { " Other Teams usage: $($cpCtxParts -join ', ')." } else { "" }

            # RC2 (finding #37): on the fallback basis (PstnData unavailable), ctx.TeamsCalls
            # is VoIP/video 1:1 participation, NOT a PSTN metric (see the comment above) --
            # a desk-phone user who only places calling-plan PSTN calls shows 0 Teams calls
            # and would otherwise be booked full-cost/High-confidence shelfware on a metric
            # that cannot establish PSTN inactivity. Demote to Review on that basis only; the
            # authoritative PSTN-log basis is unaffected. Twin fix: the authoritative
            # sentence's window used the raw -ReportPeriod token, but getPstnCalls hard-caps
            # at 90 days regardless of ReportPeriod (same RC6-class fix already applied to
            # 106/180/250, missed here) -- now uses tenant.PstnWindowDays.
            $pstnWindowLabel = if ($tenant -and $tenant.ContainsKey('PstnWindowDays')) { "$($tenant.PstnWindowDays)d" } else { '90d' }

            # T1 final-review fix (PR8): when the same profile shows Direct Routing activity,
            # scope the authoritative zero claim to the calling-plan log (a DR-active user DOES
            # place PSTN calls) and disclose the DR calls, stating explicitly why they do not
            # indicate calling-plan use. DR-free profiles render byte-identically to before.
            $cpDrNote = ""
            if ($cpDrCount -gt 0) {
                $cpDrNote = " Note: $cpDrCount Direct Routing call record$(if ($cpDrCount -eq 1) { '' } else { 's' }) exist$(if ($cpDrCount -eq 1) { 's' } else { '' }) for this user in the same window -- Direct Routing routes calls over the customer's own SBC and does not use a Microsoft Calling Plan, so those calls do not indicate this calling plan is in use."
                if ($pstnAvailable) { $callBasis = "calls in Microsoft's calling-plan PSTN log" }
            }

            # The fallback-basis caveat, written ONCE for the priced and the unpriced arm below (the
            # static-literal budget gate counts each copy of a sentence over 40 tokens).
            $cpProxyCaveat = " The PSTN call log could not confirm PSTN inactivity for this user this run (unavailable or truncated) -- 0 Teams (VoIP/video) calls is a fallback proxy, not confirmed PSTN inactivity; verify actual calling-plan usage before removing."

            # TEXT-ONLY compatibility note when 090-TeamsUnbundling co-fired (scenario-logic-text
            # audit H2, owner disposition 2026-11-19). The suite's no-Teams delta and this
            # calling-plan reclaim are different licences and fit together; without the sentence
            # the Assessment can read as two competing remedies. Changes no figure.
            # Audit finding 32: only beside a swap 090 books. One held over the telephone service, or without a price, is not proposed.
            $tuCompatNote105 = if ($priorResults.ContainsKey('TEAMS_UNBUNDLING') -and @($priorResults['TEAMS_UNBUNDLING'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0) {
                " A separate Teams Unbundling option also appears in this assessment -- that suite swap and reclaiming this calling plan address different licences and fit together."
            } else { "" }

            foreach ($cpSku in $userCallingPlanSkus) {
                $cpPrice = Get-SkuMonthlyPrice $cpSku
                $rec = [Recommendation]::new()
                $rec.Tag = 'CALLING_PLAN_SHELFWARE'
                if ($cpPrice -gt 0) {
                    $cpAnnual = [math]::Round($cpPrice * 12, 2)
                    if ($pstnAvailable) {
                        $rec.Text = "$(Resolve-SkuFriendlyName $cpSku) ($([char]0x20AC)$($cpPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) assigned but 0 $callBasis in $pstnWindowLabel.$cpDrNote$cpCtxNote$tuCompatNote105 Annual cost: $([char]0x20AC)$($cpAnnual.ToString('N2', [cultureinfo]::InvariantCulture))."
                        $rec.Confidence = 'High'
                        $rec.Savings = $cpAnnual
                    } else {
                        $rec.Text = "$(Resolve-SkuFriendlyName $cpSku) ($([char]0x20AC)$($cpPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) assigned but 0 $callBasis in the last $rpDays days.$cpDrNote$cpCtxNote$cpProxyCaveat$tuCompatNote105 Annual cost: $([char]0x20AC)$($cpAnnual.ToString('N2', [cultureinfo]::InvariantCulture))."
                        $rec.Confidence = 'Review'
                        # BF-106 (second half): the Savings assignment used to sit outside this
                        # if/else and booked $cpAnnual on BOTH arms. This arm's own text says
                        # the PSTN log could not confirm inactivity and asks the reader to
                        # verify before removing -- booking the full reclaim anyway puts money
                        # the tool cannot stand behind into the savings column (the same
                        # unconfirmed-premise rule 215-WindowsLicenseWaste's RC1 fix applied).
                        # The annual COST stays in the prose above: it is a fact about the
                        # licence, not a claim about what removing it would recover.
                        $rec.Savings = [decimal]0
                    }
                } else {
                    # 2026-10-12: a calling plan with no price row (MCOPSTN_6, MCOPSTN5_US,
                    # MCOPSTNEAU2, the US pay-as-you-go spelling, the GOV pair) used to be
                    # dropped here in silence. The repo's unpriced-target rule: the card names
                    # the licence at Review with no figure -- no cost sentence, no euro of any
                    # kind -- until the owner supplies a price, when the arm above takes over.
                    # The two bases keep their own window and proxy sentences.
                    $cpUnpricedNote = " A savings figure is unavailable because this calling plan is not in the current price list."
                    if ($pstnAvailable) {
                        $rec.Text = "$(Resolve-SkuFriendlyName $cpSku) assigned but 0 $callBasis in $pstnWindowLabel.$cpDrNote$cpCtxNote$tuCompatNote105$cpUnpricedNote"
                    } else {
                        $rec.Text = "$(Resolve-SkuFriendlyName $cpSku) assigned but 0 $callBasis in the last $rpDays days.$cpDrNote$cpCtxNote$cpProxyCaveat$tuCompatNote105$cpUnpricedNote"
                    }
                    $rec.Confidence = 'Review'
                    $rec.Savings = [decimal]0
                }
                $rec.Tier = 2
                # Single-claimant hygiene (2026-07-20 deep review Slice 1, latent-only --
                # no other scenario reads TEAMS_PHONE/CALLING_PLAN_SHELFWARE via
                # Test-SkuClaimedByPrior today): name the SKU this per-SKU rec claimed,
                # mirroring 095-Shelfware's per-SKU idiom, so a future consumer can defer
                # SKU-precisely instead of adding a blanket tag check.
                $rec.Metadata = @{ FlaggedSkus = [string[]]@($cpSku) }
                $results.Add($rec)
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
