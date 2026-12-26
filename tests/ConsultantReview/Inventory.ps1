using namespace System.Management.Automation.Language
# A source gate, not evidence that a branch fires or qualifies for confirmation.
function Read-ReviewAst($Path) {
    $errors=$null
    $ast=[Parser]::ParseFile($Path,[ref]$null,[ref]$errors)
    if ($errors.Count) { throw "Cannot inventory $Path" }
    $ast
}

function Get-ReviewTagWrite($Ast) {
    $Ast.FindAll({
        param($n)
        $n -is [AssignmentStatementAst] -and $n.Left -is [MemberExpressionAst] -and $n.Left.Member.Value -eq 'Tag'
    },$true)
}

function Get-ReviewLiteralTag($Node) {
    if ($Node -is [IfStatementAst]) {
        foreach ($clause in $Node.Clauses) { Get-ReviewLiteralTag $clause.Item2 }
        Get-ReviewLiteralTag $Node.ElseClause
    } elseif ($Node -is [StatementBlockAst] -and $Node.Statements.Count -eq 1) {
        Get-ReviewLiteralTag $Node.Statements[0]
    } elseif ($Node -is [PipelineAst] -and $Node.PipelineElements.Count -eq 1) {
        Get-ReviewLiteralTag $Node.PipelineElements[0]
    } elseif ($Node -is [CommandExpressionAst]) {
        Get-ReviewLiteralTag $Node.Expression
    } elseif ($Node -is [StringConstantExpressionAst] -and $Node.Value -cmatch '^[A-Z_0-9]+$') {
        $Node.Value
    } else { throw 'New tag expression requires inventory review.' }
}

# Record the decision points even when neither tag nor confidence changes.
# Normalize checkout line endings. Exclude bodies and source locations.
function Get-ReviewGuards($Ast) {
    $conditions=@(foreach($tree in $Ast) { foreach($node in $tree.FindAll({param($n)
        $n -is [IfStatementAst] -or $n -is [SwitchStatementAst] -or $n -is [TernaryExpressionAst] -or
        ($n -is [HashtableAst] -and $n.KeyValuePairs.Item1.Value -contains 'DependsOn')
    },$true)) {
        if ($node -is [HashtableAst]) {
            foreach ($pair in $node.KeyValuePairs) { if ($pair.Item1.Value -eq 'DependsOn') { $pair.Item2 } }
        } else {
            if ($node.Condition) { $node.Condition }
            foreach($pair in $node.Clauses){ $pair.Item1 }
        }
    } })
    $text=($conditions.Extent.Text -join "\n").Replace([string][char]13,'')
    $digest=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($text)))
    "$($conditions.Count):$digest"
}

function Get-ReviewSourceInventory($Root) {
    $producers=[ordered]@{}
    foreach ($file in Get-ChildItem -LiteralPath "$Root/scenarios" -Filter '*.ps1' -File | Sort-Object Name) {
        $ast=Read-ReviewAst $file.FullName
        $tables=@($ast.FindAll({param($n)
            $n -is [HashtableAst] -and $n.KeyValuePairs.Item1.Value -contains 'Evaluate'
        },$true))
        if ($tables.Count -ne 1) { throw "Ambiguous producer $($file.Name)" }
        $entry=@($tables[0].KeyValuePairs|Where-Object {$_.Item1.Value -eq 'Tag'})
        if ($entry.Count -ne 1) { throw "No default tag for $($file.Name)" }
        $producers[$file.Name]=[ordered]@{
            # Pin the complete source, including financial mutations outside branch guards.
            Body=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
                [Text.Encoding]::UTF8.GetBytes($ast.Extent.Text.Replace([string][char]13,''))))
            Guards=Get-ReviewGuards $ast
            Default=Get-ReviewLiteralTag $entry[0].Item2
            Assignments=@(foreach($write in Get-ReviewTagWrite $ast){Get-ReviewLiteralTag $write.Right})
        }
    }
    $engine=Read-ReviewAst "$Root/modules/ScenarioEngine.psm1"
    $invoke=$engine.Find({param($n) $n -is [FunctionDefinitionAst] -and $n.Name -eq 'Invoke-Scenarios'},$true)
    if (!$invoke) { throw 'Missing scenario engine' }
    $stages=@(foreach($node in $invoke.Body.FindAll({param($n)
        $n -is [CommandAst] -or ($n -is [AssignmentStatementAst] -and $n.Left -is [MemberExpressionAst] -and
            $n.Left.Member.Value -in 'Confidence','Tag','Tier','Savings','ComplianceCost')
    },$true)){
        if ($node -is [CommandAst]) {
            if ($node.GetCommandName()) { $node.GetCommandName() }
            else { $node.CommandElements[0].Extent.Text }
        } else {
            $value=$node.Right.Extent.Text.Trim("'").Trim('"')
            "$($node.Left.Extent.Text)=$value"
        }
    })
    $helpers=Read-ReviewAst "$Root/modules/Helpers.psm1"
    $retags=@(foreach($write in Get-ReviewTagWrite $helpers){
        $owner=$write.Parent
        while ($owner -and $owner -isnot [FunctionDefinitionAst]) { $owner=$owner.Parent }
        if (!$owner) { throw 'Unowned retag' }
        foreach($tag in Get-ReviewLiteralTag $write.Right) { "$($owner.Name)/$tag" }
    })
    $pipelines=[ordered]@{}
    foreach ($name in 'ScenarioEngine','Helpers','AssessmentText','SummaryEngine') {
        $ast=switch ($name) {
            'Helpers' { $helpers }
            'ScenarioEngine' { $engine }
            default { Read-ReviewAst "$Root/modules/$name.psm1" }
        }
        if ($name -eq 'Helpers') {
            # Scope this pin to shared gates and final holds, excluding collection and infrastructure.
            $ast=@($ast.FindAll({param($n)
                $n -is [FunctionDefinitionAst] -and ($n.Name -match '^(Set-Loa.*Hold|Add-Loa.*Note)$' -or
                $n.Name -in 'Get-WinningRecommendation','Complete-LoaPbiPpuAccessReview','Test-WholeAccountRouteBooked',
                    'Test-DisabledForRemoval','Test-AnyFullRemovalClaimed','Test-LoaCaScopeUnresolved')
            },$true))
        }
        $pipelines[$name]=[ordered]@{Guards=Get-ReviewGuards $ast}
    }
    [ordered]@{Producers=$producers;Engine=$stages;Retags=$retags;Pipelines=$pipelines}
}

function Compare-ReviewSourceInventory($Expected,$Actual) {
    foreach ($key in @($Expected.Producers.Keys)+@($Actual.Producers.Keys) | Sort-Object -Unique -CaseSensitive) {
        $before=$Expected.Producers[$key]
        $after=$Actual.Producers[$key]
        if (!$before -or !$after -or $before.Body -cne $after.Body -or $before.Default -cne $after.Default -or $before.Guards -cne $after.Guards -or
            ($before.Assignments -join ',') -cne ($after.Assignments -join ',')) { $key }
    }
    foreach ($name in $Actual.Pipelines.Keys) {
        if ($Expected.Pipelines[$name].Guards -cne $Actual.Pipelines[$name].Guards) { $name }
    }
    foreach ($key in 'Engine','Retags') {
        if (($Expected[$key] -join ',') -cne ($Actual[$key] -join ',')) { $key }
    }
}
