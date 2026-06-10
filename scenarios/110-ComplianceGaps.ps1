# 110-ComplianceGaps.ps1 - CA/MDO/PIM licensing compliance gaps
# Source: M365-LOA.ps1 lines 4486-4535
@{
    Tag = 'COMPLIANCE_GAP'; Category = 'Compliance Gap'; Tier = 3; Confidence = 'High'; Priority = 110
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if ($ctx.IsRoomOrEquipment) { return $null }
        if ($ctx.IsPhoneResource) { return $null }
        # Skip disabled licensed accounts (handled by 010-DisabledAccount); keep unlicensed
        # users because CA/MDO policy coverage on unlicensed users is a compliance gap
        if (-not $ctx.IsAccountEnabled -and $ctx.IsLicensed) { return $null }
        # Device-managed kiosk accounts: 040-Dormant's DEVICE_ACCOUNT already speaks to
        # the policy-scope situation in its rec text. The right remediation for a kiosk
        # in CA/MDO scope is to exclude it from the policy, not purchase P1/MDO add-ons,
        # so suppressing the compliance-cost charge here removes a misleading line item.
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }

        # Unlicensed regular users still get assessed for compliance gaps — the customer
        # needs to know if an unlicensed user is in CA/MDO/PIM scope (informational, savings=0)
        # Unlicensed shared mailboxes get a distinct category so customers see the mailbox context
        $categoryOverride = if ($ctx.IsSharedMailbox -and -not $ctx.IsLicensed) { 'Shared Mailbox Compliance' } else { $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $hasEntraP1 = ($ctx.EffectiveSkuSet.Contains("AAD_PREMIUM") -or $ctx.EffectiveSkuSet.Contains("AAD_PREMIUM_P2"))
        $hasEntraP2 = ($ctx.EffectiveSkuSet.Contains("AAD_PREMIUM_P2") -or $ctx.EffectiveSkuSet.Contains("ENTRA_ID_GOVERNANCE") -or $ctx.EffectiveSkuSet.Contains("ENTRA_SUITE"))
        $hasDefenderForO365 = ($ctx.EffectiveSkuSet.Contains("ATP_ENTERPRISE") -or $ctx.EffectiveSkuSet.Contains("THREAT_INTELLIGENCE") -or $ctx.EffectiveSkuSet.Contains("MDO_P1_FLW") -or $ctx.EffectiveSkuSet.Contains("MDO_P2_FLW"))

        # PIM without P2
        if (($ctx.PimEligibleRoles -or $ctx.PimActiveRoles) -and -not $hasEntraP2) {
            $p2Cost = Get-SkuMonthlyPrice "AAD_PREMIUM_P2"
            $p2Annual = [math]::Round($p2Cost * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'PIM_COMPLIANCE'; $rec.Category = if ($categoryOverride) { $categoryOverride } else { 'Compliance Gap' }
            $pimEligCount = @($ctx.PimEligibleRoles -split ',' | Where-Object { $_.Trim() }).Count
            $pimActCount = @($ctx.PimActiveRoles -split ',' | Where-Object { $_.Trim() }).Count
            $pimDetail = if ($pimEligCount -gt 0 -and $pimActCount -gt 0) { "eligible for $pimEligCount role(s), $pimActCount active" }
                         elseif ($pimEligCount -gt 0) { "eligible for $pimEligCount role(s)" }
                         else { "$pimActCount active role(s)" }
            $rec.Text = "PIM role assignments detected ($pimDetail) but has no Entra ID P2 entitlement. Entra ID P2 is required for PIM (standalone: $([char]0x20AC)$($p2Cost.ToString('N2'))/mo, $([char]0x20AC)$($p2Annual.ToString('N2'))/yr, or included in M365 E5). Review whether assigning Entra ID P2 or removing the PIM-eligible role assignment is the appropriate action -- P2 is a superset of P1 and also covers Conditional Access requirements."
            $rec.ComplianceCost = $p2Annual; $rec.Confidence = 'High'; $rec.Tier = 3
            $results.Add($rec)
        }

        # C2: Risk-based CA without P2 (Identity Protection requires P2)
        # Only fire for scoped risk policies (not tenant-wide) to avoid noise
        if ($ctx.MatchedScopedRiskPolicy -and $ctx.RiskPolicies -and -not $hasEntraP2) {
            # Skip if PIM already recommends P2 (would be redundant)
            $pimAlreadyNeedsP2 = (($ctx.PimEligibleRoles -or $ctx.PimActiveRoles) -and -not $hasEntraP2)
            if (-not $pimAlreadyNeedsP2) {
                $p2Cost = Get-SkuMonthlyPrice "AAD_PREMIUM_P2"
                $p2Annual = [math]::Round($p2Cost * 12, 2)
                $rec = [Recommendation]::new()
                $rec.Tag = 'RISK_CA_COMPLIANCE'; $rec.Category = if ($categoryOverride) { $categoryOverride } else { 'Compliance Gap' }
                $rec.Text = "User is targeted by a risk-based Conditional Access policy ($($ctx.RiskPolicies)) but has no Entra ID P2 entitlement. Identity Protection features require Entra ID P2 (standalone: $([char]0x20AC)$($p2Cost.ToString('N2'))/mo, $([char]0x20AC)$($p2Annual.ToString('N2'))/yr, or included in M365 E5). Review whether assigning Entra ID P2 or excluding this user from the risk-based CA policy is the appropriate action."
                $rec.ComplianceCost = $p2Annual; $rec.Confidence = 'High'; $rec.Tier = 3
                $results.Add($rec)
            }
        }

        # CA gap (P1) + MDO gap
        $b2bGuestsCovered = if ($tenant -and $tenant.ContainsKey('B2bGuestsCovered')) { $tenant.B2bGuestsCovered } else { $false }
        $guestCoveredByRatio = ($ctx.IsGuest -and $b2bGuestsCovered)
        $pimAlreadyNeedsP2 = (($ctx.PimEligibleRoles -or $ctx.PimActiveRoles) -and -not $hasEntraP2)
        # P2 is a superset of P1 -- if RISK_CA_COMPLIANCE recommends P2, the customer
        # gets CA coverage for free. Charging P1 again on top is double-counting.
        $riskCaAlreadyNeedsP2 = ($ctx.MatchedScopedRiskPolicy -and $ctx.RiskPolicies -and -not $hasEntraP2 -and -not $pimAlreadyNeedsP2)
        $_hasCaGap = ($ctx.CaPolicies -and -not $hasEntraP1 -and -not $guestCoveredByRatio -and -not $pimAlreadyNeedsP2 -and -not $riskCaAlreadyNeedsP2)

        # C3: Suppress MDO gap when shared mailbox scenarios (010/020) already handled MDO guidance
        $sharedMbxMdoHandled = ($ctx.IsSharedMailbox -and (
            $priorResults.ContainsKey('DISABLED_ACCOUNT') -or
            $priorResults.ContainsKey('SHARED_MAILBOX') -or
            $priorResults.ContainsKey('SHARED_MAILBOX_HOLD') -or
            $priorResults.ContainsKey('DISABLED_SHARED_MAILBOX')))
        # B2B guests don't have a home-tenant mailbox; the DomainScope:*.onmicrosoft.com
        # fallback in MdoPolicyCoverage matches their synthetic #ext#@onmicrosoft.com UPN
        # but represents nothing to protect. Exclude guests from MDO-gap assessment.
        $_hasMdoGap = ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoPolicyCoverage -and -not $hasDefenderForO365 -and $ctx.MdoSharedDomainOk -and -not $sharedMbxMdoHandled -and -not $ctx.IsGuest)

        if ($_hasCaGap -and $_hasMdoGap) {
            $p1Cost = Get-SkuMonthlyPrice "AAD_PREMIUM"; $p1Annual = [math]::Round($p1Cost * 12, 2)
            $mdoP1Cost = Get-SkuMonthlyPrice "ATP_ENTERPRISE"; $mdoP1Annual = [math]::Round($mdoP1Cost * 12, 2)
            $combinedAnnual = [math]::Round($p1Annual + $mdoP1Annual, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'CA_MDO_COMBINED'; $rec.Category = if ($categoryOverride) { $categoryOverride } else { 'Compliance Gap' }
            $caCount = @($ctx.CaPolicies -split ';\s*' | Where-Object { $_ }).Count
            $mdoCount = @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_ }).Count
            $rec.Text = "User is targeted by $caCount Conditional Access and $mdoCount Defender for Office 365 policies but has no Entra ID P1 or MDO P1 entitlement. Entra ID P1 ($([char]0x20AC)$($p1Cost.ToString('N2'))/mo) and MDO P1 ($([char]0x20AC)$($mdoP1Cost.ToString('N2'))/mo) are required -- combined compliance cost: $([char]0x20AC)$($combinedAnnual.ToString('N2'))/yr. Review whether assigning the required licenses or excluding this user from policy scope is the appropriate action.$($ctx.MdoUpnNote)"
            $rec.ComplianceCost = $combinedAnnual; $rec.Confidence = 'High'; $rec.Tier = 3
            $results.Add($rec)
        } elseif ($_hasCaGap) {
            $p1Cost = Get-SkuMonthlyPrice "AAD_PREMIUM"; $p1Annual = [math]::Round($p1Cost * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'CA_COMPLIANCE'; $rec.Category = if ($categoryOverride) { $categoryOverride } else { 'Compliance Gap' }
            $caCount = @($ctx.CaPolicies -split ';\s*' | Where-Object { $_ }).Count
            $rec.Text = "User is targeted by $caCount Conditional Access $(if ($caCount -eq 1) { 'policy' } else { 'policies' }) but has no Entra ID P1 entitlement. Conditional Access requires Entra ID P1 ($([char]0x20AC)$($p1Cost.ToString('N2'))/mo, $([char]0x20AC)$($p1Annual.ToString('N2'))/yr). Review whether assigning Entra ID P1 or excluding this user from the CA policies is the appropriate action."
            $rec.ComplianceCost = $p1Annual; $rec.Confidence = 'High'; $rec.Tier = 3
            $results.Add($rec)
        } elseif ($_hasMdoGap) {
            $mdoP1Cost = Get-SkuMonthlyPrice "ATP_ENTERPRISE"; $mdoP1Annual = [math]::Round($mdoP1Cost * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'MDO_COMPLIANCE'; $rec.Category = if ($categoryOverride) { $categoryOverride } else { 'Compliance Gap' }
            $mdoCount = @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_ }).Count
            $rec.Text = "Mailbox is covered by $mdoCount Defender for Office 365 $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' }) but has no MDO P1 entitlement. MDO P1 is required ($([char]0x20AC)$($mdoP1Cost.ToString('N2'))/mo, $([char]0x20AC)$($mdoP1Annual.ToString('N2'))/yr) -- note that M365 E3/E5/Business Premium already include MDO P1. Review whether assigning MDO P1 or excluding this mailbox from policy scope is the appropriate action.$($ctx.MdoUpnNote)"
            $rec.ComplianceCost = $mdoP1Annual; $rec.Confidence = 'High'; $rec.Tier = 3
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }

        # B1: For unlicensed users, the realistic remediation is to exclude them from
        # the policy scope, not buy them P1/MDO P1 add-ons. Zero out the ComplianceCost
        # AND replace the cost-bearing rec text with an exclusion-focused framing so
        # the column and the narrative agree. Otherwise the report shows EUR 0 in
        # the column but quotes an annual compliance cost in the text.
        if (-not $ctx.IsLicensed) {
            foreach ($r in $results) {
                $r.ComplianceCost = 0
                $caCount  = if ($ctx.CaPolicies)        { @($ctx.CaPolicies        -split ';\s*' | Where-Object { $_.Trim() }).Count } else { 0 }
                $mdoCount = if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoPolicyCoverage) {
                    @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_ -and $_ -ne 'BuiltInProtection' }).Count
                } else { 0 }
                $parts = @()
                if ($caCount  -gt 0) { $parts += "$caCount Conditional Access $(if ($caCount  -eq 1) { 'policy' } else { 'policies' })" }
                if ($mdoCount -gt 0) { $parts += "$mdoCount Defender for Office 365 $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })" }
                $scopeStr = $parts -join ' and '
                $r.Text = "Account is unlicensed but is in scope of $scopeStr. Because the account carries no licenses to enforce policies on, the realistic remediation is to exclude it from the policy scope rather than purchase Entra ID P1 / MDO P1 add-ons.$($ctx.MdoUpnNote)"
            }
        }

        return $results.ToArray()
    }
}
