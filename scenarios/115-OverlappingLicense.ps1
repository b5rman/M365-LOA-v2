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
            $rec.Text = "$($ctx.OverlappingSkus) assigned both directly and via group ($($ctx.LicenseGroups)). No cost impact (Microsoft deduplicates). Removing the direct assignment would simplify administration -- verify the direct assignment doesn't enable service plans the group assignment disables before removing it."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($ctx.LicenseErrors) {
            # Tailor the guidance by error code where we can -- LicenseErrors is a
            # "PARTNUM: ErrorCode" list (semicolon-joined across multiple assignments).
            # Only Dependency/MutuallyExclusive violations are genuinely group-configuration
            # issues; the other common codes point at a different remediation entirely.
            $errorGuidance = if ($ctx.LicenseErrors -match 'ProhibitedInUsageLocationViolation') {
                'set the user''s usage location to a country where the SKU is available'
            } elseif ($ctx.LicenseErrors -match 'CountViolation') {
                'purchase additional licenses or reassign from an unused seat'
            } elseif ($ctx.LicenseErrors -match 'MutuallyExclusiveViolation|DependencyViolation') {
                'review conflicting or dependent service plans in the group-based licensing configuration'
            } else {
                'review group-based licensing in Entra ID'
            }
            $rec = [Recommendation]::new()
            $rec.Tag = 'LICENSE_ERROR'
            $rec.Text = "License assignment failed: $($ctx.LicenseErrors). Typical path: $errorGuidance."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
