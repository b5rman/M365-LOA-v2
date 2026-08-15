# 270-StaleActivation.ps1 - App activations exist but zero usage in report period
# Matrix: M365 Apps Enterprise/Business have per-device activations
@{
    Tag = 'STALE_ACTIVATION'; Category = 'Stale App Activation'; Tier = 2; Confidence = 'Medium'; Priority = 270
    DependsOn = @('ActivityData', 'ActivationsData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }

        # Must have activations
        if (-not $ctx.ActivatedPlatforms -or $ctx.ActivatedPlatforms -eq '') { return $null }

        # Must have an Apps-bearing SKU
        $appsSkus = @('SPE_E3','SPE_E5','MICROSOFT365_E3','MICROSOFT365_E5',
            'ENTERPRISEPACK','ENTERPRISEPREMIUM','OFFICESUBSCRIPTION',
            'O365_BUSINESS_PREMIUM','SPB','SMB_BUSINESS','O365_BUSINESS',
            'SMB_BUSINESS_PREMIUM','M365_BUSINESS_STANDARD')
        # BF-028: a raw `-in` on the HELD partnumber skips every EEA / no-Teams / HUB / EDU
        # spelling of a suite this list already intends to cover. Resolve through
        # PlanCapabilityAliases for the MEMBERSHIP TEST only -- the held spelling is what the
        # customer actually has, and is what any price or friendly-name lookup must use.
        # Tested held-OR-canonical (not canonical-only) so this can only ever widen: a
        # spelling that matched before still matches even if it is absent from the alias map.
        # cubic PR #153 (P2): the unattended-automation licence aliases to SPE_E3, so the hop
        # would admit it and this scenario would conclude "activated but unused" about a seat
        # whose usage is intentionally unobservable -- a guaranteed false positive. Excluded
        # BEFORE the hop, matching the permanent exclusions in 255 and 256.
        $hasAppsSku = @($ctx.SkuList | Where-Object {
            $_ -notmatch 'Unattended_License' -and (
                ($_ -in $appsSkus) -or ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $appsSkus)
            )
        }).Count -gt 0
        if (-not $hasAppsSku) { return $null }

        # Must have ZERO app usage (not just zero email - zero M365 Apps usage specifically)
        if ($ctx.UsesDesktop -or $ctx.UsesWeb -or $ctx.UsesMobile) { return $null }

        # Suppress if already flagged
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or
            $priorResults.ContainsKey('STALE_SIGNIN') -or $priorResults.ContainsKey('DEVICE_ACCOUNT') -or
            $priorResults.ContainsKey('FRONTLINE') -or $priorResults.ContainsKey('FRONTLINE_RESCUE') -or
            $priorResults.ContainsKey('FRONTLINE_BLOCKED')) { return $null }

        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        # Normalize semicolon-joined platform list to natural English so multi-platform
        # activations read as "Android and Windows" rather than the ambiguous "Android; Windows".
        $_platforms = @($ctx.ActivatedPlatforms -split '\s*;\s*' | Where-Object { $_ })
        $platformsDisplay = switch ($_platforms.Count) {
            0       { $ctx.ActivatedPlatforms }
            1       { $_platforms[0] }
            2       { "$($_platforms[0]) and $($_platforms[1])" }
            default { ($_platforms[0..($_platforms.Count - 2)] -join ', ') + ', and ' + $_platforms[-1] }
        }
        $platformLabel = if ($_platforms.Count -gt 1) { 'multiple platforms (' + $platformsDisplay + ')' } else { $platformsDisplay }
        # Batch 3 Item 9: the suppression list above guarantees this user is NOT
        # dormant/disabled/never-signed-in -- render the activity that proves it, which is
        # exactly the evidence separating "stale device" from "user left". RC2: sign-in
        # part gates on SignInDataLoaded; counters are covered by DependsOn ActivityData.
        $saParts = @()
        # cubic r1: EmailTotal includes passive receives, which the dormant family (040)
        # treats as non-activity -- passive EmailReceive is deliberately excluded here so
        # a receive-only mailbox doesn't read as "the user remains active elsewhere".
        if ($ctx.EmailSend -gt 0) { $saParts += "$($ctx.EmailSend) emails sent" }
        if ($ctx.EmailRead -gt 0) { $saParts += "$($ctx.EmailRead) emails read" }
        if ($ctx.TeamsTotal -gt 0) { $saParts += "$($ctx.TeamsTotal) Teams actions" }
        if ($ctx.ODTotal -gt 0)    { $saParts += "$($ctx.ODTotal) OneDrive actions" }
        if ($ctx.SPTotal -gt 0)    { $saParts += "$($ctx.SPTotal) SharePoint actions" }
        if ($ctx.SignInDataLoaded -and $ctx.LastSignIn) { $saParts += "last interactive sign-in $($ctx.DaysSinceSignIn) days ago" }
        $saContrastNote = if ($saParts.Count -gt 0) { " The user remains active elsewhere ($($saParts -join ', ')), which points to stale device activations rather than an unused account." } else { "" }
        $rec = [Recommendation]::new()
        $rec.Text = "Has M365 Apps activated on $platformLabel but shows zero app usage in the last $rpDays days. The activations may be on devices no longer in active use.$saContrastNote Desktop app access may be worth reviewing for this user."
        $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
