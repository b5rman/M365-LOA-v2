# 260-BizPremiumSecurityWaste.ps1 - Business Premium with no security feature usage
# Matrix: Business Premium = Standard + Intune Business + Defender for Business + Entra P1 + AIP
@{
    Tag = 'BIZ_PREMIUM_WASTE'; Category = 'Business Premium Review'; Tier = 2; Confidence = 'Medium'; Priority = 260
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }

        # Only Business Premium
        $bizPremSkus = @('SPB')
        $userBizPrem = $ctx.SkuList | Where-Object { $_ -in $bizPremSkus } | Select-Object -First 1
        if (-not $userBizPrem) { return $null }

        # Check for security feature usage
        # 1. Intune managed devices
        if ($ctx.ManagedDeviceCount -gt 0) { return $null }
        # 2. Targeted by scoped CA policy (beyond tenant-wide)
        if ($ctx.MatchedScopedCaPolicy) { return $null }

        # Suppress if already flagged
        if ($priorResults.ContainsKey('DORMANT') -or $priorResults.ContainsKey('NO_ACTIVITY') -or
            $priorResults.ContainsKey('BIZ_DOWNGRADE')) { return $null }

        $premPrice = Get-SkuMonthlyPrice $userBizPrem
        $stdPrice  = Get-SkuMonthlyPrice 'O365_BUSINESS_PREMIUM'  # Business Standard
        if ($stdPrice -eq 0) { $stdPrice = Get-SkuMonthlyPrice 'M365_BUSINESS_STANDARD' }
        $delta = $premPrice - $stdPrice
        $annualSave = [math]::Round($delta * 12, 2)

        if ($annualSave -le 0) { return $null }

        $rec = [Recommendation]::new()
        $rec.Text = "BUSINESS PREMIUM REVIEW - holds $(Resolve-SkuFriendlyName $userBizPrem) ($([char]0x20AC)$($premPrice.ToString('N2'))/mo) which includes Intune, Defender for Business, and Entra ID P1. However, no managed devices were found and no scoped Conditional Access policies target this user. If the security and device management features are not planned, Business Standard may provide sufficient functionality. Potential annual savings: $([char]0x20AC)$($annualSave.ToString('N2'))"
        $rec.Savings = $annualSave; $rec.Confidence = 'Medium'; $rec.Tier = 2

        # Also check for Defender Suite for Business add-on on top of Business Premium (partial redundancy)
        $defSuiteSkus = @('M365_DEFENDER_SUITE_BUSINESS')
        $hasDefSuite = @($ctx.SkuList | Where-Object { $_ -in $defSuiteSkus }).Count -gt 0
        if ($hasDefSuite) {
            $defSuitePrice = Get-SkuMonthlyPrice 'M365_DEFENDER_SUITE_BUSINESS'
            $rec2 = [Recommendation]::new()
            $rec2.Tag = 'BIZ_PREMIUM_WASTE'
            $rec2.Text = "BUSINESS PREMIUM SECURITY REVIEW - user has both Business Premium and Defender Suite for Business ($([char]0x20AC)$($defSuitePrice.ToString('N2'))/mo). Business Premium already includes Defender for Business and MDO P1 natively. The Defender Suite adds Endpoint P2, MDO P2, Defender for Identity, and Cloud App Security. Review whether these advanced capabilities are needed - if not, the Defender Suite add-on can be removed."
            $rec2.Savings = 0; $rec2.Confidence = 'Review'; $rec2.Tier = 2
            return $rec2
        }

        return $rec
    }
}
