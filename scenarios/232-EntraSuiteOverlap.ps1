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

        # Detect Entra-related SKUs
        $hasEntraSuite = @($ctx.SkuList | Where-Object { $_ -eq 'ENTRA_SUITE' }).Count -gt 0
        $hasEntraGov = @($ctx.SkuList | Where-Object { $_ -eq 'ENTRA_ID_GOVERNANCE' }).Count -gt 0
        $hasEntraP2 = @($ctx.SkuList | Where-Object { $_ -eq 'AAD_PREMIUM_P2' }).Count -gt 0
        $hasIntuneSuite = @($ctx.SkuList | Where-Object { $_ -match '^INTUNE_SUITE' }).Count -gt 0

        # Check 1: Entra Governance + Entra Suite = redundant (Suite includes Governance)
        if ($hasEntraSuite -and $hasEntraGov) {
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

        # Check 2: Entra P2 + Governance without Suite -> consolidate into Suite
        if ($hasEntraP2 -and $hasEntraGov -and -not $hasEntraSuite) {
            $p2Price = Get-SkuMonthlyPrice "AAD_PREMIUM_P2"
            $govPrice = Get-SkuMonthlyPrice "ENTRA_ID_GOVERNANCE"
            $suitePrice = Get-SkuMonthlyPrice "ENTRA_SUITE"
            $combinedCost = $p2Price + $govPrice
            if ($suitePrice -gt 0 -and $combinedCost -ge $suitePrice) {
                $savings = [math]::Round(($combinedCost - $suitePrice) * 12, 2)
                $rec = [Recommendation]::new()
                $rec.Tag = 'ENTRA_BUNDLE'
                $rec.Text = "Entra ID P2 ($([char]0x20AC)$($p2Price.ToString('N2'))/mo) + Entra ID Governance ($([char]0x20AC)$($govPrice.ToString('N2'))/mo) = $([char]0x20AC)$($combinedCost.ToString('N2'))/mo. Consolidating into Entra Suite ($([char]0x20AC)$($suitePrice.ToString('N2'))/mo) -- which includes both plus Entra Internet Access and Private Access -- is an option. Potential savings: $([char]0x20AC)$($savings.ToString('N2'))/yr."
                $rec.Savings = $savings; $rec.Confidence = 'High'; $rec.Tier = 2
                $results.Add($rec)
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
