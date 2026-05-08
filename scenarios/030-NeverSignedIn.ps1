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
        # Kiosk-shape accounts (covered by 028-DeviceAccount) auth via the device,
        # so a missing interactive sign-in record is by design, not a license-waste signal.
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # Policy dependency note (CA/MDO) with counts
        $policyNotes = [System.Collections.Generic.List[string]]::new()
        if ($ctx.CaPolicies) {
            $caCount = @($ctx.CaPolicies -split ';' | Where-Object { $_.Trim() }).Count
            [void]$policyNotes.Add("$caCount Conditional Access $(if ($caCount -eq 1) { 'policy' } else { 'policies' }) (requires Entra ID P1)")
        }
        if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoPolicyCoverage) {
            $mdoCount = @($ctx.MdoPolicyCoverage -split ';' | Where-Object { $_ -and $_ -ne 'BuiltInProtection' }).Count
            if ($mdoCount -gt 0) { [void]$policyNotes.Add("$mdoCount MDO $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' }) (requires MDO P1)") }
        }
        $policyWarning = if ($policyNotes.Count -gt 0) { " Note: this user is covered by $($policyNotes -join ' and '). Removing the license may affect security/compliance posture -- review policy dependencies before acting." } else { "" }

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
        } elseif ($ctx.EmailSend -gt 0 -or $ctx.TeamsTotal -gt 0 -or $ctx.ODTotal -gt 0 -or $ctx.SPTotal -gt 0 -or
                 $ctx.UsesDesktop -or $ctx.UsesWeb -or $ctx.UsesMobile) {
            # Interactive activity detected despite no sign-in -- sign-in logs may have expired
            $reportPeriod = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod } else { 'D90' }
            $rpd = $reportPeriod -replace '\D',''
            $activityDetails = [System.Collections.Generic.List[string]]::new()
            if ($ctx.UsesDesktop) { [void]$activityDetails.Add("desktop app usage") }
            if ($ctx.UsesWeb) { [void]$activityDetails.Add("web app usage") }
            if ($ctx.UsesMobile) { [void]$activityDetails.Add("mobile app usage") }
            $activityStr = $activityDetails -join ', '
            # Full workload summary for consultant reference
            $wlSummary = " Workload activity (last ${rpd}d): $([int]$ctx.EmailSend) emails sent, $([int]$ctx.EmailReceive) received; Teams $([int]$ctx.TeamsTotal); OneDrive $([int]$ctx.ODTotal); SharePoint $([int]$ctx.SPTotal)."
            $rec = [Recommendation]::new()
            $rec.Text = "NEVER SIGNED IN - no interactive sign-in on record, however activity was detected in $reportPeriod ($activityStr). The sign-in record may have expired from Entra logs. Review account usage.$wlSummary"
            $rec.Savings    = 0
            $rec.Confidence = 'Review'
            $rec.Tier       = 1
            $results.Add($rec)
        } else {
            $rpd = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
            # Full workload summary for consultant reference
            $wlSummary = " Workload activity (last ${rpd}d): $([int]$ctx.EmailSend) emails sent, $([int]$ctx.EmailReceive) received; Teams $([int]$ctx.TeamsTotal); OneDrive $([int]$ctx.ODTotal); SharePoint $([int]$ctx.SPTotal)."
            $functionalNote = if ($ctx.EmailReceive -gt 0 -and $ctx.EmailSend -eq 0) {
                " This account receives email but has no interactive sign-in or sent activity."
            } else { "" }

            $rec = [Recommendation]::new()
            if ($ctx.AnnualCost -gt 0) {
                $rec.Text = "NEVER SIGNED IN - no interactive sign-in on record. Review whether the license is still needed before next renewal.$functionalNote$wlSummary$policyWarning Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))"
                $rec.Savings = $ctx.AnnualCost
            } else {
                $rec.Text = "NEVER SIGNED IN - no interactive sign-in on record.$functionalNote$wlSummary No financial impact - cleanup candidate."
                $rec.Savings = 0
            }
            $rec.Confidence = 'High'
            $rec.Tier       = 1
            $results.Add($rec)
        }

        return $results.ToArray()
    }
}
