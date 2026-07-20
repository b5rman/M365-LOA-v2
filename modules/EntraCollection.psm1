# EntraCollection.psm1 - Entra ID data collection
# Extracted from M365-LOA.ps1 lines 2771-3293
# Contains: PIM eligible/active roles, admin role assignments, Conditional Access
#           policies (risk-based P2 + general P1), Intune managed devices.

function Get-EntraData {
    <#
    .SYNOPSIS
        Collects Entra ID data: PIM roles, admin roles, CA policies, Intune devices.
    .PARAMETER SkuInventoryData
        Hashtable from Get-TenantSkuInventory (needs IdToUpn, LkpUserObj, etc.).
    .PARAMETER SkippedWarnings
        Skipped data warnings list.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [hashtable]$SkuInventoryData,
        [System.Collections.Generic.List[string]]$SkippedWarnings
    )

    $idToUpn = $SkuInventoryData.IdToUpn

    $lkpPimEligibleRoles    = @{}
    $lkpPimActiveRoles      = @{}
    $riskPoliciesIncludeAll = [System.Collections.Generic.List[hashtable]]::new()
    $riskPoliciesScoped     = [System.Collections.Generic.List[hashtable]]::new()
    $caPoliciesIncludeAll   = [System.Collections.Generic.List[hashtable]]::new()
    $caPoliciesScoped       = [System.Collections.Generic.List[hashtable]]::new()

    function Add-ToHashSetLookup {
        param([hashtable]$Lookup, [string]$Key, [string]$Value)
        if (-not $Key -or -not $Value) { return }
        if (-not $Lookup.ContainsKey($Key)) {
            $Lookup[$Key] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        }
        [void]$Lookup[$Key].Add($Value)
    }

    # ── Role definitions ──
    Write-Host "`n[8b/12] Detecting Entra feature usage signals (PIM & CA) ..." -ForegroundColor Cyan
    Write-Log "[8b/12] Detecting Entra feature usage signals"

    $roleDefName = @{}
    try {
        $uri = "https://graph.microsoft.com/v1.0/roleManagement/directory/roleDefinitions?`$select=id,displayName"
        while ($uri) {
            $resp = Invoke-GraphWithRetry -Method GET -Uri $uri
            if (-not $resp) { break }
            foreach ($rd in $resp['value']) {
                $rdId = $rd['id']; $rdName = $rd['displayName']
                if ($rdId -and $rdName) { $roleDefName[$rdId] = $rdName }
            }
            $uri = $resp['@odata.nextLink']
        }
    } catch {
        Write-Log "Role definitions retrieval failed" -Level ERROR -ErrorRecord $_
        Write-Warning "  Could not retrieve role definitions: $($_.Exception.Message)"
    }

    # ── PIM role eligibility / assignment ──
    $pimDataLoaded = $false
    try {
        function Resolve-PimPrincipal {
            param([string]$PrincipalId, [string]$MemberType)
            if ($idToUpn.ContainsKey($PrincipalId)) { return @($idToUpn[$PrincipalId]) }
            $members = Resolve-GroupMembersWithCache -GroupId $PrincipalId -NoCircuitBreaker
            return @($members)
        }

        # Eligibility schedule instances
        $uri = "https://graph.microsoft.com/v1.0/roleManagement/directory/roleEligibilityScheduleInstances?`$select=principalId,roleDefinitionId,memberType&`$top=999"
        while ($uri) {
            $resp = Invoke-GraphWithRetry -Method GET -Uri $uri
            if (-not $resp) { break }
            foreach ($inst in $resp['value']) {
                $principalId = $inst['principalId']; if (-not $principalId) { continue }
                $rid = $inst['roleDefinitionId']
                $roleName = if ($rid -and $roleDefName.ContainsKey($rid)) { $roleDefName[$rid] } else { $rid }
                $resolvedUpns = Resolve-PimPrincipal -PrincipalId $principalId -MemberType $inst['memberType']
                foreach ($pimUpn in $resolvedUpns) { Add-ToHashSetLookup -Lookup $lkpPimEligibleRoles -Key $pimUpn -Value $roleName }
            }
            $uri = $resp['@odata.nextLink']
        }

        # Assignment schedule instances (only Activated)
        $uri = "https://graph.microsoft.com/v1.0/roleManagement/directory/roleAssignmentScheduleInstances?`$select=principalId,roleDefinitionId,assignmentType,memberType&`$top=999"
        while ($uri) {
            $resp = Invoke-GraphWithRetry -Method GET -Uri $uri
            if (-not $resp) { break }
            foreach ($inst in $resp['value']) {
                if ($inst['assignmentType'] -ne 'Activated') { continue }
                $principalId = $inst['principalId']; if (-not $principalId) { continue }
                $rid = $inst['roleDefinitionId']
                $roleName = if ($rid -and $roleDefName.ContainsKey($rid)) { $roleDefName[$rid] } else { $rid }
                $resolvedUpns = Resolve-PimPrincipal -PrincipalId $principalId -MemberType $inst['memberType']
                foreach ($pimUpn in $resolvedUpns) { Add-ToHashSetLookup -Lookup $lkpPimActiveRoles -Key $pimUpn -Value $roleName }
            }
            $uri = $resp['@odata.nextLink']
        }

        $pimDataLoaded = $true
        Write-Host "  PIM eligible: $($lkpPimEligibleRoles.Count) user(s); Active: $($lkpPimActiveRoles.Count) user(s)." -ForegroundColor Green
    } catch {
        Write-Log "PIM not available (requires Entra P2)" -Level WARN -ErrorRecord $_
        Write-Host "  PIM not available (requires Entra ID P2) - skipping." -ForegroundColor DarkGray
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("PIM role schedule instances - requires Entra ID P2") }
    }

    # ── [8/12] Admin role assignments ──
    Write-Host "`n[8/12] Fetching admin role assignments ..." -ForegroundColor Cyan
    Write-Log "[8/12] Fetching admin role assignments"
    $lkpAdminRoles = @{}
    $lkpRoleTemplateMembers = @{}
    $adminRolesLoaded = $false
    try {
        $directoryRoles = @(Get-MgDirectoryRole -All)
        foreach ($role in $directoryRoles) {
            $members = @(Get-MgDirectoryRoleMember -DirectoryRoleId $role.Id -All)
            $rtId = $role.RoleTemplateId
            if ($rtId -and -not $lkpRoleTemplateMembers.ContainsKey($rtId)) {
                $lkpRoleTemplateMembers[$rtId] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            }
            foreach ($member in $members) {
                try {
                    $odataType = $null
                    if ($member.AdditionalProperties -and $member.AdditionalProperties.ContainsKey('@odata.type')) {
                        $odataType = $member.AdditionalProperties['@odata.type']
                    }
                    if ($odataType -and $odataType -ne '#microsoft.graph.user') { continue }
                    $memberUpn = $null
                    if ($member.AdditionalProperties -and $member.AdditionalProperties.ContainsKey('userPrincipalName')) {
                        $memberUpn = $member.AdditionalProperties['userPrincipalName']
                    }
                    if ($memberUpn) {
                        $memberUpnKey = $memberUpn.ToString().Trim().ToLower()
                        if (-not $lkpAdminRoles.ContainsKey($memberUpnKey)) {
                            $lkpAdminRoles[$memberUpnKey] = [System.Collections.Generic.List[string]]::new()
                        }
                        $lkpAdminRoles[$memberUpnKey].Add($role.DisplayName)
                        if ($rtId) { [void]$lkpRoleTemplateMembers[$rtId].Add($memberUpnKey) }
                    }
                } catch {
                    # This feeds admin classification (110/060/etc. treat a role holder as
                    # privileged) -- a silently swallowed per-member parse failure would
                    # under-count admins with no trace in the log. Non-fatal: continue to
                    # the next member/role.
                    Write-Log "Admin role member parse failed for role '$($role.DisplayName)' (member skipped)" -Level WARN -ErrorRecord $_
                }
            }
        }
        $adminRolesLoaded = $true
        Write-Host "  $($lkpAdminRoles.Count) user(s) with admin roles." -ForegroundColor Green
    } catch {
        Write-Log "Admin role assignments retrieval failed" -Level ERROR -ErrorRecord $_
        Write-Warning "  Could not retrieve admin roles: $($_.Exception.Message)"
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Admin role assignments - $($_.Exception.Message)") }
    }

    # ── Conditional Access policies ──
    $caDataLoaded = $false
    try {
        function Get-GroupUserUpns {
            param([string]$GroupId)
            return ,(Resolve-GroupMembersWithCache -GroupId $GroupId)
        }

        function New-UpnHashSet { return ,[System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }

        function Add-UpnsFromUserIds {
            param([System.Collections.Generic.HashSet[string]]$Set, $UserIds)
            foreach ($id in @($UserIds)) {
                if (-not $id) { continue }; $s = $id.ToString()
                if ($s -match '^[0-9a-fA-F-]{36}$' -and $idToUpn.ContainsKey($s)) { [void]$Set.Add($idToUpn[$s].ToLower()) }
            }
        }
        function Add-UpnsFromRoleIds {
            param([System.Collections.Generic.HashSet[string]]$Set, $RoleIds)
            foreach ($rid in @($RoleIds)) {
                if (-not $rid) { continue }; $s = $rid.ToString()
                if ($s -notmatch '^[0-9a-fA-F-]{36}$') { continue }
                if ($lkpRoleTemplateMembers.ContainsKey($s)) { foreach ($u in $lkpRoleTemplateMembers[$s]) { [void]$Set.Add($u) } }
            }
        }
        function Add-UpnsFromGroupIds {
            param([System.Collections.Generic.HashSet[string]]$Set, $GroupIds)
            foreach ($gid in @($GroupIds)) {
                if (-not $gid) { continue }; $s = $gid.ToString()
                if ($s -notmatch '^[0-9a-fA-F-]{36}$') { continue }
                $members = Get-GroupUserUpns -GroupId $s
                foreach ($mUpn in $members) { [void]$Set.Add($mUpn) }
            }
        }

        $uri = "https://graph.microsoft.com/v1.0/identity/conditionalAccess/policies?`$top=200"
        $riskPolicyCount = 0; $caPolicyCount = 0

        while ($uri) {
            $resp = Invoke-GraphWithRetry -Method GET -Uri $uri
            if (-not $resp) { break }
            $policies = $resp['value']; if (-not $policies) { break }
            foreach ($p in $policies) {
                try {
                    $polState = $p['state']; if ($polState -ne 'enabled') { continue }
                    $conds = $p['conditions']; if (-not $conds) { continue }
                    $polName = if ($p['displayName']) { $p['displayName'] } else { $p['id'] }
                    $usersCond = $conds['users']; if (-not $usersCond) { continue }

                    $includeUsers  = @(if ($usersCond['includeUsers'])  { $usersCond['includeUsers'] }  else { @() })
                    $excludeUsers  = @(if ($usersCond['excludeUsers'])  { $usersCond['excludeUsers'] }  else { @() })
                    $includeGroups = @(if ($usersCond['includeGroups']) { $usersCond['includeGroups'] } else { @() })
                    $excludeGroups = @(if ($usersCond['excludeGroups']) { $usersCond['excludeGroups'] } else { @() })
                    $includeRoles  = @(if ($usersCond['includeRoles'])  { $usersCond['includeRoles'] }  else { @() })
                    $excludeRoles  = @(if ($usersCond['excludeRoles'])  { $usersCond['excludeRoles'] }  else { @() })

                    $excluded = New-UpnHashSet
                    Add-UpnsFromUserIds  -Set $excluded -UserIds $excludeUsers
                    Add-UpnsFromGroupIds -Set $excluded -GroupIds $excludeGroups
                    Add-UpnsFromRoleIds  -Set $excluded -RoleIds $excludeRoles

                    $targetsAll = ($includeUsers -contains "All")

                    # Guest / external-user CA scope. Graph exposes this granular targeting via
                    # users.includeGuestsOrExternalUsers / excludeGuestsOrExternalUsers (each a
                    # {guestOrExternalUserTypes; externalTenants} object), distinct from the legacy
                    # "GuestsOrExternalUsers" string token inside includeUsers/excludeUsers. A
                    # non-empty, non-'none' guestOrExternalUserTypes means the policy targets guests.
                    # These flags let the orchestrator avoid two guest-only assessment errors:
                    # (a) an All-users policy that EXCLUDES guests must not be credited to a guest;
                    # (b) a guest-TARGETED policy must be credited to guests, whom the member
                    # include-set (users/groups/roles) never enumerates.
                    $incGuestObj = $usersCond['includeGuestsOrExternalUsers']
                    $excGuestObj = $usersCond['excludeGuestsOrExternalUsers']
                    $incGuestTypes = if ($incGuestObj) { "$($incGuestObj['guestOrExternalUserTypes'])".Trim() } else { '' }
                    $excGuestTypes = if ($excGuestObj) { "$($excGuestObj['guestOrExternalUserTypes'])".Trim() } else { '' }
                    $includesGuests = ($includeUsers -contains 'GuestsOrExternalUsers') -or
                                      ($incGuestTypes -and $incGuestTypes -ne 'none' -and $incGuestTypes -ne 'unknownFutureValue')
                    $excludesGuests = ($excludeUsers -contains 'GuestsOrExternalUsers') -or
                                      ($excGuestTypes -and $excGuestTypes -ne 'none' -and $excGuestTypes -ne 'unknownFutureValue')

                    $sir = $conds['signInRiskLevels']; $usr = $conds['userRiskLevels']
                    $hasRisk = ($sir -and ($sir -is [System.Collections.IEnumerable]) -and @($sir).Count -gt 0) -or
                               ($usr -and ($usr -is [System.Collections.IEnumerable]) -and @($usr).Count -gt 0)

                    if ($hasRisk) {
                        $riskPolicyCount++
                        if ($targetsAll) {
                            [void]$riskPoliciesIncludeAll.Add(@{ Name = $polName; ExcludedUpns = $excluded; IncludesGuests = $includesGuests; ExcludesGuests = $excludesGuests })
                        } else {
                            $included = New-UpnHashSet
                            Add-UpnsFromUserIds  -Set $included -UserIds $includeUsers
                            Add-UpnsFromGroupIds -Set $included -GroupIds $includeGroups
                            Add-UpnsFromRoleIds  -Set $included -RoleIds $includeRoles
                            if ($included.Contains("[ALL_TENANT]")) {
                                [void]$included.Remove("[ALL_TENANT]")
                                [void]$riskPoliciesIncludeAll.Add(@{ Name = $polName; ExcludedUpns = $excluded; IncludesGuests = $includesGuests; ExcludesGuests = $excludesGuests })
                            } else {
                                [void]$riskPoliciesScoped.Add(@{ Name = $polName; IncludedUpns = $included; ExcludedUpns = $excluded; IncludesGuests = $includesGuests; ExcludesGuests = $excludesGuests })
                            }
                        }
                    } else {
                        $caPolicyCount++
                        if ($targetsAll) {
                            [void]$caPoliciesIncludeAll.Add(@{ Name = $polName; ExcludedUpns = $excluded; IncludesGuests = $includesGuests; ExcludesGuests = $excludesGuests })
                        } else {
                            $included = New-UpnHashSet
                            Add-UpnsFromUserIds  -Set $included -UserIds $includeUsers
                            Add-UpnsFromGroupIds -Set $included -GroupIds $includeGroups
                            Add-UpnsFromRoleIds  -Set $included -RoleIds $includeRoles
                            if ($included.Contains("[ALL_TENANT]")) {
                                [void]$included.Remove("[ALL_TENANT]")
                                [void]$caPoliciesIncludeAll.Add(@{ Name = $polName; ExcludedUpns = $excluded; IncludesGuests = $includesGuests; ExcludesGuests = $excludesGuests })
                            } else {
                                [void]$caPoliciesScoped.Add(@{ Name = $polName; IncludedUpns = $included; ExcludedUpns = $excluded; IncludesGuests = $includesGuests; ExcludesGuests = $excludesGuests })
                            }
                        }
                    }
                } catch {
                    $pName = if ($p -and $p['displayName']) { $p['displayName'] } else { "unknown" }
                    Write-Warning "  Skipped CA policy '$pName': $($_.Exception.Message)"
                }
            }
            $uri = $resp['@odata.nextLink']
        }

        $caDataLoaded = $true
        if ($riskPolicyCount -gt 0 -or $caPolicyCount -gt 0) {
            Write-Host "  CA policies: $caPolicyCount general (P1), $riskPolicyCount risk-based (P2)." -ForegroundColor Green
        } else {
            Write-Host "  No enabled Conditional Access policies detected." -ForegroundColor DarkGray
        }
    } catch {
        Write-Log "Conditional Access policies retrieval failed" -Level ERROR -ErrorRecord $_
        Write-Warning "  Could not retrieve CA policies: $($_.Exception.Message)"
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Conditional Access policies - $($_.Exception.Message)") }
    }

    # ── [8c/12] Intune managed devices ──
    # We pull lastSyncDateTime + enrolledDateTime to support license-shelfware
    # detection (226-IntuneDeviceStale): a device that hasn't synced in 90+ days
    # is paid-for-but-unused, and a device whose lastSync == enrolledDateTime
    # was provisioned but never connected (NEVER_SYNCED).
    Write-Host "`n[8c/12] Fetching Intune managed device inventory ..." -ForegroundColor Cyan
    Write-Log "[8c/12] Fetching Intune managed device inventory"
    $lkpManagedDeviceCount = @{}
    $lkpManagedDevices     = @{}   # upn -> @{ Count; OldestSync; NewestSync; StaleCount; NeverSyncedCount }
    $managedDevicesLoaded = $false
    $staleThresholdDays = 90
    $now = [datetime]::UtcNow
    try {
        $mdUri = "v1.0/deviceManagement/managedDevices?`$select=id,userPrincipalName,lastSyncDateTime,enrolledDateTime&`$top=999"
        $mdTotal = 0
        while ($mdUri) {
            $mdPage = Invoke-GraphWithRetry -Method GET -Uri $mdUri
            $mdItems = $mdPage['value']
            if ($mdItems) {
                foreach ($dev in $mdItems) {
                    $devUpn = if ($dev -is [hashtable] -or $dev -is [System.Collections.IDictionary]) { $dev['userPrincipalName'] } else { $dev.userPrincipalName }
                    if (-not $devUpn) { continue }
                    $devKey = $devUpn.ToString().Trim().ToLower()

                    # Legacy count lookup (preserved for back-compat with existing scenarios)
                    if ($lkpManagedDeviceCount.ContainsKey($devKey)) { $lkpManagedDeviceCount[$devKey]++ }
                    else { $lkpManagedDeviceCount[$devKey] = 1 }

                    # Enriched per-device details
                    $lastSyncRaw   = if ($dev -is [hashtable] -or $dev -is [System.Collections.IDictionary]) { $dev['lastSyncDateTime'] } else { $dev.lastSyncDateTime }
                    $enrolledRaw   = if ($dev -is [hashtable] -or $dev -is [System.Collections.IDictionary]) { $dev['enrolledDateTime'] } else { $dev.enrolledDateTime }
                    $lastSync      = $null
                    $enrolledDate  = $null
                    if ($lastSyncRaw) {
                        # Kind=Utc parse (audit #11): a bare [datetime] cast yielded Kind=Local,
                        # skewing the $now-$lastSync day count at line ~358 by the host UTC offset.
                        $lastSync = ConvertTo-UtcDate $lastSyncRaw
                        if (-not $lastSync) { Write-Log "Unparseable lastSyncDateTime for user ${devKey} -- treating as never-synced: $lastSyncRaw" -Level DEBUG }
                    }
                    if ($enrolledRaw) {
                        $enrolledDate = ConvertTo-UtcDate $enrolledRaw
                        if (-not $enrolledDate) { Write-Log "Unparseable enrolledDateTime for user ${devKey}: $enrolledRaw" -Level DEBUG }
                    }

                    if (-not $lkpManagedDevices.ContainsKey($devKey)) {
                        $lkpManagedDevices[$devKey] = @{
                            Count            = 0
                            OldestSync       = $null
                            NewestSync       = $null
                            StaleCount       = 0
                            NeverSyncedCount = 0
                        }
                    }
                    $entry = $lkpManagedDevices[$devKey]
                    $entry.Count++
                    # A device that enrolled but never checked in carries either a sentinel
                    # min-date (Graph returns 0001-01-01 -- a successful sync is always recent)
                    # or a lastSyncDateTime equal to its enrolledDateTime. Classify those as
                    # never-synced and do NOT also count them as 90-day-stale -- otherwise a
                    # sentinel inflates StaleCount, and a lastSync==enrolled device was being
                    # double-counted as both stale AND never-synced (226 splits the two tags).
                    $isSentinel    = ($lastSync -and $lastSync.Year -lt 2000)
                    $isNeverSynced = (-not $lastSync) -or $isSentinel -or
                                     ($enrolledDate -and [math]::Abs(($lastSync - $enrolledDate).TotalMinutes) -le 1)
                    if ($isNeverSynced) {
                        $entry.NeverSyncedCount++
                        # Record the enrollment date as OldestSync so 226 can render
                        # "enrolled Xd ago, never connected" instead of "no sync record".
                        if ($enrolledDate -and (-not $entry.OldestSync -or $enrolledDate -lt $entry.OldestSync)) {
                            $entry.OldestSync = $enrolledDate
                        }
                    } else {
                        if (-not $entry.OldestSync -or $lastSync -lt $entry.OldestSync) { $entry.OldestSync = $lastSync }
                        if (-not $entry.NewestSync -or $lastSync -gt $entry.NewestSync) { $entry.NewestSync = $lastSync }
                        if (($now - $lastSync).TotalDays -ge $staleThresholdDays) { $entry.StaleCount++ }
                    }
                }
                $mdTotal += $mdItems.Count
            }
            $mdUri = $mdPage['@odata.nextLink']
        }
        $managedDevicesLoaded = $true
        Write-Host "  $mdTotal managed device(s) across $($lkpManagedDeviceCount.Count) user(s)." -ForegroundColor Green
    } catch {
        Write-Log "Intune managed devices retrieval failed" -Level WARN -ErrorRecord $_
        Write-Warning "  Could not retrieve managed devices: $($_.Exception.Message)"
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Intune managed devices - $($_.Exception.Message)") }
    }

    return @{
        PimEligibleRoles       = $lkpPimEligibleRoles
        PimActiveRoles         = $lkpPimActiveRoles
        AdminRoles             = $lkpAdminRoles
        RoleTemplateMembers    = $lkpRoleTemplateMembers
        RoleDefName            = $roleDefName
        CaPoliciesIncludeAll   = $caPoliciesIncludeAll
        CaPoliciesScoped       = $caPoliciesScoped
        RiskPoliciesIncludeAll = $riskPoliciesIncludeAll
        RiskPoliciesScoped     = $riskPoliciesScoped
        ManagedDeviceCount     = $lkpManagedDeviceCount
        ManagedDevices         = $lkpManagedDevices
        ManagedDevicesLoaded   = $managedDevicesLoaded
        # RC2 (finding #69): each flag is $true only when its OWN try block reached its
        # success point -- a failed fetch leaves the corresponding lookup empty AND the
        # flag $false, so a consumer can tell "genuinely no PIM/roles/CA" apart from
        # "we never found out." Three independent flags (not one combined) since the three
        # fetches fail independently and 200-EntraP2Downgrade needs all three specifically.
        PimDataLoaded          = $pimDataLoaded
        AdminRolesLoaded       = $adminRolesLoaded
        CaDataLoaded           = $caDataLoaded
    }
}

function ConvertTo-UtcDate {
    <#
    .SYNOPSIS
        Parse a Graph ISO-8601 timestamp (usually 'Z'-suffixed) to a Kind=Utc [datetime],
        or $null when the value is empty/unparseable.
    .DESCRIPTION
        Uses InvariantCulture + RoundtripKind -- the project-standard date-parse idiom
        (SkuInventory.psm1, UserContext.psm1). A bare [datetime] cast yields Kind=Local,
        so subtracting it from [datetime]::UtcNow skews the day count by the host UTC
        offset; preserving Kind=Utc keeps that arithmetic offset-correct. (audit #11)
    #>
    param([Parameter()]$Raw)
    if ($null -eq $Raw -or "$Raw" -eq '') { return $null }
    $dt = [datetime]::MinValue
    if ([datetime]::TryParse([string]$Raw, [System.Globalization.CultureInfo]::InvariantCulture,
        [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$dt)) {
        # Normalize to Kind=Utc regardless of the input's offset indicator:
        #  - 'Z' suffix -> already Utc;
        #  - no offset (bare ISO, Kind=Unspecified) -> Graph times are UTC, so label it Utc;
        #  - explicit non-Z offset (Kind=Local) -> convert to the equivalent UTC instant.
        # Without this, an offset-less Graph timestamp would subtract from UtcNow as local time.
        if ($dt.Kind -eq [System.DateTimeKind]::Unspecified) { $dt = [datetime]::SpecifyKind($dt, [System.DateTimeKind]::Utc) }
        elseif ($dt.Kind -eq [System.DateTimeKind]::Local) { $dt = $dt.ToUniversalTime() }
        return $dt
    }
    return $null
}

Export-ModuleMember -Function Get-EntraData, ConvertTo-UtcDate
