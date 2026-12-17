# 100-CopilotAdoption.ps1 - Copilot 3-tier adoption pipeline
# Source: M365-LOA.ps1 lines 4996-5110
# 3-tier pipeline: PREREQUISITE MISSING -> RECLAIM (no Copilot use, no workload) -> WATCHLIST (active workloads, or Copilot use that
# does not establish the paid features) -> ACTIVE (use in an app, work Chat, or a verified prompt in the audit log)
# Also handles: Security Copilot, Copilot Studio, Teams Premium + Copilot overlap
@{
    Tag = 'COPILOT'; Category = 'Copilot Adoption'; Tier = 2; Confidence = 'Medium'; Priority = 100
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer to 010 when it claimed this account for license removal (not SHARED_MAILBOX_HOLD).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Task D2 (2026-07-20 deep review Slice 2), scoped by the final whole-branch review
        # (2026-07-20): a full-cost Tier-1 removal (030/040) already claims the user's entire
        # AnnualCost, so a MONEY-BEARING Copilot rec (COPILOT_RECLAIM / AI_ADDON_OVERLAP) on
        # the same row would be contradictory. COPILOT_ACTIVE / COPILOT_WATCHLIST /
        # COPILOT_PREREQUISITE / AI_OVERLAP_REVIEW / COPILOT_SECURITY / COPILOT_STUDIO are all
        # independent, savings-0 informational signals -- the Copilot usage report is
        # structurally disjoint from ctx.HasAnyActivity (050-NoActivity's own text even points
        # the reader at this exact signal to verify Copilot usage), so a blanket early return
        # would silently suppress them too. This flag is therefore applied ONLY at the
        # money-bearing branches below, never as a top-of-Evaluate return.
        # 050-NoActivity's right-size path (Metadata.NoActRightsizeSave) is NOT covered by
        # Test-FullCostRemovalClaimed above (it only checks DORMANT/DORMANT_ADMIN/
        # AUTOMATION_ACCOUNT/NEVER_SIGNED_IN) -- but OutputWriter's savings cap REPLACES the
        # summed Tier-2 total with that single right-size figure whenever it is present, so a
        # co-fired money-bearing 100 rec's euros would silently vanish from the report rather
        # than being summed. Defer on ANY NO_ACTIVITY/BACKGROUND_SYNC (full-removal or
        # right-size alike), matching the flat idiom the majority of right-sizers already carry.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        # 2026-10-12 (the class PR #356's review filed): a BOOKED SHARED_MAILBOX is 020's removal of the whole
        # shared-mailbox account -- Tier 1 at the full cost, or the Tier-2 swap that keeps the Defender for
        # Office 365 remainder -- and the Copilot cost is already inside its figure. It is not a term of
        # Test-FullCostRemovalClaimed (030 and 040 never run on a shared mailbox; 020 is the removal there),
        # 025 returns on the key and 026 on the booked figure, so the reclaim arm below was the only Copilot
        # claimant left and booked the licence a second time: beside the Tier-1 card the Savings Breakdown
        # over-summed, beside the swap OutputWriter sums the two and caps at the AnnualCost, wiping the
        # remainder 020 promised to leave. Licence expert ruling 2026-10-11: a Copilot licence on a shared
        # mailbox is always an assignment error, so the removal card harvests it once and the reclaim stands
        # down. SAVINGS-AWARE, like 095 and the Teams Premium block below (which reads this same flag): 020's
        # hold, oversize and archive branches book 0 and RETAIN the licence (SHARED_MAILBOX_HOLD and
        # SHARED_MAILBOX_RETAIN are separate keys), and there the reclaim is still live. Deliberately not
        # widened to other tags. The savings-0 information cards are untouched: this flag joins the money
        # guard, never a top-of-Evaluate return (see above).
        $sharedMbxBooked100 = $priorResults.ContainsKey('SHARED_MAILBOX') -and
            (@($priorResults['SHARED_MAILBOX'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)
        $deferMoneyToRemoval = (Test-FullCostRemovalClaimed $priorResults -HoldSafe) -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $sharedMbxBooked100
        # Audit-log PR 2 and 3 (spec 6.2): the Purview audit log is deliberately NOT a term of this flag -- a confirmed count is workload activity and joins
        # $workloadReady below, so the reclaim is never reached for such a seat (the reasons are beside the RECLAIM branch).
        # BF-012 (2026-08-14): ONBOARDING_WATCH (030, PR #80) is the 30-59-day provisioning
        # -lag band -- an explicit statement that this account's zero usage is EXPECTED and
        # inconclusive, not evidence of shelfware. A 31-day hire was getting their Copilot
        # add-on reclaimed at full annual cost on the very evidence 030 had just ruled out.
        #
        # It is a SEPARATE flag from $deferMoneyToRemoval on purpose (review follow-up).
        # Every term in that flag names another card already on this seat (a booked
        # whole-account or shared-mailbox removal, or 050's NO_ACTIVITY / BACKGROUND_SYNC
        # card), so this card stands down beside it; the header above gives the reasons.
        # ONBOARDING_WATCH books Savings=0 and its text names no SKU, so folding it in
        # deleted the finding outright and the at-risk add-on spend appeared nowhere at all.
        # This is the repo's standard unconfirmed-premise shape instead (RC1/RC2, e.g. 215's
        # Cloud-PC-dependency hedges and 095's activations-unavailable demote): keep the
        # card, zero the Savings, demote to Review, and say why. Presence-based by
        # necessity -- the watch card is always Savings=0, so a savings-aware term would be
        # a permanent no-op.
        $onboardingWatch = $priorResults.ContainsKey('ONBOARDING_WATCH')
        # G2 (Grok cross-vendor review, 2026-08-26): this note asserted BOTH claims PR-B
        # corrected in the heatmap guide and RemediationActions.json, and for the same reason --
        # 030's watch band no longer implies an idle account, so ONBOARDING_WATCH now reaches
        # accounts with measured delegated / shared / non-interactive activity. Left as it was,
        # this card asserted "the absence of activity" on a user whose Onboarding Watch card,
        # rendered beside it, lists what that activity is -- the self-contradiction class this
        # PR exists to close. The deferral half went the same way: an in-band card that names a
        # concrete option no longer has to wait for the 60-day mark. The "no saving is claimed
        # here" clause is load-bearing and unchanged -- it is why this scenario zeroes.
        $onboardingWatchNote = " This account is still inside its onboarding window, so it is held back from reclaim by its age rather than by being idle -- no saving is claimed here. Where activity was measured for it, the account's Onboarding Watch card names what that activity is; where nothing was measured, re-check once the account passes 60 days."
        if (-not $tenant -or -not $tenant.SkuData) { return $null }

        $copilotProductivitySkus = $tenant.SkuData.CopilotProductivitySkus
        $copilotBusinessSkus     = $tenant.SkuData.CopilotBusinessSkus
        $copilotSecuritySkus     = if ($tenant.SkuData.ContainsKey('CopilotSecuritySkus')) { $tenant.SkuData.CopilotSecuritySkus } else { @('MICROSOFT_SECURITY_COPILOT') }
        $copilotStudioSkus       = if ($tenant.SkuData.ContainsKey('CopilotStudioSkus')) { $tenant.SkuData.CopilotStudioSkus } else { @('COPILOT_STUDIO','COPILOT_STUDIO_VIRAL') }
        # BF-137: Dynamics-family Copilot add-ons. They match the `-match 'COPILOT'` residual
        # below, but this whole scenario judges a seat against ctx.CopilotUsage -- the
        # Microsoft 365 in-app Copilot usage report, which never covers Dynamics. A Sales-only
        # seat was therefore labelled "M365 Copilot" and reclaimed at its own price on evidence
        # that could not exist for it. Excluded from BOTH residual sites exactly as the studio
        # and security lists already are, so such a seat produces no card here at all --
        # Dynamics products sit outside this tool's scope, like every other unassessed Dynamics
        # SKU. (The tracker's alternative, a dedicated informational card, is deliberately not
        # taken: a new tag needs TagDisplay / RemediationActions / GuideCoverage lockstep.)
        # Scenario-local by necessity -- M365SkuData.json carries no Dynamics-Copilot list.
        $dynamicsCopilotSkus     = @('Microsoft_Copilot_for_Sales')

        $hasCopilotProd     = @($ctx.SkuList | Where-Object { $_ -in $copilotProductivitySkus }).Count -gt 0
        $hasCopilotBusiness = @($ctx.SkuList | Where-Object { $_ -in $copilotBusinessSkus }).Count -gt 0
        $hasCopilotSecurity = @($ctx.SkuList | Where-Object { $_ -in $copilotSecuritySkus }).Count -gt 0
        $hasCopilotStudio   = @($ctx.SkuList | Where-Object { $_ -in $copilotStudioSkus }).Count -gt 0
        # The 'COPILOT' residual is a pattern over EVERY held part number, so it carries Test-SkuIsAssessable (the class rule of
        # 2026-10-12) on both sites below: a Dynamics 365 app part number that ever contains the word is no Microsoft 365 Copilot licence
        # and its price is not in the row's cost. The catalogue holds none today; the term keeps it that way.
        $hasCopilotAny      = $hasCopilotProd -or $hasCopilotBusiness -or
            @($ctx.SkuList | Where-Object { $_ -match 'COPILOT' -and (Test-SkuIsAssessable -Sku $_) -and $_ -notin $copilotStudioSkus -and $_ -notin $copilotSecuritySkus -and $_ -notin $dynamicsCopilotSkus -and $_ -notin $copilotBusinessSkus -and $_ -notin $copilotProductivitySkus }).Count -gt 0

        if (-not $hasCopilotProd -and -not $hasCopilotBusiness -and -not $hasCopilotAny -and -not $hasCopilotSecurity -and -not $hasCopilotStudio) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # -- Productivity / Business Copilot --
        if ($hasCopilotProd -or $hasCopilotBusiness -or $hasCopilotAny) {
            $copilotVariant = if ($hasCopilotBusiness) { "M365 Copilot (Business)" } else { "M365 Copilot" }

            # Identify the held Copilot SKU up front so BOTH the prerequisite gate and the
            # 3-tier pipeline can check whether an earlier non-human-account scenario already
            # claimed this seat on a shared/room/equipment account. A non-human account with
            # Copilot but no qualifying base must NOT be told to "assign a base or reallocate"
            # (the earlier card already recommended removing the seat), and the pipeline must
            # not re-book it.
            # BF-076b: priced-preferred and deterministically ordered, same idiom as the
            # Teams Premium pick below (BF-050) and 250/180/185/190. A bare first-match let
            # SkuList ORDER decide which held Copilot spelling this card prices, and the
            # productivity list can carry an UNPRICED spelling (M365_Copilot was one until its
            # M365SkuPricing.csv row) -- so a seat holding both it and a priced
            # Microsoft_365_Copilot could reach COPILOT_RECLAIM quoting EUR 0.00/mo at
            # Confidence High; the price guard below covers the remaining all-unpriced case. Cheapest-first among priced candidates is the under-commit
            # direction for a reclaim (the figure booked is the removed add-on's own price),
            # with a partnumber tie-break because Sort-Object is not stable. The
            # canonical-list candidates keep precedence over the -match 'COPILOT' residual,
            # exactly as before; only the pick WITHIN a candidate set changed.
            $_cpCandidates = @($ctx.SkuList | Where-Object { $_ -in ($copilotProductivitySkus + $copilotBusinessSkus) })
            if ($_cpCandidates.Count -eq 0) {
                # BF-137: the Dynamics exclusion is repeated here on purpose -- $hasCopilotAny
                # and this fallback set are independent gates, and fixing one alone would leave
                # the other free to pick a Dynamics spelling as $copilotSku on any seat that
                # reached this block for another reason.
                $_cpCandidates = @($ctx.SkuList | Where-Object { $_ -match 'COPILOT' -and (Test-SkuIsAssessable -Sku $_) -and $_ -notin $copilotStudioSkus -and $_ -notin $copilotSecuritySkus -and $_ -notin $dynamicsCopilotSkus })
            }
            $copilotSku = @($_cpCandidates |
                Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 } |
                Sort-Object @{ Expression = { [decimal](Get-SkuMonthlyPrice $_) } }, @{ Expression = { $_ } }) |
                Select-Object -First 1
            if (-not $copilotSku) { $copilotSku = @($_cpCandidates | Sort-Object) | Select-Object -First 1 }
            # BF-134: NON_HUMAN_PREMIUM joins NON_HUMAN_ADDON here. 025-NonHumanPremium
            # (Priority 25) prices a shared mailbox / room holding a premium suite at
            # (whole-account MonthlyCost minus Exchange Online Plan 2) x 12 -- a WHOLE-ACCOUNT
            # aggregate that already contains every priced add-on on the seat, as its own
            # disclosure sentence says. Both scenarios are Tier 2, so OutputWriter summed the
            # Copilot seat twice and then capped at AnnualCost, wiping the Exchange Online
            # Plan 2 remainder 025 promised to leave behind. The existing NON_HUMAN_ADDON term
            # does not cover this population: 026-NonHumanAddon defers to 025 on that same
            # whole-account premise, so it stamps nothing there. Savings-awareness comes from
            # the producer -- 025 stamps only when it books euros, so its Savings=0 held-room
            # card (BF-014) leaves this reclaim alive.
            # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
            $copilotClaimedByNonHuman = Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('NON_HUMAN_ADDON', 'NON_HUMAN_PREMIUM') -Sku $copilotSku -HoldSafe

            # Prerequisite check: Copilot requires a SKU on Microsoft's documented qualifying-plan
            # list (data-driven via CopilotQualifyingSkus) -- NOT merely "any paid non-Copilot SKU".
            # Paid-but-non-qualifying SKUs (standalone EMS/Intune, standalone Entra P1/P2, Windows,
            # Defender, Dynamics, standalone Power BI Pro, etc.) must still trip PREREQUISITE.
            # NOTE: the HashSet fallback is built via New-Object rather than
            # [Type]::new(...) -- under PowerShell 7.6.2, a generic-collection static
            # constructor call used as the tail expression of an if/else assignment can
            # silently resolve to $null (reproducible outside this file too), which then
            # throws "cannot call a method on a null-valued expression" deep inside the
            # Where-Object below and gets swallowed as a non-terminating error -- i.e. the
            # documented "empty set -> PREREQUISITE fires" fallback silently produced zero
            # results instead. New-Object does not trigger the same interpreter quirk.
            $copilotQualifyingSkus = if ($tenant.SkuData -and $tenant.SkuData.ContainsKey('CopilotQualifyingSkus')) { $tenant.SkuData.CopilotQualifyingSkus } else { New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase) }
            # BF-128: Microsoft 365 Copilot BUSINESS has its own, narrower prerequisite list --
            # Business Basic / Business Standard / Business Premium / Microsoft 365 Apps for
            # Business (Learn, microsoft-365-copilot-licensing, "Microsoft Copilot Business";
            # Bruno 2026-08-19). The Enterprise add-on keeps the broad list. A seat holding ONLY
            # the Business SKU is therefore tested against SkuData.BusinessFamilySkus, held-OR-
            # canonical so the EEA / no-Teams Business spellings resolve through the alias map;
            # a seat that also holds the Enterprise SKU is judged on the broad list (it is the
            # Enterprise seat the card prices). The Business family list is the one the
            # orchestrator already exports for the 300-seat arbitrage gate.
            $businessBaseSkus100 = if ($tenant.SkuData -and $tenant.SkuData.ContainsKey('BusinessFamilySkus')) { @($tenant.SkuData.BusinessFamilySkus) } else { @() }
            $businessOnlyCopilot = $hasCopilotBusiness -and -not $hasCopilotProd
            $hasValidBase = if ($businessOnlyCopilot) {
                @($ctx.SkuList | Where-Object {
                    ($_ -in $businessBaseSkus100) -or
                    ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $businessBaseSkus100)
                }).Count -gt 0
            } else {
                @($ctx.SkuList | Where-Object { $copilotQualifyingSkus.Contains($_) }).Count -gt 0
            }
            if (-not $hasValidBase) {
                # Skip the prerequisite advice when 026-NonHumanAddon or 025-NonHumanPremium
                # already owns this seat on a non-human account -- "assign a base or reallocate"
                # contradicts a card that recommends removing or downgrading it.
                if (-not $copilotClaimedByNonHuman) {
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'COPILOT_PREREQUISITE'; $rec.Category = 'Copilot Adoption'
                    # Product name via the catalogue (SKU-naming rule: SkuData is the one source;
                    # Optibot PR #171 caught the hardcoded spelling drifting from it). On this
                    # branch $copilotSku is a Business-list member by construction.
                    $rec.Text = if ($businessOnlyCopilot) {
                        # Task S5: the rule and the advice were one 49-word sentence. Split
                        # so each renders as its own bullet, and so the advice sentence leads
                        # with "Consider " -- a member of the renderers' CLOSED isAdvisory set,
                        # which floats it to the end of the bullet list.
                        "$copilotVariant assigned but no qualifying Business base license detected. $(Resolve-SkuFriendlyName $copilotSku) can only be added to Microsoft 365 Business Basic, Business Standard, Business Premium or Microsoft 365 Apps for Business (300-seat tenant cap). Consider whether the seat should hold a Business plan or the Enterprise Copilot add-on instead, or whether this Copilot license belongs to another user."
                    } else {
                        "$copilotVariant assigned but no qualifying base license detected. Copilot requires at least one paid M365/O365 plan (E1-E5, F1/F3, Business Basic/Standard/Premium, Education A1-A5, Apps, or standalone Exchange/SharePoint/Teams). Consider assigning a qualifying base license, or reallocate the Copilot license."
                    }
                    $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
                    $results.Add($rec)
                }
            } else {
                # -- 3-tier adoption pipeline -- ($copilotSku / $copilotClaimedByNonHuman hoisted above)
                $copilotPrice = Get-SkuMonthlyPrice $copilotSku
                $copilotAnnual = [math]::Round($copilotPrice * 12, 2)
                # BF-127 generic price guard (rule 1.4 of the review brief): a pick with no price
                # row -- a canonical spelling that lost its CSV row, or any unlisted spelling the -match residual catches
                # -- must never render "(EUR 0.00/mo)" at Confidence High or book 0 as if it were a
                # measured figure. Every card below switches its price parenthetical to a named
                # "not in the price list" tag, drops its money tail for a verify note, and the
                # RECLAIM branch demotes to Review with Savings 0.
                $copilotPriced = $copilotPrice -gt 0
                $cpPriceTag   = if ($copilotPriced) { "($([char]0x20AC)$($copilotPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo)" } else { "(not in the current price list)" }
                $cpPriceTagYr = if ($copilotPriced) { "($([char]0x20AC)$($copilotPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo, $([char]0x20AC)$($copilotAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr)" } else { "(not in the current price list)" }
                $cpUnpricedNote = if ($copilotPriced) { "" } else { " The held Copilot license ($(Resolve-SkuFriendlyName $copilotSku)) has no row in this run's price list, so no figure is booked -- confirm its cost before acting." }
                $cpReclaimTail = if ($copilotPriced) { " Savings: $([char]0x20AC)$($copilotPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($copilotAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr)." } else { $cpUnpricedNote }
                $cpUnmeasuredTail = if ($copilotPriced) { " Annual cost: $([char]0x20AC)$($copilotAnnual.ToString('N2', [cultureinfo]::InvariantCulture))." } else { $cpUnpricedNote }
                $cpAtRiskTail = if ($copilotPriced) { " At-risk spend: $([char]0x20AC)$($copilotPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($copilotAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr)." } else { $cpUnpricedNote }

                # Check Copilot usage from report
                $copilotRow = $ctx.CopilotUsage
                # Get-CopilotActiveApps (Helpers.psm1) is the single source of truth for this
                # extraction -- this scenario's own prior regex-based version broke specifically
                # for 'Copilot Chat Last Activity Date' (the raw column name leaked into rec.Text
                # instead of "Chat"), a bug OutputWriter.psm1's separate hardcoded implementation
                # never had.
                $copilotActiveApps = [System.Collections.Generic.List[string]]::new()
                @(Get-CopilotActiveApps -CopilotUsage $copilotRow) | ForEach-Object { $copilotActiveApps.Add($_) }
                # Audit finding 31: what the whole row says about use in its own period, beyond the eight app columns above.
                $copilotUse = Get-LoaCopilotUse -Usage $copilotRow
                # Audit-log PR 3 (spec 6.4, owner decision 2026-10-18): THE veto. A holder the usage report shows idle but the Purview audit log shows PROMPTING is active.
                # Helpers' Test-AuditLogCopilotPromptVerified is $true only for a verified prompt on a loaded collection whose copilot family is confirmed (strict D1): a Copilot
                # interaction without a verified prompt, an agent interaction, an agent authoring event and an other-identity record are no proof of Copilot use, so they never
                # make a holder active. The veto can only withdraw the reclaim below (or the card an idle holder would otherwise get), so it moves money down and never up.
                $copilotPromptVerified100 = Test-AuditLogCopilotPromptVerified -Ctx $ctx -Tenant $tenant
                $copilotActive = $copilotUse.State -eq 'Qualifying' -or $copilotPromptVerified100

                # Workload readiness: is this user actively using M365 base apps?
                # BF-048: HasAnyActivity excludes TeamsMeetingsOrganized (not one of TeamsTotal's
                # summands, UserContext.psm1:193), so a user whose only activity is ORGANIZING
                # meetings read as idle and was told, at High confidence with the Copilot annual
                # cost booked, that they show "no readiness for AI-assisted productivity".
                # Organizing meetings is precisely the shape Copilot's meeting features serve.
                # BF-145 (BF-073 sibling): EmailRead is a SEPARATE UserContext field
                # (UserContext.psm1:177) and is NOT one of EmailTotal's summands (Send +
                # Receive), so HasAnyActivity reads a mailbox that is being OPENED but neither
                # sends nor receives as completely idle. RECLAIM then asserts "zero M365
                # workload activity" at Confidence High and books the full Copilot cost against
                # somebody demonstrably working in their mailbox. Batch-D's split rule places
                # this gate on the "is there any human activity at all" side, which reads the
                # reads; the term routes such a seat into the existing WATCHLIST branch (Tier 2
                # / Savings 0) rather than adding a branch.
                # The term is LOCAL: adding EmailRead to UserContext.HasAnyActivity itself is
                # the module-wide BF-120 class and needs its own consumer sweep across every
                # scenario that reads the flag, several of which gate money on it.
                # Audit-log PR 2 and 3 (spec 6.2, owner decision 2026-10-23): a CONFIRMED audit-log count (a Power Apps launch, a flow authored, an agent or a Copilot
                # interaction, an agent authored) is workload activity -- never Copilot use, which only the veto above proves. Helpers' Test-AuditLogHumanUse is the one
                # decision point (strict D1: while no family is confirmed it is $false and nothing here moves). An idle holder the log shows at work therefore takes the
                # WATCHLIST branch below, at Savings 0 and with the evidence named: PR 2 left such a holder with no Copilot card at all (050 withdrew its own card and the
                # reclaim stood down), and before PR 2 the reclaim booked the add-on on a seat 050 never claims.
                $auditHumanUse100 = Test-AuditLogHumanUse -Ctx $ctx -Tenant $tenant
                $workloadReady = $ctx.HasAnyActivity -or ([int]$ctx.EmailRead -gt 0) -or
                    (Test-HasHumanTeamsSignal -TeamsCalls $ctx.TeamsCalls -TeamsPrivateMsg $ctx.TeamsPrivateMsg -TeamsMeetingsOrganized $ctx.TeamsMeetingsOrganized) -or $auditHumanUse100

                # Was Copilot usage actually measured this run? The Copilot report can
                # fail to download (CopilotData token withheld by Get-AvailableDataTokens); when
                # it does, $copilotRow is null, so the usage report adds nothing to $copilotActive
                # (only the audit-log veto above can still make it true) and its silence is
                # indistinguishable from genuine non-use. The RECLAIM branch must not assert
                # confirmed-zero usage and book full savings on unmeasured data. (audit #8)
                $copilotMeasured = ($tenant.ContainsKey('AvailableData') -and @($tenant.AvailableData) -contains 'CopilotData')

                # Audit-log PR 3 (spec 6.4): what the audit log says about this holder's Microsoft 365 Copilot use, asked ONCE for the arms below (Helpers'
                # Get-AuditLogCopilotUse: a State, the stamped figures, the one intensity sentence and the host sentence). Every state but Positive gives
                # no sentence, so a card that does not name the log is byte for byte master's.
                $copilotUse100 = Get-AuditLogCopilotUse -Ctx $ctx -Tenant $tenant

                # UNMET MICROSOFT PREREQUISITE. Microsoft supports Copilot mailbox grounding
                # only for primary mailboxes hosted in Exchange Online; Learn's dedicated
                # article "Microsoft 365 Copilot and on-premises mailboxes" gives two DIFFERENT
                # consequences that must not be conflated -- in Outlook the "Copilot icon exists
                # but is dimmed / grayed-out and no UX can be called", while outside Outlook
                # "Copilot available outside Outlook for cloud content; mailbox grounding not
                # supported". So the seat is NOT wasted and this books no savings: it is a
                # capability disclosure, not a reclaim.
                #
                # On the run that surfaced this, 18 of 56 Copilot holders had no Exchange Online
                # mailbox and their cards said "Monitor adoption depth for ROI" or offered
                # training -- training cannot resolve a structural prerequisite. The data agreed
                # with Learn: 35 of 38 cloud-mailbox holders showed Outlook Copilot activity
                # (92%), against 1 of 18 without one (6%).
                #
                # Test-NoCloudMailbox covers OnPremises AND None -- either way there is no
                # Exchange Online mailbox to ground on -- and is positive-form, so 'Unknown'
                # (recipient sweep failed) and any pre-sweep context stay silent rather than
                # manufacturing a prerequisite warning from unmeasured data.
                #
                # Wording is LOCATION-NEUTRAL for the same reason 010's is: the classifier
                # cannot prove on-premises hosting, since MailUser is also a cloud-native or
                # cross-tenant-migration recipient type. Calendar is named explicitly because
                # Learn does and readers otherwise assume mail only.
                #
                # 2026-07-27 deliverable review (Bruno): compressed from a NOTE callout plus a
                # free-standing explainer bullet (~75 words saying the same thing twice) into
                # ONE callout sentence. All three PR #129 constraints survive: location-neutral,
                # the not-wasted counterweight ("still works on other cloud content"), and
                # provisioned-or-migrated. Must stay ONE sentence -- the callout renderer
                # ejects exactly one sentence, so an internal boundary would strand the rest
                # as a plain bullet.
                $copilotMailboxNote = if (Test-NoCloudMailbox -Ctx $ctx) {
                    " NOTE: this account has no Exchange Online mailbox -- Copilot still works on other cloud content, but Copilot in Outlook and mail/calendar grounding stay unavailable until a primary mailbox is provisioned or migrated to Exchange Online."
                } else { "" }

                if ($copilotClaimedByNonHuman) {
                    # 026-NonHumanAddon (Priority 26) or 025-NonHumanPremium (Priority 25)
                    # already claimed this Copilot seat on a non-human account -- do not
                    # re-assess or re-book it here.
                } elseif ($copilotActive) {
                    # ACTIVE - informational trail
                    # ctx field keeps the plain sorted name join (class field back-compat;
                    # OutputWriter's 'Copilot Active Apps' CSV column has its own call).
                    $ctx.CopilotActiveApps = ($copilotActiveApps | Sort-Object) -join ", "
                    # rec.Text carries recency per app (the per-app last-activity dates were
                    # previously fetched but discarded) -- most recent first.
                    $recencyDetail = @(Get-CopilotActiveApps -CopilotUsage $copilotRow -WithRecency)
                    $annotated = ($recencyDetail | Sort-Object -Stable DaysAgo | ForEach-Object {
                        if ($_.DaysAgo -eq 0)      { "$($_.App) (today)" }
                        else                       { "$($_.App) ($($_.DaysAgo)d ago)" }
                    }) -join ", "
                    if (-not $annotated) { $annotated = $copilotUse.Detail }   # no app column carries it: work Chat, or a column that came twice
                    elseif ($copilotUse.Detail -match 'work Chat' -and 'Chat' -notin $copilotActiveApps) { $annotated += ', work Chat' }
                    # Audit-log PR 3 (spec 6.4): when the log shows Copilot interactions the card says how much it saw -- the intensity sentence ("The audit log shows N Copilot
                    # interactions on M days observed in the last 90 days, K with accessed resources, P prompts.") and, where the log carries a host list, the host sentence ("Most used
                    # in Teams (12), Word (3) and Chat (2), with 2 other hosts."), each a sentence of its own (the page turns every sentence into a bullet and a semicolon into a comma) and
                    # each written only when it is non-empty. They sit BEFORE $copilotMailboxNote, which stays the last sentence of the card: its NOTE: sentence is the one callout the page
                    # sets after the bullets. No threshold and no booking: the card stays Savings 0.
                    $copilotAuditText100 = (@($copilotUse100.Sentence, $copilotUse100.HostSentence) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join ' '
                    $copilotAuditSplice100 = if ($copilotAuditText100) { " $copilotAuditText100" } else { '' }
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'COPILOT_ACTIVE'; $rec.Category = 'Copilot Active'
                    if ($copilotUse.State -eq 'Qualifying') {
                        $rec.Text = "$copilotVariant license assigned, active in: $annotated. Monitor adoption depth for ROI.$copilotAuditSplice100$copilotMailboxNote"
                    } else {
                        # The veto ALONE made this holder active (the usage report shows no app). The lead says what the usage report said, and follows $copilotMeasured the way the
                        # reclaim and watchlist arms do (review finding R2): a report that was downloaded and is silent says so; a report that never downloaded says THAT, in the
                        # literal M365-Heatmap.ps1 matches ('Copilot usage report was unavailable', which it already reads off the unmeasured reclaim and watchlist arms), so the
                        # dashboard's measured flag stays consistent on such a run. $ctx.CopilotActiveApps stays '' above: that CSV column reports the usage report, not the log.
                        $copilotUsageLead100 = if ($copilotUse.InUse) { $copilotUse.Sentence } elseif ($copilotMeasured) { 'The usage report showed no Copilot activity.' } else { 'The Copilot usage report was unavailable this run.' }
                        $rec.Text = "$copilotVariant license assigned. $copilotUsageLead100$copilotAuditSplice100 Monitor adoption depth for ROI.$copilotMailboxNote"
                    }
                    $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
                    $results.Add($rec)
                } elseif (-not $workloadReady -and -not $copilotUse.InUse) {
                    # RECLAIM - zero Copilot AND zero workload activity. Money-bearing (both its
                    # measured and unmeasured-usage forms are the same reclaim advice) -- deferred when a
                    # full-cost removal already claimed this account (see $deferMoneyToRemoval above). The
                    # Purview audit log's confirmed use is workload activity, so it is a term of $workloadReady
                    # and not of this guard: every form of the card below asserts "no M365 workload activity",
                    # which that evidence contradicts, and an idle holder the log shows at work (guests
                    # included, and seats 050 never claims, which master booked this reclaim for) takes the
                    # WATCHLIST branch instead. PR 2 stood the reclaim down with a separate term at this guard;
                    # with the reading in $workloadReady, a copy here could never be false (this branch is
                    # entered only while $workloadReady is $false), and a guard that cannot fail is a finding,
                    # so the reading lives in the gate that decides. Its EFFECT is what the tests pin (the real
                    # Evaluate, alone and beside 050), not the shape of a line. It is not a term of
                    # $deferMoneyToRemoval either: the Teams Premium overlap card below reads that flag, and
                    # its premise (0 meetings organized) is untouched by audit use.
                    if (-not $deferMoneyToRemoval) {
                        $rec = [Recommendation]::new()
                        $rec.Tag = 'COPILOT_RECLAIM'; $rec.Category = 'Copilot Reclaim'
                        # Audit finding 31: an older date, or no row in a loaded report, is said on the card. The booking stays.
                        $cpReportNote = if ($copilotMeasured -and $copilotUse.Sentence) { " $($copilotUse.Sentence)" } else { '' }
                        if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Measured=$copilotMeasured; Onboarding=$onboardingWatch; UsageState=$copilotUse.State; LastOldDate=$copilotUse.LastOldDate } }
                        if ($onboardingWatch) {
                            # BF-012: the finding stays VISIBLE (the add-on and its cost are
                            # still named, so the at-risk spend is not lost from the
                            # assessment) but claims nothing, because the zero-usage premise
                            # is exactly what the onboarding-watch card already ruled
                            # inconclusive. Covers the unmeasured leg too -- that one books
                            # no money either way, so suppressing it would have removed a
                            # card for no money reason at all.
                            $rec.Text = "$copilotVariant $cpPriceTagYr is assigned and no Copilot or M365 workload activity has been recorded yet.$cpUnpricedNote$onboardingWatchNote"
                            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                        } elseif ($copilotMeasured) {
                            $cpLead = if ($copilotUse.LastOldDate) { 'assigned but no Copilot activity and no M365 workload activity in the report period.' } else { 'assigned but zero Copilot activity AND zero M365 workload activity. User shows no readiness for AI-assisted productivity.' }
                            $rec.Text = "$copilotVariant $cpPriceTag $cpLead Reallocating to a more active user may be worth considering.$cpReportNote$cpReclaimTail"
                            $rec.Savings = if ($copilotPriced) { $copilotAnnual } else { 0 }; $rec.Confidence = if ($copilotPriced) { 'High' } else { 'Review' }; $rec.Tier = 2
                            # BF-146 producer stamp (batch-B class (b)). $copilotSku is the ONE
                            # Copilot seat this scenario prices (:92-96, priced-preferred
                            # cheapest-first), so a consumer deferring to COPILOT_RECLAIM needs
                            # the spelling rather than the tag -- a seat can hold both the
                            # Enterprise and the Business edition.
                            # Gated on $copilotPriced, which is exactly the condition under which
                            # the line above books a figure: an unpriced Copilot spelling books 0
                            # at Review and claims nothing. The onboarding-watch arm and the
                            # unmeasured-report arm likewise book 0 and stay unstamped.
                            if ($copilotPriced) { $rec.Metadata.FlaggedSkus = [string[]]@($copilotSku) }
                        } else {
                            $rec.Text = "$copilotVariant $cpPriceTag assigned and zero M365 workload activity, but the Copilot usage report was unavailable this run -- Copilot activity could not be measured. Verify Copilot usage before reclaiming.$cpUnmeasuredTail"
                            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                        }
                        $results.Add($rec)
                    }
                } else {
                    # WATCHLIST - Copilot adoption to review: active workloads, and either no Copilot activity in the usage report (a training candidate), usage that
                    # could not be measured (verify first), or Copilot use only the audit log shows (the evidence sentences below). Also any account, idle or not, whose usage
                    # report shows use that does not establish the paid features, or that cannot be placed in the report period (audit finding 31).
                    $wlParts = [System.Collections.Generic.List[string]]::new()
                    if ($ctx.EmailTotal -gt 0) { [void]$wlParts.Add("$(Get-LoaCountPhrase -Count $ctx.EmailTotal -Singular 'email' -Plural 'emails')") }
                    # BF-145: same second half as BF-048 below -- routing the reader here is
                    # only half the fix. EmailTotal is Send + Receive, so a reads-only mailbox
                    # rendered an EMPTY evidence list on a card that asserts the user "is active
                    # in M365 workloads".
                    if ([int]$ctx.EmailRead -gt 0) { [void]$wlParts.Add("$(Get-LoaCountPhrase -Count ([int]$ctx.EmailRead) -Singular 'email' -Plural 'emails') read") }
                    if ($ctx.TeamsChatMsg -gt 0) { [void]$wlParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsChatMsg -Singular 'Teams chat')") }
                    if ($ctx.TeamsMeetings -gt 0) { [void]$wlParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsMeetings -Singular 'Teams meeting')") }
                    # BF-048: routing the organizer here was only half the fix -- this list was
                    # built from TeamsMeetings (attended) and never TeamsMeetingsOrganized, so
                    # for a meetings-only user the evidence list rendered EMPTY and the card
                    # asserted activity it could not show.
                    if ($ctx.TeamsMeetingsOrganized -gt 0) { [void]$wlParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsMeetingsOrganized -Singular 'Teams meeting organized' -Plural 'Teams meetings organized')") }
                    if ($ctx.SPTotal -gt 0) { [void]$wlParts.Add("$(Get-LoaCountPhrase -Count $ctx.SPTotal -Singular 'SharePoint action')") }
                    if ($ctx.ODTotal -gt 0) { [void]$wlParts.Add("$(Get-LoaCountPhrase -Count $ctx.ODTotal -Singular 'OneDrive action')") }
                    $wlDetail = if ($wlParts.Count -gt 0) { " ($($wlParts -join ', '))" } else { "" }

                    # Audit-log PR 3 (spec 6.2 and 6.4): what the log shows is a sentence of its own after the lead -- "The audit log shows <item>." -- and never a part of
                    # the lead's workload list (five signals on a partial window measured 33 words on their own, plan finding N5; six since the identity fix, 39 words). Where that evidence includes Copilot
                    # interactions, a second sentence says none of them is a verified prompt (a verified prompt makes the holder COPILOT_ACTIVE above, so on this arm none
                    # is). Both are empty while nothing is confirmed (strict D1); the unmeasured arm puts them before its notice.
                    # Owner decision 2026-10-24 (ledger I3-5), a wording decision only: being on this watchlist never establishes ZERO Copilot use -- the usage report may be unavailable, or
                    # the confirmed audit log may show Copilot activity -- so no form of the card says "zero", whatever the audit state. The evidence distinctions are in the supporting text, in
                    # the owner's phrases: a usage report that was read and holds no activity says "No Copilot activity recorded in the usage report." (the sentence after the lead, on EVERY
                    # run, so the lead no longer depends on what the audit log holds and every bullet stays inside the 40-word rule on the widest seats), a report that was not available says
                    # "Copilot usage could not be measured from the usage report" (the unmeasured arm below), and the audit sentences describe what the log saw without implying inactivity.
                    # Classification, confidence, savings, tier, the at-risk tail and the mailbox note are untouched.
                    # Copilot identity fix (owner decisions ID-8 and DB, 2026-10-24): interactions with Microsoft first-party agents are workload activity and nothing more, so when the
                    # confirmed log shows them (Helpers' Test-AuditLogFirstPartyAgentUse: the scenario pin bans a scenario from naming a metric, so the reader names it) a sentence of its own,
                    # after the evidence sentence, says they do not establish use of the paid license -- with an explicit subject, because the evidence sentence can also name launches or flows.
                    # Both card forms below splice $wlAuditText100, so the measured arm and the unavailable-report arm carry it alike. COPILOT_ACTIVE reads Get-AuditLogCopilotUse, which
                    # excludes the metric, so the sentence belongs to this arm alone and no other arm changes.
                    $wlAuditItem100 = Get-AuditLogUseItem -Ctx $ctx -Tenant $tenant
                    $wlAuditText100 = ''
                    if (-not [string]::IsNullOrWhiteSpace($wlAuditItem100)) {
                        $wlAuditText100 = " The audit log shows $wlAuditItem100."
                        if ($copilotUse100.State -eq 'Positive') { $wlAuditText100 += ' None of the Copilot interactions is a verified prompt.' }
                        if (Test-AuditLogFirstPartyAgentUse -Ctx $ctx -Tenant $tenant) { $wlAuditText100 += ' The interactions with Microsoft first-party agents show activity, but do not establish use of the paid Microsoft 365 Copilot license.' }
                    }
                    $wlNoUse100 = if ($copilotUse.LastOldDate) { "No Copilot activity recorded in the report period. $($copilotUse.Sentence)" } else { 'No Copilot activity recorded in the usage report.' }
                    $wlLead100 = "assigned, and the user is active in M365 workloads$wlDetail. $wlNoUse100"

                    $rec = [Recommendation]::new()
                    $rec.Tag = 'COPILOT_WATCHLIST'; $rec.Category = 'Copilot At Risk'
                    if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Measured=$copilotMeasured; UsageState=$copilotUse.State; LastOldDate=$copilotUse.LastOldDate; AuditUse=($copilotUse100.State -eq 'Positive'); AnnualCost=$(if ($copilotPriced) { $copilotAnnual }) } }
                    # RC2 (finding #34): mirrors the RECLAIM branch's own $copilotMeasured
                    # check above -- when the Copilot report failed to download, "no Copilot
                    # activity" is unmeasured, not confirmed, so a genuinely active
                    # Copilot user must not be asserted a non-adopter/training candidate.
                    # The unmeasured notice below keeps the parenthesis "(the Copilot usage report was unavailable)" byte for byte: M365-Heatmap.ps1's
                    # availability flag ($copilotUsageMeasured) matches the phrase "Copilot usage report was unavailable" on the cards of a run, so the
                    # dashboard still reads such a run as unmeasured (plan finding T1).
                    if ($copilotUse.InUse) {
                        # Audit finding 31: use that does not establish the paid features, or that cannot be placed in the period. The
                        # license is protected and nothing is booked, whatever the workloads show. No training advice and no at-risk
                        # figure: this person uses Copilot, or may.
                        $wlUseNote100 = if ($copilotUse.State -eq 'Other') { ' This does not show whether the paid Copilot features are used.' } else { '' }
                        $rec.Text = "$copilotVariant $cpPriceTag assigned. $($copilotUse.Sentence)$wlUseNote100$wlAuditText100 Confirm how the account uses Copilot before any decision on the license.$copilotMailboxNote"
                        $rec.Confidence = 'Review'
                        $rec.Metadata['RemediationIneligible'] = $true
                    } elseif ($copilotMeasured) {
                        $rec.Text = "$copilotVariant $cpPriceTag $wlLead100$wlAuditText100 Candidate for enablement/training before reclaiming.$cpAtRiskTail$copilotMailboxNote"
                        $rec.Confidence = 'Medium'
                    } else {
                        $rec.Text = "$copilotVariant $cpPriceTag assigned; user is active in M365 workloads$wlDetail.$wlAuditText100 Copilot usage could not be measured from the usage report (the Copilot usage report was unavailable) -- verify actual usage before treating this as a training candidate.$cpAtRiskTail$copilotMailboxNote"
                        $rec.Confidence = 'Review'
                    }
                    $rec.Savings = 0; $rec.Tier = 2
                    $results.Add($rec)
                }
            }

            # -- Teams Premium + Copilot overlap --
            $teamsPremiumSkus = if ($tenant.SkuData -and $tenant.SkuData.ContainsKey('TeamsPremiumSkus')) { $tenant.SkuData.TeamsPremiumSkus } else { @('Microsoft_Teams_Premium') }
            # BF-050: priced-preferred, deterministically ordered. TeamsPremiumSkus carries several
            # spellings and not all are priced, so a bare first-match let SkuList ORDER
            # decide whether this branch had a figure at all. Sorted cheapest-first with a
            # partnumber tie-break (Sort-Object is not stable), same idiom as 250/180/185/190.
            $_tpCandidates = @($ctx.SkuList | Where-Object { $_ -in $teamsPremiumSkus })
            $matchedTeamsPremiumSku = @($_tpCandidates |
                Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 } |
                Sort-Object @{ Expression = { [decimal](Get-SkuMonthlyPrice $_) } }, @{ Expression = { $_ } }) |
                Select-Object -First 1
            if (-not $matchedTeamsPremiumSku) { $matchedTeamsPremiumSku = @($_tpCandidates | Sort-Object) | Select-Object -First 1 }
            $hasTeamsPremium = [bool]$matchedTeamsPremiumSku
            # Single-claimant: 095-Shelfware (Priority 95) claims the TP SKU's full annual
            # cost as INACTIVE_ADDON when the user organized <3 meetings. Firing the
            # savings-bearing AI_ADDON_OVERLAP on top double-counts the same euros
            # (pre-existing bug found 2026-07-04). FlaggedSkus makes the check SKU-precise
            # -- a Visio INACTIVE_ADDON must not suppress this branch. The savings=0
            # AI_OVERLAP_REVIEW variant stays: complementary Copilot context, no euros.
            $_tpClaimedByShelfware = $false
            if ($hasTeamsPremium) {
                # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
                $_tpClaimedByShelfware = Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('INACTIVE_ADDON') -Sku $matchedTeamsPremiumSku -HoldSafe
            }
            # Skip when 026-NonHumanAddon or 025-NonHumanPremium already claimed the Copilot
            # seat: the "Copilot natively includes Teams Intelligent Recap" premise is void once
            # Copilot itself is recommended for removal or absorbed into a whole-account
            # downgrade, so this overlap rec would contradict that card.
            # Where 026 made the claim, an unused Teams Premium on the same non-human account is
            # still surfaced separately by 095-Shelfware (INACTIVE_ADDON) -- 026 claims the
            # Copilot SKU alone. Where 025 made it (BF-134), 095 stands down too, and correctly
            # so: 025's figure is a whole-account aggregate that already contains the Teams
            # Premium price, and its own text names the licence as assumed removed.
            # F4 (names and prices, fix round 1, 2026-10-11): a BOOKED SHARED_MAILBOX is the removal of the
            # whole shared-mailbox account (Tier 1 at the full cost, or the swap that keeps the Defender for
            # Office 365 remainder), so the Teams Premium cost is already inside its figure -- and 095 stands
            # down on the same claim with this same test. This block did not: it booked the Teams Premium
            # cost a second time on top (SHARED_MAILBOX 542.16 + AI_ADDON_OVERLAP 104.40 on a seat that
            # costs 562.92, which OutputWriter sums and caps, wiping the remainder 020 promised to leave;
            # beside the Tier 1 figure the Savings Breakdown over-sums instead). Pre-existing on master with
            # the priced introductory spelling; the seat sweep reached it once M365_TEAMS_PREMIUM was priced.
            # The WHOLE block stands down, AI_OVERLAP_REVIEW included: the Copilot-recap premise has no
            # object once the account is going.
            # SAVINGS-AWARE, like 095: 020's hold, oversize and archive branches book 0 and RETAIN the licence
            # (SHARED_MAILBOX_HOLD and SHARED_MAILBOX_RETAIN are separate keys), and there the overlap advice
            # is still live. Deliberately not widened to other tags.
            # $sharedMbxBooked100 is defined ONCE, beside $deferMoneyToRemoval at the top of Evaluate (2026-10-12:
            # the reclaim arm stands down on the same claim and the flag joined the money guard). The block-level
            # test here is still needed for the savings-0 AI_OVERLAP_REVIEW arm, which the money guard never reaches.
            if ($hasTeamsPremium -and ($hasCopilotProd -or $hasCopilotBusiness) -and -not $copilotClaimedByNonHuman -and -not $sharedMbxBooked100) {
                $tpCost = Get-SkuMonthlyPrice $matchedTeamsPremiumSku
                $tpAnnual = [math]::Round($tpCost * 12, 2)
                # BF-050: not every Teams Premium spelling has an M365SkuPricing.csv row,
                # and the reference tenant holds an unpriced one with a live seat. Unguarded, every
                # sentence below rendered "EUR 0.00/mo ... Annual savings: EUR 0.00" as a Tier-2
                # HIGH-confidence finding -- a saving of nothing, asserted confidently.
                # Convention (250): omit the price parenthetical entirely rather than print a
                # false EUR 0.00. Convention (106/232/026): an unpriced subject means Savings=0
                # and Confidence Review, naming the SKU so the gap is actionable rather than
                # invisible. The finding is KEPT either way -- the overlap with Copilot is real
                # regardless of whether we can price it.
                $tpPriced = $tpCost -gt 0
                $tpName   = Resolve-SkuFriendlyName $matchedTeamsPremiumSku
                $tpMo     = if ($tpPriced) { " ($([char]0x20AC)$($tpCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo)" } else { "" }
                $tpMoYr   = if ($tpPriced) { " ($([char]0x20AC)$($tpCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo, $([char]0x20AC)$($tpAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr)" } else { "" }
                $tpNoPriceNote = if ($tpPriced) { "" } else { " No list price is on file for $tpName, so no saving is quoted here." }
                if ($ctx.TeamsMeetingsOrganized -eq 0) {
                    # Money-bearing (full TP annual cost) -- deferred when a full-cost removal
                    # already claimed this account (see $deferMoneyToRemoval above).
                    if (-not $_tpClaimedByShelfware -and -not $deferMoneyToRemoval) {
                        $rec = [Recommendation]::new()
                        $rec.Tag = 'AI_ADDON_OVERLAP'; $rec.Category = 'Copilot Adoption'
                        if ($onboardingWatch) {
                            # BF-012 (cubic review): this branch's whole premise is "organized
                            # 0 meetings", which for a 30-59-day account is the same
                            # provisioning-lag signal 030 already ruled inconclusive -- the
                            # user has not had time to organize one. Same hedge as
                            # COPILOT_RECLAIM above: keep the card so the Teams Premium spend
                            # stays visible, but claim nothing.
                            # cubic PR #155: this branch runs BEFORE the unpriced branch below, so an onboarding
                            # account holding an unpriced Teams Premium spelling got a card with no price
                            # AND no explanation of why. $tpNoPriceNote is empty when priced, so the
                            # priced wording is byte-identical.
                            $rec.Text = "Has both Teams Premium$tpMoYr and Microsoft 365 Copilot, which natively includes Teams Intelligent Recap. No meetings have been organized yet.$tpNoPriceNote$onboardingWatchNote"
                            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                        } elseif (-not $tpPriced) {
                            # Same finding, no figure. Keeping the card visible matters: the
                            # overlap is real and the customer can price it themselves.
                            $rec.Text = "Has both Teams Premium and Microsoft 365 Copilot. Copilot natively includes Teams Intelligent Recap, and this user organized 0 meetings (no Premium webinar/branding features used). Teams Premium may be redundant.$tpNoPriceNote"
                            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                        } else {
                            $rec.Text = "Has both Teams Premium$tpMo and Microsoft 365 Copilot. Copilot natively includes Teams Intelligent Recap, and this user organized 0 meetings (no Premium webinar/branding features used). Teams Premium may be redundant. Annual savings: $([char]0x20AC)$($tpAnnual.ToString('N2', [cultureinfo]::InvariantCulture))"
                            $rec.Savings = $tpAnnual; $rec.Confidence = 'High'; $rec.Tier = 2
                        }
                        $results.Add($rec)
                    }
                } else {
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'AI_OVERLAP_REVIEW'; $rec.Category = 'Copilot Adoption'
                    if ($tenant -and $tenant['IncludeAssessmentText'] -and $tpPriced) { $rec.Metadata.Presentation = @{ Comparison=$tpAnnual } }
                    # BF-050: the figure clause is dropped entirely when unpriced -- printing
                    # "EUR 0.00/mo (EUR 0.00/yr)" reads as a measured zero rather than a
                    # missing price. Savings was already 0 on this branch, so no money moves.
                    # The unpriced arm ($tpNoPriceNote) is untouched by the rewording below:
                    # it already quotes no figure at all.
                    #
                    # PR-B (B1): this card books NOTHING by design (see the Savings comment
                    # below) yet it rendered its figure under "Potential savings:" -- the
                    # BOOKING voice this repo reserves for a booked amount, and since v0.9.159
                    # a TRAILING one of those labels is lifted into a euro BADGE, so a EUR 0
                    # finding advertised money its own Savings column does not carry. Moved to
                    # the standing zero-fork conditional voice (195/210/232's "would otherwise
                    # save about"), which states why the figure is not booked and matches no
                    # extractAmount pattern, so it cannot chip. The magnitude stays visible.
                    $tpPotential = if ($tpPriced) { " Removing Teams Premium would otherwise save about $([char]0x20AC)$($tpCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($tpAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr) -- shown for comparison only and not booked, since the meetings organized may be legitimate Premium use." } else { $tpNoPriceNote }
                    $rec.Text = "Has both Teams Premium$tpMo and Microsoft 365 Copilot. Copilot includes Teams Intelligent Recap. This user organized $(Get-LoaCountPhrase -Count $ctx.TeamsMeetingsOrganized -Singular 'meeting') -- review whether Premium's advanced webinar branding is needed.$tpPotential"
                    # Savings stay 0: the user IS organizing meetings, so Teams Premium may be
                    # in legitimate use -- claiming the full annual cost would inflate the
                    # savings column for a Review-confidence finding.
                    $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                    $results.Add($rec)
                }
            }
        }

        # -- Security Copilot (SOC analyst tool - metered, not per-user productivity) --
        if ($hasCopilotSecurity) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'COPILOT_SECURITY'; $rec.Category = 'Copilot Adoption'
            $rec.Text = "Microsoft Security Copilot assigned. Security Copilot is a SOC/security analyst tool billed by Security Compute Units. Review whether this user actively uses Defender/Sentinel investigations."
            # Packaging 2026: M365 E5 includes Security Copilot from August 2026. The
            # standalone stays SCU-metered (consumption billing, not a per-user price),
            # so this remains an informational note -- never a savings claim, and the
            # standalone is deliberately NOT in SPE_E5's suiteIncludes (070 would
            # otherwise auto-claim it at High confidence).
            # Single canonical M365 E5-family list shared with 232-EntraSuiteOverlap and
            # (as the M365-E5 subset of its own broader list) 230-DefenderOverlap --
            # CodeRabbit PR23 caught the prior hand-duplicated 7-entry list silently
            # missing the EEA/calling-minutes/no-audio-conf variants.
            $m365E5Suites = if ($tenant.SkuData -and $tenant.SkuData.ContainsKey('M365E5FamilySkus')) { $tenant.SkuData.M365E5FamilySkus } else {
                @('SPE_E5', 'MICROSOFT365_E5', 'SPE_E5_NOPSTNCONF', 'SPE_E5_CALLINGMINUTES',
                  'Microsoft_365_E5_(no_Teams)', 'O365_w/o_Teams_Bundle_M5', 'DEVELOPERPACK_E5',
                  'Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes',
                  'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing',
                  'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing_(500_seats_min)_HUB',
                  'Microsoft_365_E5_without_Audio_Conferencing')
            }
            if (@($ctx.SkuList | Where-Object { $_ -in $m365E5Suites }).Count -gt 0) {
                $rec.Text += " Note: from August 2026, Microsoft 365 E5 includes Security Copilot -- review whether the standalone Security Copilot assignment is still needed alongside this user's E5."
            }
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $results.Add($rec)
        }

        # -- Copilot Studio (admin/developer tool - NOT end-user productivity) --
        if ($hasCopilotStudio -and -not ($hasCopilotProd -or $hasCopilotBusiness)) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'COPILOT_STUDIO'; $rec.Category = 'Copilot Adoption'
            # A failed sign-in collection leaves LastSignIn empty for every account, so "no sign-in" needs the data to be loaded.
            # It also needs no other sign of use: an account behind a service signs in non-interactively only.
            $studioSeen = @(
                if ($ctx.LastNonInteractiveSignIn) { "a non-interactive sign-in on $($ctx.LastNonInteractiveSignIn)" }
                if ($ctx.HasAnyActivity) { 'workload activity' }
            ) -join ' and '
            if (-not $ctx.SignInDataLoaded) {
                $rec.Text = "Copilot Studio license assigned. Sign-in data was not available this run, so whether the license is used could not be checked. Studio is an admin/developer tool for building chatbots; productivity metrics do not apply. Monitor via Teams admin center."
                $rec.Confidence = 'Review'
            } elseif ($ctx.LastSignIn -eq "" -and $studioSeen) {
                $rec.Text = "Copilot Studio license assigned. No interactive sign-in is on record, but the audit recorded $studioSeen. Review whether the license is actively used."
                $rec.Confidence = 'Review'
            } elseif ($ctx.LastSignIn -eq "") {
                $rec.Text = "Copilot Studio license assigned but no sign-in activity detected. Review whether the license is actively used, or consider reallocating."
                $rec.Confidence = 'Medium'
            } else {
                $rec.Text = "Copilot Studio license assigned. Studio is an admin/developer tool for building chatbots; productivity metrics do not apply. Monitor via Teams admin center."
                $rec.Confidence = 'Review'
            }
            $rec.Savings = 0; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
