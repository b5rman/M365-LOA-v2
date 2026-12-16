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
    $script:tpSentence = 'No PSTN or Direct Routing calls were recorded during the period checked. Before switching, verify that no assigned telephone number or operational phone service depends on Teams.'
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
        $tenant = @{ SkuData = $script:tpSku; AvailableData = [string[]]@('ActivityData') }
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
            SkuData = $script:tpSku; ReportPeriod = 'D90'; InactiveSignInDays = 90; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; Lookups = $lookups
            UserLicenseOffTokensMap = $(if ($Off.Count) { @{ $upn = $Off } } else { @{} })
            ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true; TenantFamily = 'Enterprise'; ManagedDevicesLoaded = $true
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
        }
        Set-TpLog -Tenant $tenant -Log $Log
        $build = @{
            UPN = $upn; Lookups = $lookups; SkuInventoryData = $inventory; SkuData = $script:tpSku; Now = $now
            EntraData = @{ AdminRoles = @{}; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true }
            ExoData = @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
            Thresholds = @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        }
        $ctx = Build-UserContext @build
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''; $ctx.MdoCoverageNonBuiltIn = $false
        if ($Pop3) { $ctx.EmailApp = [pscustomobject]@{ 'POP3 App' = 'True' }; $ctx.EmailClientsStr = 'POP3' }
        if ($Forward) { $ctx.ForwardingTarget = 'x@fabrikam.example'; $ctx.ForwardingIsExternal = -not $Internal; $ctx.DeliverAndForward = $false }
        return @{ Ctx = $ctx; Tenant = $tenant; Inventory = $inventory }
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
        @{ State = 'Held'; Name = 'the second license is Teams Essentials, which has no plan data'; Skus = @('SPE_E3', 'MCOEV', 'TEAMS_ESSENTIALS_AAD'); Removed = @('SPE_E3') }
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
        $tenant = @{ SkuData = $script:tpSku; AvailableData = [string[]]@('ActivityData'); UserDisabledPlansMap = @{ $script:tpUpn = @('MCOEV') }; UserLicenseOffTokensMap = @{} }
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
        foreach ($log in 'pstn', 'zero', 'none') {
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
        @{ Card = '090'; Name = 'Microsoft 365 E3 + Teams Phone + a second Teams license'; Skus = @('SPE_E3', 'MCOEV', 'Microsoft_Teams_EEA_New'); Amount = 38.88d; Confidence = 'Medium'; Log = 'pstn' }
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
        @{ Log = 'zero'; Amount = 732.48d; Asks = $true }, @{ Log = 'none'; Amount = 0d; Asks = $false }, @{ Log = 'pstn'; Amount = 0d; Asks = $false }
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
        @{ Name = 'E5'; Skus = @('SPE_E5'); Log = 'pstn' }, @{ Name = 'E5'; Skus = @('SPE_E5'); Log = 'none' }
        @{ Name = 'E3 + Teams Phone'; Skus = @('SPE_E3', 'MCOEV'); Log = 'zero' }, @{ Name = 'E7'; Skus = @('MICROSOFT_365_E7'); Log = 'pstn' }
    ) {
        $seat = New-TpSeat -Skus $Skus -Log $Log -Pop3
        $card = (Invoke-TpCard -Number '130' -Seat $seat)[0]
        Assert-TpHeld $card @($seat.Ctx.SkuList)
        $card.Text | Should -Match 'Email activity via legacy protocols only \(POP3'
        $card.Text | Should -Match 'verify this client authenticates via OAuth'
        $card.Text | Should -Not -Match 'better fit'
    }

    It '135 holds the <Kind> card on E5, log <Log>' -ForEach @(
        @{ Kind = 'external'; Internal = $false; Log = 'pstn' }, @{ Kind = 'external'; Internal = $false; Log = 'none' }, @{ Kind = 'internal'; Internal = $true; Log = 'pstn' }
    ) {
        $card = (Invoke-TpCard -Number '135' -Seat (New-TpSeat -Skus 'SPE_E5' -Log $Log -Forward -Internal:$Internal))[0]
        Assert-TpHeld $card @('SPE_E5')
        $card.Text | Should -Match 'forwards all mail to x@fabrikam\.example'
        if (-not $Internal) { $card.Text | Should -Match 'that conversion is not proposed while this is open\.' }
    }

    It '(control) 130 and 135 book as before on an account without a voice license' {
        (Invoke-TpCard -Number '130' -Seat (New-TpSeat -Skus 'SPE_E3' -Log 'none' -Pop3))[0].Savings | Should -Be 434.04d
        $card = (Invoke-TpCard -Number '135' -Seat (New-TpSeat -Skus 'SPE_E3' -Log 'none' -Forward))[0]
        $card.Savings | Should -Be 476.04d
        $card.Confidence | Should -Be 'Medium'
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

    It 'the check #453 left open: where 090 stands down beside a duplicate, the package removes that duplicate and proposes no Teams swap' {
        $run = Invoke-TpChain -Seat (New-TpSeat -Skus 'SPE_E5', 'SPE_E5_CALLINGMINUTES')
        @($run.Recs | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' }).Count | Should -Be 0
        $run.Packages | Should -Be @('Remove suite-covered standalone licenses')
    }
}

Describe 'The seat sweep reaches the telephone checks (audit finding 32)' {
    BeforeAll {
        $root = $script:tpRoot
        $jobPath = Join-Path $TestDrive 'phone-job.json'; $outPath = Join-Path $TestDrive 'phone-seats.json'; $wrapper = Join-Path $TestDrive 'phone-wrapper.ps1'
        @{ Root = $root; GridPath = "$root\tools\SeatSweep.Grid.psd1"; OutPath = $outPath; Label = 'phone'
           ScannerPath = "$root\tests\ScenarioTagScanner.psm1"; Families = @('Enterprise'); PstnData = @($true, $false)
           Shapes = @('gMbx', 'nonGuestEmailEntitled', 'nonGuestEmailEntitledCalls', 'nonGuestEmailEntitledE5PhoneOff', 'exMeasuredLegacyCalls', 'exForwardEmailOnlyCalls')
           Stacks = @('SPE_E3+MCOEV', 'ENTERPRISEPACK+MCOEV', 'Microsoft_Teams_EEA_New+MCOEV', 'SPE_E3+Microsoft_Teams_EEA_New+MCOEV', 'Microsoft_365_E5_(no_Teams)+Microsoft_Teams_EEA_New',
                      'SPE_E5+MCOPSTN1', 'SPE_E5+Operator_Connect_Mobile', 'SPE_E5') } | ConvertTo-Json | Set-Content -LiteralPath $jobPath -Encoding utf8
        Set-Content -LiteralPath $wrapper -Encoding utf8 -Value @("using module '$root\modules\Classes.psm1'", "& '$root\tools\SeatSweep.Worker.ps1' -JobPath '$jobPath'", 'exit $LASTEXITCODE')
        $script:tpSweepLog = & pwsh -NoProfile -File $wrapper 2>&1
        $script:tpSweep = Get-Content -LiteralPath $outPath -Raw | ConvertFrom-Json
    }

    It 'evaluates every asked seat without a scenario error' {
        @($script:tpSweep.seats).Count | Should -Be 96 -Because (@($script:tpSweepLog) -join "`n")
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
        @{ Tag = 'EXO_ONLY_DOWNGRADE'; Stack = 'Microsoft_365_E5_(no_Teams)+Microsoft_Teams_EEA_New'; Shape = 'nonGuestEmailEntitled'; Pstn = $true; Outcome = 'booked' }
        @{ Tag = 'EXO_ONLY_DOWNGRADE'; Stack = 'Microsoft_365_E5_(no_Teams)+Microsoft_Teams_EEA_New'; Shape = 'nonGuestEmailEntitled'; Pstn = $false; Outcome = 'held' }
        @{ Tag = 'EXO_ONLY_DOWNGRADE'; Stack = 'Microsoft_365_E5_(no_Teams)+Microsoft_Teams_EEA_New'; Shape = 'nonGuestEmailEntitledCalls'; Pstn = $true; Outcome = 'absent' }
        @{ Tag = 'LEGACY_SERVICE'; Stack = 'SPE_E5'; Shape = 'exMeasuredLegacyCalls'; Pstn = $true; Outcome = 'held' }
        @{ Tag = 'FORWARDING_MAILBOX'; Stack = 'SPE_E5'; Shape = 'exForwardEmailOnlyCalls'; Pstn = $true; Outcome = 'held' }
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
