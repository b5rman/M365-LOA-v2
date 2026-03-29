# 030-NeverSignedIn.ps1 - Licensed user with no sign-in record
# Source: M365-LOA.ps1 lines 6002-6025
# Detects: users with no interactive sign-in on record (sign-in data loaded).

@{
    Tag        = 'NEVER_SIGNED_IN'
    Category   = 'Never Signed In'
    Tier       = 1
    Confidence = 'High'
    Priority   = 30
    DependsOn  = @('SignInData')
    Evaluate   = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if (-not $ctx.SignInDataLoaded) { return $null }
        if ($ctx.IsDormant) { return $null }         # Dormant handles this
        if ($ctx.LastSignIn -ne "") { return $null }  # Has a sign-in record
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox) { return $null }
        if ($ctx.IsRoomOrEquipment) { return $null }
        if (-not $ctx.IsLicensed) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # Policy dependency note (CA/MDO)
        $policyNotes = @()
        if ($ctx.MatchedScopedCaPolicy -or $ctx.CaPolicies) { $policyNotes += "Conditional Access policies" }
        if ($ctx.MdoCoverageNonBuiltIn) { $policyNotes += "Defender for Office 365 policies" }
        $policyWarning = if ($policyNotes.Count -gt 0) { " Note: this user is covered by $($policyNotes -join ' and '). Removing the license may affect security/compliance posture - review policy dependencies before acting." } else { "" }

        # Service account pattern detection
        $isServiceAccountByPattern = ($ctx.UPN -match '(svc_|_svc@|sync_|_sync@|admin_|_admin@|noreply@|do-?not-?reply@|scanner@|printer@|fax@|room_|conf_)' -or
                                      ($ctx.AdminRoles -match 'Directory Synchronization Accounts'))

        if ($isServiceAccountByPattern) {
            $patternSignal = if ($ctx.AdminRoles -match 'Directory Synchronization Accounts') { "Directory Synchronization Accounts role" } else { "service account UPN pattern" }
            $rec = [Recommendation]::new()
            $rec.Tag      = 'AUTOMATION_ACCOUNT'
            $rec.Category = 'Automation Account'
            $rec.Priority = 28  # wins over base NEVER_SIGNED_IN (30) for primary category
            $rec.Text = "AUTOMATION ACCOUNT - $patternSignal detected. No interactive sign-in on record. Review the account's purpose and consider converting to a dedicated Workload Identity (no user license needed). Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))"
            $rec.Savings    = $ctx.AnnualCost
            $rec.Confidence = 'Medium'
            $rec.Tier       = 1
            $results.Add($rec)
        } elseif ($ctx.EmailSend -gt 0 -or $ctx.HasAnyActivity) {
            $reportPeriod = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod } else { 'D90' }
            $rec = [Recommendation]::new()
            $rec.Text = "NEVER SIGNED IN - no interactive sign-in on record, however Exchange or M365 workload activity was detected in $reportPeriod. The sign-in record may have expired from Entra logs. Review account usage."
            $rec.Savings    = 0
            $rec.Confidence = 'Review'
            $rec.Tier       = 1
            $results.Add($rec)
        } else {
            $functionalNote = if ($ctx.EmailReceive -gt 0 -and $ctx.EmailSend -eq 0) {
                " This account receives email but has no interactive sign-in. Review whether the account is still actively used."
            } else { "" }

            $rec = [Recommendation]::new()
            if ($ctx.AnnualCost -gt 0) {
                $rec.Text = "NEVER SIGNED IN - no interactive sign-in on record. Review whether the license is still needed before next renewal.$functionalNote$policyWarning Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))"
                $rec.Savings = $ctx.AnnualCost
            } else {
                $rec.Text = "NEVER SIGNED IN - no interactive sign-in on record.$functionalNote No financial impact - cleanup candidate."
                $rec.Savings = 0
            }
            $rec.Confidence = 'High'
            $rec.Tier       = 1
            $results.Add($rec)
        }

        return $results.ToArray()
    }
}
