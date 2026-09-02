# 176-PowerBiActivityRightsize.ps1 - Power BI Pro right-sizing from the activity log
#
# 175 and 240 answer the Power BI question from SKU data alone: they can see that a Pro
# licence overlaps a PPU or an E5 bundle, but they cannot see what the person actually does
# in Power BI, so 175 Path 1 can only say "review this user's role". This scenario answers
# that question from evidence: modules/PbiActivityCollection.psm1 pulls the Power BI Admin
# activity events, classifies each user as Author / Viewer / Unknown / None, and this file
# turns that classification into a licence finding.
#
# Microsoft's rule (Learn, service-premium-what-is, verified 2026-09-01): a FREE user may
# consume content only from a workspace backed by Premium P* or Fabric F64+ capacity. So a
# view-only user whose entire view set sits on such capacity is a Pro reclaim candidate,
# while an author -- or a viewer who touches one shared/Pro/PPU/trial/small-F workspace --
# is not. Free consumption also needs the report's SEMANTIC MODEL on that capacity, which
# the activity log does not report, so PBI_VIEWER_FREE is Confidence Medium and names the
# condition on the card rather than claiming it was checked.
#
# Boundary with the two siblings, all three keyed on the same POWER_BI_PRO euros:
#   - 240 (Priority 240) owns a Pro held next to an E5-family suite that already bundles it.
#     That claim is stronger (High, SKU-provable), so this file stands down on those seats.
#   - 175 owns every PPU question. v1 never offers the free licence to a PPU holder.
#   - 095's zero-activity shelfware claim is SKU-precise and stands ahead of this one.
#
# Window: the activity log holds 28 days and the API judges that boundary when a request
# arrives, so the collector requests 27 -- one full day inside it. That is far shorter than
# the rest of the audit's reporting period, which is why a measured zero here is Review and
# never High, and why the card always prints the REAL collected window
# (tenant.PbiActivityWindowDays) -- printing "the last 90 days" over 27 days of evidence is
# the misread the clamp exists to prevent.
#
# Money contract: PBI_VIEWER_FREE and PBI_SHELFWARE on a COMPLETE log book Pro's annual list
# price. NEITHER books anything on a TRUNCATED log -- presence survives partial pages,
# absence does not, and BOTH verdicts are absence claims. Shelfware is the obvious one (no
# events at all), but a viewer verdict is an absence claim twice over: zero AUTHOR operations
# and zero workspaces outside qualifying capacity, both asserted over the pages that happened
# to be read. An unread page can carry the EditReport, or the view on shared capacity, that
# reverses the answer. PBI_VIEWER_BLOCKED books 0 either way (the "buy capacity, then free
# them" opportunity is a tenant-level summary row, not a per-user reclaim). FlaggedSkus is
# stamped only where money is booked, so a zero card can never suppress another scenario's
# claim (160:209 rule).
@{
    # Category is deliberately DISTINCT from 175's 'Power BI Review' and 240's 'Power BI Pro
    # Overlap' (the 105/106 precedent): Get-PrimaryCategory rollups -- heatmap tile, Excel
    # pivot, SummaryXLS -- must not conflate SKU overlap with activity-based right-sizing.
    Tag = 'PBI_SHELFWARE'; Category = 'Power BI Activity Review'; Tier = 2; Confidence = 'Review'; Priority = 176
    DependsOn = @('PbiActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer when 010 has claimed this account for license REMOVAL (DISABLED_ACCOUNT /
        # DISABLED_ACCOUNT_REVIEW / DISABLED_SHARED_MAILBOX / INACTIVE_HOLD) -- a redundant
        # add-on rec would contradict it and double-claim savings. NOT suppressed for
        # SHARED_MAILBOX_HOLD: a disabled shared mailbox kept licensed for a hold still
        # benefits from removing a redundant add-on (the base license stays).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Defer to 050-NoActivity (Priority 50): a user already flagged for FULL license
        # removal (zero workload activity) must not also get a partial Pro-removal rec.
        if ($priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC')) { return $null }
        # 030-NeverSignedIn emits ONBOARDING_WATCH (savings 0, Priority 9999) INSTEAD OF
        # NEVER_SIGNED_IN for a 30-59-day-old account, and Test-FullCostRemovalClaimed does
        # not cover that tag -- so without this line a 35-day-old account that has never
        # signed in would book a full Pro reclaim under a savings-0 watch primary. Blanket
        # ContainsKey, matching the same guard's shape at 095:29.
        if ($priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }
        # A full-cost Tier-1 removal (030/040) already claims the whole AnnualCost, Pro's
        # euros included (review 2026-07 S5) -- see Test-FullCostRemovalClaimed's docstring.
        if (Test-FullCostRemovalClaimed $priorResults) { return $null }

        # Standalone Power BI Pro is the only licence this scenario right-sizes.
        $hasPbiPro = @($ctx.SkuList | Where-Object { $_ -eq 'POWER_BI_PRO' }).Count -gt 0
        if (-not $hasPbiPro) { return $null }

        # PPU co-hold: 175 owns every Premium Per User question, and v1 never offers the free
        # licence to a PPU holder (PPU workspaces require PPU for ALL their consumers, so
        # "drop to Free" is the one answer that is certainly wrong there). PPU String ID per
        # Learn is PBI_PREMIUM_PER_USER; the legacy repo literal is kept for compatibility.
        $ppuLiterals = @('POWER_BI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER')
        if (@($ctx.SkuList | Where-Object { $_ -in $ppuLiterals }).Count -gt 0) { return $null }

        # E5-family co-hold: 240-PowerBIProWaste (Priority 240) claims exactly these euros at
        # Confidence High on SKU evidence alone -- same seat, same SKU, stronger claim -- so
        # this file stands down rather than emitting a second card for the same licence.
        # Property-guarded: an absent list reads as empty and suppresses nobody.
        $pbiProSuites = @()
        if ($tenant -and $tenant.ContainsKey('SkuData') -and $tenant.SkuData -and $tenant.SkuData.ContainsKey('PbiProBearingSuites')) {
            $pbiProSuites = @($tenant.SkuData.PbiProBearingSuites)
        }
        if ($pbiProSuites.Count -gt 0 -and @($ctx.SkuList | Where-Object { $_ -in $pbiProSuites }).Count -gt 0) { return $null }

        # Single-claimant rule for the standalone Pro's euros, SKU-precise (240:48 idiom):
        # 070 DUPLICATE/DUPLICATE_REVIEW, 095 INACTIVE_ADDON, 175 PBI_OVERLAP, 026
        # NON_HUMAN_ADDON and 025 NON_HUMAN_PREMIUM all stamp POWER_BI_PRO when they claim it.
        if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW', 'INACTIVE_ADDON', 'PBI_OVERLAP', 'NON_HUMAN_ADDON', 'NON_HUMAN_PREMIUM') -Sku 'POWER_BI_PRO') { return $null }

        # Non-human accounts: 026-NonHumanAddon owns a user-interactive add-on on a shared /
        # room / equipment / phone-resource account, and its whole-cost reclaim is the right
        # answer there. An activity-log role verdict is meaningless for an identity nobody
        # signs into interactively.
        if ($ctx.IsRoomOrEquipment -or $ctx.IsPhoneResource -or $ctx.IsSharedMailbox) { return $null }

        # -- tenant-side evidence, every read property-guarded ---------------------------
        # The REAL collected window, never the -ReportPeriod token (106's PstnWindowDays
        # idiom): activityevents retains 28 days and the collector stays one day inside
        # that boundary, so a D90 run still saw 27.
        $days = 27
        if ($null -ne $tenant -and $tenant.ContainsKey('PbiActivityWindowDays')) {
            $parsedDays = 0
            if ([int]::TryParse("$($tenant.PbiActivityWindowDays)", [ref]$parsedDays) -and $parsedDays -ge 1) {
                $days = $parsedDays
            }
        }

        # Completeness is a POSITIVE test: an absent key is unmeasured, and unmeasured
        # completeness must never book money (absence of use cannot be proved from a
        # truncated -- or unknown -- page set). The orchestrator always sets this key, so the
        # absent state is a fixture / partial-context shape, and it fails closed.
        $complete = $null -ne $tenant -and $tenant.ContainsKey('PbiActivityComplete') -and ($tenant.PbiActivityComplete -eq $true)

        # How much of that window was actually read. Only consulted when $complete is false:
        # a truncated card that says "in the last 27 days of the activity log" asserts a full
        # window and then retracts it two sentences later, so the lead names what was read
        # instead. Property-guarded, default 0 -- an absent key means the collector never
        # reported it, and 0 renders the weakest (fewest-days-read) wording.
        $daysRead = 0
        if ($null -ne $tenant -and $tenant.ContainsKey('PbiActivityDaysRead')) {
            $parsedRead = 0
            if ([int]::TryParse("$($tenant.PbiActivityDaysRead)", [ref]$parsedRead) -and $parsedRead -ge 0) {
                $daysRead = $parsedRead
            }
        }
        # "read before ..." rather than "that were read before ...": Get-LoaCountPhrase
        # returns "1 day" for a count of one, and a relative clause would then have to agree
        # with it ("that WAS read"). The participle sidesteps the agreement entirely.
        $readPhrase = "the $(Get-LoaCountPhrase -Count $daysRead -Singular 'day' -Plural 'days') of the Power BI activity log read before the collection was cut short"

        # Profile keyed by UPN. The collector builds an OrdinalIgnoreCase hashtable, so no
        # case folding here. Named $pbiProfile, never $profile: $PROFILE is an automatic
        # variable and assigning it inside a scenario would be a live-session side effect.
        $pbiProfile = $null
        if ($null -ne $tenant -and $tenant.ContainsKey('PbiActivityProfile') -and $tenant.PbiActivityProfile -and
            $tenant.PbiActivityProfile.ContainsKey($ctx.UPN)) {
            $pbiProfile = $tenant.PbiActivityProfile[$ctx.UPN]
        }

        $wsMap = @{}
        if ($null -ne $tenant -and $tenant.ContainsKey('PbiWorkspaceMap') -and $tenant.PbiWorkspaceMap) { $wsMap = $tenant.PbiWorkspaceMap }

        $proMonthly = Get-SkuMonthlyPrice 'POWER_BI_PRO'
        $proAnnual = [math]::Round($proMonthly * 12, 2)
        $priced = $proMonthly -gt 0
        $eur = [char]0x20AC
        # Unpriced target convention (106/232/026): name the gap, book nothing, and never
        # print a EUR 0.00 that reads as a measured zero-cost licence.
        $unpricedNote = " Power BI Pro is not in the current price list, so no saving is quoted."
        $bookNote = " Potential annual savings: $eur$($proAnnual.ToString('N2'))."
        $costNote = " Annual cost: $eur$($proAnnual.ToString('N2'))."

        # Group-based licensing: removing the licence from the USER is undone at the next
        # group sync, so the card names the group that actually holds the assignment.
        $groupNote = ''
        if ($ctx.LicenseAssignmentPath -in @('Group', 'Both') -and -not [string]::IsNullOrWhiteSpace($ctx.LicenseGroups)) {
            $groupNote = " The license is assigned through the group(s) $($ctx.LicenseGroups); change the group membership, not the user."
        }

        # A truncated log is an evidence gap in BOTH the directions this scenario reads, and
        # the two need different words. For the no-events branch it is absence of use that
        # cannot be proved. For a viewer verdict it is the VERDICT itself: an unread page can
        # carry an authoring operation, or a view on non-qualifying capacity, either of which
        # reverses the answer -- so the card must not keep asserting the role and the
        # workspace set it could not finish checking. The verify sentence is shared.
        $truncAbsence = " The activity log for this run was truncated, so absence of use cannot be confirmed."
        $truncVerdict = " The activity log for this run was truncated, so the view-only role and the workspace set could not be confirmed."
        $truncVerify = " Consider verifying in the Power BI admin usage metrics before acting."

        $eventCount = 0
        if ($null -ne $pbiProfile -and $pbiProfile.ContainsKey('EventCount') -and $null -ne $pbiProfile['EventCount']) {
            $eventCount = [int]$pbiProfile['EventCount']
        }

        # -- branch 1: no events at all in the collected window ---------------------------
        if ($null -eq $pbiProfile -or $eventCount -le 0) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'PBI_SHELFWARE'; $rec.Tier = 2; $rec.Confidence = 'Review'
            $holdsNote = " The account holds a standalone Power BI Pro license."
            if ($complete) {
                $lead = "No Power BI activity was recorded for this account in the last $days days of the Power BI activity log.$holdsNote"
            }
            elseif ($daysRead -gt 0) {
                $lead = "No Power BI activity was recorded for this account in $readPhrase.$holdsNote"
            }
            else {
                # Not one whole date drained its pages, so there is no day count that would be
                # true -- the card says what happened instead of quoting a zero.
                $lead = "The Power BI activity log collection was cut short before a full day was read, and no events had been recorded for this account in what was read.$holdsNote"
            }
            if ($complete -and $priced) {
                $rec.Text = "$lead Consider whether the license is still needed.$groupNote$bookNote"
                $rec.Savings = $proAnnual
                $rec.Metadata = @{ FlaggedSkus = [string[]]@('POWER_BI_PRO') }
            }
            elseif ($complete) {
                $rec.Text = "$lead Consider whether the license is still needed.$groupNote$unpricedNote"
                $rec.Savings = 0
            }
            else {
                # Truncated log: presence would still be trustworthy, absence is not. The card
                # stays visible (the seat is a real candidate) but books nothing and says why.
                $tail = if ($priced) { $costNote } else { $unpricedNote }
                $rec.Text = "$lead$truncAbsence$truncVerify$groupNote$tail"
                $rec.Savings = 0
            }
            return $rec
        }

        $role = ''
        if ($pbiProfile.ContainsKey('Role') -and $null -ne $pbiProfile['Role']) { $role = "$($pbiProfile['Role'])" }

        # -- branch 2: authors keep Pro, silently -----------------------------------------
        # An author publishes, shares or edits, all of which require Pro (or capacity-backed
        # authoring rights) -- there is no right-size to propose and no money to book, so the
        # correct output is no card at all rather than a savings-0 "keep it" note.
        if ($role -eq 'Author') { return $null }

        # -- branch 3: viewers ------------------------------------------------------------
        if ($role -eq 'Viewer') {
            # -UserProfile, not -Profile: the collector renamed the parameter so it cannot
            # shadow PowerShell's automatic $PROFILE inside its own body.
            $e = Resolve-PbiViewerEligibility -UserProfile $pbiProfile -WorkspaceMap $wsMap
            $viewerOps = @()
            if ($pbiProfile.ContainsKey('ViewerOps') -and $null -ne $pbiProfile['ViewerOps']) {
                $viewerOps = @($pbiProfile['ViewerOps']) | Sort-Object
            }
            $opsText = if ($viewerOps.Count -gt 0) { " ($($viewerOps -join ', '))" } else { '' }
            if ($complete) {
                $lead = "In the last $days days of the Power BI activity log this account only viewed content$opsText."
            }
            elseif ($daysRead -gt 0) {
                $lead = "In $readPhrase this account only viewed content$opsText."
            }
            else {
                # Events exist (this branch requires them) but no whole date completed, so the
                # honest scope is "what was read", never a day count.
                $lead = "The Power BI activity log collection was cut short before a full day was read. In what was read, this account only viewed content$opsText."
            }

            $rec = [Recommendation]::new()
            $rec.Tier = 2
            if ($e.CanUseFree) {
                $rec.Tag = 'PBI_VIEWER_FREE'
                # The tag stays PBI_VIEWER_FREE on a truncated log: the seat is a real
                # candidate and belongs on the same tile, it just carries no figure yet.
                $wsCount = [int]$e.QualifyingWorkspaceCount
                # Count-aware, so a single workspace never renders as "All 1 viewed
                # workspace(s)" (Get-LoaCountPhrase, PR-A) -- and at one workspace the number
                # itself carries nothing, so the sentence names it instead of counting it.
                $capacity = if ($wsCount -eq 1) {
                    " The viewed workspace is on Fabric F64 or higher, or on Premium P capacity, where view-only users do not need Power BI Pro."
                } else {
                    " All $(Get-LoaCountPhrase -Count $wsCount -Singular 'viewed workspace') are on Fabric F64 or higher, or on Premium P capacity, where view-only users do not need Power BI Pro."
                }
                $action = " Consider whether this account could move to Fabric (Free)."
                # Amendment 5: v1 checks the REPORT's workspace only. Free consumption also
                # needs the semantic model on that capacity, so the condition is stated on the
                # card and Confidence stays Medium -- never High.
                $semantic = " This holds only if each report's semantic model is also hosted on that capacity -- confirm before changing the license."
                if (-not $complete) {
                    # A viewer verdict on a truncated log is an unproven ABSENCE claim in two
                    # places at once (no authoring, no non-qualifying workspace), so the money
                    # sentence is replaced by the retraction and the seat's own annual cost.
                    $tail = if ($priced) { $costNote } else { $unpricedNote }
                    $rec.Text = "$lead$capacity$action$semantic$truncVerdict$truncVerify$groupNote$tail"
                    $rec.Savings = 0
                    $rec.Confidence = 'Review'
                    return $rec
                }
                $tail = if ($priced) { $bookNote } else { $unpricedNote }
                $rec.Text = "$lead$capacity$action$semantic$groupNote$tail"
                if ($priced) {
                    $rec.Savings = $proAnnual
                    $rec.Confidence = 'Medium'
                    $rec.Metadata = @{ FlaggedSkus = [string[]]@('POWER_BI_PRO') }
                }
                else {
                    $rec.Savings = 0
                    $rec.Confidence = 'Review'
                }
                return $rec
            }

            # Blocked: the licence stays, so this books nothing and stamps nothing. The
            # blocker is already CUSTOMER PROSE naming the workspace, the Premium Per User
            # licence, the trial, the inactive capacity or the unresolvable id, so the card
            # states the measured cause rather than a guess.
            $rec.Tag = 'PBI_VIEWER_BLOCKED'
            $rec.Savings = 0
            $rec.Confidence = 'Review'
            $blocker = "$($e.Blocker)"
            # Three of the resolver's blocker codes are EVIDENCE GAPS, not determinations:
            # the events carried no workspace id, the workspace is absent from the tenant
            # inventory, or its capacity was not returned by the admin API. In none of those
            # does the audit know the content fails the capacity rule -- it knows it could
            # not check. A settled lead asserts the determination, so the evidence-gap class
            # gets its own lead (and its own next step: confirm the workspace, rather than
            # move content whose location is the thing in question). The four determined
            # codes -- Ppu, Trial, InactiveCapacity, NotOnCapacity -- keep the settled
            # wording, because there the answer really was measured.
            #
            # Neither lead PRESCRIBES a licence (CodeRabbit round 2): a Premium Per User
            # workspace requires PPU, not Pro, for every viewer, so "still needs Power BI
            # Pro" was wrong for exactly the blocker the card names most often. The
            # determined lead states the measured consequence -- the seat cannot move to
            # Fabric (Free) -- and leaves which paid licence it keeps to the reader.
            $evidenceGapCodes = @('NoWorkspaceId', 'UnknownWorkspace', 'UnresolvedCapacity')
            $isEvidenceGap = ("$($e.BlockerCode)" -in $evidenceGapCodes)
            $reason = if ([string]::IsNullOrWhiteSpace($blocker)) {
                " This account cannot move to Fabric (Free) -- the viewed content is not on qualifying capacity."
            } elseif ($isEvidenceGap) {
                " The Pro license cannot be released on this evidence -- $blocker."
            } else {
                " This account cannot move to Fabric (Free) -- $blocker."
            }
            $option = if ($isEvidenceGap) {
                " Confirming the workspace and its capacity in the Power BI admin portal would settle whether this account could move to Fabric (Free)."
            } else {
                " Consider whether moving that content to F64+ or Premium P capacity would let view-only users work on Fabric (Free)."
            }
            # The blocker itself survives a partial read (a workspace that failed the check
            # really did fail it), but the ROLE behind the card does not, so the retraction
            # travels with this card too rather than letting it read as a settled verdict.
            $truncNote = if ($complete) { '' } else { "$truncVerdict$truncVerify" }
            $tail = if ($priced) { $costNote } else { $unpricedNote }
            $rec.Text = "$lead$reason$option$truncNote$groupNote$tail"
            return $rec
        }

        # -- branch 4: Unknown (and the structurally unreachable 'None') -------------------
        # The user did something the operation vocabulary does not recognise. That proves the
        # licence is in USE, which rules out shelfware, but it does not establish a view-only
        # role -- and an unrecognised operation could be authoring under a name this module
        # has not learned. Offering the free licence on that evidence is the one mistake that
        # breaks a working user, so no card is emitted.
        return $null
    }
}
