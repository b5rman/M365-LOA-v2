# ScenarioTagScanner.psm1 -- shared scenario .Tag-literal scanner for test files.
# Used by tests/RemediationEngine.Tests.ps1 (RemediationActions drift guard) and
# tests/TagDisplay.Tests.ps1 (reverse lockstep) so the two can never silently
# diverge on how a .Tag line is parsed -- fixing/extending the pattern here
# changes every consumer at once (review 2026-07, CodeRabbit PR #20 finding).
# Get-AllEmittedScenarioCategories (bottom) is the Category counterpart, AST-based
# because 110's categories come from a helper's return values, not a literal line.
# Get-ScenarioTagCategoryPairs pairs each emitted tag with the categories it can carry (the
# lockstep source of modules/TagDisplay.psm1's CategoryMap, owner decision 2026-11-09 PR 1).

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
        # -- rec-level priority overrides --
        # $topOverrides counts the overrides that land on a rec the file itself tags with the
        # scenario-level tag (a tagged site, never the untagged fallback).
        $topOverrides = 0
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
            if ($near -and $topTag -and $near.Tag -eq $topTag) { $topOverrides++ }
        }

        # The scenario-level pair is the priority of every rec that leaves its own unset. It is
        # NOT an emission when the file tags its recs with the scenario-level tag itself and
        # every such rec sets its own Priority (174: the scenario runs at 174, its one card is
        # emitted at the deferred 9999). One tagged rec without an override keeps the pair, and
        # so does a file that never tags a rec with the scenario-level tag (the backfill case) or
        # that builds more recs than it tags (the untagged one takes both defaults).
        $recCount = @($lines | Where-Object { $_ -match '\[Recommendation\]::new\(' }).Count
        $topSites = @($tagSites | Where-Object { $topTag -and $_.Tag -eq $topTag })
        $everyTopRecOverrides = ($topSites.Count -gt 0) -and ($topOverrides -ge $topSites.Count) -and ($recCount -le $tagSites.Count)
        if ($topTag -and $null -ne $topPri -and -not $everyTopRecOverrides) {
            $pairs.Add([PSCustomObject]@{ Tag = $topTag; Priority = $topPri; File = $file.Name; Line = 0 })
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
    if ($Node -is "$L.SwitchStatementAst") {
        # Every case body and the default (display rows PR 2). The cases are NOT evaluated against a helper's argument:
        # a deliberate over-approximation (a superset of the categories a rec can carry), pinned by tests/TagDisplay.Tests.ps1.
        foreach ($clause in $Node.Clauses) { Resolve-ScenarioCategoryValue -Node $clause.Item2 -FileAst $FileAst -Values $Values -Unresolved $Unresolved }
        if ($Node.Default) { Resolve-ScenarioCategoryValue -Node $Node.Default -FileAst $FileAst -Values $Values -Unresolved $Unresolved }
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

function Get-ScenarioTagCategoryPairs {
    <#
    .SYNOPSIS
        Scans every scenarios\*.ps1 file (PowerShell AST) and returns every (Tag, Category)
        pair a fired Recommendation can carry, plus the Category right-hand sides it could
        not resolve.
    .DESCRIPTION
        Two sources, matching how ScenarioEngine resolves a rec's Tag and Category (it
        backfills BOTH from the scenario-level hashtable onto any rec that leaves them unset):
          1. The scenario-level `Tag = 'X'` / `Category = '...'` hashtable keys -- the pair
             of every rec without its own override.
          2. Each rec-level `$var.Category = <rhs>` assignment, paired with the .Tag literal(s)
             set on the SAME variable inside the same rec block -- the statements between that
             variable's nearest preceding `$var = [Recommendation]::new()` and its next one --
             AND not in mutually exclusive arms: a .Tag in one arm of an if/else and
             a .Category in another arm of the SAME if statement never meet
             (150-CloudPcUtilization's dormant arm sets CPC_DORMANT + 'Dormant Cloud PC', its
             else arm sets CPC_LOW_USAGE and keeps the header category). Two sites under
             independent sibling `if` blocks, whose conditions can both hold, do pair -- the
             lowest common ancestor decides (an if statement with the sites in different arms
             excludes; anything else pairs).
             A block that sets no .Tag inherits the scenario-level tag; a .Tag with no
             same-branch .Category inherits the scenario-level category. A variable never
             constructed in the file (built by a helper) falls back to the nearest .Tag
             assignment by line distance, the rule Get-ScenarioTagPriorityPairs uses.
        A .Category written as `& $helper 'TAG'` (110-ComplianceGaps' $categoryFor) resolves
        ARGUMENT-AWARE: inside the helper, an if-clause whose condition tests the parameter
        against literals (`$tag -in @(...)`, `-notin`, `-eq`, `-ne`) contributes its literals only
        when the condition can hold for that argument; a clause without a parameter test contributes
        always; later clauses and the else stay reachable unless a clause's condition must hold.
        The reading is three-valued (display rows PR 2): a parameter test is true or false for the
        argument, a term reading runtime state is unknown, and -and / -or / -not combine them (a
        condition that also reads runtime state may not be taken). Any other form of parameter test
        is reported as unresolved so a new shape fails the lockstep instead of widening or narrowing
        the map. A switch is read as every case and its default (a deliberate over-approximation). Other right-hand sides (a literal, an if/else
        of literals, a helper called without a literal argument) resolve through
        Resolve-ScenarioCategoryValue. A .Tag written as `if (...) { 'X' } else { 'Y' }`
        contributes both literals.
        Used by tests/TagDisplay.Tests.ps1 to keep modules/TagDisplay.psm1's CategoryMap --
        the map Get-LoaPrimaryTag -Category resolves a CSV row's winning tag with -- in
        lockstep with the scenario sources, in both directions.
    .OUTPUTS
        [PSCustomObject] @{ Pairs = PSCustomObject[] (Tag, Category, File, Line); Unresolved = 'file: text' string[] }
    #>
    param([Parameter(Mandatory)][string]$ScenarioDir)
    $L = 'System.Management.Automation.Language'
    $pairs = [System.Collections.Generic.List[object]]::new()
    $unresolvedAll = [System.Collections.Generic.List[string]]::new()
    $tagLiterals = {
        # the .Tag literal(s) an assignment's right-hand side can yield (upper-case literals only: a member
        # name such as $ctx.CpcNeverSignedIn is a StringConstantExpressionAst too)
        param($Rhs)
        $out = [System.Collections.Generic.List[string]]::new()
        $node = $Rhs
        if ($node -is [System.Management.Automation.Language.CommandExpressionAst]) { $node = $node.Expression }
        if ($node -is [System.Management.Automation.Language.StringConstantExpressionAst]) { $out.Add($node.Value); return $out }
        foreach ($sc in $Rhs.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $n.Value -cmatch '^[A-Z0-9_]+$' }, $true)) { $out.Add($sc.Value) }
        return $out
    }
    $armOf = {
        # which arm of $If holds $Node: the clause index, 'else', or $null when $Node is outside every arm (in the condition)
        param($If, $Node)
        for ($i = 0; $i -lt $If.Clauses.Count; $i++) {
            $body = $If.Clauses[$i].Item2
            if ($Node.Extent.StartOffset -ge $body.Extent.StartOffset -and $Node.Extent.EndOffset -le $body.Extent.EndOffset) { return "$i" }
        }
        if ($If.ElseClause -and $Node.Extent.StartOffset -ge $If.ElseClause.Extent.StartOffset -and $Node.Extent.EndOffset -le $If.ElseClause.Extent.EndOffset) { return 'else' }
        return $null
    }
    $sameBranch = {
        # Two sites can both run unless they sit in DIFFERENT arms of ONE if statement (a clause and the else, or two
        # clauses): that is the only mutual exclusion the scanner asserts. Sibling `if` blocks under one parent are
        # independent conditions that can both hold (cubic on PR #402), so they pair; so do a site and its enclosing arm.
        # The lowest common ancestor decides: walk A's ancestors, find the first that also encloses B.
        param($NodeA, $NodeB)
        $p = $NodeA.Parent
        while ($p) {
            if ($NodeB.Extent.StartOffset -ge $p.Extent.StartOffset -and $NodeB.Extent.EndOffset -le $p.Extent.EndOffset) {
                if ($p -is [System.Management.Automation.Language.IfStatementAst]) {
                    $a = & $armOf $p $NodeA; $b = & $armOf $p $NodeB
                    if ($a -and $b -and $a -ne $b) { return $false }
                }
                return $true
            }
            $p = $p.Parent
        }
        return $true
    }
    $literalTest = {
        # Three-valued reading of one clause condition for one literal argument (display rows PR 2). A test of the
        # parameter -- `<param> -in @(...)` / -notin / -eq / -ne against literals -- is 'T' or 'F' for the argument; a
        # term that does not read the parameter is 'U' (runtime state the scanner cannot know); -and, -or and -not
        # combine them (-and: an F decides, else a U leaves it open; -or: a T decides, else a U leaves it open; -not swaps
        # T and F). Until PR 2 every parameter test in a condition was read as a conjunction and a negated test as if it
        # were not negated -- invented certainty both ways. Returns $null when the condition does not read the parameter
        # at all; throws on any other use of the parameter (reported as unresolved, so a new shape fails the lockstep
        # instead of widening or narrowing the map). Holds = the clause can be taken (T or U); Certain = it must be (T).
        param($Condition, [string]$ParamName, [string]$Arg)
        $pn = $ParamName   # read once here: the analyzer does not see a use inside the FindAll scriptblocks below
        $argValue = $Arg   # likewise for the argument, read inside $eval
        $readsParam = { param($Node) @($Node.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] -and $n.VariablePath.UserPath -eq $pn }, $true)).Count -gt 0 }
        if (-not (& $readsParam $Condition)) { return $null }
        $literalList = $null
        $literalList = {
            # The string constants of a literal-only right-hand side, as @{ Values = ... }, or $null for any other shape.
            # -eq/-ne take one string constant; -in/-notin also take a list of them (a comma list, @(...), or (...) around
            # either). A variable, a member, a command, an expandable string or a computed value such as
            # ('OR_ONE' + '_TAG') is no literal: the string constants inside it are not the value compared (cubic on PR 2).
            param($Node, [bool]$AllowList)
            if ($Node -is [System.Management.Automation.Language.CommandExpressionAst]) { return (& $literalList $Node.Expression $AllowList) }
            if ($Node -is [System.Management.Automation.Language.PipelineAst]) {
                if ($Node.PipelineElements.Count -ne 1) { return $null }
                return (& $literalList $Node.PipelineElements[0] $AllowList)
            }
            if ($Node -is [System.Management.Automation.Language.ParenExpressionAst]) { return (& $literalList $Node.Pipeline $AllowList) }
            if ($Node -is [System.Management.Automation.Language.StringConstantExpressionAst]) { return @{ Values = @($Node.Value) } }
            if (-not $AllowList) { return $null }
            $items = $null
            if ($Node -is [System.Management.Automation.Language.ArrayLiteralAst]) { $items = @($Node.Elements) }
            elseif ($Node -is [System.Management.Automation.Language.ArrayExpressionAst]) { $items = @($Node.SubExpression.Statements) }
            if ($null -eq $items) { return $null }
            $values = [System.Collections.Generic.List[string]]::new()
            foreach ($item in $items) {
                $sub = & $literalList $item $true
                if ($null -eq $sub) { return $null }
                foreach ($s in $sub.Values) { $values.Add($s) }
            }
            return @{ Values = @($values) }
        }
        $eval = $null
        $eval = {
            param($Node)
            if ($Node -is [System.Management.Automation.Language.PipelineAst] -and $Node.PipelineElements.Count -eq 1) { return (& $eval $Node.PipelineElements[0]) }
            if ($Node -is [System.Management.Automation.Language.CommandExpressionAst]) { return (& $eval $Node.Expression) }
            if ($Node -is [System.Management.Automation.Language.ParenExpressionAst]) { return (& $eval $Node.Pipeline) }
            if ($Node -is [System.Management.Automation.Language.UnaryExpressionAst] -and "$($Node.TokenKind)" -in @('Not', 'Exclaim')) {
                $c = & $eval $Node.Child
                if ($c -eq 'T') { return 'F' }
                if ($c -eq 'F') { return 'T' }
                return 'U'
            }
            if ($Node -is [System.Management.Automation.Language.BinaryExpressionAst] -and "$($Node.Operator)" -in @('And', 'Or')) {
                $l = & $eval $Node.Left
                $r = & $eval $Node.Right
                if ("$($Node.Operator)" -eq 'And') {
                    if ($l -eq 'F' -or $r -eq 'F') { return 'F' }
                    if ($l -eq 'U' -or $r -eq 'U') { return 'U' }
                    return 'T'
                }
                if ($l -eq 'T' -or $r -eq 'T') { return 'T' }
                if ($l -eq 'U' -or $r -eq 'U') { return 'U' }
                return 'F'
            }
            if (-not (& $readsParam $Node)) { return 'U' }
            if ($Node -is [System.Management.Automation.Language.BinaryExpressionAst] -and
                $Node.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $Node.Left.VariablePath.UserPath -eq $pn -and
                -not (& $readsParam $Node.Right)) {
                # Literal shapes only: a list that also holds a variable, a member or a command could contain the argument at
                # run time (Fable review of PR 2), and a computed value is not the string constants it is built from (cubic
                # on PR 2), so concluding 'true' or 'false' from either would be invented certainty.
                $shape = & $literalList $Node.Right ("$($Node.Operator)" -in @('Iin', 'Inotin'))
                if ($null -eq $shape) { throw "parameter test against a non-literal: $($Node.Extent.Text)" }
                $lits = @($shape.Values)
                if ($lits.Count -eq 0) { throw "parameter test without literals: $($Node.Extent.Text)" }
                $v = switch ("$($Node.Operator)") {
                    'Iin'    { $argValue -in $lits }
                    'Inotin' { $argValue -notin $lits }
                    'Ieq'    { $argValue -eq $lits[0] }
                    'Ine'    { $argValue -ne $lits[0] }
                    default  { throw "parameter operator not understood: $($Node.Extent.Text)" }
                }
                if ($v) { return 'T' }
                return 'F'
            }
            throw "parameter test not understood: $($Node.Extent.Text)"
        }
        $value = & $eval $Condition
        return @{ Holds = ($value -ne 'F'); Certain = ($value -eq 'T') }
    }
    foreach ($file in (Get-ChildItem $ScenarioDir -Filter '*.ps1')) {
        $parseErrors = $null
        $fileAst = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$parseErrors)
        if (@($parseErrors).Count -gt 0) {
            foreach ($pe in @($parseErrors)) { $unresolvedAll.Add("$($file.Name): parse error: $($pe.Message)") }
            continue
        }
        $resolveCategory = {
            # the category literal(s) one .Category right-hand side yields for a rec; argument-aware for `& $helper 'LIT'`
            param($Rhs)
            $vals = [System.Collections.Generic.List[string]]::new(); $u = [System.Collections.Generic.List[string]]::new()
            $cmd = $Rhs
            if ($cmd -is [System.Management.Automation.Language.PipelineAst] -and $cmd.PipelineElements.Count -eq 1) { $cmd = $cmd.PipelineElements[0] }
            $isHelperCall = $cmd -is [System.Management.Automation.Language.CommandAst] -and $cmd.InvocationOperator -eq 'Ampersand' -and
                $cmd.CommandElements.Count -eq 2 -and $cmd.CommandElements[0] -is [System.Management.Automation.Language.VariableExpressionAst] -and
                $cmd.CommandElements[1] -is [System.Management.Automation.Language.StringConstantExpressionAst]
            if ($isHelperCall) {
                $helperName = $cmd.CommandElements[0].VariablePath.UserPath
                $arg = $cmd.CommandElements[1].Value
                $helpers = @($fileAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                    $n.Left.Extent.Text -eq "`$$helperName" -and $n.Right -is [System.Management.Automation.Language.CommandExpressionAst] -and
                    $n.Right.Expression -is [System.Management.Automation.Language.ScriptBlockExpressionAst] }, $true))
                if ($helpers.Count -eq 1 -and $helpers[0].Right.Expression.ScriptBlock.EndBlock) {
                    $sb = $helpers[0].Right.Expression.ScriptBlock
                    $paramName = if ($sb.ParamBlock -and $sb.ParamBlock.Parameters.Count -ge 1) { $sb.ParamBlock.Parameters[0].Name.VariablePath.UserPath } else { '' }
                    try {
                        foreach ($st in $sb.EndBlock.Statements) {
                            if ($st -is [System.Management.Automation.Language.IfStatementAst]) {
                                # a clause whose parameter test fails is skipped; the else is unreachable only after a clause
                                # whose condition IS a holding parameter test (a condition that also reads runtime state may
                                # not be taken, so what follows it stays reachable)
                                $surelyTaken = $false
                                foreach ($clause in $st.Clauses) {
                                    if ($surelyTaken) { break }
                                    $t = & $literalTest $clause.Item1 $paramName $arg
                                    if ($null -eq $t -or $t.Holds) { Resolve-ScenarioCategoryValue -Node $clause.Item2 -FileAst $fileAst -Values $vals -Unresolved $u }
                                    if ($null -ne $t -and $t.Certain) { $surelyTaken = $true }
                                }
                                if ($st.ElseClause -and -not $surelyTaken) { Resolve-ScenarioCategoryValue -Node $st.ElseClause -FileAst $fileAst -Values $vals -Unresolved $u }
                            } else {
                                Resolve-ScenarioCategoryValue -Node $st -FileAst $fileAst -Values $vals -Unresolved $u
                            }
                        }
                    } catch { $u.Add("$($cmd.Extent.Text): $($_.Exception.Message)") }
                    return @{ Values = $vals; Unresolved = $u }
                }
            }
            Resolve-ScenarioCategoryValue -Node $Rhs -FileAst $fileAst -Values $vals -Unresolved $u
            return @{ Values = $vals; Unresolved = $u }
        }
        # -- scenario-level pair --
        $topTag = $null; $topCats = [System.Collections.Generic.List[string]]::new()
        $tables = @($fileAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true))
        foreach ($t in $tables) {
            $tagKv = $t.KeyValuePairs | Where-Object { $_.Item1 -is "$L.StringConstantExpressionAst" -and $_.Item1.Value -eq 'Tag' } | Select-Object -First 1
            $catKv = $t.KeyValuePairs | Where-Object { $_.Item1 -is "$L.StringConstantExpressionAst" -and $_.Item1.Value -eq 'Category' } | Select-Object -First 1
            if (-not $tagKv -or -not $catKv) { continue }
            $tl = @(& $tagLiterals $tagKv.Item2)
            if ($tl.Count -ne 1) { continue }
            $topTag = $tl[0]
            $r = & $resolveCategory $catKv.Item2
            foreach ($c in $r.Values) { $topCats.Add($c) }
            foreach ($x in $r.Unresolved) { $unresolvedAll.Add("$($file.Name): $x") }
            break
        }
        foreach ($c in $topCats) { $pairs.Add([PSCustomObject]@{ Tag = $topTag; Category = $c; File = $file.Name; Line = 0 }) }
        # -- rec-level assignments, by variable --
        $assigns = @($fileAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true))
        $news = @{}      # var -> construction lines
        $tagSites = @{}  # var -> list of @{ Line; Tags; Node; Block }
        $catSites = [System.Collections.Generic.List[object]]::new()
        foreach ($a in $assigns) {
            if ($a.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $a.Right.Extent.Text -match '\[Recommendation\]::new\(\)|New-Object\s+Recommendation') {
                $v = $a.Left.VariablePath.UserPath
                if (-not $news.ContainsKey($v)) { $news[$v] = [System.Collections.Generic.List[int]]::new() }
                $news[$v].Add($a.Extent.StartLineNumber)
                continue
            }
            if ($a.Left -isnot [System.Management.Automation.Language.MemberExpressionAst]) { continue }
            $member = $a.Left.Member
            if ($member -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) { continue }
            if ($a.Left.Expression -isnot [System.Management.Automation.Language.VariableExpressionAst]) { continue }
            $v = $a.Left.Expression.VariablePath.UserPath
            if ($member.Value -eq 'Tag') {
                $tl = @(& $tagLiterals $a.Right)
                if ($tl.Count -gt 0) {
                    if (-not $tagSites.ContainsKey($v)) { $tagSites[$v] = [System.Collections.Generic.List[object]]::new() }
                    $tagSites[$v].Add(@{ Line = $a.Extent.StartLineNumber; Tags = @($tl); Node = $a })
                }
            } elseif ($member.Value -eq 'Category') {
                if ($a.Operator -ne 'Equals') { $unresolvedAll.Add("$($file.Name): non-plain assignment: $($a.Extent.Text)"); continue }
                $catSites.Add(@{ Var = $v; Line = $a.Extent.StartLineNumber; Rhs = $a.Right; Node = $a })
            }
        }
        $blockOf = {
            # [lo, hi) line range of the rec block a statement on $Var at $Line belongs to; $null when $Var is never constructed
            param([string]$Var, [int]$Line)
            if (-not $news.ContainsKey($Var)) { return $null }
            $starts = @($news[$Var] | Sort-Object)
            $blockStart = @($starts | Where-Object { $_ -le $Line } | Select-Object -Last 1)
            $blockEnd = @($starts | Where-Object { $_ -gt $Line } | Select-Object -First 1)
            @{ Lo = $(if ($blockStart.Count) { $blockStart[0] } else { 0 }); Hi = $(if ($blockEnd.Count) { $blockEnd[0] } else { [int]::MaxValue }) }
        }
        $partners = {
            # the category sites a tag site can meet: same variable, same rec block, same branch
            param($Var, $TagSite)
            $b = & $blockOf $Var $TagSite.Line
            @($catSites | Where-Object {
                $_.Var -eq $Var -and
                ((-not $b) -or ($_.Line -ge $b.Lo -and $_.Line -lt $b.Hi)) -and
                (& $sameBranch $TagSite.Node $_.Node)
            })
        }
        foreach ($v in $tagSites.Keys) {
            foreach ($ts in $tagSites[$v]) {
                $cs = @(& $partners $v $ts)
                if ($cs.Count -eq 0) {
                    # a .Tag with no same-branch .Category inherits the scenario-level category
                    foreach ($tg in $ts.Tags) { foreach ($c in $topCats) { $pairs.Add([PSCustomObject]@{ Tag = $tg; Category = $c; File = $file.Name; Line = $ts.Line }) } }
                } else {
                    foreach ($c in $cs) {
                        $r = & $resolveCategory $c.Rhs
                        foreach ($x in $r.Unresolved) { $unresolvedAll.Add("$($file.Name): $x") }
                        foreach ($tg in $ts.Tags) { foreach ($val in $r.Values) { $pairs.Add([PSCustomObject]@{ Tag = $tg; Category = $val; File = $file.Name; Line = $c.Line }) } }
                    }
                }
            }
        }
        # a .Category whose rec block (and branch) sets no .Tag at all: the header tag, or the nearest .Tag of an unconstructed variable
        foreach ($cs in $catSites) {
            $sites = if ($tagSites.ContainsKey($cs.Var)) { @($tagSites[$cs.Var]) } else { @() }
            $met = @($sites | Where-Object { (& $partners $cs.Var $_) | Where-Object { $_.Node -eq $cs.Node } })
            if ($met.Count -gt 0) { continue }
            $r = & $resolveCategory $cs.Rhs
            foreach ($x in $r.Unresolved) { $unresolvedAll.Add("$($file.Name): $x") }
            $tags = @()
            if (-not $news.ContainsKey($cs.Var) -and $sites.Count -gt 0) {
                $near = $sites | Sort-Object @{ Expression = { [math]::Abs($_.Line - $cs.Line) } }, Line | Select-Object -First 1
                $tags = @($near.Tags)
            }
            if ($tags.Count -eq 0 -and $topTag) { $tags = @($topTag) }
            foreach ($tg in ($tags | Sort-Object -Unique)) {
                foreach ($c in $r.Values) { $pairs.Add([PSCustomObject]@{ Tag = $tg; Category = $c; File = $file.Name; Line = $cs.Line }) }
            }
        }
    }
    return [PSCustomObject]@{ Pairs = @($pairs); Unresolved = @($unresolvedAll) }
}

Export-ModuleMember -Function Get-ScenarioTagCandidatesInLine, Get-ScenarioTopLevelTag, Get-AllEmittedScenarioTags, `
    Get-ScenarioTagPriorityPairs, Get-OutrankedByAnyPeerTags, Get-AllEmittedScenarioCategories, Get-ScenarioTagCategoryPairs
