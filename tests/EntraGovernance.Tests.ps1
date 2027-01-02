# EntraGovernance.Tests.ps1 -- Lane C: the Graph governance evidence that decides scenario 200's Entra ID P2 -> P1 downgrade and the 232 route it releases.
#
#   - EntraCollection's Get-EntraGovernanceEvidence: PIM-managed-group discovery (every group that can be PIM-managed, read by id), PIM for Groups eligible
#     and time-bound members and owners, PIM activation approvers, access reviews, access packages, each list through Read-GraphListComplete; the
#     per-account settlement of an unfinished group read; never throws; never stores a name, id or message.
#   - Helpers' Get-EntraGovernanceState (NotRun / Present / Unknown / Absent, per account) and Get-EntraGovernanceText (the sentences).
#   - Scenario 200 in each evidence state, the 232 chain, the two ordering rules (Get-WinningRecommendation; Test-WholeAccountRouteBooked), the user row
#     and the executive summary.
#   - The owner-run probe tools/Invoke-GovernanceProbe.ps1 (counts and labels only; the discovery-completeness cross-check).
# Owner decisions: evidence first (2026-11-02); C-Unknown = Savings 0, Review, card visible, the actual gap named (2026-11-07); per account as B-Unknown's
# F-B2; the Azure exclusion sentence once, only with the collector. Everything runs offline on synthetic contoso.com data.
using module ..\modules\Classes.psm1

Set-StrictMode -Version Latest

BeforeAll {
    Set-StrictMode -Version Latest
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\EntraCollection.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\GraphCollection.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\PbiActivityCollection.psm1" -Force -DisableNameChecking
    $script:egRoot = Split-Path -Parent $PSScriptRoot
    $script:egSkuData = Initialize-SkuData -ScriptRoot $script:egRoot
    $script:egScenarios = @(Import-Scenarios -Path (Join-Path $script:egRoot 'scenarios'))
    $script:egFeatures = @('PimGroups', 'Approvers', 'AccessReviews', 'AccessPackages')
    $script:egAzure = 'Azure-resource PIM is outside this assessment.'

    function script:New-EgSet { param([string[]]$Items = @()) $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); foreach ($i in $Items) { [void]$set.Add($i) }; , $set }

    # An evidence object as the collector returns it. -Reasons: feature -> reason (missing = complete). -Dependents / -Named: feature -> UPNs. -AllExcept: a
    # list of @{ Feature; Except = UPNs }.
    function script:New-EgEvidence {
        param([hashtable]$Reasons = @{}, [hashtable]$Dependents = @{}, [hashtable]$Named = @{}, [object[]]$AllExcept = @(), [bool]$Loaded = $true)
        $ev = @{
            Family = 'EntraGovernance'; Loaded = $Loaded; Complete = $false; FailureReason = ''; UnreadSources = [string[]]@(); FeatureReasons = @{}
            GroupDiscoveryComplete = $true; CandidateGroupCount = 0; PimGroupCount = 0; DependentUpns = @{}; UnresolvedUpns = @{}
            UnresolvedAllExcept = [System.Collections.Generic.List[hashtable]]::new()
        }
        foreach ($f in $script:egFeatures) {
            $ev.FeatureReasons[$f] = if ($Reasons.ContainsKey($f)) { [string]$Reasons[$f] } else { '' }
            $ev.DependentUpns[$f] = New-EgSet -Items @($Dependents[$f] | Where-Object { $_ })
            $ev.UnresolvedUpns[$f] = New-EgSet -Items @($Named[$f] | Where-Object { $_ })
        }
        foreach ($entry in $AllExcept) { $ev.UnresolvedAllExcept.Add(@{ Feature = $entry.Feature; Except = (New-EgSet -Items @($entry.Except | Where-Object { $_ })) }) }
        $unread = @($script:egFeatures | Where-Object { $ev.FeatureReasons[$_] -ne '' })
        $ev.UnreadSources = [string[]]$unread
        if ($unread.Count -gt 0) { $ev.FailureReason = $ev.FeatureReasons[$unread[0]] }
        $ev.Complete = ($unread.Count -eq 0)
        $ev
    }

    # A seat the way the orchestrator hands it to the scenarios (the BF-126 fixture contract: the three policy fields '').
    function script:New-EgCtx {
        param([Parameter(Mandatory)] [string[]]$Skus, [hashtable]$Set = @{}, [string]$Upn = 'p2user@contoso.com')
        $ctx = [UserContext]::new()
        $ctx.UPN = $Upn
        $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true; $ctx.IsAdmin = $false
        $ctx.SkuList = $Skus
        $monthly = [decimal]0
        foreach ($s in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $s) }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:egSkuData.SuiteIncludes -DisabledPlans $null
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $Skus
        $ctx.SignInDataLoaded = $true; $ctx.LastSignIn = '2025-03-24'; $ctx.DaysSinceSignIn = 7
        $ctx.IsDormant = $false; $ctx.HasAnyActivity = $true; $ctx.HasCpcEnterprise = $false
        $ctx.EmailTotal = 50; $ctx.EmailSend = 10; $ctx.UsesWeb = $true; $ctx.UsesDesktop = $true
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        foreach ($key in $Set.Keys) { $ctx.$key = $Set[$key] }
        return $ctx
    }
    function script:New-EgTenant {
        param($Governance = $null, [switch]$NoKey)
        $tenant = @{
            SkuData = $script:egSkuData
            AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0; UserDisabledPlansMap = @{}
            Lookups = @{ Activations = @{} }
            PimDataLoaded = $true; AdminRolesLoaded = $true; CaDataLoaded = $true
        }
        if (-not $NoKey) { $tenant['EntraGovernance'] = $Governance }
        return $tenant
    }
    function script:Get-EgDefinition { param([string]$Tag) $d = @($script:egScenarios | Where-Object { $_.Tag -eq $Tag }); if ($d.Count -ne 1) { throw "expected one scenario tagged $Tag, found $($d.Count)" }; $d[0] }
    # 200's real Evaluate, called directly so an Evaluate that throws fails the test. Returns the non-null results as an array, each tagged and prioritised
    # the way the engine does it for a card that leaves them empty.
    function script:Invoke-Eg200 {
        param([Parameter(Mandatory)] $Ctx, [Parameter(Mandatory)] [hashtable]$Tenant, [hashtable]$Prior = @{})
        $definition = Get-EgDefinition 'ENTRA_P2_DOWNGRADE'
        $out = @(& $definition.Evaluate $Ctx $Prior $Tenant | Where-Object { $_ })
        foreach ($rec in $out) { if (-not $rec.Tag) { $rec.Tag = 'ENTRA_P2_DOWNGRADE' }; if ($rec.Priority -eq 0) { $rec.Priority = 200 } }
        return , $out
    }
    # A list of scenarios through Invoke-Scenarios (the engine's priorResults wiring), failing loudly on a swallowed Evaluate error.
    function script:Invoke-EgScenarios {
        param([Parameter(Mandatory)] [string[]]$Tags, [Parameter(Mandatory)] $Ctx, [Parameter(Mandatory)] [hashtable]$Tenant)
        $defs = @($Tags | ForEach-Object { Get-EgDefinition $_ } | Sort-Object { $_.Priority })
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $defs -Context $Ctx -TenantContext $Tenant | Where-Object { $_ })
        if ((Get-ScenarioErrorTotal) -gt 0) { throw "an Evaluate threw (Invoke-Scenarios swallows it)" }
        return , $recs
    }
    function script:Get-EgPrices {
        $p2 = [decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM_P2'); $p1 = [decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM')
        @{ P2 = $p2; P1 = $p1; Annual = [math]::Round(($p2 - $p1) * 12, 2) }
    }
}

Describe 'Get-EntraGovernanceState -- one account, four states, per account' {
    It 'NotRun: no key, a key that is not a dictionary, and a Loaded that is not a real $true' {
        $ctx = @{ UPN = 'a@contoso.com' }
        (Get-EntraGovernanceState -Ctx $ctx -Tenant @{}).State | Should -Be 'NotRun'
        (Get-EntraGovernanceState -Ctx $ctx -Tenant @{ EntraGovernance = 'x' }).State | Should -Be 'NotRun'
        (Get-EntraGovernanceState -Ctx $ctx -Tenant @{ EntraGovernance = (New-EgEvidence -Loaded $false) }).State | Should -Be 'NotRun'
        $text = New-EgEvidence; $text.Loaded = 'True'
        (Get-EntraGovernanceState -Ctx $ctx -Tenant @{ EntraGovernance = $text }).State | Should -Be 'NotRun' -Because 'the text True is not a real boolean'
        (Get-EntraGovernanceState -Ctx $ctx -Tenant $null).State | Should -Be 'NotRun'
    }
    It 'Absent on a complete enumeration with no positive; Present names the features in feature order' {
        $tenant = @{ EntraGovernance = (New-EgEvidence -Dependents @{ AccessPackages = @('a@contoso.com'); PimGroups = @('A@Contoso.com') }) }
        $state = Get-EntraGovernanceState -Ctx @{ UPN = ' A@CONTOSO.COM' } -Tenant $tenant
        $state.State | Should -Be 'Present'
        $state.Features | Should -Be @('PimGroups', 'AccessPackages')
        (Get-EntraGovernanceState -Ctx @{ UPN = 'b@contoso.com' } -Tenant $tenant).State | Should -Be 'Absent'
    }
    It 'Present survives an unfinished read that leaves everyone else open (positives are kept)' {
        $ev = New-EgEvidence -Reasons @{ AccessReviews = 'PagingFailure' } -Dependents @{ Approvers = @('a@contoso.com') } -AllExcept @(@{ Feature = 'AccessReviews'; Except = @() })
        (Get-EntraGovernanceState -Ctx @{ UPN = 'a@contoso.com' } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Present'
        $other = Get-EntraGovernanceState -Ctx @{ UPN = 'b@contoso.com' } -Tenant @{ EntraGovernance = $ev }
        $other.State | Should -Be 'Unknown'
        $other.OpenFeatures | Should -Be @('AccessReviews')
        $other.Gaps['AccessReviews'] | Should -Be 'PagingFailure'
    }
    It 'per account: an unfinished read that settles this account leaves it Absent; one that names it, or leaves it out of Except, is Unknown' {
        $ev = New-EgEvidence -Reasons @{ PimGroups = 'Partial' } -Named @{ PimGroups = @('named@contoso.com') } -AllExcept @(@{ Feature = 'PimGroups'; Except = @('settled@contoso.com', 'named@contoso.com') })
        (Get-EntraGovernanceState -Ctx @{ UPN = 'settled@contoso.com' } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Absent'
        (Get-EntraGovernanceState -Ctx @{ UPN = 'named@contoso.com' } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Unknown'
        (Get-EntraGovernanceState -Ctx @{ UPN = 'elsewhere@contoso.com' } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Unknown'
    }
    It 'fails closed: a feature reported not complete that recorded nothing, an unreadable structure, an unreadable positive set and a missing UPN are Unknown' {
        $silent = New-EgEvidence -Reasons @{ AccessPackages = 'Error' }
        (Get-EntraGovernanceState -Ctx @{ UPN = 'a@contoso.com' } -Tenant @{ EntraGovernance = $silent }).OpenFeatures | Should -Be @('AccessPackages')
        $broken = New-EgEvidence -Reasons @{ AccessPackages = 'Error' } -AllExcept @(@{ Feature = 'AccessPackages'; Except = @() }); $broken.UnresolvedAllExcept = 'text'
        (Get-EntraGovernanceState -Ctx @{ UPN = 'a@contoso.com' } -Tenant @{ EntraGovernance = $broken }).State | Should -Be 'Unknown'
        $positives = New-EgEvidence; $positives.DependentUpns['Approvers'] = 'not a set'
        (Get-EntraGovernanceState -Ctx @{ UPN = 'a@contoso.com' } -Tenant @{ EntraGovernance = $positives }).State | Should -Be 'Unknown'
        $state = Get-EntraGovernanceState -Ctx @{ UPN = '  ' } -Tenant @{ EntraGovernance = (New-EgEvidence) }
        $state.State | Should -Be 'Unknown'
        $state.Gaps['PimGroups'] | Should -Be 'Unidentified'
    }
    It 'completeness is decided by Test-EvidenceEnumerationComplete only: Complete $true with a failure reason is not complete' {
        $ev = New-EgEvidence -Reasons @{ Approvers = 'GroupDiscovery' } -AllExcept @(@{ Feature = 'Approvers'; Except = @() })
        $ev.Complete = $true
        (Get-EntraGovernanceState -Ctx @{ UPN = 'a@contoso.com' } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Unknown'
    }
}

Describe 'Get-EntraGovernanceText -- the sentences, and none before the collector ran' {
    It 'NotRun gives the empty text everywhere (evidence first: no interim disclosure)' {
        $text = Get-EntraGovernanceText -State @{ State = 'NotRun' }
        foreach ($key in 'Absent', 'Use', 'Requirement', 'Prerequisite', 'Gap', 'Azure') { $text[$key] | Should -BeExactly '' }
        (Get-EntraGovernanceText -State $null).Azure | Should -BeExactly ''
    }
    It 'Absent names exactly the four features read and the Azure exclusion' {
        $text = Get-EntraGovernanceText -State @{ State = 'Absent' }
        $text.Absent | Should -BeExactly ' No eligible or time-bound PIM for Groups membership or ownership, PIM approval role, access review or access package assignment was found for this account.'
        $text.Azure | Should -BeExactly " $script:egAzure"
        $text.Gap | Should -BeExactly ''
    }
    It 'Present names the uses and the requirement' {
        $text = Get-EntraGovernanceText -State @{ State = 'Present'; Features = [string[]]@('PimGroups', 'AccessReviews') }
        $text.Use | Should -BeExactly ' The account has an eligible or time-bound membership or ownership of a PIM-managed group and takes part in an access review.'
        $text.Requirement | Should -Match '^ Microsoft licensing requires Entra ID P2 or Microsoft Entra ID Governance for that use'
        $text.Prerequisite | Should -Match 'Microsoft Entra ID Governance added, which itself needs Entra ID P1 or P2\.$'
    }
    It 'Unknown names the actual gap -- <Reason> -- and never says the dependency is absent' -ForEach @(
        @{ Reason = 'MissingScope'; Words = 'the app registration has no consent to read access package assignments' }
        @{ Reason = 'GroupDiscovery'; Words = 'PIM-managed groups could not all be discovered' }
        @{ Reason = 'PagingFailure'; Words = 'part of the access package assignments could not be read' }
        @{ Reason = 'Partial'; Words = 'the access package assignments were only partly read' }
        @{ Reason = 'Unidentified'; Words = 'someone in the access package assignments could not be identified' }
        @{ Reason = 'UnresolvedApprover'; Words = 'some approvers are set by a rule this audit cannot resolve into people' }) {
        $text = Get-EntraGovernanceText -State @{ State = 'Unknown'; OpenFeatures = [string[]]@('AccessPackages'); Gaps = @{ AccessPackages = $Reason } }
        $text.Gap | Should -Match ([regex]::Escape($Words))
        $text.Gap | Should -Match '^ Whether this account depends on access packages could not be assessed because '
        $text.Gap | Should -Not -Match '\b(absent|no dependency|not found|none)\b'
        $text.Azure | Should -BeExactly " $script:egAzure"
    }
}

Describe 'Get-EntraGovernanceEvidence -- PIM-managed-group discovery, the four features, per account' {
    BeforeAll {
        # Invoke-GraphWithRetry is mocked in Helpers, where Read-GraphListComplete calls it for every list the collector reads (and Get-IntuneAppGroupMember
        # for every group). Fixtures are GLOBAL variables with a unique prefix (a module-scope mock does not see this file's $script: scope).
        $script:egGroupsUri = 'v1.0/groups?$select=id,groupTypes,securityEnabled,mailEnabled,onPremisesSyncEnabled&$top=999'
        $script:egDirPolicyUri = 'v1.0/policies/roleManagementPolicies?$filter=scopeId eq ''/'' and scopeType eq ''DirectoryRole''&$expand=rules'
        $script:egDefsUri = 'v1.0/identityGovernance/accessReviews/definitions?$select=id,status'
        $script:egPkgUri = 'v1.0/identityGovernance/entitlementManagement/assignments?$filter=state eq ''Delivered''&$expand=target'
        $script:egG = @{}; foreach ($n in 1..9) { $script:egG[$n] = "bbbbbbbb-bbbb-bbbb-bbbb-00000000000$n" }
        $script:egU = @{}; foreach ($n in 1..9) { $script:egU[$n] = "cccccccc-cccc-cccc-cccc-00000000000$n" }
        $script:egIdToUpn = @{}; foreach ($n in 1..9) { $script:egIdToUpn[$script:egU[$n]] = "user$n@contoso.com" }
        function script:Get-EgEligUri { param([string]$G) "v1.0/identityGovernance/privilegedAccess/group/eligibilityScheduleInstances?`$filter=groupId eq '$G'&`$expand=principal" }
        function script:Get-EgAssignUri { param([string]$G) "v1.0/identityGovernance/privilegedAccess/group/assignmentScheduleInstances?`$filter=groupId eq '$G'&`$expand=principal" }
        function script:Get-EgGroupPolicyUri { param([string]$G) "v1.0/policies/roleManagementPolicies?`$filter=scopeId eq '$G' and scopeType eq 'Group'&`$expand=rules" }
        function script:Get-EgMembersUri { param([string]$G) 'v1.0/groups/' + $G + '/transitiveMembers/microsoft.graph.user?$select=userPrincipalName&$top=999&$count=true' }
        function script:Get-EgMemberOfUri { param([string]$U) 'v1.0/users/' + $U + '/transitiveMemberOf/microsoft.graph.group?$select=id&$top=999&$count=true' }
        $script:egUnsupported = '{"error":{"code":"ResourceTypeNotSupported"}}'
        function script:New-EgError {
            # Supply the Graph body through ErrorDetails only when present.
            param([int]$Status = 500, [string]$Body = '')
            $exception = [System.Exception]::new('ZZCANARY-message alice@contoso.com 99999999-9999-9999-9999-999999999999')
            Add-Member -InputObject $exception -NotePropertyName Response -NotePropertyValue ([pscustomobject]@{ StatusCode = $Status })
            $record = [System.Management.Automation.ErrorRecord]::new($exception, 'EgTest', [System.Management.Automation.ErrorCategory]::NotSpecified, $null)
            if ($Body -ne '') { $record.ErrorDetails = [System.Management.Automation.ErrorDetails]::new($Body) }
            $record
        }
        function script:New-EgGroup { param([string]$Id, [bool]$Security = $true, [string[]]$Types = @(), $Synced = $null) $g = @{ id = $Id; displayName = "ZZCANARY-group-$Id"; securityEnabled = $Security; groupTypes = $Types }; if ($null -ne $Synced) { $g.onPremisesSyncEnabled = $Synced }; $g }
        function script:New-EgInstance { param([string]$Principal, [string]$Kind = 'user', [string]$Access = 'member', $End = $null) $i = @{ id = 'ZZCANARY-inst'; principalId = $Principal; accessId = $Access; memberType = 'direct'; principal = @{ '@odata.type' = "#microsoft.graph.$Kind"; id = $Principal; displayName = 'ZZCANARY-principal' } }; if ($null -ne $End) { $i.endDateTime = $End }; $i }
        function script:Set-EgRoute { param([string]$Uri, $Response) $global:LoaEgRoutes[$Uri] = $Response }
        function script:Initialize-EgWorld {
            # An empty tenant: no group, no policy, no review, no package. Every other list is unrouted (a read of it throws, so an unexpected read fails).
            $global:LoaEgCalls = [System.Collections.Generic.List[string]]::new()
            $global:LoaEgRoutes = @{}
            Set-EgRoute $script:egGroupsUri @{ value = @() }
            Set-EgRoute $script:egDirPolicyUri @{ value = @() }
            Set-EgRoute $script:egDefsUri @{ value = @() }
            Set-EgRoute $script:egPkgUri @{ value = @() }
        }
        # The five governance permissions on the token (the default for every test below that does not test the token gate itself).
        $script:egAllScopes = @('PrivilegedEligibilitySchedule.Read.AzureADGroup', 'PrivilegedAssignmentSchedule.Read.AzureADGroup', 'RoleManagementPolicy.Read.AzureADGroup', 'AccessReview.Read.All', 'EntitlementManagement.Read.All')
        function script:Invoke-EgCollector {
            param([string[]]$Subjects = @(), [AllowNull()][AllowEmptyCollection()][string[]]$Scopes = $script:egAllScopes, [switch]$NoScopes)
            $warnings = [System.Collections.Generic.List[string]]::new()
            $all = if ($NoScopes) { @(Get-EntraGovernanceEvidence -IdToUpn $script:egIdToUpn -SubjectUpns $Subjects -SkippedWarnings $warnings *>&1) }
                   else { @(Get-EntraGovernanceEvidence -IdToUpn $script:egIdToUpn -SubjectUpns $Subjects -GrantedScopes $Scopes -SkippedWarnings $warnings *>&1) }
            @{ Evidence = @($all | Where-Object { $_ -is [hashtable] })[0]; Warnings = $warnings; Console = @($all | Where-Object { $_ -isnot [hashtable] } | ForEach-Object { [string]$_ }) }
        }
        function script:ConvertTo-EgText {
            param($Value)
            if ($null -eq $Value) { return '' }
            if ($Value -is [string]) { return $Value }
            if ($Value -is [System.Collections.IDictionary]) { return (@($Value.GetEnumerator() | ForEach-Object { "$($_.Key)=" + (ConvertTo-EgText $_.Value) }) -join ';') }
            if ($Value -is [System.Collections.IEnumerable]) { return (@($Value | ForEach-Object { ConvertTo-EgText $_ }) -join ';') }
            return [string]$Value
        }
        & (Get-Module Helpers) {
            function script:Get-MgContext { @{ Environment='Fixture' } }
            function script:Get-MgEnvironment { param($Name) @{ Name=$Name; GraphEndpoint='https://graph.microsoft.com' } }
        }
        Mock Invoke-GraphWithRetry -ModuleName Helpers {
            $global:LoaEgCalls.Add([string]$Uri)
            if (-not $global:LoaEgRoutes.ContainsKey([string]$Uri)) { throw "ZZ-eg-unrouted $Uri" }
            $route = $global:LoaEgRoutes[[string]$Uri]
            if ($route -is [System.Management.Automation.ErrorRecord]) { throw $route }
            , $route
        }
        Mock Write-Log -ModuleName EntraCollection { }
        Mock Write-Log -ModuleName Helpers { }
    }
    AfterAll { foreach ($name in 'LoaEgCalls', 'LoaEgRoutes') { Remove-Variable -Name $name -Scope Global -ErrorAction SilentlyContinue } }
    BeforeEach { Reset-LoaGroupMembershipState -Access Granted; Initialize-EgWorld }

    It 'an empty tenant is a complete enumeration: every key present, every set empty and case-insensitive' {
        $run = Invoke-EgCollector
        $ev = $run.Evidence
        @($ev.Keys | Sort-Object) | Should -Be @(@('Family', 'Loaded', 'Complete', 'FailureReason', 'UnreadSources', 'FeatureReasons', 'GroupDiscoveryComplete', 'CandidateGroupCount', 'PimGroupCount', 'DependentUpns', 'UnresolvedUpns', 'UnresolvedAllExcept') | Sort-Object)
        $ev.Loaded | Should -BeTrue; $ev.Complete | Should -BeTrue; $ev.FailureReason | Should -BeExactly ''
        $ev.GroupDiscoveryComplete | Should -BeTrue
        (Test-EvidenceEnumerationComplete -Evidence $ev) | Should -BeTrue
        foreach ($f in $script:egFeatures) { $ev.DependentUpns[$f].Count | Should -Be 0; $ev.DependentUpns[$f].Comparer.Equals('A@X.COM', 'a@x.com') | Should -BeTrue }
        $ev.UnresolvedAllExcept.Count | Should -Be 0
        $run.Warnings.Count | Should -Be 0
    }

    It 'discovers the candidate groups (security or Microsoft 365, not dynamic, not synchronized) and reads ONLY those by id' {
        Set-EgRoute $script:egGroupsUri @{ value = @(
                (New-EgGroup -Id $script:egG[1]), (New-EgGroup -Id $script:egG[2] -Security $false -Types @('Unified')),
                (New-EgGroup -Id $script:egG[3] -Types @('DynamicMembership')), (New-EgGroup -Id $script:egG[4] -Synced $true),
                (New-EgGroup -Id $script:egG[5] -Security $false)) }
        foreach ($n in 1, 2) { Set-EgRoute (Get-EgEligUri $script:egG[$n]) @{ value = @() }; Set-EgRoute (Get-EgAssignUri $script:egG[$n]) @{ value = @() } }
        $ev = (Invoke-EgCollector).Evidence
        $ev.Complete | Should -BeTrue
        $ev.CandidateGroupCount | Should -Be 2
        @($global:LoaEgCalls | Where-Object { $_ -like '*privilegedAccess*' }).Count | Should -Be 4
        foreach ($n in 3, 4, 5) { @($global:LoaEgCalls | Where-Object { $_ -like "*$($script:egG[$n])*" }).Count | Should -Be 0 }
    }

    It 'PimGroups: an eligible user (member or owner), the members of an eligible group, a time-bound assignment count; a permanent active one does not' {
        Set-EgRoute $script:egGroupsUri @{ value = @((New-EgGroup -Id $script:egG[1]), (New-EgGroup -Id $script:egG[2])) }
        Set-EgRoute (Get-EgEligUri $script:egG[1]) @{ value = @((New-EgInstance -Principal $script:egU[1]), (New-EgInstance -Principal $script:egU[2] -Access 'owner'), (New-EgInstance -Principal $script:egG[9] -Kind 'group')) }
        Set-EgRoute (Get-EgAssignUri $script:egG[1]) @{ value = @((New-EgInstance -Principal $script:egU[3]), (New-EgInstance -Principal $script:egU[4] -End '2026-12-01T00:00:00Z')) }
        Set-EgRoute (Get-EgEligUri $script:egG[2]) @{ value = @() }
        Set-EgRoute (Get-EgAssignUri $script:egG[2]) @{ value = @() }
        Set-EgRoute (Get-EgMembersUri $script:egG[9]) @{ value = @(@{ userPrincipalName = 'User5@Contoso.com' }) }
        Set-EgRoute (Get-EgGroupPolicyUri $script:egG[1]) @{ value = @() }
        $ev = (Invoke-EgCollector).Evidence
        $ev.Complete | Should -BeTrue
        @($ev.DependentUpns['PimGroups'] | Sort-Object) | Should -Be @('user1@contoso.com', 'user2@contoso.com', 'user4@contoso.com', 'user5@contoso.com')
        $ev.PimGroupCount | Should -Be 1
        @($global:LoaEgCalls | Where-Object { $_ -eq (Get-EgGroupPolicyUri $script:egG[2]) }).Count | Should -Be 0 -Because 'only a group with an eligible assignment has its activation policy read'
    }

    It 'Lane A follow-up: a PIM-for-Groups eligible member of a role-assignable group is seen (the group-first read finds it)' {
        Set-EgRoute $script:egGroupsUri @{ value = @(@{ id = $script:egG[1]; securityEnabled = $true; groupTypes = @(); isAssignableToRole = $true }) }
        Set-EgRoute (Get-EgEligUri $script:egG[1]) @{ value = @((New-EgInstance -Principal $script:egU[6])) }
        Set-EgRoute (Get-EgAssignUri $script:egG[1]) @{ value = @() }
        Set-EgRoute (Get-EgGroupPolicyUri $script:egG[1]) @{ value = @() }
        $ev = (Invoke-EgCollector).Evidence
        $ev.DependentUpns['PimGroups'].Contains('user6@contoso.com') | Should -BeTrue
        (Get-EntraGovernanceState -Ctx @{ UPN = 'user6@contoso.com' } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Present'
    }

    It 'incomplete group discovery is never complete: a groups page that fails keeps page 1''s positives and opens PimGroups AND Approvers' {
        Set-EgRoute $script:egGroupsUri @{ value = @((New-EgGroup -Id $script:egG[1])); '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/groups?$skiptoken=p2' }
        Set-EgRoute 'https://graph.microsoft.com/v1.0/groups?$skiptoken=p2' (New-EgError -Status 503)
        Set-EgRoute (Get-EgEligUri $script:egG[1]) @{ value = @((New-EgInstance -Principal $script:egU[1])) }
        Set-EgRoute (Get-EgAssignUri $script:egG[1]) @{ value = @() }
        Set-EgRoute (Get-EgGroupPolicyUri $script:egG[1]) @{ value = @() }
        $ev = (Invoke-EgCollector).Evidence
        $ev.Complete | Should -BeFalse
        $ev.GroupDiscoveryComplete | Should -BeFalse
        $ev.FeatureReasons['PimGroups'] | Should -Be 'GroupDiscovery'
        $ev.FeatureReasons['Approvers'] | Should -Be 'GroupDiscovery'
        $ev.DependentUpns['PimGroups'].Contains('user1@contoso.com') | Should -BeTrue
        (Get-EntraGovernanceState -Ctx @{ UPN = 'user1@contoso.com' } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Present'
        $other = Get-EntraGovernanceState -Ctx @{ UPN = 'user7@contoso.com' } -Tenant @{ EntraGovernance = $ev }
        $other.State | Should -Be 'Unknown'
        $other.OpenFeatures | Should -Be @('PimGroups', 'Approvers')
    }

    It 'a refused eligibility list (403 on the first group) is MissingScope and no further group is asked for it; the assignment list goes on' {
        Set-EgRoute $script:egGroupsUri @{ value = @((New-EgGroup -Id $script:egG[1]), (New-EgGroup -Id $script:egG[2])) }
        Set-EgRoute (Get-EgEligUri $script:egG[1]) (New-EgError -Status 403)
        foreach ($n in 1, 2) { Set-EgRoute (Get-EgAssignUri $script:egG[$n]) @{ value = @() } }
        $ev = (Invoke-EgCollector).Evidence
        $ev.FeatureReasons['PimGroups'] | Should -Be 'MissingScope'
        @($global:LoaEgCalls | Where-Object { $_ -eq (Get-EgEligUri $script:egG[2]) }).Count | Should -Be 0
        @($global:LoaEgCalls | Where-Object { $_ -eq (Get-EgAssignUri $script:egG[2]) }).Count | Should -Be 1
    }

    It 'a later page of one group''s eligibility list that fails is GroupDiscovery, and that page''s earlier items still count' {
        Set-EgRoute $script:egGroupsUri @{ value = @((New-EgGroup -Id $script:egG[1])) }
        Set-EgRoute (Get-EgEligUri $script:egG[1]) @{ value = @((New-EgInstance -Principal $script:egU[1])); '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/x?$skiptoken=e2' }
        Set-EgRoute 'https://graph.microsoft.com/v1.0/x?$skiptoken=e2' (New-EgError -Status 500)
        Set-EgRoute (Get-EgAssignUri $script:egG[1]) @{ value = @() }
        Set-EgRoute (Get-EgGroupPolicyUri $script:egG[1]) @{ value = @() }
        $ev = (Invoke-EgCollector).Evidence
        $ev.Complete | Should -BeFalse
        $ev.FeatureReasons['PimGroups'] | Should -Be 'GroupDiscovery'
        $ev.DependentUpns['PimGroups'].Contains('user1@contoso.com') | Should -BeTrue
    }

    It 'Approvers: singleUser and groupMembers approvers count; an approver rule it cannot resolve is open; approval not required counts nobody' {
        $rule = { param($Required, $Approvers) @{ id = 'Approval_EndUser_Assignment'; setting = @{ isApprovalRequired = $Required; approvalStages = @(@{ primaryApprovers = @($Approvers); escalationApprovers = @() }) } } }
        Set-EgRoute $script:egDirPolicyUri @{ value = @(
                @{ id = 'ZZCANARY-pol1'; rules = @((& $rule $true @(@{ '@odata.type' = '#microsoft.graph.singleUser'; userId = $script:egU[1] }, @{ '@odata.type' = '#microsoft.graph.groupMembers'; groupId = $script:egG[8] }))) }
                @{ id = 'ZZCANARY-pol2'; rules = @((& $rule $false @(@{ '@odata.type' = '#microsoft.graph.singleUser'; userId = $script:egU[2] }))) }) }
        Set-EgRoute (Get-EgMembersUri $script:egG[8]) @{ value = @(@{ userPrincipalName = 'user3@contoso.com' }) }
        $ev = (Invoke-EgCollector).Evidence
        $ev.Complete | Should -BeTrue
        @($ev.DependentUpns['Approvers'] | Sort-Object) | Should -Be @('user1@contoso.com', 'user3@contoso.com')
        Initialize-EgWorld
        Set-EgRoute $script:egDirPolicyUri @{ value = @(@{ id = 'p'; rules = @((& $rule $true @(@{ '@odata.type' = '#microsoft.graph.requestorManager'; managerLevel = 1 }))) }) }
        $ev = (Invoke-EgCollector).Evidence
        $ev.FeatureReasons['Approvers'] | Should -Be 'UnresolvedApprover'
        (Get-EntraGovernanceState -Ctx @{ UPN = 'user1@contoso.com' } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Unknown'
    }

    It 'missing approver coverage is never an absence: a refused directory-role policy list leaves Approvers open' {
        Set-EgRoute $script:egDirPolicyUri (New-EgError -Status 403)
        $ev = (Invoke-EgCollector).Evidence
        $ev.Complete | Should -BeFalse
        $ev.FeatureReasons['Approvers'] | Should -Be 'MissingScope'
        $state = Get-EntraGovernanceState -Ctx @{ UPN = 'user1@contoso.com' } -Tenant @{ EntraGovernance = $ev }
        $state.State | Should -Be 'Unknown'
        $state.OpenFeatures | Should -Be @('Approvers')
    }

    It 'AccessReviews: an in-progress instance''s reviewers and reviewed users count; a completed or auto-reviewed instance is not read; a failed decisions page is open' {
        $def = 'dddddddd-dddd-dddd-dddd-000000000001'; $live = 'eeeeeeee-eeee-eeee-eeee-000000000001'; $done = 'eeeeeeee-eeee-eeee-eeee-000000000002'; $auto = 'eeeeeeee-eeee-eeee-eeee-000000000003'
        Set-EgRoute $script:egDefsUri @{ value = @(@{ id = $def; status = 'InProgress'; displayName = 'ZZCANARY-review' }) }
        Set-EgRoute "v1.0/identityGovernance/accessReviews/definitions/$def/instances?`$select=id,status" @{ value = @(@{ id = $live; status = 'InProgress' }, @{ id = $done; status = 'Completed' }, @{ id = $auto; status = 'AutoReviewed' }) }
        # A finished auto-reviewed instance would name its old reviewers if it were read: it must not be.
        Set-EgRoute "v1.0/identityGovernance/accessReviews/definitions/$def/instances/$auto/contactedReviewers?`$select=id,userPrincipalName" @{ value = @(@{ id = $script:egU[5]; userPrincipalName = 'user5@contoso.com' }) }
        $base = "v1.0/identityGovernance/accessReviews/definitions/$def/instances/$live"
        Set-EgRoute "$base/contactedReviewers?`$select=id,userPrincipalName" @{ value = @(@{ id = $script:egU[1]; userPrincipalName = 'User1@Contoso.com' }, @{ id = $script:egU[2] }) }
        Set-EgRoute "$base/decisions?`$select=id,principal" @{ value = @(@{ id = 'x'; principal = @{ '@odata.type' = '#microsoft.graph.userIdentity'; id = $script:egU[3] } }, @{ id = 'y'; principal = @{ '@odata.type' = '#microsoft.graph.servicePrincipalIdentity'; id = $script:egU[4] } }) }
        $ev = (Invoke-EgCollector).Evidence
        $ev.Complete | Should -BeTrue
        @($ev.DependentUpns['AccessReviews'] | Sort-Object) | Should -Be @('user1@contoso.com', 'user2@contoso.com', 'user3@contoso.com')
        @($global:LoaEgCalls | Where-Object { $_ -like "*$done*" }).Count | Should -Be 0
        @($global:LoaEgCalls | Where-Object { $_ -like "*$auto*" }).Count | Should -Be 0
        Set-EgRoute "$base/decisions?`$select=id,principal" @{ value = @(); '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/d?$skiptoken=d2' }
        Set-EgRoute 'https://graph.microsoft.com/v1.0/d?$skiptoken=d2' (New-EgError -Status 502)
        $global:LoaEgCalls.Clear()
        $ev = (Invoke-EgCollector).Evidence
        $ev.FeatureReasons['AccessReviews'] | Should -Be 'PagingFailure'
        (Get-EntraGovernanceState -Ctx @{ UPN = 'user9@contoso.com' } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Unknown'
    }

    It 'AccessPackages: a delivered user target counts; a service principal target does not; a user target with no id is open' {
        Set-EgRoute $script:egPkgUri @{ value = @(@{ id = 'a'; target = @{ subjectType = 'user'; objectId = $script:egU[1]; displayName = 'ZZCANARY' } }, @{ id = 'b'; target = @{ subjectType = 'servicePrincipal'; objectId = $script:egU[2] } }, @{ id = 'd'; target = @{ subjectType = 'notSpecified'; objectId = $script:egU[3] } }) }
        $ev = (Invoke-EgCollector).Evidence
        $ev.Complete | Should -BeTrue
        @($ev.DependentUpns['AccessPackages'] | Sort-Object) | Should -Be @('user1@contoso.com', 'user3@contoso.com') -Because 'only a service principal is no person; notSpecified is read through IdToUpn'
        Set-EgRoute $script:egPkgUri @{ value = @(@{ id = 'c'; target = @{ subjectType = 'user' } }) }
        $ev = (Invoke-EgCollector).Evidence
        $ev.FeatureReasons['AccessPackages'] | Should -Be 'Unidentified'
    }

    It 'the token gate: a feature whose permission is not on the token is consent missing and is not read, although Graph answers it (probe run 1)' {
        Set-EgRoute $script:egPkgUri @{ value = @(@{ id = 'a'; target = @{ subjectType = 'user'; objectId = $script:egU[1] } }) }
        $run = Invoke-EgCollector -Scopes @($script:egAllScopes | Where-Object { $_ -ne 'EntitlementManagement.Read.All' })
        $ev = $run.Evidence
        $ev.FeatureReasons['AccessPackages'] | Should -Be 'MissingScope'
        @($ev.UnreadSources) | Should -Be @('AccessPackages')
        @($global:LoaEgCalls | Where-Object { $_ -like '*entitlementManagement*' }).Count | Should -Be 0
        $ev.DependentUpns['AccessPackages'].Count | Should -Be 0
        $state = Get-EntraGovernanceState -Ctx @{ UPN = 'user9@contoso.com' } -Tenant @{ EntraGovernance = $ev }
        $state.State | Should -Be 'Unknown'
        $state.OpenFeatures | Should -Be @('AccessPackages')
        ($run.Warnings -join ';') | Should -Match 'lacks a governance read permission'
        # Control: the ReadWrite twin grants the read too, in any case; the same answer is then read and counted.
        $global:LoaEgCalls.Clear()
        $ev = (Invoke-EgCollector -Scopes (@($script:egAllScopes | Where-Object { $_ -ne 'EntitlementManagement.Read.All' }) + ' entitlementmanagement.readwrite.all ')).Evidence
        $ev.Complete | Should -BeTrue
        @($ev.DependentUpns['AccessPackages']) | Should -Be @('user1@contoso.com')
    }
    It 'no permission known (the parameter omitted, $null or empty): every feature is consent missing and only the directory-role approvers are read' {
        foreach ($case in @(@{ NoScopes = $true }, @{ Scopes = $null }, @{ Scopes = @() })) {
            Initialize-EgWorld
            $ev = (Invoke-EgCollector @case).Evidence
            @($ev.UnreadSources) | Should -Be @('PimGroups', 'Approvers', 'AccessReviews', 'AccessPackages')
            foreach ($feature in $ev.UnreadSources) { $ev.FeatureReasons[$feature] | Should -Be 'MissingScope' }
            @($global:LoaEgCalls | Select-Object -Unique) | Should -Be @($script:egDirPolicyUri) -Because 'RoleManagement.Read.Directory is not a governance permission; nothing else is asked'
        }
    }
    It 'B2 collector leaves <_> unresolved and logs one paired warning' -ForEach @('no code','empty first','empty second','other type','ambiguous','bad request','header','embedded') {
        $group = New-EgGroup -Id $script:egG[1]
        $group.mailEnabled = $_ -ne 'other type'
        Set-EgRoute $script:egGroupsUri @{ value = @($group) }
        $first = $second = New-EgError -Status 400 -Body $script:egUnsupported
        switch ($_) {
            'no code' { $first = $second = New-EgError -Status 400 }
            'empty first' { $first = @{ value = @() } }
            'empty second' { $second = @{ value = @() } }
            'header' { $second = New-EgError -Status 400 -Body "Response: $script:egUnsupported`n`nno body" }
            'embedded' { $second = New-EgError -Status 400 -Body "example $script:egUnsupported in a diagnostic" }
            'ambiguous' { $second = New-EgError -Status 400 -Body ($script:egUnsupported * 2) }
            'bad request' { $second = New-EgError -Status 400 -Body '{"error":{"code":"BadRequest"}}' }
        }
        Set-EgRoute (Get-EgEligUri $script:egG[1]) $first
        Set-EgRoute (Get-EgAssignUri $script:egG[1]) $second
        $run = Invoke-EgCollector
        $run.Evidence.FeatureReasons.PimGroups | Should -Be 'GroupDiscovery'
        Should -Invoke Write-Log -ModuleName EntraCollection -Times 1 -Exactly -ParameterFilter { $Level -eq 'WARN' -and $Message -like '*PIM group*incomplete*' }
    }
    It 'B2 collector keeps discovery incomplete for paired HTTP <_> unsupported codes' -ForEach @(403, 500) {
        $group = New-EgGroup -Id $script:egG[1]
        $group.mailEnabled = $true
        Set-EgRoute $script:egGroupsUri @{ value = @($group) }
        Set-EgRoute (Get-EgEligUri $group.id) (New-EgError -Status $_ -Body $script:egUnsupported)
        Set-EgRoute (Get-EgAssignUri $group.id) (New-EgError -Status $_ -Body $script:egUnsupported)
        (Invoke-EgCollector).Evidence.GroupDiscoveryComplete | Should -BeFalse
    }
    It 'B2 warns once across four groups when only eligibility lacks consent' {
        $groups = foreach ($n in 1..4) { New-EgGroup -Id $script:egG[$n] }
        Set-EgRoute $script:egGroupsUri @{ value = $groups }
        Set-EgRoute (Get-EgEligUri $groups[0].id) (New-EgError -Status 403)
        foreach ($group in $groups) { Set-EgRoute (Get-EgAssignUri $group.id) @{ value = @() } }
        $ev = (Invoke-EgCollector).Evidence
        $ev.GroupDiscoveryComplete | Should -BeFalse
        $ev.FeatureReasons.PimGroups | Should -Be 'MissingScope'
        foreach ($group in $groups) { $global:LoaEgCalls | Should -Contain (Get-EgAssignUri $group.id) }
        Should -Invoke Write-Log -ModuleName EntraCollection -Times 1 -Exactly -ParameterFilter { $Level -eq 'WARN' }
    }
    It 'B2 logs the consent failure once when both lists are skipped for subsequent groups' {
        Set-EgRoute $script:egGroupsUri @{ value = @((New-EgGroup -Id $script:egG[1]), (New-EgGroup -Id $script:egG[2])) }
        Set-EgRoute (Get-EgEligUri $script:egG[1]) (New-EgError -Status 403)
        Set-EgRoute (Get-EgAssignUri $script:egG[1]) (New-EgError -Status 403)
        (Invoke-EgCollector).Evidence.FeatureReasons.PimGroups | Should -Be 'MissingScope'
        Should -Invoke Write-Log -ModuleName EntraCollection -Times 1 -Exactly -ParameterFilter { $Level -eq 'WARN' -and $Message -like '*PIM group*incomplete*' }
    }
    It 'B2 interruption between the two PIM reads remains observable' {
        Mock Read-GraphListComplete -ModuleName EntraCollection -ParameterFilter { $Uri -like '*assignmentScheduleInstances*' } { throw 'ZZCANARY' }
        Set-EgRoute $script:egGroupsUri @{ value = @((New-EgGroup -Id $script:egG[1])) }
        Set-EgRoute (Get-EgEligUri $script:egG[1]) @{ value = @() }
        (Invoke-EgCollector).Evidence.FeatureReasons.PimGroups | Should -Be 'Error'
        Should -Invoke Write-Log -ModuleName EntraCollection -Times 1 -Exactly -ParameterFilter { $Level -eq 'ERROR' -and $Message -like '*unexpected error*' }
    }
    It 'B2 collector to cards 200 and 232 preserves independent amounts and withholds unresolved P2' {
        $group = New-EgGroup -Id $script:egG[1]
        $group.mailEnabled = $true
        Set-EgRoute $script:egGroupsUri @{ value = @($group) }
        $ctx = New-EgCtx -Skus @('SPE_E3','AAD_PREMIUM_P2','ENTRA_ID_GOVERNANCE')
        $p2 = Get-SkuMonthlyPrice 'AAD_PREMIUM_P2'
        $delta = [math]::Round(($p2 - (Get-SkuMonthlyPrice 'AAD_PREMIUM')) * 12, 2)
        $bundle = [math]::Round(($p2 + (Get-SkuMonthlyPrice 'ENTRA_ID_GOVERNANCE') - (Get-SkuMonthlyPrice 'ENTRA_SUITE')) * 12, 2)
        $delta | Should -BeGreaterThan 0
        $bundle | Should -BeGreaterThan 0
        foreach ($explicit in $true,$false) {
            $body = if ($explicit) { $script:egUnsupported } else { '' }
            Set-EgRoute (Get-EgEligUri $script:egG[1]) (New-EgError -Status 400 -Body $body)
            Set-EgRoute (Get-EgAssignUri $script:egG[1]) (New-EgError -Status 400 -Body $body)
            $tenant = New-EgTenant -Governance (Invoke-EgCollector).Evidence
            foreach ($priced in $true,$false) {
                if (!$priced) {
                    $tenant.SkuData = $script:egSkuData.Clone()
                    $tenant.SkuData.MonthlyPrices = $script:egSkuData.MonthlyPrices.Clone()
                    $tenant.SkuData.MonthlyPrices.Remove('AAD_PREMIUM')
                }
                $recs = Invoke-EgScenarios -Ctx $ctx -Tenant $tenant -Tags @('ENTRA_P2_DOWNGRADE','ENTRA_SUITE_OVERLAP')
                $down = @($recs | Where-Object Tag -eq 'ENTRA_P2_DOWNGRADE')[0]
                $alt = @($recs | Where-Object Tag -eq 'ENTRA_BUNDLE')[0]
                $down.Savings | Should -Be $(if ($explicit -and $priced) { $delta } else { 0 })
                $alt.Savings | Should -Be $(if ($explicit -and !$priced) { $bundle } else { 0 })
                if (!$explicit) {
                    $down.Metadata.GovernanceUnresolved | Should -BeTrue
                    $down.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
                    $down.Confidence | Should -Be 'Review'
                    $alt.Confidence | Should -Be 'Review'
                }
            }
        }
    }
    It 'a mail-enabled security group whose PIM lists explicitly refuse the resource is not PIM-capable' {
        $mailSecurity = New-EgGroup -Id $script:egG[1]; $mailSecurity.mailEnabled = $true
        Set-EgRoute $script:egGroupsUri @{ value = @($mailSecurity, (New-EgGroup -Id $script:egG[2])) }
        Set-EgRoute (Get-EgEligUri $script:egG[1]) (New-EgError -Status 400 -Body $script:egUnsupported)
        Set-EgRoute (Get-EgAssignUri $script:egG[1]) (New-EgError -Status 400 -Body $script:egUnsupported)
        Set-EgRoute (Get-EgEligUri $script:egG[2]) @{ value = @((New-EgInstance -Principal $script:egU[1])) }
        Set-EgRoute (Get-EgAssignUri $script:egG[2]) @{ value = @() }
        Set-EgRoute (Get-EgGroupPolicyUri $script:egG[2]) @{ value = @() }
        $ev = (Invoke-EgCollector).Evidence
        Should -Invoke Write-Log -ModuleName Helpers -Times 0 -Exactly -ParameterFilter { $Level -eq 'WARN' }
        Should -Invoke Write-Log -ModuleName EntraCollection -Times 1 -Exactly -ParameterFilter { $Message -like '*PIM group*unsupported*' }
        $ev.Complete | Should -BeTrue
        $ev.GroupDiscoveryComplete | Should -BeTrue
        $ev.CandidateGroupCount | Should -Be 2 -Because 'the group is still a candidate and still read'
        @($ev.DependentUpns['PimGroups']) | Should -Be @('user1@contoso.com')
        (Get-EntraGovernanceState -Ctx @{ UPN = 'user9@contoso.com' } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Absent'
    }
    It 'a 400 from any other group shape, or any other failure of a mail-enabled security group, stays GroupDiscovery' {
        $mailUnified = New-EgGroup -Id $script:egG[3] -Types @('Unified'); $mailUnified.mailEnabled = $true
        $mailSecurity = New-EgGroup -Id $script:egG[4]; $mailSecurity.mailEnabled = $true
        $mailOff = New-EgGroup -Id $script:egG[5]; $mailOff.mailEnabled = $false
        foreach ($case in @(
                @{ Name = 'a plain security group, 400'; Group = (New-EgGroup -Id $script:egG[1]); Error = (New-EgError -Status 400 -Body $script:egUnsupported) }
                @{ Name = 'a security group that is not mail-enabled, 400'; Group = $mailOff; Error = (New-EgError -Status 400 -Body $script:egUnsupported) }
                @{ Name = 'a mail-enabled Microsoft 365 group, 400'; Group = $mailUnified; Error = (New-EgError -Status 400 -Body $script:egUnsupported) }
                @{ Name = 'a mail-enabled security group, 400 with a JSON error body'; Group = $mailSecurity; Error = (New-EgError -Status 400 -Body '{"error":{"code":"BadRequest","message":"ZZCANARY"}}') }
                @{ Name = 'a mail-enabled security group, 500'; Group = $mailSecurity; Error = (New-EgError -Status 500) }
                @{ Name = 'a mail-enabled security group, 404'; Group = $mailSecurity; Error = (New-EgError -Status 404) })) {
            Initialize-EgWorld
            $gid = [string]$case.Group.id
            Set-EgRoute $script:egGroupsUri @{ value = @($case.Group) }
            Set-EgRoute (Get-EgEligUri $gid) $case.Error
            Set-EgRoute (Get-EgAssignUri $gid) @{ value = @() }
            $ev = (Invoke-EgCollector).Evidence
            $ev.FeatureReasons['PimGroups'] | Should -Be 'GroupDiscovery' -Because $case.Name
            $ev.GroupDiscoveryComplete | Should -BeFalse -Because $case.Name
            (Get-EntraGovernanceState -Ctx @{ UPN = 'user9@contoso.com' } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Unknown' -Because $case.Name
        }
    }
    It 'a mail-enabled security group that answers counts its eligibilities as usual, and a 400 on a later page is not a refusal' {
        $mailSecurity = New-EgGroup -Id $script:egG[1]; $mailSecurity.mailEnabled = $true
        Set-EgRoute $script:egGroupsUri @{ value = @($mailSecurity) }
        Set-EgRoute (Get-EgEligUri $script:egG[1]) @{ value = @((New-EgInstance -Principal $script:egU[2])) }
        Set-EgRoute (Get-EgAssignUri $script:egG[1]) @{ value = @() }
        Set-EgRoute (Get-EgGroupPolicyUri $script:egG[1]) @{ value = @() }
        $ev = (Invoke-EgCollector).Evidence
        $ev.Complete | Should -BeTrue
        @($ev.DependentUpns['PimGroups']) | Should -Be @('user2@contoso.com')
        # A later page: both lists otherwise empty, so only the page-1 condition keeps the 400 from being read as a refusal.
        Set-EgRoute (Get-EgEligUri $script:egG[1]) (New-EgError -Status 400 -Body $script:egUnsupported)
        Set-EgRoute (Get-EgAssignUri $script:egG[1]) @{ value = @(); '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/a?$skiptoken=a2' }
        Set-EgRoute 'https://graph.microsoft.com/v1.0/a?$skiptoken=a2' (New-EgError -Status 400 -Body $script:egUnsupported)
        $ev = (Invoke-EgCollector).Evidence
        $ev.FeatureReasons['PimGroups'] | Should -Be 'GroupDiscovery'
    }
    It 'a mail-enabled security group that answers one PIM list with items and is refused the other with 400 IS readable through PIM: discovery is incomplete' {
        $mailSecurity = New-EgGroup -Id $script:egG[1]; $mailSecurity.mailEnabled = $true
        Set-EgRoute $script:egGroupsUri @{ value = @($mailSecurity) }
        Set-EgRoute (Get-EgEligUri $script:egG[1]) @{ value = @((New-EgInstance -Principal $script:egU[1])) }
        Set-EgRoute (Get-EgAssignUri $script:egG[1]) (New-EgError -Status 400 -Body $script:egUnsupported)
        Set-EgRoute (Get-EgGroupPolicyUri $script:egG[1]) @{ value = @() }
        $ev = (Invoke-EgCollector).Evidence
        $ev.FeatureReasons['PimGroups'] | Should -Be 'GroupDiscovery'
        @($ev.DependentUpns['PimGroups']) | Should -Be @('user1@contoso.com') -Because 'what was read is still evidence'
        (Get-EntraGovernanceState -Ctx @{ UPN = 'user9@contoso.com' } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Unknown'
        # The other way round: the eligibility list refused, the assignment list answering (a permanent member is still an answer).
        Initialize-EgWorld
        Set-EgRoute $script:egGroupsUri @{ value = @($mailSecurity) }
        Set-EgRoute (Get-EgEligUri $script:egG[1]) (New-EgError -Status 400 -Body $script:egUnsupported)
        Set-EgRoute (Get-EgAssignUri $script:egG[1]) @{ value = @((New-EgInstance -Principal $script:egU[2])) }
        $ev = (Invoke-EgCollector).Evidence
        $ev.FeatureReasons['PimGroups'] | Should -Be 'GroupDiscovery'
        $ev.GroupDiscoveryComplete | Should -BeFalse
    }
    It 'a group refused under the 400 rule does not use up the first read of its kind: a 403 on the next group is still consent missing' {
        $mailSecurity = New-EgGroup -Id $script:egG[1]; $mailSecurity.mailEnabled = $true
        Set-EgRoute $script:egGroupsUri @{ value = @($mailSecurity, (New-EgGroup -Id $script:egG[2]), (New-EgGroup -Id $script:egG[3])) }
        Set-EgRoute (Get-EgEligUri $script:egG[1]) (New-EgError -Status 400 -Body $script:egUnsupported)
        Set-EgRoute (Get-EgAssignUri $script:egG[1]) (New-EgError -Status 400 -Body $script:egUnsupported)
        Set-EgRoute (Get-EgEligUri $script:egG[2]) (New-EgError -Status 403)
        Set-EgRoute (Get-EgAssignUri $script:egG[2]) @{ value = @() }
        Set-EgRoute (Get-EgAssignUri $script:egG[3]) @{ value = @() }
        $ev = (Invoke-EgCollector).Evidence
        $ev.FeatureReasons['PimGroups'] | Should -Be 'MissingScope'
        @($global:LoaEgCalls | Where-Object { $_ -eq (Get-EgEligUri $script:egG[3]) }).Count | Should -Be 0 -Because 'a refused list kind is asked no further'
    }
    It 'only the PIM for Groups permissions missing: no group is read, approvers stay open, and a directory-role approver found is still a positive' {
        $rule = @{ id = 'Approval_EndUser_Assignment'; setting = @{ isApprovalRequired = $true; approvalStages = @(@{ primaryApprovers = @(@{ '@odata.type' = '#microsoft.graph.singleUser'; userId = $script:egU[2] }); escalationApprovers = @() }) } }
        Set-EgRoute $script:egDirPolicyUri @{ value = @(@{ id = 'p'; rules = @($rule) }) }
        Set-EgRoute $script:egGroupsUri @{ value = @((New-EgGroup -Id $script:egG[1])) }
        $ev = (Invoke-EgCollector -Scopes @($script:egAllScopes | Where-Object { $_ -notlike 'Privileged*' })).Evidence
        $ev.FeatureReasons['PimGroups'] | Should -Be 'MissingScope'
        $ev.FeatureReasons['Approvers'] | Should -Be 'GroupDiscovery'
        $ev.GroupDiscoveryComplete | Should -BeFalse
        @($global:LoaEgCalls | Where-Object { $_ -like 'v1.0/groups*' -or $_ -like '*privilegedAccess*' }).Count | Should -Be 0
        @($ev.DependentUpns['Approvers']) | Should -Be @('user2@contoso.com')
        (Get-EntraGovernanceState -Ctx @{ UPN = 'user2@contoso.com' } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Present'
    }

    It 'requires a complete reverse read to settle an incomplete cast, retaining forward proof' {
        Set-EgRoute $script:egGroupsUri @{ value = @((New-EgGroup -Id $script:egG[1])) }
        Set-EgRoute (Get-EgEligUri $script:egG[1]) @{ value = @((New-EgInstance -Principal $script:egG[7] -Kind 'group')) }
        Set-EgRoute (Get-EgAssignUri $script:egG[1]) @{ value = @() }
        Set-EgRoute (Get-EgGroupPolicyUri $script:egG[1]) @{ value = @() }
        Set-EgRoute (Get-EgMembersUri $script:egG[7]) @{ value = @(@{userPrincipalName=$script:egIdToUpn[$script:egU[4]]}); '@odata.count'=2 }
        Set-EgRoute (Get-EgMemberOfUri $script:egU[1]) @{ value = @(@{ id = $script:egG[7] }) }
        Set-EgRoute (Get-EgMemberOfUri $script:egU[2]) @{ value = @(@{ id = $script:egG[5] }) }
        Set-EgRoute (Get-EgMemberOfUri $script:egU[3]) @{ value = @(@{id=$script:egG[7]}); '@odata.count'=2 }
        $ev = (Invoke-EgCollector -Subjects @($script:egIdToUpn[$script:egU[1]], $script:egIdToUpn[$script:egU[2]], $script:egIdToUpn[$script:egU[3]])).Evidence
        $ev.Complete | Should -BeFalse
        $ev.FeatureReasons['PimGroups'] | Should -Be 'Partial'
        (Get-EntraGovernanceState -Ctx @{ UPN = $script:egIdToUpn[$script:egU[1]] } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Present'
        (Get-EntraGovernanceState -Ctx @{ UPN = $script:egIdToUpn[$script:egU[2]] } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Absent' -Because 'never blanket-Unknown a tenant for one failed group read'
        (Get-EntraGovernanceState -Ctx @{ UPN = $script:egIdToUpn[$script:egU[3]] } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Unknown'
        (Get-EntraGovernanceState -Ctx @{ UPN = $script:egIdToUpn[$script:egU[4]] } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Present'
        @($global:LoaEgCalls | Where-Object { $_ -eq (Get-EgMembersUri $script:egG[7]) }).Count | Should -Be 2
        @($global:LoaEgCalls | Where-Object { $_ -eq (Get-EgMemberOfUri $script:egU[3]) }).Count | Should -Be 2
    }
    It 'per account: an eligible group whose members were not all read is settled by each subject''s own memberships (member = positive, outside = settled, unread = open)' {
        Set-EgRoute $script:egGroupsUri @{ value = @((New-EgGroup -Id $script:egG[1])) }
        Set-EgRoute (Get-EgEligUri $script:egG[1]) @{ value = @((New-EgInstance -Principal $script:egG[7] -Kind 'group')) }
        Set-EgRoute (Get-EgAssignUri $script:egG[1]) @{ value = @() }
        Set-EgRoute (Get-EgGroupPolicyUri $script:egG[1]) @{ value = @() }
        Set-EgRoute (Get-EgMembersUri $script:egG[7]) (New-EgError -Status 500)
        Set-EgRoute (Get-EgMemberOfUri $script:egU[1]) @{ value = @(@{ id = $script:egG[7] }) }
        Set-EgRoute (Get-EgMemberOfUri $script:egU[2]) @{ value = @(@{ id = $script:egG[5] }) }
        Set-EgRoute (Get-EgMemberOfUri $script:egU[3]) (New-EgError -Status 500)
        $ev = (Invoke-EgCollector -Subjects @('user1@contoso.com', 'user2@contoso.com', 'user3@contoso.com')).Evidence
        $ev.Complete | Should -BeFalse
        $ev.FeatureReasons['PimGroups'] | Should -Be 'Partial'
        (Get-EntraGovernanceState -Ctx @{ UPN = 'user1@contoso.com' } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Present'
        (Get-EntraGovernanceState -Ctx @{ UPN = 'user2@contoso.com' } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Absent' -Because 'never blanket-Unknown a tenant for one failed group read'
        (Get-EntraGovernanceState -Ctx @{ UPN = 'user3@contoso.com' } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Unknown'
        (Get-EntraGovernanceState -Ctx @{ UPN = 'user4@contoso.com' } -Tenant @{ EntraGovernance = $ev }).State | Should -Be 'Unknown' -Because 'not a subject: nothing settled it'
    }

    It 'never throws: an unexpected error opens every feature it had not finished, with reason Error' {
        Mock Get-IntuneAppGroupMember -ModuleName EntraCollection { throw 'ZZCANARY-boom alice@contoso.com' }
        Set-EgRoute $script:egGroupsUri @{ value = @((New-EgGroup -Id $script:egG[1])) }
        Set-EgRoute (Get-EgEligUri $script:egG[1]) @{ value = @((New-EgInstance -Principal $script:egG[7] -Kind 'group')) }
        Set-EgRoute (Get-EgAssignUri $script:egG[1]) @{ value = @() }
        $run = Invoke-EgCollector
        $run.Evidence.Loaded | Should -BeTrue
        $run.Evidence.Complete | Should -BeFalse
        foreach ($f in $script:egFeatures) { $run.Evidence.FeatureReasons[$f] | Should -Be 'Error' }
    }

    It 'stores and prints no name, id or message (the canaries never leave the collector)' {
        Set-EgRoute $script:egGroupsUri @{ value = @((New-EgGroup -Id $script:egG[1])) }
        Set-EgRoute (Get-EgEligUri $script:egG[1]) (New-EgError -Status 500)
        Set-EgRoute (Get-EgAssignUri $script:egG[1]) @{ value = @() }
        Set-EgRoute $script:egDefsUri (New-EgError -Status 403)
        $run = Invoke-EgCollector
        $haystack = (ConvertTo-EgText $run.Evidence) + (($run.Console + $run.Warnings) -join ' ')
        $haystack | Should -Not -Match 'ZZCANARY|alice|bbbbbbbb|cccccccc|99999999'
        $run.Warnings.Count | Should -Be 1
    }
}

Describe 'Scenario 200 -- the Entra ID P2 -> P1 downgrade in each governance evidence state' {
    BeforeAll {
        $script:egP = Get-EgPrices
        $script:egNoPimText = "Has standalone Entra ID P2 ($([char]0x20AC)$($script:egP.P2.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but is not an admin (no directory-role PIM eligibility) and not in scope for Risk-Based CA. A downgrade to Entra ID P1 ($([char]0x20AC)$($script:egP.P1.ToString('N2', [cultureinfo]::InvariantCulture))/mo) may be worth considering. Savings: $([char]0x20AC)$(($script:egP.P2 - $script:egP.P1).ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($script:egP.Annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
        $script:egUnknownEv = New-EgEvidence -Reasons @{ AccessReviews = 'MissingScope' } -AllExcept @(@{ Feature = 'AccessReviews'; Except = @() })
    }
    It 'the fixture really prices the downgrade (non-vacuity)' {
        $script:egP.Annual | Should -BeGreaterThan 0
    }
    It 'before the collector ran (no key, or the NotRun default): today''s figure, confidence, stamp and text, byte for byte -- no interim zeroing, demotion or Azure-only disclosure' {
        foreach ($tenant in @((New-EgTenant -NoKey), (New-EgTenant -Governance (New-EgEvidence -Loaded $false)))) {
            $recs = Invoke-Eg200 -Ctx (New-EgCtx -Skus @('AAD_PREMIUM_P2')) -Tenant $tenant
            $recs.Count | Should -Be 1
            $recs[0].Savings | Should -Be $script:egP.Annual
            $recs[0].Confidence | Should -Be 'Medium'
            $recs[0].Priority | Should -Be 200
            $recs[0].Metadata.FlaggedSkus | Should -Be @('AAD_PREMIUM_P2')
            $recs[0].Text | Should -BeExactly $script:egNoPimText
            $recs[0].Text | Should -Not -Match 'Azure'
        }
    }
    It 'complete absence: the same figure, confidence and stamp, plus the measured features and the Azure sentence once' {
        $recs = Invoke-Eg200 -Ctx (New-EgCtx -Skus @('AAD_PREMIUM_P2')) -Tenant (New-EgTenant -Governance (New-EgEvidence))
        $recs[0].Savings | Should -Be $script:egP.Annual
        $recs[0].Confidence | Should -Be 'Medium'
        $recs[0].Metadata.FlaggedSkus | Should -Be @('AAD_PREMIUM_P2')
        $insert = ' No eligible or time-bound PIM for Groups membership or ownership, PIM approval role, access review or access package assignment was found for this account. ' + $script:egAzure
        $recs[0].Text | Should -BeExactly ($script:egNoPimText.Replace(' Savings: ', $insert + ' Savings: ')) -Because 'set before the money sentence, which the dashboards lift into the badge'
        ([regex]::Matches($recs[0].Text, [regex]::Escape($script:egAzure))).Count | Should -Be 1
    }
    It 'complete presence: Savings 0, Review, no stamp, Priority 282, the dependency named feature by feature' {
        $ev = New-EgEvidence -Dependents @{ PimGroups = @('p2user@contoso.com'); AccessPackages = @('p2user@contoso.com') }
        $recs = Invoke-Eg200 -Ctx (New-EgCtx -Skus @('AAD_PREMIUM_P2')) -Tenant (New-EgTenant -Governance $ev)
        $recs.Count | Should -Be 1
        $recs[0].Savings | Should -Be 0
        $recs[0].Confidence | Should -Be 'Review'
        $recs[0].Priority | Should -Be 282
        $recs[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $recs[0].Text | Should -Match 'has an eligible or time-bound membership or ownership of a PIM-managed group and has an access package assignment\.'
        $recs[0].Text | Should -Match 'so a downgrade to Entra ID P1 is not counted here\.'
        $recs[0].Text | Should -Not -Match 'Savings:|would otherwise save'
        ([regex]::Matches($recs[0].Text, [regex]::Escape($script:egAzure))).Count | Should -Be 1
    }
    It 'Unknown: Savings 0, Review, no stamp, Priority 282, the GovernanceUnresolved marker, the gap named, the figure only in the conditional voice' {
        $recs = Invoke-Eg200 -Ctx (New-EgCtx -Skus @('AAD_PREMIUM_P2')) -Tenant (New-EgTenant -Governance $script:egUnknownEv)
        $recs.Count | Should -Be 1
        $recs[0].Savings | Should -Be 0
        $recs[0].Confidence | Should -Be 'Review'
        $recs[0].Priority | Should -Be 282
        $recs[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $recs[0].Metadata['GovernanceUnresolved'] | Should -BeTrue
        $recs[0].Text | Should -Match 'Whether this account depends on access reviews could not be assessed because the app registration has no consent to read access reviews\.'
        $recs[0].Text | Should -Match ([regex]::Escape("would otherwise save about $([char]0x20AC)$($script:egP.Annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr, and it is not counted until this can be assessed."))
        $recs[0].Text | Should -Not -Match 'Savings:'
        ([regex]::Matches($recs[0].Text, [regex]::Escape($script:egAzure))).Count | Should -Be 1
        $recs[0].Text.IndexOf($script:egAzure) | Should -BeGreaterThan $recs[0].Text.IndexOf('could not be assessed') -Because 'under Unknown the Azure sentence is never the only disclosure'
    }
    It 'Unknown with the Entra ID P1 price missing still names the gap, shows no figure and books nothing' {
        $tenant = New-EgTenant -Governance $script:egUnknownEv
        $prices = @{}; foreach ($k in $script:egSkuData.MonthlyPrices.Keys) { if ($k -ne 'AAD_PREMIUM') { $prices[$k] = $script:egSkuData.MonthlyPrices[$k] } }
        $sku = @{}; foreach ($k in $script:egSkuData.Keys) { $sku[$k] = $script:egSkuData[$k] }; $sku['MonthlyPrices'] = $prices
        $tenant.SkuData = $sku
        $recs = Invoke-Eg200 -Ctx (New-EgCtx -Skus @('AAD_PREMIUM_P2')) -Tenant $tenant
        $recs[0].Savings | Should -Be 0
        $recs[0].Text | Should -Match 'could not be assessed'
        $recs[0].Text | Should -Match 'Entra ID P1 price is also missing'
        $recs[0].Text | Should -Not -Match 'would otherwise save'
    }
    It 'Unknown beside a failed directory-role fetch names both gaps' {
        $tenant = New-EgTenant -Governance $script:egUnknownEv
        $tenant.PimDataLoaded = $false
        $recs = Invoke-Eg200 -Ctx (New-EgCtx -Skus @('AAD_PREMIUM_P2')) -Tenant $tenant
        $recs[0].Text | Should -Match 'PIM role eligibility could not be verified this run either'
        $recs[0].Savings | Should -Be 0
    }
    It 'per account: the settled account keeps the booked figure beside an Unknown one on the same partial read' {
        $ev = New-EgEvidence -Reasons @{ PimGroups = 'Partial' } -AllExcept @(@{ Feature = 'PimGroups'; Except = @('settled@contoso.com') })
        $settled = Invoke-Eg200 -Ctx (New-EgCtx -Skus @('AAD_PREMIUM_P2') -Upn 'settled@contoso.com') -Tenant (New-EgTenant -Governance $ev)
        $open = Invoke-Eg200 -Ctx (New-EgCtx -Skus @('AAD_PREMIUM_P2') -Upn 'open@contoso.com') -Tenant (New-EgTenant -Governance $ev)
        $settled[0].Savings | Should -Be $script:egP.Annual
        $open[0].Savings | Should -Be 0
    }
}

Describe 'The 200 -> 232 chain, the two ordering rules, the user row and the executive summary' {
    BeforeAll {
        $script:egP = Get-EgPrices
        # A standalone P2 + Governance beside Microsoft 365 E3 (another Entra ID P1 source): 232's Check 2 offers the Entra Suite consolidation.
        $script:egChainSkus = @('SPE_E3', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE')
        $script:egSuite = [math]::Round(([decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM_P2') + [decimal](Get-SkuMonthlyPrice 'ENTRA_ID_GOVERNANCE') - [decimal](Get-SkuMonthlyPrice 'ENTRA_SUITE')) * 12, 2)
        function script:Invoke-EgChain {
            param($Governance, [switch]$NoKey, [string[]]$Skus = $script:egChainSkus)
            $tenant = if ($NoKey) { New-EgTenant -NoKey } else { New-EgTenant -Governance $Governance }
            $ctx = New-EgCtx -Skus $Skus
            $recs = Invoke-EgScenarios -Tags @('ENTRA_P2_DOWNGRADE', 'ENTRA_SUITE_OVERLAP') -Ctx $ctx -Tenant $tenant
            $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs)
            @{ Recs = $recs; Row = $row; Ctx = $ctx }
        }
        function script:Get-EgHeadline {
            param($Row)
            $summary = Build-ExecutiveSummary -UserRows @($Row) -SkuInventoryData @{}
            $headline = @($summary | Where-Object { $_.Category -eq 'Estimated Optimization Potential' })
            if ($headline.Count -ne 1) { throw 'no headline row' }
            [decimal]$headline[0].'Annual Amount (EUR)'
        }
    }
    It 'the consolidation is priced on this fixture (non-vacuity)' {
        $script:egSuite | Should -BeGreaterThan $script:egP.Annual
    }
    It 'before the collector ran: 200 books, 232 is the zeroed alternative (BF-016), the row books 200''s figure' {
        $chain = Invoke-EgChain -NoKey
        (@($chain.Recs | Where-Object Tag -eq 'ENTRA_P2_DOWNGRADE'))[0].Savings | Should -Be $script:egP.Annual
        (@($chain.Recs | Where-Object Tag -eq 'ENTRA_BUNDLE'))[0].Savings | Should -Be 0
        $chain.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $chain.Row.'Estimated Annual Savings (EUR)' | Should -Be $script:egP.Annual
    }
    It 'fixture 1 -- Unknown cannot move the unsupported saving from 200 into 232: both cards at 0 / Review, the row and the executive summary count none of it' {
        $ev = New-EgEvidence -Reasons @{ PimGroups = 'GroupDiscovery' } -AllExcept @(@{ Feature = 'PimGroups'; Except = @() })
        $chain = Invoke-EgChain -Governance $ev
        $down = @($chain.Recs | Where-Object Tag -eq 'ENTRA_P2_DOWNGRADE'); $bundle = @($chain.Recs | Where-Object Tag -eq 'ENTRA_BUNDLE')
        $down.Count | Should -Be 1; $bundle.Count | Should -Be 1
        $down[0].Savings | Should -Be 0
        $bundle[0].Savings | Should -Be 0
        $bundle[0].Confidence | Should -Be 'Review'
        $bundle[0].Priority | Should -Be 282
        $bundle[0].Text | Should -Match 'PIM-managed groups could not all be discovered'
        $bundle[0].Text | Should -Match 'would otherwise save about'
        $bundle[0].Text | Should -Not -Match 'Potential savings'
        $bundle[0].Text | Should -Not -Match 'Azure' -Because 'the Azure sentence ships on the ENTRA_P2_DOWNGRADE card only'
        $chain.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $chain.Row.'Estimated Annual Savings (EUR)' | Should -Be 0
        (Get-EgHeadline -Row $chain.Row) | Should -Be 0
    }
    It 'control: without the 200 marker the consolidation books in full on the same seat (the follow-200 rule is what zeroes it)' {
        $ctx = New-EgCtx -Skus $script:egChainSkus
        $recs = @(& (Get-EgDefinition 'ENTRA_SUITE_OVERLAP').Evaluate $ctx @{} (New-EgTenant -Governance (New-EgEvidence)) | Where-Object { $_ })
        (@($recs | Where-Object Tag -eq 'ENTRA_BUNDLE'))[0].Savings | Should -Be $script:egSuite
    }
    It 'complete presence: 200 books nothing and stamps nothing, so 232''s consolidation (which keeps P2 and Governance) books on its own evidence' {
        $chain = Invoke-EgChain -Governance (New-EgEvidence -Dependents @{ AccessReviews = @('p2user@contoso.com') })
        (@($chain.Recs | Where-Object Tag -eq 'ENTRA_P2_DOWNGRADE'))[0].Savings | Should -Be 0
        (@($chain.Recs | Where-Object Tag -eq 'ENTRA_BUNDLE'))[0].Savings | Should -Be $script:egSuite
        $chain.Row.'Estimated Annual Savings (EUR)' | Should -Be $script:egSuite
        (Get-EgHeadline -Row $chain.Row) | Should -Be $script:egSuite
    }
    It 'fixture 2 -- an independent valid saving stays attributed beside the Unknown card: the money card is the headline and the row books it' {
        $ev = New-EgEvidence -Reasons @{ AccessPackages = 'PagingFailure' } -AllExcept @(@{ Feature = 'AccessPackages'; Except = @() })
        $ctx = New-EgCtx -Skus @('ENTERPRISEPACK', 'AAD_PREMIUM_P2', 'VISIOCLIENT') -Set @{ MailboxSizeMB = 2000; MailboxType = 'UserMailbox' }
        $recs = Invoke-EgScenarios -Tags @('INACTIVE_ADDON', 'ENTRA_P2_DOWNGRADE') -Ctx $ctx -Tenant (New-EgTenant -Governance $ev)
        $money = @($recs | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' -and $_.Savings -gt 0 })
        $money.Count | Should -Be 1 -Because 'non-vacuity: the independent card books on this seat'
        (Get-WinningRecommendation -Recommendations $recs).Tag | Should -Be 'INACTIVE_ADDON'
        $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs)
        $row.'Estimated Annual Savings (EUR)' | Should -Be $money[0].Savings
    }
    It 'the primary-category rule: the Unknown card''s Priority 282 is what keeps it from heading a booked card that runs after 200 (control: at 200 it would win)' {
        $unknown = (Invoke-Eg200 -Ctx (New-EgCtx -Skus @('AAD_PREMIUM_P2')) -Tenant (New-EgTenant -Governance (New-EgEvidence -Reasons @{ Approvers = 'Error' } -AllExcept @(@{ Feature = 'Approvers'; Except = @() }))))[0]
        $later = [Recommendation]::new(); $later.Tag = 'E3_TO_E1'; $later.Savings = 226.56d; $later.Tier = 2; $later.Confidence = 'Medium'; $later.Priority = 255
        (Get-WinningRecommendation -Recommendations @($unknown, $later)).Tag | Should -Be 'E3_TO_E1'
        $unknown.Priority = 200
        (Get-WinningRecommendation -Recommendations @($unknown, $later)).Tag | Should -Be 'ENTRA_P2_DOWNGRADE' -Because 'control: the scenario''s own Priority would let the zero card head the row'
    }
    It 'fixture 3 -- beside a booked whole-account route the downgrade advice stands down, the governance RISK stays as a Savings-0 caveat (Unknown and Present), Absent stays silent' {
        $route = [Recommendation]::new(); $route.Tag = 'DORMANT'; $route.Savings = 300; $route.Tier = 1; $route.Confidence = 'High'; $route.Priority = 40
        $prior = @{ DORMANT = [System.Collections.Generic.List[Recommendation]]@($route) }
        $ctx = New-EgCtx -Skus @('AAD_PREMIUM_P2')
        $unknownEv = New-EgEvidence -Reasons @{ AccessReviews = 'MissingScope' } -AllExcept @(@{ Feature = 'AccessReviews'; Except = @() })
        $caveat = Invoke-Eg200 -Ctx $ctx -Tenant (New-EgTenant -Governance $unknownEv) -Prior $prior
        $caveat.Count | Should -Be 1
        $caveat[0].Savings | Should -Be 0
        $caveat[0].Priority | Should -Be 282
        $caveat[0].Text | Should -Match "^Another assessment books removing this account's licenses"
        $caveat[0].Text | Should -Match 'could not be assessed because the app registration has no consent to read access reviews\. Review that before the license is removed\.'
        $caveat[0].Text | Should -Not -Match 'downgrade to Entra ID P1 \(|Savings:'
        $present = Invoke-Eg200 -Ctx $ctx -Tenant (New-EgTenant -Governance (New-EgEvidence -Dependents @{ Approvers = @('p2user@contoso.com') })) -Prior $prior
        $present[0].Text | Should -Match 'approves PIM activation requests\. Microsoft licensing requires Entra ID P2 or Microsoft Entra ID Governance for that use, so review it before the license is removed\.'
        (Invoke-Eg200 -Ctx $ctx -Tenant (New-EgTenant -Governance (New-EgEvidence)) -Prior $prior).Count | Should -Be 0
        (Invoke-Eg200 -Ctx $ctx -Tenant (New-EgTenant -NoKey) -Prior $prior).Count | Should -Be 0 -Because 'before the collector ran the stand-down is silent, as today'
        $route.Savings = 0
        (Invoke-Eg200 -Ctx $ctx -Tenant (New-EgTenant -Governance $unknownEv) -Prior $prior).Count | Should -Be 0 -Because 'control: a route at Savings 0 is not booked, so no caveat (and the presence-based dormancy stand-down returns nothing)'
    }
    It 'fixture 3b (review F1) -- a hold-blocked route is a route for 200 but not a stand-down for 232: under Unknown the caveat carries the marker and 232 follows (0 / Review / gap); control: an unstamped route stands 232 down itself' {
        $ctx = New-EgCtx -Skus @('SPE_E3', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE')
        $tenant = New-EgTenant -Governance (New-EgEvidence -Reasons @{ AccessReviews = 'MissingScope' } -AllExcept @(@{ Feature = 'AccessReviews'; Except = @() }))
        foreach ($holdBlocked in $true, $false) {
            $route = [Recommendation]::new(); $route.Tag = 'DORMANT'; $route.Savings = 300; $route.Tier = 1; $route.Confidence = 'Review'; $route.Priority = 40
            if ($holdBlocked) { $route.Metadata['HoldBlocked'] = $true }
            $prior = @{ DORMANT = [System.Collections.Generic.List[Recommendation]]@($route) }
            $caveat = Invoke-Eg200 -Ctx $ctx -Tenant $tenant -Prior $prior
            $caveat.Count | Should -Be 1
            $caveat[0].Savings | Should -Be 0
            $caveat[0].Metadata['GovernanceUnresolved'] | Should -BeTrue -Because 'the caveat is 200''s withheld downgrade, so 232 must be able to follow it'
            $prior['ENTRA_P2_DOWNGRADE'] = [System.Collections.Generic.List[Recommendation]]@($caveat[0])
            $out232 = @(& (Get-EgDefinition 'ENTRA_SUITE_OVERLAP').Evaluate $ctx $prior $tenant | Where-Object { $_ })
            $bundle = @($out232 | Where-Object Tag -eq 'ENTRA_BUNDLE')
            if ($holdBlocked) {
                $bundle.Count | Should -Be 1 -Because '232 reads the dormancy claim hold-safe, so it does not stand down beside a hold-blocked removal'
                $bundle[0].Savings | Should -Be 0
                $bundle[0].Confidence | Should -Be 'Review'
                $bundle[0].Priority | Should -Be 282
                $bundle[0].Text | Should -Match 'could not be assessed'
                $bundle[0].Text | Should -Not -Match 'Potential savings'
            } else {
                $bundle.Count | Should -Be 0 -Because 'control: beside an unstamped booked removal 232 stands down on its own'
            }
        }
    }
    # PR 544, Fable review F1: 200's check on the licenses that need Entra ID P2 ran before the caveat and silenced it. The removal takes that P2 away all the same.
    It 'fixture 3c -- <_> keeps the governance caveat beside a booked removal, on hold or not, and gets no other card from 200' -ForEach @(
        'ENTRA_ID_GOVERNANCE_P2', 'ENTRA_ID_GOVERNANCE_P2_FLW', 'Microsoft_Entra_ID_Governance_P2', 'Microsoft_Entra_Suite_Step_Up_for_Microsoft_Entra_ID_P2') {
        $ctx = New-EgCtx -Skus @('SPE_F1', 'AAD_PREMIUM_P2', $_)
        $plain = New-EgCtx -Skus @('SPE_F1', 'AAD_PREMIUM_P2')
        $tenants = @{
            Present = New-EgTenant -Governance (New-EgEvidence -Dependents @{ Approvers = @('p2user@contoso.com') })
            Unknown = New-EgTenant -Governance (New-EgEvidence -Reasons @{ AccessReviews = 'MissingScope' } -AllExcept @(@{ Feature = 'AccessReviews'; Except = @() }))
            Absent  = New-EgTenant -Governance (New-EgEvidence)
        }
        foreach ($holdBlocked in $false, $true) {
            $route = [Recommendation]::new(); $route.Tag = 'DORMANT'; $route.Savings = 218.76; $route.Tier = 1; $route.Confidence = 'High'; $route.Priority = 40
            if ($holdBlocked) { $route.Metadata['HoldBlocked'] = $true }
            foreach ($state in 'Present', 'Unknown') {
                $prior = @{ DORMANT = [System.Collections.Generic.List[Recommendation]]@($route) }
                $caveat = Invoke-Eg200 -Ctx $ctx -Tenant $tenants[$state] -Prior $prior
                $caveat.Count | Should -Be 1 -Because "the removal takes away the Entra ID P2 the dependency needs ($state, on hold: $holdBlocked)"
                $caveat[0].Savings | Should -Be 0
                $caveat[0].Confidence | Should -Be 'Review'
                $caveat[0].Priority | Should -Be 282
                $caveat[0].Text | Should -Match "^Another assessment books removing this account's licenses"
                $caveat[0].Text | Should -BeExactly (Invoke-Eg200 -Ctx $plain -Tenant $tenants[$state] -Prior $prior)[0].Text -Because 'it is the caveat an account without the step-up gets'
                $caveat[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'the removal books the money'
                $prior['ENTRA_P2_DOWNGRADE'] = [System.Collections.Generic.List[Recommendation]]@($caveat[0])
                @(& (Get-EgDefinition 'ENTRA_SUITE_OVERLAP').Evaluate $ctx $prior $tenants[$state] | Where-Object { $_ }).Count | Should -Be 0 -Because '232 consolidates no Entra ID P2 a step-up needs'
            }
        }
        # $route is the one on hold here: 200 reads it as no removal for its own downgrade, so only the step-up keeps the downgrade away.
        $onHold = @{ DORMANT = [System.Collections.Generic.List[Recommendation]]@($route) }
        (Invoke-Eg200 -Ctx $ctx -Tenant $tenants.Absent -Prior $onHold).Count | Should -Be 0 -Because 'no dependency: no caveat, and the step-up needs the Entra ID P2'
        (Invoke-Eg200 -Ctx $plain -Tenant $tenants.Absent -Prior $onHold)[0].Savings | Should -Be 32.76d -Because 'control: without the step-up the downgrade books'
        foreach ($state in 'Present', 'Unknown', 'Absent') {
            (Invoke-Eg200 -Ctx $ctx -Tenant $tenants[$state]).Count | Should -Be 0 -Because "without a booked removal there is no caveat, and no downgrade to weigh ($state)"
            (Invoke-Eg200 -Ctx $plain -Tenant $tenants[$state]).Count | Should -Be 1 -Because "control: without the step-up 200 has a card ($state)"
        }
    }
    It 'the row with the route caveat books the route''s figure only' {
        $route = [Recommendation]::new(); $route.Tag = 'DORMANT'; $route.Category = 'Dormant'; $route.Savings = 300; $route.Tier = 1; $route.Confidence = 'High'; $route.Priority = 40
        $ctx = New-EgCtx -Skus @('AAD_PREMIUM_P2')
        $caveat = (Invoke-Eg200 -Ctx $ctx -Tenant (New-EgTenant -Governance (New-EgEvidence -Reasons @{ AccessReviews = 'MissingScope' } -AllExcept @(@{ Feature = 'AccessReviews'; Except = @() }))) -Prior @{ DORMANT = [System.Collections.Generic.List[Recommendation]]@($route) })[0]
        $caveat.Category = 'Entra P2 Downgrade'
        $row = Build-UserRow -Context $ctx -Recommendations @($route, $caveat) -PrimaryCategory 'Dormant'
        $row.'Estimated Annual Savings (EUR)' | Should -Be ([math]::Min([decimal]300, $ctx.AnnualCost))
    }
}

Describe 'Card 232 reads every Entra ID Governance and Entra Suite spelling (register item 24)' {
    # Owner, 2026-12-30: Governance P2 beside a suite and the Frontline Entra Suite are read too. Microsoft Learn (Entra ID Governance licensing fundamentals):
    # every standalone governance product has the same capabilities, the suites include them, and the step-up products require Entra ID P2.
    BeforeDiscovery {
        $governance = @(
            @{ Gov = 'ENTRA_ID_GOVERNANCE'; Amount = 73.20d; Shown = 'Entra ID Governance' }
            @{ Gov = 'Microsoft_Entra_ID_Governance'; Amount = 73.20d; Shown = 'Entra ID Governance' }
            @{ Gov = 'ENTRA_ID_GOVERNANCE_FLW'; Amount = 49.20d; Shown = 'Entra ID Governance (FLW)' }
            @{ Gov = 'ENTRA_ID_GOVERNANCE_P2'; Amount = 42.00d; Shown = 'Entra ID Governance P2' }
            @{ Gov = 'ENTRA_ID_GOVERNANCE_P2_FLW'; Amount = 0d; Shown = 'Entra ID Governance P2 (FLW)' })
        $suites = @(
            @{ Suite = 'ENTRA_SUITE'; Base = @('SPE_F1'); SuiteShown = 'Entra Suite' }
            @{ Suite = 'Microsoft_Entra_Suite'; Base = @('SPE_F1'); SuiteShown = 'Entra Suite' }
            @{ Suite = 'ENTRA_SUITE_FLW'; Base = @('SPE_F1'); SuiteShown = 'Microsoft Entra Suite (FLW)' }
            @{ Suite = 'Microsoft_Entra_Suite_Step_Up_for_Microsoft_Entra_ID_P2'; Base = @('SPE_F1', 'AAD_PREMIUM_P2'); SuiteShown = 'Entra Suite' })
        $pairs = foreach ($s in $suites) { foreach ($g in $governance) { $s + $g } }
        $priced = @($pairs | Where-Object { $_.Amount -gt 0 })
        $unpriced = @($pairs | Where-Object { $_.Amount -eq 0 })
        if ($priced.Count -ne 16 -or $unpriced.Count -ne 4) { throw 'the suite and governance table lost cases' }
    }
    BeforeAll {
        $script:gfEuro = [string][char]0x20AC
        $script:gfStepUp = 'Microsoft_Entra_Suite_Step_Up_for_Microsoft_Entra_ID_P2'
        # 232's real Evaluate on its own: the card before any earlier card has claimed a license.
        function script:Invoke-Gf232 {
            param([Parameter(Mandatory)] [string[]]$Skus, $Tenant = (New-EgTenant -NoKey), [hashtable]$Prior = @{})
            $out = @(& (Get-EgDefinition 'ENTRA_SUITE_OVERLAP').Evaluate (New-EgCtx -Skus $Skus) $Prior $Tenant | Where-Object { $_ })
            return , $out
        }
        # Every scenario in priority order, then the real row.
        function script:Invoke-GfSeat {
            param([Parameter(Mandatory)] [string[]]$Skus, $Tenant = (New-EgTenant -NoKey), [hashtable]$Set = @{})
            $ctx = New-EgCtx -Skus $Skus -Set $Set
            Reset-ScenarioErrorTotal
            $recs = @(Invoke-Scenarios -Scenarios @($script:egScenarios | Sort-Object { $_.Priority }) -Context $ctx -TenantContext $Tenant | Where-Object { $_ })
            if ((Get-ScenarioErrorTotal) -gt 0) { throw 'an Evaluate threw (Invoke-Scenarios swallows it)' }
            @{ Recs = $recs; Ctx = $ctx; Row = (Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs)) }
        }
        function script:Get-GfStamp { param($Rec) if ($Rec.Metadata -and $Rec.Metadata.ContainsKey('FlaggedSkus')) { [string[]]$Rec.Metadata['FlaggedSkus'] } }
        function script:Get-GfClaims { param($Recs, [string]$Sku) $hits = @($Recs | Where-Object { $_.Savings -gt 0 -and @(Get-GfStamp $_) -contains $Sku }); return , $hits }
        # 160's card as an earlier card: the amount it books and the licenses it names.
        function script:New-GfRoomPrior {
            param([decimal]$Savings, [string[]]$Named)
            $rec = [Recommendation]::new()
            $rec.Tag = 'ROOM_EQUIPMENT'; $rec.Tier = 2; $rec.Savings = $Savings; $rec.Confidence = 'High'; $rec.Metadata = @{ FlaggedSkus = $Named }
            @{ ROOM_EQUIPMENT = @($rec) }
        }
        function script:Assert-GfRow {
            param($Seat, [decimal]$Amount)
            $value = $Seat.Row.'Estimated Annual Savings (EUR)'
            $value | Should -BeOfType ([decimal])
            $value | Should -Be $Amount
            $value | Should -BeLessOrEqual $Seat.Ctx.AnnualCost
        }
    }

    It 'beside <Suite>, <Gov> is claimed at its own price and named as held' -ForEach $priced {
        $cards = Invoke-Gf232 -Skus ($Base + $Suite + $Gov)
        $cards.Count | Should -Be 1
        $cards[0].Tag | Should -Be 'ENTRA_SUITE_OVERLAP'
        $cards[0].Savings | Should -Be $Amount
        $cards[0].Confidence | Should -Be 'High'
        $cards[0].Tier | Should -Be 2
        @(Get-GfStamp $cards[0]) | Should -Be @($Gov) -Because 'only the governance license is claimed, in the held spelling'
        $cards[0].Text | Should -BeExactly "User has both $SuiteShown and standalone $Shown. Entra Suite natively includes Governance -- the standalone license is redundant. Annual overlap cost: $script:gfEuro$($Amount.ToString('N2', [cultureinfo]::InvariantCulture))"
    }
    It 'beside <Suite>, <Gov> is counted once when every card runs (070 or 232, never both)' -ForEach $priced {
        $seat = Invoke-GfSeat -Skus ($Base + $Suite + $Gov)
        $claims = Get-GfClaims $seat.Recs $Gov
        $claims.Count | Should -Be 1
        $claims[0].Savings | Should -Be $Amount
        Assert-GfRow $seat $Amount
    }
    It 'beside <Suite>, <Gov> has no price: a review card that says so, books nothing and claims nothing' -ForEach $unpriced {
        (Get-SkuMonthlyPrice $Gov) | Should -Be 0 -Because 'the case stands on a missing price'
        $cards = Invoke-Gf232 -Skus ($Base + $Suite + $Gov)
        $cards.Count | Should -Be 1
        $cards[0].Tag | Should -Be 'ENTRA_SUITE_OVERLAP'
        $cards[0].Savings | Should -Be 0
        $cards[0].Confidence | Should -Be 'Review'
        $cards[0].Tier | Should -Be 2
        $cards[0].Priority | Should -Be 282 -Because 'a card at zero never heads a row over a card with an amount'
        @(Get-GfStamp $cards[0]).Count | Should -Be 0
        $cards[0].Text | Should -BeExactly "User has both $SuiteShown and standalone $Shown. Entra Suite natively includes Governance, so the standalone license may be redundant. No price is known for it, so no savings are counted here."
        $seat = Invoke-GfSeat -Skus ($Base + $Suite + $Gov)
        @($seat.Recs | Where-Object Tag -eq 'ENTRA_SUITE_OVERLAP').Count | Should -Be 1
        Assert-GfRow $seat 0
    }
    It 'control: <_> without a governance license gets no card from 232' -ForEach @('ENTRA_SUITE', 'Microsoft_Entra_Suite', 'ENTRA_SUITE_FLW') {
        (Invoke-Gf232 -Skus @('SPE_F1', $_)).Count | Should -Be 0
    }
    It 'control: <_> without a suite or Entra ID P2 gets no card from 232' -ForEach @('ENTRA_ID_GOVERNANCE', 'Microsoft_Entra_ID_Governance', 'ENTRA_ID_GOVERNANCE_FLW', 'ENTRA_ID_GOVERNANCE_P2', 'ENTRA_ID_GOVERNANCE_P2_FLW') {
        (Invoke-Gf232 -Skus @('SPE_F1', $_)).Count | Should -Be 0
    }

    It 'two governance licenses beside <Suite> are each counted once, whatever their order' -ForEach @(
        @{ Suite = 'ENTRA_SUITE'; Order = @('ENTRA_ID_GOVERNANCE', 'ENTRA_ID_GOVERNANCE_FLW') }
        @{ Suite = 'ENTRA_SUITE'; Order = @('ENTRA_ID_GOVERNANCE_FLW', 'ENTRA_ID_GOVERNANCE') }
        @{ Suite = 'ENTRA_SUITE_FLW'; Order = @('ENTRA_ID_GOVERNANCE', 'ENTRA_ID_GOVERNANCE_FLW') }) {
        $seat = Invoke-GfSeat -Skus (@('SPE_F1', $Suite) + $Order)
        (Get-GfClaims $seat.Recs 'ENTRA_ID_GOVERNANCE').Count | Should -Be 1
        $front = Get-GfClaims $seat.Recs 'ENTRA_ID_GOVERNANCE_FLW'
        $front.Count | Should -Be 1
        $front[0].Tag | Should -Be 'ENTRA_SUITE_OVERLAP'
        Assert-GfRow $seat 122.40d
    }

    It 'beside Entra ID P2 with Entra ID P1 from another license, <Gov> consolidates at its own price: <Amount>' -ForEach @(
        @{ Gov = 'ENTRA_ID_GOVERNANCE'; Amount = 58.08d; Shown = 'Entra ID Governance'; Price = '6.10'; Sum = '15.24' }
        @{ Gov = 'Microsoft_Entra_ID_Governance'; Amount = 58.08d; Shown = 'Entra ID Governance'; Price = '6.10'; Sum = '15.24' }
        @{ Gov = 'ENTRA_ID_GOVERNANCE_FLW'; Amount = 34.08d; Shown = 'Entra ID Governance (FLW)'; Price = '4.10'; Sum = '13.24' }) {
        $cards = Invoke-Gf232 -Skus @('SPE_F1', 'AAD_PREMIUM_P2', $Gov)
        $cards.Count | Should -Be 1
        $cards[0].Tag | Should -Be 'ENTRA_BUNDLE'
        $cards[0].Savings | Should -Be $Amount
        $cards[0].Confidence | Should -Be 'High'
        $cards[0].Text | Should -Match ([regex]::Escape("Entra ID P2 ($($script:gfEuro)9.14/mo) + $Shown ($($script:gfEuro)$Price/mo) = $($script:gfEuro)$Sum/mo."))
        # Microsoft Learn (Microsoft Entra licensing) lists what the suite includes. Entra ID P2 itself is not on that list.
        $cards[0].Text | Should -Match ([regex]::Escape("Consolidating into Entra Suite ($($script:gfEuro)10.40/mo) -- which includes Entra ID Governance, Entra ID Protection, Entra Internet Access and Entra Private Access -- is an option."))
        # 200 claims the same P2 when it books its own downgrade: the two are alternatives, so 232 is shown at zero.
        $seat = Invoke-GfSeat -Skus @('SPE_F1', 'AAD_PREMIUM_P2', $Gov)
        $bundle = @($seat.Recs | Where-Object Tag -eq 'ENTRA_BUNDLE')
        $bundle.Count | Should -Be 1
        $bundle[0].Savings | Should -Be 0
        $bundle[0].Confidence | Should -Be 'Review'
        $bundle[0].Text | Should -Match 'would otherwise save about'
        Assert-GfRow $seat 32.76d
        # Where the account is confirmed to use a governance feature, 200 books nothing and the consolidation carries the row.
        $used = Invoke-GfSeat -Skus @('SPE_F1', 'AAD_PREMIUM_P2', $Gov) -Tenant (New-EgTenant -Governance (New-EgEvidence -Dependents @{ AccessReviews = @('p2user@contoso.com') }))
        Assert-GfRow $used $Amount
    }
    It 'Frontline governance beside a P2 whose downgrade 200 withheld follows 200: zero, Review, Priority 282' {
        $ev = New-EgEvidence -Reasons @{ PimGroups = 'GroupDiscovery' } -AllExcept @(@{ Feature = 'PimGroups'; Except = @() })
        $seat = Invoke-GfSeat -Skus @('SPE_F1', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_FLW') -Tenant (New-EgTenant -Governance $ev)
        $bundle = @($seat.Recs | Where-Object Tag -eq 'ENTRA_BUNDLE')
        $bundle.Count | Should -Be 1
        $bundle[0].Savings | Should -Be 0
        $bundle[0].Priority | Should -Be 282
        Assert-GfRow $seat 0
    }
    It 'Frontline governance beside a P2 that is the only Entra ID P1 source: the Step-Up review card, priced and named as held, at zero' {
        $cards = Invoke-Gf232 -Skus @('AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_FLW')
        $cards.Count | Should -Be 1
        $cards[0].Tag | Should -Be 'ENTRA_BUNDLE'
        $cards[0].Savings | Should -Be 0
        $cards[0].Confidence | Should -Be 'Review'
        $cards[0].Text | Should -Match ([regex]::Escape("+ Entra ID Governance (FLW) ($($script:gfEuro)4.10/mo) = $($script:gfEuro)13.24/mo. This is the user's only Entra ID P1 source"))
        $cards[0].Text | Should -Not -Match 'Potential savings'
    }

    It 'never books an Entra ID P2 that <StepUp> requires (<Skus>)' -ForEach @(
        @{ StepUp = 'ENTRA_ID_GOVERNANCE_P2'; Skus = @('SPE_F1', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_P2') }
        @{ StepUp = 'ENTRA_ID_GOVERNANCE_P2_FLW'; Skus = @('SPE_F1', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_P2_FLW') }
        @{ StepUp = 'ENTRA_ID_GOVERNANCE_P2'; Skus = @('AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_P2') }
        @{ StepUp = 'ENTRA_ID_GOVERNANCE_P2'; Skus = @('SPE_F1', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE', 'ENTRA_ID_GOVERNANCE_P2') }
        @{ StepUp = 'ENTRA_ID_GOVERNANCE_P2_FLW'; Skus = @('SPE_F1', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_P2_FLW', 'ENTRA_ID_GOVERNANCE_FLW') }
        # The step-up has no price: only with a priced license ahead of it does the rule itself, and not the missing price, keep the card silent.
        @{ StepUp = 'ENTRA_ID_GOVERNANCE_P2_FLW'; Skus = @('SPE_F1', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_FLW', 'ENTRA_ID_GOVERNANCE_P2_FLW') }
        @{ StepUp = 'ENTRA_ID_GOVERNANCE_P2_FLW'; Skus = @('SPE_F1', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE', 'ENTRA_ID_GOVERNANCE_P2_FLW') }) {
        (Invoke-Gf232 -Skus $Skus).Count | Should -Be 0
        $without = Invoke-Gf232 -Skus @('SPE_F1', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_FLW')
        $without[0].Savings | Should -Be 34.08d -Because 'control: the consolidation books on a seat without a step-up'
    }
    It 'beside a P2, the standard license is the one consolidated when a Frontline one is held as well (<Order>)' -ForEach @(
        @{ Order = @('ENTRA_ID_GOVERNANCE', 'ENTRA_ID_GOVERNANCE_FLW') }, @{ Order = @('ENTRA_ID_GOVERNANCE_FLW', 'ENTRA_ID_GOVERNANCE') }) {
        $cards = Invoke-Gf232 -Skus (@('SPE_F1', 'AAD_PREMIUM_P2') + $Order)
        $cards.Count | Should -Be 1
        $cards[0].Savings | Should -Be 58.08d
    }

    # The seat sweep of 2026-12-31: on a disabled room 160 books every license on the account, and 232 booked the governance license again.
    It 'on a room, 160 books the whole stack and 232 adds nothing: <Skus>' -ForEach @(
        @{ Skus = @('SPE_F1', 'ENTRA_SUITE', 'ENTRA_ID_GOVERNANCE_FLW'); Alone = 49.20d }
        @{ Skus = @('SPE_F1', 'Microsoft_Entra_Suite', 'ENTRA_ID_GOVERNANCE_P2'); Alone = 42.00d }
        @{ Skus = @('SPE_F1', 'ENTRA_SUITE_FLW', 'ENTRA_ID_GOVERNANCE'); Alone = 73.20d }
        @{ Skus = @('SPE_F1', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_FLW'); Alone = 34.08d }
        @{ Skus = @('SPE_E3', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE'); Alone = 58.08d }) {
        $room = @{ IsRoomOrEquipment = $true; MailboxType = 'RoomMailbox'; IsAccountEnabled = $false; LastSignIn = ''; DaysSinceSignIn = '' }
        $seat = Invoke-GfSeat -Skus $Skus -Set $room
        $booked = @($seat.Recs | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' -and $_.Savings -gt 0 })
        $booked.Count | Should -Be 1 -Because 'the case stands on a booked room card'
        @(Get-GfStamp $booked[0]) | Should -Contain $Skus[-1]
        @($seat.Recs | Where-Object { $_.Tag -in 'ENTRA_SUITE_OVERLAP', 'ENTRA_BUNDLE' }).Count | Should -Be 0
        [math]::Round([decimal]($seat.Recs | Measure-Object -Property Savings -Sum).Sum, 2) | Should -BeLessOrEqual ([decimal]$seat.Ctx.AnnualCost)
        Assert-GfRow $seat $booked[0].Savings
        (Invoke-Gf232 -Skus $Skus)[0].Savings | Should -Be $Alone -Because 'control: without the room card the same licenses book'
    }
    It 'beside <Suite>, a room card at <Savings> naming <Named> leaves 232 with <Left>' -ForEach @(
        @{ Suite = 'ENTRA_SUITE'; Savings = 283.08; Named = @('SPE_F1', 'ENTRA_ID_GOVERNANCE_FLW'); Left = @('ENTRA_ID_GOVERNANCE') }
        @{ Suite = 'ENTRA_SUITE'; Savings = 283.08; Named = @('SPE_F1', 'ENTRA_ID_GOVERNANCE'); Left = @('ENTRA_ID_GOVERNANCE_FLW') }
        @{ Suite = 'ENTRA_SUITE'; Savings = 27.60; Named = @('SPE_F1'); Left = @('ENTRA_ID_GOVERNANCE', 'ENTRA_ID_GOVERNANCE_FLW') }
        @{ Suite = 'ENTRA_SUITE'; Savings = 0; Named = @('ENTRA_ID_GOVERNANCE', 'ENTRA_ID_GOVERNANCE_FLW'); Left = @('ENTRA_ID_GOVERNANCE', 'ENTRA_ID_GOVERNANCE_FLW') }) {
        $cards = Invoke-Gf232 -Skus @('SPE_F1', $Suite, 'ENTRA_ID_GOVERNANCE', 'ENTRA_ID_GOVERNANCE_FLW') -Prior (New-GfRoomPrior -Savings $Savings -Named $Named)
        @($cards | ForEach-Object { Get-GfStamp $_ }) | Should -Be $Left
        @($cards | Where-Object { $_.Savings -le 0 }).Count | Should -Be 0
    }
    It 'beside Entra ID P2, a room card at <Savings> naming <Named> leaves <Count> consolidation card(s)' -ForEach @(
        @{ Savings = 109.68; Named = @('AAD_PREMIUM_P2'); Count = 0 }
        @{ Savings = 49.20; Named = @('ENTRA_ID_GOVERNANCE_FLW'); Count = 0 }
        @{ Savings = 27.60; Named = @('SPE_F1'); Count = 1 }
        @{ Savings = 0; Named = @('AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_FLW'); Count = 1 }) {
        $cards = Invoke-Gf232 -Skus @('SPE_F1', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_FLW') -Prior (New-GfRoomPrior -Savings $Savings -Named $Named)
        $cards.Count | Should -Be $Count
        if ($Count -eq 1) { $cards[0].Tag | Should -Be 'ENTRA_BUNDLE'; $cards[0].Savings | Should -Be 34.08d }
    }

    It 'the Frontline Entra Suite keeps the licence ruling: P2 beside it goes to P1 through 200, no card removes it, and no suite is offered (<Base>)' -ForEach @(@{ Base = @() }, @{ Base = @('SPE_F1') }) {
        $plain = Invoke-GfSeat -Skus ($Base + @('ENTRA_SUITE_FLW', 'AAD_PREMIUM_P2'))
        @($plain.Recs | Where-Object { $_.Tag -in 'DUPLICATE', 'DUPLICATE_REVIEW', 'ENTRA_BUNDLE', 'ENTRA_SUITE_OVERLAP' }).Count | Should -Be 0
        Assert-GfRow $plain 32.76d
        $with = Invoke-GfSeat -Skus ($Base + @('ENTRA_SUITE_FLW', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE'))
        @($with.Recs | Where-Object Tag -eq 'ENTRA_BUNDLE').Count | Should -Be 0 -Because 'the account already holds a suite'
        (Get-GfClaims $with.Recs 'AAD_PREMIUM_P2').Tag | Should -Be @('ENTRA_P2_DOWNGRADE')
        (Get-GfClaims $with.Recs 'ENTRA_ID_GOVERNANCE').Tag | Should -Be @('ENTRA_SUITE_OVERLAP')
        Assert-GfRow $with 105.96d
    }

    It 'only the long spelling of the same product borrows a price: <Gov> without its own price books <Amount>' -ForEach @(
        @{ Gov = 'Microsoft_Entra_ID_Governance'; Amount = 73.20d }, @{ Gov = 'ENTRA_ID_GOVERNANCE_FLW'; Amount = 0d }, @{ Gov = 'ENTRA_ID_GOVERNANCE_P2'; Amount = 0d }) {
        $prices = $script:egSkuData.MonthlyPrices
        $kept = $prices[$Gov]
        $kept | Should -BeGreaterThan 0
        try {
            $prices[$Gov] = [decimal]0
            $cards = Invoke-Gf232 -Skus @('SPE_F1', 'ENTRA_SUITE_FLW', $Gov)
        } finally { $prices[$Gov] = $kept }
        $cards.Count | Should -Be 1
        $cards[0].Savings | Should -Be $Amount
    }
    It 'beside a P2 the same rule holds: <Gov> without its own price gives <Cards> card(s)' -ForEach @(
        @{ Gov = 'Microsoft_Entra_ID_Governance'; Cards = 1 }, @{ Gov = 'ENTRA_ID_GOVERNANCE_FLW'; Cards = 0 }) {
        $prices = $script:egSkuData.MonthlyPrices
        $kept = $prices[$Gov]
        $kept | Should -BeGreaterThan 0
        try {
            $prices[$Gov] = [decimal]0
            $found = Invoke-Gf232 -Skus @('SPE_F1', 'AAD_PREMIUM_P2', $Gov)
        } finally { $prices[$Gov] = $kept }
        $found.Count | Should -Be $Cards
        if ($Cards -eq 1) { $found[0].Savings | Should -Be 58.08d }
        (Invoke-Gf232 -Skus @('SPE_F1', 'AAD_PREMIUM_P2', $Gov)).Count | Should -Be 1 -Because 'control: with its price back the consolidation is shown'
    }
    It 'an account without an effective license set is read from its held licenses: <_>' -ForEach @('ENTRA_SUITE', 'Microsoft_Entra_Suite', 'ENTRA_SUITE_FLW') {
        $ctx = New-EgCtx -Skus @('SPE_F1', $_, 'ENTRA_ID_GOVERNANCE_FLW') -Set @{ EffectiveSkuSet = $null }
        $ctx.EffectiveSkuSet | Should -BeNullOrEmpty
        $cards = @(& (Get-EgDefinition 'ENTRA_SUITE_OVERLAP').Evaluate $ctx @{} (New-EgTenant -NoKey) | Where-Object { $_ })
        $cards.Count | Should -Be 1
        $cards[0].Tag | Should -Be 'ENTRA_SUITE_OVERLAP'
        $cards[0].Savings | Should -Be 49.20d
    }
    It 'a spelling the catalogue maps to <Canonical> is read as that product and claimed as held' -ForEach @(
        @{ Canonical = 'ENTRA_ID_GOVERNANCE_FLW'; Skus = @('SPE_F1', 'ENTRA_SUITE', 'ZZ_VARIANT'); Tag = 'ENTRA_SUITE_OVERLAP'; Amount = 24.00d; Stamp = @('ZZ_VARIANT') }
        @{ Canonical = 'ENTRA_SUITE_FLW'; Skus = @('SPE_F1', 'ZZ_VARIANT', 'ENTRA_ID_GOVERNANCE'); Tag = 'ENTRA_SUITE_OVERLAP'; Amount = 73.20d; Stamp = @('ENTRA_ID_GOVERNANCE') }
        @{ Canonical = 'ENTRA_ID_GOVERNANCE_P2'; Skus = @('SPE_F1', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE', 'ZZ_VARIANT'); Tag = 'ENTRA_BUNDLE'; Amount = $null; Stamp = @() }) {
        $data = $script:egSkuData
        try {
            $data.PlanCapabilityAliases['ZZ_VARIANT'] = $Canonical
            $data.MonthlyPrices['ZZ_VARIANT'] = [decimal]2.00
            $cards = Invoke-Gf232 -Skus $Skus
        } finally {
            $data.PlanCapabilityAliases.Remove('ZZ_VARIANT')
            $data.MonthlyPrices.Remove('ZZ_VARIANT')
        }
        if ($null -eq $Amount) { $cards.Count | Should -Be 0 -Because 'a step-up spelling keeps its Entra ID P2' }
        else {
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -Be $Tag
            $cards[0].Savings | Should -Be $Amount
            @(Get-GfStamp $cards[0]) | Should -Be $Stamp
        }
    }
}

Describe 'Lane C boundaries -- the Azure sentence lives in one place, and nothing calls Azure Resource Manager' {
    It 'the Azure sentence is written once in production code (Helpers), and no scenario writes it' {
        $hits = @(Get-ChildItem -Path (Join-Path $script:egRoot 'modules'), (Join-Path $script:egRoot 'scenarios') -Filter '*.ps*1' -Recurse | Where-Object { (Get-Content -Raw -LiteralPath $_.FullName).Contains($script:egAzure) })
        @($hits.Name) | Should -Be @('Helpers.psm1')
    }
    It 'no production file calls Azure Resource Manager or asks for an Azure token' {
        $files = @(Get-ChildItem -Path (Join-Path $script:egRoot 'modules'), (Join-Path $script:egRoot 'scenarios'), (Join-Path $script:egRoot 'tools'), (Join-Path $script:egRoot 'App registration') -Include '*.ps1', '*.psm1' -Recurse)
        $files.Count | Should -BeGreaterThan 100 -Because 'non-vacuity'
        foreach ($file in $files) {
            (Get-Content -Raw -LiteralPath $file.FullName) | Should -Not -Match 'management\.azure\.com|Get-AzAccessToken|Connect-AzAccount|https://management\.core' -Because $file.Name
        }
    }
}

Describe 'tools/Invoke-GovernanceProbe.ps1 -- the owner-run probe' {
    BeforeAll {
        # Runs in this process with its six injected seams, so nothing leaves the machine. The seams run under the probe's strict mode and `$script:` there
        # would be the PROBE's scope: their fixtures are GLOBAL variables with a unique prefix, removed in AfterAll.
        $script:gpPath = Join-Path $PSScriptRoot '..\tools\Invoke-GovernanceProbe.ps1'
        $script:gpErrors = $null; $script:gpTokens = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($script:gpPath, [ref]$script:gpTokens, [ref]$script:gpErrors)
        $script:gpBytes = [System.IO.File]::ReadAllBytes($script:gpPath)
        $script:gpText = [System.IO.File]::ReadAllText($script:gpPath)
        $script:gpG1 = 'aaaaaaaa-0000-0000-0000-000000000001'; $script:gpG2 = 'aaaaaaaa-0000-0000-0000-000000000002'; $script:gpG3 = 'aaaaaaaa-0000-0000-0000-000000000003'
        $script:gpU1 = 'bbbbbbbb-0000-0000-0000-000000000001'
        $script:gpSeams = @{
            Connect    = { param($Params) $global:LoaGpSteps.Add('connect'); Write-Host 'ZZCANARY connect noise alice@contoso.com'; if ($global:LoaGpThrowAt -eq 'connect') { throw 'ZZCANARY-connect alice@contoso.com' } }
            Versions   = { $global:LoaGpSteps.Add('versions'); @{ PowerShell = '7.5.4'; GraphAuthentication = '2.36.1' } }
            Context    = { $global:LoaGpSteps.Add('context'); @{ AuthType = 'AppOnly'; Scopes = $global:LoaGpScopes } }
            Request    = {
                param($Uri)
                $global:LoaGpCalls.Add([string]$Uri)
                foreach ($route in $global:LoaGpRoutes) {
                    if ([string]$Uri -match $route.Pattern) {
                        $response = $route.Response
                        if ($response -is [System.Management.Automation.ErrorRecord]) { throw $response }
                        return $response
                    }
                }
                return @{ value = @() }
            }
            Disconnect = { $global:LoaGpSteps.Add('disconnect') }
            Clock      = { $global:LoaGpClock += 2.0; $global:LoaGpClock }
        }
        function script:New-GpError {
            # No readable JSON is inconclusive, even when both lists fail.
            param([int]$Status = 403, [switch]$NoBody, [switch]$Unsupported)
            $exception = [System.Exception]::new('ZZCANARY message alice@contoso.com')
            Add-Member -InputObject $exception -NotePropertyName Response -NotePropertyValue ([pscustomobject]@{ StatusCode = $Status })
            $record = [System.Management.Automation.ErrorRecord]::new($exception, 'GpTest', [System.Management.Automation.ErrorCategory]::NotSpecified, $null)
            if ($NoBody) { return $record }
            if ($Unsupported) {
                $record.ErrorDetails = [System.Management.Automation.ErrorDetails]::new('{"error":{"code":"ResourceTypeNotSupported"}}')
                return $record
            }
            $record.ErrorDetails = [System.Management.Automation.ErrorDetails]::new('{"error":{"code":"Forbidden","message":"Missing PrivilegedEligibilitySchedule.Read.AzureADGroup ZZCANARY","innerError":{"request-id":"ZZCANARY"}}}')
            $record
        }
        function script:Add-GpRoute { param([string]$Pattern, $Response) $global:LoaGpRoutes.Add(@{ Pattern = $Pattern; Response = $Response }) }
        function script:Reset-Gp {
            $global:LoaGpSteps = [System.Collections.Generic.List[string]]::new()
            $global:LoaGpCalls = [System.Collections.Generic.List[string]]::new()
            $global:LoaGpRoutes = [System.Collections.Generic.List[object]]::new()
            $global:LoaGpScopes = @('PrivilegedEligibilitySchedule.Read.AzureADGroup', 'Group.Read.All')
            $global:LoaGpThrowAt = ''
            $global:LoaGpClock = 0.0
        }
        function script:Invoke-Gp {
            param([hashtable]$Arguments = @{})
            $global:LASTEXITCODE = $null
            $seams = $script:gpSeams
            $streams = @(& $script:gpPath @Arguments @seams *>&1)
            @{ Lines = @($streams | ForEach-Object { [string]$_ }); ExitCode = $global:LASTEXITCODE }
        }
        function script:Find-GpLine { param($Lines, [string]$Start) $found = @($Lines | Where-Object { $_.StartsWith('Governance probe: ' + $Start) }); if ($found.Count -ne 1) { throw "expected one line '$Start', found $($found.Count)" }; $found[0] }
        function script:Add-GpTenant {
            # Two candidate groups and one dynamic group; G1 has one eligible user and one time-bound assignment; the principal's own list shows G1 only.
            Add-GpRoute '^v1\.0/groups\?' @{ value = @(@{ id = $script:gpG1; securityEnabled = $true; groupTypes = @(); displayName = 'ZZCANARY-g1' }, @{ id = $script:gpG2; securityEnabled = $false; groupTypes = @('Unified') }, @{ id = $script:gpG3; securityEnabled = $true; groupTypes = @('DynamicMembership') }) }
            Add-GpRoute "eligibilityScheduleInstances\?\`$filter=groupId eq '$($script:gpG1)'&" @{ value = @(@{ principal = @{ '@odata.type' = '#microsoft.graph.user' } }) }
            Add-GpRoute "eligibilityScheduleInstances\?\`$filter=groupId eq '$($script:gpG1)'$" @{ value = @(@{ accessId = 'member'; memberType = 'direct'; principalId = $script:gpU1 }) }
            Add-GpRoute "assignmentScheduleInstances\?\`$filter=groupId eq '$($script:gpG1)'$" @{ value = @(@{ accessId = 'owner'; memberType = 'direct'; assignmentType = 'assigned'; endDateTime = '2027-01-01T00:00:00Z'; principalId = $script:gpU1 }) }
            Add-GpRoute 'ScheduleInstances\?\$filter=principalId' @{ value = @(@{ groupId = $script:gpG1 }) }
        }
    }
    BeforeEach { Reset-Gp }
    AfterAll {
        foreach ($name in 'LoaGpSteps', 'LoaGpCalls', 'LoaGpRoutes', 'LoaGpScopes', 'LoaGpThrowAt', 'LoaGpClock') { Remove-Variable -Name $name -Scope Global -ErrorAction SilentlyContinue }
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\EntraCollection.psm1" -Force -DisableNameChecking
    }

    It 'parses with zero errors, is ASCII with CRLF line endings, requires PowerShell 7, and makes GET reads only (no ARM, no request-context change)' {
        $script:gpTokens.Count | Should -BeGreaterThan 1000
        @($script:gpErrors).Count | Should -Be 0
        $script:gpText | Should -Match '^#Requires -Version 7\.0'
        @($script:gpBytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0
        @($script:gpBytes | Where-Object { $_ -eq 13 }).Count | Should -Be @($script:gpBytes | Where-Object { $_ -eq 10 }).Count
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($script:gpText, [ref]$null, [ref]$null)
        $commands = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() })
        $commands | Should -Contain 'Invoke-GraphWithRetry' -Because 'non-vacuity: the default request seam is found'
        $commands | Should -Not -Contain 'Set-MgRequestContext'
        $commands | Should -Not -Contain 'Invoke-MgGraphRequest'
        $script:gpText | Should -Not -Match 'management\.azure\.com|-Method\s+(POST|PATCH|PUT|DELETE)'
    }
    It 'reports hidden membership consent without gating the governance probe' {
        foreach ($consent in 'no','yes') {
            Reset-Gp
            Add-GpTenant
            if ($consent -eq 'yes') { $global:LoaGpScopes += 'Member.Read.Hidden' }
            $run = Invoke-Gp
            Find-GpLine $run.Lines 'connected;' | Should -Match "Member.Read.Hidden $consent"
            Find-GpLine $run.Lines 'v1.0 groups:' | Should -Match 'groups 3, candidates for PIM for Groups 2, dynamic 1'
            $run.ExitCode | Should -BeNullOrEmpty
            $run.Lines[-1] | Should -BeExactly 'Governance probe: finished.'
        }
    }
    It 'reads every candidate group by id, counts what it found, and shows discovery complete when every principal''s own list is covered' {
        Add-GpTenant
        $run = Invoke-Gp
        $run.ExitCode | Should -BeNullOrEmpty
        $run.Lines[-1] | Should -BeExactly 'Governance probe: finished.'
        Find-GpLine $run.Lines 'v1.0 groups:' | Should -Match 'groups 3, candidates for PIM for Groups 2, dynamic 1'
        @($global:LoaGpCalls | Where-Object { $_ -like "*groupId eq '$($script:gpG3)'*" }).Count | Should -Be 0
        @($global:LoaGpCalls | Where-Object { $_ -like "*eligibilityScheduleInstances*groupId eq '$($script:gpG2)'" }).Count | Should -Be 1
        Find-GpLine $run.Lines 'PIM for Groups by group id' | Should -Match 'every candidate group read\): 2 group\(s\) in 2\.0 s'
        Find-GpLine $run.Lines 'eligibility instances:' | Should -Match "groups with an eligible assignment 1; by accessId: 'member' 1"
        Find-GpLine $run.Lines 'assignment instances:' | Should -Match 'time-bound 1, permanent 0'
        Find-GpLine $run.Lines 'cross-check' | Should -Match 'groups found both ways 1; groups in a principal''s own list that the group-by-group read did not find: 0 candidate, 0 not in the candidate set; groups found only by the group-by-group read 0; discovery complete for the sample'
        Find-GpLine $run.Lines 'eligibility instances with expand=principal' | Should -Match "'#microsoft.graph.user' 1"
        $global:LoaGpSteps[-1] | Should -Be 'disconnect'
    }
    It 'says discovery is NOT complete when a principal''s own list shows a group the group-by-group read missed' {
        Add-GpRoute 'ScheduleInstances\?\$filter=principalId' @{ value = @(@{ groupId = $script:gpG1 }, @{ groupId = 'aaaaaaaa-0000-0000-0000-0000000000ff' }) }
        Add-GpTenant
        $run = Invoke-Gp
        Find-GpLine $run.Lines 'cross-check' | Should -Match '0 candidate, 1 not in the candidate set.*discovery NOT shown complete'
    }
    It 'a principal''s time-bound assignment in another candidate group is found by the group-by-group read too, so the two sides compare the same lists' {
        Add-GpRoute "assignmentScheduleInstances\?\`$filter=groupId eq '$($script:gpG2)'$" @{ value = @(@{ accessId = 'member'; memberType = 'direct'; assignmentType = 'assigned'; endDateTime = '2027-02-01T00:00:00Z'; principalId = $script:gpU1 }) }
        Add-GpRoute 'ScheduleInstances\?\$filter=principalId' @{ value = @(@{ groupId = $script:gpG1 }, @{ groupId = $script:gpG2 }) }
        Add-GpTenant
        $run = Invoke-Gp
        Find-GpLine $run.Lines 'assignment instances:' | Should -Match 'distinct principals in either list 1\.$'
        Find-GpLine $run.Lines 'cross-check' | Should -Match 'groups found both ways 2; groups in a principal''s own list that the group-by-group read did not find: 0 candidate, 0 not in the candidate set; groups found only by the group-by-group read 0; discovery complete for the sample'
    }
    It 'a permanent membership the principalId filter never returns is left out on both sides (probe run 2: 43 found only by the group read)' {
        Add-GpRoute "assignmentScheduleInstances\?\`$filter=groupId eq '$($script:gpG2)'$" @{ value = @(@{ accessId = 'member'; memberType = 'direct'; assignmentType = 'assigned'; principalId = $script:gpU1 }) }
        Add-GpRoute 'eligibilityScheduleInstances\?\$filter=principalId' @{ value = @(@{ groupId = $script:gpG1 }) }
        Add-GpRoute 'assignmentScheduleInstances\?\$filter=principalId' @{ value = @(@{ groupId = $script:gpG1; endDateTime = '2027-01-01T00:00:00Z' }) }
        Add-GpTenant
        $run = Invoke-Gp
        Find-GpLine $run.Lines 'assignment instances:' | Should -Match 'time-bound 1, permanent 1'
        Find-GpLine $run.Lines 'cross-check' | Should -Match 'groups found both ways 1; groups in a principal''s own list that the group-by-group read did not find: 0 candidate, 0 not in the candidate set; groups found only by the group-by-group read 0; discovery complete for the sample'
        # The principal's side: a permanent assignment in its own list is ordinary membership too, never a group the group read missed.
        Reset-Gp
        Add-GpRoute 'eligibilityScheduleInstances\?\$filter=principalId' @{ value = @(@{ groupId = $script:gpG1 }) }
        Add-GpRoute 'assignmentScheduleInstances\?\$filter=principalId' @{ value = @(@{ groupId = $script:gpG1; endDateTime = '2027-01-01T00:00:00Z' }, @{ groupId = $script:gpG2 }) }
        Add-GpTenant
        $run = Invoke-Gp
        Find-GpLine $run.Lines 'cross-check' | Should -Match 'groups found both ways 1; groups in a principal''s own list that the group-by-group read did not find: 0 candidate, 0 not in the candidate set; .*discovery complete for the sample'
    }
    It 'B1 isolates the response body and redacts diagnostics for <_>' -ForEach @('BadRequest','Request_UnsupportedQuery','ResourceTypeNotSupported') {
        $expected = $_
        $nl = if ($expected -eq 'BadRequest') { "`n" } else { "`r`n" }
        $sample = @('X-Diagnostic: {"trace":"ZZCANARYheader"}','X-Other: {"error":{"code":"Wrong"}}','',
            ('{"error":{"code":"' + $expected + '","message":"échec { } ZZCANARYbody","ZZCANARYkey":1,"innerError":{"ZZCANARYinner":1}}}')) -join $nl
        $record = New-GpError -Status 400
        $record.ErrorDetails = [System.Management.Automation.ErrorDetails]::new($sample)
        Add-GpRoute 'eligibilityScheduleInstances' $record
        Add-GpTenant
        $output = (Invoke-Gp).Lines
        (Find-GpLine $output 'eligibility instances:') | Should -Match "error code '?$expected"
        [bool](($output -join ' ') -match 'ZZCANARY') | Should -BeFalse
    }
    It 'B2 probe keeps discovery incomplete for paired HTTP <_> unsupported codes' -ForEach @(403, 500) {
        $group = @{ id = $script:gpG1; securityEnabled = $true; mailEnabled = $true; groupTypes = @() }
        Add-GpRoute '^v1\.0/groups\?' @{ value = @($group) }
        Add-GpRoute 'eligibilityScheduleInstances' (New-GpError -Status $_ -Unsupported)
        Add-GpRoute 'assignmentScheduleInstances' (New-GpError -Status $_ -Unsupported)
        $run = Invoke-Gp
        Find-GpLine $run.Lines 'candidate groups counted as not PIM-capable' | Should -Match ' 0; other PIM reads not complete 2\.$'
        Find-GpLine $run.Lines 'cross-check' | Should -Match 'discovery NOT shown complete'
    }
    It 'B2 probe rejects <_> as proof of unsupported membership' -ForEach @('no code','empty first','empty second','later page','other type','malformed page','embedded') {
        $group = @{ id = $script:gpG1; securityEnabled = $true; mailEnabled = ($_ -ne 'other type'); groupTypes = @() }
        Add-GpRoute '^v1\.0/groups\?' @{ value = @($group) }
        $first = $second = New-GpError -Status 400 -Unsupported
        switch ($_) {
            'no code' { $first = $second = New-GpError -Status 400 -NoBody }
            'empty first' { $first = @{ value = @() } }
            'empty second' { $second = @{ value = @() } }
            'malformed page' { $first = @{ value = $null }; $second = @{ value = @() } }
            'embedded' { $first.ErrorDetails = [System.Management.Automation.ErrorDetails]::new('example {"error":{"code":"ResourceTypeNotSupported"}} in a diagnostic') }
            'later page' {
                Add-GpRoute 'ZZCANARYcontinuation' $first
                $first = @{ value = @(); '@odata.nextLink' = 'ZZCANARYcontinuation' }
            }
        }
        Add-GpRoute 'eligibilityScheduleInstances' $first
        Add-GpRoute 'assignmentScheduleInstances' $second
        $run = Invoke-Gp
        Find-GpLine $run.Lines 'candidate groups counted as not PIM-capable' | Should -Match ' 0; other PIM reads not complete [12]'
        [bool](($run.Lines -join ' ') -match 'ZZCANARY') | Should -BeFalse
    }
    It 'a mail-enabled security group whose PIM lists both explicitly refuse the resource is counted as not PIM-capable and leaves the verdict complete; a 400 from a plain security group does not' {
        $g4 = 'aaaaaaaa-0000-0000-0000-000000000004'
        Add-GpRoute '^v1\.0/groups\?' @{ value = @(@{ id = $script:gpG1; securityEnabled = $true; groupTypes = @() }, @{ id = $g4; securityEnabled = $true; mailEnabled = $true; groupTypes = @() }) }
        Add-GpRoute "ScheduleInstances\?\`$filter=groupId eq '$g4'$" (New-GpError -Status 400 -Unsupported)
        Add-GpTenant
        $run = Invoke-Gp
        Find-GpLine $run.Lines 'candidate group whose PIM reads did not complete' | Should -Match '^Governance probe: candidate group whose PIM reads did not complete \(1 of 1\): security yes, mail-enabled yes, Microsoft 365 no, .*; counted as: not PIM-capable \(Graph refuses its PIM lists with 400\)\.$'
        Find-GpLine $run.Lines 'candidate groups counted as not PIM-capable' | Should -BeExactly 'Governance probe: candidate groups counted as not PIM-capable (mail-enabled security groups whose PIM lists Graph refused with 400) 1; other PIM reads not complete 0.'
        Find-GpLine $run.Lines 'cross-check' | Should -Match 'discovery complete for the sample'
        # Control: the same 400 from a security group that is not mail-enabled leaves discovery NOT complete.
        Reset-Gp
        Add-GpRoute '^v1\.0/groups\?' @{ value = @(@{ id = $script:gpG1; securityEnabled = $true; groupTypes = @() }, @{ id = $g4; securityEnabled = $true; mailEnabled = $false; groupTypes = @() }) }
        Add-GpRoute "ScheduleInstances\?\`$filter=groupId eq '$g4'$" (New-GpError -Status 400 -Unsupported)
        Add-GpTenant
        $run = Invoke-Gp
        Find-GpLine $run.Lines 'candidate group whose PIM reads did not complete' | Should -Match 'counted as: discovery not complete\.$'
        Find-GpLine $run.Lines 'candidate groups counted as not PIM-capable' | Should -Match ' 0; other PIM reads not complete 2\.$'
        Find-GpLine $run.Lines 'cross-check' | Should -Match 'discovery NOT shown complete'
        # A different 400 code is not an explicit refusal: it leaves discovery NOT complete.
        Reset-Gp
        Add-GpRoute '^v1\.0/groups\?' @{ value = @(@{ id = $script:gpG1; securityEnabled = $true; groupTypes = @() }, @{ id = $g4; securityEnabled = $true; mailEnabled = $true; groupTypes = @() }) }
        Add-GpRoute "ScheduleInstances\?\`$filter=groupId eq '$g4'$" (New-GpError -Status 400)
        Add-GpTenant
        $run = Invoke-Gp
        Find-GpLine $run.Lines 'candidate group whose PIM reads did not complete' | Should -Match 'counted as: discovery not complete\.$'
        Find-GpLine $run.Lines 'cross-check' | Should -Match 'discovery NOT shown complete'
        # A mail-enabled security group whose other list answers with items is readable through PIM: its refused list is a gap.
        Reset-Gp
        Add-GpRoute '^v1\.0/groups\?' @{ value = @(@{ id = $script:gpG1; securityEnabled = $true; groupTypes = @() }, @{ id = $g4; securityEnabled = $true; mailEnabled = $true; groupTypes = @() }) }
        Add-GpRoute "eligibilityScheduleInstances\?\`$filter=groupId eq '$g4'$" (New-GpError -Status 400 -Unsupported)
        Add-GpRoute "assignmentScheduleInstances\?\`$filter=groupId eq '$g4'$" @{ value = @(@{ accessId = 'member'; memberType = 'direct'; assignmentType = 'assigned'; principalId = $script:gpU1 }) }
        Add-GpTenant
        $run = Invoke-Gp
        Find-GpLine $run.Lines 'candidate group whose PIM reads did not complete' | Should -Match 'counted as: discovery not complete\.$'
        Find-GpLine $run.Lines 'candidate groups counted as not PIM-capable' | Should -Match ' 0; other PIM reads not complete 1\.$'
        Find-GpLine $run.Lines 'cross-check' | Should -Match 'discovery NOT shown complete'
    }
    It 'a group''s assignment list that could not be read is reported NOT complete, although the cross-check finds no gap' {
        Add-GpRoute "assignmentScheduleInstances\?\`$filter=groupId eq '$($script:gpG2)'$" (New-GpError -Status 502)
        Add-GpTenant
        $run = Invoke-Gp
        Find-GpLine $run.Lines 'cross-check' | Should -Match 'groups found both ways 1; groups in a principal''s own list that the group-by-group read did not find: 0 candidate, 0 not in the candidate set.*discovery NOT shown complete'
    }
    It 'names every role on the token by its permission name, counts mail-enabled and restricted candidates, and describes a failed group by its shape only' {
        $global:LoaGpScopes = @('Group.Read.All', ' PrivilegedEligibilitySchedule.Read.AzureADGroup', 'ZZCANARY alice@contoso.com', 'aaaaaaaa-0000-0000-0000-000000000009')
        Add-GpRoute '^v1\.0/groups\?' @{ value = @(
                @{ id = $script:gpG1; securityEnabled = $true; mailEnabled = $true; groupTypes = @(); isManagementRestricted = $false; displayName = 'ZZCANARY-g1' },
                @{ id = $script:gpG2; securityEnabled = $false; mailEnabled = $true; groupTypes = @('Unified'); isManagementRestricted = $true },
                @{ id = $script:gpG3; securityEnabled = $true; mailEnabled = $true; groupTypes = @('Unified') }) }
        Add-GpRoute "eligibilityScheduleInstances\?\`$filter=groupId eq '$($script:gpG1)'$" (New-GpError -Status 400 -NoBody)
        $run = Invoke-Gp
        Find-GpLine $run.Lines 'roles on the token:' | Should -BeExactly 'Governance probe: roles on the token: Group.Read.All, PrivilegedEligibilitySchedule.Read.AzureADGroup; not shaped like a permission name 2.'
        Find-GpLine $run.Lines 'v1.0 groups:' | Should -Match 'candidates for PIM for Groups 3,.*of the candidates mail-enabled 3 \(of which mail-enabled security groups, not Microsoft 365, 1\), in a restricted management administrative unit 1\.$'
        $failed = Find-GpLine $run.Lines 'candidate group whose PIM reads did not complete'
        $failed | Should -Match '^Governance probe: candidate group whose PIM reads did not complete \(1 of 1\): security yes, mail-enabled yes, Microsoft 365 no, role-assignable not set, management-restricted no; eligibility: NOT complete, failed at page 1 .*status 400, exception Exception, no JSON found in the body.*; assignments: read complete: 1 page\(s\), 0 item\(s\); counted as: discovery not complete\.$'
        ($run.Lines -join "`n") | Should -Not -Match 'ZZCANARY|alice|contoso|aaaaaaaa|bbbbbbbb|https?://'
    }
    It 'a run limited by -MaxGroups is reported NOT complete' {
        Add-GpTenant
        $run = Invoke-Gp -Arguments @{ MaxGroups = 1 }
        Find-GpLine $run.Lines 'PIM for Groups by group id' | Should -Match 'LIMITED by -MaxGroups to 1 of 2 candidate groups, so discovery is NOT complete'
        Find-GpLine $run.Lines 'cross-check' | Should -Match 'discovery NOT shown complete'
    }
    It 'a refused read prints its status and shape, never zero items, and the output carries no name, id, link or message' {
        Add-GpRoute '^v1\.0/groups\?' @{ value = @(@{ id = $script:gpG1; securityEnabled = $true; groupTypes = @() }) }
        Add-GpRoute 'eligibilityScheduleInstances' (New-GpError -Status 403)
        Add-GpRoute 'accessReviews/definitions' (New-GpError -Status 403)
        $run = Invoke-Gp
        Find-GpLine $run.Lines 'eligibility instances:' | Should -Match "outcomes: refused 1; first read not complete: NOT complete, refused at page 1 after 0 page\(s\) and 0 item\(s\): status 403, exception Exception, error code 'Forbidden'.*names a governance scope: yes"
        Find-GpLine $run.Lines 'access review definitions:' | Should -Match 'NOT complete, refused'
        ($run.Lines -join "`n") | Should -Not -Match 'ZZCANARY|alice|contoso|aaaaaaaa|bbbbbbbb|https?://'
    }
    It 'a step outside the reads that throws ends with exit code 1, names the step and the exception type only, and still disconnects' {
        $global:LoaGpThrowAt = 'connect'
        $run = Invoke-Gp
        $run.ExitCode | Should -Be 1
        ($run.Lines -join "`n") | Should -Match 'Governance probe stopped at the connect step \(RuntimeException\)'
        ($run.Lines -join "`n") | Should -Not -Match 'ZZCANARY|alice'
        $global:LoaGpSteps[-1] | Should -Be 'disconnect'
    }
}
