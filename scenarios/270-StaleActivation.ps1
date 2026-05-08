# 270-StaleActivation.ps1 - App activations exist but zero usage in report period
# Matrix: M365 Apps Enterprise/Business have per-device activations
@{
    Tag = 'STALE_ACTIVATION'; Category = 'Stale App Activation'; Tier = 2; Confidence = 'Medium'; Priority = 270
    DependsOn = @('ActivityData')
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
            'SMB_BUSINESS_PREMIUM','M365_BUSINESS_PREMIUM')
        $hasAppsSku = @($ctx.SkuList | Where-Object { $_ -in $appsSkus }).Count -gt 0
        if (-not $hasAppsSku) { return $null }

        # Must have ZERO app usage (not just zero email - zero M365 Apps usage specifically)
        if ($ctx.UsesDesktop -or $ctx.UsesWeb -or $ctx.UsesMobile) { return $null }

        # Suppress if already flagged
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('NEVER_SIGNED_IN') -or
            $priorResults.ContainsKey('STALE_SIGNIN') -or $priorResults.ContainsKey('DEVICE_ACCOUNT') -or
            $priorResults.ContainsKey('FRONTLINE') -or $priorResults.ContainsKey('FRONTLINE_RESCUE') -or
            $priorResults.ContainsKey('FRONTLINE_BLOCKED')) { return $null }

        $reportPeriod = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod } else { 'D90' }
        $rec = [Recommendation]::new()
        $rec.Text = "Has M365 Apps activated on $($ctx.ActivatedPlatforms) but shows zero app usage in $reportPeriod. The activations may be on devices no longer in active use. Desktop app access may be worth reviewing for this user. Annual license cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))"
        $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
