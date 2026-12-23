# Shared between the trees. The synthetic user/usage shape follows E3OneClaimPerSeat.
function New-B1Seat {
    param(
        [Parameter(Mandatory)][string[]]$Skus,
        [string]$Upn,
        [int]$MailboxMb = 10,
        [switch]$Hold,
        [switch]$MailOnly,
        [switch]$Shared,
        [switch]$NoSurvivingP1,
        $CollectedEntra,
        [switch]$TeamsDesktop,
        [ValidateSet('Enterprise', 'Business')][string]$Family = 'Enterprise',
        # The account's row of the Copilot usage report; none by default (the loaded report has no row for it).
        $Copilot
    )
    $thresholds = @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
    $entra = @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; IncompleteRoleTemplates=@{}; IncompleteRoleNames=@(); PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true }
    if ($CollectedEntra) { $entra=$CollectedEntra }
    $exo = @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
    $inventory = @{
        LkpUserObj = @{}; UserLicenseMap = @{}; UserDisabledPlansMap = @{}; LkpSignIn = @{}; SignInDataLoaded = $true
        LkpMailboxType = @{}; LkpLitigationHold = @{}; LkpArchiveStatus = @{}; LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
        LkpRecipientType = @{}; RecipientSweepLoaded = $true; LkpArchiveSizeMB = @{}; LkpCrossPremisesArchive = @{}
        LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
        HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
    }
    [void]$inventory.HighPrivRoles.Add('Synthetic Role')
    # Both archive sweeps and the usage report confirm absence. A size of
    # zero would instead prove provisioning under the #498 contract.
    $inventory.MailboxSweepLoaded=$true
    $inventory.LkpArchiveStatus[$upn]='None'
    $inventory.LkpRecipientArchiveStatus=@{ $upn='None' }
    # Cross-premises inventory contains positives only. Any key sets the context flag.
    $inventory.CloudLicensingLoaded=$true
    $inventory.ClAssignmentErrorsLoaded=$true
    $inventory.LkpUserObj[$upn] = [pscustomobject]@{ DisplayName = $upn; Department = 'Synthetic'; UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = '2020-01-15T00:00:00Z' }
    $inventory.UserLicenseMap[$upn] = ($Skus -join '; ')
    $inventory.UserDisabledPlansMap[$upn] = @()
    if ($NoSurvivingP1) {
        # Keep the add-on review visible but disable its own P1/P2 service plans.
        $inventory.UserLicenseOffTokensMap=@{ $upn=@{ M365_DEFENDER_SUITE_BUSINESS=@('AAD_PREMIUM','AAD_PREMIUM_P2') } }
    }
    $inventory.LkpMailboxType[$upn] = if ($Shared) { 'SharedMailbox' } else { 'UserMailbox' }
    if ($Hold) { $inventory.LkpLitigationHold[$upn] = $true }
    $signIn = $script:instant.AddDays(-20).ToString('yyyy-MM-ddTHH:mm:ssZ')
    $inventory.LkpSignIn[$upn] = @{ lastSignInDateTime = $signIn; lastNonInteractiveSignInDateTime = $signIn }
    $lookups = @{ ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
    # Audit finding 36: a complete activation report without a row for this account, a measured No for shared computer activation.
    $lookups.ActivationsFeed = @{ HasSharedColumn = $true; NamelessRows = 0; AllJoined = $true }
    $lookups.ActiveUser[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' }
    $lookups.Email[$upn] = [pscustomobject]@{ 'Send Count' = 40; 'Receive Count' = 300; 'Read Count' = 200 }
    $lookups.Teams[$upn] = [pscustomobject]@{ 'Team Chat Message Count' = 30; 'Private Chat Message Count' = 20; 'Call Count' = 0; 'Meeting Count' = 5; 'Meetings Organized Count' = 0 }
    $lookups.M365App[$upn] = [pscustomobject]@{ 'Word (Web)' = 'Yes'; 'Excel (Web)' = 'Yes'; 'Outlook (Web)' = 'Yes' }
    if ($MailOnly) {
        $lookups.Teams[$upn]=[pscustomobject]@{ 'Team Chat Message Count'=0; 'Private Chat Message Count'=0; 'Call Count'=0; 'Meeting Count'=0; 'Meetings Organized Count'=0 }
        $lookups.M365App[$upn]=[pscustomobject]@{ 'Word (Web)'='No'; 'Excel (Web)'='No'; 'Outlook (Web)'='No' }
    }
    $lookups.Mailbox[$upn] = [pscustomobject]@{ 'Storage Used (Byte)' = ([int64]$MailboxMb * 1MB); 'Item Count' = 10; 'Has Archive' = 'False' }
    $lookups.TeamsDevice[$upn]=[pscustomobject]@{ 'Used Windows'=$(if ($TeamsDesktop) { 'Yes' } else { 'No' }) }
    $lookups.OneDrive[$upn]=[pscustomobject]@{ 'Viewed Or Edited File Count'=0; 'Synced File Count'=0; 'Shared Internally File Count'=0; 'Shared Externally File Count'=0 }
    $lookups.SharePoint[$upn]=[pscustomobject]@{ 'Viewed Or Edited File Count'=0; 'Visited Page Count'=0; 'Shared Internally File Count'=0; 'Shared Externally File Count'=0 }
    $lookups.EmailApp[$upn]=[pscustomobject]@{ 'Outlook For Web'=$false; 'Outlook For Windows'=$false; 'IMAP4 App'=$false }
    $lookups.ODUsage[$upn]=[pscustomobject]@{ 'Storage Used (Byte)'=0; 'File Count'=0 }
    if ($Copilot) { $lookups.CopilotUsage[$upn] = $Copilot }
    $available = [System.Collections.Generic.List[string]]::new()
    foreach ($token in @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData', 'PstnData')) { $available.Add($token) }
    $tenant = @{
        AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:catalog; ReportPeriod = 'D90'; InactiveSignInDays = 90; PimDataLoaded=$true; AdminRolesLoaded=$true; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
        UserDisabledPlansMap = $inventory.UserDisabledPlansMap; Lookups = $lookups; ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true
        TenantFamily = $Family; ManagedDevicesLoaded = $true; ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
        PstnCallProfile = @{ $upn = @{ Domestic = 0; International = 0; Unknown = 0; Total = 0; Conference = 0; DirectRouting = 0 } }
        PstnDataComplete = $true; PstnDirectRoutingLoaded = $true; PstnDirectRoutingComplete = $true; PstnWindowDays = 90
        E1ToBasicEligible = ($Family -eq 'Business'); E3ToBpEligible = ($Family -eq 'Business'); AppsEntToBizEligible = ($Family -eq 'Business')
    }
    if ($NoSurvivingP1) { $tenant.UserLicenseOffTokensMap=$inventory.UserLicenseOffTokensMap }
    $tenant.AvailableData = [string[]]$available.ToArray()
    $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -EntraData $entra -ExoData $exo -SkuData $script:catalog -Thresholds $thresholds -Now $script:instant
    if ($null -eq $ctx) { throw "Build-UserContext returned no context for $upn" }
    # The orchestrator stamps the tenant's Azure Virtual Desktop answer. The frozen baseline has no such field.
    if ($ctx.PSObject.Properties['AvdEvidence']) { $ctx.AvdEvidence = 'Not set up' }
    # The seat is what the tests say it is, or the run stops here.
    if ($ctx.UsesDesktop -or $ctx.UsesWeb -eq [bool]$MailOnly) { throw 'Unexpected application activity' }
    if ([bool]$ctx.IsLitigationHold -ne [bool]$Hold) { throw "the seat's hold is not $([bool]$Hold)" }
    return @{ Ctx = $ctx; Tenant = $tenant; Inventory = $inventory }
}

function Get-B1Stack($Position,$Shape) {
    if ($Shape -like 'Routes*') {
        switch ($Position) {
            4 { return @{ Skus=@('SPE_E3'); MailboxMb=46000 } }
            6 { return @{ Skus=@('SPE_E3'); MailboxMb=10 } }
            8 { return @{ Skus=@('SPE_E3'); Shared=$true; MailboxMb=53000 } }
            10 { return @{ Skus=@('SPE_E3'); MailboxMb=100 } }
            default { return Get-B1Stack $Position Inclusion }
        }
    }
    $stack=@('ENTERPRISEPACK','MCOEV','POWER_BI_PRO')
    if ($Shape -in 'Inclusion','Exclusion','LargeOut','LargeIn','ContinuedIn','ContinuedOut') {
        switch ($Position) {
            2 { return @{ Skus=@('SPB'); TeamsDesktop=$true } }
            4 { return @{ Skus=@('SPE_E3'); Shared=$true; MailboxMb=53000 } }
            6 { return @{ Skus=@('[UNLICENSED]') } }
            7 { return @{ Skus=@('AAD_PREMIUM_P2') } }
            8 { return @{ Skus=@('O365_BUSINESS_PREMIUM','M365EDU_A3_FACULTY'); Shared=$true; MailboxMb=53000 } }
            10 { return @{ Skus=@('SPB','M365_DEFENDER_SUITE_BUSINESS'); TeamsDesktop=$true; NoSurvivingP1=$true } }
            9 { return @{ Skus=@('Microsoft_365_E3_(no_Teams)'); MailOnly=$true; MailboxMb=53000 } }
        }
    }
    if ($Shape -eq 'Claims') {
        switch ($Position) {
            1 { return @{ Skus=$stack; MailboxMb=46000 } }
            2 { return @{ Skus=@('ENTERPRISEPACK'); MailboxMb=46000 } }
            3 { return @{ Skus=$stack; MailOnly=$true; MailboxMb=46000 } }
            4 { return @{ Skus=@('ENTERPRISEPACK'); MailOnly=$true; MailboxMb=46000 } }
        }
    }
    switch ($Position) {
        5 { @{ Skus=@('O365_BUSINESS_PREMIUM') } }
        6 { @{ Skus=$stack } }
        7 { @{ Skus=@('ENTERPRISEPACK'); TeamsDesktop=$true } }
        8 { @{ Skus=$stack + 'AAD_PREMIUM_P2' } }
        9 { @{ Skus=@('ENTERPRISEPACK','POWER_BI_PRO','THREAT_INTELLIGENCE','MCOMEETADV'); TeamsDesktop=$true } }
        10 { @{ Skus=@('SPE_E3'); Hold=$true } }
        default { @{ Skus=@('SPE_E3'); MailboxMb=46000 } }
    }
}
