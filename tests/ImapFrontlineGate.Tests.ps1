using module ..\modules\Classes.psm1

# Audit finding 10: a move to a Frontline plan is not booked over IMAP access the email app usage report shows in use.
# A Frontline kiosk mailbox has no IMAP access and Microsoft 365 F1 has no mailbox. 205 already stood down on IMAP use;
# 080 (to F3 or F1) and 081 (Office 365 E1 or Business Basic to F3 or F1) never read the report.
#
# HOW THE SEATS ARE BUILT. The report row goes through the real Build-UserContext, the scenario set in order (all of it,
# or one card where the test says so), the real row, a CSV round trip and the real remediation plan. Synthetic contoso seats.
#
# A test marked (control) passes on master 4f67e3d: it is there so that the change cannot satisfy the others by removing
# what must stay.

BeforeDiscovery {
    $script:imapRoutes = @(
        # F3 is the part number of the F3 plan each route moves to: Office 365 F3 from a Business plan, Microsoft 365 F3 (SPE_F1) from Microsoft 365 E3.
        @{ Route = '081'; Skus = @('STANDARDPACK'); Tag = 'FRONTLINE_DOWNGRADE'; Held = 'FRONTLINE_DOWNGRADE'; Amount = '60.24';  Scenario = 'FRONTLINE_DOWNGRADE'; F3 = 'DESKLESSPACK'; F1Amount = '71.64' }
        @{ Route = '080'; Skus = @('SPE_E3');       Tag = 'FRONTLINE';           Held = 'FRONTLINE_BLOCKED';   Amount = '366.96'; Scenario = 'FRONTLINE';           F3 = 'SPE_F1';       F1Amount = '443.28' }
    )
    $script:imapUnusedCells = @(
        @{ Name = 'a blank';             Value = '' }
        @{ Name = 'the text False';      Value = 'False' }
        @{ Name = 'the text 0';          Value = '0' }
        @{ Name = 'the text No';         Value = 'No' }
        @{ Name = 'white space';         Value = '  ' }
        @{ Name = 'the boolean false';   Value = $false }
    )
    $script:imapUsedCells = @(
        @{ Name = 'a date';            Value = '2026-12-10' }
        @{ Name = 'the text True';     Value = 'True' }
        @{ Name = 'the boolean true';  Value = $true }
    )
    $script:imapUnread = @(
        @{ Name = 'the report was not collected';       Kind = 'Unread';   Says = 'the email app usage report was not collected' }
        @{ Name = 'the row has no IMAP column';         Kind = 'NoColumn'; Says = 'the email app usage report has no IMAP column' }
        @{ Name = 'the report is not keyed by address'; Kind = 'Opaque';   Says = 'the email app usage report could not be matched to accounts' }
    )
    $script:imapRouteUnread = @(foreach ($route in $script:imapRoutes) { foreach ($state in $script:imapUnread) { $route + $state } })
    $script:imapRouteUnused = @(foreach ($route in $script:imapRoutes) { foreach ($cell in $script:imapUnusedCells) { $route + $cell } })
    $script:imapRouteUsed = @(foreach ($route in $script:imapRoutes) { foreach ($cell in $script:imapUsedCells) { $route + $cell } })
    # Register item 35: the reasons card 265 holds its F1 move on that 080 and 081 did not ask about.
    $script:needReasons = @(
        @{ Reason = 'Forwarding';      Why = 'forwarding is set' }
        @{ Reason = 'BasicProtocols';  Why = 'SMTP sending is in use' }
        @{ Reason = 'ServiceAccount';  Why = 'the account has a service-account name' }
        @{ Reason = 'EmailUnmeasured'; Why = 'the read count is blank' }
        @{ Reason = 'ProtocolsUnread'; Why = 'the email app usage report was not collected' }
        @{ Reason = 'ExoUnread';       Why = 'the tenant context does not say Exchange Online was read' }
    )
    $script:needRouteReasons = @(foreach ($route in $script:imapRoutes) { foreach ($reason in $script:needReasons) { $route + $reason } })
}

BeforeAll {
    foreach ($module in 'Helpers', 'GraphCollection', 'ScenarioEngine', 'UserContext', 'OutputWriter', 'TagDisplay', 'RemediationEngine') {
        Import-Module "$PSScriptRoot\..\modules\$module.psm1" -Force -DisableNameChecking
    }
    $script:imapRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:imapOldCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
    [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
    $script:imapNow = [datetime]::new(2026, 12, 16, 0, 0, 0, [System.DateTimeKind]::Utc)
    $script:imapUpn = 'seat@contoso.com'
    $script:imapSku = Initialize-SkuData -ScriptRoot $script:imapRoot -WarningAction SilentlyContinue 6>$null
    $script:imapActions = Import-RemediationActions -Path (Join-Path $script:imapRoot 'remediation\RemediationActions.json')
    $script:imapScenarios = @(Import-Scenarios -Path (Join-Path $script:imapRoot 'scenarios'))
    if ($script:imapScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:imapScenarios.Count)" }

    # The email app usage report row of the seat. Web = Outlook on the web was used.
    function script:New-ImapAppRow {
        param([hashtable]$Cells = @{}, [string[]]$Drop = @())
        $row = [ordered]@{ 'User Principal Name' = $script:imapUpn; 'Outlook For Web' = '2026-12-10'; 'Outlook For Windows' = ''; 'Outlook For Mac' = ''
            'Outlook For Mobile' = ''; 'Other For Mobile' = ''; 'POP3 App' = ''; 'IMAP4 App' = ''; 'SMTP App' = '' }
        foreach ($key in $Cells.Keys) { $row[$key] = $Cells[$key] }
        foreach ($key in $Drop) { $row.Remove($key) }
        return [pscustomobject]$row
    }
    # One active account that works on the web: no desktop Office, a 10 MB mailbox, mail sent and read.
    #   -App      the report row ($null = the loaded report holds no row for the account)
    #   -Feed     other rows of the report, by key
    #   -Off      part number -> the plan names switched off on that license
    #   -NoMail   no mail, OneDrive or SharePoint use and a 1 MB mailbox: the account the F1 route takes
    function script:New-ImapSeat {
        param([string[]]$Skus, [AllowNull()] $App, [hashtable]$Feed = @{}, [string[]]$Without = @(), [hashtable]$Off = @{}, [switch]$NoMail, [hashtable]$Set = @{})
        $upn = $script:imapUpn
        $thresholds = @{ ExchangeLow = 50; ExchangeHigh = 500; TeamsLow = 20; TeamsHigh = 200; OneDriveLow = 10; OneDriveHigh = 100; SharePointLow = 10; SharePointHigh = 100; InactiveSignInDays = 90 }
        $offMap = @{}
        if ($Off.Count -gt 0) {
            $offMap[$upn] = @{}
            foreach ($sku in $Off.Keys) { $offMap[$upn][$sku] = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Off[$sku]), [StringComparer]::OrdinalIgnoreCase) }
        }
        $inventory = @{
            LkpUserObj = @{ $upn = [pscustomobject]@{ DisplayName = 'Seat'; Department = 'Sales'; UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = '2020-01-15T00:00:00Z' } }
            UserLicenseMap = @{ $upn = $Skus -join '; ' }; UserDisabledPlansMap = @{ $upn = @($Off.Values | ForEach-Object { $_ }) }; UserLicenseOffTokensMap = $offMap
            LkpSignIn = @{}; SignInDataLoaded = $true; MailboxSweepLoaded = $true
            LkpMailboxType = @{ $upn = 'UserMailbox' }; LkpRecipientType = @{ $upn = 'UserMailbox' }; RecipientSweepLoaded = $true
            LkpLitigationHold = @{}; LkpArchiveStatus = @{ $upn = 'None' }; LkpRecipientArchiveStatus = @{ $upn = 'None' }; LkpAutoExpandingArchive = @{}
            LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}; LkpArchiveSizeMB = @{}; LkpCrossPremisesArchive = @{}; LkpSmtpToUpn = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        $signIn = $script:imapNow.AddDays(-1).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $inventory.LkpSignIn[$upn] = @{ lastSignInDateTime = $signIn; lastNonInteractiveSignInDateTime = $signIn }
        $mail = if ($NoMail) { 0 } else { 80 }
        $lookups = @{ M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser = @{ $upn = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' } }
        $lookups.Email[$upn] = [pscustomobject]@{ 'Send Count' = $mail; 'Receive Count' = $mail; 'Read Count' = $mail; 'Meeting Created Count' = 0; 'Meeting Interacted Count' = 0 }
        $lookups.Mailbox = @{ $upn = [pscustomobject]@{ 'Storage Used (Byte)' = [int64]$(if ($NoMail) { 1MB } else { 10MB }); 'Item Count' = 10; 'Has Archive' = 'False' } }
        $lookups.M365App[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn }
        $lookups.Teams[$upn] = [pscustomobject]@{ 'Team Chat Message Count' = 0; 'Private Chat Message Count' = 20; 'Call Count' = 0; 'Meeting Count' = 0; 'Meetings Organized Count' = 0 }
        $lookups.OneDrive[$upn] = [pscustomobject]@{ 'Viewed Or Edited File Count' = 0; 'Synced File Count' = 0; 'Shared Internally File Count' = 0; 'Shared Externally File Count' = 0 }
        $lookups.SharePoint[$upn] = [pscustomobject]@{ 'Viewed Or Edited File Count' = 0; 'Shared Internally File Count' = 0; 'Shared Externally File Count' = 0; 'Visited Page Count' = 0 }
        if ($null -ne $App) { $lookups.EmailApp[$upn] = $App }
        foreach ($key in $Feed.Keys) { $lookups.EmailApp[$key] = $Feed[$key] }
        $tenant = @{
            AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:imapSku; ReportPeriod = 'D90'; InactiveSignInDays = 90; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; UserLicenseOffTokensMap = $inventory.UserLicenseOffTokensMap; Lookups = $lookups
            ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true; TenantFamily = 'Enterprise'; ManagedDevicesLoaded = $true
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData' | Where-Object { $_ -notin $Without })
        }
        $context = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -SkuData $script:imapSku -Thresholds $thresholds -Now $script:imapNow `
            -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
        if ($null -eq $context) { throw 'Build-UserContext returned no context' }
        $context.CaPolicies = ''; $context.RiskPolicies = ''; $context.MdoPolicyCoverage = ''; $context.MdoCoverageNonBuiltIn = $false
        $facts = @{ UsesWeb = $true; WebApps = [string[]]@('Word'); TeamsUsesWeb = $true; ODStorageMB = 0; ODUsedBytes = 0 }
        foreach ($name in $Set.Keys) { $facts[$name] = $Set[$name] }
        foreach ($name in $facts.Keys) { $context.$name = $facts[$name] }
        return @{ Ctx = $context; Tenant = $tenant; Inventory = $inventory }
    }
    # A seat in one of the three states that leave IMAP use unread.
    function script:New-ImapUnreadSeat {
        param([string[]]$Skus, [string]$Kind)
        switch ($Kind) {
            'Unread'   { return New-ImapSeat -Skus $Skus -App $null -Without 'EmailAppUsageData' }
            'NoColumn' { return New-ImapSeat -Skus $Skus -App (New-ImapAppRow -Drop 'IMAP4 App') }
            'Opaque'   { return New-ImapSeat -Skus $Skus -App $null -Feed @{ '3F2A9C0D11B24E55'= (New-ImapAppRow -Cells @{ 'IMAP4 App' = '2026-12-10' }); 'A77B01C9D2E34F60' = (New-ImapAppRow) } }
        }
        throw "no seat for $Kind"
    }
    # The scenario set (all of it, or the cards named) in order, then the real row. A scenario that threw would read as "no card".
    function script:Invoke-ImapSet {
        param($Seat, [string[]]$Only)
        Reset-ScenarioErrorTotal
        $set = @(if ($Only) { $script:imapScenarios | Where-Object { $_.Tag -in $Only } } else { $script:imapScenarios })
        if ($Only -and $set.Count -ne $Only.Count) { throw "expected $($Only.Count) scenario(s), found $($set.Count)" }
        $recs = @(Invoke-Scenarios -Scenarios $set -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        return @{ Recs = $recs; Row = $row; Csv = @($row | ConvertTo-Csv | ConvertFrom-Csv)[0] }
    }
    function script:Get-ImapCard { param($Run, [string]$Tag) return , @($Run.Recs | Where-Object { $_.Tag -eq $Tag }) }
    # The packages that hold the seat, from the exported CSV text.
    function script:Get-ImapPackages {
        param($Run, [string]$Upn = $script:imapUpn)
        $plan = Build-RemediationPlan -UserRows @($Run.Csv) -ActionData $script:imapActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:imapSku
        foreach ($phase in @($plan.Phases)) { foreach ($package in @($phase.Packages)) { if (@($package.Users | Where-Object { $_.UPN -eq $Upn }).Count -gt 0) { $package.Action } } }
    }
    # The row's own amount: present, a decimal, and exact.
    function script:Assert-ImapMoney {
        param($Run, $Amount)
        $cell = $Run.Row.'Estimated Annual Savings (EUR)'
        $cell | Should -BeOfType ([decimal])
        $cell | Should -Be ([decimal]::Parse("$Amount", [cultureinfo]::InvariantCulture))
    }
    # Held over IMAP: Tier 2, Review, EUR 0, marked, not for remediation, no target named and no saving quoted.
    function script:Assert-ImapHeld {
        param($Card, [string]$Sku)
        $Card | Should -Not -BeNullOrEmpty
        $Card.Savings | Should -Be 0
        $Card.Tier | Should -Be 2
        $Card.Confidence | Should -Be 'Review'
        $Card.Metadata['RemediationIneligible'] | Should -BeTrue
        @($Card.Metadata['MailProtocolBlockedSkus']) | Should -Be @($Sku)
        $Card.Metadata.ContainsKey('PlanTargetSku') | Should -BeFalse -Because 'a held card names no target'
        foreach ($key in 'FlaggedSkus', 'ClaimsUnassessedCost', 'NoActRightsizeSave', 'RightSizeTargetSku', 'HoldBlocked') {
            $Card.Metadata.ContainsKey($key) | Should -BeFalse -Because "a held card claims nothing, and $key claims something"
        }
        $Card.Text | Should -Not -Match '[Ss]avings|would free|would reduce|/yr'
        $Card.Text | Should -Match 'A move to a Frontline plan is not proposed while that access is in use\.$'
    }
    # Register item 35: the account the F1 route takes (no mail, a 1 MB mailbox), with one of card 265's mailbox reasons.
    function script:New-NeedSeat {
        param([string[]]$Skus, [string]$Reason)
        switch ($Reason) {
            'None'           { return New-ImapSeat -Skus $Skus -App (New-ImapAppRow) -NoMail }
            'Forwarding'     { return New-ImapSeat -Skus $Skus -App (New-ImapAppRow) -NoMail -Set @{ ForwardingTarget = 'other@contoso.com' } }
            'BasicProtocols' { return New-ImapSeat -Skus $Skus -App (New-ImapAppRow -Cells @{ 'SMTP App' = '2026-12-10' }) -NoMail }
            'ProtocolsUnread' { return New-ImapSeat -Skus $Skus -App $null -Without 'EmailAppUsageData' -NoMail }
            'ServiceAccount' {
                $keep = $script:imapUpn
                try { $script:imapUpn = 'svc_scanner@contoso.com'; return New-ImapSeat -Skus $Skus -App (New-ImapAppRow) -NoMail }
                finally { $script:imapUpn = $keep }
            }
            'EmailUnmeasured' {
                $seat = New-ImapSeat -Skus $Skus -App (New-ImapAppRow) -NoMail
                $seat.Ctx.Email.'Read Count' = ''
                return $seat
            }
            'ExoUnread' {
                $seat = New-ImapSeat -Skus $Skus -App (New-ImapAppRow) -NoMail
                $seat.Tenant.Remove('ExoConnected')
                return $seat
            }
        }
        throw "no seat for $Reason"
    }
    function script:Get-ImapPhoneOff { return @{ SPE_E5 = @('MCOEV') } }
}

AfterAll {
    if ($script:imapOldCulture) { [System.Threading.Thread]::CurrentThread.CurrentCulture = $script:imapOldCulture }
}

Describe 'Finding 10 reader: what one protocol cell of the email app usage report says' {
    It 'reads <Name> as use' -ForEach $script:imapUsedCells {
        $seat = New-ImapSeat -Skus 'STANDARDPACK' -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = $Value; 'POP3 App' = $Value })
        Get-LoaMailProtocolReading -Ctx $seat.Ctx -Tenant $seat.Tenant -Protocol IMAP4 | Should -BeExactly 'Used'
        Get-LoaMailProtocolReading -Ctx $seat.Ctx -Tenant $seat.Tenant -Protocol POP3 | Should -BeExactly 'Used'
        Get-LoaMailProtocolReading -Ctx $seat.Ctx -Tenant $seat.Tenant -Protocol SMTP | Should -BeExactly 'NotUsed'
    }
    It 'reads <Name> as no use' -ForEach $script:imapUnusedCells {
        $seat = New-ImapSeat -Skus 'STANDARDPACK' -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = $Value })
        Get-LoaMailProtocolReading -Ctx $seat.Ctx -Tenant $seat.Tenant -Protocol IMAP4 | Should -BeExactly 'NotUsed'
    }
    It 'reads a row handed over as a dictionary the same way (the seat sweep)' {
        $seat = New-ImapSeat -Skus 'STANDARDPACK' -App (New-ImapAppRow)
        $seat.Ctx.EmailApp = @{ 'IMAP4 App' = '2026-12-10' }
        Get-LoaMailProtocolReading -Ctx $seat.Ctx -Tenant $seat.Tenant -Protocol IMAP4 | Should -BeExactly 'Used'
        Get-LoaMailProtocolReading -Ctx $seat.Ctx -Tenant $seat.Tenant -Protocol POP3 | Should -BeExactly 'NoColumn'
    }
    It 'tells the states without a reading apart' {
        $seat = New-ImapUnreadSeat -Skus 'STANDARDPACK' -Kind Unread
        Get-LoaMailProtocolReading -Ctx $seat.Ctx -Tenant $seat.Tenant -Protocol IMAP4 | Should -BeExactly 'Unread'
        $seat = New-ImapUnreadSeat -Skus 'STANDARDPACK' -Kind NoColumn
        Get-LoaMailProtocolReading -Ctx $seat.Ctx -Tenant $seat.Tenant -Protocol IMAP4 | Should -BeExactly 'NoColumn'
        $seat = New-ImapUnreadSeat -Skus 'STANDARDPACK' -Kind Opaque
        Get-LoaMailProtocolReading -Ctx $seat.Ctx -Tenant $seat.Tenant -Protocol IMAP4 | Should -BeExactly 'Opaque'
        $seat = New-ImapSeat -Skus 'STANDARDPACK' -App $null -Feed @{ 'other@contoso.com' = (New-ImapAppRow -Cells @{ 'IMAP4 App' = '2026-12-10' }) }
        Get-LoaMailProtocolReading -Ctx $seat.Ctx -Tenant $seat.Tenant -Protocol IMAP4 | Should -BeExactly 'NoRow' -Because 'the report is joined and holds no row for this account'
        $seat = New-ImapSeat -Skus 'STANDARDPACK' -App $null
        Get-LoaMailProtocolReading -Ctx $seat.Ctx -Tenant $seat.Tenant -Protocol IMAP4 | Should -BeExactly 'NoRow' -Because 'an empty report is not an opaque one'
    }
    It 'keeps a positive on the row when the report token is missing, and never throws on nothing' {
        $seat = New-ImapSeat -Skus 'STANDARDPACK' -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = '2026-12-10' }) -Without 'EmailAppUsageData'
        Get-LoaMailProtocolReading -Ctx $seat.Ctx -Tenant $seat.Tenant -Protocol IMAP4 | Should -BeExactly 'Used'
        Get-LoaMailProtocolReading -Ctx $null -Tenant $null -Protocol IMAP4 | Should -BeExactly 'Unread'
    }
}

Describe 'Finding 10 survivor: a full Exchange plan that stays on the account' {
    It 'counts a standalone Exchange Online plan that stays, and not the removed suite' {
        $seat = New-ImapSeat -Skus 'STANDARDPACK', 'EXCHANGESTANDARD' -App (New-ImapAppRow)
        Test-LoaFullExchangeRemains -Ctx $seat.Ctx -Tenant $seat.Tenant -RemovedSkus 'STANDARDPACK' | Should -BeTrue
        Test-LoaFullExchangeRemains -Ctx $seat.Ctx -Tenant $seat.Tenant -RemovedSkus 'STANDARDPACK', 'EXCHANGESTANDARD' | Should -BeFalse
        $alone = New-ImapSeat -Skus 'STANDARDPACK' -App (New-ImapAppRow)
        Test-LoaFullExchangeRemains -Ctx $alone.Ctx -Tenant $alone.Tenant -RemovedSkus 'STANDARDPACK' | Should -BeFalse
    }
    It 'does not count a plan switched off on its own license' {
        $seat = New-ImapSeat -Skus 'STANDARDPACK', 'EXCHANGESTANDARD' -App (New-ImapAppRow) -Off @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') }
        Test-LoaFullExchangeRemains -Ctx $seat.Ctx -Tenant $seat.Tenant -RemovedSkus 'STANDARDPACK' | Should -BeFalse
        $other = New-ImapSeat -Skus 'STANDARDPACK', 'EXCHANGESTANDARD' -App (New-ImapAppRow) -Off @{ STANDARDPACK = @('EXCHANGE_S_STANDARD') }
        Test-LoaFullExchangeRemains -Ctx $other.Ctx -Tenant $other.Tenant -RemovedSkus 'STANDARDPACK' | Should -BeTrue -Because 'the plan is off on the removed suite, not on the license that stays'
    }
    It 'does not count a switched-off mailbox plan it cannot place on a license' {
        $seat = New-ImapSeat -Skus 'STANDARDPACK', 'EXCHANGESTANDARD' -App (New-ImapAppRow)
        $seat.Tenant.UserDisabledPlansMap[$script:imapUpn] = @('EXCHANGE_S_STANDARD')
        Test-LoaFullExchangeRemains -Ctx $seat.Ctx -Tenant $seat.Tenant -RemovedSkus 'STANDARDPACK' | Should -BeFalse
    }
    It 'does not count a kiosk mailbox, a license an earlier booked card takes, or an unknown catalogue' {
        $kiosk = New-ImapSeat -Skus 'STANDARDPACK', 'EXCHANGEDESKLESS' -App (New-ImapAppRow)
        Test-LoaFullExchangeRemains -Ctx $kiosk.Ctx -Tenant $kiosk.Tenant -RemovedSkus 'STANDARDPACK' | Should -BeFalse
        $seat = New-ImapSeat -Skus 'STANDARDPACK', 'EXCHANGESTANDARD' -App (New-ImapAppRow)
        $claim = [Recommendation]::new(); $claim.Tag = 'DUPLICATE'; $claim.Savings = 42; $claim.Tier = 2; $claim.Metadata['FlaggedSkus'] = [string[]]@('EXCHANGESTANDARD')
        $prior = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new()
        $prior['DUPLICATE'] = [System.Collections.Generic.List[Recommendation]]::new(); $prior['DUPLICATE'].Add($claim)
        Test-LoaFullExchangeRemains -Ctx $seat.Ctx -Tenant $seat.Tenant -PriorResults $prior -RemovedSkus 'STANDARDPACK' | Should -BeFalse
        $claim.Savings = 0
        Test-LoaFullExchangeRemains -Ctx $seat.Ctx -Tenant $seat.Tenant -PriorResults $prior -RemovedSkus 'STANDARDPACK' | Should -BeTrue -Because 'a card that books nothing claims nothing'
        Test-LoaFullExchangeRemains -Ctx $seat.Ctx -Tenant @{} -RemovedSkus 'STANDARDPACK' | Should -BeFalse
        Test-LoaFullExchangeRemains -Ctx $null -Tenant $seat.Tenant | Should -BeFalse
    }
    It 'counts a Teams Rooms license on a room only' {
        # No Teams Rooms row of the catalogue names an Exchange plan today, so the row is given one here.
        $seat = New-ImapSeat -Skus 'STANDARDPACK', 'Microsoft_Teams_Rooms_Pro' -App (New-ImapAppRow)
        Test-SkuIsTeamsRoomsLicense -Sku 'Microsoft_Teams_Rooms_Pro' | Should -BeTrue
        $rows = @{}
        foreach ($key in $script:imapSku.SuiteIncludes.Keys) { $rows[$key] = $script:imapSku.SuiteIncludes[$key] }
        $rows['Microsoft_Teams_Rooms_Pro'] = @('EXCHANGESTANDARD')
        $catalogue = @{}
        foreach ($key in $script:imapSku.Keys) { $catalogue[$key] = $script:imapSku[$key] }
        $catalogue['SuiteIncludes'] = $rows
        $seat.Tenant.SkuData = $catalogue
        Test-LoaSkuCarriesFullExchange -Sku 'Microsoft_Teams_Rooms_Pro' -SkuData $catalogue | Should -BeTrue
        Test-LoaFullExchangeRemains -Ctx $seat.Ctx -Tenant $seat.Tenant -RemovedSkus 'STANDARDPACK' | Should -BeFalse
        $seat.Ctx.IsRoomOrEquipment = $true
        Test-LoaFullExchangeRemains -Ctx $seat.Ctx -Tenant $seat.Tenant -RemovedSkus 'STANDARDPACK' | Should -BeTrue
    }
}

Describe 'Finding 10 gate: the selected target and what stays' {
    It 'asks nothing of a target that carries Exchange Online Plan 1 or 2' {
        $seat = New-ImapSeat -Skus 'SPE_E3' -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = '2026-12-10' })
        foreach ($target in 'STANDARDPACK', 'O365_BUSINESS_ESSENTIALS', 'SPE_E3') {
            $gate = Get-LoaMailProtocolMoveGate -Ctx $seat.Ctx -Tenant $seat.Tenant -RemovedSkus 'SPE_E5' -TargetSkus $target
            $gate.Blocked | Should -BeFalse -Because "$target keeps IMAP"
            $gate.Disclosure | Should -BeExactly ''
        }
        $unread = New-ImapUnreadSeat -Skus 'SPE_E3' -Kind Unread
        (Get-LoaMailProtocolMoveGate -Ctx $unread.Ctx -Tenant $unread.Tenant -RemovedSkus 'SPE_E3' -TargetSkus 'STANDARDPACK').Disclosure | Should -BeExactly ''
    }
    It 'blocks F3 on IMAP use and not on POP use; blocks F1 on either' {
        $imap = New-ImapSeat -Skus 'SPE_E3' -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = '2026-12-10' })
        $pop = New-ImapSeat -Skus 'SPE_E3' -App (New-ImapAppRow -Cells @{ 'POP3 App' = '2026-12-10' })
        (Get-LoaMailProtocolMoveGate -Ctx $imap.Ctx -Tenant $imap.Tenant -RemovedSkus 'SPE_E3' -TargetSkus 'SPE_F1').Blocked | Should -BeTrue
        (Get-LoaMailProtocolMoveGate -Ctx $imap.Ctx -Tenant $imap.Tenant -RemovedSkus 'SPE_E3' -TargetSkus 'M365_F1').Blocked | Should -BeTrue
        (Get-LoaMailProtocolMoveGate -Ctx $pop.Ctx -Tenant $pop.Tenant -RemovedSkus 'SPE_E3' -TargetSkus 'SPE_F1').Blocked | Should -BeFalse
        $f1 = Get-LoaMailProtocolMoveGate -Ctx $pop.Ctx -Tenant $pop.Tenant -RemovedSkus 'SPE_E3' -TargetSkus 'M365_F1'
        $f1.Blocked | Should -BeTrue -Because 'F1 has no mailbox, so POP access goes with it'
        $f1.Note | Should -BeLike '* shows POP access to this mailbox*'
    }
    It 'the note and the disclosure are whole sentences that start with a space' {
        $imap = New-ImapSeat -Skus 'SPE_E3' -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = '2026-12-10' })
        (Get-LoaMailProtocolMoveGate -Ctx $imap.Ctx -Tenant $imap.Tenant -RemovedSkus 'SPE_E3' -TargetSkus 'SPE_F1').Note |
            Should -BeExactly ' The email app usage report shows IMAP access to this mailbox, which the smaller plan does not include, and no license that would remain on the account keeps an Exchange Online Plan 1 or Plan 2 mailbox.'
        $unread = New-ImapUnreadSeat -Skus 'SPE_E3' -Kind Unread
        (Get-LoaMailProtocolMoveGate -Ctx $unread.Ctx -Tenant $unread.Tenant -RemovedSkus 'SPE_E3' -TargetSkus 'SPE_F1').Disclosure |
            Should -BeExactly ' IMAP use could not be checked this run (the email app usage report was not collected). The smaller plan does not include IMAP access, so confirm no IMAP client is in use before any change.'
    }
}

Describe 'Finding 10: <Route> holds the Frontline move on IMAP access in use' -ForEach $script:imapRoutes {
    It 'books EUR <Amount> without IMAP use, and says nothing about IMAP (control)' {
        $run = Invoke-ImapSet -Seat (New-ImapSeat -Skus $Skus -App (New-ImapAppRow)) -Only $Scenario
        $card = Get-ImapCard $run $Tag
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be ([decimal]::Parse($Amount, [cultureinfo]::InvariantCulture))
        Assert-ImapMoney $run $Amount
        $card[0].Text | Should -Not -Match 'IMAP'
        $card[0].Metadata.ContainsKey('MailProtocolUnchecked') | Should -BeFalse
    }
    It 'books nothing on IMAP use: card, row and CSV' {
        $run = Invoke-ImapSet -Seat (New-ImapSeat -Skus $Skus -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = '2026-12-10' })) -Only $Scenario
        $card = Get-ImapCard $run $Held
        $card.Count | Should -Be 1
        $run.Recs.Count | Should -Be 1
        Assert-ImapHeld $card[0] $Skus[0]
        $card[0].Text | Should -BeLike '* The email app usage report shows IMAP access to this mailbox, which the smaller plan does not include, and no license that would remain on the account keeps an Exchange Online Plan 1 or Plan 2 mailbox.*'
        Assert-ImapMoney $run 0
        [decimal]::Parse($run.Csv.'Estimated Annual Savings (EUR)', [cultureinfo]::InvariantCulture) | Should -Be 0
    }
    It 'the held card alone reaches no remediation package, and the booked one does (card alone)' {
        $heldRun = Invoke-ImapSet -Seat (New-ImapSeat -Skus $Skus -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = '2026-12-10' })) -Only $Scenario
        $heldRun.Csv.'Remediation Ineligible Tags' | Should -BeExactly $Held
        @(Get-ImapPackages $heldRun).Count | Should -Be 0
        $booked = Invoke-ImapSet -Seat (New-ImapSeat -Skus $Skus -App (New-ImapAppRow)) -Only $Scenario
        $booked.Csv.'Remediation Ineligible Tags' | Should -BeNullOrEmpty
        @(Get-ImapPackages $booked).Count | Should -Be 1 -Because 'the control seat is filed in its package'
    }
    It 'with the whole scenario set the Frontline route still books nothing on IMAP use' {
        $run = Invoke-ImapSet -Seat (New-ImapSeat -Skus $Skus -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = '2026-12-10' }))
        $card = Get-ImapCard $run $Held
        $card.Count | Should -Be 1
        Assert-ImapHeld $card[0] $Skus[0]
        @($run.Recs | Where-Object { $_.Tag -in 'FRONTLINE', 'FRONTLINE_RESCUE' -or ($_.Tag -eq 'FRONTLINE_DOWNGRADE' -and $_.Savings -gt 0) }).Count | Should -Be 0
        @(Get-ImapPackages $run | Where-Object { $_ -match 'F-series|Frontline|F3|F1' }).Count | Should -Be 0
    }
    It 'holds on <Name>' -ForEach $script:imapUsedCells {
        $run = Invoke-ImapSet -Seat (New-ImapSeat -Skus $Skus -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = $Value })) -Only $Scenario
        Assert-ImapHeld (Get-ImapCard $run $Held)[0] $Skus[0]
        Assert-ImapMoney $run 0
    }
    It 'keeps EUR <Amount> on <Name> in the IMAP cell (control)' -ForEach $script:imapUnusedCells {
        $run = Invoke-ImapSet -Seat (New-ImapSeat -Skus $Skus -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = $Value })) -Only $Scenario
        Assert-ImapMoney $run $Amount
        (Get-ImapCard $run $Tag)[0].Text | Should -Not -Match 'IMAP'
    }
    It 'keeps EUR <Amount> beside dated IMAP where an active Exchange Online Plan 1 stays, and holds where that plan is switched off' {
        $app = New-ImapAppRow -Cells @{ 'IMAP4 App' = '2026-12-10' }
        $kept = Invoke-ImapSet -Seat (New-ImapSeat -Skus ($Skus + 'EXCHANGESTANDARD') -App $app) -Only $Scenario
        $card = Get-ImapCard $kept $Tag
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be ([decimal]::Parse($Amount, [cultureinfo]::InvariantCulture)) -Because 'only the source-to-target difference, the plan that stays is not priced'
        $card[0].Text | Should -Not -Match 'IMAP'
        Assert-ImapMoney $kept $Amount
        $off = Invoke-ImapSet -Seat (New-ImapSeat -Skus ($Skus + 'EXCHANGESTANDARD') -App $app -Off @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') }) -Only $Scenario
        Assert-ImapHeld (Get-ImapCard $off $Held)[0] $Skus[0]
        Assert-ImapMoney $off 0
    }
    It 'keeps EUR <Amount> on POP use alone: the kiosk mailbox keeps POP' {
        $run = Invoke-ImapSet -Seat (New-ImapSeat -Skus $Skus -App (New-ImapAppRow -Cells @{ 'POP3 App' = '2026-12-10' })) -Only $Scenario
        Assert-ImapMoney $run $Amount
        (Get-ImapCard $run $Tag)[0].Metadata['PlanTargetSku'] | Should -Match '^(SPE_F1|DESKLESSPACK)$' -Because 'the F3 target'
    }
    It 'keeps EUR <Amount> for an account the joined report has no row for (control)' {
        $seat = New-ImapSeat -Skus $Skus -App $null -Feed @{ 'other@contoso.com' = (New-ImapAppRow -Cells @{ 'IMAP4 App' = '2026-12-10' }) }
        $run = Invoke-ImapSet -Seat $seat -Only $Scenario
        Assert-ImapMoney $run $Amount
        (Get-ImapCard $run $Tag)[0].Text | Should -Not -Match 'IMAP'
    }
}

Describe 'Finding 10: an unread report keeps the booking and says so' {
    It '<Route> keeps EUR <Amount> where <Name>, with the disclosure before the money sentence' -ForEach $script:imapRouteUnread {
        $run = Invoke-ImapSet -Seat (New-ImapUnreadSeat -Skus $Skus -Kind $Kind) -Only $Scenario
        $card = Get-ImapCard $run $Tag
        $card.Count | Should -Be 1
        Assert-ImapMoney $run $Amount
        $card[0].Metadata['MailProtocolUnchecked'] | Should -BeExactly $Kind
        $card[0].Metadata.ContainsKey('MailProtocolBlockedSkus') | Should -BeFalse
        $sentence = " IMAP use could not be checked this run ($Says). The smaller plan does not include IMAP access, so confirm no IMAP client is in use before any change."
        $at = $card[0].Text.IndexOf($sentence)
        $at | Should -BeGreaterThan 0
        $money = $card[0].Text.LastIndexOf(' Potential ')
        $money | Should -BeGreaterThan $at -Because 'the money sentence stays last'
        @(Get-ImapPackages $run).Count | Should -Be 1
    }
}

Describe 'Finding 10: the F1 target' {
    It '<Route> books the F1 move for an account without mail, and holds it on IMAP use' -ForEach $script:imapRoutes {
        $f1 = Invoke-ImapSet -Seat (New-ImapSeat -Skus $Skus -App (New-ImapAppRow) -NoMail) -Only $Scenario
        $card = Get-ImapCard $f1 $Tag
        $card[0].Metadata['PlanTargetSku'] | Should -BeExactly 'M365_F1' -Because 'the control takes the F1 route'
        $card[0].Savings | Should -BeGreaterThan ([decimal]::Parse($Amount, [cultureinfo]::InvariantCulture))
        $heldRun = Invoke-ImapSet -Seat (New-ImapSeat -Skus $Skus -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = '2026-12-10' }) -NoMail) -Only $Scenario
        Assert-ImapHeld (Get-ImapCard $heldRun $Held)[0] $Skus[0]
        Assert-ImapMoney $heldRun 0
        @(Get-ImapPackages $heldRun).Count | Should -Be 0
    }
    It '<Route> falls back from F1 to F3 on POP use alone: F1 has no mailbox' -ForEach $script:imapRoutes {
        $run = Invoke-ImapSet -Seat (New-ImapSeat -Skus $Skus -App (New-ImapAppRow -Cells @{ 'POP3 App' = '2026-12-10' }) -NoMail) -Only $Scenario
        $card = Get-ImapCard $run $Tag
        $card.Count | Should -Be 1
        $card[0].Metadata['PlanTargetSku'] | Should -BeExactly $F3 -Because 'the card names the F3 plan, whose kiosk mailbox keeps POP'
        Assert-ImapMoney $run $Amount
    }
    It '<Route> keeps the F1 move beside dated IMAP where an active Exchange Online Plan 1 stays' -ForEach $script:imapRoutes {
        $seat = New-ImapSeat -Skus ($Skus + 'EXCHANGESTANDARD') -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = '2026-12-10' }) -NoMail
        $run = Invoke-ImapSet -Seat $seat -Only $Scenario
        (Get-ImapCard $run $Tag)[0].Metadata['PlanTargetSku'] | Should -BeExactly 'M365_F1'
        (Get-ImapCard $run $Tag)[0].Savings | Should -BeGreaterThan 0
    }
    It '<Route> keeps the F1 move beside POP use where an active Exchange Online Plan 1 stays, and falls back where its plan is off' -ForEach $script:imapRoutes {
        $pop = New-ImapAppRow -Cells @{ 'POP3 App' = '2026-12-10' }
        $stays = Invoke-ImapSet -Seat (New-ImapSeat -Skus ($Skus + 'EXCHANGESTANDARD') -App $pop -NoMail) -Only $Scenario
        (Get-ImapCard $stays $Tag)[0].Metadata['PlanTargetSku'] | Should -BeExactly 'M365_F1'
        $off = Invoke-ImapSet -Seat (New-ImapSeat -Skus ($Skus + 'EXCHANGESTANDARD') -App $pop -NoMail -Off @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') }) -Only $Scenario
        $card = Get-ImapCard $off $Tag
        $card.Count | Should -Be 1
        $card[0].Metadata['PlanTargetSku'] | Should -BeExactly $F3 -Because 'a full mailbox whose plan is off keeps no POP, so the card names the F3 plan'
    }
}

Describe 'Register item 35: a mailbox reason takes the account off F1' {
    It '<Route> books the F1 move at EUR <F1Amount> where no reason applies (control)' -ForEach $script:imapRoutes {
        $seat = New-NeedSeat -Skus $Skus -Reason None
        @((Get-LoaMailboxNeed -Ctx $seat.Ctx -Tenant $seat.Tenant).Reasons).Count | Should -Be 0
        $run = Invoke-ImapSet -Seat $seat -Only $Scenario
        $card = Get-ImapCard $run $Tag
        $card.Count | Should -Be 1
        $card[0].Metadata['PlanTargetSku'] | Should -BeExactly 'M365_F1'
        Assert-ImapMoney $run $F1Amount
    }
    It '<Route> falls back to the F3 plan at EUR <Amount> where <Why>' -ForEach $script:needRouteReasons {
        $seat = New-NeedSeat -Skus $Skus -Reason $Reason
        @((Get-LoaMailboxNeed -Ctx $seat.Ctx -Tenant $seat.Tenant).Reasons) | Should -Be @($Reason) -Because 'the seat carries this one reason and no other'
        $run = Invoke-ImapSet -Seat $seat -Only $Scenario
        $card = Get-ImapCard $run $Tag
        $card.Count | Should -Be 1
        $card[0].Metadata['PlanTargetSku'] | Should -BeExactly $F3 -Because 'the F3 plan keeps a mailbox'
        $card[0].Text | Should -Not -Match 'no mailbox|\bF1\b'
        Assert-ImapMoney $run $Amount
        @(Get-ImapPackages $run $seat.Ctx.UPN).Count | Should -Be 1
    }
    It '<Route> keeps the F1 move where <Why> and an active Exchange Online Plan 1 stays' -ForEach $script:needRouteReasons {
        $seat = New-NeedSeat -Skus ($Skus + 'EXCHANGESTANDARD') -Reason $Reason
        $run = Invoke-ImapSet -Seat $seat -Only $Scenario
        (Get-ImapCard $run $Tag)[0].Metadata['PlanTargetSku'] | Should -BeExactly 'M365_F1' -Because 'the mailbox stays on the plan that is kept'
    }
    It '<Route> names the F3 plan, at EUR 0, where Exchange Online was not connected' -ForEach $script:imapRoutes {
        $seat = New-NeedSeat -Skus $Skus -Reason None
        $seat.Tenant.ExoConnected = $false
        $run = Invoke-ImapSet -Seat $seat -Only $Scenario
        $card = Get-ImapCard $run $Tag
        $card.Count | Should -Be 1
        $card[0].Metadata['PlanTargetSku'] | Should -BeExactly $F3
        Assert-ImapMoney $run 0
    }
}

Describe 'Finding 10: the archive rescue keeps its own guards' {
    It 'still proposes the move to a plan with Exchange Online Plan 1 beside IMAP use (control)' {
        $archive = @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 60000 }
        $with = Invoke-ImapSet -Seat (New-ImapSeat -Skus 'SPE_E3' -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = '2026-12-10' }) -Set $archive) -Only FRONTLINE
        $without = Invoke-ImapSet -Seat (New-ImapSeat -Skus 'SPE_E3' -App (New-ImapAppRow) -Set $archive) -Only FRONTLINE
        $card = Get-ImapCard $with 'FRONTLINE_RESCUE'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -BeGreaterThan 0
        $card[0].Savings | Should -Be (Get-ImapCard $without 'FRONTLINE_RESCUE')[0].Savings
        $card[0].Text | Should -BeExactly (Get-ImapCard $without 'FRONTLINE_RESCUE')[0].Text
    }
}

Describe 'Finding 10: F3 competes in the archive rescue only where IMAP is not in use' {
    BeforeAll {
        # Conditional Access in scope: the Office 365 E1 route must buy Entra ID P1, so Microsoft 365 F3 is the cheaper target.
        $script:imapRescueSet = @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 60000; CaPolicies = 'Require MFA' }
        $script:imapRescueFree = Invoke-ImapSet -Seat (New-ImapSeat -Skus 'SPE_E3' -App (New-ImapAppRow) -Set $script:imapRescueSet) -Only FRONTLINE
    }
    It 'picks Microsoft 365 F3 without IMAP use (control)' {
        $card = Get-ImapCard $script:imapRescueFree 'FRONTLINE_RESCUE'
        $card.Count | Should -Be 1
        $card[0].Metadata['PlanTargetSku'] | Should -BeExactly 'SPE_F1'
        $card[0].Savings | Should -BeGreaterThan 0
        $card[0].Text | Should -Not -Match 'IMAP'
        $card[0].Metadata.ContainsKey('MailProtocolUnchecked') | Should -BeFalse
    }
    It 'leaves F3 out on dated IMAP use: the card moves to the plan that keeps Exchange Online Plan 1, for less' {
        $run = Invoke-ImapSet -Seat (New-ImapSeat -Skus 'SPE_E3' -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = '2026-12-10' }) -Set $script:imapRescueSet) -Only FRONTLINE
        $card = Get-ImapCard $run 'FRONTLINE_RESCUE'
        $card.Count | Should -Be 1
        $card[0].Metadata['PlanTargetSku'] | Should -BeExactly 'STANDARDPACK'
        $card[0].Savings | Should -BeGreaterThan 0
        $card[0].Savings | Should -BeLessThan (Get-ImapCard $script:imapRescueFree 'FRONTLINE_RESCUE')[0].Savings
    }
    It 'keeps F3 and its amount on a report that is <_>, and says IMAP use could not be checked before the amount' -ForEach 'Unread', 'NoColumn', 'Opaque' {
        $seat = New-ImapUnreadSeat -Skus 'SPE_E3' -Kind $_
        foreach ($name in $script:imapRescueSet.Keys) { $seat.Ctx.$name = $script:imapRescueSet[$name] }
        $card = Get-ImapCard (Invoke-ImapSet -Seat $seat -Only FRONTLINE) 'FRONTLINE_RESCUE'
        $card.Count | Should -Be 1
        $card[0].Metadata['PlanTargetSku'] | Should -BeExactly 'SPE_F1'
        $card[0].Savings | Should -Be (Get-ImapCard $script:imapRescueFree 'FRONTLINE_RESCUE')[0].Savings
        $card[0].Metadata['MailProtocolUnchecked'] | Should -BeExactly $_
        $at = $card[0].Text.IndexOf(' IMAP use could not be checked this run (')
        $at | Should -BeGreaterThan 0
        $at | Should -BeLessThan $card[0].Text.LastIndexOf(' Potential ')
    }
}

Describe 'Finding 10: the held 081 card claims web-only use only where the Microsoft 365 Apps report was read' {
    It 'says "uses web/mobile apps only" with the report (control)' {
        $run = Invoke-ImapSet -Seat (New-ImapSeat -Skus 'STANDARDPACK' -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = '2026-12-10' })) -Only FRONTLINE_DOWNGRADE
        (Get-ImapCard $run 'FRONTLINE_DOWNGRADE')[0].Text | Should -BeLike '* and uses web/mobile apps only, which would otherwise suit a Frontline (F3/F1) plan. *'
    }
    It 'says desktop app use was not measured without it, and stays held' {
        $run = Invoke-ImapSet -Seat (New-ImapSeat -Skus 'STANDARDPACK' -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = '2026-12-10' }) -Without 'M365AppUsageData') -Only FRONTLINE_DOWNGRADE
        $card = Get-ImapCard $run 'FRONTLINE_DOWNGRADE'
        $card.Count | Should -Be 1
        Assert-ImapHeld $card[0] 'STANDARDPACK'
        $card[0].Text | Should -BeLike '* and shows web/mobile use, which may suit a Frontline (F3/F1) plan (desktop app use was not measured this run). *'
        $card[0].Text | Should -Not -Match 'apps only'
    }
}

Describe 'Finding 10: 205 reads the same cell the same way' {
    It 'writes no Kiosk card on <Name> in the IMAP cell (control)' -ForEach $script:imapUsedCells {
        $run = Invoke-ImapSet -Seat (New-ImapSeat -Skus 'EXCHANGESTANDARD' -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = $Value })) -Only EXO_KIOSK
        $run.Recs.Count | Should -Be 0
    }
    It 'books the Kiosk move on a blank or a boolean false (control)' {
        foreach ($value in '', $false) {
            $run = Invoke-ImapSet -Seat (New-ImapSeat -Skus 'EXCHANGESTANDARD' -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = $value })) -Only EXO_KIOSK
            (Get-ImapCard $run 'EXO_KIOSK').Count | Should -Be 1
            Assert-ImapMoney $run '21.24'
        }
    }
    It 'reads <Name> as no use, where the card was withheld before' -ForEach @($script:imapUnusedCells | Where-Object { $_.Value -is [string] -and $_.Value -ne '' }) {
        $run = Invoke-ImapSet -Seat (New-ImapSeat -Skus 'EXCHANGESTANDARD' -App (New-ImapAppRow -Cells @{ 'IMAP4 App' = $Value })) -Only EXO_KIOSK
        (Get-ImapCard $run 'EXO_KIOSK').Count | Should -Be 1
        Assert-ImapMoney $run '21.24'
    }
    It 'the three cards ask one reader, and no card reads the IMAP cell itself' {
        foreach ($file in '080-FrontlinePipeline.ps1', '081-BusinessToFrontline.ps1', '205-ExchangeKiosk.ps1') {
            $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:imapRoot "scenarios\$file"), [ref]$null, [ref]$errors)
            $errors.Count | Should -Be 0
            $calls = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and
                $node.GetCommandName() -in 'Get-LoaMailProtocolReading', 'Get-LoaMailProtocolMoveGate' }, $true))
            $calls.Count | Should -BeGreaterThan 0 -Because "$file asks the shared reader"
            $raw = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.MemberExpressionAst] -and
                $node.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $node.Member.Value -eq 'IMAP4 App' }, $true))
            $raw.Count | Should -Be 0 -Because "$file must not read the cell itself"
        }
    }
}
