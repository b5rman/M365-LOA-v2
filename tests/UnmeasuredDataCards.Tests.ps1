using module ..\modules\Classes.psm1

# Six cards that read data which was never collected as if it had been measured: 028, 100, 155, 225, 245 and 271.
# Every one books EUR 0 before and after.
#
# HOW THE SEATS ARE BUILT. A source that failed leaves what a real run leaves: no lookup rows, no availability token from the
# real Get-AvailableDataTokens, and the collector's own flag on false. The real Build-UserContext, the card and the real row
# follow. Synthetic contoso seats.
#
# A test marked (control) passes on master 95204396: it is there so that the change cannot satisfy the others by hedging always.

BeforeAll {
    foreach ($module in 'Helpers', 'ScenarioEngine', 'UserContext', 'OutputWriter', 'TagDisplay') {
        Import-Module "$PSScriptRoot\..\modules\$module.psm1" -Force -DisableNameChecking
    }
    $script:udcRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:udcNow = [datetime]::UtcNow
    $script:udcUpn = 'seat@contoso.com'
    $script:udcSku = Initialize-SkuData -ScriptRoot $script:udcRoot -WarningAction SilentlyContinue 6>$null
    $script:udcScenarios = @(Import-Scenarios -Path (Join-Path $script:udcRoot 'scenarios'))

    # One seat. -Failed: the sources this run could not read. Exchange is a run without Exchange Online, which reads no Defender
    # policy either; Mailbox is an account the mailbox usage report has no row for.
    function script:New-UdcSeat {
        param(
            [string[]]$Skus = @('SPE_E3'),
            [ValidateSet('Exchange', 'Ca', 'Mdo', 'Mailbox', 'AppUsage', 'TeamsDevice', 'Devices', 'SignIn', 'Activations')][string[]]$Failed = @(),
            [string]$MailboxType = 'UserMailbox', [string]$RecipientType = 'UserMailbox', [string]$ArchiveStatus = 'None', [string]$GraphArchive = 'False',
            [long]$MailboxBytes = 10MB, [long]$OneDriveBytes = 0, [int]$Mail = 5, [int]$Devices = 0,
            [AllowNull()][string]$SignIn = 'yesterday', [AllowNull()][string]$NonInteractive = 'yesterday',
            [string[]]$AppColumns = @(), [string[]]$TeamsColumns = @(), [string]$CaPolicies = '', [string]$MdoCoverage = '',
            [int]$WindowsActivations = 0, [int]$MacActivations = 0, [int]$MobileActivations = 0, [hashtable]$SwitchedOff = @{}
        )
        $upn = $script:udcUpn
        $exchange = 'Exchange' -notin $Failed
        $day = { param($when) if ($when -eq 'yesterday') { $script:udcNow.AddDays(-1) } else { $script:udcNow.AddDays(-[int]$when) } }
        $inventory = @{
            LkpUserObj = @{ $upn = [pscustomobject]@{ DisplayName = 'Seat'; Department = 'Sales'; UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = '2020-01-15T00:00:00Z' } }
            UserLicenseMap = @{}; UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = @{}
            LkpSignIn = @{}; SignInDataLoaded = ('SignIn' -notin $Failed); MailboxSweepLoaded = $exchange; RecipientSweepLoaded = $exchange
            LkpMailboxType = @{}; LkpRecipientType = @{}; LkpArchiveStatus = @{}; LkpRecipientArchiveStatus = @{}
            LkpLitigationHold = @{}; LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpArchiveSizeMB = @{}; LkpCrossPremisesArchive = @{}; LkpSmtpToUpn = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        if ($Skus) { $inventory.UserLicenseMap[$upn] = $Skus -join '; '; $inventory.UserDisabledPlansMap[$upn] = @() }
        if ($SwitchedOff.Count) {
            $inventory.UserLicenseOffTokensMap[$upn] = @{}
            foreach ($held in $SwitchedOff.Keys) { $inventory.UserLicenseOffTokensMap[$upn][$held] = [string[]]$SwitchedOff[$held] }
            $inventory.UserDisabledPlansMap[$upn] = [string[]]@($SwitchedOff.Values | ForEach-Object { $_ })
        }
        if ($exchange) {
            $inventory.LkpMailboxType['other@contoso.com'] = 'UserMailbox'
            $inventory.LkpRecipientType[$upn] = $RecipientType
            if ($MailboxType) { $inventory.LkpMailboxType[$upn] = $MailboxType; $inventory.LkpArchiveStatus[$upn] = $ArchiveStatus; $inventory.LkpRecipientArchiveStatus[$upn] = $ArchiveStatus }
        }
        if ('SignIn' -notin $Failed) {
            $inventory.LkpSignIn[$upn] = @{
                lastSignInDateTime               = $(if ($SignIn) { (& $day $SignIn).ToString('yyyy-MM-ddTHH:mm:ssZ') })
                lastNonInteractiveSignInDateTime = $(if ($NonInteractive) { (& $day $NonInteractive).ToString('yyyy-MM-ddTHH:mm:ssZ') })
            }
        }
        $lookups = @{ Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; EmailApp = @{}; ODUsage = @{}; Mailbox = @{}; M365App = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser = @{ $upn = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' } }
        $lookups.Email[$upn] = [pscustomobject]@{ 'Send Count' = $Mail; 'Receive Count' = $Mail; 'Read Count' = $Mail }
        if ('Mailbox' -notin $Failed) { $lookups.Mailbox[$upn] = [pscustomobject]@{ 'Storage Used (Byte)' = $MailboxBytes; 'Item Count' = 10; 'Has Archive' = $GraphArchive } }
        if ($OneDriveBytes) { $lookups.ODUsage[$upn] = [pscustomobject]@{ 'Storage Used (Byte)' = $OneDriveBytes; 'File Count' = 12 } }
        if ('AppUsage' -notin $Failed) {
            $row = [ordered]@{ 'User Principal Name' = $upn }
            foreach ($column in 'Windows', 'Mac', 'Mobile', 'Web', 'Word (Windows)', 'Word (Web)', 'Word (Mobile)') { $row[$column] = $(if ($column -in $AppColumns) { 'Yes' } else { 'No' }) }
            $lookups.M365App[$upn] = [pscustomobject]$row
        }
        if ('TeamsDevice' -notin $Failed -and $TeamsColumns) {
            $row = [ordered]@{ 'User Principal Name' = $upn }
            foreach ($column in 'Used Web', 'Used Windows', 'Used iOS') { $row[$column] = $(if ($column -in $TeamsColumns) { 'Yes' } else { 'No' }) }
            $lookups.TeamsDevice[$upn] = [pscustomobject]$row
        }
        # Rows without the report's load status are what no run leaves; the pair below makes sure the card asks the token, not the rows.
        if ($WindowsActivations -or $MacActivations -or $MobileActivations) {
            $lookups.Activations[$upn] = @([pscustomobject]@{ 'User Principal Name' = $upn; 'Product Type' = 'MICROSOFT 365 APPS FOR ENTERPRISE'; 'Windows' = "$WindowsActivations"; 'Mac' = "$MacActivations"; 'iOS' = "$MobileActivations"; 'Android' = '0' })
        }
        $status = @{}
        foreach ($report in 'emailActivity', 'teamsActivity', 'oneDriveActivity', 'sharePointActivity', 'activations', 'copilotUsage', 'emailAppUsage') { $status[$report] = $true }
        $status.activations = 'Activations' -notin $Failed
        $status.m365AppDetail = 'AppUsage' -notin $Failed
        $status.teamsDeviceUsage = 'TeamsDevice' -notin $Failed
        $entra = @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = ('Ca' -notin $Failed); ManagedDeviceCount = @{}; ManagedDevices = @{} }
        if ($Devices -and 'Devices' -notin $Failed) {
            $entra.ManagedDeviceCount[$upn] = $Devices
            $entra.ManagedDevices[$upn] = @{ OldestSync = $script:udcNow.AddDays(-2); NewestSync = $script:udcNow.AddDays(-2); StaleCount = 0; NeverSyncedCount = 0 }
        }
        $tenant = @{
            SkuData = $script:udcSku; ReportPeriod = 'D90'; InactiveSignInDays = 90; TenantFamily = 'Enterprise'; BusinessFamilyProvisioned = 10; Lookups = $lookups
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; UserLicenseOffTokensMap = $inventory.UserLicenseOffTokensMap
            ExoConnected = $exchange; ExoDataPopulated = ($inventory.LkpMailboxType.Count -gt 0); MdoCoverageChecked = ($exchange -and 'Mdo' -notin $Failed)
            CaDataLoaded = ('Ca' -notin $Failed); ManagedDevicesLoaded = ('Devices' -notin $Failed)
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            # Finding 32: an E5 without call records is held, so the call evidence is stated.
            PstnCallProfile = @{}; PstnDataComplete = $true; PstnDirectRoutingLoaded = $true; PstnDirectRoutingComplete = $true
            AvailableData = Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded ('SignIn' -notin $Failed) -ReportLoadStatus $status -PstnDataLoaded $true -WarningAction SilentlyContinue 6>$null
        }
        $thresholds = @{ ExchangeLow = 50; ExchangeHigh = 500; TeamsLow = 20; TeamsHigh = 200; OneDriveLow = 10; OneDriveHigh = 100; SharePointLow = 10; SharePointHigh = 100; InactiveSignInDays = 90 }
        $context = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -SkuData $script:udcSku -Thresholds $thresholds -Now $script:udcNow `
            -EntraData $entra -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
        if ($null -eq $context) { throw 'Build-UserContext returned no context' }
        # Outside the 14 days a new assignment gets, and measured: card 271 otherwise adds a note of its own.
        if ($Skus) { $context.LastLicenseChange = $script:udcNow.AddDays(-200).ToString('yyyy-MM-ddTHH:mm:ssZ') }
        $context.CaPolicies = $CaPolicies; $context.RiskPolicies = ''; $context.MdoPolicyCoverage = $MdoCoverage; $context.MdoCoverageNonBuiltIn = [bool]$MdoCoverage
        return @{ Ctx = $context; Tenant = $tenant; Inventory = $inventory }
    }
    # The whole scenario set in order, then the real row. A scenario that threw would read as "no card".
    function script:Get-UdcCard {
        param($Seat, [string]$Tag)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:udcScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat' }
        $cards = @($recs | Where-Object { $_.Tag -eq $Tag })
        foreach ($card in $cards) { if ($card.Savings -isnot [decimal] -or $card.Savings -ne 0) { throw "$Tag books $($card.Savings)" } }
        return , $cards
    }
}

Describe 'Card 271 names the trade-offs it could not check' {
    BeforeAll {
        function script:Get-Udc271 { param([hashtable]$With = @{}) $cards = Get-UdcCard -Seat (New-UdcSeat @With) -Tag 'NEVER_ACTIVATED'; $cards.Count | Should -Be 1; return $cards[0] }
        $script:udcOpen271 = 'Trade-offs not checked for this account: {0}. Verify them before choosing a target.'
    }
    It 'names <Says> when <Failed> could not be read' -ForEach @(
        @{ Failed = 'Mailbox';  Says = 'mailbox size' }
        @{ Failed = 'Ca';       Says = 'Conditional Access policies' }
        @{ Failed = 'Mdo';      Says = 'Defender for Office 365 policies' }
        @{ Failed = 'Exchange'; Says = 'archive, Defender for Office 365 policies' }
    ) {
        (Get-Udc271 @{ Failed = $Failed }).Text | Should -BeLike "*. $($script:udcOpen271 -f $Says) *"
    }
    It 'names all four on one run, beside a trade-off that was measured' {
        (Get-Udc271 @{ Skus = 'SPE_E3', 'CPC_E_2C_8GB_128GB'; Failed = 'Mailbox', 'Exchange', 'Ca' }).Text |
            Should -BeLike "*Cloud PC Enterprise assigned*$($script:udcOpen271 -f 'mailbox size, archive, Conditional Access policies, Defender for Office 365 policies')*"
    }
    It 'names the archive for a mailbox the sweep did not return' {
        (Get-Udc271 @{ MailboxType = '' ; RecipientType = 'UserMailbox' }).Text | Should -BeLike "*$($script:udcOpen271 -f 'archive')*"
    }
    It 'takes the archive from the mailbox usage report when Exchange was not read' {
        $text = (Get-Udc271 @{ Failed = 'Exchange'; GraphArchive = 'True' }).Text
        $text | Should -BeLike '*archive is capped at 50 GB on E1/Business Basic*'
        $text | Should -BeLike "*$($script:udcOpen271 -f 'Defender for Office 365 policies')*"
    }
    It 'takes the archive from Exchange when that was read, whatever the usage report says (control)' {
        (Get-Udc271 @{ ArchiveStatus = 'None'; GraphArchive = 'True' }).Text | Should -Not -Match 'archive'
        (Get-Udc271 @{ ArchiveStatus = 'Active'; GraphArchive = 'False' }).Text | Should -BeLike '*archive is capped at 50 GB on E1/Business Basic*'
    }
    It 'counts Defender policies as a minimum on a partly read list, and as a number on a whole one' {
        $partly = (Get-Udc271 @{ Failed = 'Mdo'; MdoCoverage = 'SafeLinks:Standard' }).Text
        $partly | Should -BeLike '*Trade-offs vs. that class of target: at least 1 MDO policy requires MDO P1*'
        $partly | Should -Not -Match 'not checked'
        (Get-Udc271 @{ MdoCoverage = 'SafeLinks:Standard' }).Text | Should -BeLike '*Trade-offs vs. that class of target: 1 MDO policy requires MDO P1*'
    }
    It 'uses the correct verb for <Count> policies in both ordinary trade-offs' -ForEach @(
        @{Count=1; Policies='A'; Phrase='policy requires'}
        @{Count=2; Policies='A; B'; Phrase='policies require'}
    ) {
        $text = (Get-Udc271 @{CaPolicies=$Policies; MdoCoverage=$Policies}).Text
        $text | Should -BeLike "*$Count CA $Phrase Entra ID P1*"
        $text | Should -BeLike "*$Count MDO $Phrase MDO P1*"
    }
    It 'says nothing of a check that <Why> (control)' -ForEach @(
        @{ Why = 'was made';                                         With = @{} }
        @{ Why = 'does not apply to an on-premises mailbox';         With = @{ Failed = 'Mailbox'; MailboxType = ''; RecipientType = 'MailUser'; Mail = 0; Skus = 'SPE_E5' } }
        @{ Why = 'does not apply without a mailbox';                 With = @{ Failed = 'Mailbox'; MailboxType = ''; RecipientType = ''; Mail = 0; Skus = 'OFFICESUBSCRIPTION' } }
    ) {
        $seat = New-UdcSeat @With
        # Something must keep the account out of the idle routes when it has no mail.
        if ($With.Mail -eq 0) { $seat.Ctx.TeamsTotal = 40; $seat.Ctx.TeamsChatMsg = 40; $seat.Ctx.HasAnyActivity = $true }
        $cards = Get-UdcCard -Seat $seat -Tag 'NEVER_ACTIVATED'
        $cards.Count | Should -Be 1
        $cards[0].Text | Should -Not -Match 'not checked'
        $cards[0].Text | Should -Match 'Right-size candidates'
    }
    It 'asks no Defender question of an account without a mailbox when only the policy read failed (control)' {
        $seat = New-UdcSeat -Failed 'Mdo', 'Mailbox' -MailboxType '' -RecipientType '' -Mail 0 -Skus 'OFFICESUBSCRIPTION'
        $seat.Ctx.TeamsTotal = 40; $seat.Ctx.TeamsChatMsg = 40; $seat.Ctx.HasAnyActivity = $true
        $seat.Ctx.MailboxLocation | Should -BeExactly 'None'
        (Get-UdcCard -Seat $seat -Tag 'NEVER_ACTIVATED')[0].Text | Should -Not -Match 'not checked'
    }
}

Describe 'Card 245 says when desktop use could not be checked' {
    BeforeAll { $script:udcOpen245 = 'Desktop Office app use could not be checked this run, so it is not known whether this user needs the suite for the desktop apps.' }
    It 'hedges when the apps usage report is missing' {
        $cards = Get-UdcCard -Seat (New-UdcSeat -Failed 'AppUsage') -Tag 'SPO_PLAN_MISMATCH'
        $cards.Count | Should -Be 1
        $cards[0].Text | Should -BeLike "*right-sizing review. $script:udcOpen245"
        $cards[0].Confidence | Should -Be 'Review'
    }
    It 'fires without the sentence on a measured zero, with or without a row for this user (control)' {
        $noRow = New-UdcSeat; $noRow.Ctx.M365App = $null
        foreach ($seat in (New-UdcSeat), $noRow) {
            $cards = Get-UdcCard -Seat $seat -Tag 'SPO_PLAN_MISMATCH'
            $cards.Count | Should -Be 1
            $cards[0].Text | Should -Not -Match 'could not be checked' -Because 'no row in a report that loaded is a measured zero'
        }
    }
    It 'stays away from a desktop user (control)' {
        (Get-UdcCard -Seat (New-UdcSeat -AppColumns 'Windows', 'Word (Windows)') -Tag 'SPO_PLAN_MISMATCH').Count | Should -Be 0
    }
}

Describe 'Card 245 states the desktop activations it did read, without reading them as use' {
    BeforeAll { $script:udcOpen245b = 'Desktop Office app use could not be checked this run, so it is not known whether this user needs the suite for the desktop apps.' }
    It 'names <Count> beside the open question when only the usage report is missing' -ForEach @(
        @{ Count = '1 desktop activation';  With = @{ WindowsActivations = 1 } }
        @{ Count = '1 desktop activation';  With = @{ MacActivations = 1 } }
        @{ Count = '3 desktop activations'; With = @{ WindowsActivations = 2; MacActivations = 1; MobileActivations = 4 } }
    ) {
        $cards = Get-UdcCard -Seat (New-UdcSeat -Failed 'AppUsage' @With) -Tag 'SPO_PLAN_MISMATCH'
        $cards.Count | Should -Be 1 -Because 'an activation is not use, so it does not stand in for the usage report'
        $cards[0].Text | Should -BeLike "*right-sizing review. The activations report lists $Count for this account, which does not show recent use. $script:udcOpen245b"
        $cards[0].Confidence | Should -Be 'Review'
    }
    It 'says nothing about activations when <Case>' -ForEach @(
        @{ Case = 'the activations report is missing too'; With = @{ Failed = 'AppUsage', 'Activations'; WindowsActivations = 2 }; Open = $true }
        @{ Case = 'the report lists none';                 With = @{ Failed = 'AppUsage' }; Open = $true }
        @{ Case = 'the report lists phones only';          With = @{ Failed = 'AppUsage'; MobileActivations = 2 }; Open = $true }
        @{ Case = 'the usage report was read';             With = @{ WindowsActivations = 2 }; Open = $false }
    ) {
        $cards = Get-UdcCard -Seat (New-UdcSeat @With) -Tag 'SPO_PLAN_MISMATCH'
        $cards.Count | Should -Be 1
        $cards[0].Text | Should -Not -Match 'activation'
        $cards[0].Text.EndsWith($script:udcOpen245b) | Should -Be $Open
    }
}

Describe 'Card 245 names the license that supplies SharePoint Plan 2' {
    BeforeAll {
        $script:udcZero245 = ", but shows zero SharePoint activity (no files viewed, edited, or shared) in the last 90 days. If SharePoint collaboration is not part of this user's workflow, a license with fewer collaboration features may be more cost-effective -- this observation may support a broader right-sizing review."
    }
    It 'reads "Holds <Lead>" for <Case>' -ForEach @(
        @{ Case = 'the standalone license alone';                   Skus = @('SHAREPOINTENTERPRISE'); Off = @{}; Lead = 'SharePoint Online (Plan 2)' }
        @{ Case = 'the standalone license beside a mailbox plan';   Skus = @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE'); Off = @{}; Lead = 'SharePoint Online (Plan 2)' }
        @{ Case = 'the standalone license beside Office 365 E1';    Skus = @('STANDARDPACK', 'SHAREPOINTENTERPRISE'); Off = @{}; Lead = 'SharePoint Online (Plan 2)' }
        @{ Case = 'a suite whose own SharePoint plan is off, beside the standalone license'; Skus = @('SPE_E3', 'SHAREPOINTENTERPRISE'); Off = @{ SPE_E3 = @('SHAREPOINTENTERPRISE', 'SHAREPOINTSTANDARD') }; Lead = 'SharePoint Online (Plan 2)' }
        @{ Case = 'a suite whose own SharePoint plan is off, beside a live one';             Skus = @('ENTERPRISEPACK', 'SPE_E3'); Off = @{ ENTERPRISEPACK = @('SHAREPOINTENTERPRISE', 'SHAREPOINTSTANDARD') }; Lead = 'Microsoft 365 E3 which includes SharePoint Plan 2' }
        @{ Case = 'a suite (control)';                              Skus = @('SPE_E3'); Off = @{}; Lead = 'Microsoft 365 E3 which includes SharePoint Plan 2' }
        @{ Case = 'a suite beside the standalone license (control)'; Skus = @('SPE_E3', 'SHAREPOINTENTERPRISE'); Off = @{}; Lead = 'Microsoft 365 E3 which includes SharePoint Plan 2' }
        @{ Case = 'a suite with another plan off (control)';        Skus = @('SPE_E3', 'SHAREPOINTENTERPRISE'); Off = @{ SPE_E3 = @('YAMMER_ENTERPRISE') }; Lead = 'Microsoft 365 E3 which includes SharePoint Plan 2' }
    ) {
        $cards = Get-UdcCard -Seat (New-UdcSeat -Skus $Skus -SwitchedOff $Off) -Tag 'SPO_PLAN_MISMATCH'
        $cards.Count | Should -Be 1
        $cards[0].Text | Should -BeExactly "Holds $Lead$script:udcZero245"
        $cards[0].Confidence | Should -Be 'Review'
        $cards[0].Tier | Should -Be 2
    }
    It 'does not ask a standalone holder about "the suite" when the usage report is missing' {
        $cards = Get-UdcCard -Seat (New-UdcSeat -Skus 'SHAREPOINTENTERPRISE' -Failed 'AppUsage' -WindowsActivations 2) -Tag 'SPO_PLAN_MISMATCH'
        $cards.Count | Should -Be 1
        $cards[0].Text | Should -BeExactly "Holds SharePoint Online (Plan 2)$script:udcZero245"
    }
    # Desktop Office use and phone calls are reasons to keep a suite. Neither is a use of a separate SharePoint license.
    It 'keeps the card for <Case> with <Use>: <Cards>' -ForEach @(
        foreach ($use in 'desktop Office use', 'phone calls') {
            @{ Use = $use; Cards = 1; Case = 'the standalone license beside Microsoft 365 Apps'; Skus = @('OFFICESUBSCRIPTION', 'SHAREPOINTENTERPRISE'); Off = @{} }
            @{ Use = $use; Cards = 1; Case = 'the standalone license beside a suite whose own SharePoint plan is off'; Skus = @('SPE_E3', 'SHAREPOINTENTERPRISE'); Off = @{ SPE_E3 = @('SHAREPOINTENTERPRISE', 'SHAREPOINTSTANDARD') } }
            @{ Use = $use; Cards = 0; Case = 'a suite (control)'; Skus = @('SPE_E3'); Off = @{} }
            @{ Use = $use; Cards = 0; Case = 'a suite beside the standalone license (control)'; Skus = @('SPE_E3', 'SHAREPOINTENTERPRISE'); Off = @{} }
        }
    ) {
        $desktop = $Use -eq 'desktop Office use'
        $seat = New-UdcSeat -Skus $Skus -SwitchedOff $Off -AppColumns $(if ($desktop) { 'Windows', 'Word (Windows)' } else { @() })
        if (-not $desktop) { $seat.Tenant.PstnCallProfile = @{ $seat.Ctx.UPN = @{ Total = 4; Conference = 0 } } }
        $seat.Ctx.UsesDesktop | Should -Be $desktop
        (Test-HasPstnEvidence -Ctx $seat.Ctx -Tenant $seat.Tenant).HasUsage | Should -Be (-not $desktop)
        $found = Get-UdcCard -Seat $seat -Tag 'SPO_PLAN_MISMATCH'
        $found.Count | Should -Be $Cards
        if ($Cards) { $found[0].Text | Should -BeExactly "Holds SharePoint Online (Plan 2)$script:udcZero245" }
    }
}

Describe 'Card 225 claims web-only use only from both reports' {
    It 'writes no web-only card when <Failed> could not be read' -ForEach @(
        @{ Failed = 'AppUsage';    With = @{ TeamsColumns = 'Used Web' } }
        @{ Failed = 'TeamsDevice'; With = @{ AppColumns = 'Web', 'Word (Web)' } }
    ) {
        $seat = New-UdcSeat -Skus 'STANDARDPACK', 'EMS' -Devices 1 -Failed $Failed @With
        ($seat.Ctx.UsesWeb -or $seat.Ctx.TeamsUsesWeb) | Should -BeTrue -Because 'the report that loaded shows web use'
        (Get-UdcCard -Seat $seat -Tag 'INTUNE_SHELFWARE').Count | Should -Be 0
    }
    It 'writes it when both were read (control)' {
        $cards = Get-UdcCard -Seat (New-UdcSeat -Skus 'STANDARDPACK', 'EMS' -Devices 1 -AppColumns 'Web', 'Word (Web)') -Tag 'INTUNE_SHELFWARE'
        $cards.Count | Should -Be 1
        $cards[0].Text | Should -Match '100% web-only M365 app access'
    }
    It 'keeps the zero-device card without either report (control)' {
        $cards = Get-UdcCard -Seat (New-UdcSeat -Skus 'STANDARDPACK', 'EMS' -Failed 'AppUsage', 'TeamsDevice') -Tag 'INTUNE_SHELFWARE'
        $cards.Count | Should -Be 1
        $cards[0].Text | Should -Match 'has 0 enrolled devices'
    }
}

Describe 'Card 028 says when the device inventory was not read' {
    It 'names the gap and asks for a check' {
        $cards = Get-UdcCard -Seat (New-UdcSeat -Skus 'INTUNE_A_D' -Failed 'Devices') -Tag 'DEVICE_ACCOUNT'
        $cards.Count | Should -Be 1
        $cards[0].Text | Should -BeExactly 'Device-managed account -- Intune device enrollment could not be checked this run. Verify that a device is enrolled and in service before any change.'
    }
    It 'states the measured facts with <Devices> devices (control)' -ForEach @(
        @{ Devices = 0; Says = 'Device-managed account -- no Intune device enrolled. Review whether a device was ever provisioned.' }
        @{ Devices = 1; Says = 'Device-managed account -- 1 device, most recent sync *' }
    ) {
        $text = (Get-UdcCard -Seat (New-UdcSeat -Skus 'INTUNE_A_D' -Devices $Devices) -Tag 'DEVICE_ACCOUNT')[0].Text
        $text | Should -BeLike $Says
        $text | Should -Not -Match 'could not be checked|Verify that a device'
    }
}

Describe 'Card 100 claims no sign-in for Copilot Studio only where none was found' {
    BeforeAll {
        function script:Get-UdcStudio { param([hashtable]$With) $cards = Get-UdcCard -Seat (New-UdcSeat -Skus 'SPE_E3', 'COPILOT_STUDIO' @With) -Tag 'COPILOT_STUDIO'; $cards.Count | Should -Be 1; return $cards[0] }
    }
    It 'says that sign-in data was not available' {
        $card = Get-UdcStudio @{ Failed = 'SignIn' }
        $card.Text | Should -BeLike 'Copilot Studio license assigned. Sign-in data was not available this run, so whether the license is used could not be checked.*'
        $card.Text | Should -Not -Match 'no sign-in activity detected'
        $card.Confidence | Should -Be 'Review'
    }
    It 'names what was recorded beside no interactive sign-in: <Says>' -ForEach @(
        @{ Says = 'a non-interactive sign-in on *'; With = @{ SignIn = $null; Mail = 0 } }
        @{ Says = 'a non-interactive sign-in on *'; With = @{ SignIn = $null; NonInteractive = '200'; Mail = 0 } }
        @{ Says = 'workload activity';              With = @{ SignIn = $null; NonInteractive = $null } }
        @{ Says = 'a non-interactive sign-in on * and workload activity'; With = @{ SignIn = $null } }
    ) {
        $card = Get-UdcStudio $With
        $card.Text | Should -BeLike "Copilot Studio license assigned. No interactive sign-in is on record, but the audit recorded $Says. Review whether the license is actively used."
        $card.Confidence | Should -Be 'Review'
    }
    It 'keeps the claim on a measured absence (control)' {
        $card = Get-UdcStudio @{ SignIn = $null; NonInteractive = $null; Mail = 0 }
        $card.Text | Should -BeExactly 'Copilot Studio license assigned but no sign-in activity detected. Review whether the license is actively used, or consider reallocating.'
        $card.Confidence | Should -Be 'Medium'
    }
    It 'keeps the card of a signed-in holder (control)' {
        (Get-UdcStudio @{}).Text | Should -BeExactly 'Copilot Studio license assigned. Studio is an admin/developer tool for building chatbots; productivity metrics do not apply. Monitor via Teams admin center.'
    }
}

Describe 'Card 155 says when the mailbox type was not read' {
    BeforeAll {
        $script:udcType155 = ' The mailbox type was not established, so this may already be a shared, room or equipment mailbox. {0}, so verify the type first.'
        $script:udcSmall155 = 'Up to 50 GB those need no license, and the 30-day deletion and the conversion above would then not apply'
    }
    It 'adds the sentences with <Name>' -ForEach @(
        @{ Name = 'mail alone';                              With = @{ Failed = 'Exchange' } }
        @{ Name = 'mail and OneDrive data';                  With = @{ Failed = 'Exchange'; OneDriveBytes = 5GB } }
        @{ Name = 'a mailbox the sweep did not return';      With = @{ MailboxType = '' } }
    ) {
        $cards = Get-UdcCard -Seat (New-UdcSeat -Skus @() -MailboxBytes 2GB @With) -Tag 'UNLICENSED_DATA'
        $cards.Count | Should -Be 1
        $cards[0].Text.EndsWith($script:udcType155 -f $script:udcSmall155) | Should -BeTrue
        $cards[0].Confidence | Should -Be 'Review'
        $cards[0].Tier | Should -Be 1
    }
    It 'promises no exemption above 50 GB: <Size> MB' -ForEach @(
        @{ Size = 51200; Says = 'Up to 50 GB those need no license, and the 30-day deletion and the conversion above would then not apply' }
        @{ Size = 51201; Says = 'Above 50 GB those need a license too' }
    ) {
        $text = (Get-UdcCard -Seat (New-UdcSeat -Skus @() -MailboxBytes ($Size * 1MB) -Failed 'Exchange') -Tag 'UNLICENSED_DATA')[0].Text
        $text.EndsWith($script:udcType155 -f $Says) | Should -BeTrue
        ($text -match 'not viable at this size') | Should -Be ($Size -gt 51200)
    }
    It 'says nothing of the type with <Name> (control)' -ForEach @(
        @{ Name = 'a read user mailbox';    With = @{ MailboxBytes = 2GB };                                              Confidence = 'High' }
        @{ Name = 'OneDrive data alone';    With = @{ MailboxBytes = 0; OneDriveBytes = 5GB; Failed = 'Exchange' }; Confidence = 'High' }
    ) {
        $cards = Get-UdcCard -Seat (New-UdcSeat -Skus @() @With) -Tag 'UNLICENSED_DATA'
        $cards.Count | Should -Be 1
        $cards[0].Text | Should -Not -Match 'mailbox type'
        $cards[0].Confidence | Should -Be $Confidence
    }
}
