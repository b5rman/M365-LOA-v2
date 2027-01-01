# ReportReadability.Tests.ps1 -- register item 68: a usage report whose columns cannot be read counts as not downloaded.
#
# Before: the audit reads a report cell by the column's name. A column that is not there gives nothing, and the number readers
# turn nothing into 0, so a renamed "Send Count" meant 0 mails sent for every account of a tenant, with no warning.
# Now: modules/GraphCollection.psm1 names the columns the audit relies on (the column rules) and judges each downloaded report
# once; a report that fails ends exactly as a failed download, and the run stops where a core activity report cannot be read.
#
# The first Describe derives the column rules by a run: it removes each column Microsoft documents from a fully active account and
# compares everything the audit writes for it. Synthetic data only.
using module ..\modules\Classes.psm1

BeforeDiscovery {
    $rrHeaderFile = Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot 'ReportReadability.Headers.psd1') -SkipLimitCheck
    # One case per documented column. Built here: a case list assigned in BeforeAll generates no test.
    $rrColumnCases = @(foreach ($report in ($rrHeaderFile.Keys | Sort-Object)) {
            foreach ($column in $rrHeaderFile[$report].Columns) { @{ Report = $report; Column = $column } }
        })
    $rrReportCases = @(foreach ($report in ($rrHeaderFile.Keys | Sort-Object)) { @{ Report = $report } })
}

BeforeAll {
    $script:rrRoot = Split-Path -Parent $PSScriptRoot
    Import-Module "$script:rrRoot\modules\Helpers.psm1" -Force
    Import-Module "$script:rrRoot\modules\GraphCollection.psm1" -Force
    Import-Module "$script:rrRoot\modules\UserContext.psm1" -Force
    Import-Module "$script:rrRoot\modules\ScenarioEngine.psm1" -Force
    Import-Module "$script:rrRoot\modules\OutputWriter.psm1" -Force

    $script:rrSkuData = Initialize-SkuData -ScriptRoot $script:rrRoot -WarningAction SilentlyContinue 6> $null
    $script:rrScenarios = @(Import-Scenarios -Path (Join-Path $script:rrRoot 'scenarios'))
    $script:rrHeaders = Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot 'ReportReadability.Headers.psd1') -SkipLimitCheck
    $script:rrLive = Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot 'ReportReadability.LiveNames.psd1') -SkipLimitCheck
    $script:rrUpn = 'active@contoso.com'
    $script:rrKeyColumn = @{ oneDriveUsage = 'Owner Principal Name' }

    # A value that counts for the column: the account is active in every documented column of every report.
    function script:Get-RrCellValue {
        param([string]$Report, [string]$Column)
        $recent = [datetime]::UtcNow.AddDays(-2).ToString('yyyy-MM-dd')
        if ($Column -in @('User Principal Name', 'Owner Principal Name')) { return $script:rrUpn }
        if ($Column -eq 'Report Refresh Date') { return [datetime]::UtcNow.AddDays(-1).ToString('yyyy-MM-dd') }
        if ($Column -eq 'Report Period') { return '90' }
        if ($Column -eq 'Is Deleted') { return 'False' }
        if ($Column -eq 'Deleted Date') { return '' }
        if ($Column -match 'Date$') { return $recent }
        if ($Column -match '^(Has .+ License|Is Licensed|Has Archive|Has Other Action|Activated On Shared Computer)$') { return 'True' }
        if ($Report -eq 'm365AppDetail') { return 'Yes' }
        if ($Report -eq 'teamsDeviceUsage' -and $Column -like 'Used *') { return 'Yes' }
        if ($Report -eq 'emailAppUsage' -and $Column -match '(For (Mac|Windows|Mobile|Web)|App)$') { return $recent }
        if ($Column -match '\(Byte\)$') { return '7516192768' }
        if ($Column -eq 'Product Type') { return 'MICROSOFT 365 APPS FOR ENTERPRISE' }
        if ($Column -in @('Display Name', 'Owner Display Name', 'Tenant Display Name', 'Shared Channel Tenant Display Names')) { return 'Contoso' }
        if ($Column -eq 'Assigned Products') { return 'MICROSOFT 365 E3' }
        if ($Column -eq 'Site URL') { return 'https://contoso-my.sharepoint.com/personal/active' }
        if ($Column -eq 'User Id') { return '00000000-0000-0000-0000-000000000001' }
        if ($Column -match 'Duration$') { return 'PT7H' }
        return '7'
    }

    # The value of a column that shows no use: what the cell holds for an account that did nothing there.
    function script:Get-RrIdleValue {
        param([string]$Report, [string]$Column)
        $active = Get-RrCellValue -Report $Report -Column $Column
        if ($Column -in @('User Principal Name', 'Owner Principal Name', 'Report Refresh Date', 'Report Period', 'Is Deleted', 'Deleted Date')) { return $active }
        if ($active -in @('Yes')) { return 'No' }
        if ($active -in @('True')) { return 'False' }
        if ($active -match '^\d+$') { return '0' }
        return ''
    }

    # The eleven reports for the one account, every documented column filled. -WithoutReport and -WithoutColumn leave one column
    # out of one report. -Solo <column> empties every other column of that report first, so that a column whose twin would hide its
    # absence (an app used on Windows and on Mac) stands alone.
    function script:New-RrReports {
        param([string]$WithoutReport, [string]$WithoutColumn, [string]$SoloReport, [string]$Solo)
        $reports = @{}
        foreach ($report in $script:rrHeaders.Keys) {
            $row = [ordered]@{}
            foreach ($column in $script:rrHeaders[$report].Columns) {
                if ($report -eq $WithoutReport -and $column -eq $WithoutColumn) { continue }
                $row[$column] = if ($report -eq $SoloReport -and $column -ne $Solo) { Get-RrIdleValue -Report $report -Column $column } else { Get-RrCellValue -Report $report -Column $column }
            }
            $reports[$report] = @([PSCustomObject]$row)
        }
        $reports
    }

    # The orchestrator's per-user path: report rows -> lookups -> context -> every scenario -> CSV row. Modelled on Invoke-OdSeat of
    # tests/ExoOnlyStoredData.Tests.ps1. Returns the context and one text that holds everything the audit writes for the account.
    function script:Invoke-RrSeat {
        param([Parameter(Mandatory)][hashtable]$Reports, [string]$Skus = 'SPE_E3')
        $upn = $script:rrUpn
        $lookups = Build-ReportLookups -Reports $Reports 6> $null 3> $null
        $inv = @{
            LkpUserObj = @{ $upn = [PSCustomObject]@{ DisplayName = 'Active User'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $true } }
            UserLicenseMap = @{ $upn = $Skus }; UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = @{ $upn = @{} }
            LkpSignIn = @{ $upn = @{ lastSignInDateTime = [datetime]::UtcNow.AddDays(-2).ToString('o'); lastNonInteractiveSignInDateTime = $null } }; SignInDataLoaded = $true
            LkpMailboxType = @{ $upn = 'UserMailbox' }; LkpLitigationHold = @{}; LkpArchiveStatus = @{ $upn = 'None' }
            LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inv `
            -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
            -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} } `
            -SkuData $script:rrSkuData -Thresholds @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        if ($null -eq $ctx) { return @{ Ctx = $null; Text = 'NO ACCOUNT' } }
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        $tenant = @{
            AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:rrSkuData
            AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0; TenantFamily = 'Enterprise'
            UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = @{ $upn = @{} }; CaDataLoaded = $true; ExoConnected = $true; ExoDataPopulated = $true
            Lookups = $lookups
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
        }
        $recs = @(Invoke-Scenarios -Scenarios $script:rrScenarios -Context $ctx -TenantContext $tenant)
        $row = Build-UserRow -Context $ctx -Recommendations ([Recommendation[]]$recs) -PrimaryCategory (Get-PrimaryCategory -Results ([Recommendation[]]$recs)) -SkuInventoryData $inv
        $lines = [System.Collections.Generic.List[string]]::new()
        foreach ($property in $row.PSObject.Properties) { $lines.Add("$($property.Name)=$($property.Value)") }
        foreach ($rec in $recs) { $lines.Add("CARD $($rec.Tag)|$($rec.Savings)|$($rec.ComplianceCost)|$($rec.Confidence)|$($rec.Tier)|$($rec.Text)") }
        @{ Ctx = $ctx; Row = $row; Recs = $recs; Text = ($lines -join "`n") }
    }

    # Is the column named by the column rules of its report, in any of the three kinds or as the key?
    function script:Test-RrClassified {
        param([string]$Report, [string]$Column)
        $rule = Get-LoaReportColumnRule -ReportName $Report
        if ($null -eq $rule) { return $false }
        return ($Column -eq $rule.Key) -or ($Column -in @($rule.Required)) -or ($Column -in @($rule.Watch)) -or (@($rule.StateAware.Keys) -contains $Column) -or ($Column -in @($rule.NotServed))
    }
}

Describe 'The column rules name every report column the audit reads' {
    BeforeAll {
        # Every chain run in one go, then the first one again: the audit reads the clock, and a day that turns in between would show
        # as a change no column caused.
        $script:rrChanged = @{}
        foreach ($attempt in 1..2) {
            $script:rrBaseline = (Invoke-RrSeat -Reports (New-RrReports)).Text
            $script:rrChanged = @{}
            foreach ($report in $script:rrHeaders.Keys) {
                foreach ($column in $script:rrHeaders[$report].Columns) {
                    $text = (Invoke-RrSeat -Reports (New-RrReports -WithoutReport $report -WithoutColumn $column)).Text
                    $soloWith = (Invoke-RrSeat -Reports (New-RrReports -SoloReport $report -Solo $column)).Text
                    $soloWithout = (Invoke-RrSeat -Reports (New-RrReports -SoloReport $report -Solo $column -WithoutReport $report -WithoutColumn $column)).Text
                    $script:rrChanged["$report|$column"] = ($text -cne $script:rrBaseline) -or ($soloWith -cne $soloWithout)
                }
            }
            if ((Invoke-RrSeat -Reports (New-RrReports)).Text -ceq $script:rrBaseline) { break }
            if ($attempt -eq 2) { throw 'The account changed between two identical runs twice: the comparison cannot be trusted.' }
        }
    }

    It 'the fully active account gets a row and the comparison has something to find' {
        $script:rrBaseline | Should -Match 'User Principal Name=active@contoso\.com'
        @($script:rrChanged.Keys).Count | Should -BeGreaterThan 150
        @($script:rrChanged.Keys | Where-Object { $script:rrChanged[$_] }).Count | Should -BeGreaterThan 40
    }

    # "Changes" = on the fully active account, or on the account for which this column is the only one of its report that shows use.
    It 'a column whose removal changes the row or the cards is classified: <Column> of <Report>' -ForEach $rrColumnCases {
        $script:rrChanged.ContainsKey("$Report|$Column") | Should -BeTrue
        if ($script:rrChanged["$Report|$Column"]) {
            Test-RrClassified -Report $Report -Column $Column | Should -BeTrue -Because "the audit reads '$Column' of $Report, so the column rules must say what happens when it is missing"
        }
    }

    It 'every Required column and the key of <Report> is one the audit really reads' -ForEach $rrReportCases {
        $rule = Get-LoaReportColumnRule -ReportName $Report
        $rule | Should -Not -BeNullOrEmpty
        $names = @($rule.Key) + @($rule.Required)
        $names.Count | Should -BeGreaterThan 1
        foreach ($name in $names) {
            $script:rrChanged.ContainsKey("$Report|$name") | Should -BeTrue -Because "'$name' must be a column Microsoft documents for $Report"
            $script:rrChanged["$Report|$name"] | Should -BeTrue -Because "a Required column nothing reads could drop $Report for nothing: '$name'"
        }
    }

    It 'every Required column of <Report> is a name a stored run proved' -ForEach $rrReportCases {
        $rule = Get-LoaReportColumnRule -ReportName $Report
        $script:rrLive.Runs | Should -BeGreaterThan 10
        foreach ($name in @($rule.Required)) {
            $script:rrLive.Names.ContainsKey("$Report|$name") | Should -BeTrue -Because "'$name' of $Report needs a stored run that proves the name before it may drop a report"
            $entry = $script:rrLive.Names["$Report|$name"]
            $entry.Runs | Should -BeGreaterThan 0 -Because "'$name' of $Report was never seen with a value in a stored run"
            if ($entry.ContainsKey('PairedWith')) {
                # The export cell is fed by two columns, so a stored run proves the pair and not this name. Its direct proof is a
                # recorded PASS of tools/Invoke-ReportColumnCheck.ps1 on a live tenant: that run finds every Required name in the header.
                $script:rrLive.ContainsKey('LiveCheck') | Should -BeTrue -Because "'$name' of $Report is proven only together with '$($entry.PairedWith)': record a live PASS of the check tool, or move the column to the watch list"
                $script:rrLive.LiveCheck.Verdict | Should -BeExactly 'PASS'
                $script:rrLive.LiveCheck.Date | Should -Match '^\d{4}-\d{2}-\d{2}$'
                $script:rrLive.LiveCheck.Path | Should -BeIn @('parallel', 'sequential')
                # The PASS proves the names that were Required on that day, and no name made Required since.
                @($script:rrLive.LiveCheck.Covered) | Should -Contain "$Report|$name" -Because "the live check of $($script:rrLive.LiveCheck.Date) did not cover '$name' of ${Report}: run the check tool again and record it"
            }
        }
    }

    It '<Report> has a column a stored run proves alone, which proves the join on its key' -ForEach $rrReportCases {
        $rule = Get-LoaReportColumnRule -ReportName $Report
        $alone = @(@($rule.Required) + @($rule.Watch) + @($rule.StateAware.Keys) | Where-Object {
                $script:rrLive.Names.ContainsKey("$Report|$_") -and $script:rrLive.Names["$Report|$_"].Runs -gt 0 -and -not $script:rrLive.Names["$Report|$_"].ContainsKey('PairedWith') })
        $alone.Count | Should -BeGreaterThan 0 -Because "a value of $Report reaches an account only through '$($rule.Key)', so one column proven alone proves the key"
    }

    It 'a column the live report did not serve is on the NotServed list and on no other: it would warn on every run' {
        # The live run found every Required column and all but one Watch column. Microsoft documents that one and does not serve it, so as
        # a Watch column it would put a warning into every run of every tenant. Its absence reads as "not used"; nothing tells it apart.
        foreach ($missing in @($script:rrLive.LiveCheck.MissingWatch)) {
            $report, $column = $missing -split '\|', 2
            $rule = Get-LoaReportColumnRule -ReportName $report
            @($rule.NotServed) | Should -Contain $column -Because "'$column' of $report is not in the live header"
            @($rule.Required) | Should -Not -Contain $column
            @($rule.Watch) | Should -Not -Contain $column
            @($rule.StateAware.Keys) | Should -Not -Contain $column -Because 'no reader tells its absence apart'
        }
    }

    It 'a NotServed column of <Report> rests on the live check, and its absence is neither judged nor spoken of' -ForEach $rrReportCases {
        $rule = Get-LoaReportColumnRule -ReportName $Report
        foreach ($column in @($rule.NotServed)) {
            @($script:rrLive.LiveCheck.MissingWatch) | Should -Contain "$Report|$column" -Because 'only a live run can say that a documented column is not served'
            $rows = @((New-RrReports -WithoutReport $Report -WithoutColumn $column)[$Report])
            $reading = Test-LoaReportReadable -ReportName $Report -Rows $rows
            $reading.Readable | Should -BeTrue
            @($reading.MissingWatch).Count | Should -Be 0
        }
    }

    It 'the rules hold one NotServed column today, so the two tests above decide something' {
        @((Get-LoaReportColumnRule).Values | ForEach-Object { @($_.NotServed) } | Where-Object { $_ }) | Should -Be @('Used Chrome OS')
    }

    It 'the stored runs prove some names only as a pair, so the rule above has something to decide' {
        $paired = @($script:rrLive.Names.Keys | Where-Object { $script:rrLive.Names[$_].ContainsKey('PairedWith') })
        $paired.Count | Should -BeGreaterThan 10
        $requiredPaired = @($paired | Where-Object { $report, $column = $_ -split '\|', 2; $column -in @((Get-LoaReportColumnRule -ReportName $report).Required) })
        $requiredPaired.Count | Should -BeGreaterThan 10
    }

    It 'the rules of <Report> are well formed' -ForEach $rrReportCases {
        $rule = Get-LoaReportColumnRule -ReportName $Report
        $expectedKey = if ($script:rrKeyColumn.ContainsKey($Report)) { $script:rrKeyColumn[$Report] } else { 'User Principal Name' }
        $rule.Key | Should -BeExactly $expectedKey
        @($rule.Required) | Should -Not -Contain $rule.Key
        foreach ($name in @($rule.Numeric)) { @($rule.Required) | Should -Contain $name -Because 'a number check only makes sense on a Required column' }
        $rule.ContainsKey('NotServed') | Should -BeTrue
        $all = @($rule.Required) + @($rule.Watch) + @($rule.StateAware.Keys) + @($rule.NotServed) | Where-Object { $_ }
        @($all | Group-Object | Where-Object Count -GT 1).Count | Should -Be 0 -Because 'a column has one kind'
        foreach ($name in $all) { $script:rrHeaders[$Report].Columns | Should -Contain $name -Because "'$name' must be a documented column of $Report" }
        foreach ($reader in @($rule.StateAware.Values)) { Get-Command -Name $reader -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty -Because "the reader '$reader' must exist" }
    }

    It 'the whole table names the eleven reports and nothing else' {
        $table = Get-LoaReportColumnRule
        @($table.Keys | Sort-Object) | Should -Be @($script:rrHeaders.Keys | Sort-Object)
        Get-LoaReportColumnRule -ReportName 'copilotUsage' | Should -BeNullOrEmpty
    }
}

Describe 'Test-LoaReportReadable' {
    BeforeAll {
        # Email activity rows: -Send is the Send Count cell of each row, in order. $null for -Without leaves a column out of every row.
        function script:New-RrEmailRows {
            param([object[]]$Send = @('3', '0', '12'), [string[]]$Without = @())
            $index = 0
            foreach ($value in $Send) {
                $index++
                $row = [ordered]@{
                    'User Principal Name' = "user$index@contoso.com"; 'Send Count' = $value; 'Receive Count' = '4'; 'Read Count' = '2'
                    'Meeting Created Count' = '1'; 'Meeting Interacted Count' = '1'; 'Report Period' = '90'
                }
                foreach ($name in $Without) { $row.Remove($name) }
                [PSCustomObject]$row
            }
        }
        function script:Assert-RrReading {
            param($Reading, [bool]$Readable, [string[]]$MissingRequired = @(), [string[]]$UnreadableNumeric = @(), [string[]]$MissingWatch = @())
            $Reading | Should -BeOfType ([hashtable])
            $Reading.Readable | Should -BeOfType ([bool])
            $Reading.Readable | Should -Be $Readable
            @($Reading.MissingRequired) -join '|' | Should -BeExactly ($MissingRequired -join '|')
            @($Reading.UnreadableNumeric) -join '|' | Should -BeExactly ($UnreadableNumeric -join '|')
            @($Reading.MissingWatch) -join '|' | Should -BeExactly ($MissingWatch -join '|')
        }
    }

    It 'reads a report that has every column and numbers in them' {
        $reading = Test-LoaReportReadable -ReportName 'emailActivity' -Rows @(New-RrEmailRows)
        Assert-RrReading $reading -Readable $true
        $reading.RowCount | Should -Be 3
    }

    It 'does not read a report without a Required column, and names it' {
        Assert-RrReading (Test-LoaReportReadable -ReportName 'emailActivity' -Rows @(New-RrEmailRows -Without 'Send Count')) -Readable $false -MissingRequired 'Send Count'
    }

    It 'names two missing Required columns in ordinal order' {
        Assert-RrReading (Test-LoaReportReadable -ReportName 'emailActivity' -Rows @(New-RrEmailRows -Without 'Send Count', 'Read Count')) -Readable $false -MissingRequired 'Read Count', 'Send Count'
    }

    It 'sorts the names it gives, whatever their order in the rules' {
        # The rules name the Teams columns in another order than the ordinal one, and not in its reverse either.
        $rows = @([PSCustomObject]@{ 'User Principal Name' = 'user1@contoso.com'; 'Meetings Organized Count' = '1' })
        Assert-RrReading (Test-LoaReportReadable -ReportName 'teamsActivity' -Rows $rows) -Readable $false -MissingRequired 'Call Count', 'Meeting Count', 'Private Chat Message Count', 'Team Chat Message Count'
        $watchRows = @([PSCustomObject]@{ 'User Principal Name' = 'user1@contoso.com'; 'Exchange Last Activity Date' = ''; 'Teams Last Activity Date' = ''; 'OneDrive Last Activity Date' = ''; 'SharePoint Last Activity Date' = '' })
        Assert-RrReading (Test-LoaReportReadable -ReportName 'activeUserDetail' -Rows $watchRows) -Readable $true -MissingWatch 'Has Exchange License', 'Has OneDrive License', 'Has SharePoint License', 'Has Teams License', 'Is Deleted'
        $numberRows = @(1..12 | ForEach-Object { [PSCustomObject]@{ 'User Principal Name' = "user$_@contoso.com"; 'Team Chat Message Count' = 'n/a'; 'Private Chat Message Count' = 'n/a'; 'Call Count' = 'n/a'; 'Meeting Count' = 'n/a'; 'Meetings Organized Count' = '1' } })
        Assert-RrReading (Test-LoaReportReadable -ReportName 'teamsActivity' -Rows $numberRows) -Readable $false -UnreadableNumeric 'Call Count', 'Meeting Count', 'Private Chat Message Count', 'Team Chat Message Count'
    }

    It 'does not read a report without its key column' {
        Assert-RrReading (Test-LoaReportReadable -ReportName 'emailActivity' -Rows @(New-RrEmailRows -Without 'User Principal Name')) -Readable $false -MissingRequired 'User Principal Name'
    }

    It 'asks the OneDrive usage report for its own key column' {
        $rows = @([PSCustomObject]@{ 'User Principal Name' = 'user1@contoso.com'; 'Storage Used (Byte)' = '10'; 'File Count' = '1' })
        Assert-RrReading (Test-LoaReportReadable -ReportName 'oneDriveUsage' -Rows $rows) -Readable $false -MissingRequired 'Owner Principal Name'
    }

    It 'reads a report without a Watch column, and names the column' {
        $rows = @([PSCustomObject]@{ 'User Principal Name' = 'user1@contoso.com'; 'Team Chat Message Count' = '1'; 'Private Chat Message Count' = '1'; 'Call Count' = '1'; 'Meeting Count' = '1' })
        Assert-RrReading (Test-LoaReportReadable -ReportName 'teamsActivity' -Rows $rows) -Readable $true -MissingWatch 'Meetings Organized Count'
    }

    It 'reads a report without a StateAware column and says nothing about it' {
        Assert-RrReading (Test-LoaReportReadable -ReportName 'emailActivity' -Rows @(New-RrEmailRows -Without 'Meeting Created Count', 'Meeting Interacted Count')) -Readable $true
    }

    It 'does not read a number column in which more than half of the filled cells hold no digit' {
        $send = @(1..11 | ForEach-Object { 'Unlimited' }) + @(1..9 | ForEach-Object { '5' })
        Assert-RrReading (Test-LoaReportReadable -ReportName 'emailActivity' -Rows @(New-RrEmailRows -Send $send)) -Readable $false -UnreadableNumeric 'Send Count'
    }

    It 'reads a number column in which exactly half of the filled cells hold no digit' {
        $send = @(1..10 | ForEach-Object { 'Unlimited' }) + @(1..10 | ForEach-Object { '5' })
        Assert-RrReading (Test-LoaReportReadable -ReportName 'emailActivity' -Rows @(New-RrEmailRows -Send $send)) -Readable $true
    }

    It 'does not judge a number column with nine filled cells, and judges one with ten' {
        Assert-RrReading (Test-LoaReportReadable -ReportName 'emailActivity' -Rows @(New-RrEmailRows -Send @(1..9 | ForEach-Object { 'Unlimited' }))) -Readable $true
        Assert-RrReading (Test-LoaReportReadable -ReportName 'emailActivity' -Rows @(New-RrEmailRows -Send @(1..10 | ForEach-Object { 'Unlimited' }))) -Readable $false -UnreadableNumeric 'Send Count'
    }

    It 'counts a blank cell for neither side' {
        $send = @(1..19 | ForEach-Object { '' }) + @('4')
        Assert-RrReading (Test-LoaReportReadable -ReportName 'emailActivity' -Rows @(New-RrEmailRows -Send $send)) -Readable $true
        $mostlyBlank = @(1..30 | ForEach-Object { ' ' }) + @(1..6 | ForEach-Object { 'Unlimited' }) + @(1..4 | ForEach-Object { '7' })
        Assert-RrReading (Test-LoaReportReadable -ReportName 'emailActivity' -Rows @(New-RrEmailRows -Send $mostlyBlank)) -Readable $false -UnreadableNumeric 'Send Count'
    }

    It 'takes a number written with a separator as readable: <_>' -ForEach @('1,234', '12,5', '1.0', '-3', ' 42 ') {
        $cell = $_
        Assert-RrReading (Test-LoaReportReadable -ReportName 'emailActivity' -Rows @(New-RrEmailRows -Send @(1..12 | ForEach-Object { $cell }))) -Readable $true
    }

    It 'reads a report with no rows, a missing report and a report that has no rules' {
        Assert-RrReading (Test-LoaReportReadable -ReportName 'emailActivity' -Rows @()) -Readable $true
        Assert-RrReading (Test-LoaReportReadable -ReportName 'emailActivity' -Rows $null) -Readable $true
        (Test-LoaReportReadable -ReportName 'emailActivity' -Rows @()).RowCount | Should -Be 0
        Assert-RrReading (Test-LoaReportReadable -ReportName 'copilotUsage' -Rows @([PSCustomObject]@{ Anything = 'x' })) -Readable $true
    }

    It 'does not judge the values of a column that holds no numbers' {
        $rows = @(1..12 | ForEach-Object {
                [PSCustomObject]@{ 'User Principal Name' = "user$_@contoso.com"; 'Used Windows' = 'Sometimes'; 'Used Mac' = 'Sometimes'; 'Used Web' = 'Sometimes'; 'Used iOS' = 'Sometimes'; 'Used Android Phone' = 'Sometimes'; 'Used Chrome OS' = 'No'; 'Used Linux' = 'No' }
            })
        Assert-RrReading (Test-LoaReportReadable -ReportName 'teamsDeviceUsage' -Rows $rows) -Readable $true
    }

    It 'reads the header from the first row, also where a later row lacks a cell' {
        $rows = @(New-RrEmailRows) + @([PSCustomObject]@{ 'User Principal Name' = 'short@contoso.com' })
        Assert-RrReading (Test-LoaReportReadable -ReportName 'emailActivity' -Rows $rows) -Readable $true
    }
}

Describe 'Set-LoaReportReadability' {
    BeforeAll {
        # What Get-GraphReports holds after its downloads: the rows per report and the load status per report.
        function script:New-RrDownload {
            param([hashtable]$Reports = (New-RrReports), [string[]]$Failed = @())
            $status = @{}
            foreach ($name in @($Reports.Keys)) { $status[$name] = $true }
            foreach ($name in $Failed) { $Reports[$name] = @(); $status[$name] = $false }
            @{ Reports = $Reports; Status = $status; Warnings = [System.Collections.Generic.List[string]]::new() }
        }
        $script:rrProfileBefore = $env:LOA_OUTPUT_PROFILE
    }
    AfterEach {
        if ($null -eq $script:rrProfileBefore) { Remove-Item Env:LOA_OUTPUT_PROFILE -ErrorAction SilentlyContinue } else { $env:LOA_OUTPUT_PROFILE = $script:rrProfileBefore }
    }

    It 'an unreadable report ends exactly as a failed download' {
        $d = New-RrDownload -Reports (New-RrReports -WithoutReport 'emailActivity' -WithoutColumn 'Send Count')
        $dropped = Set-LoaReportReadability -Reports $d.Reports -LoadStatus $d.Status -SkippedWarnings $d.Warnings 3> $null
        , $d.Reports['emailActivity'] | Should -BeOfType ([array])
        @($d.Reports['emailActivity']).Count | Should -Be 0
        $d.Status['emailActivity'] | Should -BeOfType ([bool])
        $d.Status['emailActivity'] | Should -BeFalse
        $d.Warnings.Count | Should -Be 1
        $d.Warnings[0] | Should -BeExactly "Email activity report - column(s) 'Send Count' could not be read; the report is treated as not downloaded"
        $dropped | Should -BeOfType ([hashtable])
        @($dropped.Keys) | Should -Be @('emailActivity')
        @($dropped['emailActivity']) | Should -Be @('Send Count')
    }

    It 'a readable report is untouched' {
        $d = New-RrDownload
        $before = @{}; foreach ($name in @($d.Reports.Keys)) { $before[$name] = $d.Reports[$name] }
        $dropped = Set-LoaReportReadability -Reports $d.Reports -LoadStatus $d.Status -SkippedWarnings $d.Warnings 3> $null
        $dropped | Should -BeOfType ([hashtable])
        $dropped.Count | Should -Be 0
        $d.Warnings.Count | Should -Be 0
        $before.Keys.Count | Should -Be 11
        foreach ($name in @($before.Keys)) {
            [object]::ReferenceEquals($before[$name], $d.Reports[$name]) | Should -BeTrue -Because "$name was readable"
            $d.Status[$name] | Should -BeTrue
        }
    }

    It 'a report that failed to download is not judged' {
        $d = New-RrDownload -Failed 'emailActivity', 'mailboxUsage'
        $d.Reports['mailboxUsage'] = $null
        $dropped = Set-LoaReportReadability -Reports $d.Reports -LoadStatus $d.Status -SkippedWarnings $d.Warnings 3> $null
        $dropped.Count | Should -Be 0
        $d.Warnings.Count | Should -Be 0
        $d.Status['emailActivity'] | Should -BeFalse
        $d.Reports['mailboxUsage'] | Should -BeNullOrEmpty
    }

    It 'leaves a report alone whose status says it did not download, whatever rows it still holds' {
        # Whoever set the status owns that report's message: the check neither speaks of it nor touches its rows.
        $d = New-RrDownload
        $rows = @([PSCustomObject]@{ 'User Principal Name' = 'user1@contoso.com' })
        $d.Reports['teamsActivity'] = $rows
        $d.Status['teamsActivity'] = $false
        $dropped = Set-LoaReportReadability -Reports $d.Reports -LoadStatus $d.Status -SkippedWarnings $d.Warnings 3> $null
        $dropped.Count | Should -Be 0
        $d.Warnings.Count | Should -Be 0
        [object]::ReferenceEquals($rows, $d.Reports['teamsActivity']) | Should -BeTrue
        # Control: the same rows under a status of "downloaded" are dropped.
        $d.Status['teamsActivity'] = $true
        (Set-LoaReportReadability -Reports $d.Reports -LoadStatus $d.Status -SkippedWarnings $d.Warnings 3> $null).Count | Should -Be 1
    }

    It 'a missing Watch column keeps the report and says so once' {
        $d = New-RrDownload -Reports (New-RrReports -WithoutReport 'teamsActivity' -WithoutColumn 'Meetings Organized Count')
        $dropped = Set-LoaReportReadability -Reports $d.Reports -LoadStatus $d.Status -SkippedWarnings $d.Warnings 3> $null
        $dropped.Count | Should -Be 0
        $d.Status['teamsActivity'] | Should -BeTrue
        @($d.Reports['teamsActivity']).Count | Should -Be 1
        $d.Warnings.Count | Should -Be 1
        $d.Warnings[0] | Should -BeExactly "Teams activity report - column(s) 'Meetings Organized Count' not found; what the audit reads from them is missing in this run"
    }

    It 'names a missing column and a column of non-numbers of one report in one line, sorted' {
        $rows = @(1..12 | ForEach-Object { [PSCustomObject]@{ 'User Principal Name' = "user$_@contoso.com"; 'Read Count' = 'zz-secret-value'; 'Receive Count' = '4' } })
        $d = New-RrDownload
        $d.Reports['emailActivity'] = $rows
        $dropped = Set-LoaReportReadability -Reports $d.Reports -LoadStatus $d.Status -SkippedWarnings $d.Warnings 3> $null
        $d.Warnings.Count | Should -Be 1
        $d.Warnings[0] | Should -BeExactly "Email activity report - column(s) 'Read Count', 'Send Count' could not be read; the report is treated as not downloaded"
        @($dropped['emailActivity']) | Should -Be @('Read Count', 'Send Count')
    }

    It 'puts no cell value and no account name in what it says' {
        $rows = @(1..12 | ForEach-Object { [PSCustomObject]@{ 'User Principal Name' = "person$_@contoso.com"; 'Send Count' = 'zz-secret-value'; 'Receive Count' = '4'; 'Read Count' = '1' } })
        $d = New-RrDownload
        $d.Reports['emailActivity'] = $rows
        $console = @(Set-LoaReportReadability -Reports $d.Reports -LoadStatus $d.Status -SkippedWarnings $d.Warnings 3>&1 | Where-Object { $_ -is [System.Management.Automation.WarningRecord] } | ForEach-Object { $_.Message })
        $said = @($d.Warnings) + $console
        $said.Count | Should -BeGreaterThan 1
        ($said -join "`n") | Should -Not -Match 'zz-secret-value|person\d+@|contoso'
    }

    It 'warns on the console in the Standard profile and not in the Secure profile' {
        Remove-Item Env:LOA_OUTPUT_PROFILE -ErrorAction SilentlyContinue
        $d = New-RrDownload -Reports (New-RrReports -WithoutReport 'emailActivity' -WithoutColumn 'Send Count')
        $standard = @(Set-LoaReportReadability -Reports $d.Reports -LoadStatus $d.Status -SkippedWarnings $d.Warnings 3>&1 | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
        $standard.Count | Should -Be 1
        $standard[0].Message | Should -Match "Email activity report - column\(s\) 'Send Count' could not be read"
        $env:LOA_OUTPUT_PROFILE = 'Secure'
        $d = New-RrDownload -Reports (New-RrReports -WithoutReport 'emailActivity' -WithoutColumn 'Send Count')
        $secure = @(Set-LoaReportReadability -Reports $d.Reports -LoadStatus $d.Status -SkippedWarnings $d.Warnings 3>&1 | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
        $secure.Count | Should -Be 0
        $d.Warnings.Count | Should -Be 1
    }

    It 'works without a warnings list' {
        $d = New-RrDownload -Reports (New-RrReports -WithoutReport 'emailActivity' -WithoutColumn 'Send Count')
        { Set-LoaReportReadability -Reports $d.Reports -LoadStatus $d.Status -SkippedWarnings $null 3> $null } | Should -Not -Throw
        $d.Status['emailActivity'] | Should -BeFalse
    }

    It 'the data tokens follow: <Report> withholds <Token> and keeps <Kept>' -ForEach @(
        @{ Report = 'emailActivity'; Column = 'Send Count'; Token = 'ActivityData'; Kept = 'TeamsDeviceData' }
        @{ Report = 'sharePointActivity'; Column = 'Visited Page Count'; Token = 'ActivityData'; Kept = 'ActivationsData' }
        @{ Report = 'teamsDeviceUsage'; Column = 'Used Windows'; Token = 'TeamsDeviceData'; Kept = 'ActivityData' }
        @{ Report = 'm365AppDetail'; Column = 'Word (Web)'; Token = 'M365AppUsageData'; Kept = 'ActivityData' }
        @{ Report = 'emailAppUsage'; Column = 'Outlook For Web'; Token = 'EmailAppUsageData'; Kept = 'ActivityData' }
        @{ Report = 'activations'; Column = 'Product Type'; Token = 'ActivationsData'; Kept = 'ActivityData' }
    ) {
        $d = New-RrDownload
        $tokensBefore = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $true -ReportLoadStatus $d.Status 3> $null
        $tokensBefore | Should -Contain $Token
        $d = New-RrDownload -Reports (New-RrReports -WithoutReport $Report -WithoutColumn $Column)
        [void](Set-LoaReportReadability -Reports $d.Reports -LoadStatus $d.Status -SkippedWarnings $d.Warnings 3> $null)
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $true -ReportLoadStatus $d.Status 3> $null
        $tokens | Should -Not -Contain $Token
        $tokens | Should -Contain $Kept
    }

    It 'the readers then see no row where they saw a measured zero before' {
        # Today: a mailbox usage report without its size column reads as a mailbox of 0 MB, and a missing send count as a column gap.
        $reports = New-RrReports -WithoutReport 'mailboxUsage' -WithoutColumn 'Storage Used (Byte)'
        $today = Invoke-RrSeat -Reports $reports
        $today.Ctx.MailboxSizeMB | Should -Be 0
        $d = New-RrDownload -Reports (New-RrReports -WithoutReport 'mailboxUsage' -WithoutColumn 'Storage Used (Byte)')
        [void](Set-LoaReportReadability -Reports $d.Reports -LoadStatus $d.Status -SkippedWarnings $d.Warnings 3> $null)
        (Invoke-RrSeat -Reports $d.Reports).Ctx.MailboxSizeMB | Should -BeNullOrEmpty

        $d = New-RrDownload -Reports (New-RrReports -WithoutReport 'emailActivity' -WithoutColumn 'Send Count')
        (Get-LoaMailCountReading -Ctx (Invoke-RrSeat -Reports $d.Reports).Ctx).Send.State | Should -BeExactly 'ColumnAbsent'
        [void](Set-LoaReportReadability -Reports $d.Reports -LoadStatus $d.Status -SkippedWarnings $d.Warnings 3> $null)
        (Get-LoaMailCountReading -Ctx (Invoke-RrSeat -Reports $d.Reports).Ctx).Send.State | Should -BeExactly 'RowAbsent'
    }

    It 'gives each report its label, and an unknown report its own name' {
        Get-LoaReportLabel -ReportName 'emailActivity' | Should -BeExactly 'Email activity'
        Get-LoaReportLabel -ReportName 'oneDriveUsage' | Should -BeExactly 'OneDrive storage usage'
        Get-LoaReportLabel -ReportName 'somethingElse' | Should -BeExactly 'somethingElse'
        foreach ($name in @((Get-LoaReportColumnRule).Keys)) { Get-LoaReportLabel -ReportName $name | Should -Not -BeExactly $name }
    }
}

Describe 'Get-GraphReports judges the reports once, before it reports on them' {
    BeforeAll {
        $parseErrors = $null; $tokens = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:rrRoot 'modules\GraphCollection.psm1'), [ref]$tokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0
        $script:rrGet = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-GraphReports' }, $true)
        $script:rrCalls = @($script:rrGet.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Set-LoaReportReadability' }, $true))
    }

    It 'calls the check exactly once' {
        $script:rrGet | Should -Not -BeNullOrEmpty
        $script:rrCalls.Count | Should -Be 1
    }

    It 'calls it after the downloads and before the lines that say which reports arrived' {
        $stop = @($script:rrGet.FindAll({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Member.Value -eq 'Stop' -and $n.Expression.Extent.Text -eq '$dlStopwatch' }, $true))
        $stop.Count | Should -Be 1
        $unavailable = @($script:rrGet.FindAll({ param($n) $n -is [System.Management.Automation.Language.ExpandableStringExpressionAst] -and $n.Value -like 'Report unavailable:*' }, $true))
        $unavailable.Count | Should -Be 1
        $script:rrCalls[0].Extent.StartOffset | Should -BeGreaterThan $stop[0].Extent.StartOffset
        $script:rrCalls[0].Extent.StartOffset | Should -BeLessThan $unavailable[0].Extent.StartOffset
    }

    It 'returns what it dropped under the key UnreadableReports' {
        $assignments = @($script:rrGet.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left -is [System.Management.Automation.Language.IndexExpressionAst] -and $n.Left.Index.Extent.Text -match '^["'']UnreadableReports["'']$' }, $true))
        $assignments.Count | Should -Be 1
        $assignments[0].Left.Target.Extent.Text | Should -BeExactly '$reportResults'
    }
}

Describe 'Get-LoaUnreadableCoreReportMessage' {
    It 'gives the stop message for a core activity report, naming the report and the columns' {
        $lines = Get-LoaUnreadableCoreReportMessage -Unreadable @{ emailActivity = [string[]]@('Send Count', 'Read Count') }
        $lines.Count | Should -Be 1
        $lines[0] | Should -BeExactly "ABORT: Microsoft changed the layout of the Email activity report: column(s) 'Read Count', 'Send Count' could not be read. This version of the audit cannot assess this tenant, and nothing was written for the customer. Pass this message on to the person who provided the audit and wait for an updated version."
    }

    It 'gives one line per core report, in the order email, Teams, OneDrive, SharePoint' {
        $lines = Get-LoaUnreadableCoreReportMessage -Unreadable @{ sharePointActivity = [string[]]@('Visited Page Count'); teamsActivity = [string[]]@('Call Count'); emailActivity = [string[]]@('Send Count'); oneDriveActivity = [string[]]@('Synced File Count') }
        $lines.Count | Should -Be 4
        $lines[0] | Should -Match 'the Email activity report'
        $lines[1] | Should -Match 'the Teams activity report'
        $lines[2] | Should -Match 'the OneDrive activity report'
        $lines[3] | Should -Match 'the SharePoint activity report'
    }

    It 'says nothing for <_>, which is no core activity report' -ForEach @('activeUserDetail', 'm365AppDetail', 'mailboxUsage', 'emailAppUsage', 'oneDriveUsage', 'teamsDeviceUsage', 'activations') {
        $lines = Get-LoaUnreadableCoreReportMessage -Unreadable @{ $_ = [string[]]@('Some Column') }
        , $lines | Should -BeOfType ([array])
        $lines.Count | Should -Be 0
    }

    It 'says nothing for an empty table and for none at all' {
        (Get-LoaUnreadableCoreReportMessage -Unreadable @{}).Count | Should -Be 0
        (Get-LoaUnreadableCoreReportMessage -Unreadable $null).Count | Should -Be 0
    }

    It 'stops on the same four reports whose failed download withholds the activity data' {
        $parseErrors = $null; $tokens = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:rrRoot 'modules\Helpers.psm1'), [ref]$tokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0
        $function = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-AvailableDataTokens' }, $true)
        $assignment = @($function.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$coreActivityReports' }, $true))
        $assignment.Count | Should -Be 1
        $helpersList = @($assignment[0].Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { $_.Value })
        $helpersList.Count | Should -Be 4
        foreach ($name in $helpersList) { (Get-LoaUnreadableCoreReportMessage -Unreadable @{ $name = [string[]]@('X') }).Count | Should -Be 1 -Because "$name withholds ActivityData when it fails to download" }
    }
}

Describe 'Get-GraphReports drops an unreadable report on a run of the real collector' {
    # The collector itself, on its sequential path: the token call gives no token, so every report comes from Download-GraphReport,
    # which is replaced by rows that hold every column the rules name. The column check is the real one.
    BeforeAll {
        $script:rrVarOf = @{
            getOffice365ActiveUserDetail = 'activeUserDetail'; getM365AppUserDetail = 'm365AppDetail'; getEmailActivityUserDetail = 'emailActivity'
            getTeamsUserActivityUserDetail = 'teamsActivity'; getOneDriveActivityUserDetail = 'oneDriveActivity'; getSharePointActivityUserDetail = 'sharePointActivity'
            getMailboxUsageDetail = 'mailboxUsage'; getEmailAppUsageUserDetail = 'emailAppUsage'; getOneDriveUsageAccountDetail = 'oneDriveUsage'
            getTeamsDeviceUsageUserDetail = 'teamsDeviceUsage'; getOffice365ActivationsUserDetail = 'activations'
        }
        $script:rrProfileBeforeRun = $env:LOA_OUTPUT_PROFILE
    }
    BeforeEach {
        $global:LoaRrCollectorReports = New-RrReports
        $global:LoaRrVarOf = $script:rrVarOf
        $script:rrHostLines = [System.Collections.Generic.List[string]]::new()
        Mock Invoke-MgGraphRequest -ModuleName GraphCollection {
            $resp = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::OK)
            $resp.RequestMessage = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, [string]$Uri)
            $resp
        }
        Mock Download-GraphReport -ModuleName GraphCollection { $global:LoaRrCollectorReports[$global:LoaRrVarOf[$ReportName]] }
        Mock Download-GraphReportNoPeriod -ModuleName GraphCollection { $global:LoaRrCollectorReports[$global:LoaRrVarOf[$ReportName]] }
        Mock Invoke-GraphWithRetry -ModuleName GraphCollection { throw 'the Copilot reports are not under test' }
        Mock Write-Log -ModuleName GraphCollection { }
        Mock Write-Host -ModuleName GraphCollection { $script:rrHostLines.Add([string]$Object) }
    }
    AfterEach {
        if ($null -eq $script:rrProfileBeforeRun) { Remove-Item Env:LOA_OUTPUT_PROFILE -ErrorAction SilentlyContinue } else { $env:LOA_OUTPUT_PROFILE = $script:rrProfileBeforeRun }
    }
    AfterAll { Remove-Variable -Name LoaRrCollectorReports, LoaRrVarOf -Scope Global -ErrorAction SilentlyContinue }

    It 'returns every report as downloaded and an empty table when all can be read' {
        $warnings = [System.Collections.Generic.List[string]]::new()
        $result = Get-GraphReports -ReportPeriod 'D90' -SkippedWarnings $warnings 3> $null
        Should -Invoke Download-GraphReport -ModuleName GraphCollection -Times 10 -Exactly
        foreach ($name in $script:rrVarOf.Values) {
            $result.ReportLoadStatus[$name] | Should -BeTrue -Because "$name holds every column"
            @($result[$name]).Count | Should -Be 1
        }
        $result.UnreadableReports | Should -BeOfType ([hashtable])
        $result.UnreadableReports.Count | Should -Be 0
        @($warnings | Where-Object { $_ -match 'could not be read|not found' }).Count | Should -Be 0
    }

    It 'returns a report without a Required column as not downloaded, and says which' {
        $global:LoaRrCollectorReports = New-RrReports -WithoutReport 'oneDriveActivity' -WithoutColumn 'Synced File Count'
        $warnings = [System.Collections.Generic.List[string]]::new()
        $result = Get-GraphReports -ReportPeriod 'D90' -SkippedWarnings $warnings 3> $null
        $result.ReportLoadStatus['oneDriveActivity'] | Should -BeOfType ([bool])
        $result.ReportLoadStatus['oneDriveActivity'] | Should -BeFalse
        @($result['oneDriveActivity']).Count | Should -Be 0
        $result.ReportLoadStatus['emailActivity'] | Should -BeTrue
        @($result.UnreadableReports.Keys) | Should -Be @('oneDriveActivity')
        @($result.UnreadableReports['oneDriveActivity']) | Should -Be @('Synced File Count')
        $warnings | Should -Contain "OneDrive activity report - column(s) 'Synced File Count' could not be read; the report is treated as not downloaded"
        (Get-LoaUnreadableCoreReportMessage -Unreadable $result.UnreadableReports).Count | Should -Be 1
        # The lookups the orchestrator builds next hold no row of that report.
        (Build-ReportLookups -Reports $result 6> $null 3> $null).OneDrive.Count | Should -Be 0
    }

    It 'tells the Secure console that the dropped report is unavailable, not downloaded' {
        $env:LOA_OUTPUT_PROFILE = 'Secure'
        $global:LoaRrCollectorReports = New-RrReports -WithoutReport 'emailActivity' -WithoutColumn 'Read Count'
        $null = Get-GraphReports -ReportPeriod 'D90' -SkippedWarnings ([System.Collections.Generic.List[string]]::new()) 3> $null
        @($script:rrHostLines | Where-Object { $_ -match 'Report unavailable: Email activity - related activity data is incomplete\.' }).Count | Should -Be 1
        @($script:rrHostLines | Where-Object { $_ -match 'Downloaded: Email activity' }).Count | Should -Be 0
        @($script:rrHostLines | Where-Object { $_ -match 'Downloaded: Teams activity - 1 row\(s\)' }).Count | Should -Be 1
        @($script:rrHostLines | Where-Object { $_ -match 'Usage reports downloaded: 10 / 11' }).Count | Should -Be 1
    }

    It 'does not put a report that failed to download into the table' {
        Mock Download-GraphReport -ModuleName GraphCollection { if ($ReportName -eq 'getEmailActivityUserDetail') { return $null }; $global:LoaRrCollectorReports[$global:LoaRrVarOf[$ReportName]] }
        $warnings = [System.Collections.Generic.List[string]]::new()
        $result = Get-GraphReports -ReportPeriod 'D90' -SkippedWarnings $warnings 3> $null
        $result.ReportLoadStatus['emailActivity'] | Should -BeFalse
        $result.UnreadableReports.Count | Should -Be 0
        (Get-LoaUnreadableCoreReportMessage -Unreadable $result.UnreadableReports).Count | Should -Be 0
    }
}
