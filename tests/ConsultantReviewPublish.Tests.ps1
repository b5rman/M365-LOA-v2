BeforeAll {
    Import-Module ImportExcel -RequiredVersion 7.8.10
    Import-Module "$PSScriptRoot/../modules/ConsultantReview.psm1" -DisableNameChecking -Force
    Import-Module "$PSScriptRoot/../modules/ConsultantReviewWorkbook.psm1" -Force
    . "$PSScriptRoot/ConsultantReview/WorkbookFixture.ps1"
    . "$PSScriptRoot/ConsultantReview/DisplayFixture.ps1"
}
Describe 'R6 acceptance boundary' {
    BeforeEach {
        $case=New-DisplayArchive $TestDrive
        $target=Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $run=$case.Binding
        $book=$case.Path
        Edit-WitnessBook $book {param($q) Set-WitnessAnswer $q 4 'No'}
    }
    It 'excludes another writer without changing the last set' {
        $s=[IO.File]::Open("$($run.Folder)/apply.lock",'OpenOrCreate','ReadWrite','None')
        try {
            {Invoke-LoaReviewApply $run $target $case.Run.Stamp {} }|Should -Throw '*locked*'
        }finally{$s.Dispose()}
        Test-Path $target|Should -BeFalse
    }
    It 'does not promote a changed archive' {
        Add-Content "$($run.Archive)/M365_LicenseOptimization_$($case.Run.Stamp).csv" 'changed'
        {Invoke-LoaReviewApply $run $target $case.Run.Stamp {} }|Should -Throw '*archive*'
        Test-Path $target|Should -BeFalse
    }
    It 'rejects a one cent change with unchanged display units' {
        { & (Get-Module ConsultantReview) { Assert-ReviewEqual @{Spend=2.21} @{Spend=2.22} } }|Should -Throw '*mismatch*'
    }
    It 'rejects a junction in a substituted destination' {
        $link=New-Item $target -ItemType Junction -Target $run.Archive
        try {
            { & (Get-Module ConsultantReview) {param($p) Assert-ReviewLocalPath $p} $target }|Should -Throw
        } finally { [IO.Directory]::Delete($link.FullName) }
    }
}
Describe 'Standard review from a real synthetic audit' {
    BeforeAll {
        . "$PSScriptRoot/ConsultantReview/Fixtures.ps1"
        $where="$TestDrive/apply"
        $null=Invoke-ReviewCapture $where -OptIn -Eligible
        $tree="$where/product"
        $entry="$tree/Invoke-LOAReportRegeneration.ps1"
        $m=Get-Content "$where/synthetic.json" -Raw|ConvertFrom-Json -AsHashtable -DateKind String -Depth 40
        $private=Join-Path $TestDrive $m.RunKey
        $public=Join-Path $TestDrive 'published'
        & (Get-Module ConsultantReview) {param($p) New-LoaPrivateDirectory $p} $private
        $null=New-Item "$private/archive" -ItemType Directory
        # Keep the original two-question publication and recovery lifecycle as a legacy compatibility check.
        $current=Get-LoaReviewQuestions $m
        $current.Questions.Count|Should -Be 1
        $current.Questions[0].Rule|Should -BeExactly Plan2Need
        $m.Remove('QueueVersion')
        $legacy=Get-LoaReviewQuestions $m
        $legacy.Questions.Count|Should -Be 2
        $legacy.Questions[1].QuestionKey|Should -BeExactly $current.Questions[0].QuestionKey
        $m|ConvertTo-Json -Depth 40 -Compress|Set-Content "$private/manifest.json"
        [IO.File]::WriteAllText("$private/manifest.sha256",(Get-FileHash "$private/manifest.json").Hash)
        foreach ($name in $m.Files.Keys) {
            if ($m.Files[$name]) { Copy-Item "$tree/live/$name" "$private/archive/$name" }
        }
        $binding=@{Folder=$private;Archive=(Get-Item "$tree/live").FullName;RunKey=$m.RunKey}
        $path=Export-LoaReviewWorkbook $binding 0
        $node=& node -p "require('path').dirname(require('path').dirname(require('path').dirname(require.resolve('docx'))))"
        function Invoke-Submission([string[]]$Options,[int]$Exit=0) {
            $saved=$env:NODE_PATH
            try {
                $env:NODE_PATH=$node
                $output=& "$PSHOME/pwsh.exe" -NoProfile -File $entry -SourceFolder $binding.Archive -RunStamp $m.Stamp -ConsultantReviewFolder $private -Destination $public @Options 2>&1
                $LASTEXITCODE|Should -Be $Exit -Because ($output -join ' ')
                ($output -join ' ')|Should -Not -Match 'private-canary|manifest.json|\.psm1|fixture.invalid'
                $output -join ' '
            } finally { $env:NODE_PATH=$saved }
        }
        function Set-TestDecision {
            Edit-WitnessBook $path {param($q)
                Set-WitnessAnswer $q 4 'No'
                $q.Cells[4,7].Value='2026-12-23'
                $q.Cells[4,11].Value='private-canary'
            }
        }
    }
    AfterAll {
        # The lifecycle test loads two modules from the product copy. Left loaded beside the repository's own, they
        # stop every later test file of the same run that names TagDisplay or ReportSnapshot in a mock or module scope.
        $copy=[IO.Path]::GetFullPath($tree)
        Get-Module TagDisplay,ReportSnapshot |
            Where-Object { [IO.Path]::GetFullPath($_.Path).StartsWith($copy,[StringComparison]::OrdinalIgnoreCase) } |
            Remove-Module -Force
    }
    It 'accepts only the reviewed Standard upgrade for <_> source evidence' -ForEach 'LF','CRLF','missing','unknown' {
        $variant=$_
        $copy=Get-Content "$private/manifest.json" -Raw|ConvertFrom-Json -AsHashtable
        $name='Invoke-LOAReportRegeneration.ps1'
        $apply={
            $saved=$env:NODE_PATH
            try {
                $env:NODE_PATH=$node
                & (Get-Module ConsultantReview) {param($src,$receipt) Get-ReviewEnvironment $src $receipt} $tree $copy
            } finally { $env:NODE_PATH=$saved }
        }
        switch($variant) {
            LF { $copy.Templates[$name]='9A9151027343DABA1BA62D6E093CBF93DBA12CD0F8AADDEBB54C47380A88AB5F' }
            CRLF { $copy.Templates[$name]='50A852A019A695215A9DD7131434FA0C138ACA608A70231075323DD08F1EBDCF' }
            missing { $copy.Templates.Remove($name) }
            unknown { $copy.Templates[$name]='F'*64 }
        }
        if (!$copy.Templates[$name] -or $copy.Templates[$name] -eq ('F'*64)) {
            $apply|Should -Throw '*Changed report inputs*'
        } else {
            # New renderers must fail closed even for known older receipts.
            $apply|Should -Throw '*Changed report inputs*'
            # Exercise the historical exception only on its pinned destination renderer.
            $bytes=[IO.File]::ReadAllBytes($entry)
            try {
                $historic=Join-Path $TestDrive "historic-$variant"
                git -C "$PSScriptRoot/.." archive --format=zip -o "$historic.zip" de739f3cb7f3c8bdf3fc9c3cce2012cd6b6f96e2 -- $name
                $LASTEXITCODE|Should -Be 0
                $separator=if ($variant -eq 'LF') { "`n" } else { "`r`n" }
                [IO.Compression.ZipFile]::ExtractToDirectory("$historic.zip",$historic)
                # Round-trip all bytes, including any terminal newline, independently of console encoding.
                $source=[IO.File]::ReadAllText("$historic/$name",[Text.UTF8Encoding]::new($false,$true))
                [IO.File]::WriteAllText($entry,$source.ReplaceLineEndings($separator))
                $pinned=if ($variant -eq 'LF') {'8C073F6D35A407C0BE82271AB4E95E72432AD926AB45126821CD110069532252'}
                    else {'E1EFB44E30B97267C1A85492A4A1ACACCBBB913BB68BCB701BEC7E9ED3620EE4'}
                (Get-FileHash $entry).Hash|Should -BeExactly $pinned
                (& $apply).Inputs[$name]|Should -BeExactly (Get-FileHash $entry).Hash
                Add-Content -LiteralPath $entry -Value '# unreviewed replacement'
                $apply|Should -Throw '*Changed report inputs*'
            } finally { [IO.File]::WriteAllBytes($entry,$bytes) }
        }
    }
    It 'replays the submission lifecycle from pending through recovery, reversal and dispute' {
        # Leave pending and mismatched profiles unpublished.
        Invoke-Submission @('-OutputProfile','Secure') 1|Should -Match 'failed'
        Invoke-Submission @('-Mode','Reassess') 1|Should -Match 'failed'
        Invoke-Submission @('-WordStyle','Current') 1|Should -Match 'failed'
        Invoke-Submission|Should -Match 'Unchanged. Revision 0'
        Test-Path $public|Should -BeFalse
        Test-Path "$private/head.json"|Should -BeFalse

        # Verify the workflow validates without writes and preserves a real conflict as a private hold.
        Edit-WitnessBook $path {param($q)
            Set-WitnessAnswer $q 3 'No'
            $q.Cells[3,7].Value='2026-12-23'
        }
        Invoke-Submission @('-ValidateReviewOnly') 2|Should -Match 'Reconcile'
        Test-Path "$private/disputes"|Should -BeFalse
        # A failed environment check must precede any durable dispute.
        $catalog="$tree/data/M365SkuPricing.csv"
        $original=[IO.File]::ReadAllBytes($catalog)
        try {
            Add-Content $catalog 'incompatible'
            Invoke-Submission @() 1|Should -Match 'failed'
            Test-Path "$private/disputes"|Should -BeFalse
        } finally { [IO.File]::WriteAllBytes($catalog,$original) }
        $entryBytes=[IO.File]::ReadAllBytes($entry)
        try {
            $code=[IO.File]::ReadAllText($entry)
            $changed=$code.Replace('$projection=@{}','throw "Unexpected renderer"; $projection=@{}')
            $changed|Should -Not -BeExactly $code
            [IO.File]::WriteAllText($entry,$changed)
            Invoke-Submission @() 1|Should -Match 'failed'
            Test-Path "$private/disputes"|Should -BeFalse
            Test-Path $public|Should -BeFalse
        } finally { [IO.File]::WriteAllBytes($entry,$entryBytes) }
        # A dependency restriction on an older workbook must not strand the remaining valid answer.
        Edit-WitnessBook $path {param($q) $q.Cells[3,5].Value='Yes'}
        $blocked=Invoke-Submission @() 2
        $blocked|Should -Match 'Restricted.*Confirmed 0.*Open 2.*Pending'
        $blocked|Should -Not -Match 'Withdraw'
        Test-Path "$private/disputes"|Should -BeFalse
        Test-Path "$private/head.json"|Should -BeFalse
        Test-Path $public|Should -BeFalse
        Edit-WitnessBook $path {param($q)
            foreach($col in 5,7,9,10,11,12){$q.Cells[3,$col].Value=''}
            $q.Cells[3,6].Value='Pending'
        }
        Set-TestDecision
        Copy-Item $path "$TestDrive/submission.xlsx"
        $before=(Get-FileHash $path).Hash
        Invoke-Submission @('-ValidateReviewOnly')|Should -Match 'Validated'
        (Get-FileHash $path).Hash|Should -BeExactly $before
        Test-Path $public|Should -BeFalse

        # Verify the workflow rejects a missing renderer or changed catalog but accepts an unrelated source change.
        $catalog="$tree/data/M365SkuPricing.csv"
        $saved=[IO.File]::ReadAllBytes($catalog)
        try {
            Add-Content $catalog 'changed'
            Invoke-Submission @('-ValidateReviewOnly') 1|Should -Match 'failed'
        }finally{ [IO.File]::WriteAllBytes($catalog,$saved) }
        $snapshot="$tree/modules/ReportSnapshot.psm1"
        $original=[IO.File]::ReadAllBytes($snapshot)
        try {
            Add-Content $snapshot '# changed notice generator'
            Invoke-Submission @('-ValidateReviewOnly') 1|Should -Match 'failed'
        }finally{ [IO.File]::WriteAllBytes($snapshot,$original) }
        $file="$tree/report/generate-report.js"
        [IO.File]::Move($file,"$file.missing")
        try { Invoke-Submission @('-ValidateReviewOnly') 1|Should -Match 'failed' }
        finally { [IO.File]::Move("$file.missing",$file) }
        Add-Content "$tree/Invoke-M365LOA.ps1" '# unrelated audit change'
        Invoke-Submission @('-ValidateReviewOnly')|Should -Match 'Validated'

        # Verify the workflow recovers an interrupted directory move once and rejects a divergent correction.
        $module="$tree/modules/ConsultantReview.psm1"
        $src=[IO.File]::ReadAllText($module)
        $move='[IO.Directory]::Move($ready,$target)'
        $src.Contains($move)|Should -BeTrue
        try {
            $fault='if (!(Test-Path "$stage/retry")) {throw "before move"}'+[Environment]::NewLine+$move+';throw "after move"'
            [IO.File]::WriteAllText($module,$src.Replace($move,$fault))
            Invoke-Submission @() 1|Should -Match 'failed'
            Test-Path "$private/pending.json"|Should -BeTrue
            @(Get-ChildItem $public).Count|Should -Be 0
            $job=(Get-Content "$private/pending.json" -Raw|ConvertFrom-Json).Id
            Edit-WitnessBook $path {param($q) $q.Cells[4,11].Value='changed private-canary'}
            Invoke-Submission @() 1|Should -Match 'failed'
            @(Get-ChildItem $public).Count|Should -Be 0
            (Get-Content "$private/failure-*.json" -Raw|ConvertFrom-Json).Detail -join ' '|Should -Match 'submitted.xlsx'
            Copy-Item "$private/work-$job/submitted.xlsx" $path -Force
            $null=New-Item "$private/work-$job/retry" -ItemType File
            $catalog="$tree/data/M365SkuPricing.csv"
            $saved=[IO.File]::ReadAllBytes($catalog)
            try {
                Add-Content $catalog 'post-journal change'
                Invoke-Submission @() 1|Should -Match 'failed'
                @(Get-ChildItem $public).Count|Should -Be 0
            }finally{ [IO.File]::WriteAllBytes($catalog,$saved) }
            Invoke-Submission @() 1|Should -Match 'failed'
            @(Get-ChildItem $public).Count|Should -Be 1
            Test-Path "$private/head.json"|Should -BeFalse
        }finally{ [IO.File]::WriteAllText($module,$src) }
        Invoke-Submission|Should -Match 'Revision 1'
        $reports=(Get-ChildItem $public -Directory)[0].FullName
        @(Get-ChildItem $reports -Force).Count|Should -Be 5
        (Get-Content "$reports/*Heatmap*.html" -Raw)|Should -Match 'no longer needed'
        (Read-LoaReviewDecisions $path $binding 1).Answered|Should -Be 1
        $prior=Invoke-Submission
        # The confirmed Plan 2 answer does not supply missing SharePoint usage.
        $prior|Should -Match 'Unchanged. Revision 1. Confirmed 1. Open 2'
        Copy-Item $path "$TestDrive/current.xlsx"
        Edit-WitnessBook $path {param($q)
            Set-WitnessAnswer $q 3 'Yes'
            $q.Cells[3,7].Value='2026-12-23'
        }
        Invoke-Submission @() 2|Should -Match 'Restricted.*Revision 1.*Confirmed 1.*Open 2'
        Test-Path "$private/disputes"|Should -BeFalse
        Copy-Item "$TestDrive/submission.xlsx" $path -Force
        Invoke-Submission @('-ValidateReviewOnly') 1|Should -Match 'failed'
        Invoke-Submission|Should -Match 'Unchanged. Revision 1'
        (Read-LoaReviewDecisions $path $binding 1).Answered|Should -Be 1
        Copy-Item "$TestDrive/submission.xlsx" $path -Force
        Edit-WitnessBook $path {param($q) $q.Cells[4,5].Value='Yes'}
        Invoke-Submission @() 1|Should -Match 'failed'
        Copy-Item "$TestDrive/current.xlsx" $path -Force

        # Verify the workflow rejects extra text and altered comments in the customer workbook.
        Import-Module "$tree/modules/TagDisplay.psm1" -DisableNameChecking
        Import-Module "$tree/modules/ReportSnapshot.psm1" -DisableNameChecking
        $job=Get-ChildItem "$private/work-*" -Directory|Where-Object {Test-Path "$($_.FullName)/control/Reproduced"}|Select-Object -First 1
        $customer=(Get-ChildItem "$($job.FullName)/control/Reproduced/*.xlsx").FullName
        $detailed=(Get-ChildItem "$($job.FullName)/control/Supporting/*.xlsx").FullName
        $ctx=@{Rows=@(Import-Csv "$private/archive/M365_LicenseOptimization_$($m.Stamp).csv")}
        function Test-Readback($file) {
            & (Get-Module ConsultantReview) {param($c,$p,$d) Assert-ReviewExcel $c $p $d} $ctx $file $detailed
        }
        Test-Readback $customer
        $expected=$ctx.Cells
        $copy="$TestDrive/cent.xlsx"
        Copy-Item $customer $copy
        $pkg=Open-ExcelPackage $copy
        try {
            $ws=$pkg.Workbook.Worksheets['User Report']
            $column=1..$ws.Dimension.End.Column|Where-Object {$ws.Cells[1,$_].Text -eq 'Annual License Cost (EUR)'}
            $ws.Cells[2,$column].Value=[double]$ws.Cells[2,$column].Value+0.01
            $pkg.Save()
        } finally { $pkg.Dispose() }
        Test-Readback $copy
        $key='cent.xlsx/User Report'
        $originalKey=([IO.Path]::GetFileName($customer)+'/User Report')
        $ctx.Cells[$key]|Should -Not -BeNullOrEmpty
        $expected[$originalKey]|Should -Not -BeNullOrEmpty
        $ctx.Cells[$key]|Should -Not -Be $expected[$originalKey]
        foreach ($mode in 'extra','comment') {
            $copy="$TestDrive/$mode.xlsx"
            Copy-Item $customer $copy
            $pkg=Open-ExcelPackage $copy
            try {
                if ($mode -eq 'extra') {
                    $ws=$pkg.Workbook.Worksheets['Full Findings']
                    $ws.Cells[$ws.Dimension.End.Row,3].Value+=' Unexpected qualification.'
                } else {
                    $ws=$pkg.Workbook.Worksheets['User Report']
                    $column=1..$ws.Dimension.End.Column|Where-Object {$ws.Cells[1,$_].Text -eq 'Supporting Findings'}
                    $null=$ws.Cells[2,$column].AddComment('Unexpected comment','Fixture')
                }
                $pkg.Save()
            } finally { $pkg.Dispose() }
            { Test-Readback $copy }|Should -Throw '*mismatch*'
        }

        # Verify the workflow restores the original caveat after explicit reopening without changing the prior files.
        $old=(Get-ChildItem $public -Directory)[0].FullName
        $hashes=(Get-FileHash "$old/*").Hash
        Edit-WitnessBook $path {param($q)
            foreach($col in 5,7,9,10,11,12){$q.Cells[4,$col].Value=''}
            $q.Cells[4,6].Value='Pending'
        }
        Invoke-Submission @() 1|Should -Match 'failed'
        # Inject after rendering in the disposable module. A changed entry point
        # would now fail validation before the rendering phase was exercised.
        $raw=[IO.File]::ReadAllText($module)
        $invoke='& $Render $Inputs.Archive $path $ctx *> $null'
        $raw.Contains($invoke)|Should -BeTrue
        try {
            [IO.File]::WriteAllText($module,$raw.Replace($invoke,$invoke+'; if ($kind -eq "candidate") {throw "private-canary"}'))
            Invoke-Submission @('-SupersedeRevision','1','-CorrectionReason','New private evidence') 1|Should -Match 'failed'
            (Get-Content "$private/head.json" -Raw|ConvertFrom-Json).Revision|Should -Be 1
            Test-Path "$private/pending.json"|Should -BeFalse
            @(Get-ChildItem $public -Directory).Count|Should -Be 1
            (Get-FileHash "$old/*").Hash|Should -Be $hashes
            (Get-Content "$private/failure-*.json" -Raw|ConvertFrom-Json).Phase|Should -Contain 'Rendering'
        } finally { [IO.File]::WriteAllText($module,$raw) }
        Invoke-Submission @('-SupersedeRevision','1','-CorrectionReason','New private evidence')|Should -Match 'Published. Revision 2'
        (Get-FileHash "$old/*").Hash|Should -Be $hashes
        $new=(Get-ChildItem $public -Directory|Sort-Object Name)[1].FullName
        $html=Get-Content "$new/*Heatmap*.html" -Raw
        $html|Should -Not -Match 'consultant confirmed'
        $html|Should -Match 'whether SharePoint Plan 2 features are needed'
        (Read-LoaReviewDecisions $path $binding 2).Answered|Should -Be 0
        $receipt="$private/accepted-00000001.json"
        [IO.File]::Move($receipt,"$receipt.missing")
        try {Invoke-Submission @() 1|Should -Match 'failed'} finally {[IO.File]::Move("$receipt.missing",$receipt)}

        # Verify the workflow records an administrative revision privately and retains material disputes.
        Edit-WitnessBook $path {param($q)
            $q.Cells[4,6].Value='Needs more evidence'
            $q.Cells[4,11].Value='private-canary'
        }
        # Simulate full storage including failure of the diagnostic write.
        $module="$tree/modules/ConsultantReview.psm1"
        $src=[IO.File]::ReadAllText($module)
        $write='function Write-ReviewRecord($Path,$Record,[switch]$Replace) {'
        $src.Contains($write)|Should -BeTrue
        try {
            [IO.File]::WriteAllText($module,$src.Replace($write,$write+' throw [IO.IOException]::new("private-canary");'))
            Invoke-Submission @() 1|Should -Match 'failed'
            Test-Path "$private/pending.json"|Should -BeFalse
            (Get-Content "$private/head.json" -Raw|ConvertFrom-Json).Revision|Should -Be 2
        } finally { [IO.File]::WriteAllText($module,$src) }
        Invoke-Submission|Should -Match 'Recorded. Revision 3'
        Invoke-Submission|Should -Match 'Unchanged. Revision 3'
        Edit-WitnessBook $path {param($q)
            Set-WitnessAnswer $q 3 'No'
            $q.Cells[3,7].Value='2026-12-23'
        }
        Invoke-Submission @() 2|Should -Match 'Reconcile.*Revision 3.*Confirmed 0.*Open 2'
        Edit-WitnessBook $path {param($q)
            foreach($col in 5,7,9,10,11,12){$q.Cells[3,$col].Value=''}
            $q.Cells[3,6].Value='Pending'
        }
        Invoke-Submission @() 2|Should -Match 'Reconcile'
        (Get-Content "$private/head.json" -Raw|ConvertFrom-Json).Revision|Should -Be 3
        @(Get-ChildItem $public -Directory).Count|Should -Be 2
    }
}
