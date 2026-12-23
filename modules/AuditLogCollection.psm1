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
# A Copilot record is classified by its documented AppIdentity FIRST (owner decision 2026-10-18, "AppIdentity before AppHost"): the prefix
# Copilot.Studio. is a Copilot Studio agent, Copilot.MicrosoftCopilot. is Microsoft 365 Copilot and any other identity is something else,
# whatever the host. Since the identity fix (owner decisions ID-1 to ID-8, 2026-10-24) Copilot.M365Copilot. is Microsoft 365 Copilot too (an
# OBSERVED alias, first seen in the owner's Purview export of a tenant whose log records, not a documented schema guarantee) and MicrosoftAgent. on a
# CopilotInteraction is a Microsoft first-party agent, a class and a counter of its own that is never a Copilot interaction. Only a record with
# no identity at all falls back to its AppHost, through a short explicit table of hosts that are
# documented Microsoft 365 Copilot surfaces no agent is published to; a shared host such as Teams is not in it. Only a prompt on an
# identity-confirmed Microsoft 365 Copilot interaction is counted, so a host-only match can never supply the veto that COPILOT_RECLAIM
# takes from CopilotPrompts. The raw AppIdentity (a Studio identity carries an application id) is read, classified and dropped: it never
# reaches the profile, a log line, a stream or the probe, which sees only its normalised family, where it was found and its FORM, built from
# finite lists of Microsoft's own labels (Get-AuditLogIdentityForm) so that no other component of an identity can be printed.
#
# Every Graph call of the lane goes through the private Invoke-AuditLogRequest, which owns attempts, waits and the
# deadline: it calls Invoke-GraphWithRetry with -MaxRetries 0 (the helper makes one attempt and never sleeps on its own)
# and checks the deadline before EVERY attempt. The deadline limits when a call STARTS, not when it ends: no new call starts
# once it has passed and none of the wrapper's own waits crosses it, but a call already in progress may keep waiting or
# retrying inside the Graph SDK until it completes or times out (the SDK's own default, 300 seconds over the whole call). The
# lane never reads or changes the SDK's request context (revision 8d); Invoke-AuditLogGraphAttempt says why.
#
# The drain (Complete-AuditLogQueries) runs at the end of stage 3. It submits the slices Start left pending (newest first, never more
# searches in flight than the handle's MaxInFlight, 40 when it names none), polls the running searches, pages each one that has
# succeeded and aggregates per user while paging, so no raw record is kept. A slice that could not be read to its end keeps what its
# pages held but never counts as read: positives survive a partial drain, and a zero is only ever read from a family whose slices
# were all read to their ends.
#
# Get-AuditLogProbeSummary turns a drained run (the handle, the result and the observations the drain's -Observe seam delivered) into the lines
# tools/Invoke-AuditLogProbe.ps1 prints on the first real run: counts, and Microsoft's own operation and AppHost labels, nothing else of a record.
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
#   Audit logs for Copilot and AI applications (CopilotEventData properties; the AppIdentity forms and the AppHost table, re-read
#   2026-10-18: every host entry below names its row there)
#     https://learn.microsoft.com/purview/audit-copilot
#   Copilot interaction events schema
#     https://learn.microsoft.com/office/office-365-management-api/copilot-schema
#   Copilot Studio audited events (the Bot* authoring operations; the channel an agent runs in is the AppHost value)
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

# CONFIRMED 2026-10-25 (owner go-ahead): flow and copilot, on the owner's probe runs of 2026-10-24 and 2026-10-25 on a tenant whose log records (a 7-day
# window each, counts and Microsoft's labels only; the probe prints no clock time, so the runs are cited by their dates -- the lane ledger's rows RP-1
# and RP-2). flow: CreateFlow and EditFlow returned by a person both times. copilot: CopilotInteraction records under Copilot.M365Copilot.<surface>
# with the identity in auditData, and BotCreate / BotUpdateOperation-BotPublish / BotComponentUpdate returned. powerapps stays off: no Power Apps
# record of any kind was returned. Two questions stay open and are kept UNREAD in Helpers' readers, not here: whose identity an autonomous Copilot
# Studio agent's run carries (its interaction count is held, the metric table's Held), and which key a guest's records carry (a guest's zero is
# never read, Test-AuditLogGuestAccount). A commit that changes the list also edits the five pins that assert it: tests/AuditLogKeepSignals.Tests.ps1
# (the list, its literal and the resets), tests/OrchestratorGuards.Tests.ps1 (the threaded copy, end to end), tests/AuditLogConfirmedFamilies.Tests.ps1
# (the shipped list) and tests/SeatSweep.Tests.ps1 (its worker Describe empties this exact literal in a copy of the tree).
# The CONFIRMATION LIST: the audit-log families whose live acceptance criteria (design spec section 9) have been met in a probe run.
# A family that is not on it stays UNREAD in every consumer: its zeros stay blank in the CSV (condition 5 of Helpers' Test-AuditLogAbsenceMeasurable) and
# its positives change no assessment (owner decision D1, strict, 2026-10-22); they are still collected, stamped on the context and written to the CSV.
# A family joins ONLY by a commit that adds its name here and cites the probe run, by its timestamp, in which its criteria were met. Criteria, per family:
#   powerapps  records of record type powerAppsApp were returned, and LaunchPowerApp is among their operations as Graph spells it;
#   flow       microsoftFlow records were returned with at least one of the four authoring operations (CreateFlow, EditFlow, EditPermissions,
#              PutPermissions) as Graph spells it;
#   copilot    CopilotInteraction records were returned carrying an identity in Learn's form (Copilot.MicrosoftCopilot.<app>) or in the observed
#              alias (Copilot.M365Copilot.<surface>, first seen in the owner's Purview export of 2026-10-24), the identity found where this module reads it
#              (auditData.AppIdentity, then auditData.CopilotEventData.AppIdentity), AND at least one Bot* authoring operation was seen as Graph
#              spells it (else the family's agent-authoring zero stays unread).
# The orchestrator threads a COPY of this list into the TenantContext as AuditLogConfirmedFamilies (Get-AuditLogConfirmedFamilies).
$script:AuditLogConfirmedFamilies = [string[]]@('flow', 'copilot')

# The operation, identity, host and user-type tables that record classification reads. The strings are the ones the design spec names
# and Learn documents; the first real run's probe confirms them as Graph returns them.
#
# The "Launched app" operation of a canvas app.
$script:AuditLogLaunchOperations = [string[]]@('LaunchPowerApp')
# The Power Automate operations that are a person creating, editing or sharing a flow. Delete, permission-removal and trial events, and
# any operation not listed, classify as 'other' and count nothing.
$script:AuditLogFlowAuthoringOperations = [string[]]@('CreateFlow', 'EditFlow', 'EditPermissions', 'PutPermissions')
# The AppIdentity prefixes of a Copilot interaction (Learn, purview/audit-copilot, the AppIdentity row of "Common properties in Copilot
# audit logs", re-read 2026-10-18): the value "typically follows the structure workloadName.appGroup.appName"; the first-party Microsoft 365
# Copilot apps use Copilot.MicrosoftCopilot.<app> (Copilot.MicrosoftCopilot.Microsoft365Copilot, Copilot.MicrosoftCopilot.BizChat), a
# custom Copilot Studio app uses Copilot.Studio.<appId>, and every other product has a family of its own (Copilot.Security.*,
# Copilot.Fabric.*, Copilot.TeamCopilot.*, ConnectedAIApp.*, AIApp.*). A prefix is matched whole, dots included, at the start of the
# value, and needs a remainder that is not blank. This list is the one place the recognised families are written.
# Copilot.M365Copilot.<surface> is an OBSERVED ALIAS of the Microsoft 365 Copilot family (the owner's Purview export of a tenant whose audit log records,
# 2026-10-24, read through a count script; the Graph probe that day read them all as other: Apps, Bizchat, WebChat and CoworkChat, never the documented Copilot.MicrosoftCopilot.* form there); it is not in Learn's schema.
# MicrosoftAgent.<app>.<agent> is a Microsoft first-party agent (61 drafting-agent records in that export): its own family, so it can never
# be read as Microsoft 365 Copilot or as a Copilot Studio agent. Get-AuditLogRecordClass says what each family becomes.
$script:AuditLogIdentityFamilies = @(
    @{ Prefix = 'Copilot.MicrosoftCopilot.'; Family = 'microsoftCopilot' }
    @{ Prefix = 'Copilot.M365Copilot.'; Family = 'microsoftCopilot' }
    @{ Prefix = 'Copilot.Studio.'; Family = 'studio' }
    @{ Prefix = 'MicrosoftAgent.'; Family = 'microsoftAgent' }
)
# The HOST FALLBACK table (owner decision 2026-10-18, "AppIdentity before AppHost"): the AppHost values that classify a Copilot interaction
# which carries NO AppIdentity as a Microsoft 365 Copilot interaction, HOST-ONLY (a class of its own, never a source of counted
# prompts). It holds only hosts that Learn's AppHost table (purview/audit-copilot, "Common AppHost scenarios in Copilot", re-read
# 2026-10-18) documents as an in-app Microsoft 365 Copilot surface that a Copilot Studio agent is not published to. Each entry names its row
# there: the host, the scenario the row describes and the product column, which reads "Microsoft 365 Copilot" for all of them. Being on
# Learn's page is not enough to be here.
$script:AuditLogCopilotFallbackHosts = [string[]]@(
    'Word'               # Copilot in Microsoft Word, the side-pane chat and commands. Product: Microsoft 365 Copilot.
    'WordOnCanvas'       # Copilot inline in the Word document, on the canvas instead of the side pane. Product: Microsoft 365 Copilot.
    'Excel'              # Copilot in Microsoft Excel: analysis, formulas and summaries in a workbook. Product: Microsoft 365 Copilot.
    'PowerPoint'         # Copilot in Microsoft PowerPoint: slides, speaker notes, redesign. Product: Microsoft 365 Copilot.
    'PowerPointOnCanvas' # Copilot on the PowerPoint slides themselves, the embedded form. Product: Microsoft 365 Copilot.
    'OneNote'            # Copilot in Microsoft OneNote notebooks. Product: Microsoft 365 Copilot.
    'OutlookSidepane'    # Copilot in the Outlook side pane, the classic Outlook Copilot experience. Product: Microsoft 365 Copilot.
    'OutlookOnCanvas'    # Copilot inline in Outlook compose, on the email canvas. Product: Microsoft 365 Copilot.
    'Loop'               # Copilot in Microsoft Loop pages and components. Product: Microsoft 365 Copilot.
    'Whiteboard'         # Copilot in Microsoft Whiteboard: brainstorming and organising ideas. Product: Microsoft 365 Copilot.
    'Planner'            # Copilot in Microsoft Planner: plans, task checklists and descriptions. Product: Microsoft 365 Copilot.
    'Stream'             # Copilot in Microsoft Stream. Product: Microsoft 365 Copilot.
    'Forms'              # Copilot in Microsoft Forms: survey questions, quizzes, response analysis. Product: Microsoft 365 Copilot.
    'Designer'           # Copilot in Microsoft Designer. Product: Microsoft 365 Copilot.
    'Bookings'           # Copilot in Microsoft Bookings. Product: Microsoft 365 Copilot.
    'VivaEngage'         # Copilot in Viva Engage: posts and thread summaries. Product: Microsoft 365 Copilot.
    'VivaGoals'          # Copilot in Viva Goals: OKRs and progress. Product: Microsoft 365 Copilot.
    'VivaPulse'          # Copilot in Viva Pulse: survey questions and sentiment. Product: Microsoft 365 Copilot.
)
# Left OUT of the fallback, so a record on one of these hosts without an identity is 'other' (the 20 other rows of Learn's table, and the
# older names): Teams (the host of Learn's own Copilot Studio example, so it cannot tell an agent from Microsoft 365 Copilot), SharePoint
# and OneDrive (Copilot in SharePoint, and a channel Copilot Studio publishes to), the Microsoft 365 Copilot Chat surfaces where agents are
# used (BizChat, Bing, Edge, M365App, Office, Outlook, OfficeCopilotNotebook, OneNoteCopilotNotebook, OfficeCopilotSearchAnswer), the admin
# surfaces (M365AdminCenter, TeamsAdminPortal), the Security Copilot hosts (Copilot in Defender, Copilot in Intune, Microsoft Purview,
# Security Copilot Standalone), and Copilot in Azure, Logic App and Power BI. The older Management API names that Learn's page no longer
# lists (DevUI, BashTool, VivaCopilot, Assist365) are not in the table either.
#
# The host LABELS of the per-user host list (CopilotHosts), a list of their own beside the fallback table. Every AppHost of Learn's table
# (its 38 rows) and BizChat, the Microsoft 365 Copilot Chat client that Learn names beside the table, show their own name, except that the
# Microsoft 365 Copilot Chat surfaces BizChat, Bing, Edge, M365App and Office all show as "Chat". Any other host, a blank one included,
# shows as "Other", so no undocumented string reaches the profile. (Learn's product column also files Outlook, OfficeCopilotNotebook,
# OneNoteCopilotNotebook and OfficeCopilotSearchAnswer under Microsoft 365 Copilot Chat; the design spec makes only the five above "Chat",
# so those four show their own names.)
$script:AuditLogCopilotHostLabelNames = [string[]]@(
    'Bing', 'BizChat', 'Bookings', 'Copilot in Azure', 'Copilot in Defender', 'Copilot in Intune', 'Designer', 'Edge', 'Excel', 'Forms',
    'Logic App', 'Loop', 'M365AdminCenter', 'M365App', 'Microsoft Purview', 'Office', 'OfficeCopilotNotebook', 'OfficeCopilotSearchAnswer',
    'OneDrive', 'OneNote', 'OneNoteCopilotNotebook', 'Outlook', 'OutlookOnCanvas', 'OutlookSidepane', 'Planner', 'Power BI', 'PowerPoint',
    'PowerPointOnCanvas', 'Security Copilot Standalone', 'SharePoint', 'Stream', 'Teams', 'TeamsAdminPortal', 'VivaEngage', 'VivaGoals',
    'VivaPulse', 'Whiteboard', 'Word', 'WordOnCanvas'
)
$script:AuditLogCopilotChatHostNames = [string[]]@('BizChat', 'Bing', 'Edge', 'M365App', 'Office')
$script:AuditLogCopilotChatLabel = 'Chat'
$script:AuditLogCopilotOtherLabel = 'Other'
# The plugin entry that marks Copilot's built-in web search; it is not counted as an enabled plugin.
$script:AuditLogBuiltInPluginName = 'BuiltIn'
$script:AuditLogWebSearchPluginId = 'BingWebSearch'
# The user types of a person. system, application, servicePrincipal, blank and anything else are not people.
$script:AuditLogUserTypes = [string[]]@('regular', 'admin', 'guest')

# The lists behind the probe's DIAGNOSTIC lines (identity fix, owner decisions ID-4 and ID-5, 2026-10-24). They decide nothing about a record: the
# probe prints what they name and masks everything else, because a short string in a record is not necessarily safe to print. Every list is
# finite and compared exactly, without regard to case, and a match prints the list's own spelling, so no pattern of any kind is an allowlist.
# What the probe prints for any identity component, Studio remainder or agent name that is not on a list.
$script:AuditLogMaskedLabel = '<masked>'
# The surface of a Microsoft 365 Copilot identity, the component after Copilot.MicrosoftCopilot. and after Copilot.M365Copilot.: the four surfaces
# the Purview export of a recording tenant showed (Bizchat there and BizChat in Learn are one entry, printed as BizChat) and Learn's Microsoft365Copilot.
$script:AuditLogIdentitySurfaceNames = [string[]]@('Apps', 'BizChat', 'WebChat', 'CoworkChat', 'Microsoft365Copilot')
# The app of a MicrosoftAgent identity, the component after MicrosoftAgent.: the drafting agent's app and the Microsoft 365 apps. The AGENT component
# that follows it is never on a list: it always prints masked.
$script:AuditLogIdentityAgentAppNames = [string[]]@('OutlookDraftsChatSteering', 'Word', 'Excel', 'PowerPoint', 'Outlook')
# The licence types the probe names (the field is undocumented; the Purview export showed Premium, Starter or nothing; no Graph probe has read it yet). Any other value is only counted as
# unrecognised, and no licence type changes a class, a count or a reader (ID-4).
$script:AuditLogLicenceTypeNames = [string[]]@('Premium', 'Starter')
$script:AuditLogLicenceMissing = 'missing'
$script:AuditLogLicenceUnrecognised = 'unrecognised'
# The user types that NAME a non-person actor (Graph's auditLogUserType, plus agent for Purview's type 11, an AI agent, should Graph return it as
# text). Every other value that is not a person (reserved, dcAdmin, partnerTechnician, unknownFutureValue, a missing or non-text type) is unresolved:
# it may be a person who is not the assessed user, or an agent Graph reports as unknownFutureValue, so it is called neither human nor non-human.
$script:AuditLogNonHumanUserTypes = [string[]]@('system', 'application', 'servicePrincipal', 'customPolicy', 'systemPolicy', 'agent')
# The three actor categories of the probe's lines (ID-5), written once.
$script:AuditLogActorHuman = 'eligible human actor'
$script:AuditLogActorNonHuman = 'explicit non-human actor'
$script:AuditLogActorUnresolved = 'missing or unresolved actor'

# Lookups built once from the tables above and from the family definitions, all case-insensitive and ordinal.
$script:AuditLogFamilyNames = [System.Collections.Generic.HashSet[string]]::new([string[]]@($script:AuditLogFamilyDefinitions.Name), [StringComparer]::OrdinalIgnoreCase)
$script:AuditLogLaunchOperationSet = [System.Collections.Generic.HashSet[string]]::new($script:AuditLogLaunchOperations, [StringComparer]::OrdinalIgnoreCase)
$script:AuditLogFlowAuthoringOperationSet = [System.Collections.Generic.HashSet[string]]::new($script:AuditLogFlowAuthoringOperations, [StringComparer]::OrdinalIgnoreCase)
$script:AuditLogUserTypeSet = [System.Collections.Generic.HashSet[string]]::new($script:AuditLogUserTypes, [StringComparer]::OrdinalIgnoreCase)
$script:AuditLogCopilotFallbackHostSet = [System.Collections.Generic.HashSet[string]]::new($script:AuditLogCopilotFallbackHosts, [StringComparer]::OrdinalIgnoreCase)
$script:AuditLogCopilotChatHostSet = [System.Collections.Generic.HashSet[string]]::new($script:AuditLogCopilotChatHostNames, [StringComparer]::OrdinalIgnoreCase)
$script:AuditLogCopilotHostLabels = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($hostTableName in $script:AuditLogCopilotHostLabelNames) {
    $hostTableLabel = $hostTableName
    if ($script:AuditLogCopilotChatHostSet.Contains($hostTableName)) { $hostTableLabel = $script:AuditLogCopilotChatLabel }
    $script:AuditLogCopilotHostLabels.Add($hostTableName, $hostTableLabel)
}
Remove-Variable -Name hostTableName, hostTableLabel -ErrorAction SilentlyContinue
# The probe's lists as lookups from any spelling to the list's own: a match returns the stored spelling, so the probe prints a constant of the list
# and never the text it was given.
$script:AuditLogIdentitySurfaces = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
$script:AuditLogIdentityAgentApps = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
$script:AuditLogLicenceTypes = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($probeListName in $script:AuditLogIdentitySurfaceNames) { $script:AuditLogIdentitySurfaces.Add($probeListName, $probeListName) }
foreach ($probeListName in $script:AuditLogIdentityAgentAppNames) { $script:AuditLogIdentityAgentApps.Add($probeListName, $probeListName) }
foreach ($probeListName in $script:AuditLogLicenceTypeNames) { $script:AuditLogLicenceTypes.Add($probeListName, $probeListName) }
Remove-Variable -Name probeListName -ErrorAction SilentlyContinue
$script:AuditLogNonHumanUserTypeSet = [System.Collections.Generic.HashSet[string]]::new($script:AuditLogNonHumanUserTypes, [StringComparer]::OrdinalIgnoreCase)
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

function Get-AuditLogConfirmedFamilies {
    <#
    .SYNOPSIS
        The confirmation list: the audit-log families whose live acceptance criteria were met in a probe run (design spec section 9). Since 2026-10-25: flow and copilot.
    .DESCRIPTION
        A COPY of the module's list ($script:AuditLogConfirmedFamilies, written beside the family definitions with the criteria per family), so a
        caller that changes what it received cannot change the list. One name per output item, like Get-AuditLogFamilies; wrap the call in @() where a
        single array is needed. The orchestrator threads it into the TenantContext as [string[]]@(Get-AuditLogConfirmedFamilies), where Helpers'
        Test-AuditLogFamilyConfirmed reads it. A family joins the list only by a commit that cites the probe run (by its timestamp) in which its criteria
        were met; until then its zeros stay blank and its positives change no assessment.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    foreach ($family in $script:AuditLogConfirmedFamilies) { $family }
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
        The HOST FALLBACK table: the AppHost values that classify a Copilot interaction with no AppIdentity as Microsoft 365 Copilot.
    .DESCRIPTION
        Word, WordOnCanvas, Excel, PowerPoint, PowerPointOnCanvas, OneNote, OutlookSidepane, OutlookOnCanvas, Loop, Whiteboard, Planner,
        Stream, Forms, Designer, Bookings, VivaEngage, VivaGoals and VivaPulse: the in-app Microsoft 365 Copilot surfaces of Learn's AppHost
        table (purview/audit-copilot, read 2026-10-18) that a Copilot Studio agent is not published to. A copilot-family record that carries
        no AppIdentity and whose AppHost is one of these (compared case-insensitively) is a HOST-ONLY Microsoft 365 Copilot interaction
        (class copilotByHost). A record that carries an identity never consults this table, and Teams, SharePoint, OneDrive and every
        Microsoft 365 Copilot Chat surface are deliberately not in it. This is not the label list of the per-user host summary. One name
        per output item; wrap the call in @() where a single array is needed.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    $script:AuditLogCopilotFallbackHosts
}

# The label the per-user host summary (CopilotHosts) shows for an AppHost: the table's own spelling of the host's name, "Chat" for the five
# Microsoft 365 Copilot Chat surfaces, and "Other" for a host that Learn's table does not list, a blank one included.
function Get-AuditLogCopilotHostLabel {
    [OutputType([string])]
    param([AllowNull()][AllowEmptyString()][string]$AppHost)

    $label = ''
    if (-not [string]::IsNullOrEmpty($AppHost) -and $script:AuditLogCopilotHostLabels.TryGetValue($AppHost, [ref]$label)) { return $label }
    return $script:AuditLogCopilotOtherLabel
}

# The AppIdentity of a copilot-family record, as a normalised family and the place it was found: never the raw value. Learn does not say
# where the property sits in the Graph record, so auditData is read first and auditData.CopilotEventData second, and the FIRST value that is
# not blank after trimming decides. Returns @{ Family; Source }.
#   Family  microsoftCopilot  the value starts with Copilot.MicrosoftCopilot. (Learn's form) or Copilot.M365Copilot. (the observed alias) and
#                             something that is not blank follows it
#           studio            the value starts with Copilot.Studio. and something that is not blank follows it
#           microsoftAgent    the value starts with MicrosoftAgent. and something that is not blank follows it (a Microsoft first-party agent)
#           other             a value is present and is none of these: another product's identity, an unknown family, a recognised prefix with
#                             nothing after it, or a value that is not text at all (present but malformed, so the host is not consulted)
#           absent            no value, or only blank ones
#   Source  auditData or eventData, where the deciding value was found; '' for absent.
# The match is on the whole dotted prefix at the start of the trimmed value, compared case-insensitively. The words Studio, M365Copilot,
# MicrosoftCopilot and MicrosoftAgent are never looked for inside a string. The value is read, classified and dropped: a Studio identity carries an
# application id, so nothing of it is returned, logged or stored.
function Get-AuditLogCopilotIdentity {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][hashtable]$Record)

    $candidates = [System.Collections.Generic.List[object]]::new()
    $auditData = $Record['auditData']
    if ($auditData -is [System.Collections.IDictionary]) { $candidates.Add(@('auditData', $auditData['AppIdentity'])) }
    $eventData = Get-AuditLogCopilotEventData -Record $Record
    if ($null -ne $eventData) { $candidates.Add(@('eventData', $eventData['AppIdentity'])) }

    foreach ($candidate in $candidates) {
        $source = [string]$candidate[0]
        $value = $candidate[1]
        if ($null -eq $value) { continue }
        if ($value -isnot [string]) { return @{ Family = 'other'; Source = $source } }
        $text = $value.Trim()
        if ($text.Length -eq 0) { continue }
        foreach ($known in $script:AuditLogIdentityFamilies) {
            $prefix = [string]$known.Prefix
            if ($text.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase) -and -not [string]::IsNullOrWhiteSpace($text.Substring($prefix.Length))) {
                return @{ Family = [string]$known.Family; Source = $source }
            }
        }
        return @{ Family = 'other'; Source = $source }
    }
    return @{ Family = 'absent'; Source = '' }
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
        Classifies one audit record of a family: launch, flowAuthoring, agentAuthoring, copilot, copilotByHost, agent, firstPartyAgent, other or skip.
    .DESCRIPTION
        A record is the Graph auditLogRecord: id, createdDateTime, operation, userPrincipalName, userType, service and
        auditData. 'skip' comes before any family rule: the actor must be a user (Test-AuditLogUserActor) or the record
        counts nothing, whatever its operation. Then, per family:
          powerapps  launch when the operation is a canvas-app launch (Get-AuditLogLaunchOperations), else other.
          flow       flowAuthoring when the operation is a create, edit or share (Get-AuditLogFlowAuthoringOperations),
                     else other.
          copilot    in this order (owner decision 2026-10-18, "AppIdentity before AppHost"):
                       1. agentAuthoring when the operation is a Bot* authoring operation, whatever the identity or the host.
                       2. A record that carries an AppIdentity (Get-AuditLogCopilotIdentity) is decided by the identity alone and
                          its host is never consulted: agent for Copilot.Studio.<something>, copilot for
                          Copilot.MicrosoftCopilot.<something> and for the observed alias Copilot.M365Copilot.<something>
                          (IDENTITY-CONFIRMED, whatever its host), firstPartyAgent for MicrosoftAgent.<something> on a
                          CopilotInteraction operation (a Microsoft first-party agent: human workload activity and nothing more, never a
                          Copilot interaction, a prompt or a Studio agent; the same identity on any other operation that is not Bot*
                          is other), other for any other value.
                       3. A record with no identity, or a blank one, is decided by its AppHost: copilotByHost when the host is in the
                          fallback table (Get-AuditLogCopilotHosts; HOST-ONLY), else other. A shared or ambiguous host such as Teams
                          is not in the table.
                     Only the copilot class is a source of counted prompts; copilotByHost counts as an interaction only.
        Operations, identity prefixes and hosts compare case-insensitively. An unknown family throws, before the actor is looked at.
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
            # A Bot* operation is agent authoring whatever the identity says, a MicrosoftAgent identity included (identity fix, review finding IF-R3):
            # this check stays FIRST. A change to that precedence is an authoring-policy decision, not part of the identity fix.
            if ($operation.StartsWith('Bot', [System.StringComparison]::OrdinalIgnoreCase)) { return 'agentAuthoring' }
            $identity = Get-AuditLogCopilotIdentity -Record $Record
            switch ($identity.Family) {
                'studio' { return 'agent' }
                'microsoftCopilot' { return 'copilot' }
                # A Microsoft first-party agent counts on the interaction operation alone: another operation is not the interaction the metric names.
                'microsoftAgent' { if ($operation -ieq 'CopilotInteraction') { return 'firstPartyAgent' } return 'other' }
                'other' { return 'other' }
            }
            $eventData = Get-AuditLogCopilotEventData -Record $Record
            $appHost = ''
            if ($null -ne $eventData) { $appHost = [string]$eventData['AppHost'] }
            if ($script:AuditLogCopilotFallbackHostSet.Contains($appHost)) { return 'copilotByHost' }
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

# A user's accumulator: counters, plus sets that exist only to count distinct apps, days and plugins. MetadataRecords counts the
# IDENTITY-CONFIRMED Microsoft 365 Copilot interactions (class 2) that carried message metadata, and PromptCount sums their prompts;
# a host-only class-2 record adds to CopilotInteractions and to neither of them. UndatedInteractions counts the class-2 records whose
# timestamp could not be read: each is an interaction and adds no day to the set, so beside even one of them the day count is a lower
# bound, which the finalized entry says through CopilotDaysVerified. MicrosoftAgentInteractions counts the Microsoft first-party agent
# interactions (class firstPartyAgent) and nothing else is counted for such a record: no Copilot interaction, prompt, day, host, grounded
# or plugin figure, no Studio agent interaction and no authoring event.
function Initialize-AuditLogUserAccumulator {
    return @{
        AppLaunches                = 0
        AppIds                     = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        AppLast                    = $null
        FlowAuthoringEvents        = 0
        CopilotInteractions        = 0
        UndatedInteractions        = 0
        MetadataRecords            = 0
        PromptCount                = 0
        Days                       = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        CopilotLast                = $null
        HostCounts                 = [System.Collections.Generic.Dictionary[string, int]]::new([StringComparer]::OrdinalIgnoreCase)
        Grounded                   = 0
        Plugins                    = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        AgentInteractions          = 0
        AgentAuthoringEvents       = 0
        OtherInteractions          = 0
        MicrosoftAgentInteractions = 0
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

# A Microsoft 365 Copilot interaction (class 2: an identity-confirmed record or a host-only one): the count, the UTC day and last time,
# the host label, whether it was grounded in at least one accessed resource (Contexts are not counted) and the enabled plugins. Its
# prompt metadata is read ONLY when the record is identity-confirmed: a prompt on a host-only record is never counted, and such a
# record is a class-2 record without counted metadata, which keeps the user from a verified zero (owner decision 2026-10-18: a
# host-only match can never supply the COPILOT_RECLAIM veto). A record without CopilotEventData still counts, under the host label Other.
# A record whose timestamp cannot be read ($TimeUtc is $null) counts as an interaction too, adds no day and no last time, and is tallied in
# UndatedInteractions: the user's day count is then a lower bound and the finalized entry's CopilotDaysVerified says so (PR 3, finding R4).
function Add-AuditLogAccumulatorCopilot {
    param([hashtable]$Accumulator, $EventData, $TimeUtc, [bool]$IdentityConfirmed)

    if ($EventData -isnot [System.Collections.IDictionary]) { $EventData = @{} }
    $Accumulator.CopilotInteractions++
    if ($null -ne $TimeUtc) {
        [void]$Accumulator.Days.Add($TimeUtc.ToString($script:AuditLogDateFormat, [System.Globalization.CultureInfo]::InvariantCulture))
        if ($null -eq $Accumulator.CopilotLast -or $TimeUtc -gt $Accumulator.CopilotLast) { $Accumulator.CopilotLast = $TimeUtc }
    }
    else { $Accumulator.UndatedInteractions++ }

    $hostLabel = Get-AuditLogCopilotHostLabel -AppHost ([string]$EventData['AppHost'])
    $hostCount = 0
    [void]$Accumulator.HostCounts.TryGetValue($hostLabel, [ref]$hostCount)
    $Accumulator.HostCounts[$hostLabel] = $hostCount + 1

    $resources = $EventData['AccessedResources']
    if ($null -ne $resources -and @($resources).Count -gt 0) { $Accumulator.Grounded++ }

    Add-AuditLogAccumulatorPlugin -Accumulator $Accumulator -Plugins $EventData['AISystemPlugin']
    if ($IdentityConfirmed) { Add-AuditLogAccumulatorPrompt -Accumulator $Accumulator -Messages $EventData['Messages'] }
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
        to the actor's entry, which is created by the first record that counts. In the copilot family:
          agentAuthoring  AgentAuthoringEvents.
          agent           AgentInteractions (a Copilot Studio identity); nothing else is counted for it.
          firstPartyAgent MicrosoftAgentInteractions (a MicrosoftAgent.* identity on a CopilotInteraction); ALONE: no Copilot interaction,
                          prompt, day, host, grounded or plugin figure, no agent or authoring event and no other-interaction count.
          copilot and     "class 2": CopilotInteractions, CopilotDaysActive, CopilotLastInteractionUtc, CopilotHosts,
          copilotByHost   CopilotGroundedInteractions and CopilotPluginsEnabled. PROMPTS are counted on the copilot class
                          (IDENTITY-CONFIRMED) only: a copilotByHost record (HOST-ONLY) never supplies a prompt, and as a
                          class-2 record with no counted metadata it keeps the user's prompt figure from being a verified zero.
                          DAYS are the distinct UTC days of the class-2 records whose timestamp could be read: a record whose
                          timestamp cannot be read still counts as an interaction and adds no day, so the user's
                          CopilotDaysVerified is $false and the stamper leaves the day count unread (a lower bound is no exact
                          count), the way a zero prompt figure needs CopilotPromptsVerified.
          other           CopilotOtherInteractions, which is for reporting only: another product's identity, an unknown or
                          malformed identity, a host outside the fallback table.
        Returns $true when a user metric changed.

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
        'copilot' { Add-AuditLogAccumulatorCopilot -Accumulator $accumulator -EventData (Get-AuditLogCopilotEventData -Record $Record) -TimeUtc $timeUtc -IdentityConfirmed $true }
        'copilotByHost' { Add-AuditLogAccumulatorCopilot -Accumulator $accumulator -EventData (Get-AuditLogCopilotEventData -Record $Record) -TimeUtc $timeUtc -IdentityConfirmed $false }
        'agent' { $accumulator.AgentInteractions++ }
        'firstPartyAgent' { $accumulator.MicrosoftAgentInteractions++ }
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
    # MetadataRecords counts only identity-confirmed records that carried metadata, so one host-only record (which adds to the
    # interactions and never to MetadataRecords) makes the two differ and blocks the verified zero.
    $promptsVerified = ($interactions -gt 0) -and ([int]$acc.MetadataRecords -eq $interactions)
    $prompts = ''
    if ($acc.PromptCount -gt 0) { $prompts = [int]$acc.PromptCount }
    elseif ($promptsVerified) { $prompts = 0 }
    # The day count holds only the interactions that carried a readable timestamp. With one undated interaction it is a lower bound, so the
    # day count is VERIFIED only when the user has interactions and every one of them was dated (PR 3, R4; the stamper copies a positive day
    # count only on a real $true, the way a zero prompt figure needs CopilotPromptsVerified).
    $daysVerified = ($interactions -gt 0) -and ([int]$acc.UndatedInteractions -eq 0)

    return @{
        AppLaunches                 = [int]$acc.AppLaunches
        AppsDistinct                = [int]$acc.AppIds.Count
        AppLastLaunchUtc            = Format-AuditLogUtcDateTime -Value $acc.AppLast
        FlowAuthoringEvents         = [int]$acc.FlowAuthoringEvents
        CopilotInteractions         = $interactions
        CopilotPrompts              = $prompts
        CopilotPromptsVerified      = [bool]$promptsVerified
        CopilotDaysVerified         = [bool]$daysVerified
        CopilotDaysActive           = [int]$acc.Days.Count
        CopilotLastInteractionUtc   = Format-AuditLogUtcDateTime -Value $acc.CopilotLast
        CopilotHosts                = Format-AuditLogHostSummary -Tally $acc.HostCounts
        CopilotGroundedInteractions = [int]$acc.Grounded
        CopilotPluginsEnabled       = [int]$acc.Plugins.Count
        AgentInteractions           = [int]$acc.AgentInteractions
        AgentAuthoringEvents        = [int]$acc.AgentAuthoringEvents
        CopilotOtherInteractions    = [int]$acc.OtherInteractions
        MicrosoftAgentInteractions  = [int]$acc.MicrosoftAgentInteractions
    }
}

function Complete-AuditLogProfile {
    <#
    .SYNOPSIS
        Turns the profile store into the finalized per-user profile: user principal name -> one flat entry.
    .DESCRIPTION
        Returns a new hashtable keyed by user principal name (case-insensitive). The store is not changed, so the call
        may be repeated. Every entry carries the same seventeen keys: AppLaunches, AppsDistinct, AppLastLaunchUtc,
        FlowAuthoringEvents, CopilotInteractions, CopilotPrompts, CopilotPromptsVerified, CopilotDaysVerified,
        CopilotDaysActive, CopilotLastInteractionUtc, CopilotHosts, CopilotGroundedInteractions, CopilotPluginsEnabled,
        AgentInteractions, AgentAuthoringEvents, CopilotOtherInteractions and MicrosoftAgentInteractions (the Microsoft first-party agent
        interactions, counted nowhere else). Counts are [int]; dates are UTC 'yyyy-MM-ddTHH:mm:ssZ' text or
        ''; CopilotHosts is '' or "Chat 1; Teams 2" (BizChat, Bing, Edge, M365App and Office count as Chat). No name, URL, id or app name of the
        payload, and no user principal name, is in an entry: the user principal name is only the key.

        CopilotPrompts counts the messages with isPrompt = true on the user's IDENTITY-CONFIRMED Microsoft 365 Copilot
        interactions (identity Copilot.MicrosoftCopilot.* or the observed alias Copilot.M365Copilot.*); a prompt on a host-only record, a Copilot Studio agent
        conversation or any other record is never counted. A positive count is kept whatever the user's other
        interactions carried. It is 0 only when EVERY Microsoft 365 Copilot interaction of the user (identity-confirmed or
        host-only) is identity-confirmed and carried message metadata (a Messages array holding at least one message object
        with a boolean isPrompt) and none held a prompt, and it is '' otherwise: no metadata at all, a host-only record
        among them, or a mix of interactions without metadata and zero prompts. CopilotPromptsVerified is $true exactly when
        the user has a Copilot interaction and every one of them is identity-confirmed and carried metadata, so a 0 can be
        told from a blank; a 0 is still a measured zero only after the shared absence predicate says so.

        CopilotDaysActive counts the distinct UTC days of the Microsoft 365 Copilot interactions whose timestamp could be
        read. CopilotDaysVerified is $true exactly when the user has a Copilot interaction and EVERY one of them carried a
        readable timestamp, so a day count beside an undated interaction (a lower bound) can be told from an exact one; the
        interactions themselves are kept either way, and the stamper copies a positive day count only on a real $true.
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

# The back-off wait before the second attempt, in seconds. It doubles with every further attempt.
$script:AuditLogBackoffBaseSeconds = 2
# The number of error records that Invoke-MgGraphRequest (or the helper above it) wrote during the lane's own calls and that
# Invoke-AuditLogGraphAttempt kept off the console. It only goes up and nothing but a module import resets it; Test-AuditLogErrorHandling
# reads it before and after its one call.
$script:AuditLogHiddenErrorRecordCount = 0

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

# The whole seconds from $Now to an HTTP-date Retry-After (RFC 7231 IMF-fixdate, for example 'Wed, 21 Oct 2026 07:28:00 GMT'), or 0 when the
# text is no such date or the date is not after $Now. The date is read with ParseExact, the 'r' format and the invariant culture, as UTC, so
# no culture changes how it reads; only that one form is read (another zone than GMT, the obsolete RFC 850 and asctime forms and a wrong
# weekday are not). The wait is the date minus $Now, rounded UP so it never ends before the date, and at least 1: a date at or before $Now
# gives 0, which the caller reads as "no usable Retry-After" and answers with its back-off. A date beyond the Int32 range is clamped to the
# largest Int32 (a wait the deadline refuses anyway). Without a $Now there is nothing to count from and the answer is 0: this function never
# reads the system clock, the caller passes the reading in.
function Get-AuditLogHttpDateDelay {
    [OutputType([int])]
    param([string]$Text, [Nullable[datetime]]$Now)

    if ($null -eq $Now) { return 0 }
    $at = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($Text, 'r', [System.Globalization.CultureInfo]::InvariantCulture, $script:AuditLogParseStyles, [ref]$at)) { return 0 }
    $waitSeconds = [math]::Ceiling(($at.ToUniversalTime() - $Now.ToUniversalTime()).TotalSeconds)
    if ($waitSeconds -lt 1) { return 0 }
    return [int][math]::Min($waitSeconds, [int]::MaxValue)
}

# The seconds a failed request's Retry-After header asks for, or 0 when the response carries no usable one. Two forms are read: a whole
# number of seconds, digits alone (NumberStyles.None), and an HTTP-date, counted from $Now, the clock reading the caller took after the
# failed attempt (Get-AuditLogHttpDateDelay). Text, a sign, a decimal point, a number too large for an Int32, a header of 0, a date that is
# not after $Now and a date given without a $Now all read as 0. The caller applies its back-off whenever the answer is not above zero.
# A real response's header collection hands over every date its HTTP stack can parse (the obsolete RFC 850 and asctime forms and a zone
# offset too) as the IMF-fixdate of the same instant, so such a date arrives in the one form read here (measured 2026-10-19, pwsh 7.6.4).
function Get-AuditLogRetryAfterDelay {
    [OutputType([int])]
    param($Response, [Nullable[datetime]]$Now)

    if ($null -eq $Response) { return 0 }
    foreach ($header in $Response.Headers) {
        if ($header.Key -ne 'Retry-After') { continue }
        $seconds = 0
        $text = [string]($header.Value | Select-Object -First 1)
        if ([int]::TryParse($text, [System.Globalization.NumberStyles]::None, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$seconds)) { return $seconds }
        return Get-AuditLogHttpDateDelay -Text $text -Now $Now
    }
    return 0
}

# One attempt at one request, through Invoke-GraphWithRetry with -MaxRetries 0: the helper makes exactly one attempt and does not
# sleep. A failure of the request is a result, not an exception. Returns @{ Succeeded; Response; Status; ErrorName; FailedResponse;
# Retryable }; ErrorName is the exception type name only. FailedResponse is the HTTP response of a failed request ($null when there
# was none), kept for the caller to read its Retry-After header against a clock reading of its own, taken after the attempt; it is
# never copied into an outcome, an error text or a log.
#
# Revision 8d (2026-10-20): the attempt never reads or changes the Graph SDK request context (Get-MgRequestContext,
# Set-MgRequestContext). The SDK keeps its own defaults inside the call, its retries and its timeout (Microsoft.Graph.Authentication
# 2.36.1: 3 retries, a retry delay of 3 seconds and a client timeout of 300 seconds that covers the whole call, retries included), so
# a call that has started can keep waiting or retrying beyond the deadline until it completes or times out; what the lane guarantees
# is that none STARTS after the deadline (Invoke-AuditLogRequest). The context is left alone because changing it breaks later calls: in
# 2.36.1 (unchanged in 2.41.1) Set-MgRequestContext makes the SDK discard its cached HTTP client, and the next call rebuilds it from the
# SDK's session environment, which a request with an absolute URI replaces with one that has no sign-in authority and does not
# restore. On the first probe run, when the lane still lowered the context for each call, every Graph call after the first accepted
# search failed with a UriFormatException. Leaving the context alone removes the trigger the lane added; it does not repair the SDK.
#
# Revision 8d, the error records the call WRITES. In 2.36.1 (InvokeMgGraphRequest.cs) a request that fails with an HTTP status (4xx, 5xx)
# fails in the cmdlet's asynchronous part: ThrowTerminatingError records the error, the caller's catch receives it with its status, and no
# extra record is written. A failure BEFORE the request is sent (the first probe run's UriFormatException, raised while the HTTP client is
# built, about line 1029) is caught by ProcessRecordAsync's outer catch (about line 1075); ProcessRecord then WRITES one non-terminating
# record, a PipelineStoppedException with the message "The pipeline has been stopped." (about lines 1094-1110), while the caller's catch
# still receives the real error. The first probe run showed that case: one such line on the console for every failed call, and a failure
# the lane's catch still saw (traced by the phase B review on a replica of the cmdlet's control flow over the SDK's own async runtime).
# So the call is made with stream 2 merged into the pipeline and sorted out record by record as it passes: an
# ErrorRecord is counted in $script:AuditLogHiddenErrorRecordCount and dropped, anything else is the response, unchanged (a hashtable is
# not enumerated; none, one or many outputs read as from a plain assignment). The records are counted as they pass because a call that
# throws after writing one would lose what an array assignment, @(... 2>&1), was still collecting. A call that threw is judged by what it
# threw, exactly as before: its HTTP status, its Retry-After header, its exception type. A call that wrote an error record and did NOT
# throw failed, whatever it returned: it is a failed attempt with status 0 and the first record's exception type name, retryable by the
# usual status rule, never a success with an empty response. There is no -ErrorAction on the call: the capture is the one mechanism (on
# the replica, -ErrorAction Stop still let the caller catch the first recorded error and wrote no record, and today's Invoke-GraphWithRetry
# is a simple function that ignores the argument anyway, measured 2026-10-20); the source pin in tests/AuditLogCollection.Tests.ps1 keeps
# the call free of it.
# There is no preference variable either, and no change to Invoke-GraphWithRetry. Nothing of a record is kept but its count and, in
# that last case, its exception type name: no message, URI or target object is logged, printed or copied.
function Invoke-AuditLogGraphAttempt {
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$Method,
        [Parameter(Mandatory)][string]$Uri,
        [string]$Body
    )

    $attempt = @{ Succeeded = $false; Response = $null; Status = 0; ErrorName = ''; FailedResponse = $null; Retryable = $false }
    $written = [System.Collections.Generic.List[System.Management.Automation.ErrorRecord]]::new()
    try {
        # A body is JSON in this lane; the content type is stated because Invoke-MgGraphRequest documents no default.
        $bodyArguments = @{}
        if (-not [string]::IsNullOrEmpty($Body)) { $bodyArguments = @{ Body = $Body; ContentType = 'application/json' } }
        $response = Invoke-GraphWithRetry -Method $Method -Uri $Uri -MaxRetries 0 @bodyArguments 2>&1 | ForEach-Object { if ($_ -is [System.Management.Automation.ErrorRecord]) { $written.Add($_) } else { $_ } }
        if ($written.Count -eq 0) {
            $attempt.Response = $response
            $attempt.Succeeded = $true
        }
        else {
            # Written and not thrown: a failed attempt without an HTTP status, named by the type of the first record.
            $attempt.ErrorName = 'ErrorRecord'
            if ($null -ne $written[0].Exception) { $attempt.ErrorName = $written[0].Exception.GetType().Name }
            $attempt.Retryable = Test-AuditLogRetryableStatus -Status $attempt.Status
        }
    }
    catch {
        $failure = $_
        $httpResponse = $null
        if ($failure.Exception.PSObject.Properties['Response']) { $httpResponse = $failure.Exception.Response }
        if ($null -ne $httpResponse -and $null -ne $httpResponse.StatusCode) { $attempt.Status = [int]$httpResponse.StatusCode }
        $attempt.ErrorName = $failure.Exception.GetType().Name
        $attempt.FailedResponse = $httpResponse
        $attempt.Retryable = Test-AuditLogRetryableStatus -Status $attempt.Status
    }
    finally {
        $script:AuditLogHiddenErrorRecordCount += $written.Count
    }
    return $attempt
}

# The one rule for a wait that ends at a not-before time, shared by the request wrapper and the drain so they cannot disagree again (Task 5
# review item A): the whole seconds from $Now to $NotBefore, rounded UP so the wait never ends early, or -1 when waiting them would leave
# less than one whole second of $Deadline (a wait for nothing: the wrapper hands the time back without sleeping, and the drain stops
# waiting for it).
function Measure-AuditLogWait {
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][datetime]$Now,
        [Parameter(Mandatory)][datetime]$NotBefore,
        [Parameter(Mandatory)][datetime]$Deadline
    )

    $waitSeconds = [math]::Ceiling(($NotBefore - $Now).TotalSeconds)
    if ([math]::Floor(($Deadline - $Now).TotalSeconds - $waitSeconds) -lt 1) { return -1 }
    return [int]$waitSeconds
}

function Invoke-AuditLogRequest {
    <#
    .SYNOPSIS
        One Graph request of the audit-log lane, with the lane's own attempts, waits and deadline. Private.
    .DESCRIPTION
        Every Graph call of the lane, POST and GET, goes through this function. It makes each attempt through
        Invoke-GraphWithRetry with -MaxRetries 0 (Invoke-AuditLogGraphAttempt), so the helper makes one attempt and never
        sleeps: this function owns every attempt, every wait and the deadline. It never reads or changes the Graph SDK request
        context (revision 8d).

        The deadline limits when a request STARTS, not when it ends. Before EVERY attempt, the first included, the clock is read:
          - The remaining time is the whole seconds left to Deadline (rounded DOWN). When less than one whole second is
            left no request starts and the outcome is Throttled. A request that has started is not cut short: the Graph SDK
            keeps its own default retries and timeout inside it (300 seconds over the whole call), so it can end after the
            deadline.
          - A NotBeforeUtc still in the future is waited out, once, when that wait leaves at least one whole second of
            the deadline (Measure-AuditLogWait: whole seconds, rounded up; the drain applies the same rule). When it does
            not, nothing is waited and the outcome is Throttled, carrying that NotBeforeUtc (the caller's drain honours it
            later). The clock is read again after a wait.

        A failure of 429, of any 5xx, or with no HTTP status at all (a timeout) is retried, up to MaxAttempts attempts.
        The wait is the Retry-After header's whole seconds when it has a usable one (for an HTTP-date, the whole seconds from the
        clock after the failed attempt to that date, rounded up), otherwise 2 seconds doubling with every attempt (2, 4, 8 ...),
        and it is treated exactly like a NotBeforeUtc, so a wait that would cross the
        deadline is never started: the outcome is Throttled at once, with the time the wait would have ended as
        NotBeforeUtc. After the last attempt the outcome is Throttled without a wait, with the time a further attempt
        could have been made. Every other status (400, 401, 403, 404 ...) is a Failed outcome at once, with its status
        and no retry.

        A failure, a throttle and a passed deadline are all outcomes, never exceptions.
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
        The UTC instant the request's budget ends at: no request starts after it and no wait of this wrapper ends after it; a request already
        running is not cut short and can end later.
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
            $waitSeconds = Measure-AuditLogWait -Now $now -NotBefore $notBefore -Deadline $deadlineUtc
            if ($waitSeconds -lt 0) {
                return Initialize-AuditLogRequestOutcome -Throttled $true -Status $lastStatus -NotBeforeUtc $notBefore -ErrorText $lastError
            }
            & $Sleep $waitSeconds | Out-Null
            $now = ([datetime](& $Clock)).ToUniversalTime()
        }
        $remaining = [math]::Floor(($deadlineUtc - $now).TotalSeconds)
        if ($remaining -lt 1) {
            return Initialize-AuditLogRequestOutcome -Throttled $true -Status $lastStatus -ErrorText $lastError
        }

        $attemptNumber++
        $result = Invoke-AuditLogGraphAttempt -Method $Method -Uri $Uri -Body $Body
        if ($result.Succeeded) {
            return Initialize-AuditLogRequestOutcome -Ok $true -Status 200 -Response $result.Response
        }

        $lastStatus = $result.Status
        $lastError = "$($result.ErrorName), status $($result.Status)"
        if (-not $result.Retryable) {
            return Initialize-AuditLogRequestOutcome -Status $lastStatus -ErrorText $lastError
        }
        $backoffSeconds = [int]($script:AuditLogBackoffBaseSeconds * [math]::Pow(2, $attemptNumber - 1))
        # The clock AFTER the failed attempt: a wait counts from the moment the answer arrived, and an HTTP-date Retry-After is read against
        # this same reading (Get-AuditLogRetryAfterDelay never reads a clock of its own).
        $failedAt = ([datetime](& $Clock)).ToUniversalTime()
        $retryAfterSeconds = Get-AuditLogRetryAfterDelay -Response $result.FailedResponse -Now $failedAt
        $waitSeconds = if ($retryAfterSeconds -gt 0) { $retryAfterSeconds } else { $backoffSeconds }
        $notBefore = $failedAt.AddSeconds($waitSeconds)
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
# $true, $false or $null (unread). MaxInFlight is the limit Start was given (1 to 50, default 40): the drain keeps at most that many
# searches in flight, and reads 40 from a hand-built handle that has none.
function Initialize-AuditLogHandle {
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][hashtable]$Window,
        [AllowNull()]$IngestionEnabled,
        [Parameter(Mandatory)][int]$MaxInFlight
    )

    return @{
        Submitted        = $false
        SubmitThrottled  = $false
        NotBeforeUtc     = $null
        WindowDays       = [int]$Window.WindowDays
        WindowStartUtc   = $Window.StartUtc
        WindowEndUtc     = $Window.EndUtc
        IngestionEnabled = $IngestionEnabled
        MaxInFlight      = $MaxInFlight
        Slices           = @()
        Pending          = @()
        SkipReason       = ''
    }
}

# One WARN log line and one SkippedWarnings line, the same text, for a submission that was skipped, throttled or failed (the
# drain writes its own warnings through it too).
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

# The sentence a 403 adds to Start's first-submission warning. A search the service refuses with 403 BEFORE any search was accepted may
# mean the application permission was never granted (the setup script asks for it); the warning only says it may be missing.
$script:AuditLogPermissionHint = 'the AuditLogsQuery.Read.All application permission may be missing'
# The sentence a 403 adds to the drain's family warning (plan revision 8a, owner decision 2026-10-18 on the poll permission). A poll or a
# page is only ever refused AFTER its search was accepted, so the permission that submits searches, AuditLogsQuery.Read.All, is evidently
# granted: this sentence says that, and names the permission Microsoft's page for reading a search's status lists instead, which this
# audit does not request. It is fixed text, and it never says the permission may be missing: that wording is Start's alone.
$script:AuditLogDrainForbiddenHint = 'refused with status 403 after the search was accepted, so AuditLogsQuery.Read.All is granted (Microsoft''s page for reading a search''s status names ThreatIntelligence.Read.All, which this audit does not request)'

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
        # The lead already says the budget may have run out, so a throttle with no detail of its own (the budget simply ran out) adds none.
        $detail = ''
        if (-not [string]::IsNullOrEmpty($Result.Detail)) { $detail = " ($($Result.Detail))" }
        return "Audit log - submission stopped at the ${search}: throttled, or the submit time budget ran out${detail}; the searches not yet submitted are left for the drain."
    }
    if ($NothingAccepted) {
        $permissionHint = ''
        if ($Result.Status -eq 403) { $permissionHint = '; ' + $script:AuditLogPermissionHint }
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
# is the wrapper's Error text (an exception type name and a status; empty when the budget simply ran out, which the warning's lead
# already says) or a fixed sentence; an unexpected exception is reported
# by its type name alone, because its message could carry a URI or a payload value. NotBeforeUtc is the drain's: a time before
# which no request starts, which the wrapper waits out inside the deadline or hands back (Start passes none).
function Submit-AuditLogSlice {
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][hashtable]$Slice,
        [Parameter(Mandatory)][datetime]$Deadline,
        [Parameter(Mandatory)][scriptblock]$Clock,
        [Parameter(Mandatory)][scriptblock]$Sleep,
        [Nullable[datetime]]$NotBeforeUtc = $null
    )

    $result = @{ Kind = 'failed'; QueryId = ''; Status = 0; NotBeforeUtc = $null; Detail = '' }
    try {
        $body = ConvertTo-Json -InputObject (Get-AuditLogQueryBody -Family $Slice.Family -Slice $Slice) -Depth $script:AuditLogBodyJsonDepth -Compress
        $outcome = Invoke-AuditLogRequest -Method POST -Uri $script:AuditLogQueriesUri -Body $body -Deadline $Deadline -NotBeforeUtc $NotBeforeUtc -Clock $Clock -Sleep $Sleep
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
        starts no request once it has passed and none of its own waits crosses it; a request already running can end later.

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
        WindowStartUtc; WindowEndUtc; IngestionEnabled [bool or $null]; MaxInFlight [int]; Slices; Pending; SkipReason [string] }. SkipReason is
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
        The most searches submitted by this step, 1 to 50 (default 40, below the service's baseline of 50). It is stored on the handle
        (MaxInFlight), and the drain keeps at most that many searches in flight.
    .PARAMETER SubmitBudgetSeconds
        The seconds the submit step may spend, waits included (default 120). It limits when a request starts: none starts after
        it, and a request already running can end later.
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
    $handle = Initialize-AuditLogHandle -Window $window -IngestionEnabled $ingestion -MaxInFlight $MaxInFlight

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

# ---------------------------------------------------------------------------------------------------------------------
# Draining the searches: Complete-AuditLogQueries and the default result
# ---------------------------------------------------------------------------------------------------------------------

# The most searches the drain keeps queued or running at once when the handle does not say: the number Start-AuditLogQueries defaults
# MaxInFlight to, below the service's baseline of 50 queued or running searches per tenant. A handle that Start built carries the
# MaxInFlight it was given (Handle.MaxInFlight, an integer from 1 to 50) and the drain keeps to that; this default stands for a hand-built
# handle without one, or with a value that is not an integer from 1 to 50.
$script:AuditLogDrainMaxInFlight = 40
$script:AuditLogInFlightLowest = 1
$script:AuditLogInFlightHighest = 50
# The search states that end a search without records. Every other state (notStarted, running, unknownFutureValue, anything
# else, or no state at all) leaves the search in flight until the drain's deadline.
$script:AuditLogFailedQueryStatuses = [string[]]@('failed', 'cancelled')
# The title of the drain's progress bar.
$script:AuditLogProgressActivity = 'Reading the audit log'
# The fewest seconds of the drain's own clock between two of its console lines while it waits (Write-AuditLogDrainHeartbeat).
$script:AuditLogHeartbeatSeconds = 60

# One family's entry of the result. Every figure comes from the same few facts, so the default result (no slices at all) and a
# drained one cannot drift apart. Loaded is "some data successfully read" (the service returned a record, or a slice was read
# to its end), Complete is "every slice was read to its end" (a slice that hit the record limit was not), PipelineObserved is
# "the service returned a record, whether or not any table classifies it".
function Get-AuditLogFamilyResult {
    [OutputType([hashtable])]
    param(
        [int]$SliceCount = 0,
        [int]$SlicesDrained = 0,
        [int]$DaysRead = 0,
        [int]$ReturnedCount = 0,
        [int]$RecordCount = 0
    )

    return @{
        Loaded           = ($ReturnedCount -gt 0) -or ($SlicesDrained -gt 0)
        Complete         = ($SlicesDrained -eq $SliceCount)
        PipelineObserved = ($ReturnedCount -gt 0)
        DaysRead         = $DaysRead
        SlicesDrained    = $SlicesDrained
        SliceCount       = $SliceCount
        RecordCount      = $RecordCount
        ReturnedCount    = $ReturnedCount
    }
}

function Get-LoaAuditCollectionOutcome {
    <#
    .SYNOPSIS
        Describe a finished audit-log run without changing the collector's evidence.
        The synchronous drain can warn even after the last successful read.
    #>
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][hashtable]$Handle,
        [Parameter(Mandatory)][hashtable]$Result,
        [Parameter(Mandatory)][bool]$Requested,
        [Parameter(Mandatory)][bool]$DrainWarned
    )
    $outcome = @{
        State = 'NotRequested'; RecoveredSubmission = $false; SkipReason = 'SkipAuditLog'
        Planned = 0; Drained = 0; CompleteFamilies = 0; RequiredWarnings = 0
    }
    if (-not $Requested) { return $outcome }
    if (-not $Handle.Submitted) {
        # The result still holds the deliberately skipped default in this case.
        $outcome.State = 'Unavailable'
        $outcome.SkipReason = [string]$Handle.SkipReason
        return $outcome
    }

    $outcome.SkipReason = [string]$Result.SkipReason
    if ($Handle.SkipReason) { $outcome.SkipReason = $Handle.SkipReason }
    $expected = @(Get-AuditLogFamilies)
    $outcome.Planned = @($Handle.Slices).Count
    $returned = 0
    foreach ($name in $expected) {
        if ($null -eq $Result.Families) { break }
        $family = $Result.Families[$name]
        $planned = @($Handle.Slices | Where-Object { $_.Family -eq $name }).Count
        $outcome.Drained += [int]$family.SlicesDrained
        $returned += [int]$family.ReturnedCount
        if ($planned -gt 0 -and $family.Loaded -and $family.Complete -and
            $family.SliceCount -eq $planned -and $family.SlicesDrained -eq $planned) {
            $outcome.CompleteFamilies++
        }
    }

    # Write-AuditLogDrainWarning emits one notice per incomplete family and
    # another for an unverified empty result. Never retire an unexplained gap.
    $outcome.RequiredWarnings = $expected.Count - $outcome.CompleteFamilies
    $unverified = $outcome.SkipReason -eq 'no-records-unverified' -or
        ($outcome.Drained -gt 0 -and $returned -eq 0 -and $Handle.IngestionEnabled -ne $true)
    if ($unverified) {
        $outcome.RequiredWarnings++
        $outcome.State = 'Unverified'
    }
    elseif (-not $Result.AuditLogLoaded) { $outcome.State = 'Failed' }
    elseif (-not $Result.AuditLogComplete -or $outcome.SkipReason -or $outcome.RequiredWarnings -or
        $outcome.Drained -ne $outcome.Planned -or $Handle.Pending.Count -or
        @($Handle.Slices | Where-Object { $_.Status -ne 'submitted' }).Count) {
        $outcome.State = 'Partial'
    }
    elseif ($DrainWarned) { $outcome.State = 'Fault' }
    elseif ($Handle.SubmitThrottled) {
        $outcome.State = 'Recovered'
        $outcome.RecoveredSubmission = $true
    }
    else { $outcome.State = 'Complete' }
    return $outcome
}

function Get-AuditLogDefaultResult {
    <#
    .SYNOPSIS
        The audit-log result of a run that collected nothing: every key of the drained result at its default.
    .DESCRIPTION
        The orchestrator seeds its audit-log result with this before either call, so every key exists whatever happens. Nothing
        is loaded, nothing was missed (Complete is $true: there was no slice to leave unread), no day was read, the profile is
        empty and every family reads Loaded $false, Complete $true, PipelineObserved $false, DaysRead 0, SlicesDrained 0,
        SliceCount 0, RecordCount 0 and ReturnedCount 0. Complete-AuditLogQueries returns exactly these keys, at exactly these
        types.
    .PARAMETER SkipReason
        Why nothing was collected; 'SkipAuditLog' by default (the run was started with -SkipAuditLog).
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([string]$SkipReason = 'SkipAuditLog')

    $families = @{}
    foreach ($family in @(Get-AuditLogFamilies)) { $families[$family] = Get-AuditLogFamilyResult }
    return @{
        AuditLogLoaded     = $false
        AuditLogComplete   = $true
        AuditLogWindowDays = 0
        AuditLogDaysRead   = 0
        AuditLogProfile    = @{}
        SkipReason         = $SkipReason
        Families           = $families
    }
}

# The drain's working state. Items has one entry per slice of a known family: the handle's slice object, its family, the ticks
# the slice covers, its search id, its Phase ('queued' = waiting to be submitted, 'running' = accepted and not read yet, 'done')
# and, once done, its Outcome: drained (read to its end), capped (read to its end but the search hit the record limit), partial
# (a page or a record could not be read, or the deadline ended the paging), failed (the search failed or was cancelled, or
# could not be polled) or not-submitted (the submission failed, or Start gave it no search). A slice still queued or running when the drain
# ends is counted as not submitted or not finished. Queue holds the queued items in the order they are submitted. NotBefore is
# the instant before which the next submission is not made; SubmitClosed says no submission can follow in this drain. MaxInFlight is
# the most searches kept running at once. Forbidden says, per family, that a poll or a page was refused with 403. WaitMinutes is the
# drain's bound and StartedUtc its start (the deadline less the bound), both for the console lines; HeartbeatUtc is when the last
# console line while waiting was written, the start until the first.
function Initialize-AuditLogDrainState {
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][hashtable]$Handle,
        [Parameter(Mandatory)][datetime]$Deadline,
        [Parameter(Mandatory)][int]$WaitMinutes,
        [Parameter(Mandatory)][scriptblock]$Clock,
        [Parameter(Mandatory)][scriptblock]$Sleep,
        [Parameter(Mandatory)][int]$PollSeconds,
        [scriptblock]$Observe
    )

    # One set of record ids per family for the whole drain, and nothing is put into it but by Add-AuditLogRecord: a pre-inserted
    # id would make that function count nothing.
    $seen = @{}
    $recordCounts = @{}
    $unreadable = @{}
    $forbidden = @{}
    foreach ($family in @(Get-AuditLogFamilies)) {
        $seen[$family] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $recordCounts[$family] = 0
        $unreadable[$family] = 0
        $forbidden[$family] = $false
    }

    # The in-flight limit: the MaxInFlight Start stored on the handle when it is an integer from 1 to 50, else the default of 40.
    $maxInFlight = $script:AuditLogDrainMaxInFlight
    $handleLimit = $Handle['MaxInFlight']
    if (($handleLimit -is [int] -or $handleLimit -is [long]) -and $handleLimit -ge $script:AuditLogInFlightLowest -and $handleLimit -le $script:AuditLogInFlightHighest) {
        $maxInFlight = [int]$handleLimit
    }

    $items = [System.Collections.Generic.List[hashtable]]::new()
    $queue = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($slice in @($Handle.Slices)) {
        if ($slice -isnot [hashtable] -or -not $script:AuditLogFamilyNames.Contains([string]$slice.Family)) { continue }
        # The days a slice covers are only needed for DaysRead; a slice with no usable bounds covers none, and says so quietly.
        $ticks = [long]0
        if ($slice.StartUtc -is [datetime] -and $slice.EndUtc -is [datetime]) { $ticks = ([datetime]$slice.EndUtc).Ticks - ([datetime]$slice.StartUtc).Ticks }
        $item = @{
            Slice       = $slice
            Family      = ([string]$slice.Family).ToLowerInvariant()
            Ticks       = $ticks
            QueryId     = ''
            Phase       = 'done'
            Outcome     = 'not-submitted'
            NextPollUtc = $null
        }
        # The slice's Status says what it is; its QueryId is blank for a pending slice ('' from Start, $null in a hand-built
        # handle) and for a not-submitted one alike, so the id alone would pick the wrong slices.
        if ($slice.Status -eq 'pending') {
            $item.Phase = 'queued'
            $item.Outcome = ''
            $queue.Add($item)
        }
        elseif ($slice.Status -eq 'submitted' -and -not [string]::IsNullOrEmpty([string]$slice.QueryId)) {
            $item.Phase = 'running'
            $item.Outcome = ''
            $item.QueryId = [string]$slice.QueryId
        }
        $items.Add($item)
    }

    $notBefore = $null
    if ($Handle.NotBeforeUtc -is [datetime]) { $notBefore = ([datetime]$Handle.NotBeforeUtc).ToUniversalTime() }
    $startedUtc = $Deadline.ToUniversalTime().AddMinutes(-$WaitMinutes)
    return @{
        Handle       = $Handle
        Deadline     = $Deadline.ToUniversalTime()
        WaitMinutes  = $WaitMinutes
        StartedUtc   = $startedUtc
        HeartbeatUtc = $startedUtc
        Clock        = $Clock
        Sleep        = $Sleep
        PollSeconds  = $PollSeconds
        Observe      = $Observe
        Items        = $items
        Queue        = $queue
        NotBefore    = $notBefore
        SubmitClosed = $false
        MaxInFlight  = $maxInFlight
        Store        = New-AuditLogProfileStore
        Seen         = $seen
        RecordCounts = $recordCounts
        Unreadable   = $unreadable
        Forbidden    = $forbidden
        Fault        = ''
    }
}

function Get-AuditLogDrainNow {
    [OutputType([datetime])]
    param([Parameter(Mandatory)][hashtable]$State)

    return ([datetime](& $State.Clock)).ToUniversalTime()
}

# A member of a Graph answer: the key of a dictionary or the property of an object, $null when it is not there (PowerShell's
# index syntax returns $null for a missing key of any dictionary; only the .Item() method throws). The value comes back as it
# is, an array included: the leading comma keeps a one-element array from being unrolled into its element.
function Get-AuditLogMember {
    param($Source, [Parameter(Mandatory)][string]$Name)

    if ($null -eq $Source) { return $null }
    if ($Source -is [System.Collections.IDictionary]) { return , $Source[$Name] }
    $property = $Source.PSObject.Properties[$Name]
    if ($null -ne $property) { return , $property.Value }
    return $null
}

# The URI of one search, or of its records. The id is escaped: it comes from the service.
function Get-AuditLogQueryUri {
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$QueryId, [switch]$Records)

    $uri = $script:AuditLogQueriesUri + '/' + [uri]::EscapeDataString($QueryId)
    if ($Records) { $uri += '/records' }
    return $uri
}

# What a poll answer says: Status (the search state as text, '' when there is none or it is not text; it is only ever compared
# with -eq and -contains, which ignore case) and Capped (the search stopped at its record limit: only a boolean true counts).
# Learn's sample for the get call shows the search wrapped in a value member; an answer with no status of its own is read from
# that member when it holds one.
function Get-AuditLogQueryProgress {
    [OutputType([hashtable])]
    param($Response)

    $source = $Response
    if ($null -eq (Get-AuditLogMember -Source $source -Name 'status')) {
        $wrapped = Get-AuditLogMember -Source $source -Name 'value'
        if ($wrapped -is [System.Collections.IDictionary]) { $source = $wrapped }
    }
    $status = Get-AuditLogMember -Source $source -Name 'status'
    $flag = Get-AuditLogMember -Source $source -Name 'isRecordCountLimitExceeded'
    $text = ''
    if ($status -is [string]) { $text = $status.Trim() }
    return @{ Status = $text; Capped = (($flag -is [bool]) -and $flag) }
}

# Return the URI unchanged, an empty string at the end, or null for a malformed continuation.
function Get-AuditLogNextLink {
    [OutputType([string])]
    param($Page)

    $next = Get-AuditLogMember -Source $Page -Name '@odata.nextLink'
    if ($null -ne $next -and $next -isnot [string]) { return $null }
    if (-not [string]::IsNullOrWhiteSpace($next)) { return $next }
    return ''
}

# A GET of the drain through the lane's one request wrapper. The wrapper never throws; this adds the same promise for anything
# unexpected (a failed request is an outcome, never an exception) and keeps the exception's message, which could carry a URI,
# out of it: only its type name is kept.
function Invoke-AuditLogDrainRequest {
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][hashtable]$State, [Parameter(Mandatory)][string]$Uri)

    try {
        return Invoke-AuditLogRequest -Method GET -Uri $Uri -Deadline $State.Deadline -Clock $State.Clock -Sleep $State.Sleep
    }
    catch {
        return Initialize-AuditLogRequestOutcome -ErrorText "$($_.Exception.GetType().Name), unexpected error"
    }
}

function Close-AuditLogDrainSlice {
    param([Parameter(Mandatory)][hashtable]$Item, [Parameter(Mandatory)][string]$Outcome)

    $Item.Phase = 'done'
    $Item.Outcome = $Outcome
}

# Whether a Messages value carries message metadata: at least one message object with a BOOLEAN isPrompt. The same rule
# Add-AuditLogAccumulatorPrompt applies to the prompt figure, so the observer and the profile cannot disagree about it.
function Test-AuditLogPromptFlag {
    [OutputType([bool])]
    param($Messages)

    foreach ($message in @($Messages)) {
        if ($message -is [System.Collections.IDictionary] -and $message['isPrompt'] -is [bool]) { return $true }
    }
    return $false
}

# One identity component or licence type as the probe prints it: the spelling of the finite list ($Allowed) when the text is on it (compared exactly,
# without regard to case), else $Otherwise. The text that was given is never returned.
function Get-AuditLogAllowedLabel {
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][System.Collections.Generic.Dictionary[string, string]]$Allowed,
        [AllowNull()][AllowEmptyString()][string]$Value,
        [Parameter(Mandatory)][string]$Otherwise
    )

    $listed = ''
    if (-not [string]::IsNullOrEmpty($Value) -and $Allowed.TryGetValue($Value, [ref]$listed)) { return $listed }
    return $Otherwise
}

# The FORM of a copilot-family record's AppIdentity, for the probe only (identity fix, owner decision ID-5, review finding IF-R1): the identity's shape
# with every component that is not on a finite list replaced by <masked>, so that nothing of the record reaches the probe except a constant of this module.
#   Learn's form, the alias    Copilot.MicrosoftCopilot.<surface> and Copilot.M365Copilot.<surface>: the surface when it is on the list, else <masked>;
#                              each further component <masked> (one mask apiece: the shape shows, the text does not)
#   a Studio identity          Copilot.Studio.<masked>, whatever follows the prefix
#   a first-party agent        MicrosoftAgent.<app>.<masked>: the app when it is on the list, else <masked>; the AGENT component and every further
#                              one always <masked>: no name pattern is an allowlist
#   any other value            <masked> as a whole: another product's identity, an unknown family, a recognised prefix with nothing after it, a value
#                              that is not text
#   no identity                ''
# The label of a recognised identity is the table's own spelling of its prefix without the closing dot. The identity is the one
# Get-AuditLogCopilotIdentity returned for the record, so the form and the family cannot disagree about which value decided.
function Get-AuditLogIdentityForm {
    [OutputType([string])]
    param([Parameter(Mandatory)][hashtable]$Record, [Parameter(Mandatory)][hashtable]$Identity)

    $masked = $script:AuditLogMaskedLabel
    $family = [string]$Identity.Family
    if ($family -eq 'absent') { return '' }
    $value = $null
    if ($Identity.Source -eq 'auditData' -and $Record['auditData'] -is [System.Collections.IDictionary]) { $value = $Record['auditData']['AppIdentity'] }
    elseif ($Identity.Source -eq 'eventData') {
        $eventData = Get-AuditLogCopilotEventData -Record $Record
        if ($null -ne $eventData) { $value = $eventData['AppIdentity'] }
    }
    if ($family -eq 'other' -or $value -isnot [string]) { return $masked }
    $text = $value.Trim()
    foreach ($known in $script:AuditLogIdentityFamilies) {
        $prefix = [string]$known.Prefix
        if (-not $text.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        $label = $prefix.Substring(0, $prefix.Length - 1)
        $parts = $text.Substring($prefix.Length).Split('.')
        switch ([string]$known.Family) {
            'studio' { return $label + '.' + $masked }
            'microsoftCopilot' { $first = Get-AuditLogAllowedLabel -Allowed $script:AuditLogIdentitySurfaces -Value $parts[0] -Otherwise $masked }
            'microsoftAgent' { $first = Get-AuditLogAllowedLabel -Allowed $script:AuditLogIdentityAgentApps -Value $parts[0] -Otherwise $masked }
            default { return $masked }
        }
        $form = $label + '.' + $first
        for ($index = 1; $index -lt $parts.Count; $index++) { $form += '.' + $masked }
        return $form
    }
    return $masked
}

# The licence-type CATEGORY of a copilot-family record, for the probe only (identity fix, owner decisions ID-4 and ID-5, review clarification C6):
# Premium, Starter, missing (the field is absent or blank) or unrecognised (anything else, a value that is not text included). THE ONE place in this
# module that reads the record's raw LicenseType, and Get-AuditLogObservation is its only caller: no class, count, stamp or reader uses the field or
# the category (a Starter interaction counts like any other, and what a licence type means for an entitlement is unverified). The field is undocumented.
# It is read from CopilotEventData first and from auditData second -- the reverse of the identity's order, because the export showed it inside
# CopilotEventData -- and the first value that is not blank decides.
function Get-AuditLogLicenceTypeCategory {
    [OutputType([string])]
    param([Parameter(Mandatory)][hashtable]$Record)

    $candidates = [System.Collections.Generic.List[object]]::new()
    $eventData = Get-AuditLogCopilotEventData -Record $Record
    if ($null -ne $eventData) { $candidates.Add($eventData['LicenseType']) }
    $auditData = $Record['auditData']
    if ($auditData -is [System.Collections.IDictionary]) { $candidates.Add($auditData['LicenseType']) }
    foreach ($candidate in $candidates) {
        if ($null -eq $candidate) { continue }
        if ($candidate -isnot [string]) { return $script:AuditLogLicenceUnrecognised }
        if ([string]::IsNullOrWhiteSpace($candidate)) { continue }
        return Get-AuditLogAllowedLabel -Allowed $script:AuditLogLicenceTypes -Value $candidate.Trim() -Otherwise $script:AuditLogLicenceUnrecognised
    }
    return $script:AuditLogLicenceMissing
}

# The ACTOR category of a record, for the probe only (owner decision ID-5): a person the assessment can credit, a non-person the record names outright,
# or an actor the record leaves open. Test-AuditLogUserActor decides the first, so the probe line and the aggregation cannot disagree about who is a
# person; the second is a user type on the explicit non-human list (compared exactly, without regard to case); everything else is unresolved: a blank
# or missing principal name beside a person type, a missing or non-text user type, reserved, dcAdmin, partnerTechnician (a person, but not the assessed
# user), unknownFutureValue (which may hide an agent, as Purview's user type 11 is not in Graph's enum) and any value outside the lists.
function Get-AuditLogActorCategory {
    [OutputType([string])]
    param([Parameter(Mandatory)][hashtable]$Record)

    if (Test-AuditLogUserActor -Record $Record) { return $script:AuditLogActorHuman }
    $userType = $Record['userType']
    if ($userType -is [string] -and $script:AuditLogNonHumanUserTypeSet.Contains($userType)) { return $script:AuditLogActorNonHuman }
    return $script:AuditLogActorUnresolved
}

# What the observer is told about one returned record, and nothing else, as nine values: the family, the operation, the Copilot AppHost
# ('' for any other family or when the payload has none), whether the record carries message metadata, and for a copilot-family record
# the NORMALISED identity family (microsoftCopilot, studio, microsoftAgent, other or absent), where the identity was found (auditData, eventData or
# ''), the identity's FORM (Get-AuditLogIdentityForm: a constant built from finite lists, <masked> in place of any other component) and the
# licence-type CATEGORY (Get-AuditLogLicenceTypeCategory); those four are '' for the powerapps and flow families. The ninth value is the ACTOR category
# of every family's record (Get-AuditLogActorCategory). The raw AppIdentity, the principal name, the licence type and the message content never enter
# the tuple: a Studio identity carries an application id.
function Get-AuditLogObservation {
    [OutputType([object[]])]
    param([Parameter(Mandatory)][string]$Family, [Parameter(Mandatory)][hashtable]$Record)

    $appHost = ''
    $hasMessages = $false
    $identityFamily = ''
    $identitySource = ''
    $identityForm = ''
    $licenceCategory = ''
    if ($Family -eq 'copilot') {
        $eventData = Get-AuditLogCopilotEventData -Record $Record
        if ($null -ne $eventData) {
            $appHost = [string]$eventData['AppHost']
            $hasMessages = Test-AuditLogPromptFlag -Messages $eventData['Messages']
        }
        $identity = Get-AuditLogCopilotIdentity -Record $Record
        $identityFamily = [string]$identity.Family
        $identitySource = [string]$identity.Source
        $identityForm = Get-AuditLogIdentityForm -Record $Record -Identity $identity
        $licenceCategory = Get-AuditLogLicenceTypeCategory -Record $Record
    }
    $actorCategory = Get-AuditLogActorCategory -Record $Record
    return , @($Family, [string]$Record['operation'], $appHost, $hasMessages, $identityFamily, $identitySource, $identityForm, $licenceCategory, $actorCategory)
}

# One record of a page into the profile. Returns $false when the record could not be handled. Nothing of a failure is kept, not
# even its message: a binding error or an exception from the observer can carry the user principal name or the payload. The
# record is only counted as unread. The record parameter is deliberately untyped: a record that is not a hashtable must fail
# INSIDE the try, not while this function's own arguments are bound. The set of ids grows inside Add-AuditLogRecord, so a grown set
# means a record the service returned for the first time; the observer hears of exactly those, right after the add.
function Add-AuditLogDrainedRecord {
    [OutputType([bool])]
    param([Parameter(Mandatory)][hashtable]$State, [Parameter(Mandatory)][string]$Family, $Record)

    $seenIds = $State.Seen[$Family]
    try {
        $before = $seenIds.Count
        if (Add-AuditLogRecord -Store $State.Store -Family $Family -Record $Record -SeenIds $seenIds) { $State.RecordCounts[$Family]++ }
        if ($seenIds.Count -gt $before -and $null -ne $State.Observe) {
            $observation = Get-AuditLogObservation -Family $Family -Record $Record
            & $State.Observe @observation | Out-Null
        }
        return $true
    }
    catch {
        $State.Unreadable[$Family]++
        return $false
    }
}

# The records of a succeeded search, page by page, into the profile; then the slice's outcome. A page that cannot be read (the
# request failed or was throttled past the deadline, or the answer is no object) ends the paging and the slice is only
# partly read: the pages before it stay counted, and the drain does not come back to it (the request wrapper has already made its
# attempts). A record that cannot be read leaves the slice partly read too. A page the service refuses with 403 is remembered for its
# family (State.Forbidden), so the family's warning can say so with the drain's own 403 sentence; nothing else about it changes.
function Read-AuditLogSliceRecord {
    param([Parameter(Mandatory)][hashtable]$State, [Parameter(Mandatory)][hashtable]$Item, [Parameter(Mandatory)][bool]$Capped)

    $uri = Get-AuditLogQueryUri -QueryId $Item.QueryId -Records
    $readToTheEnd = $true
    while (-not [string]::IsNullOrEmpty($uri)) {
        $outcome = Invoke-AuditLogDrainRequest -State $State -Uri $uri
        $page = $outcome.Response
        if (-not $outcome.Ok -or $page -isnot [System.Collections.IDictionary]) {
            if (-not $outcome.Ok -and [int]$outcome.Status -eq 403) { $State.Forbidden[$Item.Family] = $true }
            $readToTheEnd = $false
            break
        }
        $records = Get-AuditLogMember -Source $page -Name 'value'
        # A missing or malformed collection cannot establish absence. Still process a singleton
        # record and follow usable links so a partial read keeps every reachable observation.
        if ($records -isnot [System.Collections.IList]) { $readToTheEnd = $false }
        foreach ($record in $records) {
            if (-not (Add-AuditLogDrainedRecord -State $State -Family $Item.Family -Record $record)) { $readToTheEnd = $false }
        }
        $uri = Get-AuditLogNextLink -Page $page
        if ($null -eq $uri) { $readToTheEnd = $false }
    }

    $result = 'drained'
    if (-not $readToTheEnd) { $result = 'partial' }
    elseif ($Capped) { $result = 'capped' }
    Close-AuditLogDrainSlice -Item $Item -Outcome $result
}

# One visit to a running slice: poll its search, and read its records at once when it has succeeded. A failed or cancelled
# search ends the slice. A poll the wrapper could not get in (throttled past its attempts or the deadline) is not an error: the
# slice is not polled again before the time the wrapper handed back (it hands back none only when the deadline has passed, and
# then the drain is over). A poll that fails for good (a 404, a 403 ...) ends the slice as failed. Any other answer leaves the
# search in flight. A poll refused with 403 is remembered for its family (State.Forbidden) like a refused page.
function Read-AuditLogSlice {
    param([Parameter(Mandatory)][hashtable]$State, [Parameter(Mandatory)][hashtable]$Item)

    $outcome = Invoke-AuditLogDrainRequest -State $State -Uri (Get-AuditLogQueryUri -QueryId $Item.QueryId)
    if (-not $outcome.Ok) {
        if ([int]$outcome.Status -eq 403) { $State.Forbidden[$Item.Family] = $true }
        if (-not $outcome.Throttled) {
            Close-AuditLogDrainSlice -Item $Item -Outcome 'failed'
            return
        }
        if ($null -ne $outcome.NotBeforeUtc) { $Item.NextPollUtc = ([datetime]$outcome.NotBeforeUtc).ToUniversalTime() }
        return
    }

    $Item.NextPollUtc = $null
    $progress = Get-AuditLogQueryProgress -Response $outcome.Response
    if ($progress.Status -eq 'succeeded') {
        Read-AuditLogSliceRecord -State $State -Item $Item -Capped $progress.Capped
    }
    elseif ($script:AuditLogFailedQueryStatuses -contains $progress.Status) {
        Close-AuditLogDrainSlice -Item $Item -Outcome 'failed'
    }
}

# Whether the drain can still wait for the not-before time it holds, by the request wrapper's OWN rule (Measure-AuditLogWait): a time
# that has not passed can be waited for when waiting for it, in whole seconds rounded UP, leaves at least one whole second of the deadline;
# a time already past needs no wait. This is the test the loop used to get wrong (Task 5 review item A): it closed submission only when the
# time lay within the last second of the deadline, while the wrapper refuses a wait that the rounding makes leave under a second, hands the
# time back and does not sleep. Between the two rules every round called the wrapper again, was refused without a sleep, and went round
# until the clock happened to realign.
function Test-AuditLogCanWaitForNotBefore {
    [OutputType([bool])]
    param([Parameter(Mandatory)][hashtable]$State)

    if ($null -eq $State.NotBefore) { return $true }
    $now = Get-AuditLogDrainNow -State $State
    if ($State.NotBefore -le $now) { return $true }
    return (Measure-AuditLogWait -Now $now -NotBefore $State.NotBefore -Deadline $State.Deadline) -ge 0
}

# Submits the queued slices, newest first, while fewer than the in-flight limit are running (Handle.MaxInFlight, 40 when the handle names
# none). A slice that was submitted is written back into the handle's own slice object (Status 'submitted' and its search id). A throttled
# submission keeps the not-before time the wrapper handed back for the next one and stops the submitting until then. A throttle whose
# time cannot be waited out closes submission for good and the slices left stay pending: one with no time at all, or one the wrapper's own
# rule would refuse (Test-AuditLogCanWaitForNotBefore). The clock moves between the wrapper's decision and that test, so across a
# whole-second boundary the two can read the rounding differently, and the round that sees them disagree goes round once more. The test
# runs again after every refusal and a disagreement needs a whole-second boundary between the two readings, so the loop ends within a
# round or two while a round is much shorter than a second, and at worst after one round per second of the clock. A submission that
# fails for good marks that slice 'not-submitted' and the next queued slice is still tried. While searches are in flight a not-before
# time still ahead is left alone (the round goes on reading them); with none in flight the submission carries the not-before time to the
# wrapper, which waits it out inside the deadline or hands it back.
#
# A call is bounded by the queue it was given. Every pass of the loop either ends the call or settles the slice at the head of the queue
# (accepted, or failed for good and taken off the queue), so a call needs at most one pass per slice that was queued when it began; one
# more pass is allowed. A pass beyond that means passes settle nothing and the next would do the same (the Task 2a reviewer's mutant R28
# turned the in-flight limit's return into a continue and the loop went round with no request, no clock read and no progress update until
# the container timed out): submission is then closed for good with one WARN, and the slices left stay pending, which the family warning
# counts as not submitted.
function Submit-AuditLogPendingSlice {
    param([Parameter(Mandatory)][hashtable]$State)

    $passesLeft = $State.Queue.Count + 1
    while ($State.Queue.Count -gt 0 -and -not $State.SubmitClosed) {
        if ($passesLeft -le 0) {
            $State.SubmitClosed = $true
            Write-Log -Message 'Audit log - submission stopped: the submission loop settled no queued search within the passes it could need, so the searches not yet submitted are left pending.' -Level WARN
            return
        }
        $passesLeft--
        $running = @($State.Items | Where-Object { $_.Phase -eq 'running' }).Count
        if ($running -ge $State.MaxInFlight) { return }
        if ($null -ne $State.NotBefore -and $running -gt 0 -and (Get-AuditLogDrainNow -State $State) -lt $State.NotBefore) { return }

        $item = $State.Queue[0]
        $result = Submit-AuditLogSlice -Slice $item.Slice -Deadline $State.Deadline -Clock $State.Clock -Sleep $State.Sleep -NotBeforeUtc $State.NotBefore
        if ($result.Kind -eq 'accepted') {
            $State.Queue.RemoveAt(0)
            $item.QueryId = $result.QueryId
            $item.Slice.QueryId = $result.QueryId
            $item.Slice.Status = 'submitted'
            $item.Phase = 'running'
        }
        elseif ($result.Kind -eq 'throttled') {
            if ($null -ne $result.NotBeforeUtc) { $State.NotBefore = ([datetime]$result.NotBeforeUtc).ToUniversalTime() }
            if ($null -eq $result.NotBeforeUtc -or -not (Test-AuditLogCanWaitForNotBefore -State $State)) { $State.SubmitClosed = $true }
            return
        }
        else {
            $State.Queue.RemoveAt(0)
            $item.Slice.Status = 'not-submitted'
            Close-AuditLogDrainSlice -Item $item -Outcome 'not-submitted'
        }
    }
}

# One pass over the running slices, in the order they are listed. A slice whose poll was throttled is skipped until its not-before
# time. Whenever a slice ends, a freed place goes to the next queued slice at once.
function Read-AuditLogRunningSlice {
    param([Parameter(Mandatory)][hashtable]$State)

    foreach ($item in @($State.Items | Where-Object { $_.Phase -eq 'running' })) {
        if ($null -ne $item.NextPollUtc -and (Get-AuditLogDrainNow -State $State) -lt $item.NextPollUtc) { continue }
        Read-AuditLogSlice -State $State -Item $item
        if ($item.Phase -eq 'done') { Submit-AuditLogPendingSlice -State $State }
    }
}

# Sleeps until the next round and says whether there is one. With searches running the next round is a poll interval away (or the
# earliest not-before time when every running slice is waiting for one); when that is not before the last whole second of the
# drain's deadline there is no next round and nothing is slept. With nothing running the next round is the next submission, which
# the request wrapper waits for itself, so there is no sleep here. Right before it sleeps it may write the console line of a drain that
# waits (Write-AuditLogDrainHeartbeat), on the time it has just read.
function Wait-AuditLogDrain {
    [OutputType([bool])]
    param([Parameter(Mandatory)][hashtable]$State)

    $running = @($State.Items | Where-Object { $_.Phase -eq 'running' })
    if ($running.Count -eq 0) { return ($State.Queue.Count -gt 0 -and -not $State.SubmitClosed) }

    $now = Get-AuditLogDrainNow -State $State
    $wake = $now.AddSeconds($State.PollSeconds)
    $gates = @($running | Where-Object { $null -ne $_.NextPollUtc -and $_.NextPollUtc -gt $wake } | ForEach-Object { $_.NextPollUtc })
    if ($gates.Count -eq $running.Count) { $wake = $gates | Sort-Object | Select-Object -First 1 }
    if ($wake -gt $State.Deadline.AddSeconds(-1)) { return $false }
    Write-AuditLogDrainHeartbeat -State $State -Now $now
    & $State.Sleep ([int][math]::Ceiling(($wake - $now).TotalSeconds)) | Out-Null
    return $true
}

# The drain's counts, in the words of its progress bar: counts only, no name, id or date. The bar and the console line while the drain
# waits both show this text, so the two cannot disagree.
function Get-AuditLogDrainStatus {
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][hashtable]$State)

    $total = $State.Items.Count
    $finished = @($State.Items | Where-Object { $_.Phase -eq 'done' }).Count
    $running = @($State.Items | Where-Object { $_.Phase -eq 'running' }).Count
    $percent = 100
    if ($total -gt 0) { $percent = [int][math]::Floor(100 * $finished / $total) }
    return @{
        Percent = $percent
        Text    = '{0} of {1} slice(s) finished, {2} running, {3} waiting to be submitted' -f $finished, $total, $running, $State.Queue.Count
    }
}

# The drain's progress bar, once per round. The title and the status carry no name, id or date.
function Write-AuditLogDrainProgress {
    param([Parameter(Mandatory)][hashtable]$State)

    $status = Get-AuditLogDrainStatus -State $State
    Write-Progress -Activity $script:AuditLogProgressActivity -Status $status.Text -PercentComplete $status.Percent
}

# The drain's first console line, and the same text as an INFO line in the run log: what it reads and the longest it can take. Many hosts
# do not show the progress bar and no transcript carries it, so without this line a drain that waits its whole time looks hung.
function Write-AuditLogDrainStart {
    param([Parameter(Mandatory)][hashtable]$State)

    $running = @($State.Items | Where-Object { $_.Phase -eq 'running' }).Count
    $line = 'Reading the audit log: {0} search(es) submitted, {1} waiting to be submitted; this waits up to {2} minute(s) ...' -f $running, $State.Queue.Count, $State.WaitMinutes
    Write-Host "  $line" -ForegroundColor DarkGreen
    Write-Log -Message $line -Level INFO
}

# The drain's console line while it waits: at most one every AuditLogHeartbeatSeconds of the drain's own clock, with the progress bar's
# counts, so a console or a transcript shows the run is alive. Console only: the log has the first and the last line.
function Write-AuditLogDrainHeartbeat {
    param([Parameter(Mandatory)][hashtable]$State, [Parameter(Mandatory)][datetime]$Now)

    if (($Now - $State.HeartbeatUtc).TotalSeconds -lt $script:AuditLogHeartbeatSeconds) { return }
    $State.HeartbeatUtc = $Now
    $elapsed = [int][math]::Floor(($Now - $State.StartedUtc).TotalMinutes)
    $status = Get-AuditLogDrainStatus -State $State
    Write-Host ('    Still reading the audit log after {0} of up to {1} minute(s): {2}' -f $elapsed, $State.WaitMinutes, $status.Text) -ForegroundColor DarkGreen
}

# Rounds until nothing is left to submit or read, or the deadline leaves no room for another round.
function Invoke-AuditLogDrainLoop {
    param([Parameter(Mandatory)][hashtable]$State)

    do {
        Submit-AuditLogPendingSlice -State $State
        Read-AuditLogRunningSlice -State $State
        Write-AuditLogDrainProgress -State $State
    } while (Wait-AuditLogDrain -State $State)
}

# How one family's slices ended. A slice still queued when the drain ends was never submitted; one still running was not
# finished.
function Get-AuditLogFamilyTally {
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][hashtable]$State, [Parameter(Mandatory)][string]$Family)

    $tally = @{ SliceCount = 0; Drained = 0; Capped = 0; Partial = 0; Failed = 0; Unfinished = 0; NotSubmitted = 0; DrainedTicks = [long]0 }
    foreach ($item in $State.Items) {
        if ($item.Family -ne $Family) { continue }
        $tally.SliceCount++
        $outcome = $item.Outcome
        if ($item.Phase -eq 'running') { $outcome = 'unfinished' }
        elseif ($item.Phase -eq 'queued') { $outcome = 'not-submitted' }
        switch ($outcome) {
            'drained' { $tally.Drained++; $tally.DrainedTicks += $item.Ticks }
            'capped' { $tally.Capped++ }
            'partial' { $tally.Partial++ }
            'failed' { $tally.Failed++ }
            'unfinished' { $tally.Unfinished++ }
            default { $tally.NotSubmitted++ }
        }
    }
    return $tally
}

# The result. The profile is finalized from the store and the store reference is dropped at once: the result holds hashtables,
# integers, text and booleans, never the store or a set of ids.
function Get-AuditLogDrainResult {
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][hashtable]$State)

    $families = @{}
    $loaded = $false
    $complete = $true
    $recordsReturned = 0
    $daysRead = [int]::MaxValue
    foreach ($family in @(Get-AuditLogFamilies)) {
        $tally = Get-AuditLogFamilyTally -State $State -Family $family
        $figures = @{
            SliceCount    = $tally.SliceCount
            SlicesDrained = $tally.Drained
            DaysRead      = [int][math]::Floor($tally.DrainedTicks / [double][TimeSpan]::TicksPerDay)
            ReturnedCount = $State.Seen[$family].Count
            RecordCount   = $State.RecordCounts[$family]
        }
        $entry = Get-AuditLogFamilyResult @figures
        $families[$family] = $entry
        if ($entry.Loaded) { $loaded = $true }
        if (-not $entry.Complete) { $complete = $false }
        $recordsReturned += $entry.ReturnedCount
        if ($entry.DaysRead -lt $daysRead) { $daysRead = $entry.DaysRead }
    }

    # A run that read its searches to their ends and found no record at all, with auditing never confirmed as on, says nothing about
    # the tenant: it reads as unread, not as quiet. Only a boolean true is a confirmation.
    $skipReason = ''
    $ingestionConfirmed = ($State.Handle.IngestionEnabled -is [bool]) -and $State.Handle.IngestionEnabled
    if ($loaded -and $recordsReturned -eq 0 -and -not $ingestionConfirmed) {
        $loaded = $false
        $skipReason = 'no-records-unverified'
    }

    $profileByUser = Complete-AuditLogProfile -Store $State.Store
    $State.Store = $null
    return @{
        AuditLogLoaded     = $loaded
        AuditLogComplete   = $complete
        AuditLogWindowDays = [int]$State.Handle.WindowDays
        AuditLogDaysRead   = $daysRead
        AuditLogProfile    = $profileByUser
        SkipReason         = $skipReason
        Families           = $families
    }
}

# One WARN log line and one SkippedWarnings line (the same text) for an unexpected error, for every family that was not read
# completely, and for the no-records rule. Only the family name, counts, the exception's type name and fixed words are in them.
function Write-AuditLogDrainWarning {
    param(
        [Parameter(Mandatory)][hashtable]$State,
        [Parameter(Mandatory)][hashtable]$Result,
        [System.Collections.Generic.List[string]]$SkippedWarnings
    )

    if ($State.Fault -ne '') {
        Write-AuditLogSubmitWarning -Message "Audit log - the drain stopped on an unexpected error ($($State.Fault)); the counts read so far are kept." -SkippedWarnings $SkippedWarnings
    }
    foreach ($family in @(Get-AuditLogFamilies)) {
        if ($Result.Families[$family].Complete) { continue }
        $tally = Get-AuditLogFamilyTally -State $State -Family $family
        $causes = [System.Collections.Generic.List[string]]::new()
        if ($tally.Capped -gt 0) { $causes.Add("$($tally.Capped) hit the record limit") }
        if ($tally.Partial -gt 0) { $causes.Add("$($tally.Partial) only partly read") }
        if ($tally.Failed -gt 0) { $causes.Add("$($tally.Failed) search(es) failed") }
        if ($tally.Unfinished -gt 0) { $causes.Add("$($tally.Unfinished) not finished in time") }
        if ($tally.NotSubmitted -gt 0) { $causes.Add("$($tally.NotSubmitted) not submitted") }
        if ($State.Unreadable[$family] -gt 0) { $causes.Add("$($State.Unreadable[$family]) record(s) could not be read") }
        $detail = ''
        if ($causes.Count -gt 0) { $detail = ' (' + ($causes -join ', ') + ')' }
        # A poll or a page the service refused with 403 adds the drain's own fixed sentence (once per family): its search was accepted
        # before it was refused, so Start's "may be missing" would point at the wrong thing.
        $permissionHint = ''
        if ($State.Forbidden[$family]) { $permissionHint = '; ' + $script:AuditLogDrainForbiddenHint }
        $message = 'Audit log - the {0} searches were not read completely: {1} of {2} slice(s) fully read{3}{4}; counts already read are kept as lower bounds and a missing count is not read as zero.' -f $family, $tally.Drained, $tally.SliceCount, $detail, $permissionHint
        Write-AuditLogSubmitWarning -Message $message -SkippedWarnings $SkippedWarnings
    }
    if ($Result.SkipReason -eq 'no-records-unverified') {
        Write-AuditLogSubmitWarning -Message 'Audit log - no record was returned by any search and unified audit log ingestion could not be confirmed, so the audit log is treated as unread rather than as quiet.' -SkippedWarnings $SkippedWarnings
    }
}

# Why the drain ended, read off the state it ended in, as the last clause of its summary line. Stopped is $true when it ended with
# something left or on an error. Searches still running are left only by the deadline (the loop goes round while one runs and the time
# allows another round). Slices still queued with nothing running are left only when submitting stopped for good, which has three
# causes: a throttle whose time could not be waited out or that carried none, the request wrapper refusing to start a submission with
# under one whole second of the deadline left (a throttle with no time), and the submission loop's own pass limit. The clause names
# none of them; the family warnings and the log do.
function Get-AuditLogDrainStopReason {
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][hashtable]$State)

    if ($State.Fault -ne '') { return @{ Stopped = $true; Text = 'stopped on an unexpected error' } }
    $running = @($State.Items | Where-Object { $_.Phase -eq 'running' }).Count
    $queued = $State.Queue.Count
    if ($running -gt 0) {
        $text = 'stopped at the {0}-minute limit with {1} search(es) still running' -f $State.WaitMinutes, $running
        if ($queued -gt 0) { $text += (' and {0} not submitted' -f $queued) }
        return @{ Stopped = $true; Text = $text }
    }
    if ($queued -gt 0) { return @{ Stopped = $true; Text = ('submitting stopped with {0} slice(s) not submitted' -f $queued) } }
    return @{ Stopped = $false; Text = 'nothing left to read' }
}

# The last console line of a drained run, and the same text as an INFO line in the run log: what was read and why the drain ended,
# DarkGreen when nothing was left and Yellow when it stopped with something left or on an error.
function Write-AuditLogDrainSummary {
    param([Parameter(Mandatory)][hashtable]$Result, [Parameter(Mandatory)][hashtable]$State)

    $records = 0
    $drained = 0
    $slices = 0
    $complete = 0
    foreach ($entry in $Result.Families.Values) {
        $records += $entry.ReturnedCount
        $drained += $entry.SlicesDrained
        $slices += $entry.SliceCount
        if ($entry.Complete) { $complete++ }
    }
    $stop = Get-AuditLogDrainStopReason -State $State
    $line = 'Audit log: {0} record(s), {1} of {2} slice(s) drained, {3} family(ies) complete, {4}-day window; {5}' -f $records, $drained, $slices, $complete, $Result.AuditLogWindowDays, $stop.Text
    $colour = 'DarkGreen'
    if ($stop.Stopped) { $colour = 'Yellow' }
    Write-Host "    $line" -ForegroundColor $colour
    Write-Log -Message $line -Level INFO
}

function Complete-AuditLogQueries {
    <#
    .SYNOPSIS
        Reads the audit-log searches of a run to their ends and returns what they hold, per user and per family.
    .DESCRIPTION
        Runs at the end of stage 3, after the sign-in log. Handle is what Start-AuditLogQueries returned. The drain's deadline is
        the moment it starts plus WaitMinutes; every request, wait and page below runs against it through Invoke-AuditLogRequest,
        so no request starts, and none of the drain's own waits runs, past it; a request already running is not cut short and can
        end later. A handle that was never submitted returns the default result at once, with the
        handle's skip reason ('not-submitted' when it has none).

        Each round (1) submits the slices Start left pending, (2) polls every running search once and, for a search that has
        succeeded, pages through its records at once, aggregating per user WHILE paging (no raw record is kept), and (3) sleeps
        PollSeconds. It ends when nothing is left to submit or read, or when another round could not start before the
        deadline's last whole second. The rules it follows:
          - Pending slices are found by Status 'pending' (a QueryId is blank for a not-submitted slice too), submitted newest
            first in the order the handle lists them, and never more searches are in flight than the handle's MaxInFlight (the
            value Start was given; 40 when the handle carries none or one that is not an integer from 1 to 50). Each is written back into
            the handle's own slice object (Status 'submitted', its QueryId); a slice whose submission fails for good becomes
            'not-submitted' and the next one is still tried; Pending is rebuilt from the slices still pending.
          - The handle's NotBeforeUtc is honoured through the request wrapper. While searches are in flight a submission that
            must wait is left alone and the round goes on reading them; with none in flight the submission carries the time to the
            wrapper, which waits for it inside the deadline or hands it back. A throttled submission keeps the time the wrapper
            handed back for the next one and nothing is submitted before it. A throttle whose time the wrapper's own rule would
            refuse (Measure-AuditLogWait: whole seconds rounded up, at least one whole second of the deadline left), or that
            carries no time, stops the submitting for good and the slices left stay pending. The drain never goes round again
            for a wait that will be refused.
          - A poll the wrapper could not get in (throttled) is not repeated before the time it handed back; one that fails for
            good ends the slice as failed. The states failed and cancelled end a search without records; every other state, or
            none, leaves it in flight until the deadline. The state and the record-limit flag are read from the answer, or from
            its value member when the answer has no state of its own.
          - A poll or a page the service refuses with 403 also makes the family's warning carry a sentence of its own, once per
            family: "refused with status 403 after the search was accepted, so AuditLogsQuery.Read.All is granted (Microsoft's
            page for reading a search's status names ThreatIntelligence.Read.All, which this audit does not request)". The search
            was accepted before the poll or page was refused, so the permission is not missing and the sentence never says it may
            be: that wording belongs to Start's first-submission 403. Owner decision 2026-10-18: Learn's "Get auditLogQuery" page
            names ThreatIntelligence.Read.All for the poll, AuditLogsQuery.Read.All stays the only added permission, and the first
            live run settles the route. The slice still ends as it did and nothing becomes zero.
          - A page that cannot be read (failed, throttled, or no object) ends that slice's paging: the pages before it stay
            counted, the slice is only partly read and the drain does not come back to it. A record that cannot be read (not a
            hashtable, or any exception while it is aggregated or observed) is counted as unread, costs no other record and
            leaves the slice partly read; nothing of the failure is kept or written.
        An unexpected exception in the loop is contained: what was aggregated before it is kept, the unfinished slices read as not
        finished, and one warning names the exception's type. A request, a page or a record that goes wrong never makes the call
        throw.

        Per family: ReturnedCount is the number of unique record ids the service returned from any page of any slice (one set of
        ids per family for the whole drain, so a record on a slice boundary or repeated by a page counts once; before any
        classification, a record with no id never); RecordCount is the subset that fed a user metric; PipelineObserved is
        ReturnedCount above zero; Loaded is that or a slice read to its end; a slice is fully drained when its search succeeded,
        did not hit the record limit, and every page and record was read; Complete is every slice fully drained (so a capped slice
        is not); DaysRead adds up the days of the fully drained slices only (the short newest slice counts at its own length).
        Collection level: AuditLogLoaded is any family Loaded, AuditLogComplete is every family Complete, AuditLogDaysRead is the
        smallest DaysRead of the families and AuditLogWindowDays is the handle's window. The no-records rule: when the collection
        would read Loaded but no family returned a record and ingestion was not confirmed as a boolean true, AuditLogLoaded is $false and
        SkipReason 'no-records-unverified' (a quiet tenant is a measurement only when auditing is known to be on).

        Observe, when given, is called for every unique record the service returned (right after Add-AuditLogRecord, when the
        family's set of ids grew across that call, so a record the tables skip or do not classify is seen and a repeat or a
        record without an id never is) with exactly nine arguments: the family, the operation, the Copilot AppHost ('' outside
        the copilot family), whether the record carries message metadata, and the identity family and where it was found (the
        normalised family microsoftCopilot, studio, microsoftAgent, other or absent and auditData, eventData or '' for a copilot-family
        record; '' and '' for the others), then the identity FORM (a constant built from finite lists of Microsoft's own labels, <masked>
        in place of any other component) and the licence-type category (Premium, Starter, missing or unrecognised) of a copilot-family
        record ('' for the others) and the actor category of every record (eligible human actor, explicit non-human actor or missing
        or unresolved actor). The raw AppIdentity, the principal name and the licence type are never passed. A test seam and the probe's window.

        One WARN log line and one SkippedWarnings line (the same text) per family that was not read completely, naming the
        counts and the causes only. A progress bar shows once per round, with counts only, and is cleared on every exit. The
        drain re-enables progress for its own scope, as Get-PstnData does; Invoke-GraphWithRetry suppresses it again inside
        every Graph call. Many hosts do not show the bar and no transcript carries it, so the drain also writes console lines,
        counts only: before its first request "Reading the audit log: N search(es) submitted, Q waiting to be submitted; this
        waits up to W minute(s) ..." (DarkGreen, and the same text as an INFO line); while searches are running, right before
        it sleeps between rounds and at most once every 60 seconds of its own clock, "Still reading the audit log after E of
        up to W minute(s): " and the bar's text (DarkGreen, console only; no such line while nothing runs and the request
        wrapper itself waits for a submission's not-before time); and at the end one line and the same text as an INFO line, "Audit log: R
        record(s), S of T slice(s) drained, F family(ies) complete, D-day window; " and why it ended: "nothing left to read"
        (DarkGreen), or in Yellow "stopped at the W-minute limit with N search(es) still running" (" and Q not submitted" when
        slices were never submitted), "submitting stopped with Q slice(s) not submitted" or "stopped on an unexpected error".

        Returns @{ AuditLogLoaded; AuditLogComplete; AuditLogWindowDays; AuditLogDaysRead; AuditLogProfile; SkipReason; Families }
        with the keys and types of Get-AuditLogDefaultResult. The result holds hashtables, integers, text and booleans alone: the
        profile store and the sets of ids are dropped before it is returned.
    .PARAMETER Handle
        What Start-AuditLogQueries returned.
    .PARAMETER WaitMinutes
        The minutes the drain may spend, 1 to 180 (default 15). It limits when a request starts: none starts after it, and a
        request already running can end later.
    .PARAMETER SkippedWarnings
        The run's list of skipped-data warnings; none is written when it is not given.
    .PARAMETER Clock
        Returns the current UTC time. A test seam; the default reads the system clock.
    .PARAMETER Sleep
        Waits the given number of whole seconds. A test seam; the default is Start-Sleep.
    .PARAMETER PollSeconds
        The seconds between two polling rounds, 1 to 300 (default 10).
    .PARAMETER Observe
        A scriptblock called as (family, operation, appHost, hasMessages, identityFamily, identitySource) for every unique
        record the service returned.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][hashtable]$Handle,
        [ValidateRange(1, 180)][int]$WaitMinutes = 15,
        [System.Collections.Generic.List[string]]$SkippedWarnings,
        [scriptblock]$Clock = { [datetime]::UtcNow },
        [scriptblock]$Sleep = { param($s) Start-Sleep -Seconds $s },
        [ValidateRange(1, 300)][int]$PollSeconds = 10,
        [scriptblock]$Observe
    )

    if ($Handle.Submitted -isnot [bool] -or -not $Handle.Submitted) {
        $reason = [string]$Handle.SkipReason
        if ([string]::IsNullOrWhiteSpace($reason)) { $reason = 'not-submitted' }
        $unread = Get-AuditLogDefaultResult -SkipReason $reason
        $unread.AuditLogWindowDays = [int]$Handle.WindowDays
        return $unread
    }

    # The orchestrator silences progress for the whole run and Invoke-GraphWithRetry silences it again inside every Graph call, so
    # the drain's own bar needs this local opt-in (the pattern of Get-PstnData and Get-SignInLogData).
    $ProgressPreference = 'Continue'
    $startedUtc = ([datetime](& $Clock)).ToUniversalTime()
    $state = Initialize-AuditLogDrainState -Handle $Handle -Deadline $startedUtc.AddMinutes($WaitMinutes) -WaitMinutes $WaitMinutes -Clock $Clock -Sleep $Sleep -PollSeconds $PollSeconds -Observe $Observe
    Write-AuditLogDrainStart -State $state
    try {
        Invoke-AuditLogDrainLoop -State $state
    }
    catch {
        $state.Fault = $_.Exception.GetType().Name
    }
    finally {
        Write-Progress -Activity $script:AuditLogProgressActivity -Completed
    }

    $result = Get-AuditLogDrainResult -State $state
    $Handle.Pending = @($Handle.Slices | Where-Object { $_.Status -eq 'pending' })
    Write-AuditLogDrainWarning -State $state -Result $result -SkippedWarnings $SkippedWarnings
    Write-AuditLogDrainSummary -Result $result -State $state
    return $result
}

# ---------------------------------------------------------------------------------------------------------------------
# The first-run probe's summary: Get-AuditLogProbeSummary
# ---------------------------------------------------------------------------------------------------------------------
# tools/Invoke-AuditLogProbe.ps1 runs one small collection against a real tenant and prints this summary of what the drain found, after the
# tool's own progress lines and the collector's own console lines (which carry counts only). The summary is built here, inside the module, so
# that it can only hold what the module hands it: the handle, the drain's result and the observations the drain's -Observe seam delivered
# (family, operation, AppHost, whether the record carries message metadata, the normalised identity family and where the identity was found,
# the identity FORM, the licence-type category and the actor category). The result's per-user profile, which is keyed by user principal name, is
# never looked at; no search id, date or time of the handle is read; and the raw AppIdentity, the licence type and the principal name never reach
# the observations in the first place. What is printed of a record is its operation and its AppHost, which are Microsoft's own labels (a value that
# holds an '@', a '/' or a '\' is not one and is withheld), the identity form and the two categories, which are constants of this module, and counts.

# The longest value (an operation, an AppHost, an identity family) printed before it is cut. Microsoft's labels are far shorter; the cut only
# guards against a value that is something else.
$script:AuditLogProbeMaxLabelLength = 64
# What is printed for an operation or an AppHost that is empty or blank.
$script:AuditLogProbeBlankLabel = '(blank)'
# What is printed for an operation or an AppHost that is not a label: a value with an '@', a '/' or a '\' in it (a user name, a link, a path;
# '://' holds a '/') can be something other than the name of a Microsoft service, and no Microsoft label has one.
$script:AuditLogProbeNotALabel = '(not a label)'

# One value of a record, or one warning line, as the probe prints it: cut down to printable ASCII (every other character, a line break
# included, becomes '?', so a value can never start a line of its own) and, when MaxLength is above 3, cut to that length with a closing '...'.
# Unless -Plain is given the value is a LABEL (an operation or an AppHost): it is put in single quotes, which make a trailing blank visible, and a
# label that holds an '@', a '/' or a '\' is not printed at all but replaced by (not a label), judged on the whole value before any cut.
# A blank value reads as (blank).
function Format-AuditLogProbeText {
    [OutputType([string])]
    param([AllowNull()][AllowEmptyString()][string]$Text, [int]$MaxLength = 0, [switch]$Plain)

    if ([string]::IsNullOrWhiteSpace($Text)) { return $script:AuditLogProbeBlankLabel }
    if (-not $Plain -and $Text -match '[@/\\]') { return $script:AuditLogProbeNotALabel }
    $clean = [regex]::Replace($Text, '[^\x20-\x7E]', '?')
    if ($MaxLength -gt 3 -and $clean.Length -gt $MaxLength) { $clean = $clean.Substring(0, $MaxLength - 3) + '...' }
    if ($Plain) { return $clean }
    return "'" + $clean + "'"
}

# A whole number as text, or 'unknown' for anything the module would not have written there. The result is the module's own, so this is a guard
# against a hand-built one and not a case the drain produces.
function Format-AuditLogProbeNumber {
    [OutputType([string])]
    param($Value)

    if ($Value -is [int] -or $Value -is [long]) { return ([long]$Value).ToString([System.Globalization.CultureInfo]::InvariantCulture) }
    return 'unknown'
}

# A boolean as yes / no, or 'unknown' for anything else.
function Format-AuditLogProbeFlag {
    [OutputType([string])]
    param($Value)

    if ($Value -isnot [bool]) { return 'unknown' }
    if ($Value) { return 'yes' }
    return 'no'
}

# One member of a hashtable-like value, or $null when it is not a dictionary or has no such key.
function Get-AuditLogProbeMember {
    param($Source, [Parameter(Mandatory)][string]$Name)

    if ($Source -isnot [System.Collections.IDictionary]) { return $null }
    return $Source[$Name]
}

function Add-AuditLogProbeCount {
    param(
        [Parameter(Mandatory)][System.Collections.Generic.Dictionary[string, int]]$Table,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Key
    )

    $count = 0
    [void]$Table.TryGetValue($Key, [ref]$count)
    $Table[$Key] = $count + 1
}

# The keys of a tally, most frequent first and, among equal counts, in ordinal order, so the order never depends on the culture. One key per
# output item.
function Get-AuditLogProbeSortedKey {
    [OutputType([string])]
    param([Parameter(Mandatory)][System.Collections.Generic.Dictionary[string, int]]$Tally)

    $keys = [string[]]@($Tally.Keys)
    [Array]::Sort($keys, [StringComparer]::Ordinal)
    $keys | Sort-Object -Property { $Tally[$_] } -Descending -Stable
}

# What the module does with an operation of a family, in words: the probe's first answer to "are the operation strings the tables expect the
# strings Graph returns?". An operation the module's tables do not know is called unclassified.
function Get-AuditLogProbeOperationNote {
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Family, [AllowEmptyString()][string]$Operation)

    switch ($Family) {
        'powerapps' { if ($script:AuditLogLaunchOperationSet.Contains($Operation)) { return 'counted as a canvas-app launch' } }
        'flow' { if ($script:AuditLogFlowAuthoringOperationSet.Contains($Operation)) { return 'counted as flow authoring' } }
        'copilot' {
            if ($Operation.StartsWith('Bot', [System.StringComparison]::OrdinalIgnoreCase)) { return 'counted as agent authoring' }
            if ($Operation -ieq 'CopilotInteraction') { return 'an interaction, classified by its identity and then its host' }
        }
    }
    return 'unclassified: not in the module''s operation tables'
}

# One count in a table of tables: the inner table of $Outer (made on its first use), and $Inner counted in it.
function Add-AuditLogProbeNestedCount {
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Table,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Outer,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Inner
    )

    if (-not $Table.ContainsKey($Outer)) { $Table[$Outer] = [System.Collections.Generic.Dictionary[string, int]]::new([StringComparer]::Ordinal) }
    Add-AuditLogProbeCount -Table $Table[$Outer] -Key $Inner
}

# One copilot-family observation into the tallies that only that family has: the identity family, where the identity was found, the identity form per
# identity family, the licence-type category per form, the AppHost per identity family and the message-metadata count per identity family.
function Add-AuditLogProbeCopilotObservation {
    # AllowNull: a mandatory array parameter refuses an array with a $null member, and a tuple with one (an observer that was handed fewer arguments
    # than it names) must be read as blank members, not end the summary.
    param([Parameter(Mandatory)][hashtable]$Tally, [Parameter(Mandatory)][AllowNull()][object[]]$Values)

    $appHost = [string]$Values[2]
    $hasMessages = ($Values[3] -is [bool]) -and $Values[3]
    $identityFamily = [string]$Values[4]
    $identitySource = [string]$Values[5]
    Add-AuditLogProbeCount -Table $Tally.IdentityFamilies -Key $identityFamily
    if ($identitySource.Length -gt 0) { Add-AuditLogProbeCount -Table $Tally.IdentitySources -Key $identitySource }
    Add-AuditLogProbeNestedCount -Table $Tally.FormsByIdentity -Outer $identityFamily -Inner ([string]$Values[6])
    Add-AuditLogProbeNestedCount -Table $Tally.LicenceByForm -Outer ([string]$Values[6]) -Inner ([string]$Values[7])
    if (-not $Tally.HostsByIdentity.ContainsKey($identityFamily)) { $Tally.HostsByIdentity[$identityFamily] = [System.Collections.Generic.Dictionary[string, int]]::new([StringComparer]::Ordinal) }
    Add-AuditLogProbeCount -Table $Tally.HostsByIdentity[$identityFamily] -Key $appHost
    if (-not $Tally.MetadataByIdentity.ContainsKey($identityFamily)) { $Tally.MetadataByIdentity[$identityFamily] = @{ With = 0; Without = 0 } }
    if ($hasMessages) { $Tally.MetadataByIdentity[$identityFamily].With++ } else { $Tally.MetadataByIdentity[$identityFamily].Without++ }
    if ($hasMessages) { $Tally.MetadataWith++ } else { $Tally.MetadataWithout++ }
    if (([string]$Values[1]) -ieq 'CopilotInteraction') {
        $Tally.InteractionRecords++
        if ($hasMessages) { $Tally.InteractionWithMetadata++ }
    }
}

# The tallies of the observations, in one pass. An observation that is not nine values of a known family is counted in Ignored and read no
# further. Actors holds, per family and operation, the records per actor category (every family's records carry one).
function Get-AuditLogProbeTally {
    [OutputType([hashtable])]
    param([AllowNull()][System.Collections.IEnumerable]$Observations)

    $tally = @{
        Operations              = @{}
        Actors                  = @{}
        IdentityFamilies        = [System.Collections.Generic.Dictionary[string, int]]::new([StringComparer]::Ordinal)
        IdentitySources         = [System.Collections.Generic.Dictionary[string, int]]::new([StringComparer]::Ordinal)
        FormsByIdentity         = @{}
        LicenceByForm           = @{}
        HostsByIdentity         = @{}
        MetadataByIdentity      = @{}
        MetadataWith            = 0
        MetadataWithout         = 0
        InteractionRecords      = 0
        InteractionWithMetadata = 0
        Ignored                 = 0
    }
    foreach ($family in @(Get-AuditLogFamilies)) {
        $tally.Operations[$family] = [System.Collections.Generic.Dictionary[string, int]]::new([StringComparer]::Ordinal)
        $tally.Actors[$family] = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.Dictionary[string, int]]]::new([StringComparer]::Ordinal)
    }
    foreach ($observation in $Observations) {
        $values = @($observation)
        $family = ''
        if ($values.Count -gt 0) { $family = ([string]$values[0]).ToLowerInvariant() }
        if ($values.Count -ne 9 -or -not $script:AuditLogFamilyNames.Contains($family)) { $tally.Ignored++; continue }
        Add-AuditLogProbeCount -Table $tally.Operations[$family] -Key ([string]$values[1])
        Add-AuditLogProbeNestedCount -Table $tally.Actors[$family] -Outer ([string]$values[1]) -Inner ([string]$values[8])
        if ($family -eq 'copilot') { Add-AuditLogProbeCopilotObservation -Tally $tally -Values $values }
    }
    return $tally
}

# How many of the handle's searches there are per status. 'submitted' is a search the service accepted (it answered with a search id),
# 'pending' one that was never submitted, 'not-submitted' one whose submission failed. Family limits the count to one family; a slice of a family the
# module does not know counts for none.
function Get-AuditLogProbeSliceCount {
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][hashtable]$Handle, [string]$Family = '')

    $count = @{ Planned = 0; Accepted = 0; Pending = 0; NotSubmitted = 0 }
    foreach ($slice in @($Handle['Slices'])) {
        if ($slice -isnot [System.Collections.IDictionary]) { continue }
        $sliceFamily = [string]$slice['Family']
        if (-not $script:AuditLogFamilyNames.Contains($sliceFamily)) { continue }
        if ($Family.Length -gt 0 -and $sliceFamily -ne $Family) { continue }
        $count.Planned++
        switch ([string]$slice['Status']) { 'submitted' { $count.Accepted++ } 'pending' { $count.Pending++ } 'not-submitted' { $count.NotSubmitted++ } }
    }
    return $count
}

# The "Submission" and "Searches" lines: what Start-AuditLogQueries and the drain did with the handle's searches.
function Get-AuditLogProbeSubmissionLine {
    [OutputType([string])]
    param([Parameter(Mandatory)][hashtable]$Handle)

    $submitted = Format-AuditLogProbeFlag -Value $Handle['Submitted']
    $throttled = Format-AuditLogProbeFlag -Value $Handle['SubmitThrottled']
    $reason = Format-AuditLogProbeText -Text ([string]$Handle['SkipReason']) -MaxLength $script:AuditLogProbeMaxLabelLength -Plain
    if ($reason -eq $script:AuditLogProbeBlankLabel) { $reason = 'none' }
    "Submission: submitted $submitted, throttled $throttled, skip reason $reason"
    $count = Get-AuditLogProbeSliceCount -Handle $Handle
    "Searches: $($count.Planned) planned, $($count.Accepted) accepted by the service, $($count.Pending) left pending, $($count.NotSubmitted) not submitted"
}

# The "Collection" line: what the whole drain made of it, from the result's own collection-level figures.
function Get-AuditLogProbeCollectionLine {
    [OutputType([string])]
    param([Parameter(Mandatory)][hashtable]$Result)

    $loaded = Format-AuditLogProbeFlag -Value $Result['AuditLogLoaded']
    $complete = Format-AuditLogProbeFlag -Value $Result['AuditLogComplete']
    $read = Format-AuditLogProbeNumber -Value $Result['AuditLogDaysRead']
    $window = Format-AuditLogProbeNumber -Value $Result['AuditLogWindowDays']
    $line = "Collection: loaded $loaded, complete $complete, $read of $window day(s) read"
    $reason = [string]$Result['SkipReason']
    if (-not [string]::IsNullOrWhiteSpace($reason)) { $line += ', result skip reason ' + (Format-AuditLogProbeText -Text $reason -MaxLength $script:AuditLogProbeMaxLabelLength -Plain) }
    $line
}

# The run's warnings, verbatim, one per line (the module writes fixed texts only: a family name, a slice index, counts, an exception type name
# and an HTTP status). Only the line-break and non-ASCII scrub of Format-AuditLogProbeText touches them.
function Get-AuditLogProbeWarningLine {
    [OutputType([string])]
    param([AllowNull()][AllowEmptyCollection()][string[]]$Warnings)

    $texts = @($Warnings | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($texts.Count -eq 0) { 'Warnings from the run: none'; return }
    "Warnings from the run: $($texts.Count)"
    foreach ($text in $texts) { '  ' + (Format-AuditLogProbeText -Text $text -Plain) }
}

# The three lines of one family from the handle and the result, and its operation lines from the observations.
function Get-AuditLogProbeFamilyLine {
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Family,
        [Parameter(Mandatory)][hashtable]$Handle,
        [Parameter(Mandatory)][hashtable]$Result,
        [Parameter(Mandatory)][hashtable]$Tally
    )

    $count = Get-AuditLogProbeSliceCount -Handle $Handle -Family $Family
    "$Family searches: $($count.Accepted) of $($count.Planned) accepted by the service, $($count.Pending) pending, $($count.NotSubmitted) not submitted"

    $entry = Get-AuditLogProbeMember -Source (Get-AuditLogProbeMember -Source $Result -Name 'Families') -Name $Family
    $drained = Format-AuditLogProbeNumber -Value (Get-AuditLogProbeMember -Source $entry -Name 'SlicesDrained')
    $slices = Format-AuditLogProbeNumber -Value (Get-AuditLogProbeMember -Source $entry -Name 'SliceCount')
    $days = Format-AuditLogProbeNumber -Value (Get-AuditLogProbeMember -Source $entry -Name 'DaysRead')
    $loaded = Format-AuditLogProbeFlag -Value (Get-AuditLogProbeMember -Source $entry -Name 'Loaded')
    $complete = Format-AuditLogProbeFlag -Value (Get-AuditLogProbeMember -Source $entry -Name 'Complete')
    $observed = Format-AuditLogProbeFlag -Value (Get-AuditLogProbeMember -Source $entry -Name 'PipelineObserved')
    "$Family slices: $drained of $slices read to the end, $days day(s) read; loaded $loaded, complete $complete, pipeline observed $observed"
    $returned = Format-AuditLogProbeNumber -Value (Get-AuditLogProbeMember -Source $entry -Name 'ReturnedCount')
    $counted = Format-AuditLogProbeNumber -Value (Get-AuditLogProbeMember -Source $entry -Name 'RecordCount')
    "$Family records: $returned returned, $counted counted"

    $operations = $Tally.Operations[$Family]
    if ($Family -eq 'powerapps') {
        $launches = 0
        foreach ($operation in $operations.Keys) { if ($script:AuditLogLaunchOperationSet.Contains($operation)) { $launches += $operations[$operation] } }
        "powerapps launch records returned (canvas-app launches): $launches"
    }
    if ($operations.Count -eq 0) { "$Family operations: none returned"; return }
    foreach ($operation in @(Get-AuditLogProbeSortedKey -Tally $operations)) {
        '{0} operation {1}: {2} record(s) ({3})' -f $Family, (Format-AuditLogProbeText -Text $operation -MaxLength $script:AuditLogProbeMaxLabelLength), $operations[$operation], (Get-AuditLogProbeOperationNote -Family $Family -Operation $operation)
        # The actor categories of that operation's records (owner decision ID-5): who the records say acted, in the module's three words.
        $actorTally = $null
        if ($Tally.Actors[$Family].TryGetValue($operation, [ref]$actorTally)) {
            foreach ($category in @(Get-AuditLogProbeSortedKey -Tally $actorTally)) {
                '{0} operation {1}, actor {2}: {3} record(s)' -f $Family, (Format-AuditLogProbeText -Text $operation -MaxLength $script:AuditLogProbeMaxLabelLength), (Format-AuditLogProbeText -Text $category -MaxLength $script:AuditLogProbeMaxLabelLength -Plain), $actorTally[$category]
            }
        }
    }
}

# The copilot-only lines: the identity families, where the identity was found, the identity forms per identity family with the licence-type
# category of each form's records, the AppHost values per identity family against the fallback table, and the message-metadata counts.
function Get-AuditLogProbeCopilotLine {
    [OutputType([string])]
    param([Parameter(Mandatory)][hashtable]$Tally)

    $identities = @(Get-AuditLogProbeSortedKey -Tally $Tally.IdentityFamilies)
    if ($identities.Count -eq 0) { 'copilot identity families: none observed' }
    foreach ($identity in $identities) {
        'copilot identity family {0}: {1} record(s)' -f (Format-AuditLogProbeText -Text $identity -MaxLength $script:AuditLogProbeMaxLabelLength -Plain), $Tally.IdentityFamilies[$identity]
    }
    foreach ($source in @(Get-AuditLogProbeSortedKey -Tally $Tally.IdentitySources)) {
        'copilot identity found in {0}: {1} record(s)' -f (Format-AuditLogProbeText -Text $source -MaxLength $script:AuditLogProbeMaxLabelLength -Plain), $Tally.IdentitySources[$source]
    }
    # The forms are constants of this module (Get-AuditLogIdentityForm): printed as labels all the same, through the one scrub.
    foreach ($identity in $identities) {
        $formTally = $Tally.FormsByIdentity[$identity]
        foreach ($form in @(Get-AuditLogProbeSortedKey -Tally $formTally)) {
            $formText = Format-AuditLogProbeText -Text $form -MaxLength $script:AuditLogProbeMaxLabelLength
            'copilot identity form {0}, identity {1}: {2} record(s)' -f $formText, (Format-AuditLogProbeText -Text $identity -MaxLength $script:AuditLogProbeMaxLabelLength -Plain), $formTally[$form]
            $licenceTally = $Tally.LicenceByForm[$form]
            foreach ($category in @(Get-AuditLogProbeSortedKey -Tally $licenceTally)) {
                'copilot licence type {0}, identity form {1}: {2} record(s)' -f (Format-AuditLogProbeText -Text $category -MaxLength $script:AuditLogProbeMaxLabelLength -Plain), $formText, $licenceTally[$category]
            }
        }
    }
    foreach ($identity in $identities) {
        $hostTally = $Tally.HostsByIdentity[$identity]
        foreach ($hostName in @(Get-AuditLogProbeSortedKey -Tally $hostTally)) {
            $mark = 'outside the fallback table'
            if ($script:AuditLogCopilotFallbackHostSet.Contains($hostName)) { $mark = 'in the fallback table' }
            'copilot AppHost {0}, identity {1}: {2} record(s), {3}' -f (Format-AuditLogProbeText -Text $hostName -MaxLength $script:AuditLogProbeMaxLabelLength), (Format-AuditLogProbeText -Text $identity -MaxLength $script:AuditLogProbeMaxLabelLength -Plain), $hostTally[$hostName], $mark
        }
    }
    "copilot records with message metadata: $($Tally.MetadataWith)"
    "copilot records without message metadata: $($Tally.MetadataWithout)"
    "copilot CopilotInteraction records with message metadata: $($Tally.InteractionWithMetadata) of $($Tally.InteractionRecords)"
    foreach ($identity in $identities) {
        $counts = $Tally.MetadataByIdentity[$identity]
        'copilot message metadata, identity {0}: {1} with, {2} without' -f (Format-AuditLogProbeText -Text $identity -MaxLength $script:AuditLogProbeMaxLabelLength -Plain), $counts.With, $counts.Without
    }
}

function Get-AuditLogProbeSummary {
    <#
    .SYNOPSIS
        The summary lines tools/Invoke-AuditLogProbe.ps1 prints at the end of a probe run: counts, and Microsoft's own operation and AppHost labels, and nothing else of a record.
    .DESCRIPTION
        Built from the three things a drained run leaves (the handle Start-AuditLogQueries returned, the result Complete-AuditLogQueries
        returned and the observations its -Observe seam delivered) plus the preflight's answer, the run's warnings and the elapsed time. Nothing else
        enters the function, so nothing else can leave it. Returns one string per line; wrap the call in @() where an array is needed.

        What it prints, in order:
          - the ingestion state of the preflight (on, off or unread) and the submission (submitted, throttled, skip reason);
          - the searches: how many were planned, accepted by the service (the handle's 'submitted'), left pending, not submitted;
          - the collection: loaded, complete and the days read of the window;
          - the run's warnings, verbatim, one per line (fixed texts only; a poll or page refused with 403 shows with its permission sentence);
          - per family (powerapps, flow, copilot): its searches, its slices read to the end, days read, Loaded, Complete and PipelineObserved,
            the records the service returned and the records counted, and the DISTINCT operation strings of the records returned, each with its
            count and with what the module does with it ('counted as ...' or 'unclassified' when the module's tables do not know it); for
            powerapps also the number of launch records returned; and, under each operation, the records per ACTOR category (eligible human
            actor, explicit non-human actor, missing or unresolved actor: the module's own three words);
          - for the copilot family: the identity families seen (microsoftCopilot, studio, microsoftAgent, other, absent) with counts, where the
            identity was found (auditData, eventData) with counts, the identity FORMS per identity family with counts (a constant of the module:
            Learn's form and the observed alias with their listed surface, Copilot.Studio.<masked>, MicrosoftAgent.<app>.<masked>, <masked> for
            any other value) each with its records per licence-type category (Premium, Starter, missing, unrecognised), the DISTINCT AppHost
            values per identity family with counts, each marked 'in the fallback
            table' or 'outside the fallback table' (Get-AuditLogCopilotHosts; the mark is about the host alone, whether or not the record carries
            an identity), and the records with and without message metadata (a message object with a boolean isPrompt): in all, among the
            CopilotInteraction records and per identity family;
          - a fixed note that the drain counts searches, slices and records and does not count pages (the result carries no page figure);
          - the elapsed time.

        What it never prints: the per-user profile or anything keyed by user principal name, a search id, a date or time (the handle's window
        bounds and not-before time are never read), a URI, the tenant, a message, a file or app name, a package id or an agent name, the raw
        AppIdentity or the raw licence type (neither is in the observations: only the identity FORM, whose every component is on a finite list of the
        module or masked, and the licence-type CATEGORY are). Operation and AppHost strings are Microsoft's own labels and are printed as they come, in single quotes, cut down to printable
        ASCII and to 64 characters, so a value that is something else can neither start a line of its own nor run on. A value that holds an '@', a
        '/' or a '\' (a user name, a link or a path; '://' holds a '/') is not a label: it is printed as (not a label) instead, one line for each
        distinct value and counted like any other.

        An observation that is not nine values of a known family is not read and is counted in one line. A handle or result of the wrong shape
        never throws: the figure it lacks reads 'unknown'.
    .PARAMETER IngestionEnabled
        The preflight's answer: $true (on), $false (off); anything else, $null included, reads as unread.
    .PARAMETER Handle
        What Start-AuditLogQueries returned, after the drain (the drain writes the status of the searches it submitted back into it).
    .PARAMETER Result
        What Complete-AuditLogQueries returned.
    .PARAMETER Observations
        The (family, operation, appHost, hasMessages, identityFamily, identitySource, identityForm, licenceCategory, actorCategory) tuples the
        drain's -Observe seam delivered, one per unique record the service returned.
    .PARAMETER Elapsed
        The time the probe spent submitting and reading.
    .PARAMETER Warnings
        The run's SkippedWarnings lines.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][AllowNull()][AllowEmptyString()][object]$IngestionEnabled,
        [Parameter(Mandatory)][hashtable]$Handle,
        [Parameter(Mandatory)][hashtable]$Result,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[object]]$Observations,
        [Parameter(Mandatory)][timespan]$Elapsed,
        [AllowNull()][AllowEmptyCollection()][string[]]$Warnings = @()
    )

    $tally = Get-AuditLogProbeTally -Observations $Observations
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('Audit log probe summary')
    $ingestion = 'unread (the preflight could not read it)'
    if ($IngestionEnabled -is [bool]) { $ingestion = if ($IngestionEnabled) { 'on' } else { 'off' } }
    $lines.Add("Unified audit log ingestion (preflight): $ingestion")
    $lines.AddRange([string[]]@(Get-AuditLogProbeSubmissionLine -Handle $Handle))
    $lines.AddRange([string[]]@(Get-AuditLogProbeCollectionLine -Result $Result))
    $lines.AddRange([string[]]@(Get-AuditLogProbeWarningLine -Warnings $Warnings))
    foreach ($family in @(Get-AuditLogFamilies)) {
        $lines.AddRange([string[]]@(Get-AuditLogProbeFamilyLine -Family $family -Handle $Handle -Result $Result -Tally $tally))
        if ($family -eq 'copilot') { $lines.AddRange([string[]]@(Get-AuditLogProbeCopilotLine -Tally $tally)) }
    }
    if ($tally.Ignored -gt 0) { $lines.Add("Observations ignored (not nine values of a known family): $($tally.Ignored)") }
    $lines.Add('Note: the drain counts searches, slices and records; it does not count pages.')
    $seconds = [long][math]::Max(0, [math]::Floor($Elapsed.TotalSeconds))
    $lines.Add(('Elapsed (submitting and reading): {0}:{1:00}:{2:00}' -f [long][math]::Floor($seconds / 3600), [long][math]::Floor(($seconds % 3600) / 60), ($seconds % 60)))
    $lines.Add('End of the audit log probe summary')
    return $lines.ToArray()
}

# ---------------------------------------------------------------------------------------------------------------------
# The first-run probe's error-handling check: Test-AuditLogErrorHandling
# ---------------------------------------------------------------------------------------------------------------------
# The unit tests model how the Graph SDK reports a failed call (a terminating error that carries the HTTP status, and beside it a
# non-terminating error record that Invoke-AuditLogGraphAttempt keeps off the console) with a mock, because the SDK cannot be driven offline.
# This check shows it on the real SDK, once, from tools/Invoke-AuditLogProbe.ps1: ONE read of a search that cannot exist.

# The budget of the check's one request, the lane's usual deadline: no request starts after it and none of the wrapper's waits ends after it
# (a request already running can end later). A read of a search that does not exist is answered at once; the bound only stops a service that
# answers with a retryable status from keeping the probe waiting.
$script:AuditLogErrorCheckDeadlineSeconds = 60

function Test-AuditLogErrorHandling {
    <#
    .SYNOPSIS
        One live read of an audit-log search that cannot exist, to show how a failed Graph call is handled; used by tools/Invoke-AuditLogProbe.ps1.
    .DESCRIPTION
        Makes ONE GET of the audit-log searches collection plus '/' plus a freshly generated GUID (a search that cannot exist) through
        Invoke-AuditLogRequest, the lane's one request wrapper, with a deadline of its own (60 seconds). Nothing is created, changed or
        deleted. The call fails, and what the lane does with the failure is what is measured: whether the HTTP status reaches the lane, whether
        the wrapper retries (Waits counts the waits it started, through the Sleep seam; a 404 should have none) and how many error records the
        SDK wrote that Invoke-AuditLogGraphAttempt kept off the console (HiddenRecords, the change in its module-scope counter over this one
        call; the SDK writes one only for a failure before the request is sent, so the expected 404 shows 0).

        Returns @{ Status [int]; Ok [bool]; Waits [int]; HiddenRecords [int]; Verdict [string] }. Status is the HTTP status of the last attempt
        (0 when it carried none, 200 when the read succeeded). Verdict is exactly one of:
          not-found     the status is 404
          refused       the status is 403
          other-status  any other HTTP status
          no-status     the failure carried no HTTP status
          succeeded     the read succeeded (Ok)
        The GUID and the URI are never returned, logged or printed, and neither is the wrapper's error text.
    .PARAMETER Clock
        Returns the current UTC time. A test seam; the default reads the system clock.
    .PARAMETER Sleep
        Waits the given number of whole seconds. A test seam; the default is Start-Sleep. Every call of it is counted in Waits.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [scriptblock]$Clock = { [datetime]::UtcNow },
        [scriptblock]$Sleep = { param($s) Start-Sleep -Seconds $s }
    )

    $waits = [System.Collections.Generic.List[int]]::new()
    # The seam is copied to a local first: the closure captures locals, and PSScriptAnalyzer does not see a parameter used only inside a scriptblock.
    $sleepSeam = $Sleep
    $countingSleep = { param($s) $waits.Add([int]$s); & $sleepSeam $s }.GetNewClosure()
    $deadline = ([datetime](& $Clock)).ToUniversalTime().AddSeconds($script:AuditLogErrorCheckDeadlineSeconds)
    $uri = Get-AuditLogQueryUri -QueryId ([guid]::NewGuid().ToString())
    $hiddenBefore = $script:AuditLogHiddenErrorRecordCount
    $outcome = Invoke-AuditLogRequest -Method GET -Uri $uri -Deadline $deadline -Clock $Clock -Sleep $countingSleep
    $hidden = $script:AuditLogHiddenErrorRecordCount - $hiddenBefore

    $status = [int]$outcome.Status
    $verdict = 'no-status'
    if ($outcome.Ok -eq $true) { $verdict = 'succeeded' }
    elseif ($status -eq 404) { $verdict = 'not-found' }
    elseif ($status -eq 403) { $verdict = 'refused' }
    elseif ($status -gt 0) { $verdict = 'other-status' }
    return @{ Status = $status; Ok = ($outcome.Ok -eq $true); Waits = $waits.Count; HiddenRecords = [int]$hidden; Verdict = $verdict }
}

# The function list is positional on purpose. PSScriptAnalyzer 1.25.0 resolves a named Export-ModuleMember parameter with
# CommandInfo.ResolveParameter from two rules that run in parallel, and one of them can then throw a NullReferenceException.
# The positional form exports the same functions (Function is the first positional parameter) and the analyzer still reads the names.
Export-ModuleMember Get-AuditLogWindow, Get-AuditLogSlices, Get-AuditLogQueryBody, Get-AuditLogFamilies,
    Get-AuditLogRecordClass, Test-AuditLogUserActor, New-AuditLogProfileStore, Add-AuditLogRecord, Complete-AuditLogProfile,
    Get-AuditLogCopilotHosts, Get-AuditLogLaunchOperations, Get-AuditLogFlowAuthoringOperations,
    Start-AuditLogQueries, Complete-AuditLogQueries, Get-AuditLogDefaultResult, Get-AuditLogProbeSummary, Test-AuditLogErrorHandling,
    Get-AuditLogConfirmedFamilies, Get-LoaAuditCollectionOutcome
