# BackgroundSyncSharePointUse.Tests.ps1 -- audit finding 30: SharePoint page visits or shares stop the background-sync reclaim.
#
# Before: 050-NoActivity's passive-sync test read SharePoint files viewed or edited only. A Microsoft 365 E3 seat with 3
# OneDrive syncs, 75 SharePoint page visits and 8 shares was booked at EUR 476.04 a year, Tier 1, as an abandoned device.
# Now: the test reads SPTotal (files, internal and external shares, page visits). Where that total is 0 the card says how far
# the 0 can be trusted: a missing row or column keeps the booking and says so, a cell that cannot be read withholds it.
#
# Register item 50 (owner, 2026-12-31): the two cards that book nothing (a recent sign-in; app usage unmeasured) take no
# remediation package either. The only packaged action under their tag reclaims the license.
#
# Driven from report rows through Build-ReportLookups and Build-UserContext into the ordered scenario set, the CSV row and the
# remediation plan. Synthetic data only.
using module ..\modules\Classes.psm1

BeforeAll {
    $script:bsRoot = Split-Path -Parent $PSScriptRoot
    Import-Module "$script:bsRoot\modules\Helpers.psm1" -Force
    Import-Module "$script:bsRoot\modules\GraphCollection.psm1" -Force
    Import-Module "$script:bsRoot\modules\UserContext.psm1" -Force
    Import-Module "$script:bsRoot\modules\ScenarioEngine.psm1" -Force
    Import-Module "$script:bsRoot\modules\OutputWriter.psm1" -Force
    Import-Module "$script:bsRoot\modules\RemediationEngine.psm1" -Force
    Import-Module "$script:bsRoot\modules\AssessmentText.psm1" -Force -DisableNameChecking

    $script:bsSkuData = Initialize-SkuData -ScriptRoot $script:bsRoot -WarningAction SilentlyContinue 6> $null
    $script:bsScenarios = @(Import-Scenarios -Path (Join-Path $script:bsRoot 'scenarios'))
    $script:bsActions = Import-RemediationActions -Path (Join-Path $script:bsRoot 'remediation\RemediationActions.json')
    $script:bsConfig = Get-EngagementConfig -ScriptRoot $script:bsRoot
    $script:bsReclaimAction = $script:bsActions.Actions['BACKGROUND_SYNC'].Action
    $script:bsNoActAction = $script:bsActions.Actions['NO_ACTIVITY'].Action
    $script:bsUpn = 'user@contoso.com'
    $script:bsOther = 'other@contoso.com'
    # Microsoft 365 E3 at the loaded price: the figure the plan names (39.67 a month).
    $script:bsAnnual = [math]::Round((Get-SkuMonthlyPrice 'SPE_E3') * 12, 2)

    $script:bsNoRow = 'SharePoint use could not be verified: the SharePoint activity report holds no row for this account.'
    $script:bsNoColumn = 'SharePoint use could not be verified: the SharePoint activity report lacks an activity count column.'
    $script:bsUnread = 'SharePoint use could not be verified: an activity count in the SharePoint report row for this account could not be read.'
    $script:bsMeasuredText = 'User shows 0 interactive M365 activity (no emails, chats, or files viewed/shared), but OneDrive synced 3 files in the background. This usually indicates an abandoned, powered-on device. Review device status and whether the account is actively used before considering license removal.'

    # A sharePointActivity report row. $null for a count leaves the COLUMN out; '' is a blank cell.
    function script:New-BsSpRow {
        param($Viewed = '0', $Internal = '0', $External = '0', $Pages = '0', [string]$Upn = $script:bsUpn)
        $row = [ordered]@{ 'User Principal Name' = $Upn; 'Is Deleted' = 'False' }
        if ($null -ne $Viewed) { $row['Viewed Or Edited File Count'] = $Viewed }
        if ($null -ne $Internal) { $row['Shared Internally File Count'] = $Internal }
        if ($null -ne $External) { $row['Shared Externally File Count'] = $External }
        if ($null -ne $Pages) { $row['Visited Page Count'] = $Pages }
        [PSCustomObject]$row
    }

    function script:New-BsRec {
        param([string]$Tag, [decimal]$Savings, [int]$Priority = 90)
        $rec = [Recommendation]::new()
        $rec.Tag = $Tag; $rec.Category = 'Synthetic'; $rec.Text = "$Tag synthetic card."; $rec.Savings = $Savings; $rec.Tier = 2; $rec.Priority = $Priority; $rec.Confidence = 'Review'
        $rec
    }

    # The orchestrator's per-user path for one Microsoft 365 E3 seat whose OneDrive client synced 3 files, with no other
    # activity and a last sign-in 40 days ago against a 90-day inactivity threshold: report rows -> lookups -> context ->
    # every scenario -> CSV row -> the re-imported CSV -> the remediation plan.
    function script:Invoke-BsSeat {
        param(
            [object[]]$SharePointRows = @(), [int]$SignInDaysAgo = 40, [string[]]$WithoutToken = @(),
            [switch]$LitigationHold, [object[]]$ExtraRecs = @(), [Nullable[int]]$ContextSum = $null, [switch]$ShortSummary, [switch]$Dlp
        )
        $upn = $script:bsUpn
        $reports = @{
            activeUserDetail   = @([PSCustomObject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' })
            emailActivity      = @([PSCustomObject]@{ 'User Principal Name' = $upn; 'Send Count' = '0'; 'Receive Count' = '0'; 'Read Count' = '0' })
            teamsActivity      = @([PSCustomObject]@{ 'User Principal Name' = $upn; 'Team Chat Message Count' = '0'; 'Private Chat Message Count' = '0'; 'Call Count' = '0'; 'Meeting Count' = '0' })
            oneDriveActivity   = @([PSCustomObject]@{ 'User Principal Name' = $upn; 'Viewed Or Edited File Count' = '0'; 'Synced File Count' = '3'; 'Shared Internally File Count' = '0'; 'Shared Externally File Count' = '0' })
            sharePointActivity = @($SharePointRows | Where-Object { $null -ne $_ })
            mailboxUsage       = @([PSCustomObject]@{ 'User Principal Name' = $upn; 'Storage Used (Byte)' = '104857600'; 'Item Count' = '100' })
            oneDriveUsage      = @([PSCustomObject]@{ 'Owner Principal Name' = $upn; 'Is Deleted' = 'False'; 'Storage Used (Byte)' = '1048576'; 'File Count' = '3' })
        }
        $lookups = Build-ReportLookups -Reports $reports 6> $null
        $lookups.Activations = @{}
        $inv = @{
            LkpUserObj = @{ $upn = [PSCustomObject]@{ DisplayName = 'Test User'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = '2022-01-10T00:00:00Z' } }
            UserLicenseMap = @{ $upn = 'SPE_E3' }; UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = @{}
            LkpSignIn = @{ $upn = @{ lastSignInDateTime = [datetime]::UtcNow.AddDays(-$SignInDaysAgo).ToString('o'); lastNonInteractiveSignInDateTime = $null } }; SignInDataLoaded = $true
            LkpMailboxType = @{ $upn = 'UserMailbox' }; LkpLitigationHold = $(if ($LitigationHold) { @{ $upn = $true } } else { @{} }); LkpArchiveStatus = @{ $upn = 'None' }
            LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inv `
            -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
            -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} } `
            -SkuData $script:bsSkuData -Thresholds @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        if ($null -ne $ContextSum) { $ctx.SPTotal = $ContextSum }
        $available = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData' | Where-Object { $_ -notin $WithoutToken })
        $tenant = @{
            SkuData = $script:bsSkuData; AvailableData = [string[]]$available; ReportPeriod = 'D90'; InactiveSignInDays = 90
            MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0; TenantFamily = 'Enterprise'
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = @{}; CaDataLoaded = $true; ExoConnected = $true; ExoDataPopulated = $true
            Lookups = @{ Activations = @{} }
        }
        if ($ShortSummary) { $tenant.IncludeAssessmentText = $true }
        if ($Dlp) { $tenant.ComplianceData.DlpPoliciesLoaded = $false; $tenant.ComplianceData.DlpReadState = 'Failed' }   # policies unread: the right stays an open question
        $recs = @(Invoke-Scenarios -Scenarios $script:bsScenarios -Context $ctx -TenantContext $tenant) + @($ExtraRecs)
        $row = Build-UserRow -Context $ctx -Recommendations ([Recommendation[]]$recs) -PrimaryCategory (Get-PrimaryCategory -Results ([Recommendation[]]$recs)) -SkuInventoryData $inv
        $folder = Join-Path $TestDrive "run-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $csv = Export-LicenseOptimizationCsv -Rows @($row) -OutputFolder $folder -Timestamp '20261204_000000' 6> $null
        $imported = @(Import-Csv -LiteralPath $csv -Encoding UTF8)
        $plan = Build-RemediationPlan -UserRows $imported -ActionData $script:bsActions -Config $script:bsConfig
        $packages = @(@($plan.Phases | ForEach-Object { $_.Packages }) + @($plan.ComplianceLane))
        @{
            Ctx = $ctx; Recs = $recs; Row = $row; Imported = $imported[0]
            Card = @($recs | Where-Object { $_.Tag -eq 'BACKGROUND_SYNC' })
            Reclaims = @($recs | Where-Object { $_.Tag -in 'NO_ACTIVITY', 'COLD_STORAGE', 'BACKGROUND_SYNC' })
            Actions = @($packages | Where-Object { @($_.Users | Where-Object { $_.UPN -eq $upn }).Count -gt 0 } | ForEach-Object { $_.Action })
            Unplanned = @($plan.Unplanned)
        }
    }

    # The row's money, typed first (a blank or a missing column passes a bare "Should -Be 0").
    function script:Assert-BsRowSavings {
        param($Seat, [decimal]$Expected)
        $Seat.Row.PSObject.Properties['Estimated Annual Savings (EUR)'] | Should -Not -BeNullOrEmpty
        $Seat.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $Seat.Row.'Estimated Annual Savings (EUR)' | Should -Be $Expected
    }

    function script:Assert-BsBooked {
        param($Seat, [string]$Confidence = 'Medium')
        $Seat.Card.Count | Should -Be 1
        $card = $Seat.Card[0]
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be $script:bsAnnual
        $card.Tier | Should -Be 1
        $card.Confidence | Should -BeExactly $Confidence
        $card.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        @($card.Metadata.FlaggedSkus) | Should -Be @('SPE_E3')
        Assert-BsRowSavings -Seat $Seat -Expected $script:bsAnnual
        $Seat.Row.'Savings Breakdown' | Should -Match 'BACKGROUND_SYNC='
        $Seat.Actions | Should -Contain $script:bsReclaimAction
    }
}

Describe 'Finding 30 -- Get-LoaSharePointCountReading says how far a SharePoint total of 0 can be trusted' {
    BeforeAll {
        function script:New-BsReadCtx {
            param($Row, [string[]]$Missing = @())
            [PSCustomObject]@{ SharePoint = $Row; MissingDataSources = $Missing }
        }
    }

    It 'reads a row with four whole numbers as Measured' {
        Get-LoaSharePointCountReading -Ctx (New-BsReadCtx -Row (New-BsSpRow)) | Should -BeExactly 'Measured'
    }

    It 'reads <Label> as Used' -ForEach @(
        @{ Label = 'four whole numbers above 0'; Viewed = '5'; Internal = '2'; External = '1'; Pages = '75' }
        @{ Label = 'one count above 0 beside zeros'; Viewed = '0'; Internal = '0'; External = '1'; Pages = '0' }
        @{ Label = 'a count above 0 beside a blank cell'; Viewed = ''; Internal = '0'; External = '0'; Pages = '3' }
        @{ Label = 'a count above 0 beside a missing column'; Viewed = '4'; Internal = '0'; External = '0'; Pages = $null }
        @{ Label = 'a count above 0 beside a negative cell that cancels it'; Viewed = '5'; Internal = '0'; External = '0'; Pages = '-5' }
        @{ Label = 'a count too large for the sum to hold'; Viewed = '0'; Internal = '0'; External = '0'; Pages = '3000000000' }
        @{ Label = 'a decimal the sum reads as above 0, beside a negative cell'; Viewed = '1.0'; Internal = '0'; External = '0'; Pages = '-10' }
        @{ Label = 'a signed count the sum reads as above 0, beside a negative cell'; Viewed = '+5'; Internal = '0'; External = '0'; Pages = '-5' }
        @{ Label = 'a grouped count the sum reads as above 0, beside a larger negative cell'; Viewed = '0'; Internal = '1,234'; External = '-2000'; Pages = '0' }
    ) {
        $row = New-BsSpRow -Viewed $Viewed -Internal $Internal -External $External -Pages $Pages
        Get-LoaSharePointCountReading -Ctx (New-BsReadCtx -Row $row) | Should -BeExactly 'Used'
    }

    It 'reads a dictionary row the same way as an object row' {
        $row = @{ 'Viewed Or Edited File Count' = '0'; 'Shared Internally File Count' = '0'; 'Shared Externally File Count' = '0'; 'Visited Page Count' = '0' }
        Get-LoaSharePointCountReading -Ctx (New-BsReadCtx -Row $row) | Should -BeExactly 'Measured'
        $row.Remove('Visited Page Count')
        Get-LoaSharePointCountReading -Ctx (New-BsReadCtx -Row $row) | Should -BeExactly 'ColumnAbsent'
        $row['Visited Page Count'] = ''
        Get-LoaSharePointCountReading -Ctx (New-BsReadCtx -Row $row) | Should -BeExactly 'ValueUnread'
    }

    It 'reads <Label> as RowAbsent' -ForEach @(
        @{ Label = 'a null context'; Kind = 'nullCtx' }
        @{ Label = 'no row'; Kind = 'noRow' }
        @{ Label = 'a row beside the missing-source marker'; Kind = 'marker' }
    ) {
        $ctx = switch ($Kind) {
            'nullCtx' { $null }
            'noRow' { New-BsReadCtx -Row $null }
            'marker' { New-BsReadCtx -Row (New-BsSpRow) -Missing @('SharePointActivity') }
        }
        Get-LoaSharePointCountReading -Ctx $ctx | Should -BeExactly 'RowAbsent'
    }

    It 'reads a row without the <Column> column as ColumnAbsent' -ForEach @(
        @{ Column = 'Viewed Or Edited File Count' }
        @{ Column = 'Shared Internally File Count' }
        @{ Column = 'Shared Externally File Count' }
        @{ Column = 'Visited Page Count' }
    ) {
        $row = New-BsSpRow
        $row.PSObject.Properties.Remove($Column)
        Get-LoaSharePointCountReading -Ctx (New-BsReadCtx -Row $row) | Should -BeExactly 'ColumnAbsent'
    }

    It 'reads <Label> in the <Column> column as ValueUnread' -ForEach @(
        foreach ($column in 'Viewed Or Edited File Count', 'Shared Internally File Count', 'Shared Externally File Count', 'Visited Page Count') {
            @{ Column = $column; Label = 'a blank'; Cell = '' }
            @{ Column = $column; Label = 'text'; Cell = 'n/a' }
        }
        @{ Column = 'Visited Page Count'; Label = 'spaces'; Cell = '   ' }
        @{ Column = 'Visited Page Count'; Label = 'a negative number'; Cell = '-1' }
        @{ Column = 'Visited Page Count'; Label = 'a decimal'; Cell = '0.0' }
        @{ Column = 'Visited Page Count'; Label = 'a null'; Cell = $null }
    ) {
        $row = New-BsSpRow
        $row.$Column = $Cell
        Get-LoaSharePointCountReading -Ctx (New-BsReadCtx -Row $row) | Should -BeExactly 'ValueUnread'
    }

    It 'lets an unread cell win over a missing column' {
        Get-LoaSharePointCountReading -Ctx (New-BsReadCtx -Row (New-BsSpRow -Viewed $null -Pages '')) | Should -BeExactly 'ValueUnread'
    }
}

Describe 'Finding 30 -- interactive SharePoint use stops the background-sync reclaim' {
    BeforeAll {
        # The twin master already read correctly: the same seat with files viewed. Whatever the ordered set puts on a seat that
        # used SharePoint, a visits-only or shares-only seat gets the same cards and the same money.
        $script:bsViewedTwin = Invoke-BsSeat -SharePointRows (New-BsSpRow -Viewed '5')
    }

    It 'uses a Microsoft 365 E3 seat worth EUR 476.04 a year' {
        $script:bsAnnual | Should -Be ([decimal]::Parse('476.04', [cultureinfo]::InvariantCulture))
    }

    It 'removes the reclaim, its money and its package for <Label>' -ForEach @(
        @{ Label = '75 page visits and 8 shares'; Internal = '5'; External = '3'; Pages = '75'; Total = 83 }
        @{ Label = 'page visits alone'; Internal = '0'; External = '0'; Pages = '75'; Total = 75 }
        @{ Label = 'one internal share alone'; Internal = '1'; External = '0'; Pages = '0'; Total = 1 }
        @{ Label = 'one external share alone'; Internal = '0'; External = '1'; Pages = '0'; Total = 1 }
    ) {
        $seat = Invoke-BsSeat -SharePointRows (New-BsSpRow -Internal $Internal -External $External -Pages $Pages)
        $seat.Ctx.SPViewed | Should -Be 0
        $seat.Ctx.SPTotal | Should -Be $Total
        $seat.Ctx.ODSynced | Should -Be 3
        $seat.Reclaims.Count | Should -Be 0 -Because 'neither the background-sync claim nor a substitute no-activity reclaim may reach the row'
        $seat.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $seat.Row.'Estimated Annual Savings (EUR)' | Should -BeLessThan $script:bsAnnual
        $seat.Row.'Savings Breakdown' | Should -Not -Match 'BACKGROUND_SYNC|NO_ACTIVITY|COLD_STORAGE'
        $seat.Imported.'All Tags' | Should -Not -Match 'BACKGROUND_SYNC|NO_ACTIVITY|COLD_STORAGE'
        $seat.Actions | Should -Not -Contain $script:bsReclaimAction
        $seat.Actions | Should -Not -Contain $script:bsNoActAction
        $seat.Row.'Estimated Annual Savings (EUR)' | Should -Be $script:bsViewedTwin.Row.'Estimated Annual Savings (EUR)'
        @($seat.Recs | ForEach-Object Tag) | Should -Be @($script:bsViewedTwin.Recs | ForEach-Object Tag)
    }

    It 'keeps ordinary file views out of the reclaim, as before' {
        $script:bsViewedTwin.Ctx.SPViewed | Should -Be 5
        $script:bsViewedTwin.Reclaims.Count | Should -Be 0
        $script:bsViewedTwin.Actions | Should -Not -Contain $script:bsReclaimAction
    }

    It 'keeps the EUR 476.04 Tier 1 claim and its removal package on a fully measured sync-only seat, text unchanged' {
        $seat = Invoke-BsSeat -SharePointRows (New-BsSpRow)
        $seat.Ctx.SPTotal | Should -Be 0
        Assert-BsBooked -Seat $seat
        $seat.Card[0].Text | Should -BeExactly $script:bsMeasuredText
        @($seat.Recs | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }).Count | Should -Be 0
    }

    It 'keeps the booking and says so when <Label>' -ForEach @(
        @{ Label = 'the SharePoint report is empty'; Case = 'empty'; Sentence = 'NoRow' }
        @{ Label = 'the SharePoint report holds rows for other accounts only'; Case = 'otherOnly'; Sentence = 'NoRow' }
        @{ Label = 'the report lacks the page-visit column'; Case = 'noPages'; Sentence = 'NoColumn' }
        @{ Label = 'the report lacks both share columns'; Case = 'noShares'; Sentence = 'NoColumn' }
        @{ Label = 'the report lacks all four count columns'; Case = 'noCounts'; Sentence = 'NoColumn' }
    ) {
        $rows = switch ($Case) {
            'empty' { @() }
            'otherOnly' { @(New-BsSpRow -Pages '40' -Upn $script:bsOther) }
            'noPages' { @(New-BsSpRow -Pages $null) }
            'noShares' { @(New-BsSpRow -Internal $null -External $null) }
            'noCounts' { @(New-BsSpRow -Viewed $null -Internal $null -External $null -Pages $null) }
        }
        $expected = if ($Sentence -eq 'NoRow') { $script:bsNoRow } else { $script:bsNoColumn }
        $seat = Invoke-BsSeat -SharePointRows $rows
        Assert-BsBooked -Seat $seat
        $seat.Card[0].Text | Should -BeExactly "User shows 0 recorded interactive M365 activity (no emails, chats, or OneDrive files viewed/shared), but OneDrive synced 3 files in the background. This usually indicates an abandoned, powered-on device. $expected Review device status and whether the account is actively used before considering license removal."
        $seat.Imported.Assessment | Should -Match ([regex]::Escape($expected))
    }

    It 'reads a positive page count on this account while other rows in the feed belong to nobody' {
        $rows = @(
            New-BsSpRow -Pages '75'
            New-BsSpRow -Pages '0' -Upn $script:bsOther
            New-BsSpRow -Pages '12' -Upn 'A1B2C3D4E5F6A7B8C9D0E1F2A3B4C5D6'
        )
        $seat = Invoke-BsSeat -SharePointRows $rows
        $seat.Ctx.SPPages | Should -Be 75
        $seat.Reclaims.Count | Should -Be 0
    }

    It 'books nothing and takes no package when <Label>' -ForEach @(
        @{ Label = 'the page count is blank'; Case = 'blankPages' }
        @{ Label = 'the page count is not a number'; Case = 'textPages' }
        @{ Label = 'an external share count is blank'; Case = 'blankExternal' }
        @{ Label = 'the files count is blank and a column is missing'; Case = 'blankAndMissing' }
        @{ Label = 'the page count is negative'; Case = 'negativePages' }
    ) {
        $row = switch ($Case) {
            'blankPages' { New-BsSpRow -Pages '' }
            'textPages' { New-BsSpRow -Pages 'n/a' }
            'blankExternal' { New-BsSpRow -External '' }
            'blankAndMissing' { New-BsSpRow -Viewed '' -Pages $null }
            'negativePages' { New-BsSpRow -Pages '-1' }
        }
        $seat = Invoke-BsSeat -SharePointRows $row
        $seat.Ctx.SPTotal | Should -Be $(if ($Case -eq 'negativePages') { -1 } else { 0 })
        $seat.Card.Count | Should -Be 1
        $card = $seat.Card[0]
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be 0
        $card.Tier | Should -Be 2
        $card.Confidence | Should -BeExactly 'Review'
        $card.Category | Should -BeExactly 'Background Sync Only'
        $card.Metadata['RemediationIneligible'] | Should -BeTrue
        $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'a card the evidence zeroes claims no licence'
        $card.Text | Should -BeExactly "User shows 0 recorded interactive M365 activity (no emails, chats, or OneDrive files viewed/shared), but OneDrive synced 3 files in the background. $($script:bsUnread) Review device status and whether the account is actively used -- no saving is claimed on this evidence."
        @($seat.Recs | Where-Object { $_.Tag -in 'NO_ACTIVITY', 'COLD_STORAGE' }).Count | Should -Be 0
        Assert-BsRowSavings -Seat $seat -Expected 0
        $seat.Row.'Savings Breakdown' | Should -Not -Match 'BACKGROUND_SYNC|NO_ACTIVITY'
        $seat.Imported.'Remediation Ineligible Tags' | Should -BeExactly 'BACKGROUND_SYNC'
        # Card alone (R1): the only claim-shaped tag on the row is the held-back one.
        $seat.Actions | Should -Not -Contain $script:bsReclaimAction
        $seat.Actions | Should -Not -Contain $script:bsNoActAction
    }

    It 'reads a count above 0 as use where <Label>' -ForEach @(
        @{ Label = 'a negative files-and-pages pair cancels it in the sum'; Viewed = '5'; Internal = '0'; External = '0'; Pages = '-5'; Total = 0 }
        @{ Label = 'a negative external share cancels an internal one in the sum'; Viewed = '0'; Internal = '1'; External = '-1'; Pages = '0'; Total = 0 }
        @{ Label = 'a larger negative cell turns the sum negative'; Viewed = '0'; Internal = '0'; External = '-9'; Pages = '2'; Total = -7 }
        @{ Label = 'the count is too large for the sum to hold'; Viewed = '0'; Internal = '0'; External = '0'; Pages = '3000000000'; Total = 0 }
        @{ Label = 'the sum reads a count that is not a whole number as above 0'; Viewed = '0'; Internal = '0'; External = '0'; Pages = '1.0'; Total = 10 }
        @{ Label = 'a negative cell cancels a decimal in the sum'; Viewed = '1.0'; Internal = '0'; External = '0'; Pages = '-10'; Total = 0 }
        @{ Label = 'a negative cell cancels a signed count in the sum'; Viewed = '+5'; Internal = '0'; External = '0'; Pages = '-5'; Total = 0 }
        @{ Label = 'a larger negative cell outweighs a grouped count in the sum'; Viewed = '0'; Internal = '1,234'; External = '-2000'; Pages = '0'; Total = -766 }
    ) {
        foreach ($days in 40, 10) {
            $seat = Invoke-BsSeat -SharePointRows (New-BsSpRow -Viewed $Viewed -Internal $Internal -External $External -Pages $Pages) -SignInDaysAgo $days
            $seat.Ctx.SPTotal | Should -Be $Total
            $seat.Card.Count | Should -Be 0 -Because "no background-sync card at all, sign-in $days days ago"
            $seat.Reclaims.Count | Should -Be 0 -Because "sign-in $days days ago"
            $seat.Actions | Should -Not -Contain $script:bsReclaimAction
        }
    }

    It 'reads a SharePoint sum above 0 as use where the context carries no row to read it from' {
        $seat = Invoke-BsSeat -SharePointRows @() -ContextSum 3
        $seat.Ctx.SharePoint | Should -BeNullOrEmpty
        $seat.Card.Count | Should -Be 0
        $seat.Reclaims.Count | Should -Be 0
    }

    It 'puts the held-back card, alone on its row, into no package and on no unplanned line' {
        $seat = Invoke-BsSeat -SharePointRows (New-BsSpRow -Pages '')
        @($seat.Recs | ForEach-Object Tag) | Should -Be @('BACKGROUND_SYNC')
        $seat.Actions.Count | Should -Be 0
        $seat.Unplanned.Count | Should -Be 0
    }

    It 'keeps the package of an independent earning card on the same row and gives the held-back card none' {
        $seat = Invoke-BsSeat -SharePointRows (New-BsSpRow -Pages '') -ExtraRecs @(New-BsRec -Tag 'TEAMS_UNBUNDLING' -Savings 38.88)
        Assert-BsRowSavings -Seat $seat -Expected ([decimal]::Parse('38.88', [cultureinfo]::InvariantCulture))
        $seat.Actions | Should -Contain $script:bsActions.Actions['TEAMS_UNBUNDLING'].Action
        $seat.Actions | Should -Not -Contain $script:bsReclaimAction
    }

    It 'lets a positive count beat an unread cell in the same row' {
        $seat = Invoke-BsSeat -SharePointRows (New-BsSpRow -Internal '2' -Pages '')
        $seat.Ctx.SPTotal | Should -Be 2
        $seat.Reclaims.Count | Should -Be 0
    }

    It 'places the disclosure before the hold caution on a held mailbox, which stays booked at Review' {
        $seat = Invoke-BsSeat -SharePointRows @() -LitigationHold
        Assert-BsBooked -Seat $seat -Confidence 'Review'
        $text = $seat.Card[0].Text
        $text.IndexOf($script:bsNoRow) | Should -BeGreaterThan 0
        $text | Should -Match 'CAUTION: this mailbox has hold information'
        $text.IndexOf('CAUTION:') | Should -BeGreaterThan $text.IndexOf($script:bsNoRow)
    }

    It 'withholds the claim on a held mailbox whose SharePoint cell cannot be read' {
        $seat = Invoke-BsSeat -SharePointRows (New-BsSpRow -Pages '') -LitigationHold
        $seat.Card.Count | Should -Be 1
        $seat.Card[0].Savings | Should -Be 0
        $seat.Card[0].Metadata['RemediationIneligible'] | Should -BeTrue
        Assert-BsRowSavings -Seat $seat -Expected 0
    }

    It 'runs no activity scenario when the SharePoint report failed to download: the existing gate' {
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $true -ReportLoadStatus @{
            emailActivity = $true; teamsActivity = $true; oneDriveActivity = $true; sharePointActivity = $false; activations = $true
        } 6> $null
        $tokens | Should -Not -Contain 'ActivityData'
        $seat = Invoke-BsSeat -SharePointRows @() -WithoutToken 'ActivityData'
        $seat.Reclaims.Count | Should -Be 0
    }
}

Describe 'Finding 30 and register item 50 -- the two background-sync cards that book nothing' {
    BeforeAll {
        # Neither card reaches a package, whatever the SharePoint report says: a card that claims no saving must not have its license reclaimed.
        function script:Assert-BsNoPackage {
            param($Seat)
            $Seat.Card.Count | Should -Be 1
            $Seat.Card[0].Savings | Should -Be 0
            $Seat.Card[0].Metadata['RemediationIneligible'] | Should -BeTrue
            $Seat.Imported.'Remediation Ineligible Tags' | Should -BeExactly 'BACKGROUND_SYNC'
            $Seat.Actions | Should -Not -Contain $script:bsReclaimAction
            $Seat.Actions.Count | Should -Be 0
            $Seat.Unplanned.Count | Should -Be 0
            Assert-BsRowSavings -Seat $Seat -Expected 0
        }

        function script:Get-BsShort($Seat, [object[]]$Cards = $Seat.Recs) {
            New-LoaAssessmentPresentation -Context $Seat.Ctx -Recommendations ([Recommendation[]]$Cards) -Row $Seat.Row -ReportPeriod 'D90' -Evidence @{ Apps = $true; Devices = $true; Pim = $true }
        }

        $script:bsRecentLead = 'but OneDrive synced 3 files in the background. The last Entra sign-in was 10 days ago, which contradicts the abandoned-device reading this pattern usually indicates.'
        $script:bsTail = 'Review device status and whether the account is actively used -- no saving is claimed on this evidence.'
        $script:bsShort = 'OneDrive synced 3 files in the background. The last interactive sign-in was {0} days ago. Sync alone cannot establish abandonment. Protect 3 OneDrive files through backup or transfer.'
        $script:bsArms = @{ recent = @{ SignInDaysAgo = 10 }; apps = @{ WithoutToken = 'M365AppUsageData' } }
    }

    It 'drops the recent-sign-in card when SharePoint pages were visited' {
        (Invoke-BsSeat -SharePointRows (New-BsSpRow -Pages '75') -SignInDaysAgo 10).Reclaims.Count | Should -Be 0
    }

    It 'drops the apps-unmeasured card when SharePoint pages were visited' {
        (Invoke-BsSeat -SharePointRows (New-BsSpRow -Pages '75') -WithoutToken 'M365AppUsageData').Reclaims.Count | Should -Be 0
    }

    It 'keeps the recent-sign-in card text unchanged on a measured sync-only seat' {
        $seat = Invoke-BsSeat -SharePointRows (New-BsSpRow) -SignInDaysAgo 10
        $seat.Card.Count | Should -Be 1
        $seat.Card[0].Savings | Should -Be 0
        $seat.Card[0].Text | Should -BeExactly "User shows 0 interactive M365 activity (no emails, chats, or files viewed/shared), $($script:bsRecentLead) $($script:bsTail)"
        Assert-BsNoPackage -Seat $seat
    }

    It 'discloses <Label> on the recent-sign-in card, which stays at 0' -ForEach @(
        @{ Label = 'a missing row'; Case = 'noRow' }
        @{ Label = 'an unread cell'; Case = 'unread' }
    ) {
        $rows = if ($Case -eq 'noRow') { @() } else { @(New-BsSpRow -Pages '') }
        $sentence = if ($Case -eq 'noRow') { $script:bsNoRow } else { $script:bsUnread }
        $seat = Invoke-BsSeat -SharePointRows $rows -SignInDaysAgo 10
        $seat.Card.Count | Should -Be 1
        $seat.Card[0].Savings | Should -Be 0
        $seat.Card[0].Tier | Should -Be 2
        $seat.Card[0].Text | Should -BeExactly "User shows 0 recorded interactive M365 activity (no emails, chats, or OneDrive files viewed/shared), $($script:bsRecentLead) $sentence $($script:bsTail)"
        Assert-BsNoPackage -Seat $seat
    }

    It 'keeps the apps-unmeasured card naming every file view and share on a measured sync-only seat' {
        $seat = Invoke-BsSeat -SharePointRows (New-BsSpRow) -WithoutToken 'M365AppUsageData'
        $seat.Card.Count | Should -Be 1
        $seat.Card[0].Text | Should -Match ('^' + [regex]::Escape('User shows 0 recorded interactive M365 activity (no emails, chats, or files viewed/shared), but OneDrive synced 3 files'))
        $seat.Card[0].Text | Should -Not -Match 'SharePoint use could not be verified'
        Assert-BsNoPackage -Seat $seat
    }

    It 'discloses <Label> on the apps-unmeasured card, which stays at 0' -ForEach @(
        @{ Label = 'a missing row'; Case = 'noRow' }
        @{ Label = 'a missing column'; Case = 'noColumn' }
        @{ Label = 'an unread cell'; Case = 'unread' }
    ) {
        $rows = switch ($Case) { 'noRow' { @() } 'noColumn' { @(New-BsSpRow -Pages $null) } 'unread' { @(New-BsSpRow -Pages '') } }
        $sentence = switch ($Case) { 'noRow' { $script:bsNoRow } 'noColumn' { $script:bsNoColumn } 'unread' { $script:bsUnread } }
        $seat = Invoke-BsSeat -SharePointRows $rows -WithoutToken 'M365AppUsageData'
        $seat.Card.Count | Should -Be 1
        $seat.Card[0].Savings | Should -Be 0
        $seat.Card[0].Tier | Should -Be 2
        $seat.Card[0].Text | Should -Match ('^' + [regex]::Escape('User shows 0 recorded interactive M365 activity (no emails, chats, or OneDrive files viewed/shared), '))
        $seat.Card[0].Text | Should -Match ([regex]::Escape("the abandoned-device reading this pattern usually indicates. $sentence $($script:bsTail)"))
        Assert-BsNoPackage -Seat $seat
    }

    It 'keeps the package of an independent earning card beside the <Arm> card' -ForEach @(@{ Arm = 'recent' }, @{ Arm = 'apps' }) {
        $how = $script:bsArms[$Arm]
        $seat = Invoke-BsSeat -SharePointRows (New-BsSpRow) -ExtraRecs @(New-BsRec -Tag 'TEAMS_UNBUNDLING' -Savings 38.88) @how
        Assert-BsRowSavings -Seat $seat -Expected ([decimal]::Parse('38.88', [cultureinfo]::InvariantCulture))
        $seat.Actions | Should -Be @($script:bsActions.Actions['TEAMS_UNBUNDLING'].Action)
    }

    It 'keeps the short summary of the <Arm> card' -ForEach @(@{ Arm = 'recent'; Days = 10 }, @{ Arm = 'apps'; Days = 40 }) {
        $how = $script:bsArms[$Arm]
        $seat = Invoke-BsSeat -SharePointRows (New-BsSpRow) -ShortSummary @how
        Assert-BsNoPackage -Seat $seat
        $short = Get-BsShort $seat
        $short.Status | Should -BeExactly 'Reviewed'
        $short.Summary | Should -BeExactly ($script:bsShort -f $Days)
        $short.Details | Should -BeExactly $seat.Card[0].Text
    }

    It 'keeps the place of the <Arm> card in the summary of an account with another finding' -ForEach @(@{ Arm = 'recent'; Days = 10 }, @{ Arm = 'apps'; Days = 40 }) {
        $how = $script:bsArms[$Arm]
        $other = New-BsRec -Tag 'ONEDRIVE_STORAGE' -Savings 0
        $seat = Invoke-BsSeat -SharePointRows (New-BsSpRow) -ExtraRecs @($other) -ShortSummary @how
        $other.Metadata['ArchiveBlockedSkus'] = [string[]]@('SPE_E3')   # a deferred change, which is read first
        $short = Get-BsShort $seat
        $short.Status | Should -BeExactly 'Reviewed'
        $sync = $short.Summary.IndexOf('OneDrive synced 3 files in the background.')
        $sync | Should -BeGreaterThan $short.Summary.IndexOf('The mailbox has an archive')
        $short.Summary.IndexOf('The mailbox has an archive') | Should -BeGreaterOrEqual 0
    }

    It 'still says to check the conditions first where the SharePoint count of the <Arm> card cannot be read' -ForEach @(@{ Arm = 'recent' }, @{ Arm = 'apps' }) {
        $how = $script:bsArms[$Arm]
        $seat = Invoke-BsSeat -SharePointRows (New-BsSpRow -Pages '') -ShortSummary @how
        Assert-BsNoPackage -Seat $seat
        (Get-BsShort $seat).Summary | Should -BeExactly 'Check the conditions in the Background Sync Only finding before considering any change.'
    }

    It 'still asks about Exchange data loss prevention in the short summary of the <Arm> card' -ForEach @(@{ Arm = 'recent' }, @{ Arm = 'apps' }) {
        $how = $script:bsArms[$Arm]
        $seat = Invoke-BsSeat -SharePointRows (New-BsSpRow) -ShortSummary -Dlp @how
        $seat.Card[0].Text | Should -Match 'Verify the remaining Exchange DLP licence before'
        Assert-BsNoPackage -Seat $seat
        (Get-BsShort $seat).Summary | Should -Match 'depends on continued Exchange data loss prevention coverage'
    }
}
