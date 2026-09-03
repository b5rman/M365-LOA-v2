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

        # PPU co-hold: 178-PowerBiPpuActivityReview owns every Premium Per User question on a
        # measured run (175 owns the SKU-shaped ones), and v1 never offers the free licence to
        # a PPU holder (PPU workspaces require PPU for ALL their consumers, so "drop to Free"
        # is the one answer that is certainly wrong there). PPU String ID per Learn is
        # PBI_PREMIUM_PER_USER; the legacy repo literal is kept for compatibility.
        #
        # THE ADD-ON SPELLING IS IN THE LIST (B3, reproduced end to end): a
        # POWER_BI_PRO + PBI_PREMIUM_PER_USER_ADDON holder with zero events used to get this
        # file's "remove Pro" card AND 178's add-on shelfware card, which says the Power BI
        # Pro licence underneath stays -- two contradictory answers for one stack. 178's
        # add-on leg is whole-stack aware and prices Pro alongside the add-on, so it is the
        # one file that answers this shape.
        $ppuLiterals = @('POWER_BI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON')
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
        #
        # Bruno's card review 2026-09-02: the phrase "of the Power BI activity log" is dropped
        # from every card this file emits -- the reader is looking at a Power BI assessment, so
        # naming the source in the observation sentence is a word tax paid on every card. The
        # log is still named where it EXPLAINS the partial read ($truncAbsence / $truncVerdict
        # below, and the no-whole-day leads), which is the one place it earns its space.
        $readPhrase = "the $(Get-LoaCountPhrase -Count $daysRead -Singular 'day' -Plural 'days') read before the collection was cut short"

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
        # group sync, so a card that proposes a licence change names the group holding THAT
        # licence. SKU-PRECISE via Get-LicenseGroupNote (ctx.LicenseGroupsBySku): the old read
        # of ctx.LicenseGroups printed every group assigning ANY licence to the account -- five
        # of them, one an unresolved id, on run 20260902_201750 -- which reads as five groups to
        # change for one Power BI licence. It rides SHELFWARE and VIEWER_FREE, the two cards
        # that propose a change; PBI_VIEWER_BLOCKED keeps the licence, so it carries no note.
        $groupNote = Get-LicenseGroupNote -Ctx $ctx -Sku 'POWER_BI_PRO'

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
            if ($complete) {
                $lead = "No Power BI activity was recorded for this account in the last $days days."
            }
            elseif ($daysRead -gt 0) {
                $lead = "No Power BI activity was recorded for this account in $readPhrase."
            }
            else {
                # Not one whole date drained its pages, so there is no day count that would be
                # true -- the card says what happened instead of quoting a zero.
                $lead = "The Power BI activity log collection was cut short before a full day was read, and no events had been recorded for this account in what was read."
            }
            # The retired standalone sentence "The account holds a standalone Power BI Pro
            # license." folded into this one (Bruno, 2026-09-02): it was a third sentence
            # asserting what the reader can see in the Assigned Licenses column, and the ask
            # needs to name the licence anyway.
            $consider = " Consider whether its standalone Power BI Pro license is still needed."
            if ($complete -and $priced) {
                $rec.Text = "$lead$consider$groupNote$bookNote"
                $rec.Savings = $proAnnual
                $rec.Metadata = @{ FlaggedSkus = [string[]]@('POWER_BI_PRO') }
            }
            elseif ($complete) {
                $rec.Text = "$lead$consider$groupNote$unpricedNote"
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
            # The raw operation names the lead used to carry -- "(ExportReport, PrintReport,
            # ViewReport)" -- are gone (Bruno, 2026-09-02): customer text never prints API
            # operation names. The evidence itself is not lost; A2/A3 put the per-user role,
            # event count, last-activity date and client list in the CSV and on the dashboard.
            if ($complete) {
                $lead = "This account only viewed Power BI content in the last $days days."
            }
            elseif ($daysRead -gt 0) {
                $lead = "This account only viewed Power BI content in $readPhrase."
            }
            else {
                # Events exist (this branch requires them) but no whole date completed, so the
                # honest scope is "what was read", never a day count.
                $lead = "The Power BI activity log collection was cut short before a full day was read. In what was read, this account only viewed Power BI content."
            }

            # Recency, from the context field the orchestrator stamps out of the same profile
            # (ctx.PbiLastActivityUtc, ISO-8601 UTC). A viewer card asks the reader to change
            # a working person's licence, and "only viewed content" reads very differently for
            # someone who was in a report yesterday than for someone last seen three weeks
            # ago. It rides ONLY the two viewer cards: the shelfware card's whole premise is
            # that there is no activity, so it has no date to name.
            #
            # Blank (unmeasured, or an account with no events) omits the sentence entirely --
            # never a placeholder date and never "no activity recorded", which the viewer
            # branch has just contradicted. InvariantCulture/RoundtripKind (271's idiom): a
            # culture-sensitive parse can read an ISO date day-for-month. Get-LoaCountPhrase
            # keeps the agreement ("1 day ago", never "1 days ago"), and the count is floored
            # and clamped at zero so a clock skew cannot print a negative age.
            $lastActNote = ''
            if (-not [string]::IsNullOrWhiteSpace($ctx.PbiLastActivityUtc)) {
                $lastActParsed = [datetime]::MinValue
                if ([datetime]::TryParse([string]$ctx.PbiLastActivityUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$lastActParsed)) {
                    $lastActUtc = $lastActParsed.ToUniversalTime()
                    $lastActAge = [int][math]::Max(0, [math]::Floor(([datetime]::UtcNow - $lastActUtc).TotalDays))
                    $lastActDate = $lastActUtc.ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
                    $lastActNote = " Last Power BI activity: $lastActDate ($(Get-LoaCountPhrase -Count $lastActAge -Singular 'day' -Plural 'days') ago)."
                }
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
                    " The viewed workspace runs on Fabric F64 or higher, or on Premium P capacity, where view-only users do not need Power BI Pro."
                } else {
                    " All $(Get-LoaCountPhrase -Count $wsCount -Singular 'viewed workspace') run on Fabric F64 or higher, or on Premium P capacity, where view-only users do not need Power BI Pro."
                }
                # Amendment 5: v1 checks the REPORT's workspace only. Free consumption also
                # needs the semantic model on that capacity, so the condition is stated on the
                # card and Confidence stays Medium -- never High.
                #
                # Bruno's three-sentence shape (2026-09-02): observation, why Free applies, the
                # semantic-model condition. The retired standalone ask "Consider whether this
                # account could move to Fabric (Free)." is folded in here as this sentence's
                # main clause, so the option and the condition it depends on read as one
                # thought instead of two bullets -- every fact kept, the words cut.
                $semantic = " This account could move to Fabric (Free) if each report's semantic model is also on that capacity, which is worth confirming before changing the license."
                if (-not $complete) {
                    # A viewer verdict on a truncated log is an unproven ABSENCE claim in two
                    # places at once (no authoring, no non-qualifying workspace), so the money
                    # sentence is replaced by the retraction and the seat's own annual cost.
                    $tail = if ($priced) { $costNote } else { $unpricedNote }
                    $rec.Text = "$lead$lastActNote$capacity$semantic$truncVerdict$truncVerify$groupNote$tail"
                    $rec.Savings = 0
                    $rec.Confidence = 'Review'
                    return $rec
                }
                $tail = if ($priced) { $bookNote } else { $unpricedNote }
                $rec.Text = "$lead$lastActNote$capacity$semantic$groupNote$tail"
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
            # codes -- Ppu, Trial, InactiveCapacity, NotOnCapacity -- state the cause,
            # because there the answer really was measured.
            #
            # No lead MIS-prescribes a licence (CodeRabbit round 2, still binding): a Premium
            # Per User workspace requires PPU, not Pro, for every viewer, so the long-retired
            # blanket "still needs Power BI Pro" was wrong for exactly the blocker the card
            # names most often. The determined leads below name Power BI Pro ONLY where the
            # measured cause really makes Pro the licence in use (shared or inactive
            # capacity); the PPU cause names a Premium Per User license instead, and the
            # trial cause names neither.
            $evidenceGapCodes = @('NoWorkspaceId', 'UnknownWorkspace', 'UnresolvedCapacity')
            $blockerCode = "$($e.BlockerCode)"
            $isEvidenceGap = ($blockerCode -in $evidenceGapCodes)

            # The four DETERMINED blockers all read "workspace <Name> <fixed suffix>", so the
            # name is recoverable from the resolver's own prose. Recovered rather than looked
            # up again in PbiWorkspaceMap: a second copy of that lookup is a second thing to
            # keep in step, and the resolver already decided WHICH workspace the cause is.
            # SUFFIX-anchored, never a greedy "^workspace (.+?) is " match -- a workspace named
            # "Sales is Great" would be cut in half by that. A shape the resolver does not
            # produce leaves the name blank and the name-less wording below renders instead.
            # A drift guard in tests/Scenarios.Tests.ps1 pins these four suffixes equal to the
            # collector's own strings, so a reworded blocker fails loudly there.
            $blockerSuffixes = @{
                'Ppu'              = ' is a Premium Per User workspace, which requires a PPU license for every viewer'
                'Trial'            = ' is on trial capacity, which lapses to Pro when the trial ends'
                'InactiveCapacity' = ' is on a capacity that is not active'
                'NotOnCapacity'    = ' is not on F64+/Premium capacity'
            }
            $wsPrefix = 'workspace '
            $wsName = ''
            if ($blockerSuffixes.ContainsKey($blockerCode)) {
                $sfx = $blockerSuffixes[$blockerCode]
                if ($blocker.StartsWith($wsPrefix) -and $blocker.EndsWith($sfx) -and
                    $blocker.Length -gt ($wsPrefix.Length + $sfx.Length)) {
                    $wsName = $blocker.Substring($wsPrefix.Length, $blocker.Length - $wsPrefix.Length - $sfx.Length)
                }
            }

            # Bruno's card review 2026-09-02, defect (a): the retired lead "This account cannot
            # move to Fabric (Free) -- <blocker>" answered a question nobody asked. On a tenant
            # with no qualifying capacity EVERY viewer gets that sentence (30 of 65 cards on run
            # 20260902_201750), and it reads as a failed action rather than as the finding, which
            # is "the Pro seat is in use, and here is why". The determined lead now STATES the
            # cause and its consequence in Bruno's approved words, and the free-licence option
            # follows in the POSITIVE form. The evidence-gap lead and its option are unchanged --
            # there the audit really could not check, so "cannot be released on this evidence"
            # is the honest sentence and confirming the workspace is the honest next step.
            # Every determined code is named EXPLICITLY and the default returns nothing: a
            # fifth code added to $blockerSuffixes without its own sentence must not inherit
            # the shared-capacity one, which would state the wrong licensing fact about a
            # cause nobody wrote a sentence for. It falls through to the name-less wording
            # below instead, and $wsName is cleared so the option sentence's subject agrees
            # with the reason sentence that precedes it.
            $reason = ''
            if (-not $isEvidenceGap -and -not [string]::IsNullOrWhiteSpace($wsName)) {
                $reason = switch ($blockerCode) {
                    'NotOnCapacity'    { " Workspace $wsName runs on shared capacity, where viewing needs Power BI Pro, so the seat is in use." }
                    'Ppu'              { " Workspace $wsName is a Premium Per User workspace, which requires a Premium Per User license from every viewer, so the seat is in use." }
                    'Trial'            { " Workspace $wsName runs on a trial capacity, which does not qualify view-only users for Fabric (Free), so the Pro seat is in use." }
                    'InactiveCapacity' { " Workspace $wsName runs on a capacity that is not active, so view-only users still need Power BI Pro there and the seat is in use." }
                    default            { '' }
                }
                if ([string]::IsNullOrWhiteSpace($reason)) { $wsName = '' }
            }
            if ($isEvidenceGap) {
                $reason = " The Pro license cannot be released on this evidence -- $blocker."
            }
            elseif ([string]::IsNullOrWhiteSpace($reason)) {
                # A blank blocker, a resolver shape this file could not parse, or a determined
                # code with no sentence of its own. State the measured consequence without
                # inventing a workspace to blame for it.
                $reason = " The viewed content is not on capacity that qualifies view-only users for Fabric (Free), so the Pro seat is in use."
            }

            # The capacity option is a TENANT-level fact, so it is keyed on whether the tenant
            # owns qualifying capacity at all: on a shared-capacity-only tenant, "move that
            # content to the tenant's capacity" describes a step the tenant cannot take today.
            # The figure is CONDITIONAL PROSE, never the booking voice -- this card books 0 and
            # stamps nothing -- and it is price-guarded, so an unpriced Pro quotes no euros
            # rather than an invented zero.
            $hasQualCap = $null -ne $tenant -and $tenant.ContainsKey('HasQualifyingPbiCapacity') -and ($tenant.HasQualifyingPbiCapacity -eq $true)
            $freeFigure = if ($priced) { ", which would free about $eur$($proAnnual.ToString('N2'))/yr" } else { '' }
            $optionSubject = if ([string]::IsNullOrWhiteSpace($wsName)) { 'that content' } else { 'that workspace' }
            $option = if ($isEvidenceGap) {
                " Confirming the workspace and its capacity in the Power BI admin portal would settle whether this account could move to Fabric (Free)."
            } elseif ($hasQualCap) {
                " This account can move to Fabric (Free) once $optionSubject is on the tenant's F64+ or Premium capacity$freeFigure."
            } else {
                " This account can move to Fabric (Free) if $optionSubject is on F64+ or Premium capacity$freeFigure."
            }
            # The blocker itself survives a partial read (a workspace that failed the check
            # really did fail it), but the ROLE behind the card does not, so the retraction
            # travels with this card too rather than letting it read as a settled verdict.
            $truncNote = if ($complete) { '' } else { "$truncVerdict$truncVerify" }
            $tail = if ($priced) { $costNote } else { $unpricedNote }
            # No $groupNote here, by contract: this card proposes NO licence change (the seat
            # keeps its Pro), so there is no group membership to redirect the admin to --
            # Get-LicenseGroupNote's own docstring carries the same rule.
            $rec.Text = "$lead$lastActNote$reason$option$truncNote$tail"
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
