# 178-PowerBiPpuActivityReview.ps1 - Premium Per User classified from the activity log
#
# 176 answers "is this Power BI Pro seat still needed" from measured events. This file asks
# the same question of the licence one rung above it: Power BI Premium Per User, at
# EUR 20.80/mo the most expensive per-user Power BI licence Microsoft sells.
#
# THE TEST IS A WORKSPACE MODE, NOT A ROLE (Bruno, docs/License awnsers.md Q3). Premium Per
# User content requires a PPU licence from EVERY consumer, so any event in a PPU-mode
# workspace justifies the seat outright -- a passive view included. The converse is what
# makes this a finding: PPU-only features cannot run in a Pro workspace, and on Fabric F64+
# or Premium P capacity an author needs only Pro while a viewer needs only Free. So an
# account whose whole measured footprint sits outside PPU workspaces is paying the PPU
# premium for capability it did not use.
#
# Boundary with the two siblings, which own the SKU-shaped PPU questions:
#   - 175 Path 3 (PPU + a standalone Pro -> drop the redundant Pro) is a SKU overlap, not
#     activity, and stamps POWER_BI_PRO rather than the PPU, so a PPU + Pro co-hold reaches
#     this file BY DESIGN. On ANY event the partition holds: 175 says what the redundant
#     Pro is worth, this says what the PPU itself is worth, and the two figures are
#     different euros on one seat. On ZERO events over a COMPLETE log (B4, run
#     20260903_100239) 175 Path 3 stands down and THIS file prices the whole idle Power BI
#     stack -- both licences are shelfware, and the two cards used to give opposite advice
#     (drop the Pro / keep the Pro and drop the PPU), each booking half of a stack the
#     account never used, this one asserting the Pro "covers content" nobody consumed.
#   - 175 Path 2 (PPU + Pro from a suite -> the cheaper PPU add-on) DOES claim the PPU, but
#     only PART of it: it books full-PPU-minus-add-on and leaves the add-on's own price on
#     the seat. A verdict here can be the stronger answer -- on a zero-event log the WHOLE
#     licence is removable -- so this file does not defer to it. It subtracts the booked
#     figure and books the residual, which is 130's EXO_RIGHTSIZE idiom (130:334-352).
#   - 176 exits on a PPU co-hold, the add-on spelling included since B3 -- before that a
#     Pro + add-on holder got 176's "remove Pro" card beside this file's add-on card, which
#     said the Pro underneath stays.
#
# Money contract, inherited from 176 verbatim: a TRUNCATED log (PbiActivityComplete false)
# books NOTHING, because every verdict here is an absence claim -- "no events at all", or
# "no event in a PPU workspace" -- and an unread page can carry the one event that reverses
# it. Every figure is price-guarded, FlaggedSkus is stamped only where money is booked
# (160:209 rule), and the justified verdict emits no card at all.
#
# CAPACITY MODE IS CURRENT, NOT HISTORICAL (Sol, plan review 2026-09-02). The workspace map
# says what a workspace is TODAY; the events say when they happened. A workspace that was
# PPU-mode last week and is on capacity today reads as "not PPU" here. That is why the
# downgrade card states the assumption in its own words and books at Confidence Review
# rather than Medium: the delta stays booked as the conservative saving, and the confidence
# says why it is worth confirming.
#
# Window: the activity log holds 28 days and the collector stays one day inside that
# boundary, so a D90 run still saw 27 -- the card always prints the REAL collected window
# (tenant.PbiActivityWindowDays), never the -ReportPeriod token (106's PstnWindowDays rule).
@{
    # Distinct from 175's 'Power BI Review', 176's 'Power BI Activity Review' and 240's
    # 'Power BI Pro Overlap' (the 105/106 precedent): the primary-category rollups must not
    # merge a PPU activity verdict with a Pro one or with a SKU overlap.
    Tag = 'PBI_PPU_SHELFWARE'; Category = 'Power BI PPU Activity Review'; Tier = 2; Confidence = 'Review'; Priority = 178
    DependsOn = @('PbiActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        # -- exits, 176's list verbatim, plus a booked guest review (2026-10-05) -----------
        if (-not $ctx.IsLicensed) { return $null }
        # 010 claimed this account for licence REMOVAL: a partial add-on reclaim on top would
        # contradict it and double-claim its savings. NOT suppressed for SHARED_MAILBOX_HOLD
        # (the helper's own contract) -- there the base licence stays and a redundant add-on
        # is still worth removing.
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # 050-NoActivity already claims the whole stack on a zero-activity seat.
        if ($priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC')) { return $null }
        # 030 emits ONBOARDING_WATCH (savings 0, Priority 9999) INSTEAD OF NEVER_SIGNED_IN for
        # a 30-59-day-old account, and Test-FullCostRemovalClaimed does not cover that tag --
        # so without this line a new hire would book a PPU reclaim under a savings-0 primary.
        # Blanket ContainsKey, matching 095:29 and 176:64.
        if ($priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }
        # A full-cost Tier-1 removal (030/040) already claims the whole AnnualCost, the PPU's
        # euros included -- see Test-FullCostRemovalClaimed's docstring.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-FullCostRemovalClaimed $priorResults -HoldSafe) { return $null }
        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up; found in round 1):
        # 130 books this whole stack, the PPU included, against one Exchange plan, so a PPU
        # reclaim or step-down beside it books euros that replacement already counts -- a PPU
        # with no events on a complete log beside M365 E3 read 683.64 + 249.60 on a 725.64 stack.
        # Savings-aware.
        if (Test-LegacyServiceReplacementBooked $priorResults) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim; Fable round 1):
        # 135's Mail Contact conversion frees this whole stack, the PPU included -- the same seat with a
        # forward in 130's place read 725.64 + 249.60 on a 725.64 stack. Savings-aware.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-ForwardingReclaimBooked $priorResults -HoldSafe) { return $null }
        # GUEST_REVIEW (2026-10-05, the stand-downs beside a booked guest review): 125's guest review
        # books replacing this whole stack, the PPU included, and runs first; its increment arm stamps no
        # FlaggedSkus. 175's PPU overlap stands down beside it since this round, which released this file
        # on the PPU-beside-a-suite-Pro shape: no longer netting 175's swap, it booked 104.40 beside the
        # guest review's 940.08 on a 982.08 stack -- and it already booked beside it wherever 175 had not
        # fired (683.64 + 249.60 on a 725.64 stack). Savings-aware: beside a guest review at 0 it stays.
        if ($priorResults.ContainsKey('GUEST_REVIEW') -and
            (@($priorResults['GUEST_REVIEW'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        # Non-human accounts: 026-NonHumanAddon owns a user-interactive add-on on a shared /
        # room / equipment / phone-resource account, and its whole-cost reclaim is the right
        # answer there. An activity verdict is meaningless for an identity nobody signs into.
        if ($ctx.IsRoomOrEquipment -or $ctx.IsPhoneResource -or $ctx.IsSharedMailbox) { return $null }

        # -- population: a Premium Per User licence, the full SKU or the step-up add-on ----
        # PPU String ID per Learn is PBI_PREMIUM_PER_USER; the legacy repo literal is kept
        # for compatibility (175:24-26's own note). The add-on is its own leg further down:
        # it layers Premium Per User features on a Power BI Pro licence, so what removing it
        # frees is the add-on's own price and never a swap delta.
        $ppuFull178  = @('POWER_BI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER')
        $addonSku178 = 'PBI_PREMIUM_PER_USER_ADDON'
        $held178 = @($ctx.SkuList | Where-Object { -not [string]::IsNullOrWhiteSpace("$_") } | ForEach-Object { "$_".Trim() })
        $ppuSku178 = $held178 | Where-Object { $_ -in $ppuFull178 } | Select-Object -First 1
        # The full SKU wins a co-hold: it is the dearer licence and the one whose swap this
        # file prices, so picking the add-on there would under-name the finding.
        $isAddon178 = $false
        if ([string]::IsNullOrWhiteSpace($ppuSku178)) {
            $ppuSku178 = $held178 | Where-Object { $_ -eq $addonSku178 } | Select-Object -First 1
            $isAddon178 = -not [string]::IsNullOrWhiteSpace($ppuSku178)
        }
        if ([string]::IsNullOrWhiteSpace($ppuSku178)) { return $null }
        # B3: the full SKU winning the pick is not the same as the add-on being ANSWERED.
        # A seat holding both pays for both, and the add-on layers Premium Per User features
        # on a Power BI Pro licence -- capability the full SKU already carries -- so on both
        # verdicts below it is removable money in its own right. $coHold178 is what adds it
        # to the figure and names it on the card; the add-on-ONLY leg keeps $isAddon178.
        $addonHeld178 = @($held178 | Where-Object { $_ -eq $addonSku178 }).Count -gt 0
        $coHold178 = (-not $isAddon178) -and $addonHeld178

        # Single-claimant rule for the PPU's euros: SKU-precise AND SAVINGS-AWARE, and split
        # by WHAT the prior claimed rather than by tag alone (B3). 095's INACTIVE_ADDON,
        # 070's DUPLICATE/DUPLICATE_REVIEW, 026's NON_HUMAN_ADDON and 025's NON_HUMAN_PREMIUM
        # all book the licence's WHOLE cost when they stamp it, so there is nothing left for
        # this file to price and it stands down. 175 Path 2's priced arm is different in kind:
        # it books full-PPU-minus-add-on and leaves the add-on's price on the seat, so a
        # verdict here can be the stronger answer and the correct treatment is a RESIDUAL, not
        # a defer -- see $ppuPartialClaimed178 below.
        #
        # DELIBERATE DIVERGENCE from 176:93, which uses Test-SkuClaimedByPrior directly:
        # that helper is SKU-precise but NOT savings-aware, and one producer under these tags
        # stamps the PPU while booking NOTHING -- 175 Path 2's unpriced-add-on arm (175:81-85,
        # PBI_REVIEW, Savings 0, FlaggedSkus = the PPU). A card that books nothing and leaves
        # the licence exactly where it was has not claimed it, and deferring to it would
        # delete this scenario's finding with nothing in its place. Same shape as
        # 250:161-165's own guard.
        #
        # PBI_REVIEW IS DELIBERATELY ABSENT from both lists, verified rather than assumed:
        # all three of its emitters book Savings = 0 (175:57, 175:84, 175:160), and the only
        # one that stamps anything is that same unpriced-add-on arm -- so under a
        # savings-aware filter the term could never match. That is the permanent no-op this
        # repo drops rather than ships (160:274-277 excludes it from its own claim list for
        # exactly this reason). Removing it moves nothing: the suite passes identically with
        # and without the term.
        $ppuClaimedSkus178 = @()
        foreach ($claimTag178 in @('INACTIVE_ADDON', 'NON_HUMAN_ADDON', 'NON_HUMAN_PREMIUM', 'DUPLICATE', 'DUPLICATE_REVIEW')) {
            if (-not $priorResults.ContainsKey($claimTag178)) { continue }
            $ppuClaimedSkus178 += @($priorResults[$claimTag178] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        }
        if ($ppuClaimedSkus178 -contains $ppuSku178) { return $null }

        # The PARTIAL claim (B3, Sol): 175 Path 2 books full-PPU-minus-add-on on this exact
        # spelling under PBI_OVERLAP. Deferring to it hid the stronger verdict -- on a
        # zero-event log the whole licence is removable, so the seat was under-booked by the
        # add-on's price. So this file computes its own figure and books what is left over.
        # SUM, not max, over the matching claims: 175 emits at most one such rec today so the
        # two coincide, and where they would not, the sum subtracts more and under-commits,
        # which is the direction the single-claimant convention takes.
        #
        # NOTE FOR THE ADD-ON LEG (B3 item 7): no residual ever applies there. Path 2 matches
        # only the FULL spellings into its own $matchedPpuSku (175:26-27), so it can never
        # stamp PBI_PREMIUM_PER_USER_ADDON, and the subtraction below is keyed on $ppuSku178.
        [decimal]$ppuPartialClaimed178 = 0
        $partialClaimSkus178 = @()
        if ($priorResults.ContainsKey('PBI_OVERLAP')) {
            foreach ($overlapPrior178 in @($priorResults['PBI_OVERLAP'] | Where-Object { $_.Savings -gt 0 })) {
                if (-not ($overlapPrior178.Metadata -and $overlapPrior178.Metadata.ContainsKey('FlaggedSkus'))) { continue }
                $overlapSkus178 = @($overlapPrior178.Metadata.FlaggedSkus)
                $partialClaimSkus178 += $overlapSkus178
                if ($overlapSkus178 -contains $ppuSku178) { $ppuPartialClaimed178 += [decimal]$overlapPrior178.Savings }
            }
        }

        # -- tenant-side evidence, every read property-guarded ---------------------------
        # The REAL collected window (176:105 idiom).
        $days178 = 27
        if ($null -ne $tenant -and $tenant.ContainsKey('PbiActivityWindowDays')) {
            $parsedDays178 = 0
            if ([int]::TryParse("$($tenant.PbiActivityWindowDays)", [ref]$parsedDays178) -and $parsedDays178 -ge 1) {
                $days178 = $parsedDays178
            }
        }
        # Completeness is a POSITIVE test: an absent key is unmeasured, and unmeasured
        # completeness must never book money. The orchestrator always sets this key, so the
        # absent state is a fixture / partial-context shape, and it fails closed.
        $complete178 = $null -ne $tenant -and $tenant.ContainsKey('PbiActivityComplete') -and ($tenant.PbiActivityComplete -eq $true)
        # How much of the window was actually read. Only consulted when $complete178 is
        # false: a truncated card naming the full window asserts it and then retracts it two
        # sentences later, so the lead names what was read instead.
        $daysRead178 = 0
        if ($null -ne $tenant -and $tenant.ContainsKey('PbiActivityDaysRead')) {
            $parsedRead178 = 0
            if ([int]::TryParse("$($tenant.PbiActivityDaysRead)", [ref]$parsedRead178) -and $parsedRead178 -ge 0) {
                $daysRead178 = $parsedRead178
            }
        }
        $readPhrase178 = "the $(Get-LoaCountPhrase -Count $daysRead178 -Singular 'day' -Plural 'days') read before the collection was cut short"

        # Named $pbiProfile178, never $profile: $PROFILE is an automatic variable and
        # assigning it inside a scenario would be a live-session side effect.
        $pbiProfile178 = $null
        if ($null -ne $tenant -and $tenant.ContainsKey('PbiActivityProfile') -and $tenant.PbiActivityProfile -and
            $tenant.PbiActivityProfile.ContainsKey($ctx.UPN)) {
            $pbiProfile178 = $tenant.PbiActivityProfile[$ctx.UPN]
        }
        $wsMap178 = @{}
        if ($null -ne $tenant -and $tenant.ContainsKey('PbiWorkspaceMap') -and $tenant.PbiWorkspaceMap) { $wsMap178 = $tenant.PbiWorkspaceMap }

        # -- prices ----------------------------------------------------------------------
        $eur178     = [char]0x20AC
        $ppuName178 = Resolve-SkuFriendlyName $ppuSku178
        $ppuMonthly178 = Get-SkuMonthlyPrice $ppuSku178
        $ppuAnnual178  = [math]::Round($ppuMonthly178 * 12, 2)
        $ppuPriced178  = $ppuMonthly178 -gt 0
        $proMonthly178 = Get-SkuMonthlyPrice 'POWER_BI_PRO'
        $proAnnual178  = [math]::Round($proMonthly178 * 12, 2)
        $proPriced178  = $proMonthly178 -gt 0
        # The add-on's own price, read only when it is actually held. On a co-hold this is
        # money the full SKU's swap delta does not contain, and on the add-on-only leg it IS
        # $ppuMonthly178 -- which is why $coHold178 rather than $addonHeld178 gates every
        # figure below, so the same euros can never be added twice.
        $addonName178    = Resolve-SkuFriendlyName $addonSku178
        $addonMonthly178 = if ($addonHeld178) { Get-SkuMonthlyPrice $addonSku178 } else { 0 }
        $addonAnnual178  = [math]::Round($addonMonthly178 * 12, 2)
        $addonPriced178  = $addonMonthly178 -gt 0

        # Does this account ALREADY hold Power BI Pro? A PPU + standalone-Pro co-hold reaches
        # this file by design (175 Path 3 claims the Pro, not the PPU), and on that seat every
        # sentence offering "a Power BI Pro license" would be telling the holder to buy what
        # they already have. EffectiveSkuSet is the DISABLED-PLAN-AWARE union, so a suite whose
        # Power BI Pro service plan is switched off correctly reads as not held; SkuList is
        # checked too so the standalone spelling counts even on a context whose effective set
        # was never expanded. Property-guarded: an absent set reads as "not held", which only
        # ever produces the buy-a-Pro wording this seat would have got anyway.
        $proInSkuList178 = @($held178 | Where-Object { $_ -eq 'POWER_BI_PRO' }).Count -gt 0
        $holdsPro178 = $proInSkuList178
        if (-not $holdsPro178 -and $null -ne $ctx.EffectiveSkuSet) {
            $holdsPro178 = $ctx.EffectiveSkuSet.Contains('POWER_BI_PRO')
        }

        # THE ADD-ON LEG IS A WHOLE-STACK QUESTION (B3, code-reviewer). The add-on exists only
        # to layer Premium Per User features on a Power BI Pro licence, so on a zero-event log
        # the whole Power BI stack is idle and the honest reclaim is Pro + add-on. 176 used to
        # answer the Pro half and this file the add-on half, with two contradictory cards; 176
        # now exits on the add-on spelling and this leg prices both.
        #
        # Three things must be true before the Pro's euros join the figure, because each names
        # another owner of the same licence:
        #   - the Pro is STANDALONE (in SkuList). A suite-supplied Pro cannot be removed on its
        #     own, so proposing it would be advice the reader cannot act on.
        #   - no prior card already booked it. 095's INACTIVE_ADDON, 070's DUPLICATE and 175
        #     Path 3 all stamp POWER_BI_PRO at its full price when they claim it.
        #   - no Pro-bearing suite is co-held. 240-PowerBIProWaste (Priority 240, so it has
        #     not run yet) claims exactly those euros at Confidence High on SKU evidence
        #     alone, which is the stronger claim -- 176:83-88 stands down on the same read.
        #     The read is property-guarded and an absent list reads as EMPTY, which lets this
        #     leg book. That is the right direction here rather than a fail-closed one,
        #     because 240 reads the same list UNGUARDED (240:25-27) and returns $null when it
        #     is missing -- so with the list present 240 books the Pro and this leg stands
        #     down, and without it this leg books and 240 does not. Exactly one claim either
        #     way; a test pins the catalogue really carries the list.
        # Where any of them fails the leg drops out and the card keeps the PPU-only wording,
        # which states that the Power BI Pro licence stays. Under-commit, and true.
        # B4 widened the leg from the add-on spelling to EVERY standalone Pro on the
        # shelfware verdict: a FULL PPU + standalone Pro seat with zero events on a complete
        # log holds two idle licences, and 175 Path 3 now stands down on exactly that shape
        # (175:53-70) so that this file can price both once, in one direction. The two claim
        # terms below are both live on the full spelling since then: 095's INACTIVE_ADDON
        # stamps POWER_BI_PRO at full cost on a zero-activity Pro (without the token), and
        # the PBI_OVERLAP term catches 175 Path 3 wherever it DID fire -- a truncated log,
        # where 175 keeps the SKU overlap and this file books nothing anyway, or a context
        # whose completeness key is absent. Either way the Pro's euros are claimed exactly
        # once.
        $proClaimedByPrior178 = ($ppuClaimedSkus178 -contains 'POWER_BI_PRO') -or ($partialClaimSkus178 -contains 'POWER_BI_PRO')
        $pbiProSuites178 = @()
        if ($null -ne $tenant -and $tenant.ContainsKey('SkuData') -and $tenant.SkuData -and $tenant.SkuData.ContainsKey('PbiProBearingSuites')) {
            $pbiProSuites178 = @($tenant.SkuData.PbiProBearingSuites)
        }
        $proSuiteCoHeld178 = $pbiProSuites178.Count -gt 0 -and @($held178 | Where-Object { $_ -in $pbiProSuites178 }).Count -gt 0
        # Shelfware only: the swap verdict leaves the Pro licence in place by construction, so
        # there is nothing there for this flag to decide.
        $proLegBookable178 = $proInSkuList178 -and -not $proClaimedByPrior178 -and -not $proSuiteCoHeld178

        # -- the two figures, each summed from priced legs only ----------------------------
        # A full removal of everything the shelfware card names. An unpriced leg contributes
        # nothing and is named as unpriced instead (never a EUR 0.00 that reads as free).
        $shelfAnnual178 = [decimal]0
        if ($ppuPriced178) { $shelfAnnual178 += [decimal]$ppuAnnual178 }
        if ($coHold178 -and $addonPriced178) { $shelfAnnual178 += [decimal]$addonAnnual178 }
        if ($proLegBookable178 -and $proPriced178) { $shelfAnnual178 += [decimal]$proAnnual178 }
        $shelfAnnual178 = [math]::Round($shelfAnnual178, 2)
        $shelfPriced178 = $shelfAnnual178 -gt 0

        # What the downgrade frees. For the add-on that is its own price (the Power BI Pro
        # licence underneath it stays); for the full SKU it is the swap delta. A negative or
        # zero delta -- a price list where Pro is not cheaper -- books nothing rather than
        # inventing a saving. The BASE swap has to stand on its own before the add-on's price
        # is added: an invalid swap plus a priced add-on would otherwise book a positive figure
        # for a move this file just said it cannot price.
        $baseDeltaMonthly178 = if ($isAddon178) { $ppuMonthly178 } else { [math]::Round($ppuMonthly178 - $proMonthly178, 2) }
        $deltaPriced178  = $ppuPriced178 -and ($isAddon178 -or $proPriced178) -and ($baseDeltaMonthly178 -gt 0)
        $deltaMonthly178 = $baseDeltaMonthly178
        if ($coHold178 -and $addonPriced178) { $deltaMonthly178 = [math]::Round($deltaMonthly178 + $addonMonthly178, 2) }
        $deltaAnnual178  = [math]::Round($deltaMonthly178 * 12, 2)

        # Unpriced target convention (106/232/026/176): name the gap, book nothing, and never
        # print a EUR 0.00 that reads as a measured zero-cost licence.
        $unpricedNote178    = " $ppuName178 is not in the current price list, so no saving is quoted."
        $proUnpricedNote178 = " Power BI Pro is not in the current price list, so no saving is quoted."
        $notCheaperNote178  = " A Power BI Pro license is not cheaper than the current license, so no saving is quoted."
        # The licence(s) the swap and unclassified cards are ABOUT -- the Pro leg is a
        # shelfware-only question, so it is deliberately not in this figure.
        $licCostAnnual178   = [math]::Round([decimal]$ppuAnnual178 + $(if ($coHold178 -and $addonPriced178) { [decimal]$addonAnnual178 } else { [decimal]0 }), 2)
        $costNote178        = " Annual cost: $eur178$($licCostAnnual178.ToString('N2'))."
        # An add-on named on the card whose price is unknown, on the swap verdict.
        $addonGapNote178 = if ($coHold178 -and -not $addonPriced178) {
            " The $addonName178 is not in the current price list, so that cost is not included in the figure."
        } else { '' }

        # Group-based licensing: removing the licence from the USER is undone at the next
        # group sync, so a card proposing a licence change names the group holding THAT
        # licence. SKU-precise via Get-LicenseGroupNote, and it rides ONLY the two cards that
        # propose a change -- the unclassified card proposes a check, not a change, so it
        # carries no note (the helper's own docstring carries the same rule).
        $groupNote178 = Get-LicenseGroupNote -Ctx $ctx -Sku $ppuSku178

        # A truncated log is an evidence gap in both directions this file reads, and the two
        # need different words: for the no-events branch it is absence of use, for a
        # downgrade verdict it is the workspace SET -- an unread page can carry the one event
        # in a Premium Per User workspace that justifies the seat outright.
        $truncAbsence178 = " The activity log for this run was truncated, so absence of use cannot be confirmed."
        $truncWorkspace178 = " The activity log for this run was truncated, so the workspace set could not be confirmed."
        $truncVerify178  = " Consider verifying in the Power BI admin usage metrics before acting."

        # The two halves of the residual disclosure (B3, 130:359-365's pair). PBI_OVERLAP has
        # exactly two emitters in the repo -- 175 Path 2, which stamps the full PPU spelling,
        # and Path 3, which stamps POWER_BI_PRO -- so a claim matching $ppuSku178 can only be
        # Path 2's swap to the add-on, and the sentence names it. Both are placed BEFORE the
        # money sentence, which always comes last.
        $residualNote178 = " A separate Power BI overlap assessment already carries the swap to the Premium Per User add-on for this license, so only the remainder is counted here."
        # Two sentences rather than one joined by " -- ": cleanBody turns that separator into
        # a comma, which would render this as one long bullet with a comma splice in it.
        $claimedOutNote178 = " A separate Power BI overlap assessment already proposes a larger change for this seat, so no saving is counted here. This reading covers the workspace evidence that the other does not."
        if ($ppuPartialClaimed178 -le 0) { $residualNote178 = '' }

        $eventCount178 = 0
        if ($null -ne $pbiProfile178 -and $pbiProfile178.ContainsKey('EventCount') -and $null -ne $pbiProfile178['EventCount']) {
            $eventCount178 = [int]$pbiProfile178['EventCount']
        }

        # -- verdict 1: no events at all in the collected window --------------------------
        if ($null -eq $pbiProfile178 -or $eventCount178 -le 0) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'PBI_PPU_SHELFWARE'; $rec.Tier = 2; $rec.Confidence = 'Review'
            if ($complete178) {
                $lead178 = "No Power BI activity was recorded for this account in the last $days178 days."
            }
            elseif ($daysRead178 -gt 0) {
                $lead178 = "No Power BI activity was recorded for this account in $readPhrase178."
            }
            else {
                # Not one whole date drained its pages, so no day count would be true.
                $lead178 = "The Power BI activity log collection was cut short before a full day was read, and no events had been recorded for this account in what was read."
            }
            # "its <name> license" reads wrong for the add-on, whose catalogue name already
            # ends in "Add-On" -- an add-on is not a licence in its own right. Where a second
            # licence's euros are in the figure it is named here, once.
            $consider178 = if ($coHold178 -and $proLegBookable178) {
                " Consider whether its Power BI Pro license, its $ppuName178 license and the Premium Per User add-on are still needed."
            }
            elseif ($coHold178) {
                " Consider whether its $ppuName178 license and the Premium Per User add-on are still needed."
            }
            elseif ($proLegBookable178 -and $isAddon178) {
                " Consider whether its Power BI Pro license and the Premium Per User add-on are still needed."
            }
            elseif ($proLegBookable178) {
                # B4: the full PPU + standalone Pro seat with no events -- both are shelfware,
                # and the card says so in one direction instead of 175's "drop the Pro" beside
                # this file's old "keep the Pro".
                " Consider whether its Power BI Pro and Premium Per User licenses are still needed."
            }
            elseif ($isAddon178) {
                " Consider whether its $ppuName178 is still needed."
            } else {
                " Consider whether its $ppuName178 license is still needed."
            }
            # Both options (095's convention): the alternative to removal is the rung below.
            # For the add-on there is no rung below -- the Power BI Pro licence it sits on
            # stays either way -- so it states that instead, as a product fact rather than a
            # claim about what this account holds. Where the Pro is in the figure that fact is
            # no longer the alternative: the smaller step is to keep it and drop the add-on.
            # Advisory by contract (PR #248 review round 1): the smaller step is offered for
            # consideration, never stated as the step to take.
            $alt178 = if ($proLegBookable178 -and $isAddon178) {
                " Consider whether removing only the Premium Per User add-on and keeping the Power BI Pro license underneath it is the smaller step."
            }
            elseif ($proLegBookable178 -and $coHold178) {
                " Consider whether removing only the Premium Per User license and add-on and keeping the Power BI Pro license is the smaller step."
            }
            elseif ($proLegBookable178) {
                " Consider whether removing only the Premium Per User license and keeping the Power BI Pro license is the smaller step."
            }
            elseif ($isAddon178) {
                " The add-on only adds Premium Per User features on top of a Power BI Pro license, so removing it does not remove Power BI Pro."
            }
            elseif ($holdsPro178) {
                # Never tell a holder to buy what they hold: this seat already has Pro, so the
                # alternative is what it keeps, not what it buys.
                " This account already holds a Power BI Pro license, which covers content on shared capacity."
            }
            elseif ($proPriced178) {
                " If Power BI is still used occasionally, a Power BI Pro license ($eur178$($proMonthly178.ToString('N2'))/mo) covers content on shared capacity."
            }
            else {
                " If Power BI is still used occasionally, a Power BI Pro license covers content on shared capacity."
            }
            # A named licence with no price row contributes nothing to the figure, and the card
            # says which one rather than printing a EUR 0.00 that reads as a free licence. The
            # sentence is capitalised: both dashboards split prose into bullets on
            # (?<=[.!?])\s+(?=[A-Z0-9]), so a lowercase-initial sentence is silently glued onto
            # the previous bullet (the PR #107 class). Up to three names can appear since B4
            # ($coHold178 and $proLegBookable178 are no longer exclusive), joined as a list.
            $shelfGaps178 = @()
            if (-not $ppuPriced178) { $shelfGaps178 += $ppuName178 }
            if ($coHold178 -and -not $addonPriced178) { $shelfGaps178 += "the $addonName178" }
            if ($proLegBookable178 -and -not $proPriced178) { $shelfGaps178 += 'Power BI Pro' }
            $shelfGapNote178 = ''
            if ($shelfGaps178.Count -gt 0) {
                $gapList178 = if ($shelfGaps178.Count -le 2) { $shelfGaps178 -join ' and ' } else {
                    (@($shelfGaps178[0..($shelfGaps178.Count - 2)]) -join ', ') + ' and ' + $shelfGaps178[-1]
                }
                $gapLead178 = $gapList178.Substring(0, 1).ToUpperInvariant() + $gapList178.Substring(1)
                $gapVerb178 = if ($shelfGaps178.Count -eq 1) { 'is' } else { 'are' }
                $gapTail178 = if ($shelfGaps178.Count -eq 1) { 'that cost is' } else { 'those costs are' }
                $shelfGapNote178 = if ($shelfPriced178) {
                    " $gapLead178 $gapVerb178 not in the current price list, so $gapTail178 not included in the figure."
                } else {
                    " $gapLead178 $gapVerb178 not in the current price list, so no saving is quoted."
                }
            }
            # Stamp only what carried money (160:209): a claim with no euros behind it must
            # never suppress another scenario's finding.
            $shelfStamp178 = @()
            if ($ppuPriced178) { $shelfStamp178 += $ppuSku178 }
            if ($coHold178 -and $addonPriced178) { $shelfStamp178 += $addonSku178 }
            if ($proLegBookable178 -and $proPriced178) { $shelfStamp178 += 'POWER_BI_PRO' }
            $shelfCostNote178 = " Annual cost: $eur178$($shelfAnnual178.ToString('N2'))."
            # The truncated card names no licence (absence is unconfirmed, so it offers no
            # "consider whether ... needed"), yet its figure spans the Pro too whenever the
            # Pro leg is priced and bookable -- so the card says what the figure covers, in
            # its own sentence, so the chip pattern on "Annual cost:" stays intact
            # (PR #248 review round 1).
            $shelfProInCost178 = if ($proLegBookable178 -and $proPriced178) { " The annual cost includes its Power BI Pro license." } else { '' }
            $shelfBook178 = [math]::Round([math]::Max([decimal]0, [decimal]$shelfAnnual178 - $ppuPartialClaimed178), 2)
            if ($complete178 -and $shelfPriced178 -and $shelfBook178 -gt 0) {
                $rec.Text = "$lead178$consider178$alt178$groupNote178$shelfGapNote178$residualNote178 Potential annual savings: $eur178$($shelfBook178.ToString('N2'))."
                $rec.Savings = $shelfBook178
                $rec.Metadata = @{ FlaggedSkus = [string[]]$shelfStamp178 }
            }
            elseif ($complete178 -and $shelfPriced178) {
                # The prior claim swallowed the whole figure. Zero-fork voice, no booking
                # voice, no stamp -- the other card owns these euros.
                $rec.Text = "$lead178$consider178$alt178$groupNote178$shelfGapNote178$claimedOutNote178"
                $rec.Savings = 0
            }
            elseif ($complete178) {
                $rec.Text = "$lead178$consider178$alt178$groupNote178$shelfGapNote178"
                $rec.Savings = 0
            }
            else {
                # Truncated log: presence would still be trustworthy, absence is not. The card
                # stays visible (the seat is a real candidate) but books nothing and says why.
                $tail178 = if ($shelfPriced178) { "$shelfGapNote178$shelfProInCost178$shelfCostNote178" } else { $shelfGapNote178 }
                $rec.Text = "$lead178$truncAbsence178$truncVerify178$groupNote178$tail178"
                $rec.Savings = 0
            }
            return $rec
        }

        # -- the workspaces this account touched ------------------------------------------
        # DELIBERATE DEVIATION from the spec's "viewer/author sets only" (reported with the
        # PR): the justification test is "ANY event in a Premium Per User workspace" (Q3),
        # and the operation classes OUTSIDE the viewer/author vocabularies include exactly
        # the ones Microsoft's own PPU FAQ names as PPU-requiring -- Analyze in Excel and
        # XMLA/dataset exploration. Reading only the viewer and author sets would book a
        # downgrade on a seat that provably needs PPU. The spec's stated reason for the
        # narrowing (failed attempts must justify nothing) is already satisfied upstream:
        # ConvertTo-PbiUserProfile's IsSuccess gate runs BEFORE all three workspace sets are
        # filled, so AllWorkspaceIds carries no failed attempt either. All three names are
        # read and unioned so a profile built before AllWorkspaceIds existed still works.
        $touched178 = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($setName178 in @('AllWorkspaceIds', 'ViewerWorkspaceIds', 'AuthorWorkspaceIds')) {
            if (-not $pbiProfile178.ContainsKey($setName178) -or $null -eq $pbiProfile178[$setName178]) { continue }
            foreach ($raw178 in @($pbiProfile178[$setName178])) {
                $id178 = "$raw178".Trim()
                if (-not [string]::IsNullOrWhiteSpace($id178)) { [void]$touched178.Add($id178) }
            }
        }

        # Four populations, in the order the verdicts consume them. A PPU-mode workspace ends
        # the question outright; an id the inventory could not answer for (absent, or on a
        # capacity the admin API never returned) is an evidence GAP and may never carry a
        # determination; a PERSONAL workspace is a gap of its own kind (see below); everything
        # left is a resolved, SHARED, non-PPU workspace.
        #
        # PERSONAL IS NOT "RESOLVED NON-PPU" (B3, Sol). The map's Type/IsShared pair separates
        # the two shared kinds Microsoft's Admin Groups API returns (Workspace, Group) from
        # PersonalGroup ("My workspace"), Personal and AdminWorkspace. A personal workspace is
        # never on dedicated capacity, so IsPpu and IsUnresolvedCapacity are both false on its
        # entry -- which made it read here as a resolved workspace that is provably not
        # Premium Per User, and booked the swap delta. But Premium Per User features in a
        # personal workspace are not visible in the activity log at all: the log names the
        # operation and the workspace, not which capability the operation used. So the honest
        # answer for a footprint that never left My workspace is that it could not be checked.
        # An absent or blank Type reads as NOT shared, which is the collector's own fail-closed
        # rule (PbiActivityCollection.psm1:1476-1484) and here withholds a saving rather than
        # booking one on a workspace the API did not describe.
        $ppuTouched178 = $false
        $unresolved178 = 0
        $personal178 = 0
        $classified178 = 0
        $allFreeViewable178 = $true
        foreach ($id178 in @($touched178)) {
            if (-not $wsMap178.ContainsKey($id178)) { $unresolved178++; $allFreeViewable178 = $false; continue }
            $entry178 = $wsMap178[$id178]
            if ([bool](Get-PbiMapEntryValue -Entry $entry178 -Name 'IsUnresolvedCapacity' -Default $false)) {
                $unresolved178++; $allFreeViewable178 = $false; continue
            }
            # The PPU test stays FIRST, ahead of the personal split: justification is the one
            # verdict that costs nothing to be generous with, and it emits no card at all.
            if ([bool](Get-PbiMapEntryValue -Entry $entry178 -Name 'IsPpu' -Default $false)) { $ppuTouched178 = $true }
            if (-not [bool](Get-PbiMapEntryValue -Entry $entry178 -Name 'IsShared' -Default $false)) {
                # Free consumption is a shared-capacity entitlement, so a personal workspace
                # also ends the Fabric (Free) further-step option.
                $personal178++; $allFreeViewable178 = $false; continue
            }
            $classified178++
            if (-not [bool](Get-PbiMapEntryValue -Entry $entry178 -Name 'AllowsFreeViewers' -Default $false)) { $allFreeViewable178 = $false }
        }

        # -- verdict 2: justified, silently ----------------------------------------------
        # An event in a Premium Per User workspace is the whole test. There is no
        # right-size to propose and no money to book, so the correct output is no card at
        # all rather than a savings-0 "keep it" note (176's author branch precedent).
        if ($ppuTouched178) { return $null }

        $role178 = ''
        if ($pbiProfile178.ContainsKey('Role') -and $null -ne $pbiProfile178['Role']) { $role178 = "$($pbiProfile178['Role'])" }

        # The activity lead, role-aware. Unknown (and the structurally unreachable 'None')
        # says only that activity was recorded: an unrecognised operation could be authoring
        # under a name this module has not learned, so it must not be described as viewing.
        $verb178 = switch ($role178) {
            'Viewer' { 'only viewed Power BI content' }
            'Author' { 'worked in Power BI content' }
            default  { 'recorded Power BI activity' }
        }
        if ($complete178) {
            $lead178 = "This account $verb178 in the last $days178 days."
        }
        elseif ($daysRead178 -gt 0) {
            $lead178 = "This account $verb178 in $readPhrase178."
        }
        else {
            $lead178 = "The Power BI activity log collection was cut short before a full day was read. In what was read, this account $verb178."
        }

        # Recency, from the context field the orchestrator stamps out of the same profile
        # (176's idiom): "activity recorded" reads very differently for someone who was in a
        # report yesterday than for someone last seen three weeks ago. Blank (unmeasured)
        # omits the sentence entirely rather than printing a placeholder date.
        # InvariantCulture/RoundtripKind (271's idiom): a culture-sensitive parse can read an
        # ISO date day-for-month. The age is floored and clamped so a clock skew cannot print
        # a negative number.
        $lastActNote178 = ''
        if (-not [string]::IsNullOrWhiteSpace($ctx.PbiLastActivityUtc)) {
            $lastParsed178 = [datetime]::MinValue
            if ([datetime]::TryParse([string]$ctx.PbiLastActivityUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$lastParsed178)) {
                $lastUtc178 = $lastParsed178.ToUniversalTime()
                $lastAge178 = [int][math]::Max(0, [math]::Floor(([datetime]::UtcNow - $lastUtc178).TotalDays))
                $lastDate178 = $lastUtc178.ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
                $lastActNote178 = " Last Power BI activity: $lastDate178 ($(Get-LoaCountPhrase -Count $lastAge178 -Singular 'day' -Plural 'days') ago)."
            }
        }

        # -- verdict 3: an unclassifiable workspace -- evidence gap, never a determination -
        # No id at all, an id the workspace inventory could not answer for, or a footprint that
        # never left a personal workspace. In none of those cases does the audit know the
        # content is outside Premium Per User: it knows it could not check. So the card states
        # that, books nothing, stamps nothing, and asks for the one confirmation that would
        # settle it (176's evidence-gap class precedent). The personal case comes LAST of the
        # three, so a run that also touched an unresolved workspace keeps the stronger gap.
        $personalOnly178 = ($touched178.Count -gt 0) -and ($unresolved178 -eq 0) -and ($classified178 -eq 0) -and ($personal178 -gt 0)
        if ($touched178.Count -eq 0 -or $unresolved178 -gt 0 -or $personalOnly178) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'PBI_PPU_UNRESOLVED'; $rec.Tier = 2; $rec.Confidence = 'Review'; $rec.Savings = 0
            $gap178 = if ($touched178.Count -eq 0) {
                " The activity log did not record which workspace the content came from, so its capacity mode could not be checked."
            }
            elseif ($personalOnly178 -and $personal178 -eq 1) {
                " This account's Power BI activity was only in its personal workspace, where Premium Per User features cannot be measured from the activity log."
            }
            elseif ($personalOnly178) {
                " This account's Power BI activity was only in personal workspaces, where Premium Per User features cannot be measured from the activity log."
            }
            elseif ($unresolved178 -eq 1) {
                " One workspace is not in the tenant's workspace inventory, or is on a capacity the admin API did not return, so its mode is unknown."
            }
            else {
                " $unresolved178 workspaces are not in the tenant's workspace inventory, or are on a capacity the admin API did not return, so their mode is unknown."
            }
            # Only said when there was something to check: on a no-id profile there is not.
            $checked178 = if ($classified178 -eq 1) {
                " The one workspace that could be checked is not a Premium Per User workspace."
            }
            elseif ($classified178 -gt 1) {
                " None of the $(Get-LoaCountPhrase -Count $classified178 -Singular 'workspace') that could be checked is a Premium Per User workspace."
            }
            else { '' }
            # The next step has to match the gap. On a no-id profile there are no workspaces
            # to point at, so naming them would send the reader looking for a list this card
            # does not have; on a personal-only footprint the workspace IS known and it is the
            # feature use that is unmeasurable, so the portal cannot answer it and the holder
            # can.
            $settle178 = if ($touched178.Count -eq 0) {
                " Checking in the Power BI admin portal which workspaces this account uses would settle whether $ppuName178 is required."
            }
            elseif ($personalOnly178) {
                " Confirming with the account holder whether Premium Per User features are in use would settle whether $ppuName178 is required."
            }
            else {
                " Confirming those workspaces in the Power BI admin portal would settle whether $ppuName178 is required."
            }
            # The personal-only gap sentence already ends in "cannot be measured from the
            # activity log", so restating it as "cannot be assessed on this evidence" would be
            # the same claim twice in adjacent bullets.
            $cannotAssess178 = if ($personalOnly178) { '' } else { " The $ppuName178 license cannot be assessed on this evidence." }
            $trunc178 = if ($complete178) { '' } else { "$truncWorkspace178$truncVerify178" }
            $tail178 = if ($ppuPriced178) { $costNote178 } else { $unpricedNote178 }
            $rec.Text = "$lead178$lastActNote178$gap178$checked178$cannotAssess178$settle178$trunc178$tail178"
            return $rec
        }

        # -- verdict 4: every touched workspace is resolved and none is Premium Per User ---
        $rec = [Recommendation]::new()
        $rec.Tag = 'PBI_PPU_TO_PRO'; $rec.Tier = 2
        # Review, never Medium: the map states each workspace's CURRENT capacity mode, and
        # the events are up to $days178 old (Sol, plan review 2026-09-02). The delta is still
        # booked -- it is the conservative saving on the evidence collected -- and the
        # confidence plus the sentence below say what is worth confirming.
        $rec.Confidence = 'Review'
        # The count is of the SHARED workspaces, the only ones whose mode the log can answer
        # for. Where a personal workspace was also touched the word "shared" is what keeps the
        # count honest -- without it the sentence reads as every workspace the account used.
        $none178 = if ($personal178 -gt 0 -and $classified178 -eq 1) {
            " The one shared workspace this account used is not a Premium Per User workspace."
        }
        elseif ($personal178 -gt 0) {
            " None of the $(Get-LoaCountPhrase -Count $classified178 -Singular 'shared workspace') this account used is a Premium Per User workspace."
        }
        elseif ($classified178 -eq 1) {
            " The one workspace this account used is not a Premium Per User workspace."
        } else {
            " None of the $(Get-LoaCountPhrase -Count $classified178 -Singular 'workspace') this account used is a Premium Per User workspace."
        }
        $rule178 = " Premium Per User is only required to work in Premium Per User workspaces. On shared capacity a Power BI Pro license is sufficient."
        $modeNote178 = " This reading uses each workspace's current capacity mode."
        # Option 1. The add-on is not a downgrade -- there is no cheaper rung under it -- so
        # it is worded as the removal it actually is.
        $option1178 = if ($isAddon178) {
            " Consider whether this account still needs the Premium Per User add-on, which can be removed while its Power BI Pro license stays."
        } elseif ($holdsPro178) {
            # Same rule as the shelfware card's alternative: on a co-hold the move is a
            # release, not a purchase, and a separate assessment already prices the Pro.
            " Consider whether the Premium Per User license can be released, leaving the Power BI Pro license this account already holds."
        } else {
            " Consider whether this account could move to a Power BI Pro license."
        }
        # The co-held add-on, named once. It layers Premium Per User features on a Power BI Pro
        # licence, so a footprint that never needed Premium Per User does not need it either --
        # its own price rides the swap figure above.
        $addonAlso178 = if ($coHold178) {
            " The Premium Per User add-on layers the same Premium Per User features on a Power BI Pro license, so consider whether it is still needed."
        } else { '' }
        # Option 2, for a view-only account whose every workspace already qualifies: Fabric
        # (Free) is a further step, NOT booked -- free consumption also needs each report's
        # semantic model on that capacity, which the activity log does not report.
        $option2178 = if ($role178 -eq 'Viewer' -and $allFreeViewable178) {
            " A further step to Fabric (Free) is possible once each report's semantic model is confirmed on that capacity."
        } else { '' }
        $toProStamp178 = @($ppuSku178)
        if ($coHold178 -and $addonPriced178) { $toProStamp178 += $addonSku178 }
        $deltaBook178 = [math]::Round([math]::Max([decimal]0, [decimal]$deltaAnnual178 - $ppuPartialClaimed178), 2)
        if ($complete178 -and $deltaPriced178 -and $deltaBook178 -gt 0) {
            $rec.Text = "$lead178$lastActNote178$none178$rule178$modeNote178$option1178$addonAlso178$option2178$groupNote178$addonGapNote178$residualNote178 Potential annual savings: $eur178$($deltaBook178.ToString('N2'))."
            $rec.Savings = $deltaBook178
            $rec.Metadata = @{ FlaggedSkus = [string[]]$toProStamp178 }
            return $rec
        }
        $rec.Savings = 0
        if ($complete178 -and $deltaPriced178) {
            # The swap is priceable, but a prior card already proposes a larger change for
            # this licence and claimed at least as much. Zero-fork voice, no stamp.
            $rec.Text = "$lead178$lastActNote178$none178$rule178$modeNote178$option1178$addonAlso178$option2178$groupNote178$addonGapNote178$claimedOutNote178"
            return $rec
        }
        if (-not $complete178) {
            $tail178 = if ($ppuPriced178) { $costNote178 } else { $unpricedNote178 }
            $rec.Text = "$lead178$lastActNote178$none178$rule178$modeNote178$option1178$addonAlso178$option2178$truncWorkspace178$truncVerify178$groupNote178$tail178"
            return $rec
        }
        # Complete log, but no figure can honestly be quoted. Each reason is its own sentence
        # and names the licence it is about, so the reader never sees a silent zero.
        $whyNoFigure178 = if (-not $ppuPriced178) { $unpricedNote178 }
            elseif (-not $proPriced178) { $proUnpricedNote178 }
            else { $notCheaperNote178 }
        $rec.Text = "$lead178$lastActNote178$none178$rule178$modeNote178$option1178$addonAlso178$option2178$groupNote178$whyNoFigure178"
        return $rec
    }
}
