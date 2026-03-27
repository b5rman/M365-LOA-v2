# 125-GuestReview.ps1 — Guest user with paid license
# Source: M365-LOA.ps1 lines 4278-4284
@{
    Tag = 'GUEST_REVIEW'; Category = 'Guest Account Review'; Tier = 1; Confidence = 'High'; Priority = 125
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsGuest) { return $null }
        if (-not $ctx.IsLicensed) { return $null }

        $rec = [Recommendation]::new()
        if ($ctx.AnnualCost -gt 0) {
            $rec.Text = "GUEST ACCOUNT REVIEW - External/guest user holding a paid license ($($ctx.LicenseFriendly), $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))/yr). B2B guests can access shared Teams and SharePoint resources via their home tenant license. Consider removing the license unless required for a dedicated mailbox."
            $rec.Savings = $ctx.AnnualCost
        } else {
            $rec.Text = "GUEST USER with free SKU ($($ctx.LicenseFriendly)) - no financial waste but review whether the license assignment is intentional."
            $rec.Savings = 0
        }
        $rec.Confidence = 'High'; $rec.Tier = 1
        return $rec
    }
}
