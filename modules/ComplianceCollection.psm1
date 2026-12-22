# modules/ComplianceCollection.psm1
# Collects Purview compliance posture data via Security & Compliance PowerShell.
# Self-contained: manages its own S&C connection using the same cert auth as EXO.
# Gracefully returns empty data if S&C connection fails or is skipped.
#
# Exports: Get-CompliancePosture

Set-StrictMode -Version Latest

# Why a Security & Compliance read failed, for the DLP right guard: access denied only where the
# service said so; anything else is a failed read whose cause the audit does not assert.
function Get-LoaDlpFailureState {
    param($ErrorRecord)
    if ($ErrorRecord -is [System.Management.Automation.ErrorRecord] -and "$($ErrorRecord.CategoryInfo.Category)" -eq 'PermissionDenied') {
        return 'AccessDenied'
    }
    if ("$ErrorRecord" -match '(?i)access\s+(is\s+)?denied|unauthorized|forbidden|\(40[13]\)|isn''t assigned to you|not assigned to you') {
        return 'AccessDenied'
    }
    return 'Failed'
}

# Membership of every sender group an Exchange DLP selector names. A direct member is positive
# evidence. A group is Complete only when the directory index and both member reads ended without
# error; only then can an indexed account be shown not to be a member.
function Get-LoaDlpSenderMembership {
    param([AllowEmptyCollection()][object[]]$Policies)
    $groups = @{}
    $identities = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $groupIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($policy in @($Policies)) {
        if ($null -eq $policy -or "$($policy.Mode)" -in 'Disable', 'PendingDeletion') { continue }
        foreach ($selector in 'ExchangeSenderMemberOf', 'ExchangeSenderMemberOfException') {
            if (-not $policy.PSObject.Properties[$selector]) { continue }
            foreach ($entry in @($policy.PSObject.Properties[$selector].Value)) {
                $id = ConvertFrom-LoaDlpSenderGroupEntry -Entry $entry
                if ($id) { [void]$groupIds.Add($id) }
            }
        }
    }
    if ($groupIds.Count -eq 0) { return @{ Groups = $groups; Identities = $identities } }

    $idToUpn = @{}
    $indexComplete = $false
    try {
        Get-MgUser -All -Property Id,UserPrincipalName -ErrorAction Stop | ForEach-Object {
            if ($_.Id -and $_.UserPrincipalName) {
                $upn = "$($_.UserPrincipalName)".Trim().ToLowerInvariant()
                $idToUpn["$($_.Id)"] = $upn
                [void]$identities.Add($upn)
            }
        }
        $indexComplete = $true
    } catch {
        Write-Log "DLP sender groups: the directory index could not be read completely: $($_.Exception.Message)" -Level WARN
    }

    $completeCount = 0
    foreach ($groupId in $groupIds) {
        $direct = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $all = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $complete = $false
        $accessGap = Test-LoaMembershipUnavailable $groupId
        try {
            Get-MgGroupMember -GroupId $groupId -All -ErrorAction Stop | ForEach-Object {
                if ($_.Id -and $idToUpn.ContainsKey("$($_.Id)")) { [void]$direct.Add($idToUpn["$($_.Id)"]); [void]$all.Add($idToUpn["$($_.Id)"]) }
            }
            Get-MgGroupTransitiveMember -GroupId $groupId -All -ErrorAction Stop | ForEach-Object {
                if ($_.Id -and $idToUpn.ContainsKey("$($_.Id)")) { [void]$all.Add($idToUpn["$($_.Id)"]) }
            }
            $complete = $indexComplete -and -not $accessGap
        } catch {
            if (-not $accessGap) { Write-Log "DLP sender groups: a member read failed" -Level WARN }
        }
        if ($complete) { $completeCount++ }
        $groups[$groupId] = @{ Complete = $complete; DirectUpns = $direct; AllUpns = $all }
    }
    Write-Log "DLP sender groups: $($groups.Count) referenced, $completeCount read completely"
    return @{ Groups = $groups; Identities = $identities }
}

# What one policy says about one scoped account. The workload a policy names it for is kept per policy: a policy
# that names it for Exchange says nothing about Teams chat.
function Add-LoaDlpScopeMembership {
    param([hashtable]$Info, [string]$Policy, [string]$Workload)
    if ($Policy -notin $Info.Policies) { [void]$Info.Policies.Add($Policy) }
    [void]$Info.Workloads.Add($Workload)
    if (-not $Info.ContainsKey('WorkloadPolicies')) { $Info.WorkloadPolicies = @{} }
    if (-not $Info.WorkloadPolicies.ContainsKey($Workload)) { $Info.WorkloadPolicies[$Workload] = [System.Collections.Generic.List[string]]::new() }
    if ($Policy -notin $Info.WorkloadPolicies[$Workload]) { [void]$Info.WorkloadPolicies[$Workload].Add($Policy) }
}

function Get-CompliancePosture {
<#
.SYNOPSIS
    Connects to Security & Compliance PowerShell, collects DLP policies,
    sensitivity labels, and retention policies, then disconnects.
.DESCRIPTION
    Uses the same certificate auth as EXO (Exchange.ManageAsApp permission).
    The S&C connection is optional -- failure returns a hashtable with Loaded=$false.
    Call with -SkipCompliance to skip entirely (e.g., when running quick audits).
.PARAMETER ConnectionState
    Hashtable from Connect-LOA containing ClientId, TenantId, CertificateThumbprint.
.PARAMETER SkipCompliance
    Skip S&C collection entirely. Returns empty data.
.PARAMETER SkippedWarnings
    Optional [List[string]] accumulator (same contract as the sibling collection
    modules). Each failed per-collection fetch (DLP / labels / retention) adds an
    entry so it reaches the orchestrator's end-of-run warning rollup.
.OUTPUTS
    Hashtable with keys: Loaded, DlpPoliciesLoaded, SensitivityLabelsLoaded,
    RetentionPoliciesLoaded, DlpPolicies, DlpPolicyCount, SensitivityLabels,
    SensitivityLabelCount, RetentionPolicies, RetentionPolicyCount, HasAnyPurviewConfig.
    DlpPoliciesLoaded/SensitivityLabelsLoaded/RetentionPoliciesLoaded are independent --
    Get-DlpCompliancePolicy/Get-Label/Get-RetentionCompliancePolicy each run in their own
    try/catch, so any ONE can fail (e.g. a Purview RBAC role gap) while Loaded stays $true
    overall; consumers must check the specific flag before treating a zero count as
    confirmed rather than unmeasured (2026-07-12 real-tenant audit finding).
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][hashtable]$ConnectionState,
        [switch]$SkipCompliance,
        # DR-024 (PR-2 Task 19): optional accumulator matching the sibling collection
        # modules -- a per-collection failure (DLP/labels/retention) previously reached
        # only the log, never the orchestrator's end-of-run warning rollup. Guard with
        # `$null -ne` (PR #56 idiom: an empty List coerces to $false).
        [System.Collections.Generic.List[string]]$SkippedWarnings
    )

    # Must carry EVERY key the success-path return (line ~387) produces. Consumers
    # (285-PurviewUnderutilized, 260-BizPremiumSecurityWaste, 080-FrontlinePipeline) read
    # DlpHasE5Coverage / DlpHasE5Any / DlpUserScope etc. WITHOUT ContainsKey guards, so a
    # short $emptyResult on any early-return path (-SkipCompliance, missing connection,
    # failed Connect-IPPSSession) fed $null into those scenarios and made them assess every
    # tenant as having zero Purview deployed -- false PURVIEW_UNDERUTILIZED / BIZ_PREMIUM_WASTE.
    $emptyResult = @{
        Loaded                = $false
        DlpPoliciesLoaded     = $false
        SensitivityLabelsLoaded = $false
        RetentionPoliciesLoaded = $false
        DlpPolicies           = @()
        DlpPolicyCount        = 0
        DlpHasE3Coverage      = $false
        DlpHasE5Coverage      = $false
        DlpHasE3Any           = $false
        DlpHasE5Any           = $false
        DlpE3Workloads        = ''
        DlpE5Workloads        = ''
        DlpE3ScopedWorkloads  = ''
        DlpE5ScopedWorkloads  = ''
        DlpUserScope          = @{}
        DlpReadState          = 'NotRun'
        DlpSenderGroups       = @{}
        DlpIdentityUpns       = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        DlpGroupScopeCount    = 0
        DlpUnresolvedEntries  = @()
        DlpGroupsResolved     = 0
        SensitivityLabels     = @()
        SensitivityLabelCount = 0
        RetentionPolicies     = @()
        RetentionPolicyCount  = 0
        HasAnyPurviewConfig   = $false
    }

    if ($SkipCompliance) {
        Write-Log "Compliance collection skipped (-SkipCompliance)" -Level INFO
        return $emptyResult
    }

    # Validate connection state has required keys
    $appId    = $ConnectionState.ClientId
    $tenantId = $ConnectionState.TenantId
    $certThumb = $ConnectionState.CertificateThumbprint
    if (-not $appId -or -not $tenantId -or -not $certThumb) {
        Write-Log "Compliance collection skipped: missing ClientId/TenantId/CertificateThumbprint" -Level WARN
        $emptyResult['DlpReadState'] = 'Failed'
        return $emptyResult
    }

    # Derive org domain from Graph (needed for Connect-IPPSSession -Organization).
    # Also capture ALL verified domains -- used to reverse OneDrive personal-site path
    # segments back to UPNs (the encoding replaces both '.' and '@' with '_', so the
    # only reliable reconstruction is to match a known verified domain suffix).
    $orgDomain = $null
    $verifiedDomains = @()
    try {
        $allVerified = @((Get-MgOrganization).VerifiedDomains)
        # Sort longest-first so a sub-domain (sub.contoso.com) is matched before its
        # parent (contoso.com) when reversing a OneDrive path suffix -- otherwise
        # "john_sub_contoso_com" would resolve to john.sub@contoso.com (wrong user).
        $verifiedDomains = @($allVerified | Select-Object -ExpandProperty Name | Sort-Object { $_.Length } -Descending)
        $orgDomain = $allVerified |
            Where-Object { $_.IsInitial -eq $true } |
            Select-Object -First 1 -ExpandProperty Name
    } catch {
        Write-Log "Compliance collection: could not determine org domain" -Level WARN
    }
    if (-not $orgDomain) {
        Write-Log "Compliance collection skipped: no initial domain found" -Level WARN
        $emptyResult['DlpReadState'] = 'Failed'
        return $emptyResult
    }

    # Connect to Security & Compliance PowerShell
    Write-Host "  Connecting to Security & Compliance ..." -ForegroundColor DarkCyan
    $scConnected = $false
    try {
        Connect-IPPSSession -AppId $appId -CertificateThumbPrint $certThumb `
            -Organization $orgDomain -ShowBanner:$false -WarningAction SilentlyContinue
        $scConnected = $true
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "  S&C connected"
        } else {
            Write-Host "  S&C connected" -ForegroundColor Green
        }
        Write-Log "Security & Compliance connected via cert auth (org: $orgDomain)"
    } catch {
        Write-Log "Security & Compliance connection failed (optional): $($_.Exception.Message)" -Level WARN
        Write-Warning "  S&C connection failed -- compliance posture data unavailable: $($_.Exception.Message)"
        $emptyResult['DlpReadState'] = Get-LoaDlpFailureState -ErrorRecord $_
        return $emptyResult
    }

    # Collect DLP policies. The read counts as complete only when it ends with no error of either
    # kind: policies emitted before a failure are kept as positive evidence, never as the whole list.
    $dlpStream = [System.Collections.Generic.List[object]]::new()
    $dlpPoliciesLoaded = $false
    $dlpReadState = 'Failed'
    $dlpErrors = @()
    $dlpFailure = $null
    try {
        Get-DlpCompliancePolicy -ErrorAction SilentlyContinue -ErrorVariable dlpErrors |
            Select-Object Name, Mode, Priority, Workload, Enabled,
                ExchangeLocation, SharePointLocation, OneDriveLocation,
                TeamsLocation, EndpointDlpLocation, ThirdPartyAppDlpLocation,
                ExchangeSender, ExchangeSenderException,
                ExchangeSenderMemberOf, ExchangeSenderMemberOfException,
                ExchangeAdaptiveScopes, ExchangeAdaptiveScopesException,
                SharePointLocationException, SharePointAdaptiveScopes, SharePointAdaptiveScopesException,
                OneDriveLocationException, OneDriveAdaptiveScopes, OneDriveAdaptiveScopesException,
                OneDriveSharedBy, OneDriveSharedByMemberOf,
                ExceptIfOneDriveSharedBy, ExceptIfOneDriveSharedByMemberOf,
                TeamsLocationException, TeamsAdaptiveScopes, TeamsAdaptiveScopesException,
                EndpointDlpLocationException, EndpointDlpAdaptiveScopes, EndpointDlpAdaptiveScopesException,
                PolicyRBACScopes |
            ForEach-Object { $dlpStream.Add($_) }
        if (@($dlpErrors).Count -gt 0) { $dlpFailure = @($dlpErrors)[0] }
    } catch {
        $dlpFailure = $_
    }
    $dlpPolicies = @($dlpStream.ToArray())
    if ($null -eq $dlpFailure) {
        $dlpPoliciesLoaded = $true
        $dlpReadState = 'Complete'
        Write-Log "DLP policies: $($dlpPolicies.Count) found"
    } else {
        $dlpReadState = Get-LoaDlpFailureState -ErrorRecord $dlpFailure
        Write-Log "Get-DlpCompliancePolicy failed: $dlpFailure" -Level WARN
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Compliance: DLP policies - $dlpFailure") }
    }

    $senderMembership = Get-LoaDlpSenderMembership -Policies $dlpPolicies

    # Analyze DLP workload coverage tiers
    # "Coverage" = tenant-wide ("All"), "Any" = at least one policy targets the workload (even scoped)
    $dlpHasE3Coverage = $false    # Exchange/SharePoint/OneDrive on All with nothing narrowing it
    $dlpHasE5Coverage = $false    # Teams or Endpoint on All with nothing narrowing it
    $dlpHasE5Any      = $false    # Teams or Endpoint targeted at all (even scoped)
    $dlpHasE3Any      = $false    # Exchange/SharePoint/OneDrive targeted at all (even scoped)
    $dlpE5Workloads = [System.Collections.Generic.List[string]]::new()
    $dlpE3Workloads = [System.Collections.Generic.List[string]]::new()
    $dlpE5ScopedWorkloads = [System.Collections.Generic.List[string]]::new()
    $dlpE3ScopedWorkloads = [System.Collections.Generic.List[string]]::new()
    # An All entry is tenant-wide only where nothing read from the policy narrows it, or may.
    foreach ($p in $dlpPolicies) {
        if ($p.Mode -eq 'Disable' -or $p.Mode -eq 'PendingDeletion') { continue }
        # E5-exclusive workloads
        if ($p.TeamsLocation -and $p.TeamsLocation.Count -gt 0) {
            $dlpHasE5Any = $true
            if ('Teams Chat' -notin $dlpE5ScopedWorkloads) { [void]$dlpE5ScopedWorkloads.Add('Teams Chat') }
            if ((Get-LoaDlpAllScope -Policy $p -Location 'TeamsLocation') -eq 'Wide') {
                $dlpHasE5Coverage = $true
                if ('Teams Chat' -notin $dlpE5Workloads) { [void]$dlpE5Workloads.Add('Teams Chat') }
            }
        }
        if ($p.EndpointDlpLocation -and $p.EndpointDlpLocation.Count -gt 0) {
            $dlpHasE5Any = $true
            if ('Endpoint DLP' -notin $dlpE5ScopedWorkloads) { [void]$dlpE5ScopedWorkloads.Add('Endpoint DLP') }
            if ((Get-LoaDlpAllScope -Policy $p -Location 'EndpointDlpLocation') -eq 'Wide') {
                $dlpHasE5Coverage = $true
                if ('Endpoint DLP' -notin $dlpE5Workloads) { [void]$dlpE5Workloads.Add('Endpoint DLP') }
            }
        }
        # E3-level workloads
        if ($p.ExchangeLocation -and $p.ExchangeLocation.Count -gt 0) {
            $dlpHasE3Any = $true
            if ('Exchange' -notin $dlpE3ScopedWorkloads) { [void]$dlpE3ScopedWorkloads.Add('Exchange') }
            if ((Get-LoaDlpAllScope -Policy $p -Location 'ExchangeLocation') -eq 'Wide') {
                $dlpHasE3Coverage = $true
                if ('Exchange' -notin $dlpE3Workloads) { [void]$dlpE3Workloads.Add('Exchange') }
            }
        }
        if ($p.SharePointLocation -and $p.SharePointLocation.Count -gt 0) {
            $dlpHasE3Any = $true
            if ('SharePoint' -notin $dlpE3ScopedWorkloads) { [void]$dlpE3ScopedWorkloads.Add('SharePoint') }
            if ((Get-LoaDlpAllScope -Policy $p -Location 'SharePointLocation') -eq 'Wide') {
                $dlpHasE3Coverage = $true
                if ('SharePoint' -notin $dlpE3Workloads) { [void]$dlpE3Workloads.Add('SharePoint') }
            }
        }
        if ($p.OneDriveLocation -and $p.OneDriveLocation.Count -gt 0) {
            $dlpHasE3Any = $true
            if ('OneDrive' -notin $dlpE3ScopedWorkloads) { [void]$dlpE3ScopedWorkloads.Add('OneDrive') }
            if ((Get-LoaDlpAllScope -Policy $p -Location 'OneDriveLocation') -eq 'Wide') {
                $dlpHasE3Coverage = $true
                if ('OneDrive' -notin $dlpE3Workloads) { [void]$dlpE3Workloads.Add('OneDrive') }
            }
        }
    }
    Write-Log "DLP coverage: E3-level=$dlpHasE3Coverage ($($dlpE3Workloads -join ', ')), E5-level=$dlpHasE5Coverage ($($dlpE5Workloads -join ', '))"
    Write-Log "DLP scoped:   E3-any=$dlpHasE3Any ($($dlpE3ScopedWorkloads -join ', ')), E5-any=$dlpHasE5Any ($($dlpE5ScopedWorkloads -join ', '))"

    # ── Per-user DLP scope resolution ────────────────────────────────────────
    # When DLP policies target specific users/groups (not "All"), extract the
    # email-like values from Exchange/Teams locations and build a per-user lookup.
    # This enables scenario 285 to differentiate "user in DLP scope" from "user
    # NOT in any DLP scope" instead of repeating the same tenant-level finding.
    $dlpUserScope = @{}   # lowercase email -> @{ Policies = [List]; Workloads = [Set] }
    $dlpGroupScope = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($p in $dlpPolicies) {
        if ($p.Mode -eq 'Disable' -or $p.Mode -eq 'PendingDeletion') { continue }
        # Collect scoped location entries (non-"All") that look like email addresses
        $scopedEntries = @()
        $policyWorkloads = [System.Collections.Generic.List[string]]::new()
        foreach ($locProp in @(
            @{ Prop = 'ExchangeLocation';     Workload = 'Exchange' },
            @{ Prop = 'TeamsLocation';         Workload = 'Teams Chat' },
            @{ Prop = 'OneDriveLocation';      Workload = 'OneDrive' },
            @{ Prop = 'EndpointDlpLocation';   Workload = 'Endpoint DLP' }
        )) {
            $locValues = $p.($locProp.Prop)
            if (-not $locValues -or $locValues.Count -eq 0) { continue }
            if (@($locValues | ForEach-Object { "$_".Trim() }) -icontains 'All') { continue }  # names nobody; 285 reads an All entry from the policies
            [void]$policyWorkloads.Add($locProp.Workload)
            foreach ($entry in $locValues) {
                $entryStr = "$entry".Trim().ToLower()
                if ($entryStr -match '@') {
                    # Email address -- direct user or group
                    $scopedEntries += @{ Email = $entryStr; Workload = $locProp.Workload }
                } elseif ($locProp.Prop -eq 'OneDriveLocation' -and $entryStr -match '/personal/([^/]+)') {
                    # OneDrive personal-site path, e.g. ".../personal/john_doe_contoso_com".
                    # The encoding replaces every '.' AND the '@' with '_', so it is lossy.
                    # Reconstruct by matching a known verified-domain suffix: for domain
                    # "contoso.com" the encoded suffix is "_contoso_com"; strip it and turn
                    # the remaining local-part underscores back into dots. The old code blindly
                    # replaced the LAST '.' with '@' and produced "john.doe.contoso@com" --
                    # a guaranteed-invalid address for every multi-label domain.
                    $odSeg = $Matches[1].ToLower()
                    $odUpn = $null
                    foreach ($vd in $verifiedDomains) {
                        $encDomain = '_' + ($vd.ToLower() -replace '\.', '_')
                        if ($odSeg.EndsWith($encDomain) -and $odSeg.Length -gt $encDomain.Length) {
                            $localPart = $odSeg.Substring(0, $odSeg.Length - $encDomain.Length) -replace '_', '.'
                            $odUpn = "$localPart@$($vd.ToLower())"
                            break
                        }
                    }
                    if ($odUpn) {
                        $scopedEntries += @{ Email = $odUpn; Workload = 'OneDrive' }
                    } else {
                        # No verified-domain match -- record as unresolvable rather than
                        # emit a wrong address that silently matches no user.
                        [void]$dlpGroupScope.Add($entryStr)
                    }
                } else {
                    # Non-email entry (group display name without @) -- track as unresolvable group
                    [void]$dlpGroupScope.Add($entryStr)
                }
            }
        }
        # Populate per-user scope lookup
        foreach ($se in $scopedEntries) {
            $key = $se.Email
            if (-not $dlpUserScope.ContainsKey($key)) {
                $dlpUserScope[$key] = @{
                    Policies  = [System.Collections.Generic.List[string]]::new()
                    Workloads = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                }
            }
            Add-LoaDlpScopeMembership -Info $dlpUserScope[$key] -Policy $p.Name -Workload $se.Workload
        }
    }
    if ($dlpGroupScope.Count -gt 0) {
        Write-Log "DLP group references to resolve: $($dlpGroupScope -join '; ')"
    }
    Write-Log "DLP per-user scope: $($dlpUserScope.Count) directly scoped identities, $($dlpGroupScope.Count) group references to resolve"

    # ── Resolve DLP group references via Graph ───────────────────────────────
    # DLP policies often scope to groups by display name. Resolve each group to
    # its Entra ID, expand members, and add them to $dlpUserScope.
    # Uses Get-MgGroup (read-only, Group.Read.All) -- already connected via Connect-MgGraph.
    $dlpGroupsResolved = 0
    $dlpGroupsFailed   = 0
    # Which entries did not resolve: a card may only suppose an account is covered through the policy that holds one.
    $dlpUnresolved     = [System.Collections.Generic.List[string]]::new()
    $dlpMembersAdded   = 0
    if ($dlpGroupScope.Count -gt 0) {
        Write-Host "  Resolving $($dlpGroupScope.Count) DLP scoped entries via Graph ..." -ForegroundColor DarkCyan
        # Build a case-insensitive displayName → UPN index for user resolution
        # S&C stores display names in lowercase; Graph eq filter is case-sensitive.
        # A single Get-MgUser -All call with minimal properties is faster and more
        # reliable than per-name Graph queries with casing issues.
        $dlpNameToUpn = @{}
        try {
            $allUsers = @(Get-MgUser -All -Property DisplayName,UserPrincipalName -ErrorAction Stop)
            foreach ($u in $allUsers) {
                if ($u.DisplayName -and $u.UserPrincipalName) {
                    $dlpNameToUpn[$u.DisplayName.ToLower()] = $u.UserPrincipalName.ToLower()
                }
            }
            Write-Log "  Built displayName index: $($dlpNameToUpn.Count) users"
        } catch {
            Write-Log "  Failed to build displayName index: $($_.Exception.Message)" -Level WARN
        }
        # Build a map: entry name -> list of { PolicyName, Workloads } from the policies that reference it
        $groupPolicyMap = @{}
        foreach ($p in $dlpPolicies) {
            if ($p.Mode -eq 'Disable' -or $p.Mode -eq 'PendingDeletion') { continue }
            foreach ($locProp in @(
                @{ Prop = 'ExchangeLocation';  Workload = 'Exchange' },
                @{ Prop = 'TeamsLocation';      Workload = 'Teams Chat' },
                @{ Prop = 'OneDriveLocation';   Workload = 'OneDrive' },
                @{ Prop = 'EndpointDlpLocation'; Workload = 'Endpoint DLP' }
            )) {
                $locValues = $p.($locProp.Prop)
                if (-not $locValues -or $locValues.Count -eq 0 -or @($locValues | ForEach-Object { "$_".Trim() }) -icontains 'All') { continue }
                foreach ($entry in $locValues) {
                    $entryStr = "$entry".Trim()
                    if ($dlpGroupScope.Contains($entryStr)) {
                        $key = $entryStr.ToLower()
                        if (-not $groupPolicyMap.ContainsKey($key)) { $groupPolicyMap[$key] = @() }
                        $groupPolicyMap[$key] += @{ Policy = $p.Name; Workload = $locProp.Workload }
                    }
                }
            }
        }
        foreach ($entryName in $dlpGroupScope) {
            # Skip literal "all" entries (case-insensitive): they name no group
            if ($entryName -ieq 'all') {
                Write-Log "  DLP scope entry 'all': skipped (names no group)" -Level DEBUG
                continue
            }
            # Leading comma forces the empty-array else-branch to stay a real array rather than
            # collapse to $null -- a long-standing PowerShell behavior where output-collecting
            # constructs (if/else, functions) flatten an empty array unless wrapped (see
            # 100-CopilotAdoption.ps1). Consumed below via foreach, which is null-safe either way,
            # but kept consistent so it doesn't silently break if this is ever consumed via
            # .Contains()/.Count instead.
            $policyEntries = if ($groupPolicyMap.ContainsKey($entryName.ToLower())) { $groupPolicyMap[$entryName.ToLower()] } else { , @() }
            $escapedName = $entryName -replace "'","''"
            $resolved = $false
            $accessGap = $false

            # Strategy 1: Try as a USER display name (S&C often stores person names without @)
            # Use the pre-built displayName→UPN index (case-insensitive) to avoid Graph filter casing issues
            try {
                $usr = $null
                if ($dlpNameToUpn.ContainsKey($entryName)) {
                    $usr = @{ UserPrincipalName = $dlpNameToUpn[$entryName] }
                }
                if ($usr) {
                    $upn = "$($usr.UserPrincipalName)".Trim().ToLower()
                    Write-Log "  DLP scope '$entryName' resolved as user '$upn'"
                    if (-not $dlpUserScope.ContainsKey($upn)) {
                        $dlpUserScope[$upn] = @{
                            Policies  = [System.Collections.Generic.List[string]]::new()
                            Workloads = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                        }
                    }
                    foreach ($pe in $policyEntries) {
                        Add-LoaDlpScopeMembership -Info $dlpUserScope[$upn] -Policy $pe.Policy -Workload $pe.Workload
                    }
                    $dlpGroupsResolved++
                    $dlpMembersAdded++
                    $resolved = $true
                }
            } catch {
                # Strategy 1 (user-name lookup) failed for this entry -- non-fatal, Strategy 2
                # (group resolution) is tried next below. DEBUG only: this is expected flow
                # control (most scope entries are groups, not users), not an error worth a WARN.
                Write-Log "  DLP scope '$entryName': user-name resolution failed, trying group strategies" -Level DEBUG -ErrorRecord $_
            }

            if ($resolved) { continue }

            # Strategy 2: Try as a GROUP (exact filter on displayName, mail, mailNickname)
            try {
                $grp = $null
                foreach ($filterProp in @('displayName','mail','mailNickname')) {
                    $filterStr = "$filterProp eq '$escapedName'"
                    try {
                        $grp = Get-MgGroup -Filter $filterStr -Property Id,DisplayName,Mail -Top 1 -ErrorAction Stop
                    } catch {
                        # Expected: not every entry matches every filter property -- the loop
                        # tries the next one. DEBUG only, same reasoning as Strategy 1 above.
                        Write-Log "  DLP scope '$entryName': group filter '$filterProp' lookup failed, trying next" -Level DEBUG -ErrorRecord $_
                    }
                    if ($grp) { break }
                }
                # Strategy 2b: fuzzy search with -Search (ConsistencyLevel eventual)
                if (-not $grp) {
                    $searchStr = "`"displayName:$entryName`""
                    try {
                        $searchResults = @(Get-MgGroup -Search $searchStr -ConsistencyLevel eventual -Property Id,DisplayName,Mail -Top 5 -ErrorAction Stop)
                        $grp = $searchResults | Where-Object { $_.DisplayName -ieq $entryName } | Select-Object -First 1
                        if (-not $grp -and $searchResults.Count -eq 1) { $grp = $searchResults[0] }
                    } catch {
                        # Exhausted all resolution strategies for this entry -- it falls through
                        # to the unresolvable-group-scope count below. DEBUG only, same
                        # reasoning as the two catches above.
                        Write-Log "  DLP scope '$entryName': fuzzy group search failed" -Level DEBUG -ErrorRecord $_
                    }
                }
                if ($grp) {
                    $groupId = if ($grp -is [array]) { $grp[0].Id } else { $grp.Id }
                    $grpName = if ($grp -is [array]) { $grp[0].DisplayName } else { $grp.DisplayName }
                    $accessGap = Test-LoaMembershipUnavailable $groupId
                    $members = @(Get-MgGroupMember -GroupId $groupId -All -Property Id -ErrorAction Stop)
                    $memberCount = 0
                    foreach ($m in $members) {
                        $memberUpn = $null
                        if ($m.AdditionalProperties -and $m.AdditionalProperties.ContainsKey('userPrincipalName')) {
                            $memberUpn = $m.AdditionalProperties['userPrincipalName']
                        }
                        if (-not $memberUpn) { continue }
                        $memberUpn = $memberUpn.Trim().ToLower()
                        if (-not $dlpUserScope.ContainsKey($memberUpn)) {
                            $dlpUserScope[$memberUpn] = @{
                                Policies  = [System.Collections.Generic.List[string]]::new()
                                Workloads = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                            }
                        }
                        foreach ($pe in $policyEntries) {
                            Add-LoaDlpScopeMembership -Info $dlpUserScope[$memberUpn] -Policy $pe.Policy -Workload $pe.Workload
                        }
                        $memberCount++
                    }
                    $dlpMembersAdded += $memberCount
                    if (-not $accessGap) {
                        $dlpGroupsResolved++
                        Write-Log "  DLP group '$grpName' ($groupId): $memberCount members resolved"
                        $resolved = $true
                    }
                }
            } catch {
                if (-not $accessGap) { Write-Log "  DLP scope '$entryName': group resolution failed -- $($_.Exception.Message)" -Level WARN }
            }

            if (-not $resolved) {
                if (-not $accessGap) { Write-Log "  DLP scope '$entryName': not found as user or group in Entra ID" -Level WARN }
                $dlpGroupsFailed++
                [void]$dlpUnresolved.Add($entryName)
            }
        }
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            if ($dlpGroupsFailed -gt 0) { Write-Host "  DLP group resolution: $dlpGroupsResolved resolved, $dlpGroupsFailed failed, $dlpMembersAdded member entries added" -ForegroundColor $(if ($dlpGroupsFailed -eq 0) { 'Green' } else { 'Yellow' }) }
        } else {
            Write-Host "  DLP group resolution: $dlpGroupsResolved resolved, $dlpGroupsFailed failed, $dlpMembersAdded member entries added" -ForegroundColor $(if ($dlpGroupsFailed -eq 0) { 'Green' } else { 'Yellow' })
        }
    }
    Write-Log "DLP per-user scope (after group resolution): $($dlpUserScope.Count) scoped identities"

    # Collect sensitivity labels
    $labels = @()
    $sensitivityLabelsLoaded = $true
    try {
        $labels = @(Get-Label -ErrorAction SilentlyContinue | Select-Object Name, DisplayName, Priority, ParentLabelDisplay, ContentType, Disabled)
        $labels = @($labels | Where-Object { -not $_.Disabled })  # only active labels
        Write-Log "Sensitivity labels: $($labels.Count) active"
    } catch {
        Write-Log "Get-Label failed: $($_.Exception.Message)" -Level WARN
        $sensitivityLabelsLoaded = $false
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Compliance: sensitivity labels - $($_.Exception.Message)") }
    }

    # Collect retention policies
    $retentionPolicies = @()
    $retentionPoliciesLoaded = $true
    try {
        $retentionPolicies = @(Get-RetentionCompliancePolicy -ErrorAction SilentlyContinue | Select-Object Name, Mode, Enabled, Workload)
        Write-Log "Retention policies: $($retentionPolicies.Count) found"
    } catch {
        Write-Log "Get-RetentionCompliancePolicy failed: $($_.Exception.Message)" -Level WARN
        $retentionPoliciesLoaded = $false
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Compliance: retention policies - $($_.Exception.Message)") }
    }

    # Disconnect S&C (shares the EXO module, so use Disconnect-ExchangeOnline carefully)
    # Note: Connect-IPPSSession reuses the ExchangeOnlineManagement module -- disconnecting
    # here would kill the EXO session too, which other in-flight collection could still need.
    # We leave it connected here; the orchestrator's COMPLETION block (Invoke-M365LOA.ps1) is
    # the one that calls Disconnect-ExchangeOnline (best-effort, gated on the cmdlet being
    # resolvable -- NOT on $ConnectionState.ExoConnected, since this S&C session connects
    # independently of the EXO connect and must be cleaned up even when EXO failed), which
    # also ends this S&C session since they share the same underlying connection.

    $hasAnyPurview = ($dlpPolicies.Count -gt 0 -or $labels.Count -gt 0 -or $retentionPolicies.Count -gt 0)

    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "  Compliance posture: $($dlpPolicies.Count) DLP policies, $($labels.Count) sensitivity labels, $($retentionPolicies.Count) retention policies"
    } else {
        Write-Host "  Compliance posture: $($dlpPolicies.Count) DLP policies, $($labels.Count) sensitivity labels, $($retentionPolicies.Count) retention policies" -ForegroundColor $(if ($hasAnyPurview) { 'Green' } else { 'Yellow' })
    }

    return @{
        Loaded                = $true
        DlpPoliciesLoaded     = $dlpPoliciesLoaded
        SensitivityLabelsLoaded = $sensitivityLabelsLoaded
        RetentionPoliciesLoaded = $retentionPoliciesLoaded
        DlpPolicies           = $dlpPolicies
        DlpPolicyCount        = $dlpPolicies.Count
        DlpHasE3Coverage      = $dlpHasE3Coverage
        DlpHasE5Coverage      = $dlpHasE5Coverage
        DlpE3Workloads        = $dlpE3Workloads -join ', '
        DlpE5Workloads        = $dlpE5Workloads -join ', '
        DlpHasE5Any           = $dlpHasE5Any
        DlpHasE3Any           = $dlpHasE3Any
        DlpE5ScopedWorkloads  = $dlpE5ScopedWorkloads -join ', '
        DlpE3ScopedWorkloads  = $dlpE3ScopedWorkloads -join ', '
        SensitivityLabels     = $labels
        SensitivityLabelCount = $labels.Count
        RetentionPolicies     = $retentionPolicies
        RetentionPolicyCount  = $retentionPolicies.Count
        HasAnyPurviewConfig   = $hasAnyPurview
        DlpUserScope          = $dlpUserScope
        DlpReadState          = $dlpReadState
        DlpSenderGroups       = $senderMembership.Groups
        DlpIdentityUpns       = $senderMembership.Identities
        DlpGroupScopeCount    = $dlpGroupsFailed
        DlpUnresolvedEntries  = @($dlpUnresolved)
        DlpGroupsResolved     = $dlpGroupsResolved
    }
}

Export-ModuleMember -Function Get-CompliancePosture
