# CiPrerequisites.Tests.ps1 -- on CI, a missing optional test dependency fails the run instead of skipping its tests (SF-10).
#
# Tests in fourteen files skip themselves, on purpose, when an optional dependency is missing: the node renderers
# (-Skip:(-not $script:hasNode) and its per-file twins), the Word render tests (docx) and the Excel tests
# (ImportExcel). On a laptop that is intended: the gate stays runnable on a machine that never installed them. On CI it
# would be a hole. The install steps of .github/workflows/pester.yml (setup-node, `npm install docx`, the pinned
# PowerShell modules) are what make those tests RUN, and if one of them ever failed open the job would end green with the
# tests skipped. Every such gate reduces to three prerequisites, and this container is the one place that checks them:
#   1. node on PATH, major version 18 or newer (`node --test` is the 18+ runner; every other node gate needs less);
#   2. the docx npm package, resolvable from the repository root AND present in its node_modules (the first is what
#      tests/JsSuite.Tests.ps1 asks, the second what tests/DocxBrand.Tests.ps1 and tests/AssessmentDoc.Tests.ps1 ask);
#   3. the ImportExcel PowerShell module (tests/ExcelWriter.Tests.ps1 and tests/SummaryXLS.Tests.ps1 ask for it).
# "On CI" is GITHUB_ACTIONS = 'true': GitHub sets it on self-hosted runners too, and the suite's shard workers are child
# processes that inherit it. On CI a missing prerequisite is a FAILURE with a plain sentence; off CI nothing is asserted.
#
# What it proves: the three prerequisites every skip gate in tests/ reads are present on the machine that ran the suite,
# so on CI none of those gates can have skipped. What it does NOT prove:
#   - Anything on a documentation-only CI run. The workflow's change-scope step skips every later step then, this suite
#     included, because nothing the suite measures can have changed.
#   - Anything about the gates themselves. The reduction to three prerequisites was read off every `-Skip:` gate by hand;
#     a NEW gate on a fourth dependency is not covered until it is added here. The other gates (`-not $IsWindows`, the
#     Windows PowerShell 5.1 probe, LOA_TEST_WORD) ask different questions and stay as they are.
#   - Anything off CI: a laptop without node still runs the suite and skips those tests, as intended.
#
# Why one container instead of a guard in each of those files: the gates are twelve differently named variables computed
# at Pester DISCOVERY, so a guard per file would touch fourteen files and twelve places that can drift apart. One container
# reads the real state once and is never skipped itself, so it reports the same test count on every machine, and the
# laptop behaviour of every other file stays exactly as it was.
#
# Pester 5.7.1 notes that shape the file: the helpers are declared inside the ONE file-level BeforeAll (a function at the
# top level of a test file is not reliably visible at run time, and only the last of two BeforeAll blocks runs), and the
# -ForEach table is a literal, so it cannot silently come out empty.

BeforeAll {
    # The 18+ runner: JsSuite.Tests.ps1's MinMajor, the same reason.
    $script:ciMinNodeMajor = 18
    $script:ciRepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

    function script:Get-LoaCiPrerequisiteGap {
        # PURE: every input is a parameter, nothing is read from the machine. One plain sentence per missing prerequisite,
        # in the order node, docx, ImportExcel; none when this is not CI or when all three are present. The array is
        # returned whole (`, $array`), so the caller assigns it and never wraps the call in @().
        param(
            [Parameter(Mandatory)][bool]$OnCi,
            [Parameter(Mandatory)][int]$NodeMajor,
            [Parameter(Mandatory)][int]$MinNodeMajor,
            [Parameter(Mandatory)][bool]$HasDocx,
            [Parameter(Mandatory)][bool]$HasImportExcel
        )
        if (-not $OnCi) { return , [string[]]@() }
        $gaps = [System.Collections.Generic.List[string]]::new()
        # -1 is "no usable node" (see ConvertFrom-LoaCiNodeVersion), so it can never pass the version bar.
        $hasNode = ($NodeMajor -ge 0)
        $nodeOk = ($NodeMajor -ge $MinNodeMajor)
        if (-not $hasNode) { $gaps.Add('node is not on PATH, or does not report a version') }
        elseif (-not $nodeOk) { $gaps.Add("node major version $NodeMajor is older than the required $MinNodeMajor") }
        if (-not $HasDocx) { $gaps.Add('the docx npm package does not resolve from the repository root') }
        if (-not $HasImportExcel) { $gaps.Add('the ImportExcel PowerShell module is not available') }
        return , [string[]]$gaps.ToArray()
    }

    function script:ConvertFrom-LoaCiNodeVersion {
        # PURE. The major version in `node -v` output ("v24.14.0" is 24), or -1 for anything that is not a version, so an
        # unparsed answer is never read as a passing one (tests/JsSuite.Tests.ps1's Get-LoaNodeMajor, split in two).
        param([AllowNull()][AllowEmptyString()][string]$Text)
        if ([string]::IsNullOrWhiteSpace($Text)) { return -1 }
        $m = [regex]::Match($Text.Trim(), '^v(\d+)\.')
        if (-not $m.Success) { return -1 }
        return [int]$m.Groups[1].Value
    }

    function script:Get-LoaCiNodeMajor {
        # -1 means no usable node: not on PATH, a non-zero exit, or text that is not a version.
        if (-not (Get-Command node -ErrorAction SilentlyContinue)) { return -1 }
        $raw = & node -v 2>$null
        if ($LASTEXITCODE -ne 0) { return -1 }
        return (ConvertFrom-LoaCiNodeVersion -Text ([string]$raw))
    }

    function script:Test-LoaCiNodePackageResolvable {
        # The probe tests/js/helpers/cli.js and tests/JsSuite.Tests.ps1 run: require.resolve from a folder, so "installed"
        # means the same thing here as there. -Package exists so the controls below can ask for a name that cannot exist.
        param([bool]$HasNode, [string]$FromPath, [string]$Package = 'docx')
        if (-not $HasNode) { return $false }
        & node -e "require.resolve(process.argv[2],{paths:[process.argv[1]]})" $FromPath $Package 2>$null | Out-Null
        return ($LASTEXITCODE -eq 0)
    }

    function script:Test-LoaCiModuleAvailable {
        # The probe tests/ExcelWriter.Tests.ps1 and tests/SummaryXLS.Tests.ps1 use for ImportExcel.
        param([string]$Name)
        return [bool](Get-Module -ListAvailable -Name $Name)
    }

    function script:Get-LoaCiRealState {
        # The machine as it is: the inputs of Get-LoaCiPrerequisiteGap read for real. docx counts as present only when node
        # resolves it from the repository root AND its folder is there, because the Word render tests test the folder. -RepoRoot
        # is a parameter so a test can point it at a fixture root; the real check passes the repository.
        param([string]$RepoRoot = $script:ciRepoRoot)
        $nodeMajor = Get-LoaCiNodeMajor
        $hasNode = ($nodeMajor -ge 0)
        $resolvable = Test-LoaCiNodePackageResolvable -HasNode $hasNode -FromPath $RepoRoot
        $folder = Test-Path -LiteralPath (Join-Path $RepoRoot 'node_modules\docx')
        return @{
            OnCi           = ($env:GITHUB_ACTIONS -eq 'true')
            NodeMajor      = $nodeMajor
            HasDocx        = ($resolvable -and $folder)
            HasImportExcel = (Test-LoaCiModuleAvailable -Name 'ImportExcel')
        }
    }
}

Describe 'CI prerequisites -- a missing optional test dependency fails the run on CI instead of skipping its tests (SF-10)' {

    It 'the real state of this machine has no prerequisite gap: not CI, or CI with node 18+, docx and ImportExcel installed' {
        $state = Get-LoaCiRealState
        $gaps = Get-LoaCiPrerequisiteGap -OnCi $state.OnCi -NodeMajor $state.NodeMajor -MinNodeMajor $script:ciMinNodeMajor `
            -HasDocx $state.HasDocx -HasImportExcel $state.HasImportExcel
        $gaps.Count | Should -Be 0 -Because ("on CI the tests that need node $($script:ciMinNodeMajor)+, the docx package and the ImportExcel module would skip " +
            "silently without them, and the install steps of .github/workflows/pester.yml are what provide them. Missing: " + ($gaps -join '; '))
    }

    It '<Case>' -ForEach @(
        @{ Case = 'on CI with node 24, docx and ImportExcel present: no gap'; OnCi = $true; NodeMajor = 24; MinNodeMajor = 18; HasDocx = $true; HasImportExcel = $true; Count = 0; Mentions = @(); Absent = @('node', 'docx', 'ImportExcel'); Says = @(); NotSays = @() }
        @{ Case = 'on CI with node missing (-1): one gap, naming node'; OnCi = $true; NodeMajor = -1; MinNodeMajor = 18; HasDocx = $true; HasImportExcel = $true; Count = 1; Mentions = @('node'); Absent = @('docx', 'ImportExcel'); Says = @('node is not on PATH'); NotSays = @('older than') }
        @{ Case = 'on CI with node 16: one gap, naming node'; OnCi = $true; NodeMajor = 16; MinNodeMajor = 18; HasDocx = $true; HasImportExcel = $true; Count = 1; Mentions = @('node'); Absent = @('docx', 'ImportExcel'); Says = @('node major version 16 is older than the required 18'); NotSays = @('not on PATH') }
        @{ Case = 'on CI with node 17, one below the bar: one gap, naming node'; OnCi = $true; NodeMajor = 17; MinNodeMajor = 18; HasDocx = $true; HasImportExcel = $true; Count = 1; Mentions = @('node'); Absent = @('docx', 'ImportExcel'); Says = @('node major version 17 is older than the required 18'); NotSays = @('not on PATH') }
        @{ Case = 'on CI with node 18, exactly the bar: no gap'; OnCi = $true; NodeMajor = 18; MinNodeMajor = 18; HasDocx = $true; HasImportExcel = $true; Count = 0; Mentions = @(); Absent = @('node', 'docx', 'ImportExcel'); Says = @(); NotSays = @() }
        @{ Case = 'on CI with docx missing: one gap, naming docx'; OnCi = $true; NodeMajor = 24; MinNodeMajor = 18; HasDocx = $false; HasImportExcel = $true; Count = 1; Mentions = @('docx'); Absent = @('node', 'ImportExcel'); Says = @('docx npm package does not resolve from the repository root'); NotSays = @() }
        @{ Case = 'on CI with ImportExcel missing: one gap, naming ImportExcel'; OnCi = $true; NodeMajor = 24; MinNodeMajor = 18; HasDocx = $true; HasImportExcel = $false; Count = 1; Mentions = @('ImportExcel'); Absent = @('node', 'docx'); Says = @('ImportExcel PowerShell module is not available'); NotSays = @() }
        @{ Case = 'on CI with docx and ImportExcel missing: exactly two gaps, node not among them'; OnCi = $true; NodeMajor = 24; MinNodeMajor = 18; HasDocx = $false; HasImportExcel = $false; Count = 2; Mentions = @('docx', 'ImportExcel'); Absent = @('node'); Says = @('docx npm package does not resolve', 'ImportExcel PowerShell module is not available'); NotSays = @() }
        @{ Case = 'on CI with all three missing: exactly three gaps, one each'; OnCi = $true; NodeMajor = -1; MinNodeMajor = 18; HasDocx = $false; HasImportExcel = $false; Count = 3; Mentions = @('node', 'docx', 'ImportExcel'); Absent = @(); Says = @('node is not on PATH', 'docx npm package does not resolve', 'ImportExcel PowerShell module is not available'); NotSays = @('older than') }
        @{ Case = 'off CI with all three missing: no gap, a laptop may skip'; OnCi = $false; NodeMajor = -1; MinNodeMajor = 18; HasDocx = $false; HasImportExcel = $false; Count = 0; Mentions = @(); Absent = @('node', 'docx', 'ImportExcel'); Says = @(); NotSays = @() }
        @{ Case = 'off CI with node 16: no gap'; OnCi = $false; NodeMajor = 16; MinNodeMajor = 18; HasDocx = $true; HasImportExcel = $true; Count = 0; Mentions = @(); Absent = @('node'); Says = @(); NotSays = @() }
    ) {
        $gaps = Get-LoaCiPrerequisiteGap -OnCi $OnCi -NodeMajor $NodeMajor -MinNodeMajor $MinNodeMajor -HasDocx $HasDocx -HasImportExcel $HasImportExcel
        ($gaps -is [string[]]) | Should -BeTrue -Because 'callers count and join the sentences: the answer is always a string array, never $null and never a bare string'
        $gaps.Count | Should -Be $Count -Because "the gaps were: $($gaps -join ' | ')"
        foreach ($word in $Mentions) {
            @($gaps | Where-Object { $_ -match [regex]::Escape($word) }).Count | Should -Be 1 -Because "exactly one gap names $word (the gaps were: $($gaps -join ' | '))"
        }
        foreach ($word in $Absent) {
            @($gaps | Where-Object { $_ -match [regex]::Escape($word) }).Count | Should -Be 0 -Because "no gap may name $word here (the gaps were: $($gaps -join ' | '))"
        }
        # The wording itself: a missing node and an old node are different facts with different sentences, and neither may read as the other.
        foreach ($phrase in $Says) {
            ($gaps -join ' | ') | Should -Match ([regex]::Escape($phrase)) -Because "a gap says: $phrase"
        }
        foreach ($phrase in $NotSays) {
            ($gaps -join ' | ') | Should -Not -Match ([regex]::Escape($phrase)) -Because "no gap says: $phrase"
        }
    }

    It 'the bar the real check uses is node 18, the one the table above pins on both sides' {
        $script:ciMinNodeMajor | Should -Be 18 -Because 'node --test, the runner tests/JsSuite.Tests.ps1 needs, is a Node 18+ feature'
        # Both sides of the boundary through the very constant the real check passes, not a second literal. Each answer is
        # assigned first and the call is never wrapped in @(): the function returns its array whole, and @() would nest it.
        $below = Get-LoaCiPrerequisiteGap -OnCi $true -NodeMajor ($script:ciMinNodeMajor - 1) -MinNodeMajor $script:ciMinNodeMajor -HasDocx $true -HasImportExcel $true
        $at = Get-LoaCiPrerequisiteGap -OnCi $true -NodeMajor $script:ciMinNodeMajor -MinNodeMajor $script:ciMinNodeMajor -HasDocx $true -HasImportExcel $true
        $below.Count | Should -Be 1 -Because 'one major below the bar is a gap'
        $at.Count | Should -Be 0 -Because 'exactly the bar is enough'
    }

    It 'reads the major version out of node -v text, and anything else as -1 so an unparsed answer never passes: <Label>' -ForEach @(
        @{ Label = 'v24.14.0'; Text = 'v24.14.0'; Major = 24 }
        @{ Label = 'v18.0.0'; Text = 'v18.0.0'; Major = 18 }
        @{ Label = 'v8.17.0, a one-digit major'; Text = 'v8.17.0'; Major = 8 }
        @{ Label = 'padded, with a line break'; Text = "  v20.11.1`r`n"; Major = 20 }
        @{ Label = 'v18 without a dot'; Text = 'v18'; Major = -1 }
        @{ Label = '24.14.0 without the v'; Text = '24.14.0'; Major = -1 }
        @{ Label = 'an error message'; Text = 'node: command not found'; Major = -1 }
        @{ Label = 'empty'; Text = ''; Major = -1 }
        @{ Label = 'blanks only'; Text = '   '; Major = -1 }
        @{ Label = 'null'; Text = $null; Major = -1 }
    ) {
        # Not `$major`: PowerShell variable names ignore case, so that would overwrite the expected `$Major` of the row and compare the
        # answer with itself (a first draft did exactly that, and a mutant that accepted "v18" survived it).
        $actual = ConvertFrom-LoaCiNodeVersion -Text $Text
        $actual | Should -BeOfType ([int])
        $actual | Should -Be $Major
    }

    It 'docx counts as present only when its folder is in the repository root itself, not merely resolvable from a folder above it' {
        $hasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)
        # A fake docx package ONE folder above a fake repository root: node's resolution walks up and finds it from the root,
        # but the root's own node_modules has none, which is what the Word render tests (DocxBrand, AssessmentDoc) test.
        $outer = Join-Path $TestDrive 'docx-above-the-root'
        $package = Join-Path $outer 'node_modules\docx'
        $root = Join-Path $outer 'repo'
        New-Item -ItemType Directory -Path $package, $root -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $package 'package.json') -Value '{"name":"docx","version":"0.0.0","main":"index.js"}' -Encoding ascii
        Set-Content -LiteralPath (Join-Path $package 'index.js') -Value 'module.exports = {};' -Encoding ascii
        Test-LoaCiNodePackageResolvable -HasNode $hasNode -FromPath $root | Should -Be $hasNode -Because 'with node, the package one folder up resolves from the root'
        (Get-LoaCiRealState -RepoRoot $root).HasDocx | Should -BeFalse -Because 'resolvable from above is not installed in the root: the render tests would skip'
        # Once the folder is in the root itself, it is present (given node to resolve it with).
        $inRoot = Join-Path $root 'node_modules\docx'
        New-Item -ItemType Directory -Path $inRoot -Force | Out-Null
        Copy-Item -Path (Join-Path $package '*') -Destination $inRoot
        (Get-LoaCiRealState -RepoRoot $root).HasDocx | Should -Be $hasNode
    }

    It 'the probes can answer both ways on any machine: a built-in module and a module that exists resolve, a name that cannot exist does not' {
        $hasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)
        # Without node the probe short-circuits to false; with node a built-in resolves. Either way the answer equals $hasNode,
        # so a probe stuck on $false (or on $true) fails on any machine that has node.
        Test-LoaCiNodePackageResolvable -HasNode $hasNode -FromPath $script:ciRepoRoot -Package 'node:fs' | Should -Be $hasNode
        Test-LoaCiNodePackageResolvable -HasNode $hasNode -FromPath $script:ciRepoRoot -Package 'loa-no-such-package-guard' | Should -BeFalse
        Test-LoaCiNodePackageResolvable -HasNode $false -FromPath $script:ciRepoRoot | Should -BeFalse -Because 'no node, nothing to resolve with'
        # Pester itself is on the module path of every run of this file; a made-up name is not.
        Test-LoaCiModuleAvailable -Name 'Pester' | Should -BeTrue
        Test-LoaCiModuleAvailable -Name 'LoaNoSuchModuleGuard' | Should -BeFalse
    }

    # The reader of the real state, field by field. The first It of this Describe only RUNS Get-LoaCiRealState, and on a machine that has
    # everything (a laptop, a healthy runner) a reader stuck on "not CI", on "ImportExcel present", on one node major or on one docx answer
    # passes it: off CI nothing is asserted, and a true answer from a machine that has the module cannot be told from a stuck one. So each
    # field is forced through its own source and must come out as that source said, both ways, on any machine: OnCi through the real
    # environment variable (put back exactly, in a finally: the rest of the run reads it too), the others through a Mock of the probe they
    # call (the mock answers without a ParameterFilter, so there is no fall-through to the real probe; the asked name is asserted after).
    It 'OnCi follows GITHUB_ACTIONS: the value true says CI, no variable and any other value say not CI: <Case>' -ForEach @(
        @{ Case = 'set to true'; Present = $true; Value = 'true'; Expected = $true }
        @{ Case = 'not set'; Present = $false; Value = $null; Expected = $false }
        @{ Case = 'set to false'; Present = $true; Value = 'false'; Expected = $false }
    ) {
        $hadVariable = Test-Path Env:GITHUB_ACTIONS
        $priorValue = $env:GITHUB_ACTIONS
        try {
            if ($Present) { $env:GITHUB_ACTIONS = $Value }
            elseif ($hadVariable) { Remove-Item Env:GITHUB_ACTIONS }
            $state = Get-LoaCiRealState
        }
        finally {
            # Exactly as it was: removed when it was not set (an empty string would still be a set variable), the old value otherwise.
            if ($hadVariable) { $env:GITHUB_ACTIONS = $priorValue }
            elseif (Test-Path Env:GITHUB_ACTIONS) { Remove-Item Env:GITHUB_ACTIONS }
        }
        $state.OnCi | Should -BeOfType ([bool])
        $state.OnCi | Should -Be $Expected -Because "the case is: $Case"
        # The restore is asserted too: a test that left the variable changed would change what every later test in this process reads.
        (Test-Path Env:GITHUB_ACTIONS) | Should -Be $hadVariable -Because 'the variable is put back as it was found'
        [string]$env:GITHUB_ACTIONS | Should -BeExactly ([string]$priorValue)
    }

    It 'HasImportExcel is what the module probe answers for ImportExcel on this machine, and that probe does not answer yes to everything' {
        (Get-LoaCiRealState).HasImportExcel | Should -Be (Test-LoaCiModuleAvailable -Name 'ImportExcel')
        # Without this the equality above is true-equals-true on a machine that has the module and a probe stuck on $true.
        Test-LoaCiModuleAvailable -Name 'LoaNoSuchModuleGuard' | Should -BeFalse -Because 'a probe that says yes for a module that cannot exist proves nothing about ImportExcel'
    }

    It 'HasImportExcel carries the module probe''s answer for ImportExcel, whichever way it answers: <Case>' -ForEach @(
        @{ Case = 'the probe says the module is missing'; Answer = $false }
        @{ Case = 'the probe says the module is there'; Answer = $true }
    ) {
        Mock Test-LoaCiModuleAvailable { $Answer }
        $state = Get-LoaCiRealState
        $state.HasImportExcel | Should -BeOfType ([bool])
        $state.HasImportExcel | Should -Be $Answer -Because "the case is: $Case"
        Should -Invoke Test-LoaCiModuleAvailable -Times 1 -Exactly -ParameterFilter { $Name -eq 'ImportExcel' } -Because 'the state asks about ImportExcel, once, and about no other module'
    }

    It 'NodeMajor carries the node probe''s answer unchanged, whatever it is: <Case>' -ForEach @(
        @{ Case = 'no usable node (-1)'; Answer = -1 }
        @{ Case = 'node 17, one below the bar'; Answer = 17 }
        @{ Case = 'node 24'; Answer = 24 }
    ) {
        Mock Get-LoaCiNodeMajor { $Answer }
        $state = Get-LoaCiRealState
        $state.NodeMajor | Should -BeOfType ([int])
        $state.NodeMajor | Should -Be $Answer -Because "the case is: $Case"
    }

    It 'HasDocx needs both halves, node resolving docx from the root and its folder in the root: <Case>' -ForEach @(
        @{ Case = 'resolvable, and the folder is in the root'; Id = 'both'; Resolvable = $true; Folder = $true; Expected = $true }
        @{ Case = 'resolvable from a folder above, none in the root'; Id = 'above'; Resolvable = $true; Folder = $false; Expected = $false }
        @{ Case = 'the folder is in the root, node cannot resolve it'; Id = 'unresolvable'; Resolvable = $false; Folder = $true; Expected = $false }
        @{ Case = 'neither'; Id = 'neither'; Resolvable = $false; Folder = $false; Expected = $false }
    ) {
        $fixtureRoot = Join-Path $TestDrive "docx-halves-$Id"
        New-Item -ItemType Directory -Path $fixtureRoot -Force | Out-Null
        if ($Folder) { New-Item -ItemType Directory -Path (Join-Path $fixtureRoot 'node_modules\docx') -Force | Out-Null }
        Mock Test-LoaCiNodePackageResolvable { $Resolvable }
        $state = Get-LoaCiRealState -RepoRoot $fixtureRoot
        $state.HasDocx | Should -BeOfType ([bool])
        $state.HasDocx | Should -Be $Expected -Because "the case is: $Case"
    }
}
