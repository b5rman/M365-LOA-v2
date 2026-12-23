# PbiActivityCollection.psm1 - Power BI activity-log classification for Pro right-sizing (scenario 176)
#
# Task 1 ships the PURE layer only: the query window, the two operation vocabularies, the
# capacity free-viewer rule, the per-user profile aggregation, and the viewer eligibility
# resolver. No network call lives here yet -- Get-PbiData (Power BI Admin REST:
# admin/activityevents + admin/capacities + admin/groups?$expand=datasets) is Task 2 and
# lands in this file. The datasets expansion (PR C, 2026-09-03) returns every semantic model
# inline under the workspace that hosts it, so a viewed report's model can be traced to a
# capacity without a second inventory request.
#
# The classification exists to answer one licensing question honestly: can a Power BI Pro
# holder be moved to the free licence? Microsoft's rule is that a FREE user may consume
# content only from a workspace backed by Premium P* or Fabric F64+ capacity. So a user who
# only VIEWS, and only views content on such capacity, is a Pro reclaim candidate; anyone who
# authors, or who views anything on shared/Pro/PPU/trial/small-F capacity, is not. Any
# operation the vocabularies do not recognise makes the role Unknown rather than Viewer --
# the safe direction, since an unrecognised author-style operation must never read as a
# free-able viewer.
#
# Refs (verified 2026-09-01):
#   https://learn.microsoft.com/fabric/admin/operation-list
#   https://learn.microsoft.com/power-bi/enterprise/service-premium-what-is
#   https://learn.microsoft.com/fabric/fundamentals/fabric-trial

#Requires -Version 7.0

# Operation vocabularies. Every name below is present on the Fabric operation list; the two
# sets are deliberately disjoint and deliberately incomplete -- anything absent is an "other"
# operation that proves presence but never establishes a viewer.
$script:PbiAuthorOperations = @(
    'CreateReport', 'EditReport', 'CopyReport', 'RebindReport', 'UpdateReportContent', 'PublishToWebReport',
    'ShareReport', 'ShareDashboard', 'ShareDataset',
    'CreateDashboard', 'EditDashboard', 'PinTile',
    'CreateApp', 'CreateOrgApp', 'UnpublishApp',
    'CreateWorkspace', 'CreateGroup', 'AddGroupMembers',
    'CreateDataset', 'EditDataset', 'PostDatasetRows', 'CreateDataflow', 'PublishDataflow'
)

$script:PbiViewerOperations = @(
    'ViewReport', 'ViewDashboard', 'ViewTile', 'ExportReport', 'ExportTile', 'PrintReport', 'PrintDashboard'
)

function Get-PbiUtcNow {
    <#
    .SYNOPSIS
        The current UTC instant, as one mockable seam.
    .DESCRIPTION
        Deliberately private and deliberately trivial. Get-PbiData reads the clock TWICE --
        once for the window it advertises, once immediately before the activity requests go
        out -- and the whole point of the second read is that time passes in between. A test
        can only pin that by making the clock move, which means the clock has to be
        interceptable: [datetime]::UtcNow is not, this is.
    #>
    return [datetime]::UtcNow
}

function Get-PbiActivityWindow {
    <#
    .SYNOPSIS
        Computes the from/to window for an admin/activityevents query, kept one full day
        inside the 28-day activity-log retention.
    .DESCRIPTION
        ReportPeriod is the audit's 'D<days>' token (D7/D30/D90/D180). The Power BI activity
        log holds 28 days of events (Learn, verified 2026-09-01) and the API judges that
        boundary at REQUEST time, not when the caller worked the window out. The clamp is
        therefore 27, one full day inside retention, and D28 clamps to 27 as well. A
        malformed or zero period falls back to the audit default of 90, which clamps the
        same way. A SHORTER window is honored verbatim (D7 stays 7) because the caller asked
        for less data, not more.

        The day of head-room is what absorbs everything that happens between computing a
        window and the request arriving: the token call, the capacity probe and the
        workspace pages ahead of it, any retry backoff inside those, and clock skew between
        this machine and the service. The first live run learned that the hard way -- a
        start time of Now-28d that was 28 days and 3 seconds old on arrival was refused with
        HTTP 400, and one refused day soft-failed the whole collection.

        Consumers must report the CLAMPED Days value to the customer -- printing "the last
        90 days" over 27 days of evidence is the misread this clamp exists to prevent. The
        number is also exactly what gets requested, so a card quoting it is quoting the span
        that was really read, not a boundary the request stopped short of.

        Timestamps are emitted as UTC ISO-8601 (Z-suffixed) strings, formatted with
        InvariantCulture exactly like Get-PstnCallWindow. $Now is injectable for
        deterministic testing.
    #>
    [CmdletBinding()]
    param(
        [string]$ReportPeriod = 'D90',
        [datetime]$Now = [datetime]::UtcNow
    )

    $days = 90
    if ($ReportPeriod -match '^D(\d+)$') { $days = [int]$Matches[1] }
    if ($days -lt 1) { $days = 90 }      # guard D0 and a negative-free but zero token
    if ($days -gt 27) { $days = 27 }     # 28-day retention, judged at request time, less a day of head-room

    $toUtc = $Now.ToUniversalTime()
    $fromUtc = $toUtc.AddDays(-$days)
    return @{
        FromUtc = $fromUtc.ToString("yyyy-MM-ddTHH:mm:ssZ", [System.Globalization.CultureInfo]::InvariantCulture)
        ToUtc   = $toUtc.ToString("yyyy-MM-ddTHH:mm:ssZ",   [System.Globalization.CultureInfo]::InvariantCulture)
        Days    = $days
    }
}

function Get-PbiAuthorOperations {
    <#
    .SYNOPSIS
        The activity-log operation names that establish a user as a Power BI AUTHOR.
    .DESCRIPTION
        Authoring, sharing and workspace/dataset management operations, all verified against
        the Fabric operation list. Holding any one of these means the user needs Pro (or
        capacity-backed authoring rights) and must never be offered the free licence.

        Returned with a leading comma so a single-element result still reaches the caller as
        an array rather than being unrolled by the pipeline.
    #>
    [CmdletBinding()]
    param()
    return , [string[]]$script:PbiAuthorOperations
}

function Get-PbiViewerOperations {
    <#
    .SYNOPSIS
        The activity-log operation names that a FREE user can perform on capacity-backed
        content.
    .DESCRIPTION
        View/export/print operations only, each confirmed available to a free viewer on
        Premium or F64+ capacity per Learn's end-user feature table. Explore-style
        operations are deliberately absent: ExploreDataset requires Build permission, so it
        is an "other" operation and pushes the role to Unknown.

        Returned with a leading comma so the caller always receives an array.
    #>
    [CmdletBinding()]
    param()
    return , [string[]]$script:PbiViewerOperations
}

function Test-PbiCapacityAllowsFreeViewers {
    <#
    .SYNOPSIS
        Returns $true only for capacity SKUs on which a FREE (unlicensed) user may consume
        content.
    .DESCRIPTION
        Premium P1-P5 and Fabric F64 and above carry free-viewer rights. Everything else
        does not, and each exclusion matters:

          - EM1-EM3 and A1-A8 are embedded/legacy SKUs with no free-viewer entitlement.
          - F2 through F32 are below the F64 threshold Microsoft sets for free consumption.
          - PPU is a per-user licence, not shared capacity -- every consumer needs PPU too.
          - FT1 / Trial is a FABRIC TRIAL capacity. A trial is provisioned as F4 or F64 and
            expires after 60 days, at which point its workspaces fall back to Pro. Capacity
            that is guaranteed to disappear can never be the basis of a licence decision, so
            a trial reads as "does not allow free viewers" even when its underlying size
            happens to be F64.

        Input is trimmed and upper-cased; a null or empty SKU is $false (unknown capacity is
        never credited).
    #>
    [CmdletBinding()]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string]$Sku
    )

    $s = "$Sku".Trim().ToUpperInvariant()
    if ([string]::IsNullOrWhiteSpace($s)) { return $false }
    if ($s -match '^P[1-5]$') { return $true }
    if ($s -match '^F(64|128|256|512|1024|2048|4096|8192)$') { return $true }
    return $false
}

function Get-PbiPropertyValue {
    <#
    .SYNOPSIS
        Reads a named property off an activity-log row without assuming it exists.
    .DESCRIPTION
        activityevents rows are heterogeneous: the property set differs per operation, and a
        field that is present for one operation is simply absent for another. Reading an
        absent property directly is fine under normal PowerShell but throws under
        Set-StrictMode, so every read goes through this guard. Returns $null when the
        property is absent or its value is blank.
    #>
    param(
        $Row,
        [string]$Name
    )

    if ($null -eq $Row) { return $null }
    $prop = $Row.PSObject.Properties[$Name]
    if ($null -eq $prop) { return $null }
    $value = $prop.Value
    if ($null -eq $value) { return $null }
    if ($value -is [string] -and [string]::IsNullOrWhiteSpace($value)) { return $null }
    return $value
}

function Test-PbiRowFailed {
    <#
    .SYNOPSIS
        Reads an activity-log row's IsSuccess value and answers "did this attempt FAIL".
    .DESCRIPTION
        Learn's get-activity-events reference documents IsSuccess per row, but not one fixed
        serialisation: the JSON the admin API returns has been seen carrying a real boolean,
        the strings 'true'/'false' in either casing, and 0/1. All three are recognised.

        Only a value that POSITIVELY reads as false answers $true here. Absent, blank and
        unrecognised all answer $false, so the row keeps counting -- an event with no readable
        status is still an event, and reading an unfamiliar serialisation as a failure would
        silently delete real evidence from every count in the profile. That is the opposite
        direction from the accusing gates elsewhere in this feature, and deliberately so: here
        the unknown state keeps evidence rather than manufacturing it.

        Takes the value, never the row: the caller already reads it through
        Get-PbiPropertyValue, which is the module's Set-StrictMode guard for absent
        properties, and a second read here would be a second chance to get that guard wrong.
    #>
    param(
        [AllowNull()]
        $Value
    )

    if ($null -eq $Value) { return $false }
    if ($Value -is [bool]) { return (-not $Value) }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal]) { return ($Value -eq 0) }

    $text = "$Value".Trim()
    if ([string]::IsNullOrWhiteSpace($text)) { return $false }
    if ($text -ieq 'false' -or $text -eq '0') { return $true }
    return $false
}

function Get-PbiRowSuccessState {
    <#
    .SYNOPSIS
        Classifies an activity-log row's IsSuccess as Absent, Succeeded, Failed or Uncertain.
    .DESCRIPTION
        Test-PbiRowFailed answers the COUNTING question ("did the log say this attempt
        failed"), and everything that is not a positive failure keeps counting. This answers
        the stricter question a compliance charge needs: did the log give any reason to doubt
        that the event happened.

            Absent     the row carries no IsSuccess property at all. That is the DOCUMENTED
                       shape of a view row: every ViewReport and ViewDashboard sample in
                       Learn's Admin - Get Activity Events reference omits the property, and
                       the Power BI audit schema lists no field as mandatory. The log made no
                       statement, so the row stands as the event it records.
            Succeeded  the property is present and positively reads true (a boolean, the
                       text 'true' in either casing, or 1) -- the form Learn's GetSnapshots
                       sample carries.
            Failed     the property positively reads false. Exactly the rows
                       Test-PbiRowFailed drops; the two must never disagree.
            Uncertain  the property is PRESENT but null, blank or not a recognised status.
                       The log did say something about this event and it cannot be read, so
                       success is not established.

        Absent and Uncertain are kept apart on purpose. Get-PbiPropertyValue folds an absent
        property, a null value and a blank string into one $null, which is right for every
        other read in this module and wrong here: treating the documented no-status view row
        as doubtful would discard nearly all real view evidence, while treating a malformed
        status as that same clean row would let an unreadable value stand up a charge.

        Takes the ROW, unlike Test-PbiRowFailed, because presence is the fact being read.
    #>
    param(
        [AllowNull()]
        $Row
    )

    if ($null -eq $Row) { return 'Absent' }
    $prop = $Row.PSObject.Properties['IsSuccess']
    if ($null -eq $prop) { return 'Absent' }
    $value = $prop.Value
    if ($null -eq $value) { return 'Uncertain' }
    if ($value -is [bool]) {
        if ($value) { return 'Succeeded' }
        return 'Failed'
    }
    if ($value -is [int] -or $value -is [long] -or $value -is [double] -or $value -is [decimal]) {
        if ($value -eq 0) { return 'Failed' }
        if ($value -eq 1) { return 'Succeeded' }
        return 'Uncertain'
    }

    $text = "$value".Trim()
    if ([string]::IsNullOrWhiteSpace($text)) { return 'Uncertain' }
    if ($text -ieq 'false' -or $text -eq '0') { return 'Failed' }
    if ($text -ieq 'true' -or $text -eq '1') { return 'Succeeded' }
    return 'Uncertain'
}

function ConvertTo-PbiUserProfile {
    <#
    .SYNOPSIS
        Aggregates admin/activityevents rows into a per-user Power BI activity profile.
    .DESCRIPTION
        Returns a case-insensitive hashtable keyed by the row's UserId (the activity log's
        UPN field). Rows with a null or blank UserId are service/refresh rows and are
        skipped. So are rows whose UserId carries no '@': the log records a service
        principal's or app's object id there, and an app id is not an account anyone can be
        told to license, so counting one as a user would invent a person. Those rows are
        tallied into the optional -SkippedPrincipalRows [ref] (see below) so the collector
        can report how many were dropped instead of dropping them silently.

        Each value is:

            Role               Author | Viewer | Unknown | None
            AuthorOps          HashSet of matched author operations
            ViewerOps          HashSet of matched viewer operations
            OtherOps           HashSet of everything else
            ViewedWorkspaceIds HashSet of workspace ids seen on VIEWER operations only
            ViewerWorkspaceIds the SAME OBJECT as ViewedWorkspaceIds, under the name the
                               consumption helper reads (see below)
            AuthorWorkspaceIds HashSet of workspace ids seen on AUTHOR operations only
            AllWorkspaceIds    HashSet of workspace ids seen on ANY operation
            ConfirmedWorkspaceIds
                               HashSet of workspace ids carrying at least one VIEWER or
                               AUTHOR row whose status is Absent or Succeeded (see
                               Get-PbiRowSuccessState). A subset of the viewer and author
                               sets, never a replacement for them.
            UncertainEventCount
                               int: counted rows whose IsSuccess is present but null, blank
                               or unreadable. They are INCLUDED in EventCount.
            ConsumptionMethods HashSet of distinct ConsumptionMethod values seen
            EventCount         SUCCESSFUL (or status-absent) rows attributed to this user
            ViewerEventCount   of those, the ones carrying a viewer operation
            AuthorEventCount   of those, the ones carrying an author operation
            FailedEventCount   rows whose IsSuccess said the attempt FAILED, which count
                               towards nothing else at all
            LastActivityUtc    the newest parseable CreationTime, or $null
            ViewedDatasetIds   HashSet of the DatasetId (the semantic model) behind every
                               SUCCESSFUL viewer operation that carries one
            ConfirmedViewedDatasetIds
                               HashSet of the DatasetId behind every viewer row that is
                               also CONFIRMED (status Absent or Succeeded). Filled from the
                               same row that carries the id, so it links the model to the
                               confirmed event. A subset of ViewedDatasetIds.
            ViewerOpsWithoutDataset
                               int: SUCCESSFUL viewer operations that carry NO DatasetId --
                               dashboards (a ViewDashboard row names no model; a tile can pin
                               visuals from several) and any ViewReport row shipped without
                               one. Counted rather than ignored, because the eligibility
                               resolver has to know a view happened whose model it cannot
                               trace: that is an evidence gap, not a confirmed model.

        Both dataset fields sit under the same successful-or-status-absent rule as
        ViewedWorkspaceIds, and author/other operations touch neither.

        EventCount COUNTS ONLY SUCCESSFUL-OR-STATUS-ABSENT ROWS. Learn's get-activity-events
        reference documents IsSuccess per row, and a denied or failed attempt is not use of
        the product: counting one would let a refused view justify a PPU seat (176) or accuse
        an account of consuming content it never saw (177). A row whose IsSuccess is present
        and reads false is tallied in FailedEventCount and contributes to NOTHING else -- not
        the ops, not any workspace set, not the Role, not LastActivityUtc. An ABSENT or
        unrecognised status still counts: an event with no status is still an event, and that
        direction only ever keeps evidence the log itself did not qualify. The count therefore
        stays "rows attributed to this user" in the sense the CSV's 'Power BI Events' column
        reports, minus the ones the log says did not happen.

        ACTIVITY evidence and AFFIRMATIVE COMPLIANCE evidence are kept apart. Every count
        and set above follows the counting rule: a row counts unless the log says it failed.
        ConfirmedWorkspaceIds follows the stricter one: a workspace enters it only through a
        consumption row the log gave no reason to doubt. A row whose IsSuccess is present
        but unreadable still counts as activity and still names its workspace in the viewer
        or author set, but it confirms nothing, so the consumption helper will not raise a
        Premium Per User requirement on it alone.

        ViewedWorkspaceIds, AuthorWorkspaceIds and AllWorkspaceIds are separate on purpose
        and none is a superset the others can be derived from cheaply at the call site.
        Viewer eligibility asks "is every workspace this account VIEWED free-capable", so an
        authored workspace must never enter that set; the shared-consumption question asks
        "which workspaces did this account CONSUME", which is the viewer set UNION the author
        set -- an author op on an unlicensed shared workspace is the same evidence as a view,
        while a workspace-administration or unrecognised op is no consumption evidence at all
        and must never carry an accusation. AllWorkspaceIds keeps every class, for a caller
        that genuinely wants "touched at all". Collapsing any of them moves money.

        ViewerWorkspaceIds is the SAME HashSet instance as ViewedWorkspaceIds, not a copy:
        Resolve-PbiViewerEligibility and 176 read the older name, the consumption helper reads
        the newer one, and two independently-filled sets would be free to drift apart.

        ConsumptionMethod values are free text ("Power BI Web", "Power BI Mobile", "Teams",
        "Embed for your organization", ...). Microsoft documents no closed set, so they are
        stored verbatim and never parsed into a category.

        The role rule is deliberately strict: Author wins whenever any author operation
        exists; Viewer requires at least one viewer operation AND zero other operations;
        anything else with events is Unknown. A user who views AND does something the
        vocabulary does not recognise is therefore Unknown, not Viewer -- an unrecognised
        operation could be authoring under a name this module has not learned, and the cost
        of guessing wrong is telling a real author to drop to the free licence.

        Event CapacityId is deliberately NOT retained. It is null for app-distributed views,
        so it cannot answer the capacity question; eligibility reads the workspace map only.

        The operation name comes from Activity, falling back to Operation when Activity is
        absent, and to the literal '(unknown)' when neither is present (which lands in
        OtherOps and so yields Unknown).
    #>
    [CmdletBinding()]
    param(
        [AllowNull()]
        [object[]]$Rows,

        # Opt-in tally of the service-principal rows dropped above. Declared with NO default
        # expression on purpose (the PR #191 rule): a [ref] parameter's default goes through
        # the same type-transformation pipeline as a supplied argument, and $null cannot
        # transform into a [ref], so "= $null" would throw for every caller that omits it.
        # Every write is $PSBoundParameters-guarded, and it is an ASSIGNMENT, not an
        # increment -- one call answers for one row set.
        [ref]$SkippedPrincipalRows
    )

    $principalRowsSkipped = 0
    $profiles = [hashtable]::new([StringComparer]::OrdinalIgnoreCase)
    if (-not $Rows) {
        if ($PSBoundParameters.ContainsKey('SkippedPrincipalRows')) { $SkippedPrincipalRows.Value = $principalRowsSkipped }
        return $profiles
    }

    $authorSet = [System.Collections.Generic.HashSet[string]]::new([string[]]$script:PbiAuthorOperations, [StringComparer]::OrdinalIgnoreCase)
    $viewerSet = [System.Collections.Generic.HashSet[string]]::new([string[]]$script:PbiViewerOperations, [StringComparer]::OrdinalIgnoreCase)

    foreach ($row in $Rows) {
        if ($null -eq $row) { continue }

        $upn = Get-PbiPropertyValue -Row $row -Name 'UserId'
        if ($null -eq $upn) { continue }
        $upn = "$upn".Trim()
        if ([string]::IsNullOrWhiteSpace($upn)) { continue }
        # No '@' means an object id, not an account: a service principal or app registration.
        if ($upn -notlike '*@*') { $principalRowsSkipped++; continue }

        if (-not $profiles.ContainsKey($upn)) {
            # Built as a local first so ViewedWorkspaceIds and ViewerWorkspaceIds can be the
            # SAME instance. Two `[HashSet]::new(...)` expressions would be two sets, and the
            # alias would silently stop tracking the moment either name was filled alone.
            $viewedSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $profiles[$upn] = @{
                Role               = 'None'
                AuthorOps          = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                ViewerOps          = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                OtherOps           = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                ViewedWorkspaceIds = $viewedSet
                ViewerWorkspaceIds = $viewedSet
                AuthorWorkspaceIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                AllWorkspaceIds    = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                ConfirmedWorkspaceIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                UncertainEventCount = 0
                ConsumptionMethods = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                EventCount         = 0
                ViewerEventCount   = 0
                AuthorEventCount   = 0
                FailedEventCount   = 0
                LastActivityUtc    = $null
                ViewedDatasetIds   = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                ConfirmedViewedDatasetIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                ViewerOpsWithoutDataset = 0
            }
        }
        $entry = $profiles[$upn]

        # The IsSuccess gate sits BEFORE every other read, so a failed attempt cannot reach
        # the ops, the workspace sets, the Role or LastActivityUtc. The profile entry itself
        # is still created above -- FailedEventCount has to live somewhere, and an account
        # whose every attempt failed is a real thing to be able to see.
        if (Test-PbiRowFailed -Value (Get-PbiPropertyValue -Row $row -Name 'IsSuccess')) {
            $entry.FailedEventCount++
            continue
        }
        $entry.EventCount++

        # The counting rule above is unchanged: this row is activity. Whether it is also
        # AFFIRMATIVE evidence is a separate read (see Get-PbiRowSuccessState). 'Failed'
        # cannot reach here; were the two helpers ever to disagree, the row would read as
        # unconfirmed, which is the direction that charges nothing.
        $successState = Get-PbiRowSuccessState -Row $row
        $rowConfirmed = ($successState -eq 'Absent') -or ($successState -eq 'Succeeded')
        if (-not $rowConfirmed) { $entry.UncertainEventCount++ }

        $op = Get-PbiPropertyValue -Row $row -Name 'Activity'
        if ($null -eq $op) { $op = Get-PbiPropertyValue -Row $row -Name 'Operation' }
        if ($null -eq $op) { $op = '(unknown)' }
        $op = "$op".Trim()
        if ([string]::IsNullOrWhiteSpace($op)) { $op = '(unknown)' }

        $isViewerOp = $false
        $isAuthorOp = $false
        if ($authorSet.Contains($op)) {
            [void]$entry.AuthorOps.Add($op)
            $isAuthorOp = $true
            $entry.AuthorEventCount++
        }
        elseif ($viewerSet.Contains($op)) {
            [void]$entry.ViewerOps.Add($op)
            $isViewerOp = $true
            $entry.ViewerEventCount++
        }
        else {
            [void]$entry.OtherOps.Add($op)
        }

        # Read ONCE for all three sets. AllWorkspaceIds takes the id off every operation
        # class; ViewedWorkspaceIds keeps its viewer-only contract, which viewer eligibility
        # depends on -- an authored workspace in that set would block a free move that is
        # available; AuthorWorkspaceIds is its author-only twin, so the consumption helper can
        # union the two without ever admitting an admin or unrecognised op.
        $wsId = Get-PbiPropertyValue -Row $row -Name 'WorkspaceId'
        if ($null -ne $wsId) {
            $wsId = "$wsId".Trim()
            if (-not [string]::IsNullOrWhiteSpace($wsId)) {
                [void]$entry.AllWorkspaceIds.Add($wsId)
                if ($isViewerOp) { [void]$entry.ViewedWorkspaceIds.Add($wsId) }
                elseif ($isAuthorOp) { [void]$entry.AuthorWorkspaceIds.Add($wsId) }
                # Consumption rows only, like the two sets it qualifies: an administration
                # or unrecognised operation confirms no consumption however clean its status.
                if ($rowConfirmed -and ($isViewerOp -or $isAuthorOp)) { [void]$entry.ConfirmedWorkspaceIds.Add($wsId) }
            }
        }

        # DatasetId is the semantic model behind a ViewReport row (Learn admin-activity-log,
        # sample response 2); a ViewDashboard row carries none. VIEWER ops only, and only
        # the successful ones -- the IsSuccess gate above already dropped the failed rows,
        # exactly as it does for ViewedWorkspaceIds. A successful viewer op WITHOUT a
        # DatasetId is counted, never silently skipped: the resolver must know a view
        # happened whose model it cannot trace, or an all-dashboard viewer would read as
        # "every model confirmed" on zero models.
        if ($isViewerOp) {
            $dsId = Get-PbiPropertyValue -Row $row -Name 'DatasetId'
            if ($null -ne $dsId) { $dsId = "$dsId".Trim() } else { $dsId = '' }
            if ([string]::IsNullOrWhiteSpace($dsId)) { $entry.ViewerOpsWithoutDataset++ }
            else {
                [void]$entry.ViewedDatasetIds.Add($dsId)
                # Affirmative evidence for THIS model: the same row is a viewer row, carries
                # the model id and is confirmed. Never derived from a workspace match -- a
                # confirmed view of one model and an unreadable view of another can share a
                # report workspace, and only the first model was confirmed.
                if ($rowConfirmed) { [void]$entry.ConfirmedViewedDatasetIds.Add($dsId) }
            }
        }

        $method = Get-PbiPropertyValue -Row $row -Name 'ConsumptionMethod'
        if ($null -ne $method) {
            $method = "$method".Trim()
            if (-not [string]::IsNullOrWhiteSpace($method)) { [void]$entry.ConsumptionMethods.Add($method) }
        }

        $created = Get-PbiPropertyValue -Row $row -Name 'CreationTime'
        if ($null -ne $created) {
            if ($created -is [datetime]) {
                $parsed = $created.ToUniversalTime()
                if ($null -eq $entry.LastActivityUtc -or $parsed -gt $entry.LastActivityUtc) { $entry.LastActivityUtc = $parsed }
            }
            else {
                $parsed = [datetime]::MinValue
                $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
                if ([datetime]::TryParse("$created", [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$parsed)) {
                    if ($null -eq $entry.LastActivityUtc -or $parsed -gt $entry.LastActivityUtc) { $entry.LastActivityUtc = $parsed }
                }
                # an unparseable timestamp is ignored: it must never overwrite a known one
            }
        }
    }

    foreach ($key in @($profiles.Keys)) {
        $entry = $profiles[$key]
        if ($entry.AuthorOps.Count -gt 0) { $entry.Role = 'Author' }
        elseif ($entry.ViewerOps.Count -gt 0 -and $entry.OtherOps.Count -eq 0) { $entry.Role = 'Viewer' }
        elseif ($entry.OtherOps.Count -gt 0) { $entry.Role = 'Unknown' }
        else { $entry.Role = 'None' }
    }

    if ($PSBoundParameters.ContainsKey('SkippedPrincipalRows')) { $SkippedPrincipalRows.Value = $principalRowsSkipped }
    return $profiles
}

function Get-PbiMapEntryValue {
    <#
    .SYNOPSIS
        Property-guarded read of one field off a workspace-map entry.
    .DESCRIPTION
        Map entries are built by the collector and may legitimately omit optional flags (an
        older or partial build carries no IsTrial key, for example). An absent key must read
        as the supplied default rather than throwing or reading as $null-that-looks-false in
        an unexpected place. Handles both hashtable and object-shaped entries.
    #>
    param(
        $Entry,
        [string]$Name,
        $Default = $null
    )

    if ($null -eq $Entry) { return $Default }
    if ($Entry -is [System.Collections.IDictionary]) {
        if (-not $Entry.Contains($Name)) { return $Default }
        $value = $Entry[$Name]
        if ($null -eq $value) { return $Default }
        return $value
    }
    $prop = $Entry.PSObject.Properties[$Name]
    if ($null -eq $prop -or $null -eq $prop.Value) { return $Default }
    return $prop.Value
}

function Get-PbiProfileCount {
    <#
    .SYNOPSIS
        Property-guarded, non-negative integer read of one counter off a user profile.
    .DESCRIPTION
        A profile built by an older ConvertTo-PbiUserProfile, or hand-shaped by a caller,
        carries no ViewerEventCount / AuthorEventCount key. An absent or unparseable counter
        reads as 0 rather than throwing inside a scenario Evaluate block, where a throw is
        swallowed and the whole assessment silently disappears. A negative value is also 0:
        nothing in this module can produce one, and a caller must never be handed a count it
        could print.
    #>
    param(
        [AllowNull()]
        [hashtable]$UserProfile,
        [string]$Name
    )

    if ($null -eq $UserProfile) { return 0 }
    if (-not $UserProfile.ContainsKey($Name)) { return 0 }
    $parsed = 0
    if (-not [int]::TryParse("$($UserProfile[$Name])", [ref]$parsed)) { return 0 }
    if ($parsed -lt 0) { return 0 }
    return $parsed
}

function Resolve-PbiViewerEligibility {
    <#
    .SYNOPSIS
        Decides whether a view-only Power BI Pro holder could run on the free licence.
    .DESCRIPTION
        Takes a profile from ConvertTo-PbiUserProfile (Role plus ViewedWorkspaceIds, and
        since PR C ViewedDatasetIds + ViewerOpsWithoutDataset), a workspace map
        (workspaceId -> @{ Name; CapacityId; Sku; CapacityState; AllowsFreeViewers; IsPpu;
        IsTrial; IsUnresolvedCapacity; Type; IsShared }) and an OPTIONAL dataset map
        (datasetId -> workspaceId, the collector's DatasetMap) and returns EIGHT keys
        (five until PR C; the contract is documented as CHANGED 5 -> 7):

            CanUseFree               $true only when every viewed workspace qualifies AND no
                                     viewed report's semantic model sits somewhere that
                                     blocks a free viewer (rules 9-10)
            Blocker                  CUSTOMER PROSE for the first reason free consumption is
                                     impossible, or ''
            BlockerCode              the machine token behind that prose, or ''
            QualifyingWorkspaceCount viewed workspaces that do allow free consumption
            BlockedWorkspaceCount    every other viewed workspace, unknown ids included
            SemanticModelConfirmed   $true only when CanUseFree AND every viewed dataset
                                     resolved to a qualifying workspace AND the profile
                                     recorded no viewer op without a DatasetId
            UnresolvedDatasetCount   viewed datasets that could not be traced to a
                                     qualifying-or-blocking workspace, PLUS the profile's
                                     ViewerOpsWithoutDataset
            CoveredPpuWorkspaceCount distinct Premium Per User workspaces named in
                                     -CoveredPpuWorkspaceIds that were the ONLY thing left
                                     in the way (BlockerCode 'PpuCovered'); 0 otherwise

        -CoveredPpuWorkspaceIds exists for one caller. When the Premium Per User access
        review already states the Premium Per User dependency on an account, 176 must not
        state it a second time, yet every OTHER blocker must still be reported and the free
        licence must never be released. So a covered workspace is skipped as a blocker
        CLASS, the next class in precedence is reported if there is one, and if none is left
        the verdict is CanUseFree = $false with BlockerCode 'PpuCovered'. An uncovered
        Premium Per User workspace keeps its Ppu / DatasetPpu blocker.

        The two workspace counts count WORKSPACES the user viewed, never models: rules 9-10
        leave them exactly as rules 1-8 computed them.

        Blocker is PROSE, not a token. It is spliced straight onto a customer card after
        "This account cannot move to Fabric (Free) -- ", so it is a complete lower-case clause
        carrying no trailing period, and BlockerCode carries the token for any caller that
        needs to branch on the cause. The one exception is the NotViewer state, whose Blocker
        stays the internal 'not a viewer' string: it is structurally unreachable from a
        customer card, because 176 only enters its blocked branch once the role IS Viewer.

        Rules are evaluated in a fixed order and the first hit wins:
          1. the user is not a viewer                              NotViewer
          2. the view events carry no workspace id at all           NoWorkspaceId
          3. a viewed workspace is absent from the map              UnknownWorkspace
          4. a viewed workspace sits on a capacity the admin
             API did not return                                    UnresolvedCapacity
          5. a viewed workspace is PPU                              Ppu
          6. a viewed workspace is on trial capacity                Trial
          7. a viewed workspace's capacity qualifies by SKU but
             is not in an Active state                              InactiveCapacity
          8. a viewed workspace is not on F64+/Premium capacity     NotOnCapacity
         -- the semantic-model pass, run ONLY once rules 1-8 have left no blocker --
          9. a viewed dataset's workspace is PPU                    DatasetPpu
         10. a viewed dataset's workspace is on trial capacity      DatasetTrial
         11. a viewed dataset's workspace's capacity qualifies by
             SKU but is not in an Active state                     DatasetInactiveCapacity
         12. a viewed dataset's workspace is not on F64+/Premium
             capacity                                              DatasetNotOnCapacity
         13. a viewed dataset is absent from the dataset map (or its
             map value is blank -- the ambiguous marker), or its
             workspace is absent from the workspace map or has an
             unresolved capacity, or the profile has
             ViewerOpsWithoutDataset > 0                           evidence gap: does NOT
                                                                   block; SemanticModel-
                                                                   Confirmed=$false and
                                                                   UnresolvedDatasetCount
                                                                   counts it

        Rules 3 and 4 sit ahead of 5-8 on purpose: an id or a capacity we cannot resolve is
        an evidence gap, and naming a different workspace's flag as the cause would
        misdescribe why the answer is no. Rule 7 sits ahead of 8 for the same reason in
        miniature -- an F64 that is merely suspended is a different customer conversation
        from a workspace that was never on qualifying capacity at all.

        The model pass sits AFTER rules 1-8, and runs only when they left no blocker (a covered
        Premium Per User workspace is not one, see -CoveredPpuWorkspaceIds), for two reasons.
        A workspace-level cause is the cause the reader can act on first:
        the report itself is somewhere a free viewer cannot open it, so where its model sits
        is moot until that changes. And the model check is an ADDITIONAL absence claim
        layered on top of a qualifying report -- Learn (end-user-license,
        service-share-dashboards) requires BOTH the report and its semantic model on
        F64+/P capacity for a free viewer, so a qualifying report only becomes a confirmed
        free move once every model behind it is confirmed too. Rules 9-12 keep the order of
        5-8 for the same reasons: a PPU model needs a different licence, and a model on an
        F64 that is merely suspended, or on a trial that will lapse, is a different customer
        conversation from a model that was never on qualifying capacity at all -- the card
        names the cause the audit measured, never the shared-capacity one for all three.
        The direction of every unknown in the pass is
        fixed: unknown never CONFIRMS and unknown never BLOCKS. A model the map cannot place
        leaves SemanticModelConfirmed false (Medium stays Medium on the card) but is not
        evidence that the seat is in use, so it never turns CanUseFree off. Without a
        -DatasetMap the five pre-PR-C keys are byte-identical to before, plus
        SemanticModelConfirmed=$false. SemanticModelConfirmed also requires at least one
        viewed dataset: a profile that reached CanUseFree with none (an older profile shape,
        or a viewer whose every view was a dashboard -- the latter is already unconfirmed via
        ViewerOpsWithoutDataset) must not read as confirmed on zero models; that is the
        fail-closed default.

        Capacity is read from the MAP only, never from an event's own CapacityId -- that
        field is null for app-distributed views, so trusting it would silently downgrade a
        blocked viewer into an unknown one.

        The map's Type/IsShared pair is deliberately NOT read here. This question is "can the
        licence be released", and a view in a personal workspace blocks that just as firmly as
        one in a shared workspace on the wrong capacity -- rules 3-8 already answer it
        correctly for every workspace type. Type only matters to the opposite question, "does
        this account consume SHARED content it is not licensed for", which is what
        Get-PbiSharedConsumptionFacts answers.
    #>
    [CmdletBinding()]
    param(
        # Named -UserProfile, never -Profile: $PROFILE is a PowerShell automatic variable, so
        # a parameter of that name shadows it for the whole function body and any read of the
        # real $PROFILE there would silently get this hashtable instead.
        [AllowNull()]
        [hashtable]$UserProfile,

        [AllowNull()]
        [hashtable]$WorkspaceMap,

        # datasetId -> workspaceId (the collector's DatasetMap). Optional: an absent map
        # makes every viewed dataset an evidence gap, which is the direction that neither
        # confirms nor blocks.
        [AllowNull()]
        [hashtable]$DatasetMap,

        # Premium Per User workspace ids another assessment on the same account already
        # covers (176 passes the ids the Premium Per User access review stamped, and only
        # while that card is present). Such a workspace raises neither the Ppu nor the
        # DatasetPpu blocker, so the next blocker in precedence is the one reported. It never
        # QUALIFIES either: see CoveredPpuWorkspaceCount.
        [AllowNull()]
        [string[]]$CoveredPpuWorkspaceIds
    )

    $result = @{
        CanUseFree               = $false
        Blocker                  = ''
        BlockerCode              = ''
        QualifyingWorkspaceCount = 0
        BlockedWorkspaceCount    = 0
        SemanticModelConfirmed   = $false
        UnresolvedDatasetCount   = 0
        CoveredPpuWorkspaceCount = 0
    }

    $coveredPpu = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($rawCovered in @($CoveredPpuWorkspaceIds)) {
        $coveredKey = "$rawCovered".Trim()
        if (-not [string]::IsNullOrWhiteSpace($coveredKey)) { [void]$coveredPpu.Add($coveredKey) }
    }
    # Distinct covered Premium Per User workspaces met on either pass (a workspace can be
    # both viewed directly and host a viewed model).
    $coveredSeen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

    $role = ''
    if ($null -ne $UserProfile -and $UserProfile.ContainsKey('Role') -and $null -ne $UserProfile['Role']) { $role = "$($UserProfile['Role'])" }
    if ($role -ne 'Viewer') {
        $result.Blocker = 'not a viewer'
        $result.BlockerCode = 'NotViewer'
        return $result
    }

    $viewedIds = @()
    if ($null -ne $UserProfile -and $UserProfile.ContainsKey('ViewedWorkspaceIds') -and $null -ne $UserProfile['ViewedWorkspaceIds']) {
        $viewedIds = @($UserProfile['ViewedWorkspaceIds']) | Where-Object { -not [string]::IsNullOrWhiteSpace("$_") }
        $viewedIds = @($viewedIds)
    }
    if ($viewedIds.Count -eq 0) {
        $result.Blocker = 'the activity log did not record which workspace the viewed content came from, so its capacity could not be checked'
        $result.BlockerCode = 'NoWorkspaceId'
        return $result
    }

    $map = $WorkspaceMap
    if ($null -eq $map) { $map = @{} }

    # One slot per blocker CLASS, filled by the first workspace of that class. The ordered
    # walk at the bottom is what implements the documented precedence.
    $unknownBlocker = ''
    $unresolvedBlocker = ''
    $ppuBlocker = ''
    $trialBlocker = ''
    $inactiveBlocker = ''
    $capacityBlocker = ''

    foreach ($id in $viewedIds) {
        $key = "$id".Trim()
        if (-not $map.ContainsKey($key)) {
            $result.BlockedWorkspaceCount++
            if ([string]::IsNullOrEmpty($unknownBlocker)) { $unknownBlocker = "a viewed workspace (id $key) is not in the tenant's workspace inventory, so its capacity could not be confirmed" }
            continue
        }

        $entry = $map[$key]
        $name = "$(Get-PbiMapEntryValue -Entry $entry -Name 'Name' -Default '')".Trim()
        if ([string]::IsNullOrWhiteSpace($name)) { $name = $key }

        $isPpu = [bool](Get-PbiMapEntryValue -Entry $entry -Name 'IsPpu' -Default $false)
        $isTrial = [bool](Get-PbiMapEntryValue -Entry $entry -Name 'IsTrial' -Default $false)
        $isUnresolved = [bool](Get-PbiMapEntryValue -Entry $entry -Name 'IsUnresolvedCapacity' -Default $false)
        $allowsFree = [bool](Get-PbiMapEntryValue -Entry $entry -Name 'AllowsFreeViewers' -Default $false)

        if ($isUnresolved) {
            $result.BlockedWorkspaceCount++
            if ([string]::IsNullOrEmpty($unresolvedBlocker)) { $unresolvedBlocker = "workspace $name is on a capacity the admin API did not return, so it could not be confirmed as F64+/Premium capacity" }
            continue
        }
        if ($isPpu) {
            $result.BlockedWorkspaceCount++
            if ($coveredPpu.Contains($key)) { [void]$coveredSeen.Add($key); continue }
            if ([string]::IsNullOrEmpty($ppuBlocker)) { $ppuBlocker = "workspace $name is a Premium Per User workspace, which requires a PPU license for every viewer" }
            continue
        }
        if ($isTrial) {
            $result.BlockedWorkspaceCount++
            if ([string]::IsNullOrEmpty($trialBlocker)) { $trialBlocker = "workspace $name is on trial capacity, which lapses to Pro when the trial ends" }
            continue
        }
        if (-not $allowsFree) {
            $result.BlockedWorkspaceCount++
            # A capacity whose SKU DOES qualify but whose state is not Active is its own
            # cause, derived from the map's own Sku/CapacityState fields rather than from a
            # second boolean the collector would have to keep in step. A BLANK state is
            # deliberately NOT inactive: the collector treats an unreported state as Active,
            # and this read has to agree with it or the two would contradict each other.
            $capSku = "$(Get-PbiMapEntryValue -Entry $entry -Name 'Sku' -Default '')".Trim()
            $capState = "$(Get-PbiMapEntryValue -Entry $entry -Name 'CapacityState' -Default '')".Trim()
            $stateInactive = (-not [string]::IsNullOrWhiteSpace($capState)) -and ($capState -ine 'Active')
            if ($stateInactive -and (Test-PbiCapacityAllowsFreeViewers -Sku $capSku)) {
                if ([string]::IsNullOrEmpty($inactiveBlocker)) { $inactiveBlocker = "workspace $name is on a capacity that is not active" }
            }
            elseif ([string]::IsNullOrEmpty($capacityBlocker)) {
                $capacityBlocker = "workspace $name is not on F64+/Premium capacity"
            }
            continue
        }

        $result.QualifyingWorkspaceCount++
    }

    foreach ($pair in @(
            @('UnknownWorkspace',   $unknownBlocker),
            @('UnresolvedCapacity', $unresolvedBlocker),
            @('Ppu',                $ppuBlocker),
            @('Trial',              $trialBlocker),
            @('InactiveCapacity',   $inactiveBlocker),
            @('NotOnCapacity',      $capacityBlocker))) {
        if (-not [string]::IsNullOrEmpty($pair[1])) {
            $result.BlockerCode = $pair[0]
            $result.Blocker = $pair[1]
            return $result
        }
    }

    # A covered Premium Per User workspace is still a workspace Free cannot open, so the
    # free verdict stays off for the rest of the function whatever the model pass finds.
    $result.CanUseFree = ($coveredSeen.Count -eq 0)

    # -- semantic-model pass (rules 9-13) -- reached ONLY once rules 1-8 left no blocker.
    # With a covered Premium Per User workspace CanUseFree is already $false here, and the
    # pass still runs so that a model blocker of another class is reported. It can turn the
    # free verdict off and never on, and the two workspace counts stay as rules 1-8 computed
    # them. Every unknown below is an evidence gap: it neither confirms nor blocks.
    $datasetIds = @()
    if ($null -ne $UserProfile -and $UserProfile.ContainsKey('ViewedDatasetIds') -and $null -ne $UserProfile['ViewedDatasetIds']) {
        $datasetIds = @($UserProfile['ViewedDatasetIds']) | Where-Object { -not [string]::IsNullOrWhiteSpace("$_") }
        $datasetIds = @($datasetIds)
    }
    # Property-guarded, TryParse-safe, non-negative: an older profile shape reads 0.
    $withoutDs = Get-PbiProfileCount -UserProfile $UserProfile -Name 'ViewerOpsWithoutDataset'
    $dsMap = $DatasetMap
    if ($null -eq $dsMap) { $dsMap = @{} }

    # One slot per blocker CLASS, first model of that class wins, the same shape as the
    # workspace-level walk above; the ordered walk at the bottom implements rules 9-12.
    $dsUnresolved = 0
    $dsPpuBlocker = ''
    $dsTrialBlocker = ''
    $dsInactiveBlocker = ''
    $dsCapBlocker = ''
    foreach ($ds in $datasetIds) {
        $dsKey = "$ds".Trim()
        if (-not $dsMap.ContainsKey($dsKey)) { $dsUnresolved++; continue }
        # A blank value is the collector's AMBIGUOUS marker (the same id listed under two
        # workspaces); a workspace the map does not know is the same evidence gap.
        $dsWsId = "$($dsMap[$dsKey])".Trim()
        if ([string]::IsNullOrWhiteSpace($dsWsId) -or -not $map.ContainsKey($dsWsId)) { $dsUnresolved++; continue }

        $dsEntry = $map[$dsWsId]
        $dsName = "$(Get-PbiMapEntryValue -Entry $dsEntry -Name 'Name' -Default '')".Trim()
        if ([string]::IsNullOrWhiteSpace($dsName)) { $dsName = $dsWsId }
        $dsIsPpu = [bool](Get-PbiMapEntryValue -Entry $dsEntry -Name 'IsPpu' -Default $false)
        $dsIsTrial = [bool](Get-PbiMapEntryValue -Entry $dsEntry -Name 'IsTrial' -Default $false)
        $dsIsUnresolved = [bool](Get-PbiMapEntryValue -Entry $dsEntry -Name 'IsUnresolvedCapacity' -Default $false)
        $dsAllowsFree = [bool](Get-PbiMapEntryValue -Entry $dsEntry -Name 'AllowsFreeViewers' -Default $false)

        if ($dsIsUnresolved) { $dsUnresolved++; continue }
        # The decision order is the workspace-level rules 5-8 verbatim: PPU, then trial, then
        # a qualifying SKU whose state is not Active, and only then the shared /
        # never-on-qualifying-capacity case. The collector folds trial and state into
        # AllowsFreeViewers, so that boolean alone cannot tell the three apart -- and a card
        # that names a cause must name the one the audit measured. IsTrial is read ahead of
        # the boolean so a hand-shaped entry can never confirm a model on a trial either.
        if ($dsIsPpu) {
            if ($coveredPpu.Contains($dsWsId)) { [void]$coveredSeen.Add($dsWsId); continue }
            if ([string]::IsNullOrEmpty($dsPpuBlocker)) { $dsPpuBlocker = "the data model behind a viewed report sits in workspace $dsName, which is a Premium Per User workspace" }
            continue
        }
        if ($dsIsTrial) {
            if ([string]::IsNullOrEmpty($dsTrialBlocker)) { $dsTrialBlocker = "the data model behind a viewed report sits in workspace $dsName, which is on trial capacity, which lapses to Pro when the trial ends" }
            continue
        }
        if (-not $dsAllowsFree) {
            # A BLANK state is deliberately NOT inactive, exactly as at the workspace level:
            # the collector treats an unreported state as Active, and this read agrees with it.
            $dsCapSku = "$(Get-PbiMapEntryValue -Entry $dsEntry -Name 'Sku' -Default '')".Trim()
            $dsCapState = "$(Get-PbiMapEntryValue -Entry $dsEntry -Name 'CapacityState' -Default '')".Trim()
            $dsStateInactive = (-not [string]::IsNullOrWhiteSpace($dsCapState)) -and ($dsCapState -ine 'Active')
            if ($dsStateInactive -and (Test-PbiCapacityAllowsFreeViewers -Sku $dsCapSku)) {
                if ([string]::IsNullOrEmpty($dsInactiveBlocker)) { $dsInactiveBlocker = "the data model behind a viewed report sits in workspace $dsName, which is on a capacity that is not active" }
            }
            elseif ([string]::IsNullOrEmpty($dsCapBlocker)) {
                $dsCapBlocker = "the data model behind a viewed report sits in workspace $dsName, which is not on F64+/Premium capacity"
            }
        }
    }

    foreach ($pair in @(
            @('DatasetPpu',              $dsPpuBlocker),
            @('DatasetTrial',            $dsTrialBlocker),
            @('DatasetInactiveCapacity', $dsInactiveBlocker),
            @('DatasetNotOnCapacity',    $dsCapBlocker))) {
        if (-not [string]::IsNullOrEmpty($pair[1])) {
            $result.CanUseFree = $false
            $result.BlockerCode = $pair[0]
            $result.Blocker = $pair[1]
            return $result
        }
    }

    $result.UnresolvedDatasetCount = $dsUnresolved + $withoutDs
    # Nothing but covered Premium Per User content stands in the way. That is NOT a free
    # verdict: the seat stays, and the caller leaves the statement to the card that covers
    # it. Fixed here rather than in the caller, so no caller can release the licence by
    # forgetting to look.
    if ($coveredSeen.Count -gt 0) {
        $result.CanUseFree = $false
        $result.BlockerCode = 'PpuCovered'
        $result.Blocker = 'the viewed Premium Per User content is covered by the Premium Per User access review'
        $result.CoveredPpuWorkspaceCount = $coveredSeen.Count
        return $result
    }
    # The Count -gt 0 term is the fail-closed default: zero viewed datasets is not "every
    # model confirmed" (see the docstring).
    $result.SemanticModelConfirmed = ($result.UnresolvedDatasetCount -eq 0 -and $datasetIds.Count -gt 0)
    return $result
}

function Get-PbiSharedConsumptionFacts {
    <#
    .SYNOPSIS
        Counts the workspaces an account touched that carry shared content a free licence
        cannot legitimately consume.
    .DESCRIPTION
        Takes a profile from ConvertTo-PbiUserProfile (ViewerWorkspaceIds and
        AuthorWorkspaceIds) and a workspace map from Get-PbiData, and returns:

            SharedWorkspaceCount       workspaces that need a paid licence to consume
            SharedWorkspaceNames       up to 3 of their names, sorted ordinal-ignore-case,
                                       an id standing in for a blank name
            UnmappedWorkspaceCount     ids the workspace inventory could not answer for
            PersonalWorkspaceCount     personal / admin workspaces (never shared content)
            FreeCapacityWorkspaceCount VIEWER workspaces excluded because Free suffices
            ConsumptionEventCount      successful viewer + author events for this account
            HasViewerConsumption       a VIEWED workspace landed in the Shared bucket
            HasAuthorConsumption       an AUTHORED workspace landed in the Shared bucket
            HasPpuConsumption          a counted Premium Per User workspace carries a
                                       CONFIRMED consumption event
            UnconfirmedPpuWorkspaceCount
                                       counted Premium Per User workspaces with no confirmed
                                       consumption event
            AuthorOnFreeCapacityCount  counted workspaces the AUTHOR rule alone admitted

        The four counts partition the CONSUMPTION set -- ViewerWorkspaceIds UNION
        AuthorWorkspaceIds, de-duplicated case-insensitively -- exactly: every id lands in
        exactly one of them, so they always sum to the number of workspaces the account
        viewed or authored in.

        It is that union, and NOT AllWorkspaceIds, because this helper's answer is an
        accusation. AllWorkspaceIds carries the workspace of every operation class, workspace
        administration and unrecognised ops included, and neither is evidence that shared
        content was consumed. Counting them let a single admin event in a shared workspace
        stand up a licensing breach, and let the event figure printed beside it (which is now
        ConsumptionEventCount, never the profile's whole EventCount) describe activity that
        was never consumption. Failed attempts are already absent from both sets and from the
        counters -- ConvertTo-PbiUserProfile drops them at the row.

        HasViewerConsumption and HasAuthorConsumption are about the SHARED bucket only, not
        about the sets: an account that authors in its personal workspace and views shared
        content is a viewer as far as this finding is concerned, and the card must not tell it
        that authoring needs a licence on any capacity. Both can be true at once.

        There are TWO admission rules, evaluated separately, because Microsoft's free rights
        are VIEW rights only.

          VIEWER rule -- id IS in the map, IsShared, NOT AllowsFreeViewers, NOT
          IsUnresolvedCapacity. This is the Free-viewer rule (Learn: end-user-license,
          service-features-license-type, premium-per-user FAQ): a Free user may view shared
          content only in a Premium P or Fabric F64+ capacity workspace, and PPU content
          requires PPU from EVERY consumer. A PPU workspace therefore DOES count -- it is
          not free-viewable by anyone, which is the whole point of the licence.

          AUTHOR rule -- id IS in the map, IsShared, NOT IsUnresolvedCapacity.
          AllowsFreeViewers is IGNORED here, deliberately. Learn's
          service-features-license-type table gives Fabric (Free) no create, publish, share
          or edit right in a shared workspace on ANY capacity: F64+ and Premium P buy free
          CONSUMPTION for the readers, never authoring for the writer. So an unlicensed
          account publishing into an F64 workspace is a real gap, and before this split it
          was silently compliant.

        AuthorOnFreeCapacityCount is exactly that population -- counted workspaces the
        author rule alone admitted, i.e. AllowsFreeViewers workspaces this account authored
        in. It lets the caller say "already on capacity" instead of offering a move to
        capacity that has already happened. FreeCapacityWorkspaceCount keeps its old
        meaning, now stated precisely: VIEWER workspaces excluded because Free suffices. A
        workspace the account authored in never lands there.

        HasPpuConsumption is $true when ANY counted workspace (viewer or author) carries
        IsPpu AND is in the profile's ConfirmedWorkspaceIds. PPU content needs PPU from every
        consumer, so a caller must not prescribe Pro for it -- pricing Pro there both
        understates the cost and names the wrong licence.

        The confirmation term is what keeps an unreadable status from standing up the
        dearest charge this feature books. The counts above follow the reducer's counting
        rule, under which a row whose IsSuccess is present but null, blank or malformed is
        still activity. That row is not AFFIRMATIVE evidence, so a PPU workspace reached only
        through such rows is still counted in SharedWorkspaceCount and still named, but it
        lands in UnconfirmedPpuWorkspaceCount and leaves HasPpuConsumption alone. It is a
        POSITIVE test: a profile with no ConfirmedWorkspaceIds key confirms nothing, so a
        hand-shaped profile cannot claim a PPU requirement by omission.

        The four counts still partition the consumption set exactly, and the partition is
        what makes that possible: a shared, resolved workspace with AllowsFreeViewers goes to
        Shared when the account AUTHORED in it and to FreeCapacity when it only viewed, so no
        id can land in two buckets.

        Every term that is not simply true fails in the SAME direction: away from the
        accusation. An id absent from the map and an id on a capacity the admin API never
        returned are both evidence GAPS, so they go to Unmapped and the caller may not
        accuse on them (274's lesson: an accusing gate whose unknown state reads as "guilty"
        convicts on missing data). A personal or admin workspace is not a licensing question
        at all. Only a shared workspace whose capacity was RESOLVED carries a positive fact
        about a licence gap -- for a viewer, when the capacity does not qualify; for an
        author, whatever the capacity is, because no capacity grants a free account the right
        to write.

        Pure and side-effect free: no network, no logging, no module state. A null or
        profile-less input returns the all-zero shape rather than throwing, because it is
        called per user from a scenario Evaluate block, where a throw is swallowed and the
        whole assessment silently disappears.
    #>
    [CmdletBinding()]
    param(
        # -UserProfile, never -Profile: $PROFILE is a PowerShell automatic variable (see
        # Resolve-PbiViewerEligibility's own note).
        [AllowNull()]
        [hashtable]$UserProfile,

        [AllowNull()]
        [hashtable]$WorkspaceMap
    )

    $result = @{
        SharedWorkspaceCount       = 0
        SharedWorkspaceNames       = [string[]]@()
        UnmappedWorkspaceCount     = 0
        PersonalWorkspaceCount     = 0
        FreeCapacityWorkspaceCount = 0
        ConsumptionEventCount      = 0
        HasViewerConsumption       = $false
        HasAuthorConsumption       = $false
        HasPpuConsumption          = $false
        UnconfirmedPpuWorkspaceCount = 0
        AuthorOnFreeCapacityCount  = 0
    }

    if ($null -eq $UserProfile) { return $result }

    # Set BEFORE the id checks below, so an account with consumption events but no readable
    # workspace id still reports the count it really had rather than a fabricated zero.
    $result.ConsumptionEventCount = (Get-PbiProfileCount -UserProfile $UserProfile -Name 'ViewerEventCount') +
                                    (Get-PbiProfileCount -UserProfile $UserProfile -Name 'AuthorEventCount')

    # The consumption set: viewer ids UNION author ids, de-duplicated on the TRIMMED id
    # case-insensitively. The de-duplication is load-bearing, not tidiness -- a workspace this
    # account both viewed and authored in is ONE workspace, and counting it twice would break
    # the partition invariant the card's "N workspaces" figure rests on.
    $consumption = [System.Collections.Generic.Dictionary[string, hashtable]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($pair in @(@{ Key = 'ViewerWorkspaceIds'; Flag = 'Viewer' }, @{ Key = 'AuthorWorkspaceIds'; Flag = 'Author' })) {
        if (-not $UserProfile.ContainsKey($pair.Key) -or $null -eq $UserProfile[$pair.Key]) { continue }
        foreach ($raw in @($UserProfile[$pair.Key])) {
            $key = "$raw".Trim()
            if ([string]::IsNullOrWhiteSpace($key)) { continue }
            if (-not $consumption.ContainsKey($key)) { $consumption[$key] = @{ Viewer = $false; Author = $false } }
            $consumption[$key][$pair.Flag] = $true
        }
    }
    if ($consumption.Count -eq 0) { return $result }

    # Affirmative evidence, read once. Trimmed and case-insensitive like the consumption
    # keys it is compared with. An absent or null key leaves the set empty.
    $confirmed = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if ($UserProfile.ContainsKey('ConfirmedWorkspaceIds') -and $null -ne $UserProfile['ConfirmedWorkspaceIds']) {
        foreach ($raw in @($UserProfile['ConfirmedWorkspaceIds'])) {
            $confirmedKey = "$raw".Trim()
            if (-not [string]::IsNullOrWhiteSpace($confirmedKey)) { [void]$confirmed.Add($confirmedKey) }
        }
    }

    $map = $WorkspaceMap
    if ($null -eq $map) { $map = @{} }

    $names = [System.Collections.Generic.List[string]]::new()
    foreach ($key in @($consumption.Keys)) {
        $origin = $consumption[$key]
        if (-not $map.ContainsKey($key)) { $result.UnmappedWorkspaceCount++; continue }

        $entry = $map[$key]
        # Unresolved is tested FIRST and lands in Unmapped: it is the same class of ignorance
        # as an id the inventory never listed, and the two must not report differently.
        if ([bool](Get-PbiMapEntryValue -Entry $entry -Name 'IsUnresolvedCapacity' -Default $false)) {
            $result.UnmappedWorkspaceCount++
            continue
        }
        if (-not [bool](Get-PbiMapEntryValue -Entry $entry -Name 'IsShared' -Default $false)) {
            $result.PersonalWorkspaceCount++
            continue
        }

        # The two rules, evaluated SEPARATELY (see .DESCRIPTION). Free capacity buys free
        # CONSUMPTION for readers and nothing at all for writers, so AllowsFreeViewers is a
        # term of the viewer rule only.
        $allowsFree = [bool](Get-PbiMapEntryValue -Entry $entry -Name 'AllowsFreeViewers' -Default $false)
        $viewerOwed = $origin.Viewer -and (-not $allowsFree)
        $authorOwed = [bool]$origin.Author
        if (-not ($viewerOwed -or $authorOwed)) {
            # Reached only by a viewer-only touch of a free-viewable workspace, which is
            # exactly what this counter has always meant.
            $result.FreeCapacityWorkspaceCount++
            continue
        }

        $result.SharedWorkspaceCount++
        # Set only HERE, past every fail-open term above: the flags say which CLASS of
        # consumption reached the accusation, so a viewed personal workspace or a viewed
        # F64 workspace must never raise one.
        if ($viewerOwed) { $result.HasViewerConsumption = $true }
        if ($authorOwed) { $result.HasAuthorConsumption = $true }
        # PPU is read from the map, never inferred from AllowsFreeViewers: the collector sets
        # both, and a PPU workspace is free-viewable by nobody.
        # A PPU requirement is raised only on a CONFIRMED consumption event there; a
        # workspace reached only through rows of unreadable status is counted apart.
        if ([bool](Get-PbiMapEntryValue -Entry $entry -Name 'IsPpu' -Default $false)) {
            if ($confirmed.Contains($key)) { $result.HasPpuConsumption = $true }
            else { $result.UnconfirmedPpuWorkspaceCount++ }
        }
        # Admitted by the author rule ALONE: the viewer rule refused it because Free covers
        # viewing there. The caller uses this to avoid offering a move to capacity that has
        # already happened.
        if ($authorOwed -and $allowsFree) { $result.AuthorOnFreeCapacityCount++ }
        $name = "$(Get-PbiMapEntryValue -Entry $entry -Name 'Name' -Default '')".Trim()
        if ([string]::IsNullOrWhiteSpace($name)) { $name = $key }
        [void]$names.Add($name)
    }

    if ($names.Count -gt 0) {
        # Sorted through StringComparer, not Sort-Object: Sort-Object compares strings by the
        # current culture, so the three names a card prints would depend on the operator's
        # locale. Ordinal-ignore-case is stable across every host.
        $names.Sort([StringComparer]::OrdinalIgnoreCase)
        $result.SharedWorkspaceNames = [string[]]@($names | Select-Object -First 3)
    }

    return $result
}

function Get-PbiPpuAccessEvidence {
    <#
    .SYNOPSIS
        The CONFIRMED Premium Per User content an account consumed: the one predicate behind
        the Premium Per User access review and the 176 stand-down that goes with it.
    .DESCRIPTION
        Two independent routes, each needing its own confirmed event:

          direct  a workspace in the profile's ConfirmedWorkspaceIds that is also in its
                  viewer or author set, and that the inventory resolves as a shared
                  Premium Per User workspace.
          model   a semantic model in the profile's ConfirmedViewedDatasetIds whose host
                  workspace (DatasetMap, then WorkspaceMap) resolves as Premium Per User.
                  The report itself may sit anywhere, F64+ capacity included.

        Every unknown stays out: a missing map, an id the inventory does not list, an
        unresolved capacity, an ambiguous model placement (a blank DatasetMap value) and a
        profile without the confirmed keys all establish nothing. The model route is never
        derived from the workspace sets, from ViewedDatasetIds, from a role or from a count:
        ViewedDatasetIds keeps every model behind a row that was not positively failed, and
        such a row confirms nothing.

        WorkspaceIds is the union of both routes, de-duplicated; a workspace reached both
        ways is one workspace. Names are ordinal-sorted, at most three per route.
    .OUTPUTS
        Hashtable: HasEvidence, HasDirect, HasModel, DirectWorkspaceIds, ModelWorkspaceIds,
        WorkspaceIds, DirectWorkspaceNames, ModelWorkspaceNames, DirectWorkspaceCount,
        ModelWorkspaceCount.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()]
        [hashtable]$UserProfile,

        [AllowNull()]
        [hashtable]$WorkspaceMap,

        [AllowNull()]
        [hashtable]$DatasetMap
    )

    $result = @{
        HasEvidence          = $false
        HasDirect            = $false
        HasModel             = $false
        DirectWorkspaceIds   = [string[]]@()
        ModelWorkspaceIds    = [string[]]@()
        WorkspaceIds         = [string[]]@()
        DirectWorkspaceNames = [string[]]@()
        ModelWorkspaceNames  = [string[]]@()
        DirectWorkspaceCount = 0
        ModelWorkspaceCount  = 0
    }
    if ($null -eq $UserProfile -or $null -eq $WorkspaceMap) { return $result }

    # Local on purpose: the three sets are read the same guarded way, and a profile shape
    # without a key reads as an empty set.
    $readSet = {
        param($Name)
        $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        if ($UserProfile.ContainsKey($Name) -and $null -ne $UserProfile[$Name]) {
            foreach ($raw in @($UserProfile[$Name])) {
                $trimmed = "$raw".Trim()
                if (-not [string]::IsNullOrWhiteSpace($trimmed)) { [void]$set.Add($trimmed) }
            }
        }
        return ,$set
    }
    $confirmedWs = & $readSet 'ConfirmedWorkspaceIds'
    $consumedWs = & $readSet 'ViewerWorkspaceIds'
    # Assigned first: $readSet hands its set over whole, and @() around the call would hold that set as ONE element.
    $authorWs = & $readSet 'AuthorWorkspaceIds'
    foreach ($authorId in $authorWs) { [void]$consumedWs.Add($authorId) }
    $confirmedDs = & $readSet 'ConfirmedViewedDatasetIds'

    # $true only for an entry the inventory positively resolves as Premium Per User.
    $isPpuHost = {
        param($Entry)
        if ($null -eq $Entry) { return $false }
        if ([bool](Get-PbiMapEntryValue -Entry $Entry -Name 'IsUnresolvedCapacity' -Default $false)) { return $false }
        return [bool](Get-PbiMapEntryValue -Entry $Entry -Name 'IsPpu' -Default $false)
    }
    $nameOf = {
        param($Entry, $Id)
        $n = "$(Get-PbiMapEntryValue -Entry $Entry -Name 'Name' -Default '')".Trim()
        if ([string]::IsNullOrWhiteSpace($n)) { $n = $Id }
        return $n
    }

    $direct = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($wsId in @($confirmedWs)) {
        if (-not $consumedWs.Contains($wsId)) { continue }
        if (-not $WorkspaceMap.ContainsKey($wsId)) { continue }
        $wsEntry = $WorkspaceMap[$wsId]
        if (-not (& $isPpuHost $wsEntry)) { continue }
        # The shared-workspace term is Get-PbiSharedConsumptionFacts' own, so the direct
        # route here and the Premium Per User flag there cannot disagree about a workspace.
        if (-not [bool](Get-PbiMapEntryValue -Entry $wsEntry -Name 'IsShared' -Default $false)) { continue }
        $direct[$wsId] = (& $nameOf $wsEntry $wsId)
    }

    $model = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
    if ($null -ne $DatasetMap) {
        foreach ($dsId in @($confirmedDs)) {
            if (-not $DatasetMap.ContainsKey($dsId)) { continue }
            $hostId = "$($DatasetMap[$dsId])".Trim()
            if ([string]::IsNullOrWhiteSpace($hostId) -or -not $WorkspaceMap.ContainsKey($hostId)) { continue }
            $hostEntry = $WorkspaceMap[$hostId]
            if (-not (& $isPpuHost $hostEntry)) { continue }
            $model[$hostId] = (& $nameOf $hostEntry $hostId)
        }
    }

    $all = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($k in @($direct.Keys)) { [void]$all.Add($k) }
    foreach ($k in @($model.Keys)) { [void]$all.Add($k) }

    $sortNames = {
        param($Dictionary)
        $list = [System.Collections.Generic.List[string]]::new()
        foreach ($v in @($Dictionary.Values)) { [void]$list.Add($v) }
        $list.Sort([StringComparer]::OrdinalIgnoreCase)
        return ,[string[]]@($list | Select-Object -First 3)
    }
    $sortIds = {
        param($Ids)
        $list = [System.Collections.Generic.List[string]]::new()
        foreach ($v in @($Ids)) { [void]$list.Add($v) }
        $list.Sort([StringComparer]::OrdinalIgnoreCase)
        return ,[string[]]@($list)
    }

    $result.DirectWorkspaceIds = & $sortIds $direct.Keys
    $result.ModelWorkspaceIds = & $sortIds $model.Keys
    $result.WorkspaceIds = & $sortIds $all
    $result.DirectWorkspaceNames = & $sortNames $direct
    $result.ModelWorkspaceNames = & $sortNames $model
    $result.DirectWorkspaceCount = $direct.Count
    $result.ModelWorkspaceCount = $model.Count
    $result.HasDirect = $direct.Count -gt 0
    $result.HasModel = $model.Count -gt 0
    $result.HasEvidence = $result.HasDirect -or $result.HasModel
    return $result
}

# ---------------------------------------------------------------------------------------
# Task 2: the network layer -- token acquisition, admin/capacities, admin/groups,
# admin/activityevents paging, and the soft-fail contract.
#
# Shape is deliberately Get-PstnData's (PstnCollection.psm1): the window is computed before
# any network call so the reported window survives a failure, progress is re-enabled for
# this function's scope only and -Completed on every exit path, the whole body sits in one
# try/catch that returns the FULL result hashtable with ...Loaded=$false, and every
# $SkippedWarnings write is guarded with `if ($null -ne $SkippedWarnings)` (the bare
# truthiness form drops the FIRST entry, because an empty List coerces to $false).
#
# Why a hand-rolled RS256 client assertion instead of MSAL: the MSAL assembly that ships
# with Microsoft.Graph.Authentication 2.36.1 loads, but its dependency
# Microsoft.IdentityModel.Abstractions 8.14.0.0 is absent from this process, so the
# confidential-client builder throws. Measured 2026-09-01 -- do not retry it.
#
# Why not Invoke-MgGraphRequest / Invoke-GraphWithRetry: both carry a Microsoft Graph
# token. The Power BI admin REST surface is a different audience
# (https://analysis.windows.net/powerbi/api/.default) and rejects a Graph token outright.
#
# A service principal receives HTTP 401 on every /admin/ route until the Fabric tenant
# setting "Service principals can access read-only admin APIs" is enabled for a security
# group containing it. That is a tenant CONFIGURATION STATE, not a bug in this collector,
# so 401/403 soft-fails with an actionable message rather than failing the audit.
# ---------------------------------------------------------------------------------------

# Documented rate limits (Learn, 2026-09-01): activityevents 200 requests/hour;
# admin/capacities 200/hour; admin/groups 50/hour and 15/minute. The retry ladder below
# honours Retry-After first and only falls back to exponential backoff.
$script:PbiTokenScope = 'https://analysis.windows.net/powerbi/api/.default'
$script:PbiApiRoot = 'https://api.powerbi.com/v1.0/myorg/admin'
$script:PbiGroupsPageSize = 5000      # $top is MANDATORY on admin/groups and caps at 5000
$script:PbiMaxGroupPages = 40         # backstop: 200k workspaces is far past any real tenant
$script:PbiTokenCache = $null

function ConvertTo-PbiBase64Url {
    <#
    .SYNOPSIS
        Base64url encoding (RFC 7515) of a byte array, for JWT header/payload/signature.
    .DESCRIPTION
        Standard base64 with the two URL-unsafe characters swapped and the padding removed.
        Entra rejects an assertion whose segments carry '+', '/' or '=' padding.
    #>
    param([Parameter(Mandatory)][byte[]]$Bytes)
    return [Convert]::ToBase64String($Bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

function New-PbiClientAssertion {
    <#
    .SYNOPSIS
        Builds the RS256-signed JWT client assertion that authenticates the LOA certificate
        to the Entra token endpoint for the Power BI API audience.
    .DESCRIPTION
        Header carries x5t -- the base64url of the certificate's SHA-1 thumbprint bytes --
        which is how Entra selects which registered credential to verify the signature
        against. Claims follow the client-credentials-with-certificate contract: aud is the
        TOKEN ENDPOINT (not the resource), iss and sub are both the application id, jti is a
        fresh guid so the assertion cannot be replayed, and the nbf/exp pair gives a short
        11-minute validity (60s of clock skew behind, 600s ahead).

        $Now is injectable so the claim set is deterministic under test.

        The assertion is a bearer credential in its own right: it is never logged, never
        written to the result hashtable, and never included in an error message.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][System.Security.Cryptography.X509Certificates.X509Certificate2]$Certificate,
        [Parameter(Mandatory)][string]$ClientId,
        [Parameter(Mandatory)][string]$TenantId,
        [datetime]$Now = [datetime]::UtcNow
    )

    $rsa = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($Certificate)
    if ($null -eq $rsa) {
        throw "the Power BI client assertion cannot be signed: certificate $($Certificate.Thumbprint) has no accessible RSA private key"
    }

    $nowUtc = $Now.ToUniversalTime()
    $epoch = [datetime]::new(1970, 1, 1, 0, 0, 0, [System.DateTimeKind]::Utc)
    $nbf = [long][math]::Floor(($nowUtc.AddSeconds(-60) - $epoch).TotalSeconds)
    $exp = [long][math]::Floor(($nowUtc.AddSeconds(600) - $epoch).TotalSeconds)

    $header = @{
        alg = 'RS256'
        typ = 'JWT'
        x5t = ConvertTo-PbiBase64Url -Bytes $Certificate.GetCertHash()
    }
    $claims = @{
        aud = "https://login.microsoftonline.com/$TenantId/oauth2/v2.0/token"
        iss = $ClientId
        sub = $ClientId
        jti = [guid]::NewGuid().ToString()
        nbf = $nbf
        exp = $exp
    }

    $headerPart = ConvertTo-PbiBase64Url -Bytes ([System.Text.Encoding]::UTF8.GetBytes(($header | ConvertTo-Json -Compress)))
    $claimsPart = ConvertTo-PbiBase64Url -Bytes ([System.Text.Encoding]::UTF8.GetBytes(($claims | ConvertTo-Json -Compress)))
    $signingInput = "$headerPart.$claimsPart"
    $signature = $rsa.SignData(
        [System.Text.Encoding]::UTF8.GetBytes($signingInput),
        [System.Security.Cryptography.HashAlgorithmName]::SHA256,
        [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)

    return "$signingInput.$(ConvertTo-PbiBase64Url -Bytes $signature)"
}

function Get-PbiSigningCertificate {
    <#
    .SYNOPSIS
        Resolves the LOA authentication certificate from the Windows certificate stores.
    .DESCRIPTION
        CurrentUser\My first (where the LOA setup script installs it for an interactive
        consultant run), then LocalMachine\My (a service-account or scheduled run). Factored
        out of Get-PbiAccessToken purely so the token path can be tested against an
        in-memory certificate without touching a store.

        The thumbprint is normalised to hex characters only: a value copied out of certmgr
        carries spaces and, on some locales, a leading left-to-right mark, and the store
        lookup fails silently on those.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Thumbprint)

    $thumb = ("$Thumbprint" -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
    foreach ($store in @('Cert:\CurrentUser\My', 'Cert:\LocalMachine\My')) {
        $path = Join-Path $store $thumb
        if (Test-Path -LiteralPath $path) { return (Get-Item -LiteralPath $path) }
    }
    throw "certificate $thumb not found in CurrentUser\My or LocalMachine\My"
}

function Clear-PbiTokenCache {
    <#
    .SYNOPSIS
        Drops the cached Power BI access token. Test hook, and a safety valve if a run ever
        needs to force a fresh credential.
    #>
    [CmdletBinding()]
    param()
    $script:PbiTokenCache = $null
}

function Get-PbiAccessToken {
    <#
    .SYNOPSIS
        Acquires (and caches for the run) an app-only access token for the Power BI REST API.
    .DESCRIPTION
        OAuth2 client-credentials against the tenant's v2.0 token endpoint, authenticated by
        the certificate-signed JWT assertion from New-PbiClientAssertion, for the
        https://analysis.windows.net/powerbi/api/.default scope.

        The token is cached per ClientId|TenantId and reused while more than five minutes of
        life remain, so a 28-day activity pull does not re-authenticate on every request. A
        token is a bearer credential: neither it nor the assertion nor the request body is
        ever passed to Write-Log or Write-Host.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ClientId,
        [Parameter(Mandatory)][string]$TenantId,
        [Parameter(Mandatory)][string]$CertificateThumbprint,
        [datetime]$Now = [datetime]::UtcNow
    )

    $nowUtc = $Now.ToUniversalTime()
    $key = "$ClientId|$TenantId"
    $cache = $script:PbiTokenCache
    if ($null -ne $cache -and
        "$($cache.Key)" -eq $key -and
        $null -ne $cache.ExpiresUtc -and
        $cache.ExpiresUtc -gt $nowUtc.AddMinutes(5)) {
        return "$($cache.Token)"
    }

    $cert = Get-PbiSigningCertificate -Thumbprint $CertificateThumbprint
    $assertion = New-PbiClientAssertion -Certificate $cert -ClientId $ClientId -TenantId $TenantId -Now $nowUtc

    $body = @{
        client_id             = $ClientId
        scope                 = $script:PbiTokenScope
        client_assertion_type = 'urn:ietf:params:oauth:client-assertion-type:jwt-bearer'
        client_assertion      = $assertion
        grant_type            = 'client_credentials'
    }
    $resp = Invoke-RestMethod -Method Post `
        -Uri "https://login.microsoftonline.com/$TenantId/oauth2/v2.0/token" `
        -Body $body -ContentType 'application/x-www-form-urlencoded' -ErrorAction Stop

    $token = "$(Get-PbiMapEntryValue -Entry $resp -Name 'access_token' -Default '')"
    if ([string]::IsNullOrWhiteSpace($token)) {
        throw 'the Entra token endpoint returned no access_token for the Power BI API scope'
    }

    # A missing or unparseable expires_in falls back to the Entra default of one hour; the
    # five-minute safety margin above absorbs the difference either way.
    $expiresIn = 3600
    $rawExpires = Get-PbiMapEntryValue -Entry $resp -Name 'expires_in' -Default $null
    $parsedExpires = 0
    if ($null -ne $rawExpires -and [int]::TryParse("$rawExpires", [ref]$parsedExpires) -and $parsedExpires -gt 0) {
        $expiresIn = $parsedExpires
    }
    $script:PbiTokenCache = @{ Key = $key; Token = $token; ExpiresUtc = $nowUtc.AddSeconds($expiresIn) }
    return $token
}

function Get-PbiHttpStatusCode {
    <#
    .SYNOPSIS
        Reads the HTTP status code off a failed Invoke-RestMethod error record, or 0.
    .DESCRIPTION
        PowerShell 7 raises Microsoft.PowerShell.Commands.HttpResponseException, whose
        Response is an HttpResponseMessage carrying a StatusCode enum. Returns 0 when the
        failure was not an HTTP response at all (DNS, TLS, socket) -- callers treat 0 as
        NOT retryable, so a transport failure soft-fails the collector rather than spinning
        through a retry ladder that cannot help.
    #>
    param($ErrorRecord)

    if ($null -eq $ErrorRecord) { return 0 }
    $ex = $ErrorRecord.Exception
    if ($null -eq $ex) { return 0 }
    $respProp = $ex.PSObject.Properties['Response']
    if ($null -eq $respProp -or $null -eq $respProp.Value) { return 0 }
    $statusProp = $respProp.Value.PSObject.Properties['StatusCode']
    if ($null -eq $statusProp -or $null -eq $statusProp.Value) { return 0 }
    try { return [int]$statusProp.Value } catch { return 0 }
}

function Get-PbiRetryDelaySeconds {
    <#
    .SYNOPSIS
        How long to wait before retrying a throttled or failed Power BI admin request.
    .DESCRIPTION
        Retry-After is the server telling us exactly when it will serve again, so it wins
        whenever it is present and parses as a non-negative integer (a zero is honoured as a
        zero -- the server said "now"). Otherwise 2^attempt seconds. Either way capped at 60
        so one pathological header cannot stall a whole audit.
    #>
    param($ErrorRecord, [int]$Attempt = 1)

    $seconds = -1
    if ($null -ne $ErrorRecord -and $null -ne $ErrorRecord.Exception) {
        $respProp = $ErrorRecord.Exception.PSObject.Properties['Response']
        if ($null -ne $respProp -and $null -ne $respProp.Value) {
            try {
                $values = $null
                if ($respProp.Value.Headers.TryGetValues('Retry-After', [ref]$values)) {
                    foreach ($v in @($values)) {
                        $parsed = 0
                        if ([int]::TryParse("$v", [ref]$parsed) -and $parsed -ge 0) { $seconds = $parsed; break }
                    }
                }
            } catch {
                $seconds = -1   # a header collection that cannot be read is simply no header
            }
        }
    }
    if ($seconds -lt 0) { $seconds = [int][math]::Pow(2, [math]::Max(1, $Attempt)) }
    if ($seconds -gt 60) { $seconds = 60 }
    return $seconds
}

function Get-PbiSafeUri {
    <#
    .SYNOPSIS
        A logging-safe form of an admin REST uri.
    .DESCRIPTION
        activityevents continuation uris embed an opaque continuation token. It is not a
        credential, but it is long, noisy and pointless in a log line, so it is redacted.
        Access tokens never appear in a uri and are never logged anywhere.
    #>
    param([string]$Uri)
    return ("$Uri" -replace "(?i)(continuationToken=)[^&]*", '$1<redacted>')
}

function Invoke-PbiAdminRest {
    <#
    .SYNOPSIS
        GETs a Power BI admin REST uri with the bearer token, retrying only what retrying
        can fix.
    .DESCRIPTION
        429 and 5xx are transient: they are retried up to MaxRetries, waiting Retry-After
        when the server supplied it. Everything else -- 400, 401, 403, 404 -- is rethrown on
        the FIRST failure, because the caller has to distinguish them: a 401/403 here means
        the Fabric tenant setting is off and the collector must soft-fail with an actionable
        message, not sit in a retry loop for a minute per request.

        When the retry budget is exhausted the thrown message is prefixed
        PBI_RATE_LIMIT_EXHAUSTED: so Get-PbiData can recognise its own throttle case and mark
        the activity log incomplete (a truncated log proves presence but never absence)
        instead of soft-failing the whole collection.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$AccessToken,
        [Parameter(Mandatory)][string]$Uri,
        [int]$MaxRetries = 4
    )

    $attempt = 0
    while ($true) {
        try {
            return Invoke-RestMethod -Method Get -Uri $Uri -Headers @{ Authorization = "Bearer $AccessToken" } -ErrorAction Stop
        } catch {
            $status = Get-PbiHttpStatusCode -ErrorRecord $_
            $isRetryable = ($status -eq 429) -or ($status -ge 500 -and $status -le 599)
            if (-not $isRetryable) { throw }

            $attempt++
            if ($attempt -gt $MaxRetries) {
                throw "PBI_RATE_LIMIT_EXHAUSTED: Power BI admin API still returning HTTP $status after $MaxRetries retry attempt(s) -- $(Get-PbiSafeUri -Uri $Uri)"
            }
            $delay = Get-PbiRetryDelaySeconds -ErrorRecord $_ -Attempt $attempt
            # No token, no assertion and no request body in this line -- only the redacted uri.
            Write-Log "Power BI admin API returned HTTP $status; retry $attempt of $MaxRetries in $delay second(s) -- $(Get-PbiSafeUri -Uri $Uri)" -Level WARN
            Start-Sleep -Seconds $delay
        }
    }
}

function Get-PbiActivityDayUri {
    <#
    .SYNOPSIS
        The admin/activityevents uri for one UTC calendar day, optionally starting part-way
        through it.
    .DESCRIPTION
        The API requires startDateTime and endDateTime to fall on the SAME UTC day, and both
        are quoted literals in the query string. Hence one outer request per day rather than
        one per window.

        -StartUtc expresses the ONE day that opens part-way through: the oldest date in a
        rolling [Now-N, Now] window begins at the window's own time-of-day, not at midnight,
        so requesting midnight there would read hours that fall outside the window the cards
        advertise. Every other date starts at T00:00:00.000Z, and every date ends at
        T23:59:59.999Z -- hours in the future are simply empty, and the API accepts them.

        A -StartUtc whose UTC date does not match -Day would produce a cross-day pair the API
        rejects outright, so it falls back to midnight: a wider read is always safe (it can
        only return MORE events), where a rejected request loses the day entirely.
    #>
    param(
        [Parameter(Mandatory)][datetime]$Day,
        $StartUtc = $null
    )
    $d = $Day.ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
    $start = "${d}T00:00:00.000Z"
    if ($StartUtc -is [datetime]) {
        $s = ([datetime]$StartUtc).ToUniversalTime()
        if ($s.Date -eq $Day.Date) {
            $start = $s.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", [System.Globalization.CultureInfo]::InvariantCulture)
        }
    }
    return "$($script:PbiApiRoot)/activityevents?startDateTime='$start'&endDateTime='${d}T23:59:59.999Z'"
}

function Set-PbiAdminUnavailable {
    <#
    .SYNOPSIS
        Records the one tenant-configuration failure this collector expects: the Fabric
        admin-API tenant setting is off, so every /admin/ route answers 401 (or 403).
    .DESCRIPTION
        Mutates the caller's result hashtable in place (SkipReason = the actual status code)
        and emits the actionable message. The wording names both the exact tenant setting and
        the security group the LOA setup script creates, because "HTTP 401" on its own sends
        a consultant hunting for an app-registration permission that must NOT be granted --
        an admin-consented Power BI application permission is itself a documented cause of
        this 401.
    #>
    param(
        [Parameter(Mandatory)][hashtable]$Result,
        [Parameter(Mandatory)][int]$StatusCode,
        [System.Collections.Generic.List[string]]$SkippedWarnings
    )

    $message = "Power BI admin APIs unavailable (HTTP $StatusCode). Enable the Fabric tenant setting 'Service principals can access read-only admin APIs' for the 'M365-LOA Fabric Admin API' security group. Power BI activity rightsizing skipped."
    $Result.SkipReason = "$StatusCode"
    $Result.PbiActivityLoaded = $false
    Write-Log $message -Level WARN
    Write-Host "    $message" -ForegroundColor Yellow
    if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add($message) }
}

function Get-PbiData {
    <#
    .SYNOPSIS
        Collects the Power BI admin inventory (capacities, workspaces) and the activity-log
        events behind scenario 176's Pro right-sizing, soft-failing on every foreseeable
        tenant configuration.
    .DESCRIPTION
        Order of work is deliberate. The query window is computed FIRST, before any network
        call, so PbiActivityWindowDays is truthful even when nothing else succeeds -- a card
        must never print a window the collector did not actually use. Capacities come next
        because they are the cheapest probe of the Fabric tenant setting: if the service
        principal is not permitted on the admin surface, one request finds out, and the
        activity pull (up to 28 requests) is never attempted. Workspaces follow, then the
        per-day activity pages.

        Failure is never fatal. This collector is optional in exactly the sense Get-PstnData
        is: the orchestrator withholds the PbiActivityData token, 176 is DependsOn-gated off,
        and the SKU-only behaviour of 095/175/240 is unchanged. Three distinct outcomes are
        kept apart:

          Loaded=$false  nothing was collected (no connection details, no token, tenant
                         setting off, hard error). Consumers must not read absence of events
                         as absence of activity.
          Loaded=$true, Complete=$false
                         SOME events were collected and the pull then stopped (throttled or
                         backstopped). Presence is proven for whoever appears; absence is
                         proven for nobody, so 176 books no money off a silent user.
          Loaded=$true, Complete=$true
                         the whole window was read.

        PbiActivityDaysRead is what a truncated card may honestly quote: the number of date
        requests that drained every page they had. A day the pull stopped inside counts for
        nothing, so the figure is never larger than what was actually read, and it equals
        DayCount on a complete run.

        Every $SkippedWarnings write uses the $null -ne guard: an empty List coerces to
        $false, so the bare truthiness form drops the very first warning -- which, on a
        collector whose only failure is the one being recorded, is every warning.
    #>
    [CmdletBinding()]
    param(
        [string]$ReportPeriod = 'D90',

        [AllowNull()]
        [hashtable]$ConnectionState,

        [System.Collections.Generic.List[string]]$SkippedWarnings,

        [datetime]$Now = [datetime]::UtcNow,

        # Per-DAY continuation backstop. The documented activityevents limit is 200
        # requests/hour, so 200 pages for a single day is already past anything real.
        [ValidateRange(1, [int]::MaxValue)]
        [int]$MaxPagesPerDay = 200,

        # Workspace-list page backstop. Parameterised only so a test can trip it without
        # building a 200,000-workspace fixture; production always uses the script constant.
        [ValidateRange(1, [int]::MaxValue)]
        [int]$MaxGroupPages = $script:PbiMaxGroupPages
    )

    # Progress is suppressed globally by the orchestrator (the Graph SDK never sends
    # -Completed); this function owns a real multi-request bar, so it re-enables progress
    # for its own scope only, exactly as Get-PstnData and Get-SignInLogData do.
    $ProgressPreference = 'Continue'
    $progressActivity = 'Downloading Power BI activity events'

    $result = @{
        PbiActivityLoaded        = $false
        PbiActivityComplete      = $true
        PbiActivityWindowDays    = 28
        # Date requests that completed WITHOUT truncation. Equals DayCount on a complete
        # read; on a truncated one it is what a card may honestly say it looked at, because
        # the day the pull stopped inside was only partly read and counts for nothing.
        PbiActivityDaysRead      = 0
        PbiActivityProfile       = [hashtable]::new([StringComparer]::OrdinalIgnoreCase)
        WorkspaceMap             = [hashtable]::new([StringComparer]::OrdinalIgnoreCase)
        # $false only when the workspace-page backstop tripped with a full page still
        # pending, i.e. some workspaces are missing from the map and an id 176 cannot resolve
        # may be a real, qualifying workspace rather than an evidence gap.
        WorkspaceMapComplete     = $true
        # datasetId -> workspaceId, from each workspace's inline `datasets` array
        # (admin/groups?$expand=datasets). An EVIDENCE source only: a dataset absent from it
        # reads as unconfirmed in Resolve-PbiViewerEligibility (rule 11), never as blocked
        # and never as confirmed. A value of '' marks an id the inventory listed under two
        # DIFFERENT workspaces (ambiguous), which the resolver reads the same way. Present
        # on every return path, the soft-fails included, because it sits on this one
        # initialiser -- a consumer probing an absent key throws under StrictMode.
        DatasetMap               = [hashtable]::new([StringComparer]::OrdinalIgnoreCase)
        Capacities               = @()
        HasQualifyingPbiCapacity = $false
        ActivityRowCount         = 0
        DayCount                 = 0
        SkipReason               = ''
    }

    try {
        # -- 1. window (pure, non-throwing) before anything can fail --------------------
        # A bound -Now still wins outright, exactly as before; only the unbound production
        # path moves, from the parameter default to the Get-PbiUtcNow seam, so that the
        # second clock read further down can be pinned by a test.
        $earlyNow = $Now
        if (-not $PSBoundParameters.ContainsKey('Now')) { $earlyNow = Get-PbiUtcNow }
        $window = Get-PbiActivityWindow -ReportPeriod $ReportPeriod -Now $earlyNow
        $result.PbiActivityWindowDays = $window.Days

        # -- 2. connection state --------------------------------------------------------
        $clientId = "$(Get-PbiMapEntryValue -Entry $ConnectionState -Name 'ClientId' -Default '')".Trim()
        $tenantId = "$(Get-PbiMapEntryValue -Entry $ConnectionState -Name 'TenantId' -Default '')".Trim()
        $thumb    = "$(Get-PbiMapEntryValue -Entry $ConnectionState -Name 'CertificateThumbprint' -Default '')".Trim()
        if ([string]::IsNullOrWhiteSpace($clientId) -or [string]::IsNullOrWhiteSpace($tenantId) -or [string]::IsNullOrWhiteSpace($thumb)) {
            $result.SkipReason = 'connection'
            Write-Log 'Power BI activity collection skipped: the connection state carries no ClientId/TenantId/CertificateThumbprint' -Level WARN
            Write-Host '    Power BI activity events skipped: certificate connection details unavailable' -ForegroundColor Yellow
            if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add('Power BI activity events - certificate connection details (ClientId/TenantId/CertificateThumbprint) unavailable; Power BI activity rightsizing skipped') }
            return $result
        }

        # -- 3. token --------------------------------------------------------------------
        $token = $null
        try {
            $token = Get-PbiAccessToken -ClientId $clientId -TenantId $tenantId -CertificateThumbprint $thumb -Now $Now
        } catch {
            $result.SkipReason = 'token'
            Write-Log 'Power BI access token could not be acquired -- Power BI activity rightsizing will be skipped' -Level WARN -ErrorRecord $_
            Write-Host "    Power BI access token unavailable: $($_.Exception.Message)" -ForegroundColor Yellow
            if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Power BI activity events - access token could not be acquired: $($_.Exception.Message)") }
            return $result
        }

        Write-Host "  Downloading Power BI admin inventory and activity events ($($window.Days)-day window) ..." -ForegroundColor DarkGreen

        # -- 4. capacities: the cheapest probe of the Fabric admin-API tenant setting -----
        $capResp = $null
        try {
            $capResp = Invoke-PbiAdminRest -AccessToken $token -Uri "$($script:PbiApiRoot)/capacities"
        } catch {
            $code = Get-PbiHttpStatusCode -ErrorRecord $_
            if ($code -eq 401 -or $code -eq 403) {
                Set-PbiAdminUnavailable -Result $result -StatusCode $code -SkippedWarnings $SkippedWarnings
                return $result
            }
            throw
        }

        $capacityList = @()
        $capacityIndex = [hashtable]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($c in @(Get-PbiMapEntryValue -Entry $capResp -Name 'value' -Default @())) {
            if ($null -eq $c) { continue }
            $capId    = "$(Get-PbiMapEntryValue -Entry $c -Name 'id' -Default '')".Trim()
            $capSku   = "$(Get-PbiMapEntryValue -Entry $c -Name 'sku' -Default '')".Trim()
            $capState = "$(Get-PbiMapEntryValue -Entry $c -Name 'state' -Default '')".Trim()
            $capName  = "$(Get-PbiMapEntryValue -Entry $c -Name 'displayName' -Default '')"
            # A Fabric trial is provisioned as F4 or F64 and expires after 60 days, at which
            # point its workspaces fall back to Pro. Tracked as its own field so a card can
            # name the trial as the specific cause.
            #
            # Belt and braces on the SKU marker: the displayName is also read for a whole-word
            # "trial", because a trial provisioned as a plain F64 would carry no FT* marker and
            # would then read as permanent qualifying capacity. The word boundary is what keeps
            # "Central-Industrial" out of it. The LIVE shape of a trial capacity's displayName
            # is UNVERIFIED -- no tenant with an active Fabric trial has been run against this
            # collector -- so this is a conservative extra catch, never the primary signal.
            #
            # COMPUTED BEFORE the entry, because AllowsFreeViewers has to subtract it: an
            # SKU-only read (Test-PbiCapacityAllowsFreeViewers) says $true for a plain F64,
            # so a displayName-only trial kept crediting free viewers AND set the tenant-wide
            # HasQualifyingPbiCapacity flag, while the eligibility resolver's own Trial rule
            # blocked the same workspace -- the two answers contradicted each other, and the
            # tenant flag is the one 175 reads.
            $isTrial  = [bool](($capSku -match '^(FT\d*|TRIAL)$') -or ($capName -match '(?i)\btrial\b'))
            $capEntry = @{
                Id                = $capId
                DisplayName       = $capName
                Sku               = $capSku
                State             = $capState
                AllowsFreeViewers = [bool](Test-PbiCapacityAllowsFreeViewers -Sku $capSku) -and -not $isTrial
                IsTrial           = $isTrial
            }
            $capacityList += $capEntry
            if (-not [string]::IsNullOrWhiteSpace($capId)) { $capacityIndex[$capId] = $capEntry }
            # A capacity that is not Active cannot be serving free viewers today. State is
            # property-guarded: an ABSENT state is treated as Active, because refusing to
            # credit a capacity the API simply did not describe would silently withdraw a
            # real free-viewer entitlement.
            if ($capEntry.AllowsFreeViewers -and ([string]::IsNullOrWhiteSpace($capState) -or $capState -ieq 'Active')) {
                $result.HasQualifyingPbiCapacity = $true
            }
        }
        $result.Capacities = @($capacityList)

        # -- 5. workspaces ----------------------------------------------------------------
        # $groupsDrained is the only way to tell the two loop exits apart: a SHORT page means
        # the list is exhausted, while falling out on the page counter means a full page was
        # still pending and the map is missing workspaces. Silently exiting on the backstop
        # would leave 176 resolving real workspace ids against an incomplete map and calling
        # them evidence gaps.
        $skip = 0
        $groupPage = 0
        $groupsDrained = $false
        while ($groupPage -lt $MaxGroupPages) {
            $groupPage++
            # $expand=datasets (Learn GetGroupsAsAdmin) returns every semantic model inline
            # under its hosting workspace: same request count as before (the 50/h groups
            # limit is unchanged), bigger payload, and it is what fills DatasetMap.
            $groupsUri = "$($script:PbiApiRoot)/groups?`$top=$($script:PbiGroupsPageSize)&`$expand=datasets"
            if ($skip -gt 0) { $groupsUri = "$groupsUri&`$skip=$skip" }
            $groupsResp = $null
            try {
                $groupsResp = Invoke-PbiAdminRest -AccessToken $token -Uri $groupsUri
            } catch {
                $code = Get-PbiHttpStatusCode -ErrorRecord $_
                if ($code -eq 401 -or $code -eq 403) {
                    Set-PbiAdminUnavailable -Result $result -StatusCode $code -SkippedWarnings $SkippedWarnings
                    return $result
                }
                throw
            }

            $groupRows = @(Get-PbiMapEntryValue -Entry $groupsResp -Name 'value' -Default @())
            foreach ($ws in $groupRows) {
                if ($null -eq $ws) { continue }
                $wsId = "$(Get-PbiMapEntryValue -Entry $ws -Name 'id' -Default '')".Trim()
                if ([string]::IsNullOrWhiteSpace($wsId)) { continue }
                $wsCapId = "$(Get-PbiMapEntryValue -Entry $ws -Name 'capacityId' -Default '')".Trim()
                $onDedicated = [bool](Get-PbiMapEntryValue -Entry $ws -Name 'isOnDedicatedCapacity' -Default $false)
                # GroupType, per Learn's Admin - Groups GetGroupsAsAdmin: AdminWorkspace |
                # PersonalGroup ("My workspace") | Personal (SharePoint/OneDrive integration) |
                # Group (v1 shared) | Workspace (shared). Only the last two are workspaces
                # content is SHARED through, so only they can carry the "this account consumes
                # content that needs a paid licence" fact. An ABSENT or blank type reads as NOT
                # shared: the consumer of this flag is an accusing one, so the unknown state
                # has to fail closed or a workspace the API did not describe would convict.
                $wsType = "$(Get-PbiMapEntryValue -Entry $ws -Name 'type' -Default '')".Trim()
                $wsIsShared = ($wsType -in @('Workspace', 'Group'))

                $wsSku = ''
                $wsCapState = ''
                $wsAllowsFree = $false
                $wsIsTrial = $false
                $wsIsPpu = $false
                $wsIsUnresolved = $false
                if ($onDedicated) {
                    $cap = $null
                    if (-not [string]::IsNullOrWhiteSpace($wsCapId) -and $capacityIndex.ContainsKey($wsCapId)) { $cap = $capacityIndex[$wsCapId] }
                    if ($null -ne $cap) {
                        $wsSku        = "$($cap.Sku)"
                        $wsCapState   = "$($cap.State)".Trim()
                        # State is read here for exactly the reason the tenant-wide flag reads
                        # it: a capacity that is not Active cannot be serving free viewers
                        # today. Copying the SKU-only flag straight across let a Suspended F64
                        # keep crediting every workspace on it, so the tenant flag said "no
                        # qualifying capacity" while the map said "free viewers welcome".
                        # ABSENT state reads as Active, matching the tenant flag's own rule --
                        # refusing to credit a capacity the API simply did not describe would
                        # silently withdraw a real entitlement.
                        $wsStateOk    = ([string]::IsNullOrWhiteSpace($wsCapState) -or $wsCapState -ieq 'Active')
                        $wsAllowsFree = ([bool]$cap.AllowsFreeViewers) -and $wsStateOk
                        $wsIsTrial    = [bool]$cap.IsTrial
                        $wsIsPpu      = [bool]($wsSku -match '^(PPU|PP\d+)$')
                    } else {
                        # Dedicated, but the capacity is absent from the admin capacity list.
                        # That is the shape a Premium-Per-User workspace takes AND the shape of
                        # a capacity the admin API did not return, and the two are
                        # indistinguishable from here -- so the entry says exactly that instead
                        # of asserting PPU on a card. Either way a free viewer cannot be
                        # credited, so the conservative outcome (the licence stays as it is) is
                        # unchanged; only the stated cause is now honest.
                        $wsIsUnresolved = $true
                    }
                }
                # A personal "My workspace" (type PersonalGroup) is mapped like any other
                # workspace. It is never on shared capacity, so a view there blocks the free
                # licence -- conservative and correct: the licence stays as it is.
                $result.WorkspaceMap[$wsId] = @{
                    Name                 = "$(Get-PbiMapEntryValue -Entry $ws -Name 'name' -Default '')"
                    CapacityId           = $wsCapId
                    Sku                  = $wsSku
                    CapacityState        = $wsCapState
                    AllowsFreeViewers    = $wsAllowsFree
                    IsPpu                = $wsIsPpu
                    IsTrial              = $wsIsTrial
                    IsUnresolvedCapacity = $wsIsUnresolved
                    Type                 = $wsType
                    IsShared             = $wsIsShared
                }

                # The inline datasets array from $expand=datasets: only id -> hosting
                # workspace is kept. Property-guarded through the helper (the rows arrive as
                # PSCustomObject from ConvertFrom-Json), so a workspace with no `datasets`
                # key contributes nothing and sets nothing else. DUPLICATE GUARD: an id already
                # recorded under a DIFFERENT workspace becomes '' (ambiguous) and STAYS '' --
                # Power BI hosts a dataset in exactly one workspace, so the shape should not
                # occur, and the resolver reads a blank workspace id as an evidence gap
                # (never a blocker, never a confirmation). The same id under the same
                # workspace twice is a no-op. When WorkspaceMapComplete ends up $false this
                # map is partial too; no separate flag is needed, because the resolver treats
                # a dataset absent from the map as an evidence gap (rule 11), never as
                # anything decided.
                foreach ($ds in @(Get-PbiMapEntryValue -Entry $ws -Name 'datasets' -Default @())) {
                    if ($null -eq $ds) { continue }
                    $dsId = "$(Get-PbiMapEntryValue -Entry $ds -Name 'id' -Default '')".Trim()
                    if ([string]::IsNullOrWhiteSpace($dsId)) { continue }
                    if ($result.DatasetMap.ContainsKey($dsId)) {
                        if ("$($result.DatasetMap[$dsId])" -ine $wsId) { $result.DatasetMap[$dsId] = '' }
                        continue
                    }
                    $result.DatasetMap[$dsId] = $wsId
                }
            }

            if ($groupRows.Count -lt $script:PbiGroupsPageSize) { $groupsDrained = $true; break }
            $skip += $script:PbiGroupsPageSize
        }

        if (-not $groupsDrained) {
            $result.WorkspaceMapComplete = $false
            $groupsMessage = "Power BI workspace list truncated -- the $MaxGroupPages-page backstop tripped with a full page still pending; some workspaces (and the datasets they host) are missing from the capacity map"
            Write-Log $groupsMessage -Level WARN
            Write-Host "    WARNING: $groupsMessage" -ForegroundColor Yellow
            if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Power BI workspace inventory - $groupsMessage") }
        }

        # -- 6. activity events, one UTC calendar day per outer request -------------------
        # EVERY UTC date the rolling [Now-N, Now] window touches, which is N+1 dates whenever
        # the window opens part-way through a day. The oldest date's request starts at the
        # window's own opening time-of-day and every later one at midnight, so the union of
        # the requests is the N-day window the cards print, anchored as the next paragraph
        # explains. Requesting only the last N calendar dates instead -- the earlier shape --
        # skipped the opening day's remaining hours: a 12:00Z run with a 2-day window never
        # read the first day's afternoon, while the card still said "the last 2 days".
        #
        # The clock is read AGAIN here, immediately before the day list is built, and the
        # window's own FromUtc is deliberately NOT reused. The API judges the retention
        # boundary AT REQUEST TIME, while $window was computed before the token call, the
        # capacity probe and the workspace pages ran -- seconds to minutes earlier, more when
        # a retry fired inside them. The first live run failed exactly there: a startDateTime
        # of Now-28d computed 3 s before the request went out was 28 days and 3 seconds old
        # on arrival, the API answered 400 Bad Request, and one refused day soft-failed the
        # whole collection. Re-anchoring here is the fix for that; the 27-day clamp in
        # Get-PbiActivityWindow is the head-room that makes it robust.
        #
        # Re-anchoring moves the start of ANY window forward by the few seconds the inventory
        # phase took, D7 included, so a card's "the last 7 days" is short by that much rather
        # than long by it. That is the safe direction: the request never reaches for data the
        # window does not claim, and the number printed is never bigger than what was read.
        $loopNow = $Now.ToUniversalTime()
        if (-not $PSBoundParameters.ContainsKey('Now')) { $loopNow = (Get-PbiUtcNow).ToUniversalTime() }
        $windowFromUtc = $loopNow.AddDays(-$window.Days)
        $lastDay = $loopNow.Date
        $days = @()
        $cursor = $windowFromUtc.Date
        while ($cursor -le $lastDay) {
            $days += $cursor
            $cursor = $cursor.AddDays(1)
        }

        $allRows = [System.Collections.Generic.List[object]]::new()
        $requestCount = 0
        $dayIndex = 0
        $daysRead = 0
        $truncationReason = ''
        foreach ($day in $days) {
            $dayIndex++
            $result.DayCount = $dayIndex
            # Only the OLDEST date opens mid-day; the rest start at midnight.
            $dayStart = $null
            if ($dayIndex -eq 1) { $dayStart = $windowFromUtc }
            $uri = Get-PbiActivityDayUri -Day $day -StartUtc $dayStart
            $pagesThisDay = 0
            $pendingToken = $null

            while ($uri -and $pagesThisDay -lt $MaxPagesPerDay) {
                $pagesThisDay++
                Write-Progress -Activity $progressActivity -Status "day $dayIndex of $($days.Count) -- $($allRows.Count) event(s)"
                $resp = $null
                try {
                    $resp = Invoke-PbiAdminRest -AccessToken $token -Uri $uri
                    $requestCount++
                } catch {
                    $code = Get-PbiHttpStatusCode -ErrorRecord $_
                    if (($code -eq 401 -or $code -eq 403) -and $dayIndex -eq 1 -and $pagesThisDay -eq 1) {
                        # The tenant setting was flipped between the capacity probe and here.
                        Write-Progress -Activity $progressActivity -Completed
                        Set-PbiAdminUnavailable -Result $result -StatusCode $code -SkippedWarnings $SkippedWarnings
                        return $result
                    }
                    # A 400 is NOT swallowed here, on any date. Classifying one by status
                    # code plus loop position cannot tell "the oldest date slipped outside
                    # retention" from "the request this collector builds for the oldest date
                    # is malformed" -- day 1 is the only date built with a custom start time,
                    # so a construction bug lands there and nowhere else, and hiding it as a
                    # boundary skip would report a complete window over a silently dropped
                    # date. 176 books reclaims off exactly that kind of absence. The 27-day
                    # clamp is what keeps the boundary out of reach; every 400 stays loud.
                    if ("$($_.Exception.Message)" -like 'PBI_RATE_LIMIT_EXHAUSTED:*') {
                        $truncationReason = "the Power BI admin API kept throttling on day $dayIndex of $($days.Count)"
                        break
                    }
                    throw
                }

                foreach ($e in @(Get-PbiMapEntryValue -Entry $resp -Name 'activityEventEntities' -Default @())) {
                    if ($null -ne $e) { [void]$allRows.Add($e) }
                }

                $pendingToken = Get-PbiMapEntryValue -Entry $resp -Name 'continuationToken' -Default $null
                if ($null -eq $pendingToken -or [string]::IsNullOrWhiteSpace("$pendingToken")) {
                    $pendingToken = $null
                    $uri = $null
                    break
                }
                # continuationUri is what Microsoft asks callers to follow; rebuilding it from
                # the raw token is the documented fallback when the response omits it.
                $nextUri = "$(Get-PbiMapEntryValue -Entry $resp -Name 'continuationUri' -Default '')".Trim()
                if ([string]::IsNullOrWhiteSpace($nextUri)) {
                    $nextUri = "$($script:PbiApiRoot)/activityevents?continuationToken='$([uri]::EscapeDataString("$pendingToken"))'"
                }
                $uri = $nextUri
            }

            if ($truncationReason) { break }
            if ($null -ne $pendingToken -and $pagesThisDay -ge $MaxPagesPerDay) {
                $truncationReason = "day $dayIndex of $($days.Count) exceeded the $MaxPagesPerDay-page backstop with more pages pending"
                break
            }
            # Reached only when this date drained every page it had: a day the pull stopped
            # inside is NOT counted, because a card quoting it would claim to have read a
            # whole day of a day it read part of.
            $daysRead++
        }
        Write-Progress -Activity $progressActivity -Completed
        $result.PbiActivityDaysRead = $daysRead

        if ($truncationReason) {
            # Partial data proves PRESENCE (whoever appears really did that) but never
            # ABSENCE (a silent user's events may sit in the pages never read), which is why
            # 176 books no money off silence when this flag is false.
            $result.PbiActivityComplete = $false
            Write-Log "Power BI activity events truncated -- $truncationReason; the activity log is PARTIAL and absence of activity cannot be proved" -Level WARN
            Write-Host "    WARNING: Power BI activity log truncated -- $truncationReason" -ForegroundColor Yellow
            if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Power BI activity events - truncated: $truncationReason; the activity profile is partial") }
        }

        $principalRowsSkipped = 0
        $result.PbiActivityProfile = ConvertTo-PbiUserProfile -Rows $allRows.ToArray() -SkippedPrincipalRows ([ref]$principalRowsSkipped)
        $result.ActivityRowCount = $allRows.Count
        $result.PbiActivityLoaded = $true

        # Reported, not silent: a tenant driving most of its refreshes and embeds through a
        # service principal will see the user count sit well below the row count, and without
        # this line the difference looks like a collector bug. It is not a warning -- dropping
        # an app id is the correct behaviour, so it stays out of the SkippedWarnings rollup.
        $principalNote = ''
        if ($principalRowsSkipped -gt 0) {
            Write-Log "Power BI activity: $principalRowsSkipped event row(s) skipped -- the UserId is a service principal or app object id, not a user account" -Level DEBUG
            $principalNote = ", $principalRowsSkipped service-principal row(s) skipped"
        }

        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "    Power BI activity: $($allRows.Count) event(s) over $($result.DayCount) day(s), $($result.PbiActivityProfile.Count) user(s), $($result.WorkspaceMap.Count) workspace(s), $($result.DatasetMap.Count) dataset(s)"
        } else {
            Write-Host "    Power BI activity: $($allRows.Count) event(s) over $($result.DayCount) day(s), $($result.PbiActivityProfile.Count) user(s), $($result.WorkspaceMap.Count) workspace(s), $($result.DatasetMap.Count) dataset(s)" -ForegroundColor DarkGreen
        }
        # INFO, not DEBUG: a 3,000-user tenant is exactly the run nobody starts with
        # -VerboseLog, and this line is the evidence that the collector actually ran. The
        # dataset count is the evidence that $expand=datasets was honoured.
        Write-Log "Power BI activity: $($allRows.Count) events over $($result.DayCount) day(s) ($requestCount request(s), $($result.PbiActivityDaysRead) fully read), $($result.PbiActivityProfile.Count) user(s), $($result.WorkspaceMap.Count) workspace(s), $($result.DatasetMap.Count) dataset(s) via `$expand=datasets, qualifying capacity=$($result.HasQualifyingPbiCapacity), complete=$($result.PbiActivityComplete), workspace map complete=$($result.WorkspaceMapComplete)$principalNote"
    } catch {
        Write-Progress -Activity $progressActivity -Completed
        Write-Log 'Power BI activity collection failed -- Power BI activity rightsizing (176) will be skipped' -Level WARN -ErrorRecord $_
        Write-Host "    Power BI activity events unavailable: $($_.Exception.Message)" -ForegroundColor Yellow
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Power BI activity events - $($_.Exception.Message)") }
        $result.SkipReason = 'error'
        $result.PbiActivityLoaded = $false
        $result.PbiActivityProfile = [hashtable]::new([StringComparer]::OrdinalIgnoreCase)
    }

    return $result
}

# Get-PbiMapEntryValue is exported (B1, 2026-09-03) rather than copied: it is the
# property-guarded accessor for ONE workspace-map field, and 178-PowerBiPpuActivityReview
# reads IsPpu / IsUnresolvedCapacity / IsShared / AllowsFreeViewers off the same entries the two
# resolvers above do. A private re-inlined copy in the scenario is the drift this repo has
# been bitten by before (the 210/BF-008 class) -- there must be one reader of a map entry.
Export-ModuleMember -Function Get-PbiActivityWindow, Get-PbiAuthorOperations, Get-PbiViewerOperations, Test-PbiCapacityAllowsFreeViewers, ConvertTo-PbiUserProfile, Resolve-PbiViewerEligibility, Get-PbiSharedConsumptionFacts, Get-PbiPpuAccessEvidence, Get-PbiMapEntryValue, Get-PbiData
