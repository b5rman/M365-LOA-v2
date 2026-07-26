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
        # (mirrors 142-ComplianceCoverageReview's "hasAnyPurview" check -- includes the
        # merged DLP flag and AIPPlan1, not just DlpEmailFiles/AIPPlan2, so a user whose
        # only Purview-adjacent SKU is standalone EMS (AIPPlan1=true, DlpEmailFiles=false)
        # is correctly suppressed instead of told they "lack advanced compliance coverage")
        $hasAnyPurviewCap = $false
        if ($ctx.Capabilities) {
            $hasAnyPurviewCap = ($ctx.Capabilities['DLP'] -eq $true -or
                                 $ctx.Capabilities['DlpEmailFiles'] -eq $true -or
                                 $ctx.Capabilities['DlpTeams'] -eq $true -or
                                 $ctx.Capabilities['AIPPlan1'] -eq $true -or
                                 $ctx.Capabilities['AIPPlan2'] -eq $true -or
                                 $ctx.Capabilities['eDiscoveryPremium'] -eq $true -or
                                 $ctx.Capabilities['InsiderRisk'] -eq $true)
        }
        if ($hasAnyPurviewCap) { return $null }

        $rpDays = if ($tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        $rec = [Recommendation]::new()
        # The gate above already established that this account holds NO DLP and NO
        # Information Protection entitlement -- that is the only way execution reaches here.
        # So the consequence is a determined fact, not a possibility: none of the externally
        # shared content could have been label-classified or DLP-inspected. Stating it gives
        # the reader the actual exposure instead of a conditional that restates the gate.
        $rec.Text = "User shared $totalExtShared files externally in the last $rpDays days and holds no DLP or Information Protection entitlement, so none of that content could be label-classified or DLP-inspected. If this volume or data sensitivity warrants compliance controls, adding Purview add-ons (DLP/Information Protection) may be appropriate."
        $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 3
        return $rec
    }
}
