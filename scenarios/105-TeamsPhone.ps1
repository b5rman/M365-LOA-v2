# 105-TeamsPhone.ps1 - Teams Phone PSTN review and calling plan shelfware
# Source: M365-LOA.ps1 lines 4918-4972
@{
    Tag = 'TEAMS_PHONE'; Category = 'Teams Phone Review'; Tier = 2; Confidence = 'Review'; Priority = 105
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }

        $teamsPhoneSkus  = $tenant.SkuData.TeamsPhoneSkus
        $callingPlanSkus = $tenant.SkuData.CallingPlanSkus
        $results = [System.Collections.Generic.List[Recommendation]]::new()

        $hasTeamsPhone = $false; $hasCallingPlan = $false
        foreach ($sku in $ctx.SkuList) {
            if ($teamsPhoneSkus.Contains($sku))  { $hasTeamsPhone  = $true }
            if ($callingPlanSkus.Contains($sku)) { $hasCallingPlan = $true }
        }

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
        if ($hasStandaloneMcoev -and $ctx.IsSharedMailbox -and -not $sharedMailboxClaimed -and -not $nonHumanPremiumClaimed) {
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
                $rec.Text = "$nhType has Teams Phone ($([char]0x20AC)$($mcoevPrice.ToString('N2'))/mo) but non-human accounts only need Teams Shared Devices ($([char]0x20AC)$($sharedPrice.ToString('N2'))/mo). Savings: $([char]0x20AC)$($phoneSaving.ToString('N2'))/mo ($([char]0x20AC)$($phoneAnnual.ToString('N2'))/yr)."
                $rec.Savings = $phoneAnnual; $rec.Confidence = 'High'; $rec.Tier = 2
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
                $rec.Text = "This room or equipment account holds Teams Phone Standard ($([char]0x20AC)$($mcoevPrice.ToString('N2'))/mo). The Teams Shared Devices license is not supported on Teams Rooms hardware, so it is not a valid downgrade target here -- the room-device options are Teams Rooms Basic (no additional cost) or Teams Rooms Pro. Whether the Teams Phone entitlement can be reduced depends on the device: a booking-only resource may not need it, while a Teams Rooms device should move to a Teams Rooms plan. Review the device type and its Teams Rooms licensing before changing the phone entitlement."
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
            $dormancyCoFired = $priorResults.ContainsKey('DORMANT') -or
                $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
                $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
                $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH')
            $dormancyNote = if ($dormancyCoFired) {
                " This account also carries an activity-status finding -- before any license reclaim, confirm whether a Teams Phone number is assigned and serves a shared or resource line."
            } else { "" }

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
            # PR-C: the narrower of the two authority flags. $tpRouteAuthoritative is true on
            # every arm that reached a determination INCLUDING the two nonzero-log arms, which
            # determine the opposite thing (a route IS in use). Only the both-zero arm below --
            # both logs collected, both complete, both zero -- establishes the ABSENCE the
            # booking rests on, so the money keys on this flag and never on that one.
            $tpBothZeroAuthoritative = $false
            if ($tpPstnAvailable) {
                $tpProfile = if ($tenant.PstnCallProfile.ContainsKey($ctx.UPN)) { $tenant.PstnCallProfile[$ctx.UPN] } else { $null }
                $tpCpCount = if ($tpProfile) { [int]$tpProfile.Total } else { 0 }
                $tpDrCount = if ($tpProfile) { [int]$tpProfile.DirectRouting } else { 0 }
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
                        $tpBothZeroAuthoritative = $true
                    } elseif ($tpDrLoaded -and -not $tpDrComplete) {
                        # DR collected but paging-truncated: cannot make a confident DR-zero claim.
                        $tpRouteNote = " PSTN route check: 0 PSTN call records for this user in the last $tpWindow days (Calling Plan / Operator Connect / Teams Phone Mobile). The Direct Routing log was collected but truncated this run -- if Direct Routing is in use, confirm with the Teams administrator; otherwise there is no evidence a PSTN route is in use."
                    } else {
                        $tpRouteNote = " PSTN route check: 0 PSTN call records for this user in the last $tpWindow days (Calling Plan / Operator Connect / Teams Phone Mobile). Direct Routing calls are not captured by this log -- if Direct Routing is in use, confirm with the Teams administrator; otherwise there is no evidence a PSTN route is in use."
                    }
                }
            }

            $rec = [Recommendation]::new()
            # When an authoritative PSTN/DR determination was made (a nonzero call log on
            # either side, or a both-zero conclusion with the Direct Routing log loaded AND
            # complete) the route note below already carries that determination: the nonzero
            # arms state it outright, and the fully-authoritative both-zero arm presents the
            # two authoritative zero counts and lets them speak -- its explicit determination
            # sentence was deliberately trimmed (2026-07-28 card review). PR-C's reclaim
            # sentence below opens "With no calling route in evidence", which IS a hedged
            # determination clause -- but it names the EVIDENCE and then offers an option
            # ("may be a candidate for reclaim -- or for a calling route if telephony is
            # planned") rather than asserting that no route exists, which is the claim the
            # trimmed sentence made. Either way the
            # pre-DR-collection hedge ("If using Direct Routing ... review with the
            # Teams administrator") is stale and contradicts it -- collapse the preamble to
            # the factual opener. Keep the full hedge verbatim on the PstnData-unavailable /
            # DR-not-loaded / truncated paths where asking the Teams administrator is still
            # genuinely the right next step.
            $tpPreamble = if ($tpRouteAuthoritative) {
                "Teams Phone SKU assigned but no Microsoft Calling Plan detected."
            } else {
                "Teams Phone SKU assigned but no Microsoft Calling Plan detected. If using Direct Routing, Operator Connect, or Teams Phone Mobile, this is valid. If no PSTN route is configured, review with the Teams administrator."
            }

            # PR-C -- WHERE THE MONEY IS BOOKED, and why only there.
            # On the fully authoritative both-zero arm ($tpBothZeroAuthoritative) both call
            # logs were collected, both were complete, and both returned zero for this user:
            # the audit has ESTABLISHED that no calling route carried traffic over the window,
            # so the seat books the held phone SKU's annual cost at Confidence 'Medium'.
            # Every other arm still books NOTHING, for two different reasons: the two nonzero
            # arms determined the OPPOSITE (a route is in use), and on the truncated /
            # DR-not-collected / no-PstnData arms 0 calls genuinely is not proof of no route --
            # the unread pages may hold them -- so the old blanket judgment still stands there.
            # The $dormancyNote safety line stays on EVERY arm: a working number nobody signs
            # into is exactly the shared/resource-line pattern it warns about, and that matters
            # MORE once money is attached to the card, not less.
            #
            # SKU pick, in the repo's documented order (190's candidate pick, PR #166):
            # UNCLAIMED first -> PRICED -> SkuList order as the tie-break. Never price-sorted.
            #
            # UNCLAIMED: MCOEV sits in the suiteIncludes of 21 suites (SPE_E5, ENTERPRISEPREMIUM,
            # MEETING_ROOM, Teams Rooms Pro, the E5 no-Teams/EEA/HUB spellings, the EDU A5 pair,
            # DEVELOPERPACK_E5, ...), so 070-DuplicateDetection routinely flags a standalone
            # MCOEV held beside one, books its FULL cost and stamps it (070:198). Both recs are
            # Tier 2 and OutputWriter sums every Tier -le 2 rec, so without this guard one
            # 104.40 licence booked 208.80 (reproduced end to end; column 98 read
            # DUPLICATE=104.40;TEAMS_PHONE=104.40). SKU-PRECISE on purpose -- a second,
            # unclaimed phone seat on the same account keeps its own finding.
            #
            # PRICED: MCOEV_GOV, MCOEV_DOD and TEAMS_PHONE_STANDARD are real TeamsPhoneSkus
            # members with no price row. Taking the first member outright let an unpriced SKU
            # steal the pick, hit the R9 guard and delete a real reclaim on a priced MCOEV
            # sitting beside it. The priced filter therefore runs BEFORE the ordering, exactly
            # as 190's does ("a mapped-but-unpriced entry must not steal the pick"); the
            # unpriced-naming card is the fallback for when NO candidate is priced.
            #
            # PHONESYSTEM_VIRTUALUSER is excluded BY NAME, the same way Helpers.psm1's
            # Get-TeamsDependentAddonNote excludes it (cubic PR #83, Finding 5). The decision is
            # SKU-level, not account-level: the zero-cost Teams Phone RESOURCE ACCOUNT licence
            # (auto attendants, call queues) is not waste and is skipped, but a real MCOEV held
            # beside one is genuinely over-licensed on a routeless seat and still books.
            # Excluding it via its 0.00 price instead would route it to the price guard and
            # print "not in the current price list" -- a different, and untrue, statement.
            # KNOWN LIMIT -- the LEGACY resource-account shape is invisible to this filter, and
            # cannot be detected from the data this tool collects. Microsoft documents that a
            # resource account may still hold Teams Phone Standard (MCOEV) with NO
            # PHONESYSTEM_VIRTUALUSER beside it, and instructs admins to migrate those
            # ("If you currently have resource accounts configured with Teams Phone Standard
            # licenses, you must switch to a Teams Phone Resource Account license" --
            # microsoftteams/teams-add-on-licensing/virtual-user). Such an account is name-
            # invisible here, and its traffic is invisible too: auto attendant / call queue rows
            # are ucap_in/ucap_out, which carry no userPrincipalName and are skipped by
            # PstnCollection.psm1 (:105 and :153). So it reads zero-zero and reaches this arm.
            # ctx.IsPhoneResource does NOT help -- it is itself derived from holding
            # PHONESYSTEM_VIRTUALUSER (UserContext.psm1:488), so it shares the blindness.
            #
            # The finding is nonetheless CORRECT for that account: per the same Learn page the
            # licence is misassigned and should not be there. What would be wrong is the ACTION,
            # so the fix lives in remediation/RemediationActions.json, whose Steps now lead with
            # the auto-attendant/call-queue check and prescribe a SWAP to the free Resource
            # Account licence in ONE license activity -- Microsoft warns that doing it in two
            # can leave auto attendants and call queues non-functional.
            #
            # Primary protection is upstream: Learn says resource accounts "are disabled for
            # sign in and must remain so", and :9 early-returns on a disabled account. Only a
            # misconfigured, still-enabled legacy account reaches here.
            $tpPickedSku = $null
            if ($tpBothZeroAuthoritative) {
                $tpCandidates = @($ctx.SkuList | Where-Object {
                    $_ -ne 'PHONESYSTEM_VIRTUALUSER' -and $teamsPhoneSkus.Contains($_) -and
                    -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE','DUPLICATE_REVIEW') -Sku $_)
                })
                $tpPriced = @($tpCandidates | Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 })
                $tpPickedSku = if ($tpPriced.Count -gt 0) { $tpPriced[0] }
                               elseif ($tpCandidates.Count -gt 0) { $tpCandidates[0] }
                               else { $null }
            }
            $tpSavings = 0
            $tpReclaimNote = ""
            if ($tpPickedSku) {
                $tpMonthly = Get-SkuMonthlyPrice $tpPickedSku
                # The Telstra exclusion rides on the LEAD, not on the priced arm, because what
                # it qualifies is the reclaim SUGGESTION -- and both arms below make that
                # suggestion. The unpriced arm quotes no figure but still says "may be a
                # candidate for reclaim", so a Telstra-served tenant is misled there in exactly
                # the same way, minus a number. The hedged arms above are untouched: they
                # suggest nothing and their text is byte-pinned to master.
                $tpReclaimLead = " With no calling route in evidence, this seat may be a candidate for reclaim -- or for a calling route if telephony is planned. Note: Microsoft's PSTN call log does not include Telstra calling plans."
                if ($tpMonthly -gt 0) {
                    $tpSavings = [math]::Round($tpMonthly * 12, 2)
                    # TELSTRA EXCLUSION -- money-bearing on this arm only. Microsoft's own
                    # getPstnCalls reference states the API "doesn't return information for
                    # Telstra calling plans", so on a Telstra-served tenant a routeless-looking
                    # seat would book a reclaim off a log that structurally cannot hold its
                    # calls. Sentence kept BYTE-IDENTICAL to 106-PstnCallingPlanRightsize's
                    # (106:119) so a reader meets one wording for one fact. Operator Connect is
                    # NOT a gap -- pstnCallLogRow.operator is documented as covering third-party
                    # operators via the Operator Connect Program -- so the route note's existing
                    # "Calling Plan / Operator Connect / Teams Phone Mobile" claim stands.
                    # It leads with a plain " Note:" after a terminal period, never " -- Note:",
                    # which cleanBody would merge into the preceding sentence (the callout join
                    # rule); it renders as its own callout.
                    # Money sentence LAST: extractAmount runs on the RAW string and lifts a euro
                    # badge only from a TRAILING money sentence, so the caveat goes BEFORE it --
                    # anything appended after the figure buries the badge (the PR #200 class).
                    $tpReclaimNote = "$tpReclaimLead Potential annual savings: $([char]0x20AC)$($tpSavings.ToString('N2'))."
                } else {
                    # R9 price guard (106/232/026 convention): an unpriced SKU never invents a
                    # figure -- name the product and keep the Review/0 posture.
                    $tpReclaimNote = "$tpReclaimLead $(Resolve-SkuFriendlyName $tpPickedSku) is not in the current price list, so no figure is quoted."
                }
            }
            $rec.Text = "$tpPreamble$tpRouteNote$dormancyNote$tpReclaimNote"
            $rec.Savings = $tpSavings
            $rec.Confidence = if ($tpSavings -gt 0) { 'Medium' } else { 'Review' }
            $rec.Tier = 2
            # Single-claimant stamp keyed on the FIGURE, not on the arm: one $rec exit serves
            # both the booked and the zeroed paths (unpriced SKU, prior claim, resource
            # account, every hedged arm), and a card booking nothing must not stamp a claim
            # that would suppress a later scenario's finding on the same SKU.
            if ($tpSavings -gt 0) { $rec.Metadata.FlaggedSkus = [string[]]@($tpPickedSku) }
            $results.Add($rec)
        }

        # Calling Plan shelfware (0 calls)
        # Suppress when Tier-1 removal already recommended (calling-plan shelfware is inherent --
        # a dormant/no-activity/never-signed-in user's calling plan cost is already claimed by
        # that scenario's full-license-removal savings; flagging it again here double-claims it).
        $suppressCallingPlanShelfware = $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH')
        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        $userCallingPlanSkus = @($ctx.SkuList | Where-Object { $callingPlanSkus.Contains($_) -and $_ -ne "MCOPSTNC" })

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

            foreach ($cpSku in $userCallingPlanSkus) {
                $cpPrice = Get-SkuMonthlyPrice $cpSku
                if ($cpPrice -gt 0) {
                    $cpAnnual = [math]::Round($cpPrice * 12, 2)
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'CALLING_PLAN_SHELFWARE'
                    if ($pstnAvailable) {
                        $rec.Text = "$(Resolve-SkuFriendlyName $cpSku) ($([char]0x20AC)$($cpPrice.ToString('N2'))/mo) assigned but 0 $callBasis in $pstnWindowLabel.$cpDrNote$cpCtxNote Annual cost: $([char]0x20AC)$($cpAnnual.ToString('N2'))."
                        $rec.Confidence = 'High'
                        $rec.Savings = $cpAnnual
                    } else {
                        $rec.Text = "$(Resolve-SkuFriendlyName $cpSku) ($([char]0x20AC)$($cpPrice.ToString('N2'))/mo) assigned but 0 $callBasis in the last $rpDays days.$cpDrNote$cpCtxNote The PSTN call log could not confirm PSTN inactivity for this user this run (unavailable or truncated) -- 0 Teams (VoIP/video) calls is a fallback proxy, not confirmed PSTN inactivity; verify actual calling-plan usage before removing. Annual cost: $([char]0x20AC)$($cpAnnual.ToString('N2'))."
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
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
