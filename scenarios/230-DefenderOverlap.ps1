# 230-DefenderOverlap.ps1 - Standalone Defender add-on redundant with E5 suite
# Matrix: M365 E5 includes both MDE P2 and MDO P2
#
# WHO IS LEFT FOR THIS SCENARIO (measured 2026-09-06, recorded so the next reviewer's
# "is 230 dead?" question is answerable without re-measuring). Every add-on in
# $addOnCapability below sits in the suiteIncludes of every suite that triggers it, so
# with NO service plan disabled 070-DuplicateDetection claims the add-on first on a
# MEMBER user and the per-SKU guard in the add-on loop stands this card down. 230's only
# live MEMBER population is therefore the disabled-service-plan one -- the SIG-03 review
# card, where 070 skips the SKU because its covering plan is off. Since PR #326 that holds
# only where 070 reads the flat set alone: with SkuInventory's per-licence map, 070 claims
# the add-on on its held path, at Review, when the suite's covering plan is switched off.
#
# On a RETAINED shared mailbox (020 keeps the licence, 025-NonHumanPremium books the
# whole-account downgrade to Exchange Online Plan 2) 025 owns the seat since 2026-09-06,
# and the SIG-03 "verify which copy is active" warning goes with it. OWNER-ACCEPTED:
# 025's advice replaces the whole stack with Plan 2, so which copy is live stops being
# an action question there.
@{
    Tag = 'DEFENDER_OVERLAP'; Category = 'Defender Overlap'; Tier = 2; Confidence = 'High'; Priority = 230
    DependsOn = @()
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
        # removal (zero workload activity) must not also get a partial add-on-removal rec.
        # Audit finding 31: a card 050 held over recent Copilot use is no reason to stand down; this saving reads licenses, not use.
        if (Test-LoaIdleCardPresent $priorResults) { return $null }
        # Task D2 (2026-07-20 deep review Slice 2): a full-cost Tier-1 removal (030/040)
        # already claims the user's entire AnnualCost, so a partial add-on-removal rec on
        # the same row would be contradictory. Since the 2026-09-03 same-seat sweep this
        # also covers SHARED_MBX_CANDIDATE, which 040/030 emit instead of the dormancy tags.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-FullCostRemovalClaimed $priorResults -HoldSafe) { return $null }

        # SHARED_MAILBOX (2026-09-03 same-seat sweep, 4 measured seats): 020-SharedMailbox
        # removes the licence on its safe-removal arm (Tier 1, whole stack) and on its
        # MDO-netted arm (Tier 2, AnnualCost minus MDO P1), so a redundant Defender add-on
        # on that seat is already inside the figure 020 books -- the same reasoning the
        # 050 and dormancy defers above carry, for a claim neither of them can see.
        #
        # SAVINGS-AWARE, the 070/BF-015 idiom. SHARED_MAILBOX_HOLD and
        # SHARED_MAILBOX_RETAIN are separate always-Savings-0 keys where the licence STAYS,
        # and a redundant add-on on a retained mailbox is still genuinely reclaimable --
        # which is exactly what the DISABLED note above already records for the hold case.
        if ($priorResults.ContainsKey('SHARED_MAILBOX') -and
            (@($priorResults['SHARED_MAILBOX'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up; round 2, Fable): 130
        # books this whole stack, the add-on included, against one Exchange plan, and nets the
        # duplicate card 070 books on the add-on first. 070 claims it whenever the suite provides it
        # live, and -- reading SkuInventory's per-licence map (PR #326) -- on its held path, at Review,
        # when the suite's own plan for it is switched off; the add-on loop below defers to that stamp.
        # Nothing claims the add-on before 130 only where 070 matches nothing: read through the flat
        # set alone, the suite's switched-off plan takes the token out of every row, and an E5 +
        # Defender for Office P1 seat with that plan off read 711.24 + 20.76, the 20.76 counted twice.
        # Savings-aware.
        if (Test-LegacyServiceReplacementBooked $priorResults) { return $null }
        if ($ctx.SkuList.Count -lt 2) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }

        # PER-SUITE Defender coverage map (pattern mirrors 140-SecurityGap.ps1's
        # $atomicCovers suite-vs-stack arithmetic). CRITICAL: Office 365 E5
        # (ENTERPRISEPREMIUM / ENTERPRISEPREMIUM_NOPSTNCONF) is NOT the same product as
        # Microsoft 365 E5 (SPE_E5) for security purposes -- O365 E5 only includes MDO
        # P1+P2. It does NOT include MDE P2 (Defender for Endpoint), Defender for
        # Identity, Defender for Cloud Apps, or Entra ID P2 (O365 E5 only carries Entra
        # ID FREE). Flattening these together previously told an O365 E5 + WIN_DEF_ATP
        # user their ONLY endpoint protection was "redundant" -- a High-confidence rec
        # that, if actioned, strips real endpoint security. Verified against Microsoft
        # Learn licensing-service-plan-reference (Entra ID service description) and the
        # Defender tenant-level licensing guidance (MDE P2 / Defender for Identity SKU
        # lists) -- O365 E5 is absent from both.
        #
        # Each suite maps to the set of standalone Defender add-on partnumbers it
        # genuinely renders redundant. A user's triggering suite(s) are intersected with
        # $ctx.SkuList; the add-on loop below only flags an add-on if at least one of the
        # user's ACTUAL triggering suites covers that specific add-on (not just any E5
        # variant they hold).
        # NOTE (CodeRabbit PR23): the M365-E5-suite subset of this list (everything up to
        # SPE_E5_CALLINGMINUTES below) is the same population as Helpers.psm1's canonical
        # M365E5FamilySkus (used by 100-CopilotAdoption / 232-EntraSuiteOverlap) plus
        # O365_w/o_Teams_Bundle_M5/DEVELOPERPACK_E5, which those two Intune/Security-Copilot
        # scenarios need but this Defender-capability list doesn't currently enumerate
        # separately (M365E5FamilySkus is a superset here). Keep the EEA/no-Teams/no-audio-
        # conf/calling-minutes variant set below in lockstep with M365E5FamilySkus if either
        # changes -- this list additionally unions in Defender-equivalent standalone/add-on
        # SKUs (IDENTITY_THREAT_PROTECTION etc.) that are not M365 E5 suites at all.
        $e5FullStackSuites = @(
            'SPE_E5','MICROSOFT365_E5',
            # EEA / no-Teams / no-audio-conf / calling-minutes variants of Microsoft 365
            # E5 carry identical security entitlements to SPE_E5 -- only the Teams/audio
            # component differs. String forms copied verbatim from M365SkuData.json
            # planCapabilityAliases (~1408-1412) so casing/format stays in lockstep with
            # the rest of the codebase's SKU matching.
            'Microsoft_365_E5_(no_Teams)',
            'Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes',
            'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing',
            'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing_(500_seats_min)_HUB',
            'Microsoft_365_E5_without_Audio_Conferencing',
            # DR-020d (PR-2 Task 18): the EEA-bundle M5 spellings (M365 E5 EEA no Teams,
            # plus its 500-seat HUB form) alias to SPE_E5 and carry the identical full
            # security stack -- they were the last two E5 aliases missing from this list.
            'O365_w/o_Teams_Bundle_M5',
            'O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB',
            'SPE_E5_NOPSTNCONF','SPE_E5_CALLINGMINUTES',
            'IDENTITY_THREAT_PROTECTION',                  # Microsoft 365 E5 Security (E3 add-on)
            'IDENTITY_THREAT_PROTECTION_FOR_EMS_E5',       # E5 Security for EMS E5
            'M365_DEFENDER_SUITE_BUSINESS',                # Defender Suite for Business Premium
            'SPE_F5_SEC',                                  # Microsoft 365 F5 Security Add-on
            'SPE_F5_SECCOMP'                               # Microsoft 365 F5 Security + Compliance Add-on
        )
        # Office 365 E5 (with or without PSTN conferencing, and its EEA/no-Teams variant)
        # covers ONLY MDO P1+P2. It does NOT cover MDE P2 / Identity / Cloud Apps / Entra P2.
        $o365E5MdoOnlySuites = @(
            'ENTERPRISEPREMIUM','ENTERPRISEPREMIUM_NOPSTNCONF',
            'Office_365_E5_EEA_(no_Teams)_without_Audio_Conferencing',
            'Office_365_w/o_Teams_Bundle_E5'
        )

        # Suites whose bundle carries Entra ID P2 as a component. Classification lives
        # in Helpers' Test-SkuBundlesEntraP2 (single source of truth shared with
        # 200-EntraP2Downgrade's deference guard): planCapabilities EntraIdTier == 'P2',
        # or for a spelling whose profile names no Entra tier its own bundle row, with
        # prerequisite products (Entra Suite / Governance) excluded -- see the
        # helper's doc comment for the plan-comparison-PDF verification detail.
        $triggeringEntraP2 = [System.Collections.Generic.List[string]]::new()
        foreach ($heldSku in $ctx.SkuList) {
            if (Test-SkuBundlesEntraP2 $heldSku) { [void]$triggeringEntraP2.Add($heldSku) }
        }

        # Add-on -> the specific capability it delivers (mirrors 140-SecurityGap's
        # $atomicCovers naming).
        $addOnCapability = @{
            'ATP_ENTERPRISE'      = 'MdoP1'
            'THREAT_INTELLIGENCE' = 'MdoP2'
            'WIN_DEF_ATP'         = 'MdeP2'
            'MDATP_XPLAT'         = 'MdeP2'
            'ATA'                 = 'Mdi'
            'ADALLOM_STANDALONE'  = 'Mdca'
            'AAD_PREMIUM_P2'      = 'EntraP2'
        }
        # Suite -> set of capabilities it genuinely covers.
        $fullStackCaps = @('MdoP1','MdoP2','MdeP2','Mdi','Mdca')
        $mdoOnlyCaps   = @('MdoP1','MdoP2')

        $triggeringFullStack = @($ctx.SkuList | Where-Object { $_ -in $e5FullStackSuites })
        $triggeringMdoOnly   = @($ctx.SkuList | Where-Object { $_ -in $o365E5MdoOnlySuites })
        if ($triggeringFullStack.Count -eq 0 -and $triggeringMdoOnly.Count -eq 0 -and $triggeringEntraP2.Count -eq 0) { return $null }

        # Union of capabilities actually covered by whatever the user holds, plus which
        # suite name(s) to cite per capability (prefers the full-stack suite name when
        # both are present, since it is the more complete covering entitlement).
        $coveredCaps = [System.Collections.Generic.HashSet[string]]::new()
        $capSourceSuites = @{}
        foreach ($cap in $fullStackCaps) {
            if ($triggeringFullStack.Count -gt 0) {
                [void]$coveredCaps.Add($cap)
                $capSourceSuites[$cap] = $triggeringFullStack
            }
        }
        foreach ($cap in $mdoOnlyCaps) {
            if ($triggeringMdoOnly.Count -gt 0 -and -not $coveredCaps.Contains($cap)) {
                [void]$coveredCaps.Add($cap)
                $capSourceSuites[$cap] = $triggeringMdoOnly
            }
        }
        # EntraP2 has its own trigger group (capability-derived above): the full-stack
        # list is Defender-scoped and would wrongly exclude EMS E5, which bundles Entra
        # P2 but none of the MDE/MDO capabilities.
        if ($triggeringEntraP2.Count -gt 0) {
            [void]$coveredCaps.Add('EntraP2')
            $capSourceSuites['EntraP2'] = @($triggeringEntraP2)
        }

        # Standalone Defender add-ons that at least one triggering suite covers. Friendly
        # name is resolved via Resolve-SkuFriendlyName (reads M365SkuData.json) -- single
        # source of truth, avoids drift from hardcoded labels (prior versions had
        # WIN_DEF_ATP / MDATP_XPLAT P1 / P2 swapped, surfacing wrong tier names in
        # user-facing rec text).
        # INTENTIONAL EXCLUSIONS (do NOT add these -- they are valid alongside E5):
        #   MDVM Premium add-on: E5 includes MDVM Core only; Premium tier (firmware/cert/browser assessments) requires standalone add-on + MDE P2 prerequisite
        #   Defender Experts for Hunting / XDR: managed service, not a software overlap; requires E5/MDE P2 as prerequisite
        #   Standalone MDO held unassigned at tenant level: legitimately purchased to license shared mailboxes (never appears in a user's SkuList)

        # SIG-03 (signal sweep 2026-08-28): the coverage claim below used to be decided from
        # raw SkuList membership alone, but a suite's covering service plan can be switched
        # off PER-USER -- tenant.UserDisabledPlansMap (UPN -> flat OrdinalIgnoreCase set of
        # disabled plan names plus their suiteIncludes aliases, SkuInventory.psm1:725-751).
        # An absent key is a MEASURED "nothing disabled" (the 070:45 / 225:68 idiom), so
        # there is no unmeasured state to hedge. The flat set carries no per-SKU attribution
        # (225's documented limitation: it cannot say WHICH assignment the disable sits on),
        # so a hit can mean either the suite's copy or the standalone's own copy is off --
        # either way the High-confidence "already includes this capability [and it is
        # active]" reading is unsafe. This is a Confidence/wording question, NOT a money
        # one: the savings stay booked at the SAME figure (enabling the suite's own plan
        # costs nothing, after which removing the standalone saves exactly this amount) per
        # the Batch-2 same-figure rule -- zeroing this arm is an owner decision, escalated.
        $doDisabledPlans = if ($tenant.ContainsKey('UserDisabledPlansMap') -and $tenant.UserDisabledPlansMap -and $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) { $tenant.UserDisabledPlansMap[$ctx.UPN] } else { $null }
        # Capability -> the disabled-set tokens that mean "this capability's plan is off".
        # The set stores the Graph plan NAME plus the suiteIncludes alias when the two
        # spellings differ (SkuInventory.psm1:741-746): MDE P2's plan name is WINDEFATP,
        # aliased to WIN_DEF_ATP -- both are listed so either spelling counts. The rest
        # use one spelling for both (verified against M365SkuData.json suiteIncludes and
        # Microsoft's licensing-service-plan-reference plan names). The key set is CLOSED
        # over $addOnCapability's six capability values defined above -- a missing key
        # here would be a code defect introduced in the same edit as its capability, not
        # a reachable data state, and all six legs are behaviour-tested; the reviewer
        # concern about a silent no-op on an absent key is DECLINED on that basis
        # (Grok, batch-2 review 2026-08-29) -- do not re-litigate without a seventh
        # capability actually joining $addOnCapability.
        $capDisabledTokens = @{
            'MdoP1'   = @('ATP_ENTERPRISE')
            'MdoP2'   = @('THREAT_INTELLIGENCE')
            'MdeP2'   = @('WIN_DEF_ATP', 'WINDEFATP')
            'Mdi'     = @('ATA')
            'Mdca'    = @('ADALLOM_S_STANDALONE')
            'EntraP2' = @('AAD_PREMIUM_P2')
        }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        foreach ($sku in $ctx.SkuList) {
            if ($addOnCapability.ContainsKey($sku) -and $coveredCaps.Contains($addOnCapability[$sku])) {
                # Single-claimant rule (review 2026-07): the E5-family suiteIncludes list
                # most of these standalones, so 070-DuplicateDetection (Priority 70) has
                # usually already claimed the SKU's euros via FlaggedSkus -- skip it here
                # (SKU-precise) instead of double-booking the same annual cost. 070 also
                # owns the new E3+MDO-P1 redundancy (packaging 2026) for the same reason,
                # which is why 230 deliberately has no E3 trigger group.
                #
                # NON_HUMAN_PREMIUM (2026-09-06, the missing mirror): 025-NonHumanPremium
                # books a whole-account downgrade to Exchange Online Plan 2 on an enabled
                # shared mailbox that 020 RETAINS -- its figure is (whole-account
                # MonthlyCost minus Plan 2) x 12, so it stamps EVERY priced licence on the
                # seat (025:302-304) and its claim covers this add-on exactly the way
                # 070's does. The reason this card fires on that seat at all is 070's own
                # PR #151 (BF-015) stand-down on NON_HUMAN_PREMIUM: 070 never writes the
                # DUPLICATE stamp there, so the two tags above had nothing to read.
                # Measured beside a booked 025: 52.20 (MDATP_XPLAT), 20.76
                # (ATP_ENTERPRISE), 109.68 (AAD_PREMIUM_P2).
                #
                # Savings-awareness comes from the PRODUCER, not from this guard --
                # Test-SkuClaimedByPrior is tag-scoped and NOT savings-aware, and 025
                # stamps only inside `if ($rec.Savings -gt 0)`, so its zero arms (an
                # unpriced Plan 2 target, an unpriced premium SOURCE, or a stack no dearer
                # than Plan 2) claim nothing and leave this card live. That is the same
                # contract the 070 tags rely on. So the containment above is CONDITIONAL,
                # not unconditional: 025 books only when the suite it replaces is priced
                # (its unpriced-source arm claims nothing), which is exactly the seat where
                # this add-on's own reclaim can be the larger of the two figures.
                # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
                if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW', 'NON_HUMAN_PREMIUM') -Sku $sku -HoldSafe) { continue }
                # Register item 74: a booked move of the suite (080 runs before this card) leaves this license with the new plan. 070 no longer claims it, and the suite that
                # "already includes this capability" is the one that goes, so this card does not put it forward either.
                if (Test-SkuKeptWithMovedPlan -PriorResults $priorResults -Sku $sku) { continue }
                $addOnName = Resolve-SkuFriendlyName $sku
                $addOnPrice = Get-SkuMonthlyPrice $sku
                $addOnAnnual = [math]::Round($addOnPrice * 12, 2)
                # Skip when the price is unknown (0) -- a High-confidence rec claiming
                # "savings: EUR 0.00" is misleading.
                if ($addOnAnnual -le 0) { continue }

                # Name only the suite(s) that actually cover THIS add-on's capability --
                # not every E5-family suite the user happens to hold (an O365 E5 user
                # must never be cited as the reason a Defender-for-Identity add-on is
                # redundant, since O365 E5 doesn't cover Identity at all).
                $triggeringNames = ($capSourceSuites[$addOnCapability[$sku]] | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ' + '

                # SIG-03: is this capability's service plan switched off anywhere on the
                # account? Only fires on inputs where the old claim was WRONG; same figure.
                $doPlanOff = $false
                if ($doDisabledPlans) {
                    foreach ($doTok in $capDisabledTokens[$addOnCapability[$sku]]) {
                        if ($doDisabledPlans.Contains($doTok)) { $doPlanOff = $true; break }
                    }
                }

                $rec = [Recommendation]::new()
                $rec.Tag = 'DEFENDER_OVERLAP'
                if ($doPlanOff) {
                    # The conditional money label (words between "savings" and the colon)
                    # deliberately does not chip -- a Review card whose premise needs a
                    # verification step first must not render a confident euro badge.
                    # Grok (batch-2 review): the sentence carries the NON-attribution
                    # honestly -- the flat set cannot say which assignment the disable
                    # sits on, so the card never commits to either copy being the live
                    # one (the earlier "the standalone may be the copy actually
                    # providing" form was backwards whenever the STANDALONE's own copy
                    # was the disabled one, and is pinned -NotMatch).
                    $rec.Text = "Standalone $addOnName ($([char]0x20AC)$($addOnPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) assigned alongside $triggeringNames, whose bundle includes this capability. The matching service plan is switched off on at least one of this account's license assignments; the report cannot tell whether that is the suite's copy or the standalone's own. Verify which copy is active before removing the standalone -- removing it while the suite's copy is the disabled one would remove the account's only active copy. Potential annual savings once the suite's plan is confirmed active: $([char]0x20AC)$($addOnAnnual.ToString('N2', [cultureinfo]::InvariantCulture))"
                    $rec.Savings = $addOnAnnual; $rec.Confidence = 'Review'; $rec.Tier = 2
                } else {
                    $rec.Text = "Standalone $addOnName ($([char]0x20AC)$($addOnPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) assigned alongside $triggeringNames, which already includes this capability. The add-on appears redundant -- the standalone license may be removable. Potential annual savings: $([char]0x20AC)$($addOnAnnual.ToString('N2', [cultureinfo]::InvariantCulture))"
                    $rec.Savings = $addOnAnnual; $rec.Confidence = 'High'; $rec.Tier = 2
                }
                # Single-claimant metadata: name the claimed SKU so later scenarios
                # (e.g. 232's ENTRA_BUNDLE consolidation path) can defer SKU-precisely.
                $rec.Metadata = @{ FlaggedSkus = [string[]]@($sku) }
                $results.Add($rec)
            }
        }
        if ($results.Count -gt 0) { return $results.ToArray() }
        return $null
    }
}
