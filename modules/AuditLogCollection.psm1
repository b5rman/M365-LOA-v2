# AuditLogCollection.psm1 - Power Apps, Power Automate and Copilot activity from the Purview unified audit log
#
# Collects per-user usage evidence that the Microsoft 365 usage reports do not carry, from the Microsoft Purview unified
# audit log through the Microsoft Graph Audit Search API (security/auditLog/queries, application permission). A run
# submits its asynchronous searches early and drains them late, aggregating per user while paging. Per user only counts,
# dates and Copilot host names are kept: no resource name, URL, thread or message id, or app name leaves the aggregation
# loop.
#
# Three families, one asynchronous search per weekly slice each:
#   powerapps  record type powerAppsApp   canvas-app launches ("Launched app")
#   flow       record type microsoftFlow  flow create / edit / permission events (no runs, no action executions)
#   copilot    operations CopilotInteraction plus the Copilot Studio Bot* authoring operations
#
# The window follows the run's -ReportPeriod (D7 / D30 / D90 / D180) and never exceeds the 180 days Audit (Standard)
# keeps. It is cut into consecutive 7-day slices (the last one shorter when the window is not a multiple of 7), each
# searched on its own, because a single search stops at its record-count limit (baseline 1,000,000 records) and a busy
# tenant can reach that in one week of Copilot use. Adjacent slices share their boundary instant, so a record stamped
# exactly on it can come back from two searches; the aggregation counts each record id once.
#
# A request body and its display name carry no tenant, user or resource value: the display name is
# "LOA <family> <slice start date>".
#
# Refs (Microsoft Learn; the facts are section 2 of the design spec, read 2026-10-17; URLs confirmed 2026-10-18):
#   Create auditLogQuery (body properties, recordTypeFilters, operationFilters)
#     https://learn.microsoft.com/graph/api/security-auditcoreroot-post-auditlogqueries
#   List auditLogRecords (paging the records; application permission AuditLogsQuery.Read.All)
#     https://learn.microsoft.com/graph/api/security-auditlogquery-list-records
#   Audit log query service limits (200 submissions per 24 h, 50 queued or running, 1,000,000 records per query)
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
        for deterministic testing.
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
        Cuts a window into consecutive, non-overlapping slices of SliceDays days (7 by default).
    .DESCRIPTION
        The slices tile the window exactly: the first starts at the window's start, each starts where the previous one
        ended, and the last ends at the window's end (it is shorter than SliceDays when the window is not a multiple
        of it, so D30 gives four 7-day slices and one 2-day slice). Index counts from 0 in time order.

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
    $slices = [System.Collections.Generic.List[hashtable]]::new()
    $cursor = [datetime]$Window.StartUtc
    while ($cursor -lt $endUtc) {
        $next = $cursor.AddDays($SliceDays)
        if ($next -gt $endUtc) { $next = $endUtc }
        $slices.Add(@{ Index = $slices.Count; StartUtc = $cursor; EndUtc = $next })
        $cursor = $next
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

Export-ModuleMember -Function Get-AuditLogWindow, Get-AuditLogSlices, Get-AuditLogQueryBody, Get-AuditLogFamilies
