BeforeAll {
    . "$PSScriptRoot/B1Parity/B1CardInventory.ps1"
    $script:records=@(Get-B1CardInventory (Split-Path $PSScriptRoot))
}
Describe 'C4 Conditional Access reader contract' {
    It 'confines the supplier census to discovery and dependency pricing' {
        $file=Join-Path $PSScriptRoot '../scenarios/125-GuestReview.ps1'
        $ast=[Management.Automation.Language.Parser]::ParseFile((Resolve-Path $file),[ref]$null,[ref]$null)
        $gates=@($ast.FindAll({
            param($node)
            $node -is [Management.Automation.Language.IfStatementAst] -and
                $node.Clauses[0].Item1.Extent.Text -in @(
                    '$hasCA -or $hasMDO -or $hasMailbox -or $guestMayNeedP1125',
                    '$guestDependencies125 -or $guestReserve125',
                    '$guestDependencies125 -or ($guestReserve125 -and -not $guestKeepRoute125)'
                )
        },$true))
        $gates.Count | Should -Be 3
        # Exactly one renderer owns each card, including a retained Tier 1.
        $gates[2].ElseClause | Should -Not -BeNullOrEmpty
        $blocks=@($gates | ForEach-Object { $_.Clauses[0].Item2.Extent })
        $uses=@($ast.FindAll({
            param($node)
            $node -is [Management.Automation.Language.VariableExpressionAst] -and
                $node.VariablePath.UserPath -match '^guest(P1SupplierSkus|PossibleP1Suppliers|EffSet|SkuData|SiRows|Off|PaidStack|MdoSupplierSkus|ArchiveSupplierSkus)125$'
        },$true))
        $uses.Count | Should -BeGreaterThan 10
        foreach ($use in $uses) {
            $allowed=@($blocks | Where-Object {
                $use.Extent.StartOffset -gt $_.StartOffset -and $use.Extent.EndOffset -lt $_.EndOffset
            })
            $allowed.Count | Should -Be 1 -Because $use.Extent.Text
        }
    }
    It 'detects moving a guest operand across a financial operand' {
        $folder=New-Item -ItemType Directory -Path "$TestDrive/scenarios"
        $path=Join-Path $folder.FullName '125-Order.ps1'
        $first='$a=$guestReserve125'
        $second='$b=$hasCA'
        Set-Content -LiteralPath $path -Value @($first,$second)
        $before=@(Get-B1CardPin @(Get-B1CardInventory $TestDrive))
        Set-Content -LiteralPath $path -Value @($second,$first)
        $after=@(Get-B1CardPin @(Get-B1CardInventory $TestDrive))
        $before.Count | Should -Be 1
        $after.Count | Should -Be 1
        $before[0] | Should -Match '\|operand\|read\|2\|'
        $after[0] | Should -Not -BeExactly $before[0]
    }
    It 'pins legacy, mapped and downstream reads and writes by command' {
        $pins=Get-Content "$PSScriptRoot/B1Parity/B1CardInventory.txt"
        $actual=@(Get-B1CardPin $records)
        $diff=@(Compare-Object $pins $actual -CaseSensitive)
        if ($diff) {
            $changed=@($diff | ForEach-Object { $_.InputObject -replace '\|\d+\|[A-F0-9]+$','' })
            $records | Where-Object Group -in $changed | Format-List | Out-String | Write-Host
        }
        $diff | Should -BeNullOrEmpty
        @($records | Where-Object Group -like 'scenarios/*' | ForEach-Object { $_.Group.Split('|')[0] } | Sort-Object -Unique).Count | Should -Be 19
    }
    It 'reads only the exact general array token through the shared classifier' {
        $source=@($records | Where-Object { $_.Group -like 'modules/Helpers.psm1|Get-LoaCaPrecautionCause|scope|read' -and $_.Line.StartsWith('MissingDataSources|') })
        $source.Count | Should -Be 1
        $source[0].Line | Should -Match ([regex]::Escape('$Ctx.MissingDataSources -contains ''EntraCAGeneral'''))
        $source[0].Line | Should -Not -Match 'MissingDataSourcesStr|CaScopeEvidence|Get-LoaCaEvidenceView|\.Note'
    }
    It 'has exactly two scenario callers and no independent marker or load checks on either card' {
        $calls=@($records | Where-Object { $_.Group -like 'scenarios/*' -and $_.Line.StartsWith('Get-LoaCaPrecautionCause|') })
        @($calls.Group | Sort-Object) | Should -BeExactly @(
            'scenarios/025-NonHumanPremium.ps1|Evaluate|scope|read'
            'scenarios/125-GuestReview.ps1|Evaluate|scope|read'
        )
        @($records | Where-Object {
            $_.Group -match '^scenarios/(025|125)-' -and $_.Line -match '^(MissingDataSources(Str)?|CaDataLoaded|EntraCA\w*|Test-LoaCaScopeUnresolved)\|' -and
                $_.Line -notmatch "^MissingDataSources\|.*'EmailActivity'"
        }) | Should -BeNullOrEmpty
    }
    It 'keeps the measured predicates separate from the provisional cost on both routes' {
        $writes=@($records | Where-Object Group -like 'scenarios/125-*|operand|write')
        foreach ($name in 'guestMayNeedP1125','guestWholeSuppliesP1125','residualSuppliesP1125','guestCaNeedsReplacement125','wholeViewCaLeg125','hasCA') {
            @($writes | Where-Object Line -like "$name|*").Count | Should -Be 1
        }
        ($writes | Where-Object Line -like 'hasCA|*').Line | Should -Match 'MatchedScopedCaPolicy.+CaPolicies'
        ($writes | Where-Object Line -like 'guestWholeSuppliesP1125|*').Line | Should -Match 'guestP1SupplierSkus125.Count'
        ($writes | Where-Object Line -like 'guestResidualReserve125|*').Line | Should -Match 'guestProtected025.+guestSupplierKeys125.+guestClaimedSkus'
        ($writes | Where-Object Line -like 'guestKeepRoute125|*').Line -join ' ' | Should -Match 'Inclusion.+guestProtected025.+guestP1Price125'
        ($writes | Where-Object Line -like 'residualSuppliesP1125|*').Line | Should -Match 'guestP1SupplierSkus125.+replacedPaidSkus125'
        ($writes | Where-Object Line -like 'wholeViewCaLeg125|*').Line | Should -Match '\$hasCA -and -not \$b2bGuestsCovered -and \$guestWholeSuppliesP1125'
        ($records | Where-Object Line -like 'guestCaNeedsReplacement125|*' | Where-Object Group -like '*|operand|read').Line |
            Should -Match '\$hasCA -and -not \$b2bGuestsCovered -and \$guestCaNeedsReplacement125'
    }
}
