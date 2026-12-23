using module ..\modules\Classes.psm1

# Audit finding 29: card 135 proposes a Mail Contact for a forwarding mailbox only where the email report shows a measured 0 for
# sends and for reads, and nothing that runs after it turns the held conversion back into a removal.
#
# HOW THE SEATS ARE BUILT. A raw email report row goes through the real Build-UserContext, the whole scenario set in order, the
# real row, a CSV round trip and the real remediation plan. Synthetic contoso seats, production email thresholds (50 / 500).
#
# A test marked (control) passes on master 05c07b1: it is there so that the change cannot satisfy the others by removing what
# must stay.

BeforeDiscovery {
    $script:fmeCells = @(
        @{ Cell = 0;                     State = 'Measured';    Value = 0L }
        @{ Cell = '0';                   State = 'Measured';    Value = 0L }
        @{ Cell = ' 0 ';                 State = 'Measured';    Value = 0L }
        @{ Cell = '1';                   State = 'Measured';    Value = 1L }
        @{ Cell = '2147483648';          State = 'Measured';    Value = 2147483648L }
        @{ Cell = '';                    State = 'ValueUnread'; Value = $null }
        @{ Cell = '  ';                  State = 'ValueUnread'; Value = $null }
        @{ Cell = $null;                 State = 'ValueUnread'; Value = $null }
        @{ Cell = '-1';                  State = 'ValueUnread'; Value = $null }
        @{ Cell = 'x3';                  State = 'ValueUnread'; Value = $null }
        @{ Cell = '1.0';                 State = 'ValueUnread'; Value = $null }
        @{ Cell = '9223372036854775808'; State = 'ValueUnread'; Value = $null }
    )
    # Every mail reading that holds the conversion, in both arms. Says = what the card states; Not = what it must not.
    $script:fmeHeld = @(foreach ($arm in 'low-email', 'dormant') {
        @{ Arm = $arm; Name = 'one send';          Mail = @{ Send = 1; Receive = 7; Read = 0 };   Says = 'recorded 1 send action during', 'does not identify who or what sent'; Not = 'read action', 'no valid' }
        @{ Arm = $arm; Name = 'one read';          Mail = @{ Send = 0; Receive = 7; Read = 1 };   Says = @('recorded 1 read action during'); Not = 'send action', 'who or what sent', 'no valid' }
        @{ Arm = $arm; Name = 'sends and reads';   Mail = @{ Send = 3; Receive = 7; Read = 65 };  Says = 'recorded 3 send actions and 65 read actions during', 'does not identify who or what sent'; Not = @('no valid') }
        @{ Arm = $arm; Name = 'a blank send';      Mail = @{ Send = ''; Receive = 7; Read = 0 };  Says = @('gives no valid send count for this mailbox'); Not = 'recorded', 'emails\)', 'no email was sent' }
        @{ Arm = $arm; Name = 'no read column';    Mail = @{ Send = 0; Receive = 7 };             Says = @('gives no valid read count for this mailbox'); Not = @('recorded') }
        @{ Arm = $arm; Name = 'both unreadable';   Mail = @{ Send = 'x3'; Receive = 7; Read = '-1' }; Says = @('gives no valid send or read count for this mailbox'); Not = @('recorded') }
        @{ Arm = $arm; Name = 'a read beside a blank send'; Mail = @{ Send = ''; Receive = 7; Read = 2 }; Says = 'recorded 2 read actions during', 'gives no valid send count'; Not = 'send action', 'emails\)' }
        @{ Arm = $arm; Name = 'no report row';     Mail = $null;                                  Says = @('email activity report holds no row for the mailbox'); Not = 'recorded', 'no valid', 'no email was sent' }
    })
}

BeforeAll {
    foreach ($module in 'Helpers', 'ScenarioEngine', 'UserContext', 'OutputWriter', 'TagDisplay', 'TargetLicense', 'RemediationEngine') {
        Import-Module "$PSScriptRoot\..\modules\$module.psm1" -Force -DisableNameChecking
    }
    $script:fmeRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:fmeOldCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
    [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
    $script:fmeNow = [datetime]::new(2026, 12, 1, 0, 0, 0, [System.DateTimeKind]::Utc)
    $script:fmeSku = Initialize-SkuData -ScriptRoot $script:fmeRoot -WarningAction SilentlyContinue 6>$null
    $script:fmeActions = Import-RemediationActions -Path (Join-Path $script:fmeRoot 'remediation\RemediationActions.json')
    $script:fmeScenarios = @(Import-Scenarios -Path (Join-Path $script:fmeRoot 'scenarios'))
    if ($script:fmeScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:fmeScenarios.Count)" }
    $script:fmePackage = 'Replace forward-only mailboxes'

    # One forwarding seat. -Mail holds the raw report cells by name (a name left out = a column the report lacks; $null = no row).
    function script:New-FmeSeat {
        param(
            [string[]]$Skus = @('EXCHANGESTANDARD'),
            [AllowNull()][hashtable]$Mail = @{ Send = 0; Receive = 7; Read = 0 },
            [ValidateSet('low-email', 'dormant', 'never')][string]$Arm = 'low-email',
            [string]$Target = 'desk@partner.example',
            [switch]$Internal, [switch]$Copy, [switch]$TeamsWeb, [switch]$Hold, [switch]$DlpCovered, [switch]$Pop, [switch]$OwaClient,
            [int]$TeamsCalls = 0,
            [switch]$NoTeamsEntitlement,
            [string]$Upn = 'seat@contoso.com'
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
        $inventory.LkpUserObj[$Upn] = [pscustomobject]@{ DisplayName = $Upn; Department = 'Sales'; UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = '2020-01-15T00:00:00Z' }
        $inventory.UserLicenseMap[$Upn] = $Skus -join '; '
        $inventory.UserDisabledPlansMap[$Upn] = @()
        $inventory.LkpMailboxType[$Upn] = 'UserMailbox'
        $inventory.LkpRecipientType[$Upn] = 'UserMailbox'
        $inventory.LkpArchiveStatus[$Upn] = 'None'; $inventory.LkpRecipientArchiveStatus[$Upn] = 'None'
        $inventory.LkpForwardingTarget[$Upn] = $Target
        $inventory.LkpDeliverAndForward[$Upn] = [bool]$Copy
        if ($Internal) { $inventory.LkpSmtpToUpn[$Target] = 'colleague@contoso.com' }
        if ($Hold) { $inventory.LkpLitigationHold[$Upn] = $true }
        if ($Arm -ne 'never') {
            $signIn = $script:fmeNow.AddDays($(if ($Arm -eq 'dormant') { -100 } else { -10 })).ToString('yyyy-MM-ddTHH:mm:ssZ')
            $inventory.LkpSignIn[$Upn] = @{ lastSignInDateTime = $signIn; lastNonInteractiveSignInDateTime = $signIn }
        }
        $lookups = @{ ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser[$Upn] = [pscustomobject]@{ 'User Principal Name' = $Upn; 'Is Deleted' = 'False' }
        if ($null -ne $Mail) {
            $row = [ordered]@{ 'User Principal Name' = $Upn }
            foreach ($name in 'Send', 'Receive', 'Read') { if ($Mail.ContainsKey($name)) { $row["$name Count"] = $Mail[$name] } }
            $lookups.Email[$Upn] = [pscustomobject]$row
        }
        $lookups.Mailbox[$Upn] = [pscustomobject]@{ 'Storage Used (Byte)' = [int64]10MB; 'Item Count' = 10; 'Has Archive' = 'False' }
        if ($TeamsWeb) { $lookups.TeamsDevice[$Upn] = [pscustomobject]@{ 'User Principal Name' = $Upn; 'Used Web' = 'Yes' } }
        if ($TeamsCalls) { $lookups.Teams[$Upn] = [pscustomobject]@{ 'Team Chat Message Count' = 0; 'Private Chat Message Count' = 0; 'Call Count' = $TeamsCalls; 'Meeting Count' = 0; 'Meetings Organized Count' = 0 } }
        if ($Pop) { $lookups.EmailApp[$Upn] = [pscustomobject]@{ 'POP3 App' = 'True' } }
        elseif ($OwaClient) { $lookups.EmailApp[$Upn] = [pscustomobject]@{ 'Outlook For Web' = 'True' } }
        $policies = @(if ($DlpCovered) { [pscustomobject]@{ Name = 'Mail policy'; Mode = 'Enable'; Enabled = $true; ExchangeLocation = @('All') } })
        $tenant = @{
            AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:fmeSku; ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; Lookups = $lookups; ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true
            TenantFamily = 'Enterprise'; ManagedDevicesLoaded = $true
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = $(if ($DlpCovered) { 'Partial' } else { 'Complete' }); DlpPolicies = $policies }
            AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
        }
        $context = Build-UserContext -UPN $Upn -Lookups $lookups -SkuInventoryData $inventory -SkuData $script:fmeSku -Thresholds $thresholds -Now $script:fmeNow `
            -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
            -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
        if ($null -eq $context) { throw 'Build-UserContext returned no context' }
        $context.CaPolicies = ''; $context.RiskPolicies = ''; $context.MdoPolicyCoverage = ''; $context.MdoCoverageNonBuiltIn = $false
        if ($NoTeamsEntitlement) { $context.HasTeamsEntitlement = $false }
        # The seat is what it says it is, or the test fails here.
        if ([bool]$context.ForwardingIsExternal -eq [bool]$Internal) { throw 'the forward target is not classified as asked' }
        if ([bool]$context.IsDormant -ne ($Arm -eq 'dormant')) { throw "the seat is not on the $Arm arm -- IsDormant reads $($context.IsDormant)" }
        return @{ Ctx = $context; Tenant = $tenant; Inventory = $inventory }
    }
    # The whole scenario set in order, then the real row. A scenario that threw would read as "no card".
    function script:Invoke-FmeSet {
        param($Seat)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:fmeScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        return @{ Seat = $Seat; Recs = $recs; Row = $row; Card = @($recs | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }) }
    }
    # One card on its own, beside prior cards given as tag -> saving.
    function script:Invoke-FmeScenario {
        param([string]$File, $Seat, [hashtable]$Prior = @{})
        $definition = & (Join-Path $script:fmeRoot "scenarios\$File")
        $results = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($tag in $Prior.Keys) {
            $rec = [Recommendation]::new(); $rec.Tag = $tag; $rec.Savings = [decimal]$Prior[$tag]; $rec.Tier = 2; $rec.Confidence = 'Review'; $rec.Text = 'prior'
            $results[$tag] = [System.Collections.Generic.List[Recommendation]]::new(); $results[$tag].Add($rec)
        }
        return @(& $definition.Evaluate $Seat.Ctx $results $Seat.Tenant | Where-Object { $null -ne $_ })
    }
    # The packages of a run: action -> accounts in it, from the exported CSV text.
    function script:Get-FmePackages {
        param([object[]]$Runs)
        $csv = @($Runs | ForEach-Object { $_.Row } | ConvertTo-Csv | ConvertFrom-Csv)
        $plan = Build-RemediationPlan -UserRows $csv -ActionData $script:fmeActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:fmeSku
        $map = @{}
        foreach ($phase in @($plan.Phases)) { foreach ($package in @($phase.Packages)) { $map[$package.Action] = @($package.Users | ForEach-Object { $_.UPN }) } }
        return $map
    }
    function script:Assert-FmeMoney {
        param($Value, [decimal]$Amount, [string]$Because)
        $Value | Should -BeOfType ([decimal]) -Because $Because
        $Value | Should -Be $Amount -Because $Because
    }
    function script:Get-FmeRowMoney { param($Run) return $Run.Row.'Estimated Annual Savings (EUR)' }
}

AfterAll {
    if ($script:fmeOldCulture) { [System.Threading.Thread]::CurrentThread.CurrentCulture = $script:fmeOldCulture }
}

Describe 'Finding 29 mail evidence: what one email report row says' {
    It 'reads <Cell> as <State>, from an object and from a dictionary' -ForEach $script:fmeCells {
        $table = @{ 'Send Count' = $Cell; 'Receive Count' = 7; 'Read Count' = 0 }
        foreach ($row in [pscustomobject]$table, $table) {
            $reading = Get-LoaMailCountReading -Ctx ([pscustomobject]@{ Email = $row; MissingDataSources = @() })
            $reading.Send.State | Should -BeExactly $State
            if ($null -eq $Value) { $reading.Send.Value | Should -BeNullOrEmpty } else { $reading.Send.Value | Should -BeOfType ([long]); $reading.Send.Value | Should -Be $Value }
            $reading.InteractionClear | Should -BeExactly ($null -ne $Value -and $Value -eq 0)
            $reading.Receive.Value | Should -Be 7 -Because 'one cell never changes what another says'
        }
    }
    It 'keeps each count apart: a read beside a blank send, and a receive beside a missing column' {
        $reading = Get-LoaMailCountReading -Ctx ([pscustomobject]@{ Email = [pscustomobject]@{ 'Receive Count' = ''; 'Read Count' = 1 }; MissingDataSources = @() })
        $reading.Send.State | Should -BeExactly 'ColumnAbsent'
        $reading.Receive.State | Should -BeExactly 'ValueUnread'
        $reading.Read.Value | Should -Be 1
    }
    It 'an absent row is no zero, whether the row or the marker says so, and a null context never throws' {
        $zero = [pscustomobject]@{ 'Send Count' = 0; 'Receive Count' = 0; 'Read Count' = 0 }
        foreach ($context in $null, [pscustomobject]@{ Email = $null }, [pscustomobject]@{ Email = $zero; MissingDataSources = @('EmailActivity') }) {
            $reading = Get-LoaMailCountReading -Ctx $context
            $reading.Send.State, $reading.Receive.State, $reading.Read.State | Should -Be @('RowAbsent', 'RowAbsent', 'RowAbsent')
            $reading.InteractionClear | Should -BeFalse
            $reading.AllZero | Should -BeFalse
        }
    }
    It 'AllZero needs all three measured zeros; received mail alone leaves the interaction clear' {
        $of = { param($s, $r, $d) Get-LoaMailCountReading -Ctx ([pscustomobject]@{ Email = [pscustomobject]@{ 'Send Count' = $s; 'Receive Count' = $r; 'Read Count' = $d }; MissingDataSources = @() }) }
        (& $of 0 0 0).AllZero | Should -BeTrue
        foreach ($case in @(0, 7, 0), @(0, '', 0)) {
            (& $of @case).AllZero | Should -BeFalse
            (& $of @case).InteractionClear | Should -BeTrue
        }
    }
    It 'a downloaded report with no row keeps the card, a failed download skips it' {
        $seat = New-FmeSeat -Mail $null
        (Invoke-FmeSet $seat).Card.Count | Should -Be 1
        $seat.Tenant.AvailableData = [string[]]@($seat.Tenant.AvailableData | Where-Object { $_ -ne 'ActivityData' })
        (Invoke-FmeSet $seat).Card.Count | Should -Be 0
    }
}

Describe 'Finding 29 conversion decision' {
    It '<Arm> arm, <Name>: the card stays, books nothing and says why' -ForEach $script:fmeHeld {
        $run = Invoke-FmeSet (New-FmeSeat -Arm $Arm -Mail $Mail)
        $run.Card.Count | Should -Be 1
        $card = $run.Card[0]
        Assert-FmeMoney $card.Savings 0 'a held conversion books nothing'
        $card.Tier | Should -Be 2 -Because 'a Tier 1 zero would be read as the whole annual cost'
        $card.Confidence | Should -BeExactly 'Review'
        $card.Priority | Should -Be 135
        $card.Metadata['RemediationIneligible'] | Should -BeTrue
        foreach ($key in 'FlaggedSkus', 'HoldBlocked', 'ExchangeDlpBlockedSkus', 'TeamsPhoneBlockedSkus') { $card.Metadata.ContainsKey($key) | Should -BeFalse -Because "$key belongs to another gate" }
        $card.Text | Should -Match ([regex]::Escape($(if ($Arm -eq 'dormant') { 'no interactive sign-in for 100 days' } else { 'forward-only, no local delivery' }))) -Because 'the seat takes the arm it names'
        foreach ($phrase in $Says) { $card.Text | Should -Match $phrase }
        foreach ($phrase in $Not) { $card.Text | Should -Not -Match $phrase }
        $card.Text | Should -Match 'No savings are counted for converting this mailbox\. A free Mail Contact could handle forwarding alone\.'
        $card.Text | Should -Not -Match 'non-email workloads|exist only to forward|counted here|is an option'
        "$($run.Row.'Savings Breakdown')" | Should -Not -Match 'FORWARDING_MAILBOX'
        "$($run.Row.'All Tags')" | Should -Match 'FORWARDING_MAILBOX'
    }
    It 'an absent row is said once' {
        foreach ($arm in 'low-email', 'dormant') { ([regex]::Matches((Invoke-FmeSet (New-FmeSeat -Arm $arm -Mail $null)).Card[0].Text, 'holds no row')).Count | Should -Be 1 }
    }
    It '(control) measured zeros book: received mail only, and no mail at all' {
        foreach ($receive in 7, 0) {
            $run = Invoke-FmeSet (New-FmeSeat -Mail @{ Send = 0; Receive = $receive; Read = 0 } -TeamsWeb)
            Assert-FmeMoney $run.Card[0].Savings 42 "received $receive"
            $run.Card[0].Confidence | Should -BeExactly 'Medium'
            $run.Card[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
            Assert-FmeMoney (Get-FmeRowMoney $run) 42 'the row'
        }
    }
    It '(control) the dormant arm books on measured zeros' {
        $card = @(Invoke-FmeScenario '135-ForwardingMailbox.ps1' (New-FmeSeat -Arm dormant))
        Assert-FmeMoney $card[0].Savings 42 'card 135 alone'
    }
    # The approved plan of 2026-12-15: measured zeros for sends and reads decide, whatever is known of the received mail.
    It 'an unread receive count does not hold the conversion, and no total is quoted' {
        $card = (Invoke-FmeSet (New-FmeSeat -Mail @{ Send = 0; Receive = ''; Read = 0 })).Card[0]
        Assert-FmeMoney $card.Savings 42 'sends and reads are measured zeros'
        $card.Text | Should -Not -Match 'no email was sent or received|emails\)'
    }
    It '(control) the low-email arm ends at 50 messages' {
        (Invoke-FmeSet (New-FmeSeat -Mail @{ Send = 0; Receive = 50; Read = 0 })).Card.Count | Should -Be 1
        (Invoke-FmeSet (New-FmeSeat -Mail @{ Send = 0; Receive = 51; Read = 0 })).Card.Count | Should -Be 0
    }
    It '(control) a copy-mode forward has no card on the low-email arm; on the dormant arm a send holds it' {
        (Invoke-FmeSet (New-FmeSeat -Copy)).Card.Count | Should -Be 0
        Assert-FmeMoney (Invoke-FmeSet (New-FmeSeat -Copy -Arm dormant -Mail @{ Send = 1; Receive = 7; Read = 0 })).Card[0].Savings 0 'copy mode, dormant'
    }
    It 'an account with no sign-in on record is held on a read' {
        $card = @(Invoke-FmeScenario '135-ForwardingMailbox.ps1' (New-FmeSeat -Arm never -Mail @{ Send = 0; Receive = 0; Read = 1 }))
        $card[0].Text | Should -Match 'no interactive sign-in on record\. The email activity report recorded 1 read action'
        Assert-FmeMoney $card[0].Savings 0 'never signed in, one read'
    }
    It 'an internal target is never offered a Mail Contact and its card stays out of the package: <_>' -ForEach 'low-email', 'dormant' {
        foreach ($mail in @{ Send = 3; Receive = 7; Read = 0 }, @{ Send = 0; Receive = 7; Read = 0 }) {
            $card = @(Invoke-FmeScenario '135-ForwardingMailbox.ps1' (New-FmeSeat -Arm $_ -Internal -Mail $mail))
            $card[0].Text | Should -Match 'conversion does not apply'
            $card[0].Text | Should -Not -Match 'could handle forwarding alone'
            $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
        }
    }
    It 'mail evidence comes first beside Teams use, which keeps its own sentence: <Arm>' -ForEach @{ Arm = 'low-email'; Use = 'active non-email workloads \(2 Teams actions\)' }, @{ Arm = 'dormant'; Use = 'Teams participation in the selected M365 reporting period \(2 Teams calls\)' } {
        $card = (Invoke-FmeSet (New-FmeSeat -Arm $Arm -TeamsCalls 2 -Mail @{ Send = 3; Receive = 7; Read = 5 })).Card[0]
        $card.Text | Should -Match "recorded 3 send actions and 5 read actions during the reporting period\. .*This account also shows $Use"
        $card.Text | Should -Not -Match 'No savings are counted for converting' -Because 'the in-use sentence already says what is not booked'
        Assert-FmeMoney $card.Savings 0 'in use'
    }
    It 'Teams use alone also keeps the card out of the replacement package: <_>' -ForEach 'low-email', 'dormant' {
        $card = (Invoke-FmeSet (New-FmeSeat -Arm $_ -TeamsCalls 2)).Card[0]
        $card.Text | Should -Not -Match 'email activity report'
        $card.Metadata['RemediationIneligible'] | Should -BeTrue
    }
    It 'a POP3 mailbox keeps its sign-in condition, and no netting sentence: <_>' -ForEach 'low-email', 'dormant' {
        $card = (Invoke-FmeSet (New-FmeSeat -Arm $_ -Skus 'SPE_E3' -NoTeamsEntitlement -Pop -Mail @{ Send = 3; Receive = 7; Read = 0 })).Card[0]
        $card.Text | Should -Match 'could handle forwarding alone\. .*only once that access is retired'
        $card.Text | Should -Not -Match 'add up|counted here'
        Assert-FmeMoney $card.Savings 0 'held beside the legacy card'
    }
    It 'where the data loss prevention right holds it too, both reasons stand and no option is offered: <_>' -ForEach 'low-email', 'dormant' {
        $seat = New-FmeSeat -Arm $_ -Skus 'SPE_E3' -DlpCovered -Mail @{ Send = 3; Receive = 7; Read = 0 }
        $card = @(Invoke-FmeScenario '135-ForwardingMailbox.ps1' $seat)[0]
        $card.Metadata['ExchangeDlpBlockedSkus'] | Should -Be @('SPE_E3')
        $card.Text | Should -Match 'recorded 3 send actions .*No savings are counted for converting this mailbox\. .*conversion is not proposed while this is open'
        $card.Text | Should -Not -Match 'could handle forwarding alone'
        ([regex]::Matches($card.Text, 'data loss prevention')).Count | Should -Be ([regex]::Matches(@(Invoke-FmeScenario '135-ForwardingMailbox.ps1' (New-FmeSeat -Arm $_ -Skus 'SPE_E3' -DlpCovered))[0].Text, 'data loss prevention')).Count -Because 'the note is added once'
    }
    It 'a litigation hold is stamped only on a conversion that books' {
        $booked = @(Invoke-FmeScenario '135-ForwardingMailbox.ps1' (New-FmeSeat -Hold))[0]
        $booked.Metadata['HoldBlocked'] | Should -BeTrue
        $held = @(Invoke-FmeScenario '135-ForwardingMailbox.ps1' (New-FmeSeat -Hold -Mail @{ Send = 1; Receive = 7; Read = 0 }))[0]
        $held.Metadata.ContainsKey('HoldBlocked') | Should -BeFalse
        $held.Text | Should -Match 'Review the hold before proceeding|Confirm with the records owner' -Because 'the hold warning stays'
    }
}

Describe 'Finding 29: nothing after 135 turns the held conversion into a removal' {
    It '275 proposes no removal of a forwarding mailbox with <Name>' -ForEach @(
        @{ Name = 'a blank send';              Mail = @{ Send = ''; Receive = 0; Read = 0 } }
        @{ Name = 'a blank receive';           Mail = @{ Send = 0; Receive = ''; Read = 0 }; Booked135 = 42 }
        @{ Name = 'no read column';            Mail = @{ Send = 0; Receive = 0 }; SaysNoMail = $true }
        @{ Name = 'no report row';             Mail = $null }
        @{ Name = 'a send a -1 cancels';       Mail = @{ Send = 1; Receive = -1; Read = 0 } }
    ) {
        foreach ($sku in 'EXCHANGESTANDARD', 'EXCHANGEENTERPRISE') {
            $seat = New-FmeSeat -Skus $sku -TeamsWeb -Mail $Mail
            $seat.Ctx.HasAnyActivity | Should -BeTrue -Because 'otherwise 050 claims the seat and 275 never gets to speak'
            @(Invoke-FmeScenario '275-StandaloneExoShelfware.ps1' $seat @{ FORWARDING_MAILBOX = 0 }).Count | Should -Be 0
            $run = Invoke-FmeSet (New-FmeSeat -Skus $sku -TeamsWeb -Mail $Mail)
            @($run.Recs | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' }).Count | Should -Be 0
            $run.Recs.Text -join ' ' | Should -Not -Match 'zero email activity'
            # True where sends and receives are both a measured 0 and only the reads are missing.
            if (-not $SaysNoMail) { $run.Recs.Text -join ' ' | Should -Not -Match 'no email was sent or received' }
        }
        # An unread receive count alone leaves the conversion booked (sends and reads are measured zeros).
        Assert-FmeMoney (Get-FmeRowMoney (Invoke-FmeSet (New-FmeSeat -TeamsWeb -Mail $Mail))) ([int]$Booked135) 'Exchange Online Plan 1, the whole set'
    }
    It '(control) 275 still books on measured zeros, and on a mailbox that does not forward as before' {
        $zero = @{ Send = 0; Receive = 0; Read = 0 }
        Assert-FmeMoney @(Invoke-FmeScenario '275-StandaloneExoShelfware.ps1' (New-FmeSeat -TeamsWeb -Mail $zero) @{ FORWARDING_MAILBOX = 0 })[0].Savings 42 'a forward, measured'
        foreach ($mail in $zero, $null) {
            $seat = New-FmeSeat -TeamsWeb -Mail $mail
            $seat.Ctx.ForwardingTarget = ''
            Assert-FmeMoney @(Invoke-FmeScenario '275-StandaloneExoShelfware.ps1' $seat)[0].Savings 42 'no forward'
        }
    }
    It '280 and 205 quote no count the report did not give on a forwarding mailbox' {
        $run = Invoke-FmeSet (New-FmeSeat -OwaClient -Mail @{ Send = ''; Receive = 7; Read = 0 })
        $kiosk = @($run.Recs | Where-Object { $_.Tag -eq 'EXO_KIOSK' })
        $kiosk.Count | Should -Be 1 -Because 'the card that could quote it is there'
        $kiosk[0].Text | Should -Not -Match '0 sent|7 emails'
        @($run.Recs | Where-Object { $_.Tag -eq 'LOW_EXCHANGE' }).Count | Should -Be 0
    }
    It '(control) 280 and 205 quote the counts the report gave' {
        $run = Invoke-FmeSet (New-FmeSeat -OwaClient -Mail @{ Send = 3; Receive = 7; Read = 65 })
        @($run.Recs | Where-Object { $_.Tag -eq 'EXO_KIOSK' })[0].Text | Should -Match '10 emails \(3 sent, 7 received\)'
        @($run.Recs | Where-Object { $_.Tag -eq 'LOW_EXCHANGE' })[0].Text | Should -Match '3 sent, 7 received'
    }
    It 'a held conversion is no claim on either reading' {
        $seat = New-FmeSeat -Hold -Mail @{ Send = 1; Receive = 7; Read = 0 }
        $card = @(Invoke-FmeScenario '135-ForwardingMailbox.ps1' $seat)
        $prior = @{ FORWARDING_MAILBOX = $card }
        Test-ForwardingReclaimBooked $prior | Should -BeFalse
        Test-ForwardingReclaimBooked $prior -HoldSafe | Should -BeFalse
        $claimed = Get-PriorClaimedSkus $prior
        @($claimed).Count | Should -Be 0
    }
    It 'a person at work keeps the mailbox: the Kiosk step books instead of the whole plan' {
        $run = Invoke-FmeSet (New-FmeSeat -OwaClient -Mail @{ Send = 3; Receive = 7; Read = 65 })
        Assert-FmeMoney (Get-FmeRowMoney $run) 21.24d "the row: $($run.Row.'Savings Breakdown')"
        "$($run.Row.'Savings Breakdown')" | Should -BeExactly 'EXO_KIOSK=21.24'
    }
    It 'Microsoft 365 E3, <Arm>, <Send> / 7 / <Read>: the swap to the no-Teams edition is all that books' -ForEach @(
        @{ Arm = 'low-email'; Send = 3; Read = 65 }, @{ Arm = 'low-email'; Send = 0; Read = 65 }, @{ Arm = 'low-email'; Send = 3; Read = 0 }, @{ Arm = 'dormant'; Send = 3; Read = 0 }
    ) {
        $run = Invoke-FmeSet (New-FmeSeat -Skus 'SPE_E3' -Arm $Arm -Mail @{ Send = $Send; Receive = 7; Read = $Read })
        "$($run.Row.'Savings Breakdown')" | Should -BeExactly 'TEAMS_UNBUNDLING=38.88'
        Assert-FmeMoney (Get-FmeRowMoney $run) 38.88d 'was 476.04'
    }
    It 'Microsoft 365 E3 without Teams: one right-size books, and the row is still named for the forward' {
        $run = Invoke-FmeSet (New-FmeSeat -Skus 'SPE_E3' -NoTeamsEntitlement -Mail @{ Send = 1; Receive = 7; Read = 1 })
        "$($run.Row.'Savings Breakdown')" | Should -BeExactly 'E3_TO_E1=371.64'
        Get-PrimaryCategory -Results $run.Recs | Should -BeExactly 'Forwarding Mailbox'
    }
    It '256 stays deferred by the held card, and would book without it' {
        $seat = New-FmeSeat -Skus 'STANDARDPACK' -NoTeamsEntitlement -Mail @{ Send = 1; Receive = 7; Read = 1 }
        $run = Invoke-FmeSet $seat
        Assert-FmeMoney (Get-FmeRowMoney $run) 0 'Office 365 E1'
        Assert-FmeMoney @(Invoke-FmeScenario '256-ExoOnlyDowngrade.ps1' $seat)[0].Savings 62.40d 'no 135 card before it'
        @(Invoke-FmeScenario '256-ExoOnlyDowngrade.ps1' $seat @{ FORWARDING_MAILBOX = 0 }).Count | Should -Be 0
    }
}

Describe 'Finding 29 package eligibility: the exported row through the remediation plan' {
    It 'a held card alone is in no replacement package: <Arm>, <Name>' -ForEach $script:fmeHeld {
        $run = Invoke-FmeSet (New-FmeSeat -Arm $Arm -Mail $Mail)
        "$($run.Row.'Remediation Ineligible Tags')" | Should -Match 'FORWARDING_MAILBOX'
        (Get-FmePackages $run).Keys | Should -Not -Contain $script:fmePackage
    }
    It 'in a mixed run only the seat that books is in the package' {
        $runs = @(
            Invoke-FmeSet (New-FmeSeat -Upn 'inbound@contoso.com')
            Invoke-FmeSet (New-FmeSeat -Upn 'sender@contoso.com' -Mail @{ Send = 3; Receive = 7; Read = 0 })
            Invoke-FmeSet (New-FmeSeat -Upn 'caller@contoso.com' -TeamsCalls 2)
            Invoke-FmeSet (New-FmeSeat -Upn 'internal@contoso.com' -Internal)
        )
        (Get-FmePackages $runs)[$script:fmePackage] | Should -Be @('inbound@contoso.com')
    }
    It 'the card that earns on a held seat gets its own package' {
        $packages = Get-FmePackages (Invoke-FmeSet (New-FmeSeat -OwaClient -Mail @{ Send = 3; Receive = 7; Read = 65 }))
        $packages.Keys | Should -Be @('Downgrade OWA-only to Exchange Kiosk')
    }
    It '(control) a conversion the earlier cards already count in full stays eligible' {
        $card = @(Invoke-FmeScenario '135-ForwardingMailbox.ps1' (New-FmeSeat -Arm dormant) @{ DORMANT = 42 })[0]
        Assert-FmeMoney $card.Savings 0 'netted'
        $card.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }
}
