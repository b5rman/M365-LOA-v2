#Requires -Version 7.0
<#
.SYNOPSIS
    First-run probe of the Entra governance reads (PIM for Groups, activation approvers, access reviews, access packages): runs the reads a
    governance collector needs against a real tenant and prints counts and Microsoft's own labels only.
.DESCRIPTION
    Scenario 200 proposes an Entra ID P2 -> P1 downgrade. Entra ID P2 (or ID Governance) is also what members and owners with eligible or time-bound
    assignments in PIM for Groups, the people who approve PIM activations, access-review reviewers and reviewed users, and access-package assignees
    need. Before a collector reads those features, ONE real run settles what the documentation does not, and above all whether PIM-managed groups
    can be found COMPLETELY: the PIM for Groups list endpoints only answer with a groupId or principalId filter, so the collector reads every group
    that can be PIM-managed (security and Microsoft 365 groups, not dynamic and not synchronized from on-premises) by its id. This probe measures
    what that costs and proves (or disproves) that nothing is missed: for a sample of eligible principals it reads each one's OWN list (filtered by
    principalId) and compares it with the groups the group-by-group read found for that principal.

    WHAT IT CALLS. Connect-LOA's own calls first, with -SkipEXO (no Exchange Online), KeepHashedUPNs $true (the report privacy setting is never read
    or changed), NoExcel $true and AutoInstallModules $false: it signs in with the app registration's certificate from LOA-Connection.json (found the
    same way as for Invoke-M365LOA.ps1). After that only GET requests, through Invoke-GraphWithRetry, each list read to its last page:
      - v1.0 groups ($select of the type, mail, sync, role-assignable and restricted-management properties only);
      - for every candidate group: v1.0 PIM for Groups eligibilityScheduleInstances and assignmentScheduleInstances filtered by groupId (at most
        -MaxGroups groups when it is above 0; a limited run says so and is never complete);
      - for up to -PrincipalSample eligible principals: the same two lists filtered by principalId (the completeness cross-check), and once, the
        first PIM group's eligibility list with $expand=principal (does Graph say which principals are groups);
      - v1.0 directory roleEligibilityScheduleInstances and roleAssignmentScheduleInstances (which groups hold a directory role);
      - v1.0 roleManagementPolicies for directory roles (scopeId '/', scopeType DirectoryRole) and, for every group with an eligible assignment,
        for that group (scopeType Group), each with $expand=rules;
      - v1.0 accessReviews definitions, the instances of up to -ReviewDefinitionLimit definitions, and the contacted reviewers and decisions of up
        to -ReviewInstanceSample instances that are in progress;
      - v1.0 entitlementManagement assignments in state Delivered, with $expand=target.
    Nothing is created, patched or deleted. It never calls Set-MgRequestContext. No Azure Resource Manager call, no Azure token.

    FILES. The tool writes no file. The Graph module keeps its usual token cache, as for every audit run.

    WHAT IT PRINTS. Write-Host lines only, each starting "Governance probe:":
      - the PowerShell and Microsoft.Graph.Authentication versions;
      - the authentication type and, for the token's roles, how many there are and yes/no for each of the seven roles this lane relies on, then
        every role by its Microsoft permission name (Resource.Operation.Constraint; anything else is counted, not printed): probe run 1 saw reads
        answer without their documented governance permission, and this names the roles the token did hold;
      - per read or group of reads: complete or how it ended (refused, failed, page cap, a next link repeated), pages and items, pages without a
        value key; for a failed read the HTTP status, the error code, the key names of the error and inner error objects, and yes/no for whether
        the body names a governance scope and says "not authorized";
      - counts by Microsoft's own labels (@odata.type, accessId, memberType, status, subjectType, approver types), counts of groups by kind, how many
        groups carry an eligible or a time-bound assignment, how many candidates are mail-enabled or in a restricted management administrative
        unit, the seconds the group-by-group read took and the reads per second;
      - for each candidate group whose PIM reads did not complete (at most $maxFailedGroupsShown): its shape as yes/no labels (security,
        mail-enabled, Microsoft 365, role-assignable, management-restricted) and how each of its two reads ended, never its id or name;
      - the cross-check: per sampled principal nothing, only totals -- groups found both ways, groups the principal's own list shows that the
        group-by-group read did not find (MUST be 0 for discovery to be complete), and groups found group-by-group that the principal's direct list
        does not show. Both sides hold what the collector counts: eligibility and time-bound assignments (a permanent assignment is
        ordinary membership, which the principalId filter never returns). A mail-enabled security group whose PIM lists Graph refuses with
        exactly 400 and no JSON error body is counted as not PIM-capable, as the collector does, and leaves the verdict alone; any other unfinished read does not.
    A label is printed in quotes, cut down to printable ASCII and 64 characters; a value holding an '@', a '/' or a '\' is printed as (not a label).
    NOTHING ELSE leaves the tool: no group, user, role, review, package or tenant name or id, no date, no link, no error message. A refused or failed
    read is never shown as zero items: what is not shown as read was not read.

    HOW TO RUN IT. Run it once BEFORE the five permissions are granted (the governance reads should be refused; that prints the 403 bodies' shape),
    then grant them with admin consent (re-run the setup script) and run it again in a NEW PowerShell window. Paste both outputs back.
.PARAMETER MaxGroups
    The most candidate groups to read by id; 0 (the default) reads them all. A run limited by it is reported as NOT complete.
.PARAMETER PrincipalSample
    How many distinct eligible principals the completeness cross-check reads by principalId. Default 25.
.PARAMETER ReviewDefinitionLimit
    The most access review definitions whose instances are read. Default 50.
.PARAMETER ReviewInstanceSample
    The most in-progress review instances whose contacted reviewers and decisions are read. Default 25.
.PARAMETER Connect
    A test seam: the connection step, called with the Connect-LOA parameter table. The default runs Connect-LOA.
.PARAMETER Context
    A test seam: returns a dictionary with AuthType and Scopes. The default reads Get-MgContext.
.PARAMETER Request
    A test seam: one GET, called with the relative or absolute URI. The default runs Invoke-GraphWithRetry.
.PARAMETER Versions
    A test seam: returns a dictionary with PowerShell and GraphAuthentication version strings.
.PARAMETER Disconnect
    A test seam: the end of the run, called last whatever happened. The default ends the Graph session, every stream discarded.
.PARAMETER Clock
    A test seam: returns the elapsed seconds since the run started (a [double]). The default reads a stopwatch.
.OUTPUTS
    None. Exit code 0 when the run finished (whatever it found), 1 when the connection or a step outside the reads failed.
.EXAMPLE
    pwsh -NoProfile -File .\tools\Invoke-GovernanceProbe.ps1
#>
[CmdletBinding()]
param(
    [ValidateRange(0, 1000000)]
    [int]$MaxGroups = 0,
    [ValidateRange(1, 500)]
    [int]$PrincipalSample = 25,
    [ValidateRange(1, 1000)]
    [int]$ReviewDefinitionLimit = 50,
    [ValidateRange(1, 500)]
    [int]$ReviewInstanceSample = 25,
    [scriptblock]$Connect = { param($Params) Connect-LOA -Params $Params },
    [scriptblock]$Context = {
        $mgContext = Get-MgContext
        if ($null -eq $mgContext) { return @{ AuthType = ''; Scopes = @() } }
        return @{ AuthType = [string]$mgContext.AuthType; Scopes = @($mgContext.Scopes) }
    },
    [scriptblock]$Request = { param($Uri) Invoke-GraphWithRetry -Method GET -Uri $Uri },
    [scriptblock]$Versions = {
        # -All: Connect-LOA imports the module from inside its own module, so a plain Get-Module in this script's scope does not list it.
        $graphAuth = Get-Module Microsoft.Graph.Authentication -All | Sort-Object Version -Descending | Select-Object -First 1
        $graphAuthVersion = '(not loaded)'
        if ($graphAuth) { $graphAuthVersion = [string]$graphAuth.Version }
        return @{ PowerShell = [string]$PSVersionTable.PSVersion; GraphAuthentication = $graphAuthVersion }
    },
    [scriptblock]$Disconnect = {
        if (Get-Command Disconnect-MgGraph -ErrorAction SilentlyContinue) { Disconnect-MgGraph -ErrorAction SilentlyContinue *>$null }
    },
    [scriptblock]$Clock = $null
)

Set-StrictMode -Version Latest

$repoRoot = Split-Path -Parent $PSScriptRoot
foreach ($moduleName in 'Helpers', 'Connection') {
    Import-Module (Join-Path (Join-Path $repoRoot 'modules') "$moduleName.psm1") -Force -DisableNameChecking -ErrorAction Stop
}
if ($null -eq $Clock) {
    $probeStopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    $Clock = { $probeStopwatch.Elapsed.TotalSeconds }.GetNewClosure()
}

# The most pages one list read follows. The cap only stops a runaway next-link chain; a read that hits it is reported as such, never as complete.
$maxPagesPerRead = 2000
$scopeNames = @('PrivilegedEligibilitySchedule.Read.AzureADGroup', 'PrivilegedAssignmentSchedule.Read.AzureADGroup', 'RoleManagementPolicy.Read.AzureADGroup',
    'AccessReview.Read.All', 'EntitlementManagement.Read.All', 'RoleManagement.Read.Directory', 'Group.Read.All')
$scopePattern = 'PrivilegedEligibilitySchedule|PrivilegedAssignmentSchedule|RoleManagementPolicy|RoleManagement\.Read|AccessReview\.Read|EntitlementManagement\.Read'
$pimBase = 'v1.0/identityGovernance/privilegedAccess/group'
# At most this many failed candidate groups are described one by one; the tallies count them all.
$maxFailedGroupsShown = 10

function Format-ProbeLabel {
    # Microsoft's own label, quoted, printable ASCII, at most 64 characters; anything that could be a name, a link or a path is not a label.
    param($Value)
    if ($null -eq $Value) { return '(none)' }
    $text = [string]$Value
    if ($text -match '[@/\\]') { return '(not a label)' }
    $text = $text -replace '[^\x20-\x7E]', ''
    if ($text.Length -gt 64) { $text = $text.Substring(0, 64) }
    return "'$text'"
}

function Test-ProbeKey {
    param($Object, [string]$Key)
    if ($Object -is [System.Collections.IDictionary]) { return $Object.Contains($Key) }
    if ($null -eq $Object -or $Object -is [string] -or $Object -is [ValueType]) { return $false }
    return ($null -ne $Object.PSObject.Properties[$Key])
}

function Get-ProbeValue {
    param($Object, [string]$Key)
    if (-not (Test-ProbeKey $Object $Key)) { return $null }
    if ($Object -is [System.Collections.IDictionary]) { return $Object[$Key] }
    return $Object.$Key
}

function Get-ProbeKeyName {
    param($Object)
    if ($Object -is [System.Collections.IDictionary]) { return @($Object.Keys | ForEach-Object { [string]$_ } | Sort-Object) }
    if ($null -eq $Object -or $Object -is [string] -or $Object -is [ValueType]) { return @() }
    return @($Object.PSObject.Properties | ForEach-Object { $_.Name } | Sort-Object)
}

function Add-ProbeCount {
    param([hashtable]$Counts, $Key)
    $label = Format-ProbeLabel $Key
    if ($Counts.ContainsKey($label)) { $Counts[$label]++ } else { $Counts[$label] = 1 }
}

function Format-ProbeCount {
    param([hashtable]$Counts)
    if ($Counts.Count -eq 0) { return 'none' }
    return (($Counts.Keys | Sort-Object | ForEach-Object { "$_ $($Counts[$_])" }) -join ', ')
}

function Get-ProbeId {
    # An id is used for further requests and for counting, never printed. Only a GUID-shaped id is used: anything else goes into no request.
    param($Value)
    if ($Value -isnot [string]) { return '' }
    $trimmed = $Value.Trim()
    if ($trimmed -notmatch '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') { return '' }
    return $trimmed.ToLowerInvariant()
}

function Get-ProbeFailure {
    # What a failed read may print: the status, the error code label, key NAMES and two yes/no facts. Never the message or any value.
    param([System.Management.Automation.ErrorRecord]$ErrorRecord)
    $failure = [ordered]@{ Status = $null; ExceptionType = $ErrorRecord.Exception.GetType().Name; BodyRead = $false; Code = '(none)'; ErrorKeys = @(); InnerKeys = @(); NamesScope = $false; NotAuthorized = $false }
    $response = $null
    try { $response = $ErrorRecord.Exception.Response } catch { $response = $null }
    if ($null -ne $response) {
        try { $failure.Status = [int]$response.StatusCode } catch { $failure.Status = $null }
    }
    $body = $null
    if ($ErrorRecord.ErrorDetails -and $ErrorRecord.ErrorDetails.Message) { $body = [string]$ErrorRecord.ErrorDetails.Message }
    elseif ($ErrorRecord.Exception.Message) { $body = [string]$ErrorRecord.Exception.Message }
    if ($body) {
        $failure.NamesScope = $body -match $scopePattern
        $failure.NotAuthorized = $body -match 'not authorized'
        $first = $body.IndexOf('{')
        $last = $body.LastIndexOf('}')
        try {
            if ($first -lt 0 -or $last -le $first) { throw 'no JSON' }
            $parsed = $body.Substring($first, $last - $first + 1) | ConvertFrom-Json -AsHashtable -ErrorAction Stop
            $failure.BodyRead = $true
            $errorObject = Get-ProbeValue $parsed 'error'
            if ($null -ne $errorObject) {
                $failure.ErrorKeys = Get-ProbeKeyName $errorObject
                $failure.Code = Format-ProbeLabel (Get-ProbeValue $errorObject 'code')
                $failure.InnerKeys = Get-ProbeKeyName (Get-ProbeValue $errorObject 'innerError')
            }
        } catch {
            $failure.BodyRead = $false
        }
    }
    return $failure
}

function Read-ProbeList {
    # Reads one list to its last page. Every item goes to $OnItem; how the read ended is returned apart from the items.
    param([string]$Uri, [scriptblock]$OnItem)
    $read = [ordered]@{ Outcome = 'complete'; Pages = 0; Items = 0; NoValuePages = 0; FailedPage = 0; Failure = $null }
    $next = $Uri
    $asked = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    while ($next) {
        if ($read.Pages -ge $maxPagesPerRead) { $read.Outcome = 'page-cap'; break }
        if (-not $asked.Add($next)) { $read.Outcome = 'repeated-link'; break }
        try {
            $page = & $Request $next
        } catch {
            $read.FailedPage = $read.Pages + 1
            $read.Failure = Get-ProbeFailure $_
            if ($read.Failure.Status -eq 403) { $read.Outcome = 'refused' } else { $read.Outcome = 'failed' }
            break
        }
        $read.Pages++
        if (-not (Test-ProbeKey $page 'value')) {
            # A page without a value key is NOT an empty page (the Lane B probe saw Graph answer a list with nothing at all): not complete.
            $read.NoValuePages++
            $read.Outcome = 'no-value'
            break
        }
        foreach ($item in @(Get-ProbeValue $page 'value')) {
            $read.Items++
            & $OnItem $item
        }
        $next = Get-ProbeValue $page '@odata.nextLink'
        if ($null -ne $next -and $next -isnot [string]) { $read.Outcome = 'no-value'; break }
    }
    return $read
}

function Format-ProbeRead {
    param([System.Collections.IDictionary]$Read)
    $shape = "$($Read.Pages) page(s), $($Read.Items) item(s)"
    switch ($Read.Outcome) {
        'complete' { return "read complete: $shape" }
        'page-cap' { return "NOT complete, stopped at the page cap of $maxPagesPerRead`: $shape" }
        'repeated-link' { return "NOT complete, the next link repeated itself: $shape" }
        'no-value' { return "NOT complete, page $($Read.Pages) carried no value list or a next link that is not text: $shape" }
        default {
            $f = $Read.Failure
            $status = 'no HTTP status'
            if ($null -ne $f.Status) { $status = "status $($f.Status)" }
            $yesNo = { param($b) if ($b) { 'yes' } else { 'no' } }
            $body = 'no JSON found in the body'
            if ($f.BodyRead) { $body = "error code $($f.Code), error keys [$($f.ErrorKeys -join ',')], inner error keys [$($f.InnerKeys -join ',')]" }
            return "NOT complete, $($Read.Outcome) at page $($Read.FailedPage) after $($Read.Pages) page(s) and $($Read.Items) item(s): $status, exception $($f.ExceptionType), $body; names a governance scope: $(& $yesNo $f.NamesScope); says not authorized: $(& $yesNo $f.NotAuthorized)"
        }
    }
}

function Add-ProbeOutcome {
    # Many reads of one kind (one per group, one per principal) are reported together: how many ended each way, and the first failure in full.
    param([hashtable]$Tally, [System.Collections.IDictionary]$Read)
    $Tally.Reads++
    $Tally.Pages += $Read.Pages
    $Tally.Items += $Read.Items
    if ($Tally.Outcomes.ContainsKey($Read.Outcome)) { $Tally.Outcomes[$Read.Outcome]++ } else { $Tally.Outcomes[$Read.Outcome] = 1 }
    if ($Read.Outcome -ne 'complete' -and $null -eq $Tally.FirstFailure) { $Tally.FirstFailure = $Read }
}

function Get-EmptyProbeTally { return @{ Reads = 0; Pages = 0; Items = 0; Outcomes = @{}; FirstFailure = $null } }

function Format-ProbeTally {
    param([hashtable]$Tally)
    $ways = (($Tally.Outcomes.Keys | Sort-Object | ForEach-Object { "$_ $($Tally.Outcomes[$_])" }) -join ', ')
    if ($ways -eq '') { $ways = 'none' }
    $text = "$($Tally.Reads) read(s), $($Tally.Pages) page(s), $($Tally.Items) item(s); outcomes: $ways"
    if ($null -ne $Tally.FirstFailure) { $text += "; first read not complete: $(Format-ProbeRead $Tally.FirstFailure)" }
    return $text
}

function Add-ProbeApproverCount {
    # The approver subject types of one policy's Approval_EndUser_Assignment rule, and whether approval is required. Counts only.
    param($Policy, [hashtable]$Types, [hashtable]$Facts)
    $rules = Get-ProbeValue $Policy 'rules'
    if ($rules -isnot [System.Collections.IEnumerable] -or $rules -is [string]) { $Facts.NoRules++; return }
    foreach ($rule in $rules) {
        if ([string](Get-ProbeValue $rule 'id') -ne 'Approval_EndUser_Assignment') { continue }
        $setting = Get-ProbeValue $rule 'setting'
        if ((Get-ProbeValue $setting 'isApprovalRequired') -ne $true) { $Facts.NotRequired++; continue }
        $Facts.Required++
        $stages = @(Get-ProbeValue $setting 'approvalStages')
        $named = 0
        foreach ($stage in $stages) {
            foreach ($key in 'primaryApprovers', 'escalationApprovers') {
                foreach ($approver in @(Get-ProbeValue $stage $key)) {
                    if ($null -eq $approver) { continue }
                    $named++
                    Add-ProbeCount $Types (Get-ProbeValue $approver '@odata.type')
                }
            }
        }
        if ($named -eq 0) { $Facts.RequiredNoApprover++ }
    }
}

$connectParams = @{
    SkipEXO               = $true
    NoExcel               = $true
    AutoInstallModules    = $false
    KeepHashedUPNs        = $true
    ClientId              = $null
    TenantId              = $null
    CertificateThumbprint = $null
    CertificatePath       = $null
    CertificatePassword   = $null
    ScriptRoot            = $repoRoot
}

# One try block, as in the MAM probe: a step that throws ends the run with a fixed line naming the step and the exception TYPE, never its message
# (a connection error can carry the tenant). Each read catches its own failure and reports it as a read outcome instead.
$exitCode = 0
$step = 'connect'
try {
    Write-Host 'Governance probe: connecting to Microsoft Graph (the connection''s own output is not shown).'
    $null = & $Connect $connectParams 6>$null 3>$null 2>$null

    $step = 'versions'
    $v = & $Versions
    Write-Host "Governance probe: PowerShell $([string]$v['PowerShell']); Microsoft.Graph.Authentication $([string]$v['GraphAuthentication'])."

    $step = 'context'
    $ctx = & $Context
    $scopes = @($ctx['Scopes'] | ForEach-Object { [string]$_ })
    $scopeFacts = foreach ($scopeName in $scopeNames) {
        $present = 'no'
        if ($scopes -contains $scopeName) { $present = 'yes' }
        "$scopeName $present"
    }
    Write-Host "Governance probe: connected; authentication type $(Format-ProbeLabel $ctx['AuthType']); the token carries $($scopes.Count) role(s); $($scopeFacts -join '; ')."
    # Every role on the token by its Microsoft permission name (Resource.Operation.Constraint): which held role lets a read through without the documented
    # governance permission. Anything not shaped like a permission name is counted, never printed.
    $permissionNames = @($scopes | ForEach-Object { $_.Trim() } | Where-Object { $_ -cmatch '^[A-Za-z][A-Za-z0-9]*(\.[A-Za-z][A-Za-z0-9]*){1,3}$' } | Sort-Object -Unique)
    $otherRoles = $scopes.Count - @($scopes | ForEach-Object { $_.Trim() } | Where-Object { $_ -cmatch '^[A-Za-z][A-Za-z0-9]*(\.[A-Za-z][A-Za-z0-9]*){1,3}$' }).Count
    $roleList = 'none'
    if ($permissionNames.Count -gt 0) { $roleList = $permissionNames -join ', ' }
    Write-Host "Governance probe: roles on the token: $roleList; not shaped like a permission name $otherRoles."

    # -- Groups: which ones can be PIM-managed (security or Microsoft 365, not dynamic, not synchronized from on-premises) --
    $step = 'groups'
    $groupKinds = @{ Total = 0; Candidates = 0; Dynamic = 0; Synced = 0; NeitherSecurityNorUnified = 0; RoleAssignable = 0; NoId = 0; CandidateMail = 0; CandidateMailSecurity = 0; CandidateRestricted = 0 }
    $candidates = [System.Collections.Generic.List[string]]::new()
    $candidateSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    # candidate id -> its shape as yes/no labels, printed only for a group whose PIM reads failed (never its id or name)
    $candidateShape = @{}
    $mailSecuritySet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $yesNoNotSet = { param($v) if ($v -eq $true) { 'yes' } elseif ($v -eq $false) { 'no' } else { 'not set' } }
    $groupsRead = Read-ProbeList -Uri 'v1.0/groups?$select=id,groupTypes,securityEnabled,mailEnabled,onPremisesSyncEnabled,isAssignableToRole,isManagementRestricted&$top=999' -OnItem {
        param($group)
        $groupKinds.Total++
        $id = Get-ProbeId (Get-ProbeValue $group 'id')
        if ($id -eq '') { $groupKinds.NoId++; return }
        $types = @(Get-ProbeValue $group 'groupTypes' | ForEach-Object { [string]$_ })
        if ((Get-ProbeValue $group 'isAssignableToRole') -eq $true) { $groupKinds.RoleAssignable++ }
        if ($types -contains 'DynamicMembership') { $groupKinds.Dynamic++; return }
        if ((Get-ProbeValue $group 'onPremisesSyncEnabled') -eq $true) { $groupKinds.Synced++; return }
        if ((Get-ProbeValue $group 'securityEnabled') -ne $true -and $types -notcontains 'Unified') { $groupKinds.NeitherSecurityNorUnified++; return }
        $groupKinds.Candidates++
        if ((Get-ProbeValue $group 'mailEnabled') -eq $true) {
            $groupKinds.CandidateMail++
            # A mail-enabled security group (not Microsoft 365) is mastered in Exchange: run 1 saw the one such candidate answer 400 to both PIM lists.
            if ((Get-ProbeValue $group 'securityEnabled') -eq $true -and $types -notcontains 'Unified') { $groupKinds.CandidateMailSecurity++; [void]$mailSecuritySet.Add($id) }
        }
        if ((Get-ProbeValue $group 'isManagementRestricted') -eq $true) { $groupKinds.CandidateRestricted++ }
        $candidateShape[$id] = "security $(& $yesNoNotSet (Get-ProbeValue $group 'securityEnabled')), mail-enabled $(& $yesNoNotSet (Get-ProbeValue $group 'mailEnabled')), Microsoft 365 $(if ($types -contains 'Unified') { 'yes' } else { 'no' }), role-assignable $(& $yesNoNotSet (Get-ProbeValue $group 'isAssignableToRole')), management-restricted $(& $yesNoNotSet (Get-ProbeValue $group 'isManagementRestricted'))"
        $candidates.Add($id)
        [void]$candidateSet.Add($id)
    }
    Write-Host "Governance probe: v1.0 groups: $(Format-ProbeRead $groupsRead); groups $($groupKinds.Total), candidates for PIM for Groups $($groupKinds.Candidates), dynamic $($groupKinds.Dynamic), synchronized from on-premises $($groupKinds.Synced), neither security nor Microsoft 365 $($groupKinds.NeitherSecurityNorUnified), role-assignable (any kind) $($groupKinds.RoleAssignable), without a readable id $($groupKinds.NoId); of the candidates mail-enabled $($groupKinds.CandidateMail) (of which mail-enabled security groups, not Microsoft 365, $($groupKinds.CandidateMailSecurity)), in a restricted management administrative unit $($groupKinds.CandidateRestricted)."

    # -- Every candidate group, by id: its eligible and its time-bound assignments --
    $step = 'pim-groups'
    $toRead = $candidates
    $limited = $false
    if ($MaxGroups -gt 0 -and $candidates.Count -gt $MaxGroups) { $toRead = $candidates.GetRange(0, $MaxGroups); $limited = $true }
    $eligTally = Get-EmptyProbeTally
    $assignTally = Get-EmptyProbeTally
    $elig = @{ GroupsWith = 0; AccessId = @{}; MemberType = @{}; PrincipalNoId = 0 }
    $assign = @{ GroupsWith = 0; GroupsWithTimeBound = 0; AccessId = @{}; MemberType = @{}; AssignmentType = @{}; TimeBound = 0; Permanent = 0 }
    # principal -> the groups the group-by-group read found it eligible or assigned in (for the cross-check)
    $foundByGroup = @{}
    $eligibleGroups = [System.Collections.Generic.List[string]]::new()
    # The groups whose PIM reads did not complete: their shape and how each read ended (labels and status only).
    $failedGroups = [System.Collections.Generic.List[string]]::new()
    # The collector's rule (owner 2026-11-08): a mail-enabled security group whose PIM list Graph refuses at once with exactly 400 is not PIM-capable.
    # Every other unfinished group read leaves discovery incomplete.
    $notPimCapable = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $unsettledReads = 0
    $started = & $Clock
    foreach ($groupId in $toRead) {
        $seenElig = @{ N = 0 }
        $read = Read-ProbeList -Uri "$pimBase/eligibilityScheduleInstances?`$filter=groupId eq '$groupId'" -OnItem {
            param($instance)
            $seenElig.N++
            Add-ProbeCount $elig.AccessId (Get-ProbeValue $instance 'accessId')
            Add-ProbeCount $elig.MemberType (Get-ProbeValue $instance 'memberType')
            $principal = Get-ProbeId (Get-ProbeValue $instance 'principalId')
            if ($principal -eq '') { $elig.PrincipalNoId++; return }
            if (-not $foundByGroup.ContainsKey($principal)) { $foundByGroup[$principal] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
            [void]$foundByGroup[$principal].Add($groupId)
        }
        Add-ProbeOutcome $eligTally $read
        $eligRead = $read
        if ($seenElig.N -gt 0) { $elig.GroupsWith++; $eligibleGroups.Add($groupId) }
        $seenAssign = @{ N = 0; TimeBound = 0 }
        $read = Read-ProbeList -Uri "$pimBase/assignmentScheduleInstances?`$filter=groupId eq '$groupId'" -OnItem {
            param($instance)
            $seenAssign.N++
            Add-ProbeCount $assign.AccessId (Get-ProbeValue $instance 'accessId')
            Add-ProbeCount $assign.MemberType (Get-ProbeValue $instance 'memberType')
            Add-ProbeCount $assign.AssignmentType (Get-ProbeValue $instance 'assignmentType')
            if ($null -ne (Get-ProbeValue $instance 'endDateTime')) { $assign.TimeBound++; $seenAssign.TimeBound++ } else { $assign.Permanent++ }
            # Both sides of the cross-check hold what the collector counts: eligibility and TIME-BOUND assignments. Run 2 showed the principalId
            # filter never returns a permanent direct membership, which the groupId filter does.
            if ($null -eq (Get-ProbeValue $instance 'endDateTime')) { return }
            $principal = Get-ProbeId (Get-ProbeValue $instance 'principalId')
            if ($principal -eq '') { return }
            if (-not $foundByGroup.ContainsKey($principal)) { $foundByGroup[$principal] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
            [void]$foundByGroup[$principal].Add($groupId)
        }
        Add-ProbeOutcome $assignTally $read
        if ($eligRead.Outcome -ne 'complete' -or $read.Outcome -ne 'complete') {
            $settledAll = $true
            foreach ($groupRead in $eligRead, $read) {
                if ($groupRead.Outcome -eq 'complete') { continue }
                if ($groupRead.Outcome -eq 'failed' -and $null -ne $groupRead.Failure -and $groupRead.Failure.Status -eq 400 -and -not $groupRead.Failure.BodyRead -and $groupRead.Pages -eq 0 -and $mailSecuritySet.Contains($groupId)) { continue }
                $settledAll = $false
                $unsettledReads++
            }
            # A group whose other list answered with items IS readable through PIM: its refused list is a gap, as in the collector.
            if ($settledAll -and ($seenElig.N + $seenAssign.N) -gt 0) { $settledAll = $false; $unsettledReads++ }
            $groupVerdict = 'discovery not complete'
            if ($settledAll) { [void]$notPimCapable.Add($groupId); $groupVerdict = 'not PIM-capable (Graph refuses its PIM lists with 400)' }
            $failedGroups.Add("$($candidateShape[$groupId]); eligibility: $(Format-ProbeRead $eligRead); assignments: $(Format-ProbeRead $read); counted as: $groupVerdict")
        }
        if ($seenAssign.N -gt 0) { $assign.GroupsWith++ }
        if ($seenAssign.TimeBound -gt 0) { $assign.GroupsWithTimeBound++ }
    }
    $seconds = [double](& $Clock) - [double]$started
    $rate = 'n/a'
    if ($seconds -gt 0) { $rate = ([double]($eligTally.Reads + $assignTally.Reads) / $seconds).ToString('0.0', [System.Globalization.CultureInfo]::InvariantCulture) }
    $limitText = 'every candidate group read'
    if ($limited) { $limitText = "LIMITED by -MaxGroups to $($toRead.Count) of $($candidates.Count) candidate groups, so discovery is NOT complete" }
    Write-Host "Governance probe: PIM for Groups by group id ($limitText): $($toRead.Count) group(s) in $($seconds.ToString('0.0', [System.Globalization.CultureInfo]::InvariantCulture)) s, $rate read(s) per second."
    Write-Host "Governance probe: eligibility instances: $(Format-ProbeTally $eligTally); groups with an eligible assignment $($elig.GroupsWith); by accessId: $(Format-ProbeCount $elig.AccessId); by memberType: $(Format-ProbeCount $elig.MemberType); without a readable principal id $($elig.PrincipalNoId)."
    Write-Host "Governance probe: assignment instances: $(Format-ProbeTally $assignTally); groups with an assignment $($assign.GroupsWith), with a time-bound one $($assign.GroupsWithTimeBound); time-bound $($assign.TimeBound), permanent $($assign.Permanent); by accessId: $(Format-ProbeCount $assign.AccessId); by memberType: $(Format-ProbeCount $assign.MemberType); by assignmentType: $(Format-ProbeCount $assign.AssignmentType); distinct principals in either list $($foundByGroup.Count)."
    $shown = 0
    foreach ($failed in $failedGroups) {
        $shown++
        if ($shown -gt $maxFailedGroupsShown) { break }
        Write-Host "Governance probe: candidate group whose PIM reads did not complete ($shown of $($failedGroups.Count)): $failed."
    }
    Write-Host "Governance probe: candidate groups counted as not PIM-capable (mail-enabled security groups whose PIM lists Graph refused with 400) $($notPimCapable.Count); other PIM reads not complete $unsettledReads."

    # -- Does Graph say which principals are groups? One eligibility list with $expand=principal --
    $step = 'expand'
    if ($eligibleGroups.Count -gt 0) {
        $principalTypes = @{}
        $read = Read-ProbeList -Uri "$pimBase/eligibilityScheduleInstances?`$filter=groupId eq '$($eligibleGroups[0])'&`$expand=principal" -OnItem {
            param($instance)
            Add-ProbeCount $principalTypes (Get-ProbeValue (Get-ProbeValue $instance 'principal') '@odata.type')
        }
        Write-Host "Governance probe: eligibility instances with expand=principal (first PIM group): $(Format-ProbeRead $read); principals by type: $(Format-ProbeCount $principalTypes)."
    } else {
        Write-Host 'Governance probe: eligibility instances with expand=principal: not read (no group with an eligible assignment was found).'
    }

    # -- The completeness cross-check: each sampled principal's OWN lists against what the group-by-group read found for it --
    $step = 'cross-check'
    $sample = @($foundByGroup.Keys | Sort-Object | Select-Object -First $PrincipalSample)
    $cross = @{ Principals = 0; BothWays = 0; MissedByGroupRead = 0; MissedNonCandidate = 0; OnlyByGroupRead = 0; Unreadable = 0 }
    $crossTally = Get-EmptyProbeTally
    foreach ($principal in $sample) {
        $own = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $readOk = $true
        foreach ($list in 'eligibilityScheduleInstances', 'assignmentScheduleInstances') {
            $read = Read-ProbeList -Uri "$pimBase/$list`?`$filter=principalId eq '$principal'" -OnItem {
                param($instance)
                # A permanent assignment is ordinary membership, which neither side counts.
                if ($list -eq 'assignmentScheduleInstances' -and $null -eq (Get-ProbeValue $instance 'endDateTime')) { return }
                $gid = Get-ProbeId (Get-ProbeValue $instance 'groupId')
                if ($gid -ne '') { [void]$own.Add($gid) }
            }
            Add-ProbeOutcome $crossTally $read
            if ($read.Outcome -ne 'complete') { $readOk = $false }
        }
        if (-not $readOk) { $cross.Unreadable++; continue }
        $cross.Principals++
        $byGroup = $foundByGroup[$principal]
        foreach ($gid in $own) {
            if ($byGroup.Contains($gid)) { $cross.BothWays++ }
            elseif ($candidateSet.Contains($gid)) { $cross.MissedByGroupRead++ }
            else { $cross.MissedNonCandidate++ }
        }
        foreach ($gid in $byGroup) { if (-not $own.Contains($gid)) { $cross.OnlyByGroupRead++ } }
    }
    $verdict = 'complete for the sample'
    if ($cross.MissedByGroupRead + $cross.MissedNonCandidate -gt 0 -or $cross.Unreadable -gt 0 -or $limited -or $groupsRead.Outcome -ne 'complete' -or $unsettledReads -gt 0) { $verdict = 'NOT shown complete' }
    Write-Host "Governance probe: cross-check by principal id: $(Format-ProbeTally $crossTally); principals compared $($cross.Principals) of $($sample.Count) sampled ($($cross.Unreadable) not readable); groups found both ways $($cross.BothWays); groups in a principal's own list that the group-by-group read did not find: $($cross.MissedByGroupRead) candidate, $($cross.MissedNonCandidate) not in the candidate set; groups found only by the group-by-group read $($cross.OnlyByGroupRead); discovery $verdict."

    # -- Which groups hold a directory role (a PIM-for-Groups eligible member of such a group reaches the role on activation) --
    $step = 'role-groups'
    $roleGroups = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $roleTally = Get-EmptyProbeTally
    $roleMemberType = @{}
    foreach ($list in 'roleEligibilityScheduleInstances', 'roleAssignmentScheduleInstances') {
        $read = Read-ProbeList -Uri "v1.0/roleManagement/directory/$list`?`$select=principalId,memberType" -OnItem {
            param($instance)
            Add-ProbeCount $roleMemberType (Get-ProbeValue $instance 'memberType')
            $principal = Get-ProbeId (Get-ProbeValue $instance 'principalId')
            if ($principal -ne '' -and $candidateSet.Contains($principal)) { [void]$roleGroups.Add($principal) }
        }
        Add-ProbeOutcome $roleTally $read
    }
    $roleGroupsEligible = @($roleGroups | Where-Object { $eligibleGroups.Contains($_) }).Count
    Write-Host "Governance probe: directory role schedule instances: $(Format-ProbeTally $roleTally); by memberType: $(Format-ProbeCount $roleMemberType); candidate groups that hold a directory role $($roleGroups.Count), of which with a PIM-for-Groups eligible assignment $roleGroupsEligible."

    # -- Activation approvers: directory-role policies, then the policies of every group with an eligible assignment --
    $step = 'approvers'
    $dirTypes = @{}; $dirFacts = @{ Required = 0; NotRequired = 0; RequiredNoApprover = 0; NoRules = 0 }
    $read = Read-ProbeList -Uri "v1.0/policies/roleManagementPolicies?`$filter=scopeId eq '/' and scopeType eq 'DirectoryRole'&`$expand=rules" -OnItem { param($policy) Add-ProbeApproverCount -Policy $policy -Types $dirTypes -Facts $dirFacts }
    Write-Host "Governance probe: directory-role policies: $(Format-ProbeRead $read); approval required $($dirFacts.Required) (of which with no approver named $($dirFacts.RequiredNoApprover)), not required $($dirFacts.NotRequired), without a rules list $($dirFacts.NoRules); approvers by type: $(Format-ProbeCount $dirTypes)."
    $grpTypes = @{}; $grpFacts = @{ Required = 0; NotRequired = 0; RequiredNoApprover = 0; NoRules = 0 }
    $grpTally = Get-EmptyProbeTally
    foreach ($groupId in $eligibleGroups) {
        $read = Read-ProbeList -Uri "v1.0/policies/roleManagementPolicies?`$filter=scopeId eq '$groupId' and scopeType eq 'Group'&`$expand=rules" -OnItem { param($policy) Add-ProbeApproverCount -Policy $policy -Types $grpTypes -Facts $grpFacts }
        Add-ProbeOutcome $grpTally $read
    }
    Write-Host "Governance probe: group policies (groups with an eligible assignment): $(Format-ProbeTally $grpTally); approval required $($grpFacts.Required) (of which with no approver named $($grpFacts.RequiredNoApprover)), not required $($grpFacts.NotRequired), without a rules list $($grpFacts.NoRules); approvers by type: $(Format-ProbeCount $grpTypes)."

    # -- Access reviews: definitions, their instances, and for in-progress instances the contacted reviewers and the decisions --
    $step = 'access-reviews'
    $definitions = [System.Collections.Generic.List[string]]::new()
    $defStatus = @{}
    $read = Read-ProbeList -Uri 'v1.0/identityGovernance/accessReviews/definitions?$select=id,status' -OnItem {
        param($definition)
        Add-ProbeCount $defStatus (Get-ProbeValue $definition 'status')
        $id = Get-ProbeId (Get-ProbeValue $definition 'id')
        if ($id -ne '') { $definitions.Add($id) }
    }
    Write-Host "Governance probe: access review definitions: $(Format-ProbeRead $read); by status: $(Format-ProbeCount $defStatus)."
    $instTally = Get-EmptyProbeTally
    $instStatus = @{}
    $inProgress = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($definitionId in @($definitions | Select-Object -First $ReviewDefinitionLimit)) {
        $read = Read-ProbeList -Uri "v1.0/identityGovernance/accessReviews/definitions/$definitionId/instances?`$select=id,status" -OnItem {
            param($instance)
            $status = Get-ProbeValue $instance 'status'
            Add-ProbeCount $instStatus $status
            $id = Get-ProbeId (Get-ProbeValue $instance 'id')
            if ($id -ne '' -and [string]$status -eq 'InProgress') { $inProgress.Add(@{ Definition = $definitionId; Instance = $id }) }
        }
        Add-ProbeOutcome $instTally $read
    }
    Write-Host "Governance probe: access review instances (of up to $ReviewDefinitionLimit definitions): $(Format-ProbeTally $instTally); by status: $(Format-ProbeCount $instStatus)."
    $revTally = Get-EmptyProbeTally; $decTally = Get-EmptyProbeTally
    $reviewerFacts = @{ WithUpn = 0; WithoutUpn = 0 }
    $decisionTypes = @{}
    foreach ($pair in @($inProgress | Select-Object -First $ReviewInstanceSample)) {
        $instanceBase = "v1.0/identityGovernance/accessReviews/definitions/$($pair.Definition)/instances/$($pair.Instance)"
        $read = Read-ProbeList -Uri "$instanceBase/contactedReviewers" -OnItem {
            param($reviewer)
            if ([string]::IsNullOrWhiteSpace([string](Get-ProbeValue $reviewer 'userPrincipalName'))) { $reviewerFacts.WithoutUpn++ } else { $reviewerFacts.WithUpn++ }
        }
        Add-ProbeOutcome $revTally $read
        $read = Read-ProbeList -Uri "$instanceBase/decisions?`$select=id,principal" -OnItem {
            param($decision)
            Add-ProbeCount $decisionTypes (Get-ProbeValue (Get-ProbeValue $decision 'principal') '@odata.type')
        }
        Add-ProbeOutcome $decTally $read
    }
    Write-Host "Governance probe: contacted reviewers (in-progress instances, up to $ReviewInstanceSample): $(Format-ProbeTally $revTally); with a principal name $($reviewerFacts.WithUpn), without $($reviewerFacts.WithoutUpn)."
    Write-Host "Governance probe: decisions (same instances): $(Format-ProbeTally $decTally); principals by type: $(Format-ProbeCount $decisionTypes)."

    # -- Access packages: delivered assignments with their target --
    $step = 'access-packages'
    $subjectTypes = @{}
    $targetFacts = @{ WithObjectId = 0; WithoutObjectId = 0 }
    $read = Read-ProbeList -Uri "v1.0/identityGovernance/entitlementManagement/assignments?`$filter=state eq 'Delivered'&`$expand=target" -OnItem {
        param($assignment)
        $target = Get-ProbeValue $assignment 'target'
        Add-ProbeCount $subjectTypes (Get-ProbeValue $target 'subjectType')
        if ((Get-ProbeId (Get-ProbeValue $target 'objectId')) -eq '') { $targetFacts.WithoutObjectId++ } else { $targetFacts.WithObjectId++ }
    }
    Write-Host "Governance probe: access package assignments (Delivered): $(Format-ProbeRead $read); targets by subjectType: $(Format-ProbeCount $subjectTypes); with an object id $($targetFacts.WithObjectId), without $($targetFacts.WithoutObjectId)."
    Write-Host 'Governance probe: finished.'
}
catch {
    Write-Host "Governance probe stopped at the $step step ($($_.Exception.GetType().Name)). Nothing more was run."
    Write-Host 'The error message is not printed, because a message can name the environment or a person; run that step by hand to read it.'
    $exitCode = 1
}
finally {
    try { & $Disconnect *>$null } catch { $null = $_ }
}
if ($exitCode -ne 0) { exit $exitCode }
