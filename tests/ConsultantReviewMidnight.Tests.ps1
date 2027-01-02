# Applying a review renders its reports twice, without the answers and with them, and compares the two sets. Every report
# prints the day it was made, so a day change while the two are made used to refuse a correct review (register item 69).
BeforeAll {
    $previousPath=$env:NODE_PATH
    . "$PSScriptRoot/ConsultantReview/Fixtures.ps1"
    . "$PSScriptRoot/ConsultantReview/Compare.ps1"
    . "$PSScriptRoot/ConsultantReview/SharePointDisplay.ps1"
    . "$PSScriptRoot/ConsultantReview/WorkbookFixture.ps1"
    . "$PSScriptRoot/ConsultantReview/Isolated.ps1"
    . "$PSScriptRoot/ConsultantReview/IndividualChecks.ps1"
    . "$PSScriptRoot/ConsultantReview/ReportReader.ps1"
    . "$PSScriptRoot/ConsultantReview/Publication.ps1"
    Import-Module ImportExcel -RequiredVersion 7.8.10 -ErrorAction Stop
    Import-Module "$PSScriptRoot/../modules/ReportSnapshot.psm1" -DisableNameChecking -Force
    Import-Module "$PSScriptRoot/../modules/ConsultantReview.psm1" -DisableNameChecking -Force
    $env:NODE_PATH=& node -p "require('path').dirname(require('path').dirname(require('path').dirname(require.resolve('docx'))))"
    if ($LASTEXITCODE) { throw 'Expected docx dependency' }
}
AfterAll { $env:NODE_PATH=$previousPath }

Describe 'Review rendering when the day changes' {
    BeforeEach {
        $stage=(New-Item (Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))) -ItemType Directory).FullName
        # Each pass takes the next plan: the error it ends with, if any, and whether the day changes while it runs.
        $global:loaNight=@{Day=[datetime]'2026-12-29 23:59:50';Passes=0;Plan=@()}
        Mock -ModuleName ConsultantReview Get-Date { $global:loaNight.Day }
        Mock -ModuleName ConsultantReview Invoke-ReviewRenderPair {
            $plan=$global:loaNight.Plan[$global:loaNight.Passes++]
            foreach ($kind in 'control','candidate') {
                if ($plan.Error -and $kind -eq 'candidate') { break }
                # As the renderers do: a folder that is already there is an error.
                $null=New-Item (Join-Path $Stage $kind) -ItemType Directory -ErrorAction Stop
                Set-Content (Join-Path $Stage "$kind/pass.txt") $global:loaNight.Passes
            }
            # Every pass takes time; only some of it runs past midnight.
            $global:loaNight.Day=$global:loaNight.Day.AddSeconds($(if ($plan.NextDay) {20} else {1}))
            if ($plan.Error) { throw $plan.Error }
            $Review.Files="files of pass $($global:loaNight.Passes)"
        }
        $review=@{}
        $run={ & (Get-Module ConsultantReview) {param($s,$r) Invoke-ReviewSameDayRender $s {} @{} $r} $stage $review }
    }
    AfterEach { Remove-Variable loaNight -Scope Global }
    It 'renders once on one and the same day' {
        $global:loaNight.Plan=@(@{})
        & $run
        $global:loaNight.Passes|Should -Be 1
        $review.Files|Should -BeExactly 'files of pass 1'
        @(Get-ChildItem $stage).Name|Should -BeExactly @('candidate','control')
    }
    It 'keeps the error of a mismatch on one and the same day, without a second attempt' {
        $global:loaNight.Plan=@(@{Error='Review evidence mismatch.'},@{})
        $run|Should -Throw 'Review evidence mismatch.'
        $global:loaNight.Passes|Should -Be 1
    }
    It 'renders both again after a day change <how>, and publishes only the second pair' -ForEach @(
        @{how='that made them differ';first=@{NextDay=$true;Error='Review evidence mismatch.'};kept=@('control')}
        @{how='that the comparison did not see';first=@{NextDay=$true};kept=@('candidate','control')}
    ) {
        $global:loaNight.Plan=@($first,@{})
        & $run
        $global:loaNight.Passes|Should -Be 2
        $review.Files|Should -BeExactly 'files of pass 2'
        foreach ($kind in 'control','candidate') { Get-Content "$stage/$kind/pass.txt"|Should -Be 2 }
        @(Get-ChildItem "$stage/earlier-day").Name|Should -BeExactly $kept
        foreach ($kind in $kept) { Get-Content "$stage/earlier-day/$kind/pass.txt"|Should -Be 1 }
    }
    It 'waits for a program that holds a file of the first pair for a moment' {
        $global:loaNight.Plan=@(@{NextDay=$true},@{})
        $global:loaNight.Held=$null
        # The first pair is held when it is to make way, and let go at the first pause of the retry.
        Mock -ModuleName ConsultantReview New-LoaPrivateDirectory {
            $null=New-Item $Path -ItemType Directory
            $global:loaNight.Held=[IO.File]::Open("$(Split-Path $Path)/control/pass.txt",'Open','Read','None')
        }
        Mock -ModuleName ReportSnapshot Start-Sleep { $global:loaNight.Held.Dispose() }
        try { & $run } finally { $global:loaNight.Held.Dispose() }
        Should -Invoke -ModuleName ReportSnapshot Start-Sleep -Times 1
        $review.Files|Should -BeExactly 'files of pass 2'
        Get-Content "$stage/earlier-day/control/pass.txt"|Should -Be 1
    }
    It 'refuses the review after a day change when <how>' -ForEach @(
        @{how='the second pair differs as well';first='Review evidence mismatch.';second='Dashboard template mismatch.'}
        # Nothing to do with the day: both attempts end in it, and the second one is not caught.
        @{how='another error lasts';first='Private marker in report.';second='Private marker in report.'}
    ) {
        $global:loaNight.Plan=@(@{NextDay=$true;Error=$first},@{Error=$second},@{})
        $run|Should -Throw $second
        $global:loaNight.Passes|Should -Be 2
        $review.ContainsKey('Files')|Should -BeFalse
    }
}

Describe 'A review applied across midnight' {
    BeforeAll {
        # The clock of the process that applies the review: 29 December until the named reader asks for the given time, then
        # 30 December. It notes every reader with the day it was given, and can end the process at a later turn of that
        # reader, as a crash would. Everything else is the product's own code.
        $clock=@'
$global:loaClock=@{Reader='{READER}';Turn={TURN};Stop={STOP};Seen=0;Log='{LOG}'}
function global:Get-Date {
    param([string]$Format)
    $who=(Get-PSCallStack)[1].Command
    if ($who -eq $global:loaClock.Reader) { $global:loaClock.Seen++ }
    if ($global:loaClock.Stop -and $global:loaClock.Seen -eq $global:loaClock.Stop) { [Environment]::Exit(9) }
    $now=if ($global:loaClock.Seen -ge $global:loaClock.Turn) {[datetime]'2026-12-30 00:00:10'} else {[datetime]'2026-12-29 23:59:50'}
    [IO.File]::AppendAllText($global:loaClock.Log,"$who $($now.Day)`n")
    if ($Format) { $now.ToString($Format,[cultureinfo]::InvariantCulture) } else { $now }
}
'@
        function New-AnsweredReview($work,$profileName,$answers) {
            # A captured audit with two questions, both answered in its workbook.
            $v=Invoke-ReviewCapture -Workspace $work -OptIn -Eligible -Selector $profileName -NoticeCase Neither -Individual Measured
            $folder=$v.Private
            $manifest=Get-Content "$folder/manifest.json" -Raw|ConvertFrom-Json -AsHashtable -Depth 80 -DateKind String
            $queue=Invoke-IsolatedPlanReview "$work/product" {param($m) Get-LoaReviewQuestions $m} @{m=$manifest}
            $queue.Questions.Count|Should -Be 2
            Edit-WitnessBook "$folder/ConsultantReview.xlsx" {param($sheet)
                for ($i=0;$i -lt 2;$i++) {
                    Set-WitnessAnswer $sheet (3+$i) $answers[$queue.Questions[$i].Rule]
                    $sheet.Cells[(3+$i),7].Value='2026-12-23'
                }
            }
            $v
        }
        function Invoke-StandardApply($work,$v,$target,$night) {
            # In a process of its own. Returns its exit code and what it said.
            $entry="$work/apply.ps1"
            $tree="$work/product"
            Set-Content $entry "$night`n& '$tree/Invoke-LOAReportRegeneration.ps1' -SourceFolder '$((Get-Item "$tree/live").FullName)' -RunStamp $($v.Stamp) -ConsultantReviewFolder '$($v.Private)' -Destination '$target'`nexit `$LASTEXITCODE"
            $said=(& "$PSHOME/pwsh.exe" -NoProfile -File $entry 2>&1) -join ' '
            @{Code=$LASTEXITCODE;Said=$said}
        }
        $outcomes=(Get-Content "$PSScriptRoot/ConsultantReview/OutcomeMatrix.json" -Raw|ConvertFrom-Json -AsHashtable).Outcomes
    }
    It '<profileName>: a day change <where> still publishes, with the new day in every report' -ForEach @(
        # The third snapshot is the one of the second render: the preview and the first render took the two before it.
        @{profileName='Secure';where='between the two renders';reader='New-LoaReportSnapshot';turn=3;kept=@('candidate','control')}
        # The Word proposal reads the clock itself, and its own render is checked before the second one starts.
        @{profileName='Standard';where='inside the first render';reader='M365-RemediationDoc.ps1';turn=1;kept=@('control')}
    ) {
        $work=Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0,10))
        $tree="$work/product"
        $target="$work/apply"
        $answers=@{PhoneRoute='Yes';Plan2Need='Yes'}
        $v=New-AnsweredReview $work $profileName $answers
        $folder=$v.Private
        $log="$work/clock.txt"
        $night=$clock.Replace('{READER}',$reader).Replace('{TURN}',"$turn").Replace('{STOP}','0').Replace('{LOG}',$log)
        if ($profileName -eq 'Secure') {
            $result=Invoke-IsolatedPlanReview $tree ([scriptblock]::Create("param(`$path,`$dest)`n$night`nInvoke-LoaConsultantReview Apply `$path -Destination `$dest")) @{path=$folder;dest=$target}
            $result.Outcome|Should -BeExactly 'Published'
        } else {
            $done=Invoke-StandardApply $work $v $target $night
            $done.Code|Should -Be 0 -Because $done.Said
            $done.Said|Should -Match 'Review Published\. Revision 1\.'
        }
        # The clock did turn while the first pair was made, and the second pair saw the new day only.
        $readings=@(Get-Content $log)
        @($readings|Where-Object {$_ -ceq 'New-LoaReportSnapshot 29'}).Count|Should -Be 2
        @($readings|Where-Object {$_ -ceq 'New-LoaReportSnapshot 30'}).Count|Should -Be $(if($profileName -eq 'Secure'){3}else{2})
        Test-Path "$folder/failure-*.json"|Should -BeFalse
        (Get-Content "$target/*/M365_OptimizationHeatmap_*.html","$target/*/deliverables/M365_OptimizationHeatmap_*.html" -Raw -ErrorAction SilentlyContinue) -join ' '|Should -Match 'Regenerated 30 Dec 2026'
        Assert-IndividualPublication $v $target $answers $outcomes ([datetime]'2026-12-30')
        # The first pair is kept with the other private work files, and nowhere else.
        $earlier=(Get-Item "$folder/work-*/earlier-day").FullName
        @(Get-ChildItem $earlier).Name|Should -BeExactly $kept
        & (Get-Module ConsultantReview) {param($path) Assert-ReviewPermission ([IO.DirectoryInfo]::new($path))} $earlier
        Get-ChildItem $target -Recurse -Filter 'earlier-day'|Should -BeNullOrEmpty
    }
    It 'a crash after the first pair made way leaves nothing to recover, and the next attempt publishes' {
        $started=Get-Date
        $work=Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0,10))
        $target="$work/apply"
        $answers=@{PhoneRoute='Yes';Plan2Need='Yes'}
        $v=New-AnsweredReview $work Standard $answers
        $folder=$v.Private
        $submitted=(Get-FileHash "$folder/ConsultantReview.xlsx").Hash
        # The day changes between the two renders; the process ends at the first snapshot of the second pair.
        $night=$clock.Replace('{READER}','New-LoaReportSnapshot').Replace('{TURN}','3').Replace('{STOP}','4').Replace('{LOG}',"$work/clock.txt")
        (Invoke-StandardApply $work $v $target $night).Code|Should -Be 9
        $left=Get-Item "$folder/work-*"
        @(Get-ChildItem "$left/earlier-day").Name|Should -BeExactly @('candidate','control')
        foreach ($mark in 'pending.json','head.json','accepted-*.json') { Test-Path "$folder/$mark"|Should -BeFalse -Because $mark }
        Get-ChildItem $target|Should -BeNullOrEmpty
        (Get-FileHash "$folder/ConsultantReview.xlsx").Hash|Should -BeExactly $submitted
        $before=@(Get-ChildItem $left -Recurse -File|Get-FileHash|ForEach-Object {"$($_.Path) $($_.Hash)"})
        $before.Count|Should -BeGreaterThan 10

        $done=Invoke-StandardApply $work $v $target ''
        $done.Code|Should -Be 0 -Because $done.Said
        $done.Said|Should -Match 'Review Published\. Revision 1\.'
        Assert-IndividualPublication $v $target $answers $outcomes $started
        @(Get-ChildItem $left -Recurse -File|Get-FileHash|ForEach-Object {"$($_.Path) $($_.Hash)"})|Should -BeExactly $before
    }
}
