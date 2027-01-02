# 210-ArchiveWaste.ps1 - Over-licensed archive and redundant archive add-ons
# Source: M365-LOA.ps1 lines 5180-5201
@{
    Tag = 'ARCHIVE_WASTE'; Category = 'Archive Waste'; Tier = 2; Confidence = 'High'; Priority = 210
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer to 010 when it claimed this account for license removal. NOT suppressed for
        # SHARED_MAILBOX_HOLD: a hold-bound shared mailbox keeps Plan 2, so a redundant EOA
        # archive add-on is still reclaimable (this scenario's shared-mailbox path below).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Defer to 050-NoActivity ONLY when it recommends FULL license removal. An
        # over-licensed / unprovisioned archive add-on is independent of a base-suite
        # right-size (e.g. E5->E3) and stays reclaimable after it, so a RIGHT-SIZE
        # NO_ACTIVITY (which carries Metadata['NoActRightsizeSave']) must NOT suppress this.
        # (adversarial-review B1.) Also covers Task D2 (2026-07-20 deep review Slice 2): a
        # full-cost Tier-1 removal (030/040) already claims the user's entire AnnualCost, so
        # a partial archive-removal rec on the same row would be contradictory.
        #
        # BF-030 batch: this pair of checks WAS an inline copy of the NoActRightsizeSave
        # discriminator plus a Test-FullCostRemovalClaimed call. Consolidated onto the shared
        # Test-AnyFullRemovalClaimed, which is exactly that combination -- leaving a private
        # copy is the drift that hid BF-008 (see PR #145's 205/275/279 consolidation).
        # One deliberate behaviour delta: the helper is SAVINGS-AWARE on NO_ACTIVITY /
        # BACKGROUND_SYNC where this copy was presence-based. 050's flat-removal and
        # BACKGROUND_SYNC branches both book the full AnnualCost, so they diverge only on an
        # account whose entire license stack prices to zero -- and there the archive add-on is
        # unpriced too, so the card this now lets through books EUR 0 either way. No money
        # moves in the one case the two forms disagree.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-AnyFullRemovalClaimed $priorResults -HoldSafe) { return $null }

        # GUEST_REVIEW (2026-09-03 same-seat sweep, 2 measured seats): 125-GuestReview books
        # the guest's residual whole stack, which contains the standalone Archiving add-on
        # this card reclaims -- so both being Tier 2, OutputWriter sums them. Deliberately
        # NOT folded into Test-AnyFullRemovalClaimed above: that helper is also consumed by
        # 110 and 170, and its documented contract is dormancy plus 050's flat removal, not
        # every whole-account claim (the same three reasons the shared-mailbox foreach below
        # records for its own tags).
        #
        # SAVINGS-AWARE (class-(a) rule), like that foreach: 125's free-SKU and
        # unpriced-dependency arms book 0, and there this scenario's finding stands.
        if ($priorResults.ContainsKey('GUEST_REVIEW') -and
            (@($priorResults['GUEST_REVIEW'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135's Mail
        # Contact conversion frees this whole stack, the Archiving add-on included, and runs before this
        # card, so the add-on reclaim beside it books euros the conversion already counts. Savings-aware
        # (Helpers' Test-ForwardingReclaimBooked), and not folded into Test-AnyFullRemovalClaimed for the
        # reasons recorded above.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-ForwardingReclaimBooked $priorResults -HoldSafe) { return $null }

        # BF-080 (same-seat class a): 020-SharedMailbox and 025-NonHumanPremium both price
        # the WHOLE account -- 020's netted branch books (AnnualCost - MDO P1), 025's books
        # (MonthlyCost - EXO Plan 2) * 12 and names the other priced SKUs it assumes go with
        # it -- so a standalone Archiving add-on on that seat is already inside their figure.
        # Both are Tier 2, so OutputWriter SUMS this add-on's euros on top. Both legs are
        # reachable and neither is redundant: 020 never fires for a room or equipment
        # mailbox, and 025 never fires without a premium suite. SAVINGS-AWARE --
        # SHARED_MAILBOX_HOLD / SHARED_MAILBOX_RETAIN are separate, always-Savings=0 keys,
        # and on a retained licence a redundant archive add-on is still genuinely
        # reclaimable (the same reasoning the DISABLED-account note above records).
        #
        # Placed ahead of BOTH branches for the reason the $eoaSku 070 guard below already
        # records: a Business Premium holder fails hasExoPlan2 and lands on
        # OVER_LICENSED_ARCHIVE, which carries the identical exposure.
        #
        # Deliberately NOT folded into Test-AnyFullRemovalClaimed (three reasons): that
        # helper is consumed by 110/170 as well, where a retained shared mailbox is exactly
        # the population those cards are FOR; its documented contract is dormancy plus 050's
        # flat removal, not whole-account right-sizes; and it is presence-based on tags whose
        # savings semantics differ from these two. Also NOT a blanket IsSharedMailbox return:
        # a shared mailbox with no prior claim still has a real redundant-archive finding.
        foreach ($claimTag in @('SHARED_MAILBOX', 'NON_HUMAN_PREMIUM')) {
            if ($priorResults.ContainsKey($claimTag) -and
                (@($priorResults[$claimTag] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        }

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # Real Graph skuPartNumber IDs for the standalone Exchange Online Archiving add-on
        # (per Microsoft Learn licensing-service-plan-reference). EXCHANGEARCHIVE_ADDON is the
        # modern EXO Archiving add-on; EXCHANGEARCHIVE is the legacy/on-prem-transition variant.
        # NOTE: "EXCHANGE_ARCHIVE" (no ADDON suffix, single token) is a DIFFERENT thing -- it is
        # the real service-plan ID for the archiving capability bundled inside suites (see
        # M365SkuData.json SuiteIncludes expansions) and must not be confused with the
        # standalone add-on partnumbers matched here.
        # Capture the HELD partnumber rather than assuming EXCHANGEARCHIVE_ADDON: this
        # scenario matches either spelling, but previously priced and (once FlaggedSkus was
        # added below) would have claimed only the modern one. Both are priced 2.60 in
        # M365SkuPricing.csv today so no figure moves, but the single-claimant mechanism
        # needs the SKU actually on the account to be meaningful.
        $eoaSku = @($ctx.SkuList | Where-Object { $_ -in @("EXCHANGEARCHIVE_ADDON","EXCHANGEARCHIVE") }) | Select-Object -First 1
        if (-not $eoaSku) { return $null }

        # A positive whole-stack legacy-service assessment owns only the source SKUs it names.
        # The fact is applied by route below: Plan 2 retains a visible zero/review redundancy
        # card, while the Plan 1 empty/absence branch suppresses an already-removed add-on.
        $legacyWholeStackClaimed210 = $false
        if ($priorResults.ContainsKey('LEGACY_SERVICE')) {
            foreach ($legacyRec210 in @($priorResults['LEGACY_SERVICE'] | Where-Object { $_.Savings -gt 0 })) {
                if ($legacyRec210.Metadata -and
                    $legacyRec210.Metadata.ContainsKey('WholeStackRemovedSkus') -and
                    ([string[]]$legacyRec210.Metadata['WholeStackRemovedSkus']) -contains $eoaSku) {
                    $legacyWholeStackClaimed210 = $true
                    break
                }
            }
        }
        # BF-008 single-claimant rule: 070-DuplicateDetection (Priority 70, runs first)
        # already claims this add-on's euros when a held suite covers it -- EXCHANGEARCHIVE_ADDON
        # resolves through skuCoverageAliases to EXCHANGE_ARCHIVE, which 38 suites carry in
        # suiteIncludes (counted 2026-10-01), and the add-on is priced so it clears 070's own price guard. Both
        # scenarios are Tier 2, so OutputWriter SUMMED them.
        #
        # Only the _ADDON spelling is a live overlap today: the legacy EXCHANGEARCHIVE has no
        # skuCoverageAliases entry and appears as a component in zero suites, so 070 has no
        # path to flag it (verified against M365SkuData.json). Passing $eoaSku rather than a
        # literal keeps the guard correct if that ever changes, but do not read the legacy
        # half as evidence of a second real overlap.
        #
        # Deliberately placed ahead of BOTH branches, not just the Plan-2 one: a Business
        # Premium holder is covered by 070 (SPB carries EXCHANGE_ARCHIVE) yet fails the
        # hasExoPlan2 test below (SPB does NOT carry EXCHANGEENTERPRISE), so it lands on
        # OVER_LICENSED_ARCHIVE -- which had the identical double-claim. SPB, the three
        # Business Premium (no Teams) spellings and EXCHANGEENTERPRISE itself are the only five
        # of those 38 suites without the EXCHANGEENTERPRISE token, which is what makes that
        # second path reachable at all.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE','DUPLICATE_REVIEW') -Sku $eoaSku -HoldSafe) { return $null }
        # Register item 74: the suite whose Exchange plan makes this license redundant moves to a smaller plan (080) and the license stays with it.
        if (Test-SkuKeptWithMovedPlan -PriorResults $priorResults -Sku $eoaSku) { return $null }

        # Register item 60 (2027-01-01): 160-RoomEquipment (Priority 160, runs first) books the licenses a room or equipment account
        # does not need and stamps each one. Where it keeps Exchange Online Plan 2 (past 50 GB, size unknown, or an auto-expanding
        # archive) it still books the archive license beside it, and the branch below booked the same license again (measured: row
        # 62.40 in place of 31.20). Ahead of both branches, like the guard above. SAVINGS-AWARE and per license: a room card at 0, or
        # one that leaves the archive license out, leaves this finding live.
        if ($priorResults.ContainsKey('ROOM_EQUIPMENT')) {
            $roomClaimedSkus210 = @($priorResults['ROOM_EQUIPMENT'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
            if ($roomClaimedSkus210 -contains $eoaSku) { return $null }
        }

        # BF-114 (same-seat class a AND contradictory-advice class c): 120-ExoRightSizing
        # (Priority 120, runs first) proposes moving this seat from Exchange Online Plan 2 down
        # to Plan 1. The REDUNDANT_ARCHIVE branch below argues the standalone Archiving add-on
        # is removable BECAUSE Plan 2 carries a native auto-expanding archive -- a premise 120's
        # own advice removes. Both recs are Tier 2, so OutputWriter SUMS them (EUR 40.80 + EUR
        # 31.20 on a seat where at most one of the two is realizable while archiving survives),
        # and the pair reads as one card contradicting the other.
        #
        # ZERO-AND-DEMOTE rather than suppression (the 145 <-> 195 precedent, PR #128): 120 runs
        # first and books the larger figure, but the archive question is still genuinely live --
        # a reader who declines the Plan-1 move should still see the add-on finding.
        #
        # SAVINGS-AWARE, and here that term CAN fire in both directions: 120's EXO-unverified
        # leg and its data-absent fallback both book 0 without claiming the seat, and this card
        # must survive either of them intact.
        #
        # TAG-KEYED BY NECESSITY, not by preference: 120 stamps Metadata.FlaggedSkus naming the
        # PLAN 2 licence its figure is computed from, while this card's subject is the ARCHIVING
        # ADD-ON -- two different licences, so Test-SkuClaimedByPrior cannot express the overlap.
        #
        # Confined to the REDUNDANT_ARCHIVE branch, deliberately: 120 requires the seat to hold
        # NO suite bearing Exchange (its $noSuiteWithExo guard), i.e. a STANDALONE Plan 2, which
        # is exactly the population $hasExoPlan2 selects below. The OVER_LICENSED_ARCHIVE branch
        # is the not-Plan-2 population, and its premise ("no archive is provisioned") is not
        # falsified by a Plan 2 -> Plan 1 move either.
        # (The read itself sits inside the `if ($hasExoPlan2)` block below, next to its only
        # consumer -- Optibot, PR #168.)

        # Redundant archive when Plan 2 entitlement is present. Check EffectiveSkuSet
        # (service-plan expansion) as well as SkuList: an E3/E5 mailbox carries
        # ENTERPRISEPACK/SPE_E3/... in SkuList, not the standalone EXCHANGEENTERPRISE
        # partnumber, but its EffectiveSkuSet contains the Plan 2 entitlement.
        $hasExoPlan2 = ($ctx.EffectiveSkuSet -and $ctx.EffectiveSkuSet.Contains("EXCHANGEENTERPRISE")) -or
            @($ctx.SkuList | Where-Object { $_ -eq "EXCHANGEENTERPRISE" }).Count -gt 0
        if ($hasExoPlan2) {
            $exoRightsizeClaimed210 = $priorResults.ContainsKey('EXO_RIGHTSIZE') -and
                (@($priorResults['EXO_RIGHTSIZE'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)
            # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
            $priorClaimed210 = Get-PriorClaimedSkus -PriorResults $priorResults -HoldSafe
            $retained210 = @($ctx.SkuList | Where-Object { $_ -ine $eoaSku -and $_ -notin $priorClaimed210 })
            $retainedEntitlement210 = Get-RetainedArchiveEntitlement -Ctx $ctx -Tenant $tenant -RetainedSkus $retained210
            # Component facts remain valid when an unrelated retained SKU leaves the aggregate
            # entitlement state Unknown. The archive component itself is the proof needed here.
            $retainedExpanded210 = $retainedEntitlement210.HasExpandedArchive
            $eoaPriceKnown210 = $tenant -and $tenant.SkuData -and $tenant.SkuData.MonthlyPrices -and
                $tenant.SkuData.MonthlyPrices.ContainsKey($eoaSku)
            $eoaCost = if ($eoaPriceKnown210) { Get-SkuMonthlyPrice $eoaSku } else { [decimal]0 }
            $eoaAnnual = [math]::Round($eoaCost * 12, 2)
            $eoaPriceUnusable210 = (-not $eoaPriceKnown210 -or $eoaCost -le 0)
            $eoaDisplay210 = if ($eoaPriceKnown210) {
                "($([char]0x20AC)$($eoaCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo)"
            } else {
                '(price not in the current price list)'
            }
            $rec = [Recommendation]::new()
            $rec.Tag = 'REDUNDANT_ARCHIVE'
            $rec.Metadata = @{}

            # Booking voice only when booked; on the 120 fork the figure stays visible as
            # conditional prose so the card never advertises an amount its Savings column
            # does not carry (cubic + Optibot, PR #168). Both forms end unpunctuated on
            # purpose -- see the leading-period note below.
            $eoaFigure210 = if ($eoaPriceUnusable210) {
                if (-not $eoaPriceKnown210) {
                    'The held Archiving add-on price is not in the current price list, so no savings figure can be calculated'
                } else {
                    'The held Archiving add-on has a known zero price, so no financial saving is claimed'
                }
            } elseif ($exoRightsizeClaimed210 -or $legacyWholeStackClaimed210 -or -not $retainedExpanded210) {
                "Removing the add-on would otherwise save about $([char]0x20AC)$($eoaAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr"
            } else {
                "Potential annual savings: $([char]0x20AC)$($eoaAnnual.ToString('N2', [cultureinfo]::InvariantCulture))"
            }
            if ($ctx.IsSharedMailbox) {
                $rec.Text = "Shared mailbox has Exchange Plan 2 AND standalone Archiving $eoaDisplay210. Plan 2 natively includes auto-expanding archives -- the add-on may be removable. $eoaFigure210"
            } else {
                $rec.Text = "User mailbox has Exchange Plan 2 AND standalone Archiving $eoaDisplay210. Plan 2 natively includes a 1.5 TB auto-expanding archive -- the add-on may be removable. $eoaFigure210"
            }
            if ($exoRightsizeClaimed210) {
                # Leading period, not a leading space: both REDUNDANT_ARCHIVE texts above end
                # unpunctuated. Without it the two dashboards' sentence splitter --
                # (?<=[.!?])\s+(?=[A-Z0-9]) -- glues this disclosure onto the figure as one
                # run-on bullet (the PR #107 class).
                $rec.Text += ". A separate assessment of this mailbox proposes moving it from Exchange Online Plan 2 down to Plan 1, and Plan 1 carries no native auto-expanding archive -- the very entitlement that makes this add-on look redundant. The amount above is shown for comparison only and is not booked here while that downgrade is on the table. Consider reviewing the two cards together and deciding which license is to carry the archive."
            } elseif ($legacyWholeStackClaimed210) {
                $rec.Text += ". A positive whole-stack legacy-service assessment already removes this add-on while moving the mailbox to its selected Exchange target. The amount above is shown for comparison only and is not booked twice."
            } elseif (-not $retainedExpanded210) {
                $rec.Text += ". The retained enabled archive entitlement could not be verified after excluding this add-on, so the amount above is shown for comparison only and is not booked. Confirm the surviving archive provider before treating this as reclaimable."
            }
            # Confidence follows Savings for the reason 195 records at its own BIZ_DOWNGRADE
            # fork: this repo normally treats Confidence as EVIDENCE STRENGTH, and a note that
            # merely adds context must not demote -- but here the finding's own APPLICABILITY
            # becomes conditional on which of two routes the customer takes, and a High chip
            # beside a EUR 0 figure reads as the card disagreeing with itself.
            $archiveClaimedElsewhere210 = ($exoRightsizeClaimed210 -or $legacyWholeStackClaimed210)
            $rec.Savings = if ($archiveClaimedElsewhere210 -or -not $retainedExpanded210 -or $eoaPriceUnusable210) { 0 } else { $eoaAnnual }
            $rec.Confidence = if ($archiveClaimedElsewhere210 -or -not $retainedExpanded210 -or $eoaPriceUnusable210) { 'Review' } else { 'High' }
            if ($rec.Savings -gt 0) {
                $rec.Metadata['FlaggedSkus'] = [string[]]@($eoaSku)
            }
            $rec.Tier = 2
            $results.Add($rec)
            return $results.ToArray()
        }

        # Over-licensed archive (small mailbox, no archive provisioned)
        if ($ctx.HasExchangeEntitlement -and -not $ctx.EffectiveSkuSet.Contains("EXCHANGEENTERPRISE")) {
            # Hold ruling, fix round 1 (2026-10-10): the two top gates read a removal that waits on a litigation hold (Metadata.HoldBlocked)
            # as no claim, because the REDUNDANT_ARCHIVE route above is hold-safe -- it reclaims an add-on that a retained Plan 2 makes
            # redundant. THIS branch is not: on a Plan 1-tier mailbox the Archiving add-on is the entitlement that authorises a hold, so
            # the remedy of both its routes (archive absent, archive measured empty) drops it. The DEFAULT readings apply here: a booked
            # removal or a booked Mail Contact conversion, stamped or not, stands the whole branch down, exactly as before the ruling.
            # (The archive-absent route below reads no prior claim of its own, so without this line the card came back at Savings 0
            # beside a hold-stamped removal.)
            if ((Test-AnyFullRemovalClaimed $priorResults) -or (Test-ForwardingReclaimBooked $priorResults)) { return $null }
            # A positive whole-stack legacy-service card has already removed this held add-on.
            # Unlike the Plan 2 redundancy path, this Plan 1 route has no independent archive
            # question left to present once its exact candidate is owned elsewhere.
            if ($legacyWholeStackClaimed210) { return $null }
            # BF-088: this gate read only the GRAPH half of the archive pair. Field semantics
            # (Classes.psm1:144-147, UserContext.psm1:227-228 and :373): MailboxHasArchive is
            # the MailboxUsage report string, HasArchiveMailbox is derived from it, and
            # ArchiveStatus is the INDEPENDENT EXO-sourced field -- so the old
            # `MailboxHasArchive -notin @('True','Yes')` was exactly `-not HasArchiveMailbox`
            # and never consulted EXO at all. A mailbox with an EXO-confirmed provisioned
            # archive therefore got a HIGH-confidence card saying 'no archive has been
            # provisioned ... removing the add-on is an option' -- and on a Plan-1-tier mailbox
            # the Exchange Online Archiving add-on is what provisions that archive, so this is
            # data-loss advice, not just a wrong euro.
            #
            # The two-field form is the house idiom at 030:176, 040:501, 190:134, 205:25 and
            # 275:154; this was the sole holdout. AutoExpandingArchive is deliberately not part
            # of the pair. The check belongs in THIS gate rather than in the three-state hold
            # block below, and must not be hoisted above the REDUNDANT_ARCHIVE branch: that
            # branch is about redundancy with Plan 2's native archive, not about provisioning,
            # so a provisioned archive is expected there and must still fire.
            #
            # Composition with the RC3 hold block below is clean: ArchiveStatus = 'Active'
            # implies EXO was connected, so its state 1 (unverified EXO) cannot be the reason
            # this branch was reached.
            $archiveReading210 = Get-ArchiveSizeReading -Ctx $ctx
            # A trusted reading is direct archive evidence, including measured zero, even if
            # historical Graph/EXO flags are stale or disagree.
            $archiveProvisioned210 = ($ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active' -or $archiveReading210.Measured)
            # A null reading proves nothing on its own. Build-UserContext omits ArchiveSize
            # only after both archive-state sweeps and Graph/EXO evidence have established
            # absence. Hand-built callers must supply that same explicit negative contract.
            $missingDataSourcesProperty210 = $ctx.PSObject.Properties['MissingDataSources']
            $missingSourcesKnown210 = ($null -ne $missingDataSourcesProperty210)
            $missingSources210 = if ($missingSourcesKnown210) { @($missingDataSourcesProperty210.Value) } else { @('__MissingDataSourcesProperty__') }
            $absenceProven210 = $archiveReading210.Absent -and -not $archiveReading210.Malformed -and
                $missingSourcesKnown210 -and -not (@($missingSources210) -contains 'ArchiveSize') -and
                "$($ctx.MailboxHasArchive)".Trim() -in @('False','No') -and
                "$($ctx.ArchiveStatus)".Trim() -ieq 'None' -and
                -not $ctx.HasArchiveMailbox -and -not $ctx.HasCrossPremisesArchive -and -not $ctx.AutoExpandingArchive
            $absenceEntitlement210 = $null
            if ($absenceProven210) {
                $retained210 = @($ctx.SkuList | Where-Object { $_ -ine $eoaSku })
                $absenceEntitlement210 = Get-RetainedArchiveEntitlement -Ctx $ctx -Tenant $tenant -RetainedSkus $retained210
            }
            $absenceArchiveEligible210 = $absenceProven210 -and $absenceEntitlement210.HasPlan1
            $emptyProvisioned210 = $eoaSku -ieq 'EXCHANGEARCHIVE_ADDON' -and
                $archiveProvisioned210 -and $archiveReading210.Measured -and
                $archiveReading210.Mb -eq 0 -and -not $ctx.AutoExpandingArchive
            $emptyEntitlement210 = $null
            if ($emptyProvisioned210) {
                # A measured zero proves the archive is provisioned, but does not prove
                # that every co-held archive provider survives an earlier positive claim.
                # Keep the confirmed-absence route separate: an actual absence does not
                # conflict with a Kiosk downgrade of the same Plan 1 provider.
                # Deliberately NOT -HoldSafe (hold ruling follow-on, 2026-10-10): this is the Plan 1 tier, where the Archiving add-on is the
                # entitlement that authorises a hold, so this card's remedy is not hold-safe. Belt-and-braces since fix round 1: the branch
                # entry above already stands down on a booked removal or conversion, stamped or not, so no stamped rec reaches this read. It
                # stays bare so that a hold-waiting removal's stack would still be a claim here if that entry were ever loosened; with the
                # switch the retained Plan 1 would count and the card (Savings 0, hold caution) would reappear beside the removal.
                $emptyPriorClaimed210 = Get-PriorClaimedSkus -PriorResults $priorResults
                $retained210 = @($ctx.SkuList | Where-Object { $_ -ine $eoaSku -and $_ -notin $emptyPriorClaimed210 })
                $emptyEntitlement210 = Get-RetainedArchiveEntitlement -Ctx $ctx -Tenant $tenant -RetainedSkus $retained210
            }
            # After excluding the candidate add-on, an independently enabled Plan 1 component
            # supplies the bounded native archive entitlement for a measured-empty archive.
            # Do not let an unrelated unknown retained SKU erase that direct component proof.
            $emptyArchiveEligible210 = $emptyProvisioned210 -and $emptyEntitlement210.HasPlan1
            if ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -lt 25600 -and
                ($absenceArchiveEligible210 -or $emptyArchiveEligible210)) {
                $eoaPriceKnown210 = $tenant -and $tenant.SkuData -and $tenant.SkuData.MonthlyPrices -and
                    $tenant.SkuData.MonthlyPrices.ContainsKey($eoaSku)
                $eoaCost = if ($eoaPriceKnown210) { [math]::Round((Get-SkuMonthlyPrice $eoaSku) * 12, 2) } else { [decimal]0 }
                # Ceiling text: this branch's EXCHANGESTANDARD-tier population covers both
                # standalone EXO Plan 1/O365 E1 (50 GB) and Business Basic/Standard/Premium
                # (100 GB since Microsoft's summer 2026 packaging update) -- Get-MailboxQuotaGB
                # resolves the held SKU's real quota rather than assuming 50 GB for everyone
                # in this branch. The <25600 MB trigger gate stays conservative for both families.
                $quotaGB = Get-MailboxQuotaGB -SkuData $tenant.SkuData -Skus $ctx.SkuList
                $rec = [Recommendation]::new()
                $rec.Tag = 'OVER_LICENSED_ARCHIVE'
                $archiveFact210 = if ($emptyArchiveEligible210) {
                    'archive is provisioned but measured at 0 MB; the retained Exchange Plan 1 entitlement supplies native archive rights'
                } else {
                    'no archive has been provisioned'
                }
                # Task B3 parity review (2026-07-20): confirmed NOT consolidated onto the
                # shared Get-HoldDisclosure helper, by design (per the PR #93 contract this
                # task was scoped against) -- this branch ZEROES Savings on BOTH the
                # unverified-EXO state AND the confirmed-hold state (see states 1 and 2
                # below), unlike the helper's "Savings stays, only Confidence demotes"
                # contract used everywhere else this pattern appears (030/040/050/205/155).
                # RC3 + DR-015 (decision D2, 2026-07-19): on a Plan 1-tier mailbox the
                # Archiving add-on is the entitlement that AUTHORIZES In-Place/Litigation
                # Hold (Learn: assigning EOA is required to place a Plan-1 mailbox on hold)
                # -- "assigned but no archive provisioned" is exactly the signature of an
                # add-on bought for hold rights, not storage. Unlike Tasks 3-6's kept-savings
                # policy elsewhere in this codebase (an unverified EXO connection there is a
                # safety-check gap on an otherwise Graph-measured premise, so Savings stays
                # and only Confidence demotes), HERE the finding's own premise depends on
                # hold status -- so an UNMEASURED hold zeros Savings too, not only a
                # CONFIRMED one. Three states, checked in this order:
                #   1. Test-ExoDataVerified false (Exchange Online was not connected this
                #      run) -- hold status is unmeasured, not just unconfirmed; wins over
                #      whatever ctx.IsLitigationHold happens to hold (UserContext defaults it
                #      to false/"not blocked" on a -SkipEXO run, not a confirmed clean read).
                #      The euro figure moves into prose as a conditional ("if no hold
                #      applies...") and Savings zeros, same outcome as state 2 but for an
                #      unmeasured reason instead of a confirmed one.
                #   2. ctx.IsLitigationHold true (confirmed positive) -- CAUTION wording,
                #      Savings zeros.
                #   3. Neither -- today's clean-case behavior, byte-identical.
                $exoVerified = Test-ExoDataVerified -Tenant $tenant -Ctx $ctx
                if (-not $exoVerified) {
                    $rec.Text = "Exchange Online Archiving add-on assigned but mailbox is only $($ctx.MailboxSizeMB) MB and $archiveFact210. Exchange Online mailbox data is not available for this account, so litigation or in-place hold status could not be verified -- if no hold applies, removing the add-on would free approximately $([char]0x20AC)$($eoaCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr. Confirm hold status before treating this as reclaimable."
                    $rec.Savings = [decimal]0; $rec.Confidence = 'Review'
                } elseif ($ctx.IsLitigationHold) {
                    $hold210 = Get-LoaHoldWording -Ctx $ctx
                    # The literal litigation sentence stays written out whole, so the static text-budget ratchet keeps counting it.
                    $rec.Text = if ($hold210.Literal) {
                        "Exchange Online Archiving add-on assigned but mailbox is only $($ctx.MailboxSizeMB) MB and $archiveFact210. This mailbox is on litigation/in-place hold -- on a Plan 1-tier mailbox the Archiving add-on is the entitlement required to maintain the hold, so removing it does not lift the hold and may leave the license change in an inconsistent or failed state. Retain the add-on while the hold is active; the hold itself must be explicitly reviewed and lifted first if removal is intended."
                    } elseif ($hold210.Confirmed) {
                        "Exchange Online Archiving add-on assigned but mailbox is only $($ctx.MailboxSizeMB) MB and $archiveFact210. This mailbox $($hold210.Predicate) -- on a Plan 1-tier mailbox the Archiving add-on is the entitlement required to maintain the hold, so removing it does not lift the hold and may leave the license change in an inconsistent or failed state. Retain the add-on while the hold is active; the hold itself must be explicitly reviewed and lifted first if removal is intended."
                    } else {
                        "Exchange Online Archiving add-on assigned but mailbox is only $($ctx.MailboxSizeMB) MB and $archiveFact210. This mailbox $($hold210.Predicate). On a Plan 1-tier mailbox the Archiving add-on is the entitlement a hold depends on, so retain it until the records owner confirms which holds apply."
                    }
                    $rec.Savings = [decimal]0; $rec.Confidence = 'Review'
                } elseif (-not $eoaPriceKnown210) {
                    $rec.Text = "Exchange Online Archiving add-on assigned but mailbox is only $($ctx.MailboxSizeMB) MB and $archiveFact210. The held Archiving add-on price is not in the current price list, so no savings figure can be calculated. Confirm the retained archive entitlement and hold status before treating this as reclaimable."
                    $rec.Savings = [decimal]0; $rec.Confidence = 'Review'
                } elseif ($eoaCost -le 0) {
                    $rec.Text = "Exchange Online Archiving add-on assigned but mailbox is only $($ctx.MailboxSizeMB) MB and $archiveFact210. The held add-on has a known zero price in the current price list, so this is an informational observation and no financial saving is claimed. Confirm the retained archive entitlement and hold status before changing the license."
                    $rec.Savings = [decimal]0; $rec.Confidence = 'Review'
                } else {
                    # SIG-85 (signal sweep 2026-08-28): this state is reached only when
                    # Test-ExoDataVerified answered $true for THIS mailbox (per-user depth:
                    # a measured size implies a swept cloud mailbox) AND IsLitigationHold is
                    # $false -- and the lookup behind that field covers BOTH halves of the
                    # old ask (SkuInventory.psm1:834: LitigationHoldEnabled OR non-empty
                    # InPlaceHolds). Asking the reader to "confirm the mailbox is not on
                    # litigation or in-place hold first" asked them to establish a fact the
                    # audit already measured negative; state the determination instead.
                    # States 1 and 2 (unverified / confirmed hold) are untouched -- state 1
                    # is where that ask belongs, and still carries it.
                    $rec.Text = "Exchange Online Archiving add-on assigned but mailbox is only $($ctx.MailboxSizeMB) MB and $archiveFact210. Removing the add-on until the mailbox approaches $quotaGB GB is an option -- this run's Exchange Online data shows no litigation or in-place hold on this mailbox (on a Plan 1-tier mailbox the add-on is what authorizes a hold). Annual savings: $([char]0x20AC)$($eoaCost.ToString('N2', [cultureinfo]::InvariantCulture))"
                    $rec.Savings = $eoaCost; $rec.Confidence = 'High'
                }
                $rec.Metadata = if ($rec.Savings -gt 0) { @{ FlaggedSkus = [string[]]@($eoaSku) } } else { @{} }
                $rec.Tier = 2
                $results.Add($rec)
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
