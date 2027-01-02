# 130-LegacyServiceAccount.ps1 - Legacy auth only (POP3/IMAP/SMTP) service account
# Source: M365-LOA.ps1 lines 4974-5010
# Includes CA/MDO compliance guard ($lsaCompNote) per monolith
@{
    Tag = 'LEGACY_SERVICE'; Category = 'Legacy Service Account'; Tier = 2; Confidence = 'Medium'; Priority = 130
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Admin identities routinely use SMTP/IMAP for scripted operations (mail-flow
        # automation, monitoring, alerting) -- that's not a "legacy service account"
        # mis-licensing pattern, it's normal admin tooling. Suppress on admins.
        # Audit finding 07: an account whose admin status this run could not confirm is not shown to be a non-admin, so the card stands down for it too.
        if ($ctx.IsAdmin -or (Test-LoaAdminStatusUnresolved -Ctx $ctx)) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }                      # 010's disabled family (DISABLED_ACCOUNT/INACTIVE_HOLD/REVIEW) already owns removal
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null } # 020/025 own non-human mailboxes
        # Sign-in-family deference, savings-aware (cubic PR #87 r1): a prior claim only
        # forces deference when it actually BOOKS euros (removal/conversion/workload-identity
        # route) -- 030's zero-savings 'activity despite no sign-in' review is complementary
        # to this downgrade, not contradictory, and blanket tag deference would silence 130
        # for its core never-interactive population. ONBOARDING_WATCH and
        # SHARED_MBX_CANDIDATE stay tag-only: the watch means too-early-to-assess by design,
        # and both shared-mailbox variants propose Exchange-plan routes that would collide
        # with this scenario's own Plan 1/Plan 2 rerouting regardless of booked savings.
        # SHARED_MBX_CANDIDATE added 2026-07-18 (house precedent: 256-ExoOnlyDowngrade.ps1,
        # 140-SecurityGap.ps1, same instead-of trap): 030/040's receive-only conversion route
        # emits SHARED_MBX_CANDIDATE INSTEAD OF NEVER_SIGNED_IN/DORMANT, so a POP3/IMAP-pulled
        # receive-only mailbox (EmailReceive>100, MailboxSize>100MB, legacy-only EmailApp) was
        # slipping past every key above and getting both the Tier-1 conversion rec and this
        # Tier-2 downgrade.
        # DEVICE_ACCOUNT / NO_ACTIVITY / BACKGROUND_SYNC deliberately absent: 130's own
        # EmailTotal>0 / EmailApp gates make those populations unreachable here.
        if ($priorResults.ContainsKey('ONBOARDING_WATCH') -or $priorResults.ContainsKey('SHARED_MBX_CANDIDATE')) { return $null }
        # BF-065 (same-seat class a, RETURN-NULL half): FRONTLINE / FRONTLINE_RESCUE (080)
        # and TEAMS_UNBUNDLING (090) each propose a DIFFERENT replacement product for the
        # very licence this scenario proposes swapping for an Exchange plan -- a Frontline
        # SKU, an E1/Business Basic rescue, or the no-Teams twin of the held suite. All
        # three are Tier 2 alongside this one, so OutputWriter SUMS them: a measured
        # ENTERPRISEPACK seat collected 090's EUR 93.48 on top of this card's EUR 235.20,
        # EUR 328.68 booked against a EUR 277.20 licence. Only one replacement can happen,
        # so only one may book. Deferring (rather than netting) is right here because the
        # advice itself is mutually exclusive -- you cannot move this seat to Frontline AND
        # to a standalone Exchange plan.
        #
        # Tag-keyed by necessity: 090 prices the FIRST mapped suite it finds and 080 the
        # first premium suite 070 has not put forward, neither of which is necessarily the whole stack this
        # scenario's own figure is derived from, so there is no single SKU to key on.
        # SAVINGS-AWARE per cross-cutting rule 1: a FRONTLINE_BLOCKED / hedged Review card
        # books nothing and RETAINS the licence, which leaves this downgrade genuinely
        # live. (FRONTLINE_BLOCKED is therefore deliberately absent from the list -- the
        # Savings filter already excludes it, and naming it would imply it could suppress.)
        foreach ($_sigTag in @('NEVER_SIGNED_IN', 'AUTOMATION_ACCOUNT', 'DORMANT', 'STALE_SIGNIN',
                               'FRONTLINE', 'FRONTLINE_RESCUE', 'TEAMS_UNBUNDLING')) {
            if ($priorResults.ContainsKey($_sigTag) -and @($priorResults[$_sigTag] | Where-Object { $_.Savings -gt 0 }).Count -gt 0) { return $null }
        }

        # BF-065 (same-seat class a, ZERO-AND-DEMOTE half): 120-ExoRightSizing (Priority
        # 120, runs first) normally targets the SAME Exchange Online Plan 1 this scenario's
        # unblocked branch targets. Archive capacity can now make the targets diverge: 120 may
        # preserve a surviving EOA beside Plan 1 while this whole-stack route removes it.
        # The factual metadata check below handles that narrow case; ordinary measured-native
        # seats still share Plan 1, and on a standalone Plan 2 seat the two figures are
        # byte-identical EUR 40.80 amounts before this residual guard.
        #
        # NOT a return-null, unlike the tags above: the two cards are complementary in
        # CONTENT, not alternatives. 120 owns the mailbox-size/quota argument; this one owns
        # the legacy-protocol / OAuth exposure narrative and the CA/MDO entitlement-gap
        # disclosure below, none of which 120 states. Dropping the card would lose a real
        # security finding to fix a money bug. So the card stays and only the arithmetic and
        # confidence move -- the 232:154-164 (BF-016) idiom, same as 145 <-> 195.
        $lsaExoRightsizeClaimed = $priorResults.ContainsKey('EXO_RIGHTSIZE') -and
            (@($priorResults['EXO_RIGHTSIZE'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)
        # A positive 120 may preserve a held EOA beside its new Plan 1. When that component
        # is load-bearing for archive fit, 130's whole-stack removal does not describe the
        # same target and cannot safely treat 120's amount as a simple Plan-1 residual.
        $lsaArchiveTargetDiverges = $false
        if ($lsaExoRightsizeClaimed) {
            foreach ($rightsizeRec130 in @($priorResults['EXO_RIGHTSIZE'] | Where-Object { $_.Savings -gt 0 })) {
                if ($rightsizeRec130.Metadata -and
                    $rightsizeRec130.Metadata.ContainsKey('ArchiveCapacityBasis') -and
                    $rightsizeRec130.Metadata['ArchiveCapacityBasis'] -eq 'RetainedEoa' -and
                    $rightsizeRec130.Metadata.ContainsKey('ExchangeTargetSkus') -and
                    ([string[]]$rightsizeRec130.Metadata['ExchangeTargetSkus']) -contains 'EXCHANGEARCHIVE_ADDON') {
                    $lsaArchiveTargetDiverges = $true; break
                }
            }
        }
        # 120's BOOKED figure, and whether it is the one this card must net. Subtracting the prior's
        # booked amount (not a re-derived price) is exact because both sides compute against the same
        # Exchange Plan 1 price row, so what remains is precisely the rest of the stack. MAX over the
        # positive claims rather than a sum: 120 emits at most one rec, and taking the largest can
        # only shrink what is left, which is the single-claimant convention's under-commit direction.
        # The diverges path does NOT net it -- there the two cards describe different targets, and
        # that path zeroes the figure outright further down.
        [decimal]$lsaExoClaimed130 = 0
        if ($lsaExoRightsizeClaimed) {
            foreach ($_lsaPrior in @($priorResults['EXO_RIGHTSIZE'] | Where-Object { $_.Savings -gt 0 })) {
                if ([decimal]$_lsaPrior.Savings -gt $lsaExoClaimed130) { $lsaExoClaimed130 = [decimal]$_lsaPrior.Savings }
            }
        }

        # GUEST_REVIEW (2026-10-04, the third known limit of the v0.9.230 release). 125-GuestReview runs
        # first and, on a licensed guest, books replacing the whole stack with what the account still
        # needs -- for a mailbox, an Exchange plan, which is the move this card proposes on a
        # POP3/IMAP/SMTP guest. Both booked at Tier 2, so OutputWriter summed them: 31.20 + 31.20 on a
        # 73.20 stack whose replacement saves 31.20 once. That arm stamps no FlaggedSkus -- its figure
        # is an increment, not a claim on named licences -- so the netting below never saw it. 125's
        # Tier-1 arms stamp the paid stack and are netted there already, which is why only an UNSTAMPED
        # booked guest card is read here.
        #
        # THE MONEY STANDS DOWN, as it does in the later cards that defer to a booked guest review
        # (savings-aware: a guest card at 0 claims nothing). Where this card's figure is the larger --
        # the guest review prices the replacement at Plan 2 beside a held archive add-on, this card at
        # Plan 1 -- the row keeps the guest review's figure: the smaller-of-two convention those
        # stand-downs follow.
        #
        # THE CARD DOES NOT, unlike theirs. It carries the legacy-protocol and OAuth exposure the guest
        # review never states (the BF-065 reasoning below), and 135 keys its POP3/IMAP caveat and its
        # remainder arithmetic on this card having FIRED: without it a forwarding guest's card would
        # book the whole licence at Medium beside the guest review, with no word about the protocol.
        # Decided here, before any sentence quotes a figure (the zero-fork rule).
        $lsaGuestReviewClaimed130 = @($priorResults['GUEST_REVIEW'] | Where-Object {
            $_ -and $_.Savings -gt 0 -and
            -not ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus') -and @($_.Metadata['FlaggedSkus']).Count -gt 0)
        }).Count -gt 0

        if ($ctx.EmailTotal -eq 0) { return $null }
        if (-not $ctx.EmailApp) { return $null }
        if ($ctx.AnnualCost -le 50) { return $null }

        # Use truthiness checks (Graph returns app-name strings, not booleans). A raw
        # PowerShell `if ($cellValue)` treats ANY non-empty string as true -- including
        # the literal "False"/"0" strings some report cells emit for "not used" -- which
        # would silently make every client look used and this scenario never fire.
        # Explicitly exclude those falsy-looking string values.
        $falsyValues = @('False', '0', '')
        $emailClients = @()
        $ea = $ctx.EmailApp
        if ($ea.'Outlook For Windows' -and $ea.'Outlook For Windows' -notin $falsyValues)  { $emailClients += "Outlook Windows" }
        if ($ea.'Outlook For Mac' -and $ea.'Outlook For Mac' -notin $falsyValues)          { $emailClients += "Outlook Mac" }
        if ($ea.'Outlook For Web' -and $ea.'Outlook For Web' -notin $falsyValues)          { $emailClients += "OWA" }
        if ($ea.'Outlook For Mobile' -and $ea.'Outlook For Mobile' -notin $falsyValues)    { $emailClients += "Outlook Mobile" }
        if ($ea.'Other For Mobile' -and $ea.'Other For Mobile' -notin $falsyValues)        { $emailClients += "Other Mobile" }
        if ($ea.'POP3 App' -and $ea.'POP3 App' -notin $falsyValues)                        { $emailClients += "POP3" }
        if ($ea.'IMAP4 App' -and $ea.'IMAP4 App' -notin $falsyValues)                      { $emailClients += "IMAP4" }
        if ($ea.'SMTP App' -and $ea.'SMTP App' -notin $falsyValues)                        { $emailClients += "SMTP" }

        $legacyOnlyProtocols = @("POP3","IMAP4","SMTP")
        $modernClients = @("Outlook Windows","Outlook Mac","OWA","Outlook Mobile","Other Mobile")
        $hasModern = $false; $hasLegacy = $false
        foreach ($cl in $emailClients) {
            if ($cl -in $modernClients) { $hasModern = $true }
            if ($cl -in $legacyOnlyProtocols) { $hasLegacy = $true }
        }
        if (-not $hasLegacy -or $hasModern) { return $null }

        $legacyProtos = ($emailClients | Where-Object { $_ -in $legacyOnlyProtocols }) -join "/"

        # PRIOR CLAIMS ON THIS STACK (2026-09-19). The figure below compares the account's WHOLE
        # stack against one Exchange plan, so any licence an earlier card already books is inside
        # it a second time. Measured before this fix, identically on v0.9.225 and v0.9.226: a
        # legacy-protocol mailbox on Exchange Online Plan 2 + the Exchange Online Archiving add-on
        # booked the add-on twice -- 070 claims it as redundant with Plan 2 (31.20) and this card's
        # Plan 2 target counted the same 31.20 again, so the row read 62.40 where the most the seat
        # can save is 31.20; beside an Entra ID P1 it read 139.32 against 108.12, and with 120's
        # right-sizing booked, 103.20 against 72.00. Nothing flagged it: every row stayed under the
        # account's cost. Netting keeps the card, as 125 does (125:338-376, the reviewed precedent):
        # the legacy-protocol finding is real, only its euros overlapped.
        #
        # EXO_RIGHTSIZE is taken OUT of the STAMP read: 120 stamps its Plan 2 as FlaggedSkus
        # (120:301) and would be priced here at Plan 2's LIST price, while what this card owes 120
        # is only its BOOKED delta. It is netted below instead, by that booked figure, at the same
        # point as these claims -- see $lsaExoClaimed130.
        # Priced at each claimed licence's OWN list price, never the prior's booked figure (a prior
        # can book a delta against another baseline), intersected with what this seat holds, and
        # ASSIGNED before filtering: the helper's leading-comma return pipes as ONE object.
        $lsaPriorsNo120 = @{}
        foreach ($_lsaKey in @($priorResults.Keys)) { if ($_lsaKey -ne 'EXO_RIGHTSIZE') { $lsaPriorsNo120[$_lsaKey] = $priorResults[$_lsaKey] } }
        $lsaClaimedAll130 = Get-PriorClaimedSkus -PriorResults $lsaPriorsNo120
        $lsaHeldClean130 = @($ctx.SkuList | ForEach-Object { ($_ -replace '[\u200B\uFEFF]', '').Trim() } | Where-Object { $_ })
        $lsaClaimedHeld130 = @($lsaClaimedAll130 | ForEach-Object { ($_ -replace '[\u200B\uFEFF]', '').Trim() } |
                               Where-Object { $_ -and ($_ -in $lsaHeldClean130) } | Select-Object -Unique)
        # THE TARGET IS NEVER NETTED AS A DUPLICATE, and that is not a detail: gross is (whole stack
        # - target), so the target's own price is already cancelled out of it. Subtracting a claim
        # on the target as if it were counted twice would remove a price that was never in the
        # figure. Each branch therefore nets the claims MINUS its own target, once its target is
        # chosen.
        #
        # A CLAIM ON THE TARGET IS THE OPPOSITE ROUTE (2026-10-02, the follow-up the v0.9.229
        # release disclosed): a prior says remove the very plan this card keeps -- 070 flags a
        # standalone Exchange Online plan as a duplicate beside a suite that covers it, while this
        # route keeps that plan and removes the suite. Only one of the two can happen, and both
        # booked: 82.80 + 195.36 = 278.16 on a 278.16 stack whose better route alone saves 195.36.
        # So this card books only what its route ADDS over that removal -- 125's increment model --
        # and the two figures then sum to this route's own saving, never to the account's cost.
        # The target claim is priced at the target's list price, exactly as the other claims are.
        $lsaNetClaims130 = {
            param([decimal]$Gross, [string]$Target)
            $skus = @($lsaClaimedHeld130 | Where-Object { $_ -ne $Target })
            [decimal]$monthly = 0
            # Test-SkuIsAssessable (the class rule of 2026-10-12): a claimed licence the row's cost does not hold takes nothing out of
            # a baseline it was never in.
            foreach ($s in $skus) { if (-not (Test-SkuIsAssessable -Sku $s)) { continue }; $monthly += (Get-SkuMonthlyPrice $s) }
            $annual = [math]::Round($monthly * 12, 2)
            $net = [math]::Max([decimal]0, $Gross - $annual)
            # 120's booked delta, netted HERE rather than after the text is built. It used to be
            # subtracted in the BF-065 residual block at the end, which left the card quoting
            # "Potential savings: EUR X" above a badge of 0 whenever the subtraction landed on
            # zero -- the repo's zero-fork rule is that the figure is decided BEFORE the sentence
            # that quotes it. The residual block now only explains the result.
            if ($lsaExoNets130) { $net = [math]::Max([decimal]0, $net - $lsaExoClaimed130) }
            # The opposite route, last: what remains is this route's own saving beyond every other
            # claim, and the prior's removal of the target is subtracted from THAT, so the row
            # carries the larger of the two routes and never both.
            $beforeTarget = $net
            [decimal]$targetAnnual = 0
            if ($lsaClaimedHeld130 -contains $Target) {
                $targetAnnual = [math]::Round([decimal](Get-SkuMonthlyPrice $Target) * 12, 2)
                $net = [math]::Max([decimal]0, $net - $targetAnnual)
            }
            return @{ Skus = $skus; Annual = $annual; Net = $net; TargetAnnual = $targetAnnual; BeforeTarget = $beforeTarget }
        }
        $lsaClaimedSkus130 = @()
        [decimal]$lsaClaimedAnnual130 = 0
        [decimal]$lsaGross130 = 0
        $lsaTargetPriced130 = $false
        [decimal]$lsaTargetClaimAnnual130 = 0
        [decimal]$lsaBeforeTarget130 = 0

        # RC3: neither Exchange Plan 1 nor Exchange Kiosk carry Litigation/In-Place Hold
        # support, and Plan 1's own archive is bounded (not auto-expanding) -- offering
        # either as a downgrade target with no hold/archive/size check risked a compliance
        # regression or data loss. Plan 1's "no longer fits" threshold (46080 MB/45 GB)
        # matches 120-ExoRightSizing's threshold for the SAME target SKU (EXCHANGESTANDARD).
        # A bounded archive is native-fit only when its retained measurement is strictly below
        # 50 GB. Exact or above routes to Plan 2; an unmeasured active archive keeps the current
        # stack unless another existing blocker already establishes the Plan 2 route. Kiosk
        # gates mirror 205-ExchangeKiosk's exact
        # 3 guards (hold, ANY archive -- Kiosk supports none at all, bounded or not -- and
        # 1843 MB/90% of its 2 GB cap).
        $archiveReading130 = Get-ArchiveSizeReading -Ctx $ctx
        # A retained valid reading is selected-mailbox evidence even if a stale presence flag
        # or a later stage-wide failure says otherwise.
        $hasAnyArchive = ($ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active' -or $archiveReading130.Measured)
        $hasUnboundedArchive = [bool]$ctx.AutoExpandingArchive
        $mbSize = $ctx.MailboxSizeMB
        $sizeUnknown = ($null -eq $mbSize)
        $plan1TooSmall = (-not $sizeUnknown -and $mbSize -ge 46080)
        # A determined no-cloud mailbox closes the archive capacity question. Calculate this
        # before the capacity predicate so its Plan 2 route and rendered blocker agree.
        $holdAnswered130 = Test-HoldQuestionAnswered -Ctx $ctx
        $archiveNeedsExpanded130 = ($hasAnyArchive -and $archiveReading130.Measured -and -not $holdAnswered130 -and $archiveReading130.Mb -ge 51200)
        $existingPlan2Route130 = ($ctx.IsLitigationHold -or $hasUnboundedArchive -or $plan1TooSmall)
        $plan1Blocked = ($existingPlan2Route130 -or $archiveNeedsExpanded130)

        # RC2 (finding #43 twin): IsLitigationHold, AutoExpandingArchive, and the ArchiveStatus
        # half of $hasAnyArchive are EXO-sourced and silently read "clear" on a -SkipEXO run --
        # $plan1Blocked can never be tripped by a real hold/auto-expanding archive when EXO was
        # never connected, and the Kiosk alt below would offer a target that a real hold/archive
        # would rule out. HasArchiveMailbox (the other half of $hasAnyArchive) is NOT EXO-sourced
        # (mailbox usage report), so it stays reliable either way.
        $exoDataVerified130 = Test-ExoDataVerified -Tenant $tenant -Ctx $ctx

        # Determined-inapplicable is not the same as unmeasured (PR #125 sweep): an account
        # with no Exchange Online mailbox cannot carry an M365 hold or cloud archive at all,
        # so the question below is CLOSED for it rather than genuinely unanswered.
        #
        # Task reviewer note (verified against UserContext.psm1:364-365): under the CURRENT
        # classifier this branch cannot actually go true for 130's own population, and that is
        # expected, not a bug. 130 requires $ctx.EmailTotal -ne 0 to fire at all (see the
        # EmailTotal -eq 0 guard above); UserContext.psm1 sets
        # $cloudMailboxEvidence = ($ctx.MailboxSizeMB -gt 0) -or ($ctx.EmailTotal -gt 0), and
        # Get-LoaMailboxLocation returns 'Cloud' the instant that evidence is true -- BEFORE it
        # ever consults recipient type -- so a 130-firing account's real MailboxLocation can
        # never come back OnPremises/None, and Test-HoldQuestionAnswered can never be true for
        # it. This branch exists for symmetry with the identical fix applied to
        # 255/190/081/120/050 in this same chain, and becomes live only if the classifier's
        # evidence rule is ever refined (e.g. made time-windowed, so a stale/historical
        # EmailTotal no longer proves a CURRENT cloud mailbox). The reachable value of this
        # branch today is that the genuinely-unmeasured hedge path below stays correct.
        $archiveQuestionOpen130 = $hasAnyArchive -and -not $holdAnswered130
        $archiveCapacityUnknown130 = ($archiveQuestionOpen130 -and $archiveReading130.Unmeasured -and -not $existingPlan2Route130)

        # SIG-13 evidence list (signal sweep 2026-08-28), hoisted above the target branches
        # because escalation ruling 5 (owner, 2026-08-29) makes it MONEY-BEARING: the only
        # per-user evidence this file's gates read is the emailAppUsage client mix, yet
        # $lsaSavings prices the ENTIRE stack against a bare Exchange plan -- a real person
        # pulling mail over IMAP (Thunderbird / Apple Mail via OAuth) while working in
        # Teams/OneDrive/SharePoint was advised down to Exchange-only with the whole stack
        # booked. POSITIVES-ONLY evidence list (every named signal is a measured non-zero,
        # so no unmeasured-state hedging is needed): the four workload counters (TeamsTotal
        # already sums chat + private + calls + meetings; TeamsMeetingsOrganized is NOT a
        # summand -- the BF-048 class -- so it is listed separately) plus desktop Office
        # activations, token-gated per Get-DesktopActivationCount's own BF-109 contract.
        # Ruling 5 SUPERSEDES the Batch-2 same-figure rule here (135's RC1 ord-48 shape,
        # the sweep's original full proposal): measured non-email activity directly
        # contradicts the whole-stack Exchange-only premise, so the figure zeroes, the
        # delta stays visible as conditional prose in each branch's $savingsNote fork, and
        # Confidence demotes to Review. No measured activity = byte-identical booked state.
        $lsaOtherWork = [System.Collections.Generic.List[string]]::new()
        if ($ctx.TeamsTotal -gt 0) { [void]$lsaOtherWork.Add((Get-LoaCountPhrase -Count $ctx.TeamsTotal -Singular 'Teams action')) }
        if ($ctx.TeamsMeetingsOrganized -gt 0) { [void]$lsaOtherWork.Add((Get-LoaCountPhrase -Count $ctx.TeamsMeetingsOrganized -Singular 'Teams meeting organized' -Plural 'Teams meetings organized')) }
        if ($ctx.ODTotal -gt 0) { [void]$lsaOtherWork.Add((Get-LoaCountPhrase -Count $ctx.ODTotal -Singular 'OneDrive action')) }
        if ($ctx.SPTotal -gt 0) { [void]$lsaOtherWork.Add((Get-LoaCountPhrase -Count $ctx.SPTotal -Singular 'SharePoint action')) }
        if ($tenant -and $tenant.AvailableData -contains 'ActivationsData') {
            $lsaActCount = Get-DesktopActivationCount -Lookups $tenant.Lookups -Upn $ctx.UPN
            if ($lsaActCount -gt 0) { [void]$lsaOtherWork.Add((Get-LoaCountPhrase -Count $lsaActCount -Singular 'desktop Office activation')) }
        }
        # Owner ruling (2026-10-03, the opposite-Exchange-routes follow-up): three more signals only
        # a person produces join the list -- Office apps on the web (Outlook aside), Cloud PC
        # connected hours and Power BI report views or authoring -- so a POP3/IMAP reader who also
        # works in a browser, on a Cloud PC or in Power BI is not advised down to a bare mailbox.
        # Helpers' Get-HumanAppUseEvidence decides and words them; 135 reads the same builder.
        foreach ($lsaAppUse in @(Get-HumanAppUseEvidence -Ctx $ctx -Tenant $tenant)) { [void]$lsaOtherWork.Add($lsaAppUse) }
        # Audit finding 31: Copilot activity that could not be dated books nothing either, and is said as that, never as use.
        $lsaCopilotUse = Get-LoaCopilotUse -Usage $ctx.CopilotUsage
        $lsaActivityContradicts = ($lsaOtherWork.Count -gt 0) -or $lsaCopilotUse.InUse
        $lsaContradiction = if ($lsaOtherWork.Count -gt 0) { 'the non-email activity named below contradicts the Exchange-only premise' } else { 'the Copilot usage report entry named below may contradict the Exchange-only premise' }
        # DO THE TWO CARDS DESCRIBE THE SAME MOVE? Everything this scenario says or subtracts about
        # 120 hangs off this one question, so it is asked once. 120 always proposes Plan 2 -> Plan 1.
        # That is the same move as this card's only when this card is ALSO targeting Plan 1 and 120
        # is not keeping an archive add-on beside it:
        #   - $lsaArchiveTargetDiverges: 120 keeps the Exchange Online Archiving add-on, this
        #     whole-stack route removes it, so the two end states differ.
        #   - $plan1Blocked: this card is rerouted to Plan 2, and gross is (stack - Plan 2), which
        #     CANCELS the Plan 2 price. 120's Plan 2 -> Plan 1 delta is not inside that figure at
        #     all, so netting it would subtract euros the figure never held and the sentence would
        #     describe an overlap that does not exist.
        # The second term is DEFENSIVE today, but NOT for the reason it is tempting to write down.
        # Measured against the real 120, not reasoned about: its own gate needs no hold, no
        # auto-expanding archive and a mailbox under 45 GB, which are three of the four ways this
        # card blocks Plan 1. On the fourth -- a measured archive at or above 50 GB -- 120 books 0
        # ONLY when no Exchange Online Archiving add-on survives on the seat. With one held it
        # books normally (measured: 40.80) through its RetainedEoa branch, and stamps that basis,
        # so the FIRST term catches that seat, not this one. Do not "simplify" this term away on
        # the strength of "120 books nothing on a big archive": that premise is false whenever the
        # add-on is held, and both terms are needed to say what they say. Keyed on the rule rather
        # than on 120's current gates so a change there cannot quietly make this card lie.
        $lsaSameMoveAs120 = $lsaExoRightsizeClaimed -and -not $lsaArchiveTargetDiverges -and -not $plan1Blocked
        # Whether 120's booked delta is netted inside the figure (see $lsaNetClaims130), read once
        # so the arithmetic and the sentence that explains it cannot disagree. Not beside a booked
        # guest review either: there, as on the contradicted path, the card books nothing and shows its
        # figure for comparison only, and the right-sizing sentence at the end says part of THAT
        # figure is claimed by 120 -- true only while 120's delta is still inside it.
        # Audit finding 37: Exchange Online Plan 1 and Kiosk carry no Purview DLP right, and this route
        # removes the whole stack, so no held licence can keep it. Asked wherever a held licence carries
        # the right -- a suite as much as a standalone Plan 2 -- and the route does not itself keep
        # Plan 2. Decided here, before any sentence quotes a figure.
        $lsaDlpGate130 = if (-not $plan1Blocked -and (Test-LoaHoldsExchangeDlpRight -Skus $ctx.SkuList -Tenant $tenant)) {
            Get-LoaExchangeDlpGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($ctx.SkuList)
        } else { @{ Blocked = $false; Note = '' } }
        $lsaExoNets130 = $lsaSameMoveAs120 -and -not $lsaActivityContradicts -and -not $lsaGuestReviewClaimed130 -and -not $lsaDlpGate130.Blocked

        # Exchange Kiosk supports POP but not IMAP, has NO archive support at all (bounded or
        # unbounded) and no hold support, and a 2 GB cap. A mailbox size that could not be
        # verified means Kiosk fit cannot be confirmed either.
        $kioskPriceKnown130 = $tenant -and $tenant.SkuData -and $tenant.SkuData.MonthlyPrices -and
            $tenant.SkuData.MonthlyPrices.ContainsKey('EXCHANGEDESKLESS')
        $kioskAlt = if ($emailClients -notcontains 'IMAP4' -and $exoDataVerified130 -and -not $ctx.IsLitigationHold -and -not $hasAnyArchive -and -not $sizeUnknown -and $mbSize -lt 1843) {
            if ($kioskPriceKnown130) {
                " or Exchange Kiosk (note: Kiosk supports POP but not IMAP)"
            } else {
                " or Exchange Kiosk (its price is not in the current price list; Kiosk supports POP but not IMAP)"
            }
        } else { "" }

        if ($plan1Blocked) {
            $lsaTargetSku = 'EXCHANGEENTERPRISE'
            $blockers = [System.Collections.Generic.List[string]]::new()
            if ($ctx.IsLitigationHold) { [void]$blockers.Add("the mailbox $((Get-LoaHoldWording -Ctx $ctx).Predicate)") }
            if ($hasUnboundedArchive) { [void]$blockers.Add("an auto-expanding archive is active (Plan 1's archive is bounded, not auto-expanding)") }
            if ($archiveNeedsExpanded130 -and -not $holdAnswered130) {
                if ($archiveReading130.Mb -eq 51200) {
                    [void]$blockers.Add("the measured archive is 50 GB and does not meet the under-50-GB Plan 1 downgrade gate")
                } else {
                    $archiveBlockerDisplay130 = if ($archiveReading130.Mb -gt 0 -and $archiveReading130.Mb -lt 0.01d) { '<0.01 MB' } elseif ([math]::Abs($archiveReading130.Mb - 51200) -lt 1) { 'above 51200 MB' } elseif ([math]::Abs($archiveReading130.Mb - 51200) -lt 1024) { "$([math]::Round($archiveReading130.Mb, 0)) MB" } else { "$([math]::Round($archiveReading130.Mb / 1024, 1)) GB" }
                    [void]$blockers.Add("the measured archive ($archiveBlockerDisplay130) does not fit the under-50-GB Plan 1 downgrade gate")
                }
            }
            if ($plan1TooSmall) {
                $sizeVerb = if ($mbSize -ge 51200) { "exceeds" } else { "approaches" }
                # Both sides of the split round to 50.0 GB near the boundary, so the figure
                # would read as the quota itself whichever verb is chosen. Name the side.
                $mbSizeDisplay130 = if ([math]::Round($mbSize / 1024, 1) -eq 50) {
                    if ($mbSize -ge 51200) { 'above 51200 MB' } else { 'below 51200 MB' }
                } else { "$([math]::Round($mbSize / 1024, 1)) GB" }
                [void]$blockers.Add("the mailbox ($mbSizeDisplay130) $sizeVerb Exchange Plan 1's 50 GB quota")
            }
            $targetPrice = Get-SkuMonthlyPrice 'EXCHANGEENTERPRISE'
            $targetPriceKnown = $tenant -and $tenant.SkuData -and $tenant.SkuData.MonthlyPrices -and
                $tenant.SkuData.MonthlyPrices.ContainsKey('EXCHANGEENTERPRISE')
            $lsaSavings = [math]::Round(($ctx.MonthlyCost - $targetPrice) * 12, 2)
            # Net prior claims HERE, before any sentence quotes the figure (see the claimed-set
            # block above), so the booking voice, the comparison prose and the figure agree.
            $lsaGross130 = $lsaSavings; $lsaTargetPriced130 = [bool]$targetPriceKnown
            $_lsaNet = & $lsaNetClaims130 $lsaSavings $lsaTargetSku
            $lsaClaimedSkus130 = @($_lsaNet.Skus); $lsaClaimedAnnual130 = [decimal]$_lsaNet.Annual
            $lsaTargetClaimAnnual130 = [decimal]$_lsaNet.TargetAnnual; $lsaBeforeTarget130 = [decimal]$_lsaNet.BeforeTarget
            $lsaSavings = [decimal]$_lsaNet.Net
            # Ruling 5 fork: contradicted -> zero-fork conditional voice (PR #175 contract,
            # never the booking voice at 0); quiet -> the booking voice, byte-identical.
            $savingsNote = if (-not $targetPriceKnown) {
                " Exchange Plan 2's price is not in the current price list, so a savings figure cannot be calculated. Review the Plan 2 price before quantifying this opportunity."
            } elseif ($lsaSavings -gt 0) {
                if ($lsaActivityContradicts) {
                    " Moving to Exchange Plan 2 would otherwise save about $([char]0x20AC)$($lsaSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr -- shown for comparison only and not booked here: $lsaContradiction."
                } elseif ($lsaGuestReviewClaimed130) {
                    # The guest-review stand-down's voice AND its reason, in one sentence like the
                    # contradiction twin above; the Plan-1 arm below carries the same words. A card that
                    # quotes no figure of its own gets the reason as a fact instead ($lsaGuestNote130).
                    " Moving to Exchange Plan 2 would otherwise save about $([char]0x20AC)$($lsaSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr -- shown for comparison only and not booked here: a separate guest account review already puts this account's licenses forward."
                } elseif ($lsaArchiveTargetDiverges) {
                    # VOICE ONLY, byte-identical to the Plan-1 arm's twin below, and that is the
                    # point: the BF-065 tail always follows this arm (its own condition is a
                    # superset of this one -- diverges implies claimed, and both exclude the
                    # contradiction), and it states the divergence precisely, naming the add-on
                    # the other route keeps. Stating the reason here as well put the SAME cause
                    # on the card twice, three bullets apart once the dashboards split the prose.
                    # One card, one reason (owner ruling, 2026-09-21): the arm carries the voice,
                    # the tail carries the reason. The figure is untouched -- the tail is still
                    # what zeroes this arm.
                    " The $([char]0x20AC)$($lsaSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr whole-stack difference is shown for comparison only and is not booked here."
                } else { " Potential savings: $([char]0x20AC)$($lsaSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr." }
            } elseif ($lsaGross130 -le 0) {
                " No savings available at this tier -- Exchange Plan 2 costs at or above the current license."
            } else {
                # Positive gross netted to zero by a prior claim: Plan 2 does NOT cost more here,
                # so the sentence above would state a false cause. The claim note says why.
                ""
            }
            $targetName130 = if ($targetPriceKnown) { "Exchange Plan 2 ($([char]0x20AC)$($targetPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo)" } else { 'Exchange Plan 2' }
            $targetNote = "Exchange Plan 1 is not a fit here because $($blockers -join '; '); $targetName130 may be a better fit instead.$savingsNote"
            if (-not $targetPriceKnown) { $lsaSavings = 0 }
            $lsaConfidence = 'Review'
        } else {
            $lsaTargetSku = 'EXCHANGESTANDARD'
            $exo1Price = Get-SkuMonthlyPrice 'EXCHANGESTANDARD'
            $exo1PriceKnown130 = $tenant -and $tenant.SkuData -and $tenant.SkuData.MonthlyPrices -and
                $tenant.SkuData.MonthlyPrices.ContainsKey('EXCHANGESTANDARD')
            $lsaSavings = [math]::Round(($ctx.MonthlyCost - $exo1Price) * 12, 2)
            # Net prior claims here too, before the caveats and conditional deltas quote it.
            $lsaGross130 = $lsaSavings; $lsaTargetPriced130 = [bool]$exo1PriceKnown130
            $_lsaNet = & $lsaNetClaims130 $lsaSavings $lsaTargetSku
            $lsaClaimedSkus130 = @($_lsaNet.Skus); $lsaClaimedAnnual130 = [decimal]$_lsaNet.Annual
            $lsaTargetClaimAnnual130 = [decimal]$_lsaNet.TargetAnnual; $lsaBeforeTarget130 = [decimal]$_lsaNet.BeforeTarget
            $lsaSavings = [decimal]$_lsaNet.Net
            # Task 6 fix (mirrors 255's $mbxNote three-way rule): once the recipient sweep has
            # determined this account has no Exchange Online mailbox, the archive-size and
            # mailbox-size caveats below are INAPPLICABLE, not merely unmeasured -- rendering
            # either one beside Get-NoCloudMailboxHoldNote's "no ... cloud archive applies to
            # it" would self-contradict it. Suppressed unconditionally on determination,
            # regardless of what $hasAnyArchive/$sizeUnknown themselves say.
            $sizeQuestionOpen130 = $sizeUnknown -and -not $holdAnswered130
            $archiveCaveat = if ($archiveQuestionOpen130 -and $archiveReading130.Measured) {
                $archiveDisplay130 = if ($archiveReading130.Mb -gt 0 -and $archiveReading130.Mb -lt 0.01d) { '<0.01 MB' } elseif ([math]::Abs($archiveReading130.Mb - 51200) -lt 1) { 'below 51200 MB' } elseif ([math]::Abs($archiveReading130.Mb - 51200) -lt 1024) { "$([math]::Round($archiveReading130.Mb, 0)) MB" } elseif ($archiveReading130.Mb -ge 1024) { "$([math]::Round($archiveReading130.Mb / 1024, 1)) GB" } else { "$($archiveReading130.Mb.ToString('0.##', [System.Globalization.CultureInfo]::InvariantCulture)) MB" }
                " The active archive is measured at $archiveDisplay130, within the under-50-GB Plan 1 downgrade gate."
            } else { "" }
            $sizeCaveat = if ($sizeQuestionOpen130) { " Mailbox size could not be verified -- confirm it fits within Exchange Plan 1's 50 GB quota before downgrading." } else { "" }
            # RC2 (finding #43 twin): unlike $sizeCaveat/$archiveCaveat (verify-but-keep-money
            # cases), an unverified EXO connection means hold/auto-expanding-archive state is
            # completely unknown -- zero Savings and keep the euro figure in prose only as a
            # conditional, matching 120-ExoRightSizing's RC2 fix for the identical gap.
            # Task 6 (Option A, locked): a DETERMINED no-cloud-mailbox account is not part of
            # that unmeasured population -- it takes the confident branch below and books the
            # same savings the verified path would, via Get-NoCloudMailboxHoldNote instead of
            # the empty-string clause a genuinely verified account gets.
            if ($archiveCapacityUnknown130) {
                $conditionalPlan1Price130 = if ($exo1PriceKnown130) { " ($([char]0x20AC)$($exo1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo)" } else { '' }
                $conditionalDelta130 = if ($exo1PriceKnown130 -and $lsaSavings -gt 0) { " If a retained measurement later proves the archive is below that gate, Plan 1$conditionalPlan1Price130 would be about $([char]0x20AC)$($lsaSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr cheaper, shown for comparison only." } else { '' }
                $missingPlan1Price130 = if (-not $exo1PriceKnown130) { " The Plan 1 target price is not in the current price list, so the conditional comparison cannot be quantified." } else { '' }
                $targetNote = "The active archive size was not measured, so native Plan 1 capacity is not established; retain the current licensing stack pending verification.$conditionalDelta130$missingPlan1Price130"
                $lsaSavings = 0
                $lsaConfidence = 'Review'
            } elseif (-not $exo1PriceKnown130) {
                $exoCaveat = if (-not $exoDataVerified130 -and -not $holdAnswered130) {
                    " Hold and auto-expanding archive state could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold, retention policy or auto-expanding archive applies before downgrading."
                } elseif ($holdAnswered130) { Get-NoCloudMailboxHoldNote } else { "" }
                $savingsNote = " Plan 1 may be a suitable target, but its price is not in the current price list, so a savings figure cannot be calculated. Review the Plan 1 price before quantifying this opportunity."
                $lsaSavings = 0
                $lsaConfidence = 'Review'
            } elseif (-not $exoDataVerified130 -and -not $holdAnswered130) {
                $exoCaveat = " Hold and auto-expanding archive state could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold, retention policy or auto-expanding archive applies before downgrading."
                $savingsNote = if ($lsaSavings -gt 0) { " If clear, would free approximately $([char]0x20AC)$($lsaSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr." } else { "" }
                $lsaSavings = 0
            } else {
                $exoCaveat = if ($holdAnswered130) { Get-NoCloudMailboxHoldNote } else { "" }
                # Ruling 5 fork, the Plan-1 twin of the blocked branch's above. The
                # EXO-unverified arm needs no fork: it already books 0 with its own
                # conditional ("If clear, would free approximately ..."), which stays
                # truthful beside the contradiction note either way.
                #
                # The $lsaArchiveTargetDiverges arm is the Plan-1 twin of the blocked
                # branch's divergence fork, and it is here rather than only in the
                # BF-065 tail because that tail zeroes the figure AFTER $rec.Text is
                # built: without this arm the sentence would still read "Potential
                # savings" on a card that books 0 (zero-and-demote forks render
                # conditional prose -- the flag is decided before the text so voice and
                # booking agree by construction, not by which branch happened to run).
                # The order matches the tail's own: a contradiction zeroes first and
                # states its own cause, and only then does the divergence speak.
                # 120's current branch order (a measured sub-50-GB archive is
                # MeasuredNative, never RetainedEoa) means no live seat reaches this
                # arm today; it keeps the two files' agreement from being load-bearing.
                #
                # VOICE ONLY: the sentence states that nothing is booked and leaves the
                # REASON to the tail, which names the add-on precisely and always follows
                # this arm (its first branch is this arm's own condition). It was shorter
                # than the blocked branch's twin from review round 1, because there the
                # Exchange plan itself differs while here both cards propose the SAME plan
                # ($lsaTargetSku is EXCHANGESTANDARD, 120's is EXCHANGESTANDARD plus the
                # add-on). The two are now BYTE-IDENTICAL (owner ruling, 2026-09-21): the
                # blocked twin stating its own reason meant the card carried that reason
                # twice, since the tail follows it too. Edit them together.
                $savingsNote = if ($lsaSavings -gt 0) {
                    if ($lsaActivityContradicts) { " Moving to Exchange Plan 1 would otherwise save about $([char]0x20AC)$($lsaSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr -- shown for comparison only and not booked here: $lsaContradiction." }
                    elseif ($lsaGuestReviewClaimed130) { " Moving to Exchange Plan 1 would otherwise save about $([char]0x20AC)$($lsaSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr -- shown for comparison only and not booked here: a separate guest account review already puts this account's licenses forward." }
                    elseif ($lsaArchiveTargetDiverges) { " The $([char]0x20AC)$($lsaSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr whole-stack difference is shown for comparison only and is not booked here." }
                    elseif ($lsaDlpGate130.Blocked) { " Moving to Exchange Plan 1 would otherwise save about $([char]0x20AC)$($lsaSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr -- shown for comparison only and not booked here." }
                    else { " Potential savings: $([char]0x20AC)$($lsaSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr." }
                } else { "" }
            }
            if (-not $archiveCapacityUnknown130) {
                $targetNote = if ($exo1PriceKnown130) {
                    "Exchange Plan 1 ($([char]0x20AC)$($exo1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo)$kioskAlt may be a better fit.$savingsNote$archiveCaveat$sizeCaveat$exoCaveat"
                } else {
                    "Exchange Plan 1$kioskAlt may be a better fit.$savingsNote$archiveCaveat$sizeCaveat$exoCaveat"
                }
            }
            # Task 6 (check 3): an inapplicable question must not demote Confidence either --
            # $archiveQuestionOpen130/$sizeQuestionOpen130 already read false once determined,
            # and the EXO-unverified leg only applies to the genuinely unmeasured population.
            if ($exo1PriceKnown130 -and -not $archiveCapacityUnknown130) {
                $lsaConfidence = if ($sizeQuestionOpen130 -or $archiveCapacityUnknown130 -or -not ($exoDataVerified130 -or $holdAnswered130)) { 'Review' } else { 'Medium' }
            }
        }

        # WHETHER THE CARD STILL HAS A FIGURE OF ITS OWN TO POINT AT, captured before the
        # contradiction zeroing below. Only its sign is read, never its value. On the
        # contradicted path the card still shows this amount as comparison-only prose, so the
        # claim note may say "the figure above" even though the booked figure ends at 0.
        # It is NOT always the number on the card: the hedge arms (unmeasured archive,
        # unverified Exchange data, unpriced target) zero $lsaSavings inside the branch while
        # still printing a conditional amount, so this reads 0 there. That is harmless for the
        # claim note because those arms take one of the two endings that promise no figure --
        # but it is the reason this is not called "the quoted amount", and the reason the
        # opposite-route note below keys its ending on the arithmetic instead of on this value.
        #
        # The BF-065 divergence tail reads it from the other side: 0 here means this card has no
        # figure of its own left to point at, so the tail's reason sentence stands down (the card
        # already carries its own cause) and its short factual form is appended instead. That is
        # a WIDER set than the hedge arms -- any arm whose gross is fully netted by an unrelated
        # prior claim lands here too. Keep the capture BEFORE the contradiction zeroing: moving it
        # after would read 0 on a contradicted card too, and that path is excluded by its own term.
        [decimal]$lsaQuoted130 = $lsaSavings

        # SIG-13 / ruling 5 (see the hoisted evidence-list block above the target branches):
        # measured non-email activity zeroes the whole-stack figure -- the $savingsNote
        # forks above already rendered it as comparison-only conditional prose -- and the
        # note below names the contradicting counters. ONE zeroing site for both target
        # branches, placed AFTER them so neither branch can rebuild $lsaSavings past it;
        # the EXO-unverified arm reaches here already at 0, where zeroing is a no-op.
        $lsaWorkloadNote = ""
        if ($lsaActivityContradicts) {
            $lsaSavings = 0
            # "beyond email", not "in the period": the Cloud PC hours and Power BI events come from
            # their own reports' windows, not the M365 reporting period the workload counters use.
            $lsaWorkloadNote = if ($lsaOtherWork.Count -eq 0) { " $($lsaCopilotUse.Sentence) No savings are booked here -- review what the account actually needs before considering an Exchange-only plan." } else { " This account also shows activity beyond email ($($lsaOtherWork -join ', ')). A working user, not just a background integration, may be behind the legacy-protocol pattern. That activity contradicts the Exchange-only premise, so no savings are booked here -- review what the account actually needs before considering an Exchange-only plan." }
            $lsaConfidence = 'Review'
        }

        # GUEST_REVIEW: the money, and the reason where the voice above did not give it (see
        # $lsaGuestReviewClaimed130 at the top). The two booking arms quote the figure as comparison
        # prose and name the guest review in that same sentence -- exactly when the card still has a
        # figure of its own and no contradiction took the voice first. Every other arm already states
        # its own cause for the zero (a hedge, the contradiction, claims covering the difference), so
        # the guest review is added there as a FACT: a second cause for one EUR 0 is the one-card,
        # two-reasons defect. ONE zeroing site, after both branches, like the contradiction's.
        $lsaGuestNote130 = ""
        if ($lsaGuestReviewClaimed130) {
            $lsaSavings = 0
            $lsaConfidence = 'Review'
            if (-not ($lsaQuoted130 -gt 0 -and -not $lsaActivityContradicts)) {
                $lsaGuestNote130 = " A separate guest account review already puts this account's licenses forward, so the two are alternatives rather than additions."
            }
        }

        # The DLP right (see $lsaDlpGate130 at the top): one zeroing site, after both branches.
        if ($lsaDlpGate130.Blocked) {
            $lsaSavings = 0
            $lsaConfidence = 'Review'
        }

        # Batch 2 (co-held disclosure): $lsaSavings compares the account's ENTIRE stack
        # (ctx.MonthlyCost, every held SKU) against the single Exchange target, while the
        # wording reads as an Exchange-plan swap -- same whole-account-semantics class as
        # 025-NonHumanPremium's RC6 ord-12 disclosure. When more than one priced SKU is
        # held, name them all so the premise is visible; Savings math is deliberately
        # unchanged (a POP3/IMAP-only service account's whole stack IS the finding).
        # Test-SkuIsAssessable (the class rule of 2026-10-12): a tenant-level or Dynamics 365 app licence is priced but is NOT in
        # MonthlyCost, so the sentence below that says the figure compares the account's stack against the Exchange plan must not
        # list it. It is said separately -- held, counted in spend, not assessed, not in this figure.
        $lsaPricedSkus = @($ctx.SkuList | Where-Object { (Test-SkuIsAssessable -Sku $_) -and (Get-SkuMonthlyPrice $_) -gt 0 })
        # A prior claim moved the figure only when there was a positive, priced difference to
        # net. Otherwise both notes below stay byte-identical to before the netting existed.
        $lsaClaimApplies130 = $lsaClaimedAnnual130 -gt 0 -and $lsaGross130 -gt 0 -and $lsaTargetPriced130
        $lsaClaimNote130 = ""
        if ($lsaClaimApplies130) {
            $lsaClaimNames130 = ($lsaClaimedSkus130 | Where-Object { (Test-SkuIsAssessable -Sku $_) -and (Get-SkuMonthlyPrice $_) -gt 0 } | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
            $lsaClaimLead130 = " The $([char]0x20AC)$($lsaClaimedAnnual130.ToString('N2', [cultureinfo]::InvariantCulture))/yr for $lsaClaimNames130 is already put forward by a separate assessment"
            # Three endings, one per reason the card can be showing what it shows. "In the figure
            # above" is only said when there IS a figure above; when these claims alone cover the
            # whole difference the card says so; and when 120's delta is what takes the rest, the
            # right-sizing sentence below owns that half of the explanation.
            $lsaClaimNote130 = if ($lsaQuoted130 -gt 0) {
                "$lsaClaimLead130, so it is not counted again in the figure above."
            } elseif ($lsaGross130 -le $lsaClaimedAnnual130) {
                "$lsaClaimLead130 and covers the whole difference, so no savings are counted here."
            } else {
                "$lsaClaimLead130, so it is not counted again here."
            }
            # "Entire stack" is no longer true once part of it is netted: name only what is counted.
            $lsaPricedSkus = @($lsaPricedSkus | Where-Object { (($_ -replace '[\u200B\uFEFF]', '').Trim()) -notin $lsaClaimedSkus130 })
        }
        # THE OPPOSITE ROUTE, said on the card (see the netting block above): which plan the other
        # assessment removes, that the two are alternatives, and what this figure is. Only when
        # that claim is what moved the figure -- a positive saving remained before it. When other
        # claims had already taken the whole difference, the note above owns the explanation, and a
        # second cause for the same EUR 0 would be the one-card-two-reasons defect. Both endings
        # carry no label the euro badge matches.
        #
        # THE ENDING FOLLOWS THE ARITHMETIC, never the booked figure (round-1 review, 2026-10-02).
        # The hedge arms -- unverified hold state, an archive of unmeasured size -- zero the figure
        # for their OWN reason after quoting the increment as conditional prose ("If clear, would
        # free approximately EUR 187.20/yr"), so keying this on $lsaQuoted130 told such a card that
        # a EUR 42.00 removal "saves at least as much as this route's EUR 229.20/yr": false, and a
        # second cause for a zero the card already explains. The claim note above keys its own
        # "covers the whole difference" ending on the same arithmetic for the same reason.
        $lsaTargetClaimNote130 = ""
        if ($lsaTargetClaimAnnual130 -gt 0 -and $lsaBeforeTarget130 -gt 0 -and $lsaTargetPriced130) {
            $lsaTargetLead130 = " A separate assessment puts forward removing the $(Resolve-SkuFriendlyName $lsaTargetSku) this route keeps ($([char]0x20AC)$($lsaTargetClaimAnnual130.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
            $lsaTargetClaimNote130 = if ($lsaBeforeTarget130 -gt $lsaTargetClaimAnnual130) {
                "$lsaTargetLead130 The two are alternatives: this route saves $([char]0x20AC)$($lsaBeforeTarget130.ToString('N2', [cultureinfo]::InvariantCulture))/yr on its own, so the figure above counts only the part beyond that removal."
            } else {
                "$lsaTargetLead130 The two are alternatives, and that removal saves at least as much as this route's $([char]0x20AC)$($lsaBeforeTarget130.ToString('N2', [cultureinfo]::InvariantCulture))/yr, so no savings are counted here."
            }
        }
        # THE PLAN THE ROUTE KEEPS IS NOT AMONG WHAT IT REMOVES (2026-10-02). When the account
        # already holds the target plan standalone, the figure is the rest of the stack against it,
        # so "all of these are removed" over a list naming that plan was false -- and it now sits
        # right after the opposite-route sentence that says this route keeps it. The count condition
        # still reads the whole priced list, so which cards carry the note does not move; only the
        # names, and "entire" becomes "rest of".
        $lsaKeepsHeldTarget130 = @($lsaPricedSkus | Where-Object { (($_ -replace '[\u200B\uFEFF]', '').Trim()) -eq $lsaTargetSku }).Count -gt 0
        $lsaStackNote = if ($lsaPricedSkus.Count -ge 2) {
            $lsaStackNames = ($lsaPricedSkus | Where-Object { (($_ -replace '[\u200B\uFEFF]', '').Trim()) -ne $lsaTargetSku } | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
            if ($lsaClaimApplies130 -or $lsaKeepsHeldTarget130) {
                " Any savings figure above compares the rest of the account's licensing stack ($lsaStackNames) against the single Exchange plan -- it assumes all of these are removed; retain any of them and the figure shrinks accordingly."
            } else {
                " Any savings figure above compares the account's entire licensing stack ($lsaStackNames) against the single Exchange plan -- it assumes all of these are removed; retain any of them and the figure shrinks accordingly."
            }
        } else { "" }
        # The licence the stack sentence leaves out, said once: held, counted in spend, not assessed, not in this figure.
        $lsaStackNote += Get-UnassessedLicenceClause -Ctx $ctx -PriorResults $priorResults

        # CA/MDO compliance note (fold-in discovered during RC7 ordinal 70's 205-ExchangeKiosk
        # fix -- an identical entitlement-blind-spot bug lives here): neither the SOURCE sku
        # (standalone Exchange Plan 1) nor the downgrade targets (Plan 2/Kiosk) include Entra
        # P1 or MDO P1 -- this is a PRE-EXISTING gap, not something this scenario's advice
        # creates. It also only applies when no OTHER held SKU already supplies the
        # entitlement (e.g. an EMS co-hold bundles Entra P1 separately) -- same
        # $_hasEntraP1Plus/$_hasMdoP1Plus idiom used by 030/040/125/205.
        $_hasEntraP1Plus = $ctx.Capabilities -and $ctx.Capabilities.ContainsKey('EntraIdTier') -and ($ctx.Capabilities['EntraIdTier'] -in @('P1','P2'))
        $_hasMdoP1Plus   = $ctx.Capabilities -and (($ctx.Capabilities['MdoP1'] -eq $true) -or ($ctx.Capabilities['MdoP2'] -eq $true))
        $lsaCompNote = ""
        $lsaNeedsP1 = ($ctx.CaPolicies -and $ctx.CaPolicies -ne '' -and -not $_hasEntraP1Plus)
        $lsaNeedsMdo = ($ctx.MdoCoverageNonBuiltIn -and -not $_hasMdoP1Plus)
        if ($lsaNeedsP1 -or $lsaNeedsMdo) {
            $compParts = @()
            if ($lsaNeedsP1) {
                $caCount = (Get-LoaCaEvidenceView $ctx).General.Count
                $p1Price = Get-SkuMonthlyPrice "AAD_PREMIUM"
                $compParts += if ($caCount) { "Entra P1 ($([char]0x20AC)$($p1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) for $caCount CA $(if ($caCount -eq 1) { 'policy' } else { 'policies' })" } else { 'a provisional Entra ID P1 allowance' }
            }
            if ($lsaNeedsMdo) {
                # BuiltInProtection is Microsoft's free automatic preset applied to every
                # mailbox -- excluded so it doesn't inflate the justification for an MDO P1
                # add-on (mirrors the same exclusion in 010/028/030/040/110/135/205/271).
                $mdoCount = @($ctx.MdoPolicyCoverage -split ';' | Where-Object { $_.Trim() -and $_.Trim() -ne 'BuiltInProtection' }).Count
                $mdoPrice = Get-SkuMonthlyPrice "ATP_ENTERPRISE"
                $compParts += "MDO P1 ($([char]0x20AC)$($mdoPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) for $mdoCount Defender $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })"
            }
            # Split (S6 verify round, finding 4 -- 205's twin): two sentences, pinned wording kept.
            $lsaCompNote = " Neither Exchange Plan 1 nor the downgrade targets above include $($compParts -join ' and '). This is a pre-existing gap the advice above does not change -- consider adding the missing license(s) or excluding the account from that policy scope."
        }

        # Owner ruling (2026-10-03): the forwarding card and this one now count together (135 books
        # what this card leaves of the whole licence, at Review), so on a mailbox that forwards all
        # its mail externally this card names the further step too. Factual and conditional: it
        # promises no other card (135 also needs low mail or dormancy) and books nothing here. Not on
        # a working user: activity beyond email argues against replacing the account at all.
        $lsaForwardNote130 = if (-not $lsaActivityContradicts -and
                                -not [string]::IsNullOrWhiteSpace([string]$ctx.ForwardingTarget) -and
                                $ctx.ForwardingIsExternal -and -not $ctx.DeliverAndForward) {
            # Qualified, not absent, on a held mailbox (the SIG-10 rule; 135 carries the full hold note).
            $lsaFwdHold130 = if ($ctx.IsLitigationHold) { " Its $((Get-LoaHoldWording -Ctx $ctx).Noun) needs review first, since converting removes the mailbox." } else { "" }
            # "the Exchange plan this route would keep", not "this Exchange plan": on the arms that keep
            # the stack pending a check, the nearest plan named is conditional (polish, PR #334 review).
            " This mailbox also forwards all its mail to an external address; if its legacy-protocol access can be retired, a free Mail Contact could replace even the Exchange plan this route would keep.$lsaFwdHold130"
        } else { "" }

        # The lead rests on the email apps usage report. Where the Microsoft 365 Apps usage report
        # names Outlook on the web for the same account, the two disagree on OWA, so the lead says
        # which report it reads instead of denying OWA outright (OWA is email, so it changes nothing
        # this card proposes; polish, PR #334 review).
        $lsaLead130 = if (@($ctx.WebApps) -contains 'Outlook') {
            "Email activity via legacy protocols only ($legacyProtos) in the email apps usage report -- no Outlook Desktop or Mobile used there, though the Microsoft 365 Apps usage report shows Outlook on the web."
        } else {
            "Email activity via legacy protocols only ($legacyProtos) -- no Outlook Desktop, OWA, or Mobile used."
        }

        $lsaLegacyNote130 = " Note: legacy protocols are historically paired with basic authentication; since Basic Auth for POP3/IMAP4 is permanently retired in Exchange Online (and SMTP AUTH's Basic Auth is separately retiring), verify this client authenticates via OAuth -- Microsoft recommends blocking legacy authentication via Conditional Access as a safeguard."
        # Audit finding 32: this route takes every license away and leaves one Exchange plan, so it ends a telephone service. Asked
        # for the account itself and not only beside a held 090. The protocol observation stays; the target, the figure and the
        # advice that rests on them do not.
        $phoneGate130 = Get-LoaTeamsPhoneGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($ctx.SkuList) -TargetSkus @($lsaTargetSku)
        # A recorded call contradicts a mail-only account, whatever the gate's state: without a voice license it answers None. No
        # card then, as in 090, 091, 125, 135 and 256 (owner, 2026-12-30).
        if ($phoneGate130.CallsRecorded) { return $null }
        if ($phoneGate130.Blocked) {
            $phoneRec130 = [Recommendation]::new()
            $phoneRec130.Text = "$lsaLead130 Replacing the licenses of this account with an Exchange plan is not proposed while the telephone service is open.$($phoneGate130.Note)$($lsaDlpGate130.Note)$lsaLegacyNote130"
            Set-LoaTeamsPhoneHold -Rec $phoneRec130 -RemovedSkus @($ctx.SkuList)
            if ($lsaDlpGate130.Blocked) { $phoneRec130.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($ctx.SkuList) }
            return $phoneRec130
        }
        if ($phoneGate130.State -eq 'Quiet') { $lsaConfidence = 'Review' }

        $rec = [Recommendation]::new()
        # RC7 ordinal 45: Basic Auth for POP3/IMAP4/SMTP AUTH-via-legacy-clients was
        # permanently retired in Exchange Online (Learn: "Deprecation of Basic authentication
        # in Exchange Online" -- OAuth 2.0 support for POP/IMAP/SMTP AUTH shipped in 2020, and
        # Basic auth for POP/IMAP was disabled tenant-wide by late 2022/early 2023). So any
        # POP3/IMAP4 traffic observed in a 2026 audit is necessarily already using modern
        # OAuth, which DOES support CA/MFA -- the protocol itself, not its authentication
        # method, is what's "legacy" here. SMTP AUTH's own Basic-Auth retirement is on a
        # separate, still-in-progress Microsoft timeline, so no retirement date is claimed for
        # it -- OAuth-based SMTP AUTH remains a real, current channel regardless.
        $rec.Text = "$lsaLead130 $targetNote$($lsaDlpGate130.Note)$lsaClaimNote130$lsaTargetClaimNote130$lsaGuestNote130$lsaStackNote$lsaWorkloadNote$lsaForwardNote130$(if (-not $lsaDlpGate130.Blocked) { $phoneGate130.Note })$lsaLegacyNote130$lsaCompNote"
        # NOTE: zero MUST be [decimal] -- a bare int 0 lets the .NET binder pick
        # Math.Max(int, int) and silently truncate the decimal result to a whole euro.
        $rec.Savings = [math]::Max([decimal]0, $lsaSavings); $rec.Confidence = $lsaConfidence; $rec.Tier = 2
        # The second key names the suites held back: 260 and 271 read it, so neither proposes the move instead.
        if ($lsaDlpGate130.Blocked) { $rec.Metadata['RemediationIneligible'] = $true; $rec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($ctx.SkuList) }

        # BF-065 zero-and-demote (see the $lsaExoRightsizeClaimed comment above for why this
        # is a demotion and not a suppression). Applied AFTER the Savings/Confidence
        # assignment above so it wins regardless of which branch built the card, and worded
        # to state what this assessment still contributes rather than implying it was wrong.
        # Sentence starts with a capital: both dashboards split prose into bullets on
        # (?<=[.!?])\s+(?=[A-Z0-9]), so a lowercase-initial sentence is silently glued onto
        # the previous bullet (the PR #107 class).
        #
        # `-not $lsaActivityContradicts` (ruling-5 review round): on the contradicted path
        # the figure is ALREADY 0 with the workload note stating the true cause, so this
        # block's residual math is trivially Max(0, 0 - claimed) = 0 and its else wording
        # ("the two describe one change") would assert a FALSE cause -- the zero came from
        # the contradiction, not from 120 having claimed the same move. Both wordings tell
        # the deference story, so the whole block stands down and the elseif below keeps
        # the prior-claim fact visible with a clause that stays true on that path (120's
        # own card on the same row states its booked Plan 1 move, but cannot state the
        # overlap with THIS card's comparison figure -- only this side knows both).
        if ($lsaExoRightsizeClaimed -and $lsaArchiveTargetDiverges -and -not $lsaActivityContradicts) {
            $rec.Savings = 0
            $rec.Confidence = 'Review'
            # ONE CARD, ONE REASON (owner ruling, 2026-09-21), BUT NEVER ONE CARD, NO DISCLOSURE.
            # The long sentence ends in "so no additional savings are booked here" -- a CAUSE for
            # the zero. On a card that already booked 0 and already said why, appending it put TWO
            # unrelated true causes for one EUR 0, three bullets apart after the dashboards split
            # the prose. So the CAUSE is gated on whether this card still has a figure of its own
            # ($lsaQuoted130), and the card that has none gets the FACT instead: what the other
            # assessment proposes, and that the two do not add up. A fact is not a second cause,
            # and dropping it outright was an information-loss defect of the class this file's
            # architecture note warns about -- every euro right, the card quietly poorer (review
            # round 1: the adversarial pass and the second-model pass both landed on it).
            #
            # WHICH ARMS ARE THE ZERO-QUOTE ONES: the three Plan-1 hedges (unmeasured archive,
            # unpriced Plan 1 target, unverified Exchange data) zero $lsaSavings inside the branch
            # before the capture -- AND SO DOES ANY ARM WHOSE GROSS IS FULLY NETTED BY AN
            # UNRELATED PRIOR CLAIM, on the confident Plan-1 arm and the blocked Plan-2 reroute
            # alike (measured, review round 1: a Plan 1 + Entra P1 seat with a prior claiming the
            # Entra P1 renders the claim note's "covers the whole difference" and nothing else).
            # An earlier version of this comment claimed the three hedges were the only ones; they
            # are not, which is exactly why the gate is keyed on the figure rather than on a list
            # of branch flags.
            #
            # THE ZEROING AND THE DEMOTION ARE NOT GATED, deliberately: they are what this block
            # is FOR on the arms that still carry a figure, and where the quote is already 0 they
            # are no-ops the branch already performed -- so no figure and no Confidence can move
            # with the wording. That is also why the gate sits inside the branch and not in its
            # condition: falling through would reach the $lsaSameMoveAs120 arms, which are false
            # whenever this one is true today, and making the money depend on that would be
            # exactly the cross-file dependency the flags above are written to avoid.
            #
            # THE SHORT FORM SAYS NOTHING ABOUT THE ZERO, on purpose. It does not say "so no
            # savings are booked", because that is the cause the arm above already owns. It names
            # 120's target (always Plan 1) and the add-on 120 keeps, and it warns that this card's
            # route removes it, so a reader cannot add the two cards' figures. Both sentences
            # start with a capital: the dashboards split on (?<=[.!?])\s+(?=[A-Z0-9]), so a
            # lowercase-initial sentence is silently glued onto the previous bullet.
            #
            # IT NAMES THIS CARD'S ROUTE RATHER THAN POINTING AT THE CARD (review round 3). It
            # first read "The single-plan option above would remove that add-on", and on the
            # unmeasured-archive arm there IS no option above: that arm says to retain the current
            # stack pending verification and shows its Plan 1 figure as a conditional comparison
            # only. Two reviewers read the pointer as resolving to this card's one-SKU target on
            # every arm and two read it as pointing at something withheld -- which is reason
            # enough to stop depending on a referent. The whole-stack phrasing is true wherever
            # the sentence can render: proposing Plan 1, rerouted to Plan 2, or proposing nothing
            # at all, this scenario's route is always the whole stack for one Exchange plan.
            #
            # BESIDE A BOOKED GUEST REVIEW THE FACT FORM, always: the guest review is then the cause
            # the card already gives for its zero, so this sentence must not add a second one.
            if ($lsaQuoted130 -gt 0 -and -not $lsaGuestReviewClaimed130) {
                $rec.Text += " A separate Exchange right-sizing assessment preserves the enabled Exchange Online Archiving add-on beside Plan 1. This whole-stack alternative removes that provider and does not establish the same retained archive coverage or the same target, so no additional savings are booked here; this assessment still records the legacy-protocol exposure."
            } else {
                $rec.Text += " A separate assessment on this account already proposes Exchange Plan 1 while keeping the Exchange Online Archiving add-on. Replacing this account's whole licensing stack with a single Exchange plan would remove that add-on, so the two are alternatives rather than additions."
            }
        } elseif ($lsaSameMoveAs120 -and -not $lsaActivityContradicts -and -not $lsaGuestReviewClaimed130 -and -not $lsaDlpGate130.Blocked) {
            # RESIDUAL, not a flat zero (cubic PR #165). $lsaSavings compares the account's
            # WHOLE stack against the single Exchange target, while 120 books only the Plan 2
            # -> Plan 1 delta. On a standalone Plan 2 seat the two are the same number and the
            # residual is exactly 0 (measured: EUR 40.80 each), which is the shape this guard
            # was built for. But a legacy-protocol account can also hold priced SKUs that do
            # not bundle Exchange -- 120's own $noSuiteWithExo gate admits every add-on with
            # no suiteIncludes entry -- and there a flat zero silently discarded the part of
            # the figure 120 never claimed, understating the row.
            #
            # THE ARITHMETIC NOW HAPPENS EARLIER, inside $lsaNetClaims130, together with the other
            # prior claims -- 120's booked figure is subtracted before any sentence quotes the
            # amount. It used to be subtracted right here, after $rec.Text was built, so a card
            # whose remainder landed on zero still carried "Potential savings: EUR X" above a zero
            # badge. This block now only explains the result it finds.
            $lsaResidual = [decimal]$rec.Savings
            $rec.Confidence = 'Review'
            # Two wordings, because "the two describe one change" is only TRUE when nothing is
            # left over. Sentences start with a capital: both dashboards split prose into
            # bullets on (?<=[.!?])\s+(?=[A-Z0-9]), so a lowercase-initial sentence is silently
            # glued onto the previous bullet (the PR #107 class).
            if ($lsaResidual -gt 0) {
                $rec.Text += " A separate Exchange right-sizing assessment already carries this license's move to Exchange Online Plan 1, so that move is not counted twice -- the $([char]0x20AC)$($lsaResidual.ToString('N2', [cultureinfo]::InvariantCulture))/yr above is the other licensing on this account, and this assessment covers the legacy-protocol exposure that the other does not."
            } else {
                $rec.Text += " A separate Exchange right-sizing assessment already carries this license's move to Exchange Online Plan 1, so no savings are counted here -- the two describe one change, and this assessment covers the legacy-protocol exposure that the other does not."
            }
        } elseif ($lsaSameMoveAs120) {
            # Combined path (claim + contradiction, or claim + a booked guest review): savings
            # are already 0 and the workload note or the guest-review sentence explains why; one
            # clause keeps the prior-claim fact visible so a reader cannot mentally ADD this
            # card's comparison figure to 120's booked delta -- part of it is the same euros
            # ($lsaExoNets130 leaves that delta inside the figure on both paths). No residual math
            # and no Confidence write: both are already where ruling 5 or the stand-down put them.
            #
            # DIVERGES IS EXCLUDED, and that gate is the whole point of the sentence. It says
            # part of the comparison figure is already claimed by the right-sizing card, which
            # is only true when the two describe the same move. On the diverging path they do
            # not: 120 keeps the Exchange Online Archiving add-on beside Plan 1 while this
            # whole-stack route removes it, so the figures share nothing and the sentence was
            # simply false. Reachable as diverges AND contradiction together, which the first
            # branch's own `-not $lsaActivityContradicts` lets fall through to here. The money
            # was never wrong (0 on every one of these paths) -- only the sentence, which is
            # why nothing caught it: it predates this PR, byte-identical on master.
            $rec.Text += " A separate Exchange right-sizing assessment also carries this license's move to Exchange Online Plan 1, so part of the comparison figure above is already claimed there."
        }
        # A positive whole-stack card identifies every held SKU its proposed whole-stack
        # replacement intends to remove, not only independently priced components. That
        # ownership scope lets later component scenarios avoid rebooking an add-on; residual
        # Savings can exclude a prior claim, so it must not be read as per-component pricing.
        if ($rec.Savings -gt 0) {
            $rec.Metadata['WholeStackRemovedSkus'] = [string[]]@($ctx.SkuList)
            $rec.Metadata['ExchangeTargetSkus'] = [string[]]@($lsaTargetSku)
        }
        return $rec
    }
}
