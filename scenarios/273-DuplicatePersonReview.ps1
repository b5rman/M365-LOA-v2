# 273-DuplicatePersonReview.ps1 - Same-person duplicate account detection (savings=0, informational)
# ctx.DuplicateCandidateUpns is pre-resolved by the orchestrator's per-user loop from the
# Get-DuplicateNameLookup pre-pass (modules/Helpers.psm1) -- this scenario only reacts to
# it, it does not compute the cross-user match itself (a scenario only ever sees its own
# user's context).
@{
    Tag = 'DUPLICATE_PERSON'; Category = 'Duplicate Person Review'; Tier = 2; Confidence = 'Review'; Priority = 273
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if ($ctx.IsGuest -or $ctx.IsRoomOrEquipment -or $ctx.IsPhoneResource -or $ctx.IsSharedMailbox) { return $null }
        if ([string]::IsNullOrEmpty($ctx.DuplicateCandidateUpns)) { return $null }
        # Defer to 010 when it already claimed this account for license removal (not
        # just the raw DISABLED_ACCOUNT tag -- Test-DisabledForRemoval also covers 010's
        # DISABLED_ACCOUNT_REVIEW / DISABLED_SHARED_MAILBOX / INACTIVE_HOLD variants).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Kiosk/device-fleet accounts routinely share identical display names (e.g.
        # "Reception iPad" x3), which Get-DuplicateNameLookup will cluster -- without
        # this guard, this scenario emits noisy false "duplicate person" recs on device fleets.
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }
        # Defer to dormancy scenarios: an account already explained by NEVER_SIGNED_IN/
        # DORMANT/NO_ACTIVITY/etc. doesn't need a second "you have a duplicate" observation
        # stacked on top -- shares the dormancy-tag deference list (plus DEVICE_ACCOUNT
        # above) with 280-UsageObservations, and keeps this scenario's signal on the
        # seemingly-normal twin (the useful case: an active-looking account whose
        # duplicate is a rehire/leaver artifact elsewhere). DORMANT_ADMIN and
        # AUTOMATION_ACCOUNT are included because 040-Dormant emits them INSTEAD OF the
        # base DORMANT tag for those sub-cases (they "win over base"), so checking only
        # DORMANT would miss them and let this scenario fire a redundant rec on an
        # account 040 already fully explained.
        if ($priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('STALE_SIGNIN') -or $priorResults.ContainsKey('DORMANT_ADMIN') -or
            $priorResults.ContainsKey('AUTOMATION_ACCOUNT')) { return $null }

        $others = $ctx.DuplicateCandidateUpns
        # Admin/productivity account pairing (2026-07-16, real-tenant finding): a genuine
        # tenant pattern is a deliberate SEPARATE admin account for privileged work next to
        # the person's normal productivity account (e.g. eralp/admeralp, frlen/admfrlen) --
        # exactly the separation 060-AdminReview recommends, not a duplicate to consolidate.
        # This scenario only ever sees ctx (the CURRENT account) -- it has no visibility into
        # the matched candidate's own IsAdmin flag (DuplicateCandidateUpns is UPN strings only)
        # -- so the two sides get different confidence: the admin side (this account) can name
        # the likely pairing directly; the non-admin side can only hedge generically since it
        # cannot see whether the OTHER account is the admin half of the pair.
        # 2026-07-27 deliverable review (Bruno): compressed from 5 sentences to 3 -- the
        # coincidence hedge merged into the pairing sentence, and the "may already be
        # flagged separately" meta-sentence dropped entirely.
        $pairingNote = if ($ctx.IsAdmin) {
            " A deliberate admin/productivity pairing (a separate admin account for privileged work) needs no action -- that separation is recommended practice; coincidental name matches also happen, so verify before acting."
        } else {
            " A deliberate admin/user pairing for the same person needs no action -- that separation is recommended practice; coincidental name matches also happen, so verify before acting."
        }
        $rec = [Recommendation]::new()
        $rec.Tag = 'DUPLICATE_PERSON'
        $rec.Text = "This account's display name matches another licensed account in the tenant ($others).$pairingNote If both belong to the same person (rehire, name change, or a leftover account), consolidating to a single account may be worth reviewing."
        $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        return $rec
    }
}
