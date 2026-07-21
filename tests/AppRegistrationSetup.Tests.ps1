# AppRegistrationSetup.Tests.ps1 -- source-invariant pins for the customer setup script
# (App registration/LOA-App-Registration-Setup.ps1).
#
# The setup script performs live Microsoft Graph / Exchange Online calls and cannot be
# executed in isolation under Pester, so -- per this suite's established convention for
# such surfaces (see SkippedWarningsGuard.Tests.ps1 / OrchestratorGuards.Tests.ps1) -- it
# is covered by static source-shape assertions.
#
# PR-8 (T2): the app is granted the View-Only Retention Management RBAC role so the
# Security & Compliance session's Get-RetentionCompliancePolicy stops failing with a
# permission error. RetentionPoliciesLoaded then flips true on its own (no collection-code
# change), unlocking 260-BizPremiumSecurityWaste's confident BIZ_PURVIEW_WASTE branch and
# correcting 285-PurviewUnderutilized's retention characterization.
#
# The pins below enforce the PR #94 / DR-022a convention (the customer-facing
# PERMISSIONS GRANTED list is generated from the SAME array the grant loop uses, so the
# two can never drift): the EXO roles now live in a single top-level $exoRoles array that
# both STEP 9 (the grant loop) and STEP 11 (App-Registration-Details.txt) iterate.

BeforeAll {
    $script:setupScriptPath = Join-Path $PSScriptRoot '..\App registration\LOA-App-Registration-Setup.ps1'
    $script:setupSource = Get-Content -Path $script:setupScriptPath -Raw
}

Describe 'App-Registration setup: View-Only Retention Management role grant (PR-8 T2)' {

    It 'The setup script exists and is readable' {
        Test-Path $script:setupScriptPath | Should -BeTrue
        $script:setupSource | Should -Not -BeNullOrEmpty
    }

    It 'Defines a top-level $exoRoles array (single source of truth for EXO/Purview roles)' {
        $script:setupSource | Should -Match '\$exoRoles\s*=\s*@\('
    }

    It 'GRANT PATH: $exoRoles includes the View-Only Retention Management role literal' {
        # The grant loop iterates $exoRoles, so membership here == the role is actually granted.
        $arrayMatch = [regex]::Match($script:setupSource, '\$exoRoles\s*=\s*@\((?<body>[^\)]*)\)')
        $arrayMatch.Success | Should -BeTrue
        $arrayMatch.Groups['body'].Value | Should -Match 'View-Only Retention Management'
    }

    It 'GRANT PATH: $exoRoles also retains the two pre-existing roles (no regression)' {
        $arrayMatch = [regex]::Match($script:setupSource, '\$exoRoles\s*=\s*@\((?<body>[^\)]*)\)')
        $arrayMatch.Groups['body'].Value | Should -Match 'View-Only Configuration'
        $arrayMatch.Groups['body'].Value | Should -Match 'View-Only Recipients'
    }

    It 'GRANT PATH: the STEP 9 role-assignment loop iterates the hoisted $exoRoles array' {
        # $requiredRoles is fed from $exoRoles, and the loop assigns each via New-ManagementRoleAssignment.
        $script:setupSource | Should -Match '\$requiredRoles\s*=\s*\$exoRoles'
        $script:setupSource | Should -Match 'foreach\s*\(\s*\$roleName\s+in\s+\$requiredRoles\s*\)'
        $script:setupSource | Should -Match 'New-ManagementRoleAssignment\s+-Role\s+\$roleName\s+-App'
    }

    It 'DETAILS PATH: App-Registration-Details.txt role list is GENERATED from $exoRoles (never hardcoded)' {
        # Mirrors $permissionLines (built from $graphPermissions) so the two can never drift.
        $script:setupSource | Should -Match '\$exoRoleLines\s*=\s*\(\s*\$exoRoles'
        # The details here-string interpolates the generated list, not a hand-maintained copy.
        $script:setupSource | Should -Match '\$exoRoleLines'
    }

    It 'DETAILS PATH: the old hardcoded two-role list is gone (drift guard)' {
        # The previous block hardcoded "View-Only Recipients (mailbox properties, litigation hold)"
        # as a literal line in the here-string; it must now render via $exoRoleLines instead.
        $script:setupSource | Should -Not -Match '-\s+View-Only Recipients \(mailbox properties, litigation hold\)'
    }

    It 'MANUAL FALLBACK: the embedded manual-setup script also grants View-Only Retention Management' {
        # A customer whose automatic grant failed and runs LOA-Exchange-Manual-Setup.ps1 must
        # still get retention read access, so the fallback here-string names the role too.
        $script:setupSource | Should -Match "New-ManagementRoleAssignment -Role 'View-Only Retention Management' -App"
    }

    It 'Provides a description for the new role (rendered in the customer details file)' {
        $script:setupSource | Should -Match '"View-Only Retention Management"\s*=\s*"[^"]+"'
    }

    It 'The Exchange role-assignment count line derives from $exoRoles.Count (stays in sync)' {
        $script:setupSource | Should -Match '\$\(\$exoRoles\.Count\)\s*role assignments'
    }
}

Describe 'App-Registration setup: truthful role-grant reporting (Finding 3, cubic PR #108)' {
    # DEFECT: App-Registration-Details.txt built its RBAC list from $exoRoles directly, so a
    # role whose STEP 9 grant FAILED (or whose Exchange setup was declined) was still listed
    # as granted -- the auditor's package documented access that does not match the tenant.
    # FIX: track per-role grant outcome in the loop and render the details lines from it,
    # while keeping the single-source-of-truth invariant (both iterate $exoRoles).

    It 'Initializes a per-role grant-outcome map keyed off $exoRoles, defaulting to Unverified (Finding 2 round 2 -- was $false)' {
        # REBASELINED (Finding 2, cubic PR #108 round 2): the two-state default was $false, which
        # rendered a SKIPPED/DECLINED Exchange step as a false "NOT GRANTED". The default is now
        # the third state 'Unverified' -> "NOT VERIFIED THIS RUN"; NOT GRANTED is reserved for an
        # OBSERVED failure. STEP 9 sets 'Granted'/'Failed' as it observes each role.
        $script:setupSource | Should -Match '\$exoRoleGranted\s*=\s*@\{\s*\}'
        $script:setupSource | Should -Match "foreach\s*\(\s*\`$\w+\s+in\s+\`$exoRoles\s*\)\s*\{\s*\`$exoRoleGranted\[\s*\`$\w+\s*\]\s*=\s*'Unverified'"
    }

    It 'GRANT PATH: the STEP 9 loop records a Granted outcome for each role it successfully assigns (or finds already assigned)' {
        # REBASELINED (round 2): the outcome is now the string 'Granted', not $true.
        $script:setupSource | Should -Match "\`$exoRoleGranted\[\s*\`$roleName\s*\]\s*=\s*'Granted'"
    }

    It 'GRANT PATH: an OBSERVED per-role assignment failure records the Failed state (renders NOT GRANTED, distinct from the skipped Unverified default)' {
        $script:setupSource | Should -Match "\`$exoRoleGranted\[\s*\`$roleName\s*\]\s*=\s*'Failed'"
    }

    It 'DETAILS PATH: the role-line builder branches on the outcome map (never lists every role as granted unconditionally)' {
        # $exoRoleLines must consult $exoRoleGranted so a failed role is marked, not printed clean.
        $exoLinesMatch = [regex]::Match($script:setupSource, '\$exoRoleLines\s*=\s*\((?<body>.*?)\)\s*-join', [System.Text.RegularExpressions.RegexOptions]::Singleline)
        $exoLinesMatch.Success | Should -BeTrue
        $exoLinesMatch.Groups['body'].Value | Should -Match '\$exoRoleGranted'
    }

    It 'DETAILS PATH: a not-granted role renders a clearly-marked NOT GRANTED line with a manual grant hint' {
        $script:setupSource | Should -Match 'NOT GRANTED'
        # The manual remediation names the exact cmdlet the loop uses.
        $script:setupSource | Should -Match 'New-ManagementRoleAssignment'
    }

    It 'GRAPH BLOCK: the same defect is closed -- a per-permission grant-outcome map keyed off $graphPermissions' {
        # STEP 8 consent can partially fail without throwing, so the details file must not
        # list a failed Graph permission as granted either. REBASELINED (round 2): default is
        # now the string 'Failed' (three-state), not $false.
        $script:setupSource | Should -Match '\$graphPermGranted\s*=\s*@\{\s*\}'
        $script:setupSource | Should -Match "foreach\s*\(\s*\`$\w+\s+in\s+\`$graphPermissions\s*\)\s*\{\s*\`$graphPermGranted\[\s*\`$\w+\s*\]\s*=\s*'Failed'"
    }

    It 'GRAPH BLOCK: the details permission-line builder branches on the Graph outcome map' {
        $permLinesMatch = [regex]::Match($script:setupSource, '\$permissionLines\s*=\s*\((?<body>.*?)\)\s*-join', [System.Text.RegularExpressions.RegexOptions]::Singleline)
        $permLinesMatch.Success | Should -BeTrue
        $permLinesMatch.Groups['body'].Value | Should -Match '\$graphPermGranted'
    }
}

Describe 'App-Registration setup: three-state reporting + post-consent Graph reconciliation (cubic PR #108 round 2)' {
    # Findings 2 and 3 (round 2): NEVER assert NOT GRANTED for a state that was not observed.
    #  - Finding 2: a declined/skipped Exchange step renders "NOT VERIFIED THIS RUN", not NOT GRANTED.
    #  - Finding 3: after STEP 8 (incl. its manual PORTAL fallback) the Graph grants are
    #    reconciled against actual tenant state so a hand-granted consent is not mis-reported.

    It 'EXO DETAILS: the role-line builder is a three-way switch on the outcome map (Granted / Failed / Unverified default)' {
        $exoLinesMatch = [regex]::Match($script:setupSource, '\$exoRoleLines\s*=\s*\((?<body>.*?)\)\s*-join', [System.Text.RegularExpressions.RegexOptions]::Singleline)
        $exoLinesMatch.Success | Should -BeTrue
        $body = $exoLinesMatch.Groups['body'].Value
        $body | Should -Match 'switch\s*\(\s*\$exoRoleGranted\[\s*\$_\s*\]\s*\)'
        $body | Should -Match "'Granted'"
        $body | Should -Match "'Failed'"
        $body | Should -Match 'NOT GRANTED'
        $body | Should -Match 'NOT VERIFIED THIS RUN'
    }

    It 'EXO DETAILS: the NOT VERIFIED THIS RUN line names the skipped Exchange step and offers a manual grant command (never a false NOT GRANTED)' {
        $script:setupSource | Should -Match 'NOT VERIFIED THIS RUN -- the Exchange configuration step was skipped or could not be verified'
        # It still points at the exact remediation cmdlet, just without asserting the role is absent.
        $script:setupSource | Should -Match "NOT VERIFIED THIS RUN[^\]]*New-ManagementRoleAssignment"
    }

    It 'GRAPH DETAILS: the permission-line builder is a three-way switch (Granted / Unverified / NOT GRANTED default)' {
        $permLinesMatch = [regex]::Match($script:setupSource, '\$permissionLines\s*=\s*\((?<body>.*?)\)\s*-join', [System.Text.RegularExpressions.RegexOptions]::Singleline)
        $permLinesMatch.Success | Should -BeTrue
        $body = $permLinesMatch.Groups['body'].Value
        $body | Should -Match 'switch\s*\(\s*\$graphPermGranted\[\s*\$_\s*\]\s*\)'
        $body | Should -Match "'Granted'"
        $body | Should -Match "'Unverified'"
        $body | Should -Match 'NOT VERIFIED THIS RUN'
        $body | Should -Match 'NOT GRANTED'
    }

    It 'RECONCILIATION: after STEP 8, the Graph grants are reconciled against tenant appRoleAssignments and marked Granted (verified)' {
        # A post-STEP-8 query of the SP's appRoleAssignments upgrades any confirmed permission
        # so a manual PORTAL consent is not mis-reported as NOT GRANTED.
        $script:setupSource | Should -Match 'STEP 8b'
        $script:setupSource | Should -Match 'Get-MgServicePrincipalAppRoleAssignment\s+-ServicePrincipalId\s+\$servicePrincipal\.Id\s+-All'
        $script:setupSource | Should -Match '\$permissionId\s+-in\s+\$assignedGraphRoleIds'
        $script:setupSource | Should -Match "\`$graphPermGranted\[\s*\`$reconName\s*\]\s*=\s*'Granted'"
    }

    It 'RECONCILIATION: it never DOWNGRADES a grant STEP 8 already recorded (guards against replication lag on a just-made assignment)' {
        # The upgrade is gated on the outcome not already being 'Granted'.
        $script:setupSource | Should -Match "\`$graphPermGranted\[\s*\`$reconName\s*\]\s+-ne\s+'Granted'"
    }

    It 'RECONCILIATION: if the verification query itself FAILS, still-ungranted permissions become Unverified (NOT VERIFIED), never a false NOT GRANTED' {
        # The catch of the reconciliation try sets Unverified for non-granted permissions.
        $reconMatch = [regex]::Match($script:setupSource, 'STEP 8b.*?# STEP 9', [System.Text.RegularExpressions.RegexOptions]::Singleline)
        $reconMatch.Success | Should -BeTrue
        $reconMatch.Value | Should -Match "\`$graphPermGranted\[\s*\`$reconName\s*\]\s*=\s*'Unverified'"
    }

    It 'MANUAL FALLBACK FLOOR: the STEP 8 outer catch floors not-yet-granted permissions to Unverified before the portal step (no false NOT GRANTED after manual consent)' {
        $script:setupSource | Should -Match "\`$graphPermGranted\[\s*\`$unverName\s*\]\s*=\s*'Unverified'"
    }
}

Describe 'App-Registration setup: retention collection needs no code change (chain honesty)' {
    # Guards the T2 claim that ONLY the permission grant is needed: ComplianceCollection.psm1
    # defaults RetentionPoliciesLoaded to $true and only the catch flips it false, so a
    # working Get-RetentionCompliancePolicy flows through untouched.
    BeforeAll {
        $script:compSource = Get-Content -Path (Join-Path $PSScriptRoot '..\modules\ComplianceCollection.psm1') -Raw
    }

    It 'RetentionPoliciesLoaded defaults to $true (failure is not hardcoded)' {
        $script:compSource | Should -Match '\$retentionPoliciesLoaded\s*=\s*\$true'
    }

    It 'RetentionPoliciesLoaded flips false ONLY inside the catch block' {
        # There is exactly one assignment to $false, and it sits after a Get-RetentionCompliancePolicy catch.
        ([regex]::Matches($script:compSource, '\$retentionPoliciesLoaded\s*=\s*\$false')).Count | Should -Be 1
    }
}
