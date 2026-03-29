# 116-CloudLicensingHealth.ps1 — Trial licenses, capacity queue, assignment sync errors
# Source: M365-LOA.ps1 lines 5672-5701
# Uses Cloud Licensing API data already collected by SkuInventory
@{
    Tag = 'CLOUD_LICENSING'; Category = 'Cloud Licensing Health'; Tier = 3; Confidence = 'High'; Priority = 116
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $tenant.ContainsKey('CloudLicensingLoaded') -or -not $tenant.CloudLicensingLoaded) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $cloudData = $tenant.CloudLicensingData
        $upn = $ctx.UPN

        # Check for trial licenses on this user's SKUs
        if ($cloudData) {
            foreach ($sku in $ctx.SkuList) {
                if ($cloudData.ContainsKey($sku)) {
                    $skuData = $cloudData[$sku]
                    if ($skuData.IsTrial) {
                        $daysLeft = if ($skuData.NextLifecycle) {
                            try { [int]((Get-Date $skuData.NextLifecycle) - (Get-Date)).TotalDays } catch { 999 }
                        } else { 999 }
                        $skuName = Resolve-SkuFriendlyName $sku
                        $rec = [Recommendation]::new()
                        $rec.Tag = 'TRIAL_LICENSE'
                        $daysNote = if ($daysLeft -lt 0) { " (expired $([math]::Abs($daysLeft)) days ago)" } elseif ($daysLeft -lt 999) { " ($daysLeft days remaining)" } else { "" }
                        $rec.Text = "TRIAL LICENSE — $skuName is on a trial subscription$daysNote. Plan for conversion to a paid subscription or migration to an alternative SKU before the trial expires."
                        $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 3
                        $results.Add($rec)
                    }
                }
            }
        }

        # Note: ClAssignmentErrors is keyed by Entra object ID, not UPN.
        # Per-user matching requires idToUpn mapping which is not available in scenario context.
        # Assignment errors are surfaced at the tenant level in the executive summary instead.

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
