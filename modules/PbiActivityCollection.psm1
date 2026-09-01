# PbiActivityCollection.psm1 - Power BI activity-log classification for Pro right-sizing (scenario 176)
#
# Task 1 ships the PURE layer only: the query window, the two operation vocabularies, the
# capacity free-viewer rule, the per-user profile aggregation, and the viewer eligibility
# resolver. No network call lives here yet -- Get-PbiData (Power BI Admin REST:
# admin/activityevents + admin/capacities + admin/groups) is Task 2 and lands in this file.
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

function Get-PbiActivityWindow {
    <#
    .SYNOPSIS
        Computes the from/to window for an admin/activityevents query, capped at the
        28-day activity-log retention.
    .DESCRIPTION
        ReportPeriod is the audit's 'D<days>' token (D7/D30/D90/D180). The Power BI activity
        log holds roughly 28 days of events (Learn, verified 2026-09-01), so any longer
        request is clamped to 28 and a malformed or zero period falls back to the audit
        default of 90 which then clamps to 28 as well. A SHORTER window is honored verbatim
        (D7 stays 7) because the caller asked for less data, not more.

        Consumers must report the CLAMPED Days value to the customer -- printing "the last
        90 days" over 28 days of evidence is the misread this clamp exists to prevent.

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
    if ($days -gt 28) { $days = 28 }     # activityevents retention hard limit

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

function ConvertTo-PbiUserProfile {
    <#
    .SYNOPSIS
        Aggregates admin/activityevents rows into a per-user Power BI activity profile.
    .DESCRIPTION
        Returns a case-insensitive hashtable keyed by the row's UserId (the activity log's
        UPN field). Rows with a null or blank UserId are service/refresh rows and are
        skipped. Each value is:

            Role               Author | Viewer | Unknown | None
            AuthorOps          HashSet of matched author operations
            ViewerOps          HashSet of matched viewer operations
            OtherOps           HashSet of everything else
            ViewedWorkspaceIds HashSet of workspace ids seen on VIEWER operations only
            EventCount         rows attributed to this user
            LastActivityUtc    the newest parseable CreationTime, or $null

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
        [object[]]$Rows
    )

    $profiles = [hashtable]::new([StringComparer]::OrdinalIgnoreCase)
    if (-not $Rows) { return $profiles }

    $authorSet = [System.Collections.Generic.HashSet[string]]::new([string[]]$script:PbiAuthorOperations, [StringComparer]::OrdinalIgnoreCase)
    $viewerSet = [System.Collections.Generic.HashSet[string]]::new([string[]]$script:PbiViewerOperations, [StringComparer]::OrdinalIgnoreCase)

    foreach ($row in $Rows) {
        if ($null -eq $row) { continue }

        $upn = Get-PbiPropertyValue -Row $row -Name 'UserId'
        if ($null -eq $upn) { continue }
        $upn = "$upn".Trim()
        if ([string]::IsNullOrWhiteSpace($upn)) { continue }

        if (-not $profiles.ContainsKey($upn)) {
            $profiles[$upn] = @{
                Role               = 'None'
                AuthorOps          = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                ViewerOps          = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                OtherOps           = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                ViewedWorkspaceIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                EventCount         = 0
                LastActivityUtc    = $null
            }
        }
        $entry = $profiles[$upn]
        $entry.EventCount++

        $op = Get-PbiPropertyValue -Row $row -Name 'Activity'
        if ($null -eq $op) { $op = Get-PbiPropertyValue -Row $row -Name 'Operation' }
        if ($null -eq $op) { $op = '(unknown)' }
        $op = "$op".Trim()
        if ([string]::IsNullOrWhiteSpace($op)) { $op = '(unknown)' }

        $isViewerOp = $false
        if ($authorSet.Contains($op)) {
            [void]$entry.AuthorOps.Add($op)
        }
        elseif ($viewerSet.Contains($op)) {
            [void]$entry.ViewerOps.Add($op)
            $isViewerOp = $true
        }
        else {
            [void]$entry.OtherOps.Add($op)
        }

        if ($isViewerOp) {
            $wsId = Get-PbiPropertyValue -Row $row -Name 'WorkspaceId'
            if ($null -ne $wsId) {
                $wsId = "$wsId".Trim()
                if (-not [string]::IsNullOrWhiteSpace($wsId)) { [void]$entry.ViewedWorkspaceIds.Add($wsId) }
            }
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

function Resolve-PbiViewerEligibility {
    <#
    .SYNOPSIS
        Decides whether a view-only Power BI Pro holder could run on the free licence.
    .DESCRIPTION
        Takes a profile from ConvertTo-PbiUserProfile (Role plus ViewedWorkspaceIds) and a
        workspace map (workspaceId -> @{ Name; CapacityId; Sku; AllowsFreeViewers; IsPpu;
        IsTrial }) and returns:

            CanUseFree               $true only when every viewed workspace qualifies
            Blocker                  the first reason free consumption is impossible, or ''
            QualifyingWorkspaceCount viewed workspaces that do allow free consumption
            BlockedWorkspaceCount    every other viewed workspace, unknown ids included

        Rules are evaluated in a fixed order and the first hit wins:
          1. the user is not a viewer
          2. the view events carry no workspace id at all (nothing to check)
          3. a viewed workspace is absent from the map (capacity cannot be proved)
          4. a viewed workspace is PPU
          5. a viewed workspace is on trial capacity
          6. a viewed workspace is not on F64+/Premium capacity

        Rule 3 sits ahead of 4-6 on purpose: an id we cannot resolve is an evidence gap, and
        naming a different workspace's flag as the cause would misdescribe why the answer is
        no.

        Capacity is read from the MAP only, never from an event's own CapacityId -- that
        field is null for app-distributed views, so trusting it would silently downgrade a
        blocked viewer into an unknown one.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()]
        [hashtable]$Profile,

        [AllowNull()]
        [hashtable]$WorkspaceMap
    )

    $result = @{
        CanUseFree               = $false
        Blocker                  = ''
        QualifyingWorkspaceCount = 0
        BlockedWorkspaceCount    = 0
    }

    $role = ''
    if ($null -ne $Profile -and $Profile.ContainsKey('Role') -and $null -ne $Profile['Role']) { $role = "$($Profile['Role'])" }
    if ($role -ne 'Viewer') {
        $result.Blocker = 'not a viewer'
        return $result
    }

    $viewedIds = @()
    if ($null -ne $Profile -and $Profile.ContainsKey('ViewedWorkspaceIds') -and $null -ne $Profile['ViewedWorkspaceIds']) {
        $viewedIds = @($Profile['ViewedWorkspaceIds']) | Where-Object { -not [string]::IsNullOrWhiteSpace("$_") }
        $viewedIds = @($viewedIds)
    }
    if ($viewedIds.Count -eq 0) {
        $result.Blocker = 'view events have no workspace id'
        return $result
    }

    $map = $WorkspaceMap
    if ($null -eq $map) { $map = @{} }

    $unknownBlocker = ''
    $ppuBlocker = ''
    $trialBlocker = ''
    $capacityBlocker = ''

    foreach ($id in $viewedIds) {
        $key = "$id".Trim()
        if (-not $map.ContainsKey($key)) {
            $result.BlockedWorkspaceCount++
            if ([string]::IsNullOrEmpty($unknownBlocker)) { $unknownBlocker = "unknown workspace $key" }
            continue
        }

        $entry = $map[$key]
        $name = "$(Get-PbiMapEntryValue -Entry $entry -Name 'Name' -Default '')".Trim()
        if ([string]::IsNullOrWhiteSpace($name)) { $name = $key }

        $isPpu = [bool](Get-PbiMapEntryValue -Entry $entry -Name 'IsPpu' -Default $false)
        $isTrial = [bool](Get-PbiMapEntryValue -Entry $entry -Name 'IsTrial' -Default $false)
        $allowsFree = [bool](Get-PbiMapEntryValue -Entry $entry -Name 'AllowsFreeViewers' -Default $false)

        if ($isPpu) {
            $result.BlockedWorkspaceCount++
            if ([string]::IsNullOrEmpty($ppuBlocker)) { $ppuBlocker = "PPU workspace $name" }
            continue
        }
        if ($isTrial) {
            $result.BlockedWorkspaceCount++
            if ([string]::IsNullOrEmpty($trialBlocker)) { $trialBlocker = "trial capacity workspace $name" }
            continue
        }
        if (-not $allowsFree) {
            $result.BlockedWorkspaceCount++
            if ([string]::IsNullOrEmpty($capacityBlocker)) { $capacityBlocker = "workspace $name is not on F64+/Premium capacity" }
            continue
        }

        $result.QualifyingWorkspaceCount++
    }

    foreach ($blocker in @($unknownBlocker, $ppuBlocker, $trialBlocker, $capacityBlocker)) {
        if (-not [string]::IsNullOrEmpty($blocker)) {
            $result.Blocker = $blocker
            return $result
        }
    }

    $result.CanUseFree = $true
    return $result
}

# Get-PbiData: Task 2 (token acquisition, admin/activityevents paging, admin/capacities,
# admin/groups, and the PbiActivityComplete soft-fail contract) lands in this module.

Export-ModuleMember -Function Get-PbiActivityWindow, Get-PbiAuthorOperations, Get-PbiViewerOperations, Test-PbiCapacityAllowsFreeViewers, ConvertTo-PbiUserProfile, Resolve-PbiViewerEligibility
