# ScenarioTagScanner.psm1 -- shared scenario .Tag-literal scanner for test files.
# Used by tests/RemediationEngine.Tests.ps1 (RemediationActions drift guard) and
# tests/TagDisplay.Tests.ps1 (reverse lockstep) so the two can never silently
# diverge on how a .Tag line is parsed -- fixing/extending the pattern here
# changes every consumer at once (review 2026-07, CodeRabbit PR #20 finding).

# Plain rec-level assignment: $rec.Tag = 'X'
$script:PlainTagRx = "\.Tag\s*=\s*'([A-Z0-9_]+)'"

# Conditional-expression assignment: $rec.Tag = if (...) { 'X' } else { 'Y' }
# (e.g. 150-CloudPcUtilization.ps1's CPC tags). No quote follows '=' directly,
# so the plain pattern above never matches the line at all -- both branch
# literals must be captured by this second pass.
$script:ConditionalTagRx = "\.Tag\s*=\s*if\b[^\n]*?\{\s*'([A-Z0-9_]+)'\s*\}\s*else\s*\{\s*'([A-Z0-9_]+)'\s*\}"

# Scenario-level top `Tag = 'X'` hashtable key, which ScenarioEngine backfills
# onto any rec that leaves its own .Tag unset.
$script:TopLevelTagRx = "^\s*Tag\s*=\s*'([A-Z0-9_]+)'"

function Get-ScenarioTagCandidatesInLine {
    <#
    .SYNOPSIS
        Returns every rec-level .Tag literal candidate on one line of scenario
        source (0, 1, or 2 -- a conditional assignment yields both branches).
    #>
    param([string]$Line)
    $candidates = [System.Collections.Generic.List[string]]::new()
    $tm = [regex]::Match($Line, $script:PlainTagRx)
    if ($tm.Success) { $candidates.Add($tm.Groups[1].Value) }
    $cm = [regex]::Match($Line, $script:ConditionalTagRx)
    if ($cm.Success) { $candidates.Add($cm.Groups[1].Value); $candidates.Add($cm.Groups[2].Value) }
    return $candidates
}

function Get-ScenarioTopLevelTag {
    <#
    .SYNOPSIS
        Returns a scenario file's top-level `Tag = 'X'` hashtable key (the first
        match across the given lines), or $null if none is found.
    #>
    param([string[]]$Lines)
    foreach ($l in $Lines) {
        $m = [regex]::Match($l, $script:TopLevelTagRx)
        if ($m.Success) { return $m.Groups[1].Value }
    }
    return $null
}

function Get-AllEmittedScenarioTags {
    <#
    .SYNOPSIS
        Scans every scenarios\*.ps1 file under $ScenarioDir and returns the union
        of every tag literal reachable on a fired Recommendation: rec-level .Tag
        (plain or conditional) plus the scenario-level top-level Tag fallback
        that ScenarioEngine backfills when a rec leaves .Tag unset.
    #>
    param([Parameter(Mandatory)][string]$ScenarioDir)
    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($file in (Get-ChildItem $ScenarioDir -Filter '*.ps1')) {
        $lines = Get-Content $file.FullName
        foreach ($l in $lines) {
            foreach ($cand in (Get-ScenarioTagCandidatesInLine -Line $l)) { [void]$seen.Add($cand) }
        }
        $topTag = Get-ScenarioTopLevelTag -Lines $lines
        if ($topTag) { [void]$seen.Add($topTag) }
    }
    return $seen
}

Export-ModuleMember -Function Get-ScenarioTagCandidatesInLine, Get-ScenarioTopLevelTag, Get-AllEmittedScenarioTags
