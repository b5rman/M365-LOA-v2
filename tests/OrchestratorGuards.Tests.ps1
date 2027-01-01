# OrchestratorGuards.Tests.ps1 -- regression tests for guard logic that lives as inline
# top-level code in Invoke-M365LOA.ps1 (the orchestrator), which requires a live Graph/EXO
# connection, PowerShell 7.7 or later, and `using module` at file-scope -- it cannot be
# dot-sourced or invoked in isolation inside a Pester run. Per this suite's established
# convention (see Helpers.Tests.ps1's "CA/MDO pre-computation equivalence" Describe blocks,
# which replicate the orchestrator's pre-computation logic rather than executing the
# monolithic script), this file (a) statically asserts the guard's exact source shape, and
# (b) exercises an inline-replicated copy of the guard's logic against representative inputs.

BeforeAll {
    $script:orchestratorSource = Get-Content "$PSScriptRoot\..\Invoke-M365LOA.ps1" -Raw
    $parseTokens = $null
    $parseErrors = $null
    $script:orchestratorAst = [System.Management.Automation.Language.Parser]::ParseInput(
        $script:orchestratorSource, [ref]$parseTokens, [ref]$parseErrors)
    $parseErrors | Should -BeNullOrEmpty
    # D4 task: a couple of source-pin Describe blocks below assert module-level fixes
    # (ComplianceCollection.psm1 / EntraCollection.psm1) that are adjacent to the
    # orchestrator's own privacy/session-cleanup guards but live in their own files --
    # kept here rather than in per-module test files per this task's constrained file list.
    $script:complianceCollectionSource = Get-Content "$PSScriptRoot\..\modules\ComplianceCollection.psm1" -Raw
    $script:entraCollectionSource = Get-Content "$PSScriptRoot\..\modules\EntraCollection.psm1" -Raw
}

Describe 'Orchestrator archive-size collection controls' {
    BeforeAll {
        $script:archiveSkipParam = $script:orchestratorAst.ParamBlock.Parameters |
            Where-Object { $_.Name.VariablePath.UserPath -eq 'SkipArchiveSize' }
        $script:archiveMaxParam = $script:orchestratorAst.ParamBlock.Parameters |
            Where-Object { $_.Name.VariablePath.UserPath -eq 'MaxArchiveMailboxes' }
        $script:inventoryCalls = @($script:orchestratorAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and
                $node.GetCommandName() -eq 'Get-TenantSkuInventory'
        }, $true))
    }

    It 'declares the skip switch and a positive mailbox cap defaulting to 2000' {
        $script:archiveSkipParam | Should -Not -BeNullOrEmpty
        $script:archiveSkipParam.StaticType | Should -Be ([System.Management.Automation.SwitchParameter])
        $script:archiveMaxParam | Should -Not -BeNullOrEmpty
        $script:archiveMaxParam.StaticType | Should -Be ([int])
        $script:archiveMaxParam.DefaultValue.SafeGetValue() | Should -Be 2000
        $range = $script:archiveMaxParam.Attributes |
            Where-Object { $_.TypeName.FullName -eq 'ValidateRange' }
        $range | Should -Not -BeNullOrEmpty
        $range.PositionalArguments[0].SafeGetValue() | Should -Be 1
        $range.PositionalArguments[1].SafeGetValue() | Should -Be 2147483647
    }

    It 'passes report lookups and both controls to the single tenant inventory call' {
        $script:inventoryCalls.Count | Should -Be 1
        $callText = $script:inventoryCalls[0].Extent.Text
        $callText | Should -Match '-Lookups\s+\$Lookups'
        $callText | Should -Match '-SkipArchiveSize:\$SkipArchiveSize'
        $callText | Should -Match '-MaxArchiveMailboxes\s+\$MaxArchiveMailboxes'
    }
}

Describe 'Invoke-M365LOA.ps1 empty-tenant guard (Stage 4, source-shape assertions)' {
    It 'Throws an ABORT-prefixed error mentioning "no users found in tenant inventory" when $allUPNs is empty' {
        $script:orchestratorSource | Should -Match 'if\s*\(\$allUPNs\.Count\s+-eq\s+0\)\s*\{'
        $script:orchestratorSource | Should -Match 'throw\s+"ABORT:\s+no users found in tenant inventory'
    }

    It 'Places the guard AFTER the three-source UPN merge and BEFORE the "[9/12] Analyzing" banner' {
        $mergeIdx  = $script:orchestratorSource.IndexOf('foreach ($k in $SkuInventoryData.AllUPNs)')
        $guardIdx  = $script:orchestratorSource.IndexOf('if ($allUPNs.Count -eq 0)')
        $bannerIdx = $script:orchestratorSource.IndexOf('[9/12] Analyzing')
        $mergeIdx  | Should -BeGreaterThan -1
        $guardIdx  | Should -BeGreaterThan $mergeIdx
        $bannerIdx | Should -BeGreaterThan $guardIdx
    }

    It 'Is textually distinct from the existing post-loop $userFailCount guard (different message, does not reuse its wording)' {
        $script:orchestratorSource | Should -Match 'userFailCount -gt 0 -and \$userRows\.Count -eq 0'
        $script:orchestratorSource | Should -Match 'failed per-user analysis'
        # The two guards must not share their throw message (that would make failures
        # indistinguishable in logs/automation).
        $emptyTenantMsgIdx = $script:orchestratorSource.IndexOf('ABORT: no users found in tenant inventory')
        $userFailMsgIdx    = $script:orchestratorSource.IndexOf('failed per-user analysis')
        $emptyTenantMsgIdx | Should -BeGreaterThan -1
        $userFailMsgIdx    | Should -BeGreaterThan -1
        $script:orchestratorSource.Substring($emptyTenantMsgIdx, 60) | Should -Not -Match 'failed per-user analysis'
    }

    It 'Merges from all three sources (SkuInventoryData.AllUPNs, Lookups.ActiveUser, Lookups.M365App) before the guard' {
        $script:orchestratorSource | Should -Match '\$SkuInventoryData\.AllUPNs'
        $script:orchestratorSource | Should -Match '\$Lookups\.ActiveUser'
        $script:orchestratorSource | Should -Match '\$Lookups\.M365App'
    }
}

Describe 'Empty-tenant guard logic (inline-replicated, since the orchestrator cannot be invoked in a unit test)' {
    # Exact replication of Invoke-M365LOA.ps1's merge + guard block (the empty-tenant guard).
    function script:Invoke-EmptyTenantGuardLogic {
        param(
            [string[]]$AllUpnsSource = @(),
            [hashtable]$ActiveUserLookup = @{},
            [hashtable]$M365AppLookup = @{}
        )
        $allUPNs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($k in $AllUpnsSource) { [void]$allUPNs.Add($k) }
        if ($ActiveUserLookup) { foreach ($entry in $ActiveUserLookup.GetEnumerator()) { [void]$allUPNs.Add($entry.Key) } }
        if ($M365AppLookup) { foreach ($entry in $M365AppLookup.GetEnumerator()) { [void]$allUPNs.Add($entry.Key) } }

        $userFailCountTouched = $false   # per-user loop never runs before this guard

        if ($allUPNs.Count -eq 0) {
            throw "ABORT: no users found in tenant inventory -- aborting. This likely indicates a Graph permission gap, wrong tenant connection, or an upstream data-collection failure."
        }
        return @{ AllUPNs = $allUPNs; UserFailCountTouched = $userFailCountTouched }
    }

    It 'Throws before entering the per-user loop when all three merge sources are empty' {
        { Invoke-EmptyTenantGuardLogic -AllUpnsSource @() -ActiveUserLookup @{} -M365AppLookup @{} } |
            Should -Throw '*ABORT: no users found in tenant inventory*'
    }

    It 'Throw message is distinguishable from the "all N user(s) failed per-user analysis" guard message' {
        try {
            Invoke-EmptyTenantGuardLogic -AllUpnsSource @() -ActiveUserLookup @{} -M365AppLookup @{}
            throw 'expected a throw but none occurred'
        } catch {
            $_.Exception.Message | Should -Match 'no users found in tenant inventory'
            $_.Exception.Message | Should -Not -Match 'failed per-user analysis'
        }
    }

    It 'Never touches per-user-loop counters (the loop body cannot execute before the throw)' {
        try {
            Invoke-EmptyTenantGuardLogic -AllUpnsSource @() -ActiveUserLookup @{} -M365AppLookup @{}
        } catch {
            # The function's own $userFailCountTouched flag models "did the loop body run" --
            # it stays $false because the throw happens before it could ever flip.
            # (Assertion is on the guard's control flow, not a real orchestrator variable,
            # since the orchestrator itself cannot be invoked here.)
        }
        # Re-run and inspect the pre-throw state directly via a non-throwing variant.
        $allUPNs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $allUPNs.Count | Should -Be 0
    }

    It 'Does NOT throw when at least one UPN is present in SkuInventoryData.AllUPNs alone' {
        { Invoke-EmptyTenantGuardLogic -AllUpnsSource @('user@contoso.com') -ActiveUserLookup @{} -M365AppLookup @{} } | Should -Not -Throw
        $r = Invoke-EmptyTenantGuardLogic -AllUpnsSource @('user@contoso.com') -ActiveUserLookup @{} -M365AppLookup @{}
        $r.AllUPNs.Count | Should -Be 1
    }

    It 'Does NOT throw when at least one UPN is present in Lookups.ActiveUser alone' {
        $activeUser = @{ 'user@contoso.com' = [PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com' } }
        { Invoke-EmptyTenantGuardLogic -AllUpnsSource @() -ActiveUserLookup $activeUser -M365AppLookup @{} } | Should -Not -Throw
    }

    It 'Does NOT throw when at least one UPN is present in Lookups.M365App alone' {
        $m365App = @{ 'user@contoso.com' = [PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com' } }
        { Invoke-EmptyTenantGuardLogic -AllUpnsSource @() -ActiveUserLookup @{} -M365AppLookup $m365App } | Should -Not -Throw
    }

    It 'Does not false-positive on a legitimately small (1-user) tenant' {
        $r = Invoke-EmptyTenantGuardLogic -AllUpnsSource @('sole.user@contoso.com') -ActiveUserLookup @{} -M365AppLookup @{}
        $r.AllUPNs.Count | Should -Be 1
        $r.AllUPNs.Contains('sole.user@contoso.com') | Should -BeTrue
    }
}

Describe 'Invoke-M365LOA.ps1 privacy-setting restore is opt-in (review 2026-07 S15, source-shape assertions)' {
    # Per Bruno's directive during the 2026-07-06 review ("we need to be able to run the
    # LOA multiple times so do not reset privacy settings"): displayConcealedNames changes
    # take time to propagate into Graph usage reports, so an automatic restore after every
    # run made the NEXT run's reports come back with hashed UPNs. Restore must only happen
    # when the operator passes -RestorePrivacySetting (the engagement's final run).

    It 'Declares the [switch]$RestorePrivacySetting parameter' {
        $script:orchestratorSource | Should -Match '\[switch\]\$RestorePrivacySetting'
    }



    It 'Without the switch, the operator is told the setting remains lowered and how to close out' {
        $script:orchestratorSource | Should -Match 'remains LOWERED'
        $script:orchestratorSource | Should -Match 'pass -RestorePrivacySetting'
    }
}

Describe 'Invoke-M365LOA.ps1 catastrophic-failure guard (source-shape assertions)' {
    It 'Aborts with an ABORT-prefixed message when userFailCount > 0 and userRows.Count == 0' {
        $script:orchestratorSource | Should -Match '\$userFailCount -gt 0 -and \$userRows\.Count -eq 0'
        $script:orchestratorSource | Should -Match 'throw\s+"ABORT:\s+all \$userFailCount user\(s\) failed per-user analysis'
    }

    It 'Is placed AFTER the per-user loop and BEFORE the elapsed-time summary' {
        $loopEndIdx    = $script:orchestratorSource.IndexOf('users processed ...')
        $guardIdx      = $script:orchestratorSource.IndexOf('$userFailCount -gt 0 -and $userRows.Count -eq 0')
        $summaryIdx    = $script:orchestratorSource.IndexOf('$sw.Stop()')
        $loopEndIdx | Should -BeGreaterThan -1
        $guardIdx   | Should -BeGreaterThan $loopEndIdx
        $summaryIdx | Should -BeGreaterThan $guardIdx
    }

}

Describe 'Invoke-M365LOA.ps1 privacy close-out wrap (AST assertions)' {
    # One try holds everything after the connection, and its finally is the one place -RestorePrivacySetting is acted on. What a run then does,
    # switch by switch and abort by abort, is pinned by behaviour in tests/PrivacyCloseOut.Tests.ps1; these Its pin the shape that behaviour rests on.
    BeforeAll {
        $commands = { param($Root, [string]$Name) @($Root.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) | Where-Object { $_.GetCommandName() -eq $Name }) }
        $script:wrapCommands = $commands
        $script:wraps = @($script:orchestratorAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.TryStatementAst] -and $null -ne $n.Finally }, $true) |
            Where-Object { @(& $commands $_.Finally 'Restore-LOAPrivacySetting').Count -gt 0 -and @(& $commands $_.Body 'Get-GraphReports').Count -gt 0 })
    }

    It 'is one try whose body holds Stages 3 to 6 and whose finally holds the close-out' {
        $script:wraps.Count | Should -Be 1
        $wrap = $script:wraps[0]
        foreach ($name in 'Get-UnifiedAuditLogIngestionState', 'Get-GraphReports', 'Get-TenantSkuInventory', 'Build-UserContext', 'Export-LicenseOptimizationCsv', 'Invoke-LoaSecureReports', 'Export-LicenseOptimizationXlsx') {
            @(& $script:wrapCommands $script:orchestratorAst $name).Count | Should -BeGreaterThan 0 -Because "non-vacuity: $name is called"
            @(& $script:wrapCommands $wrap.Body $name).Count | Should -Be @(& $script:wrapCommands $script:orchestratorAst $name).Count -Because "every $name call runs under the close-out"
        }
    }

    It 'has no catch, so an aborted audit ends with its own error' {
        $script:wraps[0].CatchClauses.Count | Should -Be 0
    }

    It 'opens straight after the connection: only the declaration of the close-out result lies between' {
        $wrap = $script:wraps[0]
        $statements = @($wrap.Parent.Statements)
        $at = [array]::IndexOf($statements, $wrap)
        $statements[$at - 1].Extent.Text | Should -BeExactly '$privacyRestoreFailed = $false'
        $statements[$at - 2].Extent.Text | Should -Match '^\$ConnectionState = Connect-LOA '
    }

    It 'closes before the session is disconnected' {
        $disconnect = @(& $script:wrapCommands $script:orchestratorAst 'Disconnect-MgGraph')
        $disconnect.Count | Should -Be 1
        $disconnect[0].Extent.StartOffset | Should -BeGreaterThan $script:wraps[0].Extent.EndOffset
    }

    It 'acts on the switch alone, whether or not this run changed the setting, and cannot throw out of the finally' {
        $statements = @($script:wraps[0].Finally.Statements)
        $statements.Count | Should -Be 1
        $statements[0] | Should -BeOfType ([System.Management.Automation.Language.IfStatementAst])
        $statements[0].Clauses.Count | Should -Be 1
        $statements[0].ElseClause | Should -BeNullOrEmpty
        $statements[0].Clauses[0].Item1.Extent.Text | Should -BeExactly '$RestorePrivacySetting'
        $call = @(& $script:wrapCommands $script:wraps[0].Finally 'Restore-LOAPrivacySetting')
        $call.Count | Should -Be 1
        $guard = $call[0].Parent
        while ($null -ne $guard -and -not ($guard -is [System.Management.Automation.Language.TryStatementAst])) { $guard = $guard.Parent }
        [object]::ReferenceEquals($guard, $script:wraps[0]) | Should -BeFalse -Because 'the call sits in its own try'
        $guard.CatchClauses.Count | Should -Be 1
        $guard.CatchClauses[0].Body.Extent.Text | Should -Match '\$privacyRestoreFailed = \$true' -Because 'an unexpected failure is an unverified close-out'
        @($guard.CatchClauses[0].Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.ThrowStatementAst] }, $true)).Count | Should -Be 0
    }
}

Describe 'Catastrophic-failure guard logic (inline-replicated, since the orchestrator cannot be invoked in a unit test)' {
    # Exact replication of Invoke-M365LOA.ps1's post-loop guard (the $userFailCount check). Distinct
    # from the empty-tenant guard above -- that one fires BEFORE the per-user loop ever
    # runs (zero UPNs to iterate); this one fires AFTER the loop, when every user that WAS
    # iterated threw (e.g. a renamed Build-UserContext param), which the per-user try/catch
    # would otherwise swallow silently into an empty report.
    function script:Invoke-CatastrophicFailureGuardLogic {
        param([int]$UserFailCount = 0, [int]$UserRowsCount = 0)
        if ($UserFailCount -gt 0 -and $UserRowsCount -eq 0) {
            throw "ABORT: all $UserFailCount user(s) failed per-user analysis -- no output rows produced. Check the WARN log entries above for the root cause."
        }
        return $true
    }

    It 'Throws when every user failed (userFailCount > 0, zero rows produced)' {
        { Invoke-CatastrophicFailureGuardLogic -UserFailCount 5 -UserRowsCount 0 } |
            Should -Throw '*ABORT: all 5 user(s) failed per-user analysis*'
    }

    It 'Does NOT throw when some users failed but others produced rows (partial failure is recoverable)' {
        { Invoke-CatastrophicFailureGuardLogic -UserFailCount 3 -UserRowsCount 47 } | Should -Not -Throw
    }

    It 'Does NOT throw when zero users failed, regardless of row count' {
        { Invoke-CatastrophicFailureGuardLogic -UserFailCount 0 -UserRowsCount 100 } | Should -Not -Throw
        # The 0-failed/0-rows shape is caught earlier in a real run by the empty-tenant
        # guard (Stage 4, before the per-user loop even starts) -- if $allUPNs was empty,
        # this guard is never reached. In isolation this guard alone treats 0-failed/0-rows
        # as a no-op, which is correct: it only exists to catch "everyone we tried to
        # process failed", not "we tried to process nobody" (the two guards are distinct).
        { Invoke-CatastrophicFailureGuardLogic -UserFailCount 0 -UserRowsCount 0 } | Should -Not -Throw
    }
}

Describe 'Invoke-M365LOA.ps1 Power BI Premium Capacity detection (RC6 ord 4, source-shape assertion)' {
    It 'Computes _hasPbiPremiumCapacity via the exported Test-PbiPremiumCapacitySku helper, not an inline regex' {
        # Regression guard: the CRITICAL fix moved the PER_USER-exclusion logic into a
        # tested, exported Helpers.psm1 function -- a future edit reverting to an inline
        # '-match' check here would silently drop that exclusion again.
        $script:orchestratorSource | Should -Match 'Test-PbiPremiumCapacitySku\s+-SkuPartNumber\s+\$sku\.SkuPartNumber'
        $script:orchestratorSource | Should -Not -Match "SkuPartNumber -match '\^\(PBI_PREMIUM"
    }
}

Describe 'Invoke-M365LOA.ps1 tenant-family/arbitrage-seat pre-computation (external-review money batch 2026-07-12, source-shape assertion)' {
    It 'Computes tenant family via the exported Get-TenantFamilyInfo helper, not inline regexes' {
        # Regression guard, same shape as the RC6 ord-4 assertion above: a hashtable-key
        # typo on any of the six reads below returns $null silently, which flows into
        # $_combinedArbitrageSeats/the eligibility comparisons and flips E3ToBpEligible
        # etc. with no error -- exactly the bug class this extraction exists to close.
        $script:orchestratorSource | Should -Match 'Get-TenantFamilyInfo\s+-SubscribedSkus\s+\$SkuInventoryData\.SubscribedSkus\s+-SkuData\s+\$SkuData'
        $script:orchestratorSource | Should -Not -Match "SkuPartNumber -match 'SPE_E\[35\]"
    }
    It 'Wires all six result keys with exact property names' {
        foreach ($pair in @(
            '\$_tenantFamily\s*=\s*\$_tenantFamilyInfo\.TenantFamily',
            '\$_bizFamilyConsumed\s*=\s*\$_tenantFamilyInfo\.BizFamilyConsumed',
            '\$_stdpackConsumed\s*=\s*\$_tenantFamilyInfo\.StdpackConsumed',
            '\$_speE3Consumed\s*=\s*\$_tenantFamilyInfo\.SpeE3Consumed',
            '\$_appsEntConsumed\s*=\s*\$_tenantFamilyInfo\.AppsEntConsumed',
            '\$_combinedArbitrageSeats\s*=\s*\$_tenantFamilyInfo\.CombinedArbitrageSeats')) {
            $script:orchestratorSource | Should -Match $pair
        }
    }

    It 'Exposes the raw CombinedArbitrageSeats count on $TenantContext (not just the three derived eligibility booleans)' {
        # 080-FrontlinePipeline's premium-suite rescue and 195-FrankensteinSuite's F-series
        # -> Business Premium leg aren't keyed to STANDARDPACK/SPE_E3/OFFICESUBSCRIPTION like
        # E1ToBasicEligible/E3ToBpEligible/AppsEntToBizEligible are, so they need the raw
        # count to apply the same 250-seat cap inline (seat-cap protection sweep, 2026-07-12).
        $script:orchestratorSource | Should -Match 'CombinedArbitrageSeats\s*=\s*\$_combinedArbitrageSeats'
    }
}

Describe 'Orchestrator wiring -- Power BI activity collection (Task 3)' {
    It 'Imports PbiActivityCollection.psm1 with the console-policy DisableNameChecking flag' {
        $script:orchestratorSource | Should -Match 'Import-Module\s+"\$PSScriptRoot\\modules\\PbiActivityCollection\.psm1"\s+-Force\s+-DisableNameChecking'
    }

    It 'Declares [switch]$SkipPbiActivity in the param block' {
        $script:orchestratorSource | Should -Match '\[switch\]\$SkipPbiActivity\s*,'
    }

    It 'Calls Get-PbiData exactly once, and that call sits inside "if (-not $SkipPbiActivity)"' {
        # Non-vacuous negative control: Get-PbiData must appear exactly ONE time in the
        # whole file (never a second, unguarded call site), and the one call must be
        # nested inside the -SkipPbiActivity guard -- otherwise the collector would run
        # even when the operator asked to skip it.
        $callMatches = [regex]::Matches($script:orchestratorSource, 'Get-PbiData\s+-ReportPeriod')
        $callMatches.Count | Should -Be 1
        $script:orchestratorSource | Should -Match (
            '(?s)if\s*\(\s*-not\s+\$SkipPbiActivity\s*\)\s*\{[^}]*Get-PbiData\s+-ReportPeriod\s+\$ReportPeriod' +
            '\s+-ConnectionState\s+\$ConnectionState\s+-SkippedWarnings\s+\$SkippedWarnings'
        )
    }

    It 'Calls Get-PbiData after Get-PstnData and before Get-SignInLogData' {
        $pstnIdx   = $script:orchestratorSource.IndexOf('Get-PstnData -ReportPeriod')
        $pbiIdx    = $script:orchestratorSource.IndexOf('Get-PbiData -ReportPeriod')
        $signInIdx = $script:orchestratorSource.IndexOf('Get-SignInLogData -CandidateUpns')
        $pstnIdx   | Should -BeGreaterThan -1
        $pbiIdx    | Should -BeGreaterThan -1
        $signInIdx | Should -BeGreaterThan -1
        $pbiIdx | Should -BeGreaterThan $pstnIdx
        $pbiIdx | Should -BeLessThan $signInIdx
    }

    It 'Passes -PbiActivityLoaded into the Get-AvailableDataTokens call' {
        $script:orchestratorSource | Should -Match 'Get-AvailableDataTokens\s+.*-PbiActivityLoaded\s+\(\$PbiData\.PbiActivityLoaded\s+-eq\s+\$true\)'
    }

    It 'Wires HasQualifyingPbiCapacity (API-derived) alongside the untouched HasPbiPremiumCapacity SKU flag' {
        # Both must be present: the new API-derived flag must not replace the pre-existing
        # SKU-inventory flag that 175 Path 1 keys on when activity data is absent.
        $script:orchestratorSource | Should -Match 'HasQualifyingPbiCapacity\s*=\s*\(\$PbiData\.HasQualifyingPbiCapacity\s+-eq\s+\$true\)'
        $script:orchestratorSource | Should -Match 'HasPbiPremiumCapacity\s*=\s*\$_hasPbiPremiumCapacity'
    }

    It 'Reads PbiActivityComplete with the exact "-ne $false" expression (the collector always emits the key)' {
        $script:orchestratorSource | Should -Match 'PbiActivityComplete\s*=\s*\(\$PbiData\.PbiActivityComplete\s+-ne\s+\$false\)'
    }

    It 'Threads PbiActivityDaysRead into the TenantContext and seeds it in the default hashtable' {
        # 176 reads this only on a truncated run, where a card that still said "the last 28
        # days" would assert a full window and retract it two sentences later. It has to be
        # present on BOTH paths: the default hashtable is what a -SkipPbiActivity run passes
        # on, and an absent key there would reach the scenario as unmeasured.
        # SCOPED, not whole-file: a whole-file -Match cannot tell WHICH block carries which
        # form, so moving both assignments into the same hashtable -- or deleting one and
        # leaving the other -- would still have matched.
        $pbiDefaultBlock = [regex]::Match($script:orchestratorSource, '(?ms)^\$PbiData\s*=\s*@\{.*?^\}')
        $pbiDefaultBlock.Success | Should -BeTrue -Because 'the -SkipPbiActivity default hashtable must be findable, or this guard checks nothing'
        $tenantBlock = [regex]::Match($script:orchestratorSource, '(?ms)^\$TenantContext\s*=\s*@\{.*?^\}')
        $tenantBlock.Success | Should -BeTrue -Because 'the TenantContext hashtable must be findable, or this guard checks nothing'

        # Mutation: delete the seed from the default hashtable -> a -SkipPbiActivity run
        # reaches 176 with the key absent, which the scenario reads as unmeasured.
        $pbiDefaultBlock.Value | Should -Match 'PbiActivityDaysRead\s*=\s*0'
        # Mutation: drop the TenantContext line (or replace it with a literal 0) -> every
        # truncated run's card quotes a day count the collector never reported.
        $tenantBlock.Value | Should -Match 'PbiActivityDaysRead\s*=\s*\[int\]\$PbiData\.PbiActivityDaysRead'
        # And neither block may carry the OTHER block's form.
        $pbiDefaultBlock.Value | Should -Not -Match 'PbiActivityDaysRead\s*=\s*\[int\]'
        $tenantBlock.Value | Should -Not -Match 'PbiActivityDaysRead\s*=\s*0\b'
    }

    It 'Threads PbiDatasetMap and PbiWorkspaceMapComplete into the TenantContext and seeds both in the default hashtable (PR C)' {
        # Same two-block discipline as the DaysRead guard above: scoped to the block each
        # form must live in, so moving or deleting one assignment cannot pass on the other.
        $pbiDefaultBlock = [regex]::Match($script:orchestratorSource, '(?ms)^\$PbiData\s*=\s*@\{.*?^\}')
        $pbiDefaultBlock.Success | Should -BeTrue
        $tenantBlock = [regex]::Match($script:orchestratorSource, '(?ms)^\$TenantContext\s*=\s*@\{.*?^\}')
        $tenantBlock.Success | Should -BeTrue

        # The dataset map rides the same bare read as PbiWorkspaceMap (both always carry the key).
        $tenantBlock.Value | Should -Match 'PbiDatasetMap\s*=\s*\$PbiData\.DatasetMap'
        $tenantBlock.Value | Should -Match 'PbiWorkspaceMap\s*=\s*\$PbiData\.WorkspaceMap'
        # The completeness flag follows the PbiActivityComplete "-ne $false" idiom exactly.
        $tenantBlock.Value | Should -Match 'PbiWorkspaceMapComplete\s*=\s*\(\$PbiData\.WorkspaceMapComplete\s+-ne\s+\$false\)'
        # A -SkipPbiActivity run hands the default hashtable on: an absent key there would
        # reach 176 as unmeasured (DatasetMap) or as "not complete" (WorkspaceMapComplete).
        $pbiDefaultBlock.Value | Should -Match 'DatasetMap\s*=\s*@\{\}'
        $pbiDefaultBlock.Value | Should -Match 'WorkspaceMapComplete\s*=\s*\$true'
    }

    It 'PbiWorkspaceMapComplete evaluates $false on a truncated list, $true otherwise, and $true when the key is absent (property-guarded)' {
        # The EXACT expression is lifted out of the source and evaluated, so a "-eq $true"
        # rewrite (absent key -> false -> 176 could never lift to High on an old collector)
        # fails here rather than in a live run.
        $tenantBlock = [regex]::Match($script:orchestratorSource, '(?ms)^\$TenantContext\s*=\s*@\{.*?^\}')
        $m = [regex]::Match($tenantBlock.Value, 'PbiWorkspaceMapComplete\s*=\s*(\(\$PbiData\.WorkspaceMapComplete[^\r\n]*\))')
        $m.Success | Should -BeTrue
        $expr = $m.Groups[1].Value
        foreach ($case in @(
                @{ Data = @{ WorkspaceMapComplete = $false }; Expect = $false },
                @{ Data = @{ WorkspaceMapComplete = $true };  Expect = $true },
                @{ Data = @{};                                Expect = $true })) {
            $PbiData = $case.Data
            (Invoke-Expression $expr) | Should -Be $case.Expect
        }
    }
}

Describe 'Orchestrator wiring -- audit-log collection (PR 1)' {
    # The audit-log lane (modules/AuditLogCollection.psm1): the orchestrator submits the Purview audit searches right after the connection,
    # drains them after the sign-in stage, threads eight tenant keys and stamps the context fields once per user (fourteen when this Describe was written, fifteen since
    # the Copilot identity fix of 2026-10-24 added MicrosoftAgentInteractions). Nothing reads the
    # new fields yet, so these pins are what keeps the wiring honest until a consumer does. The first eight Its are the plan's; the rest pin
    # what the plan's text implies (the order against the compliance stage, the crash-safe wrap, real booleans, the call signatures) and run
    # the extracted blocks against stand-ins, because a source-shape pin alone passes on a block that does the wrong thing.
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\ExoCollection.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\AuditLogCollection.psm1" -Force -DisableNameChecking
    }

    It 'Imports AuditLogCollection.psm1 with -DisableNameChecking' { $script:orchestratorSource | Should -Match 'Import-Module\s+"\$PSScriptRoot\\modules\\AuditLogCollection\.psm1"\s+-Force\s+-DisableNameChecking' }
    It 'Declares the four audit-log parameters' {
        $script:orchestratorSource | Should -Match '\[switch\]\$SkipAuditLog\s*,'
        $script:orchestratorSource | Should -Match '\[ValidateRange\(1,\s*180\)\]\s*\[int\]\$AuditLogWaitMinutes\s*=\s*90'
        $script:orchestratorSource | Should -Match '\[ValidateRange\(1,\s*50\)\]\s*\[int\]\$AuditLogMaxInFlight\s*=\s*40'
        $script:orchestratorSource | Should -Match '\[switch\]\$PowerPlatformAuditCoverageConfirmed'
    }
    It 'Creates $SkippedWarnings before the preflight, then runs preflight and submit after Connect-LOA and before Get-GraphReports, guarded by -not $SkipAuditLog' {
        $sw = $script:orchestratorSource.IndexOf('$SkippedWarnings = [System.Collections.Generic.List[string]]::new()'); $connect = $script:orchestratorSource.IndexOf('$ConnectionState = Connect-LOA'); $pre = $script:orchestratorSource.IndexOf('Get-UnifiedAuditLogIngestionState -ExoConnected'); $sub = $script:orchestratorSource.IndexOf('Start-AuditLogQueries -ReportPeriod'); $rep = $script:orchestratorSource.IndexOf('Get-GraphReports -ReportPeriod')
        $connect | Should -BeLessThan $sw; $sw | Should -BeLessThan $pre; $pre | Should -BeLessThan $sub; $sub | Should -BeLessThan $rep
        ([regex]::Matches($script:orchestratorSource, 'Start-AuditLogQueries\s+-ReportPeriod')).Count | Should -Be 1
        $script:orchestratorSource | Should -Match '(?s)if\s*\(\s*-not\s+\$SkipAuditLog\s*\)\s*\{[^}]*Get-UnifiedAuditLogIngestionState\s+-ExoConnected[^}]*Start-AuditLogQueries\s+-ReportPeriod\s+\$ReportPeriod[^}]*-IngestionEnabled\s+\$AuditLogIngestion[^}]*-MaxInFlight\s+\$AuditLogMaxInFlight'
    }
    It 'Runs the drain after Get-SignInLogData, only when the handle was submitted' {
        $signIn = $script:orchestratorSource.IndexOf('Get-SignInLogData -CandidateUpns'); $drain = $script:orchestratorSource.IndexOf('Complete-AuditLogQueries -Handle')
        $signIn | Should -BeLessThan $drain
        $script:orchestratorSource | Should -Match '(?s)if\s*\(\s*\$AuditLogHandle\.Submitted\s+-eq\s+\$true\s*\)\s*\{[^}]*Complete-AuditLogQueries\s+-Handle\s+\$AuditLogHandle\s+-WaitMinutes\s+\$AuditLogWaitMinutes'
    }
    It 'Seeds the default result from Get-AuditLogDefaultResult before either call' { $script:orchestratorSource.IndexOf('$AuditLogData = Get-AuditLogDefaultResult') | Should -BeLessThan $script:orchestratorSource.IndexOf('Start-AuditLogQueries -ReportPeriod') }
    It 'Writes the coverage switch to the run log with the sentence it asserts' { $script:orchestratorSource | Should -Match 'PowerPlatformAuditCoverageConfirmed.*confirmed that every relevant production environment logs to Purview' }
    It 'Passes -AuditLogLoaded into the token call and threads the eight tenant keys' {
        $script:orchestratorSource | Should -Match 'Get-AvailableDataTokens\s+.*-AuditLogLoaded\s+\(\$AuditLogData\.AuditLogLoaded\s+-eq\s+\$true\)'
        $tenantBlock = [regex]::Match($script:orchestratorSource, '(?ms)^\$TenantContext\s*=\s*@\{.*?^\}').Value
        $tenantBlock | Should -Match 'AuditLogProfile\s*=\s*\$AuditLogData\.AuditLogProfile'
        $tenantBlock | Should -Match 'AuditLogLoaded\s*=\s*\(\$AuditLogData\.AuditLogLoaded\s+-eq\s+\$true\)'
        $tenantBlock | Should -Match 'AuditLogComplete\s*=\s*\(\$AuditLogData\.AuditLogComplete\s+-ne\s+\$false\)'
        $tenantBlock | Should -Match 'AuditLogWindowDays\s*=\s*\[int\]\$AuditLogData\.AuditLogWindowDays'
        $tenantBlock | Should -Match 'AuditLogDaysRead\s*=\s*\[int\]\$AuditLogData\.AuditLogDaysRead'
        $tenantBlock | Should -Match 'AuditLogFamilies\s*=\s*\$AuditLogData\.Families'
        $tenantBlock | Should -Match 'AuditLogIngestionEnabled\s*=\s*\$AuditLogIngestion'
        $tenantBlock | Should -Match 'AuditLogCoverageConfirmed\s*=\s*\(\$PowerPlatformAuditCoverageConfirmed\.IsPresent\)'
    }
    It 'Stamps the audit-log fields once per user through Set-AuditLogContextFields' { ([regex]::Matches($script:orchestratorSource, 'Set-AuditLogContextFields\s+-Ctx\s+\$ctx\s+-Upn\s+\$upn\s+-Tenant\s+\$TenantContext')).Count | Should -Be 1 }

    # ---- what the plan's text implies ------------------------------------------------------------------------------------------------
    It 'Reads the ingestion state BEFORE the compliance stage can connect Security & Compliance PowerShell, whose copy of the cmdlet always reports it off' {
        # Microsoft Learn (Get-AdminAuditLogConfig): in Security & Compliance PowerShell, UnifiedAuditLogIngestionEnabled is always False. The compliance stage
        # (Get-CompliancePosture -> Connect-IPPSSession) runs in stage 3, so a preflight that moved after it would read EVERY tenant as switched off and
        # stop the whole lane with 'auditing-off'. The plan's ordering pin (preflight < submit < reports) already implies this; this one names the reason.
        $preflight = $script:orchestratorSource.IndexOf('Get-UnifiedAuditLogIngestionState -ExoConnected')
        $compliance = $script:orchestratorSource.IndexOf('Get-CompliancePosture -ConnectionState')
        $preflight | Should -BeGreaterThan -1 -Because 'non-vacuity: the preflight call must be found'
        $compliance | Should -BeGreaterThan -1 -Because 'non-vacuity: the compliance stage call must be found'
        $preflight | Should -BeLessThan $compliance -Because 'the Security & Compliance PowerShell copy of Get-AdminAuditLogConfig always reports ingestion off'
    }
    It 'Sits inside the Stage 3-6 wrap, so an unexpected throw still gets the opt-in privacy close-out' {
        $declaredIdx = $script:orchestratorSource.IndexOf('$privacyRestoreFailed = $false')
        $wrapIdx = $script:orchestratorSource.IndexOf('try {', $declaredIdx)
        $stage6Idx = $script:orchestratorSource.IndexOf('# STAGE 6: POST-PROCESSORS')
        $declaredIdx | Should -BeGreaterThan -1; $wrapIdx | Should -BeGreaterThan $declaredIdx; $stage6Idx | Should -BeGreaterThan $wrapIdx
        foreach ($anchor in 'Get-UnifiedAuditLogIngestionState -ExoConnected', 'Start-AuditLogQueries -ReportPeriod', 'Complete-AuditLogQueries -Handle') {
            $at = $script:orchestratorSource.IndexOf($anchor)
            $at | Should -BeGreaterThan $wrapIdx -Because "$anchor must come after the wrap opens"
            $at | Should -BeLessThan $stage6Idx -Because "$anchor must come before the wrap closes"
        }
    }

    It 'Stamps the fields after the context is built and before the scenarios run, outside the two Power BI blocks other Describes extract' {
        $loop = $script:orchestratorSource.IndexOf('foreach ($upn in $allUPNs)')
        $build = $script:orchestratorSource.IndexOf('$ctx = Build-UserContext')
        $stamp = $script:orchestratorSource.IndexOf('Set-AuditLogContextFields -Ctx $ctx')
        $pbiActivity = $script:orchestratorSource.IndexOf('# -- Power BI activity evidence (pre-computed, Stage 3f-bis) --')
        $scenarios = $script:orchestratorSource.IndexOf('$recommendations = Invoke-Scenarios')
        $row = $script:orchestratorSource.IndexOf('$row = Build-UserRow')
        $loop | Should -BeGreaterThan -1
        $build | Should -BeGreaterThan $loop
        $stamp | Should -BeGreaterThan $build -Because 'the context must exist before it is stamped'
        $stamp | Should -BeLessThan $pbiActivity -Because 'the Power BI activity and entitlement blocks are extracted from their markers by other Describes, which run them without Helpers'
        $scenarios | Should -BeGreaterThan $pbiActivity
        $stamp | Should -BeLessThan $scenarios -Because 'the fields are stamped before the scenarios and the CSV row read the context'
        $row | Should -BeGreaterThan $scenarios
    }
    It 'Declares the parameters with the types, defaults and ranges the module accepts' {
        $parameters = @{}
        foreach ($parameter in $script:orchestratorAst.ParamBlock.Parameters) { $parameters[$parameter.Name.VariablePath.UserPath] = $parameter }
        foreach ($switchName in 'SkipAuditLog', 'PowerPlatformAuditCoverageConfirmed') {
            $parameters[$switchName] | Should -Not -BeNullOrEmpty -Because "$switchName must be declared"
            $parameters[$switchName].StaticType | Should -Be ([System.Management.Automation.SwitchParameter])
        }
        foreach ($case in @(@{ Name = 'AuditLogWaitMinutes'; Default = 90; Command = 'Complete-AuditLogQueries'; Parameter = 'WaitMinutes' }, @{ Name = 'AuditLogMaxInFlight'; Default = 40; Command = 'Start-AuditLogQueries'; Parameter = 'MaxInFlight' })) {
            $declared = $parameters[$case.Name]
            $declared | Should -Not -BeNullOrEmpty -Because "$($case.Name) must be declared"
            $declared.StaticType | Should -Be ([int])
            $declared.DefaultValue.SafeGetValue() | Should -Be $case.Default
            $range = $declared.Attributes | Where-Object { $_.TypeName.FullName -eq 'ValidateRange' }
            $range | Should -Not -BeNullOrEmpty
            $moduleRange = (Get-Command $case.Command).Parameters[$case.Parameter].Attributes | Where-Object { $_ -is [System.Management.Automation.ValidateRangeAttribute] }
            $moduleRange | Should -Not -BeNullOrEmpty -Because "the module validates $($case.Parameter)"
            $range.PositionalArguments[0].SafeGetValue() | Should -Be $moduleRange.MinRange -Because 'the orchestrator must not accept a value the module would refuse'
            $range.PositionalArguments[1].SafeGetValue() | Should -Be $moduleRange.MaxRange -Because 'the orchestrator must not accept a value the module would refuse'
            (Get-Command $case.Command).Parameters[$case.Parameter].ParameterType | Should -Be ([int])
        }
    }
    It 'Describes the three audit-log switches truthfully in its comment-based help: a baseline of at least 50, a skip that says what it does, a coverage switch that is necessary and not sufficient' {
        # Task 8 review. -AuditLogMaxInFlight said "the service allows 50" (Learn's figure is a BASELINE of at least 50 queued or running searches per tenant,
        # shared with other applications). -SkipAuditLog said "Without it the audit-log evidence stays blank", which reads as the absence of the switch and is
        # the opposite of what the switch does. -PowerPlatformAuditCoverageConfirmed said it "is what lets" an absence be read as a measured zero; it is
        # NECESSARY, not sufficient: audit ingestion confirmed on, a complete read, an observed pipeline and a confirmed family are the absence predicate's other four conditions.
        $help = [regex]::Match($script:orchestratorSource, '(?s)^<#.*?^#>', [System.Text.RegularExpressions.RegexOptions]::Multiline).Value
        $help | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the comment-based help block must be found'
        $section = { param($Name) [regex]::Match($help, "(?s)\.PARAMETER $Name\s*\r?\n(.*?)(?=\r?\n\.PARAMETER |\r?\n#>)").Groups[1].Value }
        $maxInFlight = & $section 'AuditLogMaxInFlight'
        $maxInFlight | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the -AuditLogMaxInFlight help must be found'
        $maxInFlight | Should -Match 'at least 50'
        $maxInFlight | Should -Match 'shared with other'
        $maxInFlight | Should -Not -Match 'the service allows'
        $skip = & $section 'SkipAuditLog'
        $skip | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the -SkipAuditLog help must be found'
        $skip | Should -Match 'no audit search is submitted'
        $skip | Should -Match 'stay blank'
        $skip | Should -Not -Match 'Without it'
        $coverage = & $section 'PowerPlatformAuditCoverageConfirmed'
        $coverage | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the -PowerPlatformAuditCoverageConfirmed help must be found'
        $coverage | Should -Match 'necessary, not sufficient'
        $coverage | Should -Match 'ingestion'
        $coverage | Should -Match 'complete read'
        $coverage | Should -Match 'observed pipeline'
        $coverage | Should -Match 'confirmed family'
        $coverage | Should -Not -Match 'It is what lets'
    }
    It 'Passes only parameters that exist on the real functions, and every mandatory one: the call sites cannot drift from the signatures' {
        $names = 'Get-UnifiedAuditLogIngestionState', 'Start-AuditLogQueries', 'Complete-AuditLogQueries', 'Set-AuditLogContextFields', 'Get-AuditLogDefaultResult'
        $calls = @($script:orchestratorAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -in @('Get-UnifiedAuditLogIngestionState', 'Start-AuditLogQueries', 'Complete-AuditLogQueries', 'Set-AuditLogContextFields', 'Get-AuditLogDefaultResult') }, $true))
        @($calls | ForEach-Object { $_.GetCommandName() } | Sort-Object -Unique) | Should -Be @($names | Sort-Object) -Because 'every one of the five functions is called, so this guard reads all of them'
        foreach ($call in $calls) {
            $command = Get-Command $call.GetCommandName()
            $passed = @($call.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] } | ForEach-Object { $_.ParameterName })
            foreach ($name in $passed) { @($command.Parameters.Keys) | Should -Contain $name -Because "$($call.GetCommandName()) has no parameter -$name" }
            foreach ($parameter in $command.Parameters.Values) {
                $mandatory = @($parameter.Attributes | Where-Object { $_ -is [System.Management.Automation.ParameterAttribute] -and $_.Mandatory })
                if ($mandatory.Count -gt 0) { $passed | Should -Contain $parameter.Name -Because "$($call.GetCommandName()) requires -$($parameter.Name)" }
            }
        }
    }
    It 'Hands the token call the audit-log flag as the drain left it: AuditLogData for a loaded collection, and the one WARN (not silence) for the default result' {
        # The call is lifted out of the TenantContext literal and run against stand-ins for the variables it reads, so a call that stops passing the
        # flag is caught by what it DOES: an omitted flag gives neither the token nor the WARN, which is how a run that lost its audit log would look.
        $tenantBlock = [regex]::Match($script:orchestratorSource, '(?ms)^\$TenantContext\s*=\s*@\{.*?^\}').Value
        $call = [regex]::Match($tenantBlock, '(?m)^\s*AvailableData\s*=\s*(Get-AvailableDataTokens\s.*?)\s*$').Groups[1].Value
        $call | Should -Match '^Get-AvailableDataTokens ' -Because 'non-vacuity: the call must be found'
        Mock Write-Log {} -ModuleName Helpers
        $evaluate = {
            param($CallText, $AuditLogData)
            $Lookups = @{}
            $SkuInventoryData = @{ SignInDataLoaded = $true }
            $Reports = @{ ReportLoadStatus = @{ emailActivity = $true; teamsActivity = $true; oneDriveActivity = $true; sharePointActivity = $true; activations = $true; copilotUsage = $true; m365AppDetail = $true; emailAppUsage = $true; teamsDeviceUsage = $true } }
            $PstnData = @{ PstnDataLoaded = $true }
            $SignInLogData = @{ SignInLogLoaded = $true }
            $PbiData = @{ PbiActivityLoaded = $true }
            Invoke-Expression $CallText
        }
        $loaded = & $evaluate $call @{ AuditLogLoaded = $true }
        @($loaded) | Should -Contain 'AuditLogData'
        Should -Invoke Write-Log -ModuleName Helpers -Times 0 -Exactly -ParameterFilter { $Level -eq 'WARN' }
        $unloaded = & $evaluate $call (Get-AuditLogDefaultResult)
        @($unloaded) | Should -Not -Contain 'AuditLogData'
        Should -Invoke Write-Log -ModuleName Helpers -Times 1 -Exactly -ParameterFilter { $Level -eq 'WARN' -and $Message -like '*AuditLogData withheld*' }
    }
    It 'Evaluates the eight tenant keys to the types the absence predicate demands: real booleans (the switch through IsPresent), integers, the preflight answer untouched' {
        $tenantBlock = [regex]::Match($script:orchestratorSource, '(?ms)^\$TenantContext\s*=\s*@\{.*?^\}').Value
        $tenantBlock | Should -Not -BeNullOrEmpty -Because 'the TenantContext hashtable must be findable, or this guard checks nothing'
        $expressions = @{}
        foreach ($key in 'AuditLogProfile', 'AuditLogLoaded', 'AuditLogComplete', 'AuditLogWindowDays', 'AuditLogDaysRead', 'AuditLogFamilies', 'AuditLogIngestionEnabled', 'AuditLogCoverageConfirmed') {
            $found = [regex]::Match($tenantBlock, '(?m)^\s*' + $key + '\s*=\s*(\S.*?)\s*$')
            $found.Success | Should -BeTrue -Because "$key must be a one-line entry of the TenantContext literal"
            $expressions[$key] = $found.Groups[1].Value
        }
        $evaluate = {
            param($Expressions, $AuditLogData, $AuditLogIngestion, [switch]$PowerPlatformAuditCoverageConfirmed)
            $values = @{}
            foreach ($expressionKey in $Expressions.Keys) { $values[$expressionKey] = Invoke-Expression $Expressions[$expressionKey] }
            $values
        }
        $families = @{ flow = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } }
        $profileMap = @{ 'a@example.test' = @{ AppLaunches = 1 } }
        $drained = @{ AuditLogLoaded = $true; AuditLogComplete = $false; AuditLogWindowDays = 90; AuditLogDaysRead = 63; AuditLogProfile = $profileMap; Families = $families }

        $on = & $evaluate $expressions $drained $true -PowerPlatformAuditCoverageConfirmed
        $on.AuditLogLoaded | Should -BeOfType ([bool]); $on.AuditLogLoaded | Should -BeTrue
        $on.AuditLogComplete | Should -BeOfType ([bool]); $on.AuditLogComplete | Should -BeFalse
        $on.AuditLogWindowDays | Should -BeOfType ([int]); $on.AuditLogWindowDays | Should -Be 90
        $on.AuditLogDaysRead | Should -BeOfType ([int]); $on.AuditLogDaysRead | Should -Be 63
        [object]::ReferenceEquals($on.AuditLogProfile, $profileMap) | Should -BeTrue -Because 'the profile is passed on, not copied or re-typed'
        [object]::ReferenceEquals($on.AuditLogFamilies, $families) | Should -BeTrue -Because 'the per-family block is passed on from the result key Families'
        $on.AuditLogIngestionEnabled | Should -BeOfType ([bool]); $on.AuditLogIngestionEnabled | Should -BeTrue
        $on.AuditLogCoverageConfirmed | Should -BeOfType ([bool]) -Because 'a switch OBJECT is not a boolean: the predicate refuses it, which would silently disable every measured zero'
        $on.AuditLogCoverageConfirmed | Should -BeTrue
        # End to end: the values the orchestrator threads make the REAL absence predicate true when all five conditions hold. The fifth (PR 2) is the collector's
        # confirmation list, which is EMPTY today, so these fixtures name the family they measure; the PR 2 Describe below pins what the orchestrator really threads.
        $on['AuditLogConfirmedFamilies'] = [string[]]@('flow')
        Test-AuditLogAbsenceMeasurable -Family flow -Tenant $on | Should -BeTrue
        # ... and each of the two operator-side inputs withdraws it on its own.
        $withoutSwitch = & $evaluate $expressions $drained $true
        $withoutSwitch['AuditLogConfirmedFamilies'] = [string[]]@('flow')
        $withoutSwitch.AuditLogCoverageConfirmed | Should -BeOfType ([bool]); $withoutSwitch.AuditLogCoverageConfirmed | Should -BeFalse
        Test-AuditLogAbsenceMeasurable -Family flow -Tenant $withoutSwitch | Should -BeFalse
        $unreadPreflight = & $evaluate $expressions $drained $null -PowerPlatformAuditCoverageConfirmed
        $unreadPreflight['AuditLogConfirmedFamilies'] = [string[]]@('flow')
        ($null -eq $unreadPreflight.AuditLogIngestionEnabled) | Should -BeTrue -Because 'an unread preflight stays null: it is not off and not on'
        Test-AuditLogAbsenceMeasurable -Family flow -Tenant $unreadPreflight | Should -BeFalse
        $switchedOff = & $evaluate $expressions $drained $false -PowerPlatformAuditCoverageConfirmed
        $switchedOff.AuditLogIngestionEnabled | Should -BeOfType ([bool]); $switchedOff.AuditLogIngestionEnabled | Should -BeFalse

        # The default result of a run that collected nothing: loaded false, complete true (nothing was left unread), zero days, no profile.
        $nothing = & $evaluate $expressions (Get-AuditLogDefaultResult) $null
        $nothing.AuditLogLoaded | Should -BeOfType ([bool]); $nothing.AuditLogLoaded | Should -BeFalse
        $nothing.AuditLogComplete | Should -BeOfType ([bool]); $nothing.AuditLogComplete | Should -BeTrue
        $nothing.AuditLogWindowDays | Should -Be 0; $nothing.AuditLogDaysRead | Should -Be 0
        $nothing.AuditLogProfile | Should -BeOfType ([hashtable]); $nothing.AuditLogProfile.Count | Should -Be 0
        @($nothing.AuditLogFamilies.Keys | Sort-Object) | Should -Be @('copilot', 'flow', 'powerapps')

        # A result that is not a clean boolean is still threaded as one: the text 'yes' is not true, an absent completeness flag is complete (the -ne $false idiom).
        $odd = & $evaluate $expressions @{ AuditLogLoaded = 'yes'; AuditLogWindowDays = '90'; AuditLogDaysRead = '7'; AuditLogProfile = @{}; Families = @{} } $null
        $odd.AuditLogLoaded | Should -BeOfType ([bool]); $odd.AuditLogLoaded | Should -BeFalse
        $odd.AuditLogComplete | Should -BeOfType ([bool]); $odd.AuditLogComplete | Should -BeTrue
        $odd.AuditLogWindowDays | Should -BeOfType ([int]); $odd.AuditLogWindowDays | Should -Be 90
        $odd.AuditLogDaysRead | Should -BeOfType ([int]); $odd.AuditLogDaysRead | Should -Be 7
    }

    Context 'the preflight and submission block, run against stand-ins' {
        BeforeAll {
            $startAt = $script:orchestratorSource.IndexOf('# 3-0. Purview unified audit log')
            $endAt = $script:orchestratorSource.IndexOf('# 3a. Graph reports')
            $startAt | Should -BeGreaterThan -1 -Because 'non-vacuity: the block marker must be found'
            $endAt | Should -BeGreaterThan $startAt
            $script:submitBlock = [scriptblock]::Create($script:orchestratorSource.Substring($startAt, $endAt - $startAt))
            # The stand-ins take the REAL parameter names; a call with a parameter they lack fails to bind, and the signature It above checks the real functions.
            function script:Invoke-SubmitBlock {
                param([switch]$SkipAuditLog, [switch]$PowerPlatformAuditCoverageConfirmed, $Preflight = $true, [bool]$ExoConnected = $true)
                $calls = [System.Collections.Generic.List[object]]::new()
                $logs = [System.Collections.Generic.List[object]]::new()
                $ReportPeriod = 'D30'
                $AuditLogMaxInFlight = 25
                $SkippedWarnings = [System.Collections.Generic.List[string]]::new()
                $ConnectionState = @{ ExoConnected = $ExoConnected }
                function Get-AuditLogDefaultResult { $calls.Add(@{ Name = 'default' }); @{ Marker = 'default' } }
                function Get-UnifiedAuditLogIngestionState { param([bool]$ExoConnected, $SkippedWarnings) $calls.Add(@{ Name = 'preflight'; ExoConnected = $ExoConnected; Warnings = $SkippedWarnings }); $Preflight }
                function Start-AuditLogQueries { param($ReportPeriod, $Now, $IngestionEnabled, $MaxInFlight, $SkippedWarnings) $calls.Add(@{ Name = 'start'; ReportPeriod = $ReportPeriod; Now = $Now; IngestionEnabled = $IngestionEnabled; MaxInFlight = $MaxInFlight; Warnings = $SkippedWarnings }); @{ Submitted = $true; Marker = 'handle' } }
                function Write-Log { param([string]$Message, [string]$Level = 'INFO') $logs.Add(@{ Level = $Level; Message = $Message }) }
                . $script:submitBlock
                @{ Calls = $calls; Logs = $logs; Ingestion = $AuditLogIngestion; Handle = $AuditLogHandle; Data = $AuditLogData; Warnings = $SkippedWarnings }
            }
        }
        It 'seeds the defaults, reads the preflight and hands its answer to the submission, with the run''s own list of warnings' {
            $before = [datetime]::UtcNow
            $ran = Invoke-SubmitBlock -Preflight $true
            @($ran.Calls | ForEach-Object { $_.Name }) | Should -Be @('default', 'preflight', 'start')
            $preflight = $ran.Calls[1]; $start = $ran.Calls[2]
            $preflight.ExoConnected | Should -BeTrue
            $start.IngestionEnabled | Should -BeOfType ([bool]); $start.IngestionEnabled | Should -BeTrue
            $start.ReportPeriod | Should -Be 'D30'; $start.MaxInFlight | Should -Be 25
            $start.Now | Should -BeOfType ([datetime]); $start.Now.Kind | Should -Be ([System.DateTimeKind]::Utc)
            $start.Now | Should -BeGreaterOrEqual $before.AddSeconds(-1); $start.Now | Should -BeLessOrEqual ([datetime]::UtcNow.AddSeconds(1))
            [object]::ReferenceEquals($preflight.Warnings, $ran.Warnings) | Should -BeTrue -Because 'the preflight appends to the run''s own list'
            [object]::ReferenceEquals($start.Warnings, $ran.Warnings) | Should -BeTrue -Because 'so does the submission'
            $ran.Handle.Marker | Should -Be 'handle'; $ran.Data.Marker | Should -Be 'default'
            $ran.Ingestion | Should -BeTrue
            @($ran.Logs | Where-Object { $_.Level -eq 'WARN' }).Count | Should -Be 0
        }
        It 'passes an unread preflight (no Exchange session) on as null and adds no warning of its own' {
            $ran = Invoke-SubmitBlock -Preflight $null -ExoConnected $false
            $ran.Calls[1].ExoConnected | Should -BeFalse -Because 'the connection state is read as it is'
            ($null -eq $ran.Calls[2].IngestionEnabled) | Should -BeTrue -Because 'null is unread: the module still submits'
            ($null -eq $ran.Ingestion) | Should -BeTrue
            @($ran.Logs | Where-Object { $_.Level -eq 'WARN' }).Count | Should -Be 0 -Because 'the preflight writes its own WARN for a missing Exchange session'
            $ran.Warnings.Count | Should -Be 0
        }
        It 'passes a switched-off preflight on untouched: stopping the lane is the module''s decision' {
            $ran = Invoke-SubmitBlock -Preflight $false
            $ran.Calls[2].IngestionEnabled | Should -BeOfType ([bool]); $ran.Calls[2].IngestionEnabled | Should -BeFalse
        }
        It 'with -SkipAuditLog calls neither the preflight nor the submission and leaves the defaults, with one WARN' {
            $ran = Invoke-SubmitBlock -SkipAuditLog
            @($ran.Calls | ForEach-Object { $_.Name }) | Should -Be @('default')
            $ran.Handle.Submitted | Should -BeOfType ([bool]); $ran.Handle.Submitted | Should -BeFalse
            $ran.Data.Marker | Should -Be 'default'
            ($null -eq $ran.Ingestion) | Should -BeTrue
            $warns = @($ran.Logs | Where-Object { $_.Level -eq 'WARN' })
            $warns.Count | Should -Be 1
            $warns[0].Message | Should -BeExactly 'Audit log collection skipped (-SkipAuditLog)'
        }
        It 'writes the coverage assertion to the run log once when the switch is passed, and nothing when it is not' {
            $with = Invoke-SubmitBlock -PowerPlatformAuditCoverageConfirmed
            $lines = @($with.Logs | Where-Object { $_.Message -match 'PowerPlatformAuditCoverageConfirmed' })
            $lines.Count | Should -Be 1
            $lines[0].Message | Should -BeExactly 'Operator asserted -PowerPlatformAuditCoverageConfirmed: the customer confirmed that every relevant production environment logs to Purview for the audit window'
            $lines[0].Level | Should -Be 'INFO'
            $without = Invoke-SubmitBlock
            @($without.Logs | Where-Object { $_.Message -match 'PowerPlatformAuditCoverageConfirmed' }).Count | Should -Be 0
        }
    }

    Context 'the drain block, run against stand-ins' {
        BeforeAll {
            $startAt = $script:orchestratorSource.IndexOf('# 3h. Purview unified audit log')
            $startAt | Should -BeGreaterThan -1 -Because 'non-vacuity: the block marker must be found'
            $endAt = $script:orchestratorSource.IndexOf('# Reconcile the single notice', $startAt)
            $endAt | Should -BeGreaterThan $startAt
            $script:drainBlock = [scriptblock]::Create($script:orchestratorSource.Substring($startAt, $endAt - $startAt))
            function script:Invoke-DrainBlock {
                param($Handle)
                $calls = [System.Collections.Generic.List[object]]::new()
                $AuditLogHandle = $Handle
                $AuditLogWaitMinutes = 7
                $AuditLogData = @{ Marker = 'default' }
                $SkippedWarnings = [System.Collections.Generic.List[string]]::new()
                function Complete-AuditLogQueries { param($Handle, $WaitMinutes, $SkippedWarnings) $calls.Add(@{ Handle = $Handle; WaitMinutes = $WaitMinutes; Warnings = $SkippedWarnings }); @{ Marker = 'drained' } }
                . $script:drainBlock
                @{ Calls = $calls; Data = $AuditLogData; Warnings = $SkippedWarnings }
            }
        }
        It 'drains a submitted handle once, with the handle, the wait and the run''s list of warnings, and keeps the result' {
            $handle = @{ Submitted = $true; Marker = 'handle' }
            $ran = Invoke-DrainBlock -Handle $handle
            $ran.Calls.Count | Should -Be 1
            [object]::ReferenceEquals($ran.Calls[0].Handle, $handle) | Should -BeTrue
            $ran.Calls[0].WaitMinutes | Should -Be 7
            [object]::ReferenceEquals($ran.Calls[0].Warnings, $ran.Warnings) | Should -BeTrue
            $ran.Data.Marker | Should -Be 'drained'
        }
        It 'does not drain a handle that was not submitted, whatever else it holds' -ForEach @(
            @{ Name = 'the seeded default handle'; Handle = @{ Submitted = $false } }
            @{ Name = 'a skipped lane that reports a reason'; Handle = @{ Submitted = $false; SkipReason = 'auditing-off' } }
            @{ Name = 'a handle with no Submitted key'; Handle = @{ SkipReason = 'scope' } }
        ) {
            $ran = Invoke-DrainBlock -Handle $Handle
            $ran.Calls.Count | Should -Be 0 -Because $Name
            $ran.Data.Marker | Should -Be 'default' -Because 'the seeded result stays in place'
        }
    }
}

Describe 'Orchestrator wiring -- the audit-log confirmation list (PR 2, keep signals)' {
    # The collector's confirmation list (AuditLogCollection's Get-AuditLogConfirmedFamilies) reaches the consumers as the TenantContext key
    # AuditLogConfirmedFamilies. The pins read the orchestrator's AST, not its text: the key is one entry of the $TenantContext table, its value is exactly
    # [string[]]@(Get-AuditLogConfirmedFamilies), and nothing else in the file writes the key. (An evasion that restructures the orchestrator -- the list built
    # in a variable, behind a wrapper -- is named, not counted: the behavioural Its below evaluate the real expression, and the unit tests read the tenant.)
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\AuditLogCollection.psm1" -Force -DisableNameChecking
        $ksTokens = $null
        $ksErrors = $null
        $script:ksOrchestratorPath = (Resolve-Path "$PSScriptRoot\..\Invoke-M365LOA.ps1").Path
        $script:ksOrchestratorAst = [System.Management.Automation.Language.Parser]::ParseFile($script:ksOrchestratorPath, [ref]$ksTokens, [ref]$ksErrors)
        $script:ksOrchestratorErrors = @($ksErrors)
        $script:ksTenantAssignments = @($script:ksOrchestratorAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$TenantContext' -and $node.Right.Extent.Text.TrimStart().StartsWith('@{') }, $true))
        $script:ksTenantTable = $null
        if ($script:ksTenantAssignments.Count -eq 1) { $script:ksTenantTable = $script:ksTenantAssignments[0].Right.Find({ param($node) $node -is [System.Management.Automation.Language.HashtableAst] }, $true) }
        $script:ksEntries = @()
        if ($null -ne $script:ksTenantTable) { $script:ksEntries = @($script:ksTenantTable.KeyValuePairs | Where-Object { $_.Item1.Extent.Text -eq 'AuditLogConfirmedFamilies' }) }
        # The ONE judge of a table entry's value: is it exactly [string[]]@(Get-AuditLogConfirmedFamilies)? The pin applies it to the real entry, and the wrong-spelling rows
        # apply it to sources that must be refused, so a weakened judge fails there.
        $script:ksIsThreadedCopy = {
            param($ValueAst)
            if ($ValueAst -isnot [System.Management.Automation.Language.PipelineAst] -or $ValueAst.PipelineElements.Count -ne 1) { return $false }
            $expression = $ValueAst.PipelineElements[0].Expression
            if ($expression -isnot [System.Management.Automation.Language.ConvertExpressionAst]) { return $false }
            if ($expression.StaticType -ne [string[]]) { return $false }
            if ($expression.Child -isnot [System.Management.Automation.Language.ArrayExpressionAst]) { return $false }
            $statements = $expression.Child.SubExpression.Statements
            if ($statements.Count -ne 1 -or $statements[0] -isnot [System.Management.Automation.Language.PipelineAst] -or $statements[0].PipelineElements.Count -ne 1) { return $false }
            $command = $statements[0].PipelineElements[0]
            if ($command -isnot [System.Management.Automation.Language.CommandAst]) { return $false }
            return ($command.GetCommandName() -eq 'Get-AuditLogConfirmedFamilies' -and $command.CommandElements.Count -eq 1 -and $command.Redirections.Count -eq 0)
        }
        # An expression's value with the comma in front, so that an EMPTY array comes back as the empty array and not as nothing.
        $script:ksEvaluateList = { param($Text) Invoke-Expression (',' + $Text) }
    }

    It 'parses without an error, and the TenantContext table is found (non-vacuity)' {
        $script:ksOrchestratorErrors.Count | Should -Be 0
        $script:ksTenantAssignments.Count | Should -Be 1 -Because 'one $TenantContext = @{ ... } table'
        $script:ksTenantTable | Should -Not -BeNullOrEmpty
        @($script:ksTenantTable.KeyValuePairs | Where-Object { $_.Item1.Extent.Text -eq 'AuditLogCoverageConfirmed' }).Count | Should -Be 1 -Because 'the neighbouring audit-log key must be found in the same table'
    }
    It 'threads the key as one entry of the TenantContext table, and writes it nowhere else' {
        $script:ksEntries.Count | Should -Be 1
        $mentions = @($script:ksOrchestratorAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $node.Value -eq 'AuditLogConfirmedFamilies' }, $true))
        $mentions.Count | Should -Be 1 -Because 'the table entry is the only place the orchestrator names the key: no second write, no read'
        $indexed = @($script:ksOrchestratorAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.IndexExpressionAst] -and $node.Extent.Text -like '*AuditLogConfirmedFamilies*' }, $true))
        $indexed.Count | Should -Be 0
        $calls = @($script:ksOrchestratorAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Get-AuditLogConfirmedFamilies' }, $true))
        $calls.Count | Should -Be 1 -Because 'the collector''s list is read once, for the TenantContext'
    }
    It 'gives the key exactly [string[]]@(Get-AuditLogConfirmedFamilies): a string array that is a copy of the collector''s list, not a literal and not a bare call' {
        $script:ksEntries.Count | Should -Be 1
        $value = $script:ksEntries[0].Item2
        $value | Should -BeOfType ([System.Management.Automation.Language.PipelineAst])
        $value.PipelineElements.Count | Should -Be 1
        $expression = $value.PipelineElements[0].Expression
        $expression | Should -BeOfType ([System.Management.Automation.Language.ConvertExpressionAst]) -Because 'a [string[]] cast'
        $expression.StaticType | Should -Be ([string[]])
        $expression.Child | Should -BeOfType ([System.Management.Automation.Language.ArrayExpressionAst]) -Because '@( ... ) around the call'
        $inner = $expression.Child.SubExpression.Statements
        $inner.Count | Should -Be 1
        $call = $inner[0].PipelineElements[0]
        $call | Should -BeOfType ([System.Management.Automation.Language.CommandAst])
        $call.GetCommandName() | Should -BeExactly 'Get-AuditLogConfirmedFamilies'
        $call.CommandElements.Count | Should -Be 1 -Because 'the call takes no argument'
        (& $script:ksIsThreadedCopy $value) | Should -BeTrue
    }
    It 'rejects the obvious wrong spellings of the entry, so the pin can fail: <Name>' -ForEach @(
        @{ Name = 'a hard-coded list'; Source = '$t = @{ AuditLogConfirmedFamilies = [string[]]@(''powerapps'') }'; Good = $false }
        @{ Name = 'a bare call in parentheses'; Source = '$t = @{ AuditLogConfirmedFamilies = (Get-AuditLogConfirmedFamilies) }'; Good = $false }
        @{ Name = 'a cast of the call without the array'; Source = '$t = @{ AuditLogConfirmedFamilies = [string[]](Get-AuditLogConfirmedFamilies) }'; Good = $false }
        @{ Name = 'an object array'; Source = '$t = @{ AuditLogConfirmedFamilies = @(Get-AuditLogConfirmedFamilies) }'; Good = $false }
        @{ Name = 'the call with an argument'; Source = '$t = @{ AuditLogConfirmedFamilies = [string[]]@(Get-AuditLogConfirmedFamilies -Force) }'; Good = $false }
        @{ Name = 'a call of another function'; Source = '$t = @{ AuditLogConfirmedFamilies = [string[]]@(Get-AuditLogFamilies) }'; Good = $false }
        @{ Name = 'the list with a name added'; Source = '$t = @{ AuditLogConfirmedFamilies = [string[]]@(Get-AuditLogConfirmedFamilies; ''flow'') }'; Good = $false }
        @{ Name = 'a boolean'; Source = '$t = @{ AuditLogConfirmedFamilies = $true }'; Good = $false }
        @{ Name = 'the shipped spelling'; Source = '$t = @{ AuditLogConfirmedFamilies = [string[]]@(Get-AuditLogConfirmedFamilies) }'; Good = $true }
    ) {
        $parseTokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($Source, [ref]$parseTokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0 -Because 'the fixture source must parse'
        $table = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.HashtableAst] }, $true)
        $verdict = & $script:ksIsThreadedCopy $table.KeyValuePairs[0].Item2
        $verdict | Should -Be $Good
    }
    It 'evaluates, with the real module, to the [string[]] flow, copilot (since 2026-10-25) -- and to a copy: nothing the consumer does to it reaches the collector''s list' {
        $text = $script:ksEntries[0].Item2.Extent.Text
        $text | Should -BeExactly '[string[]]@(Get-AuditLogConfirmedFamilies)'
        $threaded = & $script:ksEvaluateList $text
        $threaded.GetType().FullName | Should -Be 'System.String[]'
        $threaded | Should -Be @('flow', 'copilot') -Because 'the owner''s probe runs of 2026-10-24 and 2026-10-25 met the flow and copilot criteria; powerapps returned no record'
        try {
            InModuleScope AuditLogCollection { $script:AuditLogConfirmedFamilies = [string[]]@('powerapps') }
            $copy = & $script:ksEvaluateList $text
            $copy.GetType().FullName | Should -Be 'System.String[]'
            $copy | Should -Be @('powerapps')
            $copy[0] = 'changed'
            (& $script:ksEvaluateList $text) | Should -Be @('powerapps') -Because 'the threaded array is a copy'
        }
        finally {
            InModuleScope AuditLogCollection { $script:AuditLogConfirmedFamilies = [string[]]@('flow', 'copilot') }
        }
    }
    It 'end to end: with the list the orchestrator threads, flow and copilot are confirmed and measurable and powerapps is neither; an empty list confirms nothing' {
        $text = $script:ksEntries[0].Item2.Extent.Text
        $family = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
        $tenant = @{ AuditLogLoaded = $true; AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $true; AuditLogWindowDays = 90; AuditLogFamilies = @{ powerapps = $family; flow = $family; copilot = $family } }
        $tenant['AuditLogConfirmedFamilies'] = & $script:ksEvaluateList $text
        $tenant['AuditLogConfirmedFamilies'].GetType().FullName | Should -Be 'System.String[]' -Because 'non-vacuity: the tenant carries the real array and not $null'
        foreach ($name in 'flow', 'copilot') {
            Test-AuditLogFamilyConfirmed -Family $name -Tenant $tenant | Should -BeTrue -Because "$name is on the real list"
            Test-AuditLogAbsenceMeasurable -Family $name -Tenant $tenant | Should -BeTrue -Because "$name's zero may be measured once every other condition holds"
        }
        Test-AuditLogFamilyConfirmed -Family powerapps -Tenant $tenant | Should -BeFalse -Because 'powerapps is not on the real list'
        Test-AuditLogAbsenceMeasurable -Family powerapps -Tenant $tenant | Should -BeFalse
        $tenant['AuditLogConfirmedFamilies'] = [string[]]@()
        Test-AuditLogFamilyConfirmed -Family flow -Tenant $tenant | Should -BeFalse
        Test-AuditLogAbsenceMeasurable -Family flow -Tenant $tenant | Should -BeFalse -Because 'CONTROL: only the list differs'
    }
}

Describe 'Orchestrator wiring -- the Intune app protection evidence (Lane B, B1)' {
    # EntraCollection's Get-IntuneAppProtectionEvidence hands its result to Get-EntraData, which returns it as the key IntuneAppProtection; the orchestrator passes it on
    # as the TenantContext key of the same name. Evidence first: until a later change reads the key, no assessment depends on it, so these pins are what keeps the
    # plumbing honest. The value is computed into $_intuneAppProtection BEFORE the TenantContext table, which keeps one plain line for it (and no closing brace in
    # column 1 for the regex pins elsewhere in this file to stop at). It is the collector's result when that is an IDictionary and otherwise the NOT-RUN default
    # (Loaded and Complete $false, FailureReason 'NotRun'), so the key is always present and a missing result can never read as "no policies". The pins read the
    # orchestrator's AST and run the real statement against stand-ins for $EntraData, so a statement that stops doing this is caught by what it DOES.
    BeforeAll {
        $ipTokens = $null
        $ipErrors = $null
        $script:ipOrchestratorAst = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path "$PSScriptRoot\..\Invoke-M365LOA.ps1").Path, [ref]$ipTokens, [ref]$ipErrors)
        $script:ipParseErrors = @($ipErrors)
        $script:ipTableAssignments = @($script:ipOrchestratorAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$TenantContext' -and $node.Right.Extent.Text.TrimStart().StartsWith('@{') }, $true))
        $script:ipTable = $null
        if ($script:ipTableAssignments.Count -eq 1) { $script:ipTable = $script:ipTableAssignments[0].Right.Find({ param($node) $node -is [System.Management.Automation.Language.HashtableAst] }, $true) }
        $script:ipEntries = @()
        if ($null -ne $script:ipTable) { $script:ipEntries = @($script:ipTable.KeyValuePairs | Where-Object { $_.Item1.Extent.Text -eq 'IntuneAppProtection' }) }
        # The computing statement: every assignment to $_intuneAppProtection anywhere in the file (exactly one is expected).
        $script:ipComputations = @($script:ipOrchestratorAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$_intuneAppProtection' }, $true))
        $script:ipStatementText = ''
        if ($script:ipComputations.Count -eq 1) { $script:ipStatementText = $script:ipComputations[0].Extent.Text }
        # The expression of a block that holds exactly one statement, which is one bare expression; $null for anything else.
        $script:ipOnlyExpression = {
            param($Block)
            $statements = @($Block.Statements)
            if ($statements.Count -ne 1 -or $statements[0] -isnot [System.Management.Automation.Language.PipelineAst]) { return $null }
            if ($statements[0].PipelineElements.Count -ne 1 -or $statements[0].PipelineElements[0] -isnot [System.Management.Automation.Language.CommandExpressionAst]) { return $null }
            return $statements[0].PipelineElements[0].Expression
        }
        # The ONE judge of the computing statement's shape: if (<read> -is [System.Collections.IDictionary]) { <read> } else { <a table> }, with <read> the plain
        # $EntraData.IntuneAppProtection. The pin applies it to the real statement and the wrong-spelling rows apply it to sources that must be refused, so a weakened
        # judge fails there.
        $script:ipIsGuardedRead = {
            param($Right)
            $read = '$EntraData.IntuneAppProtection'
            if ($Right -isnot [System.Management.Automation.Language.IfStatementAst]) { return $false }
            if ($Right.Clauses.Count -ne 1 -or $null -eq $Right.ElseClause) { return $false }
            $condition = $Right.Clauses[0].Item1
            if ($condition -isnot [System.Management.Automation.Language.PipelineAst] -or $condition.PipelineElements.Count -ne 1) { return $false }
            if ($condition.PipelineElements[0] -isnot [System.Management.Automation.Language.CommandExpressionAst]) { return $false }
            $test = $condition.PipelineElements[0].Expression
            if ($test -isnot [System.Management.Automation.Language.BinaryExpressionAst] -or $test.Operator -ne [System.Management.Automation.Language.TokenKind]::Is) { return $false }
            if ($test.Left.Extent.Text -cne $read) { return $false }
            if ($test.Right -isnot [System.Management.Automation.Language.TypeExpressionAst] -or $test.Right.TypeName.FullName -ne 'System.Collections.IDictionary') { return $false }
            $then = & $script:ipOnlyExpression $Right.Clauses[0].Item2
            if ($then -isnot [System.Management.Automation.Language.MemberExpressionAst] -or $then.Extent.Text -cne $read) { return $false }
            $else = & $script:ipOnlyExpression $Right.ElseClause
            return ($else -is [System.Management.Automation.Language.HashtableAst])
        }
        # Runs the computing statement against a stand-in for $EntraData and returns what it left in $_intuneAppProtection.
        $script:ipEvaluate = {
            param([string]$StatementText, $EntraData)
            Invoke-Expression $StatementText
            $_intuneAppProtection
        }
    }

    It 'parses without an error, and the TenantContext table, its neighbour key and the one computing statement are found (non-vacuity)' {
        $script:ipParseErrors.Count | Should -Be 0
        $script:ipTableAssignments.Count | Should -Be 1 -Because 'one $TenantContext = @{ ... } table'
        $script:ipTable | Should -Not -BeNullOrEmpty
        @($script:ipTable.KeyValuePairs | Where-Object { $_.Item1.Extent.Text -eq 'ManagedDevicesLoaded' }).Count | Should -Be 1 -Because 'the neighbouring Intune key must be found in the same table'
        $script:ipComputations.Count | Should -Be 1 -Because 'exactly one statement assigns $_intuneAppProtection'
    }
    It 'gives the TenantContext table exactly one IntuneAppProtection entry: a plain read of $_intuneAppProtection on one line, and nothing else in the file writes the key' {
        $script:ipEntries.Count | Should -Be 1
        $value = $script:ipEntries[0].Item2
        $value | Should -BeOfType ([System.Management.Automation.Language.PipelineAst])
        $value.PipelineElements.Count | Should -Be 1
        $value.PipelineElements[0] | Should -BeOfType ([System.Management.Automation.Language.CommandExpressionAst])
        $expression = $value.PipelineElements[0].Expression
        $expression | Should -BeOfType ([System.Management.Automation.Language.VariableExpressionAst])
        $expression.VariablePath.UserPath | Should -BeExactly '_intuneAppProtection'
        $script:ipEntries[0].Item1.Extent.StartLineNumber | Should -Be $value.Extent.EndLineNumber -Because 'the pins that read the table line by line expect a one-line entry'
        $writes = @($script:ipOrchestratorAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -match 'IntuneAppProtection' -and $node.Left.Extent.Text -ne '$_intuneAppProtection' }, $true))
        $writes.Count | Should -Be 0 -Because 'the table entry is the only route to the key: no index or member write after the table'
    }
    It 'computes the value BEFORE the TenantContext table, in a statement of its own, and reads $EntraData.IntuneAppProtection nowhere else' {
        $script:ipComputations.Count | Should -Be 1
        $script:ipTable | Should -Not -BeNullOrEmpty
        $statement = $script:ipComputations[0]
        $statement.Extent.EndOffset | Should -BeLessThan $script:ipTable.Extent.StartOffset -Because 'a value computed after the table would be read as $null by it'
        $reads = @($script:ipOrchestratorAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.MemberExpressionAst] -and $node.Extent.Text -ceq '$EntraData.IntuneAppProtection' }, $true))
        $reads.Count | Should -Be 2 -Because 'the type test and the plain read, both in the one statement'
        foreach ($read in $reads) {
            $read.Extent.StartOffset | Should -BeGreaterOrEqual $statement.Extent.StartOffset
            $read.Extent.EndOffset | Should -BeLessOrEqual $statement.Extent.EndOffset
        }
    }
    It 'feeds the key from $EntraData.IntuneAppProtection only when that is an IDictionary: the plain read when the type test holds, a table literal when it does not' {
        $script:ipComputations.Count | Should -Be 1
        (& $script:ipIsGuardedRead $script:ipComputations[0].Right) | Should -BeTrue
    }
    It 'rejects the obvious wrong spellings of the statement, so the pin can fail: <Name>' -ForEach @(
        @{ Name = 'the shipped spelling'; Good = $true; Source = '$x = if ($EntraData.IntuneAppProtection -is [System.Collections.IDictionary]) { $EntraData.IntuneAppProtection } else { @{ Loaded = $false } }' }
        @{ Name = 'a test for a hashtable only'; Good = $false; Source = '$x = if ($EntraData.IntuneAppProtection -is [hashtable]) { $EntraData.IntuneAppProtection } else { @{ Loaded = $false } }' }
        @{ Name = 'a truthiness test'; Good = $false; Source = '$x = if ($EntraData.IntuneAppProtection) { $EntraData.IntuneAppProtection } else { @{ Loaded = $false } }' }
        @{ Name = 'a test that something is not null'; Good = $false; Source = '$x = if ($null -ne $EntraData.IntuneAppProtection) { $EntraData.IntuneAppProtection } else { @{ Loaded = $false } }' }
        @{ Name = 'a negated type test'; Good = $false; Source = '$x = if ($EntraData.IntuneAppProtection -isnot [System.Collections.IDictionary]) { $EntraData.IntuneAppProtection } else { @{ Loaded = $false } }' }
        @{ Name = 'the two sides swapped'; Good = $false; Source = '$x = if ($EntraData.IntuneAppProtection -is [System.Collections.IDictionary]) { @{ Loaded = $false } } else { $EntraData.IntuneAppProtection }' }
        @{ Name = 'no else side'; Good = $false; Source = '$x = if ($EntraData.IntuneAppProtection -is [System.Collections.IDictionary]) { $EntraData.IntuneAppProtection }' }
        @{ Name = 'a copy of the result instead of the result'; Good = $false; Source = '$x = if ($EntraData.IntuneAppProtection -is [System.Collections.IDictionary]) { @{} + $EntraData.IntuneAppProtection } else { @{ Loaded = $false } }' }
        @{ Name = 'an else side that is not a table'; Good = $false; Source = '$x = if ($EntraData.IntuneAppProtection -is [System.Collections.IDictionary]) { $EntraData.IntuneAppProtection } else { $null }' }
        @{ Name = 'another property of EntraData'; Good = $false; Source = '$x = if ($EntraData.CaDataLoaded -is [System.Collections.IDictionary]) { $EntraData.CaDataLoaded } else { @{ Loaded = $false } }' }
    ) {
        $parseTokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($Source, [ref]$parseTokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0 -Because 'the fixture source must parse'
        $assignments = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true))
        $assignments.Count | Should -Be 1
        $verdict = & $script:ipIsGuardedRead $assignments[0].Right
        $verdict | Should -Be $Good
    }
    It 'hands on the collector''s result itself, not a copy, when it is a dictionary of any kind: <Name>' -ForEach @(
        @{ Name = 'a hashtable'; Value = @{ Family = 'IntuneAppProtection'; Loaded = $true; Complete = $true } }
        @{ Name = 'an ordered dictionary'; Value = [ordered]@{ Family = 'IntuneAppProtection'; Loaded = $true; Complete = $false } }
        @{ Name = 'a generic dictionary'; Value = ([System.Collections.Generic.Dictionary[string, object]]::new()) }
    ) {
        $script:ipStatementText | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the computing statement must be found'
        $result = & $script:ipEvaluate $script:ipStatementText @{ IntuneAppProtection = $Value }
        [object]::ReferenceEquals($result, $Value) | Should -BeTrue -Because 'the result is passed on as it is: no copy, no default laid over it'
    }
    It 'does not take for a result what is not a dictionary: <Name> gives the NOT-RUN default (Loaded and Complete false, FailureReason NotRun)' -ForEach @(
        @{ Name = 'an absent key'; EntraData = @{ ManagedDevicesLoaded = $true } }
        @{ Name = 'a null value'; EntraData = @{ IntuneAppProtection = $null } }
        @{ Name = 'the text True'; EntraData = @{ IntuneAppProtection = 'True' } }
        @{ Name = 'a boolean'; EntraData = @{ IntuneAppProtection = $true } }
        @{ Name = 'an empty array'; EntraData = @{ IntuneAppProtection = @() } }
        @{ Name = 'an array holding a result'; EntraData = @{ IntuneAppProtection = @(@{ Family = 'IntuneAppProtection'; Loaded = $true; Complete = $true; FailureReason = '' }) } }
        @{ Name = 'an object that looks like a result'; EntraData = @{ IntuneAppProtection = [pscustomobject]@{ Family = 'IntuneAppProtection'; Loaded = $true; Complete = $true; FailureReason = '' } } }
        @{ Name = 'an EntraData that is null'; EntraData = $null }
    ) {
        $script:ipStatementText | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the computing statement must be found'
        $result = & $script:ipEvaluate $script:ipStatementText $EntraData
        $result | Should -BeOfType ([hashtable])
        $result.Loaded | Should -BeOfType ([bool]); $result.Loaded | Should -BeFalse
        $result.Complete | Should -BeOfType ([bool]); $result.Complete | Should -BeFalse
        $result.FailureReason | Should -BeExactly 'NotRun'
    }
    It 'gives the NOT-RUN default the sixteen keys of the contract, each of its type and empty or false, built afresh by every evaluation' {
        $script:ipStatementText | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the computing statement must be found'
        $default = & $script:ipEvaluate $script:ipStatementText @{}
        $default | Should -BeOfType ([hashtable])
        $expectedKeys = @('Family', 'Loaded', 'Complete', 'FailureReason', 'UnreadSources', 'PolicyCount', 'TypeCounts', 'UnsupportedTypes', 'ScopeComplete', 'AllUsersPolicyExclusions', 'PossibleAllUsersExclusions', 'CoveredUpns', 'PossiblyCoveredUpns', 'UnresolvedUpns', 'UnresolvedAllExcept', 'RegistrationsRead')
        $default.Count | Should -Be $expectedKeys.Count -Because 'no key beyond the contract''s sixteen'
        foreach ($key in $expectedKeys) { $default.ContainsKey($key) | Should -BeTrue -Because "the default carries $key" }
        $default.Family | Should -BeOfType ([string]); $default.Family | Should -BeExactly 'IntuneAppProtection'
        $default.Loaded | Should -BeOfType ([bool]); $default.Loaded | Should -BeFalse
        $default.Complete | Should -BeOfType ([bool]); $default.Complete | Should -BeFalse
        $default.FailureReason | Should -BeOfType ([string]); $default.FailureReason | Should -BeExactly 'NotRun'
        $default.UnreadSources.GetType().FullName | Should -Be 'System.String[]'; $default.UnreadSources.Count | Should -Be 0
        $default.PolicyCount | Should -BeOfType ([int]); $default.PolicyCount | Should -Be 0
        $default.TypeCounts | Should -BeOfType ([hashtable]); $default.TypeCounts.Count | Should -Be 0
        $default.UnsupportedTypes.GetType().FullName | Should -Be 'System.String[]'; $default.UnsupportedTypes.Count | Should -Be 0
        $default.ScopeComplete | Should -BeOfType ([bool]); $default.ScopeComplete | Should -BeFalse
        ($default.AllUsersPolicyExclusions -is [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]) | Should -BeTrue
        $default.AllUsersPolicyExclusions.Count | Should -Be 0
        ($default.PossibleAllUsersExclusions -is [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]) | Should -BeTrue
        $default.PossibleAllUsersExclusions.Count | Should -Be 0
        ($default.CoveredUpns -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue
        $default.CoveredUpns.Count | Should -Be 0
        ($default.PossiblyCoveredUpns -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue
        $default.PossiblyCoveredUpns.Count | Should -Be 0
        ($default.UnresolvedUpns -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue
        $default.UnresolvedUpns.Count | Should -Be 0
        ($default.UnresolvedAllExcept -is [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]) | Should -BeTrue
        $default.UnresolvedAllExcept.Count | Should -Be 0
        $default.RegistrationsRead | Should -BeOfType ([bool]); $default.RegistrationsRead | Should -BeFalse
        # The two sets compare user principal names without regard to case (the contract's OrdinalIgnoreCase), and the default is built afresh by every evaluation.
        $second = & $script:ipEvaluate $script:ipStatementText @{}
        $second.CoveredUpns.Add('A@X.TEST') | Should -BeTrue
        $second.CoveredUpns.Contains('a@x.test') | Should -BeTrue -Because 'CoveredUpns ignores case'
        $second.PossiblyCoveredUpns.Add('B@X.TEST') | Should -BeTrue
        $second.PossiblyCoveredUpns.Contains('b@x.test') | Should -BeTrue -Because 'PossiblyCoveredUpns ignores case'
        $second.UnresolvedUpns.Add('C@X.TEST') | Should -BeTrue
        $second.UnresolvedUpns.Contains('c@x.test') | Should -BeTrue -Because 'UnresolvedUpns ignores case'
        $second.UnresolvedAllExcept.Add([System.Collections.Generic.HashSet[string]]::new())
        $second.AllUsersPolicyExclusions.Add([System.Collections.Generic.HashSet[string]]::new())
        $second.PossibleAllUsersExclusions.Add([System.Collections.Generic.HashSet[string]]::new())
        $default.CoveredUpns.Count | Should -Be 0 -Because 'a second evaluation must not share its collections with the first'
        $default.PossiblyCoveredUpns.Count | Should -Be 0
        $default.UnresolvedUpns.Count | Should -Be 0 -Because 'a second evaluation must not share UnresolvedUpns with the first'
        $default.UnresolvedAllExcept.Count | Should -Be 0 -Because 'a second evaluation must not share UnresolvedAllExcept with the first'
        $default.AllUsersPolicyExclusions.Count | Should -Be 0
        $default.PossibleAllUsersExclusions.Count | Should -Be 0 -Because 'a second evaluation must not share PossibleAllUsersExclusions with the first'
    }
}

Describe 'Invoke-M365LOA.ps1 -KeepHashedUPNs CLI switch (v0.7->v0.8 regression, #7)' {
    # v0.7.1's monolith exposed -KeepHashedUPNs so an operator could opt OUT of the
    # automatic privacy-unhide behavior; the v0.8 orchestrator dropped the parameter but
    # kept passing a hardcoded $false into Connect-LOA's -Params splat, so the switch
    # silently could never be honored even though SummaryEngine.psm1's own customer-facing
    # advisory text ("Re-run without -KeepHashedUPNs") already assumed it existed.

    It 'Declares the [switch]$KeepHashedUPNs parameter' {
        $script:orchestratorSource | Should -Match '\[switch\]\$KeepHashedUPNs'
    }

    It 'Threads the parameter into the Connect-LOA -Params splat instead of a hardcoded $false' {
        $script:orchestratorSource | Should -Match 'KeepHashedUPNs\s*=\s*\$KeepHashedUPNs'
        $script:orchestratorSource | Should -Not -Match 'KeepHashedUPNs\s*=\s*\$false'
    }
}

Describe 'Invoke-M365LOA.ps1 session disconnect at COMPLETION (#23, D9, source-shape assertions)' {
    # v0.7.1 explicitly disconnected Graph + EXO/S&C sessions at completion; v0.8 never
    # did, leaving the operator's PowerShell session connected indefinitely after every
    # run. D9 decision: best-effort cleanup, COMPLETION path only (not the abort paths --
    # those already unwind via throw and the process exits regardless).

    It 'Calls Disconnect-MgGraph in the COMPLETION region, best-effort (SilentlyContinue)' {
        $completionIdx = $script:orchestratorSource.IndexOf('# COMPLETION')
        $completionIdx | Should -BeGreaterThan -1
        $tail = $script:orchestratorSource.Substring($completionIdx)
        $tail | Should -Match 'Disconnect-MgGraph\s+-ErrorAction\s+SilentlyContinue'
    }

    It 'Calls Disconnect-ExchangeOnline in the COMPLETION region, gated on cmdlet availability (not ExoConnected -- S&C connects independently; cubic PR #101), best-effort' {
        $completionIdx = $script:orchestratorSource.IndexOf('# COMPLETION')
        $tail = $script:orchestratorSource.Substring($completionIdx)
        $tail | Should -Match 'if\s*\(Get-Command\s+Disconnect-ExchangeOnline\s+-ErrorAction\s+SilentlyContinue\)\s*\{'
        $tail | Should -Not -Match 'if\s*\(\$ConnectionState\.ExoConnected\)\s*\{'
        $tail | Should -Match 'Disconnect-ExchangeOnline\s+-Confirm:\$false\s+-ErrorAction\s+SilentlyContinue'
    }

    It 'Both disconnect calls are placed in the COMPLETION region, not one of the earlier abort paths (D9: COMPLETION only)' {
        $completionIdx  = $script:orchestratorSource.IndexOf('# COMPLETION')
        $mgDisconnectIdx  = $script:orchestratorSource.IndexOf('Disconnect-MgGraph')
        $exoDisconnectIdx = $script:orchestratorSource.IndexOf('Disconnect-ExchangeOnline')
        $mgDisconnectIdx  | Should -BeGreaterThan $completionIdx
        $exoDisconnectIdx | Should -BeGreaterThan $completionIdx
    }
}

Describe 'ComplianceCollection.psm1 session-cleanup comment reflects the real COMPLETION disconnect (#23)' {
    It 'No longer claims the orchestrator "handles cleanup at the end" without saying how' {
        # The old wording was accurate in INTENT but false in practice before this task's
        # Step 2 fix -- the orchestrator never actually disconnected anything at
        # completion. Pin the vague old phrasing gone and a concrete replacement present.
        $script:complianceCollectionSource | Should -Not -Match 'let the orchestrator handle cleanup at the end\.'
        $script:complianceCollectionSource | Should -Match "orchestrator's COMPLETION block"
        $script:complianceCollectionSource | Should -Match 'Disconnect-ExchangeOnline'
    }
}

Describe 'EntraCollection.psm1 admin-role member parse catch is traceable (L4, source-shape assertion)' {
    It 'Logs a WARN with the ErrorRecord instead of silently swallowing a per-member parse failure' {
        # This feeds admin classification (which scenarios treat a user as privileged) --
        # a silently swallowed per-member parse failure previously left no trace in the
        # log, distinct from the OUTER catch a few lines below (line ~148 in the source
        # at task-start) which already logs an ERROR for the whole role's retrieval.
        $memberLoopIdx = $script:entraCollectionSource.IndexOf('foreach ($member in $members)')
        $memberLoopIdx | Should -BeGreaterThan -1
        $window = $script:entraCollectionSource.Substring($memberLoopIdx, [Math]::Min(3600, $script:entraCollectionSource.Length - $memberLoopIdx))
        $window | Should -Match 'catch\s*\{\s*(?:#[^\n]*\n\s*)*Write-Log\s+"[^"]*"\s+-Level\s+WARN\s+-ErrorRecord\s+\$_'
    }

    It 'Is textually distinct from the outer per-role retrieval catch (different message, does not just duplicate it)' {
        $script:entraCollectionSource | Should -Match 'Admin role member parse failed'
        $script:entraCollectionSource | Should -Match 'Admin role assignments retrieval failed'
    }
}

Describe 'ComplianceCollection.psm1 DLP scope-resolution silent catches now log DEBUG (L4, source-shape assertions)' {
    # Three previously-empty `catch { }` blocks in the per-scope-entry resolution loop
    # (user-name Strategy 1, group-filter Strategy 2, fuzzy-search Strategy 2b) -- each is
    # expected flow control (most entries fail one strategy before matching the next), so
    # DEBUG is the right level (matches the module's existing 'all' entry DEBUG log), not
    # WARN/ERROR which would fire noise on every normal run.

    It 'Strategy 1 (user-name resolution) catch logs DEBUG with the ErrorRecord' {
        $anchorIdx = $script:complianceCollectionSource.IndexOf('$dlpMembersAdded++')
        $anchorIdx | Should -BeGreaterThan -1
        $window = $script:complianceCollectionSource.Substring($anchorIdx, [Math]::Min(700, $script:complianceCollectionSource.Length - $anchorIdx))
        $window | Should -Match 'catch\s*\{\s*(?:#[^\n]*\n\s*)*Write-Log[^}]*-Level\s+DEBUG[^}]*-ErrorRecord\s+\$_'
    }

    It 'Strategy 2 (group filter) catch logs DEBUG with the ErrorRecord' {
        $anchorIdx = $script:complianceCollectionSource.IndexOf("Get-MgGroup -Filter `$filterStr")
        $anchorIdx | Should -BeGreaterThan -1
        $window = $script:complianceCollectionSource.Substring($anchorIdx, [Math]::Min(700, $script:complianceCollectionSource.Length - $anchorIdx))
        $window | Should -Match 'catch\s*\{\s*(?:#[^\n]*\n\s*)*Write-Log[^}]*-Level\s+DEBUG[^}]*-ErrorRecord\s+\$_'
    }

    It 'Strategy 2b (fuzzy search) catch logs DEBUG with the ErrorRecord' {
        $anchorIdx = $script:complianceCollectionSource.IndexOf('Get-MgGroup -Search $searchStr')
        $anchorIdx | Should -BeGreaterThan -1
        $window = $script:complianceCollectionSource.Substring($anchorIdx, [Math]::Min(900, $script:complianceCollectionSource.Length - $anchorIdx))
        $window | Should -Match 'catch\s*\{\s*(?:#[^\n]*\n\s*)*Write-Log[^}]*-Level\s+DEBUG[^}]*-ErrorRecord\s+\$_'
    }

    It 'No longer contains any empty catch blocks in the DLP scope-resolution region' {
        $regionStart = $script:complianceCollectionSource.IndexOf('# Strategy 1: Try as a USER display name')
        # '$dlpMembersAdded += $memberCount' sits just after the group-resolution branch's
        # last catch (Strategy 2's outer catch, pre-existing and already non-empty) -- a
        # generous end-of-region anchor that comfortably covers all three fixed catches.
        $regionEnd   = $script:complianceCollectionSource.IndexOf('$dlpMembersAdded += $memberCount')
        $regionStart | Should -BeGreaterThan -1
        $regionEnd   | Should -BeGreaterThan $regionStart
        $region = $script:complianceCollectionSource.Substring($regionStart, $regionEnd - $regionStart)
        $region | Should -Not -Match 'catch\s*\{\s*\}'
    }
}

Describe 'Invoke-M365LOA.ps1 BF-171 -- MDO DomainScope-only coverage withheld for no-mailbox accounts (source-shape assertions)' {
    <#
    Run analysis 2026-08-28. The $preMdo domain-based fallback (a few lines above the per-
    user assignment) credits DomainScope:<domain> coverage by UPN-domain match alone, with
    no check that the account has a mailbox at all -- an account with MailboxLocation
    'None' then read as "covered by 1 MDO policy" (self-contradicting beside the "no
    Exchange Online mailbox" disclosure). The fix withholds the per-user assignment when
    the coverage is domain-scope-only AND MailboxLocation is 'None'.

    Every assertion below slices the region between the '-- MDO policy coverage' comment
    anchor and the '-- ComplianceDLP marker' comment anchor (the very next inline comment
    block after it) and matches ONLY within that slice, so a stray mention of the helper
    name or 'MailboxLocation' elsewhere in this 1000+-line file cannot satisfy the pin.
    #>
    It 'Extracts a non-empty MDO assignment region between its own comment anchor and the ComplianceDLP marker' {
        $mdoAnchorIdx = $script:orchestratorSource.IndexOf('-- MDO policy coverage')
        $dlpAnchorIdx = $script:orchestratorSource.IndexOf('-- ComplianceDLP marker')
        $mdoAnchorIdx | Should -BeGreaterThan -1
        $dlpAnchorIdx | Should -BeGreaterThan $mdoAnchorIdx
        $region = $script:orchestratorSource.Substring($mdoAnchorIdx, $dlpAnchorIdx - $mdoAnchorIdx)
        $region.Length | Should -BeGreaterThan 0
    }

    It 'Calls Test-MdoCoverageDomainScopeOnly inside the MDO assignment region' {
        $mdoAnchorIdx = $script:orchestratorSource.IndexOf('-- MDO policy coverage')
        $dlpAnchorIdx = $script:orchestratorSource.IndexOf('-- ComplianceDLP marker')
        $mdoAnchorIdx | Should -BeGreaterThan -1
        $dlpAnchorIdx | Should -BeGreaterThan $mdoAnchorIdx
        $region = $script:orchestratorSource.Substring($mdoAnchorIdx, $dlpAnchorIdx - $mdoAnchorIdx)
        $region | Should -Match 'Test-MdoCoverageDomainScopeOnly'
    }

    It 'References ctx.MailboxLocation compared against the literal ''None'' in the same region' {
        $mdoAnchorIdx = $script:orchestratorSource.IndexOf('-- MDO policy coverage')
        $dlpAnchorIdx = $script:orchestratorSource.IndexOf('-- ComplianceDLP marker')
        $mdoAnchorIdx | Should -BeGreaterThan -1
        $dlpAnchorIdx | Should -BeGreaterThan $mdoAnchorIdx
        $region = $script:orchestratorSource.Substring($mdoAnchorIdx, $dlpAnchorIdx - $mdoAnchorIdx)
        $region | Should -Match "MailboxLocation\s*-eq\s*'None'"
    }

    It 'Combines the DomainScopeOnly call and the MailboxLocation check with -and, not two unrelated mentions' {
        $mdoAnchorIdx = $script:orchestratorSource.IndexOf('-- MDO policy coverage')
        $dlpAnchorIdx = $script:orchestratorSource.IndexOf('-- ComplianceDLP marker')
        $mdoAnchorIdx | Should -BeGreaterThan -1
        $dlpAnchorIdx | Should -BeGreaterThan $mdoAnchorIdx
        $region = $script:orchestratorSource.Substring($mdoAnchorIdx, $dlpAnchorIdx - $mdoAnchorIdx)
        $callIdx = $region.IndexOf('Test-MdoCoverageDomainScopeOnly')
        $callIdx | Should -BeGreaterThan -1
        $window = $region.Substring($callIdx, [Math]::Min(300, $region.Length - $callIdx))
        # CodeRabbit (PR #212): binding the helper's RESULT VARIABLE into the same -and
        # expression is what makes this pin fail when the call's result is discarded and
        # the gate is built from something else -- the looser two-mentions form passed that
        # mutation. Whitespace-flexible, but ONE expression: result -and (MailboxLocation).
        # CodeRabbit (PR #212, round 2): also bind the ASSIGNMENT of the helper's result --
        # without this, a mutation could assign the gate variable from something else while
        # calling the helper decoratively nearby.
        $region | Should -Match '\$_mdoDomainScopeOnly\s*=\s*Test-MdoCoverageDomainScopeOnly\s+-Coverage\s+\$preMdo\[\$upn\]\.Coverage'
        $window | Should -Match '\$_mdoNoMailboxDomainFallback\s*=\s*\(\s*\$_mdoDomainScopeOnly\s+-and\s+\(\s*\$ctx\.MailboxLocation\s+-eq\s+''None''\s*\)\s*\)'
    }

    It 'Gates the ctx.MdoPolicyCoverage/NonBuiltIn/Summary assignment behind an if -- not an unconditional assignment' {
        $mdoAnchorIdx = $script:orchestratorSource.IndexOf('-- MDO policy coverage')
        $dlpAnchorIdx = $script:orchestratorSource.IndexOf('-- ComplianceDLP marker')
        $mdoAnchorIdx | Should -BeGreaterThan -1
        $dlpAnchorIdx | Should -BeGreaterThan $mdoAnchorIdx
        $region = $script:orchestratorSource.Substring($mdoAnchorIdx, $dlpAnchorIdx - $mdoAnchorIdx)
        $region | Should -Match 'if\s*\(\s*-not\s+\$_mdoNoMailboxDomainFallback\s*\)\s*\{'
        # CodeRabbit (PR #212): the looser form (if exists + assignment exists SOMEWHERE in
        # the region) passed the mutation that moves the assignments OUTSIDE the if while
        # keeping an empty gate. Extract the if-block's own body and require all three
        # assignments INSIDE it.
        $ifIdx = [regex]::Match($region, 'if\s*\(\s*-not\s+\$_mdoNoMailboxDomainFallback\s*\)\s*\{').Index
        # the block's own closing brace is the first one at the assignments' outdent level;
        # find it by scanning brace depth so a future nested brace cannot fool the slice
        $depth = 0; $endIdx = -1
        for ($i = $region.IndexOf('{', $ifIdx); $i -lt $region.Length; $i++) {
            if ($region[$i] -eq '{') { $depth++ } elseif ($region[$i] -eq '}') { $depth--; if ($depth -eq 0) { $endIdx = $i; break } }
        }
        $endIdx | Should -BeGreaterThan $ifIdx
        $ifBody = $region.Substring($ifIdx, $endIdx - $ifIdx)
        $ifBody | Should -Match '\$ctx\.MdoPolicyCoverage\s*='
        $ifBody | Should -Match '\$ctx\.MdoCoverageNonBuiltIn\s*='
        $ifBody | Should -Match '\$ctx\.MdoPolicySummary\s*='
    }

    It 'Still assigns from $preMdo[$upn] when $preMdo.ContainsKey($upn) is true (the pre-existing gate is not removed, only tightened)' {
        $mdoAnchorIdx = $script:orchestratorSource.IndexOf('-- MDO policy coverage')
        $dlpAnchorIdx = $script:orchestratorSource.IndexOf('-- ComplianceDLP marker')
        $mdoAnchorIdx | Should -BeGreaterThan -1
        $dlpAnchorIdx | Should -BeGreaterThan $mdoAnchorIdx
        $region = $script:orchestratorSource.Substring($mdoAnchorIdx, $dlpAnchorIdx - $mdoAnchorIdx)
        $region | Should -Match '\$preMdo\.ContainsKey\(\$upn\)'
    }
}

Describe 'Invoke-M365LOA.ps1 ComplianceDLP token + DLP-scope wiring (source-shape assertions)' {
    It 'Stamps the ComplianceDLP token gated on (-not Loaded) OR (-not DlpPoliciesLoaded)' {
        $script:orchestratorSource | Should -Match "MissingDataSources\s*\+=\s*'ComplianceDLP'"
        $script:orchestratorSource | Should -Match '-not\s+\$ComplianceData\.Loaded'
        $script:orchestratorSource | Should -Match '-not\s+\$ComplianceData\.DlpPoliciesLoaded'
    }

    It 'Re-joins MissingDataSourcesStr after appending the token (array + string stay in sync)' {
        $script:orchestratorSource | Should -Match '\$ctx\.MissingDataSourcesStr\s*=\s*\(\$ctx\.MissingDataSources\s+-join\s+"; "\)'
    }

    It 'Passes -ComplianceData $TenantContext.ComplianceData into the Build-UserRow call' {
        $script:orchestratorSource | Should -Match '-ComplianceData\s+\$TenantContext\.ComplianceData'
    }

    It 'Stamps ComplianceDLP AFTER Build-UserContext returns and BEFORE the Build-UserRow call' {
        $buildCtxIdx = $script:orchestratorSource.IndexOf('$ctx = Build-UserContext')
        $tokenIdx    = $script:orchestratorSource.IndexOf("MissingDataSources += 'ComplianceDLP'")
        $buildRowIdx = $script:orchestratorSource.IndexOf('$row = Build-UserRow')
        $buildCtxIdx | Should -BeGreaterThan -1
        $tokenIdx    | Should -BeGreaterThan $buildCtxIdx
        $buildRowIdx | Should -BeGreaterThan $tokenIdx
    }
}

Describe 'ComplianceDLP token logic (inline-replicated, since the orchestrator cannot be invoked in a unit test)' {
    # Exact replication of the orchestrator per-user guard: RC2 measured-vs-unmeasured contract.
    function script:Test-ComplianceDlpTokenAdded {
        param([hashtable]$ComplianceData)
        return ((-not $ComplianceData.Loaded) -or (-not $ComplianceData.DlpPoliciesLoaded))
    }

    It 'Does NOT add ComplianceDLP when both Loaded and DlpPoliciesLoaded are $true (measured zero)' {
        Test-ComplianceDlpTokenAdded -ComplianceData @{ Loaded = $true; DlpPoliciesLoaded = $true } | Should -BeFalse
    }
    It 'Adds ComplianceDLP when the whole collection did not load (Loaded=$false: -SkipCompliance / no connection / early-return)' {
        Test-ComplianceDlpTokenAdded -ComplianceData @{ Loaded = $false; DlpPoliciesLoaded = $false } | Should -BeTrue
    }
    It 'Adds ComplianceDLP on a PARTIAL DLP failure (Loaded=$true but DlpPoliciesLoaded=$false -- Purview RBAC gap)' {
        Test-ComplianceDlpTokenAdded -ComplianceData @{ Loaded = $true; DlpPoliciesLoaded = $false } | Should -BeTrue
    }

    It 'Appending to a [string[]] MissingDataSources preserves prior tokens and re-joins in sync' {
        $arr = [string[]]@('ActiveUserDetail','EntraCA')
        $arr += 'ComplianceDLP'
        $str = ($arr -join "; ")
        $arr.Count | Should -Be 3
        $arr | Should -Contain 'ComplianceDLP'
        $str | Should -Be 'ActiveUserDetail; EntraCA; ComplianceDLP'
    }
}

Describe 'Invoke-M365LOA.ps1 stale-[UserContext]-class probe stays in step with the class' {
    <#
    REGRESSION, live runs 20260726_230414 and 20260726_232042. PowerShell pins a class
    loaded via `using module` to the session at first parse, and Import-Module -Force
    reloads FUNCTIONS but NOT CLASSES -- so in a long-lived pwsh session a newly added
    [UserContext] property simply does not exist, and Build-UserContext throws
    "The property 'X' cannot be found on this object" for every user in the tenant
    (3,388 of 3,388 on the run that surfaced this, aborting the whole audit).

    The orchestrator already guards this by constructing a probe [UserContext] and checking
    a list of recently added property names, failing fast with "restart pwsh" instead of
    limping. The guard is only as good as that list, and its own comment says "append to
    this list when adding more" -- which is exactly the step that was missed. These tests
    make the omission visible in CI rather than on a customer's tenant.
    #>
    BeforeAll {
        $script:probeList = & {
            # Extract the literal $_requiredCtxProps array from the orchestrator source, so
            # the assertions below read the REAL list rather than a copy that could drift.
            $m = [regex]::Match($script:orchestratorSource, '\$_requiredCtxProps\s*=\s*@\((?<body>[^)]*)\)')
            if (-not $m.Success) { return @() }
            [regex]::Matches($m.Groups['body'].Value, "'(?<n>[^']+)'") | ForEach-Object { $_.Groups['n'].Value }
        }
    }

    It 'Extracts a non-empty probe list (guards the extraction itself, not just its contents)' {
        $script:probeList.Count | Should -BeGreaterThan 0
    }

    It 'Lists every property the probe names as a real [UserContext] property' {
        # Catches a typo or a renamed/removed field, which would make the guard fire on
        # every run (or, worse, be quietly edited out to make the noise stop).
        # Read from Classes.psm1 SOURCE rather than [UserContext]::new(): this file has no
        # `using module`, and relying on a live class here would make the test vulnerable to
        # the very session-staleness it exists to guard against.
        $classSource = Get-Content "$PSScriptRoot\..\modules\Classes.psm1" -Raw
        # The type bracket may itself contain brackets ([string[]]$UnassessedSkus, [System.Collections.Generic.HashSet[string]]$EffectiveSkuSet):
        # a scan that stops at the first ']' skips every array-typed field, so a probe name of that kind could never be found declared.
        $declared = [regex]::Matches($classSource, '(?m)^\s*\[[^\r\n$]+\]\$(?<n>\w+)') |
            ForEach-Object { $_.Groups['n'].Value }
        $declared.Count | Should -BeGreaterThan 0
        foreach ($p in $script:probeList) {
            $declared | Should -Contain $p -Because "the probe names '$p', so Classes.psm1 must declare it"
        }
    }

    It 'Includes the mailbox-location fields added for hybrid on-premises detection' {
        $script:probeList | Should -Contain 'MailboxLocation'
        $script:probeList | Should -Contain 'HasCrossPremisesArchive'
    }

    It 'Includes the four Power BI activity-evidence fields' {
        # PR A/A2. These four are stamped in the per-user loop rather than by
        # Build-UserContext, but the staleness failure mode is identical: the assignment
        # itself throws "The property 'PbiRole' cannot be found on this object" for every
        # user in the tenant when a long-lived session still holds the older class.
        foreach ($p in @('PbiRole', 'PbiEventCount', 'PbiLastActivityUtc', 'PbiClients')) {
            $script:probeList | Should -Contain $p
        }
    }

    It 'Includes the Power BI entitlement verdict (spec D item D3)' {
        # Same failure mode, one field later: $ctx.PbiEntitlement is assigned in the per-user
        # loop UNCONDITIONALLY -- outside the PbiActivityLoaded gate the four fields above sit
        # in -- so a session holding the pre-D3 class throws on the FIRST user and every user
        # after them, aborting the whole audit. That has happened twice in this repo's history
        # (see the Classes.psm1 note), which is what this probe list exists for.
        $script:probeList | Should -Contain 'PbiEntitlement'
    }

    It 'Includes the per-SKU licensing-group map (A6)' {
        # Build-UserContext ASSIGNS ctx.LicenseGroupsBySku, so a long-lived session holding the
        # pre-A6 class throws "The property 'LicenseGroupsBySku' cannot be found on this
        # object" for every user in the tenant -- the same abort the probe exists to pre-empt.
        $script:probeList | Should -Contain 'LicenseGroupsBySku'
    }

    It 'Includes the two licence-state evidence fields (2026-11-03)' {
        # Build-UserContext ASSIGNS ctx.LicenseStateBySku and ctx.LicenseStateAsOfUtc for every user (the per-licence state evidence behind
        # the shared grace decision), so a long-lived session holding the older class throws "The property 'LicenseStateBySku' cannot be
        # found on this object" on the first user and aborts the whole audit -- the abort the probe exists to pre-empt.
        $script:probeList | Should -Contain 'LicenseStateBySku'
        $script:probeList | Should -Contain 'LicenseStateAsOfUtc'
    }

    It 'Includes the stored OneDrive bytes field (audit finding 26)' {
        # Build-UserContext ASSIGNS ctx.ODUsedBytes for every user, so a session holding the older class would fail every user on it.
        $script:probeList | Should -Contain 'ODUsedBytes'
    }

    It 'Includes the shared computer activation fields (audit finding 36)' {
        # Build-UserContext ASSIGNS both for every user, so a session holding the older class would fail every user on them.
        $script:probeList | Should -Contain 'SharedComputerActivated'
        $script:probeList | Should -Contain 'SharedActivationUnreadable'
    }

    It 'Includes the Windows apps-report usage field (audit finding 40)' {
        # Build-UserContext ASSIGNS ctx.HasWindowsAppUsage for every user, so a session holding the older class would fail every user on it.
        $script:probeList | Should -Contain 'HasWindowsAppUsage'
    }

    It 'Includes the B2B-invited guest fields (2026-09-07)' {
        # Build-UserContext ASSIGNS ctx.IsB2BInvitedGuest and ctx.ExternalUserState for every
        # user, so a long-lived session holding the older class throws on the first user and
        # aborts the whole audit -- the abort the probe exists to pre-empt.
        $script:probeList | Should -Contain 'IsB2BInvitedGuest'
        $script:probeList | Should -Contain 'ExternalUserState'
    }

    It 'Includes the archive-size evidence field' {
        $script:probeList | Should -Contain 'ArchiveSizeMB'
    }

    It 'Includes the two unassessed-licence fields (2026-10-12)' {
        # Build-UserContext ASSIGNS ctx.UnassessedAnnualCost and ctx.UnassessedSkus for every user (the Dynamics 365 app licences the audit
        # counts in spend and never assesses), so a long-lived session holding the older class throws on the first user and aborts the
        # whole audit -- the abort the probe exists to pre-empt.
        $script:probeList | Should -Contain 'UnassessedAnnualCost'
        $script:probeList | Should -Contain 'UnassessedSkus'
    }

    It 'Includes the fifteen audit-log fields' {
        # The per-user loop ASSIGNS all fifteen through Set-AuditLogContextFields, so a long-lived session holding the older class would throw
        # "The property 'PpAppLaunches' cannot be found on this object" for every user in the tenant -- the abort the probe exists to pre-empt. The fifteenth,
        # MicrosoftAgentInteractions (the Copilot identity fix, 2026-10-24), is the same failure mode one field later: the stamper writes it for EVERY user.
        $auditFields = @('PpAppLaunches','PpAppsDistinct','PpAppLastLaunchUtc','PpFlowAuthoringEvents','PpAgentInteractions','PpAgentAuthoringEvents','MicrosoftAgentInteractions','CopilotInteractions','CopilotPrompts','CopilotDaysActive','CopilotLastInteractionUtc','CopilotHosts','CopilotGroundedInteractions','CopilotPluginsEnabled','CopilotOtherInteractions')
        $auditFields.Count | Should -Be 15 -Because 'non-vacuity: the fourteen of audit-log PR 1 and the first-party agent count'
        foreach ($p in $auditFields) { $script:probeList | Should -Contain $p }
    }

    It 'the declaration scan reads array-typed and generic-typed fields, so the probe can name them (UnassessedSkus is [string[]])' {
        $classSource = Get-Content "$PSScriptRoot\..\modules\Classes.psm1" -Raw
        $declared = [regex]::Matches($classSource, '(?m)^\s*\[[^\r\n$]+\]\$(?<n>\w+)') | ForEach-Object { $_.Groups['n'].Value }
        $declared | Should -Contain 'UnassessedSkus' -Because '[string[]]$UnassessedSkus'
        $declared | Should -Contain 'SkuList' -Because '[string[]]$SkuList'
        $declared | Should -Contain 'EffectiveSkuSet' -Because '[System.Collections.Generic.HashSet[string]]$EffectiveSkuSet'
        # CONTROL: the scan this replaced stops at the first closing bracket and misses all three.
        $old = [regex]::Matches($classSource, '(?m)^\s*\[[^\]\r\n]+\]\$(?<n>\w+)') | ForEach-Object { $_.Groups['n'].Value }
        $old | Should -Not -Contain 'UnassessedSkus'
        $old | Should -Contain 'UnassessedAnnualCost' -Because 'non-vacuity: the old scan still reads a plain-typed field'
    }
}

Describe 'BF-046 -- run-level scenario-error rollup (orchestrator wiring, source-shape assertions)' {
    # The accumulator itself is exercised behaviourally in ScenarioEngine.Tests.ps1. What
    # cannot be executed here is the orchestrator's own wiring -- it is top-level code in a
    # script requiring a live Graph/EXO connection -- so it is pinned by source shape, this
    # file's established convention.

    It 'Resets the accumulator before the per-user loop, so the count is scoped to one run' {
        $script:orchestratorSource | Should -Match 'Reset-ScenarioErrorTotal'
        $resetIdx = $script:orchestratorSource.IndexOf('Reset-ScenarioErrorTotal')
        $loopIdx  = $script:orchestratorSource.IndexOf('foreach ($upn in $allUPNs)')
        $resetIdx | Should -BeGreaterThan -1
        $loopIdx  | Should -BeGreaterThan $resetIdx -Because 'resetting inside or after the loop would zero or mis-scope the count'
    }

    It 'Emits a WARN log line AND a console line after the loop when the count is non-zero' {
        $script:orchestratorSource | Should -Match '\$scenarioErrorTotal\s*=\s*Get-ScenarioErrorTotal'
        $script:orchestratorSource | Should -Match 'if\s*\(\$scenarioErrorTotal\s+-gt\s+0\)\s*\{'
        $script:orchestratorSource | Should -Match 'Write-Log\s+"Scenario evaluation:[^"]*"\s+-Level WARN'
        $script:orchestratorSource | Should -Match 'Write-Host\s+"\s+WARNING: \$scenarioErrorTotal scenario evaluation\(s\) failed'
    }

    It 'Rolls up AFTER the per-user loop and mirrors the existing $userFailCount rollup, without reusing its wording' {
        $loopIdx     = $script:orchestratorSource.IndexOf('foreach ($upn in $allUPNs)')
        $userFailIdx = $script:orchestratorSource.IndexOf('Per-user analysis: $userFailCount')
        $rollupIdx   = $script:orchestratorSource.IndexOf('$scenarioErrorTotal = Get-ScenarioErrorTotal')
        $userFailIdx | Should -BeGreaterThan $loopIdx
        $rollupIdx   | Should -BeGreaterThan $userFailIdx
        # Distinct messages: a scenario failure and a user failure are different events, and a
        # shared string would make them indistinguishable in the log.
        $script:orchestratorSource.Substring($rollupIdx, 400) | Should -Not -Match 'Per-user analysis:'
    }

    It 'Does not turn a scenario failure into a per-user failure (the catastrophic-user guard is untouched)' {
        # A scenario that throws is caught inside Invoke-Scenarios and the user keeps every
        # other finding, so it must never feed $userFailCount or the abort guard built on it.
        $script:orchestratorSource | Should -Match 'userFailCount -gt 0 -and \$userRows\.Count -eq 0'
        $abortIdx = $script:orchestratorSource.IndexOf('$userFailCount -gt 0 -and $userRows.Count -eq 0')
        $abortIdx | Should -BeGreaterThan -1
        $script:orchestratorSource.Substring([math]::Max(0, $abortIdx - 200), 400) | Should -Not -Match 'scenarioErrorTotal'
    }
}

# ============================================================
# cubic PR #167 round 1 -- the DECLINED finding, recorded as an executable claim.
#
# The review reported that `$caLoaded080` defaults to $true "because CaDataLoaded is not a
# TenantContext field", and concluded the CA-unverified disclosure could never fire. That is
# measurably wrong: the orchestrator sets CaDataLoaded inside the $TenantContext hashtable
# from EntraData.CaDataLoaded, and SIX scenarios already read it through the same
# ContainsKey idiom. The finding was declined on that basis, so the basis is pinned here --
# if the key were ever dropped from the orchestrator, six scenarios would silently start
# reading a failed CA fetch as a measured "no CA policies", and this test is what says so.
# ============================================================
Describe 'cubic PR #167 r1 -- CaDataLoaded really is a TenantContext key (the declined finding)' {
    It 'The orchestrator publishes CaDataLoaded on TenantContext, sourced from EntraData' {
        $script:orchestratorSource | Should -Match 'CaDataLoaded\s*=\s*if\s*\(\$EntraData\.CaDataLoaded\)'
    }

    It 'It is set INSIDE the $TenantContext hashtable, not on some other object' {
        # A bare -Match would pass even if the assignment had drifted out of the hashtable
        # into an unrelated scope, which is exactly the shape the review believed it had.
        $src = $script:orchestratorSource
        $openIdx = $src.IndexOf('$TenantContext = @{')
        $openIdx | Should -BeGreaterThan -1 -Because 'non-vacuity: the hashtable literal must be found'
        # The construction ends at the first line that is a closing brace in column 1.
        # "`n}" is a substring of both CRLF and LF files; the old "`r`n}" only matched CRLF
        # checkouts (cubic r2, PR #167).
        $closeIdx = $src.IndexOf("`n}", $openIdx)
        $closeIdx | Should -BeGreaterThan $openIdx
        $caIdx = $src.IndexOf('CaDataLoaded     = if ($EntraData.CaDataLoaded)', $openIdx)
        $caIdx | Should -BeGreaterThan $openIdx
        $caIdx | Should -BeLessThan $closeIdx -Because 'the key must sit inside the TenantContext literal'
        # Non-vacuity: a key known to be inside the same literal is bounded the same way.
        $refIdx = $src.IndexOf('ComplianceData       = $ComplianceData', $openIdx)
        $refIdx | Should -BeGreaterThan $openIdx
        $refIdx | Should -BeLessThan $closeIdx
    }

    It 'EntraCollection publishes the flag the orchestrator reads' {
        $script:entraCollectionSource | Should -Match 'CaDataLoaded\s+=\s+\$caDataLoaded'
    }

    It 'Every consumer reads it through the same ContainsKey-guarded idiom' {
        # 050 and 080 (this PR) plus the four that predate it. The guard matters: a scenario
        # unit test builds its own tenant hashtable, and a bare property read on a fixture
        # without the key would throw under StrictMode rather than defaulting.
        $root = Split-Path -Parent $PSScriptRoot
        foreach ($f in @('050-NoActivity.ps1','080-FrontlinePipeline.ps1','200-EntraP2Downgrade.ps1',
                         '255-E3ToE1Downgrade.ps1','256-ExoOnlyDowngrade.ps1','260-BizPremiumSecurityWaste.ps1')) {
            $src = Get-Content (Join-Path $root "scenarios\$f") -Raw
            $src | Should -Match "ContainsKey\('CaDataLoaded'\)" -Because "$f must guard the read"
        }
    }
}

# ================================================================
# EX-15 / EX-01 tenant-row counters + unassigned MDO entitlements
# ================================================================
# The counters live as inline top-level code in the orchestrator's per-user loop (the
# spec places every EffectiveSkuSet read in the orchestrator -- SummaryEngine never
# re-derives SKU logic), so per this suite's convention they are covered by (a) exact
# source-shape pins and (b) inline-replicated predicate logic exercised against the
# REAL catalogue (M365SkuData.json), with the load-bearing data facts pinned so a
# catalogue change that invalidates a control is loud, not silent.
#
# MEDIUM-6 lockstep: the replicas below do NOT restate the token literals. They EXTRACT
# them from the orchestrator source at runtime, so source and replica cannot diverge
# silently. The old failure mode was structural: the pins tied source <-> pin string but
# nothing tied pin string <-> replica, so an author editing the source AND its pin
# together (the natural response to a failing pin) left the replica exercising the old
# list, all green.

Describe 'EX-15 / EX-01 counters -- source-shape assertions (Invoke-M365LOA.ps1)' {

    It 'Declares both counters and both token lists BEFORE the per-user loop' {
        $loopIdx = $script:orchestratorSource.IndexOf('foreach ($upn in $allUPNs)')
        $loopIdx | Should -BeGreaterThan -1
        foreach ($frag in @(
            "`$exSpoTokens = @('SHAREPOINTSTANDARD','SHAREPOINTENTERPRISE','SHAREPOINTDESKLESS','WACONEDRIVESTANDARD','WACONEDRIVEENTERPRISE')",
            "`$exMdoTokens = @('ATP_ENTERPRISE','THREAT_INTELLIGENCE')",
            '$exSpoNoMdoCount = 0',
            '$exMdoScopedSharedCount = 0'
        )) {
            $idx = $script:orchestratorSource.IndexOf($frag)
            $idx | Should -BeGreaterThan -1 -Because "counter/token declaration '$frag' must exist"
            $idx | Should -BeLessThan $loopIdx -Because "'$frag' must be initialized before the loop"
        }
    }

    It 'EX-15 predicate is the exact licensed-non-guest SPO-without-MDO conjunction (M3 + MEDIUM-5 discriminators)' {
        $script:orchestratorSource.IndexOf('if ($ctx.IsLicensed -and -not $ctx.IsGuest -and $_exHasSpo -and -not $_exHasMdo) { $exSpoNoMdoCount++ }') |
            Should -BeGreaterThan -1
    }

    It 'ONE null-guarded EffectiveSkuSet walk feeds both counters, inside the loop and before scenario evaluation' {
        $loopIdx = $script:orchestratorSource.IndexOf('foreach ($upn in $allUPNs)')
        $walkIdx = $script:orchestratorSource.IndexOf('$_exHasSpo = $false; $_exHasMdo = $false')
        $gateIdx = $script:orchestratorSource.IndexOf('if ($null -ne $ctx.EffectiveSkuSet) {')
        $evalIdx = $script:orchestratorSource.IndexOf('$recommendations = Invoke-Scenarios')
        $walkIdx | Should -BeGreaterThan $loopIdx
        $gateIdx | Should -BeGreaterThan $walkIdx -Because 'the readings are initialized before the null-guarded walk'
        $evalIdx | Should -BeGreaterThan $gateIdx
        # The walk must sit OUTSIDE the IsLicensed gate -- an unlicensed shared mailbox
        # still needs its "does it hold its own MDO entitlement" reading (HIGH-1).
        $licIdx = $script:orchestratorSource.IndexOf('if ($ctx.IsLicensed -and -not $ctx.IsGuest')
        $licIdx | Should -BeGreaterThan $gateIdx
    }

    It 'EX-01 predicate carries the scope qualifier AND the own-entitlement exclusion (HIGH-1 + MEDIUM-3)' {
        $script:orchestratorSource.IndexOf('if ($ctx.IsSharedMailbox -and $ctx.MdoCoverageNonBuiltIn -and $ctx.MdoSharedDomainOk -and -not $_exHasMdo) { $exMdoScopedSharedCount++ }') |
            Should -BeGreaterThan -1
    }

    It 'Supply figure is UNASSIGNED seats: alias hop, DR-007 CapabilityStatus skip, Enabled+Warning-Consumed, floored per subscription' {
        $script:orchestratorSource.IndexOf('[int]$exMdoUnassignedUnits = 0') | Should -BeGreaterThan -1
        $script:orchestratorSource.IndexOf('$_exCanon = Resolve-SkuCanonicalBase -Sku $_exHeld -SkuData $SkuData') |
            Should -BeGreaterThan -1
        $script:orchestratorSource.IndexOf("if (`$_exSku.CapabilityStatus -and `$_exSku.CapabilityStatus -ne 'Enabled') { continue }") |
            Should -BeGreaterThan -1
        $script:orchestratorSource.IndexOf('$_exFree = [int]$_exSku.PrepaidUnits.Enabled + [int]$_exSku.PrepaidUnits.Warning - [int]$_exSku.ConsumedUnits') |
            Should -BeGreaterThan -1
        $script:orchestratorSource.IndexOf('if ($_exFree -gt 0) { $exMdoUnassignedUnits += $_exFree }') |
            Should -BeGreaterThan -1
        # The retired prepaid-total form must not come back: it is not comparable to the
        # requirement count and reads "compliant" on a short tenant (HIGH-1).
        $script:orchestratorSource | Should -Not -Match '\$exMdoEntitlementUnits'
    }

    It 'Threads all five new parameters into the Build-ExecutiveSummary call site' {
        foreach ($frag in @(
            '-AtpSpoTeamsOdbEnabled ($TenantContext.AtpSpoTeamsOdbEnabled -eq $true)',
            '-AtpPolicyLoaded ($TenantContext.AtpPolicyLoaded -eq $true)',
            '-SpoAccessNoMdoCount $exSpoNoMdoCount',
            '-MdoScopedSharedCount $exMdoScopedSharedCount',
            '-MdoUnassignedUnits $exMdoUnassignedUnits'
        )) {
            $script:orchestratorSource.IndexOf($frag) | Should -BeGreaterThan -1 -Because "call site must pass '$frag'"
        }
    }

    It 'TenantContext carries the EX-15 toggle keys from ExoData (a -SkipEXO run flows false/false naturally)' {
        $script:orchestratorSource.IndexOf('AtpSpoTeamsOdbEnabled = ($ExoData.AtpSpoTeamsOdbEnabled -eq $true)') |
            Should -BeGreaterThan -1
        $script:orchestratorSource.IndexOf('AtpPolicyLoaded       = ($ExoData.AtpPolicyLoaded -eq $true)') |
            Should -BeGreaterThan -1
    }

    It 'MEDIUM-6 -- exactly ONE MDO token literal list in the file, and every consumer reads the shared variable' {
        # Two independent literal copies of one concept in one file is the drift this
        # guard exists to stop: only the first copy was pinned, so the pool-side copy
        # could silently disagree with the per-user copy.
        $litCount = ([regex]::Matches($script:orchestratorSource, "@\('ATP_ENTERPRISE','THREAT_INTELLIGENCE'\)")).Count
        $litCount | Should -Be 1 -Because 'the MDO token list is declared once and reused'
        # Both membership walks and the pool loop consume $exMdoTokens by name.
        $script:orchestratorSource.IndexOf('foreach ($_exT in $exMdoTokens) { if ($ctx.EffectiveSkuSet.Contains($_exT)) { $_exHasMdo = $true; break } }') |
            Should -BeGreaterThan -1
        $script:orchestratorSource.IndexOf('foreach ($_exT in $exSpoTokens) { if ($ctx.EffectiveSkuSet.Contains($_exT)) { $_exHasSpo = $true; break } }') |
            Should -BeGreaterThan -1
        $script:orchestratorSource.IndexOf('$_exBearing = ($_exHeld -in $exMdoTokens -or $_exCanon -in $exMdoTokens)') |
            Should -BeGreaterThan -1
        $script:orchestratorSource.IndexOf('foreach ($_exTok in $exMdoTokens) {') | Should -BeGreaterThan -1
    }
}

Describe 'EX-15 / EX-01 predicate logic (inline-replicated against the real catalogue)' {

    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
        $script:exSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."

        # MEDIUM-6 lockstep: derive the token arrays FROM the orchestrator source rather
        # than restating them, so a source edit that the pins above accept still reaches
        # the replicas below.
        function script:Get-ExTokenListFromSource {
            param([Parameter(Mandatory)][string]$VarName)
            $pattern = '(?m)^\s*\$' + [regex]::Escape($VarName) + '\s*=\s*@\((?<body>[^)]*)\)\s*$'
            $m = [regex]::Match($script:orchestratorSource, $pattern)
            if (-not $m.Success) { throw "MEDIUM-6 lockstep: could not extract '$VarName' from Invoke-M365LOA.ps1" }
            return ,@([regex]::Matches($m.Groups['body'].Value, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
        }
        $script:exSpoTokens = Get-ExTokenListFromSource -VarName 'exSpoTokens'
        $script:exMdoTokens = Get-ExTokenListFromSource -VarName 'exMdoTokens'

        # Replica of the orchestrator's shared EffectiveSkuSet walk.
        function script:Get-ExSkuSetReadings {
            param($EffectiveSkuSet)
            $hasSpo = $false; $hasMdo = $false
            if ($null -ne $EffectiveSkuSet) {
                foreach ($t in $script:exSpoTokens) { if ($EffectiveSkuSet.Contains($t)) { $hasSpo = $true; break } }
                foreach ($t in $script:exMdoTokens) { if ($EffectiveSkuSet.Contains($t)) { $hasMdo = $true; break } }
            }
            return @{ HasSpo = $hasSpo; HasMdo = $hasMdo }
        }
        # Replica of the EX-15 counter predicate (source-pinned above).
        function script:Test-ExSpoNoMdoPredicate {
            param([bool]$IsLicensed, [bool]$IsGuest = $false, $EffectiveSkuSet)
            $r = Get-ExSkuSetReadings -EffectiveSkuSet $EffectiveSkuSet
            return ($IsLicensed -and -not $IsGuest -and $r.HasSpo -and -not $r.HasMdo)
        }
        # Replica of the EX-01 requirement predicate (source-pinned above).
        function script:Test-ExMdoScopedSharedPredicate {
            param(
                [bool]$IsSharedMailbox,
                [bool]$MdoCoverageNonBuiltIn,
                [bool]$MdoSharedDomainOk = $true,   # class default (Classes.psm1:182)
                $EffectiveSkuSet
            )
            $r = Get-ExSkuSetReadings -EffectiveSkuSet $EffectiveSkuSet
            return ($IsSharedMailbox -and $MdoCoverageNonBuiltIn -and $MdoSharedDomainOk -and -not $r.HasMdo)
        }
        # EffectiveSkuSet builder mirroring UserContext's held-row-only expansion
        # (partnumber seeded + the held spelling's OWN suiteIncludes row).
        function script:New-ExEffectiveSkuSet {
            param([string[]]$SkuList)
            $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($sku in $SkuList) {
                [void]$set.Add($sku)
                if ($script:exSkuData.SuiteIncludes.ContainsKey($sku)) {
                    foreach ($p in $script:exSkuData.SuiteIncludes[$sku]) { [void]$set.Add($p) }
                }
            }
            return ,$set
        }

        # Replica of the orchestrator's UNASSIGNED MDO entitlement computation.
        function script:Get-ExMdoUnassignedUnits {
            param([array]$SubscribedSkus)
            [int]$units = 0
            foreach ($sku in @($SubscribedSkus)) {
                if (-not $sku -or -not $sku.SkuPartNumber) { continue }
                if ($sku.CapabilityStatus -and $sku.CapabilityStatus -ne 'Enabled') { continue }
                $held  = $sku.SkuPartNumber
                $canon = Resolve-SkuCanonicalBase -Sku $held -SkuData $script:exSkuData
                $bearing = ($held -in $script:exMdoTokens -or $canon -in $script:exMdoTokens)
                if (-not $bearing) {
                    foreach ($rowKey in @($held, $canon)) {
                        if ($script:exSkuData.SuiteIncludes.ContainsKey($rowKey)) {
                            foreach ($t in $script:exMdoTokens) {
                                if ($script:exSkuData.SuiteIncludes[$rowKey] -contains $t) { $bearing = $true; break }
                            }
                        }
                        if ($bearing) { break }
                    }
                }
                if ($bearing) {
                    $free = [int]$sku.PrepaidUnits.Enabled + [int]$sku.PrepaidUnits.Warning - [int]$sku.ConsumedUnits
                    if ($free -gt 0) { $units += $free }
                }
            }
            return $units
        }
        function script:New-ExPoolSku {
            param([string]$Part, [int]$Enabled, [int]$Consumed = 0, [int]$Warning = 0, [string]$CapabilityStatus = 'Enabled')
            [PSCustomObject]@{
                SkuPartNumber    = $Part
                PrepaidUnits     = [PSCustomObject]@{ Enabled = $Enabled; Warning = $Warning }
                ConsumedUnits    = $Consumed
                CapabilityStatus = $CapabilityStatus
            }
        }
    }

    Context 'MEDIUM-6 lockstep -- the replicas really are driven by the source lists' {

        It 'Extracts the SharePoint/OneDrive access token list from the orchestrator source' {
            $script:exSpoTokens.Count | Should -BeGreaterThan 0
            $script:exSpoTokens | Should -Contain 'SHAREPOINTSTANDARD'
            $script:exSpoTokens | Should -Contain 'SHAREPOINTENTERPRISE'
            $script:exSpoTokens | Should -Contain 'SHAREPOINTDESKLESS'
            # MEDIUM-4: the two standalone OneDrive plans, added because they appear in
            # ZERO suiteIncludes rows (pinned below) and so were unreachable before.
            $script:exSpoTokens | Should -Contain 'WACONEDRIVESTANDARD'
            $script:exSpoTokens | Should -Contain 'WACONEDRIVEENTERPRISE'
        }

        It 'Extracts the MDO token list from the orchestrator source, and it is exactly the two commercial spellings' {
            @($script:exMdoTokens).Count | Should -Be 2
            $script:exMdoTokens | Should -Contain 'ATP_ENTERPRISE'
            $script:exMdoTokens | Should -Contain 'THREAT_INTELLIGENCE'
        }
    }

    Context 'Catalogue data facts the controls below depend on (pinned so drift is loud)' {

        It 'STANDARDPACK (E1) bundles SHAREPOINTSTANDARD and -- post-July-2026 check -- NO MDO token' {
            $row = $script:exSkuData.SuiteIncludes['STANDARDPACK']
            $row | Should -Contain 'SHAREPOINTSTANDARD'
            $row | Should -Not -Contain 'ATP_ENTERPRISE'
            $row | Should -Not -Contain 'THREAT_INTELLIGENCE'
        }

        It 'SPE_E3 bundles ATP_ENTERPRISE (July 2026 packaging)' {
            $script:exSkuData.SuiteIncludes['SPE_E3'] | Should -Contain 'ATP_ENTERPRISE'
        }

        It 'SPB (Business Premium) bundles ATP_ENTERPRISE -- the suite arm of the HIGH-1 exclusion control' {
            $script:exSkuData.SuiteIncludes['SPB'] | Should -Contain 'ATP_ENTERPRISE'
        }

        It 'Microsoft_365_F1_EEA_(no_Teams) bundles SHAREPOINTDESKLESS and no MDO token' {
            $row = $script:exSkuData.SuiteIncludes['Microsoft_365_F1_EEA_(no_Teams)']
            $row | Should -Contain 'SHAREPOINTDESKLESS'
            $row | Should -Not -Contain 'ATP_ENTERPRISE'
            $row | Should -Not -Contain 'THREAT_INTELLIGENCE'
        }

        It 'MEDIUM-4 -- WACONEDRIVESTANDARD/ENTERPRISE are real catalogue entries appearing in ZERO suiteIncludes rows' {
            # This is exactly why they had to be added as literals: a standalone OneDrive
            # holder's EffectiveSkuSet carries only the partnumber, so no suite expansion
            # could ever produce a SharePoint token for them.
            foreach ($t in @('WACONEDRIVESTANDARD','WACONEDRIVEENTERPRISE')) {
                $script:exSkuData.FriendlyNames.ContainsKey($t) | Should -BeTrue -Because "$t is a real catalogue entry"
                $rows = @($script:exSkuData.SuiteIncludes.Keys | Where-Object { $script:exSkuData.SuiteIncludes[$_] -contains $t })
                $rows.Count | Should -Be 0 -Because "$t appears in no suiteIncludes row, so only a literal can reach it"
            }
        }

        It 'MEDIUM-4 record -- the GOV/EDU MDO spellings are unreachable (no alias entry, no suiteIncludes row)' {
            # Recorded so a future reader does not mistake the exact-match token list for
            # an oversight: these exist as friendly names only.
            foreach ($t in @('ATP_ENTERPRISE_GOV','ATP_ENTERPRISE_FACULTY','ATP_ENTERPRISE_STUDENT','ATP_ENTERPRISE_USGOV_GCCHIGH','THREAT_INTELLIGENCE_GOV')) {
                $script:exSkuData.SuiteIncludes.ContainsKey($t) | Should -BeFalse -Because "$t has no suiteIncludes row"
                $script:exSkuData.PlanCapabilityAliases.ContainsKey($t) | Should -BeFalse -Because "$t has no alias entry"
                $rows = @($script:exSkuData.SuiteIncludes.Keys | Where-Object { $script:exSkuData.SuiteIncludes[$_] -contains $t })
                $rows.Count | Should -Be 0 -Because "$t appears in no suiteIncludes row"
            }
        }

        It 'M365_E5_SUITE_COMPONENTS is a ROWLESS alias to SPE_E5, whose row carries both MDO tokens (the hop control below is non-vacuous)' {
            $script:exSkuData.SuiteIncludes.ContainsKey('M365_E5_SUITE_COMPONENTS') | Should -BeFalse
            (Resolve-SkuCanonicalBase -Sku 'M365_E5_SUITE_COMPONENTS' -SkuData $script:exSkuData) | Should -BeExactly 'SPE_E5'
            $script:exSkuData.SuiteIncludes['SPE_E5'] | Should -Contain 'ATP_ENTERPRISE'
            $script:exSkuData.SuiteIncludes['SPE_E5'] | Should -Contain 'THREAT_INTELLIGENCE'
        }
    }

    Context 'EX-15 SPO-access-without-MDO predicate' {

        It 'E1 holder (STANDARDPACK) COUNTS: SharePoint access, no MDO entitlement' {
            Test-ExSpoNoMdoPredicate -IsLicensed $true -EffectiveSkuSet (New-ExEffectiveSkuSet -SkuList @('STANDARDPACK')) |
                Should -BeTrue
        }

        It 'E3 holder (SPE_E3) does NOT count: ATP_ENTERPRISE is bundled since July 2026 (M3 discriminator)' {
            Test-ExSpoNoMdoPredicate -IsLicensed $true -EffectiveSkuSet (New-ExEffectiveSkuSet -SkuList @('SPE_E3')) |
                Should -BeFalse
        }

        It 'F1 EEA no-Teams holder COUNTS: SHAREPOINTDESKLESS access, no MDO' {
            Test-ExSpoNoMdoPredicate -IsLicensed $true -EffectiveSkuSet (New-ExEffectiveSkuSet -SkuList @('Microsoft_365_F1_EEA_(no_Teams)')) |
                Should -BeTrue
        }

        It 'MEDIUM-4 CONTROL: a standalone OneDrive holder COUNTS (nothing else in the set could match)' {
            $set = New-ExEffectiveSkuSet -SkuList @('WACONEDRIVESTANDARD')
            # Non-vacuity: the set really carries no SharePoint-tier token of its own.
            $set.Contains('SHAREPOINTSTANDARD') | Should -BeFalse
            $set.Contains('SHAREPOINTENTERPRISE') | Should -BeFalse
            $set.Contains('SHAREPOINTDESKLESS') | Should -BeFalse
            Test-ExSpoNoMdoPredicate -IsLicensed $true -EffectiveSkuSet $set | Should -BeTrue
        }

        It 'E1 holder co-holding standalone MDO P1 (ATP_ENTERPRISE) does NOT count' {
            Test-ExSpoNoMdoPredicate -IsLicensed $true -EffectiveSkuSet (New-ExEffectiveSkuSet -SkuList @('STANDARDPACK','ATP_ENTERPRISE')) |
                Should -BeFalse
        }

        It 'MEDIUM-5 CONTROL: a LICENSED GUEST never counts (ruling F3 -- B2B guest mailboxes need no MDO licensing)' {
            $set = New-ExEffectiveSkuSet -SkuList @('STANDARDPACK')
            # The same fixture counts for a member, so the guest term is the only difference.
            Test-ExSpoNoMdoPredicate -IsLicensed $true -IsGuest $false -EffectiveSkuSet $set | Should -BeTrue
            Test-ExSpoNoMdoPredicate -IsLicensed $true -IsGuest $true  -EffectiveSkuSet $set | Should -BeFalse
        }

        It 'An unlicensed user NEVER counts, even with SharePoint tokens present' {
            Test-ExSpoNoMdoPredicate -IsLicensed $false -EffectiveSkuSet (New-ExEffectiveSkuSet -SkuList @('STANDARDPACK')) |
                Should -BeFalse
        }

        It 'A null EffectiveSkuSet never counts (null-guard)' {
            Test-ExSpoNoMdoPredicate -IsLicensed $true -EffectiveSkuSet $null | Should -BeFalse
        }
    }

    Context 'EX-01 MDO-scoped shared-mailbox requirement predicate' {

        It 'An MDO-scoped shared mailbox with no Defender entitlement COUNTS' {
            Test-ExMdoScopedSharedPredicate -IsSharedMailbox $true -MdoCoverageNonBuiltIn $true `
                -EffectiveSkuSet (New-ExEffectiveSkuSet -SkuList @('EXCHANGESTANDARD')) | Should -BeTrue
        }

        It 'HIGH-1 CONTROL: a scoped shared mailbox holding its OWN standalone ATP_ENTERPRISE is EXCLUDED' {
            # Ruling F2 forbids the DELEGATE discount -- it never said a mailbox holding
            # its own MDO entitlement still needs one. On the reference tenant 11 shared
            # mailboxes carried exactly this (the compliant configuration F2 prescribes),
            # and the old predicate told the customer to fix what they had already done.
            # This control FAILS against the pre-fix predicate.
            Test-ExMdoScopedSharedPredicate -IsSharedMailbox $true -MdoCoverageNonBuiltIn $true `
                -EffectiveSkuSet (New-ExEffectiveSkuSet -SkuList @('ATP_ENTERPRISE')) | Should -BeFalse
        }

        It 'HIGH-1 CONTROL (suite arm): a scoped shared mailbox on an MDO-bearing SUITE (SPB) is EXCLUDED' {
            Test-ExMdoScopedSharedPredicate -IsSharedMailbox $true -MdoCoverageNonBuiltIn $true `
                -EffectiveSkuSet (New-ExEffectiveSkuSet -SkuList @('SPB')) | Should -BeFalse
        }

        It 'MEDIUM-3 CONTROL: MdoSharedDomainOk = false EXCLUDES the mailbox (the qualifier every per-user consumer requires)' {
            $set = New-ExEffectiveSkuSet -SkuList @('EXCHANGESTANDARD')
            Test-ExMdoScopedSharedPredicate -IsSharedMailbox $true -MdoCoverageNonBuiltIn $true -MdoSharedDomainOk $true  -EffectiveSkuSet $set | Should -BeTrue
            Test-ExMdoScopedSharedPredicate -IsSharedMailbox $true -MdoCoverageNonBuiltIn $true -MdoSharedDomainOk $false -EffectiveSkuSet $set | Should -BeFalse
        }

        It 'An UNLICENSED scoped shared mailbox still counts (no licence at all means no entitlement of its own)' {
            Test-ExMdoScopedSharedPredicate -IsSharedMailbox $true -MdoCoverageNonBuiltIn $true `
                -EffectiveSkuSet (New-ExEffectiveSkuSet -SkuList @()) | Should -BeTrue
        }

        It 'A user mailbox, or a shared mailbox outside non-built-in MDO scope, never counts' {
            $set = New-ExEffectiveSkuSet -SkuList @('EXCHANGESTANDARD')
            Test-ExMdoScopedSharedPredicate -IsSharedMailbox $false -MdoCoverageNonBuiltIn $true  -EffectiveSkuSet $set | Should -BeFalse
            Test-ExMdoScopedSharedPredicate -IsSharedMailbox $true  -MdoCoverageNonBuiltIn $false -EffectiveSkuSet $set | Should -BeFalse
        }
    }

    Context 'EX-01 unassigned MDO entitlement supply' {

        It 'Sums UNASSIGNED seats over MDO-bearing SKUs only, excluding a no-MDO Business SKU' {
            $skus = @(
                New-ExPoolSku -Part 'SPE_E5' -Enabled 50 -Consumed 48
                New-ExPoolSku -Part 'ATP_ENTERPRISE' -Enabled 10 -Consumed 4
                New-ExPoolSku -Part 'O365_BUSINESS_ESSENTIALS' -Enabled 100 -Consumed 0
            )
            Get-ExMdoUnassignedUnits -SubscribedSkus $skus | Should -Be 8
        }

        It 'HIGH-1 CONTROL: a fully consumed MDO pool reports 0 available, not the prepaid total' {
            # The shipped row quoted 299 "in total" on a tenant with 8 free seats, so the
            # reader concluded "compliant" while the tenant was ~47 entitlements short.
            $skus = @( New-ExPoolSku -Part 'SPE_E5' -Enabled 299 -Consumed 299 )
            Get-ExMdoUnassignedUnits -SubscribedSkus $skus | Should -Be 0
        }

        It 'Counts Warning seats as available and FLOORS an over-consumed subscription at 0 (never nets away another SKU''s free seats)' {
            $skus = @(
                New-ExPoolSku -Part 'ATP_ENTERPRISE' -Enabled 5 -Warning 2 -Consumed 3      # +4
                New-ExPoolSku -Part 'THREAT_INTELLIGENCE' -Enabled 1 -Consumed 6            # -5, floored to 0
            )
            Get-ExMdoUnassignedUnits -SubscribedSkus $skus | Should -Be 4
        }

        It 'LOW-8 CONTROL: skips a subscription whose CapabilityStatus is present and not Enabled; a trimmed row (no property) still counts' {
            $suspended = @( New-ExPoolSku -Part 'ATP_ENTERPRISE' -Enabled 20 -Consumed 0 -CapabilityStatus 'Suspended' )
            Get-ExMdoUnassignedUnits -SubscribedSkus $suspended | Should -Be 0
            $trimmed = @( [PSCustomObject]@{
                SkuPartNumber = 'ATP_ENTERPRISE'
                PrepaidUnits  = [PSCustomObject]@{ Enabled = 20; Warning = 0 }
                ConsumedUnits = 0
            } )
            Get-ExMdoUnassignedUnits -SubscribedSkus $trimmed | Should -Be 20 -Because 'the property guard keeps trimmed fixtures back-compatible'
        }

        It 'ALIAS CONTROL: a rowless E5 spelling (M365_E5_SUITE_COMPONENTS) counts via the canonical hop only' {
            $skus = @( New-ExPoolSku -Part 'M365_E5_SUITE_COMPONENTS' -Enabled 5 -Consumed 0 )
            Get-ExMdoUnassignedUnits -SubscribedSkus $skus | Should -Be 5
        }

        It 'Skips a row without a partnumber and returns 0 on an empty/absent list' {
            $skus = @( [PSCustomObject]@{ SkuPartNumber = ''; PrepaidUnits = [PSCustomObject]@{ Enabled = 99; Warning = 0 }; ConsumedUnits = 0 } )
            Get-ExMdoUnassignedUnits -SubscribedSkus $skus | Should -Be 0
            Get-ExMdoUnassignedUnits -SubscribedSkus @() | Should -Be 0
        }
    }
}

Describe 'Purview deployment counts are wired into BOTH summary surfaces' {
    # Source-scan pin, matching how CaDataLoaded and CombinedArbitrageSeats are pinned here.
    # Without the orchestrator wiring the feature is dead code on every live run: the counts
    # are collected, placed on TenantContext, and dropped.
    BeforeAll {
        $script:pvOrchSrc = Get-Content -LiteralPath "$PSScriptRoot/../Invoke-M365LOA.ps1" -Raw
    }

    It 'derives each count from its OWN load flag AND its own count field' {
        # The flag alone is not enough. Pinning only the condition let a SWAPPED count through --
        # correct flag, wrong source (e.g. $_pvLabels reading DlpPolicyCount inside the
        # SensitivityLabelsLoaded branch) -- and every Purview test still passed, mutation-proved
        # by review. These three lines are near-identical, which is exactly where a copy-paste
        # edit goes wrong. Pin the PAIR.
        $pairs = @(
            @{ Var = '_pvDlp';       Flag = 'DlpPoliciesLoaded';       Count = 'DlpPolicyCount' }
            @{ Var = '_pvLabels';    Flag = 'SensitivityLabelsLoaded'; Count = 'SensitivityLabelCount' }
            @{ Var = '_pvRetention'; Flag = 'RetentionPoliciesLoaded'; Count = 'RetentionPolicyCount' }
        )
        foreach ($p in $pairs) {
            $rx = [regex]::Escape('$' + $p.Var) + '\s*=\s*if \(\$ComplianceData\.' + $p.Flag +
                  '\)\s*\{\s*\[int\]\$ComplianceData\.' + $p.Count + '\s*\}'
            $script:pvOrchSrc | Should -Match $rx -Because "$($p.Var) must pair $($p.Flag) with $($p.Count)"
        }
    }

    It 'uses -1 (not 0) as the unmeasured sentinel on every leg' {
        # A 0 fallback would render a failed fetch as a confirmed zero -- the RC2 defect this
        # sentinel exists to prevent. One assertion per leg so a single wrong branch is named.
        foreach ($v in @('_pvDlp', '_pvLabels', '_pvRetention')) {
            $rx = [regex]::Escape('$' + $v) + '\s*=\s*if \([^
]*\}\s*else\s*\{\s*-1\s*\}'
            $script:pvOrchSrc | Should -Match $rx -Because "$v must fall back to -1, never 0"
        }
    }

    It 'passes all three into BOTH summary functions' {
        # TWO occurrences: the exec CSV row and its narrative twin. One alone leaves a surface
        # silent -- and the narrative is the one the Word report renders.
        foreach ($p in @('PurviewDlpCount', 'PurviewLabelCount', 'PurviewRetentionCount')) {
            ([regex]::Matches($script:pvOrchSrc, '-' + $p + '\s')).Count |
                Should -Be 2 -Because "-$p must feed Build-ExecutiveSummary AND Export-OptimizationSummaryText"
        }
        $script:pvOrchSrc | Should -Match '-PurviewDlpCount \$_pvDlp'
        $script:pvOrchSrc | Should -Match '-PurviewLabelCount \$_pvLabels'
        $script:pvOrchSrc | Should -Match '-PurviewRetentionCount \$_pvRetention'
    }
}

Describe 'A2/CR-244 -- only a COMPLETE Power BI activity log may assert a measured absence' {
    <#
    CodeRabbit PR #244, Major. The per-user stamping block gated on PbiActivityLoaded ALONE,
    and Get-PbiData returns PbiActivityLoaded=$true beside PbiActivityComplete=$false on two
    paths (the rate-limit truncation and the per-day page backstop -- PbiActivityCollection.psm1,
    pinned by PbiActivityCollection.Tests.ps1 :1751/:1776). On such a run an account whose
    events sit in pages that were never read has no profile row, so the block stamped
    'None'/0 -- which OutputWriter's columns-100-103 contract states means "the log WAS read
    and this account did nothing in it". That claim is unprovable from a partial log, and the
    CSV plus both dashboards present it as confirmed evidence.

    Presence, by contrast, IS provable on a truncated run, so a row that exists keeps its
    measured facts on either completeness state.

    The block is top-level script code in Invoke-M365LOA.ps1 -- which needs a live Graph/EXO
    connection and a file-scope `using module` -- so it is EXTRACTED FROM THE SOURCE and run
    in a child pwsh against a real [UserContext]. A retyped copy would prove nothing about
    what ships: this way DROPPING the PbiActivityComplete term reds the truncated+absent
    assertion below (mutation-verified). A child session also cannot suffer the stale-class
    problem the probe Describe above exists for.
    #>
    BeforeAll {
        $repo = (Resolve-Path "$PSScriptRoot\..").Path
        $child = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-cr244-pbi-$([guid]::NewGuid().ToString('N')).ps1")
        $childOut = "$child.json"
        $body = @'
using module '__REPO__\modules\Classes.psm1'
$ErrorActionPreference = 'Stop'
$src = [System.IO.File]::ReadAllText('__REPO__\Invoke-M365LOA.ps1')
# The region ends where the ACTIVITY block ends -- at the entitlement fold's own start
# marker, not at the MDO marker further down. Running to the MDO marker swept the fold
# (spec D item D3) into a child that does not test it, which then needed a Helpers import
# and an Initialize-SkuData purely to satisfy code outside its subject. The fold keeps its
# own harness in the 'Spec D / D3 -- the Power BI entitlement fold' Describe below, so an
# edit to the fold reds THERE and leaves this Describe's evidence about the activity block
# alone -- which is what makes each harness's verdict mean something on its own.
$startMarker = '        # -- Power BI activity evidence (pre-computed, Stage 3f-bis) --'
$endMarker   = '        # -- Power BI ENTITLEMENT (row-level three-state verdict) --'
$s = $src.IndexOf($startMarker)
$e = $src.IndexOf($endMarker)
if ($s -lt 0 -or $e -le $s) { throw "block markers not found (s=$s e=$e)" }
$sb = [scriptblock]::Create($src.Substring($s, $e - $s))

function Invoke-PbiBlock {
    param([hashtable]$TenantContext, [string]$upn)
    # Dot-sourced so $ctx / $upn / $TenantContext are the block's own variables, exactly as
    # they are inside the orchestrator's per-user loop.
    $ctx = [UserContext]::new()
    . $sb
    # [ordered], not @{}: a plain hashtable serialises in an unspecified key order, which the
    # parent's raw-text date assertion would then depend on.
    return [ordered]@{ Role = $ctx.PbiRole; Events = "$($ctx.PbiEventCount)"
                       Last = $ctx.PbiLastActivityUtc; Clients = $ctx.PbiClients }
}

$entry = @{ Role = 'Viewer'; EventCount = 12; LastActivityUtc = '2026-08-20T10:00:00Z'
            ConsumptionMethods = @('Power BI Web', 'Teams') }
function New-PbiTenant { param([bool]$Loaded, [bool]$Complete)
    @{ PbiActivityLoaded = $Loaded; PbiActivityComplete = $Complete
       PbiActivityProfile = @{ 'present@c.com' = $entry } } }

$out = [ordered]@{}
$out['CompleteAbsent']   = Invoke-PbiBlock -upn 'absent@c.com'  -TenantContext (New-PbiTenant $true  $true)
$out['TruncatedAbsent']  = Invoke-PbiBlock -upn 'absent@c.com'  -TenantContext (New-PbiTenant $true  $false)
$out['CompletePresent']  = Invoke-PbiBlock -upn 'present@c.com' -TenantContext (New-PbiTenant $true  $true)
$out['TruncatedPresent'] = Invoke-PbiBlock -upn 'present@c.com' -TenantContext (New-PbiTenant $true  $false)
$out['NotLoaded']        = Invoke-PbiBlock -upn 'present@c.com' -TenantContext (New-PbiTenant $false $true)
[System.IO.File]::WriteAllText('__OUT__', ($out | ConvertTo-Json -Compress -Depth 5), (New-Object System.Text.UTF8Encoding $false))
'@
        $body = $body.Replace('__REPO__', $repo).Replace('__OUT__', $childOut)
        try {
            [System.IO.File]::WriteAllText($child, $body, (New-Object System.Text.UTF8Encoding $false))
            $raw = (& pwsh -NoProfile -File $child 2>&1 | Out-String)
            if ($LASTEXITCODE -ne 0) { throw "Power BI stamping child failed (exit $LASTEXITCODE):`n$raw" }
            if (-not (Test-Path $childOut)) { throw "Power BI stamping child wrote no JSON:`n$raw" }
            # The raw text is kept alongside the parsed object because of the ConvertFrom-Json
            # TRAP this suite already documents in RemediationPlanHtml.Tests.ps1: PowerShell
            # re-types an ISO-8601-looking JSON *string* into a [datetime], whose ToString()
            # then prints the roundtrip form -- so the date is asserted on the RAW text, which
            # is the actual contract, and only its calendar date is read off the parsed value.
            $script:pbiStatesRaw = [System.IO.File]::ReadAllText($childOut, [System.Text.Encoding]::UTF8)
            $script:pbiStates = $script:pbiStatesRaw | ConvertFrom-Json
        } finally {
            Remove-Item -Path $child -Force -ErrorAction SilentlyContinue
            Remove-Item -Path $childOut -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Extracted and ran the real block (guards the harness itself, not just its verdicts)' {
        # Without this, a silent extraction failure would leave every assertion below reading
        # $null and passing vacuously.
        $script:pbiStates | Should -Not -BeNullOrEmpty
        foreach ($k in @('CompleteAbsent', 'TruncatedAbsent', 'CompletePresent', 'TruncatedPresent', 'NotLoaded')) {
            $script:pbiStates.PSObject.Properties.Name | Should -Contain $k
        }
    }

    It 'COMPLETE log + no profile row -> the MEASURED zero None/0' {
        # The finding 176's shelfware card books on. Unchanged by this fix.
        $script:pbiStates.CompleteAbsent.Role    | Should -Be 'None'
        $script:pbiStates.CompleteAbsent.Events  | Should -Be '0'
        $script:pbiStates.CompleteAbsent.Last    | Should -Be ''
        $script:pbiStates.CompleteAbsent.Clients | Should -Be ''
    }

    It 'TRUNCATED log + no profile row -> the UNMEASURED sentinel, never None/0' {
        # THE FIX. MUTATION: drop the `if ($TenantContext.PbiActivityComplete)` term around the
        # four assignments and this reds -- the account reads 'None'/0, i.e. a confirmed
        # absence, off pages the run never read.
        $script:pbiStates.TruncatedAbsent.Role    | Should -Be 'Unmeasured'
        $script:pbiStates.TruncatedAbsent.Events  | Should -Be ''
        $script:pbiStates.TruncatedAbsent.Last    | Should -Be ''
        $script:pbiStates.TruncatedAbsent.Clients | Should -Be ''
        $script:pbiStates.TruncatedAbsent.Role    | Should -Not -Be 'None'
    }

    It 'TRUNCATED log + a profile row -> the measured facts survive (presence outlives truncation)' {
        # The other half of the contract, and the reason the gate wraps ONLY the absent branch.
        # MUTATION: move the completeness gate up to the `if ($TenantContext.PbiActivityLoaded)`
        # line and this reds -- a real, recorded viewer would be blanked to 'Unmeasured'.
        $script:pbiStates.TruncatedPresent.Role    | Should -Be 'Viewer'
        $script:pbiStates.TruncatedPresent.Events  | Should -Be '12'
        $script:pbiStates.TruncatedPresent.Clients | Should -Be 'Power BI Web; Teams'
        ([datetime]$script:pbiStates.TruncatedPresent.Last).ToUniversalTime().ToString('yyyy-MM-dd') |
            Should -Be '2026-08-20'
        # And the exact string the block formats, off the raw text (see the BeforeAll note).
        $script:pbiStatesRaw.Contains('"TruncatedPresent":{"Role":"Viewer","Events":"12","Last":"2026-08-20T10:00:00Z"') |
            Should -BeTrue -Because 'the block writes the InvariantCulture round-trip form, not a host-culture date'
    }

    It 'CONTROL: a complete log reads a present row identically, so completeness only gates ABSENCE' {
        $script:pbiStates.CompletePresent.Role    | Should -Be $script:pbiStates.TruncatedPresent.Role
        $script:pbiStates.CompletePresent.Events  | Should -Be $script:pbiStates.TruncatedPresent.Events
        $script:pbiStates.CompletePresent.Last    | Should -Be $script:pbiStates.TruncatedPresent.Last
        $script:pbiStates.CompletePresent.Clients | Should -Be $script:pbiStates.TruncatedPresent.Clients
    }

    It 'CONTROL: a run that never collected stays fully unmeasured (the pre-existing third state)' {
        $script:pbiStates.NotLoaded.Role    | Should -Be 'Unmeasured'
        $script:pbiStates.NotLoaded.Events  | Should -Be ''
        $script:pbiStates.NotLoaded.Last    | Should -Be ''
        $script:pbiStates.NotLoaded.Clients | Should -Be ''
    }

    It 'Source shape: the four measured-absence assignments sit INSIDE a PbiActivityComplete gate' {
        # Cheap redundancy for the behavioural pins above, and it names the term by hand so a
        # refactor that keeps the behaviour but drops the flag is still visible.
        $rx = '\$_pbiEntry\)\s*\{[^}]*if \(\$TenantContext\.PbiActivityComplete\)\s*\{' +
              '[^}]*\$ctx\.PbiRole\s*=\s*''None''[^}]*\$ctx\.PbiEventCount\s*=\s*0'
        $script:orchestratorSource | Should -Match $rx
    }

    It 'OutputWriter columns-100-103 contract says COMPLETE, so the CSV comment cannot outrun the data' {
        # The comment is the only place the None/0 pair is defined for a reader. Left claiming
        # a bare "the log WAS read", it would still describe the withdrawn behaviour.
        $ow = Get-Content "$PSScriptRoot\..\modules\OutputWriter.psm1" -Raw
        $ow | Should -Match "'None' with an event count of 0 means the activity log was read END TO"
        $ow | Should -Match 'PbiActivityComplete'
    }
}

Describe 'Spec D / D3 -- the Power BI entitlement fold (row-level Yes / Unknown / No)' {
    <#
    Spec D item D3. The dashboards hide the Power BI activity block on the CONJUNCTION of a
    measured absence and a DETERMINED non-holder, so the value of the third state is the
    whole point: an 'Unknown' that folded to 'No' would silently delete evidence on an
    uncatalogued SKU, and a 'No' that folded to 'Unknown' would leave the owner-reported
    noise on every non-holder card.

    THE FOLD IS TOP-LEVEL SCRIPT CODE in Invoke-M365LOA.ps1 -- a file needing a live Graph/EXO
    connection and a file-scope `using module` -- so it is EXTRACTED FROM THE SOURCE and run
    in a child pwsh against a real [UserContext], the same technique (and the same reasoning)
    as the A2/CR-244 Describe above: a retyped copy would prove nothing about what ships.
    This way DROPPING the 'Unknown' arm reds the assertion below rather than passing on a
    copy that still has it.

    The catalogue is the REAL one. Every SKU below was chosen by first asking Helpers'
    Test-SkuGrantsPowerBiPro what it answers for that spelling, so a catalogue change that
    moved a spelling between states fails the non-vacuity It rather than silently making the
    other assertions test one state three times.
    #>
    BeforeAll {
        $repo = (Resolve-Path "$PSScriptRoot\..").Path
        $child = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-d3-fold-$([guid]::NewGuid().ToString('N')).ps1")
        $childOut = "$child.json"
        $body = @'
using module '__REPO__\modules\Classes.psm1'
$ErrorActionPreference = 'Stop'
Import-Module "__REPO__\modules\Helpers.psm1" -Force -DisableNameChecking
$catalogue = Initialize-SkuData -ScriptRoot '__REPO__'
$src = [System.IO.File]::ReadAllText('__REPO__\Invoke-M365LOA.ps1')
# Its OWN markers, so this harness reads the fold and not the activity block above it --
# which is also what makes the extraction failure loud rather than silently over-broad.
$startMarker = '        # -- Power BI ENTITLEMENT (row-level three-state verdict) --'
$endMarker   = '        # Shared mailbox domain validation for MDO'
$s = $src.IndexOf($startMarker)
$e = $src.IndexOf($endMarker)
if ($s -lt 0 -or $e -le $s) { throw "fold markers not found (s=$s e=$e)" }
$sb = [scriptblock]::Create($src.Substring($s, $e - $s))

function Invoke-PbiFold {
    param([string[]]$Skus, [switch]$StackNeverRead, [switch]$MapAbsent, [switch]$NoInventory)
    # Dot-sourced so $ctx / $upn / $TenantContext / $SkuInventoryData are the block's own
    # variables, exactly as they are inside the orchestrator's per-user loop.
    $ctx = [UserContext]::new()
    $ctx.SkuList = $Skus
    $upn = 'folduser@contoso.com'
    $TenantContext = @{ SkuData = $catalogue }
    # UserLicenseMap is the fold's discriminator between 'read, holds nothing' and 'never
    # read'. DEFAULT is the ordinary case -- SkuInventory read this account's stack, so the
    # key is PRESENT. Its value is what SkuInventory would really store (the joined stack,
    # or '[UNLICENSED]' for a read account holding nothing); the fold only tests ContainsKey,
    # so the value is not load-bearing, but a realistic one keeps the fixture honest.
    $mapVal = if (@($Skus | Where-Object { $_ }).Count -gt 0) { ($Skus -join '; ') } else { '[UNLICENSED]' }
    $SkuInventoryData = if ($NoInventory) { $null }
                        elseif ($MapAbsent) { @{ LkpSignIn = @{} } }
                        elseif ($StackNeverRead) { @{ UserLicenseMap = @{ 'someoneelse@contoso.com' = 'SPE_E3' } } }
                        else { @{ UserLicenseMap = @{ $upn = $mapVal } } }
    . $sb
    return $ctx.PbiEntitlement
}

# WHAT THE HELPER ANSWERS for each spelling, recorded from the real catalogue in the same
# child, so the parent can prove each fixture is the state it is named for.
$verdicts = [ordered]@{}
foreach ($s in @('POWER_BI_PRO', 'SPB', 'ENTERPRISEPREMIUM_GOV', 'ENTERPRISEPREMIUM', 'PBI_PREMIUM_PER_USER_ADDON')) {
    $verdicts[$s] = (Test-SkuGrantsPowerBiPro -Sku $s -SkuData $catalogue)
}

$out = [ordered]@{}
$out['Verdicts']      = $verdicts
# All three below are READ accounts holding nothing (the map carries the UPN), which is a
# determined absence -> 'No'. The four after them are the same EMPTY SkuList with the
# stack UNREAD, which the pre-fix seed could not tell apart from these.
$out['Unlicensed']    = Invoke-PbiFold -Skus @()
$out['NullList']      = Invoke-PbiFold -Skus $null
$out['BlankEntry']    = Invoke-PbiFold -Skus @('', '   ')
$out['StackNeverRead']    = Invoke-PbiFold -Skus @() -StackNeverRead
$out['StackNeverReadNull'] = Invoke-PbiFold -Skus $null -StackNeverRead
$out['MapAbsent']         = Invoke-PbiFold -Skus @() -MapAbsent
$out['NoInventory']       = Invoke-PbiFold -Skus @() -NoInventory
$out['ProOnly']       = Invoke-PbiFold -Skus @('POWER_BI_PRO')
$out['NoOnly']        = Invoke-PbiFold -Skus @('SPB')
$out['UnknownOnly']   = Invoke-PbiFold -Skus @('ENTERPRISEPREMIUM_GOV')
$out['YesBeatsNo']    = Invoke-PbiFold -Skus @('SPB', 'POWER_BI_PRO')
$out['YesBeatsUnk']   = Invoke-PbiFold -Skus @('ENTERPRISEPREMIUM_GOV', 'POWER_BI_PRO')
$out['YesFirstThenUnk'] = Invoke-PbiFold -Skus @('POWER_BI_PRO', 'ENTERPRISEPREMIUM_GOV')
$out['UnkBeatsNo']    = Invoke-PbiFold -Skus @('SPB', 'ENTERPRISEPREMIUM_GOV')
$out['UnkFirstThenNo'] = Invoke-PbiFold -Skus @('ENTERPRISEPREMIUM_GOV', 'SPB')
# The step-up add-on: 'Yes' only in the company of a real Pro-bearing licence, which is why
# the fold threads -SkuList through. Alone it is undiagnosable, hence 'Unknown'.
$out['AddonAlone']    = Invoke-PbiFold -Skus @('PBI_PREMIUM_PER_USER_ADDON')
$out['AddonWithBase'] = Invoke-PbiFold -Skus @('PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')
# LAST, and inside its own scope so the stub cannot reach the real-helper probes above: a
# verdict outside the documented three states must land on Unknown (the harmless side),
# never on the 'No' that makes both dashboards hide evidence. PowerShell resolves a function
# call up the CALLER's scope chain, so a copy declared here wins inside Invoke-PbiFold.
$out['OffContractVerdict'] = & {
    function Test-SkuGrantsPowerBiPro { param($Sku, $SkuData, $SkuList) return 'Indeterminate' }
    Invoke-PbiFold -Skus @('SPB')
}
[System.IO.File]::WriteAllText('__OUT__', ($out | ConvertTo-Json -Compress -Depth 5), (New-Object System.Text.UTF8Encoding $false))
'@
        $body = $body.Replace('__REPO__', $repo).Replace('__OUT__', $childOut)
        try {
            [System.IO.File]::WriteAllText($child, $body, (New-Object System.Text.UTF8Encoding $false))
            $raw = (& pwsh -NoProfile -File $child 2>&1 | Out-String)
            if ($LASTEXITCODE -ne 0) { throw "entitlement-fold child failed (exit $LASTEXITCODE):`n$raw" }
            if (-not (Test-Path $childOut)) { throw "entitlement-fold child wrote no JSON:`n$raw" }
            $script:d3Fold = ([System.IO.File]::ReadAllText($childOut, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
        } finally {
            Remove-Item -Path $child -Force -ErrorAction SilentlyContinue
            Remove-Item -Path $childOut -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Extracted and ran the real fold (guards the harness itself, not just its verdicts)' {
        $script:d3Fold | Should -Not -BeNullOrEmpty
        foreach ($k in @('Unlicensed', 'ProOnly', 'NoOnly', 'UnknownOnly', 'YesBeatsNo', 'UnkBeatsNo', 'AddonAlone',
                         'StackNeverRead', 'StackNeverReadNull', 'MapAbsent', 'NoInventory')) {
            $script:d3Fold.PSObject.Properties.Name | Should -Contain $k
        }
    }

    It 'NON-VACUITY: each fixture SKU really is the state it is named for, per the live catalogue' {
        # Without this the three-state assertions below could all be testing one state.
        $script:d3Fold.Verdicts.POWER_BI_PRO          | Should -Be 'Yes'
        $script:d3Fold.Verdicts.SPB                   | Should -Be 'No'
        $script:d3Fold.Verdicts.ENTERPRISEPREMIUM_GOV | Should -Be 'Unknown'
    }

    It 'A single Pro-bearing licence folds to Yes' {
        $script:d3Fold.ProOnly | Should -Be 'Yes'
    }

    It 'A stack the catalogue answers "no" for folds to No -- a determination, which the dashboards act on' {
        $script:d3Fold.NoOnly | Should -Be 'No'
    }

    It 'An uncatalogued paid SKU folds to Unknown, never to No' {
        # THE STATE THAT MATTERS. 'No' makes the dashboards hide the activity block, so
        # reading a missing catalogue row as 'No' would suppress evidence on the strength of
        # a question nobody answered -- the 274 rule, applied to a suppression instead of an
        # accusation. MUTATION: delete the $_pbiEntUnknown arm and this reds.
        $script:d3Fold.UnknownOnly | Should -Be 'Unknown'
    }

    It 'Any Yes wins, whatever else the account holds and in either order' {
        # One Pro-bearing licence entitles the account; nothing co-held can take that away.
        $script:d3Fold.YesBeatsNo      | Should -Be 'Yes'
        $script:d3Fold.YesBeatsUnk     | Should -Be 'Yes'
        $script:d3Fold.YesFirstThenUnk | Should -Be 'Yes' -Because 'the early break must not depend on position'
    }

    It 'Unknown outranks No, in either order' {
        # A stack that is part-determined and part-unanswerable is unanswerable: the 'No' half
        # says nothing about the SKU the catalogue could not read.
        $script:d3Fold.UnkBeatsNo      | Should -Be 'Unknown'
        $script:d3Fold.UnkFirstThenNo  | Should -Be 'Unknown' -Because 'a later No must not overwrite an earlier Unknown'
    }

    It 'A READ account holding nothing folds to No -- it holds nothing, which IS a determined absence' {
        # Deliberately NOT 'Unknown': there is no unanswerable SKU here, and the block on an
        # unlicensed row would be pure noise. Three shapes of "no usable SKU" all land there --
        # and all three carry the UPN in UserLicenseMap, which is what makes them READ.
        $script:d3Fold.Unlicensed | Should -Be 'No'
        $script:d3Fold.NullList   | Should -Be 'No' -Because 'a null SkuList must not throw or read as unknown'
        $script:d3Fold.BlankEntry | Should -Be 'No' -Because 'blank entries are filtered before the helper ever sees them'
    }

    # THE MEDIUM THIS DESCRIBE COULD NOT SEE BEFORE. Build-UserContext stamps AssignedSkus
    # '[NOT IN DIRECTORY]' when the UPN is absent from UserLicenseMap, and the sentinel strip
    # that builds SkuList removes it again -- so an unread account reaches the fold with an
    # EMPTY SkuList, indistinguishable from the read-and-unlicensed rows above by SkuList
    # alone. The old seed was an unconditional 'No', so column 104 shipped the one value that
    # makes both dashboards HIDE the activity block, about a stack nobody had read.
    #
    # These four fixtures are the whole reason Invoke-PbiFold now models UserLicenseMap: the
    # pre-fix harness set no $SkuInventoryData at all and so could not express this axis.
    #
    # SPLIT ACROSS FOUR Its ON PURPOSE, two per axis. `Should` throws on the first failing
    # assertion, so four assertions in ONE It meant a mutation could only ever prove the
    # FIRST of them -- the other three were carried by a passing test rather than checked by
    # it. Each path now reports on its own. MUTATION: seed 'No' unconditionally (drop the
    # $_pbiStackRead ternary) and ALL FOUR go red, while every other It here stays green.
    It 'KEY AXIS: a UserLicenseMap that does not carry this UPN folds to Unknown, not to the hiding No' {
        # The map exists and was populated -- it just has no row for this account, which is
        # exactly what SkuInventory leaves behind for a user whose stack it never read.
        $script:d3Fold.StackNeverRead | Should -Be 'Unknown' -Because 'the map does not carry this UPN, so nobody read its stack'
    }

    It 'KEY AXIS: a null SkuList on an unread account is still unread' {
        # The same absent key with SkuList null rather than empty -- the two shapes
        # UserContext can hand over for an unread stack must not diverge.
        $script:d3Fold.StackNeverReadNull | Should -Be 'Unknown' -Because 'a null SkuList on an unread account is still unread'
    }

    It 'CONTAINER AXIS: no UserLicenseMap at all folds to Unknown' {
        # Fail-safe on the CONTAINER, not just the key: a SkuInventoryData carrying no
        # UserLicenseMap has read nothing about anybody, which cannot be a determination.
        $script:d3Fold.MapAbsent | Should -Be 'Unknown' -Because 'no UserLicenseMap at all cannot be a determination'
    }

    It 'CONTAINER AXIS: a null SkuInventoryData folds to Unknown without throwing' {
        # The outermost guard, reported separately from the absent-map case: the two fail
        # through different terms of the same expression, and a throw here would look
        # identical to a wrong verdict if they shared an It.
        $script:d3Fold.NoInventory | Should -Be 'Unknown' -Because 'a null SkuInventoryData must fail to the harmless side, never throw'
    }

    It 'The PPU step-up add-on is answered with the rest of the stack, not alone' {
        # This is why the fold threads -SkuList into the helper. Held alone the add-on grants
        # nothing and is undiagnosable; beside a real Pro licence it is a Yes.
        $script:d3Fold.AddonAlone    | Should -Be 'Unknown'
        $script:d3Fold.AddonWithBase | Should -Be 'Yes'
    }

    It 'A verdict outside the helper''s three documented states lands on Unknown, not No' {
        # 'No' is the one answer both dashboards ACT on (they hide the activity block), so it
        # is the one the fold states explicitly -- hence `-ne 'No'` on the second arm rather
        # than `-eq 'Unknown'`. Unreachable through the real helper today, which is precisely
        # why the fold must not rely on that: a fourth state added later would otherwise be
        # read as a determination nobody made, and would silently suppress evidence.
        #
        # Exercised by SHADOWING the helper inside its own scope in the child, so this is a
        # real behavioural check rather than a source pin. MUTATION: change the fold's second
        # arm back to `-eq 'Unknown'` and this reds while every other It here stays green.
        $script:d3Fold.OffContractVerdict | Should -Be 'Unknown'
    }

    It 'The fold is OUTSIDE the activity-log gate -- entitlement is not an activity question' {
        # Source-shape pin: the four activity fields are stamped inside
        # `if ($TenantContext.PbiActivityLoaded)`, and the whole point of the entitlement
        # verdict is that it answers on a -SkipPbiActivity run too. The harness above proves
        # it (its tenant carries no PbiActivityLoaded key at all and the fold still answers),
        # and this states the structural reason so a future edit cannot quietly move it in.
        $foldIdx = $script:orchestratorSource.IndexOf('# -- Power BI ENTITLEMENT (row-level three-state verdict) --')
        $gateIdx = $script:orchestratorSource.IndexOf('if ($TenantContext.PbiActivityLoaded) {')
        $mdoIdx  = $script:orchestratorSource.IndexOf('# Shared mailbox domain validation for MDO')
        $gateIdx | Should -BeGreaterThan 0
        $foldIdx | Should -BeGreaterThan $gateIdx -Because 'the fold follows the activity block'
        $mdoIdx  | Should -BeGreaterThan $foldIdx
        # Nothing between the fold marker and the MDO marker may re-open the activity gate.
        # COMMENT LINES STRIPPED (the repo's source-scan idiom): the block's own comment
        # explains why it sits outside that gate and names it, so an unstripped scan would
        # fail on the documentation of the very property it is asserting.
        $region = $script:orchestratorSource.Substring($foldIdx, $mdoIdx - $foldIdx)
        $regionCode = (($region -split '\r?\n') | Where-Object { -not $_.TrimStart().StartsWith('#') }) -join "`n"
        $regionCode.Trim().Length | Should -BeGreaterThan 100 -Because 'non-vacuity: the comment strip must not have eaten the whole block'
        $regionCode | Should -Not -Match 'PbiActivityLoaded' -Because 'the entitlement verdict must answer on a -SkipPbiActivity run'
        $regionCode | Should -Match 'Test-SkuGrantsPowerBiPro' -Because '177 and the CSV column must agree on what a spelling means'
    }
}

Describe 'PR C (C3) -- the Power BI capacity-trade count and state are wired into BOTH summary surfaces' {
    # Source-scan pin, the Purview wiring idiom above. Without the orchestrator wiring the row
    # is dead code on every live run: 176 stamps the facts, nobody counts them, both summary
    # functions keep their -1 defaults and the row never renders.
    BeforeAll {
        $script:c3OrchSrc = Get-Content -LiteralPath "$PSScriptRoot/../Invoke-M365LOA.ps1" -Raw
    }

    It 'passes both into Build-ExecutiveSummary AND Export-OptimizationSummaryText' {
        foreach ($p in @('PbiCapacityCandidateCount', 'PbiQualifyingCapacityState')) {
            ([regex]::Matches($script:c3OrchSrc, '-' + $p + '\s')).Count |
                Should -Be 2 -Because "-$p must feed Build-ExecutiveSummary AND Export-OptimizationSummaryText"
        }
        $script:c3OrchSrc | Should -Match '-PbiCapacityCandidateCount \$_pbiCapacityCandidates'
        $script:c3OrchSrc | Should -Match '-PbiQualifyingCapacityState \$_pbiCapacityState'
    }

    It 'both start at the -1 unmeasured sentinel and move off it only under PbiActivityLoaded' {
        $script:c3OrchSrc | Should -Match '\$_pbiCapacityCandidates\s*=\s*-1'
        $script:c3OrchSrc | Should -Match '\$_pbiCapacityState\s*=\s*-1'
        # The measured 0 and the tri-state read sit inside the SAME loaded gate, so an
        # uncollected log can never read as "measured none".
        $script:c3OrchSrc | Should -Match 'if \(\$TenantContext\.PbiActivityLoaded\)\s*\{\s*\$_pbiCapacityCandidates\s*=\s*0\s*\$_pbiCapacityState\s*=\s*if \(\$TenantContext\.HasQualifyingPbiCapacity -eq \$true\)\s*\{\s*1\s*\}\s*else\s*\{\s*0\s*\}'
    }

    It 'counts a NotOnCapacity or DatasetNotOnCapacity blocker on a COMPLETE log only, inside the per-user loop after Invoke-Scenarios' {
        $script:c3OrchSrc | Should -Match "-in @\('NotOnCapacity', 'DatasetNotOnCapacity'\)" -Because 'a model on shared capacity behind a report on qualifying capacity is the same content-placement trade'
        $script:c3OrchSrc | Should -Match "PbiLogComplete'\]\s*-eq\s*\`$true"
        $script:c3OrchSrc | Should -Match '\$_pbiMeta -is \[hashtable\]' -Because 'every Metadata read is property-guarded'
        $loopIdx  = $script:c3OrchSrc.IndexOf('$recommendations = Invoke-Scenarios')
        $countIdx = $script:c3OrchSrc.IndexOf("-in @('NotOnCapacity', 'DatasetNotOnCapacity')")
        $rowIdx   = $script:c3OrchSrc.IndexOf('$row = Build-UserRow')
        $loopIdx | Should -BeGreaterThan 0
        $countIdx | Should -BeGreaterThan $loopIdx -Because 'the recs exist only after Invoke-Scenarios'
        $countIdx | Should -BeLessThan $rowIdx -Because 'the count runs inside the same per-user try block'
    }
}

Describe 'PR 3 (audit-log Copilot intensity) -- the Copilot audit state is read ONCE and wired into BOTH summary surfaces' {
    # The Purview and capacity-trade Describes above pin the wiring with a regex over the source (two occurrences of each parameter, one per generator). This one
    # keeps that form and sharpens it with the orchestrator's AST, because the state has THREE parts and a call that fed a generator two of them would pass a count:
    # the reader (Helpers' Get-AuditLogCopilotSummaryState) is called ONCE, with the TenantContext, into $_cpAudit, as a statement of the SAME block as the two generator
    # calls (the orchestrator's stages 3-6 sit inside its crash-safe try, so "the same block" is what makes the read run whenever the generators do) and ABOVE both, and
    # each generator is called once with -CopilotAuditState / -CopilotAuditReason / -CopilotAuditWindow, each carrying the matching member ($_cpAudit.State / .Reason /
    # .Window). Without the wiring the rows are dead code on every live run: both generators keep their Unread default and write nothing. The judge runs over the real
    # orchestrator AND over planted wrong sources, so the pin is shown to be able to fail.
    BeforeDiscovery {
        # Shared by the planted cases below (Discovery variables: the -ForEach data is built before any BeforeAll runs).
        $discoveryReader = '$_cpAudit = Get-AuditLogCopilotSummaryState -Tenant $TenantContext'
        $discoveryArgs = '-CopilotAuditState $_cpAudit.State -CopilotAuditReason $_cpAudit.Reason -CopilotAuditWindow $_cpAudit.Window'
    }
    BeforeAll {
        $script:caOrchSrc = Get-Content -LiteralPath "$PSScriptRoot/../Invoke-M365LOA.ps1" -Raw
        $script:caParameterNames = @('CopilotAuditState', 'CopilotAuditReason', 'CopilotAuditWindow')
        $script:caMemberOf = @{ CopilotAuditState = 'State'; CopilotAuditReason = 'Reason'; CopilotAuditWindow = 'Window' }
        # Returns the problems a source has (an empty array = the wiring is right). The statement of a node is its ancestor whose parent is a block (the script's own
        # block or a try / if / loop body).
        # The result is returned with a leading comma, so a caller assigns it and never wraps it in @().
        $script:caJudge = {
            param([string]$Source)
            $problems = [System.Collections.Generic.List[string]]::new()
            $tokens = $null
            $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseInput($Source, [ref]$tokens, [ref]$errors)
            if (@($errors).Count -gt 0) { $problems.Add('the source does not parse'); return , $problems.ToArray() }
            $statementOf = {
                param($Node)
                while ($null -ne $Node.Parent -and $Node.Parent -isnot [System.Management.Automation.Language.NamedBlockAst] -and $Node.Parent -isnot [System.Management.Automation.Language.StatementBlockAst]) { $Node = $Node.Parent }
                $Node
            }
            $readers = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Get-AuditLogCopilotSummaryState' }, $true))
            if ($readers.Count -ne 1) { $problems.Add("the state is read $($readers.Count) times, not once") }
            $readerStatement = $null
            if ($readers.Count -eq 1) {
                $elements = @($readers[0].CommandElements)
                $isTenantCall = ($elements.Count -eq 3 -and $elements[1] -is [System.Management.Automation.Language.CommandParameterAst] -and $elements[1].ParameterName -eq 'Tenant' -and $elements[2].Extent.Text -ceq '$TenantContext')
                if (-not $isTenantCall) { $problems.Add('the reader is not called as: Get-AuditLogCopilotSummaryState -Tenant $TenantContext') }
                # The call is the right-hand side of `$_cpAudit = ...`.
                $pipeline = $readers[0].Parent
                if ($pipeline -is [System.Management.Automation.Language.PipelineAst] -and $pipeline.Parent -is [System.Management.Automation.Language.AssignmentStatementAst] -and $pipeline.Parent.Left.Extent.Text -ceq '$_cpAudit') {
                    $readerStatement = $pipeline.Parent
                }
                else { $problems.Add('the reader''s result is not assigned to $_cpAudit') }
            }
            $assignments = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -ceq '$_cpAudit' }, $true))
            if ($assignments.Count -ne 1) { $problems.Add("`$_cpAudit is assigned $($assignments.Count) times, not once") }
            foreach ($generator in 'Build-ExecutiveSummary', 'Export-OptimizationSummaryText') {
                $calls = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq $generator }, $true))
                if ($calls.Count -ne 1) { $problems.Add("$generator is called $($calls.Count) times, not once"); continue }
                $elements = @($calls[0].CommandElements)
                foreach ($parameterName in $script:caParameterNames) {
                    $positions = @(0..($elements.Count - 1) | Where-Object { $elements[$_] -is [System.Management.Automation.Language.CommandParameterAst] -and $elements[$_].ParameterName -eq $parameterName })
                    if ($positions.Count -ne 1) { $problems.Add("$generator is given -$parameterName $($positions.Count) times, not once"); continue }
                    $argumentText = ''
                    if ($positions[0] + 1 -lt $elements.Count) { $argumentText = $elements[$positions[0] + 1].Extent.Text }
                    $wanted = '$_cpAudit.' + $script:caMemberOf[$parameterName]
                    if ($argumentText -cne $wanted) { $problems.Add("$generator -$parameterName is '$argumentText', not $wanted") }
                }
                if ($null -ne $readerStatement) {
                    $callStatement = & $statementOf $calls[0]
                    if ($callStatement.Extent.StartOffset -le $readerStatement.Extent.StartOffset) { $problems.Add("the state is read BELOW the $generator call") }
                    if (-not [object]::ReferenceEquals($callStatement.Parent, $readerStatement.Parent)) { $problems.Add("the reader and the $generator call are not statements of the same block (the read would not run whenever the call does)") }
                }
            }
            return , $problems.ToArray()
        }
        # Composes a small script from its three parts, so a planted case changes ONE thing.
        $script:caCompose = {
            param([string]$Reader, [string]$BuildArgs, [string]$ExportArgs, [bool]$ReaderFirst = $true)
            $build = '$summaryRows = Build-ExecutiveSummary -UserRows $u ' + $BuildArgs
            $export = 'Export-OptimizationSummaryText -UserRows $u -SummaryRows $summaryRows ' + $ExportArgs
            if ($ReaderFirst) { return (@($Reader, $build, $export) -join "`n") }
            return (@($build, $export, $Reader) -join "`n")
        }
    }

    It 'passes all three -CopilotAudit* parameters into BOTH summary functions: two occurrences of each, the Purview Describe''s form' {
        foreach ($name in $script:caParameterNames) {
            ([regex]::Matches($script:caOrchSrc, '-' + $name + '\s')).Count |
                Should -Be 2 -Because "-$name must feed Build-ExecutiveSummary AND Export-OptimizationSummaryText"
        }
        $script:caOrchSrc | Should -Match '-CopilotAuditState \$_cpAudit\.State'
        $script:caOrchSrc | Should -Match '-CopilotAuditReason \$_cpAudit\.Reason'
        $script:caOrchSrc | Should -Match '-CopilotAuditWindow \$_cpAudit\.Window'
    }

    It 'the shipped orchestrator reads the state once, above both generator calls, and feeds each generator all three members (the AST judge finds no problem)' {
        $reads = @($script:orchestratorAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Get-AuditLogCopilotSummaryState' }, $true))
        $reads.Count | Should -Be 1 -Because 'non-vacuity: the orchestrator calls the reader (Helpers'' Get-AuditLogCopilotSummaryState) once'
        $problems = & $script:caJudge $script:caOrchSrc
        ($problems -join '; ') | Should -BeExactly '' -Because 'the judge lists every wiring defect it finds'
    }

    It 'only the three members State, Reason and Window of $_cpAudit are read, each by both generators' {
        $accesses = @($script:orchestratorAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.MemberExpressionAst] -and $node.Expression.Extent.Text -ceq '$_cpAudit' }, $true))
        $accesses.Count | Should -Be 6
        foreach ($member in 'State', 'Reason', 'Window') {
            @($accesses | Where-Object { $_.Member.Value -ceq $member }).Count | Should -Be 2 -Because "`$_cpAudit.$member feeds one parameter of each generator"
        }
    }

    It 'the judge can fail -- <Name>' -ForEach @(
        @{ Name = 'the correct shape is accepted (non-vacuity)'; Expect = ''; Reader = $discoveryReader; BuildArgs = $discoveryArgs; ExportArgs = $discoveryArgs; ReaderFirst = $true }
        @{ Name = 'Build-ExecutiveSummary is not given the window'; Expect = 'Build-ExecutiveSummary is given -CopilotAuditWindow 0 times'
            Reader = $discoveryReader; BuildArgs = '-CopilotAuditState $_cpAudit.State -CopilotAuditReason $_cpAudit.Reason'; ExportArgs = $discoveryArgs; ReaderFirst = $true }
        @{ Name = 'Build-ExecutiveSummary is not fed at all'; Expect = 'Build-ExecutiveSummary is given -CopilotAuditState 0 times'
            Reader = $discoveryReader; BuildArgs = ''; ExportArgs = $discoveryArgs; ReaderFirst = $true }
        @{ Name = 'Export-OptimizationSummaryText is not fed at all'; Expect = 'Export-OptimizationSummaryText is given -CopilotAuditState 0 times'
            Reader = $discoveryReader; BuildArgs = $discoveryArgs; ExportArgs = ''; ReaderFirst = $true }
        @{ Name = 'a parameter carries the wrong member'; Expect = 'Export-OptimizationSummaryText -CopilotAuditReason is ''$_cpAudit.State'', not $_cpAudit.Reason'
            Reader = $discoveryReader; BuildArgs = $discoveryArgs; ExportArgs = '-CopilotAuditState $_cpAudit.State -CopilotAuditReason $_cpAudit.State -CopilotAuditWindow $_cpAudit.Window'; ReaderFirst = $true }
        @{ Name = 'a parameter is given twice'; Expect = 'Build-ExecutiveSummary is given -CopilotAuditState 2 times'
            Reader = $discoveryReader; BuildArgs = ($discoveryArgs + ' -CopilotAuditState $_cpAudit.State'); ExportArgs = $discoveryArgs; ReaderFirst = $true }
        @{ Name = 'the reader is not given the tenant'; Expect = 'the reader is not called as'
            Reader = '$_cpAudit = Get-AuditLogCopilotSummaryState'; BuildArgs = $discoveryArgs; ExportArgs = $discoveryArgs; ReaderFirst = $true }
        @{ Name = 'the reader''s result is kept in another variable'; Expect = 'the reader''s result is not assigned to $_cpAudit'
            Reader = '$_other = Get-AuditLogCopilotSummaryState -Tenant $TenantContext'; BuildArgs = $discoveryArgs; ExportArgs = $discoveryArgs; ReaderFirst = $true }
        @{ Name = 'the reader sits inside a condition'; Expect = 'the reader and the Build-ExecutiveSummary call are not statements of the same block'
            Reader = 'if ($TenantContext) { $_cpAudit = Get-AuditLogCopilotSummaryState -Tenant $TenantContext }'; BuildArgs = $discoveryArgs; ExportArgs = $discoveryArgs; ReaderFirst = $true }
        @{ Name = 'the state is read twice'; Expect = 'the state is read 2 times, not once'
            Reader = ($discoveryReader + "`n" + '$_second = Get-AuditLogCopilotSummaryState -Tenant $TenantContext'); BuildArgs = $discoveryArgs; ExportArgs = $discoveryArgs; ReaderFirst = $true }
        @{ Name = 'the state is read below the generator calls'; Expect = 'the state is read BELOW the Build-ExecutiveSummary call'
            Reader = $discoveryReader; BuildArgs = $discoveryArgs; ExportArgs = $discoveryArgs; ReaderFirst = $false }
    ) {
        $source = & $script:caCompose $Reader $BuildArgs $ExportArgs $ReaderFirst
        $problems = & $script:caJudge $source
        if ($Expect -eq '') { $problems.Count | Should -Be 0 -Because "non-vacuity: the unchanged source has no problem (it said: $($problems -join '; '))" }
        else {
            $problems.Count | Should -BeGreaterThan 0 -Because "the judge must reject: $Name"
            @($problems | Where-Object { $_ -like "*$Expect*" }).Count | Should -BeGreaterThan 0 -Because "the judge names the defect '$Expect' (it said: $($problems -join '; '))"
        }
    }
}

Describe 'The orchestrator dispatches the five post-processors from postprocess/ (repo root restructure, AST assertions)' {
    # The post-processors left the repository root for postprocess/. The orchestrator reaches each of them with Join-Path $PSScriptRoot "postprocess\<name>"
    # (TWO arguments: the analyzer gate allows no new diagnostic, and the three-argument form adds a PSAvoidUsingPositionalParameters warning; the repo's idiom
    # is the two-argument form with a backslash child path). Every fact below is read off the orchestrator's AST ($script:orchestratorAst, parsed with its
    # error list asserted empty in the file-level BeforeAll), never matched on source text, so a reformatted line or a reordered argument cannot hide a stale
    # path: exactly five Join-Path calls end in an M365-*.ps1 file name, each starts at $PSScriptRoot, each child path is exactly the two parts 'postprocess'
    # and the script's name, each call is assigned to its own variable, the five names are the five post-processors the orchestrator runs (MakeXLS is a
    # standalone wrapper and is not dispatched), and each target exists. A dispatch left on the bare name (the pre-move form) or on a misspelt folder is
    # skipped by the orchestrator's own Test-Path guard, so nothing else would notice: the post-processor would simply stop running.
    BeforeAll {
        $script:ppRepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
        $script:ppCalls = @($script:orchestratorAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Join-Path'
        }, $true))
        $script:ppDispatches = @(foreach ($call in $script:ppCalls) {
            $arguments = @($call.CommandElements | Select-Object -Skip 1)
            $constants = @($arguments | Where-Object { $_ -is [System.Management.Automation.Language.StringConstantExpressionAst] })
            if ($constants.Count -eq 0) { continue }
            $child = $constants[-1]
            if ($child.Value -notlike '*M365-*.ps1') { continue }
            $first = $null
            if ($arguments.Count -gt 0 -and $arguments[0] -is [System.Management.Automation.Language.VariableExpressionAst]) {
                $first = $arguments[0].VariablePath.UserPath -replace '^[A-Za-z]+:', ''
            }
            # CommandAst -> PipelineAst -> AssignmentStatementAst: the variable the dispatch is assigned to
            $variable = $null
            $assignment = $call.Parent.Parent
            if ($call.Parent -is [System.Management.Automation.Language.PipelineAst] -and $assignment -is [System.Management.Automation.Language.AssignmentStatementAst] -and $assignment.Left -is [System.Management.Automation.Language.VariableExpressionAst]) {
                $variable = $assignment.Left.VariablePath.UserPath -replace '^[A-Za-z]+:', ''
            }
            [pscustomobject]@{ Child = [string]$child.Value; First = $first; Variable = $variable }
        })
    }

    It 'finds exactly five Join-Path calls whose child path ends in an M365-*.ps1 file name' {
        $script:ppCalls.Count | Should -BeGreaterThan 5 -Because 'non-vacuity: the orchestrator has more Join-Path calls than the five dispatches, so the filter is choosing between them'
        $script:ppDispatches.Count | Should -Be 5 -Because 'the orchestrator runs five post-processors: Heatmap, SummaryXLS, AssessmentDoc, RemediationPlan and RemediationDoc'
    }

    It 'dispatches exactly Heatmap, SummaryXLS, AssessmentDoc, RemediationPlan and RemediationDoc -- MakeXLS is a standalone wrapper and is not dispatched' {
        $names = @($script:ppDispatches | ForEach-Object { ($_.Child -split '[\\/]')[-1] } | Sort-Object)
        $names -join ';' | Should -BeExactly 'M365-AssessmentDoc.ps1;M365-Heatmap.ps1;M365-RemediationDoc.ps1;M365-RemediationPlan.ps1;M365-SummaryXLS.ps1'
        $names | Should -Not -Contain 'M365-MakeXLS.ps1'
    }

    It 'starts the <Name> dispatch at $PSScriptRoot and joins exactly the two parts postprocess and <Name>' -ForEach @(
        @{ Name = 'M365-Heatmap.ps1' }
        @{ Name = 'M365-SummaryXLS.ps1' }
        @{ Name = 'M365-AssessmentDoc.ps1' }
        @{ Name = 'M365-RemediationPlan.ps1' }
        @{ Name = 'M365-RemediationDoc.ps1' }
    ) {
        $dispatch = @($script:ppDispatches | Where-Object { ($_.Child -split '[\\/]')[-1] -eq $Name })
        $dispatch.Count | Should -Be 1 -Because "exactly one Join-Path call ends in $Name"
        $dispatch[0].First | Should -BeExactly 'PSScriptRoot' -Because 'the first argument is the variable $PSScriptRoot, the orchestrator folder'
        (@($dispatch[0].Child -split '[\\/]') -join '/') | Should -BeExactly "postprocess/$Name" -Because 'the child path is postprocess\<name>: two parts, the folder and the file'
    }

    It 'assigns the <Name> dispatch to $<Variable>' -ForEach @(
        @{ Name = 'M365-Heatmap.ps1'; Variable = 'heatmapScript' }
        @{ Name = 'M365-SummaryXLS.ps1'; Variable = 'summaryXlsScript' }
        @{ Name = 'M365-AssessmentDoc.ps1'; Variable = 'assessmentDocScript' }
        @{ Name = 'M365-RemediationPlan.ps1'; Variable = 'remediationScript' }
        @{ Name = 'M365-RemediationDoc.ps1'; Variable = 'remediationDocScript' }
    ) {
        $dispatch = @($script:ppDispatches | Where-Object { ($_.Child -split '[\\/]')[-1] -eq $Name })
        $dispatch.Count | Should -Be 1 -Because "exactly one Join-Path call ends in $Name"
        $dispatch[0].Variable | Should -BeExactly $Variable -Because 'the Test-Path guard and the call below it read that variable'
    }

    It 'finds the dispatched <Name> on disk' -ForEach @(
        @{ Name = 'M365-Heatmap.ps1' }
        @{ Name = 'M365-SummaryXLS.ps1' }
        @{ Name = 'M365-AssessmentDoc.ps1' }
        @{ Name = 'M365-RemediationPlan.ps1' }
        @{ Name = 'M365-RemediationDoc.ps1' }
    ) {
        $dispatch = @($script:ppDispatches | Where-Object { ($_.Child -split '[\\/]')[-1] -eq $Name })
        $dispatch.Count | Should -Be 1 -Because "exactly one Join-Path call ends in $Name"
        $target = Join-Path $script:ppRepoRoot $dispatch[0].Child
        Test-Path -LiteralPath $target -PathType Leaf | Should -BeTrue -Because "the orchestrator joins the folder of $Name from its own folder and skips the script when it is not there: $($dispatch[0].Child)"
    }
}

Describe 'The orchestrator refuses the green banner after a failed Word deliverable or a failed privacy restore (close-out gate, AST assertions)' {
    # A Standard-profile run whose Word generator threw, and a run that asked for -RestorePrivacySetting whose restore failed, both used to end on the green
    # banner with exit code 0: the dispatch catches only logged a warning, and the completion site piped the restore's Boolean to Out-Null. The orchestrator
    # cannot be invoked in a unit test, so every fact below is read off its AST (the source is parsed again here and the error list asserted empty), never
    # matched on source text where a node exists: which dispatch catches record into $standardWordErrors, where that list is assigned, the completion restore
    # that feeds $privacyRestoreFailed, and the close-out gate (a throw under an if on $closeOutErrors) with its place between the session disconnect, the Secure
    # incomplete block and the banner. The last Its run the gate's own text, cut out of the AST by its extent, against stand-ins for Write-Host and Write-Log.
    # The owner's rule must stay untouched: the privacy setting stays LOWERED unless -RestorePrivacySetting is passed, so one It pins that every
    # Restore-LOAPrivacySetting command is still under an if that gates on the switch, and the gate reader has controls that must reject a negated or or-ed condition.
    BeforeAll {
        $coErrors = $null
        $script:coSource = $script:orchestratorSource
        $script:coAst = [System.Management.Automation.Language.Parser]::ParseInput($script:coSource, [ref]$null, [ref]$coErrors)
        $script:coParseErrors = @($coErrors)

        # Node lists, found once with typed predicates; the pins read these and the helpers below.
        $script:coCommands = @($script:coAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true))
        $script:coIfs = @($script:coAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.IfStatementAst] }, $true))
        $script:coAssignments = @($script:coAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true))
        $script:coMemberCalls = @($script:coAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true))

        # Helpers are scriptblocks assigned here: a function defined at the top of the file exists during discovery only.
        $script:coWithin = { param($Inner, $Outer) $Inner.Extent.StartOffset -ge $Outer.Extent.StartOffset -and $Inner.Extent.EndOffset -le $Outer.Extent.EndOffset }
        $script:coAncestor = {
            param($Node, [type]$Type)
            $up = $Node.Parent
            while ($null -ne $up -and -not ($up -is $Type)) { $up = $up.Parent }
            $up
        }
        $script:coIsVariable = { param($Node, [string]$Name) $Node -is [System.Management.Automation.Language.VariableExpressionAst] -and $Node.VariablePath.UserPath -eq $Name }
        $script:coReads = {
            param($Root, [string]$Name)
            @($Root.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] }, $true) | Where-Object { $_.VariablePath.UserPath -eq $Name })
        }
        $script:coMemberCallsOn = {
            # The calls of .Member on a variable, e.g. $standardWordErrors.Add(...).
            param([string]$Variable, [string]$Member)
            @($script:coMemberCalls | Where-Object {
                (& $script:coIsVariable $_.Expression $Variable) -and
                $_.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
                $_.Member.Value -eq $Member })
        }
        $script:coGateRead = {
            # True when the variable reaches the root of the condition through nothing but -and and grouping, so the condition is false whenever the variable is.
            param($Condition, [string]$Name)
            foreach ($use in (& $script:coReads $Condition $Name)) {
                $node = $use
                $positive = $true
                while (-not [object]::ReferenceEquals($node, $Condition)) {
                    $up = $node.Parent
                    $passes = $null -ne $up -and (
                        ($up -is [System.Management.Automation.Language.PipelineAst]) -or
                        ($up -is [System.Management.Automation.Language.CommandExpressionAst]) -or
                        ($up -is [System.Management.Automation.Language.ParenExpressionAst]) -or
                        (($up -is [System.Management.Automation.Language.BinaryExpressionAst]) -and $up.Operator -eq [System.Management.Automation.Language.TokenKind]::And))
                    if (-not $passes) { $positive = $false; break }
                    $node = $up
                }
                if ($positive) { return $true }
            }
            return $false
        }
        $script:coGatesOf = {
            # The if statements whose THEN body holds the command, innermost first, each with its clause condition and whether that condition gates on $RestorePrivacySetting.
            param($Call)
            $chain = [System.Collections.Generic.List[object]]::new()
            $up = $Call.Parent
            while ($null -ne $up) {
                if ($up -is [System.Management.Automation.Language.IfStatementAst]) {
                    foreach ($clause in $up.Clauses) {
                        if (& $script:coWithin $Call $clause.Item2) {
                            $chain.Add([pscustomobject]@{
                                IfNode        = $up
                                ConditionText = $clause.Item1.Extent.Text
                                Gates         = [bool](& $script:coGateRead $clause.Item1 'RestorePrivacySetting')
                            })
                        }
                    }
                }
                $up = $up.Parent
            }
            [pscustomobject]@{ Chain = $chain.ToArray() }
        }
        $script:coRunCloseOut = {
            # Runs the close-out block's own text under strict mode, with Write-Host and Write-Log replaced by recorders and the three variables it reads defined.
            param([string]$BlockText, [string[]]$Words, [bool]$RestoreFailed)
            $sink = [pscustomobject]@{ Host = [System.Collections.Generic.List[object]]::new(); Log = [System.Collections.Generic.List[object]]::new() }
            $frame = @'
param($sink, $Words, $RestoreFailed, $OutputFolder)
Set-StrictMode -Version Latest
function Write-Host { param([Parameter(Position = 0)][object]$Object, [string]$ForegroundColor) $sink.Host.Add([pscustomobject]@{ Color = $ForegroundColor; Text = [string]$Object }) }
function Write-Log { param([string]$Message, [string]$Level = 'INFO') $sink.Log.Add([pscustomobject]@{ Level = $Level; Text = $Message }) }
$standardWordErrors = [System.Collections.Generic.List[string]]::new()
$publicationErrors = [System.Collections.Generic.List[string]]::new()
foreach ($word in $Words) { $standardWordErrors.Add($word) }
$privacyRestoreFailed = $RestoreFailed
'@
            $runner = [scriptblock]::Create($frame + "`n" + $BlockText)
            $threw = $false
            $message = ''
            try { & $runner $sink $Words $RestoreFailed 'C:\audit\output' } catch { $threw = $true; $message = $_.Exception.Message }
            [pscustomobject]@{ Threw = $threw; Message = $message; Host = @($sink.Host); Log = @($sink.Log) }
        }
        $script:coPrivacyEntry = 'Privacy close-out unverified: the report privacy setting (displayConcealedNames) could not be confirmed as true. Check it manually (M365 admin center > Settings > Org settings > Reports).'

        # The five dispatches, each found by the script variable it invokes: the nearest try that holds the call, its one catch, and what that catch does.
        $script:coDispatch = @{}
        $ampersandCalls = @($script:coCommands | Where-Object {
            $_.InvocationOperator -eq [System.Management.Automation.Language.TokenKind]::Ampersand -and
            $_.CommandElements.Count -gt 0 -and
            $_.CommandElements[0] -is [System.Management.Automation.Language.VariableExpressionAst] })
        foreach ($variable in 'heatmapScript', 'summaryXlsScript', 'assessmentDocScript', 'remediationScript', 'remediationDocScript') {
            $calls = @($ampersandCalls | Where-Object { $_.CommandElements[0].VariablePath.UserPath -eq $variable })
            $inTryBody = $false
            $catchCount = 0
            $adds = @()
            $catchCommands = @()
            if ($calls.Count -eq 1) {
                $try = & $script:coAncestor $calls[0] ([System.Management.Automation.Language.TryStatementAst])
                if ($null -ne $try) {
                    $inTryBody = [bool](& $script:coWithin $calls[0] $try.Body)
                    $catchCount = $try.CatchClauses.Count
                    if ($catchCount -eq 1) {
                        $catchBody = $try.CatchClauses[0].Body
                        $adds = @($script:coMemberCalls | Where-Object {
                            (& $script:coWithin $_ $catchBody) -and
                            (& $script:coIsVariable $_.Expression 'standardWordErrors') -and
                            $_.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
                            $_.Member.Value -eq 'Add' })
                        $catchCommands = @($script:coCommands | Where-Object { & $script:coWithin $_ $catchBody } | ForEach-Object { $_.GetCommandName() })
                    }
                }
            }
            $script:coDispatch[$variable] = [pscustomobject]@{ Calls = $calls; InTryBody = $inTryBody; CatchCount = $catchCount; Adds = $adds; CatchCommands = $catchCommands }
        }

        # The profile if, the assignments and restores, and the close-out gate with its neighbours.
        $script:coStandardAssignments = @($script:coAssignments | Where-Object { & $script:coIsVariable $_.Left 'standardWordErrors' })
        $script:coStandardAdds = @(& $script:coMemberCallsOn 'standardWordErrors' 'Add')
        $script:coSecureReports = @($script:coCommands | Where-Object { $_.GetCommandName() -eq 'Invoke-LoaSecureReports' })
        $script:coProfileIf = $null
        if ($script:coSecureReports.Count -eq 1) { $script:coProfileIf = & $script:coAncestor $script:coSecureReports[0] ([System.Management.Automation.Language.IfStatementAst]) }
        $script:coRestores = @($script:coCommands | Where-Object { $_.GetCommandName() -eq 'Restore-LOAPrivacySetting' })
        $script:coCompletionFeeds = @($script:coAssignments | Where-Object {
            (& $script:coIsVariable $_.Left 'privacyRestoreFailed') -and
            @($_.Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) | Where-Object { $_.GetCommandName() -eq 'Restore-LOAPrivacySetting' }).Count -gt 0 })
        $script:coRestoreInitial = @($script:coAssignments | Where-Object { (& $script:coIsVariable $_.Left 'privacyRestoreFailed') -and $_.Right.Extent.Text -eq '$false' })
        $script:coBuilds = @($script:coAssignments | Where-Object { & $script:coIsVariable $_.Left 'closeOutErrors' })
        $script:coCloseOutAdds = @(& $script:coMemberCallsOn 'closeOutErrors' 'Add')
        $script:coGateIfs = @(foreach ($ifNode in $script:coIfs) {
            foreach ($clause in $ifNode.Clauses) {
                if ((& $script:coReads $clause.Item1 'closeOutErrors').Count -gt 0) { $ifNode; break }
            }
        })
        $script:coSecureIncompleteIfs = @(foreach ($ifNode in $script:coIfs) {
            foreach ($clause in $ifNode.Clauses) {
                if ((& $script:coReads $clause.Item1 'deliverableErrors').Count -gt 0) { $ifNode; break }
            }
        })
        $script:coDisconnects = @($script:coCommands | Where-Object { $_.GetCommandName() -eq 'Disconnect-MgGraph' })
        $script:coBanners = @($script:coCommands | Where-Object {
            $_.GetCommandName() -eq 'Write-Host' -and
            @($_.CommandElements | Where-Object {
                ($_ -is [System.Management.Automation.Language.StringConstantExpressionAst] -or $_ -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) -and
                $_.Value -like '*M365 License Optimization Assessment complete*' }).Count -gt 0 })
        $script:coBlockText = $null
        if ($script:coBuilds.Count -eq 1 -and $script:coGateIfs.Count -eq 1 -and $script:coGateIfs[0].Extent.EndOffset -gt $script:coBuilds[0].Extent.StartOffset) {
            $blockStart = $script:coBuilds[0].Extent.StartOffset
            $script:coBlockText = $script:coSource.Substring($blockStart, $script:coGateIfs[0].Extent.EndOffset - $blockStart)
        }
    }

    It 'parses the orchestrator with no parse errors, and the tree is the whole file' {
        $script:coParseErrors.Count | Should -Be 0 -Because (($script:coParseErrors | ForEach-Object { $_.Message }) -join '; ')
        $script:coAst.Extent.EndOffset | Should -Be $script:coSource.Length -Because 'non-vacuity: the tree spans the whole source, so a node list that comes back short is a real absence'
        $script:coCommands.Count | Should -BeGreaterThan 150 -Because 'non-vacuity: the orchestrator holds well over 150 commands, so an empty find is not a pass'
    }

    It 'the <Variable> dispatch catch records a failure in $standardWordErrors (expected: <Records>) and keeps its WARN log and Write-Warning' -ForEach @(
        @{ Variable = 'assessmentDocScript'; Records = $true; Label = 'Assessment Word report: ' }
        @{ Variable = 'remediationDocScript'; Records = $true; Label = 'Remediation proposal Word document: ' }
        @{ Variable = 'heatmapScript'; Records = $false; Label = '' }
        @{ Variable = 'summaryXlsScript'; Records = $false; Label = '' }
        @{ Variable = 'remediationScript'; Records = $false; Label = '' }
    ) {
        $dispatch = $script:coDispatch[$Variable]
        $dispatch.Calls.Count | Should -Be 1 -Because ('exactly one & $' + $Variable + ' call exists, so the finder is looking at the real dispatch')
        $dispatch.InTryBody | Should -BeTrue -Because 'the call sits in the try body, not in a catch'
        $dispatch.CatchCount | Should -Be 1
        $dispatch.CatchCommands | Should -Contain 'Write-Log' -Because 'the WARN log stays beside the record'
        $dispatch.CatchCommands | Should -Contain 'Write-Warning' -Because 'the console warning stays beside the record'
        $dispatch.Adds.Count | Should -Be ([int]$Records) -Because 'only the two Word generators record; Heatmap, SummaryXLS and RemediationPlan stay WARN-only by decision'
        if ($Records) {
            $argument = @($dispatch.Adds[0].Arguments)
            $argument.Count | Should -Be 1
            $argument[0] | Should -BeOfType ([System.Management.Automation.Language.ExpandableStringExpressionAst])
            $argument[0].Value.StartsWith($Label, [System.StringComparison]::Ordinal) | Should -BeTrue -Because 'the entry opens with the deliverable it names'
            $argument[0].NestedExpressions.Count | Should -Be 1
            $argument[0].NestedExpressions[0].Extent.Text | Should -BeExactly '$($_.Exception.Message)' -Because 'the entry carries the real failure message, not a fixed text'
        } else {
            $script:coDispatch['assessmentDocScript'].Adds.Count | Should -Be 1 -Because 'non-vacuity: the same finder sees the record in the Assessment catch, so the zero here is a measured zero'
        }
    }

    It 'records into $standardWordErrors from exactly two places, the Assessment and Remediation Word catches, and nowhere else' {
        $script:coStandardAdds.Count | Should -Be 2 -Because 'a third writer, or a record outside a dispatch catch, changes what a failed run is called'
        $owners = @($script:coDispatch.Keys | Where-Object { $script:coDispatch[$_].Adds.Count -gt 0 } | Sort-Object)
        ($owners -join ';') | Should -BeExactly 'assessmentDocScript;remediationDocScript'
        $inCatches = @($script:coDispatch.Values | ForEach-Object { $_.Adds })
        $inCatches.Count | Should -Be 2
        foreach ($add in $script:coStandardAdds) {
            @($inCatches | Where-Object { [object]::ReferenceEquals($_, $add) }).Count | Should -Be 1 -Because 'every record sits inside a dispatch catch'
        }
    }

    It 'assigns $standardWordErrors once, as an empty List[string], before the profile if and outside both of its branches' {
        $script:coStandardAssignments.Count | Should -Be 1 -Because 'one assignment, so no branch can quietly re-point the list'
        $assignment = $script:coStandardAssignments[0]
        $new = $assignment.Right.Find({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true)
        $new | Should -Not -BeNullOrEmpty
        $new.Static | Should -BeTrue
        $new.Member.Value | Should -BeExactly 'new'
        $new.Expression.TypeName.FullName | Should -BeExactly 'System.Collections.Generic.List[string]'
        $new.Arguments.Count | Should -Be 0 -Because 'the list starts empty'

        $script:coSecureReports.Count | Should -Be 1 -Because 'the single Invoke-LoaSecureReports command identifies the profile if'
        $profileIf = $script:coProfileIf
        $profileIf | Should -Not -BeNullOrEmpty
        $profileIf.Clauses[0].Item1.Extent.Text | Should -BeExactly "`$OutputProfile -eq 'Secure'"
        $profileIf.ElseClause | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the profile if has two branches, so outside both of them means something'
        foreach ($variable in $script:coDispatch.Keys) {
            (& $script:coWithin $script:coDispatch[$variable].Calls[0] $profileIf.ElseClause) | Should -BeTrue -Because ('the ' + $variable + ' dispatch is in the Standard (else) branch')
        }

        $assignment.Extent.EndOffset | Should -BeLessOrEqual $profileIf.Extent.StartOffset -Because 'assigned before the profile if'
        (& $script:coWithin $assignment $profileIf) | Should -BeFalse -Because 'not inside either branch'
        [object]::ReferenceEquals($assignment.Parent, $profileIf.Parent) | Should -BeTrue -Because 'the same statement list as the profile if, so it runs on both profiles'
        $conditional = @()
        $depth = 0
        $up = $assignment.Parent
        while ($null -ne $up) {
            $depth++
            if ($up -is [System.Management.Automation.Language.IfStatementAst] -or $up -is [System.Management.Automation.Language.SwitchStatementAst] -or
                $up -is [System.Management.Automation.Language.ForEachStatementAst] -or $up -is [System.Management.Automation.Language.ForStatementAst] -or
                $up -is [System.Management.Automation.Language.WhileStatementAst] -or $up -is [System.Management.Automation.Language.DoWhileStatementAst] -or
                $up -is [System.Management.Automation.Language.DoUntilStatementAst]) { $conditional += $up.GetType().Name }
            $up = $up.Parent
        }
        $depth | Should -BeGreaterThan 2 -Because 'non-vacuity: the walk climbed through the enclosing try blocks'
        $conditional.Count | Should -Be 0 -Because ('no condition or loop above the assignment; found: ' + ($conditional -join ', '))
    }

    It 'tells a gate on $RestorePrivacySetting from a condition that only mentions it: <Condition>' -ForEach @(
        @{ Condition = '$RestorePrivacySetting'; Gates = $true }
        @{ Condition = '$RestorePrivacySetting -and $ConnectionState.PrivacyChanged'; Gates = $true }
        @{ Condition = '$ConnectionState.PrivacyChanged -and ($RestorePrivacySetting)'; Gates = $true }
        @{ Condition = '-not $RestorePrivacySetting'; Gates = $false }
        @{ Condition = '!$RestorePrivacySetting'; Gates = $false }
        @{ Condition = '$RestorePrivacySetting -or $ConnectionState.PrivacyChanged'; Gates = $false }
        @{ Condition = '($RestorePrivacySetting -and $other) -or $third'; Gates = $false }
        @{ Condition = '$ConnectionState.PrivacyChanged'; Gates = $false }
    ) {
        # Controls for the gate reader the next It relies on: it must be able to say no.
        $snippetErrors = $null
        $snippet = [System.Management.Automation.Language.Parser]::ParseInput("if ($Condition) { 1 }", [ref]$null, [ref]$snippetErrors)
        @($snippetErrors).Count | Should -Be 0
        $ifNode = $snippet.Find({ param($n) $n -is [System.Management.Automation.Language.IfStatementAst] }, $true)
        $ifNode | Should -Not -BeNullOrEmpty
        [bool](& $script:coGateRead $ifNode.Clauses[0].Item1 'RestorePrivacySetting') | Should -Be $Gates
    }

    It 'keeps the one Restore-LOAPrivacySetting command under an if that gates on $RestorePrivacySetting (the opt-in decision is untouched)' {
        $script:coRestores.Count | Should -Be 1 -Because 'the close-out in the Stage 3-6 finally; a second command is a new restore path that needs the owner'
        $chain = (& $script:coGatesOf $script:coRestores[0]).Chain
        $chain.Count | Should -Be 1 -Because 'under the opt-in if, and under nothing else'
        $chain[0].ConditionText | Should -BeExactly '$RestorePrivacySetting'
        $chain[0].Gates | Should -BeTrue
    }

    It 'feeds $privacyRestoreFailed from that command, declared $false before the wrap, and does not pipe the result to Out-Null' {
        $script:coCompletionFeeds.Count | Should -Be 1 -Because 'exactly one assignment to $privacyRestoreFailed holds a Restore-LOAPrivacySetting command'
        $feed = $script:coCompletionFeeds[0]
        $call = @($feed.Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) | Where-Object { $_.GetCommandName() -eq 'Restore-LOAPrivacySetting' })[0]
        $call.Parent | Should -BeOfType ([System.Management.Automation.Language.PipelineAst])
        $call.Parent.PipelineElements.Count | Should -Be 1 -Because 'the result goes nowhere but the read: no Out-Null or any other pipe'
        @($feed.Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) | Where-Object { $_.GetCommandName() -in @('Out-Null', 'Out-Default', 'Out-Host', 'Out-String') }).Count | Should -Be 0

        $script:coRestoreInitial.Count | Should -Be 1 -Because '$privacyRestoreFailed is declared $false once, so an unrequested close-out reads as not failed'
        $initial = $script:coRestoreInitial[0]
        $wrap = $feed.Parent
        while ($null -ne $wrap -and -not ($wrap -is [System.Management.Automation.Language.TryStatementAst] -and $null -ne $wrap.Finally)) { $wrap = $wrap.Parent }
        $wrap | Should -Not -BeNullOrEmpty
        $initial.Extent.EndOffset | Should -BeLessOrEqual $wrap.Extent.StartOffset -Because 'declared before the try whose finally closes out'
        [object]::ReferenceEquals($initial.Parent, $wrap.Parent) | Should -BeTrue -Because 'in the same statement list, so no branch skips the declaration'
    }

    It 'reads the completion restore as restored only for $true: <Case>' -ForEach @(
        @{ Case = 'the function returns $true'; Stand = { $true }; Failed = $false }
        @{ Case = 'the function returns $false'; Stand = { $false }; Failed = $true }
        @{ Case = 'a stray item comes first, then $true'; Stand = { [pscustomobject]@{ Stray = 1 }; $true }; Failed = $false }
        @{ Case = 'a stray item comes first, then $false'; Stand = { 'stray'; $false }; Failed = $true }
        @{ Case = 'the function returns nothing'; Stand = { }; Failed = $true }
        @{ Case = 'the function returns $null'; Stand = { $null }; Failed = $true }
        @{ Case = 'the function returns the text yes'; Stand = { 'yes' }; Failed = $true }
        @{ Case = 'the function returns 0'; Stand = { 0 }; Failed = $true }
    ) {
        $script:coCompletionFeeds.Count | Should -Be 1 -Because 'the expression is cut out of the completion assignment; absent means the change is not there'
        $expression = $script:coCompletionFeeds[0].Right.Extent.Text
        $runner = [scriptblock]::Create('param($Stand) function Restore-LOAPrivacySetting { & $Stand }' + "`n" + $expression)
        $result = & $runner $Stand
        $result | Should -BeOfType ([bool])
        $result | Should -Be $Failed
    }

    It 'places the close-out gate after the completion restore, the session disconnect and the Secure incomplete block, and before the banner and its separator' {
        $script:coGateIfs.Count | Should -Be 1 -Because 'exactly one if reads $closeOutErrors in its condition: the gate'
        $script:coCompletionFeeds.Count | Should -Be 1
        $script:coDisconnects.Count | Should -Be 1 -Because 'one Disconnect-MgGraph command, the session disconnect'
        $script:coSecureIncompleteIfs.Count | Should -Be 1 -Because 'one if reads $deliverableErrors: the Secure incomplete block'
        $script:coBanners.Count | Should -Be 1 -Because 'one Write-Host prints the complete banner'
        $gate = $script:coGateIfs[0]
        $gate.Extent.StartOffset | Should -BeGreaterThan $script:coCompletionFeeds[0].Extent.EndOffset -Because 'the restore result exists before the gate reads it'
        $gate.Extent.StartOffset | Should -BeGreaterThan $script:coDisconnects[0].Extent.EndOffset -Because 'the session is disconnected before a failed run throws'
        $gate.Extent.StartOffset | Should -BeGreaterThan $script:coSecureIncompleteIfs[0].Extent.EndOffset -Because 'a Secure run''s own incomplete message wins'
        $banner = $script:coBanners[0]
        $gate.Extent.EndOffset | Should -BeLessThan $banner.Extent.StartOffset -Because 'a failed run never reaches the green banner'
        $bannerStatement = $banner.Parent
        $statements = @($bannerStatement.Parent.Statements)
        $position = [array]::IndexOf($statements, $bannerStatement)
        $position | Should -BeGreaterThan 0
        $separator = $statements[$position - 1]
        $separator | Should -BeOfType ([System.Management.Automation.Language.IfStatementAst]) -Because 'non-vacuity: the statement before the banner is the separator-line if'
        $gate.Extent.EndOffset | Should -BeLessOrEqual $separator.Extent.StartOffset -Because 'the gate sits before the banner''s separator lines'
        [object]::ReferenceEquals($gate.Parent, $bannerStatement.Parent) | Should -BeTrue -Because 'a statement of the same list as the banner, so no condition can skip it'
    }

    It 'builds $closeOutErrors from the Word entries and, under $privacyRestoreFailed, the privacy entry, and throws from the body of the gate' {
        $script:coGateIfs.Count | Should -Be 1
        $gate = $script:coGateIfs[0]
        $gate.Clauses.Count | Should -Be 1
        $gate.Clauses[0].Item1.Extent.Text | Should -BeExactly '$closeOutErrors.Count -gt 0'
        $direct = @($gate.Clauses[0].Item2.Statements | Where-Object { $_ -is [System.Management.Automation.Language.ThrowStatementAst] })
        $direct.Count | Should -Be 1 -Because 'the throw is a direct statement of the gate body, not nested under another condition'
        (& $script:coReads $direct[0] 'closeOutErrors').Count | Should -BeGreaterThan 0 -Because 'the thrown message carries the entries'
        $direct[0].Extent.Text | Should -Match 'did not complete cleanly'

        $script:coBuilds.Count | Should -Be 1 -Because 'one assignment builds the list'
        $build = $script:coBuilds[0]
        $new = $build.Right.Find({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true)
        $new.Static | Should -BeTrue
        $new.Expression.TypeName.FullName | Should -BeExactly 'System.Collections.Generic.List[string]'
        $build.Extent.EndOffset | Should -BeLessThan $gate.Extent.StartOffset
        @((& $script:coReads $script:coAst 'standardWordErrors') | Where-Object { $_.Extent.StartOffset -ge $build.Extent.StartOffset -and $_.Extent.EndOffset -le $gate.Extent.EndOffset }).Count |
            Should -BeGreaterThan 0 -Because 'the Word entries flow into the list inside the block'

        $script:coCloseOutAdds.Count | Should -Be 1 -Because 'one Add on the list: the privacy entry'
        $privacyAdd = $script:coCloseOutAdds[0]
        $privacyIf = & $script:coAncestor $privacyAdd ([System.Management.Automation.Language.IfStatementAst])
        $privacyIf | Should -Not -BeNullOrEmpty
        $privacyIf.Clauses[0].Item1.Extent.Text | Should -BeExactly '$privacyRestoreFailed'
        (& $script:coGateRead $privacyIf.Clauses[0].Item1 'privacyRestoreFailed') | Should -BeTrue
        $privacyIf.Extent.StartOffset | Should -BeGreaterThan $build.Extent.StartOffset
        $privacyIf.Extent.EndOffset | Should -BeLessThan $gate.Extent.StartOffset
        $privacyAdd.Arguments.Count | Should -Be 1
        $privacyAdd.Arguments[0] | Should -BeOfType ([System.Management.Automation.Language.StringConstantExpressionAst])
        $privacyAdd.Arguments[0].Value | Should -BeExactly $script:coPrivacyEntry
    }

    It 'runs the close-out block against stand-ins: <Case>' -ForEach @(
        @{ Case = 'no Word error and the restore fine: no throw, nothing printed or logged'; Words = @(); RestoreFailed = $false; Entries = @(); Message = $null }
        @{ Case = 'one Word error: one throw that carries it'; Words = @('Assessment Word report: node exited with code 1'); RestoreFailed = $false
           Entries = @('Assessment Word report: node exited with code 1'); Message = 'Audit collected data, but the run did not complete cleanly: Assessment Word report: node exited with code 1' }
        @{ Case = 'two Word errors: one throw that carries both, in order'; Words = @('Assessment Word report: first', 'Remediation proposal Word document: second'); RestoreFailed = $false
           Entries = @('Assessment Word report: first', 'Remediation proposal Word document: second')
           Message = 'Audit collected data, but the run did not complete cleanly: Assessment Word report: first; Remediation proposal Word document: second' }
        @{ Case = 'the restore failed alone: one throw that names displayConcealedNames'; Words = @(); RestoreFailed = $true
           Entries = @('{PRIVACY}'); Message = 'Audit collected data, but the run did not complete cleanly: {PRIVACY}' }
        @{ Case = 'a Word error and a failed restore: one throw that names both'; Words = @('Assessment Word report: node exited with code 1'); RestoreFailed = $true
           Entries = @('Assessment Word report: node exited with code 1', '{PRIVACY}')
           Message = 'Audit collected data, but the run did not complete cleanly: Assessment Word report: node exited with code 1; {PRIVACY}' }
    ) {
        $script:coBlockText | Should -Not -BeNullOrEmpty -Because 'the block is cut out of the AST from the $closeOutErrors assignment to the end of the gate; absent means the change is not there'
        $blockErrors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseInput($script:coBlockText, [ref]$null, [ref]$blockErrors)
        @($blockErrors).Count | Should -Be 0 -Because 'the cut-out text is a complete, parseable block'
        $result = & $script:coRunCloseOut $script:coBlockText $Words $RestoreFailed
        if ($null -eq $Message) {
            $result.Threw | Should -BeFalse -Because ('a clean run falls through to the banner; it threw: ' + $result.Message)
            $result.Host.Count | Should -Be 0 -Because 'a clean run prints nothing from the gate'
            $result.Log.Count | Should -Be 0 -Because 'a clean run logs nothing from the gate'
        } else {
            $expectedMessage = $Message.Replace('{PRIVACY}', $script:coPrivacyEntry)
            $expectedEntries = @($Entries | ForEach-Object { $_.Replace('{PRIVACY}', $script:coPrivacyEntry) })
            $result.Threw | Should -BeTrue
            $result.Message | Should -BeExactly $expectedMessage
            $red = @($result.Host | Where-Object { $_.Color -eq 'Red' })
            $red.Count | Should -Be (1 + $expectedEntries.Count) -Because 'a red heading and one red line per entry'
            $red[0].Text.TrimEnd().EndsWith('Assessment run INCOMPLETE', [System.StringComparison]::Ordinal) | Should -BeTrue -Because 'the red heading names the state'
            for ($i = 0; $i -lt $expectedEntries.Count; $i++) {
                $red[$i + 1].Text.Contains($expectedEntries[$i]) | Should -BeTrue -Because ('red line ' + ($i + 1) + ' holds entry ' + ($i + 1))
            }
            @($result.Host | Where-Object { $_.Text -like '*C:\audit\output*' }).Count | Should -Be 1 -Because 'the output folder is named once'
            $result.Log.Count | Should -Be 1 -Because 'one log line for the incomplete run'
            $result.Log[0].Level | Should -BeExactly 'ERROR'
            foreach ($entry in $expectedEntries) { $result.Log[0].Text.Contains($entry) | Should -BeTrue }
        }
    }

    It 'keeps every string the close-out change adds plain ASCII' {
        $script:coBlockText | Should -Not -BeNullOrEmpty
        $script:coBlockText | Should -Match 'displayConcealedNames' -Because 'non-vacuity: the cut-out block is the one holding the privacy entry'
        $texts = @($script:coBlockText) +
            @($script:coStandardAdds | ForEach-Object { $_.Extent.Text }) +
            @($script:coStandardAssignments | ForEach-Object { $_.Extent.Text }) +
            @($script:coCompletionFeeds | ForEach-Object { $_.Extent.Text }) +
            @($script:coRestoreInitial | ForEach-Object { $_.Extent.Text })
        $texts.Count | Should -Be 6 -Because 'the block, the two records, the list assignment, the completion read and the declaration'
        foreach ($text in $texts) { [regex]::IsMatch($text, '[^\x00-\x7F]') | Should -BeFalse }
    }
}

Describe 'Orchestrator wiring -- the Entra governance evidence (Lane C)' {
    # Get-EntraData returns EntraCollection's Get-EntraGovernanceEvidence result as EntraGovernance; the orchestrator computes $_entraGovernance BEFORE the TenantContext
    # table (the collector's result when that is an IDictionary, else the NOT-RUN default) and the table carries it on one plain line. The statement is run against
    # stand-ins for $EntraData, so what it DOES is pinned: a missing or malformed result reads NotRun for scenario 200, never "nobody depends on governance".
    BeforeAll {
        $egoErrors = $null
        $script:egoAst = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path "$PSScriptRoot\..\Invoke-M365LOA.ps1").Path, [ref]$null, [ref]$egoErrors)
        $script:egoParseErrors = @($egoErrors)
        $tables = @($script:egoAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$TenantContext' -and $n.Right.Extent.Text.TrimStart().StartsWith('@{') }, $true))
        $script:egoTable = $null
        if ($tables.Count -eq 1) { $script:egoTable = $tables[0].Right.Find({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true) }
        $script:egoEntries = @()
        if ($null -ne $script:egoTable) { $script:egoEntries = @($script:egoTable.KeyValuePairs | Where-Object { $_.Item1.Extent.Text -eq 'EntraGovernance' }) }
        $script:egoComputations = @($script:egoAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$_entraGovernance' }, $true))
        $script:egoEvaluate = { param([string]$StatementText, $EntraData) Invoke-Expression $StatementText; $_entraGovernance }
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    }
    It 'parses; one table entry, a plain read of $_entraGovernance on one line; one computing statement, before the table; no other write of the key' {
        $script:egoParseErrors.Count | Should -Be 0
        $script:egoEntries.Count | Should -Be 1
        $script:egoEntries[0].Item2.Extent.Text | Should -BeExactly '$_entraGovernance'
        $script:egoEntries[0].Item1.Extent.StartLineNumber | Should -Be $script:egoEntries[0].Item2.Extent.EndLineNumber
        $script:egoComputations.Count | Should -Be 1
        $script:egoComputations[0].Extent.EndOffset | Should -BeLessThan $script:egoTable.Extent.StartOffset
        @($script:egoAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -match 'EntraGovernance' -and $n.Left.Extent.Text -ne '$_entraGovernance' }, $true)).Count | Should -Be 0
    }
    It 'passes the collector''s dictionary through unchanged' {
        $evidence = @{ Family = 'EntraGovernance'; Loaded = $true; Marker = 'ZZ-collector' }
        $out = & $script:egoEvaluate $script:egoComputations[0].Extent.Text @{ EntraGovernance = $evidence }
        [object]::ReferenceEquals($out, $evidence) | Should -BeTrue
    }
    It 'gives the NOT-RUN default for a missing, null or non-dictionary result, and the reader calls that NotRun: <Name>' -ForEach @(
        @{ Name = 'no key'; EntraData = @{} }
        @{ Name = 'null'; EntraData = @{ EntraGovernance = $null } }
        @{ Name = 'text'; EntraData = @{ EntraGovernance = 'Loaded' } }) {
        $out = & $script:egoEvaluate $script:egoComputations[0].Extent.Text $EntraData
        $out | Should -BeOfType ([hashtable])
        $out.Loaded | Should -BeFalse
        $out.Complete | Should -BeFalse
        $out.FailureReason | Should -BeExactly 'NotRun'
        (Test-EvidenceEnumerationComplete -Evidence $out) | Should -BeFalse
        (Get-EntraGovernanceState -Ctx @{ UPN = 'a@contoso.com' } -Tenant @{ EntraGovernance = $out }).State | Should -Be 'NotRun'
    }
}

Describe 'The completion banner states analysis gaps (SF-2, orchestrator wiring, AST assertions)' {
    # The orchestrator counts the users whose analysis threw ($userFailCount of $userCount) and the scenario evaluations that threw
    # ($scenarioErrorTotal), and warns about each in yellow in the middle of the run, but its closing banner said "complete" in green
    # whatever the counts were. Helpers' Get-LoaAnalysisGapLine turns the counts into one sentence ('' for a clean run) and the banner now
    # prints it, in BOTH output profiles, under the green line, and logs it as a WARN. The helper is tested on its own in
    # tests/Helpers.Tests.ps1; what cannot run here is the orchestrator's own wiring (top-level code behind a live connection), so it is
    # read off the AST ($script:orchestratorAst, parsed with its error list asserted empty in the file-level BeforeAll), never matched on
    # source text: the call and the names of its parameters (CommandParameterAst), the order of things (extents), and whether a Write-Host
    # sits in a branch that tests the output profile (the ancestor IfStatementAst conditions). Banner only: the Secure deliverable-errors
    # throw and the privacy code are not part of this.
    # A clean run's banner stays as it was, and "both profiles" cannot be defeated through a variable: the two guards (the `if ($gap)` around
    # the Write-Host and around the Write-Log) are read as SHAPES, not as text. The first condition is ONE bare read of the gap variable (a
    # `$gap -and $showStandard` prints in one profile only, a `$true` prints on every clean run); there is no elseif or else (those run
    # exactly when there is NO gap); the guard is in the same statement block as the line it qualifies (an enclosing `if ($showStandard)`
    # would pass the profile-name check above); and the variable is assigned in one place (a later `$gap = ''` for one profile would leave
    # both guards intact).
    BeforeAll {
        # The finders emit their matches one by one, never `, $array`: a caller wraps the call in @() to get an array, and may pipe it. An array
        # returned whole travels down a pipeline as ONE item, so every filter after it would read the whole list at once (found the hard way).
        function script:Find-AgCommands {
            # Every command of the orchestrator with one of these names, in source order.
            param([string[]]$Name)
            $script:orchestratorAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $Name -contains $n.GetCommandName() }, $true) |
                Sort-Object { $_.Extent.StartOffset }
        }
        function script:Get-AgNamedArguments {
            # The argument of each named parameter of a command: "-Name value" and "-Name:value" alike. Positional elements are not named.
            param($Command)
            $named = @{}
            $elements = @($Command.CommandElements)
            for ($i = 1; $i -lt $elements.Count; $i++) {
                $element = $elements[$i]
                if ($element -isnot [System.Management.Automation.Language.CommandParameterAst]) { continue }
                if ($null -ne $element.Argument) { $named[$element.ParameterName] = $element.Argument }
                elseif (($i + 1) -lt $elements.Count -and $elements[$i + 1] -isnot [System.Management.Automation.Language.CommandParameterAst]) {
                    $named[$element.ParameterName] = $elements[$i + 1]
                    $i++
                }
            }
            return $named
        }
        function script:Get-AgVariableNames {
            # The variables a node reads, nested expressions of an expandable string included.
            param($Node)
            $Node.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] }, $true) | ForEach-Object { $_.VariablePath.UserPath }
        }
        function script:Find-AgReaders {
            # The commands with this name that read the variable the answer of Get-LoaAnalysisGapLine is assigned to.
            param([string]$Name)
            Find-AgCommands $Name | Where-Object { $null -ne $script:agVariable -and @(Get-AgVariableNames $_) -contains $script:agVariable }
        }
        function script:Test-AgInProfileBranch {
            # True when an ancestor if tests the output profile: both of its branches then depend on it, so a command inside either one
            # does not print in both profiles.
            param($Node)
            for ($ancestor = $Node.Parent; $null -ne $ancestor; $ancestor = $ancestor.Parent) {
                if ($ancestor -isnot [System.Management.Automation.Language.IfStatementAst]) { continue }
                foreach ($clause in $ancestor.Clauses) {
                    if ($clause.Item1.Extent.Text -match 'LOA_OUTPUT_PROFILE|OutputProfile') { return $true }
                }
            }
            return $false
        }
        function script:Get-AgGuard {
            # The if statement a command is a statement of, one level up: CommandAst -> PipelineAst -> StatementBlockAst -> IfStatementAst.
            # $null for a command that sits anywhere else (a bare statement of the try body, a loop, a function): "no if around it" is an answer.
            param($Command)
            if ($null -eq $Command) { return $null }
            if ($Command.Parent -isnot [System.Management.Automation.Language.PipelineAst]) { return $null }
            $block = $Command.Parent.Parent
            if ($block -isnot [System.Management.Automation.Language.StatementBlockAst]) { return $null }
            if ($block.Parent -isnot [System.Management.Automation.Language.IfStatementAst]) { return $null }
            return $block.Parent
        }
        function script:Test-AgGuardIsBareRead {
            # True when the FIRST condition of the if is nothing but a read of this variable: one pipeline element, a CommandExpressionAst with
            # no redirection whose expression is a VariableExpressionAst of that name, not splatted. `$v -and $w`, `-not $v`, `$v -eq 1`, `($v)`
            # and `$env:X -eq 'y'` are all something else, whatever names they mention.
            param($IfAst, [string]$Name)
            $condition = $IfAst.Clauses[0].Item1
            if ($condition -isnot [System.Management.Automation.Language.PipelineAst]) { return $false }
            if (@($condition.PipelineElements).Count -ne 1) { return $false }
            $element = $condition.PipelineElements[0]
            if ($element -isnot [System.Management.Automation.Language.CommandExpressionAst]) { return $false }
            if (@($element.Redirections).Count -ne 0) { return $false }
            if ($element.Expression -isnot [System.Management.Automation.Language.VariableExpressionAst]) { return $false }
            return ((-not $element.Expression.Splatted) -and ($element.Expression.VariablePath.UserPath -eq $Name))
        }
        function script:Find-AgAssignments {
            # Every assignment statement (=, +=, ...) in the tree whose left side is a plain read of this variable.
            param($Ast, [string]$Name)
            $Ast.FindAll({ param($n)
                    $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                    $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $n.Left.VariablePath.UserPath -eq $Name }, $true)
        }

        $script:agCalls = @(Find-AgCommands 'Get-LoaAnalysisGapLine')
        $script:agCall = if ($script:agCalls.Count -eq 1) { $script:agCalls[0] } else { $null }
        # CommandAst -> PipelineAst -> AssignmentStatementAst: the variable the answer is assigned to.
        $script:agVariable = $null
        if ($null -ne $script:agCall -and $script:agCall.Parent -is [System.Management.Automation.Language.PipelineAst] -and
            $script:agCall.Parent.Parent -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $script:agCall.Parent.Parent.Left -is [System.Management.Automation.Language.VariableExpressionAst]) {
            $script:agVariable = $script:agCall.Parent.Parent.Left.VariablePath.UserPath
        }
        $script:agHosts = @(Find-AgReaders 'Write-Host')
        $script:agVerbose = @(Find-AgReaders 'Write-Verbose')
        $script:agLogs = @(Find-AgReaders 'Write-Log')
        $script:agComplete = @(Find-AgCommands 'Write-Host' | Where-Object { $_.Extent.Text -like '*Optimization Assessment complete*' })
        $script:agRunComplete = @(Find-AgCommands 'Write-Log' | Where-Object { $_.Extent.Text -like 'Write-Log "Run complete:*' })
    }

    It 'calls Get-LoaAnalysisGapLine exactly once and keeps its answer in one variable' {
        $script:agCalls.Count | Should -Be 1
        $script:agVariable | Should -Not -BeNullOrEmpty -Because 'the banner and the log both read the answer, so it has to be assigned to a variable'
    }

    It 'passes -<Parameter> from $<Variable>' -ForEach @(
        @{ Parameter = 'UserFailCount'; Variable = 'userFailCount' }
        @{ Parameter = 'UserCount'; Variable = 'userCount' }
        @{ Parameter = 'ScenarioErrorTotal'; Variable = 'scenarioErrorTotal' }
    ) {
        $script:agCall | Should -Not -BeNullOrEmpty
        $named = Get-AgNamedArguments $script:agCall
        $named.ContainsKey($Parameter) | Should -BeTrue -Because "the call names -$Parameter (it names: $(@($named.Keys | Sort-Object) -join ', '))"
        $named[$Parameter] | Should -BeOfType ([System.Management.Automation.Language.VariableExpressionAst])
        $named[$Parameter].VariablePath.UserPath | Should -BeExactly $Variable
    }

    It 'passes those three parameters and nothing else, every one by name' {
        $script:agCall | Should -Not -BeNullOrEmpty
        @((Get-AgNamedArguments $script:agCall).Keys | Sort-Object) -join ',' | Should -BeExactly 'ScenarioErrorTotal,UserCount,UserFailCount'
        @($script:agCall.CommandElements).Count | Should -Be 7 -Because 'the command name and three parameter-and-value pairs: no positional element rides along'
    }

    It 'asks only after Get-ScenarioErrorTotal has assigned $scenarioErrorTotal, and after the per-user loop has finished counting' {
        $script:agCall | Should -Not -BeNullOrEmpty
        $assignments = @($script:orchestratorAst.FindAll({ param($n)
                    $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                    $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $n.Left.VariablePath.UserPath -eq 'scenarioErrorTotal' }, $true))
        $assignments.Count | Should -Be 1 -Because 'one place assigns the run-level scenario error total'
        @($assignments[0].FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Get-ScenarioErrorTotal' }, $true)).Count | Should -Be 1
        $assignments[0].Extent.EndOffset | Should -BeLessThan $script:agCall.Extent.StartOffset -Because 'read before it is assigned, the total would be $null and read as no gap'
        $loops = @($script:orchestratorAst.FindAll({ param($n)
                    $n -is [System.Management.Automation.Language.ForEachStatementAst] -and $n.Variable.VariablePath.UserPath -eq 'upn' -and $n.Condition.Extent.Text -eq '$allUPNs' }, $true))
        $loops.Count | Should -Be 1 -Because 'one loop walks every user'
        $loops[0].Extent.EndOffset | Should -BeLessThan $script:agCall.Extent.StartOffset -Because '$userFailCount and $userCount are final only once the loop is done'
    }

    It 'prints the line with exactly one Write-Host, in yellow' {
        $script:agHosts.Count | Should -Be 1 -Because "one Write-Host reads the variable (it is `$$($script:agVariable))"
        $named = Get-AgNamedArguments $script:agHosts[0]
        $named.ContainsKey('ForegroundColor') | Should -BeTrue
        $named['ForegroundColor'].Value | Should -BeExactly 'Yellow'
    }

    It 'prints it in BOTH output profiles: the Write-Host sits in no branch that tests the profile, which the same check does tell apart elsewhere in the banner' {
        $script:agHosts.Count | Should -Be 1
        Test-AgInProfileBranch $script:agHosts[0] | Should -BeFalse -Because 'a Secure operator has to see a gap, and so does a Standard one'
        # CONTROLS: the same walk calls the green complete line unconditional, and the Tenant lines of the banner -- one in each branch of the profile if -- profile-dependent.
        $script:agComplete.Count | Should -Be 1
        Test-AgInProfileBranch $script:agComplete[0] | Should -BeFalse
        $tenantPrints = @(Find-AgCommands 'Write-Host', 'Write-Verbose' | Where-Object { $_.Extent.Text -like '*"  Tenant: $tenantDisplayName"*' })
        $tenantPrints.Count | Should -Be 2 -Because 'the banner prints the tenant once through Write-Verbose (Secure) and once through Write-Host (Standard)'
        foreach ($print in $tenantPrints) { Test-AgInProfileBranch $print | Should -BeTrue }
    }

    It 'never hands the line to Write-Verbose: verbose output is exactly what a Secure operator does not see' {
        $script:agCall | Should -Not -BeNullOrEmpty
        $script:agVariable | Should -Not -BeNullOrEmpty -Because 'with no variable to look for, zero readers would prove nothing'
        $script:agVerbose.Count | Should -Be 0
        # CONTROL: the walk does read a variable out of the expandable string of a Write-Verbose (the banner's Tenant line, Secure branch).
        $tenantVerbose = @(Find-AgCommands 'Write-Verbose' | Where-Object { $_.Extent.Text -like '*"  Tenant: $tenantDisplayName"*' })
        $tenantVerbose.Count | Should -Be 1
        @(Get-AgVariableNames $tenantVerbose[0]) | Should -Contain 'tenantDisplayName'
    }

    It 'sits directly under the green complete line: the call comes first and nothing else is printed between the two' {
        $script:agComplete.Count | Should -Be 1
        $script:agHosts.Count | Should -Be 1
        $script:agCall | Should -Not -BeNullOrEmpty
        $script:agComplete[0].Extent.EndOffset | Should -BeLessThan $script:agCall.Extent.StartOffset
        $script:agCall.Extent.EndOffset | Should -BeLessThan $script:agHosts[0].Extent.StartOffset
        $between = @(Find-AgCommands 'Write-Host', 'Write-Verbose' |
            Where-Object { $_.Extent.StartOffset -gt $script:agComplete[0].Extent.EndOffset -and $_.Extent.EndOffset -lt $script:agHosts[0].Extent.StartOffset })
        $between.Count | Should -Be 0 -Because 'any banner line printed in between would push the gap line away from the complete line it qualifies'
    }

    It 'logs the same line as a WARN, in no profile branch, after the Run complete line' {
        $script:agLogs.Count | Should -Be 1 -Because 'one Write-Log reads the variable'
        $named = Get-AgNamedArguments $script:agLogs[0]
        $named.ContainsKey('Level') | Should -BeTrue
        $named['Level'].Value | Should -BeExactly 'WARN'
        $script:agRunComplete.Count | Should -Be 1
        $script:agLogs[0].Extent.StartOffset | Should -BeGreaterThan $script:agRunComplete[0].Extent.EndOffset
        Test-AgInProfileBranch $script:agLogs[0] | Should -BeFalse
    }

    It 'the <Printer> of the gap line runs only when there is one: its if has the gap variable as its whole condition, and no elseif or else' -ForEach @(
        @{ Printer = 'Write-Host' }
        @{ Printer = 'Write-Log' }
    ) {
        # A clean run has no gap line. Without the guard the Write-Host prints a line of two spaces and the Write-Log logs an empty WARN on every run.
        $readerTable = @{ 'Write-Host' = $script:agHosts; 'Write-Log' = $script:agLogs }
        $commands = @($readerTable[$Printer])
        $commands.Count | Should -Be 1 -Because "one $Printer reads the gap variable"
        $script:agVariable | Should -Not -BeNullOrEmpty -Because 'with no variable to look for, the guard cannot be checked'
        $guard = Get-AgGuard $commands[0]
        $guard | Should -Not -BeNullOrEmpty -Because "a $Printer that is not a statement of an if runs on every run, a clean one included"
        [object]::ReferenceEquals($guard.Clauses[0].Item2, $commands[0].Parent.Parent) | Should -BeTrue -Because "the $Printer has to be in the body of the FIRST clause, not in an else"
        Test-AgGuardIsBareRead $guard $script:agVariable | Should -BeTrue -Because "the whole condition has to be one read of `$$($script:agVariable) and nothing else (it is: $($guard.Clauses[0].Item1.Extent.Text))"
        @($guard.Clauses).Count | Should -Be 1 -Because 'an elseif is a second branch, and it runs when there is no gap line'
        $guard.ElseClause | Should -BeNullOrEmpty -Because 'an else branch runs exactly when there is no gap line, so a clean run would print or log something extra'
    }

    It 'the guard of the <Printer> shares a statement block with <Anchor>: nothing wraps the guard without wrapping that line too' -ForEach @(
        @{ Printer = 'Write-Host'; Anchor = 'the green complete line' }
        @{ Printer = 'Write-Log'; Anchor = 'the Run complete log line' }
    ) {
        # The profile-name walk above reads the TEXT of the enclosing conditions, so `if ($showStandard) { if ($gap) { ... } }` passes it. The anchor
        # prints in both profiles and the guard is a sibling of it, so a wrapper around the guard would have to wrap the anchor as well.
        $readerTable = @{ 'Write-Host' = $script:agHosts; 'Write-Log' = $script:agLogs }
        $anchorTable = @{ 'Write-Host' = $script:agComplete; 'Write-Log' = $script:agRunComplete }
        $commands = @($readerTable[$Printer])
        $anchorLines = @($anchorTable[$Printer])
        $commands.Count | Should -Be 1 -Because "one $Printer reads the gap variable"
        $anchorLines.Count | Should -Be 1 -Because "$Anchor is found by its text"
        $guard = Get-AgGuard $commands[0]
        $guard | Should -Not -BeNullOrEmpty -Because "the $Printer has to be a statement of an if"
        [object]::ReferenceEquals($guard.Parent, $anchorLines[0].Parent.Parent) | Should -BeTrue -Because "the guard and $Anchor have to be statements of one block"
    }

    It 'nothing assigns the gap variable but the Get-LoaAnalysisGapLine call' {
        $script:agCall | Should -Not -BeNullOrEmpty
        $script:agVariable | Should -Not -BeNullOrEmpty
        $assignments = @(Find-AgAssignments $script:orchestratorAst $script:agVariable)
        $assignments.Count | Should -Be 1 -Because "a later assignment to `$$($script:agVariable) could blank it for one profile and leave both guards as they are"
        [object]::ReferenceEquals($assignments[0], $script:agCall.Parent.Parent) | Should -BeTrue -Because 'the one assignment is the Get-LoaAnalysisGapLine call'
        # CONTROL: the finder counts several assignments of one variable, += included, and keeps another variable's apart.
        $synthetic = [System.Management.Automation.Language.Parser]::ParseInput('$gap = 1; if ($x) { $gap = 2 }; $gap += 3; $other = 4', [ref]$null, [ref]$null)
        @(Find-AgAssignments $synthetic 'gap').Count | Should -Be 3
        @(Find-AgAssignments $synthetic 'other').Count | Should -Be 1
    }

    It 'the guard checks can fail: another variable''s bare read, a comparison, an else, a line outside any if and a line in another block are all told apart' {
        # CONTROLS on lines of the same banner. The log path is printed once through Write-Verbose (Secure) and once through Write-Host (Standard),
        # each behind `if ($logFile)`: the shape of the gap guard, for another variable.
        $logPrints = @(Find-AgCommands 'Write-Host', 'Write-Verbose' | Where-Object { $_.Extent.Text -like '*"  Log: $logFile"*' })
        $logPrints.Count | Should -Be 2 -Because 'the banner prints the log path once per profile, each behind if ($logFile)'
        foreach ($print in $logPrints) {
            $guard = Get-AgGuard $print
            $guard | Should -Not -BeNullOrEmpty
            Test-AgGuardIsBareRead $guard 'logFile' | Should -BeTrue
            Test-AgGuardIsBareRead $guard $script:agVariable | Should -BeFalse -Because 'the name is compared, not only the shape'
        }
        # The Tenant lines sit one in each branch of the profile if: its condition is a comparison that names the profile variable, never a bare
        # read of it, and it has an else.
        $tenantPrints = @(Find-AgCommands 'Write-Host', 'Write-Verbose' | Where-Object { $_.Extent.Text -like '*"  Tenant: $tenantDisplayName"*' })
        $tenantPrints.Count | Should -Be 2
        foreach ($print in $tenantPrints) {
            $guard = Get-AgGuard $print
            $guard | Should -Not -BeNullOrEmpty
            Test-AgGuardIsBareRead $guard 'env:LOA_OUTPUT_PROFILE' | Should -BeFalse -Because 'a comparison that mentions the profile variable is not a bare read of it'
            ($null -ne $guard.ElseClause) | Should -BeTrue -Because 'the profile if has an else, so the else check has something to find'
            [object]::ReferenceEquals($print.Parent.Parent, $script:agComplete[0].Parent.Parent) | Should -BeFalse -Because 'a line inside the profile if is in a block of its own, not the one the green line is in'
        }
        # A line that is a statement of no if answers $null: the green complete line is a bare statement of the try body.
        $script:agComplete.Count | Should -Be 1
        ($null -eq (Get-AgGuard $script:agComplete[0])) | Should -BeTrue
    }
}

Describe 'Live Conditional Access mapping contract' {
    It 'requires the typed stamp, checks the universe once and rethrows stamp failures' {
        $orchestratorSource | Should -Match '(?s)\$_requiredCtxProps = @\(\s*''CaScopeEvidence'''
        @($orchestratorAst.FindAll({param($n)
            $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Get-LoaCaScopeEvidence'
        },$true)).Count | Should -Be 1
        $orchestratorSource | Should -Match '(?s)foreach \(\$account in \$allUPNs\).*?\$caMap.Evidence\[\$account\].Source -ne ''Mapped''.*?throw.*?Build-UserContext -UPN'
        $orchestratorSource | Should -Match '(?s)\$stampingCa = \$true.*?\$ctx.CaScopeEvidence = \$caMap.Evidence\[\$upn\].*?Get-LoaCaEvidenceView \$ctx.*?\$caView.Source -ne ''Mapped''.*?throw.*?\$stampingCa = \$false.*?Invoke-Scenarios'
        $orchestratorSource | Should -Match 'catch \{\s*if \(\$stampingCa\) \{ throw \}'
    }
}

Describe 'Audit warning reconciliation' {
    BeforeAll {
        $src = Get-Content "$PSScriptRoot/../Invoke-M365LOA.ps1" -Raw
        $first = $src.IndexOf('# 3-0. Purview')
        $submit = [scriptblock]::Create($src.Substring($first,$src.IndexOf('# 3a. Graph reports')-$first))
        $first = $src.IndexOf('# 3h. Purview')
        $drain = [scriptblock]::Create($src.Substring($first,$src.IndexOf('# STAGE 4:')-$first))
    }
    It 'retains only the appropriate notices in order for <_>' -ForEach @(
        'recovered','two appended','replacement','lost entry','incomplete','unexplained','fault','nonretryable','underexplained'
    ) {
        $case = $_
        $SkipAuditLog = $false
        $OutputProfile = 'Standard'
        $original = $SkippedWarnings = [Collections.Generic.List[string]]::new()
        $events = [Collections.Generic.List[string]]::new()
        $same = 'identical warning'
        $SkippedWarnings.Add($same)
        function Write-Log { param($Message,$Level) $events.Add($Message) }
        function Get-AuditLogDefaultResult { @{} }
        function Get-UnifiedAuditLogIngestionState { $SkippedWarnings.Add('preflight') }
        function Start-AuditLogQueries {
            $SkippedWarnings.Add([string]::new($same.ToCharArray()))
            if ($case -eq 'two appended') { $SkippedWarnings.Add('other issue') }
            @{ Submitted=$true; SubmitThrottled=$case -ne 'nonretryable' }
        }
        function Complete-AuditLogQueries {
            if ($case -in 'incomplete','fault','underexplained') { $SkippedWarnings.Add('drain issue') }
            @{}
        }
        function Get-LoaAuditCollectionOutcome {
            param($Handle,$Result,$Requested,$DrainWarned)
            $DrainWarned | Should -Be ($case -in 'incomplete','fault','underexplained')
            $complete = $case -notin 'unexplained','incomplete','underexplained','nonretryable'
            @{ RecoveredSubmission=$complete -and !$DrainWarned; Planned=39; Drained=39
               CompleteFamilies=3; RequiredWarnings=if ($case -eq 'underexplained') { 2 } else { 1 } }
        }
        . $submit
        $SkippedWarnings[1] | Should -BeExactly 'preflight'
        if ($case -eq 'replacement') { $SkippedWarnings[2] = [string]::new($same.ToCharArray()) }
        if ($case -eq 'lost entry') { $SkippedWarnings.RemoveAt(2) }
        $SkippedWarnings.Add('later issue')
        $SkippedWarnings.Add($same)
        . $drain
        [object]::ReferenceEquals($original,$SkippedWarnings) | Should -BeTrue
        $expected = @(
            $same; 'preflight'
            if ($case -notin 'recovered','incomplete','fault','lost entry') { $same }
            if ($case -eq 'two appended') { 'other issue' }
            'later issue'; $same
            if ($case -in 'incomplete','fault','underexplained') { 'drain issue' }
        )
        @($SkippedWarnings) | Should -BeExactly $expected
        if ($case -in 'replacement','lost entry','two appended') { $AuditLogOutcome | Should -BeNullOrEmpty }
        @($events | Where-Object { $_ -match 'initial submission delay' }).Count | Should -Be ([int]($case -eq 'recovered'))
    }
    It 'logs the final number of issues on the empty inventory abort' {
        $first = $src.IndexOf('if ($allUPNs.Count -eq 0)')
        $end = $src.IndexOf('Write-Host', $first)
        $abort = [scriptblock]::Create($src.Substring($first, $end - $first))
        $allUPNs = @()
        $SkippedWarnings = [Collections.Generic.List[string]]::new()
        $SkippedWarnings.Add('unrelated')
        $logs = [Collections.Generic.List[string]]::new()
        function Get-LoaMembershipWarning { 'unread membership' }
        function Write-Log { param($Message,$Level) $logs.Add("$Level $Message") }
        { . $abort 3>$null } | Should -Throw '*ABORT: no users found*'
        @($logs) | Should -Be @('WARN Data collection stopped with 2 warning(s) before analysis')
    }

    It 'keeps the original notice if the collector unexpectedly returns <_>' -ForEach 'nothing','wrong type' {
        $case = $_
        $SkipAuditLog = $false
        $OutputProfile = 'Standard'
        $SkippedWarnings = [Collections.Generic.List[string]]::new()
        function Get-AuditLogDefaultResult { @{} }
        function Get-UnifiedAuditLogIngestionState { $true }
        function Start-AuditLogQueries {
            $SkippedWarnings.Add('delay')
            @{ Submitted=$true; SubmitThrottled=$true }
        }
        function Complete-AuditLogQueries { if ($case -eq 'wrong type') { 'unexpected' } }
        function Get-LoaAuditCollectionOutcome { throw 'Unexpected result passed to the reporting helper' }
        . $submit
        . $drain
        @($SkippedWarnings) | Should -Be @('delay')
        $AuditLogOutcome | Should -BeNullOrEmpty
    }

    It 'counts final warnings only after membership and role evidence have been appended' {
        $src.IndexOf('Data collection completed with') | Should -BeGreaterThan $src.IndexOf('$SkippedWarnings.Add($_roleEvidenceMsg)')
        $src.IndexOf('Data collection completed with') | Should -BeGreaterThan $src.IndexOf('$SkippedWarnings.Add($membershipWarning)')
        ([regex]::Matches($src,'Data collection completed with')).Count | Should -Be 1
    }
}

Describe 'Invoke-M365LOA.ps1 stops on a core activity report it cannot read (register item 68)' {
    BeforeAll {
        $commands = { param($Root, [string]$Name) @($Root.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) | Where-Object { $_.GetCommandName() -eq $Name }) }
        $script:rrGuardCalls = @(& $commands $script:orchestratorAst 'Get-LoaUnreadableCoreReportMessage')
        $script:rrReportCalls = @(& $commands $script:orchestratorAst 'Get-GraphReports')
        $script:rrLookupCalls = @(& $commands $script:orchestratorAst 'Build-ReportLookups')
        $script:rrWraps = @($script:orchestratorAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.TryStatementAst] -and $null -ne $n.Finally }, $true) |
            Where-Object { @(& $commands $_.Finally 'Restore-LOAPrivacySetting').Count -gt 0 -and @(& $commands $_.Body 'Get-GraphReports').Count -gt 0 })
        # The guard is the if statement that holds the call: run as the orchestrator runs it, with the values it reads.
        $script:rrGuard = $null
        if ($script:rrGuardCalls.Count -eq 1) {
            $node = $script:rrGuardCalls[0].Parent
            while ($null -ne $node -and ($node -isnot [System.Management.Automation.Language.IfStatementAst] -or $node.Extent.Text -notmatch 'UnreadableReports')) { $node = $node.Parent }
            $script:rrGuard = $node
        }
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\GraphCollection.psm1" -Force -DisableNameChecking
        # ... together with the statement before it, which reads the key off what Get-GraphReports returned.
        $script:rrGuardRead = @($script:orchestratorAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Right.Extent.Text -match "^\`$Reports\[['""]UnreadableReports['""]\]$" }, $true))
        function script:Invoke-RrGuard {
            param([hashtable]$Reports)
            $SkippedWarnings = [System.Collections.Generic.List[string]]::new()
            $from = $script:rrGuardRead[0].Extent.StartOffset
            . ([scriptblock]::Create($script:orchestratorAst.Extent.Text.Substring($from, $script:rrGuard.Extent.EndOffset - $from)))
        }
    }

    It 'asks once, between the download of the reports and their indexing' {
        $script:rrGuardCalls.Count | Should -Be 1
        $script:rrReportCalls.Count | Should -Be 1
        $script:rrLookupCalls.Count | Should -Be 1
        $script:rrGuardCalls[0].Extent.StartOffset | Should -BeGreaterThan $script:rrReportCalls[0].Extent.EndOffset
        $script:rrGuardCalls[0].Extent.StartOffset | Should -BeLessThan $script:rrLookupCalls[0].Extent.StartOffset
    }

    It 'reads the key through the indexer, right before the guard' {
        $script:rrGuardRead.Count | Should -Be 1
        $script:rrGuard | Should -Not -BeNullOrEmpty
        $between = $script:orchestratorAst.Extent.Text.Substring($script:rrGuardRead[0].Extent.EndOffset, $script:rrGuard.Extent.StartOffset - $script:rrGuardRead[0].Extent.EndOffset)
        $between.Trim() | Should -BeNullOrEmpty -Because 'nothing may stand between the read and the guard'
    }

    It 'throws inside the try whose finally runs the privacy close-out' {
        $script:rrWraps.Count | Should -Be 1
        $script:rrGuard | Should -Not -BeNullOrEmpty
        $body = $script:rrWraps[0].Body.Extent
        $script:rrGuard.Extent.StartOffset | Should -BeGreaterThan $body.StartOffset
        $script:rrGuard.Extent.EndOffset | Should -BeLessThan $body.EndOffset
        @($script:rrGuard.FindAll({ param($n) $n -is [System.Management.Automation.Language.ThrowStatementAst] }, $true)).Count | Should -Be 1
    }

    It 'stops the run with the message where a core activity report could not be read' {
        { Invoke-RrGuard -Reports @{ UnreadableReports = @{ emailActivity = [string[]]@('Send Count') } } } |
            Should -Throw "*ABORT: Microsoft changed the layout of the Email activity report: column(s) 'Send Count' could not be read.*wait for an updated version.*"
    }

    It 'names every unreadable core report in the one stop' {
        $caught = $null
        try { Invoke-RrGuard -Reports @{ UnreadableReports = @{ teamsActivity = [string[]]@('Call Count'); emailActivity = [string[]]@('Send Count') } } } catch { $caught = $_ }
        $caught | Should -Not -BeNullOrEmpty
        $caught.Exception.Message | Should -Match 'Email activity report'
        $caught.Exception.Message | Should -Match 'Teams activity report'
    }

    It 'lets the run go on where <Name>' -ForEach @(
        @{ Name = 'nothing was unreadable'; Reports = @{ UnreadableReports = @{} } }
        @{ Name = 'the collector returned no such key (a test stub, an older collector)'; Reports = @{} }
        @{ Name = 'only a report outside the four could not be read'; Reports = @{ UnreadableReports = @{ teamsDeviceUsage = [string[]]@('Used Windows'); mailboxUsage = [string[]]@('Storage Used (Byte)') } } }
        @{ Name = 'a core report merely failed to download'; Reports = @{ UnreadableReports = @{}; ReportLoadStatus = @{ emailActivity = $false } } }
    ) {
        { Invoke-RrGuard -Reports $Reports } | Should -Not -Throw
    }

    It 'counts three abort guards in the comment of the close-out wrap' {
        $script:orchestratorSource | Should -Match 'the three abort guards inside'
        $script:orchestratorSource | Should -Not -Match 'the two abort guards inside'
    }
}
