# 085-SuiteInversion.ps1 - E3 + add-ons -> E5 upgrade opportunity
# Source: M365-LOA.ps1 lines 4662-4687
@{
    Tag = 'SUITE_INVERSION'; Category = 'Suite Inversion'; Tier = 2; Confidence = 'High'; Priority = 85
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
        if (-not $tenant -or -not $tenant.SkuData) { return $null }
        # Suppress if already flagged for removal by Tier 1. Task B6 (closes the PR #99
        # final-review asymmetry): the four dormancy-family tags (DORMANT/DORMANT_ADMIN/
        # AUTOMATION_ACCOUNT/NEVER_SIGNED_IN) now go through Test-FullCostRemovalClaimed
        # instead of a blanket ContainsKey check -- several 030/040 emitters produce
        # Savings=0 cards under these same tags (e.g. 040's admin AUTOMATION_ACCOUNT
        # branches), and tag-presence-only matching silently suppressed this scenario's
        # own genuinely savings-bearing finding with nothing replacing it. NO_ACTIVITY/
        # BACKGROUND_SYNC/ONBOARDING_WATCH stay blanket ContainsKey checks -- a separate,
        # deliberate convention (050-NoActivity's own removal claim and the never-signed-in
        # grace-band watch), untouched by this fix.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if ((Test-FullCostRemovalClaimed $priorResults -HoldSafe) -or
            (Test-LoaIdleCardPresent $priorResults) -or   # finding 31: one held over recent Copilot use does not count
            $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }
        # A BOOKED WHOLE-ACCOUNT SHARED-MAILBOX ROUTE (2026-11-23, one of the three double claims tracked after PR #420). 020-SharedMailbox (its removal, and its replacement with a standalone Defender for Office 365 P1 where such a policy covers the mailbox) and
        # 025-NonHumanPremium (the switch to Exchange Online Plan 2) both run before this card and price the WHOLE account: the suite this card would consolidate is inside their figure. The two
        # routes are alternatives on one seat -- a shared mailbox switched to Plan 2 or unlicensed is not also consolidated to E5 -- and OutputWriter sums every Tier 2 card, so 025's 497.76 beside this
        # card's 58.68 booked 556.44 on a 580.56 account (Office 365 E3 + Teams Phone + Power BI Pro, past 50 GB), and 020's netted 559.80 was capped only by the account cost. The whole-account route
        # is always the larger figure (it prices the same base and add-ons against one Exchange plan or none, where this card prices them against an E5), so this card stands down. TAG-LEVEL and SAVINGS-AWARE, not SKU-precise: the claim is the whole account, and 020's
        # netted arm stamps no FlaggedSkus at all. A route at 0 (020's hold and retain keys are separate tags, 025's zero arms) claims nothing and leaves this card live; 180-E5VoiceShelfware
        # carries the same two-tag shape.
        foreach ($routeTag085 in 'SHARED_MAILBOX', 'NON_HUMAN_PREMIUM') {
            if (-not $priorResults.ContainsKey($routeTag085)) { continue }
            if (@($priorResults[$routeTag085] | Where-Object { $_.Savings -gt 0 }).Count -gt 0) { return $null }
        }
        # E3Suites (tenant.SkuData) includes EDU SKUs (M365EDU_A3_FACULTY/M365EDU_A3_STUDENT).
        # The E5 comparison target is family/variant-mapped ($e5TargetMap below), but no EDU
        # target is mapped -- for an EDU tenant the real consolidation path is A3 -> A5, not
        # commercial M365 E5, and EDU SKUs are typically absent from M365SkuPricing.csv entirely
        # (Get-SkuMonthlyPrice would return 0 for the A3 side, producing a spurious/meaningless
        # delta). Exclude EDU SKUs from the E3-suite match rather than building an A3->A5 path.
        #
        # BF-090: the Unattended-License E3 spelling is excluded on the same line, matching the
        # permanent exclusion 255/256/270/271 already carry. Unattended Apps automation is
        # invisible to the usage reports these scenarios reason from, so inviting a
        # consolidation for a licence whose usage cannot be observed is a premise the rest of
        # the repo has already settled against. A map entry would have left the card firing.
        $e3Suites = @($tenant.SkuData.E3Suites | Where-Object { $_ -notlike 'M365EDU_*' -and $_ -notmatch 'Unattended_License' })
        $e5AddOns = $tenant.SkuData.E5AddOns
        # Register item 41 (owner decision 2026-12-30): the base is the first E3 that 070-DuplicateDetection has NOT put forward for removal. 070 runs first and
        # stamps the suite it calls a duplicate of another held suite (Office 365 E3 beside Microsoft 365 E3); a consolidation built on that suite booked a second
        # saving on a license already on its way out, and which E3 was read depended on the order of the license list. With every held E3 claimed there is no base
        # that stays, and the card is not put forward. The add-ons are filtered on the same claim below.
        $hasE3 = $ctx.SkuList | Where-Object {
            $_ -in $e3Suites -and
            -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $_ -HoldSafe)
        } | Select-Object -First 1
        if (-not $hasE3) { return $null }

        # BF-077 (same-seat class a): 080-FrontlinePipeline (Priority 80, runs first) prices a
        # DOWNGRADE of this very E3 seat -- F3/F1, or an E1/Business Basic FRONTLINE_RESCUE --
        # while this scenario prices an UPGRADE of the same seat to E5. Opposite directions on
        # one licence, both Tier 2, so OutputWriter SUMS them and the report shows a seat being
        # simultaneously right-sized down and consolidated up.
        #
        # SAVINGS-AWARE (cross-cutting rule 1): 080 stamps FlaggedSkus on FRONTLINE_BLOCKED
        # too, and those cards are always Savings=0 hedges rather than claims on the seat --
        # the `Savings -gt 0` filter drops them for free, which is why FRONTLINE_BLOCKED needs
        # no separate mention here.
        #
        # SKU-PRECISE against the base this scenario actually picked, mirroring
        # 090-TeamsUnbundling.ps1:156-163: both scenarios scan SkuList independently and emit
        # at most one rec, so on a two-suite co-hold they can land on DIFFERENT seats, and a
        # positive 080 claim about the other suite must not delete this finding.
        $frontlineClaimedSkus085 = @()
        foreach ($frontKey085 in @('FRONTLINE', 'FRONTLINE_RESCUE')) {
            if ($priorResults.ContainsKey($frontKey085)) {
                $frontlineClaimedSkus085 += @($priorResults[$frontKey085] | Where-Object { $_.Savings -gt 0 } |
                    ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
            }
        }
        if ($frontlineClaimedSkus085 -contains $hasE3) { return $null }
        $matchedAddons = @($ctx.SkuList | Where-Object { $_ -in $e5AddOns })
        # Cubic (PR #83 round 4, P1): single-claimant rule. An add-on whose euros an earlier
        # scenario already claimed via Metadata.FlaggedSkus (070's duplicate-coverage pass --
        # e.g. a co-held EMSPREMIUM covering a standalone Entra P2 -- or 026's non-human
        # add-on reclaim, both Priority < 85) must not be counted into $currentCombined and
        # the consolidation delta below, or the same euros get booked twice. Excluding it
        # here recomputes every downstream figure; if nothing unclaimed remains, the
        # scenario stands down entirely (the Count gate below).
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        $paidAddons = @($matchedAddons | Where-Object {
            (Get-SkuMonthlyPrice $_) -gt 0 -and
            -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW', 'NON_HUMAN_ADDON') -Sku $_ -HoldSafe)
        })
        if ($paidAddons.Count -lt 1) { return $null }

        # RC4: the E5 comparison target must match the held base's FAMILY *and* Teams/no-Teams
        # VARIANT, not a hardcoded commercial M365 E5. An Office 365 E3 (ENTERPRISEPACK) holder
        # consolidates to Office 365 E5 (ENTERPRISEPREMIUM); the no-Teams M365 variant to its
        # no-Teams M365 E5 counterpart; the EEA no-Teams Office 365 E3 variants to the no-Teams
        # Office 365 E5 -- we must NOT point a customer who deliberately unbundled Teams at a
        # with-Teams suite (ENTERPRISEPREMIUM), which would silently reverse the unbundling
        # (self-review 2026-07-10).
        #
        # CAND-2 comment correction: this block used to state that the no-Teams Office 365 E5
        # target is unpriced, so its holders always land in the price guard. Stale --
        # Office_365_w/o_Teams_Bundle_E5 is priced (35.71), so the two E3 spellings pointing at
        # it DO reach the money branch. The behaviour was already right; only the comment misled.
        #
        # BF-090: the HUB M3 spelling gets its own entry, mapped to the channel-preserving HUB
        # M5 twin. Without it the unmapped fallback below named the with-Teams SPE_E5
        # ("Microsoft 365 E5") to a holder who deliberately unbundled Teams and buys on the
        # 500-seat HUB channel. Note the SPELLING TRAP: the M3 family uses SPACES
        # ("O365_w/o Teams Bundle_M3_..."), the M5 family uses UNDERSCORES
        # ("O365_w/o_Teams_Bundle_M5_..."), so copying one pattern onto the other ships a
        # silently dead map key -- both literals are pinned against SkuData in the tests.
        # Both HUB spellings are unpriced, so the price guard below still owns the outcome and
        # this entry only corrects the product NAME the Review card prints.
        $e5TargetMap = @{
            'SPE_E3'                      = 'SPE_E5'
            'MICROSOFT365_E3'             = 'SPE_E5'
            'Microsoft_365_E3_(no_Teams)' = 'Microsoft_365_E5_(no_Teams)'
            'O365_w/o Teams Bundle_M3'    = 'Microsoft_365_E5_(no_Teams)'
            'O365_w/o Teams Bundle_M3_(500_seats_min)_HUB' = 'O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB'
            'ENTERPRISEPACK'              = 'ENTERPRISEPREMIUM'
            'O365_w/o_Teams_Bundle_E3'    = 'Office_365_w/o_Teams_Bundle_E5'
            'Office_365_E3_(no_Teams)'    = 'Office_365_w/o_Teams_Bundle_E5'
        }
        # With the EDU and Unattended exclusions above, every remaining E3Suites spelling now has
        # a map entry, so this fallback is unreachable on current catalogue data -- a drift-guard
        # test enumerates E3Suites and fails if a new spelling ever lands on it, because the
        # fallback names a WITH-Teams suite and a no-Teams spelling must never reach it.
        $e5Target = if ($e5TargetMap.ContainsKey($hasE3)) { $e5TargetMap[$hasE3] } else { 'SPE_E5' }

        # Cubic (PR #83 round 2, P1): the E5 family has many spellings (calling-minutes,
        # no-Teams, EEA, HUB, EDU A5 -- 15 for the M365 family alone); a hardcoded list
        # drifts. PlanCapabilityAliases is the repo's existing "spelling X is-a SPE_E5"
        # source of truth -- resolve both the target and each held SKU to their anchor
        # and defer whenever any held SKU lands on the target's anchor.
        $pcAliases085 = if ($tenant.SkuData -and $tenant.SkuData.PlanCapabilityAliases) { $tenant.SkuData.PlanCapabilityAliases } else { @{} }
        $targetAnchor = if ($pcAliases085.ContainsKey($e5Target)) { $pcAliases085[$e5Target] } else { $e5Target }
        $targetAlreadyHeld = @($ctx.SkuList | Where-Object {
            $held = $_
            $heldAnchor = if ($pcAliases085.ContainsKey($held)) { $pcAliases085[$held] } else { $held }
            $heldAnchor -eq $targetAnchor
        } | Where-Object { $_ -ne $hasE3 }).Count -gt 0
        if ($targetAlreadyHeld) { return $null }

        $e5Name = Resolve-SkuFriendlyName $e5Target
        $baseCost = Get-SkuMonthlyPrice $hasE3
        $e5Cost = Get-SkuMonthlyPrice $e5Target

        # Family-aware absorbed set (hoisted above the price-guard in Batch 2 so every
        # branch -- including the price-guard's E5_CONSOLIDATION note -- can disclose what
        # the target does NOT absorb): M365 E5 bundles the whole e5AddOns list, so every
        # paid add-on is absorbed (byte-identical to the prior behaviour). Office 365 E5
        # bundles only a subset, so count only the add-ons the target actually carries
        # (SuiteIncludes) -- else there is no honest same-family consolidation and we do
        # not fire (that gate stays BELOW the price-guard, in its original position).
        $isM365Family = $e5Target -in @('SPE_E5', 'MICROSOFT365_E5', 'Microsoft_365_E5_(no_Teams)')
        # Resolve each held add-on through SkuCoverageAliases before the membership check
        # (same idiom as 195/070) so an add-on held under an alias part number still
        # matches the target's canonical SuiteIncludes entry (CodeRabbit, self-review).
        $suiteIncludes085 = if ($tenant.SkuData.SuiteIncludes) { $tenant.SkuData.SuiteIncludes } else { @{} }
        $targetIncludes = if ($suiteIncludes085.ContainsKey($e5Target)) { @($suiteIncludes085[$e5Target]) } else { @() }
        $aliases085 = if ($tenant.SkuData -and $tenant.SkuData.SkuCoverageAliases) { $tenant.SkuData.SkuCoverageAliases } else { @{} }
        if ($isM365Family) {
            $absorbedAddons = $paidAddons
        } else {
            $absorbedAddons = @($paidAddons | Where-Object {
                $sku = $_
                $canonical = if ($aliases085.ContainsKey($sku)) { $aliases085[$sku] } else { $null }
                ($targetIncludes -contains $sku) -or ($canonical -and $targetIncludes -contains $canonical)
            })
        }

        # Batch 2 (co-held disclosure): classify every OTHER held paid SKU against the E5
        # target so the card names what survives the consolidation as separate cost ("a
        # single licence" was silent about it), and what the target would additionally
        # supersede: a held suite whose components the target fully bundles (e.g. EMS
        # under M365 E5), or -- cubic PR #83 round 3 -- a paid standalone the target covers
        # directly or via alias (e.g. MDO_P2_FLW -> THREAT_INTELLIGENCE); silently dropping
        # the latter from both notes let the card claim a "single" licence without naming
        # that SKU's fate. Free/zero-priced SKUs are excluded.
        $uncoveredSurvivors = [System.Collections.Generic.List[string]]::new()
        $supersededCoHeld = [System.Collections.Generic.List[string]]::new()
        foreach ($heldSku in $ctx.SkuList) {
            if ($heldSku -eq $hasE3) { continue }
            if ($absorbedAddons -contains $heldSku) { continue }
            if ((Get-SkuMonthlyPrice $heldSku) -le 0) { continue }
            $canonicalHeld = if ($aliases085.ContainsKey($heldSku)) { $aliases085[$heldSku] } else { $null }
            if (($targetIncludes -contains $heldSku) -or ($canonicalHeld -and $targetIncludes -contains $canonicalHeld)) {
                # Covered standalone: same fate as a superseded suite, same 070 deference.
                # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
                if (-not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW', 'NON_HUMAN_ADDON') -Sku $heldSku -HoldSafe)) {
                    [void]$supersededCoHeld.Add((Resolve-SkuFriendlyName $heldSku))
                }
                continue
            }
            # Suite-covers-suite (070-DuplicateDetection's Pass-2 idiom): a held suite whose
            # every (alias-resolved) component the target bundles is superseded, not
            # surviving. Skip the extra-consolidation sentence when 070 already claimed the
            # suite (DUPLICATE/DUPLICATE_REVIEW FlaggedSkus) -- its euros are already spoken
            # for on that card, and repeating the claim here would double-message.
            if ($suiteIncludes085.ContainsKey($heldSku)) {
                $childComponents = @($suiteIncludes085[$heldSku])
                $allCovered = $childComponents.Count -gt 0
                foreach ($comp in $childComponents) {
                    $compCanonical = if ($aliases085.ContainsKey($comp)) { $aliases085[$comp] } else { $null }
                    if (-not (($targetIncludes -contains $comp) -or ($compCanonical -and $targetIncludes -contains $compCanonical))) { $allCovered = $false; break }
                }
                if ($allCovered) {
                    # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
                    if (-not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW', 'NON_HUMAN_ADDON') -Sku $heldSku -HoldSafe)) {
                        [void]$supersededCoHeld.Add((Resolve-SkuFriendlyName $heldSku))
                    }
                    continue
                }
            }
            [void]$uncoveredSurvivors.Add((Resolve-SkuFriendlyName $heldSku))
        }
        $uncoveredNote = if ($uncoveredSurvivors.Count -gt 0) {
            " Not absorbed by $e5Name and remaining as separate cost: $($uncoveredSurvivors -join '; ')."
        } else { "" }
        $supersededNote = if ($supersededCoHeld.Count -gt 0) {
            $supIsVerb = if ($supersededCoHeld.Count -gt 1) { 'are' } else { 'is' }
            $supRef = if ($supersededCoHeld.Count -gt 1) { 'them' } else { 'it' }
            " Additionally, the co-held $($supersededCoHeld -join ' and ') $supIsVerb fully contained in $e5Name -- consolidating would supersede $supRef as well (noted for completeness; no savings figure is claimed for $supRef here)."
        } else { "" }
        $consolidationPhrase = if ($uncoveredSurvivors.Count -gt 0) {
            "consolidating the base and the absorbed add-ons into one $e5Name license"
        } else {
            "consolidating to a single $e5Name license"
        }

        # Price-guard (repo convention 106/232/026): when the held base or its family E5 target is
        # not in the price catalogue, the delta cannot be quantified -- surface a Review note with
        # no invented figure rather than a garbage delta off a 0 price.
        # Cubic (PR #83 round 2, Finding 4): the opening sentence previously attributed
        # ALL $paidAddons to the target ("that a same-family $e5Name would typically
        # consolidate") while $uncoveredNote (built from the SAME $absorbedAddons split
        # used below the guard) could simultaneously name some of those very add-ons as
        # remaining separate -- a direct contradiction inside one card. The opening now
        # names only what $absorbedAddons actually says the target absorbs; the
        # non-absorbing O365-family case (nothing absorbed) gets a neutral opening that
        # makes no absorption claim at all.
        if ($baseCost -le 0 -or $e5Cost -le 0) {
            # SIG-74 (signal sweep 2026-08-28): this branch HOLDS both operands, so "the
            # current suite OR its target" was a disjunction the card could resolve. Three
            # determined forms, no unmeasured state -- the house convention 100:202 and
            # 095's "No price is on file for that plan" already follow. The both-arm keeps
            # good grammar via a second "is not in the price catalogue" clause rather than
            # a "neither/nor" that would drop the pinned phrase.
            $unpricedSide085 = if ($baseCost -le 0 -and $e5Cost -le 0) {
                "The current suite ($(Resolve-SkuFriendlyName $hasE3)) is not in the price catalogue and neither is its $e5Name target"
            } elseif ($baseCost -le 0) {
                "The current suite ($(Resolve-SkuFriendlyName $hasE3)) is not in the price catalogue"
            } else {
                "The $e5Name target is not in the price catalogue"
            }
            $rec = [Recommendation]::new()
            $rec.Tag = 'E5_CONSOLIDATION'
            if ($absorbedAddons.Count -gt 0) {
                $absorbedOnlyFriendly = ($absorbedAddons | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
                $rec.Text = "Holds $(Resolve-SkuFriendlyName $hasE3) plus paid add-on(s) that a same-family $e5Name would absorb ($absorbedOnlyFriendly). $unpricedSide085, so the delta could not be quantified -- review whether consolidating to $e5Name is worthwhile once current pricing is confirmed.$uncoveredNote$supersededNote"
            } else {
                $allAddonFriendly = ($paidAddons | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
                $rec.Text = "Holds $(Resolve-SkuFriendlyName $hasE3) plus $(Get-LoaCountPhrase -Count $paidAddons.Count -Singular 'paid add-on') ($allAddonFriendly). $unpricedSide085, so whether a same-family consolidation is worthwhile could not be assessed -- review once current pricing is confirmed.$uncoveredNote$supersededNote"
            }
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            return $rec
        }

        # O365-family no-absorption gate (kept BELOW the price-guard, its original position):
        # for an Office 365 E5 target that carries none of the held add-ons there is no honest
        # same-family consolidation, so we do not fire. Moving this above the price-guard would
        # silently drop the price-guard rec for an O365-family holder with an unpriced base and
        # zero absorbed add-ons, so it must stay here (self-review 2026-07).
        if (-not $isM365Family -and $absorbedAddons.Count -lt 1) { return $null }

        # Display and cost use $absorbedAddons only -- zero-priced/promotional or non-absorbed E5
        # add-ons must not inflate the displayed count, the list, or the delta.
        $addonFriendly = ($absorbedAddons | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
        [decimal]$addonCostSum = 0
        foreach ($a in $absorbedAddons) { $addonCostSum += Get-SkuMonthlyPrice $a }
        $currentCombined = $baseCost + $addonCostSum
        $delta = [math]::Round($currentCombined - $e5Cost, 2)
        $rec = [Recommendation]::new()
        if ($delta -gt 0) {
            $rec.Tag = 'SUITE_INVERSION'
            $annualSave = [math]::Round($delta * 12, 2)
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $hasE3) plus $(Get-LoaCountPhrase -Count $absorbedAddons.Count -Singular 'add-on') ($addonFriendly) that $e5Name already bundles, totalling $([char]0x20AC)$($currentCombined.ToString('N2', [cultureinfo]::InvariantCulture))/mo. $e5Name is $([char]0x20AC)$($e5Cost.ToString('N2', [cultureinfo]::InvariantCulture))/mo -- consider $consolidationPhrase.$uncoveredNote$supersededNote"
            $rec.Savings = $annualSave
            # Single-claimant metadata (2026-07-20 deep review Slice 1 CRITICAL fix): name
            # the absorbed add-ons this savings-bearing rec claimed so a later scenario
            # (095-Shelfware) can defer SKU-precisely instead of double-booking the same
            # add-on's euros as INACTIVE_ADDON shelfware. Deliberately set ONLY on this
            # savings-bearing branch -- the E5_CONSOLIDATION branches below never book real
            # savings for these add-ons and must not claim them away from a real reclaim.
            #
            # THE BASE IS NAMED TOO (cubic PR #165). $delta above is (base + absorbed add-ons)
            # - E5, so the base licence's euros are inside this figure exactly as the add-ons'
            # are, and acting on this card replaces the base outright -- the same relationship
            # 185-BundleConsolidation already stamps for all three of its stack members. Until
            # now the stamp named only the add-ons, so 090-TeamsUnbundling had nothing
            # base-shaped to match and had to defer on the bare tag, deleting its own
            # no-Teams saving on a seat whose OTHER suite this card claimed.
            #
            # Blast radius, measured rather than assumed: the only Test-SkuClaimedByPrior
            # caller that lists SUITE_INVERSION is 095-Shelfware (095:63), and it asks only
            # about $expensiveStandalone add-on partnumbers -- no suite base can ever be the
            # -Sku argument there, so the widening is inert for it. The set-valued
            # Get-PriorClaimedSkus (125-GuestReview's netting) does see the extra entry and
            # will subtract the base's list price from a guest's residual baseline; that is
            # the same treatment 185's stack members already get there, and 125:115-120
            # documents the resulting under-commit as the intended direction.
            $rec.Metadata = @{ FlaggedSkus = [string[]](@($absorbedAddons) + @($hasE3)) }
        } else {
            $rec.Tag = 'E5_CONSOLIDATION'
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $hasE3) plus $(Get-LoaCountPhrase -Count $absorbedAddons.Count -Singular 'add-on') ($addonFriendly) that $e5Name already bundles -- totalling $([char]0x20AC)$($currentCombined.ToString('N2', [cultureinfo]::InvariantCulture))/mo. $e5Name is $([char]0x20AC)$($e5Cost.ToString('N2', [cultureinfo]::InvariantCulture))/mo -- not cheaper, but review whether $consolidationPhrase would simplify management.$uncoveredNote$supersededNote"
            $rec.Savings = 0
        }
        $rec.Confidence = 'High'; $rec.Tier = 2
        return $rec
    }
}
