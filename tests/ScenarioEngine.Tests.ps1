# ScenarioEngine.Tests.ps1 — Pester tests for ScenarioEngine.psm1
using module ..\modules\Classes.psm1

BeforeAll {
    if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
        Import-LoaMemoryModule 'modules/Helpers.psm1'
        Import-LoaMemoryModule 'modules/ScenarioEngine.psm1'
    } else {
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force
    }
}

Describe 'Import-Scenarios' {
    BeforeAll {
        # Create temp scenario directory with test scenarios
        $tempDir = Join-Path $TestDrive 'scenarios'
        New-Item -Path $tempDir -ItemType Directory -Force | Out-Null

        # Valid scenario
        Set-Content -Path (Join-Path $tempDir '010-TestA.ps1') -Value @'
@{
    Tag = 'TEST_A'; Category = 'Test A'; Tier = 1; Confidence = 'High'; Priority = 10
    DependsOn = @('SignInData')
    Evaluate = { param($ctx, $prior, $tenant) return $null }
}
'@
        # Valid scenario, higher priority
        Set-Content -Path (Join-Path $tempDir '020-TestB.ps1') -Value @'
@{
    Tag = 'TEST_B'; Category = 'Test B'; Tier = 2; Confidence = 'Medium'; Priority = 20
    Evaluate = { param($ctx, $prior, $tenant) return $null }
}
'@
        # Invalid scenario (missing Evaluate)
        Set-Content -Path (Join-Path $tempDir '030-Invalid.ps1') -Value @'
@{
    Tag = 'INVALID'; Category = 'Invalid'; Tier = 1; Confidence = 'High'; Priority = 30
}
'@
        # Malformed scenario that THROWS at top level -- must be skipped, not abort the load
        Set-Content -Path (Join-Path $tempDir '005-Throws.ps1') -Value @'
throw "deliberate scenario load failure"
'@
        if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
            $script:savedMemoryFiles = $global:LoaMemoryFiles
            $script:savedMemoryScripts = $global:LoaMemoryScripts
            $global:LoaMemoryFiles = @{}
            $global:LoaMemoryScripts = @{}
            foreach ($file in Get-ChildItem -LiteralPath $tempDir -Filter '*.ps1') {
                $global:LoaMemoryFiles['scenarios/' + $file.Name] = [IO.File]::ReadAllBytes($file.FullName)
            }
        }
    }
    AfterAll {
        if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
            $global:LoaMemoryFiles = $script:savedMemoryFiles
            $global:LoaMemoryScripts = $script:savedMemoryScripts
        }
    }

    It 'Loads valid scenarios sorted by Priority' {
        $scenarios = Import-Scenarios -Path $tempDir
        $scenarios.Count | Should -Be 2
        $scenarios[0].Tag | Should -Be 'TEST_A'
        $scenarios[1].Tag | Should -Be 'TEST_B'
    }

    It 'Skips scenarios missing required keys' {
        $scenarios = Import-Scenarios -Path $tempDir
        $scenarios | Where-Object { $_.Tag -eq 'INVALID' } | Should -BeNullOrEmpty
    }

    It 'Skips a scenario file that throws at load without aborting the rest' {
        # 005-Throws.ps1 sorts first by name; if its top-level throw aborted the loop,
        # TEST_A/TEST_B would be lost. They must still load.
        $scenarios = Import-Scenarios -Path $tempDir -WarningAction SilentlyContinue
        $scenarios.Count | Should -Be 2
        ($scenarios | Where-Object { $_.Tag -eq 'TEST_A' }) | Should -Not -BeNullOrEmpty
        ($scenarios | Where-Object { $_.Tag -eq 'TEST_B' }) | Should -Not -BeNullOrEmpty
    }

    It 'Defaults DependsOn to empty array when not specified' {
        $scenarios = Import-Scenarios -Path $tempDir
        $testB = $scenarios | Where-Object { $_.Tag -eq 'TEST_B' }
        $testB | Should -Not -BeNull
        $testB.ContainsKey('DependsOn') | Should -BeTrue
        @($testB.DependsOn).Count | Should -Be 0
    }

    It 'Preserves DependsOn when specified' {
        $scenarios = Import-Scenarios -Path $tempDir
        $testA = $scenarios | Where-Object { $_.Tag -eq 'TEST_A' }
        $testA.DependsOn | Should -Contain 'SignInData'
    }

    It 'Throws on non-existent directory' {
        if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
            $saved = $global:LoaMemoryFiles
            try {
                $global:LoaMemoryFiles = @{}
                { Import-Scenarios -Path $tempDir } | Should -Throw
            } finally { $global:LoaMemoryFiles = $saved }
        } else {
            { Import-Scenarios -Path 'C:\does\not\exist' } | Should -Throw
        }
    }

    It 'Attaches source file name' {
        $scenarios = Import-Scenarios -Path $tempDir
        $scenarios[0]._SourceFile | Should -Be '010-TestA.ps1'
    }
}

Describe 'Invoke-Scenarios' {
    BeforeAll {
        $fireScenario = @{
            Tag = 'FIRED'; Category = 'Fired'; Tier = 1; Confidence = 'High'; Priority = 10
            DependsOn = @(); _SourceFile = 'test-fire.ps1'
            Evaluate = {
                param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
                $rec = [Recommendation]::new()
                $rec.Tag = 'FIRED'; $rec.Text = "Fired for $($ctx.UPN)"
                $rec.Savings = $ctx.AnnualCost; $rec.Tier = 1; $rec.Priority = 10
                return $rec
            }
        }

        $nullScenario = @{
            Tag = 'SKIP'; Category = 'Skip'; Tier = 2; Confidence = 'Medium'; Priority = 20
            DependsOn = @(); _SourceFile = 'test-skip.ps1'
            Evaluate = {
                param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
                return $null
            }
        }

        $multiScenario = @{
            Tag = 'MULTI'; Category = 'Multi'; Tier = 2; Confidence = 'Medium'; Priority = 30
            DependsOn = @(); _SourceFile = 'test-multi.ps1'
            Evaluate = {
                param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
                $r1 = [Recommendation]::new(); $r1.Tag = 'MULTI_A'; $r1.Text = 'A'; $r1.Tier = 2
                $r2 = [Recommendation]::new(); $r2.Tag = 'MULTI_B'; $r2.Text = 'B'; $r2.Tier = 2
                return @($r1, $r2)
            }
        }
    }

    It 'Returns recommendations from firing scenarios' {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'test@contoso.com'; $ctx.AnnualCost = 500
        $results = Invoke-Scenarios -Scenarios @($fireScenario, $nullScenario) -Context $ctx
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'FIRED'
        $results[0].Savings | Should -Be 500
    }

    It 'Handles scenarios returning multiple recommendations' {
        $ctx = [UserContext]::new(); $ctx.UPN = 'test@contoso.com'
        $results = Invoke-Scenarios -Scenarios @($multiScenario) -Context $ctx
        $results.Count | Should -Be 2
        $results[0].Tag | Should -Be 'MULTI_A'
        $results[1].Tag | Should -Be 'MULTI_B'
    }

    It 'Fills in scenario-level defaults when rec has no tag' {
        $noTagScenario = @{
            Tag = 'DEFAULT_TAG'; Category = 'Default Cat'; Tier = 2; Confidence = 'High'; Priority = 50
            DependsOn = @(); _SourceFile = 'test-notag.ps1'
            Evaluate = {
                param($ctx, $pr, $t)
                $rec = [Recommendation]::new()
                $rec.Text = 'No explicit tag'
                return $rec
            }
        }
        $ctx = [UserContext]::new(); $ctx.UPN = 'test@contoso.com'
        $results = Invoke-Scenarios -Scenarios @($noTagScenario) -Context $ctx
        $results[0].Tag      | Should -Be 'DEFAULT_TAG'
        $results[0].Category | Should -Be 'Default Cat'
        $results[0].Tier     | Should -Be 2
        $results[0].Priority | Should -Be 50
    }

    It 'Returns empty array when no scenarios fire' {
        $ctx = [UserContext]::new(); $ctx.UPN = 'test@contoso.com'
        $results = Invoke-Scenarios -Scenarios @($nullScenario) -Context $ctx
        $results.Count | Should -Be 0
    }

    It 'Tracks prior results by tag' {
        $priorCheckScenario = @{
            Tag = 'CHECK'; Category = 'Check'; Tier = 2; Confidence = 'Medium'; Priority = 20
            DependsOn = @(); _SourceFile = 'test-prior.ps1'
            Evaluate = {
                param($ctx, $priorResults, $tenant)
                if ($priorResults.ContainsKey('FIRED')) {
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'CHECK'; $rec.Text = 'Saw FIRED'; $rec.Tier = 2
                    return $rec
                }
                return $null
            }
        }
        $ctx = [UserContext]::new(); $ctx.UPN = 'test@contoso.com'; $ctx.AnnualCost = 100
        $results = Invoke-Scenarios -Scenarios @($fireScenario, $priorCheckScenario) -Context $ctx
        $results.Count | Should -Be 2
        $results[1].Tag | Should -Be 'CHECK'
    }

    It 'Catches and warns on scenario errors without stopping' {
        $throwScenario = @{
            Tag = 'THROW'; Category = 'Throw'; Tier = 1; Confidence = 'High'; Priority = 5
            DependsOn = @(); _SourceFile = 'test-throw.ps1'
            Evaluate = { throw 'Intentional test error' }
        }
        $ctx = [UserContext]::new(); $ctx.UPN = 'test@contoso.com'; $ctx.AnnualCost = 100
        $results = Invoke-Scenarios -Scenarios @($throwScenario, $fireScenario) -Context $ctx -WarningAction SilentlyContinue
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'FIRED'
    }
}

Describe 'Invoke-Scenarios DependsOn gating' {
    It 'Skips scenarios when SignInData is not loaded' {
        $signInScenario = @{
            Tag = 'NEEDS_SIGNIN'; Category = 'Test'; Tier = 1; Confidence = 'High'; Priority = 10
            DependsOn = @('SignInData'); _SourceFile = 'test-dep.ps1'
            Evaluate = {
                param($ctx, $pr, $t)
                $rec = [Recommendation]::new(); $rec.Tag = 'NEEDS_SIGNIN'; $rec.Text = 'fired'; $rec.Tier = 1
                return $rec
            }
        }
        $ctx = [UserContext]::new(); $ctx.UPN = 'test@contoso.com'
        $ctx.SignInDataLoaded = $false
        $results = Invoke-Scenarios -Scenarios @($signInScenario) -Context $ctx -WarningAction SilentlyContinue
        $results.Count | Should -Be 0
    }

    It 'Runs scenarios when SignInData is loaded' {
        $signInScenario = @{
            Tag = 'NEEDS_SIGNIN'; Category = 'Test'; Tier = 1; Confidence = 'High'; Priority = 10
            DependsOn = @('SignInData'); _SourceFile = 'test-dep.ps1'
            Evaluate = {
                param($ctx, $pr, $t)
                $rec = [Recommendation]::new(); $rec.Tag = 'NEEDS_SIGNIN'; $rec.Text = 'fired'; $rec.Tier = 1
                return $rec
            }
        }
        $ctx = [UserContext]::new(); $ctx.UPN = 'test@contoso.com'
        $ctx.SignInDataLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($signInScenario) -Context $ctx
        $results.Count | Should -Be 1
    }

    It 'Uses TenantContext.AvailableData for ActivityData gating' {
        $activityScenario = @{
            Tag = 'NEEDS_ACTIVITY'; Category = 'Test'; Tier = 1; Confidence = 'High'; Priority = 10
            DependsOn = @('ActivityData'); _SourceFile = 'test-activity.ps1'
            Evaluate = {
                param($ctx, $pr, $t)
                $rec = [Recommendation]::new(); $rec.Tag = 'NEEDS_ACTIVITY'; $rec.Text = 'fired'; $rec.Tier = 1
                return $rec
            }
        }
        $ctx = [UserContext]::new(); $ctx.UPN = 'test@contoso.com'
        $tenant = @{ AvailableData = @('ActivityData') }
        $results = Invoke-Scenarios -Scenarios @($activityScenario) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
    }

    It 'Skips scenario when ActivityData not in TenantContext' {
        $activityScenario = @{
            Tag = 'NEEDS_ACTIVITY'; Category = 'Test'; Tier = 1; Confidence = 'High'; Priority = 10
            DependsOn = @('ActivityData'); _SourceFile = 'test-activity.ps1'
            Evaluate = {
                param($ctx, $pr, $t)
                $rec = [Recommendation]::new(); $rec.Tag = 'NEEDS_ACTIVITY'; $rec.Text = 'fired'; $rec.Tier = 1
                return $rec
            }
        }
        $ctx = [UserContext]::new(); $ctx.UPN = 'test@contoso.com'
        $results = Invoke-Scenarios -Scenarios @($activityScenario) -Context $ctx -WarningAction SilentlyContinue
        $results.Count | Should -Be 0
    }
}

Describe 'Get-PrimaryCategory' {
    It 'Returns category of lowest priority recommendation' {
        $r1 = [Recommendation]::new(); $r1.Category = 'Dormant';  $r1.Priority = 40
        $r2 = [Recommendation]::new(); $r2.Category = 'Disabled'; $r2.Priority = 10
        Get-PrimaryCategory -Results @($r1, $r2) | Should -Be 'Disabled'
    }

    It 'Returns empty string for empty results' {
        Get-PrimaryCategory -Results @() | Should -Be ''
    }

    It 'Returns empty string for null results' {
        Get-PrimaryCategory -Results $null | Should -Be ''
    }

    It 'first-encountered wins on a Priority tie (stable tie-break, OPT-003)' {
        $r1 = [Recommendation]::new(); $r1.Priority = 170; $r1.Category = 'Mailbox Storage'
        $r2 = [Recommendation]::new(); $r2.Priority = 170; $r2.Category = 'Storage Warning'
        Get-PrimaryCategory -Results @($r1, $r2) | Should -Be 'Mailbox Storage'
    }

    It 'delegates to the canonical Helpers winner and carries no Sort-Object (AST-bounded source pin)' {
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile(
            "$PSScriptRoot\..\modules\ScenarioEngine.psm1", [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0
        $fn = $ast.Find({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
            $n.Name -eq 'Get-PrimaryCategory' }, $true)
        $fn | Should -Not -BeNullOrEmpty   # non-vacuity: the function exists
        # A real delegation CALL node -- comment mentions are not CommandAsts, and the
        # assertion survives any rename of the local result variable.
        $delegation = $fn.Body.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and
            $n.GetCommandName() -eq 'Get-WinningRecommendation' }, $true)
        @($delegation).Count | Should -BeGreaterThan 0
        # The unstable sort is banned from THIS function's body only -- as a call node, so
        # Import-Scenarios' legitimate load-time Sort-Object and any future comment merely
        # mentioning Sort-Object are both out of scope.
        $sortCalls = $fn.Body.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and
            $n.GetCommandName() -eq 'Sort-Object' }, $true)
        @($sortCalls).Count | Should -Be 0
    }
}

# ============================================================
# BF-046 -- run-level scenario-error rollup.
# Invoke-Scenarios has always counted evaluation failures PER USER and logged each at ERROR,
# but that per-user count is discarded when the function returns. On a 3,000-user tenant a
# systematically broken scenario therefore produced 3,000 scattered ERROR lines and no single
# statement that anything was wrong -- the same failure mode the orchestrator's $userFailCount
# rollup already guards against for per-user failures. The mechanism under test is the
# ACCUMULATION ACROSS CALLS, which is precisely what the per-user counter cannot do.
# ============================================================
Describe 'BF-046 -- run-level scenario error accumulator' {
    BeforeAll {
        $script:bf46Throw = @{
            Tag = 'BF46_THROW'; Category = 'Throw'; Tier = 1; Confidence = 'High'; Priority = 5
            DependsOn = @(); _SourceFile = 'test-bf46-throw.ps1'
            Evaluate = { throw 'Intentional BF-046 test error' }
        }
        $script:bf46Fire = @{
            Tag = 'BF46_FIRED'; Category = 'Fired'; Tier = 2; Confidence = 'High'; Priority = 10
            DependsOn = @(); _SourceFile = 'test-bf46-fire.ps1'
            Evaluate = {
                param($ctx, $pr, $t)
                $rec = [Recommendation]::new(); $rec.Tag = 'BF46_FIRED'; $rec.Text = 'fired'; $rec.Tier = 2
                return $rec
            }
        }
        function script:New-Bf46Ctx {
            param([string]$Upn)
            $c = [UserContext]::new(); $c.UPN = $Upn; $c.AnnualCost = 100
            return $c
        }
    }

    BeforeEach { Reset-ScenarioErrorTotal }

    It 'Starts at zero after a reset and stays there when every scenario evaluates cleanly' {
        Get-ScenarioErrorTotal | Should -Be 0
        $null = Invoke-Scenarios -Scenarios @($script:bf46Fire) -Context (New-Bf46Ctx 'clean@contoso.com')
        Get-ScenarioErrorTotal | Should -Be 0 -Because 'a rollup that counts on a clean run would cry wolf on every audit'
    }

    It 'Counts a scenario evaluation failure' {
        $results = Invoke-Scenarios -Scenarios @($script:bf46Throw, $script:bf46Fire) -Context (New-Bf46Ctx 'u1@contoso.com') -WarningAction SilentlyContinue
        Get-ScenarioErrorTotal | Should -Be 1
        # The failure is still per-SCENARIO, not per-user: the user keeps everything else.
        @($results).Count | Should -Be 1
        $results[0].Tag | Should -Be 'BF46_FIRED'
    }

    It 'ACCUMULATES ACROSS USERS -- the whole point, and the thing the per-user counter cannot do' {
        foreach ($u in @('a@contoso.com', 'b@contoso.com', 'c@contoso.com')) {
            $null = Invoke-Scenarios -Scenarios @($script:bf46Throw) -Context (New-Bf46Ctx $u) -WarningAction SilentlyContinue
        }
        Get-ScenarioErrorTotal | Should -Be 3
    }

    It 'Reset-ScenarioErrorTotal scopes the count to one run' {
        $null = Invoke-Scenarios -Scenarios @($script:bf46Throw) -Context (New-Bf46Ctx 'prev@contoso.com') -WarningAction SilentlyContinue
        Get-ScenarioErrorTotal | Should -Be 1
        Reset-ScenarioErrorTotal
        Get-ScenarioErrorTotal | Should -Be 0 -Because 'a previous run must not inflate the next one'
    }

    It 'Leaves Invoke-Scenarios'' return contract untouched -- still a bare [Recommendation] array' {
        # The counter is module state precisely so no caller has to change. If this ever became
        # a second return value or a [ref] out-param, every one of the ~70 existing call sites
        # (orchestrator + scenario tests) would silently start seeing a different shape.
        $results = Invoke-Scenarios -Scenarios @($script:bf46Throw, $script:bf46Fire) -Context (New-Bf46Ctx 'shape@contoso.com') -WarningAction SilentlyContinue
        @($results).Count | Should -Be 1
        $results[0] | Should -BeOfType ([Recommendation])
    }
}

Describe 'DEAD-001 -- legacy string recommendations are no longer wrapped' {
    BeforeAll {
        $script:legacyStringScenario = @{
            Tag = 'STRING_RET'; Category = 'String Legacy'; Tier = 2; Confidence = 'Review'; Priority = 10
            DependsOn = @(); _SourceFile = 'test-legacy-string.ps1'
            Evaluate = { param($ctx, $prior, $tenant) return 'legacy text finding' }
        }
    }

    It 'drops the string result and logs the UNEXPECTED warning instead of wrapping it' {
        Mock -ModuleName ScenarioEngine Write-Log {}
        $ctx = [UserContext]::new()
        $ctx.UPN = 'legacy@test.local'
        # BF-126 fixture contract: direct [UserContext]::new() fixtures set the three policy
        # fields to '' as the orchestrator does (class default $null flips -ne '' gates).
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        $results = Invoke-Scenarios -Scenarios @($script:legacyStringScenario) -Context $ctx -TenantContext @{}
        @($results).Count | Should -Be 0
        Should -Invoke Write-Log -ModuleName ScenarioEngine -Times 1 -ParameterFilter {
            $Level -eq 'WARN' -and $Message -match 'UNEXPECTED' -and $Message -match 'String'
        }
    }
}

Describe 'OPT-001 -- per-user RESULT summary logs at DEBUG, not INFO' {
    BeforeAll {
        $script:resultLevelScenario = @{
            Tag = 'FIRES'; Category = 'Fires'; Tier = 2; Confidence = 'High'; Priority = 10
            DependsOn = @(); _SourceFile = 'test-result-level.ps1'
            Evaluate = {
                param($ctx, $prior, $tenant)
                $r = [Recommendation]::new()
                $r.Tag = 'FIRES'; $r.Category = 'Fires'; $r.Text = 'fixture finding'
                $r.Tier = 2; $r.Confidence = 'High'; $r.Priority = 10; $r.Savings = 12.34d
                return $r
            }
        }
    }

    It 'the findings RESULT line goes to DEBUG and never to INFO' {
        Mock -ModuleName ScenarioEngine Write-Log {}
        $ctx = [UserContext]::new()
        $ctx.UPN = 'result-level@test.local'
        # BF-126 fixture contract: see the DEAD-001 fixture above.
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        $results = Invoke-Scenarios -Scenarios @($script:resultLevelScenario) -Context $ctx -TenantContext @{}
        @($results).Count | Should -Be 1
        Should -Invoke Write-Log -ModuleName ScenarioEngine -Times 1 -ParameterFilter {
            $Message -match '\bRESULT:' -and $Level -eq 'DEBUG'
        }
        Should -Invoke Write-Log -ModuleName ScenarioEngine -Times 0 -ParameterFilter {
            $Message -match '\bRESULT:' -and $Level -eq 'INFO'
        }
    }
}
