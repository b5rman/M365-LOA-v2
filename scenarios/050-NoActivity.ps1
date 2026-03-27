# 050-NoActivity.ps1 — Licensed user with no workload activity
# Source: M365-LOA.ps1 lines 6040-6220 (approximate)
# Detects: users who are not dormant/never-signed-in but have zero activity across all workloads.
# Note: This is a placeholder - the full NoActivity detection is complex and interleaved
#       with other scenarios in the original script. Full extraction in subsequent pass.

@{
    Tag        = 'NO_ACTIVITY'
    Category   = 'No Activity'
    Tier       = 1
    Confidence = 'High'
    Priority   = 50
    DependsOn  = @('SignInData', 'ActivityData')
    Evaluate   = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        # Skip if already handled by higher-priority scenarios
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox) { return $null }
        if ($ctx.IsRoomOrEquipment) { return $null }
        if ($ctx.IsDormant) { return $null }
        if ($ctx.LastSignIn -eq "" -and $ctx.SignInDataLoaded) { return $null }  # NeverSignedIn handles this

        # Check if already flagged for removal by prior scenarios
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or
            $priorResults.ContainsKey('INACTIVE_HOLD') -or
            $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN')) { return $null }

        # Check for any workload activity
        if ($ctx.HasAnyActivity) { return $null }

        # Policy dependency note (CA/MDO)
        $policyNotes = @()
        if ($ctx.MatchedScopedCaPolicy -or $ctx.CaPolicies) { $policyNotes += "Conditional Access policies" }
        if ($ctx.MdoCoverageNonBuiltIn) { $policyNotes += "Defender for Office 365 policies" }
        $policyWarning = if ($policyNotes.Count -gt 0) { " Note: this user is covered by $($policyNotes -join ' and '). Removing the license may affect security/compliance posture — review policy dependencies before acting." } else { "" }

        # No activity detected
        $rec = [Recommendation]::new()
        $rec.Text = "NO ACTIVITY - user has a valid sign-in but shows zero activity across all M365 workloads (Exchange, Teams, OneDrive, SharePoint) in the report period. Review whether the license is still needed.$policyWarning Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))"
        $rec.Savings    = $ctx.AnnualCost
        $rec.Confidence = 'High'
        $rec.Tier       = 1
        return $rec
    }
}
