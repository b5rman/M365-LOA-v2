using module ..\modules\Classes.psm1

# Audit finding 32: 090, 091 and 256 (and 130, 135 and 271 behind them) must not take Teams or Phone System away from an account
# whose telephone service needs it. Synthetic contoso seats only. The gate is tested alone, then each card, then the whole
# scenario set through the row, a CSV round trip and the remediation engine.

BeforeAll {
    foreach ($module in 'Helpers', 'ScenarioEngine', 'UserContext', 'OutputWriter', 'TagDisplay', 'TargetLicense', 'RemediationEngine') {
        Import-Module "$PSScriptRoot\..\modules\$module.psm1" -Force -DisableNameChecking
    }
    $script:tpRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:tpCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
    [System.Threading.Thread]::CurrentThread.CurrentCulture = [cultureinfo]::InvariantCulture
    $script:tpSku = Initialize-SkuData -ScriptRoot $script:tpRoot -WarningAction SilentlyContinue 6>$null
    $script:tpActions = Import-RemediationActions -Path (Join-Path $script:tpRoot 'remediation\RemediationActions.json')
    $script:tpScenarios = @(Import-Scenarios -Path (Join-Path $script:tpRoot 'scenarios'))
    if ($script:tpScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:tpScenarios.Count)" }
    $script:tpUpn = 'seat@contoso.com'
    $script:tpMoney = 'Estimated Annual Savings (EUR)'
    $script:tpSentence = 'No PSTN or Direct Routing calls were recorded during the period checked, so before switching verify that no assigned telephone number or operational phone service depends on Teams.'
    $script:tpEea = 'Microsoft_Teams_EEA_New'
    $script:tpE5Nt = 'Microsoft_365_E5_(no_Teams)'

    # The call log of one seat. zero = both logs complete, no call.
    function script:Set-TpLog {
        param([hashtable]$Tenant, [string]$Log)
        $tokens = [System.Collections.Generic.List[string]]::new()
        foreach ($token in @($Tenant.AvailableData)) { if ($token -and $token -ne 'PstnData') { $tokens.Add($token) } }
        if ($Log -ne 'none') { $tokens.Add('PstnData') }
        $Tenant.AvailableData = [string[]]$tokens.ToArray()
        if ($Log -eq 'none') { return }
        $calls = @{ Domestic = 0; International = 0; Unknown = 0; Total = 0; Conference = 0; DirectRouting = 0 }
        $Tenant.PstnCallProfile = @{ $script:tpUpn = $calls }
        $Tenant.PstnDataComplete = $true; $Tenant.PstnDirectRoutingLoaded = $true; $Tenant.PstnDirectRoutingComplete = $true; $Tenant.PstnWindowDays = 90
        switch ($Log) {
            'zero'        { }
            'pstn'        { $calls.Domestic = 3; $calls.Total = 3 }
            'dr'          { $calls.DirectRouting = 3 }
            'conference'  { $calls.Conference = 1; $calls.Total = 1 }
            'pstnCut'     { $calls.Domestic = 3; $calls.Total = 3; $Tenant.PstnDataComplete = $false }
            'drCut'       { $calls.DirectRouting = 3; $Tenant.PstnDirectRoutingComplete = $false }
            'zeroCpCut'   { $Tenant.PstnDataComplete = $false }
            'zeroDrOff'   { $Tenant.PstnDirectRoutingLoaded = $false }
            'zeroDrCut'   { $Tenant.PstnDirectRoutingComplete = $false }
            'cpNull'      { $Tenant.PstnDataComplete = $null }
            'cpAbsent'    { $Tenant.Remove('PstnDataComplete') }
            'drOffAbsent' { $Tenant.Remove('PstnDirectRoutingLoaded') }
            'drNull'      { $Tenant.PstnDirectRoutingComplete = $null }
            'drAbsent'    { $Tenant.Remove('PstnDirectRoutingComplete') }
            'noEntry'     { $Tenant.PstnCallProfile = @{} }
            default       { throw "unknown log state $Log" }
        }
    }
    function script:New-TpPrior {
        param([string]$Tag, [decimal]$Savings, [string[]]$Flagged = @(), [hashtable]$Metadata = @{})
        $rec = [Recommendation]::new(); $rec.Tag = $Tag; $rec.Savings = $Savings; $rec.Tier = 2; $rec.Confidence = 'High'; $rec.Text = 'prior'
        $rec.Metadata = $Metadata
        if ($Flagged.Count) { $rec.Metadata['FlaggedSkus'] = [string[]]$Flagged }
        return $rec
    }
    function script:Get-TpGate {
        param([string[]]$Skus, [string[]]$Removed, [string[]]$Targets = @(), [string]$Log = 'zero', [hashtable]$Off = @{}, [switch]$NoLicenseMap, [switch]$NoPlanMap, [hashtable]$Prior = @{})
        $ctx = [UserContext]::new(); $ctx.UPN = $script:tpUpn; $ctx.SkuList = $Skus
        $tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:tpSku; AvailableData = [string[]]@('ActivityData') }
        if (-not $NoPlanMap) { $tenant.UserDisabledPlansMap = @{} }
        if (-not $NoLicenseMap) { $tenant.UserLicenseOffTokensMap = $(if ($Off.Count) { @{ $script:tpUpn = $Off } } else { @{} }) }
        Set-TpLog -Tenant $tenant -Log $Log
        return Get-LoaTeamsPhoneGate -Ctx $ctx -Tenant $tenant -PriorResults $Prior -RemovedSkus $Removed -TargetSkus $Targets
    }

    # One seat as the audit builds it: an active member with mail and no Teams activity.
    function script:New-TpSeat {
        param([string[]]$Skus, [string]$Log = 'zero', [switch]$Quiet, [switch]$Pop3, [switch]$Forward, [switch]$Internal, [hashtable]$Off = @{})
        $now = [datetime]::new(2026, 11, 21, 0, 0, 0, [System.DateTimeKind]::Utc)
        $upn = $script:tpUpn
        $signIn = $now.AddDays(-20).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $inventory = @{
            LkpUserObj = @{ $upn = [pscustomobject]@{ DisplayName = $upn; Department = 'Sales'; UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = '2020-01-15T00:00:00Z' } }
            UserLicenseMap = @{ $upn = ($Skus -join '; ') }; UserDisabledPlansMap = @{ $upn = @($Off.Values | ForEach-Object { $_ }) }; SignInDataLoaded = $true
            LkpSignIn = @{ $upn = @{ lastSignInDateTime = $signIn; lastNonInteractiveSignInDateTime = $signIn } }
            LkpMailboxType = @{ $upn = 'UserMailbox' }; LkpLitigationHold = @{}; LkpArchiveStatus = @{}; LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpRecipientType = @{}; RecipientSweepLoaded = $true; LkpArchiveSizeMB = @{}; LkpCrossPremisesArchive = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        # A forward that only receives: one that sends is held on that (audit finding 29).
        $mail = if ($Forward) { @(0, 2, 0) } elseif ($Quiet) { @(0, 0, 0) } else { @(40, 300, 200) }
        $lookups = @{
            ActiveUser = @{ $upn = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' } }
            Email = @{ $upn = [pscustomobject]@{ 'Send Count' = $mail[0]; 'Receive Count' = $mail[1]; 'Read Count' = $mail[2] } }
            Mailbox = @{ $upn = [pscustomobject]@{ 'Storage Used (Byte)' = 10MB; 'Item Count' = 10; 'Has Archive' = 'False' } }
            M365App = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{}
        }
        $tenant = @{
            AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:tpSku; ReportPeriod = 'D90'; InactiveSignInDays = 90; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; Lookups = $lookups
            UserLicenseOffTokensMap = $(if ($Off.Count) { @{ $upn = $Off } } else { @{} })
            ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true; TenantFamily = 'Enterprise'; ManagedDevicesLoaded = $true
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
        }
        Set-TpLog -Tenant $tenant -Log $Log
        $build = @{
            UPN = $upn; Lookups = $lookups; SkuInventoryData = $inventory; SkuData = $script:tpSku; Now = $now
            EntraData = @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true }
            ExoData = @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
            Thresholds = @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        }
        $ctx = Build-UserContext @build
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''; $ctx.MdoCoverageNonBuiltIn = $false
        if ($Pop3) { $ctx.EmailApp = [pscustomobject]@{ 'POP3 App' = 'True' }; $ctx.EmailClientsStr = 'POP3' }
        if ($Forward) { $ctx.ForwardingTarget = 'x@fabrikam.example'; $ctx.ForwardingIsExternal = -not $Internal; $ctx.DeliverAndForward = $false }
        return @{ Ctx = $ctx; Tenant = $tenant; Inventory = $inventory }
    }
    # The seat of one removal or right-size card: the same account as New-TpSeat builds, with the fields that make that card speak.
    function script:New-TpShape {
        param([string]$Shape, [string[]]$Skus, [string]$Log = 'zero', [hashtable]$Off = @{})
        $seat = New-TpSeat -Skus $Skus -Log $Log -Off $Off -Quiet:($Shape -in 'disabled', 'idle', 'idleFlat', 'sync', 'never', 'dormant', 'dormantAdmin', 'dormantAdminBot', 'room', 'idleCloudPc', 'idleArchive', 'idleNoApps', 'idleCpcNoApps', 'neverBot', 'neverAdminBot', 'neverReceives', 'dormantBot', 'dormantReceives', 'neverMail', 'dormantMail', 'neverArchive', 'neverBig', 'dormantArchive', 'dormantBig', 'disabledArchive', 'disabledNoSize')
        $c = $seat.Ctx
        $noUnattended = { $c.LastNonInteractiveSignIn = ''; $c.DaysSinceNonInteractive = ''; $c.HasRecentNonInteractive = $false }
        $bot = { $c.LastNonInteractiveSignIn = [DateTime]::UtcNow.AddDays(-3).ToString('yyyy-MM-dd'); $c.DaysSinceNonInteractive = 3; $c.HasRecentNonInteractive = $true; $c.NiSignatureVerdict = 'Automation'; $c.NiEvidence = ' The log shows steady unattended traffic.' }
        $admin = { $c.IsAdmin = $true; $c.AdminRoles = 'Exchange Administrator'; $c.AdminRolesDisplay = 'Exchange Administrator' }
        $receives = { $c.EmailReceive = 40; $c.EmailTotal = 40; $c.EmailRead = 0; $c.EmailSend = 0 }
        switch ($Shape) {
            'disabled'       { $c.IsAccountEnabled = $false }
            'disabledShared' { $c.IsAccountEnabled = $false; $c.MailboxType = 'SharedMailbox'; $c.IsSharedMailbox = $true }
            'shared'         { $c.MailboxType = 'SharedMailbox'; $c.IsSharedMailbox = $true }
            'sharedBig'      { $c.MailboxType = 'SharedMailbox'; $c.IsSharedMailbox = $true; $c.MailboxSizeMB = 60000 }
            'idle'           { }
            'idleFlat'       { $c.DaysSinceSignIn = 45 }
            'sync'           { $c.DaysSinceSignIn = 45; $c.ODSynced = 5; $c.ODTotal = 5; $c.HasAnyActivity = $true }
            'never'          { $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; & $noUnattended }
            'dormant'        { $c.IsDormant = $true; $c.DaysSinceSignIn = 200; & $noUnattended }
            'dormantAdmin'   { $c.IsDormant = $true; $c.DaysSinceSignIn = 200; & $noUnattended; $c.IsAdmin = $true; $c.AdminRoles = 'Exchange Administrator'; $c.AdminRolesDisplay = 'Exchange Administrator' }
            'neverBot'       { $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; & $bot }
            'neverAdminBot'  { $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; & $bot; & $admin }
            'neverReceives'  { $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; & $noUnattended; & $receives }
            'dormantBot'     { $c.IsDormant = $true; $c.DaysSinceSignIn = 200; & $bot }
            'dormantReceives' { $c.IsDormant = $true; $c.DaysSinceSignIn = 200; & $noUnattended; & $receives }
            'neverMail'      { $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; & $noUnattended; & $receives; $c.EmailReceive = 400; $c.EmailTotal = 400; $c.MailboxSizeMB = 1500 }
            'dormantMail'    { $c.IsDormant = $true; $c.DaysSinceSignIn = 200; & $noUnattended; & $receives; $c.EmailReceive = 400; $c.EmailTotal = 400; $c.MailboxSizeMB = 1500 }
            'neverArchive'   { $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; & $noUnattended; & $receives; $c.EmailReceive = 400; $c.EmailTotal = 400; $c.MailboxSizeMB = 1500; $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active' }
            'neverBig'       { $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; & $noUnattended; & $receives; $c.EmailReceive = 400; $c.EmailTotal = 400; $c.MailboxSizeMB = 60000 }
            'dormantArchive' { $c.IsDormant = $true; $c.DaysSinceSignIn = 200; & $noUnattended; & $receives; $c.EmailReceive = 400; $c.EmailTotal = 400; $c.MailboxSizeMB = 1500; $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active' }
            'dormantBig'     { $c.IsDormant = $true; $c.DaysSinceSignIn = 200; & $noUnattended; & $receives; $c.EmailReceive = 400; $c.EmailTotal = 400; $c.MailboxSizeMB = 60000 }
            'sharedArchive'  { $c.MailboxType = 'SharedMailbox'; $c.IsSharedMailbox = $true; $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active' }
            'sharedNoSize'   { $c.MailboxType = 'SharedMailbox'; $c.IsSharedMailbox = $true; $c.MailboxSizeMB = $null; $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active' }
            'disabledNoSize' { $c.IsAccountEnabled = $false; $c.MailboxType = 'SharedMailbox'; $c.IsSharedMailbox = $true; $c.MailboxSizeMB = $null; $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active' }
            'disabledArchive' { $c.IsAccountEnabled = $false; $c.MailboxType = 'SharedMailbox'; $c.IsSharedMailbox = $true; $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active' }
            'web'            { $c.UsesWeb = $true; $c.MissingDataSources = [string[]]@() }
            'webArchive'     { $c.UsesWeb = $true; $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active'; $c.ArchiveSizeMB = 500 }
            'guest'          { $c.IsGuest = $true; $c.UserType = 'Guest' }
            'room'           { $c.MailboxType = 'RoomMailbox'; $c.IsRoomOrEquipment = $true; $c.IsAccountEnabled = $false; $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; & $noUnattended }
            'dormantAdminBot' { $c.IsDormant = $true; $c.DaysSinceSignIn = 200; $c.DaysSinceNonInteractive = 3; $c.HasRecentNonInteractive = $true; $c.NiSignatureVerdict = 'Automation'; $c.NiEvidence = ' The log shows steady unattended traffic.'; $c.IsAdmin = $true; $c.AdminRoles = 'Exchange Administrator'; $c.AdminRolesDisplay = 'Exchange Administrator' }
            'roomSignIn'     { $c.MailboxType = 'RoomMailbox'; $c.IsRoomOrEquipment = $true }
            'idleCloudPc'    { $c.HasCpcEnterprise = $true }
            'idleArchive'    { $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active' }
            'idleNoApps'     { $seat.Tenant.AvailableData = [string[]]@($seat.Tenant.AvailableData | Where-Object { $_ -ne 'M365AppUsageData' }) }
            'idleCpcNoApps'  { $c.HasCpcEnterprise = $true; $seat.Tenant.AvailableData = [string[]]@($seat.Tenant.AvailableData | Where-Object { $_ -ne 'M365AppUsageData' }) }
            default          { throw "unknown shape $Shape" }
        }
        return $seat
    }
    function script:Invoke-TpCard {
        param([string]$Number, $Seat, [hashtable]$Prior = @{})
        $file = @(Get-ChildItem (Join-Path $script:tpRoot 'scenarios') -Filter "$Number-*.ps1")[0].FullName
        $def = & $file
        $priorResults = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($k in $Prior.Keys) {
            $list = [System.Collections.Generic.List[Recommendation]]::new()
            foreach ($r in @($Prior[$k])) { $list.Add($r) }
            $priorResults[$k] = $list
        }
        return , @(& $def.Evaluate $Seat.Ctx $priorResults $Seat.Tenant | Where-Object { $null -ne $_ })
    }
    function script:Get-TpPlan {
        param($Rows)
        return Build-RemediationPlan -UserRows @($Rows | ConvertTo-Csv | ConvertFrom-Csv) -ActionData $script:tpActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:tpSku
    }
    function script:Invoke-TpChain {
        param($Seat, [string[]]$Without = @())
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios @($script:tpScenarios | Where-Object { $_.Tag -notin $Without }) -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat, which would read as no card' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inventory
        $row.PSObject.Properties[$script:tpMoney] | Should -Not -BeNullOrEmpty
        $packages = [string[]]@(foreach ($phase in @((Get-TpPlan @($row)).Phases)) { foreach ($package in @($phase.Packages)) { $package.Action } })
        return @{ Recs = $recs; Row = $row; Money = [decimal]$row.$($script:tpMoney); Packages = $packages; Earning = (@($recs | Where-Object { $_.Savings -gt 0 } | ForEach-Object { $_.Tag }) -join ',') }
    }
    function script:Assert-TpHeld {
        param($Rec, [string[]]$Blocked)
        $Rec | Should -Not -BeNullOrEmpty
        $Rec.Savings | Should -BeOfType ([decimal])
        $Rec.Savings | Should -Be 0
        $Rec.Tier | Should -Be 2
        $Rec.Confidence | Should -Be 'Review'
        $Rec.Metadata['RemediationIneligible'] | Should -BeTrue
        $Rec.Metadata['TeamsPhoneBlockedSkus'] | Should -Be $Blocked
        foreach ($key in 'FlaggedSkus', 'SwapTargetSku', 'WholeStackRemovedSkus', 'ExchangeTargetSkus') { $Rec.Metadata.ContainsKey($key) | Should -BeFalse -Because "a held card claims nothing ($key)" }
        $Rec.Text | Should -Match 'is shown to keep (Teams|Phone System|Teams or Phone System), which the telephone service needs\.'
        $Rec.Text | Should -Not -Match 'Savings:|savings:|may be worth|is an option'
        $Rec.Text | Should -Not -Match ([regex]::Escape($script:tpSentence))
    }
    $script:tpUnsafe = @('Swap to Teams-free suite (EEA)', 'Reclaim unused standalone Teams licenses', 'Downgrade suite to standalone Exchange', 'Right-size legacy-protocol service accounts',
        'Replace forward-only mailboxes', 'Review never-activated desktop entitlements')
}

AfterAll { if ($script:tpCulture) { [System.Threading.Thread]::CurrentThread.CurrentCulture = $script:tpCulture } }

Describe 'Get-LoaTeamsPhoneGate: which change may take Teams or Phone System away (audit finding 32)' {
    It '<State>: <Name>' -ForEach @(
        @{ State = 'None'; Name = 'E3 without any voice license'; Skus = @('SPE_E3'); Removed = @('SPE_E3') }
        @{ State = 'None'; Name = 'E3 with calls recorded and no voice license'; Skus = @('SPE_E3'); Removed = @('SPE_E3'); Log = 'pstn' }
        @{ State = 'None'; Name = 'a calling plan without Teams Phone, as before'; Skus = @('SPE_E3', 'MCOPSTN1'); Removed = @('SPE_E3') }
        @{ State = 'None'; Name = 'a resource account license'; Skus = @('SPE_E3', 'PHONESYSTEM_VIRTUALUSER'); Removed = @('SPE_E3') }
        @{ State = 'None'; Name = 'a Teams Rooms license is no personal telephone service'; Skus = @('SPE_E3', 'Microsoft_Teams_Rooms_Pro'); Removed = @('SPE_E3') }
        @{ State = 'None'; Name = 'Teams Shared Devices is a device license'; Skus = @('SPE_E3', 'MCOCAP'); Removed = @('SPE_E3') }
        @{ State = 'None'; Name = 'the student-use A5, which has no Phone System'; Skus = @('M365EDU_A5_STUUSEBNFT'); Removed = @('M365EDU_A5_STUUSEBNFT') }
        @{ State = 'Held'; Name = 'Teams Phone loses its only Teams license'; Skus = @('SPE_E3', 'MCOEV'); Removed = @('SPE_E3'); Targets = @('Microsoft_365_E3_(no_Teams)') }
        @{ State = 'Held'; Name = 'the same with calls recorded'; Skus = @('SPE_E3', 'MCOEV'); Removed = @('SPE_E3'); Log = 'pstn' }
        @{ State = 'Held'; Name = 'the same without a call log'; Skus = @('SPE_E3', 'MCOEV'); Removed = @('SPE_E3'); Log = 'none' }
        @{ State = 'Held'; Name = 'spelled in another case, with spaces'; Skus = @('SPE_E3', ' mcoev '); Removed = @('spe_e3') }
        @{ State = 'Held'; Name = 'MCOEVSMB_1'; Skus = @('SPB', 'MCOEVSMB_1'); Removed = @('SPB') }
        @{ State = 'Held'; Name = 'MCOEV_FACULTY'; Skus = @('SPE_E3', 'MCOEV_FACULTY'); Removed = @('SPE_E3') }
        @{ State = 'Held'; Name = 'TEAMS_PHONE_STANDARD'; Skus = @('SPE_E3', 'TEAMS_PHONE_STANDARD'); Removed = @('SPE_E3') }
        @{ State = 'Held'; Name = 'MCOTEAMS_ESSENTIALS'; Skus = @('SPE_E3', 'MCOTEAMS_ESSENTIALS'); Removed = @('SPE_E3') }
        @{ State = 'Held'; Name = 'Teams Phone Mobile'; Skus = @('SPE_E5', 'Operator_Connect_Mobile'); Removed = @('SPE_E5') }
        @{ State = 'Held'; Name = 'Business Voice'; Skus = @('SPE_E3', 'BUSINESS_VOICE_DIRECTROUTING'); Removed = @('SPE_E3') }
        @{ State = 'Held'; Name = 'Business Voice beside a second Teams license: no plan data shows Phone System'; Skus = @('SPE_E3', 'BUSINESS_VOICE', 'Microsoft_Teams_EEA_New'); Removed = @('SPE_E3') }
        @{ State = 'Kept'; Name = 'a second Teams license stays beside Teams Phone'; Skus = @('SPE_E3', 'MCOEV', 'Microsoft_Teams_EEA_New'); Removed = @('SPE_E3') }
        @{ State = 'Kept'; Name = 'the same without a call log'; Skus = @('SPE_E3', 'MCOEV', 'Microsoft_Teams_EEA_New'); Removed = @('SPE_E3'); Log = 'none' }
        @{ State = 'Kept'; Name = 'the target includes Teams'; Skus = @('SPE_E3', 'MCOEV'); Removed = @('SPE_E3'); Targets = @('STANDARDPACK') }
        @{ State = 'Held'; Name = 'the second license is a no-Teams edition'; Skus = @('SPE_E3', 'MCOEV', 'Office_365_E3_(no_Teams)'); Removed = @('SPE_E3') }
        @{ State = 'Held'; Name = 'the second license is Teams Rooms'; Skus = @('SPE_E3', 'MCOEV', 'Microsoft_Teams_Rooms_Pro'); Removed = @('SPE_E3') }
        @{ State = 'Held'; Name = 'the second license is the Teams Essentials edition without a Microsoft Entra identity, which has no plan data'; Skus = @('SPE_E3', 'MCOEV', 'Teams_Ess'); Removed = @('SPE_E3') }
        @{ State = 'Kept'; Name = 'the second license is Teams Essentials with a Microsoft Entra identity'; Skus = @('SPE_E3', 'MCOEV', 'TEAMS_ESSENTIALS_AAD'); Removed = @('SPE_E3') }
        @{ State = 'Held'; Name = 'its Teams plan is switched off'; Skus = @('SPE_E3', 'MCOEV', 'Microsoft_Teams_EEA_New'); Removed = @('SPE_E3'); Off = @{ 'Microsoft_Teams_EEA_New' = @('TEAMS1') } }
        @{ State = 'Kept'; Name = 'another plan of it is switched off'; Skus = @('SPE_E3', 'MCOEV', 'Microsoft_Teams_EEA_New'); Removed = @('SPE_E3'); Off = @{ 'Microsoft_Teams_EEA_New' = @('SWAY') } }
        @{ State = 'Held'; Name = 'the Teams Phone plan itself is switched off'; Skus = @('SPE_E3', 'MCOEV', 'Microsoft_Teams_EEA_New'); Removed = @('SPE_E3'); Off = @{ 'MCOEV' = @('MCOEV') } }
        @{ State = 'Held'; Name = 'the per-license plan map was not read'; Skus = @('SPE_E3', 'MCOEV', 'Microsoft_Teams_EEA_New'); Removed = @('SPE_E3'); NoLicenseMap = $true }
        @{ State = 'Held'; Name = 'the per-user plan map was not read'; Skus = @('SPE_E3', 'MCOEV', 'Microsoft_Teams_EEA_New'); Removed = @('SPE_E3'); NoPlanMap = $true }
        @{ State = 'Held'; Name = 'an earlier booked card removes the second Teams license'; Skus = @('SPE_E3', 'MCOEV', 'Microsoft_Teams_EEA_New'); Removed = @('SPE_E3'); Claim = @('Microsoft_Teams_EEA_New'); ClaimSavings = 88.80d }
        @{ State = 'Kept'; Name = 'an earlier card that books nothing removes nothing'; Skus = @('SPE_E3', 'MCOEV', 'Microsoft_Teams_EEA_New'); Removed = @('SPE_E3'); Claim = @('Microsoft_Teams_EEA_New'); ClaimSavings = 0d }
        @{ State = 'Held'; Name = 'the claimed Teams Phone license still shows the need'; Skus = @('Microsoft_365_E5_(no_Teams)', 'Microsoft_Teams_EEA_New', 'MCOEV'); Removed = @('Microsoft_365_E5_(no_Teams)'); Claim = @('MCOEV'); ClaimSavings = 104.40d }
        @{ State = 'Kept'; Name = 'unclaimed, it carries Phone System on'; Skus = @('Microsoft_365_E5_(no_Teams)', 'Microsoft_Teams_EEA_New', 'MCOEV'); Removed = @('Microsoft_365_E5_(no_Teams)') }
        @{ State = 'Calls'; Name = 'E5 with PSTN calls'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Log = 'pstn' }
        @{ State = 'Calls'; Name = 'E5 with Direct Routing calls'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Log = 'dr' }
        @{ State = 'Calls'; Name = 'E5 with calls on a cut calling-plan log'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Log = 'pstnCut' }
        @{ State = 'Calls'; Name = 'E5 with calls on a cut Direct Routing log'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Log = 'drCut' }
        @{ State = 'Calls'; Name = 'E5 and a separate Teams Phone license: the calls are read first'; Skus = @('SPE_E5', 'MCOEV'); Removed = @('SPE_E5'); Log = 'pstn' }
        @{ State = 'Calls'; Name = 'E5 whose phone plan is off today: the calls contradict it'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Log = 'pstn'; Off = @{ 'SPE_E5' = @('MCOEV') } }
        @{ State = 'Held'; Name = 'E5 and a separate Teams Phone license, proven zero'; Skus = @('SPE_E5', 'MCOEV'); Removed = @('SPE_E5') }
        @{ State = 'Held'; Name = 'E5 and a calling plan, proven zero'; Skus = @('SPE_E5', 'MCOPSTN1'); Removed = @('SPE_E5') }
        @{ State = 'Held'; Name = 'E5 and the pay-as-you-go plan, proven zero'; Skus = @('SPE_E5', 'Microsoft_Teams_Calling_Plan_pay_as_you_go_(country_zone_1)'); Removed = @('SPE_E5') }
        @{ State = 'Held'; Name = 'E5 with Calling Minutes, proven zero'; Skus = @('SPE_E5_CALLINGMINUTES'); Removed = @('SPE_E5_CALLINGMINUTES') }
        @{ State = 'Held'; Name = 'E5 without Teams with Calling Minutes, proven zero'; Skus = @('Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes'); Removed = @('Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes') }
        @{ State = 'Held'; Name = 'E5 without a call log'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Log = 'none' }
        @{ State = 'Held'; Name = 'E5, zero on a cut calling-plan log'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Log = 'zeroCpCut' }
        @{ State = 'Held'; Name = 'E5, zero, Direct Routing log not read'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Log = 'zeroDrOff' }
        @{ State = 'Held'; Name = 'E5, zero on a cut Direct Routing log'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Log = 'zeroDrCut' }
        @{ State = 'Held'; Name = 'E5, zero, calling-plan flag empty'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Log = 'cpNull' }
        @{ State = 'Held'; Name = 'E5, zero, calling-plan flag missing'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Log = 'cpAbsent' }
        @{ State = 'Held'; Name = 'E5, zero, Direct Routing loaded flag missing'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Log = 'drOffAbsent' }
        @{ State = 'Held'; Name = 'E5, zero, Direct Routing complete flag empty'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Log = 'drNull' }
        @{ State = 'Held'; Name = 'E5, zero, Direct Routing complete flag missing'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Log = 'drAbsent' }
        @{ State = 'Quiet'; Name = 'E5, proven zero'; Skus = @('SPE_E5'); Removed = @('SPE_E5') }
        @{ State = 'Quiet'; Name = 'E5, proven zero, no entry in a complete log'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Log = 'noEntry' }
        @{ State = 'Quiet'; Name = 'Office 365 E5, proven zero'; Skus = @('ENTERPRISEPREMIUM'); Removed = @('ENTERPRISEPREMIUM') }
        @{ State = 'Quiet'; Name = 'E7, which has no plan row'; Skus = @('MICROSOFT_365_E7'); Removed = @('MICROSOFT_365_E7') }
        @{ State = 'Calls'; Name = 'E7 with calls'; Skus = @('MICROSOFT_365_E7'); Removed = @('MICROSOFT_365_E7'); Log = 'pstn' }
        @{ State = 'Quiet'; Name = 'Teams alone stays: Phone System still goes'; Skus = @('Microsoft_365_E5_(no_Teams)', 'Microsoft_Teams_EEA_New'); Removed = @('Microsoft_365_E5_(no_Teams)'); Targets = @('EXCHANGESTANDARD') }
        @{ State = 'Calls'; Name = 'Teams alone stays and calls are recorded'; Skus = @('Microsoft_365_E5_(no_Teams)', 'Microsoft_Teams_EEA_New'); Removed = @('Microsoft_365_E5_(no_Teams)'); Targets = @('EXCHANGESTANDARD'); Log = 'pstn' }
        @{ State = 'Kept'; Name = 'E5 without Audio Conferencing keeps both'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Targets = @('SPE_E5_NOPSTNCONF'); Log = 'pstn' }
        @{ State = 'None'; Name = 'E5 whose own Phone System plan is off, no call log'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Log = 'none'; Off = @{ 'SPE_E5' = @('MCOEV') } }
        @{ State = 'Held'; Name = 'only its Teams plan is off'; Skus = @('SPE_E5'); Removed = @('SPE_E5'); Log = 'none'; Off = @{ 'SPE_E5' = @('TEAMS1') } }
        @{ State = 'Held'; Name = 'phone plan off beside a calling plan'; Skus = @('SPE_E5', 'MCOPSTN1'); Removed = @('SPE_E5'); Log = 'none'; Off = @{ 'SPE_E5' = @('MCOEV') } }
        @{ State = 'Held'; Name = 'phone plan off beside the Teams Phone license it waits for'; Skus = @('SPE_E5', 'MCOEV'); Removed = @('SPE_E5'); Off = @{ 'SPE_E5' = @('MCOEV') } }
        @{ State = 'Held'; Name = 'phone plan off on one of two E5 suites'; Skus = @('SPE_E5', 'ENTERPRISEPREMIUM'); Removed = @('SPE_E5', 'ENTERPRISEPREMIUM'); Log = 'none'; Off = @{ 'SPE_E5' = @('MCOEV') } }
    ) {
        $splat = @{
            Skus = $Skus; Removed = $Removed; Targets = @($Targets | Where-Object { $_ }); Log = $(if ($Log) { $Log } else { 'zero' })
            Off = $(if ($Off) { $Off } else { @{} }); NoLicenseMap = [bool]$NoLicenseMap; NoPlanMap = [bool]$NoPlanMap
        }
        if ($Claim) { $splat.Prior = @{ DUPLICATE = @(New-TpPrior -Tag 'DUPLICATE' -Savings $ClaimSavings -Flagged $Claim) } }
        $gate = Get-TpGate @splat
        $gate.State | Should -Be $State
        $gate.Blocked | Should -Be ($State -in 'Held', 'Calls')
        if ($State -in 'None', 'Kept') { $gate.Note | Should -BeExactly '' } else { $gate.Note | Should -Match '^ [A-Z].*\.$' }
        if ($State -eq 'Quiet') { $gate.Note | Should -BeExactly " $script:tpSentence" }
    }

    It 'a flat per-user token does not switch the phone plan of one license off' {
        $ctx = [UserContext]::new(); $ctx.UPN = $script:tpUpn; $ctx.SkuList = @('SPE_E5')
        $tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:tpSku; AvailableData = [string[]]@('ActivityData'); UserDisabledPlansMap = @{ $script:tpUpn = @('MCOEV') }; UserLicenseOffTokensMap = @{} }
        (Get-LoaTeamsPhoneGate -Ctx $ctx -Tenant $tenant -PriorResults @{} -RemovedSkus @('SPE_E5')).State | Should -Be 'Held'
    }

    It 'says what is missing, in sentences of at most 40 words' {
        $notes = @(
            (Get-TpGate -Skus 'SPE_E3', 'MCOEV' -Removed 'SPE_E3').Note
            (Get-TpGate -Skus $script:tpE5Nt, $script:tpEea -Removed $script:tpE5Nt -Log 'pstn').Note
            (Get-TpGate -Skus 'SPE_E5', 'MCOPSTN1' -Removed 'SPE_E5').Note
            (Get-TpGate -Skus 'SPE_E5_CALLINGMINUTES' -Removed 'SPE_E5_CALLINGMINUTES').Note
            (Get-TpGate -Skus 'SPE_E5' -Removed 'SPE_E5' -Log 'none').Note
            (Get-TpGate -Skus 'SPE_E5' -Removed 'SPE_E5' -Log 'drNull').Note
        )
        $notes[0] | Should -Match 'Microsoft Teams Phone Standard\. After this change no license on the account is shown to keep Teams, which'
        $notes[1] | Should -Match 'Telephone calls were recorded .* shown to keep Phone System, which'
        $notes[2] | Should -Match 'and this account also holds '
        $notes[3] | Should -Match 'includes Phone System and calling minutes\.'
        $notes[4] | Should -Match 'No PSTN or Direct Routing calls were seen, but PSTN call records were not collected on this run'
        $notes[5] | Should -Match 'the call records are not shown to be complete'
        foreach ($sentence in (($notes -join ' ') -split '(?<=[.!?])\s+(?=[A-Z0-9])')) { @($sentence.Trim() -split '\s+').Count | Should -BeLessOrEqual 40 -Because $sentence }
    }
}

Describe 'What the gate says about the suites it names (audit finding 32)' {
    It '<Name>' -ForEach @(
        @{ Name = 'calling minutes belong to the edition that has them'; Skus = @('SPE_E5', 'SPE_E5_CALLINGMINUTES'); Log = 'zero'; Says = ' Microsoft 365 E5 and Microsoft 365 E5 with Calling Minutes include Phone System, and Microsoft 365 E5 with Calling Minutes includes calling minutes. After' }
        @{ Name = 'one edition with both'; Skus = @('SPE_E5_CALLINGMINUTES'); Log = 'zero'; Says = ' Microsoft 365 E5 with Calling Minutes includes Phone System and calling minutes. After' }
        @{ Name = 'two suites beside recorded calls'; Skus = @('SPE_E5', 'ENTERPRISEPREMIUM'); Log = 'pstn'; Says = ', and Microsoft 365 E5 and Office 365 E5 include Phone System. After' }
        @{ Name = 'one suite beside recorded calls'; Skus = @('SPE_E5'); Log = 'pstn'; Says = ', and Microsoft 365 E5 includes Phone System. After' }
        @{ Name = 'a separate calling plan'; Skus = @('SPE_E5', 'MCOPSTN1'); Log = 'zero'; Says = ' Microsoft 365 E5 includes Phone System, and this account also holds ' }
        @{ Name = 'no call log: names the two logs, since Teams calls are counted elsewhere'; Skus = @('SPE_E5'); Log = 'none'; Says = '. No PSTN or Direct Routing calls were seen, but ' }
    ) {
        (Get-TpGate -Skus $Skus -Removed $Skus -Log $Log).Note | Should -BeLikeExactly "*$Says*"
    }
}

Describe 'Each card asks the gate on every arm (audit finding 32)' {
    It '<Card> on <Name>, log <Log>: held' -ForEach @(
        foreach ($log in 'zero', 'none') {
            @{ Card = '090'; Name = 'Microsoft 365 E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV'); Blocked = 'SPE_E3'; Log = $log }
            @{ Card = '090'; Name = 'Office 365 E3 + Teams Phone'; Skus = @('ENTERPRISEPACK', 'MCOEV'); Blocked = 'ENTERPRISEPACK'; Log = $log }
            @{ Card = '091'; Name = 'standalone Teams + Teams Phone'; Skus = @('Microsoft_Teams_EEA_New', 'MCOEV'); Blocked = 'Microsoft_Teams_EEA_New'; Log = $log; Quiet = $true }
            @{ Card = '091'; Name = 'standalone Teams + Teams Phone, bundled mailbox in use'; Skus = @('Microsoft_Teams_EEA_New', 'MCOEV'); Blocked = 'Microsoft_Teams_EEA_New'; Log = $log }
        }
        foreach ($log in 'zero', 'none') { @{ Card = '256'; Name = 'Microsoft 365 E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV'); Blocked = 'SPE_E3'; Log = $log } }
        foreach ($log in 'none', 'zeroDrCut') {
            @{ Card = '090'; Name = 'Microsoft 365 E5'; Skus = @('SPE_E5'); Blocked = 'SPE_E5'; Log = $log }
            @{ Card = '256'; Name = 'Microsoft 365 E5'; Skus = @('SPE_E5'); Blocked = 'SPE_E5'; Log = $log }
            @{ Card = '091'; Name = 'E5 without Teams + standalone Teams'; Skus = @('Microsoft_365_E5_(no_Teams)', 'Microsoft_Teams_EEA_New'); Blocked = 'Microsoft_Teams_EEA_New'; Log = $log; Quiet = $true }
        }
        @{ Card = '090'; Name = 'E5 with Calling Minutes, which has no swap target'; Skus = @('SPE_E5_CALLINGMINUTES'); Blocked = 'SPE_E5_CALLINGMINUTES'; Log = 'zero' }
        @{ Card = '091'; Name = 'standalone Teams with TEAMS_PHONE_STANDARD, Tier 1 before'; Skus = @('Microsoft_Teams_EEA_New', 'TEAMS_PHONE_STANDARD'); Blocked = 'Microsoft_Teams_EEA_New'; Log = 'zero'; Quiet = $true }
    ) {
        $seat = New-TpSeat -Skus $Skus -Log $Log -Quiet:([bool]$Quiet)
        $cards = Invoke-TpCard -Number $Card -Seat $seat
        $cards.Count | Should -Be 1
        Assert-TpHeld $cards[0] @($Blocked)
        if ($Card -eq '091') {
            # A Tier-1 zero would become the whole annual cost in the row.
            (Build-UserRow -Context $seat.Ctx -Recommendations @($cards) -PrimaryCategory 'x' -SkuInventoryData $seat.Inventory).$($script:tpMoney) | Should -Be 0
        }
    }

    It '<Card> on <Name>, log <Log>: no card, a call was recorded' -ForEach @(
        foreach ($log in 'pstn', 'dr', 'pstnCut', 'conference') {
            @{ Card = '090'; Name = 'Microsoft 365 E5'; Skus = @('SPE_E5'); Log = $log }
            @{ Card = '091'; Name = 'E5 without Teams + standalone Teams'; Skus = @('Microsoft_365_E5_(no_Teams)', 'Microsoft_Teams_EEA_New'); Log = $log }
            @{ Card = '256'; Name = 'Office 365 E5'; Skus = @('ENTERPRISEPREMIUM'); Log = $log }
            @{ Card = '256'; Name = 'E3 + Teams Phone + a second Teams license'; Skus = @('SPE_E3', 'MCOEV', 'Microsoft_Teams_EEA_New'); Log = $log }
        }
        @{ Card = '256'; Name = 'E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV'); Log = 'pstn' }
        @{ Card = '256'; Name = 'E3 alone'; Skus = @('SPE_E3'); Log = 'pstn' }
        @{ Card = '090'; Name = 'E5 beside a second Teams license'; Skus = @('SPE_E5', 'Microsoft_Teams_EEA_New'); Log = 'pstn' }
        # The Teams half sits on E3 and the phone half on another suite, which 090's own older call check does not look at.
        @{ Card = '090'; Name = 'E3 + E5 without Teams'; Skus = @('SPE_E3', 'Microsoft_365_E5_(no_Teams)'); Log = 'pstn' }
    ) {
        (Invoke-TpCard -Number $Card -Seat (New-TpSeat -Skus $Skus -Log $Log)).Count | Should -Be 0
    }

    It '(control) <Card> on <Name>, log <Log>: still books <Amount> at <Confidence>' -ForEach @(
        foreach ($log in 'zero', 'none') {
            @{ Card = '090'; Name = 'Microsoft 365 E3'; Skus = @('SPE_E3'); Amount = 38.88d; Confidence = 'Medium'; Log = $log }
            @{ Card = '090'; Name = 'Microsoft 365 E3 + Teams Phone + a second Teams license'; Skus = @('SPE_E3', 'MCOEV', 'Microsoft_Teams_EEA_New'); Amount = 38.88d; Confidence = 'Medium'; Log = $log }
            @{ Card = '090'; Name = 'Office 365 E3'; Skus = @('ENTERPRISEPACK'); Amount = 93.48d; Confidence = 'Medium'; Log = $log }
            @{ Card = '091'; Name = 'standalone Teams beside Exchange Plan 1'; Skus = @('Microsoft_Teams_EEA_New', 'EXCHANGESTANDARD'); Amount = 88.80d; Confidence = 'Medium'; Log = $log; Quiet = $true }
            @{ Card = '091'; Name = 'two standalone Teams licenses + Teams Phone'; Skus = @('Microsoft_Teams_EEA_New', 'Microsoft_Teams_Enterprise_New', 'MCOEV'); Amount = 88.80d; Confidence = 'Medium'; Log = $log; Quiet = $true }
            @{ Card = '256'; Name = 'Microsoft 365 E3'; Skus = @('SPE_E3'); Amount = 434.04d; Confidence = 'Medium'; Log = $log }
            @{ Card = '256'; Name = 'Microsoft 365 E3 + Teams Phone + a second Teams license'; Skus = @('SPE_E3', 'MCOEV', 'Microsoft_Teams_EEA_New'); Amount = 434.04d; Confidence = 'Medium'; Log = $log }
        }
    ) {
        $cards = Invoke-TpCard -Number $Card -Seat (New-TpSeat -Skus $Skus -Log $Log -Quiet:([bool]$Quiet))
        $cards.Count | Should -Be 1
        $cards[0].Savings | Should -Be ([decimal]$Amount)
        $cards[0].Confidence | Should -Be $Confidence
        $cards[0].Metadata.ContainsKey('TeamsPhoneBlockedSkus') | Should -BeFalse
        $cards[0].Text | Should -Not -Match 'telephone'
    }

    It '<Card> on <Name>, proven zero: books <Amount> at Review with the owner''s sentence once' -ForEach @(
        @{ Card = '090'; Name = 'Microsoft 365 E5'; Skus = @('SPE_E5'); Amount = 93.48d }
        @{ Card = '090'; Name = 'Office 365 E5'; Skus = @('ENTERPRISEPREMIUM'); Amount = 93.36d }
        @{ Card = '091'; Name = 'E5 without Teams + standalone Teams'; Skus = @('Microsoft_365_E5_(no_Teams)', 'Microsoft_Teams_EEA_New'); Amount = 88.80d; Quiet = $true }
        @{ Card = '256'; Name = 'Microsoft 365 E5'; Skus = @('SPE_E5'); Amount = 690.48d }
        @{ Card = '256'; Name = 'Office 365 E5'; Skus = @('ENTERPRISEPREMIUM'); Amount = 479.88d }
        @{ Card = '130'; Name = 'Microsoft 365 E5 on POP3'; Skus = @('SPE_E5'); Amount = 690.48d; Pop3 = $true }
        @{ Card = '135'; Name = 'Microsoft 365 E5, forward-only'; Skus = @('SPE_E5'); Amount = 732.48d; Forward = $true }
    ) {
        $cards = Invoke-TpCard -Number $Card -Seat (New-TpSeat -Skus $Skus -Quiet:([bool]$Quiet) -Pop3:([bool]$Pop3) -Forward:([bool]$Forward))
        $cards.Count | Should -Be 1
        $cards[0].Savings | Should -Be ([decimal]$Amount)
        $cards[0].Confidence | Should -Be 'Review'
        ([regex]::Matches($cards[0].Text, [regex]::Escape($script:tpSentence))).Count | Should -Be 1
        $cards[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }

    It '090 and 256 keep the saving of an E5 whose Phone System plan is switched off, without a call log' {
        foreach ($case in @(@('090', 93.48d), @('256', 690.48d))) {
            $cards = Invoke-TpCard -Number $case[0] -Seat (New-TpSeat -Skus 'SPE_E5' -Log 'none' -Off @{ 'SPE_E5' = @('MCOEV') })
            $cards[0].Savings | Should -Be ([decimal]$case[1])
        }
    }

    It '256 stands down where a held 090 card names its suite, and only then' {
        $seat = New-TpSeat -Skus 'SPE_E3'
        $held = New-TpPrior -Tag 'TEAMS_UNBUNDLING' -Savings 0 -Metadata @{ TeamsPhoneBlockedSkus = [string[]]@('SPE_E3') }
        $other = New-TpPrior -Tag 'TEAMS_UNBUNDLING' -Savings 0 -Metadata @{ TeamsPhoneBlockedSkus = [string[]]@('ENTERPRISEPACK') }
        (Invoke-TpCard -Number '256' -Seat $seat -Prior @{ TEAMS_UNBUNDLING = $held }).Count | Should -Be 0
        (Invoke-TpCard -Number '256' -Seat $seat -Prior @{ TEAMS_UNBUNDLING = $other })[0].Savings | Should -Be 434.04d
    }

    It '256 keeps the Exchange DLP reason and marker beside the telephone reason' {
        $seat = New-TpSeat -Skus 'SPE_E3', 'MCOEV'
        $seat.Tenant.ComplianceData = @{ Loaded = $false; DlpReadState = 'Failed' }
        $card = (Invoke-TpCard -Number '256' -Seat $seat)[0]
        Assert-TpHeld $card @('SPE_E3')
        $card.Metadata['ExchangeDlpBlockedSkus'] | Should -Be @('SPE_E3')
        $card.Text | Should -Match 'Verify the remaining Exchange DLP licence'
    }

    It '256 quotes no figure where the telephone service and a Cloud PC both depend on the suite' {
        $seat = New-TpSeat -Skus 'SPE_E5', 'CPC_E_2C_4GB_64GB' -Log 'none'
        $seat.Ctx.HasCpcEnterprise | Should -BeTrue
        $card = (Invoke-TpCard -Number '256' -Seat $seat)[0]
        Assert-TpHeld $card @('SPE_E5')
        $card.Text | Should -Not -Match '/yr'
    }

    It '105 names the Teams swap only beside one that books (<Savings>)' -ForEach @(@{ Savings = 0d; Named = $false }, @{ Savings = 93.48d; Named = $true }) {
        $prior = New-TpPrior -Tag 'TEAMS_UNBUNDLING' -Savings $Savings
        $card = @((Invoke-TpCard -Number '105' -Seat (New-TpSeat -Skus 'SPE_E5', 'MCOPSTN1') -Prior @{ TEAMS_UNBUNDLING = $prior }) | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' })[0]
        $card.Savings | Should -Be 124.80d
        ($card.Text -match 'A separate Teams Unbundling option also appears') | Should -Be $Named
    }

    It '271 on <Name>, log <Log>: names a target = <Named>' -ForEach @(
        @{ Name = 'E5'; Skus = @('SPE_E5'); Log = 'pstn'; Named = $false }
        @{ Name = 'E5'; Skus = @('SPE_E5'); Log = 'none'; Named = $false }
        @{ Name = 'E5'; Skus = @('SPE_E5'); Log = 'zero'; Named = $true }
        @{ Name = 'E3 + Teams Phone, both targets include Teams'; Skus = @('SPE_E3', 'MCOEV'); Log = 'pstn'; Named = $true }
        @{ Name = 'E3'; Skus = @('SPE_E3'); Log = 'none'; Named = $true }
    ) {
        $card = (Invoke-TpCard -Number '271' -Seat (New-TpSeat -Skus $Skus -Log $Log))[0]
        $card.Text | Should -Match 'No desktop Office activations on any tracked platform'
        ($card.Text -match 'Right-size candidates') | Should -Be $Named
        ($card.Metadata['RemediationIneligible'] -eq $true) | Should -Be (-not $Named)
        if (-not $Named) {
            $card.Confidence | Should -Be 'Review'
            $card.Text | Should -Match 'is named while the telephone service is open\.'
            $card.Text | Should -Not -Match '/mo\)'
        }
    }

    It '271 on <Skus>, last license change known, log <Log>: <Confidence>, asks to verify the number = <Asks>' -ForEach @(
        @{ Skus = @('SPE_E5'); Log = 'none'; Confidence = 'Review'; Asks = $false }
        @{ Skus = @('SPE_E5'); Log = 'zero'; Confidence = 'Review'; Asks = $true }
        @{ Skus = @('SPE_E3'); Log = 'zero'; Confidence = 'Medium'; Asks = $false }
        @{ Skus = @('SPE_E3', 'MCOEV'); Log = 'zero'; Confidence = 'Medium'; Asks = $false }
    ) {
        $seat = New-TpSeat -Skus $Skus -Log $Log
        $seat.Ctx.LastLicenseChange = '2025-01-01T00:00:00Z'
        $card = (Invoke-TpCard -Number '271' -Seat $seat)[0]
        $card.Confidence | Should -Be $Confidence
        ([regex]::Matches($card.Text, [regex]::Escape($script:tpSentence))).Count | Should -Be ([int]$Asks)
    }

    It '<Card> on <Name>, proven zero: books nothing, still proposes the change, and asks to verify the number once' -ForEach @(
        @{ Card = '091'; Name = 'E5 without Teams + standalone Teams, mailbox in use'; Skus = @('Microsoft_365_E5_(no_Teams)', 'Microsoft_Teams_EEA_New') }
        @{ Card = '256'; Name = 'an E5-class suite without a price'; Skus = @('M365EDU_A5_FACULTY') }
        @{ Card = '256'; Name = 'E5 beside a Cloud PC'; Skus = @('SPE_E5', 'CPC_E_2C_4GB_64GB') }
    ) {
        $card = (Invoke-TpCard -Number $Card -Seat (New-TpSeat -Skus $Skus))[0]
        $card.Savings | Should -Be 0
        $card.Metadata.ContainsKey('TeamsPhoneBlockedSkus') | Should -BeFalse
        ([regex]::Matches($card.Text, [regex]::Escape($script:tpSentence))).Count | Should -Be 1
    }

    It '271 asks too where another card names the target: that card may not read the telephone evidence' {
        $prior = New-TpPrior -Tag 'E3_TO_E1' -Savings 100 -Flagged 'SPE_E5'
        $card = (Invoke-TpCard -Number '271' -Seat (New-TpSeat -Skus 'SPE_E5') -Prior @{ E3_TO_E1 = $prior })[0]
        $card.Text | Should -Match 'is assessed separately on this user'
        $card.Text.Contains($script:tpSentence) | Should -BeTrue
        $card.Confidence | Should -Be 'Review'
    }

    It '<Card> on <Name>, proven zero beside an open Exchange DLP check: holds the change and does not ask to verify before switching' -ForEach @(
        @{ Card = '256'; Name = 'E5'; Skus = @('SPE_E5') }
        @{ Card = '256'; Name = 'an E5-class suite without a price'; Skus = @('M365EDU_A5_FACULTY') }
        @{ Card = '256'; Name = 'E5 beside a Cloud PC'; Skus = @('SPE_E5', 'CPC_E_2C_4GB_64GB') }
        @{ Card = '130'; Name = 'E5 on POP3'; Skus = @('SPE_E5'); Pop3 = $true }
        @{ Card = '135'; Name = 'E5, forward-only'; Skus = @('SPE_E5'); Forward = $true }
        @{ Card = '271'; Name = 'E5'; Skus = @('SPE_E5') }
    ) {
        $seat = New-TpSeat -Skus $Skus -Pop3:([bool]$Pop3) -Forward:([bool]$Forward)
        $seat.Tenant.ComplianceData = @{ Loaded = $false; DlpReadState = 'Failed' }
        $card = (Invoke-TpCard -Number $Card -Seat $seat)[0]
        $card.Savings | Should -Be 0
        $card.Text | Should -Match 'Verify the remaining Exchange DLP licence'
        $card.Text.Contains($script:tpSentence) | Should -BeFalse
    }

    It '135 on a dormant forwarding E5, log <Log>: books <Amount> and asks to verify the number = <Asks>' -ForEach @(
        @{ Log = 'zero'; Amount = 732.48d; Asks = $true }, @{ Log = 'none'; Amount = 0d; Asks = $false }
    ) {
        $seat = New-TpSeat -Skus 'SPE_E5' -Log $Log -Forward
        $seat.Ctx.IsDormant = $true; $seat.Ctx.DaysSinceSignIn = 200
        $card = (Invoke-TpCard -Number '135' -Seat $seat)[0]
        $card.Text | Should -Match 'with no interactive sign-in'
        $card.Savings | Should -Be ([decimal]$Amount)
        $card.Confidence | Should -Be 'Review'
        $card.Text.Contains($script:tpSentence) | Should -Be $Asks
        if (-not $Asks) {
            Assert-TpHeld $card @('SPE_E5')
            $card.Text | Should -Match 'that conversion is not proposed while this is open\.'
        }
        $card.Text.Contains('This mailbox appears to exist only to forward email.') | Should -Be $Asks -Because 'a telephone service is more than forwarding'
    }

    It '130 keeps the protocol observation and proposes nothing on <Name>, log <Log>' -ForEach @(
        @{ Name = 'E5'; Skus = @('SPE_E5'); Log = 'none' }, @{ Name = 'E5'; Skus = @('SPE_E5'); Log = 'zeroDrCut' }
        @{ Name = 'E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV'); Log = 'zero' }, @{ Name = 'E7'; Skus = @('MICROSOFT_365_E7'); Log = 'none' }
    ) {
        $seat = New-TpSeat -Skus $Skus -Log $Log -Pop3
        $card = (Invoke-TpCard -Number '130' -Seat $seat)[0]
        Assert-TpHeld $card @($seat.Ctx.SkuList)
        $card.Text | Should -Match 'Email activity via legacy protocols only \(POP3'
        $card.Text | Should -Match 'verify this client authenticates via OAuth'
        $card.Text | Should -Not -Match 'better fit'
    }

    It '135 holds the <Kind> card on E5, log <Log>' -ForEach @(
        @{ Kind = 'external'; Internal = $false; Log = 'none' }, @{ Kind = 'external'; Internal = $false; Log = 'zeroDrCut' }, @{ Kind = 'internal'; Internal = $true; Log = 'none' }
    ) {
        $card = (Invoke-TpCard -Number '135' -Seat (New-TpSeat -Skus 'SPE_E5' -Log $Log -Forward -Internal:$Internal))[0]
        Assert-TpHeld $card @('SPE_E5')
        $card.Text | Should -Match 'forwards all mail to x@fabrikam\.example'
        if (-not $Internal) { $card.Text | Should -Match 'that conversion is not proposed while this is open\.' }
    }

    # Audit finding 29 holds the conversion on the mail, finding 32 on the telephone service: one card, both reasons, the telephone sentence once.
    It '135 states both reasons on a <Arm> card where the mailbox is in use (<Name>) and the telephone question is open, log <Log>' -ForEach @(
        foreach ($arm in 'low-mail', 'dormant', 'internal') {
            foreach ($log in 'zeroDrCut', 'none') {
                @{ Arm = $arm; Log = $log; Name = 'one send'; Send = '1'; Read = '0'; Says = 'recorded 1 send action during the reporting period\.' }
                @{ Arm = $arm; Log = $log; Name = 'one read'; Send = '0'; Read = '1'; Says = 'recorded 1 read action during the reporting period\.' }
                @{ Arm = $arm; Log = $log; Name = 'no send count'; Send = ''; Read = '0'; Says = 'gives no valid send count for this mailbox\.' }
            }
        }
    ) {
        $seat = New-TpSeat -Skus 'SPE_E5' -Log $Log -Forward -Internal:($Arm -eq 'internal')
        $seat.Ctx.Email.'Send Count' = $Send; $seat.Ctx.Email.'Read Count' = $Read
        if ($Arm -eq 'dormant') { $seat.Ctx.IsDormant = $true; $seat.Ctx.DaysSinceSignIn = 200 }
        $card = (Invoke-TpCard -Number '135' -Seat $seat)[0]
        Assert-TpHeld $card @('SPE_E5')
        $card.Text | Should -Match $Says
        [regex]::Matches($card.Text, 'Verify the telephone service of this account first\.').Count | Should -Be 1
        $card.Text | Should -Not -Match 'could handle forwarding alone|is an option' -Because 'a conversion the telephone service holds is not offered'
        if ($Arm -ne 'internal') { $card.Text | Should -Match 'that conversion is not proposed while this is open\.' }
    }

    It '(control) 130 and 135 book as before on an account without a voice license' {
        (Invoke-TpCard -Number '130' -Seat (New-TpSeat -Skus 'SPE_E3' -Log 'none' -Pop3))[0].Savings | Should -Be 434.04d
        $card = (Invoke-TpCard -Number '135' -Seat (New-TpSeat -Skus 'SPE_E3' -Log 'none' -Forward))[0]
        $card.Savings | Should -Be 476.04d
        $card.Confidence | Should -Be 'Medium'
    }
}

Describe 'Cards 090 and 091 write nothing beside a recorded call, whatever telephone license is held (owner decision 2026-12-30)' {
    # The gate is about the telephone SERVICE and answers None where no voice license is held. The recorded call itself contradicts
    # "0 Teams activity", so the two cards read that and not the state, as 256 does.
    It '<Card> on <Name>, log <Log>: no card' -ForEach @(
        foreach ($log in 'pstn', 'dr', 'conference', 'pstnCut', 'drCut') {
            @{ Card = '090'; Name = 'Microsoft 365 E3'; Skus = @('SPE_E3'); Log = $log }
            @{ Card = '090'; Name = 'Office 365 E3'; Skus = @('ENTERPRISEPACK'); Log = $log }
            @{ Card = '090'; Name = 'Office 365 E1'; Skus = @('STANDARDPACK'); Log = $log }
            @{ Card = '090'; Name = 'Business Premium'; Skus = @('SPB'); Log = $log }
            @{ Card = '090'; Name = 'E3 + a calling plan'; Skus = @('SPE_E3', 'MCOPSTN1'); Log = $log }
            @{ Card = '090'; Name = 'E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV'); Log = $log }
            @{ Card = '090'; Name = 'E3 + Teams Phone + a second Teams license'; Skus = @('SPE_E3', 'MCOEV', 'Microsoft_Teams_EEA_New'); Log = $log }
            @{ Card = '091'; Name = 'standalone Teams alone'; Skus = @('Microsoft_Teams_Enterprise_New'); Log = $log; Quiet = $true }
            @{ Card = '091'; Name = 'standalone Teams, bundled mailbox in use'; Skus = @('Microsoft_Teams_EEA_New'); Log = $log }
            @{ Card = '091'; Name = 'E3 without Teams + standalone Teams'; Skus = @('Microsoft_365_E3_(no_Teams)', 'Microsoft_Teams_Enterprise_New'); Log = $log; Quiet = $true }
            @{ Card = '091'; Name = 'standalone Teams + Teams Phone'; Skus = @('Microsoft_Teams_EEA_New', 'MCOEV'); Log = $log; Quiet = $true }
            @{ Card = '091'; Name = 'two standalone Teams licenses + Teams Phone'; Skus = @('Microsoft_Teams_EEA_New', 'Microsoft_Teams_Enterprise_New', 'MCOEV'); Log = $log; Quiet = $true }
        }
    ) {
        (Invoke-TpCard -Number $Card -Seat (New-TpSeat -Skus $Skus -Log $Log -Quiet:([bool]$Quiet))).Count | Should -Be 0
    }

    It '<Name>, <Shape>, log <Log>: the row books <Money> from <Earning>' -ForEach @(
        # A move to Office 365 E1 or Business Standard keeps Teams, so a row may go up.
        foreach ($log in 'pstn', 'conference', 'pstnCut') {
            foreach ($shape in 'active', 'dormant') {
                @{ Name = 'Office 365 E3'; Skus = @('ENTERPRISEPACK'); Shape = $shape; Log = $log; Money = 226.56d; Earning = 'E3_TO_E1' }
                @{ Name = 'Microsoft 365 E3'; Skus = @('SPE_E3'); Shape = $shape; Log = $log; Money = 371.64d; Earning = 'E3_TO_E1' }
                @{ Name = 'Microsoft 365 E3 + Entra ID P2'; Skus = @('SPE_E3', 'AAD_PREMIUM_P2'); Shape = $shape; Log = $log; Money = 404.40d; Earning = 'ENTRA_P2_DOWNGRADE,E3_TO_E1' }
                @{ Name = 'Business Premium'; Skus = @('SPB'); Shape = $shape; Log = $log; Money = 76.32d; Earning = 'BIZ_PREMIUM_WASTE'; Family = 'Business' }
                @{ Name = 'Office 365 E1'; Skus = @('STANDARDPACK'); Shape = $shape; Log = $log; Money = 0d; Earning = '' }
            }
            @{ Name = 'Microsoft Teams Enterprise alone'; Skus = @('Microsoft_Teams_Enterprise_New'); Shape = 'dormant'; Log = $log; Money = 0d; Earning = '' }
        }
        # Controls: a proven zero, an incomplete log and no log keep today's booking. Dormant without a call is 040's account.
        foreach ($log in 'zero', 'zeroCpCut', 'zeroDrOff', 'none') {
            @{ Name = 'Office 365 E3'; Skus = @('ENTERPRISEPACK'); Shape = 'active'; Log = $log; Money = 93.48d; Earning = 'TEAMS_UNBUNDLING' }
            @{ Name = 'Microsoft 365 E3 + Entra ID P2'; Skus = @('SPE_E3', 'AAD_PREMIUM_P2'); Shape = 'active'; Log = $log; Money = 71.64d; Earning = 'TEAMS_UNBUNDLING,ENTRA_P2_DOWNGRADE' }
            @{ Name = 'Business Premium'; Skus = @('SPB'); Shape = 'active'; Log = $log; Money = 33.84d; Earning = 'TEAMS_UNBUNDLING'; Family = 'Business' }
            @{ Name = 'E3 without Teams + standalone Teams, desktop apps only'; Skus = @('Microsoft_365_E3_(no_Teams)', 'Microsoft_Teams_Enterprise_New'); Shape = 'apps'; Log = $log; Money = 88.80d; Earning = 'TEAMS_STANDALONE_SHELFWARE' }
        }
        @{ Name = 'E3 without Teams + standalone Teams, desktop apps only'; Skus = @('Microsoft_365_E3_(no_Teams)', 'Microsoft_Teams_Enterprise_New'); Shape = 'apps'; Log = 'pstn'; Money = 0d; Earning = '' }
    ) {
        $seat = switch ($Shape) {
            'dormant' { New-TpShape -Shape dormant -Skus $Skus -Log $Log }
            'apps'    { $apps = New-TpSeat -Skus $Skus -Log $Log -Quiet; $apps.Ctx.UsesDesktop = $true; $apps.Ctx.HasAnyActivity = $true; $apps }
            default   { New-TpSeat -Skus $Skus -Log $Log }
        }
        if ($Family) { $seat.Tenant.TenantFamily = $Family }
        $run = Invoke-TpChain -Seat $seat
        $run.Earning | Should -Be $Earning
        $run.Money | Should -Be ([decimal]$Money)
        $called = $Log -in 'pstn', 'conference', 'pstnCut'
        @($run.Recs | Where-Object { $_.Tag -in 'TEAMS_UNBUNDLING', 'TEAMS_STANDALONE_SHELFWARE' }).Count | Should -Be $(if ($called) { 0 } else { 1 })
        @($run.Packages | Where-Object { $_ -in 'Swap to Teams-free suite (EEA)', 'Reclaim unused standalone Teams licenses' }).Count | Should -Be $(if ($called) { 0 } else { 1 })
    }
}
Describe 'Cards 125, 130 and 135 write nothing beside a recorded call either (owner decision 2026-12-30)' {
    # Each takes every license of the account, Teams included, and leaves at most an Exchange plan. Where 090 stops on a recorded call
    # these would otherwise step in with a larger figure. The call decides, not the gate's state: as in 090, 091 and 256.
    BeforeAll {
        function script:New-TpCallSeat {
            param([string]$Shape, [string[]]$Skus, [string]$Log)
            $forward = $Shape -like 'forward*' -or $Shape -eq 'popForward'
            $seat = if ($Shape -eq 'guest') { New-TpShape -Shape guest -Skus $Skus -Log $Log }
                    else { New-TpSeat -Skus $Skus -Log $Log -Pop3:($Shape -in 'pop', 'popForward') -Forward:$forward -Internal:($Shape -eq 'forwardInternal') -Quiet:($Shape -like 'guest*') }
            if ($Shape -like 'guest*') { $seat.Ctx.IsGuest = $true; $seat.Ctx.UserType = 'Guest' }
            if ($Shape -eq 'guestNoMailbox') { $seat.Ctx.MailboxType = ''; $seat.Ctx.MailboxSizeMB = $null }
            if ($Shape -eq 'forwardDormant') { $seat.Ctx.IsDormant = $true; $seat.Ctx.DaysSinceSignIn = 200 }
            $seat
        }
    }

    It '<Card> <Shape> on <Name>, log <Log>: no card, and one without the call' -ForEach @(
        foreach ($log in 'pstn', 'dr', 'conference', 'pstnCut', 'drCut') {
            foreach ($case in @(
                @{ Card = '125'; Shape = 'guest' }, @{ Card = '125'; Shape = 'guestIdle' }, @{ Card = '125'; Shape = 'guestNoMailbox' }, @{ Card = '130'; Shape = 'pop' }
                @{ Card = '135'; Shape = 'forward' }, @{ Card = '135'; Shape = 'forwardInternal' }, @{ Card = '135'; Shape = 'forwardDormant' })) {
                $case + @{ Name = 'Microsoft 365 E3'; Skus = @('SPE_E3'); Log = $log }
                $case + @{ Name = 'Microsoft 365 E5'; Skus = @('SPE_E5'); Log = $log }
                $case + @{ Name = 'E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV'); Log = $log }
            }
        }
        @{ Card = '125'; Shape = 'guest'; Name = 'a free license only'; Skus = @('FLOW_FREE'); Log = 'pstn' }
        @{ Card = '125'; Shape = 'guest'; Name = 'Office 365 E1'; Skus = @('STANDARDPACK'); Log = 'pstn' }
        @{ Card = '130'; Shape = 'pop'; Name = 'Office 365 E1'; Skus = @('STANDARDPACK'); Log = 'pstn' }
        @{ Card = '135'; Shape = 'forward'; Name = 'Exchange Online Plan 2'; Skus = @('EXCHANGEENTERPRISE'); Log = 'pstn' }
    ) {
        (Invoke-TpCard -Number $Card -Seat (New-TpCallSeat -Shape $Shape -Skus $Skus -Log $Log)).Count | Should -Be 0
        (Invoke-TpCard -Number $Card -Seat (New-TpCallSeat -Shape $Shape -Skus $Skus -Log none)).Count | Should -Be 1
    }

    It '<Shape> on <Name>, log <Log>: the row books <Money> from <Earning>' -ForEach @(
        # Before: 434.04, 476.04 or the whole price. What is left keeps Teams (Office 365 E1, Business Standard) or has nothing to do with it.
        foreach ($log in 'pstn', 'conference', 'pstnCut') {
            foreach ($shape in 'guest', 'guestIdle', 'pop', 'forward', 'popForward') {
                @{ Shape = $shape; Name = 'Microsoft 365 E3'; Skus = @('SPE_E3'); Log = $log; Money = 371.64d; Earning = 'E3_TO_E1' }
                @{ Shape = $shape; Name = 'Office 365 E3'; Skus = @('ENTERPRISEPACK'); Log = $log; Money = 226.56d; Earning = 'E3_TO_E1' }
                @{ Shape = $shape; Name = 'Business Premium'; Skus = @('SPB'); Log = $log; Money = 76.32d; Earning = 'BIZ_PREMIUM_WASTE'; Family = 'Business' }
                @{ Shape = $shape; Name = 'Office 365 E1'; Skus = @('STANDARDPACK'); Log = $log; Money = 0d; Earning = '' }
                @{ Shape = $shape; Name = 'Microsoft 365 F3'; Skus = @('SPE_F1'); Log = $log; Money = 0d; Earning = '' }
            }
            @{ Shape = 'guestNoMailbox'; Name = 'Microsoft 365 E3'; Skus = @('SPE_E3'); Log = $log; Money = 0d; Earning = '' }
            @{ Shape = 'guestNoMailbox'; Name = 'Business Premium'; Skus = @('SPB'); Log = $log; Money = 0d; Earning = ''; Family = 'Business' }
        }
        # Controls: a proven zero, an incomplete log and no log keep today's booking.
        foreach ($log in 'zero', 'zeroCpCut', 'zeroDrOff', 'none') {
            @{ Shape = 'guest'; Name = 'Microsoft 365 E3'; Skus = @('SPE_E3'); Log = $log; Money = 434.04d; Earning = 'TEAMS_UNBUNDLING,GUEST_REVIEW' }
            @{ Shape = 'guestNoMailbox'; Name = 'Microsoft 365 E3'; Skus = @('SPE_E3'); Log = $log; Money = 476.04d; Earning = 'TEAMS_UNBUNDLING,GUEST_REVIEW' }
            @{ Shape = 'pop'; Name = 'Exchange Online Plan 2'; Skus = @('EXCHANGEENTERPRISE'); Log = $log; Money = 40.80d; Earning = 'LEGACY_SERVICE' }
            @{ Shape = 'guest'; Name = 'Exchange Online Plan 2'; Skus = @('EXCHANGEENTERPRISE'); Log = $log; Money = 40.80d; Earning = 'GUEST_REVIEW' }
            @{ Shape = 'forward'; Name = 'Microsoft 365 E3'; Skus = @('SPE_E3'); Log = $log; Money = 476.04d; Earning = 'TEAMS_UNBUNDLING,FORWARDING_MAILBOX' }
        }
    ) {
        $seat = New-TpCallSeat -Shape $Shape -Skus $Skus -Log $Log
        if ($Family) { $seat.Tenant.TenantFamily = $Family }
        $run = Invoke-TpChain -Seat $seat
        $run.Earning | Should -Be $Earning
        $run.Money | Should -Be ([decimal]$Money)
        $called = $Log -in 'pstn', 'conference', 'pstnCut'
        @($run.Recs | Where-Object { $_.Tag -in 'GUEST_REVIEW', 'LEGACY_SERVICE', 'FORWARDING_MAILBOX' }).Count | Should -Be $(if ($called) { 0 } else { 1 })
        $titles = 'Reclaim guest-account licenses', 'Right-size legacy-protocol service accounts', 'Replace forward-only mailboxes'
        # A title the catalogue no longer carries would guard nothing and still pass.
        foreach ($title in $titles) { $title | Should -BeIn @($script:tpActions.Actions.Values | ForEach-Object { $_.Action }) }
        # Beside a booked 090 the account is filed in the Teams package, so only a card that earns alone shows its own.
        @($run.Packages | Where-Object { $_ -in $titles }).Count | Should -Be $(if ($called -or $Earning -match ',') { 0 } else { 1 })
    }

    It 'an open Exchange DLP question and a recorded call, <Shape> on <Name>: nothing steps in' -ForEach @(
        foreach ($shape in 'guest', 'pop', 'forward') {
            @{ Shape = $shape; Name = 'Microsoft 365 E3'; Skus = @('SPE_E3') }; @{ Shape = $shape; Name = 'Office 365 E3'; Skus = @('ENTERPRISEPACK') }; @{ Shape = $shape; Name = 'Microsoft 365 F3'; Skus = @('SPE_F1') }
        }
    ) {
        $money = foreach ($log in 'pstn', 'none') {
            $seat = New-TpCallSeat -Shape $Shape -Skus $Skus -Log $Log
            $seat.Tenant.ComplianceData = @{ Loaded = $false; DlpReadState = 'Failed' }
            $run = Invoke-TpChain -Seat $seat
            if ($log -eq 'pstn') { @($run.Recs | Where-Object { $_.Tag -in 'GUEST_REVIEW', 'LEGACY_SERVICE', 'FORWARDING_MAILBOX' }).Count | Should -Be 0 }
            $run.Money
        }
        $money[0] | Should -BeLessOrEqual $money[1] -Because 'a card that is gone no longer says that the DLP question is open'
    }

    It 'a guest of unknown mailbox type with a Teams Rooms license keeps the classification card, log <Log>' -ForEach @(
        @{ Log = 'pstn'; Tags = 'GUEST_ROOM_REVIEW'; Money = 0d }, @{ Log = 'none'; Tags = 'GUEST_REVIEW,GUEST_ROOM_REVIEW'; Money = 476.04d }
    ) {
        $seat = New-TpCallSeat -Shape guestNoMailbox -Skus @('SPE_E3', 'Microsoft_Teams_Rooms_Pro') -Log $Log
        $cards = @(Invoke-TpCard -Number '125' -Seat $seat | ForEach-Object { $_ })   # two cards come back as one array
        (@($cards.Tag | ForEach-Object { if ($_) { $_ } else { 'GUEST_REVIEW' } } | Sort-Object) -join ',') | Should -BeExactly $Tags
        $review = @($cards | Where-Object { $_.Tag -eq 'GUEST_ROOM_REVIEW' })[0]
        $review.Savings | Should -Be 0
        $review.Text | Should -Match 'Confirm whether this account serves a Teams Rooms device before reclaiming its Rooms license\.'
        # That sentence announces the guest card that follows it, so it goes with the card.
        $review.Text.Contains('The other paid licenses on the account are assessed as they would be on any guest account.') | Should -Be ($Log -eq 'none')
        (Invoke-TpChain -Seat $seat).Money | Should -Be ([decimal]$Money)
    }
}

Describe 'A recorded call and the calendar together: cards 091 and 135 (owner decisions 2026-12-30)' {
    # Each evidence stops the card alone, and neither may bring back what the other took away.
    BeforeAll {
        function script:New-TpCalendarSeat {
            param([string]$Card, [string]$Calendar, [string]$Log, [switch]$Mail)
            $seat = if ($Card -eq '135') { New-TpSeat -Skus @('SPE_E3') -Log $Log -Forward } else { New-TpSeat -Skus @('Microsoft_Teams_EEA_New') -Log $Log -Quiet:(-not $Mail) }
            # Desktop apps keep 050 off the account; 091 does not count them.
            if ($Card -eq '091') { $seat.Ctx.UsesDesktop = $true; $seat.Ctx.HasAnyActivity = $true }
            if ($Calendar -ne 'absent') {
                $count = switch ($Calendar) { 'used' { 9 } 'unread' { '' } 'zero' { 0 } default { throw "unknown calendar $Calendar" } }
                $seat.Ctx.Email | Add-Member -NotePropertyName 'Meeting Created Count' -NotePropertyValue $count
                $seat.Ctx.Email | Add-Member -NotePropertyName 'Meeting Interacted Count' -NotePropertyValue 0
            }
            (Get-LoaCalendarUseReading -Ctx $seat.Ctx).State | Should -Be @{ used = 'Used'; unread = 'ValueUnread'; zero = 'Measured'; absent = 'ColumnAbsent' }[$Calendar]
            $seat
        }
    }

    It '091, calendar <Calendar>, log <Log>: <Cards> card(s), the row books <Money>' -ForEach @(
        foreach ($calendar in 'used', 'unread', 'zero', 'absent') {
            foreach ($log in 'pstn', 'conference', 'pstnCut') { @{ Calendar = $calendar; Log = $log; Cards = 0; Money = 0d } }
            foreach ($log in 'zero', 'none') {
                $books = $calendar -in 'zero', 'absent'
                @{ Calendar = $calendar; Log = $log; Cards = [int]$books; Money = $(if ($books) { 88.80d } else { 0d }) }
            }
        }
    ) {
        $run = Invoke-TpChain -Seat (New-TpCalendarSeat -Card '091' -Calendar $Calendar -Log $Log)
        @($run.Recs | Where-Object { $_.Tag -eq 'TEAMS_STANDALONE_SHELFWARE' }).Count | Should -Be $Cards
        $run.Money | Should -Be ([decimal]$Money)
        @($run.Packages | Where-Object { $_ -eq 'Reclaim unused standalone Teams licenses' }).Count | Should -Be $Cards
    }

    It '091 with the bundled mailbox in use, calendar <Calendar>, log <Log>: <Cards> EUR 0 card(s)' -ForEach @(
        # The calendar leaves this EUR 0 review card alone; the call does not.
        foreach ($calendar in 'used', 'unread', 'zero') { @{ Calendar = $calendar; Log = 'pstn'; Cards = 0 }; @{ Calendar = $calendar; Log = 'none'; Cards = 1 } }
    ) {
        $run = Invoke-TpChain -Seat (New-TpCalendarSeat -Card '091' -Calendar $Calendar -Log $Log -Mail)
        @($run.Recs | Where-Object { $_.Tag -eq 'TEAMS_STANDALONE_SHELFWARE' }).Count | Should -Be $Cards
        $run.Money | Should -Be 0d
    }

    It '135 beside a meeting count that cannot be read, log <Log>: <Cards> card(s), none of them booked' -ForEach @(
        @{ Log = 'pstn'; Cards = 0 }, @{ Log = 'pstnCut'; Cards = 0 }, @{ Log = 'none'; Cards = 1 }
    ) {
        $run = Invoke-TpChain -Seat (New-TpCalendarSeat -Card '135' -Calendar unread -Log $Log)
        $card = @($run.Recs | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' })
        $card.Count | Should -Be $Cards
        foreach ($c in $card) { $c.Savings | Should -BeOfType ([decimal]); $c.Savings | Should -Be 0 }
        # Control: the same account with a measured-zero calendar and no call books the conversion.
        (Invoke-TpChain -Seat (New-TpCalendarSeat -Card '135' -Calendar zero -Log none)).Earning | Should -Match 'FORWARDING_MAILBOX'
    }
}

Describe 'The whole scenario set, the row and the remediation package (audit finding 32)' {
    It '<Name>, log <Log>: the row books <Money> from <Earning>' -ForEach @(
        foreach ($log in 'pstn', 'dr') {
            @{ Name = 'Microsoft 365 E5'; Skus = @('SPE_E5'); Log = $log; Money = 77.28d; Earning = 'AUDIO_CONF_SHELFWARE' }
            @{ Name = 'Office 365 E5'; Skus = @('ENTERPRISEPREMIUM'); Log = $log; Money = 0d; Earning = '' }
            @{ Name = 'E5 without Teams + standalone Teams'; Skus = @('Microsoft_365_E5_(no_Teams)', 'Microsoft_Teams_EEA_New'); Log = $log; Money = 0d; Earning = '' }
        }
        foreach ($log in 'pstnCut', 'conference', 'none', 'zeroDrCut') {
            @{ Name = 'Microsoft 365 E5'; Skus = @('SPE_E5'); Log = $log; Money = 0d; Earning = '' }
            @{ Name = 'Office 365 E5'; Skus = @('ENTERPRISEPREMIUM'); Log = $log; Money = 0d; Earning = '' }
            @{ Name = 'E5 without Teams + standalone Teams'; Skus = @('Microsoft_365_E5_(no_Teams)', 'Microsoft_Teams_EEA_New'); Log = $log; Money = 0d; Earning = '' }
        }
        @{ Name = 'E5 on POP3'; Skus = @('SPE_E5'); Log = 'pstn'; Money = 77.28d; Earning = 'AUDIO_CONF_SHELFWARE'; Pop3 = $true }
        @{ Name = 'E5 on POP3, forward-only'; Skus = @('SPE_E5'); Log = 'pstn'; Money = 77.28d; Earning = 'AUDIO_CONF_SHELFWARE'; Pop3 = $true; Forward = $true }
        @{ Name = 'E5 on POP3, forward-only, without card 130'; Skus = @('SPE_E5'); Log = 'pstn'; Money = 77.28d; Earning = 'AUDIO_CONF_SHELFWARE'; Pop3 = $true; Forward = $true; Without = @('LEGACY_SERVICE') }
        @{ Name = 'E3 + Teams Phone on POP3'; Skus = @('SPE_E3', 'MCOEV'); Log = 'zero'; Money = 371.64d; Earning = 'E3_TO_E1'; Pop3 = $true }
        @{ Name = 'E3 + Teams Phone: Office 365 E1 keeps Teams'; Skus = @('SPE_E3', 'MCOEV'); Log = 'pstn'; Money = 371.64d; Earning = 'E3_TO_E1' }
        @{ Name = 'E3 + Teams + Teams Phone: 070 removes the Teams license first'; Skus = @('SPE_E3', 'Microsoft_Teams_EEA_New', 'MCOEV'); Log = 'zero'; Money = 460.44d; Earning = 'DUPLICATE,E3_TO_E1' }
        @{ Name = 'E5 without Teams + Teams + Teams Phone: 070 removes the phone license first'; Skus = @('Microsoft_365_E5_(no_Teams)', 'Microsoft_Teams_EEA_New', 'MCOEV'); Log = 'zero'; Money = 104.40d; Earning = 'DUPLICATE' }
        @{ Name = 'E5 without Audio Conferencing'; Skus = @('SPE_E5_NOPSTNCONF'); Log = 'pstn'; Money = 0d; Earning = '' }
        @{ Name = 'E5 with Calling Minutes'; Skus = @('SPE_E5_CALLINGMINUTES'); Log = 'zero'; Money = 0d; Earning = '' }
    ) {
        foreach ($order in @(, $Skus) + @(, @($Skus[-1..-($Skus.Count)]))) {
            $run = Invoke-TpChain -Seat (New-TpSeat -Skus $order -Log $Log -Pop3:([bool]$Pop3) -Forward:([bool]$Forward)) -Without @($Without | Where-Object { $_ })
            $run.Money | Should -Be ([decimal]$Money)
            $run.Earning | Should -Be $Earning
            @($run.Packages | Where-Object { $_ -in $script:tpUnsafe }) | Should -BeNullOrEmpty
        }
    }

    It '(control) <Name>, proven zero: books <Money> from <Earning> and packages <Package>' -ForEach @(
        @{ Name = 'Microsoft 365 E5'; Skus = @('SPE_E5'); Money = 93.48d; Earning = 'TEAMS_UNBUNDLING'; Package = 'Swap to Teams-free suite (EEA)' }
        @{ Name = 'Office 365 E5'; Skus = @('ENTERPRISEPREMIUM'); Money = 93.36d; Earning = 'TEAMS_UNBUNDLING'; Package = 'Swap to Teams-free suite (EEA)' }
        @{ Name = 'E5 without Teams + standalone Teams'; Skus = @('Microsoft_365_E5_(no_Teams)', 'Microsoft_Teams_EEA_New'); Money = 597.00d; Earning = 'EXO_ONLY_DOWNGRADE'; Package = 'Downgrade suite to standalone Exchange' }
        @{ Name = 'E5 on POP3, forward-only'; Skus = @('SPE_E5'); Money = 732.48d; Earning = 'TEAMS_UNBUNDLING,FORWARDING_MAILBOX'; Package = 'Swap to Teams-free suite (EEA)'; Pop3 = $true; Forward = $true }
    ) {
        $run = Invoke-TpChain -Seat (New-TpSeat -Skus $Skus -Pop3:([bool]$Pop3) -Forward:([bool]$Forward))
        $run.Earning | Should -Be $Earning
        $run.Money | Should -Be ([decimal]$Money)
        $run.Packages | Should -Contain $Package
    }

    It 'a package that mixes a held and a booked account acts on the booked one only' {
        $rows = foreach ($log in 'none', 'zero') { (Invoke-TpChain -Seat (New-TpSeat -Skus 'SPE_E5' -Log $log)).Row }
        $rows[0].'User Principal Name' = 'held@contoso.com'
        $swap = @((Get-TpPlan $rows).Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Action -eq 'Swap to Teams-free suite (EEA)' })
        $swap.Count | Should -Be 1
        @($swap[0].Users | ForEach-Object { $_.UPN }) | Should -Be @($script:tpUpn)
    }

    # Register item 38 (owner decision 2026-12-30): 090 now looks at the suite the duplicate finding leaves, here the edition with Calling Minutes, and no longer at the one being
    # removed. The telephone gate holds that swap (a calling-minutes edition beside the built-in Phone System), so the card is a EUR 0 review that is not filed in any package.
    It 'the check #453 left open: beside a duplicate, 090 looks at the suite that stays and is held for the telephone service; the package removes that duplicate and proposes no Teams swap, in either order' {
        foreach ($order in @(, @('SPE_E5', 'SPE_E5_CALLINGMINUTES')) + @(, @('SPE_E5_CALLINGMINUTES', 'SPE_E5'))) {
            $run = Invoke-TpChain -Seat (New-TpSeat -Skus $order)
            $swap = @($run.Recs | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' })
            $swap.Count | Should -Be 1
            $swap[0].Savings | Should -BeOfType ([decimal])
            $swap[0].Savings | Should -Be 0d
            $swap[0].Confidence | Should -BeExactly 'Review'
            $swap[0].Tier | Should -Be 2
            $swap[0].Metadata['RemediationIneligible'] | Should -BeTrue
            @($swap[0].Metadata['TeamsPhoneBlockedSkus']) | Should -Be @('SPE_E5_CALLINGMINUTES') -Because 'the held swap is of the suite 070 did not put forward'
            $swap[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'a held card claims no license'
            $run.Money | Should -Be 732.48d
            $run.Earning | Should -Be 'DUPLICATE'
            $run.Packages | Should -Be @('Remove suite-covered standalone licenses')
        }
    }
    It '(control) one E5 with Calling Minutes and no duplicate: 090 is held for the telephone service the same way and nothing is packaged' {
        $run = Invoke-TpChain -Seat (New-TpSeat -Skus 'SPE_E5_CALLINGMINUTES')
        $swap = @($run.Recs | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' })
        $swap.Count | Should -Be 1
        $swap[0].Savings | Should -Be 0d
        @($swap[0].Metadata['TeamsPhoneBlockedSkus']) | Should -Be @('SPE_E5_CALLINGMINUTES')
        $run.Money | Should -Be 0d
    }
}

Describe 'A removal asks the telephone gate too (finding 32, the remaining routes)' {
    It '<Name>: <State>' -ForEach @(
        # The licenses of a shared phone and of a call queue or auto attendant prove a telephone service only where the change takes them away.
        @{ Name = 'a resource account loses its license'; Skus = @('PHONESYSTEM_VIRTUALUSER'); Log = 'zero'; State = 'Held' }
        @{ Name = 'a resource account loses its license, calls recorded'; Skus = @('PHONESYSTEM_VIRTUALUSER'); Log = 'pstn'; State = 'Calls' }
        @{ Name = 'a resource account with a calling plan'; Skus = @('PHONESYSTEM_VIRTUALUSER', 'MCOPSTN2'); Log = 'none'; State = 'Held' }
        @{ Name = 'a call queue account that also holds E3'; Skus = @('SPE_E3', 'PHONESYSTEM_VIRTUALUSER'); Log = 'zero'; State = 'Held' }
        @{ Name = 'an auto attendant account that also holds E5'; Skus = @('SPE_E5', 'PHONESYSTEM_VIRTUALUSER'); Log = 'zero'; State = 'Held' }
        @{ Name = 'a shared phone'; Skus = @('MCOCAP'); Log = 'zero'; State = 'Held' }
        @{ Name = 'a shared phone beside Exchange Online Plan 1'; Skus = @('MCOCAP', 'EXCHANGESTANDARD'); Log = 'none'; State = 'Held' }
        @{ Name = 'only E3 goes from a call queue account'; Skus = @('SPE_E3', 'PHONESYSTEM_VIRTUALUSER'); Removed = @('SPE_E3'); Log = 'none'; State = 'None' }
        @{ Name = 'a calling plan goes while calls were recorded'; Skus = @('SPE_E3', 'MCOPSTN1'); Log = 'pstn'; State = 'Calls' }
        @{ Name = 'a calling plan stays while calls were recorded'; Skus = @('SPE_E3', 'MCOPSTN1'); Removed = @('SPE_E3'); Log = 'pstn'; State = 'None' }
        @{ Name = 'a calling plan without Phone System and without a call'; Skus = @('SPE_E3', 'MCOPSTN1'); Log = 'zero'; State = 'None' }
        @{ Name = 'E3 + Teams Phone, quiet'; Skus = @('SPE_E3', 'MCOEV'); Log = 'zero'; State = 'Held' }
        @{ Name = 'E5 + calling plan, quiet'; Skus = @('SPE_E5', 'MCOPSTN1'); Log = 'zero'; State = 'Held' }
        @{ Name = 'E5 alone, quiet'; Skus = @('SPE_E5'); Log = 'zero'; State = 'Quiet' }
        @{ Name = 'E5 alone, no log'; Skus = @('SPE_E5'); Log = 'none'; State = 'Held' }
        @{ Name = 'E3 without a telephone license, a conference recorded'; Skus = @('SPE_E3'); Log = 'conference'; State = 'None' }
    ) {
        $gone = if ($Removed) { $Removed } else { $Skus }
        $gate = Get-TpGate -Skus $Skus -Removed $gone -Log $Log
        $gate.State | Should -BeExactly $State
        $gate.Blocked | Should -Be ($State -in 'Held', 'Calls')
        if ($gate.Blocked) { $gate.Note | Should -Match 'Verify the telephone service of this account first\.$' }
    }

    It 'a Teams Rooms license keeps the telephone service of a room device (<Room>) and never that of a person' -ForEach @(@{ Room = $true; State = 'Kept' }, @{ Room = $false; State = 'Held' }) {
        $ctx = [UserContext]::new(); $ctx.UPN = $script:tpUpn; $ctx.SkuList = @('SPE_E5', 'Microsoft_Teams_Rooms_Pro'); $ctx.IsRoomOrEquipment = $Room
        $tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:tpSku; AvailableData = [string[]]@('ActivityData'); UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = @{} }
        (Get-LoaTeamsPhoneGate -Ctx $ctx -Tenant $tenant -PriorResults @{} -RemovedSkus @('SPE_E5')).State | Should -BeExactly $State
    }

    It 'every license 080 can move to keeps the Teams position of the source and none includes Phone System, so one answer serves all its cards' {
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:tpRoot 'scenarios\080-FrontlinePipeline.ps1'), [ref]$null, [ref]$errors)
        @($errors).Count | Should -Be 0
        $assigned = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -match '^\$(f3TargetSku|f1TargetSku|e3TargetSku|cpcE3Sku080|rescueSku)$' }, $true))
        $named = @($assigned | ForEach-Object { $_.Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) } | ForEach-Object { $_.Value } | Sort-Object -Unique)
        # A new variable for a target has to join the list above: every *Sku variable of the file that is set to a part number is one of them.
        $others = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -match '^\$\w*(Target|Rescue|E3|F3|F1)\w*Sku(080)?$' }, $true) | ForEach-Object { $_.Left.Extent.Text } | Sort-Object -Unique)
        ($others -join ',') | Should -BeExactly '$cpcE3Sku080,$e3TargetSku,$f1TargetSku,$f3TargetSku,$rescueSku,$targetSku'
        $copies = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$targetSku' }, $true) | ForEach-Object { $_.Right.Extent.Text } | Sort-Object -Unique)
        ($copies -join ',') | Should -BeExactly '$f1TargetSku,$f3TargetSku' -Because '$targetSku only repeats a target named above'
        $with = 'SPE_F1', 'M365_F1', 'SPE_E3', 'STANDARDPACK', 'O365_BUSINESS_ESSENTIALS'
        $without = 'Microsoft_365_F3_EEA_(no_Teams)', 'Microsoft_365_F1_EEA_(no_Teams)', 'Microsoft_365_E3_(no_Teams)', 'Office_365_E1_(no_Teams)', 'Microsoft_365_Business_Basic_EEA_(no_Teams)'
        ($named -join ',') | Should -BeExactly ((@($with + $without) | Sort-Object -Unique) -join ',')
        foreach ($sku in $with + $without) {
            (Get-TpGate -Skus @('SPE_E5', 'MCOEV') -Removed @('SPE_E5') -Targets @($sku) -Log pstn).State | Should -BeExactly $(if ($sku -in $with) { 'Kept' } else { 'Calls' }) -Because $sku
            (Get-TpGate -Skus @('SPE_E5') -Removed @('SPE_E5') -Targets @($sku) -Log pstn).State | Should -BeExactly 'Calls' -Because "$sku has no Phone System"
        }
    }

    It 'keeps the two reasons apart: Exchange DLP <Dlp>, telephone <Phone>' -ForEach @(
        @{ Dlp = $true; Phone = $true }, @{ Dlp = $true; Phone = $false }, @{ Dlp = $false; Phone = $true }, @{ Dlp = $false; Phone = $false }
    ) {
        $seat = New-TpShape -Shape disabled -Skus @('SPE_E5') -Log $(if ($Phone) { 'pstn' } else { 'zero' })
        $seat.Ctx.ForwardingTarget = 'x@fabrikam.example'   # never a dead account, so the Exchange DLP question is asked
        if ($Dlp) { $seat.Tenant.ComplianceData = @{ Loaded = $false } }
        $gate = Get-LoaRemovalGate -Ctx $seat.Ctx -Tenant $seat.Tenant -PriorResults @{} -RemovedSkus @('SPE_E5')
        $gate.Blocked | Should -Be ($Dlp -or $Phone)
        $gate.DlpBlocked | Should -Be $Dlp
        $gate.Phone.Blocked | Should -Be $Phone
        if (-not $gate.Blocked) { return }
        $rec = New-TpPrior -Tag 'DISABLED_ACCOUNT' -Savings 732.48 -Flagged @('SPE_E5')
        Set-LoaRemovalHold -Rec $rec -Gate $gate -RemovedSkus @('SPE_E5') -Lead 'Account sign-in is blocked.'
        $rec.Savings | Should -Be 0
        $rec.Tier | Should -Be 2
        $rec.Metadata['RemediationIneligible'] | Should -BeTrue
        $rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $rec.Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -Be $Dlp
        $rec.Metadata.ContainsKey('TeamsPhoneBlockedSkus') | Should -Be $Phone
    }

    It 'only the question that blocks speaks on a held card, and a missing tenant does not stop the card' {
        $dlp = [PSCustomObject]@{ Blocked = $false; Note = ' Another license keeps the right.' }
        (Join-LoaRemovalGate -Dlp $dlp -Phone ([PSCustomObject]@{ Blocked = $true; Note = ' Calls were recorded.' })).Note | Should -BeExactly ' Calls were recorded.'
        (Join-LoaRemovalGate -Dlp $dlp -Phone ([PSCustomObject]@{ Blocked = $false; Note = ' Quiet.' })).Note | Should -BeExactly ' Another license keeps the right.'
        $dlp.Blocked = $true
        (Join-LoaRemovalGate -Dlp $dlp -Phone ([PSCustomObject]@{ Blocked = $true; Note = ' Calls were recorded.' })).Note | Should -BeExactly ' Another license keeps the right. Calls were recorded.'
        $seat = New-TpShape -Shape disabled -Skus @('SPE_E3', 'MCOEV') -Log zero
        (Get-LoaRemovalGate -Ctx $seat.Ctx -Tenant $null -PriorResults @{} -RemovedSkus @('SPE_E3', 'MCOEV')).Phone.Blocked | Should -BeTrue
    }

    It 'the remediation plan explains the right-sizing block in the words of the model' {
        $model = [System.IO.File]::ReadAllText((Join-Path $script:tpRoot 'modules\TargetLicense.psm1'))
        $plan = [System.IO.File]::ReadAllText((Join-Path $script:tpRoot 'postprocess\M365-RemediationPlan.ps1'))
        $fact = [regex]::Match($model, "TlTelephoneFact = '([^']+)'").Groups[1].Value
        $fact | Should -Not -BeNullOrEmpty
        [regex]::Match($plan, "'TELEPHONE_SERVICE': '([^']+)'").Groups[1].Value | Should -BeExactly $fact
    }
}

Describe 'Every card that removes or replaces a suite, per call log (finding 32, the remaining routes)' {
    It '<Card> <Shape>, <Name>, log <Log>: held' -ForEach @(
        foreach ($case in @(
            @{ Card = '010'; Shape = 'disabled'; Tag = 'DISABLED_ACCOUNT' }, @{ Card = '010'; Shape = 'disabledShared'; Tag = 'DISABLED_SHARED_MAILBOX' }
            @{ Card = '020'; Shape = 'shared'; Tag = 'SHARED_MAILBOX' }, @{ Card = '025'; Shape = 'sharedBig'; Tag = 'NON_HUMAN_PREMIUM' }
            @{ Card = '030'; Shape = 'never'; Tag = 'NEVER_SIGNED_IN' }, @{ Card = '040'; Shape = 'dormant'; Tag = 'DORMANT' }, @{ Card = '040'; Shape = 'dormantAdmin'; Tag = 'DORMANT_ADMIN' }
            @{ Card = '040'; Shape = 'dormantAdminBot'; Tag = 'AUTOMATION_ACCOUNT' }
            @{ Card = '050'; Shape = 'idleFlat'; Tag = 'NO_ACTIVITY' }, @{ Card = '050'; Shape = 'sync'; Tag = 'BACKGROUND_SYNC' }
            @{ Card = '125'; Shape = 'guest'; Tag = 'GUEST_REVIEW' }, @{ Card = '160'; Shape = 'room'; Tag = 'ROOM_EQUIPMENT' }
        )) {
            foreach ($stack in @(@{ Name = 'E5'; Skus = @('SPE_E5'); Logs = @('none', 'zeroDrCut') }, @{ Name = 'E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV'); Logs = @('zero', 'none') }, @{ Name = 'E5 + calling plan'; Skus = @('SPE_E5', 'MCOPSTN1'); Logs = @('zero') })) {
                foreach ($log in $stack.Logs) { $case + @{ Name = $stack.Name; Skus = $stack.Skus; Log = $log } }
            }
            # A recorded call contradicts 030, 040 and 050 (covered below), and 125 (its own Describe).
            if ($case.Card -notin '030', '040', '050', '125') { $case + @{ Name = 'E5'; Skus = @('SPE_E5'); Log = 'pstn' }; $case + @{ Name = 'E5'; Skus = @('SPE_E5'); Log = 'drCut' }; $case + @{ Name = 'E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV'); Log = 'pstn' } }
        }
        @{ Card = '050'; Shape = 'idle'; Tag = 'NO_ACTIVITY'; Name = 'E5'; Skus = @('SPE_E5'); Log = 'none' }
        @{ Card = '050'; Shape = 'idle'; Tag = 'NO_ACTIVITY'; Name = 'E5 + calling plan'; Skus = @('SPE_E5', 'MCOPSTN1'); Log = 'zero' }
        @{ Card = '050'; Shape = 'idleCloudPc'; Tag = 'NO_ACTIVITY'; Name = 'E5 + Cloud PC'; Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB'); Log = 'none' }
        @{ Card = '050'; Shape = 'idleArchive'; Tag = 'NO_ACTIVITY'; Name = 'E5 with an archive E1 cannot hold'; Skus = @('SPE_E5'); Log = 'none' }
        @{ Card = '050'; Shape = 'idleNoApps'; Tag = 'NO_ACTIVITY'; Name = 'E5, app usage unread'; Skus = @('SPE_E5'); Log = 'none' }
        @{ Card = '050'; Shape = 'idleCpcNoApps'; Tag = 'NO_ACTIVITY'; Name = 'E5 + Cloud PC, app usage unread'; Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB'); Log = 'none' }
        @{ Card = '160'; Shape = 'roomSignIn'; Tag = 'ROOM_EQUIPMENT'; Name = 'E5'; Skus = @('SPE_E5'); Log = 'none' }
        @{ Card = '160'; Shape = 'roomSignIn'; Tag = 'ROOM_EQUIPMENT'; Name = 'E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV'); Log = 'zero' }
        @{ Card = '080'; Shape = 'web'; Tag = 'FRONTLINE_BLOCKED'; Name = 'E5'; Skus = @('SPE_E5'); Log = 'none' }
        @{ Card = '080'; Shape = 'web'; Tag = 'FRONTLINE_BLOCKED'; Name = 'E5'; Skus = @('SPE_E5'); Log = 'pstn' }
        @{ Card = '080'; Shape = 'web'; Tag = 'FRONTLINE_BLOCKED'; Name = 'E5 without Teams + Teams'; Skus = @('Microsoft_365_E5_(no_Teams)', 'Microsoft_Teams_EEA_New'); Log = 'pstn' }
        @{ Card = '080'; Shape = 'webArchive'; Tag = 'FRONTLINE_BLOCKED'; Name = 'E5'; Skus = @('SPE_E5'); Log = 'pstn' }
        @{ Card = '080'; Shape = 'webArchive'; Tag = 'FRONTLINE_BLOCKED'; Name = 'Office 365 E5'; Skus = @('ENTERPRISEPREMIUM'); Log = 'none' }
    ) {
        $cards = Invoke-TpCard -Number $Card -Seat (New-TpShape -Shape $Shape -Skus $Skus -Log $Log)
        @($cards | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0
        $held = @($cards | Where-Object { $_.Tag -eq $Tag -or (-not $_.Tag -and $Card -in '025', '030', '040', '125', '160') })
        $held.Count | Should -Be 1
        $rec = $held[0]
        $rec.Savings | Should -Be 0
        $rec.Tier | Should -Be 2
        $rec.Confidence | Should -Be 'Review'
        $rec.Metadata['RemediationIneligible'] | Should -BeTrue
        @($rec.Metadata['TeamsPhoneBlockedSkus'] | Where-Object { $_ }).Count | Should -BeGreaterThan 0
        foreach ($key in 'FlaggedSkus', 'SwapTargetSku', 'WholeStackRemovedSkus', 'HoldBlocked', 'RightSizeTargetSku', 'ClaimsUnassessedCost') { $rec.Metadata.ContainsKey($key) | Should -BeFalse -Because "a held card claims nothing ($key)" }
        $rec.Text | Should -Match 'Verify the telephone service of this account first\.'
        $rec.Text | Should -Not -Match '(?i)savings:|candidate for removal|consider removing|reassigning the license|remove the license entirely|may be worth considering|would free|comparison only|considering license removal|consider Exchange Online Plan 2|/mo\)'
        $rec.Text | Should -Not -Match ([regex]::Escape($script:tpSentence))
        foreach ($key in 'ArchiveCapacityBasis', 'RequiredArchiveSkus') { $rec.Metadata.ContainsKey($key) | Should -BeFalse -Because 'it describes a target that is not proposed' }
        if ($Shape -eq 'idleArchive') { $rec.Text | Should -Match 'service of this account first\. The move is also not viable as it stands: an active archive mailbox is provisioned' }
        if ($Shape -like '*NoApps') { $rec.Text | Should -Match 'app usage could not be measured this run'; $rec.Text | Should -Not -Match 'No M365 workload activity detected' }
    }

    It '<Card> <Shape>, E5 with two complete logs and no call: books <Amount> at Review and asks to verify the number once' -ForEach @(
        @{ Card = '010'; Shape = 'disabled'; Tag = 'DISABLED_ACCOUNT'; Amount = 732.48d }, @{ Card = '010'; Shape = 'disabledShared'; Tag = 'DISABLED_SHARED_MAILBOX'; Amount = 732.48d }
        @{ Card = '020'; Shape = 'shared'; Tag = 'SHARED_MAILBOX'; Amount = 732.48d }, @{ Card = '025'; Shape = 'sharedBig'; Tag = 'NON_HUMAN_PREMIUM'; Amount = 649.68d }
        @{ Card = '030'; Shape = 'never'; Tag = 'NEVER_SIGNED_IN'; Amount = 732.48d }, @{ Card = '040'; Shape = 'dormant'; Tag = 'DORMANT'; Amount = 732.48d }, @{ Card = '040'; Shape = 'dormantAdmin'; Tag = 'DORMANT_ADMIN'; Amount = 732.48d }
        @{ Card = '050'; Shape = 'idle'; Tag = 'NO_ACTIVITY'; Amount = 628.08d }, @{ Card = '050'; Shape = 'idleFlat'; Tag = 'NO_ACTIVITY'; Amount = 732.48d }, @{ Card = '050'; Shape = 'sync'; Tag = 'BACKGROUND_SYNC'; Amount = 732.48d }
        @{ Card = '080'; Shape = 'web'; Tag = 'FRONTLINE'; Amount = 623.4d }, @{ Card = '080'; Shape = 'webArchive'; Tag = 'FRONTLINE_RESCUE'; Amount = 628.08d }
        @{ Card = '160'; Shape = 'room'; Tag = 'ROOM_EQUIPMENT'; Amount = 732.48d }
    ) {
        $run = Invoke-TpChain -Seat (New-TpShape -Shape $Shape -Skus @('SPE_E5') -Log zero)
        $cards = @($run.Recs | Where-Object { $_.Tag -eq $Tag -and $_.Savings -gt 0 })
        $cards.Count | Should -Be 1
        $cards[0].Savings | Should -Be $Amount
        $cards[0].Confidence | Should -Be 'Review'
        ([regex]::Matches($cards[0].Text, [regex]::Escape($script:tpSentence))).Count | Should -Be 1
        # The dashboards lift a callout out of the bullets and read the amount from a closing money sentence: both stay behind the request.
        $at = $cards[0].Text.IndexOf($script:tpSentence)
        foreach ($mark in 'IMPORTANT: ', 'CAUTION: ', 'Potential savings: ', 'Potential annual savings: ') { $p0 = $cards[0].Text.IndexOf($mark); if ($p0 -ge 0) { $at | Should -BeLessThan $p0 -Because $mark } }
        $run.Money | Should -BeGreaterOrEqual $Amount
    }

    It 'explains the existing quiet verification on a real <_> recovery without changing its booking' -ForEach 'disabled','never','dormant','dormantAdmin' {
        Import-Module "$PSScriptRoot/../modules/AssessmentText.psm1"
        $seat = New-TpShape -Shape $_ -Skus @('SPE_E5') -Log zero
        $seat.Ctx.TelephoneActivityEvidence = Get-LoaTelephoneActivityEvidence -Ctx $seat.Ctx -Tenant $seat.Tenant
        $run = Invoke-TpChain -Seat $seat
        Add-LoaAssessmentPresentation -Context $seat.Ctx -Recommendations $run.Recs -Row $run.Row -ReportPeriod D90 | Should -Be Reviewed
        $run.Row.'Assessment Summary' | Should -Match 'phone number or calling service'
        $run.Row.'Assessment Summary' | Should -Not -Match 'active line'
        $run.Row.'Assessment Details' | Should -Match ([regex]::Escape($script:tpSentence))
        $run.Row.$($script:tpMoney) | Should -Be $run.Money
    }

    It 'does not invent a quiet reminder on <Shape> with <Control>' -ForEach @(
        foreach ($shape in 'disabled','never','dormant','dormantAdmin') {
            foreach ($control in 'off','separate','missing','partial','positive','calls','plan','shared') {
                @{Shape=$shape; Control=$control}
            }
        }
    ) {
        Import-Module "$PSScriptRoot/../modules/AssessmentText.psm1"
        $argsForSeat=@{Shape=$Shape; Skus=@('SPE_E5'); Log='zero'}
        switch ($Control) {
            off      { $argsForSeat.Off=@{SPE_E5=@('MCOEV')} }
            separate { $argsForSeat.Skus=@('SPE_E3','MCOEV') }
            missing  { $argsForSeat.Log='none' }
            partial  { $argsForSeat.Log='zeroDrCut' }
            positive { $argsForSeat.Log='pstn' }
            calls    { $argsForSeat.Log='dr' }
            plan     { $argsForSeat.Skus=@('SPE_E5','MCOPSTN1') }
            shared   { $argsForSeat.Skus=@('SPE_E3','MCOCAP') }
        }
        $seat=New-TpShape @argsForSeat
        $seat.Ctx.TelephoneActivityEvidence=Get-LoaTelephoneActivityEvidence -Ctx $seat.Ctx -Tenant $seat.Tenant
        $run=Invoke-TpChain -Seat $seat
        $raw=$run.Row.Assessment
        $raw | Should -Not -Match ([regex]::Escape($script:tpSentence))
        Add-LoaAssessmentPresentation -Context $seat.Ctx -Recommendations $run.Recs -Row $run.Row -ReportPeriod D90 | Should -BeIn 'Reviewed','NoFinding'
        $run.Row.Assessment|Should -BeExactly $raw
        $run.Row.'Assessment Summary' | Should -Not -Match 'phone number or calling service'
        $run.Row.$($script:tpMoney) | Should -Be $run.Money
    }

    It 'the guest card on a quiet E5 stays at Review and asks to verify the number once' {
        $run = Invoke-TpChain -Seat (New-TpShape -Shape guest -Skus @('SPE_E5') -Log zero)
        $card = @($run.Recs | Where-Object { $_.Tag -eq 'GUEST_REVIEW' })[0]
        $card.Savings | Should -BeGreaterThan 0
        $card.Confidence | Should -Be 'Review'
        ([regex]::Matches($card.Text, [regex]::Escape($script:tpSentence))).Count | Should -Be 1
    }

    It '(control) <Card> <Shape> on Microsoft 365 E3 without a telephone license, log <Log>: books <Amount> as before' -ForEach @(
        foreach ($log in 'zero', 'none') {
            @{ Card = '010'; Shape = 'disabled'; Log = $log; Amount = 476.04d }; @{ Card = '020'; Shape = 'shared'; Log = $log; Amount = 476.04d }; @{ Card = '030'; Shape = 'never'; Log = $log; Amount = 476.04d }
            @{ Card = '040'; Shape = 'dormant'; Log = $log; Amount = 476.04d }; @{ Card = '050'; Shape = 'idleFlat'; Log = $log; Amount = 476.04d }; @{ Card = '050'; Shape = 'sync'; Log = $log; Amount = 476.04d }
            @{ Card = '080'; Shape = 'web'; Log = $log; Amount = 366.96d }; @{ Card = '160'; Shape = 'room'; Log = $log; Amount = 476.04d }
        }
        @{ Card = '010'; Shape = 'disabled'; Log = 'pstn'; Amount = 476.04d }
    ) {
        $all = Invoke-TpCard -Number $Card -Seat (New-TpShape -Shape $Shape -Skus @('SPE_E3') -Log $Log)
        $cards = @($all | Where-Object { $_.Savings -gt 0 })
        $cards.Count | Should -Be 1
        $cards[0].Savings | Should -Be $Amount
        $cards[0].Metadata.ContainsKey('TeamsPhoneBlockedSkus') | Should -BeFalse
        $cards[0].Text | Should -Not -Match 'telephone'
    }

    It '(control) 080 moves Microsoft 365 E3 with Teams Phone to F3, log <Log>: F3 has Teams and Teams Phone stays' -ForEach @(@{ Log = 'pstn' }, @{ Log = 'none' }) {
        $cards = Invoke-TpCard -Number '080' -Seat (New-TpShape -Shape web -Skus @('SPE_E3', 'MCOEV') -Log $Log)
        $cards.Count | Should -Be 1
        $cards[0].Tag | Should -BeExactly 'FRONTLINE'
        $cards[0].Savings | Should -Be 366.96d
    }

    It 'a disabled E5 whose own Phone System plan is off books without a call log' {
        $rec = (Invoke-TpCard -Number '010' -Seat (New-TpShape -Shape disabled -Skus @('SPE_E5') -Log none -Off @{ 'SPE_E5' = [string[]]@('MCOEV') }))[0]
        $rec.Savings | Should -Be 732.48d
        $rec.Text | Should -Not -Match 'telephone'
    }

    It '050 <Shape> on <Name>: a recorded call (<Log>) withdraws it' -ForEach @(
        foreach ($shape in 'idle', 'idleFlat', 'sync') { foreach ($log in 'pstn', 'dr', 'pstnCut') { @{ Shape = $shape; Name = 'E5'; Skus = @('SPE_E5'); Log = $log } } }
        @{ Shape = 'idleCloudPc'; Name = 'E5 + Cloud PC'; Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB'); Log = 'pstn' }
        # A standalone voice license with calls reads Held, not Calls: the recorded call decides, not the state.
        foreach ($shape in 'idleFlat', 'sync') { @{ Shape = $shape; Name = 'E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV'); Log = 'pstn' }; @{ Shape = $shape; Name = 'E3'; Skus = @('SPE_E3'); Log = 'pstn' } }
    ) {
        (Invoke-TpCard -Number '050' -Seat (New-TpShape -Shape $Shape -Skus $Skus -Log $Log)).Count | Should -Be 0
    }

    It '050 writes its stored-data card only where no call was recorded (<Log>)' -ForEach @(@{ Log = 'pstn'; Count = 0 }, @{ Log = 'zero'; Count = 1 }) {
        $seat = New-TpShape -Shape idle -Skus @('SPE_E3', 'MCOEV') -Log $Log; $seat.Ctx.MailboxSizeMB = 20000
        $cards = Invoke-TpCard -Number '050' -Seat $seat
        @($cards | Where-Object { $_.Tag -eq 'COLD_STORAGE' }).Count | Should -Be $Count
    }

    It '050 keeps the move to Office 365 E1 that keeps the telephone service, and names the calls: <Log>' -ForEach @(
        @{ Log = 'pstn'; Says = 'and 3 telephone calls were recorded' }, @{ Log = 'zero'; Says = '' }, @{ Log = 'none'; Says = '' }
    ) {
        $cards = Invoke-TpCard -Number '050' -Seat (New-TpShape -Shape idle -Skus @('SPE_E3', 'MCOEV') -Log $Log)
        $cards.Count | Should -Be 1
        $cards[0].Savings | Should -Be 371.64d
        if ($Says) { $cards[0].Text | Should -BeLike "*$Says*" } else { $cards[0].Text | Should -Not -Match 'telephone' }
    }

    It 'a removal card that books beside an open telephone question is held by the engine, whatever its scenario did' {
        $map = & (Get-Module Helpers) { $script:LoaPhoneRemovalCardTags }
        $tags = @($map.Keys | Where-Object { $map[$_] } | Sort-Object)
        ($tags -join ',') | Should -BeExactly 'AUTOMATION_ACCOUNT,BACKGROUND_SYNC,DISABLED_ACCOUNT,DISABLED_ACCOUNT_REVIEW,DISABLED_SHARED_MAILBOX,DORMANT,DORMANT_ADMIN,GUEST_REVIEW,INACTIVE_HOLD,NEVER_SIGNED_IN,NO_ACTIVITY,NON_HUMAN_PREMIUM,SHARED_MAILBOX,SHARED_MAILBOX_RETAIN,SHARED_MBX_CANDIDATE'
        foreach ($tag in $tags) {
            $careless = @{ Tag = $tag; Category = 'x'; Tier = 1; Confidence = 'High'; Priority = 10; DependsOn = @(); Evaluate = {
                param($ctx, $priorResults, $tenant)
                $rec = [Recommendation]::new(); $rec.Tag = $tag; $rec.Text = 'The license may be a candidate for removal. Potential annual savings: 732.48.'; $rec.Savings = 732.48d; $rec.Tier = 1; $rec.Confidence = 'High'
                $rec.Metadata['FlaggedSkus'] = [string[]]@($ctx.SkuList); return $rec
            }.GetNewClosure() }
            foreach ($case in @(@{ Log = 'pstn'; Held = $true }, @{ Log = 'none'; Held = $true }, @{ Log = 'zero'; Held = $false })) {
                $seat = New-TpShape -Shape disabled -Skus @('SPE_E5') -Log $case.Log
                $rec = @(Invoke-Scenarios -Scenarios @($careless) -Context $seat.Ctx -TenantContext $seat.Tenant)[0]
                $rec.Savings | Should -Be $(if ($case.Held) { [decimal]0 } else { 732.48d })
                $rec.Confidence | Should -Be 'Review'
                if ($case.Held) {
                    $rec.Tier | Should -Be 2
                    $rec.Metadata['RemediationIneligible'] | Should -BeTrue
                    $rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
                    $rec.Text | Should -Not -Match 'candidate for removal|savings'
                }
            }
        }
    }

    It 'a card of <Card> carries one telephone note, whatever its arm books: <Shape>, <Name>, log <Log>' -ForEach @(
        foreach ($case in @(@{ Card = '030'; Shape = 'never' }, @{ Card = '030'; Shape = 'neverBot' }, @{ Card = '030'; Shape = 'neverAdminBot' }, @{ Card = '030'; Shape = 'neverReceives' }, @{ Card = '030'; Shape = 'neverMail' }
            @{ Card = '040'; Shape = 'dormant' }, @{ Card = '040'; Shape = 'dormantBot' }, @{ Card = '040'; Shape = 'dormantAdmin' }, @{ Card = '040'; Shape = 'dormantAdminBot' }, @{ Card = '040'; Shape = 'dormantReceives' }, @{ Card = '040'; Shape = 'dormantMail' })) {
            foreach ($stack in @(@{ Name = 'E5'; Skus = @('SPE_E5') }, @{ Name = 'E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV') }, @{ Name = 'resource account license'; Skus = @('SPE_E3', 'PHONESYSTEM_VIRTUALUSER') })) { $case + $stack + @{ Log = 'none' } }
        }
    ) {
        $run = Invoke-TpChain -Seat (New-TpShape -Shape $Shape -Skus $Skus -Log $Log)
        $cards = @($run.Recs | Where-Object { $_.Tag -in 'NEVER_SIGNED_IN', 'DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'SHARED_MBX_CANDIDATE' })
        $cards.Count | Should -BeGreaterThan 0
        if ($Shape -like '*Mail') { @($cards.Tag) | Should -Contain 'SHARED_MBX_CANDIDATE' }
        foreach ($card in $cards) {
            $card.Savings | Should -Be 0
            $card.Metadata['RemediationIneligible'] | Should -BeTrue
            [regex]::Matches($card.Text, 'Verify the telephone service of this account first\.').Count | Should -Be 1 -Because $card.Text
            $card.Text | Should -Not -Match 'holds a telephony license|comparison only|(?i)savings: '
            if ($card.Text -notmatch 'is not proposed while this is open') { $card.Text | Should -Not -Match 'After this change|The change would remove' }
        }
    }

    It 'a card that books nothing suggests no replacement while the telephone service is open, and does without one: <Shape>, <Name>' -ForEach @(
        @{ Shape = 'neverArchive'; Tag = 'SHARED_MBX_CANDIDATE'; Advice = 'conversion would free|Option 2'; Fact = 'in-place archive'; Name = 'E5'; Skus = @('SPE_E5') }
        @{ Shape = 'neverBig'; Tag = 'SHARED_MBX_CANDIDATE'; Advice = 'conversion would free|Option 2'; Fact = 'over the 50 GB'; Name = 'E5'; Skus = @('SPE_E5') }
        @{ Shape = 'dormantArchive'; Tag = 'SHARED_MBX_CANDIDATE'; Advice = 'conversion would free|Option 2'; Fact = 'in-place archive'; Name = 'E5'; Skus = @('SPE_E5') }
        @{ Shape = 'dormantBig'; Tag = 'SHARED_MBX_CANDIDATE'; Advice = 'conversion would free|Option 2'; Fact = 'over the 50 GB'; Name = 'E5'; Skus = @('SPE_E5') }
        @{ Shape = 'sharedNoSize'; Tag = 'SHARED_MAILBOX_RETAIN'; Advice = 'before removing the license'; Fact = 'size unknown'; Name = 'E5'; Skus = @('SPE_E5') }
        @{ Shape = 'disabledNoSize'; Tag = 'DISABLED_SHARED_MAILBOX'; Advice = 'before removing the license'; Fact = 'size unknown'; Name = 'E5'; Skus = @('SPE_E5') }
        @{ Shape = 'sharedArchive'; Tag = 'SHARED_MAILBOX_RETAIN'; Advice = 'consider an Exchange Online Plan 2'; Fact = 'Removing the license will disable the archive'; Name = 'E5'; Skus = @('SPE_E5') }
        @{ Shape = 'disabledArchive'; Tag = 'DISABLED_SHARED_MAILBOX'; Advice = 'Consider Exchange Online Plan'; Fact = 'Keeping that license keeps the archive'; Name = 'E5'; Skus = @('SPE_E5') }
        @{ Shape = 'disabledArchive'; Tag = 'DISABLED_SHARED_MAILBOX'; Advice = 'consider an Exchange Online Plan 2'; Fact = 'Removing the license will disable the archive'; Name = 'F3 + Teams Phone'; Skus = @('SPE_F1', 'MCOEV'); Control = @('SPE_F1') }
        @{ Shape = 'disabledArchive'; Tag = 'DISABLED_SHARED_MAILBOX'; Advice = 'Consider whether the licenses it holds'; Fact = 'None of its licenses hosts a mailbox'; Name = 'Teams Phone alone'; Skus = @('MCOEV'); Control = @('POWER_BI_PRO') }
    ) {
        foreach ($open in $true, $false) {
            # The control: an E5 with two complete quiet logs, or the same seat without the Teams Phone license.
            $seatSkus = if ($open -or -not $Control) { $Skus } else { $Control }
            $card = @((Invoke-TpChain -Seat (New-TpShape -Shape $Shape -Skus $seatSkus -Log $(if ($open) { 'none' } else { 'zero' }))).Recs | Where-Object { $_.Tag -eq $Tag })
            $card.Count | Should -Be 1
            $card[0].Savings | Should -Be 0
            $card[0].Text | Should -Match $Fact
            if (-not $open) { $card[0].Text | Should -Match $Advice; continue }
            if ($Shape -like '*NoSize') { $card[0].Text | Should -Match 'The mailbox has an active in-place archive\.' }
            $card[0].Text | Should -Not -Match "$Advice|/mo|/yr|Exchange Online Plan|add-on is still needed"
            [regex]::Matches($card[0].Text, 'Verify the telephone service of this account first\.').Count | Should -Be 1
            $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
            if ($Tag -eq 'SHARED_MBX_CANDIDATE') { $card[0].Metadata['ConversionBlocked'] | Should -BeTrue }
        }
    }

    It 'every card 080 returns after it asked the gate leaves through the one block that holds it' {
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:tpRoot 'scenarios\080-FrontlinePipeline.ps1'), [ref]$null, [ref]$errors)
        @($errors).Count | Should -Be 0
        $block = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$finish080' }, $true))
        $block.Count | Should -Be 1
        # Every $results.Add / bare output would be another exit: the file returns its one card.
        $exits = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.ReturnStatementAst] -and $n.Extent.StartOffset -gt $block[0].Extent.EndOffset }, $true) | ForEach-Object { $_.Extent.Text })
        @($exits | Where-Object { $_ -like 'return (& $finish080 *' }).Count | Should -BeGreaterThan 10
        @($exits | Where-Object { $_ -notlike 'return (& $finish080 *' -and $_ -ne 'return $null' }) | Should -BeNullOrEmpty
    }

    It 'a card that proposes no change is not told about "this change"' {
        $run = Invoke-TpChain -Seat (New-TpShape -Shape never -Skus @('SPE_E5') -Log pstn)
        $card = @($run.Recs | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' })[0]
        $card.Text | Should -Match 'Without its licenses the account has nothing shown to keep Teams or Phone System, which the telephone service needs\. Verify the telephone service of this account first\.'
        $card.Text | Should -Not -Match 'After this change'
    }

    It 'a conversion to a shared mailbox held over the telephone service is blocked, so a card that keeps the license may speak beside it' {
        $rec = New-TpPrior -Tag 'SHARED_MBX_CANDIDATE' -Savings 580.44 -Flagged @('SPE_E3', 'MCOEV')
        Test-SharedMbxConversionClaimed -PriorResults @{ SHARED_MBX_CANDIDATE = @($rec) } -IncludeHedged | Should -BeTrue
        Set-LoaTeamsPhoneHold -Rec $rec -RemovedSkus @('SPE_E3', 'MCOEV')
        Test-SharedMbxConversionClaimed -PriorResults @{ SHARED_MBX_CANDIDATE = @($rec) } -IncludeHedged | Should -BeFalse
    }

    It '160 says what the room holds: <Name>' -ForEach @(
        @{ Name = 'Teams Phone only'; Skus = @('SPE_E3', 'MCOEV'); Rooms = $false }, @{ Name = 'a Teams Rooms license'; Skus = @('SPE_E3', 'Microsoft_Teams_Rooms_Pro'); Rooms = $true }
    ) {
        $text = (Invoke-TpCard -Number '160' -Seat (New-TpShape -Shape room -Skus $Skus -Log zero))[0].Text
        if ($Rooms) { $text | Should -Match 'has a Teams Rooms license but also carries' } else { $text | Should -Not -Match 'has a Teams Rooms license' }
    }
}

Describe 'The remaining routes through the row, the export and the remediation plan (finding 32)' {
    It '<Shape> on <Name>, log <Log>: the row books <Money> from <Earning>' -ForEach @(
        foreach ($log in 'pstn', 'dr', 'none') { foreach ($shape in 'disabled', 'disabledShared') { @{ Shape = $shape; Name = 'E5'; Skus = @('SPE_E5'); Log = $log; Money = 0d; Earning = '' } } }
        @{ Shape = 'disabled'; Name = 'E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV'); Log = 'zero'; Money = 0d; Earning = '' }
        @{ Shape = 'shared'; Name = 'E5'; Skus = @('SPE_E5'); Log = 'pstn'; Money = 77.28d; Earning = 'AUDIO_CONF_SHELFWARE' }
        @{ Shape = 'shared'; Name = 'E5'; Skus = @('SPE_E5'); Log = 'none'; Money = 0d; Earning = '' }
        @{ Shape = 'sharedBig'; Name = 'E5'; Skus = @('SPE_E5'); Log = 'pstn'; Money = 0d; Earning = '' }
        @{ Shape = 'idle'; Name = 'E5'; Skus = @('SPE_E5'); Log = 'pstn'; Money = 77.28d; Earning = 'AUDIO_CONF_SHELFWARE' }
        @{ Shape = 'idle'; Name = 'E5'; Skus = @('SPE_E5'); Log = 'none'; Money = 0d; Earning = '' }
        @{ Shape = 'idle'; Name = 'E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV'); Log = 'pstn'; Money = 371.64d; Earning = 'NO_ACTIVITY' }
        @{ Shape = 'sync'; Name = 'E5'; Skus = @('SPE_E5'); Log = 'pstn'; Money = 77.28d; Earning = 'AUDIO_CONF_SHELFWARE' }
        @{ Shape = 'sync'; Name = 'E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV'); Log = 'none'; Money = 0d; Earning = '' }
        @{ Shape = 'web'; Name = 'E5'; Skus = @('SPE_E5'); Log = 'pstn'; Money = 77.28d; Earning = 'AUDIO_CONF_SHELFWARE' }
        @{ Shape = 'web'; Name = 'E5'; Skus = @('SPE_E5'); Log = 'none'; Money = 0d; Earning = '' }
        @{ Shape = 'guest'; Name = 'E5'; Skus = @('SPE_E5'); Log = 'pstn'; Money = 77.28d; Earning = 'AUDIO_CONF_SHELFWARE' }
        @{ Shape = 'room'; Name = 'E5'; Skus = @('SPE_E5'); Log = 'pstn'; Money = 0d; Earning = '' }
        @{ Shape = 'never'; Name = 'E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV'); Log = 'zero'; Money = 0d; Earning = '' }
        @{ Shape = 'never'; Name = 'E5'; Skus = @('SPE_E5'); Log = 'pstn'; Money = 0d; Earning = '' }
        @{ Shape = 'dormant'; Name = 'E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV'); Log = 'zero'; Money = 0d; Earning = '' }
        @{ Shape = 'dormant'; Name = 'E5'; Skus = @('SPE_E5'); Log = 'none'; Money = 0d; Earning = '' }
        @{ Shape = 'disabled'; Name = 'a call queue account'; Skus = @('SPE_E3', 'PHONESYSTEM_VIRTUALUSER'); Log = 'zero'; Money = 0d; Earning = '' }
        @{ Shape = 'disabled'; Name = 'a resource account'; Skus = @('PHONESYSTEM_VIRTUALUSER'); Log = 'none'; Money = 0d; Earning = '' }
    ) {
        $run = Invoke-TpChain -Seat (New-TpShape -Shape $Shape -Skus $Skus -Log $Log)
        $run.Money | Should -Be $Money
        $run.Earning | Should -BeExactly $Earning
        $removal = @('Reclaim disabled-account licenses', 'Unlicense disabled shared mailboxes', 'Unlicense active shared mailboxes', 'Right-size non-human to EXO Plan 2', 'Reclaim never-used licenses', 'Reclaim dormant-user licenses',
            'Reclaim abandoned-device licenses', 'Right-size web/mobile-only users', 'Right-size web/mobile-only archive holders', 'Reclaim guest-account licenses', 'Right-size resource-account licensing', 'Reclaim held disabled accounts')
        if ($Earning -ne 'NO_ACTIVITY') { $removal += 'Reclaim zero-activity licenses' }
        # A title the catalogue no longer carries would guard nothing and still pass.
        $titles = @($script:tpActions.Actions.Values | ForEach-Object { $_.Action })
        foreach ($title in $removal) { $title | Should -BeIn $titles -Because 'the list names packages by their catalogue title' }
        foreach ($action in $run.Packages) { $action | Should -Not -BeIn $removal }
    }
}

Describe 'All booked cards of an account together keep its telephone service (finding 32)' {
    # Each card can be safe alone and unsafe beside another, so the question goes to the END STATE: every license any booked card takes away, every license any
    # of them puts in place, asked to the gate as one change. A card this table does not know fails the test: say what it removes and puts in place.
    BeforeAll {
        $script:tpTargets = @{
            NO_ACTIVITY = @('STANDARDPACK'); E3_TO_E1 = @('STANDARDPACK'); FRONTLINE = @('SPE_F1'); FRONTLINE_RESCUE = @('STANDARDPACK')
            AUDIO_CONF_SHELFWARE = @('SPE_E5_NOPSTNCONF'); E5_VOICE = @('SPE_E5_NOPSTNCONF'); SUITE_INVERSION = @('SPE_E5')
            # Teams Shared Devices includes Teams Phone (Microsoft Learn, "Teams Phone licensing"); the gate reads it as no personal license, so its content stands in.
            TEAMS_PHONE_RIGHTSIZE = @('MCOEV'); DUPLICATE = @(); CALLING_PLAN_SHELFWARE = @(); PSTN_RIGHTSIZE = @('MCOPSTN1')
        }
        # What the card itself must name, so a card that changes its target fails here and not in front of a customer.
        $script:tpNames = @{ TEAMS_PHONE_RIGHTSIZE = 'only need Teams Shared Devices' }
    }
    It '<Name>, log <Log>: no set of booked cards takes away Teams, Phone System or a calling plan in use' -ForEach @(
        foreach ($stack in @(@{ Name = 'E5'; Skus = @('SPE_E5') }, @{ Name = 'E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV') }, @{ Name = 'E5 + Teams Phone'; Skus = @('SPE_E5', 'MCOEV') },
                @{ Name = 'E5 + calling plan'; Skus = @('SPE_E5', 'MCOPSTN1') }, @{ Name = 'E3 + Teams Phone + calling plan'; Skus = @('SPE_E3', 'MCOEV', 'MCOPSTN2') })) {
            foreach ($log in 'pstn', 'drCut', 'none') { $stack + @{ Log = $log } }
        }
    ) {
        $booked = 0
        foreach ($shape in 'disabled', 'disabledShared', 'shared', 'sharedBig', 'idle', 'idleFlat', 'sync', 'never', 'dormant', 'dormantAdmin', 'web', 'webArchive', 'guest', 'room') {
            $seat = New-TpShape -Shape $shape -Skus $Skus -Log $Log
            $cards = @((Invoke-TpChain -Seat $seat).Recs | Where-Object { $_.Savings -gt 0 })
            if ($cards.Count -eq 0) { continue }
            $booked++
            $gone = @(); $new = @()
            foreach ($card in $cards) {
                $script:tpTargets.ContainsKey($card.Tag) | Should -BeTrue -Because "$shape on $Name books $($card.Tag), which this table does not know"
                $taken = @($card.Metadata['FlaggedSkus'] | Where-Object { $_ })
                if ($card.Tag -eq 'NO_ACTIVITY') { $card.Metadata['RightSizeTargetSku'] | Should -BeExactly 'STANDARDPACK'; $taken = @($Skus | Where-Object { $_ -like 'SPE_*' }) }
                $taken.Count | Should -BeGreaterThan 0 -Because "$($card.Tag) names what it takes away"
                foreach ($target in $script:tpTargets[$card.Tag]) {
                    $name = if ($script:tpNames.ContainsKey($card.Tag)) { $script:tpNames[$card.Tag] } else { Resolve-SkuFriendlyName $target }
                    $card.Text.Contains($name) | Should -BeTrue -Because "$($card.Tag) proposes '$name': $($card.Text)"
                }
                $gone += $taken; $new += $script:tpTargets[$card.Tag]
            }
            $end = Get-LoaTeamsPhoneGate -Ctx $seat.Ctx -Tenant $seat.Tenant -PriorResults @{} -RemovedSkus @($gone | Select-Object -Unique) -TargetSkus @($new | Select-Object -Unique)
            $end.State | Should -BeExactly 'Kept' -Because "$shape on $Name books $(@($cards.Tag) -join ', ')"
            $plans = @($gone | Where-Object { $_ -like 'MCOPSTN*' })
            # Direct Routing calls run without a calling plan, so 105 may still reclaim an unused one there.
            if ($plans.Count -and $Log -ne 'drCut') { @($new | Where-Object { $_ -like 'MCOPSTN*' }).Count | Should -BeGreaterThan 0 -Because "$shape on $Name loses $($plans -join ', ')" }
        }
        if ($Log -eq 'pstn') { $booked | Should -BeGreaterThan 0 -Because 'non-vacuity: some seats still book a card that keeps the service' }
    }
}

Describe 'The summary text counts a disabled account held over its telephone service apart (finding 32)' {
    It 'is neither paid waste, nor free, nor a hold review; the control stays paid waste' {
        Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force -DisableNameChecking
        $rows = foreach ($case in @(
            @{ Upn = 'e5@contoso.com'; Skus = @('SPE_E5'); Log = 'pstn' }, @{ Upn = 'phone@contoso.com'; Skus = @('SPE_E3', 'MCOEV'); Log = 'zero' }
            @{ Upn = 'queue@contoso.com'; Skus = @('PHONESYSTEM_VIRTUALUSER'); Log = 'none' }, @{ Upn = 'noexo@contoso.com'; Skus = @('SPE_E5'); Log = 'none'; NoExo = $true }
            @{ Upn = 'paid@contoso.com'; Skus = @('SPE_E3'); Log = 'none' }
        )) {
            $seat = New-TpShape -Shape disabled -Skus $case.Skus -Log $case.Log
            if ($case.NoExo) { $seat.Tenant.ExoConnected = $false }
            $row = (Invoke-TpChain -Seat $seat).Row
            $row.'User Principal Name' = $case.Upn
            $row
        }
        @($rows)[3].'Remediation Ineligible Tags' | Should -Match 'DISABLED_ACCOUNT_REVIEW'
        $folder = Join-Path $TestDrive 'phone-summary'; New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $free = [System.Collections.Generic.HashSet[string]]::new([string[]]@('PHONESYSTEM_VIRTUALUSER'))
        $inventory = @{ FreeSkuSet = $free; SkuData = $script:tpSku }
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData $inventory -SubscribedSkus @()
        $file = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -SubscribedSkus @() -OutputFolder $folder -Timestamp '20261216_000000' -SkuInventoryData $inventory 6> $null
        $text = Get-Content -LiteralPath $file -Raw -Encoding UTF8
        $text | Should -Match 'Disabled accounts \(paid SKU\) : 1 '
        $text | Should -Match 'Disabled accounts \(telephone\)\s+: 4 '
        $text | Should -Match ', 4 in telephone service review\)'
        $text | Should -Not -Match 'Disabled accounts \(hold review\)'
    }
}

Describe 'Telephone Activity Evidence: its column of the export (finding 32)' {
    BeforeAll { $script:tpColumn = 'Telephone Activity Evidence' }

    It 'log <Log> reads "<Label>"' -ForEach @(
        foreach ($log in 'pstn', 'dr', 'conference', 'pstnCut', 'drCut') { @{ Log = $log; Label = 'Calls recorded' } }
        foreach ($log in 'zero', 'noEntry') { @{ Log = $log; Label = "No calls recorded $([char]0x2014) complete" } }
        foreach ($log in 'zeroCpCut', 'zeroDrOff', 'zeroDrCut', 'cpNull', 'cpAbsent', 'drOffAbsent', 'drNull', 'drAbsent') { @{ Log = $log; Label = 'Incomplete' } }
        @{ Log = 'none'; Label = 'Not collected' }
    ) {
        $seat = New-TpSeat -Skus @('SPE_E5') -Log $Log
        $seat.Ctx.TeamsCalls = 4   # calls between Teams users are no telephone evidence
        Get-LoaTelephoneActivityEvidence -Ctx $seat.Ctx -Tenant $seat.Tenant | Should -BeExactly $Label
    }

    It 'the audit stamps it for every user before the scenarios and the row, and checks at the start that the field exists' {
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:tpRoot 'Invoke-M365LOA.ps1'), [ref]$null, [ref]$errors)
        @($errors).Count | Should -Be 0
        $stamp = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$ctx.TelephoneActivityEvidence' }, $true))
        $stamp.Count | Should -Be 1
        @($stamp[0].Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true))[0].GetCommandName() | Should -BeExactly 'Get-LoaTelephoneActivityEvidence'
        foreach ($name in 'Invoke-Scenarios', 'Build-UserRow') {
            $calls = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq $name -and $n.Extent.Text -match '\$ctx\b' }, $true))
            $calls.Count | Should -BeGreaterThan 0
            foreach ($call in $calls) { $stamp[0].Extent.StartOffset | Should -BeLessThan $call.Extent.StartOffset -Because $name }
        }
        $required = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$_requiredCtxProps' }, $true))[0]
        @($required.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true).Value) | Should -Contain 'TelephoneActivityEvidence'
    }

    It 'closes the row, survives the export, and is blank where nothing stamped it' {
        $seat = New-TpSeat -Skus @('SPE_E5') -Log zero
        $blank = Build-UserRow -Context $seat.Ctx -Recommendations @() -PrimaryCategory 'OK' -SkuInventoryData $seat.Inventory
        $blank.$($script:tpColumn) | Should -BeExactly ''
        $seat.Ctx.TelephoneActivityEvidence = Get-LoaTelephoneActivityEvidence -Ctx $seat.Ctx -Tenant $seat.Tenant
        $row = Build-UserRow -Context $seat.Ctx -Recommendations @() -PrimaryCategory 'OK' -SkuInventoryData $seat.Inventory
        $names = @($row.PSObject.Properties.Name)
        $names.Count | Should -Be 129
        $names[-5] | Should -BeExactly $script:tpColumn
        $path = Join-Path $TestDrive 'phone.csv'
        @($row) | Export-Csv -LiteralPath $path -Encoding utf8BOM
        @(Import-Csv -LiteralPath $path)[0].$($script:tpColumn) | Should -BeExactly "No calls recorded $([char]0x2014) complete"
    }

    It 'the right-sizing view reads the switched-off plan as the row builder writes it: <Name>, <Outcome>' -ForEach @(
        @{ Name = 'E5, Phone System off'; Skus = @('SPE_E5'); Off = @{ 'SPE_E5' = [string[]]@('SWAY', 'MCOEV') }; Cell = 'MCOEV; SWAY'; Outcome = 635.04d }
        @{ Name = 'E3 + Teams Phone, the Teams Phone plan off'; Skus = @('SPE_E3', 'MCOEV'); Off = @{ 'MCOEV' = [string[]]@('MCOEV') }; Cell = 'MCOEV'; Outcome = 0d }
        @{ Name = 'E3 + Teams Phone, another plan off'; Skus = @('SPE_E3', 'MCOEV'); Off = @{ 'SPE_E3' = [string[]]@('SWAY') }; Cell = 'SWAY'; Outcome = 366.96d }
        @{ Name = 'E3 + Teams Phone, nothing off'; Skus = @('SPE_E3', 'MCOEV'); Off = @{}; Cell = ''; Outcome = 366.96d }
    ) {
        $seat = New-TpSeat -Skus $Skus -Log none -Off $Off
        $seat.Ctx.TelephoneActivityEvidence = Get-LoaTelephoneActivityEvidence -Ctx $seat.Ctx -Tenant $seat.Tenant
        $row = Build-UserRow -Context $seat.Ctx -Recommendations @() -PrimaryCategory 'OK' -SkuInventoryData $seat.Inventory
        $row.'Disabled Plans' | Should -BeExactly $Cell
        $row.'Missing Data Sources' = ''
        (Build-TargetLicenseModel -UserRow (@($row) | ConvertTo-Csv | ConvertFrom-Csv) -SkuData $script:tpSku).DeltaBaseAnnualEUR | Should -Be $Outcome
    }

    It 'the right-sizing view on <Name>, evidence "<Evidence>": <Outcome>' -ForEach @(
        foreach ($cell in 'Calls recorded', 'Incomplete', 'Not collected', '', 'No calls recorded', 'no calls recorded - complete', '(no column)') { @{ Name = 'E5'; Skus = @('SPE_E5'); Evidence = $cell; Outcome = 'withheld' } }
        @{ Name = 'E5'; Skus = @('SPE_E5'); Evidence = "No calls recorded $([char]0x2014) complete"; Outcome = '635.04' }
        @{ Name = 'E5 + calling plan'; Skus = @('SPE_E5', 'MCOPSTN1'); Evidence = "No calls recorded $([char]0x2014) complete"; Outcome = 'withheld' }
        @{ Name = 'E3 + Teams Phone, to a base with Teams'; Skus = @('SPE_E3', 'MCOEV'); Evidence = 'Calls recorded'; Outcome = '366.96' }
        @{ Name = 'E3 + Teams Phone, its plan switched off in the export'; Skus = @('SPE_E3', 'MCOEV'); Evidence = 'Calls recorded'; Disabled = 'MCOEV'; Outcome = 'withheld' }
        @{ Name = 'E5, its Phone System switched off in the export'; Skus = @('SPE_E5'); Evidence = 'Not collected'; Disabled = 'MCOEV; SWAY'; Outcome = '635.04'; NoPhone = $true }
        @{ Name = 'E5 + Teams Phone, one of the two plans switched off'; Skus = @('SPE_E5', 'MCOEV'); Evidence = 'Not collected'; Disabled = 'MCOEV'; Outcome = 'withheld' }
        @{ Name = 'E5 + Teams Phone the plan removes as a duplicate'; Skus = @('SPE_E5', 'MCOEV'); Evidence = 'Calls recorded'; Tags = 'DUPLICATE'; Outcome = 'withheld' }
        @{ Name = 'E3 + Teams Phone another card folds into a suite'; Skus = @('SPE_E3', 'MCOEV'); Evidence = 'Calls recorded'; Tags = 'SUITE_INVERSION'; Outcome = 'withheld' }
        @{ Name = 'E3 without a telephone license'; Skus = @('SPE_E3'); Evidence = 'Not collected'; Outcome = '378.60' }
    ) {
        $seat = New-TpSeat -Skus $Skus -Log zero
        $row = Build-UserRow -Context $seat.Ctx -Recommendations @() -PrimaryCategory 'OK' -SkuInventoryData $seat.Inventory
        $row.'Missing Data Sources' = ''
        if ($Evidence -eq '(no column)') { $row = $row | Select-Object -Property * -ExcludeProperty $script:tpColumn } else { $row | Add-Member -NotePropertyName $script:tpColumn -NotePropertyValue $Evidence -Force }
        if ($Disabled) { $row.'Disabled Plans' = $Disabled }
        if ($Tags) { $row.'All Tags' = $Tags }
        $model = Build-TargetLicenseModel -UserRow (@($row) | ConvertTo-Csv | ConvertFrom-Csv) -SkuData $script:tpSku
        if ($Outcome -eq 'withheld') {
            $model.DeltaBaseAnnualEUR | Should -Be 0
            $model.TargetBaseSku | Should -BeExactly $Skus[0]
            $model.Blocked | Should -BeTrue
            $model.BlockCodes | Should -Contain 'TELEPHONE_SERVICE'
            $model.Evidence | Should -Match 'the licenses held include Teams Phone, a calling plan or calling minutes beside Phone System, or Phone System with calls recorded or not ruled out, and the target is not shown to keep both Teams and Phone System'
            $model.Evidence | Should -Not -Match 'has a telephone service'
            $model.Confidence | Should -Be 'Review'
            return
        }
        $model.DeltaBaseAnnualEUR | Should -Be ([decimal]::Parse($Outcome, [cultureinfo]::InvariantCulture))
        $model.BlockCodes | Should -Not -Contain 'TELEPHONE_SERVICE'
        if ($Skus -contains 'SPE_E5' -and -not $NoPhone) { $model.Confidence | Should -Be 'Review'; $model.Evidence | Should -Match 'verify that no assigned telephone number or operational phone service depends on Teams' }
    }
}

Describe 'The right-sizing view reads a recorded call as Teams in use (owner decision 2026-12-31)' {
    # The view reads the export. Without this it named the edition without Teams beside a call, where cards 090 and 091 write nothing.
    BeforeAll {
        function script:Get-TpViewRow {
            param([string[]]$Skus, [string]$Log, [switch]$Desktop, [switch]$Cards)
            $seat = New-TpSeat -Skus $Skus -Log $Log
            $seat.Ctx.UsesDesktop = [bool]$Desktop
            $seat.Ctx.MissingDataSources = [string[]]@()
            $seat.Ctx.TelephoneActivityEvidence = Get-LoaTelephoneActivityEvidence -Ctx $seat.Ctx -Tenant $seat.Tenant
            $row = if ($Cards) { (Invoke-TpChain -Seat $seat).Row } else { Build-UserRow -Context $seat.Ctx -Recommendations @() -PrimaryCategory 'OK' -SkuInventoryData $seat.Inventory }
            $row.'Missing Data Sources' = ''
            $row
        }
        function script:Get-TpView { param($Row) Build-TargetLicenseModel -UserRow (@($Row) | ConvertTo-Csv | ConvertFrom-Csv) -SkuData $script:tpSku }
        # Register item 71: a row on which a call alone shows Teams in use says so. The sentence is left out to compare the rest.
        $script:tpCallNote = ' No Teams activity was recorded, but a telephone call was, so this view counts Teams as used.'
        function script:Get-TpViewAnswer { param($Model) '{0}|{1}|{2}|{3}|{4}|{5}' -f $Model.TargetBaseSku, $Model.TargetTeams, $Model.DeltaBaseAnnualEUR, $Model.Confidence, $Model.Blocked, $Model.Evidence }
        $script:tpTeamsColumns = 'Teams: Team Chat', 'Teams: Private Chat', 'Teams: Calls', 'Teams: Meetings', 'Teams: Meetings Organized'
    }

    It '<Name>, desktop apps in use = <Desktop>, log <Log>, after every card: names <Target>, a year <Amount>' -ForEach @(
        $cases = @(
            @{ Name = 'Microsoft 365 E3'; Skus = @('SPE_E3'); Desktop = $true; Called = @('SPE_E3', 0d); Quiet = @('Microsoft_365_E3_(no_Teams)', 38.88d) }
            @{ Name = 'Office 365 E3'; Skus = @('ENTERPRISEPACK'); Desktop = $true; Called = @('ENTERPRISEPACK', 0d); Quiet = @('O365_w/o_Teams_Bundle_E3', 93.48d) }
            @{ Name = 'Business Premium'; Skus = @('SPB'); Desktop = $true; Called = @('SPB', 0d); Quiet = @('Microsoft_365_Business_Premium_(no_Teams)', 33.84d) }
            @{ Name = 'Office 365 E1'; Skus = @('STANDARDPACK'); Desktop = $true; Called = @('STANDARDPACK', 0d); Quiet = @('Office_365_E1_(no_Teams)', 33.84d) }
            @{ Name = 'Microsoft 365 E3'; Skus = @('SPE_E3'); Desktop = $false; Called = @('SPE_F1', 366.96d); Quiet = @('Microsoft_365_F3_EEA_(no_Teams)', 378.60d) }
            @{ Name = 'Office 365 E3'; Skus = @('ENTERPRISEPACK'); Desktop = $false; Called = @('DESKLESSPACK', 286.80d); Quiet = @('Office_365_F3_EEA_(no_Teams)', 258.96d) }
            @{ Name = 'Business Premium'; Skus = @('SPB'); Desktop = $false; Called = @('SPE_F1', 120.12d); Quiet = @('Microsoft_365_F3_EEA_(no_Teams)', 131.76d) }
            @{ Name = 'Office 365 E1'; Skus = @('STANDARDPACK'); Desktop = $false; Called = @('DESKLESSPACK', 60.24d); Quiet = @('Office_365_F3_EEA_(no_Teams)', 32.40d) }
        )
        foreach ($case in $cases) {
            foreach ($log in 'pstn', 'dr', 'conference', 'pstnCut', 'drCut') { $case + @{ Log = $log; Target = $case.Called[0]; Amount = $case.Called[1]; Teams = 'WithTeams' } }
            # Controls: a proven zero, a log that is not complete and no log keep the answer the view gave before.
            foreach ($log in 'zero', 'zeroCpCut', 'zeroDrOff', 'none') { $case + @{ Log = $log; Target = $case.Quiet[0]; Amount = $case.Quiet[1]; Teams = 'NoTeams' } }
        }
    ) {
        $model = Get-TpView (Get-TpViewRow -Skus $Skus -Log $Log -Desktop:$Desktop -Cards)
        $model.Population | Should -BeExactly 'Assessed'
        $model.TargetBaseSku | Should -BeExactly $Target
        $model.TargetTeams | Should -BeExactly $Teams
        $model.DeltaBaseAnnualEUR | Should -BeOfType ([decimal])
        $model.DeltaBaseAnnualEUR | Should -Be ([decimal]$Amount)
        $model.Blocked | Should -BeFalse
        # What the view counts as captured or as additional belongs to a license change, never to the edition without Teams beside a call.
        @($model.Slices | Where-Object { $_.ToSku -match 'no_Teams|w/o_Teams|NO_TEAMS' }).Count | Should -Be $(if ($Teams -eq 'WithTeams') { 0 } else { @($model.Slices | Where-Object { $_.Kind -in 'TeamsUnbundle', 'Collapsed' }).Count })
        if ($Teams -eq 'NoTeams') { @($model.Slices).Count | Should -BeGreaterThan 0 }
    }

    It '<Name>, desktop apps in use = <Desktop>: the answer beside a call is the answer beside Teams activity' -ForEach @(
        foreach ($desktop in $true, $false) {
            foreach ($stack in @(
                @{ Name = 'Microsoft 365 E3'; Skus = @('SPE_E3') }, @{ Name = 'Business Standard'; Skus = @('O365_BUSINESS_PREMIUM') }, @{ Name = 'Business Basic'; Skus = @('O365_BUSINESS_ESSENTIALS') }
                @{ Name = 'Microsoft 365 F3'; Skus = @('SPE_F1') }, @{ Name = 'E3 without Teams'; Skus = @('Microsoft_365_E3_(no_Teams)') }
                @{ Name = 'E3 without Teams + Teams Enterprise'; Skus = @('Microsoft_365_E3_(no_Teams)', 'Microsoft_Teams_EEA_New') }
                @{ Name = 'E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV') }, @{ Name = 'E3 + calling plan'; Skus = @('SPE_E3', 'MCOPSTN1') }, @{ Name = 'Microsoft 365 E5'; Skus = @('SPE_E5') })) {
                $stack + @{ Desktop = $desktop }
            }
        }
    ) {
        $called = Get-TpViewRow -Skus $Skus -Log pstn -Desktop:$Desktop
        foreach ($column in $script:tpTeamsColumns) { "$($called.$column)" | Should -BeExactly '0' -Because 'a blank count would keep the plan for another reason' }
        $active = Get-TpViewRow -Skus $Skus -Log pstn -Desktop:$Desktop
        $active.'Teams: Private Chat' = 4
        $beside = Get-TpViewAnswer (Get-TpView $active)
        $beside | Should -Not -BeLike "*$script:tpCallNote*" -Because 'Teams activity is the reason there'
        $answer = Get-TpViewAnswer (Get-TpView $called)
        $held = $Skus -contains 'SPE_E5' -and -not $Desktop   # kept over the telephone service itself, which is the reason the row gives
        $answer.Contains($script:tpCallNote) | Should -Be (-not $held) -Because 'the call is the reason Teams counts as used'
        $answer.Replace($script:tpCallNote, '') | Should -BeExactly $beside
    }

    It 'an E3 without Teams, <Name>, log <Log>: a smaller plan is named as <Target>, a year <Amount>' -ForEach @(
        # A call is made in Teams, so the smaller plan is named with it, also where the license held has none (the test above compares two rows that both hold a call).
        # Register item 71: not where a separate Teams license stays and supplies it.
        foreach ($stack in @(@{ Name = 'alone'; Skus = @('Microsoft_365_E3_(no_Teams)'); Beside = @{ Target = 'SPE_F1'; Teams = 'WithTeams'; Amount = 328.08d } }, @{ Name = 'with Teams Enterprise'; Skus = @('Microsoft_365_E3_(no_Teams)', 'Microsoft_Teams_EEA_New'); Beside = @{ Target = 'Microsoft_365_F3_EEA_(no_Teams)'; Teams = 'NoTeams'; Amount = 339.72d } })) {
            $stack + @{ Log = 'pstn' } + $stack.Beside
            $stack + @{ Log = 'none'; Target = 'Microsoft_365_F3_EEA_(no_Teams)'; Teams = 'NoTeams'; Amount = 339.72d }
        }
    ) {
        $model = Get-TpView (Get-TpViewRow -Skus $Skus -Log $Log)
        $model.TargetBaseSku | Should -BeExactly $Target
        $model.TargetTeams | Should -BeExactly $Teams
        $model.DeltaBaseAnnualEUR | Should -Be ([decimal]$Amount)
    }

    It 'an edition without Teams held: <Name>, desktop apps in use = <Desktop>, a year <Quiet> without a call and <Called> with one' -ForEach @(
        # The answer beside a call is the one the view gives beside Teams activity. In the Office 365 family F3 with Teams lists lower than F3 without.
        @{ Name = 'Office 365 E1'; Skus = @('Office_365_E1_(no_Teams)'); Desktop = $false; QuietSku = 'Office_365_E1_(no_Teams)'; Quiet = 0d; Called = 26.40d }
        @{ Name = 'Office 365 E3'; Skus = @('O365_w/o_Teams_Bundle_E3'); Desktop = $false; QuietSku = 'Office_365_F3_EEA_(no_Teams)'; Quiet = 165.48d; Called = 193.32d }
        @{ Name = 'Office 365 F3'; Skus = @('Office_365_F3_EEA_(no_Teams)'); Desktop = $false; QuietSku = 'Office_365_F3_EEA_(no_Teams)'; Quiet = 0d; Called = 27.84d }
        @{ Name = 'Office 365 F3'; Skus = @('Office_365_F3_EEA_(no_Teams)'); Desktop = $true; QuietSku = 'Office_365_F3_EEA_(no_Teams)'; Quiet = 0d; Called = 27.84d }
        @{ Name = 'Business Basic'; Skus = @('Microsoft_365_Business_Basic_EEA_(no_Teams)'); Desktop = $false; QuietSku = 'Microsoft_365_Business_Basic_EEA_(no_Teams)'; Quiet = 0d; Called = 14.64d }
        @{ Name = 'Business Standard'; Skus = @('Microsoft_365_Business_Standard_EEA_(no_Teams)'); Desktop = $false; QuietSku = 'Office_365_F3_EEA_(no_Teams)'; Quiet = 57.96d; Called = 85.80d }
        @{ Name = 'Business Premium'; Skus = @('Microsoft_365_Business_Premium_(no_Teams)'); Desktop = $false; QuietSku = 'Microsoft_365_F3_EEA_(no_Teams)'; Quiet = 97.92d; Called = 86.28d; CalledSku = 'SPE_F1' }
    ) {
        $active = Get-TpViewRow -Skus $Skus -Log pstn -Desktop:$Desktop
        $active.'Teams: Private Chat' = 4
        $quietModel = Get-TpView (Get-TpViewRow -Skus $Skus -Log none -Desktop:$Desktop)
        $calledModel = Get-TpView (Get-TpViewRow -Skus $Skus -Log pstn -Desktop:$Desktop)
        $quietModel.TargetBaseSku | Should -BeExactly $QuietSku
        $quietModel.DeltaBaseAnnualEUR | Should -Be ([decimal]$Quiet)
        $calledModel.TargetBaseSku | Should -BeExactly $(if ($CalledSku) { $CalledSku } else { 'DESKLESSPACK' })
        $calledModel.DeltaBaseAnnualEUR | Should -Be ([decimal]$Called)
        $calledModel.Evidence | Should -BeLike "*$script:tpCallNote*"
        (Get-TpViewAnswer $calledModel).Replace($script:tpCallNote, '') | Should -BeExactly (Get-TpViewAnswer (Get-TpView $active))
    }

    It 'beside a call, Copilot evidence "<Copilot>": a plan with Teams is shown no edition without it, and an edition without Teams keeps its position' -ForEach @(
        @{ Copilot = 'Recent use: Teams'; Target = 'Office_365_E1_(no_Teams)'; Amount = 166.92d }
        @{ Copilot = 'Verified prompt in the audit log'; Target = 'O365_w/o_Teams_Bundle_E3'; Amount = 0d }
    ) {
        foreach ($sku in 'SPE_E3', 'ENTERPRISEPACK', 'SPB', 'STANDARDPACK') {
            foreach ($desktop in $true, $false) {
                $row = Get-TpViewRow -Skus @($sku) -Log pstn -Desktop:$desktop
                $row.'Copilot Plan Evidence' = $Copilot
                (Get-TpView $row).TargetTeams | Should -BeExactly 'WithTeams' -Because "$sku, desktop apps in use = $desktop"
            }
        }
        $row = Get-TpViewRow -Skus @('O365_w/o_Teams_Bundle_E3') -Log pstn
        $row.'Copilot Plan Evidence' = $Copilot
        $model = Get-TpView $row
        $model.TargetBaseSku | Should -BeExactly $Target
        $model.TargetTeams | Should -BeExactly 'NoTeams'
        $model.DeltaBaseAnnualEUR | Should -Be ([decimal]$Amount)
    }

    It 'Teams counts that were not measured keep the edition held, call or no call: <Name>' -ForEach @(
        @{ Name = 'with Teams'; Skus = @('SPE_E3'); Teams = 'WithTeams' }, @{ Name = 'without Teams'; Skus = @('Microsoft_365_E3_(no_Teams)'); Teams = 'NoTeams' }
    ) {
        $answers = foreach ($log in 'pstn', 'none') {
            $row = Get-TpViewRow -Skus $Skus -Log $log
            foreach ($column in $script:tpTeamsColumns) { $row.$column = '' }
            $model = Get-TpView $row
            $model.TargetTeams | Should -BeExactly $Teams
            $model.DeltaBaseAnnualEUR | Should -BeGreaterThan 0
            Get-TpViewAnswer $model
        }
        $answers[0] | Should -BeExactly $answers[1]
    }

    It 'only the exact text of the column counts as a call: "<Cell>"' -ForEach @(
        foreach ($cell in 'calls recorded', 'Calls recorded: 3', 'No calls recorded', '', '(no column)') { @{ Cell = $cell } }
    ) {
        $row = Get-TpViewRow -Skus @('SPE_E3') -Log pstn -Desktop
        $row.'Telephone Activity Evidence' | Should -BeExactly 'Calls recorded'
        if ($Cell -eq '(no column)') { $row = $row | Select-Object -Property * -ExcludeProperty 'Telephone Activity Evidence' } else { $row.'Telephone Activity Evidence' = $Cell }
        $model = Get-TpView $row
        $model.TargetBaseSku | Should -BeExactly 'Microsoft_365_E3_(no_Teams)'
        $model.DeltaBaseAnnualEUR | Should -Be 38.88d
    }

    It 'the remediation plan totals of an account with a call hold nothing for the edition without Teams' {
        $rows = foreach ($log in 'pstn', 'none') { Get-TpViewRow -Skus @('SPE_E3') -Log $log -Desktop -Cards }
        $plans = foreach ($row in $rows) { (Get-TpPlan @($row)) | ConvertTo-Json -Depth 12 }
        $plans[0] | Should -Not -Match 'no_Teams'
        $plans[1] | Should -Match 'no_Teams'
    }
}

Describe 'The seat sweep reaches the telephone checks (audit finding 32)' {
    BeforeAll {
        $root = $script:tpRoot
        $jobPath = Join-Path $TestDrive 'phone-job.json'; $outPath = Join-Path $TestDrive 'phone-seats.json'; $wrapper = Join-Path $TestDrive 'phone-wrapper.ps1'
        @{ Root = $root; GridPath = "$root\tools\SeatSweep.Grid.psd1"; OutPath = $outPath; Label = 'phone'
           ScannerPath = "$root\tests\ScenarioTagScanner.psm1"; Families = @('Enterprise'); PstnData = @($true, $false)
           Shapes = @('gMbx', 'nonGuestEmailEntitled', 'nonGuestEmailEntitledCalls', 'nonGuestEmailEntitledE5PhoneOff', 'exMeasuredLegacyCalls', 'exForwardEmailOnlyCalls',
                      'nonGuestNoActCalls', 'nonGuestOdSyncStaleCalls', 'nonGuestSharedMbxIdleCalls', 'nonGuestSharedMbxBigCalls', 'disabledPlainCalls', 'exMeasuredWebCalls', 'gMbxCalls', 'roomDisabledCalls')
           Stacks = @('SPE_E3+MCOEV', 'ENTERPRISEPACK+MCOEV', 'Microsoft_Teams_EEA_New+MCOEV', 'SPE_E3+Microsoft_Teams_EEA_New+MCOEV', 'Microsoft_365_E5_(no_Teams)+Microsoft_Teams_EEA_New',
                      'SPE_E5+MCOPSTN1', 'SPE_E5+Operator_Connect_Mobile', 'SPE_E5', 'SPE_E3+PHONESYSTEM_VIRTUALUSER', 'MCOCAP+EXCHANGESTANDARD', 'SPE_E3', 'EXCHANGESTANDARD+Microsoft_Teams_EEA_New') } | ConvertTo-Json | Set-Content -LiteralPath $jobPath -Encoding utf8
        Set-Content -LiteralPath $wrapper -Encoding utf8 -Value @("using module '$root\modules\Classes.psm1'", "& '$root\tools\SeatSweep.Worker.ps1' -JobPath '$jobPath'", 'exit $LASTEXITCODE')
        $script:tpSweepLog = & pwsh -NoProfile -File $wrapper 2>&1
        $script:tpSweep = Get-Content -LiteralPath $outPath -Raw | ConvertFrom-Json
    }

    It 'evaluates every asked seat without a scenario error' {
        @($script:tpSweep.seats).Count | Should -Be 336 -Because (@($script:tpSweepLog) -join "`n")
        $script:tpSweep.scenarioErrors | Should -Be 0
    }

    It '<Tag> on <Stack>, <Shape>, call log <Pstn>: <Outcome>' -ForEach @(
        @{ Tag = 'TEAMS_UNBUNDLING'; Stack = 'SPE_E3+MCOEV'; Shape = 'nonGuestEmailEntitled'; Pstn = $true; Outcome = 'held' }
        @{ Tag = 'TEAMS_UNBUNDLING'; Stack = 'ENTERPRISEPACK+MCOEV'; Shape = 'nonGuestEmailEntitled'; Pstn = $false; Outcome = 'held' }
        # A guest with an idle mailbox: on the email-only seat 091 books nothing with or without a telephone license.
        @{ Tag = 'TEAMS_STANDALONE_SHELFWARE'; Stack = 'Microsoft_Teams_EEA_New+MCOEV'; Shape = 'gMbx'; Pstn = $true; Outcome = 'held' }
        @{ Tag = 'TEAMS_UNBUNDLING'; Stack = 'SPE_E5'; Shape = 'nonGuestEmailEntitled'; Pstn = $true; Outcome = 'booked' }
        @{ Tag = 'TEAMS_UNBUNDLING'; Stack = 'SPE_E5'; Shape = 'nonGuestEmailEntitled'; Pstn = $false; Outcome = 'held' }
        @{ Tag = 'TEAMS_UNBUNDLING'; Stack = 'SPE_E5'; Shape = 'nonGuestEmailEntitledE5PhoneOff'; Pstn = $false; Outcome = 'booked' }
        @{ Tag = 'TEAMS_UNBUNDLING'; Stack = 'SPE_E5+MCOPSTN1'; Shape = 'nonGuestEmailEntitled'; Pstn = $true; Outcome = 'held' }
        @{ Tag = 'TEAMS_UNBUNDLING'; Stack = 'SPE_E5+Operator_Connect_Mobile'; Shape = 'nonGuestEmailEntitled'; Pstn = $true; Outcome = 'held' }
        @{ Tag = 'TEAMS_UNBUNDLING'; Stack = 'SPE_E5'; Shape = 'nonGuestEmailEntitledCalls'; Pstn = $true; Outcome = 'absent' }
        # Without a telephone license: a recorded call withdraws both cards, and the same seat without a call log books.
        @{ Tag = 'TEAMS_UNBUNDLING'; Stack = 'SPE_E3'; Shape = 'nonGuestEmailEntitledCalls'; Pstn = $true; Outcome = 'absent' }
        @{ Tag = 'TEAMS_UNBUNDLING'; Stack = 'SPE_E3'; Shape = 'nonGuestEmailEntitledCalls'; Pstn = $false; Outcome = 'booked' }
        @{ Tag = 'TEAMS_STANDALONE_SHELFWARE'; Stack = 'EXCHANGESTANDARD+Microsoft_Teams_EEA_New'; Shape = 'gMbxCalls'; Pstn = $true; Outcome = 'absent' }
        @{ Tag = 'TEAMS_STANDALONE_SHELFWARE'; Stack = 'EXCHANGESTANDARD+Microsoft_Teams_EEA_New'; Shape = 'gMbxCalls'; Pstn = $false; Outcome = 'booked' }
        @{ Tag = 'EXO_ONLY_DOWNGRADE'; Stack = 'Microsoft_365_E5_(no_Teams)+Microsoft_Teams_EEA_New'; Shape = 'nonGuestEmailEntitled'; Pstn = $true; Outcome = 'booked' }
        @{ Tag = 'EXO_ONLY_DOWNGRADE'; Stack = 'Microsoft_365_E5_(no_Teams)+Microsoft_Teams_EEA_New'; Shape = 'nonGuestEmailEntitled'; Pstn = $false; Outcome = 'held' }
        @{ Tag = 'EXO_ONLY_DOWNGRADE'; Stack = 'Microsoft_365_E5_(no_Teams)+Microsoft_Teams_EEA_New'; Shape = 'nonGuestEmailEntitledCalls'; Pstn = $true; Outcome = 'absent' }
        @{ Tag = 'LEGACY_SERVICE'; Stack = 'SPE_E5'; Shape = 'exMeasuredLegacyCalls'; Pstn = $true; Outcome = 'absent' }
        @{ Tag = 'LEGACY_SERVICE'; Stack = 'SPE_E5'; Shape = 'exMeasuredLegacyCalls'; Pstn = $false; Outcome = 'held' }
        @{ Tag = 'LEGACY_SERVICE'; Stack = 'SPE_E3'; Shape = 'exMeasuredLegacyCalls'; Pstn = $true; Outcome = 'absent' }
        @{ Tag = 'LEGACY_SERVICE'; Stack = 'SPE_E3'; Shape = 'exMeasuredLegacyCalls'; Pstn = $false; Outcome = 'booked' }
        @{ Tag = 'FORWARDING_MAILBOX'; Stack = 'SPE_E5'; Shape = 'exForwardEmailOnlyCalls'; Pstn = $true; Outcome = 'absent' }
        @{ Tag = 'FORWARDING_MAILBOX'; Stack = 'SPE_E5'; Shape = 'exForwardEmailOnlyCalls'; Pstn = $false; Outcome = 'held' }
        @{ Tag = 'FORWARDING_MAILBOX'; Stack = 'SPE_E3'; Shape = 'exForwardEmailOnlyCalls'; Pstn = $true; Outcome = 'absent' }
        @{ Tag = 'FORWARDING_MAILBOX'; Stack = 'SPE_E3'; Shape = 'exForwardEmailOnlyCalls'; Pstn = $false; Outcome = 'booked' }
        # The remaining routes: with calls, then the same seat without a call log (the axis switches the recorded calls off with it).
        @{ Tag = 'NO_ACTIVITY'; Stack = 'SPE_E5'; Shape = 'nonGuestNoActCalls'; Pstn = $true; Outcome = 'absent' }
        @{ Tag = 'NO_ACTIVITY'; Stack = 'SPE_E5'; Shape = 'nonGuestNoActCalls'; Pstn = $false; Outcome = 'held' }
        @{ Tag = 'BACKGROUND_SYNC'; Stack = 'SPE_E3+MCOEV'; Shape = 'nonGuestOdSyncStaleCalls'; Pstn = $true; Outcome = 'absent' }
        @{ Tag = 'BACKGROUND_SYNC'; Stack = 'SPE_E5'; Shape = 'nonGuestOdSyncStaleCalls'; Pstn = $false; Outcome = 'held' }
        @{ Tag = 'SHARED_MAILBOX'; Stack = 'SPE_E5'; Shape = 'nonGuestSharedMbxIdleCalls'; Pstn = $true; Outcome = 'held' }
        @{ Tag = 'NON_HUMAN_PREMIUM'; Stack = 'SPE_E5'; Shape = 'nonGuestSharedMbxBigCalls'; Pstn = $true; Outcome = 'held' }
        @{ Tag = 'DISABLED_ACCOUNT'; Stack = 'SPE_E5'; Shape = 'disabledPlainCalls'; Pstn = $true; Outcome = 'held' }
        @{ Tag = 'DISABLED_ACCOUNT'; Stack = 'SPE_E3+PHONESYSTEM_VIRTUALUSER'; Shape = 'disabledPlainCalls'; Pstn = $false; Outcome = 'held' }
        @{ Tag = 'SHARED_MAILBOX'; Stack = 'MCOCAP+EXCHANGESTANDARD'; Shape = 'nonGuestSharedMbxIdleCalls'; Pstn = $true; Outcome = 'held' }
        @{ Tag = 'FRONTLINE_BLOCKED'; Stack = 'SPE_E5'; Shape = 'exMeasuredWebCalls'; Pstn = $true; Outcome = 'held' }
        @{ Tag = 'GUEST_REVIEW'; Stack = 'SPE_E5'; Shape = 'gMbxCalls'; Pstn = $true; Outcome = 'absent' }
        @{ Tag = 'GUEST_REVIEW'; Stack = 'SPE_E5'; Shape = 'gMbxCalls'; Pstn = $false; Outcome = 'held' }
        @{ Tag = 'GUEST_REVIEW'; Stack = 'SPE_E3'; Shape = 'gMbxCalls'; Pstn = $true; Outcome = 'absent' }
        @{ Tag = 'GUEST_REVIEW'; Stack = 'SPE_E3'; Shape = 'gMbxCalls'; Pstn = $false; Outcome = 'booked' }
        @{ Tag = 'ROOM_EQUIPMENT'; Stack = 'SPE_E5'; Shape = 'roomDisabledCalls'; Pstn = $true; Outcome = 'held' }
    ) {
        $seat = @($script:tpSweep.seats | Where-Object { $_.shape -eq $Shape -and $_.stack -eq $Stack -and [bool]$_.pstn -eq $Pstn })
        $seat.Count | Should -Be 1
        $cards = @($seat[0].recs | Where-Object { $_.tag -eq $Tag })
        if ($Outcome -eq 'absent') { $cards.Count | Should -Be 0; return }
        $cards.Count | Should -Be 1
        $cards[0].tier | Should -Be 2
        if ($Outcome -eq 'held') { $cards[0].savings | Should -Be 0; $cards[0].flaggedSkus | Should -BeExactly '' } else { $cards[0].savings | Should -BeGreaterThan 0; $cards[0].confidence | Should -Not -BeNullOrEmpty }
    }
}
