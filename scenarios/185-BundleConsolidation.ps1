# 185-BundleConsolidation.ps1 - A la carte -> unified M365 bundle
# Source: M365-LOA.ps1 lines 4689-4725
@{
    Tag = 'BUNDLE'; Category = 'Bundle Consolidation'; Tier = 2; Confidence = 'High'; Priority = 185
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        # Cubic (PR #83, Finding 7): the E3 and E5 branches below both classify every
        # co-held paid SKU against their respective bundle target using an identical
        # ~40-line block (only the bundle target, stack members, and SkuData lookups
        # differ) -- single-sourced here after the block was edited three times in a
        # row (Batch 2 co-held disclosure, Finding 4 suite-covers-suite, and now this
        # extraction) and duplication drift became the live risk. File-local (nested)
        # function, not a Helpers.psm1 export -- only this scenario uses it.
        function Get-BundleScopeNotes {
            param([string[]]$SkuList, [hashtable]$SkuData, $PriorResults, [string[]]$StackMembers, [string]$BundleSku)
            $bundleIncludes185 = if ($SkuData -and $SkuData.SuiteIncludes -and $SkuData.SuiteIncludes.ContainsKey($BundleSku)) { @($SkuData.SuiteIncludes[$BundleSku]) } else { @() }
            $aliases185 = if ($SkuData -and $SkuData.SkuCoverageAliases) { $SkuData.SkuCoverageAliases } else { @{} }
            $suiteIncludes185 = if ($SkuData -and $SkuData.SuiteIncludes) { $SkuData.SuiteIncludes } else { @{} }
            # Cubic (PR #83, Finding 2): resolve the bundle target to its
            # PlanCapabilityAliases anchor (same idiom as 085's Finding 1) and skip any
            # held SKU whose anchor matches -- it is the target itself under another
            # spelling (e.g. Microsoft_365_E3_(no_Teams) co-held alongside an SPE_E3
            # bundle target both anchor to SPE_E3), and is neither a surviving separate
            # cost nor a meaningfully "superseded" suite; holding the target itself is
            # 070-DuplicateDetection's territory, not this scenario's.
            $pcAliases185 = if ($SkuData -and $SkuData.PlanCapabilityAliases) { $SkuData.PlanCapabilityAliases } else { @{} }
            $bundleAnchor185 = if ($pcAliases185.ContainsKey($BundleSku)) { $pcAliases185[$BundleSku] } else { $BundleSku }
            $coHeldSurvivors = [System.Collections.Generic.List[string]]::new()
            $supersededSuites185 = [System.Collections.Generic.List[string]]::new()
            # Cubic (PR #83, Finding 3): a paid co-held standalone SKU directly (or
            # 1-hop-alias) covered by the bundle's SuiteIncludes was previously
            # `continue`d away silently -- dropped from BOTH lists, as if it did not
            # exist. That is the same fate as a superseded suite (the bundle already
            # covers it), so collect it separately here and fold it into the superseded
            # sentence below instead of discarding it.
            $coveredStandalones185 = [System.Collections.Generic.List[string]]::new()
            # Audit finding 35: a Teams Rooms licence (Helpers' Test-SkuIsTeamsRoomsLicense, the one set) is a DEVICE
            # licence. Its catalogue row names plans a Microsoft 365 E5 carries too (Teams Phone, Audio Conferencing,
            # Intune, Entra ID P1), so the component test below read a priced Teams Rooms Pro beside the E5 stack as
            # replaced by the bundle. A per-user suite is not authorized on a room device, so the licence is classified
            # HERE, above the family anchor, the alias hop and both component tests: no later test can call it covered,
            # whichever target was picked. It also leaves the generic survivor sentence for a sentence of its own, which
            # says why it stays. Below the price skip on purpose: a zero-priced Teams Rooms Basic stays unnamed, as before.
            $roomsRetained185 = [System.Collections.Generic.List[string]]::new()
            # ASSIGN, NEVER PIPE (see Get-BundleStackNetting below). An earlier card that books a saving on the Rooms
            # licence itself is that card's story, and the licence is then left out of the sentence. ONE EXCEPTION,
            # owner ruling 2026-12-18: -HoldSafe, as on every other lookup in this file. A removal that waits on a
            # litigation hold (030/040 on a held seat, Metadata.HoldBlocked) is not a claim here, so on that seat the
            # removal card names the Rooms licence in its figure AND this card says the licence is retained: it does
            # stay while the hold stands (2026-10-09 hold ruling).
            $priorClaimed185 = Get-PriorClaimedSkus -PriorResults $PriorResults -HoldSafe
            foreach ($heldSku in $SkuList) {
                if ($heldSku -in $StackMembers) { continue }
                if ((Get-SkuMonthlyPrice $heldSku) -le 0) { continue }
                if (Test-SkuIsTeamsRoomsLicense -Sku $heldSku) {
                    if (($priorClaimed185 -notcontains $heldSku) -and ($roomsRetained185 -notcontains $heldSku)) { [void]$roomsRetained185.Add($heldSku) }
                    continue
                }
                $heldAnchor185 = if ($pcAliases185.ContainsKey($heldSku)) { $pcAliases185[$heldSku] } else { $heldSku }
                if ($heldAnchor185 -eq $bundleAnchor185) { continue }
                $canonical = if ($aliases185.ContainsKey($heldSku)) { $aliases185[$heldSku] } else { $null }
                if (($bundleIncludes185 -contains $heldSku) -or ($canonical -and $bundleIncludes185 -contains $canonical)) {
                    # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
                    if (-not (Test-SkuClaimedByPrior -PriorResults $PriorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $heldSku -HoldSafe)) {
                        [void]$coveredStandalones185.Add((Resolve-SkuFriendlyName $heldSku))
                    }
                    continue
                }
                if ($suiteIncludes185.ContainsKey($heldSku)) {
                    $childComponents = @($suiteIncludes185[$heldSku])
                    $allCovered = $childComponents.Count -gt 0
                    foreach ($comp in $childComponents) {
                        $compCanonical = if ($aliases185.ContainsKey($comp)) { $aliases185[$comp] } else { $null }
                        if (-not (($bundleIncludes185 -contains $comp) -or ($compCanonical -and $bundleIncludes185 -contains $compCanonical))) { $allCovered = $false; break }
                    }
                    if ($allCovered) {
                        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
                        if (-not (Test-SkuClaimedByPrior -PriorResults $PriorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $heldSku -HoldSafe)) {
                            [void]$supersededSuites185.Add((Resolve-SkuFriendlyName $heldSku))
                        }
                        continue
                    }
                }
                [void]$coHeldSurvivors.Add($heldSku)
            }
            $scopeNote = if ($coHeldSurvivors.Count -gt 0) {
                $survivorNames = ($coHeldSurvivors | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
                $remainVerb = if ($coHeldSurvivors.Count -gt 1) { 'remain' } else { 'remains' }
                " The consolidation covers only the three named licenses; co-held $survivorNames $remainVerb separate cost on top of the bundle."
            } else { "" }
            # Finding 3: superseded suites and covered standalones are the same fate from
            # the customer's perspective (the bundle already covers them) -- merge into
            # one names list for a single sentence, with singular/plural verb handling.
            $allSuperseded185 = @($supersededSuites185) + @($coveredStandalones185)
            $supersededNote185 = if ($allSuperseded185.Count -gt 0) {
                $supersededPronoun185 = if ($allSuperseded185.Count -gt 1) { 'them' } else { 'it' }
                " Additionally, the bundle would cover the co-held $($allSuperseded185 -join ' and ') -- consolidating would supersede $supersededPronoun185 as well (noted for completeness; no savings figure is claimed for $supersededPronoun185 here)."
            } else { "" }
            # Audit finding 35: one self-contained sentence (no leading pronoun: the dashboard gives each sentence its own
            # bullet), carried in ScopeNote so every priced text shows it without a change at the four call sites.
            $roomsNote185 = if ($roomsRetained185.Count -gt 1) {
                " The co-held $(Format-LicenseNameList -Skus $roomsRetained185.ToArray()) belong to meeting-room devices, so they are retained for their devices as a separate cost and the bundle does not replace them."
            } elseif ($roomsRetained185.Count -eq 1) {
                " The co-held $(Resolve-SkuFriendlyName $roomsRetained185[0]) belongs to a meeting-room device, so it is retained for its device as a separate cost and the bundle does not replace it."
            } else { "" }
            return @{ ScopeNote = "$scopeNote$roomsNote185"; SupersededNote = $supersededNote185 }
        }

        # BF-116: Get-BundleScopeNotes above nets 070-DuplicateDetection's claims out of the
        # CO-HELD classification, but its very first statement skips stack members
        # (`$heldSku -in $StackMembers`), so a claim on one of the three licences the
        # a-la-carte arithmetic is BUILT FROM was never seen -- co-held netted cosmetically,
        # stack members never checked at all. Live shape: a co-held Microsoft_365_E3_(no_Teams)
        # covers all six EMS components, so 070 books EMS at full cost (EUR 131.04) while this
        # scenario still counts EMS's EUR 10.92 into $alaCarte. Same euros, two cards.
        #
        # NOT converted to a deference: consolidating the OTHER two members is an independent,
        # real finding, and suppressing it would delete the larger part of the truth to fix the
        # smaller (125-GuestReview's BF-101 reasoning, which this mirrors on the same shared
        # helper). File-local for the same reason Get-BundleScopeNotes is -- only this scenario
        # has a three-member stack to net against.
        function Get-BundleStackNetting {
            param([string[]]$StackMembers, $PriorResults)
            # ASSIGN, NEVER PIPE. Get-PriorClaimedSkus returns with the leading-comma idiom so
            # a single claimed SKU survives as an array; piping that return value hands the
            # pipeline ONE object (the inner array), which silently matches for a 1-element
            # claim and silently fails for a 2-element one (125:126-133 documents the trap).
            # The `Savings -gt 0` claim test lives inside the helper, so a blocked or hedged
            # stamp can never shrink this figure.
            # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
            $allClaimed185 = Get-PriorClaimedSkus -PriorResults $PriorResults -HoldSafe
            # INTERSECTED WITH THE STACK, NEVER WITH ctx.SkuList -- and that divergence from
            # 125 is load-bearing, not stylistic. This scenario's baseline is the three-member
            # stack, not the account, so subtracting a co-held SKU's price from a sum that
            # never contained it is arithmetic nonsense. It is also live rather than
            # theoretical: a co-held Business Basic claimed by 070 would shave EUR 6.37 off the
            # EUR 45.43 E3 stack and push a genuine EUR 69.12 finding negative.
            $claimedStack185 = @($allClaimed185 | Where-Object { $_ -in $StackMembers })
            # Priced at each claimed SKU's OWN list price, deliberately NOT at the prior rec's
            # booked Savings: that figure may be a delta against a different baseline, so it is
            # not a per-SKU quantity at all, whereas a list price is a fact.
            [decimal]$claimedMonthly185 = 0
            foreach ($cs185 in $claimedStack185) { $claimedMonthly185 += (Get-SkuMonthlyPrice $cs185) }
            $names185 = ($claimedStack185 | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
            # Disclosure fires on the netting having actually BITTEN, not on the mere presence
            # of a claim -- an unpriced claimed SKU moves no figure and warrants no sentence.
            $nettedNote185 = if ($claimedMonthly185 -gt 0) {
                $carrier185 = if ($claimedStack185.Count -eq 1) { 'a separate assessment of that license' } else { 'separate assessments of those licenses' }
                " The figures here exclude $names185, whose cost is already carried by $carrier185 -- counting it here as well would book the same euros twice."
            } else { "" }
            return @{ Names = $names185; Count = $claimedStack185.Count; Monthly = $claimedMonthly185; Note = $nettedNote185 }
        }

        if (-not $ctx.IsLicensed) { return $null }
        # Defer when 010 has claimed this account for license REMOVAL (DISABLED_ACCOUNT /
        # DISABLED_ACCOUNT_REVIEW / DISABLED_SHARED_MAILBOX / INACTIVE_HOLD) -- a right-
        # sizing rec on top would contradict it and double-claim savings. NOT suppressed
        # for SHARED_MAILBOX_HOLD: a disabled shared mailbox kept licensed for a hold
        # still benefits from add-on reclaims (the base license stays). Replaces the old
        # blanket -not IsAccountEnabled, which over-suppressed the hold case.
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Suppress if already flagged for removal by Tier 1
        #
        # SHARED_MBX_CANDIDATE joins the chain via Test-SharedMbxConversionClaimed
        # (2026-09-03 same-seat sweep, measured on the Office 365 E5 + EMS E5 + Windows E5
        # trio): 040/030 emit it INSTEAD OF the DORMANT / NEVER_SIGNED_IN parents named
        # here, so a receive-only mailbox already booked for conversion to an unlicensed
        # shared mailbox was also told to consolidate the three licences it is about to
        # lose. The helper's SAVINGS-AWARE default applies: a hedged candidate books nothing
        # and leaves this consolidation live -- see its docstring.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if ((Test-DormancyRemovalPresent $priorResults -HoldSafe) -or
            (Test-LoaIdleCardPresent $priorResults) -or   # finding 31: one held over recent Copilot use does not count
            (Test-SharedMbxConversionClaimed $priorResults) -or
            $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }
        # Same-seat class (a), found by the matrix guard's E3-trio stack (2026-09-04): 020's
        # MDO-netted SHARED_MAILBOX arm and 125's netted GUEST_REVIEW arm each price the WHOLE
        # stack this scenario would consolidate (Tier 2, so OutputWriter SUMS them with the
        # bundle delta: 593.52 / 572.28 summed on a 545.16 trio, the row itself clamped to
        # 545.16 by the per-user savings cap -- which is what hid the size of it). Both arms
        # are deliberately unstamped -- they keep a licence on the seat -- so the
        # Get-PriorClaimedSkus netting below cannot see them. 025 needs no term: it stamps
        # every priced SKU and the netting below absorbs it.
        #
        # THE `-gt 0` FILTER IS LANDMINE-ONLY HERE, said plainly rather than dressed up as a
        # live discriminator (the same convention as the gross-delta term at :413-418, and as
        # 215's 025 defer). Measured, not argued: the `-gt 0` -> `-ge 0` mutant moves zero
        # seats across the 6,864-seat synthetic sweep, and no retained run fires this scenario
        # at all. 020's retain arms are not what it protects -- they emit
        # SHARED_MAILBOX_RETAIN / SHARED_MAILBOX_HOLD, which the tag list above never names,
        # so the TAG LIST is their protection, not the filter. And neither producer has a zero
        # arm that can reach a stack this scenario fires on: 125's alternative stack tops out
        # at 139.68/yr (Entra ID P1 76.92 + Exchange Plan 1 42.00 + MDO P1 20.76) against a
        # trio costing at least 451.68 (the 19.79 no-Teams Office 365 E3 spelling makes the
        # cheapest qualifying trio 37.64/mo), so its netted figure is never non-positive here, and
        # both of 020's SHARED_MAILBOX arms need an account costing no more than a standalone
        # MDO P1 (20.76/yr) to book zero -- an EXCHANGEDESKLESS-only seat, which holds no trio
        # at all. The term is kept for symmetry with 215's copy, where it IS live on 125's
        # not-cheaper arm, and as a landmine should either producer gain a reachable zero arm
        # under these tags; its own It therefore drives it with a hand-built prior.
        #
        # THE TERM SITS ABOVE THE E3/E5 SPLIT, so it covers EITHER EDITION of the trio. The
        # E5 one (Office 365 E5 + EMS E5 + Windows Enterprise E5, 881.04/yr) moved the same
        # way and by more: 1008.84 summed on 881.04, now 860.28 on the shared-mailbox seat and
        # 839.04 on the guest one. Co-held stacks (a trio plus Visio, or both trios at once)
        # move with them. An ordering pin in the tests holds the term above both branches.
        #
        # IT ALSO REMOVES THE BF-116 VISIBLE-AT-ZERO CARD on 020's Tier-1 safe-removal arm and
        # 125's Tier-1 covered-outright / no-dependency arms, where the netting used to drive
        # the delta non-positive and leave a Review card behind. That card's closing sentence
        # pointed the reader at a duplicate-licence assessment -- which on a whole-stack
        # removal does not exist, and whose premise ("if those licenses stay on the account")
        # is false, because they do not stay. BF-116 governs the 070-DUPLICATE netting path,
        # where the trace is what the reader needs; it does not govern a defer. This scenario
        # already vanishes silently for 010/030/040/050, so this is that ruling's scope stated
        # explicitly, not an override -- and the retain-arm path it DOES govern keeps its card
        # (a full-set test pins it at Savings 0 / Review beside 025's claim).
        foreach ($wholeTag185 in @('SHARED_MAILBOX', 'GUEST_REVIEW')) {
            if ($priorResults.ContainsKey($wholeTag185) -and
                (@($priorResults[$wholeTag185] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        }
        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up; 72 measured seats):
        # 130 books this whole stack against one Exchange plan, every member of either trio
        # included, so a consolidation beside it books euros that replacement already counts.
        # Above the E3/E5 split for the same reason as the term above. Savings-aware: a 130 card
        # that books nothing keeps the stack, and there the consolidation is a live alternative.
        if (Test-LegacyServiceReplacementBooked $priorResults) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135's Mail
        # Contact conversion frees this whole stack, every member of either trio included, so a
        # consolidation beside it books euros the conversion already counts; 215 carries the same
        # predicate, since this card standing down releases its Windows licence. Savings-aware.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-ForwardingReclaimBooked $priorResults -HoldSafe) { return $null }
        # Skip if already has unified M365 suite or suite inversion already fired.
        # BF-115: MICROSOFT365_E5 -- the modern Microsoft 365 E5 partnumber -- was missing
        # while its E3 sibling MICROSOFT365_E3 was already listed, so an M365 E5 holder who
        # ALSO carried the Office 365 E5 + EMS E5 + Windows E5 trio was told to consolidate
        # into a unified bundle they already own.
        #
        # A LITERAL ADDITION, deliberately, NOT the held-OR-canonical alias hop this repo
        # normally reaches for. Measured, not assumed: every target this scenario can pick
        # (SPE_E3 / Microsoft_365_E3_(no_Teams) / SPE_E5 / SPE_E5_NOPSTNCONF / the two
        # no-Teams M365 E5 spellings) resolves to SPE_E3 or SPE_E5, so a canonical-aware
        # membership test here would fire for ANY held SKU sharing the target's anchor. That
        # would (a) make Get-BundleScopeNotes' own family-equivalent skip below dead code, and
        # (b) cost the customer a real finding -- someone holding a no-Teams M365 E3 AND the
        # separate O365 E3 + EMS + Windows trio still has a genuine consolidation to make on
        # that trio, and the duplicate suite is already 070-DuplicateDetection's territory.
        #
        # The VARIANT target spellings (Microsoft_365_E3_(no_Teams), SPE_E5_NOPSTNCONF, the
        # two no-Teams M365 E5 spellings) are deliberately NOT added here -- cubic PR #165
        # asked for exactly that, and it would over-suppress. Measured against
        # M365SkuData.json rather than argued: a seat holding Microsoft_365_E3_(no_Teams)
        # beside the with-Teams ENTERPRISEPACK trio is NOT a settled double-claim -- the
        # no-Teams bundle does not cover ENTERPRISEPACK (TEAMS1 and TEAMS_EXPLORATORY are
        # missing), so 070-DuplicateDetection's suite-covers-suite pass does not claim that
        # source, and a pinned test (Scenarios.Tests.ps1, "Cubic (PR #83, Finding 2)")
        # asserts the BUNDLE rec still fires for that exact shape. What IS wrong is narrower
        # and is fixed where it happens: recommending a consolidation INTO a bundle the seat
        # ALREADY holds. Each branch below tests its own RESOLVED target for that, which
        # covers every spelling the maps can produce -- E3 as well as E5, and without a
        # second literal list to drift out of step with $e3TargetOf / $e5BundleMap.
        $hasUnifiedM365 = @($ctx.SkuList | Where-Object { $_ -in @("SPE_E3","SPE_E5","MICROSOFT365_E3","MICROSOFT365_E5","Microsoft_365_E3_Extra_Features") }).Count -gt 0
        if ($hasUnifiedM365) { return $null }
        # BF-160: E5_CONSOLIDATION DROPPED, and SUITE_INVERSION moved into the SKU-precise
        # collection below.
        #
        # 085-SuiteInversion emits E5_CONSOLIDATION on both of its non-booking exits
        # (085:242 unpriced, 085:291 "not cheaper"), always at Savings = 0 and never stamped,
        # so a savings-aware or SKU-precise form of the term could never fire and the bare
        # form was pure deletion. The two cards are not in conflict either: 085 books nothing
        # and names no action to take, while this scenario books a real figure for a
        # DIFFERENT target (a unified Microsoft 365 bundle, not an Office 365 E5), and the
        # standing rule is that a prior booking 0 is a retain rather than a claim (026/D3,
        # 070/BF-015). The both-options directive says release it. Zero-and-demote is NOT the
        # answer here, unlike 145<->195 or 232: that contract applies when a competing route
        # has actually claimed the seat, and 085 has claimed nothing -- zeroing this card
        # would discard the only costed figure on it, which is deletion by another name.
        #
        # Reachability is ordinary: an Office 365 E3 trio holder co-holding one priced
        # E5-absorbed add-on (ENTERPRISEPACK 27.58 + Power BI Pro 12.10 against an
        # ENTERPRISEPREMIUM at 43.49) lands on 085's zero arm.

        # BF-104 (same-seat class a). Both branches below propose replacing the user's
        # Office 365 suite as part of a three-licence consolidation, and two earlier
        # scenarios propose their OWN mutually exclusive replacement for that same suite:
        # 080-FrontlinePipeline (Priority 80) swaps it for F3/F1 or an E1/Business Basic
        # rescue, and 090-TeamsUnbundling (Priority 90) swaps it for its no-Teams twin.
        # ENTERPRISEPACK and ENTERPRISEPREMIUM sit in BOTH of their trigger sets, and every
        # rec involved is Tier 2, so OutputWriter SUMS them -- one seat, two or three
        # different destination SKUs, and euros counted more than once.
        #
        # SAVINGS-AWARE (cross-cutting rule 1): 080 stamps FlaggedSkus on its
        # FRONTLINE_BLOCKED cards too, which are always Savings=0 hedges rather than claims
        # on the seat, and the `Savings -gt 0` filter drops them for free -- which is also
        # why FRONTLINE_BLOCKED needs no separate mention here.
        #
        # SKU-PRECISE: both producers stamp Metadata.FlaggedSkus naming the ONE suite they
        # priced, and a user can hold two suites (that is the whole premise of this
        # scenario's co-held-survivor disclosure). A positive claim about a DIFFERENT seat
        # must not delete this consolidation, so each branch matches its own selected
        # source SKU against these lists rather than trusting the tag alone.
        #
        # BF-160 adds a fourth producer to the same list. 085-SuiteInversion prices
        # consolidating a base suite plus its paid add-ons INTO an E5, and since cubic
        # PR #165 (085:289) its savings-bearing arm stamps that BASE alongside the absorbed
        # add-ons -- so when the base is the very Office 365 suite one of the branches below
        # picked, the two cards are competing replacements for one licence and this branch
        # stands down; when 085 landed on a DIFFERENT co-held suite, this consolidation is
        # untouched. The zero-savings E5_CONSOLIDATION arm carries no stamp, so the
        # `Savings -gt 0` filter drops it here exactly as it drops FRONTLINE_BLOCKED --
        # which is the whole reason the tag needed no term of its own above.
        #
        # Collected ONCE here; the E3 and E5 branches below each test their own pick.
        $claimedSuiteSkus185 = @()
        foreach ($claimKey185 in @('FRONTLINE', 'FRONTLINE_RESCUE', 'TEAMS_UNBUNDLING', 'SUITE_INVERSION')) {
            if ($priorResults.ContainsKey($claimKey185)) {
                $claimedSuiteSkus185 += @($priorResults[$claimKey185] | Where-Object { $_.Savings -gt 0 } |
                    ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
            }
        }
        # 180-E5VoiceShelfware is deliberately NOT in that list. Its ENTERPRISEPREMIUM ->
        # ENTERPRISEPREMIUM_NOPSTNCONF map prices both sides at 43.49, so E5_VOICE returns
        # null for this scenario's entire E5 population and the guard could never fire. A
        # defence that cannot be falsified is worse than none (the 255:18-26 precedent):
        # it reads as protection while pinning nothing.

        # O365 E3/E5 EEA no-Teams variants (same partnumber strings used in 230-DefenderOverlap.ps1
        # and 285-PurviewUnderutilized.ps1) -- without these, EEA tenants on the no-Teams SKUs never
        # match the a-la-carte bundle check below (silent false negative on EEA tenants).
        # KNOWN DATA GAP (BF-009, re-verified against M365SkuPricing.csv): of the EEA/no-Teams
        # spellings below, only "Office_365_E5_EEA_(no_Teams)_without_Audio_Conferencing" still has
        # no price row. Get-SkuMonthlyPrice returns 0 for it, which understates $alaCarte below and
        # pushes $delta negative -- the $delta -gt 0 guard then safely never fires for a user on
        # exactly that SKU (no wrong number ships; that one EEA path stays inert until a real price
        # is added). "Office_365_E3_(no_Teams)" (19.79), "O365_w/o_Teams_Bundle_E3" (19.79) and
        # "Office_365_w/o_Teams_Bundle_E5" (35.71) ARE priced and their paths are LIVE -- the older
        # version of this comment claimed all three were unpriced, which had stopped being true.
        # Do not confuse the missing SOURCE row with "Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing"
        # (53.25), which is the Microsoft 365 TARGET spelling and does exist.
        $o365E3Skus = @("ENTERPRISEPACK","O365_w/o_Teams_Bundle_E3","Office_365_E3_(no_Teams)")
        $o365E5Skus = @("ENTERPRISEPREMIUM","ENTERPRISEPREMIUM_NOPSTNCONF","Office_365_w/o_Teams_Bundle_E5","Office_365_E5_EEA_(no_Teams)_without_Audio_Conferencing")

        # BF-084a: the Windows leg of each stack is an ALLOW-LIST, not a bare literal, and the
        # spelling that actually matched is threaded through the price, the stack membership and
        # the FlaggedSkus stamp below. Today each list holds exactly one member, so this is
        # behaviour-neutral by construction (a test pins that); it exists because the literal was
        # repeated at four sites per branch, and a widened trigger would then have quoted one
        # spelling's price for a seat holding another, stamped a licence the seat does not hold,
        # and -- via Get-BundleScopeNotes' `$heldSku -in $StackMembers` skip -- named the actually
        # held Windows licence as "remaining separate cost" on a card that had just consolidated
        # it away. WIDENING THESE LISTS IS A SEPARATE, OWNER-GATED DECISION (BF-084b): four of the
        # five Windows spellings are deliberately hedged at Savings=0/Review by
        # 215-WindowsLicenseWaste (215:127 VDA channel, 215:138 WIN_ENT_E5 product terms), and 215
        # defers to a savings-bearing BUNDLE -- so admitting one here would suppress exactly the
        # hedge it exists to protect.
        $winE3Skus = @("WIN10_PRO_ENT_SUB")
        $winE5Skus = @("WIN10_VDA_E5")

        $hasO365E3 = @($ctx.SkuList | Where-Object { $_ -in $o365E3Skus }).Count -gt 0
        $hasEmsE3  = @($ctx.SkuList | Where-Object { $_ -eq "EMS" }).Count -gt 0
        $hasWinE3  = @($ctx.SkuList | Where-Object { $_ -in $winE3Skus }).Count -gt 0
        $hasO365E5 = @($ctx.SkuList | Where-Object { $_ -in $o365E5Skus }).Count -gt 0
        $hasEmsE5  = @($ctx.SkuList | Where-Object { $_ -eq "EMSPREMIUM" }).Count -gt 0
        $hasWinE5  = @($ctx.SkuList | Where-Object { $_ -in $winE5Skus }).Count -gt 0

        # BF-116: the visible-at-zero card an E3 branch may produce when 070's claim drives its
        # delta non-positive. Held rather than returned so the E5 branch below still gets its
        # chance -- an early return on a holder of BOTH complete trios would delete an
        # unclaimed, legitimately profitable E5 consolidation, exactly the trap $e3SeatClaimed185
        # and $e3TargetHeld185 are folded into the emit guard to avoid. Declared here because
        # PowerShell has no block scope but an unassigned read under Set-StrictMode throws.
        $deferredCard185 = $null

        if ($hasO365E3 -and $hasEmsE3 -and $hasWinE3) {
            # The E3 branch had the SAME order dependence as the E5 branch below, unflagged and
            # with a LARGER swing: all three admitted sources are priced, and each maps to its
            # own target, so a user co-holding ENTERPRISEPACK (27.58 -> SPE_E3 39.67, delta
            # 5.76/mo = 69.12/yr) and Office_365_E3_(no_Teams) (19.79 -> the no-Teams E3 36.43,
            # delta 1.21/mo = 14.52/yr) got EUR 69.12 or EUR 14.52 purely on the order Graph
            # returned their licences -- a EUR 54.60/yr swing, a different product, AND a
            # different Teams position (SPE_E3 bundles TEAMS1; the no-Teams target does not).
            # Ranked by the computed DELTA, same idiom as the E5 branch. The EMS/Windows add-on
            # constant is identical across candidates, so it cancels from the ordering.
            $e3TargetOf = { param($s) if ($s -in @('O365_w/o_Teams_Bundle_E3', 'Office_365_E3_(no_Teams)')) { 'Microsoft_365_E3_(no_Teams)' } else { 'SPE_E3' } }
            $e3Candidates185 = @($ctx.SkuList | Where-Object { $_ -in $o365E3Skus })
            $o365E3Sku = @($e3Candidates185 |
                Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 } |
                Sort-Object @{ Expression = { [decimal](Get-SkuMonthlyPrice $_) - [decimal](Get-SkuMonthlyPrice (& $e3TargetOf $_)) } }, @{ Expression = { $_ } }) |
                Select-Object -First 1
            if (-not $o365E3Sku) { $o365E3Sku = @($e3Candidates185 | Sort-Object) | Select-Object -First 1 }
            # BF-104: an earlier scenario already priced a replacement for THIS Office 365 E3
            # seat (see the collection block above). Skip THIS branch's card only, via the
            # flag folded into the delta guard below -- the claim covers the E3 seat, not the
            # independent E5 trio, and the pre-existing delta-failure path already falls
            # through to the E5 branch (post-review fix: an early `return $null` here also
            # deleted an unclaimed, legitimately profitable E5 consolidation for a holder of
            # BOTH complete a-la-carte trios).
            $e3SeatClaimed185 = $claimedSuiteSkus185 -contains $o365E3Sku
            # BF-084a: same deterministic priced-preferred pick as $o365E3Sku above -- cheapest
            # priced spelling first (under-commit, this repo's standing preference when a figure
            # is ambiguous) with an explicit partnumber tie-break, because Sort-Object is NOT
            # stable in PowerShell. The unpriced fallback is deliberate and mirrors the E3 suite
            # pick rather than the E5 branch's `no priced candidate, no recommendation`: the
            # trigger above guarantees at least one held candidate, so $winE3Sku can never be
            # $null here (a $null would silently put $null into $stackMembers185 and the
            # FlaggedSkus stamp). If BF-084b ever widens the list, revisit whether an unpriced
            # spelling should instead skip the branch -- see the 185:334-342 lesson.
            $winE3Sku = @($ctx.SkuList |
                Where-Object { $_ -in $winE3Skus -and (Get-SkuMonthlyPrice $_) -gt 0 } |
                Sort-Object @{ Expression = { [decimal](Get-SkuMonthlyPrice $_) } }, @{ Expression = { $_ } }) |
                Select-Object -First 1
            if (-not $winE3Sku) { $winE3Sku = @($ctx.SkuList | Where-Object { $_ -in $winE3Skus } | Sort-Object) | Select-Object -First 1 }
            $alaCarte = (Get-SkuMonthlyPrice $o365E3Sku) + (Get-SkuMonthlyPrice "EMS") + (Get-SkuMonthlyPrice $winE3Sku)
            # RC4: a no-Teams (EEA-unbundled) Office 365 E3 stack consolidates to the no-Teams
            # Microsoft 365 E3, not the with-Teams SPE_E3 -- comparing to the pricier with-Teams
            # bundle understated the delta AND silently changed the user's Teams position.
            $isNoTeamsE3 = $o365E3Sku -in @('O365_w/o_Teams_Bundle_E3', 'Office_365_E3_(no_Teams)')
            $bundleSku = if ($isNoTeamsE3) { 'Microsoft_365_E3_(no_Teams)' } else { 'SPE_E3' }
            # cubic PR #165: never advise consolidating INTO a bundle this seat already holds.
            # The guard at the top of the file catches the four commercial spellings only, so
            # a no-Teams M365 E3 holder with a no-Teams O365 E3 trio was told to buy a second
            # unit of the licence already on the account -- and there the duplicate IS a
            # settled double-claim, since Microsoft_365_E3_(no_Teams) fully covers both
            # O365_w/o_Teams_Bundle_E3 and EMS (verified against M365SkuData.json), which is
            # 070-DuplicateDetection's full-cost claim. Folded into the emit guard rather than
            # returned early, for the same reason $e3SeatClaimed185 is: an early return here
            # also deletes an unclaimed, legitimately profitable E5 consolidation on a holder
            # of both complete trios.
            $e3TargetHeld185 = $ctx.SkuList -contains $bundleSku
            $bundleCost = Get-SkuMonthlyPrice $bundleSku
            # Batch 2 (co-held disclosure): the stack arithmetic above covers exactly the
            # three named licenses -- any other paid SKU this user holds survives the
            # consolidation as separate cost unless the target bundle happens to include
            # it (SuiteIncludes, alias-resolved -- 085's idiom). Name the survivors so
            # "the unified bundle" is not read as absorbing the whole account.
            # Cubic (PR #83, Finding 4): mirror 085-SuiteInversion's suite-covers-suite
            # classification -- a co-held SUITE (not a point SKU) whose every component
            # the target bundle covers is SUPERSEDED, not a surviving separate cost.
            # Without this, e.g. a co-held Business Basic under an SPE_E3 target was
            # wrongly named as "remaining separate cost" when the target subsumes it
            # entirely. A suite already claimed by 070-DuplicateDetection's DUPLICATE/
            # DUPLICATE_REVIEW pass is silently dropped from both lists (its euros are
            # already spoken for on that card). (Finding 7: classification now lives in
            # the single shared Get-BundleScopeNotes function above.)
            $stackMembers185 = @($o365E3Sku, 'EMS', $winE3Sku)
            $notes185 = Get-BundleScopeNotes -SkuList $ctx.SkuList -SkuData $tenant.SkuData -PriorResults $priorResults -StackMembers $stackMembers185 -BundleSku $bundleSku
            # BF-116: net any stack member 070 has already claimed out of the baseline. The
            # GROSS delta is kept because it is what decides whether this seat had a real
            # consolidation to begin with -- only a finding the netting TOOK AWAY earns the
            # visible-at-zero card below; a stack that was never worth consolidating keeps its
            # pre-existing silence.
            #
            # That gross-delta term is LANDMINE-ONLY with today's catalogue, said plainly
            # rather than left as an unfalsifiable guard (125's Max-floor posture): every
            # priced source spelling either branch can pick has a positive gross delta against
            # its own target, so the term cannot currently discriminate. It is kept because a
            # future price row is precisely what would make it discriminate, and at that point
            # it is what stops a card appearing out of nothing.
            #
            # By the same arithmetic, the netted-but-still-positive render (a priced card whose
            # figure carries the exclusion sentence) is unreachable today: on both branches the
            # cheapest claimable stack member costs more than the gross delta, so any netting
            # that bites at all takes the delta non-positive. The note is wired into the priced
            # texts anyway, because the alternative is a card that silently shows a subtraction
            # its own arithmetic never explains the day a price moves.
            $netting185 = Get-BundleStackNetting -StackMembers $stackMembers185 -PriorResults $priorResults
            $grossDelta185 = [math]::Round($alaCarte - $bundleCost, 2)
            # Max floor so a claimed stack priced at or above the a-la-carte sum reads as
            # "nothing left to consolidate" rather than as a negative baseline that could be
            # rendered to the customer.
            # The equation on a PRICED card names all three SKUs on its left, so its right
            # side must be the GROSS sum; only the saving is netted. Without this the
            # (currently unreachable) netted-positive card would name the excluded SKU and
            # omit its price in one sentence (Optibot, PR #168). The zero card keeps the
            # netted figure because its own wording ("what is left after that exclusion")
            # describes exactly that number.
            $grossAlaCarte185 = [decimal]$alaCarte
            $pricedNettingNote185 = $netting185.Note -replace '^ The figures here exclude ', ' The saving figure excludes '
            $alaCarte = [math]::Max([decimal]0, [decimal]$alaCarte - [decimal]$netting185.Monthly)
            $delta = [math]::Round($alaCarte - $bundleCost, 2)
            # $bundleCost guard: a missing bundle price (returns 0) would make delta equal the
            # full a-la-carte cost and inflate savings by 100%.
            if (-not $e3SeatClaimed185 -and -not $e3TargetHeld185 -and $bundleCost -gt 0 -and $delta -gt 0) {
                $annSave = [math]::Round($delta * 12, 2)
                $rec = [Recommendation]::new()
                if ($isNoTeamsE3) {
                    $rec.Text = "$(Resolve-SkuFriendlyName $o365E3Sku) + EMS E3 + Windows E3 = $([char]0x20AC)$($grossAlaCarte185.ToString('N2', [cultureinfo]::InvariantCulture))/mo. $(Resolve-SkuFriendlyName $bundleSku) is $([char]0x20AC)$($bundleCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo -- consolidating to the unified no-Teams bundle keeps the current Teams position and may be worth considering. Potential savings: $([char]0x20AC)$($delta.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($annSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$($pricedNettingNote185)$($notes185.ScopeNote)$($notes185.SupersededNote)"
                } else {
                    $rec.Text = "O365 E3 + EMS E3 + Windows E3 = $([char]0x20AC)$($grossAlaCarte185.ToString('N2', [cultureinfo]::InvariantCulture))/mo. M365 E3 is $([char]0x20AC)$($bundleCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo -- consolidating to the unified bundle is an option. Potential savings: $([char]0x20AC)$($delta.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($annSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$($pricedNettingNote185)$($notes185.ScopeNote)$($notes185.SupersededNote)"
                }
                $rec.Savings = $annSave; $rec.Confidence = 'High'; $rec.Tier = 2
                # BF-104: name every licence whose euros this figure consumes, so a later
                # scenario proposing its own action on any of the three can defer SKU-precisely
                # (215-WindowsLicenseWaste already defers on the BUNDLE tag; the reverse
                # defers added in this batch key on the tag too, but the stamp is what lets a
                # future single-claimant check be precise rather than tag-wide).
                # INSIDE the delta guard by design: an unpriced or negative-delta path returns
                # no card at all, and a claim with no card behind it is a claim nobody can see.
                $rec.Metadata.FlaggedSkus = [string[]]$stackMembers185
                return $rec
            } elseif (-not $e3SeatClaimed185 -and -not $e3TargetHeld185 -and $bundleCost -gt 0 -and
                      $netting185.Monthly -gt 0 -and $grossDelta185 -gt 0) {
                # BF-116 (owner decision 2026-08-18): NEVER a vanishing card. The netting can
                # take a real consolidation below the bundle price -- the E3 trio at EUR 45.43
                # less a 070-claimed EMS at EUR 10.92 is EUR 34.51 against an SPE_E3 at
                # EUR 39.67 -- and silently dropping the finding would leave the reader with no
                # trace of why. The card stays, states the exclusion, and books nothing.
                $rec = [Recommendation]::new()
                $rec.Text = "$(Resolve-SkuFriendlyName $o365E3Sku) + EMS E3 + Windows E3 are licensed separately on this account, and $(Resolve-SkuFriendlyName $bundleSku) ($([char]0x20AC)$($bundleCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo) would cover all three.$($netting185.Note) What is left after that exclusion is $([char]0x20AC)$($alaCarte.ToString('N2', [cultureinfo]::InvariantCulture))/mo, below the bundle price, so consolidating would raise cost rather than lower it and no saving is claimed here. Consider reviewing the duplicate-license assessment first -- if those licenses stay on the account, the unified bundle is the cheaper shape."
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                # NO FlaggedSkus stamp: this card books nothing, and the convention
                # (085:266-272, and the two stamps above) is to claim only where money is
                # booked. A stamp here would let a later scenario read a hedge as a claim.
                $deferredCard185 = $rec
            }
        }

        if ($hasO365E5 -and $hasEmsE5 -and $hasWinE5) {
            # BF-009: the E5 branch hardcoded SPE_E5 as its target while the trigger above already
            # admitted four spellings, so three of the four were pointed at a bundle that
            # re-bundles Teams and/or Audio Conferencing and understates the delta. The E3 branch
            # has had a variant-preserving target since RC4; this brings E5 into line.
            #
            # An EXPLICIT map, deliberately -- NOT a "read TEAMS1 from the held spelling's
            # suiteIncludes, fall back to the family" computation. That shape looks more general
            # and is silently WRONG here: Office_365_E5_EEA_(no_Teams)_without_Audio_Conferencing
            # HAD no suiteIncludes entry before BF-135/PR 2 (it aliases to ENTERPRISEPREMIUM,
            # which HAS TEAMS1) -- so for any rowless spelling
            # the family fallback would classify a partnumber literally named (no_Teams) as a
            # with-Teams SKU and aim it at SPE_E5, recreating the exact defect this fixes. Because
            # that spelling is unpriced the delta guard would hide the error until a price row
            # landed. Explicit map + the data-derived drift guard in the tests is the only shape
            # that is both correct now and safe then. Same idiom as 085-SuiteInversion's
            # $e5TargetMap and 250-AudioConfShelfware's $noAudioMap.
            #
            # Every value below has its own M365SkuPricing.csv row, so no delta is ever taken
            # against an alias-resolved or absent price.
            $e5BundleMap = @{
                'ENTERPRISEPREMIUM'                                      = 'SPE_E5'
                'ENTERPRISEPREMIUM_NOPSTNCONF'                           = 'SPE_E5_NOPSTNCONF'
                'Office_365_w/o_Teams_Bundle_E5'                         = 'Microsoft_365_E5_(no_Teams)'
                'Office_365_E5_EEA_(no_Teams)_without_Audio_Conferencing' = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing'
            }
            # DETERMINISTIC pick. Two separate order hazards, and only fixing the first is what
            # cubic caught on PR #154:
            #  (a) $o365E5Skus contains an unpriced spelling, so a bare first-match let an
            #      unpriced entry listed first collapse $alaCarte and silently delete the finding;
            #  (b) THREE of the four spellings are priced, so a user holding two of them still had
            #      the target, the savings and the Teams/Audio wording decided by SkuList order.
            # Sorting by price then partnumber removes both: the pick no longer depends on the
            # order Graph happened to return licences in, and choosing the smallest DELTA
            # under-commits, which is this repo's standing preference when a figure is ambiguous.
            #
            # Sort on the DELTA, not on the source price (cubic PR #154 round 2). Those are not
            # the same ordering here, because each source maps to a DIFFERENT target: the cheapest
            # SOURCE is Office_365_w/o_Teams_Bundle_E5 (35.71 -> Microsoft_365_E5_(no_Teams) 53.25,
            # delta 12.39/mo) while the smallest DELTA is ENTERPRISEPREMIUM (43.49 -> SPE_E5 61.04,
            # delta 12.38/mo). Sorting by source price therefore picked a saving EUR 0.01/mo HIGHER
            # than the smallest available -- so the comment above claimed an under-commitment the
            # code did not deliver. Verified against M365SkuPricing.csv, not assumed.
            # The EMS/Windows add-on constant is identical for every candidate, so it cancels and
            # (source - target) is the correct ordering key.
            # Sort-Object is NOT stable in PowerShell, hence the explicit partnumber tie-break.
            $e5Candidates = @($ctx.SkuList | Where-Object { $_ -in $o365E5Skus })
            $e5TargetOf = { param($s) if ($e5BundleMap.ContainsKey($s)) { $e5BundleMap[$s] } else { 'SPE_E5' } }
            $o365E5Sku = @($e5Candidates |
                Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 } |
                Sort-Object @{ Expression = { [decimal](Get-SkuMonthlyPrice $_) - [decimal](Get-SkuMonthlyPrice (& $e5TargetOf $_)) } }, @{ Expression = { $_ } }) |
                Select-Object -First 1
            # cubic PR #154 r3: the old fallback re-admitted an UNPRICED candidate after the
            # priced filter had just excluded it, which is self-defeating -- $alaCarte would then
            # be computed from a 0.00 source price. No wrong number could ship (the resulting
            # delta is negative and the `$delta -gt 0` guard blocks it, verified), but "compute a
            # figure from a price we do not have and rely on a downstream guard to catch it" is
            # the shape this whole PR is removing. No priced candidate, no recommendation.
            # This also makes the EEA no-Teams/no-AC target unreachable, which is what the two
            # sibling findings about its missing suiteIncludes entry depended on.
            # BF-116: `return $deferredCard185` rather than `$null` at all three of this
            # branch's early exits -- the variable is $null unless the E3 branch above held a
            # visible-at-zero card, so this is behaviour-identical when it did not, and it
            # stops a rare both-trios seat losing that card to an unrelated E5 guard.
            if (-not $o365E5Sku) { return $deferredCard185 }
            # BF-104: an earlier scenario already priced a replacement for THIS Office 365 E5
            # seat (see the collection block above).
            if ($claimedSuiteSkus185 -contains $o365E5Sku) { return $deferredCard185 }
            # BF-084a -- see the E3 branch's identical pick for the full reasoning.
            $winE5Sku = @($ctx.SkuList |
                Where-Object { $_ -in $winE5Skus -and (Get-SkuMonthlyPrice $_) -gt 0 } |
                Sort-Object @{ Expression = { [decimal](Get-SkuMonthlyPrice $_) } }, @{ Expression = { $_ } }) |
                Select-Object -First 1
            if (-not $winE5Sku) { $winE5Sku = @($ctx.SkuList | Where-Object { $_ -in $winE5Skus } | Sort-Object) | Select-Object -First 1 }
            $alaCarte = (Get-SkuMonthlyPrice $o365E5Sku) + (Get-SkuMonthlyPrice "EMSPREMIUM") + (Get-SkuMonthlyPrice $winE5Sku)
            # Default to SPE_E5 so an unmapped future spelling degrades to today's behaviour
            # rather than to a zero price (which would book the stack's full cost as savings).
            $bundleSku = if ($e5BundleMap.ContainsKey($o365E5Sku)) { $e5BundleMap[$o365E5Sku] } else { 'SPE_E5' }
            # cubic PR #165 -- see the E3 branch's identical check for the reasoning. An
            # early return is right HERE (unlike there): this is the last branch, so there is
            # no later consolidation left to protect. Reachable in both directions: a held
            # SPE_E5_NOPSTNCONF beside an ENTERPRISEPREMIUM_NOPSTNCONF trio is also a settled
            # 070 double-claim (that target fully covers both the source and EMSPREMIUM),
            # while a held Microsoft_365_E5_(no_Teams) is not (070 finds uncovered plans) --
            # but pointing a seat at a bundle it already owns is incoherent advice either way.
            if ($ctx.SkuList -contains $bundleSku) { return $deferredCard185 }
            $bundleCost = Get-SkuMonthlyPrice $bundleSku
            # Batch 2 (co-held disclosure): the stack arithmetic above covers exactly the
            # three named licenses -- any other paid SKU this user holds survives the
            # consolidation as separate cost unless the target bundle happens to include
            # it (SuiteIncludes, alias-resolved -- 085's idiom). Name the survivors so
            # "the unified bundle" is not read as absorbing the whole account.
            # Cubic (PR #83, Finding 4): mirror 085-SuiteInversion's suite-covers-suite
            # classification -- a co-held SUITE (not a point SKU) whose every component
            # the target bundle covers is SUPERSEDED, not a surviving separate cost. A
            # suite already claimed by 070-DuplicateDetection's DUPLICATE/DUPLICATE_REVIEW
            # pass is silently dropped from both lists (its euros are already spoken for
            # on that card). (Finding 7: classification now lives in the single shared
            # Get-BundleScopeNotes function above.)
            # BF-009: -BundleSku must follow the resolved target, not a literal. This is
            # load-bearing beyond cosmetics -- Get-BundleScopeNotes builds its component set from
            # SuiteIncludes[$BundleSku], and SPE_E5 carries TEAMS1 (plus RIGHTSMANAGEMENT, STREAM
            # and the two viral plans) that Microsoft_365_E5_(no_Teams) does not, so the wrong
            # target made the co-held/superseded disclosure claim the no-Teams bundle absorbs
            # things it does not.
            $stackMembers185 = @($o365E5Sku, 'EMSPREMIUM', $winE5Sku)
            $notes185 = Get-BundleScopeNotes -SkuList $ctx.SkuList -SkuData $tenant.SkuData -PriorResults $priorResults -StackMembers $stackMembers185 -BundleSku $bundleSku
            # BF-116 -- see the E3 branch's identical netting for the full reasoning. Reachable
            # here too: a co-held SPE_E5_NOPSTNCONF covers every EMSPREMIUM component, and it is
            # not in the $hasUnifiedM365 guard list at the top of this file.
            $netting185 = Get-BundleStackNetting -StackMembers $stackMembers185 -PriorResults $priorResults
            $grossDelta185 = [math]::Round($alaCarte - $bundleCost, 2)
            # The equation on a PRICED card names all three SKUs on its left, so its right
            # side must be the GROSS sum; only the saving is netted. Without this the
            # (currently unreachable) netted-positive card would name the excluded SKU and
            # omit its price in one sentence (Optibot, PR #168). The zero card keeps the
            # netted figure because its own wording ("what is left after that exclusion")
            # describes exactly that number.
            $grossAlaCarte185 = [decimal]$alaCarte
            $pricedNettingNote185 = $netting185.Note -replace '^ The figures here exclude ', ' The saving figure excludes '
            $alaCarte = [math]::Max([decimal]0, [decimal]$alaCarte - [decimal]$netting185.Monthly)
            $delta = [math]::Round($alaCarte - $bundleCost, 2)
            if ($bundleCost -gt 0 -and $delta -gt 0) {
                $annSave = [math]::Round($delta * 12, 2)
                $rec = [Recommendation]::new()
                # BF-009: the preserved-position clause is derived from the CHOSEN TARGET's own
                # suiteIncludes, so it can never contradict the map above. The Count -gt 0 guard is
                # required: the two entry-less spellings must produce NO claim rather than a false
                # one ("unknown" must never read as "bundles nothing").
                # cubic PR #154 r3 -- a real bug in the guard directly below, and exactly the
                # trap its own comment claims to prevent. `@($hash['missingKey'])` is a ONE-
                # element array containing $null, NOT an empty one, so `.Count -gt 0` passed for
                # an unknown target and `-notcontains 'TEAMS1'` was trivially true: the card then
                # claimed BOTH the Teams and Audio Conferencing positions were preserved for a
                # target whose composition is unknown. ContainsKey first; empty array otherwise.
                $tgtInc185 = if ($tenant.SkuData.SuiteIncludes -and $tenant.SkuData.SuiteIncludes.ContainsKey($bundleSku)) {
                    @($tenant.SkuData.SuiteIncludes[$bundleSku])
                } else { @() }
                $posParts185 = @()
                if ($tgtInc185.Count -gt 0 -and $tgtInc185 -notcontains 'TEAMS1')     { $posParts185 += 'Teams' }
                if ($tgtInc185.Count -gt 0 -and $tgtInc185 -notcontains 'MCOMEETADV') { $posParts185 += 'Audio Conferencing' }
                $srcName185 = Resolve-SkuFriendlyName $o365E5Sku
                $tgtName185 = Resolve-SkuFriendlyName $bundleSku
                if ($posParts185.Count -gt 0) {
                    $rec.Text = "$srcName185 + EMS E5 + Windows E5 = $([char]0x20AC)$($grossAlaCarte185.ToString('N2', [cultureinfo]::InvariantCulture))/mo. $tgtName185 is $([char]0x20AC)$($bundleCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo -- consolidating to the unified bundle keeps the current $($posParts185 -join ' and ') position and may be worth considering. Potential savings: $([char]0x20AC)$($delta.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($annSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$($pricedNettingNote185)$($notes185.ScopeNote)$($notes185.SupersededNote)"
                } else {
                $rec.Text = "O365 E5 + EMS E5 + Windows E5 = $([char]0x20AC)$($grossAlaCarte185.ToString('N2', [cultureinfo]::InvariantCulture))/mo. M365 E5 is $([char]0x20AC)$($bundleCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo -- consolidating to the unified bundle is an option. Potential savings: $([char]0x20AC)$($delta.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($annSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$($pricedNettingNote185)$($notes185.ScopeNote)$($notes185.SupersededNote)"
                }
                $rec.Savings = $annSave; $rec.Confidence = 'High'; $rec.Tier = 2
                # BF-104 -- see the E3 branch's identical stamp for the reasoning. Inside the
                # delta guard for the same reason: no card, no claim.
                $rec.Metadata.FlaggedSkus = [string[]]$stackMembers185
                return $rec
            } elseif ($bundleCost -gt 0 -and $netting185.Monthly -gt 0 -and $grossDelta185 -gt 0) {
                # BF-116 -- the E5 twin of the E3 visible-at-zero card above. Overwrites a held
                # E3 card only when the E5 stack ALSO had a real consolidation the netting took
                # away, in which case either card tells the same story and the later, larger
                # stack is the more informative one to show.
                $rec = [Recommendation]::new()
                $rec.Text = "$(Resolve-SkuFriendlyName $o365E5Sku) + EMS E5 + Windows E5 are licensed separately on this account, and $(Resolve-SkuFriendlyName $bundleSku) ($([char]0x20AC)$($bundleCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo) would cover all three.$($netting185.Note) What is left after that exclusion is $([char]0x20AC)$($alaCarte.ToString('N2', [cultureinfo]::InvariantCulture))/mo, below the bundle price, so consolidating would raise cost rather than lower it and no saving is claimed here. Consider reviewing the duplicate-license assessment first -- if those licenses stay on the account, the unified bundle is the cheaper shape."
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                $deferredCard185 = $rec
            }
        }

        return $deferredCard185
    }
}
