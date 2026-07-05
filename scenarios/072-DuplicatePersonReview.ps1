# 072-DuplicatePersonReview.ps1 - Same-person duplicate account detection (savings=0, informational)
# ctx.DuplicateCandidateUpns is pre-resolved by the orchestrator's per-user loop from the
# Get-DuplicateNameLookup pre-pass (modules/Helpers.psm1) -- this scenario only reacts to
# it, it does not compute the cross-user match itself (a scenario only ever sees its own
# user's context).
@{
    Tag = 'DUPLICATE_PERSON'; Category = 'Duplicate Person Review'; Tier = 2; Confidence = 'Review'; Priority = 72
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if ($ctx.IsGuest -or $ctx.IsRoomOrEquipment -or $ctx.IsPhoneResource -or $ctx.IsSharedMailbox) { return $null }
        if ([string]::IsNullOrEmpty($ctx.DuplicateCandidateUpns)) { return $null }
        # Defer to dormancy scenarios: an account already explained by NEVER_SIGNED_IN/
        # DORMANT/NO_ACTIVITY/etc. doesn't need a second "you have a duplicate" observation
        # stacked on top -- mirrors 280-UsageObservations' identical suppression list, and
        # keeps this scenario's signal on the seemingly-normal twin (the useful case: an
        # active-looking account whose duplicate is a rehire/leaver artifact elsewhere).
        if ($priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('DISABLED_ACCOUNT') -or
            $priorResults.ContainsKey('STALE_SIGNIN')) { return $null }

        $others = $ctx.DuplicateCandidateUpns
        $rec = [Recommendation]::new()
        $rec.Tag = 'DUPLICATE_PERSON'
        $rec.Text = "This account's display name matches another licensed account in the tenant ($others). Common names can coincidentally match -- verify before acting. If this represents the same person (for example a rehire, name change, or a leftover account from a role transition), consolidating to a single account may be worth reviewing. If the other account is inactive, its license cost may already be flagged separately."
        $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        return $rec
    }
}
