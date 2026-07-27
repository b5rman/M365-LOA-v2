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
        if ($priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }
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
        $crossFamilyNote = "Note: Business and Enterprise licenses can coexist but require coordination - 300-seat Business cap, separate app deployment channels, and endpoint configuration alignment apply. Consult your Microsoft partner."

        # -- Frankenstein Frontline - F-series base + expensive add-ons exceeding suite cost --
        $fSeriesSkus = @("SPE_F1","DESKLESSPACK","M365_F1")
        $userFSku = $ctx.SkuList | Where-Object { $_ -in $fSeriesSkus } | Select-Object -First 1
        if ($userFSku) {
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
                $userAddOnSkus      = @($ctx.SkuList | Where-Object { $_ -ne $userFSku })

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
                            $rec.Text = "$fBaseName plus $([char]0x20AC)$($addOnCost.ToString('N2'))/mo in add-ons totals $([char]0x20AC)$($ctx.MonthlyCost.ToString('N2'))/mo. Excluding $uncoveredNames ($([char]0x20AC)$($uncoveredAddOnCost.ToString('N2'))/mo, not included in M365 E3), the remaining $([char]0x20AC)$($consolidatableCost.ToString('N2'))/mo still meets or exceeds M365 E3 ($([char]0x20AC)$($e3Price.ToString('N2'))/mo). Upgrading to E3 to eliminate F-series restrictions (2 GB storage cap, 10.9-inch mobile screen limit) and consolidate the E3-covered add-ons into 1 SKU with full desktop apps and 1 TB OneDrive is an option -- $uncoveredNames would remain as separate add-on cost on top of E3."
                        } else {
                            $rec.Text = "$fBaseName plus $([char]0x20AC)$($addOnCost.ToString('N2'))/mo in add-ons totals $([char]0x20AC)$($ctx.MonthlyCost.ToString('N2'))/mo, which meets or exceeds M365 E3 ($([char]0x20AC)$($e3Price.ToString('N2'))/mo). Upgrading to E3 to eliminate F-series restrictions (2 GB storage cap, 10.9-inch mobile screen limit) and consolidate into 1 SKU with full desktop apps and 1 TB OneDrive is an option."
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
                            $rec.Text = "$fBaseName plus $([char]0x20AC)$($addOnCost.ToString('N2'))/mo in add-ons totals $([char]0x20AC)$($ctx.MonthlyCost.ToString('N2'))/mo. Excluding $uncoveredNames ($([char]0x20AC)$($uncoveredAddOnCost.ToString('N2'))/mo, not included in Business Premium), the remaining $([char]0x20AC)$($consolidatableCost.ToString('N2'))/mo still exceeds Business Premium ($([char]0x20AC)$($bizPremPrice.ToString('N2'))/mo). Upgrading to Business Premium to unlock full desktop apps and 1 TB storage may be worth considering -- $uncoveredNames would remain as separate add-on cost on top of Business Premium. Note: Business SKUs are limited to 300-seat tenants. $crossFamilyNote"
                        } else {
                            $rec.Text = "$fBaseName plus $([char]0x20AC)$($addOnCost.ToString('N2'))/mo in add-ons totals $([char]0x20AC)$($ctx.MonthlyCost.ToString('N2'))/mo, which exceeds Business Premium ($([char]0x20AC)$($bizPremPrice.ToString('N2'))/mo). Upgrading to Business Premium to unlock full desktop apps and 1 TB storage may be worth considering. Note: Business SKUs are limited to 300-seat tenants. $crossFamilyNote"
                        }
                        $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
                        $results.Add($rec)
                    }
                }
            }
        }

        # -- Business Premium Inversion (Standard + Security/Compliance Add-ons) --
        $bizStdSkus = @("M365_BUSINESS_STANDARD","MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS",
                        "Microsoft_365_Business_Standard_EEA_(no_Teams)","Office_365_w/o_Teams_Bundle_Business_Standard",
                        "O365_BUSINESS_PREMIUM")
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
                $spbComponentsB = if ($suiteIncludesB.ContainsKey('SPB')) { $suiteIncludesB['SPB'] } else { , @() }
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
                $bpInvPrice = Get-SkuMonthlyPrice "SPB"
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
                if ($totalAlaCartePrice -gt $bpInvPrice -and $bpInvPrice -gt 0) {
                    $bpInvSavings = [math]::Round(($totalAlaCartePrice - $bpInvPrice) * 12, 2)
                    $addonNames = ($coveredBizAddons | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ' + '
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'BIZ_PREMIUM_INVERSION'
                    if ($uncoveredBizAddons.Count -gt 0) {
                        [decimal]$uncoveredTotal = 0
                        foreach ($u in $uncoveredBizAddons) { $uncoveredTotal += Get-SkuMonthlyPrice $u }
                        $uncoveredTotal = [math]::Round($uncoveredTotal, 2)
                        $uncoveredNames = ($uncoveredBizAddons | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ' + '
                        $rec.Text = "Business Standard ($([char]0x20AC)$($stdPrice.ToString('N2'))/mo) + $addonNames = $([char]0x20AC)$($totalAlaCartePrice.ToString('N2'))/mo of Business-Premium-covered licensing. M365 Business Premium ($([char]0x20AC)$($bpInvPrice.ToString('N2'))/mo) natively includes Intune and Entra ID P1 -- consolidating those may be worth considering. Note: the higher-tier E5-grade $uncoveredNames ($([char]0x20AC)$($uncoveredTotal.ToString('N2'))/mo) is a separate product NOT included in Business Premium and would remain as an add-on cost on top of it. Potential savings on the covered portion: $([char]0x20AC)$(([math]::Round($totalAlaCartePrice - $bpInvPrice, 2)).ToString('N2'))/mo ($([char]0x20AC)$($bpInvSavings.ToString('N2'))/yr).$downgradeForkNote$securityForkNote"
                    } else {
                        $rec.Text = "Business Standard ($([char]0x20AC)$($stdPrice.ToString('N2'))/mo) + $addonNames = $([char]0x20AC)$($totalAlaCartePrice.ToString('N2'))/mo. M365 Business Premium ($([char]0x20AC)$($bpInvPrice.ToString('N2'))/mo) natively includes Intune, Entra ID P1 and Defender for Business -- consolidating may be worth considering. Potential savings: $([char]0x20AC)$(([math]::Round($totalAlaCartePrice - $bpInvPrice, 2)).ToString('N2'))/mo ($([char]0x20AC)$($bpInvSavings.ToString('N2'))/yr).$downgradeForkNote$securityForkNote"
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
                    $bizDowngradeClaimed = $priorResults.ContainsKey('BIZ_DOWNGRADE') -and
                        (@($priorResults['BIZ_DOWNGRADE'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)
                    $rec.Savings = if ($bizDowngradeClaimed) { 0 } else { $bpInvSavings }
                    # Confidence follows the same fork (cubic, PR #128). Normally this repo
                    # treats Confidence as EVIDENCE STRENGTH, not amount -- so a note that
                    # merely adds context must NOT demote. This case is different in kind: the
                    # finding's own APPLICABILITY becomes conditional, since the card states
                    # the comparison no longer holds if the Basic downgrade route is taken. A
                    # High chip beside a EUR 0 figure and an "if that route is chosen instead"
                    # sentence reads as three things disagreeing; Review says "read this
                    # alongside the other card", which is exactly the intent. High is retained
                    # whenever this consolidation IS the active savings route.
                    $rec.Confidence = if ($bizDowngradeClaimed) { 'Review' } else { 'High' }
                    $rec.Tier = 2
                    $results.Add($rec)
                }
            }
        }

        # -- Business Basic + Apps for Business -> Business Standard --
        $bizBasicSkus = @("O365_BUSINESS_ESSENTIALS","SMB_BUSINESS_ESSENTIALS","M365_BUSINESS_BASIC")
        $bizAppsSkus = @("O365_BUSINESS","SMB_BUSINESS")
        $hasBizBasic = @($ctx.SkuList | Where-Object { $_ -in $bizBasicSkus }).Count -gt 0
        $hasBizApps = @($ctx.SkuList | Where-Object { $_ -in $bizAppsSkus }).Count -gt 0
        if ($hasBizBasic -and $hasBizApps) {
            $basicSku = ($ctx.SkuList | Where-Object { $_ -in $bizBasicSkus } | Select-Object -First 1)
            $appsSku = ($ctx.SkuList | Where-Object { $_ -in $bizAppsSkus } | Select-Object -First 1)
            $basicPrice = Get-SkuMonthlyPrice $basicSku
            $appsPrice = Get-SkuMonthlyPrice $appsSku
            $combinedBI = $basicPrice + $appsPrice
            # M365_BUSINESS_STANDARD is the current Business Standard partnumber;
            # O365_BUSINESS_PREMIUM is the prepaid-legacy alias kept as fallback.
            $bizStdPrBI = Get-SkuMonthlyPrice "M365_BUSINESS_STANDARD"
            if ($bizStdPrBI -le 0) { $bizStdPrBI = Get-SkuMonthlyPrice "O365_BUSINESS_PREMIUM" }
            if ($bizStdPrBI -gt 0 -and $combinedBI -gt $bizStdPrBI) {
                $savingsBI = [math]::Round($combinedBI - $bizStdPrBI, 2)
                $annSavingsBI = [math]::Round($savingsBI * 12, 2)
                $rec = [Recommendation]::new()
                $rec.Tag = 'FRANKENSTEIN_BUNDLE'
                $rec.Text = "Basic + Apps = $([char]0x20AC)$($combinedBI.ToString('N2'))/mo combined. Business Standard ($([char]0x20AC)$($bizStdPrBI.ToString('N2'))/mo) includes both at a lower price. Potential annual savings: $([char]0x20AC)$($annSavingsBI.ToString('N2'))/yr. Note: Business SKUs limited to 300 seats."
                $rec.Savings = $annSavingsBI; $rec.Confidence = 'High'; $rec.Tier = 2
                $results.Add($rec)
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
