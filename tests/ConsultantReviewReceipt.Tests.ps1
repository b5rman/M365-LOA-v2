BeforeAll {
    $project=Split-Path $PSScriptRoot
    $helpers="$project/tests/ConsultantReview"
    . "$helpers/Fixtures.ps1"
    . "$helpers/WorkbookFixture.ps1"
    . "$helpers/Isolated.ps1"
    . "$helpers/ReportReader.ps1"
    Import-Module ImportExcel -RequiredVersion 7.8.10 -ErrorAction Stop
    $oldNode=$env:NODE_PATH
    $env:NODE_PATH=& node -p "require('path').dirname(require('path').dirname(require('path').dirname(require.resolve('docx'))))"
    if ($LASTEXITCODE -or !(Test-Path "$env:NODE_PATH/docx/package.json")) {throw 'Expected docx'}
    function Invoke-ReceiptCheck([string]$Expected,[switch]$Preview) {
        if ($profileName -eq 'Standard') {
            $extra=@(if($Preview){'-ValidateReviewOnly'})
            $log=& "$PSHOME/pwsh.exe" -NoProfile -File "$tree/Invoke-LOAReportRegeneration.ps1" -SourceFolder "$tree/live" -RunStamp $v.Stamp -ConsultantReviewFolder $folder -Destination $target @extra 2>&1
            $LASTEXITCODE|Should -Be $(switch ($Expected) {Failed {1} Reconcile {2} default {0}}) -Because ($log -join ' ')
            ($log -join ' ')|Should -Match "Review $Expected\."
        } else {
            $result=Invoke-IsolatedPlanReview $tree {
                param($path,$dest,$check)
                $prior=$env:LOA_RUNTIME_HOST
                try {
                    # Adapt the host calls to synthetic files. All decision and renderer code is real.
                    $global:LoaMemoryRoot=$root
                    $global:LoaMemoryModuleRoot="$root/modules"
                    $global:LoaMemoryPostprocessRoot="$root/postprocess"
                    $global:TestInventory=& $review {param($src) Get-LoaReviewInput $src} $root
                    function global:Get-LoaMemoryInventory { $global:TestInventory }
                    function global:Get-LoaMemoryReviewCapability { 1 }
                    function global:Import-LoaMemoryModule($Name) { Import-Module "$global:LoaMemoryRoot/$Name" -Global -DisableNameChecking -ErrorAction Stop }
                    function global:Test-LoaMemoryFile($Name) { Test-Path "$global:LoaMemoryRoot/$Name" -PathType Leaf }
                    function global:Get-LoaMemoryScript($Name) { (Get-Command "$global:LoaMemoryRoot/$Name" -CommandType ExternalScript).ScriptBlock }
                    foreach ($mod in 'Helpers','TagDisplay','AssessmentText','RemediationText','RemediationEngine','ExcelWriter','ReportSnapshot','SecureReports','ReportReproduce') {
                        Import-LoaMemoryModule "modules/$mod.psm1"
                    }
                    $env:LOA_RUNTIME_HOST='MemoryV1'
                    if ($check) { Invoke-LoaConsultantReview Validate $path }
                    else { Invoke-LoaConsultantReview Apply $path -Destination $dest }
                } finally { $env:LOA_RUNTIME_HOST=$prior }
            } @{path=$folder;dest=$target;check=[bool]$Preview}
            $result.Outcome|Should -BeExactly $Expected
            $result.ExitCode|Should -Be $(switch ($Expected) {Failed {1} Reconcile {2} default {0}})
        }
    }
}
AfterAll { $env:NODE_PATH=$oldNode }
Describe 'Original package required for a changed SharePoint submission in <_>' -ForEach @('Standard','Secure') {
    BeforeAll { $profileName=$_ }
    It 'rejects the changed renderer and publishes with the original renderer and <reviewCode> review module' -ForEach @(
        @{reviewCode='original'}
        @{reviewCode='current'}
    ) {
        $work=Join-Path $TestDrive "$profileName-$reviewCode"
        $tree="$work/product"
        $target="$work/publication"
        $v=Invoke-ReviewCapture -Workspace $work -Reference '5de6954eff4d24d4d34593d2b3fbe0d9021920af' -Selector $profileName -OptIn -Eligible -NoticeCase Neither -Individual Pair
        $v.Rules|Should -BeExactly @('PhoneRoute','Plan2Need')
        $folder=$v.Private
        $book="$folder/ConsultantReview.xlsx"
        $manifest=Get-Content "$folder/manifest.json" -Raw|ConvertFrom-Json -AsHashtable -Depth 60 -DateKind String
        $name='modules/AssessmentText.psm1'
        $other='modules/ConsultantReview.psm1'
        $manifest.Code[$name]|Should -BeExactly (Get-FileHash "$tree/$name").Hash
        $originalHash=(Get-FileHash "$tree/$other").Hash
        $currentHash=(Get-FileHash "$project/$other").Hash
        $currentHash|Should -Not -BeExactly $originalHash
        $backup=@{}
        foreach ($file in $name,$other) { $backup[$file]=[IO.File]::ReadAllBytes("$tree/$file") }
        $originals=@(Get-ChildItem "$folder/archive",$v.Reports -File -Recurse|Get-FileHash)
        $originals.Count|Should -BeGreaterThan 5
        foreach ($outcome in 'Reconcile','Validated') {
            Edit-WitnessBook $book {param($sheet)
                Set-WitnessAnswer $sheet 4 No
                $sheet.Cells['G4'].Value='2026-12-23'
                if ($outcome -eq 'Reconcile') { $sheet.Cells['L4'].Value='Disputes assessment or could affect the action or amount' }
            }
            Invoke-ReceiptCheck $outcome -Preview
            $before=@(Get-ChildItem $folder -File -Recurse|Get-FileHash)
            $errorsBefore=@(Get-ChildItem $folder -Filter 'failure-*.json' -File)
            try {
                # The review module alone is exempt. Preview must keep the original outcome
                # and the historic answer wording even when this module alone is newer.
                Copy-Item -LiteralPath "$project/$other" -Destination "$tree/$other"
                (Get-FileHash "$tree/$other").Hash|Should -BeExactly $currentHash
                (Get-FileHash "$tree/$name").Hash|Should -BeExactly $manifest.Code[$name]
                Invoke-ReceiptCheck $outcome -Preview
                if ($outcome -eq 'Validated') {
                    $pilot=$v.Rendered.'OptimizationHeatmap.USERS'[7]
                    $clause='No SharePoint file activity was recorded in 90 days. A smaller plan depends on whether SharePoint Plan 2 features are needed.'
                    $pilot.AssessmentSummary.EndsWith($clause,[StringComparison]::Ordinal)|Should -BeTrue
                    $legacy=Invoke-IsolatedPlanReview $tree {
                        param($summary,$detail,$finding)
                        & $review {
                            param($s,$d,$f)
                            Format-ReviewClause $f No $s
                            Format-ReviewClause $f No $d -Detail
                        } $summary $detail $finding
                    } @{summary=$clause;detail=($pilot.AssessmentDetails -split ' \| ')[1];finding=$manifest.Accounts[7].Findings[1]}
                    $answer='The consultant confirmed that SharePoint Plan 2 features are no longer needed.'
                    $tail='SharePoint activity could not be verified. A smaller plan still depends on other requirements.'
                    $legacy|Should -BeExactly @("$answer $tail","For review — $answer Holds Office 365 E1 which includes SharePoint Plan 2. $tail")
                }
                # The pair, unlike the module alone, changes the renderer.
                foreach ($file in $name,$other) { Copy-Item -LiteralPath "$project/$file" -Destination "$tree/$file" }
                (Get-FileHash "$tree/$name").Hash|Should -Not -BeExactly $manifest.Code[$name]
                Invoke-ReceiptCheck Failed -Preview
                $afterPreview=@(Get-ChildItem $folder -File -Recurse|Get-FileHash)
                $afterPreview.Path|Should -BeExactly $before.Path
                $afterPreview.Hash|Should -BeExactly $before.Hash
                Test-Path $target|Should -BeFalse
                Invoke-ReceiptCheck Failed
                $errorsAfter=@(Get-ChildItem $folder -Filter 'failure-*.json' -File|Where-Object {$_.FullName -notin $errorsBefore.FullName})
                $errorsAfter.Count|Should -Be 1
                $failure=Get-Content $errorsAfter[0].FullName -Raw|ConvertFrom-Json
                $failure.Detail|Should -BeExactly 'Report input mismatch. Restore the original renderer and catalog.'
                $failure.Phase|Should -BeExactly 'Validation'
                foreach($blocked in 'disputes','head.json','pending.json','accepted-*') { Test-Path "$folder/$blocked"|Should -BeFalse }
                Test-Path $target|Should -BeFalse
                foreach ($entry in $before) { (Get-FileHash -LiteralPath $entry.Path).Hash|Should -BeExactly $entry.Hash }
            } finally { foreach ($file in $name,$other) { [IO.File]::WriteAllBytes("$tree/$file",$backup[$file]) } }
        }
        if ($reviewCode -eq 'current') { Copy-Item -LiteralPath "$project/$other" -Destination "$tree/$other" }
        (Get-FileHash "$tree/$other").Hash|Should -BeExactly $(if($reviewCode -eq 'current'){$currentHash}else{$originalHash})
        (Get-FileHash "$tree/$name").Hash|Should -BeExactly $manifest.Code[$name]
        Invoke-ReceiptCheck Published
        $files=@(Get-ChildItem $target -Filter 'M365_*' -Recurse -File|Get-FileHash)
        $files.Count|Should -Be $(if ($profileName -eq 'Standard'){5}else{3})
        $published=Read-ReviewReports (Split-Path -LiteralPath $files[0].Path) -Secure:($profileName -eq 'Secure')
        $user=$published.'OptimizationHeatmap.USERS'[7]
        $user.AssessmentSummary|Should -BeExactly $pilot.AssessmentSummary.Replace($clause,$legacy[0])
        $user.AssessmentDetails|Should -BeExactly (($pilot.AssessmentDetails -split ' \| ')[0]+' | '+$legacy[1])
        $published.'RemediationPlan.REMPLAN'.Totals.SavingsEUR|Should -Be 476.16
        $published.'RemediationPlan.REMPLAN'.Totals.ComplianceCostEUR|Should -Be 486.6
        $head=(Get-FileHash "$folder/head.json").Hash
        Invoke-ReceiptCheck Unchanged
        (Get-FileHash "$folder/head.json").Hash|Should -BeExactly $head
        $again=@(Get-ChildItem $target -Filter 'M365_*' -Recurse -File|Get-FileHash)
        $again.Path|Should -BeExactly $files.Path
        $again.Hash|Should -BeExactly $files.Hash
        foreach ($entry in $originals) { (Get-FileHash -LiteralPath $entry.Path).Hash|Should -BeExactly $entry.Hash }
    }
}
