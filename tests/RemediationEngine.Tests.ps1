# RemediationEngine.Tests.ps1 -- Pester tests for the remediation plan engine (v0.9).
# Spec: docs/superpowers/specs/2026-06-12-remediation-plan-design.md
using module ..\modules\Classes.psm1
BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force
    $script:actionsPath = "$PSScriptRoot\..\remediation\RemediationActions.json"
}

Describe 'RemediationActions.json schema' {
    BeforeAll {
        $script:raw = Get-Content $script:actionsPath -Raw | ConvertFrom-Json
    }

    It 'Has a Settings block with a positive ConfirmationOverheadMin' {
        [int]$script:raw.Settings.ConfirmationOverheadMin | Should -BeGreaterThan 0
    }

    It 'Every action entry carries the required fields with valid values' {
        foreach ($p in $script:raw.Actions.PSObject.Properties) {
            $a = $p.Value
            $a.Action          | Should -Not -BeNullOrEmpty -Because "$($p.Name) needs Action"
            [int]$a.Phase      | Should -BeIn @(1, 2, 3) -Because "$($p.Name) Phase must be 1/2/3"
            [int]$a.EffortBaseMin    | Should -BeGreaterOrEqual 0 -Because "$($p.Name)"
            [int]$a.EffortPerUserMin | Should -BeGreaterOrEqual 0 -Because "$($p.Name)"
            $a.RiskClass       | Should -BeIn @('Low', 'Medium', 'High') -Because "$($p.Name)"
            $a.Steps           | Should -Not -BeNullOrEmpty -Because "$($p.Name) needs Steps"
            ($a.Prerequisites -is [array]) | Should -BeTrue -Because "$($p.Name) Prerequisites must be an array"
        }
    }

    It 'Phase 2 entries carry a VerificationQuestion' {
        foreach ($p in $script:raw.Actions.PSObject.Properties) {
            if ([int]$p.Value.Phase -eq 2) {
                $p.Value.VerificationQuestion | Should -Not -BeNullOrEmpty -Because "$($p.Name) is verification-gated"
            }
        }
    }

    It 'Compliance-lane entries are Phase 3' {
        foreach ($p in $script:raw.Actions.PSObject.Properties) {
            if ($p.Value.PSObject.Properties['Lane'] -and $p.Value.Lane -eq 'Compliance') {
                [int]$p.Value.Phase | Should -Be 3 -Because "$($p.Name) compliance work is structural"
            }
        }
    }

    It 'E3_TO_BP mailbox prerequisite tracks the Business Premium 100 GB quota, not the pre-2026 50 GB cap' {
        # Remediation-layer counterpart to 190-Arbitrage's relaxed E3_TO_BP gate: the
        # scenario now fires the downgrade for mailboxes up to ~90 GB (90% of Business
        # Premium's post-summer-2026 100 GB quota), so a "Mailbox under 50 GB"
        # prerequisite here would tell the consultant to gate out 50-90 GB mailboxes
        # the tool itself flags. This is the exact finding/remediation drift a whole-
        # layer audit surfaced after the packaging change (2026-07-06). Keep the
        # prerequisite in lockstep with the scenario gate if either is retuned.
        $e3bp = ($script:raw.Actions.PSObject.Properties | Where-Object { $_.Name -eq 'E3_TO_BP' }).Value
        $mbxPrereq = @($e3bp.Prerequisites | Where-Object { $_ -match '(?i)mailbox' })
        $mbxPrereq.Count | Should -Be 1 -Because 'E3_TO_BP carries exactly one mailbox-size prerequisite'
        $mbxPrereq[0] | Should -Not -Match '50 GB' -Because 'Business Premium is 100 GB since the summer 2026 packaging update'
        $mbxPrereq[0] | Should -Match '(90|100) GB'
    }

    It 'CALLING_PLAN_SHELFWARE prerequisite names the real PSTN signal, not Teams calls' {
        # 105-TeamsPhone.ps1's CALLING_PLAN_SHELFWARE has two evidence bases: the
        # authoritative one confirms zero PSTN calls via getPstnCalls, the fallback
        # (used only when the PSTN call log is unavailable) is an explicitly
        # unverified proxy off Teams VoIP/video calls -- neither is "Teams calls
        # confirmed", so the old prerequisite text misnamed the signal under both.
        $cps = ($script:raw.Actions.PSObject.Properties | Where-Object { $_.Name -eq 'CALLING_PLAN_SHELFWARE' }).Value
        $cps.Prerequisites[0] | Should -Match 'Zero PSTN calls confirmed'
        $cps.Prerequisites[0] | Should -Match 'unverified fallback proxy'
        $cps.Prerequisites[0] | Should -Not -Match '^Zero Teams calls confirmed'
    }

    It 'PBI_UNLICENSED_CONSUMER names Premium Per User too, not Power BI Pro alone' {
        # CodeRabbit PR #244. 177-PowerBiUnlicensedConsumer selects the target licence from the
        # CONTENT: a Premium Per User workspace sets $targetSku177 = 'PBI_PREMIUM_PER_USER',
        # the card asks for a PPU licence, and the booked compliance cost is priced at the PPU
        # rate. The package text said "assign Power BI Pro" in all three of Prerequisites,
        # VerificationQuestion and Steps, so an administrator working the PPU population out of
        # the package modal alone would buy Pro and stay out of compliance for that content.
        # The euros were already right; only the instruction was narrower than its population.
        #
        # MUTATION: put "assign Power BI Pro," back into the decision prerequisite (or drop
        # "Premium Per User" from Steps / the VerificationQuestion) and the matching assertion
        # below reds.
        $pbi = ($script:raw.Actions.PSObject.Properties | Where-Object { $_.Name -eq 'PBI_UNLICENSED_CONSUMER' }).Value
        $pbi | Should -Not -BeNullOrEmpty -Because 'the entry must exist, or every assertion here is vacuous'
        foreach ($field in @('VerificationQuestion', 'Steps')) {
            $pbi.$field | Should -Match 'Premium Per User' -Because "$field must name the second qualifying licence"
            $pbi.$field | Should -Match 'Power BI Pro'     -Because "$field must still name the first one"
        }
        # The decision prerequisite is the one an admin acts on, so it carries both as well.
        $decision = @($pbi.Prerequisites | Where-Object { $_ -match '(?i)^Decision per account' })
        $decision.Count | Should -Be 1
        $decision[0] | Should -Match 'Premium Per User'
        $decision[0] | Should -Not -Match 'assign Power BI Pro,' -Because 'the Pro-only instruction is what the finding removed'
        # And the entry states WHY the distinction matters, rather than only listing both --
        # a reader who does not know PPU content needs PPU can still pick the cheaper one.
        @($pbi.Prerequisites | Where-Object { $_ -match 'cannot be covered by Power BI Pro' }).Count |
            Should -Be 1 -Because 'the non-substitutability is the fact that makes the choice non-arbitrary'
    }
}

Describe 'Import-RemediationActions' {
    It 'Loads Settings and Actions as hashtable-addressable data' {
        $data = Import-RemediationActions -Path $script:actionsPath
        $data.Settings.ConfirmationOverheadMin | Should -BeGreaterThan 0
        $data.Actions.ContainsKey('DISABLED_ACCOUNT') | Should -BeTrue
        $data.Actions['DISABLED_ACCOUNT'].Phase | Should -Be 1
    }
    It 'maps a measured-empty archive add-on to a retained-entitlement review' {
        $action = (Import-RemediationActions -Path $script:actionsPath).Actions['OVER_LICENSED_ARCHIVE']

        $action.Action | Should -BeExactly 'Review unused archive add-ons'
        $action.VerificationQuestion | Should -Match 'confirmed absent or measured empty'
        $action.VerificationQuestion | Should -Match 'retained entitlement'
        $action.Steps | Should -Match 'archive and hold evidence'
        $action.Steps | Should -Match 'retained entitlement is sufficient'
    }

    It 'Throws a clear error for a missing file' {
        { Import-RemediationActions -Path 'Z:\does\not\exist.json' } | Should -Throw '*RemediationActions*'
    }
}

Describe 'Get-EngagementConfig' {
    BeforeEach {
        # A folder per test: $TestDrive is shared by the whole Describe, so a config file one test writes would still be
        # there for the next (Pester 6's Run.Shuffle, seed 20261025, ran 'Reads ...' before 'Returns the default ...').
        $script:engagementRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $script:engagementRoot)
    }
    It 'Returns the default rate when no config file exists' {
        $cfg = Get-EngagementConfig -ScriptRoot $script:engagementRoot
        $cfg.HourlyRateEUR | Should -Be 125
    }
    It 'Reads HourlyRateEUR from LOA-Engagement.json when present' {
        '{ "HourlyRateEUR": 150 }' | Set-Content (Join-Path $script:engagementRoot 'LOA-Engagement.json')
        (Get-EngagementConfig -ScriptRoot $script:engagementRoot).HourlyRateEUR | Should -Be 150
    }
    It 'Falls back to the default on malformed config without throwing' {
        'not-json{{' | Set-Content (Join-Path $script:engagementRoot 'LOA-Engagement.json')
        (Get-EngagementConfig -ScriptRoot $script:engagementRoot).HourlyRateEUR | Should -Be 125
    }
    It 'Ignores a non-positive configured rate' {
        '{ "HourlyRateEUR": 0 }' | Set-Content (Join-Path $script:engagementRoot 'LOA-Engagement.json')
        (Get-EngagementConfig -ScriptRoot $script:engagementRoot).HourlyRateEUR | Should -Be 125
    }
}

Describe 'ConvertTo-RemDecimal (locale-robust CSV amounts)' {
    It 'Parses European format' { ConvertTo-RemDecimal '1.234,56' | Should -Be 1234.56d }
    It 'Parses simple comma decimal' { ConvertTo-RemDecimal '114,96' | Should -Be 114.96d }
    It 'Parses US format' { ConvertTo-RemDecimal '1,234.56' | Should -Be 1234.56d }
    It 'Parses plain dot decimal' { ConvertTo-RemDecimal '114.96' | Should -Be 114.96d }
    It 'Returns 0 for empty/null' {
        ConvertTo-RemDecimal '' | Should -Be 0
        ConvertTo-RemDecimal $null | Should -Be 0
    }
    It 'Preserves a negative European amount' { ConvertTo-RemDecimal '-114,96' | Should -Be (-114.96d) }
    It 'Preserves a negative European amount with thousands separator' { ConvertTo-RemDecimal '-1.234,56' | Should -Be (-1234.56d) }
    It 'Resolves bare 1.234 as a dot-decimal (documented ambiguity)' { ConvertTo-RemDecimal '1.234' | Should -Be 1.234d }
}

Describe 'Get-PackageEffortHours' {
    BeforeAll {
        $script:def = [PSCustomObject]@{ EffortBaseMin = 30; EffortPerUserMin = 3 }
    }
    It 'Computes base + per-user minutes as hours' {
        # 30 + 3*10 = 60 min = 1.0 h
        Get-PackageEffortHours -ActionDef $script:def -UserCount 10 | Should -Be 1.0
    }
    It 'Rounds UP to the next half hour' {
        # 30 + 3*11 = 63 min -> 1.5 h
        Get-PackageEffortHours -ActionDef $script:def -UserCount 11 | Should -Be 1.5
    }
    It 'Adds the confirmation overhead minutes' {
        # 30 + 3*10 + 120 = 180 min = 3.0 h
        Get-PackageEffortHours -ActionDef $script:def -UserCount 10 -ConfirmationOverheadMin 120 | Should -Be 3.0
    }
    It 'Handles zero users (base effort only)' {
        # 30 + 3*0 = 30 min -> 0.5 h
        Get-PackageEffortHours -ActionDef $script:def -UserCount 0 | Should -Be 0.5
    }
}

Describe 'Get-PaybackBand' {
    # Bands: effortEUR / (annualSavings/12) months -> green <1, gold <3, grey <12, none otherwise
    It 'Returns green when payback is under a month' {
        # 12h * 125 = 1500 EUR effort; 21483/12 = 1790/mo -> 0.84 months
        Get-PaybackBand -EffortHours 12 -HourlyRateEUR 125 -AnnualSavingsEUR 21483 | Should -Be 'green'
    }
    It 'Returns gold when payback is under a quarter' {
        # 18h * 125 = 2250; 12000/12 = 1000/mo -> 2.25 months
        Get-PaybackBand -EffortHours 18 -HourlyRateEUR 125 -AnnualSavingsEUR 12000 | Should -Be 'gold'
    }
    It 'Returns grey when payback is under a year' {
        # 10h * 125 = 1250; 2400/12 = 200/mo -> 6.25 months
        Get-PaybackBand -EffortHours 10 -HourlyRateEUR 125 -AnnualSavingsEUR 2400 | Should -Be 'grey'
    }
    It 'Returns none when payback exceeds a year' {
        # 20h * 125 = 2500; 1200/12 = 100/mo -> 25 months
        Get-PaybackBand -EffortHours 20 -HourlyRateEUR 125 -AnnualSavingsEUR 1200 | Should -Be 'none'
    }
    It 'Returns none for zero savings (compliance lane)' {
        Get-PaybackBand -EffortHours 5 -HourlyRateEUR 125 -AnnualSavingsEUR 0 | Should -Be 'none'
    }
    It 'Exact one-month boundary lands in gold (bands are strict less-than)' {
        # 8h * 125 = 1000; 12000/12 = 1000/mo -> exactly 1.0 month
        Get-PaybackBand -EffortHours 8 -HourlyRateEUR 125 -AnnualSavingsEUR 12000 | Should -Be 'gold'
    }
}

Describe 'Build-RemediationPlan -- grouping and single-claimant rule' {
    BeforeAll {
        $script:actionData = Import-RemediationActions -Path $script:actionsPath
        $script:cfg = @{ HourlyRateEUR = [decimal]125 }
        function script:New-Row {
            param($UPN, $Tags, $Savings = '0', $Comp = '0')
            [PSCustomObject]@{
                'User Principal Name' = $UPN; 'Display Name' = $UPN.Split('@')[0]; 'Department' = 'IT'
                'All Tags' = $Tags
                'Estimated Annual Savings (EUR)' = $Savings
                'Estimated Compliance Cost (EUR)' = $Comp
            }
        }
    }

    It 'Assigns a user to the package of their FIRST mapped tag only' {
        $rows = @( (New-Row 'a@c.com' 'DISABLED_ACCOUNT;MAILBOX_STORAGE' '500') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $p1 = ($plan.Phases | Where-Object Number -eq 1).Packages
        $p1.Count | Should -Be 1
        $p1[0].UserCount | Should -Be 1
        $p1[0].SavingsEUR | Should -Be 500
        ($plan.Phases | ForEach-Object { $_.Packages }).Count | Should -Be 1
    }

    # --- Hygiene (zero-savings review) actions must not absorb a paying user's money ---
    It 'Maps the Intune-device reclaim actions (no longer Unplanned)' {
        $script:actionData.Actions.ContainsKey('INTUNE_DEVICE_STALE') | Should -BeTrue
        $script:actionData.Actions.ContainsKey('INTUNE_DEVICE_NEVER_SYNCED') | Should -BeTrue
    }
    It 'Routes DORMANT_ADMIN and BIZ_PREMIUM_WASTE savings to their own tiles (not Unplanned)' {
        $rows = @(
            (New-Row 'a@c.com' 'DORMANT_ADMIN' '900'),
            (New-Row 'b@c.com' 'BIZ_PREMIUM_WASTE' '120')
        )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $pkgs = ($plan.Phases | ForEach-Object { $_.Packages })
        ($pkgs | Where-Object { $_.Action -eq 'Reclaim dormant admin licenses' }).SavingsEUR | Should -Be 900
        ($pkgs | Where-Object { $_.Action -eq 'Downgrade Business Premium to Standard' }).SavingsEUR | Should -Be 120
        $plan.Unplanned.Count | Should -Be 0
    }
    It 'A Hygiene tag does not claim a paying user when a real savings tag co-fires' {
        # DEVICE_ACCOUNT (Hygiene, rescope, savings=0) sorts first, but INTUNE_DEVICE_STALE
        # earns the money -- it must land on the Intune tile, not the rescope tile.
        $rows = @( (New-Row 'a@c.com' 'DEVICE_ACCOUNT;INTUNE_DEVICE_STALE' '20') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $pkgs = ($plan.Phases | ForEach-Object { $_.Packages })
        ($pkgs | Where-Object { $_.Action -eq 'Reclaim stale Intune device licenses' }).SavingsEUR | Should -Be 20
        ($pkgs | Where-Object { $_.Action -eq 'Rescope CA/MDO for device accounts' }) | Should -BeNullOrEmpty
        $plan.Unplanned.Count | Should -Be 0
    }
    It 'A zero-savings Hygiene user still groups under the Hygiene action' {
        $rows = @( (New-Row 'a@c.com' 'DEVICE_ACCOUNT;INTUNE_DEVICE_STALE' '0') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $rescope = ($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq 'Rescope CA/MDO for device accounts' })
        $rescope.UserCount | Should -Be 1
        $rescope.SavingsEUR | Should -Be 0
    }
    It 'STALE_SIGNIN (Hygiene) yields the euro to a co-tagged real action' {
        $rows = @( (New-Row 'a@c.com' 'STALE_SIGNIN;FORWARDING_MAILBOX' '100') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $pkgs = ($plan.Phases | ForEach-Object { $_.Packages })
        ($pkgs | Where-Object { $_.Action -eq 'Replace forward-only mailboxes' }).SavingsEUR | Should -Be 100
        ($pkgs | Where-Object { $_.Action -eq 'Review stale sign-in accounts' }) | Should -BeNullOrEmpty
    }
    It 'A paying user whose only mapped tag is Hygiene falls back to it (never Unplanned)' {
        # reconciliation-safety: a Hygiene-only paying user must stay in a phase
        # package, not be diverted to Unplanned (which would drop the report total).
        $rows = @( (New-Row 'a@c.com' 'STALE_SIGNIN;SOME_UNMAPPED_TAG' '50') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $plan.Unplanned.Count | Should -Be 0
        ($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq 'Review stale sign-in accounts' }).SavingsEUR | Should -Be 50
    }
    It 'Total phase savings still equal the input total after Hygiene re-routing' {
        $rows = @(
            (New-Row 'a@c.com' 'DEVICE_ACCOUNT;INTUNE_DEVICE_STALE' '20'),
            (New-Row 'b@c.com' 'DEVICE_ACCOUNT' '0'),
            (New-Row 'c@c.com' 'STALE_SIGNIN;FORWARDING_MAILBOX' '100')
        )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        [decimal](($plan.Phases | ForEach-Object { $_.Packages } | Measure-Object -Property SavingsEUR -Sum).Sum) | Should -Be ([decimal]120)
        $plan.Unplanned.Count | Should -Be 0
    }

    It 'Task 6 -- a PBI_VIEWER_FREE user with savings lands in a Phase-2 package, a PBI_VIEWER_BLOCKED-only user lands in the Hygiene action' {
        # Mutation: removing PBI_VIEWER_FREE or PBI_VIEWER_BLOCKED from
        # remediation/RemediationActions.json must fail this It -- the Free user drops into
        # the loud Unplanned appendix (with its euros), and the Blocked user loses its
        # Hygiene action entirely.
        # Mirrors the STALE_SIGNIN idiom above: a Hygiene (savings=0) tag must not absorb a
        # paying user's money, and a genuinely zero-savings Hygiene-only user still groups
        # under its own Hygiene action rather than falling to Unplanned.
        $rows = @(
            (New-Row 'free@c.com' 'PBI_VIEWER_FREE' '145.20'),
            (New-Row 'blocked@c.com' 'PBI_VIEWER_BLOCKED' '0')
        )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $pkgs = ($plan.Phases | ForEach-Object { $_.Packages })
        ($pkgs | Where-Object { $_.Action -eq 'Downgrade capacity viewers to Fabric (Free)' }).SavingsEUR | Should -Be 145.20d
        $blockedPkg = ($pkgs | Where-Object { $_.Action -eq 'Not Free-eligible until content is on F64+/P' })
        $blockedPkg | Should -Not -BeNullOrEmpty
        $blockedPkg.UserCount | Should -Be 1
        $blockedPkg.SavingsEUR | Should -Be 0
        $plan.Unplanned.Count | Should -Be 0

        # The Hygiene flag is what makes the grouping above safe: a Savings=0 Review action
        # must never absorb the euros of a user who also carries a paying tag (the engine's
        # three-tier single-claimant pick prefers the first NON-Hygiene mapped tag). Pinned
        # explicitly because the assertions above pass on the FLAG'S ABSENCE too, as long as
        # this fixture's blocked user has no paying tag of its own.
        # Mutation: set "Hygiene": false on PBI_VIEWER_BLOCKED -> this fails.
        $script:actionData.Actions['PBI_VIEWER_BLOCKED'].Hygiene | Should -BeTrue

        # The exact-title lookup above IS the wording contract for this action: the title
        # states the measured consequence and never prescribes a licence, because a Premium
        # Per User workspace requires PPU rather than Pro (CodeRabbit round 2, D3). A
        # separate "must not say keeps Pro" assertion is deliberately NOT added here -- the
        # package was found BY that exact title, so such a line could never fail.
    }

    It 'Phase savings sums equal the input total (no double counting)' {
        $rows = @(
            (New-Row 'a@c.com' 'DISABLED_ACCOUNT' '500')
            (New-Row 'b@c.com' 'DORMANT;EXO_RIGHTSIZE' '300')      # both mapped -> DORMANT claims all 300
            (New-Row 'c@c.com' 'SUITE_INVERSION' '200')
        )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $sum = ($plan.Phases | ForEach-Object { $_.Packages } | Measure-Object -Property SavingsEUR -Sum).Sum
        $sum | Should -Be 1000
        $plan.Totals.SavingsEUR | Should -Be 1000
    }

    It 'Skips informational tags and claims via the first MAPPED tag' {
        # USAGE_OBSERVATION is deliberately absent from RemediationActions.json
        $rows = @( (New-Row 'a@c.com' 'USAGE_OBSERVATION;DORMANT' '300') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        ($plan.Phases | Where-Object Number -eq 2).Packages[0].SavingsEUR | Should -Be 300
        $plan.Unplanned.Count | Should -Be 0
    }

    It 'Routes savings-bearing users with no mapped tag to Unplanned' {
        $rows = @( (New-Row 'a@c.com' 'SOME_FUTURE_TAG' '400') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $plan.Unplanned.Count | Should -Be 1
        $plan.Unplanned[0].Tag | Should -Be 'SOME_FUTURE_TAG'
        $plan.Unplanned[0].SavingsEUR | Should -Be 400
        ($plan.Phases | ForEach-Object { $_.Packages }).Count | Should -Be 0
    }

    It 'Ignores zero-value users with no mapped tag (no Unplanned noise)' {
        $rows = @( (New-Row 'a@c.com' 'USAGE_OBSERVATION' '0') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $plan.Unplanned.Count | Should -Be 0
    }

    It 'Routes compliance cost to the compliance lane independently of savings' {
        $rows = @( (New-Row 'a@c.com' 'DORMANT;CA_COMPLIANCE' '300' '74') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        ($plan.Phases | Where-Object Number -eq 2).Packages[0].SavingsEUR | Should -Be 300
        $plan.ComplianceLane.Count | Should -Be 1
        $plan.ComplianceLane[0].ComplianceCostEUR | Should -Be 74
        $plan.ComplianceLane[0].Band | Should -Be 'none'
    }

    It 'Merges tags sharing an Action into one package' {
        $rows = @(
            (New-Row 'a@c.com' 'FRANKENSTEIN' '100')
            (New-Row 'b@c.com' 'FRANKENSTEIN_FRONTLINE' '150')
        )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $p3 = ($plan.Phases | Where-Object Number -eq 3).Packages
        $p3.Count | Should -Be 1
        $p3[0].UserCount | Should -Be 2
        $p3[0].SavingsEUR | Should -Be 250
        ($p3[0].Tags | Sort-Object) | Should -Be @('FRANKENSTEIN', 'FRANKENSTEIN_FRONTLINE')
    }

    It 'Applies the Phase 2 confirmation overhead exactly once per package' {
        $rows = @( (New-Row 'a@c.com' 'DORMANT' '300'), (New-Row 'b@c.com' 'DORMANT' '300') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        # DORMANT: base 60 + 2*5 + overhead 120 = 190 min -> ceil to 3.5 h
        ($plan.Phases | Where-Object Number -eq 2).Packages[0].EffortHours | Should -Be 3.5
    }

    It 'Enriches user entries with licenses, annual cost, and recommendation text when present' {
        $row = [PSCustomObject]@{
            'User Principal Name' = 'a@c.com'; 'Display Name' = 'A'; 'Department' = 'IT'
            'All Tags' = 'DISABLED_ACCOUNT'
            'Estimated Annual Savings (EUR)' = '500'
            'Estimated Compliance Cost (EUR)' = '0'
            'Assigned Licenses' = 'Microsoft 365 E3; Visio Plan 2'
            'Annual License Cost (EUR)' = '662,16'
            'Assessment Category' = 'Disabled Account'
            'Assessment' = 'Account sign-in is blocked -- review whether the license can be removed.'
        }
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:actionData -Config $script:cfg
        $u = ($plan.Phases | Where-Object Number -eq 1).Packages[0].Users[0]
        $u.Licenses | Should -Be 'Microsoft 365 E3; Visio Plan 2'
        $u.AnnualCostEUR | Should -Be 662.16d
        $u.Rec | Should -BeLike '*sign-in is blocked*'
        $u.AllTags | Should -Be 'DISABLED_ACCOUNT'
        $u.Category | Should -Be 'Disabled Account'
    }

    It 'reads the legacy Recommendation Category column from a pre-rename CSV (dual-key)' {
        $row = [PSCustomObject]@{
            'User Principal Name' = 'a@c.com'; 'Display Name' = 'A'; 'Department' = 'IT'
            'All Tags' = 'DISABLED_ACCOUNT'
            'Estimated Annual Savings (EUR)' = '500'
            'Estimated Compliance Cost (EUR)' = '0'
            'Recommendation Category' = 'Unlicensed CA Scope'
        }
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:actionData -Config $script:cfg
        $u = ($plan.Phases | Where-Object Number -eq 1).Packages[0].Users[0]
        $u.Category | Should -Be 'Unlicensed CA Scope'
    }

    It 'Category is empty when neither Assessment Category nor Recommendation Category is present' {
        $row = [PSCustomObject]@{
            'User Principal Name' = 'a@c.com'; 'Display Name' = 'A'; 'Department' = 'IT'
            'All Tags' = 'DISABLED_ACCOUNT'
            'Estimated Annual Savings (EUR)' = '500'
            'Estimated Compliance Cost (EUR)' = '0'
        }
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:actionData -Config $script:cfg
        $u = ($plan.Phases | Where-Object Number -eq 1).Packages[0].Users[0]
        $u.Category | Should -Be ''
    }

    It 'Carries the four Power BI activity fields onto the user entry (CSV cols 100-103)' {
        $row = [PSCustomObject]@{
            'User Principal Name' = 'a@c.com'; 'Display Name' = 'A'; 'Department' = 'IT'
            'All Tags' = 'DISABLED_ACCOUNT'
            'Estimated Annual Savings (EUR)' = '500'
            'Estimated Compliance Cost (EUR)' = '0'
            'Power BI Role' = 'Viewer'
            'Power BI Events' = '12'
            'Power BI Last Activity' = '2026-08-20T10:00:00Z'
            'Power BI Clients' = 'Power BI Web; Teams'
        }
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:actionData -Config $script:cfg
        $u = ($plan.Phases | Where-Object Number -eq 1).Packages[0].Users[0]
        $u.PbiRole    | Should -Be 'Viewer'
        $u.PbiEvents  | Should -Be '12'
        $u.PbiLast    | Should -Be '2026-08-20T10:00:00Z'
        $u.PbiClients | Should -Be 'Power BI Web; Teams'
    }

    It 'Carries the Power BI ENTITLEMENT verdict too, in each of its three states (CSV col 104)' {
        # Spec D item D3. The renderer hides the activity block on the CONJUNCTION of a
        # measured absence and a DETERMINED 'No', so the three values must arrive as three
        # distinct strings -- collapsing 'Unknown' into 'No' anywhere on this path would
        # suppress evidence on an uncatalogued SKU.
        foreach ($state in @('Yes', 'No', 'Unknown')) {
            $row = [PSCustomObject]@{
                'User Principal Name' = 'a@c.com'; 'Display Name' = 'A'; 'Department' = 'IT'
                'All Tags' = 'DISABLED_ACCOUNT'
                'Estimated Annual Savings (EUR)' = '500'
                'Estimated Compliance Cost (EUR)' = '0'
                'Power BI Role' = 'None'
                'Power BI Events' = '0'
                'Power BI Last Activity' = ''
                'Power BI Clients' = ''
                'Power BI Entitlement' = $state
            }
            $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:actionData -Config $script:cfg
            $u = ($plan.Phases | Where-Object Number -eq 1).Packages[0].Users[0]
            $u.PbiEntitlement | Should -BeExactly $state
        }
    }

    It 'Keeps a MEASURED ZERO event count rather than reading it as unmeasured' {
        # '0' beside role 'None' is the whole finding: the activity log WAS read and this
        # account has no row in it. MUTATION: cast the cell to [int] before the guard (or guard
        # on the numeric value, e.g. `if ([int]$row.'Power BI Events')`) and this reds -- the
        # detail view is then left stating a role with no count behind it.
        #
        # NOT a bare truthiness or `-ne ''` guard, which both KEEP this cell and so cannot fail
        # this test (CodeRabbit PR #244 corrected the earlier claim): Import-Csv hands over the
        # STRING '0', and in PowerShell [bool]'0' and ('0' -ne '') are both $true. PR #208's
        # class is the sibling one and needs an [int]-or-'' field to bite -- there `0 -ne ''`
        # is $false because the empty string is coerced to the left operand's type.
        $row = [PSCustomObject]@{
            'User Principal Name' = 'a@c.com'; 'Display Name' = 'A'; 'Department' = 'IT'
            'All Tags' = 'DISABLED_ACCOUNT'
            'Estimated Annual Savings (EUR)' = '500'
            'Estimated Compliance Cost (EUR)' = '0'
            'Power BI Role' = 'None'
            'Power BI Events' = '0'
            'Power BI Last Activity' = ''
            'Power BI Clients' = ''
        }
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:actionData -Config $script:cfg
        $u = ($plan.Phases | Where-Object Number -eq 1).Packages[0].Users[0]
        $u.PbiRole   | Should -Be 'None'
        $u.PbiEvents | Should -Be '0'
    }

    It 'Defaults the Power BI fields to empty on a CSV that predates the columns' {
        # The engine runs on trimmed and pre-PR-A exports, so the property guard is what keeps
        # the fields present-but-empty (the renderer hides the section on '') instead of
        # throwing or inventing an 'Unmeasured'/'None' verdict of its own.
        $row = New-Row 'a@c.com' 'DISABLED_ACCOUNT' '500'
        @($row.PSObject.Properties.Name) | Should -Not -Contain 'Power BI Role' -Because 'the fixture must really be a pre-PR-A row for this test to mean anything'
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:actionData -Config $script:cfg
        $u = ($plan.Phases | Where-Object Number -eq 1).Packages[0].Users[0]
        $u.PbiRole    | Should -Be ''
        $u.PbiEvents  | Should -Be ''
        $u.PbiLast    | Should -Be ''
        $u.PbiClients | Should -Be ''
        # Column 104 (spec D item D3) defaults the same way, and '' is deliberately NOT 'No':
        # only a determined 'No' may hide the activity block, so a pre-D3 export must leave
        # the block exactly as visible as it was before the column existed.
        $u.PbiEntitlement | Should -Be ''
    }

    It 'reads the legacy Recommendation column from a pre-rename CSV (dual-key)' {
        $row = [PSCustomObject]@{
            'User Principal Name' = 'a@c.com'; 'Display Name' = 'A'; 'Department' = 'IT'
            'All Tags' = 'DISABLED_ACCOUNT'
            'Estimated Annual Savings (EUR)' = '500'
            'Estimated Compliance Cost (EUR)' = '0'
            'Recommendation' = 'legacy text'
        }
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:actionData -Config $script:cfg
        $u = ($plan.Phases | Where-Object Number -eq 1).Packages[0].Users[0]
        $u.Rec | Should -Be 'legacy text'
    }

    It 'Prefers License Friendly Names over the raw Assigned Licenses SKU column' {
        $row = [PSCustomObject]@{
            'User Principal Name' = 'a@c.com'; 'Display Name' = 'A'; 'Department' = 'IT'
            'All Tags' = 'DISABLED_ACCOUNT'
            'Estimated Annual Savings (EUR)' = '500'
            'Estimated Compliance Cost (EUR)' = '0'
            'Assigned Licenses' = 'SPE_E3; VISIOCLIENT'
            'License Friendly Names' = 'Microsoft 365 E3; Visio Plan 2'
            'Annual License Cost (EUR)' = '500'
            'Assessment' = 'x'
        }
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:actionData -Config $script:cfg
        $u = ($plan.Phases | Where-Object Number -eq 1).Packages[0].Users[0]
        $u.Licenses | Should -Be 'Microsoft 365 E3; Visio Plan 2'
    }

    It 'Resolves Assigned Licenses through the catalogue when the friendly-name column is empty' {
        $row = [PSCustomObject]@{
            'User Principal Name' = 'a@c.com'; 'Display Name' = 'A'; 'Department' = 'IT'
            'All Tags' = 'DISABLED_ACCOUNT'
            'Estimated Annual Savings (EUR)' = '500'
            'Estimated Compliance Cost (EUR)' = '0'
            'Assigned Licenses' = 'SPE_E3'
            'License Friendly Names' = ''
            'Annual License Cost (EUR)' = '500'
            'License Errors' = 'POWER_BI_PRO: CountViolation'
            'Assessment' = 'License assignment failed: POWER_BI_PRO: CountViolation.'
        }
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:actionData -Config $script:cfg
        $u = ($plan.Phases | Where-Object Number -eq 1).Packages[0].Users[0]
        $u.Licenses | Should -Be 'Microsoft 365 E3'
        $u.Rec | Should -BeExactly 'License assignment failed: Power BI Pro: CountViolation.'
        $row.Assessment | Should -BeExactly 'License assignment failed: POWER_BI_PRO: CountViolation.'
    }

    It 'Defaults enrichment fields when the columns are absent (minimal fixture rows)' {
        $rows = @( (New-Row 'a@c.com' 'DISABLED_ACCOUNT' '500') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $u = ($plan.Phases | Where-Object Number -eq 1).Packages[0].Users[0]
        $u.Licenses | Should -Be ''
        $u.AnnualCostEUR | Should -Be 0
        $u.Rec | Should -Be ''
    }

    It 'Always returns all three phases, empty ones included' {
        $plan = Build-RemediationPlan -UserRows @() -ActionData $script:actionData -Config $script:cfg
        $plan.Phases.Count | Should -Be 3
        ($plan.Phases | ForEach-Object { $_.Packages }).Count | Should -Be 0
        $plan.Totals.SavingsEUR | Should -Be 0
        $plan.Totals.EffortHours | Should -Be 0
    }

    It 'Does not drop compliance cost when the savings tag is mapped but the compliance tag is not' {
        $rows = @( (New-Row 'a@c.com' 'DORMANT;SOME_FUTURE_COMP' '300' '74') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $plan.Unplanned.Count | Should -Be 1
        $plan.Unplanned[0].ComplianceCostEUR | Should -Be 74
        ($plan.Phases | Where-Object Number -eq 2).Packages[0].SavingsEUR | Should -Be 300
    }

    It 'Computes a band per package and a combined total band' {
        $rows = @( (New-Row 'a@c.com' 'DISABLED_ACCOUNT' '21483') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        ($plan.Phases | Where-Object Number -eq 1).Packages[0].Band | Should -Be 'green'
        $plan.Totals.Band | Should -Be 'green'
    }
}

Describe 'Build-RemediationPlan savings-aware pick (Savings Breakdown)' {
    # PR A item 16 (2026-07-24, run 20260724_215811): a tag can be savings-capable in
    # general yet book 0 for THIS user -- teamssupportbe@/teamssupportde@ carry tags
    # STALE_SIGNIN; FRONTLINE_DOWNGRADE; INACTIVE_ADDON; TEAMS_PHONE with Savings=27.72
    # earned by INACTIVE_ADDON (Audio Conferencing), but the legacy first-non-hygiene
    # pick took FRONTLINE_DOWNGRADE (a hedged Review that itself books 0), so the
    # F-series package advertised money its own action cannot deliver. Column 98
    # (Task A1) names which tag(s) actually earned the row's savings; when present,
    # prefer the first mapped non-Hygiene tag that appears in that breakdown.
    BeforeAll {
        $script:actionDataA2 = Import-RemediationActions -Path $script:actionsPath
        $script:cfgA2 = @{ HourlyRateEUR = [decimal]125 }
    }

    It 'routes money to the tag that earns it, not the first savings-capable tag' {
        $rows = @([pscustomobject]@{
            'User Principal Name' = 'teamsbe@x.com'; 'Display Name' = 'Teams BE'; 'Department' = ''
            'License Friendly Names' = 'Office 365 E1; Microsoft 365 Audio Conferencing'
            'Annual License Cost (EUR)' = '236.52'; 'Estimated Annual Savings (EUR)' = '27.72'
            'Estimated Compliance Cost (EUR)' = '0'
            'Assessment' = 'stale | frontline blocked | AC idle | phone'
            'Assessment Category' = 'Stale Sign-In'
            'All Tags' = 'STALE_SIGNIN; FRONTLINE_DOWNGRADE; INACTIVE_ADDON; TEAMS_PHONE'
            'Savings Breakdown' = 'INACTIVE_ADDON=27.72'
        })
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionDataA2 -Config $script:cfgA2
        $all = @($plan.Phases | ForEach-Object { $_.Packages })
        $fSeries = $all | Where-Object { $_.Tags -contains 'FRONTLINE_DOWNGRADE' }
        $addOn   = $all | Where-Object { $_.Tags -contains 'INACTIVE_ADDON' }
        $fSeries | Should -BeNullOrEmpty            # user must NOT land in the F-series package
        $addOn | Should -Not -BeNullOrEmpty
        $addOn.SavingsEUR | Should -Be 27.72d
        $addOn.Users[0].UPN | Should -Be 'teamsbe@x.com'
    }

    It 'falls back to legacy pick when Savings Breakdown column is absent' {
        $rows = @([pscustomobject]@{
            'User Principal Name' = 'legacy@x.com'; 'Display Name' = 'L'; 'Department' = ''
            'License Friendly Names' = 'Office 365 E1'
            'Annual License Cost (EUR)' = '104.40'; 'Estimated Annual Savings (EUR)' = '27.72'
            'Estimated Compliance Cost (EUR)' = '0'; 'Assessment' = 'a | b'
            'Assessment Category' = 'Frontline Downgrade'
            'All Tags' = 'FRONTLINE_DOWNGRADE; INACTIVE_ADDON'
        })
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionDataA2 -Config $script:cfgA2
        $all = @($plan.Phases | ForEach-Object { $_.Packages })
        ($all | Where-Object { $_.Tags -contains 'FRONTLINE_DOWNGRADE' }) | Should -Not -BeNullOrEmpty
    }

    It 'a malformed Savings Breakdown value does not throw and still books the money somewhere' {
        # No '=', stray spaces, trailing ';' -- must not crash the whole run on one bad cell.
        $rows = @([pscustomobject]@{
            'User Principal Name' = 'malformed@x.com'; 'Display Name' = 'M'; 'Department' = ''
            'Estimated Annual Savings (EUR)' = '50'; 'Estimated Compliance Cost (EUR)' = '0'
            'All Tags' = 'FRONTLINE_DOWNGRADE; INACTIVE_ADDON'
            'Savings Breakdown' = ' garbage ; INACTIVE_ADDON = 50 ; ; '
        })
        { $script:planA2c = Build-RemediationPlan -UserRows $rows -ActionData $script:actionDataA2 -Config $script:cfgA2 } | Should -Not -Throw
        $sum = ($script:planA2c.Phases | ForEach-Object { $_.Packages } | Measure-Object -Property SavingsEUR -Sum).Sum
        $sum | Should -Be 50
    }

    It 'a row whose breakdown names only Hygiene tags still falls back to a non-Hygiene mapped tag' {
        # Breakdown says STALE_SIGNIN "earned" the money -- but STALE_SIGNIN is Hygiene
        # (always books 0 by design), so trusting the breakdown literally would strand
        # a paying user on a review tile. The earning-tag preference must still exclude
        # Hygiene actions, exactly like the legacy non-hygiene-first fallback.
        $rows = @([pscustomobject]@{
            'User Principal Name' = 'hygieneonly@x.com'; 'Display Name' = 'H'; 'Department' = ''
            'Estimated Annual Savings (EUR)' = '75'; 'Estimated Compliance Cost (EUR)' = '0'
            'All Tags' = 'STALE_SIGNIN; FRONTLINE_DOWNGRADE'
            'Savings Breakdown' = 'STALE_SIGNIN=75'
        })
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionDataA2 -Config $script:cfgA2
        $all = @($plan.Phases | ForEach-Object { $_.Packages })
        $stale = $all | Where-Object { $_.Tags -contains 'STALE_SIGNIN' }
        $frontline = $all | Where-Object { $_.Tags -contains 'FRONTLINE_DOWNGRADE' }
        $stale | Should -BeNullOrEmpty
        $frontline | Should -Not -BeNullOrEmpty
        $frontline.SavingsEUR | Should -Be 75
    }

    It 'distinguishes an absent Savings Breakdown column from a present-but-empty one' {
        # Present-but-empty must behave identically to absent (legacy pick), not throw
        # or silently claim nobody -- the property guard checks BOTH existence and content.
        $rows = @([pscustomobject]@{
            'User Principal Name' = 'empty@x.com'; 'Display Name' = 'E'; 'Department' = ''
            'Estimated Annual Savings (EUR)' = '30'; 'Estimated Compliance Cost (EUR)' = '0'
            'All Tags' = 'FRONTLINE_DOWNGRADE; INACTIVE_ADDON'
            'Savings Breakdown' = ''
        })
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionDataA2 -Config $script:cfgA2
        $all = @($plan.Phases | ForEach-Object { $_.Packages })
        ($all | Where-Object { $_.Tags -contains 'FRONTLINE_DOWNGRADE' }).SavingsEUR | Should -Be 30
    }
}

Describe 'Build-RemediationPlan -- unassigned pool package' {
    BeforeAll {
        $script:actionData2 = Import-RemediationActions -Path $script:actionsPath
        $script:cfg2 = @{ HourlyRateEUR = [decimal]125 }
        function script:New-SkuRow {
            param($Part, $Friendly, $Avail, $Price, $AppliesTo = 'User', $Lifecycle = '', $Status = 'Enabled', $CapabilityStatus = $null)
            [PSCustomObject]@{
                'SkuPartNumber' = $Part; 'Friendly Name' = $Friendly; 'AppliesTo' = $AppliesTo
                'Total' = 100; 'ConsumedUnits' = (100 - $Avail); 'Available' = $Avail
                'Monthly Unit Price (EUR)' = $Price
                'Next Lifecycle Date' = $Lifecycle; 'Subscription Status' = $Status; 'Is Trial' = 'False'
                'CapabilityStatus' = $CapabilityStatus
            }
        }
    }

    It 'Builds a Phase 1 pool package from paid unassigned seats' {
        $sku = @( (New-SkuRow 'SPE_E3' 'Microsoft 365 E3' 5 '33.10') )
        $plan = Build-RemediationPlan -UserRows @() -SkuRows $sku -ActionData $script:actionData2 -Config $script:cfg2
        $pool = ($plan.Phases | Where-Object Number -eq 1).Packages | Where-Object { $_.Tags -contains 'UNASSIGNED_POOL' }
        $pool | Should -Not -BeNullOrEmpty
        $pool.SavingsEUR | Should -Be ([decimal](5 * 33.10 * 12))
        $pool.UserCount | Should -Be 1   # one contributing SKU
    }

    It 'Leaves a per-server licence out of the true-down package (2026-10-01)' {
        $sku = @(
            (New-SkuRow 'MDATP_Server' 'Microsoft Defender for Endpoint Server' 8 '4.12')
            (New-SkuRow 'SPE_E3' 'Microsoft 365 E3' 5 '33.10')
        )
        $plan = Build-RemediationPlan -UserRows @() -SkuRows $sku -ActionData $script:actionData2 -Config $script:cfg2
        $pool = ($plan.Phases | Where-Object Number -eq 1).Packages | Where-Object { $_.Tags -contains 'UNASSIGNED_POOL' }
        $pool | Should -Not -BeNullOrEmpty
        $pool.SavingsEUR | Should -Be ([decimal](5 * 33.10 * 12))
        $pool.UserCount | Should -Be 1
        @($pool.Users | ForEach-Object { $_.UPN }) | Should -Not -Contain 'MDATP_Server'
    }

    It 'A per-server licence alone builds no true-down package' {
        $sku = @( (New-SkuRow 'MDATP_Server' 'Microsoft Defender for Endpoint Server' 8 '4.12') )
        $plan = Build-RemediationPlan -UserRows @() -SkuRows $sku -ActionData $script:actionData2 -Config $script:cfg2
        @(($plan.Phases | Where-Object Number -eq 1).Packages | Where-Object { $_.Tags -contains 'UNASSIGNED_POOL' }).Count | Should -Be 0
    }

    It 'Pool SKU row seat text omits "unassigned" (moved to the modal column header, 2026-07-13)' {
        $sku = @( (New-SkuRow 'SPE_E3' 'Microsoft 365 E3' 5 '33.10') )
        $plan = Build-RemediationPlan -UserRows @() -SkuRows $sku -ActionData $script:actionData2 -Config $script:cfg2
        $pool = ($plan.Phases | Where-Object Number -eq 1).Packages | Where-Object { $_.Tags -contains 'UNASSIGNED_POOL' }
        $pool.Users[0].Dept | Should -Be '5 seat(s)'
    }

    It 'Filters free, zero-price, and AppliesTo=Company SKUs (mirrors exec-summary pool rule)' {
        $sku = @(
            (New-SkuRow 'FLOW_FREE' 'Power Automate Free' 50 '0')
            (New-SkuRow 'CDS_FILE_CAPACITY' 'Dataverse Capacity' 3 '10.00' 'Company')
        )
        $plan = Build-RemediationPlan -UserRows @() -SkuRows $sku -ActionData $script:actionData2 -Config $script:cfg2
        @(($plan.Phases | Where-Object Number -eq 1).Packages) | Should -BeNullOrEmpty
    }

    It 'Attaches the earliest Enabled renewal date as the deadline' {
        $sku = @(
            (New-SkuRow 'SPE_E3' 'Microsoft 365 E3' 5 '33.10' 'User' '27/06/2026')
            (New-SkuRow 'EXCHANGEENTERPRISE' 'Exchange Online (Plan 2)' 2 '7.10' 'User' '15/06/2026')
            (New-SkuRow 'OLD_SKU' 'Legacy' 1 '5.00' 'User' '01/01/2026' 'Suspended')  # ignored: not Enabled
        )
        $plan = Build-RemediationPlan -UserRows @() -SkuRows $sku -ActionData $script:actionData2 -Config $script:cfg2
        $pool = ($plan.Phases | Where-Object Number -eq 1).Packages | Where-Object { $_.Tags -contains 'UNASSIGNED_POOL' }
        $pool.DeadlineDate | Should -Be '15/06/2026'
    }

    It 'Pool savings are included in plan totals' {
        $sku = @( (New-SkuRow 'SPE_E3' 'Microsoft 365 E3' 5 '33.10') )
        $plan = Build-RemediationPlan -UserRows @() -SkuRows $sku -ActionData $script:actionData2 -Config $script:cfg2
        $plan.Totals.SavingsEUR | Should -Be ([decimal](5 * 33.10 * 12))
    }

    It 'Does not produce a pool package for over-assigned SKUs (Available < 0)' {
        $sku = @( (New-SkuRow 'SPE_E3' 'Microsoft 365 E3' -3 '33.10') )
        $plan = Build-RemediationPlan -UserRows @() -SkuRows $sku -ActionData $script:actionData2 -Config $script:cfg2
        @(($plan.Phases | Where-Object Number -eq 1).Packages) | Should -BeNullOrEmpty
    }

    It 'Excludes a Suspended CapabilityStatus SKU from the pool even with Available seats (DR-007)' {
        $sku = @( (New-SkuRow 'SPE_E3' 'Microsoft 365 E3' 5 '33.10' 'User' '' 'Enabled' 'Suspended') )
        $plan = Build-RemediationPlan -UserRows @() -SkuRows $sku -ActionData $script:actionData2 -Config $script:cfg2
        @(($plan.Phases | Where-Object Number -eq 1).Packages) | Should -BeNullOrEmpty
    }

    It 'Excludes a LockedOut CapabilityStatus SKU from the pool (DR-007)' {
        $sku = @( (New-SkuRow 'SPE_E3' 'Microsoft 365 E3' 5 '33.10' 'User' '' 'Enabled' 'LockedOut') )
        $plan = Build-RemediationPlan -UserRows @() -SkuRows $sku -ActionData $script:actionData2 -Config $script:cfg2
        @(($plan.Phases | Where-Object Number -eq 1).Packages) | Should -BeNullOrEmpty
    }

    It 'Includes a row lacking a CapabilityStatus value (back-compat for a trimmed CSV, DR-007)' {
        $sku = @( (New-SkuRow 'SPE_E3' 'Microsoft 365 E3' 5 '33.10') )
        $plan = Build-RemediationPlan -UserRows @() -SkuRows $sku -ActionData $script:actionData2 -Config $script:cfg2
        $pool = ($plan.Phases | Where-Object Number -eq 1).Packages | Where-Object { $_.Tags -contains 'UNASSIGNED_POOL' }
        $pool | Should -Not -BeNullOrEmpty
        $pool.SavingsEUR | Should -Be ([decimal](5 * 33.10 * 12))
    }

    It 'Includes an explicitly Enabled CapabilityStatus SKU in the pool (DR-007)' {
        $sku = @( (New-SkuRow 'SPE_E3' 'Microsoft 365 E3' 5 '33.10' 'User' '' 'Enabled' 'Enabled') )
        $plan = Build-RemediationPlan -UserRows @() -SkuRows $sku -ActionData $script:actionData2 -Config $script:cfg2
        $pool = ($plan.Phases | Where-Object Number -eq 1).Packages | Where-Object { $_.Tags -contains 'UNASSIGNED_POOL' }
        $pool | Should -Not -BeNullOrEmpty
        $pool.SavingsEUR | Should -Be ([decimal](5 * 33.10 * 12))
    }
}

Describe 'Build-RemediationPlan -- Totals.UserCount is a distinct real-people count' {
    BeforeAll {
        $script:actionData3 = Import-RemediationActions -Path $script:actionsPath
        $script:cfg3 = @{ HourlyRateEUR = [decimal]125 }
        function script:New-Row3 {
            param($UPN, $Tags, $Savings = '0', $Comp = '0')
            [PSCustomObject]@{
                'User Principal Name' = $UPN; 'Display Name' = $UPN.Split('@')[0]; 'Department' = 'IT'
                'All Tags' = $Tags
                'Estimated Annual Savings (EUR)' = $Savings
                'Estimated Compliance Cost (EUR)' = $Comp
            }
        }
        function script:New-SkuRow3 {
            param($Part, $Friendly, $Avail, $Price)
            [PSCustomObject]@{
                'SkuPartNumber' = $Part; 'Friendly Name' = $Friendly; 'AppliesTo' = 'User'
                'Total' = 100; 'ConsumedUnits' = (100 - $Avail); 'Available' = $Avail
                'Monthly Unit Price (EUR)' = $Price
                'Next Lifecycle Date' = ''; 'Subscription Status' = 'Enabled'; 'Is Trial' = 'False'
            }
        }
    }

    It 'Excludes pool package unassigned-SKU rows -- they are SKUs, not people' {
        $rows = @( (New-Row3 'a@c.com' 'DISABLED_ACCOUNT' '500') )
        $skus = @( (New-SkuRow3 'SPE_E3' 'Microsoft 365 E3' 5 '33.10'), (New-SkuRow3 'SPB' 'Business Premium' 3 '19.10') )
        $plan = Build-RemediationPlan -UserRows $rows -SkuRows $skus -ActionData $script:actionData3 -Config $script:cfg3
        # 1 real user + 2 pool SKU pseudo-rows -- the old sum-of-UserCount bug would read 3
        $plan.Totals.UserCount | Should -Be 1
    }

    It 'Includes a user whose ONLY action is in the compliance lane' {
        $rows = @( (New-Row3 'a@c.com' 'CA_COMPLIANCE' '0' '150') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData3 -Config $script:cfg3
        # The old sum-across-savings-packages-only bug would read 0
        $plan.Totals.UserCount | Should -Be 1
    }

    It 'Counts a user once even when they hold both a savings package and an independent compliance package' {
        $rows = @( (New-Row3 'a@c.com' 'DISABLED_ACCOUNT;CA_COMPLIANCE' '500' '150') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData3 -Config $script:cfg3
        $plan.Totals.UserCount | Should -Be 1
    }

    It 'Sums to the correct total across a mixed population (savings-only, compliance-only, both, and pool)' {
        # Deliberately sized so the OLD buggy sum-of-package-UserCount cannot
        # coincidentally match the correct distinct count: 2 savings-package members
        # (a, c) + 3 pool SKUs = 5 (old, wrong) vs. the correct distinct union
        # {a, b, c} = 3 (new) -- 5 != 3, so this fixture actually discriminates.
        $rows = @(
            (New-Row3 'a@c.com' 'DISABLED_ACCOUNT' '500'),               # savings only
            (New-Row3 'b@c.com' 'CA_COMPLIANCE' '0' '150'),              # compliance only
            (New-Row3 'c@c.com' 'DORMANT;PIM_COMPLIANCE' '300' '90')     # both
        )
        $skus = @(
            (New-SkuRow3 'SPE_E3' 'Microsoft 365 E3' 5 '33.10')          # pool -- must not count
            (New-SkuRow3 'SPB' 'Business Premium' 3 '19.10')
            (New-SkuRow3 'STANDARDPACK' 'Office 365 E1' 2 '8.70')
        )
        $plan = Build-RemediationPlan -UserRows $rows -SkuRows $skus -ActionData $script:actionData3 -Config $script:cfg3
        $plan.Totals.UserCount | Should -Be 3
    }

    It 'Does not collapse two different blank-UPN rows into one person (real exports always populate UPN; this guards a malformed/trimmed CSV)' {
        $rows = @(
            (New-Row3 '' 'DISABLED_ACCOUNT' '500'),
            (New-Row3 '' 'DORMANT' '300')
        )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData3 -Config $script:cfg3
        # A naive HashSet keyed on raw UPN would collapse both blank UPNs into one
        # entry, undercounting the headline "N users" figure.
        $plan.Totals.UserCount | Should -Be 2
    }

    It 'Does not double-count a single blank-UPN row that lands in both the savings and compliance lanes' {
        # Regression guard: an earlier draft computed the blank-UPN placeholder key by
        # separately re-walking $pkgAcc.Values and $compAcc.Values after the fact, so a
        # row present in BOTH accumulators (same underlying $userObj reference) got a
        # different placeholder from each walk and was counted as two people.
        $rows = @( (New-Row3 '' 'DISABLED_ACCOUNT;CA_COMPLIANCE' '500' '150') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData3 -Config $script:cfg3
        $plan.Totals.UserCount | Should -Be 1
    }
}

Describe 'RemediationActions coverage lockstep' {
    It 'Covers every remediation-relevant tag from the spec phase rules' {
        $data = Import-RemediationActions -Path $script:actionsPath
        $required = @(
            'DISABLED_ACCOUNT','DISABLED_ACCOUNT_REVIEW','SHARED_MAILBOX','DISABLED_SHARED_MAILBOX','NEVER_SIGNED_IN',
            'GUEST_REVIEW','VIRAL_CLEANUP','DUPLICATE','DUPLICATE_REVIEW','OVERLAPPING','DEFENDER_OVERLAP',
            'PBI_PRO_WASTE','PBI_OVERLAP','ARCHIVE_WASTE','REDUNDANT_ARCHIVE','OVER_LICENSED_ARCHIVE',
            'ENTRA_SUITE_OVERLAP','ENTRA_BUNDLE','VISIO_SEEDED',
            'DORMANT','STALE_SIGNIN','NO_ACTIVITY','AUTOMATION_ACCOUNT','FRONTLINE','FRONTLINE_RESCUE',
            'EXO_RIGHTSIZE','E3_TO_E1','F3_TO_F1','EXO_KIOSK','BIZ_DOWNGRADE','BIZ_BASIC_REVIEW',
            'ENTRA_P2_DOWNGRADE','WINDOWS_WASTE','INACTIVE_ADDON','E5_VOICE','AUDIO_CONF_SHELFWARE',
            'TEAMS_UNBUNDLING','CPC_DORMANT','CPC_NEVER_SIGNED_IN','CPC_LOW_USAGE',
            'COPILOT_RECLAIM','COPILOT_WATCHLIST','NEVER_ACTIVATED','STALE_ACTIVATION',
            'LEGACY_SERVICE','FORWARDING_MAILBOX','NON_HUMAN_PREMIUM','EXO_SHELFWARE',
            'DORMANT_ADMIN','BIZ_PREMIUM_WASTE','INTUNE_DEVICE_STALE','INTUNE_DEVICE_NEVER_SYNCED',
            'INACTIVE_HOLD','SHARED_MBX_CANDIDATE','SUITE_INVERSION','BUNDLE','BUNDLE_OPPORTUNITY',
            'FRANKENSTEIN','FRANKENSTEIN_FRONTLINE','FRANKENSTEIN_BUNDLE','DEVICE_ACCOUNT',
            # Audit #1: nine savings-bearing scenario tags (190/105/195/100/260/140) that
            # previously stranded recoverable euros in the Unplanned appendix.
            'E1_TO_BASIC','E3_TO_BP','APPS_ARBITRAGE','TEAMS_PHONE_RIGHTSIZE','CALLING_PLAN_SHELFWARE',
            'AI_ADDON_OVERLAP','BIZ_PREMIUM_INVERSION','BIZ_PURVIEW_WASTE','DEFENDER_REVIEW',
            # Adversarial-review follow-up: two more savings-bearing tags the #1 sweep missed --
            # ROOM_EQUIPMENT (160, mixed room+non-room SKU) and BACKGROUND_SYNC (050, abandoned device).
            'ROOM_EQUIPMENT','BACKGROUND_SYNC',
            'COMPLIANCE_GAP','PIM_COMPLIANCE','CA_COMPLIANCE','MDO_COMPLIANCE','CA_MDO_COMBINED',
            'RISK_CA_COMPLIANCE','INTUNE_ENROLLMENT_GAP','FRONTLINE_COMPLIANCE',
            # BF-031 (2026-08-14): ONBOARDING_WATCH existed in TagDisplay.psm1 but had no
            # action entry. Because it carries neither savings nor compliance cost, such a
            # user did not even reach the Unplanned appendix -- they dropped out of the plan
            # entirely. Verified on the 2026-07-30 reference run: Totals.UserCount 347 -> 365
            # with the recoverable total unchanged to the cent. "Hygiene": true so it can
            # never absorb the euros a co-fired paying action earned.
            #
            # COLD_STORAGE is deliberately NOT mapped (review finding, empirically verified):
            # 050 always emits its NO_ACTIVITY rec before the COLD_STORAGE one, so 'All Tags'
            # is always 'NO_ACTIVITY;COLD_STORAGE', and the single-claimant rule awards the
            # row to the first mapped tag -- NO_ACTIVITY -- at every savings level. An entry
            # here could never accumulate a user; it would be dead config carrying a
            # permanent lockstep obligation. Surfacing the archive/migration work as its own
            # item needs a separate lane, which is a design decision, not a bug fix.
            'ONBOARDING_WATCH'
        )
        foreach ($t in $required) {
            $data.Actions.ContainsKey($t) | Should -BeTrue -Because "spec phase rules list $t"
        }
    }
}

Describe 'Savings-bearing tags route to phased packages (audit #1)' {
    BeforeAll {
        $script:actionDataFin = Import-RemediationActions -Path $script:actionsPath
        $script:cfgFin = @{ HourlyRateEUR = [decimal]125 }
        function script:New-FinRow {
            param($UPN, $Tags, $Savings = '0')
            [PSCustomObject]@{
                'User Principal Name' = $UPN; 'Display Name' = $UPN.Split('@')[0]; 'Department' = 'IT'
                'All Tags' = $Tags
                'Estimated Annual Savings (EUR)' = $Savings
                'Estimated Compliance Cost (EUR)' = '0'
            }
        }
        # The nine savings-bearing tags emitted by scenarios 190/105/195/100/260/140.
        # Before the fix each routed a sole-savings user to the loud Unplanned appendix
        # because no RemediationActions.json key existed, so phase totals < exec total.
        $script:finTags = @(
            'E1_TO_BASIC','E3_TO_BP','APPS_ARBITRAGE',
            'TEAMS_PHONE_RIGHTSIZE','CALLING_PLAN_SHELFWARE',
            'AI_ADDON_OVERLAP','BIZ_PREMIUM_INVERSION','BIZ_PURVIEW_WASTE','DEFENDER_REVIEW',
            'ROOM_EQUIPMENT','BACKGROUND_SYNC'
        )
    }

    It 'Maps every previously-stranded savings tag to a RemediationActions.json entry' {
        foreach ($t in $script:finTags) {
            $script:actionDataFin.Actions.ContainsKey($t) | Should -BeTrue -Because "audit #1: $t must be a savings package, not Unplanned residue"
        }
    }

    It 'A sole-savings user on each tag lands in a phase package, never the Unplanned appendix' {
        foreach ($t in $script:finTags) {
            $rows = @( (New-FinRow 'u@c.com' $t '250') )
            $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionDataFin -Config $script:cfgFin
            $plan.Unplanned.Count | Should -Be 0 -Because "$t is now a mapped savings package"
            $pkgs = @($plan.Phases | ForEach-Object { $_.Packages })
            ($pkgs | Where-Object { $_.Tags -contains $t }).SavingsEUR | Should -Be 250 -Because "$t must carry its savings into the package"
        }
    }

    It 'Routes AI_ADDON_OVERLAP savings correctly when COPILOT_ACTIVE precedes it (real emission order)' {
        # 100-CopilotAdoption emits COPILOT_ACTIVE (unmapped, savings=0) before AI_ADDON_OVERLAP.
        # The savings must claim AI_ADDON_OVERLAP, not strand under the leading COPILOT_ACTIVE.
        $rows = @( (New-FinRow 'u@c.com' 'COPILOT_ACTIVE;AI_ADDON_OVERLAP' '350') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionDataFin -Config $script:cfgFin
        $plan.Unplanned.Count | Should -Be 0
        $pkgs = @($plan.Phases | ForEach-Object { $_.Packages })
        ($pkgs | Where-Object { $_.Tags -contains 'AI_ADDON_OVERLAP' }).SavingsEUR | Should -Be 350
    }
}

Describe 'Build-RemediationPlan -- SHARED_MAILBOX_RETAIN tag split (DR-016, decision D3)' {
    # DR-016 repro: 020-SharedMailbox's retain-only branches (mailbox size unknown / over
    # 50 GB / active archive) used to share the SHARED_MAILBOX tag with its two real-money
    # branches (safe-remove, MDO-netted swap). Under the engine's first-non-Hygiene-tag
    # single-claimant rule, a retain-branch mailbox that ALSO carries a genuine savings tag
    # (e.g. 210-ArchiveWaste's REDUNDANT_ARCHIVE) risked the SHARED_MAILBOX package
    # absorbing money that belongs to the OTHER tag once SHARED_MAILBOX itself became
    # Hygiene:true across the board -- or, before the split, simply mixed a $0 retain
    # finding into the same claimable-package bucket as a real removal. The fix carves the
    # 3 retain branches off onto a dedicated SHARED_MAILBOX_RETAIN tag (Hygiene:true), so
    # the engine's existing "first NON-Hygiene mapped tag wins" rule routes the euros to
    # whichever tag actually earned them.
    BeforeAll {
        $script:actionDataSmr = Import-RemediationActions -Path $script:actionsPath
        $script:cfgSmr = @{ HourlyRateEUR = [decimal]125 }
        function script:New-RowSmr {
            param($UPN, $Tags, $Savings = '0')
            [PSCustomObject]@{
                'User Principal Name' = $UPN; 'Display Name' = $UPN.Split('@')[0]; 'Department' = 'IT'
                'All Tags' = $Tags
                'Estimated Annual Savings (EUR)' = $Savings
                'Estimated Compliance Cost (EUR)' = '0'
            }
        }
    }

    It 'SHARED_MAILBOX_RETAIN has its own RemediationActions.json entry, marked Hygiene:true' {
        $script:actionDataSmr.Actions.ContainsKey('SHARED_MAILBOX_RETAIN') | Should -BeTrue
        $script:actionDataSmr.Actions['SHARED_MAILBOX_RETAIN'].Hygiene | Should -BeTrue
    }

    It 'DR-016 repro: a retain-branch shared mailbox with a real archive finding books the euros under the archive package, not a shared-mailbox tile' {
        # EXCHANGEENTERPRISE+EOA shared mailbox, 60 GB, no hold: 020 fires the over-50GB
        # retain branch (SHARED_MAILBOX_RETAIN, Savings=0) AND 210-ArchiveWaste fires
        # REDUNDANT_ARCHIVE with the real EOA add-on's annual cost as Savings -- 020 runs
        # first (Priority 20 < 210), so 'All Tags' orders SHARED_MAILBOX_RETAIN first.
        # Asserted inline (not just in the sibling "has its own entry" test) so this test
        # itself cannot pass by accident on an unmapped tag that never competes for the
        # euros in the first place -- the mechanism under test IS the Hygiene guard, and
        # this row shape only proves it works when the guard actually engages.
        $script:actionDataSmr.Actions.ContainsKey('SHARED_MAILBOX_RETAIN') | Should -BeTrue -Because 'the retain tag must be mapped (competing) before the Hygiene guard can be the thing keeping it from claiming the euros'
        $script:actionDataSmr.Actions['SHARED_MAILBOX_RETAIN'].Hygiene | Should -BeTrue -Because 'this is the guard that stops it winning the single-claimant race against REDUNDANT_ARCHIVE'
        $rows = @( (New-RowSmr 'shared@contoso.com' 'SHARED_MAILBOX_RETAIN;REDUNDANT_ARCHIVE' '124.80') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionDataSmr -Config $script:cfgSmr
        $pkgs = ($plan.Phases | ForEach-Object { $_.Packages })
        $archivePkg = $pkgs | Where-Object { $_.Action -eq 'Remove redundant archive add-ons' }
        $archivePkg | Should -Not -BeNullOrEmpty
        $archivePkg.SavingsEUR | Should -Be 124.80d
        ($pkgs | Where-Object { $_.Action -eq $script:actionDataSmr.Actions['SHARED_MAILBOX_RETAIN'].Action }) | Should -BeNullOrEmpty
        $plan.Unplanned.Count | Should -Be 0
    }

    It 'A retain-branch-only mailbox (no co-fired savings tag) still groups under its own Hygiene action at Savings=0' {
        $rows = @( (New-RowSmr 'shared2@contoso.com' 'SHARED_MAILBOX_RETAIN' '0') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionDataSmr -Config $script:cfgSmr
        $pkg = ($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq $script:actionDataSmr.Actions['SHARED_MAILBOX_RETAIN'].Action })
        $pkg | Should -Not -BeNullOrEmpty
        $pkg.UserCount | Should -Be 1
        $pkg.SavingsEUR | Should -Be 0
        $plan.Unplanned.Count | Should -Be 0
    }

    It 'A genuine SHARED_MAILBOX safe-remove/MDO-swap finding still books its own real euros untouched' {
        $rows = @( (New-RowSmr 'shared3@contoso.com' 'SHARED_MAILBOX' '80.00') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionDataSmr -Config $script:cfgSmr
        $pkg = ($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq 'Unlicense active shared mailboxes' })
        $pkg | Should -Not -BeNullOrEmpty
        $pkg.SavingsEUR | Should -Be 80.00
    }
}

Describe 'Build-RemediationPlan -- Unplanned keying (audit crit gap 5)' {
    BeforeAll {
        $script:actionData5 = Import-RemediationActions -Path $script:actionsPath
        $script:cfg5 = @{ HourlyRateEUR = [decimal]125 }
        function script:New-Row5 {
            param($UPN, $Tags, $Savings = '0', $Comp = '0')
            [PSCustomObject]@{
                'User Principal Name' = $UPN; 'Display Name' = $UPN.Split('@')[0]; 'Department' = 'IT'
                'All Tags' = $Tags
                'Estimated Annual Savings (EUR)' = $Savings
                'Estimated Compliance Cost (EUR)' = $Comp
            }
        }
    }

    It 'Keys stranded savings under the savings tag, not a leading compliance tag' {
        # A compliance-lane tag sorts first (lower priority number) but never earns the
        # euros. The Unplanned appendix must label the stranded money under the
        # non-compliance tag that produced it, not the compliance gap.
        $rows = @( (New-Row5 'u@c.com' 'CA_COMPLIANCE;FUTURE_UNMAPPED_SAVINGS' '400' '0') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData5 -Config $script:cfg5
        $plan.Unplanned.Count | Should -Be 1
        $plan.Unplanned[0].Tag | Should -Be 'FUTURE_UNMAPPED_SAVINGS'
        $plan.Unplanned[0].SavingsEUR | Should -Be 400
    }

    It 'Falls back to the first tag when every tag is compliance-lane' {
        # NOTE: this sub-test documents the all-compliance fallback contract; it is NOT a
        # witness for the fix (it yields 'CA_COMPLIANCE' both before and after). The
        # discriminating case is the first sub-test (mixed compliance + savings tag).
        $rows = @( (New-Row5 'u@c.com' 'CA_COMPLIANCE' '400' '0') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData5 -Config $script:cfg5
        $plan.Unplanned.Count | Should -Be 1
        $plan.Unplanned[0].Tag | Should -Be 'CA_COMPLIANCE'
        $plan.Unplanned[0].SavingsEUR | Should -Be 400
    }
}

Describe 'RemediationActions coverage lockstep -- derived from live scenario emissions (drift guard)' {
    BeforeAll {
        # Get-ScenarioTagCandidatesInLine (ScenarioTagScanner.psm1, shared with
        # TagDisplay.Tests.ps1's reverse-lockstep test) is the single place that
        # defines how a .Tag line (plain or conditional-expression) is parsed --
        # this drift guard and its regex self-test below, plus TagDisplay's own
        # scan, can never silently diverge on the pattern.
        Import-Module "$PSScriptRoot\ScenarioTagScanner.psm1" -Force
    }
    It 'Every scenario tag emitted with non-zero Savings has a RemediationActions.json key' {
        # Root fix for the audit #1 class: instead of trusting a hardcoded $required array,
        # derive the required set from the live scenarios. A rec-boundary walk attributes each
        # non-zero Savings to its effective tag (rec-level .Tag, or the scenario-level Tag when
        # the rec leaves .Tag unset). Any such tag missing from the JSON would strand its euros
        # in the Unplanned appendix (the exact failure mode behind #1, ROOM_EQUIPMENT, BACKGROUND_SYNC).
        $data = Import-RemediationActions -Path $script:actionsPath
        $scenDir = "$PSScriptRoot\..\scenarios"
        $strand = [System.Collections.Generic.List[string]]::new()
        foreach ($file in (Get-ChildItem $scenDir -Filter '*.ps1')) {
            $lines = Get-Content $file.FullName
            $scenTag = Get-ScenarioTopLevelTag -Lines $lines
            # Per-rec candidate-tag sets: a rec is bounded by [Recommendation]::new(). When a
            # rec carries a non-zero Savings, its candidate tags are every .Tag literal inside
            # it (branched if/else recs set several), or the scenario-level Tag when none.
            # Flag only when NONE of the candidates is mapped -- this tolerates the common
            # "branch A sets a mapped savings tag, branch B sets a savings=0 tag" shape (085
            # SUITE_INVERSION/E5_CONSOLIDATION, 100 AI_ADDON_OVERLAP/AI_OVERLAP_REVIEW) and the
            # Savings-before-Tag ordering (150), while still catching a genuinely-unmapped tag.
            $recTags = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $recSav = $false
            $closeRec = {
                if ($recSav) {
                    $cands = if ($recTags.Count -gt 0) { @($recTags) } elseif ($scenTag) { @($scenTag) } else { @() }
                    if ($cands.Count -gt 0 -and -not ($cands | Where-Object { $data.Actions.ContainsKey($_) })) {
                        $strand.Add("$($file.Name) -> $($cands -join '/')")
                    }
                }
            }
            foreach ($l in $lines) {
                if ($l -match '\[Recommendation\]::new\(\)') { & $closeRec; $recTags.Clear(); $recSav = $false }
                foreach ($cand in (Get-ScenarioTagCandidatesInLine -Line $l)) { [void]$recTags.Add($cand) }
                $sm = [regex]::Match($l, '\.Savings\s*=\s*(.+?)\s*(;|$)')
                if ($sm.Success -and $sm.Groups[1].Value.Trim() -ne '0') { $recSav = $true }
            }
            & $closeRec
        }
        $strand | Should -BeNullOrEmpty -Because "savings-bearing tags missing from RemediationActions.json strand euros in Unplanned: $($strand -join '; ')"
    }

    It 'Regex self-test: a conditional .Tag assignment yields BOTH branch tags as candidates' {
        # CPC_NEVER_SIGNED_IN and CPC_DORMANT are emitted ONLY via 150's conditional .Tag
        # assignment (no plain .Tag = 'CPC_...' literal exists anywhere in the scenario
        # files) -- their presence in the live scan's candidate set proves the conditional
        # regex pass actually ran, not just that it was defined and never exercised. Uses
        # the SAME Get-ScenarioTagCandidatesInLine helper as the drift guard above, so this
        # test can never silently diverge from what the guard actually scans for.
        $data = Import-RemediationActions -Path $script:actionsPath
        $seenTags = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $scenDir = "$PSScriptRoot\..\scenarios"
        foreach ($file in (Get-ChildItem $scenDir -Filter '*.ps1')) {
            foreach ($l in (Get-Content $file.FullName)) {
                foreach ($cand in (Get-ScenarioTagCandidatesInLine -Line $l)) { [void]$seenTags.Add($cand) }
            }
        }
        $seenTags.Contains('CPC_NEVER_SIGNED_IN') | Should -BeTrue -Because 'only reachable via the conditional-assignment regex pass'
        $seenTags.Contains('CPC_DORMANT')         | Should -BeTrue -Because 'only reachable via the conditional-assignment regex pass'
        # Both are expected to already be mapped today -- this test guards the SCANNER,
        # not the JSON; a real unmapped-tag regression is caught by the drift guard above.
        $data.Actions.ContainsKey('CPC_NEVER_SIGNED_IN') | Should -BeTrue
        $data.Actions.ContainsKey('CPC_DORMANT')         | Should -BeTrue
    }
}

Describe 'Build-RemediationPlan -- hold-verification prerequisite state (dynamic EXO wording)' {
    BeforeAll {
        $script:actionsPath = "$PSScriptRoot\..\remediation\RemediationActions.json"
        $script:actionData  = Import-RemediationActions -Path $script:actionsPath
        $script:cfg         = @{ HourlyRateEUR = [decimal]125 }
        # Row factory with an optional Missing Data Sources column, mirroring the
        # real LicenseOptimization CSV (UserContext.psm1 writes 'EXOConfig' into it
        # for EVERY user when Exchange Online was not connected during the run).
        function script:New-HoldRow {
            param($UPN, $Tags, $Savings = '0', $Missing = '')
            [PSCustomObject]@{
                'User Principal Name' = $UPN; 'Display Name' = $UPN.Split('@')[0]; 'Department' = 'IT'
                'All Tags' = $Tags
                'Estimated Annual Savings (EUR)' = $Savings
                'Estimated Compliance Cost (EUR)' = '0'
                'Missing Data Sources' = $Missing
            }
        }
    }

    It 'JSON: every hold-check prerequisite carries the swappable verified literal' {
        # The engine's could-not-be-verified swap keys on this exact opening literal --
        # a reworded entry that drops it silently loses the degraded-run honesty.
        # NEVER_SIGNED_IN added (deep-review DR-003, PR #81 pattern applied to 030's flat
        # zero-activity branch): 8 -> 9 entries.
        foreach ($tag in @('DORMANT','NO_ACTIVITY','AUTOMATION_ACCOUNT','DORMANT_ADMIN','SHARED_MAILBOX','EXO_SHELFWARE','SHARED_MBX_CANDIDATE','DISABLED_ACCOUNT','NEVER_SIGNED_IN')) {
            ($script:actionData.Actions[$tag].Prerequisites -join ' | ') |
                Should -Match '\(already verified by the audit' -Because "$tag must carry the swappable literal"
        }
    }

    It 'EXO data present: prerequisites keep the verified-by-the-audit wording' {
        $rows = @( (New-HoldRow 'a@c.com' 'DORMANT' '500' '') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $pkg = ($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq 'Reclaim dormant-user licenses' })
        ($pkg.Prerequisites -join ' | ') | Should -Match 'already verified by the audit'
        ($pkg.Prerequisites -join ' | ') | Should -Not -Match 'could not be verified'
    }

    It 'EXO data absent (EXOConfig in Missing Data Sources): wording swaps to could-not-be-verified' {
        $rows = @( (New-HoldRow 'a@c.com' 'DORMANT' '500' 'MailboxUsage; EXOConfig') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $pkg = ($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq 'Reclaim dormant-user licenses' })
        ($pkg.Prerequisites -join ' | ') | Should -Match 'could not be verified'
        ($pkg.Prerequisites -join ' | ') | Should -Not -Match 'already verified by the audit'
    }

    It 'A single EXOConfig row flips the wording for every package in the plan' {
        # EXOConfig is a tenant-level condition (LkpMailboxType empty = stamped on all
        # users), so one sighting is authoritative for the whole run.
        $rows = @(
            (New-HoldRow 'a@c.com' 'DORMANT' '500' 'EXOConfig'),
            (New-HoldRow 'b@c.com' 'SHARED_MAILBOX' '120' '')
        )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $shared = ($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq 'Unlicense active shared mailboxes' })
        ($shared.Prerequisites -join ' | ') | Should -Match 'could not be verified'
    }

    It 'Rows without the Missing Data Sources column (trimmed CSV) are treated as verified (back-compat)' {
        $rows = @( [PSCustomObject]@{
            'User Principal Name' = 'a@c.com'; 'Display Name' = 'a'; 'Department' = 'IT'
            'All Tags' = 'DORMANT'
            'Estimated Annual Savings (EUR)' = '500'
            'Estimated Compliance Cost (EUR)' = '0'
        } )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $pkg = ($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq 'Reclaim dormant-user licenses' })
        ($pkg.Prerequisites -join ' | ') | Should -Match 'already verified by the audit'
    }

    It 'A user whose own assessment says the mailbox was never swept also flips the wording' {
        <#
        Bruno decision 2026-07-26. EXOConfig only fires when the mailbox sweep came back
        GLOBALLY empty, so on a hybrid tenant -- where Exchange Online connects and returns
        the cloud mailboxes but never sees the on-premises ones -- it never fires, and this
        checklist kept telling the operator the hold was "already verified by the audit" for
        accounts the audit had not looked at. On the run that surfaced this that was 70 of 77
        disabled-account cards.

        Keyed on the marker the assessment ITSELF emits (Helpers.psm1's Get-HoldDisclosure and
        the scenario notes), not on a re-derivation from licence names or mailbox columns: the
        logic that decided the mailbox was unverified is the same logic that wrote that
        sentence, so the two can never disagree. A drift-guard below pins the literal.
        #>
        $row = New-HoldRow 'onprem@c.com' 'DORMANT' '500' ''
        $row | Add-Member -NotePropertyName 'Assessment' -NotePropertyValue `
            'Dormant for 200 days. NOTE: Exchange Online mailbox data is not available for this account, so hold status could not be verified -- confirm no hold or retention policy applies before removing the license.'
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:actionData -Config $script:cfg
        $pkg = ($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq 'Reclaim dormant-user licenses' })
        ($pkg.Prerequisites -join ' | ') | Should -Match 'could not be verified'
        ($pkg.Prerequisites -join ' | ') | Should -Not -Match 'already verified by the audit'
    }

    It 'A cross-premises ARCHIVE assessment also flips the wording (its hold is equally unreadable)' {
        <#
        The gap the on-premises suppression opens. Once a mailbox is known to be outside
        Exchange Online, Get-HoldDisclosure stops emitting the marker above -- correctly, since
        licence removal cannot endanger a mailbox we do not host. But the ONE case where it
        still matters keeps a disclosure with DIFFERENT wording: an on-premises primary mailbox
        with a licensed, cloud-resident Exchange Online archive, whose hold state is equally
        unreadable from Microsoft 365. Without this second marker that account's package would
        silently claim "already verified by the audit" -- a WORSE claim than before the
        suppression existed, for exactly the population that still needs the warning.
        #>
        $row = New-HoldRow 'onpremarchive@c.com' 'DORMANT' '500' ''
        # Fixture text refreshed to the one-sentence, boundary-joined Get-HoldDisclosure
        # wording (assessment-text plan, Task 1) so it keeps mirroring production; the marker
        # substring is unchanged.
        $row | Add-Member -NotePropertyName 'Assessment' -NotePropertyValue `
            'Dormant for 200 days. NOTE: this account has no Exchange Online mailbox, but a licensed, cloud-resident Exchange Online archive is provisioned and its hold state cannot be read from Microsoft 365 -- confirm no hold or retention policy applies before removing the license.'
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:actionData -Config $script:cfg
        $pkg = ($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq 'Reclaim dormant-user licenses' })
        ($pkg.Prerequisites -join ' | ') | Should -Match 'could not be verified'
        ($pkg.Prerequisites -join ' | ') | Should -Not -Match 'already verified by the audit'
    }

    It 'A suppressed on-premises assessment does NOT flip the wording (nothing was left unchecked)' {
        # The other half of the same decision: for an on-premises account with no cloud
        # archive there is no Microsoft 365 mailbox to hold anything, so the checklist should
        # keep its normal wording rather than hedging about a mailbox that is not there.
        $row = New-HoldRow 'onprem@c.com' 'DORMANT' '500' ''
        $row | Add-Member -NotePropertyName 'Assessment' -NotePropertyValue `
            'Dormant for 200 days. Review whether the license can be removed to reduce costs.'
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:actionData -Config $script:cfg
        $pkg = ($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq 'Reclaim dormant-user licenses' })
        ($pkg.Prerequisites -join ' | ') | Should -Match 'already verified by the audit'
    }

    It 'An assessment WITHOUT the marker still keeps the verified wording (guard against firing on every run)' {
        # Most rows legitimately have no mailbox -- unlicensed accounts, identity-only
        # licences. If this fired on mailbox-absence alone it would soften every package on
        # every tenant, which is the same as saying nothing.
        $row = New-HoldRow 'cloud@c.com' 'DORMANT' '500' ''
        $row | Add-Member -NotePropertyName 'Assessment' -NotePropertyValue `
            'Dormant for 200 days. Review whether the license can be removed to reduce costs.'
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:actionData -Config $script:cfg
        $pkg = ($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq 'Reclaim dormant-user licenses' })
        ($pkg.Prerequisites -join ' | ') | Should -Match 'already verified by the audit'
    }

    It 'The swapped wording does not blame collection (false on a hybrid tenant that DID collect)' {
        $row = New-HoldRow 'onprem@c.com' 'DORMANT' '500' ''
        $row | Add-Member -NotePropertyName 'Assessment' -NotePropertyValue `
            '-- NOTE: Exchange Online mailbox data is not available for this account, so hold status could not be verified.'
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:actionData -Config $script:cfg
        $pkg = ($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq 'Reclaim dormant-user licenses' })
        ($pkg.Prerequisites -join ' | ') | Should -Not -Match 'was not collected'
    }

    It 'Drift guard: Helpers.psm1 still emits the marker this engine keys on' {
        # If Get-HoldDisclosure's wording changes without this literal moving with it, the
        # swap above silently stops firing and the checklist quietly resumes over-claiming.
        $helpers = Get-Content -Raw (Join-Path $PSScriptRoot '..\modules\Helpers.psm1')
        $helpers | Should -Match 'Exchange Online mailbox data is not available for this account'
    }

    It 'Non-hold prerequisites survive the swap verbatim' {
        $rows = @( (New-HoldRow 'a@c.com' 'DORMANT' '500' 'EXOConfig') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $pkg = ($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq 'Reclaim dormant-user licenses' })
        $pkg.Prerequisites | Should -Contain 'Manager confirmation per user'
    }

    It 'NEVER_SIGNED_IN (deep-review DR-003): EXO data present keeps the verified-by-the-audit wording' {
        $rows = @( (New-HoldRow 'a@c.com' 'NEVER_SIGNED_IN' '400' '') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $pkg = ($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq 'Reclaim never-used licenses' })
        ($pkg.Prerequisites -join ' | ') | Should -Match 'already verified by the audit'
    }

    It 'NEVER_SIGNED_IN (deep-review DR-003): EXOConfig in Missing Data Sources swaps to could-not-be-verified' {
        $rows = @( (New-HoldRow 'a@c.com' 'NEVER_SIGNED_IN' '400' 'MailboxUsage; EXOConfig') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $pkg = ($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq 'Reclaim never-used licenses' })
        ($pkg.Prerequisites -join ' | ') | Should -Match 'could not be verified'
        ($pkg.Prerequisites -join ' | ') | Should -Not -Match 'already verified by the audit'
    }
}

Describe 'Build-RemediationPlan -- the unassigned pool skips what the executive summary''s pool skips: the tenant-level subscriptions (2026-10-12)' {
    # A tenant-level subscription (extra storage, a capacity, one plan, shared Cloud PCs) is bought, not assigned, so its "available" units are
    # no seats to true down. SummaryEngine's pool and this package read ONE test (Test-SkuIsTenantLevel: the catalogue's tenantLevelSkus list
    # and the subscription's own AppliesTo flag); the plan's total keeps equal to the headline only while they agree. A priced Dynamics 365 USER
    # licence with spare seats is an ordinary paid licence to both.
    BeforeAll {
        # Production import order (see the T2b note below): Helpers into the session and Initialize-SkuData FIRST, so the engine resolves
        # the same initialised Helpers instance and reads the catalogue's list.
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
        $null = Initialize-SkuData -ScriptRoot (Split-Path $PSScriptRoot -Parent) -WarningAction SilentlyContinue
        Import-Module "$PSScriptRoot\..\modules\TargetLicense.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force -DisableNameChecking
        $script:tpActions = Import-RemediationActions -Path (Join-Path (Split-Path $PSScriptRoot -Parent) 'remediation\RemediationActions.json')
        $script:tpCfg = @{ HourlyRateEUR = [decimal]125 }
        function script:New-TpSku {
            param($Part, $Friendly, $Avail, $Price, $AppliesTo = 'User')
            [PSCustomObject]@{
                'SkuPartNumber' = $Part; 'Friendly Name' = $Friendly; 'AppliesTo' = $AppliesTo
                'Total' = 100; 'ConsumedUnits' = (100 - $Avail); 'Available' = $Avail
                'Monthly Unit Price (EUR)' = $Price
                'Next Lifecycle Date' = ''; 'Subscription Status' = 'Enabled'; 'Is Trial' = 'False'; 'CapabilityStatus' = 'Enabled'
            }
        }
        function script:Get-TpPool {
            param($Skus)
            $plan = Build-RemediationPlan -UserRows @() -SkuRows $Skus -ActionData $script:tpActions -Config $script:tpCfg
            @(($plan.Phases | Where-Object Number -eq 1).Packages | Where-Object { $_.Tags -contains 'UNASSIGNED_POOL' })
        }
    }

    It 'a priced Dynamics 365 user licence with spare seats is in the true-down package; the extra storage (Company) and a Shared Use pool the catalogue names (flagged User) are not' {
        $pool = Get-TpPool @(
            (New-TpSku 'DYN365_ENTERPRISE_SALES' 'Dynamics 365 for Sales Enterprise Edition' 3 '91.00')
            (New-TpSku 'SHAREPOINTSTORAGE' 'Office 365 Extra File Storage' 900 '0.18' 'Company')
            (New-TpSku 'Windows_365_S_2vCPU_4GB_64GB' 'Windows 365 Shared Use 2 vCPU 4 GB 64 GB' 10 '49.80' 'User')
        )
        $pool.Count | Should -Be 1
        @($pool[0].Users | ForEach-Object { $_.UPN }) | Should -Be @('DYN365_ENTERPRISE_SALES')
        $pool[0].SavingsEUR | Should -Be ([decimal](3 * 91.00 * 12))
    }

    It 'CONTROL: an ordinary user-level licence beside them is in the package, so the exclusion is the tenant-level test''s doing' {
        $pool = Get-TpPool @(
            (New-TpSku 'POWER_BI_PRO' 'Power BI Pro' 10 '12.10')
            (New-TpSku 'Windows_365_S_2vCPU_4GB_64GB' 'Windows 365 Shared Use 2 vCPU 4 GB 64 GB' 10 '49.80' 'User')
        )
        $pool.Count | Should -Be 1
        @($pool[0].Users | ForEach-Object { $_.UPN }) | Should -Be @('POWER_BI_PRO')
    }
}

Describe 'Build-RemediationPlan TargetLicense wiring (T2b)' {
    # Task 23: the engine attaches plan.TargetLicense as a 5th return key. The pure-transform
    # lane (Phases/ComplianceLane/Unplanned/Totals) is the repo's regression net for every
    # existing consumer, so it must stay byte-identical whether or not -SkuData is supplied.
    BeforeAll {
        # Production import order (T2b contract 2): Helpers into the session and Initialize-SkuData
        # FIRST, so TargetLicense's dependency guard finds Get-SkuMonthlyPrice already present and
        # resolves to the SAME initialized Helpers instance. Import it after, and TargetLicense
        # nests a FRESH uninitialized Helpers -- every price reads 0 and the money silently
        # collapses to zero while every identity pin still passes. The X assertion below is
        # what catches that.
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
        $script:tlSku = Initialize-SkuData -ScriptRoot (Split-Path $PSScriptRoot -Parent) -WarningAction SilentlyContinue
        Import-Module "$PSScriptRoot\..\modules\TargetLicense.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force -DisableNameChecking
        $script:tlActions = Import-RemediationActions -Path (Join-Path (Split-Path $PSScriptRoot -Parent) 'remediation\RemediationActions.json')

        function New-TlRow {
            param([hashtable]$Over = @{})
            $r = [ordered]@{
                'User Principal Name'='a@x.com'; 'Display Name'='A'; 'Department'='D'
                'Account Enabled'='True'; 'Mailbox Type'='UserMailbox'; 'Admin Roles'=''
                'Assigned Licenses'='STANDARDPACK'; 'Annual License Cost (EUR)'='104.40'
                'All Tags'='FRONTLINE'; 'Missing Data Sources'=''
                'CA Policy Scope'=''; 'DLP User Scope'=''; 'MDO Policy Coverage'=''
                'Estimated Annual Savings (EUR)'='32.40'; 'Estimated Compliance Cost (EUR)'='0'
                'Uses Desktop Apps'='No'; 'No Desktop Apps'='Yes'; 'Mailbox Size (MB)'='1229'
                'Teams: Team Chat'='0'; 'Teams Intensity'='None'; 'Exchange Intensity'='Low'
                'Azure Virtual Desktop Evidence'='Not set up'   # a read tenant without the service: the view holds a base that carries its rights otherwise
            }
            foreach ($k in $Over.Keys) { $r[$k] = $Over[$k] }
            return [PSCustomObject]$r
        }
        $script:tlRows = @( (New-TlRow) )
        # Two-row Mixed-family fixture, shared by the gap#3 It and the pure-transform comparison
        # (a single-row plan cannot show a cross-row ordering or dedup difference).
        $script:tlMixSkuRows = @(
            [PSCustomObject]@{ SkuPartNumber='SPB'; ConsumedUnits='40'; Available='0'; 'Monthly Unit Price (EUR)'='0'; AppliesTo='User' }
            [PSCustomObject]@{ SkuPartNumber='SPE_E3'; ConsumedUnits='40'; Available='0'; 'Monthly Unit Price (EUR)'='0'; AppliesTo='User' }
        )
        $script:tlMixRows = @(
            (New-TlRow @{ 'User Principal Name'='biz@x.com'; 'Assigned Licenses'='SPB'; 'Annual License Cost (EUR)'='195.36' })
            (New-TlRow @{ 'User Principal Name'='ent@x.com'; 'Assigned Licenses'='SPE_E3'; 'Annual License Cost (EUR)'='476.04' })
        )

        # The 4 legacy keys, serialized -- the pure-transform comparison below.
        function Get-LegacyPlanJson {
            param($Plan)
            return (ConvertTo-Json -Depth 12 -InputObject @{
                Phases = $Plan.Phases; ComplianceLane = $Plan.ComplianceLane
                Unplanned = $Plan.Unplanned; Totals = $Plan.Totals
            })
        }
    }

    It 'omitting -SkuData keeps the 4 legacy keys and attaches an EMPTY TargetLicense (fail-closed)' {
        $plan = Build-RemediationPlan -UserRows $script:tlRows -ActionData $script:tlActions
        $plan.Keys | Should -Contain 'Phases'
        $plan.Keys | Should -Contain 'ComplianceLane'
        $plan.Keys | Should -Contain 'Unplanned'
        $plan.Keys | Should -Contain 'Totals'
        $plan.Keys | Should -Contain 'TargetLicense'
        $plan.TargetLicense | Should -Not -BeNullOrEmpty
        $plan.TargetLicense.AssessedCount | Should -Be 0
        $plan.TargetLicense.Disclaimer    | Should -BeLike 'Base-license view only.*'
        $plan.TargetLicense.MoneyBasis    | Should -Be 'BaseLicenseOnly'
        # 20 -> 21 at T3-26 (DependencyHeldCount, the fifth cohort counter).
        # 21 -> 22 with BlockedOnPremMailboxCount, a QUALIFIER on BlockedCount (not a sixth cohort
        # -- the five-way partition is unchanged): both surfaces read it to say that a held account
        # whose mailbox is on-premises stays held no matter how often the audit is re-run.
        # So the empty aggregate is the FULL 22-field shape, not a stub -- T3/T4 read these fields
        # unguarded, so a short empty object would surface as a renderer crash on a failed run.
        # Pinned by NAME, not by count: a count pin stays green through a rename, and through a
        # drop-plus-add that leaves the renderers reading a field nobody emits any more.
        (@($plan.TargetLicense.PSObject.Properties.Name) | Sort-Object) -join ',' | Should -Be 'AdditionalAnnualEUR,AssessedCount,BlockedCount,BlockedOnPremMailboxCount,CommittedAnnualEUR,ConsolidationLine,CorrectlySizedCount,CurrentBaseAnnualEUR,DependencyHeldCount,Disclaimer,ExcludedBuckets,ExcludedCount,FamilyLine,MixRows,MoneyBasis,NotAssessedBuckets,NotAssessedCount,OffsetByComplianceCount,OpportunityAnnualEUR,PriceGuardedCount,TargetBaseAnnualEUR,Users'
        $plan.TargetLicense.DependencyHeldCount | Should -Be 0
        # Fail-closed on the no-SkuData path too: no cohort was read, so nothing may be claimed
        # about anyone's mailbox location.
        $plan.TargetLicense.BlockedOnPremMailboxCount | Should -Be 0
    }

    It 'passing -SkuData populates the aggregate (AssessedCount > 0, X-Y=C+A, real prices)' {
        $plan = Build-RemediationPlan -UserRows $script:tlRows -ActionData $script:tlActions -SkuData $script:tlSku
        $plan.TargetLicense.AssessedCount        | Should -BeGreaterThan 0
        $plan.TargetLicense.OpportunityAnnualEUR | Should -Be ($plan.TargetLicense.CommittedAnnualEUR + $plan.TargetLicense.AdditionalAnnualEUR)
        # The X pin is the INITIALIZATION pin: a TargetLicense resolving an UNinitialized Helpers
        # instance prices every SKU at 0, which keeps X-Y=C+A true as 0=0+0 and reports a whole
        # tenant's base licensing as costing nothing.
        $plan.TargetLicense.CurrentBaseAnnualEUR | Should -Be (104.4d)
        @($plan.TargetLicense.Users).Count       | Should -Be 1
    }

    It 'Totals/Phases are byte-identical whether or not -SkuData is passed (pure-transform lane untouched)' {
        $p0 = Build-RemediationPlan -UserRows $script:tlRows -ActionData $script:tlActions
        $p1 = Build-RemediationPlan -UserRows $script:tlRows -ActionData $script:tlActions -SkuData $script:tlSku
        $p1.Totals.SavingsEUR | Should -Be $p0.Totals.SavingsEUR
        $p1.Totals.UserCount  | Should -Be $p0.Totals.UserCount
        @($p1.Phases).Count   | Should -Be @($p0.Phases).Count
        # -BeExactly, not -Be: string comparison in -Be is case-INSENSITIVE, so a tag, action
        # title or SKU differing only in case would slip through the whole net.
        (Get-LegacyPlanJson $p1) | Should -BeExactly (Get-LegacyPlanJson $p0)
        # Again on the two-row fixture -- a single-row plan has no ordering, no dedup and no
        # cross-row accumulation to disturb, so it cannot witness that class of regression.
        $m0 = Build-RemediationPlan -UserRows $script:tlMixRows -SkuRows $script:tlMixSkuRows -ActionData $script:tlActions
        $m1 = Build-RemediationPlan -UserRows $script:tlMixRows -SkuRows $script:tlMixSkuRows -ActionData $script:tlActions -SkuData $script:tlSku
        (Get-LegacyPlanJson $m1) | Should -BeExactly (Get-LegacyPlanJson $m0)
        $m1.Totals.UserCount | Should -Be $m0.Totals.UserCount
    }

    It 'gap#2 realization consistency: a user packaged under E3_TO_E1 (All Tags="E3_TO_E1; INACTIVE_ADDON") has its base slice Committed' {
        $row = New-TlRow @{
            'User Principal Name'='b@x.com'; 'Display Name'='B'; 'Assigned Licenses'='SPE_E3'
            'Annual License Cost (EUR)'='476.04'; 'All Tags'='E3_TO_E1; INACTIVE_ADDON'
            'Estimated Annual Savings (EUR)'='371.64'; 'Mailbox Size (MB)'='5000'
            'Teams: Team Chat'='40'; 'Teams Intensity'='Medium'
        }
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:tlActions -SkuData $script:tlSku
        $u = @($plan.TargetLicense.Users | Where-Object { $_.UPN -eq 'b@x.com' })[0]
        $u.Realization                          | Should -Be 'Committed'
        $plan.TargetLicense.CommittedAnnualEUR  | Should -BeGreaterThan ([decimal]0)
    }

    It 'gap#2 (discriminating): the recompute reuses the FIRST-PASS pick, so the Savings-Breakdown earning tag is not overridden by the first non-hygiene tag' {
        # All Tags leads with FRONTLINE_DOWNGRADE (implied rung F3) but column 98 says E3_TO_E1
        # (implied rung E1) earned the money, so the plan packages this user under E3_TO_E1.
        # A second, divergent tag-selection order here would feed the model FRONTLINE_DOWNGRADE,
        # whose F3 rung disagrees with the usage model's E1 -- a spurious divergence note AND
        # EUR 4.68/yr moved out of Committed (the sellable number) into Additional.
        $row = New-TlRow @{
            'User Principal Name'='c@x.com'; 'Display Name'='C'; 'Assigned Licenses'='SPE_E3'
            'Annual License Cost (EUR)'='476.04'; 'All Tags'='FRONTLINE_DOWNGRADE; E3_TO_E1'
            'Savings Breakdown'='E3_TO_E1=371.64'
            'Estimated Annual Savings (EUR)'='371.64'; 'Mailbox Size (MB)'='5000'
            'Teams: Team Chat'='40'; 'Teams Intensity'='Medium'
        }
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:tlActions -SkuData $script:tlSku
        # Assert the PREMISE too, not just the effect: the plan really did package it under E3_TO_E1.
        $pkgTags = @($plan.Phases | ForEach-Object { $_.Packages } | ForEach-Object { $_.Tags })
        $pkgTags | Should -Contain 'E3_TO_E1'
        $pkgTags | Should -Not -Contain 'FRONTLINE_DOWNGRADE'
        $u = @($plan.TargetLicense.Users | Where-Object { $_.UPN -eq 'c@x.com' })[0]
        $u.Divergence     | Should -BeFalse
        $u.DivergenceNote | Should -BeNullOrEmpty
        $plan.TargetLicense.CommittedAnnualEUR  | Should -Be (371.64d)
        $plan.TargetLicense.AdditionalAnnualEUR | Should -Be ([decimal]0)
    }

    It 'gap#3: a Mixed tenant family passes through UNCHANGED -- each user derives their own ladder' {
        # Pre-flattening Mixed to Enterprise would put the Business-base user on the Enterprise
        # ladder and suppress the aggregate FamilyLine.
        $plan = Build-RemediationPlan -UserRows $script:tlMixRows -SkuRows $script:tlMixSkuRows -ActionData $script:tlActions -SkuData $script:tlSku
        (@($plan.TargetLicense.Users | Where-Object { $_.UPN -eq 'biz@x.com' })[0]).Family | Should -Be 'Business'
        (@($plan.TargetLicense.Users | Where-Object { $_.UPN -eq 'ent@x.com' })[0]).Family | Should -Be 'Enterprise'
    }

    It 'contract 1: an unlicensed row (the model returns nothing for it) is filtered before the aggregate binder' {
        # Get-TargetLicenseAggregate is [Parameter(Mandatory)][object[]] -- PowerShell rejects a
        # null ELEMENT at bind time, so an unfiltered collection throws mid-run instead of
        # producing a wrong number. The caller owns the filter.
        $rows = @(
            (New-TlRow @{ 'User Principal Name'='none@x.com'; 'Assigned Licenses'=''; 'Annual License Cost (EUR)'='0'; 'All Tags'=''; 'Estimated Annual Savings (EUR)'='0' })
            (New-TlRow)
        )
        { $script:tlNullPlan = Build-RemediationPlan -UserRows $rows -ActionData $script:tlActions -SkuData $script:tlSku } | Should -Not -Throw
        @($script:tlNullPlan.TargetLicense.Users | Where-Object { $_.UPN -eq 'none@x.com' }) | Should -BeNullOrEmpty
        $script:tlNullPlan.TargetLicense.AssessedCount | Should -Be 1
    }

    It 'a row with no tags at all is still assessed (the packaging loop skips it; the target-license pass must not)' {
        # No-findings rows are exactly the correctly-sized population this view exists to show.
        $rows = @( (New-TlRow @{ 'User Principal Name'='clean@x.com'; 'All Tags'=''; 'Estimated Annual Savings (EUR)'='0' }) )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:tlActions -SkuData $script:tlSku
        @($plan.TargetLicense.Users | Where-Object { $_.UPN -eq 'clean@x.com' }).Count | Should -Be 1
    }

    It 'fail-closed: a throwing target-license chain still returns the 4 legacy keys plus an empty aggregate' {
        { $script:tlFailPlan = Build-RemediationPlan -UserRows $script:tlRows -ActionData $script:tlActions -SkuData 'not-a-sku-table' -WarningAction SilentlyContinue } | Should -Not -Throw
        $script:tlFailPlan.Totals.SavingsEUR           | Should -Be (32.4d)
        $script:tlFailPlan.Keys                        | Should -Contain 'TargetLicense'
        $script:tlFailPlan.TargetLicense.AssessedCount | Should -Be 0
        $script:tlFailPlan.TargetLicense.Disclaimer    | Should -BeLike 'Base-license view only.*'
    }

    It 'fail-closed emits a VISIBLE warning (Write-Log is file-only, and a standalone post-processor run has no log file)' {
        Build-RemediationPlan -UserRows $script:tlRows -ActionData $script:tlActions -SkuData 'not-a-sku-table' -WarningVariable tlWarn -WarningAction SilentlyContinue | Out-Null
        @($tlWarn).Count      | Should -BeGreaterThan 0
        ($tlWarn -join ' ')   | Should -Match 'arget-license'
    }
    It 'an Unplanned row (savings-bearing but unmapped tag) books its base move as Additional, not Committed' {
        # The plan strands this user in the loud Unplanned appendix -- no package claims them --
        # so nothing about their base licence is committed, and the sellable Committed total must
        # not absorb their euros.
        # HONESTY NOTE: this pins the CONTRACT, and is not a witness for the "always supply
        # RealizedSavingsEUR, 0 included" choice in the engine. Verified by mutation -- dropping
        # that key leaves this green -- because the stranding tag is not a base-realizing tag, so
        # the slice fails the realization test on tag membership before the money is consulted.
        # The two only diverge once a scenario emits a base-realizing tag with no
        # RemediationActions.json entry, which is unreachable from a fixture today.
        $row = New-TlRow @{
            'User Principal Name'='strand@x.com'; 'Assigned Licenses'='SPE_E3'
            'Annual License Cost (EUR)'='476.04'; 'All Tags'='FUTURE_UNMAPPED_SAVINGS'
            'Estimated Annual Savings (EUR)'='400'; 'Mailbox Size (MB)'='5000'
            'Teams: Team Chat'='40'; 'Teams Intensity'='Medium'
        }
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $script:tlActions -SkuData $script:tlSku
        # Premise: the row really is stranded rather than packaged.
        @($plan.Unplanned).Count | Should -Be 1
        $plan.Unplanned[0].Tag   | Should -Be 'FUTURE_UNMAPPED_SAVINGS'
        $u = @($plan.TargetLicense.Users | Where-Object { $_.UPN -eq 'strand@x.com' })[0]
        $u.Realization                          | Should -Be 'Additional'
        $plan.TargetLicense.CommittedAnnualEUR  | Should -Be ([decimal]0)
        $plan.TargetLicense.AdditionalAnnualEUR | Should -BeGreaterThan ([decimal]0)
    }

    It 'gap#2 ordinal hand-off survives a skipped row: a no-tags row FIRST does not shift the next row''s attribution' {
        # The packaging loop `continue`s past a no-tags row, and the target-license pass re-derives
        # the same ordinal to look up what that loop decided. Increment the counter BELOW the
        # continue and every row after a skipped one reads its predecessor's slot -- here row 2
        # would find no attribution at all and its packaged E3 -> E1 move would silently drop out
        # of Committed. Mutation-verified: moving the increment below the continue turns this red.
        $rows = @(
            (New-TlRow @{ 'User Principal Name'='skip@x.com'; 'All Tags'=''; 'Estimated Annual Savings (EUR)'='0' })
            (New-TlRow @{
                'User Principal Name'='after@x.com'; 'Assigned Licenses'='SPE_E3'
                'Annual License Cost (EUR)'='476.04'; 'All Tags'='E3_TO_E1'
                'Estimated Annual Savings (EUR)'='371.64'; 'Mailbox Size (MB)'='5000'
                'Teams: Team Chat'='40'; 'Teams Intensity'='Medium'
            })
        )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:tlActions -SkuData $script:tlSku
        $u = @($plan.TargetLicense.Users | Where-Object { $_.UPN -eq 'after@x.com' })[0]
        $u.Realization                         | Should -Be 'Committed'
        $plan.TargetLicense.CommittedAnnualEUR | Should -Be (371.64d)
    }

    It 'D4: the Business-target gate closes when SkuRows is empty and stays open on a real small-tenant inventory' {
        # Get-TargetTenantContext cannot tell an unread SkuInventory from a genuine zero-seat
        # tenant (Seats=0 -> gate OPEN) and hands that precondition to this caller. Latent today
        # -- Build-TargetLicenseModel does not read the flag yet -- so the only way to pin it is
        # to capture what the engine actually passes.
        Mock -ModuleName RemediationEngine -CommandName Build-TargetLicenseModel -MockWith { return $null }

        Build-RemediationPlan -UserRows $script:tlRows -ActionData $script:tlActions -SkuData $script:tlSku | Out-Null
        Should -Invoke -ModuleName RemediationEngine -CommandName Build-TargetLicenseModel -Times 1 -Exactly `
            -ParameterFilter { $PlanContext.BusinessTargetsFeasible -eq $false }

        # Positive control: with a real (small) inventory the gate is open, so the assertion above
        # is discriminating rather than a filter that never matches anything.
        $small = @( [PSCustomObject]@{ SkuPartNumber='SPB'; ConsumedUnits='40'; Available='0'; 'Monthly Unit Price (EUR)'='0'; AppliesTo='User' } )
        Build-RemediationPlan -UserRows $script:tlRows -SkuRows $small -ActionData $script:tlActions -SkuData $script:tlSku | Out-Null
        Should -Invoke -ModuleName RemediationEngine -CommandName Build-TargetLicenseModel -Times 1 -Exactly `
            -ParameterFilter { $PlanContext.BusinessTargetsFeasible -eq $true }
    }

    It 'an explicitly null -SkuData warns (a caller malfunction), while omitting the parameter stays silent' {
        Build-RemediationPlan -UserRows $script:tlRows -ActionData $script:tlActions -SkuData $null -WarningVariable nullWarn -WarningAction SilentlyContinue | Out-Null
        @($nullWarn).Count  | Should -BeGreaterThan 0
        ($nullWarn -join ' ') | Should -Match 'supplied as null'
        Build-RemediationPlan -UserRows $script:tlRows -ActionData $script:tlActions -WarningVariable quietWarn -WarningAction SilentlyContinue | Out-Null
        @($quietWarn).Count | Should -Be 0
    }
}

# ============================================================
# A package that BOOKS money lists only the users it books it for (2026-08-28).
# A row can be conditionally zeroed by a hedge and still carry the savings-lane tag that routes
# it into a reclaim package -- so the plan told a consultant to reclaim a Cloud PC provisioned
# six days ago, or to unlicense a hold-bound shared mailbox, with EUR 0 beside the name.
# ============================================================
Describe 'Savings packages exclude zero-attribution members (2026-08-28)' {
    BeforeAll {
        # Reuse the file-level $script:actionsPath from the top BeforeAll -- rebuilding the
        # path here is what broke first (an escape ate a character out of the folder name).
        $script:zaActions = Import-RemediationActions -Path $script:actionsPath
        $script:zaCfg     = @{ HourlyRateEUR = [decimal]125 }
        function script:New-ZaRow {
            param([string]$Upn, [string]$Tags, [string]$Savings, [string]$Comp = '0')
            # 'Savings Breakdown' (col 98) is emitted UNCONDITIONALLY by OutputWriter, so a fixture
            # standing in for a real export must carry it -- without it the engine reads the run as
            # a legacy CSV with unmeasured attribution and stands the member filter down entirely.
            # Auto-derived to the honest value: the earning tag for a paying row, and an EMPTY cell
            # for a zero row, which is a MEASURED zero rather than missing data.
            $bd = if ([decimal]$Savings -gt 0) { "$(($Tags -split ';')[0])=$Savings" } else { '' }
            return [PSCustomObject]@{
                'User Principal Name' = $Upn; 'Display Name' = $Upn; 'Department' = 'IT'
                'All Tags' = $Tags
                'Estimated Annual Savings (EUR)' = $Savings
                'Estimated Compliance Cost (EUR)' = $Comp
                'Annual License Cost (EUR)' = '452.40'
                'License Friendly Names' = 'Windows 365 Enterprise 2 vCPU'
                'Savings Breakdown' = $bd
                'Assessment' = 'fixture'; 'Assessment Tier' = '2'
            }
        }
        function script:Get-ZaPkg {
            param($Rows, [string]$Action)
            $plan = Build-RemediationPlan -UserRows $Rows -SkuRows @() -ActionData $script:zaActions -Config $script:zaCfg
            return @($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq $Action })[0]
        }
    }

    It 'a hedged (EUR 0) member is dropped from a package that books money' {
        $rows = @(
            (New-ZaRow 'real@contoso.com'   'CPC_NEVER_SIGNED_IN' '452.40'),
            (New-ZaRow 'hedged@contoso.com' 'CPC_NEVER_SIGNED_IN' '0')
        )
        $pkg = Get-ZaPkg $rows 'Reclaim never-used Cloud PCs'
        $pkg.UserCount | Should -Be 1
        @($pkg.Users.UPN) | Should -Be @('real@contoso.com')
        $pkg.SavingsEUR | Should -Be 452.40d -Because 'the removed member contributed nothing, so no subtotal moves'
    }

    It 'a tag that books NOTHING keeps every member -- it IS the review' {
        # The discriminator is the ROUTING TAG's total, not the user's own figure. Measured on the
        # reference run: 'Downgrade Business Premium to Standard' (94 users) and 'Right-size
        # resource-account licensing' (29) book EUR 0 for everyone, and both are Hygiene:false --
        # a per-user or Hygiene-based rule would delete them outright.
        $rows = @(
            (New-ZaRow 'a@contoso.com' 'BIZ_PREMIUM_WASTE' '0'),
            (New-ZaRow 'b@contoso.com' 'BIZ_PREMIUM_WASTE' '0')
        )
        $pkg = Get-ZaPkg $rows 'Downgrade Business Premium to Standard'
        $pkg | Should -Not -BeNullOrEmpty -Because 'a whole-package review must survive'
        $pkg.UserCount | Should -Be 2
    }

    It 'KILLING MUTANT: the filter is tag-scoped, not a blanket zero-savings purge' {
        # Same two zero rows as above PLUS a paying row under a different tag. The review package
        # must still keep both of its zero members even though money exists elsewhere in the plan.
        $rows = @(
            (New-ZaRow 'a@contoso.com' 'BIZ_PREMIUM_WASTE' '0'),
            (New-ZaRow 'b@contoso.com' 'BIZ_PREMIUM_WASTE' '0'),
            (New-ZaRow 'c@contoso.com' 'CPC_NEVER_SIGNED_IN' '452.40')
        )
        (Get-ZaPkg $rows 'Downgrade Business Premium to Standard').UserCount | Should -Be 2
        (Get-ZaPkg $rows 'Reclaim never-used Cloud PCs').UserCount | Should -Be 1
    }

    It 'CRITICAL: a Hygiene review tag sharing one Action with a money tag keeps its members' {
        # The package key is "<phase>|<Action>", so two DIFFERENT tags pointing at the same Action
        # string merge into one accumulator. Four such pairs exist; two mix a Hygiene review tag
        # with a money-earning sibling. Under a PACKAGE-total discriminator every review member was
        # purged the moment the sibling booked money -- landing in no package AND not in Unplanned,
        # i.e. silently deleted from the deliverable. That is the exact population this filter
        # exists to protect, so it is pinned on both real merged pairs.
        $rows = @(
            (New-ZaRow 'saver@contoso.com'   'BIZ_DOWNGRADE'          '76.44'),
            (New-ZaRow 'review1@contoso.com' 'BIZ_BASIC_REVIEW'       '0'),
            (New-ZaRow 'review2@contoso.com' 'BIZ_BASIC_REVIEW'       '0'),
            (New-ZaRow 'fsaver@contoso.com'  'FRANKENSTEIN'           '50.00'),
            (New-ZaRow 'ffront@contoso.com'  'FRANKENSTEIN_FRONTLINE' '0')
        )
        $biz = Get-ZaPkg $rows 'Downgrade Business Standard to Basic'
        $biz.UserCount | Should -Be 3 -Because 'BIZ_BASIC_REVIEW earns nothing all run, so it IS the review'
        @($biz.Users.UPN) | Should -Contain 'review1@contoso.com'
        @($biz.Users.UPN) | Should -Contain 'review2@contoso.com'
        $fra = Get-ZaPkg $rows 'Consolidate stacked add-ons to suite'
        $fra.UserCount | Should -Be 2
        @($fra.Users.UPN) | Should -Contain 'ffront@contoso.com'
        # ...and nobody is lost from the headline count either.
        $plan = Build-RemediationPlan -UserRows $rows -SkuRows @() -ActionData $script:zaActions -Config $script:zaCfg
        $plan.Totals.UserCount | Should -Be 5
    }

    It 'CRITICAL: the earning tag inside a merged package still drops its own hedged member' {
        # The mirror of the test above -- widening to protect the review tag must not stop the
        # filter working on the tag that DID earn, or the fix has simply disabled itself.
        $rows = @(
            (New-ZaRow 'saver@contoso.com'  'BIZ_DOWNGRADE'    '76.44'),
            (New-ZaRow 'hedged@contoso.com' 'BIZ_DOWNGRADE'    '0'),
            (New-ZaRow 'review@contoso.com' 'BIZ_BASIC_REVIEW' '0')
        )
        $biz = Get-ZaPkg $rows 'Downgrade Business Standard to Basic'
        @($biz.Users.UPN) | Should -Not -Contain 'hedged@contoso.com' -Because 'its own tag earned, so its zero is the odd one out'
        @($biz.Users.UPN) | Should -Contain 'review@contoso.com'
        $biz.UserCount | Should -Be 2
    }

    It 'the filter can never empty a package -- a paying member always survives it' {
        # Pins the invariant that makes a UserCount -gt 0 guard unfalsifiable code: the filter only
        # engages when the total is positive, and that total is the sum of the very member figures
        # it tests, so at least one member is positive and is kept. Falsifiable -- a filter that
        # dropped by tag total WITHOUT the per-user escape would empty this package.
        $rows = @(
            (New-ZaRow 'real@contoso.com'   'CPC_NEVER_SIGNED_IN' '452.40'),
            (New-ZaRow 'hedged@contoso.com' 'CPC_NEVER_SIGNED_IN' '0')
        )
        $plan = Build-RemediationPlan -UserRows $rows -SkuRows @() -ActionData $script:zaActions -Config $script:zaCfg
        $all = @($plan.Phases | ForEach-Object { $_.Packages })
        $all.Count | Should -BeGreaterThan 0
        @($all | Where-Object { $_.UserCount -le 0 }) | Should -BeNullOrEmpty
    }

    It 'a whitespace-padded UPN is still counted in Totals.UserCount' {
        # $distinctUsers stores the TRIMMED UPN while the package member keeps the raw cell, and
        # OrdinalIgnoreCase does not ignore whitespace -- so without a matching .Trim() on the
        # surviving-UPN walk this user is visibly IN a rendered package yet subtracted from the
        # headline. Measured before the fix: package UserCount 1, Totals.UserCount 0.
        $rows = @( (New-ZaRow '  spaced@contoso.com  ' 'CPC_NEVER_SIGNED_IN' '452.40') )
        $plan = Build-RemediationPlan -UserRows $rows -SkuRows @() -ActionData $script:zaActions -Config $script:zaCfg
        $pkg = @($plan.Phases | ForEach-Object { $_.Packages })[0]
        $pkg.UserCount | Should -Be 1
        $plan.Totals.UserCount | Should -Be 1 -Because 'a member of a rendered package must never be subtracted'
    }

    It 'both lanes build under a Set-StrictMode -Version Latest caller (child process)' {
        # End-to-end smoke test in the REAL invocation shape: both post-processors call the engine
        # from a script running `Set-StrictMode -Version Latest` (M365-RemediationPlan.ps1,
        # M365-RemediationDoc.ps1), and Pester does not, so no in-process test covers it.
        #
        # It does NOT pin the `-not $isCompliance` guard, and the reason is worth recording: that
        # guard looks like StrictMode protection for the UserTags/TagSavings reads, but
        # Set-StrictMode does not cross into a module's own session state -- measured directly,
        # a module function reading a missing hashtable key returns $null while its StrictMode
        # caller throws on the identical read. Removing the guard leaves this test green. It is a
        # lane boundary, not a crash guard; do not claim otherwise in either direction.
        $repo = Split-Path -Parent $PSScriptRoot
        $script = @'
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath '__REPO__'
Import-Module ./modules/Helpers.psm1 -Force -DisableNameChecking
Import-Module ./modules/TargetLicense.psm1 -Force -DisableNameChecking
Import-Module ./modules/RemediationEngine.psm1 -Force -DisableNameChecking
$null = Initialize-SkuData -ScriptRoot (Get-Location).Path
$ad = Import-RemediationActions -Path './remediation/RemediationActions.json'
function New-StrictRow($upn, $tags, $sav, $comp) {
    [PSCustomObject]@{
        'User Principal Name' = $upn; 'Display Name' = $upn; 'Department' = 'IT'
        'All Tags' = $tags; 'Estimated Annual Savings (EUR)' = $sav
        'Estimated Compliance Cost (EUR)' = $comp
        'Annual License Cost (EUR)' = '452.40'; 'Assessment' = 'x'
    }
}
$rows = @(
    (New-StrictRow 'sav@x.com'  'CPC_NEVER_SIGNED_IN' '452.40' '0'),
    (New-StrictRow 'comp@x.com' 'CA_MDO_COMBINED'     '0'      '97.68'),
    (New-StrictRow 'both@x.com' 'CPC_NEVER_SIGNED_IN;CA_MDO_COMBINED' '0' '97.68')
)
$plan = Build-RemediationPlan -UserRows $rows -SkuRows @() -ActionData $ad
"COMPLIANCE=$(@($plan.ComplianceLane).Count) USERS=$($plan.Totals.UserCount)"
'@ -replace '__REPO__', $repo
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) "loa_strict_$([guid]::NewGuid().ToString('N')).ps1"
        try {
            Set-Content -LiteralPath $tmp -Value $script -Encoding UTF8
            $out = & pwsh -NoProfile -File $tmp 2>&1
            $joined = ($out | ForEach-Object { "$_" }) -join "`n"
            $joined | Should -Match 'COMPLIANCE=1' -Because "the compliance lane must build under StrictMode. Output was:`n$joined"
            $joined | Should -Match 'USERS=3' -Because 'a user suppressed from savings but present in compliance is still in scope'
            $joined | Should -Not -Match 'PropertyNotFound'
        } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }

    It 'the pool package''s SKU pseudo-rows cannot rescue a suppressed user from the count' {
        # The pool package reuses the UPN field for a SKU part number, so walking it into the
        # surviving-UPN set makes a part number look like a person. Contrived collision on purpose:
        # it is the only observable consequence, and pinning it is what stops the exclusion from
        # being deleted as "harmless". Without the UNASSIGNED_POOL skip the suppressed user below
        # is matched by the pool's own pseudo-row and wrongly stays in Totals.UserCount.
        $rows = @(
            (New-ZaRow 'real@contoso.com' 'CPC_NEVER_SIGNED_IN' '452.40'),
            (New-ZaRow 'ENTERPRISEPACK'   'CPC_NEVER_SIGNED_IN' '0')
        )
        $skus = @([PSCustomObject]@{
            'SkuPartNumber' = 'ENTERPRISEPACK'; 'Friendly Name' = 'Office 365 E3'
            'Available' = '3'; 'Monthly Unit Price (EUR)' = '20.00'
            'AppliesTo' = 'User'; 'CapabilityStatus' = 'Enabled'
            'Subscription Status' = 'Enabled'; 'Next Lifecycle Date' = ''; 'Is Trial' = 'False'
        })
        $plan = Build-RemediationPlan -UserRows $rows -SkuRows $skus -ActionData $script:zaActions -Config $script:zaCfg
        $pool = @($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { @($_.Tags) -contains 'UNASSIGNED_POOL' })
        $pool.Count | Should -Be 1 -Because 'the fixture must actually build a pool package or this test is vacuous'
        $plan.Totals.UserCount | Should -Be 1 -Because 'a SKU part number is not a person'
    }

    It 'a legacy CSV without Savings Breakdown is not filtered at all' {
        # Without col 98 the single-claimant pick cannot route an earner to the tag that actually
        # booked their money, so a mis-routed earner makes the wrong tag look productive and a
        # genuine review member under that tag would be DELETED on an inference known to be
        # unreliable. Reproduced before the guard: 'zero@' vanished on the legacy shape while
        # surviving on the same rows with the column. Attribution unmeasured => filter stands down.
        $legacy = @(
            ([PSCustomObject]@{
                'User Principal Name' = 'earner@contoso.com'; 'Display Name' = 'E'; 'Department' = 'IT'
                'All Tags' = 'CPC_NEVER_SIGNED_IN;DORMANT'
                'Estimated Annual Savings (EUR)' = '100.00'
                'Estimated Compliance Cost (EUR)' = '0'; 'Annual License Cost (EUR)' = '452.40'
                'Assessment' = 'x' }),
            ([PSCustomObject]@{
                'User Principal Name' = 'zero@contoso.com'; 'Display Name' = 'Z'; 'Department' = 'IT'
                'All Tags' = 'CPC_NEVER_SIGNED_IN'
                'Estimated Annual Savings (EUR)' = '0.00'
                'Estimated Compliance Cost (EUR)' = '0'; 'Annual License Cost (EUR)' = '452.40'
                'Assessment' = 'x' })
        )
        $plan = Build-RemediationPlan -UserRows $legacy -SkuRows @() -ActionData $script:zaActions -Config $script:zaCfg
        $upns = @($plan.Phases | ForEach-Object { $_.Packages } | ForEach-Object { $_.Users } | ForEach-Object { $_.UPN })
        $upns | Should -Contain 'zero@contoso.com' -Because 'attribution is unmeasured on a legacy export, so nobody is removed'
        $plan.Totals.UserCount | Should -Be 2

        # Control: the SAME rows carrying the column DO get filtered -- proves the guard keys on the
        # column and has not simply disabled the feature.
        $modern = foreach ($r in $legacy) {
            $h = [ordered]@{}
            foreach ($p in $r.PSObject.Properties) { $h[$p.Name] = $p.Value }
            $h['Savings Breakdown'] = if ($r.'User Principal Name' -eq 'earner@contoso.com') { 'CPC_NEVER_SIGNED_IN=100.00' } else { '' }
            [PSCustomObject]$h
        }
        $plan2 = Build-RemediationPlan -UserRows @($modern) -SkuRows @() -ActionData $script:zaActions -Config $script:zaCfg
        $upns2 = @($plan2.Phases | ForEach-Object { $_.Packages } | ForEach-Object { $_.Users } | ForEach-Object { $_.UPN })
        $upns2 | Should -Not -Contain 'zero@contoso.com' -Because 'with attribution measured, the hedged member is the odd one out'
    }

    It 'a blank-UPN row stays counted even when the filter removes it' {
        # PR #59's per-row sentinel. Deliberately conservative: a row with no UPN cannot be matched
        # against the surviving set at all, so it is left counted rather than silently dropped.
        $rows = @(
            (New-ZaRow 'real@contoso.com' 'CPC_NEVER_SIGNED_IN' '452.40'),
            (New-ZaRow ''                 'CPC_NEVER_SIGNED_IN' '0')
        )
        $plan = Build-RemediationPlan -UserRows $rows -SkuRows @() -ActionData $script:zaActions -Config $script:zaCfg
        $plan.Totals.UserCount | Should -Be 2
    }

    It 'the compliance lane is untouched -- it never books savings, so the filter must not reach it' {
        $rows = @( (New-ZaRow 'comp@contoso.com' 'CA_MDO_COMBINED' '0' '97.68') )
        $plan = Build-RemediationPlan -UserRows $rows -SkuRows @() -ActionData $script:zaActions -Config $script:zaCfg
        $lane = @($plan.ComplianceLane)
        $lane.Count | Should -BeGreaterThan 0
        @($lane[0].Users).Count | Should -Be 1 -Because 'a compliance member always books zero savings by definition'
    }

    It 'Totals.UserCount stops counting a user the plan no longer asks anyone to act on' {
        $rows = @(
            (New-ZaRow 'real@contoso.com'   'CPC_NEVER_SIGNED_IN' '452.40'),
            (New-ZaRow 'hedged@contoso.com' 'CPC_NEVER_SIGNED_IN' '0')
        )
        $plan = Build-RemediationPlan -UserRows $rows -SkuRows @() -ActionData $script:zaActions -Config $script:zaCfg
        $plan.Totals.UserCount | Should -Be 1 -Because 'the hedged user appears in no package and has no compliance action'
    }

    It 'but a suppressed user WITH a compliance action is still in scope' {
        # The subtraction must be precise: removed from the reclaim list, still a person the
        # engagement touches.
        $rows = @(
            (New-ZaRow 'real@contoso.com' 'CPC_NEVER_SIGNED_IN' '452.40'),
            (New-ZaRow 'both@contoso.com' 'CPC_NEVER_SIGNED_IN;CA_MDO_COMBINED' '0' '97.68')
        )
        $plan = Build-RemediationPlan -UserRows $rows -SkuRows @() -ActionData $script:zaActions -Config $script:zaCfg
        $plan.Totals.UserCount | Should -Be 2
    }
}

# ============================================================
# Spec Lane B (2026-08-29) -- EX-07(a) purchasing-vehicle prerequisite +
# EX-14 MDO compliant-scoping Steps text. TEXT-ONLY: surgical single-line JSON
# edits to exactly 5 keys (E1_TO_BASIC/E3_TO_BP/APPS_ARBITRAGE Prerequisites,
# MDO_COMPLIANCE/CA_MDO_COMBINED Steps). Every other key's Prerequisites/Steps
# must stay byte-identical to master 3d8c8a6.
# ============================================================
Describe 'Spec Lane B -- RemediationActions.json EX-07(a)/EX-14 text sweep' {
    BeforeAll {
        $script:sweepRaw = Get-Content $script:actionsPath -Raw | ConvertFrom-Json
        # Review finding (local review, HIGH): 'master:' is a MUTABLE ref -- the instant this
        # branch merges, master CONTAINS these very edits, and the "grew by exactly 1" /
        # Steps-must-have-grown / byte-identity gates below self-invalidate against their own
        # change (reviewer-simulated: the count reads +0, the Not-Be collapses to equal). Pin
        # to the IMMUTABLE base commit 3d8c8a6 instead -- the same hardcode-with-source-comment
        # pattern the sibling money-drift pins in Scenarios.Tests.ps1 already use for the exact
        # same reason (a fixed value with the commit named, not a ref that moves under it).
        $script:sweepMasterRaw = (git -C "$PSScriptRoot\.." show '3d8c8a6:remediation/RemediationActions.json') -join "`n" | ConvertFrom-Json
        $script:sweepPrereqFragment = 'Purchasing vehicle is CSP/MCA'
        $script:sweepStepsFragment = 'compliant scoping alternatives'
    }

    It 'GATE NON-VACUITY: the master snapshot was actually fetched (git show did not silently return nothing)' {
        $script:sweepMasterRaw.Actions.PSObject.Properties.Name.Count | Should -BeGreaterThan 20
        $script:sweepMasterRaw.Actions.E1_TO_BASIC.Prerequisites.Count | Should -Be 2 -Because 'master predates this sweep'
    }

    It 'E1_TO_BASIC/E3_TO_BP/APPS_ARBITRAGE Prerequisites grew by exactly 1, ending with the CSP/MCA element' {
        foreach ($tag in @('E1_TO_BASIC', 'E3_TO_BP', 'APPS_ARBITRAGE')) {
            $masterCount = $script:sweepMasterRaw.Actions.$tag.Prerequisites.Count
            $liveCount = $script:sweepRaw.Actions.$tag.Prerequisites.Count
            $liveCount | Should -Be ($masterCount + 1) -Because "$tag must gain exactly one Prerequisites element"
            $script:sweepRaw.Actions.$tag.Prerequisites[-1] | Should -Match ([regex]::Escape($script:sweepPrereqFragment)) -Because "$tag's new element must be the last one"
            # CONTENT, NOT THE MARKER. Reducing the whole element to the bare fragment above
            # still satisfies that -Match while deleting the restriction it exists to state and
            # the alternative that makes it actionable -- the reader would be left with a
            # purchasing-vehicle heading and no reason to care. Pin both substantive halves.
            $newPrereq = $script:sweepRaw.Actions.$tag.Prerequisites[-1]
            $newPrereq | Should -Match 'EA Enterprise Commitment' -Because "${tag}:the restriction itself is the finding, not the vehicle name"
            $newPrereq | Should -Match 'Frontline F-series' -Because "${tag}:and the compliant EA alternative, or an EA customer is left with a blocker and no route"
            # Existing elements stay byte-identical, in order.
            for ($i = 0; $i -lt $masterCount; $i++) {
                $script:sweepRaw.Actions.$tag.Prerequisites[$i] | Should -Be $script:sweepMasterRaw.Actions.$tag.Prerequisites[$i] `
                    -Because "$tag Prerequisites[$i] must be byte-identical to master"
            }
        }
    }

    It 'MDO_COMPLIANCE and CA_MDO_COMBINED Steps contain the compliant-scoping alternatives text, appended after the original Steps' {
        foreach ($tag in @('MDO_COMPLIANCE', 'CA_MDO_COMBINED')) {
            $masterSteps = $script:sweepMasterRaw.Actions.$tag.Steps
            $liveSteps = $script:sweepRaw.Actions.$tag.Steps
            $liveSteps | Should -Match ([regex]::Escape($script:sweepStepsFragment))
            $liveSteps.StartsWith($masterSteps) | Should -BeTrue -Because "$tag's original Steps text must be a byte-identical prefix"
            $liveSteps | Should -Not -Be $masterSteps -Because "$tag Steps must actually have grown"
            # CONTENT, NOT THE MARKER (same class as the Prerequisites pin above): replacing the
            # appended clause with the bare phrase 'compliant scoping alternatives' satisfies the
            # -Match while deleting BOTH workable options, leaving a heading and no instructions.
            $liveSteps | Should -Match 'MDO-entitled users' -Because "${tag}:the targeted-group option must name who the policies are aimed at"
            $liveSteps | Should -Match 'explicit exclusion group' -Because "${tag}:the exclusion option must survive"
            $liveSteps | Should -Match 'baseline EOP protection' -Because "${tag}:and the fact that makes excluding a seat safe for MDO"
        }
        # CA_MDO_COMBINED closes TWO policy sets, so its scoping advice has to cover both. It
        # previously carried MDO_COMPLIANCE's clause verbatim, so an operator could rescope MDO
        # exactly as instructed and leave the same unlicensed seats inside Conditional Access
        # scope -- the other half of the very gap this action exists to close.
        $caMdoSteps = $script:sweepRaw.Actions.CA_MDO_COMBINED.Steps
        $caMdoSteps | Should -Match 'Conditional Access policies at a group of Entra ID P1-entitled users' -Because 'the CA half needs its own targeted-group instruction, not MDO wording by implication'
        $caMdoSteps | Should -Match 'both policy sets' -Because 'and the exclusion group must be stated to cover both'
        # The EOP sentence stays MDO-specific because there is no CA equivalent: a seat excluded
        # from a CA policy simply stops being protected by it. Pinned so a later tidy-up cannot
        # flatten the asymmetry into one reassuring clause that is false for half of it.
        $caMdoSteps | Should -Match 'excluded from Conditional Access lose that policy' -Because 'the asymmetry between the two exclusions must be stated, not implied'
        $script:sweepRaw.Actions.MDO_COMPLIANCE.Steps | Should -Not -Match 'Conditional Access' -Because 'MDO_COMPLIANCE is the MDO-only action -- widening its text would misdescribe the finding it belongs to'
    }

    It 'COMPLIANCE_GAP is untouched (spec 1.4: do NOT touch it)' {
        $script:sweepRaw.Actions.COMPLIANCE_GAP.Steps | Should -Be $script:sweepMasterRaw.Actions.COMPLIANCE_GAP.Steps
        ($script:sweepRaw.Actions.COMPLIANCE_GAP.Prerequisites -join '|') | Should -Be ($script:sweepMasterRaw.Actions.COMPLIANCE_GAP.Prerequisites -join '|')
    }

    It 'GATE: every other Actions entry is byte-identical to master (Prerequisites and Steps)' {
        # These entries are deliberately updated actions, asserted above or by their owning
        # scenario tests. The immutable baseline predates the archive review and Exchange
        # rightsizing wording that this stacked branch carries.
        $touched = @('E1_TO_BASIC', 'E3_TO_BP', 'APPS_ARBITRAGE', 'MDO_COMPLIANCE', 'CA_MDO_COMBINED',
                     'EXO_RIGHTSIZE', 'OVER_LICENSED_ARCHIVE')
        # STACK-MATE, not drift. This branch sits on top of fix/ex03-inactive-hold (v0.9.183),
        # which legitimately rewrites INACTIVE_HOLD's Prerequisites (the licence-reassignment
        # wording). The baseline above is deliberately the IMMUTABLE 3d8c8a6, which PREDATES that
        # sibling change, so INACTIVE_HOLD reads as drift here even though this sweep never
        # touched it -- and it would keep reading as drift after lane A merges, because the pin
        # does not move.
        #
        # SCOPED TO ONE FIELD BY DESIGN. Lane A changes INACTIVE_HOLD's Prerequisites ONLY; its
        # Steps are byte-identical to the baseline (verified against 3d8c8a6). Excluding the whole
        # ENTRY would blind this gate to Steps drift on a Phase 3 / RiskClass High action --
        # "Convert held mailboxes to Inactive", which is about legal and records holds and is the
        # single worst entry in this file to let drift silently. So the exclusion covers the one
        # field the stack-mate actually touches, and Steps stay under the gate for every entry.
        $stackMatePrereqs = @('INACTIVE_HOLD')
        # A second stack-mate, same shape but the OTHER field: this branch also carries the
        # v0.9.206 bugfix run's B6 item, which rewords ONBOARDING_WATCH's Steps text (the card
        # no longer names an option "that can be acted on now" -- no in-band card offers one).
        # ONBOARDING_WATCH's Prerequisites are untouched by that fix, so only Steps is excused.
        #
        # A third, same shape (Kiosk already held, 2026-11-01, owner decision): EXO_KIOSK's Steps now say that
        # where another retained license already includes Exchange Kiosk the Plan 1 is removed and that Kiosk plan
        # enabled if it is disabled, in the same change (205 books the whole Plan 1 there). Its Action, Prerequisites
        # and VerificationQuestion are untouched, so only Steps is excused, and the companion non-vacuity It below
        # pins the new wording whole.
        #
        # A fourth, same shape (audit finding 33): OVERLAPPING's Steps now scope the removal to the licence each assessment names, because a row
        # can hold one direct assignment that is proven removable beside one that is not. Its Action, Prerequisites and effort are untouched, so
        # only Steps is excused, and the companion non-vacuity It below pins the new wording whole.
        # A fifth, same shape (audit finding 45): VIRAL_CLEANUP, because a row can hold a Power Apps trial that can go beside a Teams trial that may not.
        $stackMateSteps = @('ONBOARDING_WATCH', 'EXO_KIOSK', 'OVERLAPPING', 'VIRAL_CLEANUP')
        # ADDITIONS ARE INVISIBLE TO THE LOOP BELOW, which walks MASTER's keys: a brand-new
        # entry in the live JSON is never visited, so it slips past a gate whose name promises
        # "every other Actions entry". Compare the key sets first.
        # The allow-list is the same stack-mate escape hatch as $stackMatePrereqs, for the same
        # reason: PR #230 (feat/ex10-unattended) adds UNATTENDED_HUMAN_USE to this file, and the
        # deliberately IMMUTABLE 3d8c8a6 baseline will never contain it. Naming it keeps the gate
        # strict for everything NOT named, which is the point.
        # PBI_SHELFWARE/PBI_VIEWER_FREE/PBI_VIEWER_BLOCKED are the same kind of genuine addition,
        # from feat/pbi-activity-rightsize (Task 6) -- also absent from the immutable baseline.
        # PBI_UNLICENSED_CONSUMER joins them from feat/pbi-evidence-columns (A4): 177's
        # compliance-lane entry, likewise a genuine addition the immutable baseline cannot carry.
        # PBI_PPU_SHELFWARE / PBI_PPU_TO_PRO / PBI_PPU_UNRESOLVED join from
        # feat/pbi-ppu-activity (B1): 178's three Premium Per User verdicts, two savings
        # packages plus one Hygiene:true evidence-gap review. Same kind of genuine addition.
        $sweepExpectedAdditions = @('UNATTENDED_HUMAN_USE', 'PBI_SHELFWARE', 'PBI_VIEWER_FREE', 'PBI_VIEWER_BLOCKED', 'PBI_UNLICENSED_CONSUMER', 'PBI_PPU_ACCESS_REVIEW',
                                    'PBI_PPU_SHELFWARE', 'PBI_PPU_TO_PRO', 'PBI_PPU_UNRESOLVED')
        $masterKeys = @($script:sweepMasterRaw.Actions.PSObject.Properties.Name)
        $liveKeys   = @($script:sweepRaw.Actions.PSObject.Properties.Name)
        $unexpectedAdds = @($liveKeys | Where-Object { $_ -notin $masterKeys -and $_ -notin $sweepExpectedAdditions })
        $unexpectedAdds -join '; ' | Should -BeNullOrEmpty -Because 'a new Actions entry must be deliberate and named here, not slipped in under a byte-identity gate'
        # THE ALLOW-LIST MUST ONLY EVER EXCUSE A GENUINE ADDITION. An entry naming a key that
        # master already has would silently exempt that key from the drift loop below -- the
        # allow-list would become a hole in the very gate it belongs to. This is the assertion
        # that can fail: it does not depend on the allow-listed key existing yet (it does not,
        # on this branch), only on it not being an existing name.
        @($sweepExpectedAdditions | Where-Object { $_ -in $masterKeys }) -join '; ' |
            Should -BeNullOrEmpty -Because 'an allow-listed name that master already carries would mask real drift instead of excusing an addition'
        # Hold checks (2026-11-29): a check that named a litigation hold alone now names every hold and retention policy, or the
        # markers the audit read. Exact fragments, applied to the baseline, so every other byte stays pinned.
        $holdCheckPrereqs = @(
            , @('No litigation hold (already verified', 'No hold or retention marker on the mailbox (already verified')
            , @('No litigation hold on the mailbox (already verified', 'No license removal where the mailbox carries a hold or retention marker (already verified')
            , @("No litigation hold on the account's mailbox (already verified", 'No license removal where the mailbox carries a hold or retention marker (already verified')
            , @('Check litigation hold per mailbox (', 'Check holds and retention policies per mailbox (')
            , @('No litigation hold or active archive mailbox', 'No hold or retention policy and no active archive mailbox')
            , @('MDO / Litigation Hold dependency', 'MDO / hold or retention dependency')
            # Card 265 (2026-12-14): the downgrade keeps a mailbox that may still be needed, so the check names it.
            , @('Zero email and OneDrive usage confirmed over 90 days', 'Zero email and OneDrive usage confirmed over 90 days; the mailbox is no longer required, or stays on the mailbox license the assessment names')
            # Card 080 (2026-12-29): its two packages hold members bound for different plans (F3, F1, Office 365 E1, Business Basic, or Microsoft 365 E3
            # beside a Cloud PC), so each check says which target it belongs to and a Cloud PC check joins them. The whole checklist is the key, joined
            # as the loop joins it: card 255 shares the desktop check and keeps its own wording.
            , @('F-series eligibility (screen size / shared-shift device) per Microsoft terms|User confirmation of no desktop need',
                'For a Frontline (F3 or F1) target: F-series eligibility (screen size / shared-shift device) per Microsoft terms|For a Frontline (F3 or F1) target: user confirmation of no desktop need|For a Cloud PC holder: no plan below the one the assessment names (the Cloud PC needs Windows Enterprise, Intune and Entra ID P1)')
            , @('Archive under 50 GB|Compliance add-on costs netted in the audit figures',
                'Archive within the capacity the assessment states for its target plan (50 GB on the plan''s own archive; more only with the archiving add-on it names)|Compliance add-on costs netted in the audit figures|For a Cloud PC holder: no plan below the one the assessment names (the Cloud PC needs Windows Enterprise, Intune and Entra ID P1)')
        )
        $holdCheckSteps = @(
            # Product labels only. The instructions and their conditions stay pinned.
            , @('Teams Phone (MCOEV) for Teams Shared Devices (MCOCAP)', 'Microsoft Teams Phone Standard for Microsoft Teams Shared Devices')
            , @('do NOT apply MCOCAP', 'do not apply Microsoft Teams Shared Devices')
            , @('Domestic and International Calling Plan (MCOPSTN2) for the Domestic Calling Plan (MCOPSTN1)', 'Domestic and International Calling Plan for the Domestic Calling Plan')
            , @('verify no litigation hold;', 'verify that no hold or retention policy applies;')
            , @('verify no litigation hold or active archive;', 'verify that no hold or retention policy applies and there is no active archive;')
            , @('Verify hold status in EXO; remove license where no hold applies', 'Verify hold and retention status; remove license where no hold or retention policy applies')
            , @('Confirm zero usage pattern; reassign F1', 'Check delegates, forwarding and shared mailbox access; keep any mailbox or Azure Virtual Desktop license the assessment names; reassign F1')
            # Card 080 (2026-12-29): the steps point to the plan each assessment names and name none. Card 270: the package proposes no smaller plan itself.
            , @('Confirm eligibility and usage; reassign to F3/F1; monitor first month', 'Confirm usage and the checks that apply to the plan each assessment names; reassign to that plan and no other; monitor first month')
            , @('Confirm archive need; move to E1/Business Basic (both include a 50 GB archive natively)', 'Confirm archive need and size; move to the plan each assessment names, with any archiving add-on it names, and no other')
            , @('deactivate stale installs; right-size if usage stays zero', 'deactivate stale installs; consider a smaller plan only where the account''s own assessment proposes one')
        )
        $drift = [System.Collections.Generic.List[string]]::new()
        foreach ($p in $script:sweepMasterRaw.Actions.PSObject.Properties) {
            $tag = $p.Name
            if ($touched -contains $tag) { continue }
            $liveEntry = $script:sweepRaw.Actions.$tag
            if (-not $liveEntry) { $drift.Add("$tag missing from live JSON"); continue }
            if ($stackMateSteps -notcontains $tag) {
                $masterSteps = "$($p.Value.Steps)"
                foreach ($pair in $holdCheckSteps) { $masterSteps = $masterSteps.Replace($pair[0], $pair[1]) }
                if ($liveEntry.Steps -ne $masterSteps) { $drift.Add("$tag Steps drifted") }
            }
            if ($stackMatePrereqs -notcontains $tag) {
                # Hold wording (2026-11-28): "hold-bound X" became "X with a hold or retention marker"; every other byte stays pinned.
                $masterPrereq = (@($p.Value.Prerequisites) -join '|') -replace 'hold-bound (mailboxes|accounts|users|admins)', '$1 with a hold or retention marker'
                foreach ($pair in $holdCheckPrereqs) { $masterPrereq = $masterPrereq.Replace($pair[0], $pair[1]) }
                # No activity advises a right-size too, so its condition names both.
                if ($tag -eq 'NO_ACTIVITY') { $masterPrereq = $masterPrereq.Replace('No license removal where', 'No license removal or downgrade where') }
                $livePrereq = @($liveEntry.Prerequisites) -join '|'
                if ($livePrereq -ne $masterPrereq) { $drift.Add("$tag Prerequisites drifted") }
            }
        }
        $drift -join '; ' | Should -BeNullOrEmpty
    }

    It 'GATE NON-VACUITY: the INACTIVE_HOLD Prerequisites exclusion is load-bearing AND correctly scoped' {
        # Three assertions, because the exclusion is only defensible if all three hold.
        # (1) the entry still exists -- an excluded key that vanished would otherwise be invisible
        #     here (the main loop's missing-key check still covers it, this is belt-and-braces);
        # (2) its Prerequisites DO differ from the 3d8c8a6 baseline -- if lane A's change is ever
        #     reverted, the exclusion is dead weight narrowing the gate and must be deleted;
        # (3) its Steps DO NOT differ -- this is what justifies scoping the exclusion to one field.
        #     If lane A ever starts changing Steps too, this fails and forces a decision rather
        #     than letting the gate quietly widen.
        $script:sweepRaw.Actions.INACTIVE_HOLD | Should -Not -BeNullOrEmpty -Because 'the excluded entry must still exist'
        $liveHold = @($script:sweepRaw.Actions.INACTIVE_HOLD.Prerequisites) -join '|'
        $baseHold = @($script:sweepMasterRaw.Actions.INACTIVE_HOLD.Prerequisites) -join '|'
        $liveHold | Should -Not -Be $baseHold -Because 'lane A rewrites INACTIVE_HOLD Prerequisites; if it no longer does, delete $stackMatePrereqs'
        $script:sweepRaw.Actions.INACTIVE_HOLD.Steps | Should -Be $script:sweepMasterRaw.Actions.INACTIVE_HOLD.Steps `
            -Because 'the exclusion is scoped to Prerequisites ONLY; Steps drift on this Phase 3 / High-risk hold action must still be caught'
    }

    It 'GATE NON-VACUITY: the ONBOARDING_WATCH Steps exclusion is load-bearing AND correctly scoped' {
        # Mirror of the INACTIVE_HOLD check above, field-swapped: the v0.9.206 bugfix rewrites
        # ONBOARDING_WATCH's Steps text ONLY.
        $script:sweepRaw.Actions.ONBOARDING_WATCH | Should -Not -BeNullOrEmpty -Because 'the excluded entry must still exist'
        $liveWatchSteps = $script:sweepRaw.Actions.ONBOARDING_WATCH.Steps
        $baseWatchSteps = $script:sweepMasterRaw.Actions.ONBOARDING_WATCH.Steps
        $liveWatchSteps | Should -Not -Be $baseWatchSteps -Because 'the v0.9.206 fix rewrites ONBOARDING_WATCH Steps; if it no longer does, delete $stackMateSteps'
        $liveWatchPrereq = @($script:sweepRaw.Actions.ONBOARDING_WATCH.Prerequisites) -join '|'
        $baseWatchPrereq = @($script:sweepMasterRaw.Actions.ONBOARDING_WATCH.Prerequisites) -join '|'
        $liveWatchPrereq | Should -Be $baseWatchPrereq `
            -Because 'the exclusion is scoped to Steps ONLY; Prerequisites drift on this entry must still be caught'
    }

    It 'GATE NON-VACUITY: the EXO_KIOSK Steps exclusion is load-bearing, correctly scoped, and the new wording is pinned whole' {
        # Kiosk already held (2026-11-01): the exclusion is only defensible if all three hold.
        $kiosk = $script:sweepRaw.Actions.EXO_KIOSK
        $baseKiosk = $script:sweepMasterRaw.Actions.EXO_KIOSK
        $kiosk | Should -Not -BeNullOrEmpty -Because 'the excluded entry must still exist'
        $baseKiosk.Steps | Should -Be 'Confirm OWA-only; swap to Kiosk; verify 2 GB headroom' -Because 'non-vacuity: the immutable baseline carries the wording this change replaces'
        $kiosk.Steps | Should -BeExactly 'Confirm OWA-only use, 2 GB headroom and required archive coverage; where another retained license includes Exchange Kiosk, remove Exchange Plan 1 and enable that Kiosk plan if disabled as part of the same change; otherwise assess a switch to Kiosk'
        # The rest of the entry is the baseline's, so the exclusion cannot widen into the other fields.
        (@($kiosk.Prerequisites) -join '|') | Should -Be (@($baseKiosk.Prerequisites) -join '|') -Because 'the exclusion is scoped to Steps ONLY; Prerequisites drift on this entry must still be caught'
        foreach ($field in @('Action', 'Phase', 'EffortBaseMin', 'EffortPerUserMin', 'RiskClass', 'VerificationQuestion')) {
            [string]$kiosk.$field | Should -BeExactly ([string]$baseKiosk.$field) -Because "EXO_KIOSK $field is untouched by the Kiosk-already-held change"
        }
    }

    It 'GATE NON-VACUITY: the OVERLAPPING Steps exclusion is load-bearing, correctly scoped, and the new wording is pinned whole' {
        # Audit finding 33: the exclusion is only defensible if the baseline carries the old wording, the live file the new one, and nothing else moved.
        $overlap = $script:sweepRaw.Actions.OVERLAPPING
        $baseOverlap = $script:sweepMasterRaw.Actions.OVERLAPPING
        $overlap | Should -Not -BeNullOrEmpty -Because 'the excluded entry must still exist'
        $baseOverlap.Steps | Should -Be 'Remove direct assignment; group assignment remains authoritative' -Because 'non-vacuity: the immutable baseline carries the wording this change replaces'
        $overlap.Steps | Should -BeExactly 'Remove the direct assignment of each license the assessment names, and no other; the group or groups it names keep the license assigned'
        (@($overlap.Prerequisites) -join '|') | Should -Be (@($baseOverlap.Prerequisites) -join '|') -Because 'the exclusion is scoped to Steps ONLY; Prerequisites drift on this entry must still be caught'
        foreach ($field in @('Hygiene', 'Action', 'Phase', 'EffortBaseMin', 'EffortPerUserMin', 'RiskClass')) {
            [string]$overlap.$field | Should -BeExactly ([string]$baseOverlap.$field) -Because "OVERLAPPING $field is untouched by audit finding 33"
        }
    }

    It 'GATE NON-VACUITY: the VIRAL_CLEANUP Steps exclusion is load-bearing, correctly scoped, and the new wording is pinned whole' {
        $viral = $script:sweepRaw.Actions.VIRAL_CLEANUP
        $baseViral = $script:sweepMasterRaw.Actions.VIRAL_CLEANUP
        $viral | Should -Not -BeNullOrEmpty -Because 'the excluded entry must still exist'
        $baseViral.Steps | Should -Be 'Remove viral SKUs that overlap the paid suite; prevents provisioning conflicts' -Because 'non-vacuity: the immutable baseline carries the wording this change replaces'
        $viral.Steps | Should -BeExactly 'Remove each license the viral/exploratory assessment names, and no other; keep a Teams trial that a Teams Trial Transition review names; prevents provisioning conflicts'
        (@($viral.Prerequisites) -join '|') | Should -Be (@($baseViral.Prerequisites) -join '|') -Because 'the exclusion is scoped to Steps ONLY; Prerequisites drift on this entry must still be caught'
        foreach ($field in @('Hygiene', 'Action', 'Phase', 'EffortBaseMin', 'EffortPerUserMin', 'RiskClass')) {
            [string]$viral.$field | Should -BeExactly ([string]$baseViral.$field) -Because "VIRAL_CLEANUP $field is untouched by audit finding 45"
        }
    }

    It 'the edited JSON keeps single-line array formatting (no whole-file reformat)' {
        # Surgical line-edit contract: master and live must have the SAME line count.
        # Pinned to the immutable base commit 3d8c8a6, not the mutable 'master' ref -- same
        # self-invalidation-on-merge reason as $script:sweepMasterRaw's BeforeAll comment above.
        $liveLines = (Get-Content $script:actionsPath).Count
        $masterLines = @(git -C "$PSScriptRoot\.." show '3d8c8a6:remediation/RemediationActions.json').Count
        # The contract is "no whole-file reflow", NOT "the file never grows". A later release
        # may legitimately ADD an action, and with single-line array formatting each new
        # action is exactly one new line -- v0.9.188's UNATTENDED_HUMAN_USE is the first, and
        # a flat `Should -Be $masterLines` failed on it. Comparing the line delta to the KEY
        # delta keeps the original guard exactly as strong: a reflow explodes the line count
        # while the key count stays put, so the two diverge immediately.
        $liveKeys   = @($script:sweepRaw.Actions.PSObject.Properties).Count
        $masterKeys = @($script:sweepMasterRaw.Actions.PSObject.Properties).Count
        # The delta comparison alone is satisfied when BOTH deltas are zero, i.e. if the added
        # action were deleted the file would return to the base shape and this pass silently.
        # Deleting it DOES fail a dedicated test (Scenarios.Tests.ps1' "RemediationActions.json
        # carries the UNATTENDED_HUMAN_USE compliance-lane entry" -- mutation-verified: removing
        # the entry fails exactly that one), so the action is not unguarded. This assertion is
        # here for LOCALITY: the pair "expected additions" / "no reflow" should be readable
        # without cross-referencing another file (CodeRabbit on #230).
        $script:sweepRaw.Actions.PSObject.Properties.Name |
            Should -Contain 'UNATTENDED_HUMAN_USE' -Because 'the zero-savings compliance action must stay available to the remediation plan'
        ($liveLines - $masterLines) | Should -Be ($liveKeys - $masterKeys) `
            -Because 'the file may gain one line per added action, but must never be reflowed'
        ($liveKeys - $masterKeys) | Should -BeGreaterOrEqual 0 -Because 'actions are added, never silently dropped'
    }
}

# ============================================================
# Teams Rooms Pro -> Basic tenant package (owner decision 2026-10-11).
# The executive summary's Estimated Optimization Potential gained the Teams Rooms Pro-to-Basic amount; without a package
# of its own the plan's Totals.SavingsEUR would fall short of that headline by exactly that amount. The package is
# built from the SkuInventory CSV rows through the SAME function the summary calls, priced through the CSV's own
# 'Monthly Unit Price (EUR)' column, in Phase 2 (the verify-first, right-sizing phase), and its rows are LICENCES.
# ============================================================
Describe 'Build-RemediationPlan -- Teams Rooms Pro to Basic tenant package (2026-10-11)' {
    BeforeAll {
        $script:rmActions = Import-RemediationActions -Path $script:actionsPath
        $script:rmCfg = @{ HourlyRateEUR = [decimal]125 }
        # A SkuInventory CSV row (every cell a string, as Import-Csv returns it). Available '0' keeps the row out of the
        # unassigned-seat pool, so the Rooms package is the only tenant package unless a test adds a pool row.
        function script:New-RmSku {
            param([string]$Part, [string]$Friendly, [int]$Consumed, [string]$Price, [string]$Status = 'Enabled', [int]$Available = 0)
            [PSCustomObject]@{
                'SkuPartNumber' = $Part; 'Friendly Name' = $Friendly; 'AppliesTo' = 'User'; 'CapabilityStatus' = $Status
                'Total' = "$($Consumed + $Available)"; 'ConsumedUnits' = "$Consumed"; 'Available' = "$Available"
                'Monthly Unit Price (EUR)' = $Price
                'Next Lifecycle Date' = ''; 'Subscription Status' = 'Enabled'; 'Is Trial' = 'False'
            }
        }
        function script:New-RmUserRow {
            param([string]$Upn, [string]$Tags, [string]$Savings)
            $bd = if ([decimal]$Savings -gt 0) { "$(($Tags -split ';')[0])=$Savings" } else { '' }
            [PSCustomObject]@{
                'User Principal Name' = $Upn; 'Display Name' = $Upn; 'Department' = 'IT'; 'All Tags' = $Tags
                'Estimated Annual Savings (EUR)' = $Savings; 'Estimated Compliance Cost (EUR)' = '0'
                'Annual License Cost (EUR)' = '452.40'; 'Savings Breakdown' = $bd; 'Assessment' = 'fixture'
            }
        }
        function script:Get-RmPkg {
            param($Plan)
            @($Plan.Phases | ForEach-Object { $_.Packages } | Where-Object { @($_.Tags) -contains 'TEAMS_ROOMS_BASIC' })
        }
        function script:New-RmPlan {
            param([array]$Users = @(), [array]$Skus)
            Build-RemediationPlan -UserRows $Users -SkuRows $Skus -ActionData $script:rmActions -Config $script:rmCfg
        }
    }

    It 'books a Phase 2 package for three Pro rooms and no Basic room: 3 x 34.70 x 12, one licence row, no people' {
        $plan = New-RmPlan -Skus @(New-RmSku 'Microsoft_Teams_Rooms_Pro' 'Microsoft Teams Rooms Pro' 3 '34.70')
        $pkgs = @(Get-RmPkg $plan)
        $pkgs.Count | Should -Be 1
        $pkg = $pkgs[0]
        @(($plan.Phases | Where-Object Number -eq 2).Packages | Where-Object { @($_.Tags) -contains 'TEAMS_ROOMS_BASIC' }).Count | Should -Be 1 -Because 'Phase 2 is the right-sizing phase'
        $pkg.Phase | Should -Be 2
        $pkg.Action | Should -Be 'Move Teams Rooms Pro devices to the free Basic licence'
        $pkg.SavingsEUR | Should -Be (1249.2d)
        $pkg.RiskClass | Should -Be 'Low'
        $pkg.UserCount | Should -Be 1 -Because 'one row per held Pro SPELLING, not per room and not per person'
        @($pkg.Users).Count | Should -Be 1
        $pkg.Users[0].UPN | Should -Be 'Microsoft_Teams_Rooms_Pro'
        $pkg.Users[0].Name | Should -Be 'Microsoft Teams Rooms Pro'
        $pkg.Users[0].Dept | Should -Be '3 room(s)'
        $pkg.Users[0].SavingsEUR | Should -Be (1249.2d)
        @($pkg.Prerequisites).Count | Should -Be 2
        $pkg.Prerequisites[0] | Should -Be 'Confirm each room runs on certified Teams Rooms hardware (Basic requires it)'
        $pkg.Prerequisites[1] | Should -Be 'Basic is limited to 25 devices per tenant; the count here respects the free slots left'
        $pkg.Steps | Should -Be 'Assign Teams Rooms Basic to the selected rooms, then remove their Pro licence at the next renewal'
        $pkg.DeadlineDate | Should -BeNullOrEmpty
        $pkg.ComplianceCostEUR | Should -Be 0
        $plan.Totals.SavingsEUR | Should -Be (1249.2d)
        $plan.Totals.UserCount | Should -Be 0 -Because 'a licence is not a person'
    }

    It 'CONTROL: 25 Basic rooms fill the free slots, so there is no package' {
        $plan = New-RmPlan -Skus @(
            (New-RmSku 'Microsoft_Teams_Rooms_Pro' 'Microsoft Teams Rooms Pro' 3 '34.70'),
            (New-RmSku 'Microsoft_Teams_Rooms_Basic' 'Microsoft Teams Rooms Basic' 25 '0.00'))
        @(Get-RmPkg $plan).Count | Should -Be 0
        $plan.Totals.SavingsEUR | Should -Be 0
    }

    It 'CONTROL: 24 Basic rooms leave one slot - the package prices one room, and the row says how many rooms the licence holds' {
        $plan = New-RmPlan -Skus @(
            (New-RmSku 'Microsoft_Teams_Rooms_Pro' 'Microsoft Teams Rooms Pro' 3 '34.70'),
            (New-RmSku 'Microsoft_Teams_Rooms_Basic' 'Microsoft Teams Rooms Basic' 24 '0.00'))
        $pkg = @(Get-RmPkg $plan)[0]
        $pkg | Should -Not -BeNullOrEmpty
        $pkg.SavingsEUR | Should -Be (416.4d) -Because '1 x 34.70 x 12'
        $pkg.Users[0].Dept | Should -Be '3 room(s)'
        $pkg.Users[0].SavingsEUR | Should -Be (416.4d)
    }

    It 'prices through the SkuInventory CSV column: a CSV price of 40.00 books 3 x 40.00 x 12 whatever the catalogue says' {
        $plan = New-RmPlan -Skus @(New-RmSku 'Microsoft_Teams_Rooms_Pro' 'Microsoft Teams Rooms Pro' 3 '40.00')
        @(Get-RmPkg $plan)[0].SavingsEUR | Should -Be ([decimal]1440.00) -Because 'the catalogue price is 34.70; the plan prices what its own CSV says'
        # A European-format cell reads as money too (ConvertTo-RemDecimal, the same parser the pool uses).
        $eu = New-RmPlan -Skus @(New-RmSku 'Microsoft_Teams_Rooms_Pro' 'Microsoft Teams Rooms Pro' 3 '40,00')
        @(Get-RmPkg $eu)[0].SavingsEUR | Should -Be ([decimal]1440.00)
    }

    It 'spreads the movable rooms over the priced spellings in proportion, and the rows sum to the package to the cent' {
        $plan = New-RmPlan -Skus @(
            (New-RmSku 'MEETING_ROOM' 'Microsoft Teams Rooms Standard' 10 '28.50'),
            (New-RmSku 'Microsoft_Teams_Rooms_Pro' 'Microsoft Teams Rooms Pro' 20 '34.70'),
            (New-RmSku 'MTR_PREM' 'Microsoft Teams Rooms Premium' 2 '0'))
        $pkg = @(Get-RmPkg $plan)[0]
        $pkg.SavingsEUR | Should -Be ([decimal]9790.00) -Because 'the 25 free slots, at the blended 32.6333 a month'
        $pkg.UserCount | Should -Be 3 -Because 'three spellings, not 32 rooms'
        $byPart = @{}; foreach ($u in $pkg.Users) { $byPart[$u.UPN] = $u }
        $byPart['MEETING_ROOM'].SavingsEUR | Should -Be ([decimal]2850.00)
        $byPart['Microsoft_Teams_Rooms_Pro'].SavingsEUR | Should -Be ([decimal]6940.00)
        $byPart['MTR_PREM'].SavingsEUR | Should -Be 0 -Because 'a spelling with no price row is listed and never valued'
        $byPart['MTR_PREM'].Dept | Should -Be '2 room(s)'
        (($pkg.Users | ForEach-Object { $_.SavingsEUR } | Measure-Object -Sum).Sum) | Should -Be $pkg.SavingsEUR
    }

    It 'the rows still sum to the package to the cent when the proportional shares do not divide evenly' {
        $plan = New-RmPlan -Skus @(
            (New-RmSku 'MEETING_ROOM' 'Microsoft Teams Rooms Standard' 7 '28.50'),
            (New-RmSku 'Microsoft_Teams_Rooms_Pro' 'Microsoft Teams Rooms Pro' 5 '34.70'),
            (New-RmSku 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing' 'Microsoft Teams Rooms Pro without Audio Conferencing' 4 '33.33'),
            (New-RmSku 'Microsoft_Teams_Rooms_Basic' 'Microsoft Teams Rooms Basic' 20 '0'))
        $pkg = @(Get-RmPkg $plan)[0]
        $pkg | Should -Not -BeNullOrEmpty -Because 'five free slots remain'
        $pkg.UserCount | Should -Be 3
        # (7 x 28.50 + 5 x 34.70 + 4 x 33.33) = 506.32 a month over 16 rooms; 5 may move: 506.32 x 5 x 12 / 16 = 1898.70.
        $pkg.SavingsEUR | Should -Be (1898.7d)
        $byPart = @{}; foreach ($u in $pkg.Users) { $byPart[$u.UPN] = $u }
        # The first two rows are their proportional shares to the cent (748.125 and 650.625 round half to even) ...
        $byPart['MEETING_ROOM'].SavingsEUR | Should -Be (748.12d)
        $byPart['Microsoft_Teams_Rooms_Pro'].SavingsEUR | Should -Be (650.62d)
        # ... and the last priced row absorbs the remainder: its own share would be 499.95, the package needs 499.96.
        $byPart['Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing'].SavingsEUR | Should -Be (499.96d) -Because 'the last row takes the cent the rounded shares left over'
        ((ConvertTo-StableDecimal ($pkg.Users | ForEach-Object { $_.SavingsEUR } | Measure-Object -Sum).Sum)) | Should -Be $pkg.SavingsEUR
    }

    It 'a tenant whose Pro rooms all have no price gets no package (nothing to book)' {
        $plan = New-RmPlan -Skus @(New-RmSku 'MTR_PREM' 'Microsoft Teams Rooms Premium' 2 '0')
        @(Get-RmPkg $plan).Count | Should -Be 0
    }

    It 'only an Enabled subscription counts: a Suspended Pro subscription builds no package (CONTROL: Enabled does, above)' {
        $plan = New-RmPlan -Skus @(New-RmSku 'Microsoft_Teams_Rooms_Pro' 'Microsoft Teams Rooms Pro' 3 '34.70' 'Suspended')
        @(Get-RmPkg $plan).Count | Should -Be 0
    }

    It 'Totals.SavingsEUR carries the package beside the user package and the unassigned pool, and Totals.UserCount counts only the person' {
        $plan = New-RmPlan -Users @(New-RmUserRow 'dormant@contoso.com' 'DORMANT' '500') -Skus @(
            (New-RmSku 'SPE_E3' 'Microsoft 365 E3' 95 '33.10' 'Enabled' 5),
            (New-RmSku 'Microsoft_Teams_Rooms_Pro' 'Microsoft Teams Rooms Pro' 3 '34.70'))
        $plan.Totals.SavingsEUR | Should -Be ([decimal](500 + 5 * 33.10d * 12 + 3 * 34.70d * 12))
        $plan.Totals.UserCount | Should -Be 1
    }

    It 'the surviving-user walk skips the Rooms package: a part number cannot rescue a suppressed user from the count' {
        # Contrived on purpose, like the pool twin above: the only observable consequence of walking the Rooms package's
        # licence rows into the surviving-UPN set. 'MEETING_ROOM' is a hedged zero-money member of an earning tag, so the
        # emit-time filter drops it; without the TEAMS_ROOMS_BASIC skip the Rooms package's own pseudo-row would rescue it.
        $plan = New-RmPlan -Users @(
            (New-RmUserRow 'real@contoso.com' 'CPC_NEVER_SIGNED_IN' '452.40'),
            (New-RmUserRow 'MEETING_ROOM' 'CPC_NEVER_SIGNED_IN' '0')) -Skus @(New-RmSku 'MEETING_ROOM' 'Microsoft Teams Rooms Standard' 3 '28.50')
        @(Get-RmPkg $plan).Count | Should -Be 1 -Because 'the fixture must actually build the Rooms package or this test is vacuous'
        $plan.Totals.UserCount | Should -Be 1 -Because 'a licence part number is not a person'
    }

    It 'Totals.SavingsEUR equals the executive summary headline for the same tenant, under a Set-StrictMode -Version Latest caller (child process)' {
        # The cross-surface invariant the package exists for. Two readers (the summary from Graph-shaped objects, the plan
        # from CSV-shaped rows) must book the same euros for the same licences; one function does the arithmetic.
        $repo = Split-Path -Parent $PSScriptRoot
        $script = @'
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath '__REPO__'
Import-Module ./modules/Helpers.psm1 -Force -DisableNameChecking
Import-Module ./modules/TargetLicense.psm1 -Force -DisableNameChecking
Import-Module ./modules/RemediationEngine.psm1 -Force -DisableNameChecking
Import-Module ./modules/SummaryEngine.psm1 -Force -DisableNameChecking
$null = Initialize-SkuData -ScriptRoot (Get-Location).Path -WarningAction SilentlyContinue 6> $null
$inv = [System.Globalization.CultureInfo]::InvariantCulture
function New-Graph($part, $enabled, $consumed) {
    [PSCustomObject]@{ SkuPartNumber = $part; ConsumedUnits = $consumed; CapabilityStatus = 'Enabled'; AppliesTo = 'User'
        PrepaidUnits = [PSCustomObject]@{ Enabled = $enabled; Warning = 0; Suspended = 0 } }
}
function New-CsvRow($part, $enabled, $consumed) {
    [PSCustomObject]@{ 'SkuPartNumber' = $part; 'Friendly Name' = (Resolve-SkuFriendlyName $part); 'AppliesTo' = 'User'
        'CapabilityStatus' = 'Enabled'; 'Total' = "$enabled"; 'ConsumedUnits' = "$consumed"; 'Available' = "$($enabled - $consumed)"
        'Monthly Unit Price (EUR)' = (Get-SkuMonthlyPrice $part).ToString($inv); 'Next Lifecycle Date' = ''; 'Subscription Status' = 'Enabled'; 'Is Trial' = 'False' }
}
$user = [PSCustomObject]@{
    'User Principal Name' = 'dormant@contoso.com'; 'Display Name' = 'Dormant'; 'Department' = 'IT'; 'All Tags' = 'DORMANT'
    'Assessment Category' = 'Dormant'; 'Estimated Annual Savings (EUR)' = [decimal]500; 'Estimated Compliance Cost (EUR)' = '0'
    'Annual License Cost (EUR)' = [decimal]500; 'Savings Breakdown' = 'DORMANT=500'; 'Assessment' = 'fixture'
    'Assessment Tier' = '1'  # the subtotals read the row's tier (2026-11-08); a money row without one is refused
    'Assigned Licenses' = 'Microsoft 365 E3'; 'Security Coverage' = 'Basic'; 'Compliance Coverage' = 'Basic'
    'Mailbox Type' = 'UserMailbox'; 'User Type' = 'Member'; 'Admin Roles' = ''; 'Litigation Hold' = ''; 'Missing Data Sources' = ''
}
$spec = @(@('SPE_E3', 100, 95), @('Microsoft_Teams_Rooms_Pro', 3, 3), @('MEETING_ROOM', 2, 2))
$graph = @($spec | ForEach-Object { New-Graph $_[0] $_[1] $_[2] })
$csv   = @($spec | ForEach-Object { New-CsvRow $_[0] $_[1] $_[2] })
# The same tenant on the exec side: every seat paid, as the CSV rows' 'Is Trial' False says.
$lifecycle = @{}
foreach ($s in $spec) { $lifecycle[$s[0]] = @{ Status = 'Enabled'; IsTrial = $false; TotalLicenses = $s[1]; TrialLicenses = 0; PaidLicenses = $s[1]; UnclassifiedSubscriptions = 0; ListComplete = $true } }
$summary = Build-ExecutiveSummary -UserRows @($user) -SkuInventoryData @{ LkpSubscription = $lifecycle } -SubscribedSkus $graph
$headline = [decimal](@($summary | Where-Object { $_.Category -eq 'Estimated Optimization Potential' })[0].'Annual Amount (EUR)')
$ad = Import-RemediationActions -Path './remediation/RemediationActions.json'
$plan = Build-RemediationPlan -UserRows @($user) -SkuRows $csv -ActionData $ad -Config @{ HourlyRateEUR = [decimal]125 }
$rooms = @($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { @($_.Tags) -contains 'TEAMS_ROOMS_BASIC' })
"HEADLINE=$($headline.ToString($inv)) PLAN=$(([decimal]$plan.Totals.SavingsEUR).ToString($inv)) ROOMS=$(([decimal]$rooms[0].SavingsEUR).ToString($inv)) PKGS=$($rooms.Count)"
'@ -replace '__REPO__', $repo
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) "loa_rooms_$([guid]::NewGuid().ToString('N')).ps1"
        try {
            Set-Content -LiteralPath $tmp -Value $script -Encoding UTF8
            $out = & pwsh -NoProfile -File $tmp 2>&1
            $joined = ($out | ForEach-Object { "$_" }) -join "`n"
            $m = [regex]::Match($joined, 'HEADLINE=(?<h>[\d.]+) PLAN=(?<p>[\d.]+) ROOMS=(?<r>[\d.]+) PKGS=(?<n>\d+)')
            $m.Success | Should -BeTrue -Because "the child process must report its figures. Output was:`n$joined"
            $inv = [System.Globalization.CultureInfo]::InvariantCulture
            $rooms = [decimal]::Parse($m.Groups['r'].Value, $inv)
            $rooms | Should -BeGreaterThan 0 -Because 'non-vacuity: the tenant has a Rooms amount'
            [int]$m.Groups['n'].Value | Should -Be 1
            [decimal]::Parse($m.Groups['p'].Value, $inv) | Should -Be ([decimal]::Parse($m.Groups['h'].Value, $inv)) -Because 'the plan total and the headline are the same euros'
        } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }
}

# =====================================================================================================================
# Build-RemediationPlan -- the packages of the cards a licence's per-window grace holds back (Lane D, 2026-11-03, D3 part 3)
#
# 095, 176 and 178 hold a recently changed licence back: the card keeps its tag and books Savings 0. A user whose only card of the tag is held back
# therefore reaches the plan as a ZERO member of a tag that, beside a user whose licence is old enough, DID earn money -- the shape the engine's
# emit-time filter (2026-08-28, "a package that books money lists only the users it books it for") already removes, so the held-back user is not
# told to reclaim a licence the audit is not yet asking anyone to reclaim. Where NOTHING of the tag books (every holder is held back) the engine
# keeps every member: a tag that earns nothing all run IS the review. That second behaviour is the same as for the Savings-0 INACTIVE_ADDON hedge
# cards written when the activations report is unavailable; it is DISCLOSED CURRENT BEHAVIOUR, not new, and the Its below set the two side by side.
# The rows are the REAL cards of 095, 176 and 178 (seats whose licence dates come from the REAL Get-LoaLicenseStateEvidence), through the real
# Build-UserRow, written to the report CSV by the real Export-LicenseOptimizationCsv and read back with Import-Csv -- the shape the plan's
# post-processor reads (every cell text) -- before Build-RemediationPlan sees them.
# =====================================================================================================================
Describe 'Build-RemediationPlan -- a held-back card is no member of a package that books money, and a package where every holder is held back keeps them all (Lane D, 2026-11-03)' {
    BeforeAll {

        # -- the kit: REAL cards of 095, 176 and 178 on seats whose licence dates come from the REAL Get-LoaLicenseStateEvidence, through the real Build-UserRow --
        # (a test file that imported none of the modules below gets Helpers here; one that did keeps its own instance)
        if (-not (Get-Command Initialize-SkuData -ErrorAction SilentlyContinue)) { Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -DisableNameChecking }
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
        $script:gdRoot = (Resolve-Path "$PSScriptRoot\..").Path
        $script:gdSku = Initialize-SkuData -ScriptRoot $script:gdRoot -WarningAction SilentlyContinue
        $script:gdDefs = @(Import-Scenarios -Path (Join-Path $script:gdRoot 'scenarios') | Where-Object { $_._SourceFile -like '*095-Shelfware.ps1' -or $_._SourceFile -like '*176-PowerBiActivityRightsize.ps1' -or $_._SourceFile -like '*178-PowerBiPpuActivityReview.ps1' })
        if ($script:gdDefs.Count -ne 3) { throw "expected scenarios 095, 176 and 178, found $($script:gdDefs.Count)" }
        # The audit run's one instant: every licence's age is measured back from it.
        $script:gdRun = [datetime]::new(2026, 11, 3, 12, 0, 0, [System.DateTimeKind]::Utc)

        # A licensed, enabled member who is active elsewhere (120 emails, 45 Teams actions), holding $Skus. $Ages: part number -> how many days ago that licence's own
        # state changed, written into the evidence by the real builder (a licence without an age has no row: its date is unknown).
        function script:New-GdSeat {
            param([string]$Upn, [string[]]$Skus, [hashtable]$Ages)
            $ctx = [UserContext]::new()
            $ctx.UPN = $Upn; $ctx.DisplayName = 'Contoso User'; $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true; $ctx.UserType = 'Member'
            [decimal]$monthly = 0
            foreach ($sku in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $sku) }
            $ctx.SkuList = [string[]]$Skus
            $ctx.AssignedSkus = ($Skus -join '; ')
            $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
            $ctx.LicenseFriendly = ($Skus -join '+')
            $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:gdSku.SuiteIncludes -DisabledPlans $null
            $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
            $ctx.UnknownSkus = [string[]]@(Get-LoaUnknownSkus -SkuList $Skus -SkuData $script:gdSku)
            $ctx.HasUnknownSku = $ctx.UnknownSkus.Count -gt 0
            $ctx.SignInDataLoaded = $true; $ctx.LastSignIn = '2026-10-25'; $ctx.DaysSinceSignIn = 9
            $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''; $ctx.ForwardingTarget = ''
            $ctx.MailboxType = 'UserMailbox'; $ctx.MailboxLocation = 'Cloud'; $ctx.MailboxSizeMB = 1500
            $ctx.HasExchangeEntitlement = $true; $ctx.HasTeamsEntitlement = $true
            $ctx.HasAnyActivity = $true; $ctx.EmailTotal = 120; $ctx.TeamsTotal = 45
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $Upn }
            $ctx.MissingDataSources = [string[]]@()
            $rows = [System.Collections.Generic.List[object]]::new()
            $partOf = @{}
            $number = 0
            foreach ($part in $Ages.Keys) {
                $number++
                $skuId = '00000000-0000-0000-0000-{0:D12}' -f $number
                $partOf[$skuId] = $part
                $stamp = $script:gdRun.Subtract([timespan]::FromTicks([long][math]::Round([double]$Ages[$part] * [timespan]::TicksPerDay))).ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
                $rows.Add(@{ skuId = $skuId; assignedByGroup = $null; state = 'Active'; error = 'None'; lastUpdatedDateTime = $stamp })
            }
            $ctx.LicenseStateAsOfUtc = $script:gdRun
            $ctx.LicenseStateBySku = (Get-LoaLicenseStateEvidence -AssignmentStates $rows.ToArray() -SkuIdToPartNumber $partOf -AsOfUtc $script:gdRun)
            return $ctx
        }
        # The tenant: the reports 095 reads; -Pbi adds the Power BI activity token and a COMPLETE 27-day log in which this account did nothing (176's and 178's shape).
        function script:New-GdTenant {
            param([string]$Upn, [switch]$Pbi, [string[]]$DropToken = @(), [switch]$Truncated)
            $t = @{
                AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:gdSku; TenantFamily = 'Enterprise'; ReportPeriod = 'D90'; InactiveSignInDays = 30
                AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'M365AppUsageData')
                Lookups = @{ Activations = @{} }; UserLicenseOffTokensMap = @{}; UserDisabledPlansMap = @{ $Upn = @() }
                ExoConnected = $true; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
            }
            if ($Pbi) {
                $t.AvailableData = [string[]]@(@($t.AvailableData) + 'PbiActivityData')
                $t.PbiActivityLoaded = $true; $t.PbiActivityComplete = $true; $t.PbiActivityWindowDays = 27; $t.PbiActivityDaysRead = 28
                $t.PbiActivityProfile = @{}; $t.PbiDatasetMap = @{}; $t.PbiWorkspaceMapComplete = $true; $t.HasQualifyingPbiCapacity = $true
                $t.PbiWorkspaceMap = @{ 'ws-f64' = @{ Name = 'Contoso Sales'; CapacityId = 'cap-1'; Sku = 'F64'; CapacityState = 'Active'; AllowsFreeViewers = $true; IsPpu = $false; IsTrial = $false; IsUnresolvedCapacity = $false; Type = 'Workspace'; IsShared = $true } }
            }
            if ($Truncated) { $t.PbiActivityComplete = $false; $t.PbiActivityDaysRead = 12 }
            $t.AvailableData = [string[]]@($t.AvailableData | Where-Object { $_ -notin $DropToken })
            return $t
        }
        # One seat through the real chain: the scenario's REAL Evaluate (via the engine), then the row Build-UserRow writes for what it returned.
        function script:New-GdUser {
            param([string]$Upn, [string[]]$Skus, [hashtable]$Ages, [ValidateSet('095', '176', '178')][string]$Scenario, [string[]]$DropToken = @(), [switch]$Truncated, [object[]]$ExtraRecs = @())
            $ctx = New-GdSeat -Upn $Upn -Skus $Skus -Ages $Ages
            $tenant = New-GdTenant -Upn $Upn -Pbi:($Scenario -ne '095') -DropToken $DropToken -Truncated:$Truncated
            $def = @($script:gdDefs | Where-Object { $_._SourceFile -like "*$Scenario-*" })
            $recs = @(Invoke-Scenarios -Scenarios $def -Context $ctx -TenantContext $tenant)
            if ($recs.Count -eq 0) { throw "$Upn : scenario $Scenario wrote no card" }
            $recs = @($recs) + @($ExtraRecs | Where-Object { $null -ne $_ })
            $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData @{}
            return [PSCustomObject]@{ Recs = $recs; Row = $row; Ctx = $ctx }
        }
        $script:gpActions = Import-RemediationActions -Path $script:actionsPath
        $script:gpCfg = @{ HourlyRateEUR = [decimal]125 }
        $script:gpUsers = @{}
        $script:gpPlanCount = 0

        # Each user once: the seat, the licence and the card it writes.
        function script:Add-GpUser {
            param([string]$Key, [string[]]$Skus, [hashtable]$Ages, [string]$Scenario, [string[]]$DropToken = @())
            $script:gpUsers[$Key] = New-GdUser -Upn "$Key@contoso.com" -Skus $Skus -Ages $Ages -Scenario $Scenario -DropToken $DropToken
        }
        Add-GpUser 'tp-booked' @('SPE_E3', 'Microsoft_Teams_Premium') @{ Microsoft_Teams_Premium = 400 } '095'
        Add-GpUser 'tp-booked-2' @('SPE_E3', 'Microsoft_Teams_Premium') @{ Microsoft_Teams_Premium = 300 } '095'
        Add-GpUser 'tp-held' @('SPE_E3', 'Microsoft_Teams_Premium') @{ Microsoft_Teams_Premium = 5 } '095'
        Add-GpUser 'tp-held-2' @('SPE_E3', 'Microsoft_Teams_Premium') @{ Microsoft_Teams_Premium = 9 } '095'
        Add-GpUser 'tp-held-visio-booked' @('SPE_E3', 'Microsoft_Teams_Premium', 'VISIOCLIENT') @{ Microsoft_Teams_Premium = 5; VISIOCLIENT = 400 } '095'
        Add-GpUser 'visio-hedge' @('SPE_E3', 'VISIOCLIENT') @{ VISIOCLIENT = 400 } '095' -DropToken @('ActivationsData')
        Add-GpUser 'visio-hedge-2' @('SPE_E3', 'VISIOCLIENT') @{ VISIOCLIENT = 400 } '095' -DropToken @('ActivationsData')
        Add-GpUser 'pro-booked' @('SPE_E3', 'POWER_BI_PRO') @{ POWER_BI_PRO = 400 } '176'
        Add-GpUser 'pro-held' @('SPE_E3', 'POWER_BI_PRO') @{ POWER_BI_PRO = 5 } '176'
        Add-GpUser 'pro-held-2' @('SPE_E3', 'POWER_BI_PRO') @{ POWER_BI_PRO = 9 } '176'
        Add-GpUser 'ppu-booked' @('SPE_E3', 'PBI_PREMIUM_PER_USER') @{ PBI_PREMIUM_PER_USER = 400 } '178'
        Add-GpUser 'ppu-held' @('SPE_E3', 'PBI_PREMIUM_PER_USER') @{ PBI_PREMIUM_PER_USER = 5 } '178'
        Add-GpUser 'ppu-held-2' @('SPE_E3', 'PBI_PREMIUM_PER_USER') @{ PBI_PREMIUM_PER_USER = 9 } '178'

        # The plan of some users, built the way the post-processor builds it: CSV out, CSV in, the engine over text cells.
        function script:New-GpPlan {
            param([string[]]$Keys)
            $script:gpPlanCount++
            $folder = Join-Path $TestDrive "gp-$($script:gpPlanCount)"
            New-Item -ItemType Directory -Force -Path $folder | Out-Null
            $csv = Export-LicenseOptimizationCsv -Rows @($Keys | ForEach-Object { $script:gpUsers[$_].Row }) -OutputFolder $folder -Timestamp '20261103_120000'
            $rows = @(Import-Csv -Path $csv -Encoding UTF8)
            $plan = Build-RemediationPlan -UserRows $rows -SkuRows @() -ActionData $script:gpActions -Config $script:gpCfg
            return [PSCustomObject]@{ Plan = $plan; Rows = $rows }
        }
        function script:Get-GpPackages { param($Plan) return , @($Plan.Phases | ForEach-Object { $_.Packages }) }
        function script:Get-GpPackage {
            param($Plan, [string]$Action)
            $found = @((Get-GpPackages $Plan) | Where-Object { $_.Action -ceq $Action })
            if ($found.Count -ne 1) { throw "expected one package '$Action', found $($found.Count)" }
            return $found[0]
        }
        function script:Get-GpMembers { param($Package) return , @($Package.Users | ForEach-Object { "$($_.UPN)" } | Sort-Object) }
        function script:Get-GpRowSum {
            param($Rows)
            [decimal]$sum = 0
            foreach ($row in $Rows) { $sum += [decimal]::Parse($row.'Estimated Annual Savings (EUR)', [System.Globalization.CultureInfo]::InvariantCulture) }
            return $sum
        }
    }

    It 'the harness: each user wrote the one card it is named for -- the held-back ones at Savings 0 with the grace facts, the booked ones booking, the hedge users booking nothing and not held back (non-vacuity of every pin below)' {
        foreach ($key in @($script:gpUsers.Keys)) {
            $user = $script:gpUsers[$key]
            $user.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal]) -Because "$key : typed"
            @($user.Recs).Count | Should -BeGreaterThan 0
            $held = @($user.Recs | Where-Object { $_.Metadata.ContainsKey('GraceDeferred') -and $_.Metadata['GraceDeferred'] }).Count
            if ($key -like '*held*' -and $key -ne 'tp-held-visio-booked') { $held | Should -Be 1 -Because "$key : held back"; $user.Row.'Estimated Annual Savings (EUR)' | Should -Be 0 }
            elseif ($key -like '*hedge*') { $held | Should -Be 0 -Because "$key : the Savings-0 hedge is not a held-back card"; $user.Row.'Estimated Annual Savings (EUR)' | Should -Be 0 }
            else { $user.Row.'Estimated Annual Savings (EUR)' | Should -BeGreaterThan 0 -Because "$key : books" }
        }
        @($script:gpUsers['tp-held-visio-booked'].Recs | Where-Object { $_.Metadata.ContainsKey('GraceDeferred') }).Count | Should -Be 1 -Because 'one of its two cards is held back'
    }

    It '<Name>: beside a user whose card books, the user whose only card is held back is NOT a member of the package -- the package lists the booked user, books the booked user''s figure, and the plan''s totals are the booked user''s' -ForEach @(
        @{ Name = 'Teams Premium (INACTIVE_ADDON)'; Action = 'Reclaim unused add-on licenses'; Booked = 'tp-booked'; Held = 'tp-held' }
        @{ Name = 'Power BI Pro (PBI_SHELFWARE)'; Action = 'Reclaim unused Power BI Pro'; Booked = 'pro-booked'; Held = 'pro-held' }
        @{ Name = 'Premium Per User (PBI_PPU_SHELFWARE)'; Action = 'Reclaim unused Power BI Premium Per User'; Booked = 'ppu-booked'; Held = 'ppu-held' }
    ) {
        $run = New-GpPlan -Keys @($Booked, $Held)
        $plan = $run.Plan
        $figure = $script:gpUsers[$Booked].Row.'Estimated Annual Savings (EUR)'
        $figure | Should -BeOfType ([decimal])
        $figure | Should -BeGreaterThan 0 -Because 'non-vacuity: the tag earns'
        $pkg = Get-GpPackage $plan $Action
        $pkg.UserCount | Should -Be 1 -Because 'the held-back user is not counted in the package'
        (Get-GpMembers $pkg) | Should -Be @("$Booked@contoso.com") -Because 'and is not listed'
        $pkg.SavingsEUR | Should -BeOfType ([decimal])
        $pkg.SavingsEUR | Should -Be $figure -Because 'the package books the booked user''s figure, not a cent for the held-back one'
        # the held-back user is in no package at all and not in the Unplanned appendix: the audit is not yet asking anyone to action it
        @((Get-GpPackages $plan) | ForEach-Object { Get-GpMembers $_ } | Where-Object { $_ -eq "$Held@contoso.com" }).Count | Should -Be 0
        @($plan.Unplanned).Count | Should -Be 0
        # the totals reconcile with the booked user's row
        $plan.Totals.SavingsEUR | Should -BeOfType ([decimal])
        $plan.Totals.SavingsEUR | Should -Be $figure
        $plan.Totals.SavingsEUR | Should -Be (Get-GpRowSum $run.Rows) -Because 'and with the sum of the rows'
        $plan.Totals.UserCount | Should -Be 1
        [decimal]$packageSum = 0
        foreach ($package in (Get-GpPackages $plan)) { $packageSum += $package.SavingsEUR }
        $packageSum | Should -Be $plan.Totals.SavingsEUR -Because 'every package''s money adds up to the plan''s'
    }

    It 'CONTROL: the same package with two booked users lists both and books both, so the one-member packages above are the held-back user being left out' {
        $run = New-GpPlan -Keys @('tp-booked', 'tp-booked-2')
        $pkg = Get-GpPackage $run.Plan 'Reclaim unused add-on licenses'
        $pkg.UserCount | Should -Be 2
        $pkg.SavingsEUR | Should -BeOfType ([decimal])
        $pkg.SavingsEUR | Should -Be (Get-GpRowSum $run.Rows)
        $run.Plan.Totals.UserCount | Should -Be 2
    }

    It 'a user who holds a held-back card AND a booked card of the same tag stays a member, and the package books the booked card''s figure' {
        $run = New-GpPlan -Keys @('tp-booked', 'tp-held-visio-booked')
        $pkg = Get-GpPackage $run.Plan 'Reclaim unused add-on licenses'
        $pkg.UserCount | Should -Be 2
        (Get-GpMembers $pkg) | Should -Be @('tp-booked@contoso.com', 'tp-held-visio-booked@contoso.com')
        $pkg.SavingsEUR | Should -BeOfType ([decimal])
        $pkg.SavingsEUR | Should -Be (Get-GpRowSum $run.Rows) -Because 'the held-back card adds nothing, the booked Visio card its figure'
        $mixed = @($pkg.Users | Where-Object { "$($_.UPN)" -ceq 'tp-held-visio-booked@contoso.com' })
        $mixed.Count | Should -Be 1
        $mixed[0].SavingsEUR | Should -BeOfType ([decimal])
        $mixed[0].SavingsEUR | Should -Be $script:gpUsers['tp-held-visio-booked'].Row.'Estimated Annual Savings (EUR)'
        $mixed[0].SavingsEUR | Should -BeGreaterThan 0
    }

    It '<Name>: DISCLOSED CURRENT BEHAVIOUR -- when EVERY holder of the tag is held back the package keeps every member at 0 (a tag that earns nothing all run is the review), exactly as for the Savings-0 hedge cards written when the activations report is unavailable' -ForEach @(
        @{ Name = 'Teams Premium (INACTIVE_ADDON)'; Action = 'Reclaim unused add-on licenses'; Keys = @('tp-held', 'tp-held-2'); Hedge = @('visio-hedge', 'visio-hedge-2') }
        @{ Name = 'Power BI Pro (PBI_SHELFWARE)'; Action = 'Reclaim unused Power BI Pro'; Keys = @('pro-held', 'pro-held-2'); Hedge = @() }
        @{ Name = 'Premium Per User (PBI_PPU_SHELFWARE)'; Action = 'Reclaim unused Power BI Premium Per User'; Keys = @('ppu-held', 'ppu-held-2'); Hedge = @() }
    ) {
        $run = New-GpPlan -Keys $Keys
        $pkg = Get-GpPackage $run.Plan $Action
        $pkg.UserCount | Should -Be 2 -Because 'both held-back users are kept: nothing of this tag earned, so the package IS the review'
        (Get-GpMembers $pkg) | Should -Be @($Keys | ForEach-Object { "$_@contoso.com" } | Sort-Object)
        $pkg.SavingsEUR | Should -BeOfType ([decimal])
        $pkg.SavingsEUR | Should -Be 0
        $run.Plan.Totals.SavingsEUR | Should -BeOfType ([decimal])
        $run.Plan.Totals.SavingsEUR | Should -Be 0
        $run.Plan.Totals.UserCount | Should -Be 2
        @($run.Plan.Unplanned).Count | Should -Be 0
        (Get-GpRowSum $run.Rows) | Should -Be 0
        if ($Hedge.Count -gt 0) {
            # the existing Savings-0 cards of the same tag: the same shape, member for member
            $hedgeRun = New-GpPlan -Keys $Hedge
            $hedgePkg = Get-GpPackage $hedgeRun.Plan $Action
            $hedgePkg.UserCount | Should -Be $pkg.UserCount -Because 'a hedge card is kept the same way'
            $hedgePkg.SavingsEUR | Should -Be $pkg.SavingsEUR
            $hedgeRun.Plan.Totals.UserCount | Should -Be $run.Plan.Totals.UserCount
            $hedgeRun.Plan.Totals.SavingsEUR | Should -Be $run.Plan.Totals.SavingsEUR
        }
    }
}

# =====================================================================================================================
# Build-RemediationPlan -- the hygiene package of 281 holds proven removable direct assignments only (audit finding 33)
#
# OVERLAPPING joins an executable EUR 0 hygiene package, "Remove group-shadowed assignments". Before the finding 281 wrote the card for every part
# number held both directly and through a group, so the package directed the removal of a direct licence whose group leg was in error or switched a
# plan off. The seats below go through the whole chain the product runs: raw licenseAssignmentStates rows -> the REAL Build-UserContext -> the REAL
# Evaluate of 281 -> the real Build-UserRow -> Export-LicenseOptimizationCsv -> Import-Csv -> Build-RemediationPlan (tests/OverlapRemovalFixtures.ps1).
# Each plan here is ONE seat: the card alone, so membership and the package's own Action cannot lean on a neighbour.
# =====================================================================================================================
Describe 'Build-RemediationPlan -- 281''s hygiene package directs the removal of a proven removable direct assignment only (audit finding 33)' {
    BeforeAll {
        if (-not (Get-Command Initialize-SkuData -ErrorAction SilentlyContinue)) { Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -DisableNameChecking }
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\RemediationText.psm1" -Force -DisableNameChecking
        . "$PSScriptRoot\OverlapRemovalFixtures.ps1"
        $script:orRoot = (Resolve-Path "$PSScriptRoot\..").Path
        $script:orDef281 = @(Import-Scenarios -Path (Join-Path $script:orRoot 'scenarios') | Where-Object { $_._SourceFile -like '*281-OverlappingLicense.ps1' })
        if ($script:orDef281.Count -ne 1) { throw "expected scenario 281, found $($script:orDef281.Count)" }
        $script:orActions = Import-RemediationActions -Path $script:actionsPath
        $script:orHygieneAction = 'Remove group-shadowed assignments'
        $script:orPlanCount = 0

        # One named seat, alone, through the whole chain.
        function script:New-OrPlan {
            param([Parameter(Mandatory)][string]$Name)
            $ctx = New-OrCaseContext $Name
            $recs = @(Invoke-Scenarios -Scenarios $script:orDef281 -Context $ctx -TenantContext @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:orSkuData; AvailableData = [string[]]@() })
            $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData @{}
            $script:orPlanCount++
            $folder = Join-Path $TestDrive "or-$($script:orPlanCount)"
            New-Item -ItemType Directory -Force -Path $folder | Out-Null
            $csv = Export-LicenseOptimizationCsv -Rows @($row) -OutputFolder $folder -Timestamp '20261218_120000'
            $rows = @(Import-Csv -Path $csv -Encoding UTF8)
            $plan = Build-RemediationPlan -UserRows $rows -SkuRows @() -ActionData $script:orActions -Config @{ HourlyRateEUR = [decimal]125 }
            $packages = @($plan.Phases | ForEach-Object { $_.Packages })
            return [PSCustomObject]@{ Ctx = $ctx; Recs = $recs; Row = $rows[0]; Plan = $plan; Packages = $packages
                Hygiene = @($packages | Where-Object { $_.Action -ceq $script:orHygieneAction }) }
        }
        # Every package the seat is a member of.
        function script:Get-OrMemberships {
            param($Run)
            return , @($Run.Packages | Where-Object { @($_.Users | ForEach-Object { "$($_.UPN)" }) -contains $script:orUpn })
        }
        # The overlap segment of the instruction the package shows for the seat: Rec is the row's Assessment, one ' | ' segment per tag.
        function script:Get-OrOverlapInstruction {
            param($Package)
            $user = @($Package.Users | Where-Object { "$($_.UPN)" -eq $script:orUpn })[0]
            $tags = @("$($user.AllTags)" -split '\s*;\s*' | Where-Object { $_ })
            $segments = @("$($user.Rec)" -split ' \| ')
            return $segments[[array]::IndexOf($tags, 'OVERLAPPING')]
        }
    }

    It 'POSITIVE CONTROL -- a proven safe overlap is still the executable EUR 0 hygiene action: one package, its Action, one member, nothing booked' {
        $run = New-OrPlan 'GroupActive'
        $run.Row.'All Tags' | Should -Be 'OVERLAPPING'
        $run.Row.'Remediation Ineligible Tags' | Should -Be ''
        $run.Hygiene.Count | Should -Be 1
        $package = $run.Hygiene[0]
        $package.Action | Should -BeExactly 'Remove group-shadowed assignments'
        @($package.Tags) | Should -Contain 'OVERLAPPING'
        @($package.Users | ForEach-Object { "$($_.UPN)" }) | Should -Be @($script:orUpn)
        [decimal]$package.SavingsEUR | Should -Be 0
        (Get-OrMemberships $run).Count | Should -Be 1
        [decimal]$run.Plan.Totals.SavingsEUR | Should -Be 0
        (Get-OrOverlapInstruction $package) | Should -Match '^Microsoft 365 E3 assigned both directly and via group \(LIC-E3-A\)\.'
    }

    It 'the package instruction is scoped to the licence each assessment names (catalogue step and rendered action)' {
        $package = (New-OrPlan 'GroupActive').Hygiene[0]
        "$($package.Steps)" | Should -Match 'each license the assessment names, and no other'
        $package | Add-Member -NotePropertyName DisplayEvidence -NotePropertyValue ([pscustomobject]@{ ExchangeVerified = $true; Counts = $null }) -Force
        $text = Get-LoaRemediationText -Package $package -Track Savings
        $text.Status | Should -Not -Be 'Fallback'
        ($text.Actions -join ' ') | Should -Match 'Remove only the direct assignments named in each assessment'
    }

    It 'CARD ALONE, <Name> -- the seat enters NO package and no Unplanned line; the row carries [<Tags>] at EUR 0' -ForEach @(
        @{ Name = 'GroupError';            Tags = 'LICENSE_ERROR' }
        @{ Name = 'GroupActiveWithError';  Tags = 'LICENSE_ERROR' }
        @{ Name = 'DirectErrorNoEvidence'; Tags = 'LICENSE_ERROR' }
        @{ Name = 'GroupDisablesExtra';    Tags = '' }
        @{ Name = 'NoEvidence';            Tags = '' }
    ) {
        $run = New-OrPlan $Name
        # Non-vacuity: the seat IS a direct + group overlap, and the CSV still says so.
        $run.Ctx.HasOverlap | Should -BeTrue
        $run.Row.'License Assignment' | Should -Be 'Both'
        $run.Row.'Overlapping Licenses' | Should -Be 'Microsoft 365 E3'
        $run.Row.'All Tags' | Should -Be $Tags
        [decimal]::Parse($run.Row.'Estimated Annual Savings (EUR)', [System.Globalization.CultureInfo]::InvariantCulture) | Should -Be 0
        $run.Hygiene.Count | Should -Be 0 -Because 'no package may direct the removal of a direct assignment that is not proven removable'
        (Get-OrMemberships $run).Count | Should -Be 0
        $run.Packages.Count | Should -Be 0
        @($run.Plan.Unplanned).Count | Should -Be 0
        $run.Row.Assessment | Should -Not -Match 'Removing the direct assignment'
    }

    It 'the only difference between "no package" and "the hygiene package" is the group leg: Error -> Active' {
        (New-OrPlan 'GroupError').Hygiene.Count | Should -Be 0
        (New-OrPlan 'GroupActive').Hygiene.Count | Should -Be 1
    }

    It 'a failed direct assignment a healthy group covers joins the hygiene package, and the row keeps the original error code' {
        $run = New-OrPlan 'DirectErrorCovered'
        $run.Row.'All Tags' | Should -Be 'OVERLAPPING; LICENSE_ERROR'
        $run.Row.'License Errors' | Should -Be 'SPE_E3: CountViolation'
        $run.Hygiene.Count | Should -Be 1
        (Get-OrMemberships $run).Count | Should -Be 1
        $run.Row.Assessment | Should -Match 'CountViolation'
    }

    It 'one safe and one unsafe licence on the same row -- the package''s instruction for the seat names the safe licence and its group, never the unsafe one' {
        $run = New-OrPlan 'SafePlusUnsafe'
        $run.Row.'Overlapping Licenses' | Should -Be 'Microsoft 365 E3; Visio Plan 2' -Because 'the descriptive column still names both'
        $run.Hygiene.Count | Should -Be 1
        (Get-OrMemberships $run).Count | Should -Be 1
        $instruction = Get-OrOverlapInstruction $run.Hygiene[0]
        $instruction | Should -Match '^Microsoft 365 E3 assigned both directly and via group \(LIC-E3-A\)\.'
        $instruction | Should -Not -Match 'Visio'
        $instruction | Should -Not -Match 'VISIOCLIENT'
        $instruction | Should -Not -Match 'LIC-Visio'
        # The unsafe licence is on the row as an assignment error, not as a removal.
        $run.Row.'License Errors' | Should -Be 'VISIOCLIENT: DependencyViolation'
        "$($run.Hygiene[0].Steps)" | Should -Match 'and no other'
    }
}
