# CiChangeScope.Tests.ps1 -- tools/Get-CiChangeScope.ps1, the first step after checkout in
# .github/workflows/pester.yml and script-analysis.yml.
#
# The step decides whether the rest of the job may be skipped: only when every file THIS event changed
# is Markdown AND the check run of the same job on the previous head commit concluded 'success'. A wrong
# "skip" lets code through untested -- or turns a failing pull request green -- so the rule is that
# unknown never skips: everything below that is not a clean yes must come out as docs_only=false.
#
# The script takes its two outside dependencies as seams, git and the GitHub API, so almost every case
# here is a fast in-process call with a canned answer; no network is used. The few things a canned
# answer cannot prove run for real: one scratch git repository (rename detection, NUL-separated names,
# a commit the clone does not have) and one request against a loopback socket (the URL, the headers and
# the token handling of the real API call). The last Describe pins the workflow wiring that no other
# test would notice losing: the step id, the gate on every later step, the permission and the token.
# Every fixture is synthetic; nothing identifies a customer.

BeforeAll {
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:scopeScript = Join-Path $script:repoRoot 'tools/Get-CiChangeScope.ps1'
    $script:workflowDir = Join-Path $script:repoRoot '.github/workflows'
    $script:utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    $script:zeros = '0' * 40
    $script:previous = 'b' * 40
    $script:current = 'c' * 40
    $script:stranger = 'd' * 40

    function script:New-FakeGit {
        # Stands in for git: knows the commits in -Known, answers a diff with the NUL-separated -Changed,
        # and records every call so a test can say what was asked.
        param([string[]]$Known = @($script:previous, $script:current), [string[]]$Changed = @('README.md'), [int]$DiffExitCode = 0, [string]$FailWith = '')
        $calls = [System.Collections.Generic.List[object]]::new()
        $runner = {
            param($Root, $Argument)
            $calls.Add([pscustomobject]@{ Root = $Root; Argument = @($Argument) })
            if ($FailWith) { throw $FailWith }
            if ($Argument[0] -eq 'cat-file') {
                $commit = $Argument[2] -replace '\^\{commit\}$', ''
                return [pscustomobject]@{ ExitCode = $(if ($commit -in $Known) { 0 } else { 1 }); Output = ''; Error = '' }
            }
            if ($Argument[0] -eq 'diff') {
                $names = @($Changed | ForEach-Object { $_ + [char]0 }) -join ''
                return [pscustomobject]@{ ExitCode = $DiffExitCode; Output = $names; Error = $(if ($DiffExitCode -ne 0) { 'fatal: bad object' } else { '' }) }
            }
            throw "unexpected git call: $($Argument -join ' ')"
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
    function script:Get-DiffCall {
        param([Parameter(Mandatory)]$Git)
        @($Git.Calls | Where-Object { $_.Argument[0] -eq 'diff' })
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
        $diff = @(Get-DiffCall -Git $git)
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
    It 'compares a pull request update from before to after, and ignores the merge commit in github.sha' {
        $git = New-FakeGit -Known @($script:previous, $script:current)
        $scope = Get-Scope -EventName 'pull_request' -Action 'synchronize' -Before $script:previous -After $script:current -Sha $script:stranger -Git $git
        $scope.DocsOnly | Should -BeTrue -Because 'github.sha is the merge commit of a pull request and plays no part'
        $diff = @(Get-DiffCall -Git $git)
        ($diff[0].Argument[4], $diff[0].Argument[5]) -join ' ' | Should -Be "$($script:previous) $($script:current)"
    }

    It 'compares a push from before to github.sha, and ignores the after field' {
        $git = New-FakeGit -Known @($script:previous, $script:current)
        $scope = Get-Scope -EventName 'push' -Before $script:previous -After $script:stranger -Sha $script:current -Git $git
        $scope.DocsOnly | Should -BeTrue
        $diff = @(Get-DiffCall -Git $git)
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

    It 'runs when several check runs of that name disagree, and skips when they agree' {
        $disagree = Get-ScopeWith -Answer (New-Answer -Run @((New-CheckRun -Conclusion 'success'), (New-CheckRun -Conclusion 'failure')))
        $agree = Get-ScopeWith -Answer (New-Answer -Run @((New-CheckRun -Conclusion 'success'), (New-CheckRun -Conclusion 'success')))
        $disagree.Scope.DocsOnly | Should -BeFalse
        $agree.Scope.DocsOnly | Should -BeTrue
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
    It 'reads a Markdown-only range, a rename of code to .md, a missing commit and an empty range from a real repository' {
        $repo = Join-Path $TestDrive ('repo-' + [guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $repo -Force)
        & git -C $repo init -q 2>&1 | Out-Null
        function Add-Commit {
            param([hashtable]$Write = @{}, [hashtable]$Rename = @{})
            foreach ($name in $Write.Keys) {
                $full = Join-Path $repo $name
                [void](New-Item -ItemType Directory -Path (Split-Path -Parent $full) -Force)
                [System.IO.File]::WriteAllText($full, [string]$Write[$name], $script:utf8NoBom)
            }
            foreach ($from in $Rename.Keys) { Move-Item -LiteralPath (Join-Path $repo $from) -Destination (Join-Path $repo $Rename[$from]) }
            & git -C $repo add -A 2>&1 | Out-Null
            & git -C $repo -c user.name=Scratch -c user.email=scratch@example.invalid -c commit.gpgsign=false commit -q -m fixture 2>&1 | Out-Null
            ([string](& git -C $repo rev-parse HEAD)).Trim()
        }
        $unicode = "docs/uber-$([char]0x00FC).md"
        $base = Add-Commit -Write @{ 'src/tool.ps1' = '# code'; 'README.md' = 'readme' }
        $docs = Add-Commit -Write @{ 'README.md' = 'changed'; 'docs/Guide.MD' = 'upper'; 'docs/my notes.md' = 'space'; $unicode = 'unicode' }
        $renamed = Add-Commit -Rename @{ 'src/tool.ps1' = 'src/tool.md' }
        $reader = New-FakeReader -Answer (New-Answer -Run @(New-CheckRun))
        $scope = { param($Before, $Sha) & $script:scopeScript -EventName push -Before $Before -Sha $Sha -RepositoryRoot $repo -OutputFile '' -GitHubRepository acme/widgets -JobName test -Token token -CheckRunReader $reader.Block -PassThru 6>$null }

        $docsOnly = & $scope $base $docs
        $docsOnly.DocsOnly | Should -BeTrue -Because $docsOnly.Reason
        $docsOnly.Files.Count | Should -Be 4
        foreach ($name in 'README.md', 'docs/Guide.MD', 'docs/my notes.md', $unicode) { @($docsOnly.Files) | Should -Contain $name }

        $rename = & $scope $docs $renamed
        $rename.DocsOnly | Should -BeFalse -Because 'git would list only src/tool.md if renames were detected'
        $rename.Files.Count | Should -Be 2
        foreach ($name in 'src/tool.md', 'src/tool.ps1') { @($rename.Files) | Should -Contain $name }

        (& $scope ('ab' * 20) $docs).Reason | Should -BeLike '*is not in this clone*'
        (& $scope $docs $docs).Reason | Should -BeLike '*lists no changed file*'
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
        function script:Get-WorkflowStep {
            param([Parameter(Mandatory)][string]$Name)
            $code = Get-WorkflowCode -Name $Name
            $inSteps = $code.Substring($code.IndexOf("`n    steps:") + 1)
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

    It 'runs the sharded suite from the Pester workflow with three shards, and uploads what the runner writes' {
        $run = @(Get-WorkflowStep -Name 'pester.yml' | Where-Object { $_ -like '*name: Run Pester Tests*' })
        $run.Count | Should -Be 1
        $run[0] | Should -BeLike '*./tools/Invoke-LoaSuite.ps1 -Shards 3*'
        $run[0] | Should -BeLike '*if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }*'
        $run[0] | Should -Not -BeLike '*Invoke-Pester*' -Because 'the runner starts Pester, in its shards'
        foreach ($pin in 'Microsoft.Graph.Authentication=2.36.1', 'Microsoft.Graph.Identity.DirectoryManagement=2.36.1', 'ImportExcel=7.8.10') {
            $run[0] | Should -BeLike "*'$pin'*" -Because 'the shards import the pins the step loaded'
        }
        $upload = @(Get-WorkflowStep -Name 'pester.yml' | Where-Object { $_ -like '*actions/upload-artifact@*' })
        $upload[0] | Should -BeLike '*path: output/test-shards/*'
    }
}
