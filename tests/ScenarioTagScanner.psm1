# ScenarioTagScanner.psm1 -- shared scenario .Tag-literal scanner for test files.
# Used by tests/RemediationEngine.Tests.ps1 (RemediationActions drift guard) and
# tests/TagDisplay.Tests.ps1 (reverse lockstep) so the two can never silently
# diverge on how a .Tag line is parsed -- fixing/extending the pattern here
# changes every consumer at once (review 2026-07, CodeRabbit PR #20 finding).
# Get-AllEmittedScenarioCategories (bottom) is the Category counterpart, AST-based
# because 110's categories come from a helper's return values, not a literal line.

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
        while an ordinary finding co-fires: a tag whose LOWEST emitted rec Priority is
        in the HIGHEST priority group. Equal-priority group members preserve emission
        order when they are the only results, while any ordinary peer outranks them.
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
    $highestPriority = ($pairs | Measure-Object Priority -Maximum).Maximum
    $out = [System.Collections.Generic.List[string]]::new()
    foreach ($g in $byTag) {
        $ownMin   = ($g.Group | Measure-Object Priority -Minimum).Minimum
        if ($ownMin -eq $highestPriority) { $out.Add($g.Name) }
    }
    return ($out | Sort-Object)
}

function Resolve-ScenarioCategoryValue {
    # Resolves the right-hand side of one Category assignment to the string literals it
    # can yield. A literal, an if/else of literals, and `& $helper 'ARG'` are resolved;
    # for a helper, every top-level statement of its scriptblock body is resolved, so both
    # `return '...'` (110-ComplianceGaps.ps1's $categoryFor) and implicit output count.
    # Anything else is reported as unresolved so a new dynamic form fails the caller's
    # guard instead of silently dropping a category from the scan.
    param(
        [System.Management.Automation.Language.Ast]$Node,
        [System.Management.Automation.Language.Ast]$FileAst,
        [System.Collections.Generic.List[string]]$Values,
        [System.Collections.Generic.List[string]]$Unresolved
    )
    $L = 'System.Management.Automation.Language'
    if ($Node -is "$L.StringConstantExpressionAst") { $Values.Add($Node.Value); return }
    if ($Node -is "$L.ExpandableStringExpressionAst" -and $Node.NestedExpressions.Count -eq 0) { $Values.Add($Node.Value); return }
    if ($Node -is "$L.CommandExpressionAst") { Resolve-ScenarioCategoryValue $Node.Expression $FileAst $Values $Unresolved; return }
    if ($Node -is "$L.ParenExpressionAst") { Resolve-ScenarioCategoryValue $Node.Pipeline $FileAst $Values $Unresolved; return }
    if ($Node -is "$L.PipelineAst" -and $Node.PipelineElements.Count -eq 1) {
        Resolve-ScenarioCategoryValue $Node.PipelineElements[0] $FileAst $Values $Unresolved; return
    }
    if ($Node -is "$L.StatementBlockAst") {
        foreach ($s in $Node.Statements) { Resolve-ScenarioCategoryValue $s $FileAst $Values $Unresolved }
        return
    }
    if ($Node -is "$L.ReturnStatementAst" -and $Node.Pipeline) {
        Resolve-ScenarioCategoryValue $Node.Pipeline $FileAst $Values $Unresolved; return
    }
    if ($Node -is "$L.IfStatementAst") {
        foreach ($clause in $Node.Clauses) { Resolve-ScenarioCategoryValue $clause.Item2 $FileAst $Values $Unresolved }
        if ($Node.ElseClause) { Resolve-ScenarioCategoryValue $Node.ElseClause $FileAst $Values $Unresolved }
        return
    }
    if ($Node -is "$L.CommandAst" -and $Node.InvocationOperator -eq 'Ampersand' -and
        $Node.CommandElements[0] -is "$L.VariableExpressionAst") {
        $helperName = $Node.CommandElements[0].VariablePath.UserPath
        $helpers = @($FileAst.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left.Extent.Text -eq "`$$helperName" -and
            $n.Right -is [System.Management.Automation.Language.CommandExpressionAst] -and
            $n.Right.Expression -is [System.Management.Automation.Language.ScriptBlockExpressionAst]
        }, $true))
        $helperBlocks = @($helpers | ForEach-Object { $_.Right.Expression.ScriptBlock } |
            Where-Object { -not $_.BeginBlock -and -not $_.ProcessBlock -and $_.EndBlock })
        if ($helpers.Count -gt 0 -and $helperBlocks.Count -eq $helpers.Count) {
            $before = $Values.Count
            foreach ($b in $helperBlocks) {
                foreach ($st in $b.EndBlock.Statements) { Resolve-ScenarioCategoryValue $st $FileAst $Values $Unresolved }
            }
            if ($Values.Count -gt $before) { return }
        }
    }
    $Unresolved.Add($Node.Extent.Text)
}

function Get-AllEmittedScenarioCategories {
    <#
    .SYNOPSIS
        Scans every scenarios\*.ps1 file under $ScenarioDir (PowerShell AST, not a
        line regex) and returns every Category string a fired Recommendation can carry:
        the scenario-level `Category = '...'` hashtable key (ScenarioEngine backfills it
        onto any rec that leaves .Category unset) plus every rec-level `.Category = ...`
        assignment, resolved through Resolve-ScenarioCategoryValue.
    .OUTPUTS
        [PSCustomObject] @{ Categories = sorted string[]; Unresolved = 'file: text' string[] }
    #>
    param([Parameter(Mandatory)][string]$ScenarioDir)
    $L = 'System.Management.Automation.Language'
    $seen = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
    $unresolvedAll = [System.Collections.Generic.List[string]]::new()
    foreach ($file in (Get-ChildItem $ScenarioDir -Filter '*.ps1')) {
        $parseErrors = $null
        $fileAst = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$parseErrors)
        # A file with a syntax error still yields a partial AST; report it rather than scan it.
        if (@($parseErrors).Count -gt 0) {
            foreach ($pe in @($parseErrors)) { $unresolvedAll.Add("$($file.Name): parse error: $($pe.Message)") }
            continue
        }
        $values = [System.Collections.Generic.List[string]]::new()
        $unresolved = [System.Collections.Generic.List[string]]::new()
        # Member name by VALUE, not extent text: `$rec.'Category'` and `$rec."Category"` carry
        # their quotes in the extent. A computed member name (`$rec.$name`) cannot be proven
        # not to be Category, and `+=` builds a string the right-hand side alone does not
        # show, so both are reported rather than resolved.
        $memberSites = $fileAst.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left -is [System.Management.Automation.Language.MemberExpressionAst]
        }, $true)
        foreach ($site in $memberSites) {
            $member = $site.Left.Member
            if ($member -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) {
                $unresolved.Add("computed member name: $($site.Extent.Text)"); continue
            }
            if ($member.Value -ne 'Category') { continue }
            if ($site.Operator -ne 'Equals') { $unresolved.Add("non-plain assignment: $($site.Extent.Text)"); continue }
            Resolve-ScenarioCategoryValue $site.Right $fileAst $values $unresolved
        }
        $tables = $fileAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true)
        foreach ($t in $tables) {
            foreach ($kv in $t.KeyValuePairs) {
                if ($kv.Item1 -is "$L.StringConstantExpressionAst" -and $kv.Item1.Value -eq 'Category') {
                    Resolve-ScenarioCategoryValue $kv.Item2 $fileAst $values $unresolved
                }
            }
        }
        foreach ($v in $values) { [void]$seen.Add($v) }
        foreach ($u in $unresolved) { $unresolvedAll.Add("$($file.Name): $u") }
    }
    return [PSCustomObject]@{ Categories = @($seen); Unresolved = @($unresolvedAll) }
}

Export-ModuleMember -Function Get-ScenarioTagCandidatesInLine, Get-ScenarioTopLevelTag, Get-AllEmittedScenarioTags, `
    Get-ScenarioTagPriorityPairs, Get-OutrankedByAnyPeerTags, Get-AllEmittedScenarioCategories
