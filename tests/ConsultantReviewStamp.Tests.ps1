BeforeAll {
    . "$PSScriptRoot/ConsultantReview/Fixtures.ps1"
}

Describe 'Customer reports stay with the audit that produced them' {
    It 'captures the <_> review when Excel finishes later and Standard Word crosses midnight' -ForEach 'Secure','Standard' {
        $work=Join-Path $TestDrive $_
        $result=Invoke-ReviewCapture $work -Selector $_ -Eligible -OptIn -LateRender
        $secure=$_ -eq 'Secure'
        $reports=if ($secure) { $result.Reports } else { "$work/product/live" }
        $receipt=if ($secure) { "$($result.Private)/manifest.json" } else { "$work/synthetic.json" }
        $manifest=Get-Content -LiteralPath $receipt -Raw | ConvertFrom-Json -AsHashtable
        $manifest.Stamp | Should -BeExactly '20261223_120000'
        $manifest.Engines.ImportExcelHash | Should -Match '^[A-F0-9]{64}$'
        $manifest.Engines.EPPlusHash | Should -Match '^[A-F0-9]{64}$'
        $kinds=@('LicenseAssessment','OptimizationHeatmap','RemediationPlan')
        if (!$secure) { $kinds+='AssessmentReport','RemediationProposal' }
        foreach ($kind in $kinds) {
            $file=@(Get-ChildItem -LiteralPath $reports -Filter "M365_$($kind)_*" -File)
            $file.Count | Should -Be 1
            $file[0].BaseName | Should -BeExactly "M365_$($kind)_20261223_120000"
            $manifest.Files[$file[0].Name] | Should -BeExactly (Get-FileHash -LiteralPath $file[0].FullName).Hash
        }
    }
}

Describe 'Publication safeguards' {
    BeforeAll {
        $ast=[Management.Automation.Language.Parser]::ParseFile(
            (Join-Path (Split-Path $PSScriptRoot) 'Invoke-M365LOA.ps1'),[ref]$null,[ref]$null)
        $profile=$ast.Find({param($n)
            $n -is [Management.Automation.Language.IfStatementAst] -and
            $n.Clauses[0].Item1.Extent.Text -eq '$OutputProfile -eq ''Secure''' -and
            $n.Clauses[0].Item2.Extent.Text.Contains('Invoke-LoaSecureReports -Context')
        },$true)
        $secure=[scriptblock]::Create($profile.Clauses[0].Item2.Statements.Extent.Text -join [Environment]::NewLine)
        $publish=$profile.ElseClause.Find({param($n)
            $n -is [Management.Automation.Language.ForEachStatementAst] -and
            $n.Extent.Text.Contains('Report destination already exists.')
        },$true)
        $standard=[scriptblock]::Create($publish.Extent.Text)
        $catch=$ast.Find({param($n)
            $n -is [Management.Automation.Language.CatchClauseAst] -and
            $n.Body.Extent.Text.Contains('Private review record unavailable')
        },$true)
        $message=[scriptblock]::Create('try {throw $failure} '+$catch.Extent.Text)
        function Write-Log { param($Message,$Level) $Message }
        function Invoke-LoaSecureReports {}
    }
    BeforeEach {
        $ts='20261223_120000'
        $deliverablesFolder=Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null=New-Item $deliverablesFolder -ItemType Directory
        $secureOutput=@{}
        $deliverableErrors=[Collections.Generic.List[string]]::new()
        $publicationErrors=[Collections.Generic.List[string]]::new()
        $_reportView=@{Facts=@{Run=$ts}}
        $name="M365_LicenseAssessment_$ts.xlsx"
    }
    It 'does not overwrite a Standard report when a later workbook targets an occupied name' {
        $_finalFolder=$deliverablesFolder
        $original=Join-Path $_finalFolder $name
        $source=Join-Path $TestDrive 'M365_LicenseAssessment_20261224_000010.xlsx'
        Set-Content -LiteralPath $original 'first'
        Set-Content -LiteralPath $source 'second'
        $ready=@{LicenseAssessment=$source}
        & $standard
        $publicationErrors.Count | Should -Be 1
        Get-Content -LiteralPath $original | Should -BeExactly first
        Test-Path -LiteralPath $source | Should -BeTrue
    }
    It 'rejects <_> Secure workbooks without choosing a replacement' -ForEach 'missing','duplicate','malformed' {
        if ($_ -eq 'duplicate') {
            Set-Content "$deliverablesFolder/$name" first
            Set-Content "$deliverablesFolder/M365_LicenseAssessment_20261224_000010.xlsx" second
        } elseif ($_ -eq 'malformed') { Set-Content "$deliverablesFolder/M365_LicenseAssessment_wrong.xlsx" other }
        $before=@(Get-ChildItem $deliverablesFolder -File | Sort-Object Name | ForEach-Object { $_.Name+(Get-FileHash $_.FullName).Hash })
        { & $secure } | Should -Throw '*workbook*'
        $after=@(Get-ChildItem $deliverablesFolder -File | Sort-Object Name | ForEach-Object { $_.Name+(Get-FileHash $_.FullName).Hash })
        ($after -join ',') | Should -BeExactly ($before -join ',')
    }
    It 'explains <code> without echoing private exception details' -ForEach @(
        @{code='MissingReport';reason='missing'}
        @{code='DifferentStamp';reason='timestamp'}
        @{code='private-canary';reason='validation'}
    ) {
        $failure=[InvalidOperationException]::new('private-canary')
        $failure.Data['ReviewFailure']=$code
        $reviewFailure=$null
        $lines=@(& $message 6>&1)
        $lines.Count | Should -Be 2
        foreach ($line in $lines) {
            "$line" | Should -Match $reason
            "$line" | Should -Not -Match 'private-canary'
        }
    }
}
