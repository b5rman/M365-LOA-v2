# SliceConsumerGuard.Tests.ps1 -- issue #296.
#
# Column 98 ('Savings Breakdown') holds RAW, pre-cap, pre-Tier-1-override per-tag figures.
# OutputWriter.psm1 says so itself: "an attribution hint for RemediationEngine/consumers,
# NOT a reconciling partition". That is deliberate and must not be "fixed" in the data.
#
# The risk this guard closes: SummaryEngine reads those slices for a small allow-list of
# display rows ($tagSliceSavings). When a tag can co-fire with ANOTHER full-cost Tier-1
# removal on the same row, only one of them wins the row total (the cap takes the MAX),
# so BOTH slices are the full licence cost and summing them double-counts. Observed on
# run 20260912_092004: 3 seats where two full-cost Tier-1 removals co-fired and the
# slices summed to exactly 2x the licence. Nothing reported those tags, so no figure was
# wrong -- but nothing prevented it either.
#
# Both lists below are PARSED FROM SOURCE, never duplicated, so they cannot drift.

BeforeDiscovery {
    $script:sliceSource   = Get-Content "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Raw
    $script:removalSource = Get-Content "$PSScriptRoot\..	ests\Scenarios.Tests.ps1" -Raw
}

Describe 'Savings Breakdown slice consumers (#296)' {

    BeforeAll {
        $summaryPath = Join-Path $PSScriptRoot '..\modules\SummaryEngine.psm1'
        $scenarioTestPath = Join-Path $PSScriptRoot 'Scenarios.Tests.ps1'
        $script:summaryText = Get-Content $summaryPath -Raw
        $script:scenarioTestText = Get-Content $scenarioTestPath -Raw

        # Every tag passed to $tagSliceSavings, parsed from the real call sites.
        $script:sliceTags = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
        foreach ($m in [regex]::Matches($script:summaryText, '\$tagSliceSavings\s+@\(([^)]*)\)')) {
            foreach ($t in [regex]::Matches($m.Groups[1].Value, "'([A-Z0-9_]+)'")) {
                [void]$script:sliceTags.Add($t.Groups[1].Value)
            }
        }

        # The suite's canonical full-cost removal tags, parsed from the same-seat matrix guard.
        $script:removalTags = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
        $rm = [regex]::Match($script:scenarioTestText, '\$script:ssmRemovalTags\s*=\s*@\((?<body>[^)]*)\)')
        foreach ($t in [regex]::Matches($rm.Groups['body'].Value, "'([A-Z0-9_]+)'")) {
            [void]$script:removalTags.Add($t.Groups[1].Value)
        }

        # Tags that are BOTH slice-read and full-cost removals. Each one needs a reason
        # its slice is safe to sum; adding to this list is the review gate, not a formality.
        #   SHARED_MAILBOX     -- the exec row excludes RETAIN/HOLD carriers via
        #                         $tagCountExcluding, and 020's Tier-1 arm is the only
        #                         full-cost branch, so the slice is the row's own figure.
        #   NON_HUMAN_PREMIUM  -- 025 prices the WHOLE account and stamps every priced SKU,
        #                         so a co-firing sibling stands down rather than co-booking.
        $script:reviewedExceptions = @('NON_HUMAN_PREMIUM', 'SHARED_MAILBOX')
    }

    It 'parses both lists from source and finds them non-empty' {
        # Non-vacuity: a regex that silently matched nothing would make every test below pass.
        $script:sliceTags.Count | Should -BeGreaterThan 10 -Because 'the $tagSliceSavings call sites must be found'
        $script:removalTags.Count | Should -BeGreaterThan 10 -Because '$ssmRemovalTags must be found in Scenarios.Tests.ps1'
        $script:sliceTags | Should -Contain 'E1_TO_BASIC'
        $script:removalTags | Should -Contain 'NEVER_SIGNED_IN'
    }

    It 'reads no full-cost removal tag through a slice without a reviewed exception' {
        $risky = @($script:sliceTags | Where-Object { $script:removalTags.Contains($_) })
        $unreviewed = @($risky | Where-Object { $_ -notin $script:reviewedExceptions })
        $unreviewed | Should -BeNullOrEmpty -Because (
            'a tag that can co-fire with another full-cost Tier-1 removal has a slice equal to the ' +
            'whole licence on BOTH recs, so summing it double-counts. If a new $tagSliceSavings row ' +
            'needs one, prove the slice equals that row own contribution and add it to ' +
            '$reviewedExceptions with the reason -- see issue #296.')
    }

    It 'keeps the reviewed-exception list honest in both directions' {
        # A stale exception is as bad as a missing one: it hides the next real case.
        foreach ($e in $script:reviewedExceptions) {
            $script:sliceTags.Contains($e) | Should -BeTrue -Because "$e is listed as a reviewed slice exception but nothing reads its slice any more"
            $script:removalTags.Contains($e) | Should -BeTrue -Because "$e is listed as a reviewed slice exception but is no longer a full-cost removal tag"
        }
    }
}
