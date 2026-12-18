# 281-OverlappingLicense.ps1 - Direct + Group overlap and license errors
# Source: M365-LOA.ps1 lines 4552-4562
@{
    Tag = 'OVERLAPPING'; Category = 'Overlapping License'; Tier = 2; Confidence = 'High'; Priority = 281
    DependsOn = @()
    # Renumbered from 115 on 2026-09-03 (run 20260903_135829). Both arms below book
    # Savings 0 at Tier 2 -- this is a hygiene card -- yet at Priority 115 it won the
    # PRIMARY slot over every money-bearing right-sizer numbered above it, so 568.80 of
    # Tier-2 Cloud PC downsize money (150) read as "Quick Wins" on that run. A savings-0
    # informational card must never outrank a money-bearing finding; 273-DuplicatePersonReview
    # was renumbered from 072 for exactly the same reason. 281 sits above
    # 278-BundleOpportunity, the last scenario that books money, and above 279/280 so the
    # informational band keeps its file order. Nothing reads priorResults['OVERLAPPING'] or
    # ['LICENSE_ERROR'], and ScenarioEngine orders by Priority rather than file name, so the
    # move changes only which card can win the primary slot.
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
        #
        # Audit finding 33: the card is written ONLY for the part numbers whose direct assignment is
        # PROVEN removable (ctx.RemovableDirectPartNums, Get-LoaRemovableDirectLicense): a healthy, named
        # group assignment keeps every service plan the direct one enables. ctx.HasOverlap is descriptive
        # and no longer decides anything here -- it is true as well where the group leg is in error or
        # disabled, or switches off a plan the direct assignment enables, and there removing the direct
        # licence takes service from the user. OVERLAPPING joins an executable EUR 0 hygiene package
        # ("Remove group-shadowed assignments"), so an unproven overlap writes no card at all: the path
        # stays in the CSV's 'License Assignment' / 'Overlapping Licenses' columns as description. A row
        # with one safe and one unsafe part number names the safe one only, with the group(s) that keep it.
        $removableParts = @($ctx.RemovableDirectPartNums | Where-Object { $_ })
        if ($removableParts.Count -gt 0 -and -not (Test-DisabledForRemoval $priorResults)) {
            $removableGroups = [System.Collections.Generic.List[string]]::new()
            # A licence kept by several healthy groups is covered by them TOGETHER (a plan one switches off counts as kept
            # when another enables it), so no single group need enable every plan: the sentence then says so.
            # The list holds one entry per group; two groups that share a display name are two entries and print once.
            $jointCover281 = $false
            foreach ($part in $removableParts) {
                $names = if ($ctx.RemovableDirectGroupsBySku -and $ctx.RemovableDirectGroupsBySku.ContainsKey($part)) { @($ctx.RemovableDirectGroupsBySku[$part]) } else { @() }
                if (@($names | Where-Object { $_ }).Count -gt 1) { $jointCover281 = $true }
                foreach ($name in $names) { if ($name -and -not $removableGroups.Contains($name)) { $removableGroups.Add($name) } }
            }
            $removableNames = if ($ctx.RemovableDirectSkus) { $ctx.RemovableDirectSkus } else { $removableParts -join '; ' }
            $groupNote = if ($removableGroups.Count -gt 0) { " ($(($removableGroups | Sort-Object) -join '; '))" } else { '' }
            $coverNote281 = if ($jointCover281) {
                'At audit time the group assignments named were active, without errors, and together enabled every service plan the direct assignment enables.'
            } else {
                'At audit time the group assignment was active, without errors, and enabled every service plan the direct assignment enables.'
            }
            $rec = [Recommendation]::new()
            $rec.Text = "$removableNames assigned both directly and via group$groupNote. No cost impact (Microsoft deduplicates). $coverNote281 Removing the direct assignment would simplify administration -- verify the direct assignment doesn't enable service plans the group assignment disables before removing it."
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
            $rec.Text = "License assignment failed: $(Format-LoaLicenseList $ctx.LicenseErrors -Errors). Typical path: $errorGuidance."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
