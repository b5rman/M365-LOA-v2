#Requires -Version 7.0
<#
.SYNOPSIS
    First-run probe of Intune app protection (MAM) reads: runs the reads a MAM collector needs against a real tenant and prints counts and
    Microsoft's own type labels.
.DESCRIPTION
    Scenarios 260 (Business Premium to Business Standard) and 255 (E3 to E1) remove Intune. Intune app protection works without device enrollment
    (MAM without enrollment), so zero enrolled devices does not prove Intune unused. Before a collector reads app-protection policies, ONE real run
    settles what the documentation does not: whether the token carries DeviceManagementApps.Read.All, how Graph answers when it does not (the 403
    body's shape), whether the v1.0 managedAppPolicies list returns every policy type the per-type collections hold (and whether Windows app
    protection, a beta-only type, appears in it), how an empty collection looks (an empty value or no value at all), whether assignments can be
    expanded on the list, and whether a managedAppRegistrations list carries the policies applied to each registration. The tenant owner runs it;
    nothing in the repository runs it for him.

    WHAT IT CALLS. Connect-LOA's own calls first, with -SkipEXO (no Exchange Online), KeepHashedUPNs $true (the report privacy setting is never read
    or changed), NoExcel $true and AutoInstallModules $false: it signs in with the app registration's certificate from LOA-Connection.json (found the
    same way as for Invoke-M365LOA.ps1) and reads the organization record. After that only GET requests under /deviceAppManagement, through
    Invoke-GraphWithRetry, each list read to its last page:
      - v1.0 and beta managedAppPolicies (the union list);
      - beta iosManagedAppProtections, androidManagedAppProtections, targetedManagedAppConfigurations, windowsInformationProtectionPolicies and
        mdmWindowsInformationProtectionPolicies with $expand=assignments, and beta defaultManagedAppProtections (no assignments): beta, because
        only the beta assignment target documents the filter properties (deviceAndAppManagementAssignmentFilterType and ...FilterId), which the
        collector reads from the same lists;
      - beta windowsManagedAppProtections with $expand=assignments (Windows app protection has no v1.0 collection);
      - when an expand is refused, the plain list, then each policy's own assignments, at most -AssignmentPolicyLimit policies per collection;
      - v1.0 managedAppRegistrations with $expand=appliedPolicies; when that is refused, the plain list, then the applied policies of at most
        -RegistrationSample registrations.
    Nothing is created, patched or deleted. It never calls Set-MgRequestContext.

    FILES. The tool writes no file. The Graph module keeps its usual token cache, as for every audit run.

    WHAT IT PRINTS. Write-Host lines only, each starting "MAM probe:":
      - the PowerShell and Microsoft.Graph.Authentication versions;
      - the authentication type and, for the token's roles, how many there are and yes/no for DeviceManagementApps.Read.All,
        DeviceManagementApps.ReadWrite.All and DeviceManagementManagedDevices.Read.All (no other role is named);
      - per read: complete or how it ended (refused, failed, page cap, a next link repeated), pages and items read, pages that had no value key and
        pages whose value was empty; for a failed page its number, the HTTP status, the error code, the key names of the error and inner error
        objects, and yes/no for whether the body names the DeviceManagementApps scope, says "not authorized" and nests a second JSON document;
      - per policy collection: items by @odata.type, isAssigned true/false/absent, assignment targets by @odata.type, the number of distinct
        target groups and of assignments that carry an assignment filter, and how the assignments were read (expanded, per policy, or not read);
      - per policy collection, over every assignment target seen: how many have NO assignment filter type key, how many carry one whose value is
        none, include or exclude (any other value is counted as (other)), and how many carry a filter id (yes) or none (no) -- never the id itself;
      - the union lists by @odata.type, and for each per-type collection its count beside the union's count of the same type;
      - registrations by @odata.type, the number of distinct users and of registrations without a user, and how many carry at least one applied
        policy (all of them when the expand works, otherwise a sample) with the applied policies by @odata.type.
    An @odata.type or error code is Microsoft's own label and is printed in quotes, cut down to printable ASCII and 64 characters; a value holding
    an '@', a '/' or a '\' is printed as (not a label). NOTHING ELSE leaves the tool: no policy, group, user, app, device or tenant name or id, no
    date, no link, no error message. A refused or failed read is never shown as zero items: what is not shown as read was not read.

    HOW TO RUN IT. Run it once BEFORE DeviceManagementApps.Read.All is granted (every read should be refused; that prints the 403 body's shape),
    then grant the application permission with admin consent and run it again in a NEW PowerShell window (a fresh sign-in gets a fresh token;
    a new grant can take a few minutes to reach the token). Paste both outputs back.
.PARAMETER AssignmentPolicyLimit
    When an $expand=assignments is refused, the most policies per collection whose assignments are read one by one. Default 100.
.PARAMETER RegistrationSample
    When an $expand=appliedPolicies is refused, the most registrations whose applied policies are read one by one. Default 25.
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
.OUTPUTS
    None. Exit code 0 when the run finished (whatever it found), 1 when the connection or a step outside the reads failed.
.EXAMPLE
    pwsh -NoProfile -File .\tools\Invoke-MamPolicyProbe.ps1
#>
[CmdletBinding()]
param(
    [ValidateRange(1, 1000)]
    [int]$AssignmentPolicyLimit = 100,
    [ValidateRange(1, 500)]
    [int]$RegistrationSample = 25,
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
    }
)

Set-StrictMode -Version Latest

$repoRoot = Split-Path -Parent $PSScriptRoot
foreach ($moduleName in 'Helpers', 'Connection') {
    Import-Module (Join-Path (Join-Path $repoRoot 'modules') "$moduleName.psm1") -Force -DisableNameChecking -ErrorAction Stop
}

# The most pages one list read follows. A real tenant's policy lists are a page or two; registrations can be many pages. The cap only stops a
# runaway next-link chain, and a read that hits it is reported as such, never as complete.
$maxPagesPerRead = 2000
$scopeNames = @('DeviceManagementApps.Read.All', 'DeviceManagementApps.ReadWrite.All', 'DeviceManagementManagedDevices.Read.All')

# The per-type policy collections. Type is the @odata.type the union list uses for the same policies; Assignments says whether the type has an
# assignments relationship. Windows app protection exists only in beta.
$policyCollections = @(
    @{ Name = 'iosManagedAppProtections'; Version = 'beta'; Type = '#microsoft.graph.iosManagedAppProtection'; Assignments = $true }
    @{ Name = 'androidManagedAppProtections'; Version = 'beta'; Type = '#microsoft.graph.androidManagedAppProtection'; Assignments = $true }
    @{ Name = 'defaultManagedAppProtections'; Version = 'beta'; Type = '#microsoft.graph.defaultManagedAppProtection'; Assignments = $false }
    @{ Name = 'targetedManagedAppConfigurations'; Version = 'beta'; Type = '#microsoft.graph.targetedManagedAppConfiguration'; Assignments = $true }
    @{ Name = 'windowsInformationProtectionPolicies'; Version = 'beta'; Type = '#microsoft.graph.windowsInformationProtectionPolicy'; Assignments = $true }
    @{ Name = 'mdmWindowsInformationProtectionPolicies'; Version = 'beta'; Type = '#microsoft.graph.mdmWindowsInformationProtectionPolicy'; Assignments = $true }
    @{ Name = 'windowsManagedAppProtections'; Version = 'beta'; Type = '#microsoft.graph.windowsManagedAppProtection'; Assignments = $true }
)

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
    if ($null -eq $Object) { return $false }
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
    if ($null -eq $Object -or $Object -is [string]) { return @() }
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

function Get-ProbeFailure {
    # What a failed read may print: the status, the error code label, key NAMES and three yes/no facts. Never the message or any value.
    param([System.Management.Automation.ErrorRecord]$ErrorRecord)
    $failure = [ordered]@{ Status = $null; ExceptionType = $ErrorRecord.Exception.GetType().Name; BodySource = 'none'; BodyLength = 0; JsonStart = -1; Embedded = $false; Code = '(none)'; ErrorKeys = @(); InnerKeys = @(); BodyRead = $false; NamesScope = $false; NotAuthorized = $false; NestedJson = $false }
    $response = $null
    try { $response = $ErrorRecord.Exception.Response } catch { $response = $null }
    if ($null -ne $response) {
        try { $failure.Status = [int]$response.StatusCode } catch { $failure.Status = $null }
    }
    # The SDK puts the response body in ErrorDetails; when it does not, the exception message may carry it. Which one was read is printed.
    $body = $null
    if ($ErrorRecord.ErrorDetails -and $ErrorRecord.ErrorDetails.Message) {
        $body = [string]$ErrorRecord.ErrorDetails.Message
        $failure.BodySource = 'error details'
    } elseif ($ErrorRecord.Exception.Message) {
        $body = [string]$ErrorRecord.Exception.Message
        $failure.BodySource = 'exception message'
    }
    if ($body) {
        $failure.BodyLength = $body.Length
        $failure.NamesScope = $body -match 'DeviceManagementApps\.Read(Write)?\.All'
        $failure.NotAuthorized = $body -match 'not authorized'
        # The SDK can put text before the JSON body; when the whole text is not JSON, the span from the first '{' to the last '}' is tried, and
        # where it starts is printed (a character offset, never the text).
        $json = $body
        $first = $body.IndexOf('{')
        $last = $body.LastIndexOf('}')
        $failure.JsonStart = $first
        try {
            try { $parsed = $body | ConvertFrom-Json -AsHashtable -ErrorAction Stop }
            catch {
                if ($first -lt 0 -or $last -le $first) { throw }
                $json = $body.Substring($first, $last - $first + 1)
                $parsed = $json | ConvertFrom-Json -AsHashtable -ErrorAction Stop
                $failure.Embedded = $true
            }
            $failure.BodyRead = $true
            $errorObject = Get-ProbeValue $parsed 'error'
            if ($null -ne $errorObject) {
                $failure.ErrorKeys = Get-ProbeKeyName $errorObject
                $failure.Code = Format-ProbeLabel (Get-ProbeValue $errorObject 'code')
                $failure.InnerKeys = Get-ProbeKeyName (Get-ProbeValue $errorObject 'innerError')
                $message = [string](Get-ProbeValue $errorObject 'message')
                $failure.NestedJson = $message.TrimStart().StartsWith('{')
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
    $read = [ordered]@{ Outcome = 'complete'; Pages = 0; Items = 0; NoValuePages = 0; NoValueShapes = [System.Collections.Generic.List[string]]::new(); EmptyValuePages = 0; FailedPage = 0; Failure = $null }
    $next = $Uri
    $previous = $null
    while ($next) {
        if ($read.Pages -ge $maxPagesPerRead) { $read.Outcome = 'page-cap'; break }
        if ($next -eq $previous) { $read.Outcome = 'repeated-link'; break }
        $previous = $next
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
            $read.NoValuePages++
            # What came back instead: the .NET type and the key names (schema names; anything else is masked), never a value.
            $typeName = '(null)'
            if ($null -ne $page) { $typeName = $page.GetType().Name }
            $keyNames = @(Get-ProbeKeyName $page | ForEach-Object { if ($_ -match '^[A-Za-z0-9@._-]{1,64}$') { $_ } else { '(not a label)' } })
            $read.NoValueShapes.Add("$typeName [$($keyNames -join ',')]")
        } else {
            $items = @(Get-ProbeValue $page 'value')
            if ($items.Count -eq 0) { $read.EmptyValuePages++ }
            foreach ($item in $items) {
                $read.Items++
                & $OnItem $item
            }
        }
        $next = [string](Get-ProbeValue $page '@odata.nextLink')
    }
    return $read
}

function Format-ProbeRead {
    param([System.Collections.IDictionary]$Read)
    $shape = "$($Read.Pages) page(s), $($Read.Items) item(s), $($Read.NoValuePages) page(s) without a value key, $($Read.EmptyValuePages) page(s) with an empty value"
    if ($Read.NoValueShapes.Count -gt 0) { $shape += " (pages without a value key came back as: $(($Read.NoValueShapes | Select-Object -Unique) -join '; '))" }
    switch ($Read.Outcome) {
        'complete' { return "read complete: $shape" }
        'page-cap' { return "NOT complete, stopped at the page cap of $maxPagesPerRead`: $shape" }
        'repeated-link' { return "NOT complete, the next link repeated itself: $shape" }
        default {
            $f = $Read.Failure
            $status = 'no HTTP status'
            if ($null -ne $f.Status) { $status = "status $($f.Status)" }
            $yesNo = { param($b) if ($b) { 'yes' } else { 'no' } }
            $body = "body read from $($f.BodySource) ($($f.BodyLength) characters, first '{' at $($f.JsonStart)), no JSON found in it"
            if ($f.BodyRead) {
                $where = 'the whole body is JSON'
                if ($f.Embedded) { $where = "JSON found inside the text from character $($f.JsonStart) of $($f.BodyLength)" }
                $body = "body read from $($f.BodySource), $where, error code $($f.Code), error keys [$($f.ErrorKeys -join ',')], inner error keys [$($f.InnerKeys -join ',')]"
            }
            return "NOT complete, $($Read.Outcome) at page $($Read.FailedPage) after $($Read.Pages) page(s) and $($Read.Items) item(s): $status, exception $($f.ExceptionType), $body; names the DeviceManagementApps scope: $(& $yesNo $f.NamesScope); says not authorized: $(& $yesNo $f.NotAuthorized); nests a JSON message: $(& $yesNo $f.NestedJson)"
        }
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

# One try block, as in the audit-log probe: a step that throws ends the run with a fixed line naming the step and the exception TYPE, never its
# message (a connection error can carry the tenant). Each read catches its own failure and reports it as a read outcome instead.
$exitCode = 0
$step = 'connect'
try {
    Write-Host 'MAM probe: connecting to Microsoft Graph (the connection''s own output is not shown).'
    $null = & $Connect $connectParams 6>$null 3>$null 2>$null

    # After the connection, which is what imports the Graph module.
    $step = 'versions'
    $v = & $Versions
    Write-Host "MAM probe: PowerShell $([string]$v['PowerShell']); Microsoft.Graph.Authentication $([string]$v['GraphAuthentication'])."

    $step = 'context'
    $ctx = & $Context
    $scopes = @($ctx['Scopes'] | ForEach-Object { [string]$_ })
    $scopeFacts = foreach ($scopeName in $scopeNames) {
        $present = 'no'
        if ($scopes -contains $scopeName) { $present = 'yes' }
        "$scopeName $present"
    }
    Write-Host "MAM probe: connected; authentication type $(Format-ProbeLabel $ctx['AuthType']); the token carries $($scopes.Count) role(s); $($scopeFacts -join '; ')."

    $step = 'union'
    $unionCounts = @{}
    foreach ($version in 'v1.0', 'beta') {
        $counts = @{}
        $unionCounts[$version] = $counts
        $read = Read-ProbeList -Uri "$version/deviceAppManagement/managedAppPolicies" -OnItem { param($item) Add-ProbeCount $counts (Get-ProbeValue $item '@odata.type') }
        Write-Host "MAM probe: $version managedAppPolicies: $(Format-ProbeRead $read); by type: $(Format-ProbeCount $counts)."
        if ($read.Outcome -ne 'complete') { $unionCounts[$version] = $null }
    }

    $step = 'collections'
    foreach ($collection in $policyCollections) {
        $typeCounts = @{}
        $targetCounts = @{}
        $assigned = @{ 'true' = 0; 'false' = 0; 'absent' = 0 }
        $groups = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $state = @{ Filtered = 0; Ids = [System.Collections.Generic.List[string]]::new(); KeyAbsent = 0; Kinds = @{ none = 0; include = 0; exclude = 0; '(other)' = 0 }; IdYes = 0; IdNo = 0 }
        $countAssignment = {
            param($assignment)
            $target = Get-ProbeValue $assignment 'target'
            Add-ProbeCount $targetCounts (Get-ProbeValue $target '@odata.type')
            $groupId = [string](Get-ProbeValue $target 'groupId')
            if ($groupId) { [void]$groups.Add($groupId) }
            $filterType = [string](Get-ProbeValue $target 'deviceAndAppManagementAssignmentFilterType')
            if ($filterType -and $filterType -ne 'none') { $state.Filtered++ }
            # The filter facts the collector reads: whether the type key is there, its value only when it is one of the three Microsoft names, whether an id is there.
            if (-not (Test-ProbeKey $target 'deviceAndAppManagementAssignmentFilterType')) {
                $state.KeyAbsent++
            } else {
                $valueLabel = $filterType.Trim().ToLowerInvariant()
                if (-not $state.Kinds.ContainsKey($valueLabel) -or $valueLabel -eq '(other)') { $valueLabel = '(other)' }
                $state.Kinds[$valueLabel]++
            }
            if ([string](Get-ProbeValue $target 'deviceAndAppManagementAssignmentFilterId')) { $state.IdYes++ } else { $state.IdNo++ }
        }
        $onPolicy = {
            param($item)
            Add-ProbeCount $typeCounts (Get-ProbeValue $item '@odata.type')
            if (Test-ProbeKey $item 'isAssigned') {
                if ((Get-ProbeValue $item 'isAssigned') -eq $true) { $assigned['true']++ } else { $assigned['false']++ }
            } else { $assigned['absent']++ }
            $id = [string](Get-ProbeValue $item 'id')
            if ($id) { $state.Ids.Add($id) }
            if (Test-ProbeKey $item 'assignments') {
                foreach ($assignment in @(Get-ProbeValue $item 'assignments')) { & $countAssignment $assignment }
            }
        }
        $base = "$($collection.Version)/deviceAppManagement/$($collection.Name)"
        $how = 'not applicable'
        if ($collection.Assignments) {
            $read = Read-ProbeList -Uri "$base`?`$expand=assignments" -OnItem $onPolicy
            $how = 'expanded on the list'
            if ($read.Outcome -eq 'failed' -and $read.Pages -eq 0) {
                Write-Host "MAM probe: $($collection.Version) $($collection.Name) with expanded assignments: $(Format-ProbeRead $read); reading the plain list instead."
                $typeCounts.Clear(); $targetCounts.Clear(); $groups.Clear(); $state.Filtered = 0; $state.Ids.Clear()
                $state.KeyAbsent = 0; $state.IdYes = 0; $state.IdNo = 0; foreach ($valueLabel in @($state.Kinds.Keys)) { $state.Kinds[$valueLabel] = 0 }
                $assigned['true'] = 0; $assigned['false'] = 0; $assigned['absent'] = 0
                $read = Read-ProbeList -Uri $base -OnItem $onPolicy
                $how = 'not read'
                if ($read.Outcome -eq 'complete') {
                    $perPolicy = [ordered]@{ Read = 0; Failed = 0 }
                    foreach ($policyId in @($state.Ids | Select-Object -First $AssignmentPolicyLimit)) {
                        $assignmentRead = Read-ProbeList -Uri "$base/$policyId/assignments" -OnItem $countAssignment
                        if ($assignmentRead.Outcome -eq 'complete') { $perPolicy.Read++ } else { $perPolicy.Failed++ }
                    }
                    $how = "read per policy: $($perPolicy.Read) complete, $($perPolicy.Failed) not complete, $([math]::Max(0, $state.Ids.Count - $AssignmentPolicyLimit)) beyond the limit"
                }
            }
        } else {
            $read = Read-ProbeList -Uri $base -OnItem $onPolicy
        }
        if ($read.Outcome -ne 'complete') { $how = 'not read' }
        $line = "MAM probe: $($collection.Version) $($collection.Name): $(Format-ProbeRead $read); by type: $(Format-ProbeCount $typeCounts); isAssigned true $($assigned['true']), false $($assigned['false']), absent $($assigned['absent'])"
        if ($read.Pages -eq 0 -and $read.Outcome -ne 'complete') {
            $line = "MAM probe: $($collection.Version) $($collection.Name): $(Format-ProbeRead $read)"
        } elseif ($collection.Assignments) {
            $line += "; assignments $how; targets by type: $(Format-ProbeCount $targetCounts); distinct target groups $($groups.Count); assignments with a filter $($state.Filtered); filter type key absent $($state.KeyAbsent), none $($state.Kinds['none']), include $($state.Kinds['include']), exclude $($state.Kinds['exclude']), (other) $($state.Kinds['(other)']); filter id present yes $($state.IdYes), no $($state.IdNo)"
        }
        Write-Host "$line."
        $unionVersion = $unionCounts[$collection.Version]
        if ($read.Outcome -eq 'complete' -and $null -ne $unionVersion) {
            $typeLabel = Format-ProbeLabel $collection.Type
            $inUnion = 0
            if ($unionVersion.ContainsKey($typeLabel)) { $inUnion = $unionVersion[$typeLabel] }
            Write-Host "MAM probe: $($collection.Version) $($collection.Name) holds $($read.Items); the $($collection.Version) union list holds $inUnion of type $typeLabel."
        }
    }

    $step = 'registrations'
    $registrationTypes = @{}
    $appliedTypes = @{}
    $users = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $reg = @{ NoUser = 0; WithApplied = 0; ExpandSeen = 0; Ids = [System.Collections.Generic.List[string]]::new() }
    $onRegistration = {
        param($item)
        Add-ProbeCount $registrationTypes (Get-ProbeValue $item '@odata.type')
        $userId = [string](Get-ProbeValue $item 'userId')
        if ($userId) { [void]$users.Add($userId) } else { $reg.NoUser++ }
        $id = [string](Get-ProbeValue $item 'id')
        if ($id) { $reg.Ids.Add($id) }
        if (Test-ProbeKey $item 'appliedPolicies') {
            $reg.ExpandSeen++
            $applied = @(Get-ProbeValue $item 'appliedPolicies')
            if ($applied.Count -gt 0) { $reg.WithApplied++ }
            foreach ($policy in $applied) { Add-ProbeCount $appliedTypes (Get-ProbeValue $policy '@odata.type') }
        }
    }
    $registrationBase = 'v1.0/deviceAppManagement/managedAppRegistrations'
    $read = Read-ProbeList -Uri "$registrationBase`?`$expand=appliedPolicies" -OnItem $onRegistration
    $appliedHow = "expanded on the list: $($reg.WithApplied) of $($read.Items) registration(s) carry at least one applied policy; $($reg.ExpandSeen) carried the appliedPolicies key"
    if ($read.Outcome -eq 'failed' -and $read.Pages -eq 0) {
        Write-Host "MAM probe: v1.0 managedAppRegistrations with expanded applied policies: $(Format-ProbeRead $read); reading the plain list instead."
        $registrationTypes.Clear(); $users.Clear(); $reg.NoUser = 0; $reg.WithApplied = 0; $reg.ExpandSeen = 0; $reg.Ids.Clear()
        $read = Read-ProbeList -Uri $registrationBase -OnItem $onRegistration
        $appliedHow = 'not read'
        if ($read.Outcome -eq 'complete') {
            $sample = [ordered]@{ Read = 0; WithApplied = 0; Failed = 0 }
            foreach ($registrationId in @($reg.Ids | Select-Object -First $RegistrationSample)) {
                $policiesSeen = @{ Seen = 0 }
                $sampleRead = Read-ProbeList -Uri "$registrationBase/$registrationId/appliedPolicies" -OnItem { param($policy) $policiesSeen.Seen++; Add-ProbeCount $appliedTypes (Get-ProbeValue $policy '@odata.type') }
                if ($sampleRead.Outcome -ne 'complete') { $sample.Failed++; continue }
                $sample.Read++
                if ($policiesSeen.Seen -gt 0) { $sample.WithApplied++ }
            }
            $appliedHow = "read per registration for a sample: $($sample.WithApplied) of $($sample.Read) sampled registration(s) carry at least one applied policy, $($sample.Failed) sample read(s) not complete"
        }
    }
    if ($read.Outcome -ne 'complete') { $appliedHow = 'not read' }
    if ($read.Pages -eq 0 -and $read.Outcome -ne 'complete') {
        Write-Host "MAM probe: v1.0 managedAppRegistrations: $(Format-ProbeRead $read)."
    } else {
        Write-Host "MAM probe: v1.0 managedAppRegistrations: $(Format-ProbeRead $read); by type: $(Format-ProbeCount $registrationTypes); distinct users $($users.Count); registrations without a user $($reg.NoUser); applied policies $appliedHow; applied policies by type: $(Format-ProbeCount $appliedTypes)."
    }
    Write-Host 'MAM probe: finished.'
}
catch {
    Write-Host "MAM probe stopped at the $step step ($($_.Exception.GetType().Name)). Nothing more was run."
    Write-Host 'The error message is not printed, because a message can name the environment or a person; run that step by hand to read it.'
    $exitCode = 1
}
finally {
    try { & $Disconnect *>$null } catch { $null = $_ }
}
if ($exitCode -ne 0) { exit $exitCode }
