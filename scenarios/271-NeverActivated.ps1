# 272-NeverActivated.ps1 - License assigned but zero app activations
# Detects: licensed, enabled users who sign in but have never activated M365 Apps
# on any platform (Windows, Mac, iOS, Android). Different from 270-StaleActivation
# (which requires activations to exist) and from 050-NoActivity (which checks
# workload usage, not app activation). This catches users who got a license but
# never opened Word/Excel/Outlook/etc.
# Inverse boundary with 270: this fires when ActivatedPlatforms is EMPTY;
# 270 fires when ActivatedPlatforms is non-empty but usage is zero.
@{
    Tag = 'NEVER_ACTIVATED'; Category = 'Never Activated'; Tier = 2; Confidence = 'Medium'; Priority = 271
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        if ($ctx.IsGuest) { return $null }

        # Must have an Apps-bearing SKU (no point flagging EXO-only or identity-only licenses)
        $appsSkus = @('SPE_E3','SPE_E5','MICROSOFT365_E3','MICROSOFT365_E5',
            'ENTERPRISEPACK','ENTERPRISEPREMIUM','OFFICESUBSCRIPTION',
            'O365_BUSINESS_PREMIUM','SPB','SMB_BUSINESS','O365_BUSINESS',
            'SMB_BUSINESS_PREMIUM','M365_BUSINESS_PREMIUM')
        $hasAppsSku = @($ctx.SkuList | Where-Object { $_ -in $appsSkus }).Count -gt 0
        if (-not $hasAppsSku) { return $null }

        # Core condition: zero activations on any platform
        if ($ctx.ActivatedPlatforms -and $ctx.ActivatedPlatforms -ne '') { return $null }

        # Must have signed in (otherwise dormant/never-signed-in scenarios already cover this)
        if ($ctx.IsDormant) { return $null }
        if (-not $ctx.LastSignIn -or $ctx.LastSignIn -eq '') { return $null }

        # Suppress if higher-priority scenarios already fired
        if ($priorResults.ContainsKey('DORMANT') -or $priorResults.ContainsKey('NO_ACTIVITY') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('DISABLED_ACCOUNT') -or
            $priorResults.ContainsKey('FRONTLINE') -or $priorResults.ContainsKey('FRONTLINE_RESCUE') -or
            $priorResults.ContainsKey('FRONTLINE_BLOCKED')) { return $null }

        # Check how long ago the license was assigned (if available from LastLicenseChange)
        $licenseAge = ""
        if ($ctx.LastLicenseChange -and $ctx.LastLicenseChange -ne '') {
            try {
                $changeDate = [datetime]::Parse($ctx.LastLicenseChange)
                $daysAgo = [int]((Get-Date) - $changeDate).TotalDays
                if ($daysAgo -lt 14) { return $null }  # Recently assigned, give them time
                $licenseAge = " License was last changed $daysAgo days ago."
            } catch {}
        }

        # Build context-aware blockers list before suggesting alternatives
        $blockers = [System.Collections.Generic.List[string]]::new()
        if ($ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 2048) { [void]$blockers.Add("mailbox $([int]$ctx.MailboxSizeMB) MB (exceeds F-series 2 GB limit)") }
        if ($ctx.ArchiveStatus -eq 'Active') { [void]$blockers.Add("active archive mailbox (F-series has no archive rights)") }
        if ($ctx.HasCpcEnterprise) { [void]$blockers.Add("Cloud PC assigned (requires E3 minimum)") }
        if ($ctx.ODSynced -gt 0) { [void]$blockers.Add("OneDrive sync active ($($ctx.ODSynced) files synced)") }
        if ($ctx.CaPolicies) { [void]$blockers.Add("targeted by CA policies (requires Entra ID P1)") }
        if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoPolicyCoverage) { [void]$blockers.Add("covered by MDO policies (requires MDO P1)") }

        $altText = if ($blockers.Count -gt 0) {
            " Current usage constraints: $($blockers -join '; '). A web-only license (E1 or Business Basic) may be more appropriate than desktop apps, but verify whether the user accesses apps through other means (e.g., Cloud PC, Citrix, or web browser)."
        } else {
            " A lighter license (E1, Business Basic) may be more appropriate if desktop apps are not needed."
        }

        $rec = [Recommendation]::new()
        $rec.Tag        = 'NEVER_ACTIVATED'
        $rec.Category   = 'Never Activated'
        $rec.Text       = "User has an M365 Apps-bearing license but has never activated desktop Word, Excel, Outlook, or the other Office desktop apps on any tracked platform (Windows, Mac, iOS, Android). The Office activations report tracks click-to-run installs only -- web (OWA, Office for the web) and standalone mobile usage are tracked separately and may still be in use.$licenseAge$altText"
        $rec.Savings    = 0
        $rec.Confidence = 'Medium'
        $rec.Tier       = 2
        return $rec
    }
}
