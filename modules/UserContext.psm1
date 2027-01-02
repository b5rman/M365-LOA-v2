# UserContext.psm1 - Per-user context builder (Phase 3)
# Extracted from M365-LOA.ps1 Section 9a (lines 3674-4188)
# Builds a typed [UserContext] object from lookup tables, replacing 50+ loose variables.

using module .\Classes.psm1

function Test-ActivationsFeedComplete {
    # Can the activation report speak for an account it has no row for? Only where it carries the shared computer column, names an
    # account on every row, and each of those accounts is in the directory: one row nobody matches could be this account under another name.
    # The join is answered once per run and kept on the feed. No feed entry (an older caller) proves nothing.
    param([AllowNull()] $Lookups, [AllowNull()] $UserObjects)
    $feed = if ($Lookups -is [System.Collections.IDictionary]) { $Lookups['ActivationsFeed'] }
    if ($feed -isnot [System.Collections.IDictionary] -or -not $feed.HasSharedColumn -or $feed.NamelessRows -gt 0) { return $false }
    if ($null -eq $feed.AllJoined) {
        $feed.AllJoined = $true
        foreach ($name in $Lookups['Activations'].Keys) { if (-not $UserObjects.ContainsKey($name)) { $feed.AllJoined = $false; break } }
    }
    return [bool]$feed.AllJoined
}

function Build-UserContext {
    <#
    .SYNOPSIS
        Builds a [UserContext] object for a single user from all lookup tables.
    .PARAMETER UPN
        The user principal name (lowercase, trimmed).
    .PARAMETER Lookups
        Hashtable of report lookups from Build-ReportLookups.
    .PARAMETER SkuInventoryData
        Hashtable from Get-TenantSkuInventory.
    .PARAMETER EntraData
        Hashtable from Get-EntraData.
    .PARAMETER ExoData
        Hashtable from Get-ExoData.
    .PARAMETER SkuData
        Hashtable from Initialize-SkuData.
    .PARAMETER Thresholds
        Hashtable of intensity thresholds (ExchangeHigh/Low, TeamsHigh/Low, etc.).
    .OUTPUTS
        [UserContext] or $null if user should be skipped (soft-deleted, not in directory).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$UPN,
        [Parameter(Mandatory)]
        [hashtable]$Lookups,
        [Parameter(Mandatory)]
        [hashtable]$SkuInventoryData,
        [Parameter(Mandatory)]
        [hashtable]$EntraData,
        [Parameter(Mandatory)]
        [hashtable]$ExoData,
        [Parameter(Mandatory)]
        [hashtable]$SkuData,
        [Parameter(Mandatory)]
        [hashtable]$Thresholds,
        # UTC: Graph sign-in/created timestamps are parsed as Kind=Utc (RoundtripKind), so
        # the day-count subtractions below must use a UTC 'now' -- a local [datetime]::Now
        # would inflate every count by the machine's UTC offset (TimeSpan subtraction does
        # not normalize Kind). Orchestrator passes [datetime]::UtcNow to match.
        [datetime]$Now = [datetime]::UtcNow
    )

    $upn = $UPN

    # ── Active User Detail ──
    $au = $Lookups.ActiveUser[$upn]

    # Skip soft-deleted users
    $isSoftDeleted = ($au -and $au.PSObject.Properties['Is Deleted'] -and $au.'Is Deleted' -in @('True','Yes'))
    if ($isSoftDeleted) {
        Write-Log "  [$upn] Skipped: soft-deleted user" -Level DEBUG
        return $null
    }
    # Skip users not in directory
    if (-not $SkuInventoryData.LkpUserObj.ContainsKey($upn)) {
        Write-Log "  [$upn] Skipped: not in directory (LkpUserObj)" -Level DEBUG
        return $null
    }

    $ctx = [UserContext]::new()
    $ctx.UPN = $upn

    # ── User object ──
    $userObj = $SkuInventoryData.LkpUserObj[$upn]
    $ctx.UserObj = $userObj
    $ctx.DisplayName = if ($userObj) { $userObj.DisplayName } else { "" }
    $ctx.Department  = if ($userObj -and $userObj.Department)  { $userObj.Department }  else { "" }
    $ctx.UserType    = if ($userObj) { $userObj.UserType } else { "" }
    $ctx.IsAccountEnabled = if ($userObj) { $userObj.AccountEnabled } else { $true }
    $ctx.IsGuest     = ($ctx.UserType -eq "Guest")
    # B2B-invited vs internal guest (2026-09-07). creationType = 'Invitation' is the only
    # value that makes the account a B2B external user; an absent property (a LkpUserObj
    # built before the collector selected it), $null (every member, every internal guest)
    # and any other value all read as NOT invited -- the internal reading, which is the
    # conservative direction for 125-GuestReview's removal figure (see Classes.psm1).
    $creationTypeRaw = if ($userObj -and $userObj.PSObject.Properties['CreationType']) { $userObj.CreationType } else { $null }
    $ctx.IsB2BInvitedGuest = ("$creationTypeRaw".Trim() -eq 'Invitation')
    $externalStateRaw = if ($userObj -and $userObj.PSObject.Properties['ExternalUserState']) { $userObj.ExternalUserState } else { $null }
    $ctx.ExternalUserState = if ($null -ne $externalStateRaw) { "$externalStateRaw".Trim() } else { '' }

    # ── Account creation date (used by 030-NeverSignedIn to disambiguate truly-never
    # from beyond-Graph-retention). Property is null on the Graph user resource for
    # users created before June 2018 or on-prem-synced before June 2018 -- so the
    # missing case is real and consumers must handle the empty string.
    $createdRaw = if ($userObj -and $userObj.PSObject.Properties['CreatedDateTime']) { $userObj.CreatedDateTime } else { $null }
    if ($createdRaw) {
        try {
            # Graph returns ISO-8601 UTC; parse culture-invariant (RoundtripKind) so a
            # non-en-US session can't misread it. Use $Now (injectable) not Get-Date for
            # consistency with the sign-in age below and for deterministic tests.
            $createdDt = [datetime]::Parse([string]$createdRaw, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
            $ctx.AccountCreatedDate = $createdDt.ToString('yyyy-MM-dd')
            # Floor, not [int]-cast: PowerShell's [int] on a double ROUNDS (banker's
            # rounding), so an account 59.5-59.99 days old read as 60 and left 030's
            # 60-day new-account grace window up to ~12 hours early (cubic P3,
            # 2026-07-16). "N days old" means N FULL elapsed days.
            $ctx.DaysSinceAccountCreated = [int][math]::Floor(($Now - $createdDt).TotalDays)
        } catch {
            Write-Log "  [$upn] Failed to parse CreatedDateTime value '$createdRaw'" -Level WARN -ErrorRecord $_
            $ctx.AccountCreatedDate = ""
            $ctx.DaysSinceAccountCreated = ""
        }
    } else {
        $ctx.AccountCreatedDate = ""
        $ctx.DaysSinceAccountCreated = ""
    }

    # ── License data ──
    $assignedSkus = if ($SkuInventoryData.UserLicenseMap.ContainsKey($upn)) { $SkuInventoryData.UserLicenseMap[$upn] } else { "[NOT IN DIRECTORY]" }
    $ctx.AssignedSkus = $assignedSkus
    $ctx.IsLicensed = ($assignedSkus -ne "[UNLICENSED]" -and $assignedSkus -ne "[NOT IN DIRECTORY]")
    $ctx.IsGuestWithLicense = ($ctx.IsGuest -and $ctx.IsLicensed)

    # ── Raw report rows ──
    $ctx.ActiveUser  = $au
    $ctx.M365App     = $Lookups.M365App[$upn]
    $ctx.Email       = $Lookups.Email[$upn]
    $ctx.Teams       = $Lookups.Teams[$upn]
    $ctx.OneDrive    = $Lookups.OneDrive[$upn]
    $ctx.SharePoint  = $Lookups.SharePoint[$upn]
    $ctx.Mailbox     = $Lookups.Mailbox[$upn]
    $ctx.EmailApp    = $Lookups.EmailApp[$upn]
    $ctx.ODUsage     = $Lookups.ODUsage[$upn]
    $ctx.TeamsDevice = $Lookups.TeamsDevice[$upn]

    # ── M365 Apps platform detail ──
    $app = $ctx.M365App
    $desktopApps = @(); $webApps = @(); $mobileApps = @()
    $usesDesktop = $false; $usesWeb = $false; $usesMobile = $false

    if ($app) {
        $appNames = @("Outlook", "Word", "Excel", "PowerPoint", "OneNote")
        foreach ($a in $appNames) {
            $onWin    = $app."$a (Windows)" -in @('True','Yes')
            $onMac    = $app."$a (Mac)"     -in @('True','Yes')
            $onMobile = $app."$a (Mobile)"  -in @('True','Yes')
            $onWeb    = $app."$a (Web)"     -in @('True','Yes')

            if ($onWin -or $onMac) { $desktopApps += $a; $usesDesktop = $true }
            if ($onWeb)            { $webApps += $a;     $usesWeb = $true }
            if ($onMobile)         { $mobileApps += $a;  $usesMobile = $true }
        }
    }

    # A positive Windows signal on its own: UsesDesktop above folds Mac in, so it cannot tell a Windows
    # user from a Mac one. Only an explicit True/Yes counts (a missing column or "No" says nothing), in the
    # aggregate Windows column or any per-app "(Windows)" column, Teams included when the report has one.
    $hasWindowsAppUsage = $false
    if ($app) {
        $appColumns = if ($app -is [System.Collections.IDictionary]) { @($app.Keys) } else { @($app.PSObject.Properties.Name) }
        foreach ($column in $appColumns) {
            if (($column -eq 'Windows' -or $column -like '* (Windows)') -and "$($app.$column)" -in @('True', 'Yes')) { $hasWindowsAppUsage = $true; break }
        }
    }
    $ctx.HasWindowsAppUsage = $hasWindowsAppUsage
    $ctx.UsesDesktop   = $usesDesktop
    $ctx.UsesWeb       = $usesWeb
    $ctx.UsesMobile    = $usesMobile
    $ctx.NoDesktopApps = ($usesWeb -and -not $usesDesktop)
    $ctx.UsesMobileOnly = ($usesMobile -and -not $usesDesktop -and -not $usesWeb)
    $ctx.DesktopApps   = $desktopApps
    $ctx.WebApps       = $webApps
    $ctx.MobileApps    = $mobileApps

    # ── Activations ──
    $activatedPlatforms = ""; $activatedProducts = ""
    # Finding 36: one Yes on any row wins, No needs every row, and a blank or invalid value leaves this account unknown. A report without
    # the column measures nobody.
    $sharedActivated = $null; $sharedUnreadable = $false
    if ($Lookups.Activations.ContainsKey($upn)) {
        $actRows = $Lookups.Activations[$upn]
        $platforms = [System.Collections.Generic.HashSet[string]]::new()
        $products  = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($ar in $actRows) {
            [void]$products.Add($ar.'Product Type')
            if ([int]($ar.'Windows' -as [int]) -gt 0)          { [void]$platforms.Add("Windows") }
            if ([int]($ar.'Mac' -as [int]) -gt 0)              { [void]$platforms.Add("Mac") }
            if ([int]($ar.'Windows 10 Mobile' -as [int]) -gt 0) { [void]$platforms.Add("Win10Mobile") }
            if ([int]($ar.'iOS' -as [int]) -gt 0)              { [void]$platforms.Add("iOS") }
            if ([int]($ar.'Android' -as [int]) -gt 0)          { [void]$platforms.Add("Android") }
        }
        $activatedPlatforms = ($platforms | Sort-Object) -join "; "
        $activatedProducts  = ($products  | Sort-Object) -join "; "
        $sharedYes = 0; $sharedNo = 0; $sharedUnread = 0
        foreach ($ar in $actRows) {
            if (-not $ar.PSObject.Properties['Activated On Shared Computer']) { continue }
            $sharedCell = ConvertTo-LoaYesNo $ar.'Activated On Shared Computer'
            if ($null -eq $sharedCell) { $sharedUnread++ } elseif ($sharedCell) { $sharedYes++ } else { $sharedNo++ }
        }
        if ($sharedYes -gt 0)        { $sharedActivated = $true }
        elseif ($sharedUnread -gt 0) { $sharedUnreadable = $true }
        elseif ($sharedNo -gt 0)     { $sharedActivated = $false }
    } elseif (Test-ActivationsFeedComplete -Lookups $Lookups -UserObjects $SkuInventoryData.LkpUserObj) {
        # Microsoft describes the report as the users who have activated Office, so an account without a row in a complete report reads No. An
        # account with rows is read from its shared computer cells alone: device counts of zero say nothing about shared computers.
        $sharedActivated = $false
    }
    $ctx.SharedComputerActivated = $sharedActivated
    $ctx.SharedActivationUnreadable = $sharedUnreadable
    $ctx.ActivatedPlatforms = $activatedPlatforms
    $ctx.ActivatedProducts  = $activatedProducts

    # ── Email activity ──
    $em = $ctx.Email
    $ctx.EmailSend    = if ($em) { ConvertTo-NumericField $em.'Send Count'    } else { 0 }
    $ctx.EmailReceive = if ($em) { ConvertTo-NumericField $em.'Receive Count' } else { 0 }
    $ctx.EmailRead    = if ($em) { ConvertTo-NumericField $em.'Read Count'    } else { 0 }
    $ctx.EmailTotal   = $ctx.EmailSend + $ctx.EmailReceive
    $ctx.EmailIntensity = Get-Intensity -Value $ctx.EmailTotal -Low $Thresholds.ExchangeLow -High $Thresholds.ExchangeHigh

    # ── Teams activity ──
    $tm = $ctx.Teams
    $ctx.TeamsChatMsg = 0; $ctx.TeamsPrivateMsg = 0; $ctx.TeamsCalls = 0; $ctx.TeamsMeetings = 0; $ctx.TeamsMeetingsOrganized = 0
    if ($tm) {
        $ctx.TeamsChatMsg    = ConvertTo-NumericField $tm.'Team Chat Message Count'
        $ctx.TeamsPrivateMsg = ConvertTo-NumericField $tm.'Private Chat Message Count'
        $ctx.TeamsCalls      = ConvertTo-NumericField $tm.'Call Count'
        $ctx.TeamsMeetings   = ConvertTo-NumericField $tm.'Meeting Count'
        $ctx.TeamsMeetingsOrganized = if ($tm.PSObject.Properties.Match('Meetings Organized Count').Count) {
            ConvertTo-NumericField $tm.'Meetings Organized Count'
        } else { 0 }
    }
    $ctx.TeamsTotal     = $ctx.TeamsChatMsg + $ctx.TeamsPrivateMsg + $ctx.TeamsCalls + $ctx.TeamsMeetings
    $ctx.TeamsIntensity = Get-Intensity -Value $ctx.TeamsTotal -Low $Thresholds.TeamsLow -High $Thresholds.TeamsHigh

    # ── OneDrive activity ──
    $od = $ctx.OneDrive
    $ctx.ODViewed = 0; $ctx.ODSynced = 0; $ctx.ODShared = 0
    if ($od) {
        $ctx.ODViewed = ConvertTo-NumericField $od.'Viewed Or Edited File Count'
        $ctx.ODSynced = ConvertTo-NumericField $od.'Synced File Count'
        $ctx.ODShared = (ConvertTo-NumericField $od.'Shared Internally File Count') + (ConvertTo-NumericField $od.'Shared Externally File Count')
    }
    $ctx.ODTotal     = $ctx.ODViewed + $ctx.ODSynced + $ctx.ODShared
    $ctx.ODIntensity = Get-Intensity -Value $ctx.ODTotal -Low $Thresholds.OneDriveLow -High $Thresholds.OneDriveHigh

    # ── SharePoint activity ──
    $sp = $ctx.SharePoint
    $ctx.SPViewed = 0; $ctx.SPShared = 0; $ctx.SPPages = 0
    if ($sp) {
        $ctx.SPViewed = ConvertTo-NumericField $sp.'Viewed Or Edited File Count'
        $ctx.SPShared = (ConvertTo-NumericField $sp.'Shared Internally File Count') + (ConvertTo-NumericField $sp.'Shared Externally File Count')
        $ctx.SPPages  = ConvertTo-NumericField $sp.'Visited Page Count'
    }
    $ctx.SPTotal     = $ctx.SPViewed + $ctx.SPShared + $ctx.SPPages
    $ctx.SPIntensity = Get-Intensity -Value $ctx.SPTotal -Low $Thresholds.SharePointLow -High $Thresholds.SharePointHigh

    # ── OneDrive storage ──
    $odu = $ctx.ODUsage
    $ctx.ODStorageMB = if ($odu) { [math]::Round((ConvertTo-DoubleField $odu.'Storage Used (Byte)') / 1MB, 1) } else { $null }
    # Audit finding 26: the raw bytes and the file count, each read on its own from the same row. Only the parser's
    # result is assigned: a raw blank cell assigned to a nullable number becomes 0, a measured zero nobody measured.
    $ctx.ODUsedBytes = if ($odu) { ConvertTo-LoaWholeNumber $odu.'Storage Used (Byte)' } else { $null }
    $ctx.ODFileCount = if ($odu) { ConvertTo-LoaWholeNumber $odu.'File Count' } else { $null }

    # ── Mailbox usage ──
    $mb = $ctx.Mailbox
    $ctx.MailboxSizeMB  = if ($mb) { [math]::Round((ConvertTo-DoubleField $mb.'Storage Used (Byte)') / 1MB, 1) } else { $null }
    $ctx.MailboxItemCount = if ($mb) { ConvertTo-NumericField $mb.'Item Count' } else { 0 }
    $ctx.MailboxHasArchive = if ($mb) { $mb.'Has Archive' } else { "" }
    $ctx.HasArchiveMailbox = ($ctx.MailboxHasArchive -in @('True','Yes'))

    # A size already read is trustworthy even when the archive-size stage later failed or
    # stopped early. The collector publishes only exact [decimal] readings backed by the required
    # auto-expansion evidence. Independent absence is evaluated below from the two archive-state
    # sweep flags and their explicit per-user negative values, not from size-stage completion.
    $ctx.ArchiveSizeMB = $null
    $archiveSizeMap = $SkuInventoryData.LkpArchiveSizeMB
    if ($archiveSizeMap -and $archiveSizeMap.ContainsKey($upn)) {
        $archiveSizeCandidate = $archiveSizeMap[$upn]
        if ($archiveSizeCandidate -is [decimal] -and $archiveSizeCandidate -ge 0) {
            $ctx.ArchiveSizeMB = [decimal]$archiveSizeCandidate
        }
    }

    # ── Email app usage ──
    $ea = $ctx.EmailApp
    $emailClients = @(); $usesOutlookDesktop = $false; $usesOutlookWeb = $false
    if ($ea) {
        if ($ea.'Outlook For Windows')  { $emailClients += "Outlook Windows"; $usesOutlookDesktop = $true }
        if ($ea.'Outlook For Mac')      { $emailClients += "Outlook Mac"; $usesOutlookDesktop = $true }
        if ($ea.'Outlook For Web')      { $emailClients += "OWA"; $usesOutlookWeb = $true }
        if ($ea.'Outlook For Mobile')   { $emailClients += "Outlook Mobile" }
        if ($ea.'Other For Mobile')     { $emailClients += "Other Mobile" }
        if ($ea.'POP3 App')             { $emailClients += "POP3" }
        if ($ea.'IMAP4 App')            { $emailClients += "IMAP4" }
        if ($ea.'SMTP App')             { $emailClients += "SMTP" }
    }
    $ctx.EmailClientsStr    = ($emailClients | Sort-Object) -join "; "
    $ctx.UsesOutlookDesktop = $usesOutlookDesktop
    $ctx.UsesOutlookWeb     = $usesOutlookWeb
    $ctx.NoOutlookDesktop   = ($usesOutlookWeb -and -not $usesOutlookDesktop)

    # ── Teams device usage ──
    $td = $ctx.TeamsDevice
    $teamsPlats = @(); $teamsUsesDesktop = $false; $teamsUsesWeb = $false; $teamsUsesMobile = $false
    if ($td) {
        $tdProps = $td.PSObject.Properties.Name
        if ('Used Windows'       -in $tdProps -and $td.'Used Windows'       -in @('True','Yes')) { $teamsPlats += "Windows";  $teamsUsesDesktop = $true }
        if ('Used Mac'           -in $tdProps -and $td.'Used Mac'           -in @('True','Yes')) { $teamsPlats += "Mac";      $teamsUsesDesktop = $true }
        if ('Used Web'           -in $tdProps -and $td.'Used Web'           -in @('True','Yes')) { $teamsPlats += "Web";      $teamsUsesWeb     = $true }
        if ('Used iOS'           -in $tdProps -and $td.'Used iOS'           -in @('True','Yes')) { $teamsPlats += "iOS";      $teamsUsesMobile  = $true }
        if ('Used Android Phone' -in $tdProps -and $td.'Used Android Phone' -in @('True','Yes')) { $teamsPlats += "Android";  $teamsUsesMobile  = $true }
        # BF-060: ChromeOS sets Web, NOT Desktop. Microsoft ships no ChromeOS desktop Teams
        # client (the Chromebook experience is the PWA / Android container), so Desktop would
        # make 040's "desktop app usage: Teams" channel text and 145's "Teams desktop client is
        # unaffected" note render false sentences for Chromebook users, flip the CSV's
        # 'Teams No Desktop' column against its own glossary (in SummaryEngine.psm1), and put
        # new euros through 190's E3->BP gate (190:297 reads UsesDesktop -or TeamsUsesDesktop)
        # on a desktop-usage premise that does not hold. Web is true under both readings.
        # This was the ONLY platform column setting no TeamsUses* boolean, and the boolean --
        # not TeamsPlatStr -- is what HasAnyActivity (:644) reads: a ChromeOS-only Teams user
        # read as having no activity at all, exposing them to 050-NoActivity's Tier-1 full-cost
        # NO_ACTIVITY path and 040-Dormant's DORMANT/AUTOMATION_ACCOUNT paths.
        # Setting Web also makes two consumers newly REACHABLE for a ChromeOS-only user, by
        # design: 080/081's $hasWebMobile Frontline-candidacy gates (Tier-2 money -- a
        # web-only user is exactly their target population, and F3/F1 include the Teams
        # client) and 225's Savings=0 web-only observation branch. Both test-pinned.
        if ('Used Chrome OS'     -in $tdProps -and $td.'Used Chrome OS'     -in @('True','Yes')) { $teamsPlats += "ChromeOS"; $teamsUsesWeb = $true }
        if ('Used Linux'         -in $tdProps -and $td.'Used Linux'         -in @('True','Yes')) { $teamsPlats += "Linux";    $teamsUsesDesktop = $true }
    }
    $ctx.TeamsPlatStr     = ($teamsPlats | Sort-Object) -join "; "
    $ctx.TeamsUsesDesktop = $teamsUsesDesktop
    $ctx.TeamsUsesWeb     = $teamsUsesWeb
    $ctx.TeamsUsesMobile  = $teamsUsesMobile
    $ctx.TeamsNoDesktop   = (-not $teamsUsesDesktop -and $teamsPlats.Count -gt 0)

    # ── Missing data sources ──
    $missingDataSources = [System.Collections.Generic.List[string]]::new()
    if (-not $au)         { $missingDataSources.Add("ActiveUserDetail") }
    if (-not $ctx.M365App) { $missingDataSources.Add("M365AppPlatform") }
    if (-not $em)         { $missingDataSources.Add("EmailActivity") }
    if (-not $tm)         { $missingDataSources.Add("TeamsActivity") }
    if (-not $ctx.OneDrive) { $missingDataSources.Add("OneDriveActivity") }
    if (-not $sp)         { $missingDataSources.Add("SharePointActivity") }
    if (-not $mb)         { $missingDataSources.Add("MailboxUsage") }
    if (-not $ea)         { $missingDataSources.Add("EmailAppUsage") }
    if (-not $odu)        { $missingDataSources.Add("OneDriveUsage") }
    if (-not $td)         { $missingDataSources.Add("TeamsDeviceUsage") }
    if (-not $SkuInventoryData.LkpMailboxType -or $SkuInventoryData.LkpMailboxType.Count -eq 0) { $missingDataSources.Add("EXOConfig") }
    # CloudLicensing (beta admin/cloudLicensing/allotments) is tenant-wide, not per-user --
    # mirrors the EXOConfig idiom above (a tenant-level collection flag surfaced per-row so
    # a failed/skipped fetch is distinguishable from a genuine zero). Consumers reading
    # ClAssignmentErrors/ClWaitingMembers via SkuInventoryData without this marker would
    # otherwise read a failed 403/beta-unavailable fetch as a confirmed empty result.
    # ClAssignmentErrorsLoaded (cubic PR #101): the assignmentErrors sub-fetch can fail
    # AFTER allotments succeeded, so the primary flag alone misses a partial failure.
    # Null-guarded read -- absent key (trimmed fixtures, pre-fix contracts) means "no
    # partial-failure signal", NOT fail-safe: the primary flag above owns fail-safe.
    if (-not $SkuInventoryData.CloudLicensingLoaded -or
        ($null -ne $SkuInventoryData.ClAssignmentErrorsLoaded -and -not $SkuInventoryData.ClAssignmentErrorsLoaded)) { $missingDataSources.Add("CloudLicensing") }
    # EntraCA (Conditional Access policy collection) is tenant-wide, not per-user -- mirrors the
    # EXOConfig/CloudLicensing idiom. A failed CA fetch (EntraData.CaDataLoaded=$false) leaves
    # ctx.CaPolicies empty, indistinguishable from "no CA policy applies to this user" unless this
    # marker is stamped (RC2 / contract 4c). $EntraData is already a mandatory param -- no signature
    # change. Absent key fails safe (adds the marker), matching CloudLicensing.
    if (-not $EntraData.CaDataLoaded) { $missingDataSources.Add("EntraCA") }

    # An empty archive-size cell is a known absence when both archive-state sweeps completed
    # and all per-user sources explicitly agree there is no archive. Size-stage availability
    # cannot erase that independent evidence. A positive
    # cross-premises signal wins over otherwise-negative mailbox/recipient/Graph evidence.
    # Every other empty state is unmeasured and carries the ArchiveSize marker.
    $mailboxArchiveState = if ($SkuInventoryData.LkpArchiveStatus -and $SkuInventoryData.LkpArchiveStatus.ContainsKey($upn)) {
        "$($SkuInventoryData.LkpArchiveStatus[$upn])".Trim()
    } else { '' }
    $recipientArchiveState = if ($SkuInventoryData.LkpRecipientArchiveStatus -and $SkuInventoryData.LkpRecipientArchiveStatus.ContainsKey($upn)) {
        "$($SkuInventoryData.LkpRecipientArchiveStatus[$upn])".Trim()
    } else { '' }
    $graphArchiveState = if ($mb -and $mb.PSObject.Properties['Has Archive']) { "$($mb.'Has Archive')".Trim() } else { '' }
    $crossPremisesArchivePositive = [bool]($SkuInventoryData.LkpCrossPremisesArchive -and
        $SkuInventoryData.LkpCrossPremisesArchive.ContainsKey($upn) -and
        $SkuInventoryData.LkpCrossPremisesArchive[$upn] -eq $true)
    $archivePositive = ($mailboxArchiveState -ieq 'Active') -or
        ($recipientArchiveState -ieq 'Active') -or
        ($graphArchiveState -in @('True','Yes')) -or
        $crossPremisesArchivePositive
    $archiveAbsenceProven = [bool]$SkuInventoryData.MailboxSweepLoaded -and
        [bool]$SkuInventoryData.RecipientSweepLoaded -and
        -not $archivePositive -and
        ($mailboxArchiveState -ieq 'None') -and
        ($recipientArchiveState -ieq 'None') -and
        ($graphArchiveState -in @('False','No'))
    if ($null -eq $ctx.ArchiveSizeMB -and -not $archiveAbsenceProven) {
        $missingDataSources.Add('ArchiveSize')
    }
    $ctx.MissingDataSources    = $missingDataSources.ToArray()
    $ctx.MissingDataSourcesStr = if ($missingDataSources.Count -gt 0) { $missingDataSources -join "; " } else { "" }

    # ── Workload last-activity history (from ActiveUserDetail) ──
    # Distinguishes a genuine automation/service account (no M365 workload signal EVER
    # recorded) from a real user who has simply gone dormant (workload activity recorded in
    # the past, even though none falls inside the current report window -- e.g. an offboarded
    # employee whose phone still silently refreshes an app token). Sourced from
    # ActiveUserDetail (a core ActivityData report) -- independent of the mailbox-SIZE report
    # (MailboxUsage), which is the source of a separate, tracked hybrid-Exchange gap -- so this
    # figure stays reliable even for a user whose mailbox size is unmeasured. Only asserted
    # when $au itself is present; when ActiveUserDetail has no row for this user at all, all
    # four fields read blank and LastWorkloadActivity is correctly left empty rather than a
    # false "never recorded" claim, since $au's absence is already surfaced separately via
    # MissingDataSources above.
    $workloadDateFields = @(
        @{ Label = 'Exchange';   Raw = if ($au) { $au.'Exchange Last Activity Date' } else { $null } }
        @{ Label = 'Teams';      Raw = if ($au) { $au.'Teams Last Activity Date' } else { $null } }
        @{ Label = 'OneDrive';   Raw = if ($au) { $au.'OneDrive Last Activity Date' } else { $null } }
        @{ Label = 'SharePoint'; Raw = if ($au) { $au.'SharePoint Last Activity Date' } else { $null } }
    )
    $mostRecentWorkloadDt = $null
    $mostRecentWorkloadLabels = [System.Collections.Generic.List[string]]::new()
    foreach ($wdf in $workloadDateFields) {
        if (-not $wdf.Raw) { continue }
        $wDt = [datetime]::MinValue
        if ([datetime]::TryParse([string]$wdf.Raw, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$wDt)) {
            if (-not $mostRecentWorkloadDt -or $wDt -gt $mostRecentWorkloadDt) {
                $mostRecentWorkloadDt = $wDt
                $mostRecentWorkloadLabels.Clear()
                [void]$mostRecentWorkloadLabels.Add($wdf.Label)
            } elseif ($wDt -eq $mostRecentWorkloadDt) {
                [void]$mostRecentWorkloadLabels.Add($wdf.Label)
            }
        }
    }
    $ctx.LastWorkloadActivity           = if ($mostRecentWorkloadDt) { $mostRecentWorkloadDt.ToString('yyyy-MM-dd') } else { "" }
    # Full elapsed days, as for the account's creation date above: [int] alone rounds a fraction. Never below 0, here and for the
    # sign-ins below: a date slightly ahead of this PC's clock would floor to -1 ("-1 days ago").
    $ctx.DaysSinceLastWorkloadActivity   = if ($mostRecentWorkloadDt) { [math]::Max(0, [int][math]::Floor(($Now - $mostRecentWorkloadDt).TotalDays)) } else { "" }
    $ctx.LastWorkloadActivitySource      = if ($mostRecentWorkloadLabels.Count -gt 0) { $mostRecentWorkloadLabels -join '/' } else { "" }

    # ── Mailbox type ──
    $ctx.MailboxType       = if ($SkuInventoryData.LkpMailboxType.ContainsKey($upn)) { $SkuInventoryData.LkpMailboxType[$upn] } else { "" }
    # WHERE the mailbox lives (hybrid on-premises detection). Both contract keys are read
    # defensively: a fixture or trimmed contract that predates the Get-EXORecipient sweep
    # yields RecipientSweepLoaded=$false, so Get-LoaMailboxLocation returns 'Unknown' and every
    # existing consumer keeps its pre-sweep behaviour. Deliberately NOT fail-safe-to-'None':
    # reading a missing sweep as "no mailbox exists" would suppress a genuine hold warning.
    $recipientType = if ($SkuInventoryData.LkpRecipientType -and $SkuInventoryData.LkpRecipientType.ContainsKey($upn)) { $SkuInventoryData.LkpRecipientType[$upn] } else { "" }
    # Graph-sourced contradiction guard. MailboxUsage and EmailActivity only ever have rows
    # for EXCHANGE ONLINE mailboxes, so a positive reading here proves a cloud mailbox exists
    # even if the recipient object says MailUser (a cross-tenant migration remnant, or a
    # cloud-native mail user). Both fields are assigned above (:178, :225).
    $cloudMailboxEvidence = ($ctx.MailboxSizeMB -gt 0) -or ($ctx.EmailTotal -gt 0)
    $ctx.MailboxLocation   = Get-LoaMailboxLocation -MailboxType $ctx.MailboxType -RecipientType $recipientType -SweepLoaded ([bool]$SkuInventoryData.RecipientSweepLoaded) -HasCloudMailboxEvidence $cloudMailboxEvidence
    # An Exchange Online archive on an account with no Exchange Online primary mailbox: the
    # one thing licence removal genuinely endangers for this population, so it gates the
    # hold suppression in Get-HoldDisclosure rather than being suppressed with everything else.
    $ctx.HasCrossPremisesArchive = [bool]($SkuInventoryData.LkpCrossPremisesArchive -and $SkuInventoryData.LkpCrossPremisesArchive.ContainsKey($upn))
    $ctx.IsSharedMailbox   = ($ctx.MailboxType -eq "SharedMailbox")
    $ctx.IsRoomOrEquipment = ($ctx.MailboxType -eq "RoomMailbox" -or $ctx.MailboxType -eq "EquipmentMailbox")
    $ctx.IsLitigationHold  = $SkuInventoryData.LkpLitigationHold.ContainsKey($upn)
    # What that marker was. Left at the class default ('' = no evidence) when the sweep did not see this mailbox
    # or the inventory predates the map: a consumer that asserts preservation needs 'Affirmative'.
    if ($SkuInventoryData.LkpMailboxHoldEvidence -and $SkuInventoryData.LkpMailboxHoldEvidence.ContainsKey($upn)) {
        $holdEvidence = $SkuInventoryData.LkpMailboxHoldEvidence[$upn]
        $ctx.HoldEvidenceState = $holdEvidence.State
        $ctx.HoldEvidenceKinds = [string[]]@($holdEvidence.Kinds)
    }
    $ctx.ArchiveStatus     = if ($SkuInventoryData.LkpArchiveStatus.ContainsKey($upn)) { $SkuInventoryData.LkpArchiveStatus[$upn] } else { "" }
    $ctx.AutoExpandingArchive = if ($SkuInventoryData.LkpAutoExpandingArchive.ContainsKey($upn)) { $SkuInventoryData.LkpAutoExpandingArchive[$upn] } else { $false }
    $ctx.ForwardingTarget  = if ($SkuInventoryData.LkpForwardingTarget.ContainsKey($upn)) { $SkuInventoryData.LkpForwardingTarget[$upn] } else { "" }
    $ctx.DeliverAndForward = if ($SkuInventoryData.LkpDeliverAndForward.ContainsKey($upn)) { $SkuInventoryData.LkpDeliverAndForward[$upn] } else { $false }
    # Classify the forward target as external vs internal so 135-ForwardingMailbox only books
    # the full license as recoverable savings when the "convert to a free Mail Contact" path
    # actually applies (external target). Internal when: the target is an unresolved directory
    # recipient (GUID form of ForwardingAddress -- always an internal object), or its SMTP
    # resolves to a known tenant mailbox (LkpSmtpToUpn). Anything else stays external (miss =
    # external), matching the pre-gate reclaim behaviour for genuinely external forwards.
    $ctx.ForwardingIsExternal = $true
    if ($ctx.ForwardingTarget -ne "") {
        $fwdLower = $ctx.ForwardingTarget.Trim().ToLower()
        $isGuidTarget = $fwdLower -match '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        $resolvesInternal = $SkuInventoryData.LkpSmtpToUpn -and $SkuInventoryData.LkpSmtpToUpn.ContainsKey($fwdLower)
        if ($isGuidTarget -or $resolvesInternal) { $ctx.ForwardingIsExternal = $false }
    }

    # ── Admin roles ──
    $adminRolesStr = ""; $isAdmin = $false
    $lkpAdminRoles = $EntraData.AdminRoles
    $lkpPimEligibleRoles = $EntraData.PimEligibleRoles
    $lkpPimActiveRoles   = $EntraData.PimActiveRoles

    if ($lkpAdminRoles.ContainsKey($upn)) {
        $adminRolesStr = ($lkpAdminRoles[$upn] | Sort-Object) -join ", "
        $isAdmin = $true
    }
    if (-not $isAdmin -and $lkpPimEligibleRoles -and $lkpPimEligibleRoles.ContainsKey($upn)) {
        $isAdmin = $true
        if (-not $adminRolesStr -and $lkpPimEligibleRoles[$upn]) {
            $adminRolesStr = ($lkpPimEligibleRoles[$upn] | Sort-Object) -join ", "
            $adminRolesStr = "$adminRolesStr (PIM-eligible)"
        }
    }
    $ctx.AdminRoles = $adminRolesStr
    $ctx.IsAdmin    = $isAdmin

    # Admin display (filter GUIDs)
    $adminRolesDisplayStr = if ($adminRolesStr) {
        $displayParts = @($adminRolesStr -split ',\s*' | Where-Object { $_ -notmatch '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' })
        if ($displayParts.Count -gt 0) { $displayParts -join ', ' } else { '' }
    } else { '' }
    $ctx.AdminRolesDisplay = $adminRolesDisplayStr

    # Low-privilege admin detection
    $ctx.IsLowPrivAdmin = $false
    if ($isAdmin) {
        $highPrivRoles = $SkuInventoryData.HighPrivRoles
        $userAllRoles = [System.Collections.Generic.List[string]]::new()
        if ($lkpAdminRoles.ContainsKey($upn)) { foreach ($r in $lkpAdminRoles[$upn]) { $userAllRoles.Add($r) } }
        if ($lkpPimEligibleRoles -and $lkpPimEligibleRoles.ContainsKey($upn)) { foreach ($r in $lkpPimEligibleRoles[$upn]) { $userAllRoles.Add($r) } }
        if ($lkpPimActiveRoles -and $lkpPimActiveRoles.ContainsKey($upn)) { foreach ($r in $lkpPimActiveRoles[$upn]) { $userAllRoles.Add($r) } }
        $hasHighPriv = $false
        foreach ($r in $userAllRoles) {
            if ($highPrivRoles.Contains($r) -or $r -match '^[0-9a-fA-F-]{36}$') { $hasHighPriv = $true; break }
        }
        if (-not $hasHighPriv -and $userAllRoles.Count -gt 0) { $ctx.IsLowPrivAdmin = $true }
    }
    $ctx.AdminPrivilegeLevel = if ($isAdmin -and -not $ctx.IsLowPrivAdmin) { "High" } elseif ($ctx.IsLowPrivAdmin) { "Low" } else { "" }

    # Audit finding 07: an admin role whose holders are not all known (an unread role group, an interrupted member list, a failed role read)
    # could apply to this account. A known high-privilege admin has nothing left to learn; everyone else carries the token(s), and a card that
    # needs a confirmed non-admin account stands down on them (Helpers' Test-LoaAdminStatusUnresolved). IsAdmin is NOT set: unknown is not admin.
    if (-not ($isAdmin -and -not $ctx.IsLowPrivAdmin)) {
        $heldRoles07 = if ($lkpAdminRoles -is [System.Collections.IDictionary] -and $lkpAdminRoles.ContainsKey($upn)) { @($lkpAdminRoles[$upn]) } else { @() }
        $roleCertainty = Get-LoaAdminRoleCertainty -EntraData $EntraData -HeldRoles $heldRoles07 -HighPrivRoles $SkuInventoryData.HighPrivRoles
        if ($roleCertainty.Unresolved) {
            $ctx.MissingDataSources += (Get-LoaRoleEvidenceToken -Kind Admin)
            if ($roleCertainty.HighPrivUnresolved) { $ctx.MissingDataSources += (Get-LoaRoleEvidenceToken -Kind HighPrivAdmin) }
            $ctx.MissingDataSourcesStr = ($ctx.MissingDataSources -join "; ")
        }
    }

    # ── PIM ──
    $ctx.PimEligibleRoles = if ($lkpPimEligibleRoles -and $lkpPimEligibleRoles.ContainsKey($upn)) { (@($lkpPimEligibleRoles[$upn]) | Sort-Object) -join "; " } else { "" }
    $ctx.PimActiveRoles   = if ($lkpPimActiveRoles -and $lkpPimActiveRoles.ContainsKey($upn)) { (@($lkpPimActiveRoles[$upn]) | Sort-Object) -join "; " } else { "" }

    # ── Sign-in activity ──
    $ctx.SignInDataLoaded = $SkuInventoryData.SignInDataLoaded
    $lastSignIn = ""; $daysSinceSignIn = ""; $isDormant = $false
    $lastNonInteractiveSignIn = ""; $daysSinceNonInteractive = ""; $hasRecentNonInteractive = $false

    if ($SkuInventoryData.LkpSignIn.ContainsKey($upn)) {
        $sia = $SkuInventoryData.LkpSignIn[$upn]
        # Graph sign-in timestamps are ISO-8601 UTC -- parse culture-invariant so a
        # non-en-US PowerShell session reads them identically to a European one.
        $rawSignIn = $sia['lastSignInDateTime']
        if ($rawSignIn) {
            $signInDt = [datetime]::Parse([string]$rawSignIn, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
            $lastSignIn = $signInDt.ToString("yyyy-MM-dd")
            # Full elapsed days: rounded, 29.5 days read as 30 and made the account dormant up to twelve hours early.
            $daysSinceSignIn = [math]::Max(0, [int][math]::Floor(($Now - $signInDt).TotalDays))
            $isDormant = ($daysSinceSignIn -ge $Thresholds.InactiveSignInDays)
        }
        $rawNonInteractive = $sia['lastNonInteractiveSignInDateTime']
        if ($rawNonInteractive) {
            $niDt = [datetime]::Parse([string]$rawNonInteractive, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
            $lastNonInteractiveSignIn = $niDt.ToString("yyyy-MM-dd")
            $daysSinceNonInteractive  = [math]::Max(0, [int][math]::Floor(($Now - $niDt).TotalDays))
            $hasRecentNonInteractive  = ($daysSinceNonInteractive -lt $Thresholds.InactiveSignInDays)
        }
    }
    $ctx.LastSignIn                = $lastSignIn
    $ctx.DaysSinceSignIn           = $daysSinceSignIn
    $ctx.IsDormant                 = $isDormant
    $ctx.LastNonInteractiveSignIn  = $lastNonInteractiveSignIn
    $ctx.DaysSinceNonInteractive   = $daysSinceNonInteractive
    $ctx.HasRecentNonInteractive   = $hasRecentNonInteractive

    # ── CA / Risk policies ──
    $ctx.CaPolicies  = ""
    $ctx.RiskPolicies = ""
    $ctx.MatchedScopedCaPolicy   = $false
    $ctx.MatchedScopedRiskPolicy = $false
    # CA/Risk policy matching happens in the per-user loop (too complex for context builder)
    # These will be populated by the orchestrator before scenario evaluation

    # ── MDO coverage ──
    $ctx.MdoPolicyCoverage    = ""
    $ctx.MdoPolicySummary     = ""
    $ctx.MdoCoverageNonBuiltIn = $false
    $ctx.MdoSharedDomainOk    = $true
    $ctx.MdoUpnNote           = ""
    # MDO coverage computation happens in the per-user loop (references parent-scope MDO data)

    # ── Per-user cost ──
    $userSkuList = @($assignedSkus -split ";\s*" | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -ne "[UNLICENSED]" -and $_ -ne "[NOT IN DIRECTORY]" })
    $ctx.SkuList = $userSkuList
    # A phone resource account is the Teams Phone resource licence beside nothing paid. "Paid" is
    # the run's one predicate: a co-held licence that Test-SkuRecognisedFree reads as free (an
    # explicit 0.00 row, a trial or free sign-up part number, a product name that says Trial, Free
    # or Viral) does not make the account anything else. Owner ruling 2026-10-09: an unpriced trial
    # counts as $0 / free. Read against the catalogue GIVEN (PR #348's rule: never the module-scope
    # one), so a catalogue whose price list was not read recognises nothing as free.
    $ctx.IsPhoneResource = ($userSkuList -contains "PHONESYSTEM_VIRTUALUSER" -and @($userSkuList | Where-Object { -not (Test-SkuRecognisedFree -Sku $_ -SkuData $SkuData) -and $_ -ne "PHONESYSTEM_VIRTUALUSER" }).Count -eq 0)
    $ctx.HasCpcEnterprise = @($userSkuList | Where-Object { Test-CpcEnterpriseSku $_ }).Count -gt 0

    # AnnualCost / MonthlyCost are the ASSESSABLE cost, and two kinds of held part number stay out of them.
    #  - A TENANT-LEVEL subscription (Test-SkuIsTenantLevel) is a tenant cost: its price is per unit for the
    #    whole tenant, and one holder's row that carried a 1,473.00 plan booked the whole subscription on that
    #    account's removal card (the review of PR #356). It enters NO per-user figure; SummaryEngine counts
    #    it once, in the tenant's spend.
    #  - A Dynamics 365 APP licence (Test-SkuIsUnassessedApp) is real spend the audit cannot assess: it
    #    collects no Dynamics usage, so a whole-account card that rests on Microsoft 365 activity alone would
    #    book the licence of someone who works only in Dynamics. Its price goes to UnassessedAnnualCost
    #    (CSV column 'Unassessed Licence Cost (EUR)'), which the tenant's spend counts and no card books.
    # Every other part number is summed exactly as before. The subscription list (when the inventory
    # carries one) lets a subscription the tenant owns as a whole (AppliesTo 'Company') count as
    # tenant-level beside the catalogue's own list; without it the catalogue list alone decides.
    $subscribedForCost = $null
    if ($SkuInventoryData.ContainsKey('SubscribedSkus')) { $subscribedForCost = $SkuInventoryData['SubscribedSkus'] }
    [decimal]$userMonthlyCost = 0
    [decimal]$userUnassessedMonthly = 0
    $unassessedSkus = [System.Collections.Generic.List[string]]::new()
    foreach ($sku in $userSkuList) {
        if (Test-SkuIsTenantLevel -Sku $sku -SubscribedSkus $subscribedForCost -SkuData $SkuData) { continue }
        if (Test-SkuIsUnassessedApp -Sku $sku -SubscribedSkus $subscribedForCost -SkuData $SkuData) {
            $userUnassessedMonthly += Get-SkuMonthlyPrice $sku
            $unassessedSkus.Add($sku)
            continue
        }
        $userMonthlyCost += Get-SkuMonthlyPrice $sku
    }
    $ctx.AnnualCost  = [math]::Round($userMonthlyCost * 12, 2)
    $ctx.MonthlyCost = [math]::Round($userMonthlyCost, 2)
    $ctx.UnassessedAnnualCost = [math]::Round($userUnassessedMonthly * 12, 2)
    $ctx.UnassessedSkus = [string[]]@($unassessedSkus)

    # License friendly names
    if ($ctx.IsLicensed) {
        $friendlyNames = foreach ($sku in ($assignedSkus -split ";\s*")) { Resolve-SkuFriendlyName $sku.Trim() }
        $ctx.LicenseFriendly = ($friendlyNames | Sort-Object) -join "; "
    } else {
        $ctx.LicenseFriendly = $assignedSkus
    }

    # Unknown SKUs: the catalogue holds no DATA about them (a price row, a suite row or a capability
    # profile -- Test-SkuUnderstood) and they are not recognised free (Test-SkuRecognisedFree), both
    # through Get-LoaUnknownSkus. A display name alone does not count as data: 407 named part numbers
    # have no price row and 393 of those no suite row or profile either, so a name says what Microsoft
    # calls a licence and nothing about what it costs or provides. A recognised-free licence is not
    # unknown: an explicit 0.00 row never was, and an unpriced trial counts as $0 / free by the
    # owner's ruling (2026-10-09), so it must not make 070 hedge a paid duplicate beside it.
    $ctx.UnknownSkus  = @(Get-LoaUnknownSkus -SkuList $userSkuList -SkuData $SkuData)
    $ctx.HasUnknownSku = $ctx.UnknownSkus.Count -gt 0

    # ── License assignment path & overlap detection ──
    $licAssignment = if ($SkuInventoryData.LkpLicAssignment.ContainsKey($upn)) { $SkuInventoryData.LkpLicAssignment[$upn] } else { $null }
    if ($licAssignment) {
        $directSkus = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $groupSkus  = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $groupNames = [System.Collections.Generic.List[string]]::new()
        # Per-SKU group attribution, feeding ctx.LicenseGroupsBySku. A PowerShell @{} keys
        # case-insensitively, matching the two HashSets above, so a lookup by 'POWER_BI_PRO'
        # answers whatever spelling the assignment state carried.
        $skuGroupNames = @{}
        $errorStates = [System.Collections.Generic.List[string]]::new()
        $overlapPartNums = [System.Collections.Generic.List[string]]::new()
        $mostRecentLicChange = [datetime]::MinValue   # max lastUpdatedDateTime across states

        foreach ($las in $licAssignment) {
            $skuId     = $las['skuId']
            $partNum   = if ($SkuInventoryData.SkuIdToPartNumber.ContainsKey($skuId)) { $SkuInventoryData.SkuIdToPartNumber[$skuId] } else { $skuId }
            $assignedBy = $las['assignedByGroup']
            $state     = $las['state']
            $errorCode = $las['error']

            # licenseAssignmentState.lastUpdatedDateTime (ISO 8601 UTC) -- the most recent
            # across a user's assignment states approximates when their licensing last
            # changed. Feeds scenario 271's 14-day grace guard so freshly-licensed users
            # are not flagged NEVER_ACTIVATED before they have had time to sign in.
            # CAVEAT: it reflects the most recent STATE CHANGE (e.g. a disabled-plan toggle),
            # not the original assignment time -- a recent bulk admin operation can make a
            # long-tenured license look fresh and SUPPRESS a valid NEVER_ACTIVATED finding
            # (a false negative, the safe failure mode for an advisory tool). Graph does not
            # expose first-assignment time, so this is the best available signal.
            $luRaw = $las['lastUpdatedDateTime']
            if ($luRaw) {
                $luDt = [datetime]::MinValue
                if ([datetime]::TryParse([string]$luRaw, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$luDt)) {
                    if ($luDt -gt $mostRecentLicChange) { $mostRecentLicChange = $luDt }
                }
            }

            if ($errorCode -and $errorCode -ne 'None') {
                $errorStates.Add("$partNum`: $errorCode")
            }

            if ($assignedBy) {
                [void]$groupSkus.Add($partNum)
                $gName = if ($SkuInventoryData.GroupNameCache.ContainsKey($assignedBy)) { $SkuInventoryData.GroupNameCache[$assignedBy] } else { $assignedBy }
                if (-not $groupNames.Contains($gName)) { $groupNames.Add($gName) }
                # Same $gName, so a name the cache could not resolve is carried as the raw id
                # here too -- Get-LicenseGroupNote renders that state as an unnamed group
                # rather than printing a bare GUID as if it were a name.
                if (-not $skuGroupNames.ContainsKey($partNum)) { $skuGroupNames[$partNum] = [System.Collections.Generic.List[string]]::new() }
                if (-not $skuGroupNames[$partNum].Contains($gName)) { $skuGroupNames[$partNum].Add($gName) }
            } else {
                [void]$directSkus.Add($partNum)
            }
        }

        # Determine assignment path
        $hasDirect = $directSkus.Count -gt 0
        $hasGroup  = $groupSkus.Count -gt 0
        $ctx.LicenseAssignmentPath = if ($hasDirect -and $hasGroup) { "Both" } elseif ($hasGroup) { "Group" } else { "Direct" }

        # Detect direct+group overlap (same SKU assigned both ways)
        foreach ($sku in $directSkus) {
            if ($groupSkus.Contains($sku)) {
                $overlapPartNums.Add($sku)
            }
        }
        $ctx.HasOverlap = ($overlapPartNums.Count -gt 0)
        $ctx.OverlappingPartNums = $overlapPartNums
        $ctx.OverlappingSkus = if ($overlapPartNums.Count -gt 0) {
            ($overlapPartNums | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
        } else { "" }
        # Audit finding 33: the overlap above is descriptive. Which of those direct assignments can be
        # REMOVED is proven separately, from the same rows, by Get-LoaRemovableDirectLicense: a healthy,
        # named group must keep every plan the direct assignment enables. Walked in the overlap's own
        # order and spelling, so the removable list is always a subset of OverlappingPartNums.
        $removableByPart = Get-LoaRemovableDirectLicense -AssignmentStates $licAssignment -SkuIdToPartNumber $SkuInventoryData['SkuIdToPartNumber'] -GroupNameCache $SkuInventoryData['GroupNameCache']
        $removablePartNums = [System.Collections.Generic.List[string]]::new()
        $removableGroups = @{}
        foreach ($sku in $overlapPartNums) {
            if ($sku -and $removableByPart.ContainsKey($sku)) {
                $removablePartNums.Add($sku)
                $removableGroups[$sku] = [string[]]@($removableByPart[$sku])
            }
        }
        $ctx.RemovableDirectPartNums = $removablePartNums
        $ctx.RemovableDirectGroupsBySku = $removableGroups
        $ctx.RemovableDirectSkus = if ($removablePartNums.Count -gt 0) {
            ($removablePartNums | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
        } else { "" }
        $ctx.LicenseGroups = ($groupNames | Sort-Object) -join "; "
        # Sort-Object, deliberately the same sort as LicenseGroups above: the two must not
        # disagree about the order of the same names on the same card.
        $bySku = @{}
        foreach ($gk in $skuGroupNames.Keys) { $bySku[$gk] = [string[]]@($skuGroupNames[$gk] | Sort-Object) }
        $ctx.LicenseGroupsBySku = $bySku
        $ctx.LicenseErrors = ($errorStates | Sort-Object) -join "; "
        if ($mostRecentLicChange -gt [datetime]::MinValue) {
            $ctx.LastLicenseChange = $mostRecentLicChange.ToString('yyyy-MM-dd')
        }
    } else {
        $ctx.LicenseAssignmentPath = "Direct"
        $ctx.HasOverlap = $false
        $ctx.OverlappingPartNums = [System.Collections.Generic.List[string]]::new()
        $ctx.OverlappingSkus = ""
        $ctx.RemovableDirectPartNums = [System.Collections.Generic.List[string]]::new()
        $ctx.RemovableDirectGroupsBySku = @{}
        $ctx.RemovableDirectSkus = ""
        $ctx.LicenseGroups = ""
        $ctx.LicenseGroupsBySku = @{}
        $ctx.LicenseErrors = ""
    }

    # Per-licence state evidence: the SAME licenseAssignmentStates rows the loop above walks, read per held
    # part number instead of folded into the one account-wide maximum that LastLicenseChange keeps. A card
    # about ONE add-on needs that licence's own date: the account-wide maximum defers a licence assigned
    # long ago whenever any other licence on the account changed lately, and releases a new one that sits
    # beside an old neighbour. The map is empty (never $null) for an account with no rows. Its clock is the
    # injected $Now as a UTC instant (Local converts, Unspecified is read as UTC), stored beside the map so
    # a reader never needs a clock of its own. The part-number map goes in through its indexer: a fixture
    # without that key reads $null here instead of throwing under a caller's StrictMode.
    $licStateAsOf = if ($Now.Kind -eq [System.DateTimeKind]::Local) { $Now.ToUniversalTime() } else { [datetime]::SpecifyKind($Now, [System.DateTimeKind]::Utc) }
    $ctx.LicenseStateAsOfUtc = $licStateAsOf
    $ctx.LicenseStateBySku = Get-LoaLicenseStateEvidence -AssignmentStates $licAssignment -SkuIdToPartNumber $SkuInventoryData['SkuIdToPartNumber'] -AsOfUtc $licStateAsOf

    # ── Effective entitlements ──
    # Per licence when the inventory says which licence has a plan off (2026-10-03,
    # Get-LoaEffectiveSkuSet): a row loses only what its own licence has switched off.
    $disabledPlans = if ($SkuInventoryData.UserDisabledPlansMap.ContainsKey($upn)) { $SkuInventoryData.UserDisabledPlansMap[$upn] } else { $null }
    $licenseOffTokens = $null
    $licenseOffMap = $SkuInventoryData.UserLicenseOffTokensMap
    if ($licenseOffMap -is [System.Collections.IDictionary] -and $licenseOffMap.Contains($upn)) { $licenseOffTokens = $licenseOffMap[$upn] }
    $effectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $userSkuList -SuiteIncludes $SkuData.SuiteIncludes -DisabledPlans $disabledPlans -LicenseOffTokens $licenseOffTokens
    $ctx.EffectiveSkuSet = $effectiveSkuSet

    # Entitlement flags
    #
    # BF-047a (owner decision, 2026-08-17): the four-token read alone answered "yes, a
    # mailbox" for a Microsoft 365 F1 holder, whose bundle carries EXCHANGEDESKLESS for
    # calendar and free/busy ONLY -- planCapabilities.M365_F1.ExchangeTier is 'CalendarOnly'.
    # Three scenarios believed it: 170 warned about a mailbox quota, 210 booked a reclaim
    # figure for an "over-licensed archive", 280 observed low email volume -- all about a
    # mailbox the account never had.
    #
    # AND-shaped, not replaced, and that is the point: the token half is what respects the
    # disabled-plan filtering applied when suiteIncludes is expanded just above (a suite with
    # Exchange switched off contributes no token at all), while Test-SkuGrantsMailbox adds the
    # capability-profile override the tokens cannot express. So this can only ever NARROW --
    # the real Exchange Online Kiosk SKU, Microsoft 365 F3 (SPE_F1, a genuine 2 GB mailbox)
    # and every ordinary suite are unchanged.
    $hasExchangeToken = ($effectiveSkuSet.Contains("EXCHANGESTANDARD") -or $effectiveSkuSet.Contains("EXCHANGEENTERPRISE") -or
                         $effectiveSkuSet.Contains("EXCHANGEDESKLESS") -or $effectiveSkuSet.Contains("EXCHANGE_S_DESKLESS"))
    $ctx.HasExchangeEntitlement = ($hasExchangeToken -and
                                   @($userSkuList | Where-Object { Test-SkuGrantsMailbox -Sku $_ -SkuData $SkuData }).Count -gt 0)
    $ctx.HasTeamsEntitlement = $effectiveSkuSet.Contains("TEAMS1")

    # ── Capabilities ──
    $ctx.Capabilities = Merge-UserCapabilities -SkuList $userSkuList

    # ── Intune managed devices ──
    $ctx.ManagedDeviceCount = if ($EntraData.ManagedDeviceCount -and $EntraData.ManagedDeviceCount.ContainsKey($upn)) { $EntraData.ManagedDeviceCount[$upn] } else { 0 }
    if ($EntraData.ManagedDevices -and $EntraData.ManagedDevices.ContainsKey($upn)) {
        $_md = $EntraData.ManagedDevices[$upn]
        $ctx.ManagedDeviceOldestSync        = $_md.OldestSync
        $ctx.ManagedDeviceNewestSync        = $_md.NewestSync
        $ctx.ManagedDeviceStaleCount        = [int]$_md.StaleCount
        $ctx.ManagedDeviceNeverSyncedCount  = [int]$_md.NeverSyncedCount
    }

    # ── Cloud PC ──
    $ctx.CpcUsageHours      = if ($SkuInventoryData.LkpCloudPcUsageHours.ContainsKey($upn)) { $SkuInventoryData.LkpCloudPcUsageHours[$upn] } else { $null }
    $ctx.CpcDaysSinceSignIn = if ($SkuInventoryData.LkpCloudPcDaysSinceSignIn.ContainsKey($upn)) { $SkuInventoryData.LkpCloudPcDaysSinceSignIn[$upn] } else { $null }
    $ctx.CpcNeverSignedIn   = if ($SkuInventoryData.LkpCloudPcNeverSignedIn.ContainsKey($upn)) { $SkuInventoryData.LkpCloudPcNeverSignedIn[$upn] } else { $false }
    $ctx.CpcStatus          = if ($SkuInventoryData.LkpCloudPcStatus.ContainsKey($upn)) { $SkuInventoryData.LkpCloudPcStatus[$upn] } else { "" }

    # ── Copilot ──
    $ctx.CopilotUsage = $Lookups.CopilotUsage[$upn]

    # ── Activity flag (computed from workload totals + platform usage) ──
    $ctx.HasAnyActivity = ($ctx.EmailTotal -gt 0 -or $ctx.TeamsTotal -gt 0 -or
                           $ctx.ODTotal -gt 0 -or $ctx.SPTotal -gt 0 -or
                           $ctx.UsesDesktop -or $ctx.UsesWeb -or $ctx.UsesMobile -or
                           $ctx.TeamsUsesDesktop -or $ctx.TeamsUsesWeb -or $ctx.TeamsUsesMobile)

    # ── Context build summary (DEBUG) ──
    $missingStr = if ($ctx.MissingDataSources.Count -gt 0) { " missing=[$($ctx.MissingDataSourcesStr)]" } else { "" }
    $adminStr   = if ($ctx.IsAdmin) { " admin=$($ctx.AdminPrivilegeLevel)" } else { "" }
    $mbxStr     = if ($ctx.MailboxType) { " mbx=$($ctx.MailboxType)" } else { "" }
    $overlapStr = if ($ctx.HasOverlap) { " OVERLAP=$($ctx.OverlappingSkus)" } else { "" }
    $dormantStr = if ($ctx.IsDormant) { " DORMANT(days=$($ctx.DaysSinceSignIn))" } else { "" }
    Write-Log "  [$upn] Context: licensed=$($ctx.IsLicensed) cost=$([char]0x20AC)$($ctx.AnnualCost.ToString('N2')) skus=$($ctx.AssignedSkus) activity=$($ctx.HasAnyActivity) email=$($ctx.EmailTotal) teams=$($ctx.TeamsTotal) od=$($ctx.ODTotal) sp=$($ctx.SPTotal)$adminStr$mbxStr$overlapStr$dormantStr$missingStr" -Level DEBUG

    # ── Per-user accumulators (initialized, populated during scenario evaluation) ──
    $ctx.EstimatedSavings  = 0
    $ctx.EstimatedCompCost = 0
    $ctx.DupAnnualWaste    = 0
    $ctx.Tier1Savings      = $false

    return $ctx
}

Export-ModuleMember -Function Build-UserContext
