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
    # One account per card that proposes a smaller plan on the kind of work. Amount = what the row books without a Copilot report row.
    # Kept = what it books with a recent Word date and Word on the web recorded (0 = held). Was / Tag = the card before and after.
    $script:cuePlans = @(
        @{ Plan = '255';       Was = 'E3_TO_E1';            Tag = 'E3_TO_E1';            Amount = '371.64'; Kept = '371.64' }
        @{ Plan = '190';       Was = 'E3_TO_E1';            Tag = 'E3_TO_E1';            Amount = '226.56'; Kept = '226.56' }
        @{ Plan = '145';       Was = 'BIZ_DOWNGRADE';       Tag = 'BIZ_DOWNGRADE';       Amount = '76.44';  Kept = '76.44' }
        @{ Plan = 'rescueE1';  Was = 'FRONTLINE_RESCUE';    Tag = 'FRONTLINE_RESCUE';    Amount = '340.44'; Kept = '340.44' }
        @{ Plan = 'cloudPcE3'; Was = 'FRONTLINE';           Tag = 'FRONTLINE';           Amount = '256.44'; Kept = '256.44' }
        @{ Plan = '256';       Was = 'EXO_ONLY_DOWNGRADE';  Tag = 'EXO_ONLY_DOWNGRADE';  Amount = '354.36'; Kept = '0' }
        @{ Plan = 'rescueF3';  Was = 'FRONTLINE_RESCUE';    Tag = 'FRONTLINE_BLOCKED';   Amount = '68.16';  Kept = '0' }
        @{ Plan = '081';       Was = 'FRONTLINE_DOWNGRADE'; Tag = 'FRONTLINE_DOWNGRADE'; Amount = '60.24';  Kept = '0' }
        @{ Plan = '265';       Was = 'F3_TO_F1';            Tag = 'F3_TO_F1';            Amount = '76.32';  Kept = '0' }
        @{ Plan = '275';       Was = 'EXO_SHELFWARE';       Tag = 'EXO_SHELFWARE';       Amount = '42.00';  Kept = '0' }
    )
    # Evidence that does not fit a plan without desktop apps, on an account with Word alone on the web.
    $script:cueMisfits = @(
        @{ Name = 'Excel beside Word';             Cells = @{ Word = '2026-12-10'; Excel = '2026-12-10' }; Says = 'no web or mobile use of Excel' }
        @{ Name = 'Outlook';                       Cells = @{ Outlook = '2026-12-10' };                    Says = 'no web or mobile use of Outlook' }
        @{ Name = 'an unreadable Excel date';      Cells = @{ Word = '2026-12-10'; Excel = 'x' };          Says = 'does not show in which app' }
        @{ Name = 'an unreadable date alone';      Cells = @{ Teams = 'x' };                               Says = 'does not show in which app' }
        @{ Name = 'prompts with no app named';     Cells = @{ PromptsAll = '5' };                          Says = 'does not show in which app' }
        @{ Name = 'an old Word date and prompts';  Cells = @{ Word = '2025-11-05'; PromptsAll = '5' };     Says = 'does not show in which app' }
    )
    $script:cueFits = @(
        @{ Name = 'Word';                         Cells = @{ Word = '2026-12-10'; Last = '2026-12-10'; PromptsAll = '5' } }
        @{ Name = 'Chat, Edge and Loop';          Cells = @{ ChatWork = '2026-12-10'; Edge = '2026-12-10'; Loop = '2026-12-10' } }
        @{ Name = 'Teams';                        Cells = @{ Teams = '2026-12-10' } }
        @{ Name = 'only dates before the period'; Cells = @{ Word = '2025-11-05'; Excel = '2025-11-05' } }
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
            AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:cueSku; ReportPeriod = 'D90'; InactiveSignInDays = 90; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; UserLicenseOffTokensMap = $inventory.UserLicenseOffTokensMap; Lookups = $lookups
            ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true; TenantFamily = 'Enterprise'; ManagedDevicesLoaded = $true
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = $(if ($DlpCovered) { 'Partial' } else { 'Complete' })
                DlpPolicies = @(if ($DlpCovered) { [pscustomobject]@{ Name = 'Mail policy'; Mode = 'Enable'; Enabled = $true; ExchangeLocation = @('All') } }) }
            AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData' | Where-Object { $_ -notin $Without })
        }
        $context = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -SkuData $script:cueSku -Thresholds $thresholds -Now $script:cueNow `
            -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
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
        # As the orchestrator stamps it. A tree without the function has no such column, and its rows read as before.
        if (Get-Command Get-LoaCopilotPlanEvidence -ErrorAction SilentlyContinue) { $Seat.Ctx.CopilotPlanEvidence = Get-LoaCopilotPlanEvidence -Ctx $Seat.Ctx -Tenant $Seat.Tenant }
        $Seat.Ctx.AvdEvidence = Get-LoaAvdEvidenceLabel -Tenant $Seat.Tenant   # as the orchestrator stamps it: the view reads the cell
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
    # The accounts of $cuePlans: active, no desktop Office, Word on the web unless -Set says otherwise. -Cells $null = no report row.
    function script:New-CuePlanSeat {
        param([string]$Plan, [AllowNull()] $Cells, [hashtable]$Set = @{}, [string[]]$Copilot = 'Microsoft_365_Copilot')
        $facts = @{ UsesWeb = $true; WebApps = [string[]]@('Word'); TeamsTotal = 20; TeamsUsesWeb = $true; ODStorageMB = 0; ODUsedBytes = 0; MailboxSizeMB = 10 }
        $noMail = @{ EmailSend = 0; EmailReceive = 0; EmailRead = 0; EmailTotal = 0; MailboxSizeMB = 1 }
        $archive = @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 60000 }
        $policies = @{ MatchedScopedCaPolicy = $true; CaPolicies = 'Require MFA'; MdoCoverageNonBuiltIn = $true; MdoPolicyCoverage = 'Standard' }
        $noApps = @{ UsesWeb = $false; WebApps = [string[]]@(); TeamsTotal = 0; TeamsUsesWeb = $false }
        $shape = switch ($Plan) {
            '255'       { @{ Skus = @('SPE_E3');                            Set = @{ MailboxSizeMB = 3000 } } }
            '190'       { @{ Skus = @('ENTERPRISEPACK');                    Set = @{ MailboxSizeMB = 3000 }; Business = $true } }
            '145'       { @{ Skus = @('O365_BUSINESS_PREMIUM');             Set = @{}; Business = $true } }
            '256'       { @{ Skus = @('Microsoft_365_E3_(no_Teams)');       Set = $noApps + @{ MailboxSizeMB = 60000 } } }
            'f3'        { @{ Skus = @('SPE_E3');                            Set = @{} } }
            'f1'        { @{ Skus = @('SPE_E3');                            Set = $noMail } }
            'rescueE1'  { @{ Skus = @('SPE_E3');                            Set = $archive } }
            'rescueF3'  { @{ Skus = @('SPB');                               Set = $archive + $policies; Business = $true } }
            'cloudPcE3' { @{ Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB');      Set = @{ HasCpcEnterprise = $true } } }
            '081'       { @{ Skus = @('STANDARDPACK');                      Set = @{} } }
            '081f1'     { @{ Skus = @('STANDARDPACK');                      Set = $noMail } }
            '265'       { @{ Skus = @('SPE_F1', 'EXCHANGESTANDARD', 'E3_VDA_only'); Set = $noMail } }
            '275'       { @{ Skus = @('EXCHANGESTANDARD', 'O365_BUSINESS'); Set = $noMail } }
            '275alone'  { @{ Skus = @('EXCHANGESTANDARD');                  Set = $noMail } }
            '260'       { @{ Skus = @('SPB');                               Set = @{ MailboxSizeMB = 3000 }; Business = $true } }
            '279'       { @{ Skus = @('OFFICESUBSCRIPTION');                Set = @{} } }
            default     { throw "no account for plan $Plan" }
        }
        foreach ($key in $shape.Set.Keys) { $facts[$key] = $shape.Set[$key] }
        foreach ($key in $Set.Keys) { $facts[$key] = $Set[$key] }
        $row = if ($null -ne $Cells) { Get-CueRow -Cells $Cells } else { $null }
        $seat = New-CueSeat -Route active -Skus @($shape.Skus + $Copilot) -Copilot $row -AllMeasured -Set $facts
        # Register item 35: cards 080 and 081 name F1 only on a measured zero for sends, receives and reads, as card 265 does.
        if ($Plan -in 'f1', '081f1') { $seat.Ctx.Email = [pscustomobject]@{ 'Send Count' = 0; 'Receive Count' = 0; 'Read Count' = 0 } }
        if ($shape.Business) {
            $seat.Tenant.TenantFamily = 'Business'; $seat.Tenant.CombinedArbitrageSeats = 20; $seat.Tenant.BusinessFamilyConsumed = 10
            foreach ($key in 'E1ToBasicEligible', 'E3ToBpEligible', 'AppsEntToBizEligible') { $seat.Tenant[$key] = $true }
        }
        if ($Plan -eq 'cloudPcE3') {   # the Phone System plan of the E5 is off, so nothing but the plan is asked
            $seat.Tenant.UserLicenseOffTokensMap[$script:cueUpn] = @{ SPE_E5 = [System.Collections.Generic.HashSet[string]]::new([string[]]@('MCOEV'), [StringComparer]::OrdinalIgnoreCase) }
        }
        return $seat
    }
    function script:Get-CueTarget {
        param($Run, [string]$Family = 'Enterprise')
        return Build-TargetLicenseModel -UserRow $Run.Csv -SkuData $script:cueSku -PlanContext @{ Family = $Family }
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

Describe 'Finding 31 plan changes: what the reader tells apart' {
    It 'keeps an unreadable app beside a readable one' {
        $use = Get-LoaCopilotUse -Usage (Get-CueRow -Cells @{ Word = '2026-12-10'; Edge = '2026-12-10'; Excel = 'x'; Teams = '2026-12-15' })
        $use.State | Should -BeExactly 'Qualifying'
        $use.Apps | Should -Be @('Word', 'Edge')
        $use.Unreadable | Sort-Object | Should -Be @('Excel', 'Teams')
        $use.Unnamed | Should -BeFalse
    }
    It 'says that no app is named only where the row names none' {
        (Get-LoaCopilotUse -Usage (Get-CueRow -Cells @{ PromptsAll = '5'; ActiveDays = '2' })).Unnamed | Should -BeTrue
        (Get-LoaCopilotUse -Usage (Get-CueRow -Cells @{ Word = '2025-11-05'; Last = '2026-12-10' })).Unnamed | Should -BeTrue -Because 'an old Word date explains no recent use'
        (Get-LoaCopilotUse -Usage (Get-CueRow -Cells @{ ChatWeb = '2026-12-10'; PromptsAll = '5' })).Unnamed | Should -BeFalse
        (Get-LoaCopilotUse -Usage (Get-CueRow)).Unnamed | Should -BeFalse
    }
    It 'writes <Cell> for <Name> and reads the same parts back' -ForEach @(
        @{ Name = 'two apps';          Cells = @{ Word = '2026-12-10'; Teams = '2026-12-10' }; Cell = 'Recent use: Teams, Word';               Apps = @('Teams', 'Word'); Bad = @();        Unnamed = $false }
        @{ Name = 'an unreadable app'; Cells = @{ Word = '2026-12-10'; Excel = 'x' };          Cell = 'Recent use: Word; Not readable: Excel'; Apps = @('Word');          Bad = @('Excel'); Unnamed = $false }
        @{ Name = 'no app named';      Cells = @{ PromptsAll = '5' };                          Cell = 'Recent use: app not named';             Apps = @();                Bad = @();        Unnamed = $true }
        @{ Name = 'only an old date';  Cells = @{ Word = '2025-11-05' };                       Cell = 'No recent use';                         Apps = @();                Bad = @();        Unnamed = $false }
        @{ Name = 'no row';            Cells = $null;                                          Cell = 'No report row';                         Apps = @();                Bad = @();        Unnamed = $false }
    ) {
        $run = Invoke-CueSet (New-CuePlanSeat -Plan 255 -Cells $Cells)
        $run.Csv.'Copilot Plan Evidence' | Should -BeExactly $Cell
        $back = ConvertFrom-LoaCopilotPlanEvidence -Text $run.Csv.'Copilot Plan Evidence'
        $back.Apps -join ',' | Should -BeExactly ($Apps -join ',')
        $back.Unreadable -join ',' | Should -BeExactly ($Bad -join ',')
        $back.Unnamed | Should -Be $Unnamed
        $back.InUse | Should -Be ($Apps.Count + $Bad.Count -gt 0 -or $Unnamed)
    }
    It 'writes nothing where the report was not collected, and text it does not know protects' {
        $seat = New-CueSeat -Route active -Copilot $null -Without 'CopilotData'
        Get-LoaCopilotPlanEvidence -Ctx $seat.Ctx -Tenant $seat.Tenant | Should -BeExactly ''
        (ConvertFrom-LoaCopilotPlanEvidence -Text '').InUse | Should -BeFalse
        (ConvertFrom-LoaCopilotPlanEvidence -Text 'something else').InUse | Should -BeTrue
    }
}

Describe 'Finding 31 plan changes: the cards' {
    It '<Plan> books <Amount> without a Copilot report row (control)' -ForEach $script:cuePlans {
        $run = Invoke-CueSet (New-CuePlanSeat -Plan $Plan -Cells $null)
        Assert-CueMoney $run $Amount
        $card = Get-CueCard $run $Was
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be ([decimal]::Parse($Amount, [cultureinfo]::InvariantCulture))
        $card[0].Text | Should -Not -Match 'Copilot use is recorded|audit log shows'
        @(Get-CuePackages $run).Count | Should -BeGreaterThan 0
    }
    It '<Plan> with a recent Word date and Word on the web gives <Kept>' -ForEach $script:cuePlans {
        $run = Invoke-CueSet (New-CuePlanSeat -Plan $Plan -Cells @{ Word = '2026-12-10' })
        Assert-CueMoney $run $Kept
        $card = Get-CueCard $run $Tag
        $card.Count | Should -Be 1
        $card[0].Text | Should -BeLike '*Copilot use is recorded in the 90-day report period: Word.*'
        if ($Kept -eq '0') {
            Assert-CueHeld $card[0]
            $card[0].Text | Should -BeLike '*No smaller plan is proposed on this card until that use is reviewed.'
            foreach ($key in 'ExchangeTargetSkus', 'RequiredArchiveSkus', 'PlanTargetSku') { $card[0].Metadata.ContainsKey($key) | Should -BeFalse }
            @(Get-CuePackages $run | Where-Object { $_ -match '^(Downgrade|Reclaim zero-activity)' }).Count | Should -Be 0
        } else {
            $card[0].Text | Should -Match '[Ss]avings: \S+( \(\S+\))?\.$' -Because 'the amount stays the last sentence'
        }
    }
    It 'the held card of <Plan> gives the reason of its own plan' -ForEach @(
        @{ Plan = '256';      Tag = 'EXO_ONLY_DOWNGRADE';  Reason = 'A standalone Exchange Online plan includes a mailbox and no Word, Excel, PowerPoint, OneNote, Teams or OneDrive.' }
        @{ Plan = 'f3';       Tag = 'FRONTLINE_BLOCKED';   Reason = 'A Frontline plan has no desktop apps, at most a 2 GB mailbox and 2 GB of OneDrive storage.' }
        @{ Plan = 'f1';       Tag = 'FRONTLINE_BLOCKED';   Reason = 'Microsoft 365 F1 has read-only web apps, no desktop apps and no mailbox of its own.' }
        @{ Plan = 'rescueF3'; Tag = 'FRONTLINE_BLOCKED';   Reason = 'A Frontline plan has no desktop apps, at most a 2 GB mailbox and 2 GB of OneDrive storage.' }
        @{ Plan = '081';      Tag = 'FRONTLINE_DOWNGRADE'; Reason = 'A Frontline plan has no desktop apps, at most a 2 GB mailbox and 2 GB of OneDrive storage.' }
        @{ Plan = '081f1';    Tag = 'FRONTLINE_DOWNGRADE'; Reason = 'Microsoft 365 F1 has read-only web apps, no desktop apps and no mailbox of its own.' }
        @{ Plan = '265';      Tag = 'F3_TO_F1';            Reason = 'Microsoft 365 F1 has read-only web apps, no desktop apps and no mailbox of its own.' }
        @{ Plan = '275';      Tag = 'EXO_SHELFWARE';       Reason = 'Copilot needs an Exchange Online mailbox to work with email, calendar and meetings.' }
    ) {
        $card = (Get-CueCard (Invoke-CueSet (New-CuePlanSeat -Plan $Plan -Cells @{ Word = '2026-12-10' })) $Tag)[0]
        Assert-CueHeld $card
        $card.Text.Contains(" $Reason ") | Should -BeTrue -Because $card.Text
    }
    It 'a Frontline move (<Plan>) is held, and Office 365 E1 books on its own rule' -ForEach @(
        @{ Plan = 'f3'; Amount = '366.96' }, @{ Plan = 'f1'; Amount = '443.28' }
    ) {
        Assert-CueMoney (Invoke-CueSet (New-CuePlanSeat -Plan $Plan -Cells $null)) $Amount
        $fits = Invoke-CueSet (New-CuePlanSeat -Plan $Plan -Cells @{ Word = '2026-12-10' })
        Assert-CueHeld (Get-CueCard $fits 'FRONTLINE_BLOCKED')[0]
        (Get-CueCard $fits 'FRONTLINE').Count | Should -Be 0
        Assert-CueMoney $fits '371.64'
        @(Get-CuePackages $fits) | Should -Be @('Downgrade E3 to E1')
        $misfit = Invoke-CueSet (New-CuePlanSeat -Plan $Plan -Cells @{ Excel = '2026-12-10' })
        Assert-CueMoney $misfit '0'
        @(Get-CuePackages $misfit).Count | Should -Be 0
    }
    It '<Plan> is held with <Name>' -ForEach @(foreach ($plan in '255', '190', '145', 'rescueE1') { foreach ($misfit in $script:cueMisfits) { $misfit + @{ Plan = $plan } } }) {
        $run = Invoke-CueSet (New-CuePlanSeat -Plan $Plan -Cells $Cells)
        Assert-CueMoney $run '0'
        $tag = @{ '255' = 'E3_TO_E1'; '190' = 'E3_TO_E1'; '145' = 'BIZ_DOWNGRADE'; 'rescueE1' = 'FRONTLINE_BLOCKED' }[$Plan]
        $card = Get-CueCard $run $tag
        Assert-CueHeld $card[0]
        $card[0].Text | Should -BeLike "*$Says*"
        @(Get-CuePackages $run | Where-Object { $_ -match 'Downgrade|never-activated' }).Count | Should -Be 0 -Because 'no other card may name a plan without desktop apps either'
    }
    It '<Plan> keeps its amount with <Name>' -ForEach @(foreach ($plan in @{ Plan = '255'; Amount = '371.64' }, @{ Plan = '190'; Amount = '226.56' }, @{ Plan = '145'; Amount = '76.44' }) { foreach ($fit in $script:cueFits) { $fit + $plan } }) {
        Assert-CueMoney (Invoke-CueSet (New-CuePlanSeat -Plan $Plan -Cells $Cells)) $Amount
    }
    It 'mobile use of the same app fits as well, and another app on the web does not' {
        $mobile = @{ UsesWeb = $false; WebApps = [string[]]@(); UsesMobile = $true; MobileApps = [string[]]@('Word') }
        Assert-CueMoney (Invoke-CueSet (New-CuePlanSeat -Plan 255 -Cells @{ Word = '2026-12-10' } -Set $mobile)) '371.64'
        Assert-CueMoney (Invoke-CueSet (New-CuePlanSeat -Plan 255 -Cells @{ Word = '2026-12-10' } -Set @{ WebApps = [string[]]@('Outlook') })) '0'
    }
    It '256 is held for <Name> alone' -ForEach @(
        @{ Name = 'Outlook'; Cells = @{ Outlook = '2026-12-10' } }, @{ Name = 'web Chat'; Cells = @{ ChatWeb = '2026-12-10' } }, @{ Name = 'an unreadable date'; Cells = @{ Word = 'x' } }
    ) {
        $run = Invoke-CueSet (New-CuePlanSeat -Plan 256 -Cells $Cells)
        Assert-CueMoney $run '0'
        Assert-CueHeld (Get-CueCard $run 'EXO_ONLY_DOWNGRADE')[0]
    }
    It '275 is a Tier 1 card where the plan is the only paid license, and held it books nothing: a Tier 1 zero would fill in the whole cost' {
        # The report still lists a person whose Copilot license was removed less than 180 days ago.
        $open = Invoke-CueSet (New-CuePlanSeat -Plan 275alone -Cells $null -Copilot @())
        (Get-CueCard $open 'EXO_SHELFWARE')[0].Tier | Should -Be 1
        Assert-CueMoney $open '42.00'
        $held = Invoke-CueSet (New-CuePlanSeat -Plan 275alone -Cells @{ Word = '2026-12-10' } -Copilot @())
        Assert-CueHeld (Get-CueCard $held 'EXO_SHELFWARE')[0]
        Assert-CueMoney $held '0'
    }
    It 'a held move to E1 does not release a move to Exchange alone' {
        $emailOnly = @{ MailboxSizeMB = 10 }
        Assert-CueMoney (Invoke-CueSet (New-CuePlanSeat -Plan 256 -Cells $null -Set $emailOnly)) '366.60'
        $run = Invoke-CueSet (New-CuePlanSeat -Plan 256 -Cells @{ Word = '2026-12-10' } -Set $emailOnly)
        Assert-CueHeld (Get-CueCard $run 'E3_TO_E1')[0]
        Assert-CueHeld (Get-CueCard $run 'EXO_ONLY_DOWNGRADE')[0]
        Assert-CueMoney $run '0'
        @(Get-CuePackages $run).Count | Should -Be 0
    }
    It 'a verified prompt in the audit log holds <Plan> where the report shows no use' -ForEach @(@{ Plan = '255'; Tag = 'E3_TO_E1' }, @{ Plan = '256'; Tag = 'EXO_ONLY_DOWNGRADE' }, @{ Plan = '081'; Tag = 'FRONTLINE_DOWNGRADE' }) {
        foreach ($cells in $null, @{}) {
            $seat = New-CuePlanSeat -Plan $Plan -Cells $cells
            $seat.Tenant.AuditLogLoaded = $true; $seat.Tenant.AuditLogProfile = @{ $script:cueUpn = @{} }; $seat.Tenant.AuditLogConfirmedFamilies = $script:cueFamilies
            $seat.Ctx.CopilotPrompts = 1
            $run = Invoke-CueSet $seat
            $card = (Get-CueCard $run $Tag)[0]
            Assert-CueHeld $card
            $card.Text | Should -BeLike '*The audit log shows a verified Copilot prompt for this account.*'
            $run.Csv.'Copilot Plan Evidence' | Should -BeExactly 'Verified prompt in the audit log'
        }
    }
    It 'an audit prompt beside an app that fits changes nothing' {
        $seat = New-CuePlanSeat -Plan 255 -Cells @{ Word = '2026-12-10' }
        $seat.Tenant.AuditLogLoaded = $true; $seat.Tenant.AuditLogProfile = @{ $script:cueUpn = @{} }; $seat.Tenant.AuditLogConfirmedFamilies = $script:cueFamilies
        $seat.Ctx.CopilotPrompts = 1
        $run = Invoke-CueSet $seat
        Assert-CueMoney $run '371.64'
        $run.Csv.'Copilot Plan Evidence' | Should -BeExactly 'Recent use: Word; Verified prompt in the audit log'
    }
    It 'a card held over Exchange DLP keeps that reason and its marker, and adds the Copilot use' {
        $seat = New-CuePlanSeat -Plan 255 -Cells @{ Excel = '2026-12-10' }
        $seat.Tenant.ComplianceData.DlpPolicies = @([pscustomobject]@{ Name = 'Mail policy'; Mode = 'Enable'; Enabled = $true; ExchangeLocation = @('All') })
        $seat.Tenant.ComplianceData.DlpReadState = 'Partial'
        $card = (Get-CueCard (Invoke-CueSet $seat) 'E3_TO_E1')[0]
        $card.Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeTrue
        $card.Text | Should -Match 'data loss prevention'
        $card.Text | Should -BeLike '*no web or mobile use of Excel*No smaller plan is proposed on this card until that use is reviewed.'
        $card.Savings | Should -Be 0
    }
    It '145 without the Apps report stays out of its package for a Copilot user' {
        $seat = New-CuePlanSeat -Plan 145 -Cells @{ Word = '2026-12-10' } -Set @{ UsesWeb = $false; WebApps = [string[]]@() }
        $seat.Tenant.AvailableData = [string[]]@($seat.Tenant.AvailableData | Where-Object { $_ -ne 'M365AppUsageData' })
        $run = Invoke-CueSet $seat
        $card = (Get-CueCard $run 'BIZ_BASIC_REVIEW')[0]
        Assert-CueHeld $card
        $card.Text | Should -BeLike 'The Microsoft 365 Apps usage report was not collected*Web or mobile use of Word could not be checked*'
        $card.Text | Should -Not -Match 'report shows' -Because 'a report that was not read shows nothing'
        @(Get-CuePackages $run | Where-Object { $_ -match '^Downgrade' }).Count | Should -Be 0
    }
    It '255 claims web or mobile use only where it was recorded' {
        $none = (Get-CueCard (Invoke-CueSet (New-CuePlanSeat -Plan 255 -Cells $null -Set @{ UsesWeb = $false; WebApps = [string[]]@() })) 'E3_TO_E1')[0].Text
        $none | Should -Match 'shows no desktop Office use'
        $none | Should -Not -Match 'uses only web/mobile'
        (Get-CueCard (Invoke-CueSet (New-CuePlanSeat -Plan 255 -Cells $null)) 'E3_TO_E1')[0].Text | Should -Match 'uses only web/mobile apps \(no desktop\)'
    }
}

Describe 'Finding 31 plan changes: Business Premium, and the cards that book nothing' {
    It '260 keeps 76.32 and asks about labels: <Name>' -ForEach @(
        @{ Name = 'labels exist';       Labels = @{ SensitivityLabelsLoaded = $true; SensitivityLabelCount = 2 };  Asks = $true;  Unread = $false }
        @{ Name = 'no labels';          Labels = @{ SensitivityLabelsLoaded = $true; SensitivityLabelCount = 0 };  Asks = $false; Unread = $false }
        @{ Name = 'labels not read';    Labels = @{ SensitivityLabelsLoaded = $false; SensitivityLabelCount = 0 }; Asks = $true;  Unread = $true }
        @{ Name = 'no read flag';       Labels = @{ SensitivityLabelCount = 0 };                                   Asks = $true;  Unread = $true }
        @{ Name = 'no count in a read'; Labels = @{ SensitivityLabelsLoaded = $true };                             Asks = $true;  Unread = $true }
    ) {
        $seat = New-CuePlanSeat -Plan 260 -Cells @{ Word = '2026-12-10' }
        foreach ($key in $Labels.Keys) { $seat.Tenant.ComplianceData[$key] = $Labels[$key] }
        $run = Invoke-CueSet $seat
        Assert-CueMoney $run '76.32'
        $card = (Get-CueCard $run 'BIZ_PREMIUM_WASTE')[0]
        ($card.Text -match 'inherit sensitivity labels') | Should -Be $Asks
        ($card.Text -match 'could not be read') | Should -Be $Unread
        $card.Confidence | Should -BeExactly $(if ($Asks) { 'Review' } else { 'Medium' })
    }
    It '260 says nothing about Copilot without recent use (control)' {
        $seat = New-CuePlanSeat -Plan 260 -Cells $null
        $seat.Tenant.ComplianceData.SensitivityLabelsLoaded = $true; $seat.Tenant.ComplianceData.SensitivityLabelCount = 2
        $card = (Get-CueCard (Invoke-CueSet $seat) 'BIZ_PREMIUM_WASTE')[0]
        $card.Confidence | Should -BeExactly 'Medium'
        $card.Text | Should -Not -Match 'Copilot|sensitivity'
    }
    It '271 names no smaller plan and enters no package where the use does not fit one' {
        $known = @{ LastLicenseChange = '2024-01-15T00:00:00Z' }   # an unknown license age is a reason for Review of its own
        $held = Invoke-CueSet (New-CuePlanSeat -Plan 145 -Cells @{ Excel = '2026-12-10' } -Set $known)
        $card = (Get-CueCard $held 'NEVER_ACTIVATED')[0]
        $card.Text | Should -BeLike '*No right-size to Office 365 E1 or Microsoft 365 Business Basic is named until that use is reviewed*'
        $card.Text | Should -Not -Match 'Right-size candidates'
        $card.Metadata['RemediationIneligible'] | Should -BeTrue
        $card.Confidence | Should -BeExactly 'Review'
        $fits = (Get-CueCard (Invoke-CueSet (New-CuePlanSeat -Plan 145 -Cells @{ Word = '2026-12-10' } -Set $known)) 'NEVER_ACTIVATED')[0]
        $fits.Confidence | Should -BeExactly 'Medium'
        $fits.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }
    It '279 with <Name>' -ForEach @(
        @{ Name = 'no Copilot use'; Cells = $null;                     Expect = 'F3 or O365 E1' }
        @{ Name = 'Word';           Cells = @{ Word = '2026-12-10' };  Expect = 'Office 365 E1' }
        @{ Name = 'Excel';          Cells = @{ Excel = '2026-12-10' }; Expect = '' }
    ) {
        $text = (Get-CueCard (Invoke-CueSet (New-CuePlanSeat -Plan 279 -Cells $Cells)) 'STANDALONE_APPS')[0].Text
        if ($Expect) { $text | Should -BeLike "*A downgrade to $Expect may be worth exploring*" }
        else { $text | Should -Not -Match 'downgrade to'; $text | Should -BeLike '*No smaller plan is named until that use is reviewed*' }
    }
}

Describe 'Finding 31 plan changes: the right-sizing view, from the CSV row' {
    It 'keeps the current plan where no card is there to say it: <Name>' -ForEach @(
        @{ Name = 'an unreadable Teams date'; Cells = @{ Teams = 'x' } }, @{ Name = 'Word'; Cells = @{ Word = '2026-12-10' } }
    ) {
        $quiet = @{ UsesWeb = $false; WebApps = [string[]]@(); TeamsTotal = 0; TeamsUsesWeb = $false }
        $open = Get-CueTarget (Invoke-CueSet (New-CuePlanSeat -Plan 145 -Cells $null -Set $quiet)) 'Business'
        $open.TargetTier | Should -BeExactly 'F3' -Because 'the control picks a smaller plan'
        $open.TargetBaseSku | Should -BeLike '*no_Teams*'
        $run = Invoke-CueSet (New-CuePlanSeat -Plan 145 -Cells $Cells -Set $quiet)
        (Get-CueCard $run 'BIZ_DOWNGRADE').Count | Should -Be 0
        $target = Get-CueTarget $run 'Business'
        $target.TargetBaseSku | Should -BeExactly 'O365_BUSINESS_PREMIUM'
        $target.BlockCodes | Should -Contain 'RECENT_COPILOT_USE'
        $target.Confidence | Should -BeExactly 'Review'
        # Use in Teams alone fits Business Basic, in the edition with Teams.
        (Get-CueTarget (Invoke-CueSet (New-CuePlanSeat -Plan 145 -Cells @{ Teams = '2026-12-10' } -Set $quiet)) 'Business').TargetBaseSku | Should -BeExactly 'O365_BUSINESS_ESSENTIALS'
    }
    It 'follows the app match for a web plan, and keeps Teams after Copilot use in Teams' {
        $seat = { param($Cells) New-CuePlanSeat -Plan 255 -Cells $Cells }
        (Get-CueTarget (Invoke-CueSet (& $seat $null))).TargetBaseSku | Should -BeExactly 'Office_365_E1_(no_Teams)'
        (Get-CueTarget (Invoke-CueSet (& $seat @{ Word = '2026-12-10' }))).TargetBaseSku | Should -BeExactly 'Office_365_E1_(no_Teams)'
        (Get-CueTarget (Invoke-CueSet (& $seat @{ Word = '2026-12-10'; Teams = '2026-12-10' }))).TargetBaseSku | Should -BeExactly 'STANDARDPACK'
        (Get-CueTarget (Invoke-CueSet (& $seat @{ Excel = '2026-12-10' }))).TargetBaseSku | Should -BeExactly 'SPE_E3'
    }
    It 'names Office 365 E1 where the Frontline card is held and the E1 card books: <Plan>' -ForEach @(@{ Plan = 'f3' }, @{ Plan = 'f1' }) {
        (Get-CueTarget (Invoke-CueSet (New-CuePlanSeat -Plan $Plan -Cells $null))).TargetTier | Should -BeExactly $Plan.ToUpperInvariant()
        $run = Invoke-CueSet (New-CuePlanSeat -Plan $Plan -Cells @{ Word = '2026-12-10' })
        Assert-CueMoney $run '371.64'
        $target = Get-CueTarget $run
        $target.TargetTier | Should -BeExactly 'E1'
        $target.BlockCodes | Should -Not -Contain 'RECENT_COPILOT_USE'
        (Get-CueTarget (Invoke-CueSet (New-CuePlanSeat -Plan $Plan -Cells @{ Excel = '2026-12-10' }))).TargetBaseSku | Should -BeExactly 'SPE_E3'
    }
    # A Frontline Cloud PC since register item 9: beside a Cloud PC Enterprise the view keeps Microsoft 365 E3 anyway (the next test).
    It 'a Cloud PC user is not moved to Office 365 E1, which lacks what the Cloud PC needs' {
        $frontlinePc = 'Windows_365_S_2vCPU_8GB_128GB'
        $open = Get-CueTarget (Invoke-CueSet (New-CuePlanSeat -Plan f3 -Cells $null -Copilot $frontlinePc, 'Microsoft_365_Copilot'))
        $open.TargetTier | Should -BeExactly 'F3' -Because 'the control: F3 carries the Windows 365 prerequisites'
        $target = Get-CueTarget (Invoke-CueSet (New-CuePlanSeat -Plan f3 -Cells @{ Word = '2026-12-10' } -Copilot $frontlinePc, 'Microsoft_365_Copilot'))
        $target.TargetBaseSku | Should -BeExactly 'SPE_E3'
        $target.DeltaBaseAnnualEUR | Should -Be 0
        $target.BlockCodes | Should -Contain 'RECENT_COPILOT_USE'
    }
    It 'a Cloud PC Enterprise user keeps Microsoft 365 E3 for the Cloud PC, with and without Copilot use' {
        $cloudPc = @{ HasCpcEnterprise = $true }
        foreach ($cells in $null, @{ Word = '2026-12-10' }) {
            $target = Get-CueTarget (Invoke-CueSet (New-CuePlanSeat -Plan f3 -Cells $cells -Set $cloudPc -Copilot 'CPC_E_2C_8GB_128GB', 'Microsoft_365_Copilot'))
            $target.TargetBaseSku | Should -BeExactly 'SPE_E3'
            $target.DeltaBaseAnnualEUR | Should -Be 0
            $target.Blocked | Should -BeTrue
            $target.BlockCodes | Should -Contain 'CLOUD_PC_PLAN'
            $target.BlockCodes | Should -Not -Contain 'RECENT_COPILOT_USE' -Because 'the plan is kept for the Cloud PC, whatever the Copilot use'
        }
    }
    It 'a <Sku> user whose usage reads as no smaller plan is left as without Copilot use' -ForEach @(
        @{ Sku = 'SPE_F1'; Size = 10; Tier = 'F3'; Dearer = $false }, @{ Sku = 'M365_F1'; Size = 10; Tier = 'F1'; Dearer = $false }
        # Exchange Online alone has no plan below it in this view, although Microsoft 365 F1 costs less.
        @{ Sku = 'EXCHANGESTANDARD'; Size = 1; Tier = 'ExoOnly'; Dearer = $false; Mail = 0 }
        # Without Teams, Office 365 F3 costs more than Office 365 E1 and Business Basic.
        @{ Sku = 'Office_365_E1_(no_Teams)'; Size = 10; Tier = 'F3'; Dearer = $true; Chats = 0 }
        @{ Sku = 'Microsoft_365_Business_Basic_EEA_(no_Teams)'; Size = 10; Tier = 'F3'; Dearer = $true; Chats = 0 }
        # The edition without Teams, for a person who uses Teams: the view looks at the dearer edition with Teams.
        @{ Sku = 'Microsoft_365_F3_EEA_(no_Teams)'; Size = 10; Tier = 'F3'; Dearer = $true }, @{ Sku = 'Office_365_E1_(no_Teams)'; Size = 3000; Tier = 'E1'; Dearer = $true }
        @{ Sku = 'Microsoft_365_Business_Basic_EEA_(no_Teams)'; Size = 3000; Tier = 'BusinessBasic'; Dearer = $true }
    ) {
        $seat = {
            param($Cells)
            $made = New-CuePlanSeat -Plan 279 -Cells $Cells
            $made.Ctx.SkuList = [string[]]@($Sku, 'Microsoft_365_Copilot')
            $made.Inventory.UserLicenseMap[$script:cueUpn] = "$Sku; Microsoft_365_Copilot"
            $run = Invoke-CueSet $made
            $run.Csv.'Assigned Licenses' = "$Sku; Microsoft_365_Copilot"
            $run.Csv.'Teams: Team Chat' = if ($null -ne $Chats) { "$Chats" } else { '20' }
            $run.Csv.'Mailbox Size (MB)' = "$Size"
            if ($null -ne $Mail) { foreach ($cell in 'Exchange: Sent', 'Exchange: Received', 'Exchange: Read') { $run.Csv.$cell = "$Mail" } }
            $run.Csv.'Uses Desktop Apps' | Should -BeExactly 'False'
            return $run
        }
        $open = Get-CueTarget (& $seat $null)
        $used = Get-CueTarget (& $seat @{ Excel = '2026-12-10' })
        $open.DeltaBaseAnnualEUR | Should -Be 0 -Because 'the control proposes no smaller plan'
        if ($Dearer) { $open.Clamped | Should -BeTrue -Because 'the control reached a dearer plan' } else { $open.TargetTier | Should -BeExactly $Tier }
        $used.DeltaBaseAnnualEUR | Should -Be 0
        $used.Evidence | Should -Not -Match 'withheld' -Because 'no downgrade was indicated'
        # With Chats the dearer Frontline plan is stepped over, so the text names the plan held instead of it. Any other row reads the same.
        if ($null -eq $Chats) { $used.Evidence | Should -BeExactly $open.Evidence; $used.TargetBaseSku | Should -BeExactly $open.TargetBaseSku }
        $used.BlockCodes | Should -Not -Contain 'RECENT_COPILOT_USE'
        $used.Confidence | Should -BeExactly $open.Confidence
    }
    It 'withholds only what the same account without Copilot use is shown, for every plan and kind of use' {
        $row = (Invoke-CueSet (New-CuePlanSeat -Plan 279 -Cells $null)).Csv
        $row.Assessment = ''; $row.'Telephone Activity Evidence' = "No calls recorded $([char]0x2014) complete"
        $plans = 'SPE_E5', 'SPE_E3', 'Microsoft_365_E3_(no_Teams)', 'ENTERPRISEPACK', 'STANDARDPACK', 'Office_365_E1_(no_Teams)', 'SPB', 'O365_BUSINESS_PREMIUM', 'O365_BUSINESS_ESSENTIALS',
            'Microsoft_365_Business_Basic_EEA_(no_Teams)', 'SPE_F1', 'Microsoft_365_F3_EEA_(no_Teams)', 'DESKLESSPACK', 'Office_365_F3_EEA_(no_Teams)', 'M365_F1', 'EXCHANGESTANDARD'
        $checked = 0; $withheld = 0; $shown = 0; $kept = 0; $opened = 0
        $states = @{}, @{ 'Litigation Hold' = 'True' }, @{ 'Archive Status' = 'Active'; 'Has Archive Mailbox' = 'Yes' }, @{ 'Missing Data Sources' = 'EmailActivity' }, @{ 'Missing Data Sources' = 'OneDriveActivity' }
        $blank = @{ 'Litigation Hold' = 'False'; 'Archive Status' = 'None'; 'Has Archive Mailbox' = 'No'; 'Missing Data Sources' = '' }
        foreach ($state in $states) { foreach ($cell in $blank.Keys) { $row.$cell = if ($state.ContainsKey($cell)) { $state[$cell] } else { $blank[$cell] } }
        foreach ($plan in $plans) { foreach ($cloudPc in '', 'CPC_E_2C_8GB_128GB') { foreach ($chats in '0', '20') { foreach ($size in '1', '3000') { foreach ($mail in '0', '80') {
            $row.'Assigned Licenses' = @($plan, $cloudPc, 'Microsoft_365_Copilot' | Where-Object { $_ }) -join '; '
            $row.'Teams: Team Chat' = $chats; $row.'Mailbox Size (MB)' = $size
            foreach ($cell in 'Exchange: Sent', 'Exchange: Received', 'Exchange: Read') { $row.$cell = $mail }
            $family = if ($plan -match 'BUSINESS|SPB') { 'Business' } else { 'Enterprise' }
            $row.'Copilot Plan Evidence' = 'No recent use'
            $open = Build-TargetLicenseModel -UserRow $row -SkuData $script:cueSku -PlanContext @{ Family = $family }
            foreach ($text in 'Recent use: Word', 'Recent use: Excel', 'Recent use: Teams', 'Recent use: Word; Not readable: Excel') {
                $row.'Copilot Plan Evidence' = $text
                $used = Build-TargetLicenseModel -UserRow $row -SkuData $script:cueSku -PlanContext @{ Family = $family }
                $label = "$($row.'Assigned Licenses') $($state.Keys -join '+') teams=$chats size=$size mail=$mail, $text"
                if ($used.Family -ne $family) { throw "plan family $($used.Family) instead of ${family}: $label" }
                if ($open.Blocked -and $used.DeltaBaseAnnualEUR -gt 0) {
                    # Only a figure that Frontline alone depends on leaves the next plan up open.
                    $opened++; if ($row.'Missing Data Sources' -ne 'OneDriveActivity') { throw "shown although another reason keeps the plan: $label" }
                } elseif ($open.Blocked) {
                    $kept++; if (@($open.BlockCodes | Where-Object { @($used.BlockCodes) -notcontains $_ }).Count -or @($used.BlockCodes) -contains 'RECENT_COPILOT_USE') { throw "another reason keeps the plan, and the row does not give it: $label" }
                }
                $checked++
                if (@($used.BlockCodes) -contains 'RECENT_COPILOT_USE') { $withheld++; if ($open.DeltaBaseAnnualEUR -le 0) { throw "withheld without a downgrade: $label" } }
                if ($used.DeltaBaseAnnualEUR -gt 0 -and $used.TargetTier -ne $used.CurrentTier) {
                    $shown++
                    if ((Get-LoaCopilotPlanGate -Evidence (ConvertFrom-LoaCopilotPlanEvidence -Text $text) -ClientApps 'Word' -TargetSku $used.TargetBaseSku).Blocked) { throw "$($used.TargetBaseSku) shown against the rule: $label" }
                }
            }
        } } } } } }
        $checked | Should -Be 5120
        $kept | Should -BeGreaterThan 500 -Because 'holds, archives and missing data are in the set'
        $opened | Should -BeGreaterThan 0 -Because 'a missing OneDrive report says nothing of Office 365 E1'
        $withheld | Should -BeGreaterThan 100
        $shown | Should -BeGreaterThan 50
    }
    It 'names Office 365 E1 where only the Frontline plan depends on the missing report' {
        $run = Invoke-CueSet (New-CuePlanSeat -Plan f3 -Cells @{ Word = '2026-12-10' })
        $run.Csv.'Missing Data Sources' = 'OneDriveActivity'
        (Get-CueTarget $run).TargetTier | Should -BeExactly 'E1'
        foreach ($text in 'No recent use', 'Recent use: Excel') {   # without the use, and with use that Office 365 E1 does not fit
            $run.Csv.'Copilot Plan Evidence' = $text
            $target = Get-CueTarget $run
            $target.TargetBaseSku | Should -BeExactly 'SPE_E3'
            $target.BlockCodes | Should -Contain 'UNMEASURED_SOURCE'
            $target.BlockCodes | Should -Not -Contain 'RECENT_COPILOT_USE'
        }
    }
    It 'gives telephone service as the reason where that alone keeps the plan' {
        $run = Invoke-CueSet (New-CuePlanSeat -Plan 279 -Cells @{ Excel = '2026-12-10' })
        $run.Csv.Assessment = ''
        $run.Csv.'Assigned Licenses' = 'SPE_E5; Microsoft_365_Copilot'
        $run.Csv.'Telephone Activity Evidence' = 'Calls recorded'
        $target = Get-CueTarget $run
        $target.BlockCodes | Should -Contain 'TELEPHONE_SERVICE'
        $target.BlockCodes | Should -Not -Contain 'RECENT_COPILOT_USE'
        $run.Csv.'Telephone Activity Evidence' = "No calls recorded $([char]0x2014) complete"
        (Get-CueTarget $run).BlockCodes | Should -Contain 'RECENT_COPILOT_USE' -Because 'the control: without calls the smaller plan was open'
    }
    It 'says so where Copilot use in Teams keeps the edition with Teams and another app does not fit' {
        $run = Invoke-CueSet (New-CuePlanSeat -Plan 279 -Cells $null)
        $run.Csv.Assessment = ''
        $run.Csv.'Assigned Licenses' = 'STANDARDPACK; Microsoft_365_Copilot'
        $run.Csv.'Mailbox Size (MB)' = '3000'
        foreach ($cell in 'Teams: Team Chat', 'Teams: Private Chat', 'Teams: Calls', 'Teams: Meetings', 'Teams: Meetings Organized') { $run.Csv.$cell = '0' }
        (Get-CueTarget $run).TargetBaseSku | Should -BeExactly 'Office_365_E1_(no_Teams)' -Because 'the control drops Teams'
        $run.Csv.'Copilot Plan Evidence' = 'Recent use: Excel, Teams'
        $evidence = ConvertFrom-LoaCopilotPlanEvidence -Text $run.Csv.'Copilot Plan Evidence'
        $evidence.Apps | Should -Be @('Excel', 'Teams')
        $target = Get-CueTarget $run
        $target.TargetBaseSku | Should -BeExactly 'STANDARDPACK'
        $target.BlockCodes | Should -Contain 'RECENT_COPILOT_USE'
        $target.Confidence | Should -BeExactly 'Review'
    }
    It 'shows the cheaper edition with Teams to a person who uses Teams, because it takes nothing away' {
        # Office 365 F3 costs 6.00 without Teams and 3.68 with Teams.
        $row = {
            param($Cells)
            $run = Invoke-CueSet (New-CuePlanSeat -Plan 279 -Cells $Cells)
            $run.Csv.Assessment = ''
            $run.Csv.'Assigned Licenses' = 'Office_365_F3_EEA_(no_Teams); Microsoft_365_Copilot'
            $run.Csv.'Teams: Team Chat' = '20'
            return $run
        }
        foreach ($cells in $null, @{ Excel = '2026-12-10' }) {
            $target = Get-CueTarget (& $row $cells)
            $target.TargetBaseSku | Should -BeExactly 'DESKLESSPACK'
            $target.DeltaBaseAnnualEUR | Should -Be 27.84d
            $target.BlockCodes | Should -Not -Contain 'RECENT_COPILOT_USE'
        }
    }
    It 'names no other license beside an idle-account card, and gives another reason where that keeps the plan' {
        $run = Invoke-CueSet (New-CuePlanSeat -Plan 279 -Cells @{ Excel = '2026-12-10' })
        $sentence = 'This card proposes no license change until that use is reviewed.'
        (Get-Content -Raw (Join-Path $script:cueRoot 'modules/Helpers.psm1')) | Should -BeLike "*$sentence*" -Because 'the card writes this text'
        $run.Csv.'Teams: Team Chat' = '20'
        $run.Csv.'Assigned Licenses' = 'Office_365_F3_EEA_(no_Teams); Microsoft_365_Copilot'
        $run.Csv.Assessment = 'Text that says nothing of Copilot.'
        (Get-CueTarget $run).TargetBaseSku | Should -BeExactly 'DESKLESSPACK' -Because 'the control names the cheaper edition with Teams'
        $run.Csv.Assessment = $sentence
        $target = Get-CueTarget $run
        $target.TargetBaseSku | Should -BeExactly 'Office_365_F3_EEA_(no_Teams)'
        $target.DeltaBaseAnnualEUR | Should -Be 0
        $target.BlockCodes | Should -Contain 'RECENT_COPILOT_USE'
        # An older export has the sentence and no evidence column.
        $run.Csv.'Copilot Plan Evidence' = ''
        (Get-CueTarget $run).TargetBaseSku | Should -BeExactly 'Office_365_F3_EEA_(no_Teams)'
        (Get-CueTarget $run).BlockCodes | Should -Contain 'RECENT_COPILOT_USE'
        # A plan that has nothing cheaper beside it is not called withheld.
        $run.Csv.'Assigned Licenses' = 'DESKLESSPACK; Microsoft_365_Copilot'
        $target = Get-CueTarget $run
        $target.TargetBaseSku | Should -BeExactly 'DESKLESSPACK'
        $target.Evidence | Should -Not -Match 'withheld'
    }
    It 'asks about the edition without Teams only where it costs less' {
        # Without Teams, Microsoft 365 F3 costs less than with Teams and Office 365 F3 costs more.
        $run = Invoke-CueSet (New-CuePlanSeat -Plan 279 -Cells @{ Word = '2026-12-10' })
        $run.Csv.Assessment = ''
        $run.Csv.'Assigned Licenses' = 'DESKLESSPACK; Microsoft_365_Copilot'
        foreach ($cell in 'Teams: Team Chat', 'Teams: Private Chat', 'Teams: Calls', 'Teams: Meetings', 'Teams: Meetings Organized') { $run.Csv.$cell = '0' }
        $target = Get-CueTarget $run
        $target.TargetBaseSku | Should -BeExactly 'DESKLESSPACK'
        $target.Evidence | Should -Not -Match 'withheld'
        $run.Csv.'Assigned Licenses' = 'SPE_F1; Microsoft_365_Copilot'
        (Get-CueTarget $run).BlockCodes | Should -Contain 'RECENT_COPILOT_USE'
    }
    It 'asks about an unpriced target too' {
        $run = Invoke-CueSet (New-CuePlanSeat -Plan 255 -Cells @{ Excel = '2026-12-10' })
        $run.Csv.Assessment = ''
        Mock -ModuleName TargetLicense Resolve-TargetBaseSku { [pscustomobject]@{ TargetSku = 'STANDARDPACK'; ListMonthlyEUR = [decimal]0; Priced = $false } }
        (Get-CueTarget $run).BlockCodes | Should -Contain 'RECENT_COPILOT_USE'
    }
    It 'keeps a row for review where the Frontline plan stepped past has no price' {
        $run = Invoke-CueSet (New-CuePlanSeat -Plan 081 -Cells @{ Word = '2026-12-10' })
        $run.Csv.Assessment = ''
        Mock -ModuleName TargetLicense Resolve-TargetBaseSku {
            if ($Tier -in 'F1', 'F3') { [pscustomobject]@{ TargetSku = 'DESKLESSPACK'; ListMonthlyEUR = [decimal]0; Priced = $false } }
            else { [pscustomobject]@{ TargetSku = 'STANDARDPACK'; ListMonthlyEUR = [decimal]8.70d; Priced = $true } }
        }
        (Get-CueTarget $run).BlockCodes | Should -Contain 'RECENT_COPILOT_USE'
    }
    It 'a plan that stays because Frontline does not fit is under review, not validated: <Plan> with <Name>' -ForEach @(
        foreach ($plan in '081', '081f1', '265') { @{ Plan = $plan; Name = 'Word'; Cells = @{ Word = '2026-12-10' } }, @{ Plan = $plan; Name = 'an unreadable date'; Cells = @{ Excel = 'x' } } }
    ) {
        $open = Get-CueTarget (Invoke-CueSet (New-CuePlanSeat -Plan $Plan -Cells $null))
        $open.DeltaBaseAnnualEUR | Should -BeGreaterThan 0 -Because 'the control picks a smaller plan than the one held'
        $open.TargetTier | Should -BeExactly $(if ($Plan -eq '081') { 'F3' } else { 'F1' })
        $target = Get-CueTarget (Invoke-CueSet (New-CuePlanSeat -Plan $Plan -Cells $Cells))
        $target.TargetBaseSku | Should -BeExactly $(if ($Plan -eq '265') { 'SPE_F1' } else { 'STANDARDPACK' })
        $target.Confidence | Should -BeExactly 'Review'
        $target.CorrectlySized | Should -BeFalse
        $target.Evidence | Should -BeLike '*recent Copilot use is recorded or cannot be ruled out*'
    }
    It 'matches each of several apps on the web' {
        $two = @{ WebApps = [string[]]@('Word', 'Excel'); MobileApps = [string[]]@('Outlook', 'PowerPoint'); UsesMobile = $true }
        $run = Invoke-CueSet (New-CuePlanSeat -Plan 255 -Cells @{ Word = '2026-12-10'; Excel = '2026-12-10'; PowerPoint = '2026-12-10' } -Set $two)
        Assert-CueMoney $run '371.64'
        (Get-CueTarget $run).TargetTier | Should -BeExactly 'E1'
    }
    It 'a desktop user keeps the Teams edition with <Name>' -ForEach @(
        @{ Name = 'an unreadable date'; Cells = @{ Word = '2026-12-10'; Teams = 'x' } }, @{ Name = 'no app named'; Cells = @{ PromptsAll = '5' } }, @{ Name = 'an audit prompt alone'; Cells = @{}; Audit = $true }
    ) {
        $desktop = @{ UsesDesktop = $true; DesktopApps = [string[]]@('Word'); UsesWeb = $false; WebApps = [string[]]@(); TeamsTotal = 0; TeamsUsesWeb = $false }
        (Get-CueTarget (Invoke-CueSet (New-CuePlanSeat -Plan 255 -Cells $null -Set $desktop))).TargetBaseSku | Should -BeExactly 'Microsoft_365_E3_(no_Teams)' -Because 'the control drops Teams'
        $seat = New-CuePlanSeat -Plan 255 -Cells $Cells -Set $desktop
        if ($Audit) {
            $seat.Tenant.AuditLogLoaded = $true; $seat.Tenant.AuditLogProfile = @{ $script:cueUpn = @{} }; $seat.Tenant.AuditLogConfirmedFamilies = $script:cueFamilies
            $seat.Ctx.CopilotPrompts = 1
        }
        (Get-CueTarget (Invoke-CueSet $seat)).TargetBaseSku | Should -BeExactly 'SPE_E3'
    }
    It 'reads the column and not the card: the same row with another text gives the same answer' {
        $run = Invoke-CueSet (New-CuePlanSeat -Plan 255 -Cells @{ Excel = '2026-12-10' })
        $run.Csv.Assessment = 'Text that says nothing of Copilot.'
        (Get-CueTarget $run).TargetBaseSku | Should -BeExactly 'SPE_E3'
        $run.Csv.PSObject.Properties.Remove('Copilot Plan Evidence')
        (Get-CueTarget $run).TargetTier | Should -BeExactly 'E1' -Because 'an export from before the column has the card text alone'
    }
}

Describe 'Finding 31 plan changes: the plan table' {
    It 'the audit stamps the column after the audit-log fields, before the cards and the row, and checks at the start that the field exists' {
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:cueRoot 'Invoke-M365LOA.ps1'), [ref]$null, [ref]$errors)
        @($errors).Count | Should -Be 0
        $stamp = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$ctx.CopilotPlanEvidence' }, $true))
        $stamp.Count | Should -Be 1
        $callsOf = { param($name) @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq $name -and $n.Extent.Text -match '\$ctx\b' }, $true)) }
        @(& $callsOf 'Get-LoaCopilotPlanEvidence').Count | Should -Be 1
        $fields = @(& $callsOf 'Set-AuditLogContextFields')
        $fields.Count | Should -Be 1
        $fields[0].Extent.StartOffset | Should -BeLessThan $stamp[0].Extent.StartOffset -Because 'the cell names a verified prompt of the audit log'
        foreach ($name in 'Invoke-Scenarios', 'Build-UserRow') {
            $calls = @(& $callsOf $name)
            $calls.Count | Should -BeGreaterThan 0
            foreach ($call in $calls) { $stamp[0].Extent.StartOffset | Should -BeLessThan $call.Extent.StartOffset -Because $name }
        }
        $required = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$_requiredCtxProps' }, $true))[0]
        @($required.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true).Value) | Should -Contain 'CopilotPlanEvidence'
    }
    It '<Sku> is <Answer>' -ForEach @(
        @{ Sku = 'SPE_E3'; Answer = 'free' }, @{ Sku = 'O365_BUSINESS_PREMIUM'; Answer = 'free' }, @{ Sku = 'SPB'; Answer = 'free' }
        @{ Sku = 'Microsoft_365_E3_(no_Teams)'; Answer = 'free' }, @{ Sku = 'ENTERPRISEPACK'; Answer = 'free' }, @{ Sku = 'O365_w/o_Teams_Bundle_E3'; Answer = 'free' }
        @{ Sku = 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS'; Answer = 'free' }, @{ Sku = 'M365_BUSINESS_STANDARD'; Answer = 'free' }, @{ Sku = 'Microsoft_365_Business_Premium_(no_Teams)'; Answer = 'free' }
        @{ Sku = 'SPE_E5'; Answer = 'free' }, @{ Sku = 'Microsoft_365_E5_(no_Teams)'; Answer = 'free' }, @{ Sku = 'ENTERPRISEPREMIUM'; Answer = 'free' }, @{ Sku = 'Office_365_w/o_Teams_Bundle_E5'; Answer = 'free' }
        @{ Sku = 'M365_BUSINESS_BASIC'; Answer = 'matched' }, @{ Sku = 'Office_365_F3_EEA_(no_Teams)'; Answer = 'held' }, @{ Sku = 'Microsoft_365_F1_EEA_(no_Teams)'; Answer = 'held' }
        @{ Sku = 'STANDARDPACK'; Answer = 'matched' }, @{ Sku = 'Office_365_E1_(no_Teams)'; Answer = 'matched' }, @{ Sku = 'O365_BUSINESS_ESSENTIALS'; Answer = 'matched' }
        @{ Sku = 'Microsoft_365_Business_Basic_EEA_(no_Teams)'; Answer = 'matched' }
        @{ Sku = 'SPE_F1'; Answer = 'held' }, @{ Sku = 'DESKLESSPACK'; Answer = 'held' }, @{ Sku = 'M365_F1'; Answer = 'held' }, @{ Sku = 'Microsoft_365_F3_EEA_(no_Teams)'; Answer = 'held' }
        @{ Sku = 'EXCHANGESTANDARD'; Answer = 'held' }, @{ Sku = 'EXCHANGEENTERPRISE'; Answer = 'held' }, @{ Sku = ''; Answer = 'held' }, @{ Sku = 'NOT_IN_THE_CATALOGUE'; Answer = 'held' }
    ) {
        $word = ConvertFrom-LoaCopilotPlanEvidence -Text 'Recent use: Word'
        $with = (Get-LoaCopilotPlanGate -Evidence $word -ClientApps 'Word' -TargetSku $Sku).Blocked
        $without = (Get-LoaCopilotPlanGate -Evidence $word -ClientApps @() -TargetSku $Sku).Blocked
        "$with/$without" | Should -BeExactly @{ free = 'False/False'; matched = 'False/True'; held = 'True/True' }[$Answer]
        (Get-LoaCopilotPlanGate -Evidence (ConvertFrom-LoaCopilotPlanEvidence -Text 'No recent use') -TargetSku $Sku).Blocked | Should -BeFalse
    }
    It 'every card tag in the hold table is one a scenario writes' {
        $source = (Get-ChildItem (Join-Path $script:cueRoot 'scenarios') -Filter *.ps1 | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n"
        $tags = @(& (Get-Module Helpers) { $script:LoaCopilotPlanCardTargets.Keys })
        $tags.Count | Should -Be 9
        foreach ($tag in $tags) { $source | Should -Match "Tag\s*=\s*'$tag'" }
    }
}
