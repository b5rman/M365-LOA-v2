# RepoLayout.Tests.ps1 -- the root-folder restructure (PR A): where the post-processors live and what they reach, and where the data files live.
#
# Two layout facts, both pinned from the code rather than from a run of the audit:
#
# 1. R3. postprocess/ holds the six post-processors and each of them finds the repository through its ROOT (the parent of its own folder), so a run
#    from any working directory reaches the same modules, data, assets and Node install. Every identifier is read off the AST of the script (variable
#    names, argument order, offsets) and compared as text of the AST, never matched on the source; the help examples are read off the script's own
#    comment tokens; and the three default output folders are shown BEHAVIOURALLY: the REAL parameter text of the script is run in a fresh pwsh whose
#    working directory is unrelated. Not tested, on purpose: M365-Heatmap.ps1's default (".\output") is working-directory relative by design, and
#    M365-SummaryXLS.ps1 / M365-AssessmentDoc.ps1 have a mandatory OutputFolder. What the scripts tell the reader is pinned from their text too: every
#    runnable hint (Run / pwsh -File / node and a moved name) in the post-processors and the Word generators names its folder, and no OutputFolder help
#    whose default is the repository output folder calls it ./output.
#
# 2. R4. The three data files (M365SkuData.json, M365SkuPricing.csv, LOA_RulePack_M365.json) live in data/, and the default discovery of every
#    production PowerShell file reads them from there. THE RULE (one rule, used by the production scan AND by the fixtures that show the detector can
#    see each form): a DATA-PATH SITE is a place where the code builds a path whose LAST component is one of the three file names, by
#      - a string (constant or interpolated) that ends in a separator and the name, or is the bare name handed to a command or to a static
#        System.IO call;
#      - a Join-Path call (positional, or -Path / -ChildPath / -AdditionalChildPath, nested in any depth) whose argument is the name or a string
#        that ends in a separator and the name;
#      - the same two with the name coming from a variable that is bound to a literal list: a foreach variable, $_ in a pipeline fed by a literal
#        list (a variable holding the list counts), or a variable assigned the literal.
#    A string with whitespace in it is prose (a message, help text), not a path; a name inside an array, an index or a comparison builds nothing.
#    The site is a DATA site when the path component right before the name is 'data' (inside the string, or the previous Join-Path argument),
#    otherwise a ROOT read. Reading the data files at the root is allowed in exactly TWO places, both of them the seat sweep's D2 shim for trees
#    from before the move: the Test-SweepTree function in tools/Invoke-SeatSweep.ps1 and the foreach over the two catalogue names in
#    tools/SeatSweep.Worker.ps1 (found by AST node, never by line number or by file).
#    THE TWO ALLOW-LISTED BLOCKS ARE DELETED together with the D2 shim in the first release after this PR merges; the allow-list in this file goes with them.
#    Scanned: every *.ps1, *.psm1 and *.psd1 under the repository root that Git can see (tracked, or untracked and not ignored), found by hand (a junction
#    or a symlink is never entered or read), except the top-level folders tests (the subject of other containers), node_modules, output, .git, .claude
#    and docs. That is modules, postprocess, scenarios, tools, App registration, the orchestrator and the analyzer settings at the root; the scenarios get
#    the catalogue through the tenant context and read no data file, and the scan keeps it so. A gitignored local file (an old copy of the monolith, a
#    scratch folder, a package's own node_modules) is not part of the repository, so a checkout that holds one scans what a clean checkout scans. The
#    walk decides what exists and Git only narrows it, and only where the root is the TOP LEVEL of a Git work tree; for any other root (a plain copy, the
#    mutation runner's scratch copies, a fixture, a folder nested inside some other repository) the walk alone decides. Once Git says the root is a work
#    tree, a Git failure throws: a scan that quietly widened is how a gitignored file turned this gate red on a checkout that held one.
#    Known limits of the detector, stated rather than hidden: a name built by concatenation, a splatted Join-Path, a bare name in parentheses, an
#    array handed to -AdditionalChildPath and a here-string are not seen; a Join-Path fed by the pipeline IS seen and always counts as a ROOT read
#    (the safe direction); and a variable standing for the bare name counts only as a Join-Path argument (handed to Test-Path, Get-Content or
#    [IO.Path]::Combine it builds no path the rule can place). None of these spellings occurs in the scanned files.
#
# 3. PR B. The orchestrator is Invoke-M365LOA.ps1; its old name, M365-LOA-v08.ps1, is a forwarding stub for ONE release (the release after it deletes the stub, its
#    Describe at the end of this file, the Its that name it and its allow-list entry). The stub is shown BEHAVIOURALLY (a byte-for-byte copy of the real stub runs beside a fake
#    target whose parameter block is cut from the real orchestrator: every parameter form of the old command line binds, forwards and exits as the new one does) and from
#    its AST (its parameter block is the orchestrator's, character for character; it forwards with one call operator and a splat, imports and defines nothing, requires
#    PowerShell 7.0 and holds only ASCII). The orchestrator is known by its SHAPE, never by its name alone: the file the scan puts in the orchestrator group must open with
#    the Classes using statement, which no stub does. And the old name may appear only in the two files the stub is written in and pinned by, the stub itself and this file: the
#    drift guard reads every TRACKED text file that is not Markdown (a walk by hand where the root is no work tree) and fails on any other. Markdown is left out because CI skips
#    the suite when a push changes Markdown only, so no test outcome may depend on a Markdown file (tests/CiChangeScope.Tests.ps1 pins that): the README sentence and the CHANGELOG
#    entry about the stub are outside the guard's sight, and the README sentence is checked when the pull request is made. Not tested here: what the orchestrator does when it runs
#    (the other containers own that).

BeforeAll {
    Set-StrictMode -Version Latest
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:thisFile = Join-Path $PSScriptRoot 'RepoLayout.Tests.ps1'
    $script:pwshPath = (Get-Process -Id $PID).Path
    $script:dataNames = @('M365SkuData.json', 'M365SkuPricing.csv', 'LOA_RulePack_M365.json')
    $script:catalogueNames = @('M365SkuData.json', 'M365SkuPricing.csv')
    $script:postprocessNames = @('M365-AssessmentDoc.ps1', 'M365-Heatmap.ps1', 'M365-MakeXLS.ps1', 'M365-RemediationDoc.ps1', 'M365-RemediationPlan.ps1', 'M365-SummaryXLS.ps1')
    # The top-level folders that hold no production code: the tests (other containers read them), the shared Node install, the audit output, git's own
    # folder, the agent folders (a worktree is a whole copy of the repository) and the docs.
    $script:skipTopLevel = @('tests', 'node_modules', 'output', '.git', '.claude', 'docs')
    # The longest a git call may run before it is killed: listing this repository takes a fraction of a second, so a minute is a hang, not a slow disk.
    $script:gitTimeoutSeconds = 60
    # PR B: the old name of the orchestrator, without its extension so that a path, a mention in prose and a comment are all found; and how much of a file decides
    # whether the drift guard reads it as text: its first 8,192 bytes hold no NUL byte.
    $script:retiredName = 'M365-LOA-v08'
    $script:textProbeBytes = 8192
    # The drift guard does not read a file whose name ends like this: Markdown, in any letter case (the test tools/Get-CiChangeScope.ps1 makes). CI skips the whole suite when a
    # push changes Markdown only, which is sound only while no test outcome depends on a Markdown file; tests/CiChangeScope.Tests.ps1 pins that over every script of the test
    # tree, this one included.
    $script:markdownSuffix = '\.md\z'

    # ---------------------------------------------------------------- AST plumbing
    function script:Get-LayoutPlainName {
        param($Variable)
        return ($Variable.VariablePath.UserPath -replace '^(script|global|local|private|using|env):', '')
    }

    function script:Get-LayoutNode {
        param([System.Management.Automation.Language.Ast]$Ast, [type]$Type)
        return , @($Ast.FindAll({ param($node) $node -is $Type }, $true))
    }

    function script:Get-LayoutAstFromFile {
        param([string]$Path)
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
        return [pscustomobject]@{
            Ast = $ast
            Tokens = $tokens
            Errors = @($errors | ForEach-Object { "$($_.Message) (line $($_.Extent.StartLineNumber))" })
        }
    }

    function script:Get-LayoutAstFromText {
        param([string]$Source)
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($Source, [ref]$null, [ref]$errors)
        if (@($errors).Count -gt 0) { throw "the fixture does not parse: $(@($errors)[0].Message)" }
        return $ast
    }

    function script:Get-LayoutVariableNode {
        param($Ast, [string]$Name)
        $all = Get-LayoutNode $Ast ([System.Management.Automation.Language.VariableExpressionAst])
        return , @($all | Where-Object { (Get-LayoutPlainName $_) -ieq $Name })
    }

    function script:Get-LayoutCommandNode {
        param($Ast, [string]$Name)
        $all = Get-LayoutNode $Ast ([System.Management.Automation.Language.CommandAst])
        return , @($all | Where-Object { $_.GetCommandName() -ieq $Name })
    }

    function script:Get-LayoutAssignment {
        param($Ast, [string]$Name)
        $all = Get-LayoutNode $Ast ([System.Management.Automation.Language.AssignmentStatementAst])
        $hits = [System.Collections.Generic.List[object]]::new()
        foreach ($assignment in $all) {
            $left = $assignment.Left
            while ($left -is [System.Management.Automation.Language.ConvertExpressionAst]) { $left = $left.Child }
            if ($left -is [System.Management.Automation.Language.VariableExpressionAst] -and (Get-LayoutPlainName $left) -ieq $Name) { $hits.Add($assignment) }
        }
        return , $hits.ToArray()
    }

    # The shape of a node as text, read off the AST: command name, parameter names and values, variable names (without scope), string values.
    function script:Get-LayoutShape {
        param($Node)
        if ($null -eq $Node) { return '' }
        if ($Node -is [System.Management.Automation.Language.CommandAst]) { return (@($Node.CommandElements | ForEach-Object { Get-LayoutShape $_ }) -join ' ') }
        if ($Node -is [System.Management.Automation.Language.CommandParameterAst]) {
            if ($null -ne $Node.Argument) { return ('-' + $Node.ParameterName + ':' + (Get-LayoutShape $Node.Argument)) }
            return ('-' + $Node.ParameterName)
        }
        if ($Node -is [System.Management.Automation.Language.VariableExpressionAst]) {
            $sigil = '$'
            if ($Node.Splatted) { $sigil = '@' }
            return ($sigil + (Get-LayoutPlainName $Node))
        }
        if ($Node -is [System.Management.Automation.Language.StringConstantExpressionAst]) { return [string]$Node.Value }
        if ($Node -is [System.Management.Automation.Language.ParenExpressionAst]) { return ('(' + (Get-LayoutShape $Node.Pipeline) + ')') }
        if ($Node -is [System.Management.Automation.Language.PipelineAst]) { return (@($Node.PipelineElements | ForEach-Object { Get-LayoutShape $_ }) -join ' | ') }
        if ($Node -is [System.Management.Automation.Language.CommandExpressionAst]) { return (Get-LayoutShape $Node.Expression) }
        return $Node.Extent.Text
    }

    # An expandable string as its literal parts and its nested expressions: raw text = Literals[0] Nested[0] Literals[1] Nested[1] ... Literals[n].
    function script:Get-LayoutStringPart {
        param([System.Management.Automation.Language.ExpandableStringExpressionAst]$String)
        $literals = [System.Collections.Generic.List[string]]::new()
        $nested = [System.Collections.Generic.List[object]]::new()
        $text = $String.Extent.Text
        $raw = $text.Substring(1, $text.Length - 2)
        $base = $String.Extent.StartOffset + 1
        $cursor = 0
        foreach ($expression in $String.NestedExpressions) {
            $start = $expression.Extent.StartOffset - $base
            if ($start -lt $cursor) { continue }
            $literals.Add($raw.Substring($cursor, $start - $cursor))
            $nested.Add($expression)
            $cursor = $expression.Extent.EndOffset - $base
        }
        $literals.Add($raw.Substring($cursor))
        return [pscustomobject]@{ Literals = $literals.ToArray(); Nested = $nested.ToArray() }
    }

    # ---------------------------------------------------------------- literal resolution (what a variable can hold, as literal strings)
    function script:New-LayoutIndex {
        param($Ast)
        $assignments = @{}
        $add = {
            param($Name, $Right)
            $key = $Name.ToLowerInvariant()
            if (-not $assignments.ContainsKey($key)) { $assignments[$key] = [System.Collections.Generic.List[object]]::new() }
            $assignments[$key].Add($Right)
        }
        foreach ($assignment in (Get-LayoutNode $Ast ([System.Management.Automation.Language.AssignmentStatementAst]))) {
            if ($assignment.Operator -ne [System.Management.Automation.Language.TokenKind]::Equals) { continue }
            $left = $assignment.Left
            while ($left -is [System.Management.Automation.Language.ConvertExpressionAst]) { $left = $left.Child }
            if ($left -is [System.Management.Automation.Language.VariableExpressionAst]) { & $add (Get-LayoutPlainName $left) $assignment.Right }
        }
        foreach ($parameter in (Get-LayoutNode $Ast ([System.Management.Automation.Language.ParameterAst]))) {
            if ($null -ne $parameter.DefaultValue) { & $add (Get-LayoutPlainName $parameter.Name) $parameter.DefaultValue }
        }
        return [pscustomobject]@{ Assignments = $assignments }
    }

    function script:Resolve-LayoutLiteral {
        param($Node, $Index, [System.Collections.Generic.HashSet[string]]$Seen)
        $out = [System.Collections.Generic.List[string]]::new()
        if ($null -ne $Node) {
            if ($Node -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                $out.Add([string]$Node.Value)
            }
            elseif ($Node -is [System.Management.Automation.Language.ArrayLiteralAst]) {
                foreach ($element in $Node.Elements) { $out.AddRange([string[]](Resolve-LayoutLiteral $element $Index $Seen)) }
            }
            elseif ($Node -is [System.Management.Automation.Language.ArrayExpressionAst]) {
                foreach ($statement in $Node.SubExpression.Statements) { $out.AddRange([string[]](Resolve-LayoutLiteral $statement $Index $Seen)) }
            }
            elseif ($Node -is [System.Management.Automation.Language.ParenExpressionAst]) {
                $out.AddRange([string[]](Resolve-LayoutLiteral $Node.Pipeline $Index $Seen))
            }
            elseif ($Node -is [System.Management.Automation.Language.PipelineAst]) {
                if ($Node.PipelineElements.Count -eq 1) { $out.AddRange([string[]](Resolve-LayoutLiteral $Node.PipelineElements[0] $Index $Seen)) }
            }
            elseif ($Node -is [System.Management.Automation.Language.CommandExpressionAst]) {
                $out.AddRange([string[]](Resolve-LayoutLiteral $Node.Expression $Index $Seen))
            }
            elseif ($Node -is [System.Management.Automation.Language.VariableExpressionAst]) {
                $out.AddRange([string[]](Resolve-LayoutVariable $Node $Index $Seen))
            }
        }
        return , $out.ToArray()
    }

    # The literals a variable can hold at a use: first the enclosing binding (the foreach it is the loop variable of, or $_ inside a script block fed by a
    # pipeline or a .ForEach()/.Where() call), else every plain assignment to the name anywhere in the file (flow-insensitive; a cycle reads as empty).
    function script:Resolve-LayoutVariable {
        param($Variable, $Index, [System.Collections.Generic.HashSet[string]]$Seen)
        $name = Get-LayoutPlainName $Variable
        $isPipelineItem = $name -in @('_', 'PSItem')
        $child = $Variable
        $parent = $Variable.Parent
        while ($null -ne $parent) {
            if ($parent -is [System.Management.Automation.Language.ForEachStatementAst] -and [object]::ReferenceEquals($child, $parent.Body) -and (Get-LayoutPlainName $parent.Variable) -ieq $name) {
                return , (Resolve-LayoutLiteral $parent.Condition $Index $Seen)
            }
            if ($isPipelineItem -and $parent -is [System.Management.Automation.Language.ScriptBlockExpressionAst]) {
                $consumer = $parent.Parent
                if ($consumer -is [System.Management.Automation.Language.CommandAst] -and $consumer.Parent -is [System.Management.Automation.Language.PipelineAst]) {
                    $elements = $consumer.Parent.PipelineElements
                    if ($elements.IndexOf($consumer) -gt 0) { return , (Resolve-LayoutLiteral $elements[0] $Index $Seen) }
                }
                elseif ($consumer -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $consumer.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $consumer.Member.Value -in @('ForEach', 'Where')) {
                    return , (Resolve-LayoutLiteral $consumer.Expression $Index $Seen)
                }
            }
            $child = $parent
            $parent = $parent.Parent
        }
        $out = [System.Collections.Generic.List[string]]::new()
        $key = $name.ToLowerInvariant()
        if (-not $isPipelineItem -and $Index.Assignments.ContainsKey($key) -and $Seen.Add($key)) {
            try {
                foreach ($right in $Index.Assignments[$key]) { $out.AddRange([string[]](Resolve-LayoutLiteral $right $Index $Seen)) }
            }
            finally { [void]$Seen.Remove($key) }
        }
        return , $out.ToArray()
    }

    function script:Get-LayoutLiteralSet {
        param($Node, $Index)
        return , (Resolve-LayoutLiteral $Node $Index ([System.Collections.Generic.HashSet[string]]::new()))
    }

    # ---------------------------------------------------------------- Join-Path arguments in their logical order: Path, ChildPath, AdditionalChildPath...
    function script:Get-LayoutJoinPathArgument {
        param($Command)
        $elements = @($Command.CommandElements | Select-Object -Skip 1)
        $slots = @{ Path = $null; ChildPath = $null }
        $extra = [System.Collections.Generic.List[object]]::new()
        $positional = [System.Collections.Generic.List[object]]::new()
        $takesValue = @('ErrorAction', 'WarningAction', 'InformationAction', 'ErrorVariable', 'WarningVariable', 'InformationVariable', 'OutVariable', 'OutBuffer', 'PipelineVariable', 'ProgressAction', 'Credential')
        for ($i = 0; $i -lt $elements.Count; $i++) {
            $element = $elements[$i]
            if ($element -isnot [System.Management.Automation.Language.CommandParameterAst]) { $positional.Add($element); continue }
            $slot = $null
            $named = @(@('Path', 'ChildPath', 'AdditionalChildPath') | Where-Object { $_.StartsWith($element.ParameterName, [System.StringComparison]::OrdinalIgnoreCase) })
            if ($named.Count -eq 1) { $slot = $named[0] }
            $value = $element.Argument
            $consumes = ($null -ne $slot) -or ($takesValue -contains $element.ParameterName)
            if ($null -eq $value -and $consumes -and ($i + 1) -lt $elements.Count -and $elements[$i + 1] -isnot [System.Management.Automation.Language.CommandParameterAst]) {
                $value = $elements[$i + 1]
                $i++
            }
            if ($null -eq $slot -or $null -eq $value) { continue }
            if ($slot -eq 'AdditionalChildPath') {
                if ($value -is [System.Management.Automation.Language.ArrayLiteralAst]) { foreach ($item in $value.Elements) { $extra.Add($item) } } else { $extra.Add($value) }
            }
            else { $slots[$slot] = $value }
        }
        foreach ($item in $positional) {
            if ($null -eq $slots['Path']) { $slots['Path'] = $item }
            elseif ($null -eq $slots['ChildPath']) { $slots['ChildPath'] = $item }
            elseif ($item -is [System.Management.Automation.Language.ArrayLiteralAst]) { foreach ($inner in $item.Elements) { $extra.Add($inner) } }
            else { $extra.Add($item) }
        }
        $ordered = [System.Collections.Generic.List[object]]::new()
        if ($null -ne $slots['Path']) { $ordered.Add($slots['Path']) }
        if ($null -ne $slots['ChildPath']) { $ordered.Add($slots['ChildPath']) }
        foreach ($item in $extra) { $ordered.Add($item) }
        return , $ordered.ToArray()
    }

    # The last path component an argument ends in, or '' when it cannot be told ('?' stands for an unreadable part inside a string).
    function script:Get-LayoutTail {
        param($Node)
        $text = $null
        if ($Node -is [System.Management.Automation.Language.StringConstantExpressionAst]) { $text = [string]$Node.Value }
        elseif ($Node -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) {
            $pieces = Get-LayoutStringPart $Node
            $text = $pieces.Literals[0]
            for ($i = 0; $i -lt $pieces.Nested.Count; $i++) { $text += '?' + $pieces.Literals[$i + 1] }
        }
        elseif ($Node -is [System.Management.Automation.Language.ParenExpressionAst]) {
            $pipeline = $Node.Pipeline
            if ($pipeline -is [System.Management.Automation.Language.PipelineAst] -and $pipeline.PipelineElements.Count -eq 1 -and $pipeline.PipelineElements[0] -is [System.Management.Automation.Language.CommandAst] -and $pipeline.PipelineElements[0].GetCommandName() -ieq 'Join-Path') {
                $inner = Get-LayoutJoinPathArgument $pipeline.PipelineElements[0]
                if ($inner.Count -gt 0) { return (Get-LayoutTail $inner[$inner.Count - 1]) }
            }
        }
        if ($null -eq $text) { return '' }
        $parts = @($text -split '[\\/]' | Where-Object { $_ -ne '' })
        if ($parts.Count -eq 0) { return '' }
        return $parts[$parts.Count - 1]
    }

    # The component right before a bare file name: the previous argument of the same Join-Path (or static Combine call).
    function script:Get-LayoutPrecedingComponent {
        param($Leaf)
        $owner = $Leaf.Parent
        if ($owner -is [System.Management.Automation.Language.CommandParameterAst]) { $owner = $owner.Parent }
        $arguments = @()
        if ($owner -is [System.Management.Automation.Language.CommandAst] -and $owner.GetCommandName() -ieq 'Join-Path') { $arguments = Get-LayoutJoinPathArgument $owner }
        elseif ($owner -is [System.Management.Automation.Language.InvokeMemberExpressionAst]) { $arguments = @($owner.Arguments) }
        $position = -1
        for ($i = 0; $i -lt $arguments.Count; $i++) { if ([object]::ReferenceEquals($arguments[$i], $Leaf)) { $position = $i } }
        if ($position -lt 1) { return '' }
        return (Get-LayoutTail $arguments[$position - 1])
    }

    # A bare file name is a path only where it is handed to a command, or to a static System.IO.Path / File / Directory call.
    function script:Test-LayoutPathUse {
        param($Leaf)
        $owner = $Leaf.Parent
        if ($owner -is [System.Management.Automation.Language.CommandParameterAst]) { return $true }
        if ($owner -is [System.Management.Automation.Language.CommandAst]) { return $true }
        if ($owner -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $owner.Static -and $owner.Expression -is [System.Management.Automation.Language.TypeExpressionAst]) {
            $isArgument = $false
            foreach ($argument in $owner.Arguments) { if ([object]::ReferenceEquals($argument, $Leaf)) { $isArgument = $true } }
            return ($isArgument -and $owner.Expression.TypeName.Name -match '(^|\.)(Path|File|Directory)$')
        }
        return $false
    }

    # Every string a leaf can stand for once its variables are replaced by the literals they can hold ('?' for a part that cannot be read).
    function script:Get-LayoutCandidate {
        param($Leaf, $Index)
        if ($Leaf -is [System.Management.Automation.Language.VariableExpressionAst]) {
            $owner = $Leaf.Parent
            if ($owner -is [System.Management.Automation.Language.CommandParameterAst]) { $owner = $owner.Parent }
            if ($owner -isnot [System.Management.Automation.Language.CommandAst] -or $owner.GetCommandName() -ine 'Join-Path') { return , [string[]]@() }
            return , [string[]](Get-LayoutLiteralSet $Leaf $Index)
        }
        if ($Leaf -is [System.Management.Automation.Language.StringConstantExpressionAst]) { return , [string[]]@([string]$Leaf.Value) }
        if ($Leaf.StringConstantType -eq [System.Management.Automation.Language.StringConstantType]::DoubleQuotedHereString) { return , [string[]]@() }
        $pieces = Get-LayoutStringPart $Leaf
        foreach ($literal in $pieces.Literals) { if ($literal -match '\s') { return , [string[]]@() } }
        $results = [System.Collections.Generic.List[string]]::new()
        $results.Add($pieces.Literals[0])
        for ($i = 0; $i -lt $pieces.Nested.Count; $i++) {
            $options = @('?')
            if ($pieces.Nested[$i] -is [System.Management.Automation.Language.VariableExpressionAst]) {
                $set = Get-LayoutLiteralSet $pieces.Nested[$i] $Index
                if ($set.Count -gt 0) { $options = $set }
            }
            $next = [System.Collections.Generic.List[string]]::new()
            foreach ($prefix in $results) {
                foreach ($option in $options) {
                    if ($next.Count -ge 64) { break }
                    $next.Add($prefix + $option + $pieces.Literals[$i + 1])
                }
            }
            $results = $next
        }
        return , $results.ToArray()
    }

    # ---------------------------------------------------------------- the detector
    function script:Get-LayoutDataSite {
        param($Ast, [string]$File)
        $sites = [System.Collections.Generic.List[object]]::new()
        $sourceText = $Ast.Extent.Text
        $mentionsAName = $false
        foreach ($known in $script:dataNames) { if ($sourceText.IndexOf($known, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $mentionsAName = $true } }
        if (-not $mentionsAName) { return , $sites.ToArray() }
        $index = New-LayoutIndex $Ast
        $leaves = $Ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
                $node -is [System.Management.Automation.Language.ExpandableStringExpressionAst] -or
                $node -is [System.Management.Automation.Language.VariableExpressionAst]
            }, $true)
        foreach ($leaf in $leaves) {
            foreach ($candidate in (Get-LayoutCandidate $leaf $index)) {
                if ($candidate -match '\s') { continue }
                $parts = @($candidate -split '[\\/]' | Where-Object { $_ -ne '' })
                if ($parts.Count -eq 0) { continue }
                $last = $parts[$parts.Count - 1]
                $name = @($script:dataNames | Where-Object { $_ -ieq $last })
                if ($name.Count -eq 0) { continue }
                # With a separator in the string the path component right before the name is read from the string itself; a BARE name is a path
                # only where it is handed to a command or a static System.IO call, and the component before it is the previous Join-Path argument.
                $bare = $candidate -notmatch '[\\/]'
                if ($bare -and -not (Test-LayoutPathUse $leaf)) { continue }
                $before = ''
                if ($bare) { $before = Get-LayoutPrecedingComponent $leaf }
                elseif ($parts.Count -ge 2) { $before = $parts[$parts.Count - 2] }
                $kind = if ($before -ieq 'data') { 'DATA' } else { 'ROOT' }
                $sites.Add([pscustomobject]@{ File = $File; Name = $name[0]; Kind = $kind; Offset = $leaf.Extent.StartOffset; Line = $leaf.Extent.StartLineNumber; Candidate = $candidate; Node = $leaf })
            }
        }
        return , $sites.ToArray()
    }

    function script:Get-LayoutFixtureSite {
        param([string]$Source)
        return , (Get-LayoutDataSite (Get-LayoutAstFromText $Source) 'fixture.ps1')
    }

    function script:Format-LayoutSite {
        param($Sites)
        return (@($Sites | ForEach-Object { '{0}:{1}' -f $_.Kind, $_.Name } | Sort-Object) -join ' ')
    }

    function script:Test-LayoutInside {
        param($Node, $Container)
        for ($up = $Node; $null -ne $up; $up = $up.Parent) { if ([object]::ReferenceEquals($up, $Container)) { return $true } }
        return $false
    }

    # The allow-listed blocks, found by AST node: the function by its name, the loop by the literal list it iterates.
    function script:Find-LayoutSweepTreeFunction {
        param($Ast)
        $all = Get-LayoutNode $Ast ([System.Management.Automation.Language.FunctionDefinitionAst])
        return , @($all | Where-Object { $_.Name -ieq 'Test-SweepTree' })
    }

    function script:Find-LayoutCatalogueLoop {
        param($Ast)
        $index = New-LayoutIndex $Ast
        $hits = [System.Collections.Generic.List[object]]::new()
        foreach ($loop in (Get-LayoutNode $Ast ([System.Management.Automation.Language.ForEachStatementAst]))) {
            $set = Get-LayoutLiteralSet $loop.Condition $index
            $hasBoth = $true
            foreach ($required in $script:catalogueNames) { if (@($set | Where-Object { $_ -ieq $required }).Count -eq 0) { $hasBoth = $false } }
            if ($hasBoth) { $hits.Add($loop) }
        }
        return , $hits.ToArray()
    }

    # ---------------------------------------------------------------- a fresh pwsh with a hard timeout
    # The script is launched with -File unless -FromSession is given. -FromSession launches it the way a consultant types it, from a session: the child runs -Command with the text
    # & '<script>' followed by the arguments. The two launches differ in the one scope fact that tells $PSScriptRoot from $global:PSScriptRoot: under -File the script is the top-level
    # script, so its script scope IS the global scope and both variables hold its folder; called with & from a session, $PSScriptRoot holds the folder of the script and
    # $global:PSScriptRoot is the session's own, an empty string. The text is built by one rule: an argument that starts like a parameter (a letter after the dash: -SkipEXO:$false,
    # -ReportPeriod) is written as it is, so that the session parses it as a parameter token and reads $false as the value; any other argument is a value and is single-quoted with
    # each ' doubled, so that a space, a $ or a quote in it stays text.
    function script:Invoke-LayoutChild {
        param([string]$ScriptPath, [string[]]$ScriptArguments = @(), [string]$WorkingDirectory, [int]$TimeoutSeconds = 60, [switch]$FromSession)
        $start = [System.Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $script:pwshPath
        $start.WorkingDirectory = $WorkingDirectory
        $start.UseShellExecute = $false
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $launch = @('-File', $ScriptPath) + @($ScriptArguments)
        if ($FromSession) {
            $commandText = "& '" + $ScriptPath.Replace("'", "''") + "'"
            foreach ($argument in $ScriptArguments) {
                if ($argument -match '^-[A-Za-z]') { $commandText += ' ' + $argument }
                else { $commandText += " '" + $argument.Replace("'", "''") + "'" }
            }
            $launch = @('-Command', $commandText)
        }
        foreach ($argument in (@('-NoProfile', '-NonInteractive') + $launch)) { [void]$start.ArgumentList.Add($argument) }
        $process = [System.Diagnostics.Process]::Start($start)
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            try { $process.Kill($true) } catch { Write-Verbose "the child had already gone: $($_.Exception.Message)" }
            $process.WaitForExit()
            throw "the child pwsh ($ScriptPath) did not finish within $TimeoutSeconds seconds"
        }
        $process.WaitForExit()
        return [pscustomobject]@{ ExitCode = $process.ExitCode; Output = $stdout.GetAwaiter().GetResult(); Error = $stderr.GetAwaiter().GetResult() }
    }

    function script:Write-LayoutFile {
        param([string]$Path, [string]$Content)
        [void](New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force)
        [System.IO.File]::WriteAllText($Path, $Content, [System.Text.UTF8Encoding]::new($false))
    }

    # ---------------------------------------------------------------- git, for the files the production scan is limited to
    # The git on the PATH, or $null when there is none. With -CommandType Application Get-Command returns EVERY git.exe on the PATH (a Git for Windows
    # install can put two there, its cmd and its mingw64\bin) and a list is not a file name, so the first is taken: the one a shell would run.
    function script:Get-LayoutGitPath {
        try { return [string](Get-Command git -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source }
        catch { return $null }
    }

    # One git call in a Process of its own: the arguments go over one by one (a folder with a space needs no quoting), the output is decoded as UTF-8 (a piped
    # call decodes with the console code page and silently drops every non-ASCII file name -- the lesson of tools/Invoke-LoaScriptAnalysis.ps1), the call is
    # killed after TimeoutSeconds, and no GIT_* variable of the caller reaches it: a git hook's GIT_DIR or GIT_INDEX_FILE would aim -C at that repository
    # instead of the folder asked about, and the fixtures below CREATE repositories.
    function script:Invoke-LayoutGit {
        param([string]$Directory, [string[]]$GitArguments, [int]$TimeoutSeconds = $script:gitTimeoutSeconds)
        $git = Get-LayoutGitPath
        if ($null -eq $git) { throw 'git is not on the PATH' }
        $start = [System.Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $git
        $start.UseShellExecute = $false
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $start.StandardOutputEncoding = [System.Text.Encoding]::UTF8
        $start.StandardErrorEncoding = [System.Text.Encoding]::UTF8
        foreach ($variable in @($start.Environment.Keys | Where-Object { $_ -like 'GIT_*' })) { [void]$start.Environment.Remove($variable) }
        foreach ($argument in (@('-C', $Directory) + @($GitArguments))) { [void]$start.ArgumentList.Add($argument) }
        $limitMilliseconds = $TimeoutSeconds * 1000
        $process = [System.Diagnostics.Process]::Start($start)
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($limitMilliseconds)) {
            try { $process.Kill($true) } catch { Write-Verbose "git had already gone: $($_.Exception.Message)" }
            $process.WaitForExit()
            throw "git $($GitArguments -join ' ') did not finish within $TimeoutSeconds seconds"
        }
        $process.WaitForExit()
        return [pscustomobject]@{ ExitCode = $process.ExitCode; Output = $stdout.GetAwaiter().GetResult(); Error = $stderr.GetAwaiter().GetResult() }
    }

    # A git call the fixtures cannot go on without: a failure names the call and git's own complaint.
    function script:Invoke-LayoutGitChecked {
        param([string]$Directory, [string[]]$GitArguments)
        $run = Invoke-LayoutGit -Directory $Directory -GitArguments $GitArguments
        if ($run.ExitCode -ne 0) { throw "git $($GitArguments -join ' ') failed in $Directory (exit $($run.ExitCode)): $($run.Error.Trim())" }
        return $run
    }

    # A real, empty repository in a fixture folder. No commit is ever needed (--cached lists what is staged). A machine-wide core.autocrlf would make git warn
    # about the LF files the fixtures write, so this repository opts out of it.
    function script:New-LayoutGitRepository {
        param([string]$Path)
        [void](New-Item -ItemType Directory -Path $Path -Force)
        [void](Invoke-LayoutGitChecked -Directory $Path -GitArguments @('init', '-q'))
        [void](Invoke-LayoutGitChecked -Directory $Path -GitArguments @('config', 'core.autocrlf', 'false'))
    }

    # What Git can see under a root -- tracked, or untracked and not ignored -- as a set of root-relative paths with forward slashes, compared without case (after
    # a case-only rename the index and the disk spell a file differently, and the walk reads the disk's spelling). The pathspecs carry :(icase) because the walk
    # takes .PS1 as it takes .ps1, while a plain *.ps1 pathspec skips an upper-case extension even where core.ignorecase is on (-z already stops git from quoting
    # paths; core.quotepath=false is the analyzer runner's belt and braces).
    # $null means Git does not decide this root and the walk alone does: git is not on the PATH, the root is not inside a repository, or it is not the TOP LEVEL
    # of one (a plain copy, the mutation runner's scratch copies, a fixture, a folder nested inside some other repository, whose .gitignore must not filter it).
    # The top level is compared as a path, so a root reached through a junction or a subst drive (git names the real path) is not taken for one: the walk
    # decides there, which is the wider answer and never the narrower. Once git says the root IS the top level of a work tree nothing falls back any more: a
    # listing that fails throws, because a scan that quietly widened is how a gitignored file once turned this gate red.
    function script:Get-LayoutGitVisibleSet {
        param([string]$Root)
        if ($null -eq (Get-LayoutGitPath)) { return $null }
        $top = Invoke-LayoutGit -Directory $Root -GitArguments @('rev-parse', '--show-toplevel')
        if ($top.ExitCode -ne 0) { return $null }
        $topLevel = [System.IO.Path]::GetFullPath($top.Output.Trim()).TrimEnd('\', '/')
        if ($topLevel -ine $Root) { return $null }
        $listing = Invoke-LayoutGit -Directory $Root -GitArguments @('-c', 'core.quotepath=false', 'ls-files', '-z', '--cached', '--others', '--exclude-standard', '--', ':(icase)*.ps1', ':(icase)*.psm1', ':(icase)*.psd1')
        if ($listing.ExitCode -ne 0) { throw "git ls-files failed in the work tree $Root (exit $($listing.ExitCode)): $($listing.Error.Trim())" }
        $visible = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($path in $listing.Output.Split([char]0, [System.StringSplitOptions]::RemoveEmptyEntries)) { [void]$visible.Add($path) }
        return , $visible
    }

    # ---------------------------------------------------------------- the production PowerShell files
    # THE WALK. Every *.ps1, *.psm1 and *.psd1 under a root, found by hand so that no junction or symlink is ever followed: the reparse-point attribute is
    # tested on every entry before anything is entered or read. The folders named in SkipTopLevel are skipped by name, at the top only (scenarios/tests is
    # scanned). Group is the top-level folder, or 'root' for a file that sits at the root; Relative has forward slashes, the way the allow-list names a file.
    function script:Get-LayoutWalkFile {
        param([string]$Root, [string[]]$SkipTopLevel)
        $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
        $extensions = @('.ps1', '.psm1', '.psd1')
        $found = [System.Collections.Generic.List[object]]::new()
        $pending = [System.Collections.Generic.Stack[object]]::new()
        $pending.Push([pscustomobject]@{ Directory = [System.IO.DirectoryInfo]::new($rootFull); Top = '' })
        while ($pending.Count -gt 0) {
            $current = $pending.Pop()
            foreach ($entry in $current.Directory.EnumerateFileSystemInfos()) {
                if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                if ($entry -is [System.IO.DirectoryInfo]) {
                    if ($current.Top -eq '' -and $entry.Name -in $SkipTopLevel) { continue }
                    $top = $current.Top
                    if ($top -eq '') { $top = $entry.Name }
                    $pending.Push([pscustomobject]@{ Directory = $entry; Top = $top })
                }
                elseif ($entry.Extension -in $extensions) {
                    $group = $current.Top
                    if ($group -eq '') { $group = 'root' }
                    $found.Add([pscustomobject]@{ Group = $group; Relative = $entry.FullName.Substring($rootFull.Length + 1).Replace('\', '/'); Path = $entry.FullName })
                }
            }
        }
        return , @($found | Sort-Object Relative)
    }

    # THE SCAN. The walk, narrowed to the files Git can see when the root is the top level of a Git work tree (Get-LayoutGitVisibleSet: tracked, or untracked
    # and not ignored). The scanned set is the INTERSECTION and nothing else: the walk decides what exists (a Git-visible path behind a junction or a symlink is
    # never read, and a file that is only in the index is not there to read) and Git only takes out what is not part of the repository, such as a gitignored
    # local file on a developer's checkout. Where Git does not decide the root, the walk is the scan.
    function script:Get-LayoutProductionFile {
        param([string]$Root, [string[]]$SkipTopLevel)
        $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
        $walked = Get-LayoutWalkFile -Root $rootFull -SkipTopLevel $SkipTopLevel
        $visible = Get-LayoutGitVisibleSet -Root $rootFull
        if ($null -eq $visible) { return , @($walked) }
        return , @($walked | Where-Object { $visible.Contains($_.Relative) })
    }

    # ---------------------------------------------------------------- what the moved scripts tell the reader
    # A runnable hint is a string that tells the reader to start a moved script or generator: Run / pwsh -File / node, then a path, then the name. What stands
    # between the introducer and the name is what the move changed, so the caller is told whether the folder the script now lives in is right before the name.
    # Prose that merely mentions a name is not a hint, and comments are out of scope here (the help pin owns the .EXAMPLE lines).
    function script:Get-LayoutRunnableHint {
        param([string]$File, [string]$Text, [int]$Line)
        $names = 'M365-(?:Heatmap|SummaryXLS|AssessmentDoc|RemediationPlan|RemediationDoc|MakeXLS)\.ps1|generate-report\.js|remediation-doc\.js'
        $pattern = '(?i)(?:\bRun\s+|\bpwsh(?:\.exe)?\s+(?:-\w+\s+)*-File\s+|\bnode\s+)(?<before>\S*?)(?<name>' + $names + ')'
        $hints = [System.Collections.Generic.List[object]]::new()
        foreach ($found in [regex]::Matches($Text, $pattern)) {
            $name = $found.Groups['name'].Value
            $folder = if ($name -like '*.ps1') { 'postprocess' } else { 'report' }
            $hasFolder = $found.Groups['before'].Value -match ('(?i)(?:^|[^\w-])' + $folder + '[\\/]$')
            $hints.Add([pscustomobject]@{ File = $File; Line = $Line; Name = $name; Folder = $folder; Text = $found.Value; HasFolder = $hasFolder })
        }
        return , $hints.ToArray()
    }

    # The text of one .PARAMETER section of a script's comment-based help, its lines joined by a space ($null when the script has no such section).
    function script:Get-LayoutHelpParameterText {
        param($Tokens, [string]$Name)
        $help = @($Tokens | Where-Object { $_.Kind -eq [System.Management.Automation.Language.TokenKind]::Comment -and $_.Text.StartsWith('<#') -and $_.Text -match '\.SYNOPSIS' } | Select-Object -First 1)
        if ($help.Count -eq 0) { return $null }
        $lines = [System.Collections.Generic.List[string]]::new()
        $inside = $false
        $present = $false
        foreach ($line in ($help[0].Text -split '\r?\n')) {
            if ($line -match '^\s*\.(?<keyword>[A-Za-z]+)\b(?<rest>.*)$') {
                $inside = ($Matches['keyword'] -ieq 'PARAMETER' -and $Matches['rest'].Trim() -ieq $Name)
                if ($inside) { $present = $true }
                continue
            }
            if ($inside -and $line.Trim() -ne '' -and $line.Trim() -ne '#>') { $lines.Add($line.Trim()) }
        }
        if (-not $present) { return $null }
        return ($lines -join ' ')
    }

    # ---------------------------------------------------------------- the six post-processors, parsed once
    $script:pp = @{}
    foreach ($ppName in $script:postprocessNames) {
        $ppPath = Join-Path $script:repoRoot "postprocess\$ppName"
        if (Test-Path -LiteralPath $ppPath) { $script:pp[$ppName] = Get-LayoutAstFromFile $ppPath }
    }

    function script:Get-PostprocessAst {
        param([string]$Name)
        if (-not $script:pp.ContainsKey($Name)) { throw "postprocess\$Name does not exist" }
        if ($script:pp[$Name].Errors.Count -gt 0) { throw "postprocess\$Name does not parse: $($script:pp[$Name].Errors -join '; ')" }
        return $script:pp[$Name].Ast
    }

    # ---------------------------------------------------------------- PR B: the orchestrator is Invoke-M365LOA.ps1, and M365-LOA-v08.ps1 is its forwarding stub
    # The group a scanned file reports under: its top-level folder, 'root' for a file at the root, and 'orchestrator' for THE orchestrator. The orchestrator is found
    # by its file name here and nowhere else; that the file under that name really is the orchestrator, and not a stub that took over a name, is the shape pin
    # (Get-LayoutOrchestratorShapeFault) of the identity Describe at the end of this file.
    function script:Get-LayoutScanGroup {
        param($Entry)
        if ($Entry.Relative -eq 'Invoke-M365LOA.ps1') { return 'orchestrator' }
        return [string]$Entry.Group
    }

    # What makes a script the orchestrator and not a forwarding stub, as the facts that do NOT hold (an empty list when all of them do): it opens with the Classes
    # using statement (the one fact the stub does not share: it imports nothing, so it has no use for the module), its parameter block carries exactly one attribute,
    # CmdletBinding, and it requires PowerShell 7.0 (the two facts the stub copies on purpose).
    function script:Get-LayoutOrchestratorShapeFault {
        param($Ast)
        $faults = [System.Collections.Generic.List[string]]::new()
        $usings = @($Ast.UsingStatements)
        if ($usings.Count -eq 0) { $faults.Add('it has no using statement') }
        elseif ($usings[0].UsingStatementKind -ne [System.Management.Automation.Language.UsingStatementKind]::Module -or $usings[0].Name.Value -notmatch '(^|[\\/])modules[\\/]Classes\.psm1$') {
            $faults.Add("its first using statement is not a using module of modules/Classes.psm1: $($usings[0].Extent.Text)")
        }
        if ($null -eq $Ast.ParamBlock) { $faults.Add('it has no parameter block') }
        else {
            $attributes = @($Ast.ParamBlock.Attributes)
            if ($attributes.Count -ne 1 -or $attributes[0].TypeName.Name -ne 'CmdletBinding') { $faults.Add('its parameter block does not carry exactly one attribute, CmdletBinding') }
        }
        if ($null -eq $Ast.ScriptRequirements -or $null -eq $Ast.ScriptRequirements.RequiredPSVersion -or $Ast.ScriptRequirements.RequiredPSVersion.ToString() -ne '7.0') { $faults.Add('it does not require PowerShell 7.0') }
        return , $faults.ToArray()
    }

    # The orchestrator's parameter block as text, cut with the two marker lines the stub was built with: the line that is exactly [CmdletBinding()] and the first line
    # after it that is exactly a closing parenthesis. The line right after the first marker must be exactly param( ; line endings are folded to LF.
    function script:Get-LayoutParamBlockText {
        param([string]$Path)
        $lines = @(([System.IO.File]::ReadAllText($Path) -replace "`r`n", "`n") -split "`n")
        $first = [array]::IndexOf($lines, '[CmdletBinding()]')
        if ($first -lt 0) { throw "$Path has no line that is exactly [CmdletBinding()]" }
        if ($lines[$first + 1] -cne 'param(') { throw "in $Path the line after [CmdletBinding()] is not exactly param(" }
        $last = -1
        for ($i = $first + 1; $i -lt $lines.Count; $i++) { if ($lines[$i] -ceq ')') { $last = $i; break } }
        if ($last -lt 0) { throw "$Path has no line that is exactly ) after [CmdletBinding()]" }
        return ($lines[$first..$last] -join "`n")
    }

    # What a child process printed, as lines (CRLF or LF, no trailing empty line); an empty output is an empty list.
    function script:Split-LayoutOutputLine {
        param([string]$Text)
        $folded = ($Text -replace "`r`n", "`n").TrimEnd("`n")
        if ($folded -eq '') { return , [string[]]@() }
        return , [string[]]($folded -split "`n")
    }

    # The file name the missing-connection-file message sends the operator to: the one string of the module that contains 'LOA-Connection.json not found', read as
    # 'next to <name>.' (the name ends at the first full stop that is followed by white space or the end of the string).
    function script:Get-LayoutConnectionMessageTarget {
        param($Ast)
        $constants = Get-LayoutNode $Ast ([System.Management.Automation.Language.StringConstantExpressionAst])
        $expandables = Get-LayoutNode $Ast ([System.Management.Automation.Language.ExpandableStringExpressionAst])
        $messages = @(($constants + $expandables) | Where-Object { ([string]$_.Value) -like '*LOA-Connection.json not found*' })
        if ($messages.Count -ne 1) { throw "expected exactly one string that contains 'LOA-Connection.json not found', found $($messages.Count)" }
        $found = [regex]::Match([string]$messages[0].Value, 'next to (\S+?)\.(\s|$)')
        if (-not $found.Success) { throw "the message has no 'next to <name>.': $($messages[0].Value)" }
        return $found.Groups[1].Value
    }

    # ---------------------------------------------------------------- the drift guard: which text files of a repository hold a string
    # Every file under a root that a reader can open, of ANY type, as root-relative paths with forward slashes. Where the root is the top level of a Git work tree (the
    # test Get-LayoutGitVisibleSet makes) these are the TRACKED files Git lists (ls-files --cached, with no pathspec and so no extension list): an untracked local note on
    # a developer's checkout is not part of the repository and never ships, so it is not read, and the guard sees what CI and a clean clone see. The walk by hand is for a
    # root that is no work tree (a plain copy, the mutation runner's scratch copies, a fixture): it never enters a reparse point and skips the top-level folders named in
    # SkipTopLevel. A path Git lists that is not a file on the disk (an index entry whose file is gone), or that sits behind a link, is left out. Once Git says the root is
    # a work tree a Git failure throws. Get-LayoutWalkFile and Get-LayoutProductionFile are left alone: they list scripts only, and their own fixtures pin them (the
    # production scan keeps --others, which is its own contract; this guard asks what ships). It lists Markdown too: leaving it out is the guard's rule, in Find-LayoutTextHolder.
    function script:Get-LayoutRepositoryFile {
        param([string]$Root, [string[]]$SkipTopLevel)
        $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
        $relatives = [System.Collections.Generic.List[string]]::new()
        $gitDecides = $false
        if ($null -ne (Get-LayoutGitPath)) {
            $topLevel = Invoke-LayoutGit -Directory $rootFull -GitArguments @('rev-parse', '--show-toplevel')
            if ($topLevel.ExitCode -eq 0 -and [System.IO.Path]::GetFullPath($topLevel.Output.Trim()).TrimEnd('\', '/') -ieq $rootFull) { $gitDecides = $true }
        }
        if ($gitDecides) {
            $listing = Invoke-LayoutGit -Directory $rootFull -GitArguments (@('-c', 'core.quotepath=false') + @('ls-files', '-z', '--cached'))
            if ($listing.ExitCode -ne 0) { throw "git ls-files failed in the work tree $rootFull (exit $($listing.ExitCode)): $($listing.Error.Trim())" }
            foreach ($path in $listing.Output.Split([char]0, [System.StringSplitOptions]::RemoveEmptyEntries)) { $relatives.Add($path) }
        }
        else {
            # The folders still to read, each with the top-level folder it sits under ('' for the root itself). Written apart from Get-LayoutWalkFile on purpose: the
            # mutation tests of that function name its lines one by one, and a second copy of a line would make each of them ambiguous.
            $folders = [System.Collections.Generic.Stack[object]]::new()
            $folders.Push([pscustomobject]@{ FullName = $rootFull; Under = '' })
            while ($folders.Count -gt 0) {
                $folder = $folders.Pop()
                foreach ($item in [System.IO.DirectoryInfo]::new($folder.FullName).EnumerateFileSystemInfos()) {
                    if ($item.Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint)) { continue }
                    if ($item -is [System.IO.DirectoryInfo]) {
                        if ($folder.Under -eq '' -and $SkipTopLevel -contains $item.Name) { continue }
                        $under = $folder.Under
                        if ($under -eq '') { $under = $item.Name }
                        $folders.Push([pscustomobject]@{ FullName = $item.FullName; Under = $under })
                    }
                    else { $relatives.Add(($item.FullName.Substring($rootFull.Length + 1) -replace '\\', '/')) }
                }
            }
        }
        $files = [System.Collections.Generic.List[object]]::new()
        foreach ($relative in $relatives) {
            $onDisk = $rootFull
            $reachable = $true
            foreach ($segment in ($relative -split '/')) {
                $onDisk = Join-Path $onDisk $segment
                if (-not (Test-Path -LiteralPath $onDisk)) { $reachable = $false; break }
                if ([System.IO.File]::GetAttributes($onDisk).HasFlag([System.IO.FileAttributes]::ReparsePoint)) { $reachable = $false; break }
            }
            if ($reachable -and [System.IO.File]::Exists($onDisk)) { $files.Add([pscustomobject]@{ Relative = $relative; Path = $onDisk }) }
        }
        return , @($files | Sort-Object Relative)
    }

    # A file counts as text when its first $script:textProbeBytes bytes hold no NUL byte: a closed rule, not an extension list (an image, a font, a workbook or a zip
    # typically has a NUL byte in its first bytes). A UTF-16 file therefore counts as binary; the repository has none.
    function script:Test-LayoutTextFile {
        param([string]$Path)
        $buffer = [byte[]]::new($script:textProbeBytes)
        $filled = 0
        $stream = [System.IO.File]::OpenRead($Path)
        try {
            while ($filled -lt $buffer.Length) {
                $read = $stream.Read($buffer, $filled, $buffer.Length - $filled)
                if ($read -le 0) { break }
                $filled += $read
            }
        }
        finally { $stream.Dispose() }
        for ($i = 0; $i -lt $filled; $i++) { if ($buffer[$i] -eq 0) { return $false } }
        return $true
    }

    # The root-relative paths of the text files under a root that contain a string, whatever its letter case, beside every text file that was read: the second list is what shows that a
    # scan that found nothing did read something. The match ignores case because Windows resolves a script path without regard to case: a file that writes the retired name in another
    # case still runs the stub today and breaks the release after, so it is a live dependency this guard has to find. A Markdown file is left out BEFORE the text test, whichever arm of
    # Get-LayoutRepositoryFile listed it ($script:markdownSuffix).
    function script:Find-LayoutTextHolder {
        param([string]$Root, [string[]]$SkipTopLevel, [string]$Needle)
        $scanned = [System.Collections.Generic.List[string]]::new()
        $holders = [System.Collections.Generic.List[string]]::new()
        foreach ($file in (Get-LayoutRepositoryFile -Root $Root -SkipTopLevel $SkipTopLevel)) {
            if ($file.Relative -match $script:markdownSuffix) { continue }
            if (-not (Test-LayoutTextFile $file.Path)) { continue }
            $scanned.Add($file.Relative)
            $text = [System.IO.File]::ReadAllText($file.Path, [System.Text.UTF8Encoding]::new($false))
            if ($text.Contains($Needle, [System.StringComparison]::OrdinalIgnoreCase)) { $holders.Add($file.Relative) }
        }
        return [pscustomobject]@{ Scanned = $scanned.ToArray(); Holders = $holders.ToArray() }
    }
}

Describe 'Repo layout (R3) -- postprocess holds exactly the six post-processors' {
    It 'holds the six .ps1 files and no other script' {
        $folder = Join-Path $script:repoRoot 'postprocess'
        Test-Path -LiteralPath $folder -PathType Container | Should -BeTrue -Because 'the post-processors left the repository root for postprocess/'
        $names = @(Get-ChildItem -LiteralPath $folder -File | Where-Object { $_.Extension -ieq '.ps1' } | ForEach-Object { $_.Name } | Sort-Object)
        ($names -join ';') | Should -BeExactly ($script:postprocessNames -join ';') -Because 'a seventh script, or a missing one, changes what the layout guards below cover'
    }

    It 'parses every one of them without an error' {
        foreach ($name in $script:postprocessNames) {
            $script:pp.ContainsKey($name) | Should -BeTrue -Because "postprocess\$name exists"
            $script:pp[$name].Errors | Should -BeNullOrEmpty -Because "postprocess\$name must parse for the AST checks to mean anything"
        }
    }
}

Describe 'Repo layout (R3) -- the post-processors reach the repository through its root, not through the working directory' {
    It '<Script>: assigns $repoRoot exactly once, as Split-Path -Parent $PSScriptRoot, before anything reads it' -ForEach @(
        @{ Script = 'M365-Heatmap.ps1'; UsesRepoRoot = $true }
        @{ Script = 'M365-SummaryXLS.ps1'; UsesRepoRoot = $false }
        @{ Script = 'M365-AssessmentDoc.ps1'; UsesRepoRoot = $true }
        @{ Script = 'M365-RemediationPlan.ps1'; UsesRepoRoot = $true }
        @{ Script = 'M365-RemediationDoc.ps1'; UsesRepoRoot = $true }
        @{ Script = 'M365-MakeXLS.ps1'; UsesRepoRoot = $true }
    ) {
        $ast = Get-PostprocessAst $Script
        $assignments = Get-LayoutAssignment $ast 'repoRoot'
        $variables = Get-LayoutVariableNode $ast 'repoRoot'
        if (-not $UsesRepoRoot) {
            $variables.Count | Should -Be 0 -Because "$Script reads no repository resource through a root, so it must not name one"
            $assignments.Count | Should -Be 0
        }
        else {
            $assignments.Count | Should -Be 1 -Because '$repoRoot is assigned exactly once'
            (Get-LayoutShape $assignments[0].Right) | Should -Be 'Split-Path -Parent $PSScriptRoot' -Because 'the repository root is the parent of the folder the script lives in'
            $others = @($variables | Where-Object { -not [object]::ReferenceEquals($_, $assignments[0].Left) })
            $others.Count | Should -BeGreaterThan 0 -Because "non-vacuity: $Script reads `$repoRoot"
            foreach ($read in $others) {
                $read.Extent.StartOffset | Should -BeGreaterThan $assignments[0].Extent.EndOffset -Because "the read at line $($read.Extent.StartLineNumber) must come after the assignment"
            }
        }
    }

    It '<Script>: uses $PSScriptRoot <Uses> time(s), each one inside Split-Path -Parent $PSScriptRoot: the $repoRoot assignment and <InDefault> default output folder(s)' -ForEach @(
        @{ Script = 'M365-Heatmap.ps1'; Uses = 1; InDefault = 0 }
        @{ Script = 'M365-SummaryXLS.ps1'; Uses = 0; InDefault = 0 }
        @{ Script = 'M365-AssessmentDoc.ps1'; Uses = 1; InDefault = 0 }
        @{ Script = 'M365-RemediationPlan.ps1'; Uses = 2; InDefault = 1 }
        @{ Script = 'M365-RemediationDoc.ps1'; Uses = 2; InDefault = 1 }
        @{ Script = 'M365-MakeXLS.ps1'; Uses = 2; InDefault = 1 }
    ) {
        $ast = Get-PostprocessAst $Script
        $useNodes = Get-LayoutVariableNode $ast 'PSScriptRoot'
        $useNodes.Count | Should -Be $Uses -Because 'the $repoRoot assignment and, where the script has a default output folder, that default are the only places the script looks at its own folder'
        $repoAssignments = Get-LayoutAssignment $ast 'repoRoot'
        $outputParameters = @($ast.ParamBlock.Parameters | Where-Object { (Get-LayoutPlainName $_.Name) -ieq 'OutputFolder' -and $null -ne $_.DefaultValue })
        $assignmentHits = 0
        $defaultHits = 0
        foreach ($use in $useNodes) {
            $shape = if ($use.Parent -is [System.Management.Automation.Language.CommandAst]) { Get-LayoutShape $use.Parent } else { '<' + $use.Parent.GetType().Name + '>' }
            $shape | Should -Be 'Split-Path -Parent $PSScriptRoot' -Because "the use at line $($use.Extent.StartLineNumber) would read the postprocess folder instead of the repository"
            if ($repoAssignments.Count -eq 1 -and (Test-LayoutInside $use $repoAssignments[0])) { $assignmentHits++ }
            elseif ($outputParameters.Count -eq 1 -and (Test-LayoutInside $use $outputParameters[0].DefaultValue)) { $defaultHits++ }
        }
        $defaultHits | Should -Be $InDefault -Because 'only the three scripts with a default output folder use $PSScriptRoot there'
        $assignmentHits | Should -Be ($Uses - $InDefault) -Because 'every other use is the $repoRoot assignment itself'
    }

    It '<Script>: imports its repo modules (<Modules>) from $repoRoot\modules, and no other repo module' -ForEach @(
        @{ Script = 'M365-Heatmap.ps1'; Modules = 'TagDisplay' }
        @{ Script = 'M365-SummaryXLS.ps1'; Modules = '' }
        @{ Script = 'M365-AssessmentDoc.ps1'; Modules = 'DocxFinalize' }
        @{ Script = 'M365-RemediationPlan.ps1'; Modules = 'Helpers;RemediationEngine;TagDisplay' }
        @{ Script = 'M365-RemediationDoc.ps1'; Modules = 'DocxFinalize;Helpers;RemediationEngine' }
        @{ Script = 'M365-MakeXLS.ps1'; Modules = 'ExcelWriter' }
    ) {
        $ast = Get-PostprocessAst $Script
        $imports = @()
        foreach ($command in (Get-LayoutCommandNode $ast 'Import-Module')) {
            if ($command.Extent.Text -notmatch '\.psm1') { continue }
            $argument = $null
            for ($i = 1; $i -lt $command.CommandElements.Count; $i++) {
                if ($command.CommandElements[$i] -isnot [System.Management.Automation.Language.CommandParameterAst]) { $argument = $command.CommandElements[$i]; break }
            }
            $module = ''
            if ($argument -is [System.Management.Automation.Language.ExpandableStringExpressionAst] -and $argument.NestedExpressions.Count -eq 1 -and
                $argument.NestedExpressions[0] -is [System.Management.Automation.Language.VariableExpressionAst] -and (Get-LayoutPlainName $argument.NestedExpressions[0]) -ieq 'repoRoot') {
                $pieces = Get-LayoutStringPart $argument
                if ($pieces.Literals[0] -eq '' -and $pieces.Literals[1] -match '^\\modules\\(?<module>[A-Za-z]+)\.psm1$') { $module = $Matches['module'] }
            }
            $imports += [pscustomobject]@{ Module = $module; Line = $command.Extent.StartLineNumber; Text = $command.Extent.Text }
        }
        $unrooted = @($imports | Where-Object { $_.Module -eq '' } | ForEach-Object { "line $($_.Line): $($_.Text)" })
        $unrooted | Should -BeNullOrEmpty -Because 'every repo-module import must read "$repoRoot\modules\<name>.psm1" (a $PSScriptRoot path would look for modules/ inside postprocess/)'
        $found = (@($imports | ForEach-Object { $_.Module } | Sort-Object) -join ';')
        $found | Should -BeExactly $Modules -Because "$Script imports exactly these repo modules"
    }

    It '<Script>: reads the engagement config, the SKU data and the actions file through $repoRoot' -ForEach @(
        @{ Script = 'M365-RemediationPlan.ps1' }
        @{ Script = 'M365-RemediationDoc.ps1' }
    ) {
        $ast = Get-PostprocessAst $Script
        foreach ($expected in @(
                @{ Command = 'Get-EngagementConfig'; Shape = 'Get-EngagementConfig -ScriptRoot $repoRoot' }
                @{ Command = 'Initialize-SkuData'; Shape = 'Initialize-SkuData -ScriptRoot $repoRoot -WarningAction SilentlyContinue' }
            )) {
            $calls = Get-LayoutCommandNode $ast $expected.Command
            $calls.Count | Should -Be 1 -Because "$Script calls $($expected.Command) once"
            (Get-LayoutShape $calls[0]) | Should -Be $expected.Shape -Because "$($expected.Command) takes the repository root, not the postprocess folder"
        }
        $actions = Get-LayoutAssignment $ast 'actionsPath'
        $actions.Count | Should -Be 1
        (Get-LayoutShape $actions[0].Right) | Should -Be 'Join-Path $repoRoot remediation\RemediationActions.json' -Because 'the actions file is joined from the repository root'
    }

    It '<Script>: reads the fonts from $repoRoot\assets\fonts' -ForEach @(
        @{ Script = 'M365-Heatmap.ps1' }
        @{ Script = 'M365-RemediationPlan.ps1' }
    ) {
        $ast = Get-PostprocessAst $Script
        $fonts = Get-LayoutAssignment $ast '_fontDir'
        $fonts.Count | Should -Be 1
        (Get-LayoutShape $fonts[0].Right) | Should -Be 'Join-Path $repoRoot assets fonts' -Because 'assets/ stays at the repository root'
    }

    It 'M365-Heatmap.ps1: reads its four price-list lookups and its catalogue from $repoRoot\data' {
        $ast = Get-PostprocessAst 'M365-Heatmap.ps1'
        $expandables = Get-LayoutNode $ast ([System.Management.Automation.Language.ExpandableStringExpressionAst])
        $prices = @($expandables | Where-Object { $_.Extent.Text -like '*M365SkuPricing.csv"' })
        $prices.Count | Should -Be 4 -Because 'two price blocks, each a Test-Path and an Import-Csv'
        foreach ($price in $prices) {
            $pieces = Get-LayoutStringPart $price
            $names = @($pieces.Nested | ForEach-Object { Get-LayoutPlainName $_ })
            ($names -join ',') | Should -BeExactly 'repoRoot' -Because "the price read at line $($price.Extent.StartLineNumber) is rooted at the repository"
            $pieces.Literals[1] | Should -BeExactly '\data\M365SkuPricing.csv' -Because "the price read at line $($price.Extent.StartLineNumber) names the data folder"
        }
        $catalogue = Get-LayoutAssignment $ast 'skuCatalogueFile'
        $catalogue.Count | Should -Be 1
        (Get-LayoutShape $catalogue[0].Right) | Should -Be 'Join-Path $repoRoot data\M365SkuData.json' -Because 'the catalogue read names the repository root and the data folder'
    }

    It '<Script>: finds its Word generator under $repoRoot\report (<Generator>)' -ForEach @(
        @{ Script = 'M365-AssessmentDoc.ps1'; Generator = 'generate-report.js' }
        @{ Script = 'M365-RemediationDoc.ps1'; Generator = 'remediation-doc.js' }
    ) {
        $ast = Get-PostprocessAst $Script
        $directory = Get-LayoutAssignment $ast 'generatorDir'
        $directory.Count | Should -Be 1
        (Get-LayoutShape $directory[0].Right) | Should -Be 'Join-Path $repoRoot report' -Because 'the generators moved to report/'
        $path = Get-LayoutAssignment $ast 'generatorPath'
        $path.Count | Should -Be 1
        (Get-LayoutShape $path[0].Right) | Should -Be "Join-Path `$generatorDir $Generator" -Because 'the generator path is joined from the generator folder and its own file'
    }

    It '<Script>: probes node_modules\docx at the repository root, not beside the generator or the script' -ForEach @(
        @{ Script = 'M365-AssessmentDoc.ps1' }
        @{ Script = 'M365-RemediationDoc.ps1' }
    ) {
        $ast = Get-PostprocessAst $Script
        $probe = Get-LayoutAssignment $ast 'docxModulePath'
        $probe.Count | Should -Be 1
        (Get-LayoutShape $probe[0].Right) | Should -Be 'Join-Path $repoRoot node_modules docx' -Because 'a probe under report/ or postprocess/ would run npm install there and create a second node_modules without a word'
    }

    It '<Script>: runs npm install with the repository root as its working directory' -ForEach @(
        @{ Script = 'M365-AssessmentDoc.ps1' }
        @{ Script = 'M365-RemediationDoc.ps1' }
    ) {
        $ast = Get-PostprocessAst $Script
        $push = Get-LayoutCommandNode $ast 'Push-Location'
        $push.Count | Should -Be 1
        (Get-LayoutShape $push[0]) | Should -Be 'Push-Location $repoRoot' -Because 'npm install reads and writes package.json and node_modules in its working directory'
        $commands = Get-LayoutNode $ast ([System.Management.Automation.Language.CommandAst])
        $installs = @($commands | Where-Object {
                $_.CommandElements.Count -ge 2 -and $_.CommandElements[0] -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $_.CommandElements[0].Value -ieq 'npm' -and
                $_.CommandElements[1] -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $_.CommandElements[1].Value -ieq 'install' })
        $installs.Count | Should -Be 1 -Because 'one npm install'
        $push[0].Extent.StartOffset | Should -BeLessThan $installs[0].Extent.StartOffset -Because 'the working directory is changed BEFORE npm install runs'
    }

    It '<Script>: names $repoRoot in the manual-install message and defines no $scriptDir' -ForEach @(
        @{ Script = 'M365-AssessmentDoc.ps1' }
        @{ Script = 'M365-RemediationDoc.ps1' }
    ) {
        $ast = Get-PostprocessAst $Script
        $errorCalls = Get-LayoutCommandNode $ast 'Write-Error'
        $messages = @($errorCalls | Where-Object {
                $_.CommandElements.Count -ge 2 -and $_.CommandElements[1] -is [System.Management.Automation.Language.ExpandableStringExpressionAst] -and $_.CommandElements[1].Value -like '*npm install*' })
        $messages.Count | Should -Be 1 -Because 'one manual-install message'
        $names = @($messages[0].CommandElements[1].NestedExpressions | ForEach-Object { Get-LayoutPlainName $_ })
        $names | Should -Contain 'repoRoot' -Because 'the message tells the user where to run npm install'
        $names | Should -Not -Contain 'scriptDir'
        $names | Should -Not -Contain 'PSScriptRoot'
        (Get-LayoutVariableNode $ast 'scriptDir').Count | Should -Be 0 -Because 'the old $scriptDir (the script folder) is gone'
    }

    It '<Script>: shows its command line with the postprocess path in its help examples' -ForEach @(
        @{ Script = 'M365-Heatmap.ps1' }
        @{ Script = 'M365-AssessmentDoc.ps1' }
        @{ Script = 'M365-SummaryXLS.ps1' }
        @{ Script = 'M365-MakeXLS.ps1' }
    ) {
        $help = @($script:pp[$Script].Tokens | Where-Object { $_.Kind -eq [System.Management.Automation.Language.TokenKind]::Comment -and $_.Text.StartsWith('<#') -and $_.Text -match '\.SYNOPSIS' } | Select-Object -First 1)
        $help.Count | Should -Be 1 -Because "$Script opens with a comment-based help block"
        $examples = [System.Collections.Generic.List[string]]::new()
        $inExample = $false
        foreach ($line in ($help[0].Text -split '\r?\n')) {
            if ($line -match '^\s*\.(?<keyword>[A-Za-z]+)\b') { $inExample = ($Matches['keyword'] -ieq 'EXAMPLE'); continue }
            if ($inExample -and $line.Trim() -ne '' -and $line.Trim() -ne '#>') { $examples.Add($line.Trim()) }
        }
        $examples.Count | Should -BeGreaterThan 0 -Because "$Script carries an example command line"
        foreach ($example in $examples) {
            $example | Should -Match ('postprocess[\\/]' + [regex]::Escape($Script)) -Because "the example '$example' must start the script from where it now lives"
        }
    }

    It 'every runnable hint in the post-processors and the Word generators names the folder the script lives in' {
        # A hint is a string that says Run / pwsh -File / node and then a moved name (M365-MakeXLS.ps1 tells the reader to run the summary workbook script; the
        # generators say how to call them). A .ps1 file is read as its string tokens, a .js file as the lines that are not comments.
        $hints = [System.Collections.Generic.List[object]]::new()
        foreach ($file in (Get-ChildItem -LiteralPath (Join-Path $script:repoRoot 'postprocess') -Filter '*.ps1' -File | Sort-Object Name)) {
            $parsed = Get-LayoutAstFromFile $file.FullName
            $parsed.Errors | Should -BeNullOrEmpty -Because "postprocess/$($file.Name) must parse for its strings to be read"
            foreach ($token in $parsed.Tokens) {
                if ($token.Kind -notmatch '^(HereString|String)(Literal|Expandable)$') { continue }
                $hints.AddRange((Get-LayoutRunnableHint -File "postprocess/$($file.Name)" -Text ([string]$token.Value) -Line $token.Extent.StartLineNumber))
            }
        }
        foreach ($file in (Get-ChildItem -LiteralPath (Join-Path $script:repoRoot 'report') -Filter '*.js' -File | Sort-Object Name)) {
            $number = 0
            foreach ($line in [System.IO.File]::ReadAllLines($file.FullName)) {
                $number++
                if ($line -match '^\s*(//|/\*|\*)') { continue }
                $hints.AddRange((Get-LayoutRunnableHint -File "report/$($file.Name)" -Text $line -Line $number))
            }
        }
        foreach ($known in @(
                @{ File = 'postprocess/M365-MakeXLS.ps1'; Name = 'M365-SummaryXLS.ps1' }
                @{ File = 'report/generate-report.js'; Name = 'generate-report.js' }
                @{ File = 'report/remediation-doc.js'; Name = 'remediation-doc.js' }
            )) {
            @($hints | Where-Object { $_.File -eq $known.File -and $_.Name -eq $known.Name }).Count | Should -BeGreaterOrEqual 1 -Because "non-vacuity: $($known.File) tells the reader to run $($known.Name), and the finder must see it"
        }
        $bare = @($hints | Where-Object { -not $_.HasFolder } | ForEach-Object { "$($_.File):$($_.Line) says '$($_.Text)', without $($_.Folder)/ in front of the name" })
        $bare | Should -BeNullOrEmpty -Because 'since the move a bare name does not run from the repository root'
    }

    It 'no post-processor whose default output folder is the repository one says in its help that the default is ./output' {
        $checked = [System.Collections.Generic.List[string]]::new()
        $wrong = [System.Collections.Generic.List[string]]::new()
        foreach ($name in $script:postprocessNames) {
            $ast = Get-PostprocessAst $name
            $parameter = @($ast.ParamBlock.Parameters | Where-Object { (Get-LayoutPlainName $_.Name) -ieq 'OutputFolder' })
            if ($parameter.Count -ne 1 -or $null -eq $parameter[0].DefaultValue) { continue }
            # Only a default built from $PSScriptRoot is the repository's output folder. M365-Heatmap.ps1's ".\output" is the working directory BY DESIGN
            # (see the header), so its help says so, truthfully.
            $roots = Get-LayoutVariableNode $parameter[0].DefaultValue 'PSScriptRoot'
            if ($roots.Count -eq 0) { continue }
            $section = Get-LayoutHelpParameterText $script:pp[$name].Tokens 'OutputFolder'
            if ($null -eq $section) { continue }
            $checked.Add($name)
            if ($section -match '(?i)Defaults?\s+to\s+\.[\\/]output') { $wrong.Add("$name says '$section'") }
        }
        $checked.Count | Should -BeGreaterOrEqual 2 -Because 'non-vacuity: M365-MakeXLS.ps1 and M365-RemediationDoc.ps1 each have a repository-rooted default and a help section for it'
        $wrong | Should -BeNullOrEmpty -Because 'the default is the repository output folder from any working directory, so the help must not call it ./output'
    }
}

Describe 'Repo layout (R3) -- the default output folder is the repository output folder, whatever the working directory' {
    # The REAL OutputFolder parameter text of the script is put into a probe that only prints the bound value, next to nothing else, under
    # <fixture>\postprocess, and run in a fresh pwsh whose working directory is somewhere unrelated. The old default (Join-Path $PSScriptRoot 'output')
    # lands in <fixture>\postprocess\output; the new one in <fixture>\output; an explicit value is kept either way. No post-processor body runs.
    BeforeAll {
        $script:probeFixture = Join-Path $TestDrive 'probe-fixture'
        $script:unrelatedDirectory = Join-Path $TestDrive 'unrelated-cwd'
        [void](New-Item -ItemType Directory -Path $script:unrelatedDirectory -Force)
    }

    It '<Script>: with no argument the default is exactly the output folder beside postprocess' -ForEach @(
        @{ Script = 'M365-RemediationPlan.ps1' }
        @{ Script = 'M365-RemediationDoc.ps1' }
        @{ Script = 'M365-MakeXLS.ps1' }
    ) {
        $ast = Get-PostprocessAst $Script
        $parameters = @($ast.ParamBlock.Parameters | Where-Object { (Get-LayoutPlainName $_.Name) -ieq 'OutputFolder' })
        $parameters.Count | Should -Be 1 -Because "$Script declares one OutputFolder parameter"
        $probe = Join-Path $script:probeFixture "postprocess\probe-$Script"
        Write-LayoutFile -Path $probe -Content ("param($($parameters[0].Extent.Text))`r`n[Console]::Out.Write(`$OutputFolder)`r`n")
        $run = Invoke-LayoutChild -ScriptPath $probe -WorkingDirectory $script:unrelatedDirectory -TimeoutSeconds 60
        $run.ExitCode | Should -Be 0 -Because "the probe ran: $($run.Error)"
        $run.Output | Should -Not -BeNullOrEmpty -Because 'the probe printed the bound default'
        [System.IO.Path]::GetFullPath($run.Output) | Should -BeExactly ([System.IO.Path]::GetFullPath((Join-Path $script:probeFixture 'output'))) -Because 'the default output folder is the repository output folder, not postprocess\output and not a working-directory path'
    }

    It '<Script>: an explicit -OutputFolder is kept exactly' -ForEach @(
        @{ Script = 'M365-RemediationPlan.ps1' }
        @{ Script = 'M365-RemediationDoc.ps1' }
        @{ Script = 'M365-MakeXLS.ps1' }
    ) {
        $ast = Get-PostprocessAst $Script
        $parameters = @($ast.ParamBlock.Parameters | Where-Object { (Get-LayoutPlainName $_.Name) -ieq 'OutputFolder' })
        $parameters.Count | Should -Be 1
        $probe = Join-Path $script:probeFixture "postprocess\probe-explicit-$Script"
        Write-LayoutFile -Path $probe -Content ("param($($parameters[0].Extent.Text))`r`n[Console]::Out.Write(`$OutputFolder)`r`n")
        $explicit = Join-Path $TestDrive 'explicit-out'
        $run = Invoke-LayoutChild -ScriptPath $probe -ScriptArguments @('-OutputFolder', $explicit) -WorkingDirectory $script:unrelatedDirectory -TimeoutSeconds 60
        $run.ExitCode | Should -Be 0 -Because "the probe ran: $($run.Error)"
        [System.IO.Path]::GetFullPath($run.Output) | Should -BeExactly ([System.IO.Path]::GetFullPath($explicit))
    }
}

Describe 'Repo layout (R4) -- the data-path detector sees every form it claims to see' {
    It 'sees <Form>' -ForEach @(
        @{ Form = 'an interpolated string that ends in a separator and the file name (a root read)'; Source = '$rows = Import-Csv "$root\M365SkuPricing.csv"'; Expect = 'ROOT:M365SkuPricing.csv' }
        @{ Form = 'an interpolated string with data before the file name'; Source = '$rows = Import-Csv "$repoRoot\data\M365SkuPricing.csv"'; Expect = 'DATA:M365SkuPricing.csv' }
        @{ Form = 'an interpolated string with forward slashes'; Source = '$text = Get-Content "$repoRoot/data/M365SkuData.json"'; Expect = 'DATA:M365SkuData.json' }
        @{ Form = 'a double-quoted constant that climbs one level (a root read)'; Source = '$pack = Join-Path $PSScriptRoot "..\LOA_RulePack_M365.json"'; Expect = 'ROOT:LOA_RulePack_M365.json' }
        @{ Form = 'a single-quoted constant with data in front'; Source = '$pack = ''..\data\LOA_RulePack_M365.json'''; Expect = 'DATA:LOA_RulePack_M365.json' }
        @{ Form = 'a bare file name handed to a command'; Source = '$found = Test-Path M365SkuData.json'; Expect = 'ROOT:M365SkuData.json' }
        @{ Form = 'a string that is concatenated onto a root'; Source = '$pack = $root + ''\LOA_RulePack_M365.json'''; Expect = 'ROOT:LOA_RulePack_M365.json' }
        @{ Form = 'a format string that ends in a separator and the file name'; Source = '$pack = ''{0}\M365SkuData.json'' -f $root'; Expect = 'ROOT:M365SkuData.json' }
    ) {
        Format-LayoutSite (Get-LayoutFixtureSite $Source) | Should -BeExactly $Expect
    }

    It 'sees Join-Path as <Form>' -ForEach @(
        @{ Form = 'a positional child path that is the file name (a root read)'; Source = '$path = Join-Path $root ''M365SkuData.json'''; Expect = 'ROOT:M365SkuData.json' }
        @{ Form = 'a positional child path that names data before the file name'; Source = '$path = Join-Path $root ''data\M365SkuData.json'''; Expect = 'DATA:M365SkuData.json' }
        @{ Form = 'data and the file name as two positional arguments'; Source = '$path = Join-Path $root ''data'' ''M365SkuData.json'''; Expect = 'DATA:M365SkuData.json' }
        @{ Form = '-Path and -ChildPath (a root read)'; Source = '$path = Join-Path -Path $root -ChildPath ''M365SkuData.json'''; Expect = 'ROOT:M365SkuData.json' }
        @{ Form = '-ChildPath data and -AdditionalChildPath the file name'; Source = '$path = Join-Path -Path $root -ChildPath data -AdditionalChildPath M365SkuData.json'; Expect = 'DATA:M365SkuData.json' }
        @{ Form = 'the colon form of -ChildPath'; Source = '$path = Join-Path -Path $root -ChildPath:''M365SkuData.json'''; Expect = 'ROOT:M365SkuData.json' }
        @{ Form = 'the colon form of -ChildPath data and -AdditionalChildPath the file name'; Source = '$path = Join-Path -Path $root -ChildPath:''data'' -AdditionalChildPath:''M365SkuData.json'''; Expect = 'DATA:M365SkuData.json' }
        @{ Form = 'a call nested in a call, with data below the inner one'; Source = '$path = Join-Path (Join-Path $root ''data'') ''M365SkuData.json'''; Expect = 'DATA:M365SkuData.json' }
        @{ Form = 'a call nested in a call, with some other folder below the inner one'; Source = '$path = Join-Path (Join-Path $root ''sub'') ''M365SkuData.json'''; Expect = 'ROOT:M365SkuData.json' }
        # The argument right before the bare file name is an INTERPOLATED string: the tail reader rebuilds it with '?' for every part it cannot read.
        @{ Form = 'an interpolated path that ends in data, then the file name'; Source = '$path = Join-Path "$root\data" ''M365SkuData.json'''; Expect = 'DATA:M365SkuData.json' }
        @{ Form = 'an interpolated path that ends in some other folder, then the file name (a root read)'; Source = '$path = Join-Path "$root\sub" ''M365SkuData.json'''; Expect = 'ROOT:M365SkuData.json' }
        @{ Form = 'an interpolated path whose last folder cannot be read, then the file name (a root read, never a guess at data)'; Source = '$path = Join-Path "data$suffix" ''M365SkuData.json'''; Expect = 'ROOT:M365SkuData.json' }
        @{ Form = 'a static Path.Combine call (a root read)'; Source = '$path = [System.IO.Path]::Combine($root, ''M365SkuData.json'')'; Expect = 'ROOT:M365SkuData.json' }
        @{ Form = 'a static Path.Combine call with data in front'; Source = '$path = [System.IO.Path]::Combine($root, ''data'', ''M365SkuData.json'')'; Expect = 'DATA:M365SkuData.json' }
    ) {
        Format-LayoutSite (Get-LayoutFixtureSite $Source) | Should -BeExactly $Expect
    }

    It 'sees a variable-based join: <Form>' -ForEach @(
        @{ Form = 'a foreach variable over a literal list, joined bare (root reads)'; Source = 'foreach ($n in @(''M365SkuData.json'', ''M365SkuPricing.csv'')) { $path = Join-Path $Root $n }'; Expect = 'ROOT:M365SkuData.json ROOT:M365SkuPricing.csv' }
        @{ Form = 'a foreach variable inside "data\$n" (data reads)'; Source = 'foreach ($n in @(''M365SkuData.json'', ''M365SkuPricing.csv'')) { $path = Join-Path $Root "data\$n" }'; Expect = 'DATA:M365SkuData.json DATA:M365SkuPricing.csv' }
        @{ Form = 'a foreach variable in an interpolated root path'; Source = 'foreach ($n in @(''M365SkuData.json'')) { $path = "$Root\$n" }'; Expect = 'ROOT:M365SkuData.json' }
        @{ Form = 'a foreach variable with data first and the root second (the shape of the two D2 blocks)'; Source = 'foreach ($n in @(''M365SkuData.json'', ''M365SkuPricing.csv'')) { $p = Join-Path $Root "data\$n"; if (-not (Test-Path $p)) { $p = Join-Path $Root $n } }'; Expect = 'DATA:M365SkuData.json DATA:M365SkuPricing.csv ROOT:M365SkuData.json ROOT:M365SkuPricing.csv' }
        @{ Form = '$_ in a pipeline fed by a literal list'; Source = '@(''M365SkuData.json'') | ForEach-Object { Join-Path $Root $_ }'; Expect = 'ROOT:M365SkuData.json' }
        @{ Form = '$_ inside "data\$_" in a pipeline fed by a literal list'; Source = '@(''M365SkuData.json'') | ForEach-Object { Join-Path $Root "data\$_" }'; Expect = 'DATA:M365SkuData.json' }
        @{ Form = '.ForEach() over a literal list'; Source = '@(''M365SkuPricing.csv'').ForEach({ Join-Path $Root $_ })'; Expect = 'ROOT:M365SkuPricing.csv' }
        @{ Form = 'a variable assigned the file name'; Source = '$n = ''M365SkuPricing.csv''; $path = Join-Path $Root $n'; Expect = 'ROOT:M365SkuPricing.csv' }
        @{ Form = 'a foreach over a variable that holds the literal list'; Source = '$names = @(''M365SkuData.json''); foreach ($n in $names) { $path = Join-Path $Root $n }'; Expect = 'ROOT:M365SkuData.json' }
        @{ Form = 'a variable inside a join that already names data'; Source = 'foreach ($n in @(''M365SkuData.json'')) { $path = Join-Path $Root ''data'' $n }'; Expect = 'DATA:M365SkuData.json' }
    ) {
        Format-LayoutSite (Get-LayoutFixtureSite $Source) | Should -BeExactly $Expect
    }

    It 'sees a literal list that is later joined with a root: <Form>' -ForEach @(
        @{ Form = 'the old Test-SweepTree shape (the list in a variable, piped into Where-Object)'; Source = '$needed = @(''modules\Classes.psm1'', ''scenarios'', ''M365SkuData.json'', ''M365SkuPricing.csv'')' + "`n" + '$missing = @($needed | Where-Object { -not (Test-Path (Join-Path $Path $_)) })'; Expect = 'ROOT:M365SkuData.json ROOT:M365SkuPricing.csv' }
        @{ Form = 'a literal list piped straight into a join'; Source = '@(''modules\Classes.psm1'', ''M365SkuData.json'') | Where-Object { -not (Test-Path (Join-Path $Path $_)) }'; Expect = 'ROOT:M365SkuData.json' }
        @{ Form = 'a literal list in a foreach with an interpolated join'; Source = '$needed = @(''M365SkuPricing.csv''); foreach ($item in $needed) { Test-Path "$Path\$item" }'; Expect = 'ROOT:M365SkuPricing.csv' }
    ) {
        Format-LayoutSite (Get-LayoutFixtureSite $Source) | Should -BeExactly $Expect
    }

    It 'does not count <Form>' -ForEach @(
        @{ Form = 'a message that names the file (prose has spaces)'; Source = 'Write-Warning "M365SkuData.json not found at $path."' }
        @{ Form = 'help text appended to a string builder'; Source = '[void]$sb.AppendLine("  - SKU pricing is loaded from M365SkuPricing.csv (or -PricingCsvPath), then M365SkuData.json")' }
        @{ Form = 'a message that ends in the file name'; Source = '$text = "see the catalogue in M365SkuData.json"' }
        @{ Form = 'an interpolated message that ends in a path to the file (the spaces make it prose)'; Source = 'Write-Warning "could not read the catalogue at $root\M365SkuData.json"' }
        @{ Form = 'a single-quoted message that ends in a path to the file (the spaces make it prose)'; Source = 'Write-Host ''Place it in C:\tools\LOA_RulePack_M365.json''' }
        @{ Form = 'the file name in a list that is never joined'; Source = '$names = @(''M365SkuData.json'', ''M365SkuPricing.csv''); $count = $names.Count' }
        @{ Form = 'the file name as an index or a comparison operand'; Source = '$files[''M365SkuData.json''] = 1; if ($x -eq ''M365SkuPricing.csv'') { $y = 2 }' }
        @{ Form = 'a foreach over a list without a data file name (a prose mention keeps the detector running)'; Source = 'foreach ($n in @(''a.txt'', ''b.txt'')) { $path = Join-Path $Root $n }; Write-Host ''M365SkuData.json is read elsewhere''' }
        @{ Form = 'a join of some other file (a prose mention keeps the detector running)'; Source = '$path = Join-Path $root ''data\Other.json''; Write-Host ''M365SkuData.json is read elsewhere''' }
        @{ Form = 'a file name that only starts like a data file'; Source = '$path = Join-Path $root ''M365SkuData.json.bak''' }
    ) {
        (Get-LayoutFixtureSite $Source).Count | Should -Be 0 -Because "the detector reads paths, not mentions: $Form"
    }

    It 'finds the Test-SweepTree function by name and the catalogue foreach by the list it iterates' {
        $source = @'
function Other-Function { foreach ($n in @('a.txt', 'b.txt')) { $x = $n } }
function Test-SweepTree { foreach ($n in @('M365SkuData.json', 'M365SkuPricing.csv')) { $y = Join-Path $Path $n } }
foreach ($decoy in @('M365SkuData.json')) { $z = $decoy }
$names = @('M365SkuPricing.csv', 'M365SkuData.json')
foreach ($item in $names) { $w = Join-Path $Root $item }
'@
        $ast = Get-LayoutAstFromText $source
        (Find-LayoutSweepTreeFunction $ast).Count | Should -Be 1
        $loops = Find-LayoutCatalogueLoop $ast
        $loops.Count | Should -Be 2 -Because 'the loop in Test-SweepTree and the loop over $names both iterate both names; the one-name decoy does not'
        $sites = Get-LayoutDataSite $ast 'fixture.ps1'
        $inside = @($sites | Where-Object { Test-LayoutInside $_.Node (Find-LayoutSweepTreeFunction $ast)[0] })
        $inside.Count | Should -Be 2 -Because 'two ROOT sites (one per name) sit inside Test-SweepTree'
        $outside = @($sites | Where-Object { -not (Test-LayoutInside $_.Node (Find-LayoutSweepTreeFunction $ast)[0]) })
        $outside.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the sites outside the block are not claimed by it'
    }
}

Describe 'Repo layout (R4) -- production code reads the data files from data, and only the two D2 shim blocks fall back to the root' {
    BeforeAll {
        $script:scanFiles = [System.Collections.Generic.List[object]]::new()
        $scanPaths = Get-LayoutProductionFile -Root $script:repoRoot -SkipTopLevel $script:skipTopLevel
        foreach ($entry in $scanPaths) {
            $group = Get-LayoutScanGroup $entry
            $parsed = Get-LayoutAstFromFile $entry.Path
            $sites = @()
            if ($parsed.Errors.Count -eq 0) { $sites = Get-LayoutDataSite $parsed.Ast $entry.Relative }
            $script:scanFiles.Add([pscustomobject]@{ Group = $group; Relative = $entry.Relative; Ast = $parsed.Ast; Errors = $parsed.Errors; Sites = $sites })
        }
        $script:allSites = @($script:scanFiles | ForEach-Object { $_.Sites } | ForEach-Object { $_ })

        # The allow-list: exactly two entries, each found by AST node in its own file.
        $script:allowList = @(
            @{ Label = 'the Test-SweepTree function in tools/Invoke-SeatSweep.ps1'; File = 'tools/Invoke-SeatSweep.ps1'; Kind = 'function' }
            @{ Label = 'the catalogue foreach in tools/SeatSweep.Worker.ps1'; File = 'tools/SeatSweep.Worker.ps1'; Kind = 'loop' }
        )
        $script:allowBlocks = @(foreach ($entry in $script:allowList) {
                $scanned = @($script:scanFiles | Where-Object { $_.Relative -eq $entry.File })
                $found = @()
                if ($scanned.Count -eq 1) {
                    if ($entry.Kind -eq 'function') { $found = Find-LayoutSweepTreeFunction $scanned[0].Ast } else { $found = Find-LayoutCatalogueLoop $scanned[0].Ast }
                }
                [pscustomobject]@{ Label = $entry.Label; File = $entry.File; Nodes = @($found) }
            })
        $script:outsideSites = @($script:allSites | Where-Object {
                $site = $_
                $inside = $false
                foreach ($block in $script:allowBlocks) { foreach ($node in $block.Nodes) { if ($site.File -eq $block.File -and (Test-LayoutInside $site.Node $node)) { $inside = $true } } }
                -not $inside
            })
    }

    It 'scans every production PowerShell file it names, and every one of them parses' {
        $script:scanFiles.Count | Should -BeGreaterThan 35 -Because 'non-vacuity: a scan of a handful of files proves nothing'
        @($script:scanFiles | Where-Object { $_.Group -eq 'modules' }).Count | Should -BeGreaterOrEqual 15
        @($script:scanFiles | Where-Object { $_.Group -eq 'postprocess' }).Count | Should -Be 6
        @($script:scanFiles | Where-Object { $_.Group -eq 'tools' }).Count | Should -BeGreaterOrEqual 10
        @($script:scanFiles | Where-Object { $_.Group -eq 'orchestrator' }).Count | Should -Be 1
        @($script:scanFiles | Where-Object { $_.Group -eq 'scenarios' }).Count | Should -BeGreaterOrEqual 70 -Because 'the scenario files are production code; none of them reads a data file'
        @($script:scanFiles | Where-Object { $_.Group -eq 'App registration' }).Count | Should -Be 1
        @($script:scanFiles | Where-Object { $_.Relative -eq 'PSScriptAnalyzerSettings.psd1' }).Count | Should -Be 1 -Because 'the analyzer settings at the root are scanned too'
        $broken = @($script:scanFiles | Where-Object { $_.Errors.Count -gt 0 } | ForEach-Object { "$($_.Relative): $($_.Errors[0])" })
        $broken | Should -BeNullOrEmpty -Because 'a file that does not parse would hide its sites'
    }

    It 'enumerates the production PowerShell files by hand: three extensions at any depth, no skipped top-level folder, no junction' -Skip:(-not $IsWindows) {
        # The fixture holds a file under each skipped top-level folder, a text file, a folder that merely SHARES a skipped name (scenarios\tests) and a
        # junction to a folder outside the tree: the junction must be neither entered nor read. It is unlinked with a non-recursive delete, so nothing behind it is touched.
        $tree = Join-Path $TestDrive 'enumeration'
        $outside = Join-Path $TestDrive 'enumeration-outside'
        foreach ($relative in @('root.ps1', 'settings.psd1', 'notes.txt', 'modules\a.psm1', 'modules\deep\er\b.PS1', 'scenarios\tests\nested.ps1', 'App registration\setup.ps1',
                'tests\t.ps1', 'node_modules\n.ps1', 'output\o.ps1', '.git\g.ps1', '.claude\c.ps1', 'docs\d.ps1')) {
            Write-LayoutFile -Path (Join-Path $tree $relative) -Content "# $relative`r`n"
        }
        Write-LayoutFile -Path (Join-Path $outside 'outside.ps1') -Content "# outside`r`n"
        $link = Join-Path $tree 'linked'
        [void](New-Item -ItemType Junction -Path $link -Target $outside)
        try {
            [bool]((Get-Item -LiteralPath $link -Force).Attributes -band [System.IO.FileAttributes]::ReparsePoint) | Should -BeTrue -Because 'non-vacuity: the fixture link is a reparse point'
            $files = Get-LayoutProductionFile -Root $tree -SkipTopLevel $script:skipTopLevel
            $listed = @($files | ForEach-Object { '{0} = {1}' -f $_.Group, $_.Relative })
        }
        finally {
            [System.IO.Directory]::Delete($link, $false)
        }
        $expected = @('root = root.ps1', 'root = settings.psd1', 'modules = modules/a.psm1', 'modules = modules/deep/er/b.PS1', 'scenarios = scenarios/tests/nested.ps1', 'App registration = App registration/setup.ps1')
        @($expected | Where-Object { $_ -notin $listed }) | Should -BeNullOrEmpty -Because 'every extension is found, at any depth, under a folder that shares a skipped name, with its group and forward slashes'
        @($listed | Where-Object { $_ -notin $expected }) | Should -BeNullOrEmpty -Because 'a skipped top-level folder, a text file and everything behind the junction add nothing'
    }

    It 'narrows the walk to what Git can see when the root is the top level of a work tree: tracked and untracked files stay, ignored files, skipped folders and anything behind a junction go' -Skip:(-not $IsWindows) {
        # A REAL repository: git init, the tracked files staged (no commit is needed, --cached lists the index). Tracked: a root script, a module, a module whose
        # extension is upper case, a module with a non-ASCII name, a script in a folder and under a name that hold a space, a script the disk then spells in another
        # case than the index, a script in a skipped folder, and a script under a folder that is then replaced by a junction. Untracked and not ignored: a scenario, a
        # module with an upper-case extension and a script in another skipped folder. Ignored: by folder name and by file name, each at the top and one level down.
        # The root is handed over with a lower-case drive letter, the way an editor's terminal spells it; git prints it with an upper-case one.
        $tree = Join-Path $TestDrive 'git-visible'
        $outside = Join-Path $TestDrive 'git-visible-outside'
        $unicodeModule = 'modules/caf' + [char]0x00E9 + '.psm1'
        $tracked = @('tracked.ps1', 'modules/tracked.psm1', 'modules/Upper.PSM1', $unicodeModule, 'App registration/tracked setup.ps1', 'case-renamed.ps1', 'tests/skipped-tracked.ps1', 'linked/inner.ps1')
        $untracked = @('scenarios/untracked.ps1', 'modules/Untracked.PS1', 'docs/skipped-untracked.ps1')
        $ignored = @('ignored-folder/in-the-folder.ps1', 'tools/ignored-folder/deeper.ps1', 'ignored-by-name.ps1', 'modules/ignored-by-name.ps1')
        New-LayoutGitRepository -Path $tree
        Write-LayoutFile -Path (Join-Path $tree '.gitignore') -Content "ignored-folder/`nignored-by-name.ps1`n"
        foreach ($relative in (@($tracked) + @($untracked) + @($ignored))) { Write-LayoutFile -Path (Join-Path $tree $relative) -Content "# $relative`n" }
        Write-LayoutFile -Path (Join-Path $outside 'inner.ps1') -Content "# the file the junction leads to`n"
        Write-LayoutFile -Path (Join-Path $outside 'outside.ps1') -Content "# a second file the junction leads to`n"
        [void](Invoke-LayoutGitChecked -Directory $tree -GitArguments (@('add', '--') + $tracked))
        # The disk now spells one tracked file differently from the index (through a temporary name: a rename that changes only the case must reach the file
        # system as a rename). The tracked folder 'linked' is then replaced by a junction to a folder outside the tree: the index still lists linked/inner.ps1, and
        # the file is reachable through the link. The junction is created before the try and unlinked, not recursed into, in the finally.
        Rename-Item -LiteralPath (Join-Path $tree 'case-renamed.ps1') -NewName 'case-renamed.tmp'
        Rename-Item -LiteralPath (Join-Path $tree 'case-renamed.tmp') -NewName 'Case-Renamed.ps1'
        Remove-Item -LiteralPath (Join-Path $tree 'linked') -Recurse -Force
        $link = Join-Path $tree 'linked'
        [void](New-Item -ItemType Junction -Path $link -Target $outside)
        try {
            (Get-Item -LiteralPath $link -Force).Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint) | Should -BeTrue -Because 'non-vacuity: linked is a junction'
            $topLevel = (Invoke-LayoutGitChecked -Directory $tree -GitArguments @('rev-parse', '--show-toplevel')).Output.Trim()
            ([System.IO.Path]::GetFullPath($topLevel) -ieq $tree) | Should -BeTrue -Because 'non-vacuity: the fixture is the top level of a work tree of its own, named by git the way this test spells it'
            $gitList = @((Invoke-LayoutGitChecked -Directory $tree -GitArguments @('ls-files', '-z', '--cached', '--others', '--exclude-standard')).Output.Split([char]0, [System.StringSplitOptions]::RemoveEmptyEntries))
            foreach ($seen in @('tests/skipped-tracked.ps1', 'docs/skipped-untracked.ps1', 'linked/inner.ps1')) {
                $gitList | Should -Contain $seen -Because "non-vacuity: Git itself lists $seen, so the scan is what leaves it out"
            }
            $walkAlone = @(Get-LayoutWalkFile -Root $tree -SkipTopLevel $script:skipTopLevel | ForEach-Object { $_.Relative })
            foreach ($hidden in $ignored) {
                (Test-Path -LiteralPath (Join-Path $tree $hidden) -PathType Leaf) | Should -BeTrue -Because "non-vacuity: $hidden is on the disk"
                $gitList | Should -Not -Contain $hidden -Because "non-vacuity: Git does not list the ignored $hidden"
                $walkAlone | Should -Contain $hidden -Because "non-vacuity: the walk alone would read the ignored $hidden"
            }
            $spelled = $tree.Substring(0, 1).ToLowerInvariant() + $tree.Substring(1)
            $files = Get-LayoutProductionFile -Root $spelled -SkipTopLevel $script:skipTopLevel
            $listed = @($files | ForEach-Object { '{0} = {1}' -f $_.Group, $_.Relative })
        }
        finally {
            [System.IO.Directory]::Delete($link, $false)
        }
        $expected = @('root = tracked.ps1', 'root = Case-Renamed.ps1', 'modules = modules/tracked.psm1', 'modules = modules/Upper.PSM1', "modules = $unicodeModule", 'modules = modules/Untracked.PS1',
            'App registration = App registration/tracked setup.ps1', 'scenarios = scenarios/untracked.ps1')
        @($expected | Where-Object { $_ -cnotin $listed }) | Should -BeNullOrEmpty -Because 'every tracked file and every untracked one that is not ignored is scanned, under the spelling the disk has, with its group and forward slashes'
        @($listed | Where-Object { $_ -cnotin $expected }) | Should -BeNullOrEmpty -Because 'an ignored file, a skipped top-level folder and everything behind the junction add nothing'
        $listed.Count | Should -Be $expected.Count
    }

    It 'leaves a folder that is nested inside another repository to the walk: that repository is not this root, and its ignore rules do not apply' {
        $outer = Join-Path $TestDrive 'git-nested-outer'
        $inner = Join-Path $outer 'inner'
        New-LayoutGitRepository -Path $outer
        Write-LayoutFile -Path (Join-Path $outer '.gitignore') -Content "hidden-by-parent.ps1`n"
        foreach ($relative in @('kept.ps1', 'hidden-by-parent.ps1', 'modules/deep.psm1')) { Write-LayoutFile -Path (Join-Path $inner $relative) -Content "# $relative`n" }
        # Non-vacuity: git names the OUTER folder as the top level of the inner one, and asked from inside the inner one it hides the file the outer .gitignore names.
        $topLevel = (Invoke-LayoutGitChecked -Directory $inner -GitArguments @('rev-parse', '--show-toplevel')).Output.Trim()
        ([System.IO.Path]::GetFullPath($topLevel) -ieq $outer) | Should -BeTrue -Because 'the repository that holds the folder is the outer one, not the folder'
        $fromInside = @((Invoke-LayoutGitChecked -Directory $inner -GitArguments @('ls-files', '-z', '--cached', '--others', '--exclude-standard')).Output.Split([char]0, [System.StringSplitOptions]::RemoveEmptyEntries))
        $fromInside | Should -Contain 'kept.ps1' -Because 'git lists the untracked file that nothing ignores'
        $fromInside | Should -Not -Contain 'hidden-by-parent.ps1' -Because 'non-vacuity: the outer .gitignore hides it from git, so a filter by the outer repository would drop it'
        $files = Get-LayoutProductionFile -Root $inner -SkipTopLevel $script:skipTopLevel
        $listed = @($files | ForEach-Object { '{0} = {1}' -f $_.Group, $_.Relative })
        $expected = @('root = kept.ps1', 'root = hidden-by-parent.ps1', 'modules = modules/deep.psm1')
        @($expected | Where-Object { $_ -cnotin $listed }) | Should -BeNullOrEmpty -Because 'the walk alone decides for a folder that is not the top level of a work tree'
        @($listed | Where-Object { $_ -cnotin $expected }) | Should -BeNullOrEmpty
        $listed.Count | Should -Be $expected.Count
    }

    It 'throws, and does not fall back to the walk, when Git cannot list the files of a work tree' {
        $tree = Join-Path $TestDrive 'git-broken-index'
        New-LayoutGitRepository -Path $tree
        Write-LayoutFile -Path (Join-Path $tree 'a.ps1') -Content "# a`n"
        [void](Invoke-LayoutGitChecked -Directory $tree -GitArguments @('add', '--', 'a.ps1'))
        # A corrupt index: git still names the top level, and every listing fails.
        [System.IO.File]::WriteAllBytes((Join-Path $tree '.git/index'), [byte[]](1..64))
        (Invoke-LayoutGit -Directory $tree -GitArguments @('rev-parse', '--show-toplevel')).ExitCode | Should -Be 0 -Because 'non-vacuity: git still takes the folder for the top level of a work tree'
        (Invoke-LayoutGit -Directory $tree -GitArguments @('ls-files', '-z', '--cached')).ExitCode | Should -Not -Be 0 -Because 'non-vacuity: the corrupt index makes the listing fail'
        { Get-LayoutProductionFile -Root $tree -SkipTopLevel $script:skipTopLevel } | Should -Throw -ExpectedMessage '*git ls-files failed*'
    }

    It 'is not steered by the GIT_DIR of its caller, which a git hook sets: the fixtures and the listing are about the folder they are given' {
        $tree = Join-Path $TestDrive 'git-hook-tree'
        $other = Join-Path $TestDrive 'git-hook-other'
        New-LayoutGitRepository -Path $other
        Write-LayoutFile -Path (Join-Path $other 'only-in-the-other.ps1') -Content "# only in the other`n"
        [void](Invoke-LayoutGitChecked -Directory $other -GitArguments @('add', '--', 'only-in-the-other.ps1'))
        $before = $null
        if (Test-Path -LiteralPath 'Env:GIT_DIR') { $before = (Get-Item -LiteralPath 'Env:GIT_DIR').Value }
        try {
            # The hostile variable is set BEFORE the tree is built, so that git init, config and add are covered too. The tree holds a tracked file and a tracked file
            # that a .gitignore rule also names (git add -f): only the tree's OWN index lists the second, so a listing steered at the other repository drops it.
            $env:GIT_DIR = Join-Path $other '.git'
            New-LayoutGitRepository -Path $tree
            Write-LayoutFile -Path (Join-Path $tree '.gitignore') -Content "ignored-but-tracked.ps1`n"
            foreach ($name in @('in-the-tree.ps1', 'ignored-but-tracked.ps1')) { Write-LayoutFile -Path (Join-Path $tree $name) -Content "# $name`n" }
            [void](Invoke-LayoutGitChecked -Directory $tree -GitArguments @('add', '-f', '--', 'in-the-tree.ps1', 'ignored-but-tracked.ps1'))
            $plain = @(& (Get-LayoutGitPath) -C $tree ls-files --cached)
            $plain | Should -Contain 'only-in-the-other.ps1' -Because 'non-vacuity: with GIT_DIR set, a plain git call about the tree answers about the other repository'
            $files = Get-LayoutProductionFile -Root $tree -SkipTopLevel $script:skipTopLevel
        }
        finally {
            if ($null -ne $before) { $env:GIT_DIR = $before }
            elseif (Test-Path -LiteralPath 'Env:GIT_DIR') { Remove-Item -LiteralPath 'Env:GIT_DIR' }
        }
        (Test-Path -LiteralPath (Join-Path $tree '.git') -PathType Container) | Should -BeTrue -Because 'the tree became a repository of its own, not a re-initialisation of the other one'
        ((Invoke-LayoutGitChecked -Directory $other -GitArguments @('ls-files', '--cached')).Output.Trim()) | Should -BeExactly 'only-in-the-other.ps1' -Because 'nothing the fixture did was written to the repository the environment names'
        (@($files | ForEach-Object { $_.Relative } | Sort-Object) -join ';') | Should -BeExactly ((@('in-the-tree.ps1', 'ignored-but-tracked.ps1') | Sort-Object) -join ';') -Because 'the scan lists the tree it was given, tracked files included, whatever repository the environment names'
    }

    It 'decodes what git prints as UTF-8, explicitly: a console code page drops every non-ASCII file name without a word (pinned on the helper, because a UTF-8 console hides the difference)' {
        $parsed = Get-LayoutAstFromFile $script:thisFile
        $parsed.Errors | Should -BeNullOrEmpty
        $functions = Get-LayoutNode $parsed.Ast ([System.Management.Automation.Language.FunctionDefinitionAst])
        $helpers = @($functions | Where-Object { $_.Name -match '(^|:)Invoke-LayoutGit$' })
        $helpers.Count | Should -Be 1 -Because 'every git call of this file goes through one helper'
        $assignments = Get-LayoutNode $helpers[0] ([System.Management.Automation.Language.AssignmentStatementAst])
        $decoding = @($assignments | Where-Object { $_.Left.Extent.Text -match '\.StandardOutputEncoding$' })
        $decoding.Count | Should -Be 1 -Because 'the helper sets the encoding of git''s output once'
        $decoding[0].Right.Extent.Text | Should -Match '^\[(System\.)?Text\.Encoding\]::UTF8$' -Because 'git writes UTF-8 whatever the console code page is'
    }

    It 'kills a git call that outlives its timeout, and says so' {
        $tree = Join-Path $TestDrive 'git-timeout'
        New-LayoutGitRepository -Path $tree
        # A git alias that starts a shell and sleeps is a call that does not finish: sleeps 30 seconds, is given 2.
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        { Invoke-LayoutGit -Directory $tree -GitArguments @('-c', 'alias.nap=!sleep 30', 'nap') -TimeoutSeconds 2 } | Should -Throw -ExpectedMessage '*did not finish within 2 seconds*'
        $clock.Stop()
        $clock.Elapsed.TotalSeconds | Should -BeLessThan 20 -Because 'the call was killed at its timeout, not left to run to its end'
    }

    It 'scans the repository itself through Git where it is a work tree: every scanned file is one Git lists, and none that Git lists outside the skipped folders is missed' {
        $scanned = @($script:scanFiles | ForEach-Object { $_.Relative })
        $topLevel = $null
        if ($null -ne (Get-LayoutGitPath)) {
            $run = Invoke-LayoutGit -Directory $script:repoRoot -GitArguments @('rev-parse', '--show-toplevel')
            if ($run.ExitCode -eq 0) { $topLevel = [System.IO.Path]::GetFullPath($run.Output.Trim()).TrimEnd('\', '/') }
        }
        if ($null -eq $topLevel -or $topLevel -ine $script:repoRoot.TrimEnd('\', '/')) {
            # Not the top level of a work tree (a plain copy such as the mutation runner's scratch copies, or a source archive): Git does not decide, the walk is the scan.
            $walk = @(Get-LayoutWalkFile -Root $script:repoRoot -SkipTopLevel $script:skipTopLevel | ForEach-Object { $_.Relative })
            $walk.Count | Should -BeGreaterThan 35 -Because 'non-vacuity: two empty lists would be equal'
            ($scanned -join "`n") | Should -BeExactly ($walk -join "`n") -Because 'where Git does not decide the root, the walk alone is the scan'
        }
        else {
            # Git's own list, asked a different way than the scan asks (no pathspec, the extensions tested here), cut down to what the walk can read: a PowerShell file
            # outside the skipped top-level folders that is on the disk as a file with no link on the way to it.
            $listing = Invoke-LayoutGitChecked -Directory $script:repoRoot -GitArguments @('ls-files', '-z', '--cached', '--others', '--exclude-standard')
            $listedByGit = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            $expected = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($path in $listing.Output.Split([char]0, [System.StringSplitOptions]::RemoveEmptyEntries)) {
                [void]$listedByGit.Add($path)
                if ($path -notmatch '\.(ps1|psm1|psd1)$') { continue }
                $segments = @($path -split '/')
                if ($script:skipTopLevel -contains $segments[0]) { continue }
                $reachable = $true
                $onDisk = $script:repoRoot
                foreach ($segment in $segments) {
                    $onDisk = Join-Path $onDisk $segment
                    if (-not (Test-Path -LiteralPath $onDisk) -or ([System.IO.File]::GetAttributes($onDisk) -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { $reachable = $false; break }
                }
                if ($reachable -and (Test-Path -LiteralPath $onDisk -PathType Leaf)) { [void]$expected.Add($path) }
            }
            $expected.Count | Should -BeGreaterThan 35 -Because 'non-vacuity: Git lists the production tree'
            @($scanned | Where-Object { -not $listedByGit.Contains($_) }) | Should -BeNullOrEmpty -Because 'every scanned file is one Git lists: a gitignored local file is not part of the repository'
            @($expected | Where-Object { $scanned -notcontains $_ }) | Should -BeNullOrEmpty -Because 'every file Git lists outside the skipped folders is scanned'
            $scanned.Count | Should -Be $expected.Count -Because 'the scan is exactly what Git lists outside the skipped folders'
        }
    }

    It 'finds <Label> exactly once, by AST node' -ForEach @(
        @{ Label = 'the Test-SweepTree function'; Index = 0 }
        @{ Label = 'the catalogue foreach in the worker'; Index = 1 }
    ) {
        $block = $script:allowBlocks[$Index]
        $block.Nodes.Count | Should -Be 1 -Because "$($block.Label) is found by its AST node, once"
    }

    It 'has exactly two allow-listed blocks, and exactly those two hold a ROOT read' {
        $script:allowList.Count | Should -Be 2 -Because 'the D2 shim has two blocks; a third entry here needs the owner'
        $holders = @($script:allowBlocks | Where-Object {
                $block = $_
                @($script:allSites | Where-Object { $_.Kind -eq 'ROOT' -and $_.File -eq $block.File -and $block.Nodes.Count -eq 1 -and (Test-LayoutInside $_.Node $block.Nodes[0]) }).Count -gt 0
            })
        $holders.Count | Should -Be 2 -Because 'non-vacuity: both blocks still read the root (the fallback for a tree from before the move); once one stops, its allow-list entry must go'
    }

    It 'finds no ROOT read of a data file outside the two allow-listed blocks' {
        $roots = @($script:outsideSites | Where-Object { $_.Kind -eq 'ROOT' } | ForEach-Object { "$($_.File):$($_.Line) reads $($_.Name) as '$($_.Candidate)'" })
        $roots | Should -BeNullOrEmpty -Because 'the default discovery of the data files reads data/ only'
    }

    It 'lets the allow-listed blocks read only the two catalogue names at the root' {
        $rootInside = @($script:allSites | Where-Object { $_.Kind -eq 'ROOT' -and ($script:outsideSites -notcontains $_) })
        $rootInside.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the allow-listed blocks do read the root'
        $other = @($rootInside | Where-Object { $_.Name -notin $script:catalogueNames } | ForEach-Object { "$($_.File):$($_.Line) reads $($_.Name)" })
        $other | Should -BeNullOrEmpty -Because 'the shim covers the catalogue and the price list, not the rule pack'
    }

    It 'tries data first in <Label>: a DATA site and then a ROOT site for each of the two catalogue names' -ForEach @(
        @{ Label = 'Test-SweepTree'; Index = 0 }
        @{ Label = 'the catalogue foreach in the worker'; Index = 1 }
    ) {
        $block = $script:allowBlocks[$Index]
        $block.Nodes.Count | Should -Be 1 -Because "$($block.Label) exists"
        $mine = @($script:allSites | Where-Object { $_.File -eq $block.File -and (Test-LayoutInside $_.Node $block.Nodes[0]) })
        foreach ($name in $script:catalogueNames) {
            $data = @($mine | Where-Object { $_.Name -eq $name -and $_.Kind -eq 'DATA' } | ForEach-Object { $_.Offset })
            $root = @($mine | Where-Object { $_.Name -eq $name -and $_.Kind -eq 'ROOT' } | ForEach-Object { $_.Offset })
            $data.Count | Should -BeGreaterThan 0 -Because "$($block.Label) looks in data/ for $name"
            $root.Count | Should -BeGreaterThan 0 -Because "$($block.Label) falls back to the root for $name"
            ($data | Measure-Object -Minimum).Minimum | Should -BeLessThan ($root | Measure-Object -Minimum).Minimum -Because "$($block.Label) tries data/ before the root for $name"
        }
    }

    It 'finds <File> reading <Name> from data/ at least <Min> time(s), outside the allow-list' -ForEach @(
        @{ File = 'modules/Helpers.psm1'; Name = 'M365SkuPricing.csv'; Min = 1 }
        @{ File = 'modules/Helpers.psm1'; Name = 'M365SkuData.json'; Min = 1 }
        @{ File = 'modules/SummaryEngine.psm1'; Name = 'LOA_RulePack_M365.json'; Min = 2 }
        @{ File = 'postprocess/M365-Heatmap.ps1'; Name = 'M365SkuPricing.csv'; Min = 4 }
        @{ File = 'postprocess/M365-Heatmap.ps1'; Name = 'M365SkuData.json'; Min = 1 }
        @{ File = 'tools/Update-SkuFriendlyNames.ps1'; Name = 'M365SkuData.json'; Min = 1 }
        @{ File = 'tools/Update-SkuFriendlyNames.ps1'; Name = 'M365SkuPricing.csv'; Min = 1 }
    ) {
        $hits = @($script:outsideSites | Where-Object { $_.Kind -eq 'DATA' -and $_.File -eq $File -and $_.Name -eq $Name })
        $hits.Count | Should -BeGreaterOrEqual $Min -Because "$File reads $Name from the data folder (Initialize-SkuData x2, the rule pack x2, Heatmap x5, Update-SkuFriendlyNames x2)"
    }

    It 'finds at least six DATA sites outside the allow-list' {
        @($script:outsideSites | Where-Object { $_.Kind -eq 'DATA' }).Count | Should -BeGreaterOrEqual 6 -Because 'non-vacuity: the detector resolves the default readers of the data folder'
    }

    It 'says in its header comment that the two allow-list entries are deleted together with the D2 shim' {
        $tokens = $null
        $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($script:thisFile, [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0
        $header = [System.Collections.Generic.List[string]]::new()
        foreach ($token in $tokens) {
            if ($token.Kind -eq [System.Management.Automation.Language.TokenKind]::NewLine) { continue }
            if ($token.Kind -ne [System.Management.Automation.Language.TokenKind]::Comment) { break }
            $header.Add($token.Text)
        }
        $header.Count | Should -BeGreaterThan 10 -Because 'the header is the comment block above the first statement'
        ($header -join "`n") | Should -Match 'DELETED together with the D2 shim in the first release after this PR merges'
    }
}

Describe 'Repo layout (R4) -- the default catalogue discovery reads data only, and an explicit path still wins' {
    # Initialize-SkuData sets Helpers' module-scope catalogue, so it only ever runs in a CHILD pwsh. The fixtures are copies of the repository's own
    # files with ONE entry changed to a distinctive value (the price of SPE_E3, its friendly name), so a read of the repository's real file could not pass.
    BeforeAll {
        $csvText = [System.IO.File]::ReadAllText((Join-Path $script:repoRoot 'data\M365SkuPricing.csv'))
        $jsonText = [System.IO.File]::ReadAllText((Join-Path $script:repoRoot 'data\M365SkuData.json'))
        $priceRow = '(?m)^(SPE_E3,)[0-9.]+(\r?)$'
        $nameEntry = '"SPE_E3": "Microsoft 365 E3",'
        ([regex]::Matches($csvText, $priceRow)).Count | Should -Be 1 -Because 'the fixture changes the one SPE_E3 price row'
        ([regex]::Matches($jsonText, [regex]::Escape($nameEntry))).Count | Should -Be 1 -Because 'the fixture changes the one SPE_E3 friendly name'
        $script:defaultCsv = [regex]::Replace($csvText, $priceRow, '${1}1234.56${2}')
        $script:defaultJson = $jsonText.Replace($nameEntry, '"SPE_E3": "Fixture Catalogue E3",')
        $script:overrideCsv = [regex]::Replace($csvText, $priceRow, '${1}2222.22${2}')
        $script:overrideJson = $jsonText.Replace($nameEntry, '"SPE_E3": "Override Catalogue E3",')

        $dataTree = Join-Path $TestDrive 'tree-with-data'
        $rootOnlyTree = Join-Path $TestDrive 'tree-with-files-at-root'
        $emptyTree = Join-Path $TestDrive 'tree-empty'
        Write-LayoutFile -Path (Join-Path $dataTree 'data\M365SkuData.json') -Content $script:defaultJson
        Write-LayoutFile -Path (Join-Path $dataTree 'data\M365SkuPricing.csv') -Content $script:defaultCsv
        Write-LayoutFile -Path (Join-Path $rootOnlyTree 'M365SkuData.json') -Content $script:defaultJson
        Write-LayoutFile -Path (Join-Path $rootOnlyTree 'M365SkuPricing.csv') -Content $script:defaultCsv
        [void](New-Item -ItemType Directory -Path $emptyTree -Force)
        $overrideCatalogue = Join-Path $TestDrive 'elsewhere-one\cat.json'
        $overridePrices = Join-Path $TestDrive 'elsewhere-two\prices.csv'
        Write-LayoutFile -Path $overrideCatalogue -Content $script:overrideJson
        Write-LayoutFile -Path $overridePrices -Content $script:overrideCsv
        $script:expectedDefaultPrice = [string](@(Import-Csv -LiteralPath (Join-Path $dataTree 'data\M365SkuPricing.csv') | Where-Object { $_.SkuPartNumber -eq 'SPE_E3' })[0].MonthlyPriceEUR)
        $script:expectedOverridePrice = [string](@(Import-Csv -LiteralPath $overridePrices | Where-Object { $_.SkuPartNumber -eq 'SPE_E3' })[0].MonthlyPriceEUR)

        $childScript = Join-Path $TestDrive 'skudata-child.ps1'
        Write-LayoutFile -Path $childScript -Content @'
param([Parameter(Mandatory)][string]$RepoRoot, [Parameter(Mandatory)][string]$CasesFile, [Parameter(Mandatory)][string]$OutFile)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $RepoRoot 'modules\Helpers.psm1') -Force -DisableNameChecking
$cases = @(Get-Content -LiteralPath $CasesFile -Raw | ConvertFrom-Json)
$results = foreach ($case in $cases) {
    $arguments = @{ ScriptRoot = [string]$case.ScriptRoot }
    if ($case.SkuDataPath) { $arguments['SkuDataPath'] = [string]$case.SkuDataPath }
    if ($case.PricingCsvPath) { $arguments['PricingCsvPath'] = [string]$case.PricingCsvPath }
    $caught = $null
    $skuResult = Initialize-SkuData @arguments -WarningVariable caught -WarningAction SilentlyContinue 6>$null
    $price = ''
    if ($skuResult.MonthlyPrices.ContainsKey('SPE_E3')) { $price = ([decimal]$skuResult.MonthlyPrices['SPE_E3']).ToString([System.Globalization.CultureInfo]::InvariantCulture) }
    $friendly = ''
    if ($skuResult.FriendlyNames.ContainsKey('SPE_E3')) { $friendly = [string]$skuResult.FriendlyNames['SPE_E3'] }
    [pscustomobject]@{
        Name = [string]$case.Name
        Loaded = [bool]$skuResult.SkuDataLoaded
        PriceCount = @($skuResult.MonthlyPrices.Keys).Count
        Price = $price
        FriendlyName = $friendly
        Warnings = @($caught | ForEach-Object { [string]$_ })
    }
}
ConvertTo-Json -InputObject @($results) -Depth 4 | Set-Content -LiteralPath $OutFile -Encoding utf8
'@
        $casesFile = Join-Path $TestDrive 'skudata-cases.json'
        $outFile = Join-Path $TestDrive 'skudata-results.json'
        $cases = @(
            [ordered]@{ Name = 'data'; ScriptRoot = $dataTree }
            [ordered]@{ Name = 'rootonly'; ScriptRoot = $rootOnlyTree }
            [ordered]@{ Name = 'override'; ScriptRoot = $emptyTree; SkuDataPath = $overrideCatalogue; PricingCsvPath = $overridePrices }
        )
        ConvertTo-Json -InputObject $cases -Depth 4 | Set-Content -LiteralPath $casesFile -Encoding utf8
        $run = Invoke-LayoutChild -ScriptPath $childScript -ScriptArguments @('-RepoRoot', $script:repoRoot, '-CasesFile', $casesFile, '-OutFile', $outFile) -WorkingDirectory $TestDrive -TimeoutSeconds 120
        if ($run.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $outFile)) { throw "the Initialize-SkuData child failed (exit $($run.ExitCode)): $($run.Error) $($run.Output)" }
        $script:skuResults = @{}
        foreach ($result in @(Get-Content -LiteralPath $outFile -Raw | ConvertFrom-Json)) { $script:skuResults[[string]$result.Name] = $result }
    }

    It 'loads the catalogue and the price list from the data folder of the tree it is given when the default is used' {
        $result = $script:skuResults['data']
        $result.Loaded | Should -BeTrue -Because 'the catalogue was found under data\'
        $script:expectedDefaultPrice | Should -BeExactly '1234.56' -Because 'non-vacuity: the fixture price is distinctive, so only the fixture CSV can produce it'
        $result.Price | Should -BeExactly $script:expectedDefaultPrice -Because 'the price comes from the data\M365SkuPricing.csv of the tree handed in'
        $result.FriendlyName | Should -BeExactly 'Fixture Catalogue E3' -Because 'the name comes from the data\M365SkuData.json of the tree handed in'
        @($result.Warnings | Where-Object { $_ -like '*not found*' }) | Should -BeNullOrEmpty
    }

    It 'does NOT fall back to the files at the root of the tree: the data folder is the only default' {
        $result = $script:skuResults['rootonly']
        $result.Loaded | Should -BeFalse -Because 'the catalogue at the root is no longer read by default'
        $result.PriceCount | Should -Be 0 -Because 'the price list at the root is no longer read by default'
        $result.Price | Should -BeExactly '' -Because 'no price was loaded'
        @($result.Warnings | Where-Object { $_ -like '*SKU pricing CSV not found*data\M365SkuPricing.csv*' }).Count | Should -Be 1 -Because 'the missing price list is reported, with the data path it looked in'
    }

    It 'loads renamed copies from two unrelated folders when -SkuDataPath and -PricingCsvPath say so, whatever -ScriptRoot is' {
        $result = $script:skuResults['override']
        $result.Loaded | Should -BeTrue -Because 'the explicit catalogue path is read wherever it is'
        $script:expectedOverridePrice | Should -BeExactly '2222.22'
        $result.Price | Should -BeExactly $script:expectedOverridePrice -Because 'the explicit price list is read wherever it is'
        $result.FriendlyName | Should -BeExactly 'Override Catalogue E3'
        @($result.Warnings | Where-Object { $_ -like '*not found*' }) | Should -BeNullOrEmpty
    }
}

Describe 'Repo layout (R4) -- the rule pack is read from data, beside the output folder first and then from the repository' {
    # Export-OptimizationSummaryText reads <OutputFolder>\..\data\LOA_RulePack_M365.json first and modules\..\data\LOA_RulePack_M365.json second. Run
    # in a child pwsh over three output folders: one with a distinctive rule pack in a data folder beside it, one with none (the repository's own
    # pack must be found), and one with a distinctive pack at the old location, the parent folder itself (it must NOT be read).
    BeforeAll {
        $realPack = Get-Content -LiteralPath (Join-Path $script:repoRoot 'data\LOA_RulePack_M365.json') -Raw | ConvertFrom-Json
        $manualRules = @($realPack.rules | Where-Object { $_.manualCheck -and @($_.manualCheck).Count -gt 0 })
        $manualRules.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the repository pack has manual checks the fallback can show'
        $script:realTitle = [string]$manualRules[0].title
        $script:fixtureTitle = 'Layout fixture rule one'
        $fixturePack = '{ "docs": [], "rules": [ { "id": "ZZ-LAYOUT-1", "title": "' + $script:fixtureTitle + '", "category": "Test", "confidence": { "base": "High" }, "manualCheck": [ "Layout fixture step" ], "references": [] } ] }'

        $beside = Join-Path $TestDrive 'pack-beside'
        $fallback = Join-Path $TestDrive 'pack-none'
        $legacy = Join-Path $TestDrive 'pack-legacy'
        Write-LayoutFile -Path (Join-Path $beside 'data\LOA_RulePack_M365.json') -Content $fixturePack
        [void](New-Item -ItemType Directory -Path (Join-Path $beside 'output') -Force)
        [void](New-Item -ItemType Directory -Path (Join-Path $fallback 'output') -Force)
        Write-LayoutFile -Path (Join-Path $legacy 'LOA_RulePack_M365.json') -Content $fixturePack
        [void](New-Item -ItemType Directory -Path (Join-Path $legacy 'output') -Force)

        $childScript = Join-Path $TestDrive 'rulepack-child.ps1'
        Write-LayoutFile -Path $childScript -Content @'
param([Parameter(Mandatory)][string]$RepoRoot, [Parameter(Mandatory)][string]$CasesFile, [Parameter(Mandatory)][string]$OutFile)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $RepoRoot 'modules\Helpers.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $RepoRoot 'modules\SummaryEngine.psm1') -Force -DisableNameChecking
$null = Initialize-SkuData -ScriptRoot $RepoRoot 6>$null 3>$null
$row = [pscustomobject]@{
    'User Principal Name' = 'a@c.example'; 'Assessment Category' = 'Dormant'; 'Annual License Cost (EUR)' = [decimal]400; 'Estimated Annual Savings (EUR)' = [decimal]400
    'Assigned Licenses' = 'Microsoft 365 E3'; 'Assessment' = 'x'; 'Security Coverage' = 'Basic'; 'Compliance Coverage' = 'Basic'; 'Mailbox Type' = 'UserMailbox'
    'User Type' = 'Member'; 'Admin Roles' = ''; 'Litigation Hold' = ''; 'Department' = ''; 'Missing Data Sources' = ''; 'All Tags' = ''
}
$rows = @($row)
$summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
$cases = @(Get-Content -LiteralPath $CasesFile -Raw | ConvertFrom-Json)
$results = foreach ($case in $cases) {
    $written = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -OutputFolder ([string]$case.OutputFolder) -Timestamp ([string]$case.Name) 6>$null
    $text = Get-Content -LiteralPath $written -Raw
    [pscustomobject]@{
        Name = [string]$case.Name
        HasFixtureTitle = $text.Contains([string]$case.FixtureTitle)
        HasRealTitle = $text.Contains([string]$case.RealTitle)
        NotAvailable = [bool]($text -match 'MANUAL AUDIT CHECKLIST: Not available')
    }
}
ConvertTo-Json -InputObject @($results) -Depth 3 | Set-Content -LiteralPath $OutFile -Encoding utf8
'@
        $casesFile = Join-Path $TestDrive 'rulepack-cases.json'
        $outFile = Join-Path $TestDrive 'rulepack-results.json'
        $cases = @(
            [ordered]@{ Name = 'beside'; OutputFolder = (Join-Path $beside 'output'); FixtureTitle = $script:fixtureTitle; RealTitle = $script:realTitle }
            [ordered]@{ Name = 'fallback'; OutputFolder = (Join-Path $fallback 'output'); FixtureTitle = $script:fixtureTitle; RealTitle = $script:realTitle }
            [ordered]@{ Name = 'legacy'; OutputFolder = (Join-Path $legacy 'output'); FixtureTitle = $script:fixtureTitle; RealTitle = $script:realTitle }
        )
        ConvertTo-Json -InputObject $cases -Depth 4 | Set-Content -LiteralPath $casesFile -Encoding utf8
        $run = Invoke-LayoutChild -ScriptPath $childScript -ScriptArguments @('-RepoRoot', $script:repoRoot, '-CasesFile', $casesFile, '-OutFile', $outFile) -WorkingDirectory $TestDrive -TimeoutSeconds 120
        if ($run.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $outFile)) { throw "the summary child failed (exit $($run.ExitCode)): $($run.Error) $($run.Output)" }
        $script:packResults = @{}
        foreach ($result in @(Get-Content -LiteralPath $outFile -Raw | ConvertFrom-Json)) { $script:packResults[[string]$result.Name] = $result }
    }

    It 'reads the rule pack from the data folder beside the output folder first' {
        $result = $script:packResults['beside']
        $result.HasFixtureTitle | Should -BeTrue -Because 'the pack in the data folder beside the output folder is the one shown'
        $result.HasRealTitle | Should -BeFalse -Because 'non-vacuity: the repository pack is not what was shown'
    }

    It 'falls back to the data folder of the repository when the output folder has no data folder beside it' {
        $result = $script:packResults['fallback']
        $result.HasRealTitle | Should -BeTrue -Because 'the repository pack is read from modules\..\data'
        $result.HasFixtureTitle | Should -BeFalse
        $result.NotAvailable | Should -BeFalse
    }

    It 'does not read a rule pack left in the parent folder itself, the old location' {
        $result = $script:packResults['legacy']
        $result.HasFixtureTitle | Should -BeFalse -Because 'only data\ is read; the old root location is not a default any more'
        $result.HasRealTitle | Should -BeTrue -Because 'non-vacuity: the run still found the repository pack through the fallback'
    }
}

Describe 'Orchestrator rename (PR B, R2) -- the old script name is a forwarding stub: the old command line binds, forwards and exits as the new one does' {
    # The REAL stub is copied, as bytes, beside a FAKE Invoke-M365LOA.ps1 under $TestDrive; the real orchestrator is never started. The fake's parameter block is cut from
    # the REAL orchestrator at test time (Get-LayoutParamBlockText), so the stub is held to the parameters the orchestrator declares today, and its body prints what it was
    # bound with: one Name=Value line per bound key, sorted, a switch as its IsPresent value, then $VerbosePreference. Every case runs twice, through the stub and directly
    # against the fake, from a working directory that is neither folder, and the two runs must bind the same text. A second fixture holds a fake that throws after binding.
    # Not tested, on purpose: what the real orchestrator does with the values (the other containers own that).
    BeforeAll {
        $script:fwdStubPath = Join-Path $script:repoRoot 'M365-LOA-v08.ps1'
        $script:fwdOrchestratorPath = Join-Path $script:repoRoot 'Invoke-M365LOA.ps1'
        $script:fwdPrintFolder = Join-Path $TestDrive 'forward-prints'
        $script:fwdThrowFolder = Join-Path $TestDrive 'forward-throws'
        $script:fwdUnrelatedFolder = Join-Path $TestDrive 'forward-unrelated-cwd'
        $script:fwdParamText = Get-LayoutParamBlockText -Path $script:fwdOrchestratorPath
        $printBody = @'
foreach ($key in ($PSBoundParameters.Keys | Sort-Object)) {
    $value = $PSBoundParameters[$key]
    if ($value -is [System.Management.Automation.SwitchParameter]) { $value = $value.IsPresent }
    Write-Output ('{0}={1}' -f $key, $value)
}
Write-Output ('VerbosePreference=' + $VerbosePreference)
'@
        $stubBytes = [System.IO.File]::ReadAllBytes($script:fwdStubPath)
        [void](New-Item -ItemType Directory -Path $script:fwdUnrelatedFolder -Force)
        foreach ($folder in @($script:fwdPrintFolder, $script:fwdThrowFolder)) {
            [void](New-Item -ItemType Directory -Path $folder -Force)
            [System.IO.File]::WriteAllBytes((Join-Path $folder 'M365-LOA-v08.ps1'), $stubBytes)
        }
        Write-LayoutFile -Path (Join-Path $script:fwdPrintFolder 'Invoke-M365LOA.ps1') -Content ($script:fwdParamText + "`n`n" + $printBody + "`n")
        Write-LayoutFile -Path (Join-Path $script:fwdThrowFolder 'Invoke-M365LOA.ps1') -Content ($script:fwdParamText + "`n`nthrow 'the fake target failed after binding'`n")
    }

    It 'builds its fixtures from the real files: byte-for-byte copies of the stub, fakes that parse, and the orchestrator''s own parameter block' {
        $realHash = (Get-FileHash -LiteralPath $script:fwdStubPath -Algorithm SHA256).Hash
        $realHash | Should -Not -BeNullOrEmpty
        $orchestrator = Get-LayoutAstFromFile $script:fwdOrchestratorPath
        $orchestrator.Errors | Should -BeNullOrEmpty -Because 'the orchestrator must parse for its parameter block to be compared'
        foreach ($folder in @($script:fwdPrintFolder, $script:fwdThrowFolder)) {
            (Get-FileHash -LiteralPath (Join-Path $folder 'M365-LOA-v08.ps1') -Algorithm SHA256).Hash | Should -BeExactly $realHash -Because 'the fixture holds the real stub, not a retyped one'
            $fake = Get-LayoutAstFromFile (Join-Path $folder 'Invoke-M365LOA.ps1')
            $fake.Errors | Should -BeNullOrEmpty -Because "the fake target in $folder must parse for the runs below to mean anything"
            ($fake.Ast.ParamBlock.Extent.Text -replace "`r`n", "`n") | Should -BeExactly ($orchestrator.Ast.ParamBlock.Extent.Text -replace "`r`n", "`n") -Because 'the block cut by the two marker lines is the block the parser sees'
        }
    }

    It '<Case>: the stub prints the banner first, the target is bound exactly as in a direct run, and both exit 0' -ForEach @(
        @{ Case = 'no arguments'; Arguments = @(); Expected = @('VerbosePreference=SilentlyContinue') }
        @{ Case = '-SkipEXO'; Arguments = @('-SkipEXO'); Expected = @('SkipEXO=True', 'VerbosePreference=SilentlyContinue') }
        @{ Case = '-SkipEXO:$false'; Arguments = @('-SkipEXO:$false'); Expected = @('SkipEXO=False', 'VerbosePreference=SilentlyContinue') }
        @{ Case = '-ReportPeriod:D30'; Arguments = @('-ReportPeriod:D30'); Expected = @('ReportPeriod=D30', 'VerbosePreference=SilentlyContinue') }
        @{ Case = '-InactiveSignInDays 45'; Arguments = @('-InactiveSignInDays', '45'); Expected = @('InactiveSignInDays=45', 'VerbosePreference=SilentlyContinue') }
        @{ Case = 'a positional folder'; Arguments = @('{TD}\forward-out'); Expected = @('OutputFolder={TD}\forward-out', 'VerbosePreference=SilentlyContinue') }
        @{ Case = 'a folder with a space in its name'; Arguments = @('{TD}\forward out'); Expected = @('OutputFolder={TD}\forward out', 'VerbosePreference=SilentlyContinue') }
        @{ Case = 'a relative folder'; Arguments = @('.\out'); Expected = @('OutputFolder=.\out', 'VerbosePreference=SilentlyContinue') }
        @{ Case = '-Verbose'; Arguments = @('-Verbose'); Expected = @('Verbose=True', 'VerbosePreference=Continue') }
        @{ Case = 'several parameters and a folder together'; Arguments = @('-SkipEXO', '-ReportPeriod', 'D7', '-InactiveSignInDays', '10', '{TD}\forward-combined'); Expected = @('InactiveSignInDays=10', 'OutputFolder={TD}\forward-combined', 'ReportPeriod=D7', 'SkipEXO=True', 'VerbosePreference=SilentlyContinue') }
    ) {
        # {TD} stands for $TestDrive, which does not exist yet when the cases are read.
        $arguments = @($Arguments | ForEach-Object { ([string]$_).Replace('{TD}', $TestDrive) })
        $expected = @($Expected | ForEach-Object { ([string]$_).Replace('{TD}', $TestDrive) })
        $viaStub = Invoke-LayoutChild -ScriptPath (Join-Path $script:fwdPrintFolder 'M365-LOA-v08.ps1') -ScriptArguments $arguments -WorkingDirectory $script:fwdUnrelatedFolder -TimeoutSeconds 120
        $direct = Invoke-LayoutChild -ScriptPath (Join-Path $script:fwdPrintFolder 'Invoke-M365LOA.ps1') -ScriptArguments $arguments -WorkingDirectory $script:fwdUnrelatedFolder -TimeoutSeconds 120
        $viaStub.ExitCode | Should -Be 0 -Because "the run through the stub printed: $($viaStub.Error)"
        $direct.ExitCode | Should -Be 0 -Because "the direct run printed: $($direct.Error)"
        $viaStub.Error | Should -BeNullOrEmpty -Because 'nothing reached the error stream of the run through the stub'
        $stubLines = Split-LayoutOutputLine $viaStub.Output
        $directLines = Split-LayoutOutputLine $direct.Output
        $stubLines.Count | Should -BeGreaterThan 0 -Because 'the stub printed something'
        $directLines.Count | Should -BeGreaterThan 0 -Because 'the fake target printed something'
        $stubLines[0] | Should -BeLike '*has been renamed to Invoke-M365LOA.ps1*' -Because 'the first line the operator sees is the banner'
        $directLines[0] | Should -Not -BeLike '*has been renamed to Invoke-M365LOA.ps1*' -Because 'non-vacuity: the target prints no banner, so a banner in the other run is the stub''s'
        ($directLines -join "`n") | Should -BeExactly ($expected -join "`n") -Because 'the fake target prints what it was bound with: this is the bound text the case stands for'
        (@($stubLines | Select-Object -Skip 1) -join "`n") | Should -BeExactly ($directLines -join "`n") -Because 'the stub hands the target exactly the parameters the operator typed'
    }

    # The same shapes, launched the way a consultant types the old command line: & '<stub>' <arguments> in a child pwsh, not -File (Invoke-LayoutChild -FromSession). It is the one launch that
    # tells $PSScriptRoot from $global:PSScriptRoot: under -File the stub is the top-level script and both variables hold its folder, so a stub that forwarded through $global:PSScriptRoot passes
    # every case above; called from a session, $global:PSScriptRoot is empty, Join-Path throws on it and the target never runs. The three cases are the shapes that differ in kind (no argument at
    # all, a switch handed $false, a value with a space); the assertions are the ones of the It above.
    It 'called from a session (& in a child pwsh, not -File) <Case>: the stub still finds its target beside itself and binds it as a direct call does' -ForEach @(
        @{ Case = 'no arguments'; Arguments = @(); Expected = @('VerbosePreference=SilentlyContinue') }
        @{ Case = '-SkipEXO:$false'; Arguments = @('-SkipEXO:$false'); Expected = @('SkipEXO=False', 'VerbosePreference=SilentlyContinue') }
        @{ Case = 'a folder with a space in its name'; Arguments = @('{TD}\forward out'); Expected = @('OutputFolder={TD}\forward out', 'VerbosePreference=SilentlyContinue') }
    ) {
        # {TD} stands for $TestDrive, which does not exist yet when the cases are read.
        $arguments = @($Arguments | ForEach-Object { ([string]$_).Replace('{TD}', $TestDrive) })
        $expected = @($Expected | ForEach-Object { ([string]$_).Replace('{TD}', $TestDrive) })
        $viaStub = Invoke-LayoutChild -FromSession -ScriptPath (Join-Path $script:fwdPrintFolder 'M365-LOA-v08.ps1') -ScriptArguments $arguments -WorkingDirectory $script:fwdUnrelatedFolder -TimeoutSeconds 120
        $direct = Invoke-LayoutChild -FromSession -ScriptPath (Join-Path $script:fwdPrintFolder 'Invoke-M365LOA.ps1') -ScriptArguments $arguments -WorkingDirectory $script:fwdUnrelatedFolder -TimeoutSeconds 120
        $viaStub.ExitCode | Should -Be 0 -Because "the run through the stub printed: $($viaStub.Error)"
        $direct.ExitCode | Should -Be 0 -Because "the direct run printed: $($direct.Error)"
        $viaStub.Error | Should -BeNullOrEmpty -Because 'nothing reached the error stream of the run through the stub'
        $stubLines = Split-LayoutOutputLine $viaStub.Output
        $directLines = Split-LayoutOutputLine $direct.Output
        $stubLines.Count | Should -BeGreaterThan 0 -Because 'the stub printed something'
        $directLines.Count | Should -BeGreaterThan 0 -Because 'the fake target printed something'
        $stubLines[0] | Should -BeLike '*has been renamed to Invoke-M365LOA.ps1*' -Because 'the first line the operator sees is the banner'
        $directLines[0] | Should -Not -BeLike '*has been renamed to Invoke-M365LOA.ps1*' -Because 'non-vacuity: the target prints no banner, so a banner in the other run is the stub''s'
        ($directLines -join "`n") | Should -BeExactly ($expected -join "`n") -Because 'the fake target prints what it was bound with: this is the bound text the case stands for'
        (@($stubLines | Select-Object -Skip 1) -join "`n") | Should -BeExactly ($directLines -join "`n") -Because 'the stub hands the target exactly the parameters the operator typed, from a session as from -File'
    }

    It 'refuses <Case> as the orchestrator does: exit 1, the same message under the name the operator typed, and no banner' -ForEach @(
        @{ Case = '-InactiveSignInDays 0 (below the range)'; Arguments = @('-InactiveSignInDays', '0'); Fragment = "parameter 'InactiveSignInDays'" }
        @{ Case = '-ReportPeriod D45 (outside the set)'; Arguments = @('-ReportPeriod', 'D45'); Fragment = "parameter 'ReportPeriod'" }
        @{ Case = '-Bogus (no such parameter)'; Arguments = @('-Bogus'); Fragment = "'Bogus'" }
    ) {
        $viaStub = Invoke-LayoutChild -ScriptPath (Join-Path $script:fwdPrintFolder 'M365-LOA-v08.ps1') -ScriptArguments $Arguments -WorkingDirectory $script:fwdUnrelatedFolder -TimeoutSeconds 120
        $direct = Invoke-LayoutChild -ScriptPath (Join-Path $script:fwdPrintFolder 'Invoke-M365LOA.ps1') -ScriptArguments $Arguments -WorkingDirectory $script:fwdUnrelatedFolder -TimeoutSeconds 120
        $direct.ExitCode | Should -Be 1 -Because 'non-vacuity: the target itself refuses this command line'
        $viaStub.ExitCode | Should -Be 1 -Because 'the stub refuses it with the exit code the target gives'
        $viaStub.Output | Should -Not -BeLike '*has been renamed*' -Because 'binding failed before the body of the stub ran, so no banner was printed'
        $viaStub.Error | Should -BeLike '*M365-LOA-v08.ps1*' -Because 'the message names the file the operator typed'
        $viaStub.Error | Should -BeLike "*$Fragment*" -Because 'the message names what was refused'
        $direct.Error | Should -BeLike '*Invoke-M365LOA.ps1*' -Because 'non-vacuity: a direct run names the orchestrator, so the stub''s message is its own'
        $viaStub.Error.Replace('M365-LOA-v08.ps1', '<script>').Trim() | Should -BeExactly $direct.Error.Replace('Invoke-M365LOA.ps1', '<script>').Trim() -Because 'the stub validates with the same attributes, so it says the same'
    }

    It 'leaves a failing target failing: the banner comes first, the target''s own error reaches stderr and the exit code is the one a direct run gives' {
        $viaStub = Invoke-LayoutChild -ScriptPath (Join-Path $script:fwdThrowFolder 'M365-LOA-v08.ps1') -WorkingDirectory $script:fwdUnrelatedFolder -TimeoutSeconds 120
        $direct = Invoke-LayoutChild -ScriptPath (Join-Path $script:fwdThrowFolder 'Invoke-M365LOA.ps1') -WorkingDirectory $script:fwdUnrelatedFolder -TimeoutSeconds 120
        $direct.ExitCode | Should -Be 1 -Because 'non-vacuity: the fake target throws after binding'
        $viaStub.ExitCode | Should -Be 1 -Because 'a failure of the target is a failure of the old command line'
        $stubLines = Split-LayoutOutputLine $viaStub.Output
        $stubLines.Count | Should -BeGreaterThan 0 -Because 'the stub printed its banner'
        $stubLines[0] | Should -BeLike '*has been renamed to Invoke-M365LOA.ps1*' -Because 'binding succeeded, so the forward ran and announced itself first'
        $viaStub.Error | Should -BeLike '*the fake target failed after binding*' -Because 'the target''s own error is neither swallowed nor rewritten by the stub'
    }

    Context 'the real stub, read off its AST beside the real orchestrator' {
        BeforeAll {
            $script:fwdStub = Get-LayoutAstFromFile $script:fwdStubPath
            $script:fwdOrch = Get-LayoutAstFromFile $script:fwdOrchestratorPath
        }

        BeforeEach {
            $script:fwdStub.Errors | Should -BeNullOrEmpty -Because 'the stub must parse for its AST to mean anything'
            $script:fwdOrch.Errors | Should -BeNullOrEmpty -Because 'the orchestrator must parse for its AST to mean anything'
        }

        It 'declares the orchestrator''s parameter block character for character: the same parameters, types, defaults, validation and comments (the lockstep pin)' {
            $stubText = $script:fwdStub.Ast.ParamBlock.Extent.Text -replace "`r`n", "`n"
            $orchestratorText = $script:fwdOrch.Ast.ParamBlock.Extent.Text -replace "`r`n", "`n"
            $orchestratorText.Length | Should -BeGreaterThan 1000 -Because 'non-vacuity: a real parameter block is compared, not an empty one'
            $stubText | Should -BeExactly $orchestratorText -Because 'the stub binds and validates the old command line as the orchestrator does only while the two blocks are the same: change both together'
        }

        It 'control: the lockstep comparison fails when <Change> in a copy of the stub' -ForEach @(
            @{ Change = 'one ValidateRange bound is changed'; Old = '[ValidateRange(1, 365)]'; New = '[ValidateRange(0, 365)]' }
            @{ Change = 'a default value is changed'; Old = '[int]$InactiveSignInDays = 30,'; New = '[int]$InactiveSignInDays = 31,' }
            @{ Change = 'a switch is dropped'; Old = '    [switch]$KeepHashedUPNs,'; New = '' }
        ) {
            $stubSource = [System.IO.File]::ReadAllText($script:fwdStubPath) -replace "`r`n", "`n"
            ([regex]::Matches($stubSource, [regex]::Escape($Old))).Count | Should -Be 1 -Because 'non-vacuity: the text to change occurs exactly once in the real stub'
            $orchestratorText = $script:fwdOrch.Ast.ParamBlock.Extent.Text -replace "`r`n", "`n"
            ((Get-LayoutAstFromText $stubSource).ParamBlock.Extent.Text -replace "`r`n", "`n") | Should -BeExactly $orchestratorText -Because 'non-vacuity: the unchanged copy passes the comparison, so only the change can make it fail'
            $changed = $stubSource.Replace($Old, $New)
            $changed | Should -Not -BeExactly $stubSource
            ((Get-LayoutAstFromText $changed).ParamBlock.Extent.Text -replace "`r`n", "`n") | Should -Not -BeExactly $orchestratorText -Because 'the comparison tells a stub that no longer matches the orchestrator'
        }

        It 'carries exactly one attribute on its parameter block, CmdletBinding, and so does the orchestrator' {
            $attributes = @{ stub = @($script:fwdStub.Ast.ParamBlock.Attributes); orchestrator = @($script:fwdOrch.Ast.ParamBlock.Attributes) }
            foreach ($name in 'stub', 'orchestrator') {
                $attributes[$name].Count | Should -Be 1 -Because "the $name has exactly one attribute on its parameter block"
                $attributes[$name][0].TypeName.Name | Should -BeExactly 'CmdletBinding' -Because "the $name binds as an advanced script"
            }
            $attributes['stub'][0].Extent.Text | Should -BeExactly $attributes['orchestrator'][0].Extent.Text -Because 'the same binding behaviour: a change of the attribute on one of them has to reach the other'
        }

        It 'has exactly two statements, the banner and the forward, in that order' {
            $statements = @($script:fwdStub.Ast.EndBlock.Statements)
            $statements.Count | Should -Be 2 -Because 'a third statement (an import, a check, a second call) is behaviour the stub is not meant to have'
            foreach ($statement in $statements) {
                $statement | Should -BeOfType ([System.Management.Automation.Language.PipelineAst])
                $statement.PipelineElements.Count | Should -Be 1
                $statement.PipelineElements[0] | Should -BeOfType ([System.Management.Automation.Language.CommandAst])
            }
            $statements[0].PipelineElements[0].GetCommandName() | Should -BeExactly 'Write-Host' -Because 'the banner comes first'
            $statements[1].PipelineElements[0].InvocationOperator | Should -Be ([System.Management.Automation.Language.TokenKind]::Ampersand) -Because 'the forward comes last'
        }

        It 'forwards with exactly one call operator: & (Join-Path $PSScriptRoot ''Invoke-M365LOA.ps1'') @PSBoundParameters' {
            $commands = Get-LayoutNode $script:fwdStub.Ast ([System.Management.Automation.Language.CommandAst])
            $calls = @($commands | Where-Object { $_.InvocationOperator -eq [System.Management.Automation.Language.TokenKind]::Ampersand })
            $calls.Count | Should -Be 1
            $call = $calls[0]
            $call.CommandElements.Count | Should -Be 2 -Because 'the target and the splat, nothing else'
            $call.CommandElements[0] | Should -BeOfType ([System.Management.Automation.Language.ParenExpressionAst])
            $inner = @($call.CommandElements[0].Pipeline.PipelineElements)
            $inner.Count | Should -Be 1
            $inner[0] | Should -BeOfType ([System.Management.Automation.Language.CommandAst])
            $inner[0].GetCommandName() | Should -BeExactly 'Join-Path'
            $inner[0].CommandElements.Count | Should -Be 3 -Because 'Join-Path, the folder and the file name'
            $inner[0].CommandElements[1] | Should -BeOfType ([System.Management.Automation.Language.VariableExpressionAst])
            $inner[0].CommandElements[1].VariablePath.UserPath | Should -BeExactly 'PSScriptRoot' -Because 'the target is looked up beside the stub, whatever the working directory is, through the UNQUALIFIED automatic variable: $global:PSScriptRoot is empty when the stub is called from a session, and a -File launch cannot tell the two apart because there the stub''s script scope is the global scope'
            $inner[0].CommandElements[2] | Should -BeOfType ([System.Management.Automation.Language.StringConstantExpressionAst])
            $inner[0].CommandElements[2].Value | Should -BeExactly 'Invoke-M365LOA.ps1'
            $call.CommandElements[1] | Should -BeOfType ([System.Management.Automation.Language.VariableExpressionAst])
            $call.CommandElements[1].Splatted | Should -BeTrue -Because 'the bound parameters are splatted, so a switch given $false stays $false'
            $call.CommandElements[1].VariablePath.UserPath | Should -BeExactly 'PSBoundParameters'
        }

        It 'prints one banner that names the old file and the new one and says the stub is removed in the next release' {
            $writes = Get-LayoutCommandNode $script:fwdStub.Ast 'Write-Host'
            $writes.Count | Should -Be 1
            $writes[0].CommandElements.Count | Should -Be 2 -Because 'Write-Host and its one string'
            $writes[0].CommandElements[1] | Should -BeOfType ([System.Management.Automation.Language.StringConstantExpressionAst])
            $banner = [string]$writes[0].CommandElements[1].Value
            foreach ($expected in 'M365-LOA-v08.ps1', 'Invoke-M365LOA.ps1', 'removed in the next release') {
                $banner | Should -BeLike "*$expected*" -Because "the banner says $expected"
            }
        }

        It 'imports nothing, defines no function and has no using statement: it only forwards' {
            (Get-LayoutCommandNode $script:fwdStub.Ast 'Import-Module').Count | Should -Be 0
            (Get-LayoutNode $script:fwdStub.Ast ([System.Management.Automation.Language.FunctionDefinitionAst])).Count | Should -Be 0
            @($script:fwdStub.Ast.UsingStatements).Count | Should -Be 0
        }

        It 'requires PowerShell 7.0' {
            $requirements = $script:fwdStub.Ast.ScriptRequirements
            ($null -ne $requirements) | Should -BeTrue -Because 'the stub opens with a #Requires line'
            $requirements.RequiredPSVersion.ToString() | Should -BeExactly '7.0'
        }

        It 'holds only ASCII bytes and no byte-order mark, as the repository''s rule for a script without a BOM asks (Windows PowerShell 5.1 reads such a file as ANSI)' {
            $bytes = [System.IO.File]::ReadAllBytes($script:fwdStubPath)
            $bytes.Length | Should -BeGreaterThan 100 -Because 'non-vacuity: a real file is read'
            ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeFalse -Because 'the first three bytes are not a UTF-8 byte-order mark'
            @($bytes | Where-Object { $_ -ge 0x80 }).Count | Should -Be 0 -Because 'every byte is below 0x80'
        }
    }
}

Describe 'Orchestrator rename (PR B, R3 and R6) -- the orchestrator is known by its shape, and the retired name survives only where the stub is documented' {
    # R3. The scan finds the orchestrator by its file name (Get-LayoutScanGroup), which a stub that took over the old name would satisfy just as well; so the file in the
    # orchestrator group is also held to the orchestrator's SHAPE (it opens with the Classes using statement, which no stub does). R6. The old name may be written in the
    # two files the stub is written in and pinned by, and nowhere else: every text file of the repository that is not Markdown is searched for it (Get-LayoutRepositoryFile:
    # the TRACKED files Git lists -- an untracked local note on a developer's checkout is not part of the repository and never ships -- and, for a root that is no work tree,
    # a walk by hand), and the two files below are the closed list of those that may hold it, each of which must. Markdown is left out because CI skips the suite when a push
    # changes Markdown only, so no test outcome may depend on a Markdown file (tests/CiChangeScope.Tests.ps1 pins that over the whole test tree): the README sentence about
    # the stub and the CHANGELOG entry are outside this guard's sight, and the README sentence is checked when the pull request is made, with git grep -cF 'M365-LOA-v08' --
    # README.md printing 1, never by the suite.
    BeforeAll {
        $script:identityFiles = Get-LayoutProductionFile -Root $script:repoRoot -SkipTopLevel $script:skipTopLevel
        # The top-level folders left out of the walk are the scan's, MINUS tests: a stale name in a test is what this guard exists to find.
        $script:driftSkip = @($script:skipTopLevel | Where-Object { $_ -ne 'tests' })
        $script:driftScan = Find-LayoutTextHolder -Root $script:repoRoot -SkipTopLevel $script:driftSkip -Needle $script:retiredName
        # The closed list of the scanned files that may hold the old name, each of which must: the stub that bears it, and this file, whose pins and guard name it. When the
        # stub is removed (the release after the next) the list becomes this file alone.
        $script:driftAllowList = @('M365-LOA-v08.ps1', 'tests/RepoLayout.Tests.ps1')
    }

    It 'lists the forwarding stub at the root of the scan, in the group root, and the data-path detector finds no data site in it' {
        $stub = @($script:identityFiles | Where-Object { $_.Relative -eq 'M365-LOA-v08.ps1' })
        $stub.Count | Should -Be 1 -Because 'the stub is a production PowerShell file at the root, so the scan lists it once'
        $stub[0].Group | Should -BeExactly 'root'
        (Get-LayoutScanGroup $stub[0]) | Should -BeExactly 'root' -Because 'the orchestrator group is for the orchestrator, not for the file that bears its old name'
        $parsed = Get-LayoutAstFromFile $stub[0].Path
        $parsed.Errors | Should -BeNullOrEmpty
        $sites = Get-LayoutDataSite $parsed.Ast 'M365-LOA-v08.ps1'
        $sites.Count | Should -Be 0 -Because 'the stub only forwards; it reads no data file'
    }

    It 'puts exactly one file in the orchestrator group, and it is Invoke-M365LOA.ps1' {
        $members = @($script:identityFiles | Where-Object { (Get-LayoutScanGroup $_) -eq 'orchestrator' })
        $members.Count | Should -Be 1
        $members[0].Relative | Should -BeExactly 'Invoke-M365LOA.ps1'
    }

    It 'has the orchestrator''s shape in the file of the orchestrator group: the Classes using statement, one CmdletBinding attribute and #Requires -Version 7.0' {
        $members = @($script:identityFiles | Where-Object { (Get-LayoutScanGroup $_) -eq 'orchestrator' })
        $members.Count | Should -Be 1 -Because 'there is one orchestrator'
        $parsed = Get-LayoutAstFromFile $members[0].Path
        $parsed.Errors | Should -BeNullOrEmpty
        $faults = Get-LayoutOrchestratorShapeFault $parsed.Ast
        $faults | Should -BeNullOrEmpty -Because "$($members[0].Relative) is in the orchestrator group, and these facts of the orchestrator do not hold for it: $($faults -join '; ')"
    }

    It 'control: the shape test refuses the forwarding stub, for the one fact the stub cannot have, the Classes using statement' {
        $parsed = Get-LayoutAstFromFile (Join-Path $script:repoRoot 'M365-LOA-v08.ps1')
        $parsed.Errors | Should -BeNullOrEmpty
        $faults = Get-LayoutOrchestratorShapeFault $parsed.Ast
        $faults.Count | Should -Be 1 -Because 'the stub has the CmdletBinding attribute and the #Requires line of the orchestrator; only the using statement tells the two apart'
        $faults[0] | Should -BeLike '*using statement*'
    }

    It 'control: the shape test refuses a copy of the orchestrator that has lost <Fact>, and reports that fact only' -ForEach @(
        @{ Fact = 'its CmdletBinding attribute'; Old = "[CmdletBinding()]`n"; New = ''; Expect = '*one attribute*' }
        @{ Fact = 'its CmdletBinding attribute to another attribute'; Old = '[CmdletBinding()]'; New = '[OutputType([string])]'; Expect = '*one attribute*' }
        @{ Fact = 'its sole attribute to a second one beside it'; Old = '[CmdletBinding()]'; New = "[CmdletBinding()]`n[OutputType([string])]"; Expect = '*one attribute*' }
        @{ Fact = 'its #Requires line'; Old = '#Requires -Version 7.0'; New = '# no version requirement'; Expect = '*PowerShell 7.0*' }
        @{ Fact = 'its Classes using statement to another using statement'; Old = "using module .\modules\Classes.psm1`n`n<#"; New = "using namespace System.IO`n`n<#"; Expect = '*not a using module*' }
    ) {
        $source = [System.IO.File]::ReadAllText((Join-Path $script:repoRoot 'Invoke-M365LOA.ps1')) -replace "`r`n", "`n"
        $baseline = Get-LayoutOrchestratorShapeFault (Get-LayoutAstFromText $source)
        $baseline.Count | Should -Be 0 -Because 'non-vacuity: the unchanged text of the orchestrator has every fact, so only the change can make the test refuse it'
        ([regex]::Matches($source, [regex]::Escape($Old))).Count | Should -Be 1 -Because 'non-vacuity: the text to change occurs exactly once in the orchestrator'
        $faults = Get-LayoutOrchestratorShapeFault (Get-LayoutAstFromText $source.Replace($Old, $New))
        @($faults).Count | Should -Be 1 -Because "only $Fact was changed, so only that fact is reported: $(@($faults) -join '; ')"
        $faults[0] | Should -BeLike $Expect
    }

    It 'control: the shape test refuses a script that has no parameter block, and says so' {
        $faults = Get-LayoutOrchestratorShapeFault (Get-LayoutAstFromText "#Requires -Version 7.0`nWrite-Output 'x'`n")
        @($faults | Where-Object { $_ -like '*no parameter block*' }).Count | Should -Be 1 -Because "the faults are: $(@($faults) -join '; ')"
    }

    It 'reads the text files of the repository, not a handful: at least 50, among them tests/Helpers.Tests.ps1, modules/Helpers.psm1 and .github/workflows/pester.yml' {
        $script:driftScan.Scanned.Count | Should -BeGreaterOrEqual 50 -Because 'non-vacuity: a scan of a handful of files proves nothing'
        foreach ($sentinel in 'tests/Helpers.Tests.ps1', 'modules/Helpers.psm1', '.github/workflows/pester.yml') {
            $script:driftScan.Scanned | Should -Contain $sentinel -Because "$sentinel is a file the guard must read (a test, a module and a workflow: the last is neither a script nor Markdown, so a listing narrowed to scripts loses it)"
        }
    }

    It 'leaves every Markdown file out of what it reads: the repository holds some, and no scanned path ends like one' {
        # CI skips the suite when a push changes Markdown only, so no outcome of this suite may depend on a Markdown file (tests/CiChangeScope.Tests.ps1 pins that over the test tree).
        $listed = Get-LayoutRepositoryFile -Root $script:repoRoot -SkipTopLevel $script:driftSkip
        @($listed | Where-Object { $_.Relative -match '\.md\z' }).Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the repository holds Markdown files, so none of them being read is the exclusion at work'
        @($script:driftScan.Scanned | Where-Object { $_ -match '\.md\z' }) | Should -BeNullOrEmpty -Because 'a Markdown file read by this guard would let a Markdown-only edit turn the suite red, and CI would not run the suite to see it'
    }

    It 'finds the retired name only in the two files the stub is written in and pinned by' {
        $offenders = @($script:driftScan.Holders | Where-Object { $_ -notin $script:driftAllowList })
        $offenders | Should -BeNullOrEmpty -Because "the old name belongs in the stub and in this file's pins, and nowhere else the guard reads; found in: $($offenders -join ', ')"
    }

    It 'still finds the retired name in both listed files: the list is load-bearing, a stale entry is a hole' {
        $script:driftAllowList.Count | Should -BeGreaterThan 0
        foreach ($file in $script:driftAllowList) {
            $script:driftScan.Holders | Should -Contain $file -Because "$file is written in or pinned by the stub, so it holds the retired name; an entry that holds it nowhere is a hole in the guard"
        }
    }

    It 'control, a folder that is no Git work tree: the walk reads the text files below the folders it keeps (tests included) and leaves out the skipped folders, Markdown, a file with a NUL byte early and everything behind a link' -Skip:(-not $IsWindows) {
        $tree = Join-Path $TestDrive 'drift-walk'
        $outside = Join-Path $TestDrive 'drift-walk-outside'
        $needle = $script:retiredName
        # Two Markdown files that hold the name (one with an upper-case extension) sit among the text files that hold it: the first are left out, the second found. The names of the
        # text files are not Markdown on purpose, so that the skipped folders and the other exclusions are what is pinned and not the Markdown rule.
        foreach ($relative in @('notes.txt', 'modules/leaks.psm1', 'tests/leaks-too.ps1', 'scenarios/docs/nested.txt', 'docs/skipped.txt', 'node_modules/skipped.js', 'output/skipped.csv', 'markdown-note.md', 'LOUD-NOTE.MD')) {
            Write-LayoutFile -Path (Join-Path $tree $relative) -Content "see $needle for details`n"
        }
        Write-LayoutFile -Path (Join-Path $tree 'modules/clean.psm1') -Content "# nothing to see`n"
        Write-LayoutFile -Path (Join-Path $tree 'other-case.txt') -Content "see $($needle.ToLowerInvariant()) in lower case`n"
        # A NUL byte inside the first 8,192 bytes makes a file binary (one at byte 13, one near the end of that window); one just after the window does not. The sizes are
        # written out here, not taken from the constant the guard reads, so that the rule and not the constant is what is pinned.
        [System.IO.File]::WriteAllBytes((Join-Path $tree 'binary-early-nul.bin'), [byte[]]([System.Text.Encoding]::ASCII.GetBytes("$needle ") + [byte[]](0) + [System.Text.Encoding]::ASCII.GetBytes('after the NUL')))
        [System.IO.File]::WriteAllBytes((Join-Path $tree 'binary-late-in-window.bin'), [byte[]]([System.Text.Encoding]::ASCII.GetBytes("$needle " + ('x' * 8000)) + [byte[]](0)))
        [System.IO.File]::WriteAllBytes((Join-Path $tree 'text-after-window.dat'), [byte[]]([System.Text.Encoding]::ASCII.GetBytes("$needle " + ('x' * 8192)) + [byte[]](0)))
        Write-LayoutFile -Path (Join-Path $outside 'behind-the-link.txt') -Content "see $needle`n"
        $link = Join-Path $tree 'linked'
        [void](New-Item -ItemType Junction -Path $link -Target $outside)
        try {
            [bool]((Get-Item -LiteralPath $link -Force).Attributes -band [System.IO.FileAttributes]::ReparsePoint) | Should -BeTrue -Because 'non-vacuity: the fixture link is a reparse point'
            $found = Find-LayoutTextHolder -Root $tree -SkipTopLevel $script:driftSkip -Needle $needle
        }
        finally {
            [System.IO.Directory]::Delete($link, $false)
        }
        (@($found.Holders | Sort-Object) -join ';') | Should -BeExactly ((@('notes.txt', 'modules/leaks.psm1', 'other-case.txt', 'scenarios/docs/nested.txt', 'tests/leaks-too.ps1', 'text-after-window.dat') | Sort-Object) -join ';') -Because 'a text file that holds the name is found wherever it sits, tests included, and whatever the letter case of the name (Windows resolves a script path without regard to case), a folder called docs below the top is not the skipped one, a NUL byte after the first 8,192 bytes does not hide a file, and a Markdown file that holds the name is not read, whatever the letter case of its extension'
        foreach ($readButClean in 'modules/clean.psm1') {
            $found.Scanned | Should -Contain $readButClean -Because "non-vacuity: $readButClean was read and does not hold the name"
        }
        foreach ($left in 'docs/skipped.txt', 'node_modules/skipped.js', 'output/skipped.csv', 'binary-early-nul.bin', 'binary-late-in-window.bin', 'linked/behind-the-link.txt', 'markdown-note.md', 'LOUD-NOTE.MD') {
            $found.Scanned | Should -Not -Contain $left -Because "$left is not a file the guard reads"
        }
    }

    It 'control, a Git work tree: only the TRACKED files are read, so an untracked file (a local note ships nothing), an ignored one and Markdown are left out, an index entry whose file is gone is skipped and a tracked file behind a link is not read' -Skip:(-not $IsWindows) {
        $tree = Join-Path $TestDrive 'drift-git'
        $outside = Join-Path $TestDrive 'drift-git-outside'
        $needle = $script:retiredName
        New-LayoutGitRepository -Path $tree
        Write-LayoutFile -Path (Join-Path $tree '.gitignore') -Content "ignored.txt`n"
        # The tracked file that holds the name is neither a script nor Markdown (a listing narrowed to scripts or to Markdown would lose it); a tracked Markdown file that holds
        # it is left out. The other names are not Markdown on purpose, so that Git's own rules and the link are what is pinned and not the Markdown rule.
        foreach ($relative in @('tracked.yml', 'tracked-note.md', 'untracked.yml', 'ignored.txt', 'gone.txt', 'linked/inner.txt')) {
            Write-LayoutFile -Path (Join-Path $tree $relative) -Content "see $needle`n"
        }
        Write-LayoutFile -Path (Join-Path $tree 'clean.txt') -Content "# nothing to see`n"
        [System.IO.File]::WriteAllBytes((Join-Path $tree 'binary.bin'), [byte[]]([System.Text.Encoding]::ASCII.GetBytes("$needle ") + [byte[]](0)))
        Write-LayoutFile -Path (Join-Path $outside 'inner.txt') -Content "see $needle (the file the link leads to)`n"
        [void](Invoke-LayoutGitChecked -Directory $tree -GitArguments @('add', '--', '.gitignore', 'tracked.yml', 'tracked-note.md', 'gone.txt', 'clean.txt', 'binary.bin', 'linked/inner.txt'))
        Remove-Item -LiteralPath (Join-Path $tree 'gone.txt')
        Remove-Item -LiteralPath (Join-Path $tree 'linked') -Recurse -Force
        $link = Join-Path $tree 'linked'
        [void](New-Item -ItemType Junction -Path $link -Target $outside)
        try {
            [bool]((Get-Item -LiteralPath $link -Force).Attributes -band [System.IO.FileAttributes]::ReparsePoint) | Should -BeTrue -Because 'non-vacuity: the fixture link is a reparse point'
            $gitList = @((Invoke-LayoutGitChecked -Directory $tree -GitArguments @('ls-files', '-z', '--cached', '--others', '--exclude-standard')).Output.Split([char]0, [System.StringSplitOptions]::RemoveEmptyEntries))
            foreach ($seen in 'gone.txt', 'linked/inner.txt', 'untracked.yml', 'tracked-note.md') { $gitList | Should -Contain $seen -Because "non-vacuity: Git's own listing with --others shows $seen, so it is the scan that leaves it out" }
            $gitList | Should -Not -Contain 'ignored.txt' -Because 'non-vacuity: Git does not list the ignored file'
            $found = Find-LayoutTextHolder -Root $tree -SkipTopLevel $script:driftSkip -Needle $needle
        }
        finally {
            [System.IO.Directory]::Delete($link, $false)
        }
        (@($found.Holders | Sort-Object) -join ';') | Should -BeExactly 'tracked.yml' -Because 'the tracked file that holds the name is found, whatever its type; the untracked one (not part of the repository), the ignored one, the tracked Markdown one, the one whose file is gone and the one behind the link are not'
        $found.Scanned | Should -Contain 'clean.txt' -Because 'non-vacuity: a tracked file without the name was read too'
        foreach ($left in 'untracked.yml', 'ignored.txt', 'gone.txt', 'binary.bin', 'linked/inner.txt', 'tracked-note.md') {
            $found.Scanned | Should -Not -Contain $left -Because "$left is not a file the guard reads"
        }
    }

    It 'control: a Git failure at the top level of a work tree throws, and does not fall back to the walk' {
        $tree = Join-Path $TestDrive 'drift-git-broken'
        New-LayoutGitRepository -Path $tree
        Write-LayoutFile -Path (Join-Path $tree 'a.md') -Content "# a`n"
        [void](Invoke-LayoutGitChecked -Directory $tree -GitArguments @('add', '--', 'a.md'))
        [System.IO.File]::WriteAllBytes((Join-Path $tree '.git/index'), [byte[]](1..64))
        (Invoke-LayoutGit -Directory $tree -GitArguments @('rev-parse', '--show-toplevel')).ExitCode | Should -Be 0 -Because 'non-vacuity: git still takes the folder for the top level of a work tree'
        { Get-LayoutRepositoryFile -Root $tree -SkipTopLevel $script:driftSkip } | Should -Throw -ExpectedMessage '*git ls-files failed*'
    }
}

Describe 'Orchestrator rename (PR B, R7) -- the message that asks for the connection file names a file that exists' {
    It 'says LOA-Connection.json sits next to a file that is in the repository root' {
        $parsed = Get-LayoutAstFromFile (Join-Path $script:repoRoot 'modules\Connection.psm1')
        $parsed.Errors | Should -BeNullOrEmpty
        $name = Get-LayoutConnectionMessageTarget $parsed.Ast
        $name | Should -Not -BeNullOrEmpty
        (Test-Path -LiteralPath (Join-Path $script:repoRoot $name) -PathType Leaf) | Should -BeTrue -Because "the message tells the operator to put the file next to $name, which has to exist at the repository root"
    }

    It 'control: a message that names a file that is not there is refused' {
        $text = [System.IO.File]::ReadAllText((Join-Path $script:repoRoot 'modules\Connection.psm1'))
        $real = Get-LayoutConnectionMessageTarget (Get-LayoutAstFromText $text)
        $changed = $text.Replace("next to $real.", 'next to Gone-Orchestrator.ps1.')
        $changed | Should -Not -BeExactly $text -Because 'non-vacuity: the message was changed'
        $name = Get-LayoutConnectionMessageTarget (Get-LayoutAstFromText $changed)
        $name | Should -BeExactly 'Gone-Orchestrator.ps1'
        (Test-Path -LiteralPath (Join-Path $script:repoRoot $name) -PathType Leaf) | Should -BeFalse -Because 'the existence check is what tells a stale message from a current one'
    }
}
