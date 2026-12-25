using module ..\modules\Classes.psm1

# Audit finding 28, stage 2: a mailbox that would be converted to a shared mailbox and that a report shows used through its calendar.
# 030 and 040 keep the conversion exactly as it was (eligibility, tier, confidence, SKU claims, booked amount, package): a shared mailbox
# keeps its calendar. What changes is the advice: ONE sentence that names the calendar counts, each by its own name, and asks for the
# delegates to be confirmed ("The mailbox recorded 2 meetings created and 7 meeting interactions during the report period, so confirm
# that delegates use this calendar before converting the mailbox."; a count the report did not give has no label and no zero). One
# sentence. The Defender-scoped card states its two paths as ONE sentence and one bullet, with and without calendar use (owner, 2026-12-19:
# "Two paths worth considering: Path A: ...; Path B: ..."), so that no card of this file passes seven bullets. On 030's secondary suggestion (a below-threshold receive-only mailbox) the profile no longer says "no other workload
# activity" beside a measured calendar use, and still reports that mail was received and still offers the conversion.
#
# HOW THE CARDS ARE BUILT. A raw email report row goes through the real Build-UserContext, the whole scenario set in order and the real
# row (as tests/CalendarUseEvidence.Tests.ps1 does); the rows are written by Export-LicenseOptimizationCsv and read back by Import-Csv;
# the card's own segment of 'Assessment' is picked by its position in 'All Tags'; and the re-imported text and tags go through the
# emitted dashboard's formatRec and the real formatRecBody in node (as tests/CardWordingRender.Tests.ps1 does). Synthetic contoso seats.
#
# A test marked (control) passes on stage 1 (4ebd445): it is there so that the change cannot satisfy the others by removing what must stay.

BeforeDiscovery {
    $script:cadHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)
    # The calendar shapes that name a positive. Says = the exact passage a card must carry (the plan's wording table).
    $script:cadPositive = @(
        @{ Shape = 'c2i0';    Says = '2 meetings created and 0 meeting interactions' }
        @{ Shape = 'c0i7';    Says = '0 meetings created and 7 meeting interactions' }
        @{ Shape = 'c2i7';    Says = '2 meetings created and 7 meeting interactions' }
        @{ Shape = 'c1i1';    Says = '1 meeting created and 1 meeting interaction' }
        @{ Shape = 'c2blank'; Says = '2 meetings created' }
        @{ Shape = 'c2miss';  Says = '2 meetings created' }
        @{ Shape = 'blank7';  Says = '7 meeting interactions' }
        @{ Shape = 'miss7';   Says = '7 meeting interactions' }
    )
    # route = scenario, tier and shape of the conversion card (the first line of each is the card the route is named for).
    $script:cadRoutes = @(
        @{ Route = 'p030'; Added = 1; Tag = 'SHARED_MBX_CANDIDATE'; Savings = 330.96d; Tier = 1; Confidence = 'High';   Blocked = $false; Convert = $true; Disclose = $true }
        @{ Route = 'm030'; Added = 1; Tag = 'SHARED_MBX_CANDIDATE'; Savings = 310.20d; Tier = 2; Confidence = 'High';   Blocked = $false; Convert = $true; Disclose = $true }
        @{ Route = 'p040'; Added = 1; Tag = 'SHARED_MBX_CANDIDATE'; Savings = 330.96d; Tier = 1; Confidence = 'High';   Blocked = $false; Convert = $true; Disclose = $true }
        @{ Route = 'm040'; Added = 1; Tag = 'SHARED_MBX_CANDIDATE'; Savings = 310.20d; Tier = 2; Confidence = 'High';   Blocked = $false; Convert = $true; Disclose = $true }
        @{ Route = 'b030'; Added = 0; Tag = 'SHARED_MBX_CANDIDATE'; Savings = 0;       Tier = 2; Confidence = 'Review'; Blocked = $true;  Convert = $false; Disclose = $false }
        @{ Route = 'b040'; Added = 0; Tag = 'SHARED_MBX_CANDIDATE'; Savings = 0;       Tier = 2; Confidence = 'Review'; Blocked = $true;  Convert = $false; Disclose = $false }
        @{ Route = 's030'; Added = 1; Tag = 'NEVER_SIGNED_IN';      Savings = 0;       Tier = 2; Confidence = 'Review'; Blocked = $false; Convert = $false; Disclose = $true }
    )
    # Every route beside every positive shape, and the routes whose card carries the disclosure beside the same shapes.
    $script:cadAllRows = foreach ($route in $script:cadRoutes) {
        foreach ($shape in $script:cadPositive) { $route + $shape }
    }
    $script:cadRows = @($script:cadAllRows | Where-Object { $_.Disclose })
    $script:cadDiscloseRoutes = @($script:cadRoutes | Where-Object { $_.Disclose })
    # Microsoft 365 E5 with a complete call log and no call (the telephone check adds its one-sentence note to a booked card):
    # q = alone, qall = with a Dynamics license, no Teams device report and OneDrive content. Zero / With = the bullets of the card
    # beside a measured-zero calendar and beside 2 created / 7 interacted. None is over seven since the Defender-scoped card states its
    # two paths in one bullet (2026-12-19); before that quiet-m030-qall stood at eight with and without a calendar.
    $script:cadQuiet = @(
        @{ Id = 'quiet-p030-q';     Route = 'p030';  Extra = 'q';    Zero = 4; With = 5 }
        @{ Id = 'quiet-p030-qall';  Route = 'p030';  Extra = 'qall'; Zero = 6; With = 7 }
        @{ Id = 'quiet-m030-q';     Route = 'm030';  Extra = 'q';    Zero = 4; With = 5 }
        @{ Id = 'quiet-m030-qall';  Route = 'm030';  Extra = 'qall'; Zero = 6; With = 7 }
        @{ Id = 'quiet-p040-q';     Route = 'p040';  Extra = 'q';    Zero = 4; With = 5 }
        @{ Id = 'quiet-p040-qall';  Route = 'p040';  Extra = 'qall'; Zero = 5; With = 6 }
        @{ Id = 'quiet-m040-q';     Route = 'm040';  Extra = 'q';    Zero = 4; With = 5 }
        @{ Id = 'quiet-m040-qall';  Route = 'm040';  Extra = 'qall'; Zero = 5; With = 6 }
        @{ Id = 'quiet-s030-q';     Route = 's030';  Extra = 'q';    Zero = 5; With = 6 }
        @{ Id = 'quiet-s030-qall';  Route = 's030';  Extra = 'qall'; Zero = 6; With = 7 }
        @{ Id = 'quiet-sm030-q';    Route = 'sm030'; Extra = 'q';    Zero = 5; With = 6 }
        @{ Id = 'quiet-sm030-qall'; Route = 'sm030'; Extra = 'qall'; Zero = 6; With = 7 }
    ) | ForEach-Object { $_.Tag = $(if ($_.Route -like 's*') { 'NEVER_SIGNED_IN' } else { 'SHARED_MBX_CANDIDATE' }); $_ }
    # Review round 1: every optional sentence a conversion card can carry, alone and together, on each route (sm030 = the secondary
    # suggestion in Defender scope). dyn = a Dynamics license, nodev = no Teams device report, od = OneDrive content, all = the three.
    $script:cadLong = @(foreach ($route in 'p030', 'm030', 'p040', 'm040', 's030', 'sm030') {
        foreach ($extra in 'dyn', 'nodev', 'od', 'all') {
            @{ Id = "long-$route-$extra"; Route = $route; Extra = $extra; Tag = $(if ($route -like 's*') { 'NEVER_SIGNED_IN' } else { 'SHARED_MBX_CANDIDATE' }) }
        }
    })

    # Finding 28 stage 2b: the conversions that are withheld. One line per seat: id; route; mailbox MB; Defender scope; archive; DLP policy; license; kind.
    # The runs are built in BeforeAll from the same lines (the variables of this block are not there at run time); a control test fails if the two drift.
    $cadSpec = @'
        b030;030;200;plain;archive;nodlp;ENTERPRISEPACK;Archive
        b040;040;200;plain;archive;nodlp;ENTERPRISEPACK;Archive
        bm030;030;200;mdo;archive;nodlp;ENTERPRISEPACK;Archive
        bm040;040;200;mdo;archive;nodlp;ENTERPRISEPACK;Archive
        o50-030;030;51200;plain;noarch;nodlp;ENTERPRISEPACK;Oversize
        o50-040;040;51200;plain;noarch;nodlp;ENTERPRISEPACK;Oversize
        o50m-030;030;51200;mdo;noarch;nodlp;ENTERPRISEPACK;Oversize
        o50m-040;040;51200;mdo;noarch;nodlp;ENTERPRISEPACK;Oversize
        o51-030;030;51201;plain;noarch;nodlp;ENTERPRISEPACK;Oversize
        o51-040;040;51201;plain;noarch;nodlp;ENTERPRISEPACK;Oversize
        o60-030;030;61440;plain;noarch;nodlp;ENTERPRISEPACK;Oversize
        o60-040;040;61440;plain;noarch;nodlp;ENTERPRISEPACK;Oversize
        n-030;030;51199;plain;noarch;nodlp;ENTERPRISEPACK;Near
        n-040;040;51199;plain;noarch;nodlp;ENTERPRISEPACK;Near
        dlp-p030;030;200;plain;noarch;dlp;ENTERPRISEPACK;Dlp
        dlp-m030;030;200;mdo;noarch;dlp;ENTERPRISEPACK;Dlp
        dlp-p040;040;200;plain;noarch;dlp;ENTERPRISEPACK;Dlp
        dlp-m040;040;200;mdo;noarch;dlp;ENTERPRISEPACK;Dlp
        ph-p030;030;200;plain;noarch;nodlp;SPE_E5;Phone
        ph-m030;030;200;mdo;noarch;nodlp;SPE_E5;Phone
        ph-p040;040;200;plain;noarch;nodlp;SPE_E5;Phone
        ph-m040;040;200;mdo;noarch;nodlp;SPE_E5;Phone
        pho-030;030;51200;plain;noarch;nodlp;SPE_E5;PhoneBlocked
        pho-040;040;51200;plain;noarch;nodlp;SPE_E5;PhoneBlocked
        pha-030;030;200;plain;archive;nodlp;SPE_E5;PhoneBlocked
        pha-040;040;200;plain;archive;nodlp;SPE_E5;PhoneBlocked
'@
    $script:cadWithheld = @(foreach ($line in ($cadSpec -split "`n")) {
        $f = $line.Trim() -split ';'
        if ($f.Count -ne 8) { continue }
        @{ Id = $f[0]; Route = $f[1]; Size = [int]$f[2]; Mdo = ($f[3] -eq 'mdo'); Archive = ($f[4] -eq 'archive'); Dlp = ($f[5] -eq 'dlp'); Skus = $f[6]; Kind = $f[7]; Tag = 'SHARED_MBX_CANDIDATE' }
    })
    # Created only, interacted only and both: each beside every seat.
    $script:cadWithheldRows = @(foreach ($cfg in $script:cadWithheld) {
        foreach ($shape in @($script:cadPositive | Where-Object { $_.Shape -in 'c2i0', 'c0i7', 'c2i7' })) { $cfg + $shape }
    })
    $script:cadHeldRows = @($script:cadWithheldRows | Where-Object { $_.Kind -ne 'Near' })
    $script:cadNearRows = @($script:cadWithheldRows | Where-Object { $_.Kind -eq 'Near' })
}

BeforeAll {
    foreach ($module in 'Helpers', 'ScenarioEngine', 'UserContext', 'OutputWriter', 'TagDisplay', 'TargetLicense', 'RemediationEngine') {
        Import-Module "$PSScriptRoot\..\modules\$module.psm1" -Force -DisableNameChecking
    }
    $script:cadRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:cadOldCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
    [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
    $script:cadNow = [datetime]::new(2026, 12, 1, 0, 0, 0, [System.DateTimeKind]::Utc)
    $script:cadSku = Initialize-SkuData -ScriptRoot $script:cadRoot -WarningAction SilentlyContinue 6>$null
    $script:cadActions = Import-RemediationActions -Path (Join-Path $script:cadRoot 'remediation\RemediationActions.json')
    $script:cadScenarios = @(Import-Scenarios -Path (Join-Path $script:cadRoot 'scenarios'))
    if ($script:cadScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:cadScenarios.Count)" }
    $script:cadHasNodeNow = [bool](Get-Command node -ErrorAction SilentlyContinue)

    # The sentence the cards add, spelled out (never built by the product helper).
    function script:Get-CadEvidence { param([string]$Says) return "The mailbox recorded $Says during the report period, so confirm that delegates use this calendar before converting the mailbox." }

    # One seat. -Mail holds the raw report cells by name (a name left out = a column the report lacks; $null = no row).
    function script:New-CadSeat {
        param(
            [string[]]$Skus = @('ENTERPRISEPACK'),
            [AllowNull()][hashtable]$Mail,
            [ValidateSet('recent', 'dormant', 'never')][string]$Arm = 'never',
            [string]$Verdict = '',
            [switch]$MdoScope, [switch]$Archive, [switch]$Hold, [switch]$Dlp, [switch]$NoTeamsDevice, [switch]$PstnZero,
            [int]$MailboxMB = 200,
            [int]$AgeDays = 0,   # 0 = an account of 2020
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
        $inventory.LkpUserObj[$Upn] = [pscustomobject]@{ DisplayName = $Upn; Department = 'Sales'; UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = $(if ($AgeDays -gt 0) { $script:cadNow.AddDays(-$AgeDays).ToString('yyyy-MM-ddTHH:mm:ssZ') } else { '2020-01-15T00:00:00Z' }) }
        $inventory.UserLicenseMap[$Upn] = $Skus -join '; '
        $inventory.UserDisabledPlansMap[$Upn] = @()
        $inventory.LkpMailboxType[$Upn] = 'UserMailbox'
        $inventory.LkpRecipientType[$Upn] = 'UserMailbox'
        $archiveState = if ($Archive) { 'Active' } else { 'None' }
        $inventory.LkpArchiveStatus[$Upn] = $archiveState; $inventory.LkpRecipientArchiveStatus[$Upn] = $archiveState
        if ($Hold) { $inventory.LkpLitigationHold[$Upn] = $true }
        if ($Arm -ne 'never') {
            $signIn = $script:cadNow.AddDays($(if ($Arm -eq 'dormant') { -100 } else { -10 })).ToString('yyyy-MM-ddTHH:mm:ssZ')
            $inventory.LkpSignIn[$Upn] = @{ lastSignInDateTime = $signIn; lastNonInteractiveSignInDateTime = $signIn }
        }
        $lookups = @{ ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser[$Upn] = [pscustomobject]@{ 'User Principal Name' = $Upn; 'Is Deleted' = 'False' }
        if ($null -ne $Mail) {
            $row = [ordered]@{ 'User Principal Name' = $Upn }
            $columns = [ordered]@{ Send = 'Send Count'; Receive = 'Receive Count'; Read = 'Read Count'; Created = 'Meeting Created Count'; Interacted = 'Meeting Interacted Count' }
            foreach ($name in $columns.Keys) { if ($Mail.ContainsKey($name)) { $row[$columns[$name]] = $Mail[$name] } }
            $lookups.Email[$Upn] = [pscustomobject]$row
        }
        $lookups.Mailbox[$Upn] = [pscustomobject]@{ 'Storage Used (Byte)' = [int64]$MailboxMB * 1MB; 'Item Count' = 10; 'Has Archive' = $(if ($Archive) { 'True' } else { 'False' }) }
        # An enforced Exchange DLP policy on every mailbox (the idiom of tests/ForwardingMailEvidence.Tests.ps1), read in part.
        $policies = @(if ($Dlp) { [pscustomobject]@{ Name = 'Mail policy'; Mode = 'Enable'; Enabled = $true; ExchangeLocation = @('All') } })
        $tenant = @{
            SkuData = $script:cadSku; ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; Lookups = $lookups; ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true
            TenantFamily = 'Enterprise'; ManagedDevicesLoaded = $true
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = $(if ($Dlp) { 'Partial' } else { 'Complete' }); DlpPolicies = $policies }
            AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData' | Where-Object { -not $NoTeamsDevice -or $_ -ne 'TeamsDeviceData' })
        }
        # A complete call log with no call for this account (the idiom of tests/TeamsPhoneDependency.Tests.ps1): a proven zero.
        if ($PstnZero) {
            $tenant.AvailableData = [string[]](@($tenant.AvailableData) + 'PstnData')
            $tenant.PstnCallProfile = @{ $Upn = @{ Domestic = 0; International = 0; Unknown = 0; Total = 0; Conference = 0; DirectRouting = 0 } }
            $tenant.PstnDataComplete = $true; $tenant.PstnDirectRoutingLoaded = $true; $tenant.PstnDirectRoutingComplete = $true; $tenant.PstnWindowDays = 90
            $tenant.UserLicenseOffTokensMap = @{}
        }
        $context = Build-UserContext -UPN $Upn -Lookups $lookups -SkuInventoryData $inventory -SkuData $script:cadSku -Thresholds $thresholds -Now $script:cadNow `
            -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
            -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
        if ($null -eq $context) { throw 'Build-UserContext returned no context' }
        $context.CaPolicies = ''; $context.RiskPolicies = ''; $context.MdoPolicyCoverage = ''; $context.MdoCoverageNonBuiltIn = [bool]$MdoScope
        if ($Verdict) { $context.NiSignatureVerdict = $Verdict }
        # The seat is what it says it is, or the test fails here.
        if ([bool]$context.IsDormant -ne ($Arm -eq 'dormant')) { throw "the seat is not on the $Arm arm -- IsDormant reads $($context.IsDormant)" }
        if ([bool]$context.IsLitigationHold -ne [bool]$Hold) { throw 'the hold did not reach the context' }
        if ([bool]($context.HasArchiveMailbox -or $context.ArchiveStatus -eq 'Active') -ne [bool]$Archive) { throw 'the archive did not reach the context' }
        return @{ Ctx = $context; Tenant = $tenant; Inventory = $inventory }
    }
    # The whole scenario set in order, then the real row. A scenario that threw would read as "no card".
    function script:Invoke-CadSet {
        param($Seat)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:cadScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        return @{ Seat = $Seat; Recs = $recs; Row = $row }
    }
    function script:Get-CadCard { param([string]$Key, [string]$Tag) return @($script:cadRun[$Key].Recs | Where-Object { $_.Tag -eq $Tag }) }
    function script:Get-CadTags { param([string]$Key) return @($script:cadRun[$Key].Recs | ForEach-Object { $_.Tag }) }
    # action -> accounts in it, from the exported CSV text, through the real remediation plan.
    function script:Get-CadPackages {
        param([string[]]$Keys)
        $csv = @($Keys | ForEach-Object { $script:cadRun[$_].Row } | ConvertTo-Csv | ConvertFrom-Csv)
        $plan = Build-RemediationPlan -UserRows $csv -ActionData $script:cadActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:cadSku
        $map = @{}
        foreach ($phase in @($plan.Phases)) { foreach ($package in @($phase.Packages)) { $map[$package.Action] = @($package.Users | ForEach-Object { $_.UPN }) } }
        return $map
    }
    function script:Assert-CadMoney {
        param($Value, [decimal]$Amount, [string]$Because)
        $Value | Should -BeOfType ([decimal]) -Because $Because
        $Value | Should -Be $Amount -Because $Because
    }

    # The shapes of the report row: raw cells by name, the mail columns measured at the route's own receive count.
    function script:Get-CadMail {
        param([string]$Shape, [int]$Receive)
        $mail = @{ Send = 0; Receive = $Receive; Read = 0 }
        switch ($Shape) {
            'zero'     { $mail.Created = 0;  $mail.Interacted = 0 }
            'cblank0'  { $mail.Created = ''; $mail.Interacted = 0 }
            'bothmiss' { }
            'c2i0'     { $mail.Created = 2;  $mail.Interacted = 0 }
            'c0i7'     { $mail.Created = 0;  $mail.Interacted = 7 }
            'c2i7'     { $mail.Created = 2;  $mail.Interacted = 7 }
            'c1i1'     { $mail.Created = 1;  $mail.Interacted = 1 }
            'c2blank'  { $mail.Created = 2;  $mail.Interacted = '' }
            'c2miss'   { $mail.Created = 2 }
            'blank7'   { $mail.Created = '';  $mail.Interacted = 7 }
            'miss7'    { $mail.Interacted = 7 }
            default    { throw "unknown calendar shape $Shape" }
        }
        return $mail
    }
    # The route -> the seat. 150 received, 200 MB, one paid SKU (the plan's fixture); the secondary suggestion has ten received.
    function script:New-CadRouteSeat {
        param([string]$Route, [string]$Shape, [string]$Upn)
        $receive = if ($Route -eq 's030') { 10 } else { 150 }
        $arm = if ($Route -like '*040') { 'dormant' } else { 'never' }
        return New-CadSeat -Skus 'ENTERPRISEPACK' -Arm $arm -MdoScope:($Route -like 'm*') -Archive:($Route -like 'b*') -Mail (Get-CadMail $Shape $receive) -Upn $Upn
    }

    # --- the rendered card -------------------------------------------------------------------------------------------------
    function script:Get-CadJsBlock {
        param([string]$Html, [string]$Start, [string]$End)
        $from = $Html.IndexOf($Start, [StringComparison]::Ordinal)
        if ($from -lt 0) { throw "Rendered heatmap did not contain: $Start" }
        $to = $Html.IndexOf($End, $from, [StringComparison]::Ordinal)
        if ($to -lt $from) { throw "Rendered heatmap did not contain, after '$Start': $End" }
        return $Html.Substring($from, $to - $from)
    }
    # The bullets of a fragment, decoded (the same regex tests/CardWordingRender.Tests.ps1 uses). It FLATTENS every list in the fragment.
    function script:Get-CadBullets {
        param([string]$Html)
        return @([regex]::Matches($Html, '<li style="margin-bottom:4px;line-height:1.5">(?<text>.*?)</li>') |
            ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
    }
    # The outer cards of formatRec's output, in tag order: each is { Html; Lists = the inner body lists; Bullets = those of its one list }.
    function script:Get-CadCards {
        param([string]$Html)
        $chunks = @($Html -split '(?=<li style="margin-bottom:12px;padding:8px 10px;)' | Where-Object { $_ -like '<li style="margin-bottom:12px;*' })
        return @($chunks | ForEach-Object {
            $lists = @([regex]::Matches($_, '<ul style="margin:4px 0;padding-left:18px;list-style:disc">(?<body>.*?)</ul>') | ForEach-Object { $_.Groups['body'].Value })
            @{ Html = $_; Lists = $lists; Bullets = $(if ($lists.Count -eq 1) { Get-CadBullets $lists[0] } else { @() }) }
        })
    }
    # Is exactly one bullet the sentence, whole? Whole-text equality, so extra text, a sentence split in two and a repeat all fail.
    function script:Test-CadOne {
        param([string[]]$Bullets, [string]$Sentence)
        return (@($Bullets | Where-Object { $_ -ceq $Sentence }).Count -eq 1)
    }
    # The segment of a re-imported row that belongs to the card of a tag: by its position in 'All Tags'.
    function script:Get-CadSegment {
        param($CsvRow, [string]$Tag)
        $tags = @($CsvRow.'All Tags' -split ';\s*' | Where-Object { $_ })
        $segments = @($CsvRow.Assessment -split ' \| ')
        if ($segments.Count -ne $tags.Count) { throw "the row has $($tags.Count) tags and $($segments.Count) assessment segments" }
        $index = [array]::IndexOf($tags, $Tag)
        if ($index -lt 0) { return $null }
        return @{ Index = $index; Text = $segments[$index] }
    }

    # --- the runs -----------------------------------------------------------------------------------------------------------
    $script:cadRun = @{}
    $routes = 'p030', 'm030', 'p040', 'm040', 'b030', 'b040', 's030'
    $shapes = @('zero', 'cblank0', 'bothmiss', 'c2i0', 'c0i7', 'c2i7', 'c1i1', 'c2blank', 'c2miss', 'blank7', 'miss7')
    foreach ($route in $routes) {
        foreach ($shape in $shapes) {
            $key = "$route-$shape"
            $script:cadRun[$key] = Invoke-CadSet (New-CadRouteSeat -Route $route -Shape $shape -Upn "$key@contoso.com")
        }
    }
    # Control seats: the archive alone and the hold alone on the 150-received eligible case, both beside a positive calendar and beside a zero one.
    foreach ($arm in 'never', 'dormant') {
        $n = if ($arm -eq 'never') { '030' } else { '040' }
        foreach ($shape in 'zero', 'c2i7') {
            $script:cadRun["hold$n-$shape"] = Invoke-CadSet (New-CadSeat -Arm $arm -Hold -Mail (Get-CadMail $shape 150) -Upn "hold$n-$shape@contoso.com")
        }
    }
    foreach ($shape in 'zero', 'c2i7') {
        $script:cadRun["auto030-$shape"] = Invoke-CadSet (New-CadSeat -Arm never -Verdict 'Automation' -Mail (Get-CadMail $shape 10) -Upn "auto030-$shape@contoso.com")
    }

    # --- Finding 28 stage 2b: the conversions that are withheld (the same lines as BeforeDiscovery) ------------------------------
    $cadSpecRun = @'
        b030;030;200;plain;archive;nodlp;ENTERPRISEPACK;Archive
        b040;040;200;plain;archive;nodlp;ENTERPRISEPACK;Archive
        bm030;030;200;mdo;archive;nodlp;ENTERPRISEPACK;Archive
        bm040;040;200;mdo;archive;nodlp;ENTERPRISEPACK;Archive
        o50-030;030;51200;plain;noarch;nodlp;ENTERPRISEPACK;Oversize
        o50-040;040;51200;plain;noarch;nodlp;ENTERPRISEPACK;Oversize
        o50m-030;030;51200;mdo;noarch;nodlp;ENTERPRISEPACK;Oversize
        o50m-040;040;51200;mdo;noarch;nodlp;ENTERPRISEPACK;Oversize
        o51-030;030;51201;plain;noarch;nodlp;ENTERPRISEPACK;Oversize
        o51-040;040;51201;plain;noarch;nodlp;ENTERPRISEPACK;Oversize
        o60-030;030;61440;plain;noarch;nodlp;ENTERPRISEPACK;Oversize
        o60-040;040;61440;plain;noarch;nodlp;ENTERPRISEPACK;Oversize
        n-030;030;51199;plain;noarch;nodlp;ENTERPRISEPACK;Near
        n-040;040;51199;plain;noarch;nodlp;ENTERPRISEPACK;Near
        dlp-p030;030;200;plain;noarch;dlp;ENTERPRISEPACK;Dlp
        dlp-m030;030;200;mdo;noarch;dlp;ENTERPRISEPACK;Dlp
        dlp-p040;040;200;plain;noarch;dlp;ENTERPRISEPACK;Dlp
        dlp-m040;040;200;mdo;noarch;dlp;ENTERPRISEPACK;Dlp
        ph-p030;030;200;plain;noarch;nodlp;SPE_E5;Phone
        ph-m030;030;200;mdo;noarch;nodlp;SPE_E5;Phone
        ph-p040;040;200;plain;noarch;nodlp;SPE_E5;Phone
        ph-m040;040;200;mdo;noarch;nodlp;SPE_E5;Phone
        pho-030;030;51200;plain;noarch;nodlp;SPE_E5;PhoneBlocked
        pho-040;040;51200;plain;noarch;nodlp;SPE_E5;PhoneBlocked
        pha-030;030;200;plain;archive;nodlp;SPE_E5;PhoneBlocked
        pha-040;040;200;plain;archive;nodlp;SPE_E5;PhoneBlocked
'@
    $script:cadSpecCfg = @(foreach ($line in ($cadSpecRun -split "`n")) {
        $f = $line.Trim() -split ';'
        if ($f.Count -ne 8) { continue }
        @{ Id = $f[0]; Route = $f[1]; Size = [int]$f[2]; Mdo = ($f[3] -eq 'mdo'); Archive = ($f[4] -eq 'archive'); Dlp = ($f[5] -eq 'dlp'); Skus = $f[6]; Kind = $f[7] }
    })
    function script:New-CadWithheldSeat {
        param($Cfg, [string]$Shape, [string]$Upn)
        $arm = if ($Cfg.Route -eq '040') { 'dormant' } else { 'never' }
        return New-CadSeat -Skus $Cfg.Skus -Arm $arm -MdoScope:$Cfg.Mdo -Archive:$Cfg.Archive -Dlp:$Cfg.Dlp -MailboxMB $Cfg.Size -Mail (Get-CadMail $Shape 150) -Upn $Upn
    }
    # The archive seats of the first runs above are the same seats: they are not built twice.
    foreach ($cfg in $script:cadSpecCfg) {
        foreach ($shape in 'zero', 'c2i0', 'c0i7', 'c2i7') {
            $key = "$($cfg.Id)-$shape"
            if (-not $script:cadRun.ContainsKey($key)) { $script:cadRun[$key] = Invoke-CadSet (New-CadWithheldSeat $cfg $shape "$key@contoso.com") }
        }
    }
    # --- Review round 1: the long cards, the held secondary suggestion and the reviewed text ------------------------------------
    # SPE_E3 seats (the same loops as BeforeDiscovery's $cadLong). Each beside a measured zero and beside 2 created / 7 interacted.
    foreach ($route in 'p030', 'm030', 'p040', 'm040', 's030', 'sm030') {
        foreach ($extra in 'dyn', 'nodev', 'od', 'all') {
            foreach ($shape in 'zero', 'c2i7') {
                $key = "long-$route-$extra-$shape"
                $skus = @('SPE_E3') + @(if ($extra -in 'dyn', 'all') { 'DYN365_ENTERPRISE_SALES' })
                $seat = New-CadSeat -Skus $skus -Arm $(if ($route -like '*040') { 'dormant' } else { 'never' }) -MdoScope:($route -like '*m0*') -NoTeamsDevice:($extra -in 'nodev', 'all') `
                    -Mail (Get-CadMail $shape $(if ($route -like 's*') { 10 } else { 150 })) -Upn "$key@contoso.com"
                if ($extra -in 'od', 'all') { $seat.Ctx.ODStorageMB = 2048; $seat.Ctx.ODFileCount = 300 }
                $script:cadRun[$key] = Invoke-CadSet $seat
            }
        }
    }
    foreach ($route in 'p030', 'm030', 'p040', 'm040', 's030', 'sm030') { foreach ($extra in 'q', 'qall') { foreach ($shape in 'zero', 'c2i7') {
        $key = "quiet-$route-$extra-$shape"
        $skus = @('SPE_E5') + @(if ($extra -eq 'qall') { 'DYN365_ENTERPRISE_SALES' })
        $seat = New-CadSeat -Skus $skus -PstnZero -Arm $(if ($route -like '*040') { 'dormant' } else { 'never' }) -MdoScope:($route -like '*m0*') -NoTeamsDevice:($extra -eq 'qall') `
            -Mail (Get-CadMail $shape $(if ($route -like 's*') { 10 } else { 150 })) -Upn "$key@contoso.com"
        if ($extra -eq 'qall') { $seat.Ctx.ODStorageMB = 2048; $seat.Ctx.ODFileCount = 300 }
        $script:cadRun[$key] = Invoke-CadSet $seat
    } } }
    # The secondary suggestion on a card held for Exchange DLP (SPE_E3 under an enforced policy) and for the telephone service (SPE_E5).
    foreach ($held in @{ Id = 'dlp'; Skus = 'SPE_E3'; Dlp = $true }, @{ Id = 'phone'; Skus = 'SPE_E5'; Dlp = $false }) {
        foreach ($shape in 'zero', 'c2i7') {
            $key = "held-s030-$($held.Id)-$shape"
            $script:cadRun[$key] = Invoke-CadSet (New-CadSeat -Skus $held.Skus -Arm never -Dlp:$held.Dlp -Mail (Get-CadMail $shape 10) -Upn "$key@contoso.com")
        }
    }
    # The secondary suggestion in the onboarding window (an account of 45 days): the profile stays, the conversion offer goes.
    foreach ($shape in 'zero', 'c2i7') {
        $script:cadRun["band-s030-$shape"] = Invoke-CadSet (New-CadSeat -Arm never -AgeDays 45 -Mail (Get-CadMail $shape 10) -Upn "band-s030-$shape@contoso.com")
    }
    # The reviewed text of the default mode (PR #471), from the same runs: 'Assessment Details' is what the dashboard shows.
    Import-Module "$PSScriptRoot\..\modules\AssessmentText.psm1" -Force -DisableNameChecking
    $script:cadReviewed = @{}
    foreach ($route in 'p030', 'm030', 'p040', 'm040', 's030', 'b030', 'b040', 'held-s030-dlp', 'held-s030-phone') {
        foreach ($shape in 'zero', 'c2i7') {
            $run = $script:cadRun["$route-$shape"]
            $evidence = New-LoaPresentationEvidence -Inventory $run.Seat.Inventory -Tenant $run.Seat.Tenant
            $script:cadReviewed["$route-$shape"] = New-LoaAssessmentPresentation -Evidence $evidence -Context $run.Seat.Ctx -Recommendations $run.Recs -Row $run.Row -ReportPeriod 'D90'
        }
    }

    # One count unread (blank) and one missing column: the card names the count it has, and so does the summary.
    foreach ($shape in 'c2blank', 'miss7') {
        $run = $script:cadRun["p030-$shape"]
        $script:cadReviewed["p030-$shape"] = New-LoaAssessmentPresentation -Evidence (New-LoaPresentationEvidence -Inventory $run.Seat.Inventory -Tenant $run.Seat.Tenant) -Context $run.Seat.Ctx -Recommendations $run.Recs -Row $run.Row -ReportPeriod 'D90'
    }
    $script:cadSummarySays = 'The calendar recorded 2 meetings created and 7 meeting interactions in 90 days.'
    # One finding of the short summary, from a card typed out here: the tags whose cards name the counts outside the conversion routes.
    function script:Get-CadFinding {
        param([string]$Tag, [string]$Text, [string]$Shape = 'c2i7', [hashtable]$Metadata = @{}, [string]$Period = 'D90')
        $rec = [Recommendation]::new()
        $rec.Tag = $Tag; $rec.Category = $Tag; $rec.Text = $Text; $rec.Tier = 2; $rec.Confidence = 'Review'; $rec.Metadata = $Metadata
        $row = [pscustomobject]@{ 'All Tags' = $Tag; Assessment = $Text }
        return Get-LoaFindingText -Context $script:cadRun["p030-$Shape"].Seat.Ctx -Recommendation $rec -Ordinal 0 -Row $row -ReportPeriod $Period -Evidence @{}
    }
    $script:cadNamed = 'Activity was recorded: calendar activity (2 meetings created and 7 meeting interactions). Review the account.'
    $script:cadUnnamed = 'Activity was recorded. Review the account.'

    # The text the calendar may never put on a card whose conversion is withheld.
    $script:cadForbidden = 'delegates|The mailbox recorded|meetings? created|meeting interactions?'
    function script:Get-CadMeta {
        param($Card)
        return (@($Card.Metadata.Keys | Sort-Object | ForEach-Object { "$_=$(@($Card.Metadata[$_]) -join '+')" }) -join '|')
    }
    function script:Get-CadHeldFacts {
        param([string]$Key, [string]$Tag)
        $facts = Get-CadFacts $Key $Tag
        $cards = @(Get-CadCard $Key $Tag)
        $facts['Count'] = $cards.Count
        $facts['Meta'] = Get-CadMeta $cards[0]
        return $facts
    }
    # What each kind of withheld card is, on the measured-zero twin and on the positive seat alike.
    function script:Assert-CadKind {
        param($Card, [string]$Kind, [string]$Because)
        $Card | Should -Not -BeNullOrEmpty -Because $Because
        $meta = $Card.Metadata
        if ($Kind -eq 'Near') {
            $Card.Tier | Should -Be 1 -Because $Because
            $Card.Confidence | Should -BeExactly 'High' -Because $Because
            Assert-CadMoney $Card.Savings 330.96d $Because
            [bool]$meta['ConversionBlocked'] | Should -BeFalse -Because $Because
            $meta.ContainsKey('RemediationIneligible') | Should -BeFalse -Because $Because
            return
        }
        $Card.Tier | Should -Be 2 -Because $Because
        $Card.Confidence | Should -BeExactly 'Review' -Because $Because
        Assert-CadMoney $Card.Savings 0 $Because
        $meta.ContainsKey('FlaggedSkus') | Should -BeFalse -Because "$Because : a withheld conversion claims no license"
        switch ($Kind) {
            'Archive' {
                $meta['ConversionBlocked'] | Should -BeTrue -Because $Because
                $meta.ContainsKey('RemediationIneligible') | Should -BeFalse -Because $Because
                $Card.Text | Should -Match 'Conversion to an unlicensed shared mailbox is blocked' -Because $Because
                $Card.Text | Should -Match 'in-place archive' -Because $Because
            }
            'Oversize' {
                $meta['ConversionBlocked'] | Should -BeTrue -Because $Because
                $meta.ContainsKey('RemediationIneligible') | Should -BeFalse -Because $Because
                $Card.Text | Should -Match 'Conversion to an unlicensed shared mailbox is blocked' -Because $Because
                $Card.Text | Should -Match 'at or over the 50 GB unlicensed shared-mailbox cap' -Because $Because
            }
            'Dlp' {
                $meta['RemediationIneligible'] | Should -BeTrue -Because $Because
                $meta.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeTrue -Because $Because
                $meta.ContainsKey('TeamsPhoneBlockedSkus') | Should -BeFalse -Because $Because
                $Card.Text | Should -Match 'is not proposed while this is open' -Because $Because
            }
            'Phone' {
                $meta['RemediationIneligible'] | Should -BeTrue -Because $Because
                $meta.ContainsKey('TeamsPhoneBlockedSkus') | Should -BeTrue -Because $Because
                $meta.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeFalse -Because $Because
                $Card.Text | Should -Match 'Verify the telephone service of this account first\.' -Because $Because
            }
            'PhoneBlocked' {
                $meta['RemediationIneligible'] | Should -BeTrue -Because $Because
                $meta['ConversionBlocked'] | Should -BeTrue -Because $Because
                $meta.ContainsKey('TeamsPhoneBlockedSkus') | Should -BeTrue -Because $Because
                $meta.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeFalse -Because $Because
                $Card.Text | Should -Match 'Verify the telephone service of this account first\.' -Because $Because
                $Card.Text | Should -Match 'The conversion is also blocked' -Because $Because
            }
            default { throw "unknown kind $Kind" }
        }
    }

    # --- the real CSV, read back --------------------------------------------------------------------------------------------
    $rows = @($script:cadRun.Values | ForEach-Object { $_.Row })
    $folder = Join-Path $TestDrive 'calendar-conversion'
    New-Item -ItemType Directory -Force -Path $folder | Out-Null
    # The synthetic two-card row of the plan's negative control: the same real row type, with the prepared text and tags.
    $controlRow = $script:cadRun['p030-zero'].Row.PSObject.Copy()
    $controlRow.'User Principal Name' = 'control@contoso.com'
    $controlRow.'All Tags' = 'NEVER_SIGNED_IN; STALE_SIGNIN'
    $controlRow.Assessment = "The mailbox received ten messages. The mailbox has a calendar. | $(Get-CadEvidence '2 meetings created') The mailbox received mail."
    $path = Export-LicenseOptimizationCsv -Rows (@($rows) + @($controlRow)) -OutputFolder $folder -Timestamp '20990101_000000' 6> $null
    $script:cadCsv = @{}
    foreach ($imported in @(Import-Csv -LiteralPath $path)) { $script:cadCsv[$imported.'User Principal Name' -replace '@contoso\.com$', ''] = $imported }

    # --- the dashboard's formatRec in node, for every re-imported row ---------------------------------------------------------
    $script:cadCards = @{}
    if ($script:cadHasNodeNow) {
        & "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -OutputFolder $folder *> $null
        $htmlPath = Get-ChildItem -LiteralPath $folder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1 -ExpandProperty FullName
        if (-not $htmlPath) { throw 'Heatmap emitted no HTML' }
        $html = Get-Content -Raw -LiteralPath $htmlPath
        $jobs = @($script:cadCsv.Keys | ForEach-Object {
            $r = $script:cadCsv[$_]
            [ordered]@{ name = $_; text = [string]$r.Assessment; tags = @($r.'All Tags' -split ';\s*' | Where-Object { $_ }); category = [string]$r.'Assessment Category' }
        })
        $inputPath = Join-Path $folder 'cases.json'
        $outputPath = Join-Path $folder 'cards.json'
        [System.IO.File]::WriteAllText($inputPath, ($jobs | ConvertTo-Json -Depth 5 -AsArray), [System.Text.UTF8Encoding]::new($false))
        $js = @(
            Get-CadJsBlock $html 'const TAG_DISPLAY_LABELS =' 'const TAG_ROUTE_MAP ='
            Get-CadJsBlock $html 'const TAG_LABEL_STYLE_MAP =' 'function showTab('
            Get-CadJsBlock $html 'function escHtml(s)' '// ---- Universal sortable'
            Get-CadJsBlock $html 'function cleanBody(s)' 'function renderSubAlerts('
            Get-CadJsBlock $html 'function extractAmount(body)' 'const REC_LABEL_COLORS'
            Get-CadJsBlock $html 'function styleNotes(html)' '// TAG_DISPLAY_LABELS is declared'
            Get-CadJsBlock $html 'function getTagLabelStyle(tag)' '// Render a segment body'
            Get-CadJsBlock $html 'function formatRecBody(body)' 'function formatRec(raw, tags, category)'
            Get-CadJsBlock $html 'function formatRec(raw, tags, category)' 'function renderDashboard('
            "const fs = require('fs');"
            "const jobs = JSON.parse(fs.readFileSync($($inputPath | ConvertTo-Json -Compress), 'utf8'));"
            'const out = {};'
            'for (const j of jobs) { out[j.name] = formatRec(j.text, j.tags, j.category); }'
            "fs.writeFileSync($($outputPath | ConvertTo-Json -Compress), JSON.stringify(out), 'utf8');"
        ) -join "`n"
        $scriptPath = Join-Path $folder 'render-cards.js'
        [System.IO.File]::WriteAllText($scriptPath, $js, [System.Text.UTF8Encoding]::new($false))
        $raw = (& node $scriptPath 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0) { throw "formatRec failed in node: $raw" }
        $rendered = [System.IO.File]::ReadAllText($outputPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($card in $rendered.PSObject.Properties) { $script:cadCards[$card.Name] = [string]$card.Value }
    }
    # The rendered card of a run's tag: the outer card at the tag's position in 'All Tags'.
    function script:Get-CadRendered {
        param([string]$Key, [string]$Tag)
        $segment = Get-CadSegment $script:cadCsv[$Key] $Tag
        if ($null -eq $segment) { return $null }
        $cards = @(Get-CadCards $script:cadCards[$Key])
        if ($cards.Count -ne @($script:cadCsv[$Key].'All Tags' -split ';\s*' | Where-Object { $_ }).Count) { throw "$Key rendered $($cards.Count) cards" }
        return $cards[$segment.Index]
    }
    # One run's measured facts, to compare a positive with its measured-zero baseline.
    function script:Get-CadFacts {
        param([string]$Key, [string]$Tag)
        $run = $script:cadRun[$Key]
        $csv = $script:cadCsv[$Key]
        $packages = Get-CadPackages $Key
        return [ordered]@{
            Tags       = (Get-CadTags $Key) -join ','
            Cards      = (@($run.Recs | ForEach-Object { "$($_.Tag):$($_.Tier):$($_.Confidence):$([decimal]$_.Savings):$(@($_.Metadata['FlaggedSkus']) -join '+')" }) -join '|')
            Row        = "$($run.Row.'Estimated Annual Savings (EUR)')"
            Breakdown  = "$($csv.'Savings Breakdown')"
            Ineligible = "$($csv.'Remediation Ineligible Tags')"
            Packages   = (@($packages.Keys | Sort-Object | ForEach-Object { "$($_)=$(@($packages[$_]).Count)" }) -join ';')
            Blocked    = [bool](@(Get-CadCard $Key $Tag)[0].Metadata['ConversionBlocked'])
        }
    }
}

AfterAll {
    if ($script:cadOldCulture) { [System.Threading.Thread]::CurrentThread.CurrentCulture = $script:cadOldCulture }
}

Describe 'Finding 28 stage 2: the harness reaches the cards it claims to check' {
    It '(control) every seat is on the route it is named for: <Route>' -ForEach $script:cadRoutes {
        (Get-CadCard "$Route-zero" $Tag).Count | Should -Be 1
        foreach ($shape in 'c2i0', 'c0i7', 'c2i7', 'c1i1', 'c2blank', 'c2miss', 'blank7', 'miss7', 'cblank0', 'bothmiss') {
            $script:cadRun.ContainsKey("$Route-$shape") | Should -BeTrue -Because "$Route $shape"
            $script:cadCsv.ContainsKey("$Route-$shape") | Should -BeTrue
        }
    }
    It '(control) the positive shapes of this file are the shapes it ran, and each reads as the passage it is named for' -ForEach $script:cadPositive {
        $script:cadRun.ContainsKey("p030-$Shape") | Should -BeTrue
        $reading = Get-LoaCalendarUseReading -Ctx $script:cadRun["p030-$Shape"].Seat.Ctx
        $reading.Used | Should -BeTrue
        Get-LoaCalendarUsePhrase -Reading $reading | Should -BeExactly $Says
    }
    It '(control) the measured-zero baseline of each route is the card, tier, confidence and price the route is named for: <Route>' -ForEach $script:cadRoutes {
        $card = (Get-CadCard "$Route-zero" $Tag)[0]
        $card.Tier | Should -Be $Tier
        $card.Confidence | Should -BeExactly $Confidence
        Assert-CadMoney $card.Savings $Savings $Route
        [bool]$card.Metadata['ConversionBlocked'] | Should -Be $Blocked
        if ($Route -eq 's030') {
            (Get-CadTags "$Route-zero") | Should -Not -Contain 'SHARED_MBX_CANDIDATE'
            $card.Text | Should -Match 'Consider whether conversion to a shared mailbox'
            (Get-CadPackages "$Route-zero").Keys | Should -Not -Contain 'Reclaim never-used licenses' -Because 'the account receives mail: no package files it as never used'
        }
        if ($Convert) {
            Assert-CadMoney ($script:cadRun["$Route-zero"].Row.'Estimated Annual Savings (EUR)') $Savings "$Route row"
            (Get-CadPackages "$Route-zero").Keys | Should -Contain 'Convert to shared mailboxes'
        }
    }
}

Describe 'Finding 28 stage 2: the conversion is kept, whatever the calendar says' {
    It '(control) <Route>, <Shape>: the conversion is kept: the same tags, cards, claims, price, ineligible marks and package as the measured-zero baseline' -ForEach $script:cadAllRows {
        $base = Get-CadFacts "$Route-zero" $Tag
        $run = Get-CadFacts "$Route-$Shape" $Tag
        foreach ($name in $base.Keys) { "$($run[$name])" | Should -BeExactly "$($base[$name])" -Because "$Route $Shape : $name" }
        $card = (Get-CadCard "$Route-$Shape" $Tag)[0]
        $card.Tier | Should -Be $Tier
        $card.Confidence | Should -BeExactly $Confidence
        Assert-CadMoney $card.Savings $Savings "$Route $Shape"
        if ($Convert) {
            Assert-CadMoney ($script:cadRun["$Route-$Shape"].Row.'Estimated Annual Savings (EUR)') $Savings "$Route $Shape row"
            (Get-CadPackages "$Route-$Shape").Keys | Should -Contain 'Convert to shared mailboxes' -Because 'membership in the conversion package matches the baseline'
        }
        # s030 is 030's review card: it only suggests the conversion in its text, and no remediation package acts on it.
        if ($Route -eq 's030') { $card.Metadata['RemediationIneligible'] | Should -BeTrue -Because 'the review card of an account with measured activity is an advisory' }
        else { $card.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse -Because 'the conversion is kept, not held' }
        if (-not $Disclose) {
            $card.Text | Should -BeExactly (Get-CadCard "$Route-zero" $Tag)[0].Text -Because 'the blocked card is the existing card (the question of its disclosure is open)'
        }
    }
    It '(control) a blank cell and a missing column leave the card byte for byte what it was: <Route>, <Shape>' -ForEach @(
        foreach ($route in $script:cadRoutes) { foreach ($shape in 'cblank0', 'bothmiss') { @{ Route = $route.Route; Tag = $route.Tag; Shape = $shape } } }
    ) {
        $zero = (Get-CadCard "$Route-zero" $Tag)[0].Text
        (Get-CadCard "$Route-$Shape" $Tag)[0].Text | Should -BeExactly $zero
        $zero | Should -Not -Match 'The mailbox recorded'
        $zero | Should -Not -Match 'delegates'
    }
}

Describe 'Finding 28 stage 2: the card names the calendar counts and asks for the delegates, in the CSV' {
    It '<Route>, <Shape>: the one sentence with the counts and the request stands in the card''s own segment, verbatim, once' -ForEach $script:cadRows {
        $segment = Get-CadSegment $script:cadCsv["$Route-$Shape"] $Tag
        $segment | Should -Not -BeNullOrEmpty
        ([regex]::Matches($segment.Text, [regex]::Escape((Get-CadEvidence $Says)))).Count | Should -Be 1 -Because "$Route $Shape : the sentence"
        ([regex]::Matches($segment.Text, 'confirm that delegates')).Count | Should -Be 1
        ([regex]::Matches($segment.Text, 'The mailbox recorded')).Count | Should -Be 1
    }
    It '<Route>, <Shape>: a count the report did not give has no label and no zero in the disclosure' -ForEach @($script:cadRows | Where-Object { $_.Shape -in 'c2blank', 'c2miss', 'blank7', 'miss7' }) {
        $disclosure = [regex]::Match((Get-CadSegment $script:cadCsv["$Route-$Shape"] $Tag).Text, 'The mailbox recorded [^.]*\.').Value
        $disclosure | Should -BeExactly (Get-CadEvidence $Says)
        if ($Shape -in 'c2blank', 'c2miss') { $disclosure | Should -Not -Match 'interaction|\b0\b' }
        if ($Shape -in 'blank7', 'miss7') { $disclosure | Should -Not -Match 'created|\b0\b' }
    }
    It 'restoring the missing input as an explicit zero restores its label and its zero: <Route>' -ForEach $script:cadDiscloseRoutes {
        (Get-CadSegment $script:cadCsv["$Route-c2i0"] $Tag).Text | Should -Match ([regex]::Escape('2 meetings created and 0 meeting interactions during the report period, so confirm'))
        (Get-CadSegment $script:cadCsv["$Route-c0i7"] $Tag).Text | Should -Match ([regex]::Escape('0 meetings created and 7 meeting interactions during the report period, so confirm'))
    }
    It '(control) the measured-zero card carries no calendar disclosure: <Route>' -ForEach $script:cadRoutes {
        $text = (Get-CadSegment $script:cadCsv["$Route-zero"] $Tag).Text
        $text | Should -Not -Match 'The mailbox recorded'
        $text | Should -Not -Match 'delegates'
    }
}

Describe '030 secondary suggestion: the profile no longer claims "no other workload activity" beside a calendar' {
    It '(control) beside a measured zero, a blank cell or a missing column the profile keeps the phrase in the CSV and in the rendered card: <Shape>' -ForEach @(@{ Shape = 'zero' }, @{ Shape = 'cblank0' }, @{ Shape = 'bothmiss' }) {
        (Get-CadSegment $script:cadCsv["s030-$Shape"] 'NEVER_SIGNED_IN').Text | Should -Match 'The receive-only profile \(0 sent, 10 received, no other workload activity\) matches a mailbox used only to receive mail\.'
        if ($script:cadHasNodeNow) {
            ((Get-CadRendered "s030-$Shape" 'NEVER_SIGNED_IN').Bullets -join ' ') | Should -Match 'no other workload activity'
        }
    }
    It '<Shape>: the phrase is absent from the whole card in the CSV and the rendered card, the receipt of mail is still reported and the conversion suggestion stays' -ForEach $script:cadPositive {
        $text = (Get-CadSegment $script:cadCsv["s030-$Shape"] 'NEVER_SIGNED_IN').Text
        $text | Should -Not -Match 'no other workload activity'
        $text | Should -Match 'received mail in the last 90 days'
        $text | Should -Match ([regex]::Escape(' The mail profile is receive-only (0 sent, 10 received). '))
        $text | Should -Match 'Consider whether conversion to a shared mailbox'
        if ($script:cadHasNodeNow) {
            $card = Get-CadRendered "s030-$Shape" 'NEVER_SIGNED_IN'
            $card.Html | Should -Not -Match 'no other workload activity'
            $card.Html | Should -Match 'received mail in the last 90 days'
            ($card.Bullets -join ' ') | Should -Match 'Consider whether conversion to a shared mailbox'
        }
    }
    It '(control) the card is the same Review card of EUR 0 with the same tier and the same mark as without a calendar: the mail opens the branch' {
        $card = (Get-CadCard 's030-c2i7' 'NEVER_SIGNED_IN')[0]
        $card.Tier | Should -Be 2
        $card.Confidence | Should -BeExactly 'Review'
        $card.Metadata['RemediationIneligible'] | Should -BeTrue
        [bool](Get-CadCard 's030-zero' 'NEVER_SIGNED_IN')[0].Metadata['RemediationIneligible'] | Should -BeTrue
        Assert-CadMoney $card.Savings 0 'the secondary card'
    }
    It '(control) the automation card (the other branch with a conversion option) is absent beside a calendar, and present without it' {
        (Get-CadTags 'auto030-zero') | Should -Contain 'AUTOMATION_ACCOUNT'
        (Get-CadTags 'auto030-c2i7') | Should -Not -Contain 'AUTOMATION_ACCOUNT'
        (Get-CadTags 'auto030-c2i7') | Should -Contain 'NEVER_SIGNED_IN'
    }
}

Describe 'Finding 28 stage 2: the dashboard shows the sentence as one bullet of the card''s own list' {
    It '<Route>, <Shape>: exactly one bullet is the sentence, whole, in the one body list of the target card' -Skip:(-not $script:cadHasNode) -ForEach $script:cadRows {
        $card = Get-CadRendered "$Route-$Shape" $Tag
        $card.Lists.Count | Should -Be 1 -Because 'one body list on the target card'
        Test-CadOne $card.Bullets (Get-CadEvidence $Says) | Should -BeTrue -Because "$Route $Shape : $($card.Bullets -join ' // ')"
        @($card.Bullets | Where-Object { $_ -match 'delegates' }).Count | Should -Be 1
    }
    It '<Route>, <Shape>: a count the report did not give has no label and no zero in the rendered disclosure' -Skip:(-not $script:cadHasNode) -ForEach @($script:cadRows | Where-Object { $_.Shape -in 'c2blank', 'c2miss', 'blank7', 'miss7' }) {
        $bullet = @((Get-CadRendered "$Route-$Shape" $Tag).Bullets | Where-Object { $_ -like 'The mailbox recorded*' })
        $bullet.Count | Should -Be 1
        $bullet[0] | Should -BeExactly (Get-CadEvidence $Says)
        if ($Shape -in 'c2blank', 'c2miss') { $bullet[0] | Should -Not -Match 'interaction|\b0\b' }
        if ($Shape -in 'blank7', 'miss7') { $bullet[0] | Should -Not -Match 'created|\b0\b' }
    }
    It '(control) the measured-zero card renders no calendar bullet: <Route>' -Skip:(-not $script:cadHasNode) -ForEach $script:cadRoutes {
        $card = Get-CadRendered "$Route-zero" $Tag
        ($card.Bullets -join ' ') | Should -Not -Match 'The mailbox recorded'
        ($card.Bullets -join ' ') | Should -Not -Match 'delegates'
    }
    It 'the card keeps the 7-bullet budget and gains <Added> bullet (the calendar sentence): <Route>' -Skip:(-not $script:cadHasNode) -ForEach $script:cadDiscloseRoutes {
        $with = @((Get-CadRendered "$Route-c2i7" $Tag).Bullets).Count
        $without = @((Get-CadRendered "$Route-zero" $Tag).Bullets).Count
        $with | Should -Be ($without + $Added) -Because 'the calendar sentence is the only bullet added'
        $with | Should -BeLessOrEqual 7 -Because "$Route : $with bullets against the budget of 7"
    }
}

Describe 'Finding 28 stage 2: a sentence of a neighbouring card does not count (the synthetic two-card control)' {
    It '(control) renders two outer cards in tag order, each with one body list of two sentence bullets, and the sentence is on the second card' -Skip:(-not $script:cadHasNode) {
        $csv = $script:cadCsv['control']
        $csv.'All Tags' | Should -BeExactly 'NEVER_SIGNED_IN; STALE_SIGNIN'
        $cards = @(Get-CadCards $script:cadCards['control'])
        $cards.Count | Should -Be 2
        foreach ($card in $cards) { $card.Lists.Count | Should -Be 1; $card.Bullets.Count | Should -Be 2 }
        $cards[1].Bullets[0] | Should -BeExactly (Get-CadEvidence '2 meetings created')
    }
    It '(control) the check passes on the whole two-card output and fails on the target card''s own list' -Skip:(-not $script:cadHasNode) {
        $sentence = Get-CadEvidence '2 meetings created'
        $cards = @(Get-CadCards $script:cadCards['control'])
        Test-CadOne (Get-CadBullets $script:cadCards['control']) $sentence | Should -BeTrue -Because 'the whole output flattens both cards'
        Test-CadOne $cards[0].Bullets $sentence | Should -BeFalse -Because 'the target card does not hold the sentence'
        Test-CadOne $cards[1].Bullets $sentence | Should -BeTrue
    }
    It '(control) the check can fail: extra text, a sentence split in two, a repeat and an absence are each caught' {
        $sentence = Get-CadEvidence '2 meetings created'
        Test-CadOne @('Before.', $sentence, 'After.') $sentence | Should -BeTrue
        Test-CadOne @("$sentence Also.") $sentence | Should -BeFalse
        Test-CadOne @('The mailbox recorded 2 meetings created during the report period.', 'Confirm that delegates use this calendar before converting the mailbox.') $sentence | Should -BeFalse
        Test-CadOne @($sentence, $sentence) $sentence | Should -BeFalse
        Test-CadOne @('Before.', 'After.') $sentence | Should -BeFalse
    }
}

Describe 'Finding 28 stage 2: the archive and the hold act as they did, beside a calendar' {
    It '(control) <Route>: an active archive alone gives the existing blocked candidate: Tier 2, Review, EUR 0, ConversionBlocked, the card as it was' -ForEach @(@{ Route = 'b030' }, @{ Route = 'b040' }) {
        foreach ($shape in 'zero', 'c2i7') {
            $card = Get-CadCard "$Route-$shape" 'SHARED_MBX_CANDIDATE'
            $card.Count | Should -Be 1
            $card[0].Tier | Should -Be 2
            $card[0].Confidence | Should -BeExactly 'Review'
            Assert-CadMoney $card[0].Savings 0 "$Route $shape"
            $card[0].Metadata['ConversionBlocked'] | Should -BeTrue
            $card[0].Text | Should -Match 'Conversion to an unlicensed shared mailbox is blocked'
        }
        (Get-CadCard "$Route-c2i7" 'SHARED_MBX_CANDIDATE')[0].Text | Should -BeExactly (Get-CadCard "$Route-zero" 'SHARED_MBX_CANDIDATE')[0].Text
        (Get-CadPackages "$Route-c2i7").Keys | Should -Not -Contain 'Convert to shared mailboxes'
    }
    It '(control) <Arm>: a litigation hold alone removes the conversion tag, the offer and the package, beside a calendar and beside a zero' -ForEach @(@{ Arm = '030' }, @{ Arm = '040' }) {
        foreach ($shape in 'zero', 'c2i7') {
            $key = "hold$Arm-$shape"
            (Get-CadTags $key) | Should -Not -Contain 'SHARED_MBX_CANDIDATE' -Because "$Arm $shape"
            (Get-CadPackages $key).Keys | Should -Not -Contain 'Convert to shared mailboxes'
            $all = @($script:cadRun[$key].Recs | ForEach-Object { $_.Text }) -join ' | '
            $all | Should -Not -Match 'candidate for conversion to a shared mailbox'
            $all | Should -Not -Match 'Consider whether conversion to a shared mailbox'
            $all | Should -Not -Match 'before converting the mailbox'
        }
    }
}

# Finding 28 stage 2b (owner decisions 2026-12-17): where the conversion is withheld, the card is not touched. An archive-blocked or oversize mailbox
# keeps its blocked card, a DLP-held or phone-held conversion keeps its held card, and none of them carries the calendar sentence or the request to
# confirm the delegates: there is no conversion to confirm. Every seat below is compared with its own twin: the same mailbox with a measured-zero calendar.
Describe 'Finding 28 stage 2b: the harness reaches the withheld conversion cards it claims to check' {
    It '(control) <Id>: every shape was built, the mailbox is <Size> MB, and the measured-zero twin is the card it is named for (<Kind>)' -ForEach $script:cadWithheld {
        foreach ($shape in 'zero', 'c2i0', 'c0i7', 'c2i7') {
            $script:cadRun.ContainsKey("$Id-$shape") | Should -BeTrue -Because "$Id $shape"
            $script:cadCsv.ContainsKey("$Id-$shape") | Should -BeTrue
            [decimal]$script:cadRun["$Id-$shape"].Seat.Ctx.MailboxSizeMB | Should -Be $Size -Because "the size reached the context ($Id $shape)"
        }
        (Get-LoaCalendarUseReading -Ctx $script:cadRun["$Id-zero"].Seat.Ctx).Used | Should -BeFalse
        foreach ($shape in 'c2i0', 'c0i7', 'c2i7') { (Get-LoaCalendarUseReading -Ctx $script:cadRun["$Id-$shape"].Seat.Ctx).Used | Should -BeTrue -Because "$Id $shape" }
        $twin = @(Get-CadCard "$Id-zero" $Tag)
        $twin.Count | Should -Be 1
        Assert-CadKind $twin[0] $Kind "$Id zero"
    }
    It '(control) the 50 GB gate sits at 51200 MB: 51199 converts, 51200 and above are blocked, beside the same calendar: <Route>' -ForEach @(@{ Route = '030' }, @{ Route = '040' }) {
        $near = (Get-CadCard "n-$Route-c2i7" 'SHARED_MBX_CANDIDATE')[0]
        $at = (Get-CadCard "o50-$Route-c2i7" 'SHARED_MBX_CANDIDATE')[0]
        $above = (Get-CadCard "o51-$Route-c2i7" 'SHARED_MBX_CANDIDATE')[0]
        [bool]$near.Metadata['ConversionBlocked'] | Should -BeFalse
        $near.Tier | Should -Be 1
        $at.Metadata['ConversionBlocked'] | Should -BeTrue
        $above.Metadata['ConversionBlocked'] | Should -BeTrue
        $at.Text | Should -Not -Be $near.Text
    }
}

Describe 'Finding 28 stage 2b: a withheld conversion keeps its financial outcome, its markers and its package beside a calendar' {
    It '(control) <Id>, <Shape> (<Kind>): the same tags, cards, tier, confidence, amounts, SKU claims, markers and package as the measured-zero twin, and no conversion package' -ForEach $script:cadHeldRows {
        $base = Get-CadHeldFacts "$Id-zero" $Tag
        $run = Get-CadHeldFacts "$Id-$Shape" $Tag
        foreach ($name in $base.Keys) { "$($run[$name])" | Should -BeExactly "$($base[$name])" -Because "$Id $Shape : $name" }
        $base.Count | Should -Be 1
        $card = (Get-CadCard "$Id-$Shape" $Tag)[0]
        Assert-CadKind $card $Kind "$Id $Shape"
        Assert-CadMoney ($script:cadRun["$Id-$Shape"].Row.'Estimated Annual Savings (EUR)') ([decimal]$script:cadRun["$Id-zero"].Row.'Estimated Annual Savings (EUR)') "$Id $Shape row"
        (Get-CadPackages "$Id-$Shape").Keys | Should -Not -Contain 'Convert to shared mailboxes' -Because "$Id $Shape : a withheld conversion is in no conversion package"
        (Get-CadPackages "$Id-zero").Keys | Should -Not -Contain 'Convert to shared mailboxes'
    }
    It '(control) <Id>, <Shape> (<Kind>): the card text is byte for byte the twin''s and carries no calendar sentence and no request to confirm the delegates' -ForEach $script:cadHeldRows {
        $twin = (Get-CadCard "$Id-zero" $Tag)[0].Text
        $text = (Get-CadCard "$Id-$Shape" $Tag)[0].Text
        $text | Should -BeExactly $twin -Because "$Id $Shape"
        $twin | Should -Not -Match $script:cadForbidden -Because 'the twin itself carries none'
        $text | Should -Not -Match $script:cadForbidden -Because "$Id $Shape"
        $text | Should -Not -Match 'Confirm that delegates use this calendar before converting the mailbox\.'
        $text | Should -Not -Match 'meetings created|meeting interactions'
    }
    It '(control) <Id>, <Shape> (<Kind>): in the CSV the card''s own segment and All Tags are the twin''s, and no segment of the row asks for the delegates' -ForEach $script:cadHeldRows {
        $twin = Get-CadSegment $script:cadCsv["$Id-zero"] $Tag
        $segment = Get-CadSegment $script:cadCsv["$Id-$Shape"] $Tag
        $segment | Should -Not -BeNullOrEmpty
        $segment.Index | Should -Be $twin.Index
        $segment.Text | Should -BeExactly $twin.Text -Because "$Id $Shape"
        $script:cadCsv["$Id-$Shape"].'All Tags' | Should -BeExactly $script:cadCsv["$Id-zero"].'All Tags'
        $segment.Text | Should -Not -Match $script:cadForbidden
        $script:cadCsv["$Id-$Shape"].'Remediation Ineligible Tags' | Should -BeExactly $script:cadCsv["$Id-zero"].'Remediation Ineligible Tags'
        $script:cadCsv["$Id-$Shape"].'Savings Breakdown' | Should -BeExactly $script:cadCsv["$Id-zero"].'Savings Breakdown'
        $script:cadCsv["$Id-$Shape"].Assessment | Should -Not -Match 'Confirm that delegates use this calendar before converting the mailbox\.' -Because 'no segment of the row asks for the delegates'
    }
    It '(control) <Id>, <Shape> (<Kind>): the rendered dashboard card is the twin''s, with no calendar bullet and no request to confirm the delegates' -Skip:(-not $script:cadHasNode) -ForEach $script:cadHeldRows {
        $twin = Get-CadRendered "$Id-zero" $Tag
        $card = Get-CadRendered "$Id-$Shape" $Tag
        $card.Html | Should -BeExactly $twin.Html -Because "$Id $Shape"
        @($card.Bullets).Count | Should -Be @($twin.Bullets).Count
        $card.Html | Should -Not -Match $script:cadForbidden
        ($card.Bullets -join ' // ') | Should -Not -Match $script:cadForbidden
        @($card.Bullets | Where-Object { $_ -match 'delegates' }).Count | Should -Be 0
    }
}

Describe 'Finding 28 stage 2b: a mailbox one megabyte under the cap is still converted, and still asks for its delegates' {
    It '<Id>, <Shape>: Tier 1, High, EUR 330.96, in the conversion package, with the sentence in the card''s segment and as one dashboard bullet' -ForEach $script:cadNearRows {
        $card = (Get-CadCard "$Id-$Shape" $Tag)[0]
        Assert-CadKind $card 'Near' "$Id $Shape"
        Assert-CadMoney ($script:cadRun["$Id-$Shape"].Row.'Estimated Annual Savings (EUR)') 330.96d "$Id $Shape row"
        (Get-CadPackages "$Id-$Shape").Keys | Should -Contain 'Convert to shared mailboxes'
        $segment = (Get-CadSegment $script:cadCsv["$Id-$Shape"] $Tag).Text
        $segment | Should -Match ([regex]::Escape((Get-CadEvidence $Says)))
        if ($script:cadHasNodeNow) {
            $bullets = (Get-CadRendered "$Id-$Shape" $Tag).Bullets
            Test-CadOne $bullets (Get-CadEvidence $Says) | Should -BeTrue -Because ($bullets -join ' // ')
            @($bullets).Count | Should -BeLessOrEqual 7
        }
    }
}

# Review round 1 (owner, 2026-12-18): the calendar wording is ONE sentence, the Defender-scoped card states its two paths in one bullet (since 2026-12-19 on every such card), and a
# secondary suggestion on a held card gets no calendar sentence. Seven bullets is the maximum of a card.
Describe 'Finding 28 stage 2, review: no conversion card passes seven bullets beside a calendar, whatever else it carries' {
    It '<Id>: the card with a calendar has the sentence as one bullet, at most seven bullets, and the facts and the money of its measured-zero twin' -Skip:(-not $script:cadHasNode) -ForEach $script:cadLong {
        $zero = @((Get-CadRendered "$Id-zero" $Tag).Bullets)
        $with = @((Get-CadRendered "$Id-c2i7" $Tag).Bullets)
        $zero.Count | Should -BeGreaterThan 2 -Because 'the twin has a card'
        Test-CadOne $with (Get-CadEvidence '2 meetings created and 7 meeting interactions') | Should -BeTrue -Because ($with -join ' // ')
        $with.Count | Should -BeLessOrEqual 7 -Because "$Id : $($with -join ' // ')"
        $with.Count | Should -Be ($zero.Count + 1) -Because 'the calendar sentence is the only bullet added'
        $a = Get-CadFacts "$Id-zero" $Tag; $b = Get-CadFacts "$Id-c2i7" $Tag
        foreach ($name in $a.Keys) { $b[$name] | Should -BeExactly $a[$name] -Because "$Id : $name" }
    }
    It '(control) the long seats carry what they are named for (the Dynamics clause on a conversion card, the Teams client caveat on 030, the OneDrive warning): <Id>' -ForEach $script:cadLong {
        foreach ($shape in 'zero', 'c2i7') {
            $text = (Get-CadCard "$Id-$shape" $Tag)[0].Text
            if ($Route -notlike 's*') { ($text -match 'Dynamics 365 license') | Should -Be ($Extra -in 'dyn', 'all') -Because "$Id $shape : Dynamics" }
            if ($Route -like '*030') { ($text -match 'Teams device usage report was not collected') | Should -Be ($Extra -in 'nodev', 'all') -Because "$Id $shape : Teams" }
            ($text -match 'IMPORTANT: the mailbox is preserved by conversion, but this account''s OneDrive has data') | Should -Be ($Extra -in 'od', 'all') -Because "$Id $shape : OneDrive"
            if ($Route -like 's*') { ($text -match 'Note: the mailbox is in MDO policy scope') | Should -Be ($Route -eq 'sm030') -Because "$Id $shape : Defender scope" }
        }
    }
}

# Owner, 2026-12-19: the opener and both paths are ONE sentence on every Defender-scoped conversion card ("Two paths worth considering: Path A:
# ...; Path B: ..."), so one bullet, with and without calendar use. The bullet may pass the 40-word budget (47 words on a priced card): the
# owner allowed that for this one bullet; tests/CardWordingRender.Tests.ps1 holds the ceiling.
Describe 'The Defender-scoped conversion card states its two paths in one bullet' {
    It '<Route>, <Shape>: the opener, Path A and Path B are one sentence of the card text' -ForEach @(
        foreach ($route in 'm030', 'm040') { foreach ($shape in 'zero', 'cblank0', 'bothmiss', 'c2i7') { @{ Route = $route; Shape = $shape } } }
    ) {
        $text = (Get-CadCard "$Route-$Shape" 'SHARED_MBX_CANDIDATE')[0].Text
        $text | Should -Match ([regex]::Escape('Two paths worth considering: Path A: converting to a shared mailbox while keeping a standalone Defender for O365 P1 add-on'))
        $text | Should -Match 'so the MDO policy remains enforceable -- potential net savings \S+/yr; Path B: excluding this mailbox from MDO policy scope and removing the license -- potential savings \S+/yr\.'
        $text | Should -Not -Match 'Two paths worth considering\.'
        $text | Should -Not -Match '\. Path [AB]:'
        if ($Shape -eq 'c2i7') { $text | Should -Match ([regex]::Escape('converting the mailbox. Two paths worth considering: Path A: ')) }
    }
    It '<Route>, <Shape>: the dashboard shows the two paths as exactly one bullet, of 47 words' -Skip:(-not $script:cadHasNode) -ForEach @(
        foreach ($route in 'm030', 'm040') { foreach ($shape in 'zero', 'c2i7') { @{ Route = $route; Shape = $shape } } }
    ) {
        $bullets = @((Get-CadRendered "$Route-$Shape" 'SHARED_MBX_CANDIDATE').Bullets)
        $paths = @($bullets | Where-Object { $_ -match 'Path [AB]:|Two paths worth considering' })
        $paths.Count | Should -Be 1 -Because ($bullets -join ' // ')
        $paths[0] | Should -BeLike 'Two paths worth considering: Path A: converting to a shared mailbox while keeping a standalone Defender for O365 P1 add-on*, Path B: excluding this mailbox from MDO policy scope and removing the license*' -Because 'the dashboard shows the semicolon of the card text as a comma (its cleanBody)'
        @($paths[0] -split '\s+' | Where-Object { $_ }).Count | Should -Be 47 -Because $paths[0]
    }
}

Describe 'Finding 28 stage 2, review: a secondary suggestion on a held card gets no calendar sentence' {
    It '<Id>: the held card beside a calendar asks for no delegates, drops "no other workload activity", and has the bullets, facts and money of its twin' -ForEach @(
        @{ Id = 'dlp'; Reason = 'Verify the remaining Exchange DLP licence before removing the license.' }
        @{ Id = 'phone'; Reason = 'Verify the telephone service of this account first.' }
    ) {
        $zero = (Get-CadCard "held-s030-$Id-zero" 'NEVER_SIGNED_IN')[0]
        $with = (Get-CadCard "held-s030-$Id-c2i7" 'NEVER_SIGNED_IN')[0]
        foreach ($card in $zero, $with) { $card.Text | Should -Match ([regex]::Escape($Reason)) -Because 'the card is held' }
        $with.Text | Should -Not -Match $script:cadForbidden
        $with.Text | Should -Not -Match 'no other workload activity'
        $with.Text | Should -BeExactly $zero.Text.Replace('The receive-only profile (0 sent, 10 received, no other workload activity) matches a mailbox used only to receive mail.', 'The mail profile is receive-only (0 sent, 10 received).')
        $zero.Text | Should -Match 'no other workload activity'
        $a = Get-CadFacts "held-s030-$Id-zero" 'NEVER_SIGNED_IN'; $b = Get-CadFacts "held-s030-$Id-c2i7" 'NEVER_SIGNED_IN'
        foreach ($name in $a.Keys) { $b[$name] | Should -BeExactly $a[$name] -Because "$Id : $name" }
        if ($script:cadHasNodeNow) {
            @((Get-CadRendered "held-s030-$Id-c2i7" 'NEVER_SIGNED_IN').Bullets).Count | Should -Be @((Get-CadRendered "held-s030-$Id-zero" 'NEVER_SIGNED_IN').Bullets).Count
        }
    }
    It '(control) the same mailbox without the hold carries the sentence: s030, <Extra>' -ForEach @(@{ Extra = 'dyn' }, @{ Extra = 'nodev' }) {
        (Get-CadCard "long-s030-$Extra-c2i7" 'NEVER_SIGNED_IN')[0].Text | Should -Match ([regex]::Escape((Get-CadEvidence '2 meetings created and 7 meeting interactions')))
    }
}

Describe 'Finding 28 stage 2, review: the reviewed text of the default mode carries the sentence' {
    It '<Route>: Assessment Details holds the sentence once in the card''s own segment, and the measured-zero twin holds none' -ForEach $script:cadDiscloseRoutes {
        $copy = $script:cadReviewed["$Route-c2i7"]
        $copy.Status | Should -BeExactly 'Reviewed'
        $segments = @($copy.Details -split ' \| ')
        $index = [array]::IndexOf(@(Get-CadTags "$Route-c2i7"), $Tag)
        $index | Should -BeGreaterOrEqual 0
        ([regex]::Matches($segments[$index], [regex]::Escape((Get-CadEvidence '2 meetings created and 7 meeting interactions')))).Count | Should -Be 1
        ([regex]::Matches($copy.Details, 'delegates')).Count | Should -Be 1
        $segments[$index] | Should -BeExactly (Get-CadCard "$Route-c2i7" $Tag)[0].Text -Because 'the dashboard renders this text, so the bullet counts of this file hold for the default mode'
        $script:cadReviewed["$Route-zero"].Status | Should -BeExactly 'Reviewed'
        $script:cadReviewed["$Route-zero"].Details | Should -Not -Match $script:cadForbidden
    }
}

Describe 'Finding 28 stage 2, review: in the onboarding window the card offers no conversion and asks for no delegates' {
    It 'an account of 45 days beside a calendar: the profile says what the mail did, with no conversion offer and no calendar sentence' {
        $zero = @($script:cadRun['band-s030-zero'].Recs | Where-Object { $_.Text -match 'onboarding window' })
        $with = @($script:cadRun['band-s030-c2i7'].Recs | Where-Object { $_.Text -match 'onboarding window' })
        $zero.Count | Should -Be 1; $with.Count | Should -Be 1
        $zero[0].Text | Should -Match 'The receive-only profile \(0 sent, 10 received, no other workload activity\) matches a mailbox used only to receive mail\.'
        $with[0].Text | Should -Match ([regex]::Escape(' The mail profile is receive-only (0 sent, 10 received).'))
        $with[0].Text | Should -Not -Match 'no other workload activity'
        foreach ($card in $zero[0], $with[0]) {
            $card.Text | Should -Not -Match 'Consider whether conversion to a shared mailbox'
            $card.Text | Should -Not -Match 'delegates|The mailbox recorded'
            Assert-CadMoney $card.Savings 0 'the onboarding card'
        }
        $with[0].Tag | Should -BeExactly $zero[0].Tag
        (Get-CadTags 'band-s030-c2i7') -join ',' | Should -BeExactly ((Get-CadTags 'band-s030-zero') -join ',')
    }
}

Describe 'Finding 28 stage 2, review: beside the telephone note of a quiet E5 account (one sentence, one bullet)' {
    It '<Id>: the card has <Zero> bullets without calendar use and <With> with it, the sentence is one of them, and the facts and the money are the twin''s' -Skip:(-not $script:cadHasNode) -ForEach $script:cadQuiet {
        $plain = @((Get-CadRendered "$Id-zero" $Tag).Bullets)
        $beside = @((Get-CadRendered "$Id-c2i7" $Tag).Bullets)
        $plain.Count | Should -Be $Zero -Because ($plain -join ' // ')
        $beside.Count | Should -Be $With -Because ($beside -join ' // ')
        Test-CadOne $beside (Get-CadEvidence '2 meetings created and 7 meeting interactions') | Should -BeTrue
        ($plain -join ' ') | Should -Not -Match $script:cadForbidden
        $a = Get-CadFacts "$Id-zero" $Tag; $b = Get-CadFacts "$Id-c2i7" $Tag
        foreach ($name in $a.Keys) { $b[$name] | Should -BeExactly $a[$name] -Because "$Id : $name" }
    }
    It 'no card of the quiet E5 seats passes seven bullets, and the calendar sentence adds exactly one' -ForEach @(@{ Rows = $script:cadQuiet }) {
        $Rows.Count | Should -Be 12
        @($Rows | Where-Object { $_.With -gt 7 -or $_.Zero -gt 7 }).Count | Should -Be 0
        foreach ($row in $Rows) { $row.With - $row.Zero | Should -Be 1 -Because $row.Id }
    }
    It '(control) <Id>: a booked card carries the telephone note at Review, and the secondary suggestion (EUR 0) does not' -ForEach $script:cadQuiet {
        foreach ($shape in 'zero', 'c2i7') {
            $card = (Get-CadCard "$Id-$shape" $Tag)[0]
            $note = 'No PSTN or Direct Routing calls were recorded during the period checked, so before switching verify that no assigned telephone number or operational phone service depends on Teams.'
            $card.Text.Contains($note) | Should -Be ($Route -notlike 's*') -Because "$Id $shape"
            if ($script:cadHasNodeNow -and $Route -notlike 's*') { Test-CadOne @((Get-CadRendered "$Id-$shape" $Tag).Bullets) $note | Should -BeTrue -Because 'the telephone note is one bullet' }
            $card.Confidence | Should -BeExactly 'Review'
            $card.Text | Should -Not -Match 'Verify the telephone service of this account first' -Because 'the account is quiet, not held'
        }
    }
    It 'the automation-verdict seat beside a calendar stays within seven bullets' -Skip:(-not $script:cadHasNode) {
        @((Get-CadRendered 'auto030-c2i7' 'NEVER_SIGNED_IN').Bullets).Count | Should -BeLessOrEqual 7
    }
}

Describe 'Finding 28, summary: the short Assessment Summary names the calendar where the card does' {
    It '<Route>: the summary holds the sentence once, and without it equals the summary of the measured-zero twin' -ForEach $script:cadDiscloseRoutes {
        $with = $script:cadReviewed["$Route-c2i7"].Summary
        $zero = $script:cadReviewed["$Route-zero"].Summary
        ([regex]::Matches($with, [regex]::Escape($script:cadSummarySays))).Count | Should -Be 1
        $with.Replace(" $($script:cadSummarySays)", '') | Should -BeExactly $zero
        $zero | Should -Not -BeNullOrEmpty
        $zero | Should -Not -Match 'calendar|meeting'
    }
    It '<Route>: the sentence follows the mail sentence' -ForEach @(
        @{ Route = 'p030'; After = 'The mailbox received 150 messages in 90 days.' }, @{ Route = 'm030'; After = 'The mailbox received 150 messages in 90 days.' }
        @{ Route = 'p040'; After = 'The mailbox received 150 messages in 90 days.' }, @{ Route = 'm040'; After = 'The mailbox received 150 messages in 90 days.' }
        @{ Route = 's030'; After = 'The audit recorded 10 messages received in 90 days. No sends or reads were recorded.' }
    ) {
        $script:cadReviewed["$Route-c2i7"].Summary | Should -Match ([regex]::Escape("$After $($script:cadSummarySays) The mailbox contains 200 MB."))
    }
    It 'a count the report did not give has no label and no zero: <Shape>' -ForEach @(
        @{ Shape = 'c2blank'; Says = 'The calendar recorded 2 meetings created in 90 days.' }
        @{ Shape = 'miss7';   Says = 'The calendar recorded 7 meeting interactions in 90 days.' }
    ) {
        $summary = $script:cadReviewed["p030-$Shape"].Summary
        ([regex]::Matches($summary, 'The calendar recorded [^.]+\.')).Value | Should -BeExactly $Says
    }
    It '(control) a card that does not name the calendar gets no sentence: <Route>' -ForEach @(
        @{ Route = 'b030' }, @{ Route = 'b040' }, @{ Route = 'held-s030-dlp' }, @{ Route = 'held-s030-phone' }
    ) {
        $script:cadReviewed["$Route-c2i7"].Status | Should -BeExactly 'Reviewed'
        $script:cadReviewed["$Route-c2i7"].Summary | Should -Not -BeNullOrEmpty
        $script:cadReviewed["$Route-c2i7"].Summary | Should -BeExactly $script:cadReviewed["$Route-zero"].Summary
        $script:cadReviewed["$Route-c2i7"].Summary | Should -Not -Match 'The calendar recorded'
    }
    It 'every other card that names the counts: <Tag>' -ForEach @(
        @{ Tag = 'DORMANT';            Next = ' Reassignment depends on ' }
        @{ Tag = 'STALE_SIGNIN';       Next = ' (Outlook mobile activity|Mobile app activity|The sign-in date alone) ' }
        @{ Tag = 'STORAGE_WARNING';    Next = ' The mailbox contains 200 MB\.' }
        @{ Tag = 'NEVER_SIGNED_IN';    Next = ' The mailbox contains 200 MB\.' }
        @{ Tag = 'DORMANT_ADMIN';      Next = '$' }
        @{ Tag = 'AUTOMATION_ACCOUNT'; Next = '$' }
    ) {
        (Get-CadFinding -Tag $Tag -Text $script:cadNamed).Summary | Should -Match ([regex]::Escape($script:cadSummarySays) + $Next)
        $named = (Get-CadFinding -Tag $Tag -Text $script:cadNamed).Summary
        ([regex]::Matches($named, [regex]::Escape($script:cadSummarySays))).Count | Should -Be 1
        $plain = (Get-CadFinding -Tag $Tag -Text $script:cadUnnamed).Summary
        $plain | Should -Not -Match 'The calendar recorded'
        $named.Replace(" $($script:cadSummarySays)", '') | Should -BeExactly $plain
    }
    It 'a forwarding mailbox whose conversion is held closes its summary with the sentence' {
        $held = @{ RemediationIneligible = $true }
        $named = (Get-CadFinding -Tag 'FORWARDING_MAILBOX' -Text $script:cadNamed -Metadata $held).Summary
        $named | Should -Match ([regex]::Escape($script:cadSummarySays) + '$')
        ([regex]::Matches($named, 'The calendar recorded')).Count | Should -Be 1
        (Get-CadFinding -Tag 'FORWARDING_MAILBOX' -Text $script:cadUnnamed -Metadata $held).Summary | Should -BeExactly $named.Replace(" $($script:cadSummarySays)", '')
    }
    It '(control) a quiet calendar gives no sentence, whatever the card text says: <Tag>' -ForEach @(@{ Tag = 'DORMANT' }, @{ Tag = 'SHARED_MBX_CANDIDATE' }, @{ Tag = 'FORWARDING_MAILBOX' }) {
        (Get-CadFinding -Tag $Tag -Text $script:cadNamed -Shape 'zero').Summary | Should -Not -Match 'calendar'
        (Get-CadFinding -Tag $Tag -Text $script:cadNamed -Shape 'zero').Summary | Should -Not -BeNullOrEmpty
        # Two measured zeros are no use: a text that happens to hold them gets no sentence either.
        (Get-CadFinding -Tag $Tag -Text 'It shows 0 meetings created and 0 meeting interactions. Review the account.' -Shape 'zero').Summary | Should -Not -Match 'calendar'
    }
    It '(control) a deferred change prints its own line and no calendar sentence' {
        $deferred = Get-CadFinding -Tag 'DORMANT' -Text $script:cadNamed -Metadata @{ ExchangeDlpBlockedSkus = @('EXCHANGEENTERPRISE') }
        $deferred.Summary | Should -Match '^Defer '
        $deferred.Summary | Should -Not -Match 'The calendar recorded'
    }
    It 'the sentence counts the days of the report period' {
        (Get-CadFinding -Tag 'DORMANT' -Text $script:cadNamed -Period 'D30').Summary | Should -Match ([regex]::Escape('The calendar recorded 2 meetings created and 7 meeting interactions in 30 days.'))
    }
}

Describe 'Finding 28, summary: an account with several cards that name the counts says it once' {
    BeforeAll {
        $script:cadPair = {
            param([string[]]$Tags, [string[]]$Texts, [string]$Shape = 'c2i7')
            $run = $script:cadRun["p030-$Shape"]
            $recs = @(for ($i = 0; $i -lt $Tags.Count; $i++) {
                $rec = [Recommendation]::new()
                $rec.Tag = $Tags[$i]; $rec.Category = $Tags[$i]; $rec.Text = $Texts[$i]; $rec.Tier = 2; $rec.Confidence = 'Review'
                $rec
            })
            $row = $run.Row | Select-Object *
            $row.'All Tags' = $Tags -join '; '
            $row.Assessment = $Texts -join ' | '
            $row.'Estimated Annual Savings (EUR)' = 0
            New-LoaAssessmentPresentation -Evidence @{} -Context $run.Seat.Ctx -Recommendations $recs -Row $row -ReportPeriod 'D90'
        }
    }
    It '<First> beside <Second>: one sentence, on the first summary line' -ForEach @(
        @{ First = 'STALE_SIGNIN';    Second = 'STORAGE_WARNING' }
        @{ First = 'NEVER_SIGNED_IN'; Second = 'STORAGE_WARNING' }
        @{ First = 'DORMANT';         Second = 'AUTOMATION_ACCOUNT' }
    ) {
        $copy = & $script:cadPair @($First, $Second) @($script:cadNamed, $script:cadNamed)
        $copy.Status | Should -BeExactly 'Reviewed'
        ([regex]::Matches($copy.Summary, 'The calendar recorded')).Count | Should -Be 1
        $copy.Summary | Should -Not -Match '  '
        # Both lines are still there: the second card keeps the rest of its own summary.
        $alone = (& $script:cadPair @($Second) @($script:cadUnnamed)).Summary
        $alone | Should -Not -BeNullOrEmpty
        $copy.Summary | Should -Match ([regex]::Escape(($alone -split '(?<=\.) ')[0]))
    }
    It '(control) one of the two cards names the counts: the sentence is there once, whichever card it is' -ForEach @(
        @{ Texts = @('named', 'plain') }, @{ Texts = @('plain', 'named') }
    ) {
        $map = @{ named = $script:cadNamed; plain = $script:cadUnnamed }
        $copy = & $script:cadPair @('STALE_SIGNIN', 'STORAGE_WARNING') @($map[$Texts[0]], $map[$Texts[1]])
        ([regex]::Matches($copy.Summary, [regex]::Escape($script:cadSummarySays))).Count | Should -Be 1
    }
    It '(control) neither card names the counts: no sentence' {
        (& $script:cadPair @('STALE_SIGNIN', 'STORAGE_WARNING') @($script:cadUnnamed, $script:cadUnnamed)).Summary | Should -Not -Match 'The calendar recorded'
    }
}
