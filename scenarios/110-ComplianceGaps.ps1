# 110-ComplianceGaps.ps1 — CA/MDO/PIM licensing compliance gaps
# Source: M365-LOA.ps1 lines 4486-4535
@{
    Tag = 'COMPLIANCE_GAP'; Category = 'Compliance Gap'; Tier = 3; Confidence = 'High'; Priority = 110
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if ($ctx.IsRoomOrEquipment) { return $null }
        if ($ctx.IsPhoneResource) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $hasEntraP1 = ($ctx.EffectiveSkuSet.Contains("AAD_PREMIUM") -or $ctx.EffectiveSkuSet.Contains("AAD_PREMIUM_P2"))
        $hasEntraP2 = ($ctx.EffectiveSkuSet.Contains("AAD_PREMIUM_P2") -or $ctx.EffectiveSkuSet.Contains("ENTRA_ID_GOVERNANCE") -or $ctx.EffectiveSkuSet.Contains("ENTRA_SUITE"))
        $hasDefenderForO365 = ($ctx.EffectiveSkuSet.Contains("ATP_ENTERPRISE") -or $ctx.EffectiveSkuSet.Contains("THREAT_INTELLIGENCE") -or $ctx.EffectiveSkuSet.Contains("MDO_P1_FLW") -or $ctx.EffectiveSkuSet.Contains("MDO_P2_FLW"))

        # PIM without P2
        if (($ctx.PimEligibleRoles -or $ctx.PimActiveRoles) -and -not $hasEntraP2) {
            $p2Cost = Get-SkuMonthlyPrice "AAD_PREMIUM_P2"
            $p2Annual = [math]::Round($p2Cost * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'PIM_COMPLIANCE'; $rec.Category = 'Compliance Gap'
            $rec.Text = "LICENSING CHECK - PIM role assignments detected but no Entra ID P2 entitlement found. Entra ID P2 is required (standalone: $([char]0x20AC)$($p2Cost.ToString('N2'))/mo, $([char]0x20AC)$($p2Annual.ToString('N2'))/yr, or included in M365 E5)."
            $rec.ComplianceCost = $p2Annual; $rec.Confidence = 'High'; $rec.Tier = 3
            $results.Add($rec)
        }

        # CA gap (P1)
        $b2bGuestsCovered = if ($tenant -and $tenant.ContainsKey('B2bGuestsCovered')) { $tenant.B2bGuestsCovered } else { $false }
        $guestCoveredByRatio = ($ctx.IsGuest -and $b2bGuestsCovered)
        $pimAlreadyNeedsP2 = (($ctx.PimEligibleRoles -or $ctx.PimActiveRoles) -and -not $hasEntraP2)
        $_hasCaGap = ($ctx.CaPolicies -and -not $hasEntraP1 -and -not $guestCoveredByRatio -and -not $pimAlreadyNeedsP2)
        $_hasMdoGap = ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoPolicyCoverage -and -not $hasDefenderForO365 -and $ctx.MdoSharedDomainOk)

        if ($_hasCaGap -and $_hasMdoGap) {
            $p1Cost = Get-SkuMonthlyPrice "AAD_PREMIUM"; $p1Annual = [math]::Round($p1Cost * 12, 2)
            $mdoP1Cost = Get-SkuMonthlyPrice "ATP_ENTERPRISE"; $mdoP1Annual = [math]::Round($mdoP1Cost * 12, 2)
            $combinedAnnual = [math]::Round($p1Annual + $mdoP1Annual, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'CA_MDO_COMBINED'; $rec.Category = 'Compliance Gap'
            $rec.Text = "LICENSING CHECK - User is covered by Conditional Access and MDO policies but has no Entra ID P1 or MDO entitlement. To ensure compliance, consider adding Entra P1 + MDO P1 =$([char]0x20AC)$($combinedAnnual.ToString('N2'))/yr."
            $rec.ComplianceCost = $combinedAnnual; $rec.Confidence = 'High'; $rec.Tier = 3
            $results.Add($rec)
        } elseif ($_hasCaGap) {
            $p1Cost = Get-SkuMonthlyPrice "AAD_PREMIUM"; $p1Annual = [math]::Round($p1Cost * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'CA_COMPLIANCE'; $rec.Category = 'Compliance Gap'
            $rec.Text = "LICENSING CHECK - User is covered by Conditional Access policies but no Entra ID P1 entitlement found. CA requires P1 ($([char]0x20AC)$($p1Cost.ToString('N2'))/mo, $([char]0x20AC)$($p1Annual.ToString('N2'))/yr)."
            $rec.ComplianceCost = $p1Annual; $rec.Confidence = 'High'; $rec.Tier = 3
            $results.Add($rec)
        } elseif ($_hasMdoGap) {
            $mdoP1Cost = Get-SkuMonthlyPrice "ATP_ENTERPRISE"; $mdoP1Annual = [math]::Round($mdoP1Cost * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'MDO_COMPLIANCE'; $rec.Category = 'Compliance Gap'
            $rec.Text = "LICENSING CHECK - Mailbox is protected by MDO policies but no MDO license found. Consider adding MDO P1 ($([char]0x20AC)$($mdoP1Cost.ToString('N2'))/mo, $([char]0x20AC)$($mdoP1Annual.ToString('N2'))/yr).$($ctx.MdoUpnNote)"
            $rec.ComplianceCost = $mdoP1Annual; $rec.Confidence = 'High'; $rec.Tier = 3
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
