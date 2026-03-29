# 135-ForwardingMailbox.ps1 - Forward-only mailbox waste
# Source: M365-LOA.ps1 lines 6027-6039
@{
    Tag = 'FORWARDING_MAILBOX'; Category = 'Forwarding Mailbox'; Tier = 2; Confidence = 'Medium'; Priority = 135
    DependsOn = @('SignInData', 'ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if ($ctx.ForwardingTarget -eq "") { return $null }
        if ($ctx.AnnualCost -le 0) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }

        $fwdMode = if ($ctx.DeliverAndForward) { "copy" } else { "forward-only" }

        if ($ctx.IsDormant -or ($ctx.LastSignIn -eq "" -and $ctx.EmailTotal -eq 0)) {
            $daysPart = if ($ctx.DaysSinceSignIn -ne '' -and $null -ne $ctx.DaysSinceSignIn) { "for $($ctx.DaysSinceSignIn) days" } else { 'on record' }
            $rec = [Recommendation]::new()
            $rec.Text = "FORWARDING MAILBOX REVIEW - mailbox auto-forwards all mail to $($ctx.ForwardingTarget) ($fwdMode) with no interactive sign-in $daysPart. This mailbox appears to exist only to forward email. Consider converting to a free Mail Contact or shared mailbox. Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))"
            $rec.Savings = $ctx.AnnualCost; $rec.Confidence = 'Medium'; $rec.Tier = 2
            return $rec
        }

        if ($ctx.EmailIntensity -eq 'Low' -and -not $ctx.DeliverAndForward) {
            $rec = [Recommendation]::new()
            $rec.Text = "FORWARDING MAILBOX REVIEW - mailbox forwards all mail to $($ctx.ForwardingTarget) (forward-only, no local delivery) with low exchange activity ($($ctx.EmailTotal) emails). Consider converting to a free Mail Contact. Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))"
            $rec.Savings = $ctx.AnnualCost; $rec.Confidence = 'Medium'; $rec.Tier = 2
            return $rec
        }

        return $null
    }
}
