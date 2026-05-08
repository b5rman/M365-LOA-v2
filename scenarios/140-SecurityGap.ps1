# 140-SecurityGap.ps1 - Security & Compliance coverage gaps and upsells
# Source: M365-LOA.ps1 lines 5505-5635
@{
    Tag = 'SECURITY_GAP'; Category = 'Security Gap'; Tier = 3; Confidence = 'Review'; Priority = 140
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if (-not $ctx.Capabilities) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }
        # Kiosk-shape accounts (covered by 028-DeviceAccount) are not productivity
        # users; Defender-stack gap analysis does not apply.
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $userCaps = $ctx.Capabilities
        $businessNoSecurity = $tenant.SkuData.BusinessNoSecurity
        $businessPremiumSkus = $tenant.SkuData.BusinessPremiumSkus

        $onBusinessNoSec = @($ctx.SkuList | Where-Object { $_ -in $businessNoSecurity }).Count -gt 0
        $onBusinessPrem  = @($ctx.SkuList | Where-Object { $_ -in $businessPremiumSkus }).Count -gt 0

        $hasFullDefenderStack = ($userCaps.MdoP2 -and $userCaps.MdeP2OrBusiness -and $userCaps.Mdi -and $userCaps.MdcApps)
        $hasAnyDefenderCap = ($userCaps.MdoP1 -or $userCaps.MdoP2 -or $userCaps.MdeP1 -or $userCaps.MdeP2OrBusiness)
        $hasFlwDefender = @($ctx.SkuList | Where-Object { $_ -in $tenant.SkuData.FlwDefenderSkus }).Count -gt 0

        if (-not $hasFullDefenderStack) {
            # No protection at all
            if ($onBusinessNoSec -and -not $hasAnyDefenderCap -and -not $onBusinessPrem -and -not $hasFlwDefender) {
                $bizSku = ($ctx.SkuList | Where-Object { $_ -in $businessNoSecurity } | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
                # Defender Suite for Business is an add-on to Microsoft 365 Business Premium ONLY.
                # Recommending it for Business Basic/Standard users is misleading -- those users
                # must first upgrade to Business Premium. List standalone Defender for Business
                # as the directly-attachable option, and surface the upgrade path explicitly.
                $rec = [Recommendation]::new()
                $rec.Tag = 'SECURITY_GAP'
                $rec.Text = "$bizSku includes no endpoint or email threat protection. Options: (1) upgrade to Microsoft 365 Business Premium (adds Defender for Business, MDO P1, Intune, Entra ID P1), or (2) add standalone Defender for Business. Note: the Microsoft Defender Suite for Business Premium add-on (Entra P2, Defender for Identity, Endpoint P2, MDO P2, Cloud Apps) requires Business Premium as the base license, so option (1) is the prerequisite for that upgrade path."
                $rec.ComplianceCost = 0; $rec.Confidence = 'Review'; $rec.Tier = 3
                $results.Add($rec)
            }

            # Partial coverage
            if ($hasAnyDefenderCap) {
                $missingDef = @()
                if (-not $userCaps.MdoP2)          { $missingDef += "MDO P2" }
                if (-not $userCaps.MdeP2OrBusiness) { $missingDef += "Endpoint P2" }
                if (-not $userCaps.Mdi)             { $missingDef += "Identity" }
                if (-not $userCaps.MdcApps)          { $missingDef += "Cloud Apps" }
                if ($missingDef.Count -gt 0) {
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'DEFENDER_REVIEW'
                    $isE3orE5 = @($ctx.SkuList | Where-Object { $_ -match '^(SPE_E[35]|ENTERPRISEPACK|ENTERPRISEPREMIUM|MICROSOFT365_E[35])' }).Count -gt 0
                    # Detect standalone Defender / Entra P2 add-ons already stacked on the user.
                    # When present, the customer is deliberately layering security; the rec text
                    # should acknowledge that and frame the remaining gap as a consolidation
                    # decision, not a fresh upgrade.
                    $standaloneSecurityAddOns = @(
                        'MDATP_XPLAT', 'WIN_DEF_ATP', 'MDE_LITE',
                        'ATP_ENTERPRISE', 'THREAT_INTELLIGENCE',
                        'ATA',
                        'ADALLOM_STANDALONE', 'ADALLOM_O365',
                        'AAD_PREMIUM_P2',
                        'DEFENDER_SUITE_FLW', 'IDENTITY_THREAT_PROTECTION'
                    )
                    $hasStandaloneSecurity = @($ctx.SkuList | Where-Object { $_ -in $standaloneSecurityAddOns }).Count -gt 0
                    # Defender Suite for Business Premium add-on requires SPB (Microsoft 365
                    # Business Premium) as the base license. The wording must reflect that
                    # prerequisite -- recommending it to Business Basic/Standard or EXO Plan 1
                    # users is misleading.
                    $onBusinessPremise = ($onBusinessPrem -or $isE3orE5)
                    $upgradeNote = if ($isE3orE5) {
                        "Consider the Microsoft Defender Suite add-on or a full E5 upgrade if multiple add-ons are stacking up."
                    } elseif ($hasStandaloneSecurity -and $onBusinessPrem) {
                        "Standalone Defender add-ons already cover part of the stack -- consider whether the missing capabilities are worth adding, or consolidate via Defender Suite for Business Premium if multiple add-ons are stacking up."
                    } elseif ($hasStandaloneSecurity) {
                        "Standalone Defender add-ons already cover part of the stack -- consider whether the missing capabilities are worth adding. Note: the Microsoft Defender Suite for Business Premium add-on requires a Microsoft 365 Business Premium base license; if consolidation matters more than the a-la-carte stack, that upgrade would be the prerequisite."
                    } elseif ($onBusinessPrem) {
                        "Defender Suite for Business Premium may be a good fit."
                    } else {
                        "Closing the gap typically requires either Microsoft 365 E3+ (with the Microsoft Defender Suite add-on) or Microsoft 365 Business Premium (with the Defender Suite for Business Premium add-on)."
                    }
                    $rec.Text = "Partial Defender coverage. Missing: $($missingDef -join ', '). $upgradeNote"
                    $rec.ComplianceCost = 0; $rec.Confidence = 'Review'; $rec.Tier = 3
                    $results.Add($rec)
                }
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
