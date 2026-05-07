# 040-Dormant.ps1 - Dormant user (no sign-in within threshold)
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

        # Service account UPN pattern detection
        $isServiceAccountByPattern = ($ctx.UPN -match '(svc_|_svc@|sync_|_sync@|admin_|_admin@|noreply@|do-?not-?reply@|scanner@|printer@|fax@|room_|conf_)' -or
                                      ($ctx.AdminRoles -match 'Directory Synchronization Accounts'))

        # Check for interactive activity (not just received email)
        $hasInteractiveActivity = ($ctx.EmailSend -gt 0 -or $ctx.TeamsTotal -gt 0 -or
            $ctx.ODTotal -gt 0 -or $ctx.SPTotal -gt 0 -or
            $ctx.UsesDesktop -or $ctx.UsesWeb -or $ctx.UsesMobile -or
            $ctx.TeamsUsesDesktop -or $ctx.TeamsUsesWeb -or $ctx.TeamsUsesMobile)
        # Initialize $baseRec so the post-sub-tag fallback at the end of this scenario
        # has a defined variable in either branch (STALE_SIGNIN never assigns it).
        $baseRec = $null
        if ($hasInteractiveActivity -or $ctx.HasAnyActivity) {
            # Build specific activity details
            $activityDetails = [System.Collections.Generic.List[string]]::new()
            if ($ctx.UsesDesktop -or $ctx.TeamsUsesDesktop) { [void]$activityDetails.Add("desktop app usage") }
            if ($ctx.UsesWeb -or $ctx.TeamsUsesWeb) { [void]$activityDetails.Add("web app usage") }
            if ($ctx.UsesMobile -or $ctx.TeamsUsesMobile) { [void]$activityDetails.Add("mobile app usage") }
            $activityStr = if ($activityDetails.Count -gt 0) { " ($($activityDetails -join ', '))" } else { "" }
            # Stale sign-in but workload activity detected
            $rec = [Recommendation]::new()
            $rec.Tag        = 'STALE_SIGNIN'
            $rec.Category   = 'Stale Sign-In'
            $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
            # Full workload summary for consultant reference
            $wlSummary = " Workload activity (last ${rpDays}d): $([int]$ctx.EmailSend) emails sent, $([int]$ctx.EmailReceive) received; Teams $([int]$ctx.TeamsTotal); OneDrive $([int]$ctx.ODTotal); SharePoint $([int]$ctx.SPTotal)."
            $rec.Text       = "No interactive sign-in for $daysSinceSignIn days, however M365 workload activity was detected in the last $rpDays days$activityStr.$wlSummary Review whether sign-in hygiene needs attention before considering any license changes."
            $rec.Savings    = 0
            $rec.Confidence = 'Review'
            $rec.Tier       = 2
            $rec.Priority   = 45
            $results.Add($rec)
        } else {
            # Truly dormant — build base rec but defer adding until we know if a sub-tag fires
            $costSuffix = if ($ctx.IsAdmin) { "" } else { " Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))" }
            $niNote = if ($ctx.LastNonInteractiveSignIn -and $ctx.LastNonInteractiveSignIn -ne '') {
                " Last non-interactive sign-in: $($ctx.LastNonInteractiveSignIn) ($($ctx.DaysSinceNonInteractive) days ago)."
            } else { "" }
            $baseRec = [Recommendation]::new()
            $baseRec.Text       = "No interactive sign-in for $daysSinceSignIn days (flagged at ${inactiveDays}+ days of inactivity).$niNote The license may be a candidate for removal or reassignment.$policyWarning$costSuffix"
            $baseRec.Savings    = if ($ctx.IsAdmin) { [decimal]0 } else { $ctx.AnnualCost }
            $baseRec.Confidence = 'High'
            $baseRec.Tier       = 1
        }

        # Sub-tag detection — more specific finding replaces the generic DORMANT base
        $hasSubTag = $false

        # Device-managed kiosk account: SkuList contains only device-class SKUs
        # (per-device Intune + cross-platform Defender for Endpoint).
        # The "no interactive sign-in" pattern is by design for shared/kiosk terminals.
        $deviceClassSkus = @('INTUNE_A_D','MDATP_XPLAT')
        $nonDeviceSkus   = @($ctx.SkuList | Where-Object { $_ -and ($_ -notin $deviceClassSkus) })
        if ($ctx.SkuList.Count -gt 0 -and $nonDeviceSkus.Count -eq 0 -and -not $ctx.IsAdmin) {
            $hasSubTag = $true
            # If the device account is in CA/MDO policy scope, the right action is to
            # exclude it from the policy -- not buy P1/MDO add-ons. Surface that here
            # so 110-ComplianceGaps can be suppressed without losing the signal.
            $scopeNote = ""
            $caCount  = if ($ctx.CaPolicies)        { @($ctx.CaPolicies        -split ';' | Where-Object { $_.Trim() }).Count } else { 0 }
            $mdoCount = if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoPolicyCoverage) {
                @($ctx.MdoPolicyCoverage -split ';' | Where-Object { $_ -and $_ -ne 'BuiltInProtection' }).Count
            } else { 0 }
            if ($caCount -gt 0 -or $mdoCount -gt 0) {
                $parts = @()
                if ($caCount  -gt 0) { $parts += "$caCount CA $(if ($caCount -eq 1) { 'policy' } else { 'policies' })" }
                if ($mdoCount -gt 0) { $parts += "$mdoCount MDO $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })" }
                $scopeNote = " This account is in scope of $($parts -join ' and ') -- the appropriate remediation is to exclude the device account from the policy scope rather than purchase Entra ID P1 / MDO P1 add-ons."
            }
            $rec2 = [Recommendation]::new()
            $rec2.Tag        = 'DEVICE_ACCOUNT'
            $rec2.Category   = 'Device Account Review'
            $rec2.Text       = "Device-managed account: SkuList contains only device-class licenses ($($ctx.SkuList -join ', ')) and no productivity entitlement. The 'no interactive sign-in' pattern is expected for shared/kiosk terminals authenticated by the device. Confirm the enrolled device is still in service before reclaiming the license.$scopeNote Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))"
            $rec2.Savings    = 0
            $rec2.Confidence = 'Review'
            $rec2.Tier       = 2
            $rec2.Priority   = 41
            $results.Add($rec2)
        }

        # Automation account: non-interactive sign-in recent but interactive dormant
        if (-not $hasSubTag -and $ctx.HasRecentNonInteractive -and -not $ctx.HasAnyActivity -and -not $ctx.IsGuest) {
            $hasSubTag = $true
            $daysNI = $ctx.DaysSinceNonInteractive
            $lastNI = $ctx.LastNonInteractiveSignIn
            $adminDisplay = if ($ctx.AdminRolesDisplay) { " ($($ctx.AdminRolesDisplay))" } else { "" }

            $rec2 = [Recommendation]::new()
            $rec2.Tag       = 'AUTOMATION_ACCOUNT'
            $rec2.Category  = 'Automation Account'
            $rec2.Priority  = 38
            if ($ctx.IsAdmin) {
                $rec2.Text = "Admin account$adminDisplay has no interactive sign-in for $daysSinceSignIn days but has recent non-interactive sign-in ($lastNI, $daysNI day$(if ([int]$daysNI -ne 1) {'s'}) ago). This may indicate a service or automation account. Review the account's purpose, verify that Conditional Access covers non-interactive flows, and consider whether converting to a dedicated Workload Identity is appropriate."
                $rec2.Savings = 0
                $rec2.Confidence = 'Review'
                $rec2.Tier       = 2
            } else {
                $rec2.Text = "User has no interactive sign-in for $daysSinceSignIn days but has recent non-interactive sign-in ($lastNI, $daysNI day$(if ([int]$daysNI -ne 1) {'s'}) ago). This may indicate a service or automation account, or a device with apps refreshing tokens. Review the account's purpose and consider whether converting to a dedicated Workload Identity is appropriate. Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))"
                $rec2.Savings = $ctx.AnnualCost
                $rec2.Confidence = 'Medium'
                $rec2.Tier       = 1
            }
            $results.Add($rec2)
        } elseif (-not $hasSubTag -and $isServiceAccountByPattern -and -not $ctx.HasAnyActivity) {
            $hasSubTag = $true
            $patternSignal = if ($ctx.AdminRoles -match 'Directory Synchronization Accounts') { "Directory Synchronization Accounts role" } else { "service account UPN pattern" }
            $rec2 = [Recommendation]::new()
            $rec2.Tag        = 'AUTOMATION_ACCOUNT'
            $rec2.Category   = 'Automation Account'
            $rec2.Text       = "$patternSignal detected. No interactive sign-in for $daysSinceSignIn days. Review the account's purpose and consider whether converting to a dedicated Workload Identity is appropriate. Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))"
            $rec2.Savings    = $ctx.AnnualCost
            $rec2.Confidence = 'Medium'
            $rec2.Tier       = 1
            $rec2.Priority   = 38
            $results.Add($rec2)
        } elseif (-not $hasSubTag -and $ctx.IsAdmin -and -not $ctx.HasAnyActivity -and -not $ctx.HasRecentNonInteractive) {
            $hasSubTag = $true
            $adminDisplay = if ($ctx.AdminRolesDisplay) { " ($($ctx.AdminRolesDisplay))" } else { "" }
            $rec2 = [Recommendation]::new()
            $rec2.Tag        = 'DORMANT_ADMIN'
            $rec2.Category   = 'Dormant Admin Review'
            $rec2.Text       = "Admin account$adminDisplay has not signed in for $daysSinceSignIn days (interactive or non-interactive). This represents both unused license spend ($([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))/yr) and an opportunity to tighten access controls. Consider removing the admin role or reassigning the license."
            $rec2.Savings    = $ctx.AnnualCost
            $rec2.Confidence = 'High'
            $rec2.Tier       = 1
            $rec2.Priority   = 39
            $results.Add($rec2)
        }

        # Only add the generic DORMANT base rec if no more specific sub-tag fired
        if (-not $hasSubTag -and $baseRec) { $results.Add($baseRec) }

        return $results.ToArray()
    }
}
