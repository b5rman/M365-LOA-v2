# 135-ForwardingMailbox.ps1 - Forward-only mailbox waste
# Source: M365-LOA.ps1 lines 6027-6039
@{
    Tag = 'FORWARDING_MAILBOX'; Category = 'Forwarding Mailbox'; Tier = 2; Confidence = 'Medium'; Priority = 135
    # ActivityData only: the low-email forward-only branch needs no sign-in data. The
    # dormant/no-sign-in branch checks SignInData availability inside Evaluate instead,
    # so a -SkipEXO / no-sign-in run still surfaces forward-only findings.
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if ($ctx.ForwardingTarget -eq "") { return $null }
        if ($ctx.AnnualCost -le 0) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        # Defer when 010 has claimed this account for license REMOVAL (DISABLED_ACCOUNT /
        # DISABLED_ACCOUNT_REVIEW / DISABLED_SHARED_MAILBOX / INACTIVE_HOLD) -- a
        # "convert to Mail Contact" rec on top would be redundant/contradictory. The
        # SHARED_MAILBOX_HOLD carve-out is moot here (shared mailboxes already returned above).
        if (Test-DisabledForRemoval $priorResults) { return $null }

        # When ForwardingTarget is a raw recipient GUID (the directory lookup
        # didn't resolve to a name/SMTP), substitute a human-readable phrase
        # rather than printing the GUID in a customer-facing rec.
        $fwdTargetDisplay = if ($ctx.ForwardingTarget -match '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') {
            'an unresolved internal recipient'
        } else {
            $ctx.ForwardingTarget
        }

        $fwdMode = if ($ctx.DeliverAndForward) { "copy" } else { "forward-only" }

        # Build compliance dependency note
        $compNotes = [System.Collections.Generic.List[string]]::new()
        if ($ctx.CaPolicies) {
            $caCount = @($ctx.CaPolicies -split ';' | Where-Object { $_ }).Count
            [void]$compNotes.Add("targeted by $caCount CA $(if ($caCount -eq 1) { 'policy' } else { 'policies' })")
        }
        if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoPolicyCoverage) {
            $mdoCount = @($ctx.MdoPolicyCoverage -split ';' | Where-Object { $_ -and $_ -ne 'BuiltInProtection' }).Count
            if ($mdoCount -gt 0) { [void]$compNotes.Add("covered by $mdoCount MDO $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })") }
        }
        $compWarning = if ($compNotes.Count -gt 0) {
            " Note: this mailbox is $($compNotes -join ' and '). Converting to a Mail Contact would remove it from policy scope -- verify this is acceptable."
        } else { "" }

        $signInDataAvailable = ($tenant -and $tenant.ContainsKey('AvailableData') -and $tenant.AvailableData -contains 'SignInData')
        if ($signInDataAvailable -and ($ctx.IsDormant -or ($ctx.LastSignIn -eq "" -and $ctx.EmailTotal -eq 0))) {
            $daysPart = if ($ctx.DaysSinceSignIn -ne '' -and $null -ne $ctx.DaysSinceSignIn) { "for $($ctx.DaysSinceSignIn) days" } else { 'on record' }
            $rec = [Recommendation]::new()
            $rec.Text = "Mailbox auto-forwards all mail to $fwdTargetDisplay ($fwdMode) with no interactive sign-in $daysPart. This mailbox appears to exist only to forward email. Converting to a free Mail Contact or shared mailbox is an option. Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))$compWarning"
            $rec.Savings = $ctx.AnnualCost; $rec.Confidence = 'Medium'; $rec.Tier = 2
            return $rec
        }

        if ($ctx.EmailIntensity -eq 'Low' -and -not $ctx.DeliverAndForward) {
            $rec = [Recommendation]::new()
            $rec.Text = "Mailbox forwards all mail to $fwdTargetDisplay (forward-only, no local delivery) with low exchange activity ($($ctx.EmailTotal) emails). Converting to a free Mail Contact is an option. Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))$compWarning"
            $rec.Savings = $ctx.AnnualCost; $rec.Confidence = 'Medium'; $rec.Tier = 2
            return $rec
        }

        return $null
    }
}
