using module ..\modules\Classes.psm1

# Audit finding 01 (Batch 1): a nonempty InPlaceHolds array is not proof that a mailbox is preserved.
# The collector classifies what Exchange Online returned; only evidence that retains mailbox content
# may support the inactive-mailbox route on a disabled account. Everything else is a review at EUR 0
# that no remediation package may act on ('Remediation Ineligible Tags', the shared R1 routing marker).
# Every fixture is synthetic (contoso.com).

BeforeAll {
    $script:heRoot = (Resolve-Path "$PSScriptRoot\..").Path
    foreach ($name in 'Helpers', 'GraphCollection', 'UserContext', 'ScenarioEngine', 'OutputWriter', 'SummaryEngine', 'SkuInventory', 'RemediationEngine') {
        Import-Module (Join-Path $script:heRoot "modules\$name.psm1") -Force -DisableNameChecking
    }
    $script:heSkuData = Initialize-SkuData -ScriptRoot $script:heRoot -WarningAction SilentlyContinue 6> $null
    $script:heScenarios = @(Import-Scenarios -Path (Join-Path $script:heRoot 'scenarios'))
    $script:heE3 = [math]::Round((ConvertTo-StableDecimal $script:heSkuData.MonthlyPrices['SPE_E3']) * 12, 2)
    $script:heDyn = [math]::Round((ConvertTo-StableDecimal $script:heSkuData.MonthlyPrices['DYN365_ENTERPRISE_SALES']) * 12, 2)
    $script:heId = '0123456789abcdef0123456789abcdef'
    $script:heUniH = 'UniH01234567-89ab-cdef-0123-456789abcdef'
    $script:heColumn = 'Remediation Ineligible Tags'

    # The production mailbox sweep, taken from the module by AST and run in the module's own scope with a
    # stand-in for Get-EXOMailbox: the loop that fills the lookup maps is the shipped one, not a copy.
    $moduleAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:heRoot 'modules\SkuInventory.psm1'), [ref]$null, [ref]$null)
    $assignments = @($moduleAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$script:_FetchMailboxTypes' }, $true))
    if ($assignments.Count -ne 1) { throw "expected one mailbox sweep scriptblock, found $($assignments.Count)" }
    $sweepText = $assignments[0].Right.Extent.Text.Trim()
    $script:heSweepBody = $sweepText.Substring(1, $sweepText.Length - 2)
    $script:heModuleText = Get-Content -LiteralPath (Join-Path $script:heRoot 'modules\SkuInventory.psm1') -Raw

    function script:New-HeMailbox {
        param([string]$Upn = 'user@contoso.com', [bool]$Litigation = $false, [AllowNull()][object]$Holds = @(), [string]$Type = 'UserMailbox', [string[]]$Without = @())
        $properties = [ordered]@{
            UserPrincipalName = $Upn; RecipientTypeDetails = $Type; PrimarySmtpAddress = $Upn
            LitigationHoldEnabled = $Litigation; InPlaceHolds = $Holds; ArchiveStatus = $null; AutoExpandingArchiveEnabled = $false
            ForwardingAddress = $null; ForwardingSmtpAddress = $null; DeliverToMailboxAndForward = $false
        }
        foreach ($name in $Without) { $properties.Remove($name) }
        [PSCustomObject]$properties
    }

    function script:Invoke-HeSweep {
        param([object[]]$Mailboxes)
        & (Get-Module SkuInventory) {
            param($Body, $StandIn)
            $script:heStandInMailboxes = $StandIn
            function Get-EXOMailbox { [CmdletBinding()] param($ResultSize, [string[]]$Properties) $script:heStandInMailboxes }
            $lkpMailboxType = @{}; $lkpLitigationHold = @{}; $lkpMailboxHoldEvidence = @{}; $lkpMailboxPrimarySmtp = @{}; $lkpSmtpToUpn = @{}
            $lkpArchiveStatus = @{}; $lkpAutoExpandingArchive = @{}; $lkpAutoExpandingArchiveKnown = @{}
            $lkpForwardingTarget = @{}; $lkpDeliverAndForward = @{}
            $completed = $false
            & ([scriptblock]::Create($Body)) ([ref]$completed)
            @{
                LkpMailboxType = $lkpMailboxType; LkpLitigationHold = $lkpLitigationHold; LkpMailboxHoldEvidence = $lkpMailboxHoldEvidence
                LkpArchiveStatus = $lkpArchiveStatus; LkpAutoExpandingArchive = $lkpAutoExpandingArchive
                LkpForwardingTarget = $lkpForwardingTarget; LkpDeliverAndForward = $lkpDeliverAndForward
                LkpMailboxPrimarySmtp = $lkpMailboxPrimarySmtp; LkpSmtpToUpn = $lkpSmtpToUpn; Completed = $completed
            }
        } $script:heSweepBody $Mailboxes
    }

    # The orchestrator's per-user path: sweep -> Build-UserContext -> scenarios -> primary category -> CSV row.
    function script:Invoke-HePipeline {
        param(
            [object]$Mailbox, [string]$Skus = 'SPE_E3', [bool]$Enabled = $false, [string]$Upn = 'user@contoso.com',
            [bool]$ExoConnected = $true, [hashtable]$Overrides = @{}
        )
        $sweep = Invoke-HeSweep -Mailboxes @(if ($Mailbox) { $Mailbox })
        $inv = @{
            LkpUserObj = @{ $Upn = [PSCustomObject]@{ DisplayName = $Upn; Department = 'IT'; UserType = 'Member'; AccountEnabled = $Enabled } }
            UserLicenseMap = @{ $Upn = $Skus }; UserDisabledPlansMap = @{}; LkpSignIn = @{}; SignInDataLoaded = $true
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        foreach ($key in $sweep.Keys) { $inv[$key] = $sweep[$key] }
        $lookups = @{
            ActiveUser = @{ $Upn = [PSCustomObject]@{ 'User Principal Name' = $Upn; 'Is Deleted' = 'False' } }
            M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}
            EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{}
        }
        $thresholds = @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        $ctx = Build-UserContext -UPN $Upn -Lookups $lookups -SkuInventoryData $inv -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
            -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} } -SkuData $script:heSkuData -Thresholds $thresholds
        foreach ($key in $Overrides.Keys) { $ctx.$key = $Overrides[$key] }
        $tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:heSkuData; AvailableData = @('ActivityData'); UserDisabledPlansMap = @{}; ExoConnected = $ExoConnected; ExoDataPopulated = $ExoConnected }
        # Audit finding 37: the test tenant read every DLP policy and found none, so no Exchange DLP right is at stake.
        $tenant.ComplianceData = @{ Loaded = $true; RetentionPoliciesLoaded = $false; SensitivityLabelsLoaded = $false; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpUserScope = @{}; DlpSenderGroups = @{} }
        $recs = @(Invoke-Scenarios -Scenarios $script:heScenarios -Context $ctx -TenantContext $tenant)
        $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $inv
        @{ Ctx = $ctx; Recs = $recs; Row = $row; Inventory = $inv; Tenant = $tenant }
    }

    function script:Get-HeRec { param($Result, [string]$Tag) @($Result.Recs | Where-Object { $_.Tag -eq $Tag }) }

    # 120-ExoRightSizing reads both report rows before it prices anything.
    function script:Get-HeExoOverrides {
        @{ Mailbox = [PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com' }; Email = [PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com' }; MailboxSizeMB = 1000; EmailIntensity = 'Low'
            LastSignIn = '2026-11-26'; DaysSinceSignIn = 1; HasAnyActivity = $true; EmailSend = 20; EmailReceive = 40; EmailRead = 40; EmailTotal = 100 }
    }

    function script:New-HeRec {
        param([string]$Tag, [decimal]$Savings = 0, [decimal]$Compliance = 0, [int]$Tier = 2, [int]$Priority = 50, [switch]$Ineligible, [string]$Category = 'Synthetic')
        $rec = [Recommendation]::new()
        $rec.Tag = $Tag; $rec.Category = $Category; $rec.Text = "$Tag synthetic card."; $rec.Savings = $Savings; $rec.ComplianceCost = $Compliance
        $rec.Tier = $Tier; $rec.Priority = $Priority; $rec.Confidence = 'Review'
        if ($Ineligible) { $rec.Metadata['RemediationIneligible'] = $true }
        $rec
    }

    # The three disabled-account cards the routing tests combine, taken from the real pipeline.
    function script:Get-HeAdvisory { param([string]$Upn = 'user@contoso.com') Invoke-HePipeline -Upn $Upn -Mailbox (New-HeMailbox -Upn $Upn -Holds @("-mbx$($script:heId)")) }
    function script:Get-HePriced { param([string]$Upn = 'priced@contoso.com') Invoke-HePipeline -Upn $Upn -Mailbox $null -ExoConnected $false }
    function script:New-HeRow {
        param($Base, [object[]]$Recs)
        Build-UserRow -Context $Base.Ctx -Recommendations ([Recommendation[]]$Recs) -PrimaryCategory (Get-PrimaryCategory -Results ([Recommendation[]]$Recs)) -SkuInventoryData $Base.Inventory
    }

    $script:heActions = Import-RemediationActions -Path (Join-Path $script:heRoot 'remediation\RemediationActions.json')
    $script:heConfig = Get-EngagementConfig -ScriptRoot $script:heRoot
    function script:Get-HePlan { param([object[]]$Rows) Build-RemediationPlan -UserRows $Rows -ActionData $script:heActions -Config $script:heConfig }
    function script:Get-HePackages { param($Plan) @(@($Plan.Phases | ForEach-Object { $_.Packages }) + @($Plan.ComplianceLane)) }
    function script:Get-HeMemberships {
        param($Plan, [string]$Upn)
        @(Get-HePackages -Plan $Plan | Where-Object { @($_.Users | Where-Object { $_.UPN -eq $Upn }).Count -gt 0 } | ForEach-Object { $_.Action })
    }
    # Rows as a CSV hands them to a post-processor: every cell a string.
    function script:ConvertTo-HeImported {
        param([object[]]$Rows)
        $path = Join-Path $TestDrive "rows-$([guid]::NewGuid().ToString('N')).csv"
        $Rows | Export-Csv -LiteralPath $path -NoTypeInformation -Encoding utf8BOM
        @(Import-Csv -LiteralPath $path -Encoding UTF8)
    }
}

Describe 'Mailbox hold evidence -- what Exchange Online returned' {

    It 'reads <Name> as <State>' -ForEach @(
        @{ Name = 'litigation hold';                        Litigation = $true;  Holds = @();                                                     State = 'Affirmative'; Kinds = 'LitigationHold' }
        @{ Name = 'an eDiscovery (UniH) identifier';        Litigation = $false; Holds = @('UniH01234567-89ab-cdef-0123-456789abcdef');          State = 'Affirmative'; Kinds = 'eDiscovery' }
        @{ Name = 'a retain policy (action 2)';             Litigation = $false; Holds = @('mbx0123456789abcdef0123456789abcdef:2');              State = 'Affirmative'; Kinds = 'Retention' }
        @{ Name = 'a retain-then-delete policy (action 3)'; Litigation = $false; Holds = @('mbx0123456789abcdef0123456789abcdef:3');              State = 'Affirmative'; Kinds = 'Retention' }
        @{ Name = 'an exclusion from one policy';           Litigation = $false; Holds = @('-mbx0123456789abcdef0123456789abcdef');              State = 'Exclusion';   Kinds = '' }
        @{ Name = 'delete-only or label publication';       Litigation = $false; Holds = @('mbx0123456789abcdef0123456789abcdef:1');              State = 'Ambiguous';   Kinds = '' }
        @{ Name = 'a Skype-conversations policy';           Litigation = $false; Holds = @('skp0123456789abcdef0123456789abcdef:2');              State = 'Ambiguous';   Kinds = '' }
        @{ Name = 'a group-location policy';                Litigation = $false; Holds = @('grp0123456789abcdef0123456789abcdef:3');              State = 'Ambiguous';   Kinds = '' }
        @{ Name = 'a policy with no action suffix';         Litigation = $false; Holds = @('mbx0123456789abcdef0123456789abcdef');                State = 'Ambiguous';   Kinds = '' }
        @{ Name = 'an unknown token';                       Litigation = $false; Holds = @('unknown');                                            State = 'Ambiguous';   Kinds = '' }
        @{ Name = 'a malformed UniH value';                 Litigation = $false; Holds = @('UniHold;01234567-89ab-cdef-0123-456789abcdef');      State = 'Ambiguous';   Kinds = '' }
        @{ Name = 'two policies, one of them retaining';    Litigation = $false; Holds = @('mbx0123456789abcdef0123456789abcdef:1', 'mbxfedcba9876543210fedcba9876543210:2'); State = 'Affirmative'; Kinds = 'Retention' }
        @{ Name = 'a hold beside an unrelated exclusion';   Litigation = $false; Holds = @('-mbxfedcba9876543210fedcba9876543210', 'UniH01234567-89ab-cdef-0123-456789abcdef'); State = 'Affirmative'; Kinds = 'eDiscovery' }
        @{ Name = 'an exclusion beside an unknown token';   Litigation = $false; Holds = @('-mbx0123456789abcdef0123456789abcdef', 'unknown');    State = 'Ambiguous';   Kinds = '' }
        @{ Name = 'every positive kind at once';            Litigation = $true;  Holds = @('mbx0123456789abcdef0123456789abcdef:2', 'UniH01234567-89ab-cdef-0123-456789abcdef'); State = 'Affirmative'; Kinds = 'LitigationHold,eDiscovery,Retention' }
        @{ Name = 'an empty list';                          Litigation = $false; Holds = @();                                                     State = 'None';        Kinds = '' }
        @{ Name = 'an empty value';                         Litigation = $false; Holds = $null;                                                   State = 'None';        Kinds = '' }
        @{ Name = 'a blank entry';                          Litigation = $false; Holds = @('  ');                                                 State = 'None';        Kinds = '' }
    ) {
        $mailbox = New-HeMailbox -Litigation $Litigation -Holds $Holds
        $evidence = & (Get-Module SkuInventory) { param($m) Get-LoaMailboxHoldEvidence -Mailbox $m } $mailbox
        $evidence.State | Should -BeExactly $State
        (@($evidence.Kinds) -join ',') | Should -BeExactly $Kinds
    }

    It 'does not read a mailbox without the <Missing> property as observed-empty' -ForEach @(
        @{ Missing = 'InPlaceHolds' }
        @{ Missing = 'LitigationHoldEnabled' }
    ) {
        $mailbox = New-HeMailbox -Without $Missing
        $evidence = & (Get-Module SkuInventory) { param($m) Get-LoaMailboxHoldEvidence -Mailbox $m } $mailbox
        $evidence.State | Should -BeExactly 'Ambiguous'
    }

    It 'still reads a literal litigation hold when the InPlaceHolds property is missing' {
        $mailbox = New-HeMailbox -Litigation $true -Without 'InPlaceHolds'
        $evidence = & (Get-Module SkuInventory) { param($m) Get-LoaMailboxHoldEvidence -Mailbox $m } $mailbox
        $evidence.State | Should -BeExactly 'Affirmative'
    }

    It 'the shipped sweep fills the conservative map and the evidence map together' {
        $sweep = Invoke-HeSweep -Mailboxes @(
            (New-HeMailbox -Upn 'none@contoso.com')
            (New-HeMailbox -Upn 'excluded@contoso.com' -Holds @("-mbx$($script:heId)"))
            (New-HeMailbox -Upn 'held@contoso.com' -Litigation $true)
        )
        $sweep.Completed | Should -BeTrue
        @($sweep.LkpLitigationHold.Keys | Sort-Object) | Should -Be @('excluded@contoso.com', 'held@contoso.com')
        $sweep.LkpMailboxHoldEvidence['excluded@contoso.com'].State | Should -BeExactly 'Exclusion'
        $sweep.LkpMailboxHoldEvidence['held@contoso.com'].State | Should -BeExactly 'Affirmative'
        $sweep.LkpMailboxHoldEvidence['none@contoso.com'].State | Should -BeExactly 'None'
    }

    It 'the inventory declares the evidence map and returns it' {
        $script:heModuleText | Should -Match '\$lkpMailboxHoldEvidence = @\{\}'
        $script:heModuleText | Should -Match 'LkpMailboxHoldEvidence\s*=\s*\$lkpMailboxHoldEvidence'
    }

    It 'a context built from an inventory without the evidence map carries no evidence' {
        $result = Invoke-HePipeline -Mailbox (New-HeMailbox -Litigation $true)
        $result.Inventory.Remove('LkpMailboxHoldEvidence')
        $lookups = @{
            ActiveUser = @{ 'user@contoso.com' = [PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com'; 'Is Deleted' = 'False' } }
            M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}
            EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{}
        }
        $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups $lookups -SkuInventoryData $result.Inventory -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
            -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} } -SkuData $script:heSkuData -Thresholds @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        $ctx.IsLitigationHold | Should -BeTrue
        $ctx.HoldEvidenceState | Should -BeExactly ''
    }
}

Describe 'A disabled account -- only retaining evidence supports the inactive-mailbox route' {

    It 'routes <Name> to a review at EUR 0 that claims nothing' -ForEach @(
        @{ Name = 'an exclusion-only marker';     Holds = @('-mbx0123456789abcdef0123456789abcdef') }
        @{ Name = 'a delete-only policy';         Holds = @('mbx0123456789abcdef0123456789abcdef:1') }
        @{ Name = 'a Skype-conversations policy'; Holds = @('skp0123456789abcdef0123456789abcdef:2') }
        @{ Name = 'an unknown token';             Holds = @('unknown') }
    ) {
        $result = Invoke-HePipeline -Mailbox (New-HeMailbox -Holds $Holds)
        $result.Ctx.IsLitigationHold | Should -BeTrue -Because 'the conservative guard stays'
        (Get-HeRec $result 'INACTIVE_HOLD') | Should -BeNullOrEmpty
        $card = @(Get-HeRec $result 'DISABLED_ACCOUNT_REVIEW')
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 2
        $card[0].Confidence | Should -BeExactly 'Review'
        $card[0].Priority | Should -Be 9999
        $card[0].Savings | Should -Be 0
        $card[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $card[0].Text | Should -Not -Match '(?i)delet|remov|reclaim|unlicens'
        $card[0].Text | Should -Not -Match '(?i)on litigation hold|Exchange Online was not|data is not available'
        $card[0].Text | Should -Not -Match "$([char]0x20AC)"
        @($result.Recs | Where-Object { $_.Savings -gt 0 }) | Should -BeNullOrEmpty
        $result.Row.'Estimated Annual Savings (EUR)' | Should -Be 0
        $result.Row.'Savings Breakdown' | Should -BeExactly ''
        $result.Row.'Assessment Tier' | Should -Be 2
        $result.Row.'Litigation Hold' | Should -BeTrue
        $result.Row.$script:heColumn | Should -BeExactly 'DISABLED_ACCOUNT_REVIEW'
    }

    It 'says what an exclusion marker means and what it leaves open' {
        $card = @(Get-HeRec (Get-HeAdvisory) 'DISABLED_ACCOUNT_REVIEW')[0]
        $card.Text | Should -Match 'only an exclusion from an organization-wide retention policy'
        $card.Text | Should -Match 'records owner'
    }

    It 'keeps the data the account still holds visible on the review card, with no instruction to act on it' {
        $result = Invoke-HePipeline -Mailbox (New-HeMailbox -Holds @('unknown')) -Overrides @{ ODStorageMB = 5000; ArchiveSizeMB = 1536; HasArchiveMailbox = $true }
        $card = @(Get-HeRec $result 'DISABLED_ACCOUNT_REVIEW')[0]
        $card.Text | Should -Match 'OneDrive holds 4\.9 GB; the mailbox''s hold information does not establish whether OneDrive is covered\.'
        $card.Text | Should -Match 'Archive: 1\.5 GB\.'
        $card.Text | Should -Not -Match '(?i)delet|remov|reclaim|unlicens|back up'
        @(Get-HeRec (Get-HeAdvisory) 'DISABLED_ACCOUNT_REVIEW')[0].Text | Should -Not -Match 'OneDrive|Archive:' -Because 'an account with no such data gets no such sentence'
    }

    It 'books the inactive-mailbox route on <Name> and names the kind' -ForEach @(
        @{ Name = 'a literal litigation hold'; Litigation = $true;  Holds = @();                                                          Says = 'due to litigation hold';           Never = 'eDiscovery hold|retention policy hold' }
        @{ Name = 'an eDiscovery hold';        Litigation = $false; Holds = @('UniH01234567-89ab-cdef-0123-456789abcdef');               Says = 'due to an eDiscovery hold';        Never = '(?i)due to litigation hold|Litigation Hold protects' }
        @{ Name = 'a retaining policy';        Litigation = $false; Holds = @('mbx0123456789abcdef0123456789abcdef:2');                   Says = 'due to a retention policy hold';   Never = '(?i)due to litigation hold|Litigation Hold protects' }
        @{ Name = 'a hold beside an exclusion'; Litigation = $false; Holds = @('-mbxfedcba9876543210fedcba9876543210', 'UniH01234567-89ab-cdef-0123-456789abcdef'); Says = 'due to an eDiscovery hold'; Never = '(?i)due to litigation hold' }
    ) {
        $result = Invoke-HePipeline -Mailbox (New-HeMailbox -Litigation $Litigation -Holds $Holds)
        $card = @(Get-HeRec $result 'INACTIVE_HOLD')
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 1
        $card[0].Savings | Should -Be $script:heE3
        $card[0].Confidence | Should -BeExactly 'High'
        $card[0].Text | Should -Match $Says
        $card[0].Text | Should -Not -Match $Never
        $card[0].Text | Should -Match 'records-owner approval'
        $result.Row.'Estimated Annual Savings (EUR)' | Should -Be $script:heE3
        $result.Row.$script:heColumn | Should -BeExactly ''
    }

    It 'says that a hold other than litigation hold may cover only part of the mailbox' {
        $result = Invoke-HePipeline -Mailbox (New-HeMailbox -Holds @($script:heUniH))
        @(Get-HeRec $result 'INACTIVE_HOLD')[0].Text | Should -Match 'may preserve only part of the mailbox'
        $literal = Invoke-HePipeline -Mailbox (New-HeMailbox -Litigation $true)
        @(Get-HeRec $literal 'INACTIVE_HOLD')[0].Text | Should -Not -Match 'may preserve only part'
    }

    It 'keeps the ordinary disabled-account card on <Name>' -ForEach @(
        @{ Name = 'an observed empty list'; Holds = @() }
        @{ Name = 'an empty value';         Holds = $null }
    ) {
        $result = Invoke-HePipeline -Mailbox (New-HeMailbox -Holds $Holds)
        $result.Ctx.IsLitigationHold | Should -BeFalse
        $card = @(Get-HeRec $result 'DISABLED_ACCOUNT')
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be $script:heE3
        $result.Row.$script:heColumn | Should -BeExactly ''
    }

    It 'leaves an unread mailbox on the priced, explicitly unverified card' {
        $result = Get-HePriced
        $card = @(Get-HeRec $result 'DISABLED_ACCOUNT_REVIEW')
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 1
        $card[0].Savings | Should -Be $script:heE3
        $card[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        $card[0].Text | Should -Match 'hold status could not be checked'
        $result.Row.$script:heColumn | Should -BeExactly ''
    }

    It 'treats a held context with no evidence at all as unresolved' {
        $result = Invoke-HePipeline -Mailbox (New-HeMailbox -Litigation $true) -Overrides @{ HoldEvidenceState = ''; HoldEvidenceKinds = [string[]]@() }
        (Get-HeRec $result 'INACTIVE_HOLD') | Should -BeNullOrEmpty
        @(Get-HeRec $result 'DISABLED_ACCOUNT_REVIEW')[0].Savings | Should -Be 0
    }

    It 'books nothing and claims no licence for a Dynamics holder with <Name>' -ForEach @(
        @{ Name = 'an exclusion-only marker'; Holds = @('-mbx0123456789abcdef0123456789abcdef') }
        @{ Name = 'an ambiguous marker';      Holds = @('unknown') }
    ) {
        $result = Invoke-HePipeline -Skus 'SPE_E3; DYN365_ENTERPRISE_SALES' -Mailbox (New-HeMailbox -Holds $Holds)
        $card = @(Get-HeRec $result 'DISABLED_ACCOUNT_REVIEW')[0]
        $card.Savings | Should -Be 0
        $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $card.Metadata.ContainsKey('ClaimsUnassessedCost') | Should -BeFalse
        $result.Row.'Estimated Annual Savings (EUR)' | Should -Be 0
        $result.Row.'Savings Breakdown' | Should -BeExactly ''
        $result.Row.'Unassessed Licence Claimed (EUR)' | Should -Be 0
        $result.Row.'Unassessed Licence Cost (EUR)' | Should -Be $script:heDyn -Because 'the licence stays in spend'
        $result.Row.'Annual License Cost (EUR)' | Should -Be $script:heE3
    }

    It 'keeps the whole-account claim of the priced unverified card on the same stack' {
        $result = Invoke-HePipeline -Skus 'SPE_E3; DYN365_ENTERPRISE_SALES' -Mailbox $null -ExoConnected $false
        $card = @(Get-HeRec $result 'DISABLED_ACCOUNT_REVIEW')[0]
        $card.Savings | Should -Be ($script:heE3 + $script:heDyn)
        @($card.Metadata['FlaggedSkus']) | Should -Be @('SPE_E3', 'DYN365_ENTERPRISE_SALES')
    }

    It 'lets an earlier money card own the row beside the advisory' {
        $advisory = Get-HeAdvisory
        $card = @(Get-HeRec $advisory 'DISABLED_ACCOUNT_REVIEW')[0]
        $earner = New-HeRec -Tag 'INACTIVE_ADDON' -Savings 100 -Priority 40 -Category 'Shelfware'
        $row = New-HeRow -Base $advisory -Recs @($card, $earner)
        $control = New-HeRow -Base $advisory -Recs @($earner)
        foreach ($column in 'Assessment Category', 'Assessment Tier', 'Savings Breakdown', 'Estimated Annual Savings (EUR)') {
            $row.$column | Should -Be $control.$column -Because $column
        }
        $row.'Estimated Annual Savings (EUR)' | Should -Be 100
    }
}

Describe 'Downstream readers keep the conservative guard and stop asserting preservation' {

    It 'keeps Exchange Online Plan 2 on <Name> (no downgrade)' -ForEach @(
        @{ Name = 'an exclusion-only marker'; Holds = @('-mbx0123456789abcdef0123456789abcdef'); Litigation = $false }
        @{ Name = 'a literal litigation hold'; Holds = @(); Litigation = $true }
    ) {
        $result = Invoke-HePipeline -Skus 'EXCHANGEENTERPRISE' -Enabled $true -Mailbox (New-HeMailbox -Holds $Holds -Litigation $Litigation) -Overrides (Get-HeExoOverrides)
        @($result.Recs | Where-Object { $_.Tag -like 'EXO_*' -and $_.Savings -gt 0 }) | Should -BeNullOrEmpty
        @($result.Recs | Where-Object { $_.Tag -eq 'EXO_RIGHTSIZE' }) | Should -BeNullOrEmpty
    }

    It '(control) proposes the Plan 2 to Plan 1 change without any marker' {
        $result = Invoke-HePipeline -Skus 'EXCHANGEENTERPRISE' -Enabled $true -Mailbox (New-HeMailbox) -Overrides (Get-HeExoOverrides)
        $card = @($result.Recs | Where-Object { $_.Tag -eq 'EXO_RIGHTSIZE' })
        $card.Count | Should -Be 1
        $card[0].Savings | Should -BeGreaterThan 0
    }

    It 'keeps a <Where> shared mailbox with <Name> licensed at EUR 0' -ForEach @(
        @{ Where = 'disabled'; Enabled = $false; Name = 'a literal litigation hold'; Litigation = $true;  Holds = @();          Confidence = 'High';   Says = 'is on litigation hold' }
        @{ Where = 'enabled';  Enabled = $true;  Name = 'a literal litigation hold'; Litigation = $true;  Holds = @();          Confidence = 'High';   Says = 'is on litigation hold' }
        @{ Where = 'disabled'; Enabled = $false; Name = 'an eDiscovery hold';        Litigation = $false; Holds = @('UniH01234567-89ab-cdef-0123-456789abcdef'); Confidence = 'High'; Says = 'is on an eDiscovery hold' }
        @{ Where = 'disabled'; Enabled = $false; Name = 'an exclusion-only marker';  Litigation = $false; Holds = @('-mbx0123456789abcdef0123456789abcdef');     Confidence = 'Review'; Says = 'does not establish what is preserved' }
        @{ Where = 'enabled';  Enabled = $true;  Name = 'an exclusion-only marker';  Litigation = $false; Holds = @('-mbx0123456789abcdef0123456789abcdef');     Confidence = 'Review'; Says = 'does not establish what is preserved' }
    ) {
        $result = Invoke-HePipeline -Enabled $Enabled -Mailbox (New-HeMailbox -Type 'SharedMailbox' -Litigation $Litigation -Holds $Holds) -Overrides @{ MailboxSizeMB = 1000 }
        $card = @(Get-HeRec $result 'SHARED_MAILBOX_HOLD')
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 0
        $card[0].Confidence | Should -BeExactly $Confidence
        $card[0].Text | Should -Match $Says
        if ($Confidence -eq 'Review') { $card[0].Text | Should -Not -Match '(?i)on litigation hold' }
        $result.Row.'Estimated Annual Savings (EUR)' | Should -Be 0
    }

    It 'the shared hold disclosure on <Name>' -ForEach @(
        @{ Name = 'a literal litigation hold'; State = 'Affirmative'; Kinds = @('LitigationHold'); Says = 'this mailbox is on litigation hold';        Never = 'not established' }
        @{ Name = 'an eDiscovery hold';        State = 'Affirmative'; Kinds = @('eDiscovery');     Says = 'this mailbox is on an eDiscovery hold';     Never = 'on litigation hold' }
        @{ Name = 'a retaining policy';        State = 'Affirmative'; Kinds = @('Retention');      Says = 'this mailbox is on a retention policy hold'; Never = 'on litigation hold' }
        @{ Name = 'an unresolved marker';      State = 'Ambiguous';   Kinds = @();                 Says = 'does not establish what is preserved';       Never = 'on litigation hold|Inactive Mailbox' }
    ) {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'user@contoso.com'; $ctx.MailboxType = 'UserMailbox'; $ctx.IsLitigationHold = $true
        $ctx.HoldEvidenceState = $State; $ctx.HoldEvidenceKinds = [string[]]$Kinds
        $disclosure = Get-HoldDisclosure -Ctx $ctx -Tenant @{ ExoConnected = $true; ExoDataPopulated = $true }
        $disclosure.Suffix | Should -Match $Says
        $disclosure.Suffix | Should -Not -Match $Never
        $disclosure.Suffix | Should -Match '^ CAUTION: '
        $disclosure.Demote | Should -BeTrue
        $disclosure.Confirmed | Should -BeTrue -Because 'a marker was read from the mailbox, so a removal still waits on it (no money moves)'
    }

    It 'the unlicensed-mailbox card does not call an unresolved marker a litigation hold' {
        $result = Invoke-HePipeline -Skus '[UNLICENSED]' -Enabled $true -Mailbox (New-HeMailbox -Holds @("-mbx$($script:heId)")) -Overrides @{ MailboxSizeMB = 1000; ODStorageMB = 500 }
        $card = @(Get-HeRec $result 'INACTIVE_MAILBOX_FREE')
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 0
        $card[0].Text | Should -Match 'does not establish what is preserved'
        $card[0].Text | Should -Not -Match '(?i)Litigation Hold|delet\w+ the user account'
        @(Get-HeRec $result 'UNLICENSED_OD_DATA')[0].Text | Should -Not -Match '(?i)Litigation Hold'
    }

    It '(control) the unlicensed-mailbox card keeps its wording on a literal litigation hold' {
        $result = Invoke-HePipeline -Skus '[UNLICENSED]' -Enabled $true -Mailbox (New-HeMailbox -Litigation $true) -Overrides @{ MailboxSizeMB = 1000; ODStorageMB = 500 }
        @(Get-HeRec $result 'INACTIVE_MAILBOX_FREE')[0].Text | Should -Match 'with an active Litigation Hold'
        @(Get-HeRec $result 'UNLICENSED_OD_DATA')[0].Text | Should -Match 'Litigation Hold protects the mailbox but not OneDrive'
    }
}

Describe 'The routing marker column' {

    BeforeAll { $script:heBase = Get-HeAdvisory }

    It 'is present and blank on a row with no cards' {
        $row = New-HeRow -Base $script:heBase -Recs @()
        $row.PSObject.Properties[$script:heColumn] | Should -Not -BeNullOrEmpty
        $row.$script:heColumn | Should -BeOfType [string]
        $row.$script:heColumn | Should -BeExactly ''
    }

    It '<Name>' -ForEach @(
        @{ Name = 'names an advisory that stands alone';                  Cards = @(@{ Tag = 'A_TAG'; Ineligible = $true });                                                 Expected = 'A_TAG' }
        @{ Name = 'omits a tag a priced variant shares';                  Cards = @(@{ Tag = 'A_TAG'; Ineligible = $true }, @{ Tag = 'A_TAG'; Savings = 10 });               Expected = '' }
        @{ Name = 'omits a tag an unmarked zero card shares';             Cards = @(@{ Tag = 'A_TAG'; Ineligible = $true }, @{ Tag = 'A_TAG' });                             Expected = '' }
        @{ Name = 'omits a marked card that books money';                 Cards = @(@{ Tag = 'A_TAG'; Ineligible = $true; Savings = 10 });                                   Expected = '' }
        @{ Name = 'omits a marked card that books compliance cost';       Cards = @(@{ Tag = 'A_TAG'; Ineligible = $true; Compliance = 10 });                                Expected = '' }
        @{ Name = 'leaves an unmarked zero card out';                     Cards = @(@{ Tag = 'A_TAG' });                                                                     Expected = '' }
        @{ Name = 'joins two marked tags once each';                      Cards = @(@{ Tag = 'A_TAG'; Ineligible = $true }, @{ Tag = 'B_TAG'; Savings = 5 }, @{ Tag = 'C_TAG'; Ineligible = $true }, @{ Tag = 'A_TAG'; Ineligible = $true }); Expected = 'A_TAG; C_TAG' }
    ) {
        $recs = @($Cards | ForEach-Object { $card = $_; New-HeRec @card })
        (New-HeRow -Base $script:heBase -Recs $recs).$script:heColumn | Should -BeExactly $Expected
    }
}

Describe 'Remediation routing on imported rows' {

    BeforeAll {
        $script:heAdv = Get-HeAdvisory -Upn 'advisory@contoso.com'
        $script:heAdvCard = @(Get-HeRec $script:heAdv 'DISABLED_ACCOUNT_REVIEW')[0]
        $script:hePricedResult = Get-HePriced -Upn 'priced@contoso.com'
    }

    It 'gives the advisory alone no package, and keeps the priced earner of the same tag in its package' {
        $rows = ConvertTo-HeImported -Rows @($script:heAdv.Row, $script:hePricedResult.Row)
        $plan = Get-HePlan -Rows $rows
        (Get-HeMemberships -Plan $plan -Upn 'advisory@contoso.com') | Should -BeNullOrEmpty
        (Get-HeMemberships -Plan $plan -Upn 'priced@contoso.com') | Should -Be @('Reclaim held disabled accounts')
        $plan.Totals.SavingsEUR | Should -Be $script:heE3
        $plan.Totals.UserCount | Should -Be 1
    }

    It 'builds no package at all from the advisory alone' {
        $plan = Get-HePlan -Rows (ConvertTo-HeImported -Rows @($script:heAdv.Row))
        @(Get-HePackages -Plan $plan) | Should -BeNullOrEmpty
        @($plan.Unplanned) | Should -BeNullOrEmpty
        $plan.Totals.UserCount | Should -Be 0
    }

    It 'files a mapped independent earner under its own action only' {
        $row = New-HeRow -Base $script:heAdv -Recs @($script:heAdvCard, (New-HeRec -Tag 'INACTIVE_ADDON' -Savings 100 -Priority 40))
        $plan = Get-HePlan -Rows (ConvertTo-HeImported -Rows @($row))
        (Get-HeMemberships -Plan $plan -Upn 'advisory@contoso.com') | Should -Be @($script:heActions.Actions['INACTIVE_ADDON'].Action)
        $plan.Totals.SavingsEUR | Should -Be 100
    }

    It 'keeps an unmapped earner''s euros in Unplanned under its own tag, with no action for the advisory' {
        $row = New-HeRow -Base $script:heAdv -Recs @($script:heAdvCard, (New-HeRec -Tag 'SYNTH_UNMAPPED' -Savings 50 -Priority 40))
        ($row.'All Tags' -split '; ')[0] | Should -BeExactly 'DISABLED_ACCOUNT_REVIEW' -Because 'non-vacuity: the advisory leads the tag order'
        $plan = Get-HePlan -Rows (ConvertTo-HeImported -Rows @($row))
        @(Get-HePackages -Plan $plan) | Should -BeNullOrEmpty
        @($plan.Unplanned).Count | Should -Be 1
        $plan.Unplanned[0].Tag | Should -BeExactly 'SYNTH_UNMAPPED'
        $plan.Unplanned[0].SavingsEUR | Should -Be 50
        $plan.Totals.SavingsEUR + (@($plan.Unplanned) | Measure-Object -Property SavingsEUR -Sum).Sum | Should -Be $row.'Estimated Annual Savings (EUR)'
    }

    It 'does not label the unmapped euros with the leading advisory when the file carries no savings breakdown' {
        $row = New-HeRow -Base $script:heAdv -Recs @($script:heAdvCard, (New-HeRec -Tag 'SYNTH_UNMAPPED' -Savings 50 -Priority 40))
        $rows = ConvertTo-HeImported -Rows @($row | Select-Object -Property * -ExcludeProperty 'Savings Breakdown')
        $rows[0].PSObject.Properties['Savings Breakdown'] | Should -BeNullOrEmpty -Because 'non-vacuity: nothing says which tag earned'
        $plan = Get-HePlan -Rows $rows
        @($plan.Unplanned).Count | Should -Be 1
        $plan.Unplanned[0].Tag | Should -BeExactly 'SYNTH_UNMAPPED'
        $plan.Unplanned[0].SavingsEUR | Should -Be 50
    }

    It 'labels an unmapped compliance cost with the eligible tag, not the advisory that leads' {
        $row = New-HeRow -Base $script:heAdv -Recs @($script:heAdvCard, (New-HeRec -Tag 'SYNTH_COMPLIANCE' -Compliance 20 -Tier 3 -Priority 40))
        $plan = Get-HePlan -Rows (ConvertTo-HeImported -Rows @($row))
        @($plan.Unplanned).Count | Should -Be 1
        $plan.Unplanned[0].Tag | Should -BeExactly 'SYNTH_COMPLIANCE'
        $plan.Unplanned[0].ComplianceCostEUR | Should -Be 20
    }

    It 'builds no compliance package from a marked compliance-lane advisory' {
        $script:heActions.Actions['COMPLIANCE_GAP'].Lane | Should -Be 'Compliance' -Because 'non-vacuity: the tag routes to the compliance lane'
        $row = New-HeRow -Base $script:heAdv -Recs @($script:heAdvCard, (New-HeRec -Tag 'COMPLIANCE_GAP' -Ineligible -Tier 3 -Priority 9999))
        $row.$script:heColumn | Should -BeExactly 'DISABLED_ACCOUNT_REVIEW; COMPLIANCE_GAP'
        @(Get-HePackages -Plan (Get-HePlan -Rows (ConvertTo-HeImported -Rows @($row)))) | Should -BeNullOrEmpty
    }

    It 'prefers the unmapped tag the breakdown says earned over an earlier eligible tag that booked nothing' {
        $row = New-HeRow -Base $script:heAdv -Recs @($script:heAdvCard, (New-HeRec -Tag 'SYNTH_NOTE' -Priority 30), (New-HeRec -Tag 'SYNTH_UNMAPPED' -Savings 50 -Priority 40))
        $plan = Get-HePlan -Rows (ConvertTo-HeImported -Rows @($row))
        $plan.Unplanned[0].Tag | Should -BeExactly 'SYNTH_UNMAPPED'
    }

    It 'keeps the package when the same row also carries the priced variant of the tag' {
        $priced = @(Get-HeRec $script:hePricedResult 'DISABLED_ACCOUNT_REVIEW')[0]
        $row = New-HeRow -Base $script:hePricedResult -Recs @($script:heAdvCard, $priced)
        $row.$script:heColumn | Should -BeExactly ''
        $plan = Get-HePlan -Rows (ConvertTo-HeImported -Rows @($row))
        (Get-HeMemberships -Plan $plan -Upn 'priced@contoso.com') | Should -Be @('Reclaim held disabled accounts')
        $plan.Totals.SavingsEUR | Should -Be $script:heE3
    }

    It 'reads the cell <Cell> as <Reading>' -ForEach @(
        @{ Cell = ' disabled_account_review ; ;';           Reading = 'an exclusion (case, spaces, empty entries)'; Packaged = $false }
        @{ Cell = 'OTHER_TAG;DISABLED_ACCOUNT_REVIEW';      Reading = 'an exclusion in a list';                     Packaged = $false }
        @{ Cell = 'DISABLED_ACCOUNT';                       Reading = 'a different, similarly named tag';           Packaged = $true }
        @{ Cell = 'DISABLED_ACCOUNT_REVIEW_OLD';            Reading = 'a longer, different tag';                    Packaged = $true }
        @{ Cell = 'True';                                   Reading = 'a tag name, never a Boolean';                Packaged = $true }
        @{ Cell = '';                                       Reading = 'no exclusion';                               Packaged = $true }
    ) {
        $rows = ConvertTo-HeImported -Rows @($script:heAdv.Row)
        $rows[0].$script:heColumn = $Cell
        $plan = Get-HePlan -Rows $rows
        ((Get-HeMemberships -Plan $plan -Upn 'advisory@contoso.com') -contains 'Reclaim held disabled accounts') | Should -Be $Packaged
    }

    It 'keeps the historical routing for a file without the column' {
        $rows = ConvertTo-HeImported -Rows @($script:heAdv.Row | Select-Object -Property * -ExcludeProperty $script:heColumn)
        $rows[0].PSObject.Properties[$script:heColumn] | Should -BeNullOrEmpty
        $plan = Get-HePlan -Rows $rows
        (Get-HeMemberships -Plan $plan -Upn 'advisory@contoso.com') | Should -Be @('Reclaim held disabled accounts')
    }
}

Describe 'The CSV boundary and both remediation post-processors -- <Profile> output' -ForEach @(
    @{ Profile = 'Standard' }
    @{ Profile = 'Secure' }
) {
    BeforeAll {
        $script:heSavedProfile = $env:LOA_OUTPUT_PROFILE
        $env:LOA_OUTPUT_PROFILE = $Profile
        try {
            $advisory = Get-HeAdvisory -Upn 'advisory@contoso.com'
            $priced = Get-HePriced -Upn 'priced@contoso.com'
            $unmapped = Get-HeAdvisory -Upn 'unmapped@contoso.com'
            $unmappedRow = New-HeRow -Base $unmapped -Recs @(
                (@(Get-HeRec $unmapped 'DISABLED_ACCOUNT_REVIEW')[0]),
                (New-HeRec -Tag 'SYNTH_UNMAPPED' -Savings 50 -Priority 40))
            $multi = Get-HeAdvisory -Upn 'multi@contoso.com'
            $multiRow = New-HeRow -Base $multi -Recs @(
                (@(Get-HeRec $multi 'DISABLED_ACCOUNT_REVIEW')[0]),
                (New-HeRec -Tag 'DISABLED_ACCOUNT_REVIEW_OLD' -Priority 30),
                (New-HeRec -Tag 'SYNTH_ADVISORY' -Ineligible -Priority 9999),
                (New-HeRec -Tag 'INACTIVE_ADDON' -Savings 100 -Priority 40))
            $blank = Get-HePriced -Upn 'blank@contoso.com'
            # The first row has a blank cell: the header comes from row zero.
            $rows = @($blank.Row, $advisory.Row, $priced.Row, $unmappedRow, $multiRow)
            $script:heExpectedSavings = (ConvertTo-StableDecimal (($rows | Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum))

            $script:heFolder = Join-Path $TestDrive "run-$Profile"
            New-Item -ItemType Directory -Path $script:heFolder -Force | Out-Null
            $script:heCsv = Export-LicenseOptimizationCsv -Rows $rows -OutputFolder $script:heFolder -Timestamp '20261127_000000' 6> $null
            $sku = [PSCustomObject]@{ 'SkuPartNumber' = 'SPE_E3'; 'Friendly Name' = 'Microsoft 365 E3'; 'Available' = 0; 'Consumed' = 5; 'Monthly Unit Price (EUR)' = '39.67'; 'CapabilityStatus' = 'Enabled' }
            $sku | Export-Csv -LiteralPath (Join-Path $script:heFolder 'M365_SkuInventory_20261127_000000.csv') -NoTypeInformation -Encoding utf8BOM
            $script:heImported = @(Import-Csv -LiteralPath $script:heCsv -Encoding UTF8)

            foreach ($script in 'M365-RemediationPlan.ps1', 'M365-RemediationDoc.ps1') {
                $arguments = @('-NoProfile', '-NonInteractive', '-File', (Join-Path $script:heRoot "postprocess\$script"), '-OutputFolder', $script:heFolder, '-ReportCsv', $script:heCsv)
                if ($script -eq 'M365-RemediationDoc.ps1') { $arguments += @('-CustomerName', 'Contoso', '-PayloadOnly') }
                $output = & pwsh @arguments *>&1
                if ($LASTEXITCODE -ne 0) { throw "$script exited $LASTEXITCODE : $($output -join ' ')" }
            }
            $script:heHtml = Get-Content -LiteralPath (Join-Path $script:heFolder 'M365_RemediationPlan_20261127_000000.html') -Raw -Encoding UTF8
            $script:hePayload = Get-Content -LiteralPath (Join-Path $script:heFolder 'M365_RemediationProposal_20261127_000000.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        } finally { $env:LOA_OUTPUT_PROFILE = $script:heSavedProfile }
    }

    It 'writes the column last in the header, with the exact cells' {
        $names = @($script:heImported[0].PSObject.Properties.Name)
        $names[-5] | Should -BeExactly $script:heColumn
        $names[-4] | Should -BeExactly 'Mailbox Hold Evidence'
        $names[-3] | Should -BeExactly 'Telephone Activity Evidence'
        $names[-2] | Should -BeExactly 'Copilot Plan Evidence'
        $names[-1] | Should -BeExactly 'Azure Virtual Desktop Evidence'
        $cells = @{}; foreach ($row in $script:heImported) { $cells[$row.'User Principal Name'] = $row.$script:heColumn }
        $cells['blank@contoso.com'] | Should -BeExactly ''
        $cells['advisory@contoso.com'] | Should -BeExactly 'DISABLED_ACCOUNT_REVIEW'
        $cells['priced@contoso.com'] | Should -BeExactly ''
        $cells['unmapped@contoso.com'] | Should -BeExactly 'DISABLED_ACCOUNT_REVIEW'
        $cells['multi@contoso.com'] | Should -BeExactly 'DISABLED_ACCOUNT_REVIEW; SYNTH_ADVISORY'
    }

    It 'the plan built from the imported rows files each account where its money is' {
        $plan = Get-HePlan -Rows $script:heImported
        (Get-HeMemberships -Plan $plan -Upn 'advisory@contoso.com') | Should -BeNullOrEmpty
        (Get-HeMemberships -Plan $plan -Upn 'unmapped@contoso.com') | Should -BeNullOrEmpty
        (Get-HeMemberships -Plan $plan -Upn 'multi@contoso.com') | Should -Be @($script:heActions.Actions['INACTIVE_ADDON'].Action)
        (Get-HeMemberships -Plan $plan -Upn 'priced@contoso.com') | Should -Be @('Reclaim held disabled accounts')
        $plan.Totals.SavingsEUR + (@($plan.Unplanned) | Measure-Object -Property SavingsEUR -Sum).Sum | Should -Be $script:heExpectedSavings
    }

    It 'the rendered HTML plan lists the earners and not the advisory-only account' {
        $script:heHtml | Should -Match 'Reclaim held disabled accounts'
        $script:heHtml | Should -Match 'priced@contoso\.com'
        $script:heHtml | Should -Match 'multi@contoso\.com'
        $script:heHtml | Should -Not -Match 'advisory@contoso\.com'
    }

    It 'the Word payload carries the same packages, counts and euros' {
        $packages = @($script:hePayload.plan.Phases | ForEach-Object { $_.Packages })
        $held = @($packages | Where-Object { $_.Action -eq 'Reclaim held disabled accounts' })
        $held.Count | Should -Be 1
        $held[0].UserCount | Should -Be 2 -Because 'blank@ and priced@ carry the priced card; neither advisory account joins'
        (ConvertTo-StableDecimal $held[0].SavingsEUR) | Should -Be (2 * $script:heE3)
        $unplanned = @($script:hePayload.plan.Unplanned)
        $unplanned.Count | Should -Be 1
        $unplanned[0].Tag | Should -BeExactly 'SYNTH_UNMAPPED'
        (ConvertTo-StableDecimal $unplanned[0].SavingsEUR) | Should -Be 50
        (ConvertTo-StableDecimal $script:hePayload.plan.Totals.SavingsEUR) + (ConvertTo-StableDecimal $unplanned[0].SavingsEUR) | Should -Be $script:heExpectedSavings
    }
}

Describe 'The executive summary does not count an unresolved hold as removable' {

    BeforeAll {
        $advisory = Get-HeAdvisory -Upn 'advisory@contoso.com'
        $priced = Get-HePriced -Upn 'priced@contoso.com'
        $held = Invoke-HePipeline -Upn 'held@contoso.com' -Mailbox (New-HeMailbox -Upn 'held@contoso.com' -Litigation $true)
        function script:Get-HeSummary {
            param([object[]]$Rows, $Inventory)
            $folder = Join-Path $TestDrive "summary-$([guid]::NewGuid().ToString('N'))"
            New-Item -ItemType Directory -Path $folder -Force | Out-Null
            $original = [System.Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('en-US')
                $summary = Build-ExecutiveSummary -UserRows $Rows -SkuInventoryData $Inventory -SubscribedSkus @()
                $text = Export-OptimizationSummaryText -UserRows $Rows -SummaryRows $summary -SubscribedSkus @() -OutputFolder $folder -Timestamp '20261127_000000' -SkuInventoryData $Inventory 6> $null
            } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $original }
            @{ Summary = $summary; Text = (Get-Content -LiteralPath $text -Raw -Encoding UTF8) }
        }
        $script:heMixed = Get-HeSummary -Rows @($advisory.Row, $priced.Row, $held.Row) -Inventory $advisory.Inventory
        $script:heOnly = Get-HeSummary -Rows @($advisory.Row) -Inventory $advisory.Inventory
        $script:heWithout = Get-HeSummary -Rows @($priced.Row) -Inventory $priced.Inventory
    }

    It 'counts the advisory apart from the paid, removable accounts' {
        $script:heMixed.Text | Should -Match 'Disabled accounts \(paid SKU\) : 2 '
        $script:heMixed.Text | Should -Match 'Disabled accounts \(hold review\) : 1 '
        $script:heMixed.Text | Should -Match '\(2 paid, 0 free-SKU-only, 1 in hold review\)'
    }

    It 'with the advisory alone, names no removable account, no euro and no active hold to delete' {
        $script:heOnly.Text | Should -Match 'Disabled accounts \(paid SKU\) : 0 '
        $script:heOnly.Text | Should -Match 'Litigation Hold \(active\)\s+: 0 '
        $total = @($script:heOnly.Summary | Where-Object { $_.Category -eq 'Disabled Accounts (sign-in blocked)' })
        @($total | Where-Object { (ConvertTo-StableDecimal $_.'Annual Amount (EUR)') -ne 0 }) | Should -BeNullOrEmpty
    }

    It 'leaves the lines as they were when no account is in hold review' {
        $script:heWithout.Text | Should -Not -Match 'hold review'
        $script:heWithout.Text | Should -Match '\(1 paid, 0 free-SKU-only\)'
    }

    It 'leaves a review account off the unresolved-marker line, which would count it twice' {
        $script:heOnly.Text | Should -Not -Match 'Hold marker unresolved'
    }
}

Describe 'The executive summary counts as a hold only what retains content' {

    BeforeAll {
        $retainNothing = @("-mbx$($script:heId)")
        $eDiscovery = @('UniH01234567-89ab-cdef-0123-456789abcdef')
        function script:Get-HeMarked {
            param([string]$Upn, [string]$Skus, [bool]$Litigation = $false, [object]$Holds = @())
            Invoke-HePipeline -Upn $Upn -Skus $Skus -Enabled $true -Mailbox (New-HeMailbox -Upn $Upn -Litigation $Litigation -Holds $Holds) -Overrides @{ MailboxSizeMB = 1000 }
        }
        $litUnlicensed = Get-HeMarked -Upn 'lit-unlicensed@contoso.com' -Skus '[UNLICENSED]' -Litigation $true
        $exclUnlicensed = Get-HeMarked -Upn 'excl-unlicensed@contoso.com' -Skus '[UNLICENSED]' -Holds $retainNothing
        $exclLicensed = Get-HeMarked -Upn 'excl-licensed@contoso.com' -Skus 'SPE_E3' -Holds $retainNothing
        $discoveryLicensed = Get-HeMarked -Upn 'discovery@contoso.com' -Skus 'SPE_E3' -Holds $eDiscovery
        $discoveryUnlicensed = Get-HeMarked -Upn 'discovery-unlicensed@contoso.com' -Skus '[UNLICENSED]' -Holds $eDiscovery

        function script:Join-HeInventory {
            param([object[]]$Results)
            $inventory = @{}
            foreach ($key in $Results[0].Inventory.Keys) { $inventory[$key] = $Results[0].Inventory[$key] }
            $evidence = @{}
            foreach ($result in $Results) {
                foreach ($upn in $result.Inventory.LkpMailboxHoldEvidence.Keys) { $evidence[$upn] = $result.Inventory.LkpMailboxHoldEvidence[$upn] }
            }
            $inventory.LkpMailboxHoldEvidence = $evidence
            $inventory
        }
        $mixed = @($litUnlicensed, $exclUnlicensed, $exclLicensed, $discoveryLicensed)
        $script:heMarkerCells = @($mixed | ForEach-Object { $_.Row.'Litigation Hold' })
        $script:heCounts = Get-HeSummary -Rows @($mixed.Row) -Inventory (Join-HeInventory $mixed)
        $literalOnly = @($litUnlicensed)
        $script:heLiteral = Get-HeSummary -Rows @($literalOnly.Row) -Inventory (Join-HeInventory $literalOnly)
        $partial = @($discoveryUnlicensed)
        $script:hePartial = Get-HeSummary -Rows @($partial.Row) -Inventory (Join-HeInventory $partial)
        $withoutMap = Join-HeInventory $mixed
        $withoutMap.Remove('LkpMailboxHoldEvidence')
        $script:heNoMap = Get-HeSummary -Rows @($mixed.Row) -Inventory $withoutMap
    }

    It 'counts the marked rows that retain nothing on their own line' {
        # All four rows carry the marker cell, so only the evidence separates them.
        @($script:heMarkerCells).Count | Should -Be 4
        @($script:heMarkerCells | Where-Object { $_ -ne $true }).Count | Should -Be 0
        $script:heCounts.Text | Should -Match 'Hold marker unresolved\s+: 2 <- the hold information does not establish what is preserved; confirm with the records owner'
    }

    It 'counts the retaining holds as active and says how many are not litigation hold' {
        $script:heCounts.Text | Should -Match 'Litigation Hold \(active\)\s+: 2 <- review whether the account can be deleted to trigger free Inactive Mailbox conversion \(1 on an eDiscovery or retention hold, which may preserve only part of the mailbox\)'
    }

    It 'counts as a free inactive mailbox only an unlicensed account whose hold retains content' {
        $script:heCounts.Text | Should -Match 'Inactive mailboxes \(free\)\s+: 1 <- unlicensed \+ litigation hold = free archival for eDiscovery'
    }

    It 'words a partial hold on an unlicensed account as covering the held content' {
        $script:hePartial.Text | Should -Match 'Inactive mailboxes \(free\)\s+: 1 <- unlicensed \+ a hold = free archival of the content the hold covers'
        $script:hePartial.Text | Should -Match 'Litigation Hold \(active\)\s+: 1 '
    }

    It 'keeps both lines word for word for literal litigation hold alone' {
        $script:heLiteral.Text | Should -Match '(?m)Litigation Hold \(active\)\s+: 1 <- review whether the account can be deleted to trigger free Inactive Mailbox conversion\r?$'
        $script:heLiteral.Text | Should -Match '(?m)Inactive mailboxes \(free\)\s+: 1 <- unlicensed \+ litigation hold = free archival for eDiscovery\r?$'
        $script:heLiteral.Text | Should -Not -Match 'Hold marker unresolved'
    }

    It 'asserts no hold when the run carries no evidence for the marked mailboxes' {
        $script:heNoMap.Text | Should -Match 'Litigation Hold \(active\)\s+: 0 '
        $script:heNoMap.Text | Should -Match 'Inactive mailboxes \(free\)\s+: 0 '
        $script:heNoMap.Text | Should -Match 'Hold marker unresolved\s+: 4 '
    }
}
