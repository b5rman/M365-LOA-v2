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
        $rec = [Recommendation]::new()
        $rec.Text = "Viral/exploratory license(s) ($viralNames) are assigned alongside a paid productivity suite. These can cause provisioning conflicts in Entra ID. Removing the viral assignment(s) is worth considering."
        $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
        return $rec
    }
}
