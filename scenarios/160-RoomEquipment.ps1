# 160-RoomEquipment.ps1 - Room/Equipment mailbox licensing
# Source: M365-LOA.ps1 lines 4285-4353
@{
    Tag = 'ROOM_EQUIPMENT'; Category = 'Room/Equipment'; Tier = 2; Confidence = 'High'; Priority = 160
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsRoomOrEquipment) { return $null }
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
            $roomSignInNote += " If a Teams Rooms device uses this account, a Teams Rooms Basic license (no cost, limited to 25 per tenant) or Teams Rooms Pro is required. Review which device or service uses this account."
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
        if ($ctx.IsLitigationHold) {
            $roomRetentionNote += " CAUTION: this mailbox is on litigation hold, which requires a qualifying Exchange license to stay on the account -- verify which held license entitles the hold and retain that one before removing any license."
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
            $roomPlan2Cause = if ($ctx.IsLitigationHold -and $ctx.AutoExpandingArchive) { "litigation hold and auto-expanding archive" } elseif ($ctx.IsLitigationHold) { "litigation hold" } else { "auto-expanding archive" }
            $roomPlan2ExclusionNote = " The held $roomPlan2Names is not counted as a removal candidate here -- the $roomPlan2Cause on this mailbox requires a qualifying Exchange license, which that plan supplies, so it must be retained."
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
        # at Scenarios.Tests.ps1:22576-22579.
        $userNonRoomSkus = @($ctx.SkuList | Where-Object {
            (-not (& $isRoomOrSizeJustifiedSku $_)) -and
            (-not (Test-SkuClaimedByPrior -PriorResults $priorResults `
                    -Tags @('NON_HUMAN_ADDON', 'DUPLICATE', 'DUPLICATE_REVIEW') -Sku $_))
        })

        if ($userNonRoomSkus.Count -gt 0 -and $userRoomSkus.Count -gt 0) {
            $nonRoomFriendly = ($userNonRoomSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
            [decimal]$nonRoomCost = 0; foreach ($nrs in $userNonRoomSkus) { $nonRoomCost += Get-SkuMonthlyPrice $nrs }
            $nonRoomAnnual = [math]::Round($nonRoomCost * 12, 2)
            $rec = [Recommendation]::new()
            if ($nonRoomAnnual -gt 0) {
                # SIG-10: the retention callout sits BEFORE the money sentence
                # (money-sentence-LAST contract) and demotes to Review; ruling 2's
                # exclusion disclosure precedes it, so a reduced sum is explained before
                # the CAUTION asks its retention question and the euro badge still chips
                # on the (now truthful) trailing figure.
                $rec.Text = "$($ctx.MailboxType) -- resource account has a Teams Rooms license but also carries $nonRoomFriendly. The non-room license(s) may be candidates for removal.$roomPlan2ExclusionNote$roomRetentionNote Potential annual savings: $([char]0x20AC)$($nonRoomAnnual.ToString('N2'))"
                $rec.Savings = $nonRoomAnnual; $rec.Confidence = $(if ($roomRetentionNote) { 'Review' } else { 'High' }); $rec.Tier = 2
                # BF-098: name every licence whose euros this figure consumes, so a later
                # scenario proposing its own action on one of them can defer SKU-precisely.
                # INSIDE the savings-bearing branch only -- 085:266-272's explicit convention:
                # never stamp on a Savings=0 branch, because a claim with no money behind it
                # would delete another scenario's real finding. The same rule holds PER SKU
                # (cubic, PR #168): on a mixed priced + unpriced stack the figure carries only
                # the priced members, so only those are claimed -- an unpriced SKU stamped here
                # would read as claimed to a later SKU-precise defer and lose its own review.
                $rec.Metadata.FlaggedSkus = [string[]]@($userNonRoomSkus | Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 })
            } else {
                $rec.Text = "$($ctx.MailboxType) -- resource account has a Teams Rooms license but also carries $nonRoomFriendly. The non-room license(s) may be candidates for removal (no pricing data available for these SKUs -- verify cost before acting).$roomPlan2ExclusionNote$roomRetentionNote"
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            }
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
            $heldFriendly = ($userNonRoomSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
            $rec = [Recommendation]::new()
            # PR S2 (assessment-text plan, Task 2): the both-options clause was one
            # sentence the dashboards' splitter cannot break, so both routes rendered as a
            # single oversized bullet. Each route is now its own sentence (PR C2's 140/095
            # shape); both options stay visible per the both-options rule above.
            # Text-only -- Savings/Tier/Confidence unchanged.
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
            # Confidence on this branch is already Review, so it is left untouched.
            # SIG-10: Option 1 proposes outright removal, so the hold/archive retention
            # callout applies here too (Savings is already 0 -- text-only on this branch).
            $rec.Text = "$($ctx.MailboxType) -- resource account holds $heldFriendly. Booking-only resource mailboxes require no license at all.$roomSignInNote Option 1: remove the license entirely if this is a booking-only resource with no device. Option 2: replace it with Teams Rooms Basic/Pro if a Teams Rooms device is in use.$roomPlan2ExclusionNote$roomRetentionNote"
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            return $rec
        }

        return $null
    }
}
