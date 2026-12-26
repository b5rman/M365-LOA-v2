using module ..\modules\Classes.psm1

# The right-sizing view beside the cards (register items 8 and 9). The view reads the exported row, so it can name a plan a card
# held or never proposed, and count more as captured by the plan than the card booked. Three rules are pinned here:
#   * Microsoft 365 F1 from a Frontline F3 plan only where card 265 booked the move on that row, and only on a measured zero read count;
#   * an account with a Windows 365 Cloud PC is shown the plan card 080 proposes (Microsoft 365 E3), never a plan without the prerequisites;
#   * the captured amount of a FRONTLINE or FRONTLINE_RESCUE move is never more than that card booked.
# Every account, name and value here is synthetic. Amounts are list prices per account per year.

BeforeAll {
    foreach ($module in 'Helpers', 'ScenarioEngine', 'UserContext', 'OutputWriter') { Import-Module "$PSScriptRoot\..\modules\$module.psm1" -Force -DisableNameChecking }
    Import-Module "$PSScriptRoot\..\modules\TargetLicense.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force -DisableNameChecking
    $script:rsRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:rsSku = Initialize-SkuData -ScriptRoot $script:rsRoot -WarningAction SilentlyContinue 6>$null
    $script:rsScenarios = @(Import-Scenarios -Path (Join-Path $script:rsRoot 'scenarios'))
    if ($script:rsScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:rsScenarios.Count)" }
    $script:rsActions = Import-RemediationActions -Path (Join-Path $script:rsRoot 'remediation\RemediationActions.json')
    $script:rsUpn = 'viewseat@test.invalid'
    $script:rsNow = [datetime]::new(2026, 12, 15, 12, 0, 0, [System.DateTimeKind]::Utc)
    $script:rsCloudPc = 'CPC_E_2C_8GB_128GB'                  # Windows 365 Enterprise
    $script:rsFrontlinePc = 'Windows_365_S_2vCPU_8GB_128GB'   # Windows 365 Frontline (Flex)
    $script:rsQuietPhone = 'No calls recorded ' + [char]0x2014 + ' complete'

    # One member who signed in yesterday, uses Word on the web and Teams, and has no desktop Office use. -Mail: sent, received and read alike.
    # -Chats: private Teams chat messages, so an account without mail is still an active one.
    # -PhoneOff: the Phone System and Audio Conferencing plans of every license are off, so an E5 reads as a plain suite.
    # -Avd: what the run read of Azure Virtual Desktop in the tenant; by default the service is not set up.
    function script:New-RsSeat {
        param([string[]]$Skus, [int]$Mail = 80, [int]$Chats = 0, [hashtable]$Set = @{}, [switch]$PhoneOff, [string]$Upn = $script:rsUpn,
            [hashtable]$Avd = @{ Loaded = $true; AppPresent = $false })
        $upn = $Upn
        $thresholds = @{ ExchangeLow = 50; ExchangeHigh = 500; TeamsLow = 20; TeamsHigh = 200; OneDriveLow = 10; OneDriveHigh = 100; SharePointLow = 10; SharePointHigh = 100; InactiveSignInDays = 90 }
        $signIn = $script:rsNow.AddDays(-1).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $inventory = @{
            LkpUserObj = @{ $upn = [pscustomobject]@{ DisplayName = 'Seat'; Department = 'Sales'; UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = '2020-01-15T00:00:00Z' } }
            UserLicenseMap = @{ $upn = $Skus -join '; ' }; UserDisabledPlansMap = @{ $upn = @() }; UserLicenseOffTokensMap = @{}
            LkpSignIn = @{ $upn = @{ lastSignInDateTime = $signIn; lastNonInteractiveSignInDateTime = $signIn } }; SignInDataLoaded = $true; MailboxSweepLoaded = $true
            LkpMailboxType = @{ $upn = 'UserMailbox' }; LkpRecipientType = @{ $upn = 'UserMailbox' }; RecipientSweepLoaded = $true
            LkpLitigationHold = @{}; LkpArchiveStatus = @{ $upn = 'None' }; LkpRecipientArchiveStatus = @{ $upn = 'None' }; LkpAutoExpandingArchive = @{}
            LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}; LkpArchiveSizeMB = @{}; LkpCrossPremisesArchive = @{}; LkpSmtpToUpn = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        if ($PhoneOff) {
            $inventory.UserLicenseOffTokensMap[$upn] = @{}
            foreach ($license in $Skus) { $inventory.UserLicenseOffTokensMap[$upn][$license] = [System.Collections.Generic.HashSet[string]]::new([string[]]@('MCOEV', 'MCOMEETADV'), [StringComparer]::OrdinalIgnoreCase) }
        }
        $lookups = @{ M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser = @{ $upn = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' } }
        $lookups.Email[$upn] = [pscustomobject]@{ 'Send Count' = $Mail; 'Receive Count' = $Mail; 'Read Count' = $Mail }
        $lookups.Mailbox = @{ $upn = [pscustomobject]@{ 'Storage Used (Byte)' = [int64]10MB; 'Item Count' = 10; 'Has Archive' = 'False' } }
        $lookups.M365App[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn }
        $lookups.Teams[$upn] = [pscustomobject]@{ 'Team Chat Message Count' = 0; 'Private Chat Message Count' = $Chats; 'Call Count' = 0; 'Meeting Count' = 0; 'Meetings Organized Count' = 0 }
        $lookups.OneDrive[$upn] = [pscustomobject]@{ 'Viewed Or Edited File Count' = 0; 'Synced File Count' = 0; 'Shared Internally File Count' = 0; 'Shared Externally File Count' = 0 }
        $lookups.SharePoint[$upn] = [pscustomobject]@{ 'Viewed Or Edited File Count' = 0; 'Shared Internally File Count' = 0; 'Shared Externally File Count' = 0; 'Visited Page Count' = 0 }
        $tenant = @{
            AvdEvidence = $Avd; SkuData = $script:rsSku; ReportPeriod = 'D90'; InactiveSignInDays = 90; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; UserLicenseOffTokensMap = $inventory.UserLicenseOffTokensMap; Lookups = $lookups
            ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true; TenantFamily = 'Enterprise'; ManagedDevicesLoaded = $true
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
        }
        $context = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -SkuData $script:rsSku -Thresholds $thresholds -Now $script:rsNow `
            -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
        if ($null -eq $context) { throw 'Build-UserContext returned no context' }
        $context.CaPolicies = ''; $context.RiskPolicies = ''; $context.MdoPolicyCoverage = ''; $context.MdoCoverageNonBuiltIn = $false
        $facts = @{ UsesWeb = $true; WebApps = [string[]]@('Word'); TeamsTotal = 20; TeamsUsesWeb = $true; ODStorageMB = 0; ODUsedBytes = 0; MailboxSizeMB = 10; SharedComputerActivated = $false }
        foreach ($key in $Set.Keys) { $facts[$key] = $Set[$key] }
        foreach ($key in $facts.Keys) { $context.$key = $facts[$key] }
        return @{ Ctx = $context; Tenant = $tenant; Inventory = $inventory }
    }

    # All scenarios in order, the real row, a CSV round trip, then the view and the plan from that text.
    # -QuietPhone: the telephone logs are complete and show no call. -Drop: columns an older export does not have. -Cells: cells set by hand.
    function script:Get-RsRun {
        param($Seat, [switch]$QuietPhone, [string[]]$Drop = @(), [hashtable]$Cells = @{})
        Reset-ScenarioErrorTotal
        $Seat.Ctx.CopilotPlanEvidence = Get-LoaCopilotPlanEvidence -Ctx $Seat.Ctx -Tenant $Seat.Tenant
        $Seat.Ctx.AvdEvidence = Get-LoaAvdEvidenceLabel -Tenant $Seat.Tenant
        $recs = @(Invoke-Scenarios -Scenarios $script:rsScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        $csv = @($row | ConvertTo-Csv | ConvertFrom-Csv)
        if ($QuietPhone) { $csv[0].'Telephone Activity Evidence' = $script:rsQuietPhone }
        foreach ($column in $Cells.Keys) { $csv[0].$column = $Cells[$column] }
        foreach ($column in $Drop) { $csv[0].PSObject.Properties.Remove($column) }
        $plan = Build-RemediationPlan -UserRows $csv -ActionData $script:rsActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:rsSku
        $view = @($plan.TargetLicense.Users)
        if ($view.Count -ne 1) { throw "expected one account in the right-sizing view, found $($view.Count)" }
        return @{ Recs = $recs; Csv = $csv[0]; Plan = $plan; View = $view[0]; Totals = $plan.TargetLicense }
    }
    function script:Get-RsCard { param($Run, [string]$Tag) return , @($Run.Recs | Where-Object { $_.Tag -eq $Tag }) }
    # The view's three totals for the one account, each present and a decimal before it is compared.
    function script:Assert-RsTotals {
        param($Run, [decimal]$Opportunity, [decimal]$Committed, [decimal]$Additional)
        foreach ($pair in @(@('OpportunityAnnualEUR', $Opportunity), @('CommittedAnnualEUR', $Committed), @('AdditionalAnnualEUR', $Additional))) {
            $value = $Run.Totals.($pair[0])
            $value | Should -Not -BeNullOrEmpty -Because "$($pair[0]) is reported"
            ([decimal]$value) | Should -Be $pair[1] -Because $pair[0]
        }
        ([decimal]$Run.Totals.CommittedAnnualEUR + [decimal]$Run.Totals.AdditionalAnnualEUR) | Should -Be ([decimal]$Run.Totals.OpportunityAnnualEUR) -Because 'committed and additional add up to the opportunity'
    }
    function script:New-RsF3Seat { param([hashtable]$Set = @{}, [int]$Read = 0, [string]$Upn = $script:rsUpn)
        $seat = New-RsSeat -Skus @('SPE_F1', 'WIN10_VDA_E3') -Mail 0 -Chats 12 -Upn $Upn -Set (@{ MailboxSizeMB = 1 } + $Set)
        if ($Read -gt 0) { $seat.Ctx.EmailRead = $Read; $seat.Ctx.Email.'Read Count' = $Read }
        return $seat
    }
}

Describe 'Microsoft 365 F1 is shown from a Frontline F3 plan only where card 265 booked the move' {
    It 'control: an unused mailbox is booked by card 265 and the view shows F1 as captured' {
        $run = Get-RsRun (New-RsF3Seat)
        $card = Get-RsCard $run 'F3_TO_F1'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 76.32d
        $run.View.TargetBaseSku | Should -BeExactly 'M365_F1'
        $run.View.Blocked | Should -BeFalse
        Assert-RsTotals $run -Opportunity 76.32d -Committed 76.32d -Additional 0d
    }
    It 'shows no F1 where card 265 is held: <Name>' -ForEach @(
        @{ Name = 'the mailbox forwards mail'; Set = @{ ForwardingTarget = 'colleague@test.invalid' }; Upn = 'viewseat@test.invalid' }
        @{ Name = 'the account has a service-style name'; Set = @{}; Upn = 'svc-scanner@test.invalid' }
    ) {
        $run = Get-RsRun (New-RsF3Seat -Set $Set -Upn $Upn)
        $card = Get-RsCard $run 'F3_TO_F1'
        $card.Count | Should -Be 1 -Because 'the control of this test is a held card'
        $card[0].Savings | Should -Be 0
        $run.Csv.'Remediation Ineligible Tags' | Should -Match '(^|; )F3_TO_F1($|; )'
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_F1'
        $run.View.Blocked | Should -BeTrue
        $run.View.BlockCodes | Should -Contain 'F3_TO_F1_HELD'
        $run.View.BlockCodes | Should -Not -Contain 'F3_TO_F1_NOT_PROPOSED'
        $run.View.CorrectlySized | Should -BeFalse -Because 'a held plan is not a validated one'
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
    It 'keeps the hold on an export without the Savings Breakdown column' {
        $run = Get-RsRun (New-RsF3Seat -Set @{ ForwardingTarget = 'colleague@test.invalid' }) -Drop 'Savings Breakdown'
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_F1'
        $run.View.BlockCodes | Should -Contain 'F3_TO_F1_HELD'
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
    It 'reads a mail that was opened as use of the mailbox: F3 is the plan the usage supports' {
        $run = Get-RsRun (New-RsF3Seat -Read 3)
        (Get-RsCard $run 'F3_TO_F1').Count | Should -Be 0 -Because 'card 265 proposes nothing for a mailbox somebody reads'
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_F1'
        $run.View.Blocked | Should -BeFalse -Because 'no lower plan was withheld: the usage itself gives F3'
        @($run.View.BlockCodes | Where-Object { $_ -like 'F3_TO_F1*' }).Count | Should -Be 0
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
    It 'does not read a blank read count as zero' {
        $run = Get-RsRun (New-RsF3Seat) -Cells @{ 'Exchange: Read' = '' }
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_F1' -Because 'a count that was not measured does not show an unused mailbox'
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
    It 'says the assessment does not propose the move where the row books no F3_TO_F1' {
        $run = Get-RsRun (New-RsF3Seat) -Cells @{ 'Savings Breakdown' = ''; 'Estimated Annual Savings (EUR)' = '0' }
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_F1'
        $run.View.Blocked | Should -BeTrue
        $run.View.BlockCodes | Should -Contain 'F3_TO_F1_NOT_PROPOSED'
        $run.View.BlockCodes | Should -Not -Contain 'F3_TO_F1_HELD'
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
    It 'does not take an amount of exactly zero as a booking: <Cell>' -ForEach @(@{ Cell = 'F3_TO_F1=0.00' }, @{ Cell = 'F3_TO_F1=0' }, @{ Cell = 'NO_F3_TO_F1=76.32' }) {
        $run = Get-RsRun (New-RsF3Seat) -Cells @{ 'Savings Breakdown' = $Cell }
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_F1'
        $run.View.BlockCodes | Should -Contain 'F3_TO_F1_NOT_PROPOSED'
    }
    It 'says the export cannot tell where it has neither column' {
        $run = Get-RsRun (New-RsF3Seat) -Drop 'Savings Breakdown', 'Remediation Ineligible Tags'
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_F1'
        $run.View.Blocked | Should -BeTrue
        $run.View.BlockCodes | Should -Contain 'F3_TO_F1_UNKNOWN'
        $run.View.BlockCodes | Should -Not -Contain 'F3_TO_F1_NOT_PROPOSED'
    }
    It 'does not let a booked amount overrule a tag the row lists as held' {
        $run = Get-RsRun (New-RsF3Seat) -Cells @{ 'Remediation Ineligible Tags' = 'F3_TO_F1' }
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_F1'
        $run.View.BlockCodes | Should -Contain 'F3_TO_F1_HELD'
    }
    It 'gives recent Copilot use as the reason where that use holds card 265' {
        $run = Get-RsRun (New-RsF3Seat -Set @{ ForwardingTarget = 'colleague@test.invalid' }) -Cells @{ 'Copilot Plan Evidence' = 'Recent use: Word' }
        $run.Csv.'Remediation Ineligible Tags' | Should -Match '(^|; )F3_TO_F1($|; )' -Because 'the control of this test is a held card'
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_F1'
        $run.View.BlockCodes | Should -Contain 'RECENT_COPILOT_USE'
        $run.View.BlockCodes | Should -Not -Contain 'F3_TO_F1_HELD'
    }
    It 'keeps its own reason beside recent Copilot use where the assessment proposes nothing' {
        $run = Get-RsRun (New-RsF3Seat) -Cells @{ 'Savings Breakdown' = ''; 'Estimated Annual Savings (EUR)' = '0'; 'Copilot Plan Evidence' = 'Recent use: Word' }
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_F1'
        $run.View.BlockCodes | Should -Contain 'F3_TO_F1_NOT_PROPOSED'
        $run.View.BlockCodes | Should -Not -Contain 'RECENT_COPILOT_USE'
    }
    It 'states the reason in words: <Code>' -ForEach @(
        @{ Code = 'F3_TO_F1_HELD'; Cells = @{ 'Remediation Ineligible Tags' = 'F3_TO_F1' }; Drop = @(); Says = 'is held for review, so F1 is not offered' }
        @{ Code = 'F3_TO_F1_NOT_PROPOSED'; Cells = @{ 'Savings Breakdown' = '' }; Drop = @(); Says = 'the assessment does not propose Microsoft 365 F1 for this account' }
        @{ Code = 'F3_TO_F1_UNKNOWN'; Cells = @{}; Drop = @('Savings Breakdown', 'Remediation Ineligible Tags'); Says = 'this export does not show whether the assessment proposes Microsoft 365 F1' }
    ) {
        $run = Get-RsRun (New-RsF3Seat) -Cells $Cells -Drop $Drop
        $run.View.BlockCodes | Should -Contain $Code
        $run.View.Evidence | Should -BeLike "Usage-based downgrade withheld -- *$Says*"
    }
    It 'takes an export without the Savings Breakdown column as no answer to the Azure Virtual Desktop question' {
        # Microsoft 365 E3 with a mailbox of 3,000 MB and a Windows license that keeps the rights; the tenant's use of the service was not read.
        $seat = New-RsSeat -Skus @('SPE_E3', 'WIN10_VDA_E3') -Set @{ MailboxSizeMB = 3000 } -Avd @{ Loaded = $false; FailureReason = 'NotRun' }
        $with = Get-RsRun $seat
        $with.Csv.'Savings Breakdown' | Should -Match '(^|;)E3_TO_E1=' -Because 'the control of this test is a booked move that names the license to keep'
        $with.View.TargetTier | Should -BeExactly 'E1'
        $with.View.BlockCodes | Should -Not -Contain 'AVD_RIGHTS'
        $without = Get-RsRun $seat -Drop 'Savings Breakdown'
        $without.View.TargetBaseSku | Should -BeExactly 'SPE_E3'
        $without.View.BlockCodes | Should -Contain 'AVD_RIGHTS'
    }
    It 'leaves F1 from another plan to its own cards: Microsoft 365 E3 with an unused mailbox' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E3') -Mail 0 -Chats 12 -Set @{ MailboxSizeMB = 1 })
        $run.View.TargetTier | Should -BeExactly 'F1' -Because 'the rule on card 265 is for a Frontline F3 plan only'
        @($run.View.BlockCodes | Where-Object { $_ -like 'F3_TO_F1*' }).Count | Should -Be 0
    }
    It 'needs a measured zero read count for F1 from any plan: Microsoft 365 E3, <Read>' -ForEach @(@{ Read = '3'; Tier = 'F3' }, @{ Read = ''; Tier = 'F3' }, @{ Read = '0'; Tier = 'F1' }) {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E3') -Mail 0 -Chats 12 -Set @{ MailboxSizeMB = 1 }) -Cells @{ 'Exchange: Read' = $Read }
        $run.View.TargetTier | Should -BeExactly $Tier
    }
}
