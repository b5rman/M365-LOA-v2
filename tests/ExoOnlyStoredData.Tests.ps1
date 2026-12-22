# ExoOnlyStoredData.Tests.ps1 -- audit finding 26: stored OneDrive data is preserved before an Exchange-only move.
#
# Before: 256-ExoOnlyDowngrade read OneDrive ACTIVITY only. An Office 365 E1 seat with 20 emails, no file actions and
# 50 GB stored was booked at EUR 62.40 a year for a move to Exchange Online Plan 1, which carries no OneDrive.
# Now: Build-UserContext keeps the raw stored bytes and the file count as nullable whole numbers, Helpers names the
# storage state and the OneDrive supplier among the licences that stay, and 256 books the move only when the drive is
# verified empty or a remaining licence is shown to hold the data. A missing usage row keeps the booking and says so.
#
# Driven from report rows through Build-ReportLookups and Build-UserContext into the ordered scenario set, the CSV row
# and the remediation plan. Synthetic data only.
using module ..\modules\Classes.psm1

BeforeAll {
    $script:odRoot = Split-Path -Parent $PSScriptRoot
    Import-Module "$script:odRoot\modules\Helpers.psm1" -Force
    Import-Module "$script:odRoot\modules\GraphCollection.psm1" -Force
    Import-Module "$script:odRoot\modules\UserContext.psm1" -Force
    Import-Module "$script:odRoot\modules\ScenarioEngine.psm1" -Force
    Import-Module "$script:odRoot\modules\OutputWriter.psm1" -Force
    Import-Module "$script:odRoot\modules\RemediationEngine.psm1" -Force

    $script:odSkuData = Initialize-SkuData -ScriptRoot $script:odRoot -WarningAction SilentlyContinue 6> $null
    $script:odScenarios = @(Import-Scenarios -Path (Join-Path $script:odRoot 'scenarios'))
    $script:odTag = 'EXO_ONLY_DOWNGRADE'
    $script:odUpn = 'user@contoso.com'
    $script:odGb50 = '53687091200'
    $script:odOneTb = [long]1099511627776
    $script:odTwoGb = [long]2147483648
    # Office 365 E1 to Exchange Online Plan 1 at the loaded prices: the figure the plan names (62.40 at 8.70 and 3.50).
    $script:odBooked = [math]::Round(((Get-SkuMonthlyPrice 'STANDARDPACK') - (Get-SkuMonthlyPrice 'EXCHANGESTANDARD')) * 12, 2)
    $script:odDisclosure = 'OneDrive storage could not be verified for this account.'
    $script:odActions = Import-RemediationActions -Path (Join-Path $script:odRoot 'remediation\RemediationActions.json')
    $script:odConfig = Get-EngagementConfig -ScriptRoot $script:odRoot
    $script:odExoAction = $script:odActions.Actions[$script:odTag].Action

    # A oneDriveUsage report row. $null for a value leaves the COLUMN out; '' is a blank cell.
    function script:New-OdUsageRow {
        param($Bytes = '0', $Files = '0', [string]$Upn = $script:odUpn)
        $row = [ordered]@{ 'Owner Principal Name' = $Upn; 'Is Deleted' = 'False' }
        if ($null -ne $Bytes) { $row['Storage Used (Byte)'] = $Bytes }
        if ($null -ne $Files) { $row['File Count'] = $Files }
        [PSCustomObject]$row
    }

    # The orchestrator's per-user path for one email-only seat: report rows -> lookups -> context -> every scenario -> CSV row.
    function script:Invoke-OdSeat {
        param(
            [string]$Skus = 'STANDARDPACK', [object]$UsageRow, [int]$FilesViewed = 0, [string]$Upn = $script:odUpn,
            [hashtable]$LicenseOff, [object[]]$ExtraRecs = @(), [switch]$Only256, [hashtable]$TenantExtra
        )
        $reports = @{
            activeUserDetail = @([PSCustomObject]@{ 'User Principal Name' = $Upn; 'Is Deleted' = 'False' })
            emailActivity    = @([PSCustomObject]@{ 'User Principal Name' = $Upn; 'Send Count' = '8'; 'Receive Count' = '12'; 'Read Count' = '0' })
            mailboxUsage     = @([PSCustomObject]@{ 'User Principal Name' = $Upn; 'Storage Used (Byte)' = '1073741824'; 'Item Count' = '100' })
            oneDriveUsage    = @(if ($UsageRow) { $UsageRow })
            oneDriveActivity = @(if ($FilesViewed -gt 0) { [PSCustomObject]@{ 'User Principal Name' = $Upn; 'Viewed Or Edited File Count' = "$FilesViewed"; 'Synced File Count' = '0'; 'Shared Internally File Count' = '0'; 'Shared Externally File Count' = '0' } })
        }
        $lookups = Build-ReportLookups -Reports $reports 6> $null
        $lookups.Activations = @{}
        # Every held licence has its Teams plans switched off, as on a seat that was never given Teams: with Teams entitled, 090's
        # no-Teams swap books first and 256 stands down, so the email-only route is not the one under test.
        $off = @{}; foreach ($held in @($Skus -split ';' | Where-Object { $_ })) { $off[$held] = @('TEAMS1', 'TEAMS_EXPLORATORY', 'MCOSTANDARD') }
        if ($LicenseOff) { foreach ($key in $LicenseOff.Keys) { $off[$key] = @($off[$key]) + @($LicenseOff[$key]) | Where-Object { $_ } } }
        $offMap = @{}; foreach ($key in $off.Keys) { $offMap[$key] = [System.Collections.Generic.HashSet[string]]::new([string[]]@($off[$key]), [StringComparer]::OrdinalIgnoreCase) }
        $inv = @{
            LkpUserObj = @{ $Upn = [PSCustomObject]@{ DisplayName = 'Test User'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $true } }
            UserLicenseMap = $(if ($Skus) { @{ $Upn = $Skus } } else { @{} }); UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = @{ $Upn = $offMap }
            LkpSignIn = @{ $Upn = @{ lastSignInDateTime = [datetime]::UtcNow.AddDays(-2).ToString('o'); lastNonInteractiveSignInDateTime = $null } }; SignInDataLoaded = $true
            LkpMailboxType = @{ $Upn = 'UserMailbox' }; LkpLitigationHold = @{}; LkpArchiveStatus = @{ $Upn = 'None' }
            LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        $ctx = Build-UserContext -UPN $Upn -Lookups $lookups -SkuInventoryData $inv `
            -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
            -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} } `
            -SkuData $script:odSkuData -Thresholds @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        $tenant = @{
            AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:odSkuData
            AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0; TenantFamily = 'Enterprise'
            UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = @{ $Upn = $offMap }; CaDataLoaded = $true; ExoConnected = $true; ExoDataPopulated = $true
            Lookups = @{ Activations = @{} }
            # A complete, empty DLP read: without one a move that removes the Exchange DLP right is held (audit finding 37).
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
        }
        if ($TenantExtra) { foreach ($key in $TenantExtra.Keys) { $tenant[$key] = $TenantExtra[$key] } }
        # -Only256: scenario 256 with no earlier card, for a stack whose second suite 070 would otherwise book for removal.
        $run = if ($Only256) { @($script:odScenarios | Where-Object { $_.Tag -eq $script:odTag }) } else { $script:odScenarios }
        $recs = @(Invoke-Scenarios -Scenarios $run -Context $ctx -TenantContext $tenant) + @($ExtraRecs)
        $row = Build-UserRow -Context $ctx -Recommendations ([Recommendation[]]$recs) -PrimaryCategory (Get-PrimaryCategory -Results ([Recommendation[]]$recs)) -SkuInventoryData $inv
        @{ Ctx = $ctx; Recs = $recs; Row = $row; Card = @($recs | Where-Object { $_.Tag -eq $script:odTag }) }
    }

    # The row's money, typed first (a blank or a missing column passes a bare "Should -Be 0").
    function script:Assert-OdRowSavings {
        param($Seat, [decimal]$Expected)
        $Seat.Row.PSObject.Properties['Estimated Annual Savings (EUR)'] | Should -Not -BeNullOrEmpty
        $Seat.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $Seat.Row.'Estimated Annual Savings (EUR)' | Should -Be $Expected
    }

    function script:Assert-OdWithheld {
        param($Seat, [decimal]$RowSavings = 0)
        $Seat.Card.Count | Should -Be 1
        $card = $Seat.Card[0]
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be 0
        $card.Confidence | Should -BeExactly 'Review'
        $card.Tier | Should -Be 2
        $card.Metadata['RemediationIneligible'] | Should -BeTrue
        $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'a card the evidence zeroes claims no licence'
        $card.Text | Should -Match 'A standalone Exchange Online plan includes no OneDrive'
        $card.Text | Should -Match 'Migrate or retain'
        $card.Text | Should -Not -Match 'Potential annual savings|Annual cost:'
        Assert-OdRowSavings -Seat $Seat -Expected $RowSavings
    }

    function script:Assert-OdBooked {
        param($Seat, [decimal]$Beside = 0)
        $Seat.Card.Count | Should -Be 1
        $card = $Seat.Card[0]
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be $script:odBooked
        $card.Confidence | Should -BeExactly 'Medium'
        $card.Metadata['RemediationIneligible'] | Should -Not -BeTrue
        @($card.Metadata.FlaggedSkus) | Should -Be @('STANDARDPACK')
        Assert-OdRowSavings -Seat $Seat -Expected ($script:odBooked + $Beside)
    }

    function script:New-OdRec {
        param([string]$Tag, [decimal]$Savings, [int]$Priority = 40)
        $rec = [Recommendation]::new()
        $rec.Tag = $Tag; $rec.Category = 'Synthetic'; $rec.Text = "$Tag synthetic card."; $rec.Savings = $Savings; $rec.Tier = 2; $rec.Priority = $Priority; $rec.Confidence = 'Review'
        $rec
    }

    function script:Get-OdMemberships {
        param([object[]]$Rows, [string]$Upn)
        $folder = Join-Path $TestDrive "run-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $csv = Export-LicenseOptimizationCsv -Rows $Rows -OutputFolder $folder -Timestamp '20261202_000000' 6> $null
        $imported = @(Import-Csv -LiteralPath $csv -Encoding UTF8)
        $plan = Build-RemediationPlan -UserRows $imported -ActionData $script:odActions -Config $script:odConfig
        $packages = @(@($plan.Phases | ForEach-Object { $_.Packages }) + @($plan.ComplianceLane))
        @{
            Imported = $imported
            Actions  = @($packages | Where-Object { @($_.Users | Where-Object { $_.UPN -eq $Upn }).Count -gt 0 } | ForEach-Object { $_.Action })
            Unplanned = @($plan.Unplanned)
        }
    }
}

Describe 'Finding 26 -- ConvertTo-LoaWholeNumber reads a nonnegative whole number or nothing' {
    It 'reads <Text> as <Expected>' -ForEach @(
        @{ Text = '0'; Expected = [long]0 }
        @{ Text = '1'; Expected = [long]1 }
        @{ Text = ' 12 '; Expected = [long]12 }
        @{ Text = '53687091200'; Expected = [long]53687091200 }
        @{ Text = '9223372036854775807'; Expected = [long]::MaxValue }
    ) {
        $value = ConvertTo-LoaWholeNumber $Text
        $null -eq $value | Should -BeFalse
        $value | Should -BeOfType ([long])
        $value | Should -Be $Expected
    }

    It 'reads <Label> as null' -ForEach @(
        @{ Label = 'a blank'; Text = '' }
        @{ Label = 'spaces'; Text = '   ' }
        @{ Label = 'a negative'; Text = '-1' }
        @{ Label = 'a decimal point'; Text = '1.0' }
        @{ Label = 'a grouped number'; Text = '1,024' }
        @{ Label = 'an exponent'; Text = '1e3' }
        @{ Label = 'one above Int64'; Text = '9223372036854775808' }
        @{ Label = 'hexadecimal'; Text = '0x10' }
        @{ Label = 'trailing letters'; Text = '12abc' }
        @{ Label = 'a plus sign'; Text = '+5' }
        @{ Label = 'an inner space'; Text = '1 024' }
        @{ Label = 'an Arabic-Indic digit'; Text = [string][char]0x0663 }
    ) {
        $null -eq (ConvertTo-LoaWholeNumber $Text) | Should -BeTrue
    }

    It 'reads null as null, and the same under a comma-decimal culture' {
        $null -eq (ConvertTo-LoaWholeNumber $null) | Should -BeTrue
        $saved = [cultureinfo]::CurrentCulture
        try {
            [cultureinfo]::CurrentCulture = [cultureinfo]::GetCultureInfo('nl-BE')
            $null -eq (ConvertTo-LoaWholeNumber '1.024') | Should -BeTrue
            ConvertTo-LoaWholeNumber '53687091200' | Should -Be ([long]53687091200)
        } finally { [cultureinfo]::CurrentCulture = $saved }
    }

    It 'leaves a nullable class field null for a blank cell, where the raw cell would read 0' {
        $ctx = [UserContext]::new()
        $ctx.ODUsedBytes = ConvertTo-LoaWholeNumber ''
        $null -eq $ctx.ODUsedBytes | Should -BeTrue
        $ctx.ODFileCount = ConvertTo-LoaWholeNumber ''
        $null -eq $ctx.ODFileCount | Should -BeTrue
    }
}

Describe 'Finding 26 -- Build-UserContext keeps the stored bytes and the file count as measured' {
    It 'a new context measures nothing' {
        $ctx = [UserContext]::new()
        $null -eq $ctx.ODUsedBytes | Should -BeTrue
        $null -eq $ctx.ODFileCount | Should -BeTrue
    }

    It 'keeps <Bytes> bytes exactly, beside the rounded display value <Mb>' -ForEach @(
        @{ Bytes = '1'; Expected = [long]1; Mb = 0 }
        @{ Bytes = '52428'; Expected = [long]52428; Mb = 0 }
        @{ Bytes = '52429'; Expected = [long]52429; Mb = 0.1 }
        @{ Bytes = '53687091200'; Expected = [long]53687091200; Mb = 51200 }
    ) {
        $ctx = (Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes $Bytes)).Ctx
        $ctx.ODUsedBytes | Should -BeOfType ([long])
        $ctx.ODUsedBytes | Should -Be $Expected
        $ctx.ODStorageMB | Should -Be $Mb
    }

    It 'keeps an explicit zero as a measured zero' {
        $ctx = (Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes '0' -Files '0')).Ctx
        $null -eq $ctx.ODUsedBytes | Should -BeFalse
        $ctx.ODUsedBytes | Should -BeOfType ([long])
        $ctx.ODUsedBytes | Should -Be 0
        $null -eq $ctx.ODFileCount | Should -BeFalse
        $ctx.ODFileCount | Should -BeOfType ([long])
        $ctx.ODFileCount | Should -Be 0
    }

    It 'reads <Label> bytes as unmeasured and leaves the display value as before (<Mb>)' -ForEach @(
        @{ Label = 'blank'; Bytes = ''; Mb = 0 }
        @{ Label = 'negative'; Bytes = '-1'; Mb = -0 }
        @{ Label = 'fractional'; Bytes = '1.0'; Mb = 0 }
        @{ Label = 'overflowing'; Bytes = '9223372036854775808'; Mb = 8796093022208 }
        @{ Label = 'malformed'; Bytes = 'n/a'; Mb = 0 }
    ) {
        $ctx = (Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes $Bytes)).Ctx
        $null -eq $ctx.ODUsedBytes | Should -BeTrue
        $ctx.ODStorageMB | Should -Be $Mb
    }

    It 'reads a missing column and a missing row as unmeasured' {
        $noColumn = (Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes $null -Files $null)).Ctx
        $null -eq $noColumn.ODUsedBytes | Should -BeTrue
        $null -eq $noColumn.ODFileCount | Should -BeTrue
        $noColumn.ODStorageMB | Should -Be 0
        $noRow = (Invoke-OdSeat).Ctx
        $null -eq $noRow.ODUsedBytes | Should -BeTrue
        $null -eq $noRow.ODFileCount | Should -BeTrue -Because 'an account without a usage row has no measured file count'
        $null -eq $noRow.ODStorageMB | Should -BeTrue
        @($noRow.MissingDataSources) | Should -Contain 'OneDriveUsage'
    }

    # Nine cells: each field null, zero or positive, independently of the other.
    It 'bytes <Bytes> and files <Files> are read independently' -ForEach @(
        foreach ($b in @(@{ Cell = ''; Value = $null }, @{ Cell = '0'; Value = [long]0 }, @{ Cell = '7'; Value = [long]7 })) {
            foreach ($f in @(@{ Cell = 'x'; Value = $null }, @{ Cell = '0'; Value = [long]0 }, @{ Cell = '3'; Value = [long]3 })) {
                @{ Bytes = $b.Cell; Files = $f.Cell; WantBytes = $b.Value; WantFiles = $f.Value }
            }
        }
    ) {
        $ctx = (Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes $Bytes -Files $Files)).Ctx
        if ($null -eq $WantBytes) { $null -eq $ctx.ODUsedBytes | Should -BeTrue } else { $ctx.ODUsedBytes | Should -BeOfType ([long]); $ctx.ODUsedBytes | Should -Be $WantBytes }
        if ($null -eq $WantFiles) { $null -eq $ctx.ODFileCount | Should -BeTrue } else { $ctx.ODFileCount | Should -BeOfType ([long]); $ctx.ODFileCount | Should -Be $WantFiles }
    }

    It 'exports an unmeasured file count as a blank cell and a measured zero as 0' {
        $rows = @(
            (Invoke-OdSeat -Upn 'norow@contoso.com').Row
            (Invoke-OdSeat -Upn 'zero@contoso.com' -UsageRow (New-OdUsageRow -Upn 'zero@contoso.com')).Row
            (Invoke-OdSeat -Upn 'files@contoso.com' -UsageRow (New-OdUsageRow -Upn 'files@contoso.com' -Bytes '2048' -Files '3')).Row
        )
        $folder = Join-Path $TestDrive 'export'
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $csv = Export-LicenseOptimizationCsv -Rows $rows -OutputFolder $folder -Timestamp '20261202_000000' 6> $null
        $cells = @{}; foreach ($row in @(Import-Csv -LiteralPath $csv -Encoding UTF8)) { $cells[$row.'User Principal Name'] = $row.'OneDrive File Count' }
        $cells['norow@contoso.com'] | Should -BeExactly ''
        $cells['zero@contoso.com'] | Should -BeExactly '0'
        $cells['files@contoso.com'] | Should -BeExactly '3'
    }
}

Describe 'Finding 26 -- Get-LoaOneDriveStorageState names what the usage row establishes' {
    It 'reads bytes <Bytes> and files <Files> as <State>' -ForEach @(
        @{ Bytes = '0'; Files = '0'; State = 'VerifiedEmpty' }
        @{ Bytes = '1'; Files = '0'; State = 'Occupied' }
        @{ Bytes = '0'; Files = '1'; State = 'Occupied' }
        @{ Bytes = ''; Files = '4'; State = 'Occupied' }
        @{ Bytes = '9'; Files = ''; State = 'Occupied' }
        @{ Bytes = ''; Files = '0'; State = 'SeatUnmeasured' }
        @{ Bytes = '0'; Files = ''; State = 'SeatUnmeasured' }
        @{ Bytes = '-1'; Files = '0'; State = 'SeatUnmeasured' }
        @{ Bytes = ''; Files = ''; State = 'SeatUnmeasured' }
    ) {
        Get-LoaOneDriveStorageState -Ctx (Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes $Bytes -Files $Files)).Ctx | Should -BeExactly $State
    }

    It 'reads a missing row as NoRow' {
        Get-LoaOneDriveStorageState -Ctx (Invoke-OdSeat).Ctx | Should -BeExactly 'NoRow'
    }

    # $null leaves the column out of the row. Only a row without the BYTES column is a feed gap.
    It 'a row with <Label> is <State>' -ForEach @(
        @{ Label = 'no bytes column, files 0'; Bytes = $null; Files = '0'; State = 'FeedGap' }
        @{ Label = 'no bytes column, files blank'; Bytes = $null; Files = ''; State = 'FeedGap' }
        @{ Label = 'neither column'; Bytes = $null; Files = $null; State = 'FeedGap' }
        @{ Label = 'no bytes column, files positive'; Bytes = $null; Files = '2'; State = 'Occupied' }
        @{ Label = 'positive bytes, no file count column'; Bytes = '5'; Files = $null; State = 'Occupied' }
        @{ Label = 'zero bytes, no file count column'; Bytes = '0'; Files = $null; State = 'SeatUnmeasured' }
        @{ Label = 'blank bytes, no file count column'; Bytes = ''; Files = $null; State = 'SeatUnmeasured' }
        @{ Label = 'malformed bytes, no file count column'; Bytes = '1,024'; Files = $null; State = 'SeatUnmeasured' }
        @{ Label = 'negative bytes, no file count column'; Bytes = '-1'; Files = $null; State = 'SeatUnmeasured' }
        @{ Label = 'overflowing bytes, no file count column'; Bytes = '9223372036854775808'; Files = $null; State = 'SeatUnmeasured' }
    ) {
        Get-LoaOneDriveStorageState -Ctx (Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes $Bytes -Files $Files)).Ctx | Should -BeExactly $State
    }

    It 'reads a hand-built row the same way (the seat sweep sets a dictionary)' {
        $ctx = [UserContext]::new()
        Get-LoaOneDriveStorageState -Ctx $ctx | Should -BeExactly 'NoRow'
        $ctx.ODUsage = @{ 'Storage Used (Byte)' = '0'; 'File Count' = '0' }; $ctx.ODUsedBytes = 0; $ctx.ODFileCount = 0
        Get-LoaOneDriveStorageState -Ctx $ctx | Should -BeExactly 'VerifiedEmpty'
        $ctx.ODUsedBytes = 1
        Get-LoaOneDriveStorageState -Ctx $ctx | Should -BeExactly 'Occupied'
        $ctx.ODUsage = @{ 'File Count' = '0' }; $ctx.ODUsedBytes = $null
        Get-LoaOneDriveStorageState -Ctx $ctx | Should -BeExactly 'FeedGap'
    }
}

Describe 'Finding 26 -- Get-LoaOneDriveSupplier names the licence that supplies OneDrive, and its capacity' {
    It 'an Exchange Online plan supplies none' {
        foreach ($sku in 'EXCHANGESTANDARD', 'EXCHANGEENTERPRISE', 'EXCHANGEDESKLESS') {
            $r = Get-LoaOneDriveSupplier -SkuList @($sku) -SkuData $script:odSkuData
            $r.State | Should -BeExactly 'Absent' -Because $sku
            $null -eq $r.SupplierSku | Should -BeTrue
            $null -eq $r.CapacityBytes | Should -BeTrue
        }
    }

    It '<Sku> supplies <Capacity> bytes' -ForEach @(
        @{ Sku = 'STANDARDPACK'; Capacity = [long]1099511627776 }
        @{ Sku = 'SPE_E3'; Capacity = [long]1099511627776 }
        @{ Sku = 'O365_BUSINESS_ESSENTIALS'; Capacity = [long]1099511627776 }
        @{ Sku = 'DESKLESSPACK'; Capacity = [long]2147483648 }
        @{ Sku = 'SPE_F1'; Capacity = [long]2147483648 }
    ) {
        $r = Get-LoaOneDriveSupplier -SkuList @($Sku) -SkuData $script:odSkuData
        $r.State | Should -BeExactly 'Entitled'
        $r.SupplierSku | Should -BeExactly $Sku
        $r.CapacityBytes | Should -BeOfType ([long])
        $r.CapacityBytes | Should -Be $Capacity
    }

    It 'says when a capacity is only a floor: <Sku> -> <Floor>' -ForEach @(
        @{ Sku = 'ENTERPRISEPACK'; Floor = $true }
        @{ Sku = 'ENTERPRISEPREMIUM'; Floor = $true }
        @{ Sku = 'SPE_E3'; Floor = $true }
        @{ Sku = 'SPE_E5'; Floor = $true }
        @{ Sku = 'STANDARDPACK'; Floor = $false }
        @{ Sku = 'O365_BUSINESS_ESSENTIALS'; Floor = $false }
        @{ Sku = 'SPB'; Floor = $false }
        @{ Sku = 'DESKLESSPACK'; Floor = $false }
    ) {
        $r = Get-LoaOneDriveSupplier -SkuList @($Sku) -SkuData $script:odSkuData
        $r.State | Should -BeExactly 'Entitled'
        $r.CapacityIsFloor | Should -BeOfType ([bool])
        $r.CapacityIsFloor | Should -Be $Floor
        (Get-LoaOneDriveSupplier -SkuList @('EXCHANGESTANDARD') -SkuData $script:odSkuData).CapacityIsFloor | Should -BeFalse
    }

    It 'takes the largest of several suppliers and never their sum' {
        $r = Get-LoaOneDriveSupplier -SkuList @('DESKLESSPACK', 'SPE_F1') -SkuData $script:odSkuData
        $r.State | Should -BeExactly 'Entitled'
        $r.CapacityBytes | Should -Be $script:odTwoGb
        $r = Get-LoaOneDriveSupplier -SkuList @('DESKLESSPACK', 'STANDARDPACK', 'EXCHANGESTANDARD') -SkuData $script:odSkuData
        $r.SupplierSku | Should -BeExactly 'STANDARDPACK'
        $r.CapacityBytes | Should -Be $script:odOneTb
    }

    It 'a licence whose own SharePoint plan is switched off supplies none' {
        $r = Get-LoaOneDriveSupplier -SkuList @('DESKLESSPACK', 'EXCHANGESTANDARD') -SkuData $script:odSkuData -LicenseOffTokens @{ DESKLESSPACK = @('SHAREPOINTDESKLESS') }
        $r.State | Should -BeExactly 'Absent'
        $r = Get-LoaOneDriveSupplier -SkuList @('DESKLESSPACK', 'EXCHANGESTANDARD') -SkuData $script:odSkuData -DisabledPlans @('SHAREPOINTDESKLESS')
        $r.State | Should -BeExactly 'Absent'
        # Off on another licence only: this one still supplies.
        $r = Get-LoaOneDriveSupplier -SkuList @('DESKLESSPACK') -SkuData $script:odSkuData -LicenseOffTokens @{ SPE_F1 = @('SHAREPOINTDESKLESS') }
        $r.State | Should -BeExactly 'Entitled'
        # Microsoft 365 E3's row lists two SharePoint tokens for its one SharePoint (Plan 2) plan: both off supplies none.
        $r = Get-LoaOneDriveSupplier -SkuList @('SPE_E3') -SkuData $script:odSkuData -LicenseOffTokens @{ SPE_E3 = @('SHAREPOINTSTANDARD', 'SHAREPOINTENTERPRISE') }
        $r.State | Should -BeExactly 'Absent'
    }

    It 'the Plan 2 plan switched off takes the Plan 1 coverage it carries with it' {
        @($script:odSkuData.SuiteIncludes['SPE_E3'] | Where-Object { $_ -like 'SHAREPOINT*' }) | Should -Be @('SHAREPOINTSTANDARD', 'SHAREPOINTENTERPRISE')
        (Get-LoaOneDriveSupplier -SkuList @('SPE_E3') -SkuData $script:odSkuData -DisabledPlans @('SHAREPOINTENTERPRISE')).State | Should -BeExactly 'Absent'
        (Get-LoaOneDriveSupplier -SkuList @('SPE_E3') -SkuData $script:odSkuData -LicenseOffTokens @{ SPE_E3 = @('SHAREPOINTENTERPRISE') }).State | Should -BeExactly 'Absent'
        # The carried token alone named off leaves the carrying plan live (control).
        $r = Get-LoaOneDriveSupplier -SkuList @('SPE_E3') -SkuData $script:odSkuData -DisabledPlans @('SHAREPOINTSTANDARD')
        $r.State | Should -BeExactly 'Entitled'
        $r.CapacityBytes | Should -Be $script:odOneTb
    }

    It 'a licence the catalogue cannot place is Unknown, never Entitled' {
        $r = Get-LoaOneDriveSupplier -SkuList @('CONTOSO_UNLISTED_SKU', 'EXCHANGESTANDARD') -SkuData $script:odSkuData
        $r.State | Should -BeExactly 'Unknown'
        $null -eq $r.CapacityBytes | Should -BeTrue
        # A known supplier beside it still answers.
        (Get-LoaOneDriveSupplier -SkuList @('CONTOSO_UNLISTED_SKU', 'DESKLESSPACK') -SkuData $script:odSkuData).State | Should -BeExactly 'Entitled'
    }

    It 'a supplier whose capacity the catalogue does not state is Entitled with no capacity' {
        $cat = @{ SuiteIncludes = @{ CONTOSO_SUITE = @('EXCHANGESTANDARD', 'SHAREPOINTSTANDARD') }; PlanCapabilities = @{ CONTOSO_SUITE = @{ OneDriveStorage = '5TB' } }; PlanCapabilityAliases = @{} }
        $r = Get-LoaOneDriveSupplier -SkuList @('CONTOSO_SUITE') -SkuData $cat
        $r.State | Should -BeExactly 'Entitled'
        $null -eq $r.CapacityBytes | Should -BeTrue
    }

    It 'reads a rowless spelling through its canonical profile' {
        $r = Get-LoaOneDriveSupplier -SkuList @('M365_BUSINESS_BASIC') -SkuData $script:odSkuData
        $r.State | Should -BeExactly 'Entitled'
        $r.CapacityBytes | Should -Be $script:odOneTb
    }

    It 'never throws: no list is Absent, no catalogue is Unknown' {
        (Get-LoaOneDriveSupplier -SkuList @() -SkuData $script:odSkuData).State | Should -BeExactly 'Absent'
        (Get-LoaOneDriveSupplier -SkuList $null -SkuData $script:odSkuData).State | Should -BeExactly 'Absent'
        (Get-LoaOneDriveSupplier -SkuList @('STANDARDPACK') -SkuData $null).State | Should -BeExactly 'Unknown'
        (Get-LoaOneDriveSupplier -SkuList @('STANDARDPACK') -SkuData @{}).State | Should -BeExactly 'Unknown'
    }
}

Describe 'Finding 26 -- 256 books the Exchange-only move only when the stored OneDrive data is safe' {
    It 'the plan figure is 62.40 at the loaded prices' {
        # A decimal literal: PowerShell 7.7 fails a decimal compared with a double literal that 7.6 passes ("Expected 62.40, but got 62.40").
        $script:odBooked | Should -BeOfType ([decimal])
        $script:odBooked | Should -Be 62.40d
    }

    It 'a verified empty drive keeps the booking, with the card master writes' {
        $seat = Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes '0' -Files '0')
        Assert-OdBooked -Seat $seat
        $seat.Card[0].Text | Should -BeExactly "Holds Office 365 E1 ($([char]0x20AC)8.70/mo) but shows activity in email only (20 emails in the reporting period) -- zero Teams, desktop apps, SharePoint, or OneDrive. Exchange Online (Plan 1) ($([char]0x20AC)3.50/mo) may be worth considering. Potential annual savings: $([char]0x20AC)62.40"
    }

    It 'the plan fixture: 20 emails, no file actions, 50 GB stored books nothing' {
        $seat = Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes $script:odGb50 -Files '1204')
        $seat.Ctx.EmailTotal | Should -Be 20
        $seat.Ctx.ODTotal | Should -Be 0
        Assert-OdWithheld -Seat $seat
        $seat.Card[0].Text | Should -Match '53,687,091,200 bytes'
        $seat.Card[0].Text | Should -Match 'in 1204 files'
    }

    It 'withholds on <Label>' -ForEach @(
        @{ Label = 'one stored byte'; Bytes = '1'; Files = '0' }
        @{ Label = 'one file at zero bytes'; Bytes = '0'; Files = '1' }
        @{ Label = 'files beside unread bytes'; Bytes = ''; Files = '5' }
        @{ Label = 'bytes beside an unread file count'; Bytes = '4096'; Files = '' }
        @{ Label = 'a matched row with blank bytes'; Bytes = ''; Files = '0' }
        @{ Label = 'a matched row with malformed bytes'; Bytes = '1,024'; Files = '0' }
        @{ Label = 'a matched row with negative bytes'; Bytes = '-1'; Files = '0' }
        @{ Label = 'a matched row with overflowing bytes'; Bytes = '9223372036854775808'; Files = '0' }
        @{ Label = 'zero bytes beside an unread file count'; Bytes = '0'; Files = '' }
    ) {
        Assert-OdWithheld -Seat (Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes $Bytes -Files $Files))
    }

    It 'says "stored data" and never "files" when only the bytes are known' {
        $text = (Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes '4096' -Files '')).Card[0].Text
        $text | Should -Match '4,096 bytes of stored data'
        $text | Should -Not -Match '\bfiles?\b'
    }

    It 'a missing usage row keeps the booking and discloses the gap' {
        $seat = Invoke-OdSeat
        Assert-OdBooked -Seat $seat
        $seat.Card[0].Text | Should -Match ([regex]::Escape(" $script:odDisclosure "))
        ([regex]::Matches($seat.Card[0].Text, [regex]::Escape($script:odDisclosure))).Count | Should -Be 1
    }

    It 'a usage row without the bytes column keeps the booking and discloses the gap (files <Files>)' -ForEach @(
        @{ Files = '0' }
        @{ Files = $null }
    ) {
        $seat = Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes $null -Files $Files)
        Assert-OdBooked -Seat $seat
        $seat.Card[0].Text | Should -Match ([regex]::Escape($script:odDisclosure))
    }

    It 'a row without the file count column withholds on <Label>' -ForEach @(
        @{ Label = 'zero bytes'; Bytes = '0'; Words = 'The OneDrive file count could not be read for this account' }
        @{ Label = 'blank bytes'; Bytes = ''; Words = 'OneDrive storage could not be read for this account' }
        @{ Label = 'malformed bytes'; Bytes = '1,024'; Words = 'OneDrive storage could not be read for this account' }
        @{ Label = 'negative bytes'; Bytes = '-1'; Words = 'OneDrive storage could not be read for this account' }
        @{ Label = 'overflowing bytes'; Bytes = '9223372036854775808'; Words = 'OneDrive storage could not be read for this account' }
    ) {
        $seat = Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes $Bytes -Files $null)
        Assert-OdWithheld -Seat $seat
        $seat.Card[0].Text | Should -Match ([regex]::Escape($Words))
    }

    It 'words what was not read: the file count beside zero bytes, the storage beside unread bytes' {
        $filesUnread = (Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes '0' -Files '')).Card[0].Text
        $filesUnread | Should -Match 'The OneDrive file count could not be read for this account'
        $filesUnread | Should -Not -Match 'OneDrive storage could not be read'
        (Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes '' -Files '0')).Card[0].Text | Should -Match 'OneDrive storage could not be read for this account'
    }

    It 'says "1 byte" and "2 bytes"' {
        (Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes '1' -Files '0')).Card[0].Text | Should -Match 'holds 1 byte of stored data\.'
        (Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes '2' -Files '0')).Card[0].Text | Should -Match 'holds 2 bytes of stored data\.'
    }

    It 'a suite the account holds twice is not its own remaining supplier' {
        Assert-OdWithheld -Seat (Invoke-OdSeat -Skus 'STANDARDPACK;STANDARDPACK' -UsageRow (New-OdUsageRow -Bytes '1000' -Files '2'))
    }

    It 'a verified empty drive carries no disclosure' {
        (Invoke-OdSeat -UsageRow (New-OdUsageRow)).Card[0].Text | Should -Not -Match 'could not be verified'
    }

    It 'one OneDrive action still vetoes the route, whatever is stored' {
        (Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes '0' -Files '0') -FilesViewed 1).Card.Count | Should -Be 0
        (Invoke-OdSeat -FilesViewed 1).Card.Count | Should -Be 0
    }
}

Describe 'Finding 26 -- a licence that stays can hold the data' {
    # Office 365 E1 beside Office 365 F3 (2 GB of OneDrive). Nothing claims the F3, so it survives the move.
    It 'a remaining supplier with room keeps the booking once, and the card names it' {
        $seat = Invoke-OdSeat -Skus 'STANDARDPACK;DESKLESSPACK' -UsageRow (New-OdUsageRow -Bytes '1000' -Files '2')
        Assert-OdBooked -Seat $seat
        $seat.Card[0].Text | Should -Match 'Office 365 F3\) keeps OneDrive'
        $seat.Card[0].Text | Should -Not -Match 'could not be verified'
    }

    It 'stored bytes equal to the remaining capacity fit, and one byte more does not' {
        Assert-OdBooked -Seat (Invoke-OdSeat -Skus 'STANDARDPACK;DESKLESSPACK' -UsageRow (New-OdUsageRow -Bytes "$script:odTwoGb" -Files '2'))
        Assert-OdWithheld -Seat (Invoke-OdSeat -Skus 'STANDARDPACK;DESKLESSPACK' -UsageRow (New-OdUsageRow -Bytes "$($script:odTwoGb + 1)" -Files '2'))
    }

    # Beside Microsoft 365 F3, 070 books the Office 365 F3 for removal as a duplicate (44.16), so it is no licence that stays.
    It 'a supplier an earlier card books for removal holds nothing' {
        $seat = Invoke-OdSeat -Skus 'STANDARDPACK;DESKLESSPACK;SPE_F1' -UsageRow (New-OdUsageRow -Bytes '1000' -Files '2') -LicenseOff @{ SPE_F1 = @('SHAREPOINTDESKLESS') }
        $duplicate = @($seat.Recs | Where-Object { $_.Tag -eq 'DUPLICATE' -and $_.Savings -gt 0 })
        $duplicate.Count | Should -Be 1
        @($duplicate[0].Metadata.FlaggedSkus) | Should -Contain 'DESKLESSPACK'
        Assert-OdWithheld -Seat $seat -RowSavings $duplicate[0].Savings
    }

    It 'beside that claim, the Microsoft 365 F3 that stays holds the data (control)' {
        $seat = Invoke-OdSeat -Skus 'STANDARDPACK;DESKLESSPACK;SPE_F1' -UsageRow (New-OdUsageRow -Bytes '1000' -Files '2')
        $duplicate = @($seat.Recs | Where-Object { $_.Tag -eq 'DUPLICATE' -and $_.Savings -gt 0 })
        $duplicate.Count | Should -Be 1
        Assert-OdBooked -Seat $seat -Beside $duplicate[0].Savings
        $seat.Card[0].Text | Should -Match 'Microsoft 365 F3\) keeps OneDrive'
    }

    # Office 365 F3 and Microsoft 365 F1 (2 GB each): no earlier card books either for removal, so BOTH stay. 3 GiB lies between one allowance and their sum.
    It 'two remaining 2 GB suppliers do not add up to hold 3 GB' {
        $seat = Invoke-OdSeat -Skus 'STANDARDPACK;DESKLESSPACK;M365_F1' -UsageRow (New-OdUsageRow -Bytes '3221225472' -Files '2')
        @($seat.Recs | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0 -Because 'no card claims a licence, so both suppliers are in the pool'
        @($seat.Recs | ForEach-Object { @($_.Metadata.FlaggedSkus) } | Where-Object { $_ -in 'DESKLESSPACK', 'M365_F1' }).Count | Should -Be 0 -Because 'no card names either supplier'
        foreach ($sku in 'DESKLESSPACK', 'M365_F1') { (Get-LoaOneDriveSupplier -SkuList @($sku) -SkuData $script:odSkuData).CapacityBytes | Should -Be $script:odTwoGb }
        Assert-OdWithheld -Seat $seat
        # Control: the same stack holds what one allowance holds.
        Assert-OdBooked -Seat (Invoke-OdSeat -Skus 'STANDARDPACK;DESKLESSPACK;M365_F1' -UsageRow (New-OdUsageRow -Bytes "$script:odTwoGb" -Files '2'))
    }

    It 'a remaining supplier with its SharePoint plan switched off holds nothing' {
        Assert-OdWithheld -Seat (Invoke-OdSeat -Skus 'STANDARDPACK;DESKLESSPACK' -UsageRow (New-OdUsageRow -Bytes '1000' -Files '2') -LicenseOff @{ DESKLESSPACK = @('SHAREPOINTDESKLESS') })
    }

    It 'files beside unread bytes cannot be shown to fit a remaining supplier' {
        Assert-OdWithheld -Seat (Invoke-OdSeat -Skus 'STANDARDPACK;DESKLESSPACK' -UsageRow (New-OdUsageRow -Bytes '' -Files '2'))
    }

    It 'an unmeasured drive needs a remaining supplier as large as the suite being removed' {
        Assert-OdWithheld -Seat (Invoke-OdSeat -Skus 'STANDARDPACK;DESKLESSPACK' -UsageRow (New-OdUsageRow -Bytes '' -Files '0'))
    }

    # Beside a second 1 TB suite, 070 books the Office 365 E1 itself for removal in the full run, so this arm is driven with 256 alone.
    It 'an unmeasured drive beside a remaining supplier of the SAME capacity books, and says storage was not read' {
        $seat = Invoke-OdSeat -Only256 -Skus 'STANDARDPACK;O365_BUSINESS_ESSENTIALS' -UsageRow (New-OdUsageRow -Bytes '' -Files '0')
        (Get-LoaOneDriveSupplier -SkuList @('STANDARDPACK') -SkuData $script:odSkuData).CapacityBytes | Should -Be (Get-LoaOneDriveSupplier -SkuList @('O365_BUSINESS_ESSENTIALS') -SkuData $script:odSkuData).CapacityBytes
        Assert-OdBooked -Seat $seat
        $text = $seat.Card[0].Text
        $text | Should -Match ([regex]::Escape(" $script:odDisclosure Another license that stays on this account (Microsoft 365 Business Basic) includes at least as much OneDrive storage as the one removed. "))
        $text | Should -Not -Match 'the data stored there|holds \d'
    }

    It 'the same seat in the full run is withheld: 070 books the Office 365 E1 for removal, so the second suite is the one priced' {
        $seat = Invoke-OdSeat -Skus 'STANDARDPACK;O365_BUSINESS_ESSENTIALS' -UsageRow (New-OdUsageRow -Bytes '' -Files '0')
        $duplicate = @($seat.Recs | Where-Object { $_.Tag -eq 'DUPLICATE' -and $_.Savings -gt 0 })
        $duplicate.Count | Should -Be 1
        @($duplicate[0].Metadata.FlaggedSkus) | Should -Be @('STANDARDPACK') -Because '070 books the Office 365 E1, so it is no licence that stays'
        $seat.Card.Count | Should -Be 1
        $seat.Card[0].Text | Should -Match '^Holds Microsoft 365 Business Basic'
        $seat.Card[0].Savings | Should -Be 0
        $seat.Card[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $seat.Card[0].Text | Should -Not -Match 'includes at least as much OneDrive storage'
    }

    # The removed suite's capacity must be exact. Scenario 256 prices the first suite of the stack; no suite it prices is a 2 GB one, so that source row cannot be reached.
    # 256 alone, for the reason above. '1TB+' = "1 TB or more": a floor, safe for the licence that stays, never for the one removed.
    It 'an unmeasured drive: removing <Source> (<SourceLabel>) beside <Keeper> (<KeeperLabel>) -> booked <Booked>' -ForEach @(
        @{ Source = 'STANDARDPACK'; SourceLabel = '1TB'; Keeper = 'DESKLESSPACK'; KeeperLabel = '2GB'; Holds = 'Office 365 E1'; Booked = $false }
        @{ Source = 'STANDARDPACK'; SourceLabel = '1TB'; Keeper = 'O365_BUSINESS_ESSENTIALS'; KeeperLabel = '1TB'; Holds = 'Office 365 E1'; Booked = $true }
        @{ Source = 'STANDARDPACK'; SourceLabel = '1TB'; Keeper = 'ENTERPRISEPACK'; KeeperLabel = '1TB+'; Holds = 'Office 365 E1'; Booked = $true }
        @{ Source = 'O365_BUSINESS_ESSENTIALS'; SourceLabel = '1TB'; Keeper = 'DESKLESSPACK'; KeeperLabel = '2GB'; Holds = 'Microsoft 365 Business Basic'; Booked = $false }
        @{ Source = 'O365_BUSINESS_ESSENTIALS'; SourceLabel = '1TB'; Keeper = 'STANDARDPACK'; KeeperLabel = '1TB'; Holds = 'Microsoft 365 Business Basic'; Booked = $true }
        @{ Source = 'ENTERPRISEPACK'; SourceLabel = '1TB+'; Keeper = 'DESKLESSPACK'; KeeperLabel = '2GB'; Holds = 'Office 365 E3'; Booked = $false }
        @{ Source = 'ENTERPRISEPACK'; SourceLabel = '1TB+'; Keeper = 'STANDARDPACK'; KeeperLabel = '1TB'; Holds = 'Office 365 E3'; Booked = $false }
        @{ Source = 'ENTERPRISEPACK'; SourceLabel = '1TB+'; Keeper = 'SPE_E3'; KeeperLabel = '1TB+'; Holds = 'Office 365 E3'; Booked = $false }
    ) {
        $script:odSkuData.PlanCapabilities[$Source].OneDriveStorage | Should -BeExactly $SourceLabel
        $script:odSkuData.PlanCapabilities[$Keeper].OneDriveStorage | Should -BeExactly $KeeperLabel
        $seat = Invoke-OdSeat -Only256 -Skus "$Source;$Keeper" -UsageRow (New-OdUsageRow -Bytes '' -Files '0')
        $seat.Card.Count | Should -Be 1
        $card = $seat.Card[0]
        $card.Text | Should -Match ("^Holds " + [regex]::Escape($Holds) + " ")
        $card.Savings | Should -BeOfType ([decimal])
        if ($Booked) {
            $card.Savings | Should -BeGreaterThan 0
            $card.Metadata['RemediationIneligible'] | Should -Not -BeTrue
            $card.Text | Should -Match 'includes at least as much OneDrive storage as the one removed\.'
            $card.Text | Should -Match ([regex]::Escape($script:odDisclosure))
        } else {
            $card.Savings | Should -Be 0
            $card.Confidence | Should -BeExactly 'Review'
            $card.Metadata['RemediationIneligible'] | Should -BeTrue
            $card.Text | Should -Match 'OneDrive storage could not be read for this account'
            $card.Text | Should -Not -Match 'includes at least as much OneDrive storage'
        }
    }

    # The clause that explains the booking rides the booked card only (Business Premium, 1 TB, beside Office 365 E1, 1 TB; 256 alone).
    It 'the keeper clause is on the booked card, and not on a card the Intune leg leaves without a figure' {
        $row = { New-OdUsageRow -Bytes '' -Files '0' }
        $booked = Invoke-OdSeat -Only256 -Skus 'SPB;STANDARDPACK' -UsageRow (& $row)
        $booked.Card[0].Text | Should -Match '^Holds Microsoft 365 Business Premium'
        $booked.Card[0].Savings | Should -BeGreaterThan 0
        $booked.Card[0].Text | Should -Match 'Another license that stays on this account \(Office 365 E1\) includes at least as much OneDrive storage as the one removed\.'

        # App-protection evidence that could not be read: the confident arm is written and its figure withheld.
        $ci = [StringComparer]::OrdinalIgnoreCase
        $unknown = @{
            Family = 'IntuneAppProtection'; Loaded = $true; Complete = $false; FailureReason = 'MissingScope'; UnreadSources = [string[]]@('managedAppPolicies')
            PolicyCount = 0; TypeCounts = @{}; UnsupportedTypes = [string[]]@(); ScopeComplete = $false
            AllUsersPolicyExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
            CoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci); PossiblyCoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
            UnresolvedUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
            UnresolvedAllExcept = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new(); RegistrationsRead = $true
        }
        $withheld = Invoke-OdSeat -Only256 -Skus 'SPB;STANDARDPACK' -UsageRow (& $row) -TenantExtra @{ IntuneAppProtection = $unknown }
        $withheld.Card.Count | Should -Be 1
        $withheld.Card[0].Savings | Should -Be 0
        $withheld.Card[0].Text | Should -Match 'zero Teams, desktop apps, SharePoint, or OneDrive' -Because 'this is the confident arm, its figure withheld'
        $withheld.Card[0].Text | Should -Not -Match 'includes at least as much OneDrive storage'
        $withheld.Card[0].Text | Should -Match ([regex]::Escape($script:odDisclosure))
    }

    It 'the keeper clause is not on the review arm (the activations report was not loaded)' {
        $tokens = @('SignInData', 'ActivityData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
        $seat = Invoke-OdSeat -Only256 -Skus 'STANDARDPACK;O365_BUSINESS_ESSENTIALS' -UsageRow (New-OdUsageRow -Bytes '' -Files '0') -TenantExtra @{ AvailableData = $tokens }
        $seat.Card.Count | Should -Be 1
        $seat.Card[0].Savings | Should -Be 0
        $seat.Card[0].Text | Should -Match 'may be worth reviewing'
        $seat.Card[0].Text | Should -Not -Match 'includes at least as much OneDrive storage|could not be verified'
    }

    It 'a remaining licence the catalogue cannot place holds nothing' {
        Assert-OdWithheld -Seat (Invoke-OdSeat -Skus 'STANDARDPACK;CONTOSO_UNLISTED_SKU' -UsageRow (New-OdUsageRow -Bytes '1000' -Files '2'))
    }
}

Describe 'Finding 26 -- the withheld card alone enters no remediation package' {
    BeforeAll {
        $script:odAlone = Invoke-OdSeat -Upn 'alone@contoso.com' -UsageRow (New-OdUsageRow -Upn 'alone@contoso.com' -Bytes $script:odGb50 -Files '9')
        $script:odMapped = Invoke-OdSeat -Upn 'mapped@contoso.com' -UsageRow (New-OdUsageRow -Upn 'mapped@contoso.com' -Bytes $script:odGb50 -Files '9') -ExtraRecs @(New-OdRec -Tag 'INACTIVE_ADDON' -Savings 100)
        $script:odUnmapped = Invoke-OdSeat -Upn 'unmapped@contoso.com' -UsageRow (New-OdUsageRow -Upn 'unmapped@contoso.com' -Bytes $script:odGb50 -Files '9') -ExtraRecs @(New-OdRec -Tag 'SYNTH_UNMAPPED' -Savings 50)
        $script:odControl = Invoke-OdSeat -Upn 'empty@contoso.com' -UsageRow (New-OdUsageRow -Upn 'empty@contoso.com')
        $script:odRows = @($script:odControl.Row, $script:odAlone.Row, $script:odMapped.Row, $script:odUnmapped.Row)
    }

    It 'the withheld seats carry only the zero Exchange-only card from the scenarios' {
        foreach ($seat in $script:odAlone, $script:odMapped, $script:odUnmapped) {
            @($seat.Recs | Where-Object { $_.Tag -eq $script:odTag }).Count | Should -Be 1
            @($seat.Recs | Where-Object { $_.Category -ne 'Synthetic' -and $_.Savings -gt 0 }).Count | Should -Be 0
        }
        @($script:odAlone.Recs | Where-Object { $_.Savings -gt 0 -or $_.ComplianceCost -gt 0 }).Count | Should -Be 0
    }

    It 'the exported row marks the tag ineligible, and the control row does not' {
        $r = Get-OdMemberships -Rows $script:odRows -Upn 'alone@contoso.com'
        $cells = @{}; foreach ($row in $r.Imported) { $cells[$row.'User Principal Name'] = $row }
        $cells['alone@contoso.com'].'Remediation Ineligible Tags' | Should -BeExactly $script:odTag
        $cells['alone@contoso.com'].'Estimated Annual Savings (EUR)' | Should -BeExactly '0'
        $cells['empty@contoso.com'].'Remediation Ineligible Tags' | Should -BeExactly ''
        $cells['empty@contoso.com'].'Estimated Annual Savings (EUR)' | Should -BeExactly '62.40'
    }

    It 'the card alone joins no package; the control joins the Exchange-only package' {
        (Get-OdMemberships -Rows $script:odRows -Upn 'alone@contoso.com').Actions | Should -BeNullOrEmpty
        (Get-OdMemberships -Rows $script:odRows -Upn 'empty@contoso.com').Actions | Should -Be @($script:odExoAction)
    }

    It 'beside a mapped earner the seat joins that earner''s package only, with its euros' {
        $r = Get-OdMemberships -Rows $script:odRows -Upn 'mapped@contoso.com'
        $r.Actions | Should -Be @($script:odActions.Actions['INACTIVE_ADDON'].Action)
        Assert-OdRowSavings -Seat $script:odMapped -Expected 100
    }

    It 'beside an unmapped earner the seat joins no package and its euros stay unplanned' {
        $r = Get-OdMemberships -Rows $script:odRows -Upn 'unmapped@contoso.com'
        $r.Actions | Should -BeNullOrEmpty
        @($r.Unplanned | Where-Object { $_.Tag -eq 'SYNTH_UNMAPPED' }).Count | Should -Be 1
        Assert-OdRowSavings -Seat $script:odUnmapped -Expected 50
    }
}

Describe 'Finding 26 -- 155 and 170 read an unmeasured file count as no count' {
    # 170: a licensed account at 960 GB of OneDrive. 155: an unlicensed account with 5 MB left behind.
    It '170 names the files only for a positive count (file cell <Files>)' -ForEach @(
        @{ Files = ''; Want = $null }
        @{ Files = '0'; Want = $null }
        @{ Files = '3'; Want = '3 files stored' }
    ) {
        $seat = Invoke-OdSeat -UsageRow (New-OdUsageRow -Bytes '1030792151040' -Files $Files)
        $card = @($seat.Recs | Where-Object { $_.Tag -eq 'ONEDRIVE_STORAGE' })
        $card.Count | Should -Be 1
        if ($Want) { $card[0].Text | Should -Match ([regex]::Escape($Want)) } else { $card[0].Text | Should -Not -Match 'files? stored' }
    }

    It '155 names the files only for a positive count (file cell <Files>)' -ForEach @(
        @{ Files = ''; Want = $null }
        @{ Files = '0'; Want = $null }
        @{ Files = '3'; Want = '(3 files)' }
    ) {
        $seat = Invoke-OdSeat -Skus '' -UsageRow (New-OdUsageRow -Bytes '5242880' -Files $Files)
        $seat.Ctx.IsLicensed | Should -BeFalse
        $card = @($seat.Recs | Where-Object { $_.Tag -in 'UNLICENSED_DATA', 'UNLICENSED_OD_DATA' })
        $card.Count | Should -BeGreaterThan 0
        $text = @($card | ForEach-Object { $_.Text }) -join ' '
        $text | Should -Match '5 MB'
        if ($Want) { $text | Should -Match ([regex]::Escape($Want)) } else { $text | Should -Not -Match '\(\d* ?files?\)' }
    }
}
