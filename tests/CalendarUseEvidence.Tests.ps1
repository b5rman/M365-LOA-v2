using module ..\modules\Classes.psm1

# Audit finding 28: a mailbox used through its calendar (meetings created, meetings interacted with) is not an unused mailbox. The
# Graph email report row carries 'Meeting Created Count' and 'Meeting Interacted Count'; UserContext keeps neither, so five cards that
# book "unused" money fired on a person who lives in the calendar and reads and sends no mail. Stage 1 = the guards: 275 stands down,
# and 030, 040, 050 and 135 (170 beside 050) change their route, ONLY on a positive count. A measured zero and a missing column leave
# each of them where it was. A blank or invalid cell withholds 275's claim and holds a booked card of the other four at EUR 0 (register
# item 5, the two Describes at the end).
#
# HOW THE SEATS ARE BUILT. A raw email report row goes through the real Build-UserContext, the whole scenario set in order, the real
# row, a CSV round trip and the real remediation plan. Synthetic contoso seats, production email thresholds (50 / 500).
#
# Since register item 14 (2026-12-30) card 030's EUR 0 card no longer keeps card 090 down, except where it suggests a shared mailbox,
# where calls were recorded and in the onboarding window. Those rows hold the Teams-free move alone (Assert-CalSwapOnly).
#
# A test marked (control) passes on master 7f627bd: it is there so that the change cannot satisfy the others by removing what must stay.

BeforeDiscovery {
    $script:calCells = @(
        @{ Cell = 0;                     State = 'Measured';    Value = 0L }
        @{ Cell = '0';                   State = 'Measured';    Value = 0L }
        @{ Cell = ' 9 ';                 State = 'Measured';    Value = 9L }
        @{ Cell = '2147483648';          State = 'Measured';    Value = 2147483648L }
        @{ Cell = '';                    State = 'ValueUnread'; Value = $null }
        @{ Cell = '  ';                  State = 'ValueUnread'; Value = $null }
        @{ Cell = $null;                 State = 'ValueUnread'; Value = $null }
        @{ Cell = '-1';                  State = 'ValueUnread'; Value = $null }
        @{ Cell = 'x3';                  State = 'ValueUnread'; Value = $null }
        @{ Cell = '9.0';                 State = 'ValueUnread'; Value = $null }
        @{ Cell = '9223372036854775808'; State = 'ValueUnread'; Value = $null }
    )
    # The calendar shapes that are a positive. Says = what a card must name; the mail columns are all measured zeros.
    $script:calUsed = @(
        @{ Name = 'created only';    Created = 9; Interacted = 0;  Says = '9 meetings created and 0 meeting interactions' }
        @{ Name = 'interacted only'; Created = 0; Interacted = 35; Says = '0 meetings created and 35 meeting interactions' }
        @{ Name = 'both';            Created = 9; Interacted = 35; Says = '9 meetings created and 35 meeting interactions' }
    )
}

BeforeAll {
    foreach ($module in 'Helpers', 'ScenarioEngine', 'UserContext', 'OutputWriter', 'TagDisplay', 'TargetLicense', 'RemediationEngine') {
        Import-Module "$PSScriptRoot\..\modules\$module.psm1" -Force -DisableNameChecking
    }
    $script:calRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:calOldCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
    [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
    $script:calNow = [datetime]::new(2026, 12, 1, 0, 0, 0, [System.DateTimeKind]::Utc)
    $script:calSku = Initialize-SkuData -ScriptRoot $script:calRoot -WarningAction SilentlyContinue 6>$null
    $script:calActions = Import-RemediationActions -Path (Join-Path $script:calRoot 'remediation\RemediationActions.json')
    $script:calScenarios = @(Import-Scenarios -Path (Join-Path $script:calRoot 'scenarios'))
    if ($script:calScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:calScenarios.Count)" }
    $script:calZeroMail = @{ Send = 0; Receive = 0; Read = 0; Created = 0; Interacted = 0 }

    # One seat. -Mail holds the raw report cells by name (a name left out = a column the report lacks; $null = no row). The mail columns
    # default to measured zeros, so a seat says only what its test says.
    function script:New-CalSeat {
        param(
            [string[]]$Skus = @('EXCHANGESTANDARD'),
            [AllowNull()][hashtable]$Mail = $script:calZeroMail,
            [ValidateSet('recent', 'dormant', 'never')][string]$Arm = 'recent',
            [string]$Forward = '',
            [string]$Verdict = '',
            [switch]$NoActiveRow, [switch]$TeamsWeb, [switch]$OdSync, [switch]$BigMailbox, [int]$MailboxMB = 10,
            [int]$AccountAgeDays = 0,
            [string]$Upn = 'seat@contoso.com',
            [switch]$LitigationHold
        )
        $thresholds = @{ ExchangeLow = 50; ExchangeHigh = 500; TeamsLow = 20; TeamsHigh = 200; OneDriveLow = 10; OneDriveHigh = 100; SharePointLow = 10; SharePointHigh = 100; InactiveSignInDays = 30 }
        $inventory = @{
            LkpUserObj = @{}; UserLicenseMap = @{}; UserDisabledPlansMap = @{}; LkpSignIn = @{}; SignInDataLoaded = $true; MailboxSweepLoaded = $true
            LkpMailboxType = @{}; LkpLitigationHold = @{}; LkpArchiveStatus = @{}; LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpRecipientType = @{}; RecipientSweepLoaded = $true; LkpArchiveSizeMB = @{}; LkpCrossPremisesArchive = @{}; LkpSmtpToUpn = @{}; LkpRecipientArchiveStatus = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        $created = if ($AccountAgeDays -gt 0) { $script:calNow.AddDays(-$AccountAgeDays).ToString('yyyy-MM-ddTHH:mm:ssZ') } else { '2020-01-15T00:00:00Z' }
        $inventory.LkpUserObj[$Upn] = [pscustomobject]@{ DisplayName = $Upn; Department = 'Sales'; UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = $created }
        $inventory.UserLicenseMap[$Upn] = $Skus -join '; '
        $inventory.UserDisabledPlansMap[$Upn] = @()
        $inventory.LkpMailboxType[$Upn] = 'UserMailbox'
        $inventory.LkpRecipientType[$Upn] = 'UserMailbox'
        $inventory.LkpArchiveStatus[$Upn] = 'None'; $inventory.LkpRecipientArchiveStatus[$Upn] = 'None'
        if ($Forward) { $inventory.LkpForwardingTarget[$Upn] = $Forward; $inventory.LkpDeliverAndForward[$Upn] = $false }
        if ($LitigationHold) { $inventory.LkpLitigationHold[$Upn] = $true }
        if ($Arm -ne 'never') {
            $signIn = $script:calNow.AddDays($(if ($Arm -eq 'dormant') { -100 } else { -10 })).ToString('yyyy-MM-ddTHH:mm:ssZ')
            $inventory.LkpSignIn[$Upn] = @{ lastSignInDateTime = $signIn; lastNonInteractiveSignInDateTime = $signIn }
        }
        $lookups = @{ ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        if (-not $NoActiveRow) { $lookups.ActiveUser[$Upn] = [pscustomobject]@{ 'User Principal Name' = $Upn; 'Is Deleted' = 'False' } }
        if ($null -ne $Mail) {
            $row = [ordered]@{ 'User Principal Name' = $Upn }
            $columns = [ordered]@{ Send = 'Send Count'; Receive = 'Receive Count'; Read = 'Read Count'; Created = 'Meeting Created Count'; Interacted = 'Meeting Interacted Count' }
            foreach ($name in $columns.Keys) { if ($Mail.ContainsKey($name)) { $row[$columns[$name]] = $Mail[$name] } }
            $lookups.Email[$Upn] = [pscustomobject]$row
        }
        $mailboxBytes = if ($BigMailbox) { [int64]12GB } else { [int64]$MailboxMB * 1MB }
        $lookups.Mailbox[$Upn] = [pscustomobject]@{ 'Storage Used (Byte)' = $mailboxBytes; 'Item Count' = 10; 'Has Archive' = 'False' }
        if ($TeamsWeb) { $lookups.TeamsDevice[$Upn] = [pscustomobject]@{ 'User Principal Name' = $Upn; 'Used Web' = 'Yes' } }
        if ($OdSync) { $lookups.OneDrive[$Upn] = [pscustomobject]@{ 'User Principal Name' = $Upn; 'Viewed Or Edited File Count' = 0; 'Synced File Count' = 5; 'Shared Internally File Count' = 0; 'Shared Externally File Count' = 0 } }
        $tenant = @{
            SkuData = $script:calSku; ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; Lookups = $lookups; ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true
            TenantFamily = 'Enterprise'; ManagedDevicesLoaded = $true
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
        }
        $context = Build-UserContext -UPN $Upn -Lookups $lookups -SkuInventoryData $inventory -SkuData $script:calSku -Thresholds $thresholds -Now $script:calNow `
            -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
            -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
        if ($null -eq $context) { throw 'Build-UserContext returned no context' }
        $context.CaPolicies = ''; $context.RiskPolicies = ''; $context.MdoPolicyCoverage = ''; $context.MdoCoverageNonBuiltIn = $false
        if ($Verdict) { $context.NiSignatureVerdict = $Verdict }
        # The seat is what it says it is, or the test fails here.
        if ([bool]$context.IsDormant -ne ($Arm -eq 'dormant')) { throw "the seat is not on the $Arm arm -- IsDormant reads $($context.IsDormant)" }
        if ($Forward -and [string]::IsNullOrWhiteSpace($context.ForwardingTarget)) { throw 'the forward did not reach the context' }
        return @{ Ctx = $context; Tenant = $tenant; Inventory = $inventory }
    }
    # The whole scenario set in order, then the real row. A scenario that threw would read as "no card".
    function script:Invoke-CalSet {
        param($Seat)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:calScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        return @{ Seat = $Seat; Recs = $recs; Row = $row }
    }
    function script:Get-CalCard { param($Run, [string]$Tag) return @($Run.Recs | Where-Object { $_.Tag -eq $Tag }) }
    # One card on its own, beside prior cards given as tag -> saving.
    function script:Invoke-CalScenario {
        param([string]$File, $Seat, [hashtable]$Prior = @{})
        $definition = & (Join-Path $script:calRoot "scenarios\$File")
        $results = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($tag in $Prior.Keys) {
            $rec = [Recommendation]::new(); $rec.Tag = $tag; $rec.Savings = [decimal]$Prior[$tag]; $rec.Tier = 2; $rec.Confidence = 'Review'; $rec.Text = 'prior'
            $results[$tag] = [System.Collections.Generic.List[Recommendation]]::new(); $results[$tag].Add($rec)
        }
        return @(& $definition.Evaluate $Seat.Ctx $results $Seat.Tenant | Where-Object { $null -ne $_ })
    }
    function script:Get-CalTags { param($Run) return @($Run.Recs | ForEach-Object { $_.Tag }) }
    # The packages of a run: action -> accounts in it, from the exported CSV text.
    function script:Get-CalPackages {
        param([object[]]$Runs)
        $csv = @($Runs | ForEach-Object { $_.Row } | ConvertTo-Csv | ConvertFrom-Csv)
        $plan = Build-RemediationPlan -UserRows $csv -ActionData $script:calActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:calSku
        $map = @{}
        foreach ($phase in @($plan.Phases)) { foreach ($package in @($phase.Packages)) { $map[$package.Action] = @($package.Users | ForEach-Object { $_.UPN }) } }
        return $map
    }
    # What the exported row says after the CSV round trip.
    function script:Get-CalCsvRow { param($Run) return @($Run.Row | ConvertTo-Csv | ConvertFrom-Csv)[0] }
    function script:Assert-CalMoney {
        param($Value, [decimal]$Amount, [string]$Because)
        $Value | Should -BeOfType ([decimal]) -Because $Because
        $Value | Should -Be $Amount -Because $Because
    }
    function script:Get-CalRowMoney { param($Run) return $Run.Row.'Estimated Annual Savings (EUR)' }
    # Register item 14 (owner decision 2026-12-30): 030's EUR 0 card for an account in use keeps the account, so card 090's move to the
    # suite without Teams books beside it. It is the only saving on the row, and the account is in that card's package and no other.
    function script:Assert-CalSwapOnly {
        param($Run, [decimal]$Amount = 93.48d)
        $card = @(Get-CalCard $Run 'NEVER_SIGNED_IN')
        $card.Count | Should -Be 1
        Assert-CalMoney $card[0].Savings 0 'card 030 itself books nothing'
        $card[0].Metadata['AccountInUse'] | Should -BeTrue
        @($Run.Recs | Where-Object { $_.Savings -gt 0 } | ForEach-Object { $_.Tag }) | Should -Be @('TEAMS_UNBUNDLING') -Because 'no other card books'
        Assert-CalMoney (Get-CalRowMoney $Run) $Amount 'the row'
        $packages = Get-CalPackages $Run
        @($packages.Keys | Where-Object { $packages[$_] -contains $Run.Seat.Ctx.UPN }) | Should -Be @('Swap to Teams-free suite (EEA)')
    }
}

AfterAll {
    if ($script:calOldCulture) { [System.Threading.Thread]::CurrentThread.CurrentCulture = $script:calOldCulture }
}

Describe 'Finding 28 calendar evidence: what one email report row says' {
    It 'reads <Cell> as <State>, from an object and from a dictionary, in either column' -ForEach $script:calCells {
        foreach ($column in 'Meeting Created Count', 'Meeting Interacted Count') {
            $other = if ($column -eq 'Meeting Created Count') { 'Meeting Interacted Count' } else { 'Meeting Created Count' }
            $table = @{ $column = $Cell; $other = 0 }
            foreach ($row in [pscustomobject]$table, $table) {
                $reading = Get-LoaCalendarUseReading -Ctx ([pscustomobject]@{ Email = $row; MissingDataSources = @() })
                $own = if ($column -eq 'Meeting Created Count') { $reading.Created } else { $reading.Interacted }
                $own.State | Should -BeExactly $State
                if ($null -eq $Value) { $own.Value | Should -BeNullOrEmpty } else { $own.Value | Should -BeOfType ([long]); $own.Value | Should -Be $Value }
                $reading.Used | Should -BeExactly ($null -ne $Value -and $Value -gt 0)
                $reading.State | Should -BeExactly $(if ($Value -gt 0) { 'Used' } elseif ($State -eq 'ValueUnread') { 'ValueUnread' } else { 'Measured' })
            }
        }
    }
    It 'a positive in either column is use, whatever the other cell holds' {
        foreach ($other in '', 'x', -1, 0, 5) {
            foreach ($pair in @{ 'Meeting Created Count' = 3; 'Meeting Interacted Count' = $other }, @{ 'Meeting Created Count' = $other; 'Meeting Interacted Count' = 3 }) {
                (Get-LoaCalendarUseReading -Ctx ([pscustomobject]@{ Email = [pscustomobject]$pair; MissingDataSources = @() })).State | Should -BeExactly 'Used'
            }
        }
        $missing = Get-LoaCalendarUseReading -Ctx ([pscustomobject]@{ Email = [pscustomobject]@{ 'Meeting Interacted Count' = 35 }; MissingDataSources = @() })
        $missing.State | Should -BeExactly 'Used' -Because 'a surviving positive proves use beside a missing column'
        $missing.Created.State | Should -BeExactly 'ColumnAbsent'
    }
    It 'ranks the states: an unreadable cell beats a missing column, a missing column beats a measured zero' {
        $of = { param($row) (Get-LoaCalendarUseReading -Ctx ([pscustomobject]@{ Email = [pscustomobject]$row; MissingDataSources = @() })).State }
        & $of @{ 'Meeting Created Count' = ''; 'Meeting Interacted Count' = 0 } | Should -BeExactly 'ValueUnread'
        & $of @{ 'Meeting Interacted Count' = '' } | Should -BeExactly 'ValueUnread'
        & $of @{ 'Meeting Created Count' = 0 } | Should -BeExactly 'ColumnAbsent'
        & $of @{ 'Meeting Interacted Count' = 0 } | Should -BeExactly 'ColumnAbsent'
        & $of @{ 'User Principal Name' = 'seat@contoso.com' } | Should -BeExactly 'ColumnAbsent'
        & $of @{ 'Meeting Created Count' = 0; 'Meeting Interacted Count' = 0 } | Should -BeExactly 'Measured'
    }
    It 'an absent row is no zero and no use, whether the row or the marker says so, and a null context never throws' {
        $zero = [pscustomobject]@{ 'Meeting Created Count' = 0; 'Meeting Interacted Count' = 0 }
        foreach ($context in $null, [pscustomobject]@{ Email = $null }, [pscustomobject]@{ Email = $zero; MissingDataSources = @('EmailActivity') }) {
            $reading = Get-LoaCalendarUseReading -Ctx $context
            $reading.State | Should -BeExactly 'RowAbsent'
            $reading.Used | Should -BeFalse
        }
    }
    It 'reads the raw cell: the context counters read a blank as 0 and cannot tell it from a measured zero' {
        $seat = New-CalSeat -Mail @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = 0 }
        $seat.Ctx.EmailTotal | Should -Be 0
        (Get-LoaCalendarUseReading -Ctx $seat.Ctx).Created.State | Should -BeExactly 'ValueUnread'
    }
    It 'names only the counts that were measured, a measured zero included' {
        $of = { param($row) Get-LoaCalendarUsePhrase -Reading (Get-LoaCalendarUseReading -Ctx ([pscustomobject]@{ Email = [pscustomobject]$row; MissingDataSources = @() })) }
        & $of @{ 'Meeting Created Count' = 1; 'Meeting Interacted Count' = 1 } | Should -BeExactly '1 meeting created and 1 meeting interaction'
        & $of @{ 'Meeting Created Count' = 2; 'Meeting Interacted Count' = '' } | Should -BeExactly '2 meetings created'
        & $of @{ 'Meeting Interacted Count' = 7 } | Should -BeExactly '7 meeting interactions'
        & $of @{ 'Meeting Created Count' = 0; 'Meeting Interacted Count' = 7 } | Should -BeExactly '0 meetings created and 7 meeting interactions'
        & $of @{ 'User Principal Name' = 'seat@contoso.com' } | Should -BeExactly ''
    }
    It '(control) the mail reader is unchanged: it still reads its three columns from the same row' {
        $reading = Get-LoaMailCountReading -Ctx ([pscustomobject]@{ Email = [pscustomobject]@{ 'Send Count' = 0; 'Receive Count' = ''; 'Meeting Created Count' = 9 }; MissingDataSources = @() })
        $reading.Send.State | Should -BeExactly 'Measured'
        $reading.Receive.State | Should -BeExactly 'ValueUnread'
        $reading.Read.State | Should -BeExactly 'ColumnAbsent'
    }
    It '(control) Build-UserContext keeps EmailTotal as send plus receive and the intensity as it was, whatever the calendar says' {
        $seat = New-CalSeat -Mail @{ Send = 2; Receive = 3; Read = 0; Created = 90; Interacted = 350 }
        $seat.Ctx.EmailTotal | Should -Be 5
        $seat.Ctx.EmailIntensity | Should -BeExactly 'Low'
        (New-CalSeat -Mail $script:calZeroMail).Ctx.EmailTotal | Should -Be 0
    }
}

Describe 'Finding 28 card 275: the standalone mailbox with no mail and a calendar' {
    # The seat has no Active User report row, which is how 050 leaves a zero-activity standalone mailbox to 275 in the whole set.
    It '(control) a measured-zero twin is booked as before: Tier 1, the whole plan, the whole set' {
        $run = Invoke-CalSet (New-CalSeat -NoActiveRow)
        $card = Get-CalCard $run 'EXO_SHELFWARE'
        $card.Count | Should -Be 1
        Assert-CalMoney $card[0].Savings 42 '275'
        $card[0].Tier | Should -Be 1
        Assert-CalMoney (Get-CalRowMoney $run) 42 'the row'
        $card[0].Text | Should -Not -Match 'calendar' -Because 'a fully measured feed has nothing to disclose'
    }
    It '<Name>: the card stands down in the whole set and the row books nothing' -ForEach $script:calUsed {
        $run = Invoke-CalSet (New-CalSeat -NoActiveRow -Mail @{ Send = 0; Receive = 0; Read = 0; Created = $Created; Interacted = $Interacted })
        (Get-CalCard $run 'EXO_SHELFWARE').Count | Should -Be 0
        Assert-CalMoney (Get-CalRowMoney $run) 0 'the row'
        "$($run.Row.'Savings Breakdown')" | Should -Not -Match 'EXO_SHELFWARE'
        @(Invoke-Scenarios -Scenarios @($script:calScenarios | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' }) -Context $run.Seat.Ctx -TenantContext $run.Seat.Tenant).Count | Should -Be 0
    }
    It 'a blank or invalid cell on a present column withholds the claim from that seat only: <Cell> in <Column>' -ForEach @(
        @{ Cell = '';    Column = 'Created' }, @{ Cell = '';    Column = 'Interacted' }
        @{ Cell = 'x3';  Column = 'Created' }, @{ Cell = '-1';  Column = 'Interacted' }
        @{ Cell = $null; Column = 'Created' }, @{ Cell = '1.0'; Column = 'Interacted' }
    ) {
        $mail = @{ Send = 0; Receive = 0; Read = 0; Created = 0; Interacted = 0 }; $mail[$Column] = $Cell
        $unread = Invoke-CalSet (New-CalSeat -NoActiveRow -Upn 'unread@contoso.com' -Mail $mail)
        $zero = Invoke-CalSet (New-CalSeat -NoActiveRow -Upn 'measured@contoso.com')
        (Get-CalCard $unread 'EXO_SHELFWARE').Count | Should -Be 0
        Assert-CalMoney (Get-CalRowMoney $unread) 0 'the unreadable seat'
        Assert-CalMoney (Get-CalRowMoney $zero) 42 'the measured seat in the same feed'
        (Get-CalCard $zero 'EXO_SHELFWARE').Count | Should -Be 1
    }
    It 'an unreadable cell beside a missing column still withholds' {
        $run = Invoke-CalSet (New-CalSeat -NoActiveRow -Mail @{ Send = 0; Receive = 0; Read = 0; Created = '' })
        (Get-CalCard $run 'EXO_SHELFWARE').Count | Should -Be 0
    }
    It 'a missing <Missing> column keeps the booking and says so, on every seat of the feed' -ForEach @(
        @{ Missing = 'Created';    Mail = @{ Send = 0; Receive = 0; Read = 0; Interacted = 0 } }
        @{ Missing = 'Interacted'; Mail = @{ Send = 0; Receive = 0; Read = 0; Created = 0 } }
        @{ Missing = 'both';       Mail = @{ Send = 0; Receive = 0; Read = 0 } }
    ) {
        foreach ($upn in 'one@contoso.com', 'two@contoso.com') {
            $run = Invoke-CalSet (New-CalSeat -NoActiveRow -Upn $upn -Mail $Mail)
            $card = Get-CalCard $run 'EXO_SHELFWARE'
            $card.Count | Should -Be 1 -Because 'a column the report lacks for every account is not withheld feed-wide'
            Assert-CalMoney $card[0].Savings 42 '275'
            Assert-CalMoney (Get-CalRowMoney $run) 42 'the row'
            $card[0].Tier | Should -Be 1
            ([regex]::Matches($card[0].Text, 'Calendar use of this mailbox could not be checked: the email activity report lacks a meeting count column\.')).Count | Should -Be 1
            $card[0].Text | Should -Match 'Calendar use of this mailbox could not be checked[^.]*\. (Potential annual savings|Removing)|Calendar use of this mailbox could not be checked[^.]*\.( Potential annual savings: \S+)$' -Because 'the money sentence stays last'
        }
    }
    It 'a card that books nothing still says the calendar was not checked: an archive that holds the license prints the same unused-mailbox text' {
        $seat = New-CalSeat -NoActiveRow -Mail @{ Send = 0; Receive = 0; Read = 0 }
        $seat.Ctx.HasArchiveMailbox = $true
        $card = @(Invoke-CalScenario '275-StandaloneExoShelfware.ps1' $seat)
        $card.Count | Should -Be 1
        Assert-CalMoney $card[0].Savings 0 'held by the archive'
        $card[0].Tier | Should -Be 2
        $card[0].Text | Should -Match 'zero email activity'
        $card[0].Text | Should -Match ([regex]::Escape('Calendar use of this mailbox could not be checked: the email activity report lacks a meeting count column.'))
    }
    It 'a missing column beside the surviving positive still stands the card down: <Missing>' -ForEach @(
        @{ Missing = 'Created';    Mail = @{ Send = 0; Receive = 0; Read = 0; Interacted = 35 } }
        @{ Missing = 'Interacted'; Mail = @{ Send = 0; Receive = 0; Read = 0; Created = 9 } }
    ) {
        $run = Invoke-CalSet (New-CalSeat -NoActiveRow -Mail $Mail)
        (Get-CalCard $run 'EXO_SHELFWARE').Count | Should -Be 0
        Assert-CalMoney (Get-CalRowMoney $run) 0 'the row'
    }
    It '(control) a report row the account has none of keeps today booking, with nothing to disclose' {
        $run = Invoke-CalSet (New-CalSeat -NoActiveRow -Mail $null)
        $card = Get-CalCard $run 'EXO_SHELFWARE'
        $card.Count | Should -Be 1
        Assert-CalMoney $card[0].Savings 42 '275'
        $card[0].Text | Should -Not -Match 'Calendar use'
    }
    It '(control) one mail read stands the card down with a measured-zero calendar' {
        $run = Invoke-CalSet (New-CalSeat -NoActiveRow -Mail @{ Send = 0; Receive = 0; Read = 1; Created = 0; Interacted = 0 })
        (Get-CalCard $run 'EXO_SHELFWARE').Count | Should -Be 0
    }
    It 'a mixed feed keeps the seat that earns: the calendar seat loses the shelfware card and the measured seat keeps it' {
        $runs = @(
            Invoke-CalSet (New-CalSeat -NoActiveRow -Upn 'cal@contoso.com' -Mail @{ Send = 0; Receive = 0; Read = 0; Created = 9; Interacted = 35 })
            Invoke-CalSet (New-CalSeat -NoActiveRow -Upn 'zero@contoso.com')
        )
        $csv = @($runs | ForEach-Object { $_.Row } | ConvertTo-Csv | ConvertFrom-Csv)
        @($csv | Where-Object { $_.'All Tags' -match 'EXO_SHELFWARE' } | ForEach-Object { $_.'User Principal Name' }) | Should -Be @('zero@contoso.com')
    }
}

Describe 'Card 091: the standalone Teams license with no Teams activity and a calendar (owner decision 2026-12-30)' {
    # The card books the license on "no use of the bundled Exchange Online Kiosk mailbox". Desktop apps are the use that keeps 050 off
    # the seat and that 091 does not count, so the measured-zero twin books. No seat here carries card 030; those beside it are in
    # tests/HoldWaitingRemovalStandDown.Tests.ps1.
    BeforeAll {
        function script:Invoke-CalTeams {
            param([AllowNull()][hashtable]$Mail = $script:calZeroMail, [switch]$CalendarOnly, [string]$Upn = 'seat@contoso.com')
            $seat = New-CalSeat -Skus @('Microsoft_Teams_EEA_New') -Mail $Mail -Upn $Upn
            if (-not $CalendarOnly) { $seat.Ctx.UsesDesktop = $true; $seat.Ctx.HasAnyActivity = $true }
            $run = Invoke-CalSet $seat
            (Get-CalCard $run 'NEVER_SIGNED_IN').Count | Should -Be 0 -Because 'these are the accounts without card 030'
            return $run
        }
        function script:Assert-CalTeamsBooked {
            param($Run)
            $card = @(Get-CalCard $Run 'TEAMS_STANDALONE_SHELFWARE')
            $card.Count | Should -Be 1
            Assert-CalMoney $card[0].Savings 88.80d '091'
            $card[0].Tier | Should -Be 1
            Assert-CalMoney (Get-CalRowMoney $Run) 88.80d 'the row'
        }
        function script:Assert-CalTeamsDown {
            param($Run)
            (Get-CalCard $Run 'TEAMS_STANDALONE_SHELFWARE').Count | Should -Be 0
            Assert-CalMoney (Get-CalRowMoney $Run) 0 'the row'
        }
    }
    It '(control) a measured-zero calendar is booked as before' {
        Assert-CalTeamsBooked (Invoke-CalTeams)
    }
    It '<Name>: the card stands down in the whole set and the row books nothing' -ForEach $script:calUsed {
        $mail = @{ Send = 0; Receive = 0; Read = 0; Created = $Created; Interacted = $Interacted }
        Assert-CalTeamsDown (Invoke-CalTeams -Mail $mail)
        Assert-CalTeamsDown (Invoke-CalTeams -Mail $mail -CalendarOnly)
    }
    It 'a blank or invalid cell on a present column withholds the claim: <Cell> in <Column>' -ForEach @(
        @{ Cell = '';    Column = 'Created' }, @{ Cell = '';    Column = 'Interacted' }
        @{ Cell = 'x3';  Column = 'Created' }, @{ Cell = $null; Column = 'Interacted' }
    ) {
        $mail = $script:calZeroMail.Clone(); $mail[$Column] = $Cell
        Assert-CalTeamsDown (Invoke-CalTeams -Mail $mail -Upn 'unread@contoso.com')
    }
    It 'a positive count beside a missing column still stands the card down' {
        Assert-CalTeamsDown (Invoke-CalTeams -Mail @{ Send = 0; Receive = 0; Read = 0; Interacted = 35 })
    }
    It '(control) <Why> keeps the booking: nothing says the calendar was used' -ForEach @(
        @{ Why = 'a report without the meeting columns'; Mail = @{ Send = 0; Receive = 0; Read = 0 } }
        @{ Why = 'an account without a report row';      Mail = $null }
    ) {
        Assert-CalTeamsBooked (Invoke-CalTeams -Mail $Mail)
    }
    It '(control) calendar use beside mail keeps the EUR 0 review card, which already says the bundled mailbox shows activity' {
        $run = Invoke-CalTeams -Mail @{ Send = 0; Receive = 30; Read = 0; Created = 9; Interacted = 35 }
        $card = @(Get-CalCard $run 'TEAMS_STANDALONE_SHELFWARE')
        $card.Count | Should -Be 1
        Assert-CalMoney $card[0].Savings 0 '091'
        $card[0].Tier | Should -Be 2
        $card[0].Text | Should -Match 'the bundled Exchange Online Kiosk mailbox, Office for the Web, SharePoint, or OneDrive shows activity'
        Assert-CalMoney (Get-CalRowMoney $run) 0 'the row'
    }
}

Describe 'Finding 28 card 040: the dormant account with no mail and a calendar' {
    It '(control) the priced shared-mailbox conversion of a received-mail account is the same card, price and package beside a calendar: <Name>' -ForEach $script:calUsed {
        $base = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -MailboxMB 200 -Mail @{ Send = 0; Receive = 150; Read = 0; Created = 0; Interacted = 0 })
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -MailboxMB 200 -Mail @{ Send = 0; Receive = 150; Read = 0; Created = $Created; Interacted = $Interacted })
        (Get-CalTags $base) | Should -Be @('SHARED_MBX_CANDIDATE')
        (Get-CalTags $run) | Should -Be @('SHARED_MBX_CANDIDATE')
        $card = (Get-CalCard $run 'SHARED_MBX_CANDIDATE')[0]
        Assert-CalMoney $card.Savings 330.96d 'the conversion'
        $card.Tier | Should -Be 1
        Assert-CalMoney (Get-CalRowMoney $run) 330.96d 'the row'
        (Get-CalPackages $run).Keys | Should -Contain 'Convert to shared mailboxes'
        (Get-CalPackages $base).Keys | Should -Contain 'Convert to shared mailboxes'
    }
    It '(control) a measured-zero twin is DORMANT, Tier 1, the whole annual cost' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant)
        $card = Get-CalCard $run 'DORMANT'
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 1
        Assert-CalMoney $card[0].Savings 330.96d 'DORMANT'
        Assert-CalMoney (Get-CalRowMoney $run) 330.96d 'the row'
        $card[0].Text | Should -Match 'record no last-activity date for any workload'
    }
    It '<Name>: STALE_SIGNIN at Tier 2, Review, EUR 0, marked, and no DORMANT, in the row and the CSV' -ForEach $script:calUsed {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Mail @{ Send = 0; Receive = 0; Read = 0; Created = $Created; Interacted = $Interacted })
        (Get-CalCard $run 'DORMANT').Count | Should -Be 0
        $card = Get-CalCard $run 'STALE_SIGNIN'
        $card.Count | Should -Be 1
        Assert-CalMoney $card[0].Savings 0 'STALE_SIGNIN'
        $card[0].Tier | Should -Be 2
        $card[0].Confidence | Should -BeExactly 'Review'
        $card[0].Metadata['RemediationIneligible'] | Should -BeTrue -Because 'the calendar is the one signal that opens the branch'
        $card[0].Text | Should -Match ([regex]::Escape("calendar activity ($Says recorded)"))
        $card[0].Text | Should -Not -Match 'record no last-activity date'
        "$($run.Row.'Savings Breakdown')" | Should -Not -Match 'DORMANT'
        (Get-CalCsvRow $run).'Remediation Ineligible Tags' | Should -Match 'STALE_SIGNIN'
        (Get-CalCsvRow $run).'All Tags' | Should -Match 'STALE_SIGNIN'
    }
    It 'a mixed row keeps its unrelated claim beside the calendar: the E3 swap books, the whole-account removal does not' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Mail @{ Send = 0; Receive = 0; Read = 0; Created = 9; Interacted = 35 })
        "$($run.Row.'Savings Breakdown')" | Should -BeExactly 'TEAMS_UNBUNDLING=93.48'
        Assert-CalMoney (Get-CalRowMoney $run) 93.48d 'the row'
    }
    It '(control) the unmarked mail-read twin is STALE_SIGNIN too and keeps its routing' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Mail @{ Send = 0; Receive = 0; Read = 4; Created = 0; Interacted = 0 })
        $card = Get-CalCard $run 'STALE_SIGNIN'
        $card.Count | Should -Be 1
        $card[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        (Get-CalCard $run 'DORMANT').Count | Should -Be 0
    }
    It 'no automation reading books the whole account beside the calendar: <Name>' -ForEach $script:calUsed {
        $mail = @{ Send = 0; Receive = 0; Read = 0; Created = $Created; Interacted = $Interacted }
        $zero = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Verdict 'Automation')
        $cal = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Verdict 'Automation' -Mail $mail)
        (Get-CalCard $cal 'AUTOMATION_ACCOUNT').Count | Should -Be 0
        (Get-CalCard $cal 'STALE_SIGNIN').Count | Should -Be 1
        "$($cal.Row.'Savings Breakdown')" | Should -Not -Match 'AUTOMATION_ACCOUNT|DORMANT'
        $cal.Row.'Estimated Annual Savings (EUR)' | Should -BeLessThan 330.96d
        (Get-CalTags $zero) | Should -Not -Contain 'STALE_SIGNIN'
    }
    It 'a service-pattern account is not booked as an automation account beside a calendar' {
        $mail = @{ Send = 0; Receive = 0; Read = 0; Created = 9; Interacted = 0 }
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Upn 'svc_scan@contoso.com' -Mail $mail)
        (Get-CalTags $run) | Should -Not -Contain 'AUTOMATION_ACCOUNT'
        (Get-CalTags $run) | Should -Not -Contain 'DORMANT'
        (Get-CalTags (Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Upn 'svc_scan@contoso.com'))) | Should -Contain 'AUTOMATION_ACCOUNT'
    }
    # A blank or invalid meeting cell is not in this list: it holds the card (register item 5, the last Describe of this file).
    It '(control) a measured zero, a missing column beside a measured zero and a missing row change nothing: <Name>' -ForEach @(
        @{ Name = 'measured zero';        Mail = @{ Send = 0; Receive = 0; Read = 0; Created = 0;    Interacted = 0 } }
        @{ Name = 'created missing';      Mail = @{ Send = 0; Receive = 0; Read = 0; Interacted = 0 } }
        @{ Name = 'interacted missing';   Mail = @{ Send = 0; Receive = 0; Read = 0; Created = 0 } }
        @{ Name = 'both missing';         Mail = @{ Send = 0; Receive = 0; Read = 0 } }
        @{ Name = 'no row';               Mail = $null }
    ) {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Mail $Mail)
        (Get-CalCard $run 'DORMANT').Count | Should -Be 1
        Assert-CalMoney (Get-CalRowMoney $run) 330.96d 'the row'
        (Get-CalCard $run 'STALE_SIGNIN').Count | Should -Be 0
    }
    It 'a missing column beside the surviving positive routes like the positive: <Name>' -ForEach @(
        @{ Name = 'created missing';    Mail = @{ Send = 0; Receive = 0; Read = 0; Interacted = 35 } }
        @{ Name = 'interacted missing'; Mail = @{ Send = 0; Receive = 0; Read = 0; Created = 9 } }
        @{ Name = 'a blank beside a positive'; Mail = @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = 35 } }
    ) {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Mail $Mail)
        (Get-CalCard $run 'DORMANT').Count | Should -Be 0
        (Get-CalCard $run 'STALE_SIGNIN').Count | Should -Be 1
    }
    It 'a calendar card alone is in no review package; the unmarked mail-read twin is' {
        # Exchange Plan 1 alone, dormant: no other card fires, so the single claim is the one under test.
        $cal = Invoke-CalSet (New-CalSeat -Arm dormant -Upn 'calendar@contoso.com' -Mail @{ Send = 0; Receive = 0; Read = 0; Created = 9; Interacted = 35 })
        $read = Invoke-CalSet (New-CalSeat -Arm dormant -Upn 'reader@contoso.com' -Mail @{ Send = 0; Receive = 0; Read = 4; Created = 0; Interacted = 0 })
        (Get-CalTags $cal) | Should -Contain 'STALE_SIGNIN'
        (Get-CalTags $read) | Should -Contain 'STALE_SIGNIN'
        $both = Get-CalPackages @($cal, $read)
        $reviewPackage = 'Review stale sign-in accounts'
        $both.Keys | Should -Contain $reviewPackage
        $both[$reviewPackage] | Should -Be @('reader@contoso.com')
        (Get-CalPackages $cal).Keys | Should -Not -Contain $reviewPackage
        @((Get-CalPackages $cal).Values | ForEach-Object { $_ }) | Should -Not -Contain 'calendar@contoso.com'
    }
}

Describe 'Finding 28 card 030: the account with no sign-in on record and a calendar' {
    It '(control) the priced shared-mailbox conversion of a received-mail account is the same card, price and package beside a calendar: <Name>' -ForEach $script:calUsed {
        $base = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -MailboxMB 200 -Mail @{ Send = 0; Receive = 150; Read = 0; Created = 0; Interacted = 0 })
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -MailboxMB 200 -Mail @{ Send = 0; Receive = 150; Read = 0; Created = $Created; Interacted = $Interacted })
        (Get-CalTags $base) | Should -Be @('SHARED_MBX_CANDIDATE')
        (Get-CalTags $run) | Should -Be @('SHARED_MBX_CANDIDATE')
        $card = (Get-CalCard $run 'SHARED_MBX_CANDIDATE')[0]
        Assert-CalMoney $card.Savings 330.96d 'the conversion'
        $card.Tier | Should -Be 1
        Assert-CalMoney (Get-CalRowMoney $run) 330.96d 'the row'
        (Get-CalPackages $run).Keys | Should -Contain 'Convert to shared mailboxes'
        (Get-CalPackages $base).Keys | Should -Contain 'Convert to shared mailboxes'
    }
    It '(control) a measured-zero twin is NEVER_SIGNED_IN, Tier 1, the whole annual cost' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never)
        $card = Get-CalCard $run 'NEVER_SIGNED_IN'
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 1
        Assert-CalMoney $card[0].Savings 330.96d 'NEVER_SIGNED_IN'
        Assert-CalMoney (Get-CalRowMoney $run) 330.96d 'the row'
    }
    It '<Name>: the activity card at Tier 2, Review, EUR 0, marked, naming the calendar' -ForEach $script:calUsed {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Mail @{ Send = 0; Receive = 0; Read = 0; Created = $Created; Interacted = $Interacted })
        $card = Get-CalCard $run 'NEVER_SIGNED_IN'
        $card.Count | Should -Be 1
        Assert-CalMoney $card[0].Savings 0 'NEVER_SIGNED_IN'
        $card[0].Tier | Should -Be 2
        $card[0].Confidence | Should -BeExactly 'Review'
        $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $card[0].Text | Should -Match ([regex]::Escape("yet activity was detected in the last 90 days (calendar activity: $Says)"))
        $card[0].Text | Should -Not -Match 'genuinely never signed in'
        Assert-CalSwapOnly $run
        (Get-CalCsvRow $run).'Remediation Ineligible Tags' | Should -Match 'NEVER_SIGNED_IN'
        (Get-CalPackages $run).Keys | Should -Not -Contain 'Reclaim never-used licenses'
    }
    It 'beside an automation reading the whole account is not booked: <Name>' -ForEach $script:calUsed {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Verdict 'Automation' -Mail @{ Send = 0; Receive = 0; Read = 0; Created = $Created; Interacted = $Interacted })
        (Get-CalTags $run) | Should -Not -Contain 'AUTOMATION_ACCOUNT'
        Assert-CalSwapOnly $run
        (Get-CalCard $run 'NEVER_SIGNED_IN').Count | Should -Be 1
    }
    It '(control) a verdict that reads automation books the whole account on a measured-zero calendar' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Verdict 'Automation')
        (Get-CalTags $run) | Should -Contain 'AUTOMATION_ACCOUNT'
    }
    It 'a service-pattern account is not booked as an automation account beside a calendar: <Name>' -ForEach $script:calUsed {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Upn 'svc_scan@contoso.com' -Mail @{ Send = 0; Receive = 0; Read = 0; Created = $Created; Interacted = $Interacted })
        (Get-CalTags $run) | Should -Not -Contain 'AUTOMATION_ACCOUNT'
        $card = Get-CalCard $run 'NEVER_SIGNED_IN'
        $card.Count | Should -Be 1
        Assert-CalMoney $card[0].Savings 0 'NEVER_SIGNED_IN'
        $card[0].Tier | Should -Be 2
        $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
        Assert-CalSwapOnly $run
    }
    It 'the service name does not book what the automation reading leaves beside a calendar' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Upn 'svc_scan@contoso.com' -Verdict 'Automation' -Mail @{ Send = 0; Receive = 0; Read = 0; Created = 9; Interacted = 0 })
        (Get-CalTags $run) | Should -Not -Contain 'AUTOMATION_ACCOUNT'
        Assert-CalSwapOnly $run
    }
    It 'sent mail beside the calendar does not restore the service-name booking, and no package acts on the card' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Upn 'svc_scan@contoso.com' -Mail @{ Send = 20; Receive = 30; Read = 0; Created = 9; Interacted = 0 })
        (Get-CalTags $run) | Should -Not -Contain 'AUTOMATION_ACCOUNT'
        Assert-CalSwapOnly $run
        (Get-CalCard $run 'NEVER_SIGNED_IN')[0].Metadata['RemediationIneligible'] | Should -BeTrue
        (Get-CalPackages $run).Keys | Should -Not -Contain 'Reclaim never-used licenses'
    }
    It 'a service name with an automation reading and a calendar is offered no conversion: <MailboxMB> MB' -ForEach @(
        @{ MailboxMB = 200 }
        @{ MailboxMB = 52000 }
    ) {
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Upn 'svc_scan@contoso.com' -Verdict 'Automation' -MailboxMB $MailboxMB -Mail @{ Send = 0; Receive = 150; Read = 0; Created = 9; Interacted = 0 }
        # Two sentences after a leading space, the shape SignInLogCollection builds for an Automation reading.
        $seat.Ctx.NiEvidence = ' Non-interactive sign-in log (last 7 days): 40 events across 1 app. This pattern is consistent with unattended automation.'
        $run = Invoke-CalSet $seat
        (Get-CalTags $run) | Should -Not -Contain 'SHARED_MBX_CANDIDATE'
        $card = Get-CalCard $run 'NEVER_SIGNED_IN'
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 2
        $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $card[0].Text | Should -Match 'consistent with unattended automation'
        # Seven bullets is a card's maximum (owner).
        @($card[0].Text -split '(?<=\.)\s+(?=[A-Z])').Count | Should -BeLessOrEqual 7
        $card[0].Text | Should -Match 'calendar activity: 9 meetings created'
        $card[0].Text | Should -Not -Match 'shared-mailbox conversion|conversion to a shared mailbox'
        Assert-CalSwapOnly $run
    }
    It 'a held seat quotes the sign-in reading and says nothing about a conversion: <Name>' -ForEach @(
        @{ Name = 'no mail';               Seat = @{ Mail = @{ Send = 0;  Receive = 0;   Read = 0; Created = 9; Interacted = 0 } };                    Quoted = $true }
        @{ Name = 'sent mail';             Seat = @{ Mail = @{ Send = 20; Receive = 150; Read = 0; Created = 9; Interacted = 0 }; MailboxMB = 200 };   Quoted = $true }
        @{ Name = 'oversize, little mail'; Seat = @{ Mail = @{ Send = 0;  Receive = 30;  Read = 0; Created = 9; Interacted = 0 }; MailboxMB = 52000 }; Quoted = $true }
        @{ Name = 'Teams client';          Seat = @{ Mail = @{ Send = 0;  Receive = 150; Read = 0; Created = 9; Interacted = 0 }; MailboxMB = 200; TeamsWeb = $true }; Quoted = $false }
        # The one shape of this list that both conversion exits would take: without it no seat here could carry SHARED_MBX_CANDIDATE or a conversion offer.
        @{ Name = 'received mail alone';   Seat = @{ Mail = @{ Send = 0;  Receive = 150; Read = 0; Created = 9; Interacted = 0 }; MailboxMB = 200 };   Quoted = $true }
    ) {
        $splat = $Seat
        $held = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Upn 'svc_scan@contoso.com' -Verdict 'Automation' @splat
        $held.Ctx.NiEvidence = ' This pattern is consistent with unattended automation.'
        $run = Invoke-CalSet $held
        (Get-CalTags $run) | Should -Not -Contain 'AUTOMATION_ACCOUNT'
        (Get-CalTags $run) | Should -Not -Contain 'SHARED_MBX_CANDIDATE'
        $card = Get-CalCard $run 'NEVER_SIGNED_IN'
        $card.Count | Should -Be 1
        $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $card[0].Text.Contains('consistent with unattended automation') | Should -Be $Quoted
        $card[0].Text | Should -Not -Match 'shared-mailbox conversion|conversion to a shared mailbox'
        if ($Quoted) { Assert-CalSwapOnly $run } else { Assert-CalMoney (Get-CalRowMoney $run) 0 'the row' }   # Teams client use leaves card 090 nothing to propose
    }
    It 'the same automation reading without a service name gets no conversion either: <MailboxMB> MB' -ForEach @(
        @{ MailboxMB = 200 }
        @{ MailboxMB = 52000 }
    ) {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Verdict 'Automation' -MailboxMB $MailboxMB -Mail @{ Send = 0; Receive = 150; Read = 0; Created = 9; Interacted = 0 })
        (Get-CalTags $run) | Should -Not -Contain 'SHARED_MBX_CANDIDATE'
        (Get-CalCard $run 'NEVER_SIGNED_IN')[0].Metadata['RemediationIneligible'] | Should -BeTrue
    }
    It 'a received-only service-pattern mailbox with a calendar takes the shared-mailbox conversion, which keeps the calendar' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Upn 'svc_scan@contoso.com' -MailboxMB 200 -Mail @{ Send = 0; Receive = 150; Read = 0; Created = 9; Interacted = 0 })
        (Get-CalTags $run) | Should -Be @('SHARED_MBX_CANDIDATE')
        $card = (Get-CalCard $run 'SHARED_MBX_CANDIDATE')[0]
        Assert-CalMoney $card.Savings 330.96d 'the conversion'
        $card.Tier | Should -Be 1
        $card.Confidence | Should -BeExactly 'High'
        Assert-CalMoney (Get-CalRowMoney $run) 330.96d 'the row'
        $card.Text | Should -Match 'confirm that delegates use this calendar'
    }
    It '(control) a service-pattern account with no measured activity is still booked: <Name>' -ForEach @(
        @{ Name = 'measured zero';          Mail = @{ Send = 0;  Receive = 0;  Read = 0;  Created = 0;  Interacted = 0 } }
        @{ Name = 'blank mail cells';       Mail = @{ Send = ''; Receive = ''; Read = ''; Created = 0;  Interacted = 0 } }
        @{ Name = 'no activity columns';    Mail = @{} }
        @{ Name = 'no email report row';    Mail = $null }
    ) {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Upn 'svc_scan@contoso.com' -Mail $Mail)
        $card = Get-CalCard $run 'AUTOMATION_ACCOUNT'
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 1
        Assert-CalMoney $card[0].Savings 330.96d 'AUTOMATION_ACCOUNT'
        Assert-CalMoney (Get-CalRowMoney $run) 330.96d 'the row'
    }
    # The same arm beside every other measured activity: a name explains none of it away, as on the dormant card.
    It 'a service-pattern account with measured activity is reviewed, not booked: <Name>' -ForEach @(
        @{ Swap = $true;  Name = 'sent mail';            Says = 'email activity';               Set = { param($c) $c.EmailSend = 20; $c.EmailTotal = 20 } }
        @{ Swap = $true;  Name = 'one message sent';     Says = 'email activity';               Set = { param($c) $c.EmailSend = 1; $c.EmailTotal = 1 } }
        @{ Swap = $false; Name = 'a little mail in';     Says = 'received mail in the last 90'; Set = { param($c) $c.EmailReceive = 30; $c.EmailTotal = 30 } }
        @{ Swap = $true;  Name = 'mail read';            Says = 'mailbox read activity';        Set = { param($c) $c.EmailRead = 4 } }
        @{ Swap = $false; Name = 'Teams activity';       Says = 'Teams activity';               Set = { param($c) $c.TeamsTotal = 5; $c.TeamsChatMsg = 5 } }
        @{ Swap = $false; Name = 'a meeting organized';  Says = 'organized Teams meetings';     Set = { param($c) $c.TeamsMeetingsOrganized = 1 } }
        @{ Swap = $false; Name = 'Teams desktop client'; Says = 'Teams client usage: desktop';  Set = { param($c) $c.TeamsUsesDesktop = $true } }
        @{ Swap = $false; Name = 'Teams web client';     Says = 'Teams client usage: web';      Set = { param($c) $c.TeamsUsesWeb = $true } }
        @{ Swap = $false; Name = 'Teams mobile client';  Says = 'Teams client usage: mobile';   Set = { param($c) $c.TeamsUsesMobile = $true } }
        @{ Swap = $true;  Name = 'OneDrive sync';        Says = 'OneDrive activity';            Set = { param($c) $c.ODTotal = 5; $c.ODSynced = 5 } }
        @{ Swap = $true;  Name = 'SharePoint files';     Says = 'SharePoint activity';          Set = { param($c) $c.SPTotal = 5; $c.SPViewed = 5 } }
        @{ Swap = $true;  Name = 'desktop apps';         Says = 'desktop app usage';            Set = { param($c) $c.UsesDesktop = $true } }
        @{ Swap = $true;  Name = 'web apps';             Says = 'web app usage';                Set = { param($c) $c.UsesWeb = $true } }
        @{ Swap = $true;  Name = 'mobile apps';          Says = 'mobile app usage';             Set = { param($c) $c.UsesMobile = $true } }
        @{ Swap = $true;  Name = 'Power BI report view'; Says = 'Power BI';                     Set = { param($c) $c.PbiRole = 'Viewer'; $c.PbiEventCount = 3 } }
    ) {
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Upn 'svc_scan@contoso.com'
        & $Set $seat.Ctx
        # As Build-UserContext sums it: a read, an organized meeting and a Power BI view are not in it.
        $c = $seat.Ctx
        $c.HasAnyActivity = ($c.EmailTotal -gt 0 -or $c.TeamsTotal -gt 0 -or $c.ODTotal -gt 0 -or $c.SPTotal -gt 0 -or $c.UsesDesktop -or $c.UsesWeb -or $c.UsesMobile -or
            $c.TeamsUsesDesktop -or $c.TeamsUsesWeb -or $c.TeamsUsesMobile)
        $run = Invoke-CalSet $seat
        (Get-CalTags $run) | Should -Not -Contain 'AUTOMATION_ACCOUNT'
        $card = Get-CalCard $run 'NEVER_SIGNED_IN'
        $card.Count | Should -Be 1
        Assert-CalMoney $card[0].Savings 0 'NEVER_SIGNED_IN'
        $card[0].Tier | Should -Be 2
        $card[0].Confidence | Should -BeExactly 'Review'
        $card[0].Text.Contains($Says) | Should -BeTrue -Because "the card names the activity: $($card[0].Text)"
        $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
        if ($Swap) { Assert-CalSwapOnly $run } else { Assert-CalMoney (Get-CalRowMoney $run) 0 'the row' }
        (Get-CalPackages $run).Keys | Should -Not -Contain 'Convert automation to workload identity'
        (Get-CalPackages $run).Keys | Should -Not -Contain 'Reclaim never-used licenses'
    }
    It 'the Directory Synchronization role explains sent mail away no more than a name does' {
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never
        $seat.Ctx.IsAdmin = $true; $seat.Ctx.AdminRoles = 'Directory Synchronization Accounts'
        (Get-CalTags (Invoke-CalSet $seat)) | Should -Contain 'AUTOMATION_ACCOUNT' -Because 'without activity the role still books'
        $seat.Ctx.EmailSend = 20; $seat.Ctx.EmailTotal = 20; $seat.Ctx.HasAnyActivity = $true
        $run = Invoke-CalSet $seat
        (Get-CalTags $run) | Should -Not -Contain 'AUTOMATION_ACCOUNT'
        Assert-CalSwapOnly $run
    }
    It 'the summary text gives a synchronization account with sent mail no advice meant for a person: <Role>' -ForEach @(
        @{ Role = 'Directory Synchronization Accounts'; Person = $false }
        @{ Role = 'Global Administrator';               Person = $true }
    ) {
        Import-Module "$PSScriptRoot\..\modules\AssessmentText.psm1" -Force -DisableNameChecking
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Mail @{ Send = 20; Receive = 0; Read = 0; Created = 0; Interacted = 0 }
        $seat.Ctx.IsAdmin = $true; $seat.Ctx.AdminRoles = $Role; $seat.Ctx.AdminRolesDisplay = $Role
        $run = Invoke-CalSet $seat
        (Get-CalTags $run) | Should -Contain 'ADMIN_REVIEW'
        $shown = New-LoaAssessmentPresentation -Context $seat.Ctx -Recommendations $run.Recs -Row $run.Row -Evidence @{}
        $shown.Status | Should -Not -Be 'Legacy' -Because 'the fallback renders no details'
        $shown.Details.Contains('separate non-admin account') | Should -Be $Person
        $shown.Details.Contains('Verify which services depend on this administrator account.') | Should -Be (-not $Person)
        $shown.Summary | Should -Match 'Preserve administrator access and any mailbox used for alerts\.'
        $shown.Summary | Should -Not -Match 'separate account'
    }
    It 'a service-named room with recorded calls is reviewed and stays out of every package, reading <Verdict>' -ForEach @(@{ Verdict = '' }, @{ Verdict = 'Automation' }) {
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Upn 'conf_lobby@contoso.com' -Verdict $Verdict
        if ($Verdict) { $seat.Ctx.NiEvidence = ' This pattern is consistent with unattended automation.' }
        $seat.Tenant.AvailableData += 'PstnData'; $seat.Tenant.PstnDataComplete = $true; $seat.Tenant.PstnWindowDays = 90
        $seat.Tenant.PstnDirectRoutingLoaded = $true; $seat.Tenant.PstnDirectRoutingComplete = $true
        $seat.Tenant.PstnCallProfile = @{ 'conf_lobby@contoso.com' = @{ Domestic = 12; International = 0; Unknown = 0; Conference = 0; DirectRouting = 0; Total = 12 } }
        $run = Invoke-CalSet $seat
        (Get-CalTags $run) | Should -Not -Contain 'AUTOMATION_ACCOUNT'
        $card = Get-CalCard $run 'NEVER_SIGNED_IN'
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match '12 calls recorded'
        $card[0].Text | Should -Not -Match 'unattended automation' -Because 'the reading does not explain the calls'
        $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
        (Get-CalPackages $run).Count | Should -Be 0
        Assert-CalMoney (Get-CalRowMoney $run) 0 'the row'
    }
    It 'a received-only service-pattern mailbox takes the shared-mailbox conversion at the same figure' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Upn 'svc_scan@contoso.com' -MailboxMB 200 -Mail @{ Send = 0; Receive = 150; Read = 0; Created = 0; Interacted = 0 })
        (Get-CalTags $run) | Should -Be @('SHARED_MBX_CANDIDATE')
        Assert-CalMoney (Get-CalCard $run 'SHARED_MBX_CANDIDATE')[0].Savings 330.96d 'the conversion'
        Assert-CalMoney (Get-CalRowMoney $run) 330.96d 'the row'
    }
    It 'a service name does not book what Teams use takes from the automation reading' {
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Upn 'svc_scan@contoso.com' -Verdict 'Automation'
        $seat.Ctx.TeamsTotal = 5; $seat.Ctx.TeamsPrivateMsg = 5; $seat.Ctx.HasAnyActivity = $true
        $run = Invoke-CalSet $seat
        (Get-CalTags $run) | Should -Not -Contain 'AUTOMATION_ACCOUNT'
        (Get-CalTags $run) | Should -Not -Contain 'SHARED_MBX_CANDIDATE'
        Assert-CalMoney (Get-CalRowMoney $run) 0 'the row'
    }
    It '(control) inside the onboarding window the service name changes nothing: the watch card, no mark' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Upn 'svc_scan@contoso.com' -AccountAgeDays 45 -Mail @{ Send = 20; Receive = 0; Read = 0; Created = 0; Interacted = 0 })
        $card = Get-CalCard $run 'ONBOARDING_WATCH'
        $card.Count | Should -Be 1
        $card[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        Assert-CalMoney (Get-CalRowMoney $run) 0 'the row'
    }
    # Since register item 3 every card of this branch is marked outside the onboarding window, whichever signal opens it.
    It 'the mail-read twin is the same card, marked as well' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Mail @{ Send = 0; Receive = 0; Read = 4; Created = 0; Interacted = 0 })
        $card = Get-CalCard $run 'NEVER_SIGNED_IN'
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 2
        $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
    }
    It 'a calendar beside received mail is marked as well' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Mail @{ Send = 0; Receive = 12; Read = 0; Created = 9; Interacted = 0 })
        $card = Get-CalCard $run 'NEVER_SIGNED_IN'
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 2
        $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
    }
    It 'inside the onboarding window the calendar opens the activity card, which the watch tag carries, marked' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -AccountAgeDays 45 -Mail @{ Send = 0; Receive = 0; Read = 0; Created = 9; Interacted = 35 })
        $card = Get-CalCard $run 'ONBOARDING_WATCH'
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match 'calendar activity: 9 meetings created and 35 meeting interactions'
        $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
        Assert-CalMoney (Get-CalRowMoney $run) 0 'the row'
    }
    # A blank or invalid meeting cell is not in this list: it holds the card (register item 5, the last Describe of this file).
    It '(control) a measured zero, a missing column beside a measured zero and a missing row change nothing: <Name>' -ForEach @(
        @{ Name = 'measured zero';        Mail = @{ Send = 0; Receive = 0; Read = 0; Created = 0;    Interacted = 0 } }
        @{ Name = 'created missing';      Mail = @{ Send = 0; Receive = 0; Read = 0; Interacted = 0 } }
        @{ Name = 'interacted missing';   Mail = @{ Send = 0; Receive = 0; Read = 0; Created = 0 } }
        @{ Name = 'both missing';         Mail = @{ Send = 0; Receive = 0; Read = 0 } }
        @{ Name = 'no row';               Mail = $null }
    ) {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Mail $Mail)
        $card = Get-CalCard $run 'NEVER_SIGNED_IN'
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 1
        Assert-CalMoney (Get-CalRowMoney $run) 330.96d 'the row'
    }
    It 'a missing column beside the surviving positive routes like the positive: <Name>' -ForEach @(
        @{ Name = 'created missing';    Mail = @{ Send = 0; Receive = 0; Read = 0; Interacted = 35 } }
        @{ Name = 'interacted missing'; Mail = @{ Send = 0; Receive = 0; Read = 0; Created = 9 } }
    ) {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Mail $Mail)
        $card = Get-CalCard $run 'NEVER_SIGNED_IN'
        $card[0].Tier | Should -Be 2
        Assert-CalSwapOnly $run
    }
}

Describe 'Finding 28 card 050: the signed-in account with nothing else, beside a calendar' {
    It '(control) a measured-zero twin earns its NO_ACTIVITY claim' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK')
        (Get-CalCard $run 'NO_ACTIVITY').Count | Should -Be 1
        Assert-CalMoney (Get-CalRowMoney $run) 226.56d 'the row'
    }
    It '(control) a measured-zero twin with only OneDrive sync earns its BACKGROUND_SYNC claim' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -OdSync)
        $card = Get-CalCard $run 'BACKGROUND_SYNC'
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 2
        (Get-CalTags $run) | Should -Not -Contain 'NO_ACTIVITY'
    }
    It '<Name>: no NO_ACTIVITY, no COLD_STORAGE, nothing booked from 050' -ForEach $script:calUsed {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -BigMailbox -Mail @{ Send = 0; Receive = 0; Read = 0; Created = $Created; Interacted = $Interacted })
        (Get-CalTags $run) | Should -Not -Contain 'NO_ACTIVITY'
        (Get-CalTags $run) | Should -Not -Contain 'COLD_STORAGE'
        (Get-CalTags $run) | Should -Not -Contain 'BACKGROUND_SYNC'
        "$($run.Row.'Savings Breakdown')" | Should -Not -Match 'NO_ACTIVITY|BACKGROUND_SYNC|COLD_STORAGE'
        @(Invoke-Scenarios -Scenarios @($script:calScenarios | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }) -Context $run.Seat.Ctx -TenantContext $run.Seat.Tenant).Count | Should -Be 0
    }
    It '<Name>: OneDrive sync as the only other activity is not an abandoned device' -ForEach $script:calUsed {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -OdSync -Mail @{ Send = 0; Receive = 0; Read = 0; Created = $Created; Interacted = $Interacted })
        (Get-CalTags $run) | Should -Not -Contain 'BACKGROUND_SYNC'
        (Get-CalTags $run) | Should -Not -Contain 'NO_ACTIVITY'
        "$($run.Row.'Savings Breakdown')" | Should -Not -Match 'BACKGROUND_SYNC|NO_ACTIVITY'
    }
    It '(control) a mail read leaves the same exit' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -OdSync -Mail @{ Send = 0; Receive = 0; Read = 4; Created = 0; Interacted = 0 })
        (Get-CalTags $run) | Should -Not -Contain 'BACKGROUND_SYNC'
    }
    It '(control) a missing column changes nothing: <Name>' -ForEach @(
        @{ Name = 'created missing';    Mail = @{ Send = 0; Receive = 0; Read = 0; Interacted = 0 } }
        @{ Name = 'both missing';       Mail = @{ Send = 0; Receive = 0; Read = 0 } }
    ) {
        foreach ($sync in $false, $true) {
            $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -OdSync:$sync -Mail $Mail)
            (Get-CalTags $run) | Should -Contain $(if ($sync) { 'BACKGROUND_SYNC' } else { 'NO_ACTIVITY' })
            if (-not $sync) { Assert-CalMoney (Get-CalRowMoney $run) 226.56d 'the row' }
        }
    }
    It 'a missing column beside the surviving positive takes the exit: <Name>' -ForEach @(
        @{ Name = 'created missing';    Mail = @{ Send = 0; Receive = 0; Read = 0; Interacted = 35 } }
        @{ Name = 'interacted missing'; Mail = @{ Send = 0; Receive = 0; Read = 0; Created = 9 } }
    ) {
        (Get-CalTags (Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Mail $Mail))) | Should -Not -Contain 'NO_ACTIVITY'
    }
}

Describe 'Finding 28 card 170: the storage warning keeps step with 050' {
    It '(control) a measured-zero twin on a big mailbox is idle: no storage warning, the cold-storage card instead' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -BigMailbox)
        (Get-CalTags $run) | Should -Not -Contain 'STORAGE_WARNING'
        (Get-CalTags $run) | Should -Contain 'COLD_STORAGE'
    }
    It '<Name>: a big mailbox with a calendar is in use, so it is a data-hygiene observation that names the calendar' -ForEach $script:calUsed {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -BigMailbox -Mail @{ Send = 0; Receive = 0; Read = 0; Created = $Created; Interacted = $Interacted })
        $card = Get-CalCard $run 'STORAGE_WARNING'
        $card.Count | Should -Be 1
        Assert-CalMoney $card[0].Savings 0 'STORAGE_WARNING'
        $card[0].Text | Should -Match ([regex]::Escape("Measured activity in the report period: $Says."))
        $card[0].Text | Should -Match 'The account is in use, so this is a data-hygiene observation'
        $card[0].Text | Should -Not -Match 'only measured activity is OneDrive sync'
    }
    It 'sync traffic beside a calendar is not "the only measured activity"' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -BigMailbox -OdSync -Mail @{ Send = 0; Receive = 0; Read = 0; Created = 9; Interacted = 35 })
        $card = Get-CalCard $run 'STORAGE_WARNING'
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match 'The account is in use'
        $card[0].Text | Should -Not -Match 'only measured activity is OneDrive sync'
    }
    It '(control) sync traffic with a measured-zero calendar keeps its sync-only wording, and a mail read does not' {
        # 050 books BACKGROUND_SYNC first on an abandoned device; the wording predicate is read on the card alone.
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK' -BigMailbox -OdSync
        $card = @(Invoke-Scenarios -Scenarios @($script:calScenarios | Where-Object { $_.Tag -eq 'STORAGE_WARNING' -or $_.Priority -eq 170 }) -Context $seat.Ctx -TenantContext $seat.Tenant | Where-Object { $_.Tag -eq 'STORAGE_WARNING' })
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match 'only measured activity is OneDrive sync'
        $withRead = New-CalSeat -Skus 'ENTERPRISEPACK' -BigMailbox -OdSync -Mail @{ Send = 0; Receive = 0; Read = 4; Created = 0; Interacted = 0 }
        $card = @(Invoke-Scenarios -Scenarios @($script:calScenarios | Where-Object { $_.Priority -eq 170 }) -Context $withRead.Ctx -TenantContext $withRead.Tenant | Where-Object { $_.Tag -eq 'STORAGE_WARNING' })
        $card[0].Text | Should -Not -Match 'only measured activity is OneDrive sync'
    }
    It 'the 050 gate and the 170 conjunct leave no seat to both or neither: a calendar seat is 170, not 050' {
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK' -BigMailbox -Mail @{ Send = 0; Receive = 0; Read = 0; Created = 9; Interacted = 0 }
        $run = Invoke-CalSet $seat
        ((Get-CalTags $run) -contains 'STORAGE_WARNING') | Should -BeTrue
        ((Get-CalTags $run) -contains 'COLD_STORAGE') | Should -BeFalse
    }
}

Describe 'Finding 28 card 135: the forwarding mailbox with a calendar' {
    # The recent seat has Teams on the web, or 050 and 275 take it before the forward does. Both arms are external forwards. On the
    # dormant arm 040 books the whole plan first and nets 135 to 0, so 135's own booking is read on the card alone there.
    BeforeAll {
        function script:New-CalForward {
            param([string]$Arm, [hashtable]$Mail = $script:calZeroMail, [string]$Upn = 'seat@contoso.com')
            return New-CalSeat -Arm $Arm -Forward 'desk@partner.example' -TeamsWeb:($Arm -eq 'recent') -Mail $Mail -Upn $Upn
        }
    }
    It '(control) recent: a measured-zero twin books the conversion, unmarked, and is in the package' {
        $run = Invoke-CalSet (New-CalForward 'recent')
        $card = Get-CalCard $run 'FORWARDING_MAILBOX'
        $card.Count | Should -Be 1
        Assert-CalMoney $card[0].Savings 42 '135'
        $card[0].Tier | Should -Be 2
        $card[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        Assert-CalMoney (Get-CalRowMoney $run) 42 'the row'
        (Get-CalPackages $run).Keys | Should -Contain 'Replace forward-only mailboxes'
    }
    It '(control) dormant: a measured-zero twin books the conversion on the card alone, and the whole row once, through 040' {
        Assert-CalMoney (Invoke-CalScenario '135-ForwardingMailbox.ps1' (New-CalForward 'dormant'))[0].Savings 42 '135 alone'
        $run = Invoke-CalSet (New-CalForward 'dormant')
        Assert-CalMoney (Get-CalRowMoney $run) 42 'the row'
        "$($run.Row.'Savings Breakdown')" | Should -BeExactly 'DORMANT=42.00'
        (Get-CalCard $run 'FORWARDING_MAILBOX').Count | Should -Be 1
    }
    It '<Arm>, <Name>: the card stays at Tier 2, Review, EUR 0, marked, offers no Mail Contact and is in no package' -ForEach @(
        foreach ($arm in 'recent', 'dormant') { foreach ($shape in $script:calUsed) { @{ Arm = $arm; Name = $shape.Name; Created = $shape.Created; Interacted = $shape.Interacted; Says = $shape.Says } } }
    ) {
        $seat = New-CalForward $Arm -Mail @{ Send = 0; Receive = 0; Read = 0; Created = $Created; Interacted = $Interacted }
        $alone = @(Invoke-CalScenario '135-ForwardingMailbox.ps1' $seat)
        $alone.Count | Should -Be 1 -Because '256 defers on the presence of the tag'
        Assert-CalMoney $alone[0].Savings 0 '135 alone'
        $run = Invoke-CalSet $seat
        $card = Get-CalCard $run 'FORWARDING_MAILBOX'
        $card.Count | Should -Be 1
        Assert-CalMoney $card[0].Savings 0 '135'
        $card[0].Tier | Should -Be 2
        $card[0].Confidence | Should -BeExactly 'Review'
        $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $card[0].Text | Should -Match ([regex]::Escape("The email activity report recorded $Says during the reporting period."))
        $card[0].Text | Should -Match 'A free Mail Contact has no calendar, so that conversion is not proposed'
        $card[0].Text | Should -Not -Match 'could handle forwarding alone|is an option'
        "$($run.Row.'Savings Breakdown')" | Should -Not -Match 'FORWARDING_MAILBOX|DORMANT'
        Assert-CalMoney (Get-CalRowMoney $run) 0 'the row'
        (Get-CalCsvRow $run).'Remediation Ineligible Tags' | Should -Match 'FORWARDING_MAILBOX'
        (Get-CalPackages $run).Keys | Should -Not -Contain 'Replace forward-only mailboxes'
        (Get-CalPackages $run).Keys | Should -Not -Contain 'Reclaim dormant-user licenses'
    }
    It '(control) <Arm>: a mail read holds the conversion with a measured-zero calendar, as before' -ForEach @(@{ Arm = 'recent' }, @{ Arm = 'dormant' }) {
        $seat = New-CalForward $Arm -Mail @{ Send = 0; Receive = 0; Read = 1; Created = 0; Interacted = 0 }
        $card = @(Invoke-CalScenario '135-ForwardingMailbox.ps1' $seat)
        Assert-CalMoney $card[0].Savings 0 '135'
        $card[0].Text | Should -Not -Match 'meeting'
    }
    It '(control) <Arm>: card 135 itself reads a blank, an invalid cell and a missing column alike; the hold on an unread cell follows it' -ForEach @(@{ Arm = 'recent' }, @{ Arm = 'dormant' }) {
        foreach ($mail in @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = 0 }, @{ Send = 0; Receive = 0; Read = 0; Created = 0; Interacted = 'x3' },
            @{ Send = 0; Receive = 0; Read = 0; Interacted = 0 }, @{ Send = 0; Receive = 0; Read = 0; Created = 0 }, @{ Send = 0; Receive = 0; Read = 0 }) {
            $card = @(Invoke-CalScenario '135-ForwardingMailbox.ps1' (New-CalForward $Arm -Mail $mail))
            Assert-CalMoney $card[0].Savings 42 '135'
            $card[0].Text | Should -Not -Match 'meeting'
            $card[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        }
    }
    It '<Arm>: a missing column beside the surviving positive holds the conversion' -ForEach @(@{ Arm = 'recent' }, @{ Arm = 'dormant' }) {
        foreach ($mail in @{ Send = 0; Receive = 0; Read = 0; Interacted = 35 }, @{ Send = 0; Receive = 0; Read = 0; Created = 9 }) {
            $card = @(Invoke-CalScenario '135-ForwardingMailbox.ps1' (New-CalForward $Arm -Mail $mail))
            Assert-CalMoney $card[0].Savings 0 '135'
            $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
        }
    }
    It 'beside a legacy-protocol card the calendar arm does not offer the Mail Contact it withdrew; the mail-read twin still carries the caveat' {
        $cal = @(Invoke-CalScenario '135-ForwardingMailbox.ps1' (New-CalForward 'recent' -Mail @{ Send = 0; Receive = 0; Read = 0; Created = 9; Interacted = 0 }) -Prior @{ LEGACY_SERVICE = 0 })
        $cal[0].Text | Should -Match 'A free Mail Contact has no calendar, so that conversion is not proposed'
        $cal[0].Text | Should -Not -Match 'could replace it only once that access is retired|is an option'
        $read = @(Invoke-CalScenario '135-ForwardingMailbox.ps1' (New-CalForward 'recent' -Mail @{ Send = 0; Receive = 0; Read = 1; Created = 0; Interacted = 0 }) -Prior @{ LEGACY_SERVICE = 0 })
        $read[0].Text | Should -Match 'could replace it only once that access is retired'
    }
    It 'a card says only what the report gave: a missing count has no label and no zero' {
        $text = @(Invoke-CalScenario '135-ForwardingMailbox.ps1' (New-CalForward 'recent' -Mail @{ Send = 0; Receive = 0; Read = 0; Created = 2 }))[0].Text
        $text | Should -Match 'recorded 2 meetings created during the reporting period'
        $text | Should -Not -Match 'interaction'
    }
    It 'a mixed run: only the seat with a measured-zero calendar is in the package' {
        $runs = @(
            Invoke-CalSet (New-CalForward 'recent' -Upn 'zero@contoso.com')
            Invoke-CalSet (New-CalForward 'recent' -Upn 'cal@contoso.com' -Mail @{ Send = 0; Receive = 0; Read = 0; Created = 9; Interacted = 0 })
        )
        (Get-CalPackages $runs)['Replace forward-only mailboxes'] | Should -Be @('zero@contoso.com')
    }
}

# Register items 2, 3 and 5 (owner, 2026-12-25). Three rules on cards 030 and 040, each with the controls that must not move:
#   2. An automation reading the automation card does not take (it stands down on calendar use) keeps the shared-mailbox conversion
#      closed, whatever the account is called. Owner ruling 2026-07-18: converting a mailbox automation signs in to breaks the automation.
#   3. 030's EUR 0 card for an account with measured activity is an advisory no remediation package acts on.
#   5. A meeting cell that is blank or invalid is not a zero: the whole-account cards of 030 and 040 hold at EUR 0 for that seat.
# A test marked (control) passes on master 81cc191.
Describe 'Cards 030 and 040: an automation reading beside calendar use gets no shared-mailbox conversion' {
    BeforeAll {
        $script:haEvidence = ' Non-interactive sign-ins: 412 in 30 days from one application and no device.'
        function script:New-HaSeat {
            param([string]$Arm, [string]$Verdict = 'Automation', [string]$Upn = 'seat@contoso.com', [int]$MailboxMB = 200, [int]$Receive = 150,
                  $Created = 9, $Interacted = 0, [int]$Send = 0, [int]$Read = 0, [int]$AccountAgeDays = 0, [string[]]$Skus = @('ENTERPRISEPACK'))
            $seat = New-CalSeat -Skus $Skus -Arm $Arm -Verdict $Verdict -Upn $Upn -MailboxMB $MailboxMB -AccountAgeDays $AccountAgeDays `
                -Mail @{ Send = $Send; Receive = $Receive; Read = $Read; Created = $Created; Interacted = $Interacted }
            if ($Verdict) { $seat.Ctx.NiEvidence = $script:haEvidence }
            return $seat
        }
        function script:Assert-HaNoConversion {
            param($Run, [string]$Tag, [decimal]$Amount = 93.48d)
            (Get-CalTags $Run) | Should -Not -Contain 'SHARED_MBX_CANDIDATE'
            $card = Get-CalCard $Run $Tag
            $card.Count | Should -Be 1
            Assert-CalMoney $card[0].Savings 0 "the $Tag card"
            $card[0].Tier | Should -Be 2
            $card[0].Confidence | Should -BeExactly 'Review'
            $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
            $card[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
            $card[0].Text | Should -Not -Match 'conversion to a shared mailbox|shared mailbox \(free'
            $card[0].Text.Contains($script:haEvidence.Trim()) | Should -BeTrue -Because 'the card quotes the sign-in reading that keeps the conversion closed'
            (Get-CalPackages $Run).Keys | Should -Not -Contain 'Convert to shared mailboxes'
            (Get-CalPackages $Run).Keys | Should -Not -Contain 'Review stale sign-in accounts'
            if ($Tag -eq 'NEVER_SIGNED_IN') { Assert-CalSwapOnly $Run $Amount }
        }
    }
    It '030, an ordinary name: the review card at EUR 0, no conversion and no package of its own: <Name>' -ForEach $script:calUsed {
        $run = Invoke-CalSet (New-HaSeat -Arm never -Created $Created -Interacted $Interacted)
        (Get-CalTags $run) | Should -Be @('NEVER_SIGNED_IN', 'TEAMS_UNBUNDLING')
        Assert-HaNoConversion $run 'NEVER_SIGNED_IN'
        $run.Recs[0].Text | Should -Match ([regex]::Escape($Says))
    }
    It '030: the archive-size variant of the conversion is closed too' {
        $run = Invoke-CalSet (New-HaSeat -Arm never -MailboxMB 52000)
        Assert-HaNoConversion $run 'NEVER_SIGNED_IN'
    }
    It '030: below the conversion limits the review card suggests no conversion either' {
        $run = Invoke-CalSet (New-HaSeat -Arm never -Receive 60)
        (Get-CalTags $run) | Should -Be @('NEVER_SIGNED_IN', 'TEAMS_UNBUNDLING')
        Assert-HaNoConversion $run 'NEVER_SIGNED_IN'
    }
    It '030: the review card quotes the reading wherever the automation card stood down on calendar use, also without mail' {
        $run = Invoke-CalSet (New-HaSeat -Arm never -Receive 0 -MailboxMB 10)
        (Get-CalTags $run) | Should -Be @('NEVER_SIGNED_IN', 'TEAMS_UNBUNDLING')
        $run.Recs[0].Text.Contains($script:haEvidence.Trim()) | Should -BeTrue
        $run.Recs[0].Metadata['RemediationIneligible'] | Should -BeTrue
        Assert-CalSwapOnly $run
    }
    It '030: on Microsoft 365 E3 the row keeps the Teams swap alone as well' {
        $run = Invoke-CalSet (New-HaSeat -Arm never -Skus 'SPE_E3')
        Assert-HaNoConversion $run 'NEVER_SIGNED_IN' 38.88d
    }
    It '(control) 030: without an automation reading the mailbox with a calendar converts at High, any name: <Upn>' -ForEach @(
        @{ Upn = 'seat@contoso.com' }
        @{ Upn = 'svc_scan@contoso.com' }
    ) {
        $run = Invoke-CalSet (New-HaSeat -Arm never -Verdict '' -Upn $Upn)
        (Get-CalTags $run) | Should -Be @('SHARED_MBX_CANDIDATE')
        Assert-CalMoney $run.Recs[0].Savings 330.96d 'the conversion'
        $run.Recs[0].Confidence | Should -BeExactly 'High'
        (Get-CalPackages $run)['Convert to shared mailboxes'] | Should -Be @($Upn)
    }
    It '(control) 030: an automation reading without calendar use books the automation card' {
        $run = Invoke-CalSet (New-HaSeat -Arm never -Created 0)
        (Get-CalTags $run) | Should -Be @('AUTOMATION_ACCOUNT')
        Assert-CalMoney $run.Recs[0].Savings 330.96d 'the automation card'
        $run.Recs[0].Tier | Should -Be 1
    }
    It '(control) 030: inside the onboarding window the card is the one master writes' {
        $run = Invoke-CalSet (New-HaSeat -Arm never -AccountAgeDays 45)
        (Get-CalTags $run) | Should -Be @('ONBOARDING_WATCH')
        $run.Recs[0].Text | Should -Match 'The mail profile is receive-only \(0 sent, 150 received\)\.'
        $run.Recs[0].Text.Contains($script:haEvidence.Trim()) | Should -BeFalse
    }
    It '040, <Upn>: the stale sign-in card at EUR 0 stays, no conversion: <Name>' -ForEach @(
        foreach ($upn in 'seat@contoso.com', 'svc_scan@contoso.com') { foreach ($shape in $script:calUsed) { @{ Upn = $upn; Name = $shape.Name; Created = $shape.Created; Interacted = $shape.Interacted; Says = $shape.Says } } }
    ) {
        $run = Invoke-CalSet (New-HaSeat -Arm dormant -Upn $Upn -Created $Created -Interacted $Interacted)
        Assert-HaNoConversion $run 'STALE_SIGNIN'
        (Get-CalCard $run 'STALE_SIGNIN')[0].Text | Should -Match ([regex]::Escape($Says))
        (Get-CalTags $run) | Should -Not -Contain 'DORMANT'
        (Get-CalTags $run) | Should -Not -Contain 'AUTOMATION_ACCOUNT'
    }
    # The conversion does not read opened mail (delegates read a shared mailbox), so a mailbox with reads is offered it as well.
    It '040: a mailbox whose mail is also read is held and marked the same way' {
        $run = Invoke-CalSet (New-HaSeat -Arm dormant -Read 40)
        Assert-HaNoConversion $run 'STALE_SIGNIN'
        (Get-CalTags (Invoke-CalSet (New-HaSeat -Arm dormant -Read 40 -Verdict ''))) | Should -Contain 'SHARED_MBX_CANDIDATE' -Because 'the control: without an automation reading that mailbox converts'
    }
    It '040: the archive-size variant of the conversion is closed too' {
        $run = Invoke-CalSet (New-HaSeat -Arm dormant -MailboxMB 52000)
        Assert-HaNoConversion $run 'STALE_SIGNIN'
    }
    It '040: what the row keeps is the Teams swap of card 090, which never rested on the mailbox' {
        $run = Invoke-CalSet (New-HaSeat -Arm dormant)
        (Get-CalTags $run) | Should -Be @('STALE_SIGNIN', 'TEAMS_UNBUNDLING', 'SPO_PLAN_MISMATCH')
        Assert-CalMoney (Get-CalRowMoney $run) 93.48d 'the row'
    }
    It '(control) 040: without an automation reading the mailbox with a calendar converts at High' {
        $run = Invoke-CalSet (New-HaSeat -Arm dormant -Verdict '')
        (Get-CalTags $run) | Should -Be @('SHARED_MBX_CANDIDATE')
        Assert-CalMoney $run.Recs[0].Savings 330.96d 'the conversion'
        $run.Recs[0].Confidence | Should -BeExactly 'High'
    }
    It '(control) 040: an automation reading without calendar use still converts (left open, a separate register item)' {
        $run = Invoke-CalSet (New-HaSeat -Arm dormant -Created 0)
        (Get-CalTags $run) | Should -Be @('SHARED_MBX_CANDIDATE')
        Assert-CalMoney $run.Recs[0].Savings 330.96d 'the conversion'
    }
    It '(control) 040: a mailbox below the conversion limits gets no forced stale sign-in card' {
        $run = Invoke-CalSet (New-HaSeat -Arm dormant -Receive 60)
        (Get-CalTags $run) | Should -Not -Contain 'STALE_SIGNIN'
        (Get-CalTags $run) | Should -Not -Contain 'SHARED_MBX_CANDIDATE'
    }
    It '(control) 040: a mailbox that also sends mail is not a held conversion' {
        $run = Invoke-CalSet (New-HaSeat -Arm dormant -Send 20)
        (Get-CalTags $run) | Should -Not -Contain 'STALE_SIGNIN' -Because 'a busy mailbox gets no sign-in hygiene card, as on master'
        (Get-CalTags $run) | Should -Not -Contain 'SHARED_MBX_CANDIDATE'
    }
    It '(control) 040: beside Teams client use, which never had the conversion, no stale sign-in card is forced' {
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Verdict 'Automation' -MailboxMB 200 -TeamsWeb -Mail @{ Send = 0; Receive = 150; Read = 0; Created = 9; Interacted = 0 }
        $run = Invoke-CalSet $seat
        (Get-CalTags $run) | Should -Not -Contain 'STALE_SIGNIN'
        (Get-CalTags $run) | Should -Not -Contain 'SHARED_MBX_CANDIDATE'
    }
}

Describe 'Card 030: the EUR 0 card of an account with measured activity is in no remediation package of its own' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\AssessmentText.psm1" -Force -DisableNameChecking
    }
    It 'the card is marked and puts the account in no package: <Name>' -ForEach @(
        @{ Name = 'sends mail';        Mail = @{ Send = 20; Receive = 30; Read = 0; Created = 0; Interacted = 0 }; TeamsWeb = $false; Swap = $true }
        @{ Name = 'receives mail';     Mail = @{ Send = 0;  Receive = 30; Read = 0; Created = 0; Interacted = 0 }; TeamsWeb = $false }
        @{ Name = 'reads mail';        Mail = @{ Send = 0;  Receive = 0;  Read = 4; Created = 0; Interacted = 0 }; TeamsWeb = $false; Swap = $true }
        @{ Name = 'Teams client use';  Mail = @{ Send = 0;  Receive = 0;  Read = 0; Created = 0; Interacted = 0 }; TeamsWeb = $true }
        @{ Name = 'mail and calendar'; Mail = @{ Send = 0;  Receive = 12; Read = 0; Created = 9; Interacted = 0 }; TeamsWeb = $false }
    ) {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Mail $Mail -TeamsWeb:$TeamsWeb)
        $card = Get-CalCard $run 'NEVER_SIGNED_IN'
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 2
        Assert-CalMoney $card[0].Savings 0 'the card'
        $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
        (Get-CalCsvRow $run).'Remediation Ineligible Tags' | Should -Match '(^|; )NEVER_SIGNED_IN(;|$)'
        $packages = Get-CalPackages $run
        $packages.Keys | Should -Not -Contain 'Reclaim never-used licenses'
        if ($Swap) { Assert-CalSwapOnly $run } else { ($packages.Values | ForEach-Object { $_ }) | Should -Not -Contain 'seat@contoso.com' }
    }
    It 'the short summary still states what the audit recorded, not a generic line' {
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Mail @{ Send = 0; Receive = 10; Read = 0; Created = 0; Interacted = 0 }
        $run = Invoke-CalSet $seat
        (Get-CalCard $run 'NEVER_SIGNED_IN')[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $shown = New-LoaAssessmentPresentation -Context $seat.Ctx -Recommendations $run.Recs -Row $run.Row -Evidence @{}
        $shown.Status | Should -Not -Be 'Legacy'
        $shown.Summary | Should -Match 'The audit recorded 10 messages received in 90 days\. No sends or reads were recorded\.'
        $shown.Summary | Should -Not -Match 'Check the conditions in the'
    }
    It 'where the card carries an open Exchange DLP question, the short summary keeps pointing at the finding' {
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Mail @{ Send = 0; Receive = 10; Read = 0; Created = 0; Interacted = 0 }
        $seat.Tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $false; DlpReadState = 'Failed'; DlpPolicies = @() }
        $run = Invoke-CalSet $seat
        $card = Get-CalCard $run 'NEVER_SIGNED_IN'
        $card[0].Text | Should -Match 'Verify the remaining Exchange DLP licence' -Because 'the seat must reach the note this test is about'
        $card[0].Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeFalse -Because 'a card that books nothing gets the note without the marker, so the summary has no deferral line of its own'
        $shown = New-LoaAssessmentPresentation -Context $seat.Ctx -Recommendations $run.Recs -Row $run.Row -Evidence @{}
        $shown.Summary | Should -Match 'Never Signed In finding.*Exchange data loss prevention'
        $shown.Summary | Should -Not -Match 'Check the conditions|consider reassigning'
        $shown.Details | Should -Match 'Verify the remaining Exchange DLP licence'
    }
    It '(control) the account with no activity at all stays booked in the package' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never)
        $card = Get-CalCard $run 'NEVER_SIGNED_IN'
        $card[0].Tier | Should -Be 1
        Assert-CalMoney $card[0].Savings 330.96d 'the card'
        $card[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        (Get-CalPackages $run)['Reclaim never-used licenses'] | Should -Be @('seat@contoso.com')
    }
    It '(control) inside the onboarding window the card keeps its package' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -AccountAgeDays 45 -Mail @{ Send = 20; Receive = 30; Read = 0; Created = 0; Interacted = 0 })
        (Get-CalTags $run) | Should -Be @('ONBOARDING_WATCH')
        $run.Recs[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        (Get-CalPackages $run)['Recheck onboarding-window accounts'] | Should -Be @('seat@contoso.com')
    }
}

Describe 'Cards 030 and 040: a meeting cell that cannot be read holds the whole-account card' {
    BeforeAll {
        $script:cuSentence = 'The email activity report holds no readable meeting count for this mailbox, so calendar use could not be checked.'
        function script:Assert-CuHeld {
            param($Run, [string]$Tag)
            $card = Get-CalCard $Run $Tag
            $card.Count | Should -Be 1
            Assert-CalMoney $card[0].Savings 0 "the $Tag card"
            $card[0].Tier | Should -Be 2 -Because 'the row builder books a Tier 1 card at EUR 0 at the whole annual cost'
            $card[0].Confidence | Should -BeExactly 'Review'
            $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
            $card[0].Metadata['CalendarUnreadHeld'] | Should -BeTrue
            foreach ($key in 'FlaggedSkus', 'HoldBlocked', 'ClaimsUnassessedCost') { $card[0].Metadata.ContainsKey($key) | Should -BeFalse -Because "a held card leaves no $key behind" }
            $card[0].Text.Contains($script:cuSentence) | Should -BeTrue
            $card[0].Text | Should -Match 'This card proposes no license change until the calendar is checked\.'
            $card[0].Text | Should -Not -Match 'removal|reassign|Workload Identity|Potential annual savings'
            Assert-CalMoney (Get-CalRowMoney $Run) 0 'the row'
            ((Get-CalPackages $Run).Values | ForEach-Object { $_ }) | Should -Not -Contain $Run.Seat.Ctx.UPN
        }
    }
    It '040, a dormant account: <Name>' -ForEach @(
        @{ Name = 'both cells blank';      Created = '';   Interacted = '' }
        @{ Name = 'blank beside a zero';   Created = '';   Interacted = 0 }
        @{ Name = 'invalid beside a zero'; Created = 0;    Interacted = 'x3' }
    ) {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Mail @{ Send = 0; Receive = 0; Read = 0; Created = $Created; Interacted = $Interacted })
        (Get-CalTags $run) | Should -Be @('DORMANT')
        Assert-CuHeld $run 'DORMANT'
        $run.Recs[0].Text | Should -Match '^No interactive sign-in for 100 days\.'
    }
    It '030, an account with no sign-in on record: <Name>' -ForEach @(
        @{ Name = 'both cells blank';      Created = '';   Interacted = '' }
        @{ Name = 'invalid beside a zero'; Created = 0;    Interacted = 'x3' }
    ) {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Mail @{ Send = 0; Receive = 0; Read = 0; Created = $Created; Interacted = $Interacted })
        (Get-CalTags $run) | Should -Be @('NEVER_SIGNED_IN')
        Assert-CuHeld $run 'NEVER_SIGNED_IN'
        $run.Recs[0].Text | Should -Match '^No interactive sign-in is on record\.'
    }
    It '030, the automation card is held as well: <Name>' -ForEach @(
        @{ Name = 'a service name';        Upn = 'svc_scan@contoso.com'; Verdict = '' }
        @{ Name = 'an automation reading'; Upn = 'seat@contoso.com';     Verdict = 'Automation' }
    ) {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm never -Upn $Upn -Verdict $Verdict -Mail @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = 0 })
        (Get-CalTags $run) | Should -Be @('AUTOMATION_ACCOUNT')
        Assert-CuHeld $run 'AUTOMATION_ACCOUNT'
    }
    It '040, the automation card of a service name is held as well' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Upn 'svc_scan@contoso.com' -Mail @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = 0 })
        (Get-CalTags $run) | Should -Contain 'AUTOMATION_ACCOUNT'
        Assert-CuHeld $run 'AUTOMATION_ACCOUNT'
    }
    It '040, the dormant administrator card is held as well' {
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Mail @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = 0 }
        $seat.Ctx.IsAdmin = $true; $seat.Ctx.AdminRoles = 'Global Administrator'; $seat.Ctx.AdminRolesDisplay = 'Global Administrator'
        $run = Invoke-CalSet $seat
        Assert-CuHeld $run 'DORMANT_ADMIN'
        $twin = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Mail @{ Send = 0; Receive = 0; Read = 0; Created = 0; Interacted = 0 }
        $twin.Ctx.IsAdmin = $true; $twin.Ctx.AdminRoles = 'Global Administrator'; $twin.Ctx.AdminRolesDisplay = 'Global Administrator'
        Assert-CalMoney (Get-CalCard (Invoke-CalSet $twin) 'DORMANT_ADMIN')[0].Savings 330.96d 'the same administrator beside a measured zero'
    }
    It 'on Microsoft 365 E3 no later card books in its place: <Arm>' -ForEach @(@{ Arm = 'dormant'; Tag = 'DORMANT' }, @{ Arm = 'never'; Tag = 'NEVER_SIGNED_IN' }) {
        $run = Invoke-CalSet (New-CalSeat -Skus 'SPE_E3' -Arm $Arm -Mail @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = '' })
        Assert-CuHeld $run $Tag
        @($run.Recs | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0
    }
    It 'the short summary names the open question' {
        Import-Module "$PSScriptRoot\..\modules\AssessmentText.psm1" -Force -DisableNameChecking
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Mail @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = '' }
        $run = Invoke-CalSet $seat
        $shown = New-LoaAssessmentPresentation -Context $seat.Ctx -Recommendations $run.Recs -Row $run.Row -Evidence @{}
        $shown.Status | Should -Not -Be 'Legacy'
        $shown.Summary | Should -Match 'The email activity report gave no readable meeting count for this mailbox\. Check its calendar before considering the removal of all licenses of this account\.'
    }
    It 'the hold stamp of a booked card on a litigation hold does not survive: <Arm>' -ForEach @(@{ Arm = 'dormant'; Tag = 'DORMANT' }, @{ Arm = 'never'; Tag = 'NEVER_SIGNED_IN' }) {
        $booked = Get-CalCard (Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm $Arm -LitigationHold)) $Tag
        Assert-CalMoney $booked[0].Savings 330.96d 'the same account beside a measured zero'
        $booked[0].Metadata['HoldBlocked'] | Should -BeTrue -Because 'the booked card on a confirmed hold carries the stamp this test is about'
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm $Arm -LitigationHold -Mail @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = 0 })
        Assert-CuHeld $run $Tag
    }
    It 'the Dynamics 365 claim of a booked card does not survive: <Arm>' -ForEach @(@{ Arm = 'dormant'; Tag = 'DORMANT' }, @{ Arm = 'never'; Tag = 'NEVER_SIGNED_IN' }) {
        $twin = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK', 'DYN365_ENTERPRISE_SALES' -Arm $Arm)
        $booked = Get-CalCard $twin $Tag
        Assert-CalMoney $booked[0].Savings 1422.96d 'the same account beside a measured zero'
        Assert-CalMoney $booked[0].Metadata['ClaimsUnassessedCost'] 1092d 'the claim this test is about'
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK', 'DYN365_ENTERPRISE_SALES' -Arm $Arm -Mail @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = 0 })
        Assert-CuHeld $run $Tag
        Assert-CalMoney $run.Row.'Unassessed Licence Claimed (EUR)' 0 'the claimed Dynamics 365 amount of the row'
    }
    It 'beside the held card a duplicate license books its own case, as beside every card of 030 and 040 that books nothing: <Arm>' -ForEach @(@{ Arm = 'dormant'; Tag = 'DORMANT' }, @{ Arm = 'never'; Tag = 'NEVER_SIGNED_IN' }) {
        $twin = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK', 'EXCHANGESTANDARD' -Arm $Arm)
        Assert-CalMoney (Get-CalRowMoney $twin) 372.96d 'the whole account beside a measured zero'
        @($twin.Recs | Where-Object { $_.Tag -eq 'DUPLICATE' -and $_.Savings -gt 0 }).Count | Should -Be 0 -Because 'a booked removal keeps the duplicate card down'
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK', 'EXCHANGESTANDARD' -Arm $Arm -Mail @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = 0 })
        $held = Get-CalCard $run $Tag
        Assert-CalMoney $held[0].Savings 0 'the held card'
        $held[0].Tier | Should -Be 2
        $held[0].Metadata['CalendarUnreadHeld'] | Should -BeTrue
        @($run.Recs | Where-Object { $_.Savings -gt 0 } | ForEach-Object { $_.Tag }) | Should -Be @('DUPLICATE')
        Assert-CalMoney (Get-CalRowMoney $run) 42d 'the row: the second Exchange license alone'
    }
    It 'beside a booked duplicate license the short summary asks about the calendar for the removal of all licenses, not for every change: <Arm>' -ForEach @(@{ Arm = 'dormant' }, @{ Arm = 'never' }) {
        Import-Module "$PSScriptRoot\..\modules\AssessmentText.psm1" -Force -DisableNameChecking
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK', 'EXCHANGESTANDARD' -Arm $Arm -Mail @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = 0 }
        $run = Invoke-CalSet $seat
        @($run.Recs | Where-Object { $_.Tag -eq 'DUPLICATE' -and $_.Savings -gt 0 }).Count | Should -Be 1 -Because 'the seat must carry a booked license change beside the held card'
        $shown = New-LoaAssessmentPresentation -Context $seat.Ctx -Recommendations $run.Recs -Row $run.Row -Evidence @{}
        $shown.Status | Should -Not -Be 'Legacy'
        "$($shown.Summary) $($shown.Details)" | Should -Match 'Check its calendar before considering the removal of all licenses of this account\.'
        "$($shown.Summary) $($shown.Details)" | Should -Not -Match 'before any license change' -Because 'another card on the row still proposes one'
    }
    It 'on a quiet telephone suite the booked card carries no open question, so the hold has none to drop: <Arm>' -ForEach @(@{ Arm = 'dormant'; Tag = 'DORMANT' }, @{ Arm = 'never'; Tag = 'NEVER_SIGNED_IN' }) {
        $build = {
            param($Mail)
            $seat = New-CalSeat -Skus 'SPE_E5' -Arm $Arm -Mail $Mail
            $seat.Tenant.AvailableData = [string[]](@($seat.Tenant.AvailableData) + 'PstnData')
            $seat.Tenant.PstnCallProfile = @{ $seat.Ctx.UPN = @{ Domestic = 0; International = 0; Unknown = 0; Total = 0; Conference = 0; DirectRouting = 0 } }
            $seat.Tenant.PstnDataComplete = $true; $seat.Tenant.PstnDirectRoutingLoaded = $true; $seat.Tenant.PstnDirectRoutingComplete = $true; $seat.Tenant.PstnWindowDays = 90
            Invoke-CalSet $seat
        }
        $booked = Get-CalCard (& $build $script:calZeroMail) $Tag
        Assert-CalMoney $booked[0].Savings 732.48d 'the twin beside a measured zero books, with the request to verify the number'
        $booked[0].Text | Should -Match 'verify that no assigned telephone number or operational phone service depends on Teams\.'
        $booked[0].Text | Should -Not -Match 'Verify the (remaining Exchange DLP licence|telephone service)[^.]*\.' -Because 'only a gate that blocks writes that sentence, and it leaves the card at EUR 0'
        Assert-CuHeld (& $build @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = 0 }) $Tag
    }
    It 'a card the Exchange DLP gate already holds keeps that question and is not rewritten: <Arm>' -ForEach @(@{ Arm = 'dormant'; Tag = 'DORMANT' }, @{ Arm = 'never'; Tag = 'NEVER_SIGNED_IN' }) {
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm $Arm -Mail @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = 0 }
        $seat.Tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $false; DlpReadState = 'Failed'; DlpPolicies = @() }
        $run = Invoke-CalSet $seat
        $card = Get-CalCard $run $Tag
        Assert-CalMoney $card[0].Savings 0 'the card'
        $card[0].Text | Should -Match 'Verify the remaining Exchange DLP licence before removing the license\.'
        $card[0].Metadata.ContainsKey('CalendarUnreadHeld') | Should -BeFalse
        $card[0].Text.Contains($script:cuSentence) | Should -BeFalse
        Assert-CalMoney (Get-CalRowMoney $run) 0 'the row'
    }
    It 'recent Copilot use is asked first, and the card then names that question alone' {
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Mail @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = 0 }
        $seat.Ctx.CopilotUsage = [pscustomobject]@{ 'Report Refresh Date' = '2026-11-30'; 'Report Period' = '90'; 'Word Copilot Last Activity Date' = '2026-11-20' }
        $card = Get-CalCard (Invoke-CalSet $seat) 'DORMANT'
        Assert-CalMoney $card[0].Savings 0 'the card'
        $card[0].Metadata['CopilotUseHeld'] | Should -BeTrue
        $card[0].Metadata.ContainsKey('CalendarUnreadHeld') | Should -BeFalse
        $card[0].Text | Should -Match 'This card proposes no license change until that use is reviewed\.'
    }
    It 'the calendar is asked before an administrator role that could not be confirmed' {
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Mail @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = 0 }
        $seat.Ctx.MissingDataSources = [string[]](@($seat.Ctx.MissingDataSources | Where-Object { $_ }) + 'AdminRoles')
        $run = Invoke-CalSet $seat
        Assert-CuHeld $run 'DORMANT'
        $run.Recs[0].Metadata.ContainsKey('AdminEvidenceHeld') | Should -BeFalse
        $twin = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant
        $twin.Ctx.MissingDataSources = [string[]](@($twin.Ctx.MissingDataSources | Where-Object { $_ }) + 'AdminRoles')
        (Get-CalCard (Invoke-CalSet $twin) 'DORMANT')[0].Metadata['AdminEvidenceHeld'] | Should -BeTrue -Because 'beside a measured zero the role question is the one left'
    }
    It 'a card the telephone gate already holds keeps that question and is not rewritten' {
        $run = Invoke-CalSet (New-CalSeat -Skus 'SPE_E5' -Arm dormant -Mail @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = 0 })
        $card = Get-CalCard $run 'DORMANT'
        Assert-CalMoney $card[0].Savings 0 'the card'
        $card[0].Text | Should -Match 'Verify the telephone service of this account first\.'
        $card[0].Metadata.ContainsKey('CalendarUnreadHeld') | Should -BeFalse
        $card[0].Text.Contains($script:cuSentence) | Should -BeFalse
        Assert-CalMoney (Get-CalRowMoney $run) 0 'the row'
    }
    It '(control) a measured zero, a missing column and a missing row are not held: <Name>, <Arm>' -ForEach @(
        foreach ($arm in @{ Arm = 'dormant'; Tag = 'DORMANT' }, @{ Arm = 'never'; Tag = 'NEVER_SIGNED_IN' }) {
            @{ Name = 'measured zero';  Mail = @{ Send = 0; Receive = 0; Read = 0; Created = 0; Interacted = 0 }; Arm = $arm.Arm; Tag = $arm.Tag }
            @{ Name = 'columns absent'; Mail = @{ Send = 0; Receive = 0; Read = 0 };                              Arm = $arm.Arm; Tag = $arm.Tag }
            @{ Name = 'no report row';  Mail = $null;                                                             Arm = $arm.Arm; Tag = $arm.Tag }
        }
    ) {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm $Arm -Mail $Mail)
        $card = Get-CalCard $run $Tag
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 1
        Assert-CalMoney $card[0].Savings 330.96d 'the card'
        $card[0].Metadata.ContainsKey('CalendarUnreadHeld') | Should -BeFalse
    }
    It '(control) the shared-mailbox conversion is not held on an unread cell, since a shared mailbox keeps its calendar: <Arm>' -ForEach @(@{ Arm = 'dormant' }, @{ Arm = 'never' }) {
        $run = Invoke-CalSet (New-CalSeat -Skus 'ENTERPRISEPACK' -Arm $Arm -MailboxMB 200 -Mail @{ Send = 0; Receive = 150; Read = 0; Created = ''; Interacted = '' })
        (Get-CalTags $run) | Should -Be @('SHARED_MBX_CANDIDATE')
        Assert-CalMoney $run.Recs[0].Savings 330.96d 'the conversion'
        $run.Recs[0].Tier | Should -Be 1
        $run.Recs[0].Metadata.ContainsKey('CalendarUnreadHeld') | Should -BeFalse
    }
    It '(control) a card of another scenario with the same tag name is left alone' {
        $rec = [Recommendation]::new(); $rec.Tag = 'DORMANT'; $rec.Savings = 100d; $rec.Tier = 1; $rec.Confidence = 'High'; $rec.Text = 'other'
        $seat = New-CalSeat -Skus 'ENTERPRISEPACK' -Arm dormant -Mail @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = '' }
        Set-LoaCalendarUnreadHold -Rec $rec -Ctx $seat.Ctx -ScenarioTag 'BUNDLE_OPPORTUNITY'
        Assert-CalMoney $rec.Savings 100d 'the card of another scenario'
        Set-LoaCalendarUnreadHold -Rec $rec -Ctx $seat.Ctx -ScenarioTag 'DORMANT'
        Assert-CalMoney $rec.Savings 0 'the card of 040'
    }
}

# Register item 5, second half (cards 050, 135 and 278). The rule of 030 and 040 above, extended: a booked card of 050 and the Mail
# Contact conversion of 135 rest on a quiet calendar, so a blank or invalid meeting cell holds them at EUR 0. Card 278 does not rest on
# it: Microsoft 365 Business Standard keeps the mailbox and its calendar, and the card books the same figure beside a positive count.
Describe 'Cards 050, 135 and 278: a meeting cell that cannot be read' {
    BeforeAll {
        $script:cvUnread = 'The email activity report holds no readable meeting count for this mailbox, so calendar use could not be checked.'
        $script:cvBlank = @{ Send = 0; Receive = 0; Read = 0; Created = ''; Interacted = 0 }
        $script:cvNine = @{ Send = 0; Receive = 0; Read = 0; Created = 9; Interacted = 0 }
        $script:cvFwd = 'desk@partner.example'
        # The booking shapes of 050. The last interactive sign-in of the recent arm lies 10 days back, which 050 reads as recent: it then
        # proposes a smaller plan or nothing. 60 days back under a 90-day window is its whole-account case.
        function script:New-CvIdle {
            param([string]$Case, [AllowNull()][hashtable]$Mail = $script:calZeroMail, [switch]$LitigationHold, [switch]$BigMailbox, [string[]]$Extra = @())
            $base = if ($Case -eq 'business') { 'O365_BUSINESS_PREMIUM' } else { 'ENTERPRISEPACK' }
            $seat = New-CalSeat -Skus (@($base) + $Extra) -Mail $Mail -OdSync:($Case -eq 'sync') -LitigationHold:$LitigationHold -BigMailbox:$BigMailbox
            if ($Case -in 'removal', 'sync') { $seat.Ctx.DaysSinceSignIn = 60; $seat.Tenant.InactiveSignInDays = 90 }
            if ($Case -eq 'business') { $seat.Tenant.TenantFamily = 'Business'; $seat.Tenant.BusinessFamilyConsumed = 10 }
            return $seat
        }
        function script:New-CvForward {
            param([string]$Arm, [AllowNull()][hashtable]$Mail = $script:calZeroMail, [string[]]$Skus = @('EXCHANGESTANDARD'), [switch]$LitigationHold)
            return New-CalSeat -Skus $Skus -Arm $Arm -Forward $script:cvFwd -TeamsWeb:($Arm -eq 'recent') -Mail $Mail -LitigationHold:$LitigationHold
        }
        function script:New-CvBundle {
            param([string]$Family, [hashtable]$Mail, [string[]]$Skus, [string]$Forward = '')
            $seat = New-CalSeat -Skus $Skus -Mail $Mail -TeamsWeb -Forward $Forward
            $seat.Tenant.TenantFamily = $Family; $seat.Tenant.BusinessFamilyConsumed = 10
            return $seat
        }
        function script:Assert-CvHeld {
            param($Run, [string]$Tag, [string]$Starts, [string]$Ends, [string[]]$OtherPackages = @())
            $card = Get-CalCard $Run $Tag
            $card.Count | Should -Be 1 -Because 'the card stays, so a card that stands down on its presence stays down'
            Assert-CalMoney $card[0].Savings 0 "the $Tag card"
            $card[0].Tier | Should -Be 2 -Because 'the row builder books a Tier 1 card at EUR 0 at the whole annual cost'
            $card[0].Confidence | Should -BeExactly 'Review'
            $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
            $card[0].Metadata['CalendarUnreadHeld'] | Should -BeTrue
            foreach ($key in 'FlaggedSkus', 'HoldBlocked', 'NoActRightsizeSave', 'RightSizeTargetSku') { $card[0].Metadata.ContainsKey($key) | Should -BeFalse -Because "a held card leaves no $key behind" }
            $card[0].Text | Should -BeExactly "$Starts $($script:cvUnread) $Ends"
            "$($Run.Row.'Savings Breakdown')" | Should -Not -Match $Tag
            $packages = Get-CalPackages $Run
            @($packages.Keys | Where-Object { $packages[$_] -contains $Run.Seat.Ctx.UPN } | Sort-Object) | Should -Be $OtherPackages -Because 'no package acts on a held card'
        }
        $script:cvNoChange = 'This card proposes no license change until the calendar is checked.'
        $script:cvNoContact = 'A free Mail Contact has no calendar, so that conversion is not proposed until the calendar is checked.'
        $script:cvColdStep = 'The email activity report holds no readable meeting count for this mailbox, so check its calendar before converting the mailbox or changing the license.'
        $script:cvIdleLead = @{
            NO_ACTIVITY     = 'No email, Teams, OneDrive or SharePoint activity was recorded in the report period.'
            BACKGROUND_SYNC = 'OneDrive synced 5 files in the background.'
        }
        function script:Get-CvSummary {
            param($Run)
            Import-Module "$PSScriptRoot\..\modules\AssessmentText.psm1" -Force -DisableNameChecking
            $shown = New-LoaAssessmentPresentation -Context $Run.Seat.Ctx -Recommendations $Run.Recs -Row $Run.Row -Evidence @{}
            $shown.Status | Should -Not -Be 'Legacy'
            return "$($shown.Summary) $($shown.Details)"
        }
    }

    It '050, <Case>, <Name>: the card is held at EUR 0' -ForEach @(
        foreach ($shape in @{ Case = 'smaller plan'; Tag = 'NO_ACTIVITY' }, @{ Case = 'business'; Tag = 'NO_ACTIVITY' }, @{ Case = 'removal'; Tag = 'NO_ACTIVITY' }, @{ Case = 'sync'; Tag = 'BACKGROUND_SYNC' }) {
            @{ Case = $shape.Case; Tag = $shape.Tag; Name = 'both cells blank';      Created = ''; Interacted = '' }
            @{ Case = $shape.Case; Tag = $shape.Tag; Name = 'blank beside a zero';   Created = ''; Interacted = 0 }
            @{ Case = $shape.Case; Tag = $shape.Tag; Name = 'invalid beside a zero'; Created = 0;  Interacted = 'x3' }
        }
    ) {
        $run = Invoke-CalSet (New-CvIdle $Case -Mail @{ Send = 0; Receive = 0; Read = 0; Created = $Created; Interacted = $Interacted })
        Assert-CvHeld $run $Tag $script:cvIdleLead[$Tag] $script:cvNoChange
        (Get-CalTags $run) | Should -Be (Get-CalTags (Invoke-CalSet (New-CvIdle $Case))) -Because 'the held card lets no other card in and drives none out'
        Assert-CalMoney (Get-CalRowMoney $run) 0 'the row'
        $run.Row.'Assessment Tier' | Should -Be 2
    }
    It '(control) 050, <Case>, <Name>: the card books EUR <Books> at Tier 1' -ForEach @(
        foreach ($shape in @{ Case = 'smaller plan'; Tag = 'NO_ACTIVITY'; Books = 226.56d }, @{ Case = 'business'; Tag = 'NO_ACTIVITY'; Books = 48.48d },
            @{ Case = 'removal'; Tag = 'NO_ACTIVITY'; Books = 330.96d }, @{ Case = 'sync'; Tag = 'BACKGROUND_SYNC'; Books = 330.96d }) {
            @{ Case = $shape.Case; Tag = $shape.Tag; Books = $shape.Books; Name = 'measured zero';  Mail = @{ Send = 0; Receive = 0; Read = 0; Created = 0; Interacted = 0 } }
            @{ Case = $shape.Case; Tag = $shape.Tag; Books = $shape.Books; Name = 'columns absent'; Mail = @{ Send = 0; Receive = 0; Read = 0 } }
            @{ Case = $shape.Case; Tag = $shape.Tag; Books = $shape.Books; Name = 'no report row';  Mail = $null }
        }
    ) {
        $run = Invoke-CalSet (New-CvIdle $Case -Mail $Mail)
        $card = Get-CalCard $run $Tag
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 1
        Assert-CalMoney $card[0].Savings $Books 'the card'
        Assert-CalMoney (Get-CalRowMoney $run) $Books 'the row'
        $card[0].Metadata.ContainsKey('CalendarUnreadHeld') | Should -BeFalse
        ((Get-CalPackages $run).Values | ForEach-Object { $_ }) | Should -Contain $run.Seat.Ctx.UPN
    }
    It '(control) 050, <Case>: a positive meeting count takes the card away, as before' -ForEach @(@{ Case = 'smaller plan' }, @{ Case = 'business' }, @{ Case = 'removal' }, @{ Case = 'sync' }) {
        $run = Invoke-CalSet (New-CvIdle $Case -Mail $script:cvNine)
        @(Get-CalTags $run | Where-Object { $_ -in 'NO_ACTIVITY', 'BACKGROUND_SYNC' }).Count | Should -Be 0
        @($run.Recs | Where-Object { $_.Metadata.ContainsKey('CalendarUnreadHeld') }).Count | Should -Be 0
    }
    It '050: a card the Exchange DLP gate already holds keeps that question and is not rewritten' {
        $seat = New-CvIdle 'removal' -Mail $script:cvBlank
        $seat.Tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $false; DlpReadState = 'Failed'; DlpPolicies = @() }
        $card = Get-CalCard (Invoke-CalSet $seat) 'NO_ACTIVITY'
        Assert-CalMoney $card[0].Savings 0 'the card'
        $card[0].Text | Should -Match 'Verify the remaining Exchange DLP licence'
        $card[0].Text.Contains($script:cvUnread) | Should -BeFalse
        $card[0].Metadata.ContainsKey('CalendarUnreadHeld') | Should -BeFalse
    }
    It '050: the short summary of <Case> asks for the calendar and names no plan' -ForEach @(
        @{ Case = 'smaller plan'; Asks = 'Check its calendar before treating this account as unused\.' }
        @{ Case = 'removal';      Asks = 'Check its calendar before treating this account as unused\.' }
        @{ Case = 'sync';         Asks = 'Check its calendar before considering the removal of all licenses of this account\.' }
    ) {
        $shown = Get-CvSummary (Invoke-CalSet (New-CvIdle $Case -Mail $script:cvBlank))
        $shown | Should -Match "The email activity report gave no readable meeting count for this mailbox\. $Asks"
        $shown | Should -Not -Match 'Office 365 E1|smaller plan'
    }
    It '050: the storage card beside a held card does not propose removing the license: <Case>' -ForEach @(@{ Case = 'smaller plan' }, @{ Case = 'removal' }) {
        $held = Get-CalCard (Invoke-CalSet (New-CvIdle $Case -BigMailbox -Mail $script:cvBlank)) 'COLD_STORAGE'
        $held.Count | Should -Be 1
        $held[0].Text | Should -Match ([regex]::Escape($script:cvColdStep))
        $held[0].Text | Should -Not -Match 'Consider converting|removing the license|until the calendar|right-size assessment' -Because 'the held card beside it names no smaller plan'
        $twin = Get-CalCard (Invoke-CalSet (New-CvIdle $Case -BigMailbox)) 'COLD_STORAGE'
        $twin[0].Text | Should -Match $(if ($Case -eq 'removal') { 'and removing the license\.' } else { 'separate right-size assessment' }) -Because 'beside a measured zero the advice stays'
        $twin[0].Text | Should -Not -Match 'calendar'
    }
    It '050: beside a move the mailbox quota blocks, the storage card asks for the calendar and does not name it as the cause' {
        $seat = New-CvIdle 'smaller plan' -Mail $script:cvBlank
        $seat.Ctx.MailboxSizeMB = 60 * 1024
        $run = Invoke-CalSet $seat
        $move = (Get-CalCard $run 'NO_ACTIVITY')[0]
        $move.Text | Should -Match 'is not viable: the primary mailbox \(60 GB\) exceeds the 50 GB quota'
        $move.Metadata.ContainsKey('CalendarUnreadHeld') | Should -BeFalse -Because 'the quota holds this card, not the calendar'
        $cold = (Get-CalCard $run 'COLD_STORAGE')[0].Text
        $cold | Should -Match ([regex]::Escape($script:cvColdStep))
        $cold | Should -Not -Match 'not proposed|because'
    }
    It '050: a held card carries no note about the figure or the move it no longer proposes' {
        $note = 'The account is excluded from a policy whose group list was incomplete. The estimate retains a provisional licensing allowance.'
        $runs = foreach ($mail in $script:calZeroMail, $script:cvBlank) {
            $seat = New-CalSeat -Skus 'SPE_E3', 'WIN10_VDA_E3' -Mail $mail
            $seat.Tenant.AvdEvidence = @{ Loaded = $false }; $seat.Tenant.UserLicenseOffTokensMap = @{}
            $view = Get-LoaCaEvidenceView $seat.Ctx
            $view.General.Note = $note; $view.General.State = 'Unknown'
            $seat.Ctx.CaScopeEvidence = $view
            Invoke-CalSet $seat
        }
        $booked = (Get-CalCard $runs[0] 'NO_ACTIVITY')[0]
        $booked.Savings | Should -BeGreaterThan 0
        $booked.Text.Contains($note) | Should -BeTrue -Because 'the booked card carries the note this test is about'
        $booked.Metadata['AvdKeeperSku'] | Should -BeExactly 'WIN10_VDA_E3'
        $held = (Get-CalCard $runs[1] 'NO_ACTIVITY')[0]
        $held.Metadata['CalendarUnreadHeld'] | Should -BeTrue
        $held.Text | Should -BeExactly "$($script:cvIdleLead['NO_ACTIVITY']) $($script:cvUnread) $($script:cvNoChange)"
        (Get-CvSummary $runs[0]) | Should -Match 'which covers Azure Virtual Desktop access'
        (Get-CvSummary $runs[1]) | Should -Not -Match 'licensing allowance|which covers Azure Virtual Desktop access'
    }

    It '135, <Arm>, <Name>: the conversion is held at EUR 0 and the forward is still named' -ForEach @(
        foreach ($arm in 'recent', 'dormant', 'never') {
            @{ Arm = $arm; Name = 'both cells blank';      Created = ''; Interacted = '' }
            @{ Arm = $arm; Name = 'blank beside a zero';   Created = ''; Interacted = 0 }
            @{ Arm = $arm; Name = 'invalid beside a zero'; Created = 0;  Interacted = 'x3' }
        }
    ) {
        $run = Invoke-CalSet (New-CvForward $Arm -Mail @{ Send = 0; Receive = 0; Read = 0; Created = $Created; Interacted = $Interacted })
        Assert-CvHeld $run 'FORWARDING_MAILBOX' 'This mailbox forwards its mail to desk@partner.example.' $script:cvNoContact
        Assert-CalMoney (Get-CalRowMoney $run) 0 'the row'
        @($run.Recs | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0
    }
    It '(control) 135, <Arm>, <Name>: the row books the mailbox once, EUR 42.00' -ForEach @(
        foreach ($arm in 'recent', 'dormant', 'never') {
            @{ Arm = $arm; Name = 'measured zero';  Mail = @{ Send = 0; Receive = 0; Read = 0; Created = 0; Interacted = 0 } }
            @{ Arm = $arm; Name = 'columns absent'; Mail = @{ Send = 0; Receive = 0; Read = 0 } }
        }
    ) {
        $run = Invoke-CalSet (New-CvForward $Arm -Mail $Mail)
        Assert-CalMoney (Get-CalRowMoney $run) 42d 'the row'
        @($run.Recs | Where-Object { $_.Metadata.ContainsKey('CalendarUnreadHeld') }).Count | Should -Be 0
    }
    It '135 on Office 365 E3, dormant: card 135 no longer books what card 040 withheld' {
        Assert-CalMoney (Get-CalRowMoney (Invoke-CalSet (New-CvForward 'dormant' -Skus 'ENTERPRISEPACK'))) 330.96d 'the row beside a measured zero'
        $run = Invoke-CalSet (New-CvForward 'dormant' -Skus 'ENTERPRISEPACK' -Mail $script:cvBlank)
        (Get-CalCard $run 'DORMANT')[0].Metadata['CalendarUnreadHeld'] | Should -BeTrue
        Assert-CvHeld $run 'FORWARDING_MAILBOX' 'This mailbox forwards its mail to desk@partner.example.' $script:cvNoContact
        Assert-CalMoney (Get-CalRowMoney $run) 0 'the row'
    }
    It '135 on Office 365 E3, signed in: beside the held card the row books what it books beside a positive count' {
        $used = Invoke-CalSet (New-CvForward 'recent' -Skus 'ENTERPRISEPACK' -Mail $script:cvNine)
        Assert-CalMoney (Get-CalRowMoney $used) 226.56d 'the row beside a positive count'
        $run = Invoke-CalSet (New-CvForward 'recent' -Skus 'ENTERPRISEPACK' -Mail $script:cvBlank)
        Assert-CvHeld $run 'FORWARDING_MAILBOX' 'This mailbox forwards its mail to desk@partner.example.' $script:cvNoContact -OtherPackages 'Downgrade E3 to E1'
        "$($run.Row.'Savings Breakdown')" | Should -BeExactly 'E3_TO_E1=226.56'
        Assert-CalMoney (Get-CalRowMoney $run) 226.56d 'the row: a move to a plan that keeps the mailbox and its calendar'
    }
    It '135: the hold stamp of a booked conversion on a litigation hold does not survive' {
        (Get-CalCard (Invoke-CalSet (New-CvForward 'recent' -LitigationHold)) 'FORWARDING_MAILBOX')[0].Metadata['HoldBlocked'] | Should -BeTrue -Because 'the booked card carries the stamp this test is about'
        Assert-CvHeld (Invoke-CalSet (New-CvForward 'recent' -LitigationHold -Mail $script:cvBlank)) 'FORWARDING_MAILBOX' 'This mailbox forwards its mail to desk@partner.example.' $script:cvNoContact
    }
    It '135, <Arm>: a conversion that earlier cards already count in full is held too' -ForEach @(@{ Arm = 'recent' }, @{ Arm = 'dormant' }) {
        $twin = Invoke-CalSet (New-CvForward $Arm -Skus 'POWER_BI_PRO')
        $card = (Get-CalCard $twin 'FORWARDING_MAILBOX')[0]
        Assert-CalMoney $card.Savings 0 'the netted card'
        $card.Text | Should -Match 'Converting to a free Mail Contact'
        $card.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse -Because 'beside a measured zero the conversion is still proposed'
        $run = Invoke-CalSet (New-CvForward $Arm -Skus 'POWER_BI_PRO' -Mail $script:cvBlank)
        Assert-CvHeld $run 'FORWARDING_MAILBOX' 'This mailbox forwards its mail to desk@partner.example.' $script:cvNoContact -OtherPackages 'Reclaim unused add-on licenses'
        "$($run.Row.'Savings Breakdown')" | Should -BeExactly 'INACTIVE_ADDON=145.20'
        Assert-CalMoney (Get-CalRowMoney $run) 145.2d 'the row: the add-on reclaim does not rest on the calendar'
    }
    It '135: a card a mail read already holds is not rewritten' {
        $card = Get-CalCard (Invoke-CalSet (New-CvForward 'recent' -Mail @{ Send = 0; Receive = 0; Read = 1; Created = ''; Interacted = '' })) 'FORWARDING_MAILBOX'
        Assert-CalMoney $card[0].Savings 0 'the card'
        $card[0].Text | Should -Match 'recorded 1 read action'
        $card[0].Metadata.ContainsKey('CalendarUnreadHeld') | Should -BeFalse
    }
    It '135: the short summary asks for the calendar before the change to a mail contact' {
        Get-CvSummary (Invoke-CalSet (New-CvForward 'recent' -Mail $script:cvBlank)) |
            Should -Match 'The email activity report gave no readable meeting count for this mailbox\. Check its calendar before considering the change to a mail contact\.'
    }

    It '(control) 278, <Name>: a blank cell books what a positive count books, and card 275 books beside a measured zero' -ForEach @(
        @{ Name = 'Apps for Enterprise'; Family = 'Mixed';    Apps = 'OFFICESUBSCRIPTION'; Books = 83.16d }
        @{ Name = 'Apps for Business';   Family = 'Business'; Apps = 'O365_BUSINESS';      Books = 27.72d }
    ) {
        foreach ($mail in $script:cvBlank, $script:cvNine) {
            $run = Invoke-CalSet (New-CvBundle $Family $mail 'EXCHANGESTANDARD', $Apps)
            $card = Get-CalCard $run 'BUNDLE_OPPORTUNITY'
            Assert-CalMoney $card[0].Savings $Books '278'
            $card[0].Metadata.ContainsKey('CalendarUnreadHeld') | Should -BeFalse
            Assert-CalMoney (Get-CalRowMoney $run) $Books 'the row'
        }
        $zero = Invoke-CalSet (New-CvBundle $Family $script:calZeroMail 'EXCHANGESTANDARD', $Apps)
        (Get-CalTags $zero) | Should -Not -Contain 'BUNDLE_OPPORTUNITY'
        "$($zero.Row.'Savings Breakdown')" | Should -BeExactly 'EXO_SHELFWARE=42.00'
    }
    It '(control) 278 on Exchange Kiosk books the same whatever the meeting cells hold' {
        foreach ($mail in $script:cvBlank, $script:calZeroMail, $script:cvNine) {
            Assert-CalMoney (Get-CalCard (Invoke-CalSet (New-CvBundle 'Business' $mail 'EXCHANGEDESKLESS', 'O365_BUSINESS')) 'BUNDLE_OPPORTUNITY')[0].Savings 6.48d '278'
        }
    }
    It '278 beside a held forwarding mailbox books its own smaller figure, as beside a positive count' {
        Assert-CalMoney (Get-CalRowMoney (Invoke-CalSet (New-CvBundle 'Business' $script:calZeroMail 'EXCHANGESTANDARD', 'O365_BUSINESS' -Forward $script:cvFwd))) 180.6d 'the conversion beside a measured zero'
        foreach ($mail in $script:cvBlank, $script:cvNine) {
            $run = Invoke-CalSet (New-CvBundle 'Business' $mail 'EXCHANGESTANDARD', 'O365_BUSINESS' -Forward $script:cvFwd)
            "$($run.Row.'Savings Breakdown')" | Should -BeExactly 'BUNDLE_OPPORTUNITY=27.72'
            Assert-CalMoney (Get-CalRowMoney $run) 27.72d 'the row'
        }
    }
}
