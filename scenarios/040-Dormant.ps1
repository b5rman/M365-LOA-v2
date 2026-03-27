# 040-Dormant.ps1 — Dormant user (no sign-in within threshold)
# Source: M365-LOA.ps1 lines 5969-6000
# Detects: users with no interactive sign-in beyond InactiveSignInDays threshold.
# Includes sub-detections: stale sign-in, automation account, dormant admin.

@{
    Tag        = 'DORMANT'
    Category   = 'Dormant'
    Tier       = 1
    Confidence = 'High'
    Priority   = 40
    DependsOn  = @('SignInData', 'ActivityData')
    Evaluate   = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if (-not $ctx.IsDormant) { return $null }
        if ($ctx.IsRoomOrEquipment) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox) { return $null }
        if (-not $ctx.IsLicensed) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $daysSinceSignIn = $ctx.DaysSinceSignIn
        $inactiveDays = if ($tenant -and $tenant.ContainsKey('InactiveSignInDays')) { $tenant.InactiveSignInDays } else { 30 }

        # Policy dependency note (CA/MDO)
        $policyNotes = @()
        if ($ctx.MatchedScopedCaPolicy -or $ctx.CaPolicies) { $policyNotes += "Conditional Access policies" }
        if ($ctx.MdoCoverageNonBuiltIn) { $policyNotes += "Defender for Office 365 policies" }
        $policyWarning = if ($policyNotes.Count -gt 0) { " Note: this user is covered by $($policyNotes -join ' and '). Removing the license may affect security/compliance posture — review policy dependencies before acting." } else { "" }

        # Service account UPN pattern detection
        $isServiceAccountByPattern = ($ctx.UPN -match '(svc_|_svc@|sync_|_sync@|admin_|_admin@|noreply@|do-?not-?reply@|scanner@|printer@|fax@|room_|conf_)' -or
                                      ($ctx.AdminRoles -match 'Directory Synchronization Accounts'))

        if ($ctx.HasAnyActivity) {
            # Stale sign-in but workload activity detected
            $rec = [Recommendation]::new()
            $rec.Tag        = 'STALE_SIGNIN'
            $rec.Category   = 'Stale Sign-In'
            $rec.Text       = "STALE SIGN-IN - no interactive sign-in for $daysSinceSignIn days, however M365 workload activity (Exchange, Teams, OneDrive, or SharePoint) was detected. The account is likely active via cached credentials or mobile apps. Review sign-in hygiene; license removal is not recommended in this scenario."
            $rec.Savings    = 0
            $rec.Confidence = 'Review'
            $rec.Tier       = 2
            $rec.Priority   = 45
            $results.Add($rec)
        } else {
            # Truly dormant
            $costSuffix = if ($ctx.IsAdmin) { "" } else { " Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))" }
            $rec = [Recommendation]::new()
            $rec.Text       = "DORMANT - no interactive sign-in for $daysSinceSignIn days (flagged at ${inactiveDays}+ days of inactivity). Review whether the license can be removed or reassigned.$policyWarning$costSuffix"
            $rec.Savings    = if ($ctx.IsAdmin) { [decimal]0 } else { $ctx.AnnualCost }
            $rec.Confidence = 'High'
            $rec.Tier       = 1
            $results.Add($rec)
        }

        # Automation account detection (non-interactive sign-in recent but interactive dormant)
        if ($ctx.HasRecentNonInteractive -and -not $ctx.HasAnyActivity -and -not $ctx.IsGuest) {
            $daysNI = $ctx.DaysSinceNonInteractive
            $lastNI = $ctx.LastNonInteractiveSignIn
            $adminDisplay = if ($ctx.AdminRolesDisplay) { " ($($ctx.AdminRolesDisplay))" } else { "" }

            $rec2 = [Recommendation]::new()
            $rec2.Tag       = 'AUTOMATION_ACCOUNT'
            $rec2.Category  = 'Automation Account'
            $rec2.Priority  = 42
            if ($ctx.IsAdmin) {
                $rec2.Text = "AUTOMATION ACCOUNT - admin account$adminDisplay has no interactive sign-in for $daysSinceSignIn days but has recent non-interactive sign-in ($lastNI, $daysNI day$(if ([int]$daysNI -ne 1) {'s'}) ago). This could indicate a service/automation account. Review the account's purpose, ensure Conditional Access covers non-interactive flows, and consider converting to a dedicated Workload Identity."
                $rec2.Savings = 0
            } else {
                $rec2.Text = "AUTOMATION ACCOUNT - user has no interactive sign-in for $daysSinceSignIn days but has recent non-interactive sign-in ($lastNI, $daysNI day$(if ([int]$daysNI -ne 1) {'s'}) ago). This could indicate a service/automation account, or a device with apps refreshing tokens. Review the account's purpose and consider converting to a dedicated Workload Identity. Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))"
                $rec2.Savings = $ctx.AnnualCost
            }
            $rec2.Confidence = 'Medium'
            $rec2.Tier       = 1
            $results.Add($rec2)
        } elseif ($isServiceAccountByPattern -and -not $ctx.HasAnyActivity) {
            $patternSignal = if ($ctx.AdminRoles -match 'Directory Synchronization Accounts') { "Directory Synchronization Accounts role" } else { "service account UPN pattern" }
            $rec2 = [Recommendation]::new()
            $rec2.Tag        = 'AUTOMATION_ACCOUNT'
            $rec2.Category   = 'Automation Account'
            $rec2.Text       = "AUTOMATION ACCOUNT - $patternSignal detected. No interactive sign-in for $daysSinceSignIn days. This is likely an infrastructure/sync service account. Review and consider converting to a dedicated Workload Identity. Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))"
            $rec2.Savings    = $ctx.AnnualCost
            $rec2.Confidence = 'Medium'
            $rec2.Tier       = 1
            $rec2.Priority   = 42
            $results.Add($rec2)
        } elseif ($ctx.IsAdmin -and -not $ctx.HasAnyActivity -and -not $ctx.HasRecentNonInteractive) {
            $adminDisplay = if ($ctx.AdminRolesDisplay) { " ($($ctx.AdminRolesDisplay))" } else { "" }
            $rec2 = [Recommendation]::new()
            $rec2.Tag        = 'DORMANT_ADMIN'
            $rec2.Category   = 'Dormant Admin'
            $rec2.Text       = "DORMANT ADMIN REVIEW - admin account$adminDisplay has not signed in for $daysSinceSignIn days (interactive or non-interactive). This represents both unused license spend ($([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))/yr) and an opportunity to tighten access controls. Consider removing the admin role or reassigning the license."
            $rec2.Savings    = $ctx.AnnualCost
            $rec2.Confidence = 'High'
            $rec2.Tier       = 1
            $rec2.Priority   = 41
            $results.Add($rec2)
        }

        return $results.ToArray()
    }
}
