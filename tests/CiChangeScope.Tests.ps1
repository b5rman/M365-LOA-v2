# CiChangeScope.Tests.ps1 -- tools/Get-CiChangeScope.ps1, the first step after checkout in
# .github/workflows/pester.yml and script-analysis.yml.
#
# The step decides whether the rest of the job may be skipped: only when every file THIS event changed
# is Markdown, on a pull request update the base the run was merged with has gained nothing but Markdown
# since the previous head left it, AND the check run of the same job on the previous head commit concluded
# 'success'. A wrong "skip" lets code through untested -- or turns a failing pull request green -- so the
# rule is that unknown never skips: everything below that is not a clean yes must come out as
# docs_only=false.
#
# The script takes its two outside dependencies as seams, git and the GitHub API, so almost every case
# here is a fast in-process call with a canned answer; no network is used. The few things a canned
# answer cannot prove run for real: one scratch git repository (rename detection, NUL-separated names,
# a commit the clone does not have, and the base side of real merge commits, where a change made and
# reverted has to count) and one request against a loopback socket (the URL, the headers and the token
# handling of the real API call). Two Describes at the end pin what no other test would notice losing:
# the workflow wiring (the step id, the gate on every later step, the permission and the token) and the
# fact the whole skip rests on, that no code reads a tracked Markdown file.
# Every fixture is synthetic; nothing identifies a customer.

# Pester 5 runs this file's top-level code at discovery only; the code that runs the tests (BeforeAll,
# BeforeEach, It, the helpers below) sees strict mode only if it is set inside the file-level BeforeAll
# (measured: a Set-StrictMode at file scope alone does not reach it). Both are set.
Set-StrictMode -Version Latest

BeforeAll {
    Set-StrictMode -Version Latest
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:scopeScript = Join-Path $script:repoRoot 'tools/Get-CiChangeScope.ps1'
    $script:workflowDir = Join-Path $script:repoRoot '.github/workflows'
    $script:utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    $script:zeros = '0' * 40
    $script:previous = 'b' * 40
    $script:current = 'c' * 40
    $script:stranger = 'd' * 40
    # A pull request update the way GitHub shows it to the job: github.sha is a merge commit whose first
    # parent is the base branch as it is now and whose second parent is the new head; the base and the old
    # head have a merge base of their own.
    $script:mergeCommit = 'e' * 40
    $script:baseTip = 'a' * 40
    $script:fork = 'f' * 40

    function script:New-FakeGit {
        # Stands in for git: knows the commits in -Known, answers a diff with the NUL-separated -Changed and,
        # for the base side of a pull request update, a merge commit with the parents -Parent, a merge base
        # -MergeBase and a log that lists -BaseChanged. The -*Exit parameters make that one command fail.
        # Every call is recorded so a test can say what was asked.
        param(
            [string[]]$Known = @($script:previous, $script:current), [string[]]$Changed = @('README.md'), [int]$DiffExitCode = 0, [string]$FailWith = '',
            [string[]]$Parent = @($script:baseTip, $script:current), [string]$MergeBase = $script:fork, [string[]]$BaseChanged = @(),
            [int]$RevListExit = 0, [int]$MergeBaseExit = 0, [int]$LogExit = 0
        )
        $calls = [System.Collections.Generic.List[object]]::new()
        $runner = {
            param($Root, $Argument)
            $calls.Add([pscustomobject]@{ Root = $Root; Argument = @($Argument) })
            if ($FailWith) { throw $FailWith }
            switch ($Argument[0]) {
                'cat-file' {
                    $commit = $Argument[2] -replace '\^\{commit\}$', ''
                    return [pscustomobject]@{ ExitCode = $(if ($commit -in $Known) { 0 } else { 1 }); Output = ''; Error = '' }
                }
                'diff' {
                    $names = @($Changed | ForEach-Object { $_ + [char]0 }) -join ''
                    return [pscustomobject]@{ ExitCode = $DiffExitCode; Output = $names; Error = $(if ($DiffExitCode -ne 0) { 'fatal: bad object' } else { '' }) }
                }
                'rev-list' {
                    if ($RevListExit -ne 0) { return [pscustomobject]@{ ExitCode = $RevListExit; Output = ''; Error = 'fatal: simulated failure' } }
                    return [pscustomobject]@{ ExitCode = 0; Output = (@($Argument[-1]) + $Parent) -join ' '; Error = '' }
                }
                'merge-base' {
                    if ($MergeBaseExit -ne 0) { return [pscustomobject]@{ ExitCode = $MergeBaseExit; Output = ''; Error = 'fatal: simulated failure' } }
                    return [pscustomobject]@{ ExitCode = 0; Output = $MergeBase + "`n"; Error = '' }
                }
                'log' {
                    if ($LogExit -ne 0) { return [pscustomobject]@{ ExitCode = $LogExit; Output = ''; Error = 'fatal: simulated failure' } }
                    return [pscustomobject]@{ ExitCode = 0; Output = (@($BaseChanged | ForEach-Object { $_ + [char]0 }) -join ''); Error = '' }
                }
                default { throw "unexpected git call: $($Argument -join ' ')" }
            }
        }.GetNewClosure()
        [pscustomobject]@{ Runner = $runner; Calls = $calls }
    }
    function script:New-CheckRun {
        param([string]$Name = 'test', [string]$Status = 'completed', [object]$Conclusion = 'success', [object]$AppSlug = 'github-actions')
        [pscustomobject]@{ name = $Name; status = $Status; conclusion = $Conclusion; app = $(if ($null -eq $AppSlug) { $null } else { [pscustomobject]@{ slug = $AppSlug } }) }
    }
    function script:New-Answer {
        param([object[]]$Run = @(), [object]$Total = $null)
        [pscustomobject]@{ total_count = $(if ($null -eq $Total) { @($Run).Count } else { $Total }); check_runs = @($Run) }
    }
    function script:New-FakeReader {
        # Stands in for the API call: returns -Answer or throws -FailWith, and records every call.
        param([object]$Answer = $null, [string]$FailWith = '')
        $calls = [System.Collections.Generic.List[object]]::new()
        $block = {
            param($GitHubRepository, $Sha, $JobName, $Token, $ApiUrl)
            $calls.Add([pscustomobject]@{ GitHubRepository = $GitHubRepository; Sha = $Sha; JobName = $JobName; Token = $Token; ApiUrl = $ApiUrl })
            if ($FailWith) { throw $FailWith }
            return $Answer
        }.GetNewClosure()
        [pscustomobject]@{ Block = $block; Calls = $calls }
    }
    function script:Get-Scope {
        param(
            [string]$EventName = 'push', [string]$Action = '', [string]$Before = $script:previous, [string]$After = '', [string]$Sha = $script:current,
            $Git = $null, $Reader = $null, [string]$Token = 'token', [string]$GitHubRepository = 'acme/widgets', [string]$JobName = 'test',
            [string]$OutputFile = '', [string]$ApiUrl = 'https://api.github.com'
        )
        if ($null -eq $Git) { $Git = New-FakeGit }
        if ($null -eq $Reader) { $Reader = New-FakeReader -Answer (New-Answer -Run @(New-CheckRun)) }
        $arguments = @{
            EventName = $EventName; Action = $Action; Before = $Before; After = $After; Sha = $Sha; RepositoryRoot = 'C:\fake'
            OutputFile = $OutputFile; GitHubRepository = $GitHubRepository; JobName = $JobName; Token = $Token; ApiUrl = $ApiUrl
            GitRunner = $Git.Runner; CheckRunReader = $Reader.Block; PassThru = $true
        }
        & $script:scopeScript @arguments 6>$null
    }
    function script:Get-UpdateScope {
        # A pull request update the way GitHub sends it: before = the old head, after = the new head, sha = the merge commit.
        param($Git = $null, $Reader = $null, [string]$Before = $script:previous, [string]$After = $script:current, [string]$Sha = $script:mergeCommit)
        Get-Scope -EventName 'pull_request' -Action 'synchronize' -Before $Before -After $After -Sha $Sha -Git $Git -Reader $Reader
    }
    function script:Get-GitCall {
        param([Parameter(Mandatory)]$Git, [Parameter(Mandatory)][string]$Verb)
        @($Git.Calls | Where-Object { $_.Argument[0] -eq $Verb })
    }
}

Describe 'Get-CiChangeScope -- what changed' {
    It 'skips a Markdown-only change whose previous run passed, lists the files, and reads the previous head' {
        $git = New-FakeGit -Changed 'README.md', 'docs/Guide.MD', 'docs/deep/notes.md'
        $reader = New-FakeReader -Answer (New-Answer -Run @(New-CheckRun))
        $scope = Get-Scope -Git $git -Reader $reader

        $scope.DocsOnly | Should -BeTrue
        $scope.Files.Count | Should -Be 3
        foreach ($name in 'README.md', 'docs/Guide.MD', 'docs/deep/notes.md') { @($scope.Files) | Should -Contain $name }
        $scope.Reason | Should -BeLike "*all 3 changed file(s) are Markdown and the previous run of 'test' on bbbbbbbb succeeded*"
        $reader.Calls.Count | Should -Be 1
        $reader.Calls[0].Sha | Should -Be $script:previous -Because 'the run to read is the one on the previous head, not on the commit being tested'
        "$($reader.Calls[0].GitHubRepository) $($reader.Calls[0].JobName) $($reader.Calls[0].Token) $($reader.Calls[0].ApiUrl)" | Should -Be 'acme/widgets test token https://api.github.com'
    }

    It 'runs a change that touched code, says how many files are not Markdown, and never calls the API' {
        $reader = New-FakeReader -Answer (New-Answer -Run @(New-CheckRun))
        $mixed = Get-Scope -Git (New-FakeGit -Changed 'README.md', 'src/tool.ps1') -Reader $reader
        $code = Get-Scope -Git (New-FakeGit -Changed 'src/tool.ps1') -Reader $reader

        $mixed.DocsOnly | Should -BeFalse
        $mixed.Reason | Should -BeLike '*1 of 2 changed file(s) are not Markdown*'
        $code.DocsOnly | Should -BeFalse
        $reader.Calls.Count | Should -Be 0 -Because 'a code change does not depend on the API'
    }

    It 'runs a change of a file whose name only contains md, ends in md without a dot, or has another extension after it' {
        foreach ($name in 'notes.md.ps1', 'readmemd', 'guide.mdx', 'md', 'docs.markdown', 'archive.md.bak') {
            (Get-Scope -Git (New-FakeGit -Changed $name)).DocsOnly | Should -BeFalse -Because $name
        }
    }

    It 'asks git for the range between the two commits, a rename as two paths, and the names NUL-separated' {
        $git = New-FakeGit -Changed 'docs/my notes.md', "docs/uber-$([char]0x00FC).md"
        $scope = Get-Scope -Git $git

        $scope.DocsOnly | Should -BeTrue
        @($scope.Files) | Should -Contain 'docs/my notes.md'
        @($scope.Files) | Should -Contain "docs/uber-$([char]0x00FC).md"
        $diff = @(Get-GitCall -Git $git -Verb diff)
        $diff.Count | Should -Be 1
        ($diff[0].Argument -join ' ') | Should -Be "diff --name-only --no-renames -z $($script:previous) $($script:current) --"
    }

    It 'runs when git lists no changed file at all' {
        $scope = Get-Scope -Git (New-FakeGit -Changed @())
        $scope.DocsOnly | Should -BeFalse -Because 'an empty list is nothing to skip on'
        $scope.Reason | Should -BeLike '*lists no changed file*'
    }
}

Describe 'Get-CiChangeScope -- unknown never skips' {
    It 'runs the first push of a branch: the before commit is all zeros' {
        $git = New-FakeGit
        $reader = New-FakeReader -Answer (New-Answer -Run @(New-CheckRun))
        $scope = Get-Scope -Before $script:zeros -Git $git -Reader $reader
        $scope.DocsOnly | Should -BeFalse
        $scope.Reason | Should -BeLike '*all zeros*'
        $git.Calls.Count | Should -Be 0
        $reader.Calls.Count | Should -Be 0
    }

    It 'runs when the before commit or the head commit is not in the clone (a force-pushed away head)' {
        $noBefore = Get-Scope -Git (New-FakeGit -Known @($script:current))
        $noHead = Get-Scope -Git (New-FakeGit -Known @($script:previous))
        foreach ($scope in @($noBefore, $noHead)) {
            $scope.DocsOnly | Should -BeFalse
            $scope.Reason | Should -BeLike '*is not in this clone*'
        }
    }

    It 'runs on anything that is not a lower-case commit id, and never hands it to git or the API' {
        $git = New-FakeGit
        $reader = New-FakeReader -Answer (New-Answer -Run @(New-CheckRun))
        foreach ($bad in @('', 'abc', 'HEAD~1', '--output=evil.txt', $script:previous.ToUpperInvariant(), "$($script:previous) ")) {
            $scope = Get-Scope -Before $bad -Git $git -Reader $reader
            $scope.DocsOnly | Should -BeFalse -Because "before '$bad'"
            $scope.Reason | Should -BeLike '*is not a commit id*' -Because "before '$bad'"
        }
        (Get-Scope -Sha 'HEAD' -Git $git -Reader $reader).Reason | Should -BeLike "*'HEAD' is not a commit id*"
        $git.Calls.Count | Should -Be 0
        $reader.Calls.Count | Should -Be 0
    }

    It 'runs when git fails, whichever way, without failing the step' {
        $thrown = Get-Scope -Git (New-FakeGit -FailWith 'git is not installed')
        $failed = Get-Scope -Git (New-FakeGit -DiffExitCode 128)
        $thrown.DocsOnly | Should -BeFalse
        $thrown.Reason | Should -BeLike '*could not decide (git is not installed)*'
        $failed.DocsOnly | Should -BeFalse
        $failed.Reason | Should -BeLike '*could not decide (git diff exited with 128*'
    }
}

Describe 'Get-CiChangeScope -- which event is compared' {
    It 'compares a pull request update from before to after, and reads only the base side from the merge commit in github.sha' {
        $git = New-FakeGit -Known @($script:previous, $script:current)
        $scope = Get-UpdateScope -Git $git
        $scope.DocsOnly | Should -BeTrue -Because $scope.Reason
        $diff = @(Get-GitCall -Git $git -Verb diff)
        ($diff[0].Argument[4], $diff[0].Argument[5]) -join ' ' | Should -Be "$($script:previous) $($script:current)" -Because 'the files changed are the head before against the head after, never the merge commit'
        @(Get-GitCall -Git $git -Verb 'rev-list')[0].Argument[-1] | Should -Be $script:mergeCommit
    }

    It 'compares a push from before to github.sha, and ignores the after field' {
        $git = New-FakeGit -Known @($script:previous, $script:current)
        $scope = Get-Scope -EventName 'push' -Before $script:previous -After $script:stranger -Sha $script:current -Git $git
        $scope.DocsOnly | Should -BeTrue
        $diff = @(Get-GitCall -Git $git -Verb diff)
        ($diff[0].Argument[4], $diff[0].Argument[5]) -join ' ' | Should -Be "$($script:previous) $($script:current)"
    }

    It 'always runs a pull request that was opened or reopened, and any other event, without asking git or the API' {
        $git = New-FakeGit
        $reader = New-FakeReader -Answer (New-Answer -Run @(New-CheckRun))
        $cases = @(
            @{ EventName = 'pull_request'; Action = 'opened' }, @{ EventName = 'pull_request'; Action = 'reopened' }, @{ EventName = 'pull_request'; Action = '' },
            @{ EventName = 'workflow_dispatch'; Action = '' }, @{ EventName = 'schedule'; Action = '' }, @{ EventName = 'pull_request_target'; Action = 'synchronize' }, @{ EventName = ''; Action = '' }
        )
        foreach ($case in $cases) {
            $scope = Get-Scope -EventName $case.EventName -Action $case.Action -After $script:current -Git $git -Reader $reader
            $scope.DocsOnly | Should -BeFalse -Because "event '$($case.EventName)' action '$($case.Action)'"
            $scope.Reason | Should -BeLike '*always tested in full*'
        }
        $git.Calls.Count | Should -Be 0
        $reader.Calls.Count | Should -Be 0
    }
}

Describe 'Get-CiChangeScope -- a pull request update also needs a quiet base' {
    It 'skips when the base has not moved, and asks git for the parents, the merge base and the log of the range, in that order' {
        $git = New-FakeGit
        $reader = New-FakeReader -Answer (New-Answer -Run @(New-CheckRun))
        $scope = Get-UpdateScope -Git $git -Reader $reader

        $scope.DocsOnly | Should -BeTrue -Because $scope.Reason
        $scope.Reason | Should -BeLike "*all 1 changed file(s) are Markdown, the base has not moved since the previous head left it, and the previous run of 'test' on bbbbbbbb succeeded*"
        $asked = @($git.Calls | Where-Object { $_.Argument[0] -in 'rev-list', 'merge-base', 'log' } | ForEach-Object { $_.Argument -join ' ' })
        $asked | Should -Be @(
            "rev-list --parents -n 1 $($script:mergeCommit)",
            "merge-base $($script:previous) $($script:baseTip)",
            "log --format= --name-only --no-renames -c -z $($script:fork)..$($script:baseTip) --")
        $reader.Calls[0].Sha | Should -Be $script:previous
    }

    It 'skips when the base moved by Markdown only' {
        $scope = Get-UpdateScope -Git (New-FakeGit -BaseChanged 'README.md', 'docs/Guide.MD', 'docs/deep/notes.md')
        $scope.DocsOnly | Should -BeTrue -Because $scope.Reason
        $scope.Reason | Should -BeLike '*the base moved by Markdown only (3 file(s) between ffffffff and aaaaaaaa)*'
    }

    It 'runs when the base gained a file that is not Markdown, says which, and never calls the API' {
        $reader = New-FakeReader -Answer (New-Answer -Run @(New-CheckRun))
        $scope = Get-UpdateScope -Git (New-FakeGit -BaseChanged 'README.md', 'src/tool.ps1', 'src/tool.ps1') -Reader $reader
        $scope.DocsOnly | Should -BeFalse
        $scope.Reason | Should -BeLike '*all 1 changed file(s) are Markdown, but the base gained 1 file(s) that are not Markdown between ffffffff and aaaaaaaa (for example src/tool.ps1)*'
        foreach ($name in 'notes.md.ps1', 'guide.mdx', 'readmemd') {
            (Get-UpdateScope -Git (New-FakeGit -BaseChanged $name)).DocsOnly | Should -BeFalse -Because $name
        }
        $reader.Calls.Count | Should -Be 0 -Because 'the base is checked before the API is asked'
    }

    It 'runs, with git''s own words, when the parents, the merge base or the log cannot be read' {
        $revList = Get-UpdateScope -Git (New-FakeGit -RevListExit 128)
        $mergeBase = Get-UpdateScope -Git (New-FakeGit -MergeBaseExit 1)
        $log = Get-UpdateScope -Git (New-FakeGit -LogExit 128)
        foreach ($scope in $revList, $mergeBase, $log) { $scope.DocsOnly | Should -BeFalse }
        $revList.Reason | Should -BeLike '*could not decide (git rev-list exited with 128: fatal: simulated failure)*'
        $mergeBase.Reason | Should -BeLike '*could not decide (git merge-base exited with 1: fatal: simulated failure)*'
        $log.Reason | Should -BeLike '*could not decide (git log exited with 128: fatal: simulated failure)*'
    }

    It 'runs when the merge commit does not have exactly two parents' {
        $none = Get-UpdateScope -Git (New-FakeGit -Parent @())
        $one = Get-UpdateScope -Git (New-FakeGit -Parent @($script:current))
        $three = Get-UpdateScope -Git (New-FakeGit -Parent @($script:baseTip, $script:current, $script:stranger))
        foreach ($scope in $none, $one, $three) { $scope.DocsOnly | Should -BeFalse }
        $none.Reason | Should -BeLike '*the merge commit eeeeeeee has 0 parent(s), not two*'
        $one.Reason | Should -BeLike '*the merge commit eeeeeeee has 1 parent(s), not two*'
        $three.Reason | Should -BeLike '*the merge commit eeeeeeee has 3 parent(s), not two*'
    }

    It 'runs when the second parent of the merge commit is not the new head' {
        $git = New-FakeGit -Parent @($script:baseTip, $script:stranger)
        $scope = Get-UpdateScope -Git $git
        $scope.DocsOnly | Should -BeFalse
        $scope.Reason | Should -BeLike '*the second parent of the merge commit eeeeeeee is not the new head cccccccc*'
        @(Get-GitCall -Git $git -Verb 'merge-base').Count | Should -Be 0 -Because 'a merge commit that is not this head says nothing about this head'
    }

    It 'runs when git prints something that is not a commit id as a parent or as the merge base' {
        $parent = Get-UpdateScope -Git (New-FakeGit -Parent @('--output=evil', $script:current))
        $mergeBase = Get-UpdateScope -Git (New-FakeGit -MergeBase 'no merge base')
        $parent.DocsOnly | Should -BeFalse
        $parent.Reason | Should -BeLike "*git rev-list printed '--output=evil' as a parent*"
        $mergeBase.DocsOnly | Should -BeFalse
        $mergeBase.Reason | Should -BeLike "*git merge-base printed 'no merge base'*"
    }

    It 'runs, asking git and the API nothing, when the merge commit in github.sha is not a commit id' {
        $git = New-FakeGit
        $reader = New-FakeReader -Answer (New-Answer -Run @(New-CheckRun))
        foreach ($bad in '', 'HEAD', 'abc') {
            $scope = Get-UpdateScope -Sha $bad -Git $git -Reader $reader
            $scope.DocsOnly | Should -BeFalse -Because "sha '$bad'"
            $scope.Reason | Should -BeLike '*is not a commit id*' -Because "sha '$bad'"
        }
        $git.Calls.Count | Should -Be 0
        $reader.Calls.Count | Should -Be 0
    }

    It 'looks at the base for a pull request update that is Markdown only, and for nothing else: not for a push, not for a change of code' {
        $push = New-FakeGit
        $null = Get-Scope -Git $push
        (@($push.Calls | ForEach-Object { $_.Argument[0] }) -join ',') | Should -Be 'cat-file,cat-file,diff'
        $code = New-FakeGit -Changed 'src/tool.ps1'
        $null = Get-UpdateScope -Git $code
        (@($code.Calls | ForEach-Object { $_.Argument[0] }) -join ',') | Should -Be 'cat-file,cat-file,diff'
    }

    It 'names both the base and the previous run when it does not skip' {
        $reader = New-FakeReader -Answer (New-Answer -Run @(New-CheckRun -Conclusion 'failure'))
        $scope = Get-UpdateScope -Git (New-FakeGit) -Reader $reader
        $scope.DocsOnly | Should -BeFalse
        $scope.Reason | Should -BeLike "*all 1 changed file(s) are Markdown, the base has not moved since the previous head left it, but the previous run of 'test' on bbbbbbbb is completed (failure)*"
    }
}

Describe 'Get-CiChangeScope -- the previous run must have passed' {
    BeforeAll {
        function script:Get-ScopeWith {
            param([object]$Answer = $null, [string]$FailWith = '', [string]$Token = 'token', [string]$GitHubRepository = 'acme/widgets', [string]$JobName = 'test')
            $reader = New-FakeReader -Answer $Answer -FailWith $FailWith
            $scope = Get-Scope -Reader $reader -Token $Token -GitHubRepository $GitHubRepository -JobName $JobName
            [pscustomobject]@{ Scope = $scope; Reader = $reader }
        }
    }

    It 'skips when the previous run of this job concluded success' {
        $result = Get-ScopeWith -Answer (New-Answer -Run @(New-CheckRun -Conclusion 'success'))
        $result.Scope.DocsOnly | Should -BeTrue
    }

    It 'runs when the previous run failed or was cancelled, and says which' {
        $failed = Get-ScopeWith -Answer (New-Answer -Run @(New-CheckRun -Conclusion 'failure'))
        $cancelled = Get-ScopeWith -Answer (New-Answer -Run @(New-CheckRun -Conclusion 'cancelled'))
        $failed.Scope.DocsOnly | Should -BeFalse
        $failed.Scope.Reason | Should -BeLike "*all 1 changed file(s) are Markdown, but the previous run of 'test' on bbbbbbbb is completed (failure)*"
        $cancelled.Scope.DocsOnly | Should -BeFalse
        $cancelled.Scope.Reason | Should -BeLike '*is completed (cancelled)*'
    }

    It 'runs when the previous run is still going or has no conclusion yet' {
        $running = Get-ScopeWith -Answer (New-Answer -Run @(New-CheckRun -Status 'in_progress' -Conclusion $null))
        $queued = Get-ScopeWith -Answer (New-Answer -Run @(New-CheckRun -Status 'queued' -Conclusion $null))
        $noConclusion = Get-ScopeWith -Answer (New-Answer -Run @(New-CheckRun -Status 'completed' -Conclusion $null))
        $notCompleted = Get-ScopeWith -Answer (New-Answer -Run @(New-CheckRun -Status 'in_progress' -Conclusion 'success'))
        $running.Scope.DocsOnly | Should -BeFalse
        $running.Scope.Reason | Should -BeLike '*is in_progress (no conclusion yet)*'
        $queued.Scope.DocsOnly | Should -BeFalse
        $noConclusion.Scope.DocsOnly | Should -BeFalse
        $notCompleted.Scope.DocsOnly | Should -BeFalse -Because 'a conclusion on a run that is not completed is not to be trusted'
    }

    It 'runs on every conclusion that is not success' {
        foreach ($conclusion in 'skipped', 'neutral', 'timed_out', 'action_required', 'stale', 'startup_failure') {
            (Get-ScopeWith -Answer (New-Answer -Run @(New-CheckRun -Conclusion $conclusion))).Scope.DocsOnly | Should -BeFalse -Because $conclusion
        }
    }

    It 'runs when there is no check run of that name, or only one from another job or another app' {
        $none = Get-ScopeWith -Answer (New-Answer -Run @())
        $otherJob = Get-ScopeWith -Answer (New-Answer -Run @(New-CheckRun -Name 'analyze'))
        $otherApp = Get-ScopeWith -Answer (New-Answer -Run @(New-CheckRun -AppSlug 'some-other-ci'))
        $noApp = Get-ScopeWith -Answer (New-Answer -Run @(New-CheckRun -AppSlug $null))
        $none.Scope.DocsOnly | Should -BeFalse
        $none.Scope.Reason | Should -BeLike "*there is no check run named 'test' from GitHub Actions on bbbbbbbb*"
        foreach ($result in @($otherJob, $otherApp, $noApp)) { $result.Scope.DocsOnly | Should -BeFalse }
    }

    It 'runs when several check runs of that name disagree, in whatever order they are listed, and skips when they agree' {
        $success = New-CheckRun -Conclusion 'success'
        $failure = New-CheckRun -Conclusion 'failure'
        $orders = @{
            'success, failure' = @($success, $failure); 'failure, success' = @($failure, $success)
            'success, failure, success' = @($success, $failure, $success); 'failure, success, success' = @($failure, $success, $success)
        }
        foreach ($label in $orders.Keys) {
            (Get-ScopeWith -Answer (New-Answer -Run $orders[$label])).Scope.DocsOnly | Should -BeFalse -Because "the runs are listed as: $label"
        }
        (Get-ScopeWith -Answer (New-Answer -Run @($success, $success))).Scope.DocsOnly | Should -BeTrue
    }

    It 'runs when the API call throws, with the reason' {
        $result = Get-ScopeWith -FailWith 'The remote server returned an error: (403) Forbidden.'
        $result.Scope.DocsOnly | Should -BeFalse
        $result.Scope.Reason | Should -BeLike '*could not be read (The remote server returned an error: (403) Forbidden.)*'
    }

    It 'runs, without calling the API, when there is no token, no usable repository name or no job name' {
        $answer = New-Answer -Run @(New-CheckRun)
        $noToken = Get-ScopeWith -Answer $answer -Token ''
        $badRepository = Get-ScopeWith -Answer $answer -GitHubRepository 'not-a-repository'
        $noJob = Get-ScopeWith -Answer $answer -JobName ''
        $noToken.Scope.DocsOnly | Should -BeFalse
        $noToken.Scope.Reason | Should -BeLike '*there is no token*'
        $badRepository.Scope.DocsOnly | Should -BeFalse
        $noJob.Scope.DocsOnly | Should -BeFalse
        foreach ($result in @($noToken, $badRepository, $noJob)) { $result.Reader.Calls.Count | Should -Be 0 }
    }

    It 'runs when the answer lists fewer check runs than it counts, or is not a list of check runs at all' {
        $truncated = Get-ScopeWith -Answer (New-Answer -Run @(New-CheckRun) -Total 3)
        $noList = Get-ScopeWith -Answer ([pscustomobject]@{ total_count = 1 })
        $nothing = Get-ScopeWith -Answer $null
        $array = Get-ScopeWith -Answer @((New-Answer -Run @(New-CheckRun)), (New-Answer -Run @(New-CheckRun)))
        $truncated.Scope.DocsOnly | Should -BeFalse
        $truncated.Scope.Reason | Should -BeLike '*lists 1 of 3 check runs*'
        foreach ($result in @($noList, $nothing, $array)) { $result.Scope.DocsOnly | Should -BeFalse }
    }
}

Describe 'Get-CiChangeScope -- the environment GitHub sets' {
    BeforeAll {
        function script:Invoke-ScopeWithEnvironment {
            # Runs the script with the event fields only, as the workflow does, and the process environment as a
            # runner would have it. A value of $null removes the variable for the run; every variable is put back.
            param([Parameter(Mandatory)][hashtable]$Environment, [Parameter(Mandatory)]$Reader)
            $saved = @{}
            foreach ($name in $Environment.Keys) { $saved[$name] = [System.Environment]::GetEnvironmentVariable($name) }
            try {
                foreach ($name in $Environment.Keys) { [System.Environment]::SetEnvironmentVariable($name, $Environment[$name]) }
                & $script:scopeScript -EventName push -Before $script:previous -Sha $script:current -RepositoryRoot 'C:\fake' -GitRunner (New-FakeGit).Runner -CheckRunReader $Reader.Block -PassThru 6>$null
            } finally {
                foreach ($name in $saved.Keys) { [System.Environment]::SetEnvironmentVariable($name, $saved[$name]) }
            }
        }
    }

    It 'takes the repository, the job, the token, the API URL and the output file from the environment when they are not given' {
        $file = Join-Path $TestDrive ('env-output-' + [guid]::NewGuid().ToString('N'))
        $reader = New-FakeReader -Answer (New-Answer -Run @(New-CheckRun -Name 'analyze'))
        $scope = Invoke-ScopeWithEnvironment -Reader $reader -Environment @{
            GITHUB_REPOSITORY = 'acme/widgets'; GITHUB_JOB = 'analyze'; GITHUB_TOKEN = 'env-token'
            GITHUB_API_URL = 'https://ghe.example.invalid/api/v3'; GITHUB_OUTPUT = $file
        }

        $scope.DocsOnly | Should -BeTrue -Because $scope.Reason
        $reader.Calls.Count | Should -Be 1
        "$($reader.Calls[0].GitHubRepository) $($reader.Calls[0].JobName) $($reader.Calls[0].Token) $($reader.Calls[0].ApiUrl)" | Should -Be 'acme/widgets analyze env-token https://ghe.example.invalid/api/v3'
        [System.IO.File]::ReadAllText($file) | Should -Be "docs_only=true`n"
    }

    It 'asks api.github.com when GitHub names no API URL, and runs in full, asking nobody, when it names no token' {
        $reader = New-FakeReader -Answer (New-Answer -Run @(New-CheckRun))
        $null = Invoke-ScopeWithEnvironment -Reader $reader -Environment @{ GITHUB_REPOSITORY = 'acme/widgets'; GITHUB_JOB = 'test'; GITHUB_TOKEN = 'token'; GITHUB_API_URL = $null; GITHUB_OUTPUT = $null }
        $reader.Calls[0].ApiUrl | Should -Be 'https://api.github.com'

        $silent = New-FakeReader -Answer (New-Answer -Run @(New-CheckRun))
        $scope = Invoke-ScopeWithEnvironment -Reader $silent -Environment @{ GITHUB_REPOSITORY = 'acme/widgets'; GITHUB_JOB = 'test'; GITHUB_TOKEN = $null; GITHUB_API_URL = $null; GITHUB_OUTPUT = $null }
        $scope.DocsOnly | Should -BeFalse
        $silent.Calls.Count | Should -Be 0
    }
}

Describe 'Get-CiChangeScope -- what it logs' {
    It 'prints the event, the action and the before / after / sha values it received before it judges anything, empty ones as (empty)' {
        $arguments = @{
            EventName = 'pull_request'; Action = 'synchronize'; Before = $script:previous; After = ''; Sha = $script:mergeCommit; RepositoryRoot = 'C:\fake'; OutputFile = ''
            GitHubRepository = 'acme/widgets'; JobName = 'test'; Token = 'token'; GitRunner = (New-FakeGit).Runner; CheckRunReader = (New-FakeReader).Block
        }
        $lines = @(& $script:scopeScript @arguments 6>&1 | ForEach-Object { [string]$_ })
        $lines[0] | Should -Be "Scope inputs: event=pull_request action=synchronize before=$($script:previous) after=(empty) sha=$($script:mergeCommit)"
        $lines[1] | Should -BeLike "Not a documentation-only change: '' is not a commit id*" -Because 'the inputs are printed first, then the verdict'

        $push = @(& $script:scopeScript -EventName push -Before $script:previous -Sha $script:current -RepositoryRoot 'C:\fake' -OutputFile '' -GitRunner (New-FakeGit).Runner -CheckRunReader (New-FakeReader).Block 6>&1 | ForEach-Object { [string]$_ })
        $push[0] | Should -Be "Scope inputs: event=push action=(empty) before=$($script:previous) after=(empty) sha=$($script:current)"
    }

    It 'prints what the merge commit looked like and how far the base side got, whichever way it ended' {
        $print = {
            param($Git)
            @(& $script:scopeScript -EventName pull_request -Action synchronize -Before $script:previous -After $script:current -Sha $script:mergeCommit -RepositoryRoot 'C:\fake' -OutputFile '' `
                    -GitHubRepository acme/widgets -JobName test -Token token -GitRunner $Git.Runner -CheckRunReader (New-FakeReader -Answer (New-Answer -Run @(New-CheckRun))).Block 6>&1 | ForEach-Object { [string]$_ })
        }
        $whole = & $print (New-FakeGit -BaseChanged 'README.md', 'docs/a.md')
        $whole | Should -Contain 'Base side: merge commit eeeeeeee, parents: aaaaaaaa cccccccc; merge base ffffffff; 2 file(s) in that range'
        $oneParent = & $print (New-FakeGit -Parent @($script:current))
        $oneParent | Should -Contain 'Base side: merge commit eeeeeeee, parents: cccccccc'
        $failed = & $print (New-FakeGit -LogExit 128)
        $failed | Should -Contain 'Base side: merge commit eeeeeeee, parents: aaaaaaaa cccccccc; merge base ffffffff'
    }
}

Describe 'Get-CiChangeScope -- the step output' {
    It 'appends docs_only=true or docs_only=false to the output file and keeps what was there' {
        $file = Join-Path $TestDrive ('output-' + [guid]::NewGuid().ToString('N'))
        [System.IO.File]::WriteAllText($file, "earlier=1`n", $script:utf8NoBom)
        $null = Get-Scope -OutputFile $file
        $null = Get-Scope -Before $script:zeros -OutputFile $file
        (@(Get-Content -LiteralPath $file)) -join '|' | Should -Be 'earlier=1|docs_only=true|docs_only=false'
    }

    It 'writes nothing and does not fail when there is no output file, or when it cannot be written' {
        { $null = Get-Scope -OutputFile '' } | Should -Not -Throw
        (Get-Scope -OutputFile $TestDrive).DocsOnly | Should -BeTrue -Because 'a directory cannot be appended to; the verdict still stands'
    }

    It 'exits 0 whatever it decided, so a failure to decide is a full run and not a failed job' {
        $global:LASTEXITCODE = 99
        $null = Get-Scope
        $global:LASTEXITCODE | Should -Be 0
        $global:LASTEXITCODE = 99
        $null = Get-Scope -Before $script:zeros
        $global:LASTEXITCODE | Should -Be 0
        $global:LASTEXITCODE = 99
        $null = Get-Scope -Git (New-FakeGit -FailWith 'git is not installed')
        $global:LASTEXITCODE | Should -Be 0
    }
}

Describe 'Get-CiChangeScope -- the real GitHub request' {
    BeforeAll {
        # A loopback socket that answers one request and keeps what it was sent: the real API call runs against it.
        function script:Start-OneShotServer {
            param([Parameter(Mandatory)][string]$Body)
            $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
            $listener.Start()
            $state = [hashtable]::Synchronized(@{ Request = '' })
            $worker = [powershell]::Create()
            [void]$worker.AddScript({
                    param($Listener, $State, $Body)
                    $client = $Listener.AcceptTcpClient()
                    $stream = $client.GetStream()
                    $buffer = [byte[]]::new(8192)
                    $text = ''
                    while (-not $text.Contains("`r`n`r`n")) {
                        $count = $stream.Read($buffer, 0, $buffer.Length)
                        if ($count -le 0) { break }
                        $text += [System.Text.Encoding]::ASCII.GetString($buffer, 0, $count)
                    }
                    $State.Request = $text
                    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Body)
                    $head = "HTTP/1.1 200 OK`r`nContent-Type: application/json`r`nContent-Length: $($bytes.Length)`r`nConnection: close`r`n`r`n"
                    $headBytes = [System.Text.Encoding]::ASCII.GetBytes($head)
                    $stream.Write($headBytes, 0, $headBytes.Length)
                    $stream.Write($bytes, 0, $bytes.Length)
                    $stream.Flush()
                    $client.Close()
                }).AddArgument($listener).AddArgument($state).AddArgument($Body)
            $pending = $worker.BeginInvoke()
            [pscustomobject]@{ Port = $listener.LocalEndpoint.Port; State = $state; Listener = $listener; Worker = $worker; Pending = $pending }
        }
    }

    It 'asks for the check runs of the previous head by job name, with the token as a bearer header, and trusts a success answer' {
        $body = '{"total_count":1,"check_runs":[{"name":"test","status":"completed","conclusion":"success","app":{"slug":"github-actions"}}]}'
        $server = Start-OneShotServer -Body $body
        try {
            $arguments = @{
                EventName = 'push'; Before = $script:previous; Sha = $script:current; RepositoryRoot = 'C:\fake'; OutputFile = ''
                GitHubRepository = 'acme/widgets'; JobName = 'test'; Token = 'secret-token'; ApiUrl = "http://127.0.0.1:$($server.Port)"
                GitRunner = (New-FakeGit).Runner; PassThru = $true
            }
            $scope = & $script:scopeScript @arguments 6>$null
            # Bounded: a script that never asks leaves the server waiting for a request, and that has to fail the test, not hang it.
            $served = $server.Pending.AsyncWaitHandle.WaitOne(10000)
        } finally {
            $server.Listener.Stop()
            [void]$server.Pending.AsyncWaitHandle.WaitOne(10000)
            $server.Worker.Dispose()
        }

        $served | Should -BeTrue -Because "the script sent a request ($($scope.Reason))"
        $scope.DocsOnly | Should -BeTrue -Because $scope.Reason
        $request = [string]$server.State.Request
        $request.StartsWith("GET /repos/acme/widgets/commits/$($script:previous)/check-runs?check_name=test&per_page=100 HTTP/1.1") | Should -BeTrue -Because $request
        $request | Should -BeLike '*Authorization: Bearer secret-token*'
        $request | Should -BeLike '*Accept: application/vnd.github+json*'
        $request | Should -BeLike '*X-GitHub-Api-Version: 2022-11-28*'
    }

    It 'does not send the token to a URL that is not https, loopback aside, and runs in full' {
        $arguments = @{
            EventName = 'push'; Before = $script:previous; Sha = $script:current; RepositoryRoot = 'C:\fake'; OutputFile = ''
            GitHubRepository = 'acme/widgets'; JobName = 'test'; Token = 'secret-token'; ApiUrl = 'http://api.example.invalid'
            GitRunner = (New-FakeGit).Runner; PassThru = $true
        }
        $scope = & $script:scopeScript @arguments 6>$null
        $scope.DocsOnly | Should -BeFalse
        $scope.Reason | Should -BeLike '*is not https, so the token is not sent*'
    }
}

Describe 'Get-CiChangeScope -- with real git' {
    BeforeAll {
        # One scratch repository, built by a single git fast-import (one process for every commit):
        #   master:  c0 -- d1 (README.md) -- d2 (src/tool.ps1 changed) -- d3 (src/tool.ps1 changed back)
        #   pr:      c0 -- p1 -- p2 (docs only: README.md and three files under docs/, one with a space, one with a umlaut)
        #   rename:  p2 -- p3 (src/tool.ps1 renamed to src/tool.md)
        #   side:    c0 -- s1 (docs/side.md); e1 = a merge of s1 into d1 that adds src/evil.ps1 by itself
        #   merge commits shaped like GitHub's refs/pull/N/merge, first parent the base, second parent the head p2:
        #   (d1, p2), (d3, p2) and (e1, p2).
        function script:Add-ImportCommit {
            param(
                [Parameter(Mandatory)][System.Text.StringBuilder]$Stream, [Parameter(Mandatory)][string]$Ref, [Parameter(Mandatory)][int]$Mark,
                [int]$From = 0, [int]$Merge = 0, [hashtable]$Write = @{}, [hashtable]$Rename = @{}
            )
            $message = "commit $Mark"
            [void]$Stream.Append("commit $Ref`nmark :$Mark`ncommitter Scratch <scratch@example.invalid> $(1700000000 + $Mark) +0000`ndata $($message.Length)`n$message`n")
            if ($From -gt 0) { [void]$Stream.Append("from :$From`n") }
            if ($Merge -gt 0) { [void]$Stream.Append("merge :$Merge`n") }
            foreach ($path in $Write.Keys) {
                $text = [string]$Write[$path]
                [void]$Stream.Append("M 100644 inline $path`ndata $($text.Length)`n$text`n")
            }
            foreach ($old in $Rename.Keys) { [void]$Stream.Append("R $old $($Rename[$old])`n") }
            [void]$Stream.Append("`n")
        }
        function script:Invoke-FastImport {
            param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][string]$Stream, [Parameter(Mandatory)][string]$MarksFile)
            $start = [System.Diagnostics.ProcessStartInfo]::new()
            $start.FileName = (Get-Command git -ErrorAction Stop).Source
            $start.UseShellExecute = $false
            $start.RedirectStandardInput = $true
            $start.RedirectStandardOutput = $true
            $start.RedirectStandardError = $true
            foreach ($item in '-C', $Repository, 'fast-import', '--quiet', "--export-marks=$MarksFile") { [void]$start.ArgumentList.Add($item) }
            $process = [System.Diagnostics.Process]::new()
            $process.StartInfo = $start
            [void]$process.Start()
            $out = $process.StandardOutput.ReadToEndAsync()
            $err = $process.StandardError.ReadToEndAsync()
            $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes($Stream)
            $process.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
            $process.StandardInput.Close()
            if (-not $process.WaitForExit(60000)) { $process.Kill($true); throw 'git fast-import did not finish' }
            if ($process.ExitCode -ne 0) { throw "git fast-import exited with $($process.ExitCode): $($err.Result) $($out.Result)" }
        }
    }

    It 'reads a Markdown-only range, a rename, a missing commit, an empty range and the base side of real merge commits, a change made and reverted and a file added by a merge itself included' {
        $repo = Join-Path $TestDrive ('repo-' + [guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $repo -Force)
        & git -C $repo init -q 2>&1 | Out-Null
        $unicode = "docs/uber-$([char]0x00FC).md"
        $stream = [System.Text.StringBuilder]::new()
        Add-ImportCommit -Stream $stream -Ref refs/heads/master -Mark 1 -Write @{ 'src/tool.ps1' = '# code'; 'README.md' = 'readme' }
        Add-ImportCommit -Stream $stream -Ref refs/heads/pr -Mark 2 -From 1 -Write @{ 'README.md' = 'pr one' }
        Add-ImportCommit -Stream $stream -Ref refs/heads/pr -Mark 3 -From 2 -Write @{ 'README.md' = 'pr two'; 'docs/Guide.MD' = 'upper'; 'docs/my notes.md' = 'space'; $unicode = 'unicode' }
        Add-ImportCommit -Stream $stream -Ref refs/heads/rename -Mark 4 -From 3 -Rename @{ 'src/tool.ps1' = 'src/tool.md' }
        Add-ImportCommit -Stream $stream -Ref refs/heads/master -Mark 5 -From 1 -Write @{ 'README.md' = 'master docs' }
        Add-ImportCommit -Stream $stream -Ref refs/heads/master -Mark 6 -From 5 -Write @{ 'src/tool.ps1' = '# code changed' }
        Add-ImportCommit -Stream $stream -Ref refs/heads/master -Mark 7 -From 6 -Write @{ 'src/tool.ps1' = '# code' }
        Add-ImportCommit -Stream $stream -Ref refs/heads/merge-docs -Mark 8 -From 5 -Merge 3
        Add-ImportCommit -Stream $stream -Ref refs/heads/merge-reverted -Mark 9 -From 7 -Merge 3
        Add-ImportCommit -Stream $stream -Ref refs/heads/side -Mark 10 -From 1 -Write @{ 'docs/side.md' = 'side' }
        Add-ImportCommit -Stream $stream -Ref refs/heads/master-evil -Mark 11 -From 5 -Merge 10 -Write @{ 'src/evil.ps1' = '# added by the merge commit itself' }
        Add-ImportCommit -Stream $stream -Ref refs/heads/merge-evil -Mark 12 -From 11 -Merge 3
        $marks = Join-Path $TestDrive ('marks-' + [guid]::NewGuid().ToString('N') + '.txt')
        Invoke-FastImport -Repository $repo -Stream $stream.ToString() -MarksFile $marks
        $id = @{}
        foreach ($line in [System.IO.File]::ReadAllLines($marks)) {
            $pair = $line.Split(' ')
            $id[[int]$pair[0].TrimStart(':')] = $pair[1]
        }

        $reader = New-FakeReader -Answer (New-Answer -Run @(New-CheckRun))
        $push = { param($Before, $Tip) & $script:scopeScript -EventName push -Before $Before -Sha $Tip -RepositoryRoot $repo -OutputFile '' -GitHubRepository acme/widgets -JobName test -Token token -CheckRunReader $reader.Block -PassThru 6>$null }
        $update = { param($MergeCommit) & $script:scopeScript -EventName pull_request -Action synchronize -Before $id[2] -After $id[3] -Sha $MergeCommit -RepositoryRoot $repo -OutputFile '' -GitHubRepository acme/widgets -JobName test -Token token -CheckRunReader $reader.Block -PassThru 6>$null }

        $docsOnly = & $push $id[1] $id[3]
        $docsOnly.DocsOnly | Should -BeTrue -Because $docsOnly.Reason
        $docsOnly.Files.Count | Should -Be 4
        foreach ($name in 'README.md', 'docs/Guide.MD', 'docs/my notes.md', $unicode) { @($docsOnly.Files) | Should -Contain $name }

        $rename = & $push $id[3] $id[4]
        $rename.DocsOnly | Should -BeFalse -Because 'git would list only src/tool.md if renames were detected'
        $rename.Files.Count | Should -Be 2
        foreach ($name in 'src/tool.md', 'src/tool.ps1') { @($rename.Files) | Should -Contain $name }

        (& $push ('ab' * 20) $id[3]).Reason | Should -BeLike '*is not in this clone*'
        (& $push $id[3] $id[3]).Reason | Should -BeLike '*lists no changed file*'

        # The base moved from c0 to d1 (Markdown only): the pull request update can still skip.
        $quiet = & $update $id[8]
        $quiet.DocsOnly | Should -BeTrue -Because $quiet.Reason
        $quiet.Reason | Should -BeLike '*the base moved by Markdown only (1 file(s) between*'

        # The base moved from c0 to d3, which changed src/tool.ps1 and changed it back: no net difference, and still a run.
        @(& git -C $repo diff --name-only $id[1] $id[7]) | Should -Be @('README.md') -Because 'the net difference of the base is Markdown only, which is why the range is read as a log'
        $reverted = & $update $id[9]
        $reverted.DocsOnly | Should -BeFalse -Because 'the previous run may have tested the base between the change and its reversal'
        $reverted.Reason | Should -BeLike '*the base gained 1 file(s) that are not Markdown between*(for example src/tool.ps1)*'

        # The base moved from c0 to a merge commit that added src/evil.ps1 by itself. The commits it merges are Markdown only and
        # a plain log lists no file for a merge commit, so only git log -c sees the code.
        $plain = @(& git -C $repo log --format= --name-only --no-renames "$($id[1])..$($id[11])" | Where-Object { $_ })
        $plain | Should -Contain 'docs/side.md'
        $plain | Should -Not -Contain 'src/evil.ps1' -Because 'a plain log lists nothing for a merge commit, which is why the base log is asked with -c'
        $evil = & $update $id[12]
        $evil.DocsOnly | Should -BeFalse -Because 'the merge commit in the base added code that no commit it merges has'
        $evil.Reason | Should -BeLike '*the base gained 1 file(s) that are not Markdown between*(for example src/evil.ps1)*'
    }
}

Describe 'The workflows use the scope step' {
    BeforeAll {
        # A step is the text from its "      - " line up to the next one: enough to read id, if, env and run, no
        # YAML parser needed. Comment lines are dropped first, so a comment that quotes the gate can neither
        # satisfy nor break a check, and the comment above a step does not become part of the step before it.
        function script:Get-WorkflowCode {
            param([Parameter(Mandatory)][string]$Name)
            $text = Get-Content -LiteralPath (Join-Path $script:workflowDir $Name) -Raw
            (@($text -split "`r?`n" | Where-Object { $_ -notmatch '^\s*#' })) -join "`n"
        }
        function script:Get-WorkflowJob {
            # The text of one job: from its "  <id>:" line up to the next job's. Without -Job, the first job of the file.
            param([Parameter(Mandatory)][string]$Name, [string]$Job)
            $code = Get-WorkflowCode -Name $Name
            $inJobs = $code.Substring($code.IndexOf("`njobs:") + 1)
            $blocks = [ordered]@{}
            foreach ($match in [regex]::Matches($inJobs, '(?ms)^  ([A-Za-z_-]+):[ \t]*\n(.*?)(?=^  [A-Za-z_-]+:[ \t]*$|\z)')) { $blocks[$match.Groups[1].Value] = $match.Groups[2].Value }
            if ($blocks.Count -eq 0) { throw "No job found in $Name." }
            if (-not $Job) { return $blocks[0] }
            if (-not $blocks.Contains($Job)) { throw "$Name has no job '$Job' (it has: $(@($blocks.Keys) -join ', '))." }
            $blocks[$Job]
        }
        function script:Get-WorkflowStep {
            # The steps of one job (the first job of the file unless -Job names another).
            param([Parameter(Mandatory)][string]$Name, [string]$Job)
            $block = Get-WorkflowJob -Name $Name -Job $Job
            $inSteps = $block.Substring($block.IndexOf("    steps:"))
            $parts = [regex]::Split($inSteps, '(?m)^      - ')
            @($parts | Select-Object -Skip 1 | ForEach-Object { '      - ' + $_ })
        }
        $script:gate = "if: steps.scope.outputs.docs_only != 'true'"
    }

    It 'has the scope step right after the checkout, running the script with the event fields' -ForEach @(@{ File = 'pester.yml' }, @{ File = 'script-analysis.yml' }) {
        $steps = @(Get-WorkflowStep -Name $File)
        $steps[0] | Should -BeLike '*actions/checkout@*'
        $steps[1] | Should -BeLike '*id: scope*'
        $steps[1] | Should -BeLike '*./tools/Get-CiChangeScope.ps1*'
        foreach ($field in 'github.event_name', 'github.event.action', 'github.event.before', 'github.event.after', 'github.sha') {
            $steps[1] | Should -BeLike "*`${{ $field }}*" -Because $field
        }
        $steps[1] | Should -Not -BeLike "*$($script:gate)*" -Because 'the scope step itself must always run'
    }

    It 'gives the scope step, and only that step, the token, and the workflow the permission to read check runs' -ForEach @(@{ File = 'pester.yml' }, @{ File = 'script-analysis.yml' }) {
        $code = Get-WorkflowCode -Name $File
        $code | Should -BeLike '*permissions:*contents: read*checks: read*' -Because 'the previous run is read through the checks API'
        $steps = @(Get-WorkflowStep -Name $File)
        $steps[1] | Should -BeLike '*GITHUB_TOKEN: ${{ github.token }}*'
        foreach ($step in ($steps | Select-Object -Skip 2)) { $step | Should -Not -BeLike '*github.token*' -Because 'only the scope step reads the token' }
        $code | Should -Not -BeLike '*secrets.*'
    }

    It 'leaves the job unnamed, because the check run to look up is named after the job id' -ForEach @(@{ File = 'pester.yml' }, @{ File = 'script-analysis.yml' }) {
        $jobLines = @((Get-WorkflowCode -Name $File) -split "`n" | Where-Object { $_ -match '^    [A-Za-z_-]+:' })
        $jobLines.Count | Should -BeGreaterThan 3
        @($jobLines | Where-Object { $_ -match '^    name:' }).Count | Should -Be 0 -Because 'a job name would no longer match GITHUB_JOB, and the lookup would find nothing'
    }

    It 'gates every later step on the scope output, and keeps the upload running after a failure' -ForEach @(@{ File = 'pester.yml' }, @{ File = 'script-analysis.yml' }) {
        $steps = @(Get-WorkflowStep -Name $File)
        $steps.Count | Should -BeGreaterThan 3
        $upload = @($steps | Where-Object { $_ -like '*actions/upload-artifact@*' })
        $upload.Count | Should -Be 1
        $upload[0] | Should -BeLike "*if: always() && steps.scope.outputs.docs_only != 'true'*" -Because 'the artifact is wanted after a failure, but not from a skipped run'
        foreach ($step in ($steps | Select-Object -Skip 2 | Where-Object { $_ -notlike '*actions/upload-artifact@*' })) {
            $step | Should -BeLike "*$($script:gate)*" -Because ($step -split "`n")[0]
        }
    }

    It 'checks out the full history in both workflows, because the diff needs the commits an event moved between' -ForEach @(@{ File = 'pester.yml' }, @{ File = 'script-analysis.yml' }) {
        $steps = @(Get-WorkflowStep -Name $File)
        $steps[0] | Should -BeLike '*fetch-depth: 0*'
    }

    It 'reads a workflow job by job: the first job without a name, any job by its id, and no step of another job' {
        # The checks below read one job's steps. A reader that ran on into the next job would let that job's steps
        # satisfy, or break, a check about this one.
        $first = @(Get-WorkflowStep -Name 'pester.yml')
        $slice = @(Get-WorkflowStep -Name 'pester.yml' -Job 'slice')
        $test = @(Get-WorkflowStep -Name 'pester.yml' -Job 'test')
        ($first -join '') | Should -BeExactly ($slice -join '') -Because 'slice is the first job of the file'
        $slice.Count | Should -Be 8
        $test.Count | Should -Be 5
        ($slice -join '') | Should -Not -BeLike '*-MergeFrom*'
        ($test -join '') | Should -Not -BeLike '*Get-CiChangeScope.ps1*'
        { Get-WorkflowStep -Name 'pester.yml' -Job 'absent' } | Should -Throw "*has no job 'absent'*"
        @(Get-WorkflowStep -Name 'script-analysis.yml').Count | Should -BeGreaterThan 3
    }

    It 'runs the suite as four slices of four shards, one job each, and uploads what each runner writes' {
        # One hosted runner needs 52 to 73 minutes for the whole suite (measured 2026-12-30), so the suite is spread over
        # four of them. The matrix, the count the slices are told and the count the merge expects are one number.
        $job = Get-WorkflowJob -Name 'pester.yml' -Job 'slice'
        $job | Should -BeLike '*strategy:*fail-fast: false*matrix:*slice: `[1, 2, 3, 4`]*' -Because 'a failed slice must not cancel the others: the test job reports all of them'
        $run = @(Get-WorkflowStep -Name 'pester.yml' | Where-Object { $_ -like '*name: Run Pester Tests*' })
        $run.Count | Should -Be 1
        $run[0] | Should -BeLike '*./tools/Invoke-LoaSuite.ps1 -Slice ${{ matrix.slice }} -SliceCount 4 -Shards 4 *'
        $run[0] | Should -BeLike '*if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }*'
        $run[0] | Should -Not -BeLike '*Invoke-Pester*' -Because 'the runner starts Pester, in its shards'
        foreach ($pin in 'Microsoft.Graph.Authentication=2.36.1', 'Microsoft.Graph.Identity.DirectoryManagement=2.36.1', 'ImportExcel=7.8.10') {
            $run[0] | Should -BeLike "*'$pin'*" -Because 'the shards import the pins the step loaded'
        }
        $upload = @(Get-WorkflowStep -Name 'pester.yml' | Where-Object { $_ -like '*actions/upload-artifact@*' })
        $upload[0] | Should -BeLike '*path: output/test-shards/*'
        $upload[0] | Should -BeLike '*name: test-results-slice-${{ matrix.slice }}*' -Because 'four jobs cannot upload under one name, and the test job downloads by this pattern'
    }

    It 'looks up the previous run of the job that adds the slices up, and hands its own decision to that job' {
        # A slice's check runs are named "slice (n)", so the scope step is told the job whose verdict counts: test.
        $steps = @(Get-WorkflowStep -Name 'pester.yml')
        @($steps[1] -split "`n" | Where-Object { $_ -match 'Get-CiChangeScope\.ps1' }) | Should -Match ' -JobName test\s*$' -Because 'exactly the id of the job that adds the slices up'
        @((Get-WorkflowCode -Name 'pester.yml') -split "`n" | Where-Object { $_ -match '^  test:\s*$' }).Count | Should -Be 1 -Because 'the job the lookup names must exist under that id'
        (Get-WorkflowJob -Name 'pester.yml' -Job 'slice') | Should -BeLike '*outputs:*docs_only: ${{ steps.scope.outputs.docs_only }}*'
    }

    It 'adds the slices up in one job named test, which runs whatever the slices ended as and fails unless they succeeded' {
        $job = Get-WorkflowJob -Name 'pester.yml' -Job 'test'
        $job | Should -BeLike '*needs: slice*'
        # A skipped job reads as nothing wrong (GitHub counts it as passing for a required check), so nothing may skip
        # this job: no condition beside always(). A fork condition here, as the jobs on the owner's machine have, would
        # skip it for a fork's pull request and show that pull request as passing with no test run.
        @($job -split "`n" | Where-Object { $_ -match '^    if:' }) | Should -Be @('    if: always()')
        (Get-WorkflowCode -Name 'pester.yml') | Should -Not -Match 'head\.repo\.full_name' -Because 'both jobs run on hosted runners with a read-only token; a fork condition would only make them skippable'
        (Get-WorkflowCode -Name 'pester.yml') | Should -Not -Match 'continue-on-error' -Because 'a slice that may fail would reach this job as a success'
        $steps = @(Get-WorkflowStep -Name 'pester.yml' -Job 'test')
        $skipGate = "if: needs.slice.outputs.docs_only != 'true'"
        $steps[0] | Should -BeLike '*actions/checkout@*'
        $download = @($steps | Where-Object { $_ -like '*actions/download-artifact@*' })
        $download.Count | Should -Be 1
        $download[0] | Should -Match 'actions/download-artifact@[0-9a-f]{40} '
        $download[0] | Should -BeLike '*pattern: test-results-slice-`**path: slices*'
        $download[0] | Should -BeLike "*$skipGate*"
        $merge = @($steps | Where-Object { $_ -like '*Invoke-LoaSuite.ps1*' })
        $merge.Count | Should -Be 1
        $merge[0] | Should -BeLike '*./tools/Invoke-LoaSuite.ps1 -MergeFrom slices -SliceCount 4*'
        $merge[0] | Should -BeLike '*if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }*'
        $merge[0] | Should -BeLike "*$skipGate*"
        $steps.IndexOf($download[0]) | Should -BeLessThan $steps.IndexOf($merge[0])
        $guard = $steps[-1]
        $guard | Should -BeLike "*if: always() && needs.slice.result != 'success'*" -Because 'a slice job that did not end green ends this job red, whatever the merge made of it'
        $guard | Should -BeLike '*exit 1*'
        foreach ($step in $steps) { $step | Should -Not -BeLike '*github.token*' -Because 'only the scope step reads the token' }
    }
    It 'runs the suite on a verified PowerShell 7.7.0, provisioned before the modules are installed and the suite starts' {
        # PowerShell 7.7 is the one runtime the LOA supports (README, Requirements). The job provisions 7.7.0 itself, checked, and puts it
        # first on PATH, so the module install, the run step, the shards and every child pwsh run on it; the run step refuses another version.
        $steps = @(Get-WorkflowStep -Name 'pester.yml')
        $provisionAt = @(for ($i = 0; $i -lt $steps.Count; $i++) { if ($steps[$i] -like '*name: Provision PowerShell 7.7.0 side by side*') { $i } })
        $installAt = @(for ($i = 0; $i -lt $steps.Count; $i++) { if ($steps[$i] -like '*name: Install pinned PowerShell modules*') { $i } })
        $runAt = @(for ($i = 0; $i -lt $steps.Count; $i++) { if ($steps[$i] -like '*name: Run Pester Tests*') { $i } })
        $provisionAt.Count | Should -Be 1
        $installAt.Count | Should -Be 1
        $runAt.Count | Should -Be 1
        $provisionAt[0] | Should -BeLessThan $installAt[0] -Because 'the modules are installed by the pwsh the suite runs on'
        $installAt[0] | Should -BeLessThan $runAt[0]
        foreach ($needle in "`$version = '7.7.0'", 'Get-FileHash -Algorithm SHA256', 'hashes.sha256', 'Get-AuthenticodeSignature', 'O=Microsoft Corporation', 'GITHUB_PATH') {
            $steps[$provisionAt[0]] | Should -BeLike "*$needle*" -Because $needle
        }
        # Contains, not -BeLike: the brackets would be a wildcard character class.
        $steps[$runAt[0]].Contains("if (`$PSVersionTable.PSVersion -ne [version]'7.7.0'") | Should -BeTrue -Because 'the run step refuses to start on another version'
        $steps[$runAt[0]].Contains('[System.Environment]::ProcessPath') | Should -BeTrue -Because 'and refuses when pwsh on PATH is not the process itself'
        $upload = @($steps | Where-Object { $_ -like '*actions/upload-artifact@*' })
        $upload[0] | Should -BeLike '*name: test-results*'
    }
    It 'has one test workflow: the folder holds pester.yml, script-analysis.yml, seat-sweep.yml and seat-sweep-ahead.yml, and only pester.yml runs the suite' {
        # The PowerShell 7.6 lane (pester.yml on the runner's system pwsh) and the separate 7.7 lane (pester-pwsh77.yml, job test-pwsh77)
        # became one when 7.7 became the only supported runtime. A second test workflow would run the suite on a runtime nobody supports,
        # or twice on the same one, and its job id would be one more check name for the Markdown-only skip to look up.
        $files = @(Get-ChildItem -LiteralPath $script:workflowDir -File | ForEach-Object Name | Sort-Object)
        # Both sides sorted the same way: where a hyphen sorts depends on the culture.
        $files | Should -Be @('pester.yml', 'script-analysis.yml', 'seat-sweep.yml', 'seat-sweep-ahead.yml' | Sort-Object)
        $runners = @($files | Where-Object { (Get-WorkflowCode -Name $_) -match 'Invoke-LoaSuite\.ps1' })
        $runners | Should -Be @('pester.yml')
    }
}

Describe 'The seat-sweep workflow holds a money pull request to its sweep' {
    BeforeAll {
        # Comment lines dropped, as in the scope-step Describe, so a comment can neither satisfy nor break a check.
        $script:ssText = Get-Content -LiteralPath (Join-Path $script:workflowDir 'seat-sweep.yml') -Raw
        $script:ssCode = (@($script:ssText -split "`r?`n" | Where-Object { $_ -notmatch '^\s*#' })) -join "`n"
        $inSteps = $script:ssCode.Substring($script:ssCode.IndexOf("`n    steps:") + 1)
        $script:ssSteps = @([regex]::Split($inSteps, '(?m)^      - ') | Select-Object -Skip 1 | ForEach-Object { '      - ' + $_ })
        $pesterText = Get-Content -LiteralPath (Join-Path $script:workflowDir 'pester.yml') -Raw
        $script:checkoutPin = [regex]::Match($pesterText, 'actions/checkout@[0-9a-f]{40}').Value
        $script:uploadPin = [regex]::Match($pesterText, 'actions/upload-artifact@[0-9a-f]{40}').Value
        # The text of PowerShell files without block comments and comment lines, so help prose cannot name a file.
        function script:Get-SweptCode {
            param([string[]]$Path)
            $text = @(Get-Content -LiteralPath $Path -Raw) -join "`n"
            $noBlocks = [regex]::Replace($text, '(?ms)^\s*<#.*?#>', '')
            (@($noBlocks -split "`r?`n" | Where-Object { $_ -notmatch '^\s*#' })) -join "`n"
        }
    }
    It 'runs on a pull request that touches what the sweep reads: <Path>' -ForEach @(
        @{ Path = 'scenarios/**' }, @{ Path = 'tools/Invoke-SeatSweep.ps1' },
        @{ Path = 'tools/Invoke-SeatSweepGate.ps1' }, @{ Path = 'tools/SeatSweep.*' }, @{ Path = 'tests/ScenarioTagScanner.psm1' }, @{ Path = '.github/workflows/seat-sweep.yml' }
    ) {
        $script:ssCode | Should -Match '(?m)^  pull_request:'
        $script:ssCode.Contains("      - '$Path'") | Should -BeTrue -Because "$Path changes what a seat books or how it is compared"
    }
    It 'names every module the sweep worker loads, the ones those import, and no other' {
        # A module left out of the list is swept by nobody: the pull request that changes it gets no sweep and stays green.
        # Every <name>.psm1 written in code counts, however it is loaded: one too many only costs a list entry. The path
        # filter is case-sensitive, so the list must carry each name as the file is spelled.
        $onDisk = @{}
        foreach ($f in Get-ChildItem -LiteralPath (Join-Path $script:repoRoot 'modules') -Filter *.psm1) { $onDisk[$f.Name] = $f.Name }
        $queue = [System.Collections.Generic.Queue[string]]::new()
        $queue.Enqueue((Join-Path $script:repoRoot 'tools/SeatSweep.Worker.ps1'))
        $loaded = [System.Collections.Generic.HashSet[string]]::new()
        while ($queue.Count -gt 0) {
            $code = Get-SweptCode -Path $queue.Dequeue()
            $code | Should -Not -Match '(\$\{?[\w:]+\}?|\))\.psm1' -Because 'a computed module name cannot be followed here'
            foreach ($m in [regex]::Matches($code, '(?i)\w[\w.-]*\.psm1\b')) {
                if ($onDisk.ContainsKey($m.Value) -and $loaded.Add($onDisk[$m.Value])) {
                    $queue.Enqueue((Join-Path $script:repoRoot "modules/$($onDisk[$m.Value])"))
                }
            }
        }
        $loaded.Count | Should -BeGreaterThan 4 -Because 'non-vacuity: the worker loads Classes, Helpers, ScenarioEngine and more'
        $listed = @([regex]::Matches($script:ssCode, "(?m)^      - 'modules/([^']+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object)
        $listed | Should -BeExactly @($loaded | Sort-Object)
    }
    It 'names every data file the worker and what it loads name, and no other' {
        $files = @(Join-Path $script:repoRoot 'tools/SeatSweep.Worker.ps1') +
            @([regex]::Matches($script:ssCode, "(?m)^      - 'modules/([^'*]+)'") | ForEach-Object { Join-Path $script:repoRoot "modules/$($_.Groups[1].Value)" }) +
            @(Get-ChildItem -LiteralPath (Join-Path $script:repoRoot 'scenarios') -Filter *.ps1 | ForEach-Object FullName)
        $code = Get-SweptCode -Path $files
        # Asked from the files on disk, so no quoting or way of joining the path hides one.
        $read = @(Get-ChildItem -LiteralPath (Join-Path $script:repoRoot 'data') -File -Recurse |
                Where-Object { $code -match [regex]::Escape($_.Name) } | ForEach-Object Name | Sort-Object)
        $read.Count | Should -BeGreaterThan 1 -Because 'non-vacuity: the catalogue and the price list are read'
        $listed = @([regex]::Matches($script:ssCode, "(?m)^      - 'data/([^']+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object)
        $listed | Should -BeExactly $read
    }
    It 'checks out the full history with the pinned checkout of the Pester workflow, and never a fork''s pull request' {
        $script:checkoutPin | Should -Not -BeNullOrEmpty -Because 'non-vacuity: pester.yml pins its checkout'
        $script:ssSteps[0].Contains($script:checkoutPin) | Should -BeTrue
        $script:ssSteps[0] | Should -BeLike '*fetch-depth: 0*' -Because 'the baseline is exported from the base branch with git archive'
        $script:ssSteps[0] | Should -BeLike '*persist-credentials: false*'
        $script:ssCode | Should -BeLike '*if: github.event.pull_request.head.repo.full_name == github.repository*'
        # Contains, not -BeLike: the brackets would be a wildcard character class. The seat-sweep label keeps the sweep on
        # the owner's third runner, so it never holds one of the two the test jobs queue for.
        $script:ssCode.Contains('runs-on: [self-hosted, Windows, X64, seat-sweep]') | Should -BeTrue
    }
    It 'reads nothing but the contents, and no token or secret' {
        $script:ssCode | Should -Match '(?ms)^permissions:\s*\n  contents: read\s*\n(?!  \S)'
        $script:ssCode | Should -Not -BeLike '*github.token*'
        $script:ssCode | Should -Not -BeLike '*secrets.*'
    }
    It 'sweeps against the base branch on every processor but one, and leaves the decision to the gate step, which runs after a failure too' {
        $sweep = @($script:ssSteps | Where-Object { $_ -like '*id: sweep*' })
        $sweep.Count | Should -Be 1
        # The baseline is the merge commit's first parent (the base as GitHub merged it), not the base branch as it stands
        # when the job runs, which may have moved since (Bugbot, #433).
        $sweep[0] | Should -BeLike '*LOA_SHA: ${{ github.sha }}*'
        $sweep[0].Contains('git rev-list --parents -n 1 $env:LOA_SHA') | Should -BeTrue
        $sweep[0].Contains('$parents.Count -ne 2') | Should -BeTrue -Because 'anything but a two-parent merge is refused, not swept against a guess'
        $sweep[0].Contains('$baseline = $parents[0]') | Should -BeTrue
        $sweep[0].Contains('./tools/SeatSweep.Ci.ps1 -Baseline $baseline -Candidate $env:LOA_SHA -RunAttempt $env:LOA_RUN_ATTEMPT') | Should -BeTrue
        $sweep[0] | Should -BeLike '*LOA_RUN_ATTEMPT: ${{ github.run_attempt }}*' -Because 'a re-run is how a sweep is asked for'
        $sweep[0].Contains("-StoreDirectory (Join-Path `$env:RUNNER_TOOL_CACHE 'seat-sweep-store')") | Should -BeTrue -Because 'the workspace is cleaned between jobs'
        $sweep[0].Contains('exit $LASTEXITCODE') | Should -BeTrue -Because 'an unswept head fails the check'
        $sweep[0] | Should -Not -BeLike '*origin/$env:LOA_BASE_REF*' -Because 'the base branch can move between the event and the job'
        $sweep[0].Contains('-WorkersPerTree $workers') | Should -BeTrue
        $sweep[0].Contains('[Environment]::ProcessorCount - 1') | Should -BeTrue
        $sweep[0] | Should -Not -BeLike '*-WorkerPriority*' -Because 'the tool''s default, below normal, keeps the owner''s machine usable'
        $gate = @($script:ssSteps | Where-Object { $_ -like '*./tools/Invoke-SeatSweepGate.ps1*' })
        $gate.Count | Should -Be 1
        $gate[0] | Should -BeLike "*if: always() && steps.sweep.conclusion != 'skipped' && steps.sweep.outputs.state != 'not-requested'*"
        $gate[0] | Should -BeLike '*exit $LASTEXITCODE*' -Because 'the gate''s exit code is the check'
    }
    It 'never cancels a running sweep when a newer push arrives, and is triggered by pushes alone' {
        # A push that changed nothing swept reuses the running sweep's verdict, so cancelling it would throw that away.
        $script:ssCode | Should -Not -Match '(?m)^\s*concurrency:'
        $script:ssCode | Should -Not -Match 'cancel-in-progress'
        $script:ssCode | Should -Not -Match 'workflow_dispatch|issue_comment|pull_request_target'
    }
    It 'splits its own paths list into what a swept tree gives and what is the sweep''s code, as the store reads it' {
        Import-Module (Join-Path $script:repoRoot 'tools/SeatSweep.Store.psm1') -Force
        $pattern = Get-SeatSweepInputPattern -WorkflowText $script:ssText
        $listed = @([regex]::Matches($script:ssCode, "(?m)^      - '([^']+)'") | ForEach-Object { $_.Groups[1].Value })
        ($pattern.Tree.Count + $pattern.Tool.Count) | Should -Be $listed.Count -Because 'every entry of the list is hashed by one side or the other'
        foreach ($file in 'scenarios/010-DisabledAccount.ps1', 'modules/Helpers.psm1', 'data/M365SkuPricing.csv') {
            @($pattern.Tree | Where-Object { $file -cmatch $_ }).Count | Should -Be 1 -Because $file
        }
        foreach ($file in 'tools/SeatSweep.Worker.ps1', 'tools/SeatSweep.Ci.ps1', 'tools/SeatSweep.Grid.psd1', 'tools/Invoke-SeatSweep.ps1', 'tests/ScenarioTagScanner.psm1') {
            @($pattern.Tool | Where-Object { $file -cmatch $_ }).Count | Should -Be 1 -Because $file
        }
        foreach ($file in 'CHANGELOG.md', 'tests/Scenarios.Tests.ps1', 'modules/ExcelWriter.psm1') {
            @(@($pattern.Tree) + @($pattern.Tool) | Where-Object { $file -cmatch $_ }).Count | Should -Be 0 -Because $file
        }
    }
    It 'uploads the report and the logs, not the two runs of several hundred MB each' {
        $upload = @($script:ssSteps | Where-Object { $_ -like '*actions/upload-artifact@*' })
        $upload.Count | Should -Be 1
        $upload[0].Contains($script:uploadPin) | Should -BeTrue
        foreach ($f in 'seat-sweep.md', 'seat-sweep.json', 'worker-*.log') { $upload[0] | Should -BeLike "*/seat-sweep/$f*" }
        $upload[0] | Should -Not -BeLike '*run-*'
    }
    It 'is plain ASCII, as the other workflows' {
        [regex]::IsMatch($script:ssText, '[^\x00-\x7F]') | Should -BeFalse
    }
}

Describe 'The runners: the test and analysis jobs and the seat sweep never wait for each other' {
    # The test suite runs on a GitHub-hosted runner (free for this public repository), so a test run no longer occupies
    # the owner's machine. Two kinds of job stay there, each held to its own runner services by label: the analysis job on
    # the two labelled loa-test (LOA, LOA 2), and the seat sweep on the one labelled seat-sweep (LOA 3), which it holds
    # for an hour or more. The analysis stays because PSScriptAnalyzer 1.25.0 fails at random on the 2-core hosted runner
    # (it did on the first of two runs there, 2026-12-30) and has not done so in a whole-repository scan on this machine.
    It 'runs the test suite on GitHub-hosted Windows runners, never on the owner''s machine' {
        $code = (@((Get-Content -LiteralPath (Join-Path $script:workflowDir 'pester.yml') -Raw) -split "`r?`n" | Where-Object { $_ -notmatch '^\s*#' })) -join "`n"
        $runsOn = @([regex]::Matches($code, '(?m)^\s+runs-on:\s*(.+)$') | ForEach-Object { $_.Groups[1].Value.Trim() })
        $runsOn | Should -Be @('windows-latest', 'windows-latest') -Because 'the slice job and the job that adds the slices up'
        $code | Should -Not -Match 'self-hosted' -Because 'a self-hosted label would put the suite back on the owner''s machine'
    }
    It 'runs the analysis on the runners labelled loa-test, never on the sweep''s' {
        $code = (@((Get-Content -LiteralPath (Join-Path $script:workflowDir 'script-analysis.yml') -Raw) -split "`r?`n" | Where-Object { $_ -notmatch '^\s*#' })) -join "`n"
        $runsOn = @([regex]::Matches($code, '(?m)^\s+runs-on:\s*(.+)$') | ForEach-Object { $_.Groups[1].Value.Trim() })
        $runsOn | Should -Be @('[self-hosted, Windows, X64, loa-test]')
    }
    It 'runs the seat sweep on the runner labelled seat-sweep only' {
        $code = (@((Get-Content -LiteralPath (Join-Path $script:workflowDir 'seat-sweep.yml') -Raw) -split "`r?`n" | Where-Object { $_ -notmatch '^\s*#' })) -join "`n"
        $runsOn = @([regex]::Matches($code, '(?m)^\s+runs-on:\s*(.+)$') | ForEach-Object { $_.Groups[1].Value.Trim() })
        $runsOn | Should -Be @('[self-hosted, Windows, X64, seat-sweep]')
    }
}

Describe 'The Markdown-only skip rests on no code reading a tracked Markdown file' {
    It 'finds no code that names a tracked .md file or globs *.md, outside the fixtures of this file' {
        # A Markdown-only change skips the suite, which is only sound while nothing the suite runs reads a Markdown file
        # that is tracked. The names come from git when there is a repository (a mutation harness copies files only).
        $listed = @(& git -C $script:repoRoot ls-files '*.md' 2>$null)
        $names = if ($LASTEXITCODE -eq 0 -and $listed.Count -gt 0) { @($listed | ForEach-Object { [System.IO.Path]::GetFileName($_) }) } else { @('README.md', 'CHANGELOG.md', 'SCENARIOS.md', 'REVIEW-GUIDELINES.md') }
        $alternatives = @($names | Sort-Object -Unique | ForEach-Object { [regex]::Escape($_) }) + '\*\.md'
        $pattern = [regex]::new('(?<![\w.-])(?:' + ($alternatives -join '|') + ')(?![\w])', [System.Text.RegularExpressions.RegexOptions]'IgnoreCase, Multiline, Compiled')

        $files = @(foreach ($directory in 'tests', 'tools', 'modules', 'scenarios', 'remediation', 'postprocess', 'report') {
                $full = Join-Path $script:repoRoot $directory
                if (Test-Path -LiteralPath $full) { Get-ChildItem -LiteralPath $full -File -Recurse | Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1', '.js' } }
            }
            Get-ChildItem -LiteralPath $script:repoRoot -File | Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1', '.js' })
        # The post-processors and the Word generators moved out of the root into postprocess/ and report/. A directory list that stopped naming either
        # would leave every other file scanned and this It green, so the scan has to be shown to include each of them. The expected names come from the
        # two folders themselves (not from git, which a mutation harness' copy does not have, and not from the list above), so dropping a folder from
        # that list cannot also drop it from here.
        $scanned = @($files | ForEach-Object { [System.IO.Path]::GetRelativePath($script:repoRoot, $_.FullName).Replace('\', '/') })
        $expectedPostprocess = @(Get-ChildItem -LiteralPath (Join-Path $script:repoRoot 'postprocess') -File | Where-Object { $_.Extension -eq '.ps1' } | ForEach-Object { 'postprocess/' + $_.Name })
        $expectedReport = @(Get-ChildItem -LiteralPath (Join-Path $script:repoRoot 'report') -File | Where-Object { $_.Extension -eq '.js' } | ForEach-Object { 'report/' + $_.Name })
        $expectedPostprocess.Count | Should -BeGreaterOrEqual 6 -Because 'six post-processors live in postprocess/; fewer would make the check below prove less than it claims'
        $expectedReport.Count | Should -BeGreaterOrEqual 3 -Because 'three Word generator files live in report/ (docx-brand.js, generate-report.js, remediation-doc.js)'
        foreach ($relative in @($expectedPostprocess) + @($expectedReport)) {
            $scanned | Should -Contain $relative -Because "$relative is code the Markdown-only skip rests on, so the scan has to read it"
        }
        $mentions = [System.Collections.Generic.List[string]]::new()
        foreach ($file in $files) {
            $text = [System.IO.File]::ReadAllText($file.FullName)
            foreach ($match in $pattern.Matches($text)) {
                $start = $text.LastIndexOf("`n", $match.Index) + 1
                $end = $text.IndexOf("`n", $match.Index)
                if ($end -lt 0) { $end = $text.Length }
                if ($text.Substring($start, $end - $start) -match '^\s*(#|//|\*)') { continue }
                $mentions.Add([System.IO.Path]::GetRelativePath($script:repoRoot, $file.FullName).Replace('\', '/') + ':' + ($text.Substring(0, $match.Index).Split("`n").Count))
            }
        }

        $files.Count | Should -BeGreaterThan 40 -Because 'the search has to have looked at the code'
        @($mentions | Where-Object { $_ -like 'tests/CiChangeScope.Tests.ps1:*' }).Count | Should -BeGreaterThan 0 -Because 'it finds the fixtures of this very file, so finding nothing elsewhere means something'
        $elsewhere = @($mentions | Where-Object { $_ -notlike 'tests/CiChangeScope.Tests.ps1:*' })
        $elsewhere | Should -BeNullOrEmpty -Because "a Markdown-only change does not run the suite, so nothing may read a tracked Markdown file (or take every *.md): $($elsewhere -join ', ')"
    }
}

Describe 'The sweep-ahead workflow runs only by hand, on the sweep runner, with nothing to steal' {
    # .github/workflows/seat-sweep-ahead.yml starts tools/Invoke-SeatSweepAhead.ps1: a pull request swept on top of the ones
    # that merge before it. It runs a pull request's code on the owner's machine, as seat-sweep.yml does, so the same
    # rules hold: never a fork's, no token, no secret, and nothing a caller types reaches a script as code.
    BeforeAll {
        $script:saText = Get-Content -LiteralPath (Join-Path $script:workflowDir 'seat-sweep-ahead.yml') -Raw
        # Comment lines dropped, so a comment can neither satisfy nor break a check.
        $script:saCode = (@($script:saText -split "`r?`n" | Where-Object { $_ -notmatch '^\s*#' })) -join "`n"
        $inSteps = $script:saCode.Substring($script:saCode.IndexOf("`n    steps:") + 1)
        $script:saSteps = @([regex]::Split($inSteps, '(?m)^      - ') | Select-Object -Skip 1 | ForEach-Object { '      - ' + $_ })
        $sweepText = Get-Content -LiteralPath (Join-Path $script:workflowDir 'seat-sweep.yml') -Raw
        $script:saSweepCode = (@($sweepText -split "`r?`n" | Where-Object { $_ -notmatch '^\s*#' })) -join "`n"
        $script:saSweepText = $sweepText
        $pesterText = Get-Content -LiteralPath (Join-Path $script:workflowDir 'pester.yml') -Raw
        $script:saCheckoutPin = [regex]::Match($pesterText, 'actions/checkout@[0-9a-f]{40}').Value
        $script:saUploadPin = [regex]::Match($pesterText, 'actions/upload-artifact@[0-9a-f]{40}').Value
        $script:saStore = "-StoreDirectory (Join-Path `$env:RUNNER_TOOL_CACHE 'seat-sweep-store')"
    }
    It 'is started by hand and by nothing else' {
        # Every event under `on:` is read, not a list of the ones to forbid: GitHub has dozens, and any of them but this
        # one can be caused by somebody who may not run code on the owner's machine.
        $readEvents = {
            param([string]$Code)
            $block = [regex]::Match($Code, '(?ms)^on:[ \t]*\n(.*?)(?=^\S)').Groups[1].Value
            return , @([regex]::Matches($block, '(?m)^  ([A-Za-z_]+):') | ForEach-Object { $_.Groups[1].Value })
        }
        $script:saCode | Should -Match '(?m)^on:[ \t]*$' -Because 'the events are listed below the key, never written beside it'
        $events = & $readEvents $script:saCode
        $events | Should -Be @('workflow_dispatch')
        $sweepEvents = & $readEvents $script:saSweepCode
        $sweepEvents | Should -Be @('pull_request') -Because 'non-vacuity: the same reading finds the trigger of seat-sweep.yml'
    }
    It 'takes the pull request and the ones ahead of it as inputs' {
        $script:saCode | Should -Match '(?ms)^    inputs:\s*\n      pr:\s*\n.*?required: true.*?\n      ahead:\s*\n.*?required: false'
    }
    It 'runs on the sweep runner, where the store of seat-sweep.yml is, with the same time limit' {
        $script:saCode.Contains('runs-on: [self-hosted, Windows, X64, seat-sweep]') | Should -BeTrue
        $script:saSweepCode.Contains('runs-on: [self-hosted, Windows, X64, seat-sweep]') | Should -BeTrue -Because 'non-vacuity: that is the runner the pull-request sweep uses'
        $script:saCode | Should -Match '(?m)^    timeout-minutes: 150\s*$'
        $script:saCode | Should -Not -Match '(?m)^\s*concurrency:' -Because 'the one runner takes the sweeps in turn; none is cancelled'
        @($script:saSteps | Where-Object { $_.Contains($script:saStore) }).Count | Should -Be 1
        $script:saSweepCode.Contains($script:saStore) | Should -BeTrue -Because 'a verdict made ahead is restated by the pull-request sweep only from the same store'
    }
    It 'reads nothing but the contents, and no token or secret' {
        $script:saCode | Should -Match '(?ms)^permissions:\s*\n  contents: read\s*\n(?!  \S)'
        $script:saCode | Should -Not -BeLike '*github.token*'
        $script:saCode | Should -Not -BeLike '*secrets.*'
        $script:saCode | Should -Not -BeLike '*GITHUB_TOKEN*'
        @([regex]::Matches($script:saCode, '(?m)^\s*permissions:')).Count | Should -Be 1 -Because 'a job''s own permissions block would replace the one above'
    }
    It 'checks out master with the pinned checkout, the full history and no stored credentials' {
        $script:saCheckoutPin | Should -Not -BeNullOrEmpty -Because 'non-vacuity: pester.yml pins its checkout'
        $script:saSteps[0].Contains($script:saCheckoutPin) | Should -BeTrue
        $script:saSteps[0] | Should -BeLike '*ref: master*' -Because 'the script that builds the commits comes from master, whatever ref the run was started on'
        $script:saSteps[0] | Should -BeLike '*fetch-depth: 0*' -Because 'the merges need the history'
        $script:saSteps[0] | Should -BeLike '*persist-credentials: false*'
    }
    It 'lets nothing a caller types into a script: inputs reach the step as environment values and are checked there' {
        $runBlocks = @($script:saSteps | Where-Object { $_ -match '(?m)^        run: \|' } | ForEach-Object { $_.Substring($_.IndexOf('        run: |')) })
        $runBlocks.Count | Should -BeGreaterThan 2 -Because 'non-vacuity: the sweep, the gate and the summary each run a script'
        @([regex]::Matches($script:saCode, '(?m)^\s*run:')).Count | Should -Be $runBlocks.Count -Because 'a script written on the line of its key would not be read here'
        foreach ($block in $runBlocks) { $block | Should -Not -Match '\$\{\{' -Because 'an expression inside a script is pasted into it as code' }
        $sweep = @($script:saSteps | Where-Object { $_ -like '*id: sweep*' })
        $sweep.Count | Should -Be 1
        $sweep[0] | Should -BeLike '*LOA_PR: ${{ inputs.pr }}*'
        $sweep[0] | Should -BeLike '*LOA_AHEAD: ${{ inputs.ahead }}*'
        $sweep[0].Contains("if (`$env:LOA_PR -notmatch '^\d{1,6}`$') { throw ") | Should -BeTrue -Because 'a pull request is a number, and anything else stops the step'
        $sweep[0].Contains("if (`$aheadText -notmatch '^(\d{1,6}( +\d{1,6})*)?`$') { throw ") | Should -BeTrue -Because 'the ones ahead are numbers separated by spaces, or nothing, and anything else stops the step'
        $sweep[0].IndexOf('-notmatch') | Should -BeLessThan $sweep[0].IndexOf('./tools/Invoke-SeatSweepAhead.ps1') -Because 'the check comes before the call'
    }
    It 'hands the script the numbers, the shared store and every processor but one, and its exit code is the step''s' {
        $sweep = @($script:saSteps | Where-Object { $_ -like '*id: sweep*' })[0]
        $sweep.Contains('./tools/Invoke-SeatSweepAhead.ps1 -PullRequest ([int]$env:LOA_PR) -Ahead $ahead') | Should -BeTrue
        $sweep.Contains('-WorkersPerTree $workers') | Should -BeTrue
        $sweep.Contains('[Environment]::ProcessorCount - 1') | Should -BeTrue
        $sweep.Contains('exit $LASTEXITCODE') | Should -BeTrue
        $sweep | Should -Not -BeLike '*-BuildOnly*'
    }
    It 'holds the run to the sweep''s verdict through the gate, and uploads the report with the pinned upload' {
        $gate = @($script:saSteps | Where-Object { $_ -like '*./tools/Invoke-SeatSweepGate.ps1*' })
        $gate.Count | Should -Be 1
        $gate[0] | Should -BeLike '*exit $LASTEXITCODE*' -Because 'the gate''s exit code is the run''s result'
        $gate[0] | Should -Not -Match '(?m)^        if:' -Because 'the gate runs only after a sweep that produced a report'
        $script:saCode | Should -Not -Match 'continue-on-error' -Because 'a step that may fail would let the run end green past the gate'
        $script:saUploadPin | Should -Not -BeNullOrEmpty -Because 'non-vacuity: pester.yml pins its upload'
        $upload = @($script:saSteps | Where-Object { $_ -like '*actions/upload-artifact@*' })
        $upload.Count | Should -Be 1
        $upload[0].Contains($script:saUploadPin) | Should -BeTrue
        $upload[0] | Should -BeLike '*seat-sweep.md*'
    }
    It 'stays out of the sweep''s own code: neither file is on the list that every verdict key is built from' {
        Import-Module (Join-Path $script:repoRoot 'tools/SeatSweep.Store.psm1') -Force
        $pattern = Get-SeatSweepInputPattern -WorkflowText $script:saSweepText
        $all = @($pattern.Tool) + @($pattern.Tree)
        $matchesAny = { param([string]$Path) @($all | Where-Object { $Path -cmatch $_ }).Count -gt 0 }
        (& $matchesAny 'tools/SeatSweep.Ci.ps1') | Should -BeTrue -Because 'non-vacuity: the list is read and matches the sweep''s code'
        foreach ($path in 'tools/Invoke-SeatSweepAhead.ps1', '.github/workflows/seat-sweep-ahead.yml', 'tests/SeatSweepAhead.Tests.ps1') {
            (& $matchesAny $path) | Should -BeFalse -Because "$path decides which commits are compared, never the outcome for two given commits"
        }
        Test-Path -LiteralPath (Join-Path $script:repoRoot 'tools/Invoke-SeatSweepAhead.ps1') | Should -BeTrue
    }
}
