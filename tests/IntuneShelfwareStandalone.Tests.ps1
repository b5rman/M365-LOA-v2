using module ..\modules\Classes.psm1

# Card 225 (INTUNE_SHELFWARE) for every license in Helpers' Get-IntuneStandaloneSkus.
#
# The card asked for Capabilities['IntunePlan1'] after it had already matched the license. The catalogue gives that capability to EMS and
# EMS E5 only, so a standalone Intune license beside a suite without Intune never got the card. Older tests set the capability by hand.
# Here every seat goes through the REAL Build-UserContext, the whole scenario set in its order and the real row. Synthetic contoso seats.
#
# A test marked (control) passes on master 95204396: it keeps the change from satisfying the others by moving what was already right.

BeforeDiscovery {
    $script:issUser = 'INTUNE_A', 'INTUNE_SMB', 'INTUNE_P1', 'INTUNE_EDU', 'INTUNE_A_GOV', 'INTUNE_A_VL'
    $script:issDevice = 'INTUNE_A_D', 'INTUNE_A_D_GOV'
}

BeforeAll {
    foreach ($module in 'Helpers', 'ScenarioEngine', 'UserContext', 'OutputWriter', 'TagDisplay') {
        Import-Module "$PSScriptRoot\..\modules\$module.psm1" -Force -DisableNameChecking
    }
    $script:issSummary = Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force -DisableNameChecking -PassThru
    $script:issRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:issNow = [datetime]::new(2026, 12, 16, 0, 0, 0, [System.DateTimeKind]::Utc)
    $script:issUpn = 'seat@contoso.com'
    $script:issSku = Initialize-SkuData -ScriptRoot $script:issRoot -WarningAction SilentlyContinue 6>$null
    $script:issScenarios = @(Import-Scenarios -Path (Join-Path $script:issRoot 'scenarios'))
    $script:issUserText = 'User holds a standalone Intune license but has 0 enrolled devices. No Intune device management (MDM) was found, and Intune app protection without enrollment (MAM) was not assessed. Removing the standalone license or enrolling devices may be worth considering once app protection use is reviewed.'
    $script:issDeviceText = 'User holds a per-device Intune license but has 0 enrolled devices. The device account or shared/kiosk terminal may have been retired -- review whether the license can be released.'

    # One person: mail, SharePoint and web apps used, no desktop or mobile app. -Unread: the device inventory did not load.
    # -NoReport: a usage report that did not load, so no row and no token. -TeamsDesktop: Teams ran on Windows, which rules a frontline plan out and leaves the E3 to E1 move.
    function script:Get-IssRun {
        param([string[]]$Skus, [int]$Devices = 0, [switch]$Unread, [switch]$TeamsDesktop, [switch]$TeamsWeb, [string]$NoReport)
        $upn = $script:issUpn
        $inventory = @{
            LkpUserObj = @{ $upn = [pscustomobject]@{ DisplayName = 'Seat'; Department = 'Sales'; UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = '2020-01-15T00:00:00Z' } }
            UserLicenseMap = @{ $upn = ($Skus -join '; ') }; UserDisabledPlansMap = @{ $upn = @() }
            LkpSignIn = @{ $upn = @{ lastSignInDateTime = '2026-12-14T00:00:00Z'; lastNonInteractiveSignInDateTime = '2026-12-14T00:00:00Z' } }; SignInDataLoaded = $true
            LkpMailboxType = @{ $upn = 'UserMailbox' }; LkpRecipientType = @{}; RecipientSweepLoaded = $true; LkpArchiveStatus = @{}; LkpLitigationHold = @{}
            LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}; LkpArchiveSizeMB = @{}; LkpCrossPremisesArchive = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        $lookups = @{ Teams = @{}; OneDrive = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser = @{ $upn = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' } }
        $lookups.Email = @{ $upn = [pscustomobject]@{ 'Send Count' = 25; 'Receive Count' = 120; 'Read Count' = 90 } }
        $lookups.SharePoint = @{ $upn = [pscustomobject]@{ 'Viewed Or Edited File Count' = 40; 'Synced File Count' = 0; 'Shared Internally File Count' = 5; 'Shared Externally File Count' = 0; 'Visited Page Count' = 30 } }
        $lookups.Mailbox = @{ $upn = [pscustomobject]@{ 'Storage Used (Byte)' = (10 * 1MB); 'Item Count' = 10; 'Has Archive' = 'False' } }
        $lookups.M365App = @{ $upn = [pscustomobject]@{ 'User Principal Name' = $upn; 'Windows' = 'No'; 'Mac' = 'No'; 'Mobile' = 'No'; 'Web' = 'Yes'; 'Word (Web)' = 'Yes' } }
        if ($TeamsDesktop) { $lookups.TeamsDevice[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Used Web' = 'No'; 'Used Windows' = 'Yes'; 'Used iOS' = 'No' } }
        if ($TeamsWeb) { $lookups.TeamsDevice[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Used Web' = 'Yes'; 'Used Windows' = 'No'; 'Used iOS' = 'No' } }
        if ($NoReport) { $lookups[@{ M365AppUsageData = 'M365App'; TeamsDeviceData = 'TeamsDevice' }[$NoReport]] = @{} }
        $entra = @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true; ManagedDeviceCount = @{}; ManagedDevices = @{} }
        if ($Devices) {
            $entra.ManagedDeviceCount[$upn] = $Devices
            $entra.ManagedDevices[$upn] = @{ OldestSync = $script:issNow.AddDays(-2); NewestSync = $script:issNow.AddDays(-2); StaleCount = 0; NeverSyncedCount = 0 }
        }
        $tenant = @{
            SkuData = $script:issSku; ReportPeriod = 'D90'; InactiveSignInDays = 90; TenantFamily = 'Enterprise'; BusinessFamilyProvisioned = 10; Lookups = $lookups
            AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData' | Where-Object { $_ -ne $NoReport })
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; ExoConnected = $true; ExoDataPopulated = $true; MdoCoverageChecked = $true; CaDataLoaded = $true
            ManagedDevicesLoaded = -not $Unread
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
        }
        $thresholds = @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        $context = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -SkuData $script:issSku -Thresholds $thresholds -Now $script:issNow `
            -EntraData $entra -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
        if ($null -eq $context) { throw 'Build-UserContext returned no context' }
        if ($context.ManagedDeviceCount -ne $Devices) { throw "the seat has $($context.ManagedDeviceCount) enrolled devices" }
        $context.CaPolicies = ''; $context.RiskPolicies = ''; $context.MdoPolicyCoverage = ''
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:issScenarios -Context $context -TenantContext $tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat, which would read as no card' }
        return @{
            Ctx = $context; Recs = $recs; Cards = @($recs | Where-Object { $_.Tag -eq 'INTUNE_SHELFWARE' })
            Row = (Build-UserRow -Context $context -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $inventory)
        }
    }
}

Describe 'Card 225 appears for every standalone Intune license with no enrolled device' {
    It 'the licenses below plus the two suites are the whole Get-IntuneStandaloneSkus list' -ForEach @(@{ Named = $script:issUser + $script:issDevice + 'EMS', 'EMSPREMIUM' }) {
        (@(Get-IntuneStandaloneSkus) | Sort-Object) -join ',' | Should -BeExactly (($Named | Sort-Object) -join ',')
    }
    It 'Office 365 E1 + <_>: the per-user card, EUR 0, although the catalogue gives the seat no Intune capability' -ForEach $script:issUser {
        $run = Get-IssRun -Skus 'STANDARDPACK', $_
        $run.Ctx.Capabilities['IntunePlan1'] | Should -Not -BeTrue -Because 'this is the seat the hand-set capability of older tests hides'
        $run.Cards.Count | Should -Be 1
        $run.Cards[0].Text | Should -BeExactly $script:issUserText
        $run.Cards[0].Confidence | Should -BeExactly 'Medium'
        $run.Cards[0].Tier | Should -Be 2
        $run.Cards[0].Savings | Should -BeOfType ([decimal])
        $run.Cards[0].Savings | Should -Be 0
        $run.Row.'All Tags' | Should -Match 'INTUNE_SHELFWARE'
    }
    It '<Suite> + <Sku>: a per-device license gets the per-device card' -ForEach @(
        foreach ($suite in 'STANDARDPACK', 'SPE_E3') { foreach ($sku in $script:issDevice) { @{ Suite = $suite; Sku = $sku } } }
    ) {
        $run = Get-IssRun -Skus $Suite, $Sku
        $run.Cards.Count | Should -Be 1
        $run.Cards[0].Text | Should -BeExactly $script:issDeviceText
    }
    It 'both per-device licenses together are still per-device, and a per-user license beside one is not' {
        (Get-IssRun -Skus 'STANDARDPACK', 'INTUNE_A_D', 'INTUNE_A_D_GOV').Cards.Text | Should -BeExactly $script:issDeviceText
        (Get-IssRun -Skus 'STANDARDPACK', 'INTUNE_A_D', 'INTUNE_A').Cards.Text | Should -BeExactly $script:issUserText
    }
    It 'enrolled devices and web-only use give the web-only card for a per-user license, and none for a per-device one' {
        $run = Get-IssRun -Skus 'STANDARDPACK', 'INTUNE_A' -Devices 2
        $run.Cards.Count | Should -Be 1
        $run.Cards[0].Text | Should -BeLike 'User holds a standalone Intune/EMS license, and 2 enrolled devices are actively managed*100% web-only M365 app access*'
        $run.Cards[0].Savings | Should -Be 0
        (Get-IssRun -Skus 'SPE_E3', 'INTUNE_A' -Devices 2).Cards.Count | Should -Be 1 -Because 'the same suite with a per-user license does get it'
        (Get-IssRun -Skus 'SPE_E3', 'INTUNE_A_D_GOV' -Devices 2).Cards.Count | Should -Be 0
    }
    It 'no web-only card when the <NoReport> report did not load, though the other shows web use' -ForEach @(
        @{ NoReport = 'M365AppUsageData'; TeamsWeb = $true }, @{ NoReport = 'TeamsDeviceData'; TeamsWeb = $false }
    ) {
        $run = Get-IssRun -Skus 'STANDARDPACK', 'INTUNE_A' -Devices 2 -NoReport $NoReport -TeamsWeb:$TeamsWeb
        ($run.Ctx.UsesWeb -or $run.Ctx.TeamsUsesWeb) | Should -BeTrue -Because 'the report that loaded shows web use'
        $run.Cards.Count | Should -Be 0
        (Get-IssRun -Skus 'STANDARDPACK', 'INTUNE_A' -NoReport $NoReport -TeamsWeb:$TeamsWeb).Cards.Count | Should -Be 1 -Because 'the zero-device card reads neither report'
    }
    It 'no card without a standalone license, or when the device inventory did not load (control)' {
        (Get-IssRun -Skus 'STANDARDPACK').Cards.Count | Should -Be 0
        (Get-IssRun -Skus 'SPE_E3').Cards.Count | Should -Be 0
        (Get-IssRun -Skus 'STANDARDPACK', 'INTUNE_A' -Unread).Cards.Count | Should -Be 0
    }
}

Describe 'Card 225 moves no figure where it is new' {
    # A later card books money on these seats. The row's category and tier come from the lowest priority, so at 225 the EUR 0 card would
    # take the row, and the summary would count that money under another line.
    It 'Office 365 E3 (no Teams) + <_>: the row stays with the E3 to E1 card that books the money' -ForEach 'INTUNE_A', 'INTUNE_SMB', 'INTUNE_A_D_GOV' {
        $run = Get-IssRun -Skus 'Office_365_E3_(no_Teams)', $_ -TeamsDesktop
        $run.Cards.Count | Should -Be 1
        $run.Cards[0].Priority | Should -Be 282
        $booked = @($run.Recs | Where-Object { $_.Savings -gt 0 })
        $booked.Tag | Should -BeExactly 'E3_TO_E1' -Because 'the seat needs a money card that runs after 225'
        $run.Row.'Assessment Category' | Should -BeExactly 'E3 to E1 Review'
        $run.Row.'Assessment Tier' | Should -Be $booked.Tier
        $run.Row.'Estimated Annual Savings (EUR)' | Should -Be $booked.Savings
        $lines = @(& $script:issSummary { param($row) Get-LoaTierDisplayTable -UserRows @($row) } $run.Row | Where-Object { $_.Amount -gt 0 -and $_.Kind -ne 'view' })
        $lines.Count | Should -Be 1
        $lines[0].Kind | Should -Not -Be 'residual' -Because 'the money stays on the line of the card that books it'
    }
    It 'it owns the row where nothing else fired' {
        (Get-IssRun -Skus 'EXCHANGEENTERPRISE', 'INTUNE_A').Row.'Assessment Category' | Should -BeExactly 'Intune Shelfware'
    }
    It '<Skus>: a card that already appeared keeps its priority (control)' -ForEach @(
        @{ Skus = 'STANDARDPACK', 'EMS' }, @{ Skus = 'STANDARDPACK', 'EMSPREMIUM' }, @{ Skus = 'STANDARDPACK', 'INTUNE_A_D' }, @{ Skus = 'SPE_E3', 'INTUNE_A' }, @{ Skus = 'SPE_E3', 'INTUNE_A_D_GOV' }
    ) {
        (Get-IssRun -Skus $Skus).Cards.Priority | Should -Be 225
    }
    It 'card 227 still reads an enrolled device of these licenses as licensed, and books the gap without one (control)' {
        foreach ($sku in Get-IntuneStandaloneSkus) { (Get-IssRun -Skus 'STANDARDPACK', $sku -Devices 1).Recs.Tag | Should -Not -Contain 'INTUNE_ENROLLMENT_GAP' -Because $sku }
        $gap = (Get-IssRun -Skus 'STANDARDPACK' -Devices 1).Recs | Where-Object { $_.Tag -eq 'INTUNE_ENROLLMENT_GAP' }
        $gap.ComplianceCost | Should -Be ([math]::Round((Get-SkuMonthlyPrice 'INTUNE_A') * 12, 2))
    }
}
