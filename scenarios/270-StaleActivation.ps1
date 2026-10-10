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
        # 2026-10-09 route ruling: advice about using or fitting a licence that a booked whole-account route removes is void (Helpers' Test-WholeAccountRouteBooked: savings-aware, no hold-safe reading).
        if (Test-WholeAccountRouteBooked $priorResults) { return $null }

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
        if ($ctx.EmailSend -gt 0) { $saParts += "$(Get-LoaCountPhrase -Count $ctx.EmailSend -Singular 'email' -Plural 'emails') sent" }
        if ($ctx.EmailRead -gt 0) { $saParts += "$(Get-LoaCountPhrase -Count $ctx.EmailRead -Singular 'email' -Plural 'emails') read" }
        if ($ctx.TeamsTotal -gt 0) { $saParts += "$(Get-LoaCountPhrase -Count $ctx.TeamsTotal -Singular 'Teams action')" }
        if ($ctx.ODTotal -gt 0)    { $saParts += "$(Get-LoaCountPhrase -Count $ctx.ODTotal -Singular 'OneDrive action')" }
        if ($ctx.SPTotal -gt 0)    { $saParts += "$(Get-LoaCountPhrase -Count $ctx.SPTotal -Singular 'SharePoint action')" }
        if ($ctx.SignInDataLoaded -and $ctx.LastSignIn) { $saParts += "last interactive sign-in $(Get-LoaCountPhrase -Count $ctx.DaysSinceSignIn -Singular 'day') ago" }
        # Hoisted above the contrast note, which needs it (Fable round-4 PR 2 review): the
        # "points to stale device activations" inference needs the measured zero-usage half --
        # on an unread run, active-elsewhere only rules out "user left" and must not restate
        # the conclusion the hedge below declares unestablishable.
        $m365AppMeasured270 = $tenant -and $tenant.ContainsKey('AvailableData') -and
                              (@($tenant.AvailableData) -contains 'M365AppUsageData')
        $saContrastNote = if ($saParts.Count -gt 0) {
            if ($m365AppMeasured270) {
                " The user remains active elsewhere ($($saParts -join ', ')), which points to stale device activations rather than an unused account."
            } else {
                " The user remains active elsewhere ($($saParts -join ', ')), which shows the account itself remains in use."
            }
        } else { "" }
        # BF-168 (RC2): the :38 gate and the sentence below both rest on
        # ctx.UsesDesktop / UsesWeb / UsesMobile, which UserContext leaves $false for EVERY
        # user when the m365AppDetail report did not download (UserContext.psm1:126-146 sets
        # them only inside `if ($app)`). DependsOn cannot express this -- 'ActivationsData'
        # and the four 'ActivityData' reports are separate ReportLoadStatus keys from
        # m365AppDetail -- so the report-level 'M365AppUsageData' token is checked here.
        # 280:110 is the shape this copies (text swap, no suppression); 095:316 is the second
        # precedent. Savings is 0 on both arms, so nothing rides on the choice financially --
        # but the activations half of the finding IS measured and stays actionable, which is
        # why the card survives rather than being suppressed.
        #
        # REPORT-level token, never ctx.M365App or the per-user 'M365AppPlatform' token: an
        # activated-but-idle user legitimately has no m365AppDetail row on a LOADED report, so
        # per-user absence is a measured zero and keying on it would delete the whole finding
        # (BF-109). Sibling 271 does key per-user, but its output is already a truthful
        # cannot-confirm statement -- it is NOT an instance of this class, leave it alone.
        #
        # Confidence follows the text. Both precedents sit at Review on their hedged arm, and
        # asserting Medium on a premise the run could not establish is itself the defect -- a
        # text swap alone would leave the confidence chip contradicting the sentence.
        $usageClaim270 = if ($m365AppMeasured270) {
            "but shows zero app usage in the last $rpDays days. The activations may be on devices no longer in active use."
        } else {
            "but app usage could not be measured this run (the Microsoft 365 Apps usage report was not collected), so whether those activations are still in use could not be established -- verify app usage before acting."
        }
        $rec = [Recommendation]::new()
        $rec.Text = "Has M365 Apps activated on $platformLabel $usageClaim270$saContrastNote Desktop app access may be worth reviewing for this user."
        $rec.Savings = 0; $rec.Confidence = if ($m365AppMeasured270) { 'Medium' } else { 'Review' }; $rec.Tier = 2
        return $rec
    }
}
