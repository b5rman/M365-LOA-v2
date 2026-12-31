using module ..\modules\Classes.psm1

# A Cloud PC whose hours cell in the connection report cannot be read is not a Cloud PC with 0 hours.
#
# The collector cast every non-null TotalUsageInHour cell to [double]: a blank cell became 0, text threw into an empty catch and became 0,
# and '1,5' became 15. Card 150 books the whole annual Cloud PC cost on 0 hours, and booked it as well for a row whose cell was a JSON
# null. Here the report body is parsed the way the collector parses it (ConvertFrom-Json -AsHashtable, Schema and Values), the rows go
# through the collector's own lookup builder, and the seat goes through the real Build-UserContext, the whole scenario set in its order
# and the real row. Synthetic contoso seats.
#
# Owner, 2026-12-29: an unread cell gets one notice at EUR 0; a JSON null on a returned row is unread; the Cloud PC stays booked as never
# signed into only when EVERY row of the user says so.
#
# A test marked (control) states what the old code also gave: it keeps the change from satisfying the others by moving what was already right.

BeforeAll {
    foreach ($module in 'Helpers', 'ScenarioEngine', 'UserContext', 'OutputWriter', 'TagDisplay', 'SkuInventory') {
        Import-Module "$PSScriptRoot\..\modules\$module.psm1" -Force -DisableNameChecking
    }
    $script:cuhRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:cuhNow = [datetime]::UtcNow
    $script:cuhUpn = 'seat@contoso.com'
    $script:cuhSku = Initialize-SkuData -ScriptRoot $script:cuhRoot -WarningAction SilentlyContinue 6>$null
    $script:cuhScenarios = @(Import-Scenarios -Path (Join-Path $script:cuhRoot 'scenarios'))
    $script:cuhPcOne = 'CPC_E_2C_8GB_128GB'
    $script:cuhPcTwo = 'CPC_E_4C_16GB_128GB'
    $script:cuhOneAnnual = [math]::Round((Get-SkuMonthlyPrice $script:cuhPcOne) * 12, 2)
    $script:cuhBothAnnual = [math]::Round(((Get-SkuMonthlyPrice $script:cuhPcOne) + (Get-SkuMonthlyPrice $script:cuhPcTwo)) * 12, 2)
    $script:cuhNotice = 'Cloud PC is provisioned (*) but the Cloud PC connection report returned no readable connected hours for at least one Cloud PC of this account -- utilization cannot be assessed automatically. Check usage in the Intune admin center.'

    # The report rows as the collector builds them from one response body. -Cells: one JSON literal per Cloud PC of the seat ('""', '0',
    # '"n/a"', 'null', '12.5'). -NeverSignedIn: one JSON literal per Cloud PC, or one for all. -Days: the DaysSinceLastSignIn cell.
    function script:Get-CuhReportRows {
        param([string[]]$Cells, [string[]]$NeverSignedIn = @('false'), [string]$Days = '40', [string]$Upn = $script:cuhUpn)
        $values = for ($i = 0; $i -lt $Cells.Count; $i++) {
            $never = if ($NeverSignedIn.Count -gt 1) { $NeverSignedIn[$i] } else { $NeverSignedIn[0] }
            "[`"pc-$i`", `"CPC-$i`", `"$Upn`", $($Cells[$i]), null, `"2025-01-10T08:00:00Z`", `"Windows 365 Enterprise`", $Days, $never, `"provisioned`"]"
        }
        $body = '{ "TotalRowCount": ' + $Cells.Count + ', "Schema": [ {"Column":"CloudPcId"}, {"Column":"ManagedDeviceName"}, {"Column":"UserPrincipalName"}, ' +
            '{"Column":"TotalUsageInHour"}, {"Column":"LastActiveTime"}, {"Column":"CreatedDate"}, {"Column":"PcType"}, {"Column":"DaysSinceLastSignIn"}, ' +
            '{"Column":"NeverSignedIn"}, {"Column":"CloudPCStatus"} ], "Values": [ ' + ($values -join ', ') + ' ] }'
        $response = $body | ConvertFrom-Json -AsHashtable
        $columns = @($response['Schema'] | ForEach-Object { $_['Column'] })
        $rows = foreach ($valueRow in $response['Values']) {
            $row = [ordered]@{}
            for ($i = 0; $i -lt $columns.Count; $i++) { $row[$columns[$i]] = $valueRow[$i] }
            [pscustomobject]$row
        }
        return , @($rows)
    }

    function script:Get-CuhLookups {
        param([object[]]$Rows)
        InModuleScope SkuInventory -Parameters @{ Rows = $Rows } { Get-LoaCloudPcUsageHourLookups -UsageData $Rows }
    }

    # One person with Microsoft 365 E3 and one or two Cloud PCs, mail in daily use, signed in two days ago. The hours and unread maps come
    # from the collector's builder; the other Cloud PC lookups are the values its loop gives these rows.
    # -MachineAgeDays: the age of the newest Cloud PC. -Onboarding: an account of 45 days that never signed in and shows no use.
    # -OldCaller: a tenant context without the unread map. -NoSignInCard150Alone: a long-standing account with no sign-in on record, through
    # card 150 alone (in the whole set an earlier card claims such an account and 150 stands down).
    # -WindowsOnMac: the seat also holds standalone Windows Enterprise E3 and Office is activated on a Mac only (card 215's shape).
    # -NoOfficeRoute: Office is activated nowhere and shows no web or mobile use (card 271's shape).
    function script:Get-CuhRun {
        param([string[]]$Cells, [string[]]$NeverSignedIn = @('false'), [string]$Days = '40', [int]$MachineAgeDays = 700, [switch]$Onboarding, [switch]$OldCaller, [switch]$NoSignInCard150Alone, [switch]$WindowsOnMac, [switch]$NoOfficeRoute, [string]$PcOne = $script:cuhPcOne)
        $upn = $script:cuhUpn
        $skus = @('SPE_E3', $PcOne) + @(if ($Cells.Count -gt 1) { $script:cuhPcTwo }) + @(if ($WindowsOnMac) { 'WIN10_PRO_ENT_SUB' })
        $rows = Get-CuhReportRows -Cells $Cells -NeverSignedIn $NeverSignedIn -Days $Days
        $built = Get-CuhLookups $rows
        $anyNever = @($rows | Where-Object { $_.NeverSignedIn -eq $true }).Count -gt 0
        $daysMap = @{}; if ($Days -ne 'null') { $daysMap[$upn] = [int]$Days }
        $created = if ($Onboarding) { $script:cuhNow.AddDays(-45) } else { $script:cuhNow.AddDays(-900) }
        $inventory = @{
            LkpUserObj = @{ $upn = [pscustomobject]@{ DisplayName = 'Seat'; Department = 'Sales'; UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = $created.ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture) } }
            UserLicenseMap = @{ $upn = ($skus -join '; ') }; UserDisabledPlansMap = @{ $upn = @() }
            LkpSignIn = @{}; SignInDataLoaded = $true
            LkpMailboxType = @{ $upn = 'UserMailbox' }; LkpRecipientType = @{}; RecipientSweepLoaded = $true; LkpArchiveStatus = @{}; LkpLitigationHold = @{}
            LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}; LkpArchiveSizeMB = @{}; LkpCrossPremisesArchive = @{}
            LkpCloudPcUsageHours = $built.Hours; LkpCloudPcUsageUnread = $built.Unread; LkpCloudPcDaysSinceSignIn = $daysMap
            LkpCloudPcNeverSignedIn = @{ $upn = $anyNever }; LkpCloudPcStatus = @{ $upn = 'provisioned' }
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        $lookups = @{ Teams = @{}; OneDrive = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{}; Email = @{}; SharePoint = @{}; Mailbox = @{}; M365App = @{} }
        $lookups.ActiveUser = @{ $upn = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' } }
        if (-not $Onboarding -and -not $NoSignInCard150Alone) {
            $stamp = $script:cuhNow.AddDays(-2).ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture)
            $inventory.LkpSignIn[$upn] = @{ lastSignInDateTime = $stamp; lastNonInteractiveSignInDateTime = $stamp }
            $lookups.Email[$upn] = [pscustomobject]@{ 'Send Count' = 250; 'Receive Count' = 1200; 'Read Count' = 900 }
            $lookups.SharePoint[$upn] = [pscustomobject]@{ 'Viewed Or Edited File Count' = 40; 'Synced File Count' = 0; 'Shared Internally File Count' = 5; 'Shared Externally File Count' = 0; 'Visited Page Count' = 30 }
            $lookups.Mailbox[$upn] = [pscustomobject]@{ 'Storage Used (Byte)' = (10 * 1MB); 'Item Count' = 10; 'Has Archive' = 'False' }
            $lookups.M365App[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Windows' = 'Yes'; 'Mac' = 'No'; 'Mobile' = 'No'; 'Web' = 'Yes'; 'Word (Windows)' = 'Yes' }
        }
        if ($WindowsOnMac) {
            $lookups.M365App[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Windows' = 'No'; 'Mac' = 'Yes'; 'Mobile' = 'No'; 'Web' = 'Yes'; 'Word (Mac)' = 'Yes' }
            $lookups.Activations[$upn] = @([pscustomobject]@{ 'User Principal Name' = $upn; 'Product Type' = 'Microsoft 365 Apps for enterprise'; 'Windows' = 0; 'Mac' = 1; 'iOS' = 0; 'Android' = 0 })
        }
        if ($NoOfficeRoute) {
            $lookups.M365App[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Windows' = 'No'; 'Mac' = 'No'; 'Mobile' = 'No'; 'Web' = 'No' }
        }
        $entra = @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true; ManagedDeviceCount = @{}; ManagedDevices = @{} }
        $tenant = @{
            SkuData = $script:cuhSku; ReportPeriod = 'D90'; InactiveSignInDays = 90; TenantFamily = 'Enterprise'; BusinessFamilyProvisioned = 10; Lookups = $lookups
            AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; ExoConnected = $true; ExoDataPopulated = $true; MdoCoverageChecked = $true; CaDataLoaded = $true; ManagedDevicesLoaded = $true
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            CloudPcUsageLoaded = $true; LkpCloudPcUsageHours = $built.Hours; LkpCloudPcDaysSinceSignIn = $daysMap; LkpCloudPcCreatedDate = @{ $upn = $MachineAgeDays }
        }
        if (-not $OldCaller) { $tenant.LkpCloudPcUsageUnread = $built.Unread }
        $thresholds = @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        $context = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -SkuData $script:cuhSku -Thresholds $thresholds -Now $script:cuhNow `
            -EntraData $entra -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
        if ($null -eq $context) { throw 'Build-UserContext returned no context' }
        if ($context.CpcNeverSignedIn -ne $anyNever) { throw 'the seat does not carry the never-signed-in answer of its rows' }
        $context.CaPolicies = ''; $context.RiskPolicies = ''; $context.MdoPolicyCoverage = ''
        Reset-ScenarioErrorTotal
        $set = if ($NoSignInCard150Alone) { @($script:cuhScenarios | Where-Object { $_.Tag -eq 'CLOUD_PC' }) } else { $script:cuhScenarios }
        if ($set.Count -eq 0) { throw 'card 150 was not loaded' }
        $recs = @(Invoke-Scenarios -Scenarios $set -Context $context -TenantContext $tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat, which would read as no card' }
        return @{
            Ctx = $context; Recs = $recs; Built = $built
            Money = @($recs | Where-Object { $_.Tag -like 'CPC_*' -and $_.Tag -ne 'CPC_PREREQUISITE' })
            Notice = @($recs | Where-Object { $_.Tag -eq 'DATA_GAP' })
            Row = (Build-UserRow -Context $context -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $inventory)
        }
    }

    function script:Assert-CuhNoticeOnly {
        param($Run)
        $Run.Money.Count | Should -Be 0
        $Run.Notice.Count | Should -Be 1
        $Run.Notice[0].Savings | Should -BeOfType [decimal]
        $Run.Notice[0].Savings | Should -Be 0
        $Run.Notice[0].Confidence | Should -Be 'Review'
        $Run.Notice[0].Tier | Should -Be 3
        $Run.Notice[0].Priority | Should -Be 282
        $Run.Notice[0].Category | Should -Be 'Data Gap'
        $Run.Notice[0].Text | Should -BeLike $script:cuhNotice
    }
}

Describe 'Cloud PC connected hours -- one cell of the report' {
    It 'reads <Name> as <Expected> hours (control)' -ForEach @(
        @{ Name = 'the integer 0'; Cell = '0'; Expected = 0.0 }
        @{ Name = 'the decimal 0.0'; Cell = '0.0'; Expected = 0.0 }
        @{ Name = 'the decimal 12.5'; Cell = '12.5'; Expected = 12.5 }
        @{ Name = 'the text "7.25"'; Cell = '"7.25"'; Expected = 7.25 }
        @{ Name = 'the text " 3 "'; Cell = '" 3 "'; Expected = 3.0 }
    ) {
        $lookups = Get-CuhLookups (Get-CuhReportRows -Cells $Cell)
        $lookups.Hours.ContainsKey($script:cuhUpn) | Should -BeTrue
        $lookups.Hours[$script:cuhUpn] | Should -BeOfType [double]
        $lookups.Hours[$script:cuhUpn] | Should -Be $Expected
        $lookups.Unread.Count | Should -Be 0
    }

    It 'stores no hours for <Name> and marks the user unread' -ForEach @(
        @{ Name = 'a blank cell'; Cell = '""' }
        @{ Name = 'a cell of spaces'; Cell = '"  "' }
        @{ Name = 'text'; Cell = '"n/a"' }
        @{ Name = 'a number with a comma'; Cell = '"1,5"' }
        @{ Name = 'a negative number'; Cell = '-3' }
        @{ Name = 'the text NaN'; Cell = '"NaN"' }
        @{ Name = 'the text Infinity'; Cell = '"Infinity"' }
        @{ Name = 'a boolean'; Cell = 'true' }
        @{ Name = 'a list'; Cell = '[4]' }
        @{ Name = 'a JSON null'; Cell = 'null' }
    ) {
        $lookups = Get-CuhLookups (Get-CuhReportRows -Cells $Cell)
        $lookups.Hours.ContainsKey($script:cuhUpn) | Should -BeFalse
        $lookups.Unread.ContainsKey($script:cuhUpn) | Should -BeTrue
        $lookups.Unread[$script:cuhUpn].Cells | Should -Be 1
    }
}

Describe 'Cloud PC connected hours -- a user with two Cloud PCs' {
    It 'sums two cells that were read (control)' {
        $lookups = Get-CuhLookups (Get-CuhReportRows -Cells '4', '2.5')
        $lookups.Hours[$script:cuhUpn] | Should -Be 6.5
        $lookups.Unread.Count | Should -Be 0
    }

    It 'keeps the hours of the Cloud PC that was read as a lower bound beside an unread one' {
        $lookups = Get-CuhLookups (Get-CuhReportRows -Cells '""', '12')
        $lookups.Hours[$script:cuhUpn] | Should -Be 12
        $lookups.Unread[$script:cuhUpn].Cells | Should -Be 1
    }

    It 'stores no measured zero when one Cloud PC reads 0 and the other could not be read' {
        $lookups = Get-CuhLookups (Get-CuhReportRows -Cells '0', '"n/a"')
        $lookups.Hours.ContainsKey($script:cuhUpn) | Should -BeFalse
        $lookups.Unread[$script:cuhUpn].Cells | Should -Be 1
    }

    It 'counts every unread cell and keys the user in lower case' {
        $lookups = Get-CuhLookups (Get-CuhReportRows -Cells '""', '"x"' -Upn ' Seat@Contoso.com ')
        $lookups.Unread[$script:cuhUpn].Cells | Should -Be 2
    }

    It 'does not let one user''s unread cell remove another user''s measured zero (control)' {
        $rows = @(Get-CuhReportRows -Cells '""') + @(Get-CuhReportRows -Cells '0' -Upn 'other@contoso.com')
        $lookups = Get-CuhLookups $rows
        $lookups.Hours['other@contoso.com'] | Should -Be 0
        $lookups.Hours['other@contoso.com'] | Should -BeOfType [double]
        $lookups.Unread.ContainsKey('other@contoso.com') | Should -BeFalse
    }

    It 'says every row was never signed into only when each row says so: <Name>' -ForEach @(
        @{ Name = 'both true'; Never = @('true', 'true'); Expected = $true }
        @{ Name = 'the text True and the number 1'; Never = @('"True"', '1'); Expected = $true }
        @{ Name = 'the unread row true, the other false'; Never = @('true', 'false'); Expected = $false }
        @{ Name = 'the unread row false, the other true'; Never = @('false', 'true'); Expected = $false }
        @{ Name = 'the other row without an answer'; Never = @('true', 'null'); Expected = $false }
        @{ Name = 'the other row with text that is no answer'; Never = @('true', '"yes"'); Expected = $false }
    ) {
        $lookups = Get-CuhLookups (Get-CuhReportRows -Cells '""', '0' -NeverSignedIn $Never)
        $lookups.Unread[$script:cuhUpn].EveryNeverSignedIn | Should -BeOfType [bool]
        $lookups.Unread[$script:cuhUpn].EveryNeverSignedIn | Should -Be $Expected
    }

    It 'does not let another user''s row decide it' {
        $rows = @(Get-CuhReportRows -Cells '""' -NeverSignedIn 'true') + @(Get-CuhReportRows -Cells '5' -Upn 'other@contoso.com')
        (Get-CuhLookups $rows).Unread[$script:cuhUpn].EveryNeverSignedIn | Should -BeTrue
    }
}

Describe 'Cloud PC connected hours -- a Cloud PC assigned to nobody' {
    It 'a row without a user marks nobody as unread and stores no hours' -ForEach @(
        @{ Name = 'a blank cell'; Cell = '""' }
        @{ Name = '7 hours'; Cell = '7' }
    ) {
        $lookups = Get-CuhLookups (Get-CuhReportRows -Cells $Cell -Upn '')
        $lookups.Hours.Count | Should -Be 0
        $lookups.Unread.Count | Should -Be 0
    }
}

Describe 'Cloud PC connected hours -- the collector and the orchestrator carry both maps' {
    BeforeAll {
        function script:Get-CuhAst {
            param([string]$RelativePath)
            $tokens = $null; $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:cuhRoot $RelativePath), [ref]$tokens, [ref]$errors)
            if ($errors.Count -gt 0) { throw "$RelativePath does not parse: $($errors[0].Message)" }
            return $ast
        }
        $script:cuhInventoryAst = Get-CuhAst 'modules\SkuInventory.psm1'
        $script:cuhCollector = $script:cuhInventoryAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-TenantSkuInventory' }, $true)
    }

    It 'Get-TenantSkuInventory builds the maps once, from the rows it collected' {
        $script:cuhCollector | Should -Not -BeNullOrEmpty
        $calls = @($script:cuhCollector.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Get-LoaCloudPcUsageHourLookups' }, $true))
        $calls.Count | Should -Be 1
        $elements = @($calls[0].CommandElements)
        $elements[1].ParameterName | Should -Be 'UsageData'
        $elements[2].VariablePath.UserPath | Should -Be 'cloudPcUsageData'
    }

    It 'no code casts the hours cell to a number any more' {
        $casts = @($script:cuhInventoryAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.ConvertExpressionAst] -and $n.Child -is [System.Management.Automation.Language.MemberExpressionAst] -and
            $n.Child.Member.Extent.Text -eq 'TotalUsageInHour' }, $true))
        $casts.Count | Should -Be 0
    }

    It 'returns <Key> from the variable the builder filled' -ForEach @(
        @{ Key = 'LkpCloudPcUsageHours'; Variable = 'lkpCloudPcUsageHours'; Member = 'Hours' }
        @{ Key = 'LkpCloudPcUsageUnread'; Variable = 'lkpCloudPcUsageUnread'; Member = 'Unread' }
    ) {
        $pairs = @($script:cuhCollector.FindAll({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true) |
            ForEach-Object { $_.KeyValuePairs } | Where-Object { $_.Item1.Extent.Text -eq $Key })
        $pairs.Count | Should -Be 1
        $pairs[0].Item2.Extent.Text | Should -Be "`$$Variable"
        $assignments = @($script:cuhCollector.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $n.Left.VariablePath.UserPath -eq $Variable }, $true))
        $assignments.Count | Should -Be 1
        $assignments[0].Right.Extent.Text | Should -Be "`$_cpcHourLookups.$Member"
    }

    It 'the orchestrator hands the unread map to the scenarios' {
        $pairs = @((Get-CuhAst 'Invoke-M365LOA.ps1').FindAll({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true) |
            ForEach-Object { $_.KeyValuePairs } | Where-Object { $_.Item1.Extent.Text -eq 'LkpCloudPcUsageUnread' })
        $pairs.Count | Should -Be 1
        $pairs[0].Item2.Extent.Text | Should -Be '$SkuInventoryData.LkpCloudPcUsageUnread'
    }
}

Describe 'Card 150 -- a Cloud PC with unread hours books nothing' {
    BeforeAll {
        $script:cuhUsed = Get-CuhRun -Cells '12'
        $script:cuhZero = Get-CuhRun -Cells '0'
    }

    It 'a Cloud PC with 12 hours gets no card (control)' {
        $script:cuhUsed.Money.Count | Should -Be 0
        $script:cuhUsed.Notice.Count | Should -Be 0
        $script:cuhUsed.Row.'Cloud PC Total Hours' | Should -Be 12
    }

    It 'a Cloud PC with a measured 0 hours is booked in full (control)' {
        $script:cuhZero.Money.Count | Should -Be 1
        $script:cuhZero.Money[0].Tag | Should -Be 'CPC_DORMANT'
        $script:cuhZero.Money[0].Savings | Should -Be $script:cuhOneAnnual
        $script:cuhZero.Notice.Count | Should -Be 0
        $script:cuhOneAnnual | Should -BeGreaterThan 0
        ([decimal]$script:cuhZero.Row.'Estimated Annual Savings (EUR)' - [decimal]$script:cuhUsed.Row.'Estimated Annual Savings (EUR)') | Should -Be $script:cuhOneAnnual
        "$($script:cuhZero.Row.'Cloud PC Total Hours')" | Should -Be '0'
    }

    It 'a Cloud PC with 5 hours gets the low-usage card (control)' {
        $run = Get-CuhRun -Cells '5'
        $run.Money.Count | Should -Be 1
        $run.Money[0].Tag | Should -Be 'CPC_LOW_USAGE'
        $run.Notice.Count | Should -Be 0
    }

    It 'gets one notice at EUR 0 and no Cloud PC money card for <Name>' -ForEach @(
        @{ Name = 'a blank cell'; Cell = '""' }
        @{ Name = 'a cell of spaces'; Cell = '"  "' }
        @{ Name = 'text'; Cell = '"n/a"' }
        @{ Name = 'a number with a comma'; Cell = '"1,5"' }
        @{ Name = 'a negative number'; Cell = '-3' }
        @{ Name = 'a JSON null'; Cell = 'null' }
    ) {
        $run = Get-CuhRun -Cells $Cell
        Assert-CuhNoticeOnly $run
        $run.Row.'All Tags' | Should -Not -Match 'CPC_'
        $run.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType [decimal]
        $run.Row.'Estimated Annual Savings (EUR)' | Should -Be $script:cuhUsed.Row.'Estimated Annual Savings (EUR)'
        $run.Row.'Primary Category' | Should -Not -Be 'Data Gap'
        "$($run.Row.'Cloud PC Total Hours')" | Should -Be ''
        $run.Ctx.CpcUsageHours | Should -BeNullOrEmpty
    }

    It 'names the Cloud PC in the notice' {
        (Get-CuhRun -Cells '""').Notice[0].Text | Should -BeLike "Cloud PC is provisioned ($(Resolve-SkuFriendlyName $script:cuhPcOne)) but*"
    }

    It 'shows no notice after a recent Cloud PC connection, as no money card would show either' {
        $run = Get-CuhRun -Cells '""' -Days '5'
        $run.Money.Count | Should -Be 0
        $run.Notice.Count | Should -Be 0
    }

    It 'a measured 0 hours after a recent connection gets no card (control)' {
        (Get-CuhRun -Cells '0' -Days '5').Money.Count | Should -Be 0
    }

    It 'a tenant context without the unread map keeps the old no-row card (control)' {
        $run = Get-CuhRun -Cells '""' -OldCaller
        $run.Notice.Count | Should -Be 0
        $run.Money.Count | Should -Be 1
        $run.Money[0].Savings | Should -Be $script:cuhOneAnnual
    }
}

Describe 'Card 150 -- two Cloud PCs, one with unread hours' {
    It 'two measured zeros are booked together (control)' {
        $run = Get-CuhRun -Cells '0', '0'
        $run.Money.Count | Should -Be 1
        $run.Money[0].Savings | Should -Be $script:cuhBothAnnual
    }

    It 'books nothing when the other Cloud PC reads 0: the sum is not a measured zero' {
        Assert-CuhNoticeOnly (Get-CuhRun -Cells '0', '""')
    }

    It 'books no downsize when the other Cloud PC reads 4 hours: the sum is incomplete' {
        $run = Get-CuhRun -Cells '4', '"n/a"'
        Assert-CuhNoticeOnly $run
        $run.Row.'Cloud PC Total Hours' | Should -Be 4
    }

    It 'two Cloud PCs at 4 hours together get the low-usage card (control)' {
        $run = Get-CuhRun -Cells '3', '1'
        $run.Money.Count | Should -Be 1
        $run.Money[0].Tag | Should -Be 'CPC_LOW_USAGE'
    }

    It 'gets no card when the other Cloud PC reads <Hours> hours: use is shown' -ForEach @(@{ Hours = '10' }, @{ Hours = '40' }) {
        $run = Get-CuhRun -Cells $Hours, '""'
        $run.Money.Count | Should -Be 0
        $run.Notice.Count | Should -Be 0
    }

    It 'still gets the notice at 9.9 hours on the other Cloud PC' {
        Assert-CuhNoticeOnly (Get-CuhRun -Cells '9.9', '""')
    }
}

Describe 'Card 150 -- unread hours on a Cloud PC the report says was never signed into' {
    It 'a measured 0 hours and never signed into is booked as never signed into (control)' {
        $run = Get-CuhRun -Cells '0' -NeverSignedIn 'true' -Days 'null'
        $run.Money.Count | Should -Be 1
        $run.Money[0].Tag | Should -Be 'CPC_NEVER_SIGNED_IN'
        $run.Money[0].Savings | Should -Be $script:cuhOneAnnual
    }

    It 'stays booked on <Name>, on the never-signed-in answer' -ForEach @(
        @{ Name = 'a blank cell'; Cell = '""' }
        @{ Name = 'a JSON null'; Cell = 'null' }
    ) {
        $run = Get-CuhRun -Cells $Cell -NeverSignedIn 'true' -Days 'null'
        $run.Notice.Count | Should -Be 0
        $run.Money.Count | Should -Be 1
        $run.Money[0].Tag | Should -Be 'CPC_NEVER_SIGNED_IN'
        $run.Money[0].Category | Should -Be 'Dormant Cloud PC'
        $run.Money[0].Savings | Should -BeOfType [decimal]
        $run.Money[0].Savings | Should -Be $script:cuhOneAnnual
        $run.Money[0].Confidence | Should -Be 'Medium'
        $run.Money[0].Text | Should -BeLike '* has never been signed into since provisioning, according to the Cloud PC connection report. The report returned no readable connected hours for at least one Cloud PC of this account.*The Cloud PC license may be a candidate for removal or reassignment.*Annual cost: *'
        $run.Money[0].Text | Should -Not -Match 'no recent sign-in activity|0 connected hours'
    }

    It 'a Cloud PC without a list price is named at Review with no figure' {
        $run = Get-CuhRun -Cells '""' -NeverSignedIn 'true' -Days 'null' -PcOne 'CPC_LVL_1'
        (Get-SkuMonthlyPrice 'CPC_LVL_1') | Should -Be 0
        $run.Money.Count | Should -Be 1
        $run.Money[0].Tag | Should -Be 'CPC_NEVER_SIGNED_IN'
        $run.Money[0].Savings | Should -BeOfType [decimal]
        $run.Money[0].Savings | Should -Be 0
        $run.Money[0].Confidence | Should -Be 'Review'
        $run.Money[0].Text | Should -BeLike '*(not in the current price list) has never been signed into since provisioning*'
    }

    It 'books both Cloud PCs when every row says never signed into' {
        $run = Get-CuhRun -Cells '""', '0' -NeverSignedIn 'true' -Days 'null'
        $run.Notice.Count | Should -Be 0
        $run.Money.Count | Should -Be 1
        $run.Money[0].Tag | Should -Be 'CPC_NEVER_SIGNED_IN'
        $run.Money[0].Savings | Should -Be $script:cuhBothAnnual
        # One of the two Cloud PCs read 0 hours, so the sentence must not say that none of the named Cloud PCs had readable hours.
        $run.Money[0].Text | Should -BeLike '*The report returned no readable connected hours for at least one Cloud PC of this account.*'
        $run.Money[0].Text | Should -Not -Match 'connected hours for it\.'
    }

    It 'stays booked when the never-signed-in row also carries a last connection 40 days ago (decision 3 as written)' {
        $run = Get-CuhRun -Cells '""' -NeverSignedIn 'true' -Days '40'
        $run.Notice.Count | Should -Be 0
        $run.Money.Count | Should -Be 1
        $run.Money[0].Tag | Should -Be 'CPC_NEVER_SIGNED_IN'
        $run.Money[0].Savings | Should -Be $script:cuhOneAnnual
    }

    It 'books nothing when only one of two Cloud PCs was never signed into (<Name>)' -ForEach @(
        @{ Name = 'the unread one'; Never = @('true', 'false') }
        @{ Name = 'the other one'; Never = @('false', 'true') }
        @{ Name = 'the other one gives no answer'; Never = @('true', 'null') }
    ) {
        Assert-CuhNoticeOnly (Get-CuhRun -Cells '""', '0' -NeverSignedIn $Never -Days 'null')
    }

    It 'books nothing when a never-signed-in row sits beside 3 measured hours' {
        Assert-CuhNoticeOnly (Get-CuhRun -Cells '""', '3' -NeverSignedIn 'true' -Days 'null')
    }

    It 'a Cloud PC provisioned 6 days ago is held at EUR 0 with the provisioning note' {
        $run = Get-CuhRun -Cells '""' -NeverSignedIn 'true' -Days 'null' -MachineAgeDays 6
        $run.Money.Count | Should -Be 1
        $run.Money[0].Savings | Should -BeOfType [decimal]
        $run.Money[0].Savings | Should -Be 0
        $run.Money[0].Confidence | Should -Be 'Review'
        $run.Money[0].Text | Should -Match 'provisioned 6 day\(s\) ago'
    }

    It 'an account in its onboarding window is held at EUR 0 with the onboarding note' {
        $run = Get-CuhRun -Cells '""' -NeverSignedIn 'true' -Days 'null' -Onboarding
        @($run.Recs | Where-Object { $_.Tag -eq 'ONBOARDING_WATCH' }).Count | Should -Be 1
        $run.Money.Count | Should -Be 1
        $run.Money[0].Savings | Should -BeOfType [decimal]
        $run.Money[0].Savings | Should -Be 0
        $run.Money[0].Text | Should -Match 'still inside its onboarding window'
    }

    It 'carries High confidence when the account has no sign-in on record either (card 150 alone)' {
        $run = Get-CuhRun -Cells '""' -NeverSignedIn 'true' -Days 'null' -NoSignInCard150Alone
        $run.Ctx.LastSignIn | Should -Be ''
        $run.Money.Count | Should -Be 1
        $run.Money[0].Tag | Should -Be 'CPC_NEVER_SIGNED_IN'
        $run.Money[0].Savings | Should -Be $script:cuhOneAnnual
        $run.Money[0].Confidence | Should -Be 'High'
    }
}

Describe 'Card 150 -- the notice carries no hedge note of its own' {
    It 'adds no provisioning note to the notice of a Cloud PC provisioned 6 days ago' {
        $run = Get-CuhRun -Cells '""' -MachineAgeDays 6
        Assert-CuhNoticeOnly $run
        $run.Notice[0].Text | Should -Not -Match 'provisioned 6 day|no saving is claimed'
    }

    It 'adds no onboarding note to the notice of an account in its onboarding window' {
        $run = Get-CuhRun -Cells '""' -Days 'null' -Onboarding
        @($run.Recs | Where-Object { $_.Tag -eq 'ONBOARDING_WATCH' }).Count | Should -Be 1
        Assert-CuhNoticeOnly $run
        $run.Notice[0].Text | Should -Not -Match 'onboarding window|no saving is claimed'
    }
}

Describe 'Card 215 -- the Windows license beside a Cloud PC with unread hours' {
    BeforeAll {
        $script:cuhWinAnnual = [math]::Round((Get-SkuMonthlyPrice 'WIN10_PRO_ENT_SUB') * 12, 2)
        function script:Get-CuhWindowsCard { param($Run) , @($Run.Recs | Where-Object { $_.Tag -eq 'WINDOWS_WASTE' }) }
    }

    It 'the Windows license has a list price' { $script:cuhWinAnnual | Should -BeGreaterThan 0 }

    It 'books the Windows license beside a Cloud PC with a measured 0 hours and a connection 40 days ago (control)' {
        $card = Get-CuhWindowsCard (Get-CuhRun -Cells '0' -Days '40' -WindowsOnMac)
        $card.Count | Should -Be 1
        $card[0].Savings | Should -BeOfType [decimal]
        $card[0].Savings | Should -Be $script:cuhWinAnnual
    }

    It 'holds the Windows license at EUR 0 as in use beside 12 measured hours (control)' {
        $card = Get-CuhWindowsCard (Get-CuhRun -Cells '12' -Days '40' -WindowsOnMac)
        $card.Count | Should -Be 1
        $card[0].Savings | Should -BeOfType [decimal]
        $card[0].Savings | Should -Be 0
        $card[0].Text | Should -Match 'Cloud PC shows recent use'
    }

    # The old cast read '1,5' as 15 hours and a JSON true as 1: card 215 held the license as in use. A blank cell was 0 hours and booked.
    It 'holds the Windows license at EUR 0 as unverified on <Name> and a connection 40 days ago' -ForEach @(
        @{ Name = 'a blank cell'; Cell = '""' }
        @{ Name = 'a JSON null'; Cell = 'null' }
        @{ Name = 'a comma number'; Cell = '"1,5"' }
        @{ Name = 'a JSON true'; Cell = 'true' }
        @{ Name = 'text'; Cell = '"n/a"' }
    ) {
        $card = Get-CuhWindowsCard (Get-CuhRun -Cells $Cell -Days '40' -WindowsOnMac)
        $card.Count | Should -Be 1
        $card[0].Savings | Should -BeOfType [decimal]
        $card[0].Savings | Should -Be 0
        $card[0].Confidence | Should -Be 'Review'
        $card[0].Text | Should -Match 'its usage data was unavailable in this run, so the VDA/Windows 365 dependency could not be verified'
        $card[0].Text | Should -Not -Match 'Cloud PC shows recent use'
    }

    It 'holds it as unverified when the other Cloud PC read 0 hours' {
        $card = Get-CuhWindowsCard (Get-CuhRun -Cells '""', '0' -Days '40' -WindowsOnMac)
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 0
        $card[0].Text | Should -Match 'could not be verified'
    }

    It 'holds it as in use when the other Cloud PC read 4 hours' {
        $card = Get-CuhWindowsCard (Get-CuhRun -Cells '""', '4' -Days '40' -WindowsOnMac)
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 0
        $card[0].Text | Should -Match 'Cloud PC shows recent use'
    }

    # The per-user never-signed-in flag is true when any row says so; card 215 skips both hedges on it.
    It 'holds it as unverified when one Cloud PC was signed into with unread hours and the other never was' {
        $card = Get-CuhWindowsCard (Get-CuhRun -Cells '""', '0' -NeverSignedIn 'false', 'true' -Days '40' -WindowsOnMac)
        $card.Count | Should -Be 1
        $card[0].Savings | Should -BeOfType [decimal]
        $card[0].Savings | Should -Be 0
        $card[0].Confidence | Should -Be 'Review'
        $card[0].Text | Should -Match 'could not be verified'
    }

    It 'books the Windows license when every Cloud PC row says never signed into, unread hours or not (control)' {
        $card = Get-CuhWindowsCard (Get-CuhRun -Cells '""', '0' -NeverSignedIn 'true' -Days 'null' -WindowsOnMac)
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be $script:cuhWinAnnual
    }

    # Pins the behaviour of the per-user flag where NO hours cell is unread, on purpose: there one never-signed-in row still
    # stands for the user, 12 read hours on the other Cloud PC or not. This change leaves that as it was.
    It 'keeps the any-row never-signed-in flag where every hours cell was read: 12 read hours beside a never-signed-in Cloud PC still book (control)' {
        $card = Get-CuhWindowsCard (Get-CuhRun -Cells '12', '0' -NeverSignedIn 'false', 'true' -Days '40' -WindowsOnMac)
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be $script:cuhWinAnnual
    }
}

Describe 'Card 271 -- Office never activated beside a Cloud PC with unread hours' {
    BeforeAll {
        function script:Get-CuhOfficeCard { param($Run) , @($Run.Recs | Where-Object { $_.Tag -eq 'NEVER_ACTIVATED' }) }
    }

    It 'says the Cloud PC shows no connection on a measured 0 hours (control)' {
        $card = Get-CuhOfficeCard (Get-CuhRun -Cells '0' -Days '40' -NoOfficeRoute)
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match "The assigned Cloud PC shows no connection in the report's window"
    }

    It 'says the hours could not be read, never that no row came back, on <Name>' -ForEach @(
        @{ Name = 'a blank cell'; Cell = '""' }
        @{ Name = 'a JSON null'; Cell = 'null' }
    ) {
        $card = Get-CuhOfficeCard (Get-CuhRun -Cells $Cell -Days '40' -NoOfficeRoute)
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match 'the connection report returned no readable connected hours for at least one Cloud PC of this account -- verify Cloud PC use'
        $card[0].Text | Should -Not -Match 'no usage row|shows no connection|hours for it'
    }

    It 'says so for at least one Cloud PC when the other read 0 hours' {
        $card = Get-CuhOfficeCard (Get-CuhRun -Cells '""', '0' -Days '40' -NoOfficeRoute)
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match 'no readable connected hours for at least one Cloud PC of this account'
        $card[0].Text | Should -Not -Match 'no usage row|shows no connection|hours for it'
    }

    It 'says so when one Cloud PC was signed into with unread hours and the other never was' {
        $card = Get-CuhOfficeCard (Get-CuhRun -Cells '""', '0' -NeverSignedIn 'false', 'true' -Days '40' -NoOfficeRoute)
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match 'no readable connected hours for at least one Cloud PC of this account'
        $card[0].Text | Should -Not -Match 'shows no connection'
    }

    It 'says the Cloud PC shows no connection when every row says never signed into (control)' {
        $card = Get-CuhOfficeCard (Get-CuhRun -Cells '""', '0' -NeverSignedIn 'true' -Days 'null' -NoOfficeRoute)
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match "The assigned Cloud PC shows no connection in the report's window"
    }

    # As on card 215: with no unread cell the any-row flag stands as before, on purpose.
    It 'keeps the any-row never-signed-in flag where every hours cell was read: says no connection beside 12 read hours (control)' {
        $card = Get-CuhOfficeCard (Get-CuhRun -Cells '12', '0' -NeverSignedIn 'false', 'true' -Days '40' -NoOfficeRoute)
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match "The assigned Cloud PC shows no connection in the report's window"
        $card[0].Text | Should -Not -Match 'connected hours'
    }

    It 'names the hours that were read beside an unread cell' {
        $card = Get-CuhOfficeCard (Get-CuhRun -Cells '""', '4' -Days '40' -NoOfficeRoute)
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match 'The assigned Cloud PC shows 4 connected hours'
        $card[0].Text | Should -Not -Match 'no readable connected hours'
    }

    It 'keeps the no-row sentence for a tenant context without the unread map (control)' {
        $card = Get-CuhOfficeCard (Get-CuhRun -Cells '""' -Days '40' -NoOfficeRoute -OldCaller)
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match 'the connection report returned no usage row for it'
    }
}
