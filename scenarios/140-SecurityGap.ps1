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
                $rec = [Recommendation]::new()
                $rec.Tag = 'SECURITY_GAP'
                $rec.Text = "SECURITY GAP - $bizSku includes no endpoint or email threat protection. Options: (1) Consider upgrading to Business Premium (adds Defender for Business, MDO P1, Intune, Entra ID P1), (2) add standalone Defender for Business, or (3) add Microsoft Defender Suite for Business (Entra P2, Defender for Identity, Endpoint P2, MDO P2, Cloud Apps)."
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
                    $upgradeNote = if ($isE3orE5) { "Consider adding the Microsoft Defender Suite add-on or a full E5 upgrade if multiple add-ons are stacking up." } else { "Consider adding Microsoft Defender Suite for Business." }
                    $rec.Text = "DEFENDER COVERAGE REVIEW - partial Defender coverage. Missing: $($missingDef -join ', '). $upgradeNote"
                    $rec.ComplianceCost = 0; $rec.Confidence = 'Review'; $rec.Tier = 3
                    $results.Add($rec)
                }
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
