# AuditLogCollection.psm1 - Power Apps, Power Automate and Copilot activity from the Purview unified audit log
#
# Collects per-user usage evidence that the Microsoft 365 usage reports do not carry, from the Microsoft Purview unified
# audit log through the Microsoft Graph Audit Search API (security/auditLog/queries, application permission). A run
# submits its asynchronous searches early and drains them late, aggregating per user while paging. Per user only counts,
# dates and Copilot host names are kept: no resource name, URL, thread or message id, or app name is copied into the
# profile.
#
# Three families, one asynchronous search per weekly slice each:
#   powerapps  record type powerAppsApp   canvas-app launches ("Launched app")
#   flow       record type microsoftFlow  flow create / edit / permission events (no runs, no action executions)
#   copilot    operations CopilotInteraction plus the Copilot Studio Bot* authoring operations
#
# The window follows the run's -ReportPeriod (D7 / D30 / D90 / D180) and never exceeds the 180 days Audit (Standard)
# keeps. It is cut into consecutive 7-day slices counted from the window's start (the newest is the shorter one when the
# window is not a multiple of 7), and the slices are handled newest first, so a run that cannot finish has submitted the
# most recent weeks first. Each is searched on its own, because a single search stops at its record-count limit (baseline
# 1,000,000 records) and a busy tenant can reach that in one week of Copilot use. Adjacent slices share their boundary
# instant, so a record stamped exactly on it can come back from two searches; the aggregation counts each record id once.
#
# A request body and its display name carry no tenant, user or resource value: the display name is
# "LOA <family> <slice start date>".
#
# Every returned record is classified before it is counted, and only a record whose actor is a user counts (user type
# regular, admin or guest, with a user principal name): system, application and service-principal actors are skipped. A
# record counts at most once, by its id. What reaches the per-user profile is counts, dates and host names. The resource
# names, URLs and thread and message ids in a payload are read to be counted and dropped on the spot. App names (or ids)
# and plugin ids (or names) are held only as distinct-count keys inside the store, which is never returned, logged or
# written; never copied into the profile.
#
# Every Graph call of the lane goes through the private Invoke-AuditLogRequest, which owns attempts, waits and the
# deadline: it calls Invoke-GraphWithRetry with -MaxRetries 0 and under a lowered Graph SDK request context, so
# neither the helper nor the SDK retries or sleeps on its own, and it never starts a request, or a wait, that would
# run past the deadline.
#
# Refs (Microsoft Learn; the facts are section 2 of the design spec, read 2026-10-17; URLs confirmed 2026-10-18):
#   Create auditLogQuery (body properties, recordTypeFilters, operationFilters)
#     https://learn.microsoft.com/graph/api/security-auditcoreroot-post-auditlogqueries
#   List auditLogRecords (paging the records; application permission AuditLogsQuery.Read.All)
#     https://learn.microsoft.com/graph/api/security-auditlogquery-list-records
#   Audit log query service limits (baseline: at least 200 submissions per 24 h, at least 50 queued or running, at least 1,000,000 records per query)
#     https://learn.microsoft.com/graph/throttling-limits#security-audit-log-query-service-limits
#   Audit (Standard) retention of 180 days
#     https://learn.microsoft.com/purview/audit-solutions-overview
#   Turn auditing on or off (Get-AdminAuditLogConfig, UnifiedAuditLogIngestionEnabled)
#     https://learn.microsoft.com/purview/audit-log-enable-disable
#   Power Apps activity logs ("Launched app")
#     https://learn.microsoft.com/power-platform/admin/activity-logging-auditing/activity-logs-power-apps
#   Power Automate activity logs (create / edit / delete / permission events; no runs)
#     https://learn.microsoft.com/power-platform/admin/activity-logging-auditing/activity-logs-power-automate
#   Power Platform activity logs and the per-environment prerequisites
#     https://learn.microsoft.com/power-platform/admin/activity-logging-auditing/activity-logs-overview
#   Audit logs for Copilot and AI applications (CopilotEventData properties)
#     https://learn.microsoft.com/purview/audit-copilot
#   Copilot interaction events schema
#     https://learn.microsoft.com/office/office-365-management-api/copilot-schema
#   Copilot Studio audited events (the channel is the AppHost value)
#     https://learn.microsoft.com/microsoft-copilot-studio/admin-logging-copilot-studio

#Requires -Version 7.0

# The longest window the collector asks for: Audit (Standard) keeps records for 180 days.
$script:AuditLogMaxWindowDays = 180
# The audit's own default period (-ReportPeriod D90): a blank, malformed or zero token reads as this.
$script:AuditLogDefaultWindowDays = 90
# ISO 8601 UTC with whole seconds. Always formatted with the invariant culture: ':' in a .NET custom date format is the
# culture's time separator, and not every culture spells it as a colon.
$script:AuditLogIsoFormat = 'yyyy-MM-ddTHH:mm:ssZ'
$script:AuditLogDateFormat = 'yyyy-MM-dd'

# One definition per family: the single source of truth for the family names (so for the submission order) and for each
# family's search filters. A filter list a family does not use is empty here and left out of its request body.
$script:AuditLogFamilyDefinitions = @(
    [pscustomobject]@{ Name = 'powerapps'; RecordTypeFilters = [string[]]@('powerAppsApp'); OperationFilters = [string[]]@() }
    [pscustomobject]@{ Name = 'flow'; RecordTypeFilters = [string[]]@('microsoftFlow'); OperationFilters = [string[]]@() }
    [pscustomobject]@{
        Name              = 'copilot'
        RecordTypeFilters = [string[]]@()
        OperationFilters  = [string[]]@('CopilotInteraction', 'BotCreate', 'BotUpdateOperation-BotPublish', 'BotUpdateOperation-BotShare', 'BotComponentCreate', 'BotComponentUpdate')
    }
)

# The operation, host and user-type tables that record classification reads. The strings are the ones the design spec names;
# the first real run's probe confirms them as Graph returns them and calibrates the Copilot Studio list (empty until then).
#
# The "Launched app" operation of a canvas app.
$script:AuditLogLaunchOperations = [string[]]@('LaunchPowerApp')
# The Power Automate operations that are a person creating, editing or sharing a flow. Delete, permission-removal and trial
# events, and any operation not listed, classify as 'other' and count nothing.
$script:AuditLogFlowAuthoringOperations = [string[]]@('CreateFlow', 'EditFlow', 'EditPermissions', 'PutPermissions')
# The AppHost values Microsoft documents for Microsoft 365 Copilot interactions, in the documented order.
$script:AuditLogCopilotHostNames = [string[]]@(
    'Bing', 'Teams', 'Outlook', 'Office', 'Word', 'Excel', 'PowerPoint', 'OneNote', 'SharePoint', 'Loop', 'Whiteboard',
    'M365App', 'M365AdminCenter', 'Planner', 'VivaEngage', 'VivaCopilot', 'Stream', 'Assist365', 'VivaGoals', 'DevUI', 'BashTool'
)
# The label the per-user host list shows for a host: its own name, except that Bing and M365App are both Copilot Chat.
$script:AuditLogCopilotHostLabelOverrides = @{ Bing = 'Chat'; M365App = 'Chat' }
# AppHost values that mark a Copilot Studio or Agent Builder channel. Microsoft does not document them, so the list stays
# empty until the first real run's probe has calibrated it.
$script:AuditLogStudioHostNames = [string[]]@()
# The plugin entry that marks Copilot's built-in web search; it is not counted as an enabled plugin.
$script:AuditLogBuiltInPluginName = 'BuiltIn'
$script:AuditLogWebSearchPluginId = 'BingWebSearch'
# The user types of a person. system, application, servicePrincipal, blank and anything else are not people.
$script:AuditLogUserTypes = [string[]]@('regular', 'admin', 'guest')

# Lookups built once from the tables above and from the family definitions, all case-insensitive and ordinal.
$script:AuditLogFamilyNames = [System.Collections.Generic.HashSet[string]]::new([string[]]@($script:AuditLogFamilyDefinitions.Name), [StringComparer]::OrdinalIgnoreCase)
$script:AuditLogLaunchOperationSet = [System.Collections.Generic.HashSet[string]]::new($script:AuditLogLaunchOperations, [StringComparer]::OrdinalIgnoreCase)
$script:AuditLogFlowAuthoringOperationSet = [System.Collections.Generic.HashSet[string]]::new($script:AuditLogFlowAuthoringOperations, [StringComparer]::OrdinalIgnoreCase)
$script:AuditLogUserTypeSet = [System.Collections.Generic.HashSet[string]]::new($script:AuditLogUserTypes, [StringComparer]::OrdinalIgnoreCase)
$script:AuditLogCopilotHostLabels = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($hostTableName in $script:AuditLogCopilotHostNames) {
    $hostTableLabel = $hostTableName
    if ($script:AuditLogCopilotHostLabelOverrides.ContainsKey($hostTableName)) { $hostTableLabel = $script:AuditLogCopilotHostLabelOverrides[$hostTableName] }
    $script:AuditLogCopilotHostLabels.Add($hostTableName, $hostTableLabel)
}
Remove-Variable -Name hostTableName, hostTableLabel -ErrorAction SilentlyContinue
# createdDateTime is read as UTC: an offset is converted and a value without a zone is taken as UTC.
$script:AuditLogParseStyles = [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal

function Get-AuditLogFamilies {
    <#
    .SYNOPSIS
        The audit-log families, in submission order: powerapps, flow, copilot.
    .DESCRIPTION
        One name per output item; wrap the call in @() where a single array is needed. The list comes from the same
        definitions Get-AuditLogQueryBody validates against, so the two cannot drift apart.
    #>
    [CmdletBinding()]
    param()
    foreach ($definition in $script:AuditLogFamilyDefinitions) { $definition.Name }
}

function Get-AuditLogWindow {
    <#
    .SYNOPSIS
        The audit-log search window of a run: how many days back, and its UTC start and end.
    .DESCRIPTION
        ReportPeriod is the audit's 'D<days>' token (D7 / D30 / D90 / D180). The window ends at Now and reaches back
        that many days, never more than 180 (what Audit (Standard) retains): a longer token such as D365 is capped at
        180. A blank, malformed or zero token reads as 90, the audit's own default period, as the other collection
        modules' windows do.

        Returns @{ WindowDays [int]; StartUtc [datetime]; EndUtc [datetime] }, both instants UTC. Now is injectable
        for deterministic testing. Now is converted with ToUniversalTime, so a value of Unspecified kind is read as local
        time.
    #>
    [CmdletBinding()]
    param(
        [string]$ReportPeriod = 'D90',
        [datetime]$Now = [datetime]::UtcNow
    )

    $days = $script:AuditLogDefaultWindowDays
    # [0-9] and not \d: \d also matches non-ASCII digits, which [int] cannot parse.
    if ($ReportPeriod.Trim() -match '^D([0-9]+)$') {
        $digits = $Matches[1].TrimStart('0')
        # Four or more significant digits is far beyond any window; capping here also keeps [int] clear of an overflow.
        if ($digits.Length -gt 3) { $days = $script:AuditLogMaxWindowDays }
        elseif ($digits.Length -gt 0) { $days = [int]$digits }
        # An all-zero token (D0) leaves the default.
    }
    if ($days -gt $script:AuditLogMaxWindowDays) { $days = $script:AuditLogMaxWindowDays }

    $endUtc = $Now.ToUniversalTime()
    return @{
        WindowDays = $days
        StartUtc   = $endUtc.AddDays(-$days)
        EndUtc     = $endUtc
    }
}

function Get-AuditLogSlices {
    <#
    .SYNOPSIS
        Cuts a window into consecutive, non-overlapping slices of SliceDays days (7 by default), newest first.
    .DESCRIPTION
        The slices tile the window exactly. Their boundaries are those of the SliceDays tiling counted from the window's
        start: the first cut falls SliceDays after the start, the next one SliceDays later, and so on, so the last cut
        leaves a shorter slice when the window is not a multiple of SliceDays, and that short slice is the NEWEST one
        (D30 is cut 7, 7, 7, 7 and 2 days from the start, the 2-day slice ending at the window's end).

        The slices are returned NEWEST FIRST (owner decision 2026-10-18: recent positive evidence is the more useful
        part of a run that cannot finish): Index 0 ends at the window's end, each next slice is the one immediately
        older (it ends where the previous one started), and the last one starts at the window's start. Index counts
        0, 1, 2 ... in that order. D30 gives durations of 2, 7, 7, 7 and 7 days, starting 28, 21, 14, 7 and 0 days
        after the window's start.

        Returns @(@{ Index [int]; StartUtc [datetime]; EndUtc [datetime] }), one item per slice; wrap the call in @()
        where a single array is needed.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][hashtable]$Window,
        [ValidateRange(1, 180)][int]$SliceDays = 7
    )

    if (-not ($Window.ContainsKey('StartUtc') -and $Window.ContainsKey('EndUtc'))) {
        throw 'The window must carry StartUtc and EndUtc.'
    }
    $endUtc = [datetime]$Window.EndUtc
    # Cut the window oldest to newest, which fixes the boundaries (counted from its start), then hand the slices out
    # newest first.
    $cuts = [System.Collections.Generic.List[hashtable]]::new()
    $cursor = [datetime]$Window.StartUtc
    while ($cursor -lt $endUtc) {
        $next = $cursor.AddDays($SliceDays)
        if ($next -gt $endUtc) { $next = $endUtc }
        $cuts.Add(@{ StartUtc = $cursor; EndUtc = $next })
        $cursor = $next
    }
    $slices = [System.Collections.Generic.List[hashtable]]::new()
    for ($position = $cuts.Count - 1; $position -ge 0; $position--) {
        $slices.Add(@{ Index = $slices.Count; StartUtc = $cuts[$position].StartUtc; EndUtc = $cuts[$position].EndUtc })
    }
    return $slices.ToArray()
}

function Get-AuditLogQueryBody {
    <#
    .SYNOPSIS
        The Graph auditLogQuery request body for one family and one slice.
    .DESCRIPTION
        POST /security/auditLog/queries takes displayName, filterStartDateTime, filterEndDateTime and the filters. The
        powerapps and flow families filter by recordTypeFilters, the copilot family by operationFilters; a filter a
        family does not use is absent from the body, not empty. The bounds are ISO 8601 UTC with whole seconds. The
        display name is "LOA <family> <slice start date>" and carries no tenant or user value. An unknown family
        throws.

        Returns a fresh hashtable on every call, its filter arrays copies, so a caller may add to it freely.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Family,
        [Parameter(Mandatory)][hashtable]$Slice
    )

    $definition = $script:AuditLogFamilyDefinitions | Where-Object { $_.Name -eq $Family } | Select-Object -First 1
    if ($null -eq $definition) { throw "Unknown audit-log family '$Family'." }
    if (-not ($Slice.ContainsKey('StartUtc') -and $Slice.ContainsKey('EndUtc'))) {
        throw 'The slice must carry StartUtc and EndUtc.'
    }

    $culture = [System.Globalization.CultureInfo]::InvariantCulture
    $startUtc = ([datetime]$Slice.StartUtc).ToUniversalTime()
    $endUtc = ([datetime]$Slice.EndUtc).ToUniversalTime()
    $body = @{
        displayName         = 'LOA {0} {1}' -f $definition.Name, $startUtc.ToString($script:AuditLogDateFormat, $culture)
        filterStartDateTime = $startUtc.ToString($script:AuditLogIsoFormat, $culture)
        filterEndDateTime   = $endUtc.ToString($script:AuditLogIsoFormat, $culture)
    }
    if ($definition.RecordTypeFilters.Count -gt 0) { $body['recordTypeFilters'] = [string[]]$definition.RecordTypeFilters.Clone() }
    if ($definition.OperationFilters.Count -gt 0) { $body['operationFilters'] = [string[]]$definition.OperationFilters.Clone() }
    return $body
}

function Get-AuditLogLaunchOperations {
    <#
    .SYNOPSIS
        The Power Apps operation names that count as a canvas-app launch ("Launched app"): LaunchPowerApp.
    .DESCRIPTION
        One name per output item; wrap the call in @() where a single array is needed.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    $script:AuditLogLaunchOperations
}

function Get-AuditLogFlowAuthoringOperations {
    <#
    .SYNOPSIS
        The Power Automate operation names that count as a person authoring a flow: create, edit and share.
    .DESCRIPTION
        CreateFlow, EditFlow, EditPermissions and PutPermissions. A delete, a permission removal, a trial event and any
        operation not listed is not authoring: it classifies as 'other' and counts nothing. One name per output item;
        wrap the call in @() where a single array is needed.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    $script:AuditLogFlowAuthoringOperations
}

function Get-AuditLogCopilotHosts {
    <#
    .SYNOPSIS
        The AppHost values Microsoft documents for Microsoft 365 Copilot, in the documented order.
    .DESCRIPTION
        A copilot-family record whose AppHost is one of these (compared case-insensitively) is a Microsoft 365 Copilot
        interaction. Bing and M365App both show as "Chat" in the per-user host list. One name per output item; wrap the
        call in @() where a single array is needed.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    $script:AuditLogCopilotHostNames
}

function Get-AuditLogStudioHosts {
    <#
    .SYNOPSIS
        The AppHost values that mark a Copilot Studio or Agent Builder channel: none until the first real run calibrates them.
    .DESCRIPTION
        Microsoft does not document these values, so the list is empty and a record on such a channel classifies as
        'other' until the probe has observed them and they are written here. One name per output item; wrap the call in
        @() where a single array is needed.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    $script:AuditLogStudioHostNames
}

function Test-AuditLogUserActor {
    <#
    .SYNOPSIS
        Whether an audit record was caused by a person: it names a user principal name and a regular, admin or guest user type.
    .DESCRIPTION
        The user type compares case-insensitively. system, application and servicePrincipal actors, a blank or missing
        user type or user principal name, and any other user type are not people: the record is skipped and counts
        nothing.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][hashtable]$Record)

    $upn = $Record['userPrincipalName']
    $userType = $Record['userType']
    if ($upn -isnot [string] -or [string]::IsNullOrWhiteSpace($upn)) { return $false }
    if ($userType -isnot [string]) { return $false }
    return $script:AuditLogUserTypeSet.Contains($userType)
}

# The CopilotEventData object of a record's auditData, or $null when the record carries none.
function Get-AuditLogCopilotEventData {
    param([hashtable]$Record)

    $auditData = $Record['auditData']
    if ($auditData -isnot [System.Collections.IDictionary]) { return $null }
    $eventData = $auditData['CopilotEventData']
    if ($eventData -isnot [System.Collections.IDictionary]) { return $null }
    return $eventData
}

function Get-AuditLogRecordClass {
    <#
    .SYNOPSIS
        Classifies one audit record of a family: launch, flowAuthoring, agentAuthoring, copilot, agent, other or skip.
    .DESCRIPTION
        A record is the Graph auditLogRecord: id, createdDateTime, operation, userPrincipalName, userType, service and
        auditData. 'skip' comes before any family rule: the actor must be a user (Test-AuditLogUserActor) or the record
        counts nothing, whatever its operation. Then, per family:
          powerapps  launch when the operation is a canvas-app launch (Get-AuditLogLaunchOperations), else other.
          flow       flowAuthoring when the operation is a create, edit or share (Get-AuditLogFlowAuthoringOperations),
                     else other.
          copilot    in this order: agentAuthoring when the operation is a Bot* authoring operation; copilot when
                     auditData.CopilotEventData.AppHost is a documented Microsoft 365 Copilot host
                     (Get-AuditLogCopilotHosts); agent when it is a Copilot Studio channel (Get-AuditLogStudioHosts);
                     else other.
        Operations and hosts compare case-insensitively. An unknown family throws, before the actor is looked at.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Family,
        [Parameter(Mandatory)][hashtable]$Record
    )

    if (-not $script:AuditLogFamilyNames.Contains($Family)) { throw "Unknown audit-log family '$Family'." }
    if (-not (Test-AuditLogUserActor -Record $Record)) { return 'skip' }

    $operation = [string]$Record['operation']
    switch ($Family) {
        'powerapps' {
            if ($script:AuditLogLaunchOperationSet.Contains($operation)) { return 'launch' }
            return 'other'
        }
        'flow' {
            if ($script:AuditLogFlowAuthoringOperationSet.Contains($operation)) { return 'flowAuthoring' }
            return 'other'
        }
        'copilot' {
            if ($operation.StartsWith('Bot', [System.StringComparison]::OrdinalIgnoreCase)) { return 'agentAuthoring' }
            $eventData = Get-AuditLogCopilotEventData -Record $Record
            $appHost = ''
            if ($null -ne $eventData) { $appHost = [string]$eventData['AppHost'] }
            if ($script:AuditLogCopilotHostLabels.ContainsKey($appHost)) { return 'copilot' }
            if (@(Get-AuditLogStudioHosts) -contains $appHost) { return 'agent' }
            return 'other'
        }
        default { throw "No classification rule for audit-log family '$Family'." }
    }
}

function New-AuditLogProfileStore {
    <#
    .SYNOPSIS
        A new, empty per-user profile store: user principal name -> accumulator, keyed case-insensitively.
    .DESCRIPTION
        The store is the drain's working state. Add-AuditLogRecord fills it and Complete-AuditLogProfile turns it into
        the finalized profile. It is never returned from the module and never written anywhere.
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Generic.Dictionary[string, hashtable]])]
    param()
    return [System.Collections.Generic.Dictionary[string, hashtable]]::new([StringComparer]::OrdinalIgnoreCase)
}

# A user's accumulator: counters, plus sets that exist only to count distinct apps, days and plugins.
function Initialize-AuditLogUserAccumulator {
    return @{
        AppLaunches          = 0
        AppIds               = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        AppLast              = $null
        FlowAuthoringEvents  = 0
        CopilotInteractions  = 0
        MetadataRecords      = 0
        PromptCount          = 0
        Days                 = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        CopilotLast          = $null
        HostCounts           = [System.Collections.Generic.Dictionary[string, int]]::new([StringComparer]::OrdinalIgnoreCase)
        Grounded             = 0
        Plugins              = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        AgentInteractions    = 0
        AgentAuthoringEvents = 0
        OtherInteractions    = 0
    }
}

# A record's createdDateTime as a UTC [datetime], or $null when it cannot be read. Invoke-MgGraphRequest hands back a
# [datetime] (Kind Utc for the service's trailing Z; checked against Microsoft.Graph.Authentication 2.36.1); a
# [datetimeoffset] (read as its UTC instant) and an ISO 8601 string are read as well. A value without a zone is taken as
# UTC, because audit timestamps always are. A record whose time cannot be read still counts; only its date contributions
# are left out.
function ConvertTo-AuditLogUtcDateTime {
    param($Value)

    if ($Value -is [datetimeoffset]) { return $Value.UtcDateTime }
    if ($Value -is [datetime]) {
        if ($Value.Kind -eq [System.DateTimeKind]::Unspecified) { return [datetime]::SpecifyKind($Value, [System.DateTimeKind]::Utc) }
        return $Value.ToUniversalTime()
    }
    if ($Value -is [string]) {
        $parsed = [datetime]::MinValue
        if ([datetime]::TryParse($Value, [System.Globalization.CultureInfo]::InvariantCulture, $script:AuditLogParseStyles, [ref]$parsed)) { return $parsed }
    }
    return $null
}

# A canvas-app launch: the count, the distinct-app set and the last launch. The app key is the payload's app name, else the
# record's own object id; it is put into the set only to be counted.
function Add-AuditLogAccumulatorLaunch {
    param([hashtable]$Accumulator, [hashtable]$Record, $TimeUtc)

    $Accumulator.AppLaunches++
    $appKey = ''
    $auditData = $Record['auditData']
    if ($auditData -is [System.Collections.IDictionary]) { $appKey = [string]$auditData['AppName'] }
    if ([string]::IsNullOrWhiteSpace($appKey)) { $appKey = [string]$Record['objectId'] }
    if (-not [string]::IsNullOrWhiteSpace($appKey)) { [void]$Accumulator.AppIds.Add($appKey) }
    if ($null -ne $TimeUtc -and ($null -eq $Accumulator.AppLast -or $TimeUtc -gt $Accumulator.AppLast)) { $Accumulator.AppLast = $TimeUtc }
}

# The distinct plugin ids enabled on one interaction. The built-in web search is not a plugin anyone enabled, and a plugin
# with no id is identified by its name.
function Add-AuditLogAccumulatorPlugin {
    param([hashtable]$Accumulator, $Plugins)

    if ($null -eq $Plugins) { return }
    foreach ($plugin in @($Plugins)) {
        if ($plugin -isnot [System.Collections.IDictionary]) { continue }
        $pluginName = [string]$plugin['Name']
        $pluginId = [string]$plugin['Id']
        if ([string]::IsNullOrWhiteSpace($pluginId)) { $pluginId = $pluginName }
        if ([string]::IsNullOrWhiteSpace($pluginId)) { continue }
        if ($pluginName -eq $script:AuditLogBuiltInPluginName -or $pluginId -eq $script:AuditLogWebSearchPluginId) { continue }
        [void]$Accumulator.Plugins.Add($pluginId)
    }
}

# Message metadata of one interaction. A message counts as metadata only when it is an object that carries a BOOLEAN
# isPrompt (Invoke-MgGraphRequest hands the flag back as [bool]). A message without the flag, or with a flag that is
# not a boolean (the text 'yes', the number 0), says nothing about prompts, so it never makes a verified zero: a prompt
# figure is never inferred. An absent Messages key, an empty array and an array without such a message are the same
# fact, no metadata. The flag is tested by type and never cast: a text 'false' casts to $true, and the text 'true' or
# the number 1 must not count as a prompt either. A missing key reads $null, which is not a boolean, so no separate
# test for the key is needed (and Contains is not callable on every dictionary type).
function Add-AuditLogAccumulatorPrompt {
    param([hashtable]$Accumulator, $Messages)

    if ($null -eq $Messages) { return }
    $carriesMetadata = $false
    $prompts = 0
    foreach ($message in @($Messages)) {
        if ($message -isnot [System.Collections.IDictionary]) { continue }
        if ($message['isPrompt'] -isnot [bool]) { continue }
        $carriesMetadata = $true
        if ($message['isPrompt'] -eq $true) { $prompts++ }
    }
    if ($carriesMetadata) {
        $Accumulator.MetadataRecords++
        $Accumulator.PromptCount += $prompts
    }
}

# A Microsoft 365 Copilot interaction (class 2): the count, the UTC day and last time, the host label, whether it was
# grounded in at least one accessed resource (Contexts are not counted), the enabled plugins and the prompt metadata.
function Add-AuditLogAccumulatorCopilot {
    param([hashtable]$Accumulator, [System.Collections.IDictionary]$EventData, $TimeUtc)

    $Accumulator.CopilotInteractions++
    if ($null -ne $TimeUtc) {
        [void]$Accumulator.Days.Add($TimeUtc.ToString($script:AuditLogDateFormat, [System.Globalization.CultureInfo]::InvariantCulture))
        if ($null -eq $Accumulator.CopilotLast -or $TimeUtc -gt $Accumulator.CopilotLast) { $Accumulator.CopilotLast = $TimeUtc }
    }

    $hostLabel = $script:AuditLogCopilotHostLabels[[string]$EventData['AppHost']]
    $hostCount = 0
    [void]$Accumulator.HostCounts.TryGetValue($hostLabel, [ref]$hostCount)
    $Accumulator.HostCounts[$hostLabel] = $hostCount + 1

    $resources = $EventData['AccessedResources']
    if ($null -ne $resources -and @($resources).Count -gt 0) { $Accumulator.Grounded++ }

    Add-AuditLogAccumulatorPlugin -Accumulator $Accumulator -Plugins $EventData['AISystemPlugin']
    Add-AuditLogAccumulatorPrompt -Accumulator $Accumulator -Messages $EventData['Messages']
}

function Add-AuditLogRecord {
    <#
    .SYNOPSIS
        Counts one audit record into the per-user profile store, at most once per record id.
    .DESCRIPTION
        The record's id goes into SeenIds first, whatever the record turns out to be, so SeenIds ends up holding every
        unique record the service returned. A repeated id counts nothing and returns $false; a record without an id
        cannot be told from a repeat and is not counted. The record is then classified (Get-AuditLogRecordClass):
        'skip' (the actor is not a user) and, outside the copilot family, 'other' count nothing. Every other class adds
        to the actor's entry, which is created by the first record that counts: a copilot-family record of an
        unclassified host adds to CopilotOtherInteractions, which is for reporting only. Returns $true when a user
        metric changed.

        Per user only counts, dates and host names are kept. The payload's resource names, URLs and thread and message
        ids are read here and dropped. App names (or ids) and plugin ids (or names) are held only as distinct-count keys
        inside the store, which is never returned, logged or written; never copied into the profile. Nothing is written
        to any stream.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][System.Collections.Generic.Dictionary[string, hashtable]]$Store,
        [Parameter(Mandatory)][string]$Family,
        [Parameter(Mandatory)][hashtable]$Record,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.HashSet[string]]$SeenIds
    )

    $id = [string]$Record['id']
    if ([string]::IsNullOrWhiteSpace($id)) { return $false }
    if (-not $SeenIds.Add($id)) { return $false }

    $class = Get-AuditLogRecordClass -Family $Family -Record $Record
    if ($class -eq 'skip') { return $false }
    if ($class -eq 'other' -and $Family -ne 'copilot') { return $false }

    $upn = [string]$Record['userPrincipalName']
    $accumulator = $null
    if (-not $Store.TryGetValue($upn, [ref]$accumulator)) {
        $accumulator = Initialize-AuditLogUserAccumulator
        $Store.Add($upn, $accumulator)
    }
    $timeUtc = ConvertTo-AuditLogUtcDateTime -Value $Record['createdDateTime']

    switch ($class) {
        'launch' { Add-AuditLogAccumulatorLaunch -Accumulator $accumulator -Record $Record -TimeUtc $timeUtc }
        'flowAuthoring' { $accumulator.FlowAuthoringEvents++ }
        'agentAuthoring' { $accumulator.AgentAuthoringEvents++ }
        'copilot' { Add-AuditLogAccumulatorCopilot -Accumulator $accumulator -EventData (Get-AuditLogCopilotEventData -Record $Record) -TimeUtc $timeUtc }
        'agent' { $accumulator.AgentInteractions++ }
        'other' { $accumulator.OtherInteractions++ }
    }
    return $true
}

# A UTC [datetime] as 'yyyy-MM-ddTHH:mm:ssZ', or '' when there is none.
function Format-AuditLogUtcDateTime {
    param($Value)

    if ($Value -is [datetime]) { return $Value.ToString($script:AuditLogIsoFormat, [System.Globalization.CultureInfo]::InvariantCulture) }
    return ''
}

# The per-host tally as "Chat 1; Teams 2", labels in ordinal-ignore-case order, or '' when there is none.
function Format-AuditLogHostSummary {
    param([System.Collections.Generic.Dictionary[string, int]]$Tally)

    if ($Tally.Count -eq 0) { return '' }
    $labels = [string[]]@($Tally.Keys)
    [Array]::Sort($labels, [StringComparer]::OrdinalIgnoreCase)
    $parts = foreach ($label in $labels) { $label + ' ' + $Tally[$label].ToString([System.Globalization.CultureInfo]::InvariantCulture) }
    return $parts -join '; '
}

# One accumulator as a finalized entry: scalars only, so nothing in it references the store.
function ConvertTo-AuditLogProfileEntry {
    param([hashtable]$Accumulator)

    $acc = $Accumulator
    $interactions = [int]$acc.CopilotInteractions
    $promptsVerified = ($interactions -gt 0) -and ([int]$acc.MetadataRecords -eq $interactions)
    $prompts = ''
    if ($acc.PromptCount -gt 0) { $prompts = [int]$acc.PromptCount }
    elseif ($promptsVerified) { $prompts = 0 }

    return @{
        AppLaunches                 = [int]$acc.AppLaunches
        AppsDistinct                = [int]$acc.AppIds.Count
        AppLastLaunchUtc            = Format-AuditLogUtcDateTime -Value $acc.AppLast
        FlowAuthoringEvents         = [int]$acc.FlowAuthoringEvents
        CopilotInteractions         = $interactions
        CopilotPrompts              = $prompts
        CopilotPromptsVerified      = [bool]$promptsVerified
        CopilotDaysActive           = [int]$acc.Days.Count
        CopilotLastInteractionUtc   = Format-AuditLogUtcDateTime -Value $acc.CopilotLast
        CopilotHosts                = Format-AuditLogHostSummary -Tally $acc.HostCounts
        CopilotGroundedInteractions = [int]$acc.Grounded
        CopilotPluginsEnabled       = [int]$acc.Plugins.Count
        AgentInteractions           = [int]$acc.AgentInteractions
        AgentAuthoringEvents        = [int]$acc.AgentAuthoringEvents
        CopilotOtherInteractions    = [int]$acc.OtherInteractions
    }
}

function Complete-AuditLogProfile {
    <#
    .SYNOPSIS
        Turns the profile store into the finalized per-user profile: user principal name -> one flat entry.
    .DESCRIPTION
        Returns a new hashtable keyed by user principal name (case-insensitive). The store is not changed, so the call
        may be repeated. Every entry carries the same fifteen keys: AppLaunches, AppsDistinct, AppLastLaunchUtc,
        FlowAuthoringEvents, CopilotInteractions, CopilotPrompts, CopilotPromptsVerified, CopilotDaysActive,
        CopilotLastInteractionUtc, CopilotHosts, CopilotGroundedInteractions, CopilotPluginsEnabled, AgentInteractions,
        AgentAuthoringEvents and CopilotOtherInteractions. Counts are [int]; dates are UTC 'yyyy-MM-ddTHH:mm:ssZ' text or
        ''; CopilotHosts is '' or "Chat 1; Teams 2" (Bing and M365App count as Chat). No name, URL, id or app name of the
        payload, and no user principal name, is in an entry: the user principal name is only the key.

        CopilotPrompts counts the messages with isPrompt = true. A positive count is kept whatever the user's other
        interactions carried. It is 0 only when EVERY Microsoft 365 Copilot interaction of the user carried message
        metadata (a Messages array holding at least one message object with a boolean isPrompt) and none held a
        prompt, and it is '' otherwise: no metadata at all, or a mix of interactions without metadata and zero
        prompts. CopilotPromptsVerified is $true exactly when the user has a Copilot interaction and every one of them
        carried metadata, so a 0 can be told from a blank; a 0 is still a measured zero only after the shared absence
        predicate says so.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][System.Collections.Generic.Dictionary[string, hashtable]]$Store)

    $profileByUser = [hashtable]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($pair in $Store.GetEnumerator()) {
        $profileByUser[$pair.Key] = ConvertTo-AuditLogProfileEntry -Accumulator $pair.Value
    }
    return $profileByUser
}

# ---------------------------------------------------------------------------------------------------------------------
# The request wrapper: every Graph call of the lane goes through Invoke-AuditLogRequest
# ---------------------------------------------------------------------------------------------------------------------

# The most seconds the SDK may spend on one request, however much of the deadline is left.
$script:AuditLogMaxRequestTimeoutSeconds = 300
# The back-off wait before the second attempt, in seconds. It doubles with every further attempt.
$script:AuditLogBackoffBaseSeconds = 2

# The one outcome shape every path of Invoke-AuditLogRequest returns. Status is the HTTP status of the last attempt,
# 0 when there was none or it carried none. Error is the exception type name and that status, never anything from the
# request or the response.
function Initialize-AuditLogRequestOutcome {
    [OutputType([hashtable])]
    param(
        [bool]$Ok = $false,
        [int]$Status = 0,
        $Response = $null,
        [bool]$Throttled = $false,
        $NotBeforeUtc = $null,
        [string]$ErrorText = ''
    )

    return @{ Ok = $Ok; Status = $Status; Response = $Response; Throttled = $Throttled; NotBeforeUtc = $NotBeforeUtc; Error = $ErrorText }
}

# 429, any 5xx and a failure that carried no HTTP status at all (a timeout, a dropped connection) are worth another
# attempt.
function Test-AuditLogRetryableStatus {
    [OutputType([bool])]
    param([int]$Status)

    return ($Status -eq 0) -or ($Status -eq 429) -or ($Status -ge 500 -and $Status -le 599)
}

# The seconds a failed request's Retry-After header asks for, or 0 when the response carries no usable one. Only a whole
# number of seconds is read, digits alone (NumberStyles.None): an HTTP-date, text, a sign, a decimal point and a number
# too large for an Int32 all fail to parse and read as 0, and so does a header of 0. The caller applies its back-off
# whenever the answer is not above zero.
function Get-AuditLogRetryAfterDelay {
    [OutputType([int])]
    param($Response)

    if ($null -eq $Response) { return 0 }
    foreach ($header in $Response.Headers) {
        if ($header.Key -ne 'Retry-After') { continue }
        $seconds = 0
        $text = [string]($header.Value | Select-Object -First 1)
        if ([int]::TryParse($text, [System.Globalization.NumberStyles]::None, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$seconds)) { return $seconds }
        return 0
    }
    return 0
}

# One attempt at one request, under a lowered Graph SDK request context. A failure of the request or of the context is a
# result, not an exception. Returns @{ Succeeded; Response; Status; ErrorName; RetryAfterSeconds; Retryable };
# ErrorName is the exception type name only.
#
# The SDK keeps its retry and timeout settings in ONE mutable request-context object (Microsoft.Graph.Authentication
# 2.36.1: Get-MgRequestContext returns the instance Set-MgRequestContext changes; ClientTimeout and RetriesTimeLimit are
# TimeSpan on the object and whole seconds on the setter, and a TimeSpan passed to the setter fails to bind). The SDK
# would retry a 429 or a 5xx by itself and sleep past the lane's deadline, so for the call the context is lowered to no
# SDK retries, no retry time limit and the timeout the deadline leaves, and put back afterwards. The snapshot is taken
# FIRST and holds four independent numbers, never the object: the object is live, so a snapshot taken after the
# lowering, or a restore read from the object, would put the lowered values back. A request whose context cannot be
# read or lowered is not made at all.
function Invoke-AuditLogGraphAttempt {
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$Method,
        [Parameter(Mandatory)][string]$Uri,
        [string]$Body,
        [Parameter(Mandatory)][int]$TimeoutSeconds
    )

    $attempt = @{ Succeeded = $false; Response = $null; Status = 0; ErrorName = ''; RetryAfterSeconds = 0; Retryable = $false }
    $saved = $null
    $callStarted = $false
    try {
        $context = Get-MgRequestContext
        if ($null -eq $context) { throw [System.InvalidOperationException]::new('The Graph SDK request context is not available.') }
        $saved = @{
            MaxRetry         = [int]$context.MaxRetry
            RetryDelay       = [int]$context.RetryDelay
            RetriesTimeLimit = [int]$context.RetriesTimeLimit.TotalSeconds
            ClientTimeout    = [int]$context.ClientTimeout.TotalSeconds
        }
        Set-MgRequestContext -MaxRetry 0 -RetriesTimeLimit 0 -ClientTimeout $TimeoutSeconds | Out-Null

        # A body is JSON in this lane; the content type is stated because Invoke-MgGraphRequest documents no default.
        $bodyArguments = @{}
        if (-not [string]::IsNullOrEmpty($Body)) { $bodyArguments = @{ Body = $Body; ContentType = 'application/json' } }
        $callStarted = $true
        $attempt.Response = Invoke-GraphWithRetry -Method $Method -Uri $Uri -MaxRetries 0 @bodyArguments
        $attempt.Succeeded = $true
    }
    catch {
        $failure = $_
        $httpResponse = $null
        if ($failure.Exception.PSObject.Properties['Response']) { $httpResponse = $failure.Exception.Response }
        if ($null -ne $httpResponse -and $null -ne $httpResponse.StatusCode) { $attempt.Status = [int]$httpResponse.StatusCode }
        $attempt.ErrorName = $failure.Exception.GetType().Name
        $attempt.RetryAfterSeconds = Get-AuditLogRetryAfterDelay -Response $httpResponse
        $attempt.Retryable = $callStarted -and (Test-AuditLogRetryableStatus -Status $attempt.Status)
    }
    finally {
        if ($null -ne $saved) {
            try {
                Set-MgRequestContext -MaxRetry $saved.MaxRetry -RetryDelay $saved.RetryDelay -RetriesTimeLimit $saved.RetriesTimeLimit -ClientTimeout $saved.ClientTimeout | Out-Null
            }
            catch {
                Write-Log -Message "Audit log: the Graph SDK request context could not be put back ($($_.Exception.GetType().Name))." -Level WARN
            }
        }
    }
    return $attempt
}

function Invoke-AuditLogRequest {
    <#
    .SYNOPSIS
        One Graph request of the audit-log lane, with the lane's own attempts, waits and deadline. Private.
    .DESCRIPTION
        Every Graph call of the lane, POST and GET, goes through this function. It makes each attempt through
        Invoke-GraphWithRetry with -MaxRetries 0 and under a lowered Graph SDK request context
        (Invoke-AuditLogGraphAttempt), so neither the helper nor the SDK retries or sleeps on its own: this function owns
        every attempt, every wait and the deadline.

        Before EVERY attempt, the first included, the clock is read:
          - The remaining time is the whole seconds left to Deadline (rounded DOWN). When less than one whole second is
            left no request starts and the outcome is Throttled. Otherwise the request timeout is the remaining seconds,
            at most 300.
          - A NotBeforeUtc still in the future is waited out, once, when that wait leaves at least one whole second of
            the deadline. When it does not, nothing is waited and the outcome is Throttled, carrying that NotBeforeUtc
            (the caller's drain honours it later). The clock is read again after a wait.

        A failure of 429, of any 5xx, or with no HTTP status at all (a timeout) is retried, up to MaxAttempts attempts.
        The wait is the Retry-After header's whole seconds when it has a usable one, otherwise 2 seconds doubling with
        every attempt (2, 4, 8 ...), and it is treated exactly like a NotBeforeUtc, so a wait that would cross the
        deadline is never started: the outcome is Throttled at once, with the time the wait would have ended as
        NotBeforeUtc. After the last attempt the outcome is Throttled without a wait, with the time a further attempt
        could have been made. Every other status (400, 401, 403, 404 ...) is a Failed outcome at once, with its status
        and no retry. A request whose SDK request context cannot be read or lowered is not made and is a Failed outcome
        with status 0.

        A failure, a throttle, a passed deadline and an unusable SDK request context are all outcomes, never exceptions.
        Returns @{ Ok [bool]; Status [int]; Response; Throttled [bool]; NotBeforeUtc [datetime or $null];
        Error [string] }. On success Ok is $true, Status is 200 by convention (Invoke-GraphWithRetry does not pass the
        HTTP status through, although Invoke-MgGraphRequest has -StatusCodeVariable and the queries POST answers 201) and
        Response is what the call returned. Otherwise Response is $null, Status is the last attempt's HTTP
        status (0 when it had none or no attempt was made) and Error holds that attempt's exception type name and status
        ("HttpResponseException, status 403") and nothing else: never the URI, the body, the exception message or the
        response text.
    .PARAMETER Method
        The HTTP method, GET or POST.
    .PARAMETER Uri
        The request URI. It is passed on and never returned or logged.
    .PARAMETER Body
        The JSON request body of a POST; none is sent when it is blank.
    .PARAMETER Deadline
        The UTC instant the whole request, waits included, must end by.
    .PARAMETER NotBeforeUtc
        A UTC instant before which no request may start (a server-directed wait carried over from an earlier outcome).
    .PARAMETER MaxAttempts
        The most attempts to make, 6 by default.
    .PARAMETER Clock
        Returns the current UTC time. A test seam; the default reads the system clock.
    .PARAMETER Sleep
        Waits the given number of whole seconds. A test seam; the default is Start-Sleep.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$Method,
        [Parameter(Mandatory)][string]$Uri,
        [string]$Body,
        [Parameter(Mandatory)][datetime]$Deadline,
        [Nullable[datetime]]$NotBeforeUtc,
        [ValidateRange(1, 20)][int]$MaxAttempts = 6,
        [scriptblock]$Clock = { [datetime]::UtcNow },
        [scriptblock]$Sleep = { param($s) Start-Sleep -Seconds $s }
    )

    $deadlineUtc = $Deadline.ToUniversalTime()
    $notBefore = $null
    if ($null -ne $NotBeforeUtc) { $notBefore = ([datetime]$NotBeforeUtc).ToUniversalTime() }
    $attemptNumber = 0
    $lastStatus = 0
    $lastError = ''

    while ($true) {
        $now = ([datetime](& $Clock)).ToUniversalTime()
        if ($null -ne $notBefore -and $now -lt $notBefore) {
            # Whole seconds, rounded UP so the wait never ends before the not-before time. A wait that would leave less
            # than one whole second of the deadline is a wait for nothing: no sleep, the not-before time is handed back.
            $waitSeconds = [math]::Ceiling(($notBefore - $now).TotalSeconds)
            if ([math]::Floor(($deadlineUtc - $now).TotalSeconds - $waitSeconds) -lt 1) {
                return Initialize-AuditLogRequestOutcome -Throttled $true -Status $lastStatus -NotBeforeUtc $notBefore -ErrorText $lastError
            }
            & $Sleep ([int]$waitSeconds) | Out-Null
            $now = ([datetime](& $Clock)).ToUniversalTime()
        }
        $remaining = [math]::Floor(($deadlineUtc - $now).TotalSeconds)
        if ($remaining -lt 1) {
            return Initialize-AuditLogRequestOutcome -Throttled $true -Status $lastStatus -ErrorText $lastError
        }

        $attemptNumber++
        $timeoutSeconds = [int][math]::Min($script:AuditLogMaxRequestTimeoutSeconds, $remaining)
        $result = Invoke-AuditLogGraphAttempt -Method $Method -Uri $Uri -Body $Body -TimeoutSeconds $timeoutSeconds
        if ($result.Succeeded) {
            return Initialize-AuditLogRequestOutcome -Ok $true -Status 200 -Response $result.Response
        }

        $lastStatus = $result.Status
        $lastError = "$($result.ErrorName), status $($result.Status)"
        if (-not $result.Retryable) {
            return Initialize-AuditLogRequestOutcome -Status $lastStatus -ErrorText $lastError
        }
        $backoffSeconds = [int]($script:AuditLogBackoffBaseSeconds * [math]::Pow(2, $attemptNumber - 1))
        $waitSeconds = if ($result.RetryAfterSeconds -gt 0) { $result.RetryAfterSeconds } else { $backoffSeconds }
        $notBefore = ([datetime](& $Clock)).ToUniversalTime().AddSeconds($waitSeconds)
        if ($attemptNumber -ge $MaxAttempts) {
            return Initialize-AuditLogRequestOutcome -Throttled $true -Status $lastStatus -NotBeforeUtc $notBefore -ErrorText $lastError
        }
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Submitting the searches: Start-AuditLogQueries
# ---------------------------------------------------------------------------------------------------------------------

# The Graph endpoint that creates an audit-log search (POST) and answers 201 Created with the search, its id included.
$script:AuditLogQueriesUri = 'https://graph.microsoft.com/v1.0/security/auditLog/queries'
# The ConvertTo-Json depth of a request body: one level of properties, the filters being lists of text.
$script:AuditLogBodyJsonDepth = 5

# The handle Start-AuditLogQueries returns, before any search is queued: not submitted, nothing throttled, no slice. Every
# return path of the step ends with an object of this shape, so the keys are the same on all of them. IngestionEnabled is
# $true, $false or $null (unread).
function Initialize-AuditLogHandle {
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][hashtable]$Window,
        [AllowNull()]$IngestionEnabled
    )

    return @{
        Submitted        = $false
        SubmitThrottled  = $false
        NotBeforeUtc     = $null
        WindowDays       = [int]$Window.WindowDays
        WindowStartUtc   = $Window.StartUtc
        WindowEndUtc     = $Window.EndUtc
        IngestionEnabled = $IngestionEnabled
        Slices           = @()
        Pending          = @()
        SkipReason       = ''
    }
}

# One WARN log line and one SkippedWarnings line, the same text, for a submission that was skipped, throttled or failed.
# The caller builds the message from the family, the slice index and the request wrapper's Error text only: nothing else
# may reach it (no URI, request body, search id, date range or tenant value).
function Write-AuditLogSubmitWarning {
    param(
        [Parameter(Mandatory)][string]$Message,
        [System.Collections.Generic.List[string]]$SkippedWarnings
    )

    Write-Log -Message $Message -Level WARN
    if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add($Message) }
}

# The warning text for a slice that was not accepted. $Result is what Submit-AuditLogSlice returned and $NothingAccepted says
# whether no search had been accepted yet (this was the first submission). Only the family, the slice index and the result's
# Detail go into it: the wrapper's Error text (an exception type name and a status) or one of the fixed sentences.
function Format-AuditLogSubmitProblem {
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][hashtable]$Slice,
        [Parameter(Mandatory)][hashtable]$Result,
        [Parameter(Mandatory)][bool]$NothingAccepted
    )

    $search = '{0} search for slice {1}' -f $Slice.Family, $Slice.Index
    if ($Result.Kind -eq 'throttled') {
        return "Audit log - submission was throttled at the $search ($($Result.Detail)); the searches not yet submitted are left for the drain."
    }
    if ($NothingAccepted) {
        $permissionHint = ''
        if ($Result.Status -eq 403) { $permissionHint = '; the AuditLogsQuery.Read.All application permission may be missing' }
        return "Audit log - the $search could not be submitted ($($Result.Detail))$permissionHint, so no search was submitted and Power Apps, Power Automate and Copilot activity is not collected."
    }
    return "Audit log - the $search could not be submitted ($($Result.Detail)); submission stopped and the searches not yet submitted are left for the drain."
}

# The id the queries POST answered with, or '' when the answer carries none. An acceptance needs a non-blank text id: an
# answer without one is not an acceptance, however successful the call looked.
function Get-AuditLogResponseId {
    [OutputType([string])]
    param($Response)

    $id = $null
    if ($Response -is [System.Collections.IDictionary]) { $id = $Response['id'] }
    elseif ($null -ne $Response -and $null -ne $Response.PSObject.Properties['id']) { $id = $Response.PSObject.Properties['id'].Value }
    if ($id -is [string] -and -not [string]::IsNullOrWhiteSpace($id)) { return $id }
    return ''
}

# One search submission: the request body, the POST through the wrapper and the reading of the answer. Returns
# @{ Kind; QueryId; Status; NotBeforeUtc; Detail }. Kind is 'accepted' (the service answered with a search id), 'throttled'
# (the wrapper met the submit deadline or used up its attempts: nothing was accepted, and NotBeforeUtc is the time it handed
# back, or $null when the budget simply ran out) or 'failed' (anything else, an answer without a search id included). Detail
# is the wrapper's Error text (an exception type name and a status) or a fixed sentence; an unexpected exception is reported
# by its type name alone, because its message could carry a URI or a payload value.
function Submit-AuditLogSlice {
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][hashtable]$Slice,
        [Parameter(Mandatory)][datetime]$Deadline,
        [Parameter(Mandatory)][scriptblock]$Clock,
        [Parameter(Mandatory)][scriptblock]$Sleep
    )

    $result = @{ Kind = 'failed'; QueryId = ''; Status = 0; NotBeforeUtc = $null; Detail = '' }
    try {
        $body = ConvertTo-Json -InputObject (Get-AuditLogQueryBody -Family $Slice.Family -Slice $Slice) -Depth $script:AuditLogBodyJsonDepth -Compress
        $outcome = Invoke-AuditLogRequest -Method POST -Uri $script:AuditLogQueriesUri -Body $body -Deadline $Deadline -Clock $Clock -Sleep $Sleep
    }
    catch {
        $result.Detail = "$($_.Exception.GetType().Name), unexpected error"
        return $result
    }

    $result.Status = [int]$outcome.Status
    $result.Detail = [string]$outcome.Error
    if ($outcome.Ok) {
        $queryId = Get-AuditLogResponseId -Response $outcome.Response
        if ($queryId -eq '') {
            $result.Detail = 'the response carried no search id'
            return $result
        }
        $result.Kind = 'accepted'
        $result.QueryId = $queryId
        return $result
    }
    if ($outcome.Throttled) {
        $result.Kind = 'throttled'
        $result.NotBeforeUtc = $outcome.NotBeforeUtc
        if ([string]::IsNullOrEmpty($result.Detail)) { $result.Detail = 'the submit time budget ran out' }
    }
    return $result
}

# The one console line of a submitting run, and the same text as an INFO line in the run log.
function Write-AuditLogSubmitSummary {
    param([Parameter(Mandatory)][hashtable]$Handle)

    $submitted = @($Handle.Slices | Where-Object { $_.Status -eq 'submitted' }).Count
    $line = 'Audit log: {0} search(es) submitted, {1} pending ({2}-day window)' -f $submitted, @($Handle.Pending).Count, $Handle.WindowDays
    Write-Host "    $line" -ForegroundColor DarkGreen
    Write-Log -Message $line -Level INFO
}

function Start-AuditLogQueries {
    <#
    .SYNOPSIS
        Submits the audit-log searches of a run: one per family and weekly slice, newest slice first, at most MaxInFlight.
    .DESCRIPTION
        Runs right after the connection and the ingestion preflight, before the usage reports. The window follows
        ReportPeriod (Get-AuditLogWindow) and is cut into weekly slices (Get-AuditLogSlices; Index 0 is the newest). Each
        search is one POST to security/auditLog/queries through Invoke-AuditLogRequest, its body the Get-AuditLogQueryBody
        hashtable as compressed JSON. The searches are queued by slice index and then family (slice 0 of powerapps, flow and
        copilot, then slice 1 ...), so every family gets its most recent weeks first. At most MaxInFlight searches are
        submitted here, below the service's baseline of 50 queued or running; the rest stay queued in the handle for the
        drain, which submits them as earlier ones finish. The step's deadline is Now plus SubmitBudgetSeconds: the wrapper
        never starts a request, or waits, past it.

        IngestionEnabled is the preflight's answer. $false (auditing is off) stops the lane before any call: Submitted is
        $false and SkipReason 'auditing-off'. Any other value submits: $true, and $null (unread, for example under -SkipEXO);
        a value that is not a boolean is read as unread.

        Each submission ends in one of three ways:
          accepted   the answer carries a non-blank text id. The slice becomes 'submitted' and keeps that id as QueryId. An
                     answer without such an id is not an acceptance: it counts as a failure.
          throttled  the wrapper could not get the request in before the deadline (a 429 or 5xx it could not wait out, a
                     used-up attempt limit or a used-up budget). The step stops and SubmitThrottled is $true. NotBeforeUtc
                     is the time the wrapper handed back (the server-directed wait), $null when the budget simply ran out.
                     The throttled slice and every later one stay 'pending'. A throttle before anything was accepted is NOT
                     a skip: the handle is Submitted, because the drain submits pending slices after NotBeforeUtc.
          failed     every other outcome. On the FIRST submission (nothing accepted yet) the lane is skipped: Submitted is
                     $false, SkipReason is 'scope' for a 403 and 'error' for anything else, and the handle lists no slice.
                     After the first acceptance the failed slice is 'not-submitted' (terminal), the step stops, the slices
                     after it stay 'pending' and the handle stays Submitted.
        Each skip, throttle and failure writes ONE WARN log line and ONE SkippedWarnings line, the same text, naming the
        family and the slice index and the wrapper's Error text (an exception type name and a status) and nothing else:
        never a URI, request body, search id, date range or tenant value. A run that goes on to the drain writes one console
        line, "Audit log: N search(es) submitted, P pending (W-day window)", and the same text as an INFO log line. Nothing
        here throws; an unexpected exception inside a submission is a failed submission, reported by its type name alone.

        Returns the handle @{ Submitted [bool]; SubmitThrottled [bool]; NotBeforeUtc [datetime or $null]; WindowDays [int];
        WindowStartUtc; WindowEndUtc; IngestionEnabled [bool or $null]; Slices; Pending; SkipReason [string] }. SkipReason is
        '' unless the lane was skipped ('auditing-off', 'scope' or 'error'). Slices lists every queued search in submission
        order as @{ Family; Index; StartUtc; EndUtc; QueryId; Status }: Status is 'submitted', 'pending' (queued for the
        drain) or 'not-submitted', and QueryId is '' until the search is accepted. Pending holds the 'pending' slices, the
        very objects Slices holds, in the same order. A skipped lane lists no slice.
    .PARAMETER ReportPeriod
        The run's -ReportPeriod token (D7 / D30 / D90 / D180); the window is capped at 180 days.
    .PARAMETER Now
        The instant the window ends and the submit budget starts. Pass the current time; a test passes a fixed one.
    .PARAMETER IngestionEnabled
        The preflight's answer: $true, $false or $null (unread). Mandatory, so a caller cannot forget it.
    .PARAMETER MaxInFlight
        The most searches submitted by this step, 1 to 50 (default 40, below the service's baseline of 50).
    .PARAMETER SubmitBudgetSeconds
        The seconds of the submit step, waits included (default 120).
    .PARAMETER SkippedWarnings
        The run's list of skipped-data warnings; none is written when it is not given.
    .PARAMETER Clock
        Returns the current UTC time. A test seam; the default reads the system clock.
    .PARAMETER Sleep
        Waits the given number of whole seconds. A test seam; the default is Start-Sleep.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [string]$ReportPeriod = 'D90',
        [datetime]$Now = [datetime]::UtcNow,
        [Parameter(Mandatory)][AllowNull()][AllowEmptyString()][object]$IngestionEnabled,
        [ValidateRange(1, 50)][int]$MaxInFlight = 40,
        [ValidateRange(0, 3600)][int]$SubmitBudgetSeconds = 120,
        [System.Collections.Generic.List[string]]$SkippedWarnings,
        [scriptblock]$Clock = { [datetime]::UtcNow },
        [scriptblock]$Sleep = { param($s) Start-Sleep -Seconds $s }
    )

    $window = Get-AuditLogWindow -ReportPeriod $ReportPeriod -Now $Now
    $ingestion = $null
    if ($IngestionEnabled -is [bool]) { $ingestion = [bool]$IngestionEnabled }
    $handle = Initialize-AuditLogHandle -Window $window -IngestionEnabled $ingestion

    if ($ingestion -eq $false) {
        $handle.SkipReason = 'auditing-off'
        Write-AuditLogSubmitWarning -Message 'Audit log - unified audit log ingestion is switched off, so no search was submitted and Power Apps, Power Automate and Copilot activity is not collected.' -SkippedWarnings $SkippedWarnings
        return $handle
    }

    # Slice by slice, Index 0 (the newest) first, and every family for a slice before the next slice: the submission order.
    $families = @(Get-AuditLogFamilies)
    $queue = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($slice in @(Get-AuditLogSlices -Window $window)) {
        foreach ($family in $families) {
            $queue.Add(@{ Family = $family; Index = [int]$slice.Index; StartUtc = $slice.StartUtc; EndUtc = $slice.EndUtc; QueryId = ''; Status = 'pending' })
        }
    }

    $deadline = $Now.ToUniversalTime().AddSeconds($SubmitBudgetSeconds)
    $accepted = 0
    foreach ($search in $queue) {
        if ($accepted -ge $MaxInFlight) { break }
        $result = Submit-AuditLogSlice -Slice $search -Deadline $deadline -Clock $Clock -Sleep $Sleep
        if ($result.Kind -eq 'accepted') {
            $search.QueryId = $result.QueryId
            $search.Status = 'submitted'
            $accepted++
            continue
        }

        # Anything but an acceptance ends the step. Nothing accepted yet: a throttle is kept for the drain, any other
        # failure skips the lane. Something accepted already: the failed slice is final, the others wait for the drain.
        $nothingAccepted = ($accepted -eq 0)
        Write-AuditLogSubmitWarning -Message (Format-AuditLogSubmitProblem -Slice $search -Result $result -NothingAccepted $nothingAccepted) -SkippedWarnings $SkippedWarnings
        if ($result.Kind -eq 'throttled') {
            $handle.SubmitThrottled = $true
            $handle.NotBeforeUtc = $result.NotBeforeUtc
        }
        elseif ($nothingAccepted) {
            $handle.SkipReason = if ($result.Status -eq 403) { 'scope' } else { 'error' }
            return $handle
        }
        else {
            $search.Status = 'not-submitted'
        }
        break
    }

    $handle.Submitted = $true
    $handle.Slices = @($queue)
    $handle.Pending = @($queue | Where-Object { $_.Status -eq 'pending' })
    Write-AuditLogSubmitSummary -Handle $handle
    return $handle
}

Export-ModuleMember -Function Get-AuditLogWindow, Get-AuditLogSlices, Get-AuditLogQueryBody, Get-AuditLogFamilies,
    Get-AuditLogRecordClass, Test-AuditLogUserActor, New-AuditLogProfileStore, Add-AuditLogRecord, Complete-AuditLogProfile,
    Get-AuditLogCopilotHosts, Get-AuditLogStudioHosts, Get-AuditLogLaunchOperations, Get-AuditLogFlowAuthoringOperations,
    Start-AuditLogQueries
