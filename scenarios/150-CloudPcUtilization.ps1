# 150-CloudPcUtilization.ps1 - Cloud PC utilization review
# Source: M365-LOA.ps1 lines 6248-6339
# Covers ALL CPC SKUs (Enterprise + Business/Standard), prerequisite check, 14-day recency guard,
# usage data processing, DORMANT CLOUD PC, CLOUD PC REVIEW, DATA GAP sub-paths.
@{
    Tag = 'CLOUD_PC'; Category = 'Cloud PC Review'; Tier = 2; Confidence = 'Medium'; Priority = 150
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer when 010 has claimed this account for license REMOVAL (DISABLED_ACCOUNT /
        # DISABLED_ACCOUNT_REVIEW / DISABLED_SHARED_MAILBOX / INACTIVE_HOLD) -- a Cloud PC
        # reclaim/prerequisite rec on a license already slated for removal is contradictory
        # noise. SHARED_MAILBOX_HOLD is not suppressed (the base license is retained).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Task D2 (2026-07-20 deep review Slice 2), scoped by the final whole-branch review
        # (2026-07-20): a full-cost Tier-1 removal (030/040) already claims the user's entire
        # AnnualCost, so a MONEY-BEARING Cloud PC rec (CPC_NEVER_SIGNED_IN / CPC_LOW_USAGE /
        # CPC_DORMANT) on the same row would be contradictory. CPC_PREREQUISITE (a Tier-3
        # licensing-compliance gap, independent of dormancy) and DATA_GAP are unrelated
        # findings that must stay reachable, so this flag is applied ONLY at the money-bearing
        # utilization-assessment block below, never as a top-of-Evaluate return.
        # 050-NoActivity's right-size path (Metadata.NoActRightsizeSave) is NOT covered by
        # Test-FullCostRemovalClaimed above -- but OutputWriter's savings cap REPLACES the
        # summed Tier-2 total with that single right-size figure whenever it is present, so a
        # co-fired money-bearing 150 rec's euros would silently vanish from the report instead
        # of being summed (the one genuine money loss this task closes). So the NO_ACTIVITY and
        # BACKGROUND_SYNC terms stay PRESENCE-based (full-removal or right-size alike), matching
        # the flat idiom the majority of right-sizers already carry -- BF-051's won't-fix
        # reasoning: on those arms the hatch really does discard whatever this scenario books.
        #
        # Run 20260903_135829 adds the ONE exception. 050's Cloud PC arm sometimes has no
        # cheaper prerequisite-carrying suite to offer at all (E3 costs more than the held
        # suite, or the target is unpriced): it books nothing, and its Tier-1 card was both
        # zeroing the row through the hatch and holding the primary slot while this scenario
        # deferred on it, so a Cloud PC idle for 399 days was claimed by nobody. That arm now
        # drops to Tier 2 and stamps Metadata.CpcSeatReleased, which is the explicit hand-off
        # this term reads. Keyed on the STAMP, not on Tier or Savings: the released seat is a
        # deliberate hand-off from the one scenario that could otherwise claim it, and no other
        # NO_ACTIVITY arm may opt into it by accident. Property-guarded exactly like
        # Helpers.psm1's Test-AnyFullRemovalClaimed -- a prior rec from a hand-built fixture or a stand-in
        # scenario need not carry a Metadata dictionary at all.
        $noActUnreleased150 = $false
        foreach ($naTag150 in 'NO_ACTIVITY', 'BACKGROUND_SYNC') {
            if (-not $priorResults.ContainsKey($naTag150)) { continue }
            $unreleased150 = @($priorResults[$naTag150] | Where-Object {
                $mdProp150 = $_.PSObject.Properties['Metadata']
                -not ($mdProp150 -and ($mdProp150.Value -is [System.Collections.IDictionary]) -and
                      $mdProp150.Value.ContainsKey('CpcSeatReleased') -and
                      $mdProp150.Value['CpcSeatReleased'] -eq $true)
            })
            if ($unreleased150.Count -gt 0) { $noActUnreleased150 = $true; break }
        }
        # GUEST_REVIEW (2026-09-03 same-seat sweep): 125-GuestReview books the guest's
        # residual whole stack, and the Cloud PC licence is part of it -- but 125 runs at
        # Priority 125, BEFORE this scenario, so its Get-PriorClaimedSkus netting cannot
        # see this card's claim and it emits no tag the terms above see. It matters more here
        # since the same sweep stopped 050 assessing guests at all: the released-seat hatch
        # this file hands off to no longer exists on a guest seat, so without this term a
        # Cloud PC figure would sit beside 125's whole-stack reclaim with nothing netting it.
        #
        # SAVINGS-AWARE (class-(a) rule), unlike the NO_ACTIVITY term above -- that one is
        # presence-based because OutputWriter's hatch discards whatever this scenario books,
        # which is not true of 125's Savings-0 arms: there this card's euros survive and the
        # finding stands.
        $guestReviewClaimed150 = $priorResults.ContainsKey('GUEST_REVIEW') -and
            (@($priorResults['GUEST_REVIEW'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)
        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up; found in round 1):
        # 130 books this whole stack, the Cloud PC included, against one Exchange plan, so a
        # Cloud PC reclaim beside it books euros that replacement already counts -- an idle Cloud
        # PC beside M365 E3 on a POP3-only account read 886.44 + 452.40 on a 928.44 stack. It
        # joins this money flag only, like the GUEST_REVIEW term: the prerequisite and data-gap
        # notices claim nothing. Savings-aware.
        $legacyReplacementBooked150 = Test-LegacyServiceReplacementBooked $priorResults
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim; Fable round 1):
        # 135's Mail Contact conversion frees this whole stack, the Cloud PC included -- an idle Cloud PC
        # beside M365 E3 on a forward-only mailbox read 928.44 + 452.40 on a 928.44 stack. It joins this
        # money flag only, like the two terms above. Savings-aware.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        $forwardingReclaimBooked150 = Test-ForwardingReclaimBooked $priorResults -HoldSafe
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        $deferMoneyToRemoval = (Test-FullCostRemovalClaimed $priorResults -HoldSafe) -or $noActUnreleased150 -or $guestReviewClaimed150 -or $legacyReplacementBooked150 -or $forwardingReclaimBooked150
        # BF-012 (2026-08-14): twin of 100-CopilotAdoption's own flag -- see its comment for
        # the full rationale. ONBOARDING_WATCH marks a 30-59-day-old account whose zero usage
        # is expected provisioning lag; without this, a new hire whose Cloud PC has simply not
        # been connected to yet was booked as a full-cost reclaim. Deliberately a SEPARATE
        # flag: the $deferMoneyToRemoval terms all name a claimant that absorbs the euros, so
        # suppressing the card is right there; the watch card absorbs nothing, so suppressing
        # here would delete the finding and the at-risk spend would appear nowhere. Hedge
        # instead (RC1/RC2 shape). Presence-based -- the watch card is always Savings=0.
        $onboardingWatch = $priorResults.ContainsKey('ONBOARDING_WATCH')
        $onboardingWatchNote = " This account is still inside its onboarding window, so the absence of Cloud PC connections is expected provisioning lag rather than evidence of an unused license -- no saving is claimed here. Re-check once the account passes 60 days."

        # Detect ALL Cloud PC SKUs (not just Enterprise)
        #
        # The pattern also matches the Windows 365 shared-pool part numbers (Windows_365_S_*), which the catalogue lists as tenant-level
        # (a pool bought for the tenant, never a per-user cost: Build-UserContext keeps them out of MonthlyCost, and a pool has no
        # per-user usage row). This card assesses a user's OWN Cloud PC by its usage and its price, so Test-SkuIsAssessable (the class rule
        # of 2026-10-12) keeps a pool out of the list every price below is read from; a seat that holds nothing else gets no card. 050
        # keeps the pool in ITS list -- its blockers are about what the seat depends on -- and skips it only when it prices and names.
        $userCpcSkus = @($ctx.SkuList | ForEach-Object { $_ -replace '[\u200B\uFEFF]', '' } | Where-Object { $_ -match '^(CPC_|Windows_365_)' -and (Test-SkuIsAssessable -Sku $_) })
        if ($userCpcSkus.Count -eq 0) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # -- Cloud PC Enterprise prerequisite check --
        $userEntCpcSkus = @($userCpcSkus | Where-Object { Test-CpcEnterpriseSku $_ })
        if ($userEntCpcSkus.Count -gt 0) {
            # A Cloud PC is a PERSON's, so the Intune and Entra ID P1 prerequisites are read from the licences that cover the person: a Teams Rooms licence is a DEVICE licence, and its
            # row (Teams Rooms Pro names both) is not evidence that the person holds them (owner ruling 2026-11-21, rooms follow-up 2). Helpers' Get-LoaPersonalEffectiveSkuSet is the
            # account's own set for a room device and for an account with no Teams Rooms licence, so only an account holding one reads differently. The Windows leg below keeps the
            # account's own set: no Teams Rooms row names a Windows entitlement.
            $personalSet150 = Get-LoaPersonalEffectiveSkuSet -Ctx $ctx -Tenant $tenant
            $hasIntuneReq  = $personalSet150.Contains("INTUNE_A")
            $hasEntraP1Req = ($personalSet150.Contains("AAD_PREMIUM") -or $personalSet150.Contains("AAD_PREMIUM_P2"))
            # BF-058: this fallback tested RAW SkuList spellings, so the modern MICROSOFT365_E3
            # / MICROSOFT365_E5 partnumbers never matched -- they alias to SPE_E3/SPE_E5 and
            # genuinely entitle Windows Enterprise, but carry no WIN token in their
            # suiteIncludes (neither does SPE_E3 itself, which is exactly why this regex
            # fallback exists rather than an EffectiveSkuSet check) and have no
            # planCapabilities entry either. A Cloud PC Enterprise holder on M365 E3 was
            # therefore told, as a High-confidence Tier-3 compliance finding, that Windows
            # 10/11 Enterprise was missing. Resolve through PlanCapabilityAliases for the
            # MEMBERSHIP TEST only, held-OR-canonical so the test can only WIDEN and a spelling
            # absent from the alias map still matches on its raw form (PR #146/#153 idiom).
            #
            # PR #158: that held-OR-canonical pattern match now lives in Helpers as
            # Test-SkuEntitlesWindowsEnterprise, because 255/256/265's Cloud PC guards need
            # the SAME answer (via Get-CpcPrereqSurvivors) and a second copy is the drift
            # class this repo has been bitten by before. The helper's docstring carries the
            # Microsoft Learn citation for the SKU list, including why Business Premium
            # belongs on it despite SPB.planCapabilities.WindowsEnterprise being false. The
            # three EffectiveSkuSet token checks stay here: they read the EXPANDED set (a
            # different mechanism from the SKU-name test) and are unchanged.
            $hasWinEntReq  = ($ctx.EffectiveSkuSet.Contains("WIN10_PRO_ENT_SUB") -or
                              $ctx.EffectiveSkuSet.Contains("WIN10_VDA_E5") -or
                              $ctx.EffectiveSkuSet.Contains("WIN10_VDA_E3") -or
                              @($ctx.SkuList | Where-Object {
                                  Test-SkuEntitlesWindowsEnterprise -Sku $_ -SkuData $tenant.SkuData
                              }).Count -gt 0)
            $missingPrereqs = @()
            if (-not $hasIntuneReq)  { $missingPrereqs += "Microsoft Intune" }
            if (-not $hasEntraP1Req) { $missingPrereqs += "Entra ID P1" }
            if (-not $hasWinEntReq)  { $missingPrereqs += "Windows 10/11 Enterprise" }
            if ($missingPrereqs.Count -gt 0) {
                $cpcEntFriendly = ($userEntCpcSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
                $missingStr = $missingPrereqs -join ", "
                $rec = [Recommendation]::new()
                $rec.Tag = 'CPC_PREREQUISITE'; $rec.Category = 'Licensing Compliance Gap'
                $rec.Text = "Windows 365 Enterprise ($cpcEntFriendly) requires $missingStr as prerequisite license(s). A qualifying bundle (M365 E3, E5, F3, or Business Premium) covers all prerequisites -- or add the missing standalone license(s) individually."
                $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 3
                $results.Add($rec)
            }
        }

        # -- 14-day recency guard - skip utilization recs if user connected recently --
        $lookups = $tenant.Lookups
        $cpcDaysLkp = if ($tenant.ContainsKey('LkpCloudPcDaysSinceSignIn')) { $tenant.LkpCloudPcDaysSinceSignIn } else { $null }
        $upn = $ctx.UPN
        $cpcRecentConnection = $false
        if ($cpcDaysLkp -and $cpcDaysLkp.ContainsKey($upn) -and $cpcDaysLkp[$upn] -lt 14) {
            $cpcRecentConnection = $true
        } elseif (-not $cpcDaysLkp -or -not $cpcDaysLkp.ContainsKey($upn)) {
            # Fallback: Entra sign-in when CPC-specific data is missing.
            #
            # BF-075: an Entra sign-in is a proxy for a Cloud PC connection, never proof of
            # one -- Outlook on a laptop yesterday sets DaysSinceSignIn to 1 while the Cloud PC
            # sits untouched. That proxy is acceptable while the connection question is merely
            # UNMEASURED, but CpcNeverSignedIn is a measured POSITIVE answer to it: Graph
            # reported the Cloud PC has never been connected to since provisioning. This flag
            # is precisely reachable here, not theoretical -- SkuInventory.psm1:293-311 fills
            # LkpCloudPcDaysSinceSignIn only from a LastActiveTime, which a never-connected
            # Cloud PC does not have, while LkpCloudPcNeverSignedIn is populated independently.
            # So the never-signed-in seat is exactly the seat that lands in this fallback, and
            # the proxy was suppressing every utilization rec AND the DATA_GAP notice for it.
            #
            # Positive-form and fail-open by construction: CpcNeverSignedIn defaults to $false
            # when the lookup has no entry (UserContext.psm1:637), so an account with no Cloud
            # PC signal at all keeps today's behaviour exactly. Only a measured 'never
            # connected' disarms the proxy.
            # DaysSinceSignIn is [object] holding an [int] or "" (Classes.psm1:59). The former
            # guard tested `-ne ''`, and PowerShell coerces the empty string to 0 for that
            # comparison, so `0 -ne ''` is FALSE: the whole proxy was DEAD for anyone who signed in
            # TODAY, and those seats fell through to the money block. That is live money -- it is
            # why a same-day seat (0 days) booked a full-cost reclaim while a 1-day seat was
            # correctly silent. Same measured-zero-vs-unmeasured class this file is fixing, and the
            # correct idiom already sits at 215-WindowsLicenseWaste.ps1:50. Direction: this makes
            # the proxy STRICTER about suppressing, so it can only ever remove money, never add it.
            if ($ctx.SignInDataLoaded -and -not $ctx.CpcNeverSignedIn -and -not [string]::IsNullOrWhiteSpace([string]$ctx.DaysSinceSignIn) -and [int]$ctx.DaysSinceSignIn -lt 14) {
                $cpcRecentConnection = $true
            }
        }

        # -- DATA GAP when Cloud PC usage API failed --
        $cloudPcUsageLoaded = if ($tenant.ContainsKey('CloudPcUsageLoaded')) { $tenant.CloudPcUsageLoaded } else { $false }
        # Deliberately NOT gated on $cpcRecentConnection. That proxy is documented above as "a
        # proxy for a Cloud PC connection, never proof of one", acceptable while the connection
        # question is merely UNMEASURED. When the flag is false we KNOW it is unmeasured
        # tenant-wide, so using a recent Entra sign-in to suppress the notice that says exactly
        # that is circular -- and it silenced 15 of 18 seats on the run that surfaced this,
        # including the one whose card contradicted itself. The money block below keeps the proxy.
        if (-not $cloudPcUsageLoaded) {
            $cpcFriendlyGap = ($userCpcSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
            $rec = [Recommendation]::new()
            $rec.Tag = 'DATA_GAP'; $rec.Category = 'Data Gap'
            # Priority in the informational band (adversarial review on PR #249): this is a
            # Tier-3 collection notice, not a finding. At the definition's 150 it outranked
            # 050's released Cloud PC card (151) on any run where this API failed, so every
            # such seat was filed under 'Data Gap' instead of its zero-activity finding --
            # the same principle that moved the overlap card to 281.
            $rec.Priority = 282
            $rec.Text = "Cloud PC is provisioned ($cpcFriendlyGap) but the usage hours API did not return data for this tenant -- utilization cannot be assessed automatically. Check usage in the Intune admin center."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 3
            $results.Add($rec)
        }

        # -- Utilization assessment when usage data is loaded -- money-bearing (every branch
        # inside books CPC_NEVER_SIGNED_IN / CPC_LOW_USAGE / CPC_DORMANT), so it is deferred
        # when a full-cost removal already claimed this account (see $deferMoneyToRemoval
        # above); CPC_PREREQUISITE and DATA_GAP above are NOT gated on this flag.
        if ($cloudPcUsageLoaded -and -not $cpcRecentConnection -and -not $deferMoneyToRemoval) {
            # BF-012: mark where this block's recs start so the onboarding-watch hedge below
            # can neutralise ALL of them uniformly. Done as a post-pass over the block's own
            # output rather than a fourth copy of the hedge inside each branch: the block has
            # three money-bearing emission points today (the low-usage downsize, the
            # zero-hours arm, and the no-usage-row arm), and a per-branch edit would leave any
            # future fourth branch silently un-hedged.
            $cpcRecStartIndex = $results.Count
            [decimal]$cpcMonthlyCost = 0
            foreach ($csku in $userCpcSkus) { $cpcMonthlyCost += Get-SkuMonthlyPrice $csku }
            $cpcAnnualCost = [math]::Round($cpcMonthlyCost * 12, 2)
            $cpcFriendly = ($userCpcSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "

            # BF-153: CPC_LVL_* is a genuine Cloud PC Enterprise spelling (Test-CpcEnterpriseSku
            # accepts it, and the catalogue carries friendly names for it) with no row in
            # M365SkuPricing.csv. The two absence-based blocks below (0 connected hours, and no
            # usage row for the user at all) therefore rendered
            # "(EUR 0.00/mo) ... Annual cost: EUR 0.00" at High/Medium confidence -- a confident
            # reclaim of a real product quoting zero euros. Switch the price parenthetical and
            # the money tail to the repo's unpriced convention (100-CopilotAdoption's BF-127
            # shape) and demote to Review: an unpriced reclaim cannot be High. No booked figure
            # moves -- Savings on those arms is $cpcAnnualCost, which is already 0 when unpriced.
            #
            # BF-161: the under-10-hours arm below IS routed through these now. It was
            # exempted on the reasoning that its own Get-CpcFamilyFloorPrice guard already
            # lands an unpriced holder on a truthful Savings=0/Review card (RC1 ord 54) --
            # true of the MONEY and the confidence, but not of the PROSE: that card still
            # opened "(EUR 0.00/mo)" and closed "a full reclaim would free EUR 0.00/yr ...
            # Annual cost: EUR 0.00", three fabricated zeros about a real product. Six
            # catalogued Cloud PC spellings have no price row and only one of them is
            # CPC_LVL_*, so the routing is keyed on $cpcPriced, never on a partnumber literal.
            $cpcPriced = $cpcMonthlyCost -gt 0
            # cubic PR #184 (FU-08): the SUM being positive does not mean every held Cloud PC
            # is priced -- a mixed priced+unpriced holder was rendering a PARTIAL total as the
            # account's full Cloud PC cost at High confidence. Determined per held SKU: any
            # unpriced spelling beside a priced one discloses the gap (the <10h arm's
            # $cpcPartialNote family) and holds the absence-based arms at Review -- a partial
            # figure cannot carry High. Single-priced and single-unpriced holders are
            # byte-identical (the controls pin both).
            $cpcUnpricedHeld150 = @($userCpcSkus | Where-Object { (Get-SkuMonthlyPrice $_) -le 0 })
            $cpcFullyPriced = $cpcPriced -and ($cpcUnpricedHeld150.Count -eq 0)
            $cpcMixedNote = if ($cpcPriced -and $cpcUnpricedHeld150.Count -gt 0) {
                " Note: at least one held Cloud PC configuration is not in the price catalogue, so the figures shown cover only the priced configuration(s) -- confirm the full cost before acting."
            } else { "" }
            $cpcPriceTag = if ($cpcPriced) {
                "($([char]0x20AC)$($cpcMonthlyCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo)"
            } else { "(not in the current price list)" }
            $cpcCostTail = if ($cpcPriced) {
                # PR S6 (Task 7, filed from PR S5's review) -- MONEY SENTENCE LAST. The
                # mixed priced/unpriced disclosure trailed the per-SKU "Annual cost:"
                # sentence, so extractAmount -- which only lifts a TRAILING money sentence --
                # left the figure buried in a bullet on exactly the multi-Cloud-PC holders
                # whose figure needs the disclosure. Order only: the label, the figure and
                # the no-day-count window wording (RC1/RC6) are untouched.
                "$cpcMixedNote Annual cost: $([char]0x20AC)$($cpcAnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))."
            } else {
                " No annual cost is shown because this Cloud PC has no row in the current price list -- confirm its cost before acting."
            }

            # Activity context
            $cpcActivityParts = @()
            # Same coercion class as :127 above -- a Cloud PC connected TODAY silently dropped
            # its "last connection 0 days ago" note. Text-only, but it is the same defect.
            if (-not [string]::IsNullOrWhiteSpace([string]$ctx.CpcDaysSinceSignIn)) {
                $cpcD2 = $ctx.CpcDaysSinceSignIn; $cpcActivityParts += "last Cloud PC connection $cpcD2 day$(if ([int]$cpcD2 -ne 1) {'s'}) ago"
            }
            if ($ctx.LastSignIn -ne '') {
                $cpcActivityParts += "last Entra sign-in $($ctx.LastSignIn) ($($ctx.DaysSinceSignIn) day$(if ([int]$ctx.DaysSinceSignIn -ne 1) {'s'}) ago)"
            } elseif ($ctx.SignInDataLoaded) {
                $cpcActivityParts += "no Entra sign-in on record"
            }
            $cpcActivityStr = if ($cpcActivityParts.Count -gt 0) { " Activity: $($cpcActivityParts -join '; ')." } else { "" }

            # Workload context: what M365 services the user IS active in
            $cpcWlParts = [System.Collections.Generic.List[string]]::new()
            if ($ctx.EmailTotal -gt 0) { [void]$cpcWlParts.Add("$(Get-LoaCountPhrase -Count $ctx.EmailTotal -Singular 'email' -Plural 'emails')") }
            if ($ctx.TeamsTotal -gt 0) { [void]$cpcWlParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsTotal -Singular 'Teams action')") }
            if ($ctx.ODTotal -gt 0) { [void]$cpcWlParts.Add("$(Get-LoaCountPhrase -Count $ctx.ODTotal -Singular 'OneDrive action')") }
            $cpcWlNote = if ($cpcWlParts.Count -gt 0) { " ($($cpcWlParts -join ', '))" } else { "" }
            # RC6 ord 53: "the user is active in other M365 services" was asserted
            # unconditionally, regardless of whether any counter actually supported it --
            # gate the claim on real evidence, with an honest fallback when none exists.
            $cpcActivityClaim = if ($cpcWlParts.Count -gt 0) {
                "the user is active in other M365 services$cpcWlNote"
            } else {
                "no measured Exchange, Teams, or OneDrive activity was found either"
            }

            $cpcNeverNote = if ($ctx.CpcNeverSignedIn) {
                " This Cloud PC has never been signed into since provisioning."
            } else { "" }

            $lkpCpcHours = if ($tenant.ContainsKey('LkpCloudPcUsageHours')) { $tenant.LkpCloudPcUsageHours } else { $null }

            # A row of the report whose hours cell could not be read (blank, text, a JSON null) is not 0 hours and is not
            # "no row" either (owner, 2026-12-29). The collector marks such a user in LkpCloudPcUsageUnread; the hours it
            # could read on the user's other Cloud PCs stay in the hours lookup only when they are above 0 (a lower bound).
            #   10 hours or more read elsewhere : no card, as for any user at 10 hours or more.
            #   every row says never signed in  : that column is its own measured answer, so the Cloud PC is booked on it.
            #   anything else                   : one notice at EUR 0 and no money card. This includes under 10 hours read
            #                                     on another Cloud PC: a downsize would rest on a sum that is incomplete.
            # A tenant context without the key (an older caller) reads as nobody unread.
            $lkpCpcUnread = if ($tenant.ContainsKey('LkpCloudPcUsageUnread')) { $tenant.LkpCloudPcUsageUnread } else { $null }
            $cpcUnread150 = if ($lkpCpcUnread -is [System.Collections.IDictionary] -and $lkpCpcUnread.ContainsKey($upn)) { $lkpCpcUnread[$upn] } else { $null }
            $cpcUnreadNotice150 = $false

            if ($null -ne $cpcUnread150) {
                $cpcReadHours150 = if ($lkpCpcHours -and $lkpCpcHours.ContainsKey($upn)) { $lkpCpcHours[$upn] } else { $null }
                $cpcEveryNeverSignedIn150 = ($cpcUnread150 -is [System.Collections.IDictionary]) -and ($cpcUnread150['EveryNeverSignedIn'] -eq $true)
                if ($null -ne $cpcReadHours150 -and $cpcReadHours150 -ge 10) {
                    # Use is shown by the hours that were read.
                } elseif ($null -eq $cpcReadHours150 -and $cpcEveryNeverSignedIn150) {
                    $rec = [Recommendation]::new()
                    $rec.Savings = $cpcAnnualCost
                    $rec.Tag = 'CPC_NEVER_SIGNED_IN'
                    $rec.Category = 'Dormant Cloud PC'
                    # Same evidence rule as the 0-hour arm: the user's own dormancy is a second signal, and a figure that
                    # is not fully priced cannot carry more than Review.
                    $rec.Confidence = if (-not $cpcFullyPriced) { 'Review' } elseif ($ctx.IsDormant -or ($ctx.SignInDataLoaded -and $ctx.LastSignIn -eq '')) { 'High' } else { 'Medium' }
                    $rec.Text = "$cpcFriendly $cpcPriceTag has never been signed into since provisioning, according to the Cloud PC connection report. The report returned no readable connected hours for it.$cpcActivityStr The Cloud PC license may be a candidate for removal or reassignment.$cpcCostTail"
                    $results.Add($rec)
                } else {
                    $cpcUnreadNotice150 = $true
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'DATA_GAP'; $rec.Category = 'Data Gap'
                    # The informational band, like the tenant-wide notice above: a card at EUR 0 must not take the primary slot.
                    $rec.Priority = 282
                    $rec.Text = "Cloud PC is provisioned ($cpcFriendly) but the Cloud PC connection report returned no readable connected hours for at least one Cloud PC of this account -- utilization cannot be assessed automatically. Check usage in the Intune admin center."
                    $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 3
                    $results.Add($rec)
                }
            } elseif ($lkpCpcHours -and $lkpCpcHours.ContainsKey($upn)) {
                $cpcHours = $lkpCpcHours[$upn]
                if ($cpcHours -eq 0) {
                    $rec = [Recommendation]::new()
                    $rec.Savings = $cpcAnnualCost
                    # RC6 ord 55: "in the last 90 days" was hardcoded -- TotalUsageInHour has no
                    # date-range parameter anywhere in the collection call (SkuInventory.psm1
                    # sends only select/top/skip), so the window is fixed by the API, not by
                    # -ReportPeriod. Mirrors RC1 ord 54's already-shipped phrasing (:151/:156).
                    # BF-142: a dormant / never-connected Cloud PC is a DIFFERENT finding
                    # from the low-usage right-size this scenario defaults to, so it gets its
                    # own Category (030's ONBOARDING_WATCH precedent). KEEP IN LOCKSTEP with
                    # M365-Heatmap.ps1's '^dormant.cloud.pc$' tile CatKey.
                    #
                    # 2026-08-28: the tag is decided by the MACHINE, not by the human. This
                    # block is reached only on a MEASURED zero -- Graph returned a row for this
                    # Cloud PC and it recorded no connected time -- and that is a fact about the
                    # machine whatever its owner does in Entra. The gate used to be the user's
                    # own dormancy, which made CPC_DORMANT / CPC_NEVER_SIGNED_IN structurally
                    # UNREACHABLE for anyone who signs in: on the first run that ever produced
                    # real hours, all 7 zero-hour machines were filed CPC_LOW_USAGE -- the label
                    # for the 1-9.9 band -- the exec summary's "Dormant Cloud PC (0 hours)" row
                    # read 0, and two machines whose own card says "never been signed into since
                    # provisioning" were described as low usage. The file's own BF-142 note above
                    # already stated the intent; only the discriminator was wrong, and it could
                    # not be observed until PR #208 made hours arrive.
                    $rec.Tag = if ($ctx.CpcNeverSignedIn) { 'CPC_NEVER_SIGNED_IN' } else { 'CPC_DORMANT' }
                    $rec.Category = 'Dormant Cloud PC'
                    # The user's OWN dormancy still selects the wording and the confidence --
                    # it is real corroborating evidence, just not what the tag turns on. Two
                    # independent signals (machine idle AND human absent) genuinely are stronger
                    # than one, and Confidence means evidence strength in this repo.
                    if ($ctx.IsDormant -or ($ctx.SignInDataLoaded -and $ctx.LastSignIn -eq '')) {
                        # BF-153: an unpriced Cloud PC cannot carry a High-confidence reclaim.
                        $rec.Confidence = if ($cpcFullyPriced) { 'High' } else { 'Review' }
                        $rec.Text = "$cpcFriendly $cpcPriceTag has 0 connected hours in the Cloud PC connection report's recent window and no recent sign-in activity.$cpcNeverNote$cpcActivityStr The Cloud PC license may be a candidate for removal or reassignment.$cpcCostTail"
                    } else {
                        # BF-153: Review when the held Cloud PC has no price row (see $cpcPriced above).
                        $rec.Confidence = if ($cpcFullyPriced) { 'Medium' } else { 'Review' }
                        # BF-075: $cpcNeverNote is rendered here as well as on the dormant arm
                        # above. This arm is precisely the one the BF-075 fix makes reachable --
                        # a user active in Entra whose Cloud PC has never been connected to --
                        # and omitting the strongest evidence the card now has would leave the
                        # reader with '0 connected hours' and no explanation of why. Additive:
                        # the note is empty for every account without the flag.
                        $rec.Text = "$cpcFriendly $cpcPriceTag has 0 connected hours in the Cloud PC connection report's recent window, but $cpcActivityClaim.$cpcNeverNote$cpcActivityStr Consider whether the Cloud PC is still needed.$cpcCostTail"
                    }
                    $results.Add($rec)
                } elseif ($cpcHours -lt 10) {
                    $cpcHoursRound = [math]::Round($cpcHours, 1)
                    # RC1 ord 54: low-but-REAL usage is positive evidence FOR downsizing, not
                    # for a full reclaim -- the old branch said "downsizing may be worth
                    # exploring" while booking the FULL Cloud PC cost as Savings. Book the
                    # conservative same-family downsize delta instead (095's Visio downgrade-
                    # delta precedent), price-guarded via Get-CpcFamilyFloorPrice: only SKUs
                    # where BOTH the held price and the family floor resolve contribute;
                    # unpriced / already-smallest -> Savings 0 + Review (never-invent-prices).
                    # WINDOW WORDING (self-review 2026-07-10): TotalUsageInHour comes from the
                    # Cloud PC aggregated remote-connection report, whose window is fixed by the
                    # API (SkuInventory.psm1 sends only select/top/skip -- no time filter) and is
                    # NOT governed by -ReportPeriod. The sentence therefore claims no specific
                    # day-count window; RC6 ord 55 owns the sibling branches' hardcoded "90 days"
                    # and must NOT "fix" them to a ReportPeriod token either.
                    [decimal]$cpcDownsizeMonthly = 0
                    $cpcDeltaUnresolved = $false
                    foreach ($csku in $userCpcSkus) {
                        $cpcHeldPrice = Get-SkuMonthlyPrice $csku
                        $cpcFloorPrice = Get-CpcFamilyFloorPrice -Sku $csku
                        if ($cpcHeldPrice -le 0 -or $null -eq $cpcFloorPrice) { $cpcDeltaUnresolved = $true; continue }
                        $cpcDownsizeMonthly += [math]::Max([decimal]0, $cpcHeldPrice - $cpcFloorPrice)
                    }
                    $cpcDownsizeAnnual = [math]::Round($cpcDownsizeMonthly * 12, 2)
                    # Mixed multi-CPC holder: an unpriced configuration contributes 0 to the delta
                    # (conservative) but must be DISCLOSED next to a partial delta, not silently
                    # narrated away (self-review 2026-07-10).
                    #
                    # BF-161: the delta-only disclosure is kept ONLY for the case $cpcMixedNote
                    # does not already cover. When an unpriced configuration is held beside a
                    # priced one, $cpcCostTail below now carries $cpcMixedNote, whose claim is
                    # strictly stronger ("the figures shown cover only the priced
                    # configuration(s)" -- and the delta is one of those figures), so rendering
                    # both would say the same thing twice and understate it once. The residual
                    # case is a held config that IS priced but resolves no family floor, where
                    # only the delta is affected and the totals are complete.
                    $cpcPartialNote = if ($cpcDeltaUnresolved -and $cpcUnpricedHeld150.Count -eq 0) { ' Note: at least one held Cloud PC configuration is not in the price catalogue and is not included in this delta.' } else { '' }
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'CPC_LOW_USAGE'
                    if ($cpcDownsizeAnnual -gt 0) {
                        # BF-161: gated on $cpcFullyPriced exactly as the two absence arms are
                        # (BF-153/FU-08). A mixed priced+unpriced holder's $cpcMonthlyCost /
                        # $cpcAnnualCost are PARTIAL totals narrated as the account's Cloud PC
                        # cost -- a partial figure cannot carry Medium confidence.
                        $rec.Confidence = if ($cpcFullyPriced) { 'Medium' } else { 'Review' }
                        $rec.Savings = $cpcDownsizeAnnual
                        if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Alternative=$cpcAnnualCost; Complete=$cpcFullyPriced } }
                        # BF-161: the price parenthetical and the money tail go through the
                        # shared $cpcPriceTag / $cpcCostTail the absence arms already use,
                        # instead of interpolating the raw figures. Keyed on $cpcPriced, NEVER
                        # on a CPC_LVL_ literal: six catalogued Cloud PC spellings have no
                        # M365SkuPricing.csv row and five of them are not CPC_LVL_*, so a
                        # literal-keyed fix would miss most of the population it exists for.
                        $rec.Text = "$cpcFriendly $cpcPriceTag shows only $cpcHoursRound connected hours in the Cloud PC connection report's recent window.$cpcActivityStr Downsizing to the smallest configuration in the same Cloud PC family may be worth exploring (approx. $([char]0x20AC)$($cpcDownsizeAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr lower), or reclaiming the Cloud PC entirely ($([char]0x20AC)$($cpcAnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr) if it is no longer needed.$cpcPartialNote$cpcCostTail"
                    } else {
                        $rec.Confidence = 'Review'
                        $rec.Savings = 0
                        $cpcNoDeltaReason = if ($cpcDeltaUnresolved) { 'the held configuration is not in the price catalogue, so a downsize delta could not be quantified' } else { 'the held configuration is already the smallest in its family, so no downsize delta exists' }
                        # BF-161: this is the arm an entirely-unpriced holder lands on (the
                        # per-SKU price guard above short-circuits every unpriced config), and
                        # it rendered "(EUR 0.00/mo) ... a full reclaim would free EUR 0.00/yr
                        # ... Annual cost: EUR 0.00" -- three fabricated zeros about a real
                        # product. The reclaim clause is dropped rather than reworded when there
                        # is no price: $cpcNoDeltaReason above already states the catalogue gap,
                        # and a second sentence about an unquantifiable reclaim adds nothing.
                        $cpcReclaimClause = if ($cpcPriced) { " (a full reclaim would free $([char]0x20AC)$($cpcAnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr)" } else { "" }
                        $rec.Text = "$cpcFriendly $cpcPriceTag shows only $cpcHoursRound connected hours in the Cloud PC connection report's recent window.$cpcActivityStr Downsizing or reclaiming may be worth exploring, but $cpcNoDeltaReason -- review whether the Cloud PC is still needed$cpcReclaimClause.$cpcCostTail"
                    }
                    $results.Add($rec)
                }
            } else {
                # User has CPC SKU but does NOT appear in usage report
                $rec = [Recommendation]::new()
                $rec.Savings = $cpcAnnualCost
                # 2026-08-28: this arm is NOT the lockstep twin it used to be, and the old
                # comment here said it was. The 0-hour arm above has a MEASURED zero, so its tag
                # keys on the machine. Here the machine's usage is genuinely UNKNOWN -- Graph
                # returned no row for it -- so the user's dormancy remains the only signal
                # available and correctly still selects the tag.
                #
                # The ONE exception is a measured machine fact that survives the missing row:
                # CpcNeverSignedIn is populated independently of the hours lookup
                # (SkuInventory.psm1 parses it from its own column), so when it is set we KNOW
                # the machine was never connected to. Without this the card tagged CPC_LOW_USAGE
                # while its own text said "This Cloud PC has never been signed into since
                # provisioning" -- the contradiction the 0-hour arm just stopped producing.
                if ($ctx.CpcNeverSignedIn -or $ctx.IsDormant -or ($ctx.SignInDataLoaded -and $ctx.LastSignIn -eq '')) {
                    $rec.Tag = if ($ctx.CpcNeverSignedIn) { 'CPC_NEVER_SIGNED_IN' } else { 'CPC_DORMANT' }
                    $rec.Category = 'Dormant Cloud PC'
                    # BF-153: an unpriced Cloud PC cannot carry a High-confidence reclaim.
                    $rec.Confidence = if ($cpcFullyPriced) { 'High' } else { 'Review' }
                    $rec.Text = "$cpcFriendly $cpcPriceTag is provisioned but no connection data was returned for this user, and there is no recent sign-in activity.$cpcNeverNote$cpcActivityStr The license may be a candidate for removal or reassignment.$cpcCostTail"
                } else {
                    # RC6 ord 53: same evidence-gated claim as the CPC_LOW_USAGE branch above.
                    # BF-075 (cubic r1): $cpcNeverNote belongs on this arm too. The BF-075 guard
                    # is what routes a never-connected Cloud PC held by an Entra-active user here
                    # rather than into the dormant arm, so this is the arm most likely to carry
                    # the flag -- and without the note the card says only "no connection data was
                    # returned", which reads as a collection gap when the audit in fact has a
                    # measured answer. Same splice position as the three sibling arms; additive,
                    # empty for every account without the flag.
                    $rec.Tag = 'CPC_LOW_USAGE'
                    # BF-153: Review when the held Cloud PC has no price row (see $cpcPriced above).
                    $rec.Confidence = if ($cpcFullyPriced) { 'Medium' } else { 'Review' }
                    $rec.Text = "$cpcFriendly $cpcPriceTag is provisioned but no connection data was returned for this user, and $cpcActivityClaim.$cpcNeverNote$cpcActivityStr Consider whether the Cloud PC assignment is still needed.$cpcCostTail"
                }
                $results.Add($rec)
            }

            # BF-012: the account is still inside its onboarding window, so a figure that
            # rests on the ABSENCE of Cloud PC usage rests on a premise 030 already ruled
            # inconclusive. Keep those cards -- the Cloud PC and its cost stay named, so the
            # at-risk spend remains visible in the assessment -- but claim nothing and say why.
            #
            # Scoped to the absence-based findings only (cubic review): the CPC_LOW_USAGE
            # DOWNSIZE delta rests on MEASURED usage ("N connected hours"), so the
            # provisioning-lag premise simply does not apply to it -- the user demonstrably
            # used the machine, and right-sizing it to a smaller configuration stays valid
            # advice however new the account is. Zeroing that on onboarding grounds would be
            # incoherent reasoning, not conservatism.
            $cpcUsageIsAbsentOrUnmeasured = -not ($lkpCpcHours -and $lkpCpcHours.ContainsKey($upn) -and $lkpCpcHours[$upn] -gt 0)
            # The unread-hours notice claims nothing and says why itself, so neither hedge below adds its note to it.
            if ($onboardingWatch -and $cpcUsageIsAbsentOrUnmeasured -and -not $cpcUnreadNotice150) {
                for ($i = $cpcRecStartIndex; $i -lt $results.Count; $i++) {
                    $results[$i].Savings    = 0
                    $results[$i].Confidence = 'Review'
                    $results[$i].Text      += $onboardingWatchNote
                }
            }

            # 2026-08-28 -- THE MACHINE-AGE FLOOR. $onboardingWatch above is an ACCOUNT-age
            # signal and 030 only raises it for an account with NO sign-in at all, so a Cloud PC
            # built last week for a long-standing, actively-signing-in employee had no floor
            # under it whatsoever: zero hours read as waste. That gap predates this file's
            # machine-vs-human retag, but the retag RAISES ITS COST -- such a seat used to land
            # on CPC_LOW_USAGE ("Review low-usage Cloud PCs", RiskClass Medium, prerequisite
            # "Usage pattern review with the user") and now lands on CPC_NEVER_SIGNED_IN
            # ("Reclaim never-used Cloud PCs", RiskClass Low, Prerequisites: []), the only one
            # of the three actions with no prerequisite gate. Downgrading the risk of acting on
            # a false positive is not an acceptable side effect of a classification fix.
            #
            # CreatedDate was already in the Graph select and read by nobody; the age is now
            # derived from it. Same shape as the onboarding hedge: the card and its cost stay
            # VISIBLE (the spend is real and may well be waste), but nothing is booked and the
            # reason is stated. Scoped to absence-based findings for the same reason the
            # onboarding hedge is -- measured hours are evidence the machine works, whatever its
            # age, so the downsize delta must not be zeroed here.
            $lkpCpcAge = if ($tenant.ContainsKey('LkpCloudPcCreatedDate')) { $tenant.LkpCloudPcCreatedDate } else { $null }
            $cpcAgeDays = if ($lkpCpcAge -and $lkpCpcAge.ContainsKey($upn)) { $lkpCpcAge[$upn] } else { $null }
            if ($null -ne $cpcAgeDays -and $cpcAgeDays -lt 30 -and $cpcUsageIsAbsentOrUnmeasured -and -not $cpcUnreadNotice150) {
                $cpcNewNote = " NOTE: this Cloud PC was provisioned $cpcAgeDays day(s) ago, so the absence of connection time is expected provisioning lag rather than evidence of an unused license -- no saving is claimed here. Re-check once it passes 30 days."
                for ($i = $cpcRecStartIndex; $i -lt $results.Count; $i++) {
                    $results[$i].Savings    = 0
                    $results[$i].Confidence = 'Review'
                    $results[$i].Text      += $cpcNewNote
                }
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
