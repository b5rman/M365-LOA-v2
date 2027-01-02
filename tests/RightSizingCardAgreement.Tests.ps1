using module ..\modules\Classes.psm1

# The right-sizing view beside the cards (register items 8 and 9). The view reads the exported row, so it can name a plan a card
# held or never proposed, and count more as captured by the plan than the card booked. Three rules are pinned here:
#   * Microsoft 365 F1 from a Frontline F3 plan only where card 265 booked the move on that row, and only on a measured zero read count;
#   * an account with a Windows 365 Cloud PC is shown the plan card 080 proposes (Microsoft 365 E3), never a plan without the prerequisites,
#     and from Microsoft 365 E5 only where that card booked the move on the row;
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
    # -PlanSku: another catalogue for the plan and the view than the one the cards were built with.
    function script:Get-RsRun {
        param($Seat, [switch]$QuietPhone, [string[]]$Drop = @(), [hashtable]$Cells = @{}, [hashtable]$PlanSku = $script:rsSku)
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
        $plan = Build-RemediationPlan -UserRows $csv -ActionData $script:rsActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $PlanSku
        $view = @($plan.TargetLicense.Users)
        if ($view.Count -ne 1) { throw "expected one account in the right-sizing view, found $($view.Count)" }
        return @{ Recs = $recs; Csv = $csv[0]; Plan = $plan; View = $view[0]; Totals = $plan.TargetLicense }
    }
    # The catalogue without the Exchange plan in the row of one license.
    function script:Get-RsSkuWithoutExchange([string]$Sku) {
        $copy = @{}; foreach ($key in $script:rsSku.Keys) { $copy[$key] = $script:rsSku[$key] }
        $copy.SuiteIncludes = @{}; foreach ($key in $script:rsSku.SuiteIncludes.Keys) { $copy.SuiteIncludes[$key] = $script:rsSku.SuiteIncludes[$key] }
        $copy.SuiteIncludes[$Sku] = @($copy.SuiteIncludes[$Sku] | Where-Object { $_ -ne 'EXCHANGEENTERPRISE' })
        if ($copy.SuiteIncludes[$Sku].Count -ne $script:rsSku.SuiteIncludes[$Sku].Count - 1) { throw "the row of $Sku does not name Exchange Online (Plan 2) once" }
        return $copy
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
    It 'says the assessment books no such move where the row books no F3_TO_F1' {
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
        @{ Code = 'F3_TO_F1_NOT_PROPOSED'; Cells = @{ 'Savings Breakdown' = '' }; Drop = @(); Says = 'the assessment books no move to Microsoft 365 F1 for this account' }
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

Describe 'An account with a Cloud PC is shown the plan card 080 proposes' {
    It 'shows Microsoft 365 E3 from E5 and counts what the card booked: <Name>' -ForEach @(
        @{ Name = 'Cloud PC Enterprise, small mailbox'; Pc = 'CPC_E_2C_8GB_128GB'; Set = @{} }
        @{ Name = 'Cloud PC Enterprise, mailbox of 3,000 MB'; Pc = 'CPC_E_2C_8GB_128GB'; Set = @{ MailboxSizeMB = 3000 } }
        @{ Name = 'Frontline Cloud PC, small mailbox'; Pc = 'Windows_365_S_2vCPU_8GB_128GB'; Set = @{} }
        @{ Name = 'Frontline Cloud PC, mailbox of 3,000 MB'; Pc = 'Windows_365_S_2vCPU_8GB_128GB'; Set = @{ MailboxSizeMB = 3000 } }
    ) {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E5', $Pc) -PhoneOff -Set $Set) -QuietPhone
        $card = Get-RsCard $run 'FRONTLINE'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 256.44d
        $card[0].Metadata['PlanTargetSku'] | Should -BeExactly 'SPE_E3'
        $card[0].Category | Should -BeExactly 'Frontline Right-Sizing' -Because 'the view names the finding by this name'
        $run.View.TargetTier | Should -BeExactly 'E3'
        $run.View.TargetBaseSku | Should -BeIn 'SPE_E3', 'Microsoft_365_E3_(no_Teams)'
        $run.View.Blocked | Should -BeFalse
        $run.Csv.'Booked Move Plans' | Should -BeExactly 'FRONTLINE=SPE_E3'
        $run.View.BlockCodes | Should -Not -Contain 'CLOUD_PC_PLAN' -Because 'the booked card names the plan, so the view has nothing to choose'
        $run.View.Evidence | Should -BeLike '*usage alone indicates *, and the assessment booked a move to Microsoft 365 E3 for this account, so this view follows it, in the edition without Teams. Target *' -Because 'E3 is not what the usage shows'
        $run.View.DivergenceNote | Should -BeExactly '' -Because 'the card and the view name one plan'
        ([decimal]$run.Totals.CommittedAnnualEUR) | Should -Be 256.44d -Because 'the plan captures what card 080 booked, no more'
        # An older export does not name the plan: the view chooses Microsoft 365 E3 for the Cloud PC itself.
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E5', $Pc) -PhoneOff -Set $Set) -QuietPhone -Drop 'Booked Move Plans'
        $run.View.TargetTier | Should -BeExactly 'E3'
        $run.View.Blocked | Should -BeFalse
        $run.View.BlockCodes | Should -Contain 'CLOUD_PC_PLAN'
        $run.View.FloorTier | Should -BeExactly 'E3'
        $run.View.Evidence | Should -BeLike "*the Frontline Right-Sizing finding books a move for this account, which holds a Windows 365 Cloud PC, so this view considers no plan below Microsoft 365 E3*"
        $run.View.Evidence | Should -Not -BeLike '*the assessment books*' -Because 'the row does not say which plan a finding names'
        $run.View.Evidence | Should -BeLike '*usage indicates a plan below E3, and E3 (*) is considered for the Windows 365 Cloud PC. Target *'
        $run.View.Evidence | Should -Not -BeLike '*usage indicates E3*' -Because 'E3 is the assessment''s choice for the Cloud PC, not what the usage shows'
        $run.View.Evidence | Should -Not -BeLike '*keeps the plan held*' -Because 'the account holds E5 and is shown a move'
        $run.View.DivergenceNote | Should -BeLike '*for the Windows 365 Cloud PC this view considers E3*' -Because 'the tag''s rung is not the plan card 080 names here'
        $run.View.DivergenceNote | Should -Not -BeLike '*the usage model targets E3*'
        ([decimal]$run.Totals.CommittedAnnualEUR) | Should -Be 256.44d -Because 'the plan captures what card 080 booked, no more'
        ([decimal]$run.Totals.CommittedAnnualEUR + [decimal]$run.Totals.AdditionalAnnualEUR) | Should -Be ([decimal]$run.Totals.OpportunityAnnualEUR)
    }
    It 'shows Microsoft 365 E3 where the archive rescue of card 080 proposes it' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E5', $script:rsCloudPc) -PhoneOff -Set @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 60000 }) -QuietPhone
        $card = Get-RsCard $run 'FRONTLINE_RESCUE'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 256.44d
        $card[0].Category | Should -BeExactly 'Frontline Right-Sizing' -Because 'the view names the finding by this name'
        $run.View.TargetTier | Should -BeExactly 'E3'
        $run.View.Blocked | Should -BeFalse -Because 'Microsoft 365 E3 keeps the archive'
        ([decimal]$run.Totals.CommittedAnnualEUR) | Should -Be 256.44d
    }
    It 'says nothing about the plan the finding names where the archive rescue of card 080 books Office 365 E1 beside a second suite, on an export that does not name it' {
        # Microsoft 365 F3 as a second license supplies the three prerequisites, so the rescue books Office 365 E1. The view shows Microsoft 365 E3.
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E5', $script:rsCloudPc, 'SPE_F1') -PhoneOff -Set @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 60000 }) -QuietPhone -Drop 'Booked Move Plans'
        $card = Get-RsCard $run 'FRONTLINE_RESCUE'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 596.88d
        $card[0].Metadata['PlanTargetSku'] | Should -BeExactly 'STANDARDPACK' -Because 'the control of this test is a booked move to a plan below Microsoft 365 E3'
        $card[0].Category | Should -BeExactly 'Frontline Right-Sizing' -Because 'the view names the finding by this name'
        $run.View.TargetTier | Should -BeExactly 'E3'
        $run.View.Blocked | Should -BeFalse
        $run.View.BlockCodes | Should -Contain 'CLOUD_PC_PLAN'
        $run.View.Evidence | Should -BeLike "*the Frontline Right-Sizing finding books a move for this account, which holds a Windows 365 Cloud PC, so this view considers no plan below Microsoft 365 E3*"
        $run.View.Evidence | Should -Not -BeLike '*books no move*' -Because 'the finding books a move to a plan below Microsoft 365 E3 on this row'
        $run.View.Evidence | Should -Not -BeLike '*the assessment books*'
        Assert-RsTotals $run -Opportunity 295.32d -Committed 256.44d -Additional 38.88d
    }
    It 'keeps Microsoft 365 E5 where a mailbox hold stops card 080 before its Cloud PC step: <Name>' -ForEach @(
        @{ Name = 'Cloud PC Enterprise'; Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB'); Set = @{} }
        @{ Name = 'Frontline Cloud PC'; Skus = @('SPE_E5', 'Windows_365_S_2vCPU_8GB_128GB'); Set = @{} }
        @{ Name = 'Cloud PC Enterprise, mailbox of 3,000 MB'; Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB'); Set = @{ MailboxSizeMB = 3000 } }
        @{ Name = 'Cloud PC Enterprise, the other licenses supply Intune and Entra ID P1 only'; Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB', 'EMS'); Set = @{} }
        @{ Name = 'Cloud PC Enterprise, the other licenses supply every prerequisite'; Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB', 'EMS', 'WIN10_VDA_E3'); Set = @{} }
    ) {
        $hold = @{ IsLitigationHold = $true; HoldEvidenceState = 'Affirmative'; HoldEvidenceKinds = [string[]]@('LitigationHold') }
        $run = Get-RsRun (New-RsSeat -Skus $Skus -PhoneOff -Set ($Set + $hold)) -QuietPhone
        (Get-RsCard $run 'FRONTLINE_BLOCKED').Count | Should -Be 1 -Because 'the control of this test is a held card 080'
        @($run.Recs | Where-Object { $_.Tag -in 'FRONTLINE', 'FRONTLINE_RESCUE' }).Count | Should -Be 0
        $run.Csv.'Savings Breakdown' | Should -Not -Match 'FRONTLINE'
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_E5'
        $run.View.Blocked | Should -BeTrue
        $run.View.BlockCodes | Should -Contain 'CLOUD_PC_E3_NOT_BOOKED'
        $run.View.BlockCodes | Should -Contain 'LITIGATION_HOLD' -Because 'the usage candidate is asked, so the hold stays a reason'
        $run.View.BlockCodes | Should -Not -Contain 'CLOUD_PC_PLAN'
        $run.View.BlockCodes | Should -Not -Contain 'CLOUD_PC_E3_UNKNOWN'
        $run.View.CorrectlySized | Should -BeFalse -Because 'a plan kept for the Cloud PC is not a validated one'
        $run.View.Evidence | Should -BeLike "Usage-based downgrade withheld -- *this export shows no amount booked under a Frontline Right-Sizing finding for this account, which holds a Windows 365 Cloud PC, so this view keeps the plan held*"
        $run.View.Evidence | Should -Not -BeLike '*considers no plan below*'
        $run.View.Evidence | Should -Not -BeLike '*the assessment books*' -Because 'the row does not say which plan a finding names'
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
    It 'shows Microsoft 365 E3 only on an amount above zero under a tag of card 080: <Cell>' -ForEach @(
        @{ Cell = 'FRONTLINE=256.44'; Tier = 'E3' }
        @{ Cell = 'FRONTLINE_RESCUE=256.44'; Tier = 'E3' }
        @{ Cell = 'PBI_PRO_WASTE=50.00; FRONTLINE=1.00'; Tier = 'E3' }
        @{ Cell = 'FRONTLINE=0.00'; Tier = 'E5' }
        @{ Cell = 'FRONTLINE=0'; Tier = 'E5' }
        @{ Cell = 'FRONTLINE_RESCUE=0.00'; Tier = 'E5' }
        @{ Cell = 'NO_FRONTLINE=256.44'; Tier = 'E5' }
        @{ Cell = 'FRONTLINE_BLOCKED=256.44'; Tier = 'E5' }
        @{ Cell = 'PBI_PRO_WASTE=50.00'; Tier = 'E5' }
        @{ Cell = ''; Tier = 'E5' }
    ) {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E5', $script:rsCloudPc) -PhoneOff) -QuietPhone -Cells @{ 'Savings Breakdown' = $Cell } -Drop 'Booked Move Plans'
        $run.View.TargetTier | Should -BeExactly $Tier
        if ($Tier -eq 'E3') {
            $run.View.Blocked | Should -BeFalse
            $run.View.BlockCodes | Should -Contain 'CLOUD_PC_PLAN'
            $run.View.BlockCodes | Should -Not -Contain 'CLOUD_PC_E3_NOT_BOOKED'
        }
        else {
            $run.View.TargetBaseSku | Should -BeExactly 'SPE_E5'
            $run.View.Blocked | Should -BeTrue
            $run.View.BlockCodes | Should -Contain 'CLOUD_PC_E3_NOT_BOOKED'
            $run.View.BlockCodes | Should -Not -Contain 'CLOUD_PC_PLAN'
            Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
        }
    }
    It 'reads no amount where the phone system holds card 080: the held card of the finding books EUR 0' {
        # The default seat has the phone system on and no call record read: card 080 prices its move, then holds it as FRONTLINE_BLOCKED.
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E5', $script:rsCloudPc))
        $card = Get-RsCard $run 'FRONTLINE_BLOCKED'
        $card.Count | Should -Be 1 -Because 'the control of this test is card 080 held for the phone system'
        $card[0].Category | Should -BeExactly 'Frontline Right-Sizing'
        $card[0].Savings | Should -Be 0d
        @($run.Recs | Where-Object { $_.Category -eq 'Frontline Right-Sizing' -and $_.Savings -gt 0 }).Count | Should -Be 0 -Because 'no card of the finding books an amount on this row'
        $run.Csv.'Savings Breakdown' | Should -Not -Match 'FRONTLINE'
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_E5'
        $run.View.BlockCodes | Should -Contain 'CLOUD_PC_E3_NOT_BOOKED'
        $run.View.Evidence | Should -BeLike "*this export shows no amount booked under a Frontline Right-Sizing finding for this account, which holds a Windows 365 Cloud PC, so this view keeps the plan held*"
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
    It 'does not say the finding books no move where card 080 names a move at EUR 0: <Name>' -ForEach @(
        @{ Name = 'Cloud PC step, mailbox data not read'; Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB'); Set = @{}; Tag = 'FRONTLINE'; Target = 'SPE_E3' }
        @{ Name = 'archive rescue, mailbox data not read'; Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB', 'SPE_F1'); Set = @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 60000 }; Tag = 'FRONTLINE_RESCUE'; Target = 'STANDARDPACK' }
    ) {
        # Without mailbox data card 080 cannot rule out a hold: it names the move and its amount in the text and books EUR 0.
        $seat = New-RsSeat -Skus $Skus -PhoneOff -Set $Set
        $seat.Tenant['ExoConnected'] = $false; $seat.Tenant['ExoDataPopulated'] = $false
        $run = Get-RsRun $seat -QuietPhone
        $card = Get-RsCard $run $Tag
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 0d -Because 'the control of this test is a Frontline Right-Sizing card that books nothing'
        $card[0].Category | Should -BeExactly 'Frontline Right-Sizing'
        $card[0].Metadata['PlanTargetSku'] | Should -BeExactly $Target
        $card[0].Text | Should -Match 'Hold status could not be verified this run' -Because 'the control of this test is a card that names a move'
        $run.Csv.'Savings Breakdown' | Should -Not -Match 'FRONTLINE'
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_E5'
        $run.View.Blocked | Should -BeTrue
        $run.View.BlockCodes | Should -Contain 'CLOUD_PC_E3_NOT_BOOKED'
        $run.View.Evidence | Should -BeLike "*this export shows no amount booked under a Frontline Right-Sizing finding for this account, which holds a Windows 365 Cloud PC, so this view keeps the plan held*"
        $run.View.Evidence | Should -Not -BeLike '*finding books no*' -Because 'the finding on this row names a move'
        $run.View.Evidence | Should -Not -BeLike '*the Frontline Right-Sizing finding*' -Because 'the row shows an amount or none, not what a finding says'
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
    It 'says the export cannot tell where it has no Savings Breakdown column' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E5', $script:rsCloudPc) -PhoneOff) -QuietPhone -Drop 'Savings Breakdown'
        # The row still carries the finding: its tag, and its text with the amount. Only the column with the amount per finding is missing.
        (Get-RsCard $run 'FRONTLINE')[0].Savings | Should -Be 256.44d -Because 'the control of this test is a booked card 080'
        @($run.Csv.'All Tags' -split '\s*;\s*') | Should -Contain 'FRONTLINE' -Because 'the control of this test is a row that shows the finding'
        $run.Csv.Assessment | Should -Match '256[.,]44' -Because 'the control of this test is a row whose text shows the amount'
        $run.Csv.PSObject.Properties['Savings Breakdown'] | Should -BeNullOrEmpty
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_E5'
        $run.View.Blocked | Should -BeTrue
        $run.View.BlockCodes | Should -Contain 'CLOUD_PC_E3_UNKNOWN'
        $run.View.BlockCodes | Should -Not -Contain 'CLOUD_PC_E3_NOT_BOOKED'
        $run.View.BlockCodes | Should -Not -Contain 'CLOUD_PC_PLAN'
        $run.View.Evidence | Should -BeLike "*this export has no column with the amount booked per finding, so this view cannot read what a Frontline Right-Sizing finding booked for this account, which holds a Windows 365 Cloud PC, and keeps the plan held*"
        $run.View.Evidence | Should -Not -BeLike '*export does not show*' -Because 'the row shows the finding and its amount'
        $run.View.Evidence | Should -Not -BeLike '*shows no amount booked*' -Because 'the export does not say what the finding booked'
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
    It 'follows card 080 to Microsoft 365 E3 where it booked the move although other licenses supply every prerequisite' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E5', $script:rsCloudPc, 'EMS', 'WIN10_VDA_E3') -PhoneOff) -QuietPhone
        (Get-RsCard $run 'FRONTLINE')[0].Savings | Should -Be 256.44d
        $run.View.TargetTier | Should -BeExactly 'E3'
        $older = Get-RsRun (New-RsSeat -Skus @('SPE_E5', $script:rsCloudPc, 'EMS', 'WIN10_VDA_E3') -PhoneOff) -QuietPhone -Drop 'Booked Move Plans'
        $older.View.TargetTier | Should -BeExactly 'E3'
        $older.View.BlockCodes | Should -Contain 'CLOUD_PC_PLAN'
    }
    It 'keeps Microsoft 365 E5 where neither card 080 nor card 256 booked, although other licenses supply every prerequisite: <Name>' -ForEach @(
        @{ Name = 'mail only, Enterprise Mobility + Security and a Windows license'; Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB', 'EMS', 'WIN10_VDA_E3'); Books = 'DUPLICATE=131\.04;TEAMS_UNBUNDLING=93\.48' }
        @{ Name = 'mail only, Microsoft 365 F3 as a second license'; Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB', 'SPE_F1'); Books = 'TEAMS_UNBUNDLING=93\.48' }
    ) {
        $run = Get-RsRun (New-RsSeat -Skus $Skus -PhoneOff -Set @{ UsesWeb = $false; WebApps = [string[]]@(); TeamsTotal = 0; TeamsUsesWeb = $false }) -QuietPhone
        $run.Csv.'Savings Breakdown' | Should -Match "^$Books`$" -Because 'the control of this test is a row that books other checks only'
        @($run.Recs | Where-Object { $_.Category -eq 'Frontline Right-Sizing' }).Count | Should -Be 0 -Because 'the control of this test is a row without a Frontline Right-Sizing finding'
        $run.View.Evidence | Should -Not -BeLike '*the Frontline Right-Sizing finding*' -Because 'there is no such finding on this row'
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_E5'
        $run.View.Blocked | Should -BeTrue
        $run.View.BlockCodes | Should -Contain 'CLOUD_PC_E3_NOT_BOOKED'
        $run.View.Evidence | Should -BeLike "*this export shows no amount booked under a Frontline Right-Sizing finding for this account, which holds a Windows 365 Cloud PC, so this view keeps the plan held*"
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
    It 'keeps Microsoft 365 E5, on an export that does not name the plan, where card 050 names Microsoft 365 E3 for an account without activity: <Name>' -ForEach @(
        @{ Name = 'Cloud PC Enterprise'; Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB') }
        @{ Name = 'Cloud PC Enterprise, the other licenses supply every prerequisite'; Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB', 'EMS', 'WIN10_VDA_E3') }
    ) {
        # Such an export gives the amount of card 050, not the plan it names, so the view does not follow it.
        $run = Get-RsRun (New-RsSeat -Skus $Skus -PhoneOff -Mail 0 -Set @{ UsesWeb = $false; WebApps = [string[]]@(); TeamsTotal = 0; TeamsUsesWeb = $false }) -QuietPhone -Drop 'Booked Move Plans'
        $card = Get-RsCard $run 'NO_ACTIVITY'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 256.44d
        $card[0].Metadata['RightSizeTargetSku'] | Should -BeExactly 'SPE_E3' -Because 'the control of this test is a booked move to Microsoft 365 E3 that is not card 080''s'
        $run.Csv.'Savings Breakdown' | Should -BeExactly 'NO_ACTIVITY=256.44'
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_E5'
        $run.View.Blocked | Should -BeTrue
        $run.View.BlockCodes | Should -Contain 'CLOUD_PC_E3_NOT_BOOKED'
        $run.View.Evidence | Should -BeLike "*this export shows no amount booked under a Frontline Right-Sizing finding for this account, which holds a Windows 365 Cloud PC, so this view keeps the plan held*"
        $run.View.Evidence | Should -Not -BeLike '*books no move to Microsoft 365 E3*' -Because 'card 050 books that move on this row'
        $run.View.Evidence | Should -Not -BeLike '*the assessment books*'
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
    It 'leaves Microsoft 365 E5 to card 256 where it booked and other licenses supply every prerequisite: <Name>' -ForEach @(
        @{ Name = 'Cloud PC Enterprise'; Pc = 'CPC_E_2C_8GB_128GB' }
        @{ Name = 'Frontline Cloud PC'; Pc = 'Windows_365_S_2vCPU_8GB_128GB' }
    ) {
        # A mail-only user on the edition without Teams: card 256 books an Exchange Online plan. Enterprise Mobility + Security and the Windows license keep the prerequisites.
        $run = Get-RsRun (New-RsSeat -Skus @('Microsoft_365_E5_(no_Teams)', $Pc, 'EMS', 'WIN10_VDA_E3') -PhoneOff -Set @{ UsesWeb = $false; WebApps = [string[]]@(); TeamsTotal = 0; TeamsUsesWeb = $false }) -QuietPhone
        $card = Get-RsCard $run 'EXO_ONLY_DOWNGRADE'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 597.00d -Because 'the control of this test is a booked card 256'
        $run.Csv.'Savings Breakdown' | Should -Not -Match 'FRONTLINE'
        $run.View.TargetTier | Should -BeExactly 'F3'
        $run.View.Blocked | Should -BeFalse
        $run.View.BlockCodes | Should -Contain 'VDI_OR_CLOUD_PC'
        @($run.View.BlockCodes | Where-Object { $_ -like 'CLOUD_PC_*' }).Count | Should -Be 0 -Because 'the Cloud PC keeps its prerequisites whatever the plan'
        $run.View.Evidence | Should -Not -BeLike '*Frontline Right-Sizing finding*'
        # Register item 36 (owner decision 2026-12-30): Enterprise Mobility + Security is a duplicate only while Microsoft 365 E5 stays, and card 256 moves that suite
        # to a plan that does not cover it. The duplicate finding is withdrawn to a EUR 0 note (until then it booked 131.04 beside the move and was the first booked
        # finding of the row, so the view counted the move as additional). Card 256's move is now the first booked finding: the plan packages it and the view counts it as committed.
        $run.Csv.'Savings Breakdown' | Should -BeExactly 'EXO_ONLY_DOWNGRADE=597.00'
        @($run.Recs | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }).Count | Should -Be 0
        $note = @($run.Recs | Where-Object { $_.Tag -eq 'DUPLICATE_NOTE' })
        $note.Count | Should -Be 1
        $note[0].Savings | Should -Be 0d
        @($note[0].Metadata['KeptWithMovedPlan']) | Should -Be @('EMS')
        Assert-RsTotals $run -Opportunity 541.56d -Committed 541.56d -Additional 0d
    }
    It 'keeps Microsoft 365 E5 where card 256 holds its move for the Cloud PC' {
        $run = Get-RsRun (New-RsSeat -Skus @('Microsoft_365_E5_(no_Teams)', $script:rsCloudPc) -PhoneOff -Set @{ UsesWeb = $false; WebApps = [string[]]@(); TeamsTotal = 0; TeamsUsesWeb = $false }) -QuietPhone
        $card = Get-RsCard $run 'EXO_ONLY_DOWNGRADE'
        $card.Count | Should -Be 1 -Because 'the control of this test is a card 256 that books nothing'
        $card[0].Savings | Should -Be 0d
        $run.View.TargetBaseSku | Should -BeExactly 'Microsoft_365_E5_(no_Teams)'
        $run.View.Blocked | Should -BeTrue
        $run.View.BlockCodes | Should -Contain 'CLOUD_PC_E3_NOT_BOOKED'
    }
    It 'stands aside for card 256 only on an amount above zero under its tag, beside licenses that supply every prerequisite: <Cell>' -ForEach @(
        @{ Cell = 'EXO_ONLY_DOWNGRADE=597.00'; Others = @('EMS', 'WIN10_VDA_E3'); Tier = 'F3' }
        @{ Cell = 'DUPLICATE=131.04; EXO_ONLY_DOWNGRADE=1.00'; Others = @('EMS', 'WIN10_VDA_E3'); Tier = 'F3' }
        @{ Cell = 'EXO_ONLY_DOWNGRADE=0.00'; Others = @('EMS', 'WIN10_VDA_E3'); Tier = 'E5' }
        @{ Cell = 'NO_EXO_ONLY_DOWNGRADE=597.00'; Others = @('EMS', 'WIN10_VDA_E3'); Tier = 'E5' }
        @{ Cell = 'DUPLICATE=131.04'; Others = @('EMS', 'WIN10_VDA_E3'); Tier = 'E5' }
        @{ Cell = 'NO_ACTIVITY=256.44'; Others = @('EMS', 'WIN10_VDA_E3'); Tier = 'E5' }
        @{ Cell = ''; Others = @('EMS', 'WIN10_VDA_E3'); Tier = 'E5' }
        @{ Cell = 'EXO_ONLY_DOWNGRADE=597.00'; Others = @('EMS'); Tier = 'E5' }
        @{ Cell = 'EXO_ONLY_DOWNGRADE=597.00'; Others = @(); Tier = 'E5' }
    ) {
        $run = Get-RsRun (New-RsSeat -Skus (@('SPE_E5', $script:rsCloudPc) + $Others) -PhoneOff) -QuietPhone -Cells @{ 'Savings Breakdown' = $Cell }
        $run.View.TargetTier | Should -BeExactly $Tier
        if ($Tier -eq 'E5') {
            $run.View.Blocked | Should -BeTrue
            $run.View.BlockCodes | Should -Contain 'CLOUD_PC_E3_NOT_BOOKED'
            Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
        }
        else {
            $run.View.Blocked | Should -BeFalse
            @($run.View.BlockCodes | Where-Object { $_ -like 'CLOUD_PC_*' }).Count | Should -Be 0
        }
    }
    It 'says the export cannot tell beside licenses that supply every prerequisite too' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E5', $script:rsCloudPc, 'EMS', 'WIN10_VDA_E3') -PhoneOff) -QuietPhone -Drop 'Savings Breakdown'
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_E5'
        $run.View.Blocked | Should -BeTrue
        $run.View.BlockCodes | Should -Contain 'CLOUD_PC_E3_UNKNOWN'
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
    It 'keeps Microsoft 365 E3 for a Cloud PC Enterprise: <Name>' -ForEach @(
        @{ Name = 'small mailbox'; Set = @{} }
        @{ Name = 'mailbox of 3,000 MB'; Set = @{ MailboxSizeMB = 3000 } }
    ) {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E3', $script:rsCloudPc) -Set $Set)
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_E3'
        $run.View.Blocked | Should -BeTrue
        $run.View.BlockCodes | Should -Contain 'CLOUD_PC_PLAN'
        $run.View.CorrectlySized | Should -BeFalse -Because 'a plan kept for the Cloud PC is not a validated one'
        $run.View.Evidence | Should -BeLike "Usage-based downgrade withheld -- *the other licenses held are not shown to supply all of Intune, Entra ID P1 and Windows Enterprise for this account's Windows 365 Cloud PC, so this view keeps the plan held*"
        $run.View.Evidence | Should -Not -BeLike '*considers no plan below*'
        $run.View.Evidence | Should -Not -BeLike '*the assessment books*' -Because 'the row does not say what every finding books for a plan below Microsoft 365 E3'
        $run.View.Evidence | Should -Not -BeLike '*Frontline Right-Sizing finding*' -Because 'on Microsoft 365 E3 the view does not read what that finding booked'
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
    It 'leaves the plan to card 255 where other licenses held supply every prerequisite: <Name>' -ForEach @(
        @{ Name = 'Cloud PC Enterprise'; Pc = 'CPC_E_2C_8GB_128GB' }
        @{ Name = 'Frontline Cloud PC'; Pc = 'Windows_365_S_2vCPU_8GB_128GB' }
    ) {
        # Enterprise Mobility + Security E3 supplies Intune and Entra ID P1, the Windows license supplies Windows Enterprise. Card 255 books Office 365 E1.
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E3', $Pc, 'EMS', 'WIN10_VDA_E3') -Set @{ MailboxSizeMB = 3000 })
        $card = Get-RsCard $run 'E3_TO_E1'
        $card.Count | Should -Be 1 -Because 'the control of this test is a booked move to Office 365 E1'
        $card[0].Savings | Should -Be 371.64d
        $run.View.TargetTier | Should -BeExactly 'E1'
        $run.View.Blocked | Should -BeFalse
        $run.View.BlockCodes | Should -Not -Contain 'CLOUD_PC_PLAN'
        $run.View.Evidence | Should -Not -BeLike '*keeps the plan held*' -Because 'the assessment books a smaller plan on this row'
        $run.View.Evidence | Should -Not -BeLike '*are not shown to supply*' -Because 'the other licenses supply every prerequisite'
    }
    It 'keeps Microsoft 365 E3 where the other licenses supply only part of the prerequisites: <Name>' -ForEach @(
        @{ Name = 'Intune and Entra ID P1, no Windows Enterprise'; Others = @('EMS') }
        @{ Name = 'Windows Enterprise only'; Others = @('WIN10_VDA_E3') }
        @{ Name = 'Entra ID P1 and Windows Enterprise, no Intune'; Others = @('AAD_PREMIUM', 'WIN10_VDA_E3') }
        @{ Name = 'Intune and Windows Enterprise, no Entra ID P1'; Others = @('INTUNE_A', 'WIN10_VDA_E3') }
    ) {
        $run = Get-RsRun (New-RsSeat -Skus (@('SPE_E3', $script:rsCloudPc) + $Others) -Set @{ MailboxSizeMB = 3000 })
        @(Get-RsCard $run 'E3_TO_E1' | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0 -Because 'the control of this test is a row on which card 255 books nothing'
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_E3'
        $run.View.Blocked | Should -BeTrue
        $run.View.BlockCodes | Should -Contain 'CLOUD_PC_PLAN'
        $run.View.Evidence | Should -BeLike "*the other licenses held are not shown to supply all of Intune, Entra ID P1 and Windows Enterprise for this account's Windows 365 Cloud PC, so this view keeps the plan held*"
    }
    It 'says which plan was considered where Microsoft 365 E3 itself is withheld: E5 with a mailbox of 110,000 MB and a catalogue that does not show the Exchange plan of E3' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E5', $script:rsCloudPc) -PhoneOff -Set @{ MailboxSizeMB = 110000 }) -QuietPhone -PlanSku (Get-RsSkuWithoutExchange 'SPE_E3') -Drop 'Booked Move Plans'
        $run.View.Blocked | Should -BeTrue -Because 'the control of this test is a mailbox this catalogue does not show Microsoft 365 E3 can hold'
        $run.View.BlockCodes | Should -Contain 'MAILBOX_QUOTA'
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_E5'
        $run.View.Evidence | Should -BeLike '*so this view considers no plan below Microsoft 365 E3*'
        $run.View.Evidence | Should -Not -BeLike '*keeps the plan held*' -Because 'the Cloud PC is not what keeps this plan'
    }
    It 'still shows Microsoft 365 F3 from E3 beside a Frontline Cloud PC, as card 080 books it' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E3', $script:rsFrontlinePc))
        $card = Get-RsCard $run 'FRONTLINE'
        $card[0].Savings | Should -Be 366.96d
        $card[0].Metadata['PlanTargetSku'] | Should -BeExactly 'SPE_F1'
        $run.View.TargetTier | Should -BeExactly 'F3'
        $run.View.Blocked | Should -BeFalse
        ([decimal]$run.Totals.CommittedAnnualEUR) | Should -Be 366.96d
    }
    It 'shows no Office 365 E1 from E3 beside a Frontline Cloud PC with a mailbox of 3,000 MB' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E3', $script:rsFrontlinePc) -Set @{ MailboxSizeMB = 3000 })
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_E3'
        $run.View.Blocked | Should -BeTrue
        $run.View.BlockCodes | Should -Contain 'CLOUD_PC_PLAN'
        $run.View.Evidence | Should -BeLike "*the other licenses held are not shown to supply all of Intune, Entra ID P1 and Windows Enterprise for this account's Windows 365 Cloud PC, so this view keeps the plan held*"
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
    It 'never offers F1 beside a Frontline Cloud PC: Microsoft 365 E3 with an unused mailbox goes to F3' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E3', $script:rsFrontlinePc) -Mail 0 -Chats 12 -Set @{ MailboxSizeMB = 1 })
        $run.View.TargetTier | Should -BeExactly 'F3'
    }
    It 'control: without a Cloud PC the view is as before: <Name>' -ForEach @(
        @{ Name = 'Microsoft 365 E5, small mailbox'; Skus = @('SPE_E5'); Set = @{}; Tier = 'F3'; Committed = 623.40d; Opportunity = 635.04d }
        @{ Name = 'Microsoft 365 E3, small mailbox'; Skus = @('SPE_E3'); Set = @{}; Tier = 'F3'; Committed = 366.96d; Opportunity = 378.60d }
        @{ Name = 'Microsoft 365 E3, mailbox of 3,000 MB'; Skus = @('SPE_E3'); Set = @{ MailboxSizeMB = 3000 }; Tier = 'E1'; Committed = 371.64d; Opportunity = 405.48d }
    ) {
        $run = Get-RsRun (New-RsSeat -Skus $Skus -PhoneOff -Set $Set) -QuietPhone
        $run.View.TargetTier | Should -BeExactly $Tier
        $run.View.BlockCodes | Should -Not -Contain 'CLOUD_PC_PLAN'
        Assert-RsTotals $run -Opportunity $Opportunity -Committed $Committed -Additional ($Opportunity - $Committed)
    }
    It 'keeps the floor for a suite that does not supply the prerequisites, and counts what card 080 booked, on an export that does not name the plan: Office 365 E5' {
        # Office 365 E5 has none of the prerequisites, so no lower Office 365 plan takes them away. Card 080 proposes Microsoft 365 E3 at EUR 45.84.
        $run = Get-RsRun (New-RsSeat -Skus @('ENTERPRISEPREMIUM', $script:rsCloudPc) -PhoneOff) -QuietPhone -Drop 'Booked Move Plans'
        $card = Get-RsCard $run 'FRONTLINE'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 45.84d
        $run.View.TargetTier | Should -BeExactly 'F3'
        $run.View.BlockCodes | Should -Contain 'VDI_OR_CLOUD_PC'
        $run.View.BlockCodes | Should -Not -Contain 'CLOUD_PC_PLAN'
        Assert-RsTotals $run -Opportunity 449.88d -Committed 45.84d -Additional 404.04d
    }
    It 'control: a Frontline F3 plan beside a Cloud PC is not this rule''s to keep: Microsoft 365 F3' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_F1', $script:rsCloudPc, 'WIN10_VDA_E3') -Mail 0 -Chats 12 -Set @{ MailboxSizeMB = 1 })
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_F1'
        $run.View.BlockCodes | Should -Not -Contain 'CLOUD_PC_PLAN'
        $run.View.BlockCodes | Should -Contain 'VDI_OR_CLOUD_PC'
        $run.View.FloorTier | Should -BeExactly 'F3'
    }
    It 'control: plans below Microsoft 365 E3 and the business plans keep their rule: <Name>' -ForEach @(
        @{ Name = 'Office 365 E1 goes to Office 365 F3'; Skus = @('STANDARDPACK', 'CPC_E_2C_8GB_128GB'); Sku = 'Office_365_F3_EEA_(no_Teams)' }
        @{ Name = 'Business Premium stays'; Skus = @('SPB', 'CPC_E_2C_8GB_128GB'); Sku = 'Microsoft_365_Business_Premium_(no_Teams)' }
    ) {
        $run = Get-RsRun (New-RsSeat -Skus $Skus)
        $run.View.TargetBaseSku | Should -BeExactly $Sku
        $run.View.BlockCodes | Should -Contain 'VDI_OR_CLOUD_PC'
        $run.View.BlockCodes | Should -Not -Contain 'CLOUD_PC_PLAN'
    }
}

Describe 'The captured amount of a Frontline move is never more than the card booked' {
    BeforeAll {
        # Microsoft 365 E5 without a Cloud PC: card 080 books the move to Microsoft 365 F3 at EUR 623.40, and the view agrees on the plan.
        # On an export that does not name the plan. One that does holds the whole move to the booked amount and leaves no rest (below).
        function script:Get-RsCapRun { param([hashtable]$Cells = @{}, [string[]]$Drop = @())
            return Get-RsRun (New-RsSeat -Skus @('SPE_E5') -PhoneOff) -QuietPhone -Cells $Cells -Drop (@('Booked Move Plans') + $Drop)
        }
    }
    It 'control: the whole base move is captured where the card booked all of it' {
        $run = Get-RsCapRun
        Assert-RsTotals $run -Opportunity 635.04d -Committed 623.40d -Additional 11.64d
        $run.View.Evidence | Should -Not -BeLike '*booked less than this base move*'
        $run.View.Divergence | Should -BeFalse
    }
    It 'captures no more than the row says the card booked, and shows the rest as additional' {
        $run = Get-RsCapRun -Cells @{ 'Savings Breakdown' = 'FRONTLINE=256.44'; 'Estimated Annual Savings (EUR)' = '256.44' }
        Assert-RsTotals $run -Opportunity 635.04d -Committed 256.44d -Additional 378.60d
        $run.View.TargetTier | Should -BeExactly 'F3'
        $run.View.Evidence | Should -BeLike '*booked less than this base move and may name another plan -- only what it booked counts as captured*'
        $run.View.Divergence | Should -BeTrue -Because 'which plan applies is for a reviewer'
        $run.View.DivergenceNote | Should -BeLike 'The plan package booked less than this base move*'
        $run.View.Confidence | Should -BeExactly 'Review'
    }
    It 'holds the archive rescue to what it booked as well' {
        $seat = New-RsSeat -Skus @('SPE_E5', $script:rsCloudPc) -PhoneOff -Set @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 60000 }
        $run = Get-RsRun $seat -QuietPhone -Cells @{ 'Savings Breakdown' = 'FRONTLINE_RESCUE=100.00'; 'Estimated Annual Savings (EUR)' = '100.00' }
        ([decimal]$run.Totals.CommittedAnnualEUR) | Should -Be 100d
        ([decimal]$run.Totals.CommittedAnnualEUR + [decimal]$run.Totals.AdditionalAnnualEUR) | Should -Be ([decimal]$run.Totals.OpportunityAnnualEUR)
    }
    It 'adds up two entries of the same tag' {
        $run = Get-RsCapRun -Cells @{ 'Savings Breakdown' = 'FRONTLINE=100.00;PBI_PRO_WASTE=50.00;FRONTLINE=20.00'; 'Estimated Annual Savings (EUR)' = '170.00' }
        ([decimal]$run.Totals.CommittedAnnualEUR) | Should -Be 120d
    }
    It 'leaves the amount alone where the card booked more than the base move' {
        $run = Get-RsCapRun -Cells @{ 'Savings Breakdown' = 'FRONTLINE=700.00'; 'Estimated Annual Savings (EUR)' = '700.00' }
        Assert-RsTotals $run -Opportunity 635.04d -Committed 623.40d -Additional 11.64d
    }
    It 'captures nothing where the row has the column and books no amount for the Frontline tag' {
        # The plan files the row under FRONTLINE (no tag of the row earns the amount), and the card itself booked nothing.
        $run = Get-RsCapRun -Cells @{ 'Savings Breakdown' = 'PBI_PRO_WASTE=50.00'; 'Estimated Annual Savings (EUR)' = '50.00' }
        Assert-RsTotals $run -Opportunity 635.04d -Committed 0d -Additional 635.04d
        $run.View.Evidence | Should -BeLike '*review before acting*'
        $run.View.Confidence | Should -BeExactly 'Review'
    }
    It 'leaves an export without the column as it was' {
        Assert-RsTotals (Get-RsCapRun -Drop 'Savings Breakdown') -Opportunity 635.04d -Committed 623.40d -Additional 11.64d
    }
    It 'applies to the two Frontline tags of card 080 only: card 255 keeps its figure' {
        # Microsoft 365 E3 with a mailbox of 3,000 MB and recorded web use: card 255 books the move to Office 365 E1.
        $seat = New-RsSeat -Skus @('SPE_E3') -Set @{ MailboxSizeMB = 3000 }
        $run = Get-RsRun $seat
        $booked = [decimal]$run.Totals.CommittedAnnualEUR
        $booked | Should -BeGreaterThan 0 -Because 'the control of this test is a booked move to Office 365 E1'
        $less = Get-RsRun $seat -Cells @{ 'Savings Breakdown' = 'E3_TO_E1=10.00' }
        ([decimal]$less.Totals.CommittedAnnualEUR) | Should -Be $booked
    }
}

Describe 'The plan page words every reason the view can give' {
    BeforeAll {
        $script:rsHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)
        # Every block code the model can write: the codes it adds by name, the two disclosure codes and the keys of its two fact tables.
        $source = Get-Content -LiteralPath (Join-Path $script:rsRoot 'modules\TargetLicense.psm1') -Raw
        $named = @([regex]::Matches($source, "(?:\`$codes\.Add\(|BlockCodes\) \+ |\`$flCodes \+ |\bCode\s*=\s*)'([A-Z][A-Z0-9_]+)'") | ForEach-Object { $_.Groups[1].Value })
        $tabled = @(InModuleScope TargetLicense { @($script:TlF1BlockFacts.Keys) + @($script:TlHoldBlockFacts.Keys) + @($script:TlCloudPcE3Facts.Keys) })
        $script:rsAllCodes = @($named + $tabled | Sort-Object -Unique)
        function script:Get-RsProse { param([string[]]$Codes)
            $page = Get-Content -LiteralPath (Join-Path $script:rsRoot 'postprocess\M365-RemediationPlan.ps1') -Raw -Encoding UTF8
            $function = [regex]::Match($page, 'function rsBlockCodeProse\([\s\S]*?\r?\n\}')
            if (-not $function.Success) { throw 'rsBlockCodeProse was not found in the plan page' }
            $js = $function.Value + "`nconsole.log(JSON.stringify($(ConvertTo-Json -InputObject @($Codes) -Compress).map(rsBlockCodeProse)));"
            $file = Join-Path $TestDrive 'rs-block-prose.js'
            [System.IO.File]::WriteAllText($file, $js, [System.Text.UTF8Encoding]::new($false))
            $out = (& node $file | Out-String)
            if ($LASTEXITCODE -ne 0) { throw 'node could not run rsBlockCodeProse' }
            return , @($out | ConvertFrom-Json)
        }
    }
    It 'finds the codes of this change among those the model writes' {
        $script:rsAllCodes.Count | Should -BeGreaterOrEqual 24
        foreach ($code in 'F3_TO_F1_HELD', 'F3_TO_F1_NOT_PROPOSED', 'F3_TO_F1_UNKNOWN', 'CLOUD_PC_PLAN', 'CLOUD_PC_E3_NOT_BOOKED', 'CLOUD_PC_E3_UNKNOWN', 'VDI_OR_CLOUD_PC', 'AVD_RIGHTS', 'RECENT_COPILOT_USE', 'TELEPHONE_SERVICE', 'LITIGATION_HOLD', 'INTUNE_ENTITLEMENT', 'RISK_CA_P2') {
            $script:rsAllCodes | Should -Contain $code
        }
    }
    It 'has a sentence of its own for every code, never the fallback' -Skip:(-not (Get-Command node -ErrorAction SilentlyContinue)) {
        $prose = Get-RsProse -Codes (@($script:rsAllCodes) + 'NO_SUCH_CODE')
        $prose.Count | Should -Be ($script:rsAllCodes.Count + 1)
        $fallback = $prose[-1]
        $fallback | Should -Not -BeNullOrEmpty
        for ($i = 0; $i -lt $script:rsAllCodes.Count; $i++) { $prose[$i] | Should -Not -Be $fallback -Because "$($script:rsAllCodes[$i]) needs its own words" }
    }
    It 'says <Says> for <Code>' -Skip:(-not (Get-Command node -ErrorAction SilentlyContinue)) -ForEach @(
        @{ Code = 'F3_TO_F1_HELD'; Says = 'is held for review, so F1 is not offered' }
        @{ Code = 'F3_TO_F1_NOT_PROPOSED'; Says = 'the assessment books no move to Microsoft 365 F1 for this account' }
        @{ Code = 'F3_TO_F1_UNKNOWN'; Says = 'this export does not show whether the assessment proposes Microsoft 365 F1' }
        @{ Code = 'CLOUD_PC_PLAN'; Says = 'for the Windows 365 Cloud PC this account holds, this view considers no plan below Microsoft 365 E3' }
        @{ Code = 'CLOUD_PC_E3_NOT_BOOKED'; Says = 'this export shows no amount booked under a Frontline Right-Sizing finding for this account, which holds a Windows 365 Cloud PC' }
        @{ Code = 'CLOUD_PC_E3_UNKNOWN'; Says = 'this export has no column with the amount booked per finding, so this view cannot read what a Frontline Right-Sizing finding booked for this account, which holds a Windows 365 Cloud PC' }
    ) {
        (Get-RsProse -Codes $Code)[0] | Should -BeLike "*$Says*"
    }
    It 'names no plan a finding books in the words for a Cloud PC, on the page and in the model: the export does not carry it' -Skip:(-not (Get-Command node -ErrorAction SilentlyContinue)) {
        $codes = 'CLOUD_PC_PLAN', 'CLOUD_PC_E3_NOT_BOOKED', 'CLOUD_PC_E3_UNKNOWN'
        $facts = @(InModuleScope TargetLicense { @($script:TlCloudPcKeptFact, $script:TlCloudPcLiftFact) + @($script:TlCloudPcE3Facts.Values) })
        $facts.Count | Should -Be 4
        $page = Get-RsProse -Codes $codes
        $page.Count | Should -Be 3
        foreach ($sentence in @($page) + $facts) {
            $sentence | Should -Not -BeNullOrEmpty
            $sentence | Should -Not -Match 'the assessment books|books (no|a) move to'
        }
        $keptPage = Get-RsProse -Codes 'CLOUD_PC_E3_NOT_BOOKED', 'CLOUD_PC_E3_UNKNOWN'
        $kept = @($keptPage) + @(InModuleScope TargetLicense { @($script:TlCloudPcE3Facts.Values) })
        $kept.Count | Should -Be 4
        foreach ($sentence in $kept) { $sentence | Should -Not -Match 'the Frontline Right-Sizing finding|finding books no' -Because 'a finding can name a move at EUR 0, or not be on the row at all' }
    }
}

Describe 'Reviewed wording follows the selected plan and the assignments that stay' {
    BeforeAll {
        Import-Module "$PSScriptRoot/../modules/AssessmentText.psm1" -DisableNameChecking
        function Get-ReviewedSeatText($Seat) {
            $Seat.Tenant.IncludeAssessmentText = $true
            $run = Get-RsRun $Seat -QuietPhone
            $evidence = New-LoaPresentationEvidence -Tenant $Seat.Tenant -Inventory $Seat.Inventory -SharePointLoaded $true
            # Presentation consumes the typed row before any culture-specific CSV conversion.
            $row = Build-UserRow -Context $Seat.Ctx -Recommendations $run.Recs -PrimaryCategory (Get-PrimaryCategory -Results $run.Recs) -SkuInventoryData $Seat.Inventory
            New-LoaAssessmentPresentation -Context $Seat.Ctx -Recommendations $run.Recs -Row $row -Evidence $evidence
        }
    }

    It 'names the selected Cloud PC plan for <Edition>, archive <Archive>' -ForEach @(
        @{ Edition = 'Enterprise'; Archive = $false }
        @{ Edition = 'Frontline'; Archive = $false }
        @{ Edition = 'Enterprise'; Archive = $true }
        @{ Edition = 'Frontline'; Archive = $true }
        @{ Edition = 'Enterprise without Teams'; Archive = $false }
        @{ Edition = 'Enterprise without Teams'; Archive = $true }
    ) {
        $pc = if ($Edition -eq 'Frontline') { $script:rsFrontlinePc } else { $script:rsCloudPc }
        $source = if ($Edition -like '*without Teams') { 'Microsoft_365_E5_(no_Teams)' } else { 'SPE_E5' }
        $target = if ($Edition -like '*without Teams') { 'Microsoft 365 E3 (no Teams)' } else { 'Microsoft 365 E3' }
        $set = if ($Archive) { @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 60000 } } else { @{} }
        $text = Get-ReviewedSeatText (New-RsSeat -Skus @($source, $pc) -PhoneOff -Set $set)
        $text.Summary | Should -BeLike "*Consider $target *Cloud PC*"
        $text.Summary | Should -BeLike "*annual estimate applies to the move to $target*"
        $text.Summary | Should -Not -Match 'Frontline option|alternative plan|required add-ons|SPE_E3'
        if ($Archive) { $text.Summary | Should -BeLike '*60,000 MB*' }
        if ($source -eq 'SPE_E5') { $text.Summary | Should -Not -Match 'E3 \(no Teams\)' }
    }

    It 'keeps the existing F3 distinct from the archive purchase and the separate E3 comparison' {
        $set = @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 60000 }
        $text = Get-ReviewedSeatText (New-RsSeat -Skus @('SPE_E5', $script:rsCloudPc, 'SPE_F1') -PhoneOff -Set $set)
        foreach ($part in $text.Summary, $text.Details) {
            $part | Should -BeLike '*Office 365 E1*'
            $part | Should -BeLike '*Microsoft 365 F3*Cloud PC*'
            $part | Should -Not -Match 'SPE_F1|STANDARDPACK'
        }
        $text.Summary | Should -BeLike '*Exchange Online Archiving*'
        $text.Summary | Should -Not -Match 'Microsoft 365 E3'
    }

    It 'does not infer a Cloud PC dependency from a second suite alone' {
        $text = Get-ReviewedSeatText (New-RsSeat -Skus @('SPE_E5','SPE_F1') -PhoneOff -Set @{
            HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 60000
        })
        $text.Summary | Should -BeLike '*Office 365 E1*'
        $text.Summary | Should -Not -Match 'Cloud PC'
    }

    It 'names the frontline compliance add-on that keeps the archive, not an archiving add-on the account does not hold (Microsoft 365 F3 at 3.00 a month)' {
        $prices = $script:rsSku.MonthlyPrices; $saved = $prices['SPE_F1']
        try {
            $prices['SPE_F1'] = [decimal]3.00
            $text = Get-ReviewedSeatText (New-RsSeat -Skus @('SPE_E5', 'SPE_F1', 'SPE_F5_COMP', $script:rsCloudPc) -PhoneOff -Set @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 60000 })
            $text.Summary | Should -BeLike '*Consider Microsoft 365 F3 with the existing Microsoft 365 F5 Compliance Add-on if it meets*'
            $text.Summary | Should -Not -BeLike '*Online Archiving*'
        } finally { $prices['SPE_F1'] = $saved }
    }

    It 'names the existing Cloud PC coverage for <Case>' -ForEach @(
        @{ Case = 'split providers'; Extra = @('EMS','WIN10_VDA_E3'); Names = @('Enterprise Mobility + Security E3','Windows 10/11 Enterprise E3') }
        @{ Case = 'a redundant identity add-on'; Extra = @('SPE_F1','AAD_PREMIUM_P2'); Names = @('Microsoft 365 F3') }
        @{ Case = 'a retained archive add-on'; Extra = @('SPE_F1','EXCHANGEARCHIVE_ADDON'); Names = @('Microsoft 365 F3','existing Exchange Online Archiving') }
    ) {
        $seat = New-RsSeat -Skus (@('SPE_E5',$script:rsCloudPc) + $Extra) -PhoneOff -Set @{
            HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 60000
        }
        # Isolate the source card. In a combined run the duplicate card can already claim EMS or the archiving add-on.
        $seat.Tenant.IncludeAssessmentText = $true
        # Through the engine: a card loaded and called from this file no longer finds the type [UserContext] once the process has
        # parsed some 1,000 other scripts, as a CI shard does.
        $frontline = @($script:rsScenarios | Where-Object { $_.Tag -eq 'FRONTLINE' })
        Reset-ScenarioErrorTotal
        $cards = @(Invoke-Scenarios -Scenarios $frontline -Context $seat.Ctx -TenantContext $seat.Tenant)
        Get-ScenarioErrorTotal | Should -Be 0
        $cards.Count | Should -Be 1
        $card = $cards[0]
        $card.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
        $row = Build-UserRow -Context $seat.Ctx -Recommendations @($card) -PrimaryCategory $card.Category -SkuInventoryData $seat.Inventory
        $text = New-LoaAssessmentPresentation -Context $seat.Ctx -Recommendations @($card) -Row $row
        foreach ($name in $Names) { $text.Summary | Should -BeLike "*$name*" }
        $text.Summary | Should -Not -Match 'Entra ID P2|SPE_F1|WIN10_VDA_E3'
    }

    It 'does not count the EMS license already claimed by a duplicate finding as retained' {
        $seat = New-RsSeat -Skus @('SPE_E5',$script:rsCloudPc,'EMS','WIN10_VDA_E3') -PhoneOff -Set @{
            HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 60000
        }
        $text = Get-ReviewedSeatText $seat
        $text.Summary | Should -BeLike '*Consider Microsoft 365 E3 *Cloud PC*'
        $text.Summary | Should -Not -Match 'continued use of Enterprise Mobility'
    }

    It 'keeps held and legacy Cloud PC recommendations free of new advice, archive <_>' -ForEach $false,$true {
        $set = if ($_) { @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 60000 } } else { @{} }
        $seat = New-RsSeat -Skus @('SPE_E5',$script:rsCloudPc) -PhoneOff -Set $set
        $card = @((Get-RsRun $seat -QuietPhone).Recs | Where-Object Tag -in 'FRONTLINE','FRONTLINE_RESCUE')
        $card.Count | Should -Be 1
        $card[0].Metadata.Presentation | Should -BeNullOrEmpty
        $seat.Tenant.ExoConnected = $false
        $text = Get-ReviewedSeatText $seat
        $text.Summary | Should -Match 'hold|retention'
        $text.Summary | Should -Not -Match 'Microsoft 365 E3|annual estimate applies'
    }

    It 'does not promote a plan held for phone service, archive <_>' -ForEach $false,$true {
        $set = if ($_) { @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 60000 } } else { @{} }
        $text = Get-ReviewedSeatText (New-RsSeat -Skus @('SPE_E5',$script:rsCloudPc) -Set $set)
        $text.Summary | Should -Match 'phone|calling'
        $text.Summary | Should -Not -Match 'Consider Microsoft 365 E3|annual estimate applies|Frontline option'
    }

    It 'uses the verified assignments for <Case>' -ForEach @(
        @{ Case = 'two providers'; Groups = @('One','Two'); Joint = $true }
        @{ Case = 'two providers with the same name'; Groups = @('One','One'); Joint = $true }
        @{ Case = 'a single provider beside unrelated groups'; Groups = @('One'); Joint = $false }
        @{ Case = 'two independent assignments'; Groups = @('One'); Joint = $false; Second = $true }
        @{ Case = 'one joint and one independent assignment'; Groups = @('One','Two'); Joint = $true; Second = $true }
        @{ Case = 'missing provider map'; Groups = @(); Joint = $false }
    ) {
        $seat = New-RsSeat -Skus @('SPE_E3') -PhoneOff -Set @{ UsesDesktop = $true }
        $seat.Ctx.RemovableDirectPartNums.Add('SPE_E3')
        $seat.Ctx.RemovableDirectSkus = 'Microsoft 365 E3'
        $seat.Ctx.RemovableDirectGroupsBySku = if ($Groups.Count) { @{ SPE_E3 = $Groups; Other = @('Other A','Other B') } }
        if ($Second) {
            $seat.Ctx.RemovableDirectPartNums.Add('POWER_BI_PRO')
            $seat.Ctx.RemovableDirectSkus += '; Power BI Pro'
            $seat.Ctx.RemovableDirectGroupsBySku.POWER_BI_PRO = @('Three')
        }
        $text = Get-ReviewedSeatText $seat
        $text.Summary | Should -BeLike '*Microsoft 365 E3*does not reduce license spend*'
        if ($Joint) {
            $text.Summary | Should -Match 'group assignments together'
            if ($Second) { $text.Summary | Should -Match 'redundant direct assignments\.' }
            else { $text.Summary | Should -Match 'redundant direct assignment\.' }
            $text.Summary | Should -Not -Match 'the group assignment\b'
        } else {
            $text.Summary | Should -Match 'the group assignment\b'
        }
    }
}

# Register item 37. Microsoft lists the same 100 GB mailbox for Microsoft 365 E3 and E5, and both carry Exchange Online (Plan 2)
# (learn.microsoft.com/office365/servicedescriptions/exchange-online-service-description/exchange-online-limits, read 2026-12-30).
Describe 'The view does not withhold a move for the mailbox size where both plans carry the same Exchange plan' {
    It 'shows Microsoft 365 E3 from E5 as card 080 books it, with a mailbox of <Size> MB' -ForEach @(
        @{ Size = 40000 }, @{ Size = 46081 }, @{ Size = 60000 }, @{ Size = 95000 }, @{ Size = 110000 }
    ) {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E5', $script:rsCloudPc) -PhoneOff -Set @{ MailboxSizeMB = $Size }) -QuietPhone
        $card = Get-RsCard $run 'FRONTLINE'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 256.44d
        $run.View.TargetTier | Should -BeExactly 'E3'
        $run.View.Blocked | Should -BeFalse
        $run.View.BlockCodes | Should -Not -Contain 'MAILBOX_QUOTA'
        Assert-RsTotals $run -Opportunity 295.32d -Committed 256.44d -Additional 38.88d
    }
    It 'still withholds <To> from <From> for a mailbox of <Size> MB' -ForEach @(
        @{ From = 'E5'; To = 'E1'; Size = 46081; Sku = 'SPE_E5' }
        @{ From = 'E3'; To = 'E1'; Size = 46081; Sku = 'SPE_E3' }
        @{ From = 'E3'; To = 'F3'; Size = 2049; Sku = 'SPE_E3' }
        @{ From = 'BusinessPremium'; To = 'BusinessStandard'; Size = 92161; Sku = 'SPB' }
    ) {
        $row = [pscustomobject]@{ 'Assigned Licenses' = $Sku; 'Mailbox Size (MB)' = "$Size" }
        $below = [pscustomobject]@{ 'Assigned Licenses' = $Sku; 'Mailbox Size (MB)' = "$($Size - 1)" }
        $codes = InModuleScope TargetLicense -Parameters @{ rows = @($row, $below); from = $From; to = $To; base = $Sku; sd = $script:rsSku } {
            foreach ($r in $rows) { ,@((Get-TargetLicenseBlockers -UserRow $r -CandidateTier $to -CurrentTier $from -Family 'Enterprise' -CurrentBaseSku $base -SkuData $sd).Codes) }
        }
        $codes[0] | Should -Contain 'MAILBOX_QUOTA'
        $codes[1] | Should -Not -Contain 'MAILBOX_QUOTA' -Because 'the control is one MB less'
    }
    It 'asks the question as before where the catalogue does not show the Exchange plan of <Missing>' -ForEach @(@{ Missing = 'SPE_E5' }, @{ Missing = 'SPE_E3' }) {
        $sku = Get-RsSkuWithoutExchange $Missing
        $row = [pscustomobject]@{ 'Assigned Licenses' = 'SPE_E5'; 'Mailbox Size (MB)' = '60000' }
        $codes = InModuleScope TargetLicense -Parameters @{ r = $row; sd = $sku } {
            @((Get-TargetLicenseBlockers -UserRow $r -CandidateTier 'E3' -CurrentTier 'E5' -Family 'Enterprise' -CurrentBaseSku 'SPE_E5' -SkuData $sd).Codes)
        }
        $codes | Should -Contain 'MAILBOX_QUOTA'
    }
    It 'asks the question as before, without an error, where the catalogue has no license contents at all' {
        $sku = $script:rsSku.Clone()
        $sku.Remove('SuiteIncludes')
        $row = [pscustomobject]@{ 'Assigned Licenses' = 'SPE_E5'; 'Mailbox Size (MB)' = '60000' }
        $codes = InModuleScope TargetLicense -Parameters @{ r = $row; sd = $sku } {
            @((Get-TargetLicenseBlockers -UserRow $r -CandidateTier 'E3' -CurrentTier 'E5' -Family 'Enterprise' -CurrentBaseSku 'SPE_E5' -SkuData $sd).Codes)
        }
        $codes | Should -Contain 'MAILBOX_QUOTA'
    }
}

# Register item 39 (owner, 2026-12-30). The plan files a row under one card. Where that card is another one (a duplicate license), the move's
# own card can still have booked its amount, and the package total holds it: the view counts it as captured, up to that amount.
Describe 'The view counts a move as captured where its own card booked it behind another card' {
    BeforeAll {
        $script:rsUnpackaged = '*does not yet package as a remediation action*'
        # The first run of a pair without its extra license, for the amounts the pair has to agree on.
        function script:Get-RsCells([string]$Tags, [string]$Breakdown, [string]$Savings) {
            @{ 'All Tags' = $Tags; 'Savings Breakdown' = $Breakdown; 'Estimated Annual Savings (EUR)' = $Savings }
        }
        function script:New-RsPlainE3 { New-RsSeat -Skus @('SPE_E3') -Set @{ MailboxSizeMB = 3000 } }
    }
    It 'counts it: <Name>' -ForEach @(
        @{ Name = 'Microsoft 365 E3 beside Entra ID P1 and Enterprise Mobility + Security E3'; Skus = @('SPE_E3', 'EMS', 'AAD_PREMIUM'); Booked = 371.64d; Committed = 371.64d; Additional = 33.84d; Row = 448.56d }
        @{ Name = 'Office 365 E3 beside Exchange Online Plan 1'; Skus = @('ENTERPRISEPACK', 'EXCHANGESTANDARD'); Booked = 226.56d; Committed = 226.56d; Additional = 33.84d; Row = 268.56d }
    ) {
        $run = Get-RsRun (New-RsSeat -Skus $Skus -Set @{ MailboxSizeMB = 3000 })
        (Get-RsCard $run 'DUPLICATE')[0].Savings | Should -BeGreaterThan 0
        (Get-RsCard $run 'E3_TO_E1')[0].Savings | Should -Be $Booked
        $packages = @($run.Plan.Phases.Packages | Where-Object { $_ })
        @($packages | ForEach-Object { $_.Tags }) | Should -Contain 'DUPLICATE' -Because 'the control is a row filed under the other card'
        @($packages | ForEach-Object { $_.Tags }) | Should -Not -Contain 'E3_TO_E1'
        [math]::Round([decimal]($packages | Measure-Object -Property SavingsEUR -Sum).Sum, 2) | Should -Be $Row -Because 'the package total holds the move'
        $run.View.Realization | Should -BeExactly 'Committed'
        $run.View.Evidence | Should -Not -BeLike $script:rsUnpackaged
        Assert-RsTotals $run -Opportunity ($Committed + $Additional) -Committed $Committed -Additional $Additional
        $alone = Get-RsRun (New-RsSeat -Skus @($Skus[0]) -Set @{ MailboxSizeMB = 3000 })
        [decimal]$alone.Totals.CommittedAnnualEUR | Should -Be $Committed -Because 'the other license does not change the move'
    }
    It 'counts the move of card 255 for a mail-only account on E3 without Teams' {
        $run = Get-RsRun (New-RsSeat -Skus @('Microsoft_365_E3_(no_Teams)', 'EMS', 'AAD_PREMIUM') -Set @{ UsesWeb = $false; WebApps = [string[]]@(); TeamsTotal = 0; TeamsUsesWeb = $false })
        $run.Csv.'Savings Breakdown' | Should -Match '^DUPLICATE=[\d.]+;'
        Assert-RsTotals $run -Opportunity 339.72d -Committed 339.72d -Additional 0d
    }
    It 'counts no more than the card booked: <Name>' -ForEach @(
        @{ Name = 'less than the move is worth'; Breakdown = 'DUPLICATE=76.92;E3_TO_E1=120.00'; Savings = '196.92'; Committed = 120d }
        @{ Name = 'the row total leaves only part of it'; Breakdown = 'DUPLICATE=300.00;E3_TO_E1=371.64'; Savings = '476.04'; Committed = 176.04d; ByTotal = $true }
        @{ Name = 'a third card has its own part'; Breakdown = 'DUPLICATE=76.92;PBI_SHELFWARE=100.00;E3_TO_E1=371.64'; Savings = '400.00'; Committed = 223.08d; ByTotal = $true }
        @{ Name = 'two cards share the tag of the move'; Breakdown = 'DUPLICATE=76.92;E3_TO_E1=60.00;E3_TO_E1=60.00'; Savings = '196.92'; Committed = 120d }
        @{ Name = 'the row total is above what the cards name'; Breakdown = 'DUPLICATE=76.92;E3_TO_E1=120.00'; Savings = '300.00'; Committed = 120d }
    ) {
        $run = Get-RsRun (New-RsPlainE3) -Cells (Get-RsCells 'DUPLICATE; PBI_SHELFWARE; E3_TO_E1' $Breakdown $Savings)
        Assert-RsTotals $run -Opportunity 405.48d -Committed $Committed -Additional (405.48d - $Committed)
        $run.View.Confidence | Should -BeExactly 'Review'
        $run.View.Divergence | Should -BeTrue
        $byCard = 'The card for this move booked less than this base move and may name another plan -- only what it booked counts as captured; review which plan applies.'
        $byRow = 'The booked savings on this account leave only part of this base move -- only that part counts as captured; review which plan applies.'
        $said, $notSaid = if ($ByTotal) { $byRow, $byCard } else { $byCard, $byRow }
        $run.View.Evidence | Should -BeLike "*$said*"
        $run.View.Evidence | Should -Not -BeLike "*$notSaid*"
        $run.View.DivergenceNote | Should -BeExactly $said
        $run.View.Evidence | Should -Not -BeLike '*The package the plan files this account under booked less*'
    }
    It 'reads the move whose tag the row carries, not another one the amounts name' {
        $run = Get-RsRun (New-RsPlainE3) -Cells (Get-RsCells 'DUPLICATE; EXO_ONLY_DOWNGRADE' 'DUPLICATE=76.92;E3_TO_E1=20.00;EXO_ONLY_DOWNGRADE=380.00' '476.92')
        Assert-RsTotals $run -Opportunity 405.48d -Committed 371.64d -Additional 33.84d
    }
    It 'counts nothing: <Name>' -ForEach @(
        @{ Name = 'the card of the move booked nothing'; Tags = 'DUPLICATE; E3_TO_E1'; Breakdown = 'DUPLICATE=76.92'; Savings = '76.92' }
        @{ Name = 'another card already takes the whole row'; Tags = 'DUPLICATE; E3_TO_E1'; Breakdown = 'DUPLICATE=476.04;E3_TO_E1=371.64'; Savings = '476.04' }
        @{ Name = 'the amount belongs to a tag the row does not carry'; Tags = 'DUPLICATE'; Breakdown = 'DUPLICATE=76.92;E3_TO_E1=371.64'; Savings = '448.56' }
        @{ Name = 'the plan moves the account to a larger suite'; Tags = 'SUITE_INVERSION; E3_TO_E1'; Breakdown = 'SUITE_INVERSION=76.92;E3_TO_E1=371.64'; Savings = '448.56' }
        @{ Name = 'a larger suite booked as well, behind the duplicate'; Tags = 'DUPLICATE; E5_CONSOLIDATION; E3_TO_E1'; Breakdown = 'DUPLICATE=76.92;E5_CONSOLIDATION=20.00;E3_TO_E1=371.64'; Savings = '468.56' }
    ) {
        $run = Get-RsRun (New-RsPlainE3) -Cells (Get-RsCells $Tags $Breakdown $Savings)
        Assert-RsTotals $run -Opportunity 405.48d -Committed 0d -Additional 405.48d
        $run.View.Realization | Should -BeExactly 'Additional'
        $run.View.Evidence | Should -BeLike $script:rsUnpackaged
    }
    It 'still counts the move beside a card for a larger suite that booked nothing' {
        $run = Get-RsRun (New-RsPlainE3) -Cells (Get-RsCells 'DUPLICATE; E5_CONSOLIDATION; E3_TO_E1' 'DUPLICATE=76.92;E3_TO_E1=371.64' '448.56')
        Assert-RsTotals $run -Opportunity 405.48d -Committed 371.64d -Additional 33.84d
    }
    It 'counts nothing on an export without the Savings Breakdown column' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E3', 'EMS', 'AAD_PREMIUM') -Set @{ MailboxSizeMB = 3000 }) -Drop 'Savings Breakdown'
        Assert-RsTotals $run -Opportunity 405.48d -Committed 0d -Additional 405.48d
    }
    It 'keeps the ceiling for a move to Exchange Online alone: booked <Booked>' -ForEach @(
        @{ Booked = '100.00'; Savings = '176.92'; Committed = 100d; Note = 'the base view books only the amount captured for that move.' }
        @{ Booked = '380.00'; Savings = '456.92'; Committed = 371.64d; Note = 'the base view books only the conservative ladder E1 delta.' }
    ) {
        $run = Get-RsRun (New-RsPlainE3) -Cells (Get-RsCells 'DUPLICATE; EXO_ONLY_DOWNGRADE' "DUPLICATE=76.92;EXO_ONLY_DOWNGRADE=$Booked" $Savings)
        Assert-RsTotals $run -Opportunity 405.48d -Committed $Committed -Additional (405.48d - $Committed)
        $run.View.DivergenceNote | Should -BeExactly "Plan package moves this user off-ladder to standalone Exchange; $Note"
    }
    It 'leaves a row filed under the move itself as it was: the ceiling applies behind another card only' {
        $run = Get-RsRun (New-RsPlainE3) -Cells (Get-RsCells 'E3_TO_E1; DUPLICATE' 'E3_TO_E1=120.00;DUPLICATE=76.92' '196.92')
        Assert-RsTotals $run -Opportunity 405.48d -Committed 371.64d -Additional 33.84d
    }
}

# Register items 71, 22 and 34 (owner, 2027-01-01): the plan a booked finding names and the shared computer activation reading are on the row, and
# an account on a plan without Teams keeps that edition where another license supplies Teams.
Describe 'The export names the plan each booked move goes to, and the shared computer activation reading' {
    BeforeAll {
        $script:rsIdle = @{ UsesWeb = $false; WebApps = [string[]]@(); TeamsTotal = 0; TeamsUsesWeb = $false }
        function script:New-RsRec { param([string]$Tag, [decimal]$Savings, [hashtable]$Metadata = @{})
            $rec = [Recommendation]::new(); $rec.Tag = $Tag; $rec.Category = 'Test'; $rec.Text = 'Text.'; $rec.Tier = 2; $rec.Priority = 100; $rec.Savings = $Savings; $rec.Metadata = $Metadata
            return $rec
        }
        function script:Get-RsRow { param($Recs, [hashtable]$Set = @{})
            $seat = New-RsSeat -Skus @('SPE_E3') -Set $Set
            return Build-UserRow -Context $seat.Ctx -Recommendations $Recs -PrimaryCategory (Get-PrimaryCategory -Results $Recs) -SkuInventoryData $seat.Inventory
        }
    }
    It 'writes the plan of a card that books: <Name>' -ForEach @(
        @{ Name = 'card 050'; Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB'); Mail = 0; Idle = $true; Archive = $false; Cell = 'NO_ACTIVITY=SPE_E3' }
        @{ Name = 'card 080'; Skus = @('SPE_E3'); Mail = 80; Idle = $false; Archive = $false; Cell = 'FRONTLINE=SPE_F1' }
        @{ Name = 'card 080, archive rescue'; Skus = @('SPE_E3'); Mail = 80; Idle = $false; Archive = $true; Cell = 'FRONTLINE_RESCUE=STANDARDPACK' }
        @{ Name = 'card 081'; Skus = @('STANDARDPACK'); Mail = 80; Idle = $false; Archive = $false; Cell = 'FRONTLINE_DOWNGRADE=DESKLESSPACK' }
    ) {
        $set = if ($Idle) { $script:rsIdle } elseif ($Archive) { @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 60000 } } else { @{} }
        $run = Get-RsRun (New-RsSeat -Skus $Skus -PhoneOff -Mail $Mail -Set $set) -QuietPhone
        $run.Csv.'Savings Breakdown' | Should -Match ([regex]::Escape(($Cell -split '=')[0]) + '=[1-9]') -Because 'the control of this test is a booked move'
        $run.Csv.'Booked Move Plans' | Should -BeExactly $Cell
    }
    It 'names no plan for a card that books nothing, and none for a card that states none' {
        $row = Get-RsRow @((New-RsRec 'NO_ACTIVITY' 0 @{ RightSizeTargetSku = 'SPE_E3' }), (New-RsRec 'FRONTLINE' 0 @{ PlanTargetSku = 'SPE_F1' }), (New-RsRec 'DUPLICATE' 12 @{ FlaggedSkus = [string[]]@('VISIOCLIENT') }))
        $row.'Savings Breakdown' | Should -BeExactly 'DUPLICATE=12.00'
        $row.'Booked Move Plans' | Should -BeExactly ''
    }
    It 'writes one entry per booked card, in the order of the tags' {
        $row = Get-RsRow @((New-RsRec 'NO_ACTIVITY' 10 @{ RightSizeTargetSku = 'SPE_E3' }), (New-RsRec 'DUPLICATE' 12), (New-RsRec 'FRONTLINE' 20 @{ PlanTargetSku = 'SPE_F1' }))
        $row.'Booked Move Plans' | Should -BeExactly 'NO_ACTIVITY=SPE_E3;FRONTLINE=SPE_F1'
    }
    It 'writes the shared computer activation reading: <Cell>' -ForEach @(
        @{ Used = $true; Unreadable = $false; Cell = 'Used' }
        @{ Used = $true; Unreadable = $true; Cell = 'Used' }
        @{ Used = $false; Unreadable = $false; Cell = 'Not used' }
        @{ Used = $null; Unreadable = $true; Cell = 'Unreadable' }
        @{ Used = $null; Unreadable = $false; Cell = '' }
    ) {
        $row = Get-RsRow @() -Set @{ SharedComputerActivated = $Used; SharedActivationUnreadable = $Unreadable }
        $row.'Shared Computer Activation Evidence' | Should -BeExactly $Cell
    }
    It 'closes the row with the two columns' {
        $names = @((Get-RsRow @()).PSObject.Properties.Name)
        $names[-3] | Should -BeExactly 'Azure Virtual Desktop Evidence'
        $names[-2] | Should -BeExactly 'Booked Move Plans'
        $names[-1] | Should -BeExactly 'Shared Computer Activation Evidence'
    }
}

Describe 'The view shows the plan a booked finding names' {
    BeforeAll {
        $script:rsIdle = @{ UsesWeb = $false; WebApps = [string[]]@(); TeamsTotal = 0; TeamsUsesWeb = $false }
        $script:rsArchive = @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 60000 }
        $script:rsCostNote = '*less than the difference in list price, so the target figure includes the rest as a cost, not as a further saving.*'
    }
    It 'follows card 050: <Name>' -ForEach @(
        @{ Name = 'Microsoft 365 E5 with a Cloud PC'; Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB'); Booked = 256.44d; Plan = 'SPE_E3'; Tier = 'E3' }
        @{ Name = 'Microsoft 365 E5 with a Cloud PC and every prerequisite elsewhere'; Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB', 'EMS', 'WIN10_VDA_E3'); Booked = 256.44d; Plan = 'SPE_E3'; Tier = 'E3' }
        @{ Name = 'Microsoft 365 E5'; Skus = @('SPE_E5'); Booked = 628.08d; Plan = 'STANDARDPACK'; Tier = 'E1' }
        @{ Name = 'Microsoft 365 E3'; Skus = @('SPE_E3'); Booked = 371.64d; Plan = 'STANDARDPACK'; Tier = 'E1' }
    ) {
        $run = Get-RsRun (New-RsSeat -Skus $Skus -PhoneOff -Mail 0 -Set $script:rsIdle) -QuietPhone
        $card = Get-RsCard $run 'NO_ACTIVITY'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be $Booked
        $card[0].Metadata['RightSizeTargetSku'] | Should -BeExactly $Plan
        $run.View.Blocked | Should -BeFalse
        $run.View.TargetTier | Should -BeExactly $Tier
        ([decimal]$run.Totals.CommittedAnnualEUR) | Should -Be $Booked -Because 'the plan captures what the card booked'
        $base = @($run.View.Slices | Where-Object { $_.Kind -ne 'TeamsUnbundle' })
        $base.Count | Should -Be 1 -Because 'the move the card booked is not split'
        $base[0].Bucket | Should -BeExactly 'Committed'
        $base[0].RealizingTags | Should -Contain 'NO_ACTIVITY'
        $run.View.Evidence | Should -BeLike "*the assessment booked a move to $(Resolve-SkuFriendlyName $Plan) for this account, so this view follows it, in the edition without Teams. Target *" -Because 'the plan shown is another edition than the one booked'
        ([decimal]$run.Totals.CommittedAnnualEUR + [decimal]$run.Totals.AdditionalAnnualEUR) | Should -Be ([decimal]$run.Totals.OpportunityAnnualEUR)
    }
    It 'shows the archive rescue of card 080 and no more than it booked: <Name>' -ForEach @(
        @{ Name = 'Microsoft 365 E3'; Skus = @('SPE_E3'); Booked = 340.44d; Plan = 'STANDARDPACK'; Tier = 'E1'; Family = 'Enterprise' }
        @{ Name = 'Business Premium'; Skus = @('SPB'); Booked = 121.56d; Plan = 'O365_BUSINESS_ESSENTIALS'; Tier = 'BusinessBasic'; Family = 'Business' }
    ) {
        $seat = New-RsSeat -Skus $Skus -PhoneOff -Chats 20 -Set $script:rsArchive; $seat.Tenant.TenantFamily = $Family
        $run = Get-RsRun $seat -QuietPhone
        $card = Get-RsCard $run 'FRONTLINE_RESCUE'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be $Booked
        $run.View.Evidence | Should -BeLike '*so this view follows it. Target *' -Because 'the plan shown is the edition the card booked'
        $card[0].Metadata['PlanTargetSku'] | Should -BeExactly $Plan
        $run.View.Blocked | Should -BeFalse -Because 'the card answered the archive'
        $run.View.BlockCodes | Should -Not -Contain 'ARCHIVE_PRESENT'
        $run.View.TargetBaseSku | Should -BeExactly $Plan
        $run.View.TargetTier | Should -BeExactly $Tier
        $run.View.Evidence | Should -BeLike $script:rsCostNote
        Assert-RsTotals $run -Opportunity $Booked -Committed $Booked -Additional 0d
        ([decimal]$run.View.CurrentBaseMonthlyEUR - [decimal]$run.View.TargetBaseMonthlyEUR) | Should -Be ($Booked / 12) -Because 'the target figure holds the cost the card counted'
    }
    It 'counts the booked move where the plan files the account under a duplicate license' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E5') -PhoneOff -Mail 0 -Set $script:rsIdle) -QuietPhone -Cells @{
            'All Tags' = 'DUPLICATE; NO_ACTIVITY'; 'Savings Breakdown' = 'DUPLICATE=100.00;NO_ACTIVITY=628.08'; 'Estimated Annual Savings (EUR)' = '728.08' }
        $run.Csv.'Booked Move Plans' | Should -BeExactly 'NO_ACTIVITY=STANDARDPACK'
        $run.View.TargetTier | Should -BeExactly 'E1'
        ([decimal]$run.Totals.CommittedAnnualEUR) | Should -Be 628.08d -Because 'the move booked as well, behind the duplicate license'
    }
    It 'shows Office 365 E1 where the archive rescue books it beside a second suite' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E5', $script:rsCloudPc, 'SPE_F1') -PhoneOff -Chats 20 -Set $script:rsArchive) -QuietPhone
        $run.View.TargetBaseSku | Should -BeExactly 'STANDARDPACK'
        $run.View.Blocked | Should -BeFalse
        $run.View.BlockCodes | Should -Not -Contain 'CLOUD_PC_PLAN'
        $run.View.FloorTier | Should -BeExactly '' -Because 'the card answered the Cloud PC, so the page names no lowest plan'
        Assert-RsTotals $run -Opportunity 596.88d -Committed 596.88d -Additional 0d
    }
    It 'names the edition the usage itself points to, not the one the card names: <Name>' -ForEach @(
        @{ Name = 'Cloud PC, another plan'; Skus = @('Microsoft_365_E5_(no_Teams)', 'CPC_E_2C_8GB_128GB'); Plan = 'Microsoft_365_E3_(no_Teams)' }
        @{ Name = 'the same plan, another edition'; Skus = @('Microsoft_365_E3_(no_Teams)'); Plan = 'Microsoft_365_F3_EEA_(no_Teams)' }
    ) {
        $run = Get-RsRun (New-RsSeat -Skus $Skus -PhoneOff -Chats 20) -QuietPhone
        $run.Csv.'Booked Move Plans' | Should -BeExactly "FRONTLINE=$Plan"
        $run.View.TargetBaseSku | Should -BeExactly $Plan
        $run.View.Evidence | Should -BeLike '*-- usage alone indicates F3 (WithTeams), and the assessment booked a move to * for this account, so this view follows it. Target *' -Because 'chats were recorded and no other license supplies Teams'
        # The control: another license supplies Teams, so the usage answer is the edition without it.
        $beside = Get-RsRun (New-RsSeat -Skus (@($Skus) + 'Microsoft_Teams_Enterprise_New') -PhoneOff -Chats 20) -QuietPhone
        $beside.View.Evidence | Should -BeLike '*indicates F3 (NoTeams)*'
    }
    It 'does not name the card as the source where a Teams add-on is what keeps Teams in the plan' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E3', 'MCOMEETADV') -PhoneOff -Set @{ TeamsTotal = 0; TeamsUsesWeb = $false }) -QuietPhone
        $run.Csv.'Booked Move Plans' | Should -BeExactly 'FRONTLINE=SPE_F1'
        $run.View.BlockCodes | Should -Contain 'TEAMS_ADDON_DEPENDENCY'
        $run.View.Evidence | Should -BeLike '*-- usage indicates F3 (WithTeams). Target *'
    }
    It 'follows the card to Microsoft 365 F3 from Business Premium beside a Frontline Cloud PC' {
        $seat = New-RsSeat -Skus @('SPB', 'Windows_365_S_2vCPU_8GB_128GB') -PhoneOff -Chats 20 -Set @{ ManagedDeviceCount = 1 }
        $run = Get-RsRun $seat -QuietPhone
        $run.Csv.'Booked Move Plans' | Should -BeExactly 'FRONTLINE=SPE_F1'
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_F1'
        Assert-RsTotals $run -Opportunity 120.12d -Committed 120.12d -Additional 0d
    }
    It 'holds the move to the booked amount and calls the rest no further saving' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E5') -PhoneOff -Chats 20) -QuietPhone -Cells @{ 'Savings Breakdown' = 'FRONTLINE=256.44'; 'Estimated Annual Savings (EUR)' = '256.44' }
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_F1'
        Assert-RsTotals $run -Opportunity 256.44d -Committed 256.44d -Additional 0d
        $run.View.Evidence | Should -BeLike $script:rsCostNote
        $run.View.Evidence | Should -BeLike '*-- usage indicates F3 (WithTeams). Target *' -Because 'the card and the usage point to one plan'
        $more = Get-RsRun (New-RsSeat -Skus @('SPE_E5') -PhoneOff -Chats 20) -QuietPhone -Cells @{ 'Savings Breakdown' = 'FRONTLINE=700.00'; 'Estimated Annual Savings (EUR)' = '700.00' }
        Assert-RsTotals $more -Opportunity 623.40d -Committed 623.40d -Additional 0d
        $more.View.Evidence | Should -Not -BeLike $script:rsCostNote
        $cent = Get-RsRun (New-RsSeat -Skus @('SPE_E5') -PhoneOff -Chats 20) -QuietPhone -Cells @{ 'Savings Breakdown' = 'FRONTLINE=623.397'; 'Estimated Annual Savings (EUR)' = '623.397' }
        $cent.View.Evidence | Should -Not -BeLike $script:rsCostNote -Because 'a rounding difference is no cost'
    }
    It 'shows Microsoft 365 F1 from a booked card only on a measured zero read count: <Read>' -ForEach @(@{ Read = '0'; Plan = 'M365_F1' }, @{ Read = ''; Plan = 'SPE_F1' }) {
        $seat = New-RsSeat -Skus @('SPE_E3') -PhoneOff -Mail 0 -Chats 12 -Set @{ MailboxSizeMB = 1 }
        $run = Get-RsRun $seat -QuietPhone -Cells @{ 'Exchange: Read' = $Read }
        $run.Csv.'Booked Move Plans' | Should -BeExactly 'FRONTLINE=M365_F1'
        $run.View.TargetBaseSku | Should -BeExactly $Plan
    }
    It 'keeps the separate step to the edition without Teams as additional' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E3') -PhoneOff -Set @{ TeamsTotal = 0; TeamsUsesWeb = $false }) -QuietPhone
        $booked = [decimal](Get-RsCard $run 'FRONTLINE')[0].Savings
        $booked | Should -BeGreaterThan 0
        $run.View.TargetTeams | Should -BeExactly 'NoTeams'
        ([decimal]$run.Totals.CommittedAnnualEUR) | Should -Be $booked
        ([decimal]$run.Totals.AdditionalAnnualEUR) | Should -BeGreaterThan 0
        @($run.View.Slices | Where-Object { $_.Bucket -eq 'Additional' }).Kind | Should -BeExactly 'TeamsUnbundle'
    }
    It 'shows the Microsoft 365 plan the card names for an Office 365 suite beside a Cloud PC' {
        $run = Get-RsRun (New-RsSeat -Skus @('ENTERPRISEPREMIUM', $script:rsCloudPc) -PhoneOff -Chats 20) -QuietPhone
        $card = Get-RsCard $run 'FRONTLINE'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -BeGreaterThan 0
        $card[0].Metadata['PlanTargetSku'] | Should -BeExactly 'SPE_E3'
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_E3'
        ([decimal]$run.Totals.CommittedAnnualEUR) | Should -BeGreaterThan 0
        ([decimal]$run.Totals.CommittedAnnualEUR) | Should -BeLessOrEqual ([decimal]$card[0].Savings)
    }
    It 'keeps a hold that does not concern the choice of plan: <Code>' -ForEach @(
        @{ Code = 'UNMEASURED_SOURCE'; Cells = @{ 'Missing Data Sources' = 'EmailActivity' } }
        @{ Code = 'LITIGATION_HOLD'; Cells = @{ 'Litigation Hold' = 'Yes'; 'Mailbox Hold Evidence' = 'Confirmed: litigation hold' } }
        @{ Code = 'MAILBOX_QUOTA'; Cells = @{ 'Mailbox Size (MB)' = '60000' } }
        @{ Code = 'TELEPHONE_SERVICE'; Cells = @{ 'Assigned Licenses' = 'SPE_E5'; 'Telephone Activity Evidence' = 'Calls recorded'; 'Disabled Plans' = '' } }
        @{ Code = 'RECENT_COPILOT_USE'; Cells = @{ 'Assessment' = 'This card proposes no license change until that use is reviewed.' } }
        @{ Code = 'AVD_RIGHTS'; Cells = @{ 'Azure Virtual Desktop Evidence' = 'Sign-ins recorded' } }
    ) {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E3') -PhoneOff -Set $script:rsArchive) -QuietPhone -Cells $Cells
        $run.Csv.'Booked Move Plans' | Should -BeExactly 'FRONTLINE_RESCUE=STANDARDPACK'
        $run.View.TargetBaseSku | Should -BeExactly $run.Csv.'Assigned Licenses' -Because 'the plan held is kept'
        $run.View.Blocked | Should -BeTrue
        $run.View.BlockCodes | Should -Contain $Code
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
    It 'follows no plan it cannot trust: <Name>' -ForEach @(
        @{ Name = 'no amount above zero'; Cells = @{ 'Savings Breakdown' = 'FRONTLINE_RESCUE=0.00' } }
        @{ Name = 'another tag booked'; Cells = @{ 'Savings Breakdown' = 'PBI_PRO_WASTE=50.00' } }
        @{ Name = 'the tag is listed as held'; Cells = @{ 'Remediation Ineligible Tags' = 'FRONTLINE_RESCUE' } }
        @{ Name = 'a plan that is no plan of this view'; Cells = @{ 'Booked Move Plans' = 'FRONTLINE_RESCUE=VISIOCLIENT' } }
        @{ Name = 'a plan that is not smaller'; Cells = @{ 'Booked Move Plans' = 'FRONTLINE_RESCUE=SPE_E5' } }
        @{ Name = 'two booked moves that name a plan'; Cells = @{ 'Booked Move Plans' = 'FRONTLINE_RESCUE=STANDARDPACK;NO_ACTIVITY=SPE_F1'; 'Savings Breakdown' = 'FRONTLINE_RESCUE=340.44;NO_ACTIVITY=10.00' } }
    ) {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E3') -PhoneOff -Set $script:rsArchive) -QuietPhone -Cells $Cells
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_E3'
        $run.View.BlockCodes | Should -Contain 'ARCHIVE_PRESENT'
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
    It 'counts only what the row total leaves for the move where a duplicate license is filed first' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E3') -PhoneOff -Set $script:rsArchive) -QuietPhone
        $row = $run.Csv.PSObject.Copy(); $row.'Teams: Private Chat' = '20'   # Teams in use: no separate step to the edition without it
        $row.'All Tags' = 'DUPLICATE; FRONTLINE_RESCUE'; $row.'Savings Breakdown' = 'DUPLICATE=100.00;FRONTLINE_RESCUE=340.44'
        $view = Build-TargetLicenseModel -UserRow $row -SkuData $script:rsSku -PlanContext @{ Family = 'Enterprise'; RealizedSavingsTag = 'DUPLICATE'; RealizedSavingsEUR = [decimal]400 }
        ([decimal]$view.DeltaBaseAnnualEUR) | Should -Be 340.44d
        (@($view.Slices | Where-Object { $_.Bucket -eq 'Committed' } | ForEach-Object { $_.MonthlyEUR }) | Measure-Object -Sum).Sum * 12 | Should -Be 300
        $view.DivergenceNote | Should -BeLike '*leave only part of this base move*'
    }
    It 'reads an older export as before: <Name>' -ForEach @(
        @{ Name = 'archive rescue'; Skus = @('SPE_E3'); Idle = $false; Code = 'ARCHIVE_PRESENT' }
        @{ Name = 'idle account with a Cloud PC'; Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB'); Idle = $true; Code = 'CLOUD_PC_E3_NOT_BOOKED' }
    ) {
        $seat = if ($Idle) { New-RsSeat -Skus $Skus -PhoneOff -Mail 0 -Set $script:rsIdle } else { New-RsSeat -Skus $Skus -PhoneOff -Set $script:rsArchive }
        $run = Get-RsRun $seat -QuietPhone -Drop 'Booked Move Plans', 'Shared Computer Activation Evidence'
        $run.View.Blocked | Should -BeTrue
        $run.View.BlockCodes | Should -Contain $Code
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
}

Describe 'An edition without Teams stays where another license supplies Teams' {
    BeforeAll {
        $script:rsNoE3 = 'Microsoft_365_E3_(no_Teams)'; $script:rsTeams = 'Microsoft_Teams_Enterprise_New'
        $script:rsStays = '*Teams stays with the separate Teams license on this account, so this view considers the plan without Teams.*'
        # An account without Teams activity whose call log shows three calls, read by the cards as in a run.
        function script:Get-RsCallRun { param([string[]]$Skus)
            $seat = New-RsSeat -Skus $Skus -PhoneOff -Set @{ TeamsTotal = 0; TeamsUsesWeb = $false }
            $seat.Tenant.AvailableData = [string[]]@(@($seat.Tenant.AvailableData) + 'PstnData')
            $seat.Tenant.PstnCallProfile = @{ $script:rsUpn = @{ Domestic = 3; International = 0; Unknown = 0; Total = 3; Conference = 0; DirectRouting = 0 } }
            $seat.Tenant.PstnDataComplete = $true; $seat.Tenant.PstnDirectRoutingLoaded = $true; $seat.Tenant.PstnDirectRoutingComplete = $true; $seat.Tenant.PstnWindowDays = 90
            $seat.Ctx.TelephoneActivityEvidence = Get-LoaTelephoneActivityEvidence -Ctx $seat.Ctx -Tenant $seat.Tenant
            if ($seat.Ctx.TelephoneActivityEvidence -cne 'Calls recorded') { throw 'the log of this account shows no call' }
            return Get-RsRun $seat
        }
        $script:rsCall = '*No Teams activity was recorded, but a telephone call was, so this view counts Teams as used.*'
    }
    It 'shows the plan without Teams: <Name>' -ForEach @(
        @{ Name = 'Microsoft 365 E3, mailbox of 3,000 MB'; Base = 'Microsoft_365_E3_(no_Teams)'; Size = 3000; Target = 'Office_365_E1_(no_Teams)'; Amount = 366.60d }
        @{ Name = 'Office 365 E3, small mailbox'; Base = 'Office_365_E3_(no_Teams)'; Size = 10; Target = 'Microsoft_365_F3_EEA_(no_Teams)'; Amount = 140.04d }
    ) {
        $run = Get-RsRun (New-RsSeat -Skus @($Base, $script:rsTeams) -PhoneOff -Chats 20 -Set @{ MailboxSizeMB = $Size }) -QuietPhone
        $run.View.TargetBaseSku | Should -BeExactly $Target
        $run.View.TargetTeams | Should -BeExactly 'NoTeams'
        $run.View.Evidence | Should -BeLike $script:rsStays
        $run.View.Evidence | Should -Not -BeLike $script:rsCall
        ([decimal]$run.Totals.OpportunityAnnualEUR) | Should -Be $Amount
    }
    It 'shows Office 365 F3 without Teams on an export that does not name the plan' {
        $run = Get-RsRun (New-RsSeat -Skus @('Office_365_E3_(no_Teams)', $script:rsTeams) -PhoneOff -Chats 20) -QuietPhone -Drop 'Booked Move Plans'
        $run.View.TargetBaseSku | Should -BeExactly 'Office_365_F3_EEA_(no_Teams)'
        ([decimal]$run.Totals.OpportunityAnnualEUR) | Should -Be 165.48d
    }
    It 'gives the recorded call as the reason and keeps the edition' {
        $run = Get-RsCallRun @($script:rsNoE3, $script:rsTeams)
        $run.View.TargetBaseSku | Should -BeExactly 'Microsoft_365_F3_EEA_(no_Teams)'
        $run.View.Evidence | Should -BeLike $script:rsStays
        $run.View.Evidence | Should -BeLike $script:rsCall
        ([decimal]$run.Totals.OpportunityAnnualEUR) | Should -Be 339.72d
    }
    It 'gives the recorded call as the reason where the card names the plan without Teams and no other license supplies it' {
        $run = Get-RsCallRun @($script:rsNoE3)
        $run.Csv.'Booked Move Plans' | Should -BeExactly 'FRONTLINE=Microsoft_365_F3_EEA_(no_Teams)'
        $run.View.TargetBaseSku | Should -BeExactly 'Microsoft_365_F3_EEA_(no_Teams)'
        $run.View.Evidence | Should -BeLike '*-- usage alone indicates F3 (WithTeams), and the assessment booked a move to *'
        $run.View.Evidence | Should -BeLike $script:rsCall -Because 'every Teams count on this row is zero'
        $run.View.Evidence | Should -Not -BeLike $script:rsStays
        Assert-RsTotals $run -Opportunity 339.72d -Committed 339.72d -Additional 0d
    }
    It 'does not say that this view considers the plan without Teams where the card names the plan with Teams' {
        $run = Get-RsRun (New-RsSeat -Skus @($script:rsNoE3, $script:rsTeams) -PhoneOff -Chats 20) -QuietPhone -Cells @{ 'Booked Move Plans' = 'FRONTLINE=SPE_F1' }
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_F1'
        $run.View.Evidence | Should -BeLike '*-- usage alone indicates F3 (NoTeams), and the assessment booked a move to Microsoft 365 F3 for this account*'
        $run.View.Evidence | Should -Not -BeLike $script:rsStays
    }
    It 'says the call is why Teams counts as used on a plan that includes it, and changes no amount' {
        $run = Get-RsCallRun @('SPE_E3')
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_F1'
        $run.View.Evidence | Should -BeLike $script:rsCall
        $run.View.Evidence | Should -Not -BeLike $script:rsStays
        Assert-RsTotals $run -Opportunity 366.96d -Committed 366.96d -Additional 0d
    }
    It 'says nothing of a call where Teams activity was recorded, or no call was: <Name>' -ForEach @(
        @{ Name = 'chats and a call'; Chats = 20; Phone = 'Calls recorded' }
        @{ Name = 'neither'; Chats = 0; Phone = '' }
    ) {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E3') -PhoneOff -Chats $Chats -Set @{ TeamsTotal = $Chats; TeamsUsesWeb = $false }) -Cells @{ 'Telephone Activity Evidence' = $Phone }
        $run.View.Evidence | Should -Not -BeLike $script:rsCall
    }
    It 'does not count a Teams Rooms license for a person, also where the catalogue gives it the Teams plan' {
        $sku = @{}; foreach ($key in $script:rsSku.Keys) { $sku[$key] = $script:rsSku[$key] }
        $sku.SuiteIncludes = @{}; foreach ($key in $script:rsSku.SuiteIncludes.Keys) { $sku.SuiteIncludes[$key] = $script:rsSku.SuiteIncludes[$key] }
        $sku.SuiteIncludes['Microsoft_Teams_Rooms_Pro'] = @(@($sku.SuiteIncludes['Microsoft_Teams_Rooms_Pro']) + 'TEAMS1')
        Test-SkuListHasTeamsBase -SkuList @('Microsoft_Teams_Rooms_Pro') -SkuData $sku | Should -BeTrue -Because 'the test needs a catalogue that gives the license Teams'
        $run = Get-RsRun (New-RsSeat -Skus @($script:rsNoE3, 'Microsoft_Teams_Rooms_Pro') -PhoneOff -Chats 20 -Set @{ MailboxSizeMB = 3000 }) -QuietPhone -Drop 'Booked Move Plans' -PlanSku $sku
        $run.View.TargetTeams | Should -BeExactly 'WithTeams'
        $run.View.Evidence | Should -Not -BeLike $script:rsStays
    }
    It 'does not say that Teams stays on an export without the column <Column>' -ForEach @(@{ Column = 'Disabled Plans' }, @{ Column = 'All Tags' }) {
        $run = Get-RsRun (New-RsSeat -Skus @($script:rsNoE3, $script:rsTeams) -PhoneOff -Chats 20 -Set @{ MailboxSizeMB = 3000 }) -QuietPhone -Drop 'Booked Move Plans', $Column
        $run.View.TargetTeams | Should -BeExactly 'WithTeams' -Because 'a missing column is not an empty one'
        $run.View.Evidence | Should -Not -BeLike $script:rsStays
    }
    It 'reads Teams as before where nothing is shown to keep it: <Name>' -ForEach @(
        @{ Name = 'no other license'; Other = 'VISIOCLIENT'; Cells = @{} }
        @{ Name = 'a Teams Rooms license is a device license'; Other = 'Microsoft_Teams_Rooms_Pro'; Cells = @{} }
        @{ Name = 'a card on the row removes a license'; Other = 'Microsoft_Teams_Enterprise_New'; Cells = @{ 'All Tags' = 'DUPLICATE; FRONTLINE' } }
        @{ Name = 'a Teams plan is switched off'; Other = 'Microsoft_Teams_Enterprise_New'; Cells = @{ 'Disabled Plans' = 'MCOEV; TEAMS1' } }
    ) {
        # Without the column of the booked plan: the edition is then this view's own question.
        $run = Get-RsRun (New-RsSeat -Skus @($script:rsNoE3, $Other) -PhoneOff -Chats 20 -Set @{ MailboxSizeMB = 3000 }) -QuietPhone -Cells $Cells -Drop 'Booked Move Plans'
        $run.View.TargetTeams | Should -BeExactly 'WithTeams'
        $run.View.Evidence | Should -Not -BeLike $script:rsStays
    }
}

Describe 'The view keeps Business Premium for shared computer activation' {
    BeforeAll {
        # One managed device keeps card 260 out, and a mailbox of 3,000 MB keeps card 080 out: no card speaks on this account.
        function script:Get-RsSpb { param([hashtable]$Cells = @{}, [string[]]$Others = @(), [string[]]$Drop = @(), [int]$Size = 3000, $Shared = $true)
            $seat = New-RsSeat -Skus (@('SPB') + $Others) -PhoneOff -Chats 20 -Set @{ SharedComputerActivated = $Shared; ManagedDeviceCount = 1; MailboxSizeMB = $Size }
            $seat.Tenant.TenantFamily = 'Business'
            return Get-RsRun $seat -QuietPhone -Cells $Cells -Drop $Drop
        }
        $script:rsUnchecked = '*whether this account uses shared computer activation could not be checked*'
    }
    It 'keeps the plan where the reading is <Cell>' -ForEach @(@{ Cell = 'Used' }, @{ Cell = 'Unreadable' }) {
        $run = Get-RsSpb -Cells @{ 'Shared Computer Activation Evidence' = $Cell }
        $run.Csv.'Savings Breakdown' | Should -BeExactly '' -Because 'no card speaks on this account'
        $run.View.TargetBaseSku | Should -BeExactly 'SPB'
        $run.View.Blocked | Should -BeTrue
        $run.View.BlockCodes | Should -Contain 'SHARED_ACTIVATION'
        Assert-RsTotals $run -Opportunity 0d -Committed 0d -Additional 0d
    }
    It 'keeps the plan beside another license that does not carry the right' {
        $run = Get-RsSpb -Others 'VISIOCLIENT' -Cells @{ 'All Tags' = '' }
        $run.View.BlockCodes | Should -Contain 'SHARED_ACTIVATION'
        $run.View.TargetBaseSku | Should -BeExactly 'SPB'
    }
    It 'control: shows the lower plan where the report says it is not used' {
        $run = Get-RsSpb -Shared $false
        $run.Csv.'Shared Computer Activation Evidence' | Should -BeExactly 'Not used'
        $run.View.TargetTier | Should -BeExactly 'BusinessBasic'
        $run.View.Evidence | Should -Not -BeLike $script:rsUnchecked
        Assert-RsTotals $run -Opportunity 152.76d -Committed 0d -Additional 152.76d
    }
    It 'keeps the amount and says so where the reading was not measured' {
        $run = Get-RsSpb -Shared $null
        $run.Csv.'Shared Computer Activation Evidence' | Should -BeExactly ''
        $run.View.Blocked | Should -BeFalse
        $run.View.Evidence | Should -BeLike $script:rsUnchecked
        $run.View.Confidence | Should -BeExactly 'Review'
        Assert-RsTotals $run -Opportunity 152.76d -Committed 0d -Additional 152.76d
    }
    It 'reads an export without the column as before' {
        $run = Get-RsSpb -Drop 'Shared Computer Activation Evidence'
        $run.View.Blocked | Should -BeFalse
        $run.View.Evidence | Should -Not -BeLike $script:rsUnchecked
        Assert-RsTotals $run -Opportunity 152.76d -Committed 0d -Additional 152.76d
    }
    It 'shows the lower plan where another license keeps the right, and not where that is unsure: <Name>' -ForEach @(
        @{ Name = 'Microsoft 365 Apps for enterprise'; Cells = @{ 'All Tags' = '' }; Blocked = $false }
        @{ Name = 'a card on the row removes a license'; Cells = @{ 'All Tags' = 'DUPLICATE' }; Blocked = $true }
        @{ Name = 'an Office plan is switched off'; Cells = @{ 'All Tags' = ''; 'Disabled Plans' = 'MCOEV; OFFICESUBSCRIPTION' }; Blocked = $true }
    ) {
        $run = Get-RsSpb -Others 'OFFICESUBSCRIPTION' -Cells $Cells
        ($run.View.BlockCodes -contains 'SHARED_ACTIVATION') | Should -Be $Blocked
        $run.View.Evidence | Should -Not -BeLike $script:rsUnchecked
    }
    It 'follows the card where it booked the move' {
        $run = Get-RsSpb -Size 10
        $card = Get-RsCard $run 'FRONTLINE'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 120.12d
        $run.View.BlockCodes | Should -Not -Contain 'SHARED_ACTIVATION'
        $run.View.TargetBaseSku | Should -BeExactly 'SPE_F1'
        Assert-RsTotals $run -Opportunity 120.12d -Committed 120.12d -Additional 0d
    }
    It 'asks nothing of a plan other than Business Premium' {
        $run = Get-RsRun (New-RsSeat -Skus @('SPE_E3') -PhoneOff -Set @{ SharedComputerActivated = $true; MailboxSizeMB = 3000 }) -QuietPhone
        $run.View.BlockCodes | Should -Not -Contain 'SHARED_ACTIVATION'
    }
}
