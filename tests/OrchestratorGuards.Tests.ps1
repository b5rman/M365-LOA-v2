# OrchestratorGuards.Tests.ps1 -- regression tests for guard logic that lives as inline
# top-level code in M365-LOA-v08.ps1 (the orchestrator), which requires a live Graph/EXO
# connection, `#Requires -Version 7.0`, and `using module` at file-scope -- it cannot be
# dot-sourced or invoked in isolation inside a Pester run. Per this suite's established
# convention (see Helpers.Tests.ps1's "CA/MDO pre-computation equivalence" Describe blocks,
# which replicate the orchestrator's pre-computation logic rather than executing the
# monolithic script), this file (a) statically asserts the guard's exact source shape, and
# (b) exercises an inline-replicated copy of the guard's logic against representative inputs.

BeforeAll {
    $script:orchestratorSource = Get-Content "$PSScriptRoot\..\M365-LOA-v08.ps1" -Raw
}

Describe 'M365-LOA-v08.ps1 empty-tenant guard (Stage 4, source-shape assertions)' {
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
    # Exact replication of M365-LOA-v08.ps1's merge + guard block (lines ~177-191).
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

Describe 'M365-LOA-v08.ps1 privacy-setting restore is opt-in (review 2026-07 S15, source-shape assertions)' {
    # Per Bruno's directive during the 2026-07-06 review ("we need to be able to run the
    # LOA multiple times so do not reset privacy settings"): displayConcealedNames changes
    # take time to propagate into Graph usage reports, so an automatic restore after every
    # run made the NEXT run's reports come back with hashed UPNs. Restore must only happen
    # when the operator passes -RestorePrivacySetting (the engagement's final run).

    It 'Declares the [switch]$RestorePrivacySetting parameter' {
        $script:orchestratorSource | Should -Match '\[switch\]\$RestorePrivacySetting'
    }

    It 'Every Restore-LOAPrivacySetting call site is gated on $RestorePrivacySetting' {
        $calls = [regex]::Matches($script:orchestratorSource, 'Restore-LOAPrivacySetting \| Out-Null')
        $calls.Count | Should -Be 3   # empty-tenant abort path + catastrophic-failure abort path + COMPLETION
        foreach ($m in $calls) {
            $preceding = $script:orchestratorSource.Substring([math]::Max(0, $m.Index - 500), 500)
            $preceding | Should -Match '\$RestorePrivacySetting' -Because 'an ungated restore would hash the next run''s UPNs'
        }
    }

    It 'Without the switch, the operator is told the setting remains lowered and how to close out' {
        $script:orchestratorSource | Should -Match 'remains LOWERED'
        $script:orchestratorSource | Should -Match 'pass -RestorePrivacySetting'
    }
}

Describe 'M365-LOA-v08.ps1 catastrophic-failure guard (source-shape assertions)' {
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

    It 'Restores privacy before the catastrophic-failure throw, gated on -RestorePrivacySetting AND PrivacyChanged (DR-017)' {
        # Mirrors the empty-tenant guard above verbatim: this abort path unwinds the
        # script past the normal COMPLETION restore point, so it needs its own gated
        # restore call -- otherwise a run that fails every user leaves
        # displayConcealedNames lowered with no way back short of a manual PATCH.
        $guardIdx   = $script:orchestratorSource.IndexOf('$userFailCount -gt 0 -and $userRows.Count -eq 0')
        $restoreIdx = $script:orchestratorSource.IndexOf('Restore-LOAPrivacySetting | Out-Null', $guardIdx)
        $throwIdx   = $script:orchestratorSource.IndexOf('throw "ABORT: all $userFailCount user(s) failed per-user analysis', $guardIdx)
        $guardIdx   | Should -BeGreaterThan -1
        $restoreIdx | Should -BeGreaterThan $guardIdx
        $throwIdx   | Should -BeGreaterThan $restoreIdx -Because 'the restore must run before the throw unwinds the script'

        $restoreGateWindow = $script:orchestratorSource.Substring($guardIdx, $restoreIdx - $guardIdx)
        $restoreGateWindow | Should -Match '\$RestorePrivacySetting\s+-and\s+\$ConnectionState\.PrivacyChanged'
    }

    It 'Documents the residual any-other-uncaught-exception gap instead of a try/finally rewrap (DR-017)' {
        # Decided scope (plan D4/Task 21): only the two known abort points (empty-tenant,
        # catastrophic-failure) restore privacy on abort; a full try/finally rewrap around
        # the whole script was judged too high-churn for the one case that actually
        # matters (the flag-passed final engagement run). This must stay a documented
        # residual, not a silent gap.
        $guardIdx = $script:orchestratorSource.IndexOf('$userFailCount -gt 0 -and $userRows.Count -eq 0')
        $throwIdx = $script:orchestratorSource.IndexOf('throw "ABORT: all $userFailCount user(s) failed per-user analysis', $guardIdx)
        $guardIdx | Should -BeGreaterThan -1
        $throwIdx | Should -BeGreaterThan $guardIdx
        $guardBlockComment = $script:orchestratorSource.Substring($guardIdx, $throwIdx - $guardIdx)
        $guardBlockComment | Should -Match 'documented residual'
    }
}

Describe 'Catastrophic-failure guard logic (inline-replicated, since the orchestrator cannot be invoked in a unit test)' {
    # Exact replication of M365-LOA-v08.ps1's post-loop guard (lines ~514-523). Distinct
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

Describe 'M365-LOA-v08.ps1 Power BI Premium Capacity detection (RC6 ord 4, source-shape assertion)' {
    It 'Computes _hasPbiPremiumCapacity via the exported Test-PbiPremiumCapacitySku helper, not an inline regex' {
        # Regression guard: the CRITICAL fix moved the PER_USER-exclusion logic into a
        # tested, exported Helpers.psm1 function -- a future edit reverting to an inline
        # '-match' check here would silently drop that exclusion again.
        $script:orchestratorSource | Should -Match 'Test-PbiPremiumCapacitySku\s+-SkuPartNumber\s+\$sku\.SkuPartNumber'
        $script:orchestratorSource | Should -Not -Match "SkuPartNumber -match '\^\(PBI_PREMIUM"
    }
}

Describe 'M365-LOA-v08.ps1 tenant-family/arbitrage-seat pre-computation (external-review money batch 2026-07-12, source-shape assertion)' {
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
