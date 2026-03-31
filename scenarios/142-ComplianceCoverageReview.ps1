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
            $rec.Text = "COMPLIANCE COVERAGE REVIEW - user has Defender protection but no advanced compliance capabilities (DLP, Information Protection, eDiscovery Premium, Insider Risk). Consider adding Microsoft Purview add-ons if data protection requirements apply to this user."
        } elseif ($onE3) {
            $rec.Text = "COMPLIANCE COVERAGE REVIEW - user has E3-level Defender coverage but no advanced Purview compliance (DLP, eDiscovery Premium, Insider Risk, Advanced Audit). Consider E5 upgrade if compliance requirements justify the cost, or add targeted Purview add-ons."
        } else {
            $rec.Text = "COMPLIANCE COVERAGE REVIEW - user has security protection but no advanced compliance capabilities. Review whether DLP, Information Protection, or eDiscovery Premium are needed for this user's data handling requirements."
        }
        $rec.ComplianceCost = 0; $rec.Confidence = 'Review'; $rec.Tier = 3
        return $rec
    }
}
