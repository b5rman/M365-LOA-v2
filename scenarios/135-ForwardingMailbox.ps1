# 135-ForwardingMailbox.ps1 - Forward-only mailbox waste
# Source: M365-LOA.ps1 lines 6027-6039
@{
    Tag = 'FORWARDING_MAILBOX'; Category = 'Forwarding Mailbox'; Tier = 2; Confidence = 'Medium'; Priority = 135
    # ActivityData only: the low-email forward-only branch needs no sign-in data. The
    # dormant/no-sign-in branch checks SignInData availability inside Evaluate instead,
    # so a -SkipEXO / no-sign-in run still surfaces forward-only findings.
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if ($ctx.ForwardingTarget -eq "") { return $null }
        if ($ctx.AnnualCost -le 0) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        # Defer when 010 has claimed this account for license REMOVAL (DISABLED_ACCOUNT /
        # DISABLED_ACCOUNT_REVIEW / DISABLED_SHARED_MAILBOX / INACTIVE_HOLD) -- a
        # "convert to Mail Contact" rec on top would be redundant/contradictory. The
        # SHARED_MAILBOX_HOLD carve-out is moot here (shared mailboxes already returned above).
        if (Test-DisabledForRemoval $priorResults) { return $null }

        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up; owner ruling 2026-10-03):
        # 130 books this whole stack against one Exchange plan, and this card's reclaim booked the same
        # stack again -- both Tier 2, so OutputWriter summed them (a POP3-only E3 forward-only mailbox
        # read 434.04 + 476.04 on a 476.04 stack). The owner chose to count the two routes together,
        # the increment model (125's, and 130's own over 070's claim): beside a booked replacement this
        # card books only what the earlier cards leave of its whole-stack figure -- the Exchange plan
        # 130 keeps, plus anything else they keep -- so the row comes to the full Mail Contact route
        # once. Review, because that route needs the legacy-protocol access retired: a Mail Contact
        # cannot sign in, and the protocols follow the signed-in account, which needs a licence. NEVER
        # a return: this file zeroes rather than returns on every arm, because 256 defers on this
        # tag's presence (see the dormant branch below). The one exception is a recorded telephone call.
        # Keyed on 130 having FIRED, not on its figure: the protocol use is measured either way, and
        # 130 also books 0 on a person at work, unverified Exchange data or an unpriced target --
        # keyed on the booked figure, those seats lost the caveat and booked the whole licence at
        # Medium. With nothing booked before, the increment is the whole figure.
        $legacyFired135 = @($priorResults['LEGACY_SERVICE'] | Where-Object { $_ }).Count -gt 0
        # What the earlier cards on this row already book: every card with Savings > 0 at Tier 2 or
        # better (Tier 3 carries compliance cost, not savings).
        # Read on EVERY row since 2026-10-05 (the downgrades-beside-the-forward-only-reclaim class,
        # the first known limit of v0.9.230), not only beside the legacy card. The conversion frees
        # the whole licence, so an earlier card's booked figure is always a part of this card's
        # whole-stack figure: a Microsoft 365 E3 forward-only mailbox read FRONTLINE (the F3
        # downgrade) + this card's whole stack, capped at the licence, on 512 seats of the sweep,
        # and a duplicate or idle add-on reclaim beside it the same way. Beside any booked earlier
        # card this card now books only what those cards leave -- the increment model the owner
        # chose for the legacy pair (2026-10-03) -- and the cards that run AFTER this one stand
        # down beside a booked one (Helpers' Test-ForwardingReclaimBooked).
        [decimal]$priorBooked135 = 0
        [int]$priorCount135 = 0
        foreach ($pv135 in $priorResults.Values) {
            foreach ($pr135 in @($pv135)) {
                if ($pr135 -and $pr135.Savings -gt 0 -and [int]$pr135.Tier -le 2) { $priorBooked135 += [decimal]$pr135.Savings; $priorCount135++ }
            }
        }
        # The netting sentence, shared by the legacy fork below and the plain conversion arms. The
        # increment is the whole figure less what the earlier cards book, never below 0.
        # "...is counted here" holds because OutputWriter SUMS the Tier<=2 cards and this card is Tier 2.
        # Beside a Tier-1 card that books LESS than the whole licence (030/040/125's retained-add-on arms)
        # OutputWriter's Tier-1 replace would keep that card's figure alone and drop this increment from
        # the row. Not reached on the seat sweep (2026-10-05, review round 1): every Tier-1 card beside a
        # booked conversion there books the whole licence, which nets this card to 0.
        $netTail135 = {
            param([decimal]$Figure, [decimal]$PriorBooked, [decimal]$Increment, [string]$PriorWho)
            $eur135 = [char]0x20AC
            if ($Increment -le 0) {
                "The $PriorWho the whole licence cost the conversion would free ($eur135$($Figure.ToString('N2', [cultureinfo]::InvariantCulture))/yr), so nothing further is counted here."
            } elseif ($PriorBooked -gt 0) {
                "The two routes add up: the $PriorWho $eur135$($PriorBooked.ToString('N2', [cultureinfo]::InvariantCulture))/yr of the licence cost, and the conversion would also free the rest, so only that part ($eur135$($Increment.ToString('N2', [cultureinfo]::InvariantCulture))/yr of $eur135$($Figure.ToString('N2', [cultureinfo]::InvariantCulture))/yr) is counted here."
            } else {
                ''
            }
        }
        $priorWho135 = if ($priorCount135 -eq 1) { 'assessment before this one already counts' } else { 'assessments before this one already count' }
        # The other card PUTS FORWARD its Exchange plan only where it books: at 0 (a person at work,
        # unverified Exchange data, an unpriced target) it does not, and the lead must not say so.
        $legacyReplacementBooked135 = Test-LegacyServiceReplacementBooked $priorResults
        # The same caveat where the card books nothing because the account shows other activity (both
        # branches' activity arms, which still name the Mail Contact): the protocol use stands there
        # too, so the option keeps its condition (cubic, PR #334). External forwards only -- an
        # internal one is told the conversion does not apply at all.
        $legacyActivityCaveat135 = 'A separate assessment found this account in use through POP3, IMAP or SMTP, which needs a licensed account to sign in, so a Mail Contact could replace it only once that access is retired.'
        $legacyForkClause135 = {
            param([string]$Conversion, [decimal]$Figure, [decimal]$PriorBooked, [decimal]$Increment, [bool]$Proposed, [int]$PriorCount)
            $proposes135 = if ($Proposed) { ', and puts forward a single Exchange Online plan instead' } else { '' }
            # The singular only where that one earlier card IS 130's booked replacement -- the one
            # assessment this card names. Beside a 130 at 0 the one booked card is another one (an
            # add-on reclaim, a duplicate), and the plural is the true sentence (adversarial review,
            # PR #336).
            $legacyWho135 = if ($PriorCount -eq 1 -and $Proposed) { 'assessment before this one already counts' } else { 'assessments before this one already count' }
            $lead135 = "$Conversion is an option only if this account no longer needs to sign in through a legacy protocol. A separate assessment found it in use through POP3, IMAP or SMTP, which needs a licensed account to sign in$proposes135."
            $tail135 = & $netTail135 $Figure $PriorBooked $Increment $legacyWho135
            if ($tail135) { "$lead135 $tail135" } else { $lead135 }
        }

        # When ForwardingTarget is a raw recipient GUID (the directory lookup
        # didn't resolve to a name/SMTP), substitute a human-readable phrase
        # rather than printing the GUID in a customer-facing rec.
        $fwdTargetDisplay = if ($ctx.ForwardingTarget -match '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') {
            'an unresolved internal recipient'
        } else {
            $ctx.ForwardingTarget
        }

        $fwdMode = if ($ctx.DeliverAndForward) { "copy" } else { "forward-only" }

        # External vs internal forward target -- resolved BEFORE the compliance/hold notes so
        # their action wording can match the branch (RC1 ord 47: an internal-forward rec must
        # not promise the Mail Contact conversion its own internal clause rules out).
        $isExternalFwd = $ctx.ForwardingIsExternal
        $removalPhrase = if ($isExternalFwd) { 'Converting to a Mail Contact' } else { 'Removing the mailbox/license' }

        # Build compliance dependency note
        $compNotes = [System.Collections.Generic.List[string]]::new()
        if ((Get-LoaCaEvidenceView $ctx).General.Count) {
            $caCount = (Get-LoaCaEvidenceView $ctx).General.Count
            [void]$compNotes.Add("targeted by $caCount CA $(if ($caCount -eq 1) { 'policy' } else { 'policies' })")
        }
        if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoPolicyCoverage) {
            $mdoCount = @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_.Trim() -and $_.Trim() -ne 'BuiltInProtection' }).Count
            if ($mdoCount -gt 0) { [void]$compNotes.Add("covered by $mdoCount MDO $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })") }
        }
        $compWarning = if ($compNotes.Count -gt 0) {
            " Note: this mailbox is $($compNotes -join ' and '). $removalPhrase would remove it from policy scope -- verify this is acceptable."
        } else { "" }

        # Litigation hold: converting to a Mail Contact implies removing the mailbox/license
        # entirely, which is the same data-loss path 010/020/040/050 all guard against --
        # removing the license before the hold is lifted or reassigned triggers Microsoft's
        # 30-day grace period, after which mailbox content is permanently deleted. Keep the
        # advisory (both options stay visible) but flag the risk and demote Confidence to
        # 'Review' so it isn't mistaken for a confirmed, no-caveat removal path.
        # Savings stays at full annual cost (not 0, unlike 010/020's no-reclaim-path branches):
        # this is an ENABLED account, so there's no reclaim mechanism as concrete as 010's
        # INACTIVE_HOLD path today -- see the DESIGN NOTE in 010-DisabledAccount.ps1's
        # litigation-hold block for the full rationale across all five hold-handling scenarios.
        $holdWarning = if ($ctx.IsLitigationHold) {
            $hold135 = Get-LoaHoldWording -Ctx $ctx
            if ($hold135.Confirmed) {
                $holdAction = if ($isExternalFwd) { 'converting to a Mail Contact removes the mailbox/license entirely; doing so' } else { 'removing the mailbox/license' }
                " Note: this mailbox $($hold135.Predicate) -- $holdAction before the hold is lifted or reassigned triggers Microsoft's 30-day grace period, after which mailbox content is permanently deleted. Review the hold before proceeding."
            } else {
                # What the marker preserves is not established, so the deletion is stated for content nothing preserves.
                $holdAction = if ($isExternalFwd) { 'Converting to a Mail Contact removes the mailbox/license entirely, which' } else { 'Removing the mailbox/license' }
                " Note: this mailbox $($hold135.Predicate). $holdAction starts Microsoft's 30-day grace period, after which content that no hold or retention policy preserves is permanently deleted. Confirm with the records owner which holds apply before proceeding."
            }
        } else { "" }
        $recConfidence = if ($ctx.IsLitigationHold) { 'Review' } else { 'Medium' }

        # External vs internal forward target (resolved above). The savings figure assumes the
        # mailbox can be replaced by a free Mail Contact -- which only works for an EXTERNAL
        # target. An INTERNAL forward (to another tenant recipient) cannot be converted that
        # way, so booking the full license as recoverable there inflates the headline with a
        # rec the customer will reject. Internal -> Review, Savings 0, corrected action wording.
        $reclaimSavings = if ($isExternalFwd) { $ctx.AnnualCost } else { [decimal]0 }
        if (-not $isExternalFwd) { $recConfidence = 'Review' }

        # Audit finding 37: the conversion removes the mailbox and every license, so no held license keeps the
        # Exchange DLP right. Asked only for an external forward: an internal one is not proposed. Held, an arm that would
        # have booked quotes no figure and offers no conversion; an arm that books nothing keeps its sentence and adds the
        # gate's note. Later cards still read this one: 256 its presence, 271 its held marker.
        $dlpGate135 = if ($isExternalFwd) {
            Get-LoaExchangeDlpMoveGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($ctx.SkuList) -Before 'removing the license'
        } else { @{ Blocked = $false; Note = '' } }
        $dlpBlocked135 = [bool]$dlpGate135.Blocked
        # Audit finding 32: the conversion takes every license away, a telephone service included. Asked for an internal target too:
        # that card books nothing, and its package still proposes to retire the account.
        $phoneGate135 = Get-LoaTeamsPhoneGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($ctx.SkuList)
        # A recorded call contradicts a mailbox that only forwards, whatever the gate's state: without a voice license it answers None.
        # No card then, as in 090, 091, 125, 130 and 256 (owner, 2026-12-30). A return is safe here: 256 defers on this
        # tag's presence, and on a recorded call it writes no card itself.
        if ($phoneGate135.CallsRecorded) { return $null }
        $held135 = $dlpBlocked135 -or $phoneGate135.Blocked
        $heldNote135 = "$(if ($phoneGate135.Blocked) { $phoneGate135.Note })$($dlpGate135.Note)"
        $heldClause135 = "A free Mail Contact would remove the mailbox and the license, so that conversion is not proposed while this is open.$heldNote135"
        $internalFwdClause = 'The target is another recipient inside your tenant, so the free Mail Contact conversion does not apply -- review whether this mailbox is still needed rather than treating it as a direct reclaim.'

        # Audit finding 29 (owner, 2026-12-15): the conversion takes the mailbox away, so both arms book it only where the email
        # report shows a measured 0 for sends AND for reads. One send or one read holds it, and so does a count the report does
        # not give: UserContext's counters read that as 0. Received mail does not hold it, since a forward receives mail by
        # nature, and neither does an unread receive count: the card then states no mail total. The report does not say who or what sent a message (it may be the forward), and the card says so.
        $mail135 = Get-LoaMailCountReading -Ctx $ctx
        # Audit finding 31: Copilot activity that could not be dated withholds the conversion the same way, and is said as that.
        # Confirmed Copilot use is app use beyond email (Get-HumanAppUseEvidence).
        $copilotUse135 = Get-LoaCopilotUse -Usage $ctx.CopilotUsage
        $copilotUndated135 = $copilotUse135.InUse -and -not $copilotUse135.Confirmed
        # Audit finding 28: a meeting created or interacted with in the email report is use of the mailbox that a Mail Contact cannot carry
        # (it has no calendar), so a positive count holds the conversion like a send or a read. ONLY a positive count: a measured zero, a
        # blank or invalid cell and a missing column leave this route as it was, and on a blank or invalid cell the scenario engine then holds
        # a booked conversion at EUR 0 (Set-LoaCalendarUnreadHold). The count does not say who or what made the meeting.
        $calendar135 = Get-LoaCalendarUseReading -Ctx $ctx
        $mailHeld135 = -not $mail135.InteractionClear -or $copilotUndated135 -or $calendar135.Used
        $mailRowAbsent135 = $mail135.Send.State -eq 'RowAbsent'
        $mailFacts135 = [System.Collections.Generic.List[string]]::new()
        $mailActions135 = @(
            if ($mail135.Send.Value -gt 0) { Get-LoaCountPhrase -Count $mail135.Send.Value -Singular 'send action' }
            if ($mail135.Read.Value -gt 0) { Get-LoaCountPhrase -Count $mail135.Read.Value -Singular 'read action' }
        )
        if ($mailActions135.Count -gt 0) { $mailFacts135.Add("The email activity report recorded $($mailActions135 -join ' and ') during the reporting period.") }
        if ($mail135.Send.Value -gt 0) { $mailFacts135.Add('The send count does not identify who or what sent the mail.') }
        if ($calendar135.Used) { $mailFacts135.Add("The email activity report recorded $(Get-LoaCalendarUsePhrase -Reading $calendar135) during the reporting period.") }
        $mailUnread135 = @(foreach ($name135 in 'Send', 'Read') { if ($mail135[$name135].State -in 'ColumnAbsent', 'ValueUnread') { $name135.ToLowerInvariant() } })
        if ($mailUnread135.Count -gt 0) { $mailFacts135.Add("The email activity report gives no valid $($mailUnread135 -join ' or ') count for this mailbox.") }
        # What the card says where the mail evidence is the only thing that holds the conversion. A conversion another gate holds
        # is not offered as an option.
        if ($copilotUndated135) { $mailFacts135.Add($copilotUse135.Sentence) }
        $mailOnlyClause135 = if (-not $isExternalFwd) {
            $internalFwdClause
        } elseif ($held135) {
            "No savings are counted for converting this mailbox. $heldClause135"
        } elseif ($calendar135.Used) {
            # No legacy-protocol caveat here: it says a Mail Contact could replace the mailbox once that access is retired, the route this
            # sentence withdraws.
            "No savings are counted for converting this mailbox. A free Mail Contact has no calendar, so that conversion is not proposed. Review whether anyone still uses the mailbox's calendar."
        } else {
            "No savings are counted for converting this mailbox. A free Mail Contact could handle forwarding alone. Review whether anyone or any application still needs the mailbox.$(if ($legacyFired135) { " $legacyActivityCaveat135" })"
        }

        # BF-074: TeamsMeetingsOrganized is NOT one of TeamsTotal's four summands
        # (UserContext.psm1:193 = chat + private chat + calls + meetings ATTENDED), so an
        # account whose live human signal is an organized meeting registers nowhere in this
        # file's counters. Test-HasHumanTeamsSignal is the repo's single source of truth for
        # 'signals only a human participant produces'; its calls and private-chat terms ARE
        # TeamsTotal summands, so what it genuinely ADDS here is the organized-meeting axis.
        $humanTeams135 = Test-HasHumanTeamsSignal -TeamsCalls $ctx.TeamsCalls -TeamsPrivateMsg $ctx.TeamsPrivateMsg -TeamsMeetingsOrganized $ctx.TeamsMeetingsOrganized
        $humanTeamsParts135 = [System.Collections.Generic.List[string]]::new()
        if ($ctx.TeamsMeetingsOrganized -gt 0) { [void]$humanTeamsParts135.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsMeetingsOrganized -Singular 'organized Teams meeting')") }
        if ($ctx.TeamsCalls -gt 0)             { [void]$humanTeamsParts135.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsCalls -Singular 'Teams call')") }
        if ($ctx.TeamsPrivateMsg -gt 0)        { [void]$humanTeamsParts135.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsPrivateMsg -Singular 'private Teams chat message')") }
        $signInDataAvailable = ($tenant -and $tenant.ContainsKey('AvailableData') -and $tenant.AvailableData -contains 'SignInData')
        if ($signInDataAvailable -and ($ctx.IsDormant -or ($ctx.LastSignIn -eq "" -and $ctx.EmailTotal -eq 0))) {
            # Same coercion class as 050:90 -- a same-day sign-in rendered 'on record' instead
            # of 'for 0 days'. Text-only.
            $daysPart = if (-not [string]::IsNullOrWhiteSpace([string]$ctx.DaysSinceSignIn)) { "for $($ctx.DaysSinceSignIn) days" } else { 'on record' }
            # BF-074: this branch had NO activity check of any kind and booked the account's
            # whole licence stack. The comment that used to sit at the low-email branch below
            # justified that as 'dormancy is a whole-account absence signal, consistent with
            # 030/040' -- which is no longer true: 040 gates its own dormancy reclaim on
            # exactly this signal (040:65-72, the cubic P1 it fixed for itself), and on the
            # reference tenant it declines to reclaim EVERY dormant seat with an organized
            # meeting. Because 040 then emits no Tier-1 rec at all, OutputWriter's Tier-1
            # MAX-replace never engages and this Tier-2 full-cost booking survived as the sole
            # claim on the row.
            #
            # ZERO, never return $null: 256-ExoOnlyDowngrade defers on the PRESENCE of the
            # FORWARDING_MAILBOX tag, so suppressing the rec would silently disengage that
            # deference and let 256 newly fire on a forward-only mailbox. (140-SecurityGap reads
            # the tag too, but savings-aware -- only for its retention note -- so a zeroed rec
            # already drops that note; corrected 2026-10-03.) Zeroing keeps the tag and follows
            # this file's own RC1 precedent in the low-email branch below (zero, demote to
            # Review, reword).
            #
            # TeamsUses* is deliberately NOT swept in: PR #161 made ChromeOS set TeamsUsesWeb,
            # so folding the client booleans in here would widen this gate onto a
            # newly-populated field and suppress savings on web-client users. Defensible (040
            # does include them) but a separate and larger decision than this fix.
            # Mail reads (BF-073) and sends are judged above, for both arms ($mailHeld135).
            $dormantEvidenceParts135 = [System.Collections.Generic.List[string]]::new()
            foreach ($tp135 in $humanTeamsParts135) { [void]$dormantEvidenceParts135.Add($tp135) }
            # cubic r1 P2: name WHEN the counters occurred. "live ... participation" reads as
            # current or sign-in-window activity, but every counter here comes from the M365
            # activity reports for the selected reporting period (team-feedback precedent on
            # reporting-period wording). The kind list is built from what actually fired so the
            # lead-in never announces evidence the parenthetical does not contain.
            # Owner ruling 2026-10-03: Office on the web, Cloud PC hours and Power BI views (Helpers'
            # Get-HumanAppUseEvidence, the builder 130 reads) are a person at work too -- a Mail
            # Contact would remove them with the account. They get their own clause: the Cloud PC
            # hours and Power BI views come from their own reports' windows (Office on the web from the
            # selected period's apps report), so that clause claims no window, while the Teams
            # evidence keeps its reporting-period claim (cubic, PR #334).
            $appUse135 = @(Get-HumanAppUseEvidence -Ctx $ctx -Tenant $tenant)
            $evidenceClauses135 = [System.Collections.Generic.List[string]]::new()
            if ($humanTeams135) { [void]$evidenceClauses135.Add("Teams participation in the selected M365 reporting period ($($dormantEvidenceParts135 -join ', '))") }
            if ($appUse135.Count -gt 0) { [void]$evidenceClauses135.Add("app use beyond email ($($appUse135 -join ', '))") }

            $dormantSavings135 = $reclaimSavings
            $dormantConfidence135 = $recConfidence
            $forwardOnlyClause135 = ' This mailbox appears to exist only to forward email.'
            $actionClause = if ($isExternalFwd) { 'Converting to a free Mail Contact or shared mailbox is an option.' } else { $internalFwdClause }
            $inUse135 = $humanTeams135 -or $appUse135.Count -gt 0
            if ($inUse135) {
                $dormantSavings135 = [decimal]0
                $dormantConfidence135 = 'Review'
                $forwardOnlyClause135 = ''
                # cubic r1 P2: the override used to state the Mail Contact conversion
                # unconditionally, so an INTERNAL forward lost $internalFwdClause and was told
                # about a conversion that does not apply to an in-tenant target at all (the
                # BF-046 within-card contradiction class). Keyed on $isExternalFwd like every
                # other action sentence in this file. No money moves either way here --
                # $reclaimSavings is already 0 for an internal target -- but the card stops
                # contradicting its own premise.
                $inUseAction135 = if ($isExternalFwd) {
                    'Converting to a free Mail Contact would remove the mailbox and the license outright, which that activity argues against.'
                } else {
                    'The target is another recipient inside your tenant, so the free Mail Contact conversion does not apply here in any case.'
                }
                # Split (S6 verify round, finding 4): the evidence + booking clauses rendered
                # one 45-word bullet; the booking consequence is its own sentence now.
                $actionClause = "This account also shows $($evidenceClauses135 -join ' and '), which an interactive sign-in record does not capture. The license is serving more than the forwarding mailbox, so its full cost is not booked as reclaimable. $inUseAction135 Review whether the forwarding rule itself is still needed and whether the activity profile suggests right-sizing instead."
                if ($legacyFired135 -and $isExternalFwd) { $actionClause = "$actionClause $legacyActivityCaveat135" }
            } elseif ($mailHeld135) {
                $dormantSavings135 = [decimal]0
                $dormantConfidence135 = 'Review'
                $forwardOnlyClause135 = ''
                $actionClause = $mailOnlyClause135
            }
            if ($mailHeld135) {
                if ($mailRowAbsent135) { $mailFacts135.Add('The email activity report holds no row for the mailbox.') }
                $actionClause = "$($mailFacts135 -join ' ') $actionClause"
            }
            if ($held135) {
                $actionClause = if ($dormantSavings135 -gt 0) { $heldClause135 } elseif ($mailHeld135 -and $isExternalFwd -and -not $inUse135) { $actionClause } else { "$actionClause$heldNote135" }
                $dormantSavings135 = [decimal]0
                $dormantConfidence135 = 'Review'
                # A telephone service that may be in use is more than forwarding.
                if ($phoneGate135.Blocked) { $forwardOnlyClause135 = '' }
            }
            if ($legacyFired135) {
                # The legacy-protocol use is itself evidence the mailbox does more than forward, so the
                # "exists only to forward" sentence goes whatever the figure (an internal forward books 0
                # and keeps its own clause), as it does for the human evidence above.
                $forwardOnlyClause135 = [string]::Empty
                if ($dormantSavings135 -gt 0) {
                    $increment135 = [math]::Max([decimal]0, [decimal]$dormantSavings135 - $priorBooked135)
                    $actionClause = & $legacyForkClause135 'Converting to a free Mail Contact or shared mailbox' ([decimal]$dormantSavings135) $priorBooked135 $increment135 $legacyReplacementBooked135 $priorCount135
                    $dormantSavings135 = $increment135
                    $dormantConfidence135 = 'Review'
                }
            } elseif ($dormantSavings135 -gt 0 -and $priorBooked135 -gt 0) {
                # 2026-10-05: the same increment without the legacy card (see $priorBooked135). The
                # conversion stays the option; the netting sentence says what is counted here. At 0
                # -- the earlier cards already count the whole licence, a dormancy removal for one --
                # the card demotes to Review, as the legacy fork does.
                $increment135 = [math]::Max([decimal]0, [decimal]$dormantSavings135 - $priorBooked135)
                $actionClause = "$actionClause $(& $netTail135 ([decimal]$dormantSavings135) $priorBooked135 $increment135 $priorWho135)"
                $dormantSavings135 = $increment135
                if ($increment135 -le 0) { $dormantConfidence135 = 'Review' }
            }
            $rec = [Recommendation]::new()
            if ($phoneGate135.State -eq 'Quiet' -and $dormantSavings135 -gt 0) { $actionClause += $phoneGate135.Note; $dormantConfidence135 = 'Review' }
            $rec.Text = "Mailbox auto-forwards all mail to $fwdTargetDisplay ($fwdMode) with no interactive sign-in $daysPart.$forwardOnlyClause135 $actionClause$compWarning$holdWarning"
            $rec.Savings = $dormantSavings135; $rec.Confidence = $dormantConfidence135; $rec.Tier = 2
            # Hold ruling 2026-10-09: on a litigation hold this conversion still books its figure (above) but
            # waits on the hold, so a card that books is stamped HoldBlocked. IsLitigationHold is read raw by
            # design: SkuInventory sets it only from the Get-EXOMailbox sweep (LitigationHoldEnabled or
            # InPlaceHolds), so true means Exchange returned this mailbox with a hold. A card netted to 0 by
            # the earlier cards books nothing and stamps nothing. Helpers' claim helpers (-HoldSafe) read the
            # stamp for the later cards that stay actionable under the hold.
            if ($rec.Savings -gt 0 -and $ctx.IsLitigationHold) { $rec.Metadata['HoldBlocked'] = $true }
            if ($phoneGate135.Blocked) { Set-LoaTeamsPhoneHold -Rec $rec -RemovedSkus @($ctx.SkuList) }
            if ($dlpBlocked135) { $rec.Metadata['RemediationIneligible'] = $true; $rec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($ctx.SkuList) }
            # The tag's remediation step replaces the mailbox, so a card that does not propose that stays out of its package. A
            # conversion the earlier cards already count in full is still proposed.
            if ($mailHeld135 -or $inUse135 -or -not $isExternalFwd) { $rec.Metadata['RemediationIneligible'] = $true }
            return $rec
        }

        if ($ctx.EmailIntensity -eq 'Low' -and -not $ctx.DeliverAndForward) {
            # RC1 ord 48: the low-email signal is EMAIL-only, but $reclaimSavings books the
            # user's ENTIRE license stack (e.g. a whole E3). When the account also shows real
            # non-email workload activity (strict >0, matching 050's zero-activity semantics --
            # intensity thresholds would keep booking full cost for a 19-Teams-action user),
            # the license is serving more than the forwarding mailbox: Savings 0, Review, and
            # the clause names the counters while keeping the Mail Contact option visible.
            # BF-074 rewrote the sentence that used to sit here. It claimed the dormant branch
            # above was deliberately ungated because 'dormancy is a whole-account absence
            # signal (consistent with 030/040)' -- 040 no longer treats it that way, and that
            # branch is now gated on $humanTeams135. 256-ExoOnlyDowngrade's deference to 135 is
            # unaffected either way: a user this gate demotes has non-email activity and could
            # never reach 256's email-only gate anyway.
            #
            # TeamsMeetingsOrganized IS a term here (cubic r2 on PR #167, reversing batch D's
            # choice). D left it out because on the reference run all 572 organizer rows also
            # had TeamsTotal > 0 -- but that is one tenant, and "redundant on the reference
            # tenant" is exactly the blind spot this repo has been burned by before. Organizing
            # a meeting is a human signal in its own right (Test-HasHumanTeamsSignal counts it
            # for the dormant branch one block up), the term is conservative (it can only
            # demote a full reclaim to Review/0), and it is testable with a fixture. Listed
            # ONLY when TeamsTotal is 0, so the evidence sentence never presents the same
            # meeting twice (TeamsMeetingsOrganized is not a TeamsTotal summand, but an
            # organizer who also attended already shows in the Teams-actions count).
            # TeamsChatMsg is deliberately NOT listed separately -- it is a component of
            # TeamsTotal (UserContext.psm1 sums chat+private+calls+meetings), so listing both
            # would present the same events twice as independent evidence (self-review
            # 2026-07-10). Chat>0 implies TeamsTotal>0, so the gate loses nothing.
            $workloadParts = [System.Collections.Generic.List[string]]::new()
            if ($ctx.TeamsTotal -gt 0)   { [void]$workloadParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsTotal -Singular 'Teams action')") }
            elseif ($ctx.TeamsMeetingsOrganized -gt 0) { [void]$workloadParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsMeetingsOrganized -Singular 'organized Teams meeting')") }
            if ($ctx.ODTotal -gt 0)      { [void]$workloadParts.Add("$(Get-LoaCountPhrase -Count $ctx.ODTotal -Singular 'OneDrive action')") }
            if ($ctx.SPTotal -gt 0)      { [void]$workloadParts.Add("$(Get-LoaCountPhrase -Count $ctx.SPTotal -Singular 'SharePoint action')") }
            # Owner ruling 2026-10-03: Office on the web, Cloud PC hours and Power BI views (Helpers'
            # Get-HumanAppUseEvidence, the builder 130 reads) are active work beyond email too.
            foreach ($appUseLow135 in @(Get-HumanAppUseEvidence -Ctx $ctx -Tenant $tenant)) { [void]$workloadParts.Add($appUseLow135) }
            $hasOtherWorkloadActivity = $workloadParts.Count -gt 0

            $branchSavings = $reclaimSavings
            $branchConfidence = $recConfidence
            $actionClause = if (-not $isExternalFwd) {
                $internalFwdClause
            } elseif ($hasOtherWorkloadActivity) {
                $branchSavings = [decimal]0
                $branchConfidence = 'Review'
                "This account also shows active non-email workloads ($($workloadParts -join ', ')). The license is serving more than the forwarding mailbox, so its full cost is not booked as reclaimable. Review whether the forwarding rule itself is still needed (a free Mail Contact could replace the forward function) and whether the activity profile suggests right-sizing instead."
            } else {
                'Converting to a free Mail Contact is an option.'
            }
            if ($mailHeld135) {
                if (-not $hasOtherWorkloadActivity) {
                    $branchSavings = [decimal]0
                    $branchConfidence = 'Review'
                    $actionClause = $mailOnlyClause135
                }
                # An absent row is stated by the lead sentence below.
                if ($mailFacts135.Count -gt 0) { $actionClause = "$($mailFacts135 -join ' ') $actionClause" }
            }
            if ($held135) {
                $actionClause = if ($branchSavings -gt 0) { $heldClause135 } elseif ($mailHeld135 -and $isExternalFwd -and -not $hasOtherWorkloadActivity) { $actionClause } else { "$actionClause$heldNote135" }
                $branchSavings = [decimal]0
                $branchConfidence = 'Review'
            }
            if ($legacyFired135 -and $branchSavings -gt 0) {
                $increment135 = [math]::Max([decimal]0, [decimal]$branchSavings - $priorBooked135)
                $actionClause = & $legacyForkClause135 'Converting to a free Mail Contact' ([decimal]$branchSavings) $priorBooked135 $increment135 $legacyReplacementBooked135 $priorCount135
                $branchSavings = $increment135
                $branchConfidence = 'Review'
            } elseif ($legacyFired135 -and $isExternalFwd -and $hasOtherWorkloadActivity) {
                $actionClause = "$actionClause $legacyActivityCaveat135"
            } elseif ($branchSavings -gt 0 -and $priorBooked135 -gt 0) {
                # 2026-10-05: the dormant branch's increment, on this branch (see $priorBooked135).
                $increment135 = [math]::Max([decimal]0, [decimal]$branchSavings - $priorBooked135)
                $actionClause = "$actionClause $(& $netTail135 ([decimal]$branchSavings) $priorBooked135 $increment135 $priorWho135)"
                $branchSavings = $increment135
                if ($increment135 -le 0) { $branchConfidence = 'Review' }
            }
            # THREE states of the mail volume, and "low exchange activity (0 emails)" was the right
            # words for only the first. Get-Intensity puts a total of 0 in 'Low', and the counters are
            # 0 both when the account's row of the email activity report reads 0 and when the report
            # has no row for the account at all (UserContext writes "if ($em) { .. } else { 0 }"), so a
            # zero was printed as a count where nothing may have been counted. Named from the data:
            # a positive total keeps the old words; a zero from the account's own row says nothing was sent
            # or received in the report period; an absent row says only that the report holds no row. Where the
            # row does not give both counts there is no total to state (audit finding 29), and none is.
            # The absent-row sentence states the fact and draws no conclusion from it, because the repo
            # reads that case two ways (a user absent from a report that DID load is a measured zero, and
            # UserContext stamps the EmailActivity marker for the same case), so the card claims neither
            # "nothing was sent" nor "it could not be measured". The total is sent + received and reads are
            # not in it, so the zero sentence says "sent or received". Text only: the figure, tier and
            # confidence above do not read this.
            $mailVolume135 = if ($mailRowAbsent135) {
                ', and the email activity report holds no row for the mailbox'
            } elseif ($mail135.Send.State -ne 'Measured' -or $mail135.Receive.State -ne 'Measured') {
                ''
            } elseif ($ctx.EmailTotal -gt 0) {
                " with low exchange activity ($(Get-LoaCountPhrase -Count $ctx.EmailTotal -Singular 'email' -Plural 'emails'))"
            } else {
                ', and no email was sent or received in the report period'
            }
            $rec = [Recommendation]::new()
            if ($phoneGate135.State -eq 'Quiet' -and $branchSavings -gt 0) { $actionClause += $phoneGate135.Note; $branchConfidence = 'Review' }
            $rec.Text = "Mailbox forwards all mail to $fwdTargetDisplay (forward-only, no local delivery)$mailVolume135. $actionClause$compWarning$holdWarning"
            $rec.Savings = $branchSavings; $rec.Confidence = $branchConfidence; $rec.Tier = 2
            # Hold ruling 2026-10-09: on a litigation hold this conversion still books its figure (above) but
            # waits on the hold, so a card that books is stamped HoldBlocked. IsLitigationHold is read raw by
            # design: SkuInventory sets it only from the Get-EXOMailbox sweep (LitigationHoldEnabled or
            # InPlaceHolds), so true means Exchange returned this mailbox with a hold. A card netted to 0 by
            # the earlier cards books nothing and stamps nothing. Helpers' claim helpers (-HoldSafe) read the
            # stamp for the later cards that stay actionable under the hold.
            if ($rec.Savings -gt 0 -and $ctx.IsLitigationHold) { $rec.Metadata['HoldBlocked'] = $true }
            if ($phoneGate135.Blocked) { Set-LoaTeamsPhoneHold -Rec $rec -RemovedSkus @($ctx.SkuList) }
            if ($dlpBlocked135) { $rec.Metadata['RemediationIneligible'] = $true; $rec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($ctx.SkuList) }
            # As in the dormant arm: no conversion proposed, no conversion package.
            if ($mailHeld135 -or $hasOtherWorkloadActivity -or -not $isExternalFwd) { $rec.Metadata['RemediationIneligible'] = $true }
            return $rec
        }

        return $null
    }
}
