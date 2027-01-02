using module ..\modules\Classes.psm1

# Hold wording follow-up (owner decision 2026-11-28): every message states the evidence actually observed. 'Litigation Hold' stays True
# for ANY hold or retention marker (the conservative guard), so a card, the remediation plan or a guide text may name a hold only where
# the evidence confirms one; a marker that establishes nothing (a policy exclusion, an unread entry) is called exactly that, and nothing
# says an archive exists because a marker was seen. WORDING ONLY: every case also pins the tag, tier, confidence and figure.
# Every seat's evidence is the collector's own reading of the mailbox's markers. Every fixture is synthetic (contoso.com).

BeforeDiscovery {
    $script:hwHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)
    $script:hwHasExcel = [bool](Get-Module -ListAvailable -Name ImportExcel)
}

BeforeAll {
    $script:hwRoot = (Resolve-Path "$PSScriptRoot\..").Path
    foreach ($name in 'Helpers', 'ScenarioEngine', 'OutputWriter', 'SkuInventory', 'TargetLicense') {
        Import-Module (Join-Path $script:hwRoot "modules\$name.psm1") -Force -DisableNameChecking
    }
    $script:hwSku = Initialize-SkuData -ScriptRoot $script:hwRoot -WarningAction SilentlyContinue 6> $null
    $script:hwScenarios = @(Import-Scenarios -Path (Join-Path $script:hwRoot 'scenarios'))
    $script:hwUpn = 'user@contoso.com'
    $script:hwId = '0123456789abcdef0123456789abcdef'
    # What Exchange Online returns for each shape of marker.
    $script:hwMarkers = @{
        none       = @{ L = $false; H = @() }
        exclusion  = @{ L = $false; H = @("-mbx$($script:hwId)") }
        ambiguous  = @{ L = $false; H = @("mbx$($script:hwId):1") }
        litigation = @{ L = $true;  H = @() }
        ediscovery = @{ L = $false; H = @('UniH01234567-89ab-cdef-0123-456789abcdef') }
        retention  = @{ L = $false; H = @("mbx$($script:hwId):2") }
    }
    # Microsoft's plan names on the licences the switched-off room seats hold.
    $script:hwCarried = @{
        'SPB'                   = @('EXCHANGE_S_STANDARD', 'EXCHANGE_S_ARCHIVE_ADDON')
        'ENTERPRISEPACK'        = @('EXCHANGE_S_ENTERPRISE')
        'EXCHANGESTANDARD'      = @('EXCHANGE_S_STANDARD')
        'EXCHANGEARCHIVE_ADDON' = @('EXCHANGE_S_ARCHIVE_ADDON')
    }

    function script:New-HwSeat {
        param([string]$Marker = 'none', [string[]]$Skus = @('SPE_E3'), [hashtable]$Set = @{}, [switch]$Archive)
        $c = [UserContext]::new()
        $c.UPN = $script:hwUpn; $c.IsLicensed = ($Skus.Count -gt 0); $c.IsAccountEnabled = $true
        $c.SkuList = [string[]]$Skus; $c.LicenseFriendly = ($Skus -join '+')
        $c.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [decimal]$monthly = 0
        foreach ($sku in $Skus) {
            foreach ($token in @($sku) + @(@($script:hwSku.SuiteIncludes[$sku]) | Where-Object { $_ })) { [void]$c.EffectiveSkuSet.Add($token) }
            $monthly += (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $sku))
        }
        $c.MonthlyCost = [math]::Round($monthly, 2); $c.AnnualCost = [math]::Round($monthly * 12, 2)
        $c.SignInDataLoaded = $true; $c.LastSignIn = '2025-03-01'; $c.DaysSinceSignIn = 10
        $c.CaPolicies = ''; $c.RiskPolicies = ''; $c.MdoPolicyCoverage = ''; $c.ForwardingTarget = ''
        $c.MailboxType = 'UserMailbox'; $c.MailboxLocation = 'Cloud'; $c.MailboxSizeMB = 500; $c.HasExchangeEntitlement = $true
        $c.ArchiveStatus = 'None'; $c.MissingDataSources = [string[]]@()
        $c.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $script:hwUpn }
        $m = $script:hwMarkers[$Marker]
        $evidence = & (Get-Module SkuInventory) { param($mbx) Get-LoaMailboxHoldEvidence -Mailbox $mbx } ([PSCustomObject]@{ LitigationHoldEnabled = $m.L; InPlaceHolds = $m.H })
        $c.IsLitigationHold = ($evidence.State -ne 'None'); $c.HoldEvidenceState = $evidence.State; $c.HoldEvidenceKinds = [string[]]@($evidence.Kinds)
        if ($Archive) { $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active'; $c.ArchiveSizeMB = 100 }
        foreach ($k in $Set.Keys) { $c.$k = $Set[$k] }
        return $c
    }

    function script:New-HwTenant {
        @{
            AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:hwSku; TenantFamily = 'Business'
            AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0; BusinessFamilyConsumed = 0
            UserDisabledPlansMap = @{}; Lookups = @{ Activations = @{} }; ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true; ManagedDevicesLoaded = $true
            # A completed DLP read with no policy: unread, a suite or Plan 2 downgrade is held (Get-LoaExchangeDlpGate).
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0; DlpUserScope = @{}; DlpSenderGroups = @{}; SensitivityLabelsLoaded = $false; RetentionPoliciesLoaded = $false }
        }
    }

    # One scenario file, run for real.
    function script:Get-HwCards {
        param([string]$File, [UserContext]$Ctx, [hashtable]$Tenant = (New-HwTenant))
        $defs = @($script:hwScenarios | Where-Object { $_._SourceFile -like "*$File*" })
        if ($defs.Count -ne 1) { throw "expected one scenario matching $File, found $($defs.Count)" }
        @(Invoke-Scenarios -Scenarios $defs -Context $Ctx -TenantContext $Tenant)
    }

    # A room seat with plans switched off, the disabled-plan sets built by SkuInventory's own helpers.
    function script:Get-HwOffRoom {
        param([string]$Marker, [string[]]$Skus, [hashtable]$Off)
        $plans = @{}; $parts = @{}; $names = [System.Collections.Generic.List[string]]::new()
        foreach ($s in $Skus) {
            $plans[$s] = @(foreach ($n in @($script:hwCarried[$s])) { [PSCustomObject]@{ ServicePlanId = $n; ServicePlanName = $n } })
            $parts[$s] = $s
            foreach ($n in @($script:hwCarried[$s])) { $names.Add($n) }
        }
        $inventory = Get-Module SkuInventory
        $map = & $inventory { param($N, $S) Get-LoaPlanNameToStringIdMap -ServicePlanNames $N -SuiteIncludes $S } $names.ToArray() $script:hwSku.SuiteIncludes
        $assigned = @(foreach ($s in $Skus) { @{ skuId = $s; disabledPlans = @(if ($Off.ContainsKey($s)) { $Off[$s] }) } })
        $byLicense = & $inventory { param($A, $P, $M, $I, $S) Get-LoaUserLicenseOffTokenMap -AssignedLicenses $A -SkuIdToServicePlans $P -PlanNameToStringId $M -SkuIdToPartNumber $I -SuiteIncludes $S } $assigned $plans $map $parts $script:hwSku.SuiteIncludes
        $flat = & $inventory { param($A, $P, $M, $I, $S) Get-LoaUserDisabledPlanSet -AssignedLicenses $A -SkuIdToServicePlans $P -PlanNameToStringId $M -SkuIdToPartNumber $I -SuiteIncludes $S } $assigned $plans $map $parts $script:hwSku.SuiteIncludes
        $ctx = New-HwSeat $Marker -Skus $Skus -Set @{ IsRoomOrEquipment = $true; MailboxType = 'RoomMailbox'; LastSignIn = ''; DaysSinceSignIn = ''; MailboxSizeMB = 1500 }
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:hwSku.SuiteIncludes -DisabledPlans $flat -LicenseOffTokens $byLicense
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $tenant = New-HwTenant
        $tenant.UserDisabledPlansMap = @{ $script:hwUpn = $flat }
        $tenant.UserLicenseOffTokensMap = @{ $script:hwUpn = $byLicense }
        Get-HwCards '160-RoomEquipment' $ctx $tenant
    }

    function script:Get-HwSiteCards {
        param([string]$Site, [string]$Marker, [switch]$Archive, [hashtable]$More = @{})
        $row = [PSCustomObject]@{ 'User Principal Name' = $script:hwUpn }
        $forward = @{ ForwardingTarget = 'ext@partner.example'; ForwardingIsExternal = $true; DeliverAndForward = $false; IsDormant = $true; LastSignIn = '2025-01-01'; DaysSinceSignIn = 200; EmailIntensity = 'Low'; EmailTotal = 150; EmailReceive = 150; Email = [PSCustomObject]@{ 'User Principal Name' = $script:hwUpn; 'Send Count' = '0'; 'Receive Count' = '150'; 'Read Count' = '0' } }
        $room = @{ IsRoomOrEquipment = $true; MailboxType = 'RoomMailbox'; LastSignIn = ''; DaysSinceSignIn = '' }
        $skus = @('SPE_E3')
        $set = @{}
        switch ($Site) {
            'right-size'          { $file = '050-NoActivity'; $set = @{ DaysSinceSignIn = 5; HasAnyActivity = $false } }
            'flat-removal'        { $file = '050-NoActivity'; $set = @{ DaysSinceSignIn = 200; LastSignIn = '2025-01-01'; HasAnyActivity = $false } }
            'cold-storage'        { $file = '050-NoActivity'; $set = @{ DaysSinceSignIn = 5; HasAnyActivity = $false; MailboxSizeMB = 15360 } }
            'frontline'           { $file = '080-FrontlinePipeline'; $set = @{ UsesWeb = $true; M365App = $row; HasAnyActivity = $true } }
            'business-frontline'  { $file = '081-BusinessToFrontline'; $skus = @('O365_BUSINESS_ESSENTIALS'); $set = @{ MailboxSizeMB = 1; UsesWeb = $true; M365App = $row; HasAnyActivity = $true } }
            'guest'               { $file = '125-GuestReview'; $set = @{ IsGuest = $true; UserType = 'Guest'; IsB2BInvitedGuest = $true; MailboxSizeMB = 2000; ODStorageMB = 5000 } }
            'legacy'              { $file = '130-LegacyServiceAccount'; $set = @{ EmailApp = [PSCustomObject]@{ 'POP3 App' = 'True' }; EmailClientsStr = 'POP3'; EmailSend = 50; EmailReceive = 100; EmailTotal = 150; EmailIntensity = 'Low'; HasAnyActivity = $true; Mailbox = $row; Email = $row; ForwardingTarget = 'ext@partner.example'; ForwardingIsExternal = $true; DeliverAndForward = $false } }
            'forwarding-external' { $file = '135-ForwardingMailbox'; $set = $forward }
            'forwarding-internal' { $file = '135-ForwardingMailbox'; $set = $forward.Clone(); $set.ForwardingTarget = 'colleague@contoso.com'; $set.ForwardingIsExternal = $false }
            'unlicensed'          { $file = '155-UnlicensedData'; $skus = @(); $set = @{ MailboxSizeMB = 2000; ODStorageMB = 5000; LastSignIn = ''; DaysSinceSignIn = '' } }
            'disabled'            { $file = '010-DisabledAccount'; $set = @{ IsAccountEnabled = $false; MailboxSizeMB = 2000; ODStorageMB = 5000 } }
            # A Rooms licence beside Exchange Online Plan 2 and Visio: the booking arm with the held-Plan-2 note.
            'room-mixed'          { $file = '160-RoomEquipment'; $skus = @('MEETING_ROOM', 'EXCHANGEENTERPRISE', 'VISIOCLIENT'); $set = $room }
            # No Rooms licence: the suite is the one supplier and Visio stays removable (the fallback hold arm).
            'room-fallback'       { $file = '160-RoomEquipment'; $skus = @('SPE_E3', 'VISIOCLIENT'); $set = $room }
            # Nothing but the supplier: the blocked arm.
            'room-blocked'        { $file = '160-RoomEquipment'; $set = $room }
            # An archive add-on that supplies the right only beside its Plan 1 base.
            'room-pair'           { $file = '160-RoomEquipment'; $skus = @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON'); $set = $room }
            'archive-addon'       { $file = '210-ArchiveWaste'; $skus = @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON'); $set = @{ MailboxHasArchive = 'False' } }
            'exchange-only'       { $file = '256-ExoOnlyDowngrade'; $set = @{ TeamsTotal = 0; SPTotal = 0; ODTotal = 0; EmailTotal = 20; HasAnyActivity = $true; MailboxSizeMB = 1000 } }
            # A measured idle mailbox: without the counts and the stored size card 265 holds the downgrade for the mailbox (owner, 2026-12-14).
            'f3'                  { $file = '265-F3ToF1Downgrade'; $skus = @('SPE_F1'); $set = @{ MailboxSizeMB = 1; UsesWeb = $true; M365App = $row; HasAnyActivity = $true; OneDrive = $row
                    Email = [PSCustomObject]@{ 'Send Count' = '0'; 'Receive Count' = '0'; 'Read Count' = '0' }; Mailbox = [PSCustomObject]@{ 'Storage Used (Byte)' = '1048576' } } }
            default               { throw "unknown site $Site" }
        }
        $set = $set.Clone()
        foreach ($k in $More.Keys) { $set[$k] = $More[$k] }
        Get-HwCards $file (New-HwSeat $Marker -Skus $skus -Set $set -Archive:$Archive)
    }

    function script:Get-HwCard {
        param([object[]]$Cards, [string]$Tag)
        $found = @($Cards | Where-Object { $_.Tag -eq $Tag })
        $found.Count | Should -Be 1 -Because "the seat must reach exactly one $Tag card (got: $(@($Cards | ForEach-Object { $_.Tag }) -join ', '))"
        $found[0]
    }

    # What a card of an unestablished marker may never say: a hold that is on, active or required, or an active archive.
    $script:hwClaim = '(?i)litigation|\bon hold\b|\bon (an eDiscovery|a retention policy) hold|the hold requires|\bthe hold\b(?! question| information)|hold is (still )?active|hold-bound|active archive'

    # The dashboards' own split: a sentence that is not a callout is one bullet, at most 40 words.
    function script:Get-HwBullets {
        param([string]$Text)
        $body = $Text.Trim() -replace '\s*--\s*', ', ' -replace ';\s*', ', '
        @($body -csplit '(?<=[.!?])\s+(?=[A-Z0-9])' | Where-Object { $_ -notmatch '(?i)\b(NOTE|SECURITY|CAUTION|IMPORTANT):' })
    }
}

Describe 'The words a card uses for a marker (Get-LoaHoldWording)' {
    It 'a <Marker> marker reads <Predicate>' -ForEach @(
        @{ Marker = 'litigation'; Confirmed = $true;  Literal = $true;  AHold = 'a litigation hold';      Predicate = 'is on litigation hold';          Noun = 'litigation hold' }
        @{ Marker = 'ediscovery'; Confirmed = $true;  Literal = $false; AHold = 'an eDiscovery hold';     Predicate = 'is on an eDiscovery hold';       Noun = 'eDiscovery hold' }
        @{ Marker = 'retention';  Confirmed = $true;  Literal = $false; AHold = 'a retention policy hold'; Predicate = 'is on a retention policy hold';  Noun = 'retention policy hold' }
        @{ Marker = 'exclusion';  Confirmed = $false; Literal = $false; AHold = 'a hold or retention marker that does not establish what is preserved'; Predicate = 'carries a hold or retention marker that does not establish what is preserved'; Noun = 'hold or retention marker' }
        @{ Marker = 'ambiguous';  Confirmed = $false; Literal = $false; AHold = 'a hold or retention marker that does not establish what is preserved'; Predicate = 'carries a hold or retention marker that does not establish what is preserved'; Noun = 'hold or retention marker' }
    ) {
        $words = Get-LoaHoldWording -Ctx (New-HwSeat $Marker)
        $words.Confirmed | Should -BeExactly $Confirmed
        $words.Literal | Should -BeExactly $Literal
        $words.AHold | Should -BeExactly $AHold
        $words.Predicate | Should -BeExactly $Predicate
        $words.Noun | Should -BeExactly $Noun
    }

    It 'says nothing without a marker, whatever the evidence field holds' {
        Get-LoaHoldWording -Ctx (New-HwSeat 'none') | Should -BeNullOrEmpty
        Get-LoaHoldWording -Ctx @{ IsLitigationHold = $false; HoldEvidenceState = 'Affirmative'; HoldEvidenceKinds = @('LitigationHold') } | Should -BeNullOrEmpty
        Get-LoaHoldWording -Ctx $null | Should -BeNullOrEmpty
    }

    It 'reads a marker with no evidence collected as unestablished' {
        (Get-LoaHoldWording -Ctx @{ IsLitigationHold = $true }).Confirmed | Should -BeFalse
    }
}

Describe 'Column 124 -- Mailbox Hold Evidence' {
    It 'labels flag <Flag> with state <State> and kinds <Kinds> as <Label>' -ForEach @(
        @{ Flag = $false; State = '';            Kinds = @();                                             Label = '' }
        @{ Flag = $false; State = 'None';        Kinds = @();                                             Label = 'No marker' }
        @{ Flag = $false; State = 'Exclusion';   Kinds = @();                                             Label = 'Not established' }
        @{ Flag = $false; State = 'Ambiguous';   Kinds = @();                                             Label = 'Not established' }
        @{ Flag = $false; State = 'Affirmative'; Kinds = @('LitigationHold');                             Label = 'Not established' }
        @{ Flag = $true;  State = 'Affirmative'; Kinds = @('LitigationHold');                             Label = 'Confirmed: litigation hold' }
        @{ Flag = $true;  State = 'Affirmative'; Kinds = @('eDiscovery');                                 Label = 'Confirmed: eDiscovery hold' }
        @{ Flag = $true;  State = 'Affirmative'; Kinds = @('Retention');                                  Label = 'Confirmed: retention policy hold' }
        @{ Flag = $true;  State = 'Affirmative'; Kinds = @('Retention', 'eDiscovery', 'LitigationHold');  Label = 'Confirmed: litigation hold, eDiscovery hold, retention policy hold' }
        @{ Flag = $true;  State = 'Affirmative'; Kinds = @('Retention', 'eDiscovery');                    Label = 'Confirmed: eDiscovery hold, retention policy hold' }
        @{ Flag = $true;  State = 'Affirmative'; Kinds = @();                                             Label = 'Not established' }
        @{ Flag = $true;  State = 'Affirmative'; Kinds = @('Something');                                  Label = 'Not established' }
        @{ Flag = $true;  State = 'Exclusion';   Kinds = @();                                             Label = 'Policy exclusion only' }
        @{ Flag = $true;  State = 'Ambiguous';   Kinds = @();                                             Label = 'Not established' }
        @{ Flag = $true;  State = 'None';        Kinds = @();                                             Label = 'Not established' }
        @{ Flag = $true;  State = '';            Kinds = @();                                             Label = 'Not established' }
    ) {
        Get-LoaHoldEvidenceLabel -Ctx @{ IsLitigationHold = $Flag; HoldEvidenceState = $State; HoldEvidenceKinds = $Kinds } | Should -BeExactly $Label
    }

    It 'is column 124 of 129 and is filled for a <Marker> mailbox' -ForEach @(
        @{ Marker = 'none';       Label = 'No marker';                  Flag = 'False' }
        @{ Marker = 'exclusion';  Label = 'Policy exclusion only';      Flag = 'True' }
        @{ Marker = 'ambiguous';  Label = 'Not established';            Flag = 'True' }
        @{ Marker = 'litigation'; Label = 'Confirmed: litigation hold'; Flag = 'True' }
    ) {
        $row = Build-UserRow -Context (New-HwSeat $Marker) -Recommendations @() -PrimaryCategory 'No Findings' -SkuInventoryData @{}
        $names = @($row.PSObject.Properties.Name)
        $names.Count | Should -Be 129
        $names[123] | Should -BeExactly 'Mailbox Hold Evidence'
        $row.'Mailbox Hold Evidence' | Should -BeExactly $Label
        "$($row.'Litigation Hold')" | Should -BeExactly $Flag -Because 'the flag stays True for any marker'
    }

    It 'closes the CSV header, blank on row zero when the mailbox was not collected, and a later row keeps its value' {
        $blank = [UserContext]::new(); $blank.UPN = 'blank@contoso.com'
        $rows = @(
            (Build-UserRow -Context $blank -Recommendations @() -PrimaryCategory 'Unlicensed' -SkuInventoryData @{})
            (Build-UserRow -Context (New-HwSeat 'exclusion') -Recommendations @() -PrimaryCategory 'No Findings' -SkuInventoryData @{})
        )
        $path = Export-LicenseOptimizationCsv -Rows $rows -OutputFolder (Join-Path $TestDrive 'hw-csv') -Timestamp '20990101_000000'
        [System.IO.File]::ReadAllLines($path)[0] | Should -Match '"Remediation Ineligible Tags","Mailbox Hold Evidence","Telephone Activity Evidence","Copilot Plan Evidence","Azure Virtual Desktop Evidence","Booked Move Plans","Shared Computer Activation Evidence"$'
        $back = @(Import-Csv -LiteralPath $path)
        $back[0].'Mailbox Hold Evidence' | Should -BeExactly ''
        $back[1].'Mailbox Hold Evidence' | Should -BeExactly 'Policy exclusion only'
    }

    It 'stays in the customer workbook beside the Litigation Hold cell it explains' -Skip:(-not $script:hwHasExcel) {
        Import-Module (Join-Path $script:hwRoot 'modules\ExcelWriter.psm1') -Force -DisableNameChecking
        $rows = @(Build-UserRow -Context (New-HwSeat 'exclusion') -Recommendations @() -PrimaryCategory 'No Findings' -SkuInventoryData @{})
        $summary = @([PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = ''; 'Annual Amount (EUR)' = 476.04; 'Pct of Spend' = '' })
        $folder = Join-Path $TestDrive 'hw-xlsx'
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $null = Export-LicenseOptimizationXlsx -UserRows $rows -SummaryRows $summary -OutputFolder $folder -Timestamp '20990101_000000' 6> $null
        & (Join-Path $script:hwRoot 'postprocess\M365-SummaryXLS.ps1') -OutputFolder $folder *> $null
        $customer = Get-ChildItem $folder -Filter 'M365_LicenseAssessment_*.xlsx' | Select-Object -First 1
        $customer | Should -Not -BeNullOrEmpty
        $read = @(Import-Excel -Path $customer.FullName -WorksheetName 'User Report')
        $read[0].PSObject.Properties.Name | Should -Contain 'Litigation Hold'
        $read[0].PSObject.Properties.Name | Should -Not -Contain 'Remediation Ineligible Tags' -Because 'non-vacuity: this workbook did drop the hidden columns'
        $read[0].'Mailbox Hold Evidence' | Should -BeExactly 'Policy exclusion only'
    }
}

Describe 'Account cards say what the evidence shows, and move no figure' {
    BeforeAll {
        $script:hwMarkerPhrase = 'a hold or retention marker that does not establish what is preserved'
    }

    # Says: the exact sentences per marker. Archive: a seat with a provisioned archive and no marker.
    It '<Site> (<Tag>), <Marker> archive=<Archive>: tier <Tier>, <Confidence>, EUR <Savings>' -ForEach @(
        # -- 050, the blocked right-size --
        @{ Site = 'right-size'; Marker = 'litigation'; Archive = $false; Tag = 'NO_ACTIVITY'; Tier = 1; Confidence = 'Review'; Savings = 0; Says = @('the mailbox is on litigation hold (Office 365 E1 does not support Litigation Hold without a separate Exchange Online Archiving add-on). Review whether resolving the blocker(s) first, or a hold/archive-capable target (e.g. the current-tier suite), would open a downgrade path.') }
        @{ Site = 'right-size'; Marker = 'exclusion'; Archive = $false; Tag = 'NO_ACTIVITY'; Tier = 1; Confidence = 'Review'; Savings = 0; Says = @('the mailbox carries a hold or retention marker that does not establish what is preserved (on that plan a hold needs a separate Exchange Online Archiving add-on). Review whether resolving the blocker(s) first, or a target that supports any hold that applies (e.g. the current-tier suite), would open a downgrade path.') }
        @{ Site = 'right-size'; Marker = 'ediscovery'; Archive = $false; Tag = 'NO_ACTIVITY'; Tier = 1; Confidence = 'Review'; Savings = 0; Says = @('the mailbox is on an eDiscovery hold (Office 365 E1 does not support holds without a separate Exchange Online Archiving add-on). Review whether resolving the blocker(s) first, or a hold-capable target (e.g. the current-tier suite),') }
        @{ Site = 'right-size'; Marker = 'retention'; Archive = $true; Tag = 'NO_ACTIVITY'; Tier = 1; Confidence = 'Review'; Savings = 0; Says = @('the mailbox is on a retention policy hold (', 'or a hold/archive-capable target (e.g. the current-tier suite),') }
        @{ Site = 'right-size'; Marker = 'litigation'; Archive = $true; Tag = 'NO_ACTIVITY'; Tier = 1; Confidence = 'Review'; Savings = 0; Says = @('or a hold/archive-capable target (e.g. the current-tier suite),') }
        @{ Site = 'right-size'; Marker = 'none'; Archive = $true; Tag = 'NO_ACTIVITY'; Tier = 1; Confidence = 'Review'; Savings = 0; Says = @('an active archive mailbox is provisioned', 'Review whether resolving the blocker(s) first, or an archive-capable target (e.g. the current-tier suite),') }
        # -- 050, the flat removal --
        @{ Site = 'flat-removal'; Marker = 'litigation'; Archive = $false; Tag = 'NO_ACTIVITY'; Tier = 1; Confidence = 'Review'; Savings = 476.04; Says = @('resolve the hold question before reclaiming. Consider obtaining legal/records-owner approval before proceeding. Because the account remains enabled, an Inactive Mailbox conversion is not available until it is later disabled or deleted.') }
        @{ Site = 'flat-removal'; Marker = 'ediscovery'; Archive = $false; Tag = 'NO_ACTIVITY'; Tier = 1; Confidence = 'Review'; Savings = 476.04; Says = @('CAUTION: this mailbox is on an eDiscovery hold,', 'Because the account remains enabled, an Inactive Mailbox conversion is not available until it is later disabled or deleted.') }
        @{ Site = 'flat-removal'; Marker = 'exclusion'; Archive = $false; Tag = 'NO_ACTIVITY'; Tier = 1; Confidence = 'Review'; Savings = 476.04; Says = @('confirm with the records owner which holds apply before reclaiming. Consider obtaining legal/records-owner approval before proceeding.'); Never = 'Inactive Mailbox' }
        @{ Site = 'flat-removal'; Marker = 'none'; Archive = $true; Tag = 'NO_ACTIVITY'; Tier = 1; Confidence = 'High'; Savings = 476.04; Says = @('may be a candidate for removal or reassignment.'); Never = '(?i)hold|Inactive Mailbox' }
        # -- 050, cold storage --
        @{ Site = 'cold-storage'; Marker = 'litigation'; Archive = $false; Tag = 'COLD_STORAGE'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('This mailbox is on litigation hold -- the license cannot be safely removed while the hold is active (removing it does not lift the hold and may leave the account in an inconsistent state); review the hold before any change. Migrating OneDrive content to a SharePoint Archive site may still be worth considering independently of the hold.') }
        @{ Site = 'cold-storage'; Marker = 'ediscovery'; Archive = $false; Tag = 'COLD_STORAGE'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('This mailbox is on an eDiscovery hold -- the license cannot be safely removed while the hold is active') }
        @{ Site = 'cold-storage'; Marker = 'exclusion'; Archive = $false; Tag = 'COLD_STORAGE'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('This mailbox carries a hold or retention marker that does not establish what is preserved. Confirm with the records owner which holds apply before any license change. Migrating OneDrive content to a SharePoint Archive site may still be worth considering independently of that question.') }
        @{ Site = 'cold-storage'; Marker = 'none'; Archive = $true; Tag = 'COLD_STORAGE'; Tier = 2; Confidence = 'High'; Savings = 0; Says = @('Consider converting the mailbox to Shared or Inactive'); Never = '(?i)hold' }
        # -- 080 --
        @{ Site = 'frontline'; Marker = 'litigation'; Archive = $false; Tag = 'FRONTLINE_BLOCKED'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('which would otherwise suit a Frontline plan -- but this account has a litigation hold, and Frontline plans (F1/F3) provide no hold rights. A Frontline downgrade is not a safe target here; review whether the hold is still required before considering any change.') }
        @{ Site = 'frontline'; Marker = 'retention'; Archive = $false; Tag = 'FRONTLINE_BLOCKED'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('-- but this account has a retention policy hold, and Frontline plans (F1/F3) provide no hold rights.') }
        @{ Site = 'frontline'; Marker = 'exclusion'; Archive = $false; Tag = 'FRONTLINE_BLOCKED'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('which would otherwise suit a Frontline plan. This account has a hold or retention marker that does not establish what is preserved. Frontline plans (F1/F3) provide no hold rights, so a Frontline downgrade is not a safe target here; confirm which holds apply before considering any change.') }
        # -- 081 --
        @{ Site = 'business-frontline'; Marker = 'litigation'; Archive = $false; Tag = 'FRONTLINE_DOWNGRADE'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('plan -- but this account has a litigation hold, and Frontline plans provide only a 2 GB kiosk mailbox with no archive or hold rights. A Frontline downgrade is not a safe target here; review whether the hold or archive is still required before considering any change.') }
        @{ Site = 'business-frontline'; Marker = 'ediscovery'; Archive = $false; Tag = 'FRONTLINE_DOWNGRADE'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('-- but this account has an eDiscovery hold, and Frontline plans provide only a 2 GB kiosk mailbox') }
        @{ Site = 'business-frontline'; Marker = 'exclusion'; Archive = $false; Tag = 'FRONTLINE_DOWNGRADE'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('plan. This account has a hold or retention marker that does not establish what is preserved. Frontline plans provide only a 2 GB kiosk mailbox with no archive or hold rights. A Frontline downgrade is not a safe target here; confirm which holds apply before considering any change.') }
        @{ Site = 'business-frontline'; Marker = 'none'; Archive = $true; Tag = 'FRONTLINE_DOWNGRADE'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('-- but this account has an active archive mailbox, and Frontline plans provide only a 2 GB kiosk mailbox') }
        # -- 125 --
        @{ Site = 'guest'; Marker = 'litigation'; Archive = $false; Tag = 'GUEST_REVIEW'; Tier = 2; Confidence = 'Review'; Savings = 402.84; Says = @('in this tenant, but the mailbox is on litigation hold, so a replacement plan is priced for it. Expanded archive rights are priced because the mailbox is on litigation hold, which native Plan 1 and Kiosk do not support.') }
        @{ Site = 'guest'; Marker = 'ediscovery'; Archive = $false; Tag = 'GUEST_REVIEW'; Tier = 2; Confidence = 'Review'; Savings = 402.84; Says = @('in this tenant, but the mailbox is on an eDiscovery hold, so a replacement plan is priced for it. Expanded archive rights are priced because the mailbox is on an eDiscovery hold, which native Plan 1 and Kiosk do not support.') }
        @{ Site = 'guest'; Marker = 'exclusion'; Archive = $false; Tag = 'GUEST_REVIEW'; Tier = 2; Confidence = 'Review'; Savings = 402.84; Says = @("in this tenant. A replacement plan is still priced, because the mailbox carries a hold or retention marker that does not establish what is preserved. Expanded archive rights are priced because the mailbox's hold or retention marker is unresolved.") }
        @{ Site = 'guest'; Marker = 'none'; Archive = $true; Tag = 'GUEST_REVIEW'; Tier = 2; Confidence = 'Review'; Savings = 434.04; Says = @('but the mailbox has an archive mailbox attached, so a replacement plan is priced for it.'); Never = '(?i)hold' }
        # -- 130 --
        @{ Site = 'legacy'; Marker = 'litigation'; Archive = $false; Tag = 'LEGACY_SERVICE'; Tier = 2; Confidence = 'Review'; Savings = 393.24; Says = @('Exchange Plan 1 is not a fit here because the mailbox is on litigation hold;', 'Its litigation hold needs review first, since converting removes the mailbox.') }
        @{ Site = 'legacy'; Marker = 'retention'; Archive = $false; Tag = 'LEGACY_SERVICE'; Tier = 2; Confidence = 'Review'; Savings = 393.24; Says = @('because the mailbox is on a retention policy hold;', 'Its retention policy hold needs review first, since converting removes the mailbox.') }
        @{ Site = 'legacy'; Marker = 'exclusion'; Archive = $false; Tag = 'LEGACY_SERVICE'; Tier = 2; Confidence = 'Review'; Savings = 393.24; Says = @('Exchange Plan 1 is not a fit here because the mailbox carries a hold or retention marker that does not establish what is preserved;', 'Its hold or retention marker needs review first, since converting removes the mailbox.') }
        @{ Site = 'legacy'; Marker = 'none'; Archive = $true; Tag = 'LEGACY_SERVICE'; Tier = 2; Confidence = 'Medium'; Savings = 434.04; Says = @('The active archive is measured at 100 MB'); Never = '(?i)hold' }
        # -- 135 --
        @{ Site = 'forwarding-external'; Marker = 'litigation'; Archive = $false; Tag = 'FORWARDING_MAILBOX'; Tier = 2; Confidence = 'Review'; Savings = 476.04; Says = @("Note: this mailbox is on litigation hold -- converting to a Mail Contact removes the mailbox/license entirely; doing so before the hold is lifted or reassigned triggers Microsoft's 30-day grace period, after which mailbox content is permanently deleted. Review the hold before proceeding.") }
        @{ Site = 'forwarding-external'; Marker = 'ediscovery'; Archive = $false; Tag = 'FORWARDING_MAILBOX'; Tier = 2; Confidence = 'Review'; Savings = 476.04; Says = @('Note: this mailbox is on an eDiscovery hold -- converting to a Mail Contact', 'Review the hold before proceeding.') }
        @{ Site = 'forwarding-external'; Marker = 'exclusion'; Archive = $false; Tag = 'FORWARDING_MAILBOX'; Tier = 2; Confidence = 'Review'; Savings = 476.04; Says = @("Note: this mailbox carries a hold or retention marker that does not establish what is preserved. Converting to a Mail Contact removes the mailbox/license entirely, which starts Microsoft's 30-day grace period, after which content that no hold or retention policy preserves is permanently deleted. Confirm with the records owner which holds apply before proceeding."); Never = 'mailbox content is permanently deleted' }
        @{ Site = 'forwarding-external'; Marker = 'none'; Archive = $true; Tag = 'FORWARDING_MAILBOX'; Tier = 2; Confidence = 'Medium'; Savings = 476.04; Says = @('Converting to a free Mail Contact or shared mailbox is an option.'); Never = '(?i)hold|archive' }
        @{ Site = 'forwarding-internal'; Marker = 'litigation'; Archive = $false; Tag = 'FORWARDING_MAILBOX'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @("Note: this mailbox is on litigation hold -- removing the mailbox/license before the hold is lifted or reassigned triggers Microsoft's 30-day grace period, after which mailbox content is permanently deleted. Review the hold before proceeding.") }
        @{ Site = 'forwarding-internal'; Marker = 'exclusion'; Archive = $false; Tag = 'FORWARDING_MAILBOX'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @("Note: this mailbox carries a hold or retention marker that does not establish what is preserved. Removing the mailbox/license starts Microsoft's 30-day grace period, after which content that no hold or retention policy preserves is permanently deleted. Confirm with the records owner which holds apply before proceeding."); Never = 'mailbox content is permanently deleted' }
        # -- 155, the OneDrive card of a marked unlicensed mailbox --
        @{ Site = 'unlicensed'; Marker = 'litigation'; Archive = $false; Tag = 'UNLICENSED_OD_DATA'; Tier = 1; Confidence = 'High'; Savings = 0; Says = @('present. Litigation Hold protects the mailbox but not OneDrive. Unlicensed OneDrive data') }
        # An eDiscovery or retention policy hold can name a OneDrive too; only the mailbox was read (second follow-up, 2026-11-29).
        @{ Site = 'unlicensed'; Marker = 'ediscovery'; Archive = $false; Tag = 'UNLICENSED_OD_DATA'; Tier = 1; Confidence = 'High'; Savings = 0; Says = @('present. The hold read on the mailbox does not establish whether OneDrive is covered. Unlicensed OneDrive data'); Never = 'does not cover OneDrive|protects the mailbox but not OneDrive' }
        @{ Site = 'unlicensed'; Marker = 'retention'; Archive = $false; Tag = 'UNLICENSED_OD_DATA'; Tier = 1; Confidence = 'High'; Savings = 0; Says = @('present. The hold read on the mailbox does not establish whether OneDrive is covered. Unlicensed OneDrive data'); Never = 'does not cover OneDrive|protects the mailbox but not OneDrive' }
        @{ Site = 'unlicensed'; Marker = 'exclusion'; Archive = $false; Tag = 'UNLICENSED_OD_DATA'; Tier = 1; Confidence = 'High'; Savings = 0; Says = @("present. The mailbox's hold or retention marker does not establish whether OneDrive is covered. Unlicensed OneDrive data"); Never = 'A hold on the mailbox|does not cover OneDrive' }
        # -- 010, the OneDrive sentence of a disabled account --
        @{ Site = 'disabled'; Marker = 'litigation'; Archive = $false; Tag = 'INACTIVE_HOLD'; Tier = 1; Confidence = 'High'; Savings = 476.04; Says = @("IMPORTANT: Litigation Hold protects the mailbox but not OneDrive -- this account's OneDrive has data (4.9 GB)") }
        @{ Site = 'disabled'; Marker = 'ediscovery'; Archive = $false; Tag = 'INACTIVE_HOLD'; Tier = 1; Confidence = 'High'; Savings = 476.04; Says = @("IMPORTANT: The hold read on the mailbox does not establish whether OneDrive is covered -- this account's OneDrive has data (4.9 GB) -- back up or migrate this content"); Never = 'does not cover|but not OneDrive' }
        @{ Site = 'disabled'; Marker = 'retention'; Archive = $false; Tag = 'INACTIVE_HOLD'; Tier = 1; Confidence = 'High'; Savings = 476.04; Says = @('IMPORTANT: The hold read on the mailbox does not establish whether OneDrive is covered -- this account'); Never = 'does not cover|but not OneDrive' }
        @{ Site = 'disabled'; Marker = 'exclusion'; Archive = $false; Tag = 'DISABLED_ACCOUNT_REVIEW'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @("OneDrive holds 4.9 GB; the mailbox's hold information does not establish whether OneDrive is covered."); Never = 'does not cover' }
        @{ Site = 'unlicensed'; Marker = 'none'; Archive = $true; Tag = 'UNLICENSED_DATA'; Tier = 1; Confidence = 'High'; Savings = 0; Says = @('present on an unlicensed account.'); Never = '(?i)hold' }
        # -- 160, the booking arm --
        @{ Site = 'room-mixed'; Marker = 'litigation'; Archive = $false; Tag = 'ROOM_EQUIPMENT'; Tier = 2; Confidence = 'Review'; Savings = 156.00; Says = @('is not counted as a removal candidate here -- the litigation hold on this mailbox requires a qualifying Exchange license, which that plan supplies, so it must be retained.', 'CAUTION: this mailbox is on litigation hold, which requires a qualifying Exchange license to stay on the account -- verify which held license entitles the hold and retain that one before removing any license.') }
        @{ Site = 'room-mixed'; Marker = 'ediscovery'; Archive = $false; Tag = 'ROOM_EQUIPMENT'; Tier = 2; Confidence = 'Review'; Savings = 156.00; Says = @('here -- the eDiscovery hold on this mailbox requires a qualifying Exchange license', 'CAUTION: this mailbox is on an eDiscovery hold, which requires a qualifying Exchange license') }
        @{ Site = 'room-mixed'; Marker = 'exclusion'; Archive = $false; Tag = 'ROOM_EQUIPMENT'; Tier = 2; Confidence = 'Review'; Savings = 156.00; Says = @('is not counted as a removal candidate here. The mailbox carries a hold or retention marker that does not establish what is preserved, so that plan is retained until the holds that apply are confirmed.', 'CAUTION: this mailbox carries a hold or retention marker that does not establish what is preserved -- confirm which holds apply, and which held license they need, before removing any license.') }
        @{ Site = 'room-mixed'; Marker = 'none'; Archive = $true; Tag = 'ROOM_EQUIPMENT'; Tier = 2; Confidence = 'High'; Savings = 238.80; Says = @('may be candidates for removal.'); Never = '(?i)hold|active archive' }
        # -- 160, the fallback hold arm --
        @{ Site = 'room-fallback'; Marker = 'litigation'; Archive = $false; Tag = 'ROOM_EQUIPMENT'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('A license removal is not being recommended while the hold is active -- confirm the hold still applies before considering any change.', 'The litigation hold on this mailbox requires a qualifying Exchange Online license, and nothing else on this account supplies one.') }
        @{ Site = 'room-fallback'; Marker = 'retention'; Archive = $false; Tag = 'ROOM_EQUIPMENT'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('The retention policy hold on this mailbox requires a qualifying Exchange Online license') }
        @{ Site = 'room-fallback'; Marker = 'exclusion'; Archive = $false; Tag = 'ROOM_EQUIPMENT'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('A license removal is not being recommended while that marker is unresolved -- confirm which holds apply before considering any change.', 'This mailbox carries a hold or retention marker that does not establish what is preserved, and nothing else on this account supplies the Exchange Online license a hold would need.') }
        # -- 160, the blocked arm --
        @{ Site = 'room-blocked'; Marker = 'litigation'; Archive = $false; Tag = 'ROOM_EQUIPMENT'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('and nothing else on this account supplies one. A license removal is not being recommended while the hold is active -- confirm the hold still applies before considering any change.') }
        @{ Site = 'room-blocked'; Marker = 'exclusion'; Archive = $false; Tag = 'ROOM_EQUIPMENT'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('the Exchange Online license a hold would need. A license removal is not being recommended while that marker is unresolved -- confirm which holds apply before considering any change.') }
        # -- 160, the add-on kept beside its base --
        @{ Site = 'room-pair'; Marker = 'litigation'; Archive = $false; Tag = 'ROOM_EQUIPMENT'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('licenses the litigation hold only together with an Exchange Online plan') }
        @{ Site = 'room-pair'; Marker = 'ediscovery'; Archive = $false; Tag = 'ROOM_EQUIPMENT'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('licenses the eDiscovery hold only together with an Exchange Online plan') }
        @{ Site = 'room-pair'; Marker = 'exclusion'; Archive = $false; Tag = 'ROOM_EQUIPMENT'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('licenses any hold that applies only together with an Exchange Online plan') }
        # -- 210 --
        @{ Site = 'archive-addon'; Marker = 'litigation'; Archive = $false; Tag = 'OVER_LICENSED_ARCHIVE'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('This mailbox is on litigation/in-place hold -- on a Plan 1-tier mailbox the Archiving add-on is the entitlement required to maintain the hold, so removing it does not lift the hold and may leave the license change in an inconsistent or failed state. Retain the add-on while the hold is active; the hold itself must be explicitly reviewed and lifted first if removal is intended.') }
        @{ Site = 'archive-addon'; Marker = 'ediscovery'; Archive = $false; Tag = 'OVER_LICENSED_ARCHIVE'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('This mailbox is on an eDiscovery hold -- on a Plan 1-tier mailbox') }
        @{ Site = 'archive-addon'; Marker = 'exclusion'; Archive = $false; Tag = 'OVER_LICENSED_ARCHIVE'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('This mailbox carries a hold or retention marker that does not establish what is preserved. On a Plan 1-tier mailbox the Archiving add-on is the entitlement a hold depends on, so retain it until the records owner confirms which holds apply.') }
        # -- 256 --
        @{ Site = 'exchange-only'; Marker = 'litigation'; Archive = $false; Tag = 'EXO_ONLY_DOWNGRADE'; Tier = 2; Confidence = 'Medium'; Savings = 393.24; Says = @('Plan 2 is the suggested target because the user has an active litigation hold -- Exchange Online Plan 1 supports neither holds nor archiving and caps at 50 GB.') }
        @{ Site = 'exchange-only'; Marker = 'litigation'; Archive = $true; Tag = 'EXO_ONLY_DOWNGRADE'; Tier = 2; Confidence = 'Medium'; Savings = 393.24; Says = @('because the user has an active litigation hold and an active archive mailbox -- Exchange Online Plan 1') }
        @{ Site = 'exchange-only'; Marker = 'retention'; Archive = $false; Tag = 'EXO_ONLY_DOWNGRADE'; Tier = 2; Confidence = 'Medium'; Savings = 393.24; Says = @('because the user has a retention policy hold -- Exchange Online Plan 1') }
        @{ Site = 'exchange-only'; Marker = 'exclusion'; Archive = $false; Tag = 'EXO_ONLY_DOWNGRADE'; Tier = 2; Confidence = 'Medium'; Savings = 393.24; Says = @('Plan 2 is the suggested target because the user has a hold or retention marker that does not establish what is preserved. Exchange Online Plan 1 supports neither holds nor archiving and caps at 50 GB.') }
        @{ Site = 'exchange-only'; Marker = 'none'; Archive = $true; Tag = 'EXO_ONLY_DOWNGRADE'; Tier = 2; Confidence = 'Medium'; Savings = 393.24; Says = @('because the user has an active archive mailbox -- Exchange Online Plan 1') }
        # -- 265 --
        @{ Site = 'f3'; Marker = 'litigation'; Archive = $false; Tag = 'F3_TO_F1'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('/yr -- shown for comparison only and not booked here: the litigation hold blocks the swap until it is released.') }
        @{ Site = 'f3'; Marker = 'ediscovery'; Archive = $false; Tag = 'F3_TO_F1'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('not booked here: the eDiscovery hold blocks the swap until it is released.') }
        @{ Site = 'f3'; Marker = 'exclusion'; Archive = $false; Tag = 'F3_TO_F1'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('/yr -- shown for comparison only and not booked here while the mailbox carries a hold or retention marker that does not establish what is preserved.') }
        @{ Site = 'f3'; Marker = 'none'; Archive = $true; Tag = 'F3_TO_F1'; Tier = 2; Confidence = 'Review'; Savings = 0; Says = @('An archive mailbox is active.', 'Moving to it is not proposed and no saving is booked.'); Never = '(?i)litigation|retention marker' }
    ) {
        $card = Get-HwCard (Get-HwSiteCards -Site $Site -Marker $Marker -Archive:$Archive) $Tag
        foreach ($sentence in $Says) { $card.Text | Should -Match ([regex]::Escape($sentence)) }
        if ($Marker -eq 'exclusion') { $card.Text | Should -Not -Match $script:hwClaim }
        if ($Marker -eq 'none') { $card.Text | Should -Not -Match 'retention marker|litigation' }
        if ($Never) { $card.Text | Should -Not -Match $Never }
        $card.Tier | Should -Be $Tier
        $card.Confidence | Should -BeExactly $Confidence
        # The table's amounts are doubles; .NET 11 (PowerShell 7.7) keeps a double's binary tail in a decimal comparison.
        $card.Savings | Should -Be (ConvertTo-StableDecimal $Savings)
    }

    It '<Site>: an unread marker renders exactly the exclusion card, and neither exclusion card has a bullet over 40 words about it' -ForEach @(
        @{ Site = 'right-size' }, @{ Site = 'flat-removal' }, @{ Site = 'cold-storage' }, @{ Site = 'frontline' }, @{ Site = 'business-frontline' }
        @{ Site = 'guest' }, @{ Site = 'legacy' }, @{ Site = 'forwarding-external' }, @{ Site = 'forwarding-internal' }, @{ Site = 'unlicensed' }
        @{ Site = 'room-mixed' }, @{ Site = 'room-fallback' }, @{ Site = 'room-blocked' }, @{ Site = 'room-pair' }, @{ Site = 'archive-addon' }
        @{ Site = 'exchange-only' }, @{ Site = 'f3' }
    ) {
        $exclusion = @(Get-HwSiteCards -Site $Site -Marker 'exclusion')
        $ambiguous = @(Get-HwSiteCards -Site $Site -Marker 'ambiguous')
        $exclusion.Count | Should -BeGreaterThan 0
        @($ambiguous | ForEach-Object { "$($_.Tag)|$($_.Tier)|$($_.Confidence)|$($_.Savings)|$($_.Text)" }) |
            Should -BeExactly @($exclusion | ForEach-Object { "$($_.Tag)|$($_.Tier)|$($_.Confidence)|$($_.Savings)|$($_.Text)" })
        $about = 0
        foreach ($card in $exclusion) {
            $card.Text | Should -Not -Match $script:hwClaim
            foreach ($bullet in @(Get-HwBullets $card.Text | Where-Object { $_ -match 'marker' })) {
                $about++
                @($bullet -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "a rendered bullet: $bullet"
            }
        }
        # The three sites whose marker words sit in a callout or in the helper's own CAUTION have no such bullet.
        if ($Site -notin @('flat-removal', 'forwarding-external', 'forwarding-internal')) { $about | Should -BeGreaterThan 0 }
    }

    # 010 words an exclusion and an unread entry differently, so it is not in the equality check above.
    It 'the OneDrive bullet of a disabled account''s <Marker> review card stays within 40 words' -ForEach @(@{ Marker = 'exclusion' }, @{ Marker = 'ambiguous' }) {
        $card = Get-HwCard (Get-HwSiteCards -Site 'disabled' -Marker $Marker) 'DISABLED_ACCOUNT_REVIEW'
        $bullets = @(Get-HwBullets $card.Text | Where-Object { $_ -match 'OneDrive' })
        $bullets.Count | Should -Be 1
        @($bullets[0] -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "a rendered bullet: $($bullets[0])"
    }

    It 'the confirmed litigation seat of <Site> never speaks of a marker' -ForEach @(
        @{ Site = 'right-size' }, @{ Site = 'flat-removal' }, @{ Site = 'cold-storage' }, @{ Site = 'frontline' }, @{ Site = 'business-frontline' }
        @{ Site = 'guest' }, @{ Site = 'legacy' }, @{ Site = 'forwarding-external' }, @{ Site = 'unlicensed' }
        @{ Site = 'room-mixed' }, @{ Site = 'room-fallback' }, @{ Site = 'room-blocked' }, @{ Site = 'room-pair' }, @{ Site = 'archive-addon' }
        @{ Site = 'exchange-only' }, @{ Site = 'f3' }
    ) {
        foreach ($card in @(Get-HwSiteCards -Site $Site -Marker 'litigation')) { $card.Text | Should -Not -Match 'retention marker|that marker|any hold that applies' }
    }

    # 050 names only what blocked. 60000 MB is over the E1 quota.
    It '050 asks for <Target> after a <Marker> marker, archive=<Archive>, mailbox <MailboxMB> MB' -ForEach @(
        @{ Marker = 'none';       Archive = $false; MailboxMB = 60000; Target = 'a target that has room for the primary mailbox' }
        @{ Marker = 'none';       Archive = $true;  MailboxMB = 60000; Target = 'a target that is archive-capable and has room for the primary mailbox' }
        @{ Marker = 'exclusion';  Archive = $true;  MailboxMB = 500;   Target = 'a target that is archive-capable and supports any hold that applies' }
        @{ Marker = 'exclusion';  Archive = $false; MailboxMB = 60000; Target = 'a target that supports any hold that applies and has room for the primary mailbox' }
        @{ Marker = 'ediscovery'; Archive = $false; MailboxMB = 60000; Target = 'a target that is hold-capable and has room for the primary mailbox' }
        @{ Marker = 'ediscovery'; Archive = $true;  MailboxMB = 500;   Target = 'a hold/archive-capable target' }
        @{ Marker = 'litigation'; Archive = $false; MailboxMB = 60000; Target = 'a hold/archive-capable target' }
    ) {
        $card = Get-HwCard (Get-HwSiteCards -Site 'right-size' -Marker $Marker -Archive:$Archive -More @{ MailboxSizeMB = $MailboxMB }) 'NO_ACTIVITY'
        $card.Text | Should -Match ([regex]::Escape("Review whether resolving the blocker(s) first, or $Target (e.g. the current-tier suite), would open a downgrade path."))
        if ($Marker -in @('none', 'exclusion')) { $card.Text | Should -Not -Match 'hold/archive|hold-capable' }
        if ($Marker -eq 'none') { $card.Text | Should -Not -Match '(?i)hold' }
        if (-not $Archive -and $Marker -ne 'litigation') { $card.Text | Should -Not -Match 'archive-capable|hold/archive' }
        $card.Savings | Should -Be 0
        $card.Tier | Should -Be 1
    }

    It '050 beside a Cloud PC prerequisite names <Target> for a <Marker> marker' -ForEach @(
        @{ Marker = 'litigation'; Target = 'a target that is hold/archive-capable and carries the Cloud PC prerequisites' }
        @{ Marker = 'exclusion';  Target = 'a target that supports any hold that applies and carries the Cloud PC prerequisites' }
        @{ Marker = 'none';       Target = 'a target that carries the Cloud PC prerequisites' }
    ) {
        # Microsoft 365 E3: an E5 includes Phone System, and its card waits on the telephone service first (audit finding 32).
        $seat = New-HwSeat $Marker -Skus 'SPE_E3', 'Windows_365_S_2vCPU_4GB_64GB' -Set @{ DaysSinceSignIn = 5; HasAnyActivity = $false }
        $card = Get-HwCard (Get-HwCards '050-NoActivity' $seat) 'NO_ACTIVITY'
        $card.Text | Should -Match ([regex]::Escape("or $Target, would open a downgrade path."))
        $card.Savings | Should -Be 0
    }

    It '081 asks about the archive beside an unestablished marker only where one is provisioned' {
        $with = Get-HwCard (Get-HwSiteCards -Site 'business-frontline' -Marker 'exclusion' -Archive) 'FRONTLINE_DOWNGRADE'
        $with.Text | Should -Match ([regex]::Escape('confirm which holds apply, and whether the archive is still required, before considering any change.'))
        $with.Text | Should -Not -Match 'active archive|the hold '
        $without = Get-HwCard (Get-HwSiteCards -Site 'business-frontline' -Marker 'exclusion') 'FRONTLINE_DOWNGRADE'
        $without.Text | Should -Not -Match 'whether the archive is still required'
        $with.Savings | Should -Be 0
    }

    It '256 names an unestablished marker last, after the archive' {
        $card = Get-HwCard (Get-HwSiteCards -Site 'exchange-only' -Marker 'exclusion' -Archive) 'EXO_ONLY_DOWNGRADE'
        $card.Text | Should -Match ([regex]::Escape('because the user has an active archive mailbox and a hold or retention marker that does not establish what is preserved. Exchange Online Plan 1'))
        $card.Savings | Should -Be 393.24d
    }

    It '160 <Site> with an auto-expanding archive, <Marker>: <First>' -ForEach @(
        @{ Site = 'room-mixed';   Marker = 'litigation'; First = 'here -- the litigation hold and auto-expanding archive on this mailbox requires a qualifying Exchange license' }
        @{ Site = 'room-mixed';   Marker = 'none';       First = 'here -- the auto-expanding archive on this mailbox requires a qualifying Exchange license' }
        @{ Site = 'room-mixed';   Marker = 'exclusion';  First = 'here. The auto-expanding archive on this mailbox requires a qualifying Exchange license, which that plan supplies, so it must be retained. The mailbox also carries a hold or retention marker that does not establish what is preserved.' }
        @{ Site = 'room-blocked'; Marker = 'litigation'; First = 'The litigation hold and auto-expanding archive on this mailbox requires a qualifying Exchange Online license' }
        @{ Site = 'room-blocked'; Marker = 'none';       First = 'The auto-expanding archive on this mailbox requires a qualifying Exchange Online license' }
        @{ Site = 'room-blocked'; Marker = 'exclusion';  First = 'The auto-expanding archive on this mailbox requires a qualifying Exchange Online license, and nothing else on this account supplies one. The mailbox also carries a hold or retention marker that does not establish what is preserved.' }
        @{ Site = 'room-pair';    Marker = 'exclusion';  First = 'licenses the auto-expanding archive and any hold that applies only together with an Exchange Online plan' }
    ) {
        $card = Get-HwCard (Get-HwSiteCards -Site $Site -Marker $Marker -More @{ AutoExpandingArchive = $true }) 'ROOM_EQUIPMENT'
        $card.Text | Should -Match ([regex]::Escape($First))
        if ($Marker -eq 'exclusion') { $card.Text | Should -Not -Match $script:hwClaim }
        $card.Savings | Should -Be $(if ($Site -eq 'room-mixed') { 156.00d } else { 0 })
    }

    It '160 names what a switched-off licence supplies, <Arm>, <Marker>' -ForEach @(
        @{ Arm = 'its archive plan';  Skus = @('SPB');                                       Off = @{ SPB = @('EXCHANGE_S_ARCHIVE_ADDON') };      Marker = 'litigation'; Cause = 'the litigation hold' }
        @{ Arm = 'its archive plan';  Skus = @('SPB');                                       Off = @{ SPB = @('EXCHANGE_S_ARCHIVE_ADDON') };      Marker = 'exclusion';  Cause = 'any hold that applies' }
        @{ Arm = 'its mailbox plan';  Skus = @('ENTERPRISEPACK');                            Off = @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') }; Marker = 'litigation'; Cause = 'the litigation hold' }
        @{ Arm = 'its mailbox plan';  Skus = @('ENTERPRISEPACK');                            Off = @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') }; Marker = 'exclusion';  Cause = 'any hold that applies' }
        @{ Arm = 'the base plan';     Skus = @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON'); Off = @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') }; Marker = 'ediscovery'; Cause = 'the eDiscovery hold' }
        @{ Arm = 'the base plan';     Skus = @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON'); Off = @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') }; Marker = 'exclusion';  Cause = 'any hold that applies' }
    ) {
        $card = Get-HwCard (Get-HwOffRoom -Marker $Marker -Skus $Skus -Off $Off) 'ROOM_EQUIPMENT'
        $card.Text | Should -Match ([regex]::Escape("back on is what licenses $Cause."))
        if ($Marker -eq 'exclusion') { $card.Text | Should -Not -Match $script:hwClaim }
        $card.Savings | Should -Be 0
    }
}

Describe 'A card that tells the operator what to confirm asks about more than a litigation hold' {
    # Scenario 080's, 255's and 260's conditions are pinned beside their own fixtures; this is 081's, on a run without Exchange Online
    # or the Apps usage report. The sentence that says what could not be verified is not part of this change.
    It 'the Business-to-Frontline condition of an unread mailbox names holds and retention policies' {
        $tenant = New-HwTenant; $tenant.ExoConnected = $false; $tenant.ExoDataPopulated = $false
        $tenant.AvailableData = @($tenant.AvailableData | Where-Object { $_ -ne 'M365AppUsageData' })
        $ctx = New-HwSeat 'none' -Skus @('O365_BUSINESS_ESSENTIALS') -Set @{ MailboxType = ''; MailboxSizeMB = 1; TeamsUsesWeb = $true; HasAnyActivity = $true }
        $card = Get-HwCard (Get-HwCards '081-BusinessToFrontline' $ctx $tenant) 'FRONTLINE_DOWNGRADE'
        $card.Savings | Should -Be 0
        $card.Confidence | Should -BeExactly 'Review'
        $card.Text | Should -Match 'If desktop apps are confirmed unused and no hold, retention policy or active archive applies'
        $card.Text | Should -Not -Match 'no litigation hold or active archive applies'
    }
}

# Third follow-up (owner, 2026-11-29): where a mailbox was not read, nothing about any hold was read, and the operator's own check is
# the only safeguard -- so the note asks about every hold and retention policy, not a litigation hold and an archive.
Describe 'A run that did not read a mailbox asks about every hold and retention policy' {
    BeforeAll {
        Import-Module (Join-Path $script:hwRoot 'modules\RemediationEngine.psm1') -Force -DisableNameChecking
        $script:hwPlanActions = Import-RemediationActions -Path (Join-Path $script:hwRoot 'remediation\RemediationActions.json')

        function script:Get-HwUnreadCards {
            param([string]$Site)
            $row = [PSCustomObject]@{ 'User Principal Name' = $script:hwUpn }
            $tenant = New-HwTenant; $tenant.ExoConnected = $false; $tenant.ExoDataPopulated = $false
            $set = @{ MailboxType = '' }
            $skus = @('SPE_E3')
            switch ($Site) {
                'legacy'        { $file = '130-LegacyServiceAccount'; $set += @{ EmailApp = [PSCustomObject]@{ 'POP3 App' = 'True' }; EmailClientsStr = 'POP3'; EmailSend = 50; EmailReceive = 100; EmailTotal = 150; EmailIntensity = 'Low'; HasAnyActivity = $true; Mailbox = $row; Email = $row } }
                'no-activity'   { $file = '050-NoActivity'; $set += @{ DaysSinceSignIn = 5; HasAnyActivity = $false } }
                'frontline'     { $file = '081-BusinessToFrontline'; $skus = @('O365_BUSINESS_ESSENTIALS'); $set += @{ MailboxSizeMB = 1; UsesWeb = $true; M365App = $row; HasAnyActivity = $true } }
                'shelfware'     { $file = '275-StandaloneExoShelfware'; $skus = @('EXCHANGESTANDARD'); $set += @{ HasAnyActivity = $false; Email = $row } }
                'cross-archive' { $file = '275-StandaloneExoShelfware'; $skus = @('EXCHANGESTANDARD'); $set += @{ HasAnyActivity = $false; Email = $row; HasCrossPremisesArchive = $true; MailboxLocation = 'OnPremises' } }
                default         { throw "unknown unread site $Site" }
            }
            @(Get-HwCards $file (New-HwSeat 'none' -Skus $skus -Set $set) $tenant | Where-Object { $_.Text -match 'could not be verified' })
        }
    }

    It 'the <Site> note says "<Says>"' -ForEach @(
        @{ Site = 'legacy'; Says = 'Hold and auto-expanding archive state could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold, retention policy or auto-expanding archive applies before downgrading.' }
        @{ Site = 'no-activity'; Says = 'Hold status could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold or retention policy applies before downgrading.' }
        @{ Site = 'frontline'; Says = 'Hold and archive state could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold, retention policy or active archive applies before considering a downgrade.' }
        @{ Site = 'shelfware'; Says = 'so hold and archive status could not be verified -- confirm no hold, retention policy or active archive applies before removing the license.' }
        @{ Site = 'cross-archive'; Says = 'The cross-premises archive is known to be active, but hold status and any additional archive state could not be verified.' }
    ) {
        $cards = @(Get-HwUnreadCards $Site)
        $cards.Count | Should -Be 1
        $cards[0].Text | Should -Match ([regex]::Escape($Says))
        $cards[0].Text | Should -Not -Match '(?i)litigation|confirm neither|confirm no hold applies'
    }

    # The class, over every sentence the scenarios and Helpers can print for an unread mailbox: not only the sites seated above.
    It 'no note of an unread mailbox narrows what was not read, or what to confirm, to a litigation hold' {
        $files = @(Get-ChildItem (Join-Path $script:hwRoot 'scenarios') -Filter *.ps1) + @(Get-Item (Join-Path $script:hwRoot 'modules\Helpers.psm1'))
        $notes = foreach ($file in $files) {
            $tokens = $null; $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
            $strings = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] -or $n -is [System.Management.Automation.Language.ExpandableStringExpressionAst] }, $true)
            foreach ($s in $strings) {
                if ("$($s.Value)" -match 'data is not available for this account|hold state cannot be read from Microsoft 365|cross-premises archive is known to be active') {
                    [PSCustomObject]@{ Where = "$($file.Name):$($s.Extent.StartLineNumber)"; Text = "$($s.Value)" }
                }
            }
        }
        $notes = @($notes)
        $notes.Count | Should -BeGreaterOrEqual 31 -Because 'an empty or shrunken selection would pass every check below'
        $narrow = '(?i)litigation hold (status|state|and )|confirm neither|confirm no hold applies|if either applies|not on hold before|active holds exist'
        @($notes | Where-Object { $_.Text -match $narrow } | ForEach-Object { $_.Where }) -join ', ' | Should -BeNullOrEmpty
        # A note that says what to check names retention policies with it.
        $asks = @($notes | Where-Object { $_.Text -match 'confirm no hold|if any applies|Review whether a hold' })
        $asks.Count | Should -BeGreaterOrEqual 25
        @($asks | Where-Object { $_.Text -notmatch 'retention' } | ForEach-Object { $_.Where }) -join ', ' | Should -BeNullOrEmpty
    }

    # The plan swaps "already verified by the audit" on the words the assessment itself prints; the card is the real scenario's.
    It 'the remediation plan does not call the <Site> account verified' -ForEach @(@{ Site = 'shelfware' }, @{ Site = 'cross-archive' }) {
        $card = @(Get-HwUnreadCards $Site)[0]
        $userRow = [PSCustomObject]@{
            'User Principal Name' = $script:hwUpn; 'Display Name' = 'user'; 'Department' = 'IT'; 'All Tags' = $card.Tag
            'Estimated Annual Savings (EUR)' = '0'; 'Estimated Compliance Cost (EUR)' = '0'; 'Missing Data Sources' = ''; 'Assessment' = $card.Text
        }
        $plan = Build-RemediationPlan -UserRows @($userRow) -ActionData $script:hwPlanActions -Config @{ HourlyRateEUR = [decimal]125 }
        $package = @($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Tags -contains 'EXO_SHELFWARE' })
        $package.Count | Should -Be 1
        ($package[0].Prerequisites -join ' | ') | Should -Match 'could not be verified by the audit'
        ($package[0].Prerequisites -join ' | ') | Should -Not -Match 'already verified by the audit'
    }
}

Describe 'The replacement plan reason (Get-MailboxReplacementPlan)' {
    BeforeAll {
        function script:Get-HwPlanLeg {
            param([string]$Marker, $SizeMB, [string[]]$Missing = @())
            $ctx = New-HwSeat $Marker -Set @{ MailboxSizeMB = $SizeMB; MissingDataSources = [string[]]$Missing }
            Get-MailboxReplacementPlan -Ctx $ctx -Skus @('SPE_E3') -SkuData $script:hwSku
        }
    }

    It '<Shape>, <Marker>' -ForEach @(
        @{ Shape = 'a measured primary mailbox'; Marker = 'litigation'; SizeMB = 1500; Reason = 'Expanded archive rights are priced because the mailbox is on litigation hold, which native Plan 1 and Kiosk do not support.' }
        @{ Shape = 'a measured primary mailbox'; Marker = 'ediscovery'; SizeMB = 1500; Reason = 'Expanded archive rights are priced because the mailbox is on an eDiscovery hold, which native Plan 1 and Kiosk do not support.' }
        @{ Shape = 'a measured primary mailbox'; Marker = 'retention';  SizeMB = 1500; Reason = 'Expanded archive rights are priced because the mailbox is on a retention policy hold, which native Plan 1 and Kiosk do not support.' }
        @{ Shape = 'a measured primary mailbox'; Marker = 'exclusion';  SizeMB = 1500; Reason = "Expanded archive rights are priced because the mailbox's hold or retention marker is unresolved." }
        @{ Shape = 'a primary mailbox over the gate'; Marker = 'litigation'; SizeMB = 48000; Reason = 'Exchange Online Plan 2 is priced because the mailbox is on litigation hold and its primary size does not confirm a Plan 1 fit.' }
        @{ Shape = 'a primary mailbox over the gate'; Marker = 'ediscovery'; SizeMB = 48000; Reason = 'Exchange Online Plan 2 is priced because the mailbox is on an eDiscovery hold and its size does not confirm a Plan 1 fit.' }
        @{ Shape = 'a primary mailbox over the gate'; Marker = 'retention';  SizeMB = 48000; Reason = 'Exchange Online Plan 2 is priced because the mailbox is on a retention policy hold and its size does not confirm a Plan 1 fit.' }
        @{ Shape = 'a primary mailbox over the gate'; Marker = 'exclusion';  SizeMB = 48000; Reason = "Exchange Online Plan 2 is priced because the mailbox's hold or retention marker is unresolved and a Plan 1 fit is unconfirmed." }
    ) {
        $leg = Get-HwPlanLeg -Marker $Marker -SizeMB $SizeMB
        $leg.Reason | Should -BeExactly $Reason
        @($leg.Reason -split '\s+').Count | Should -BeLessOrEqual 25
        $confirmed = Get-HwPlanLeg -Marker 'litigation' -SizeMB $SizeMB
        $leg.Sku | Should -BeExactly $confirmed.Sku -Because 'the words never move the plan'
        $leg.MonthlyCost | Should -Be $confirmed.MonthlyCost
    }
}

Describe 'The remediation plan names the hold the CSV cell shows' {
    BeforeAll {
        $script:hwFacts = @{
            LITIGATION_HOLD     = 'a litigation hold is set on the mailbox'
            EDISCOVERY_HOLD     = 'an eDiscovery hold is set on the mailbox'
            RETENTION_HOLD      = 'a retention policy hold is set on the mailbox'
            HOLD_EXCLUSION_ONLY = 'the mailbox carries a policy exclusion marker, which does not show that anything is preserved'
            HOLD_UNESTABLISHED  = 'the mailbox carries a hold or retention marker that does not establish what is preserved'
            ARCHIVE_PRESENT     = 'an archive mailbox is present'
        }
        $script:hwSuffix = ' -- sub-E3 downgrade blocked, keep current and review'
        # A fully measured account row, so the hold marker and the archive are the only things that can block it.
        function script:Get-HwTier {
            param([hashtable]$Cells = @{}, [switch]$NoEvidenceColumn, [string]$Current = 'E3')
            $row = [ordered]@{
                'Uses Desktop Apps' = 'No'; 'Mailbox Size (MB)' = '1229'; 'Litigation Hold' = 'True'; 'Mailbox Hold Evidence' = ''
                'Has Archive Mailbox' = 'False'; 'Archive Status' = ''
                'Teams: Team Chat' = '0'; 'Teams: Private Chat' = '0'; 'Teams: Calls' = '0'; 'Teams: Meetings' = '0'; 'Teams: Meetings Organized' = '0'; 'Teams Platforms' = 'Web'
                'Exchange: Sent' = '4'; 'Exchange: Received' = '30'; 'OneDrive: Files' = '0'; 'OneDrive: Synced' = '0'; 'OneDrive: Shared' = '0'
                'SharePoint: Files' = '0'; 'SharePoint: Shared' = '0'; 'SharePoint: Pages' = '0'; 'Assigned Licenses' = 'SPE_E3'; 'Risk-based CA Policies' = ''; 'Missing Data Sources' = ''
            }
            foreach ($k in $Cells.Keys) { $row[$k] = $Cells[$k] }
            if ($NoEvidenceColumn) { $row.Remove('Mailbox Hold Evidence') }
            InModuleScope TargetLicense -Parameters @{ R = [PSCustomObject]$row; S = $script:hwSku; C = $Current } {
                param($R, $S, $C)
                Get-UsageBaseTier -UserRow $R -CurrentTier $C -SkuData $S -CurrentBaseSku 'SPE_E3'
            }
        }
        $script:hwHoldCodes = @($script:hwFacts.Keys) + 'HOLD_OR_ARCHIVE'
    }

    It 'cell [<Cell>] blocks with <Code>' -ForEach @(
        @{ Cell = 'Confirmed: litigation hold';                                         Code = 'LITIGATION_HOLD' }
        @{ Cell = 'Confirmed: litigation hold, eDiscovery hold, retention policy hold'; Code = 'LITIGATION_HOLD' }
        @{ Cell = 'Confirmed: eDiscovery hold';                                         Code = 'EDISCOVERY_HOLD' }
        @{ Cell = 'Confirmed: eDiscovery hold, retention policy hold';                  Code = 'EDISCOVERY_HOLD' }
        @{ Cell = 'Confirmed: retention policy hold';                                   Code = 'RETENTION_HOLD' }
        @{ Cell = 'Policy exclusion only';                                              Code = 'HOLD_EXCLUSION_ONLY' }
        @{ Cell = 'Not established';                                                    Code = 'HOLD_UNESTABLISHED' }
        @{ Cell = '';                                                                   Code = 'HOLD_UNESTABLISHED' }
        @{ Cell = 'No marker';                                                          Code = 'HOLD_UNESTABLISHED' }
        @{ Cell = 'Confirmed: ';                                                        Code = 'HOLD_UNESTABLISHED' }
        @{ Cell = 'Confirmed: legal hold';                                              Code = 'HOLD_UNESTABLISHED' }
        @{ Cell = 'Confirmed: litigation hold, legal hold';                             Code = 'HOLD_UNESTABLISHED' }
        @{ Cell = 'Confirmed: Litigation Hold';                                         Code = 'HOLD_UNESTABLISHED' }
        @{ Cell = 'confirmed: litigation hold';                                         Code = 'HOLD_UNESTABLISHED' }
        @{ Cell = 'policy exclusion only';                                              Code = 'HOLD_UNESTABLISHED' }
        @{ Cell = 'Policy exclusion only, Confirmed: litigation hold';                  Code = 'HOLD_UNESTABLISHED' }
        @{ Cell = "Confirmed: litigation hold`n";                                       Code = 'HOLD_UNESTABLISHED' }
    ) {
        $u = Get-HwTier @{ 'Mailbox Hold Evidence' = $Cell }
        $u.Blocked | Should -BeTrue
        $u.Tier | Should -BeExactly 'E3'
        @($u.BlockCodes | Where-Object { $_ -in $script:hwHoldCodes }) | Should -BeExactly @($Code)
        $u.BlockReason | Should -BeExactly "$($script:hwFacts[$Code])$($script:hwSuffix)"
    }

    It 'an older export without the column is unestablished' {
        $u = Get-HwTier -NoEvidenceColumn
        @($u.BlockCodes) | Should -BeExactly @('HOLD_UNESTABLISHED')
        $u.BlockReason | Should -BeExactly "$($script:hwFacts.HOLD_UNESTABLISHED)$($script:hwSuffix)"
    }

    It 'the exclusion note names neither a litigation hold nor an archive' {
        (Get-HwTier @{ 'Mailbox Hold Evidence' = 'Policy exclusion only' }).BlockReason | Should -Not -Match '(?i)litigation|archive'
    }

    It 'an archive without a marker is ARCHIVE_PRESENT alone, through <Column>' -ForEach @(
        @{ Column = 'Has Archive Mailbox'; Value = 'True' }
        @{ Column = 'Archive Status';      Value = 'Active' }
    ) {
        $u = Get-HwTier @{ 'Litigation Hold' = 'False'; 'Mailbox Hold Evidence' = 'No marker'; $Column = $Value }
        $u.Blocked | Should -BeTrue
        @($u.BlockCodes) | Should -BeExactly @('ARCHIVE_PRESENT')
        $u.BlockReason | Should -BeExactly "an archive mailbox is present$($script:hwSuffix)"
    }

    It 'a marker beside an archive emits both codes and one note that ends once' {
        $u = Get-HwTier @{ 'Mailbox Hold Evidence' = 'Confirmed: eDiscovery hold'; 'Has Archive Mailbox' = 'True' }
        @($u.BlockCodes) | Should -BeExactly @('EDISCOVERY_HOLD', 'ARCHIVE_PRESENT')
        $u.BlockReason | Should -BeExactly "an eDiscovery hold is set on the mailbox; an archive mailbox is present$($script:hwSuffix)"
        ([regex]::Matches($u.BlockReason, 'sub-E3 downgrade blocked')).Count | Should -Be 1
    }

    It 'a Confirmed cell beside a false flag invents no hold and no block' {
        $u = Get-HwTier @{ 'Litigation Hold' = 'False'; 'Mailbox Hold Evidence' = 'Confirmed: litigation hold' }
        $u.Blocked | Should -BeFalse
        @($u.BlockCodes | Where-Object { $_ -in $script:hwHoldCodes }).Count | Should -Be 0
        $u.BlockReason | Should -Not -Match '(?i)hold'
        $archived = Get-HwTier @{ 'Litigation Hold' = 'False'; 'Mailbox Hold Evidence' = 'Confirmed: litigation hold'; 'Has Archive Mailbox' = 'True' }
        @($archived.BlockCodes) | Should -BeExactly @('ARCHIVE_PRESENT')
    }

    It 'a candidate that is not a hold-blocked rung emits no hold code' {
        $u = Get-HwTier @{ 'Mailbox Hold Evidence' = 'Confirmed: litigation hold'; 'Uses Desktop Apps' = 'Yes' }
        $u.Tier | Should -BeExactly 'E3'
        @($u.BlockCodes | Where-Object { $_ -in $script:hwHoldCodes }).Count | Should -Be 0
    }

    It 'a <Marker> mailbox reaches <Code> through the CSV the audit writes' -ForEach @(
        @{ Marker = 'litigation'; Code = 'LITIGATION_HOLD' }
        @{ Marker = 'ediscovery'; Code = 'EDISCOVERY_HOLD' }
        @{ Marker = 'retention';  Code = 'RETENTION_HOLD' }
        @{ Marker = 'exclusion';  Code = 'HOLD_EXCLUSION_ONLY' }
        @{ Marker = 'ambiguous';  Code = 'HOLD_UNESTABLISHED' }
    ) {
        $row = Build-UserRow -Context (New-HwSeat $Marker) -Recommendations @() -PrimaryCategory 'No Findings' -SkuInventoryData @{}
        $path = Export-LicenseOptimizationCsv -Rows @($row) -OutputFolder (Join-Path $TestDrive "hw-plan-$Marker") -Timestamp '20990101_000000'
        $imported = @(Import-Csv -LiteralPath $path)[0]
        $u = Get-HwTier @{ 'Litigation Hold' = $imported.'Litigation Hold'; 'Mailbox Hold Evidence' = $imported.'Mailbox Hold Evidence' }
        @($u.BlockCodes) | Should -BeExactly @($Code)
    }

    It 'the page prints each code in the note''s own words: an exclusion names no litigation hold and no archive' -Skip:(-not $script:hwHasNode) {
        $page = Get-Content -LiteralPath (Join-Path $script:hwRoot 'postprocess\M365-RemediationPlan.ps1') -Raw -Encoding UTF8
        $function = [regex]::Match($page, 'function rsBlockCodeProse\([\s\S]*?\r?\n\}')
        $function.Success | Should -BeTrue
        $cases = [ordered]@{
            exclusion = @((Get-HwTier @{ 'Mailbox Hold Evidence' = 'Policy exclusion only' }).BlockCodes)
            confirmed = @((Get-HwTier @{ 'Mailbox Hold Evidence' = 'Confirmed: litigation hold' }).BlockCodes)
            archive   = @((Get-HwTier @{ 'Litigation Hold' = 'False'; 'Has Archive Mailbox' = 'True' }).BlockCodes)
            all       = @($script:hwFacts.Keys | Sort-Object)
        }
        $js = $function.Value + "`nvar cases = $($cases | ConvertTo-Json -Compress -Depth 4);`nvar out = {};`nObject.keys(cases).forEach(function (k) { out[k] = [].concat(cases[k]).map(rsBlockCodeProse); });`nconsole.log(JSON.stringify(out));"
        $script = Join-Path $TestDrive 'block-prose.js'
        [System.IO.File]::WriteAllText($script, $js, [System.Text.UTF8Encoding]::new($false))
        $out = (& node $script | Out-String)
        $LASTEXITCODE | Should -Be 0
        $prose = $out | ConvertFrom-Json
        @($prose.exclusion) | Should -BeExactly @($script:hwFacts.HOLD_EXCLUSION_ONLY)
        ($prose.exclusion -join '; ') | Should -Not -Match '(?i)litigation|archive'
        @($prose.confirmed) | Should -BeExactly @('a litigation hold is set on the mailbox')
        @($prose.archive) | Should -BeExactly @('an archive mailbox is present')
        @($prose.all) | Should -BeExactly @($script:hwFacts.Keys | Sort-Object | ForEach-Object { $script:hwFacts[$_] })
    }
}

Describe 'Static texts that cover any marked account' {
    BeforeAll {
        $script:hwActions = (Get-Content -LiteralPath (Join-Path $script:hwRoot 'remediation\RemediationActions.json') -Raw | ConvertFrom-Json).Actions
        $script:hwHeatmap = Get-Content -LiteralPath (Join-Path $script:hwRoot 'postprocess\M365-Heatmap.ps1') -Raw -Encoding UTF8
    }

    It 'the <Tag> prerequisite speaks of <Words>' -ForEach @(
        @{ Tag = 'SHARED_MAILBOX';     Words = 'mailboxes with a hold or retention marker are reported separately in their per-user assessment and must retain the license' }
        @{ Tag = 'NEVER_SIGNED_IN';    Words = 'accounts with a hold or retention marker are demoted to Review' }
        @{ Tag = 'DORMANT';            Words = 'users with a hold or retention marker in this package are flagged Review-confidence in their assessment and should retain the license' }
        @{ Tag = 'NO_ACTIVITY';        Words = 'users with a hold or retention marker in this package are flagged Review-confidence in their assessment and should retain the license' }
        @{ Tag = 'AUTOMATION_ACCOUNT'; Words = 'accounts with a hold or retention marker are flagged Review-confidence in their assessment' }
        @{ Tag = 'DORMANT_ADMIN';      Words = 'admins with a hold or retention marker are flagged Review-confidence in their assessment' }
        @{ Tag = 'EXO_SHELFWARE';      Words = 'mailboxes with a hold or retention marker are excluded from this package' }
    ) {
        $prerequisites = @($script:hwActions.$Tag.Prerequisites) -join ' | '
        $prerequisites | Should -Match ([regex]::Escape($Words))
        $prerequisites | Should -Match '\(already verified by the audit' -Because 'the unverified-Exchange swap keys on this parenthetical'
    }

    It 'no remediation action calls a marked account hold-bound' {
        ($script:hwActions | ConvertTo-Json -Depth 6) | Should -Not -Match 'hold-bound'
    }

    # Second follow-up (owner, 2026-11-29): the audit acts on ANY hold or retention marker, so a check that names a litigation hold alone
    # asks for less than the audit did. A package with no marked member says none was found; the others say what a marker stops, as a
    # condition: a prerequisite that only names the markers reads as asking for them.
    It 'the <Tag> prerequisite reads "<Words>"' -ForEach @(
        @{ Tag = 'DISABLED_ACCOUNT';        Words = 'No hold or retention marker on the mailbox (already verified by the audit)' }
        @{ Tag = 'SHARED_MBX_CANDIDATE';    Words = 'No hold or retention marker on the mailbox (already verified by the audit)' }
        @{ Tag = 'SHARED_MAILBOX';          Words = 'No hold or retention marker on the mailbox (already verified by the audit -- ' }
        @{ Tag = 'EXO_SHELFWARE';           Words = 'No hold or retention marker on the mailbox (already verified by the audit -- ' }
        @{ Tag = 'NEVER_SIGNED_IN';         Words = 'No license removal where the mailbox carries a hold or retention marker (already verified by the audit for accounts where Exchange Online data was collected; ' }
        @{ Tag = 'DORMANT';                 Words = 'No license removal where the mailbox carries a hold or retention marker (already verified by the audit -- ' }
        @{ Tag = 'NO_ACTIVITY';             Words = 'No license removal or downgrade where the mailbox carries a hold or retention marker (already verified by the audit -- ' }
        @{ Tag = 'AUTOMATION_ACCOUNT';      Words = 'No license removal where the mailbox carries a hold or retention marker (already verified by the audit -- ' }
        @{ Tag = 'DORMANT_ADMIN';           Words = 'No license removal where the mailbox carries a hold or retention marker (already verified by the audit -- ' }
        @{ Tag = 'DISABLED_ACCOUNT_REVIEW'; Words = 'Check holds and retention policies per mailbox (EXO was not connected during the audit)' }
        @{ Tag = 'FRONTLINE_DOWNGRADE';     Words = 'No hold or retention policy and no active archive mailbox' }
        @{ Tag = 'EXO_ONLY_DOWNGRADE';      Words = "No Conditional Access / MDO / hold or retention dependency the target plan can't cover" }
    ) {
        $found = @($script:hwActions.$Tag.Prerequisites | Where-Object { $_.StartsWith($Words) })
        $found.Count | Should -Be 1
        # The unverified-Exchange swap replaces one parenthetical, and stops at the first closing bracket.
        if ($Words -match 'already verified') { $found[0] | Should -Match '\(already verified by the audit[^()]*\)' }
    }

    It 'the <Tag> steps ask about every hold and retention policy' -ForEach @(
        @{ Tag = 'NEVER_SIGNED_IN'; Words = 'verify that no hold or retention policy applies;' }
        @{ Tag = 'DORMANT'; Words = 'verify that no hold or retention policy applies;' }
        @{ Tag = 'NO_ACTIVITY'; Words = 'verify that no hold or retention policy applies;' }
        @{ Tag = 'AUTOMATION_ACCOUNT'; Words = 'verify that no hold or retention policy applies;' }
        @{ Tag = 'DORMANT_ADMIN'; Words = 'verify that no hold or retention policy applies;' }
        @{ Tag = 'EXO_SHELFWARE'; Words = 'verify that no hold or retention policy applies and there is no active archive;' }
        @{ Tag = 'DISABLED_ACCOUNT_REVIEW'; Words = 'Verify hold and retention status; remove license where no hold or retention policy applies' }
    ) {
        $script:hwActions.$Tag.Steps | Should -Match ([regex]::Escape($Words))
    }

    It 'no remediation action narrows a check to a litigation hold' {
        ($script:hwActions | ConvertTo-Json -Depth 6) | Should -Not -Match '(?i)litigation'
    }

    It 'the legacy service account guide asks about holds and retention policies, and says of each target only what it said before' {
        $entry = [regex]::Match($script:hwHeatmap, "(?m)^\s*'Legacy Service Account':'.*$")
        $entry.Success | Should -BeTrue
        $entry.Value | Should -Match ([regex]::Escape('review holds and retention policies, the archive and the mailbox size first, since not every target supports a litigation hold, an archive or a large mailbox.'))
        $entry.Value | Should -Not -Match 'review litigation hold'
    }

    It 'the disabled-accounts guide asks about every hold and retention policy' {
        $entry = [regex]::Match($script:hwHeatmap, "(?m)^\s*'Disabled Accounts':'.*$")
        $entry.Success | Should -BeTrue
        $entry.Value | Should -Match ([regex]::Escape('If no hold or retention policy applies, the license can typically be removed to reduce costs. Warning: User mailboxes on litigation hold do NOT auto-convert'))
        $entry.Value | Should -Not -Match 'If no litigation hold'
    }

    It 'the dashboard guide says <Words> for <Category>' -ForEach @(
        @{ Category = 'Expensive Cold Storage'; Words = 'License retained only for an archive or a hold or retention marker with no user activity. A lower-cost SKU may be sufficient for what has to be retained.' }
        @{ Category = 'Inactive Hold';          Words = 'Disabled account is on a hold that preserves content. Removing the license alone is not safe' }
    ) {
        $entry = [regex]::Match($script:hwHeatmap, "(?m)^\s*'$([regex]::Escape($Category))':'.*$")
        $entry.Success | Should -BeTrue
        $entry.Value | Should -Match ([regex]::Escape($Words))
        $entry.Value | Should -Not -Match 'litigation hold'
    }
}
