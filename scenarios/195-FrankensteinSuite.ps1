# 195-FrankensteinSuite.ps1 - A la carte waste (F-series + add-ons, Basic + Apps)
# Source: M365-LOA.ps1 lines 5471-5518, 5962-5982
# F-series: two-tier threshold (E3 always, Business Premium if not Enterprise tenant)
# Business Basic+Apps: consolidate into Business Standard
@{
    Tag = 'FRANKENSTEIN'; Category = 'Frankenstein Suite'; Tier = 2; Confidence = 'Medium'; Priority = 195
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer when 010 has claimed this account for license REMOVAL (DISABLED_ACCOUNT /
        # DISABLED_ACCOUNT_REVIEW / DISABLED_SHARED_MAILBOX / INACTIVE_HOLD) -- a right-
        # sizing rec on top would contradict it and double-claim savings. NOT suppressed
        # for SHARED_MAILBOX_HOLD: a disabled shared mailbox kept licensed for a hold
        # still benefits from add-on reclaims (the base license stays). Replaces the old
        # blanket -not IsAccountEnabled, which over-suppressed the hold case.
        if (Test-DisabledForRemoval $priorResults) { return $null }
        if ($ctx.SkuList.Count -lt 2) { return $null }
        # Shared mailboxes and room/equipment mailboxes shouldn't carry user licenses
        # at all -- the right finding is shared-mailbox cleanup (scenarios 020/160),
        # not F-vs-E3 frankenstein arithmetic. Firing FRANKENSTEIN_FRONTLINE here
        # produces an "upgrade to E3" rec on an identity that should be unlicensed.
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        # Suppress if already flagged for removal by Tier 1
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against the Business-family
        # branches below (BIZ_PREMIUM_INVERSION, FRANKENSTEIN_BUNDLE) -- their remedy keeps the Exchange plan and archive. The F-series branch
        # (FRANKENSTEIN_FRONTLINE) is not hold-safe: it folds the stack into E3 or Business Premium, which replaces the Kiosk or calendar-only
        # mailbox plan. So each predicate is read twice: the early returns take the hold-safe reading, the F-series branch the default one.
        $dormancyClaim195 = Test-DormancyRemovalPresent $priorResults
        $dormancyClaimHoldSafe195 = Test-DormancyRemovalPresent $priorResults -HoldSafe
        $forwardingClaim195 = Test-ForwardingReclaimBooked $priorResults
        $forwardingClaimHoldSafe195 = Test-ForwardingReclaimBooked $priorResults -HoldSafe
        if ($dormancyClaimHoldSafe195 -or
            (Test-LoaIdleCardPresent $priorResults) -or   # finding 31: one held over recent Copilot use does not count
            $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }
        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up; found in round 1):
        # 130 books this whole stack against one Exchange plan, so a consolidation into Business
        # Premium or Business Standard beside it books euros that replacement already counts --
        # Business Basic beside Apps for business on a POP3-only account read 173.04 + 62.16 on a
        # 215.04 stack. 145, whose booked downgrade puts this file's Business Premium figure on
        # its comparison-only fork, now stands down beside a booked LEGACY_SERVICE too, which on
        # its own released two of these cards on the probe. Savings-aware.
        if (Test-LegacyServiceReplacementBooked $priorResults) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135's Mail
        # Contact conversion frees this whole stack, so a consolidation beside it books euros the
        # conversion already counts; 145 carries the same predicate. Savings-aware.
        # 2026-10-09 hold ruling: the hold-safe reading (see the note above the first gate); the F-series branch below reads the default one.
        if ($forwardingClaimHoldSafe195) { return $null }
        # GUEST_REVIEW (2026-10-04, the guest review beside the legacy-protocol replacement): 125 books
        # replacing this whole stack and runs first, and its increment arm stamps no FlaggedSkus, so
        # nothing nets it here. A consolidation beside it counted the same euros again -- the very
        # 173.04 + 62.16 above, on a guest seat -- on every guest seat that reached one of these cards
        # in the v0.9.230 release sweep (280 seats). On a guest on POP3, where 130's booked replacement
        # used to stand this file down, 130 now books nothing beside the guest review, which released
        # these cards there; this term stands them down on every guest seat. Savings-aware: a guest
        # review at 0 claims nothing.
        if ($priorResults.ContainsKey('GUEST_REVIEW') -and
            (@($priorResults['GUEST_REVIEW'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        $results = [System.Collections.Generic.List[Recommendation]]::new()

        $tenantFamily = if ($tenant.ContainsKey('TenantFamily')) { $tenant.TenantFamily } else { 'Enterprise' }
        # 250-seat safety buffer (300-seat hard limit minus headroom) -- mirrors
        # 190-Arbitrage's cross-family eligibility gate. Gates the FRANKENSTEIN_FRONTLINE
        # F-series -> Business Premium leg below, the only branch in this file that migrates
        # a user INTO the Business family (the BIZ_PREMIUM_INVERSION and FRANKENSTEIN_BUNDLE
        # branches further down are lateral moves WITHIN a Business-family SKU the user
        # already holds, so they carry no seat-cap risk and are left ungated) (seat-cap
        # protection sweep, 2026-07-12).
        $combinedArbitrageSeats = Get-CombinedArbitrageSeats -Tenant $tenant
        $crossFamilyNote = "Note: Business and Enterprise licenses can coexist but require coordination -- 300-seat Business cap, separate app deployment channels, and endpoint configuration alignment apply. Consult your Microsoft partner."

        # -- Frankenstein Frontline - F-series base + expensive add-ons exceeding suite cost --
        # BF-150 -- held-OR-canonical (the PR #146/#153 alias rule). The three raw literals
        # never saw the EEA / COMM spellings of the same three products
        # (Microsoft_365_F3_EEA_(no_Teams) -> SPE_F1, Microsoft_365_F1_EEA_(no_Teams) and
        # M365_F1_COMM -> M365_F1, Office_365_F3_EEA_(no_Teams) -> DESKLESSPACK), so those
        # holders were never assessed by this branch at all. Select-Object -First 1 still
        # yields the HELD spelling, which is what Get-SkuMonthlyPrice and
        # Resolve-SkuFriendlyName below must see -- all four newly reachable spellings carry
        # their own M365SkuPricing.csv row, so the displayed base and add-on figures stay
        # real. Both arms below are Savings=0 hygiene, so no money moves either way.
        $fSeriesSkus = @("SPE_F1","DESKLESSPACK","M365_F1")
        $userFSku = $ctx.SkuList | Where-Object {
            ($_ -in $fSeriesSkus) -or
            ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $fSeriesSkus)
        } | Select-Object -First 1
        # 2026-10-09 hold ruling, fix round 2: this branch moves the stack onto E3 or Business Premium, which replaces the Kiosk or
        # calendar-only mailbox plan, so it is NOT hold-safe -- it reads the DEFAULT readings and stands down beside a hold-stamped removal
        # or conversion exactly as it did before the ruling (the Business-family branches below keep the Exchange plan and stay live).
        if ($userFSku -and -not $dormancyClaim195 -and -not $forwardingClaim195) {
            $fBasePrice = Get-SkuMonthlyPrice $userFSku
            $addOnCost = [math]::Round($ctx.MonthlyCost - $fBasePrice, 2)
            if ($addOnCost -gt 0) {
                $bizPremPrice = Get-SkuMonthlyPrice "SPB"
                $e3Price = Get-SkuMonthlyPrice "SPE_E3"
                $fBaseName = Resolve-SkuFriendlyName $userFSku

                # Not every add-on the user carries is actually included in a target suite
                # (e.g. Copilot, Teams Premium, Visio, Project are NOT part of E3 or Business
                # Premium). Only the add-ons genuinely covered by the target suite justify a
                # "consolidate into 1 SKU" claim -- the rest would keep billing separately on
                # top of the suite. Split the user's non-F-series SKUs into covered/uncovered
                # sets per target suite (data-driven via SuiteIncludes/SkuCoverageAliases,
                # the pattern used by 070-DuplicateDetection) so the comparison and rec text
                # reflect what actually consolidates.
                $suiteIncludes      = if ($tenant.SkuData) { $tenant.SkuData.SuiteIncludes } else { @{} }
                $skuCoverageAliases = if ($tenant.SkuData) { $tenant.SkuData.SkuCoverageAliases } else { @{} }
                # Only licences the row's cost holds: $addOnCost and every sum below are read against $ctx.MonthlyCost, which leaves a
                # tenant-level subscription and a Dynamics 365 app licence out (Test-SkuIsAssessable, the class rule of 2026-10-12).
                # Priced here they were subtracted from a cost they were never in, and named as add-ons whose cost the card quotes.
                $userAddOnSkus      = @($ctx.SkuList | Where-Object { $_ -ne $userFSku -and (Test-SkuIsAssessable -Sku $_) })

                # Components genuinely included in each candidate target suite (data-driven
                # via SuiteIncludes/SkuCoverageAliases, the pattern used by
                # 070-DuplicateDetection) -- resolves aliased standalone SKU part numbers to
                # their canonical form before checking suite membership.
                # Leading comma keeps the else-branch a real (empty) array rather than
                # collapsing to $null under the PowerShell 7.6.2 if/else tail-expression quirk
                # (see 100-CopilotAdoption.ps1). Currently harmless since `-contains` on a
                # null left-hand collection safely returns $false, but kept consistent.
                $e3Components  = if ($suiteIncludes -and $suiteIncludes.ContainsKey('SPE_E3')) { $suiteIncludes['SPE_E3'] } else { , @() }
                $spbComponents = if ($suiteIncludes -and $suiteIncludes.ContainsKey('SPB')) { $suiteIncludes['SPB'] } else { , @() }

                # Tracks whether the E3 branch actually produced a recommendation (not
                # just whether the raw-cost gate was entered) -- gates the Business
                # Premium fallback below so a user whose consolidatable cost falls
                # short of E3 still gets evaluated for BP instead of falling through
                # with no recommendation at all.
                $e3RecAdded = $false
                if ($ctx.MonthlyCost -ge $e3Price -and $e3Price -gt 0) {
                    # Cost meets or exceeds E3 - only worth recommending E3 if the add-ons
                    # driving that cost are actually consolidatable into E3.
                    $uncoveredAddOns = @($userAddOnSkus | Where-Object {
                        $sku = $_
                        $canonical = if ($skuCoverageAliases -and $skuCoverageAliases.ContainsKey($sku)) { $skuCoverageAliases[$sku] } else { $null }
                        -not ($e3Components -contains $sku) -and -not ($canonical -and $e3Components -contains $canonical)
                    })
                    [decimal]$uncoveredAddOnCost = 0
                    foreach ($sku in $uncoveredAddOns) { $uncoveredAddOnCost += Get-SkuMonthlyPrice $sku }
                    $uncoveredAddOnCost = [math]::Round($uncoveredAddOnCost, 2)
                    $consolidatableCost = [math]::Round($ctx.MonthlyCost - $uncoveredAddOnCost, 2)

                    if ($consolidatableCost -ge $e3Price) {
                        $rec = [Recommendation]::new()
                        $rec.Tag = 'FRANKENSTEIN_FRONTLINE'
                        if ($uncoveredAddOns.Count -gt 0) {
                            $uncoveredNames = ($uncoveredAddOns | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ', '
                            # Task C9 fix wave 1 (FIX 1 re-sweep): "not included in E3" was the
                            # FIRST mention of "E3" in this sentence, a bare abbreviation with
                            # no antecedent until "M365 E3" appeared later in the same clause.
                            # Minimal fix: name it "M365 E3" here too (matches the existing
                            # convention already used one clause later, no new naming introduced).
                            $rec.Text = "$fBaseName plus $([char]0x20AC)$($addOnCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo in add-ons totals $([char]0x20AC)$($ctx.MonthlyCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo. Excluding $uncoveredNames ($([char]0x20AC)$($uncoveredAddOnCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo, not included in M365 E3), the remaining $([char]0x20AC)$($consolidatableCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo still meets or exceeds M365 E3 ($([char]0x20AC)$($e3Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo). Upgrading to E3 to eliminate F-series restrictions (2 GB storage cap, 10.9-inch mobile screen limit) and consolidate the E3-covered add-ons into 1 SKU with full desktop apps and 1 TB OneDrive is an option -- $uncoveredNames would remain as separate add-on cost on top of E3."
                        } else {
                            $rec.Text = "$fBaseName plus $([char]0x20AC)$($addOnCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo in add-ons totals $([char]0x20AC)$($ctx.MonthlyCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo, which meets or exceeds M365 E3 ($([char]0x20AC)$($e3Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo). Upgrading to E3 to eliminate F-series restrictions (2 GB storage cap, 10.9-inch mobile screen limit) and consolidate into 1 SKU with full desktop apps and 1 TB OneDrive is an option."
                        }
                        $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
                        $results.Add($rec)
                        $e3RecAdded = $true
                    }
                }
                if (-not $e3RecAdded -and $bizPremPrice -gt 0 -and $ctx.MonthlyCost -gt $bizPremPrice -and $tenantFamily -ne 'Enterprise' -and $combinedArbitrageSeats -le 250) {
                    # Exceeds Business Premium - recommend BP (non-Enterprise tenants only),
                    # same add-on-coverage guard against SPB's SuiteIncludes.
                    $uncoveredAddOns = @($userAddOnSkus | Where-Object {
                        $sku = $_
                        $canonical = if ($skuCoverageAliases -and $skuCoverageAliases.ContainsKey($sku)) { $skuCoverageAliases[$sku] } else { $null }
                        -not ($spbComponents -contains $sku) -and -not ($canonical -and $spbComponents -contains $canonical)
                    })
                    [decimal]$uncoveredAddOnCost = 0
                    foreach ($sku in $uncoveredAddOns) { $uncoveredAddOnCost += Get-SkuMonthlyPrice $sku }
                    $uncoveredAddOnCost = [math]::Round($uncoveredAddOnCost, 2)
                    $consolidatableCost = [math]::Round($ctx.MonthlyCost - $uncoveredAddOnCost, 2)

                    if ($consolidatableCost -gt $bizPremPrice) {
                        $rec = [Recommendation]::new()
                        $rec.Tag = 'FRANKENSTEIN_FRONTLINE'
                        if ($uncoveredAddOns.Count -gt 0) {
                            $uncoveredNames = ($uncoveredAddOns | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ', '
                            $rec.Text = "$fBaseName plus $([char]0x20AC)$($addOnCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo in add-ons totals $([char]0x20AC)$($ctx.MonthlyCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo. Excluding $uncoveredNames ($([char]0x20AC)$($uncoveredAddOnCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo, not included in Business Premium), the remaining $([char]0x20AC)$($consolidatableCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo still exceeds Business Premium ($([char]0x20AC)$($bizPremPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo). Upgrading to Business Premium to unlock full desktop apps and 1 TB storage may be worth considering -- $uncoveredNames would remain as separate add-on cost on top of Business Premium. Note: Business SKUs are limited to 300-seat tenants. $crossFamilyNote"
                        } else {
                            $rec.Text = "$fBaseName plus $([char]0x20AC)$($addOnCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo in add-ons totals $([char]0x20AC)$($ctx.MonthlyCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo, which exceeds Business Premium ($([char]0x20AC)$($bizPremPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo). Upgrading to Business Premium to unlock full desktop apps and 1 TB storage may be worth considering. Note: Business SKUs are limited to 300-seat tenants. $crossFamilyNote"
                        }
                        $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
                        $results.Add($rec)
                    }
                }
            }
        }

        # -- Business Premium Inversion (Standard + Security/Compliance Add-ons) --
        # BF-066: this local list was missing SMB_BUSINESS_PREMIUM -- Microsoft's String ID for
        # "Microsoft 365 Business Standard - Prepaid Legacy", a genuine Business Standard
        # edition that 090-TeamsUnbundling's trigger and SkuData.BusinessStandardSkus both
        # carry. A prepaid-legacy Standard holder stacking Intune/Entra add-ons therefore got
        # no inversion finding at all. Read the catalogue's own list rather than growing the
        # literal again (the drift is what caused the gap); the literal survives only as the
        # no-SkuData fallback and is now a superset-free copy of the catalogue, pinned by a
        # drift-guard test.
        $bizStdSkus = if ($tenant.SkuData -and $tenant.SkuData.BusinessStandardSkus) {
            @($tenant.SkuData.BusinessStandardSkus)
        } else {
            @("M365_BUSINESS_STANDARD","MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS",
              "Microsoft_365_Business_Standard_EEA_(no_Teams)","Office_365_w/o_Teams_Bundle_Business_Standard",
              "O365_BUSINESS_PREMIUM","SMB_BUSINESS_PREMIUM")
        }
        $hasBizStd = @($ctx.SkuList | Where-Object { $_ -in $bizStdSkus }).Count -gt 0
        if ($hasBizStd) {
            $bizSecAddons = @("M365_DEFENDER_SUITE_BUSINESS","M365_PURVIEW_SUITE_BUSINESS",
                              "MDE_SMB","DEFENDER_BUSINESS","DEFENDER_BUSINESS_PREMIUM",
                              "INTUNE_SMB","INTUNE_A","AAD_PREMIUM")
            $userBizAddons = @($ctx.SkuList | Where-Object { $_ -in $bizSecAddons })
            if ($userBizAddons.Count -gt 0) {
                $stdSku = ($ctx.SkuList | Where-Object { $_ -in $bizStdSkus } | Select-Object -First 1)
                $stdPrice = Get-SkuMonthlyPrice $stdSku

                # RC4: Business Premium (SPB) does NOT bundle every "security add-on" -- the
                # Defender Suite for Business and Purview Suite for Business are E5-grade bundles
                # that sit ON TOP of SPB, so their cost is NOT absorbed by a Standard->Premium
                # consolidation. Count only the add-ons SPB actually covers (its SuiteIncludes,
                # with coverage-alias resolution -- same idiom as the FRANKENSTEIN_FRONTLINE branch
                # above); name any uncovered bundle as cost that remains separate on top of SPB.
                $suiteIncludesB = if ($tenant.SkuData -and $tenant.SkuData.SuiteIncludes) { $tenant.SkuData.SuiteIncludes } else { @{} }

                # BF-066 (variant-aware target): $bizStdSkus admits three no-Teams Business
                # Standard spellings, and this comparison used to price every one of them
                # against the WITH-Teams SPB -- overstating the target's cost and, worse,
                # aiming a customer who deliberately unbundled Teams at a suite that
                # re-bundles it. That is the RC4 defect class already fixed in 085/145/180/250.
                #
                # Read the Teams position from the HELD spelling's own SuiteIncludes, never
                # from its canonical base: all three no-Teams Standard spellings alias to
                # O365_BUSINESS_PREMIUM, which HAS TEAMS1, so canonicalising first would
                # classify a partnumber literally named (no Teams) as a with-Teams SKU.
                # An unknown spelling (no SuiteIncludes entry) keeps the with-Teams SPB target,
                # which is the dearer of the two and therefore under-commits the saving --
                # "unknown" must never be the value that lets a larger figure through.
                $stdSourceHasTeams195 = $true
                if ($suiteIncludesB.ContainsKey($stdSku)) { $stdSourceHasTeams195 = (@($suiteIncludesB[$stdSku]) -contains 'TEAMS1') }
                $bpTargetSku195  = if ($stdSourceHasTeams195) { 'SPB' } else { 'Microsoft_365_Business_Premium_(no_Teams)' }
                # Keep the established "M365 Business Premium" wording on the with-Teams path
                # (unchanged for every holder of a Teams-bundled Standard) and name the real
                # product on the no-Teams path.
                $bpTargetName195 = if ($stdSourceHasTeams195) { 'M365 Business Premium' } else { Resolve-SkuFriendlyName $bpTargetSku195 }
                $bpTeamsNote195  = if ($stdSourceHasTeams195) { "" } else {
                    " The no-Teams edition of Business Premium is used as the comparison target, so the current Teams position is preserved."
                }
                # The covered/uncovered split follows the RESOLVED target rather than a hardcoded
                # SPB, so the coverage claim can never describe a suite the customer is not being
                # pointed at. Verified against M365SkuData.json: for all eight add-ons in
                # $bizSecAddons the classification is identical between SPB and both no-Teams
                # Business Premium spellings, so today this is a price-only change -- the
                # structure is what stops that agreement being assumed rather than read.
                # A target with no SuiteIncludes entry falls back to SPB's set rather than to an
                # empty one: "unknown" must not read as "bundles nothing", which would drop every
                # add-on out of the consolidatable total and silently delete the finding.
                $spbComponentsB = if ($suiteIncludesB.ContainsKey($bpTargetSku195)) { $suiteIncludesB[$bpTargetSku195] }
                                  elseif ($suiteIncludesB.ContainsKey('SPB')) { $suiteIncludesB['SPB'] } else { , @() }
                $aliasesB = if ($tenant.SkuData -and $tenant.SkuData.SkuCoverageAliases) { $tenant.SkuData.SkuCoverageAliases } else { @{} }
                $uncoveredBizAddons = @($userBizAddons | Where-Object {
                    $sku = $_
                    $canonical = if ($aliasesB.ContainsKey($sku)) { $aliasesB[$sku] } else { $null }
                    -not ($spbComponentsB -contains $sku) -and -not ($canonical -and $spbComponentsB -contains $canonical)
                })
                $coveredBizAddons = @($userBizAddons | Where-Object { $uncoveredBizAddons -notcontains $_ })

                [decimal]$addonTotal = 0
                foreach ($addon in $coveredBizAddons) { $addonTotal += Get-SkuMonthlyPrice $addon }
                $totalAlaCartePrice = [math]::Round($stdPrice + $addonTotal, 2)
                # Price-guarded below by the existing `-and $bpInvPrice -gt 0` gate: an unpriced
                # target would otherwise book the whole a-la-carte stack as savings.
                $bpInvPrice = Get-SkuMonthlyPrice $bpTargetSku195
                # 2026-07-16: fork labeling vs 145-BusinessDowngrade (Priority 145, runs
                # first, so its tag is already in $priorResults here at Priority 195).
                # BIZ_DOWNGRADE proposes Standard->Basic (cost reduction); this consolidation
                # assumes the Basic downgrade is not taken -- the comparison is void
                # if the Basic downgrade route is taken instead.
                $downgradeForkNote = if ($priorResults.ContainsKey('BIZ_DOWNGRADE')) {
                    " This consolidation assumes the separately-assessed downgrade to Business Basic is not taken; if that downgrade route is chosen instead, this comparison no longer applies."
                } else { "" }
                # Batch 3 Item 11c: SECURITY_GAP (140) < 195 -- reinforcing link, net-new here
                # (the securityForkNote in 145 is a different scenario's fork label).
                $securityForkNote = if ($priorResults.ContainsKey('SECURITY_GAP')) {
                    " This consolidation also closes the endpoint and email protection gap assessed separately for this user (Business Premium adds Defender for Business and Defender for Office 365 P1)."
                } else { "" }
                # BF-066 (same-seat class a): 090-TeamsUnbundling (Priority 90, runs first)
                # prices swapping this same Business Standard seat for its no-Teams twin --
                # M365_BUSINESS_STANDARD, O365_BUSINESS_PREMIUM, SMB_BUSINESS_ESSENTIALS and
                # SMB_BUSINESS_PREMIUM are all in its trigger list -- while this card prices
                # consolidating the seat UP into Business Premium. Two different destination
                # SKUs for one licence, both Tier 2, so OutputWriter SUMS them.
                #
                # Same ZERO-AND-DEMOTE treatment as the BIZ_DOWNGRADE fork below rather than a
                # return: both remain genuine alternatives the reader should see, so the card
                # stays in full and only stops claiming euros the other route already claimed.
                # SAVINGS-AWARE: 090 also emits Savings=0 cards (unpriced or unmapped no-Teams
                # target), which are hedges, not claims on the seat.
                #
                # SKU-PRECISE (cubic PR #165): 090 stamps Metadata.FlaggedSkus naming the ONE
                # suite it priced (its first match in SkuList order), and this card is about
                # the Business Standard picked at :166. When another Teams-bundled suite sorts
                # ahead of Business Standard, 090's claim is about that other seat and must
                # not zero this consolidation -- match the stamp, not the tag. Same idiom as
                # 145-BusinessDowngrade.ps1:141-144, which consumes 090's stamp for the same
                # $stdSku question.
                $teamsUnbundlingClaimed195 = $priorResults.ContainsKey('TEAMS_UNBUNDLING') -and
                    ((@($priorResults['TEAMS_UNBUNDLING'] | Where-Object { $_.Savings -gt 0 } |
                        ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })) -contains $stdSku)
                $teamsUnbundlingForkNote195 = if ($teamsUnbundlingClaimed195) {
                    " This consolidation assumes the separately-assessed switch to the no-Teams edition of the current plan is not taken; if that route is chosen instead, this comparison no longer applies."
                } else { "" }
                if ($totalAlaCartePrice -gt $bpInvPrice -and $bpInvPrice -gt 0) {
                    $bpInvSavings = [math]::Round(($totalAlaCartePrice - $bpInvPrice) * 12, 2)
                    $addonNames = ($coveredBizAddons | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ' + '
                    # The zero fork (SAVINGS-AWARE: a Savings=0 BIZ_DOWNGRADE is a hedge, not a
                    # claim on the seat) is decided BEFORE the text is built, because the figure
                    # must be rendered in the booking voice only when it is booked. On the fork it
                    # stays visible as conditional prose ("would otherwise save about") -- the
                    # reader keeps the magnitude, the card stops advertising an amount its own
                    # Savings column does not carry (BF-130; the same switch PR #168 applied to
                    # FRANKENSTEIN_BUNDLE and 210's REDUNDANT_ARCHIVE).
                    $bizDowngradeClaimed = $priorResults.ContainsKey('BIZ_DOWNGRADE') -and
                        (@($priorResults['BIZ_DOWNGRADE'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)
                    $bpInvZeroFork = $bizDowngradeClaimed -or $teamsUnbundlingClaimed195
                    $bpInvMonthlyDelta = ([math]::Round($totalAlaCartePrice - $bpInvPrice, 2)).ToString('N2', [cultureinfo]::InvariantCulture)
                    $bpInvFigureSentence = if ($bpInvZeroFork) {
                        " Consolidating would otherwise save about $([char]0x20AC)$bpInvMonthlyDelta/mo ($([char]0x20AC)$($bpInvSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr) -- shown for comparison only and not booked here while the other route is on the table."
                    } else {
                        " Potential savings: $([char]0x20AC)$bpInvMonthlyDelta/mo ($([char]0x20AC)$($bpInvSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
                    }
                    $bpInvCoveredFigureSentence = if ($bpInvZeroFork) {
                        " Consolidating the covered portion would otherwise save about $([char]0x20AC)$bpInvMonthlyDelta/mo ($([char]0x20AC)$($bpInvSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr) -- shown for comparison only and not booked here while the other route is on the table."
                    } else {
                        " Potential savings on the covered portion: $([char]0x20AC)$bpInvMonthlyDelta/mo ($([char]0x20AC)$($bpInvSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
                    }
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'BIZ_PREMIUM_INVERSION'
                    if ($uncoveredBizAddons.Count -gt 0) {
                        [decimal]$uncoveredTotal = 0
                        foreach ($u in $uncoveredBizAddons) { $uncoveredTotal += Get-SkuMonthlyPrice $u }
                        $uncoveredTotal = [math]::Round($uncoveredTotal, 2)
                        $uncoveredNames = ($uncoveredBizAddons | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ' + '
                        $rec.Text = "Business Standard ($([char]0x20AC)$($stdPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) + $addonNames = $([char]0x20AC)$($totalAlaCartePrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo of Business-Premium-covered licensing. $bpTargetName195 ($([char]0x20AC)$($bpInvPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) natively includes Intune and Entra ID P1 -- consolidating those may be worth considering. Note: the higher-tier E5-grade $uncoveredNames ($([char]0x20AC)$($uncoveredTotal.ToString('N2', [cultureinfo]::InvariantCulture))/mo) is a separate product NOT included in Business Premium and would remain as an add-on cost on top of it.$bpInvCoveredFigureSentence$bpTeamsNote195$downgradeForkNote$securityForkNote$teamsUnbundlingForkNote195"
                    } else {
                        $rec.Text = "Business Standard ($([char]0x20AC)$($stdPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) + $addonNames = $([char]0x20AC)$($totalAlaCartePrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo. $bpTargetName195 ($([char]0x20AC)$($bpInvPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) natively includes Intune, Entra ID P1 and Defender for Business -- consolidating may be worth considering.$bpInvFigureSentence$bpTeamsNote195$downgradeForkNote$securityForkNote$teamsUnbundlingForkNote195"
                    }
                    # $downgradeForkNote (built above) already tells the reader this comparison
                    # is void if the separately-assessed Business Basic downgrade is taken --
                    # they are opposite treatments of one seat. The money has to agree with that
                    # sentence: both recs are Tier 2, so OutputWriter SUMS them, and on the run
                    # that surfaced this (2026-07-27) six users showed 76.44 + 0.60 = 77.04, a
                    # card whose own prose contradicted its own arithmetic. The exposure is
                    # trivial; the credibility cost is not -- a reader who catches a EUR 0.60
                    # discrepancy will reasonably test whether the larger figures add the same
                    # wrong way. The finding still renders in full, it just stops claiming euros
                    # that the alternative route already claimed (the blocked-but-informative
                    # convention 150/265 use). SAVINGS-AWARE: a Savings=0 BIZ_DOWNGRADE is a
                    # hedge, not a claim on the seat.
                    # ($bizDowngradeClaimed is computed above, before the text, so the figure's
                    # voice and the booking agree by construction.)
                    # BF-066: TEAMS_UNBUNDLING joins the same fork (see its note above) --
                    # identical treatment, identical reason.
                    $rec.Savings = if ($bpInvZeroFork) { 0 } else { $bpInvSavings }
                    if ($tenant -and $tenant['IncludeAssessmentText']) {
                        $rec.Metadata.Presentation = @{
                            Included=$addonNames
                            Separate=$(if ($uncoveredBizAddons.Count) { $uncoveredNames })
                            Target=$bpTargetName195
                        }
                    }
                    # Confidence follows the same fork (cubic, PR #128). Normally this repo
                    # treats Confidence as EVIDENCE STRENGTH, not amount -- so a note that
                    # merely adds context must NOT demote. This case is different in kind: the
                    # finding's own APPLICABILITY becomes conditional, since the card states
                    # the comparison no longer holds if the Basic downgrade route is taken. A
                    # High chip beside a EUR 0 figure and an "if that route is chosen instead"
                    # sentence reads as three things disagreeing; Review says "read this
                    # alongside the other card", which is exactly the intent. High is retained
                    # whenever this consolidation IS the active savings route.
                    $rec.Confidence = if ($bpInvZeroFork) { 'Review' } else { 'High' }
                    $rec.Tier = 2
                    $results.Add($rec)
                }
            }
        }

        # -- Business Basic + Apps for Business -> Business Standard --
        # BF-066: the Basic trigger was three raw literals, so the two EEA/no-Teams Business
        # Basic spellings (both aliasing to O365_BUSINESS_ESSENTIALS) never matched -- the
        # standing held-OR-canonical rule. Held-OR-canonical, never canonical-only, so a
        # spelling absent from the alias map still matches on its own name and the widening
        # can only ADD holders.
        #
        # The variant-aware target below lands in the SAME change by necessity: widening a
        # swap scenario's trigger without following the Teams position on its target is the
        # RC4 defect class (085/145/180/250), and here it would aim a no-Teams Basic holder
        # at the with-Teams Business Standard -- re-bundling Teams AND understating the target
        # price by EUR 1.91/mo.
        $bizBasicSkus = @("O365_BUSINESS_ESSENTIALS","SMB_BUSINESS_ESSENTIALS","M365_BUSINESS_BASIC")
        $bizAppsSkus = @("O365_BUSINESS","SMB_BUSINESS")
        $bizBasicHeld = @($ctx.SkuList | Where-Object {
            ($_ -in $bizBasicSkus) -or
            ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $bizBasicSkus)
        })
        $hasBizBasic = $bizBasicHeld.Count -gt 0
        # Teams position read from the HELD Basic spelling's own SuiteIncludes, never from its
        # canonical base -- both no-Teams Basic spellings alias to O365_BUSINESS_ESSENTIALS,
        # which HAS TEAMS1, so canonicalising first would defeat the check outright. An
        # unknown spelling keeps the with-Teams target, the dearer of the two (12.74 vs
        # 10.83), which under-commits the saving.
        #
        # Hoisted into a scriptblock (cubic PR #165) so the candidate PICK below and the
        # pricing further down resolve the target the same way, from one definition.
        $suiteIncludesBI = if ($tenant.SkuData -and $tenant.SkuData.SuiteIncludes) { $tenant.SkuData.SuiteIncludes } else { @{} }
        $biHasTeams = {
            param([string]$s)
            if ($suiteIncludesBI.ContainsKey($s)) { return (@($suiteIncludesBI[$s]) -contains 'TEAMS1') }
            return $true
        }.GetNewClosure()
        $biTargetOf = {
            param([string]$s)
            if (& $biHasTeams $s) { 'M365_BUSINESS_STANDARD' } else { 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS' }
        }.GetNewClosure()
        $hasBizApps = @($ctx.SkuList | Where-Object { $_ -in $bizAppsSkus }).Count -gt 0
        # Declared before the gate so the emit block below can read them unconditionally
        # (PowerShell has no block scope, but an unassigned read under Set-StrictMode throws).
        $basicSku = $null
        $appsSku = $null
        if ($hasBizBasic -and $hasBizApps) {
            # DETERMINISTIC pick (cubic PR #165), not a bare first-match: a seat holding a
            # with-Teams AND a no-Teams Business Basic had the source, the proposed Standard
            # edition, the Teams position and the money all decided by the order Graph
            # returned its licences -- both spellings are priced, so both paths are live
            # (6.37 -> 12.74 = EUR 62.16/yr vs 4.90 -> 10.83 = EUR 67.44/yr on a shared
            # 11.55 Apps price). Ranked by the computed DELTA, the same idiom 185's E3/E5
            # branches use, so the smaller saving wins -- this repo's standing direction when
            # a figure is ambiguous. The Apps price is identical across candidates, so it
            # cancels from the ordering. Sort-Object is NOT stable in PowerShell, hence the
            # explicit partnumber tie-break.
            #
            # Unpriced candidates are filtered out and NOT re-admitted by a fallback (185's
            # E5 branch, cubic PR #154 r3): with a 0.00 source price the combined figure is
            # just the Apps price, which still clears the no-Teams Standard target -- so a
            # card WOULD ship, computed from a price nobody has. No priced Basic, no card.
            $basicSku = @($bizBasicHeld |
                Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 } |
                Sort-Object @{ Expression = { [decimal](Get-SkuMonthlyPrice $_) - [decimal](Get-SkuMonthlyPrice (& $biTargetOf $_)) } }, @{ Expression = { $_ } }) |
                Select-Object -First 1
            $appsSku = ($ctx.SkuList | Where-Object { $_ -in $bizAppsSkus } | Select-Object -First 1)

            # Single-claimant vs 070-DuplicateDetection (Priority 70, runs first): its
            # suite-covers-suite pass flags a Business Basic held under a Business Standard as
            # redundant at FULL cost and stamps Metadata.FlaggedSkus. Booking a consolidation
            # delta on the same Basic here counts overlapping euros with contradictory advice
            # (remove-as-duplicate vs fold-into-Standard).
            #
            # $basicSku-guarded: the priced filter above can now leave the pick null, and
            # Test-SkuClaimedByPrior's -Sku is a Mandatory [string] -- binding $null to it
            # throws a ParameterBindingValidationException, which ScenarioEngine SWALLOWS,
            # deleting this scenario's whole assessment for the user rather than skipping one
            # branch. Unreachable with today's catalogue (every Business Basic spelling is
            # priced) and cheap insurance against the day one is not.
            # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
            if ($basicSku -and (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE','DUPLICATE_REVIEW') -Sku $basicSku -HoldSafe)) { $basicSku = $null }

            # A SEPARATE condition from the 070 defer above, answering a different question.
            # The 070 check asks "have these euros already been booked elsewhere?"; this one
            # asks "is the advice even coherent?" -- telling a customer to consolidate INTO a
            # Business Standard they already hold is a no-op recommendation regardless of who
            # claimed what. Neither implies the other: 070 can stay silent on a co-held
            # Standard (its coverage pass is data-driven and can decline the pair, or it can be
            # suppressed upstream), and 070 can equally claim the Basic on a user who holds no
            # Standard at all.
            $alreadyHoldsStd195 = @($ctx.SkuList | Where-Object { $_ -in $bizStdSkus }).Count -gt 0
            if ($alreadyHoldsStd195) { $basicSku = $null }
        }
        if ($basicSku -and $appsSku) {
            $basicPrice = Get-SkuMonthlyPrice $basicSku
            $appsPrice = Get-SkuMonthlyPrice $appsSku
            $combinedBI = $basicPrice + $appsPrice
            # Teams position and target resolved through the shared $biHasTeams/$biTargetOf
            # scriptblocks defined above the pick, so the candidate ranking and the pricing
            # below can never disagree about which Standard edition a given Basic maps to.
            $basicHasTeamsBI = & $biHasTeams $basicSku
            # M365_BUSINESS_STANDARD is the current Business Standard partnumber;
            # O365_BUSINESS_PREMIUM is the prepaid-legacy alias kept as fallback. The no-Teams
            # side has a single priced spelling and therefore no fallback -- if it ever loses
            # its price row the `-gt 0` guard below suppresses the finding rather than quoting
            # a target price nobody has.
            $bizStdTargetBI = & $biTargetOf $basicSku
            $bizStdPrBI = Get-SkuMonthlyPrice $bizStdTargetBI
            if ($basicHasTeamsBI -and $bizStdPrBI -le 0) { $bizStdPrBI = Get-SkuMonthlyPrice "O365_BUSINESS_PREMIUM" }
            if ($bizStdPrBI -gt 0 -and $combinedBI -gt $bizStdPrBI) {
                $savingsBI = [math]::Round($combinedBI - $bizStdPrBI, 2)
                $annSavingsBI = [math]::Round($savingsBI * 12, 2)
                $stdNameBI = if ($basicHasTeamsBI) { 'Business Standard' } else { Resolve-SkuFriendlyName $bizStdTargetBI }
                $teamsNoteBI = if ($basicHasTeamsBI) { "" } else { " The no-Teams edition is used as the comparison target, so the current Teams position is preserved." }
                # BF-117 (same-seat class a): 081-BusinessToFrontline (Priority 81, runs first)
                # proposes replacing this very Business Basic with an F3 or F1 Frontline plan
                # and KEEPING the standalone Apps licence, while this card proposes replacing
                # BOTH with a single Business Standard. Two opposite routes for one seat, both
                # Tier 2, so OutputWriter SUMS them -- 62.16 booked here on top of 081's own
                # 43.68 (F1 leg) or 32.28 (F3 leg), against a seat whose best single outcome is
                # 62.16. Measured on the F3 leg by the chained test; both 081 legs are priced
                # from the same Business Basic, so the guard is leg-agnostic.
                #
                # ZERO-AND-DEMOTE, not suppression -- the 145 <-> 195 precedent this same file
                # already applies to BIZ_DOWNGRADE earlier in this scenario. Both routes are
                # genuine alternatives and the bundling rationale below stays worth reading; it
                # just stops claiming euros the Frontline route already claimed.
                #
                # SAVINGS-AWARE: 081 emits blocked/hedged cards at Savings=0 (storage,
                # price inversion, EXO-unverified hold) and stamps FlaggedSkus on those too --
                # a card that books nothing has not claimed the seat and must leave this route
                # live. SKU-PRECISE: 081 picks its own $sourceSku by first match over SkuList
                # while the pick above ranks by delta, so on a dual-Basic seat the two can land
                # on DIFFERENT spellings and a claim about the other one must not delete this
                # finding (the rule 190-Arbitrage applies to BUNDLE).
                $frontlineClaimedSkus195 = @()
                if ($priorResults.ContainsKey('FRONTLINE_DOWNGRADE')) {
                    $frontlineClaimedSkus195 += @($priorResults['FRONTLINE_DOWNGRADE'] | Where-Object { $_.Savings -gt 0 } |
                        ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
                }
                $frontlineClaimed195 = $frontlineClaimedSkus195 -contains $basicSku
                $frontlineForkNote195 = if ($frontlineClaimed195) {
                    " A separate assessment proposes moving this $(Resolve-SkuFriendlyName $basicSku) license to a Frontline plan instead and keeping the standalone Apps license. That is an alternative route for the same seat rather than an additional saving, so the amount above is shown for comparison only and is not booked here while that route is on the table. Consider reviewing the two cards together and choosing one."
                } else { "" }
                # The figure is rendered in the BOOKING voice only when it is booked. On the
                # 081 fork it stays visible as conditional prose -- the reader keeps the
                # magnitude, but the card no longer advertises an amount its own Savings
                # column does not carry (cubic + Optibot both read the old form as a
                # contradiction, PR #168).
                $savingsSentenceBI = if ($frontlineClaimed195) {
                    " Consolidating would otherwise save about $([char]0x20AC)$($annSavingsBI.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
                } else {
                    " Potential annual savings: $([char]0x20AC)$($annSavingsBI.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
                }
                $rec = [Recommendation]::new()
                $rec.Tag = 'FRANKENSTEIN_BUNDLE'
                $rec.Text = "Basic + Apps = $([char]0x20AC)$($combinedBI.ToString('N2', [cultureinfo]::InvariantCulture))/mo combined. $stdNameBI ($([char]0x20AC)$($bizStdPrBI.ToString('N2', [cultureinfo]::InvariantCulture))/mo) includes both at a lower price.$savingsSentenceBI$teamsNoteBI Note: Business SKUs limited to 300 seats.$frontlineForkNote195"
                # Confidence follows Savings for the reason the BIZ_DOWNGRADE fork above
                # records: the finding's APPLICABILITY becomes conditional, not merely
                # contextual, so a High chip beside a EUR 0 figure would read as the card
                # disagreeing with itself. High is retained whenever this consolidation IS the
                # active savings route.
                $rec.Savings = if ($frontlineClaimed195) { 0 } else { $annSavingsBI }
                $rec.Confidence = if ($frontlineClaimed195) { 'Review' } else { 'High' }
                $rec.Tier = 2
                # A booked card names the two licenses it replaces, so a later card (256 on the Business Basic) does not book one of them again.
                if ($rec.Savings -gt 0) { $rec.Metadata.FlaggedSkus = [string[]]@($basicSku, $appsSku) }
                # Register item 56 (owner decision 71, option A): 090 books the edition without Teams of this same Business Basic, and the row added both cards (62.16 + 17.64). The
                # consolidation keeps the license where it books more, as 256 does; the engine turns 090's card into a EUR 0 note once the holds have run (Helpers' Complete-LoaMoveClaim).
                if ($rec.Savings -gt 0 -and $priorResults.ContainsKey('TEAMS_UNBUNDLING')) {
                    $takeOver195 = @($priorResults['TEAMS_UNBUNDLING'] | Where-Object { $_.Savings -gt 0 -and $_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus') -and @($_.Metadata['FlaggedSkus']) -contains $basicSku })
                    if ($takeOver195.Count -gt 0) { $rec.Metadata['PendingTakeOver'] = $takeOver195 }
                }
                $results.Add($rec)
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
