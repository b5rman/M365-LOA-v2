# 272-ExternalSharingReview.ps1 - Heavy external file sharer without DLP/compliance coverage
# Source: M365-LOA.ps1 lines 5596-5604
# Threshold: >25 files shared externally AND no Purview capability
@{
    Tag = 'EXTERNAL_SHARING'; Category = 'External Sharing Review'; Tier = 3; Confidence = 'Review'; Priority = 272
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }

        $odExtShared = if ($ctx.OneDrive) { ConvertTo-NumericField $ctx.OneDrive.'Shared Externally File Count' } else { 0 }
        $spExtShared = if ($ctx.SharePoint) { ConvertTo-NumericField $ctx.SharePoint.'Shared Externally File Count' } else { 0 }
        $totalExtShared = $odExtShared + $spExtShared

        if ($totalExtShared -le 25) { return $null }

        # Check if user has any Purview compliance capability
        $hasAnyPurviewCap = $false
        if ($ctx.Capabilities) {
            $hasAnyPurviewCap = ($ctx.Capabilities['DlpEmailFiles'] -eq $true -or
                                 $ctx.Capabilities['DlpTeams'] -eq $true -or
                                 $ctx.Capabilities['AIPPlan2'] -eq $true -or
                                 $ctx.Capabilities['eDiscoveryPremium'] -eq $true -or
                                 $ctx.Capabilities['InsiderRisk'] -eq $true)
        }
        if ($hasAnyPurviewCap) { return $null }

        $reportPeriod = if ($tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod } else { 'D90' }
        $rec = [Recommendation]::new()
        $rec.Text = "EXTERNAL SHARING REVIEW - user shared $totalExtShared files externally in $reportPeriod but lacks advanced compliance coverage (DLP/Information Protection). If this volume or data sensitivity requires compliance controls, consider adding Purview add-ons (DLP/Information Protection)."
        $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 3
        return $rec
    }
}
