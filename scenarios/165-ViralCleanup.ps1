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
        return $rec
    }
}
