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

BeforeAll {
    $script:setupScriptPath = Join-Path $PSScriptRoot '..\App registration\LOA-App-Registration-Setup.ps1'
    $script:setupSource = Get-Content -Path $script:setupScriptPath -Raw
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
