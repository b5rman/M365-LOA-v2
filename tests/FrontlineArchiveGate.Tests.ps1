using module ..\modules\Classes.psm1

# Audit finding 11: a move from Office 365 E1 or Business Basic to a Frontline plan is not booked over an archive. 081 read the Graph archive
# flag, the Exchange archive status and the hold marker; 080 and 205 also read a measured archive size (0 MB included), a cross-premises
# archive, an auto-expanding archive, and a size the run could not read.
#
# HOW THE SEATS ARE BUILT. The raw lookups go through the real Build-UserContext, the scenario set in order (all of it, or one card where the
# test says so), the real row, a CSV round trip and the real remediation plan. Synthetic contoso seats.
#
# A test marked (control) passes on master f15148d: it is there so that the change cannot satisfy the others by removing what must stay.

BeforeDiscovery {
    $script:fagProvisioned = @(
        @{ Name = 'a measured 3,072 MB';                   Evidence = @{ SizeMB = [decimal]3072 };      Says = 'an archive mailbox, measured at 3072 MB,' }
        @{ Name = 'a measured 0 MB';                       Evidence = @{ SizeMB = [decimal]0 };         Says = 'an archive mailbox, measured at 0 MB,' }
        @{ Name = 'a measured size that rounds to nothing'; Evidence = @{ SizeMB = 0.004d };    Says = 'an archive mailbox, measured at less than 0.01 MB,' }
        @{ Name = 'a cross-premises archive alone';        Evidence = @{ CrossPremises = $true };       Says = 'a cloud archive,' }
        @{ Name = 'an auto-expanding archive alone';       Evidence = @{ AutoExpanding = $true };       Says = 'an auto-expanding archive,' }
    )
    $script:fagKnown = @(
        @{ Name = 'the Graph archive flag';      Evidence = @{ Graph = 'True' } }
        @{ Name = 'the Exchange archive status'; Evidence = @{ Status = 'Active' } }
    )
    # What leaves the archive open while Exchange Online data for the account WAS read.
    $script:fagOpen = @(
        @{ Name = 'the recipient sweep failed';                  Evidence = @{ RecipientSweep = $false } }
        @{ Name = 'the recipient sweep has no archive status';   Evidence = @{ RecipientStatus = '' } }
        @{ Name = 'the recipient sweep shows an unread archive'; Evidence = @{ RecipientStatus = 'Active' } }
        @{ Name = 'the mailbox sweep has no archive status';     Evidence = @{ Status = '' } }
        @{ Name = 'the Graph report has no archive column';      Evidence = @{ Graph = $null } }
    )
    $script:fagSources = @(
        @{ Source = 'Office 365 E1';  Skus = @('STANDARDPACK');             Target = 'DESKLESSPACK' }
        @{ Source = 'Business Basic'; Skus = @('O365_BUSINESS_ESSENTIALS'); Target = 'DESKLESSPACK' }
    )
    $script:fagSourceProvisioned = @(foreach ($source in $script:fagSources) { foreach ($case in $script:fagProvisioned) { $source + $case } })
}

BeforeAll {
    foreach ($module in 'Helpers', 'GraphCollection', 'ScenarioEngine', 'UserContext', 'OutputWriter', 'TagDisplay', 'RemediationEngine', 'TargetLicense', 'AssessmentText') {
        Import-Module "$PSScriptRoot\..\modules\$module.psm1" -Force -DisableNameChecking
    }
    $script:fagRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:fagOldCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
    [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
    $script:fagNow = [datetime]::new(2026, 12, 16, 0, 0, 0, [System.DateTimeKind]::Utc)
    $script:fagUpn = 'seat@contoso.com'
    $script:fagSku = Initialize-SkuData -ScriptRoot $script:fagRoot -WarningAction SilentlyContinue 6>$null
    $script:fagActions = Import-RemediationActions -Path (Join-Path $script:fagRoot 'remediation\RemediationActions.json')
    $script:fagScenarios = @(Import-Scenarios -Path (Join-Path $script:fagRoot 'scenarios'))
    if ($script:fagScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:fagScenarios.Count)" }

    # One active account that works on the web: no desktop Office, a 10 MB mailbox, mail sent and read, and every source saying there is no archive.
    #   -Evidence  what one source says instead: Graph, Status, RecipientStatus, SizeMB, CrossPremises, AutoExpanding, RecipientSweep
    #   -Set       context fields set after the build
    #   -NoMail    no mail, OneDrive or SharePoint use and a 1 MB mailbox: the account the F1 route takes
    function script:New-FagSeat {
        param([string[]]$Skus = @('STANDARDPACK'), [hashtable]$Evidence = @{}, [string[]]$Without = @(), [hashtable]$Set = @{}, [hashtable]$TenantSet = @{},
              [int]$SharePointFiles = 0, [string]$Type = 'UserMailbox', [switch]$NoMail, [switch]$NoMailboxRow)
        $upn = $script:fagUpn
        $says = @{ Graph = 'False'; Status = 'None'; RecipientStatus = 'None'; SizeMB = $null; CrossPremises = $false; AutoExpanding = $false; RecipientSweep = $true }
        foreach ($key in $Evidence.Keys) { if (-not $says.ContainsKey($key)) { throw "unknown evidence $key" }; $says[$key] = $Evidence[$key] }
        $thresholds = @{ ExchangeLow = 50; ExchangeHigh = 500; TeamsLow = 20; TeamsHigh = 200; OneDriveLow = 10; OneDriveHigh = 100; SharePointLow = 10; SharePointHigh = 100; InactiveSignInDays = 90 }
        $signIn = $script:fagNow.AddDays(-1).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $cloud = $Type -eq 'UserMailbox'
        $inventory = @{
            LkpUserObj = @{ $upn = [pscustomobject]@{ DisplayName = 'Seat'; Department = 'Sales'; UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = '2020-01-15T00:00:00Z' } }
            UserLicenseMap = @{ $upn = $Skus -join '; ' }; UserDisabledPlansMap = @{ $upn = @() }; UserLicenseOffTokensMap = @{}
            LkpSignIn = @{ $upn = @{ lastSignInDateTime = $signIn; lastNonInteractiveSignInDateTime = $signIn } }; SignInDataLoaded = $true; MailboxSweepLoaded = $true
            LkpMailboxType = $(if ($cloud) { @{ $upn = 'UserMailbox' } } else { @{ 'other@contoso.com' = 'UserMailbox' } })
            LkpRecipientType = @{ $upn = $Type }; RecipientSweepLoaded = $says.RecipientSweep
            LkpLitigationHold = @{}; LkpArchiveStatus = $(if ($cloud -and $says.Status) { @{ $upn = $says.Status } } else { @{} })
            LkpRecipientArchiveStatus = $(if ($says.RecipientStatus) { @{ $upn = $says.RecipientStatus } } else { @{} })
            LkpAutoExpandingArchive = $(if ($says.AutoExpanding) { @{ $upn = $true } } else { @{} })
            LkpArchiveSizeMB = $(if ($null -ne $says.SizeMB) { @{ $upn = $says.SizeMB } } else { @{} })
            LkpCrossPremisesArchive = $(if ($says.CrossPremises) { @{ $upn = $true } } else { @{} })
            LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}; LkpSmtpToUpn = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        $mail = if ($NoMail) { 0 } else { 80 }
        $mailbox = [ordered]@{ 'Storage Used (Byte)' = [int64]$(if ($NoMail) { 1MB } else { 10MB }); 'Item Count' = 10 }
        if ($null -ne $says.Graph) { $mailbox['Has Archive'] = $says.Graph }
        $lookups = @{
            ActiveUser = @{ $upn = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' } }
            Email = @{ $upn = [pscustomobject]@{ 'Send Count' = $mail; 'Receive Count' = $mail; 'Read Count' = $mail; 'Meeting Created Count' = 0; 'Meeting Interacted Count' = 0 } }
            Mailbox = $(if ($NoMailboxRow) { @{} } else { @{ $upn = [pscustomobject]$mailbox } })
            M365App = @{ $upn = [pscustomobject]@{ 'User Principal Name' = $upn } }
            Teams = @{ $upn = [pscustomobject]@{ 'Team Chat Message Count' = 0; 'Private Chat Message Count' = 20; 'Call Count' = 0; 'Meeting Count' = 0; 'Meetings Organized Count' = 0 } }
            OneDrive = @{ $upn = [pscustomobject]@{ 'Viewed Or Edited File Count' = 0; 'Synced File Count' = 0; 'Shared Internally File Count' = 0; 'Shared Externally File Count' = 0 } }
            SharePoint = @{ $upn = [pscustomobject]@{ 'Viewed Or Edited File Count' = $SharePointFiles; 'Shared Internally File Count' = 0; 'Shared Externally File Count' = 0; 'Visited Page Count' = 0 } }
            EmailApp = @{ $upn = [pscustomobject]@{ 'Outlook For Web' = '2026-12-10'; 'Outlook For Windows' = ''; 'Outlook For Mac' = ''; 'Outlook For Mobile' = ''; 'Other For Mobile' = ''; 'POP3 App' = ''; 'IMAP4 App' = ''; 'SMTP App' = '' } }
            ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{}
        }
        $tenant = @{
            AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:fagSku; ReportPeriod = 'D90'; InactiveSignInDays = 90; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; UserLicenseOffTokensMap = $inventory.UserLicenseOffTokensMap; Lookups = $lookups
            ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true; TenantFamily = 'Enterprise'; ManagedDevicesLoaded = $true
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData' | Where-Object { $_ -notin $Without })
        }
        foreach ($key in $TenantSet.Keys) { $tenant[$key] = $TenantSet[$key] }
        $context = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -SkuData $script:fagSku -Thresholds $thresholds -Now $script:fagNow `
            -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
        if ($null -eq $context) { throw 'Build-UserContext returned no context' }
        $context.CaPolicies = ''; $context.RiskPolicies = ''; $context.MdoPolicyCoverage = ''; $context.MdoCoverageNonBuiltIn = $false
        $facts = @{ UsesWeb = $true; WebApps = [string[]]@('Word'); TeamsUsesWeb = $true; ODStorageMB = 0; ODUsedBytes = 0 }
        foreach ($name in $Set.Keys) { $facts[$name] = $Set[$name] }
        foreach ($name in $facts.Keys) { $context.$name = $facts[$name] }
        return @{ Ctx = $context; Tenant = $tenant; Inventory = $inventory }
    }
    # The scenario set (all of it, or the cards named) in order, then the real row. A scenario that threw would read as "no card".
    function script:Invoke-FagSet {
        param($Seat, [string[]]$Only)
        Reset-ScenarioErrorTotal
        $set = @(if ($Only) { $script:fagScenarios | Where-Object { $_.Tag -in $Only } } else { $script:fagScenarios })
        if ($Only -and $set.Count -ne $Only.Count) { throw "expected $($Only.Count) scenario(s), found $($set.Count)" }
        $recs = @(Invoke-Scenarios -Scenarios $set -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        return @{ Recs = $recs; Row = $row; Csv = @($row | ConvertTo-Csv | ConvertFrom-Csv)[0] }
    }
    function script:Get-FagCard {
        param($Run, [string]$Tag = 'FRONTLINE_DOWNGRADE')
        $cards = @($Run.Recs | Where-Object { $_.Tag -eq $Tag })
        if ($cards.Count -gt 1) { throw "expected at most one $Tag card, found $($cards.Count)" }
        if ($cards.Count -eq 1) { return $cards[0] }
        return $null
    }
    # The packages that hold the seat, from the exported CSV text.
    function script:Get-FagPackages {
        param($Run)
        $plan = Build-RemediationPlan -UserRows @($Run.Csv) -ActionData $script:fagActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:fagSku
        foreach ($phase in @($plan.Phases)) { foreach ($package in @($phase.Packages)) { if (@($package.Users | Where-Object { $_.UPN -eq $script:fagUpn }).Count -gt 0) { $package.Action } } }
    }
    function script:Get-FagDelta { param([string]$From, [string]$To) return [math]::Round(((Get-SkuMonthlyPrice $From) - (Get-SkuMonthlyPrice $To)) * 12, 2) }
    function script:Get-FagMoney { param($Run) return [decimal]$Run.Row.'Estimated Annual Savings (EUR)' }
    # Blocked by an archive: Tier 2, Review, EUR 0, marked, and no amount or target quoted.
    function script:Assert-FagBlocked {
        param($Card, [string]$Sku = 'STANDARDPACK')
        $Card | Should -Not -BeNullOrEmpty
        $Card.Savings | Should -Be 0
        $Card.Tier | Should -Be 2
        $Card.Confidence | Should -BeExactly 'Review'
        $Card.Metadata['RemediationIneligible'] | Should -BeTrue
        @($Card.Metadata['ArchiveBlockedSkus']) | Should -Be @($Sku)
        $Card.Metadata.ContainsKey('PlanTargetSku') | Should -BeFalse
        $Card.Text | Should -Not -Match '[Ss]avings|freeing|would free|would reduce|/yr'
        $Card.Text | Should -Match 'Frontline plans provide only a 2 GB kiosk mailbox with no archive or hold rights\. A Frontline downgrade is not a safe target here'
    }
    # Archive state open, Exchange Online read: nothing booked, the gap named, not for remediation.
    function script:Assert-FagOpen {
        param($Card)
        $Card | Should -Not -BeNullOrEmpty
        $Card.Savings | Should -Be 0
        $Card.Tier | Should -Be 2
        $Card.Confidence | Should -BeExactly 'Review'
        $Card.Metadata['RemediationIneligible'] | Should -BeTrue
        $Card.Text | Should -Match 'Archive status could not be verified this run -- confirm no active archive applies before considering a downgrade\.'
        $Card.Text | Should -Not -Match 'Potential annual savings'
        $Card.Text | Should -Not -Match 'Exchange Online mailbox data is not available' -Because 'the mailbox data was read; only the archive state is open'
    }
}

AfterAll {
    if ($script:fagOldCulture) { [System.Threading.Thread]::CurrentThread.CurrentCulture = $script:fagOldCulture }
}

Describe 'Finding 11 predicate: what the run knows about an archive' {
    It 'reads <Name> as a provisioned archive' -ForEach ($script:fagProvisioned + $script:fagKnown) {
        $state = Get-LoaArchiveProvisioning -Ctx (New-FagSeat -Evidence $Evidence).Ctx
        $state.Provisioned | Should -BeTrue
    }
    It 'leaves the archive open where <Name>' -ForEach $script:fagOpen {
        $state = Get-LoaArchiveProvisioning -Ctx (New-FagSeat -Evidence $Evidence).Ctx
        $state.Provisioned | Should -BeFalse
        $state.Unresolved | Should -BeTrue
    }
    It 'reads a malformed or negative size as open, never as absence' {
        foreach ($bad in 'bad', [decimal]-1) {
            $state = Get-LoaArchiveProvisioning -Ctx ([pscustomobject]@{ ArchiveSizeMB = $bad; MissingDataSources = @() })
            $state.Provisioned | Should -BeFalse
            $state.Unresolved | Should -BeTrue
        }
    }
    It 'reads agreement on no archive as resolved and absent' {
        $seat = New-FagSeat
        $seat.Ctx.MissingDataSources | Should -Not -Contain 'ArchiveSize'
        $state = Get-LoaArchiveProvisioning -Ctx $seat.Ctx
        $state.Provisioned | Should -BeFalse
        $state.Unresolved | Should -BeFalse
    }
}

Describe 'Finding 11: 081 does not offer a Frontline plan over an archive' {
    It 'books <Source> to Office 365 F3 where every source says there is no archive (control)' -ForEach $script:fagSources {
        $run = Invoke-FagSet (New-FagSeat -Skus $Skus) -Only 'FRONTLINE_DOWNGRADE'
        $card = Get-FagCard $run
        $card.Savings | Should -Be (Get-FagDelta $Skus[0] $Target)
        $card.Savings | Should -BeGreaterThan 0
        $card.Confidence | Should -BeExactly 'Medium'
        $card.Metadata['PlanTargetSku'] | Should -BeExactly $Target
        $card.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        Get-FagMoney $run | Should -Be $card.Savings
        @(Get-FagPackages $run) | Should -Be @($script:fagActions.actions.FRONTLINE_DOWNGRADE.Action)
    }
    It 'shows <Source> with <Name> as a EUR 0 review, in no package' -ForEach $script:fagSourceProvisioned {
        $run = Invoke-FagSet (New-FagSeat -Skus $Skus -Evidence $Evidence) -Only 'FRONTLINE_DOWNGRADE'
        $card = Get-FagCard $run
        Assert-FagBlocked $card $Skus[0]
        $card.Text | Should -BeLike "*but this account has $Says and Frontline plans*"
        Get-FagMoney $run | Should -Be 0
        $run.Csv.'Remediation Ineligible Tags' | Should -BeExactly 'FRONTLINE_DOWNGRADE'
        @(Get-FagPackages $run).Count | Should -Be 0
    }
    It 'keeps the sentence for <Name> and takes the seat out of the package' -ForEach $script:fagKnown {
        $run = Invoke-FagSet (New-FagSeat -Evidence $Evidence) -Only 'FRONTLINE_DOWNGRADE'
        Assert-FagBlocked (Get-FagCard $run)
        (Get-FagCard $run).Text | Should -BeLike '*-- but this account has an active archive mailbox, and Frontline plans*'
        @(Get-FagPackages $run).Count | Should -Be 0
    }
    It 'does not claim web and mobile use only where app use was not measured (<Name>)' -ForEach ($script:fagProvisioned + $script:fagKnown) {
        $card = Get-FagCard (Invoke-FagSet (New-FagSeat -Evidence $Evidence -Without 'M365AppUsageData') -Only 'FRONTLINE_DOWNGRADE')
        Assert-FagBlocked $card
        $card.Text | Should -Match 'shows web/mobile use, which may suit a Frontline \(F3/F1\) plan \(desktop app use was not measured this run\) -- but this account has'
        $card.Text | Should -Not -Match 'apps only'
    }
    It 'stays silent on a measured archive where the seat would not suit a Frontline plan anyway' {
        $archive = @{ SizeMB = [decimal]3072 }
        foreach ($set in @{ MailboxSizeMB = 30000 }, @{ ODStorageMB = 5000 }) {
            Get-FagCard (Invoke-FagSet (New-FagSeat -Evidence $archive -Set $set) -Only 'FRONTLINE_DOWNGRADE') | Should -BeNullOrEmpty
        }
        $noTeams = 'Office_365_E1_(no_Teams)'
        Get-FagDelta $noTeams 'Office_365_F3_EEA_(no_Teams)' | Should -BeLessOrEqual 0 -Because 'the F3 edition must cost more for this case to mean anything'
        Get-FagCard (Invoke-FagSet (New-FagSeat -Skus $noTeams -Evidence $archive) -Only 'FRONTLINE_DOWNGRADE') | Should -BeNullOrEmpty
        Assert-FagBlocked (Get-FagCard (Invoke-FagSet (New-FagSeat -Skus $noTeams -NoMail -Evidence $archive) -Only 'FRONTLINE_DOWNGRADE')) $noTeams
    }
    It 'puts the archive before the SharePoint review and the IMAP hold' {
        $seat = New-FagSeat -Evidence @{ SizeMB = [decimal]0 } -SharePointFiles 8
        $seat.Ctx.EmailApp.'IMAP4 App' = '2026-12-10'
        Assert-FagBlocked (Get-FagCard (Invoke-FagSet $seat -Only 'FRONTLINE_DOWNGRADE'))
    }
    It 'blocks the F1 target the same way on a measured 0 MB' {
        $clean = Get-FagCard (Invoke-FagSet (New-FagSeat -NoMail) -Only 'FRONTLINE_DOWNGRADE')
        $clean.Metadata['PlanTargetSku'] | Should -BeExactly 'M365_F1' -Because 'the seat must be one the F1 route takes'
        Assert-FagBlocked (Get-FagCard (Invoke-FagSet (New-FagSeat -NoMail -Evidence @{ SizeMB = [decimal]0 }) -Only 'FRONTLINE_DOWNGRADE'))
    }
    It 'leaves a hold its own words, beside a measured archive too (control)' {
        $hold = @{ IsLitigationHold = $true; HoldEvidenceState = 'Affirmative'; HoldEvidenceKinds = [string[]]@('LitigationHold') }
        $alone = Get-FagCard (Invoke-FagSet (New-FagSeat -Set $hold) -Only 'FRONTLINE_DOWNGRADE')
        $both = Get-FagCard (Invoke-FagSet (New-FagSeat -Set $hold -Evidence @{ SizeMB = [decimal]0 }) -Only 'FRONTLINE_DOWNGRADE')
        $alone.Text | Should -Match 'this account has a litigation hold, and Frontline plans'
        $both.Text | Should -BeExactly $alone.Text
        foreach ($card in $alone, $both) { $card.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse }
    }
    It 'names the archive in the reviewed text' {
        $seat = New-FagSeat -Evidence @{ SizeMB = [decimal]0 }
        $run = Invoke-FagSet $seat -Only 'FRONTLINE_DOWNGRADE'
        $finding = & (Get-Module AssessmentText) { param($c, $r, $row) Get-LoaFindingText -Context $c -Recommendation $r -Ordinal 1 -Row $row -ReportPeriod 'D90' -Evidence @{} } $seat.Ctx (Get-FagCard $run) $run.Row
        $finding.Summary | Should -BeExactly 'Defer the Frontline option. The mailbox has an archive, which a Frontline plan does not include.'
    }
}

Describe 'Finding 11: an archive state the run could not read books nothing' {
    It 'withholds the saving where <Name>' -ForEach $script:fagOpen {
        $seat = New-FagSeat -Evidence $Evidence
        Test-ExoDataVerified -Tenant $seat.Tenant -Ctx $seat.Ctx | Should -BeTrue -Because 'the existing Exchange gate must not be what holds this seat'
        $run = Invoke-FagSet $seat -Only 'FRONTLINE_DOWNGRADE'
        Assert-FagOpen (Get-FagCard $run)
        Get-FagMoney $run | Should -Be 0
        @(Get-FagPackages $run).Count | Should -Be 0
    }
    It 'withholds it for a negative size' {
        # The context builder keeps such a reading out today; the card must not rely on that.
        $run = Invoke-FagSet (New-FagSeat -Set @{ ArchiveSizeMB = [decimal]-1 }) -Only 'FRONTLINE_DOWNGRADE'
        Assert-FagOpen (Get-FagCard $run)
    }
    It 'says so on the F1 target, and beside <Name>' -ForEach @(
        @{ Name = 'a missing apps report';   Seat = @{ Without = @('M365AppUsageData') }; Also = 'the Microsoft 365 Apps usage report was not collected' }
        @{ Name = 'SharePoint activity';     Seat = @{ SharePointFiles = 8 };             Also = 'Kiosk-tier SharePoint and OneDrive' }
        @{ Name = 'a missing mailbox row';   Seat = @{ NoMailboxRow = $true };            Also = 'The mailbox size could not be measured this run' }
        @{ Name = 'an idle mailbox (F1)';    Seat = @{ NoMail = $true };                  Also = 'calendar-only Exchange access' }
    ) {
        $splat = $Seat
        $run = Invoke-FagSet (New-FagSeat -Evidence @{ RecipientStatus = '' } @splat) -Only 'FRONTLINE_DOWNGRADE'
        $card = Get-FagCard $run
        Assert-FagOpen $card
        $card.Text | Should -Match ([regex]::Escape($Also))
        if ($Without = $Seat['Without']) { $card.Text | Should -Match 'If desktop apps are confirmed unused and no active archive applies, the change would free' -Because "$Without is the hedge that lists its conditions" }
        @(Get-FagPackages $run).Count | Should -Be 0
    }
    It 'keeps the wording of an account Exchange Online returned no data for (control)' {
        $run = Invoke-FagSet (New-FagSeat -Evidence @{ RecipientStatus = '' } -TenantSet @{ ExoConnected = $false; ExoDataPopulated = $false }) -Only 'FRONTLINE_DOWNGRADE'
        $card = Get-FagCard $run
        $card.Savings | Should -Be 0
        $card.Text | Should -Match 'Hold and archive state could not be verified this run \(Exchange Online mailbox data is not available for this account\)'
        $card.Text | Should -Not -Match 'Archive status could not be verified'
        $card.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }
    It 'still books an account that has no Exchange Online mailbox, and not one with a cloud archive' {
        $seat = New-FagSeat -Type 'MailUser' -NoMailboxRow -NoMail
        Test-HoldQuestionAnswered -Ctx $seat.Ctx | Should -BeTrue
        $seat.Ctx.MissingDataSources | Should -Contain 'ArchiveSize' -Because 'that is the real shape of such an account'
        $card = Get-FagCard (Invoke-FagSet $seat -Only 'FRONTLINE_DOWNGRADE')
        $card.Savings | Should -Be (Get-FagDelta 'STANDARDPACK' 'DESKLESSPACK')
        Assert-FagOpen (Get-FagCard (Invoke-FagSet (New-FagSeat -Type 'MailUser' -NoMailboxRow -NoMail -Set @{ ArchiveSizeMB = [decimal]-1 }) -Only 'FRONTLINE_DOWNGRADE'))
        Assert-FagBlocked (Get-FagCard (Invoke-FagSet (New-FagSeat -Type 'MailUser' -NoMailboxRow -NoMail -Evidence @{ CrossPremises = $true }) -Only 'FRONTLINE_DOWNGRADE'))
    }
}

Describe 'Finding 11: the other cards beside 081' {
    It 'leaves the Business Basic saving of 190 to a seat 081 blocks, with its own target and package' {
        $eligible = @{ E1ToBasicEligible = $true; TenantFamily = 'Business'; CombinedArbitrageSeats = 10 }
        $clean = Invoke-FagSet (New-FagSeat -TenantSet $eligible)
        (Get-FagCard $clean).Savings | Should -Be (Get-FagDelta 'STANDARDPACK' 'DESKLESSPACK')
        Get-FagCard $clean 'E1_TO_BASIC' | Should -BeNullOrEmpty -Because 'one seat, one move'

        $run = Invoke-FagSet (New-FagSeat -TenantSet $eligible -Evidence @{ SizeMB = [decimal]3072 })
        Assert-FagBlocked (Get-FagCard $run)
        $basic = Get-FagCard $run 'E1_TO_BASIC'
        $basic.Savings | Should -Be (Get-FagDelta 'STANDARDPACK' 'O365_BUSINESS_ESSENTIALS')
        Get-FagMoney $run | Should -Be $basic.Savings
        $run.Csv.'Savings Breakdown' | Should -Not -Match 'Frontline'
        @(Get-FagPackages $run) | Should -Be @($script:fagActions.actions.E1_TO_BASIC.Action)

        # The target view keeps that booked move and adds nothing of the withheld one, as it does for an archive the status fields show.
        $model = Build-TargetLicenseModel -UserRow $run.Csv -SkuData $script:fagSku
        $known = Build-TargetLicenseModel -UserRow (Invoke-FagSet (New-FagSeat -TenantSet $eligible -Evidence @{ Status = 'Active' })).Csv -SkuData $script:fagSku
        $model.TargetBaseSku | Should -BeExactly $known.TargetBaseSku
        $model.TargetBaseSku | Should -Not -BeIn @('DESKLESSPACK', 'M365_F1')
        @($model.Slices | Where-Object { $_ -and $_.Bucket -eq 'Additional' }).Count | Should -Be 0
    }
    It 'does not let the target view of the plan offer <Source> with <Name> the same move' -ForEach $script:fagSourceProvisioned {
        $clean = Build-TargetLicenseModel -UserRow (Invoke-FagSet (New-FagSeat -Skus $Skus)).Csv -SkuData $script:fagSku
        $clean.TargetBaseSku | Should -BeExactly $Target -Because 'control: without the archive the view offers the move'
        $model = Build-TargetLicenseModel -UserRow (Invoke-FagSet (New-FagSeat -Skus $Skus -Evidence $Evidence)).Csv -SkuData $script:fagSku
        $model.TargetBaseSku | Should -BeExactly $Skus[0]
        @($model.BlockCodes) | Should -Contain 'FRONTLINE_HELD'
        @($model.Slices | Where-Object { $_ }).Count | Should -Be 0 -Because 'the withheld amount may not return as an additional one'
    }
    It 'holds the target view where the archive state is open, and leaves the view of a Microsoft 365 E3 seat alone' {
        $open = Build-TargetLicenseModel -UserRow (Invoke-FagSet (New-FagSeat -Evidence @{ RecipientStatus = '' })).Csv -SkuData $script:fagSku
        $open.TargetBaseSku | Should -BeExactly 'STANDARDPACK'
        @($open.BlockCodes) | Should -Contain 'FRONTLINE_HELD'
        $e3 = Build-TargetLicenseModel -UserRow (Invoke-FagSet (New-FagSeat -Skus 'SPE_E3' -Evidence @{ SizeMB = [decimal]0 })).Csv -SkuData $script:fagSku
        @($e3.BlockCodes) | Should -Not -Contain 'FRONTLINE_HELD'
    }
    It 'holds the target view over <Name> also where 081 has no card' -ForEach @(
        @{ Name = 'a measured 0 MB';           Evidence = @{ SizeMB = [decimal]0 };    Code = 'ARCHIVE_PRESENT' }
        @{ Name = 'a measured 3,072 MB';       Evidence = @{ SizeMB = [decimal]3072 }; Code = 'ARCHIVE_PRESENT' }
        @{ Name = 'an auto-expanding archive'; Evidence = @{ AutoExpanding = $true };  Code = 'ARCHIVE_PRESENT' }
        @{ Name = 'a cross-premises archive';  Evidence = @{ CrossPremises = $true };  Code = 'UNMEASURED_SOURCE' }
        @{ Name = 'an open archive state';     Evidence = @{ RecipientStatus = '' };   Code = 'UNMEASURED_SOURCE' }
    ) {
        # Teams on the desktop: 081 says nothing about such an account, and the view offers it a Frontline plan.
        foreach ($sku in 'STANDARDPACK', 'O365_BUSINESS_ESSENTIALS') {
            $desktop = @{ TeamsUsesDesktop = $true; TeamsPlatStr = 'Windows' }
            $clean = Build-TargetLicenseModel -UserRow (Invoke-FagSet (New-FagSeat -Skus $sku -Set $desktop)).Csv -SkuData $script:fagSku
            $clean.TargetBaseSku | Should -BeExactly 'DESKLESSPACK' -Because 'control: without the archive the view offers the move'
            $run = Invoke-FagSet (New-FagSeat -Skus $sku -Set $desktop -Evidence $Evidence)
            Get-FagCard $run | Should -BeNullOrEmpty
            $model = Build-TargetLicenseModel -UserRow $run.Csv -SkuData $script:fagSku
            $model.TargetBaseSku | Should -BeExactly $sku
            @($model.BlockCodes) | Should -Contain $Code
        }
    }
    It 'follows 081 where it booked an account without an Exchange Online mailbox' {
        $run = Invoke-FagSet (New-FagSeat -Type 'MailUser' -NoMailboxRow -NoMail)
        (Get-FagCard $run).Savings | Should -BeGreaterThan 0
        @($run.Csv.'Missing Data Sources' -split ';\s*') | Should -Contain 'ArchiveSize'
        $model = Build-TargetLicenseModel -UserRow $run.Csv -SkuData $script:fagSku
        $model.Evidence | Should -Match 'was not measured this run \(MailboxUsage' -Because 'such an account has no mailbox usage row, which holds the view on its own'
        $model.Evidence | Should -Not -Match 'ArchiveSize'
    }
    It 'holds the target view beside the IMAP hold of finding 10 too' {
        $seat = New-FagSeat
        $seat.Ctx.EmailApp.'IMAP4 App' = '2026-12-10'
        $run = Invoke-FagSet $seat
        @((Get-FagCard $run).Metadata['MailProtocolBlockedSkus']) | Should -Be @('STANDARDPACK')
        $model = Build-TargetLicenseModel -UserRow $run.Csv -SkuData $script:fagSku
        $model.TargetBaseSku | Should -BeExactly 'STANDARDPACK'
        @($model.BlockCodes) | Should -Be @('FRONTLINE_HELD')
    }
    It 'gives recent Copilot use as the reason beside the IMAP hold, and still offers no Frontline plan' {
        $seat = New-FagSeat
        $seat.Ctx.EmailApp.'IMAP4 App' = '2026-12-10'
        $row = (Invoke-FagSet $seat).Csv
        $row.'Copilot Plan Evidence' = 'Recent use: Word'
        $model = Build-TargetLicenseModel -UserRow $row -SkuData $script:fagSku
        $model.TargetBaseSku | Should -BeExactly 'STANDARDPACK'
        $model.DeltaBaseAnnualEUR | Should -Be 0
        @($model.BlockCodes) | Should -Be @('RECENT_COPILOT_USE')
    }
    It 'keeps the archive as the reason where recent Copilot use stands beside <Name>' -ForEach @(
        @{ Name = 'a measured 0 MB';       Evidence = @{ SizeMB = [decimal]0 };   Code = 'ARCHIVE_PRESENT' }
        @{ Name = 'an open archive state'; Evidence = @{ RecipientStatus = '' };  Code = 'UNMEASURED_SOURCE' }
    ) {
        $row = (Invoke-FagSet (New-FagSeat -Evidence $Evidence)).Csv
        $row.'Copilot Plan Evidence' = 'Recent use: Word'
        $model = Build-TargetLicenseModel -UserRow $row -SkuData $script:fagSku
        $model.TargetBaseSku | Should -BeExactly 'STANDARDPACK'
        @($model.BlockCodes) | Should -Contain $Code
    }
    It 'gives 080 the rescue it gave before on <Name> (control)' -ForEach @(
        @{ Name = 'a measured 3,072 MB';       Evidence = @{ SizeMB = [decimal]3072 };     Addon = $false; Says = 'measured at 3072 MB' }
        @{ Name = 'a measured 0 MB';           Evidence = @{ SizeMB = [decimal]0 };        Addon = $false; Says = 'measured at 0 MB' }
        @{ Name = 'a cross-premises archive';  Evidence = @{ CrossPremises = $true };      Addon = $true;  Says = 'active archive size could not be measured' }
        @{ Name = 'an auto-expanding archive'; Evidence = @{ AutoExpanding = $true };      Addon = $true;  Says = 'active archive size could not be measured' }
        @{ Name = 'the archive status';        Evidence = @{ Status = 'Active' };          Addon = $true;  Says = 'active archive size could not be measured' }
        @{ Name = 'an open archive state';     Evidence = @{ RecipientStatus = '' };       Addon = $true;  Says = 'archive presence and size could not be measured' }
    ) {
        $card = Get-FagCard (Invoke-FagSet (New-FagSeat -Skus 'SPE_E3' -Evidence $Evidence) -Only 'FRONTLINE') 'FRONTLINE_RESCUE'
        $target = (Get-SkuMonthlyPrice 'STANDARDPACK') + $(if ($Addon) { Get-SkuMonthlyPrice 'EXCHANGEARCHIVE_ADDON' } else { 0 })
        $card.Savings | Should -Be ([math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - $target) * 12, 2))
        $card.Text | Should -Match $Says
    }
    It 'gives 205 the answer it gave before on <Name> (control)' -ForEach ($script:fagProvisioned + $script:fagKnown) {
        $kiosk = Get-FagCard (Invoke-FagSet (New-FagSeat -Skus 'EXCHANGESTANDARD' -Evidence $Evidence) -Only 'EXO_KIOSK') 'EXO_KIOSK'
        $kiosk.Savings | Should -Be 0
        $kiosk.Text | Should -Match 'Exchange Online Archiving'
    }
}
