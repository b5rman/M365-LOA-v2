BeforeAll {
    Import-Module "$PSScriptRoot/../modules/ConsultantReview.psm1" -DisableNameChecking -Force
    . "$PSScriptRoot/AdvisoryQuality/Compare.ps1"
    . "$PSScriptRoot/AdvisoryQuality/Population.ps1"
    . "$PSScriptRoot/ConsultantReview/Compare.ps1"
}
Describe 'Advisory parity fail closed' {
    It 'rejects a candidate with a reused or changed <_>' -ForEach 'Root','Nonce','Mode','InputHash','Date','Role' {
        $ref=@{Root='archive';Nonce='01';Mode='Reviewed';Role='Frozen';Date='2026-12-27';InputHash='A'*64}
        $candidate=$ref.Clone()
        $candidate.Role='Candidate'
        $candidate.Nonce='02'
        $candidate.Root='product'
        Assert-AdvisoryArms $ref $candidate
        $candidate[$_]=if($_ -in 'Mode','InputHash','Date'){'changed'}else{$ref[$_]}
        {Assert-AdvisoryArms $ref $candidate}|Should -Throw '*candidate identity*'
    }
    It 'refuses a replayed reference as a candidate' {
        { Assert-AdvisoryArms @{Role='Frozen'} @{Role='Frozen'} }|Should -Throw '*candidate identity*'
    }
}
Describe 'Human question forecast without a plan mismatch' {
    It 'separates occurrences from held facts in <_>' -ForEach 'Held','Eligible' {
        $case=New-AdvisoryPopulation $_
        $queue=$case.Queue
        $findings=$case.Run.Accounts.Findings
        @($case.Run.Accounts|Where-Object {$_.Findings.Count}).Count|Should -Be 19
        @($findings|Where-Object {$_.Winner -and $_.Confidence -eq 'Review'}).Count|Should -Be 17
        @($findings|Where-Object {!$_.Winner -and $_.Confidence -eq 'Review'}).Count|Should -Be 11
        $case.Plan.Phases[0].Packages.Users.Count|Should -Be 16
        $queue.Counts.Considered|Should -Be 30
        $queue.Counts.Excluded|Should -Be 2
        $queue.Counts.Gaps|Should -Be 0
        $queue.Counts.Unlinked|Should -Be 0
        @($queue.Unsupported|Where-Object Reason -eq 'NoApprovedRule').Count|Should -Be 27
        $case.Plan.Phases[0].Packages.Count|Should -Be 7
        $case.Run.Safety.Proof.PlanMatches|Should -Not -Contain $false
        $queue.Counts.Questions|Should -Be ([int]($_ -eq 'Eligible'))
        $queue.HeldRows.Count|Should -Be ([int]($_ -eq 'Held'))
        if($_ -eq 'Held'){
            $queue.HeldRows[0]|Should -Be 19
            $queue.Counts.UnsupportedFindings|Should -Be 28
            $case.Run.Safety.Proof[18].StableTarget|Should -BeFalse
        }else{
            $queue.Questions[0].Rule|Should -BeExactly Plan2Need
            $queue.Counts.UnsupportedFindings|Should -Be 27
        }
    }
    It 'rejects a private root inside a Git tree' {
        $tree=New-Item -ItemType Directory "$TestDrive/project"
        $null=New-Item -ItemType Directory "$tree/.git"
        {Assert-LoaReviewRoot "$tree/private" "$TestDrive/archive"}|Should -Throw '*source control*'
    }
}
Describe 'Failing controls on independent scratch copies' {
    It 'rejects <fault> at the exact protected keys and restores the control' -ForEach @(
        @{fault='cent';keys='/Cards/0/Savings'}
        @{fault='offset';keys='/Cards/0/Savings,/Cards/1/Savings'}
        @{fault='claims';keys='/Cards/0/Claim,/Cards/1/Claim'}
        @{fault='zero';keys='/Cards/2'}
        @{fault='tie';keys='/Cards/0/Claim,/Cards/0/Tag,/Cards/1/Claim,/Cards/1/Tag'}
        @{fault='title';keys='/Packages/0/Display/Title'}
        @{fault='style';keys='/HTML'}
        @{fault='slot';keys='/Slots/0/Start'}
        @{fault='reference';keys='/Route'}
        @{fault='supporting';keys='/Cards/2/Confidence'}
        @{fault='empty';keys='/Cards/2/Savings'}
    ) {
        $dir=New-Item -ItemType Directory "$TestDrive/$fault"
        $valid=@{Cards=@(
            @{Priority=1;Tag='A';Savings=10.00d;Claim='First'}
            @{Priority=1;Tag='B';Savings=10.00d;Claim='Second'}
            @{Priority=2;Tag='C';Savings=0d;Confidence='Review'}
        );Total=20d;Route='Retain';HTML='<style>p{margin:0}</style>'
            Slots=@(@{Start=6;Length=30});Packages=@(@{Display=@{Title='Retain the service'}})}
        $valid|ConvertTo-Json -Depth 10|Set-Content "$dir/original.json"
        $left=Get-Content "$dir/original.json" -Raw|ConvertFrom-Json -AsHashtable
        $right=Get-Content "$dir/original.json" -Raw|ConvertFrom-Json -AsHashtable
        switch ($fault) {
            cent { $right.Cards[0].Savings=10.01 }
            offset { $right.Cards[0].Savings=9.99; $right.Cards[1].Savings=10.01 }
            claims { $right.Cards[0].Claim,$right.Cards[1].Claim=$right.Cards[1].Claim,$right.Cards[0].Claim }
            zero { $right.Cards=$right.Cards[0..1] }
            tie { $right.Cards=$right.Cards[1,0,2] }
            title { $right.Packages[0].Display.Title='Withdraw the service' }
            style { $right.HTML=$right.HTML.Replace('margin:0','margin:4px') }
            slot { $right.Slots[0].Start++ }
            reference { $left.Route='Release' }
            supporting { $right.Cards[2].Confidence='High' }
            empty { $right.Cards[2].Savings='' }
        }
        $differences=@(Compare-LoaReviewEvidence $left $right)
        ($differences -join ',')|Should -BeExactly $keys
        $restored=Get-Content "$dir/original.json" -Raw|ConvertFrom-Json -AsHashtable
        @(Compare-LoaReviewEvidence $valid $restored)|Should -BeNullOrEmpty
    }
}
Describe 'Plan and staged summary boundaries' {
    It 'refuses a missing or ambiguous embedded plan' {
        $path=Join-Path $TestDrive 'summary.html'
        $reader={& (Get-Module ConsultantReview) {param($p) Read-ReviewPlan $p} $path}
        $line='const REMPLAN = {"Value":"verified"};'
        Set-Content $path $line
        (& $reader).Value|Should -BeExactly verified
        foreach($invalid in 'missing',"$line`n$line") {
            Set-Content $path $invalid
            $reader|Should -Throw '*Missing or ambiguous original plan*'
        }
    }
    It 'rejects substituted files before Word and never writes through a link' {
        $source=Get-Content "$PSScriptRoot/../Invoke-LOAReportRegeneration.ps1" -Raw
        $start=$source.IndexOf('$summaryInput=Get-Item',[StringComparison]::Ordinal)
        $end=$source.IndexOf('& "$PSScriptRoot/postprocess/M365-AssessmentDoc.ps1"',[StringComparison]::Ordinal)
        $start|Should -BeGreaterThan 0
        $end|Should -BeGreaterThan $start
        $check=[scriptblock]::Create($source.Substring($start,$end-$start))
        $txt=Join-Path $TestDrive 'input.txt'
        Set-Content $txt 'preserved'
        & $check
        $original=$txt
        $txt=(New-Item "$TestDrive/alias.txt" -ItemType HardLink -Target $original).FullName
        {& $check}|Should -Throw '*regular staged summary*'
        $txt=$TestDrive
        {& $check}|Should -Throw '*regular staged summary*'
        Get-Content $original|Should -BeExactly preserved
    }
}
