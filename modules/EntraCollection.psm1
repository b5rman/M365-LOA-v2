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
    # Keep raw observations separate from policy pricing and staged admin status.
    $groupReads = @{}
    $roleGroups = @{}
    $roleFailures = @{}
    $pimGroups = @{}
    $pimDataLoaded = $true
    $pimScheduleGap = $false
    function Resolve-PimPrincipal {
        param($Instance)
        $key = $Instance.principalId
        if (-not $key) { return @{ Complete=$false } }
        if ($idToUpn.ContainsKey($key)) { return @{ Complete=$true; Members=@($idToUpn[$key]) } }
        switch ($Instance.principal.'@odata.type') {
            '#microsoft.graph.group' {
                if (-not $groupReads.ContainsKey($key)) { $groupReads[$key] = Get-LoaGroupReadEvidence -GroupId $key }
                $pimGroups[$key] = $true
                return $groupReads[$key]
            }
            '#microsoft.graph.servicePrincipal' { return @{ Complete=$true } }
            default { return @{ Complete=$false } }
        }
    }
    foreach ($kind in 'Eligibility','Assignment') {
        $fields = 'principalId,roleDefinitionId,memberType'
        if ($kind -eq 'Assignment') { $fields += ',assignmentType' }
        $uri = "https://graph.microsoft.com/v1.0/roleManagement/directory/role${kind}ScheduleInstances?`$select=$fields&`$expand=principal(`$select=id)&`$top=999"
        try { $schedule = Read-GraphListComplete -Uri $uri -ValidateOrigin }
        catch { $pimScheduleGap = $true; continue }
        if (-not $schedule.Complete) { $pimScheduleGap = $true }
        foreach ($inst in $schedule.Items) {
            if ($kind -eq 'Assignment' -and $inst.assignmentType -ne 'Activated') {
                if ($inst.assignmentType -notin 'Assigned','AssignedOutsidePim') { $pimScheduleGap = $true }
                continue
            }
            $rid = $inst.roleDefinitionId
            $roleName = if ($rid -and $roleDefName.ContainsKey($rid)) { $roleDefName[$rid] } else { $rid }
            try { $principal = Resolve-PimPrincipal $inst }
            catch { $pimScheduleGap = $true; continue }
            if (-not $roleName -or (-not $principal.Complete -and -not $principal.ContainsKey('Cause'))) { $pimScheduleGap = $true }
            if (-not $principal.Complete) { $pimDataLoaded = $false }
            $lookup = if ($kind -eq 'Eligibility') { $lkpPimEligibleRoles } else { $lkpPimActiveRoles }
            foreach ($pimUpn in $principal.Members) { Add-ToHashSetLookup -Lookup $lookup -Key $pimUpn -Value $roleName }
        }
    }
    if ($pimScheduleGap) { $pimDataLoaded = $false }
    Write-Verbose "PIM eligible: $($lkpPimEligibleRoles.Count) user(s). Active: $($lkpPimActiveRoles.Count) user(s)."

    # ── [8/12] Admin role assignments ──
    Write-Host "`n[8/12] Fetching admin role assignments ..." -ForegroundColor Cyan
    Write-Log "[8/12] Fetching admin role assignments"
    $lkpAdminRoles = @{}
    $lkpRoleTemplateMembers = @{}
    $adminRolesLoaded = $false
    # Audit finding 07: a role can be held through a role-assignable group. Each group is read once per run (the cache), through the reader that
    # says whether it read ALL of the group; a role whose member list or group could not be read to the end is INCOMPLETE: the holders that were
    # read stay (they are real holders), and nobody else can be shown not to hold that role. The template ids feed the role-targeted Conditional
    # Access scope below; the names feed the run warning and the high-privilege test in Build-UserContext.
    $incompleteRoleTemplates = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $incompleteRoleNames = [System.Collections.Generic.List[string]]::new()
    try {
        $directoryRoles = @(Get-MgDirectoryRole -All)
        foreach ($role in $directoryRoles) {
            $rtId = $role.RoleTemplateId
            if ($rtId -and -not $lkpRoleTemplateMembers.ContainsKey($rtId)) {
                $lkpRoleTemplateMembers[$rtId] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            }
            # The member list is read like every other list (Read-GraphListComplete): a page that fails leaves the role incomplete and
            # keeps the members of the pages before it, where the SDK cmdlet threw the whole list away.
            $memberRead = Read-GraphListComplete -Uri ('v1.0/directoryRoles/' + [string]$role.Id + '/members')
            $roleComplete = ($memberRead.Complete -eq $true)
            if ($rtId -and -not $roleComplete) { $roleFailures[$rtId] = $true }
            $members = @($memberRead.Items)
            foreach ($member in $members) {
                try {
                    $odataType = Get-IntuneAppItemValue -Item $member -Key '@odata.type'
                    $holderUpns = [System.Collections.Generic.List[string]]::new()
                    if ($odataType -eq '#microsoft.graph.group') {
                        # Role-assignable groups cannot be nested, so the transitive user members ARE the direct ones; the shared reader is reused as it is.
                        $groupId = [string](Get-IntuneAppItemValue -Item $member -Key 'id')
                        if ([string]::IsNullOrWhiteSpace($groupId)) { $roleComplete = $false; if ($rtId) { $roleFailures[$rtId] = $true }; continue }
                        if (-not $groupReads.ContainsKey($groupId)) { $groupReads[$groupId] = Get-LoaGroupReadEvidence -GroupId $groupId }
                        if ($rtId) {
                            if (-not $roleGroups[$rtId]) { $roleGroups[$rtId] = @{} }
                            $roleGroups[$rtId][$groupId] = $true
                        }
                        $groupRead = $groupReads[$groupId]
                        if (-not $groupRead.Complete) { $roleComplete = $false }
                        foreach ($groupUpn in $groupRead.Members) { $holderUpns.Add([string]$groupUpn) }
                    } elseif ($odataType -and $odataType -ne '#microsoft.graph.user') {
                        continue
                    } else {
                        $memberUpn = Get-IntuneAppItemValue -Item $member -Key 'userPrincipalName'
                        # A user (or a member of unstated kind) without a principal name is a holder this run cannot name.
                        if ([string]::IsNullOrWhiteSpace([string]$memberUpn)) { $roleComplete = $false; if ($rtId) { $roleFailures[$rtId] = $true }; continue }
                        $holderUpns.Add($memberUpn.ToString())
                    }
                    foreach ($holderUpn in $holderUpns) {
                        $memberUpnKey = $holderUpn.Trim().ToLower()
                        if ($memberUpnKey -eq '') { continue }
                        if (-not $lkpAdminRoles.ContainsKey($memberUpnKey)) {
                            $lkpAdminRoles[$memberUpnKey] = [System.Collections.Generic.List[string]]::new()
                        }
                        # One role name per holder, however many paths (direct and through a group) lead to it.
                        if ($lkpAdminRoles[$memberUpnKey] -notcontains $role.DisplayName) { $lkpAdminRoles[$memberUpnKey].Add($role.DisplayName) }
                        if ($rtId) { [void]$lkpRoleTemplateMembers[$rtId].Add($memberUpnKey) }
                    }
                } catch {
                    # This feeds admin classification (110/060/etc. treat a role holder as
                    # privileged) -- a silently swallowed per-member parse failure would
                    # under-count admins with no trace in the log. Non-fatal: continue to
                    # the next member/role; the role counts as incomplete.
                    Write-Log "Admin role member parse failed for role '$($role.DisplayName)' (member skipped)" -Level WARN -ErrorRecord $_
                    $roleComplete = $false
                    if ($rtId) { $roleFailures[$rtId] = $true }
                }
            }
            if (-not $roleComplete) {
                if ($rtId) { [void]$incompleteRoleTemplates.Add([string]$rtId) }
                $incompleteRoleNames.Add([string]$role.DisplayName)
            }
        }
        $adminRolesLoaded = $true
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "  $($lkpAdminRoles.Count) user(s) with admin roles."
        } else {
            Write-Host "  $($lkpAdminRoles.Count) user(s) with admin roles." -ForegroundColor Green
        }
        if ($incompleteRoleNames.Count -gt 0) {
            Write-Log "Admin role membership incomplete for $($incompleteRoleNames.Count) role(s): $(($incompleteRoleNames | Sort-Object -Unique) -join ', ')" -Level WARN
            Write-Warning "  $($incompleteRoleNames.Count) admin role(s) could not be read completely; assessments that need a confirmed non-admin account are withheld."
            if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Admin role membership - incomplete for: $(($incompleteRoleNames | Sort-Object -Unique) -join ', '). Assessments that need a confirmed non-admin account or a definite role-based Conditional Access scope were withheld") }
        }
    } catch {
        Write-Log "Admin role assignments retrieval failed" -Level ERROR -ErrorRecord $_
        Write-Warning "  Could not retrieve admin roles: $($_.Exception.Message)"
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Admin role assignments - $($_.Exception.Message). Assessments that need a confirmed non-admin account or a definite role-based Conditional Access scope were withheld") }
    }
    # Every role's holders are known only when the role list was read and no role is incomplete.
    $adminRolesComplete = ($adminRolesLoaded -and $incompleteRoleNames.Count -eq 0)

    # ── Conditional Access policies ──
    $caDataLoaded = $false
    $caSkipped = 0
    $policyGroups = @{}
    $openPolicies = @{ Include=@{}; Exclude=@{} }
    try {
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
        function Test-RoleIdsIncomplete {
            # True when the holders of one of these roles are not all known: the role list was not read, or the role is incomplete. A policy that
            # includes or excludes such a role has a definite scope only for the holders that were read.
            param($RoleIds)
            foreach ($rid in @($RoleIds)) {
                if (-not $rid) { continue }; $s = $rid.ToString()
                if ($s -notmatch '^[0-9a-fA-F-]{36}$') { continue }
                if (-not $adminRolesLoaded -or $incompleteRoleTemplates.Contains($s)) { return $true }
            }
            return $false
        }
        function Add-UpnsFromGroupIds {
            param([System.Collections.Generic.HashSet[string]]$Set, $GroupIds)
            foreach ($gid in @($GroupIds)) {
                if (-not $gid) { continue }; $s = $gid.ToString()
                if ($s -notmatch '^[0-9a-fA-F-]{36}$') { continue }
                $read = $groupReads[$s]
                # Size controls only the failed large-group pricing fallback.
                if (-not $read.Complete -and $read.Large) { [void]$Set.Add('[ALL_TENANT]'); continue }
                $members = $read.Members
                foreach ($mUpn in $members) { [void]$Set.Add($mUpn) }
            }
        }

        $uri = "https://graph.microsoft.com/v1.0/identity/conditionalAccess/policies?`$top=200"
        $riskPolicyCount = 0; $caPolicyCount = 0

        function Test-WorkloadOnlyPolicy {
            param($Conditions)
            # Ignore a service-principal target only when there is no user
            # scope to parse. Never turn malformed user evidence into success.
            $users = $Conditions.users
            if ($null -ne $users) {
                if ($users -isnot [Collections.IDictionary]) { return $false }
                foreach ($field in $users.Keys) {
                    if ($null -eq $users[$field]) { continue }
                    if ($field -notin 'includeUsers','excludeUsers','includeGroups','excludeGroups','includeRoles','excludeRoles' -or
                        $users[$field] -isnot [Collections.IList] -or $users[$field].Count) { return $false }
                }
            }
            $apps = $Conditions.clientApplications
            if ($apps -isnot [Collections.IDictionary]) { return $false }
            $targets = $apps.includeServicePrincipals
            if ($targets -isnot [Collections.IList] -or -not $targets.Count) { return $false }
            foreach ($target in $targets) {
                if ($target -isnot [string] -or ($target -ne 'ServicePrincipalsInMyTenant' -and
                    $target -notmatch '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$')) { return $false }
            }
            return $true
        }

        $listing = Read-GraphListComplete -Uri $uri -ValidateOrigin
        $policies = [Collections.Generic.List[object]]::new()
        $seenPolicies = @{}
        foreach ($p in $listing.Items) {
            if ($p -isnot [Collections.IDictionary] -or $p.state -isnot [string]) { $caSkipped++; continue }
            if ($p.state -in 'disabled','enabledForReportingButNotEnforced') { continue }
            if ($p.conditions -isnot [Collections.IDictionary]) { $caSkipped++; continue }
            $scope = $p.conditions.users
            $valid = $p.state -eq 'enabled' -and $p.id -is [string] -and $p.id.Trim()
            if ($valid -and $p.conditions.clientApplications -and (Test-WorkloadOnlyPolicy $p.conditions)) { continue }
            $valid = $valid -and $scope -is [Collections.IDictionary] -and ($scope.includeUsers -or $scope.includeGroups -or $scope.includeRoles -or $scope.includeGuestsOrExternalUsers.guestOrExternalUserTypes)
            foreach ($field in 'includeUsers','excludeUsers','includeGroups','excludeGroups','includeRoles','excludeRoles') {
                if (-not $valid) { break }
                if ($null -eq $scope[$field]) { continue }
                if ($scope[$field] -isnot [Collections.IList]) { $valid = $false; break }
                foreach ($token in $scope[$field]) {
                    if ($token -isnot [string] -or -not $token.Trim() -or
                        ($field -like '*Groups' -and $token -notmatch '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$')) { $valid = $false; break }
                }
            }
            foreach ($field in 'includeGuestsOrExternalUsers','excludeGuestsOrExternalUsers') {
                if (-not $valid) { break }
                $guestScope = $scope[$field]
                if ($null -eq $guestScope) { continue }
                if ($guestScope -isnot [Collections.IDictionary] -or $guestScope.guestOrExternalUserTypes -isnot [string] -or
                    -not $guestScope.guestOrExternalUserTypes.Trim()) { $valid = $false }
            }
            foreach ($field in 'signInRiskLevels','userRiskLevels') {
                if ($null -ne $p.conditions[$field] -and $p.conditions[$field] -isnot [Collections.IList]) { $valid = $false }
            }
            if (-not $valid) { $caSkipped++; continue }
            if ($seenPolicies.ContainsKey($p.id)) { continue }
            $seenPolicies[$p.id] = $true
            $policies.Add($p)
            # Collect every group before applying any policy. Keep the legacy
            # exclusion-first order for reproducible requests.
            foreach ($gid in @($scope.excludeGroups) + @($scope.includeGroups)) {
                if ($gid -and -not $policyGroups.ContainsKey($gid)) {
                    $groupReads[$gid] = Get-LoaGroupReadEvidence -GroupId $gid -Policy
                    $policyGroups[$gid] = $true
                }
            }
        }
        foreach ($p in $policies) {
            try {
                $conds = $p.conditions
                $polName = if ($p.displayName) { $p.displayName } else { 'Unnamed policy' }
                $usersCond = $conds.users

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
                $excludeRolesIncomplete = Test-RoleIdsIncomplete -RoleIds $excludeRoles
                # An include-all policy reads no include roles, so only a scoped policy can have an open include side.
                $includeRolesIncomplete = Test-RoleIdsIncomplete -RoleIds $includeRoles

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

                $policy = @{
                    ScopedTarget=(-not $targetsAll); EvidenceIncludeRolesIncomplete=$includeRolesIncomplete
                    PolicyKey=$p.id; Name=$polName; ExcludedUpns=$excluded
                    IncludesGuests=$includesGuests; ExcludesGuests=$excludesGuests
                    IncludeGroups=$includeGroups; ExcludeGroups=$excludeGroups
                    IncludeRoles=$includeRoles; ExcludeRoles=$excludeRoles
                    IncludeRolesIncomplete=$includeRolesIncomplete; ExcludeRolesIncomplete=$excludeRolesIncomplete
                }
                foreach ($direction in 'Include','Exclude') {
                    $references = @($policy[$direction+'Groups'])
                    foreach ($roleKey in $policy[$direction+'Roles']) {
                        if ($roleGroups[$roleKey]) { $references += @($roleGroups[$roleKey].Keys) }
                    }
                    foreach ($gid in $references) {
                        if (-not $groupReads[$gid].Complete) { $openPolicies[$direction][$p.id] = $true }
                    }
                }
                if (-not $targetsAll) {
                    $included = New-UpnHashSet
                    Add-UpnsFromUserIds -Set $included -UserIds $includeUsers
                    Add-UpnsFromGroupIds -Set $included -GroupIds $includeGroups
                    Add-UpnsFromRoleIds -Set $included -RoleIds $includeRoles
                    $targetsAll = $included.Remove('[ALL_TENANT]')
                    if ($targetsAll) {
                        foreach ($gid in $includeGroups) { $included.UnionWith($groupReads[$gid].Members) }
                        $policy.ConfirmedInclude = $included
                    }
                    if (-not $targetsAll) { $policy.IncludedUpns = $included }
                }
                if ($excluded.Contains('[ALL_TENANT]')) {
                    $verified = New-UpnHashSet
                    $verified.UnionWith($excluded)
                    [void]$verified.Remove('[ALL_TENANT]')
                    foreach ($gid in $excludeGroups) { $verified.UnionWith($groupReads[$gid].Members) }
                    $policy.ConfirmedExclude = $verified
                }
                if ($targetsAll) { $policy.IncludeRolesIncomplete = $false }
                if ($hasRisk) {
                    $riskPolicyCount++
                    if ($targetsAll) { $riskPoliciesIncludeAll.Add($policy) } else { $riskPoliciesScoped.Add($policy) }
                } else {
                    $caPolicyCount++
                    if ($targetsAll) { $caPoliciesIncludeAll.Add($policy) } else { $caPoliciesScoped.Add($policy) }
                }
            } catch { $caSkipped++ }
        }
        $caDataLoaded = $listing.Complete -and $caSkipped -eq 0
        if (-not $caDataLoaded) {
            $message = "Conditional Access policy list incomplete. Skipped policies: $caSkipped. Valid policies were retained."
            Write-Warning $message
            if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add($message) }
        } elseif ($riskPolicyCount -gt 0 -or $caPolicyCount -gt 0) {
            if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
                Write-Verbose -Message "  CA policies: $caPolicyCount general (P1), $riskPolicyCount risk-based (P2)."
            } else {
                Write-Host "  CA policies: $caPolicyCount general (P1), $riskPolicyCount risk-based (P2)." -ForegroundColor Green
            }
        } else {
            if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
                Write-Verbose -Message "  No enabled Conditional Access policies detected."
            } else {
                Write-Host "  No enabled Conditional Access policies detected." -ForegroundColor DarkGray
            }
        }
    } catch {
        $caDataLoaded = $false
        Write-Log "Conditional Access policies retrieval failed" -Level ERROR
        Write-Warning "  Could not retrieve all CA policies."
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Conditional Access policies - incomplete") }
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
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "  $mdTotal managed device(s) across $($lkpManagedDeviceCount.Count) user(s)."
        } else {
            Write-Host "  $mdTotal managed device(s) across $($lkpManagedDeviceCount.Count) user(s)." -ForegroundColor Green
        }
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

    # -- [8e/12] Entra governance (Lane C) --
    # PIM for Groups, PIM activation approvers, access reviews and access packages: the people who need Entra ID P2 (or ID Governance) beyond admins and
    # directory-role PIM. Scenario 200 reads it before it proposes P2 -> P1; the collector never throws. The subjects are the accounts holding a standalone
    # Entra ID P2 (the only accounts 200 assesses): when a group's members could not all be read, each subject's own memberships settle it.
    Write-Host "`n[8e/12] Fetching Entra governance (PIM for Groups, approvers, access reviews, access packages) ..." -ForegroundColor Cyan
    Write-Log "[8e/12] Fetching Entra governance"
    $governanceSubjects = [System.Collections.Generic.List[string]]::new()
    if ($SkuInventoryData.UserLicenseMap -is [System.Collections.IDictionary]) {
        foreach ($entry in $SkuInventoryData.UserLicenseMap.GetEnumerator()) {
            if (@(([string]$entry.Value) -split ';\s*' | ForEach-Object { $_.Trim() }) -contains 'AAD_PREMIUM_P2') { $governanceSubjects.Add([string]$entry.Key) }
        }
    }
    # The token's permissions: for Connect-LOA's app-only connection Get-MgContext's Scopes are the token's application roles. Unreadable means none, so
    # every governance feature reads as consent missing, never as absent.
    $governanceScopes = @()
    try {
        $mgContext = Get-MgContext -ErrorAction Stop
        if ($null -ne $mgContext) { $governanceScopes = @($mgContext.Scopes | ForEach-Object { [string]$_ }) }
    } catch {
        Write-Log "Entra governance: the Graph token's permissions could not be read ($($_.Exception.GetType().Name)); every governance feature counts as consent missing" -Level WARN
    }
    $entraGovernance = Get-EntraGovernanceEvidence -IdToUpn $idToUpn -SubjectUpns $governanceSubjects.ToArray() -GrantedScopes $governanceScopes -SkippedWarnings $SkippedWarnings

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
        EntraGovernance        = $entraGovernance
        # RC2 (finding #69): each flag is $true only when its OWN try block reached its
        # success point -- a failed fetch leaves the corresponding lookup empty AND the
        # flag $false, so a consumer can tell "genuinely no PIM/roles/CA" apart from
        # "we never found out." Three independent flags (not one combined) since the three
        # fetches fail independently and 200-EntraP2Downgrade needs all three specifically.
        PimDataLoaded          = $pimDataLoaded
        AdminRolesLoaded       = $adminRolesLoaded
        # Audit finding 07: AdminRolesLoaded says the role LIST was read; AdminRolesComplete says every role's holders are known too (each member
        # list and each role group read to its end). IncompleteRoleTemplates / IncompleteRoleNames name the roles whose holders are not all known.
        AdminRolesComplete      = $adminRolesComplete
        IncompleteRoleTemplates = $incompleteRoleTemplates
        IncompleteRoleNames     = [string[]]@($incompleteRoleNames | Sort-Object -Unique)
        CaDataLoaded           = $caDataLoaded
        CaPolicyListComplete    = $caDataLoaded
        CaPoliciesSkipped       = $caSkipped
        GroupReadEvidence       = $groupReads
        RoleGroups              = $roleGroups
        RoleReadFailures        = $roleFailures
        PimGroups               = $pimGroups
        MembershipGaps          = @{
            PimSchedule = $pimScheduleGap
            Groups = @($groupReads.Values | Where-Object { -not $_.Complete }).Count
            Inclusions = $openPolicies.Include.Count
            Exclusions = $openPolicies.Exclude.Count
            Pim = @($pimGroups.Keys | Where-Object { -not $groupReads[$_].Complete }).Count
        }
    }
}

# The Intune app management policy types the evidence collector understands, compared without regard to case after a leading
# '#microsoft.graph.' is removed. Any other type, or none, is unsupported: its assignments cannot be read, so the enumeration is not complete.
$script:IntuneAppSupportedTypes = @(
    'iosManagedAppProtection', 'androidManagedAppProtection', 'defaultManagedAppProtection', 'targetedManagedAppConfiguration',
    'windowsInformationProtectionPolicy', 'mdmWindowsInformationProtectionPolicy', 'windowsManagedAppProtection'
)
# The BETA collections read after the union list and Windows app protection (also beta, read by the collector's second list), in the order they
# are read. Beta, not v1.0 (Codex review of PR #397): Learn documents NO property on v1.0's deviceAndAppManagementAssignmentTarget, while the beta type
# documents deviceAndAppManagementAssignmentFilterId and deviceAndAppManagementAssignmentFilterType, so a v1.0 read cannot show a filter at all. The union list is not trusted to return every derived type (that was not observed live), so each of these lists is a complete list
# of its own type, read on EVERY run: its items join the policy set, it must be read to its end for the enumeration to be complete, and its
# expanded assignments are the assignment carriers (no second read of the same list). The default policy has no assignments (it applies to
# every user without a targeted policy), so its list carries no expand. windowsInformationProtectionPolicies is the one list read ONLY when the
# union list returned that type: on an empty tenant it answered with nothing at all (no value key; owner probe, 2026-11-03), which the list
# reader rightly reports as a malformed page, so reading it always would turn every tenant into Unknown.
$script:IntuneAppTypeLists = @(
    @{ Type = 'iosManagedAppProtection'; Collection = 'iosManagedAppProtections'; Expand = $true; Always = $true }
    @{ Type = 'androidManagedAppProtection'; Collection = 'androidManagedAppProtections'; Expand = $true; Always = $true }
    @{ Type = 'targetedManagedAppConfiguration'; Collection = 'targetedManagedAppConfigurations'; Expand = $true; Always = $true }
    @{ Type = 'windowsInformationProtectionPolicy'; Collection = 'windowsInformationProtectionPolicies'; Expand = $true; Always = $false }
    @{ Type = 'mdmWindowsInformationProtectionPolicy'; Collection = 'mdmWindowsInformationProtectionPolicies'; Expand = $true; Always = $true }
    @{ Type = 'defaultManagedAppProtection'; Collection = 'defaultManagedAppProtections'; Expand = $false; Always = $true }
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

function Test-IntuneAppTargetFiltered {
    # Is an assignment target filtered? Unfiltered ONLY when the target carries the key deviceAndAppManagementAssignmentFilterType with the value 'none'
    # (trimmed, any case) or an empty text, AND its deviceAndAppManagementAssignmentFilterId is absent, null or blank. Every other shape is
    # filtered: the type key absent or null, include, exclude, an unknown or non-text value, a filter id present. A filter this audit cannot read must
    # never become certainty: an ABSENT or NULL key is not "no filter" (a read that cannot return the properties would show it for every assignment).
    param($Target)
    if (-not (Test-IntuneAppItemKey -Item $Target -Key 'deviceAndAppManagementAssignmentFilterType')) { return $true }
    $filterType = Get-IntuneAppItemValue -Item $Target -Key 'deviceAndAppManagementAssignmentFilterType'
    if ($filterType -isnot [string]) { return $true }
    $filterType = $filterType.Trim()
    if ($filterType -ne '' -and $filterType -ine 'none') { return $true }
    $filterId = Get-IntuneAppItemValue -Item $Target -Key 'deviceAndAppManagementAssignmentFilterId'
    if ($null -eq $filterId) { return $false }
    if ($filterId -isnot [string]) { return $true }
    return (-not [string]::IsNullOrWhiteSpace($filterId))
}

function Get-IntuneAppGroupMember {
    # Intune and governance use the same counted traversal as role and policy collection.
    param([string]$GroupId, [switch]$CheckCount)
    $uri = 'v1.0/groups/' + $GroupId + '/transitiveMembers/microsoft.graph.user?$select=userPrincipalName&$top=999'
    $read = if ($CheckCount) { Read-GraphListComplete -Uri $uri -MembershipKey userPrincipalName }
            else { Read-GraphListComplete -Uri $uri }
    $failed = ($read.Complete -ne $true -and $read.FailureReason -ne 'MembershipAccess')
    $members = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($member in $read.Items) {
        $upn = Get-IntuneAppItemValue -Item $member -Key 'userPrincipalName'
        $name = ''
        if ($upn -is [string]) { $name = $upn.Trim().ToLower() }
        if ($name -eq '') { $failed = $true; continue }
        [void]$members.Add($name)
    }
    $accessGap = Test-LoaMembershipUnavailable $GroupId
    return @{ Members = $members; Failed = ($failed -or $accessGap); ReadFailed = $failed; AccessUncertain = $accessGap }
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
          3. the beta collection of each supported type, with $expand=assignments (the default policy's has no assignments): the iOS, Android,
             targeted app configuration, MDM Windows information protection and default lists on EVERY run, because the union list is not
             trusted to return every type, and windowsInformationProtectionPolicies only when the union list returned that type (on an empty
             tenant it answers with nothing at all, which would make every tenant Unknown)
          4. when at least one policy was observed, v1.0 managedAppRegistrations with $expand=appliedPolicies
        Policies are deduplicated by id across reads 1-3, and the lists of read 3 are the assignment carriers (no list is read twice). Each group
        an assignment names is read through the same reader (its transitive user members). It NEVER throws: Loaded is $true whenever it ran,
        and an unexpected error inside it is FailureReason 'Error' (Complete $false). A caller decides "completely enumerated" with
        Test-EvidenceEnumerationComplete only. It returns a hashtable, every key always present:
          Family                    'IntuneAppProtection'
          Loaded                    [bool]  $true whenever the collector ran, whatever happened
          Complete                  [bool]  reads 1, 2 and 3 complete AND no unsupported type observed
          FailureReason             ''  when Complete; else the first failing read's reason (reads in the order above), 'UnsupportedType' when
                                    reads 1-3 completed but a type outside the supported set was seen, or 'Error' for an unexpected error.
                                    'MissingScope' only when the union list itself was refused (403): a refusal of any later list is 'Error',
                                    because the union read used the same scope
          UnreadSources             [string[]]  the lists of reads 1-3 not complete, by collection name ('managedAppPolicies',
                                    'windowsManagedAppProtections', 'iosManagedAppProtections', ...), in reading order
          PolicyCount               [int]  distinct policies observed in reads 1-3 (a lower bound when not Complete)
          TypeCounts                [hashtable]  short type name -> count (an unsupported type under its own name, '(none)' or '(not a label)')
          UnsupportedTypes          [string[]]
          ScopeComplete             [bool]  the enumeration is Complete AND every observed policy's assignment scope was read: the policy found
                                    in its type's list by id with its assignments, every group read to its end; $true when PolicyCount is 0
                                    and the enumeration is Complete
          AllUsersPolicyExclusions  [List[HashSet[string]]]  one entry per assigned policy that reaches every user (an all-users or all-devices
                                    target, or ANY default policy) whose exclusion groups were ALL read to their end: the lower-case UPNs
                                    of its exclusion groups. A policy whose exclusions were not all read has NO entry here (who it excludes is
                                    unknown, so it is certain for nobody); it is an UnresolvedAllExcept entry instead
          PossibleAllUsersExclusions [List[HashSet[string]]]  the same shape for a policy whose all-users or all-devices target is FILTERED
                                    (and none of its all-users targets is unfiltered): a filter leaves the reach indeterminate on a complete
                                    read, so the policy possibly reaches every account its exclusion groups do not name. A policy whose exclusions
                                    were not all read has NO entry here; it is an UnresolvedAllExcept entry, as an unfiltered one is
          CoveredUpns               [HashSet[string]]  lower-case UPNs a policy reaches for certain: the members an include group returned
                                    (the whole group, or the pages read before a failure) whose assignment has no filter, of a policy whose
                                    exclusions were all read, less that policy's exclusions, plus the users of registrations that carry an
                                    applied policy
          PossiblyCoveredUpns       [HashSet[string]]  the members filtered include groups returned (the whole group, or the pages read
                                    before a failure), of a policy whose exclusions were all read, less those exclusions, and not in
                                    CoveredUpns; a reader takes it as the reach left open on a complete read only when no unfinished read
                                    leaves the account open (UnresolvedUpns / UnresolvedAllExcept). A member of
                                    a policy whose exclusions were NOT all read is in neither set: it is in UnresolvedUpns (B-Unknown, owner
                                    2026-11-07: an unfinished read establishes no reach)
          UnresolvedUpns            [HashSet[string]]  lower-case UPNs NAMED by a read whose reach an unfinished read left open: the members an
                                    include group returned for a policy whose exclusions were not all read, less the exclusions that were read
          UnresolvedAllExcept       [List[HashSet[string]]]  one entry per policy whose reach an unfinished read left open for EVERY account
                                    except the ones in the entry (the accounts that read cannot concern: its known exclusions, and, when every
                                    exclusion was read and no unfiltered include group failed, the filtered members its include groups returned;
                                    an empty set when nothing is known). Recorded for: no carrier, assignments that are not a list or are
                                    themselves paged, a policy flagged assigned with nothing to read, an assignment this audit cannot read, an
                                    all-users policy whose exclusions were not all read, and an include group not read to its end. A reader says
                                    an account's reach is unresolved when it is in UnresolvedUpns, or when ANY entry does not name it; an account
                                    in neither (named by every entry, or with no entry at all) is resolved despite the partial read
          RegistrationsRead         [bool]  read 4 attempted and complete
        A policy flagged not assigned with no assignments reaches nobody. NOTHING else is stored: no policy or group name, description or id,
        no user id, no app or device name, no filter id, no exception message. An error message is neither printed nor logged.
        A FILTER IS UNREAD UNLESS PROVEN ABSENT: an assignment is unfiltered only when its target carries the key
        deviceAndAppManagementAssignmentFilterType with the value none (or an empty value) and no filter id; a missing key, include, exclude, an unknown
        value or a filter id is a filtered assignment (Test-IntuneAppTargetFiltered).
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

    # The lists read on every run, by collection name: until they have been read, none of them is known to have been.
    $alwaysRead = [string[]]@(@('managedAppPolicies', 'windowsManagedAppProtections') + @($script:IntuneAppTypeLists | Where-Object { $_.Always } | ForEach-Object { $_.Collection }))
    $evidence = @{
        Family                   = 'IntuneAppProtection'
        Loaded                   = $true
        Complete                 = $false
        FailureReason            = ''
        UnreadSources            = $alwaysRead
        PolicyCount              = 0
        TypeCounts               = @{}
        UnsupportedTypes         = [string[]]@()
        ScopeComplete            = $false
        AllUsersPolicyExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
        PossibleAllUsersExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
        CoveredUpns              = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        PossiblyCoveredUpns      = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        UnresolvedUpns           = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        UnresolvedAllExcept      = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
        RegistrationsRead        = $false
    }

    try {
        # -- Reads 1 and 2: the union list, and Windows app protection (a beta-only type) with its assignments --
        $unionRead = Read-GraphListComplete -ValidateOrigin -Uri 'v1.0/deviceAppManagement/managedAppPolicies'
        $windowsRead = Read-GraphListComplete -ValidateOrigin -Uri 'beta/deviceAppManagement/windowsManagedAppProtections?$expand=assignments'
        # Every list read, in reading order: its collection name, the read, whether it is the union list, and the type whose assignments it carries.
        $reads = [System.Collections.Generic.List[hashtable]]::new()
        $reads.Add(@{ Name = 'managedAppPolicies'; Read = $unionRead; IsUnion = $true; CarrierType = '' })
        $reads.Add(@{ Name = 'windowsManagedAppProtections'; Read = $windowsRead; IsUnion = $false; CarrierType = 'windowsManagedAppProtection' })

        # -- Read 3: the per-type lists. The types the union list returned decide whether the one conditional list is read. --
        $unionTypes = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($item in $unionRead.Items) {
            $info = ConvertTo-IntuneAppTypeInfo -Item $item
            if ($info.Supported) { [void]$unionTypes.Add($info.Name) }
        }
        foreach ($list in $script:IntuneAppTypeLists) {
            if (-not $list.Always -and -not $unionTypes.Contains($list.Type)) { continue }
            $listUri = 'beta/deviceAppManagement/' + $list.Collection
            if ($list.Expand) { $listUri += '?$expand=assignments' }
            $reads.Add(@{ Name = $list.Collection; Read = (Read-GraphListComplete -ValidateOrigin -Uri $listUri); IsUnion = $false; CarrierType = $list.Type })
        }

        # -- The lists that did not complete, in reading order; the first one's reason is the reason. A refusal (403) of any list after the union
        #    list is 'Error', not 'MissingScope': the union read used the same scope, so a later refusal is not a missing consent. --
        $unread = [System.Collections.Generic.List[string]]::new()
        foreach ($entry in $reads) {
            if ($entry.Read.Complete -eq $true) { continue }
            [void]$unread.Add($entry.Name)
            if ($evidence.FailureReason -ne '') { continue }
            $reason = [string]$entry.Read.FailureReason
            if ($reason -eq 'MissingScope' -and -not $entry.IsUnion) { $reason = 'Error' }
            if ([string]::IsNullOrWhiteSpace($reason)) { $reason = 'Error' }
            $evidence.FailureReason = $reason
        }
        $evidence.UnreadSources = [string[]]@($unread)

        # -- The distinct policies of every list read, by id: the union list first, then Windows app protection, then the per-type lists. An item
        #    with no id cannot be matched or deduplicated, so each one counts. Each list with a carrier type also becomes a by-id table of its items. --
        $policies = [System.Collections.Generic.List[hashtable]]::new()
        $seenIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $unsupported = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $carriers = @{}
        $typeCounts = @{}
        foreach ($entry in $reads) {
            $byId = @{}
            foreach ($item in $entry.Read.Items) {
                $itemId = Get-IntuneAppItemValue -Item $item -Key 'id'
                $id = ''
                if ($itemId -is [string]) { $id = $itemId.Trim() }
                if ($entry.CarrierType -ne '' -and $id -ne '') { $byId[$id] = $item }
                if ($id -ne '' -and -not $seenIds.Add($id)) { continue }
                $info = ConvertTo-IntuneAppTypeInfo -Item $item
                $policies.Add(@{ Id = $id; Type = $info.Name; Supported = $info.Supported })
                if ($typeCounts.ContainsKey($info.Name)) { $typeCounts[$info.Name]++ } else { $typeCounts[$info.Name] = 1 }
                if (-not $info.Supported) { [void]$unsupported.Add($info.Name) }
            }
            if ($entry.CarrierType -ne '') { $carriers[$entry.CarrierType] = $byId }
        }
        $evidence.PolicyCount = $policies.Count
        $evidence.TypeCounts = $typeCounts
        $evidence.UnsupportedTypes = [string[]]@($unsupported | Sort-Object)
        if ($unsupported.Count -gt 0 -and $evidence.FailureReason -eq '') { $evidence.FailureReason = 'UnsupportedType' }
        $evidence.Complete = ($evidence.FailureReason -eq '')
        $scopeOk = $true
        $accessGap = $false

        # -- Read 4: the app registrations, only when a policy was observed. A registration that carries an applied policy puts its user in use. --
        if ($policies.Count -gt 0) {
            $registrationsRead = Read-GraphListComplete -ValidateOrigin -Uri 'v1.0/deviceAppManagement/managedAppRegistrations?$expand=appliedPolicies'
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
            # An unsupported type is also UnsupportedType, so the scope is already reported unread; its assignments are not looked for.
            if (-not $policy.Supported) { continue }
            if ($policy.Type -eq 'defaultManagedAppProtection') {
                # It applies to every user who has no targeted policy and has no assignments of its own, whatever isAssigned says.
                $evidence.AllUsersPolicyExclusions.Add([System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase))
                continue
            }
            # The item that carries the assignments: the list of the policy's own type (Windows app protection's is the beta list), found by id.
            $carrier = $null
            if ($policy.Id -ne '' -and $carriers.ContainsKey($policy.Type) -and $carriers[$policy.Type].ContainsKey($policy.Id)) { $carrier = $carriers[$policy.Type][$policy.Id] }
            $assignments = Get-IntuneAppItemValue -Item $carrier -Key 'assignments'
            # No carrier, no assignments list, or an expanded list that is itself paged: the scope was not read.
            # Each site that leaves the scope unread also records what it leaves open: a policy nobody could read might reach anyone, so every account is
            # unresolved for it (an entry that knows no exclusion).
            if ($assignments -isnot [System.Collections.IList] -or (Test-IntuneAppItemKey -Item $carrier -Key 'assignments@odata.nextLink')) {
                $scopeOk = $false
                $evidence.UnresolvedAllExcept.Add([System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase))
                continue
            }
            if ($assignments.Count -eq 0) {
                # Nothing is assigned, so it reaches nobody. Flagged as assigned with nothing to read contradicts itself.
                if ((Get-IntuneAppItemValue -Item $carrier -Key 'isAssigned') -eq $true) {
                    $scopeOk = $false
                    $evidence.UnresolvedAllExcept.Add([System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase))
                }
                continue
            }
            $includes = [System.Collections.Generic.List[hashtable]]::new()
            $excludes = [System.Collections.Generic.List[string]]::new()
            $reachesAll = $false
            $reachesAllCertain = $false
            $readable = $true
            foreach ($assignment in $assignments) {
                $target = Get-IntuneAppItemValue -Item $assignment -Key 'target'
                if ($target -isnot [System.Collections.IDictionary]) { $readable = $false; continue }
                $kind = ([string](Get-IntuneAppItemValue -Item $target -Key '@odata.type')).Trim() -replace '^#microsoft\.graph\.', ''
                if ($kind -ieq 'allLicensedUsersAssignmentTarget' -or $kind -ieq 'allDevicesAssignmentTarget') {
                    # A filtered all-users target is possible coverage, not certain: one unfiltered all-users target of the policy decides (certain).
                    $reachesAll = $true
                    if (-not (Test-IntuneAppTargetFiltered -Target $target)) { $reachesAllCertain = $true }
                    continue
                }
                if ($kind -ine 'groupAssignmentTarget' -and $kind -ine 'exclusionGroupAssignmentTarget') { $readable = $false; continue }
                $groupId = Get-IntuneAppItemValue -Item $target -Key 'groupId'
                # A group id goes into a request address: only a GUID is looked up.
                if ($groupId -isnot [string] -or $groupId.Trim() -notmatch '^[0-9a-fA-F-]{36}$') { $readable = $false; continue }
                if ($kind -ieq 'exclusionGroupAssignmentTarget') { $excludes.Add($groupId.Trim()); continue }
                $includes.Add(@{ GroupId = $groupId.Trim(); Filtered = (Test-IntuneAppTargetFiltered -Target $target) })
            }
            # An assignment this audit cannot read might be an exclusion, so nothing of the policy is taken as certain.
            if (-not $readable) {
                $scopeOk = $false
                $evidence.UnresolvedAllExcept.Add([System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase))
                continue
            }
            # Nothing included: it reaches nobody and its exclusions are moot.
            if ($includes.Count -eq 0 -and -not $reachesAll) { continue }

            $excluded = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $exclusionsKnown = $true
            foreach ($groupId in $excludes) {
                $group = Get-IntuneAppGroupMember -GroupId $groupId -CheckCount
                # An exclusion group that was not read to its end leaves who is excluded unknown (the members it did return are excluded).
                if ($group.AccessUncertain) { $accessGap = $true }
                if ($group.ReadFailed) { $scopeOk = $false }
                if ($group.Failed) { $exclusionsKnown = $false }
                foreach ($member in $group.Members) { [void]$excluded.Add($member) }
            }
            $certain = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $possible = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $includeFailed = $false
            $unfilteredIncludeFailed = $false
            foreach ($include in $includes) {
                $group = Get-IntuneAppGroupMember -GroupId $include.GroupId -CheckCount
                if ($group.AccessUncertain) { $accessGap = $true }
                if ($group.ReadFailed) { $scopeOk = $false }
                if ($group.Failed) { $includeFailed = $true; if (-not $include.Filtered) { $unfilteredIncludeFailed = $true } }
                foreach ($member in $group.Members) {
                    # Owner, 2026-11-07 (B-Unknown clarified): a member the group returned IS in it, so with no filter and every exclusion of this
                    # policy known the policy reaches it for certain, even when a later page failed (the accounts the group never listed are this
                    # policy's open reach: the UnresolvedAllExcept entry below). Where an exclusion group was not read to its end, a member may sit on the
                    # unread page: its reach is not established, so it goes in neither set and reads as unresolved. A filter leaves the reach
                    # open on a complete read: possibly covered. The member is NAMED by the unfinished read, so it is recorded as unresolved unless an
                    # exclusion that was read already settles it.
                    if (-not $exclusionsKnown) { if (-not $excluded.Contains($member)) { [void]$evidence.UnresolvedUpns.Add($member) }; continue }
                    if ($include.Filtered) { [void]$possible.Add($member) } else { [void]$certain.Add($member) }
                }
            }
            foreach ($member in $certain) { if (-not $excluded.Contains($member)) { [void]$evidence.CoveredUpns.Add($member) } }
            foreach ($member in $possible) { if (-not $excluded.Contains($member)) { [void]$possibleUpns.Add($member) } }
            # An all-users policy whose exclusions are all known reaches every account but those.
            # One whose all-users target is only FILTERED possibly reaches them (the reach is indeterminate on a complete read): its own list.
            if ($reachesAll -and $exclusionsKnown) {
                if ($reachesAllCertain) { $evidence.AllUsersPolicyExclusions.Add($excluded) } else { $evidence.PossibleAllUsersExclusions.Add($excluded) }
            }
            # An all-users policy whose exclusions are not all known reaches an unknown set: a partial exclusion list would read every account it does
            # not name as covered for certain, so it is NOT an all-users entry. And an include group not read to its end never listed some accounts.
            # Either way the policy's reach is open for every account except the ones its unread part cannot concern: the exclusions that were read
            # (a known-excluded account is resolved: this policy does not reach it) and, when every exclusion was read and no UNFILTERED include
            # group failed, the members its include groups returned -- the unread pages can only add accounts, and a returned filtered member is
            # possibly covered whatever they hold (an unread page of an unfiltered group could make it covered for certain, so then it stays open).
            # One entry per policy.
            if (($reachesAll -and -not $exclusionsKnown) -or $includeFailed) {
                $notConcerned = [System.Collections.Generic.HashSet[string]]::new($excluded, [StringComparer]::OrdinalIgnoreCase)
                if ($exclusionsKnown -and -not $unfilteredIncludeFailed) { foreach ($member in $possible) { [void]$notConcerned.Add($member) } }
                $evidence.UnresolvedAllExcept.Add($notConcerned)
            }
        }
        foreach ($member in $possibleUpns) { if (-not $evidence.CoveredUpns.Contains($member)) { [void]$evidence.PossiblyCoveredUpns.Add($member) } }
        # A failed enumeration never reports a complete scope: a policy the lists could not show may carry assignments nobody read.
        $evidence.ScopeComplete = ($scopeOk -and -not $accessGap -and $evidence.Complete)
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
        } elseif (-not $scopeOk -or ($evidence.PolicyCount -gt 0 -and -not $evidence.RegistrationsRead)) {
            $note = 'Intune app protection policies - assignments or app registrations not fully read, so who the policies reach is a lower bound'
        }
        if ($null -ne $note) { [void]$SkippedWarnings.Add($note) }
    }
    return $evidence
}

# The four Graph governance features the Entra ID P2 -> P1 downgrade (scenario 200) reads, in the order they are read. Each is something Learn's licensing
# guide says needs Entra ID P2 or ID Governance for the people involved: PimGroups = eligible or time-bound members and owners of a PIM-managed group,
# Approvers = the people who approve PIM activations (directory roles and PIM-managed groups), AccessReviews = reviewers and reviewed users of a live review,
# AccessPackages = users with a delivered access-package assignment. Directory-role PIM and admin roles are read by Get-EntraData itself (PimDataLoaded).
$script:EntraGovernanceFeatures = @('PimGroups', 'Approvers', 'AccessReviews', 'AccessPackages')
# The application permissions each feature's reads need (Learn, the List pages of these APIs; the ReadWrite twin grants the read too). Approvers' directory-role
# policies need only RoleManagement.Read.Directory, which a refusal (403) still detects; the permission named here is the one its group policies need.
$script:EntraGovernanceFeatureScopes = @{
    PimGroups      = @('PrivilegedEligibilitySchedule.Read.AzureADGroup', 'PrivilegedAssignmentSchedule.Read.AzureADGroup')
    Approvers      = @('RoleManagementPolicy.Read.AzureADGroup')
    AccessReviews  = @('AccessReview.Read.All')
    AccessPackages = @('EntitlementManagement.Read.All')
}
# Access review instance states with no current reviewers or reviewed users: finished (Completed, AutoReviewed -- v1.0 accessReviewInstance status --
# and Applied), or not started yet. Any other state, a blank one and AutoReviewing included, is read.
$script:EntraGovernanceIdleReviewStates = @('Completed', 'AutoReviewed', 'Applied', 'NotStarted')
$script:EntraGovernanceGuidPattern = '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'

function Get-EntraGovernanceEvidence {
    <#
    .SYNOPSIS
        Collects tenant-level evidence about the Entra governance features that need Entra ID P2 (or ID Governance): who depends on them, and for whom an
        unfinished read leaves the question open.
    .DESCRIPTION
        Lane C. Scenario 200 proposes Entra ID P2 -> P1; Learn's licensing guide names four groups of people, beside admins and directory-role PIM, who need
        P2 or ID Governance (see $script:EntraGovernanceFeatures). Every list is read through Read-GraphListComplete (a failed, paged-out or malformed read is
        never an empty one; the one exception is the not-PIM-capable rule under PimGroups):
          PimGroups       v1.0 groups (id, groupTypes, securityEnabled, mailEnabled, onPremisesSyncEnabled); every group that CAN be PIM-managed -- a security or Microsoft
                          365 group, not dynamic, not synchronized from on-premises (Learn, PIM for Groups) -- is read BY ID, because the PIM for Groups lists
                          answer only with a groupId or principalId filter: eligibilityScheduleInstances and assignmentScheduleInstances, each with
                          $expand=principal. Every eligibility counts; an assignment counts only when it is time-bound (an endDateTime); a permanent active
                          assignment is ordinary membership. A principal that is a group counts its transitive user members. Once a list kind is refused
                          (403), no further group is asked for it: every one would be refused. A mail-enabled security group (not Microsoft 365) is
                          unsupported only if both lists explicitly return ResourceTypeNotSupported on page one with HTTP 400 and no items.
          Approvers       v1.0 roleManagementPolicies for directory roles (scopeId '/', scopeType DirectoryRole) and for every group with an eligible
                          assignment (scopeType Group), with $expand=rules. In the rule Approval_EndUser_Assignment with isApprovalRequired, every primary and
                          escalation approver counts: singleUser by its userId, groupMembers by the group's transitive user members; any other approver type
                          (the requestor's manager, sponsors, a type this audit does not know) leaves the reach open for every account. Approval with no named
                          approver means, for a directory role, the default approvers (Privileged Role Administrator, Global Administrator): admins, never
                          assessed by 200; PIM for Groups has no default approvers, so such a group policy names nobody to count. Every approval-required
                          policy counts, also one for a role or group nobody is eligible for (errs toward keeping the P2).
          AccessReviews   v1.0 accessReviews definitions, their instances, and for every instance that is not idle (see $script:EntraGovernanceIdleReviewStates)
                          its contactedReviewers (Graph resolves group owners and managers into people) and its decisions' user principals.
          AccessPackages  v1.0 entitlementManagement assignments in state Delivered with $expand=target; a user target counts by its objectId.
        A user counts through IdToUpn (an id it lacks is not an audited account and adds nothing); a reviewer may also count by its userPrincipalName.
        PER ACCOUNT (owner, 2026-11-07, mirroring B-Unknown's F-B2 clarification): a group whose members could not all be read leaves open only the accounts
        it might hold. When -SubjectUpns names the accounts that matter (the Entra ID P2 holders), each one's own transitive group memberships are read once:
        a subject in an unfinished group is a positive (it IS a member), a subject outside every unfinished group is settled, and only a subject whose own read
        failed stays open. Every other unfinished read (a refused or failed list, an unidentifiable participant, an approver type this audit cannot resolve)
        leaves the feature open for every account.
        It NEVER throws: Loaded is $true whenever it ran, and an unexpected error marks every feature it had not finished as open with reason 'Error'. A caller
        decides "completely enumerated" with Test-EvidenceEnumerationComplete only. It returns a hashtable, every key always present:
          Family                  'EntraGovernance'
          Loaded                  [bool] $true whenever the collector ran
          Complete                [bool] every feature read completely and every reach resolved
          FailureReason           '' when Complete; else the first open feature's reason, in feature order
          UnreadSources           [string[]] the features not complete, in feature order
          FeatureReasons          [hashtable] feature -> '' or the FIRST reason it is not complete: 'MissingScope' (consent missing: its permission
                                  is not on the token, or its first read was refused), 'PagingFailure' (a later
                                  page failed), 'MalformedPage', 'Partial' (a page cap, a repeated next link, or a group whose members were not all read),
                                  'Error' (a list failed at its first page with another status, or an unexpected error), 'GroupDiscovery' (PIM-managed groups
                                  could not all be found: the groups list or a group's own PIM list was not read to its end), 'Unidentified' (a participant
                                  with no readable id), 'UnresolvedApprover' (an approver type this audit cannot resolve into people)
          GroupDiscoveryComplete  [bool] the groups list and every candidate group's two PIM lists were read to their end (a not-PIM-capable group excepted)
          CandidateGroupCount     [int] groups that can be PIM-managed
          PimGroupCount           [int] candidate groups with at least one eligible assignment
          DependentUpns           [hashtable] feature -> [HashSet[string]] lower-case UPNs that depend on it (kept from partial reads: what was read is evidence)
          UnresolvedUpns          [hashtable] feature -> [HashSet[string]] accounts an unfinished read named and could not settle
          UnresolvedAllExcept     [List[hashtable]] @{ Feature; Except = [HashSet[string]] }: an unfinished read leaves the feature open for every account
                                  except the ones in Except
        NOTHING else is stored: no group, role, review, package or user name or id, no exception message.
    .PARAMETER IdToUpn
        User object id -> lower-case UPN (SkuInventory's hashtable; any dictionary, or $null, is accepted so that the collector can never fail at binding).
    .PARAMETER SubjectUpns
        The accounts whose reach must be settled when a group's members could not all be read (the Entra ID P2 holders). Optional; without it every
        unfinished group read leaves the feature open for every account.
    .PARAMETER GrantedScopes
        The permissions on the Graph token (Get-EntraData passes Get-MgContext's Scopes: for the app-only connection the token's application roles). A
        feature whose permission in $script:EntraGovernanceFeatureScopes (or its ReadWrite twin) is not here is MissingScope and is not read, even though
        Graph may answer it: probe run 1 (2026-11-08) saw the PIM for Groups by-group lists and the access-package list answer 200 without them. Omitted or
        $null means no permission is known, so every feature is MissingScope: an unknown token never reads as an absence.
    .PARAMETER SkippedWarnings
        Skipped data warnings list; at most one entry is added.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowNull()][System.Collections.IDictionary]$IdToUpn,
        [AllowNull()][AllowEmptyCollection()][string[]]$SubjectUpns = @(),
        [AllowNull()][AllowEmptyCollection()][string[]]$GrantedScopes = $null,
        [System.Collections.Generic.List[string]]$SkippedWarnings
    )

    $features = $script:EntraGovernanceFeatures
    $evidence = @{
        Family                 = 'EntraGovernance'
        Loaded                 = $true
        Complete               = $false
        FailureReason          = ''
        UnreadSources          = [string[]]@($features)
        FeatureReasons         = @{}
        GroupDiscoveryComplete = $false
        CandidateGroupCount    = 0
        PimGroupCount          = 0
        DependentUpns          = @{}
        UnresolvedUpns         = @{}
        UnresolvedAllExcept    = [System.Collections.Generic.List[hashtable]]::new()
    }
    # Groups whose members could not all be read, per feature (settled per subject at the end), and the features whose reading finished.
    $openGroups = @{}
    $accessGaps = @{}
    $independentGaps = @{}
    $finished = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($feature in $features) {
        $evidence.FeatureReasons[$feature] = ''
        $evidence.DependentUpns[$feature] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $evidence.UnresolvedUpns[$feature] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $openGroups[$feature] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    }

    function Register-GovReason {
        # The first reason a feature is not complete is the one it reports.
        param([string]$Feature, [string]$Reason, [switch]$AccessOnly)
        if (-not $AccessOnly) { $independentGaps[$Feature] = $true }
        if ($evidence.FeatureReasons[$Feature] -eq '') { $evidence.FeatureReasons[$Feature] = $Reason }
    }
    function Add-GovOpenAll {
        # An unfinished read that could concern any account: the feature is open for everyone.
        param([string]$Feature, [string]$Reason)
        Register-GovReason $Feature $Reason
        $evidence.UnresolvedAllExcept.Add(@{ Feature = $Feature; Except = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) })
    }
    function Get-GovListReason {
        # A list read that did not complete, in the collector's words: a first-page refusal is a missing consent only for the first list of its kind.
        param($Read, [bool]$RefusalIsScope)
        $reason = [string]$Read.FailureReason
        if ($reason -eq 'MissingScope' -and -not $RefusalIsScope) { $reason = 'Error' }
        if ([string]::IsNullOrWhiteSpace($reason)) { $reason = 'Error' }
        return $reason
    }
    function Get-GovId {
        # A GUID-shaped id, trimmed and lower-case, or ''. Nothing else goes into a request address or a lookup.
        param($Value)
        if ($Value -isnot [string]) { return '' }
        $trimmed = $Value.Trim()
        if ($trimmed -notmatch $script:EntraGovernanceGuidPattern) { return '' }
        return $trimmed.ToLowerInvariant()
    }
    function Get-GovUpnById {
        # The audited account behind a user id, or '' (an id IdToUpn lacks is not an audited account).
        param([string]$Id)
        if ($Id -eq '' -or $null -eq $IdToUpn) { return '' }
        foreach ($key in @($Id, $Id.ToUpperInvariant())) {
            if (Test-IntuneAppItemKey -Item $IdToUpn -Key $key) {
                $upn = Get-IntuneAppItemValue -Item $IdToUpn -Key $key
                if ($upn -is [string] -and $upn.Trim() -ne '') { return $upn.Trim().ToLowerInvariant() }
            }
        }
        return ''
    }
    function Add-GovGroupMember {
        # A group's transitive user members are positives; a group whose members were not all read is open for the accounts it might hold.
        param([string]$Feature, [string]$GroupId)
        $group = Get-IntuneAppGroupMember -GroupId $GroupId -CheckCount
        foreach ($member in $group.Members) { [void]$evidence.DependentUpns[$Feature].Add($member) }
        if ($group.AccessUncertain) { $accessGaps[$Feature] = $true }
        if ($group.Failed) {
            Register-GovReason $Feature 'Partial' -AccessOnly:($group.AccessUncertain -and -not $group.ReadFailed)
            [void]$openGroups[$Feature].Add($GroupId)
        }
    }
    function Add-GovPrincipal {
        # One PIM for Groups instance's principal: a user counts, a group counts its members, a service principal or another directory object counts nobody.
        param([string]$Feature, $Instance)
        $principalId = Get-GovId (Get-IntuneAppItemValue -Item $Instance -Key 'principalId')
        if ($principalId -eq '') { Add-GovOpenAll $Feature 'Unidentified'; return }
        $upn = Get-GovUpnById $principalId
        if ($upn -ne '') { [void]$evidence.DependentUpns[$Feature].Add($upn); return }
        $kind = ([string](Get-IntuneAppItemValue -Item (Get-IntuneAppItemValue -Item $Instance -Key 'principal') -Key '@odata.type')).Trim() -replace '^#microsoft\.graph\.', ''
        # A user IdToUpn does not hold is not audited; a service principal or other object is no person. An unknown kind is read as a group: a principal that
        # is not one leaves its group read unfinished, and the subjects' own memberships settle it.
        if ($kind -ieq 'user' -or ($kind -ne '' -and $kind -ine 'group')) { return }
        Add-GovGroupMember $Feature $principalId
    }
    function Add-GovApprover {
        # The approvers of one role management policy's Approval_EndUser_Assignment rule, when approval is required.
        param($Policy)
        $rules = Get-IntuneAppItemValue -Item $Policy -Key 'rules'
        if ($rules -isnot [System.Collections.IList]) { Add-GovOpenAll 'Approvers' 'Partial'; return }
        foreach ($rule in $rules) {
            if ([string](Get-IntuneAppItemValue -Item $rule -Key 'id') -ne 'Approval_EndUser_Assignment') { continue }
            $setting = Get-IntuneAppItemValue -Item $rule -Key 'setting'
            $required = Get-IntuneAppItemValue -Item $setting -Key 'isApprovalRequired'
            if ($required -isnot [bool]) { Add-GovOpenAll 'Approvers' 'Partial'; continue }
            if (-not $required) { continue }
            $stages = Get-IntuneAppItemValue -Item $setting -Key 'approvalStages'
            if ($stages -isnot [System.Collections.IList]) { Add-GovOpenAll 'Approvers' 'Partial'; continue }
            foreach ($stage in $stages) {
                foreach ($key in 'primaryApprovers', 'escalationApprovers') {
                    $approvers = Get-IntuneAppItemValue -Item $stage -Key $key
                    if ($null -eq $approvers) { continue }
                    if ($approvers -isnot [System.Collections.IList]) { Add-GovOpenAll 'Approvers' 'Partial'; continue }
                    foreach ($approver in $approvers) {
                        $kind = ([string](Get-IntuneAppItemValue -Item $approver -Key '@odata.type')).Trim() -replace '^#microsoft\.graph\.', ''
                        if ($kind -ieq 'singleUser') {
                            $userId = Get-GovId (Get-IntuneAppItemValue -Item $approver -Key 'userId')
                            if ($userId -eq '') { Add-GovOpenAll 'Approvers' 'Unidentified'; continue }
                            $upn = Get-GovUpnById $userId
                            if ($upn -ne '') { [void]$evidence.DependentUpns['Approvers'].Add($upn) }
                        } elseif ($kind -ieq 'groupMembers') {
                            $groupId = Get-GovId (Get-IntuneAppItemValue -Item $approver -Key 'groupId')
                            if ($groupId -eq '') { Add-GovOpenAll 'Approvers' 'Unidentified'; continue }
                            Add-GovGroupMember 'Approvers' $groupId
                        } else {
                            Add-GovOpenAll 'Approvers' 'UnresolvedApprover'
                        }
                    }
                }
            }
        }
    }

    # A feature whose permission is not on the token is consent missing and is not read: a 200 without that permission proves nothing (probe run 1).
    $granted = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($scope in @($GrantedScopes)) { if ($scope -is [string] -and $scope.Trim() -ne '') { [void]$granted.Add($scope.Trim()) } }
    $gated = @{}
    # Candidate groups that are mail-enabled security groups, and the ones among them whose PIM lists Graph refused with 400 (not PIM-capable).
    $mailSecurityGroups = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $notPimCapable = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($feature in $features) {
        $missing = @($script:EntraGovernanceFeatureScopes[$feature] | Where-Object { -not $granted.Contains($_) -and -not $granted.Contains(($_ -replace '\.Read\.', '.ReadWrite.')) })
        if ($missing.Count -gt 0) { $gated[$feature] = $true; Add-GovOpenAll $feature 'MissingScope' }
    }

    try {
        # -- PimGroups: the groups that can be PIM-managed, then each one by id --
        $discoveryOk = $true
        $groupsRead = @{ Items = @(); Complete = $true }
        if ($gated.ContainsKey('PimGroups')) { $discoveryOk = $false }
        else {
            $groupsRead = Read-GraphListComplete -ValidateOrigin -Uri 'v1.0/groups?$select=id,groupTypes,securityEnabled,mailEnabled,onPremisesSyncEnabled&$top=999'
            if ($groupsRead.Complete -ne $true) {
                $discoveryOk = $false
                if ($groupsRead.FailureReason -eq 'MissingScope') { Add-GovOpenAll 'PimGroups' 'MissingScope' } else { Add-GovOpenAll 'PimGroups' 'GroupDiscovery' }
            }
        }
        $candidates = [System.Collections.Generic.List[string]]::new()
        foreach ($group in $groupsRead.Items) {
            $groupId = Get-GovId (Get-IntuneAppItemValue -Item $group -Key 'id')
            # A group whose id cannot be read cannot be asked about: discovery is not complete.
            if ($groupId -eq '') { if ($discoveryOk) { Add-GovOpenAll 'PimGroups' 'GroupDiscovery' }; $discoveryOk = $false; continue }
            $groupTypes = @(Get-IntuneAppItemValue -Item $group -Key 'groupTypes' | ForEach-Object { [string]$_ })
            if ($groupTypes -contains 'DynamicMembership') { continue }
            if ((Get-IntuneAppItemValue -Item $group -Key 'onPremisesSyncEnabled') -eq $true) { continue }
            if ((Get-IntuneAppItemValue -Item $group -Key 'securityEnabled') -ne $true -and $groupTypes -notcontains 'Unified') { continue }
            if ((Get-IntuneAppItemValue -Item $group -Key 'securityEnabled') -eq $true -and (Get-IntuneAppItemValue -Item $group -Key 'mailEnabled') -eq $true -and $groupTypes -notcontains 'Unified') {
                [void]$mailSecurityGroups.Add($groupId)
            }
            $candidates.Add($groupId)
        }
        $evidence.CandidateGroupCount = $candidates.Count
        $pimGroups = [System.Collections.Generic.List[string]]::new()
        $refused = @{ Eligibility = $false; Assignment = $false }
        $askedOnce = @{ Eligibility = $false; Assignment = $false }
        foreach ($groupId in $candidates) {
            $reads = @{}
            foreach ($list in 'Eligibility', 'Assignment') {
                if ($refused[$list]) { continue }
                $collection = if ($list -eq 'Eligibility') { 'eligibilityScheduleInstances' } else { 'assignmentScheduleInstances' }
                $read = Read-GraphListComplete -ValidateOrigin -DeferPimWarning -Uri ("v1.0/identityGovernance/privilegedAccess/group/$collection" + '?$filter=groupId eq ''' + $groupId + '''&$expand=principal')
                $read.ItemCount = $read.Items.Count
                $reads[$list] = $read
                # Preserve known positives even if the other read fails.
                if ($list -eq 'Eligibility' -and $read.Items.Count -gt 0) { $pimGroups.Add($groupId) }
                foreach ($instance in $read.Items) {
                    if ($list -eq 'Assignment' -and $null -eq (Get-IntuneAppItemValue -Item $instance -Key 'endDateTime')) { continue }
                    Add-GovPrincipal 'PimGroups' $instance
                }
            }
            # Both endpoints already refused consent. The first pair recorded the gap.
            if ($reads.Count -eq 0) { continue }
            $state = Get-LoaPimGroupReadState -MailSecurityGroup ($mailSecurityGroups.Contains($groupId)) -Reads $reads
            if ($state -eq 'Unsupported') {
                [void]$notPimCapable.Add($groupId)
                Write-Log 'PIM group unsupported: both lists returned ResourceTypeNotSupported.' -Level INFO
                continue
            }
            $issues = [System.Collections.Generic.List[string]]::new()
            foreach ($list in 'Eligibility', 'Assignment') {
                # A skipped list was already reported when consent was refused.
                if (!$reads.ContainsKey($list)) { continue }
                $read = $reads[$list]
                if (!$read.Complete) {
                    $issues.Add("$list $($read.FailureReason) page $($read.FailedPage) status $($read.Status)")
                    if ($read.FailureReason -eq 'MissingScope' -and !$askedOnce[$list]) {
                        $refused[$list] = $true
                        Add-GovOpenAll 'PimGroups' 'MissingScope'
                    } else { Add-GovOpenAll 'PimGroups' 'GroupDiscovery' }
                }
                $askedOnce[$list] = $true
            }
            if ($state -eq 'Incomplete') {
                $discoveryOk = $false
                if ($issues.Count -gt 0) {
                    Write-Log "PIM group discovery incomplete: $($issues -join ', ')" -Level WARN
                }
            }
        }
        $evidence.PimGroupCount = $pimGroups.Count
        $evidence.GroupDiscoveryComplete = $discoveryOk
        [void]$finished.Add('PimGroups')

        # -- Approvers: directory roles, then every PIM-managed group with an eligible assignment --
        $directoryPolicies = Read-GraphListComplete -ValidateOrigin -Uri 'v1.0/policies/roleManagementPolicies?$filter=scopeId eq ''/'' and scopeType eq ''DirectoryRole''&$expand=rules'
        if ($directoryPolicies.Complete -ne $true) { Add-GovOpenAll 'Approvers' (Get-GovListReason $directoryPolicies $true) }
        foreach ($policy in $directoryPolicies.Items) { Add-GovApprover $policy }
        # Approvers of a PIM-managed group nobody found are approvers nobody read.
        if (-not $discoveryOk) { Add-GovOpenAll 'Approvers' 'GroupDiscovery' }
        $policyFirst = $true
        # The directory-role policies above need only RoleManagement.Read.Directory; the group policies need the PIM for Groups policy permission.
        if (-not $gated.ContainsKey('Approvers')) {
            foreach ($groupId in $pimGroups) {
                $read = Read-GraphListComplete -ValidateOrigin -Uri ('v1.0/policies/roleManagementPolicies?$filter=scopeId eq ''' + $groupId + ''' and scopeType eq ''Group''&$expand=rules')
                if ($read.Complete -ne $true) {
                    $reason = Get-GovListReason $read $policyFirst
                    Add-GovOpenAll 'Approvers' $reason
                    if ($reason -eq 'MissingScope') { break }
                }
                $policyFirst = $false
                foreach ($policy in $read.Items) { Add-GovApprover $policy }
            }
        }
        [void]$finished.Add('Approvers')

        # -- AccessReviews: definitions, instances, and for every instance that is not idle its reviewers and reviewed users --
        $definitions = @{ Items = @(); Complete = $true }
        if (-not $gated.ContainsKey('AccessReviews')) {
            $definitions = Read-GraphListComplete -ValidateOrigin -Uri 'v1.0/identityGovernance/accessReviews/definitions?$select=id,status'
            if ($definitions.Complete -ne $true) { Add-GovOpenAll 'AccessReviews' (Get-GovListReason $definitions $true) }
        }
        foreach ($definition in $definitions.Items) {
            $definitionId = Get-GovId (Get-IntuneAppItemValue -Item $definition -Key 'id')
            if ($definitionId -eq '') { Add-GovOpenAll 'AccessReviews' 'Unidentified'; continue }
            $instances = Read-GraphListComplete -ValidateOrigin -Uri ('v1.0/identityGovernance/accessReviews/definitions/' + $definitionId + '/instances?$select=id,status')
            if ($instances.Complete -ne $true) { Add-GovOpenAll 'AccessReviews' (Get-GovListReason $instances $false) }
            foreach ($instance in $instances.Items) {
                $status = ([string](Get-IntuneAppItemValue -Item $instance -Key 'status')).Trim()
                if ($script:EntraGovernanceIdleReviewStates -contains $status) { continue }
                $instanceId = Get-GovId (Get-IntuneAppItemValue -Item $instance -Key 'id')
                if ($instanceId -eq '') { Add-GovOpenAll 'AccessReviews' 'Unidentified'; continue }
                $instanceBase = 'v1.0/identityGovernance/accessReviews/definitions/' + $definitionId + '/instances/' + $instanceId
                $reviewers = Read-GraphListComplete -ValidateOrigin -Uri ($instanceBase + '/contactedReviewers?$select=id,userPrincipalName')
                if ($reviewers.Complete -ne $true) { Add-GovOpenAll 'AccessReviews' (Get-GovListReason $reviewers $false) }
                foreach ($reviewer in $reviewers.Items) {
                    $upn = Get-IntuneAppItemValue -Item $reviewer -Key 'userPrincipalName'
                    if ($upn -is [string] -and $upn.Trim() -ne '') { [void]$evidence.DependentUpns['AccessReviews'].Add($upn.Trim().ToLowerInvariant()); continue }
                    $reviewerId = Get-GovId (Get-IntuneAppItemValue -Item $reviewer -Key 'id')
                    if ($reviewerId -eq '') { Add-GovOpenAll 'AccessReviews' 'Unidentified'; continue }
                    $upn = Get-GovUpnById $reviewerId
                    if ($upn -ne '') { [void]$evidence.DependentUpns['AccessReviews'].Add($upn) }
                }
                $decisions = Read-GraphListComplete -ValidateOrigin -Uri ($instanceBase + '/decisions?$select=id,principal')
                if ($decisions.Complete -ne $true) { Add-GovOpenAll 'AccessReviews' (Get-GovListReason $decisions $false) }
                foreach ($decision in $decisions.Items) {
                    $principal = Get-IntuneAppItemValue -Item $decision -Key 'principal'
                    if ($principal -isnot [System.Collections.IDictionary]) { Add-GovOpenAll 'AccessReviews' 'Unidentified'; continue }
                    $kind = ([string](Get-IntuneAppItemValue -Item $principal -Key '@odata.type')).Trim() -replace '^#microsoft\.graph\.', ''
                    # A reviewed group, service principal or other identity is no person; an identity whose kind cannot be read could be one.
                    if ($kind -ne '' -and $kind -ine 'userIdentity') { continue }
                    $principalId = Get-GovId (Get-IntuneAppItemValue -Item $principal -Key 'id')
                    if ($principalId -eq '') { Add-GovOpenAll 'AccessReviews' 'Unidentified'; continue }
                    $upn = Get-GovUpnById $principalId
                    if ($upn -ne '') { [void]$evidence.DependentUpns['AccessReviews'].Add($upn) }
                }
            }
        }
        [void]$finished.Add('AccessReviews')

        # -- AccessPackages: delivered assignments and their target --
        $assignments = @{ Items = @(); Complete = $true }
        if (-not $gated.ContainsKey('AccessPackages')) {
            $assignments = Read-GraphListComplete -ValidateOrigin -Uri 'v1.0/identityGovernance/entitlementManagement/assignments?$filter=state eq ''Delivered''&$expand=target'
            if ($assignments.Complete -ne $true) { Add-GovOpenAll 'AccessPackages' (Get-GovListReason $assignments $true) }
        }
        foreach ($assignment in $assignments.Items) {
            $target = Get-IntuneAppItemValue -Item $assignment -Key 'target'
            if ($target -isnot [System.Collections.IDictionary]) { Add-GovOpenAll 'AccessPackages' 'Unidentified'; continue }
            $subjectType = Get-IntuneAppItemValue -Item $target -Key 'subjectType'
            # A service principal target is no person. Any other subject type (user, notSpecified, unknownFutureValue, none) could be one, so it is read
            # through IdToUpn: an object id that is no audited account adds nothing anyway.
            if ($subjectType -is [string] -and $subjectType.Trim() -ieq 'servicePrincipal') { continue }
            $objectId = Get-GovId (Get-IntuneAppItemValue -Item $target -Key 'objectId')
            if ($objectId -eq '') { Add-GovOpenAll 'AccessPackages' 'Unidentified'; continue }
            $upn = Get-GovUpnById $objectId
            if ($upn -ne '') { [void]$evidence.DependentUpns['AccessPackages'].Add($upn) }
        }
        [void]$finished.Add('AccessPackages')

        # -- Per account: the groups whose members were not all read. Each subject's own memberships settle it, one read per subject. --
        $openFeatures = @($features | Where-Object { $openGroups[$_].Count -gt 0 })
        if ($openFeatures.Count -gt 0) {
            $subjects = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($subject in @($SubjectUpns)) { if ($subject -is [string] -and $subject.Trim() -ne '') { [void]$subjects.Add($subject.Trim().ToLowerInvariant()) } }
            $upnToId = @{}
            if ($null -ne $IdToUpn) {
                foreach ($key in @($IdToUpn.Keys)) {
                    $value = $IdToUpn[$key]
                    if ($value -is [string] -and $subjects.Contains($value.Trim())) { $upnToId[$value.Trim().ToLowerInvariant()] = [string]$key }
                }
            }
            $settled = @{}
            foreach ($feature in $openFeatures) { $settled[$feature] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
            foreach ($subject in $subjects) {
                $subjectId = ''
                if ($upnToId.ContainsKey($subject)) { $subjectId = Get-GovId $upnToId[$subject] }
                if ($subjectId -eq '') { continue }
                $memberOf = Read-GraphListComplete -MembershipKey id -Uri ('v1.0/users/' + $subjectId + '/transitiveMemberOf/microsoft.graph.group?$select=id&$top=999')
                if ($memberOf.Complete -ne $true) { continue }
                $groupIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                foreach ($group in $memberOf.Items) { $id = Get-GovId (Get-IntuneAppItemValue -Item $group -Key 'id'); if ($id -ne '') { [void]$groupIds.Add($id) } }
                foreach ($feature in $openFeatures) {
                    $inOpenGroup = @($openGroups[$feature] | Where-Object { $groupIds.Contains($_) }).Count -gt 0
                    # A member of an unfinished group IS a member: a positive. A subject outside every unfinished group is settled.
                    if ($inOpenGroup) { [void]$evidence.DependentUpns[$feature].Add($subject) }
                    # Reverse omission cannot disprove membership of a hidden group.
                    if ($inOpenGroup -or -not $accessGaps[$feature]) { [void]$settled[$feature].Add($subject) }
                }
            }
            foreach ($feature in $openFeatures) { $evidence.UnresolvedAllExcept.Add(@{ Feature = $feature; Except = $settled[$feature] }) }
        }
    } catch {
        # Never rethrown, and the message is neither printed nor logged: it can carry a tenant, a person or an id. The type and the line are enough. Every
        # feature whose reading had not finished is open for everyone: what was not read is not an absence.
        foreach ($feature in $features) { if (-not $finished.Contains($feature)) { Add-GovOpenAll $feature 'Error' } }
        $errorLine = 0
        if ($null -ne $_.InvocationInfo) { $errorLine = $_.InvocationInfo.ScriptLineNumber }
        Write-Log "Entra governance evidence stopped by an unexpected error ($($_.Exception.GetType().Name), line $errorLine)" -Level ERROR
    }

    $unread = @($features | Where-Object { $evidence.FeatureReasons[$_] -ne '' })
    $evidence.UnreadSources = [string[]]$unread
    if ($unread.Count -gt 0) { $evidence.FailureReason = $evidence.FeatureReasons[$unread[0]] }
    $evidence.Complete = ($unread.Count -eq 0)
    $warningFeatures = @($unread | Where-Object { -not $accessGaps[$_] -or $independentGaps[$_] })

    if ($evidence.Complete) {
        Write-Host "  Entra governance read completely ($($evidence.PimGroupCount) PIM-managed group(s) of $($evidence.CandidateGroupCount) candidate(s))." -ForegroundColor Green
    } elseif ($warningFeatures.Count) {
        Write-Warning "  Entra governance not fully read: $(($warningFeatures | ForEach-Object { "$_ ($($evidence.FeatureReasons[$_]))" }) -join ', ')."
    }
    $counts = ($features | ForEach-Object { "$_=$($evidence.DependentUpns[$_].Count)" }) -join ' '
    Write-Log "Entra governance evidence: complete=$($evidence.Complete) reason=$($evidence.FailureReason) candidates=$($evidence.CandidateGroupCount) pimGroups=$($evidence.PimGroupCount) notPimCapable=$($notPimCapable.Count) discovery=$($evidence.GroupDiscoveryComplete) dependents: $counts"
    if ($null -ne $SkippedWarnings -and $warningFeatures.Count) {
        if (@($warningFeatures | Where-Object { $evidence.FeatureReasons[$_] -eq 'MissingScope' }).Count -gt 0) {
            [void]$SkippedWarnings.Add('Entra governance (PIM for Groups, approvers, access reviews, access packages) - the app registration lacks a governance read permission; re-run the setup script and grant admin consent')
        } else {
            [void]$SkippedWarnings.Add("Entra governance (PIM for Groups, approvers, access reviews, access packages) - not fully read ($($warningFeatures -join ', '))")
        }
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

# A role that master already knew was incomplete must never acquire a credit.
# Only a structurally successful read with one of the two new gaps qualifies.
function Test-LoaRetainedRoleExclusion {
    param($Policy,$Data)
    if (-not $Policy.ExcludeRolesIncomplete -or -not $Data.AdminRolesLoaded -or
        -not $Data.IncompleteRoleTemplates) { return $false }
    $eligible = $false
    foreach ($role in $Policy.ExcludeRoles) {
        if (-not $Data.IncompleteRoleTemplates.Contains($role)) { continue }
        if ($Data.RoleReadFailures[$role] -or -not $Data.RoleGroups[$role]) { return $false }
        $gap = $false
        foreach ($group in $Data.RoleGroups[$role].Keys) {
            $read = $Data.GroupReadEvidence[$group]
            if ($read.Complete) { continue }
            if (-not $read.FirstComplete) { return $false }
            $short = $read.FirstCause -eq 'CountShortfall' -and $null -ne $read.FirstCount -and
                     -not $read.AccessGap -and $read.Recovery -ne 'Recovered'
            $access = $read.AccessGap -and $read.Grant -ne 'Granted' -and
                      $read.Visibility -in 'Hidden','Unresolved' -and $read.Cause -eq 'MembershipAccess'
            if (-not ($short -or $access)) { return $false }
            $gap = $true
        }
        if (-not $gap) { return $false }
        $eligible = $true
    }
    return $eligible
}

function Get-LoaCaScopeEvidence {
    # No directory calls here. The four legacy outputs price the account.
    # Only verified inclusions with settled exclusions populate the display view.
    param($EntraData, $AllUPNs, $GuestUpns)
    $map = @{General=@{}; Risk=@{}; ScopedGeneral=@{}; ScopedRisk=@{}
             UnknownGeneral=@{}; UnknownRisk=@{}; Evidence=@{}}
    $listGap = if ($EntraData.CaPoliciesSkipped) { 'MalformedPolicy' }
               elseif (-not $EntraData.CaDataLoaded) { 'PolicyList' }
    $dims = 'General','ScopedGeneral','Risk','ScopedRisk'
    foreach ($u in $AllUPNs) {
        $record = @{Source='Mapped'; Markers=@()}
        foreach ($dim in $dims) {
            $record[$dim] = @{Matches=@{}; Causes=@()}
            if ($listGap) { $record[$dim].Causes += $listGap }
        }
        $map.Evidence[$u] = $record
    }

    foreach ($kind in 'General','Risk') {
        $prefix = if ($kind -eq 'General') { 'Ca' } else { 'Risk' }
        $pricing = @{}
        $sequence = 0
        foreach ($bucket in 'IncludeAll','Scoped') {
            $all = $bucket -eq 'IncludeAll'
            foreach ($policy in $EntraData[$prefix+'Policies'+$bucket]) {
                $sequence++
                $key = if ($policy.PolicyKey) { $policy.PolicyKey } else { "fixture-$sequence" }
                $label = if ([string]::IsNullOrWhiteSpace($policy.Name)) { 'Unnamed policy' } else { $policy.Name }
                $retain = Test-LoaRetainedRoleExclusion $policy $EntraData
                $open = @{}
                foreach ($side in 'Include','Exclude') {
                    foreach ($group in $policy[$side+'Groups']) {
                        if (-not $EntraData.GroupReadEvidence[$group].Complete) { $open[$side]=$true }
                    }
                }
                # A failed large expansion can put a scoped policy in the pricing
                # blanket. Its verified people still belong to the scoped evidence.
                $scoped = -not $all -or $policy.ScopedTarget
                $include = $policy.ConfirmedInclude ?? $policy.IncludedUpns
                $exclude = $policy.ConfirmedExclude ?? $policy.ExcludedUpns
                $dimensions = @($kind)
                if ($scoped) { $dimensions += "Scoped$kind" }
                $targets = $AllUPNs
                if (-not ($all -or $open.Include -or $policy.IncludeRolesIncomplete -or $policy.IncludesGuests)) {
                    $targets = $policy.IncludedUpns
                }
                foreach ($u in $targets) {
                    if (-not $AllUPNs.Contains($u) -or $policy.ExcludedUpns.Contains($u)) { continue }
                    $guest = $GuestUpns.Contains($u)
                    if ($guest -and $policy.ExcludesGuests) { continue }
                    $guestMatch = $guest -and $policy.IncludesGuests
                    $priced = $all -or $policy.IncludedUpns.Contains($u) -or $guestMatch
                    if ($priced -and (-not $policy.ExcludeRolesIncomplete -or $retain)) {
                        if (-not $pricing[$u]) { $pricing[$u] = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
                        # A guest already credited by name did not acquire a scoped flag on the guest-only pass.
                        $newName = $pricing[$u].Add($policy.Name)
                        if (-not $all -and ($newName -or $policy.IncludedUpns.Contains($u))) { $map["Scoped$kind"][$u]=$true }
                    }
                    if (($priced -and $policy.ExcludeRolesIncomplete) -or (-not $priced -and $policy.IncludeRolesIncomplete)) {
                        $map["Unknown$kind"][$u]=$true
                    }

                    if ($exclude.Contains($u)) {
                        # A member verified before a failed large exclusion is outside.
                        # The legacy size shortcut can still retain a charge for pricing.
                        if ($priced -and (-not $policy.ExcludeRolesIncomplete -or $retain)) {
                            foreach ($dim in $dimensions) { $map.Evidence[$u][$dim].RetainedExclusion = $true }
                        }
                        continue
                    }
                    $inside = -not $scoped -or $guestMatch -or $include.Contains($u)
                    $causes = @()
                    if (-not $inside) {
                        if ($open.Include) { $causes += 'DirectInclusion' }
                        if ($policy.EvidenceIncludeRolesIncomplete -or $policy.IncludeRolesIncomplete) { $causes += 'RoleInclusion' }
                        if (-not $causes.Count) { continue }
                    }
                    if ($open.Exclude) { $causes += 'DirectExclusion' }
                    if ($policy.ExcludeRolesIncomplete) { $causes += 'RoleExclusion' }
                    foreach ($dim in $dimensions) {
                        $entry = $map.Evidence[$u][$dim]
                        if ($causes.Count) {
                            foreach ($reason in $causes) {
                                if ($reason -notin $entry.Causes) { $entry.Causes += $reason }
                            }
                        } else { $entry.Matches[$key]=$label }
                    }
                }
            }
        }
        foreach ($kv in $pricing.GetEnumerator()) { $map[$kind][$kv.Key] = ($kv.Value | Sort-Object) -join '; ' }
    }
    foreach ($record in $map.Evidence.Values) {
        foreach ($dim in $dims) {
            $entry = $record[$dim]
            $entry.Count = $entry.Matches.Count
            $entry.Labels = if ($entry.Count) { ($entry.Matches.Values | Sort-Object) -join '; ' } else { '' }
            $entry.Remove('Matches')
            $entry.State = if ($entry.Count) { 'Covered' } elseif ($entry.Causes.Count) { 'Unknown' } else { 'NotCovered' }
            if ($entry.RetainedExclusion -and $entry.State -eq 'NotCovered') {
                $entry.Note = 'The account is excluded from a policy whose group list was incomplete. The estimate retains a provisional licensing allowance.'
            } elseif ($entry.State -eq 'Unknown') {
                $subject = if ($dim -like '*Risk') { 'risk-based Conditional Access' } else { 'Conditional Access' }
                $entry.Note = if ('RoleExclusion' -in $entry.Causes) {
                    'The audit could not confirm whether this account is excluded through its role.'
                } elseif ('DirectExclusion' -in $entry.Causes) {
                    "The audit could not confirm whether a group excludes this account from $subject."
                } elseif ('DirectInclusion' -in $entry.Causes) {
                    "The audit could not confirm whether a group includes this account in $subject."
                } elseif ('RoleInclusion' -in $entry.Causes) {
                    'The audit could not confirm whether a role brings this account into Conditional Access scope.'
                } elseif ($EntraData.CaPoliciesSkipped -or $EntraData.CaPoliciesScoped.Count -or $EntraData.CaPoliciesIncludeAll.Count -or
                          $EntraData.RiskPoliciesScoped.Count -or $EntraData.RiskPoliciesIncludeAll.Count) {
                    'The policy list was incomplete, so Conditional Access coverage is uncertain.'
                } else { 'The audit could not read the Conditional Access policy list.' }
            }
            # Enumeration already has its own whole-source token.
            if (($entry.State -eq 'Unknown' -and $entry.Causes.Count -gt [int][bool]$listGap) -or
                # EntraCA retains P1 on an incomplete list. Only a specific risk
                # marker preserves the unpriced P2 disclosure on a retained exclusion.
                ($entry.RetainedExclusion -and -not $entry.Count -and ($dim -eq 'Risk' -or ($dim -eq 'General' -and -not $listGap)))) {
                $record.Markers += "EntraCA$dim"
            }
        }
    }
    return $map
}

Export-ModuleMember -Function Get-EntraData, Get-LoaCaScopeEvidence, Get-IntuneAppProtectionEvidence, Get-EntraGovernanceEvidence, ConvertTo-UtcDate
