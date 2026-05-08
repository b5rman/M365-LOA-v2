# 142-ComplianceCoverageReview.ps1 - Purview compliance coverage gaps
# Source: M365-LOA.ps1 lines 5575-5593
# Detects: users with Defender coverage but no Purview/compliance capabilities
@{
    Tag = 'COMPLIANCE_COVERAGE'; Category = 'Compliance Coverage Review'; Tier = 3; Confidence = 'Review'; Priority = 142
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if (-not $ctx.Capabilities) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        # Kiosk-shape accounts (covered by 028-DeviceAccount) are not productivity
        # users; Purview/compliance coverage analysis does not apply.
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }
        # Suppress when a higher-priority sign-in / activity / removal rec already
        # classifies the user. Telling a never-signed-in or dormant user "you have
        # security but no Purview" is upsell noise on top of a Tier-1 removal rec --
        # the customer is going to reclaim the license, not buy more.
        if ($priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('DISABLED_ACCOUNT') -or
            $priorResults.ContainsKey('STALE_SIGNIN')) { return $null }

        $caps = $ctx.Capabilities

        # Only fire when user has some Defender coverage but lacks advanced compliance
        $hasAnyDefender = ($caps['MdoP1'] -eq $true -or $caps['MdeP1'] -eq $true -or $caps['MdeP2OrBusiness'] -eq $true)
        if (-not $hasAnyDefender) { return $null }

        # Check for Purview capabilities
        $hasAnyPurview = ($caps['DLP'] -eq $true -or $caps['DlpEmailFiles'] -eq $true -or
                          $caps['AIPPlan1'] -eq $true -or $caps['AIPPlan2'] -eq $true -or
                          $caps['eDiscoveryPremium'] -eq $true -or $caps['InsiderRisk'] -eq $true)
        if ($hasAnyPurview) { return $null }

        # Determine SKU family for contextual recommendation
        $onBusiness = @($ctx.SkuList | Where-Object { $_ -match '^(SPB|O365_BUSINESS|SMB_BUSINESS|M365_BUSINESS|MICROSOFT_BUSINESS)' }).Count -gt 0
        $onE3 = @($ctx.SkuList | Where-Object { $_ -match '^(SPE_E3|ENTERPRISEPACK|MICROSOFT365_E3)' }).Count -gt 0

        $rec = [Recommendation]::new()
        if ($onBusiness) {
            $rec.Text = "User has Defender protection but no advanced compliance capabilities (DLP, Information Protection, eDiscovery Premium, Insider Risk). Consider Microsoft Purview add-ons if data protection requirements apply to this user."
        } elseif ($onE3) {
            $rec.Text = "User has E3-level Defender coverage but no advanced Purview compliance (DLP, eDiscovery Premium, Insider Risk, Advanced Audit). An E5 upgrade may be justified if compliance requirements are significant, or add targeted Purview add-ons."
        } else {
            $rec.Text = "User has security protection but no advanced compliance capabilities. DLP, Information Protection, or eDiscovery Premium may apply depending on this user's data handling requirements."
        }
        $rec.ComplianceCost = 0; $rec.Confidence = 'Review'; $rec.Tier = 3
        return $rec
    }
}
