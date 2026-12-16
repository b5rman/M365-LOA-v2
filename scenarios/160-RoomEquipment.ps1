# 160-RoomEquipment.ps1 - Room/Equipment mailbox licensing
# Source: M365-LOA.ps1 lines 4285-4353
@{
    Tag = 'ROOM_EQUIPMENT'; Category = 'Room/Equipment'; Tier = 2; Confidence = 'High'; Priority = 160
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsRoomOrEquipment) { return $null }
        # Lane D (EX-11): dead for rooms in production -- 025-NonHumanPremium is
        # shared-mailbox-only now, so it can never fire on this scenario's population.
        # KEPT as belt-and-braces, the same philosophy 025's own defer block records for
        # its SHARED_MAILBOX_HOLD / DISABLED_SHARED_MAILBOX terms: the guard is the
        # readable statement of intent, and 025 is free to change shape without this
        # file noticing.
        if ($priorResults.ContainsKey('NON_HUMAN_PREMIUM')) { return $null }

        # ------------------------------------------------------------------------
        # Owner request 2026-08-28 -- STATE the Teams-Rooms-device question instead of
        # asking it. Both licensing branches below used to close with the static ask
        # "a Teams Rooms Basic/Pro license is needed only when a Teams Rooms device
        # signs in with this account", which delegated to the reader a fact the audit
        # already collects per account. This is the PR #119 DEPENDENCY-FINDING shape
        # (Get-MdoDependencyFinding / Get-IntuneDependencyFinding): determined-positive,
        # determined-negative, or unmeasured-so-keep-the-ask-and-name-the-cause.
        #
        # Four states. The if/elseif chain below evaluates them 1 -> 4 -> 3 -> 2,
        # because 4 is a data-availability gate that must precede the two states which
        # READ that data, and 2 is the catch-all. In production 3 and 4 are mutually
        # exclusive anyway (SkuInventory.psm1 derives SignInDataLoaded from the very
        # lookup UserContext.psm1:443-461 populates LastSignIn from, so an unloaded
        # report leaves both channels blank) -- 4 is checked first as the FAIL-CLOSED
        # order, so an unexpected record can never be read as measured evidence.
        #   1. Sign-in blocked        -- configuration answers it; no device CAN sign in.
        #      (Rooms are commonly sign-in-disabled by design, which is why 010:21
        #      early-returns on IsRoomOrEquipment and hands the account here.) Checked
        #      first because IsAccountEnabled comes from the directory object, not the
        #      sign-in report, so it survives state 4's cause.
        #   4. Data not loaded        -- unmeasured; keep the ask and NAME the cause.
        #   3. Data loaded, record exists -- something signs in; the licensing question is
        #      genuinely OPEN, and Intune corroborates only under its own gate.
        #   2. Data loaded, no record -- consistent with booking-only. Confidence in the
        #      NEGATIVE extends 030-NeverSignedIn's April-2020 reasoning to BOTH channels,
        #      which needs the LATER of the two coverage dates. Microsoft Graph's
        #      signInActivity resource type states them separately: Entra maintains
        #      interactive sign-ins "going back to April 2020" and non-interactive ones
        #      "going back to May 2020" (learn.microsoft.com/graph/api/resources/
        #      signinactivity, verified 2026-08-28). This card's negative rests on BOTH
        #      fields being blank, so the completeness claim may only be made for an
        #      account created on/after 1 MAY 2020 with a known creation date (2a) --
        #      030 itself reads only the interactive channel, which is why its own
        #      boundary is the earlier date and this one may not be. Anything older, or
        #      with no creation date, states the absence without the claim (2b).
        #
        # $roomSignInOpen means "this determination did NOT close the question" -- true for
        # 2b, 3 and 4, false for 1 and 2a. It demotes an otherwise-High branch to Review,
        # which is the repo's confidence-is-EVIDENCE-STRENGTH rule: state 3 answers "a
        # license may be required", state 4 has no answer at all, and state 2b is the
        # bucket 030-NeverSignedIn itself demotes ($_signInConfidence = 'Review' at
        # 030:775) because a pre-April-2020 sign-in would never have been recorded. 2b's
        # own closing sentence asks the reader to review, so High there would contradict
        # the card's own last line. States 1 and 2a are closed determinations and keep
        # High. Savings is 0 on every branch this touches, so nothing here moves money.
        # ------------------------------------------------------------------------
        $roomHasInteractive    = -not [string]::IsNullOrWhiteSpace([string]$ctx.LastSignIn)
        $roomHasNonInteractive = -not [string]::IsNullOrWhiteSpace([string]$ctx.LastNonInteractiveSignIn)
        # `-ne ''` is DEAD for a measured zero on these [object] int-or-empty fields
        # (`0 -ne ''` is $false -- CLAUDE.md, the 215:50 idiom), and a room device that
        # connected today reports 0 days. Read them as strings.
        $roomIntDays = if (-not [string]::IsNullOrWhiteSpace([string]$ctx.DaysSinceSignIn)) { [int]$ctx.DaysSinceSignIn } else { $null }
        $roomNiDays  = if (-not [string]::IsNullOrWhiteSpace([string]$ctx.DaysSinceNonInteractive)) { [int]$ctx.DaysSinceNonInteractive } else { $null }

        $roomSignInOpen = $false
        # MEDIUM-2 (Lane D fix round): set by state 3 only -- it is the one determination
        # that NAMES Teams Rooms Basic, so it is the "leading mention" the certified-hardware
        # qualifier belongs on, and the EX-12 ladder sentence below then drops its repeat.
        $roomBasicMentioned = $false
        if (-not $ctx.IsAccountEnabled) {
            # State 1 -- the strongest evidence available: nothing can authenticate.
            $roomSignInNote = " Sign-in is blocked on this account, so no Teams Rooms device can sign in with it. No Teams Rooms license is needed while sign-in stays blocked."
        }
        elseif (-not $ctx.SignInDataLoaded) {
            # State 4 -- unmeasured. Keep the ask, name the cause (RC2 discipline).
            $roomSignInOpen = $true
            $roomSignInNote = " Sign-in activity was not collected on this run, so whether a device signs in with this account could not be determined. Review whether a Teams Rooms device uses this account before changing its licensing."
        }
        elseif ($roomHasInteractive -or $roomHasNonInteractive) {
            # State 3 -- a record exists. Name the evidence, then state the consequence.
            # Interactive is preferred; the non-interactive channel is named only when the
            # interactive one is blank, so the sentence never claims the wrong channel.
            $roomSignInOpen = $true
            if ($roomHasInteractive) {
                $roomWhen = $ctx.LastSignIn
                $roomChan = 'interactive'
                $roomAge  = $roomIntDays
            } else {
                $roomWhen = $ctx.LastNonInteractiveSignIn
                $roomChan = 'non-interactive'
                $roomAge  = $roomNiDays
            }
            # The day count is dropped rather than guessed when the field is unmeasured.
            $roomAgeClause = if ($null -ne $roomAge) { ", $(Get-LoaCountPhrase -Count $roomAge -Singular 'day') ago" } else { "" }
            $roomSignInNote = " A sign-in is on record for this account: the last $roomChan sign-in was $roomWhen$roomAgeClause."
            # Intune corroboration, gated exactly as Get-IntuneDependencyFinding is: a
            # FAILED device fetch reports 0 devices for EVERY account, so a 0 may never be
            # rendered as evidence, and the sentence is withheld entirely when the
            # inventory did not load. Absent key reads NOT loaded (the 028/225/226/227/260
            # scenario convention -- the fail-closed direction for a corroboration claim).
            $roomDevicesLoaded = ($null -ne $tenant) -and $tenant.ContainsKey('ManagedDevicesLoaded') -and $tenant.ManagedDevicesLoaded
            if ($roomDevicesLoaded -and $ctx.ManagedDeviceCount -gt 0) {
                $roomSignInNote += " Intune shows $(Get-LoaCountPhrase -Count $ctx.ManagedDeviceCount -Singular 'enrolled device') registered to this account."
            }
            # MEDIUM-2 (Lane D fix round): "on certified hardware" moved ONTO this sentence.
            # It is the card's leading Basic mention in state 3 -- the one state whose actual
            # concern is an uncertified DIY PC (F11) -- and it used to promise Basic
            # unqualified, with the qualifier arriving only two sentences later inside the
            # EX-12 ladder. The ladder now drops its repeat instead (see $roomLadderShort).
            $roomSignInNote += " If a Teams Rooms device uses this account, a Teams Rooms Basic license on certified hardware (no cost, limited to 25 per tenant) or Teams Rooms Pro is required. Review which device or service uses this account."
            $roomBasicMentioned = $true
        }
        else {
            # State 2 -- data loaded, neither channel has a record.
            # 1 MAY 2020, not 030's 1 Apr: this branch's negative rests on the
            # NON-interactive field being blank as well, and Entra's coverage of that
            # channel starts a month later (see the block comment above). Using the
            # earlier date would extend an interactive-only guarantee to a channel it
            # was never made about. Everything else states the absence plainly.
            $roomCreatedComplete = $false
            if (-not [string]::IsNullOrWhiteSpace([string]$ctx.AccountCreatedDate)) {
                $roomCreatedDt = [datetime]::MinValue
                if ([datetime]::TryParseExact([string]$ctx.AccountCreatedDate, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$roomCreatedDt)) {
                    $roomCreatedComplete = ($roomCreatedDt -ge [datetime]::new(2020, 5, 1))
                }
            }
            if ($roomCreatedComplete) {
                $roomSignInNote = " No interactive or non-interactive sign-in is recorded for this account. Entra sign-in records cover its entire lifetime (created $($ctx.AccountCreatedDate)), so no Teams Rooms device has ever signed in with it. No Teams Rooms license is needed today."
            } else {
                # State 2b -- the absence is real but not provably complete. The same
                # class of bucket 030:775 demotes, and the sentence below ends in an ask,
                # so the question is not closed: $roomSignInOpen stays consistent with
                # what the card actually says. The sentence names BOTH coverage dates
                # because either channel's gap is enough to make the absence ambiguous.
                $roomSignInOpen = $true
                $roomSignInNote = " No interactive or non-interactive sign-in is recorded for this account, which is consistent with a booking-only resource. Entra has only recorded interactive sign-ins since April 2020 and non-interactive sign-ins since May 2020, so an earlier device sign-in would not appear here. Review whether a Teams Rooms device uses this account before changing its licensing."
            }
        }

        if (-not $ctx.IsLicensed) {
            $rec = [Recommendation]::new()
            $rec.Text = "$($ctx.MailboxType) -- no user license assigned. Booking-only resource mailboxes require no license.$roomSignInNote"
            # High stays only where the determination CLOSES the question (states 1
            # and 2a). States 2b, 3 and 4 leave it open, ambiguous or unmeasured, which
            # is Review by the confidence-is-evidence-strength rule. Savings is 0 either
            # way, so this moves no money on any path.
            $rec.Savings = 0; $rec.Confidence = $(if ($roomSignInOpen) { 'Review' } else { 'High' }); $rec.Tier = 2
            return $rec
        }

        # SIG-10 (signal sweep 2026-08-28): a room mailbox can be on litigation hold or carry
        # an auto-expanding archive, and BOTH require a qualifying Exchange license to be
        # retained on the account (020-SharedMailbox's identical non-human-mailbox branch at
        # 020:63; 130:106 states the same Plan-2 hold fact) -- yet every removal-advice branch
        # below was silent about them. POSITIVES-ONLY by construction: IsLitigationHold and
        # AutoExpandingArchive are set exclusively from real EXO sweep data (a -SkipEXO run
        # leaves them false, and IsRoomOrEquipment itself derives from the same sweep's
        # LkpMailboxType, so a firing 160 implies the sweep ran), which means a true here is
        # measured evidence and a false is today's behavior byte-identical. NO deletion-clock
        # claim on purpose: Get-HoldDisclosure's canonical CAUTION states the 30-day
        # grace-then-deletion path, which is a USER-mailbox rule -- an unlicensed RESOURCE
        # mailbox persists, so the truthful risk here is the hold/archive losing its
        # entitlement, not the mailbox being deleted. Escalation ruling 2 (owner,
        # 2026-08-29) SUPERSEDES Batch 2's same-figure rule for exactly one SKU class: a
        # hold- or auto-expanding-archive-justified Exchange Online Plan 2 is EXCLUDED
        # from the non-room cost sum and the named candidate list (the 020:63 retain
        # shape) -- see $roomHoldOrArchive below. The CAUTION/NOTE here still renders
        # wherever the card fires; every other non-room SKU keeps its full figure.
        $roomRetentionNote = ""
        # The words every hold sentence of this card uses ($null without a marker; Get-LoaHoldWording). A marker that
        # establishes nothing is never called a hold that is on or active; what is kept and booked is the same.
        $roomHold160 = Get-LoaHoldWording -Ctx $ctx
        $roomMarkerOnly160 = [bool]($roomHold160 -and -not $roomHold160.Confirmed)
        $roomHoldAdvice160 = if ($roomMarkerOnly160) {
            " A license removal is not being recommended while that marker is unresolved -- confirm which holds apply before considering any change."
        } else {
            " A license removal is not being recommended while the hold is active -- confirm the hold still applies before considering any change."
        }
        if ($ctx.IsLitigationHold) {
            $roomRetentionNote += if ($roomHold160.Confirmed) {
                " CAUTION: this mailbox $($roomHold160.Predicate), which requires a qualifying Exchange license to stay on the account -- verify which held license entitles the hold and retain that one before removing any license."
            } else {
                " CAUTION: this mailbox $($roomHold160.Predicate) -- confirm which holds apply, and which held license they need, before removing any license."
            }
        }
        if ($ctx.AutoExpandingArchive) {
            $roomRetentionNote += " NOTE: an auto-expanding archive is active on this mailbox, which likewise requires a qualifying Exchange license -- verify which held license provides it before removing any license."
        }

        # Check for mixed room + non-room SKUs
        $roomSkuPatterns = @("MEETING_ROOM","MTR_PREM","MCOCAP","Microsoft_Teams_Rooms")
        # Calling-plan / Teams Phone add-ons are explicitly permitted alongside Teams Rooms
        # Basic/Pro for PSTN calling (learn.microsoft.com/microsoftteams/rooms/rooms-licensing)
        # -- treat them as room-permitted, not as a removable non-room SKU.
        $callingPlanSkus = if ($tenant -and $tenant.SkuData -and $tenant.SkuData.CallingPlanSkus) { $tenant.SkuData.CallingPlanSkus } else { $null }
        $teamsPhoneSkus  = if ($tenant -and $tenant.SkuData -and $tenant.SkuData.TeamsPhoneSkus)  { $tenant.SkuData.TeamsPhoneSkus }  else { $null }
        $isRoomPermittedSku = {
            param($sku)
            if (@($roomSkuPatterns | Where-Object { $sku -match $_ }).Count -gt 0) { return $true }
            if ($callingPlanSkus -and $callingPlanSkus.Contains($sku)) { return $true }
            if ($teamsPhoneSkus -and $teamsPhoneSkus.Contains($sku)) { return $true }
            return $false
        }
        $userRoomSkus    = @($ctx.SkuList | Where-Object { & $isRoomPermittedSku $_ })
        # No price filter on detection: a non-room SKU missing from the pricing CSV is still
        # a licensing concern on a resource account. Price only gates the savings figure.
        # Exchange Online Plan 2 is legitimately required once the mailbox exceeds the 50 GB
        # Plan 1 ceiling (learn.microsoft.com Exchange Online limits, resource-mailbox footnote)
        # -- unknown size is treated the same as over-limit (mirrors 020-SharedMailbox.ps1's
        # unknown-size branch) so a missing usage row never causes a false "remove Plan 2" rec.
        $exoPlan2Skus  = @("EXCHANGEENTERPRISE","EXCHANGE_S_ENTERPRISE")
        $mbSizeMB      = $ctx.MailboxSizeMB
        $mailboxOver50GbOrUnknown = ($null -eq $mbSizeMB) -or ($mbSizeMB -ge 51200)
        # Escalation ruling 2 (owner, 2026-08-29, supersedes the Batch-2 same-figure rule
        # recorded in the SIG-10 block above): a litigation hold or auto-expanding archive
        # requires a qualifying Exchange license to STAY on the account (020:63's retain
        # shape; 130:106 states the same Plan-2 hold fact), so a held Plan 2 on a
        # hold/archive-bound room is not reclaimable and counting it books euros the
        # customer cannot take. Folding the exclusion into this justified-SKU predicate
        # means the design note below does the rest: $userNonRoomSkus feeds the sum, the
        # named list AND the FlaggedSkus stamp, so the retained Plan 2 leaves all three,
        # and a room whose ONLY non-room SKU was the held Plan 2 emits nothing at all.
        # POSITIVES-ONLY: IsLitigationHold / AutoExpandingArchive are set exclusively from
        # real EXO sweep data (the SIG-10 block above), so false/absent keeps every branch
        # byte-identical to the Batch-2 state.
        $roomHoldOrArchive = [bool]$ctx.IsLitigationHold -or [bool]$ctx.AutoExpandingArchive
        $isRoomOrSizeJustifiedSku = {
            param($sku)
            if (& $isRoomPermittedSku $sku) { return $true }
            if ($mailboxOver50GbOrUnknown -and $exoPlan2Skus -contains $sku) { return $true }
            if ($roomHoldOrArchive -and $exoPlan2Skus -contains $sku) { return $true }
            return $false
        }
        # Ruling 2 disclosure: when the card still fires (other non-room SKUs remain), the
        # reduced sum and shortened candidate list must be EXPLAINED -- otherwise they sit
        # beside a CAUTION that asks the reader to identify the entitling license the audit
        # just identified. Rendered on every firing branch alongside $roomRetentionNote;
        # empty whenever nothing was excluded, which keeps the negative shape byte-stable.
        $roomHeldPlan2 = @($ctx.SkuList | Where-Object { $exoPlan2Skus -contains $_ })
        $roomPlan2ExclusionNote = ""
        if ($roomHoldOrArchive -and $roomHeldPlan2.Count -gt 0) {
            $roomPlan2Names = ($roomHeldPlan2 | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
            $roomPlan2Cause = if ($ctx.IsLitigationHold -and $ctx.AutoExpandingArchive) { "$($roomHold160.Noun) and auto-expanding archive" } elseif ($ctx.IsLitigationHold) { "$($roomHold160.Noun)" } else { "auto-expanding archive" }
            $roomPlan2ExclusionNote = if (-not $roomMarkerOnly160) {
                " The held $roomPlan2Names is not counted as a removal candidate here -- the $roomPlan2Cause on this mailbox requires a qualifying Exchange license, which that plan supplies, so it must be retained."
            } elseif ($ctx.AutoExpandingArchive) {
                " The held $roomPlan2Names is not counted as a removal candidate here. The auto-expanding archive on this mailbox requires a qualifying Exchange license, which that plan supplies, so it must be retained. The mailbox also $($roomHold160.Predicate)."
            } else {
                " The held $roomPlan2Names is not counted as a removal candidate here. The mailbox $($roomHold160.Predicate), so that plan is retained until the holds that apply are confirmed."
            }
        }
        # 026-NonHumanAddon (Priority 26, runs first) already claims interactive add-ons
        # (Copilot/Visio/Power BI/Project) on resource accounts and carries Metadata.FlaggedSkus.
        # Those SKUs are non-room, so without this exclusion 160's cost sum below would book the
        # same add-on euros a second time on a room that has NO premium suite (025 absent, so its
        # NON_HUMAN_PREMIUM defer above does not suppress 160). Only remove the flagged add-on
        # from the sum -- 160 must still flag any other non-room SKU on the account.
        #
        # BF-098: 070-DuplicateDetection joins that list. 070 has no room/shared gate at all --
        # its only account-shape guard is Test-DisabledForRemoval, which is false for rooms
        # because 010:21 early-returns on IsRoomOrEquipment before emitting anything -- so it
        # DOES fire on resource accounts, stamps Metadata.FlaggedSkus (070:193) and books the
        # flagged SKU's full cost. Without this term the same euros were booked twice, both
        # Tier 2, summed at OutputWriter.psm1:89 (measured: +100 pct of that SKU).
        #
        # PRESENCE-BASED ON PURPOSE, not savings-aware -- class (c) by the opposite argument to
        # the always-zero tags elsewhere in this batch: BOTH 070 branches always book money by
        # construction (070:70 filters price <= 0, so dupAnnualWaste > 0 is guaranteed), which
        # makes a `Savings -gt 0` filter here a guard that can never change the outcome.
        #
        # Design note (unchanged, established convention): $userNonRoomSkus feeds both the sum
        # AND $nonRoomFriendly, so an excluded SKU also leaves the named list, and a room whose
        # only non-room SKU is already claimed emits nothing at all -- pinned for the 026 case
        # by Scenarios.Tests.ps1's 'does not double-claim an add-on already claimed by 026'.
        #
        # HIGH-1 (Lane D fix round, EX-18): INACTIVE_ADDON joins the list. 025 used to claim
        # every priced SKU on a premium-suite room at Priority 25, which suppressed 095
        # downstream; with 025 withdrawn, 160's own claim moved from BEFORE that consumer to
        # AFTER it (95 < 160), so 095's stamp has to be honoured here instead. It stamps
        # Metadata.FlaggedSkus on EVERY INACTIVE_ADDON card it emits, its Savings-0 cards
        # included (the activations-unavailable and unmeasured-PSTN hedges and, since the
        # per-window grace rule, its deferred cards), and Test-SkuClaimedByPrior reads
        # presence, not savings, so 160 stands down beside each of them. Its room guard is one
        # loop only (095:132; 095:100-104 and 095:200-204 reach rooms), so without the term the
        # same add-on's euros are booked twice, both Tier 2, summed at OutputWriter.psm1:89.
        # DELIBERATELY ABSENT, each verified rather than assumed:
        #   VISIO_SEEDED (220) and PBI_PRO_WASTE (240) contain no Metadata assignment at
        #   all, so a term for either could never match -- an unfalsifiable guard.
        #   PBI_REVIEW (175:77) stamps ONLY on a Savings=0 arm, and Test-SkuClaimedByPrior
        #   is not savings-aware, so admitting it would let a claim with no money behind it
        #   delete this scenario's real finding (085:266-272's rule, read from the
        #   consumer side).
        #   PBI_OVERLAP -- the same DIRECTION argument that admits INACTIVE_ADDON REFUTES
        #   this one, and the first draft of this list carried it anyway (deepseek
        #   cross-vendor review, 2026-08-30). ScenarioEngine.psm1:110 sorts ascending, so
        #   160 runs BEFORE 175 and its only emitter (175:83 / 175:113) has not run yet:
        #   the term could never match, which is the permanent no-op this repo drops rather
        #   than ships. Removing it moves nothing -- the suite passes identically with and
        #   without it. The room population is protected by 026-NonHumanAddon instead,
        #   which claims POWER_BI_PRO / PBI_PREMIUM_PER_USER (026:93) at Priority 26 on
        #   exactly this population (026:16 lets rooms through), so 160 excludes the SKU
        #   via NON_HUMAN_ADDON above and 175 defers to that same stamp at 175:34.
        $roomClaimTags = @('NON_HUMAN_ADDON', 'DUPLICATE', 'DUPLICATE_REVIEW', 'INACTIVE_ADDON')
        $userNonRoomSkus = @($ctx.SkuList | Where-Object {
            (-not (& $isRoomOrSizeJustifiedSku $_)) -and
            (-not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags $roomClaimTags -Sku $_))
        })

        # ------------------------------------------------------------------------
        # HIGH-2 / HIGH-3 (Lane D fix round) -- the reclaim must be ENTITLEMENT-aware,
        # not partnumber-aware.
        #
        # $exoPlan2Skus above tests the PARTNUMBER, so a suite that bundles Exchange
        # Online Plan 2 as a SERVICE PLAN (SPE_E3/SPE_E5/ENTERPRISEPACK all carry
        # EXCHANGEENTERPRISE in suiteIncludes) never matched it. Neither the >50 GB /
        # unknown-size guard nor the hold/archive exclusion removed such a suite from the
        # sum, so a room on litigation hold could be told to remove the only license
        # supplying the entitlement the card's own CAUTION asks the reader to keep, and an
        # oversize (or size-unmeasured) room booked its whole suite at High -- bypassing
        # this file's own stated conservatism a few lines up.
        #
        # The question is a SURVIVOR question, not a flat branch gate: after the removal
        # candidates are gone, does anything still on the account supply the right? A kept
        # standalone Exchange Online Plan 2 does, so beside one the suite genuinely IS
        # reclaimable and the card must keep booking it. A Teams Rooms licence does NOT:
        # Teams Rooms Pro, Premium and Standard carry no Exchange plan (Microsoft Learn's
        # service plan reference and its Teams Rooms licensing pages, checked 2026-10-03),
        # so their catalogue rows carry no EXCHANGE* token and a Teams Rooms room that
        # needs one of these rights keeps the licence supplying it. Only where nothing
        # survives is a candidate pulled back out of the sum.
        #
        # Rights are kept separate because they are entitled differently: the >50 GB
        # primary-mailbox ceiling is raised by Plan 2 alone, while a litigation hold or an
        # auto-expanding archive is entitled by Plan 2 OR by Exchange Online Archiving
        # (EXCHANGE_ARCHIVE) -- 020:63 / 130:106's "qualifying Exchange license". Using one
        # merged token set would let an archive-only license read as covering the size
        # ceiling and over-book.
        #
        # Test-ComplianceTokenSurvives is used as the per-SKU supply oracle: a one-element
        # list with nothing dropped ($RemovedSku '' matches no partnumber) answers exactly
        # "does this SKU supply this token", including the partnumber path, the
        # held-spelling-first / canonical-fallback bundle read (PR #153 rule (d)) and the
        # disabled-service-plan filter. Re-inlining that read would be the drift class
        # BF-008 was about. It fails CLOSED to $false, which is the cautious direction on
        # the KEPT side (no survivor -> retain -> book less).
        #
        # 2026-10-03 (owner rulings): the oracle is Get-SkuTokenSupply, which asks that same
        # question through Test-ComplianceTokenSurvives for every licence but the archive
        # add-ons (Test-SkuIsArchiveAddOn: the Exchange Online Archiving add-on and the frontline
        # compliance add-ons). An add-on adds the archive -- and with it litigation hold and
        # auto-expanding archiving -- to an Exchange Online Plan 1 or Kiosk plan, so it supplies
        # the hold right only BESIDE one of those: the old read never counted the add-on (no
        # catalogue row), and a room on Plan 1 or Kiosk plus the add-on had the add-on, and the
        # Plan 1 beside it, booked for removal while they licensed its archive; it counted a
        # frontline compliance add-on (its row carries the archive token) on its own, with no
        # mailbox plan to add the archive to. The oracle takes the licences that may be that base
        # (-With) and returns the base(s) it found.
        $roomSkuDataArg = if ($tenant -and $tenant.SkuData) { $tenant.SkuData } else { $null }
        $roomDisabledPlans = if ($tenant -and $tenant.ContainsKey('UserDisabledPlansMap') -and $tenant.UserDisabledPlansMap -and
                                 $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) { $tenant.UserDisabledPlansMap[$ctx.UPN] } else { $null }
        # Per licence (2026-10-03): with SkuInventory's UserLicenseOffTokensMap each licence is
        # read with its OWN switched-off plans, as 070-DuplicateDetection reads them. The flat set
        # puts an Exchange token in whenever its plan is off on ANY licence, so a live standalone
        # Plan 1 beside an E1 with its Exchange plan off read as switched off too, and a card naming
        # the switched-off base would name the wrong licence. Without the map (a caller that builds
        # none) every licence is read with the flat set, as before.
        $roomOffByLicense = $null
        if ($tenant -and $tenant.ContainsKey('UserLicenseOffTokensMap') -and $null -ne $tenant.UserLicenseOffTokensMap -and
            $tenant.UserLicenseOffTokensMap.ContainsKey($ctx.UPN)) { $roomOffByLicense = $tenant.UserLicenseOffTokensMap[$ctx.UPN] }
        # -PlansOn asks the same question with every plan switched back on (no disabled set),
        # the base included.
        $roomSupplyOf = {
            param($sku, [string[]]$tokens, [string[]]$With, [switch]$PlansOn)
            $roomNoSupply = @{ Supplies = $false; BaseSkus = [string[]]@() }
            if ([string]::IsNullOrWhiteSpace([string]$sku)) { return $roomNoSupply }
            $roomOracleDisabled  = if ($PlansOn) { $null } else { $roomDisabledPlans }
            $roomOracleByLicense = if ($PlansOn) { $null } else { $roomOffByLicense }
            foreach ($tok in $tokens) {
                $roomSupply = Get-SkuTokenSupply -Sku $sku -Token $tok -WithSkus $With -SkuData $roomSkuDataArg -DisabledPlans $roomOracleDisabled -DisabledPlansByLicense $roomOracleByLicense
                if ($roomSupply.Supplies) { return $roomSupply }
            }
            return $roomNoSupply
        }
        $roomPlan2Tokens = @('EXCHANGEENTERPRISE', 'EXCHANGE_S_ENTERPRISE')
        $roomHoldTokens  = @('EXCHANGEENTERPRISE', 'EXCHANGE_S_ENTERPRISE', 'EXCHANGE_ARCHIVE')
        # Rights are ordered size-then-hold so the retained-cause wording below can prefer
        # the hold phrasing, which the CAUTION already names.
        $roomRequiredRights = @()
        if ($mailboxOver50GbOrUnknown) { $roomRequiredRights += , @{ Tokens = $roomPlan2Tokens; Cause = 'size' } }
        if ($roomHoldOrArchive)        { $roomRequiredRights += , @{ Tokens = $roomHoldTokens;  Cause = 'hold' } }

        # The pool that provably STAYS on the account after this card's advice: everything
        # held that is neither a removal candidate here nor already claimed for removal by
        # a prior scenario. A licence another card books for removal cannot be a survivor
        # (the PR #188 rule), which is why the claim filter is applied on both sides.
        $roomKeptSkus = [System.Collections.Generic.List[string]]::new()
        foreach ($heldSku in @($ctx.SkuList)) {
            if ([string]::IsNullOrWhiteSpace([string]$heldSku)) { continue }
            if ($userNonRoomSkus -contains $heldSku) { continue }
            if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags $roomClaimTags -Sku $heldSku) { continue }
            [void]$roomKeptSkus.Add($heldSku)
        }
        $roomRetainedSkus = [System.Collections.Generic.List[string]]::new()
        $roomRetainCauses = [System.Collections.Generic.List[string]]::new()
        # 2026-10-01: a license that carries Exchange Online Archiving but has it SWITCHED OFF
        # supplies the hold right only once it is switched back on -- the oracle above rightly
        # reads it as no supplier today, yet it is held and paid for, and removing it would take
        # away the one license that can license the hold. When nothing live supplies the hold,
        # such a license is kept back as a supplier would be, and the card says why. "As a
        # supplier would be" is the oracle's own answer with its plans back on -- so an archive
        # add-on, which supplies the hold beside a Plan 1 or Kiosk base (2026-10-03), is kept back
        # switched off exactly where it is kept back switched on, and nowhere else. The same holds
        # for the BASE (owner ruling 2026-10-03): an add-on whose Plan 1 or Kiosk plan is switched
        # off is kept back with that base, and the card says to switch the base's plan back on.
        # Switched off per licence too (Test-LicenseArchivePlanOff, the 205 idiom): the flat set
        # carries the archive token only while no held licence provides the archive live, so a
        # licence whose own archive is off beside a live copy -- one a prior card claims -- is found
        # only there.
        $roomArchiveOff = [System.Collections.Generic.List[string]]::new()
        foreach ($roomOffSku in @(Get-SwitchedOffArchiveLicenses -Ctx $ctx -Tenant $tenant -SkuData $roomSkuDataArg)) {
            if (-not $roomArchiveOff.Contains($roomOffSku)) { [void]$roomArchiveOff.Add($roomOffSku) }
        }
        foreach ($heldSku in @($ctx.SkuList)) {
            if ([string]::IsNullOrWhiteSpace([string]$heldSku) -or $roomArchiveOff.Contains($heldSku)) { continue }
            if (Test-LicenseArchivePlanOff -Ctx $ctx -Tenant $tenant -Sku $heldSku) { [void]$roomArchiveOff.Add($heldSku) }
        }
        $roomRetainedSwitchedOff = $false
        # Which candidates to keep back for one right. First those that supply it ON THEIR OWN --
        # the rule before 2026-10-03, asked with no partner. Only when none does, an archive
        # add-on that supplies it beside a base is kept WITH that base: a base already staying on
        # the account is used when there is one; otherwise every base among the candidates is kept
        # too -- the add-on licenses nothing without one, so keeping it while booking its Plan 1
        # for removal would contradict itself. -SwitchedOff asks with every plan back on (the rule
        # above): a licence supplying on its own is kept only when its archive is switched off,
        # and an add-on is paired from every candidate, base read the same way.
        $roomPickRetain = {
            param([string[]]$tokens, [switch]$SwitchedOff)
            $roomPool = if ($SwitchedOff) { @($userNonRoomSkus | Where-Object { $roomArchiveOff -contains $_ }) } else { @($userNonRoomSkus) }
            $roomAlone = @($roomPool | Where-Object { (& $roomSupplyOf $_ $tokens @() -PlansOn:$SwitchedOff).Supplies })
            if ($roomAlone.Count -gt 0) { return @{ Retain = [string[]]$roomAlone; PairAddons = [string[]]@(); PairBases = [string[]]@() } }
            $roomRetainList = [System.Collections.Generic.List[string]]::new()
            $roomAddonList  = [System.Collections.Generic.List[string]]::new()
            $roomBaseList   = [System.Collections.Generic.List[string]]::new()
            foreach ($rc in @($userNonRoomSkus)) {
                $roomPair = & $roomSupplyOf $rc $tokens (@($roomKeptSkus) + @($userNonRoomSkus)) -PlansOn:$SwitchedOff
                # Only a licence that supplies BESIDE a base is paired here; one that supplies on
                # its own with every plan on but is not switched off is not this route's to keep.
                if (-not $roomPair.Supplies -or @($roomPair.BaseSkus).Count -eq 0) { continue }
                $roomKeptBases = @($roomPair.BaseSkus | Where-Object { $roomKeptSkus -contains $_ })
                $roomUseBases = if ($roomKeptBases.Count -gt 0) { $roomKeptBases } else { @($roomPair.BaseSkus) }
                if (-not $roomRetainList.Contains($rc)) { [void]$roomRetainList.Add($rc) }
                if (-not $roomAddonList.Contains($rc)) { [void]$roomAddonList.Add($rc) }
                foreach ($rb in $roomUseBases) {
                    if (-not $roomBaseList.Contains($rb)) { [void]$roomBaseList.Add($rb) }
                    if (($userNonRoomSkus -contains $rb) -and -not $roomRetainList.Contains($rb)) { [void]$roomRetainList.Add($rb) }
                }
            }
            # In held order, so the card names a base before the add-on that sits on it.
            $roomRetainOrdered = @($userNonRoomSkus | Where-Object { $roomRetainList.Contains($_) })
            return @{ Retain = [string[]]$roomRetainOrdered; PairAddons = [string[]]$roomAddonList.ToArray(); PairBases = [string[]]$roomBaseList.ToArray() }
        }
        # The add-on(s) kept beside a base, those bases, and the bases kept with their Exchange
        # plan switched off, for the disclosure below.
        $roomPairAddons = [System.Collections.Generic.List[string]]::new()
        $roomPairBases  = [System.Collections.Generic.List[string]]::new()
        $roomBaseOff    = [System.Collections.Generic.List[string]]::new()
        foreach ($right in $roomRequiredRights) {
            if ($userNonRoomSkus.Count -eq 0) { break }
            # Newly retained SKUs join the kept pool before the next right is tested, so a
            # suite already held back for the size ceiling is not held back twice. The kept side is
            # asked with no partner: an add-on is never on it before this loop (it is a removal
            # candidate or a prior card's claim), and this loop keeps one back only for the
            # hold, the last right asked.
            if (@($roomKeptSkus | Where-Object { (& $roomSupplyOf $_ $right.Tokens @()).Supplies }).Count -gt 0) { continue }
            $roomPick = & $roomPickRetain $right.Tokens
            if ($roomPick.Retain.Count -eq 0 -and $right.Cause -eq 'hold') {
                $roomPick = & $roomPickRetain $right.Tokens -SwitchedOff
                if ($roomPick.Retain.Count -gt 0) {
                    $roomRetainedSwitchedOff = $true
                    # A base the add-on was paired with only once every plan is back on has its own
                    # Exchange plan switched off -- the one the card says to switch back on.
                    foreach ($rb in @($roomPick.PairBases)) {
                        if (-not (Test-SkuCarriesArchiveAddOnBase -Sku $rb -SkuData $roomSkuDataArg -DisabledPlans $roomDisabledPlans -DisabledPlansByLicense $roomOffByLicense) -and
                            -not $roomBaseOff.Contains($rb)) { [void]$roomBaseOff.Add($rb) }
                    }
                }
            }
            $roomNeedRetain = @($roomPick.Retain)
            if ($roomNeedRetain.Count -eq 0) { continue }
            foreach ($ra in @($roomPick.PairAddons)) { if (-not $roomPairAddons.Contains($ra)) { [void]$roomPairAddons.Add($ra) } }
            foreach ($rb in @($roomPick.PairBases)) { if (-not $roomPairBases.Contains($rb)) { [void]$roomPairBases.Add($rb) } }
            foreach ($rs in $roomNeedRetain) {
                if (-not $roomRetainedSkus.Contains($rs)) { [void]$roomRetainedSkus.Add($rs) }
                if (-not $roomKeptSkus.Contains($rs)) { [void]$roomKeptSkus.Add($rs) }
            }
            [void]$roomRetainCauses.Add([string]$right.Cause)
            $userNonRoomSkus = @($userNonRoomSkus | Where-Object { $roomNeedRetain -notcontains $_ })
        }

        # Disclosure for the newly retained licence(s). Two sentences rather than one: the
        # combined form runs past the body budget, and each half is its own rendered bullet.
        # Renders on every firing branch; empty whenever nothing was retained, which keeps
        # every pre-fix shape byte-stable.
        $roomRetainedNote = ""
        if ($roomRetainedSkus.Count -gt 0) {
            $roomRetainedFriendly = (@($roomRetainedSkus) | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
            if ($roomRetainCauses.Contains('hold')) {
                # What a kept licence supplies, with its article: it ends every "licenses ..." sentence below.
                if ($roomMarkerOnly160) {
                    $roomRetainedCauseText = if ($ctx.AutoExpandingArchive) { "the auto-expanding archive and any hold that applies" } else { "any hold that applies" }
                    $roomRetainedReason = if ($ctx.AutoExpandingArchive) {
                        "The auto-expanding archive on this mailbox requires a qualifying Exchange Online license, and nothing else on this account supplies one. The mailbox also $($roomHold160.Predicate)."
                    } else {
                        "This mailbox $($roomHold160.Predicate), and nothing else on this account supplies the Exchange Online license a hold would need."
                    }
                } else {
                    $roomRetainedCauseText = if ($ctx.IsLitigationHold -and $ctx.AutoExpandingArchive) { "the $($roomHold160.Noun) and auto-expanding archive" } elseif ($ctx.IsLitigationHold) { "the $($roomHold160.Noun)" } else { "the auto-expanding archive" }
                    $roomRetainedReason = "$($roomRetainedCauseText.Substring(0, 1).ToUpperInvariant() + $roomRetainedCauseText.Substring(1)) on this mailbox requires a qualifying Exchange Online license, and nothing else on this account supplies one."
                }
                $roomRetainedNote = " The held $roomRetainedFriendly is not counted as a removal candidate here. $roomRetainedReason"
                # 2026-10-03: an add-on kept for the hold is kept beside its base, and the card
                # names that base, so a reader does not take the add-on for a licence on its own.
                if ($roomPairAddons.Count -gt 0 -and $roomPairBases.Count -gt 0) {
                    $roomPairAddonFriendly = (@($roomPairAddons) | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
                    $roomPairBaseFriendly  = (@($roomPairBases) | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
                    $roomRetainedNote += " $roomPairAddonFriendly licenses $roomRetainedCauseText only together with an Exchange Online plan, which the held $roomPairBaseFriendly carries."
                }
                if ($roomRetainedSwitchedOff) {
                    $roomOffRetained = @($roomRetainedSkus | Where-Object { $roomArchiveOff -contains $_ })
                    # 2026-10-04 (after #335): the per-licence map also lists the archive as off on a
                    # licence that carries it only through its Exchange Online (Plan 2) plan -- Office
                    # 365 E3, Microsoft 365 E3/E5 -- when THAT plan is off. Such a licence has no archive
                    # plan of its own to switch on, so it is named by its Plan 2, as 010 names it
                    # (Get-LicensesWithPlanSwitchedOff / Get-SwitchedOffPlanClause); the archive wording
                    # stays for the licences whose own archive plan is off.
                    $roomOffMailbox = @()
                    if ($roomOffRetained.Count -gt 0) {
                        $roomOffP2 = @(Get-LicensesWithPlanSwitchedOff -Ctx $ctx -Tenant $tenant -Token 'EXCHANGEENTERPRISE' -SkuData $roomSkuDataArg)
                        $roomOffMailbox = @($roomOffRetained | Where-Object { $roomOffP2 -contains $_ })
                        $roomOffRetained = @($roomOffRetained | Where-Object { $roomOffMailbox -notcontains $_ })
                    }
                    if ($roomOffRetained.Count -gt 0) {
                        $roomOffPronoun = if ($roomOffRetained.Count -eq 1) { 'it' } else { 'them' }
                        $roomRetainedNote += " $(Get-SwitchedOffArchiveClause -Skus $roomOffRetained), and switching $roomOffPronoun back on is what licenses $roomRetainedCauseText."
                    }
                    if ($roomOffMailbox.Count -gt 0) {
                        $roomOffMbxPronoun = if ($roomOffMailbox.Count -eq 1) { 'it' } else { 'them' }
                        $roomOffMbxTail = if ($roomOffRetained.Count -gt 0) { ", and $roomOffMbxPronoun must be switched back on as well." } else { ", and switching $roomOffMbxPronoun back on is what licenses $roomRetainedCauseText." }
                        $roomRetainedNote += " $(Get-SwitchedOffPlanClause -Skus $roomOffMailbox -Token 'EXCHANGEENTERPRISE')$roomOffMbxTail"
                        # A base clause below continues the same list.
                        $roomOffRetained = @($roomOffRetained) + @($roomOffMailbox)
                    }
                    # 2026-10-03: the base's own Exchange plan switched off, named the same way.
                    if ($roomBaseOff.Count -gt 0) {
                        $roomBaseOffNames = @(@($roomBaseOff) | ForEach-Object { Resolve-SkuFriendlyName $_ })
                        $roomBaseOffClause = if ($roomBaseOffNames.Count -eq 1) {
                            "The held $($roomBaseOffNames[0]) has its Exchange Online plan switched off for this account"
                        } else {
                            "The held $(($roomBaseOffNames[0..($roomBaseOffNames.Count - 2)] -join ', ') + ' and ' + $roomBaseOffNames[-1]) have their Exchange Online plans switched off for this account"
                        }
                        $roomBaseOffPronoun = if ($roomBaseOffNames.Count -eq 1) { 'it' } else { 'them' }
                        $roomBaseOffTail = if ($roomOffRetained.Count -gt 0) { ", and $roomBaseOffPronoun must be switched back on as well." } else { ", and switching $roomBaseOffPronoun back on is what licenses $roomRetainedCauseText." }
                        $roomRetainedNote += " $roomBaseOffClause$roomBaseOffTail"
                    }
                }
            } elseif ($null -eq $mbSizeMB) {
                $roomRetainedNote = " The held $roomRetainedFriendly is not counted as a removal candidate here. This mailbox's size was not measured on this run, so Exchange Online Plan 2 may still be required and nothing else on this account supplies it."
            } else {
                $roomRetainedNote = " The held $roomRetainedFriendly is not counted as a removal candidate here. This mailbox is past the 50 GB a resource mailbox carries unlicensed, and nothing else on this account supplies Exchange Online Plan 2."
            }
        }

        # 2026-10-03: a frontline compliance add-on kept above for the hold or archive (F5
        # Compliance, F5 Security + Compliance, Security and Compliance for Firstline Workers --
        # Test-SkuIsArchiveAddOn, the archiving add-on aside) is licensed on top of Microsoft 365
        # F1 or F3: Microsoft's Product Terms give "Microsoft 365 F1/F3; Office 365 F3 and
        # Enterprise Mobility + Security E3 (K)" as the License Prerequisites of the Microsoft
        # Purview Suite FLW row (productoffering/MicrosoftPurview) and of the Microsoft Defender
        # Suite FLW and Defender + Purview Suite FLW rows (productoffering/MicrosoftDefender), both
        # read 2026-10-04. The combined "Microsoft Purview and Microsoft Defender offerings" entry
        # read on 2026-10-03 no longer resolves. Removing the base the add-on rides on while
        # keeping the add-on was advice the account cannot follow, and on the booking arms it
        # booked that base's euros. So a held F1 or F3 base that is a removal candidate stays with
        # the kept add-on. Held-OR-canonical, so the EEA no-Teams and COMM spellings count. Office
        # 365 F3 alone is not a base. KNOWN LIMIT: the Office 365 F3 + EMS E3 pair the terms also
        # accept is not read here, so such a room books both beside the kept add-on, as before.
        # Added to the retained list AFTER the note above is built: the note keeps naming what the
        # right needs, and the sentence below names the base. The archiving add-on is excluded
        # because it is not licensed on F1 or F3; the oracle above never keeps it today (it has no
        # catalogue row), so that exclusion only keeps the sentence true if it ever does.
        $roomKeptFrontlineAddOns = @($roomRetainedSkus | Where-Object {
            ($_ -ine 'EXCHANGEARCHIVE_ADDON') -and (Test-SkuIsArchiveAddOn -Sku $_ -SkuData $roomSkuDataArg)
        })
        if ($roomKeptFrontlineAddOns.Count -gt 0) {
            $roomFrontlineBases = @('SPE_F1', 'M365_F1')
            $roomIsFrontlineBase = {
                param($sku)
                ($sku -in $roomFrontlineBases) -or ((Resolve-SkuCanonicalBase -Sku $sku -SkuData $roomSkuDataArg) -in $roomFrontlineBases)
            }
            # One base is enough for the add-on. Where several are held (F1 beside F3), the dearest is
            # kept and the others stay removal candidates -- the smaller booked figure (review
            # guideline 1.4), first in SkuList order on a price tie. 2026-10-04 (with the add-on
            # paired to its Exchange base above): an F1 or F3 that already stays -- the F3 the
            # pairing keeps as the add-on's Kiosk base, or one never put forward -- satisfies the
            # terms, so no second one is kept and the card adds no sentence.
            $roomBaseAlreadyKept = @(@($roomRetainedSkus) + @($roomKeptSkus) | Where-Object { & $roomIsFrontlineBase $_ })
            $roomBaseCandidates = if ($roomBaseAlreadyKept.Count -gt 0) { @() } else { @($userNonRoomSkus | Where-Object { & $roomIsFrontlineBase $_ }) }
            $roomBaseRetained = @($roomBaseCandidates | Sort-Object -Stable -Descending { [decimal](Get-SkuMonthlyPrice $_) } | Select-Object -First 1)
            if ($roomBaseRetained.Count -gt 0) {
                $roomBaseFriendly = (@($roomBaseRetained) | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
                $roomAddOnFriendly = (@($roomKeptFrontlineAddOns) | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
                $roomRetainedNote += " The held $roomBaseFriendly is kept too, because the $roomAddOnFriendly is licensed as an add-on to Microsoft 365 F1 or F3."
                foreach ($rb in $roomBaseRetained) {
                    if (-not $roomRetainedSkus.Contains($rb)) { [void]$roomRetainedSkus.Add($rb) }
                }
                $userNonRoomSkus = @($userNonRoomSkus | Where-Object { $roomBaseRetained -notcontains $_ })
            }
        }

        # Lane D (EX-12, BUGS/expert-answers-2026-08-29.md, Learn-cited): when a human USL
        # -- an enterprise/business per-user suite -- sits among the non-room SKUs, the
        # finding is a licensing POLICY question, not just over-spend: "Enterprise per user
        # Microsoft 365 suite licenses aren't authorized for use on shared meeting devices"
        # (learn.microsoft.com Teams Rooms licensing). The note renders only when a suite
        # is actually held (naming the suites-prohibition on a card that names no suite
        # would be a non-sequitur); the ladder sentence carries the certified-hardware
        # qualifier ONCE (F11: Rooms Basic licenses certified systems only -- never promise
        # Basic on an uncertified PC), and the existing "Teams Rooms Basic/Pro" offers
        # elsewhere on the card deliberately do not repeat it.
        #
        # MEDIUM-1 (Lane D fix round): the Learn line this paraphrases is scoped to
        # ENTERPRISE suites ("Enterprise per user Microsoft 365 suite licenses aren't
        # authorized for use on shared meeting devices"), but the note rendered on Business
        # Premium and Business Standard rooms too -- attributing an Enterprise-scoped quote
        # to Microsoft about a Business SKU. The underlying rule does cover Business suites
        # (EX-12), so the compliance point stays for them; only the word the quote scopes is
        # dropped when no Enterprise-family suite is actually held.
        # MEDIUM-2: two ladder forms. The FULL one carries the certified-hardware qualifier
        # and the cap; the SHORT one is used only where $roomSignInNote's state-3 sentence
        # already carried both, so the card states them once rather than twice.
        # The scope set spans the removal candidates AND anything held back by the
        # entitlement rule above: a suite retained for a hold is still a per-user suite on a
        # shared meeting device, and the blocked card is where saying so matters most.
        $roomUslPolicyNote = ""
        $roomUslPolicyNoteMixed = ""
        if ($tenant -and $tenant.SkuData) {
            $roomUslScopeSkus = @($userNonRoomSkus) + @($roomRetainedSkus)
            $premiumSet160 = Get-PremiumSuiteSet -SkuData $tenant.SkuData -IncludeBusinessFamily
            $roomHeldSuites160 = @($roomUslScopeSkus | Where-Object { Test-IsPremiumSuite -Sku $_ -Set $premiumSet160 -SkuData $tenant.SkuData })
            if ($roomHeldSuites160.Count -gt 0) {
                # premiumSuites in M365SkuData.json is Enterprise-only BY DESIGN, which is
                # exactly the distinction the quote turns on.
                $premiumSetEnt160 = Get-PremiumSuiteSet -SkuData $tenant.SkuData
                $roomUslIsEnterprise = @($roomHeldSuites160 | Where-Object { Test-IsPremiumSuite -Sku $_ -Set $premiumSetEnt160 -SkuData $tenant.SkuData }).Count -gt 0
                $roomUslScopeWord = if ($roomUslIsEnterprise) { 'enterprise per-user' } else { 'per-user' }
                $roomUslPolicyLead = " Microsoft's Teams Rooms licensing terms state that $roomUslScopeWord Microsoft 365 suite licenses are not authorized for use on shared meeting devices."
                $roomLadderFull  = " The compliant ladder is Teams Rooms Basic on certified hardware (no cost, limited to 25 per tenant) or Teams Rooms Pro."
                $roomLadderShort = " The compliant ladder is Teams Rooms Basic or Teams Rooms Pro."
                # The mixed branch never renders $roomSignInNote, so its ladder is always
                # the full one; the fallback branches always render it, so they take the
                # short form exactly when state 3 already named a qualified Basic.
                $roomUslPolicyNoteMixed = "$roomUslPolicyLead$roomLadderFull"
                $roomUslPolicyNote = if ($roomBasicMentioned) { "$roomUslPolicyLead$roomLadderShort" } else { "$roomUslPolicyLead$roomLadderFull" }
            }
        }

        # A tenant-level subscription or a Dynamics 365 app licence the room holds is PRICED (Get-SkuMonthlyPrice) but is not in the
        # row's cost (Build-UserContext keeps both out of AnnualCost), so no sum below may add it and no stamp may claim it:
        # Test-SkuIsAssessable, the class rule of 2026-10-12. Before it a room holding a Dynamics licence booked that licence's price
        # (EUR 1,092.00 on a Sales Enterprise seat), and the row, capped at the assessable AnnualCost, turned it into the cost of a
        # suite the same card says to KEEP. The clause says the licence is held and is not in the figure.
        $roomUnassessedClause160 = Get-UnassessedLicenceClause -Ctx $ctx -PriorResults $priorResults

        # ------------------------------------------------------------------------
        # A provider a prior duplicate card relies on (2026-11-22, the follow-up to PR #419; owner ruling 2026-11-22: no selected action may rely solely on a provider
        # another selected action removes). 070-DuplicateDetection (Priority 70) puts a standalone licence forward as included in a suite and stamps only the standalone,
        # so the suite -- the PROVIDER -- stays in $userNonRoomSkus here, and on the two arms that BOOK (the mixed arm and the closed-negative arm below) this card books
        # its removal: one card says the standalone is redundant because the suite includes it, the next removes the suite. 070 runs first, cannot know what this card
        # books and does not undo a booked card, so it records what each claim rests on (Metadata.CoveredBy, claimed part number -> provider) and the two booking arms
        # decide here, per claimed licence, in this order:
        #   (a) a DIFFERENT licence stays on the account -- not a candidate here, not claimed by a prior card that books money -- and supplies the claimed licence's token
        #       through the room oracle ($roomSupplyOf: the device reading, the disabled-plan filter), e.g. a Teams Rooms Pro licence beside Microsoft 365 E3 and a standalone
        #       Entra ID P1. The claimed licence is read by its part number and its coverage aliases (a plan token has no catalogue row of its own); one that no retained
        #       licence supplies has no provider, so the test fails closed. Nothing is withheld; the card names the licence that keeps covering it (Metadata.CoveredByRetained).
        #   (b) else, the claimed licence is one this card would put forward on its own premise had 070 not claimed it: it passes the predicate that admits a licence to
        #       $userNonRoomSkus (not room-permitted, not a size-, hold- or archive-justified Plan 2). Its removal rests on this card's finding that a resource account needs
        #       none of these licenses, not on the provider staying: no figure moves and the card says so (Metadata.IndependentOfProvider).
        #   (c) else, the claimed licence is one the room is entitled to keep -- a room-permitted licence, or an Exchange Online Plan 2 the mailbox needs -- and only the provider
        #       was said to cover it. Removing the provider AND the standalone would leave the account without it, so the two removals are ALTERNATIVES and this card books the
        #       better one, once: keep the standalone, hand the provider back. The provider stays in this card's sum and stamp, and the card books that sum LESS what the
        #       duplicate-coverage card already puts forward for the standalone (its own annual list price, within what that card books -- the increment model 125-GuestReview
        #       uses for a prior claim), so the row is the better route and never the sum of two. The sentences say so; Metadata.AlternativeToClaim and NettedPriorClaim record
        #       it. The other route (keep the provider, remove the standalone: 070's figure alone) is the better one only where the provider costs no more than the licences
        #       it covers; no catalogue provider does (pinned in tests/RoomProviderSurvives.Tests.ps1), so no code is written for it. 070's booked claim is never undone here.
        # Every other arm books nothing, so no selected action removes the provider and 070's claim stands as it is: they never ask. The claims are read in the order of
        # 070's stamp (FlaggedSkus), never in a hashtable's key order, so the sentences read the same on every run.
        $roomSuppliersOf160 = {
            param([string]$Claimed, [string[]]$Pool)
            $supplierTokens160 = [System.Collections.Generic.List[string]]::new()
            [void]$supplierTokens160.Add($Claimed)
            $coverageAliases160 = if ($roomSkuDataArg -and $roomSkuDataArg.SkuCoverageAliases) { $roomSkuDataArg.SkuCoverageAliases } else { $null }
            if ($null -ne $coverageAliases160 -and $coverageAliases160.ContainsKey($Claimed)) {
                $aliasHop160 = [string]$coverageAliases160[$Claimed]
                [void]$supplierTokens160.Add($aliasHop160)
                if ($aliasHop160 -ne $Claimed -and $coverageAliases160.ContainsKey($aliasHop160)) { [void]$supplierTokens160.Add([string]$coverageAliases160[$aliasHop160]) }
            }
            $suppliers160 = [System.Collections.Generic.List[string]]::new()
            foreach ($poolSku160 in @($Pool)) {
                foreach ($supplierToken160 in $supplierTokens160) {
                    if ((& $roomSupplyOf $poolSku160 @($supplierToken160) $Pool).Supplies) {
                        if (-not $suppliers160.Contains($poolSku160)) { [void]$suppliers160.Add($poolSku160) }
                        break
                    }
                }
            }
            return , [string[]]$suppliers160.ToArray()
        }
        $roomResolveProviders160 = {
            param([string[]]$Candidates)
            $resolved160 = @{ Independent = [string[]]@(); Covered = @{}; Alternative = [string[]]@(); Netted = [decimal]0; Note = '' }
            # What this card would book is what its sum and its stamp count: a priced licence the audit assesses.
            $bookedHere160 = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($candidate160 in @($Candidates)) {
                if ((Test-SkuIsAssessable -Sku $candidate160) -and (Get-SkuMonthlyPrice $candidate160) -gt 0) { [void]$bookedHere160.Add([string]$candidate160) }
            }
            if ($bookedHere160.Count -eq 0) { return $resolved160 }
            # The claims: a prior duplicate card that books money, for each licence its stamp names whose provider this card is about to book. What the card books is the
            # budget the netting below stays within (one figure per card, in the order the cards are read).
            $claims160 = [System.Collections.Generic.List[hashtable]]::new()
            $cardLeft160 = [System.Collections.Generic.List[decimal]]::new()
            foreach ($dupTag160 in @('DUPLICATE', 'DUPLICATE_REVIEW')) {
                if (-not $priorResults.ContainsKey($dupTag160)) { continue }
                foreach ($dupRec160 in @($priorResults[$dupTag160])) {
                    if ($null -eq $dupRec160 -or -not ($dupRec160.Savings -gt 0)) { continue }
                    $dupMeta160 = $dupRec160.Metadata
                    if ($dupMeta160 -isnot [System.Collections.IDictionary] -or -not $dupMeta160.Contains('CoveredBy') -or -not $dupMeta160.Contains('FlaggedSkus')) { continue }
                    $dupCoveredBy160 = $dupMeta160['CoveredBy']
                    if ($dupCoveredBy160 -isnot [System.Collections.IDictionary]) { continue }
                    $cardIndex160 = $cardLeft160.Count
                    [void]$cardLeft160.Add([decimal]$dupRec160.Savings)
                    foreach ($claimed160 in @($dupMeta160['FlaggedSkus'])) {
                        if ([string]::IsNullOrWhiteSpace([string]$claimed160) -or -not $dupCoveredBy160.Contains([string]$claimed160)) { continue }
                        $provider160 = [string]$dupCoveredBy160[[string]$claimed160]
                        if ($bookedHere160.Contains($provider160)) { [void]$claims160.Add(@{ Claimed = [string]$claimed160; Provider = $provider160; Kind = ''; Suppliers = [string[]]@(); Card = $cardIndex160; Net = [decimal]0 }) }
                    }
                }
            }
            if ($claims160.Count -eq 0) { return $resolved160 }
            # The licences that stay: held, not a candidate here (named or not), not claimed by a prior card that books money. Assigned before it is filtered: the helper returns a leading-comma array.
            $claimedByPrior160 = Get-PriorClaimedSkus -PriorResults $priorResults
            $pool160 = [string[]]@($ctx.SkuList | Where-Object {
                -not [string]::IsNullOrWhiteSpace([string]$_) -and (@($Candidates) -notcontains $_) -and (@($claimedByPrior160) -notcontains $_)
            })
            # Kind (c) nets the standalone's own annual list price, within what the card that carries the claim books; a licence two cards name is netted once, by the first.
            [decimal]$netted160 = 0
            $alternative160 = [System.Collections.Generic.List[string]]::new()
            $nettedClaimed160 = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($claim160 in $claims160) {
                $claim160.Suppliers = & $roomSuppliersOf160 $claim160.Claimed $pool160
                $claim160.Kind = if (@($claim160.Suppliers).Count -gt 0) { 'a' } elseif (-not (& $isRoomOrSizeJustifiedSku $claim160.Claimed)) { 'b' } else { 'c' }
                if ($claim160.Kind -ne 'c' -or -not $nettedClaimed160.Add($claim160.Claimed)) { continue }
                $ownAnnual160 = [math]::Round([decimal](Get-SkuMonthlyPrice $claim160.Claimed) * 12, 2)
                $claim160.Net = [math]::Min($ownAnnual160, $cardLeft160[$claim160.Card])
                $cardLeft160[$claim160.Card] = $cardLeft160[$claim160.Card] - $claim160.Net
                $netted160 += $claim160.Net
                if ($claim160.Net -gt 0) { [void]$alternative160.Add($claim160.Claimed) }
            }
            # What the card says: per provider, in the order of the claims.
            $providers160 = [System.Collections.Generic.List[string]]::new()
            foreach ($claim160 in $claims160) { if ($providers160 -notcontains $claim160.Provider) { [void]$providers160.Add($claim160.Provider) } }
            $independent160 = [System.Collections.Generic.List[string]]::new()
            $covered160 = @{}
            $note160 = ''
            foreach ($provider160 in $providers160) {
                $own160 = @($claims160 | Where-Object { $_.Provider -eq $provider160 })
                $providerName160 = Resolve-SkuFriendlyName $provider160
                $keepOwn160 = @($own160 | Where-Object { $_.Net -gt 0 })
                if ($keepOwn160.Count -gt 0) {
                    $keepSkus160 = [string[]]@($keepOwn160 | ForEach-Object { $_.Claimed })
                    $itThemKeep160 = if ($keepSkus160.Count -eq 1) { 'it' } else { 'them' }
                    $note160 += " The duplicate-coverage assessment counts on $providerName160 to cover the standalone $(Format-LicenseNameList -Skus $keepSkus160), and a room is entitled to keep $itThemKeep160, so the two removals are alternatives."
                }
                $viaOther160 = @($own160 | Where-Object { $_.Kind -eq 'a' })
                if ($viaOther160.Count -gt 0) {
                    $viaOtherSkus160 = [string[]]@($viaOther160 | ForEach-Object { $_.Claimed })
                    $viaOtherSuppliers160 = [string[]]@($viaOther160 | ForEach-Object { $_.Suppliers } | Select-Object -Unique)
                    foreach ($coveredClaim160 in $viaOther160) { $covered160[$coveredClaim160.Claimed] = [string[]]@($coveredClaim160.Suppliers) }
                    $stays160 = if ($viaOtherSkus160.Count -eq 1) { 'stays' } else { 'stay' }
                    $remains160 = if ($viaOtherSuppliers160.Count -eq 1) { 'remains' } else { 'remain' }
                    $supplies160 = if ($viaOtherSuppliers160.Count -eq 1) { 'supplies' } else { 'supply' }
                    $itThem160 = if ($viaOtherSkus160.Count -eq 1) { 'it' } else { 'them' }
                    $note160 += " The standalone $(Format-LicenseNameList -Skus $viaOtherSkus160) $stays160 covered if $providerName160 is removed, because $(Format-LicenseNameList -Skus $viaOtherSuppliers160) $remains160 on this account and $supplies160 $itThem160."
                }
                $ownFinding160 = @($own160 | Where-Object { $_.Kind -eq 'b' })
                if ($ownFinding160.Count -gt 0) {
                    $ownFindingSkus160 = [string[]]@($ownFinding160 | ForEach-Object { $_.Claimed })
                    foreach ($ownClaim160 in $ownFinding160) { if ($independent160 -notcontains $ownClaim160.Claimed) { [void]$independent160.Add($ownClaim160.Claimed) } }
                    $isAre160 = if ($ownFindingSkus160.Count -eq 1) { 'is' } else { 'are' }
                    $itThemRemoving160 = if ($ownFindingSkus160.Count -eq 1) { 'it' } else { 'them' }
                    $note160 += " The standalone $(Format-LicenseNameList -Skus $ownFindingSkus160) $isAre160 also put forward by the duplicate-coverage assessment as included in $providerName160. Removing $itThemRemoving160 here rests on this assessment's finding that a resource account needs none of these licenses, not on that license staying."
                }
            }
            $resolved160.Independent = [string[]]$independent160.ToArray()
            $resolved160.Covered = $covered160
            $resolved160.Alternative = [string[]]$alternative160.ToArray()
            $resolved160.Netted = $netted160
            $resolved160.Note = $note160
            return $resolved160
        }
        # The second half of the alternatives sentences, beside the arm's own figures (the first half is in the resolver's Note): what the better route frees in total, how much of it the
        # duplicate-coverage card already puts forward, and what this card books of the rest -- 125-GuestReview's increment wording. Empty where no alternative was recorded.
        $roomIncrementNote160 = {
            param($Dep, [decimal]$Total, [decimal]$Booked, [string[]]$RouteSkus)
            if (@($Dep.Alternative).Count -eq 0) { return '' }
            $euro160 = [string][char]0x20AC
            return " Removing $(Format-LicenseNameList -Skus $RouteSkus) and keeping $(Format-LicenseNameList -Skus $Dep.Alternative) would free $euro160$($Total.ToString('N2', [cultureinfo]::InvariantCulture))/yr in total. Of that, $euro160$(([decimal]$Dep.Netted).ToString('N2', [cultureinfo]::InvariantCulture))/yr is already put forward by the duplicate-coverage assessment, so this assessment books the remaining $euro160$($Booked.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
        }
        # What a card that BOOKS records of that decision, beside its own figure: the claimed licences whose removal rests on this card's own finding, the licences that keep covering
        # a claimed licence and the claimed licences whose removal is the alternative to this card's, with what is netted for them. Only the keys with something to say. A card that books
        # nothing records nothing, as every other arm of this scenario that books nothing.
        $roomStampProviders160 = {
            param($Rec, $Dep)
            if (@($Dep.Independent).Count -gt 0) { $Rec.Metadata['IndependentOfProvider'] = [string[]]@($Dep.Independent) }
            if ($Dep.Covered.Count -gt 0) { $Rec.Metadata['CoveredByRetained'] = $Dep.Covered }
            if (@($Dep.Alternative).Count -gt 0) {
                $Rec.Metadata['AlternativeToClaim'] = [string[]]@($Dep.Alternative)
                $Rec.Metadata['NettedPriorClaim'] = [decimal]$Dep.Netted
            }
        }

        if ($userNonRoomSkus.Count -gt 0 -and $userRoomSkus.Count -gt 0) {
            $nonRoomFriendly = ($userNonRoomSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
            # Teams Phone, a calling plan and Teams Shared Devices may stay on a room, but they are no Teams Rooms license.
            $roomHeld160 = if (@($userRoomSkus | Where-Object { Test-SkuIsTeamsRoomsLicense -Sku $_ }).Count -gt 0) { 'a Teams Rooms license' } else { Format-LicenseNameList -Skus $userRoomSkus }
            # A standalone the duplicate-coverage card relies on a provider for is the alternative to the provider's removal (the block above): the card books its usual sum less that
            # amount, and a sum that does not exceed it books nothing (the gate below is "above zero", so the figure is never below zero).
            $roomDep160 = & $roomResolveProviders160 $userNonRoomSkus
            [decimal]$nonRoomCost = 0; foreach ($nrs in $userNonRoomSkus) { if (-not (Test-SkuIsAssessable -Sku $nrs)) { continue }; $nonRoomCost += Get-SkuMonthlyPrice $nrs }
            $nonRoomAnnual = [math]::Round($nonRoomCost * 12, 2)
            $nonRoomBookable = $nonRoomAnnual - [decimal]$roomDep160.Netted
            $rec = [Recommendation]::new()
            if ($nonRoomBookable -gt 0) {
                # BF-098: name every licence whose euros this figure consumes, so a later
                # scenario proposing its own action on one of them can defer SKU-precisely.
                # INSIDE the savings-bearing branch only -- 085:266-272's explicit convention:
                # never stamp on a Savings=0 branch, because a claim with no money behind it
                # would delete another scenario's real finding. The same rule holds PER SKU
                # (cubic, PR #168): on a mixed priced + unpriced stack the figure carries only
                # the priced members, so only those are claimed -- an unpriced SKU stamped here
                # would read as claimed to a later SKU-precise defer and lose its own review.
                $roomFigureSkus160 = [string[]]@($userNonRoomSkus | Where-Object { (Test-SkuIsAssessable -Sku $_) -and (Get-SkuMonthlyPrice $_) -gt 0 })
                $roomIncrement160 = & $roomIncrementNote160 $roomDep160 $nonRoomAnnual $nonRoomBookable $roomFigureSkus160
                # SIG-10: the retention callout sits BEFORE the money sentence
                # (money-sentence-LAST contract) and demotes to Review; ruling 2's
                # exclusion disclosure precedes it, so a reduced sum is explained before
                # the CAUTION asks its retention question and the euro badge still chips
                # on the (now truthful) trailing figure. Lane D (EX-12): the USL policy
                # note goes first among the notes, still before the money sentence.
                $rec.Text = "$($ctx.MailboxType) -- resource account has $roomHeld160 but also carries $nonRoomFriendly. The non-room license(s) may be candidates for removal.$roomUslPolicyNoteMixed$roomRetainedNote$roomPlan2ExclusionNote$($roomDep160.Note)$roomIncrement160$roomRetentionNote$roomUnassessedClause160 Potential annual savings: $([char]0x20AC)$($nonRoomBookable.ToString('N2', [cultureinfo]::InvariantCulture))"
                $rec.Savings = $nonRoomBookable; $rec.Confidence = $(if ($roomRetentionNote) { 'Review' } else { 'High' }); $rec.Tier = 2
                $rec.Metadata.FlaggedSkus = $roomFigureSkus160
                & $roomStampProviders160 $rec $roomDep160
            } else {
                # "No pricing data" is said only of licences the audit COULD price and the price list does not. A Dynamics licence the room
                # holds has a price and is not assessed: the clause says that, and the sentence stays byte-identical where none is held.
                # Beside the clause the sentence names a licence only when it is PAID AT AN UNKNOWN PRICE (Get-LoaUnpricedPaidSkus, the
                # reading 030, 040 and 125 use for the same question): an explicitly free licence (a 0.00 row) has its price on file, so
                # a room holding Rooms Pro, a free licence and a Dynamics one names nothing and leaves the clause to speak.
                $roomNoPriceNote160 = " (no pricing data available for these SKUs -- verify cost before acting)"
                if ($roomUnassessedClause160) {
                    $roomUnpricedHeld160 = @(Get-LoaUnpricedPaidSkus -SkuList $userNonRoomSkus -SkuData $tenant.SkuData)
                    $roomNoPriceNote160 = if ($roomUnpricedHeld160.Count -gt 0) { " (no pricing data available for $((@($roomUnpricedHeld160 | ForEach-Object { Resolve-SkuFriendlyName $_ })) -join '; ') -- verify cost before acting)" } else { "" }
                }
                # A zero that comes from what the duplicate-coverage card already puts forward is not a missing price: the parenthetical names only licences the audit could not price.
                if ($nonRoomAnnual -gt 0) {
                    $roomUnpricedLeft160 = @(Get-LoaUnpricedPaidSkus -SkuList $userNonRoomSkus -SkuData $roomSkuDataArg)
                    $roomNoPriceNote160 = if ($roomUnpricedLeft160.Count -gt 0) { " (no pricing data available for $((@($roomUnpricedLeft160 | ForEach-Object { Resolve-SkuFriendlyName $_ })) -join '; ') -- verify cost before acting)" } else { "" }
                }
                $rec.Text = "$($ctx.MailboxType) -- resource account has $roomHeld160 but also carries $nonRoomFriendly. The non-room license(s) may be candidates for removal$roomNoPriceNote160.$roomUslPolicyNoteMixed$roomRetainedNote$roomPlan2ExclusionNote$($roomDep160.Note)$roomRetentionNote$roomUnassessedClause160"
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            }
            # Audit finding 37: a room or equipment mailbox keeps taking bookings, so it is never retired.
            $dlpGate160 = Get-LoaRemovalGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userNonRoomSkus)
            if ($dlpGate160.Blocked) {
                Set-LoaRemovalHold -Rec $rec -Gate $dlpGate160 -RemovedSkus @($userNonRoomSkus) -Proposal 'Removing the non-room license' `
                    -Lead "$($ctx.MailboxType) -- resource account has $roomHeld160 but also carries $nonRoomFriendly." -Keep "$roomRetainedNote$roomPlan2ExclusionNote$roomRetentionNote"
                foreach ($key160 in 'IndependentOfProvider', 'CoveredByRetained', 'AlternativeToClaim', 'NettedPriorClaim') { $rec.Metadata.Remove($key160) }
            }
            Add-LoaTeamsPhoneVerifyNote -Rec $rec -Gate $dlpGate160.Phone
            return $rec
        }

        if ($userNonRoomSkus.Count -gt 0) {
            # RC7 ordinal 58: this fallback previously contradicted branch 1's own correct
            # premise a few lines up (booking-only resource mailboxes require NO license at
            # all; a Teams Rooms license applies only when a Teams Rooms device signs in),
            # never named the held SKU(s), never priced them, and only offered a Rooms-license
            # swap -- steering a customer toward BUYING a Teams Rooms license for a room with
            # no Teams device at all. Mirrors branch 1's wording and presents both
            # removal-without-replacement and the Rooms-swap as options (both-options rule).
            # PR S2 (assessment-text plan, Task 2): the both-options clause was one
            # sentence the dashboards' splitter cannot break, so both routes rendered as a
            # single oversized bullet. Each route is now its own sentence (PR C2's 140/095
            # shape); both options stay visible per the both-options rule above.
            # Owner request 2026-08-28: the static Rooms-device ask that used to sit here
            # is replaced by $roomSignInNote (the four-state determination built above).
            # Both Options stay verbatim per the both-options rule -- each is explicitly
            # CONDITIONAL ("if this is a booking-only resource with no device" / "if a
            # Teams Rooms device is in use"), and the determination now settles which
            # antecedent holds instead of leaving the reader to. Considered and rejected:
            # suppressing Option 2 in the closed states (1 / 2a). It would drop the
            # licensing-compliance half of a both-options card on the exact population
            # most likely to acquire a Teams Rooms device later, to remove a conditional
            # that is not false -- only answered.
            # SIG-10: Option 1 proposes outright removal, so the hold/archive retention
            # callout applies on every arm below (ruling 2's Plan-2 exclusion disclosure
            # travels with it).
            #
            # Lane D (EX-11/EX-12/EX-13, BUGS/expert-answers-2026-08-29.md): this branch
            # received the room population 025-NonHumanPremium withdrew from, and it now
            # BOOKS the reclaim where the four-state determination CLOSES the device
            # question negatively -- a room mailbox is a free cloud object up to 50 GB, so
            # with no device able to sign in (state 1) or provably never having signed in
            # (state 2a) the held non-room license(s) release their full cost. The arms key
            # off the EXISTING four-state machinery ($roomSignInOpen plus the two record
            # flags); no new state is invented:
            #   - litigation hold (the 025 BF-014 obligation, moved here with the room
            #     population): never book; the Option card stays (SIG-10's ruled shape)
            #     with the adapted hold sentence and the CAUTION qualifying the removal
            #     advice. The blocked case STAYS VISIBLE, never a silent $null.
            #   - closed-negative ($roomSignInOpen false AND no record on either channel):
            #     book (sum of priced non-room SKUs) x 12 at High, behind the hold/EXO
            #     gate; an auto-expanding-archive NOTE demotes to Review (the mixed
            #     branch's SIG-10 rule), with the entitling Plan 2 already excluded from
            #     the sum by ruling 2's predicate.
            #   - sign-in-present (state 3): something uses the account -- conditional money
            #     is never booked (Rooms Basic is free only under the 25-per-tenant cap and
            #     on certified hardware, tenant state this card cannot see); EX-12/EX-13
            #     policy wording instead.
            #   - everything else (states 2b and 4, plus the production-unreachable
            #     blocked-account-with-an-old-record shape, which is $roomSignInOpen=false
            #     WITH a record and must not book on stale evidence): Savings=0/Review,
            #     byte-preserving the pre-Lane-D card plus the EX-13 BYOD sentence.
            $heldFriendly = ($userNonRoomSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
            $roomHasAnyRecord   = ($roomHasInteractive -or $roomHasNonInteractive)
            $roomSignInPresent  = ($ctx.IsAccountEnabled -and $ctx.SignInDataLoaded -and $roomHasAnyRecord)
            $roomClosedNegative = ((-not $roomSignInOpen) -and (-not $roomHasAnyRecord))
            $roomFallbackLead = "$($ctx.MailboxType) -- resource account holds $heldFriendly. Booking-only resource mailboxes require no license at all.$roomSignInNote"

            $rec = [Recommendation]::new()
            $rec.Tier = 2

            # Audit finding 32: with the telephone service in question, an arm that books nothing keeps its facts and drops its options.
            $roomPhoneHold160 = {
                param($Card, $Gate)
                if (-not $Gate.Phone.Blocked) { return }
                Set-LoaRemovalHold -Rec $Card -Gate $Gate -RemovedSkus @($userNonRoomSkus) `
                    -Lead "$($ctx.MailboxType) -- resource account holds $heldFriendly.$roomSignInNote" -Keep "$roomRetainedNote$roomPlan2ExclusionNote$roomRetentionNote"
            }

            # EX-13 (F8): the compliant free pattern for a no-device room, one sentence.
            $roomByodNote = " A room can also host meetings license-free in bring-your-own-device form -- attendees join from their own laptops with the room's screen and camera as passive peripherals."
            $roomOptionsText = " Option 1: remove the license entirely if this is a booking-only resource with no device. Option 2: replace it with Teams Rooms Basic/Pro if a Teams Rooms device is in use."

            # Hold gate FIRST -- a room on hold must never book and never get UNQUALIFIED
            # removal advice: the Options stay (each is conditional, and SIG-10's CAUTION
            # plus the adapted 025:141 hold sentence qualify them), but no arm below runs.
            if ($ctx.IsLitigationHold) {
                $rec.Text = "$roomFallbackLead$roomOptionsText$roomHoldAdvice160$roomRetainedNote$roomPlan2ExclusionNote$roomRetentionNote"
                $rec.Savings = 0; $rec.Confidence = 'Review'
                $dlpGateRoom160 = Get-LoaRemovalGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userNonRoomSkus)
                if ($dlpGateRoom160.Blocked) {
                    $rec.Text = $rec.Text.TrimEnd() + $dlpGateRoom160.Note
                    $rec.Metadata['RemediationIneligible'] = $true
                    & $roomPhoneHold160 $rec $dlpGateRoom160
                }
                return $rec
            }

            if ($roomSignInPresent) {
                # EX-13 (F11): a communal PC driving room AV is a shared meeting device even
                # under serial personal sign-ins -- the manual-verify note names the
                # compliant pair (formalize with Rooms Pro, or go pure BYOD). Renders after
                # the EX-12 sentences when a suite is held ($roomUslPolicyNote above).
                $roomDiyPcNote = " If the sign-in comes from a standard PC running the desktop Teams client as a room console, that setup also requires a Teams Rooms Pro license -- or convert the room to bring-your-own-device by removing the stationary PC."
                $rec.Text = "$roomFallbackLead$roomUslPolicyNote$roomDiyPcNote$roomOptionsText$roomRetainedNote$roomPlan2ExclusionNote$roomRetentionNote"
                $rec.Savings = 0; $rec.Confidence = 'Review'
                $dlpGateRoom160 = Get-LoaRemovalGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userNonRoomSkus)
                if ($dlpGateRoom160.Blocked) {
                    $rec.Text = $rec.Text.TrimEnd() + $dlpGateRoom160.Note
                    $rec.Metadata['RemediationIneligible'] = $true
                    & $roomPhoneHold160 $rec $dlpGateRoom160
                }
                return $rec
            }

            if ($roomClosedNegative) {
                # The 026/070 claim exclusions, the size-justified EXO Plan 2 filter AND
                # ruling 2's hold/archive-justified Plan 2 exclusion are inherited from
                # $userNonRoomSkus untouched: a claimed add-on's euros are never re-booked
                # here, and a Plan 2 that is size- or archive-justified never entered this
                # list in the first place.
                # A standalone the duplicate-coverage card relies on a provider for is the alternative to the provider's removal (the block above the mixed arm): the card books its usual sum less that amount.
                $roomDepCn160 = & $roomResolveProviders160 $userNonRoomSkus
                [decimal]$roomReclaimMonthly = 0
                foreach ($nrs in $userNonRoomSkus) { if (-not (Test-SkuIsAssessable -Sku $nrs)) { continue }; $roomReclaimMonthly += Get-SkuMonthlyPrice $nrs }
                $roomReclaimAnnual = [math]::Round($roomReclaimMonthly * 12, 2)
                $roomReclaimBookable = $roomReclaimAnnual - [decimal]$roomDepCn160.Netted
                if ($roomReclaimBookable -gt 0) {
                    $roomFigureSkusCn160 = [string[]]@($userNonRoomSkus | Where-Object { (Test-SkuIsAssessable -Sku $_) -and (Get-SkuMonthlyPrice $_) -gt 0 })
                    $roomIncrementCn160 = & $roomIncrementNote160 $roomDepCn160 $roomReclaimAnnual $roomReclaimBookable $roomFigureSkusCn160
                    $rec.Text = "$roomFallbackLead$roomByodNote$roomOptionsText$roomRetainedNote$roomPlan2ExclusionNote$($roomDepCn160.Note)$roomIncrementCn160$roomRetentionNote"
                    # SIG-10's mixed-branch rule carried over: an auto-expanding-archive
                    # NOTE (the only $roomRetentionNote left after the hold gate above)
                    # demotes the booking to Review.
                    $rec.Confidence = $(if ($roomRetentionNote) { 'Review' } else { 'High' })
                    # EXO-unverified: money-PRESERVING demotion, the reasoning copied from
                    # 025's BF-014 note: unlike 081/255/190's hedge (which ZEROES Savings
                    # because an F1/F3/E1 target has no hold rights at all), this card's
                    # premise -- no device uses the account -- is not what a hold threatens,
                    # and the room population has no upstream SHARED_MAILBOX_HOLD card to
                    # defer to (020 never evaluates rooms). So the hold question is
                    # genuinely unknown here: Confidence demotes to Review, Savings stays.
                    if (-not ((Test-ExoDataVerified -Tenant $tenant -Ctx $ctx) -or (Test-HoldQuestionAnswered -Ctx $ctx))) {
                        $rec.Text += " Hold status could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold or retention policy applies before downgrading."
                        $rec.Confidence = 'Review'
                    }
                    # Held and not in the figure, said BEFORE the money sentence so that one stays last.
                    $rec.Text += $roomUnassessedClause160
                    # LAST -- money-sentence-last so pattern 6 chips it (the :207 label form).
                    $rec.Text += " Potential annual savings: $([char]0x20AC)$($roomReclaimBookable.ToString('N2', [cultureinfo]::InvariantCulture))"
                    $rec.Savings = $roomReclaimBookable
                    # 160's own convention, verbatim reasoning: stamp INSIDE the
                    # savings-bearing arm only, and only the priced members the figure
                    # actually carries -- an unpriced SKU stamped here would read as claimed
                    # to a later SKU-precise defer and lose its own review.
                    $rec.Metadata.FlaggedSkus = $roomFigureSkusCn160
                    & $roomStampProviders160 $rec $roomDepCn160
                    $dlpGateCn160 = Get-LoaRemovalGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userNonRoomSkus)
                    if ($dlpGateCn160.Blocked) {
                        Set-LoaRemovalHold -Rec $rec -Gate $dlpGateCn160 -RemovedSkus @($userNonRoomSkus) `
                            -Lead "$($ctx.MailboxType) -- resource account holds $heldFriendly.$roomSignInNote" -Keep "$roomRetainedNote$roomPlan2ExclusionNote$roomRetentionNote"
                        foreach ($key160 in 'IndependentOfProvider', 'CoveredByRetained', 'AlternativeToClaim', 'NettedPriorClaim') { $rec.Metadata.Remove($key160) }
                    }
                    Add-LoaTeamsPhoneVerifyNote -Rec $rec -Gate $dlpGateCn160.Phone
                    return $rec
                }
                # Every non-room SKU unpriced: nothing to book -- keep the pre-Lane-D
                # Savings=0/Review shape (no stamp; a claim with no money behind it would
                # delete another scenario's real finding).
                $rec.Text = "$roomFallbackLead$roomByodNote$roomOptionsText$roomRetainedNote$roomPlan2ExclusionNote$($roomDepCn160.Note)$roomRetentionNote"
                $rec.Savings = 0; $rec.Confidence = 'Review'
                $dlpGateCn160 = Get-LoaRemovalGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userNonRoomSkus)
                if ($dlpGateCn160.Blocked) {
                    $rec.Text = $rec.Text.TrimEnd() + $dlpGateCn160.Note
                    $rec.Metadata['RemediationIneligible'] = $true
                    & $roomPhoneHold160 $rec $dlpGateCn160
                }
                return $rec
            }

            # Open states (2b / 4) and the blocked-with-record shape: byte-preserve the
            # pre-Lane-D card, plus the EX-13 BYOD sentence. Confidence on this branch was
            # already Review and is left untouched.
            $rec.Text = "$roomFallbackLead$roomByodNote$roomOptionsText$roomRetainedNote$roomPlan2ExclusionNote$roomRetentionNote"
            $rec.Savings = 0; $rec.Confidence = 'Review'
            $dlpGateCn160 = Get-LoaRemovalGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userNonRoomSkus)
            if ($dlpGateCn160.Blocked) {
                $rec.Text = $rec.Text.TrimEnd() + $dlpGateCn160.Note
                $rec.Metadata['RemediationIneligible'] = $true
                & $roomPhoneHold160 $rec $dlpGateCn160
            }
            return $rec
        }

        # ------------------------------------------------------------------------
        # HIGH-2 / HIGH-3 (Lane D fix round) -- the BLOCKED arm.
        #
        # Control-flow trap this closes: when the entitlement rule above pulls the only
        # removal candidate back out of the sum, BOTH branches above go false and the
        # scenario used to fall straight through to `return $null`, deleting the finding
        # for exactly the population the fix is about (a held / archived / oversize /
        # size-unmeasured room whose only source of Exchange rights is a suite). Blocked
        # shapes stay VISIBLE at Savings 0 / Review naming the blocker -- the BF-014
        # convention the hold arm above already follows.
        #
        # Gated on $roomRetainedSkus, NOT on the pre-existing $isRoomOrSizeJustifiedSku
        # carve-out: a room whose only non-room SKU was a STANDALONE Exchange Online Plan 2
        # justified by size or a hold is correctly licensed and has always been silent
        # (pinned) -- that silence is deliberate and unchanged. What is new here is a
        # BROADER licence being kept alive purely for its Exchange entitlement, which is a
        # real finding: the room is over-licensed, and the reclaim is blocked rather than
        # absent.
        if ($userNonRoomSkus.Count -eq 0 -and $roomRetainedSkus.Count -gt 0) {
            $roomBlockedFriendly = (@($roomRetainedSkus) | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
            $roomBlockedSignInPresent = ($ctx.IsAccountEnabled -and $ctx.SignInDataLoaded -and ($roomHasInteractive -or $roomHasNonInteractive))
            # SPLIT BY CAUSE, and the split is the whole point (kimi-k3 cross-vendor review,
            # 2026-08-30). Both dashboards render one bullet per sentence, so the fallback
            # branch's "Option 1: remove the license entirely" appears as its own bullet on an
            # arm that exists BECAUSE the licence cannot be removed -- the self-contradiction
            # this release set out to eliminate. The lead was already de-conflicted for that
            # reason (see the $rec.Text note below); the options were missed.
            #   HOLD cause: options stay VERBATIM. SIG-10 (owner ruling, master e21940e)
            #   settled that a held room KEEPS its conditional Options, qualified by the
            #   CAUTION that $roomRetentionNote appends -- "the removal advice is qualified,
            #   not absent". Pinned by 'A held room stays visible' in Scenarios.Tests.ps1. Not ours to overturn.
            #   SIZE / ARCHIVE causes: there IS no CAUTION on those paths, so the qualifier
            #   the ruling rests on is absent and the removal offer stands unopposed. Option 1
            #   is therefore conditioned on the blocker clearing. A booking-only room over the
            #   quota needs its Exchange entitlement whether or not any device exists, so the
            #   fallback's "if this is a booking-only resource with no device" does not cure it.
            $roomBlockedOptions = if ($ctx.IsLitigationHold) {
                " Option 1: remove the license entirely if this is a booking-only resource with no device. Option 2: replace it with Teams Rooms Basic/Pro if a Teams Rooms device is in use."
            } else {
                " Option 1: once that entitlement is no longer required, consider removing the license if this is a booking-only resource with no device. Option 2: replace it with Teams Rooms Basic/Pro if a Teams Rooms device is in use -- check that the replacement still covers the entitlement named above."
            }
            # EX-13 (F8): the license-free pattern is only worth naming where no device is
            # on record, mirroring the fallback branch's own placement of it.
            $roomBlockedByod = if ($roomBlockedSignInPresent) { "" } else { " A room can also host meetings license-free in bring-your-own-device form -- attendees join from their own laptops with the room's screen and camera as passive peripherals." }
            # The hold sentence is the fallback hold arm's ($roomHoldAdvice160), so a held room
            # reads the same whichever arm it lands on; the generic form covers the size/archive causes.
            $roomBlockedAdvice = if ($ctx.IsLitigationHold) {
                $roomHoldAdvice160
            } else {
                " A license removal is not being recommended while that entitlement is still required."
            }
            $rec = [Recommendation]::new()
            $rec.Tier = 2
            # The fallback branch's "Booking-only resource mailboxes require no license at
            # all." lead is deliberately NOT reused: on this arm the mailbox demonstrably
            # DOES need one (that is the whole finding), and on the oversize shape the
            # retained note contradicts it four sentences later.
            # ORDER IS LOAD-BEARING: $roomRetainedNote (what must be kept and why) and
            # $roomBlockedAdvice (that removal is not being recommended) BOTH precede
            # $roomBlockedOptions, so the reader cannot meet a removal choice before the
            # constraint that governs it. $roomRetentionNote's CAUTION still follows the
            # options, which is the position SIG-10's "qualified by the CAUTION" relies on.
            $rec.Text = "$($ctx.MailboxType) -- resource account holds $roomBlockedFriendly.$roomSignInNote$roomUslPolicyNote$roomBlockedByod$roomRetainedNote$roomBlockedAdvice$roomBlockedOptions$roomPlan2ExclusionNote$roomRetentionNote"
            # Nothing is booked and nothing is claimed: a stamp with no money behind it
            # would delete another scenario's real finding (085:266-272's rule).
            $rec.Savings = 0; $rec.Confidence = 'Review'
            $dlpGateRoom160 = Get-LoaRemovalGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($roomRetainedSkus)
            if ($dlpGateRoom160.Blocked) {
                $rec.Text = $rec.Text.TrimEnd() + $dlpGateRoom160.Note
                $rec.Metadata['RemediationIneligible'] = $true
                if ($dlpGateRoom160.Phone.Blocked) {
                    Set-LoaRemovalHold -Rec $rec -Gate $dlpGateRoom160 -RemovedSkus @($roomRetainedSkus) `
                        -Lead "$($ctx.MailboxType) -- resource account holds $roomBlockedFriendly.$roomSignInNote$roomRetainedNote" -Keep "$roomPlan2ExclusionNote$roomRetentionNote"
                }
            }
            return $rec
        }

        return $null
    }
}
