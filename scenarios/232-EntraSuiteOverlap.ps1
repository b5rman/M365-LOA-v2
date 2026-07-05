# 232-EntraSuiteOverlap.ps1 - Entra Suite / Intune Suite / Governance overlap detection
# Source: M365-LOA.ps1 lines 5606-5648
# Detects: standalone Entra Governance redundant with Entra Suite,
#          Entra P2+Governance -> Entra Suite consolidation, Intune Suite overlap
@{
    Tag = 'ENTRA_SUITE_OVERLAP'; Category = 'Entra Suite Overlap'; Tier = 2; Confidence = 'High'; Priority = 232
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer to 010 when it claimed this account for license removal (not SHARED_MAILBOX_HOLD).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Defer to 050-NoActivity (Priority 50): a user already flagged for FULL license
        # removal (zero workload activity) must not also get a partial overlap-removal rec.
        if ($priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC')) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # Detect Entra-related SKUs. Real Graph skuPartNumbers are the long-form
        # 'Microsoft_Entra_Suite' / 'Microsoft_Entra_ID_Governance' / 'Microsoft_Intune_Suite'
        # (see M365SkuData.json friendlyNames + suiteIncludes); the short-form 'ENTRA_SUITE' /
        # 'ENTRA_ID_GOVERNANCE' / 'INTUNE_SUITE' tokens are the internal keys those long-form
        # SKUs expand into via suiteIncludes, surfaced on ctx.EffectiveSkuSet by UserContext.
        # Check both EffectiveSkuSet (post-suite-expansion) and raw SkuList (covers either the
        # short-form appearing directly, or EffectiveSkuSet not being populated) so this fires
        # on live tenant data instead of only on invented literals.
        $hasEntraSuite = ($ctx.EffectiveSkuSet -and $ctx.EffectiveSkuSet.Contains('ENTRA_SUITE')) -or
            @($ctx.SkuList | Where-Object { $_ -in @('ENTRA_SUITE', 'Microsoft_Entra_Suite') }).Count -gt 0
        $hasEntraGov = ($ctx.EffectiveSkuSet -and $ctx.EffectiveSkuSet.Contains('ENTRA_ID_GOVERNANCE')) -or
            @($ctx.SkuList | Where-Object { $_ -in @('ENTRA_ID_GOVERNANCE', 'Microsoft_Entra_ID_Governance') }).Count -gt 0
        # Standalone-only variant for Check 1: EffectiveSkuSet already contains ENTRA_ID_GOVERNANCE
        # for Suite holders via suiteIncludes expansion (Suite -> AAD_PREMIUM, AAD_PREMIUM_P2,
        # ENTRA_ID_GOVERNANCE, ENTRA_ID_GOVERNANCE_P2 -- see M365SkuData.json), so $hasEntraGov
        # above is true for a user who only ever bought Suite. Check 1 flags a redundant DUAL
        # purchase, so it must look only at the raw SkuList, not the suite-expanded set.
        $hasStandaloneEntraGov = @($ctx.SkuList | Where-Object { $_ -in @('ENTRA_ID_GOVERNANCE', 'Microsoft_Entra_ID_Governance') }).Count -gt 0
        $hasEntraP2 = @($ctx.SkuList | Where-Object { $_ -eq 'AAD_PREMIUM_P2' }).Count -gt 0
        $hasIntuneSuite = ($ctx.EffectiveSkuSet -and $ctx.EffectiveSkuSet.Contains('INTUNE_SUITE')) -or
            @($ctx.SkuList | Where-Object { $_ -in @('INTUNE_SUITE', 'Microsoft_Intune_Suite') -or $_ -match '^INTUNE_SUITE' }).Count -gt 0

        # Check 1: Entra Governance + Entra Suite = redundant (Suite includes Governance)
        if ($hasEntraSuite -and $hasStandaloneEntraGov) {
            $govPrice = [math]::Round((Get-SkuMonthlyPrice "ENTRA_ID_GOVERNANCE") * 12, 2)
            # Price guard scoped to this check only -- checks 2 and 3 below must still run
            if ($govPrice -gt 0) {
                $rec = [Recommendation]::new()
                $rec.Tag = 'ENTRA_SUITE_OVERLAP'
                $rec.Text = "User has both Entra Suite and standalone Entra ID Governance. Entra Suite natively includes Governance -- the standalone license is redundant. Annual overlap cost: $([char]0x20AC)$($govPrice.ToString('N2'))"
                $rec.Savings = $govPrice; $rec.Confidence = 'High'; $rec.Tier = 2
                $results.Add($rec)
            }
        }

        # Check 2: Entra P2 + Governance without Suite -> consolidate.
        # Microsoft Entra Suite requires a Microsoft Entra ID P1 subscription as its base
        # (docs: /office365/servicedescriptions/azure-active-directory#microsoft-entra-suite,
        # /entra/fundamentals/licensing#microsoft-entra-licensing-options). Standalone
        # AAD_PREMIUM_P2 already carries the P1 service plan (P2 is a superset of P1), so if
        # the user's ONLY P1-or-higher source is that P2 SKU, swapping it for standalone
        # Entra Suite would drop the tenant's required P1 base for this user. Guard: check
        # whether any OTHER SkuList entry besides AAD_PREMIUM_P2 already provides Entra ID
        # P1 or P2 (E3, Business Premium, EMS, etc.) before recommending the bare Suite swap.
        # Single-claimant: 230-DefenderOverlap (Priority 230) claims the standalone P2's
        # full cost when a held suite already bundles Entra P2 (FlaggedSkus names it).
        # The consolidation rec below would claim overlapping euros AND give
        # contradictory advice (buy Entra Suite vs remove the redundant P2).
        if ($hasEntraP2 -and $hasEntraGov -and -not $hasEntraSuite -and
            -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DEFENDER_OVERLAP') -Sku 'AAD_PREMIUM_P2')) {
            $otherP1Skus = @($ctx.SkuList | Where-Object {
                $_ -ne 'AAD_PREMIUM_P2' -and (Get-PlanCapabilities $_) -and
                (Get-PlanCapabilities $_).EntraIdTier -in @('P1', 'P2')
            })
            $hasOtherP1Source = $otherP1Skus.Count -gt 0

            $p2Price = Get-SkuMonthlyPrice "AAD_PREMIUM_P2"
            $govPrice = Get-SkuMonthlyPrice "ENTRA_ID_GOVERNANCE"
            $combinedCost = $p2Price + $govPrice

            if ($hasOtherP1Source) {
                # P1 base is covered elsewhere -- the bare Suite consolidation is safe.
                $suitePrice = Get-SkuMonthlyPrice "ENTRA_SUITE"
                if ($suitePrice -gt 0 -and $combinedCost -gt $suitePrice) {
                    $savings = [math]::Round(($combinedCost - $suitePrice) * 12, 2)
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'ENTRA_BUNDLE'
                    $rec.Text = "Entra ID P2 ($([char]0x20AC)$($p2Price.ToString('N2'))/mo) + Entra ID Governance ($([char]0x20AC)$($govPrice.ToString('N2'))/mo) = $([char]0x20AC)$($combinedCost.ToString('N2'))/mo. Consolidating into Entra Suite ($([char]0x20AC)$($suitePrice.ToString('N2'))/mo) -- which includes both plus Entra Internet Access and Private Access -- is an option. Potential savings: $([char]0x20AC)$($savings.ToString('N2'))/yr."
                    $rec.Savings = $savings; $rec.Confidence = 'High'; $rec.Tier = 2
                    $results.Add($rec)
                }
            } else {
                # This standalone P2 is the user's only Entra ID P1 source. Entra Suite
                # requires a P1 base, so the documented correct product path is the
                # Suite Step-Up add-on for Entra ID P2 (keeps the underlying P2/P1 in
                # place and layers Suite features on top) rather than the bare Suite SKU.
                $stepUpPrice = Get-SkuMonthlyPrice "Microsoft_Entra_Suite_Step_Up_for_Microsoft_Entra_ID_P2"
                if ($stepUpPrice -gt 0 -and $combinedCost -gt $stepUpPrice) {
                    $savings = [math]::Round(($combinedCost - $stepUpPrice) * 12, 2)
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'ENTRA_BUNDLE'
                    $rec.Text = "Entra ID P2 ($([char]0x20AC)$($p2Price.ToString('N2'))/mo) + Entra ID Governance ($([char]0x20AC)$($govPrice.ToString('N2'))/mo) = $([char]0x20AC)$($combinedCost.ToString('N2'))/mo. This is the user's only Entra ID P1 source, and Microsoft Entra Suite requires a P1 base -- the Microsoft Entra Suite Step-Up add-on for Entra ID P2 ($([char]0x20AC)$($stepUpPrice.ToString('N2'))/mo) keeps the existing P2 in place and layers on Suite features (Internet Access, Private Access) without dropping the P1 prerequisite. Potential savings: $([char]0x20AC)$($savings.ToString('N2'))/yr."
                    $rec.Savings = $savings; $rec.Confidence = 'High'; $rec.Tier = 2
                    $results.Add($rec)
                } else {
                    # Step-Up pricing unavailable or offers no savings over standalone
                    # Governance -- surface the prerequisite as a Review note instead of
                    # silently dropping the finding or recommending an unpriced swap.
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'ENTRA_BUNDLE'
                    $rec.Text = "Entra ID P2 ($([char]0x20AC)$($p2Price.ToString('N2'))/mo) + Entra ID Governance ($([char]0x20AC)$($govPrice.ToString('N2'))/mo) = $([char]0x20AC)$($combinedCost.ToString('N2'))/mo. This is the user's only Entra ID P1 source, so Microsoft Entra Suite (which requires a P1 base) is not a direct swap -- consolidating via the Microsoft Entra Suite Step-Up add-on for Entra ID P2 may be worth reviewing with current Step-Up pricing before acting."
                    $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                    $results.Add($rec)
                }
            }
        }

        # Check 3: Intune Suite add-on overlap with E3/E5 (informational - rollout context)
        if ($hasIntuneSuite) {
            $hasE3orE5 = @($ctx.SkuList | Where-Object { $_ -match '^(SPE_E[35]|MICROSOFT365_E[35]|ENTERPRISEPACK|ENTERPRISEPREMIUM)' }).Count -gt 0
            if ($hasE3orE5) {
                $rec = [Recommendation]::new()
                $rec.Tag = 'INTUNE_SUITE_OVERLAP'
                $intSuitePrice = Get-SkuMonthlyPrice "INTUNE_SUITE"
                $intSuiteAnnual = [math]::Round($intSuitePrice * 12, 2)
                $rec.Text = "User has Intune Suite add-on ($([char]0x20AC)$($intSuitePrice.ToString('N2'))/mo, $([char]0x20AC)$($intSuiteAnnual.ToString('N2'))/yr) alongside an E3/E5 suite. The advanced capabilities (Endpoint Privilege Management, Remote Help, advanced analytics) may be worth reviewing for active use -- if unutilized, the add-on may be removable."
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                $results.Add($rec)
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
