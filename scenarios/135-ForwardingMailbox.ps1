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

        # Litigation hold: converting to a Mail Contact implies removing the mailbox/license
        # entirely, which is the same data-loss path 010/020/040/050 all guard against --
        # removing the license before the hold is lifted or reassigned triggers Microsoft's
        # 30-day grace period, after which mailbox content is permanently deleted. Keep the
        # advisory (both options stay visible) but flag the risk and demote Confidence to
        # 'Review' so it isn't mistaken for a confirmed, no-caveat removal path.
        # Savings stays at full annual cost (not 0, unlike 010/020's no-reclaim-path branches):
        # this is an ENABLED account, so there's no reclaim mechanism as concrete as 010's
        # INACTIVE_HOLD path today -- see the DESIGN NOTE in 010-DisabledAccount.ps1's
        # litigation-hold block for the full rationale across all five hold-handling scenarios.
        $holdWarning = if ($ctx.IsLitigationHold) {
            " Note: this mailbox is on litigation hold -- converting to a Mail Contact removes the mailbox/license entirely; doing so before the hold is lifted or reassigned triggers Microsoft's 30-day grace period, after which mailbox content is permanently deleted. Review the hold before proceeding."
        } else { "" }
        $recConfidence = if ($ctx.IsLitigationHold) { 'Review' } else { 'Medium' }

        # External vs internal forward target. The savings figure assumes the mailbox can be
        # replaced by a free Mail Contact -- which only works for an EXTERNAL target. An
        # INTERNAL forward (to another tenant recipient) cannot be converted that way, so
        # booking the full license as recoverable there inflates the headline with a rec the
        # customer will reject. Internal -> Review, Savings 0, corrected action wording.
        $isExternalFwd = $ctx.ForwardingIsExternal
        $reclaimSavings = if ($isExternalFwd) { $ctx.AnnualCost } else { [decimal]0 }
        if (-not $isExternalFwd) { $recConfidence = 'Review' }
        $internalFwdClause = 'The target is another recipient inside your tenant, so the free Mail Contact conversion does not apply -- review whether this mailbox is still needed rather than treating it as a direct reclaim.'

        $signInDataAvailable = ($tenant -and $tenant.ContainsKey('AvailableData') -and $tenant.AvailableData -contains 'SignInData')
        if ($signInDataAvailable -and ($ctx.IsDormant -or ($ctx.LastSignIn -eq "" -and $ctx.EmailTotal -eq 0))) {
            $daysPart = if ($ctx.DaysSinceSignIn -ne '' -and $null -ne $ctx.DaysSinceSignIn) { "for $($ctx.DaysSinceSignIn) days" } else { 'on record' }
            $actionClause = if ($isExternalFwd) { 'Converting to a free Mail Contact or shared mailbox is an option.' } else { $internalFwdClause }
            $rec = [Recommendation]::new()
            $rec.Text = "Mailbox auto-forwards all mail to $fwdTargetDisplay ($fwdMode) with no interactive sign-in $daysPart. This mailbox appears to exist only to forward email. $actionClause Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))$compWarning$holdWarning"
            $rec.Savings = $reclaimSavings; $rec.Confidence = $recConfidence; $rec.Tier = 2
            return $rec
        }

        if ($ctx.EmailIntensity -eq 'Low' -and -not $ctx.DeliverAndForward) {
            $actionClause = if ($isExternalFwd) { 'Converting to a free Mail Contact is an option.' } else { $internalFwdClause }
            $rec = [Recommendation]::new()
            $rec.Text = "Mailbox forwards all mail to $fwdTargetDisplay (forward-only, no local delivery) with low exchange activity ($($ctx.EmailTotal) emails). $actionClause Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))$compWarning$holdWarning"
            $rec.Savings = $reclaimSavings; $rec.Confidence = $recConfidence; $rec.Tier = 2
            return $rec
        }

        return $null
    }
}
