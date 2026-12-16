# SeatSweepStore.Tests.ps1 -- what CI reuses of an earlier seat sweep, and when it sweeps: tools/SeatSweep.Store.psm1,
# tools/SeatSweep.Ci.ps1 and Invoke-SeatSweep.ps1 -BaselineRunPath. A wrong reuse would show a money change as swept when
# it was not, so most of these say when NOTHING may be reused.

BeforeAll {
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:toolsDir = Join-Path $script:repoRoot 'tools'
    $script:ci = Join-Path $script:toolsDir 'SeatSweep.Ci.ps1'
    Import-Module (Join-Path $script:toolsDir 'SeatSweep.Store.psm1') -Force

    function script:Add-RepoFile {
        param([string]$Repo, [string]$Path, [string]$Content)
        $full = Join-Path $Repo $Path
        New-Item -ItemType Directory -Path (Split-Path -Parent $full) -Force | Out-Null
        [System.IO.File]::WriteAllText($full, $Content)
    }
    function script:Save-RepoCommit {
        param([string]$Repo, [string]$Message)
        & git -C $Repo add -A | Out-Null
        & git -C $Repo -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m $Message | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "git commit '$Message' failed" }
        return (& git -C $Repo rev-parse HEAD).Trim()
    }
    function script:New-SweptRepo {
        param([string]$Path)
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
        & git -C $Path init -q | Out-Null
        & git -C $Path config core.autocrlf false | Out-Null
        $workflow = @(
            'on:', '  pull_request:', '    paths:',
            "      - 'scenarios/**'", "      - 'data/M365SkuPricing.csv'", '      # a comment inside the list',
            "      - 'tools/SeatSweep.*'", "      - '.github/workflows/seat-sweep.yml'", '', 'permissions:', "  - 'not-a-path'"
        ) -join "`n"
        Add-RepoFile $Path '.github/workflows/seat-sweep.yml' $workflow
        Add-RepoFile $Path 'scenarios/010-Card.ps1' 'card v1'
        Add-RepoFile $Path 'data/M365SkuPricing.csv' 'price v1'
        Add-RepoFile $Path 'modules/ExcelWriter.psm1' 'a module the sweep does not load, v1'
        Add-RepoFile $Path 'tools/SeatSweep.Worker.ps1' 'worker v1'
        Add-RepoFile $Path 'CHANGELOG.txt' 'log v1'
        return (Save-RepoCommit $Path 'base')
    }
    # A sweep stand-in: writes the report and the two runs an orchestrator writes, and records what it was asked.
    function script:New-FakeSweeper {
        param([System.Collections.Generic.List[object]]$Calls, [int]$ExitCode = 0, [string]$Failure = '', [switch]$NoReport)
        $write = -not $NoReport
        return {
            param([hashtable]$Arguments)
            $Calls.Add($Arguments.Clone())
            if ($write) {
                $out = $Arguments.OutputDirectory
                $failures = @(if ($Failure) { $Failure })
                $diff = @{ invariants = @{ verdict = $(if ($Failure) { 'FAIL' } else { 'PASS' }); failures = $failures } }
                [System.IO.File]::WriteAllText((Join-Path $out 'seat-sweep.json'), ($diff | ConvertTo-Json -Depth 4))
                [System.IO.File]::WriteAllText((Join-Path $out 'seat-sweep.md'), '# the report')
                [System.IO.File]::WriteAllText((Join-Path $out 'run-candidate.json'), '{"seats":[]}')
                if (-not $Arguments.ContainsKey('BaselineRunPath')) { [System.IO.File]::WriteAllText((Join-Path $out 'run-baseline.json'), '{"seats":[]}') }
            }
            return $ExitCode
        }.GetNewClosure()
    }
    function script:Invoke-Ci {
        # -Hour is the UTC hour the job starts at: fixed, so no test depends on when the suite runs.
        param([string]$Repo, [string]$Baseline, [string]$Candidate, [int]$Attempt, [string]$Store, [scriptblock]$Sweeper, [int]$Hour = 9)
        $out = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $stateFile = "$out.state"
        & git -C $Repo checkout -q $Candidate | Out-Null
        & $script:ci -Baseline $Baseline -Candidate $Candidate -RunAttempt $Attempt -StoreDirectory $Store -OutputDirectory $out `
            -WorkersPerTree 3 -RepositoryRoot $Repo -RunId '42' -OutputFile $stateFile -NowUtc ([datetime]::UtcNow.Date.AddHours($Hour)) -Sweeper $Sweeper 6>$null
        $code = $LASTEXITCODE
        $state = if (Test-Path -LiteralPath $stateFile) { (@(Get-Content -LiteralPath $stateFile)[-1]) -replace '^state=', '' } else { '' }
        return [pscustomobject]@{ Code = $code; State = $state; Output = $out }
    }
}

Describe 'Get-SeatSweepKey -- the keys are built from the swept files and nothing else' {
    BeforeAll {
        $script:keyRepo = Join-Path $TestDrive 'keys'
        $script:kBase = New-SweptRepo $script:keyRepo
        Add-RepoFile $script:keyRepo 'scenarios/010-Card.ps1' 'card v2'
        $script:kHead = Save-RepoCommit $script:keyRepo 'card change'
        Add-RepoFile $script:keyRepo 'CHANGELOG.txt' 'log v2'
        Add-RepoFile $script:keyRepo 'tests/Card.Tests.ps1' 'a test'
        $script:kHeadDocs = Save-RepoCommit $script:keyRepo 'changelog and a test'
        Add-RepoFile $script:keyRepo 'data/M365SkuPricing.csv' 'price v2'
        $script:kHeadPrice = Save-RepoCommit $script:keyRepo 'price change'
        Add-RepoFile $script:keyRepo 'tools/SeatSweep.Worker.ps1' 'worker v2'
        $script:kHeadTool = Save-RepoCommit $script:keyRepo 'sweep code change'
        # A second line from the base: a change to a module the sweep does not load, without and with the card change.
        & git -C $script:keyRepo checkout -q -b module $script:kBase | Out-Null
        Add-RepoFile $script:keyRepo 'modules/ExcelWriter.psm1' 'a module the sweep does not load, v2'
        $script:kBaseModule = Save-RepoCommit $script:keyRepo 'unswept module change'
        Add-RepoFile $script:keyRepo 'scenarios/010-Card.ps1' 'card v2'
        $script:kHeadModule = Save-RepoCommit $script:keyRepo 'card change on it'

        function script:Key { param($Base, $Head, $Date = '2026-12-16', $Engine = '7.7.0') Get-SeatSweepKey -RepositoryRoot $script:keyRepo -Baseline $Base -Candidate $Head -Date $Date -Engine $Engine }
        $script:k = Key $script:kBase $script:kHead
    }
    It 'keeps the verdict key when a push changes only files the sweep does not read' {
        (Key $script:kBase $script:kHeadDocs).Verdict | Should -BeExactly $script:k.Verdict
    }
    It 'changes the verdict key when <What> changes' -ForEach @(
        @{ What = 'a price on the pull request side'; Base = 'kBase'; Head = 'kHeadPrice' }
        @{ What = 'the base side'; Base = 'kHeadPrice'; Head = 'kHead' }
    ) {
        $b = (Get-Variable -Scope Script -Name $Base).Value; $h = (Get-Variable -Scope Script -Name $Head).Value
        (Key $b $h).Verdict | Should -Not -BeExactly $script:k.Verdict
    }
    It 'changes the verdict key when only the sweep code changes' {
        # Against the commit before it, so the swept files of both sides are the same and only the sweep's code differs.
        (Key $script:kBase $script:kHeadTool).Verdict | Should -Not -BeExactly (Key $script:kBase $script:kHeadPrice).Verdict
    }
    It 'changes the verdict key when a module the sweep does not load differs between the sides' {
        # The comparison softens a failure to a warning then, so a verdict from without the difference does not stand.
        (Key $script:kBase $script:kHeadModule).Verdict | Should -Not -BeExactly $script:k.Verdict
    }
    It 'keeps the verdict key when both sides carry the same change to such a module' {
        (Key $script:kBaseModule $script:kHeadModule).Verdict | Should -BeExactly $script:k.Verdict
    }
    It 'does not reuse a run saved before such a module changed' {
        # The saved run records that module's hash; compared with today's tree it would read as a shared-code change.
        (Key $script:kBaseModule $script:kHeadModule).BaselineRun | Should -Not -BeExactly $script:k.BaselineRun
    }
    It 'changes every key with the PowerShell version' {
        $other = Key $script:kBase $script:kHead -Engine '7.8.0'
        $other.Verdict | Should -Not -BeExactly $script:k.Verdict
        $other.BaselineRun | Should -Not -BeExactly $script:k.BaselineRun
    }
    It 'keys a run by the day and a verdict not' {
        $next = Key $script:kBase $script:kHead -Date '2026-12-17'
        $next.BaselineRun | Should -Not -BeExactly $script:k.BaselineRun
        $next.CandidateRun | Should -Not -BeExactly $script:k.CandidateRun
        $next.Verdict | Should -BeExactly $script:k.Verdict
    }
    It 'gives a merged pull request''s run the key of the next base' {
        (Key $script:kHead $script:kHeadDocs).BaselineRun | Should -BeExactly $script:k.CandidateRun
    }
    It 'refuses a commit it cannot read' {
        { Key $script:kBase 'ffffffffffffffffffffffffffffffffffffffff' } | Should -Throw -ExpectedMessage '*git*failed*'
    }
    It 'reads the workflow''s list up to the next key, comments skipped' {
        $pattern = Get-SeatSweepInputPattern -WorkflowText (Get-Content -LiteralPath (Join-Path $script:keyRepo '.github/workflows/seat-sweep.yml') -Raw)
        $pattern.Tree.Count | Should -Be 2
        $pattern.Tool.Count | Should -Be 2
    }
    It 'refuses a workflow without a paths list' {
        { Get-SeatSweepInputPattern -WorkflowText "on:`n  pull_request:`n" } | Should -Throw -ExpectedMessage '*paths list*'
    }
}

Describe 'The sweep store -- only a whole, readable, young entry is found' {
    BeforeAll {
        $script:store = Join-Path $TestDrive 'store-unit'
        $script:payload = Join-Path $TestDrive 'payload.json'
        [System.IO.File]::WriteAllText($script:payload, '{}')
    }
    It 'finds what it saved' {
        Save-SeatSweepEntry -StoreDirectory $script:store -Kind verdicts -Key 'a' -File @{ 'x.json' = $script:payload } -Meta @{ runId = '7' }
        $found = Find-SeatSweepEntry -StoreDirectory $script:store -Kind verdicts -Key 'a' -MaxAgeDays 7
        $found.Meta.runId | Should -Be '7'
        Test-Path (Join-Path $found.Directory 'x.json') | Should -BeTrue
    }
    It 'finds nothing when a file of the entry is gone' {
        Save-SeatSweepEntry -StoreDirectory $script:store -Kind verdicts -Key 'b' -File @{ 'x.json' = $script:payload }
        Remove-Item (Join-Path $script:store 'verdicts/b/x.json')
        Find-SeatSweepEntry -StoreDirectory $script:store -Kind verdicts -Key 'b' -MaxAgeDays 7 | Should -BeNullOrEmpty
    }
    It 'finds nothing older than the limit' {
        Save-SeatSweepEntry -StoreDirectory $script:store -Kind verdicts -Key 'c' -File @{ 'x.json' = $script:payload }
        $meta = Join-Path $script:store 'verdicts/c/meta.json'
        $record = Get-Content $meta -Raw | ConvertFrom-Json
        $record.savedUtc = [datetime]::UtcNow.AddDays(-8).ToString('o')
        [System.IO.File]::WriteAllText($meta, ($record | ConvertTo-Json))
        Find-SeatSweepEntry -StoreDirectory $script:store -Kind verdicts -Key 'c' -MaxAgeDays 7 | Should -BeNullOrEmpty
        Find-SeatSweepEntry -StoreDirectory $script:store -Kind verdicts -Key 'c' -MaxAgeDays 9 | Should -Not -BeNullOrEmpty
    }
    It 'finds nothing when the record does not read' {
        Save-SeatSweepEntry -StoreDirectory $script:store -Kind verdicts -Key 'd' -File @{ 'x.json' = $script:payload }
        [System.IO.File]::WriteAllText((Join-Path $script:store 'verdicts/d/meta.json'), 'not json')
        Find-SeatSweepEntry -StoreDirectory $script:store -Kind verdicts -Key 'd' -MaxAgeDays 7 -WarningAction SilentlyContinue | Should -BeNullOrEmpty
    }
    It 'keeps only the newest runs' {
        $pruned = Join-Path $TestDrive 'store-prune'
        foreach ($i in 1..4) {
            Save-SeatSweepEntry -StoreDirectory $pruned -Kind runs -Key "r$i" -File @{ 'run.json' = $script:payload }
            (Get-Item (Join-Path $pruned "runs/r$i")).LastWriteTimeUtc = [datetime]::UtcNow.AddMinutes($i - 10)
        }
        Clear-SeatSweepStore -StoreDirectory $pruned -KeepRuns 2
        @(Get-ChildItem (Join-Path $pruned 'runs') | ForEach-Object Name | Sort-Object) | Should -Be @('r3', 'r4')
    }
}

Describe 'SeatSweep.Ci.ps1 -- when it sweeps, and what it restates' {
    BeforeAll {
        $script:ciRepo = Join-Path $TestDrive 'ci'
        $script:cBase = New-SweptRepo $script:ciRepo
        Add-RepoFile $script:ciRepo 'scenarios/010-Card.ps1' 'card v2'
        $script:cHead = Save-RepoCommit $script:ciRepo 'card change'
        Add-RepoFile $script:ciRepo 'CHANGELOG.txt' 'log v2'
        $script:cDocs = Save-RepoCommit $script:ciRepo 'changelog'
        Add-RepoFile $script:ciRepo 'scenarios/010-Card.ps1' 'card v3'
        $script:cNext = Save-RepoCommit $script:ciRepo 'card change again'
        $script:ciStore = Join-Path $TestDrive 'ci-store'

        $script:calls = [System.Collections.Generic.List[object]]::new()
        $script:first = Invoke-Ci $script:ciRepo $script:cBase $script:cHead 1 $script:ciStore (New-FakeSweeper $script:calls)
        $script:callsAfterFirst = $script:calls.Count
        $script:asked = Invoke-Ci $script:ciRepo $script:cBase $script:cHead 2 $script:ciStore (New-FakeSweeper $script:calls)
        $script:docs = Invoke-Ci $script:ciRepo $script:cBase $script:cDocs 1 $script:ciStore (New-FakeSweeper $script:calls)
        $script:callsAfterDocs = $script:calls.Count
        $script:changed = Invoke-Ci $script:ciRepo $script:cBase $script:cNext 1 $script:ciStore (New-FakeSweeper $script:calls)
        $script:changedAsked = Invoke-Ci $script:ciRepo $script:cBase $script:cNext 2 $script:ciStore (New-FakeSweeper $script:calls)
    }
    It 'sweeps nothing on the first attempt of an unswept head, and fails' {
        $script:first.Code | Should -Be 1
        $script:first.State | Should -Be 'not-requested'
        $script:callsAfterFirst | Should -Be 0
    }
    It 'sweeps when the job is run again, both trees' {
        $script:asked.Code | Should -Be 0
        $script:asked.State | Should -Be 'swept'
        $script:calls[0].BaselineRef | Should -Be $script:cBase
        $script:calls[0].WorkersPerTree | Should -Be 3
        $script:calls[0].ContainsKey('BaselineRunPath') | Should -BeFalse
    }
    It 'restates that verdict for a later push that changed nothing swept, without sweeping' {
        $script:docs.Code | Should -Be 0
        $script:docs.State | Should -Be 'reused'
        $script:callsAfterDocs | Should -Be 1
        Get-Content (Join-Path $script:docs.Output 'seat-sweep.json') -Raw | Should -BeLike '*PASS*'
        Get-Content (Join-Path $script:docs.Output 'seat-sweep.md') -Raw | Should -BeLike '> Reused from run 42*'
    }
    It 'does not restate it once a card has changed' {
        $script:changed.Code | Should -Be 1
        $script:changed.State | Should -Be 'not-requested'
    }
    It 'reuses the base tree''s saved run, and gives its workers to the pull request' {
        $script:changedAsked.State | Should -Be 'swept'
        $script:calls.Count | Should -Be 2
        Test-Path -LiteralPath $script:calls[1].BaselineRunPath | Should -BeTrue
        $script:calls[1].WorkersPerTree | Should -Be 6
    }
    It 'restates a stored FAIL on a push and sweeps it again when asked' {
        $store = Join-Path $TestDrive 'ci-store-fail'
        $calls = [System.Collections.Generic.List[object]]::new()
        $null = Invoke-Ci $script:ciRepo $script:cBase $script:cHead 2 $store (New-FakeSweeper $calls -ExitCode 2 -Failure 'a row above its cost')
        $push = Invoke-Ci $script:ciRepo $script:cBase $script:cDocs 1 $store (New-FakeSweeper $calls)
        $push.State | Should -Be 'reused'
        $calls.Count | Should -Be 1
        Get-Content (Join-Path $push.Output 'seat-sweep.json') -Raw | Should -BeLike '*a row above its cost*'
        $again = Invoke-Ci $script:ciRepo $script:cBase $script:cDocs 2 $store (New-FakeSweeper $calls)
        $again.State | Should -Be 'swept'
        $calls.Count | Should -Be 2
    }
    It 'stores nothing and fails when the sweep <What>' -ForEach @(
        @{ What = 'could not run'; ExitCode = 1; NoReport = $false }
        @{ What = 'wrote no report'; ExitCode = 0; NoReport = $true }
    ) {
        $store = Join-Path $TestDrive "ci-store-broken-$ExitCode"
        $calls = [System.Collections.Generic.List[object]]::new()
        $run = Invoke-Ci $script:ciRepo $script:cBase $script:cHead 2 $store (New-FakeSweeper $calls -ExitCode $ExitCode -NoReport:$NoReport)
        $run.Code | Should -Be 1
        Test-Path (Join-Path $store 'verdicts') | Should -BeFalse
        Test-Path (Join-Path $store 'runs') | Should -BeFalse
    }
    It 'sweeps both trees when it starts too late to end on the same day' {
        $store = Join-Path $TestDrive 'ci-store-late'
        $calls = [System.Collections.Generic.List[object]]::new()
        $null = Invoke-Ci $script:ciRepo $script:cBase $script:cHead 2 $store (New-FakeSweeper $calls)
        $null = Invoke-Ci $script:ciRepo $script:cBase $script:cNext 2 $store (New-FakeSweeper $calls) -Hour 21
        $calls[1].ContainsKey('BaselineRunPath') | Should -BeFalse
        $calls[1].WorkersPerTree | Should -Be 3
    }
    It 'gives <State> for a verdict <Hours> hours old' -ForEach @(@{ Hours = 23; State = 'reused' }, @{ Hours = 25; State = 'not-requested' }) {
        $store = Join-Path $TestDrive "ci-store-age-$Hours"
        $calls = [System.Collections.Generic.List[object]]::new()
        $null = Invoke-Ci $script:ciRepo $script:cBase $script:cHead 2 $store (New-FakeSweeper $calls)
        $meta = (Get-ChildItem (Join-Path $store 'verdicts') -Recurse -Filter meta.json).FullName
        $record = Get-Content -LiteralPath $meta -Raw | ConvertFrom-Json
        $record.savedUtc = [datetime]::UtcNow.AddHours(-$Hours).ToString('o')
        [System.IO.File]::WriteAllText($meta, ($record | ConvertTo-Json))
        (Invoke-Ci $script:ciRepo $script:cBase $script:cDocs 1 $store (New-FakeSweeper $calls)).State | Should -Be $State
    }
    It 'drops the saved base run when the sweep that used it could not run' {
        $store = Join-Path $TestDrive 'ci-store-drop'
        $calls = [System.Collections.Generic.List[object]]::new()
        $null = Invoke-Ci $script:ciRepo $script:cBase $script:cHead 2 $store (New-FakeSweeper $calls)
        $null = Invoke-Ci $script:ciRepo $script:cBase $script:cNext 2 $store (New-FakeSweeper $calls -ExitCode 1 -NoReport)
        $used = $calls[1].BaselineRunPath
        $used | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath $used | Should -BeFalse
    }
}

Describe 'Invoke-SeatSweep.ps1 -BaselineRunPath -- a saved base run stands for the base sweep' {
    BeforeAll {
        $script:sweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $script:bothOut = Join-Path $TestDrive 'brp-both'
        $script:savedOut = Join-Path $TestDrive 'brp-saved'
        $filter = @{ Families = 'Business'; PstnData = $false; Shapes = @('exMeasuredLegacy', 'exMeasuredHold'); Stacks = 'EXCHANGESTANDARD+O365_BUSINESS' }
        $script:both = & $script:sweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot -OutputDirectory $script:bothOut @filter -WorkersPerTree 2 -BaselineLabel 'left' -CandidateLabel 'right' -PassThru 6>$null
        $script:saved = & $script:sweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot -OutputDirectory $script:savedOut @filter -WorkersPerTree 2 `
            -BaselineRunPath (Join-Path $script:bothOut 'run-baseline.json') -BaselineLabel 'again' -CandidateLabel 'right' -PassThru 6>$null
    }
    It 'compares the same seats with the same result, and starts no base worker' {
        $script:saved.seatsCompared | Should -Be 2
        $script:saved.seatsDiffering | Should -Be 0
        $script:saved.invariants.verdict | Should -Be 'PASS'
        @(Get-ChildItem $script:savedOut -Filter 'worker-baseline*').Count | Should -Be 0
        @(Get-ChildItem $script:savedOut -Filter 'worker-candidate*.log' | Where-Object Name -notlike '*.err.log').Count | Should -Be 2 -Because 'the saved file is the merged one of two slices, as CI saves it'
    }
    It 'names the base of this sweep in the report, not the saved one' {
        Get-Content (Join-Path $script:savedOut 'seat-sweep.md') -Raw | Should -BeLike '*# Seat sweep -- again vs right*'
    }
    It 'refuses a saved run that is not there' {
        { & $script:sweep -BaselinePath $script:repoRoot -BaselineRunPath (Join-Path $TestDrive 'no-such-run.json') -OutputDirectory (Join-Path $TestDrive 'brp-none') 6>$null } |
            Should -Throw -ExpectedMessage '*Baseline run not found*'
    }
}
