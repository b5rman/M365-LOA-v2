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

function Get-ScenarioTagPriorityPairs {
    <#
    .SYNOPSIS
        Scans scenarios\*.ps1 and returns every (Tag, Priority) pair a fired
        Recommendation can carry, as PSCustomObjects with Tag/Priority/File/Line.
    .DESCRIPTION
        Two sources, matching how ScenarioEngine actually resolves a rec's Priority:
          1. Rec-level `$var.Priority = <N>` -- attributed to the tag assigned to the
             SAME variable, nearest by line distance in the same file (scenario code
             sets .Tag and .Priority on one object within a few lines; ties resolve to
             the earlier line, i.e. the assignment that opened the rec block).
          2. The scenario-level `Priority = <N>` hashtable key, paired with the
             scenario-level `Tag = 'X'` key -- ScenarioEngine backfills BOTH onto any
             rec that leaves them unset, so this is the priority of every rec without
             its own override.
        Used by tests/TagDisplay.Tests.ps1 to re-derive
        Get-LoaNeverPrimaryWithPeersTags mechanically from source.
    #>
    param([Parameter(Mandatory)][string]$ScenarioDir)

    $recPriorityRx  = '\$(?<var>\w+)\.Priority\s*=\s*(?<pri>\d+)'
    $recTagRx       = "\`$(?<var>\w+)\.Tag\s*=\s*'(?<tag>[A-Z0-9_]+)'"
    $topPriorityRx  = '^\s*Priority\s*=\s*(\d+)\s*$'
    # The scenario-level hashtable puts several keys on one line in some files
    # (e.g. 260: `Tag = 'X'; Category = '...'; ... Priority = 260`), so the
    # top-level probes are line-anchored but tolerant of leading keys.
    $topInlinePriRx = "^\s*Tag\s*=\s*'[A-Z0-9_]+'.*?\bPriority\s*=\s*(\d+)"

    $pairs = [System.Collections.Generic.List[object]]::new()
    foreach ($file in (Get-ChildItem $ScenarioDir -Filter '*.ps1')) {
        $lines = Get-Content $file.FullName

        # -- rec-level tag assignments, indexed by variable name --
        $tagSites = [System.Collections.Generic.List[object]]::new()
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $tm = [regex]::Match($lines[$i], $recTagRx)
            if ($tm.Success) {
                $tagSites.Add([PSCustomObject]@{ Var = $tm.Groups['var'].Value; Tag = $tm.Groups['tag'].Value; Line = $i })
            }
        }

        $topTag = Get-ScenarioTopLevelTag -Lines $lines
        $topPri = $null
        foreach ($l in $lines) {
            $m = [regex]::Match($l, $topPriorityRx)
            if (-not $m.Success) { $m = [regex]::Match($l, $topInlinePriRx) }
            if ($m.Success) { $topPri = [int]$m.Groups[1].Value; break }
        }
        if ($topTag -and $null -ne $topPri) {
            $pairs.Add([PSCustomObject]@{ Tag = $topTag; Priority = $topPri; File = $file.Name; Line = 0 })
        }

        # -- rec-level priority overrides --
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $pm = [regex]::Match($lines[$i], $recPriorityRx)
            if (-not $pm.Success) { continue }
            $var = $pm.Groups['var'].Value
            $pri = [int]$pm.Groups['pri'].Value
            $near = $tagSites | Where-Object { $_.Var -eq $var } |
                Sort-Object @{ Expression = { [math]::Abs($_.Line - $i) } }, Line | Select-Object -First 1
            $tag = if ($near) { $near.Tag } elseif ($topTag) { $topTag } else { $null }
            if ($tag) {
                $pairs.Add([PSCustomObject]@{ Tag = $tag; Priority = $pri; File = $file.Name; Line = $i + 1 })
            }
        }
    }
    return $pairs
}

function Get-OutrankedByAnyPeerTags {
    <#
    .SYNOPSIS
        Mechanically derives the set of tags that can NEVER hold a row's primary slot
        while any other finding co-fires: a tag whose LOWEST emitted rec Priority is
        strictly greater than the HIGHEST rec Priority any other tag can emit.
    .DESCRIPTION
        The primary category is the category of the lowest-Priority fired rec, so such
        a tag loses to every possible peer by construction. This is the machine-checked
        twin of modules/TagDisplay.psm1's Get-LoaNeverPrimaryWithPeersTags -- a future
        scenario that parks another rec above the pack fails the lockstep test instead
        of silently reopening the hidden-savings bug (cubic PR #114 P1).
    #>
    param([Parameter(Mandatory)][string]$ScenarioDir)
    $pairs = @(Get-ScenarioTagPriorityPairs -ScenarioDir $ScenarioDir)
    $byTag = $pairs | Group-Object Tag
    $out = [System.Collections.Generic.List[string]]::new()
    foreach ($g in $byTag) {
        $ownMin   = ($g.Group | Measure-Object Priority -Minimum).Minimum
        $others   = @($pairs | Where-Object { $_.Tag -ne $g.Name })
        if ($others.Count -eq 0) { continue }
        $otherMax = ($others | Measure-Object Priority -Maximum).Maximum
        if ($ownMin -gt $otherMax) { $out.Add($g.Name) }
    }
    return ($out | Sort-Object)
}

Export-ModuleMember -Function Get-ScenarioTagCandidatesInLine, Get-ScenarioTopLevelTag, Get-AllEmittedScenarioTags, `
    Get-ScenarioTagPriorityPairs, Get-OutrankedByAnyPeerTags
