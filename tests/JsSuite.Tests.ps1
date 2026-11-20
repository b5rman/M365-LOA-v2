# JsSuite.Tests.ps1 -- the Pester wrapper around tests/js, the Node test suite for the
# two .docx generators (generate-report.js and remediation-doc.js). That suite had no
# tracked entry point: its only runner was the "test" script in the gitignored
# package.json, so on a clone nothing ran it and the repo's single gate -- this local
# Pester run, CI being disabled -- never saw it.

# node and the docx npm package are OPTIONAL dependencies here. docx installs from that
# same gitignored package.json, so a fresh clone has no node_modules and neither
# generator can start at all. When node or docx is missing this file SKIPS the Node
# suite loudly rather than failing it, so the gate stays runnable on a machine that has
# never run the docx post-processors' install. What the guard proves: every test in
# tests/js passes, per file, with a non-zero pass count and zero failures. What it does
# NOT prove: anything at all on a machine where the suite skipped -- read the warning.
#
# TWO Pester 5 scoping facts drive the shape of this file, both measured rather than
# assumed:
#   1. -Skip and -TestCases are evaluated at DISCOVERY. A value assigned in BeforeAll is
#      still unset then, so -Skip:(-not $ctx.CanRun) would read as -Skip:$true and skip
#      the Node suite on EVERY machine, and -TestCases would collapse to a single It with
#      no bound variable. So the flags are computed at FILE scope, as
#      tests/HeatmapHtml.Tests.ps1 already does for its own $script:hasNode.
#   2. A $script: variable set at discovery is NOT visible inside an It at RUN time,
#      but a FUNCTION declared at file scope is. So the whole derivation lives in
#      Get-LoaJsSuiteContext and is called once per phase -- one source of truth, no
#      duplicated literals that could drift between what is skipped and what is checked.

function script:Get-LoaNodeMajor {
    # -1 means "no usable node", which is why every caller compares with -ge and never
    # treats an unparsed version as a passing one.
    if (-not (Get-Command node -ErrorAction SilentlyContinue)) { return -1 }
    $raw = & node -v 2>$null
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace([string]$raw)) { return -1 }
    $m = [regex]::Match(([string]$raw).Trim(), '^v(\d+)\.')
    if (-not $m.Success) { return -1 }
    return [int]$m.Groups[1].Value
}

function script:Test-LoaNodePackageResolvable {
    # The SAME probe tests/js/helpers/cli.js runs at module load, so the wrapper and the
    # suite cannot disagree about what "installed" means. -Package exists so the guard
    # below can prove this really resolves a module instead of returning a constant.
    param([bool]$HasNode, [string]$FromPath, [string]$Package = 'docx')
    if (-not $HasNode) { return $false }
    & node -e "require.resolve(process.argv[2],{paths:[process.argv[1]]})" $FromPath $Package 2>$null | Out-Null
    return ($LASTEXITCODE -eq 0)
}

function script:Get-LoaJsSuiteContext {
    # $PSScriptRoot inside a function binds to the file that DECLARED it, so this
    # resolves the repo root identically at discovery and at run time.
    $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $dir = Join-Path (Join-Path $root 'tests') 'js'

    $major = Get-LoaNodeMajor
    $hasNode = ($major -ge 0)
    # node --test became a stable runner in Node 18.
    $minMajor = 18
    $nodeOk = ($major -ge $minMajor)
    $hasDocx = Test-LoaNodePackageResolvable -HasNode $hasNode -FromPath $root

    return @{
        Root      = $root
        Dir       = $dir
        NodeMajor = $major
        HasNode   = $hasNode
        MinMajor  = $minMajor
        NodeOk    = $nodeOk
        HasDocx   = $hasDocx
        CanRun    = ($nodeOk -and $hasDocx)
        # A hung child must fail this container, never hang the whole Pester run.
        TimeoutMs = 120000
        # A FLOOR, deliberately well under the current count: it must not need editing
        # every time a test is added, and it must not read as a measured total (the
        # measured numbers live in the release notes, which are regenerated per release).
        # What it catches is the suite collapsing to a fragment of itself.
        MinTotalPass = 140
        MinFiles  = 5
        Helpers   = @('cli.js', 'docx.js', 'extract.js')
        Expected  = @(
            'extraction-guards.test.js',
            'generate-report.helpers.test.js',
            'generate-report.render.test.js',
            'remediation-doc.helpers.test.js',
            'remediation-doc.validator.test.js'
        )
        Files     = @(
            if (Test-Path -LiteralPath $dir) {
                Get-ChildItem -LiteralPath $dir -Filter *.test.js -File | Sort-Object Name
            }
        )
    }
}

function script:Invoke-LoaNodeTestFile {
    # Every input is a parameter: a $script: variable set at discovery would read as
    # $null here (fact 2 above), and a null Root or TimeoutMs would fail confusingly.
    param([string]$Path, [string]$Root, [int]$TimeoutMs)

    $tmp = [System.IO.Path]::GetTempPath()
    $outFile = Join-Path $tmp ("loa-jssuite-out-$([guid]::NewGuid().ToString('N')).txt")
    $errFile = Join-Path $tmp ("loa-jssuite-err-$([guid]::NewGuid().ToString('N')).txt")
    try {
        # Start-Process, not an inline call: a native call blocks until the child exits,
        # so a Stopwatch could measure a hang but never end one. This can actually kill
        # it. One explicit FILE path per call -- "node --test <dir>" on Node 22+ treats
        # the argument as a module path and dies with "Cannot find module" (measured on
        # Node 24) -- and the reporter is pinned to tap so the parse below never depends
        # on TTY detection.
        #
        # The path is wrapped in double quotes by hand because Start-Process joins an
        # -ArgumentList ARRAY with single spaces and quotes nothing: a path with a space in
        # it (a checkout under "D:\Some Folder\...", as the self-hosted CI runner's work
        # folder is) reached node as two arguments, and node answered "Could not find
        # '<first half>, <second half>'". Quoted, node's own argument parsing reads it back
        # as ONE argument. Plain wrapping is a complete quoting here: this is always a FILE
        # path, which never ends in a backslash, and a Windows path cannot hold a double
        # quote.
        $quotedPath = '"{0}"' -f $Path
        $p = Start-Process -FilePath 'node' `
            -ArgumentList @('--test', '--test-reporter=tap', $quotedPath) `
            -WorkingDirectory $Root -NoNewWindow -PassThru `
            -RedirectStandardOutput $outFile -RedirectStandardError $errFile

        if (-not $p.WaitForExit($TimeoutMs)) {
            try { $p.Kill($true) } catch { }
            # Read whatever the child managed to emit before it was killed. Returning an
            # empty Output here left a hang with no diagnostic at all -- the partial TAP
            # stream is usually the only clue as to which test wedged.
            $partial = @(
                (Get-Content -LiteralPath $outFile -Raw -ErrorAction SilentlyContinue)
                (Get-Content -LiteralPath $errFile -Raw -ErrorAction SilentlyContinue)
            ) -join "`n"
            return @{
                TimedOut = $true
                ExitCode = -1
                Pass     = -1
                Fail     = -1
                Output   = [string]$partial
            }
        }

        $text = @(
            (Get-Content -LiteralPath $outFile -Raw -ErrorAction SilentlyContinue)
            (Get-Content -LiteralPath $errFile -Raw -ErrorAction SilentlyContinue)
        ) -join "`n"

        # -1 means "the summary line was absent", which the Its below treat as a failure
        # rather than as a pass.
        $pass = -1
        $fail = -1
        $mp = [regex]::Match([string]$text, '(?m)^#\s+pass\s+(\d+)\s*$')
        $mf = [regex]::Match([string]$text, '(?m)^#\s+fail\s+(\d+)\s*$')
        if ($mp.Success) { $pass = [int]$mp.Groups[1].Value }
        if ($mf.Success) { $fail = [int]$mf.Groups[1].Value }

        return @{
            TimedOut = $false
            ExitCode = $p.ExitCode
            Pass     = $pass
            Fail     = $fail
            Output   = [string]$text
        }
    } finally {
        Remove-Item -LiteralPath $outFile, $errFile -Force -ErrorAction SilentlyContinue
    }
}

# Discovery-time copy: drives -Skip and -TestCases only.
$script:jsDiscovery = Get-LoaJsSuiteContext

if (-not $script:jsDiscovery.CanRun) {
    $jsWhy = if (-not $script:jsDiscovery.HasNode) {
        'node is not on PATH'
    } elseif (-not $script:jsDiscovery.NodeOk) {
        "node major $($script:jsDiscovery.NodeMajor) is older than the required $($script:jsDiscovery.MinMajor)"
    } else {
        'the docx npm package is not installed'
    }
    Write-Warning ("tests/js (the Node suite for the two docx generators) is SKIPPED: $jsWhy" +
        " -- install Node $($script:jsDiscovery.MinMajor)+ and run 'npm install --no-save docx@9.6.1' in $($script:jsDiscovery.Root) to run it.")
}

Describe 'tests/js -- the Node test suite for the two docx generators' -Skip:(-not $script:jsDiscovery.CanRun) {

    BeforeAll {
        $script:ctx = Get-LoaJsSuiteContext
        # Each file is invoked ONCE here and its parsed result cached, so the per-file
        # Its and the totals It below read the same run rather than re-invoking node.
        $script:jsResults = @{}
        foreach ($f in $script:ctx.Files) {
            $script:jsResults[$f.Name] = Invoke-LoaNodeTestFile -Path $f.FullName `
                -Root $script:ctx.Root -TimeoutMs $script:ctx.TimeoutMs
        }
    }

    It 'passes every test in <File> with no failures' -TestCases (@($script:jsDiscovery.Files | ForEach-Object { @{ File = $_.Name } })) {
        $r = $script:jsResults[$File]
        $r | Should -Not -BeNullOrEmpty -Because "$File should have been invoked"
        $r.TimedOut | Should -BeFalse -Because "$File must finish inside $($script:ctx.TimeoutMs)ms instead of hanging the run"
        $r.ExitCode | Should -Be 0 -Because "node --test must exit 0 for $File. TAP output:`n$($r.Output)"
        $r.Fail | Should -Be 0 -Because "the TAP summary must report no failures. TAP output:`n$($r.Output)"
        $r.Pass | Should -BeGreaterThan 0 -Because "a file reporting 0 passes tested nothing. TAP output:`n$($r.Output)"
    }

    It 'runs the whole suite rather than a fragment of it' {
        # Non-vacuity. Without this, deleting four of the five files -- or every test
        # inside them -- would still leave this container green.
        @($script:ctx.Files).Count | Should -BeGreaterOrEqual $script:ctx.MinFiles -Because 'tests/js holds five *.test.js files'
        $script:jsResults.Count | Should -Be @($script:ctx.Files).Count -Because 'every discovered file must have been invoked'
        $total = ($script:ctx.Files | ForEach-Object { $script:jsResults[$_.Name].Pass } | Measure-Object -Sum).Sum
        $total | Should -BeGreaterOrEqual $script:ctx.MinTotalPass -Because 'this is a floor, not the current count: falling under it means tests stopped running rather than that some were deliberately removed'
    }
}

Describe "tests/js -- the wrapper's own prerequisite and tracking guards" {

    BeforeAll {
        $script:ctx = Get-LoaJsSuiteContext
    }

    It 'the docx probe short-circuits to false when node is absent' {
        # The skip flag must be DERIVED. A hardcoded $true would skip the Node suite on
        # every machine and nothing would say so.
        Test-LoaNodePackageResolvable -HasNode $false -FromPath $script:ctx.Root | Should -BeFalse
    }

    It 'the docx probe resolves a real module rather than returning a constant' -Skip:(-not $script:jsDiscovery.HasNode) {
        # Skipped, not failed, without node: this file must never turn a missing optional
        # dependency into a red gate -- that is the whole contract in the header. The
        # flag is the DISCOVERY-time one, because -Skip is evaluated then.
        #
        # Asked for a package that cannot exist, the same code path must answer false.
        # Keyed on the package NAME rather than on a directory, so this assumes nothing
        # about what happens to be installed above the host's temp folder.
        Test-LoaNodePackageResolvable -HasNode $true -FromPath $script:ctx.Root `
            -Package 'loa-no-such-package-guard' | Should -BeFalse

        # And its positive answer is checked against an INDEPENDENT probe -- a real
        # require() by node itself. Comparing the helper's output to $ctx.HasDocx, which
        # the same helper computed, only asserted that a function agrees with itself.
        #
        # require() walks up from the PROCESS working directory, which Pester does not
        # guarantee, so the probe is run from the repo root explicitly. (Measured: without
        # this the container fails when Pester is invoked from another directory.)
        Push-Location -LiteralPath $script:ctx.Root
        try {
            & node -e "require('docx')" 2>$null | Out-Null
            $requireWorks = ($LASTEXITCODE -eq 0)
        } finally {
            Pop-Location
        }
        Test-LoaNodePackageResolvable -HasNode $true -FromPath $script:ctx.Root `
            -Package 'docx' | Should -Be $requireWorks `
            -Because "the resolve-based probe must agree with an actual require() of the package"

        # The agreement above is only meaningful alongside a POSITIVE case: with docx
        # absent both sides are $false and the comparison holds trivially. A built-in
        # module is always resolvable wherever node runs, so this is the half that shows
        # the probe can answer $true at all rather than merely matching a failing
        # require(). Kept to a builtin deliberately -- it needs no install, so it cannot
        # become the reason this guard goes red on a clean checkout.
        Test-LoaNodePackageResolvable -HasNode $true -FromPath $script:ctx.Root `
            -Package 'node:fs' | Should -BeTrue `
            -Because "a built-in module must resolve, or the probe cannot report \$true at all"
    }

    It 'this machine has the full-ICU Node build the proposal generator needs' -Skip:(-not $script:jsDiscovery.HasNode) {
        # remediation-doc.js formats every euro figure with
        # toLocaleString('de-DE'). On a small-icu build that silently falls back to
        # en-US and the customer proposal ships the wrong thousands separator. The Node
        # suite SKIPS its grouping assertions there (it cannot fix the runtime it is
        # given); this It FAILS instead, because a machine that builds the deliverables
        # must have the locale data those deliverables depend on.
        #
        # It lives in the UNGATED Describe, gated only on node itself: inside the
        # CanRun-gated block it also went silent whenever docx was absent, so a
        # node-present, small-ICU, docx-absent machine skipped the one check that would
        # have told it the proposal would be mis-formatted. Now the only thing that
        # silences it is having no node to ask.
        $probe = & node -e "process.stdout.write(new Intl.NumberFormat('de-DE').resolvedOptions().locale)" 2>$null
        $LASTEXITCODE | Should -Be 0 -Because "the ICU probe itself must run"
        ([string]$probe).Trim() | Should -Be 'de-DE' -Because 'remediation-doc.js formats euros with toLocaleString(''de-DE''); a build whose ICU data lacks that locale renders the wrong thousands separator in the customer proposal. Install a full-icu Node build (or set NODE_ICU_DATA).'
    }

    It 'the node major version is read from node itself, not assumed' {
        $major = Get-LoaNodeMajor
        $major | Should -Be $script:ctx.NodeMajor
        if ($script:ctx.HasNode) {
            $major | Should -BeGreaterThan 0 -Because 'a present node reports a real major version'
            ([string](& node -v)).Trim() | Should -BeLike "v$major.*" -Because 'the parsed major must match what node prints'
        } else {
            $major | Should -Be -1 -Because 'an absent node must read as -1, never as a passing version'
        }
    }

    It 'the five Node test files are present in the checkout' {
        # Tracking guard: tests/js was untracked until this branch. A future .gitignore
        # line -- or a stray delete -- that hid the suite would fail here instead of
        # turning it green by absence.
        Test-Path -LiteralPath $script:ctx.Dir | Should -BeTrue -Because 'tests/js must exist in the checkout'
        $names = @($script:ctx.Files | ForEach-Object { $_.Name })
        $names.Count | Should -BeGreaterOrEqual $script:ctx.MinFiles
        @($script:ctx.Expected).Count | Should -Be 5 -Because 'the expected-file list must not be empty, or this loop asserts nothing'
        foreach ($expected in $script:ctx.Expected) {
            $names | Should -Contain $expected
        }
    }

    It 'the three shared helper modules are present in the checkout' {
        @($script:ctx.Helpers).Count | Should -Be 3 -Because 'the helper list must not be empty, or this loop asserts nothing'
        foreach ($h in $script:ctx.Helpers) {
            Test-Path -LiteralPath (Join-Path $script:ctx.Dir (Join-Path 'helpers' $h)) |
                Should -BeTrue -Because "tests/js/helpers/$h is required by the test files"
        }
    }

    It 'runs a node test file whose path contains a space' -Skip:(-not $script:jsDiscovery.NodeOk) {
        # Regression guard for the quoting in Invoke-LoaNodeTestFile. Start-Process joins an
        # -ArgumentList array with single spaces and quotes nothing, so before the path was
        # wrapped in double quotes any checkout under a folder with a space in its name (the
        # self-hosted CI runner's work folder is one) handed node the two halves of the path
        # as two files, and every file in tests/js failed with "Could not find".
        #
        # Gated on NodeOk, not only HasNode: `node --test` is the Node 18+ runner, so on an
        # older node this would fail for a reason that has nothing to do with quoting (the
        # Node suite's own CanRun gate makes the same cut). It needs no docx, so unlike that
        # suite it also runs on a fresh clone.
        #
        # The folder is the TestDrive's, with a space in its NAME, and it is the working
        # directory too -- the runner's situation exactly. The probe file asserts on its OWN
        # path, so the fixture cannot quietly lose its space and turn this into a test of
        # nothing; the Should -Match below checks the same thing from this side.
        $spaceDir = Join-Path $TestDrive 'folder with a space'
        New-Item -ItemType Directory -Path $spaceDir -Force | Out-Null
        $spaceDir | Should -Match ' ' -Because 'the fixture folder must contain a space or this tests nothing'

        # The probe is a .cjs file, not .js: node reads a .js file as CommonJS or as an ES
        # module according to the nearest package.json above it, and the TestDrive sits under
        # TEMP, so a stray package.json with "type": "module" in or above TEMP would turn a
        # .js probe into an ES module, where require() and __filename do not exist, and this
        # test would fail for a reason that has nothing to do with quoting. .cjs is CommonJS
        # whatever any package.json says.
        $probeName = 'node was handed the whole path of a file in a folder whose name has a space'
        $spaceFile = Join-Path $spaceDir 'spaced-path.test.cjs'
        $probeLines = @(
            "'use strict';"
            "const test = require('node:test');"
            "const assert = require('node:assert');"
            "test('$probeName', () => {"
            "  assert.ok(__filename.includes(' '), 'expected a path with a space, got: ' + __filename);"
            "});"
        )
        Set-Content -LiteralPath $spaceFile -Value $probeLines -Encoding ascii

        $r = Invoke-LoaNodeTestFile -Path $spaceFile -Root $spaceDir -TimeoutMs $script:ctx.TimeoutMs
        $r.TimedOut | Should -BeFalse -Because 'a one-test probe must finish well inside the timeout'
        $r.ExitCode | Should -Be 0 -Because "node must find and run the file at a path with a space. TAP output:`n$($r.Output)"
        $r.Fail | Should -Be 0 -Because "the probe must pass. TAP output:`n$($r.Output)"
        $r.Pass | Should -Be 1 -Because "exactly the one probe test must have run. TAP output:`n$($r.Output)"
        # The pass count alone cannot show that the probe's own test ran: node's TAP reporter
        # reports a file that registers no test at all as ONE passing test named after the
        # FILE (measured), which would satisfy every assertion above. The probe's test name is
        # what proves its assertion on the path actually executed.
        $r.Output | Should -Match ('(?m)^\s*ok \d+ - ' + [regex]::Escape($probeName)) -Because "the probe's own test must appear as passed. TAP output:`n$($r.Output)"
    }
}
