# RepoLayout.Tests.ps1 -- the root-folder restructure (PR A): where the post-processors live and what they reach, and where the data files live.
#
# Two layout facts, both pinned from the code rather than from a run of the audit:
#
# 1. R3. postprocess/ holds the six post-processors and each of them finds the repository through its ROOT (the parent of its own folder), so a run
#    from any working directory reaches the same modules, data, assets and Node install. Every identifier is read off the AST of the script (variable
#    names, argument order, offsets) and compared as text of the AST, never matched on the source; the help examples are read off the script's own
#    comment tokens; and the three default output folders are shown BEHAVIOURALLY: the REAL parameter text of the script is run in a fresh pwsh whose
#    working directory is unrelated. Not tested, on purpose: M365-Heatmap.ps1's default (".\output") is working-directory relative by design, and
#    M365-SummaryXLS.ps1 / M365-AssessmentDoc.ps1 have a mandatory OutputFolder.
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
#    Scanned: modules/*.psm1, postprocess/*.ps1, tools/*.ps1, tools/*.psm1, tools/*.psd1 and M365-LOA-v08.ps1. scenarios/ and App registration/ read no
#    data file (the scenarios get the catalogue through the tenant context), and tests/ is the subject of other containers.
#    Known limits of the detector, stated rather than hidden: a name built by concatenation, a splatted Join-Path, a bare name in parentheses, an
#    array handed to -AdditionalChildPath and a here-string are not seen; a Join-Path fed by the pipeline IS seen and always counts as a ROOT read
#    (the safe direction); and a variable standing for the bare name counts only as a Join-Path argument (handed to Test-Path, Get-Content or
#    [IO.Path]::Combine it builds no path the rule can place). None of these spellings occurs in the scanned files.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:thisFile = Join-Path $PSScriptRoot 'RepoLayout.Tests.ps1'
    $script:pwshPath = (Get-Process -Id $PID).Path
    $script:dataNames = @('M365SkuData.json', 'M365SkuPricing.csv', 'LOA_RulePack_M365.json')
    $script:catalogueNames = @('M365SkuData.json', 'M365SkuPricing.csv')
    $script:postprocessNames = @('M365-AssessmentDoc.ps1', 'M365-Heatmap.ps1', 'M365-MakeXLS.ps1', 'M365-RemediationDoc.ps1', 'M365-RemediationPlan.ps1', 'M365-SummaryXLS.ps1')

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
    function script:Invoke-LayoutChild {
        param([string]$ScriptPath, [string[]]$ScriptArguments = @(), [string]$WorkingDirectory, [int]$TimeoutSeconds = 60)
        $start = [System.Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $script:pwshPath
        $start.WorkingDirectory = $WorkingDirectory
        $start.UseShellExecute = $false
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        foreach ($argument in (@('-NoProfile', '-NonInteractive', '-File', $ScriptPath) + @($ScriptArguments))) { [void]$start.ArgumentList.Add($argument) }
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
        $scanSpecs = @(
            @{ Group = 'modules'; Folder = 'modules'; Extension = '.psm1' }
            @{ Group = 'postprocess'; Folder = 'postprocess'; Extension = '.ps1' }
            @{ Group = 'tools'; Folder = 'tools'; Extension = '.ps1' }
            @{ Group = 'tools'; Folder = 'tools'; Extension = '.psm1' }
            @{ Group = 'tools'; Folder = 'tools'; Extension = '.psd1' }
        )
        $scanPaths = [System.Collections.Generic.List[object]]::new()
        foreach ($spec in $scanSpecs) {
            $folder = Join-Path $script:repoRoot $spec.Folder
            if (-not (Test-Path -LiteralPath $folder)) { continue }
            foreach ($file in (Get-ChildItem -LiteralPath $folder -File | Where-Object { $_.Extension -ieq $spec.Extension } | Sort-Object Name)) {
                $scanPaths.Add([pscustomobject]@{ Group = $spec.Group; Relative = "$($spec.Folder)/$($file.Name)"; Path = $file.FullName })
            }
        }
        $orchestrator = Join-Path $script:repoRoot 'M365-LOA-v08.ps1'
        if (Test-Path -LiteralPath $orchestrator) { $scanPaths.Add([pscustomobject]@{ Group = 'orchestrator'; Relative = 'M365-LOA-v08.ps1'; Path = $orchestrator }) }
        foreach ($entry in $scanPaths) {
            $parsed = Get-LayoutAstFromFile $entry.Path
            $sites = @()
            if ($parsed.Errors.Count -eq 0) { $sites = Get-LayoutDataSite $parsed.Ast $entry.Relative }
            $script:scanFiles.Add([pscustomobject]@{ Group = $entry.Group; Relative = $entry.Relative; Ast = $parsed.Ast; Errors = $parsed.Errors; Sites = $sites })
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
        $broken = @($script:scanFiles | Where-Object { $_.Errors.Count -gt 0 } | ForEach-Object { "$($_.Relative): $($_.Errors[0])" })
        $broken | Should -BeNullOrEmpty -Because 'a file that does not parse would hide its sites'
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
