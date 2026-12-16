using module ..\modules\Classes.psm1

# Audit finding 31: recent Copilot use keeps a person's licenses. One reader decides what a Copilot usage report row says, card 100
# reads it, and the cards that remove or change a license because the account looks idle (030, 040 and 050) are held on it.
#
# HOW THE SEATS ARE BUILT. A raw report CSV goes through the real collector and lookup, the real Build-UserContext, the whole
# scenario set in order, the real row, a CSV round trip and the real remediation plan. Synthetic contoso seats.
#
# A test marked (control) passes on master aac9da1: it is there so that the change cannot satisfy the others by removing what
# must stay.

BeforeDiscovery {
    # The report refreshes on 2026-12-14 and covers 90 days, so its first day is 2026-09-16.
    $script:cueSignals = @(
        @{ Name = 'Word';                       Cells = @{ Word = '2026-12-10' };     State = 'Qualifying'; Says = 'Word' }
        @{ Name = 'Teams';                      Cells = @{ Teams = '2026-12-10' };    State = 'Qualifying'; Says = 'Teams' }
        @{ Name = 'a work Chat date';           Cells = @{ ChatWork = '2026-12-10' }; State = 'Qualifying'; Says = 'work Chat' }
        @{ Name = 'work Chat prompts';          Cells = @{ PromptsWork = '3' };       State = 'Qualifying'; Says = 'work Chat' }
        @{ Name = 'a web Chat date';            Cells = @{ ChatWeb = '2026-12-10' };  State = 'Other';      Says = 'web Chat' }
        @{ Name = 'web Chat prompts';           Cells = @{ PromptsWeb = '2' };        State = 'Other';      Says = 'web Chat' }
        @{ Name = 'Edge';                       Cells = @{ Edge = '2026-12-10' };     State = 'Other';      Says = 'Edge' }
        @{ Name = 'the Microsoft 365 app';      Cells = @{ App = '2026-12-10' };      State = 'Other';      Says = 'the Microsoft 365 app' }
        @{ Name = 'Chat without work or web';   Cells = @{ Chat = '2026-12-10' };     State = 'Other';      Says = 'Chat' }
        @{ Name = 'the aggregate date alone';   Cells = @{ Last = '2026-12-10' };     State = 'Other';      Says = 'no app named' }
        @{ Name = 'prompts in all apps';        Cells = @{ PromptsAll = '5' };        State = 'Other';      Says = '5 prompts' }
        @{ Name = 'active usage days alone';    Cells = @{ ActiveDays = '3' };        State = 'Other';      Says = '3 active days' }
        @{ Name = 'an unreadable Word date';    Cells = @{ Word = 'not-a-date' };     State = 'Uncertain';  Says = 'could not be placed' }
        @{ Name = 'a date after the refresh';   Cells = @{ Word = '2026-12-15' };     State = 'Uncertain';  Says = 'could not be placed' }
        @{ Name = 'an unreadable prompt count'; Cells = @{ PromptsAll = 'many' };     State = 'Uncertain';  Says = 'could not be placed' }
        @{ Name = 'a negative day count';       Cells = @{ ActiveDays = '-1' };       State = 'Uncertain';  Says = 'could not be placed' }
    )
    $script:cueWindow = @(
        @{ Day = '2026-12-14'; State = 'Qualifying'; Why = 'the refresh date is the last day' }
        @{ Day = '2026-09-16'; State = 'Qualifying'; Why = '2026-12-14 less 89 days is the first day' }
        @{ Day = '2026-09-15'; State = 'None';       Why = 'one day before the first day' }
        @{ Day = '2026-12-15'; State = 'Uncertain';  Why = 'the report cannot hold a day after its own refresh' }
        @{ Day = '03/04/2026'; State = 'Uncertain';  Why = 'the day and the month cannot be told apart' }
    )
    $script:cueBadWindows = @(
        @{ Name = 'no refresh date';        Set = @{ Refresh = '' } }
        @{ Name = 'an unreadable refresh';  Set = @{ Refresh = 'soon' } }
        @{ Name = 'no period';              Set = @{ Period = '' } }
        @{ Name = 'an unreadable period';   Set = @{ Period = 'D90' } }
        @{ Name = 'a zero period';          Set = @{ Period = '0' } }
        @{ Name = 'a period over 180 days'; Set = @{ Period = '181' } }
    )
    # The idle routes that book the whole license cost on master, and the one that books a move to a smaller plan.
    $script:cueRoutes = @(
        @{ Route = 'never';   Tag = 'NEVER_SIGNED_IN'; Master = '803.64'; Lead = 'No interactive sign-in is on record' }
        @{ Route = 'dormant'; Tag = 'DORMANT';         Master = '803.64'; Lead = 'No interactive sign-in for 120 days' }
        @{ Route = 'idle60';  Tag = 'NO_ACTIVITY';     Master = '803.64'; Lead = 'No email, Teams, OneDrive or SharePoint activity was recorded' }
        @{ Route = 'sync';    Tag = 'BACKGROUND_SYNC'; Master = '803.64'; Lead = 'OneDrive synced 40 files in the background.' }
        @{ Route = 'idle6';   Tag = 'NO_ACTIVITY';     Master = '371.64'; Lead = 'No email, Teams, OneDrive or SharePoint activity was recorded' }
    )
    $script:cueRouteSignals = @(foreach ($route in $script:cueRoutes) {
        foreach ($signal in ($script:cueSignals | Where-Object { $_.Name -in 'Word', 'Edge', 'active usage days alone', 'an unreadable Word date' })) {
            @{ Route = $route.Route; Tag = $route.Tag; Lead = $route.Lead; Name = $signal.Name; Cells = $signal.Cells; Says = $signal.Says }
        }
    })
}

BeforeAll {
    foreach ($module in 'Helpers', 'GraphCollection', 'ScenarioEngine', 'UserContext', 'OutputWriter', 'TagDisplay', 'TargetLicense', 'RemediationEngine') {
        Import-Module "$PSScriptRoot\..\modules\$module.psm1" -Force -DisableNameChecking
    }
    $script:cueRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:cueOldCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
    [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
    $script:cueNow = [datetime]::new(2026, 12, 16, 0, 0, 0, [System.DateTimeKind]::Utc)
    $script:cueUpn = 'seat@contoso.com'
    $script:cueSku = Initialize-SkuData -ScriptRoot $script:cueRoot -WarningAction SilentlyContinue 6>$null
    $script:cueActions = Import-RemediationActions -Path (Join-Path $script:cueRoot 'remediation\RemediationActions.json')
    $script:cueScenarios = @(Import-Scenarios -Path (Join-Path $script:cueRoot 'scenarios'))
    if ($script:cueScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:cueScenarios.Count)" }

    Import-Module "$PSScriptRoot\..\modules\AuditLogCollection.psm1" -Force -DisableNameChecking
    $script:cueFamilies = [string[]]@(Get-AuditLogConfirmedFamilies)

    # The header a live tenant returned on 2026-12-16, and the field names Microsoft documents. Key = the short name used in a test.
    $script:cueLive = [ordered]@{
        Refresh = 'Report Refresh Date'; Upn = 'User Principal Name'; Name = 'Display Name'; Last = 'Last Activity Date'
        Chat = 'Copilot Chat Last Activity Date'; Teams = 'Microsoft Teams Copilot Last Activity Date'; Word = 'Word Copilot Last Activity Date'
        Excel = 'Excel Copilot Last Activity Date'; PowerPoint = 'PowerPoint Copilot Last Activity Date'; Outlook = 'Outlook Copilot Last Activity Date'
        OneNote = 'OneNote Copilot Last Activity Date'; Loop = 'Loop Copilot Last Activity Date'; Period = 'Report Period'
        PromptsAll = 'Prompts submitted for All Apps'; PromptsWork = 'Prompts submitted for Copilot Chat (work)'; PromptsWeb = 'Prompts submitted for Copilot Chat (web)'
        ActiveDays = 'Active Usage Days for All Apps'; Edge = 'Edge Last Activity Date'; App = 'Microsoft 365 App Last Activity Date'
        ChatWork = 'Copilot Chat Work Last Activity Date'; ChatWeb = 'Copilot Chat Web Last Activity Date'
    }
    $script:cueDocumented = [ordered]@{}
    foreach ($key in $script:cueLive.Keys) { $script:cueDocumented[$key] = $script:cueLive[$key] }
    $script:cueDocumented.App = 'Microsoft 365 Copilot Last Activity Date'
    $script:cueDocumented.ChatWork = 'Copilot Chat (work) Last Activity Date'
    $script:cueDocumented.ChatWeb = 'Copilot Chat (web) Last Activity Date'
    $script:cueLegacyKeys = 'Refresh', 'Upn', 'Name', 'Last', 'Chat', 'Teams', 'Word', 'Excel', 'PowerPoint', 'Outlook', 'OneNote', 'Loop', 'Period'

    function script:New-CueCsv {
        param([hashtable]$Cells = @{}, $Header = $script:cueLive, [string[]]$Only)
        $keys = @($Header.Keys | Where-Object { -not $Only -or $_ -in $Only })
        $value = @{ Refresh = '2026-12-14'; Upn = $script:cueUpn; Name = 'Seat'; Period = '90'; PromptsAll = '0'; PromptsWork = '0'; PromptsWeb = '0'; ActiveDays = '0' }
        foreach ($key in $Cells.Keys) { $value[$key] = $Cells[$key] }
        return "$(@($keys | ForEach-Object { $Header[$_] }) -join ',')`r`n$(@($keys | ForEach-Object { $value[$_] }) -join ',')`r`n"
    }
    function script:Get-CueRow {
        param([hashtable]$Cells = @{}, $Header = $script:cueLive, [string[]]$Only)
        return (New-CueCsv -Cells $Cells -Header $Header -Only $Only | ConvertFrom-Csv)
    }

    # One seat. -Copilot: the report row ($null = the loaded report has no row). Routes: who looks idle, and how.
    function script:New-CueSeat {
        param(
            [ValidateSet('never', 'dormant', 'idle60', 'idle6', 'sync', 'active')][string]$Route = 'idle60',
            [AllowNull()] $Copilot, [string[]]$Skus = @('SPE_E3', 'Microsoft_365_Copilot'),
            [string[]]$Without = @(), [hashtable]$Set = @{}, [switch]$DlpCovered, [switch]$AllMeasured, [int]$AuditPrompts
        )
        $upn = $script:cueUpn
        $thresholds = @{ ExchangeLow = 50; ExchangeHigh = 500; TeamsLow = 20; TeamsHigh = 200; OneDriveLow = 10; OneDriveHigh = 100; SharePointLow = 10; SharePointHigh = 100; InactiveSignInDays = 90 }
        $inventory = @{
            LkpUserObj = @{ $upn = [pscustomobject]@{ DisplayName = 'Seat'; Department = 'Sales'; UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = '2020-01-15T00:00:00Z' } }
            UserLicenseMap = @{ $upn = $Skus -join '; ' }; UserDisabledPlansMap = @{ $upn = @() }; UserLicenseOffTokensMap = @{}
            LkpSignIn = @{}; SignInDataLoaded = $true; MailboxSweepLoaded = $true
            LkpMailboxType = @{ $upn = 'UserMailbox' }; LkpRecipientType = @{ $upn = 'UserMailbox' }; RecipientSweepLoaded = $true
            LkpLitigationHold = @{}; LkpArchiveStatus = @{ $upn = 'None' }; LkpRecipientArchiveStatus = @{ $upn = 'None' }; LkpAutoExpandingArchive = @{}
            LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}; LkpArchiveSizeMB = @{}; LkpCrossPremisesArchive = @{}; LkpSmtpToUpn = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        $daysAgo = @{ dormant = 120; idle60 = 60; sync = 60; idle6 = 6; active = 1 }[$Route]
        if ($daysAgo) {
            $signIn = $script:cueNow.AddDays(-$daysAgo).ToString('yyyy-MM-ddTHH:mm:ssZ')
            $inventory.LkpSignIn[$upn] = @{ lastSignInDateTime = $signIn; lastNonInteractiveSignInDateTime = $signIn }
        }
        $mail = if ($Route -eq 'active') { 80 } else { 0 }
        $lookups = @{ M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser = @{ $upn = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' } }
        $lookups.Email[$upn] = [pscustomobject]@{ 'Send Count' = $mail; 'Receive Count' = $mail; 'Read Count' = $mail }
        $lookups.Mailbox = @{ $upn = [pscustomobject]@{ 'Storage Used (Byte)' = [int64]10MB; 'Item Count' = 10; 'Has Archive' = 'False' } }
        if ($Route -eq 'sync') { $lookups.OneDrive[$upn] = [pscustomobject]@{ 'Viewed Or Edited File Count' = 0; 'Synced File Count' = 40; 'Shared Internally File Count' = 0; 'Shared Externally File Count' = 0 } }
        if ($AllMeasured) {
            $lookups.M365App[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn }
            $lookups.Teams[$upn] = [pscustomobject]@{ 'Team Chat Message Count' = 0; 'Private Chat Message Count' = 0; 'Call Count' = 0; 'Meeting Count' = 0; 'Meetings Organized Count' = 0 }
            $lookups.OneDrive[$upn] = [pscustomobject]@{ 'Viewed Or Edited File Count' = 0; 'Synced File Count' = 0; 'Shared Internally File Count' = 0; 'Shared Externally File Count' = 0 }
            $lookups.SharePoint[$upn] = [pscustomobject]@{ 'Viewed Or Edited File Count' = 0; 'Shared Internally File Count' = 0; 'Shared Externally File Count' = 0; 'Visited Page Count' = 0 }
        }
        if ($Copilot) { $lookups.CopilotUsage[$upn] = $Copilot }
        $tenant = @{
            SkuData = $script:cueSku; ReportPeriod = 'D90'; InactiveSignInDays = 90; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; UserLicenseOffTokensMap = $inventory.UserLicenseOffTokensMap; Lookups = $lookups
            ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true; TenantFamily = 'Enterprise'; ManagedDevicesLoaded = $true
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = $(if ($DlpCovered) { 'Partial' } else { 'Complete' })
                DlpPolicies = @(if ($DlpCovered) { [pscustomobject]@{ Name = 'Mail policy'; Mode = 'Enable'; Enabled = $true; ExchangeLocation = @('All') } }) }
            AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData' | Where-Object { $_ -notin $Without })
        }
        $context = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -SkuData $script:cueSku -Thresholds $thresholds -Now $script:cueNow `
            -EntraData @{ AdminRoles = @{}; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
        if ($null -eq $context) { throw 'Build-UserContext returned no context' }
        $context.CaPolicies = ''; $context.RiskPolicies = ''; $context.MdoPolicyCoverage = ''; $context.MdoCoverageNonBuiltIn = $false
        if ($AuditPrompts) {
            $tenant.AuditLogLoaded = $true; $tenant.AuditLogProfile = @{ $upn = @{} }; $tenant.AuditLogConfirmedFamilies = $script:cueFamilies
            $context.CopilotPrompts = $AuditPrompts
        }
        foreach ($name in $Set.Keys) { $context.$name = $Set[$name] }
        if ([bool]$context.IsDormant -ne ($Route -eq 'dormant')) { throw "the seat is not on the $Route route -- IsDormant reads $($context.IsDormant)" }
        return @{ Ctx = $context; Tenant = $tenant; Inventory = $inventory }
    }
    # The scenario set (all of it, or one card) in order, then the real row. A scenario that threw would read as "no card".
    function script:Invoke-CueSet {
        param($Seat, [string[]]$Only)
        Reset-ScenarioErrorTotal
        $set = if ($Only) { @($script:cueScenarios | Where-Object { $_.Tag -in $Only }) } else { $script:cueScenarios }
        $recs = @(Invoke-Scenarios -Scenarios $set -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        return @{ Recs = $recs; Row = $row; Csv = @($row | ConvertTo-Csv | ConvertFrom-Csv)[0] }
    }
    function script:Get-CueCard { param($Run, [string]$Tag) return , @($Run.Recs | Where-Object { $_.Tag -eq $Tag }) }
    # The packages that hold the seat, from the exported CSV text.
    function script:Get-CuePackages {
        param($Run)
        $plan = Build-RemediationPlan -UserRows @($Run.Csv) -ActionData $script:cueActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:cueSku
        foreach ($phase in @($plan.Phases)) { foreach ($package in @($phase.Packages)) { if (@($package.Users | Where-Object { $_.UPN -eq $script:cueUpn }).Count -gt 0) { $package.Action } } }
    }
    # The row's own amount: present, a decimal, and exact.
    function script:Assert-CueMoney {
        param($Run, $Amount)
        $cell = $Run.Row.'Estimated Annual Savings (EUR)'
        $cell | Should -BeOfType ([decimal])
        $cell | Should -Be ([decimal]::Parse("$Amount", [cultureinfo]::InvariantCulture))
    }
    # Held: Tier 2, Review, EUR 0, no claim, not for remediation, and no advice to remove or change the license.
    function script:Assert-CueHeld {
        param($Card, [string]$Because = 'the card is held')
        $Card.Savings | Should -Be 0 -Because $Because
        $Card.Tier | Should -Be 2 -Because $Because
        $Card.Confidence | Should -Be 'Review' -Because $Because
        $Card.Metadata['RemediationIneligible'] | Should -BeTrue -Because $Because
        foreach ($key in 'FlaggedSkus', 'ClaimsUnassessedCost', 'NoActRightsizeSave', 'RightSizeTargetSku', 'HoldBlocked') {
            $Card.Metadata.ContainsKey($key) | Should -BeFalse -Because "$Because, and $key claims something"
        }
        $Card.Text | Should -Not -Match 'may be a candidate for removal|Consider (removing|converting|replacing)|[Ss]avings'
    }
}

AfterAll {
    if ($script:cueOldCulture) { [System.Threading.Thread]::CurrentThread.CurrentCulture = $script:cueOldCulture }
}

Describe 'Finding 31 reader: what one Copilot usage report row says' {
    It 'reads <Name> as <State> under both headers' -ForEach $script:cueSignals {
        foreach ($header in $script:cueLive, $script:cueDocumented) {
            $use = Get-LoaCopilotUse -Usage (Get-CueRow -Cells $Cells -Header $header)
            $use.State | Should -BeExactly $State
            $use.InUse | Should -BeTrue
            $use.Sentence | Should -BeLike "*$Says*"
        }
        # The seat sweep hands the row over as a dictionary.
        $table = @{}; foreach ($property in (Get-CueRow -Cells $Cells).PSObject.Properties) { $table[$property.Name] = $property.Value }
        (Get-LoaCopilotUse -Usage $table).State | Should -BeExactly $State
    }
    It 'places <Day> as <State>: <Why>' -ForEach $script:cueWindow {
        foreach ($key in 'Word', 'Edge', 'Last') {
            $expected = if ($State -eq 'Qualifying' -and $key -ne 'Word') { 'Other' } else { $State }
            (Get-LoaCopilotUse -Usage (Get-CueRow -Cells @{ $key = $Day })).State | Should -BeExactly $expected -Because "$key carries the day"
        }
    }
    It 'reads the window from the row itself' {
        (Get-LoaCopilotUse -Usage (Get-CueRow -Cells @{ Word = '2026-11-17'; Period = '28' })).State | Should -BeExactly 'Qualifying'
        $old = Get-LoaCopilotUse -Usage (Get-CueRow -Cells @{ Word = '2026-11-16'; Period = '28' })
        $old.State | Should -BeExactly 'None'
        $old.Sentence | Should -BeExactly 'The last recorded Copilot activity was on 16/11/2026, before the 28-day report period.'
        (Get-LoaCopilotUse -Usage (Get-CueRow -Cells @{ Word = '2026-11-16'; Period = '29' })).State | Should -BeExactly 'Qualifying'
    }
    It 'with <Name> a filled date is uncertain, an empty row stays a measured zero, and a count still counts' -ForEach $script:cueBadWindows {
        (Get-LoaCopilotUse -Usage (Get-CueRow -Cells ($Set + @{ Word = '2026-12-10' }))).State | Should -BeExactly 'Uncertain'
        (Get-LoaCopilotUse -Usage (Get-CueRow -Cells $Set)).State | Should -BeExactly 'None'
        (Get-LoaCopilotUse -Usage (Get-CueRow -Cells ($Set + @{ PromptsAll = '5' }))).State | Should -BeExactly 'Other' -Because 'a prompt count is for the period whatever its dates are'
    }
    It 'reads a date object as the UTC day it names, also one without a time zone' {
        $row = Get-CueRow
        foreach ($kind in 'Unspecified', 'Utc') {
            $row.'Word Copilot Last Activity Date' = [datetime]::new(2026, 9, 16, 0, 0, 0, [System.DateTimeKind]::$kind)
            (Get-LoaCopilotUse -Usage $row).State | Should -BeExactly 'Qualifying' -Because "$kind, the first day"
        }
    }
    It 'takes the strongest evidence when the columns disagree' {
        (Get-LoaCopilotUse -Usage (Get-CueRow -Cells @{ Last = '2025-11-05'; Word = '2026-12-10' })).State | Should -BeExactly 'Qualifying'
        (Get-LoaCopilotUse -Usage (Get-CueRow -Cells @{ Word = 'not-a-date'; Edge = '2026-12-10' })).State | Should -BeExactly 'Other'
        (Get-LoaCopilotUse -Usage (Get-CueRow -Cells @{ Word = '2025-11-05'; PromptsAll = '5' })).State | Should -BeExactly 'Other'
        (Get-LoaCopilotUse -Usage (Get-CueRow -Cells @{ Word = '2025-11-05'; Excel = 'not-a-date' })).State | Should -BeExactly 'Uncertain'
    }
    It 'a web Chat date does not turn the shared Chat column into work Chat' {
        (Get-LoaCopilotUse -Usage (Get-CueRow -Cells @{ Chat = '2026-12-10'; ChatWeb = '2026-12-10'; PromptsAll = '5'; PromptsWeb = '5' })).State | Should -BeExactly 'Other'
    }
    It 'names the last old date, and tells an empty row from a missing one' {
        $old = Get-LoaCopilotUse -Usage (Get-CueRow -Cells @{ Word = '2025-11-05'; Excel = '2026-01-20' })
        $old.InUse | Should -BeFalse
        $old.LastOldDate | Should -Be ([datetime]'2026-01-20')
        (Get-LoaCopilotUse -Usage (Get-CueRow)).LastOldDate | Should -BeNullOrEmpty
        (Get-LoaCopilotUse -Usage $null).State | Should -BeExactly 'NoRow'
        (Get-LoaCopilotUse -Usage $null).InUse | Should -BeFalse
    }
    It 'reads a date or count column it has never seen as other use, never as silence' {
        $row = Get-CueRow
        $row | Add-Member -NotePropertyName 'Whiteboard Last Activity Date' -NotePropertyValue '2026-12-10'
        (Get-LoaCopilotUse -Usage $row).State | Should -BeExactly 'Other'
        $row = Get-CueRow
        $row | Add-Member -NotePropertyName 'Prompts submitted for Agents' -NotePropertyValue '4'
        (Get-LoaCopilotUse -Usage $row).State | Should -BeExactly 'Other'
    }
    It 'the app list keeps its order and drops an old or unplaced date' {
        $row = Get-CueRow -Cells @{ Word = '2026-12-10'; Teams = '2026-12-01'; Excel = '2025-11-05'; Outlook = 'not-a-date'; Chat = '2026-12-09'; Edge = '2026-12-10' }
        Get-CopilotActiveApps -CopilotUsage $row | Should -Be @('Teams', 'Word', 'Chat')
        @(Get-CopilotActiveApps -CopilotUsage $row -WithRecency -Now $script:cueNow | ForEach-Object { "$($_.App) $($_.DaysAgo)" }) | Should -Be @('Teams 15', 'Word 6', 'Chat 7')
    }
}

Describe 'Finding 31 in the seat sweep' {
    It 'the grid holds a seat for use in an app, for other use and for an old date, on every idle route and on the guest card 100 books' {
        $grid = Import-PowerShellDataFile -Path (Join-Path $script:cueRoot 'tools\SeatSweep.Grid.psd1') -SkipLimitCheck
        foreach ($case in @(@('copWord', 'Qualifying'), @('copEdge', 'Other'), @('copOld', 'None'))) {
            $use = Get-LoaCopilotUse -Usage $grid.Traits[$case[0]].CopilotUsage
            $use.State | Should -BeExactly $case[1] -Because $case[0]
            [bool]$use.LastOldDate | Should -Be ($case[0] -eq 'copOld')
        }
        $expected = @{
            nonGuestNoActCopWord = 'copWord'; nonGuestNoActCopEdge = 'copEdge'; nonGuestNoActCopOld = 'copOld'; nonGuestNeverCopWord = 'never copWord'
            nonGuestDormantCopWord = 'dormant copWord'; nonGuestOdSyncStaleCopWord = 'odSyncOnly syncStaleSignIn copWord'
            gNoMbxCopEdge = 'guest noMbx copEdge'; gNoMbxCopOld = 'guest noMbx copOld'
        }
        foreach ($shape in $expected.Keys) { @($grid.Shapes[$shape]) -join ' ' | Should -BeExactly $expected[$shape] -Because $shape }
    }
}

Describe 'Finding 31 through the production collector' {
    BeforeAll {
        # A module-scope mock reads a global (dev-pipeline, Pester 5.7.1 scope); AfterAll removes it.
        Mock Invoke-MgGraphRequest -ModuleName GraphCollection { throw 'no token in a test' }
        Mock Download-GraphReport -ModuleName GraphCollection { @() }
        Mock Download-GraphReportNoPeriod -ModuleName GraphCollection { @() }
        Mock Write-Log -ModuleName GraphCollection { }
        Mock Write-Host -ModuleName GraphCollection { }
        Mock Invoke-GraphWithRetry -ModuleName GraphCollection {
            if ("$Uri" -notlike '*getMicrosoft365CopilotUsageUserDetail*') { throw 'only the per-user report is under test' }
            [System.IO.File]::WriteAllText($OutputFilePath, $global:CueReportBody)
        }
        # The body as the service sends it, through the production collector and the production lookup.
        function script:Read-CueReport {
            param([string]$Body)
            $global:CueReportBody = $Body
            $reports = Get-GraphReports -ReportPeriod 'D90' -SkippedWarnings ([System.Collections.Generic.List[string]]::new())
            $reports.copilotUsageLoaded | Should -BeTrue -Because 'the fixture must come through the real parser'
            return (Build-ReportLookups -Reports $reports).CopilotUsage[$script:cueUpn]
        }
        function script:New-CueJson {
            param([string]$Last, [string]$Word)
            return @{ value = @([ordered]@{ reportRefreshDate = '2026-12-14'; userPrincipalName = $script:cueUpn; displayName = 'Seat'; lastActivityDate = $Last
                wordCopilotLastActivityDate = $Word; copilotActivityUserDetailsByPeriod = @(@{ reportPeriod = 90 }) }) } | ConvertTo-Json -Depth 5
        }
    }
    AfterAll { Remove-Variable -Name CueReportBody -Scope Global -ErrorAction SilentlyContinue }

    It 'keeps all the report says, from the live header to the row: five prompts, the aggregate and Edge' {
        $row = Read-CueReport -Body (New-CueCsv -Cells @{ PromptsAll = '5'; ActiveDays = '2'; Last = '2026-12-10'; Edge = '2026-12-10' })
        $row.'Prompts submitted for All Apps' | Should -Be '5'
        $run = Invoke-CueSet (New-CueSeat -Copilot $row) -Only 'COPILOT'
        (Get-CueCard $run 'COPILOT_RECLAIM').Count | Should -Be 0
        Assert-CueMoney $run '0'
        (Get-CueCard $run 'COPILOT_WATCHLIST')[0].Text | Should -BeLike '*5 prompts*'
    }
    It 'still reads a column the parser renamed because it came twice' {
        $row = Read-CueReport -Body ((New-CueCsv -Cells @{ ChatWeb = '2026-12-10' }) -replace 'Copilot Chat Web Last Activity Date', 'Edge Last Activity Date')
        $row.PSObject.Properties.Name | Should -Contain 'Edge Last Activity Date_2'
        (Get-LoaCopilotUse -Usage $row).State | Should -BeExactly 'Other'
    }
    It 'the JSON form keeps the refresh date and the period, so its dates can be placed' {
        (Get-LoaCopilotUse -Usage (Read-CueReport -Body (New-CueJson -Last '2026-12-10' -Word '2025-11-05'))).State | Should -BeExactly 'Other'
        (Get-LoaCopilotUse -Usage (Read-CueReport -Body (New-CueJson -Last '2026-12-10' -Word '2026-12-10'))).State | Should -BeExactly 'Qualifying'
        (Get-LoaCopilotUse -Usage (Read-CueReport -Body (New-CueJson -Last '2025-11-05' -Word '2025-11-05'))).State | Should -BeExactly 'None'
    }
}

Describe 'Finding 31 card 100' {
    It '<Name> never books the Copilot license' -ForEach $script:cueSignals {
        foreach ($route in 'idle60', 'active') {
            $run = Invoke-CueSet (New-CueSeat -Route $route -Copilot (Get-CueRow -Cells $Cells)) -Only 'COPILOT'
            Assert-CueMoney $run '0'
            (Get-CueCard $run 'COPILOT_RECLAIM').Count | Should -Be 0
            $active = Get-CueCard $run 'COPILOT_ACTIVE'
            $review = Get-CueCard $run 'COPILOT_WATCHLIST'
            if ($State -eq 'Qualifying') {
                $active.Count | Should -Be 1
                $active[0].Text | Should -BeLike "*active in: $Says*"
                $review.Count | Should -Be 0
            } else {
                $active.Count | Should -Be 0
                $review.Count | Should -Be 1
                $review[0].Category | Should -BeExactly 'Copilot At Risk'
                Assert-CueHeld $review[0] -Because $route
                $review[0].Text | Should -BeLike "*$Says*"
                $review[0].Text | Should -Not -Match 'No Copilot activity recorded|training'
                @(Get-CuePackages $run).Count | Should -Be 0
            }
        }
    }
    It 'names every use of an active holder, work Chat beside an app included' {
        $run = Invoke-CueSet (New-CueSeat -Route 'active' -Copilot (Get-CueRow -Cells @{ Word = '2026-12-10'; ChatWork = '2026-12-10' })) -Only 'COPILOT'
        (Get-CueCard $run 'COPILOT_ACTIVE')[0].Text | Should -BeLike '*active in: Word (*), work Chat.*'
    }
    It 'an idle row books EUR 327.60 under the live, the documented and the old layout (control)' {
        foreach ($row in (Get-CueRow), (Get-CueRow -Header $script:cueDocumented), (Get-CueRow -Only $script:cueLegacyKeys)) {
            $run = Invoke-CueSet (New-CueSeat -Copilot $row) -Only 'COPILOT'
            (Get-CueCard $run 'COPILOT_RECLAIM')[0].Confidence | Should -Be 'High'
            Assert-CueMoney $run '327.60'
            $run.Row.'Savings Breakdown' | Should -BeExactly 'COPILOT_RECLAIM=327.60'
            @(Get-CuePackages $run) | Should -Be @('Reclaim unused Copilot licenses')
        }
    }
    It 'only old dates book EUR 327.60 as well, and the card names the last one' {
        $run = Invoke-CueSet (New-CueSeat -Copilot (Get-CueRow -Cells @{ Word = '2025-11-05'; Last = '2025-11-05' })) -Only 'COPILOT'
        Assert-CueMoney $run '327.60'
        (Get-CueCard $run 'COPILOT_RECLAIM')[0].Text | Should -BeLike '*last recorded Copilot activity was on 05/11/2025, before the 90-day report period*'
        (Get-CueCard $run 'COPILOT_RECLAIM')[0].Text | Should -Not -Match 'zero Copilot activity|no readiness' -Because 'there was use, before the period'
        $run.Row.'Copilot Active Apps' | Should -BeExactly ''
        $run.Row.'Copilot Last Activity' | Should -BeExactly '2025-11-05' -Because 'the column reports the cell'
    }
    It 'on an account at work, only old dates give the training card and name the last one' {
        $card = (Get-CueCard (Invoke-CueSet (New-CueSeat -Route 'active' -Copilot (Get-CueRow -Cells @{ Word = '2025-11-05' })) -Only 'COPILOT') 'COPILOT_WATCHLIST')[0]
        $card.Confidence | Should -Be 'Medium'
        $card.Text | Should -BeLike '*last recorded Copilot activity was on 05/11/2025*'
        $card.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }
    It 'an account the loaded report does not hold keeps its booking, and the card says so' {
        $run = Invoke-CueSet (New-CueSeat -Copilot $null) -Only 'COPILOT'
        Assert-CueMoney $run '327.60'
        (Get-CueCard $run 'COPILOT_RECLAIM')[0].Text | Should -BeLike '*Copilot usage report has no row for this account*'
        (Get-CueCard (Invoke-CueSet (New-CueSeat -Copilot (Get-CueRow)) -Only 'COPILOT') 'COPILOT_RECLAIM')[0].Text | Should -Not -BeLike '*no row*'
    }
    It 'a report that was not downloaded still books nothing (control)' {
        $run = Invoke-CueSet (New-CueSeat -Copilot $null -Without 'CopilotData') -Only 'COPILOT'
        Assert-CueMoney $run '0'
        (Get-CueCard $run 'COPILOT_RECLAIM')[0].Text | Should -BeLike '*Copilot usage report was unavailable*'
    }
}

Describe 'Finding 31 the idle-account cards' {
    It '<Route> with <Name>: the <Tag> card is held' -ForEach $script:cueRouteSignals {
        $run = Invoke-CueSet (New-CueSeat -Route $Route -Copilot (Get-CueRow -Cells $Cells))
        $card = Get-CueCard $run $Tag
        $card.Count | Should -Be 1 -Because 'the observation stays'
        Assert-CueHeld $card[0] -Because $Route
        $card[0].Text | Should -BeLike "*$Lead*"
        $card[0].Text | Should -BeLike "*$Says*"
        $card[0].Text | Should -BeLike '*This card proposes no license change*'
        Assert-CueMoney $run '0'
        $run.Csv.'Savings Breakdown' | Should -BeExactly ''
        $run.Csv.'Remediation Ineligible Tags' | Should -Match $Tag
        @(Get-CuePackages $run).Count | Should -Be 0
    }
    It '<Route> without Copilot use books EUR <Master> (control)' -ForEach $script:cueRoutes {
        $run = Invoke-CueSet (New-CueSeat -Route $Route -Copilot (Get-CueRow))
        Assert-CueMoney $run $Master
        @(Get-CuePackages $run).Count | Should -BeGreaterThan 0
    }
    It '<Route> with only old dates books EUR <Master> (control)' -ForEach $script:cueRoutes {
        Assert-CueMoney (Invoke-CueSet (New-CueSeat -Route $Route -Copilot (Get-CueRow -Cells @{ Word = '2025-11-05' }))) $Master
    }
    It 'card 050 repeats what the report says about an idle account' {
        $text = { param($row) (Get-CueCard (Invoke-CueSet (New-CueSeat -Copilot $row)) 'NO_ACTIVITY')[0].Text }
        & $text (Get-CueRow) | Should -BeLike '*Copilot usage was also measured for this account*none was found*'
        & $text (Get-CueRow -Cells @{ Word = '2025-11-05' }) | Should -BeLike '*last recorded Copilot activity was on 05/11/2025*'
        & $text $null | Should -BeLike '*Copilot usage report has no row for this account*'
        & $text $null | Should -Not -BeLike '*none was found*'
    }
    It 'a verified prompt in the audit log holds <Tag> as well' -ForEach @(@{ Route = 'never'; Tag = 'NEVER_SIGNED_IN' }, @{ Route = 'dormant'; Tag = 'DORMANT' }) {
        $run = Invoke-CueSet (New-CueSeat -Route $Route -Copilot (Get-CueRow) -AuditPrompts 2)
        $card = Get-CueCard $run $Tag
        Assert-CueHeld $card[0] -Because $Route
        $card[0].Text | Should -BeLike '*audit log shows a verified Copilot prompt*'
        Assert-CueMoney $run '0'
    }
    It 'a dormant admin is held on the same evidence' {
        $admin = @{ IsAdmin = $true; AdminRoles = 'Global Administrator'; AdminRolesDisplay = 'Global Administrator'; AdminPrivilegeLevel = 'High' }
        Assert-CueMoney (Invoke-CueSet (New-CueSeat -Route 'dormant' -Copilot (Get-CueRow) -Set $admin)) '803.64'
        $run = Invoke-CueSet (New-CueSeat -Route 'dormant' -Copilot (Get-CueRow -Cells @{ Word = '2026-12-10' }) -Set $admin)
        Assert-CueHeld (Get-CueCard $run 'DORMANT_ADMIN')[0]
        (Get-CueCard $run 'DORMANT_ADMIN')[0].Text | Should -BeLike '*whether the admin role is still needed*'
        Assert-CueMoney $run '0'
    }
    It 'an account the sign-in log reads as automation is held on the <Route> route' -ForEach @(@{ Route = 'never' }, @{ Route = 'dormant' }) {
        $automation = @{ NiSignatureVerdict = 'Automation'; NiEvidence = ' 5 events, 0 device-bound, 1 app.'; HasRecentNonInteractive = $true; DaysSinceNonInteractive = 2; LastNonInteractiveSignIn = '2026-12-14'; TeamsTotal = 5; HasAnyActivity = $true }
        Assert-CueMoney (Invoke-CueSet (New-CueSeat -Route $Route -Copilot (Get-CueRow) -Set $automation)) '803.64'
        $run = Invoke-CueSet (New-CueSeat -Route $Route -Copilot (Get-CueRow -Cells @{ Word = '2026-12-10' }) -Set $automation)
        $card = Get-CueCard $run 'AUTOMATION_ACCOUNT'
        $card.Count | Should -Be 1 -Because 'the seat reads as automation'
        Assert-CueHeld $card[0] -Because $Route
        $card[0].Text | Should -BeLike '*may run automated work*'
        Assert-CueMoney $run '0'
    }
    It 'a distribution-shape mailbox on the <Route> route is not converted' -ForEach @(@{ Route = 'never' }, @{ Route = 'dormant' }) {
        $shape = @{ EmailReceive = 500; EmailTotal = 500; EmailIntensity = 'High'; HasAnyActivity = $true; MailboxSizeMB = 2000 }
        Assert-CueMoney (Invoke-CueSet (New-CueSeat -Route $Route -Copilot (Get-CueRow) -Set $shape)) '803.64'
        $run = Invoke-CueSet (New-CueSeat -Route $Route -Copilot (Get-CueRow -Cells @{ Word = '2026-12-10' }) -Set $shape)
        $card = Get-CueCard $run 'SHARED_MBX_CANDIDATE'
        $card.Count | Should -Be 1 -Because 'the seat has the shape'
        Assert-CueHeld $card[0] -Because $Route
        $card[0].Text | Should -BeLike '*received 500 emails*'
        $card[0].Metadata.ContainsKey('ConversionBlocked') | Should -BeFalse -Because 'that marker would let 090, 256 and 260 propose a smaller plan beside it'
        Assert-CueMoney $run '0'
        @(Get-CuePackages $run).Count | Should -Be 0
        $duplicate = Invoke-CueSet (New-CueSeat -Route $Route -Skus 'SPE_E3', 'Microsoft_365_Copilot', 'EMS' -Copilot (Get-CueRow -Cells @{ Word = '2026-12-10' }) -Set $shape)
        $duplicate.Csv.'Savings Breakdown' | Should -BeExactly 'DUPLICATE=131.04' -Because 'a duplicate license is one whatever the mailbox does'
    }
    It 'a conversion that an archive already blocks lets no smaller plan through beside Copilot use, on the <Route> route' -ForEach @(@{ Route = 'never' }, @{ Route = 'dormant' }) {
        $shape = @{ EmailReceive = 500; EmailTotal = 500; EmailIntensity = 'High'; HasAnyActivity = $true; MailboxSizeMB = 2000; ArchiveStatus = 'Active' }
        $control = Get-CueCard (Invoke-CueSet (New-CueSeat -Route $Route -Copilot (Get-CueRow) -Set $shape)) 'SHARED_MBX_CANDIDATE'
        $control[0].Metadata['ConversionBlocked'] | Should -BeTrue -Because 'the control is the blocked arm'
        $run = Invoke-CueSet (New-CueSeat -Route $Route -Copilot (Get-CueRow -Cells @{ Word = '2026-12-10' }) -Set $shape)
        Assert-CueHeld (Get-CueCard $run 'SHARED_MBX_CANDIDATE')[0] -Because $Route
        Assert-CueMoney $run '0'
    }
    It 'an Exchange DLP hold and the Copilot hold stand on one card' {
        $card = Get-CueCard (Invoke-CueSet (New-CueSeat -Route 'idle60' -Copilot (Get-CueRow -Cells @{ Word = '2026-12-10' }) -DlpCovered)) 'NO_ACTIVITY'
        Assert-CueHeld $card[0]
        $card[0].Text | Should -BeLike '*Verify the remaining Exchange DLP licence*'
        $card[0].Text | Should -BeLike '*Word*'
        $card[0].Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeTrue
    }
    It 'a telephone hold and the Copilot hold stand on one card, on the <Route> route' -ForEach @(@{ Route = 'never'; Tag = 'NEVER_SIGNED_IN' }, @{ Route = 'dormant'; Tag = 'DORMANT' }, @{ Route = 'idle60'; Tag = 'NO_ACTIVITY' }) {
        $skus = 'SPE_E3', 'MCOEV', 'Microsoft_365_Copilot'
        $phone = Get-CueCard (Invoke-CueSet (New-CueSeat -Route $Route -Skus $skus -Copilot (Get-CueRow))) $Tag
        $phone[0].Text | Should -BeLike '*Verify the telephone service of this account first.*' -Because 'the control is held over Teams Phone alone'
        $run = Invoke-CueSet (New-CueSeat -Route $Route -Skus $skus -Copilot (Get-CueRow -Cells @{ Word = '2026-12-10' }))
        $card = Get-CueCard $run $Tag
        Assert-CueHeld $card[0] -Because $Route
        $card[0].Text | Should -BeLike '*Verify the telephone service of this account first.*'
        $card[0].Text | Should -BeLike '*Copilot use is recorded*Word*'
        $card[0].Metadata.ContainsKey('TeamsPhoneBlockedSkus') | Should -BeTrue
        Assert-CueMoney $run '0'
        @(Get-CuePackages $run).Count | Should -Be 0
    }
    It 'a conversion held over Teams Phone lets no smaller plan through beside Copilot use either, on the <Route> route' -ForEach @(@{ Route = 'never' }, @{ Route = 'dormant' }) {
        $shape = @{ EmailReceive = 500; EmailTotal = 500; EmailIntensity = 'High'; HasAnyActivity = $true; MailboxSizeMB = 2000 }
        $run = Invoke-CueSet (New-CueSeat -Route $Route -Skus 'SPE_E3', 'MCOEV', 'Microsoft_365_Copilot' -Copilot (Get-CueRow -Cells @{ Word = '2026-12-10' }) -Set $shape)
        $card = Get-CueCard $run 'SHARED_MBX_CANDIDATE'
        Assert-CueHeld $card[0] -Because $Route
        $card[0].Text | Should -BeLike '*Verify the telephone service of this account first.*'
        $card[0].Metadata.ContainsKey('ConversionBlocked') | Should -BeFalse
        Assert-CueMoney $run '0'
    }
    It 'no large-mailbox card asks to remove the license beside it' {
        $big = @{ MailboxSizeMB = 20480 }
        (Get-CueCard (Invoke-CueSet (New-CueSeat -Copilot (Get-CueRow) -Set $big)) 'COLD_STORAGE').Count | Should -Be 1 -Because 'the control reaches the card'
        (Get-CueCard (Invoke-CueSet (New-CueSeat -Copilot (Get-CueRow -Cells @{ Word = '2026-12-10' }) -Set $big)) 'COLD_STORAGE').Count | Should -Be 0
    }
    It 'a duplicate license is still reported on the <Route> route, and it is all the row books' -ForEach @(@{ Route = 'never' }, @{ Route = 'dormant' }, @{ Route = 'idle60' }, @{ Route = 'idle6' }, @{ Route = 'sync' }) {
        $skus = 'SPE_E3', 'Microsoft_365_Copilot', 'EMS'
        $word = Get-CueRow -Cells @{ Word = '2026-12-10' }
        $duplicate = Get-CueCard (Invoke-CueSet (New-CueSeat -Route 'active' -Copilot $word -Skus $skus)) 'DUPLICATE'
        $duplicate[0].Savings | Should -BeGreaterThan 0 -Because 'the active account gives the figure'
        $run = Invoke-CueSet (New-CueSeat -Route $Route -Copilot $word -Skus $skus)
        Assert-CueMoney $run $duplicate[0].Savings
        $run.Csv.'Savings Breakdown' | Should -BeLike 'DUPLICATE=*'
    }
    It 'no other card takes the whole license on the <Route> route of a forwarding mailbox (card 135)' -ForEach @(@{ Route = 'never' }, @{ Route = 'dormant' }, @{ Route = 'idle6' }) {
        $forward = @{ ForwardingTarget = 'desk@partner.example'; ForwardingIsExternal = $true; DeliverAndForward = $false; EmailIntensity = 'Low' }
        $control = Invoke-CueSet (New-CueSeat -Route $Route -Copilot (Get-CueRow) -Set $forward) -Only 'FORWARDING_MAILBOX'
        Assert-CueMoney $control '803.64'
        foreach ($case in @(@('Word', '2026-12-10', 'Copilot (Word)'), @('Edge', '2026-12-10', 'Copilot (Edge)'), @('Word', 'soon', 'recent Copilot use is uncertain'))) {
            $run = Invoke-CueSet (New-CueSeat -Route $Route -Copilot (Get-CueRow -Cells @{ $case[0] = $case[1] }) -Set $forward)
            $card = Get-CueCard $run 'FORWARDING_MAILBOX'
            $card[0].Savings | Should -Be 0 -Because $case[2]
            $card[0].Confidence | Should -Be 'Review'
            $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
            $card[0].Text.Contains($case[2]) | Should -BeTrue -Because $card[0].Text
            if ($case[1] -eq 'soon') { $card[0].Text | Should -Not -Match 'also shows|active non-email|argues against' -Because 'an unreadable date is no confirmed use' }
            Assert-CueMoney $run '0'
        }
    }
    It 'a guest keeps the guest review and its figure, at Review, and the card names the Copilot use (card 125)' {
        $guest = @{ IsGuest = $true; UserType = 'Guest'; IsGuestWithLicense = $true; MailboxType = ''; MailboxLocation = 'None'; HasExchangeEntitlement = $false; MailboxSizeMB = $null; Mailbox = $null }
        $of = {
            param($cells)
            $seat = New-CueSeat -Route 'idle6' -Copilot (Get-CueRow -Cells $cells) -Set $guest
            $seat.Tenant.Remove('ExoConnected')   # no mailbox question on this card, so its confidence is about the guest's activity alone
            (Get-CueCard (Invoke-CueSet $seat -Only 'GUEST_REVIEW') 'GUEST_REVIEW')[0]
        }
        $idle = & $of @{}
        $used = & $of @{ Word = '2026-12-10' }
        $idle.Confidence | Should -Be 'High' -Because 'the control is an idle guest'
        $idle.Text | Should -Not -Match 'shows activity'
        $used.Confidence | Should -Be 'Review'
        $used.Text | Should -BeLike '*shows activity in the period (Copilot: Word)*'
        $undated = & $of @{ Word = 'soon' }
        $undated.Confidence | Should -Be 'Review'
        $undated.Text | Should -BeLike '*recent Copilot use is uncertain*'
        $undated.Text | Should -Not -Match 'shows activity'
        $used.Savings | Should -Be $idle.Savings -Because 'the removal rests on the guest status (owner ruling)'
    }
    It 'a mailbox read over POP3 is not cut down to a mail plan beside Copilot use (card 130)' {
        $legacy = @{ EmailSend = 50; EmailReceive = 100; EmailRead = 0; EmailTotal = 150; EmailIntensity = 'Medium'; HasAnyActivity = $true; EmailApp = [pscustomobject]@{ 'POP3 App' = 'True' } }
        $of = { param($cells) Invoke-CueSet (New-CueSeat -Route 'idle6' -AllMeasured -Copilot (Get-CueRow -Cells $cells) -Set $legacy) -Only 'LEGACY_SERVICE' }
        $control = & $of @{}
        (Get-CueCard $control 'LEGACY_SERVICE')[0].Savings | Should -BeGreaterThan 0 -Because 'the control books'
        foreach ($case in @(@('Word', '2026-12-10', 'Copilot (Word)'), @('Word', 'soon', 'recent Copilot use is uncertain'))) {
            $run = & $of @{ $case[0] = $case[1] }
            Assert-CueMoney $run '0'
            if ($case[1] -eq 'soon') { (Get-CueCard $run 'LEGACY_SERVICE')[0].Text | Should -Not -Match 'also shows|working user' -Because 'an unreadable date is no confirmed use' }
            (Get-CueCard $run 'LEGACY_SERVICE')[0].Text.Contains($case[2]) | Should -BeTrue -Because (Get-CueCard $run 'LEGACY_SERVICE')[0].Text
        }
    }
    It 'a Teams Copilot date is Teams use for <Card>' -ForEach @(
        @{ Card = 'the suite without Teams (090)'; Tag = 'TEAMS_UNBUNDLING'; Skus = 'SPE_E3', 'Microsoft_365_Copilot' }
        @{ Card = 'standalone Teams shelfware (091)'; Tag = 'TEAMS_STANDALONE_SHELFWARE'; Skus = 'Microsoft_Teams_EEA_New', 'Microsoft_365_Copilot' }
        @{ Card = 'the Exchange-only plan (256)'; Tag = 'EXO_ONLY_DOWNGRADE'; Skus = 'SPE_E3', 'Microsoft_365_Copilot' }
    ) {
        $of = { param($cells) Get-CueCard (Invoke-CueSet (New-CueSeat -Route 'active' -AllMeasured -Skus $Skus -Copilot (Get-CueRow -Cells $cells)) -Only $Tag) $Tag }
        (& $of @{ Word = '2026-12-10' }).Count | Should -Be 1 -Because 'Copilot in Word says nothing about Teams'
        (& $of @{ Teams = '2025-11-05' }).Count | Should -Be 1 -Because 'an old date is no recent use'
        foreach ($cells in @{ Teams = '2026-12-10' }, @{ Teams = 'soon' }, @{ Teams = '2026-12-10'; Refresh = '' }) { (& $of $cells).Count | Should -Be 0 -Because ($cells | ConvertTo-Json -Compress) }
    }
    It 'use in the last 90 days protects an account that holds no Copilot license today' {
        $run = Invoke-CueSet (New-CueSeat -Route 'idle60' -Skus 'SPE_E3' -Copilot (Get-CueRow -Cells @{ Word = '2026-12-10' }))
        Assert-CueHeld (Get-CueCard $run 'NO_ACTIVITY')[0]
        Assert-CueMoney $run '0'
    }
    It 'beside a card 050 that is not held, a duplicate still stands down (control, BF-051)' {
        (Get-CueCard (Invoke-CueSet (New-CueSeat -Copilot (Get-CueRow) -Skus 'SPE_E3', 'Microsoft_365_Copilot', 'EMS')) 'DUPLICATE').Count | Should -Be 0
    }
    It 'the right-sizing view proposes no smaller base for a held account, and still does for an idle one' {
        $view = {
            param($cells)
            $run = Invoke-CueSet (New-CueSeat -Route 'idle6' -AllMeasured -Copilot (Get-CueRow -Cells $cells))
            Build-TargetLicenseModel -UserRow $run.Csv -SkuData $script:cueSku -PlanContext @{ Family = 'Enterprise' }
        }
        (& $view @{}).DeltaBaseAnnualEUR | Should -BeGreaterThan 0 -Because 'the control has a smaller base'
        $held = & $view @{ Word = '2026-12-10' }
        $held.DeltaBaseAnnualEUR | Should -Be 0
        $held.BlockCodes | Should -Contain 'RECENT_COPILOT_USE'
        $held.Evidence | Should -BeLike '*recent Copilot use is recorded or cannot be ruled out*Target base kept as current*'
    }
}
