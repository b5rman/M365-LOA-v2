# 125-GuestReview.ps1 - Guest user with paid license
# Source: M365-LOA.ps1 lines 4278-4284
# Enhanced: checks for mailbox, CA policy coverage, and MDO policy coverage
# to provide context-aware recommendation text.
@{
    Tag = 'GUEST_REVIEW'; Category = 'Guest Account Review'; Tier = 1; Confidence = 'High'; Priority = 125
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsGuest) { return $null }
        if (-not $ctx.IsLicensed) { return $null }

        # Free SKU path - no financial waste
        if ($ctx.AnnualCost -le 0) {
            $rec = [Recommendation]::new()
            $rec.Text = "GUEST USER with free SKU ($($ctx.LicenseFriendly)) - no financial waste but review whether the license assignment is intentional."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 1
            return $rec
        }

        # Paid license - check for justifying factors
        $hasMailbox = ($ctx.MailboxType -and $ctx.MailboxType -ne '' -and $ctx.MailboxType -ne 'None')
        $hasCA = ($ctx.MatchedScopedCaPolicy -or ($ctx.CaPolicies -and $ctx.CaPolicies -ne ''))
        $hasMDO = $ctx.MdoCoverageNonBuiltIn
        $hasActivity = $ctx.HasAnyActivity

        # Build context-aware notes
        $notes = [System.Collections.Generic.List[string]]::new()
        if ($hasMailbox) {
            $mbSize = if ($ctx.MailboxSizeMB -gt 0) { " ($($ctx.MailboxSizeMB) MB)" } else { "" }
            [void]$notes.Add("has a $($ctx.MailboxType) mailbox$mbSize in this tenant")
        }
        if ($hasCA) {
            $caCount = @($ctx.CaPolicies -split ';' | Where-Object { $_.Trim() }).Count
            [void]$notes.Add("targeted by $caCount Conditional Access policy/policies")
        }
        if ($hasMDO) {
            [void]$notes.Add("covered by Defender for Office 365 policies")
        }
        if ($hasActivity) {
            [void]$notes.Add("shows recent M365 workload activity")
        }

        $rec = [Recommendation]::new()
        $contextStr = if ($notes.Count -gt 0) { " Note: this guest $($notes -join ', '). " } else { " " }

        if ($hasMailbox -or ($hasCA -and $hasMDO)) {
            # Guest has a mailbox or is in both CA and MDO scope - license may be justified
            $rec.Text = "GUEST ACCOUNT REVIEW - External/guest user holding a paid license ($($ctx.LicenseFriendly), $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                "B2B guests can access shared Teams and SharePoint resources via their home tenant license, but this guest has dependencies that may require a license in this tenant. Review whether the license can be replaced with a cheaper alternative (e.g., Exchange Online Plan 1 for mailbox-only access)."
            $rec.Savings = 0  # don't claim savings when there's a justifying factor
            $rec.Confidence = 'Review'
        } else {
            # Guest has no mailbox, no CA/MDO coverage - likely removable
            $rec.Text = "GUEST ACCOUNT REVIEW - External/guest user holding a paid license ($($ctx.LicenseFriendly), $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                "B2B guests can access shared Teams and SharePoint resources via their home tenant license. Consider removing the license to reclaim the cost."
            $rec.Savings = $ctx.AnnualCost
            $rec.Confidence = 'High'
        }
        $rec.Tier = 1
        return $rec
    }
}
