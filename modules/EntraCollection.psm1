# EntraCollection.psm1 - Entra ID data collection
# Extracted from M365-LOA.ps1 lines 2771-3293
# Contains: PIM eligible/active roles, admin role assignments, Conditional Access
#           policies (risk-based P2 + general P1), Intune managed devices, and the
#           Intune app protection evidence (Get-IntuneAppProtectionEvidence).

function Get-EntraData {
    <#
    .SYNOPSIS
        Collects Entra ID data: PIM roles, admin roles, CA policies, Intune devices and Intune app protection policies.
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

    # -- [8d/12] Intune app protection policies --
    # Intune app protection works without device enrollment, so zero enrolled devices (above) does not show Intune unused. This is the tenant-level
    # evidence the Intune-removal routes will read; the collector never throws, so a failure arrives here as an incomplete answer, not an error.
    Write-Host "`n[8d/12] Fetching Intune app protection policies ..." -ForegroundColor Cyan
    Write-Log "[8d/12] Fetching Intune app protection policies"
    $intuneAppProtection = Get-IntuneAppProtectionEvidence -IdToUpn $idToUpn -SkippedWarnings $SkippedWarnings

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
        IntuneAppProtection    = $intuneAppProtection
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

# The Intune app management policy types the evidence collector understands, compared without regard to case after a leading
# '#microsoft.graph.' is removed. Any other type, or none, is unsupported: its assignments cannot be read, so the enumeration is not complete.
$script:IntuneAppSupportedTypes = @(
    'iosManagedAppProtection', 'androidManagedAppProtection', 'defaultManagedAppProtection', 'targetedManagedAppConfiguration',
    'windowsInformationProtectionPolicy', 'mdmWindowsInformationProtectionPolicy', 'windowsManagedAppProtection'
)
# The types whose assignments are read from their own v1.0 collection with $expand=assignments, in the order those collections are read. The
# default policy has no assignments (it applies to every user without a targeted policy) and Windows app protection (beta only) is read by
# the collector's second list, so neither is here.
$script:IntuneAppTargetedTypes = @(
    @{ Type = 'iosManagedAppProtection'; Collection = 'iosManagedAppProtections' }
    @{ Type = 'androidManagedAppProtection'; Collection = 'androidManagedAppProtections' }
    @{ Type = 'targetedManagedAppConfiguration'; Collection = 'targetedManagedAppConfigurations' }
    @{ Type = 'windowsInformationProtectionPolicy'; Collection = 'windowsInformationProtectionPolicies' }
    @{ Type = 'mdmWindowsInformationProtectionPolicy'; Collection = 'mdmWindowsInformationProtectionPolicies' }
)

function Test-IntuneAppItemKey {
    # True when the item is a dictionary that holds the key. The cast is inline on purpose: Contains is an explicit interface member on a typed
    # Dictionary, and PowerShell binds it only on a cast expression, not on a variable that holds the cast result.
    param($Item, [string]$Key)
    return (($Item -is [System.Collections.IDictionary]) -and ([System.Collections.IDictionary]$Item).Contains($Key))
}

function Get-IntuneAppItemValue {
    # One value of a dictionary item, or $null when the item is no dictionary or lacks the key. The leading comma keeps an array a single value.
    param($Item, [string]$Key)
    if (-not (Test-IntuneAppItemKey -Item $Item -Key $Key)) { return $null }
    return , ([System.Collections.IDictionary]$Item)[$Key]
}

function ConvertTo-IntuneAppTypeInfo {
    # The short type name of a policy item and whether the collector supports it. A type that is not a plain label (a name, an address, a path) is
    # reported as '(not a label)' and a missing one as '(none)', so nothing but Microsoft's own type names is ever stored.
    param($Item)
    $raw = Get-IntuneAppItemValue -Item $Item -Key '@odata.type'
    $short = ''
    if ($raw -is [string]) { $short = ($raw.Trim() -replace '^#microsoft\.graph\.', '') }
    if ($short -eq '') { return @{ Name = '(none)'; Supported = $false } }
    foreach ($supported in $script:IntuneAppSupportedTypes) {
        if ($short -ieq $supported) { return @{ Name = $supported; Supported = $true } }
    }
    if ($short -notmatch '^[A-Za-z][A-Za-z0-9_.]{0,99}$') { return @{ Name = '(not a label)'; Supported = $false } }
    return @{ Name = $short; Supported = $false }
}

function Get-IntuneAppGroupMember {
    # The members of one group as a NEW lower-case set (the shared cache's own set is never handed on), whether the lookup failed, and whether
    # the group stands for everyone ('[ALL_TENANT]' is never kept in the set).
    param([string]$GroupId)
    $failed = $false
    $found = Resolve-GroupMembersWithCache -GroupId $GroupId -NoCircuitBreaker -ResolutionFailed ([ref]$failed)
    $members = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $everyone = $false
    foreach ($member in @($found)) {
        if ($null -eq $member) { continue }
        $upn = ([string]$member).Trim().ToLower()
        if ($upn -eq '') { continue }
        if ($upn -eq '[all_tenant]') { $everyone = $true; continue }
        [void]$members.Add($upn)
    }
    return @{ Members = $members; Failed = $failed; Everyone = $everyone }
}

function Get-IntuneAppProtectionEvidence {
    <#
    .SYNOPSIS
        Collects tenant-level evidence about Intune app management (MAM) policies: whether any exist, whom they reach, and which users have an
        app registration that carries one.
    .DESCRIPTION
        Intune app protection works WITHOUT device enrollment, so zero enrolled devices does not show Intune unused. This collector reads the
        policies, each list through Read-GraphListComplete (a failed, paged-out or malformed read is never an empty one):
          1. v1.0 managedAppPolicies (the union list)  2. beta windowsManagedAppProtections with its assignments (beta only)
          3. for each supported targeted type the union list returned, its v1.0 collection with $expand=assignments (none on an empty tenant)
          4. when at least one policy was observed, v1.0 managedAppRegistrations with $expand=appliedPolicies
        Policies are deduplicated by id. It NEVER throws: Loaded is $true whenever it ran, and an unexpected error inside it is
        FailureReason 'Error' (Complete $false). A caller decides "completely enumerated" with Test-EvidenceEnumerationComplete only.
        It returns a hashtable, every key always present:
          Family                    'IntuneAppProtection'
          Loaded                    [bool]  $true whenever the collector ran, whatever happened
          Complete                  [bool]  reads 1 and 2 complete AND no unsupported type observed
          FailureReason             ''  when Complete; else the first failing read's reason (read 1 before read 2), 'UnsupportedType' when both
                                    reads completed but a type outside the supported set was seen, or 'Error' for an unexpected error
          UnreadSources             [string[]]  of 'managedAppPolicies', 'windowsManagedAppProtections': the lists of reads 1-2 not complete
          PolicyCount               [int]  distinct policies observed in reads 1-2 (a lower bound when not Complete)
          TypeCounts                [hashtable]  short type name -> count (an unsupported type under its own name, '(none)' or '(not a label)')
          UnsupportedTypes          [string[]]
          ScopeComplete             [bool]  every observed policy's assignment scope was read: its type's list complete, the policy found there
                                    by id with its assignments, every group looked up without failure; $true when PolicyCount is 0
          AllUsersPolicyExclusions  [List[HashSet[string]]]  one entry per assigned policy that reaches every user (an all-users or all-devices
                                    target, a group that resolves to everyone, or ANY default policy): the lower-case UPNs of its exclusion groups
          CoveredUpns               [HashSet[string]]  lower-case UPNs a policy reaches for certain: members of an include group whose assignment
                                    has no filter, less the SAME policy's exclusions, plus the users of registrations that carry an applied policy
          PossiblyCoveredUpns       [HashSet[string]]  members of filtered include groups (or of any include group of a policy whose exclusions
                                    could not be resolved), less that policy's known exclusions, and not in CoveredUpns
          RegistrationsRead         [bool]  read 4 attempted and complete
        A policy flagged not assigned with no assignments reaches nobody. NOTHING else is stored: no policy or group name, description or id,
        no user id, no app or device name, no exception message. An error message is neither printed nor logged.
    .PARAMETER IdToUpn
        User object id -> lower-case UPN (SkuInventory's hashtable; any dictionary, or $null, is accepted so that the collector can never fail
        at binding). A registration's userId is read through it; an id it lacks adds nothing.
    .PARAMETER SkippedWarnings
        Skipped data warnings list; at most one entry is added.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowNull()][System.Collections.IDictionary]$IdToUpn,
        [System.Collections.Generic.List[string]]$SkippedWarnings
    )

    $evidence = @{
        Family                   = 'IntuneAppProtection'
        Loaded                   = $true
        Complete                 = $false
        FailureReason            = ''
        UnreadSources            = [string[]]@('managedAppPolicies', 'windowsManagedAppProtections')
        PolicyCount              = 0
        TypeCounts               = @{}
        UnsupportedTypes         = [string[]]@()
        ScopeComplete            = $false
        AllUsersPolicyExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
        CoveredUpns              = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        PossiblyCoveredUpns      = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        RegistrationsRead        = $false
    }

    try {
        # -- Reads 1 and 2: the union list, and Windows app protection (a beta-only type) with its assignments --
        $unionRead = Read-GraphListComplete -Uri 'v1.0/deviceAppManagement/managedAppPolicies'
        $windowsRead = Read-GraphListComplete -Uri 'beta/deviceAppManagement/windowsManagedAppProtections?$expand=assignments'
        $unread = [System.Collections.Generic.List[string]]::new()
        if (-not $unionRead.Complete) { [void]$unread.Add('managedAppPolicies') }
        if (-not $windowsRead.Complete) { [void]$unread.Add('windowsManagedAppProtections') }
        $evidence.UnreadSources = [string[]]@($unread)
        if (-not $unionRead.Complete) { $evidence.FailureReason = [string]$unionRead.FailureReason }
        elseif (-not $windowsRead.Complete) { $evidence.FailureReason = [string]$windowsRead.FailureReason }
        if ($unread.Count -gt 0 -and [string]::IsNullOrWhiteSpace($evidence.FailureReason)) { $evidence.FailureReason = 'Error' }

        # -- The distinct policies of the two lists, by id. An item with no id cannot be matched or deduplicated, so each one counts. --
        $policies = [System.Collections.Generic.List[hashtable]]::new()
        $seenIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $unionTypes = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $unsupported = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $windowsById = @{}
        $typeCounts = @{}
        foreach ($source in @(@{ Read = $unionRead; FromUnion = $true }, @{ Read = $windowsRead; FromUnion = $false })) {
            foreach ($item in $source.Read.Items) {
                $itemId = Get-IntuneAppItemValue -Item $item -Key 'id'
                $id = ''
                if ($itemId -is [string]) { $id = $itemId.Trim() }
                if (-not $source.FromUnion -and $id -ne '') { $windowsById[$id] = $item }
                if ($id -ne '' -and -not $seenIds.Add($id)) { continue }
                $info = ConvertTo-IntuneAppTypeInfo -Item $item
                $policies.Add(@{ Id = $id; Type = $info.Name; Supported = $info.Supported })
                if ($typeCounts.ContainsKey($info.Name)) { $typeCounts[$info.Name]++ } else { $typeCounts[$info.Name] = 1 }
                if (-not $info.Supported) { [void]$unsupported.Add($info.Name) }
                elseif ($source.FromUnion) { [void]$unionTypes.Add($info.Name) }
            }
        }
        $evidence.PolicyCount = $policies.Count
        $evidence.TypeCounts = $typeCounts
        $evidence.UnsupportedTypes = [string[]]@($unsupported | Sort-Object)
        if ($unsupported.Count -gt 0 -and $evidence.FailureReason -eq '') { $evidence.FailureReason = 'UnsupportedType' }
        $evidence.Complete = ($evidence.FailureReason -eq '')

        # -- Read 3: the assignments of each supported targeted type the union list returned (none on an empty tenant) --
        $scopeOk = $true
        $typeReads = @{}
        foreach ($targeted in $script:IntuneAppTargetedTypes) {
            if (-not $unionTypes.Contains($targeted.Type)) { continue }
            $typeRead = Read-GraphListComplete -Uri ('v1.0/deviceAppManagement/' + $targeted.Collection + '?$expand=assignments')
            $byId = @{}
            foreach ($typeItem in $typeRead.Items) {
                $typeItemId = Get-IntuneAppItemValue -Item $typeItem -Key 'id'
                if ($typeItemId -isnot [string] -or $typeItemId.Trim() -eq '') { continue }
                $byId[$typeItemId.Trim()] = $typeItem
                # A policy this list holds and the union list did not return: the union list was not the whole picture.
                if (-not $seenIds.Contains($typeItemId.Trim())) { $scopeOk = $false }
            }
            if (-not $typeRead.Complete) { $scopeOk = $false }
            $typeReads[$targeted.Type] = $byId
        }

        # -- Read 4: the app registrations, only when a policy was observed. A registration that carries an applied policy puts its user in use. --
        if ($policies.Count -gt 0) {
            $registrationsRead = Read-GraphListComplete -Uri 'v1.0/deviceAppManagement/managedAppRegistrations?$expand=appliedPolicies'
            $evidence.RegistrationsRead = [bool]$registrationsRead.Complete
            foreach ($registration in $registrationsRead.Items) {
                $applied = Get-IntuneAppItemValue -Item $registration -Key 'appliedPolicies'
                if ($applied -isnot [System.Collections.IList] -or $applied.Count -eq 0) { continue }
                $userId = Get-IntuneAppItemValue -Item $registration -Key 'userId'
                if ($userId -isnot [string] -or -not (Test-IntuneAppItemKey -Item $IdToUpn -Key $userId)) { continue }
                $upn = ([string](Get-IntuneAppItemValue -Item $IdToUpn -Key $userId)).Trim().ToLower()
                if ($upn -ne '') { [void]$evidence.CoveredUpns.Add($upn) }
            }
        }

        # -- Whom each policy reaches --
        $possibleUpns = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($policy in $policies) {
            if (-not $policy.Supported) { $scopeOk = $false; continue }
            if ($policy.Type -eq 'defaultManagedAppProtection') {
                # It applies to every user who has no targeted policy and has no assignments of its own, whatever isAssigned says.
                $evidence.AllUsersPolicyExclusions.Add([System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase))
                continue
            }
            # The item that carries the assignments: Windows app protection's own list, or the type's list; found by id.
            $carrier = $null
            if ($policy.Id -ne '') {
                if ($policy.Type -eq 'windowsManagedAppProtection') {
                    if ($windowsById.ContainsKey($policy.Id)) { $carrier = $windowsById[$policy.Id] }
                } elseif ($typeReads.ContainsKey($policy.Type) -and $typeReads[$policy.Type].ContainsKey($policy.Id)) {
                    $carrier = $typeReads[$policy.Type][$policy.Id]
                }
            }
            $assignments = Get-IntuneAppItemValue -Item $carrier -Key 'assignments'
            # No carrier, no assignments list, or an expanded list that is itself paged: the scope was not read.
            if ($assignments -isnot [System.Collections.IList] -or (Test-IntuneAppItemKey -Item $carrier -Key 'assignments@odata.nextLink')) { $scopeOk = $false; continue }
            if ($assignments.Count -eq 0) {
                # Nothing is assigned, so it reaches nobody. Flagged as assigned with nothing to read contradicts itself.
                if ((Get-IntuneAppItemValue -Item $carrier -Key 'isAssigned') -eq $true) { $scopeOk = $false }
                continue
            }
            $includes = [System.Collections.Generic.List[hashtable]]::new()
            $excludes = [System.Collections.Generic.List[string]]::new()
            $reachesAll = $false
            $readable = $true
            foreach ($assignment in $assignments) {
                $target = Get-IntuneAppItemValue -Item $assignment -Key 'target'
                if ($target -isnot [System.Collections.IDictionary]) { $readable = $false; continue }
                $kind = ([string](Get-IntuneAppItemValue -Item $target -Key '@odata.type')).Trim() -replace '^#microsoft\.graph\.', ''
                if ($kind -ieq 'allLicensedUsersAssignmentTarget' -or $kind -ieq 'allDevicesAssignmentTarget') { $reachesAll = $true; continue }
                if ($kind -ine 'groupAssignmentTarget' -and $kind -ine 'exclusionGroupAssignmentTarget') { $readable = $false; continue }
                $groupId = Get-IntuneAppItemValue -Item $target -Key 'groupId'
                # A group id goes into a request address: only a GUID is looked up.
                if ($groupId -isnot [string] -or $groupId.Trim() -notmatch '^[0-9a-fA-F-]{36}$') { $readable = $false; continue }
                if ($kind -ieq 'exclusionGroupAssignmentTarget') { $excludes.Add($groupId.Trim()); continue }
                $filterType = ([string](Get-IntuneAppItemValue -Item $target -Key 'deviceAndAppManagementAssignmentFilterType')).Trim()
                $includes.Add(@{ GroupId = $groupId.Trim(); Filtered = ($filterType -ne '' -and $filterType -ine 'none') })
            }
            # An assignment this audit cannot read might be an exclusion, so nothing of the policy is taken as certain.
            if (-not $readable) { $scopeOk = $false; continue }
            # Nothing included: it reaches nobody and its exclusions are moot.
            if ($includes.Count -eq 0 -and -not $reachesAll) { continue }

            $excluded = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $exclusionsKnown = $true
            foreach ($groupId in $excludes) {
                $group = Get-IntuneAppGroupMember -GroupId $groupId
                # A group that stands for everyone as an EXCLUSION is no answer (the safe reading would exclude nobody): unresolved.
                if ($group.Failed -or $group.Everyone) { $exclusionsKnown = $false; $scopeOk = $false }
                foreach ($member in $group.Members) { [void]$excluded.Add($member) }
            }
            $certain = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $possible = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($include in $includes) {
                $group = Get-IntuneAppGroupMember -GroupId $include.GroupId
                if ($group.Failed) { $scopeOk = $false }
                if ($group.Everyone) { $reachesAll = $true; continue }
                foreach ($member in $group.Members) {
                    # Certain only when the assignment has no filter AND this policy's exclusions are all known.
                    if ($include.Filtered -or -not $exclusionsKnown) { [void]$possible.Add($member) } else { [void]$certain.Add($member) }
                }
            }
            foreach ($member in $certain) { if (-not $excluded.Contains($member)) { [void]$evidence.CoveredUpns.Add($member) } }
            foreach ($member in $possible) { if (-not $excluded.Contains($member)) { [void]$possibleUpns.Add($member) } }
            if ($reachesAll) { $evidence.AllUsersPolicyExclusions.Add($excluded) }
        }
        foreach ($member in $possibleUpns) { if (-not $evidence.CoveredUpns.Contains($member)) { [void]$evidence.PossiblyCoveredUpns.Add($member) } }
        $evidence.ScopeComplete = $scopeOk
    } catch {
        # Never rethrown, and the message is neither printed nor logged: it can carry a tenant, a person or an id. The type and the line are enough.
        $evidence.Complete = $false
        if ($evidence.FailureReason -eq '') { $evidence.FailureReason = 'Error' }
        $errorLine = 0
        if ($null -ne $_.InvocationInfo) { $errorLine = $_.InvocationInfo.ScriptLineNumber }
        Write-Log "Intune app protection evidence stopped by an unexpected error ($($_.Exception.GetType().Name), line $errorLine)" -Level ERROR
    }

    if ($evidence.Complete) {
        $noun = 'policies'
        if ($evidence.PolicyCount -eq 1) { $noun = 'policy' }
        Write-Host "  $($evidence.PolicyCount) Intune app management $noun found (complete)." -ForegroundColor Green
    } else {
        Write-Warning "  Intune app protection policies not fully read: $($evidence.FailureReason)."
    }
    Write-Log "Intune app protection evidence: complete=$($evidence.Complete) reason=$($evidence.FailureReason) policies=$($evidence.PolicyCount) scopeComplete=$($evidence.ScopeComplete) registrationsRead=$($evidence.RegistrationsRead)"
    if ($null -ne $SkippedWarnings) {
        $note = $null
        if (-not $evidence.Complete) {
            if ($evidence.FailureReason -eq 'MissingScope') {
                $note = 'Intune app protection policies - the app registration lacks DeviceManagementApps.Read.All; re-run the setup script and grant admin consent'
            } else {
                $note = "Intune app protection policies - not fully read ($($evidence.FailureReason))"
            }
        } elseif (-not $evidence.ScopeComplete -or ($evidence.PolicyCount -gt 0 -and -not $evidence.RegistrationsRead)) {
            $note = 'Intune app protection policies - assignments or app registrations not fully read, so who the policies reach is a lower bound'
        }
        if ($null -ne $note) { [void]$SkippedWarnings.Add($note) }
    }
    return $evidence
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

Export-ModuleMember -Function Get-EntraData, Get-IntuneAppProtectionEvidence, ConvertTo-UtcDate
