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
        workspace map (workspaceId -> @{ Name; CapacityId; Sku; CapacityState;
        AllowsFreeViewers; IsPpu; IsTrial; IsUnresolvedCapacity }) and returns:

            CanUseFree               $true only when every viewed workspace qualifies
            Blocker                  CUSTOMER PROSE for the first reason free consumption is
                                     impossible, or ''
            BlockerCode              the machine token behind that prose, or ''
            QualifyingWorkspaceCount viewed workspaces that do allow free consumption
            BlockedWorkspaceCount    every other viewed workspace, unknown ids included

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

        Rules 3 and 4 sit ahead of 5-8 on purpose: an id or a capacity we cannot resolve is
        an evidence gap, and naming a different workspace's flag as the cause would
        misdescribe why the answer is no. Rule 7 sits ahead of 8 for the same reason in
        miniature -- an F64 that is merely suspended is a different customer conversation
        from a workspace that was never on qualifying capacity at all.

        Capacity is read from the MAP only, never from an event's own CapacityId -- that
        field is null for app-distributed views, so trusting it would silently downgrade a
        blocked viewer into an unknown one.
    #>
    [CmdletBinding()]
    param(
        # Named -UserProfile, never -Profile: $PROFILE is a PowerShell automatic variable, so
        # a parameter of that name shadows it for the whole function body and any read of the
        # real $PROFILE there would silently get this hashtable instead.
        [AllowNull()]
        [hashtable]$UserProfile,

        [AllowNull()]
        [hashtable]$WorkspaceMap
    )

    $result = @{
        CanUseFree               = $false
        Blocker                  = ''
        BlockerCode              = ''
        QualifyingWorkspaceCount = 0
        BlockedWorkspaceCount    = 0
    }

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

    $result.CanUseFree = $true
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
            $groupsUri = "$($script:PbiApiRoot)/groups?`$top=$($script:PbiGroupsPageSize)"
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
                }
            }

            if ($groupRows.Count -lt $script:PbiGroupsPageSize) { $groupsDrained = $true; break }
            $skip += $script:PbiGroupsPageSize
        }

        if (-not $groupsDrained) {
            $result.WorkspaceMapComplete = $false
            $groupsMessage = "Power BI workspace list truncated -- the $MaxGroupPages-page backstop tripped with a full page still pending; some workspaces are missing from the capacity map"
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

        $result.PbiActivityProfile = ConvertTo-PbiUserProfile -Rows $allRows.ToArray()
        $result.ActivityRowCount = $allRows.Count
        $result.PbiActivityLoaded = $true

        Write-Host "    Power BI activity: $($allRows.Count) event(s) over $($result.DayCount) day(s), $($result.PbiActivityProfile.Count) user(s), $($result.WorkspaceMap.Count) workspace(s)" -ForegroundColor DarkGreen
        # INFO, not DEBUG: a 3,000-user tenant is exactly the run nobody starts with
        # -VerboseLog, and this line is the evidence that the collector actually ran.
        Write-Log "Power BI activity: $($allRows.Count) events over $($result.DayCount) day(s) ($requestCount request(s), $($result.PbiActivityDaysRead) fully read), $($result.PbiActivityProfile.Count) user(s), $($result.WorkspaceMap.Count) workspace(s), qualifying capacity=$($result.HasQualifyingPbiCapacity), complete=$($result.PbiActivityComplete), workspace map complete=$($result.WorkspaceMapComplete)"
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

Export-ModuleMember -Function Get-PbiActivityWindow, Get-PbiAuthorOperations, Get-PbiViewerOperations, Test-PbiCapacityAllowsFreeViewers, ConvertTo-PbiUserProfile, Resolve-PbiViewerEligibility, Get-PbiData
