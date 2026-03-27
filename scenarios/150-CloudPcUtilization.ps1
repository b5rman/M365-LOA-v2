# 150-CloudPcUtilization.ps1 — Cloud PC utilization review
# Source: M365-LOA.ps1 lines 6233-6326
@{
    Tag = 'CLOUD_PC'; Category = 'Cloud PC Review'; Tier = 2; Confidence = 'Medium'; Priority = 150
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.HasCpcEnterprise) { return $null }
        if (-not $ctx.IsLicensed) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # Never signed in to Cloud PC
        if ($ctx.CpcNeverSignedIn) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'CPC_NEVER_SIGNED_IN'
            $rec.Text = "DORMANT CLOUD PC - Cloud PC Enterprise license assigned but device was never signed into. Review whether the Cloud PC is still needed."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }
        # Low utilization
        elseif ($null -ne $ctx.CpcUsageHours -and $ctx.CpcUsageHours -lt 10) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'CPC_LOW_USAGE'
            $rec.Text = "LOW CLOUD PC USAGE - Cloud PC Enterprise assigned with only $([math]::Round($ctx.CpcUsageHours, 1)) connection hours in the report period. Consider whether the Cloud PC is still needed or can be downsized."
            $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
            $results.Add($rec)
        }
        # Dormant Cloud PC (high days since sign-in)
        elseif ($null -ne $ctx.CpcDaysSinceSignIn -and $ctx.CpcDaysSinceSignIn -gt 30) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'CPC_DORMANT'
            $rec.Text = "DORMANT CLOUD PC - Cloud PC Enterprise assigned but last sign-in was $($ctx.CpcDaysSinceSignIn) days ago. Review whether the Cloud PC is still needed."
            $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
