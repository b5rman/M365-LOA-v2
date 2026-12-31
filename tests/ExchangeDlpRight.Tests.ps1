using module ..\modules\Classes.psm1

# Audit finding 37: a licence change that removes an account's only Exchange data loss prevention right is
# not booked. Policy shapes follow the redacted Get-DlpCompliancePolicy capture (property names and types);
# every name and identifier here is synthetic.

BeforeDiscovery {
    $script:dlpVerifySentence = 'Verify the remaining Exchange DLP licence before downgrading.'
}

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\TargetLicense.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force -DisableNameChecking
    $script:sku = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue 6>$null
    $script:all = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:s120 = $script:all | Where-Object Tag -eq 'EXO_RIGHTSIZE'
    $script:s130 = $script:all | Where-Object Tag -eq 'LEGACY_SERVICE'
    $script:s275 = $script:all | Where-Object Tag -eq 'EXO_SHELFWARE'
    $script:actions = Import-RemediationActions -Path (Join-Path $PSScriptRoot '..\remediation\RemediationActions.json')
    $script:upn = 'dlp@test.invalid'
    $script:groupA = 'aaaaaaaa-0000-4000-8000-000000000001'
    $script:groupB = 'bbbbbbbb-0000-4000-8000-000000000002'
    $script:verify = 'Verify the remaining Exchange DLP licence before downgrading.'
    $script:sCovered = 'An Exchange data loss prevention policy covers this mailbox.'
    $script:sDenied = 'The audit could not verify Exchange data loss prevention coverage because access to the policy read was denied.'
    $script:sSkipped = 'Exchange data loss prevention coverage was not checked in this run.'
    $script:sSimulation = 'An Exchange data loss prevention policy in simulation mode may apply to this mailbox.'
    $script:sUnresolved = 'The audit could not determine whether an Exchange data loss prevention policy covers this mailbox.'

    function script:New-DlpAllEntry {
        $o = [pscustomobject]@{ DisplayName = 'All'; Name = 'All' }
        $o | Add-Member -MemberType ScriptMethod -Name ToString -Value { 'All' } -Force
        $o
    }
    function script:New-DlpGroupEntry([string]$Id, [string]$TypeDetails = 'MailUniversalDistributionGroup') {
        [ordered]@{ PrimarySmtpAddress = 'group@test.invalid'; Id = $Id; ExchangeObjectId = $Id; ExternalDirectoryObjectId = $Id
            DisplayName = 'Synthetic group'; RecipientType = $TypeDetails; RecipientTypeDetails = $TypeDetails; AdministrativeUnits = @() } | ConvertTo-Json -Compress
    }
    function script:New-DlpPolicy {
        param(
            [string]$Mode = 'Enable', $Enabled = $true, $Exchange = $null, $MemberOf = @(), $MemberOfException = @(),
            $Sender = @(), $SenderException = @(), $Adaptive = @(), $AdaptiveException = @(), [string[]]$Omit = @(), [hashtable]$Replace = @{}
        )
        if ($null -eq $Exchange) { $Exchange = @(script:New-DlpAllEntry) }
        $h = [ordered]@{
            Name = 'Synthetic policy'; Mode = $Mode; Enabled = $Enabled; Priority = 0
            Workload = 'Exchange, SharePoint, OneDriveForBusiness'
            ExchangeLocation = [System.Collections.ArrayList]@($Exchange)
            ExchangeSender = [System.Collections.ArrayList]@($Sender)
            ExchangeSenderException = [System.Collections.ArrayList]@($SenderException)
            ExchangeSenderMemberOf = [System.Collections.ArrayList]@($MemberOf)
            ExchangeSenderMemberOfException = [System.Collections.ArrayList]@($MemberOfException)
            ExchangeAdaptiveScopes = [System.Collections.ArrayList]@($Adaptive)
            ExchangeAdaptiveScopesException = [System.Collections.ArrayList]@($AdaptiveException)
        }
        foreach ($name in $Omit) { $h.Remove($name) }
        foreach ($name in $Replace.Keys) { $h[$name] = $Replace[$name] }
        [pscustomobject]$h
    }
    function script:New-DlpGroup([string[]]$Direct = @(), [string[]]$All = @(), [bool]$Complete = $true) {
        @{ Complete = $Complete
           DirectUpns = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Direct), [StringComparer]::OrdinalIgnoreCase)
           AllUpns = [System.Collections.Generic.HashSet[string]]::new([string[]]@(@($Direct) + @($All)), [StringComparer]::OrdinalIgnoreCase) }
    }
    function script:New-DlpData {
        param($Policies = @(), [bool]$Loaded = $true, [bool]$DlpLoaded = $true, [string]$ReadState = 'Complete',
              [hashtable]$Groups = @{}, [string[]]$Identities = @('dlp@test.invalid'))
        @{ Loaded = $Loaded; DlpPoliciesLoaded = $DlpLoaded; DlpReadState = $ReadState; DlpPolicies = @($Policies)
           DlpPolicyCount = @($Policies).Count; DlpUserScope = @{}; DlpSenderGroups = $Groups
           DlpIdentityUpns = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Identities), [StringComparer]::OrdinalIgnoreCase) }
    }
    function script:New-DlpTenant {
        param($Compliance, [switch]$NoComplianceKey, [switch]$NoOffMaps, [string]$MissingMap, [hashtable]$OffTokens = @{}, [bool]$ExoConnected = $true)
        $t = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:sku; AvailableData = @('ActivityData', 'EmailAppUsageData'); Lookups = @{ Activations = @{} }
                BusinessFamilyProvisioned = 0; ExoConnected = $ExoConnected }
        if (-not $NoComplianceKey) { $t.ComplianceData = if ($null -ne $Compliance) { $Compliance } else { script:New-DlpData } }
        if (-not $NoOffMaps) { $t.UserDisabledPlansMap = @{}; $t.UserLicenseOffTokensMap = $OffTokens }
        if ($MissingMap) { $t.Remove($MissingMap) }
        $t
    }
    function script:New-DlpCtx {
        param([string[]]$Skus = @('EXCHANGEENTERPRISE'), [switch]$Silent, [switch]$Legacy)
        $c = [UserContext]::new(); $c.UPN = $script:upn; $c.IsLicensed = $true; $c.IsAccountEnabled = $true
        $c.CaPolicies = ''; $c.RiskPolicies = ''; $c.MdoPolicyCoverage = ''; $c.MailboxType = 'UserMailbox'; $c.MailboxLocation = 'Cloud'
        $c.MailboxSizeMB = 5120; $c.HasArchiveMailbox = $false; $c.AutoExpandingArchive = $false; $c.IsLitigationHold = $false
        $c.IsSharedMailbox = $false; $c.IsRoomOrEquipment = $false; $c.IsDormant = $false; $c.IsAdmin = $false
        $c.SkuList = $Skus; $c.ForwardingTarget = ''
        [decimal]$monthly = 0; foreach ($s in $Skus) { $monthly += (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $s)) }
        $c.MonthlyCost = $monthly; $c.AnnualCost = [math]::Round($monthly * 12, 2)
        $c.Mailbox = [pscustomobject]@{ x = 1 }; $c.Email = [pscustomobject]@{ x = 1 }; $c.EmailIntensity = 'Low'
        if ($Silent) { $c.EmailTotal = 0; $c.EmailRead = 0; $c.EmailSend = 0; $c.EmailReceive = 0 }
        else { $c.EmailTotal = 10; $c.EmailRead = 0; $c.EmailSend = 5; $c.EmailReceive = 5 }
        if ($Legacy) { $c.EmailApp = [pscustomobject]@{ 'POP3 App' = 'True' }; $c.TeamsTotal = 0; $c.ODTotal = 0; $c.SPTotal = 0 }
        $c
    }
    function script:Invoke-DlpScenario($Scenario, $Ctx, $Tenant) {
        $recs = @(Invoke-Scenarios @($Scenario) $Ctx $Tenant)
        @($recs | Where-Object Tag -eq $Scenario.Tag)
    }
    function script:Get-DlpCover($Compliance) {
        Get-LoaExchangeDlpCover -Ctx (script:New-DlpCtx) -Tenant (script:New-DlpTenant -Compliance $Compliance)
    }
    function script:Get-DlpRow($Ctx, $Recs) {
        Build-UserRow -Context $Ctx -Recommendations $Recs -PrimaryCategory (Get-PrimaryCategory $Recs) -SkuInventoryData @{}
    }
    function script:New-CoveredData { script:New-DlpData -Policies @(script:New-DlpPolicy) }
}

Describe 'Get-LoaExchangeDlpCover: one policy' {
    It '<Name> reads <State>' -ForEach @(
        @{ Name = 'a complete read with no policy'; Policy = $null; State = 'NotCovered'; Condition = '' }
        @{ Name = 'an enforced All policy'; Policy = @{}; State = 'Covered'; Condition = '' }
        @{ Name = 'a disabled policy'; Policy = @{ Mode = 'Disable' }; State = 'NotCovered'; Condition = '' }
        @{ Name = 'a policy pending deletion'; Policy = @{ Mode = 'PendingDeletion' }; State = 'NotCovered'; Condition = '' }
        @{ Name = 'a policy with an empty Exchange location'; Policy = @{ Exchange = @() }; State = 'NotCovered'; Condition = '' }
        @{ Name = 'simulation with notifications'; Policy = @{ Mode = 'TestWithNotifications' }; State = 'Unknown'; Condition = 'Simulation' }
        @{ Name = 'simulation without notifications'; Policy = @{ Mode = 'TestWithoutNotifications' }; State = 'Unknown'; Condition = 'Simulation' }
        @{ Name = 'an unrecognized mode'; Policy = @{ Mode = 'SomethingNew' }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'Mode Enable with Enabled false'; Policy = @{ Enabled = $false }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'an omitted Exchange location'; Policy = @{ Omit = @('ExchangeLocation') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'an omitted sender-group selector'; Policy = @{ Omit = @('ExchangeSenderMemberOf') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'an omitted exception selector'; Policy = @{ Omit = @('ExchangeSenderMemberOfException') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'an omitted adaptive selector'; Policy = @{ Omit = @('ExchangeAdaptiveScopes') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'an omitted adaptive exception selector'; Policy = @{ Omit = @('ExchangeAdaptiveScopesException') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'an omitted sender selector'; Policy = @{ Omit = @('ExchangeSender') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'an omitted sender exception selector'; Policy = @{ Omit = @('ExchangeSenderException') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'an omitted sender selector beside an empty Exchange location'; Policy = @{ Exchange = @(); Omit = @('ExchangeSender') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'an omitted sender exception selector beside an empty Exchange location'; Policy = @{ Exchange = @(); Omit = @('ExchangeSenderException') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'a null sender selector beside an empty Exchange location'; Policy = @{ Exchange = @(); Replace = @{ ExchangeSender = $null } }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'a sender selector that is empty text, not a list'; Policy = @{ Exchange = @(); Replace = @{ ExchangeSender = '' } }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'a sender exception selector that is empty text, not a list'; Policy = @{ Replace = @{ ExchangeSenderException = '' } }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'a blank sender entry beside an empty Exchange location'; Policy = @{ Exchange = @(); Sender = @('') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'a blank sender exception entry beside an empty Exchange location'; Policy = @{ Exchange = @(); SenderException = @(' ') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'a null sender entry on an All policy'; Policy = @{ Sender = @($null) }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'a blank sender exception entry on an All policy'; Policy = @{ SenderException = @('') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'a named Exchange location'; Policy = @{ Exchange = @('someone@test.invalid') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'an adaptive scope'; Policy = @{ Adaptive = @('scope') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'an adaptive scope beside an empty Exchange location'; Policy = @{ Exchange = @(); Adaptive = @('scope') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'an adaptive exception'; Policy = @{ AdaptiveException = @('scope') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'an individual sender'; Policy = @{ Sender = @('someone@test.invalid') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'an individual sender exception'; Policy = @{ SenderException = @('someone@test.invalid') }; State = 'Unknown'; Condition = 'Unresolved' }
        @{ Name = 'a sender group written as plain text'; Policy = @{ MemberOf = @('group@test.invalid') }; State = 'Unknown'; Condition = 'Unresolved' }
    ) {
        $policies = @()
        if ($null -ne $Policy) { $splat = $Policy; $policies = @(script:New-DlpPolicy @splat) }
        $cover = script:Get-DlpCover (script:New-DlpData -Policies $policies)
        $cover.State | Should -Be $State
        ($cover.Conditions -join ',') | Should -Be $Condition
    }
}

Describe 'Get-LoaExchangeDlpCover: sender groups' {
    It '<Name> reads <State>' -ForEach @(
        @{ Name = 'a direct member of the included group'; Side = 'In'; Direct = $true; Nested = $false; Complete = $true; Known = $true; State = 'Covered' }
        @{ Name = 'a direct member of a partly read included group'; Side = 'In'; Direct = $true; Nested = $false; Complete = $false; Known = $true; State = 'Covered' }
        @{ Name = 'a nested member of the included group'; Side = 'In'; Direct = $false; Nested = $true; Complete = $true; Known = $true; State = 'Unknown' }
        @{ Name = 'no member of the completely read included group'; Side = 'In'; Direct = $false; Nested = $false; Complete = $true; Known = $true; State = 'NotCovered' }
        @{ Name = 'no listed member of a partly read included group'; Side = 'In'; Direct = $false; Nested = $false; Complete = $false; Known = $true; State = 'Unknown' }
        @{ Name = 'an account the directory index does not hold, included side'; Side = 'In'; Direct = $false; Nested = $false; Complete = $true; Known = $false; State = 'Unknown' }
        @{ Name = 'a direct member of the excluded group'; Side = 'Ex'; Direct = $true; Nested = $false; Complete = $true; Known = $true; State = 'Excluded' }
        @{ Name = 'a nested member of the excluded group'; Side = 'Ex'; Direct = $false; Nested = $true; Complete = $true; Known = $true; State = 'Unknown' }
        @{ Name = 'no member of the completely read excluded group'; Side = 'Ex'; Direct = $false; Nested = $false; Complete = $true; Known = $true; State = 'Covered' }
        @{ Name = 'no listed member of a partly read excluded group'; Side = 'Ex'; Direct = $false; Nested = $false; Complete = $false; Known = $true; State = 'Unknown' }
        @{ Name = 'an account the directory index does not hold, excluded side'; Side = 'Ex'; Direct = $false; Nested = $false; Complete = $true; Known = $false; State = 'Unknown' }
    ) {
        $direct = if ($Direct) { @($script:upn) } else { @() }
        $nested = if ($Nested) { @($script:upn) } else { @() }
        $groups = @{ $script:groupA = (script:New-DlpGroup -Direct $direct -All $nested -Complete $Complete) }
        $entry = script:New-DlpGroupEntry $script:groupA
        $policy = if ($Side -eq 'In') { script:New-DlpPolicy -MemberOf @($entry) } else { script:New-DlpPolicy -MemberOfException @($entry) }
        $ids = if ($Known) { @($script:upn) } else { @('other@test.invalid') }
        (script:Get-DlpCover (script:New-DlpData -Policies @($policy) -Groups $groups -Identities $ids)).State | Should -Be $State
    }
    It 'reads a group the collector never resolved as Unknown' {
        $policy = script:New-DlpPolicy -MemberOf @(script:New-DlpGroupEntry $script:groupB)
        (script:Get-DlpCover (script:New-DlpData -Policies @($policy))).State | Should -Be 'Unknown'
    }
    It 'reads a dynamic distribution group as Unknown even when a listing says the account is no member' {
        $groups = @{ $script:groupA = (script:New-DlpGroup) }
        $policy = script:New-DlpPolicy -MemberOf @(script:New-DlpGroupEntry $script:groupA 'DynamicDistributionGroup')
        (script:Get-DlpCover (script:New-DlpData -Policies @($policy) -Groups $groups)).State | Should -Be 'Unknown'
    }
    It 'lets a definite exclusion win over a definite inclusion in one policy' {
        $groups = @{ $script:groupA = (script:New-DlpGroup -Direct @($script:upn)); $script:groupB = (script:New-DlpGroup -Direct @($script:upn)) }
        $policy = script:New-DlpPolicy -MemberOf @(script:New-DlpGroupEntry $script:groupA) -MemberOfException @(script:New-DlpGroupEntry $script:groupB)
        (script:Get-DlpCover (script:New-DlpData -Policies @($policy) -Groups $groups)).State | Should -Be 'Excluded'
    }
}

Describe 'Get-LoaExchangeDlpCover: across policies and reads' {
    It 'enforced cover beats an exclusion in another policy' {
        $groups = @{ $script:groupA = (script:New-DlpGroup -Direct @($script:upn)) }
        $excluded = script:New-DlpPolicy -MemberOfException @(script:New-DlpGroupEntry $script:groupA)
        (script:Get-DlpCover (script:New-DlpData -Policies @($excluded, (script:New-DlpPolicy)) -Groups $groups)).State | Should -Be 'Covered'
    }
    It 'a simulation policy beats an exclusion in another policy' {
        $groups = @{ $script:groupA = (script:New-DlpGroup -Direct @($script:upn)) }
        $excluded = script:New-DlpPolicy -MemberOfException @(script:New-DlpGroupEntry $script:groupA)
        $sim = script:New-DlpPolicy -Mode 'TestWithoutNotifications'
        (script:Get-DlpCover (script:New-DlpData -Policies @($excluded, $sim) -Groups $groups)).State | Should -Be 'Unknown'
    }
    It 'an exclusion beside a disabled policy stays Excluded' {
        $groups = @{ $script:groupA = (script:New-DlpGroup -Direct @($script:upn)) }
        $excluded = script:New-DlpPolicy -MemberOfException @(script:New-DlpGroupEntry $script:groupA)
        (script:Get-DlpCover (script:New-DlpData -Policies @($excluded, (script:New-DlpPolicy -Mode 'Disable')) -Groups $groups)).State | Should -Be 'Excluded'
    }
    It 'a partial read keeps an enforced cover it did see' {
        (script:Get-DlpCover (script:New-DlpData -Policies @(script:New-DlpPolicy) -DlpLoaded $false -ReadState 'AccessDenied')).State | Should -Be 'Covered'
    }
    It '<Name> reads Unknown with <Condition>' -ForEach @(
        @{ Name = 'a partial read'; Mode = $null; ReadState = 'Failed'; Loaded = $true; Condition = 'Unresolved' }
        @{ Name = 'a denied read'; Mode = $null; ReadState = 'AccessDenied'; Loaded = $true; Condition = 'AccessDenied' }
        @{ Name = 'a denied read that emitted a simulation policy'; Mode = 'TestWithoutNotifications'; ReadState = 'AccessDenied'; Loaded = $true; Condition = 'AccessDenied,Simulation' }
        @{ Name = 'a skipped collection'; Mode = $null; ReadState = 'NotRun'; Loaded = $false; Condition = 'Skipped' }
        @{ Name = 'a denied connection'; Mode = $null; ReadState = 'AccessDenied'; Loaded = $false; Condition = 'AccessDenied' }
        @{ Name = 'a failed connection'; Mode = $null; ReadState = 'Failed'; Loaded = $false; Condition = 'Unresolved' }
    ) {
        $policies = if ($Mode) { @(script:New-DlpPolicy -Mode $Mode) } else { @() }
        $cover = script:Get-DlpCover (script:New-DlpData -Policies $policies -Loaded $Loaded -DlpLoaded $false -ReadState $ReadState)
        $cover.State | Should -Be 'Unknown'
        ($cover.Conditions -join ',') | Should -Be $Condition
    }
    It 'reads an absent ComplianceData as Unknown and skipped' {
        $cover = Get-LoaExchangeDlpCover -Ctx (script:New-DlpCtx) -Tenant (script:New-DlpTenant -NoComplianceKey)
        $cover.State | Should -Be 'Unknown'; ($cover.Conditions -join ',') | Should -Be 'Skipped'
    }
    It 'reads an empty ComplianceData as Unknown and skipped' {
        $cover = script:Get-DlpCover @{}
        $cover.State | Should -Be 'Unknown'; ($cover.Conditions -join ',') | Should -Be 'Skipped'
    }
    It 'never reads NotCovered from a loaded hashtable that lacks the read flag' {
        (script:Get-DlpCover @{ Loaded = $true; DlpPolicies = @() }).State | Should -Be 'Unknown'
    }
    It 'never reads NotCovered from a loaded hashtable that lacks the policy list' {
        (script:Get-DlpCover @{ Loaded = $true; DlpPoliciesLoaded = $true }).State | Should -Be 'Unknown'
    }
}

Describe 'Get-LoaExchangeDlpGate: surviving rights' {
    BeforeAll {
        function script:Get-Gate {
            param([string[]]$Skus, $Tenant, $Priors = @{}, [string[]]$Removed = @('EXCHANGEENTERPRISE'))
            if ($null -eq $Tenant) { $Tenant = script:New-DlpTenant -Compliance (script:New-CoveredData) }
            Get-LoaExchangeDlpGate -Ctx (script:New-DlpCtx -Skus $Skus) -Tenant $Tenant -PriorResults $Priors -RemovedSkus $Removed
        }
    }
    It 'blocks a covered Plan 2 account with no other right and says what to verify' {
        $g = script:Get-Gate -Skus @('EXCHANGEENTERPRISE')
        $g.Blocked | Should -BeTrue
        $g.Note | Should -Be " $($script:sCovered) $($script:verify)"
    }
    It 'says nothing for a confirmed clear account' {
        $g = script:Get-Gate -Skus @('EXCHANGEENTERPRISE') -Tenant (script:New-DlpTenant)
        $g.Blocked | Should -BeFalse; $g.Note | Should -Be ''
    }
    It 'renders the approved sentence for <Name>' -ForEach @(
        @{ Name = 'a denied read'; Data = @{ Loaded = $true; DlpLoaded = $false; ReadState = 'AccessDenied' }; Key = 'sDenied' }
        @{ Name = 'a skipped run'; Data = @{ Loaded = $false; DlpLoaded = $false; ReadState = 'NotRun' }; Key = 'sSkipped' }
        @{ Name = 'a failed read'; Data = @{ Loaded = $true; DlpLoaded = $false; ReadState = 'Failed' }; Key = 'sUnresolved' }
    ) {
        $splat = $Data
        $g = script:Get-Gate -Skus @('EXCHANGEENTERPRISE') -Tenant (script:New-DlpTenant -Compliance (script:New-DlpData @splat))
        $g.Note | Should -Be " $((Get-Variable -Name $Key -Scope Script).Value) $($script:verify)"
    }
    It 'renders the simulation sentence' {
        $t = script:New-DlpTenant -Compliance (script:New-DlpData -Policies @(script:New-DlpPolicy -Mode 'TestWithNotifications'))
        (script:Get-Gate -Skus @('EXCHANGEENTERPRISE') -Tenant $t).Note | Should -Be " $($script:sSimulation) $($script:verify)"
    }
    It 'lets <Sku> keep the right and names it' -ForEach @(
        @{ Sku = 'SHAREPOINTENTERPRISE'; Product = 'SharePoint Online (Plan 2)' }
        @{ Sku = 'WACONEDRIVEENTERPRISE'; Product = 'OneDrive for Business (Plan 2)' }
    ) {
        $g = script:Get-Gate -Skus @('EXCHANGEENTERPRISE', $Sku)
        $g.Blocked | Should -BeFalse
        $g.Note | Should -Be " $($script:sCovered) $Product stays on the account and carries the Exchange data loss prevention right after this change."
    }
    It 'names the survivor beside an uncertain scope without claiming cover' {
        $t = script:New-DlpTenant -Compliance (script:New-DlpData -Loaded $false -DlpLoaded $false -ReadState 'NotRun')
        $g = script:Get-Gate -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE') -Tenant $t
        $g.Blocked | Should -BeFalse
        $g.Note | Should -BeLike " $($script:sSkipped) SharePoint Online (Plan 2) stays*"
        $g.Note | Should -Not -BeLike "*$($script:sCovered)*"
    }
    It 'does not count a licence that is not on the survivor list' {
        (script:Get-Gate -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTSTANDARD')).Blocked | Should -BeTrue
    }
    It 'does not count a survivor with a plan switched off on its assignment' {
        $off = @{ $script:upn = @{ 'SHAREPOINTENTERPRISE' = @('SHAREPOINTENTERPRISE') } }
        $t = script:New-DlpTenant -Compliance (script:New-CoveredData) -OffTokens $off
        (script:Get-Gate -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE') -Tenant $t).Blocked | Should -BeTrue
    }
    It 'counts a survivor beside a plan switched off on another licence' {
        $off = @{ $script:upn = @{ 'EXCHANGEENTERPRISE' = @('SOMETHING') } }
        $t = script:New-DlpTenant -Compliance (script:New-CoveredData) -OffTokens $off
        (script:Get-Gate -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE') -Tenant $t).Blocked | Should -BeFalse
    }
    It 'does not count a survivor without the switched-off-plan maps' {
        $t = script:New-DlpTenant -Compliance (script:New-CoveredData) -NoOffMaps
        (script:Get-Gate -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE') -Tenant $t).Blocked | Should -BeTrue
    }
    It 'does not count a survivor an earlier priced card claims' {
        $rec = [Recommendation]::new(); $rec.Tag = 'DUPLICATE'; $rec.Savings = 1; $rec.Metadata.FlaggedSkus = [string[]]@('SHAREPOINTENTERPRISE')
        (script:Get-Gate -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE') -Priors @{ DUPLICATE = @($rec) }).Blocked | Should -BeTrue
    }
    It 'counts a survivor that only a zero card names' {
        $rec = [Recommendation]::new(); $rec.Tag = 'DUPLICATE_REVIEW'; $rec.Savings = 0; $rec.Metadata.FlaggedSkus = [string[]]@('SHAREPOINTENTERPRISE')
        (script:Get-Gate -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE') -Priors @{ DUPLICATE_REVIEW = @($rec) }).Blocked | Should -BeFalse
    }
    It 'does not count a survivor the change itself removes' {
        (script:Get-Gate -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE') -Removed @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE')).Blocked | Should -BeTrue
    }
}

Describe '120 keeps the only Exchange DLP right' {
    BeforeAll {
        function script:Get-120($Tenant, [string[]]$Skus = @('EXCHANGEENTERPRISE'), $Ctx) {
            if ($null -eq $Ctx) { $Ctx = script:New-DlpCtx -Skus $Skus }
            $r = script:Invoke-DlpScenario $script:s120 $Ctx $Tenant
            $r.Count | Should -Be 1
            $r[0]
        }
        function script:Assert-Blocked($Rec, [switch]$HoldConditional) {
            $Rec.Savings | Should -Be 0
            $Rec.Confidence | Should -Be 'Review'
            $Rec.Tier | Should -Be 2
            $Rec.Metadata['RemediationIneligible'] | Should -BeTrue
            $Rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
            $Rec.Metadata.ContainsKey('ExchangeTargetSkus') | Should -BeFalse
            $Rec.Text | Should -BeLike "*$($script:verify)*"
            $Rec.Text | Should -Not -Match 'potential savings'
            if (-not $HoldConditional) { $Rec.Text | Should -Not -Match 'would free approximately' }
        }
    }
    It 'books 40.80 at Medium on a complete empty read and says nothing about DLP' {
        $r = script:Get-120 (script:New-DlpTenant)
        $r.Savings | Should -Be 40.80d; $r.Confidence | Should -Be 'Medium'
        $r.Text | Should -Not -Match 'DLP|data loss'
        $r.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }
    It 'books nothing on tenant-wide enforced cover with an empty user map' {
        $r = script:Get-120 (script:New-DlpTenant -Compliance (script:New-CoveredData))
        script:Assert-Blocked $r
        $r.Text | Should -BeLikeExactly "*$($script:sCovered) $($script:verify)*"
        $r.Text | Should -BeLike '*no savings are booked now*'
    }
    It 'books nothing when compliance was not collected' {
        $r = script:Get-120 (script:New-DlpTenant -NoComplianceKey)
        script:Assert-Blocked $r
        $r.Text | Should -BeLike "*$($script:sSkipped)*"
    }
    It 'keeps the amount and Medium where SharePoint Online Plan 2 survives' {
        $r = script:Get-120 (script:New-DlpTenant -Compliance (script:New-CoveredData)) -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE')
        $r.Savings | Should -Be 40.80d; $r.Confidence | Should -Be 'Medium'
        $r.Text | Should -BeLike '*SharePoint Online (Plan 2) stays on the account*'
        @($r.Metadata.FlaggedSkus) | Should -Contain 'EXCHANGEENTERPRISE'
        $r.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }
    It 'books for an account a sender-group exception names directly' {
        $groups = @{ $script:groupA = (script:New-DlpGroup -Direct @($script:upn)) }
        $data = script:New-DlpData -Policies @(script:New-DlpPolicy -MemberOfException @(script:New-DlpGroupEntry $script:groupA)) -Groups $groups
        (script:Get-120 (script:New-DlpTenant -Compliance $data)).Savings | Should -Be 40.80d
    }
    It 'marks the unverified-Exchange zero card too' {
        $r = script:Get-120 (script:New-DlpTenant -Compliance (script:New-CoveredData) -ExoConnected $false)
        # The hold arm keeps its own conditional sentence; the DLP sentences follow it.
        script:Assert-Blocked $r -HoldConditional
        $r.Text | Should -BeLike '*Hold and archive state could not be verified*'
    }
    It 'leaves the unverified-Exchange zero card unmarked on a clear read' {
        (script:Get-120 (script:New-DlpTenant -ExoConnected $false)).Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }
    It 'marks the unmeasured-archive zero card too and keeps its archive sentence' {
        $ctx = script:New-DlpCtx; $ctx.HasArchiveMailbox = $true
        $r = script:Get-120 (script:New-DlpTenant -Compliance (script:New-CoveredData)) -Ctx $ctx
        script:Assert-Blocked $r
        $r.Text | Should -BeLike '*archive size was not measured*'
    }
    It 'marks the missing-price zero card too and keeps its price sentence' {
        $p = $script:sku.MonthlyPrices; $had = $p.ContainsKey('EXCHANGESTANDARD'); $old = $p['EXCHANGESTANDARD']
        try {
            [void]$p.Remove('EXCHANGESTANDARD')
            $r = script:Get-120 (script:New-DlpTenant -Compliance (script:New-CoveredData))
            script:Assert-Blocked $r
            $r.Text | Should -BeLike '*not in the current price list*'
        } finally { if ($had) { $p['EXCHANGESTANDARD'] = $old } }
    }
    It 'marks the missing-report-row review too' {
        $ctx = script:New-DlpCtx; $ctx.Email = $null
        $r = script:Get-120 (script:New-DlpTenant -Compliance (script:New-CoveredData)) -Ctx $ctx
        $r.Savings | Should -Be 0; $r.Metadata['RemediationIneligible'] | Should -BeTrue
        $r.Text | Should -BeLikeExactly "*$($script:sCovered) $($script:verify)*"
    }
    It 'leaves the missing-report-row review as it was on a clear read' {
        $ctx = script:New-DlpCtx; $ctx.Email = $null
        $r = script:Get-120 (script:New-DlpTenant) -Ctx $ctx
        $r.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        $r.Text | Should -Be 'Exchange Online Plan 2 assigned but mailbox size and/or activity data is missing from reports. Review size and hold requirements before considering a downgrade to Plan 1.'
    }
}

Describe '275 keeps the only Exchange DLP right' {
    It 'removes a silent Plan 2 mailbox on a complete empty read' {
        $r = script:Invoke-DlpScenario $script:s275 (script:New-DlpCtx -Silent) (script:New-DlpTenant)
        $r[0].Savings | Should -Be 82.80d; $r[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }
    It 'books nothing under <Name>' -ForEach @(
        @{ Name = 'enforced cover'; Skipped = $false }
        @{ Name = 'a skipped collection'; Skipped = $true }
    ) {
        $t = if ($Skipped) { script:New-DlpTenant -NoComplianceKey } else { script:New-DlpTenant -Compliance (script:New-CoveredData) }
        $ctx = script:New-DlpCtx -Silent
        $r = script:Invoke-DlpScenario $script:s275 $ctx $t
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be 0; $r[0].Tier | Should -Be 2; $r[0].Confidence | Should -Be 'Review'
        $r[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $r[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $r[0].Text | Should -BeLike "*$($script:verify)*"
        $r[0].Text | Should -Not -Match 'Potential annual savings'
        $r[0].Text | Should -Match '82\.80/yr; no savings are booked now'
        $row = script:Get-DlpRow $ctx $r
        $row.'Estimated Annual Savings (EUR)' | Should -Not -BeNullOrEmpty
        (ConvertTo-StableDecimal $row.'Estimated Annual Savings (EUR)') | Should -Be ([decimal]0)
    }
    It 'removes a standalone Plan 1, which carries no DLP right, under enforced cover' {
        $r = script:Invoke-DlpScenario $script:s275 (script:New-DlpCtx -Skus @('EXCHANGESTANDARD') -Silent) (script:New-DlpTenant -Compliance (script:New-CoveredData))
        $r[0].Savings | Should -BeGreaterThan 0; $r[0].Text | Should -Not -Match 'data loss'
    }
    It 'removes Plan 2 under enforced cover where OneDrive for Business Plan 2 survives' {
        $r = script:Invoke-DlpScenario $script:s275 (script:New-DlpCtx -Skus @('EXCHANGEENTERPRISE', 'WACONEDRIVEENTERPRISE') -Silent) (script:New-DlpTenant -Compliance (script:New-CoveredData))
        $r[0].Savings | Should -Be 82.80d; $r[0].Text | Should -BeLike '*OneDrive for Business (Plan 2) stays on the account*'
    }
}

Describe '130 keeps the only Exchange DLP right' {
    It 'books the Plan 1 move on a complete empty read' {
        $r = script:Invoke-DlpScenario $script:s130 (script:New-DlpCtx -Legacy) (script:New-DlpTenant)
        $r[0].Savings | Should -Be 40.80d; $r[0].Text | Should -Not -Match 'data loss'
    }
    It 'books nothing under enforced cover and keeps the protocol finding' {
        $r = script:Invoke-DlpScenario $script:s130 (script:New-DlpCtx -Legacy) (script:New-DlpTenant -Compliance (script:New-CoveredData))
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be 0; $r[0].Confidence | Should -Be 'Review'
        $r[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $r[0].Metadata.ContainsKey('WholeStackRemovedSkus') | Should -BeFalse
        $r[0].Text | Should -BeLike 'Email activity via legacy protocols only*'
        $r[0].Text | Should -BeLikeExactly "*$($script:sCovered) $($script:verify)*"
        $r[0].Text | Should -BeLike '*shown for comparison only and not booked here*'
        $r[0].Text | Should -Not -Match 'Potential savings'
    }
    It 'does not count SharePoint Online Plan 2, which the whole-stack move removes' {
        $ctx = script:New-DlpCtx -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE') -Legacy
        $r = script:Invoke-DlpScenario $script:s130 $ctx (script:New-DlpTenant -Compliance (script:New-CoveredData))
        $r[0].Savings | Should -Be 0; $r[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $r[0].Text | Should -Not -Match 'stays on the account'
    }
    It 'says part of the comparison figure is claimed where 120 books the move a surviving licence allows' {
        # 120 keeps SharePoint Online (Plan 2); 130 would remove it too, so 130 is held and 120 is not.
        $ctx = script:New-DlpCtx -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE') -Legacy
        $recs = @(Invoke-Scenarios $script:all $ctx (script:New-DlpTenant -Compliance (script:New-CoveredData)))
        $r120 = @($recs | Where-Object Tag -eq 'EXO_RIGHTSIZE'); $r130 = @($recs | Where-Object Tag -eq 'LEGACY_SERVICE')
        $r120[0].Savings | Should -Be 40.80d
        $r130[0].Savings | Should -Be 0
        $r130[0].Text | Should -BeLike '*would otherwise save about*shown for comparison only and not booked here*'
        $r130[0].Text | Should -BeLikeExactly "*A separate Exchange right-sizing assessment also carries this license's move to Exchange Online Plan 1, so part of the comparison figure above is already claimed there."
        (ConvertTo-StableDecimal (script:Get-DlpRow $ctx $recs).'Estimated Annual Savings (EUR)') | Should -Be 40.80d
    }
    It 'is not blocked when it already targets Plan 2' {
        $ctx = script:New-DlpCtx -Legacy; $ctx.IsLitigationHold = $true; $ctx.HoldEvidenceState = 'Affirmative'; $ctx.HoldEvidenceKinds = [string[]]@('LitigationHold')
        $r = script:Invoke-DlpScenario $script:s130 $ctx (script:New-DlpTenant -Compliance (script:New-CoveredData))
        $r[0].Text | Should -Not -Match 'data loss'; $r[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }
    It 'is not blocked on a stack without Exchange Online Plan 2' {
        $ctx = script:New-DlpCtx -Skus @('EXCHANGESTANDARD', 'AAD_PREMIUM_P2') -Legacy
        $r = script:Invoke-DlpScenario $script:s130 $ctx (script:New-DlpTenant -Compliance (script:New-CoveredData))
        $r[0].Text | Should -Not -Match 'data loss'
    }
    It 'keeps the amount 120 booked inside its comparison figure when only 120 has a surviving right' {
        # 120 removes Plan 2 alone, so SharePoint Online (Plan 2) stays and 120 books; this route removes the
        # whole stack and is held back. Nothing of 120's amount is netted out of a figure that is not booked.
        $ctx = script:New-DlpCtx -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE') -Legacy
        $recs = @(Invoke-Scenarios @($script:s120, $script:s130) $ctx (script:New-DlpTenant -Compliance (script:New-CoveredData)))
        @($recs | Where-Object Tag -eq 'EXO_RIGHTSIZE')[0].Savings | Should -Be 40.80d
        $r = @($recs | Where-Object Tag -eq 'LEGACY_SERVICE')[0]
        $r.Savings | Should -Be 0
        $whole = ($ctx.AnnualCost - [math]::Round(12 * (ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'EXCHANGESTANDARD')), 2)).ToString('N2', [cultureinfo]::InvariantCulture)
        $r.Text | Should -BeLikeExactly "*would otherwise save about $([char]0x20AC)$whole/yr -- shown for comparison only and not booked here.*"
        $r.Text | Should -BeLikeExactly '*also carries this license''s move to Exchange Online Plan 1, so part of the comparison figure above is already claimed there.*'
        $r.Text | Should -Not -Match 'is not counted twice|the two describe one change'
    }
}

Describe 'Get-LoaExchangeDlpGate says a policy covers the mailbox only where the run saw one' {
    It 'says <Sentence> for location "<Location>", type "<Type>" and a usage row of <Row>' -ForEach @(
        @{ Location = 'Unknown'; Type = ''; Row = $false; Sentence = 'unresolved' }
        @{ Location = ''; Type = ''; Row = $false; Sentence = 'unresolved' }
        @{ Location = 'Cloud'; Type = ''; Row = $false; Sentence = 'covered' }
        @{ Location = 'Unknown'; Type = 'UserMailbox'; Row = $false; Sentence = 'covered' }
        @{ Location = 'Unknown'; Type = ''; Row = $true; Sentence = 'covered' }
    ) {
        $c = script:New-DlpCtx; $c.MailboxLocation = $Location; $c.MailboxType = $Type; if (-not $Row) { $c.Mailbox = $null }
        $gate = Get-LoaExchangeDlpGate -Ctx $c -Tenant (script:New-DlpTenant -Compliance (script:New-CoveredData)) -PriorResults @{} -RemovedSkus @('EXCHANGEENTERPRISE')
        $gate.Blocked | Should -BeTrue
        $expected = if ($Sentence -eq 'covered') { $script:sCovered } else { $script:sUnresolved }
        $gate.Note | Should -BeExactly " $expected $($script:verify)"
        $gate.State | Should -Be $(if ($Sentence -eq 'covered') { 'Covered' } else { 'Unknown' })
    }
}

Describe 'An account shown to have no Exchange Online mailbox is not asked about Exchange DLP' {
    BeforeAll {
        function script:New-NoMailboxCtx([string]$Location, [switch]$Legacy) {
            $c = script:New-DlpCtx -Silent:(-not $Legacy) -Legacy:$Legacy
            $c.MailboxType = ''; $c.MailboxLocation = $Location; $c.Mailbox = $null
            if (-not $Legacy) { $c.Email = $null; $c.MailboxSizeMB = 0 }
            $c
        }
    }
    It 'the gate asks nothing for location <Location> under <Name>' -ForEach @(
        @{ Location = 'OnPremises'; Name = 'enforced cover'; Skipped = $false }
        @{ Location = 'None'; Name = 'enforced cover'; Skipped = $false }
        @{ Location = 'OnPremises'; Name = 'a skipped collection'; Skipped = $true }
        @{ Location = 'None'; Name = 'a skipped collection'; Skipped = $true }
    ) {
        $t = if ($Skipped) { script:New-DlpTenant -NoComplianceKey } else { script:New-DlpTenant -Compliance (script:New-CoveredData) }
        $gate = Get-LoaExchangeDlpGate -Ctx (script:New-NoMailboxCtx $Location) -Tenant $t -PriorResults @{} -RemovedSkus @('EXCHANGEENTERPRISE')
        $gate.Blocked | Should -BeFalse
        $gate.Note | Should -BeExactly ''
    }
    It 'the gate still asks where the location is "<Location>", which does not show there is no mailbox' -ForEach @(
        @{ Location = 'Unknown' }
        @{ Location = '' }
        @{ Location = 'Cloud' }
    ) {
        $gate = Get-LoaExchangeDlpGate -Ctx (script:New-NoMailboxCtx $Location) -Tenant (script:New-DlpTenant -NoComplianceKey) -PriorResults @{} -RemovedSkus @('EXCHANGEENTERPRISE')
        $gate.Blocked | Should -BeTrue
    }
    It '275 books the removal of an idle account with location <Location> as it does on a clear read' -ForEach @(
        @{ Location = 'OnPremises' }
        @{ Location = 'None' }
    ) {
        $clear = script:Invoke-DlpScenario $script:s275 (script:New-NoMailboxCtx $Location) (script:New-DlpTenant)
        $r = script:Invoke-DlpScenario $script:s275 (script:New-NoMailboxCtx $Location) (script:New-DlpTenant -Compliance (script:New-CoveredData))
        $r[0].Savings | Should -Be 82.80d
        $r[0].Text | Should -BeExactly $clear[0].Text
        $r[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }
    It '275 keeps its own archive guard for an on-premises mailbox with a cloud archive' {
        $c = script:New-NoMailboxCtx 'OnPremises'; $c.HasCrossPremisesArchive = $true
        $r = script:Invoke-DlpScenario $script:s275 $c (script:New-DlpTenant -Compliance (script:New-CoveredData))
        $r[0].Savings | Should -Be 0
        $r[0].Text | Should -Not -Match 'data loss'
    }
    It '120 writes the same card for location <Location> under enforced cover as on a clear read' -ForEach @(
        @{ Location = 'OnPremises' }
        @{ Location = 'None' }
    ) {
        $clear = script:Invoke-DlpScenario $script:s120 (script:New-NoMailboxCtx $Location) (script:New-DlpTenant)
        $r = script:Invoke-DlpScenario $script:s120 (script:New-NoMailboxCtx $Location) (script:New-DlpTenant -Compliance (script:New-CoveredData))
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be $clear[0].Savings
        $r[0].Text | Should -BeExactly $clear[0].Text
    }
    It '130 books the legacy move for location <Location> under enforced cover as on a clear read' -ForEach @(
        @{ Location = 'OnPremises' }
        @{ Location = 'None' }
    ) {
        $clear = script:Invoke-DlpScenario $script:s130 (script:New-NoMailboxCtx $Location -Legacy) (script:New-DlpTenant)
        $r = script:Invoke-DlpScenario $script:s130 (script:New-NoMailboxCtx $Location -Legacy) (script:New-DlpTenant -Compliance (script:New-CoveredData))
        $clear[0].Savings | Should -BeGreaterThan 0
        $r[0].Savings | Should -Be $clear[0].Savings
        $r[0].Text | Should -BeExactly $clear[0].Text
    }
}

Describe '125 keeps the only Exchange DLP right (guest accounts)' {
    BeforeAll {
        $script:s125 = $script:all | Where-Object Tag -eq 'GUEST_REVIEW'
        function script:New-DlpGuestCtx {
            param([string[]]$Skus = @('EXCHANGEENTERPRISE'), [switch]$Silent, [switch]$Invited)
            $c = script:New-DlpCtx -Skus $Skus -Silent:$Silent
            $c.IsGuest = $true; $c.UserType = 'Guest'; $c.IsGuestWithLicense = $true; $c.IsB2BInvitedGuest = [bool]$Invited
            $c
        }
        function script:Get-Annual($Ctx) { $Ctx.AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture) }
        function script:Assert-Held($Rec) {
            $Rec.Savings | Should -Be 0; $Rec.Tier | Should -Be 2; $Rec.Confidence | Should -Be 'Review'
            $Rec.Metadata['RemediationIneligible'] | Should -BeTrue
            $Rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
            $Rec.Text | Should -Not -Match 'Potential savings'
        }
    }
    It 'books the Plan 1 swap of a guest mailbox on a complete empty read' {
        $r = script:Invoke-DlpScenario $script:s125 (script:New-DlpGuestCtx) (script:New-DlpTenant)
        $r.Count | Should -Be 1; $r[0].Savings | Should -Be 40.80d
        $r[0].Text | Should -Not -Match 'data loss'; $r[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }
    It 'holds the swap under <Name>' -ForEach @(
        @{ Name = 'enforced cover'; Skipped = $false }
        @{ Name = 'a skipped collection'; Skipped = $true }
    ) {
        $t = if ($Skipped) { script:New-DlpTenant -NoComplianceKey } else { script:New-DlpTenant -Compliance (script:New-CoveredData) }
        $r = script:Invoke-DlpScenario $script:s125 (script:New-DlpGuestCtx) $t
        $r.Count | Should -Be 1
        script:Assert-Held $r[0]
        $sentence = if ($Skipped) { $script:sSkipped } else { $script:sCovered }
        $r[0].Text | Should -BeLikeExactly "*$sentence $($script:verify) The proposed change would otherwise save about $([char]0x20AC)40.80/yr -- shown for comparison only and not booked here.*"
    }
    It 'holds the full removal of an idle invited guest mailbox, and books it on a clear read' {
        $clear = script:Invoke-DlpScenario $script:s125 (script:New-DlpGuestCtx -Silent -Invited) (script:New-DlpTenant)
        $clear[0].Savings | Should -Be 82.80d; $clear[0].Tier | Should -Be 1
        $r = script:Invoke-DlpScenario $script:s125 (script:New-DlpGuestCtx -Silent -Invited) (script:New-DlpTenant -Compliance (script:New-CoveredData))
        script:Assert-Held $r[0]
        $r[0].Text | Should -BeLikeExactly "*$($script:sCovered) $($script:verify) The proposed change would otherwise save about $([char]0x20AC)82.80/yr*"
    }
    It 'holds the removal of a guest whose mailbox was not read, and books it on a clear read' {
        $make = { $c = script:New-DlpGuestCtx; $c.MailboxType = ''; $c.Mailbox = $null; $c.MailboxLocation = 'Unknown'; $c }
        $clear = script:Invoke-DlpScenario $script:s125 (& $make) (script:New-DlpTenant -ExoConnected $false)
        $clear[0].Savings | Should -Be 82.80d; $clear[0].Tier | Should -Be 1
        $r = script:Invoke-DlpScenario $script:s125 (& $make) (script:New-DlpTenant -Compliance (script:New-CoveredData) -ExoConnected $false)
        script:Assert-Held $r[0]
        $r[0].Text | Should -Not -BeLikeExactly "*$($script:sCovered)*"
        $r[0].Text | Should -BeLikeExactly "*$($script:sUnresolved) $($script:verify) The proposed change would otherwise save about $([char]0x20AC)82.80/yr*"
    }
    It 'says a policy covers the mailbox where the usage report shows one, although the Exchange sweep did not run' {
        $c = script:New-DlpGuestCtx; $c.MailboxType = ''; $c.MailboxLocation = 'Unknown'
        $r = script:Invoke-DlpScenario $script:s125 $c (script:New-DlpTenant -Compliance (script:New-CoveredData) -ExoConnected $false)
        script:Assert-Held $r[0]
        $r[0].Text | Should -BeLike "*$($script:sCovered) $($script:verify)*"
    }
    It 'marks a guest with no dependency found, already claimed by an earlier removal' {
        $make = { $c = script:New-DlpGuestCtx; $c.MailboxType = ''; $c.Mailbox = $null; $c.MailboxLocation = 'Unknown'; $c }
        $prior = [Recommendation]::new(); $prior.Tag = 'DORMANT'; $prior.Tier = 1; $prior.Savings = 82.80d
        $prior.Metadata.FlaggedSkus = [string[]]@('EXCHANGEENTERPRISE')
        $t = script:New-DlpTenant -Compliance (script:New-CoveredData) -ExoConnected $false
        $r = @(& $script:s125.Evaluate (& $make) @{ DORMANT = @($prior) } $t)
        $r[0].Savings | Should -Be 0; $r[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $r[0].Text | Should -BeLikeExactly "*already covered by a separate assessment that proposes removing them*$($script:sUnresolved) $($script:verify)"
    }
    It 'holds a no-dependency guest at Review where nothing else would demote it' {
        # No mailbox record, no Exchange entitlement or activity to expect one from, and a location that does not show there is none.
        $make = { $c = script:New-DlpGuestCtx -Silent; $c.MailboxType = ''; $c.Mailbox = $null; $c.Email = $null; $c.MailboxSizeMB = 0; $c.MailboxLocation = 'Unknown'; $c }
        $clear = script:Invoke-DlpScenario $script:s125 (& $make) (script:New-DlpTenant)
        $clear[0].Confidence | Should -Be 'High'; $clear[0].Tier | Should -Be 1
        $clear[0].Text | Should -BeLikeExactly '*No mailbox, Conditional Access, or Defender for Office 365 dependencies detected.*'
        $r = script:Invoke-DlpScenario $script:s125 (& $make) (script:New-DlpTenant -Compliance (script:New-CoveredData))
        script:Assert-Held $r[0]
    }
    It 'does not hold a guest shown to have no Exchange Online mailbox' {
        $c = script:New-DlpGuestCtx; $c.MailboxType = ''; $c.Mailbox = $null; $c.MailboxLocation = 'None'
        $r = script:Invoke-DlpScenario $script:s125 $c (script:New-DlpTenant -Compliance (script:New-CoveredData))
        $r[0].Savings | Should -Be 82.80d; $r[0].Text | Should -Not -Match 'data loss'
    }
    It 'books the same figure, covered or clear, where the replacement plan is Plan 2 (a mailbox past 45 GB)' {
        $make = { $c = script:New-DlpGuestCtx -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE'); $c.MailboxSizeMB = 47000; $c }
        $clear = script:Invoke-DlpScenario $script:s125 (& $make) (script:New-DlpTenant)
        $covered = script:Invoke-DlpScenario $script:s125 (& $make) (script:New-DlpTenant -Compliance (script:New-CoveredData))
        $clear[0].Text | Should -BeLike '*review whether replacing with: Exchange Online Plan 2 (*'
        $clear[0].Savings | Should -BeGreaterThan 0
        $covered[0].Savings | Should -Be $clear[0].Savings
        $covered[0].Text | Should -BeExactly $clear[0].Text
        $covered[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }
    It 'holds a mailbox on hold whose replacement is Plan 1 with the archiving add-on, which carries no DLP right' {
        $c = script:New-DlpGuestCtx -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE'); $c.IsLitigationHold = $true
        $c.HoldEvidenceState = 'Affirmative'; $c.HoldEvidenceKinds = [string[]]@('LitigationHold')
        $r = script:Invoke-DlpScenario $script:s125 $c (script:New-DlpTenant -Compliance (script:New-CoveredData))
        script:Assert-Held $r[0]
        $r[0].Text | Should -BeLike '*Exchange Online Archiving*'
    }
    It 'does not hold a guest whose Exchange Online Plan 2 costs nothing and stays on the account' {
        $csvPath = Join-Path $TestDrive 'dlp-free-plan2.csv'
        $rows = @(Import-Csv (Join-Path $PSScriptRoot '..\data\M365SkuPricing.csv'))
        $free = @($rows | Where-Object SkuPartNumber -eq 'EXCHANGEENTERPRISE'); $free.Count | Should -Be 1
        $free[0].MonthlyPriceEUR = '0'
        $rows | Export-Csv -LiteralPath $csvPath -NoTypeInformation -Encoding utf8
        $skus = @('EXCHANGEENTERPRISE', 'AAD_PREMIUM')
        # Control: while the Plan 2 is paid, the card takes it away and is held.
        $paid = script:Invoke-DlpScenario $script:s125 (script:New-DlpGuestCtx -Skus $skus) (script:New-DlpTenant -Compliance (script:New-CoveredData))
        script:Assert-Held $paid[0]
        try {
            $loaded = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -PricingCsvPath $csvPath -WarningAction SilentlyContinue 6>$null
            $tenant = script:New-DlpTenant -Compliance (script:New-CoveredData); $tenant.SkuData = $loaded
            $ctx = script:New-DlpGuestCtx -Skus $skus
            Get-PaidSkuStack -Ctx $ctx -Tenant $tenant | Should -Be @('AAD_PREMIUM')
            $r = script:Invoke-DlpScenario $script:s125 $ctx $tenant
            $r[0].Savings | Should -Be 76.92d
            $r[0].Text | Should -Not -Match 'data loss'
            $r[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        } finally {
            $script:sku = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue 6>$null
        }
    }
    It 'holds a paid Plan 2 whose replacement is covered by a free Plan 2 that stays: only the named surviving licences keep the right' {
        $csvPath = Join-Path $TestDrive 'dlp-free-s-plan2.csv'
        $rows = @(Import-Csv (Join-Path $PSScriptRoot '..\data\M365SkuPricing.csv') | Where-Object SkuPartNumber -ne 'EXCHANGE_S_ENTERPRISE')
        $row = $rows[0].PSObject.Copy(); $row.SkuPartNumber = 'EXCHANGE_S_ENTERPRISE'; $row.MonthlyPriceEUR = '0'
        @($rows + $row) | Export-Csv -LiteralPath $csvPath -NoTypeInformation -Encoding utf8
        try {
            $loaded = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -PricingCsvPath $csvPath -WarningAction SilentlyContinue 6>$null
            $make = { $c = script:New-DlpGuestCtx -Skus @('EXCHANGEENTERPRISE', 'EXCHANGE_S_ENTERPRISE', 'AAD_PREMIUM'); $c.MailboxSizeMB = 47000; $c }
            $clearTenant = script:New-DlpTenant; $clearTenant.SkuData = $loaded
            $coveredTenant = script:New-DlpTenant -Compliance (script:New-CoveredData); $coveredTenant.SkuData = $loaded
            $clear = script:Invoke-DlpScenario $script:s125 (& $make) $clearTenant
            $clear[0].Savings | Should -BeGreaterThan 0
            $clear[0].Text | Should -Not -BeLike '*replacing with: Exchange Online Plan 2 (*'
            $covered = script:Invoke-DlpScenario $script:s125 (& $make) $coveredTenant
            script:Assert-Held $covered[0]
        } finally {
            $script:sku = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue 6>$null
        }
    }
    It 'holds a guest on the other standalone Plan 2 part number' {
        $skus = @('EXCHANGE_S_ENTERPRISE', 'AAD_PREMIUM')
        $clear = script:Invoke-DlpScenario $script:s125 (script:New-DlpGuestCtx -Skus $skus) (script:New-DlpTenant)
        $clear[0].Savings | Should -BeGreaterThan 0
        $r = script:Invoke-DlpScenario $script:s125 (script:New-DlpGuestCtx -Skus $skus) (script:New-DlpTenant -Compliance (script:New-CoveredData))
        script:Assert-Held $r[0]
    }
    It 'names the free licence that stays and keeps the right on a card that books' {
        $csvPath = Join-Path $TestDrive 'dlp-free-spo.csv'
        $rows = @(Import-Csv (Join-Path $PSScriptRoot '..\data\M365SkuPricing.csv'))
        $free = @($rows | Where-Object SkuPartNumber -eq 'SHAREPOINTENTERPRISE'); $free.Count | Should -Be 1
        $free[0].MonthlyPriceEUR = '0'
        $rows | Export-Csv -LiteralPath $csvPath -NoTypeInformation -Encoding utf8
        try {
            $loaded = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -PricingCsvPath $csvPath -WarningAction SilentlyContinue 6>$null
            $skus = @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE')
            $clearTenant = script:New-DlpTenant; $clearTenant.SkuData = $loaded
            $coveredTenant = script:New-DlpTenant -Compliance (script:New-CoveredData); $coveredTenant.SkuData = $loaded
            $clear = script:Invoke-DlpScenario $script:s125 (script:New-DlpGuestCtx -Skus $skus) $clearTenant
            $r = script:Invoke-DlpScenario $script:s125 (script:New-DlpGuestCtx -Skus $skus) $coveredTenant
            $r[0].Savings | Should -BeGreaterThan 0
            $r[0].Savings | Should -Be $clear[0].Savings
            $r[0].Confidence | Should -Be $clear[0].Confidence
            $r[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
            $r[0].Text | Should -BeExactly "$($clear[0].Text.TrimEnd()) $($script:sCovered) SharePoint Online (Plan 2) stays on the account and carries the Exchange data loss prevention right after this change."
        } finally {
            $script:sku = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue 6>$null
        }
    }
    It 'does not count a removed licence as a survivor because its part number carries a zero-width character' {
        $ctx = script:New-DlpCtx -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE')
        $t = script:New-DlpTenant -Compliance (script:New-CoveredData)
        $removed = @('EXCHANGEENTERPRISE', "SHAREPOINTENTERPRISE$([char]0x200B)")
        (Get-LoaExchangeDlpGate -Ctx $ctx -Tenant $t -PriorResults @{} -RemovedSkus $removed).Blocked | Should -BeTrue
        (Get-LoaExchangeDlpGate -Ctx $ctx -Tenant $t -PriorResults @{} -RemovedSkus @('EXCHANGEENTERPRISE')).Blocked | Should -BeFalse
    }
    It 'leaves a guest on Exchange Online Plan 1 as it was' {
        $r = script:Invoke-DlpScenario $script:s125 (script:New-DlpGuestCtx -Skus @('EXCHANGESTANDARD')) (script:New-DlpTenant -Compliance (script:New-CoveredData))
        $r[0].Text | Should -Not -Match 'data loss'; $r[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }
    It 'marks a guest card that books nothing beside an earlier removal, and keeps its words' {
        $prior = [Recommendation]::new(); $prior.Tag = 'DORMANT'; $prior.Tier = 1; $prior.Savings = 82.80d
        $prior.Metadata.FlaggedSkus = [string[]]@('EXCHANGEENTERPRISE')
        $r = @(& $script:s125.Evaluate (script:New-DlpGuestCtx) @{ DORMANT = @($prior) } (script:New-DlpTenant -Compliance (script:New-CoveredData)))
        $r[0].Savings | Should -Be 0; $r[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $r[0].Text | Should -BeLikeExactly "*already covered by separate assessments*$($script:sCovered) $($script:verify)"
    }
    It 'books 40.80 clear and 0 covered through the whole set, with no package for the covered guest' {
        $clearCtx = script:New-DlpGuestCtx; $coveredCtx = script:New-DlpGuestCtx
        $clear = @(Invoke-Scenarios $script:all $clearCtx (script:New-DlpTenant))
        $covered = @(Invoke-Scenarios $script:all $coveredCtx (script:New-DlpTenant -Compliance (script:New-CoveredData)))
        (ConvertTo-StableDecimal (script:Get-DlpRow $clearCtx $clear).'Estimated Annual Savings (EUR)') | Should -Be 40.80d
        $row = script:Get-DlpRow $coveredCtx $covered
        $row.'Estimated Annual Savings (EUR)' | Should -Not -BeNullOrEmpty
        (ConvertTo-StableDecimal $row.'Estimated Annual Savings (EUR)') | Should -Be ([decimal]0)
        $row.'Remediation Ineligible Tags' | Should -Match 'GUEST_REVIEW'
        $csv = @(@($row) | ConvertTo-Csv -NoTypeInformation | ConvertFrom-Csv)
        $plan = Build-RemediationPlan -UserRows $csv -ActionData $script:actions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:sku
        @($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_ }).Count | Should -Be 0
    }
    It 'ends the overlap clause on a held card beside another assessment, and states the figure after overlap once' {
        $skus = @('EXCHANGEENTERPRISE', 'POWER_BI_PRO')
        # Without 120, which books the Plan 1 swap itself on a clear read and leaves this card nothing.
        $set = @($script:all | Where-Object Tag -ne 'EXO_RIGHTSIZE')
        $clear = @(Invoke-Scenarios $set (script:New-DlpGuestCtx -Skus $skus) (script:New-DlpTenant)) | Where-Object Tag -eq 'GUEST_REVIEW'
        $clear.Text | Should -BeLikeExactly "*is already put forward by a separate assessment of Power BI Pro, so this assessment books the remaining $([char]0x20AC)40.80/yr. *"
        $held = @(Invoke-Scenarios $script:all (script:New-DlpGuestCtx -Skus $skus) (script:New-DlpTenant -Compliance (script:New-CoveredData))) | Where-Object Tag -eq 'GUEST_REVIEW'
        script:Assert-Held $held
        $held.Text | Should -BeLikeExactly "*is already put forward by a separate assessment of Power BI Pro. *"
        $held.Text | Should -BeLikeExactly "*$($script:sCovered) $($script:verify) The proposed change would otherwise save about $([char]0x20AC)40.80/yr -- shown for comparison only and not booked here.*"
        [regex]::Matches($held.Text, '40\.80').Count | Should -Be 1
    }
    It 'keeps the surviving SharePoint licence 120 relies on: the guest card books nothing beside it' {
        $ctx = script:New-DlpGuestCtx -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE')
        $recs = @(Invoke-Scenarios $script:all $ctx (script:New-DlpTenant -Compliance (script:New-CoveredData)))
        $swap = @($recs | Where-Object Tag -eq 'EXO_RIGHTSIZE')[0]
        $swap.Savings | Should -Be 40.80d
        $swap.Text | Should -BeLike '*SharePoint Online (Plan 2) stays on the account*'
        $guest = @($recs | Where-Object Tag -eq 'GUEST_REVIEW')[0]
        script:Assert-Held $guest
        $guest.Text | Should -Not -Match 'books the remaining|stays on the account'
        $rest = ($ctx.AnnualCost - [math]::Round(12 * (ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'EXCHANGESTANDARD')), 2) - 40.80d).ToString('N2', [cultureinfo]::InvariantCulture)
        $guest.Text | Should -BeLikeExactly "*$($script:sCovered) $($script:verify) The proposed change would otherwise save about $([char]0x20AC)$rest/yr -- shown for comparison only and not booked here. The figure above excludes the $([char]0x20AC)40.80/yr*"
        (ConvertTo-StableDecimal (script:Get-DlpRow $ctx $recs).'Estimated Annual Savings (EUR)') | Should -Be 40.80d
        # Control: on a clear read the guest card does book beside the swap.
        $clearRecs = @(Invoke-Scenarios $script:all (script:New-DlpGuestCtx -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE')) (script:New-DlpTenant))
        @($clearRecs | Where-Object Tag -eq 'GUEST_REVIEW')[0].Savings | Should -BeGreaterThan 0
    }
}

Describe 'Exchange DLP right through the whole scenario set, the row and the plan' {
    BeforeAll {
        function script:Get-Chain($Ctx, $Tenant) {
            $recs = @(Invoke-Scenarios $script:all $Ctx $Tenant)
            @{ Recs = $recs; Row = (script:Get-DlpRow $Ctx $recs) }
        }
        function script:Get-ChainPlan($Row) {
            $csv = @(@($Row) | ConvertTo-Csv -NoTypeInformation | ConvertFrom-Csv)
            Build-RemediationPlan -UserRows $csv -ActionData $script:actions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:sku
        }
        function script:Get-Money($Chain) {
            $Chain.Row.'Estimated Annual Savings (EUR)' | Should -Not -BeNullOrEmpty
            ConvertTo-StableDecimal $Chain.Row.'Estimated Annual Savings (EUR)'
        }
    }
    It 'books <Clear> clear and 0 under enforced cover for the <Name> mailbox' -ForEach @(
        @{ Name = 'active'; Silent = $false; Legacy = $false; Clear = 40.80d }
        @{ Name = 'silent'; Silent = $true; Legacy = $false; Clear = 40.80d }
        @{ Name = 'legacy-protocol'; Silent = $false; Legacy = $true; Clear = 40.80d }
    ) {
        $clearChain = script:Get-Chain (script:New-DlpCtx -Silent:$Silent -Legacy:$Legacy) (script:New-DlpTenant)
        $covered = script:Get-Chain (script:New-DlpCtx -Silent:$Silent -Legacy:$Legacy) (script:New-DlpTenant -Compliance (script:New-CoveredData))
        script:Get-Money $clearChain | Should -Be $Clear
        script:Get-Money $covered | Should -Be ([decimal]0)
        @($covered.Recs | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0
        @($covered.Recs | Where-Object { $_.Tag -in 'EXO_RIGHTSIZE', 'EXO_SHELFWARE', 'LEGACY_SERVICE' -and $_.Metadata['RemediationIneligible'] -ne $true }).Count | Should -Be 0
    }
    It 'files no package for the blocked <Name> mailbox after the CSV round trip' -ForEach @(
        @{ Name = 'active'; Silent = $false; Legacy = $false }
        @{ Name = 'silent'; Silent = $true; Legacy = $false }
        @{ Name = 'legacy-protocol'; Silent = $false; Legacy = $true }
    ) {
        $covered = script:Get-Chain (script:New-DlpCtx -Silent:$Silent -Legacy:$Legacy) (script:New-DlpTenant -Compliance (script:New-CoveredData))
        $plan = script:Get-ChainPlan $covered.Row
        @($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_ }).Count | Should -Be 0
        # Control: the same mailbox on a confirmed clear read does file a package.
        $clearChain = script:Get-Chain (script:New-DlpCtx -Silent:$Silent -Legacy:$Legacy) (script:New-DlpTenant)
        @((script:Get-ChainPlan $clearChain.Row).Phases | ForEach-Object { $_.Packages } | Where-Object { $_ }).Count | Should -Be 1
    }
    It 'keeps the silent mailbox removal when only the Plan 1 price is missing and DLP is clear' {
        $p = $script:sku.MonthlyPrices; $had = $p.ContainsKey('EXCHANGESTANDARD'); $old = $p['EXCHANGESTANDARD']
        try {
            [void]$p.Remove('EXCHANGESTANDARD')
            script:Get-Money (script:Get-Chain (script:New-DlpCtx -Silent) (script:New-DlpTenant)) | Should -Be 82.80d
        } finally { if ($had) { $p['EXCHANGESTANDARD'] = $old } }
    }
}

Describe '120 with each surviving licence, in each state of its assignment' {
    It 'reads <Sku> with <State> as <Money>' -ForEach @(
        foreach ($sku in 'SHAREPOINTENTERPRISE', 'WACONEDRIVEENTERPRISE') {
            @{ Sku = $sku; State = 'every plan on'; Money = 40.80d }
            @{ Sku = $sku; State = 'a plan switched off'; Money = 0d }
            @{ Sku = $sku; State = 'no switched-off-plan evidence'; Money = 0d }
            @{ Sku = $sku; State = 'only the per-user plan map'; Money = 0d }
            @{ Sku = $sku; State = 'only the per-licence plan map'; Money = 0d }
            @{ Sku = $sku; State = 'an earlier priced claim'; Money = 0d }
        }
    ) {
        $off = @{}
        if ($State -eq 'a plan switched off') { $off = @{ $script:upn = @{ $Sku = @($Sku) } } }
        $t = script:New-DlpTenant -Compliance (script:New-CoveredData) -OffTokens $off -NoOffMaps:($State -eq 'no switched-off-plan evidence')
        if ($State -eq 'only the per-user plan map') { $t.Remove('UserLicenseOffTokensMap') }
        if ($State -eq 'only the per-licence plan map') { $t.Remove('UserDisabledPlansMap') }
        $priors = @{}
        if ($State -eq 'an earlier priced claim') {
            $rec = [Recommendation]::new(); $rec.Tag = 'DUPLICATE'; $rec.Savings = 1; $rec.Metadata.FlaggedSkus = [string[]]@($Sku)
            $priors = @{ DUPLICATE = @($rec) }
        }
        $ctx = script:New-DlpCtx -Skus @('EXCHANGEENTERPRISE', $Sku)
        $r = @(& $script:s120.Evaluate $ctx $priors $t)
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be $Money
        [bool]$r[0].Metadata['RemediationIneligible'] | Should -Be ($Money -eq 0)
    }
    It 'still exits for a suite holder, whatever the DLP read says' {
        $t = script:New-DlpTenant -Compliance (script:New-CoveredData)
        @(script:Invoke-DlpScenario $script:s120 (script:New-DlpCtx -Skus @('SPE_E3', 'EXCHANGEENTERPRISE')) $t).Count | Should -Be 0
    }
}

Describe 'Scenario 256 in the ordered set (reachability control)' {
    BeforeAll {
        # 256 needs an email-only seat on a run whose Teams device and apps reports were read.
        function script:Get-256($Skus, $Data) {
            $ctx = script:New-DlpCtx -Skus $Skus
            $ctx.ActiveUser = 'row'; $ctx.HasAnyActivity = $true; $ctx.EmailTotal = 20; $ctx.EmailSend = 10; $ctx.EmailReceive = 10
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $t = script:New-DlpTenant -Compliance $Data
            $t.AvailableData = @('ActivityData', 'EmailAppUsageData', 'TeamsDeviceData', 'M365AppUsageData', 'ActivationsData')
            @(Invoke-Scenarios $script:all $ctx $t)
        }
    }
    It 'books an email-only <Sku> seat the same, clear or covered (it never held the right)' -ForEach @(
        @{ Sku = 'STANDARDPACK' }
    ) {
        $money = foreach ($data in @((script:New-DlpData), (script:New-CoveredData))) {
            (script:Get-256 @($Sku) $data | Where-Object Tag -eq 'EXO_ONLY_DOWNGRADE' | ForEach-Object { "$($_.Tag)=$($_.Savings)" }) -join ';'
        }
        $money[0] | Should -Match '^EXO_ONLY_DOWNGRADE=[1-9]'
        $money[1] | Should -BeExactly $money[0]
    }
    It 'does not reach a standalone Plan 2 mailbox on the same run, clear or covered' {
        foreach ($data in @((script:New-DlpData), (script:New-CoveredData))) {
            @(script:Get-256 @('EXCHANGEENTERPRISE') $data | Where-Object Tag -eq 'EXO_ONLY_DOWNGRADE').Count | Should -Be 0
        }
    }
}

Describe 'A blocked Exchange DLP card after a CSV export and re-import' {
    BeforeAll {
        function script:Get-ExportedRows($Row, [string]$ProfileName) {
            $old = $env:LOA_OUTPUT_PROFILE
            try {
                if ($ProfileName -eq 'Secure') { $env:LOA_OUTPUT_PROFILE = 'Secure' } else { Remove-Item Env:LOA_OUTPUT_PROFILE -ErrorAction Ignore }
                $folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
                $path = Export-LicenseOptimizationCsv -Rows @($Row) -OutputFolder $folder -Timestamp '20260101_000000' 6>$null
                @(Import-Csv -LiteralPath $path)
            } finally {
                if ($null -eq $old) { Remove-Item Env:LOA_OUTPUT_PROFILE -ErrorAction Ignore } else { $env:LOA_OUTPUT_PROFILE = $old }
            }
        }
        function script:Get-ExportPlan($Rows) {
            Build-RemediationPlan -UserRows $Rows -ActionData $script:actions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:sku
        }
    }
    It '<ProfileName> output: the independent <Kind> earner is filed alone and the blocked downgrade is not' -ForEach @(
        @{ ProfileName = 'Standard'; Kind = 'mapped' }
        @{ ProfileName = 'Secure'; Kind = 'mapped' }
        @{ ProfileName = 'Standard'; Kind = 'unmapped' }
        @{ ProfileName = 'Secure'; Kind = 'unmapped' }
    ) {
        $ctx = script:New-DlpCtx
        $blocked = @(script:Invoke-DlpScenario $script:s120 $ctx (script:New-DlpTenant -Compliance (script:New-CoveredData)))
        $other = [Recommendation]::new()
        $other.Tag = if ($Kind -eq 'mapped') { 'DUPLICATE' } else { 'ZZ_SYNTHETIC_UNMAPPED' }
        $other.Category = 'Synthetic'; $other.Text = 'Synthetic independent finding.'; $other.Savings = 12; $other.Tier = 2; $other.Confidence = 'High'; $other.Priority = 70
        $row = script:Get-DlpRow $ctx (@($other) + $blocked)
        $rows = script:Get-ExportedRows $row $ProfileName
        $rows[0].'Remediation Ineligible Tags' | Should -BeExactly 'EXO_RIGHTSIZE'
        $rows[0].'Estimated Annual Savings (EUR)' | Should -BeExactly '12'
        $plan = script:Get-ExportPlan $rows
        $packages = @($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_ })
        $unplanned = @($plan.Unplanned | Where-Object { $_ })
        @($packages | Where-Object { $_.Tags -contains 'EXO_RIGHTSIZE' }).Count | Should -Be 0
        @($unplanned | Where-Object { $_.Tag -eq 'EXO_RIGHTSIZE' }).Count | Should -Be 0
        if ($Kind -eq 'mapped') {
            $packages.Count | Should -Be 1
            ($packages[0].Tags -join ',') | Should -BeExactly 'DUPLICATE'
            $packages[0].SavingsEUR | Should -Be 12d
        } else {
            $packages.Count | Should -Be 0
            $unplanned.Count | Should -Be 1
            $unplanned[0].Tag | Should -BeExactly 'ZZ_SYNTHETIC_UNMAPPED'
            $unplanned[0].SavingsEUR | Should -Be 12d
        }
    }
}

Describe 'Exchange DLP identity joins' {
    It 'reads a concealed account name as unknown membership, never as excluded or not covered' -ForEach @(
        @{ Side = 'In' }
        @{ Side = 'Ex' }
    ) {
        $groups = @{ $script:groupA = (script:New-DlpGroup -Direct @($script:upn)) }
        $entry = script:New-DlpGroupEntry $script:groupA
        $policy = if ($Side -eq 'In') { script:New-DlpPolicy -MemberOf @($entry) } else { script:New-DlpPolicy -MemberOfException @($entry) }
        $ctx = script:New-DlpCtx; $ctx.UPN = '0123456789ABCDEF0123456789ABCDEF'
        $cover = Get-LoaExchangeDlpCover -Ctx $ctx -Tenant (script:New-DlpTenant -Compliance (script:New-DlpData -Policies @($policy) -Groups $groups))
        $cover.State | Should -Be 'Unknown'
    }
}

Describe '260 and 285 on the corrected DLP read flag' {
    BeforeAll {
        $script:s260 = $script:all | Where-Object Tag -eq 'BIZ_PREMIUM_WASTE'
        $script:s285 = $script:all | Where-Object Tag -eq 'PURVIEW_UNDERUTILIZED'
        function script:New-PostureData {
            param([int]$Count, [bool]$Loaded, [bool]$E3 = $false)
            @{ Loaded = $true; HasAnyPurviewConfig = ($Count -gt 0); DlpPoliciesLoaded = $Loaded; SensitivityLabelsLoaded = $true; RetentionPoliciesLoaded = $true
               DlpPolicyCount = $Count; DlpHasE3Coverage = $E3; DlpHasE5Coverage = $false; DlpHasE3Any = ($Count -gt 0); DlpHasE5Any = $false
               DlpE3Workloads = 'Exchange'; DlpE5ScopedWorkloads = ''; DlpE3ScopedWorkloads = 'Exchange'; DlpUserScope = @{}; DlpGroupScopeCount = 0 }
        }
        function script:Get-285($Data) {
            $ctx = script:New-DlpCtx -Skus @('SPE_E5')
            $ctx.Capabilities = @{ eDiscoveryPremium = $true; AuditPremium = $true; InsiderRisk = $true }
            @(script:Invoke-DlpScenario $script:s285 $ctx (script:New-DlpTenant -Compliance $Data) ) + @()
        }
        function script:Get-285Cards($Data) {
            $ctx = script:New-DlpCtx -Skus @('SPE_E5')
            $ctx.Capabilities = @{ eDiscoveryPremium = $true; AuditPremium = $true; InsiderRisk = $true }
            @(Invoke-Scenarios @($script:s285) $ctx (script:New-DlpTenant -Compliance $Data))
        }
        function script:Get-260Purview($Data) {
            $ctx = script:New-DlpCtx -Skus @('SPB', 'M365_PURVIEW_SUITE_BUSINESS')
            $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
            $t = script:New-DlpTenant -Compliance $Data; $t.ManagedDevicesLoaded = $true
            @(Invoke-Scenarios @($script:s260) $ctx $t | Where-Object { $_.Tag -like 'BIZ_PURVIEW*' })
        }
    }
    It '285 names a complete empty read as 0 DLP and a refused read as unmeasured' {
        (script:Get-285Cards (script:New-PostureData -Count 0 -Loaded $true))[0].Text | Should -BeLike '*(0 DLP, 0 labels, 0 retention)*'
        $denied = (script:Get-285Cards (script:New-PostureData -Count 0 -Loaded $false))[0].Text
        $denied | Should -BeLike '*(DLP unmeasured, 0 labels, 0 retention)*'
        $denied | Should -Not -BeLike '*0 DLP,*'
    }
    It '285 names the observed premium scope beside an account in an E3-level policy: <Scope>' -ForEach @(
        @{ Scope = 'none'; Workloads = ''
            Tail = '; neither is currently detected.' }
        @{ Scope = 'Teams chat'; Workloads = 'Teams Chat'
            Tail = ' tenant-wide is what would justify the E5 Compliance premium. A DLP policy targets Teams chat for some users.' }
        @{ Scope = 'endpoints'; Workloads = 'Endpoint DLP'
            Tail = ' tenant-wide is what would justify the E5 Compliance premium. A DLP policy targets Endpoint DLP for some users.' }
        @{ Scope = 'both'; Workloads = 'Endpoint DLP, Teams Chat'
            Tail = ' tenant-wide is what would justify the E5 Compliance premium. A DLP policy targets Teams chat for some users. A DLP policy targets Endpoint DLP for some users.' }
    ) {
        $data = script:New-PostureData -Count 2 -Loaded $true -E3 $true
        $data.DlpE5ScopedWorkloads = $Workloads; $data.DlpHasE5Any = [bool]$Workloads
        $held = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$held.Add('OneDrive')
        $data.DlpUserScope = @{ $script:upn = @{ Policies = @('Synthetic policy'); Workloads = $held } }
        $cards = @(script:Get-285Cards $data)
        $cards.Count | Should -Be 1
        $cards[0].Tag | Should -Be 'PURVIEW_DLP_SCOPE'
        $lead = 'User is in scope of DLP policies (Synthetic policy) covering OneDrive. Tenant-wide DLP covers only E3-level workloads (Exchange/SharePoint/OneDrive) -- deploying Teams Chat or Endpoint DLP (E5-exclusive)'
        $middle = if ($Workloads) { '' } else { ' is what would justify the E5 Compliance premium' }
        $cards[0].Text | Should -BeLikeExactly "$lead$middle$Tail*"
    }
    It '285 states no absence from a partly read policy list (<Shape>)' -ForEach @(
        @{ Shape = 'tenant-wide E3'; E3 = $true }
        @{ Shape = 'scoped only'; E3 = $false }
    ) {
        # Control: the same list read whole still reports it.
        (script:Get-285Cards (script:New-PostureData -Count 1 -Loaded $true -E3 $E3)).Count | Should -Be 1
        (script:Get-285Cards (script:New-PostureData -Count 1 -Loaded $false -E3 $E3)).Count | Should -Be 0
    }
    It '260 books the unused add-on only on a complete empty read' {
        $whole = script:Get-260Purview (script:New-PostureData -Count 0 -Loaded $true)
        $whole[0].Tag | Should -Be 'BIZ_PURVIEW_WASTE'; $whole[0].Savings | Should -BeGreaterThan 0
        $denied = script:Get-260Purview (script:New-PostureData -Count 0 -Loaded $false)
        $denied[0].Savings | Should -Be 0; $denied[0].Confidence | Should -Be 'Review'
        $denied[0].Text | Should -Not -Match '0 DLP policies'
    }
    It '260 does not say premium DLP is missing when the list was only partly read' {
        $whole = (script:Get-260Purview (script:New-PostureData -Count 1 -Loaded $true -E3 $true))[0].Text
        $whole | Should -BeLike '*While basic DLP exists, premium Teams/Endpoint DLP is not deployed.*'
        $partial = (script:Get-260Purview (script:New-PostureData -Count 1 -Loaded $false -E3 $true))[0].Text
        $partial | Should -BeLikeExactly '*The audit read only part of the DLP policy list and could not confirm whether premium Teams or Endpoint DLP is deployed.*'
        $partial | Should -Not -BeLike '*is not deployed*'
        $partial | Should -Not -BeLike '*could not be measured*'
    }
    It '260 says DLP policies could not be measured only where no policy was read' {
        $data = script:New-PostureData -Count 0 -Loaded $false; $data.HasAnyPurviewConfig = $true
        $text = (script:Get-260Purview $data)[0].Text
        $text | Should -BeLikeExactly '*DLP policies could not be measured this run, so premium Teams/Endpoint DLP deployment is not established.*'
        $text | Should -Not -BeLike '*read only part*'
    }
    It '260 writes no premium DLP review where the list shows a tenant-wide premium policy (<Read> list)' -ForEach @(
        @{ Read = 'whole'; Loaded = $true }
        @{ Read = 'partly read'; Loaded = $false }
    ) {
        $data = script:New-PostureData -Count 1 -Loaded $Loaded -E3 $true
        $data.DlpHasE5Any = $true; $data.DlpHasE5Coverage = $true; $data.DlpE5ScopedWorkloads = 'Teams Chat'
        @(script:Get-260Purview $data).Count | Should -Be 0
    }
    It '260 reports the observed scope of a limited premium policy: <Scope> on a <Read> list' -ForEach @(
        foreach ($list in @(@{ Read = 'whole'; Loaded = $true }, @{ Read = 'partly read'; Loaded = $false })) {
            @{ Read = $list.Read; Loaded = $list.Loaded; Scope = 'Teams chat'; Workloads = 'Teams Chat'
                Sentences = 'A DLP policy targets Teams chat for some users.' }
            @{ Read = $list.Read; Loaded = $list.Loaded; Scope = 'endpoints'; Workloads = 'Endpoint DLP'
                Sentences = 'A DLP policy targets Endpoint DLP for some users.' }
            @{ Read = $list.Read; Loaded = $list.Loaded; Scope = 'both'; Workloads = 'Endpoint DLP, Teams Chat'
                Sentences = 'A DLP policy targets Teams chat for some users. A DLP policy targets Endpoint DLP for some users.' }
        }
    ) {
        $data = script:New-PostureData -Count 1 -Loaded $Loaded -E3 $true
        $data.DlpHasE5Any = $true; $data.DlpE5ScopedWorkloads = $Workloads
        $cards = @(script:Get-260Purview $data)
        $cards.Count | Should -Be 1
        $cards[0].Tag | Should -Be 'BIZ_PURVIEW_REVIEW'
        $cards[0].Savings | Should -Be 0
        $cards[0].Confidence | Should -Be 'Review'
        $cards[0].Tier | Should -Be 2
        $unknown = if ($Loaded) { '' } else { ' The audit read only part of the policy list, so additional coverage is unknown.' }
        # Pinned from the price to the advice, so no other deployment sentence can sit between them.
        $cards[0].Text | Should -BeLikeExactly "*/mo). $Sentences$unknown Before removing to save costs, *"
    }
}

Describe 'Exchange DLP from the collector to the remediation plan' {
    # The seat sweep hands every scenario a ready-made context, so it never runs the collector. Here the
    # production collector reads synthetic service objects and its result travels the whole way: scenarios,
    # row, CSV export, re-import, remediation plan.
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ComplianceCollection.psm1" -Force -DisableNameChecking
        function script:Get-CollectedPosture([string]$Read) {
            InModuleScope ComplianceCollection -Parameters @{ Read = $Read; GroupId = $script:groupA; Upn = $script:upn } {
                param($Read, $GroupId, $Upn)
                # Advanced-function stubs, so -ErrorAction and -ErrorVariable reach the mocks.
                function Get-MgOrganization { [CmdletBinding()] param() }
                function Get-MgUser { [CmdletBinding()] param([switch]$All, $Property) }
                function Get-MgGroup { [CmdletBinding()] param($Filter, $Search, $Top, $Property, $ConsistencyLevel) }
                function Get-MgGroupMember { [CmdletBinding()] param($GroupId, [switch]$All, $Property) }
                function Get-MgGroupTransitiveMember { [CmdletBinding()] param($GroupId, [switch]$All) }
                function Connect-IPPSSession { [CmdletBinding()] param($AppId, $CertificateThumbPrint, $Organization, [switch]$ShowBanner) }
                function Get-DlpCompliancePolicy { [CmdletBinding()] param() }
                function Get-Label { [CmdletBinding()] param() }
                function Get-RetentionCompliancePolicy { [CmdletBinding()] param() }

                $all = [pscustomobject]@{ Name = 'All' }
                $all | Add-Member -MemberType ScriptMethod -Name ToString -Value { 'All' } -Force
                $member = @{ ExternalDirectoryObjectId = $GroupId; RecipientTypeDetails = 'MailUniversalDistributionGroup' } | ConvertTo-Json -Compress
                # Assigned one by one: an empty list handed back by a scriptblock or an if expression arrives as nothing.
                $raw = [pscustomobject]@{
                    Name = 'Synthetic policy'; Mode = 'Enable'; Priority = 0; Enabled = $true; Workload = 'Exchange'
                    ExchangeLocation = [System.Collections.ArrayList]@($all)
                    ExchangeSender = [System.Collections.ArrayList]@(); ExchangeSenderException = [System.Collections.ArrayList]@()
                    ExchangeSenderMemberOf = [System.Collections.ArrayList]@()
                    ExchangeSenderMemberOfException = [System.Collections.ArrayList]@()
                    ExchangeAdaptiveScopes = [System.Collections.ArrayList]@(); ExchangeAdaptiveScopesException = [System.Collections.ArrayList]@()
                    PolicyRBACScopes = [System.Collections.ArrayList]@()
                }
                if ($Read -like 'group*') { [void]$raw.ExchangeSenderMemberOf.Add($member) }
                # An All entry narrowed, or left unresolved, on the sender side.
                if ($Read -match '^sender(-sp)?$') { [void]$raw.ExchangeSender.Add('other@test.invalid') }
                if ($Read -eq 'sender-except') { [void]$raw.ExchangeSenderException.Add('other@test.invalid') }
                if ($Read -eq 'except-group-self') { [void]$raw.ExchangeSenderMemberOfException.Add($member) }
                if ($Read -eq 'adaptive') { [void]$raw.ExchangeAdaptiveScopes.Add('Synthetic scope') }
                if ($Read -eq 'adaptive-except') { [void]$raw.ExchangeAdaptiveScopesException.Add('Synthetic scope') }
                if ($Read -eq 'no-selector') { $raw.PSObject.Properties.Remove('ExchangeSender') }
                if ($Read -eq 'two-entries') { [void]$raw.ExchangeLocation.Add('other@test.invalid') }
                # Exchange on one named recipient, with no All entry at all.
                if ($Read -eq 'exchange-some') { $raw.ExchangeLocation.Clear(); [void]$raw.ExchangeLocation.Add('other@test.invalid') }
                if ($Read -eq 'rbac') { [void]$raw.PolicyRBACScopes.Add('Synthetic unit') }
                # Another workload's location, with every setting that can narrow it. An All entry is an object, as
                # the service hands it back. SharePoint and OneDrive reads carry no Exchange location of their own.
                $prefixes = @{ sp = 'SharePoint'; od = 'OneDrive'; teams = 'Teams'; endpoint = 'EndpointDlp' }
                # An account read as "me", alone or beside another location, is named by the Exchange location.
                if ($Read -match '^me($|\+)') { $raw.ExchangeLocation.Clear(); [void]$raw.ExchangeLocation.Add($Upn) }
                $spec = $Read -replace '^me\+', ''
                $other = if ($Read -eq 'sender-sp') { 'sp', 'all' } elseif ($spec -match '^(sp|od|teams|endpoint)-(.+)$') { $Matches[1], $Matches[2] }
                if ($other) {
                    $short, $kind = $other
                    $prefix = $prefixes[$short]
                    if ($short -in 'sp', 'od' -and $Read -ne 'sender-sp') { $raw.ExchangeLocation.Clear() }
                    $named = [pscustomobject]@{ Name = 'Finance' }
                    $named | Add-Member -MemberType ScriptMethod -Name ToString -Value { 'Finance' } -Force
                    $entry = switch ($kind) { 'some' { $named } 'me' { $Upn } default { $all } }
                    $raw | Add-Member -NotePropertyName "${prefix}Location" -NotePropertyValue ([System.Collections.ArrayList]@($entry))
                    $selectors = @("${prefix}LocationException", "${prefix}AdaptiveScopes", "${prefix}AdaptiveScopesException")
                    if ($short -eq 'od') { $selectors += 'OneDriveSharedBy', 'OneDriveSharedByMemberOf', 'ExceptIfOneDriveSharedBy', 'ExceptIfOneDriveSharedByMemberOf' }
                    foreach ($name in $selectors) { $raw | Add-Member -NotePropertyName $name -NotePropertyValue ([System.Collections.ArrayList]@()) }
                    $narrowed = @{ 'except' = "${prefix}LocationException"; 'adaptive' = "${prefix}AdaptiveScopes"
                        'adaptive-except' = "${prefix}AdaptiveScopesException"; 'rbac' = 'PolicyRBACScopes'
                        'shared-by' = 'OneDriveSharedBy'; 'shared-by-me' = 'OneDriveSharedBy'
                        'shared-group' = 'OneDriveSharedByMemberOf'; 'not-shared-by' = 'ExceptIfOneDriveSharedBy'
                        'not-shared-group' = 'ExceptIfOneDriveSharedByMemberOf' }[$kind]
                    if ($narrowed) { [void]$raw.$narrowed.Add($(if ($kind -eq 'shared-by-me') { $Upn } else { 'other@test.invalid' })) }
                    if ($kind -eq 'no-selector') { $raw.PSObject.Properties.Remove("${prefix}LocationException") }
                    if ($kind -eq 'two-entries') { [void]$raw."${prefix}Location".Add('other@test.invalid') }
                }
                $accountId = 'u-1'
                Reset-LoaGroupMembershipState -Access Granted
                $memberId = if ($Read -eq 'group-other') { 'u-2' } else { 'u-1' }
                Mock Get-MgOrganization { [pscustomobject]@{ VerifiedDomains = @([pscustomobject]@{ Name = 'contoso.onmicrosoft.com'; IsInitial = $true }) } }
                Mock Connect-IPPSSession { }
                Mock Get-Label { }
                Mock Get-RetentionCompliancePolicy { }
                Mock Get-MgUser { [pscustomobject]@{ Id = $accountId; UserPrincipalName = $Upn; DisplayName = 'One' }
                    [pscustomobject]@{ Id = 'u-2'; UserPrincipalName = 'two@test.invalid'; DisplayName = 'Two' } }
                Mock Get-MgGroupMember { [pscustomobject]@{ Id = $memberId } }
                Mock Get-MgGroupTransitiveMember { [pscustomobject]@{ Id = $memberId } }
                if ($Read -eq 'group-hidden') {
                    Reset-LoaGroupMembershipState -Access Missing
                    Set-LoaGroupVisibility @{Id=$GroupId;Visibility='HiddenMembership'}
                    Mock Get-MgGroupMember {}
                    Mock Get-MgGroupTransitiveMember {}
                }
                switch ($Read) {
                    'empty'   { Mock Get-DlpCompliancePolicy { } }
                    'broken'  { Mock Get-DlpCompliancePolicy { Write-Error 'the service returned nothing' } }
                    'denied'  { Mock Get-DlpCompliancePolicy { Write-Error -Message 'no' -Category PermissionDenied } }
                    default   { Mock Get-DlpCompliancePolicy { $raw } }
                }
                $cs = @{ ClientId = 'c'; TenantId = 't'; CertificateThumbprint = 'x' }
                if ($Read -eq 'skipped') { Get-CompliancePosture -ConnectionState $cs -SkipCompliance -WarningAction SilentlyContinue 6>$null }
                else { Get-CompliancePosture -ConnectionState $cs -WarningAction SilentlyContinue 6>$null }
            }
        }
        function script:Get-Pipeline([string]$Read, [string]$ProfileName) {
            $ctx = script:New-DlpCtx
            $chain = script:Get-PipelineChain $ctx (script:New-DlpTenant -Compliance (script:Get-CollectedPosture $Read))
            $old = $env:LOA_OUTPUT_PROFILE
            try {
                if ($ProfileName -eq 'Secure') { $env:LOA_OUTPUT_PROFILE = 'Secure' } else { Remove-Item Env:LOA_OUTPUT_PROFILE -ErrorAction Ignore }
                $folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
                $path = Export-LicenseOptimizationCsv -Rows @($chain.Row) -OutputFolder $folder -Timestamp '20260101_000000' 6>$null
                $rows = @(Import-Csv -LiteralPath $path)
            } finally {
                if ($null -eq $old) { Remove-Item Env:LOA_OUTPUT_PROFILE -ErrorAction Ignore } else { $env:LOA_OUTPUT_PROFILE = $old }
            }
            $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:sku
            @{ Recs = $chain.Recs; Rows = $rows; Packages = @($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_ }) }
        }
        function script:Get-PipelineChain($Ctx, $Tenant) {
            $recs = @(Invoke-Scenarios $script:all $Ctx $Tenant)
            @{ Recs = $recs; Row = (script:Get-DlpRow $Ctx $recs) }
        }
        # An active Microsoft 365 E5 account with chat use, through the whole scenario set.
        function script:Get-Collected285($Posture) {
            $ctx = script:New-DlpCtx -Skus @('SPE_E5')
            $ctx.Capabilities = @{ eDiscoveryPremium = $true; AuditPremium = $true; InsiderRisk = $true }
            $ctx.TeamsChatMsg = 12; $ctx.TeamsTotal = 12
            @(Invoke-Scenarios $script:all $ctx (script:New-DlpTenant -Compliance $Posture) | Where-Object Tag -like 'PURVIEW*')
        }
        function script:Get-Collected260($Posture) {
            $ctx = script:New-DlpCtx -Skus @('SPB', 'M365_PURVIEW_SUITE_BUSINESS')
            $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
            $tenant = script:New-DlpTenant -Compliance $Posture; $tenant.ManagedDevicesLoaded = $true
            $s260 = $script:all | Where-Object Tag -eq 'BIZ_PREMIUM_WASTE'
            @(Invoke-Scenarios @($s260) $ctx $tenant | Where-Object Tag -eq 'BIZ_PURVIEW_REVIEW')
        }
    }
    It '<ProfileName> output: a <Read> read books <Money> and files <Packages> package(s)' -ForEach @(
        foreach ($profileName in 'Standard', 'Secure') {
            @{ ProfileName = $profileName; Read = 'empty'; Money = '40.80'; Packages = 1; Sentence = '' }
            @{ ProfileName = $profileName; Read = 'group-hidden'; Money = '0'; Packages = 0; Sentence = 'The audit could not determine whether an Exchange data loss prevention policy covers this mailbox.' }
            @{ ProfileName = $profileName; Read = 'group-other'; Money = '40.80'; Packages = 1; Sentence = '' }
            @{ ProfileName = $profileName; Read = 'all'; Money = '0'; Packages = 0; Sentence = 'An Exchange data loss prevention policy covers this mailbox.' }
            @{ ProfileName = $profileName; Read = 'group-member'; Money = '0'; Packages = 0; Sentence = 'An Exchange data loss prevention policy covers this mailbox.' }
            @{ ProfileName = $profileName; Read = 'broken'; Money = '0'; Packages = 0; Sentence = 'The audit could not determine whether an Exchange data loss prevention policy covers this mailbox.' }
            @{ ProfileName = $profileName; Read = 'denied'; Money = '0'; Packages = 0; Sentence = 'The audit could not verify Exchange data loss prevention coverage because access to the policy read was denied.' }
            @{ ProfileName = $profileName; Read = 'skipped'; Money = '0'; Packages = 0; Sentence = 'Exchange data loss prevention coverage was not checked in this run.' }
        }
    ) {
        $r = script:Get-Pipeline $Read $ProfileName
        $r.Rows.Count | Should -Be 1
        $r.Rows[0].'Estimated Annual Savings (EUR)' | Should -BeExactly $Money
        $r.Packages.Count | Should -Be $Packages
        $card = @($r.Recs | Where-Object Tag -eq 'EXO_RIGHTSIZE')
        $card.Count | Should -Be 1
        if ($Sentence) {
            $card[0].Text | Should -BeLikeExactly "*$Sentence*"
            $card[0].Text | Should -BeLikeExactly "*$($script:verify)*"
        } else {
            $card[0].Text | Should -Not -BeLike '*data loss prevention*'
        }
    }
    It 'reads a <Read> premium location as tenant-wide <Wide>, and 260 writes <Cards> review card(s)' -ForEach @(
        @{ Read = 'teams-all'; Wide = $true; Cards = 0; Sentence = '' }
        @{ Read = 'teams-some'; Wide = $false; Cards = 1; Sentence = 'A DLP policy targets Teams chat for some users.' }
        @{ Read = 'endpoint-all'; Wide = $true; Cards = 0; Sentence = '' }
        @{ Read = 'endpoint-some'; Wide = $false; Cards = 1; Sentence = 'A DLP policy targets Endpoint DLP for some users.' }
        @{ Read = 'teams-except'; Wide = $false; Cards = 1; Sentence = 'A DLP policy targets Teams chat for some users.' }
        @{ Read = 'teams-adaptive'; Wide = $false; Cards = 1; Sentence = 'A DLP policy targets Teams chat for some users.' }
        @{ Read = 'teams-adaptive-except'; Wide = $false; Cards = 1; Sentence = 'A DLP policy targets Teams chat for some users.' }
        @{ Read = 'teams-rbac'; Wide = $false; Cards = 1; Sentence = 'A DLP policy targets Teams chat for some users.' }
        @{ Read = 'teams-no-selector'; Wide = $false; Cards = 1; Sentence = 'A DLP policy is configured to target Teams chat. The audit could not establish its full scope.' }
        @{ Read = 'teams-two-entries'; Wide = $false; Cards = 1; Sentence = 'A DLP policy is configured to target Teams chat. The audit could not establish its full scope.' }
        @{ Read = 'endpoint-except'; Wide = $false; Cards = 1; Sentence = 'A DLP policy targets Endpoint DLP for some users.' }
        @{ Read = 'endpoint-adaptive'; Wide = $false; Cards = 1; Sentence = 'A DLP policy targets Endpoint DLP for some users.' }
        @{ Read = 'endpoint-adaptive-except'; Wide = $false; Cards = 1; Sentence = 'A DLP policy targets Endpoint DLP for some users.' }
        @{ Read = 'endpoint-rbac'; Wide = $false; Cards = 1; Sentence = 'A DLP policy targets Endpoint DLP for some users.' }
        @{ Read = 'endpoint-no-selector'; Wide = $false; Cards = 1; Sentence = 'A DLP policy is configured to target Endpoint DLP. The audit could not establish its full scope.' }
        @{ Read = 'endpoint-two-entries'; Wide = $false; Cards = 1; Sentence = 'A DLP policy is configured to target Endpoint DLP. The audit could not establish its full scope.' }
    ) {
        $posture = script:Get-CollectedPosture $Read
        $posture.DlpHasE5Any | Should -BeTrue
        $posture.DlpHasE5Coverage | Should -Be $Wide
        $review = @(script:Get-Collected260 $posture)
        $review.Count | Should -Be $Cards
        if ($Sentence) { $review[0].Text | Should -BeLikeExactly "*$Sentence*" }
    }
    It 'reads a <Read> read as tenant-wide E3 coverage <Wide> for "<Named>"' -ForEach @(
        @{ Read = 'all';               Wide = $true;  Named = 'Exchange' }
        @{ Read = 'teams-some';        Wide = $true;  Named = 'Exchange' }
        @{ Read = 'sp-all';            Wide = $true;  Named = 'SharePoint' }
        @{ Read = 'od-all';            Wide = $true;  Named = 'OneDrive' }
        @{ Read = 'sender-sp';         Wide = $true;  Named = 'SharePoint' }
        @{ Read = 'sender';            Wide = $false; Named = '' }
        @{ Read = 'sender-except';     Wide = $false; Named = '' }
        @{ Read = 'group-member';      Wide = $false; Named = '' }
        @{ Read = 'group-other';       Wide = $false; Named = '' }
        @{ Read = 'except-group-self'; Wide = $false; Named = '' }
        @{ Read = 'adaptive';          Wide = $false; Named = '' }
        @{ Read = 'adaptive-except';   Wide = $false; Named = '' }
        @{ Read = 'no-selector';       Wide = $false; Named = '' }
        @{ Read = 'two-entries';       Wide = $false; Named = '' }
        @{ Read = 'exchange-some';     Wide = $false; Named = '' }
        @{ Read = 'rbac';                Wide = $false; Named = '' }
        @{ Read = 'od-shared-by';        Wide = $false; Named = '' }
        @{ Read = 'od-shared-by-me';     Wide = $false; Named = '' }
        @{ Read = 'od-shared-group';     Wide = $false; Named = '' }
        @{ Read = 'od-not-shared-by';    Wide = $false; Named = '' }
        @{ Read = 'od-not-shared-group'; Wide = $false; Named = '' }
        @{ Read = 'od-except';           Wide = $false; Named = '' }
        @{ Read = 'od-adaptive';         Wide = $false; Named = '' }
        @{ Read = 'od-adaptive-except';  Wide = $false; Named = '' }
        @{ Read = 'od-rbac';             Wide = $false; Named = '' }
        @{ Read = 'od-no-selector';      Wide = $false; Named = '' }
        @{ Read = 'od-two-entries';      Wide = $false; Named = '' }
        @{ Read = 'sp-except';           Wide = $false; Named = '' }
        @{ Read = 'sp-adaptive';         Wide = $false; Named = '' }
        @{ Read = 'sp-adaptive-except';  Wide = $false; Named = '' }
        @{ Read = 'sp-rbac';             Wide = $false; Named = '' }
        @{ Read = 'sp-no-selector';      Wide = $false; Named = '' }
        @{ Read = 'sp-two-entries';      Wide = $false; Named = '' }
    ) {
        $posture = script:Get-CollectedPosture $Read
        $posture.DlpPolicyCount | Should -Be 1
        $posture.DlpHasE3Any | Should -BeTrue
        $posture.DlpHasE3Coverage | Should -Be $Wide
        $posture.DlpE3Workloads | Should -BeExactly $Named
    }
    It '285 on a collected <Read> read writes <Tags>' -ForEach @(
        @{ Read = 'all';               Tags = 'PURVIEW_DLP_OVERLAP' }
        @{ Read = 'sp-all';            Tags = 'PURVIEW_DLP_OVERLAP' }
        @{ Read = 'od-all';            Tags = 'PURVIEW_DLP_OVERLAP' }
        @{ Read = 'sender-sp';         Tags = 'PURVIEW_DLP_OVERLAP' }
        # The account is shown to be outside the narrowed policy, or the policy names another recipient and
        # no All entry: it is reported as not found.
        @{ Read = 'group-other';       Tags = 'PURVIEW_DLP_EXCLUDED' }
        @{ Read = 'except-group-self'; Tags = 'PURVIEW_DLP_EXCLUDED' }
        @{ Read = 'exchange-some';     Tags = 'PURVIEW_DLP_EXCLUDED' }
        # The narrowed or unresolved policy covers, or may cover, the account: no card says it was not found.
        @{ Read = 'group-member';      Tags = '' }
        @{ Read = 'sender';            Tags = '' }
        @{ Read = 'sender-except';     Tags = '' }
        @{ Read = 'adaptive';          Tags = '' }
        @{ Read = 'adaptive-except';   Tags = '' }
        @{ Read = 'no-selector';       Tags = '' }
        @{ Read = 'two-entries';       Tags = '' }
        # Administrative units narrow the Exchange All itself: the sender verdict still reads it as reaching the account.
        @{ Read = 'rbac';                Tags = '' }
        # A narrowed All on another workload is not resolved per account: it may cover this one.
        @{ Read = 'od-shared-by';        Tags = '' }
        @{ Read = 'od-shared-by-me';     Tags = '' }
        @{ Read = 'od-shared-group';     Tags = '' }
        @{ Read = 'od-not-shared-by';    Tags = '' }
        @{ Read = 'od-not-shared-group'; Tags = '' }
        @{ Read = 'od-except';           Tags = '' }
        @{ Read = 'od-adaptive';         Tags = '' }
        @{ Read = 'od-adaptive-except';  Tags = '' }
        @{ Read = 'od-rbac';             Tags = '' }
        @{ Read = 'od-no-selector';      Tags = '' }
        @{ Read = 'od-two-entries';      Tags = '' }
        @{ Read = 'sp-except';           Tags = '' }
        @{ Read = 'sp-adaptive';         Tags = '' }
        @{ Read = 'sp-adaptive-except';  Tags = '' }
        @{ Read = 'sp-rbac';             Tags = '' }
        @{ Read = 'sp-no-selector';      Tags = '' }
        @{ Read = 'sp-two-entries';      Tags = '' }
        # A narrowed premium All beside tenant-wide Exchange reads as a premium policy for some users.
        @{ Read = 'teams-except';        Tags = 'PURVIEW_DLP_OVERLAP' }
        @{ Read = 'endpoint-except';     Tags = 'PURVIEW_DLP_OVERLAP' }
        # A premium All whose settings were not read may be tenant-wide: no card says it is not.
        @{ Read = 'teams-no-selector';    Tags = '' }
        @{ Read = 'teams-two-entries';    Tags = '' }
        @{ Read = 'endpoint-no-selector'; Tags = '' }
        @{ Read = 'endpoint-two-entries'; Tags = '' }
    ) {
        $cards = @(script:Get-Collected285 (script:Get-CollectedPosture $Read))
        (@($cards | ForEach-Object Tag) -join ',') | Should -BeExactly $Tags
        foreach ($card in $cards) { $card.Savings | Should -Be 0; $card.Confidence | Should -Be 'Review' }
    }
    It '285 reads an All entry on <Location> as possibly covering the account only while the policy is on (<Mode>)' -ForEach @(
        foreach ($location in 'SharePointLocation', 'OneDriveLocation', 'TeamsLocation', 'EndpointDlpLocation') {
            @{ Location = $location; Mode = 'Enable';                   Reach = $true }
            @{ Location = $location; Mode = 'TestWithoutNotifications'; Reach = $true }
            @{ Location = $location; Mode = 'Disable';                  Reach = $false }
            @{ Location = $location; Mode = 'PendingDeletion';          Reach = $false }
        }
    ) {
        $policy = [pscustomobject]@{ Name = 'Synthetic policy'; Mode = $Mode; ExchangeLocation = @(); $Location = @('All') }
        $tenant = script:New-DlpTenant -Compliance @{ DlpPolicies = @($policy) }
        Test-LoaDlpAllMayReach -Ctx (script:New-DlpCtx) -Tenant $tenant | Should -Be $Reach
    }
    It '285 does not read a policy on named <Location> entries as possibly covering everyone' -ForEach @(
        @{ Location = 'SharePointLocation' }, @{ Location = 'OneDriveLocation' }, @{ Location = 'TeamsLocation' }, @{ Location = 'EndpointDlpLocation' }
    ) {
        $policy = [pscustomobject]@{ Name = 'Synthetic policy'; Mode = 'Enable'; ExchangeLocation = @(); $Location = @('other@test.invalid') }
        $tenant = script:New-DlpTenant -Compliance @{ DlpPolicies = @($policy) }
        Test-LoaDlpAllMayReach -Ctx (script:New-DlpCtx) -Tenant $tenant | Should -BeFalse
    }
    It '285 names only the workload that is tenant-wide beside a narrowed Exchange policy' {
        $text = (script:Get-Collected285 (script:Get-CollectedPosture 'sender-sp'))[0].Text
        $text | Should -BeLikeExactly 'Tenant-wide DLP policies are active for SharePoint, but *'
    }
    It '285 and 260 describe a premium policy for some users with the same sentence (<Read>)' -ForEach @(
        @{ Read = 'teams-some';    Sentence = 'A DLP policy targets Teams chat for some users.'
            Chat = 'The user sent 12 Teams Chat messages.' }
        @{ Read = 'endpoint-some'; Sentence = 'A DLP policy targets Endpoint DLP for some users.'
            Chat = 'This user sent 12 Teams Chat messages -- Teams Chat DLP (E5-exclusive) is not deployed.' }
        @{ Read = 'teams-except';  Sentence = 'A DLP policy targets Teams chat for some users.'
            Chat = 'The user sent 12 Teams Chat messages.' }
        @{ Read = 'endpoint-except'; Sentence = 'A DLP policy targets Endpoint DLP for some users.'
            Chat = 'This user sent 12 Teams Chat messages -- Teams Chat DLP (E5-exclusive) is not deployed.' }
    ) {
        $posture = script:Get-CollectedPosture $Read
        $review = @(script:Get-Collected260 $posture)
        $review.Count | Should -Be 1
        $review[0].Text | Should -BeLikeExactly "*$Sentence*"
        $cards = @(script:Get-Collected285 $posture)
        (@($cards | ForEach-Object Tag) -join ',') | Should -BeExactly 'PURVIEW_DLP_OVERLAP'
        $cards[0].Text | Should -BeLikeExactly "Tenant-wide DLP policies are active for Exchange, but these workloads are included in E3 licenses -- deploying Teams Chat or Endpoint DLP (E5-exclusive) tenant-wide is what would justify the E5 Compliance premium. $Sentence $Chat*"
        $cards[0].Text | Should -Not -BeLike '*neither is currently detected*'
    }
    It '285 on an account an Exchange policy names, read as <Read>, writes "<Tags>"' -ForEach @(
        @{ Read = 'me';                  Tags = 'PURVIEW_DLP_SCOPE'; Claim = 'Coverage is limited to E3-level workloads (Exchange) -- E5 premium may not be warranted for this user.' }
        @{ Read = 'me+teams-except';     Tags = 'PURVIEW_DLP_SCOPE'; Claim = 'A DLP policy targets Teams chat for some users.' }
        @{ Read = 'me+endpoint-rbac';    Tags = 'PURVIEW_DLP_SCOPE'; Claim = 'A DLP policy targets Endpoint DLP for some users.' }
        @{ Read = 'me+teams-no-selector'; Tags = ''; Claim = '' }
    ) {
        $cards = @(script:Get-Collected285 (script:Get-CollectedPosture $Read))
        (@($cards | ForEach-Object Tag) -join ',') | Should -BeExactly $Tags
        if ($Claim) {
            $cards[0].Text | Should -BeLikeExactly "User is in scope of DLP policies (Synthetic policy) covering Exchange. $Claim*"
            if ($Read -ne 'me') { $cards[0].Text | Should -Not -BeLike '*limited to E3-level*' }
        }
    }
    It 'reads a premium All with unread settings as <Expected> where the policy mode is <Mode>' -ForEach @(
        @{ Mode = 'Enable';                   Expected = 'Unread' }
        @{ Mode = 'TestWithoutNotifications'; Expected = 'Unread' }
        @{ Mode = 'Disable';                  Expected = '' }
        @{ Mode = 'PendingDeletion';          Expected = '' }
    ) {
        $policy = [pscustomobject]@{ Name = 'Synthetic policy'; Mode = $Mode; TeamsLocation = @('All') }
        $scopes = Get-LoaDlpPremiumAllScope -ComplianceData @{ DlpPolicies = @($policy) }
        "$($scopes['Teams chat'])" | Should -BeExactly $Expected
    }
    It 'keeps a workload unread where a second policy shows a narrowed All (unread first: <UnreadFirst>)' -ForEach @(
        @{ UnreadFirst = $true }, @{ UnreadFirst = $false }
    ) {
        $unread = [pscustomobject]@{ Name = 'Unread'; Mode = 'Enable'; EndpointDlpLocation = @('All') }
        $narrowed = [pscustomobject]@{ Name = 'Narrowed'; Mode = 'Enable'; EndpointDlpLocation = @('All'); EndpointDlpLocationException = @('other@test.invalid') }
        $policies = if ($UnreadFirst) { $unread, $narrowed } else { $narrowed, $unread }
        $data = @{ DlpPolicies = @($policies); DlpE5ScopedWorkloads = 'Endpoint DLP' }
        (Get-LoaDlpPremiumAllScope -ComplianceData $data)['Endpoint DLP'] | Should -BeExactly 'Unread'
        Get-LoaDlpLimitedPremiumNote -ComplianceData $data | Should -BeExactly 'A DLP policy is configured to target Endpoint DLP. The audit could not establish its full scope.'
    }
    It '285 keeps its wording where no premium policy was read' {
        $text = (script:Get-Collected285 (script:Get-CollectedPosture 'all'))[0].Text
        $text | Should -BeLikeExactly 'Tenant-wide DLP policies are active for Exchange, but these workloads are included in E3 licenses -- deploying Teams Chat or Endpoint DLP (E5-exclusive) tenant-wide is what would justify the E5 Compliance premium; neither is currently detected. This user sent 12 Teams Chat messages -- Teams Chat DLP (E5-exclusive) is not deployed.*'
    }
    It '285 reads an account named by a <Workload> policy as justified' -ForEach @(
        @{ Read = 'teams-me';    Workload = 'Teams Chat' }
        @{ Read = 'endpoint-me'; Workload = 'Endpoint DLP' }
    ) {
        $cards = @(script:Get-Collected285 (script:Get-CollectedPosture $Read))
        (@($cards | ForEach-Object Tag) -join ',') | Should -BeExactly 'PURVIEW_DLP_SCOPE'
        $cards[0].Text | Should -BeLikeExactly "User is in scope of DLP policies (Synthetic policy) covering $Workload. Includes $Workload (E5-exclusive) -- E5 compliance entitlement is justified for this user.*"
        $cards[0].Text | Should -Not -BeLike '*neither is currently detected*'
    }
}

Describe 'The seat sweep grid reaches every Exchange DLP state it names' {
    BeforeAll {
        $script:dlpGrid = Import-PowerShellDataFile -SkipLimitCheck -Path "$PSScriptRoot\..\tools\SeatSweep.Grid.psd1"
    }
    It 'reads the <Trait> evidence as <State> <Condition> for the base account' -ForEach @(
        @{ Trait = 'dlpClear';      State = 'NotCovered'; Condition = '' }
        @{ Trait = 'dlpCovered';    State = 'Covered';    Condition = '' }
        @{ Trait = 'dlpExcluded';   State = 'Excluded';   Condition = '' }
        @{ Trait = 'dlpSimulation'; State = 'Unknown';    Condition = 'Simulation' }
        @{ Trait = 'dlpDenied';     State = 'Unknown';    Condition = 'AccessDenied' }
        @{ Trait = 'dlpUnread';     State = 'Unknown';    Condition = 'Skipped' }
    ) {
        $ctx = [UserContext]::new(); $ctx.UPN = $script:dlpGrid.Base.UPN
        $cover = Get-LoaExchangeDlpCover -Ctx $ctx -Tenant $script:dlpGrid.Traits[$Trait]._Tenant
        $cover.State | Should -BeExactly $State
        (@($cover.Conditions) -join ',') | Should -BeExactly $Condition
    }
    It 'gives the base tenant a completed, empty read, so a seat without a DLP trait still measures the booked removals' {
        $ctx = [UserContext]::new(); $ctx.UPN = $script:dlpGrid.Base.UPN
        $cover = Get-LoaExchangeDlpCover -Ctx $ctx -Tenant $script:dlpGrid.Tenant
        $cover.State | Should -BeExactly 'NotCovered'
        @($cover.Conditions).Count | Should -Be 0
    }
    It 'holds each removal and conversion class in reach of a covering policy: <Shape>' -ForEach @(
        @{ Shape = 'nonGuestDisabledDlpCovered';     Traits = @('disabled', 'dlpCovered') }
        @{ Shape = 'nonGuestDisabledMailDlpCovered'; Traits = @('disabled', 'exchangeRows', 'emailOnly', 'dlpCovered') }
        @{ Shape = 'sharedMbxDlpCovered';            Traits = @('sharedMbx', 'dlpCovered') }
        @{ Shape = 'nonGuestDormantDlpCovered';      Traits = @('dormant', 'dlpCovered') }
        @{ Shape = 'nonGuestNeverDlpCovered';        Traits = @('never', 'dlpCovered') }
        @{ Shape = 'roomDlpCovered';                 Traits = @('room', 'dlpCovered') }
    ) {
        $script:dlpGrid.Shapes[$Shape] | Should -Be $Traits
    }
    It 'crosses each state with the seats of 120, 130 and 275, and holds Exchange Online (Plan 2) beside each surviving licence' {
        $shapes = $script:dlpGrid.Shapes
        foreach ($state in 'Clear', 'Covered', 'Excluded', 'Simulation', 'Denied', 'Unread') {
            $shapes["exMeasuredWebDlp$state"] | Should -Be @('exchangeRows', 'webOnly', "dlp$state")
            $shapes["exMeasuredLegacyDlp$state"] | Should -Be @('exchangeRows', 'emailOnly', 'legacyPop', "dlp$state")
            $shapes["nonGuestNoActDlp$state"] | Should -Be @("dlp$state")
        }
        $shapes['exMeasuredWebDlpCoveredDisSpo'] | Should -Be @('exchangeRows', 'webOnly', 'dlpCovered', 'disSpoDlpSurvivor')
        $shapes['nonGuestNoActSizeUnmeasuredDlpCovered'] | Should -Be @('sizeUnmeasured', 'dlpCovered')
        $keys = @($script:dlpGrid.Stacks | ForEach-Object { $_ -join '+' })
        $keys | Should -Contain 'EXCHANGEENTERPRISE+SHAREPOINTENTERPRISE'
        $keys | Should -Contain 'EXCHANGEENTERPRISE+WACONEDRIVEENTERPRISE'
    }
}

# Card 130 suite follow-up (release gate): the Exchange DLP right also comes with a suite, not only with a
# standalone Plan 2, and the E3 to E1 downgrade (190, 255) removes it.
Describe 'A downgrade that removes a suite''s only Exchange DLP right' {
    BeforeAll {
        $script:s190 = $script:all | Where-Object Tag -eq 'ARBITRAGE'
        $script:s255 = $script:all | Where-Object Tag -eq 'E3_TO_E1'
        $script:tokens = @('ActivityData', 'EmailAppUsageData', 'M365AppUsageData', 'TeamsDeviceData', 'ActivationsData', 'PstnData')

        function script:New-SuiteCtx([string[]]$Skus, [switch]$NotLegacy) {
            $c = script:New-DlpCtx -Skus $Skus -Legacy:(-not $NotLegacy)
            $c.ActiveUser = 'row'; $c.HasAnyActivity = $true; $c.UsesDesktop = $false
            $c
        }
        function script:New-SuiteTenant($Data) {
            $t = script:New-DlpTenant -Compliance $Data
            $t.AvailableData = $script:tokens
            $t.PstnCallProfile = @{}; $t.PstnDataComplete = $true; $t.PstnDirectRoutingLoaded = $true; $t.PstnDirectRoutingComplete = $true; $t.PstnWindowDays = 90; $t.ReportPeriod = 'D90'
            $t
        }
        function script:Get-SuiteChain([string[]]$Skus, $Data, $Ctx) {
            if (-not $Ctx) { $Ctx = script:New-SuiteCtx $Skus }
            $recs = @(Invoke-Scenarios $script:all $Ctx (script:New-SuiteTenant $Data))
            @{ Recs = $recs; Row = (script:Get-DlpRow $Ctx $recs) }
        }
        function script:Get-Total($Chain) {
            $Chain.Row.'Estimated Annual Savings (EUR)' | Should -Not -BeNullOrEmpty
            ConvertTo-StableDecimal $Chain.Row.'Estimated Annual Savings (EUR)'
        }
        function script:Get-SuitePlan($Row) {
            $csv = @(@($Row) | ConvertTo-Csv -NoTypeInformation | ConvertFrom-Csv)
            Build-RemediationPlan -UserRows $csv -ActionData $script:actions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:sku
        }
        $script:unread = script:New-DlpData -Loaded $false -DlpLoaded $false -ReadState 'Failed'
    }

    It 'books <Clear> clear and <Held> where coverage is confirmed or unread, for <Name>' -ForEach @(
        @{ Name = 'Microsoft 365 E3 + E5'; Skus = @('SPE_E3', 'SPE_E5'); Clear = 1166.52d; Held = 553.32d; HeldTags = 'DUPLICATE,E5_VOICE'; Packaged = 'DUPLICATE' }
        @{ Name = 'Office 365 E1 + E3'; Skus = @('STANDARDPACK', 'ENTERPRISEPACK'); Clear = 393.36d; Held = 104.40d; HeldTags = 'DUPLICATE'; Packaged = 'DUPLICATE' }
        @{ Name = 'Microsoft 365 E5 without Teams alone'; Skus = @('Microsoft_365_E5_(no_Teams)'); Clear = 597.00d; Held = 0d; HeldTags = ''; Packaged = 'LEGACY_SERVICE' }
        @{ Name = 'Microsoft 365 E7 alone'; Skus = @('MICROSOFT_365_E7'); Clear = 1061.04d; Held = 0d; HeldTags = ''; Packaged = 'LEGACY_SERVICE' }
        @{ Name = 'Microsoft 365 E3 unattended alone'; Skus = @('SPE_E3_RPA1'); Clear = 966.00d; Held = 0d; HeldTags = ''; Packaged = 'LEGACY_SERVICE' }
        @{ Name = 'Office 365 E4 alone'; Skus = @('ENTERPRISEWITHSCAL'); Clear = 234.00d; Held = 0d; HeldTags = ''; Packaged = 'LEGACY_SERVICE' }
        @{ Name = 'Microsoft 365 E3 without Teams alone'; Skus = @('Microsoft_365_E3_(no_Teams)'); Clear = 395.16d; Held = 0d; HeldTags = ''; Packaged = 'LEGACY_SERVICE' }
        @{ Name = 'E3 + E5 + SharePoint Online Plan 2'; Skus = @('SPE_E3', 'SPE_E5', 'SHAREPOINTENTERPRISE'); Clear = 1315.68d; Held = 702.48d; HeldTags = 'DUPLICATE,E5_VOICE'; Packaged = 'DUPLICATE' }
    ) {
        $open = script:Get-SuiteChain $Skus (script:New-DlpData)
        script:Get-Total $open | Should -Be $Clear
        # Controls for the plan checks below. The plan takes one action per account, so a row with a duplicate or a second
        # suite packages that one; the ineligible column is what names a held card on every row.
        "$($open.Row.'Remediation Ineligible Tags')" | Should -Not -Match 'LEGACY_SERVICE'
        @((script:Get-SuitePlan $open.Row).Phases | ForEach-Object { $_.Packages } | ForEach-Object { $_.Tags }) | Should -Contain $Packaged
        foreach ($data in @((script:New-CoveredData), $script:unread)) {
            $blocked = script:Get-SuiteChain $Skus $data
            script:Get-Total $blocked | Should -Be $Held
            $legacy = @($blocked.Recs | Where-Object Tag -eq 'LEGACY_SERVICE')
            $legacy.Count | Should -Be 1
            $legacy[0].Savings | Should -Be 0
            $legacy[0].Confidence | Should -Be 'Review'
            $legacy[0].Metadata['RemediationIneligible'] | Should -BeTrue
            $legacy[0].Text | Should -BeLike "*$($script:verify)*"
            $legacy[0].Text | Should -Not -Match 'Potential savings'
            # What is still booked beside the held move: the duplicate and, beside E5, the voice review. Neither touches the mail plan.
            (@($blocked.Recs | Where-Object { $_.Savings -gt 0 } | ForEach-Object Tag | Sort-Object) -join ',') | Should -Be $HeldTags
            @($blocked.Recs | Where-Object { $_.Tag -in 'E3_TO_E1', 'EXO_ONLY_DOWNGRADE' -and $_.Savings -gt 0 }).Count | Should -Be 0
            @("$($blocked.Row.'Remediation Ineligible Tags')" -split ';\s*') | Should -Contain 'LEGACY_SERVICE'
            $packaged = @((script:Get-SuitePlan $blocked.Row).Phases | ForEach-Object { $_.Packages } | ForEach-Object { $_.Tags })
            $packaged | Should -Not -Contain 'LEGACY_SERVICE'
            $packaged | Should -Not -Contain 'E3_TO_E1'
        }
    }

    It 'leaves a stack that never held the right alone: <Sku>' -ForEach @(
        @{ Sku = 'STANDARDPACK' }
        @{ Sku = 'O365_BUSINESS_PREMIUM' }
    ) {
        $clear = script:Get-SuiteChain @($Sku) (script:New-DlpData)
        $covered = script:Get-SuiteChain @($Sku) (script:New-CoveredData)
        script:Get-Total $clear | Should -BeGreaterThan 0
        script:Get-Total $covered | Should -Be (script:Get-Total $clear)
        @($covered.Recs | Where-Object { $_.Text -match 'data loss' }).Count | Should -Be 0
    }

    It 'holds an Office 365 E1 account whose only right is standalone SharePoint Online Plan 2' {
        $covered = script:Get-SuiteChain @('STANDARDPACK', 'SHAREPOINTENTERPRISE') (script:New-CoveredData)
        @($covered.Recs | Where-Object Tag -eq 'LEGACY_SERVICE')[0].Savings | Should -Be 0
    }

    It 'does not let 260 take the Business Premium move 130 held back' {
        # Control: without the legacy protocols the same seat takes 260's move, so the stand-down below can fail.
        foreach ($legacy in $false, $true) {
            $ctx = script:New-SuiteCtx @('SPB') -NotLegacy:(-not $legacy)
            $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
            if (-not $legacy) { $ctx.TeamsTotal = 20 }   # email alone would hand the seat to the Exchange-only assessment
            $tenant = script:New-SuiteTenant (script:New-CoveredData); $tenant.ManagedDevicesLoaded = $true
            $recs = @(Invoke-Scenarios $script:all $ctx $tenant)
            @($recs | Where-Object Tag -eq 'LEGACY_SERVICE').Count | Should -Be ([int]$legacy)
            @($recs | Where-Object Tag -eq 'BIZ_PREMIUM_WASTE').Count | Should -Be ([int](-not $legacy))
        }
        $clear = script:Get-SuiteChain @('SPB') (script:New-DlpData)
        @($clear.Recs | Where-Object Tag -eq 'LEGACY_SERVICE')[0].Savings | Should -BeGreaterThan 0
    }

    It 'leaves 271 without its own right-size candidates beside the <Tag> card held back' -ForEach @(
        @{ Tag = 'LEGACY_SERVICE'; Legacy = $true }
        @{ Tag = 'E3_TO_E1'; Legacy = $false }
    ) {
        $ctx = script:New-SuiteCtx @('SPE_E3') -NotLegacy:(-not $Legacy)
        $ctx.LastSignIn = '2026-01-01'; $ctx.ActivatedPlatforms = ''
        $tenant = script:New-SuiteTenant (script:New-CoveredData)
        $recs = @(Invoke-Scenarios $script:all $ctx $tenant)
        $held = @($recs | Where-Object Tag -eq $Tag)
        $held.Count | Should -Be 1
        $held[0].Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeTrue
        $never = @($recs | Where-Object Tag -eq 'NEVER_ACTIVATED')
        $never.Count | Should -Be 1
        $never[0].Text | Should -Not -Match 'Right-size candidates'
        $never[0].Text | Should -Match 'No right-size to .* is named: neither carries'
        # Its package step moves the account to Office 365 E1 or Business Basic, so it takes no held account.
        $never[0].Metadata['RemediationIneligible'] | Should -BeTrue
        # Control: alone on the same seat, under a completed empty read, the card names them.
        $alone = @(Invoke-Scenarios @($script:all | Where-Object Tag -eq $never[0].Tag) $ctx (script:New-SuiteTenant (script:New-DlpData)))
        $alone[0].Text | Should -Match 'Right-size candidates'
        $alone[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }

    Context '271 alone: its own right-size can take the only right away' {
        BeforeAll {
            function script:Get-271([string[]]$Skus, $Data) {
                $ctx = script:New-SuiteCtx $Skus -NotLegacy
                # A license older than the settling-in period, so an unblocked card is Medium.
                $ctx.LastSignIn = '2026-01-01'; $ctx.ActivatedPlatforms = ''; $ctx.LastLicenseChange = '2025-01-01'
                $recs = @(Invoke-Scenarios @($script:all | Where-Object Tag -eq 'NEVER_ACTIVATED') $ctx (script:New-SuiteTenant $Data))
                @{ Ctx = $ctx; Recs = $recs; Card = $recs[0] }
            }
            function script:Get-271Members($Run) {
                $actions = Import-RemediationActions -Path "$PSScriptRoot\..\remediation\RemediationActions.json"
                $plan = Build-RemediationPlan -UserRows @(script:Get-DlpRow $Run.Ctx $Run.Recs) -ActionData $actions
                @($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { @($_.Tags) -contains 'NEVER_ACTIVATED' } | ForEach-Object { $_.Users })
            }
        }
        It 'names no target and takes no package where the read is <Read>' -ForEach @(
            @{ Read = 'Covered' }
            @{ Read = 'Unread' }
        ) {
            $data = if ($Read -eq 'Covered') { script:New-CoveredData } else { @{} }
            $r = script:Get-271 @('SPE_E3') $data
            $r.Card.Text | Should -Match 'No right-size to .* is named: neither carries'
            $r.Card.Confidence | Should -Be 'Review'
            $r.Card.Text | Should -Match 'Verify the remaining Exchange DLP licence before right-sizing'
            $r.Card.Text | Should -Not -Match 'Right-size candidates'
            $r.Card.Metadata['RemediationIneligible'] | Should -BeTrue
            @(script:Get-271Members $r).Count | Should -Be 0
        }
        It 'names the targets and stays packaged on a completed empty read' {
            $r = script:Get-271 @('SPE_E3') (script:New-DlpData)
            $r.Card.Text | Should -Match 'Right-size candidates'
            $r.Card.Confidence | Should -Be 'Medium'
            $r.Card.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
            @(script:Get-271Members $r).Count | Should -Be 1
        }
        It 'drops the advice to remove the seat beside a co-held Basic' {
            $covered = script:Get-271 @('SPE_E3', 'O365_BUSINESS_ESSENTIALS') (script:New-CoveredData)
            $covered.Card.Text | Should -Match 'No right-size to .* is named'
            $covered.Card.Text | Should -Not -Match 'removing this desktop-bearing seat|would free'
            $clear = script:Get-271 @('SPE_E3', 'O365_BUSINESS_ESSENTIALS') (script:New-DlpData)
            $clear.Card.Text | Should -Match 'removing this desktop-bearing seat'
        }
        It 'keeps its own answer beside a booked target card' {
            $ctx = script:New-SuiteCtx @('SPE_E3') -NotLegacy
            $ctx.LastSignIn = '2026-01-01'; $ctx.ActivatedPlatforms = ''
            $booked = [Recommendation]::new(); $booked.Tag = 'E3_TO_BP'; $booked.Savings = 10
            $prior = @{ E3_TO_BP = [System.Collections.Generic.List[object]]@($booked) }
            $never = @($script:all | Where-Object Tag -eq 'NEVER_ACTIVATED')[0]
            $covered = & $never.Evaluate $ctx $prior (script:New-SuiteTenant (script:New-CoveredData))
            $covered.Text | Should -Match 'No right-size to .* is named'
            $covered.Text | Should -Not -Match 'assessed separately'
            $clear = & $never.Evaluate $ctx $prior (script:New-SuiteTenant (script:New-DlpData))
            $clear.Text | Should -Match 'assessed separately'
        }
        It 'does not ask for an Office licence that carries no right' {
            $r = script:Get-271 @('OFFICESUBSCRIPTION') (script:New-CoveredData)
            $r.Card.Text | Should -Match 'Right-size candidates'
            $r.Card.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        }
    }

    Context '255, the E3 to E1 downgrade' {
        BeforeAll {
            function script:Get-255([string[]]$Skus, $Data, [string[]]$Tokens, [switch]$Cpc) {
                $ctx = script:New-SuiteCtx $Skus -NotLegacy
                if ($Cpc) { $ctx.HasCpcEnterprise = $true }
                $t = script:New-SuiteTenant $Data
                if ($Tokens) { $t.AvailableData = $Tokens }
                @(script:Invoke-DlpScenario $script:s255 $ctx $t)
            }
        }
        It 'books the <Sku> move on a complete empty read' -ForEach @(@{ Sku = 'SPE_E3' }, @{ Sku = 'ENTERPRISEPACK' }) {
            $r = script:Get-255 @($Sku) (script:New-DlpData)
            $r[0].Savings | Should -BeGreaterThan 0
            $r[0].Text | Should -Not -Match 'data loss'
            $r[0].Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeFalse
        }
        It 'books nothing and quotes no saving for <Sku> under enforced cover' -ForEach @(@{ Sku = 'SPE_E3' }, @{ Sku = 'ENTERPRISEPACK' }) {
            $r = script:Get-255 @($Sku) (script:New-CoveredData)
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be 0; $r[0].Confidence | Should -Be 'Review'
            $r[0].Metadata['RemediationIneligible'] | Should -BeTrue
            @($r[0].Metadata['ExchangeDlpBlockedSkus']) | Should -Be @($Sku)
            $r[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
            $r[0].Text | Should -BeLikeExactly "*$($script:sCovered) $($script:verify)*"
            $r[0].Text | Should -Not -Match 'Potential|/yr|freeing|netted out'
        }
        It 'keeps the booking and names a surviving SharePoint Online Plan 2' {
            $r = script:Get-255 @('SPE_E3', 'SHAREPOINTENTERPRISE') (script:New-CoveredData)
            $r[0].Savings | Should -BeGreaterThan 0
            $r[0].Text | Should -BeLike '*stays on the account and carries the Exchange data loss prevention right*'
            $r[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        }
        It 'marks the <Name> card too' -ForEach @(
            @{ Name = 'apps-report-unmeasured'; Tokens = @('ActivityData', 'ActivationsData'); Cpc = $false }
            @{ Name = 'Cloud PC'; Tokens = @('ActivityData', 'M365AppUsageData'); Cpc = $true }
        ) {
            # Control: with DLP clear the same card quotes the figure, so the assertions below can fail.
            (script:Get-255 @('SPE_E3') (script:New-DlpData) -Tokens $Tokens -Cpc:$Cpc)[0].Text | Should -Match 'free up to approximately .+/yr'
            $r = script:Get-255 @('SPE_E3') (script:New-CoveredData) -Tokens $Tokens -Cpc:$Cpc
            $r[0].Savings | Should -Be 0
            $r[0].Metadata['RemediationIneligible'] | Should -BeTrue
            $r[0].Text | Should -BeLike "*$($script:verify)*"
            $r[0].Text | Should -Not -Match 'free up|/yr|netting|  '
        }
    }

    Context '190, the Office 365 E3 to E1 arm' {
        BeforeAll {
            function script:Get-190($Data) {
                $ctx = script:New-SuiteCtx @('ENTERPRISEPACK') -NotLegacy
                $ctx.UsesWeb = $true; $ctx.M365App = [pscustomobject]@{ x = 1 }
                $t = script:New-SuiteTenant $Data
                $t.TenantFamily = 'Enterprise'
                @(Invoke-Scenarios @($script:s190) $ctx $t) | Where-Object Tag -eq 'E3_TO_E1'
            }
        }
        It 'books clear and holds under enforced cover' {
            $clear = @(script:Get-190 (script:New-DlpData))
            $clear[0].Savings | Should -BeGreaterThan 0
            $held = @(script:Get-190 (script:New-CoveredData))
            $held[0].Savings | Should -Be 0; $held[0].Confidence | Should -Be 'Review'
            $held[0].Metadata['RemediationIneligible'] | Should -BeTrue
            @($held[0].Metadata['ExchangeDlpBlockedSkus']) | Should -Be @('ENTERPRISEPACK')
            $held[0].Text | Should -BeLikeExactly "*$($script:sCovered) $($script:verify)*"
            $held[0].Text | Should -Not -Match 'Potential|/yr|would free'
        }
    }

    It 'does not let 256 take the suite move 255 held back' {
        $data = @((script:New-DlpData), (script:New-CoveredData))
        $money = foreach ($d in $data) {
            $ctx = script:New-SuiteCtx @('SPE_E3') -NotLegacy
            $ctx.EmailTotal = 20; $ctx.EmailSend = 10; $ctx.EmailReceive = 10; $ctx.TeamsTotal = 0; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $chain = script:Get-SuiteChain @('SPE_E3') $d $ctx
            @($chain.Recs | Where-Object Tag -eq 'EXO_ONLY_DOWNGRADE').Count | Should -Be 0
            script:Get-Total $chain
        }
        $money[0] | Should -BeGreaterThan 0
        $money[1] | Should -Be 0
        # Control: without 255 on the list, 256 does write its card on this seat, so the two empty reads above are the stand-down.
        $without255 = @($script:all | Where-Object Tag -ne 'E3_TO_E1')
        foreach ($d in $data) {
            $ctx = script:New-SuiteCtx @('SPE_E3') -NotLegacy
            $ctx.EmailTotal = 20; $ctx.EmailSend = 10; $ctx.EmailReceive = 10; $ctx.TeamsTotal = 0; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            @(Invoke-Scenarios $without255 $ctx (script:New-SuiteTenant $d) | Where-Object Tag -eq 'EXO_ONLY_DOWNGRADE').Count | Should -Be 1
        }
        # Control for the package check on E3_TO_E1 in the first test of this block: a booked 255 card is packaged under that tag.
        $ctx = script:New-SuiteCtx @('SPE_E3') -NotLegacy
        $ctx.EmailTotal = 20; $ctx.EmailSend = 10; $ctx.EmailReceive = 10; $ctx.TeamsTotal = 0; $ctx.SPTotal = 0; $ctx.ODTotal = 0
        $open = script:Get-SuiteChain @('SPE_E3') $data[0] $ctx
        @((script:Get-SuitePlan $open.Row).Phases | ForEach-Object { $_.Packages } | ForEach-Object { $_.Tags }) | Should -Contain 'E3_TO_E1'
    }
}

Describe '260 and 285 word a policy that is blank-narrowed, off, simulated or missing as that' {
    BeforeAll {
        $script:wordingCards = @($script:all | Where-Object { $_.Tag -in 'BIZ_PREMIUM_WASTE', 'PURVIEW_UNDERUTILIZED' })
        # A tenant-wide or named Exchange / SharePoint location with every setting that narrows it read and empty.
        function script:New-WordingPolicy([string]$Mode = 'Enable', [string]$Location = 'ExchangeLocation', [string]$Entry = 'All') {
            if ($Location -eq 'ExchangeLocation') { return (script:New-DlpPolicy -Mode $Mode -Exchange @($Entry) -Replace @{ PolicyRBACScopes = @() }) }
            [pscustomobject]@{ Name = 'Synthetic policy'; Mode = $Mode; Enabled = $true; ExchangeLocation = @(); SharePointLocation = @($Entry)
                SharePointLocationException = @(); SharePointAdaptiveScopes = @(); SharePointAdaptiveScopesException = @(); PolicyRBACScopes = @() }
        }
        function script:New-WordingData($Policies, [bool]$E3 = $false, [bool]$E3Any = $false, [string]$Workloads = '') {
            $data = script:New-DlpData -Policies $Policies
            $data.HasAnyPurviewConfig = $true; $data.SensitivityLabelsLoaded = $true; $data.RetentionPoliciesLoaded = $true
            $data.DlpHasE3Coverage = $E3; $data.DlpHasE5Coverage = $false; $data.DlpHasE3Any = $E3Any; $data.DlpHasE5Any = $false
            $data.DlpE3Workloads = $Workloads; $data.DlpE5ScopedWorkloads = ''; $data.DlpGroupScopeCount = 0
            $data
        }
        function script:Get-Wording285($Data) {
            $ctx = script:New-DlpCtx -Skus @('SPE_E5')
            $ctx.Capabilities = @{ eDiscoveryPremium = $true; AuditPremium = $true; InsiderRisk = $true }
            @(Invoke-Scenarios $script:wordingCards $ctx (script:New-DlpTenant -Compliance $Data) | Where-Object Tag -like 'PURVIEW*')
        }
        function script:Get-Wording260($Data) {
            $ctx = script:New-DlpCtx -Skus @('SPB', 'M365_PURVIEW_SUITE_BUSINESS')
            $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
            $tenant = script:New-DlpTenant -Compliance $Data; $tenant.ManagedDevicesLoaded = $true
            @(Invoke-Scenarios $script:wordingCards $ctx $tenant | Where-Object Tag -eq 'BIZ_PURVIEW_REVIEW')
        }
    }
    It 'reads a premium All narrowed only by <Shape> entries as unread' -ForEach @(
        @{ Shape = 'blank'; Entries = @('') }
        @{ Shape = 'null'; Entries = @($null) }
        @{ Shape = 'whitespace'; Entries = @('  ', '') }
    ) {
        $policy = [pscustomobject]@{ Name = 'Synthetic policy'; Mode = 'Enable'; TeamsLocation = @('All'); TeamsLocationException = $Entries
            TeamsAdaptiveScopes = @(); TeamsAdaptiveScopesException = @(); PolicyRBACScopes = @() }
        Get-LoaDlpAllScope -Policy $policy -Location 'TeamsLocation' | Should -BeExactly 'Unread'
        Get-LoaDlpLimitedPremiumNote -ComplianceData @{ DlpPolicies = @($policy); DlpE5ScopedWorkloads = 'Teams Chat' } |
            Should -BeExactly 'A DLP policy is configured to target Teams chat. The audit could not establish its full scope.'
    }
    It 'reads a premium All with a real entry beside a blank one as narrowed (blank first: <BlankFirst>)' -ForEach @(
        @{ BlankFirst = $true }, @{ BlankFirst = $false }
    ) {
        $entries = if ($BlankFirst) { '', 'other@test.invalid' } else { 'other@test.invalid', '' }
        $policy = [pscustomobject]@{ Name = 'Synthetic policy'; Mode = 'Enable'; TeamsLocation = @('All'); TeamsLocationException = @($entries)
            TeamsAdaptiveScopes = @(); TeamsAdaptiveScopesException = @(); PolicyRBACScopes = @() }
        Get-LoaDlpAllScope -Policy $policy -Location 'TeamsLocation' | Should -BeExactly 'Narrowed'
    }
    It '260 on <Shape> writes "<Sentence>"' -ForEach @(
        @{ Shape = 'a completed read with no DLP policy'; Modes = @(); E3 = $false; E3Any = $false
            Sentence = 'The audit found no DLP policies.' }
        @{ Shape = 'policies that are all turned off'; Modes = @('Disable', 'Disable'); E3 = $false; E3Any = $false
            Sentence = 'The audit found no active DLP policy for Exchange, SharePoint, OneDrive, Teams chat or Endpoint DLP.' }
        @{ Shape = 'a scoped Exchange policy'; Modes = @('Enable'); E3 = $false; E3Any = $true
            Sentence = 'While basic DLP exists, premium Teams/Endpoint DLP is not deployed.' }
        @{ Shape = 'tenant-wide Exchange coverage'; Modes = @('Enable'); E3 = $true; E3Any = $false
            Sentence = 'While basic DLP exists, premium Teams/Endpoint DLP is not deployed.' }
    ) {
        $policies = @($Modes | ForEach-Object { script:New-WordingPolicy -Mode $_ -Entry 'other@test.invalid' })
        $cards = @(script:Get-Wording260 (script:New-WordingData $policies -E3 $E3 -E3Any $E3Any))
        $cards.Count | Should -Be 1
        $cards[0].Text | Should -BeLikeExactly "* $Sentence Before removing*"
        if ($Sentence -notlike 'While*') { $cards[0].Text | Should -Not -BeLike '*basic DLP exists*' }
    }
    It '285 beside <Shape> opens "<Lead>"' -ForEach @(
        @{ Shape = 'policies that are all turned off'; Modes = @('Disable', 'PendingDeletion')
            Lead = 'No DLP policy in the tenant is turned on.' }
        @{ Shape = 'one policy turned on and one turned off'; Modes = @('Enable', 'Disable')
            Lead = 'The DLP policies that are turned on are all scoped to specific users or groups. This user was not found in any directly scoped policy.' }
        @{ Shape = 'two policies turned on'; Modes = @('Enable', 'Enable')
            Lead = 'The tenant has 2 DLP policies but all are scoped to specific users or groups. This user was not found in any directly scoped policy.' }
    ) {
        $policies = @($Modes | ForEach-Object { script:New-WordingPolicy -Mode $_ -Entry 'other@test.invalid' })
        $cards = @(script:Get-Wording285 (script:New-WordingData $policies -E3Any ($Modes -contains 'Enable')))
        (@($cards | ForEach-Object Tag) -join ',') | Should -BeExactly 'PURVIEW_DLP_EXCLUDED'
        $cards[0].Text | Should -BeLikeExactly "$Lead*"
        if ($Lead -like 'No DLP*') { $cards[0].Text | Should -Not -BeLike '*scoped*' }
    }
    It '285 words tenant-wide policies in <Shape> as that' -ForEach @(
        @{ Shape = 'enforcement'; Exchange = @('Enable'); SharePoint = @(); Workloads = 'Exchange'
            Lead = 'Tenant-wide DLP policies are active for Exchange, but these workloads are included in E3 licenses -- deploying' }
        @{ Shape = 'simulation with notifications'; Exchange = @('TestWithNotifications'); SharePoint = @(); Workloads = 'Exchange'
            Lead = 'Tenant-wide DLP policies for Exchange run in simulation mode only. E3 licenses include these workloads -- deploying' }
        @{ Shape = 'silent simulation'; Exchange = @('TestWithoutNotifications'); SharePoint = @(); Workloads = 'Exchange'
            Lead = 'Tenant-wide DLP policies for Exchange run in simulation mode only. E3 licenses include these workloads -- deploying' }
        @{ Shape = 'one of each on one workload'; Exchange = @('TestWithNotifications', 'Enable'); SharePoint = @(); Workloads = 'Exchange'
            Lead = 'Tenant-wide DLP policies are active for Exchange, but these workloads are included in E3 licenses -- deploying' }
        @{ Shape = 'one of each, enforced first'; Exchange = @('Enable', 'TestWithNotifications'); SharePoint = @(); Workloads = 'Exchange'
            Lead = 'Tenant-wide DLP policies are active for Exchange, but these workloads are included in E3 licenses -- deploying' }
        @{ Shape = 'simulation beside a policy that is off'; Exchange = @('TestWithNotifications', 'Disable'); SharePoint = @(); Workloads = 'Exchange'
            Lead = 'Tenant-wide DLP policies for Exchange run in simulation mode only. E3 licenses include these workloads -- deploying' }
        @{ Shape = 'enforcement on one workload and simulation on another'; Exchange = @('Enable'); SharePoint = @('TestWithNotifications'); Workloads = 'Exchange, SharePoint'
            Lead = 'Tenant-wide DLP policies are active for Exchange, and in simulation mode only for SharePoint, but these workloads are included in E3 licenses -- deploying' }
    ) {
        $policies = @(
            @($Exchange | ForEach-Object { script:New-WordingPolicy -Mode $_ })
            @($SharePoint | ForEach-Object { script:New-WordingPolicy -Mode $_ -Location 'SharePointLocation' })
        )
        $cards = @(script:Get-Wording285 (script:New-WordingData $policies -E3 $true -E3Any $true -Workloads $Workloads))
        (@($cards | ForEach-Object Tag) -join ',') | Should -BeExactly 'PURVIEW_DLP_OVERLAP'
        $cards[0].Text | Should -BeLikeExactly "$Lead Teams Chat or Endpoint DLP (E5-exclusive)*"
    }
    It '285 tells an account in a scoped policy that the tenant-wide policy is in <Shape>' -ForEach @(
        @{ Shape = 'enforcement'; Mode = 'Enable'; Lead = 'Tenant-wide DLP covers only E3-level workloads (Exchange/SharePoint/OneDrive) -- deploying' }
        @{ Shape = 'simulation'; Mode = 'TestWithNotifications'; Lead = 'Tenant-wide DLP targets only E3-level workloads (Exchange/SharePoint/OneDrive), in simulation mode only -- deploying' }
        @{ Shape = 'enforcement on one workload and simulation on another'; Mode = 'Enable'; Also = 'TestWithNotifications'
            Lead = 'Tenant-wide DLP targets only E3-level workloads (Exchange/SharePoint/OneDrive), in simulation mode only for SharePoint -- deploying' }
    ) {
        $policies = @(script:New-WordingPolicy -Mode $Mode)
        $workloads = 'Exchange'
        if ($Also) { $policies += script:New-WordingPolicy -Mode $Also -Location 'SharePointLocation'; $workloads = 'Exchange, SharePoint' }
        $data = script:New-WordingData $policies -E3 $true -E3Any $true -Workloads $workloads
        $held = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$held.Add('OneDrive')
        $data.DlpUserScope = @{ $script:upn = @{ Policies = @('Synthetic policy'); Workloads = $held } }
        $cards = @(script:Get-Wording285 $data)
        (@($cards | ForEach-Object Tag) -join ',') | Should -BeExactly 'PURVIEW_DLP_SCOPE'
        $cards[0].Text | Should -BeLikeExactly "User is in scope of DLP policies (Synthetic policy) covering OneDrive. $Lead*"
    }
}

Describe '260 and 285 keep premium DLP in simulation mode apart from enforced premium DLP' {
    # The policies go through the production collector, so the coverage flags, the targeted workloads and the
    # per-user scope are the ones a run would hand the two cards.
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ComplianceCollection.psm1" -Force -DisableNameChecking
        $script:premiumCards = @($script:all | Where-Object { $_.Tag -in 'BIZ_PREMIUM_WASTE', 'PURVIEW_UNDERUTILIZED' })

        function script:New-PremiumPolicy {
            param([string]$Mode = 'Enable', [ValidateSet('TeamsLocation', 'EndpointDlpLocation')][string]$Location = 'TeamsLocation',
                  [string]$Entry = 'All', [object[]]$Except = @(), [string]$Name = 'Premium policy')
            $prefix = $Location -replace 'Location$', ''
            $policy = [ordered]@{ Name = $Name; Mode = $Mode; Enabled = $true; PolicyRBACScopes = @() }
            $policy[$Location] = @($Entry)
            $policy["${Location}Exception"] = @($Except)
            $policy["${prefix}AdaptiveScopes"] = @()
            $policy["${prefix}AdaptiveScopesException"] = @()
            [pscustomobject]$policy
        }
        function script:New-TenantWideExchange([string]$Mode = 'Enable') {
            script:New-DlpPolicy -Mode $Mode -Replace @{ Name = 'Mail policy'; PolicyRBACScopes = @() }
        }
        function script:New-NamedExchange([string]$Entry) {
            script:New-DlpPolicy -Exchange @($Entry) -Replace @{ Name = 'Scoped mail policy'; PolicyRBACScopes = @() }
        }
        function script:Get-PremiumPosture($Policies, [switch]$PartlyRead) {
            InModuleScope ComplianceCollection -Parameters @{ Policies = @($Policies); PartlyRead = [bool]$PartlyRead; Upn = $script:upn } {
                param($Policies, $PartlyRead, $Upn)
                function Get-MgOrganization { [CmdletBinding()] param() }
                function Get-MgUser { [CmdletBinding()] param([switch]$All, $Property) }
                function Get-MgGroup { [CmdletBinding()] param($Filter, $Search, $Top, $Property, $ConsistencyLevel) }
                function Get-MgGroupMember { [CmdletBinding()] param($GroupId, [switch]$All, $Property) }
                function Connect-IPPSSession { [CmdletBinding()] param($AppId, $CertificateThumbPrint, $Organization, [switch]$ShowBanner) }
                function Get-DlpCompliancePolicy { [CmdletBinding()] param() }
                function Get-Label { [CmdletBinding()] param() }
                function Get-RetentionCompliancePolicy { [CmdletBinding()] param() }
                Mock Get-MgOrganization { [pscustomobject]@{ VerifiedDomains = @([pscustomobject]@{ Name = 'contoso.onmicrosoft.com'; IsInitial = $true }) } }
                Mock Connect-IPPSSession { }
                Mock Get-Label { }
                Mock Get-RetentionCompliancePolicy { }
                Mock Get-MgUser { [pscustomobject]@{ Id = 'u-1'; UserPrincipalName = $Upn; DisplayName = 'One' } }
                Reset-LoaGroupMembershipState -Access Granted
                Mock Get-MgGroup { if ("$Filter" -like "*'Pilot group'*") { [pscustomobject]@{ Id = 'g-1'; DisplayName = 'Pilot group' } } }
                Mock Get-MgGroupMember { [pscustomobject]@{ AdditionalProperties = @{ userPrincipalName = $Upn } } }
                Mock Get-DlpCompliancePolicy { $Policies; if ($PartlyRead) { Write-Error 'the service stopped answering' } }
                Get-CompliancePosture -ConnectionState @{ ClientId = 'c'; TenantId = 't'; CertificateThumbprint = 'h' }
            }
        }
        function script:Get-Premium285($Data) {
            $ctx = script:New-DlpCtx -Skus @('SPE_E5')
            $ctx.Capabilities = @{ eDiscoveryPremium = $true; AuditPremium = $true; InsiderRisk = $true }
            $ctx.TeamsChatMsg = 12
            @(Invoke-Scenarios $script:premiumCards $ctx (script:New-DlpTenant -Compliance $Data) | Where-Object Tag -like 'PURVIEW*')
        }
        function script:Get-Premium260($Data) {
            $ctx = script:New-DlpCtx -Skus @('SPB', 'M365_PURVIEW_SUITE_BUSINESS')
            $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
            $tenant = script:New-DlpTenant -Compliance $Data; $tenant.ManagedDevicesLoaded = $true
            @(Invoke-Scenarios $script:premiumCards $ctx $tenant | Where-Object Tag -eq 'BIZ_PURVIEW_REVIEW')
        }
        # The sentences under test, once.
        $script:simTeams = 'A tenant-wide DLP policy for Teams chat is in simulation mode and enforces nothing.'
        $script:simEndpoint = 'A tenant-wide DLP policy for Endpoint DLP is in simulation mode and enforces nothing.'
        $script:overlapE3 = 'Tenant-wide DLP policies are active for Exchange, but these workloads are included in E3 licenses -- enforcing Teams Chat or Endpoint DLP (E5-exclusive) tenant-wide is what would justify the E5 Compliance premium.'
        $script:enforcingAlone = 'Enforcing Teams Chat or Endpoint DLP (E5-exclusive) tenant-wide is what would justify the E5 Compliance premium.'
    }

    It 'both cards write the EUR 0 review for <Workload> on All in <Mode>' -ForEach @(
        foreach ($workload in @(@{ Workload = 'Teams chat'; Location = 'TeamsLocation' }, @{ Workload = 'Endpoint DLP'; Location = 'EndpointDlpLocation' })) {
            foreach ($mode in 'TestWithNotifications', 'TestWithoutNotifications') {
                @{ Workload = $workload.Workload; Location = $workload.Location; Mode = $mode }
            }
        }
    ) {
        $sim = if ($Workload -eq 'Teams chat') { $script:simTeams } else { $script:simEndpoint }
        $data = script:Get-PremiumPosture @((script:New-TenantWideExchange), (script:New-PremiumPolicy -Mode $Mode -Location $Location))
        $data.DlpHasE5Coverage | Should -BeTrue -Because 'the case is about a policy the collector counts as tenant-wide'
        $c260 = @(script:Get-Premium260 $data)
        $c260.Count | Should -Be 1
        $c260[0].Text | Should -BeLikeExactly "*/mo). $sim Before removing to save costs, *"
        $c285 = @(script:Get-Premium285 $data)
        (@($c285 | ForEach-Object Tag) -join ',') | Should -BeExactly 'PURVIEW_DLP_OVERLAP'
        $c285[0].Text | Should -BeLikeExactly "$($script:overlapE3) $sim*"
        foreach ($card in @($c260[0], $c285[0])) {
            $card.Savings | Should -BeOfType ([decimal])
            $card.Savings | Should -Be 0
            $card.Confidence | Should -BeExactly 'Review'
            # The simulated workload is not called missing (a workload no policy targets still may be).
            $card.Text | Should -Not -Match "$Workload[^.]*not deployed"
            $card.Text | Should -Not -BeLike '*neither is currently detected*'
        }
    }
    It '285 writes it where no E3-level policy is tenant-wide (<Shape>)' -ForEach @(
        @{ Shape = 'no other policy' }
        @{ Shape = 'a named Exchange policy' }
    ) {
        $policies = @(script:New-PremiumPolicy -Mode 'TestWithNotifications')
        if ($Shape -ne 'no other policy') { $policies += script:New-NamedExchange 'other@test.invalid' }
        $cards = @(script:Get-Premium285 (script:Get-PremiumPosture $policies))
        (@($cards | ForEach-Object Tag) -join ',') | Should -BeExactly 'PURVIEW_DLP_OVERLAP'
        $cards[0].Text | Should -BeLikeExactly "$($script:simTeams) $($script:enforcingAlone) The user sent 12 Teams Chat messages.*"
        $cards[0].Savings | Should -Be 0
    }
    It 'names each workload that is only simulated' {
        $data = script:Get-PremiumPosture @(
            (script:New-PremiumPolicy -Mode 'TestWithNotifications')
            (script:New-PremiumPolicy -Mode 'TestWithoutNotifications' -Location 'EndpointDlpLocation' -Name 'Device policy'))
        @(script:Get-Premium260 $data)[0].Text | Should -BeLikeExactly "*/mo). $($script:simTeams) $($script:simEndpoint) Before removing *"
        @(script:Get-Premium285 $data)[0].Text | Should -BeLikeExactly "$($script:simTeams) $($script:simEndpoint) $($script:enforcingAlone)*"
    }
    It 'control: neither card reviews a premium policy that is enforced tenant-wide (<Shape>)' -ForEach @(
        @{ Shape = 'Teams alone'; Also = $null }
        @{ Shape = 'beside a simulated Teams policy'; Also = 'TeamsLocation' }
        @{ Shape = 'beside a simulated Endpoint policy'; Also = 'EndpointDlpLocation' }
    ) {
        $policies = @(script:New-PremiumPolicy)
        if ($Also) { $policies += script:New-PremiumPolicy -Mode 'TestWithNotifications' -Location $Also -Name 'Simulated policy' }
        $data = script:Get-PremiumPosture $policies
        @(script:Get-Premium260 $data).Count | Should -Be 0
        @(script:Get-Premium285 $data).Count | Should -Be 0
    }
    It 'claims no simulation-only state beside an enforced All whose scope was not read' {
        $data = script:Get-PremiumPosture @(
            (script:New-PremiumPolicy -Mode 'TestWithNotifications')
            (script:New-PremiumPolicy -Except @('') -Name 'Unread policy'))
        @(script:Get-Premium260 $data).Count | Should -Be 0
        @(script:Get-Premium285 $data).Count | Should -Be 0
    }
    It 'keeps a policy for some users that is not in simulation apart from the simulated tenant-wide one (<Shape>)' -ForEach @(
        @{ Shape = 'named'; Entry = 'other@test.invalid'; Except = @() }
        @{ Shape = 'All with an exception'; Entry = 'All'; Except = @('other@test.invalid') }
    ) {
        $data = script:Get-PremiumPosture @(
            (script:New-PremiumPolicy -Mode 'TestWithNotifications')
            (script:New-PremiumPolicy -Entry $Entry -Except $Except -Name 'Limited policy'))
        $both = "$($script:simTeams) Another DLP policy, not in simulation mode, targets Teams chat for some users."
        @(script:Get-Premium260 $data)[0].Text | Should -BeLikeExactly "*/mo). $both Before removing *"
        @(script:Get-Premium285 $data)[0].Text | Should -BeLikeExactly "$both $($script:enforcingAlone)*"
    }
    It 'says a policy for some users that only runs in simulation is in simulation mode (<Shape>)' -ForEach @(
        @{ Shape = 'named'; Entry = 'other@test.invalid'; Except = @()
            Sentence = 'A DLP policy targets Teams chat for some users in simulation mode.' }
        @{ Shape = 'All with an exception'; Entry = 'All'; Except = @('other@test.invalid')
            Sentence = 'A DLP policy targets Teams chat for some users in simulation mode.' }
    ) {
        $data = script:Get-PremiumPosture @((script:New-TenantWideExchange), (script:New-PremiumPolicy -Mode 'TestWithNotifications' -Entry $Entry -Except $Except))
        @(script:Get-Premium260 $data)[0].Text | Should -BeLikeExactly "*/mo). $Sentence Before removing *"
        # Nothing premium is on All for everyone here, so the card still speaks of deploying, not of enforcing what is there.
        @(script:Get-Premium285 $data)[0].Text | Should -BeLikeExactly "*-- deploying Teams Chat or Endpoint DLP (E5-exclusive) tenant-wide is what would justify the E5 Compliance premium. $Sentence*"
    }
    It '260 says a simulated All whose scope was not read is configured in simulation mode' {
        $data = script:Get-PremiumPosture @(script:New-PremiumPolicy -Mode 'TestWithNotifications' -Except @(''))
        @(script:Get-Premium260 $data)[0].Text |
            Should -BeLikeExactly '*/mo). A DLP policy is configured to target Teams chat in simulation mode. The audit could not establish its full scope. Before removing *'
    }
    It 'on a partly read list, 260 names the simulated policy and 285 writes nothing' {
        $data = script:Get-PremiumPosture @(script:New-PremiumPolicy -Mode 'TestWithNotifications') -PartlyRead
        $data.DlpPoliciesLoaded | Should -BeFalse
        @(script:Get-Premium260 $data)[0].Text |
            Should -BeLikeExactly "*/mo). $($script:simTeams) The audit read only part of the policy list, so additional coverage is unknown. Before removing *"
        @(script:Get-Premium285 $data).Count | Should -Be 0
    }
    It 'a policy that is turned off is neither a simulation nor an enforcement' {
        $data = script:Get-PremiumPosture @(
            (script:New-TenantWideExchange)
            (script:New-PremiumPolicy -Mode 'TestWithNotifications')
            (script:New-PremiumPolicy -Mode 'Disable' -Name 'Off policy'))
        @(script:Get-Premium260 $data)[0].Text | Should -BeLikeExactly "*/mo). $($script:simTeams) Before removing *"
    }

    It '285 does not call the premium justified on a policy that names the user in simulation only (<Beside>)' -ForEach @(
        @{ Beside = 'tenant-wide E3'; E3 = $true }
        @{ Beside = 'no tenant-wide E3'; E3 = $false }
    ) {
        $policies = @(script:New-PremiumPolicy -Mode 'TestWithNotifications' -Entry $script:upn)
        if ($E3) { $policies += script:New-TenantWideExchange }
        $cards = @(script:Get-Premium285 (script:Get-PremiumPosture $policies))
        (@($cards | ForEach-Object Tag) -join ',') | Should -BeExactly 'PURVIEW_DLP_SCOPE'
        $cards[0].Text | Should -BeLikeExactly 'User is in scope of DLP policies (Premium policy) targeting Teams Chat. The DLP policies that name this user for Teams Chat run in simulation mode, which enforces nothing. Enforcing premium DLP would justify the E5 Compliance premium.*'
        $cards[0].Text | Should -Not -BeLike '*is justified*'
        $cards[0].Text | Should -Not -BeLike '*covering*'
    }
    It '285 keeps the enforced workload justified and names the simulated one' {
        $data = script:Get-PremiumPosture @(
            (script:New-PremiumPolicy -Mode 'TestWithNotifications' -Entry $script:upn)
            (script:New-PremiumPolicy -Location 'EndpointDlpLocation' -Entry $script:upn -Name 'Device policy'))
        $text = @(script:Get-Premium285 $data)[0].Text
        $text | Should -BeLikeExactly 'User is in scope of DLP policies (*) targeting Endpoint DLP, Teams Chat. Includes Endpoint DLP (E5-exclusive) -- E5 compliance entitlement is justified for this user. The DLP policies that name this user for Teams Chat run in simulation mode, which enforces nothing.*'
        $text | Should -Not -BeLike '*Enforcing premium DLP*' -Because 'one premium workload is already enforced for this account'
    }
    It '285 judges the account by the policies that name it, not by one that names somebody else' {
        $data = script:Get-PremiumPosture @(
            (script:New-PremiumPolicy -Mode 'TestWithNotifications' -Entry $script:upn)
            (script:New-PremiumPolicy -Entry 'other@test.invalid' -Name 'Other policy'))
        @(script:Get-Premium285 $data)[0].Text |
            Should -BeLikeExactly 'User is in scope of DLP policies (Premium policy) targeting Teams Chat. The DLP policies that name this user for Teams Chat run in simulation mode, which enforces nothing. Enforcing premium DLP would justify the E5 Compliance premium.*'
    }
    It '285 does not ask for enforcement where a narrowed All policy outside simulation may cover the account (<Workload>, E3 <E3>)' -ForEach @(
        @{ Workload = 'Teams Chat'; Location = 'TeamsLocation'; E3 = $true }
        @{ Workload = 'Teams Chat'; Location = 'TeamsLocation'; E3 = $false }
        @{ Workload = 'Endpoint DLP'; Location = 'EndpointDlpLocation'; E3 = $false }
    ) {
        $policies = @(
            (script:New-PremiumPolicy -Mode 'TestWithNotifications' -Location $Location -Entry $script:upn)
            (script:New-PremiumPolicy -Location $Location -Except 'other@test.invalid' -Name 'Narrowed policy'))
        if ($E3) { $policies += script:New-TenantWideExchange }
        $text = @(script:Get-Premium285 (script:Get-PremiumPosture $policies))[0].Text
        $text | Should -BeLikeExactly "User is in scope of DLP policies (Premium policy) targeting $Workload. The DLP policies that name this user for $Workload run in simulation mode, which enforces nothing. A DLP policy that is not in simulation mode targets $Workload for some users and may cover this user.*"
        $text | Should -Not -BeLike '*would justify*'
        $text | Should -Not -BeLike '*is justified*'
    }
    It '285 does not ask for enforcement where an enforced policy has a scope entry that did not resolve' {
        $data = script:Get-PremiumPosture @(
            (script:New-PremiumPolicy -Mode 'TestWithNotifications' -Entry $script:upn)
            (script:New-PremiumPolicy -Entry 'Nowhere group' -Name 'Group policy'))
        $data.DlpGroupScopeCount | Should -Be 1 -Because 'the case needs one unresolved entry'
        $text = @(script:Get-Premium285 $data)[0].Text
        $text | Should -BeLikeExactly '*which enforces nothing. A DLP policy that is not in simulation mode targets Teams Chat for some users and may cover this user.*'
        $text | Should -Not -BeLike '*would justify*'
    }
    It '285 control: an entry that did not resolve elsewhere does not make an enforced Teams chat policy cover the account (<Shape>)' -ForEach @(
        @{ Shape = 'on a simulated Teams policy'; Mode = 'TestWithoutNotifications'; Location = 'TeamsLocation' }
        @{ Shape = 'on an enforced Endpoint policy'; Mode = 'Enable'; Location = 'EndpointDlpLocation' }
        @{ Shape = 'on an enforced Exchange policy'; Mode = 'Enable'; Location = 'ExchangeLocation' }
    ) {
        $stray = if ($Location -eq 'ExchangeLocation') { script:New-NamedExchange 'Nowhere group' }
                 else { script:New-PremiumPolicy -Mode $Mode -Location $Location -Entry 'Nowhere group' -Name 'Stray policy' }
        $data = script:Get-PremiumPosture @(
            (script:New-PremiumPolicy -Mode 'TestWithNotifications' -Entry $script:upn)
            (script:New-PremiumPolicy -Entry 'other@test.invalid' -Name 'Other policy')
            $stray)
        $data.DlpGroupScopeCount | Should -Be 1 -Because 'the case needs one unresolved entry'
        $text = @(script:Get-Premium285 $data)[0].Text
        $text | Should -BeLikeExactly '*which enforces nothing. Enforcing premium DLP would justify the E5 Compliance premium.*'
        $text | Should -Not -BeLike '*may cover this user*'
    }
    It '285 control: it still asks for enforcement where no policy outside simulation may cover the account (<Shape>)' -ForEach @(
        @{ Shape = 'the narrowed All policy is simulated too'; Mode = 'TestWithoutNotifications'; Entry = 'All'; Location = 'TeamsLocation' }
        @{ Shape = 'the unresolved entry belongs to a simulated policy'; Mode = 'TestWithoutNotifications'; Entry = 'Nowhere group'; Location = 'TeamsLocation' }
        @{ Shape = 'the narrowed All policy is for the other workload'; Mode = 'Enable'; Entry = 'All'; Location = 'EndpointDlpLocation' }
        @{ Shape = 'the narrowed All policy is off'; Mode = 'Disable'; Entry = 'All'; Location = 'TeamsLocation' }
    ) {
        $except = @(); if ($Entry -eq 'All') { $except = @('other@test.invalid') }
        $data = script:Get-PremiumPosture @(
            (script:New-PremiumPolicy -Mode 'TestWithNotifications' -Entry $script:upn)
            (script:New-PremiumPolicy -Mode $Mode -Location $Location -Entry $Entry -Except $except -Name 'Second policy'))
        $text = @(script:Get-Premium285 $data)[0].Text
        $text | Should -BeLikeExactly '*which enforces nothing. Enforcing premium DLP would justify the E5 Compliance premium.*'
        $text | Should -Not -BeLike '*may cover this user*'
    }
    It '285 does not read an enforced policy that names the account for Exchange as enforcing Teams chat for it (named by <Route>)' -ForEach @(
        @{ Route = 'address' }
        @{ Route = 'display name' }
        @{ Route = 'group' }
    ) {
        $entry = @{ 'address' = $script:upn; 'display name' = 'One'; 'group' = 'Pilot group' }[$Route]
        $mixed = script:New-PremiumPolicy -Entry 'other@test.invalid' -Name 'Mixed policy'
        $mixed | Add-Member -NotePropertyName ExchangeLocation -NotePropertyValue @($entry)
        $data = script:Get-PremiumPosture @((script:New-PremiumPolicy -Mode 'TestWithNotifications' -Entry $entry), $mixed)
        $data.DlpUserScope[$script:upn].Policies | Should -Contain 'Mixed policy' -Because 'the case needs the enforced policy to name the account for Exchange'
        $text = @(script:Get-Premium285 $data)[0].Text
        $text | Should -BeLikeExactly 'User is in scope of DLP policies (*) targeting Exchange, Teams Chat. The DLP policies that name this user for Teams Chat run in simulation mode, which enforces nothing. Enforcing premium DLP would justify the E5 Compliance premium.*'
        $text | Should -Not -BeLike '*is justified*'
    }
    It '285 control: an enforced policy that names the account for Teams chat justifies it (named by <Route>)' -ForEach @(
        @{ Route = 'address' }
        @{ Route = 'display name' }
        @{ Route = 'group' }
    ) {
        $entry = @{ 'address' = $script:upn; 'display name' = 'One'; 'group' = 'Pilot group' }[$Route]
        $data = script:Get-PremiumPosture @(
            (script:New-PremiumPolicy -Mode 'TestWithNotifications' -Entry $entry)
            (script:New-PremiumPolicy -Entry $entry -Name 'Enforced policy'))
        @(script:Get-Premium285 $data)[0].Text |
            Should -BeLikeExactly 'User is in scope of DLP policies (*) covering Teams Chat. Includes Teams Chat (E5-exclusive) -- E5 compliance entitlement is justified for this user.*'
    }
    It '285 control: an enforced policy beside a simulated one for the same workload stays justified' {
        $data = script:Get-PremiumPosture @(
            (script:New-PremiumPolicy -Mode 'TestWithNotifications' -Entry $script:upn)
            (script:New-PremiumPolicy -Entry $script:upn -Name 'Enforced policy'))
        @(script:Get-Premium285 $data)[0].Text |
            Should -BeLikeExactly 'User is in scope of DLP policies (*) covering Teams Chat. Includes Teams Chat (E5-exclusive) -- E5 compliance entitlement is justified for this user.*'
    }
    It '285 tells an account in an E3-level policy what the tenant enforces, the premium policy being simulated (<Shape>)' -ForEach @(
        @{ Shape = 'E3 enforced'; Mode = 'Enable'
            Claim = 'Tenant-wide DLP enforces only E3-level workloads (Exchange/SharePoint/OneDrive)' }
        @{ Shape = 'E3 simulated too'; Mode = 'TestWithNotifications'
            Claim = 'Tenant-wide DLP for E3-level workloads (Exchange/SharePoint/OneDrive) runs in simulation mode only' }
    ) {
        $held = [pscustomobject]@{ Name = 'Held policy'; Mode = 'Enable'; Enabled = $true; OneDriveLocation = @($script:upn); PolicyRBACScopes = @() }
        $data = script:Get-PremiumPosture @((script:New-TenantWideExchange $Mode), $held, (script:New-PremiumPolicy -Mode 'TestWithNotifications'))
        $cards = @(script:Get-Premium285 $data)
        (@($cards | ForEach-Object Tag) -join ',') | Should -BeExactly 'PURVIEW_DLP_SCOPE'
        $cards[0].Text | Should -BeLikeExactly "User is in scope of DLP policies (Held policy) covering OneDrive. $Claim -- enforcing Teams Chat or Endpoint DLP (E5-exclusive) tenant-wide is what would justify the E5 Compliance premium. $($script:simTeams)*"
    }
    It '285 names the E3-level workload that is only simulated beside one that is enforced, the premium policy being simulated' {
        $held = [pscustomobject]@{ Name = 'Held policy'; Mode = 'Enable'; Enabled = $true; OneDriveLocation = @($script:upn); PolicyRBACScopes = @() }
        $site = [pscustomobject]@{ Name = 'Site policy'; Mode = 'TestWithNotifications'; Enabled = $true; SharePointLocation = @('All'); SharePointLocationException = @()
            SharePointAdaptiveScopes = @(); SharePointAdaptiveScopesException = @(); PolicyRBACScopes = @() }
        $data = script:Get-PremiumPosture @((script:New-TenantWideExchange), $site, $held, (script:New-PremiumPolicy -Mode 'TestWithNotifications'))
        @(script:Get-Premium285 $data)[0].Text | Should -BeLikeExactly "User is in scope of DLP policies (Held policy) covering OneDrive. Tenant-wide DLP targets E3-level workloads (Exchange/SharePoint/OneDrive), in simulation mode only for SharePoint -- enforcing Teams Chat or Endpoint DLP (E5-exclusive) *"
    }
    It '285 names the simulated tenant-wide policy to an account in an E3-level policy where no E3-level policy is tenant-wide' {
        $held = [pscustomobject]@{ Name = 'Held policy'; Mode = 'Enable'; Enabled = $true; OneDriveLocation = @($script:upn); PolicyRBACScopes = @() }
        $cards = @(script:Get-Premium285 (script:Get-PremiumPosture @($held, (script:New-PremiumPolicy -Mode 'TestWithNotifications'))))
        (@($cards | ForEach-Object Tag) -join ',') | Should -BeExactly 'PURVIEW_DLP_SCOPE'
        $cards[0].Text | Should -BeLikeExactly "User is in scope of DLP policies (Held policy) covering OneDrive. $($script:simTeams)*"
    }

    It '285 counts unresolved scope entries, not policies (<Count>)' -ForEach @(
        @{ Count = 1; First = @('Synthetic group'); Second = @('Synthetic group')
            Note = 'NOTE: 1 DLP policy scope entry (such as a group name) could not be resolved to accounts -- this user may be covered through it.' }
        @{ Count = 3; First = @('Group one', 'Group two', 'Group three'); Second = @()
            Note = 'NOTE: 3 DLP policy scope entries (such as group names) could not be resolved to accounts -- this user may be covered through one of them.' }
    ) {
        $policies = @(foreach ($entries in @($First, $Second)) {
            if (-not $entries) { continue }
            $policy = script:New-NamedExchange 'other@test.invalid'
            $policy.ExchangeLocation = [System.Collections.ArrayList]@($entries)
            $policy
        })
        $data = script:Get-PremiumPosture $policies
        $data.DlpGroupScopeCount | Should -Be $Count
        $cards = @(script:Get-Premium285 $data)
        (@($cards | ForEach-Object Tag) -join ',') | Should -BeExactly 'PURVIEW_DLP_EXCLUDED'
        $cards[0].Text | Should -BeLikeExactly "* $Note*"
        $cards[0].Text | Should -Not -BeLike '*policies target groups*'
    }
}

Describe 'Test-LoaHoldsExchangeDlpRight reads each way a licence carries the right' {
    It 'answers <Expected> for <Why>' -ForEach @(
        @{ Why = 'Exchange Online (Plan 2)'; Sku = 'EXCHANGEENTERPRISE'; Expected = $true }
        @{ Why = 'the Exchange Online (Plan 2) service plan name'; Sku = 'EXCHANGE_S_ENTERPRISE'; Expected = $true }
        @{ Why = 'SharePoint Online (Plan 2)'; Sku = 'SHAREPOINTENTERPRISE'; Expected = $true }
        @{ Why = 'OneDrive for Business (Plan 2)'; Sku = 'WACONEDRIVEENTERPRISE'; Expected = $true }
        @{ Why = 'a plan profile marked for DLP, with no bundle row'; Sku = 'SPB'; Expected = $true }
        @{ Why = 'a bundle row naming Exchange Online (Plan 2) as the catalogue does, with no plan profile'; Sku = 'SYNTHETIC_SUITE'; Expected = $true }
        @{ Why = 'a bundle row naming the service plan instead'; Sku = 'SYNTHETIC_PLANROW'; Expected = $true }
        @{ Why = 'a zero-width character inside the part number'; Sku = "SYNTHETIC$([char]0x200B)_SUITE"; Expected = $true }
        @{ Why = 'Exchange Online (Plan 1)'; Sku = 'EXCHANGESTANDARD'; Expected = $false }
        @{ Why = 'a bundle row without the right'; Sku = 'SYNTHETIC_PLAIN'; Expected = $false }
    ) {
        $data = @{ SuiteIncludes = @{ SYNTHETIC_SUITE = @('EXCHANGEENTERPRISE'); SYNTHETIC_PLANROW = @('EXCHANGE_S_ENTERPRISE'); SYNTHETIC_PLAIN = @('EXCHANGESTANDARD') }
            FriendlyNames = $script:sku.FriendlyNames; MonthlyPrices = $script:sku.MonthlyPrices }
        Test-LoaHoldsExchangeDlpRight -Skus @($Sku) -Tenant @{ SkuData = $data } | Should -Be $Expected
    }
    It 'reads every catalogue bundle row that names Exchange Online (Plan 2) as carrying the right, profile or not' {
        $rows = @($script:sku.SuiteIncludes.Keys | Where-Object { @($script:sku.SuiteIncludes[$_]) -contains 'EXCHANGEENTERPRISE' })
        $rows.Count | Should -BeGreaterThan 20
        foreach ($row in $rows) {
            $data = @{ SuiteIncludes = @{ SYNTHETIC_SUITE = @($script:sku.SuiteIncludes[$row]) } }
            Test-LoaHoldsExchangeDlpRight -Skus @('SYNTHETIC_SUITE') -Tenant @{ SkuData = $data } | Should -BeTrue -Because $row
        }
    }
    It 'holds a part number the catalogue does not know at all' {
        $tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:sku }
        Test-LoaHoldsExchangeDlpRight -Skus @('MICROSOFT_365_E7_(no_Teams)') -Tenant $tenant | Should -BeTrue
        Test-LoaHoldsExchangeDlpRight -Skus @('SYNTHETIC_UNLISTED') -Tenant $tenant | Should -BeTrue
    }
    It 'does not ask over an add-on the catalogue knows by name or price only: <Sku>' -ForEach @(
        @{ Sku = 'VISIOCLIENT' }
        @{ Sku = 'Microsoft_365_Copilot' }
        @{ Sku = 'EXCHANGEARCHIVE_ADDON' }
        @{ Sku = 'CPC_E_2C_4GB_64GB' }
    ) {
        Test-LoaHoldsExchangeDlpRight -Skus @($Sku) -Tenant @{ SkuData = $script:sku } | Should -BeFalse
    }
    # The gap that let Microsoft 365 E7 through: a licence with a price or a name and no plan data read as "no right".
    It 'answers for every catalogued licence that is named like a plan with the right and has no plan data' {
        $noRight = @(
            'CMPA_addon', 'CMPA_addon_GCC', 'Compliance_Program_for_Microsoft_Cloud', 'COMPLIANCE_AUDIT_10YEAR', 'M365_COMPLIANCE_AUDIT_10YEAR'
            'EQUIVIO_ANALYTICS', 'EQUIVIO_ANALYTICS_GOV', 'LITEPACK_P2', 'STANDARDWOFFPACK', 'EMSPREMIUM_USGOV_GCCHIGH', 'E3_VDA_only', 'EMSPREMIUM_GOV', 'EMS_EDU_FACULTY', 'EMS_GOV', 'Microsoft_365_E3_Extra_Features'
            'WIN10_ENT_A3_FAC', 'WIN10_ENT_A3_STU', 'WIN10_ENT_A5_FAC', 'WIN10_PRO_ENT_SUB', 'WIN10_VDA_E3', 'WIN10_VDA_E5', 'WIN_ENT_E5', 'WINE5_GCC_COMPAT'
        )
        $data = $script:sku
        $known = @($data.FriendlyNames.Keys) + @($data.MonthlyPrices.Keys) | Sort-Object -Unique
        $checked = 0
        foreach ($part in $known) {
            $name = "$($data.FriendlyNames[$part])"
            # An underscore ends a grade as a space does ("Office 365 E3_USGOV_DOD"), so \b is not used. Any grade from 2 up.
            $likely = $name -match '(?<![A-Za-z0-9])[EAG][2-9](?![A-Za-z0-9])|Business Premium|Exchange Online \(Plan 2\)|Purview|Compliance' -or
                $part -match '(^|_)[EAG][2-9](_|$)'
            if (-not $likely -or (Get-PlanCapabilities $part) -or $data.SuiteIncludes.ContainsKey($part)) { continue }
            $checked++
            Test-LoaHoldsExchangeDlpRight -Skus @($part) -Tenant @{ SkuData = $data } | Should -Be ($noRight -notcontains $part) -Because "$part ($name)"
        }
        $checked | Should -BeGreaterThan 40
        # A part number on the reviewed list that left the catalogue would pass as unknown and hide nothing: it must still exist.
        @($noRight | Where-Object { $known -notcontains $_ }).Count | Should -Be 0
    }
    It 'answers true for <Sku>, which the walk above does not reach' -ForEach @(
        @{ Sku = 'EOP_ENTERPRISE_PREMIUM' }
        @{ Sku = 'ENTERPRISEPACK_USGOV_DOD' }
        @{ Sku = 'ENTERPRISEPACK_USGOV_GCCHIGH' }
        @{ Sku = 'SPE_F5_COMP' }
        @{ Sku = 'SPE_F5_SECCOMP' }
        @{ Sku = 'PURVIEW_SUITE_FLW' }
    ) {
        Test-LoaHoldsExchangeDlpRight -Skus @($Sku) -Tenant @{ SkuData = $script:sku } | Should -BeTrue
    }
    It 'answers true for F5 Security and Compliance under its older part number, whose plan data omits the right' {
        Test-LoaHoldsExchangeDlpRight -Skus @('M365_SECURITY_COMPLIANCE_FOR_FLW') -Tenant @{ SkuData = $script:sku } | Should -BeTrue
    }
    It 'answers false for no licence at all' {
        Test-LoaHoldsExchangeDlpRight -Skus @() -Tenant @{ SkuData = @{ SuiteIncludes = @{} } } | Should -BeFalse
        Test-LoaHoldsExchangeDlpRight -Skus @('', $null) -Tenant $null | Should -BeFalse
    }
}

# Audit finding 37, the remaining routes: the free Mail Contact conversion (135), the Exchange-only move (256), the
# Frontline moves (080), the Business Standard move (260), and a duplicate removal beside a held suite move.
Describe 'The remaining routes that remove the Exchange DLP right' {
    BeforeAll {
        $script:s080 = $script:all | Where-Object Tag -eq 'FRONTLINE'
        $script:s135 = $script:all | Where-Object Tag -eq 'FORWARDING_MAILBOX'
        $script:s256 = $script:all | Where-Object Tag -eq 'EXO_ONLY_DOWNGRADE'
        $script:s260 = $script:all | Where-Object Tag -eq 'BIZ_PREMIUM_WASTE'
        $script:read = @{
            Clear   = script:New-DlpData
            Covered = script:New-CoveredData
            Unread  = script:New-DlpData -Loaded $false -DlpLoaded $false -ReadState 'Failed'
        }
        function script:New-RouteTenant([string]$Read) {
            $t = script:New-DlpTenant -Compliance $script:read[$Read]
            $t.AvailableData = @('ActivityData', 'EmailAppUsageData', 'M365AppUsageData', 'TeamsDeviceData', 'ActivationsData', 'PstnData', 'SignInData')
            $t.PstnCallProfile = @{}; $t.PstnDataComplete = $true; $t.PstnDirectRoutingLoaded = $true; $t.PstnDirectRoutingComplete = $true; $t.PstnWindowDays = 90; $t.ReportPeriod = 'D90'
            $t.CaDataLoaded = $true; $t.ManagedDevicesLoaded = $true; $t.MdoCoverageChecked = $true; $t.TenantFamily = 'Enterprise'
            $t
        }
        function script:Get-Route($Scenario, $Ctx, $Tenant) { @(Invoke-Scenarios @($Scenario) $Ctx $Tenant) }
        function script:Assert-Held($Rec, [string[]]$Removed) {
            $Rec.Savings | Should -Be 0
            $Rec.Confidence | Should -Be 'Review'
            $Rec.Tier | Should -Be 2
            $Rec.Metadata['RemediationIneligible'] | Should -BeTrue
            @($Rec.Metadata['ExchangeDlpBlockedSkus']) | Should -Be $Removed
            $Rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
            $Rec.Text | Should -BeLike '*Verify the remaining Exchange DLP licence before *'
            $Rec.Text | Should -Not -Match 'Potential|/yr|Annual cost|netted out|would free|would be worth|is an option|may be worth'
        }
        function script:New-ForwardCtx([string[]]$Skus, [string]$Arm, [switch]$Internal) {
            $c = script:New-DlpCtx -Skus $Skus
            $c.ActiveUser = 'row'; $c.ForwardingTarget = 'someone@other.invalid'; $c.ForwardingIsExternal = -not $Internal; $c.DeliverAndForward = $false
            $c.Email = [pscustomobject]@{ 'Send Count' = '0'; 'Receive Count' = '0'; 'Read Count' = '0' }
            if ($Arm -eq 'dormant') { $c.IsDormant = $true; $c.DaysSinceSignIn = 200; $c.LastSignIn = '2026-01-01' }
            else { $c.EmailIntensity = 'Low'; $c.LastSignIn = '2026-09-01' }
            $c
        }
        function script:New-EmailOnlyCtx([string[]]$Skus) {
            $c = script:New-DlpCtx -Skus $Skus
            $c.ActiveUser = 'row'; $c.HasAnyActivity = $true; $c.EmailTotal = 20; $c.EmailSend = 10; $c.EmailReceive = 10
            $c.TeamsTotal = 0; $c.UsesDesktop = $false; $c.SPTotal = 0; $c.ODTotal = 0
            $c
        }
        function script:New-WebCtx([string[]]$Skus) {
            $c = script:New-DlpCtx -Skus $Skus
            $c.ActiveUser = 'row'; $c.HasAnyActivity = $true; $c.UsesDesktop = $false; $c.UsesWeb = $true
            $c.M365App = [pscustomobject]@{ x = 1 }; $c.MailboxSizeMB = 100; $c.ODStorageMB = 100; $c.TeamsTotal = 20; $c.ODTotal = 5; $c.SPTotal = 5
            $c
        }
        function script:New-ArchiveCtx([string[]]$Skus) {
            $c = script:New-WebCtx $Skus
            $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active'; $c.MailboxSizeMB = 5120
            $c
        }
        function script:New-BizCtx([string[]]$Skus) {
            $c = script:New-DlpCtx -Skus $Skus
            $c.ActiveUser = 'row'; $c.HasAnyActivity = $true; $c.UsesDesktop = $false; $c.TeamsTotal = 20
            $c.MatchedScopedCaPolicy = $false; $c.ManagedDeviceCount = 0
            $c.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:sku.SuiteIncludes -DisabledPlans @() -LicenseOffTokens $null
            $c
        }
    }

    Context '135, the free Mail Contact conversion (<Arm> arm)' -ForEach @(@{ Arm = 'dormant' }, @{ Arm = 'low-mail' }) {
        It 'books the licence on a complete empty read and says nothing about DLP' {
            $r = script:Get-Route $script:s135 (script:New-ForwardCtx @('SPE_E3') $Arm) (script:New-RouteTenant 'Clear')
            $r.Count | Should -Be 1
            $r[0].Savings | Should -BeGreaterThan 0
            $r[0].Text | Should -Match 'Mail Contact'
            $r[0].Text | Should -Not -Match 'data loss'
            $r[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        }
        It 'holds it where the read is <Read>' -ForEach @(@{ Read = 'Covered'; Key = 'sCovered' }, @{ Read = 'Unread'; Key = 'sUnresolved' }) {
            $r = script:Get-Route $script:s135 (script:New-ForwardCtx @('SPE_E3') $Arm) (script:New-RouteTenant $Read)
            $r.Count | Should -Be 1
            script:Assert-Held $r[0] @('SPE_E3')
            $r[0].Text | Should -BeLike '*would remove the mailbox and the license, so that conversion is not proposed while this is open.*'
            $r[0].Text | Should -BeLike "*$((Get-Variable -Name $Key -Scope Script).Value) Verify the remaining Exchange DLP licence before removing the license.*"
        }
        It 'holds it beside SharePoint Online Plan 2, which the conversion removes too' {
            $r = script:Get-Route $script:s135 (script:New-ForwardCtx @('SPE_E3', 'SHAREPOINTENTERPRISE') $Arm) (script:New-RouteTenant 'Covered')
            script:Assert-Held $r[0] @('SPE_E3', 'SHAREPOINTENTERPRISE')
        }
        It 'books it for a mailbox that never held the right' {
            $r = script:Get-Route $script:s135 (script:New-ForwardCtx @('EXCHANGESTANDARD') $Arm) (script:New-RouteTenant 'Covered')
            $r[0].Savings | Should -BeGreaterThan 0
            $r[0].Text | Should -Not -Match 'data loss'
        }
        It 'notes the open DLP question where the card already books nothing over other activity' {
            foreach ($read in 'Clear', 'Covered') {
                $ctx = script:New-ForwardCtx @('SPE_E3') $Arm; $ctx.TeamsMeetingsOrganized = 3
                $r = script:Get-Route $script:s135 $ctx (script:New-RouteTenant $read)
                $r[0].Savings | Should -Be 0
                $r[0].Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -Be ($read -eq 'Covered')
                ($r[0].Text -match 'Verify the remaining Exchange DLP licence') | Should -Be ($read -eq 'Covered')
                $r[0].Text | Should -Match 'organized Teams meeting'
            }
        }
        It 'does not ask about an internal forward, which proposes no conversion' {
            $r = script:Get-Route $script:s135 (script:New-ForwardCtx @('SPE_E3') $Arm -Internal) (script:New-RouteTenant 'Covered')
            $r[0].Text | Should -Not -Match 'data loss'
            $r[0].Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeFalse
        }
    }

    Context '256, the Exchange-only move' {
        It 'books the <Sku> move to Plan 1 on a complete empty read' -ForEach @(@{ Sku = 'SPE_E3' }, @{ Sku = 'SPE_E5' }) {
            $r = script:Get-Route $script:s256 (script:New-EmailOnlyCtx @($Sku)) (script:New-RouteTenant 'Clear')
            $r.Count | Should -Be 1
            $r[0].Savings | Should -BeGreaterThan 0
            $r[0].Text | Should -Not -Match 'data loss'
            @($r[0].Metadata['FlaggedSkus']) | Should -Be @($Sku)
        }
        It 'holds the <Sku> move to Plan 1 where the read is <Read>' -ForEach @(
            @{ Sku = 'SPE_E3'; Read = 'Covered' }, @{ Sku = 'SPE_E3'; Read = 'Unread' }, @{ Sku = 'SPE_E5'; Read = 'Covered' }, @{ Sku = 'SPE_E5'; Read = 'Unread' }
        ) {
            $r = script:Get-Route $script:s256 (script:New-EmailOnlyCtx @($Sku)) (script:New-RouteTenant $Read)
            $r.Count | Should -Be 1
            script:Assert-Held $r[0] @($Sku)
            $r[0].Text | Should -BeLike '*carries no Exchange data loss prevention right, so the move is not proposed while this is open.*'
        }
        It 'quotes no netted amount on a held card beside a Conditional Access dependency and unchecked Defender coverage' {
            foreach ($read in 'Clear', 'Covered') {
                $ctx = script:New-EmailOnlyCtx @('SPE_E5'); $ctx.CaPolicies = 'Synthetic policy'
                $tenant = script:New-RouteTenant $read; $tenant.MdoCoverageChecked = $false; $tenant.ExoConnected = $false
                $r = script:Get-Route $script:s256 $ctx $tenant
                $r.Count | Should -Be 1
                if ($read -eq 'Clear') { $r[0].Text | Should -Match 'netted out of'; continue }
                script:Assert-Held $r[0] @('SPE_E5')
                $r[0].Text | Should -Match 'replacement add-ons would be needed to keep those'
                $r[0].Text | Should -Match 'whether a replacement add-on is needed is open'
            }
        }
        It 'keeps a move to Plan 2, which carries the right' {
            $money = foreach ($read in 'Clear', 'Covered') {
                $ctx = script:New-EmailOnlyCtx @('SPE_E5'); $ctx.MailboxSizeMB = 61440
                $r = script:Get-Route $script:s256 $ctx (script:New-RouteTenant $read)
                $r[0].Text | Should -Match 'Plan 2'
                $r[0].Text | Should -Not -Match 'data loss'
                $r[0].Savings
            }
            $money[0] | Should -BeGreaterThan 0
            $money[1] | Should -Be $money[0]
        }
        It 'books the move beside SharePoint Online Plan 2 and names it' {
            $r = script:Get-Route $script:s256 (script:New-EmailOnlyCtx @('SPE_E3', 'SHAREPOINTENTERPRISE')) (script:New-RouteTenant 'Covered')
            $r[0].Savings | Should -BeGreaterThan 0
            $r[0].Text | Should -BeLike '*SharePoint Online (Plan 2) stays on the account and carries the Exchange data loss prevention right*'
            $r[0].Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeFalse
        }
        It 'marks the Cloud PC card and drops its conditional figure' {
            $clear = script:New-EmailOnlyCtx @('SPE_E3'); $clear.HasCpcEnterprise = $true
            (script:Get-Route $script:s256 $clear (script:New-RouteTenant 'Clear'))[0].Text | Should -Match 'free approximately .+/yr'
            $ctx = script:New-EmailOnlyCtx @('SPE_E3'); $ctx.HasCpcEnterprise = $true
            $r = script:Get-Route $script:s256 $ctx (script:New-RouteTenant 'Covered')
            $r[0].Savings | Should -Be 0
            $r[0].Metadata['RemediationIneligible'] | Should -BeTrue
            @($r[0].Metadata['ExchangeDlpBlockedSkus']) | Should -Be @('SPE_E3')
            $r[0].Text | Should -BeLike '*Verify the remaining Exchange DLP licence before downgrading.*'
            $r[0].Text | Should -Not -Match 'free approximately|/yr|  '
        }
    }

    Context '080, the Frontline moves' {
        It 'books the Frontline move on a complete empty read' {
            $r = script:Get-Route $script:s080 (script:New-WebCtx @('SPE_E3')) (script:New-RouteTenant 'Clear')
            $r.Count | Should -Be 1
            $r[0].Tag | Should -Be 'FRONTLINE'
            $r[0].Savings | Should -BeGreaterThan 0
            $r[0].Text | Should -Not -Match 'data loss'
        }
        It 'holds it where the read is <Read>' -ForEach @(@{ Read = 'Covered' }, @{ Read = 'Unread' }) {
            $r = script:Get-Route $script:s080 (script:New-WebCtx @('SPE_E3')) (script:New-RouteTenant $Read)
            $r.Count | Should -Be 1
            $r[0].Tag | Should -Be 'FRONTLINE_BLOCKED'
            script:Assert-Held $r[0] @('SPE_E3')
            $r[0].Text | Should -Not -Match 'F3|F1'
        }
        It 'books it beside SharePoint Online Plan 2 and names it before the money sentence' {
            $r = script:Get-Route $script:s080 (script:New-WebCtx @('SPE_E3', 'SHAREPOINTENTERPRISE')) (script:New-RouteTenant 'Covered')
            $r[0].Tag | Should -Be 'FRONTLINE'
            $r[0].Savings | Should -BeGreaterThan 0
            $r[0].Text | Should -Match 'SharePoint Online \(Plan 2\) stays on the account.+ Potential savings: '
        }
        It 'books the archive rescue on a complete empty read' {
            $r = script:Get-Route $script:s080 (script:New-ArchiveCtx @('SPE_E3')) (script:New-RouteTenant 'Clear')
            $r[0].Tag | Should -Be 'FRONTLINE_RESCUE'
            $r[0].Savings | Should -BeGreaterThan 0
            $r[0].Text | Should -Not -Match 'data loss'
        }
        It 'holds the archive rescue where the read is <Read>' -ForEach @(@{ Read = 'Covered' }, @{ Read = 'Unread' }) {
            $r = script:Get-Route $script:s080 (script:New-ArchiveCtx @('SPE_E3')) (script:New-RouteTenant $Read)
            $r.Count | Should -Be 1
            $r[0].Tag | Should -Be 'FRONTLINE_BLOCKED'
            script:Assert-Held $r[0] @('SPE_E3')
        }
        It 'books the archive rescue beside OneDrive for Business Plan 2 and names it' {
            $r = script:Get-Route $script:s080 (script:New-ArchiveCtx @('SPE_E3', 'WACONEDRIVEENTERPRISE')) (script:New-RouteTenant 'Covered')
            $r[0].Tag | Should -Be 'FRONTLINE_RESCUE'
            $r[0].Savings | Should -BeGreaterThan 0
            $r[0].Text | Should -Match 'OneDrive for Business \(Plan 2\) stays on the account'
        }
        It 'marks the activation-blocked card, which names Frontline as the path, where the read is <Read>' -ForEach @(@{ Read = 'Clear' }, @{ Read = 'Covered' }, @{ Read = 'Unread' }) {
            $tenant = script:New-RouteTenant $Read
            $tenant.Lookups = @{ Activations = @{ $script:upn = @([pscustomobject]@{ 'Product Type' = 'Microsoft 365 Apps'; Windows = '2'; Mac = '0' }) } }
            $r = script:Get-Route $script:s080 (script:New-WebCtx @('SPE_E3')) $tenant
            $r[0].Tag | Should -Be 'FRONTLINE_BLOCKED'
            $r[0].Text | Should -Match '2 Windows/Mac devices'
            $r[0].Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -Be ($Read -ne 'Clear')
            ($r[0].Text -match 'Verify the remaining Exchange DLP licence') | Should -Be ($Read -ne 'Clear')
        }
    }

    Context '260, the Business Standard move' {
        It 'books the move on a complete empty read' {
            $r = @(script:Get-Route $script:s260 (script:New-BizCtx @('SPB')) (script:New-RouteTenant 'Clear') | Where-Object Tag -eq 'BIZ_PREMIUM_WASTE')
            $r.Count | Should -Be 1
            $r[0].Savings | Should -BeGreaterThan 0
            $r[0].Text | Should -Match 'may provide sufficient functionality'
            $r[0].Text | Should -Not -Match 'data loss'
        }
        It 'holds it where the read is <Read>' -ForEach @(@{ Read = 'Covered' }, @{ Read = 'Unread' }) {
            $r = @(script:Get-Route $script:s260 (script:New-BizCtx @('SPB')) (script:New-RouteTenant $Read) | Where-Object Tag -eq 'BIZ_PREMIUM_WASTE')
            $r.Count | Should -Be 1
            script:Assert-Held $r[0] @('SPB')
            $r[0].Text | Should -Not -Match 'sufficient functionality'
        }
        It 'books it beside SharePoint Online Plan 2 and names it' {
            $r = @(script:Get-Route $script:s260 (script:New-BizCtx @('SPB', 'SHAREPOINTENTERPRISE')) (script:New-RouteTenant 'Covered') | Where-Object Tag -eq 'BIZ_PREMIUM_WASTE')
            $r[0].Savings | Should -BeGreaterThan 0
            $r[0].Text | Should -Match 'SharePoint Online \(Plan 2\) stays on the account.+Potential annual savings: '
        }
        It 'holds the card for an unpriced Business Standard too, where the read is <Read>' -ForEach @(@{ Read = 'Clear' }, @{ Read = 'Covered' }) {
            # No shipped price list reaches this arm, so the two Standard prices are removed for this test only.
            Mock Get-SkuMonthlyPrice -ModuleName ScenarioEngine -ParameterFilter { $SkuPartNumber -in 'O365_BUSINESS_PREMIUM', 'M365_BUSINESS_STANDARD' } { [decimal]0 }
            $r = @(script:Get-Route $script:s260 (script:New-BizCtx @('SPB')) (script:New-RouteTenant $Read) | Where-Object Tag -eq 'BIZ_PREMIUM_WASTE')
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be 0
            if ($Read -eq 'Clear') {
                $r[0].Text | Should -Match 'not in the current price catalogue'
                $r[0].Text | Should -Not -Match '0\.00/mo'   # only the Standard price is removed
                $r[0].Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeFalse
            }
            else {
                script:Assert-Held $r[0] @('SPB')
                $r[0].Text | Should -Not -Match 'price catalogue'
            }
        }
        It 'rewords <What> on a held card' -ForEach @(
            @{ What = 'the netted Conditional Access amount'; Addon = $false; Ca = 'Synthetic policy'; MdoChecked = $true; Clear = 'netted out of the savings figure below'; Held = 'a replacement add-on would be needed to keep that' }
            @{ What = 'the netted Defender precaution'; Addon = $false; Ca = ''; MdoChecked = $false; Clear = 'netted out as a precaution'; Held = 'whether a replacement MDO P1 add-on is needed is open' }
            @{ What = 'the decision about an add-on that needs Business Premium'; Addon = $true; Ca = ''; MdoChecked = $true; Clear = 'before this downgrade'; Held = 'cannot remain on Microsoft 365 Business Standard\.' }
        ) {
            $skus = if ($Addon) { @('SPB', 'M365_DEFENDER_SUITE_BUSINESS') } else { @('SPB') }
            # On shipped prices the Entra ID P1 cost consumes the whole difference and no card is written, so Business
            # Standard is priced low for this case only.
            if ($Ca) { Mock Get-SkuMonthlyPrice -ModuleName ScenarioEngine -ParameterFilter { $SkuPartNumber -eq 'O365_BUSINESS_PREMIUM' } { [decimal]1 } }
            foreach ($read in 'Clear', 'Covered') {
                $ctx = script:New-BizCtx $skus; $ctx.CaPolicies = $Ca
                $tenant = script:New-RouteTenant $read; $tenant.MdoCoverageChecked = $MdoChecked
                $r = @(script:Get-Route $script:s260 $ctx $tenant | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' -and $_.Text -match 'managed devices' })
                $r.Count | Should -Be 1
                if ($read -eq 'Clear') { $r[0].Text | Should -Match $Clear; continue }
                script:Assert-Held $r[0] @('SPB')
                $r[0].Text | Should -Match $Held
                $r[0].Text | Should -Not -Match 'before this downgrade'
            }
        }
    }

    Context 'the targets the move gate is asked about' {
        # A part number in no catalogue table counts as carrying the right, which would let a move through unasked.
        It 'knows <_> and reads no Exchange DLP right from it' -ForEach @(
            'SPE_F1', 'Microsoft_365_F3_EEA_(no_Teams)', 'M365_F1', 'Microsoft_365_F1_EEA_(no_Teams)'
            'O365_BUSINESS_ESSENTIALS', 'Microsoft_365_Business_Basic_EEA_(no_Teams)', 'STANDARDPACK', 'Office_365_E1_(no_Teams)'
            'EXCHANGEARCHIVE_ADDON', 'AAD_PREMIUM', 'ATP_ENTERPRISE', 'EXCHANGESTANDARD'
            'O365_BUSINESS_PREMIUM', 'M365_BUSINESS_STANDARD', 'Office_365_w/o_Teams_Bundle_Business_Standard', 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS'
        ) {
            Test-LoaHoldsExchangeDlpRight -Skus @($_) -Tenant @{ SkuData = $script:sku } | Should -BeFalse
        }
    }

    Context '260, the netted Intune app protection cost' {
        It 'quotes no netted amount where the read is <Read>' -ForEach @(@{ Read = 'Clear' }, @{ Read = 'Covered' }) {
            $ci = [StringComparer]::OrdinalIgnoreCase
            $tenant = script:New-RouteTenant $Read
            $tenant.IntuneAppProtection = @{
                Family = 'IntuneAppProtection'; Loaded = $true; Complete = $true; FailureReason = ''; UnreadSources = [string[]]@()
                PolicyCount = 1; TypeCounts = @{}; UnsupportedTypes = [string[]]@(); ScopeComplete = $true
                AllUsersPolicyExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
                CoveredUpns = [System.Collections.Generic.HashSet[string]]::new([string[]]@($script:upn), $ci)
                PossiblyCoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci); UnresolvedUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
                UnresolvedAllExcept = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new(); RegistrationsRead = $true
            }
            # On shipped prices Intune Plan 1 consumes the whole difference, so Business Standard is priced low here.
            Mock Get-SkuMonthlyPrice -ModuleName ScenarioEngine -ParameterFilter { $SkuPartNumber -eq 'O365_BUSINESS_PREMIUM' } { [decimal]1 }
            $r = @(script:Get-Route $script:s260 (script:New-BizCtx @('SPB')) $tenant | Where-Object Tag -eq 'BIZ_PREMIUM_WASTE')
            $r.Count | Should -Be 1
            if ($Read -eq 'Clear') { $r[0].Text | Should -Match 'netted'; return }
            script:Assert-Held $r[0] @('SPB')
            $r[0].Text | Should -Match 'Intune'
            $r[0].Text | Should -Not -Match 'netted'
        }
    }

    Context '271 beside a held card' {
        It 'names no right-size candidates of its own beside the <Tag> card held back' -ForEach @(
            @{ Tag = 'FORWARDING_MAILBOX' }
            @{ Tag = 'EXO_ONLY_DOWNGRADE' }
            @{ Tag = 'BIZ_PREMIUM_WASTE' }
        ) {
            $ctx = switch ($Tag) {
                'FORWARDING_MAILBOX' { script:New-ForwardCtx @('SPE_E3') 'low-mail' }
                'EXO_ONLY_DOWNGRADE' { script:New-EmailOnlyCtx @('SPE_E3') }
                'BIZ_PREMIUM_WASTE' { script:New-BizCtx @('SPB') }
            }
            $ctx.LastSignIn = '2026-09-01'; $ctx.ActivatedPlatforms = ''
            $producer = @($script:all | Where-Object Tag -eq $Tag)[0]
            $never = @($script:all | Where-Object Tag -eq 'NEVER_ACTIVATED')[0]
            $tenant = script:New-RouteTenant 'Covered'
            $recs = @(Invoke-Scenarios @($producer, $never) $ctx $tenant)
            $held = @($recs | Where-Object Tag -eq $Tag)
            $held.Count | Should -Be 1
            $held[0].Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeTrue
            $beside = @($recs | Where-Object Tag -eq 'NEVER_ACTIVATED')
            $beside.Count | Should -Be 1
            $beside[0].Text | Should -Not -Match 'Right-size candidates'
            $beside[0].Text | Should -Match 'No right-size to .* is named: neither carries'
            $beside[0].Metadata['RemediationIneligible'] | Should -BeTrue
            # Control: alone on the same seat, under a completed empty read, the card names them.
            $alone = @(Invoke-Scenarios @($never) $ctx (script:New-RouteTenant 'Clear'))[0]
            $alone.Text | Should -Match 'Right-size candidates'
            $alone.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        }
    }

    Context 'A duplicate removal beside a held suite move, through the whole scenario set' {
        It 'books only the <Name> duplicate where the read is <Read>' -ForEach @(
            @{ Name = 'web-only'; Read = 'Covered' }, @{ Name = 'web-only'; Read = 'Unread' }
            @{ Name = 'email-only'; Read = 'Covered' }, @{ Name = 'email-only'; Read = 'Unread' }
        ) {
            $money = @{}
            foreach ($state in 'Clear', $Read) {
                $skus = @('SPE_E3', 'EXCHANGEENTERPRISE')
                $ctx = if ($Name -eq 'web-only') { script:New-WebCtx $skus } else { script:New-EmailOnlyCtx $skus }
                $recs = @(Invoke-Scenarios $script:all $ctx (script:New-RouteTenant $state))
                $money[$state] = @{ Booked = @($recs | Where-Object { $_.Savings -gt 0 } | ForEach-Object Tag | Sort-Object); Total = (script:Get-DlpRow $ctx $recs).'Estimated Annual Savings (EUR)' }
            }
            # Control: with a clear read a suite move is booked beside the duplicate, which would remove both rights.
            @($money['Clear'].Booked | Where-Object { $_ -ne 'DUPLICATE' }).Count | Should -BeGreaterThan 0
            ($money[$Read].Booked -join ',') | Should -Be 'DUPLICATE'
            ConvertTo-StableDecimal $money[$Read].Total | Should -Be (ConvertTo-StableDecimal ((Get-SkuMonthlyPrice 'EXCHANGEENTERPRISE') * 12))
        }
    }
}

Describe 'Removals and conversions follow the mailbox outcome' {
    BeforeAll {
        $script:sLife = @{}
        foreach ($s in $script:all) { $script:sLife[$s.Tag] = $s }
        $script:lifeRead = @{
            Clear   = script:New-DlpData
            Covered = script:New-CoveredData
            Unread  = script:New-DlpData -Loaded $false -DlpLoaded $false -ReadState 'Failed'
        }
        function script:New-LifeTenant([string]$Read) {
            $t = script:New-DlpTenant -Compliance $script:lifeRead[$Read]
            $t.AvailableData = @('ActivityData', 'EmailAppUsageData', 'M365AppUsageData', 'TeamsDeviceData', 'ActivationsData', 'PstnData', 'SignInData')
            $t.PstnCallProfile = @{}; $t.PstnDataComplete = $true; $t.PstnDirectRoutingLoaded = $true; $t.PstnDirectRoutingComplete = $true; $t.PstnWindowDays = 90; $t.ReportPeriod = 'D90'
            $t.CaDataLoaded = $true; $t.ManagedDevicesLoaded = $true; $t.MdoCoverageChecked = $true; $t.TenantFamily = 'Enterprise'
            $t
        }
        function script:New-LifeCtx {
            param([string[]]$Skus = @('SPE_E3'), [string]$Send = '0', [string]$Opened = '0', [string]$Received = '0',
                  [switch]$NoRow, [string]$Type = 'UserMailbox', [string]$Forward = '')
            $c = script:New-DlpCtx -Skus $Skus -Silent
            $c.MailboxType = $Type
            $c.IsSharedMailbox = $Type -eq 'SharedMailbox'
            $c.IsRoomOrEquipment = $Type -in 'RoomMailbox', 'EquipmentMailbox'
            $c.ForwardingTarget = $Forward
            $c.SignInDataLoaded = $true
            $c.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:sku.SuiteIncludes -DisabledPlans @() -LicenseOffTokens $null
            $c.Email = [pscustomobject]@{ 'Send Count' = $Send; 'Receive Count' = $Received; 'Read Count' = $Opened; 'Meeting Created Count' = '0'; 'Meeting Interacted Count' = '0' }
            $c.Teams = [pscustomobject]@{ 'Team Chat Message Count' = '0'; 'Private Chat Message Count' = '0'; 'Call Count' = '0'; 'Meeting Count' = '0'; 'Meetings Organized Count' = '0' }
            $c.OneDrive = [pscustomobject]@{ 'Viewed Or Edited File Count' = '0'; 'Synced File Count' = '0'; 'Shared Internally File Count' = '0'; 'Shared Externally File Count' = '0' }
            $c.SharePoint = [pscustomobject]@{ 'Viewed Or Edited File Count' = '0'; 'Synced File Count' = '0'; 'Shared Internally File Count' = '0'; 'Shared Externally File Count' = '0'; 'Visited Page Count' = '0' }
            $c.EmailSend = [int]("0$Send" -replace '\D', ''); $c.EmailRead = [int]("0$Opened" -replace '\D', '')
            $c.EmailReceive = [int]$Received; $c.EmailTotal = $c.EmailSend + $c.EmailReceive
            if ($NoRow) { $c.Email = $null; $c.MissingDataSources = @('EmailActivity') }
            $c
        }
        function script:New-DisabledCtx([hashtable]$Mail = @{}) {
            $c = script:New-LifeCtx @Mail
            $c.IsAccountEnabled = $false
            $c
        }
        function script:Assert-LifeHeld($Rec) {
            $Rec.Savings | Should -Be 0
            $Rec.Confidence | Should -Be 'Review'
            $Rec.Tier | Should -Be 2
            $Rec.Metadata['RemediationIneligible'] | Should -BeTrue
            $Rec.Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeTrue
            $Rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
            $Rec.Text | Should -BeLike '*is not proposed while this is open.*Verify the remaining Exchange DLP licence before *'
            $Rec.Text | Should -Not -Match 'Potential|/yr|would free|would be worth|in this figure'
        }
        function script:Invoke-Life([string]$Tag, $Ctx, [string]$Read) {
            @(Invoke-Scenarios @($script:sLife[$Tag]) $Ctx (script:New-LifeTenant $Read))
        }
        function script:Get-LifeRow($Ctx, [string]$Read) {
            $recs = @(Invoke-Scenarios $script:all $Ctx (script:New-LifeTenant $Read))
            @{ Recs = $recs; Row = script:Get-DlpRow $Ctx $recs }
        }
    }

    Context 'Test-LoaMailboxRetired' {
        It 'reads <Name> as retired: <Retired>' -ForEach @(
            @{ Name = 'a user mailbox with a row stating 0 sent and 0 read'; Mail = @{}; Retired = $true }
            @{ Name = 'one that only receives mail'; Mail = @{ Received = '40' }; Retired = $true }
            @{ Name = 'one that sent mail'; Mail = @{ Send = '1' }; Retired = $false }
            @{ Name = 'one whose mail is read'; Mail = @{ Opened = '1' }; Retired = $false }
            @{ Name = 'a blank send cell'; Mail = @{ Send = '' }; Retired = $false }
            @{ Name = 'a blank read cell'; Mail = @{ Opened = '' }; Retired = $false }
            @{ Name = 'no report row'; Mail = @{ NoRow = $true }; Retired = $false }
            @{ Name = 'a forwarding mailbox'; Mail = @{ Forward = 'someone@other.invalid' }; Retired = $false }
            @{ Name = 'a shared mailbox'; Mail = @{ Type = 'SharedMailbox' }; Retired = $false }
            @{ Name = 'a room mailbox'; Mail = @{ Type = 'RoomMailbox' }; Retired = $false }
            @{ Name = 'an equipment mailbox'; Mail = @{ Type = 'EquipmentMailbox' }; Retired = $false }
            @{ Name = 'an unknown mailbox type'; Mail = @{ Type = '' }; Retired = $false }
        ) {
            Test-LoaMailboxRetired -Ctx (script:New-LifeCtx @Mail) -Tenant (script:New-LifeTenant 'Clear') | Should -Be $Retired
        }
        It 'counts an account as in use when the <Source> count <Column> is <Cell>' -ForEach @(
            foreach ($entry in @(
                @{ Source = 'Email'; Columns = 'Meeting Created Count', 'Meeting Interacted Count' }
                @{ Source = 'Teams'; Columns = 'Team Chat Message Count', 'Private Chat Message Count', 'Call Count', 'Meeting Count', 'Meetings Organized Count' }
                @{ Source = 'OneDrive'; Columns = 'Viewed Or Edited File Count', 'Synced File Count', 'Shared Internally File Count', 'Shared Externally File Count' }
                @{ Source = 'SharePoint'; Columns = 'Viewed Or Edited File Count', 'Synced File Count', 'Shared Internally File Count', 'Shared Externally File Count', 'Visited Page Count' }
            )) {
                foreach ($column in $entry.Columns) {
                    foreach ($cell in 'blank', 'garbled', '1') { @{ Source = $entry.Source; Column = $column; Cell = $cell } }
                }
            }
        ) {
            $c = script:New-LifeCtx
            $c.$Source.$Column = @{ blank = ''; garbled = 'n/a'; '1' = '1' }[$Cell]
            Test-LoaMailboxRetired -Ctx $c -Tenant (script:New-LifeTenant 'Clear') | Should -BeFalse
        }
        It 'counts an account as in use when the <Source> report row lacks a count column' -ForEach @(
            @{ Source = 'Email'; Column = 'Meeting Interacted Count' }
            @{ Source = 'Teams'; Column = 'Call Count' }
            @{ Source = 'Teams'; Column = 'Meetings Organized Count' }
            @{ Source = 'OneDrive'; Column = 'Synced File Count' }
            @{ Source = 'SharePoint'; Column = 'Visited Page Count' }
        ) {
            $c = script:New-LifeCtx
            $c.$Source.PSObject.Properties.Remove($Column)
            Test-LoaMailboxRetired -Ctx $c -Tenant (script:New-LifeTenant 'Clear') | Should -BeFalse
        }
        It 'books a dead administrator account that is only named like one: <Upn>' -ForEach @(
            @{ Upn = 'jdoe_admin@test.invalid' }
            @{ Upn = 'admin_jdoe@test.invalid' }
        ) {
            $ctx = script:New-LifeCtx
            $ctx.UPN = $Upn; $ctx.IsAdmin = $true; $ctx.AdminRoles = 'Global Administrator'
            $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 200; $ctx.LastSignIn = '2026-01-01'
            Test-LoaMailboxRetired -Ctx $ctx -Tenant (script:New-LifeTenant 'Covered') | Should -BeTrue
            $r = @(script:Invoke-Life 'DORMANT' $ctx 'Covered' | Where-Object Tag -eq 'DORMANT_ADMIN')
            $r.Count | Should -Be 1
            $r[0].Savings | Should -BeGreaterThan 0
        }
        It 'counts an account as in use when the <Token> report was not collected' -ForEach @(
            @{ Token = 'M365AppUsageData' }
            @{ Token = 'TeamsDeviceData' }
        ) {
            $t = script:New-LifeTenant 'Clear'
            $t.AvailableData = @($t.AvailableData | Where-Object { $_ -ne $Token })
            Test-LoaMailboxRetired -Ctx (script:New-LifeCtx) -Tenant $t | Should -BeFalse
            Test-LoaMailboxRetired -Ctx (script:New-LifeCtx) -Tenant (script:New-LifeTenant 'Clear') | Should -BeTrue
        }
        It 'counts <Name> as in use (owner ruling 2026-12-14)' -ForEach @(
            @{ Name = 'unread sign-in data'; Set = { param($c) $c.SignInDataLoaded = $false } }
            @{ Name = 'a recent non-interactive sign-in'; Set = { param($c) $c.HasRecentNonInteractive = $true } }
            @{ Name = 'a missing Teams row'; Set = { param($c) $c.Teams = $null } }
            @{ Name = 'a missing OneDrive row'; Set = { param($c) $c.OneDrive = $null } }
            @{ Name = 'a missing SharePoint row'; Set = { param($c) $c.SharePoint = $null } }
            @{ Name = 'Teams activity'; Set = { param($c) $c.TeamsTotal = 1 } }
            @{ Name = 'OneDrive activity'; Set = { param($c) $c.ODTotal = 1 } }
            @{ Name = 'SharePoint activity'; Set = { param($c) $c.SPTotal = 1 } }
            @{ Name = 'desktop app use'; Set = { param($c) $c.UsesDesktop = $true } }
            @{ Name = 'web app use'; Set = { param($c) $c.UsesWeb = $true } }
            @{ Name = 'mobile app use'; Set = { param($c) $c.UsesMobile = $true } }
            @{ Name = 'Teams desktop use'; Set = { param($c) $c.TeamsUsesDesktop = $true } }
            @{ Name = 'Teams web use'; Set = { param($c) $c.TeamsUsesWeb = $true } }
            @{ Name = 'Teams mobile use'; Set = { param($c) $c.TeamsUsesMobile = $true } }
            @{ Name = 'an organized Teams meeting'; Set = { param($c) $c.TeamsMeetingsOrganized = 1 } }
            @{ Name = 'a guest'; Set = { param($c) $c.IsGuest = $true } }
            @{ Name = 'a service account by name'; Set = { param($c) $c.UPN = 'svc_mail@test.invalid' } }
            @{ Name = 'the directory synchronization account'; Set = { param($c) $c.IsAdmin = $true; $c.AdminRoles = 'Directory Synchronization Accounts' } }
            @{ Name = 'Cloud PC hours'; Set = { param($c) $c.CpcUsageHours = '2' } }
            @{ Name = 'Office on the web with no app named'; Set = { param($c) $c.UsesWeb = $true; $c.WebApps = @() } }
            @{ Name = 'a report flagged as not downloaded'; Set = { param($c) $c.MissingDataSources = @('TeamsActivity') } }
            @{ Name = 'Outlook on the web alone'; Set = { param($c) $c.UsesWeb = $true; $c.WebApps = @('Outlook') } }
            @{ Name = 'an account named like an admin that holds no role'; Set = { param($c) $c.UPN = 'mail_admin@test.invalid' } }
            @{ Name = 'an administrator with a service name'; Set = { param($c) $c.UPN = 'svc_mail@test.invalid'; $c.IsAdmin = $true; $c.AdminRoles = 'Global Administrator' } }
        ) {
            $c = script:New-LifeCtx
            & $Set $c
            Test-LoaMailboxRetired -Ctx $c -Tenant (script:New-LifeTenant 'Clear') | Should -BeFalse
        }
    }

    Context 'a disabled Microsoft 365 E3 account under tenant-wide Exchange DLP' {
        It 'keeps its 476.04 a year when the mailbox is retired' {
            $r = script:Invoke-Life 'DISABLED_ACCOUNT' (script:New-DisabledCtx @{ Received = '40' }) 'Covered'
            $r.Count | Should -Be 1
            $r[0].Tag | Should -Be 'DISABLED_ACCOUNT'
            $r[0].Savings | Should -Be 476.04d
            $r[0].Text | Should -Not -Match 'data loss'
            $r[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        }
        It 'is held when the mailbox <Name>' -ForEach @(
            @{ Name = 'sends mail'; Mail = @{ Send = '3' } }
            @{ Name = 'is read'; Mail = @{ Opened = '2' } }
            @{ Name = 'forwards'; Mail = @{ Forward = 'someone@other.invalid' } }
            @{ Name = 'has no report row'; Mail = @{ NoRow = $true } }
            @{ Name = 'has no known type'; Mail = @{ Type = '' } }
        ) {
            $r = script:Invoke-Life 'DISABLED_ACCOUNT' (script:New-DisabledCtx $Mail) 'Covered'
            $r.Count | Should -Be 1
            script:Assert-LifeHeld $r[0]
        }
        It 'is held where the policy read did not complete, and books on a complete empty read' {
            script:Assert-LifeHeld (script:Invoke-Life 'DISABLED_ACCOUNT' (script:New-DisabledCtx @{ Send = '3' }) 'Unread')[0]
            (script:Invoke-Life 'DISABLED_ACCOUNT' (script:New-DisabledCtx @{ Send = '3' }) 'Clear')[0].Savings | Should -Be 476.04d
        }
        It 'books a continuing account that has no cloud mailbox' {
            $ctx = script:New-DisabledCtx @{ Send = '3' }; $ctx.MailboxLocation = 'None'; $ctx.MailboxType = ''
            (script:Invoke-Life 'DISABLED_ACCOUNT' $ctx 'Covered')[0].Savings | Should -Be 476.04d
        }
        It 'keeps the OneDrive and mailbox backup notes on a held card' {
            $ctx = script:New-DisabledCtx @{ Send = '3' }; $ctx.ODStorageMB = 2048
            $r = script:Invoke-Life 'DISABLED_ACCOUNT' $ctx 'Covered'
            $r[0].Text | Should -Match 'back up or migrate'
        }
        It 'books nothing on the whole row and files no package' {
            $held = script:Get-LifeRow (script:New-DisabledCtx @{ Send = '3' }) 'Covered'
            ConvertTo-StableDecimal $held.Row.'Estimated Annual Savings (EUR)' | Should -Be 0d
            $held.Row.'Remediation Ineligible Tags' | Should -Match 'DISABLED_ACCOUNT'
            $retired = script:Get-LifeRow (script:New-DisabledCtx) 'Covered'
            ConvertTo-StableDecimal $retired.Row.'Estimated Annual Savings (EUR)' | Should -Be 476.04d
        }
    }

    Context 'the same account classification, retired against operating: <Tag>' -ForEach @(
        @{ Tag = 'NEVER_SIGNED_IN'; Rec = 'NEVER_SIGNED_IN'; Set = { param($c) $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; $c.AccountCreatedDate = '2021-01-04'; $c.DaysSinceAccountCreated = 1800 } }
        @{ Tag = 'DORMANT'; Rec = 'DORMANT'; Set = { param($c) $c.IsDormant = $true; $c.DaysSinceSignIn = 200; $c.LastSignIn = '2026-01-01' } }
        @{ Tag = 'DORMANT'; Rec = 'DORMANT_ADMIN'; Set = { param($c) $c.IsDormant = $true; $c.DaysSinceSignIn = 200; $c.LastSignIn = '2026-01-01'; $c.IsAdmin = $true; $c.AdminRoles = 'User Administrator' } }
    ) {
        It '<Rec>: books a retired mailbox under a covering policy' {
            $ctx = script:New-LifeCtx; & $Set $ctx
            $r = @(script:Invoke-Life $Tag $ctx 'Covered' | Where-Object Tag -eq $Rec)
            $r.Count | Should -Be 1
            $r[0].Savings | Should -BeGreaterThan 0
            $r[0].Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeFalse
        }
        It '<Rec>: holds a mailbox with no report row under a covering policy, and books it on a complete empty read' {
            $ctx = script:New-LifeCtx -NoRow; & $Set $ctx
            $r = @(script:Invoke-Life $Tag $ctx 'Covered' | Where-Object Tag -eq $Rec)
            $r.Count | Should -Be 1
            script:Assert-LifeHeld $r[0]
            $clear = script:New-LifeCtx -NoRow; & $Set $clear
            @(script:Invoke-Life $Tag $clear 'Clear' | Where-Object Tag -eq $Rec)[0].Savings | Should -BeGreaterThan 0
        }
    }

    Context 'mailboxes that keep operating without a license' {
        It 'holds a shared mailbox with no activity at all, and books it on a complete empty read' {
            $make = { $c = script:New-LifeCtx -Type 'SharedMailbox'; $c }
            script:Assert-LifeHeld (script:Invoke-Life 'SHARED_MAILBOX' (& $make) 'Covered')[0]
            script:Assert-LifeHeld (script:Invoke-Life 'SHARED_MAILBOX' (& $make) 'Unread')[0]
            (script:Invoke-Life 'SHARED_MAILBOX' (& $make) 'Clear')[0].Savings | Should -BeGreaterThan 0
        }
        It 'holds a disabled shared mailbox' {
            $ctx = script:New-LifeCtx -Type 'SharedMailbox'; $ctx.IsAccountEnabled = $false
            script:Assert-LifeHeld (script:Invoke-Life 'DISABLED_ACCOUNT' $ctx 'Covered')[0]
        }
        It 'holds the licenses of a room mailbox with no activity, and books them on a complete empty read' {
            $make = { $c = script:New-LifeCtx -Type 'RoomMailbox'; $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; $c.AccountCreatedDate = '2021-01-04'; $c.DaysSinceAccountCreated = 1800; $c }
            $clear = @(script:Invoke-Life 'ROOM_EQUIPMENT' (& $make) 'Clear')
            $clear[0].Savings | Should -BeGreaterThan 0
            script:Assert-LifeHeld (script:Invoke-Life 'ROOM_EQUIPMENT' (& $make) 'Covered')[0]
        }
        It 'holds a conversion to a shared mailbox although nothing is sent or read' {
            $make = { $c = script:New-LifeCtx -Received '400'; $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; $c.AccountCreatedDate = '2021-01-04'; $c.DaysSinceAccountCreated = 1800; $c.MailboxSizeMB = 2048; $c }
            $clear = @(script:Invoke-Life 'NEVER_SIGNED_IN' (& $make) 'Clear' | Where-Object Tag -eq 'SHARED_MBX_CANDIDATE')
            $clear.Count | Should -Be 1
            $clear[0].Savings | Should -BeGreaterThan 0
            $held = @(script:Invoke-Life 'NEVER_SIGNED_IN' (& $make) 'Covered' | Where-Object Tag -eq 'SHARED_MBX_CANDIDATE')
            script:Assert-LifeHeld $held[0]
            $held[0].Text | Should -Not -Match 'Path A|Potential'
        }
    }

    Context '050, the Office 365 E1 move' {
        It 'holds it for a retired-looking mailbox too, and books it on a complete empty read' {
            $make = { $c = script:New-LifeCtx @('ENTERPRISEPACK'); $c.ActiveUser = 'row'; $c.LastSignIn = '2026-09-01'; $c.DaysSinceSignIn = 5; $c }
            $clear = @(script:Invoke-Life 'NO_ACTIVITY' (& $make) 'Clear')
            $clear[0].Text | Should -Match 'Office 365 E1'
            $clear[0].Savings | Should -BeGreaterThan 0
            $held = @(script:Invoke-Life 'NO_ACTIVITY' (& $make) 'Covered')
            script:Assert-LifeHeld $held[0]
            $held[0].Text | Should -BeLike '*A move to Office 365 E1 is not proposed while this is open.*before downgrading.*'
            $held[0].Metadata.ContainsKey('RightSizeTargetSku') | Should -BeFalse
            $held[0].Metadata['NoActRightsizeSave'] | Should -Be 0
        }
    }

    Context 'every other removal arm: <Name>' -ForEach @(
        @{ Name = '010 inactive-mailbox hold'; Tag = 'DISABLED_ACCOUNT'; Rec = 'INACTIVE_HOLD'
           Set = { param($c) $c.IsAccountEnabled = $false; $c.IsLitigationHold = $true; $c.HoldEvidenceState = 'Affirmative'; $c.HoldEvidenceKinds = [string[]]@('LitigationHold') } }
        @{ Name = '050 no activity'; Tag = 'NO_ACTIVITY'; Rec = 'NO_ACTIVITY'
           Set = { param($c) $c.ActiveUser = 'row'; $c.LastSignIn = '2026-01-01'; $c.DaysSinceSignIn = 60 } }
    ) {
        It 'books a retired mailbox, holds one with no report row, and books that one on a complete empty read' {
            $retired = script:New-LifeCtx; & $Set $retired
            $r = @(script:Invoke-Life $Tag $retired 'Covered' | Where-Object Tag -eq $Rec)
            $r.Count | Should -Be 1
            $r[0].Savings | Should -BeGreaterThan 0
            $open = script:New-LifeCtx -NoRow; & $Set $open
            script:Assert-LifeHeld @(script:Invoke-Life $Tag $open 'Covered' | Where-Object Tag -eq $Rec)[0]
            $clear = script:New-LifeCtx -NoRow; & $Set $clear
            @(script:Invoke-Life $Tag $clear 'Clear' | Where-Object Tag -eq $Rec)[0].Savings | Should -BeGreaterThan 0
        }
    }

    Context 'every other conversion: <Name>' -ForEach @(
        @{ Name = '030 with Defender for Office 365'; Tag = 'NEVER_SIGNED_IN'
           Set = { param($c) $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; $c.AccountCreatedDate = '2021-01-04'; $c.DaysSinceAccountCreated = 1800; $c.MailboxSizeMB = 2048; $c.MdoCoverageNonBuiltIn = $true; $c.MdoPolicyCoverage = 'Strict' } }
        @{ Name = '040'; Tag = 'DORMANT'
           Set = { param($c) $c.IsDormant = $true; $c.DaysSinceSignIn = 200; $c.LastSignIn = '2026-01-01'; $c.MailboxSizeMB = 2048 } }
        @{ Name = '040 with Defender for Office 365'; Tag = 'DORMANT'
           Set = { param($c) $c.IsDormant = $true; $c.DaysSinceSignIn = 200; $c.LastSignIn = '2026-01-01'; $c.MailboxSizeMB = 2048; $c.MdoCoverageNonBuiltIn = $true; $c.MdoPolicyCoverage = 'Strict' } }
    ) {
        It 'books on a complete empty read and holds under a covering policy' {
            $clear = script:New-LifeCtx -Received '400'; & $Set $clear
            $r = @(script:Invoke-Life $Tag $clear 'Clear' | Where-Object Tag -eq 'SHARED_MBX_CANDIDATE')
            $r.Count | Should -Be 1
            $r[0].Savings | Should -BeGreaterThan 0
            $held = script:New-LifeCtx -Received '400'; & $Set $held
            $h = @(script:Invoke-Life $Tag $held 'Covered' | Where-Object Tag -eq 'SHARED_MBX_CANDIDATE')
            script:Assert-LifeHeld $h[0]
            $h[0].Text | Should -Not -Match 'Path A|Path B'
        }
    }

    Context 'every other card on a mailbox that keeps operating: <Name>' -ForEach @(
        @{ Name = '010 sign-in blocked, mailbox data not read'; Tag = 'DISABLED_ACCOUNT'; Rec = 'DISABLED_ACCOUNT_REVIEW'; Type = ''
           Set = { param($c) $c.IsAccountEnabled = $false; $c.Mailbox = $null } }
        @{ Name = '010 shared mailbox with Defender for Office 365'; Tag = 'DISABLED_ACCOUNT'; Rec = 'DISABLED_SHARED_MAILBOX'; Type = 'SharedMailbox'
           Set = { param($c) $c.IsAccountEnabled = $false; $c.MdoCoverageNonBuiltIn = $true; $c.MdoSharedDomainOk = $true; $c.MdoPolicyCoverage = 'Strict' } }
        @{ Name = '020 with Defender for Office 365'; Tag = 'SHARED_MAILBOX'; Rec = 'SHARED_MAILBOX'; Type = 'SharedMailbox'
           Set = { param($c) $c.MdoCoverageNonBuiltIn = $true; $c.MdoSharedDomainOk = $true; $c.MdoPolicyCoverage = 'Strict'; $c.ArchiveStatus = 'None' } }
        @{ Name = '160 room with a Teams Rooms license'; Tag = 'ROOM_EQUIPMENT'; Rec = 'ROOM_EQUIPMENT'; Type = 'RoomMailbox'; Skus = @('Microsoft_Teams_Rooms_Pro', 'SPE_E3')
           Set = { param($c) } }
    ) {
        It 'books on a complete empty read and holds under a covering policy' {
            $held = @('SPE_E3'); if ($Skus) { $held = $Skus }
            $clear = script:New-LifeCtx -Skus $held -Type $Type; & $Set $clear
            $r = @(script:Invoke-Life $Tag $clear 'Clear' | Where-Object Tag -eq $Rec)
            $r.Count | Should -Be 1
            $r[0].Savings | Should -BeGreaterThan 0
            $covered = script:New-LifeCtx -Skus $held -Type $Type; & $Set $covered
            script:Assert-LifeHeld @(script:Invoke-Life $Tag $covered 'Covered' | Where-Object Tag -eq $Rec)[0]
        }
    }

    Context '050, background sync' {
        It 'is never a dead account while files still sync: held under a covering policy, booked on a complete empty read' {
            $make = {
                $c = script:New-LifeCtx
                $c.ActiveUser = 'row'; $c.LastSignIn = '2026-01-01'; $c.DaysSinceSignIn = 60; $c.HasAnyActivity = $true
                $c.ODSynced = 12; $c.ODTotal = 12; $c.ODViewed = 0; $c.ODShared = 0; $c.SPTotal = 0; $c.TeamsTotal = 0
                $c.UsesDesktop = $false; $c.UsesWeb = $false; $c.UsesMobile = $false
                $c.SharePoint = [pscustomobject]@{ 'Viewed Or Edited File Count' = '0'; 'Shared Internally File Count' = '0'; 'Shared Externally File Count' = '0'; 'Visited Page Count' = '0' }
                $c
            }
            $clear = @(script:Invoke-Life 'NO_ACTIVITY' (& $make) 'Clear' | Where-Object Tag -eq 'BACKGROUND_SYNC')
            $clear[0].Savings | Should -BeGreaterThan 0
            script:Assert-LifeHeld @(script:Invoke-Life 'NO_ACTIVITY' (& $make) 'Covered' | Where-Object Tag -eq 'BACKGROUND_SYNC')[0]
        }
    }

    Context 'the nonprofit donation of Business Premium' {
        It 'carries the right like Business Premium itself, on the real catalogue' {
            Test-LoaHoldsExchangeDlpRight -Skus 'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)' -Tenant @{ SkuData = $script:sku } | Should -BeTrue
        }
    }

    Context 'guests and service accounts are never dead' {
        It 'holds the disabled-account card of <Name> with nothing on record, under a covering policy' -ForEach @(
            @{ Name = 'a guest'; Set = { param($c) $c.IsGuest = $true; $c.UPN = 'someone_other.invalid#EXT#@test.invalid' } }
            @{ Name = 'a service account'; Set = { param($c) $c.UPN = 'svc_mail@test.invalid' } }
        ) {
            $ctx = script:New-DisabledCtx; & $Set $ctx
            script:Assert-LifeHeld @(script:Invoke-Life 'DISABLED_ACCOUNT' $ctx 'Covered')[0]
            $clear = script:New-DisabledCtx; & $Set $clear
            @(script:Invoke-Life 'DISABLED_ACCOUNT' $clear 'Clear')[0].Savings | Should -BeGreaterThan 0
        }
        It 'holds <Rec> although mail, sign-ins and workloads show nothing' -ForEach @(
            @{ Rec = 'GUEST_REVIEW'; Tag = 'GUEST_REVIEW'; Set = { param($c) $c.IsGuest = $true; $c.UPN = 'someone_other.invalid#EXT#@test.invalid' } }
            @{ Rec = 'AUTOMATION_ACCOUNT'; Tag = 'DORMANT'; Set = { param($c) $c.IsDormant = $true; $c.DaysSinceSignIn = 200; $c.LastSignIn = '2026-01-01'; $c.UPN = 'svc_mail@test.invalid' } }
            @{ Rec = 'AUTOMATION_ACCOUNT'; Tag = 'NEVER_SIGNED_IN'; Set = { param($c) $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; $c.UPN = 'svc_mail@test.invalid'; $c.AccountCreatedDate = '2021-01-04'; $c.DaysSinceAccountCreated = 1800 } }
        ) {
            $ctx = script:New-LifeCtx; & $Set $ctx
            $r = @(script:Invoke-Life $Tag $ctx 'Covered' | Where-Object Tag -eq $Rec)
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be 0
            $r[0].Metadata['RemediationIneligible'] | Should -BeTrue
            $r[0].Text | Should -Match 'Verify the remaining Exchange DLP licence'
            $clear = script:New-LifeCtx; & $Set $clear
            @(script:Invoke-Life $Tag $clear 'Clear' | Where-Object Tag -eq $Rec)[0].Savings | Should -BeGreaterThan 0
        }
    }

    Context 'the removal cards that book nothing' {
        It 'adds the sentence once and keeps <Tag> out of the packages; a Tier-1 zero becomes Tier 2' -ForEach @(
            @{ Tag = 'DORMANT'; Mail = @{ Received = '30' } }
            @{ Tag = 'SHARED_MBX_CANDIDATE'; Mail = @{ Received = '300' } }
            @{ Tag = 'DISABLED_SHARED_MAILBOX'; Mail = @{} }
        ) {
            $make = {
                $rec = [Recommendation]::new(); $rec.Tag = $Tag; $rec.Tier = 1; $rec.Savings = 0
                $rec.Text = 'The license may be a candidate for removal.'
                $rec
            }
            # Received mail alone leaves an account dead; the two shared-mailbox tags stay in use whatever it shows.
            $ctx = script:New-LifeCtx @Mail
            $ctx.UPN = 'svc_mail@test.invalid'
            $held = & $make
            Add-LoaExchangeDlpRemovalNote -Rec $held -Ctx $ctx -Tenant (script:New-LifeTenant 'Covered') -PriorResults $null
            Add-LoaExchangeDlpRemovalNote -Rec $held -Ctx $ctx -Tenant (script:New-LifeTenant 'Covered') -PriorResults $null
            $held.Metadata['RemediationIneligible'] | Should -BeTrue
            $held.Tier | Should -Be 2
            [regex]::Matches($held.Text, 'Verify the remaining Exchange DLP licence').Count | Should -Be 1
            $clear = & $make
            Add-LoaExchangeDlpRemovalNote -Rec $clear -Ctx $ctx -Tenant (script:New-LifeTenant 'Clear') -PriorResults $null
            $clear.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
            $clear.Tier | Should -Be 1
            $clear.Text | Should -BeExactly 'The license may be a candidate for removal.'
        }
        It 'leaves <Name> alone' -ForEach @(
            @{ Name = 'a card that books money'; Set = { param($r) $r.Savings = 10 } }
            @{ Name = 'a right-size card with a target'; Set = { param($r) $r.Metadata['RightSizeTargetSku'] = 'SPE_E5' } }
            @{ Name = 'a right-size card with the hatch'; Set = { param($r) $r.Metadata['NoActRightsizeSave'] = 5 } }
            @{ Name = 'a card that proposes no removal'; Set = { param($r) $r.Tag = 'ONBOARDING_WATCH' } }
        ) {
            $rec = [Recommendation]::new(); $rec.Tag = 'NO_ACTIVITY'; $rec.Tier = 1; $rec.Savings = 0; $rec.Text = 'Card.'
            & $Set $rec
            Add-LoaExchangeDlpRemovalNote -Rec $rec -Ctx (script:New-LifeCtx -Send '2') -Tenant (script:New-LifeTenant 'Covered') -PriorResults $null
            $rec.Text | Should -BeExactly 'Card.'
            $rec.Tier | Should -Be 1
        }
        It 'offers Plan 1 beside an archive only where no DLP right is at stake: <Tag>' -ForEach @(
            @{ Tag = 'SHARED_MAILBOX'; Disabled = $false }
            @{ Tag = 'DISABLED_ACCOUNT'; Disabled = $true }
        ) {
            $make = {
                $c = script:New-LifeCtx -Type 'SharedMailbox'
                $c.IsSharedMailbox = $true; $c.MailboxSizeMB = 5120; $c.ArchiveStatus = 'Active'; $c.HasArchiveMailbox = $true
                if ($Disabled) { $c.IsAccountEnabled = $false }
                $c
            }
            $covered = @(script:Invoke-Life $Tag (& $make) 'Covered')
            $covered[0].Text | Should -Match 'Exchange Online Plan 2'
            $covered[0].Text | Should -Not -Match 'Plan 1'
            # The keep card books nothing: the sentence comes from the shared note.
            $covered[0].Text | Should -Match 'Verify the remaining Exchange DLP licence'
            $covered[0].Metadata['RemediationIneligible'] | Should -BeTrue
            @(script:Invoke-Life $Tag (& $make) 'Clear')[0].Text | Should -Match 'Exchange Online Plan 1 \+ Archiving add-on'
        }
        It 'offers Plan 1 on the <Case> card only where no DLP right is at stake: <Tag>' -ForEach @(
            @{ Tag = 'SHARED_MAILBOX'; Case = 'hold'; Disabled = $false; Set = { param($c) $c.IsLitigationHold = $true; $c.HoldEvidenceState = 'Affirmative'; $c.HoldEvidenceKinds = [string[]]@('LitigationHold') } }
            @{ Tag = 'DISABLED_ACCOUNT'; Case = 'hold'; Disabled = $true; Set = { param($c) $c.IsLitigationHold = $true; $c.HoldEvidenceState = 'Affirmative'; $c.HoldEvidenceKinds = [string[]]@('LitigationHold') } }
            @{ Tag = 'SHARED_MAILBOX'; Case = 'size unknown'; Disabled = $false; Set = { param($c) $c.MailboxSizeMB = $null } }
            @{ Tag = 'DISABLED_ACCOUNT'; Case = 'size unknown'; Disabled = $true; Set = { param($c) $c.MailboxSizeMB = $null } }
        ) {
            $make = {
                $c = script:New-LifeCtx -Type 'SharedMailbox'
                $c.IsSharedMailbox = $true; $c.MailboxSizeMB = 5120; $c.ArchiveStatus = 'Active'; $c.HasArchiveMailbox = $true
                if ($Disabled) { $c.IsAccountEnabled = $false }
                & $Set $c
                $c
            }
            $covered = @(script:Invoke-Life $Tag (& $make) 'Covered')[0].Text
            $covered | Should -Match 'such as Exchange Online Plan 2,'
            $covered | Should -Not -Match 'Plan 1 \+ Archiv'
            @(script:Invoke-Life $Tag (& $make) 'Clear')[0].Text | Should -Match 'Plan 1 \+ Archiv'
        }
        It 'drops the Plan 1 route from the blocked conversion card and keeps it out of the packages: <Tag>' -ForEach @(
            @{ Tag = 'NEVER_SIGNED_IN'; Set = { param($c) $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; $c.AccountCreatedDate = '2021-01-04'; $c.DaysSinceAccountCreated = 1800 } }
            @{ Tag = 'DORMANT'; Set = { param($c) $c.IsDormant = $true; $c.LastSignIn = '2026-01-01'; $c.DaysSinceSignIn = 200 } }
        ) {
            $make = {
                $c = script:New-LifeCtx -Received '300'
                $c.EmailReceive = 300; $c.EmailTotal = 300; $c.HasAnyActivity = $true
                $c.MailboxSizeMB = 5120; $c.ArchiveStatus = 'Active'; $c.HasArchiveMailbox = $true
                & $Set $c
                $c
            }
            $covered = @(script:Invoke-Life $Tag (& $make) 'Covered' | Where-Object Tag -eq 'SHARED_MBX_CANDIDATE')
            $covered.Count | Should -Be 1
            $covered[0].Text | Should -Not -Match 'Plan 1 \+ Archiving add-on\) license to keep'
            $covered[0].Text | Should -Match 'Verify the remaining Exchange DLP licence'
            $covered[0].Metadata['RemediationIneligible'] | Should -BeTrue
            $clear = @(script:Invoke-Life $Tag (& $make) 'Clear' | Where-Object Tag -eq 'SHARED_MBX_CANDIDATE')
            $clear[0].Text | Should -Match 'Plan 1 \+ Archiving add-on\) license to keep'
        }
        It 'keeps a held disabled account out of the removable and hold-review counts of the executive summary' {
            Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force -DisableNameChecking
            $inUse = script:New-DisabledCtx @{ Send = '4' }
            $inUse.UPN = 'held@test.invalid'
            $dead = script:New-DisabledCtx
            $dead.UPN = 'dead@test.invalid'
            # Exchange data unavailable: the held card is also the hold-review tag, so the row is in both review sets.
            $noExo = script:New-DisabledCtx @{ Send = '4' }
            $noExo.UPN = 'noexo@test.invalid'
            $tenant = script:New-LifeTenant 'Covered'
            $tenant.ExoConnected = $false
            $noExoRow = script:Get-DlpRow $noExo @(Invoke-Scenarios $script:all $noExo $tenant)
            $noExoRow.'Remediation Ineligible Tags' | Should -Match 'DISABLED_ACCOUNT_REVIEW'
            $rows = @((script:Get-LifeRow $inUse 'Covered').Row, (script:Get-LifeRow $dead 'Covered').Row, $noExoRow)
            $folder = Join-Path $TestDrive "dlp-summary-$([guid]::NewGuid().ToString('N'))"
            New-Item -ItemType Directory -Path $folder -Force | Out-Null
            $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} -SubscribedSkus @()
            $file = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -SubscribedSkus @() -OutputFolder $folder -Timestamp '20261214_000000' -SkuInventoryData @{} 6> $null
            $text = Get-Content -LiteralPath $file -Raw -Encoding UTF8
            $text | Should -Match 'Disabled accounts \(paid SKU\) : 1 '
            $text | Should -Match 'Disabled accounts \(DLP review\)\s+: 2 '
            $text | Should -Match '2 in data loss prevention review\)'
            $text | Should -Not -Match 'Disabled accounts \(hold review\)'
            # A free SKU that carries the right (an unpriced trial) does not move a held account into the free count.
            $free = [System.Collections.Generic.HashSet[string]]::new()
            [void]$free.Add('SPE_E3')
            foreach ($row in $rows) { $row.'Assigned Licenses' = 'SPE_E3' }
            $inventory = @{ SkuData = @{ MonthlyPrices = @{ SPE_E3 = [decimal]0 } }; FreeSkuSet = $free }
            $file = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -SubscribedSkus @() -OutputFolder $folder -Timestamp '20261214_000001' -SkuInventoryData $inventory 6> $null
            $text = Get-Content -LiteralPath $file -Raw -Encoding UTF8
            $text | Should -Match 'Disabled accounts \(free SKU\) : 1 '
            $text | Should -Match 'Disabled accounts \(DLP review\)\s+: 2 '
        }
    }

    Context 'automation arms: <Name>' -ForEach @(
        @{ Name = '030 automation by sign-in log'; Tag = 'NEVER_SIGNED_IN'; Rec = 'AUTOMATION_ACCOUNT'
           Set = { param($c) $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; $c.NiSignatureVerdict = 'Automation'; $c.NiEvidence = ' Unattended sign-ins.'; $c.HasRecentNonInteractive = $true } }
        @{ Name = '030 automation by name'; Tag = 'NEVER_SIGNED_IN'; Rec = 'AUTOMATION_ACCOUNT'
           Set = { param($c) $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; $c.UPN = 'svc_mail@test.invalid'; $c.AccountCreatedDate = '2021-01-04'; $c.DaysSinceAccountCreated = 1800 } }
        @{ Name = '040 automation with workload activity'; Tag = 'DORMANT'; Rec = 'AUTOMATION_ACCOUNT'
           Set = { param($c) $c.IsDormant = $true; $c.DaysSinceSignIn = 200; $c.LastSignIn = '2026-01-01'; $c.NiSignatureVerdict = 'Automation'; $c.NiEvidence = ' Unattended sign-ins.'; $c.HasAnyActivity = $true; $c.SPTotal = 5 } }
        @{ Name = '040 automation by sign-in log'; Tag = 'DORMANT'; Rec = 'AUTOMATION_ACCOUNT'
           Set = { param($c) $c.IsDormant = $true; $c.DaysSinceSignIn = 200; $c.LastSignIn = '2026-01-01'; $c.HasRecentNonInteractive = $true } }
    ) {
        It 'holds it under a covering policy and books it on a complete empty read' {
            $covered = script:New-LifeCtx; & $Set $covered
            script:Assert-LifeHeld @(script:Invoke-Life $Tag $covered 'Covered' | Where-Object Tag -eq $Rec)[0]
            $clear = script:New-LifeCtx; & $Set $clear
            @(script:Invoke-Life $Tag $clear 'Clear' | Where-Object Tag -eq $Rec)[0].Savings | Should -BeGreaterThan 0
        }
    }

    Context 'a card that books nothing is still kept out of the packages: <Name>' -ForEach @(
        @{ Name = '010 shared mailbox on hold'; Tag = 'DISABLED_ACCOUNT'; Type = 'SharedMailbox'
           Set = { param($c) $c.IsAccountEnabled = $false; $c.IsLitigationHold = $true; $c.HoldEvidenceState = 'Affirmative'; $c.HoldEvidenceKinds = [string[]]@('LitigationHold') } }
        @{ Name = '010 hold that could not be read'; Tag = 'DISABLED_ACCOUNT'; Type = 'UserMailbox'
           Set = { param($c) $c.IsAccountEnabled = $false; $c.IsLitigationHold = $true; $c.Email = [pscustomobject]@{ 'Send Count' = 3; 'Receive Count' = 0; 'Read Count' = 0 } } }
        @{ Name = '010 shared mailbox of unknown size'; Tag = 'DISABLED_ACCOUNT'; Type = 'SharedMailbox'
           Set = { param($c) $c.IsAccountEnabled = $false; $c.MailboxSizeMB = $null } }
        @{ Name = '010 shared mailbox over 50 GB'; Tag = 'DISABLED_ACCOUNT'; Type = 'SharedMailbox'
           Set = { param($c) $c.IsAccountEnabled = $false; $c.MailboxSizeMB = 60000 } }
        @{ Name = '010 shared mailbox with an archive'; Tag = 'DISABLED_ACCOUNT'; Type = 'SharedMailbox'
           Set = { param($c) $c.IsAccountEnabled = $false; $c.ArchiveStatus = 'Active'; $c.HasArchiveMailbox = $true } }
        @{ Name = '020 shared mailbox on hold'; Tag = 'SHARED_MAILBOX'; Type = 'SharedMailbox'
           Set = { param($c) $c.IsLitigationHold = $true; $c.HoldEvidenceState = 'Affirmative'; $c.HoldEvidenceKinds = [string[]]@('LitigationHold') } }
        @{ Name = '020 shared mailbox of unknown size'; Tag = 'SHARED_MAILBOX'; Type = 'SharedMailbox'
           Set = { param($c) $c.MailboxSizeMB = $null } }
        @{ Name = '020 shared mailbox over 50 GB'; Tag = 'SHARED_MAILBOX'; Type = 'SharedMailbox'
           Set = { param($c) $c.MailboxSizeMB = 60000 } }
        @{ Name = '050 E1 move the mailbox size blocks'; Tag = 'NO_ACTIVITY'; Type = 'UserMailbox'; Skus = @('ENTERPRISEPACK')
           Set = { param($c) $c.ActiveUser = 'row'; $c.LastSignIn = '2026-09-01'; $c.DaysSinceSignIn = 5; $c.MailboxSizeMB = 60000 } }
        @{ Name = '160 room on litigation hold'; Tag = 'ROOM_EQUIPMENT'; Type = 'RoomMailbox'
           Set = { param($c) $c.IsLitigationHold = $true; $c.HoldEvidenceState = 'Affirmative'; $c.HoldEvidenceKinds = [string[]]@('LitigationHold') } }
        @{ Name = '160 room on litigation hold, its suite not retained'; Tag = 'ROOM_EQUIPMENT'; Type = 'RoomMailbox'; Skus = @('SHAREPOINTENTERPRISE')
           Set = { param($c) $c.IsLitigationHold = $true; $c.HoldEvidenceState = 'Affirmative'; $c.HoldEvidenceKinds = [string[]]@('LitigationHold') } }
        @{ Name = '160 room over 50 GB whose suite is retained'; Tag = 'ROOM_EQUIPMENT'; Type = 'RoomMailbox'
           Set = { param($c) $c.MailboxSizeMB = 60000 } }
        @{ Name = '160 room whose sign-ins were not read'; Tag = 'ROOM_EQUIPMENT'; Type = 'RoomMailbox'
           Set = { param($c) $c.SignInDataLoaded = $false } }
        @{ Name = '160 room whose license carries no price'; Tag = 'ROOM_EQUIPMENT'; Type = 'RoomMailbox'; Skus = @('Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)')
           Set = { param($c) $c.AccountCreatedDate = '2021-01-04'; $c.DaysSinceAccountCreated = 1800 } }
        @{ Name = '160 room with sign-ins on record'; Tag = 'ROOM_EQUIPMENT'; Type = 'RoomMailbox'
           Set = { param($c) $c.LastSignIn = '2026-09-01'; $c.DaysSinceSignIn = 5 } }
    ) {
        It 'books nothing and is not remediable under a covering policy' {
            $held = @('SPE_E3'); if ($Skus) { $held = $Skus }
            $covered = script:New-LifeCtx -Skus $held -Type $Type; & $Set $covered
            $r = @(script:Invoke-Life $Tag $covered 'Covered' | Where-Object Tag -ne 'COLD_STORAGE')
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be 0
            $r[0].Metadata['RemediationIneligible'] | Should -BeTrue
            $r[0].Text | Should -Match 'Verify the remaining Exchange DLP licence'
        }
    }

    Context 'the Exchange Online Plan 1 options of a shared mailbox' {
        It 'notes the open DLP question on the archive retain card and files no package' {
            $make = { $c = script:New-LifeCtx -Type 'SharedMailbox'; $c.ArchiveStatus = 'Active'; $c.HasArchiveMailbox = $true; $c }
            $clear = @(script:Invoke-Life 'SHARED_MAILBOX' (& $make) 'Clear')
            $clear[0].Tag | Should -Be 'SHARED_MAILBOX_RETAIN'
            $clear[0].Text | Should -Not -Match 'data loss'
            $covered = @(script:Invoke-Life 'SHARED_MAILBOX' (& $make) 'Covered')
            $covered[0].Text | Should -BeLike '*Verify the remaining Exchange DLP licence before removing the license.*'
            $covered[0].Metadata['RemediationIneligible'] | Should -BeTrue
        }
        It 'does not name Plan 1 + Archiving as the cheaper option beside a covering policy' {
            foreach ($read in 'Clear', 'Covered') {
                $c = script:New-LifeCtx -Type 'SharedMailbox'; $c.ArchiveStatus = 'Active'; $c.HasArchiveMailbox = $true
                $recs = @(Invoke-Scenarios @($script:sLife['SHARED_MAILBOX'], $script:sLife['NON_HUMAN_PREMIUM']) $c (script:New-LifeTenant $read))
                $nh = @($recs | Where-Object Tag -eq 'NON_HUMAN_PREMIUM')
                $nh.Count | Should -Be 1
                $nh[0].Savings | Should -BeGreaterThan 0
                ($nh[0].Text -match 'Plan 1 \+ Archiving') | Should -Be ($read -eq 'Clear')
            }
        }
    }
}

Describe '265 and 275 keep a mailbox for a guest whose review is held over the DLP right' {
    BeforeAll {
        $script:s265 = $script:all | Where-Object Tag -eq 'F3_TO_F1'
        $script:s275 = $script:all | Where-Object Tag -eq 'EXO_SHELFWARE'
        $script:f5Stack = @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP')
        function script:New-FrontGuest([string[]]$Skus = $script:f5Stack) {
            # A Windows VDA license (no list price) keeps the Azure Virtual Desktop rights, so card 265's other guards stay the subject here (finding 17).
            $Skus = @($Skus) + 'E3_VDA_only'
            $c = script:New-DlpCtx -Skus $Skus -Silent
            $c.IsGuest = $true; $c.UserType = 'Guest'; $c.IsGuestWithLicense = $true
            # A measured idle mailbox (card 265, owner 2026-12-14), so only the guest's DLP right asks to keep it.
            $c.Email = [pscustomobject]@{ 'Send Count' = '0'; 'Receive Count' = '0'; 'Read Count' = '0' }
            $c.Mailbox = [pscustomobject]@{ 'Storage Used (Byte)' = '1048576' }
            $c
        }
        # The guest review as 265 reads it: at EUR 0, with or without the DLP marker.
        function script:New-GuestPrior([switch]$Held) {
            $review = [Recommendation]::new(); $review.Tag = 'GUEST_REVIEW'; $review.Savings = 0
            if ($Held) { $review.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@('SPE_F1') }
            @{ GUEST_REVIEW = @($review) }
        }
        function script:Add-Claim($Prior, [string]$Tag, [string[]]$Flagged) {
            $claim = [Recommendation]::new(); $claim.Tag = $Tag; $claim.Savings = 10
            if ($Flagged) { $claim.Metadata['FlaggedSkus'] = $Flagged }
            $Prior[$Tag] = @($claim)
        }
        function script:Invoke-265($Ctx, $Prior, $Tenant) {
            if ($null -eq $Tenant) { $Tenant = script:New-DlpTenant }
            & $script:s265.Evaluate $Ctx $Prior $Tenant
        }
        function script:Get-FrontRun($Ctx, $Tenant) {
            $recs = @(Invoke-Scenarios $script:all $Ctx $Tenant)
            $row = script:Get-DlpRow $Ctx $recs
            $csv = @(@($row) | ConvertTo-Csv -NoTypeInformation | ConvertFrom-Csv)
            $plan = Build-RemediationPlan -UserRows $csv -ActionData $script:actions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:sku
            @{ Recs = $recs; Row = $row
               Packaged = @($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_ } | ForEach-Object { $_.Tags }) }
        }
        function script:Get-Card($Run, [string]$Tag) { $Run.Recs | Where-Object Tag -eq $Tag }
        function script:Get-Booked($Run) { ConvertTo-StableDecimal $Run.Row.'Estimated Annual Savings (EUR)' }
    }

    Context 'the seats of the grid that moved' {
        BeforeAll {
            $root = (Resolve-Path "$PSScriptRoot\..").Path
            $jobPath = Join-Path $TestDrive 'front-job.json'
            $outPath = Join-Path $TestDrive 'front-seats.json'
            $wrapper = Join-Path $TestDrive 'front-wrapper.ps1'
            # The grid's F3 stacks with a Windows VDA license beside them, so finding 17 leaves the DLP question to decide.
            $gridPath = Join-Path $TestDrive 'front-grid.psd1'
            (Get-Content -LiteralPath "$root\tools\SeatSweep.Grid.psd1" -Raw).Replace("@('SPE_F1', ", "@('SPE_F1', 'E3_VDA_only', ") | Set-Content -LiteralPath $gridPath -Encoding utf8
            @{ Root = $root; GridPath = $gridPath; OutPath = $outPath; Label = 'front'
               ScannerPath = "$root\tests\ScenarioTagScanner.psm1"; Families = @('Enterprise', 'Business'); PstnData = @($true, $false)
               Shapes = @('gMbxDlpCovered', 'gMbxB2bDlpCovered', 'gMbxDlpClear', 'gMbxCa', 'gMbxB2bArchive')
               Stacks = @('SPE_F1+E3_VDA_only+EXCHANGESTANDARD+SPE_F5_COMP', 'SPE_F1+E3_VDA_only+EXCHANGESTANDARD+SPE_F5_COMP+EXCHANGEARCHIVE_ADDON',
                          'SPE_F1+E3_VDA_only+PURVIEW_SUITE_FLW+EXCHANGEARCHIVE_ADDON') } | ConvertTo-Json | Set-Content -LiteralPath $jobPath -Encoding utf8
            # The classes are loaded by 'using module' before the worker, as tools/Invoke-SeatSweep.ps1 starts it.
            Set-Content -LiteralPath $wrapper -Encoding utf8 -Value @(
                "using module '$root\modules\Classes.psm1'"
                "& '$root\tools\SeatSweep.Worker.ps1' -JobPath '$jobPath'"
                'exit $LASTEXITCODE')
            $script:frontLog = & pwsh -NoProfile -File $wrapper 2>&1
            $script:front = Get-Content -LiteralPath $outPath -Raw | ConvertFrom-Json
            function script:Get-Seats([string[]]$Shapes, [string]$Stack) {
                @($script:front.seats | Where-Object { $_.shape -in $Shapes -and $_.stack -eq $Stack })
            }
            function script:Get-SeatRec($Seat, [string]$Tag) { @($Seat.recs | Where-Object tag -eq $Tag) }
        }
        It 'evaluates every asked seat without a scenario error' {
            @($script:front.seats).Count | Should -Be 60 -Because (@($script:frontLog) -join "`n")
            $script:front.scenarioErrors | Should -Be 0
        }
        It 'keeps the downgrade and holds the Plan 1 removal on the 16 seats of <Stack>' -ForEach @(
            @{ Stack = 'SPE_F1+E3_VDA_only+EXCHANGESTANDARD+SPE_F5_COMP'; Row = 87.96 }
            @{ Stack = 'SPE_F1+E3_VDA_only+EXCHANGESTANDARD+SPE_F5_COMP+EXCHANGEARCHIVE_ADDON'; Row = 119.16 }
        ) {
            $seats = script:Get-Seats @('gMbxDlpCovered', 'gMbxB2bDlpCovered') $Stack
            $seats.Count | Should -Be 8
            foreach ($seat in $seats) {
                (script:Get-SeatRec $seat 'F3_TO_F1')[0].savings | Should -Be 76.32 -Because $seat.seat
                $shelf = (script:Get-SeatRec $seat 'EXO_SHELFWARE')[0]
                $shelf.savings | Should -Be 0 -Because $seat.seat
                $shelf.tier | Should -Be 2 -Because $seat.seat
                $seat.rowSav | Should -Be $Row -Because $seat.seat
                $claimed = @($seat.recs | Where-Object savings -gt 0 | ForEach-Object { $_.flaggedSkus -split ',' })
                $claimed | Should -Not -Contain 'EXCHANGESTANDARD' -Because $seat.seat
                $claimed | Should -Not -Contain 'SPE_F5_COMP' -Because $seat.seat
            }
        }
        It 'holds the downgrade on the 8 seats with no Exchange plan beside F3' {
            $seats = script:Get-Seats @('gMbxDlpCovered', 'gMbxB2bDlpCovered') 'SPE_F1+E3_VDA_only+PURVIEW_SUITE_FLW+EXCHANGEARCHIVE_ADDON'
            $seats.Count | Should -Be 8
            foreach ($seat in $seats) {
                $front = (script:Get-SeatRec $seat 'F3_TO_F1')[0]
                $front.savings | Should -Be 0 -Because $seat.seat
                $front.tier | Should -Be 2 -Because $seat.seat
                $seat.rowSav | Should -Be 42.84 -Because $seat.seat
            }
        }
        It 'holds the downgrade for the mailbox alone beside a guest review at EUR 0 for another reason (<Shape>)' -ForEach @(
            @{ Shape = 'gMbxCa' }, @{ Shape = 'gMbxB2bArchive' }
        ) {
            $seats = script:Get-Seats @($Shape) 'SPE_F1+E3_VDA_only+PURVIEW_SUITE_FLW+EXCHANGEARCHIVE_ADDON'
            $seats.Count | Should -Be 4
            foreach ($seat in $seats) {
                (script:Get-SeatRec $seat 'GUEST_REVIEW')[0].savings | Should -Be 0 -Because $seat.seat
                # No Exchange plan beside F3 and no mailbox facts: the downgrade is held for the mailbox itself (owner, 2026-12-14).
                (script:Get-SeatRec $seat 'F3_TO_F1')[0].savings | Should -Be 0 -Because $seat.seat
                $seat.rowSav | Should -Be 42.84 -Because $seat.seat
            }
        }
        It 'leaves the clear twins on the guest review alone' {
            $clear = script:Get-Seats @('gMbxDlpClear') 'SPE_F1+E3_VDA_only+PURVIEW_SUITE_FLW+EXCHANGEARCHIVE_ADDON'
            @($clear).Count | Should -Be 4
            foreach ($seat in $clear) {
                (script:Get-SeatRec $seat 'F3_TO_F1').Count | Should -Be 0 -Because $seat.seat
                $seat.rowSav | Should -Be 98.28 -Because $seat.seat
            }
        }
    }

    It 'marks a guest review held over the right, and no other' {
        $covered = script:Get-FrontRun (script:New-FrontGuest) (script:New-DlpTenant -Compliance (script:New-CoveredData))
        (script:Get-Card $covered 'GUEST_REVIEW').Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeTrue
        $clear = script:Get-FrontRun (script:New-FrontGuest) (script:New-DlpTenant)
        (script:Get-Card $clear 'GUEST_REVIEW').Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeFalse
    }
    It 'names the relied licenses, keeps the mailbox in its text and files no Plan 1 removal' {
        $run = script:Get-FrontRun (script:New-FrontGuest) (script:New-DlpTenant -Compliance (script:New-CoveredData))
        $front = script:Get-Card $run 'F3_TO_F1'
        $front.Savings | Should -BeGreaterThan 0
        @($front.Metadata['ReliedUponSkus']) | Should -Be @('EXCHANGESTANDARD', 'SPE_F5_COMP')
        $front.Text | Should -BeLikeExactly '*The mailbox stays on * and the Exchange data loss prevention right on *: keep these licenses.*'
        $shelf = script:Get-Card $run 'EXO_SHELFWARE'
        $shelf.Savings | Should -Be 0; $shelf.Tier | Should -Be 2; $shelf.Confidence | Should -Be 'Review'
        $shelf.Metadata['RemediationIneligible'] | Should -BeTrue
        $shelf.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $shelf.Text | Should -BeLikeExactly '*Removing this license is not proposed and no saving is booked.'
        $shelf.Text | Should -Not -Match 'savings:|would otherwise|Consider whether'
        $run.Packaged | Should -Contain 'F3_TO_F1'
        $run.Packaged | Should -Not -Contain 'EXO_SHELFWARE'
        script:Get-Booked $run | Should -Be ([decimal]$front.Savings)
    }
    It 'holds both and files neither when the Plan 1 mailbox plan is switched off' {
        $off = @{ $script:upn = @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') } }
        $run = script:Get-FrontRun (script:New-FrontGuest) (script:New-DlpTenant -Compliance (script:New-CoveredData) -OffTokens $off)
        foreach ($tag in 'F3_TO_F1', 'EXO_SHELFWARE') {
            $card = script:Get-Card $run $tag
            $card.Savings | Should -Be 0 -Because $tag; $card.Tier | Should -Be 2 -Because $tag
            $card.Metadata['RemediationIneligible'] | Should -BeTrue -Because $tag
            $run.Packaged | Should -Not -Contain $tag
        }
        $front = script:Get-Card $run 'F3_TO_F1'
        $front.Text | Should -BeLikeExactly '*provides no mailbox entitlement. Moving to it is not proposed and no saving is booked.*'
        $front.Text | Should -Not -Match 'Potential annual savings|would reduce|would otherwise'
    }
    It 'books the downgrade on the Plan 1 mailbox and Plan 1 of a held guest' {
        $r = script:Invoke-265 (script:New-FrontGuest) (script:New-GuestPrior -Held)
        $r.Savings | Should -BeGreaterThan 0
        @($r.Metadata['ReliedUponSkus'])[0] | Should -Be 'EXCHANGESTANDARD'
    }
    It 'holds the downgrade when <Name>' -ForEach @(
        @{ Name = 'no Exchange plan is held beside F3'; Skus = @('SPE_F1', 'SPE_F5_COMP') }
        @{ Name = 'an earlier card claims the Plan 1'; Claim = 'DUPLICATE'; Flagged = @('EXCHANGESTANDARD') }
        @{ Name = 'an earlier card claims the license carrying the right'; Claim = 'INACTIVE_ADDON'; Flagged = @('SPE_F5_COMP') }
        @{ Name = 'a legacy protocol move is booked'; Claim = 'LEGACY_SERVICE' }
        @{ Name = 'the mailbox type was not read'; Mailbox = '' }
        @{ Name = 'the mailbox is not a user mailbox'; Mailbox = 'SharedMailbox' }
        @{ Name = 'the Exchange sweep did not connect'; NoExo = $true }
        @{ Name = 'the only other license is in no catalogue'; Skus = @('SPE_F1', 'EXCHANGESTANDARD', 'NOT_A_CATALOGUED_SKU') }
        @{ Name = 'the license carrying the right has a plan switched off'; Off = @{ SPE_F5_COMP = @('A_SWITCHED_OFF_PLAN') } }
        @{ Name = 'the Plan 2 carrying the right is switched off'; Skus = @('SPE_F1', 'EXCHANGESTANDARD', 'EXCHANGEENTERPRISE'); Off = @{ EXCHANGEENTERPRISE = @('EXCHANGE_S_ENTERPRISE') } }
        @{ Name = 'no switched-off-plan map was read'; NoMaps = $true }
        @{ Name = 'the flat switched-off map was not read'; Missing = 'UserDisabledPlansMap' }
        @{ Name = 'the per-license switched-off map was not read'; Missing = 'UserLicenseOffTokensMap' }
    ) {
        $c = if ($Skus) { script:New-FrontGuest $Skus } else { script:New-FrontGuest }
        if ($null -ne $Mailbox) { $c.MailboxType = $Mailbox }
        $prior = script:New-GuestPrior -Held
        if ($Claim) { script:Add-Claim $prior $Claim $Flagged }
        $t = if ($NoExo) { script:New-DlpTenant -ExoConnected $false }
             elseif ($Off) { script:New-DlpTenant -OffTokens @{ $script:upn = $Off } }
             elseif ($NoMaps) { script:New-DlpTenant -NoOffMaps }
             elseif ($Missing) { script:New-DlpTenant -MissingMap $Missing }
             else { script:New-DlpTenant }
        $r = script:Invoke-265 $c $prior $t
        $r.Savings | Should -Be 0; $r.Tier | Should -Be 2; $r.Confidence | Should -Be 'Review'
        $r.Metadata['RemediationIneligible'] | Should -BeTrue
        $r.Metadata.ContainsKey('ReliedUponSkus') | Should -BeFalse
        $r.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $r.Text | Should -BeLikeExactly '*Moving to it is not proposed and no saving is booked.*'
    }
    It 'relies on Plan 2 when an earlier card claims the Plan 1 beside it' {
        $prior = script:New-GuestPrior -Held
        script:Add-Claim $prior 'DUPLICATE' @('EXCHANGESTANDARD')
        $r = script:Invoke-265 (script:New-FrontGuest @('SPE_F1', 'EXCHANGESTANDARD', 'EXCHANGEENTERPRISE')) $prior
        $r.Savings | Should -BeGreaterThan 0
        @($r.Metadata['ReliedUponSkus'])[0] | Should -Be 'EXCHANGEENTERPRISE'
    }
    It 'changes nothing beside a guest review at EUR 0 that carries no marker' {
        $c = script:New-FrontGuest @('SPE_F1', 'SPE_F5_COMP')
        $r = script:Invoke-265 $c (script:New-GuestPrior)
        $r.Savings | Should -BeGreaterThan 0
        $r.Metadata.ContainsKey('ReliedUponSkus') | Should -BeFalse
        $r.Text | Should -Not -Match 'The mailbox stays on'
        $prior = script:New-GuestPrior
        $plan1 = script:New-FrontGuest
        $front = script:Invoke-265 $plan1 $prior
        $prior['F3_TO_F1'] = @($front)
        (& $script:s275.Evaluate $plan1 $prior (script:New-DlpTenant)).Savings | Should -BeGreaterThan 0
    }
    It 'removes a plan the downgrade does not rely on' {
        $prior = script:New-GuestPrior -Held
        $front = [Recommendation]::new(); $front.Tag = 'F3_TO_F1'; $front.Savings = 10
        $front.Metadata['ReliedUponSkus'] = [string[]]@('EXCHANGEENTERPRISE', 'SPE_F5_COMP')
        $prior['F3_TO_F1'] = @($front)
        (& $script:s275.Evaluate (script:New-FrontGuest) $prior (script:New-DlpTenant)).Savings | Should -BeGreaterThan 0
    }
    It 'names one license where Plan 2 is both the mailbox and a carrier, holding <Skus>' -ForEach @(
        @{ Skus = @('SPE_F1', 'EXCHANGEENTERPRISE') }
        @{ Skus = @('SPE_F1', 'EXCHANGEENTERPRISE', 'SPE_F5_COMP') }
    ) {
        $r = script:Invoke-265 (script:New-FrontGuest $Skus) (script:New-GuestPrior -Held)
        @($r.Metadata['ReliedUponSkus']) | Should -Be @('EXCHANGEENTERPRISE')
        $r.Text | Should -BeLikeExactly '*The mailbox and the Exchange data loss prevention right stay on *(Plan 2)*: keep that license. *'
        $r.Text | Should -Not -Match 'keep these licenses'
    }
    It 'names both licenses where another one carries the right' {
        $r = script:Invoke-265 (script:New-FrontGuest) (script:New-GuestPrior -Held)
        @($r.Metadata['ReliedUponSkus']) | Should -Be @('EXCHANGESTANDARD', 'SPE_F5_COMP')
        $r.Text | Should -BeLikeExactly '*The mailbox stays on *(Plan 1)* and the Exchange data loss prevention right on *F5*Compliance*: keep these licenses. *'
    }
    It 'speaks of no lost mailbox on a relied card with <Name>' -ForEach @(
        @{ Name = 'stored mail'; Confidence = 'Medium'; KeepsWithout = $true
           Set = { param($c) $c.MailboxSizeMB = 6000; $c.Mailbox = [pscustomobject]@{ 'Storage Used (Byte)' = '6291456000' } } }
        @{ Name = 'an archive'; Confidence = 'Review'; KeepsWithout = $true
           Set = { param($c) $c.MailboxSizeMB = 50; $c.HasArchiveMailbox = $true; $c.ArchiveSizeMB = 10 } }
        @{ Name = 'a litigation hold'; Confidence = 'Review'; KeepsWithout = $false
           Set = { param($c) $c.IsLitigationHold = $true; $c.HoldEvidenceState = 'Affirmative'; $c.HoldEvidenceKinds = @('LitigationHold') } }
        @{ Name = 'a hold marker that says nothing'; Confidence = 'Review'; KeepsWithout = $false; Set = { param($c) $c.IsLitigationHold = $true } }
    ) {
        $c = script:New-FrontGuest; & $Set $c
        $relied = script:Invoke-265 $c (script:New-GuestPrior -Held)
        $relied.Text | Should -Match 'The mailbox stays on'
        $relied.Text | Should -Not -Match 'mailbox entitlement|stored content|if email is not needed|blocks the swap|removing the license|before reclaiming|Before switching to F1'
        $relied.Confidence | Should -Be $Confidence
        $plain = script:Invoke-265 $c (script:New-GuestPrior)
        if ($KeepsWithout) {
            # Stored mail and an archive are reasons of their own (owner, 2026-12-14), so the plan stays without the marker too.
            $plain.Text | Should -BeLike '*Email stays on *(Plan 1)*: keep that license.*'
        } else {
            $plain.Text | Should -BeLike '*carries no Exchange mailbox entitlement, so resolve*'
            $plain.Text | Should -Match 'if email is not needed'
            $plain.Text | Should -BeLike '*Before switching to F1, verify that this mailbox is no longer required*'
        }
    }
    It 'holds the downgrade of a held guest whose stored mail size was not read' {
        $c = script:New-FrontGuest; $c.MailboxSizeMB = $null; $c.Mailbox = $null; $c.MissingDataSources = @('MailboxUsage')
        foreach ($prior in @((script:New-GuestPrior -Held), (script:New-GuestPrior))) {
            $r = script:Invoke-265 $c $prior
            $r.Savings | Should -Be 0; $r.Tier | Should -Be 2
            $r.Metadata.ContainsKey('ReliedUponSkus') | Should -BeFalse
            $r.Text | Should -BeLike '*The stored mail size was not read.*No other license on this account is shown to keep the mailbox.*'
        }
    }
    It 'keeps a held mailbox at EUR 0 and still names the hold, whether the card relies on a license or is held itself' {
        $c = script:New-FrontGuest; $c.MailboxSizeMB = 50; $c.IsLitigationHold = $true; $c.HoldEvidenceState = 'Affirmative'; $c.HoldEvidenceKinds = @('LitigationHold')
        $relied = script:Invoke-265 $c (script:New-GuestPrior -Held)
        $relied.Savings | Should -Be 0
        $relied.Text | Should -BeLike '*CAUTION: this mailbox *confirm with the records owner that a license that stays covers it*not booked here while the mailbox *'
        $alone = script:New-FrontGuest @('SPE_F1', 'SPE_F5_COMP'); $alone.IsLitigationHold = $true
        $held = script:Invoke-265 $alone (script:New-GuestPrior -Held)
        $held.Metadata['ExchangeDlpBlockedSkus'] | Should -Not -BeNullOrEmpty -Because 'non-vacuity: this is the held card'
        $held.Text | Should -BeLike '*CAUTION: this mailbox *a license that stays covers it*'
        $c.IsLitigationHold = $false
        (script:Invoke-265 $c (script:New-GuestPrior -Held)).Text | Should -Not -Match 'CAUTION' -Because 'control: no hold, no note'
    }
    It 'still names the archive as needing cover on a relied card' {
        $c = script:New-FrontGuest; $c.HasArchiveMailbox = $true; $c.ArchiveSizeMB = 10
        (script:Invoke-265 $c (script:New-GuestPrior -Held)).Text | Should -BeLikeExactly '*confirm a license that stays covers it.*'
    }
    It 'does not swap the relied Plan 1 into a bundle, and swaps it where nothing relies on it' {
        $s278 = $script:all | Where-Object Tag -eq 'BUNDLE_OPPORTUNITY'
        $c = script:New-FrontGuest @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP', 'OFFICESUBSCRIPTION')
        $t = script:New-DlpTenant
        $t.TenantFamily = 'Business'; $t.BusinessFamilyConsumed = 10; $t.BusinessFamilyProvisioned = 10
        $free = @(& $s278.Evaluate $c (script:New-GuestPrior -Held) $t)
        @($free | Where-Object { $_.Text -like 'Exchange Plan 1*' }).Count | Should -Be 1 -Because 'non-vacuity: the swap is offered on this account'
        $prior = script:New-GuestPrior -Held
        $front = script:Invoke-265 $c $prior $t
        @($front.Metadata['ReliedUponSkus']) | Should -Contain 'EXCHANGESTANDARD'
        $prior['F3_TO_F1'] = @($front)
        @(& $s278.Evaluate $c $prior $t | Where-Object { $_ -and $_.Text -like 'Exchange Plan 1*' }).Count | Should -Be 0
        # A card that books nothing still says to keep the license, so the swap stays off too.
        $c.SPTotal = 3
        $zero = script:Invoke-265 $c (script:New-GuestPrior -Held) $t
        $zero.Savings | Should -Be 0 -Because 'non-vacuity'
        @($zero.Metadata['ReliedUponSkus']) | Should -Contain 'EXCHANGESTANDARD'
        $zero.Text | Should -Match 'keep these licenses'
        $prior['F3_TO_F1'] = @($zero)
        @(& $s278.Evaluate $c $prior $t | Where-Object { $_ -and $_.Text -like 'Exchange Plan 1*' }).Count | Should -Be 0
    }
    It 'says an active archive still needs coverage on the held Plan 1 card' {
        $c = script:New-FrontGuest; $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active'
        $run = script:Get-FrontRun $c (script:New-DlpTenant -Compliance (script:New-CoveredData))
        (script:Get-Card $run 'EXO_SHELFWARE').Text | Should -BeLikeExactly '*An active archive mailbox also depends on licensed archive coverage.'
    }
}

# The #452 follow-up: the gate cleaned the held list only. A removed, claimed or switched-off part number is now
# read in the same cleaned form, so a zero-width character or a surrounding space cannot count a survivor.
Describe 'The Exchange DLP gate compares every part number in one cleaned form' {
    BeforeDiscovery {
        $zw = [string][char]0x200B; $bom = [string][char]0xFEFF; $sp = 'SHAREPOINTENTERPRISE'
        $script:dlpSpellings = @(
            @{ How = 'no extra character'; Spelling = $sp }
            @{ How = 'U+200B inside'; Spelling = "SHAREPOINT${zw}ENTERPRISE" }
            @{ How = 'U+FEFF in front'; Spelling = "$bom$sp" }
            @{ How = 'U+FEFF behind'; Spelling = "$sp$bom" }
            @{ How = 'a trailing space'; Spelling = "$sp " }
            @{ How = 'a leading space'; Spelling = " $sp" }
            @{ How = 'a space inside U+FEFF'; Spelling = "$bom $sp $bom" }
            @{ How = 'lower case'; Spelling = $sp.ToLowerInvariant() }
        )
        $script:dlpEntryCases = @(foreach ($entry in 'removed', 'claimed', 'switched-off') {
            foreach ($s in $script:dlpSpellings) { @{ Entry = $entry; How = $s.How; Spelling = $s.Spelling } }
        })
        $script:dlpCardCases = @($script:dlpEntryCases | Where-Object { $_.Entry -ne 'removed' })
    }
    BeforeAll {
        # One seat: Exchange Online (Plan 2) goes, SharePoint Online (Plan 2) is held with every plan on.
        # $Entry says which list names $Spelling; 'none' leaves the survivor alone.
        function script:New-CleanFormCase([string]$Entry, [string]$Spelling) {
            $case = @{ Removed = @('EXCHANGEENTERPRISE'); Priors = @{}; Off = @{} }
            switch ($Entry) {
                'removed' { $case.Removed = @('EXCHANGEENTERPRISE', $Spelling) }
                'claimed' {
                    $rec = [Recommendation]::new(); $rec.Tag = 'DUPLICATE'; $rec.Savings = 1
                    $rec.Metadata.FlaggedSkus = [string[]]@($Spelling)
                    $case.Priors = @{ DUPLICATE = @($rec) }
                }
                'switched-off' { $case.Off = @{ $script:upn = @{ $Spelling = @('SHAREPOINTENTERPRISE') } } }
            }
            $case.Tenant = script:New-DlpTenant -Compliance (script:New-CoveredData) -OffTokens $case.Off
            $case
        }
        function script:Get-CleanFormGate([string]$Entry, [string]$Spelling) {
            $case = script:New-CleanFormCase $Entry $Spelling
            Get-LoaExchangeDlpGate -Ctx (script:New-DlpCtx -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE')) -Tenant $case.Tenant -PriorResults $case.Priors -RemovedSkus $case.Removed
        }
    }
    It 'counts the survivor while no list names it' {
        $g = script:Get-CleanFormGate 'none' ''
        $g.Blocked | Should -BeFalse
        @($g.Survivors) | Should -Be @('SHAREPOINTENTERPRISE')
    }
    It 'does not count a survivor the <Entry> list names with <How>' -ForEach $script:dlpEntryCases {
        $g = script:Get-CleanFormGate $Entry $Spelling
        $g.Blocked | Should -BeTrue
        @($g.Survivors).Count | Should -Be 0
    }
    It 'still counts the survivor when the <_> list names another licence with the same extra characters' -ForEach @('removed', 'claimed', 'switched-off') {
        $other = " $([char]0xFEFF)SHAREPOINT$([char]0x200B)STANDARD "
        (script:Get-CleanFormGate $_ $other).Blocked | Should -BeFalse
    }
    It 'counts a held survivor spelled with <How>' -ForEach $script:dlpSpellings {
        $ctx = script:New-DlpCtx -Skus @('EXCHANGEENTERPRISE', $Spelling)
        $t = script:New-DlpTenant -Compliance (script:New-CoveredData)
        $g = Get-LoaExchangeDlpGate -Ctx $ctx -Tenant $t -PriorResults @{} -RemovedSkus @('EXCHANGEENTERPRISE')
        $g.Blocked | Should -BeFalse
        @($g.Survivors) | Should -Be @('SHAREPOINTENTERPRISE')
    }
    It 'reads a cleaned switched-off key whatever the entry holds for it' {
        $off = @{ $script:upn = @{ "SHAREPOINTENTERPRISE$([char]0xFEFF) " = @() } }
        $t = script:New-DlpTenant -Compliance (script:New-CoveredData) -OffTokens $off
        $ctx = script:New-DlpCtx -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE')
        (Get-LoaExchangeDlpGate -Ctx $ctx -Tenant $t -PriorResults @{} -RemovedSkus @('EXCHANGEENTERPRISE')).Blocked | Should -BeTrue
    }
    It '120 books the move while no list names the survivor' {
        $case = script:New-CleanFormCase 'none' ''
        $r = @(& $script:s120.Evaluate (script:New-DlpCtx -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE')) $case.Priors $case.Tenant)
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be 40.80d
        $r[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }
    It '120 books nothing where the <Entry> list names the survivor with <How>' -ForEach $script:dlpCardCases {
        $case = script:New-CleanFormCase $Entry $Spelling
        $r = @(& $script:s120.Evaluate (script:New-DlpCtx -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE')) $case.Priors $case.Tenant)
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be 0
        $r[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $r[0].Text | Should -BeLikeExactly "*$($script:sCovered) $($script:verify)*"
    }
    It 'asks the move gate for a removed right spelled with <How>' -ForEach @(
        @{ How = 'U+FEFF and a space'; Sku = " $([char]0xFEFF)EXCHANGEENTERPRISE " }
        @{ How = 'U+200B inside'; Sku = "EXCHANGE$([char]0x200B)ENTERPRISE" }
    ) {
        $ctx = script:New-DlpCtx -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE')
        $t = script:New-DlpTenant -Compliance (script:New-CoveredData)
        $survivor = "SHAREPOINTENTERPRISE$([char]0xFEFF) "
        (Get-LoaExchangeDlpMoveGate -Ctx $ctx -Tenant $t -PriorResults @{} -RemovedSkus @($Sku)).Blocked | Should -BeFalse
        (Get-LoaExchangeDlpMoveGate -Ctx $ctx -Tenant $t -PriorResults @{} -RemovedSkus @($Sku)).State | Should -Not -Be 'NotAsked'
        (Get-LoaExchangeDlpMoveGate -Ctx $ctx -Tenant $t -PriorResults @{} -RemovedSkus @($Sku, $survivor)).Blocked | Should -BeTrue
        (Get-LoaExchangeDlpMoveGate -Ctx $ctx -Tenant $t -PriorResults @{} -RemovedSkus @($Sku, $survivor) -TargetSkus @($Sku)).State | Should -Be 'NotAsked'
        (Get-LoaExchangeDlpMoveGate -Ctx $ctx -Tenant $t -PriorResults @{} -RemovedSkus @(" EXCHANGESTANDARD$([char]0xFEFF)")).State | Should -Be 'NotAsked'
    }
    It 'holds a removal that names the survivor with a space, through the removal gate' {
        $ctx = script:New-DlpCtx -Skus @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE')
        $t = script:New-DlpTenant -Compliance (script:New-CoveredData)
        (Get-LoaExchangeDlpRemovalGate -Ctx $ctx -Tenant $t -PriorResults @{} -RemovedSkus @('EXCHANGEENTERPRISE', ' SHAREPOINTENTERPRISE ') -StaysInUse).Blocked | Should -BeTrue
        (Get-LoaExchangeDlpRemovalGate -Ctx $ctx -Tenant $t -PriorResults @{} -RemovedSkus @('EXCHANGEENTERPRISE') -StaysInUse).Blocked | Should -BeFalse
    }
}

# Register item 42: the same rule for the question whether a full Exchange plan stays on the account (audit finding 10).
Describe 'The full Exchange plan that stays is read in one cleaned form' {
    BeforeDiscovery {
        $zw = [string][char]0x200B; $bom = [string][char]0xFEFF; $plan = 'EXCHANGESTANDARD'
        $spellings = @(
            @{ How = 'no extra character'; Spelling = $plan }
            @{ How = 'U+200B inside'; Spelling = "EXCHANGE${zw}STANDARD" }
            @{ How = 'U+FEFF in front'; Spelling = "$bom$plan" }
            @{ How = 'a leading space'; Spelling = " $plan" }
            @{ How = 'a trailing space'; Spelling = "$plan " }
            @{ How = 'a space inside U+FEFF'; Spelling = "$bom $plan $bom" }
            @{ How = 'lower case'; Spelling = $plan.ToLowerInvariant() }
        )
        $script:ferCases = @(foreach ($list in 'removed', 'claimed', 'switched-off') {
            foreach ($s in $spellings) { @{ List = $list; How = $s.How; Spelling = $s.Spelling } }
        })
    }
    BeforeAll {
        # Microsoft 365 E3 goes, Exchange Online (Plan 1) is held beside it. $List says which list names $Spelling; 'none' leaves it alone.
        function script:Test-FerRemains([string]$List, [string]$Spelling, [string[]]$Off = @('EXCHANGE_S_STANDARD')) {
            $removed = @('SPE_E3'); $priors = @{}; $offTokens = @{}
            switch ($List) {
                'removed' { $removed = @('SPE_E3', $Spelling) }
                'claimed' {
                    $rec = [Recommendation]::new(); $rec.Tag = 'DUPLICATE'; $rec.Savings = 1
                    $rec.Metadata.FlaggedSkus = [string[]]@($Spelling)
                    $priors = @{ DUPLICATE = @($rec) }
                }
                'switched-off' { $offTokens = @{ $script:upn = @{ $Spelling = $Off } } }
            }
            $tenant = script:New-DlpTenant -Compliance (script:New-CoveredData) -OffTokens $offTokens
            Test-LoaFullExchangeRemains -Ctx (script:New-DlpCtx -Skus @('SPE_E3', 'EXCHANGESTANDARD')) -Tenant $tenant -PriorResults $priors -RemovedSkus $removed
        }
    }
    It 'counts the plan while no list names it' { script:Test-FerRemains 'none' '' | Should -BeTrue }
    It 'does not count a plan the <List> list names with <How>' -ForEach $script:ferCases {
        script:Test-FerRemains $List $Spelling | Should -BeFalse
    }
    It 'still counts the plan when the <_> list names another license with the same extra characters' -ForEach @('removed', 'claimed', 'switched-off') {
        script:Test-FerRemains $_ " $([char]0xFEFF)EXCHANGE$([char]0x200B)ENTERPRISE " | Should -BeTrue
    }
    It 'still counts the plan when only another service of that license is switched off' {
        script:Test-FerRemains 'switched-off' ' EXCHANGESTANDARD' -Off @('YAMMER_ENTERPRISE') | Should -BeTrue
    }
    It 'reads both entries where one license stands in the switched-off list twice' {
        $entry = [ordered]@{ 'EXCHANGESTANDARD' = @('EXCHANGE_S_STANDARD'); ' EXCHANGESTANDARD' = @('YAMMER_ENTERPRISE') }
        $tenant = script:New-DlpTenant -Compliance (script:New-CoveredData) -OffTokens @{ $script:upn = $entry }
        Test-LoaFullExchangeRemains -Ctx (script:New-DlpCtx -Skus @('SPE_E3', 'EXCHANGESTANDARD')) -Tenant $tenant -PriorResults @{} -RemovedSkus @('SPE_E3') | Should -BeFalse
    }
}
