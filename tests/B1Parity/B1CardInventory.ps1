# Every token occurrence counts, including quoted keys, interpolations and nested guards.
# A command hash covers the ordered normalized statements, so source drift has to be reviewed.
function Get-B1CardInventory($Root) {
    $legacy='^(CaPolicies|RiskPolicies|MatchedScoped(Ca|Risk)Policy)$'
    $view='^(CaScopeEvidence|Get-LoaCaEvidenceView)$'
    $relevant='CaPolicies|RiskPolicies|MatchedScoped(Ca|Risk)Policy|CaScopeEvidence|CaDataLoaded|Get-LoaCaEvidenceView'
    $financial='^(inCaScope025|addCa025|caPrecaution025|netMeasured025|netPrecaution025|compAddon025|openInclusion025|p1Price025|remaining025|nhSavingsAnnual|deviceScope|caCount|riskCount|caNiClause040|needsP1|caScopeOpen050|rescueCaInScope|riskCaAlreadyNeedsP2|_hasCaGap|_hasCaRoomsOnly|hasCA|wholeViewCaLeg125|lsaNeedsP1|entraFeatureDataAvailable|kioskNeedsP1|inCaScope|addCa|riskCaUnmeasured|caScopeOpen260|netAnnualSave)$'
    $files=@(Get-ChildItem -LiteralPath $Root -File)
    foreach ($folder in 'modules','scenarios','postprocess','tools','App registration','packaging','report') {
        $path=Join-Path $Root $folder
        if (Test-Path -LiteralPath $path) { $files+=Get-ChildItem -LiteralPath $path -File -Recurse }
    }
    foreach ($file in $files) {
        if ($file.Extension -notin '.ps1','.psm1') { continue }
        $relative=[IO.Path]::GetRelativePath($Root,$file.FullName).Replace('\','/')
        $scenario=$relative.StartsWith('scenarios/')
        if (!$scenario -and (Get-Content -LiteralPath $file.FullName -Raw) -notmatch $relevant) { continue }
        $tokens=$errors=$null
        $ast=[Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errors)
        if ($errors) { throw "Cannot parse $relative" }
        $nodes=$ast.FindAll({
            param($node)
            ($node -is [Management.Automation.Language.PropertyMemberAst] -and $node.Name -match $relevant) -or
            ($node -is [Management.Automation.Language.StringConstantExpressionAst] -and $node.Value -match $relevant) -or
            ($node -is [Management.Automation.Language.VariableExpressionAst] -and ($node.VariablePath.UserPath -match $relevant -or
                ($scenario -and $node.VariablePath.UserPath -match $financial))) -or
            ($node -is [Management.Automation.Language.MemberExpressionAst] -and $node.Member -isnot [Management.Automation.Language.StringConstantExpressionAst] -and
                $node.Expression.Extent.Text -match '^\$(ctx|context|usercontext|seat\.ctx)$')
        },$true)
        foreach ($node in $nodes) {
            $cmd=if ($scenario) { 'Evaluate' } else { 'script' }
            $name=$node.Extent.Text.Trim([char[]]@('$',"'",'"'))
            $purpose=if ($name -match $legacy) { 'legacy' } elseif ($name -match $view) { 'evidence' }
                elseif ($name -match $financial) { 'operand' } elseif ($node -is [Management.Automation.Language.MemberExpressionAst]) { 'adapter' }
                else { 'collection' }
            $statement=$node
            $kind='read'
            if ($node -is [Management.Automation.Language.PropertyMemberAst]) { $kind='definition' }
            for ($p=$node.Parent;$p;$p=$p.Parent) {
                if ($p -is [Management.Automation.Language.FunctionDefinitionAst]) { $cmd=$p.Name;break }
                if ($p -is [Management.Automation.Language.AssignmentStatementAst]) {
                    if ($node.Extent.EndOffset -le $p.Left.Extent.EndOffset) { $kind='write' }
                    $statement=$p
                    break
                }
                if ($p -is [Management.Automation.Language.StatementBlockAst] -or $p -is [Management.Automation.Language.NamedBlockAst]) { break }
                if ($p -is [Management.Automation.Language.IfStatementAst]) { break }
                $statement=$p
            }
            for ($p=$node.Parent;$p;$p=$p.Parent) {
                if ($p -is [Management.Automation.Language.FunctionDefinitionAst]) { $cmd=$p.Name;break }
            }
            $norm=$statement.Extent.Text -replace '\s+',' '
            [pscustomobject]@{Group="$relative|$cmd|$purpose|$kind";Line="$name|$norm"}
        }
    }
}

function Get-B1CardPin($Records) {
    foreach ($g in ($Records | Group-Object Group | Sort-Object Name)) {
        $bytes=[Text.Encoding]::UTF8.GetBytes(($g.Group.Line -join "`n"))
        $hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
        "$($g.Name)|$($g.Count)|$hash"
    }
}
