# AppRegistrationSetup.Tests.ps1 -- source-invariant pins for the customer setup script
# (App registration/LOA-App-Registration-Setup.ps1).
#
# The setup script performs live Microsoft Graph / Exchange Online calls and cannot be
# executed in isolation under Pester, so -- per this suite's established convention for
# such surfaces (see SkippedWarningsGuard.Tests.ps1 / OrchestratorGuards.Tests.ps1) -- it
# is covered by static source-shape assertions.
#
# PR-8 (T2) granted the View-Only Retention Management role. PR-9 CORRECTS the mechanism:
# that role exists ONLY in the Security & Compliance role store, NOT in Exchange Online's,
# so New-ManagementRoleAssignment -Role 'View-Only Retention Management' -App ... inside the
# Connect-ExchangeOnline session fails on a real tenant with "The 'View-Only Retention
# Management' management role can't be found" (live-tenant disproof). The two pre-existing
# EXO roles (View-Only Configuration, View-Only Recipients) exist in BOTH stores, which is
# why the EXO mechanism works for them -- their grant path is untouched.
#
# The correct retention grant (live-verified end-to-end): in a Connect-IPPSSession
# (Security & Compliance) session, ensure the app has an S&C-store service principal
# (New-ServicePrincipal -AppId -ObjectId <Entra SP object id> -DisplayName <app>), then
# create a role group carrying the role with the app's S&C-store ObjectId as a member
# (New-RoleGroup -Name -DisplayName -Roles 'View-Only Retention Management' -Members <S&C
# ObjectId>). -DisplayName is mandatory in practice; the S&C store assigns its OWN ObjectId
# distinct from the Entra object id and the AppId.
#
# The pins below enforce the PR #94 / DR-022a convention (the customer-facing
# PERMISSIONS GRANTED list is generated from the SAME array the grant loop uses, so the
# two can never drift): the EXO roles live in a single top-level $exoRoles array that
# both STEP 9 (the grant loop) and STEP 11 (App-Registration-Details.txt) iterate; the
# retention role is granted by its own S&C step with its own three-state outcome.
#
# The Describes from 'STEP 7 service principal back-assignment' onwards are BEHAVIOURAL: they
# take the real blocks out of the script (by AST, or by a unique anchor) and run them against
# stubbed cmdlets, and the setup-log Describe runs the WHOLE script in a child process with
# every external command stubbed. A Graph or Exchange cmdlet reports a failure as a
# NON-terminating error, so the stubs Write-Error rather than throw: a caller's try only sees it
# when the call passes -ErrorAction Stop, which is exactly what a deleted flag must break.

BeforeAll {
    $script:setupScriptPath = Join-Path $PSScriptRoot '..\App registration\LOA-App-Registration-Setup.ps1'
    $script:setupSource = Get-Content -Path $script:setupScriptPath -Raw

    # ParseFile still returns an AST for a file with a syntax error, so the error list is
    # checked rather than discarded: every AST lookup below would otherwise run on a broken file.
    $setupParseErrors = $null
    $script:setupAst = [System.Management.Automation.Language.Parser]::ParseFile(
        (Resolve-Path -LiteralPath $script:setupScriptPath).Path, [ref]$null, [ref]$setupParseErrors)
    if ($setupParseErrors.Count -gt 0) {
        throw "LOA-App-Registration-Setup.ps1 does not parse: $($setupParseErrors[0].Message) (line $($setupParseErrors[0].Extent.StartLineNumber))"
    }

    # The text of the script's TOP-LEVEL assignments to the named variables, in script order.
    # Throws when one is missing, so a renamed variable fails loudly instead of running nothing.
    function Get-SetupAssignmentText {
        param([string[]]$Name)
        $found = @($script:setupAst.EndBlock.Statements | Where-Object {
            $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $_.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $Name -contains $_.Left.VariablePath.UserPath
        })
        foreach ($wanted in $Name) {
            if (-not ($found | Where-Object { $_.Left.VariablePath.UserPath -eq $wanted })) {
                throw "No top-level assignment to `$$wanted in LOA-App-Registration-Setup.ps1 -- test needs updating"
            }
        }
        return (($found | ForEach-Object { $_.Extent.Text }) -join "`n")
    }

    # The text of the script's top-level function with this name. Throws when it is missing, so a
    # renamed helper fails loudly instead of leaving a harness without it.
    function Get-SetupFunctionText {
        param([string]$Name)
        $found = @($script:setupAst.EndBlock.Statements | Where-Object {
            $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -eq $Name })
        if ($found.Count -ne 1) {
            throw "Expected one top-level function $Name in LOA-App-Registration-Setup.ps1, found $($found.Count) -- test needs updating"
        }
        return $found[0].Extent.Text
    }

    # Runs a driver script under Windows PowerShell 5.1 and returns its output lines, so a block
    # the customer's default shell runs is executed there, not only parsed. The texts the driver
    # dot-sources are written beside it WITH a BOM: without one, 5.1 reads UTF-8 as Windows-1252.
    $script:windowsPowerShellPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    function Invoke-UnderWindowsPowerShell {
        param([string]$Name, [string]$DriverText, [hashtable]$Files = @{}, [string[]]$Arguments = @())
        $driverDir = Join-Path $TestDrive ('winps-{0}-{1}' -f $Name, [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $driverDir | Out-Null
        foreach ($fileName in $Files.Keys) {
            Set-Content -LiteralPath (Join-Path $driverDir $fileName) -Value $Files[$fileName] -Encoding utf8BOM
        }
        $driverPath = Join-Path $driverDir 'driver.ps1'
        Set-Content -LiteralPath $driverPath -Value $DriverText -Encoding utf8BOM
        return @(& $script:windowsPowerShellPath -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $driverPath @Arguments 2>&1 |
            ForEach-Object { "$_" })
    }

    # The single match of an extraction anchor. Two matches would mean the test could be running
    # a different block than the one it names, so that fails as loudly as none.
    function Get-SetupUniqueMatch {
        param([string]$Pattern, [string]$What)
        $hits = [regex]::Matches($script:setupSource, $Pattern)
        if ($hits.Count -ne 1) {
            throw "Expected exactly one $What in LOA-App-Registration-Setup.ps1, found $($hits.Count) -- test needs updating"
        }
        return $hits[0]
    }
}

Describe 'App-Registration setup: EXO role grant (unchanged two-role path)' {

    It 'The setup script exists and is readable' {
        Test-Path $script:setupScriptPath | Should -BeTrue
        $script:setupSource | Should -Not -BeNullOrEmpty
    }

    It 'Defines a top-level $exoRoles array (single source of truth for the EXO roles)' {
        $script:setupSource | Should -Match '\$exoRoles\s*=\s*@\('
    }

    It 'GRANT PATH: $exoRoles does NOT include View-Only Retention Management (S&C-only role, cannot be granted in the EXO session)' {
        # PR-9 live-tenant disproof: New-ManagementRoleAssignment -Role "View-Only Retention
        # Management" fails in the Connect-ExchangeOnline session ("role can't be found"). The
        # role must be granted by the separate S&C step, NOT the $exoRoles EXO grant loop.
        $arrayMatch = [regex]::Match($script:setupSource, '\$exoRoles\s*=\s*@\((?<body>[^\)]*)\)')
        $arrayMatch.Success | Should -BeTrue
        $arrayMatch.Groups['body'].Value | Should -Not -Match 'View-Only Retention Management'
    }

    It 'GRANT PATH: $exoRoles retains the two roles that DO exist in the EXO store (no regression)' {
        $arrayMatch = [regex]::Match($script:setupSource, '\$exoRoles\s*=\s*@\((?<body>[^\)]*)\)')
        $arrayMatch.Groups['body'].Value | Should -Match 'View-Only Configuration'
        $arrayMatch.Groups['body'].Value | Should -Match 'View-Only Recipients'
    }

    It 'GRANT PATH: the STEP 9 role-assignment loop iterates the hoisted $exoRoles array (EXO roles only)' {
        # $requiredRoles is fed from $exoRoles, and the loop assigns each via New-ManagementRoleAssignment.
        $script:setupSource | Should -Match '\$requiredRoles\s*=\s*\$exoRoles'
        $script:setupSource | Should -Match 'foreach\s*\(\s*\$roleName\s+in\s+\$requiredRoles\s*\)'
        $script:setupSource | Should -Match 'New-ManagementRoleAssignment\s+-Role\s+\$roleName\s+-App'
    }

    It 'GRANT PATH: New-ManagementRoleAssignment is never invoked to grant the retention role (EXO mechanism disproved for it)' {
        # Targets the command form (-Role '...'); an explanatory comment naming the disproved
        # one-liner is fine, an actual grant of it is not.
        $script:setupSource | Should -Not -Match "New-ManagementRoleAssignment\s+-Role\s+'View-Only Retention Management'"
    }

    It 'DETAILS PATH: App-Registration-Details.txt EXO role list is GENERATED from $exoRoles (never hardcoded)' {
        # Mirrors $permissionLines (built from $graphPermissions) so the two can never drift.
        $script:setupSource | Should -Match '\$exoRoleLines\s*=\s*\(\s*\$exoRoles'
        $script:setupSource | Should -Match '\$exoRoleLines'
    }

    It 'DETAILS PATH: the old hardcoded two-role list is gone (drift guard)' {
        $script:setupSource | Should -Not -Match '-\s+View-Only Recipients \(mailbox properties, litigation hold\)'
    }

    It 'The Exchange role-assignment count line derives from $exoRoles.Count (stays in sync)' {
        $script:setupSource | Should -Match '\$\(\$exoRoles\.Count\)\s*role assignments'
    }
}

Describe 'App-Registration setup: retention grant via Security & Compliance role group (PR-9)' {
    # The correct, live-verified mechanism: Connect-IPPSSession -> ensure an S&C-store service
    # principal (New-ServicePrincipal ... -DisplayName) -> New-RoleGroup carrying the role with
    # the app's S&C-store ObjectId as a member. -DisplayName is mandatory in practice.

    It 'Defines the retention role name / description / role-group name as dedicated variables' {
        $script:setupSource | Should -Match '\$retentionRoleName\s*=\s*"View-Only Retention Management"'
        $script:setupSource | Should -Match '\$retentionRoleDescription\s*=\s*"[^"]+"'
        $script:setupSource | Should -Match '\$retentionRoleGroupName\s*=\s*"M365-LOA Retention Readers"'
    }

    It 'Connects to Security & Compliance via Connect-IPPSSession for the retention grant' {
        $script:setupSource | Should -Match 'Connect-IPPSSession'
    }

    It 'Creates the S&C-store service principal with New-ServicePrincipal -AppId -ObjectId -DisplayName (Entra SP object id)' {
        # -DisplayName distinguishes this S&C call from the EXO New-ServicePrincipal (which has none),
        # and -ObjectId takes the Entra enterprise-app object id ($servicePrincipal.Id from STEP 7).
        $script:setupSource | Should -Match 'New-ServicePrincipal\s+-AppId\s+\$app\.AppId\s+-ObjectId\s+\$servicePrincipal\.Id\s+-DisplayName\s+\$appDisplayName'
    }

    It 'Reads the S&C-store ObjectId back from Get-ServicePrincipal (distinct from the Entra object id and AppId)' {
        $script:setupSource | Should -Match '\$scObjectId\s*=\s*\$scServicePrincipal\.ObjectId'
    }

    It 'Creates the role group with New-RoleGroup carrying -DisplayName, -Roles, and -Members in one shot' {
        # -DisplayName is the live-learned requirement: without it the role group DisplayName is
        # empty and every later Add-RoleGroupMember fails ("DisplayName can't be empty").
        $rgMatch = [regex]::Match($script:setupSource, 'New-RoleGroup\s+-Name\s+\$retentionRoleGroupName(?<body>.*?)-ErrorAction', [System.Text.RegularExpressions.RegexOptions]::Singleline)
        $rgMatch.Success | Should -BeTrue
        $rgMatch.Groups['body'].Value | Should -Match '-DisplayName\s+\$retentionRoleGroupName'
        $rgMatch.Groups['body'].Value | Should -Match '-Roles\s+\$retentionRoleName'
        $rgMatch.Groups['body'].Value | Should -Match '-Members\s+\$scObjectId'
    }

    It 'Verifies membership via Get-RoleGroupMember' {
        $script:setupSource | Should -Match 'Get-RoleGroupMember'
    }

    It 'OUTCOME: $retentionRoleGranted defaults to Unverified (skipped/declined S&C step is never a false NOT GRANTED)' {
        $script:setupSource | Should -Match "\`$retentionRoleGranted\s*=\s*'Unverified'"
    }

    It 'OUTCOME: the S&C step records Granted on success and Failed on a real command failure' {
        $script:setupSource | Should -Match "\`$retentionRoleGranted\s*=\s*'Granted'"
        $script:setupSource | Should -Match "\`$retentionRoleGranted\s*=\s*'Failed'"
    }

    It 'OUTCOME: Granted is gated on the OBSERVED membership match, never set unconditionally (cubic PR #109 P2)' {
        # The verification query is the sole arbiter: 'Granted' must sit inside the
        # if ($retentionAppMember) branch, and the old unconditional form must not return.
        $script:setupSource | Should -Match "if\s*\(\s*\`$retentionAppMember\s*\)\s*\{\s*\r?\n\s*\`$retentionRoleGranted\s*=\s*'Granted'"
        $script:setupSource | Should -Not -Match "\`$retentionRoleGranted\s*=\s*'Granted'\s*#\s*observed success"
    }

    It 'DETAILS PATH: the retention line is rendered from the three-state $retentionRoleGranted outcome' {
        # Anchor the end on the closing brace at line-start so inner per-branch braces don't stop the capture.
        $retMatch = [regex]::Match($script:setupSource, '\$retentionRoleLine\s*=\s*switch\s*\(\s*\$retentionRoleGranted\s*\)\s*\{(?<body>.*?)\r?\n\}', [System.Text.RegularExpressions.RegexOptions]::Singleline)
        $retMatch.Success | Should -BeTrue
        $retMatch.Groups['body'].Value | Should -Match "'Granted'"
        $retMatch.Groups['body'].Value | Should -Match "'Failed'"
        $retMatch.Groups['body'].Value | Should -Match 'NOT GRANTED'
        $retMatch.Groups['body'].Value | Should -Match 'NOT VERIFIED THIS RUN'
    }

    It 'DETAILS PATH: the retention manual hint shows the S&C sequence (New-ServicePrincipal + New-RoleGroup), not the EXO one-liner' {
        # The hint must name the Security & Compliance commands, never New-ManagementRoleAssignment.
        $script:setupSource | Should -Match 'New-RoleGroup[^\n]*-Members'
        $script:setupSource | Should -Match 'Security & Compliance'
    }

    It 'MANUAL FALLBACK: the embedded manual-setup script grants retention via the S&C role-group sequence (not New-ManagementRoleAssignment)' {
        # A customer whose automatic grant failed and runs LOA-Exchange-Manual-Setup.ps1 must
        # still get retention read access -- via the correct S&C mechanism.
        $script:setupSource | Should -Match 'Connect-IPPSSession'
        $script:setupSource | Should -Match "New-RoleGroup -Name .M365-LOA Retention Readers."
        # And it must NOT try the disproved EXO one-liner for this role anywhere.
        $script:setupSource | Should -Not -Match "New-ManagementRoleAssignment -Role 'View-Only Retention Management'"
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
        $body | Should -Match 'switch\s*\(\s*\$exoRoleGranted\[\s*\$exoRoleName\s*\]\s*\)'
        $body | Should -Match "'Granted'"
        $body | Should -Match "'Failed'"
        $body | Should -Match 'NOT GRANTED'
        $body | Should -Match 'NOT VERIFIED THIS RUN'
    }

    It 'EXO DETAILS: the NOT VERIFIED THIS RUN line names the skipped Exchange step and offers a manual grant command (never a false NOT GRANTED)' {
        $script:setupSource | Should -Match 'NOT VERIFIED THIS RUN -- the Exchange configuration step was skipped or could not be verified'
        # That it still gives the exact remediation cmdlets is checked on the RENDERED line, in the
        # closing-banner Describe ("names the role itself in its manual command", "first names the
        # Exchange service principal"): the command now comes from the shared $exoRoleHint.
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
        # Anchor on the real section headers (colon form) so unrelated "STEP 8b"/"STEP 9c"
        # mentions in other comments do not truncate the captured region.
        $reconMatch = [regex]::Match($script:setupSource, 'STEP 8b:.*?# STEP 9:', [System.Text.RegularExpressions.RegexOptions]::Singleline)
        $reconMatch.Success | Should -BeTrue
        $reconMatch.Value | Should -Match "\`$graphPermGranted\[\s*\`$reconName\s*\]\s*=\s*'Unverified'"
    }

    It 'MANUAL FALLBACK FLOOR: the STEP 8 outer catch floors not-yet-granted permissions to Unverified before the portal step (no false NOT GRANTED after manual consent)' {
        $script:setupSource | Should -Match "\`$graphPermGranted\[\s*\`$unverName\s*\]\s*=\s*'Unverified'"
    }
}

Describe 'App-Registration setup: Fabric read-only admin API enablement (Task 7)' {
    # Power BI/Fabric admin REST APIs used for activity-log-based Power BI Pro right-sizing
    # are NOT Microsoft Graph permissions (Learn-verified 2026-09-01). A service principal
    # reaches them only via (a) membership of an Entra SECURITY group and (b) the Fabric
    # tenant setting "Service principals can access read-only admin APIs" enabled and scoped
    # to that group -- a Fabric-admin portal action that cannot be flipped by script. STEP 9d
    # creates/reuses the group and adds the service principal; the details file documents the
    # remaining manual step. The app must NOT carry admin-consent Power BI application
    # permissions -- that combination causes HTTP 401 for service-principal callers.

    It 'Names the Fabric admin API security group and the exact tenant-setting name' {
        $script:setupSource | Should -Match 'M365-LOA Fabric Admin API'
        $script:setupSource | Should -Match 'Service principals can access read-only admin APIs'
    }

    It 'Points the customer at the Fabric admin portal tenant-settings URL' {
        $script:setupSource | Should -Match 'admin-portal/tenantSettings'
    }

    It 'GRAPH PERMISSIONS: $graphPermissions carries no Power BI / Fabric / Tenant.Read.All entry (negative control)' {
        # Power BI application permissions on the app registration BREAK service-principal
        # access to these read-only admin APIs (HTTP 401), so the permission list must never
        # gain one. Extract the array body by regex rather than eyeballing the file.
        $gpMatch = [regex]::Match($script:setupSource, '\$graphPermissions\s*=\s*@\(\s*(?<body>.*?)\r?\n\)', [System.Text.RegularExpressions.RegexOptions]::Singleline)
        $gpMatch.Success | Should -BeTrue
        $gpMatch.Groups['body'].Value | Should -Not -Match '(?i)power ?bi|fabric|Tenant\.Read\.All'
    }

    It 'OUTCOME: $fabricGroupState defaults to Unverified and records Granted/Failed/Conflict as observed (a fourth state beyond the EXO/retention roles'' three -- a wrong-type same-name group is its own OBSERVED outcome, not an unmeasured Unverified)' {
        $script:setupSource | Should -Match "\`$fabricGroupState\s*=\s*'Unverified'"
        $script:setupSource | Should -Match "\`$fabricGroupState\s*=\s*'Granted'"
        $script:setupSource | Should -Match "\`$fabricGroupState\s*=\s*'Failed'"
        $script:setupSource | Should -Match "\`$fabricGroupState\s*=\s*'Conflict'"
    }

    It 'DETAILS PATH: the details template renders the Fabric section, and it sits before Azure AD Role' {
        $script:setupSource | Should -Match 'Fabric / Power BI read-only admin APIs \(MANUAL -- Fabric administrator\)'
        $fabricIdx = $script:setupSource.IndexOf('Fabric / Power BI read-only admin APIs')
        $azureRoleIdx = $script:setupSource.IndexOf('Azure AD Role:')
        $fabricIdx | Should -BeGreaterThan 0
        $azureRoleIdx | Should -BeGreaterThan 0
        $fabricIdx | Should -BeLessThan $azureRoleIdx
    }

    It 'CONNECT: the INITIAL Connect-MgGraph (STEP 2) does NOT request Group.ReadWrite.All -- least privilege, since an operator who declines STEP 9d must never grant group write access' {
        # This regex hardcodes the two STEP 2 scopes immediately followed by -NoWelcome (no
        # room for a third quoted scope in between), so Success can only be true against the
        # STEP 2 call, never STEP 9d's three-scope call. Mutation: add Group.ReadWrite.All to
        # the STEP 2 scope list -> Success becomes false.
        $initialMatch = [regex]::Match($script:setupSource, 'Connect-MgGraph\s+-Scopes\s+"Application\.ReadWrite\.All"\s*,\s*"RoleManagement\.ReadWrite\.Directory"\s*-NoWelcome(?!\s*,)')
        $initialMatch.Success | Should -BeTrue -Because 'STEP 2 must request exactly the original two scopes'
    }

    It 'CONNECT: STEP 9d requests Group.ReadWrite.All via incremental consent, and it is the ONLY Connect-MgGraph call that does -- without it, New-MgGroup / New-MgGroupMember / Get-MgGroupMemberAsServicePrincipal always fail with 403, even for a Global Administrator' {
        $step9dMatch = [regex]::Match($script:setupSource, 'Connect-MgGraph\s+-Scopes\s+"[^"]+"\s*,\s*"[^"]+"\s*,\s*"Group\.ReadWrite\.All"\s*-NoWelcome\s+-ErrorAction\s+Stop')
        $step9dMatch.Success | Should -BeTrue -Because 'STEP 9d must re-request the earlier scopes alongside the new one'

        $stepStart = $script:setupSource.IndexOf('STEP 9d: CONFIGURE FABRIC')
        $stepEnd = $script:setupSource.IndexOf('STEP 10: ASSIGN AZURE AD ROLES')
        $stepStart | Should -BeGreaterThan 0
        $step9dMatch.Index | Should -BeGreaterThan $stepStart
        $step9dMatch.Index | Should -BeLessThan $stepEnd

        # Exactly one Connect-MgGraph call in the whole file carries Group.ReadWrite.All.
        $allGroupScopeCalls = [regex]::Matches($script:setupSource, 'Connect-MgGraph\s+-Scopes[^\r\n]*Group\.ReadWrite\.All[^\r\n]*')
        $allGroupScopeCalls.Count | Should -Be 1 -Because 'only STEP 9d''s incremental-consent call may request Group.ReadWrite.All'
    }

    It 'GROUP LOOKUP: the displayName filter is collapsed to a single deterministic match with Select-Object -First 1, over the security-group-filtered matches' {
        # displayName is not unique in Entra. Without the collapse, $fabricGroup can hold
        # an ARRAY, and $fabricGroup.Id then yields an array that breaks every later
        # -GroupId call. Mutation: delete the '| Select-Object -First 1' line -> this It fails.
        $lookupMatch = [regex]::Match($script:setupSource, '\$fabricGroupMatches\s*=\s*@\(Get-MgGroup\s+-Filter(?<lookup>[^\r\n]*)\)(?<body>[\s\S]*?)if \(-not \$fabricGroup\)')
        $lookupMatch.Success | Should -BeTrue -Because 'STEP 9d must resolve the group through a collected-then-collapsed lookup'
        $lookupMatch.Groups['body'].Value | Should -Match '\$fabricGroup\s*=\s*\$fabricGroupSecurityMatches\s*\|\s*Select-Object\s+-First\s+1'
        # And it must SAY when it picked one of several, rather than choosing silently.
        $lookupMatch.Groups['body'].Value | Should -Match '\$fabricGroupSecurityMatches\.Count\s+-gt\s+1'
        # The lookup itself pages fully, so a duplicate on page 2 is visible to the count.
        $lookupMatch.Groups['lookup'].Value | Should -Match '\s-All(\s|$)'
    }

    It 'GROUP TYPE FILTER: matches are filtered to security-enabled, non-Unified groups before selection (a mail-enabled security group stays eligible; a Microsoft 365 group does not)' {
        # Mutation: drop either half of the filter -> either a mail-enabled security group
        # gets wrongly excluded, or a Microsoft 365 / Unified group gets wrongly reused.
        $filterMatch = [regex]::Match($script:setupSource, '\$fabricGroupSecurityMatches\s*=\s*@\(\$fabricGroupMatches\s*\|\s*Where-Object\s*\{(?<cond>[\s\S]*?)\}\)')
        $filterMatch.Success | Should -BeTrue -Because 'STEP 9d must filter same-name matches to usable security groups'
        $filterMatch.Groups['cond'].Value | Should -Match '\$_\.SecurityEnabled\s+-eq\s+\$true'
        $filterMatch.Groups['cond'].Value | Should -Match '-not\s*\(\s*@\(\$_\.GroupTypes\)\s+-contains\s+''Unified''\s*\)'
    }

    It 'GROUP TYPE FILTER: a same-name match of the wrong type sets Conflict (its own OBSERVED outcome, not an unmeasured Unverified), skips create/add, and never claims the group was absent' {
        # Mutation: remove the Count -eq 0 guard -> a wrong-type group either gets silently
        # reused (breaking every -GroupId call downstream) or a duplicate gets created beside it.
        $stepStart = $script:setupSource.IndexOf('STEP 9d: CONFIGURE FABRIC')
        $stepEnd = $script:setupSource.IndexOf('STEP 10: ASSIGN AZURE AD ROLES')
        $step9d = $script:setupSource.Substring($stepStart, $stepEnd - $stepStart)

        $wrongTypeMatch = [regex]::Match($step9d, '\$fabricGroupMatches\.Count\s+-gt\s+0\s+-and\s+\$fabricGroupSecurityMatches\.Count\s+-eq\s+0\s*\)\s*\{(?<arm>[\s\S]*?)\}\s*else')
        $wrongTypeMatch.Success | Should -BeTrue -Because 'a same-name-but-wrong-type match must be its own branch'
        $wrongTypeMatch.Groups['arm'].Value | Should -Match "\`$fabricGroupState\s*=\s*'Conflict'"
        $wrongTypeMatch.Groups['arm'].Value | Should -Not -Match "\`$fabricGroupState\s*=\s*'Unverified'" -Because 'an observed conflicting group is not an unmeasured state'
        $wrongTypeMatch.Groups['arm'].Value | Should -Match 'not a security group'
        $wrongTypeMatch.Groups['arm'].Value | Should -Match 'resolved manually'
        $wrongTypeMatch.Groups['arm'].Value | Should -Not -Match 'New-MgGroup\b' -Because 'this branch must never create a duplicate group'
    }

    It 'MEMBERSHIP: every Get-MgGroupMemberAsServicePrincipal call in STEP 9d carries -All (a member on a later page must not read as absent), and no plain Get-MgGroupMember read remains' {
        # There are exactly two: the pre-add existence probe and the post-add verification
        # query that is the sole arbiter of $fabricGroupState. Without -All only the first
        # page is returned, so a service principal already on page 2 reads as absent and the
        # verification reports Failed on a group it really is in. The cast cmdlet is used
        # instead of the plain one so a service-principal member is never missed among other
        # member types. Mutation: drop -All from either call, or revert to Get-MgGroupMember
        # -> this It fails.
        $memberCalls = [regex]::Matches($script:setupSource, 'Get-MgGroupMemberAsServicePrincipal\s+-GroupId\s+\$fabricGroup\.Id[^\r\n]*')
        $memberCalls.Count | Should -Be 2 -Because 'STEP 9d probes membership once and verifies it once'
        foreach ($c in $memberCalls) {
            $c.Value | Should -Match '\s-All(\s|$)' -Because "every membership query must page fully: $($c.Value)"
        }

        # "Get-MgGroupMember\s+-GroupId" cannot match inside "Get-MgGroupMemberAsServicePrincipal
        # -GroupId" (the char right after "Get-MgGroupMember" there is "A", not whitespace), so
        # this only finds a REMAINING plain-cmdlet call.
        $plainCalls = [regex]::Matches($script:setupSource, 'Get-MgGroupMember\s+-GroupId\s+\$fabricGroup\.Id[^\r\n]*')
        $plainCalls.Count | Should -Be 0 -Because 'both STEP 9d membership reads must use the service-principal cast cmdlet'
    }

    It 'READ FAILURE: all three STEP 9d Graph reads carry -ErrorAction Stop, so a transient failure can never read as an observed absence (CodeRabbit round 2, D1)' {
        # Under -ErrorAction SilentlyContinue a failed READ was indistinguishable from an
        # observed empty result: a failed group lookup read as "no such group" and created a
        # DUPLICATE via New-MgGroup, and a failed verification read as "not a member" and
        # rendered [NOT CREATED] in the details file for a group the SP really was in.
        # Mutation: put SilentlyContinue back on any one of the three reads -> this It fails.
        $lookupLine = [regex]::Match($script:setupSource, '\$fabricGroupMatches\s*=\s*@\(Get-MgGroup\s+-Filter[^\r\n]*\)')
        $lookupLine.Success | Should -BeTrue -Because 'STEP 9d must still resolve the group through the collected lookup'
        $lookupLine.Value | Should -Match '-ErrorAction\s+Stop' -Because 'a failed lookup must throw, not return an empty set'

        $memberCalls = [regex]::Matches($script:setupSource, 'Get-MgGroupMemberAsServicePrincipal\s+-GroupId\s+\$fabricGroup\.Id[^\r\n]*')
        $memberCalls.Count | Should -Be 2
        foreach ($c in $memberCalls) {
            $c.Value | Should -Match '-ErrorAction\s+Stop' -Because "a failed membership read must throw, not read as absent: $($c.Value)"
            $c.Value | Should -Not -Match 'SilentlyContinue' -Because "a silenced membership read is an invented negative: $($c.Value)"
        }
        $lookupLine.Value | Should -Not -Match 'SilentlyContinue'
    }

    It 'READ FAILURE STATE: a failed read assigns Unverified, an observed wrong-type group assigns Conflict, and Failed stays reserved for an attempted create/add (CodeRabbit round 2, D1)' {
        # Extract the STEP 9d region so the assertions cannot be satisfied by STEP 9c's
        # identically-shaped retention block. TWO unobserved-state ('Unverified') assignments:
        # the lookup catch (also covers a declined/failed incremental Group.ReadWrite.All
        # consent) and the verification catch. The wrong-group-type branch is a DISTINCT
        # OBSERVED outcome (a real conflicting group was found) and assigns 'Conflict', not
        # 'Unverified' -- one assignment. 'Failed' is written only by the create/add catch and
        # by an observed non-membership after a verification read that SUCCEEDED -- unchanged
        # at two. Mutation: change either read's catch to 'Failed', or the wrong-group-type
        # branch to 'Unverified' -> this It fails.
        $stepStart = $script:setupSource.IndexOf('STEP 9d: CONFIGURE FABRIC')
        $stepEnd = $script:setupSource.IndexOf('STEP 10: ASSIGN AZURE AD ROLES')
        $stepStart | Should -BeGreaterThan 0
        $stepEnd | Should -BeGreaterThan $stepStart
        $step9d = $script:setupSource.Substring($stepStart, $stepEnd - $stepStart)

        ([regex]::Matches($step9d, "\`$fabricGroupState\s*=\s*'Unverified'")).Count |
            Should -Be 2 -Because 'the lookup catch and the verification catch each record an unobserved state'
        ([regex]::Matches($step9d, "\`$fabricGroupState\s*=\s*'Conflict'")).Count |
            Should -Be 1 -Because 'the wrong-group-type branch records an OBSERVED conflicting group, not an unmeasured state'
        ([regex]::Matches($step9d, "\`$fabricGroupState\s*=\s*'Failed'")).Count |
            Should -Be 2 -Because 'only the create/add catch and an observed non-membership are failures'

        # The lookup failure must SAY the read failed and point at the manual path, rather
        # than silently proceeding to create a possibly-duplicate group.
        $step9d | Should -Match 'Could not look up the security group[^\r\n]*the Graph read failed'
        $step9d | Should -Match 'Create or verify the group manually'
        $step9d | Should -Match 'Could not verify group membership[^\r\n]*the Graph read failed'
    }

    It 'DETAILS FILE: the $fabricGroupLine switch renders Granted as an observed VERIFICATION, not a creation claim, and Unverified as NOT VERIFIED, never NOT CREATED' {
        # 'Granted' means membership was VERIFIED by the observed post-add read -- it fires
        # identically whether the group/membership were newly created this run or already
        # existed, so the wording must not claim creation happened. A failed Graph read lands
        # on the default arm, so its wording is what keeps the customer-facing details file
        # from claiming an absence nobody observed.
        $switchMatch = [regex]::Match($script:setupSource, '\$fabricGroupLine\s*=\s*switch\s*\(\s*\$fabricGroupState\s*\)\s*\{(?<body>[\s\S]*?)\r?\n\}')
        $switchMatch.Success | Should -BeTrue
        $body = $switchMatch.Groups['body'].Value
        $body | Should -Match "'Granted'\s*\{[^\r\n]*group present, service principal membership verified"
        $body | Should -Not -Match "'Granted'\s*\{[^\r\n]*created, service principal added"
        $body | Should -Match 'default\s*\{[^\r\n]*NOT VERIFIED THIS RUN'
        # And the default arm must NOT assert the group was never created.
        [regex]::Match($body, 'default\s*\{(?<arm>[^\r\n]*)').Groups['arm'].Value | Should -Not -Match 'NOT CREATED'
    }

    It 'DETAILS FILE: the Failed arm renders NOT CONFIGURED and names both observed causes, never NOT CREATED' {
        # Failed covers TWO distinct observed outcomes (see STEP 9d ~:1253/:1266): the
        # create/add attempt itself threw, OR the group already exists and the verification
        # read observed the service principal is NOT a member. "NOT CREATED" is false in the
        # second case and would send a customer to create a duplicate group.
        $switchMatch = [regex]::Match($script:setupSource, '\$fabricGroupLine\s*=\s*switch\s*\(\s*\$fabricGroupState\s*\)\s*\{(?<body>[\s\S]*?)\r?\n\}')
        $switchMatch.Success | Should -BeTrue
        $body = $switchMatch.Groups['body'].Value
        $failedArm = [regex]::Match($body, "'Failed'\s*\{(?<arm>[^\r\n]*)").Groups['arm'].Value
        $failedArm | Should -Not -BeNullOrEmpty
        $failedArm | Should -Match 'NOT CONFIGURED'
        $failedArm | Should -Match 'group could not be created'
        $failedArm | Should -Match 'service principal is not a member'
        $failedArm | Should -Not -Match 'NOT CREATED'
    }

    It 'DETAILS FILE: the Conflict arm renders NOT CONFIGURED, names the observed same-name-wrong-type conflict, says no duplicate was created, and never reads like an unmeasured maybe' {
        # Conflict is an OBSERVED outcome (a real, wrongly-typed same-name group was found) --
        # it must never be worded like the default arm's unmeasured "may already be in place" /
        # "still in place" hedge, and must never claim NOT CREATED (a duplicate genuinely was
        # never attempted, so that phrase would send a customer to create one beside the
        # conflicting group).
        $switchMatch = [regex]::Match($script:setupSource, '\$fabricGroupLine\s*=\s*switch\s*\(\s*\$fabricGroupState\s*\)\s*\{(?<body>[\s\S]*?)\r?\n\}')
        $switchMatch.Success | Should -BeTrue
        $body = $switchMatch.Groups['body'].Value
        $conflictArm = [regex]::Match($body, "'Conflict'\s*\{(?<arm>[^\r\n]*)").Groups['arm'].Value
        $conflictArm | Should -Not -BeNullOrEmpty
        $conflictArm | Should -Match 'NOT CONFIGURED'
        $conflictArm | Should -Match 'already exists'
        $conflictArm | Should -Match 'No duplicate was created'
        $conflictArm | Should -Not -Match 'may already be in place'
        $conflictArm | Should -Not -Match 'still in place'
        $conflictArm | Should -Not -Match 'NOT CREATED'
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

Describe 'App-Registration setup: STEP 7 service principal back-assignment (behavioural)' {
    BeforeAll {
        # The ACTUAL STEP 7 block, from its first lookup down to (not including) the line that
        # prints the object id -- that print is the first reader of $servicePrincipal.
        $script:step7Block = (Get-SetupUniqueMatch -What 'STEP 7 service-principal block' -Pattern (
            '(?s)\$servicePrincipal = Get-MgServicePrincipal -Filter "appId eq ''\$\(\$app\.AppId\)''" -ErrorAction SilentlyContinue' +
            '.*?(?=\r?\n\s*Write-Host "\s+Service Principal Object ID:)')).Value

        # Runs the block against stubbed Graph cmdlets. $LookupResults is consumed one entry per
        # Get-MgServicePrincipal call ("absent at first, present once replicated");
        # $ProbeFailures makes that many readiness probes fail before one succeeds.
        function Invoke-Step7Block {
            param([object[]]$LookupResults, [object]$NewSpResult, [int]$ProbeFailures = 0)
            $harness = {
                param($BlockText, $Lookups, $NewSp, $FailProbes)
                $ErrorActionPreference = 'Continue'   # the script sets none, so PowerShell's default applies
                # A hashtable, not plain counters: the stubs run in child scopes.
                $callState = @{ LookupIndex = -1; Probes = 0; Details = 0 }
                function Get-MgServicePrincipal {
                    # Plain parameters, not [CmdletBinding()]: the call passes -ErrorAction
                    # SilentlyContinue, which on an advanced function would also swallow the
                    # overrun throw below.
                    param([string]$Filter, [string]$ErrorAction, [string]$Select)
                    $callState.LookupIndex++
                    if ($callState.LookupIndex -ge $Lookups.Count) {
                        throw ("STEP 7 called Get-MgServicePrincipal $($callState.LookupIndex + 1) times but only " +
                               "$($Lookups.Count) result(s) were supplied -- test needs updating")
                    }
                    return $Lookups[$callState.LookupIndex]
                }
                # A failed creation returns nothing under 'Continue' -- the state under test.
                function New-MgServicePrincipal { param([string]$AppId) return $NewSp }
                function Get-MgServicePrincipalAppRoleAssignment {
                    [CmdletBinding()]
                    param([string]$ServicePrincipalId, [switch]$All)
                    $callState.Probes++
                    if ($callState.Probes -le $FailProbes) {
                        # Non-terminating, as Graph reports it: STEP 7's catch only sees it
                        # because the probe passes -ErrorAction Stop.
                        Write-Error -Message 'Resource does not exist or one of its queried reference-property objects are not present.'
                        return
                    }
                    return @()
                }
                function Write-Host { }
                function Start-Sleep { param([int]$Seconds) }
                function Write-ErrorDetail { param($ErrorRecord) if ($ErrorRecord) { $callState.Details++ } }

                $app = [pscustomobject]@{ AppId = '11111111-2222-3333-4444-555555555555' }
                . ([scriptblock]::Create($BlockText)) 2>$null

                return [pscustomobject]@{
                    ServicePrincipal = $servicePrincipal
                    SpReady          = $spReady
                    Probes           = $callState.Probes
                    Details          = $callState.Details
                }
            }
            return & $harness $script:step7Block $LookupResults $NewSpResult $ProbeFailures
        }

        $script:replicatedSp = [pscustomobject]@{
            Id          = '99999999-8888-7777-6666-555555555555'
            DisplayName = 'M365 License Optimization Audit'
        }
        # More lookups than the wait loop can consume, so the timeout tests hold if the wait changes.
        $script:manyLookups = @($null) + @(1..40 | ForEach-Object { $script:replicatedSp })
    }

    It 'adopts the principal the wait loop verified when New-MgServicePrincipal returned nothing' {
        # A failed creation returns $null instead of throwing. The loop then found the principal,
        # confirmed it and set $spReady -- and threw it away, so consent, Exchange, Purview,
        # Fabric and Security Reader all ran against a null principal.
        $result = Invoke-Step7Block -LookupResults @($null, $script:replicatedSp) -NewSpResult $null

        $result.SpReady | Should -BeTrue
        $result.ServicePrincipal.Id | Should -Be $script:replicatedSp.Id
    }

    It 'adopts it when the first readiness probe fails and a later one succeeds, without printing the probe error' {
        $result = Invoke-Step7Block -LookupResults @($null, $script:replicatedSp, $script:replicatedSp) `
            -NewSpResult $null -ProbeFailures 1

        $result.Probes | Should -Be 2
        $result.SpReady | Should -BeTrue
        $result.ServicePrincipal.Id | Should -Be $script:replicatedSp.Id
        # A probe that failed while the loop was still waiting is not a failure of the step.
        $result.Details | Should -Be 0
    }

    It 'never adopts a principal the probe did not confirm, and prints the last probe error once on timeout' {
        # Pins the adoption INSIDE the try, after the probe, and the probe's -ErrorAction Stop:
        # hoisting the assignment above the probe, or dropping the flag (the stub's error is then
        # non-terminating and the try never sees it), adopts a principal that is only visible.
        $result = Invoke-Step7Block -LookupResults $script:manyLookups -NewSpResult $null -ProbeFailures 999

        $result.Probes | Should -BeGreaterThan 1
        $result.SpReady | Should -BeFalse
        $result.ServicePrincipal | Should -BeNullOrEmpty
        $result.Details | Should -Be 1
    }

    It 'keeps what New-MgServicePrincipal returned when the loop times out (unchanged path)' {
        $created = [pscustomobject]@{ Id = '12121212-3434-5656-7878-909090909090' }
        $result = Invoke-Step7Block -LookupResults $script:manyLookups -NewSpResult $created -ProbeFailures 999

        $result.SpReady | Should -BeFalse
        $result.ServicePrincipal.Id | Should -Be $created.Id
    }

    It 'CONTROL: keeps the existing principal when the first lookup finds one (no wait loop)' {
        $result = Invoke-Step7Block -LookupResults @($script:replicatedSp) -NewSpResult $null

        $result.Probes | Should -Be 0
        $result.SpReady | Should -BeTrue
        $result.ServicePrincipal.Id | Should -Be $script:replicatedSp.Id
    }

    It 'adopts the verified principal under Windows PowerShell 5.1 too' -Skip:(-not (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'))) {
        $out = Invoke-UnderWindowsPowerShell -Name 'step7' -Files @{ 'step7.ps1' = $script:step7Block } -DriverText @'
$ErrorActionPreference = 'Continue'
$lookups = @($null, [pscustomobject]@{ Id = '99999999-8888-7777-6666-555555555555' })
$callState = @{ LookupIndex = -1 }
function Get-MgServicePrincipal { param([string]$Filter, [string]$ErrorAction, [string]$Select) $callState.LookupIndex++; return $lookups[$callState.LookupIndex] }
function New-MgServicePrincipal { param([string]$AppId) }
function Get-MgServicePrincipalAppRoleAssignment { [CmdletBinding()] param([string]$ServicePrincipalId, [switch]$All) return @() }
function Write-Host { }
function Start-Sleep { param([int]$Seconds) }
function Write-ErrorDetail { param($ErrorRecord) }
$app = [pscustomobject]@{ AppId = '11111111-2222-3333-4444-555555555555' }
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'step7.ps1'))))
"ENGINE=$($PSVersionTable.PSVersion.Major).$($PSVersionTable.PSVersion.Minor)"
"SPREADY=$spReady"
"SPID=$($servicePrincipal.Id)"
'@
        $out | Should -Contain 'ENGINE=5.1'
        $out | Should -Contain 'SPREADY=True'
        $out | Should -Contain 'SPID=99999999-8888-7777-6666-555555555555'
    }
}

Describe 'App-Registration setup: Write-ErrorDetail prints the whole error record (behavioural)' {
    BeforeAll {
        $definition = @($script:setupAst.EndBlock.Statements | Where-Object {
            $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -eq 'Write-ErrorDetail' })
        if ($definition.Count -ne 1) {
            throw "Expected one top-level Write-ErrorDetail in LOA-App-Registration-Setup.ps1, found $($definition.Count) -- test needs updating"
        }
        $script:writeErrorDetailText = $definition[0].Extent.Text

        function Invoke-WriteErrorDetail {
            param($Record)
            $harness = {
                param($FunctionText, $Rec)
                $printed = [System.Collections.Generic.List[string]]::new()
                function Write-Host { param([Parameter(Position = 0)] $Object, $ForegroundColor) $printed.Add([string]$Object) }
                . ([scriptblock]::Create($FunctionText))
                Write-ErrorDetail $Rec
                return ,([string[]]$printed.ToArray())
            }
            return (& $harness $script:writeErrorDetailText $Record)
        }
    }

    It 'prints the message, type, target, failing command and line, inner exception and script stack' {
        # Raised the way the setup script meets its failures: by a named command, called with
        # -ErrorAction Stop, reporting a non-terminating error.
        function Invoke-FailingCall {
            [CmdletBinding()]
            param()
            $failure = [System.InvalidOperationException]::new('Outer failure', [System.TimeoutException]::new('Inner cause'))
            Write-Error -Exception $failure -TargetObject 'target-17'
        }
        $record = $null
        try { Invoke-FailingCall -ErrorAction Stop } catch { $record = $_ }
        $record | Should -Not -BeNullOrEmpty

        $lines = Invoke-WriteErrorDetail -Record $record

        $lines | Should -Contain '    Message: Outer failure'
        $lines | Should -Contain '    Type:    System.InvalidOperationException'
        $lines | Should -Contain '    Target:  target-17'
        $lines | Should -Contain '    Command: Invoke-FailingCall'
        $lines | Should -Contain '    Inner:   Inner cause'
        @($lines | Where-Object { $_ -match '^    Line:    [1-9]\d*$' }).Count | Should -Be 1
        @($lines | Where-Object { $_ -match '^    Stack:   at ' }).Count | Should -BeGreaterThan 0
    }

    It 'CONTROL: prints nothing when there is no error record' {
        @(Invoke-WriteErrorDetail -Record $null).Count | Should -Be 0
    }
}

Describe 'App-Registration setup: the closing banner reports the recorded grant outcomes (behavioural)' {
    BeforeAll {
        # The real configuration, the real STEP 11 details-file renderers and the real SUMMARY
        # section are run together, so the banner is checked against the file it summarises.
        $script:outcomeConfigText = Get-SetupAssignmentText -Name @(
            'appDisplayName', 'graphPermissions', 'graphPermissionDescriptions', 'exoRoles', 'exoRoleDescriptions',
            'retentionRoleName', 'retentionRoleDescription', 'retentionRoleGroupName', 'fabricGroupName')
        $script:outcomeRendererText = Get-SetupAssignmentText -Name @(
            'permissionLines', 'exchangeConsentLine', 'exoRoleLines', 'retentionRoleLabel', 'retentionScHint', 'retentionRoleLine', 'fabricGroupLine')
        $script:summaryText = (Get-SetupUniqueMatch -What 'SUMMARY section' `
            -Pattern '(?s)\r?\n# =+\r?\n# SUMMARY\r?\n# =+\r?\n(?<body>.*)\z').Groups['body'].Value

        # Every item Granted unless the case overrides it; a $null override models a permission
        # with no recorded state at all.
        function Invoke-SetupOutcomeReport {
            param([hashtable]$Graph = @{}, [hashtable]$Exo = @{}, $Retention = 'Granted', $Fabric = 'Granted', $ExchangeConsent = 'Granted')
            $harness = {
                param($ConfigText, $RendererText, $SummaryText, $GraphOverrides, $ExoOverrides, $RetentionState, $FabricState, $ConsentState)
                $ErrorActionPreference = 'Continue'
                $printed = [System.Collections.Generic.List[string]]::new()
                $calls = @{ StopSetupLog = 0 }
                function Write-Host { param([Parameter(Position = 0)] $Object, $ForegroundColor, [switch]$NoNewline) $printed.Add([string]$Object) }
                function Stop-SetupLog { $calls.StopSetupLog++ }

                . ([scriptblock]::Create($ConfigText))
                $graphPermGranted = @{}
                foreach ($graphSeed in $graphPermissions) { $graphPermGranted[$graphSeed] = 'Granted' }
                foreach ($graphKey in $GraphOverrides.Keys) { $graphPermGranted[$graphKey] = $GraphOverrides[$graphKey] }
                $exoRoleGranted = @{}
                foreach ($exoSeed in $exoRoles) { $exoRoleGranted[$exoSeed] = 'Granted' }
                foreach ($exoKey in $ExoOverrides.Keys) { $exoRoleGranted[$exoKey] = $ExoOverrides[$exoKey] }
                $retentionRoleGranted = $RetentionState
                $exchangeConsentGranted = $ConsentState
                $fabricGroupState     = $FabricState
                $app              = [pscustomobject]@{ AppId = '11111111-2222-3333-4444-555555555555'; Id = '22222222-3333-4444-5555-666666666666' }
                $servicePrincipal = [pscustomobject]@{ Id = '99999999-8888-7777-6666-555555555555' }
                $context          = [pscustomobject]@{ TenantId = '00000000-0000-0000-0000-000000000001' }
                $certEndDate      = [datetime]'2026-12-22'

                . ([scriptblock]::Create($RendererText))
                . ([scriptblock]::Create($SummaryText))

                return [pscustomobject]@{
                    Lines         = [string[]](($printed -join "`n") -split "`n")
                    GraphLines    = [string[]]($permissionLines -split "`n")
                    ExoLines      = [string[]]($exoRoleLines -split "`n")
                    RetentionLine = $retentionRoleLine
                    ConsentLine   = $exchangeConsentLine
                    FabricLine    = $fabricGroupLine
                    GraphNames    = [string[]]$graphPermissions
                    ExoNames      = [string[]]$exoRoles
                    RetentionName = $retentionRoleName
                    FabricName    = $fabricGroupName
                    StopSetupLog  = $calls.StopSetupLog
                }
            }
            return & $harness $script:outcomeConfigText $script:outcomeRendererText $script:summaryText $Graph $Exo $Retention $Fabric $ExchangeConsent
        }

        function Get-BannerLine {
            param([string[]]$Lines)
            $rule = [array]::IndexOf($Lines, '============================================================')
            if ($rule -lt 0) { throw 'No banner rule printed' }
            return $Lines[$rule + 1]
        }

        # The item names listed under an exact section header, as name -> area label.
        function Get-SectionNames {
            param([string[]]$Lines, [string]$Header)
            $names = @{}
            $start = [array]::IndexOf($Lines, $Header)
            if ($start -lt 0) { return $names }
            for ($i = $start + 1; $i -lt $Lines.Count -and $Lines[$i].StartsWith('    - '); $i++) {
                $label, $list = $Lines[$i].Substring(6) -split ': ', 2
                foreach ($listed in ($list -split ', ')) { $names[$listed] = $label }
            }
            return $names
        }

        $script:failedHeader     = '  Failed -- action required:'
        $script:unverifiedHeader = '  Not verified this run -- please confirm:'
        $script:detailsPointer   = '  See App-Registration-Details.txt for each item.'
    }

    It 'CONTROL: every item granted prints the unchanged SETUP COMPLETE! banner and no item list' {
        $r = Invoke-SetupOutcomeReport

        Get-BannerLine $r.Lines | Should -BeExactly '  SETUP COMPLETE!'
        $r.Lines | Should -Not -Contain $script:failedHeader
        $r.Lines | Should -Not -Contain $script:unverifiedHeader
        $r.Lines | Should -Not -Contain $script:detailsPointer
        $r.StopSetupLog | Should -Be 1 -Because 'the normal end closes the setup log'
        ($r.ExoLines -join "`n") | Should -Not -Match 'New-ServicePrincipal|New-ManagementRoleAssignment' -Because 'a granted role needs no manual command'
    }

    It 'a Graph permission recorded as Failed turns the banner into WITH WARNINGS and names only that permission' {
        $r = Invoke-SetupOutcomeReport -Graph @{ 'Reports.Read.All' = 'Failed' }

        Get-BannerLine $r.Lines | Should -BeExactly '  SETUP COMPLETE -- WITH WARNINGS, action required'
        $failed = Get-SectionNames $r.Lines $script:failedHeader
        @($failed.Keys) | Should -Be @('Reports.Read.All')
        $failed['Reports.Read.All'] | Should -BeExactly 'Microsoft Graph permissions'
        (Get-SectionNames $r.Lines $script:unverifiedHeader).Count | Should -Be 0
        $r.Lines | Should -Contain $script:detailsPointer
        $r.StopSetupLog | Should -Be 1
    }

    It 'items that are only Unverified get the softer PLEASE CONFIRM banner, never worded as a failure' {
        # A declined Exchange step leaves both roles Unverified: their state was never observed.
        $r = Invoke-SetupOutcomeReport -Exo @{ 'View-Only Configuration' = 'Unverified'; 'View-Only Recipients' = 'Unverified' }

        Get-BannerLine $r.Lines | Should -BeExactly '  SETUP COMPLETE -- PLEASE CONFIRM'
        $unverified = Get-SectionNames $r.Lines $script:unverifiedHeader
        @($unverified.Keys | Sort-Object) | Should -Be @('View-Only Configuration', 'View-Only Recipients')
        $unverified['View-Only Recipients'] | Should -BeExactly 'Exchange Online roles'
        $r.Lines | Should -Not -Contain $script:failedHeader
        ($r.Lines -join "`n") | Should -Not -Match 'WARNINGS|action required|[Ff]ail|NOT GRANTED'
        $r.Lines | Should -Contain $script:detailsPointer
    }

    It 'a refusal is never shown as a notice: with both kinds present, each item lands in its own section' {
        $r = Invoke-SetupOutcomeReport -Graph @{ 'AuditLog.Read.All' = 'Failed'; 'Reports.Read.All' = 'Unverified' } `
            -Retention 'Unverified' -Fabric 'Conflict'

        Get-BannerLine $r.Lines | Should -BeExactly '  SETUP COMPLETE -- WITH WARNINGS, action required'
        @((Get-SectionNames $r.Lines $script:failedHeader).Keys | Sort-Object) |
            Should -Be @('AuditLog.Read.All', 'M365-LOA Fabric Admin API')
        @((Get-SectionNames $r.Lines $script:unverifiedHeader).Keys | Sort-Object) |
            Should -Be @('Reports.Read.All', 'View-Only Retention Management')
    }

    It 'a state it does not know fails closed to WITH WARNINGS, never to a notice (<Case>)' -ForEach @(
        @{ Case = 'a Graph permission with no recorded state'; Graph = @{ 'User.Read.All' = $null }; Exo = @{}; Name = 'User.Read.All' }
        @{ Case = 'an Exchange role with an unexpected state'; Graph = @{}; Exo = @{ 'View-Only Recipients' = 'Pending' }; Name = 'View-Only Recipients' }
    ) {
        # No step records such a value today, so the details-file renderers never see one either;
        # the banner still escalates rather than soften, because a notice says "please confirm".
        $r = Invoke-SetupOutcomeReport -Graph $Graph -Exo $Exo

        Get-BannerLine $r.Lines | Should -BeExactly '  SETUP COMPLETE -- WITH WARNINGS, action required'
        @((Get-SectionNames $r.Lines $script:failedHeader).Keys) | Should -Be @($Name)
        (Get-SectionNames $r.Lines $script:unverifiedHeader).Count | Should -Be 0
    }

    It 'agrees with App-Registration-Details.txt when <Area> is recorded as <State>' -ForEach @(
        @{ Area = 'Graph'; State = 'Granted' }, @{ Area = 'Graph'; State = 'Failed' }, @{ Area = 'Graph'; State = 'Unverified' }
        @{ Area = 'Exchange'; State = 'Granted' }, @{ Area = 'Exchange'; State = 'Failed' }, @{ Area = 'Exchange'; State = 'Unverified' }
        @{ Area = 'Retention'; State = 'Granted' }, @{ Area = 'Retention'; State = 'Failed' }, @{ Area = 'Retention'; State = 'Unverified' }
        @{ Area = 'Fabric'; State = 'Granted' }, @{ Area = 'Fabric'; State = 'Failed' }, @{ Area = 'Fabric'; State = 'Conflict' }, @{ Area = 'Fabric'; State = 'Unverified' }
        @{ Area = 'ExchangeConsent'; State = 'Granted' }, @{ Area = 'ExchangeConsent'; State = 'Failed' }, @{ Area = 'ExchangeConsent'; State = 'Unverified' }
    ) {
        # Every state a step can record, one area at a time. For each item the banner's section
        # (Failed / please confirm / none) must match the marker its details line carries
        # ([NOT GRANTED] or [NOT CONFIGURED] / [NOT VERIFIED THIS RUN] / none).
        $report = @{}
        switch ($Area) {
            'Graph'     { $report.Graph = @{ 'Reports.Read.All' = $State }; $target = 'Reports.Read.All' }
            'Exchange'  { $report.Exo = @{ 'View-Only Recipients' = $State }; $target = 'View-Only Recipients' }
            'Retention' { $report.Retention = $State; $target = 'View-Only Retention Management' }
            'Fabric'    { $report.Fabric = $State; $target = 'M365-LOA Fabric Admin API' }
            'ExchangeConsent' { $report.ExchangeConsent = $State; $target = 'Exchange.ManageAsApp' }
        }
        $r = Invoke-SetupOutcomeReport @report
        $failed     = Get-SectionNames $r.Lines $script:failedHeader
        $unverified = Get-SectionNames $r.Lines $script:unverifiedHeader

        function Get-BannerClass([string]$Item) {
            if ($failed.ContainsKey($Item)) { return 'Failed' }
            if ($unverified.ContainsKey($Item)) { return 'Unverified' }
            return 'Granted'
        }
        function Get-ListLineClass([string[]]$Lines, [string]$Item) {
            $line = @($Lines | Where-Object { $_ -match ('^\s+- ' + [regex]::Escape($Item) + '( |$)') })
            if ($line.Count -ne 1) { throw "Expected one details line for $Item, found $($line.Count)" }
            if ($line[0] -match '\[NOT GRANTED') { return 'Failed' }
            if ($line[0] -match '\[NOT VERIFIED THIS RUN') { return 'Unverified' }
            if ($line[0] -notmatch '\[') { return 'Granted' }
            return "unrecognised: $($line[0])"
        }

        foreach ($graphName in $r.GraphNames) {
            Get-BannerClass $graphName | Should -Be (Get-ListLineClass $r.GraphLines $graphName) -Because "Graph permission $graphName"
        }
        foreach ($exoName in $r.ExoNames) {
            Get-BannerClass $exoName | Should -Be (Get-ListLineClass $r.ExoLines $exoName) -Because "Exchange role $exoName"
        }
        Get-BannerClass $r.RetentionName | Should -Be (Get-ListLineClass @($r.RetentionLine) $r.RetentionName)
        Get-BannerClass 'Exchange.ManageAsApp' | Should -Be (Get-ListLineClass @($r.ConsentLine) 'Exchange.ManageAsApp')
        $fabricClass = if ($r.FabricLine -match '^\[NOT CONFIGURED') { 'Failed' }
                       elseif ($r.FabricLine -match '^\[NOT VERIFIED THIS RUN') { 'Unverified' }
                       elseif ($r.FabricLine -match '^\[group present') { 'Granted' }
                       else { "unrecognised: $($r.FabricLine)" }
        Get-BannerClass $r.FabricName | Should -Be $fabricClass

        # Not vacuous: the item under test really did move to the section its state calls for.
        $expected = switch ($State) { 'Granted' { 'Granted' } 'Unverified' { 'Unverified' } default { 'Failed' } }
        Get-BannerClass $target | Should -Be $expected
    }

    It 'the Exchange details line names the role itself in its manual command when the role is <State>' -ForEach @(
        @{ State = 'Failed' }
        @{ State = 'Unverified' }
    ) {
        # Inside a switch clause $_ is the switch's own value, so '-Role $_' there printed the
        # outcome ("-Role 'Failed'") instead of the role. Every role is set to the state, so a
        # line naming any other role, or the state, fails.
        $overrides = @{ 'View-Only Configuration' = $State; 'View-Only Recipients' = $State }
        $r = Invoke-SetupOutcomeReport -Exo $overrides

        foreach ($exoName in $r.ExoNames) {
            $line = @($r.ExoLines | Where-Object { $_ -match ('^\s+- ' + [regex]::Escape($exoName) + '( |$)') })
            $line.Count | Should -Be 1
            $line[0] | Should -Match ([regex]::Escape("New-ManagementRoleAssignment -Role '$exoName' -App 11111111-2222-3333-4444-555555555555"))
        }
    }

    It 'the Exchange details line for a <State> role first names the Exchange service principal the role needs' -ForEach @(
        @{ State = 'Failed' }
        @{ State = 'Unverified' }
    ) {
        # STEP 9 records a role as Failed when Exchange could not create or find the app's own
        # service principal, and New-ManagementRoleAssignment -App fails for the same reason until
        # one exists. The line therefore gives that step first, marked "(if absent)" as the
        # retention line does, with the ids Exchange expects: the application id and the Entra
        # service principal's object id.
        $overrides = @{ 'View-Only Configuration' = $State; 'View-Only Recipients' = $State }
        $r = Invoke-SetupOutcomeReport -Exo $overrides

        foreach ($exoName in $r.ExoNames) {
            $line = @($r.ExoLines | Where-Object { $_ -match ('^\s+- ' + [regex]::Escape($exoName) + '( |$)') })
            $line.Count | Should -Be 1
            $line[0] | Should -Match ([regex]::Escape(
                "in an Exchange Online PowerShell (Connect-ExchangeOnline) session -- " +
                "New-ServicePrincipal -AppId 11111111-2222-3333-4444-555555555555 -ObjectId 99999999-8888-7777-6666-555555555555 -DisplayName 'M365 License Optimization Audit' (if absent), " +
                "then New-ManagementRoleAssignment -Role '$exoName' -App 11111111-2222-3333-4444-555555555555]"))
        }
    }

    It 'runs and classifies the same under Windows PowerShell 5.1 (<Case>)' -Skip:(-not (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'))) -ForEach @(
        @{ Case = 'granted'; Banner = '  SETUP COMPLETE!'; Failed = ''; Unverified = '' }
        @{ Case = 'mixed';   Banner = '  SETUP COMPLETE -- WITH WARNINGS, action required'; Failed = 'Reports.Read.All'; Unverified = 'View-Only Retention Management' }
    ) {
        $out = Invoke-UnderWindowsPowerShell -Name "summary-$Case" -Arguments @('-Case', $Case) `
            -Files @{ 'config.ps1' = $script:outcomeConfigText; 'summary.ps1' = $script:summaryText } -DriverText @'
param([string]$Case)
$ErrorActionPreference = 'Continue'
$printed = New-Object System.Collections.Generic.List[string]
function Write-Host { param([Parameter(Position = 0)] $Object, $ForegroundColor, [switch]$NoNewline) $printed.Add([string]$Object) }
function Stop-SetupLog { }
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'config.ps1'))))
$graphPermGranted = @{}
foreach ($graphSeed in $graphPermissions) { $graphPermGranted[$graphSeed] = 'Granted' }
$exoRoleGranted = @{}
foreach ($exoSeed in $exoRoles) { $exoRoleGranted[$exoSeed] = 'Granted' }
$retentionRoleGranted = 'Granted'
$fabricGroupState = 'Granted'
$exchangeConsentGranted = 'Granted'
if ($Case -eq 'mixed') { $graphPermGranted['Reports.Read.All'] = 'Failed'; $retentionRoleGranted = 'Unverified' }
$app = [pscustomobject]@{ AppId = '11111111-2222-3333-4444-555555555555' }
$context = [pscustomobject]@{ TenantId = '00000000-0000-0000-0000-000000000001' }
$certEndDate = [datetime]'2026-12-22'
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'summary.ps1'))))
"ENGINE=$($PSVersionTable.PSVersion.Major).$($PSVersionTable.PSVersion.Minor)"
($printed -join "`n") -split "`n"
'@
        $out | Should -Contain 'ENGINE=5.1'
        Get-BannerLine $out | Should -BeExactly $Banner
        (@((Get-SectionNames $out $script:failedHeader).Keys | Sort-Object) -join ',') | Should -Be $Failed
        (@((Get-SectionNames $out $script:unverifiedHeader).Keys | Sort-Object) -join ',') | Should -Be $Unverified
    }
}

Describe 'App-Registration setup: the Exchange fallback script is written next to the setup script (behavioural)' {
    BeforeAll {
        $step9 = @($script:setupAst.EndBlock.Statements | Where-Object {
            $_ -is [System.Management.Automation.Language.IfStatementAst] -and
            $_.Clauses[0].Item1.Extent.Text -match '\$setupExchange\b' })
        if ($step9.Count -ne 1) {
            throw "Expected one top-level STEP 9 'if' asking `$setupExchange in LOA-App-Registration-Setup.ps1, found $($step9.Count) -- test needs updating"
        }
        $script:step9Text = $step9[0].Extent.Text
        $script:step9ConfigText = (Get-SetupAssignmentText -Name @('appDisplayName', 'exoRoles')) + "`n" + (Get-SetupFunctionText -Name 'Test-YesAnswer')

        # Runs the real STEP 9. By default Graph cannot find the Exchange Online resource principal,
        # so the API-permission half is skipped, and Exchange refuses to create the app's principal
        # -- the path that writes the manual fallback script. With -ExchangePrincipalExists the
        # principal is found and the role loop runs; -FailRole makes that one role's assignment fail
        # (on the first try and the retry). With -Consent the Exchange Online resource principal IS
        # found and the Exchange.ManageAsApp consent goes one way: 'Existing' (already assigned),
        # 'Grant' (the assignment succeeds), 'GrantLagging' (it succeeds but reads do not list it yet --
        # a grant just made must stand), 'Refused' (Graph refuses it; the read then lists none) or
        # 'ReadFails' (it is refused and every read fails). -Answer is the operator's reply.
        # Stubs that find nothing emit NOTHING, as the real cmdlets do -- not an explicit $null,
        # which would be one pipeline item and change what a following Where-Object sees.
        function Invoke-Step9Failure {
            param([string]$ScriptDir, [string]$LaunchDir, [string]$Answer = 'Y', [switch]$ExchangePrincipalExists, [string]$FailRole = '', [string]$Consent = '', [switch]$ManifestFails)
            $harness = {
                param($ConfigText, $BlockText, $SetupDir, $Reply, $PrincipalExists, $RefusedRole, $ConsentCase, $ManifestRefused)
                $ErrorActionPreference = 'Continue'
                $printed = [System.Collections.Generic.List[string]]::new()
                $calls = @{ Details = 0; ConsentGrants = 0; ConsentGranted = ($ConsentCase -eq 'Existing') }
                function Write-Host { param([Parameter(Position = 0)] $Object, $ForegroundColor, [switch]$NoNewline) $printed.Add([string]$Object) }
                function Write-Warning { param([Parameter(Position = 0)] $Message) $printed.Add([string]$Message) }
                function Write-ErrorDetail { param($ErrorRecord) if ($ErrorRecord) { $calls.Details++ } }
                function Start-Sleep { param([int]$Seconds) }
                function Get-MgServicePrincipal {
                    param([string]$Filter, [string]$ErrorAction, [string]$Select)
                    if ($ConsentCase) {
                        return [pscustomobject]@{
                            Id       = 'exchange-resource-sp'
                            AppId    = '00000002-0000-0ff1-ce00-000000000000'
                            AppRoles = @([pscustomobject]@{ Value = 'Exchange.ManageAsApp'; Id = 'exchange-manage-as-app-role' })
                        }
                    }
                }
                function Get-MgApplication { param([string]$ApplicationId) return [pscustomobject]@{ RequiredResourceAccess = @() } }
                function Update-MgApplication {
                    [CmdletBinding()]
                    param([string]$ApplicationId, $RequiredResourceAccess)
                    if ($ManifestRefused) { Write-Error -Message 'Insufficient privileges to update the application.' }
                }
                function Get-MgServicePrincipalAppRoleAssignment {
                    [CmdletBinding()]
                    param([string]$ServicePrincipalId, [switch]$All)
                    if ($ConsentCase -eq 'ReadFails') { Write-Error -Message 'The request timed out.'; return }
                    # The same app role on ANOTHER resource, and ANOTHER app role on the Exchange resource,
                    # never count as the Exchange.ManageAsApp consent: both legs of the filter are pinned.
                    [pscustomobject]@{ AppRoleId = 'exchange-manage-as-app-role'; ResourceId = 'another-resource-sp' }
                    [pscustomobject]@{ AppRoleId = 'another-exchange-app-role'; ResourceId = 'exchange-resource-sp' }
                    if ($calls.ConsentGranted) {
                        [pscustomobject]@{ AppRoleId = 'exchange-manage-as-app-role'; ResourceId = 'exchange-resource-sp' }
                    }
                }
                function New-MgServicePrincipalAppRoleAssignment {
                    [CmdletBinding()]
                    param([string]$ServicePrincipalId, [string]$PrincipalId, [string]$ResourceId, [string]$AppRoleId)
                    $calls.ConsentGrants++
                    if ($ConsentCase -in @('Refused', 'ReadFails')) { Write-Error -Message 'Insufficient privileges to complete the operation.'; return }
                    # 'GrantLagging': the grant succeeds but replication has not shown it to reads yet.
                    if ($ConsentCase -ne 'GrantLagging') { $calls.ConsentGranted = $true }
                    return [pscustomobject]@{ Id = 'new-assignment' }
                }
                function Get-ServicePrincipal {
                    param([string]$ErrorAction)
                    if ($PrincipalExists) { return [pscustomobject]@{ AppId = $app.AppId; Identity = 'exo-principal-identity' } }
                }
                function New-ServicePrincipal {
                    [CmdletBinding()]
                    param([string]$AppId, [string]$ServiceId, [string]$ObjectId, [string]$DisplayName)
                    Write-Error -Message 'The operation could not be performed because object could not be found.'
                }
                function Get-ManagementRoleAssignment { param([string]$ErrorAction) }
                function New-ManagementRoleAssignment {
                    [CmdletBinding()]
                    param([string]$Role, [string]$App)
                    if ($Role -eq $RefusedRole) { Write-Error -Message "The role assignment for '$Role' was refused."; return }
                    return [pscustomobject]@{ Name = "$Role-assignment" }
                }

                . ([scriptblock]::Create($ConfigText))
                $exoRoleGranted = @{}
                foreach ($exoSeed in $exoRoles) { $exoRoleGranted[$exoSeed] = 'Unverified' }
                $exchangeConsentGranted = 'Unverified'
                $setupExchange    = $Reply
                $setupScriptDir   = $SetupDir
                $app              = [pscustomobject]@{ AppId = '11111111-2222-3333-4444-555555555555'; Id = '22222222-3333-4444-5555-666666666666' }
                $servicePrincipal = [pscustomobject]@{ Id = '99999999-8888-7777-6666-555555555555' }

                . ([scriptblock]::Create($BlockText)) 2>$null

                return [pscustomobject]@{
                    Lines         = [string[]](($printed -join "`n") -split "`n")
                    Details       = $calls.Details
                    Roles         = $exoRoleGranted.Clone()
                    Consent       = $exchangeConsentGranted
                    ConsentGrants = $calls.ConsentGrants
                }
            }
            Push-Location -LiteralPath $LaunchDir
            try {
                return & $harness $script:step9ConfigText $script:step9Text $ScriptDir $Answer ([bool]$ExchangePrincipalExists) $FailRole $Consent ([bool]$ManifestFails)
            } finally {
                Pop-Location
            }
        }
    }

    It 'records the Exchange.ManageAsApp consent as the tenant shows it (<Consent>)' -ForEach @(
        @{ Consent = 'Existing';  Expected = 'Granted';    Grants = 0; SaysGranted = $true }
        @{ Consent = 'Grant';     Expected = 'Granted';    Grants = 1; SaysGranted = $true }
        @{ Consent = 'GrantLagging'; Expected = 'Granted'; Grants = 1; SaysGranted = $true }
        @{ Consent = 'Refused';   Expected = 'Failed';     Grants = 1; SaysGranted = $false }
        @{ Consent = 'ReadFails'; Expected = 'Unverified'; Grants = 1; SaysGranted = $false }
    ) {
        # A refused consent is reported by Graph as a NON-terminating error; the call needs
        # -ErrorAction Stop for its catch to see it, or it falls through to the success line.
        $scriptDir = Join-Path $TestDrive "App registration (consent $Consent)"
        $launchDir = Join-Path $TestDrive "launched-from (consent $Consent)"
        New-Item -ItemType Directory -Path $scriptDir, $launchDir | Out-Null

        $r = Invoke-Step9Failure -ScriptDir $scriptDir -LaunchDir $launchDir -ExchangePrincipalExists -Consent $Consent

        $r.Consent | Should -Be $Expected
        $r.ConsentGrants | Should -Be $Grants
        $saidGranted = @($r.Lines | Where-Object { $_ -match 'Admin consent granted for Exchange\.ManageAsApp|Exchange\.ManageAsApp consent already granted' }).Count -gt 0
        $saidGranted | Should -Be $SaysGranted -Because 'the console must not announce a consent that was refused'
    }

    It 'a failed update of the app registration''s API permissions is reported, never announced as added, and the consent is still recorded' {
        $scriptDir = Join-Path $TestDrive 'App registration (manifest refused)'
        $launchDir = Join-Path $TestDrive 'launched-from (manifest refused)'
        New-Item -ItemType Directory -Path $scriptDir, $launchDir | Out-Null

        $r = Invoke-Step9Failure -ScriptDir $scriptDir -LaunchDir $launchDir -ExchangePrincipalExists -Consent 'Grant' -ManifestFails

        $r.Lines | Should -Not -Contain '  + Exchange.ManageAsApp permission added'
        @($r.Lines | Where-Object { $_ -like '*Could not add Exchange.ManageAsApp to the app registration*' }).Count | Should -Be 1
        $r.Consent | Should -Be 'Granted' -Because 'the consent is recorded on its own'
    }

    It 'CONTROL: an update of the app registration''s API permissions that succeeds is announced' {
        $scriptDir = Join-Path $TestDrive 'App registration (manifest updated)'
        $launchDir = Join-Path $TestDrive 'launched-from (manifest updated)'
        New-Item -ItemType Directory -Path $scriptDir, $launchDir | Out-Null

        $r = Invoke-Step9Failure -ScriptDir $scriptDir -LaunchDir $launchDir -ExchangePrincipalExists -Consent 'Grant'

        $r.Lines | Should -Contain '  + Exchange.ManageAsApp permission added'
        @($r.Lines | Where-Object { $_ -like '*Could not add Exchange.ManageAsApp*' }).Count | Should -Be 0
    }

    It 'CONTROL: a declined step leaves the Exchange.ManageAsApp consent Unverified' {
        $scriptDir = Join-Path $TestDrive 'App registration (consent declined)'
        $launchDir = Join-Path $TestDrive 'launched-from (consent declined)'
        New-Item -ItemType Directory -Path $scriptDir, $launchDir | Out-Null

        $r = Invoke-Step9Failure -ScriptDir $scriptDir -LaunchDir $launchDir -Answer 'N' -Consent 'Grant'

        $r.Consent | Should -Be 'Unverified'
        $r.ConsentGrants | Should -Be 0
    }

    It 'a step the operator asked for that fails before reaching the roles records them as Failed, not Unverified' {
        # 'Unverified' means skipped or declined. Here the operator said Y and Exchange refused to
        # create the app's principal: an observed failure, which the banner must show as action
        # required, never as "please confirm".
        $scriptDir = Join-Path $TestDrive 'App registration (step fails early)'
        $launchDir = Join-Path $TestDrive 'launched-from (step fails early)'
        New-Item -ItemType Directory -Path $scriptDir, $launchDir | Out-Null

        $r = Invoke-Step9Failure -ScriptDir $scriptDir -LaunchDir $launchDir

        $r.Roles['View-Only Configuration'] | Should -Be 'Failed'
        $r.Roles['View-Only Recipients'] | Should -Be 'Failed'
    }

    It 'a role the loop granted keeps Granted when another role is refused' {
        $scriptDir = Join-Path $TestDrive 'App registration (one role refused)'
        $launchDir = Join-Path $TestDrive 'launched-from (one role refused)'
        New-Item -ItemType Directory -Path $scriptDir, $launchDir | Out-Null

        $r = Invoke-Step9Failure -ScriptDir $scriptDir -LaunchDir $launchDir -ExchangePrincipalExists -FailRole 'View-Only Recipients'

        $r.Roles['View-Only Configuration'] | Should -Be 'Granted'
        $r.Roles['View-Only Recipients'] | Should -Be 'Failed'
    }

    It 'CONTROL: a declined step leaves both roles Unverified and writes nothing' {
        $scriptDir = Join-Path $TestDrive 'App registration (declined)'
        $launchDir = Join-Path $TestDrive 'launched-from (declined)'
        New-Item -ItemType Directory -Path $scriptDir, $launchDir | Out-Null

        $r = Invoke-Step9Failure -ScriptDir $scriptDir -LaunchDir $launchDir -Answer 'N'

        $r.Roles['View-Only Configuration'] | Should -Be 'Unverified'
        $r.Roles['View-Only Recipients'] | Should -Be 'Unverified'
        @(Get-ChildItem -LiteralPath $scriptDir -Force).Count | Should -Be 0
    }

    It 'CONTROL: a step where every role is granted leaves them Granted and writes no fallback script' {
        $scriptDir = Join-Path $TestDrive 'App registration (all granted)'
        $launchDir = Join-Path $TestDrive 'launched-from (all granted)'
        New-Item -ItemType Directory -Path $scriptDir, $launchDir | Out-Null

        $r = Invoke-Step9Failure -ScriptDir $scriptDir -LaunchDir $launchDir -ExchangePrincipalExists

        $r.Roles['View-Only Configuration'] | Should -Be 'Granted'
        $r.Roles['View-Only Recipients'] | Should -Be 'Granted'
        @(Get-ChildItem -LiteralPath $scriptDir -Force).Count | Should -Be 0
    }

    It 'writes LOA-Exchange-Manual-Setup.ps1 into the setup script''s own folder and names that path, never the launch directory' {
        $scriptDir = Join-Path $TestDrive 'App registration'
        $launchDir = Join-Path $TestDrive 'launched-from'
        New-Item -ItemType Directory -Path $scriptDir, $launchDir | Out-Null
        $expected = Join-Path $scriptDir 'LOA-Exchange-Manual-Setup.ps1'

        $r = Invoke-Step9Failure -ScriptDir $scriptDir -LaunchDir $launchDir

        Test-Path -LiteralPath $expected | Should -BeTrue
        @(Get-ChildItem -LiteralPath $launchDir -Force).Count | Should -Be 0 -Because 'nothing may land in the directory the operator launched from'
        $r.Lines | Should -Contain '  MANUAL SETUP SCRIPT CREATED'
        $r.Lines | Should -Contain "     Location: $expected"
        $r.Lines | Should -Contain "        & `"$expected`""
        # CONTROL: it is the real fallback script, rendered with this app's ids.
        Get-Content -LiteralPath $expected -Raw | Should -Match ([regex]::Escape('$AppId = "11111111-2222-3333-4444-555555555555"'))
        $r.Details | Should -BeGreaterThan 0 -Because 'the refusal is printed in full for the setup log'
    }

    It 'reports a folder it cannot write to instead of announcing a script that does not exist' {
        $missingDir = Join-Path $TestDrive 'no-such-folder'
        $launchDir  = Join-Path $TestDrive 'launched-from-2'
        New-Item -ItemType Directory -Path $launchDir | Out-Null

        $r = Invoke-Step9Failure -ScriptDir $missingDir -LaunchDir $launchDir

        Test-Path -LiteralPath $missingDir | Should -BeFalse
        @(Get-ChildItem -LiteralPath $launchDir -Force).Count | Should -Be 0
        $r.Lines | Should -Not -Contain '  MANUAL SETUP SCRIPT CREATED'
        @($r.Lines | Where-Object { $_ -like '*Could not write the manual setup script to*' }).Count | Should -Be 1
    }
}

Describe 'App-Registration setup: STEP 8b reconciles the Graph grants and never downgrades one (behavioural)' {
    # The closing banner reads $graphPermGranted after this step, so its two arms are run for
    # real rather than pinned by text (the text pin further up is satisfied by the try arm alone).
    BeforeAll {
        $step8b = @($script:setupAst.EndBlock.Statements | Where-Object {
            $_ -is [System.Management.Automation.Language.TryStatementAst] -and
            $_.Body.Extent.Text -match 'Get-MgServicePrincipalAppRoleAssignment\s+-ServicePrincipalId\s+\$servicePrincipal\.Id\s+-All\b' })
        if ($step8b.Count -ne 1) {
            throw "Expected one top-level STEP 8b reconciliation try in LOA-App-Registration-Setup.ps1, found $($step8b.Count) -- test needs updating"
        }
        $script:step8bText = $step8b[0].Extent.Text

        # $Before: permission name -> the state STEP 8 recorded. $AssignedNames: permissions the
        # tenant lists as assigned on the Graph resource. $QueryFails: the check itself fails.
        function Invoke-Step8b {
            param([hashtable]$Before, [string[]]$AssignedNames = @(), [switch]$QueryFails)
            $harness = {
                param($BlockText, $States, $Assigned, $Fails)
                $ErrorActionPreference = 'Continue'
                function Write-Host { }
                function Write-ErrorDetail { param($ErrorRecord) }
                function Get-MgServicePrincipalAppRoleAssignment {
                    [CmdletBinding()]
                    param([string]$ServicePrincipalId, [switch]$All)
                    if ($Fails) { Write-Error -Message 'The request timed out.'; return }
                    foreach ($assignedName in $Assigned) {
                        [pscustomobject]@{ AppRoleId = "role-$assignedName"; ResourceId = 'graph-resource-sp' }
                    }
                    # The same role id on ANOTHER resource must never count as a Graph grant.
                    [pscustomobject]@{ AppRoleId = 'role-User.Read.All'; ResourceId = 'another-resource-sp' }
                }
                $servicePrincipal  = [pscustomobject]@{ Id = '99999999-8888-7777-6666-555555555555' }
                $graphSP           = [pscustomobject]@{ Id = 'graph-resource-sp' }
                $permissionIds     = @()
                $graphPermIdToName = @{}
                $graphPermGranted  = @{}
                foreach ($permName in $States.Keys) {
                    $permissionIds += "role-$permName"
                    $graphPermIdToName["role-$permName"] = $permName
                    $graphPermGranted[$permName] = $States[$permName]
                }
                . ([scriptblock]::Create($BlockText)) 2>$null
                return $graphPermGranted.Clone()
            }
            return & $harness $script:step8bText $Before $AssignedNames ([bool]$QueryFails)
        }
    }

    It 'marks a permission the tenant lists as assigned Granted, and leaves an unassigned one as STEP 8 recorded it' {
        $after = Invoke-Step8b -Before @{ 'Reports.Read.All' = 'Failed'; 'AuditLog.Read.All' = 'Failed'; 'Group.Read.All' = 'Granted' } `
            -AssignedNames @('Reports.Read.All', 'Group.Read.All')

        $after['Reports.Read.All'] | Should -Be 'Granted'
        $after['AuditLog.Read.All'] | Should -Be 'Failed'
        $after['Group.Read.All'] | Should -Be 'Granted'
    }

    It 'never counts an assignment on another resource as a Graph grant' {
        # Reports.Read.All is assigned on Graph, so its upgrade proves the block really ran; the
        # decoy's unchanged state would otherwise also pass on a block that did nothing.
        $after = Invoke-Step8b -Before @{ 'User.Read.All' = 'Failed'; 'Reports.Read.All' = 'Failed' } -AssignedNames @('Reports.Read.All')

        $after['Reports.Read.All'] | Should -Be 'Granted'
        $after['User.Read.All'] | Should -Be 'Failed'
    }

    It 'when the check itself fails, a recorded grant stays Granted and every other permission becomes Unverified' {
        $after = Invoke-Step8b -Before @{ 'Reports.Read.All' = 'Failed'; 'Group.Read.All' = 'Granted' } -QueryFails

        $after['Group.Read.All'] | Should -Be 'Granted' -Because 'a grant STEP 8 recorded is never downgraded'
        $after['Reports.Read.All'] | Should -Be 'Unverified'
    }
}

Describe 'App-Registration setup: STEP 9c records the retention role only as it observed it (behavioural)' {
    BeforeAll {
        $step9c = @($script:setupAst.EndBlock.Statements | Where-Object {
            $_ -is [System.Management.Automation.Language.IfStatementAst] -and
            $_.Clauses[0].Item1.Extent.Text -match '\$setupRetention\b' })
        if ($step9c.Count -ne 1) {
            throw "Expected one top-level STEP 9c 'if' asking `$setupRetention in LOA-App-Registration-Setup.ps1, found $($step9c.Count) -- test needs updating"
        }
        $script:step9cText = $step9c[0].Extent.Text
        $script:step9cConfigText = (Get-SetupAssignmentText -Name @('appDisplayName', 'retentionRoleName', 'retentionRoleGroupName')) + "`n" + (Get-SetupFunctionText -Name 'Test-YesAnswer')

        # The role group exists and the app is not in it at the first read, so the add runs; the
        # second read is the verification, answered per $Verification.
        function Invoke-Step9c {
            param([string]$Answer = 'Y', [string]$Verification = 'Member', [switch]$ConnectFails)
            $harness = {
                param($ConfigText, $BlockText, $Reply, $Verify, $NoConnect)
                $ErrorActionPreference = 'Continue'
                $calls = @{ MemberReads = 0 }
                function Write-Host { }
                function Write-ErrorDetail { param($ErrorRecord) }
                function Start-Sleep { param([int]$Seconds) }
                function Connect-IPPSSession {
                    [CmdletBinding()]
                    param([switch]$ShowBanner)
                    if ($NoConnect) { Write-Error -Message 'The Security & Compliance sign-in was cancelled.' }
                }
                function Get-ServicePrincipal { param([string]$ErrorAction) return [pscustomobject]@{ AppId = $app.AppId; ObjectId = 'sc-object-id' } }
                function Get-RoleGroup { param([string]$Identity, [string]$ErrorAction) return [pscustomobject]@{ Name = $Identity } }
                function Get-RoleGroupMember {
                    [CmdletBinding()]
                    param([string]$Identity)
                    $calls.MemberReads++
                    if ($calls.MemberReads -eq 1) { return }
                    switch ($Verify) {
                        'Member'     { return [pscustomobject]@{ Name = $appDisplayName; RecipientType = 'MailUser' } }
                        'NotMember'  { return [pscustomobject]@{ Name = 'Another Member'; RecipientType = 'User' } }
                        'QueryFails' { Write-Error -Message 'The role group members could not be read.'; return }
                    }
                }
                function Add-RoleGroupMember { [CmdletBinding()] param([string]$Identity, [string]$Member) }

                . ([scriptblock]::Create($ConfigText))
                $retentionRoleGranted = 'Unverified'
                $setupRetention       = $Reply
                $app                  = [pscustomobject]@{ AppId = '11111111-2222-3333-4444-555555555555' }
                $servicePrincipal     = [pscustomobject]@{ Id = '99999999-8888-7777-6666-555555555555' }
                . ([scriptblock]::Create($BlockText)) 2>$null
                return $retentionRoleGranted
            }
            return & $harness $script:step9cConfigText $script:step9cText $Answer $Verification ([bool]$ConnectFails)
        }
    }

    It 'records Granted only when the verification read shows the app in the role group' {
        Invoke-Step9c -Verification 'Member' | Should -Be 'Granted'
    }

    It 'records Failed when the verification read succeeds and the app is not a member' {
        Invoke-Step9c -Verification 'NotMember' | Should -Be 'Failed'
    }

    It 'records Unverified, never Failed, when the verification read itself fails' {
        Invoke-Step9c -Verification 'QueryFails' | Should -Be 'Unverified'
    }

    It 'records Failed when the Security & Compliance connection is refused' {
        Invoke-Step9c -ConnectFails | Should -Be 'Failed'
    }

    It 'CONTROL: a declined step leaves the role Unverified' {
        Invoke-Step9c -Answer 'N' | Should -Be 'Unverified'
    }
}

Describe 'App-Registration setup: the setup log opens next to the script and closes on every way out (whole script, child process)' {
    BeforeAll {
        # Runs the WHOLE setup script in a child process with every external command stubbed,
        # then reports how many transcripts are still open. Nothing here can reach a tenant:
        # module autoloading is switched off once the core modules are in, so a command the stubs
        # do not cover fails with CommandNotFoundException instead of loading Graph or Exchange.
        # The target is called PLAINLY, never inside a try or under a trap: either one makes
        # PowerShell abort the target on a statement-terminating error that the real script, run
        # from a console, reports and survives (checked on 5.1 and 7). A run that stops by design
        # therefore ends the runner too, before its RESULT lines; those scenarios are judged by
        # the child's exit code, its output and the log.
        $script:setupLogRunner = Join-Path $TestDrive 'Invoke-SetupUnderStubs.ps1'
        Set-Content -LiteralPath $script:setupLogRunner -Encoding ascii -Value @'
param(
    [Parameter(Mandatory = $true)] [string]$Target,
    [Parameter(Mandatory = $true)] [string]$Scenario,
    [Parameter(Mandatory = $true)] [string]$WorkDir,
    [string]$OuterLog
)
$ErrorActionPreference = 'Continue'
Import-Module Microsoft.PowerShell.Management, Microsoft.PowerShell.Utility, Microsoft.PowerShell.Security, Microsoft.PowerShell.Host -ErrorAction Stop
$PSModuleAutoLoadingPreference = 'None'
$StubScenario = $Scenario

function Read-Host {
    param([Parameter(Position = 0)] [string]$Prompt, [switch]$AsSecureString)
    if ($AsSecureString) { return (New-Object System.Security.SecureString) }
    # The real Read-Host returns $null when there is no console input to read (closed or
    # redirected input), on 5.1 and 7 alike.
    if ($Prompt -like '*Do you want to continue*') {
        if ($StubScenario -like 'cancel*') { return 'N' }
        if ($StubScenario -eq 'no-answer-to-continue') { return $null }
        return 'Y'
    }
    if ($Prompt -like '*Use existing app*') {
        if ($StubScenario -in 'upload-fails','declaration-fails') { return 'Y' }
        if ($StubScenario -eq 'no-answer-to-existing-app') { return $null }
        return 'N'
    }
    throw "Stub: unexpected prompt '$Prompt'"
}
function Get-Module {
    param([Parameter(Position = 0)] [string]$Name, [switch]$ListAvailable)
    return [pscustomobject]@{ Name = $Name; Version = [version]'3.7.2' }
}
function Install-Module { }
function Import-DPLibrary {
    # A plain function, so it reports its failure the way the caller's preference says.
    if ($StubScenario -eq 'operator-stop-preference') { Write-Error -Message 'Stub: DLLPickle could not preload its libraries' }
}
function Import-Module {
    [CmdletBinding()]
    param([Parameter(Position = 0)] [string]$Name, [switch]$Force, [string]$RequiredVersion)
    $failFor = @{ 'dllpickle-import' = 'DLLPickle'; 'graph-import' = 'Microsoft.Graph.Authentication'; 'exo-import' = 'ExchangeOnlineManagement' }
    if ($failFor[$StubScenario] -eq $Name) { Write-Error -Message "Stub: module $Name could not be loaded" }
}
function Connect-ExchangeOnline {
    [CmdletBinding()]
    param([switch]$ShowBanner)
    if ($StubScenario -eq 'exo-connect') { Write-Error -Message 'Stub: the sign-in was cancelled' }
}
function Connect-MgGraph {
    [CmdletBinding()]
    param([string[]]$Scopes, [switch]$NoWelcome)
    if ($StubScenario -eq 'graph-connect-throws') {
        # A cmdlet's terminating error: it ends the statement, not the script.
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            [System.Exception]::new('Stub: the Graph sign-in failed'), 'StubGraphSignIn', 'AuthenticationError', $null))
    }
    # A reported (non-terminating) error: harmless as the call stands, fatal if it ever gains
    # -ErrorAction Stop without a catch that closes the log.
    if ($StubScenario -eq 'graph-connect-reports') { Write-Error -Message 'Stub: the Graph sign-in failed' }
}
function Get-MgContext {
    if ($StubScenario -in @('no-graph-context', 'graph-connect-throws', 'graph-connect-reports')) { return $null }
    return [pscustomobject]@{ TenantId = '00000000-0000-0000-0000-000000000001' }
}
function Invoke-MgGraphRequest { return @{ value = @(@{ displayName = 'Contoso' }) } }
function New-SelfSignedCertificate {
    $cert = [pscustomobject]@{ Thumbprint = '0000000000000000000000000000000000000000' }
    $cert | Add-Member ScriptMethod GetRawCertData { [byte[]](1,2) }
    return $cert
}
function Export-PfxCertificate { }
function Export-Certificate { }
function Start-Sleep { }
function Get-MgApplication {
    return @([pscustomobject]@{
        DisplayName     = 'M365 License Optimization Audit'
        CreatedDateTime = (Get-Date)
        AppId           = '11111111-2222-3333-4444-555555555555'
        Id              = '22222222-3333-4444-5555-666666666666'
    })
}

function Get-MgServicePrincipal { @{AppRoles=@()} }
function Update-MgApplication {
    [CmdletBinding()]param($ApplicationId,$KeyCredentials,$RequiredResourceAccess)
    if ($KeyCredentials -and $StubScenario -eq 'upload-fails') { Write-Error 'Stub refused upload-fails' }
    if ($RequiredResourceAccess -and $StubScenario -eq 'declaration-fails') { Write-Error 'Stub refused declaration-fails' }
}
if ($OuterLog) { Start-Transcript -LiteralPath $OuterLog | Out-Null }
Set-Location -LiteralPath $WorkDir
# An operator console whose error preference is 'Stop'.
if ($StubScenario -eq 'operator-stop-preference') { $ErrorActionPreference = 'Stop' }
& $Target
$targetExit = $LASTEXITCODE
$ErrorActionPreference = 'Continue'
$stillOpen = 0
while ($stillOpen -lt 5) {
    try { Stop-Transcript -ErrorAction Stop | Out-Null; $stillOpen++ } catch { break }
}
'RESULT-COMPLETED=1'
"RESULT-EXIT=$targetExit"
"RESULT-OPEN-TRANSCRIPTS=$stillOpen"
'@

        $script:pwshPath  = (Get-Process -Id $PID).Path
        $script:winPsPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

        # A fresh copy of the real script per run, in a folder named like the real one, launched
        # from a DIFFERENT folder so a log or file landing in the launch directory is visible.
        function Invoke-SetupScenario {
            param([string]$Scenario, [string]$Engine = $script:pwshPath, [switch]$OuterTranscript, [switch]$BlockLogFolder)
            # Unique per call: TestDrive is shared by every It in this Describe.
            $root      = Join-Path $TestDrive ('{0}-{1}-{2}' -f $Scenario, [IO.Path]::GetFileNameWithoutExtension($Engine), [guid]::NewGuid().ToString('N').Substring(0, 8))
            $scriptDir = Join-Path $root 'App registration'
            $launchDir = Join-Path $root 'launched-from'
            New-Item -ItemType Directory -Path $scriptDir, $launchDir -Force | Out-Null
            $target = Join-Path $scriptDir 'LOA-App-Registration-Setup.ps1'
            Copy-Item -LiteralPath $script:setupScriptPath -Destination $target
            $logDir = Join-Path $scriptDir 'Logs'
            if ($BlockLogFolder) { Set-Content -LiteralPath $logDir -Value 'a file where the Logs folder would go' }

            $runnerArgs = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $script:setupLogRunner,
                            '-Target', $target, '-Scenario', $Scenario, '-WorkDir', $launchDir)
            if ($OuterTranscript) { $runnerArgs += @('-OuterLog', (Join-Path $root 'operator-own-transcript.txt')) }
            $output = @(& $Engine @runnerArgs 2>&1 | ForEach-Object { "$_" })
            $childExit = $LASTEXITCODE

            $logs = @()
            if (Test-Path -LiteralPath $logDir -PathType Container) { $logs = @(Get-ChildItem -LiteralPath $logDir -File) }
            $reported = @{}
            foreach ($key in 'COMPLETED', 'EXIT', 'OPEN-TRANSCRIPTS') {
                $line = @($output | Where-Object { $_ -like "RESULT-$key=*" })
                if ($line.Count -gt 1) { throw "The runner reported RESULT-$key twice. Output:`n$($output -join "`n")" }
                if ($line.Count -eq 1) { $reported[$key] = $line[0].Substring("RESULT-$key=".Length) }
            }
            return [pscustomobject]@{
                Output     = $output
                OutputText = ($output -join "`n")
                # The runner reached the lines after the target: the script returned instead of stopping.
                Completed  = $reported.ContainsKey('COMPLETED')
                ChildExit  = $childExit
                ExitCode   = $reported['EXIT']
                Open       = $(if ($reported.ContainsKey('OPEN-TRANSCRIPTS')) { [int]$reported['OPEN-TRANSCRIPTS'] } else { $null })
                Logs       = $logs
                LogText    = $(if ($logs.Count -eq 1) { Get-Content -LiteralPath $logs[0].FullName -Raw } else { '' })
                StrayLogs  = @(Get-ChildItem -LiteralPath $launchDir -Recurse -File -Filter '*.log')
                LaunchDir  = $launchDir
            }
        }

        # A process that exits writes the transcript footer whether or not the transcript was
        # stopped (checked on 5.1 and 7), so the footer proves nothing. The helper's own
        # "Setup log saved to" line, printed just before Stop-Transcript, is the evidence.
        function Assert-OneClosedSetupLog {
            param($Result)
            if ($Result.Completed) {
                $Result.Open | Should -Be 0 -Because "no transcript may outlive the script. Output:`n$($Result.OutputText)"
            }
            $Result.Logs.Count | Should -Be 1 -Because 'one run writes one log, in the Logs folder next to the script'
            $Result.Logs[0].Name | Should -Match '^LOA-App-Registration-Setup-\d{8}-\d{6}\.log$'
            $Result.LogText | Should -Match ('Setup log: .*' + [regex]::Escape($Result.Logs[0].Name))
            $Result.LogText | Should -Match 'Setup log saved to: '
            $Result.StrayLogs.Count | Should -Be 0 -Because 'no log may land in the launch directory or the auditor package under it'
        }
    }

    It 'closes the setup transcript on update failure <Scenario> under <Shell>' -ForEach @(
        @{ Scenario = 'upload-fails'; Shell = 'pwsh' }
        @{ Scenario = 'declaration-fails'; Shell = 'pwsh' }
        @{ Scenario = 'upload-fails'; Shell = 'Windows' }
        @{ Scenario = 'declaration-fails'; Shell = 'Windows' }
    ) {
        $engine = $script:pwshPath
        if ($Shell -eq 'Windows') {
            if (-not (Test-Path -LiteralPath $script:winPsPath)) {
                Set-ItResult -Skipped -Because 'Windows PowerShell 5.1 is unavailable'
                return
            }
            $engine = $script:winPsPath
        }
        $r = Invoke-SetupScenario -Scenario $Scenario -Engine $engine
        $r.ChildExit | Should -Not -Be 0
        $r.LogText | Should -Match "(?s)-- error detail \(for troubleshooting\) --\s+Message: Stub refused $Scenario.*Setup log saved to: "
        $r.LogText | Should -Not -Match 'STEP 7:'
        $r.Completed | Should -BeFalse
        Assert-OneClosedSetupLog $r
    }

    It 'CONTROL: a cancelled run writes one timestamped log next to the script, announces it, and closes it' {
        $r = Invoke-SetupScenario -Scenario 'cancel'

        $r.Completed | Should -BeTrue -Because "the cancel path returns. Output:`n$($r.OutputText)"
        $r.ExitCode | Should -Be '0'
        Assert-OneClosedSetupLog $r
        $r.LogText | Should -Match 'Setup cancelled by user\.'
        $r.LogText | Should -Match 'PowerShell 7\.\d+\.\d+ on '
    }

    It 'the whole script parses and the cancelled run closes its log under Windows PowerShell 5.1 too' -Skip:(-not (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'))) {
        $r = Invoke-SetupScenario -Scenario 'cancel' -Engine $script:winPsPath

        $r.Completed | Should -BeTrue -Because "the cancel path returns. Output:`n$($r.OutputText)"
        Assert-OneClosedSetupLog $r
        $r.LogText | Should -Match 'Setup cancelled by user\.'
        $r.LogText | Should -Match 'PowerShell 5\.1\.'
    }

    It 'a failure meant to stop the script (<Scenario>) still stops it, and the log holds the error detail and is closed' -ForEach @(
        @{ Scenario = 'dllpickle-import'; Message = 'Stub: module DLLPickle could not be loaded' }
        @{ Scenario = 'graph-import';     Message = 'Stub: module Microsoft.Graph.Authentication could not be loaded' }
        @{ Scenario = 'exo-import';       Message = 'Stub: module ExchangeOnlineManagement could not be loaded' }
        @{ Scenario = 'exo-connect';      Message = 'Stub: the sign-in was cancelled' }
    ) {
        $r = Invoke-SetupScenario -Scenario $Scenario

        $r.Completed | Should -BeFalse -Because 'the catch closes the log and rethrows; the script must still stop'
        $r.ChildExit | Should -Not -Be 0
        $r.OutputText | Should -Match ([regex]::Escape($Message))
        Assert-OneClosedSetupLog $r
        $r.LogText | Should -Match '-- error detail \(for troubleshooting\) --'
        $r.LogText.IndexOf("Message: $Message") | Should -BeGreaterThan -1
        $r.LogText.IndexOf('Setup log saved to: ') | Should -BeGreaterThan $r.LogText.IndexOf("Message: $Message") -Because 'the log is closed after the failure, in its catch'
    }

    It 'a rethrown failure stops the script and closes the log under Windows PowerShell 5.1 too' -Skip:(-not (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'))) {
        $r = Invoke-SetupScenario -Scenario 'dllpickle-import' -Engine $script:winPsPath

        $r.Completed | Should -BeFalse
        $r.OutputText | Should -Match 'Stub: module DLLPickle could not be loaded'
        Assert-OneClosedSetupLog $r
        $r.LogText.IndexOf('Setup log saved to: ') | Should -BeGreaterThan $r.LogText.IndexOf('Message: Stub: module DLLPickle could not be loaded')
    }

    It 'an explicit exit closes the log first (<Scenario>)' -ForEach @(
        @{ Scenario = 'no-graph-context';     ExitCode = '1'; Says = 'Failed to connect to Microsoft Graph\.' }
        @{ Scenario = 'decline-existing-app'; ExitCode = '0'; Says = 'Setup cancelled\.' }
    ) {
        $r = Invoke-SetupScenario -Scenario $Scenario

        $r.Completed | Should -BeTrue -Because "an exit returns to the caller. Output:`n$($r.OutputText)"
        $r.ExitCode | Should -Be $ExitCode
        Assert-OneClosedSetupLog $r
        $r.LogText | Should -Match $Says
    }

    It 'no answer at "<Prompt>" cancels the run as a typed N does, and closes the log (<Scenario>)' -ForEach @(
        @{ Scenario = 'no-answer-to-continue';     Prompt = 'Do you want to continue?'; Says = 'Setup cancelled by user\.'; NotReached = 'STEP 1: Checking Required PowerShell Modules' }
        @{ Scenario = 'no-answer-to-existing-app'; Prompt = 'Use existing app?';        Says = 'Setup cancelled\.';         NotReached = 'STEP 5: Configuring Certificate Authentication' }
    ) {
        # '$null.Trim()' used to fail inside the 'if', PowerShell skipped the whole 'if', and the
        # run went on: past the first prompt as if the answer were Y, past the second with no app.
        $r = Invoke-SetupScenario -Scenario $Scenario

        $r.Completed | Should -BeTrue -Because "the cancel path returns. Output:`n$($r.OutputText)"
        $r.ExitCode | Should -Be '0'
        Assert-OneClosedSetupLog $r
        $r.LogText | Should -Match $Says
        $r.LogText | Should -Not -Match ([regex]::Escape($NotReached)) -Because 'the run must stop at the prompt nobody answered'
        $r.LogText | Should -Not -Match 'null-valued expression'
    }

    It 'no answer at the first prompt cancels the run under Windows PowerShell 5.1 too' -Skip:(-not (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'))) {
        $r = Invoke-SetupScenario -Scenario 'no-answer-to-continue' -Engine $script:winPsPath

        $r.Completed | Should -BeTrue -Because "the cancel path returns. Output:`n$($r.OutputText)"
        Assert-OneClosedSetupLog $r
        $r.LogText | Should -Match 'Setup cancelled by user\.'
        $r.LogText | Should -Not -Match 'STEP 1: Checking Required PowerShell Modules'
        $r.LogText | Should -Match 'PowerShell 5\.1\.'
    }

    It 'a failed Graph sign-in (<Scenario>) is reported and the run still reaches the sign-in check, which closes the log' -ForEach @(
        @{ Scenario = 'graph-connect-throws' }
        @{ Scenario = 'graph-connect-reports' }
    ) {
        # Whether the cmdlet reports the failure or raises a terminating error, it ends only its
        # own statement, so the script goes on to the Get-MgContext check and its exit 1. No extra
        # Stop-SetupLog is needed at Connect-MgGraph as long as the call stays that way.
        $r = Invoke-SetupScenario -Scenario $Scenario

        $r.Completed | Should -BeTrue -Because "the script must survive the failed sign-in and exit on its own. Output:`n$($r.OutputText)"
        $r.ExitCode | Should -Be '1'
        Assert-OneClosedSetupLog $r
        $r.LogText | Should -Match 'Stub: the Graph sign-in failed'
        $r.LogText | Should -Match 'Failed to connect to Microsoft Graph\.'
    }

    It 'an operator console set to stop on every error still gets the designed run: the failure is reported, the run goes on, and the log closes' {
        # The script pins 'Continue' for itself. Without that, the stub's ordinary non-terminating
        # error in STEP 1 would abort the whole setup and leave the log open.
        $r = Invoke-SetupScenario -Scenario 'operator-stop-preference'

        $r.Completed | Should -BeTrue -Because "an ordinary reported failure must not abort the setup. Output:`n$($r.OutputText)"
        $r.ExitCode | Should -Be '0'
        Assert-OneClosedSetupLog $r
        $r.LogText | Should -Match 'Stub: DLLPickle could not preload its libraries'
        $r.LogText | Should -Match 'Setup cancelled\.'
    }

    It 'the auditor package folder the run created holds no log' {
        # STEP 3 creates the package folder in the launch directory before STEP 4 declines.
        $r = Invoke-SetupScenario -Scenario 'decline-existing-app'

        Test-Path -LiteralPath (Join-Path $r.LaunchDir 'M365-LOA-Audit-Package') -PathType Container | Should -BeTrue
        @(Get-ChildItem -LiteralPath (Join-Path $r.LaunchDir 'M365-LOA-Audit-Package') -Recurse -File -Filter '*.log').Count | Should -Be 0
    }

    It 'closes only its own log: a transcript the operator already had running stays open' {
        $r = Invoke-SetupScenario -Scenario 'cancel-with-outer' -OuterTranscript

        $r.Completed | Should -BeTrue
        $r.Open | Should -Be 1 -Because 'the runner closes the operator''s own transcript itself, after the script'
        $r.Logs.Count | Should -Be 1
        $r.LogText | Should -Match 'Setup log saved to: '
    }

    It 'a log that cannot start is announced, the run continues, and the operator''s transcript is never stopped' {
        $r = Invoke-SetupScenario -Scenario 'cancel-log-blocked' -OuterTranscript -BlockLogFolder

        $r.Completed | Should -BeTrue
        $r.Open | Should -Be 1 -Because 'with no log of its own, the script must not stop anyone else''s'
        $r.Logs.Count | Should -Be 0
        @($r.Output | Where-Object { $_ -like '*Could not start the setup log, continuing without one*' }).Count | Should -Be 1
        @($r.Output | Where-Object { $_ -like '*Setup cancelled by user.*' }).Count | Should -Be 1
        @($r.Output | Where-Object { $_ -like '*Setup log saved to*' }).Count | Should -Be 0
    }

    It 'Stop-SetupLog stops its transcript once however often it is called, and never when no log started' {
        $definition = @($script:setupAst.EndBlock.Statements | Where-Object {
            $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -eq 'Stop-SetupLog' })
        $definition.Count | Should -Be 1
        $stops = @{ Count = 0 }
        function Stop-Transcript { $stops.Count++ }
        function Write-Host { }
        . ([scriptblock]::Create($definition[0].Extent.Text))
        $savedLogPath = $script:setupLogPath
        try {
            # $script: here is this test file's script scope, standing in for the setup script's.
            $script:setupLogPath = Join-Path $TestDrive 'a-started-log.log'
            Stop-SetupLog
            Stop-SetupLog
            $stops.Count | Should -Be 1 -Because 'a second call must not stop a transcript the script did not start'

            $script:setupLogPath = $null
            Stop-SetupLog
            $stops.Count | Should -Be 1 -Because 'with no log of its own the helper stops nothing'
        } finally {
            $script:setupLogPath = $savedLogPath
        }
    }

    It 'falls back to the current folder when the script text has no file ($PSScriptRoot is empty)' {
        $assignment = Get-SetupAssignmentText -Name 'setupScriptDir'
        $here = Join-Path $TestDrive 'pasted-into-console'
        New-Item -ItemType Directory -Path $here | Out-Null
        Push-Location -LiteralPath $here
        try {
            # A script block made from text has no file, so $PSScriptRoot is empty inside it.
            $resolved = & { . ([scriptblock]::Create($assignment)); $setupScriptDir }
        } finally {
            Pop-Location
        }
        $resolved | Should -Be (Get-Item -LiteralPath $here).FullName
    }
}

Describe 'App-Registration setup: a Y/N prompt nobody answers means No (behavioural)' {
    # Read-Host returns $null when there is no console input to read (closed or redirected input;
    # reproduced on 5.1 and 7). Each prompt used to test '$answer.Trim()', which fails on $null;
    # PowerShell then skipped the whole 'if', so the first prompt let the run go on as if the
    # answer were Y and "Use existing app?" let it go on with no app. Those two prompts end the
    # run, so they are run in the whole script (the setup-log Describe). The four below only
    # skip a step; they are run here, each on its own.
    $gateCases = @(
        @{ Gate = 'the STEP 8 portal fallback'; Variable = 'grantConsent';     Says = 'Admin consent not granted' }
        @{ Gate = 'STEP 9 (Exchange)';          Variable = 'setupExchange';    Says = '' }
        @{ Gate = 'STEP 9c (retention)';        Variable = 'setupRetention';   Says = 'Skipped -- retention access' }
        @{ Gate = 'STEP 9d (Fabric group)';     Variable = 'setupFabricGroup'; Says = 'Skipped -- the Fabric admin API group' }
    )

    BeforeAll {
        $script:yesAnswerText = Get-SetupFunctionText -Name 'Test-YesAnswer'
        $script:gateConfigText = Get-SetupAssignmentText -Name @('appDisplayName', 'exoRoles', 'retentionRoleName', 'fabricGroupName')

        # Runs the real 'if' that asks, and nothing else. Every command inside it except
        # Write-Host (captured), Write-ErrorDetail and Test-YesAnswer is replaced by a stub that
        # records its name and throws, so the step can be entered (the typed-Y control) while
        # nothing in it can reach a tenant, a browser or the disk.
        function Invoke-SetupGate {
            param([string]$Variable, $Answer)
            $gate = @($script:setupAst.FindAll({ param($node)
                $node -is [System.Management.Automation.Language.IfStatementAst] -and
                @($node.Clauses[0].Item1.FindAll({ param($inner)
                    $inner -is [System.Management.Automation.Language.VariableExpressionAst] -and
                    $inner.VariablePath.UserPath -eq $Variable }, $true)).Count -gt 0 }, $true))
            if ($gate.Count -ne 1) { throw "Expected one 'if' asking `$$Variable in LOA-App-Registration-Setup.ps1, found $($gate.Count) -- test needs updating" }
            $stubbed = @($gate[0].FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true) |
                ForEach-Object { $_.GetCommandName() } |
                Where-Object { $_ -and $_ -notin @('Write-Host', 'Write-ErrorDetail', 'Test-YesAnswer') } | Sort-Object -Unique)

            $harness = {
                param($HelperText, $ConfigText, $GateText, $GateVariable, $Reply, $StubNames)
                $ErrorActionPreference = 'Continue'
                $PSModuleAutoLoadingPreference = 'None'
                $printed = [System.Collections.Generic.List[string]]::new()
                $entered = [System.Collections.Generic.List[string]]::new()
                function Write-Host { param([Parameter(Position = 0)] $Object, $ForegroundColor, [switch]$NoNewline) $printed.Add([string]$Object) }
                function Write-ErrorDetail { param($ErrorRecord) }
                . ([scriptblock]::Create($ConfigText))
                . ([scriptblock]::Create($HelperText))
                $exoRoleGranted = @{}
                foreach ($exoSeed in $exoRoles) { $exoRoleGranted[$exoSeed] = 'Unverified' }
                $exchangeConsentGranted = 'Unverified'
                $retentionRoleGranted   = 'Unverified'
                $fabricGroupState       = 'Unverified'
                $app              = [pscustomobject]@{ AppId = '11111111-2222-3333-4444-555555555555'; Id = '22222222-3333-4444-5555-666666666666' }
                $servicePrincipal = [pscustomobject]@{ Id = '99999999-8888-7777-6666-555555555555' }
                Set-Variable -Name $GateVariable -Value $Reply
                # Defined last: from here on this scope must not call any command the gate uses.
                foreach ($stubName in $StubNames) {
                    Set-Item -Path "function:$stubName" -Value ([scriptblock]::Create("`$entered.Add('$stubName'); throw 'Stub: $stubName was called'"))
                }
                $failure = $null
                try { . ([scriptblock]::Create($GateText)) } catch { $failure = $_ }
                $states = [System.Collections.Generic.List[string]]::new()
                $states.Add($exchangeConsentGranted); $states.Add($retentionRoleGranted); $states.Add($fabricGroupState)
                foreach ($exoSeed in $exoRoles) { $states.Add($exoRoleGranted[$exoSeed]) }
                return [pscustomobject]@{
                    Output  = ($printed -join "`n")
                    Entered = $entered.ToArray()
                    Failure = $failure
                    States  = $states.ToArray()
                }
            }
            return & $harness $script:yesAnswerText $script:gateConfigText $gate[0].Extent.Text $Variable $Answer $stubbed
        }
    }

    It 'Test-YesAnswer reads <Case> as <Expected>' -ForEach @(
        @{ Case = "'Y'";                      Answer = 'Y';     Expected = $true }
        @{ Case = "'y'";                      Answer = 'y';     Expected = $true }
        @{ Case = "'yes' with spaces around"; Answer = '  yes '; Expected = $true }
        @{ Case = "'N'";                      Answer = 'N';     Expected = $false }
        @{ Case = "'no'";                     Answer = 'no';    Expected = $false }
        @{ Case = "'n y'";                    Answer = 'n y';   Expected = $false }
        @{ Case = 'an empty answer';          Answer = '';      Expected = $false }
        @{ Case = 'spaces only';              Answer = '   ';   Expected = $false }
        @{ Case = 'no answer at all ($null)'; Answer = $null;   Expected = $false }
    ) {
        . ([scriptblock]::Create($script:yesAnswerText))
        $result = Test-YesAnswer $Answer
        $result | Should -BeOfType [bool]
        $result | Should -Be $Expected
    }

    It 'no answer at <Gate> takes the same path as a typed N, and the step does not start' -ForEach $gateCases {
        $none    = Invoke-SetupGate -Variable $Variable -Answer $null
        $typedNo = Invoke-SetupGate -Variable $Variable -Answer 'N'

        $none.Failure | Should -BeNullOrEmpty -Because 'a prompt nobody answered must not raise an error'
        @($none.Entered).Count | Should -Be 0 -Because 'no step may start without a Y'
        $none.Output | Should -BeExactly $typedNo.Output
        if ($Says) { $none.Output | Should -Match ([regex]::Escape($Says)) }
        @($none.States | Where-Object { $_ -ne 'Unverified' }).Count | Should -Be 0 -Because 'a step that did not run observed nothing'
    }

    It 'CONTROL: a typed Y starts <Gate>' -ForEach $gateCases {
        $typedYes = Invoke-SetupGate -Variable $Variable -Answer 'Y'

        @($typedYes.Entered).Count | Should -BeGreaterThan 0 -Because 'a typed Y must reach the step''s first command'
        if ($Says) { $typedYes.Output | Should -Not -Match ([regex]::Escape($Says)) }
    }

    It 'every answer the script reads is read only by Test-YesAnswer (structure)' {
        # Keeps the rule for the next prompt someone adds, which no case above can run in advance,
        # whatever its wording. Every Read-Host is one of three kinds: the certificate password
        # (-AsSecureString, before the first prompt); a pause whose answer is discarded (a bare
        # statement); or a prompt whose answer is assigned to a variable -- and that variable must
        # be read only by Test-YesAnswer. A new free-text prompt fails here on purpose: it needs its
        # own handling of no answer, and a place in this list.
        $reads = @($script:setupAst.FindAll({ param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Read-Host' }, $true))
        $secure = @(); $pauses = @(); $prompts = @()
        foreach ($read in $reads) {
            $line = $read.Extent.StartLineNumber
            $pipeline = $read.Parent
            $pipeline | Should -BeOfType [System.Management.Automation.Language.PipelineAst] -Because "the Read-Host at line $line must be its own statement"
            $pipeline.PipelineElements.Count | Should -Be 1 -Because "the Read-Host at line $line must not be piped"
            if (@($read.CommandElements | Where-Object {
                    $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -eq 'AsSecureString' }).Count -gt 0) {
                $secure += $read
            } elseif ($pipeline.Parent -is [System.Management.Automation.Language.AssignmentStatementAst]) {
                $pipeline.Parent.Left | Should -BeOfType [System.Management.Automation.Language.VariableExpressionAst]
                $prompts += $pipeline.Parent
            } else {
                $isBareStatement = $pipeline.Parent -is [System.Management.Automation.Language.StatementBlockAst] -or
                                   $pipeline.Parent -is [System.Management.Automation.Language.NamedBlockAst]
                $isBareStatement | Should -BeTrue -Because "the Read-Host at line $line is neither assigned nor a bare pause: its answer is used unchecked"
                $pauses += $read
            }
        }
        $secure.Count | Should -Be 1 -Because 'the certificate password is the only secure prompt'
        $pauses.Count | Should -Be 1 -Because 'the STEP 8 "Press ENTER" pause is the only discarded answer'
        $prompts.Count | Should -Be 6 -Because 'continue, use existing app, the STEP 8 portal, STEP 9, 9c and 9d (a new one needs a case above too)'
        # UserPath keeps a scope prefix ('script:setupExchange'), but at the script's top level
        # $script:x, $global:x, ${variable:x} and $x can all be the same variable, so names are
        # compared without it.
        $bareName = { param([string]$UserPath) $UserPath -replace '^(script|global|local|private|variable):', '' }
        foreach ($prompt in $prompts) {
            $name = & $bareName $prompt.Left.VariablePath.UserPath
            $uses = @($script:setupAst.FindAll({ param($node)
                $node -is [System.Management.Automation.Language.VariableExpressionAst] -and
                (& $bareName $node.VariablePath.UserPath) -eq $name -and -not [object]::ReferenceEquals($node, $prompt.Left) }, $true))
            $uses.Count | Should -Be 1 -Because "`$$name (line $($prompt.Extent.StartLineNumber)) is read once, by its gate, in any spelling"
            $uses[0].Parent | Should -BeOfType [System.Management.Automation.Language.CommandAst]
            $uses[0].Parent.GetCommandName() | Should -BeExactly 'Test-YesAnswer' -Because "`$$name must be read by Test-YesAnswer, which treats no answer as No"
        }
    }
}

Describe 'App-Registration setup: every way out closes the log, every failure catch prints its detail (structure)' {
    # The behavioural Describes above run each of today's paths. These two pins keep the rule
    # for the NEXT exit or catch someone adds, which no scenario can exercise in advance.

    It 'every exit statement is immediately preceded by Stop-SetupLog' {
        $exits = @($script:setupAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.ExitStatementAst] }, $true))
        $exits.Count | Should -Be 3 -Because 'the cancel prompt, the Graph sign-in check and the existing-app prompt (a new exit needs a scenario in the setup-log Describe too)'
        foreach ($exit in $exits) {
            $siblings = $exit.Parent.Statements
            $index = $siblings.IndexOf($exit)
            $index | Should -BeGreaterThan 0 -Because "the exit at line $($exit.Extent.StartLineNumber) needs Stop-SetupLog before it"
            $siblings[$index - 1].Extent.Text.Trim() | Should -BeExactly 'Stop-SetupLog' -Because "the exit at line $($exit.Extent.StartLineNumber) must close the setup log first"
        }
    }

    It 'every catch that reports a failure calls Write-ErrorDetail; each loop catch keeps its record for one print' {
        # Exempt: the -ServiceId/-ObjectId ParameterBindingException fallback (control flow), and
        # the three loop catches that keep the record so it is printed once instead of per item.
        $recorders = @{ spLastProbeError = 'STEP 7 readiness poll'; firstConsentError = 'STEP 8 consent'; lastRetryError = 'STEP 8 consent retry' }
        $seenRecorders = @{}
        $checked = 0
        $catches = @($script:setupAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CatchClauseAst] }, $true))
        foreach ($catch in $catches) {
            if (@($catch.CatchTypes | ForEach-Object { $_.TypeName.FullName }) -contains 'System.Management.Automation.ParameterBindingException') { continue }
            $recorded = @($catch.Body.FindAll({ param($node)
                $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                $node.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
                $recorders.ContainsKey($node.Left.VariablePath.UserPath) }, $true))
            if ($recorded.Count -gt 0) {
                $seenRecorders[$recorded[0].Left.VariablePath.UserPath] = $true
                continue
            }
            $detailCalls = @($catch.Body.FindAll({ param($node)
                $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Write-ErrorDetail' }, $true))
            $detailCalls.Count | Should -BeGreaterThan 0 -Because "the catch at line $($catch.Extent.StartLineNumber) reports a failure and must print its detail"
            $checked++
        }
        $checked | Should -BeGreaterThan 20 -Because 'the script has well over twenty failure catches; fewer means the walk found the wrong nodes'

        foreach ($recorder in $recorders.Keys) {
            $seenRecorders.ContainsKey($recorder) | Should -BeTrue -Because "the $($recorders[$recorder]) catch keeps its error in `$$recorder"
            $prints = @($script:setupAst.FindAll({ param($node)
                $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Write-ErrorDetail' -and
                $node.CommandElements.Count -eq 2 -and
                $node.CommandElements[1] -is [System.Management.Automation.Language.VariableExpressionAst] -and
                $node.CommandElements[1].VariablePath.UserPath -eq $recorder }, $true))
            $prints.Count | Should -Be 1 -Because "the error kept in `$$recorder must be printed exactly once"
        }
    }
}

Describe 'App-Registration setup: the Purview audit log permission (audit-log collector, PR 1)' {
    # The collector reads the unified audit log through Graph Audit Search (POST security/auditLog/queries), which needs the
    # application permission AuditLogsQuery.Read.All. Owner decision 2026-10-18: it is the ONLY permission added. Learn's
    # "Get auditLogQuery" page names ThreatIntelligence.Read.All for the status read, but that permission is not requested:
    # the first live run settles the route, and a refused status read shows as a warning naming the permission, never as a zero.
    # STEP 6 (request), STEP 8 (consent), STEP 8b (reconciliation) and STEP 11 (the details file) all iterate $graphPermissions,
    # so the entry in the array and its description are all the script needs.

    It 'Requests AuditLogsQuery.Read.All with a description, as the last Graph permission' {
        $script:setupSource | Should -Match '"CallRecords\.Read\.All",\s*#[^\r\n]*\r?\n\s*"AuditLogsQuery\.Read\.All"\s*#'
        $script:setupSource | Should -Match '"AuditLogsQuery\.Read\.All"\s*=\s*"Purview audit log'
    }

    It 'Lists it last in the parsed $graphPermissions array, once, with no ThreatIntelligence.Read.All beside it' {
        $assignment = @($script:setupAst.EndBlock.Statements | Where-Object {
            $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $_.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $_.Left.VariablePath.UserPath -eq 'graphPermissions' })
        $assignment.Count | Should -Be 1 -Because 'non-vacuity: exactly one top-level $graphPermissions assignment must be found'
        $names = @($assignment[0].Right.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { $_.Value })
        $names.Count | Should -BeGreaterThan 10 -Because 'non-vacuity: the permission names must really be read from the array'
        $names[-1] | Should -BeExactly 'AuditLogsQuery.Read.All'
        @($names | Where-Object { $_ -eq 'AuditLogsQuery.Read.All' }).Count | Should -Be 1
        $names | Should -Not -Contain 'ThreatIntelligence.Read.All' -Because 'owner decision 2026-10-18: AuditLogsQuery.Read.All is the only permission added for the audit log'
    }

    It 'States the privacy promise in the description, word for word' {
        $descriptions = Get-SetupAssignmentText -Name 'graphPermissionDescriptions'
        $descriptions | Should -Match 'reads audit records to count activity and does not retain, log or export file names, URLs, message content or any raw audit content'
    }
}

Describe 'App-Registration setup: the Intune app management permission (Lane B, B1)' {
    # The collector reads the tenant's Intune app protection and app configuration policies (Graph deviceAppManagement), which needs the application permission
    # DeviceManagementApps.Read.All. Owner decision 2026-11-02: that scope is approved. It is READ ONLY: DeviceManagementApps.ReadWrite.All is never requested, and
    # ReportSettings.ReadWrite.All stays the only ReadWrite permission. STEP 6 (request), STEP 8 (consent), STEP 8b (reconciliation) and STEP 11 (the details file) all
    # iterate $graphPermissions, so the entry in the array and its description are all the script needs. An existing app registration receives the permission by
    # running the script again: the last Context runs the real STEP 6 and STEP 8 blocks against an app that was set up before the permission existed.
    BeforeAll {
        $imaTokens = $null
        $imaErrors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path -LiteralPath $script:setupScriptPath).Path, [ref]$imaTokens, [ref]$imaErrors)
        $script:imaComments = @($imaTokens | Where-Object { $_.Kind -eq [System.Management.Automation.Language.TokenKind]::Comment })
        $script:imaPermissionAssignments = @($script:setupAst.EndBlock.Statements | Where-Object {
            $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $_.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $_.Left.VariablePath.UserPath -eq 'graphPermissions' })
        $script:imaPermissionNodes = @()
        if ($script:imaPermissionAssignments.Count -eq 1) {
            $script:imaPermissionNodes = @($script:imaPermissionAssignments[0].Right.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true))
        }
        $script:imaNames = @($script:imaPermissionNodes | ForEach-Object { $_.Value })
    }

    It 'Requests DeviceManagementApps.Read.All once in the parsed $graphPermissions array' {
        $script:imaPermissionAssignments.Count | Should -Be 1 -Because 'non-vacuity: exactly one top-level $graphPermissions assignment must be found'
        $script:imaNames.Count | Should -BeGreaterThan 10 -Because 'non-vacuity: the permission names must really be read from the array'
        @($script:imaNames | Where-Object { $_ -ceq 'DeviceManagementApps.Read.All' }).Count | Should -Be 1
    }

    It 'Lists it directly after DeviceManagementManagedDevices.Read.All, with a comment on its own line, and AuditLogsQuery.Read.All is still the last entry' {
        $managed = [array]::IndexOf($script:imaNames, 'DeviceManagementManagedDevices.Read.All')
        $apps = [array]::IndexOf($script:imaNames, 'DeviceManagementApps.Read.All')
        $managed | Should -BeGreaterThan -1 -Because 'non-vacuity: the neighbouring entry must be found'
        $apps | Should -Be ($managed + 1) -Because 'the Intune permissions sit together'
        $script:imaNames[-1] | Should -BeExactly 'AuditLogsQuery.Read.All' -Because 'the audit-log Describe above pins it last, and so does this one'
        $line = $script:imaPermissionNodes[$apps].Extent.StartLineNumber
        @($script:imaComments | Where-Object { $_.Extent.StartLineNumber -eq $line }).Count | Should -Be 1 -Because 'every entry says why it is requested, in a comment on its own line'
    }

    It 'Asks for read access only: DeviceManagementApps.ReadWrite.All is not requested, and ReportSettings.ReadWrite.All stays the only ReadWrite permission' {
        $script:imaNames | Should -Not -Contain 'DeviceManagementApps.ReadWrite.All'
        $readWrite = @($script:imaNames | Where-Object { $_ -like '*ReadWrite*' })
        $readWrite.Count | Should -Be 1
        $readWrite[0] | Should -BeExactly 'ReportSettings.ReadWrite.All'
        $apps = @($script:imaNames | Where-Object { $_ -like 'DeviceManagementApps.*' })
        $apps.Count | Should -Be 1 -Because 'no other DeviceManagementApps scope is requested'
        $apps[0] | Should -BeExactly 'DeviceManagementApps.Read.All'
    }

    It 'Describes it in $graphPermissionDescriptions, once, in words that say what it is read for, and every requested permission has a description' {
        $descriptionAssignments = @($script:setupAst.EndBlock.Statements | Where-Object {
            $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $_.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $_.Left.VariablePath.UserPath -eq 'graphPermissionDescriptions' })
        $descriptionAssignments.Count | Should -Be 1 -Because 'non-vacuity: exactly one top-level $graphPermissionDescriptions assignment must be found'
        $table = $descriptionAssignments[0].Right.Find({ param($node) $node -is [System.Management.Automation.Language.HashtableAst] }, $true)
        $table | Should -Not -BeNullOrEmpty
        $keys = @($table.KeyValuePairs | ForEach-Object { $_.Item1.Value })
        $keys.Count | Should -BeGreaterThan 10 -Because 'non-vacuity: the description keys must really be read from the table'
        $pairs = @($table.KeyValuePairs | Where-Object { $_.Item1.Value -ceq 'DeviceManagementApps.Read.All' })
        $pairs.Count | Should -Be 1
        $text = $pairs[0].Item2.Find({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true).Value
        $text | Should -Match 'Intune app protection and app configuration policies'
        $text | Should -Match 'app protection without device enrollment depends on Intune'
        foreach ($name in $script:imaNames) { $keys | Should -Contain $name -Because "$name is requested, so the details file must be able to say what it is for" }
    }

    It 'Declares the permissions (STEP 6) before it grants consent (STEP 8), in the script itself' {
        $statements = @($script:setupAst.EndBlock.Statements)
        $declare = @($statements | Where-Object {
            $_ -is [System.Management.Automation.Language.TryStatementAst] -and
            $_.Body.Extent.Text -match '^\{\s*Update-MgApplication .* -RequiredResourceAccess ' })
        $consent = @($statements | Where-Object { $_ -is [System.Management.Automation.Language.TryStatementAst] -and $_.Body.Extent.Text -match '\$consentGranted\s*=\s*0' })
        $declare.Count | Should -Be 1 -Because 'non-vacuity: STEP 6 has one top-level Update-MgApplication -RequiredResourceAccess'
        $consent.Count | Should -Be 1 -Because 'non-vacuity: STEP 8 has one top-level consent try'
        $declare[0].Extent.StartOffset | Should -BeLessThan $consent[0].Extent.StartOffset -Because 'a re-run must declare the new permission before it asks for consent on it'
    }

    Context 'a re-run on an app that was set up before the permission existed (behavioural: the real STEP 6 and STEP 8 against stubbed cmdlets)' {
        BeforeAll {
            $statements = @($script:setupAst.EndBlock.Statements)
            $graphLookup = @(0..($statements.Count - 1) | Where-Object { $statements[$_] -is [System.Management.Automation.Language.AssignmentStatementAst] -and $statements[$_].Left.Extent.Text -eq '$graphSP' })
            $declare = @(0..($statements.Count - 1) | Where-Object {
                $statement = $statements[$_]
                $statement -is [System.Management.Automation.Language.TryStatementAst] -and
                $statement.Body.Extent.Text -match '^\{\s*Update-MgApplication .* -RequiredResourceAccess ' })
            $consent = @($statements | Where-Object { $_ -is [System.Management.Automation.Language.TryStatementAst] -and $_.Body.Extent.Text -match '\$consentGranted\s*=\s*0' })
            if ($graphLookup.Count -ne 1 -or $declare.Count -ne 1 -or $consent.Count -ne 1 -or $declare[0] -le $graphLookup[0]) {
                throw "Expected one STEP 6 block (the `$graphSP lookup up to Update-MgApplication -RequiredResourceAccess) and one STEP 8 consent try in LOA-App-Registration-Setup.ps1, found $($graphLookup.Count) / $($declare.Count) / $($consent.Count) -- test needs updating"
            }
            $script:rerunStep6Text = (($statements[$graphLookup[0]..$declare[0]] | ForEach-Object { $_.Extent.Text }) -join "`n")
            $start=$script:setupSource.IndexOf('# STEP 8b:')
            $end=$script:setupSource.IndexOf('# STEP 9:', $start)
            $script:rerunStep8Text = $consent[0].Extent.Text + "`n" + $script:setupSource.Substring($start,$end-$start)
            $script:rerunConfigText = Get-SetupAssignmentText -Name @('graphPermissions', 'graphPermGranted', 'graphPermIdToName')

            # The app was set up by an earlier release: its Graph block holds every permission but $NewName, the tenant holds a grant for each of those, and it also
            # declares a role of another resource. The new permission's role id is granted on ANOTHER resource, which must never count as the Graph grant.
            function Invoke-RerunOnExistingApp {
                param([string]$NewName,[string]$Mode='Upgrade')
                $harness = {
                    param($ConfigText, $Step6Text, $Step8Text, $NewName, $Mode)
                    $ErrorActionPreference = 'Continue'
                    $calls = @{ Declared = $null; Created = [System.Collections.Generic.List[string]]::new(); Order = [System.Collections.Generic.List[string]]::new() }
                    $messages=[Collections.Generic.List[string]]::new()
                    function Write-Host { $messages.Add([string]$args[0]) }
                    function Write-ErrorDetail { param($ErrorRecord) }
                    function Start-Sleep { param($Seconds) }
                    function Read-Host { throw 'Stub: a re-run that needs no answer must not prompt' }
                    . ([scriptblock]::Create($ConfigText))
                    foreach ($seed in $graphPermissions) { $graphPermGranted[$seed] = 'Failed' }
                    $graphRoles = @(foreach ($name in @(@($graphPermissions) + $NewName | Select-Object -Unique)) { [pscustomobject]@{ Value = $name; Id = "role-$name" } })
                    if ($Mode -eq 'MissingLookup') { $graphRoles=@($graphRoles | Where-Object Value -ne $NewName) }
                    function Get-MgServicePrincipal {
                        [CmdletBinding()]
                        param([string]$Filter, [string]$Select)
                        return [pscustomobject]@{ Id = 'graph-resource-sp'; AppId = '00000003-0000-0000-c000-000000000000'; AppRoles = $graphRoles }
                    }
                    function Get-MgApplication {
                        [CmdletBinding()]
                        param([string]$ApplicationId)
                        $earlierGraphAccess = @(foreach ($name in $graphPermissions) { if ($name -ne $NewName) { [pscustomobject]@{ Id = "role-$name"; Type = 'Role' } } })
                        if ($Mode -eq 'Fresh') { return [pscustomobject]@{ RequiredResourceAccess=@() } }
                        if ($Mode -in 'Extra','Repeat') {
                            $earlierGraphAccess+=@([pscustomobject]@{Id='extra';Type='Role'},[pscustomobject]@{Id='extra';Type='Role'},[pscustomobject]@{Id='other';Type='Scope'})
                            if ($Mode -eq 'Repeat') { $earlierGraphAccess+= [pscustomobject]@{Id="role-$NewName";Type='Role'} }
                        }
                        return [pscustomobject]@{ RequiredResourceAccess = @(
                            [pscustomobject]@{ ResourceAppId = '00000003-0000-0000-c000-000000000000'; ResourceAccess = $earlierGraphAccess }
                            [pscustomobject]@{ ResourceAppId = '00000002-0000-0ff1-ce00-000000000000'; ResourceAccess = @([pscustomobject]@{ Id = 'exchange-manage-as-app-role'; Type = 'Role' }) }) }
                    }
                    function Update-MgApplication {
                        [CmdletBinding()]
                        param([string]$ApplicationId, $RequiredResourceAccess, $KeyCredentials)
                        $calls.Declared = $RequiredResourceAccess
                        $calls.Order.Add('declare')
                    }
                    function Get-MgServicePrincipalAppRoleAssignment {
                        [CmdletBinding()]
                        param([string]$ServicePrincipalId, [switch]$All)
                        if ($Mode -eq 'Fresh') { return }
                        if ($Mode -eq 'LaterPage' -and $All) { [pscustomobject]@{AppRoleId="role-$NewName";ResourceId='graph-resource-sp'} }
                        $reconciling=$All -and $PSBoundParameters.ErrorAction -eq 'Stop'
                        if ($reconciling -and $Mode -eq 'Unverified') { throw 'query failed' }
                        if ($reconciling -and $Mode -eq 'Portal') { [pscustomobject]@{AppRoleId="role-$NewName";ResourceId='graph-resource-sp'} }
                        foreach ($name in $graphPermissions) { if ($name -ne $NewName -or $Mode -eq 'Repeat') { [pscustomobject]@{ AppRoleId = "role-$name"; ResourceId = 'graph-resource-sp' } } }
                        [pscustomobject]@{ AppRoleId = "role-$NewName"; ResourceId = 'another-resource-sp' }
                    }
                    function New-MgServicePrincipalAppRoleAssignment {
                        [CmdletBinding()]
                        param([string]$ServicePrincipalId, [string]$PrincipalId, [string]$ResourceId, [string]$AppRoleId)
                        if ($Mode -in 'Denied','Unverified','Portal') { throw 'not granted' }
                        $calls.Created.Add("$ResourceId/$AppRoleId")
                        $calls.Order.Add('consent')
                        return [pscustomobject]@{ Id = 'new-assignment' }
                    }
                    $app = [pscustomobject]@{ Id = '22222222-3333-4444-5555-666666666666'; AppId = '11111111-2222-3333-4444-555555555555' }
                    $servicePrincipal = [pscustomobject]@{ Id = '99999999-8888-7777-6666-555555555555' }
                    . ([scriptblock]::Create($Step6Text))
                    . ([scriptblock]::Create($Step8Text))
                    return [pscustomobject]@{
                        Messages      = $messages -join " "
                        Declared      = $calls.Declared
                        Created       = [string[]]@($calls.Created)
                        Order         = [string[]]@($calls.Order)
                        Granted       = $graphPermGranted.Clone()
                        PermissionIds = [string[]]@($permissionIds)
                        Requested     = [string[]]@($graphPermissions)
                    }
                }
                return & $harness $script:rerunConfigText $script:rerunStep6Text $script:rerunStep8Text $NewName $Mode
            }
        }


        It 'hidden membership upgrade still creates a certificate and package and preserves earlier keys on repeat' {
            $statements=$script:setupAst.EndBlock.Statements
            $certStep=@($statements | Where-Object { $_.Extent.Text -match '^\$cert = New-SelfSignedCertificate ' })
            $upload=@($statements | Where-Object { $_.Extent.Text -match '^try\s*\{\s*Update-MgApplication .* -KeyCredentials ' })
            $keyStart=@($statements | Where-Object { $_.Extent.Text -match '^\$newKeyCredential =' })
            $package=@($statements | Where-Object { $_.Extent.Text -match '^\$connectionConfig (=|\|)' })
            $certStep.Count | Should -Be 1
            $upload.Count | Should -Be 1
            $keyStart.Count | Should -Be 1
            $package.Count | Should -Be 2
            $keySteps=$statements | Where-Object { $_.Extent.StartOffset -ge $keyStart[0].Extent.StartOffset -and $_.Extent.EndOffset -le $upload[0].Extent.EndOffset }
            $work=@($certStep)+@($keySteps)+@($package)
            $steps=[scriptblock]::Create(($work.Extent.Text -join "`n"))
            $state=@{Keys=@(@{Key='initial';Type='AsymmetricX509Cert';Usage='Verify'}); Issued=0}
            function New-SelfSignedCertificate {
                $state.Issued++
                $item=[pscustomobject]@{Thumbprint="fixture-$($state.Issued)"}
                $item | Add-Member ScriptMethod GetRawCertData { $this.Thumbprint }
                $item
            }
            function Get-MgApplication {
                [CmdletBinding()]param($ApplicationId,$Property)
                if ($Property -ne 'KeyCredentials') { throw 'keys must be projected' }
                @{KeyCredentials=$state.Keys}
            }
            function Update-MgApplication {
                [CmdletBinding()]param($ApplicationId,$KeyCredentials)
                $state.Keys=$KeyCredentials
            }
            function Write-ErrorDetail {}
            function Stop-SetupLog {}
            $app=@{Id='fixture'}
            foreach ($pass in 1,2) {
                $packageDir=(New-Item -ItemType Directory "$TestDrive/package-$pass").FullName
                & $steps
                $state.Keys.Count | Should -Be ($pass+1)
                $state.Keys[0].Key | Should -BeExactly 'initial'
                $state.Keys[$pass].Key | Should -BeExactly "fixture-$pass"
                (Get-Content "$packageDir/LOA-Connection.json" -Raw | ConvertFrom-Json).CertificateThumbprint | Should -BeExactly "fixture-$pass"
            }
            $state.Keys[1].Key | Should -BeExactly 'fixture-1'
            $state.Keys[0].Key=$null
            { & $steps } | Should -Throw '*preserve existing credentials*'
            $state.Keys.Count | Should -Be 3
        }

        It 'hidden membership reconciliation reports <Mode> accurately' -ForEach @(
            @{Mode='Unverified';Expected='Unverified';Counts='20 granted, 0 failed, 1 unverified'}
            @{Mode='Portal';Expected='Granted';Counts='21 granted, 0 failed, 0 unverified'}
            @{Mode='Denied';Expected='Failed';Counts='20 granted, 1 failed, 0 unverified'}
        ) {
            $run=Invoke-RerunOnExistingApp Member.Read.Hidden $Mode
            $run.Granted['Member.Read.Hidden'] | Should -Be $Expected
            $run.Messages | Should -Match $Counts
        }

        It 'Hidden membership is the sole requested role delta for a fresh application' {
            $run=Invoke-RerunOnExistingApp Member.Read.Hidden Fresh
            $prior=@('User.Read.All','Group.Read.All','Organization.Read.All','ReportSettings.ReadWrite.All','Reports.Read.All','AuditLog.Read.All','Directory.Read.All','Policy.Read.All','RoleManagement.Read.Directory','PrivilegedEligibilitySchedule.Read.AzureADGroup','PrivilegedAssignmentSchedule.Read.AzureADGroup','RoleManagementPolicy.Read.AzureADGroup','AccessReview.Read.All','EntitlementManagement.Read.All','CloudLicensing.Read.All','DeviceManagementManagedDevices.Read.All','DeviceManagementApps.Read.All','CloudPC.Read.All','CallRecords.Read.All','AuditLogsQuery.Read.All')
            @($run.Requested | Where-Object { $_ -ne 'Member.Read.Hidden' }) | Should -BeExactly $prior
            $run.Requested.Count | Should -Be ($prior.Count+1)
            $run.Granted['Member.Read.Hidden'] | Should -Be 'Granted'
            $run.Created.Count | Should -Be $run.Requested.Count
            @($run.Declared[0].ResourceAccess | Where-Object Type -ne 'Role').Count | Should -Be 0
            $script:setupSource | Should -Match '"Member.Read.Hidden"\s*=\s*"[^"]*hidden'
        }

        It 'Hidden membership preserves prior resource entries on <_>' -ForEach @('Extra','Repeat') {
            $run=Invoke-RerunOnExistingApp Member.Read.Hidden $_
            $run.Declared.Count | Should -Be 2
            $entries=@($run.Declared.ResourceAccess | ForEach-Object { "$($_.Type)/$($_.Id)" })
            foreach ($value in 'Role/extra','Scope/other','Role/exchange-manage-as-app-role','Role/role-Member.Read.Hidden') {
                @($entries | Where-Object {$_ -eq $value}).Count | Should -Be 1
            }
            $run.Created.Count | Should -Be $(if ($_ -eq 'Repeat') {0} else {1})
            if ($_ -eq 'Extra') { $run.Created[0] | Should -BeExactly 'graph-resource-sp/role-Member.Read.Hidden' }
        }

        It 'hidden membership skips the existing grant even on a later assignment page' {
            $run=Invoke-RerunOnExistingApp Member.Read.Hidden LaterPage
            $run.Created.Count | Should -Be 0
            $run.Granted['Member.Read.Hidden'] | Should -BeExactly 'Granted'
        }

        It 'Hidden membership lookup failure cannot be reported as complete consent' {
            $run=Invoke-RerunOnExistingApp Member.Read.Hidden MissingLookup
            $run.Granted['Member.Read.Hidden'] | Should -Be 'Failed'
            $run.Messages | Should -Not -Match 'All \d+ permissions consented|Admin consent granted successfully'
            $run.Messages | Should -Match '1 unresolved'
        }

        It 'STEP 6 re-declares the whole Graph block from $graphPermissions (the new role included, the other resource kept)' {
            $run = Invoke-RerunOnExistingApp -NewName 'DeviceManagementApps.Read.All'
            $run.Declared | Should -Not -BeNullOrEmpty -Because 'STEP 6 must call Update-MgApplication -RequiredResourceAccess on the existing app'
            $graphBlock = @($run.Declared | Where-Object { $_.ResourceAppId -eq '00000003-0000-0000-c000-000000000000' })
            $graphBlock.Count | Should -Be 1
            $declaredIds = @($graphBlock[0].ResourceAccess | ForEach-Object { $_.Id })
            $declaredIds | Should -Contain 'role-DeviceManagementApps.Read.All' -Because 'the permission added by a later release must be declared on the existing app'
            $declaredIds.Count | Should -Be $run.Requested.Count -Because 'the Graph block is rebuilt from $graphPermissions: one role for each, no more'
            @($graphBlock[0].ResourceAccess | Where-Object { $_.Type -ne 'Role' }).Count | Should -Be 0 -Because 'an application permission is declared as a Role'
            @($run.Declared | Where-Object { $_.ResourceAppId -eq '00000002-0000-0ff1-ce00-000000000000' }).Count | Should -Be 1 -Because 'the block of another resource is kept'
            $run.PermissionIds | Should -Contain 'role-DeviceManagementApps.Read.All' -Because 'STEP 8 consents on the ids STEP 6 collected'
        }

        It 'STEP 8 then grants only the permission the tenant has no grant for, records it Granted, and does so after the declaration' {
            $run = Invoke-RerunOnExistingApp -NewName 'DeviceManagementApps.Read.All'
            $run.Created.Count | Should -Be 1 -Because 'every other permission already has its grant, and the new role id granted on another resource is not a Graph grant'
            $run.Created[0] | Should -BeExactly 'graph-resource-sp/role-DeviceManagementApps.Read.All'
            $run.Granted['DeviceManagementApps.Read.All'] | Should -Be 'Granted'
            $run.Order[0] | Should -BeExactly 'declare'
            $run.Order[-1] | Should -BeExactly 'consent'
        }

        It 'A re-run declares and grants the Lane C governance permission <_> on an app set up before it existed' -ForEach @(
            'PrivilegedEligibilitySchedule.Read.AzureADGroup', 'PrivilegedAssignmentSchedule.Read.AzureADGroup', 'RoleManagementPolicy.Read.AzureADGroup',
            'AccessReview.Read.All', 'EntitlementManagement.Read.All') {
            $newName = $_
            $run = Invoke-RerunOnExistingApp -NewName $newName
            $graphBlock = @($run.Declared | Where-Object { $_.ResourceAppId -eq '00000003-0000-0000-c000-000000000000' })
            $graphBlock.Count | Should -Be 1
            @($graphBlock[0].ResourceAccess | ForEach-Object { $_.Id }) | Should -Contain "role-$newName" -Because 'the permission added by this release must be declared on the existing app'
            $run.Created.Count | Should -Be 1 -Because 'every other permission already has its grant'
            $run.Created[0] | Should -BeExactly "graph-resource-sp/role-$newName"
            $run.Granted[$newName] | Should -Be 'Granted'
        }
    }
}

Describe 'App-Registration setup: the Entra governance permissions (Lane C)' {
    # The governance collector reads PIM for Groups eligible and time-bound members and owners, PIM activation approvers, access-review reviewers and reviewed
    # users and access-package assignees, which needs five application permissions. Owner decision 2026-11-02 ('Scopes are fine'): exactly these five, all READ
    # ONLY; directory-role activation approvers use RoleManagement.Read.Directory, which the app already holds. No write or ReadWrite scope is added, and
    # ReportSettings.ReadWrite.All stays the only ReadWrite permission. No Azure Resource Manager permission is requested (Azure-resource PIM is out of scope).
    BeforeAll {
        $govTokens = $null
        $govErrors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path -LiteralPath $script:setupScriptPath).Path, [ref]$govTokens, [ref]$govErrors)
        $script:govParseErrors = @($govErrors)
        $script:govComments = @($govTokens | Where-Object { $_.Kind -eq [System.Management.Automation.Language.TokenKind]::Comment })
        $govAssignments = @($script:setupAst.EndBlock.Statements | Where-Object {
            $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $_.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $_.Left.VariablePath.UserPath -eq 'graphPermissions' })
        $script:govAssignmentCount = $govAssignments.Count
        $script:govNodes = @()
        if ($govAssignments.Count -eq 1) {
            $script:govNodes = @($govAssignments[0].Right.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true))
        }
        $script:govNames = @($script:govNodes | ForEach-Object { $_.Value })
        $script:govScopes = @('PrivilegedEligibilitySchedule.Read.AzureADGroup', 'PrivilegedAssignmentSchedule.Read.AzureADGroup', 'RoleManagementPolicy.Read.AzureADGroup',
            'AccessReview.Read.All', 'EntitlementManagement.Read.All')
        $descriptionAssignments = @($script:setupAst.EndBlock.Statements | Where-Object {
            $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $_.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $_.Left.VariablePath.UserPath -eq 'graphPermissionDescriptions' })
        $script:govDescriptions = @{}
        if ($descriptionAssignments.Count -eq 1) {
            $table = $descriptionAssignments[0].Right.Find({ param($node) $node -is [System.Management.Automation.Language.HashtableAst] }, $true)
            foreach ($pair in $table.KeyValuePairs) {
                $script:govDescriptions[[string]$pair.Item1.Value] = $pair.Item2.Find({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true).Value
            }
        }
    }

    It 'Reads the parsed $graphPermissions array and its description table (non-vacuity)' {
        $script:govParseErrors.Count | Should -Be 0
        $script:govAssignmentCount | Should -Be 1
        $script:govNames.Count | Should -BeGreaterThan 15
        $script:govDescriptions.Count | Should -BeGreaterThan 15
    }

    It 'Requests <_> exactly once, after RoleManagement.Read.Directory in the approved order, with a comment on its own line' -ForEach @(
        'PrivilegedEligibilitySchedule.Read.AzureADGroup', 'PrivilegedAssignmentSchedule.Read.AzureADGroup', 'RoleManagementPolicy.Read.AzureADGroup',
        'AccessReview.Read.All', 'EntitlementManagement.Read.All') {
        $name = $_
        @($script:govNames | Where-Object { $_ -ceq $name }).Count | Should -Be 1
        $anchor = [array]::IndexOf($script:govNames, 'RoleManagement.Read.Directory')
        $anchor | Should -BeGreaterThan -1 -Because 'non-vacuity: the neighbouring entry must be found'
        [array]::IndexOf($script:govNames, $name) | Should -Be ($anchor + 1 + [array]::IndexOf($script:govScopes, $name)) -Because 'the governance permissions sit together after the directory-role permission they extend'
        $line = $script:govNodes[[array]::IndexOf($script:govNames, $name)].Extent.StartLineNumber
        @($script:govComments | Where-Object { $_.Extent.StartLineNumber -eq $line }).Count | Should -Be 1 -Because 'every entry says why it is requested, in a comment on its own line'
    }

    It 'Asks for read access only: no ReadWrite form of a governance scope, ReportSettings.ReadWrite.All stays the only ReadWrite permission, no Azure scope' {
        foreach ($name in $script:govScopes) { $script:govNames | Should -Not -Contain ($name -replace '\.Read\.', '.ReadWrite.') }
        $readWrite = @($script:govNames | Where-Object { $_ -like '*ReadWrite*' })
        $readWrite.Count | Should -Be 1
        $readWrite[0] | Should -BeExactly 'ReportSettings.ReadWrite.All'
        @($script:govNames | Where-Object { $_ -match '^(PrivilegedEligibilitySchedule|PrivilegedAssignmentSchedule|RoleManagementPolicy|AccessReview|EntitlementManagement)\.' }).Count |
            Should -Be 5 -Because 'exactly the five approved scopes of these families'
        @($script:govNames | Where-Object { $_ -match 'Azure(?!ADGroup)|user_impersonation|RoleManagement\.Read\.All' }).Count |
            Should -Be 0 -Because 'Graph only: no Azure Resource Manager permission and no wider role-management scope'
    }

    It 'Describes <Name> in $graphPermissionDescriptions in words that say what it is read for' -ForEach @(
        @{ Name = 'PrivilegedEligibilitySchedule.Read.AzureADGroup'; Words = 'PIM for Groups eligible members and owners' }
        @{ Name = 'PrivilegedAssignmentSchedule.Read.AzureADGroup'; Words = 'PIM for Groups time-bound members and owners' }
        @{ Name = 'RoleManagementPolicy.Read.AzureADGroup'; Words = 'who approves activations' }
        @{ Name = 'AccessReview.Read.All'; Words = 'reviewers and reviewed users' }
        @{ Name = 'EntitlementManagement.Read.All'; Words = 'access package assignments' }) {
        $script:govDescriptions.ContainsKey($Name) | Should -BeTrue
        $script:govDescriptions[$Name] | Should -Match ([regex]::Escape($Words))
    }
}
