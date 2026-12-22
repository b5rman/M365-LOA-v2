# Preserve duplicate occurrences. Git supplies the reviewed source for the frozen arm.
function Get-B1Inventory($Tree) {
    $fields='CaPolicies|RiskPolicies|MatchedScoped(Ca|Risk)Policy|CaScopeEvidence|CaDataLoaded|Get-LoaCaEvidenceView'
    $operands='inCaScope025|addCa025|caPrecaution025|caNiClause040|needsP1|caScopeOpen050|rescueCaInScope|riskCaAlreadyNeedsP2|_hasCaGap|_hasCaRoomsOnly|hasCA|wholeViewCaLeg125|lsaNeedsP1|entraFeatureDataAvailable|kioskNeedsP1|inCaScope|addCa|riskCaUnmeasured'
    $records=foreach ($file in Get-ChildItem -LiteralPath $Tree -Recurse -File -Include '*.ps1','*.psm1') {
        $relative=[IO.Path]::GetRelativePath($Tree,$file.FullName).Replace('\','/')
        if ((Get-Content $file.FullName -Raw) -notmatch $fields) { continue }
        $tokens=$errors=$null
        $ast=[Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errors)
        if ($errors) { throw "Cannot inventory $relative" }
        $matchesFound=$ast.FindAll({
            param($node)
            ($node -is [Management.Automation.Language.PropertyMemberAst] -and $node.Name -match $fields) -or
            ($node -is [Management.Automation.Language.StringConstantExpressionAst] -and $node.Value -match $fields) -or
            ($node -is [Management.Automation.Language.VariableExpressionAst] -and $node.VariablePath.UserPath -match "^($fields|$operands)$")
        },$true)
        foreach ($node in $matchesFound) {
            $expression=$node
            while ($expression -isnot [Management.Automation.Language.PropertyMemberAst] -and $expression.Parent -and $expression -isnot [Management.Automation.Language.StatementAst]) {
                $expression=$expression.Parent
            }
            if ($expression.Parent -is [Management.Automation.Language.AssignmentStatementAst]) { $expression=$expression.Parent }
            $command=if ($relative.StartsWith('scenarios/')) { 'Evaluate' } else { 'script' }
            for ($p=$node.Parent; $p; $p=$p.Parent) {
                if ($p -is [Management.Automation.Language.FunctionDefinitionAst]) { $command=$p.Name; break }
            }
            $text=$expression.Extent.Text -replace '\s+',' '
            "$relative|$command|$($node.Extent.Text)|$text"
        }
    }
    $records | Sort-Object -CaseSensitive
}
