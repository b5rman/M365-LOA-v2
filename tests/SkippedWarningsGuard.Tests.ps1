# SkippedWarningsGuard.Tests.ps1 -- regression tests for the empty-collection-falsy bug in the
# $SkippedWarnings accumulator guards across the collection modules.
#
# Bug: `if ($SkippedWarnings) { [void]$SkippedWarnings.Add(...) }` silently skips the Add when
# $SkippedWarnings is an EMPTY [System.Collections.Generic.List[string]], because PowerShell
# coerces an empty collection to $false in a boolean context. When a collection function's
# ONLY failure is the one being recorded (the list is still empty at that point), the warning
# never reaches the orchestrator's end-of-run "collection completed with N warning(s)" summary.
# Fixed by guarding with `if ($null -ne $SkippedWarnings)`, which preserves the optional-parameter
# null-guard while still recording the first warning on an empty list.
#
# Discovered during PR5 (PstnCollection), where the identical bug caused a failing test;
# PstnCollection.psm1 is the reference fix. Per this suite's convention (see
# OrchestratorGuards.Tests.ps1), functions that cannot be cheaply invoked in isolation are
# covered by (a) inline-replicated behavioral logic and (b) static source-shape assertions.
#
# The bug also has a compound-condition shape: `if (<cond> -and $SkippedWarnings) { ... }`
# (GraphCollection.psm1's sequential-download-failure path) -- same falsy-empty-list defect,
# but the "if ($SkippedWarnings)" source-shape regex below does not match it, so it is covered
# by a second, separate source-invariant assertion.

BeforeAll {
    $script:modulesDir = Join-Path $PSScriptRoot '..\modules'
    # Collection modules that take an optional [List[string]]$SkippedWarnings accumulator.
    # PstnCollection.psm1 arrives with PR5; the source-invariant block below only asserts over
    # modules that actually exist, so this suite is correct on master and auto-covers Pstn once
    # PR5 merges.
    $script:knownCollectionModules = @(
        'GraphCollection.psm1'
        'ExoCollection.psm1'
        'EntraCollection.psm1'
        'SkuInventory.psm1'
        'PstnCollection.psm1'
        'ComplianceCollection.psm1'   # DR-024 (PR-2 Task 19): gained -SkippedWarnings
        'PbiActivityCollection.psm1'  # Task 2: the Power BI collector soft-fails through the same accumulator
        'AuditLogCollection.psm1'     # audit-log collector plumbing: every submit/drain warning goes through ONE guarded helper
    )
    $script:presentCollectionModules = $script:knownCollectionModules |
        Where-Object { Test-Path (Join-Path $script:modulesDir $_) }
}

Describe 'PowerShell empty-collection boolean coercion (documents the root cause)' {
    It 'Coerces an EMPTY [List[string]] to $false in a boolean context (the bug trigger)' {
        $list = [System.Collections.Generic.List[string]]::new()
        [bool]$list        | Should -BeFalse   # why `if ($list)` drops the first Add
        ($null -ne $list)  | Should -BeTrue    # why the corrected guard still fires
    }

    It 'Coerces a NON-empty [List[string]] to $true (so the bug only bites on the FIRST entry)' {
        $list = [System.Collections.Generic.List[string]]::new()
        $list.Add('x')
        [bool]$list | Should -BeTrue
    }
}

Describe 'SkippedWarnings accumulator guard idiom (behavioral, inline-replicated)' {
    # Models the exact `catch { <guard> { [void]$SkippedWarnings.Add($msg) } }` shape used
    # throughout the collection modules, for the case that bites: the recorded failure is the
    # FIRST entry, so the list is still empty when the guard is evaluated.
    function script:Add-WarningBareTruthiness {
        param([System.Collections.Generic.List[string]]$SkippedWarnings, [string]$Message)
        if ($SkippedWarnings) { [void]$SkippedWarnings.Add($Message) }              # BUGGY form
    }
    function script:Add-WarningNullCheck {
        param([System.Collections.Generic.List[string]]$SkippedWarnings, [string]$Message)
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add($Message) }    # FIXED form
    }

    It 'Characterization: the bare-truthiness form DROPS the first warning on an empty list' {
        $warns = [System.Collections.Generic.List[string]]::new()
        Add-WarningBareTruthiness -SkippedWarnings $warns -Message 'Copilot usage report (beta) - boom'
        $warns.Count | Should -Be 0   # the defect: the sole failure is never summarized
    }

    It 'Regression: the $null-ne form RECORDS the first warning on an empty list' {
        $warns = [System.Collections.Generic.List[string]]::new()
        Add-WarningNullCheck -SkippedWarnings $warns -Message 'Copilot usage report (beta) - boom'
        $warns.Count | Should -Be 1
        $warns[0]    | Should -BeLike '*Copilot usage report (beta)*'
    }

    It 'Regression: the $null-ne form APPENDS to an already-populated list (no behavior change on the common path)' {
        $warns = [System.Collections.Generic.List[string]]::new()
        $warns.Add('earlier failure')
        Add-WarningNullCheck -SkippedWarnings $warns -Message 'second failure'
        $warns.Count | Should -Be 2
    }

    It 'Regression: the $null-ne form no-ops when no accumulator is supplied ($null), preserving the optional-parameter contract' {
        { Add-WarningNullCheck -SkippedWarnings $null -Message 'x' } | Should -Not -Throw
    }
}

Describe 'Source invariant: collection modules use the $null-ne guard, never bare truthiness' {
    It 'At least one collection module is present to assert over (guards against a broken module path)' {
        @($script:presentCollectionModules).Count | Should -BeGreaterThan 0
    }

    It 'No present collection module contains a bare "if ($SkippedWarnings)" truthiness guard' {
        foreach ($m in $script:presentCollectionModules) {
            $src = Get-Content (Join-Path $script:modulesDir $m) -Raw
            # The bare-truthiness guard on the accumulator itself is the defect. `.Count`-based
            # checks (e.g. the orchestrator's `if ($SkippedWarnings.Count -gt 0)`) are unaffected
            # because they never match the "$SkippedWarnings)" shape.
            $bare = ([regex]'if\s*\(\s*\$SkippedWarnings\s*\)').Matches($src).Count
            $bare | Should -Be 0 -Because "$m must not use the empty-collection-falsy guard"
        }
    }

    It 'No present collection module contains a bare "-and $SkippedWarnings)" compound truthiness guard' {
        foreach ($m in $script:presentCollectionModules) {
            $src = Get-Content (Join-Path $script:modulesDir $m) -Raw
            # Only matches when $SkippedWarnings directly follows "-and" (whitespace only
            # in between) -- the fixed form inserts "$null -ne " between them, so it never
            # matches here. Catches GraphCollection.psm1's sequential-retry-failure guard
            # (`if ($null -eq $reportResults[$rptName] -and $SkippedWarnings)`), a second
            # bare-truthiness shape the "if (...)"-only regex above cannot see.
            # NOTE: this still only catches "-and $SkippedWarnings)"; a reversed compound
            # ("if ($SkippedWarnings -and <cond>)") would trip neither this nor the bare
            # "if (...)" regex above. No such site exists today -- a regex-based check has
            # this blind spot inherently; an AST-based check would be needed to close it.
            $bareCompound = ([regex]'-and\s+\$SkippedWarnings\s*\)').Matches($src).Count
            $bareCompound | Should -Be 0 -Because "$m must not use the empty-collection-falsy guard in a compound condition"
        }
    }

    It 'Every present collection module that guards $SkippedWarnings uses the $null-ne form' {
        $totalNullNeGuards = 0
        foreach ($m in $script:presentCollectionModules) {
            $src = Get-Content (Join-Path $script:modulesDir $m) -Raw
            # Permissive on purpose: matches "$null -ne $SkippedWarnings" wherever it appears
            # (both the strict "if ($null -ne $SkippedWarnings)" shape AND the compound
            # "-and $null -ne $SkippedWarnings)" shape), so this floor actually counts every
            # corrected guard instead of undercounting by the compound one.
            $totalNullNeGuards += ([regex]'\$null\s+-ne\s+\$SkippedWarnings').Matches($src).Count
        }
        # As of this fix: EntraCollection(4) + ExoCollection(6) + GraphCollection(3, incl. the
        # 1 compound) + SkuInventory(9) + PstnCollection(2, pre-existing reference fix) = 24.
        # Audit-log collector plumbing PR: +2 = AuditLogCollection(1, the one helper every submit and
        # drain warning goes through) + ExoCollection(+1, the audit-ingestion preflight) = 26.
        # -BeGreaterOrEqual (not -Be) so future PRs can add MORE guarded failure sites without
        # breaking this test -- but a guard silently deleted or reverted to bare truthiness
        # drops the count, which this floor catches.
        $totalNullNeGuards | Should -BeGreaterOrEqual 26 -Because 'a guard must not be silently deleted or reverted to bare truthiness'
    }

    It 'PbiActivityCollection.psm1 carries exactly 6 RUNTIME $null-ne guards (the shared total cannot see a per-module regression)' {
        # The tenant-wide floor above is a SUM: deleting a guard from the Power BI collector
        # while any other module gained one leaves it green. The Power BI collector soft-fails
        # on the connection state, the token, a 401/403 from the admin API, a truncated
        # workspace list and a truncated event walk -- each of those has to reach the
        # end-of-run rollup, or the operator reads a partial collection as a measured zero.
        #
        # COMMENT LINES ARE STRIPPED FIRST (CodeRabbit round 2, D5): the module's own
        # explanatory header quotes the guard's shape verbatim ("if ($null -ne
        # $SkippedWarnings)"), so a raw scan counted 7 for 6 real guards -- prose could have
        # covered for a deleted guard. Only executable lines are counted, and the count is
        # pinned EXACTLY rather than as a floor.
        # Mutation: delete or bare-truthiness any one of the 6 guards -> the count drops to 5
        # and this It fails. Adding a genuinely new guarded soft-fail exit is a deliberate
        # bump of this number, made in the same commit as the guard.
        $codeLines = @(Get-Content (Join-Path $script:modulesDir 'PbiActivityCollection.psm1') |
            Where-Object { $_ -notmatch '^\s*#' })
        $code = $codeLines -join "`n"
        $code | Should -Not -Match '(?m)^\s*#' -Because 'the comment strip must actually remove comment lines, or this guard is back to scanning prose'

        ([regex]'if\s*\(\s*\$null\s+-ne\s+\$SkippedWarnings\s*\)').Matches($code).Count |
            Should -Be 6 -Because 'each of the Power BI collector independent soft-fail exits summarizes through the accumulator'

        # NON-VACUITY: the strip must actually change this count. The module header quotes the
        # guard shape verbatim, so an unstripped scan sees strictly more -- if that ever stops
        # being true the strip is a no-op and this test proved nothing about it. Stated as a
        # comparison rather than an exact raw count so ADDING a comment cannot fail the build.
        $raw = Get-Content (Join-Path $script:modulesDir 'PbiActivityCollection.psm1') -Raw
        ([regex]'if\s*\(\s*\$null\s+-ne\s+\$SkippedWarnings\s*\)').Matches($raw).Count |
            Should -BeGreaterThan 6 -Because 'the module header documents the guard shape verbatim, which is exactly why the strip is needed'
    }

    It 'AuditLogCollection.psm1 carries exactly 1 RUNTIME $null-ne guard (the shared total cannot see a per-module regression)' {
        # The tenant-wide floor above is a SUM, and the live total already sits well over it (47 counted
        # against a floor of 26 when this pin was added): deleting the audit-log collector's one guard
        # leaves it green. Every submit, throttle, failure and drain warning of that collector goes
        # through ONE helper, Write-AuditLogSubmitWarning, so this single guard has two jobs: its
        # $null-ne form lets the FIRST warning of a run reach the end-of-run rollup (the list is still
        # empty then), and its presence lets a caller pass no accumulator at all.
        #
        # COMMENT LINES ARE STRIPPED FIRST, with the same filter as the Power BI It above, so prose that
        # quotes the guard shape can never cover for a deleted guard. Today this module's comments do not
        # quote it (the raw scan reads 1 too), so unlike the Power BI It there is no raw-greater-than-
        # stripped comparison to make here; the strip is the defence against a comment that quotes the
        # shape later. The count is pinned EXACTLY rather than as a floor.
        # Mutation: delete the guard (the Add then runs unguarded) or turn it into a bare
        # `if ($SkippedWarnings)` -> the count drops to 0 and this It fails, while the floor above stays
        # green. Adding a genuinely new guarded exit is a deliberate bump of this number, made in the
        # same commit as the guard.
        $codeLines = @(Get-Content (Join-Path $script:modulesDir 'AuditLogCollection.psm1') |
            Where-Object { $_ -notmatch '^\s*#' })
        $code = $codeLines -join "`n"
        $code | Should -Not -Match '(?m)^\s*#' -Because 'the comment strip must actually remove comment lines, or this guard is back to scanning prose'

        ([regex]'if\s*\(\s*\$null\s+-ne\s+\$SkippedWarnings\s*\)').Matches($code).Count |
            Should -Be 1 -Because 'every submit and drain warning of the audit-log collector reaches the end-of-run rollup through its one guarded helper, Write-AuditLogSubmitWarning'
    }
}
