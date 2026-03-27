# 115-OverlappingLicense.ps1 — Direct + Group overlap and license errors
# Source: M365-LOA.ps1 lines 4552-4562
@{
    Tag = 'OVERLAPPING'; Category = 'Overlapping License'; Tier = 2; Confidence = 'High'; Priority = 115
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        if ($ctx.HasOverlap) {
            $rec = [Recommendation]::new()
            $rec.Text = "OVERLAPPING LICENSE - $($ctx.OverlappingSkus) assigned both directly and via group ($($ctx.LicenseGroups)). No cost impact (Microsoft deduplicates). Consider removing the direct assignment for cleaner administration."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($ctx.LicenseErrors) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'LICENSE_ERROR'
            $rec.Text = "LICENSING ERROR - license assignment failed: $($ctx.LicenseErrors). Review group-based licensing in Entra ID."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
