# 165-ViralCleanup.ps1 - Viral/exploratory license alongside paid suite
# Source: M365-LOA.ps1 lines 4801-4813
@{
    Tag = 'VIRAL_CLEANUP'; Category = 'Viral Cleanup'; Tier = 2; Confidence = 'High'; Priority = 165
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer to 010 when it claimed this account for license removal (not SHARED_MAILBOX_HOLD).
        if (Test-DisabledForRemoval $priorResults) { return $null }

        $viralSkus = @("TEAMS_EXPLORATORY","POWERAPPS_VIRAL","FLOW_P2_VIRAL","TEAMS_FREE")
        $userViralSkus = @($ctx.SkuList | Where-Object { $_ -in $viralSkus })
        if ($userViralSkus.Count -eq 0) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }

        $suiteIncludes = $tenant.SkuData.SuiteIncludes
        $addOnBundles  = $tenant.SkuData.AddOnBundles
        $hasPaidSuite = @($ctx.SkuList | Where-Object {
            $suiteIncludes.ContainsKey($_) -and -not $addOnBundles.Contains($_) -and $_ -notin $viralSkus
        }).Count -gt 0
        if (-not $hasPaidSuite) { return $null }

        # Audit finding 45: a trial with Teams is safe to remove only where a paid license that stays is shown to keep Teams. Otherwise
        # those licenses leave the cleanup card, whose remediation package removes what it names, for a review card that has no package.
        # Teams activity is not read: an account without a meeting can still need Teams.
        $teamsTrials = @($userViralSkus | Where-Object { $_ -in @('TEAMS_EXPLORATORY', 'TEAMS_FREE') })
        $transition = $null
        if ($teamsTrials.Count -gt 0) {
            $retained = Get-LoaRetainedTeamsState -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus $userViralSkus
            if ($retained.State -ne 'Kept') {
                $userViralSkus = @($userViralSkus | Where-Object { $_ -notin $teamsTrials })
                $transitionParts = @(
                    "The account holds $(Format-LicenseNameList -Skus $teamsTrials), $(if ($teamsTrials.Count -eq 1) { 'a trial or free license' } else { 'trial or free licenses' }) with Teams."
                    if ($retained.PlanOff.Count -gt 0) { "$(Get-SwitchedOffPlanClause -Skus $retained.PlanOff -Token 'TEAMS1')." }
                    if ($retained.Claimed.Count -gt 0) { "Another assessment on this account proposes to remove or replace $(Format-LicenseNameList -Skus $retained.Claimed)." }
                    if ($retained.Unread.Count -gt 0) { "The audit did not read which plans are switched off in $(Format-LicenseNameList -Skus $retained.Unread)." }
                    if ($retained.Undescribed.Count -gt 0) { "The audit has no complete plan list for $(Format-LicenseNameList -Skus $retained.Undescribed)." }
                    if ($retained.State -eq 'Unknown') { 'Whether a paid license that stays provides Teams could not be established.' }
                    else {
                        if ($retained.RoomDevice.Count -gt 0) { 'A Teams Rooms license covers a meeting-room device, not a person.' }
                        'No paid license that stays is shown to provide Teams.'
                    }
                    'If the account still needs Teams, consider verifying or assigning a license with Teams first, and removing the trial only after that.'
                    'Check also which license gives the account its OneDrive and SharePoint rights, because these can end with the trial.'
                )
                $transition = [Recommendation]::new()
                $transition.Tag = 'TEAMS_TRIAL_TRANSITION'
                $transition.Category = 'Teams Trial Transition'
                $transition.Text = $transitionParts -join ' '
                $transition.Savings = 0; $transition.Confidence = 'Review'; $transition.Tier = 2
                # 165 runs before the cards that book money: at its own priority this card would name the row over a real saving.
                $transition.Priority = 9999
                $transition.Metadata['RemediationIneligible'] = $true
                if ($userViralSkus.Count -eq 0) { return $transition }
            }
        }

        $viralNames = ($userViralSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "

        # SIG-09 (signal sweep 2026-08-28): "can cause provisioning conflicts" is a
        # hypothesis, and the run records whether one is happening right now --
        # ctx.LicenseErrors carries per-SKU "<PARTNUM>: <errorCode>" entries from
        # licenseAssignmentStates. An error naming a held viral SKU raises the sentence
        # from hypothesis to observed failure, quoting the code. The measured-NEGATIVE arm
        # ("no assignment error is currently reported") is deliberately withheld:
        # UserContext.psm1:572/582 leaves LicenseErrors '' both when the states came back
        # clean AND when no assignment states came back at all, so an empty string is not
        # a measured clean read -- the hypothesis wording stays for that whole population.
        $vcViralErrors = @($ctx.LicenseErrors -split ';\s*' | Where-Object {
            $_ -and ($_ -split ':', 2)[0].Trim() -in $userViralSkus
        } | ForEach-Object { $_.Trim() })
        $vcConflictSentence = if ($vcViralErrors.Count -gt 0) {
            "A license assignment error is currently reported on this account ($(Format-LoaLicenseList ($vcViralErrors -join '; ') -Errors)) -- the provisioning conflict this class of license can cause is being observed now, not just possible."
        } else {
            "These can cause provisioning conflicts in Entra ID."
        }
        # Second half of SIG-09: a group-assigned license cannot be removed from the user,
        # so the action is keyed on the assignment path. Only 'Group'/'Both' are safe to
        # read as measured -- UserContext defaults the path to 'Direct' when no assignment
        # states came back (the SIG-08 trap), so 'Direct' keeps today's wording and claims
        # nothing about how the assignment was made.
        # PR #221 (CodeRabbit): both measured-path arms lead with the house advisory
        # predicate ("is worth considering") -- the group fact is a MECHANICAL note about
        # where a change is made, never a presupposition that the removal happens.
        $vcActionSentence = if ($ctx.LicenseAssignmentPath -eq 'Group') {
            "This account's licenses are assigned through group-based licensing ($($ctx.LicenseGroups)) -- removing the viral assignment(s) is worth considering, and that change is made on the assigning group, not on this user."
        } elseif ($ctx.LicenseAssignmentPath -eq 'Both') {
            "Removing the viral assignment(s) is worth considering -- note that some of this account's licenses are group-assigned ($($ctx.LicenseGroups)), and a group-assigned license change is made on the group, not on the user."
        } else {
            "Removing the viral assignment(s) is worth considering."
        }
        $rec = [Recommendation]::new()
        $rec.Text = "Viral/exploratory license(s) ($viralNames) are assigned alongside a paid productivity suite. $vcConflictSentence $vcActionSentence"
        $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
        if ($transition) { return @($rec, $transition) }
        return $rec
    }
}
