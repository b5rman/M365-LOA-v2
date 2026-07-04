# 116-CloudLicensingHealth.ps1 - Trial licenses, capacity queue, assignment sync errors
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
                        # TryParse Invariant/RoundtripKind (mirrors SkuInventory.psm1's
                        # Get-TenantSkuInventory NextLifecycle handling): a bare Get-Date cast
                        # is culture-sensitive and can silently misparse or fail on this same
                        # raw Graph nextLifecycleDate string, masking trial-expiry urgency.
                        $daysLeft = 999
                        if ($skuData.NextLifecycle) {
                            $_lcDate = [datetime]::MinValue
                            if ([datetime]::TryParse([string]$skuData.NextLifecycle, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$_lcDate)) {
                                $daysLeft = [int]($_lcDate - [datetime]::UtcNow).TotalDays
                            }
                        }
                        $skuName = Resolve-SkuFriendlyName $sku
                        $rec = [Recommendation]::new()
                        $rec.Tag = 'TRIAL_LICENSE'
                        $daysNote = if ($daysLeft -lt 0) { " (expired $([math]::Abs($daysLeft)) days ago)" } elseif ($daysLeft -lt 999) { " ($daysLeft days remaining)" } else { "" }
                        $rec.Text = "$skuName is on a trial subscription$daysNote. Plan for conversion to a paid subscription or migration to an alternative SKU before the trial expires."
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
