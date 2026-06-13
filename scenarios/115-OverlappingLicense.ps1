# 115-OverlappingLicense.ps1 - Direct + Group overlap and license errors
# Source: M365-LOA.ps1 lines 4552-4562
@{
    Tag = 'OVERLAPPING'; Category = 'Overlapping License'; Tier = 2; Confidence = 'High'; Priority = 115
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # The removal guard applies ONLY to the overlap path: an admin-hygiene note is
        # noise on an account 010 already flags for license REMOVAL. The LICENSE_ERROR
        # path below stays -- a broken assignment on a disabled account is a real
        # data-quality finding (010's savings figure may not be realizable). A
        # SHARED_MAILBOX_HOLD account (kept licensed for a hold) is not removal, so its
        # overlap hygiene note still shows.
        if ($ctx.HasOverlap -and -not (Test-DisabledForRemoval $priorResults)) {
            $rec = [Recommendation]::new()
            $rec.Text = "$($ctx.OverlappingSkus) assigned both directly and via group ($($ctx.LicenseGroups)). No cost impact (Microsoft deduplicates). Removing the direct assignment would simplify administration."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($ctx.LicenseErrors) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'LICENSE_ERROR'
            $rec.Text = "License assignment failed: $($ctx.LicenseErrors). Review group-based licensing in Entra ID."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
