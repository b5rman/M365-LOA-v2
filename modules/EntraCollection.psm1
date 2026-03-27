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
    try {
        $pimGroupCache = @{}
        function Resolve-PimPrincipal {
            param([string]$PrincipalId, [string]$MemberType)
            if ($idToUpn.ContainsKey($PrincipalId)) { return @($idToUpn[$PrincipalId]) }
            if ($pimGroupCache.ContainsKey($PrincipalId)) { return $pimGroupCache[$PrincipalId] }
            $groupUpns = [System.Collections.Generic.List[string]]::new()
            try {
                $gUri = "https://graph.microsoft.com/v1.0/groups/$PrincipalId/transitiveMembers/microsoft.graph.user?`$select=userPrincipalName&`$top=999"
                while ($gUri) {
                    $gResp = Invoke-GraphWithRetry -Method GET -Uri $gUri
                    if (-not $gResp) { break }
                    foreach ($gm in $gResp['value']) { $gmUpn = $gm['userPrincipalName']; if ($gmUpn) { $groupUpns.Add($gmUpn.ToString().Trim().ToLower()) } }
                    $gUri = $gResp['@odata.nextLink']
                }
            } catch { Write-Log "PIM principal expansion failed for $PrincipalId" -Level WARN }
            $pimGroupCache[$PrincipalId] = $groupUpns.ToArray()
            return $pimGroupCache[$PrincipalId]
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

        Write-Host "  PIM eligible: $($lkpPimEligibleRoles.Count) user(s); Active: $($lkpPimActiveRoles.Count) user(s)." -ForegroundColor Green
    } catch {
        Write-Log "PIM not available (requires Entra P2)" -Level WARN -ErrorRecord $_
        Write-Host "  PIM not available (requires Entra ID P2) - skipping." -ForegroundColor DarkGray
        if ($SkippedWarnings) { [void]$SkippedWarnings.Add("PIM role schedule instances - requires Entra ID P2") }
    }

    # ── [8/12] Admin role assignments ──
    Write-Host "`n[8/12] Fetching admin role assignments ..." -ForegroundColor Cyan
    Write-Log "[8/12] Fetching admin role assignments"
    $lkpAdminRoles = @{}
    $lkpRoleTemplateMembers = @{}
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
                } catch { }
            }
        }
        Write-Host "  $($lkpAdminRoles.Count) user(s) with admin roles." -ForegroundColor Green
    } catch {
        Write-Log "Admin role assignments retrieval failed" -Level ERROR -ErrorRecord $_
        Write-Warning "  Could not retrieve admin roles: $($_.Exception.Message)"
        if ($SkippedWarnings) { [void]$SkippedWarnings.Add("Admin role assignments - $($_.Exception.Message)") }
    }

    # ── Conditional Access policies ──
    try {
        $script:__caGroupMemberCache = @{}
        function Get-GroupUserUpns {
            param([string]$GroupId)
            if (-not $GroupId) { return ,[System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
            if ($script:__caGroupMemberCache.ContainsKey($GroupId)) { return ,$script:__caGroupMemberCache[$GroupId] }
            $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $memberCount = $null
            try {
                $countUri = "https://graph.microsoft.com/v1.0/groups/$GroupId/transitiveMembers/`$count"
                $memberCount = Invoke-MgGraphRequest -Method GET -Uri $countUri -Headers @{ 'ConsistencyLevel' = 'eventual' }
            } catch { }
            if ($null -ne $memberCount -and [int]$memberCount -gt 10000) {
                [void]$set.Add("[ALL_TENANT]")
                $script:__caGroupMemberCache[$GroupId] = $set
                return ,$set
            }
            $uri = "https://graph.microsoft.com/v1.0/groups/$GroupId/transitiveMembers/microsoft.graph.user?`$select=userPrincipalName&`$top=999"
            $success = $false
            try {
                while ($uri) {
                    $resp = Invoke-GraphWithRetry -Method GET -Uri $uri
                    if (-not $resp) { break }
                    $members = $resp['value']; if (-not $members) { break }
                    foreach ($m in $members) { $mUpn = $m['userPrincipalName']; if ($mUpn) { [void]$set.Add($mUpn.ToLower()) } }
                    $uri = $resp['@odata.nextLink']
                }
                $success = $true
            } catch { }
            if ($success) { $script:__caGroupMemberCache[$GroupId] = $set }
            return ,$set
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

                    $sir = $conds['signInRiskLevels']; $usr = $conds['userRiskLevels']
                    $hasRisk = ($sir -and ($sir -is [System.Collections.IEnumerable]) -and @($sir).Count -gt 0) -or
                               ($usr -and ($usr -is [System.Collections.IEnumerable]) -and @($usr).Count -gt 0)

                    if ($hasRisk) {
                        $riskPolicyCount++
                        if ($targetsAll) {
                            [void]$riskPoliciesIncludeAll.Add(@{ Name = $polName; ExcludedUpns = $excluded })
                        } else {
                            $included = New-UpnHashSet
                            Add-UpnsFromUserIds  -Set $included -UserIds $includeUsers
                            Add-UpnsFromGroupIds -Set $included -GroupIds $includeGroups
                            Add-UpnsFromRoleIds  -Set $included -RoleIds $includeRoles
                            if ($included.Contains("[ALL_TENANT]")) {
                                [void]$included.Remove("[ALL_TENANT]")
                                [void]$riskPoliciesIncludeAll.Add(@{ Name = $polName; ExcludedUpns = $excluded })
                            } else {
                                [void]$riskPoliciesScoped.Add(@{ Name = $polName; IncludedUpns = $included; ExcludedUpns = $excluded })
                            }
                        }
                    } else {
                        $caPolicyCount++
                        if ($targetsAll) {
                            [void]$caPoliciesIncludeAll.Add(@{ Name = $polName; ExcludedUpns = $excluded })
                        } else {
                            $included = New-UpnHashSet
                            Add-UpnsFromUserIds  -Set $included -UserIds $includeUsers
                            Add-UpnsFromGroupIds -Set $included -GroupIds $includeGroups
                            Add-UpnsFromRoleIds  -Set $included -RoleIds $includeRoles
                            if ($included.Contains("[ALL_TENANT]")) {
                                [void]$included.Remove("[ALL_TENANT]")
                                [void]$caPoliciesIncludeAll.Add(@{ Name = $polName; ExcludedUpns = $excluded })
                            } else {
                                [void]$caPoliciesScoped.Add(@{ Name = $polName; IncludedUpns = $included; ExcludedUpns = $excluded })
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

        if ($riskPolicyCount -gt 0 -or $caPolicyCount -gt 0) {
            Write-Host "  CA policies: $caPolicyCount general (P1), $riskPolicyCount risk-based (P2)." -ForegroundColor Green
        } else {
            Write-Host "  No enabled Conditional Access policies detected." -ForegroundColor DarkGray
        }
    } catch {
        Write-Log "Conditional Access policies retrieval failed" -Level ERROR -ErrorRecord $_
        Write-Warning "  Could not retrieve CA policies: $($_.Exception.Message)"
        if ($SkippedWarnings) { [void]$SkippedWarnings.Add("Conditional Access policies - $($_.Exception.Message)") }
    }

    # ── [8c/12] Intune managed devices ──
    Write-Host "`n[8c/12] Fetching Intune managed device inventory ..." -ForegroundColor Cyan
    Write-Log "[8c/12] Fetching Intune managed device inventory"
    $lkpManagedDeviceCount = @{}
    $managedDevicesLoaded = $false
    try {
        $mdUri = "v1.0/deviceManagement/managedDevices?`$select=id,userPrincipalName&`$top=999"
        $mdTotal = 0
        while ($mdUri) {
            $mdPage = Invoke-GraphWithRetry -Method GET -Uri $mdUri
            $mdItems = $mdPage['value']
            if ($mdItems) {
                foreach ($dev in $mdItems) {
                    $devUpn = if ($dev -is [hashtable] -or $dev -is [System.Collections.IDictionary]) { $dev['userPrincipalName'] } else { $dev.userPrincipalName }
                    if ($devUpn) {
                        $devKey = $devUpn.ToString().Trim().ToLower()
                        if ($lkpManagedDeviceCount.ContainsKey($devKey)) { $lkpManagedDeviceCount[$devKey]++ }
                        else { $lkpManagedDeviceCount[$devKey] = 1 }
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
        if ($SkippedWarnings) { [void]$SkippedWarnings.Add("Intune managed devices - $($_.Exception.Message)") }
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
        ManagedDevicesLoaded   = $managedDevicesLoaded
    }
}

Export-ModuleMember -Function Get-EntraData
