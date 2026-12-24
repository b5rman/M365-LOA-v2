# Every token occurrence counts, including quoted keys, interpolations and nested guards.
# A command hash covers the ordered normalized statements, so source drift has to be reviewed.
function Get-B1CardInventory($Root) {
    $legacy='^(CaPolicies|RiskPolicies|MatchedScoped(Ca|Risk)Policy)$'
    $view='^(CaScopeEvidence|Get-LoaCaEvidenceView)$'
    $scope='^(Get-LoaCaPrecautionCause|Test-LoaCaScopeUnresolved|MissingDataSources(Str)?|EntraCA\w*|EntraRiskCARoles)$'
    $guest='^(guestCaCause125|guestCaMeasured|guestMayNeedP1125|guestReserve125|guestSupplierKeys125|guestProtected025|guestRetained125|guestResidualReserve125|guestP1Price125|wholeWithP1125|leftWithP1125|newWhole125|newLeft125|guestKeepRoute125|guestDependencies125|guestPaidStack125|guestP1SupplierSkus125|guestPossibleP1Suppliers125|guestOff125|guestEffSet125|_sP1|_liveP[12]|_off|guestWholeSuppliesP1125|residualSuppliesP1125|guestCaNeedsReplacement125|b2bGuestsCovered|guestRemovalClaimed125)$'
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
        # Track the exact shared classifier and the two participating producers.
        # Include every call site, even from a new scenario with no legacy read.
        $extra=$ast.FindAll({
            param($node)
            if ($node -is [Management.Automation.Language.VariableExpressionAst]) {
                return ($relative -like 'scenarios/125-*' -and $node.VariablePath.UserPath -match $guest) -or
                       ($relative -like 'scenarios/025-*' -and $node.VariablePath.UserPath -match '^(caCause025|caLoaded025)$')
            }
            if ($node -isnot [Management.Automation.Language.StringConstantExpressionAst] -or $node.Value -notmatch $scope) { return $false }
            if ($scenario) { return $node.Value -eq 'Get-LoaCaPrecautionCause' -or $relative -match '^scenarios/(025|125)-' }
            if ($relative -ne 'modules/Helpers.psm1') { return $false }
            for ($p=$node.Parent;$p;$p=$p.Parent) {
                if ($p -is [Management.Automation.Language.FunctionDefinitionAst]) { return $p.Name -eq 'Get-LoaCaPrecautionCause' }
            }
            return $false
        },$true)
        # Both sets contribute to the same operand pin. Keep their relative order.
        $ordered=(@($nodes)+@($extra)) | Sort-Object { $_.Extent.StartOffset } -Stable
        foreach ($node in $ordered) {
            $cmd=if ($scenario) { 'Evaluate' } else { 'script' }
            $name=$node.Extent.Text.Trim([char[]]@('$',"'",'"'))
            $purpose=if ($name -match $legacy) { 'legacy' } elseif ($name -match $view) { 'evidence' }
                elseif ($name -match $scope) { 'scope' }
                elseif ($name -match $guest -or $name -match '^(caCause025|caLoaded025)$') { 'operand' }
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
            # A marker inside @() would otherwise stop at the array, hiding
            # the distinction between the two legitimate email checks and CA.
            if ($purpose -eq 'scope' -and $name -eq 'MissingDataSources') {
                for ($p=$node.Parent;$p;$p=$p.Parent) {
                    if ($p -is [Management.Automation.Language.BinaryExpressionAst]) { $statement=$p;break }
                    if ($p -is [Management.Automation.Language.AssignmentStatementAst]) { break }
                }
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
