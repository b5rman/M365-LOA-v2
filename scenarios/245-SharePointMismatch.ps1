# 245-SharePointMismatch.ps1 - E3/E5 user with zero SharePoint activity
# Matrix: E3/E5 include SharePoint Plan 2; supports downgrade evidence
@{
    Tag = 'SPO_PLAN_MISMATCH'; Category = 'SharePoint Underutilization'; Tier = 2; Confidence = 'Review'; Priority = 245
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }

        # Only E3/E5 enterprise suites with SharePoint Plan 2
        $spPlan2Suites = @('SPE_E3','SPE_E5','MICROSOFT365_E3','MICROSOFT365_E5',
            'ENTERPRISEPACK','ENTERPRISEPREMIUM','ENTERPRISEPREMIUM_NOPSTNCONF')
        $hasSPPlan2 = @($ctx.SkuList | Where-Object { $_ -in $spPlan2Suites }).Count -gt 0
        if (-not $hasSPPlan2) { return $null }

        # Check for zero SharePoint activity
        if ($ctx.SPTotal -gt 0) { return $null }

        if (-not $ctx.IsAccountEnabled) { return $null }
        # Suppress if already flagged for Tier 1 removal or frontline
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('NEVER_SIGNED_IN') -or
            $priorResults.ContainsKey('FRONTLINE') -or $priorResults.ContainsKey('FRONTLINE_RESCUE') -or
            $priorResults.ContainsKey('FRONTLINE_BLOCKED')) { return $null }

        # Suppress when user is anchored to E5 by active E5-exclusive workloads
        # In these cases "zero SharePoint" is noise — the user needs E5 regardless
        if ($ctx.TeamsCalls -gt 0) { return $null }           # Active Teams Phone/PSTN
        if ($ctx.UsesDesktop) { return $null }                 # Desktop app activations (E3+ feature)

        $skuName = Resolve-SkuFriendlyName ($ctx.SkuList | Where-Object { $_ -in $spPlan2Suites } | Select-Object -First 1)
        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        $rec = [Recommendation]::new()
        $rec.Text = "SHAREPOINT UNDERUTILIZATION - holds $skuName which includes SharePoint Plan 2, but shows zero SharePoint activity (no files viewed, edited, or shared) in the last $rpDays days. If SharePoint collaboration is not part of this user's workflow, a license with fewer collaboration features may be more cost-effective. This observation supports a broader right-sizing review."
        $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        return $rec
    }
}
