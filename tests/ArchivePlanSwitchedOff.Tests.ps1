# ArchivePlanSwitchedOff.Tests.ps1 -- Exchange Online Archiving switched off on a held license
# (2026-10-01).
#
# EXCHANGE_S_ARCHIVE_ADDON -- the archive plan inside Business Premium, its no-Teams editions and
# the Exchange Online Archiving add-on -- had no catalogue alias, so switching it off changed
# nothing anywhere. SkuInventory now maps it explicitly, and the archive token enters a user's
# disabled-plans set only while no held license still provides it live (every other switched-off
# plan's token enters as it always did -- the set cannot say which licence has it off). The cards that
# read the archive then say what is true: a held archive that is switched off is owned, so the
# advice is to switch it back on -- never to buy or upgrade to it -- and it is still the license
# a hold or a downgrade target relies on.
#
# Every seat's disabled-plans set is built by SkuInventory's OWN helpers from Microsoft plan
# names (Get-LoaPlanNameToStringIdMap, Get-LoaUserDisabledPlanSet), and its EffectiveSkuSet is
# filtered against that set the way UserContext.psm1 builds it -- never seeded with the scenario
# token -- so these cases fail when the explicit entry or the provided-elsewhere rule is lost.
# The scenarios run as the audit runs them: the full set through Invoke-Scenarios. Seat values
# follow tools/SeatSweep.Grid.psd1's Base and traits. Every fixture is synthetic (contoso.com).
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:soSku = Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -DisableNameChecking -PassThru
    $script:soSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:soScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:soUpn = 'archive-off@contoso.com'
    # Microsoft's plan names on the licenses these seats hold (Learn, "Product names and service
    # plan identifiers for licensing", read 2026-10-01) -- the plans that matter here only.
    $script:soCarried = @{
        'SPB'                   = @('EXCHANGE_S_STANDARD', 'EXCHANGE_S_ARCHIVE_ADDON')
        'EXCHANGEARCHIVE_ADDON' = @('EXCHANGE_S_ARCHIVE_ADDON')
        'EXCHANGEARCHIVE'       = @('EXCHANGE_S_ARCHIVE')
        'EXCHANGESTANDARD'      = @('EXCHANGE_S_STANDARD')
        'EXCHANGEENTERPRISE'    = @('EXCHANGE_S_ENTERPRISE')
        'EXCHANGEDESKLESS'      = @('EXCHANGE_S_DESKLESS')
        'ENTERPRISEPACK'        = @('EXCHANGE_S_ENTERPRISE')
        'STANDARDPACK'          = @('EXCHANGE_S_STANDARD')
        'SPE_F1'                = @('EXCHANGE_S_DESKLESS')
        'SPE_F5_COMP'           = @('EXCHANGE_S_ARCHIVE_ADDON')
    }

    # The audit's per-user set for a seat: one assignment per held license, the named plans
    # switched off on it, resolved by the inventory's own two helpers -- and, since 2026-10-02, the
    # same plans per held licence (070 reads that map). -SkuData is the catalogue the seat runs on,
    # so a counterfactual catalogue resolves its switched-off plans against its own rows.
    function script:Get-SoDisabledSet {
        param([string[]]$Skus, [hashtable]$Off, [switch]$PerLicense, [hashtable]$SkuData = $script:soSkuData)
        $plans = @{}; $parts = @{}; $names = [System.Collections.Generic.List[string]]::new()
        foreach ($s in $Skus) {
            $plans[$s] = @(foreach ($n in @($script:soCarried[$s])) { if ($n) { [PSCustomObject]@{ ServicePlanId = $n; ServicePlanName = $n } } })
            $parts[$s] = $s
            foreach ($n in @($script:soCarried[$s])) { if ($n) { $names.Add($n) } }
        }
        $map = & $script:soSku { param($N, $S) Get-LoaPlanNameToStringIdMap -ServicePlanNames $N -SuiteIncludes $S } $names.ToArray() $SkuData.SuiteIncludes
        $assigned = @(foreach ($s in $Skus) { @{ skuId = $s; disabledPlans = @(if ($Off.ContainsKey($s)) { $Off[$s] }) } })
        if ($PerLicense) {
            return (& $script:soSku { param($A, $P, $M, $I, $S) Get-LoaUserLicenseOffTokenMap -AssignedLicenses $A -SkuIdToServicePlans $P -PlanNameToStringId $M -SkuIdToPartNumber $I -SuiteIncludes $S } $assigned $plans $map $parts $SkuData.SuiteIncludes)
        }
        $set = & $script:soSku { param($A, $P, $M, $I, $S) Get-LoaUserDisabledPlanSet -AssignedLicenses $A -SkuIdToServicePlans $P -PlanNameToStringId $M -SkuIdToPartNumber $I -SuiteIncludes $S } $assigned $plans $map $parts $SkuData.SuiteIncludes
        return , $set
    }

    function script:Invoke-SoSeat {
        param([string[]]$Skus, [hashtable]$Off = @{}, [hashtable]$Traits = @{}, [object[]]$Scenarios = $script:soScenarios, [hashtable]$SkuData = $script:soSkuData)
        $set = Get-SoDisabledSet -Skus $Skus -Off $Off -SkuData $SkuData
        $byLicense = Get-SoDisabledSet -Skus $Skus -Off $Off -PerLicense -SkuData $SkuData
        $ctx = [UserContext]::new()
        $ctx.HoldEvidenceState = 'Affirmative'; $ctx.HoldEvidenceKinds = [string[]]@('LitigationHold')   # a set hold flag means a measured litigation hold
        $base = @{
            UPN = $script:soUpn; IsLicensed = $true; IsAccountEnabled = $true; SignInDataLoaded = $true
            LastSignIn = '2025-03-01'; DaysSinceSignIn = 10; CaPolicies = ''; RiskPolicies = ''; MdoPolicyCoverage = ''
            MailboxType = 'UserMailbox'; MailboxLocation = 'Cloud'; MailboxSizeMB = 1500
            HasExchangeEntitlement = $true; HasTeamsEntitlement = $true; ForwardingTarget = ''
        }
        foreach ($k in $base.Keys) { $ctx.$k = $base[$k] }
        foreach ($k in $Traits.Keys) { $ctx.$k = $Traits[$k] }
        $ctx.SkuList = [string[]]$Skus
        $monthly = [decimal]0
        foreach ($s in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $s) }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        # UserContext.psm1's build (Get-LoaEffectiveSkuSet): per licence, as the audit hands it the
        # user's entry only when a plan is off.
        $offEntry = $null
        if ($byLicense.Count -gt 0) { $offEntry = $byLicense }
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $SkuData.SuiteIncludes -DisabledPlans $set -LicenseOffTokens $offEntry
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $map = @{}
        if ($set.Count -gt 0) { $map[$script:soUpn] = $set }
        $tenant = @{
            SkuData = $SkuData; TenantFamily = 'Business'
            AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
            UserDisabledPlansMap = $map; ExoConnected = $true; CaDataLoaded = $true; ManagedDevicesLoaded = $true
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }; E1ToBasicEligible = $true; E3ToBpEligible = $true; AppsEntToBizEligible = $true
            BusinessFamilyConsumed = 0; Lookups = @{ Activations = @{} }; UserLicenseOffTokensMap = @{}
        }
        if ($byLicense.Count -gt 0) { $tenant.UserLicenseOffTokensMap[$script:soUpn] = $byLicense }
        $recs = @(Invoke-Scenarios -Scenarios $Scenarios -Context $ctx -TenantContext $tenant)
        return @{ Recs = $recs; Set = $set }
    }
    function script:Get-SoRec { param($Seat, [string]$Tag) return @($Seat.Recs | Where-Object { $_.Tag -eq $Tag }) }

    # Trait values, as tools/SeatSweep.Grid.psd1 spells them.
    $script:soDisabledHold = @{ IsAccountEnabled = $false; IsLitigationHold = $true }
    $script:soDisabledSharedArchive = @{ IsAccountEnabled = $false; IsSharedMailbox = $true; MailboxType = 'SharedMailbox'; LastSignIn = ''; DaysSinceSignIn = ''
                                          EmailReceive = 300; EmailTotal = 300; HasAnyActivity = $true; HasArchiveMailbox = $true; ArchiveStatus = 'Active' }
    $script:soRoomHold = @{ IsRoomOrEquipment = $true; MailboxType = 'RoomMailbox'; LastSignIn = ''; DaysSinceSignIn = ''; IsLitigationHold = $true }
    $script:soExchangeWeb = @{ Mailbox = @{ 'User Principal Name' = 'archive-off@contoso.com' }; Email = @{ 'User Principal Name' = 'archive-off@contoso.com' }; EmailIntensity = 'Low'
                                HasTeamsEntitlement = $false; UsesWeb = $true; M365App = $true; EmailSend = 20; EmailReceive = 80; EmailTotal = 100; HasAnyActivity = $true }
    $script:soEmailRowsOnly = @{ Mailbox = @{ 'User Principal Name' = 'archive-off@contoso.com' }; Email = @{ 'User Principal Name' = 'archive-off@contoso.com' }; EmailIntensity = 'Low'
                                  HasTeamsEntitlement = $false; EmailSend = 50; EmailReceive = 100; EmailTotal = 150; HasAnyActivity = $true }
    $script:soActive = @{ TeamsTotal = 80; TeamsChatMsg = 40; EmailSend = 100; EmailReceive = 400; EmailRead = 200; EmailTotal = 500; ODTotal = 50; SPTotal = 50
                          HasAnyActivity = $true; UsesDesktop = $true; UsesWeb = $true; TeamsUsesDesktop = $true }
    function script:Join-SoTraits { $h = @{}; foreach ($t in $args) { foreach ($k in $t.Keys) { $h[$k] = $t[$k] } }; return $h }
}

Describe 'Archive switched off -- 010 inactive-mailbox card names the held license and the switch, never an upgrade' {
    BeforeAll {
        $script:so010BpOff = Get-SoRec (Invoke-SoSeat -Skus @('SPB') -Off @{ SPB = @('EXCHANGE_S_ARCHIVE_ADDON') } -Traits $script:soDisabledHold) 'INACTIVE_HOLD'
        $script:so010BpOn = Get-SoRec (Invoke-SoSeat -Skus @('SPB') -Traits $script:soDisabledHold) 'INACTIVE_HOLD'
        $script:so010AddonOff = Get-SoRec (Invoke-SoSeat -Skus @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -Off @{ EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') } -Traits $script:soDisabledHold) 'INACTIVE_HOLD'
        $script:so010AddonOffBesideBp = Get-SoRec (Invoke-SoSeat -Skus @('SPB', 'EXCHANGEARCHIVE_ADDON') -Off @{ EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') } -Traits $script:soDisabledHold) 'INACTIVE_HOLD'
        $script:so010KioskAddonOff = Get-SoRec (Invoke-SoSeat -Skus @('EXCHANGEDESKLESS', 'EXCHANGEARCHIVE_ADDON') -Off @{ EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') } -Traits $script:soDisabledHold) 'INACTIVE_HOLD'
    }
    It 'CONTROL: Business Premium with its archive on qualifies at High' {
        $script:so010BpOn.Count | Should -Be 1
        $script:so010BpOn[0].Confidence | Should -Be 'High'
        $script:so010BpOn[0].Text | Should -Match 'Business Premium includes Exchange Online Archiving, which supports Litigation Hold and Inactive Mailbox conversion\.'
    }
    It 'Business Premium with its archive switched off: Review, named, switch back on -- no upgrade or pool advice' {
        $script:so010BpOff.Count | Should -Be 1
        $script:so010BpOff[0].Confidence | Should -Be 'Review'
        $script:so010BpOff[0].Savings | Should -Be $script:so010BpOn[0].Savings -Because 'the figure is the same; only its certainty moves'
        $t = $script:so010BpOff[0].Text
        $t | Should -Match 'The held Microsoft 365 Business Premium has its archive plan switched off for this account, so Inactive Mailbox conversion is not available as the license is assigned\.'
        $t | Should -Match 'Option 1: switching that plan back on restores eligibility, after which converting the mailbox to an Inactive Mailbox may be considered\.'
        $t | Should -Not -Match 'upgrading to a qualifying entitlement'
        $t | Should -Not -Match 'pool of qualifying licenses'
        $t | Should -Not -Match 'No held subscription that includes'
    }
    It 'Plan 1 with the archiving add-on switched off: the add-on is named the same way' {
        $script:so010AddonOff.Count | Should -Be 1
        $script:so010AddonOff[0].Confidence | Should -Be 'Review'
        $script:so010AddonOff[0].Text | Should -Match 'The held Exchange Online Archiving for Exchange Online has its archive plan switched off for this account, so Inactive Mailbox conversion is not available'
        $script:so010AddonOff[0].Text | Should -Not -Match 'upgrading to a qualifying entitlement'
    }
    It 'Kiosk with the add-on switched off keeps the general advice -- switching the add-on on would not qualify without Plan 1' {
        $script:so010KioskAddonOff.Count | Should -Be 1
        $script:so010KioskAddonOff[0].Confidence | Should -Be 'Review'
        $script:so010KioskAddonOff[0].Text | Should -Match 'No held subscription that includes Litigation Hold or Exchange Online Archiving was identified'
        $script:so010KioskAddonOff[0].Text | Should -Not -Match 'switched off'
    }
    It 'the add-on switched off beside a live Business Premium still qualifies -- Business Premium provides the archive' {
        $script:so010AddonOffBesideBp.Count | Should -Be 1
        $script:so010AddonOffBesideBp[0].Confidence | Should -Be 'High'
        $script:so010AddonOffBesideBp[0].Text | Should -Not -Match 'switched off'
    }
}

Describe 'Archive switched off -- 010 shared-mailbox archive line names the switched-off license' {
    BeforeAll {
        $script:so010ArcOff = Get-SoRec (Invoke-SoSeat -Skus @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -Off @{ EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') } -Traits $script:soDisabledSharedArchive) 'DISABLED_SHARED_MAILBOX'
        $script:so010ArcOn = Get-SoRec (Invoke-SoSeat -Skus @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -Traits $script:soDisabledSharedArchive) 'DISABLED_SHARED_MAILBOX'
    }
    It 'CONTROL: with the add-on on, both licenses license the archive and nothing is switched off' {
        $script:so010ArcOn.Count | Should -Be 1
        $script:so010ArcOn[0].Text | Should -Match 'The Exchange Online \(Plan 1\) and Exchange Online Archiving for Exchange Online it holds license that archive\.'
        $script:so010ArcOn[0].Text | Should -Not -Match 'switched off'
    }
    It 'with the add-on switched off, Plan 1 alone licenses the archive and the add-on is named as switched off' {
        $script:so010ArcOff.Count | Should -Be 1
        $script:so010ArcOff[0].Text | Should -Match 'The Exchange Online \(Plan 1\) it holds licenses that archive\. Keeping that license keeps the archive\. The held Exchange Online Archiving for Exchange Online has its archive plan switched off for this account\.'
        $script:so010ArcOff[0].Savings | Should -Be 0
    }
}

Describe 'Archive switched off -- 160 keeps the held license a room''s hold relies on' {
    BeforeAll {
        $script:so160Off = Get-SoRec (Invoke-SoSeat -Skus @('SPB') -Off @{ SPB = @('EXCHANGE_S_ARCHIVE_ADDON') } -Traits $script:soRoomHold) 'ROOM_EQUIPMENT'
        $script:so160On = Get-SoRec (Invoke-SoSeat -Skus @('SPB') -Traits $script:soRoomHold) 'ROOM_EQUIPMENT'
        $script:so160AddonOff = Get-SoRec (Invoke-SoSeat -Skus @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -Off @{ EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') } -Traits $script:soRoomHold) 'ROOM_EQUIPMENT'
        $script:so160AddonOn = Get-SoRec (Invoke-SoSeat -Skus @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -Traits $script:soRoomHold) 'ROOM_EQUIPMENT'
    }
    It 'CONTROL: with the archive on, Business Premium is kept for the hold' {
        $script:so160On.Count | Should -Be 1
        $script:so160On[0].Text | Should -Match 'The held Microsoft 365 Business Premium is not counted as a removal candidate here\. The litigation hold on this mailbox requires a qualifying Exchange Online license, and nothing else on this account supplies one\.'
        $script:so160On[0].Text | Should -Not -Match 'switched off'
    }
    It 'with the archive switched off, Business Premium is still kept, and the card says switching it back on licenses the hold' {
        $script:so160Off.Count | Should -Be 1
        $t = $script:so160Off[0].Text
        $t | Should -Match 'The held Microsoft 365 Business Premium is not counted as a removal candidate here\.'
        $t | Should -Match 'The held Microsoft 365 Business Premium has its archive plan switched off for this account, and switching it back on is what licenses the litigation hold\.'
        $script:so160Off[0].Savings | Should -Be $script:so160On[0].Savings
    }
    It 'the archiving add-on switched off is kept back exactly where it is kept switched on -- beside its Plan 1 -- and the card adds only the switch' {
        # 2026-10-03 (owner ruling): the add-on supplies the hold beside a live Plan 1 or Kiosk
        # plan, so 160 keeps the pair. PR #323's rule -- a switched-off licence is kept back only
        # where the same check, plans back on, says it supplies the right -- now keeps it too.
        $script:so160AddonOn.Count | Should -Be 1
        $script:so160AddonOff.Count | Should -Be 1
        $on = $script:so160AddonOn[0].Text
        $on | Should -Match 'The held Exchange Online \(Plan 1\); Exchange Online Archiving for Exchange Online is not counted as a removal candidate here\.'
        $on | Should -Match 'Exchange Online Archiving for Exchange Online licenses the litigation hold only together with an Exchange Online plan, which the held Exchange Online \(Plan 1\) carries\.'
        $on | Should -Not -Match 'switched off'
        $clause = ' The held Exchange Online Archiving for Exchange Online has its archive plan switched off for this account, and switching it back on is what licenses the litigation hold.'
        $off = $script:so160AddonOff[0].Text
        $off.Contains($clause) | Should -BeTrue
        $off.Replace($clause, '') | Should -BeExactly $on -Because 'switched off, the card is the switched-on card plus the switch'
        $script:so160AddonOff[0].Savings | Should -Be $script:so160AddonOn[0].Savings
        $script:so160AddonOn[0].Savings | Should -Be 0
    }
    It 'Office 365 E3 with its Exchange Online (Plan 2) plan switched off is kept and named by that plan, never told to switch on an archive plan it does not have (2026-10-04, after #335)' {
        # E3 carries the archive only through its Exchange Online (Plan 2) plan, so with that plan
        # off the per-licence map (#335) lists the archive as off on E3 too -- and 160 said "archive
        # plan" there. It names the Plan 2, as 010 does.
        $byLicence = Get-SoDisabledSet -Skus @('ENTERPRISEPACK') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') } -PerLicense
        @($byLicence['ENTERPRISEPACK']) | Should -Contain 'EXCHANGE_ARCHIVE' -Because 'non-vacuity: the per-licence map reads the archive as off on E3 with its Exchange plan off'
        $on = Get-SoRec (Invoke-SoSeat -Skus @('ENTERPRISEPACK') -Traits $script:soRoomHold) 'ROOM_EQUIPMENT'
        $off = Get-SoRec (Invoke-SoSeat -Skus @('ENTERPRISEPACK') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') } -Traits $script:soRoomHold) 'ROOM_EQUIPMENT'
        $on.Count | Should -Be 1
        $off.Count | Should -Be 1
        $on[0].Text | Should -Match 'The held Office 365 E3 is not counted as a removal candidate here\.'
        $on[0].Text | Should -Not -Match 'switched off'
        $clause = ' The held Office 365 E3 has its Exchange Online (Plan 2) plan switched off for this account, and switching it back on is what licenses the litigation hold.'
        $off[0].Text.Contains($clause) | Should -BeTrue
        $off[0].Text | Should -Not -Match 'archive plan'
        $off[0].Text.Replace($clause, '') | Should -BeExactly $on[0].Text -Because 'switched off, the card is the switched-on card plus the switch'
        $off[0].Savings | Should -Be $on[0].Savings
    }
    It 'the same E3 on a room with an auto-expanding archive and sign-in blocked names its Exchange Online (Plan 2) plan too' {
        $ax = @{ IsRoomOrEquipment = $true; MailboxType = 'RoomMailbox'; LastSignIn = ''; DaysSinceSignIn = ''; IsAccountEnabled = $false; HasArchiveMailbox = $true; ArchiveStatus = 'Active'; AutoExpandingArchive = $true }
        $off = Get-SoRec (Invoke-SoSeat -Skus @('ENTERPRISEPACK') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') } -Traits $ax) 'ROOM_EQUIPMENT'
        $off.Count | Should -Be 1
        $off[0].Savings | Should -Be 0
        $off[0].Text | Should -Match 'The held Office 365 E3 has its Exchange Online \(Plan 2\) plan switched off for this account, and switching it back on is what licenses the auto-expanding archive\.'
        $off[0].Text | Should -Not -Match 'archive plan'
    }
    It '160 ON ITS OWN: Business Premium with its archive off and E3 with its Plan 2 off are each named by their own plan, the second "as well"' {
        $only160 = @($script:soScenarios | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' })
        $r = Get-SoRec (Invoke-SoSeat -Skus @('SPB', 'ENTERPRISEPACK') -Traits $script:soRoomHold -Scenarios $only160 `
            -Off @{ SPB = @('EXCHANGE_S_ARCHIVE_ADDON'); ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') }) 'ROOM_EQUIPMENT'
        $r.Count | Should -Be 1
        $t = $r[0].Text
        $t | Should -Match 'The held Microsoft 365 Business Premium; Office 365 E3 is not counted as a removal candidate here\.'
        $t | Should -Match 'The held Microsoft 365 Business Premium has its archive plan switched off for this account, and switching it back on is what licenses the litigation hold\. The held Office 365 E3 has its Exchange Online \(Plan 2\) plan switched off for this account, and it must be switched back on as well\.'
        $t | Should -Not -Match 'Office 365 E3 has its archive plan'
    }
}

Describe 'Archive add-on beside its base -- 160 keeps the pair a room''s hold or auto-expanding archive relies on (2026-10-03)' {
    # 160 decides which held licence a room's litigation hold or auto-expanding archive depends
    # on with a per-licence supply check. The Exchange Online Archiving add-on has no catalogue
    # row, so the check never counted it: a room on Exchange Online (Plan 1) or Kiosk plus the
    # add-on read as holding nothing that licenses the archive, and the add-on and its Plan 1
    # were booked for removal while they licensed it. The frontline compliance add-ons read the
    # other way: their rows carry the archive token (PR #329), so they counted on their own.
    # Owner rulings 2026-10-03: an archive add-on supplies the hold right only beside an
    # Exchange Online Plan 1 or Kiosk plan (Microsoft Learn: "Exchange Online Plan 2 ... or
    # Exchange Online Plan 1 with an Exchange Online Archiving add-on"; the add-on is sold for
    # Plan 1, Kiosk, Business Basic/Standard, E1 and F3); a base that is itself a removal
    # candidate is kept with it; and a base whose Exchange plan is switched off is kept the way
    # PR #323 keeps a switched-off archive, the card saying to switch it back on.
    BeforeAll {
        $script:aoRoom = @{ IsRoomOrEquipment = $true; MailboxType = 'RoomMailbox'; LastSignIn = ''; DaysSinceSignIn = '' }
        # Sign-in blocked: state 1, the closed-negative branch that BOOKS when nothing blocks it.
        $script:aoBlocked = Join-SoTraits $script:aoRoom @{ IsAccountEnabled = $false }
        $script:aoAutoExpBlocked = Join-SoTraits $script:aoBlocked @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; AutoExpandingArchive = $true }
        $script:aoAutoExpOpen = Join-SoTraits $script:aoRoom @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; AutoExpandingArchive = $true }
        $script:aoPrice = { param([string[]]$Skus) $m = [decimal]0; foreach ($s in $Skus) { $m += [decimal](Get-SkuMonthlyPrice $s) }; [math]::Round($m * 12, 2) }
        $script:aoAddonOff = @{ EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') }
        $script:aoSeat = { param([string[]]$Skus, [hashtable]$Traits, [hashtable]$Off = @{}) Invoke-SoSeat -Skus $Skus -Off $Off -Traits $Traits }

        $script:aoP1Ax      = & $script:aoSeat @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') $script:aoAutoExpBlocked
        $script:aoP1AxOff   = & $script:aoSeat @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') $script:aoAutoExpBlocked $script:aoAddonOff
        $script:aoP1Plain   = & $script:aoSeat @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') $script:aoBlocked
        $script:aoKioskAx   = & $script:aoSeat @('EXCHANGEDESKLESS', 'EXCHANGEARCHIVE_ADDON') $script:aoAutoExpBlocked
        $script:aoKioskPlain = & $script:aoSeat @('EXCHANGEDESKLESS', 'EXCHANGEARCHIVE_ADDON') $script:aoBlocked
        $script:aoE1Ax      = & $script:aoSeat @('STANDARDPACK', 'EXCHANGEARCHIVE_ADDON') $script:aoAutoExpBlocked
        $script:aoE1Plain   = & $script:aoSeat @('STANDARDPACK', 'EXCHANGEARCHIVE_ADDON') $script:aoBlocked
        $script:aoMrHold    = & $script:aoSeat @('MEETING_ROOM', 'EXCHANGEARCHIVE_ADDON') $script:soRoomHold
        $script:aoMrAx      = & $script:aoSeat @('MEETING_ROOM', 'EXCHANGEARCHIVE_ADDON') $script:aoAutoExpOpen
        $script:aoMrP1Hold  = & $script:aoSeat @('MEETING_ROOM', 'EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') $script:soRoomHold
        $script:aoAloneAx   = & $script:aoSeat @('EXCHANGEARCHIVE_ADDON') $script:aoAutoExpBlocked
        $script:aoSpbAx     = & $script:aoSeat @('SPB', 'EXCHANGEARCHIVE_ADDON') $script:aoAutoExpBlocked
        $script:aoSeatTotal = { param($Seat) $t = [decimal]0; foreach ($r in @($Seat.Recs)) { if ($r.Tier -in 1, 2) { $t += [decimal]$r.Savings } }; $t }
    }

    It 'NON-VACUITY: the CONTROLS book -- without an archive or a hold the pair is a removal candidate, so the archive is what stops it' {
        $p1 = Get-SoRec $script:aoP1Plain 'ROOM_EQUIPMENT'
        $p1.Count | Should -Be 1
        $p1[0].Savings | Should -Be (& $script:aoPrice @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON'))
        $p1[0].Savings | Should -BeGreaterThan 0
        (Get-SoRec $script:aoKioskPlain 'ROOM_EQUIPMENT')[0].Savings | Should -Be (& $script:aoPrice @('EXCHANGEDESKLESS', 'EXCHANGEARCHIVE_ADDON'))
        (Get-SoRec $script:aoE1Plain 'ROOM_EQUIPMENT')[0].Savings | Should -Be (& $script:aoPrice @('STANDARDPACK', 'EXCHANGEARCHIVE_ADDON'))
    }

    It 'Plan 1 + add-on with an auto-expanding archive: both kept, nothing booked on the seat, and the card says which plan the add-on sits on' {
        $r = Get-SoRec $script:aoP1Ax 'ROOM_EQUIPMENT'
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be 0
        $r[0].Confidence | Should -Be 'Review'
        @($r[0].Metadata.FlaggedSkus | Where-Object { $_ }).Count | Should -Be 0 -Because 'nothing booked, nothing claimed'
        (& $script:aoSeatTotal $script:aoP1Ax) | Should -Be 0 -Because 'no other card books the pair instead'
        $r[0].Text | Should -Match '^RoomMailbox -- resource account holds Exchange Online \(Plan 1\); Exchange Online Archiving for Exchange Online\.'
        $r[0].Text | Should -Match 'The held Exchange Online \(Plan 1\); Exchange Online Archiving for Exchange Online is not counted as a removal candidate here\. The auto-expanding archive on this mailbox requires a qualifying Exchange Online license, and nothing else on this account supplies one\.'
        $r[0].Text | Should -Match 'Exchange Online Archiving for Exchange Online licenses the auto-expanding archive only together with an Exchange Online plan, which the held Exchange Online \(Plan 1\) carries\.'
        $r[0].Text | Should -Not -Match 'Potential annual savings'
        $r[0].Text | Should -Not -Match 'switched off'
    }

    It 'the same seat with the add-on switched off: the same pair kept, the same figure, and the card adds only the switch' {
        $on = (Get-SoRec $script:aoP1Ax 'ROOM_EQUIPMENT')[0]
        $off = (Get-SoRec $script:aoP1AxOff 'ROOM_EQUIPMENT')[0]
        # Non-vacuity: the seat's disabled set really carries the archive token.
        $script:aoP1AxOff.Set.Contains('EXCHANGE_ARCHIVE') | Should -BeTrue
        $off.Savings | Should -Be $on.Savings
        $clause = ' The held Exchange Online Archiving for Exchange Online has its archive plan switched off for this account, and switching it back on is what licenses the auto-expanding archive.'
        $off.Text.Contains($clause) | Should -BeTrue
        $off.Text.Replace($clause, '') | Should -BeExactly $on.Text
    }

    It 'a Kiosk plan is a base too: Kiosk + add-on with an auto-expanding archive books nothing' {
        $r = Get-SoRec $script:aoKioskAx 'ROOM_EQUIPMENT'
        $r[0].Savings | Should -Be 0
        (& $script:aoSeatTotal $script:aoKioskAx) | Should -Be 0
        $r[0].Text | Should -Match 'Exchange Online Archiving for Exchange Online licenses the auto-expanding archive only together with an Exchange Online plan, which the held Exchange Online Kiosk carries\.'
    }

    It 'a suite carrying Plan 1 is a base: Office 365 E1 + add-on with an auto-expanding archive books nothing' {
        $r = Get-SoRec $script:aoE1Ax 'ROOM_EQUIPMENT'
        $r[0].Savings | Should -Be 0
        (& $script:aoSeatTotal $script:aoE1Ax) | Should -Be 0
        $r[0].Text | Should -Match 'which the held Office 365 E1 carries\.'
    }

    It 'Teams Rooms Standard carries no Exchange plan (PR #330): the add-on beside it has no base and stays a removal candidate, under a hold or an auto-expanding archive' {
        foreach ($seat in @($script:aoMrHold, $script:aoMrAx)) {
            $r = Get-SoRec $seat 'ROOM_EQUIPMENT'
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be (& $script:aoPrice @('EXCHANGEARCHIVE_ADDON'))
            @($r[0].Metadata.FlaggedSkus) | Should -Be @('EXCHANGEARCHIVE_ADDON')
            $r[0].Text | Should -Not -Match 'is not counted as a removal candidate here'
            $r[0].Text | Should -Not -Match 'Teams Rooms Standard carries'
        }
    }

    It 'a standalone Plan 1 beside Teams Rooms Standard is the add-on''s base: no duplicate claim, both kept, nothing booked' {
        (Get-SoRec $script:aoMrP1Hold 'DUPLICATE').Count | Should -Be 0 -Because 'Teams Rooms Standard includes no Exchange plan, so Plan 1 beside it duplicates nothing'
        $r = Get-SoRec $script:aoMrP1Hold 'ROOM_EQUIPMENT'
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be 0
        (& $script:aoSeatTotal $script:aoMrP1Hold) | Should -Be 0
        $r[0].Text | Should -Match 'The held Exchange Online \(Plan 1\); Exchange Online Archiving for Exchange Online is not counted as a removal candidate here\.'
        $r[0].Text | Should -Match 'which the held Exchange Online \(Plan 1\) carries\.'
    }

    It 'a base that stays on the account is used first: on a catalogue that gave Teams Rooms Standard a Plan 1, only the add-on is kept and Office 365 E1 stays a removal candidate' {
        # Counterfactual catalogue: no licence 160 keeps as a room licence carries an Exchange plan
        # today (PR #330), so only a row the test controls can put a base on the kept side.
        $si = @{}
        foreach ($k in $script:soSkuData.SuiteIncludes.Keys) { $si[$k] = $script:soSkuData.SuiteIncludes[$k] }
        $si['MEETING_ROOM'] = @(@($si['MEETING_ROOM']) + 'EXCHANGESTANDARD')
        $clone = @{}
        foreach ($k in $script:soSkuData.Keys) { $clone[$k] = $script:soSkuData[$k] }
        $clone['SuiteIncludes'] = $si
        $seat = Invoke-SoSeat -Skus @('MEETING_ROOM', 'STANDARDPACK', 'EXCHANGEARCHIVE_ADDON') -Traits $script:soRoomHold -SkuData $clone
        $r = Get-SoRec $seat 'ROOM_EQUIPMENT'
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be (& $script:aoPrice @('STANDARDPACK'))
        $r[0].Savings | Should -BeGreaterThan 0
        @($r[0].Metadata.FlaggedSkus) | Should -Be @('STANDARDPACK')
        $r[0].Text | Should -Match 'The held Exchange Online Archiving for Exchange Online is not counted as a removal candidate here\.'
        $r[0].Text | Should -Match 'which the held Microsoft Teams Rooms Standard carries\.'
        # Non-vacuity: on the shipped catalogue the same seat keeps E1 as the base.
        $shipped = Get-SoRec (Invoke-SoSeat -Skus @('MEETING_ROOM', 'STANDARDPACK', 'EXCHANGEARCHIVE_ADDON') -Traits $script:soRoomHold) 'ROOM_EQUIPMENT'
        $shipped[0].Savings | Should -Be 0
        $shipped[0].Text | Should -Match 'which the held Office 365 E1 carries\.'
    }

    It 'WITHOUT a base the add-on licenses nothing and stays a removal candidate (the ruling: never counted alone)' {
        $r = Get-SoRec $script:aoAloneAx 'ROOM_EQUIPMENT'
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be (& $script:aoPrice @('EXCHANGEARCHIVE_ADDON'))
        $r[0].Text | Should -Not -Match 'is not counted as a removal candidate here'
    }

    It 'CHAINED 070 -> 160: beside a live Business Premium, 070 books the add-on as a duplicate and 160 keeps Business Premium alone' {
        $dup = Get-SoRec $script:aoSpbAx 'DUPLICATE'
        $dup.Count | Should -Be 1
        @($dup[0].Metadata.FlaggedSkus) | Should -Be @('EXCHANGEARCHIVE_ADDON')
        $r = Get-SoRec $script:aoSpbAx 'ROOM_EQUIPMENT'
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be 0
        $r[0].Text | Should -Match 'The held Microsoft 365 Business Premium is not counted as a removal candidate here\.'
        $r[0].Text | Should -Not -Match 'Exchange Online Archiving for Exchange Online is not counted'
        $r[0].Text | Should -Not -Match 'only together with an Exchange Online plan'
        $r[0].Text | Should -Not -Match 'switched off'
    }

    It '160 ON ITS OWN: a licence that supplies the archive alone is kept alone, and the add-on beside it stays a removal candidate -- the base route is asked only when nothing supplies alone' {
        # In the full chain 070 claims this add-on first (above), so only 160 run by itself shows
        # its own precedence: Business Premium's own archive makes the add-on redundant, and
        # keeping the add-on too would hide that.
        $only160 = @($script:soScenarios | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' })
        $only160.Count | Should -Be 1
        $seat = Invoke-SoSeat -Skus @('SPB', 'EXCHANGEARCHIVE_ADDON') -Traits $script:aoAutoExpBlocked -Scenarios $only160
        $r = Get-SoRec $seat 'ROOM_EQUIPMENT'
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be (& $script:aoPrice @('EXCHANGEARCHIVE_ADDON'))
        @($r[0].Metadata.FlaggedSkus) | Should -Be @('EXCHANGEARCHIVE_ADDON')
        $r[0].Text | Should -Match 'The held Microsoft 365 Business Premium is not counted as a removal candidate here\.'
        $r[0].Text | Should -Not -Match 'only together with an Exchange Online plan'
    }
}

Describe 'Archive add-on base switched off -- 160 keeps the pair and says to switch the base''s plan back on (2026-10-03)' {
    # Owner ruling 2026-10-03: a base held and paid for with its Exchange plan switched off is
    # treated as PR #323 treats a switched-off archive -- kept exactly where it is kept switched
    # on, and the card says switching it back on is what licenses the hold or archive. Each
    # licence is read with its OWN switched-off plans (the per-licence map, as 070 reads it), so
    # the card names the licence whose plan is off and never a live one beside it.
    BeforeAll {
        $script:boRoom = @{ IsRoomOrEquipment = $true; MailboxType = 'RoomMailbox'; LastSignIn = ''; DaysSinceSignIn = ''; IsAccountEnabled = $false }
        $script:boAx = Join-SoTraits $script:boRoom @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; AutoExpandingArchive = $true }
        $script:boPrice = { param([string[]]$Skus) $m = [decimal]0; foreach ($s in $Skus) { $m += [decimal](Get-SkuMonthlyPrice $s) }; [math]::Round($m * 12, 2) }
        $script:boClause = { param([string]$Name, [string]$Cause) " The held $Name has its Exchange Online plan switched off for this account, and switching it back on is what licenses the $Cause." }
        $script:boPairs = @(
            @{ Base = 'EXCHANGESTANDARD'; Plan = 'EXCHANGE_S_STANDARD'; Name = 'Exchange Online (Plan 1)' }
            @{ Base = 'EXCHANGEDESKLESS'; Plan = 'EXCHANGE_S_DESKLESS'; Name = 'Exchange Online Kiosk' }
            @{ Base = 'STANDARDPACK'; Plan = 'EXCHANGE_S_STANDARD'; Name = 'Office 365 E1' }
        )
        $script:boOn = @{}; $script:boOff = @{}
        foreach ($p in $script:boPairs) {
            $script:boOn[$p.Base]  = Invoke-SoSeat -Skus @($p.Base, 'EXCHANGEARCHIVE_ADDON') -Traits $script:boAx
            $script:boOff[$p.Base] = Invoke-SoSeat -Skus @($p.Base, 'EXCHANGEARCHIVE_ADDON') -Traits $script:boAx -Off @{ $p.Base = @($p.Plan) }
        }
        $script:boP1HoldOn  = Invoke-SoSeat -Skus @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -Traits $script:soRoomHold
        $script:boP1HoldOff = Invoke-SoSeat -Skus @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -Traits $script:soRoomHold -Off @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') }
        $script:boE1OffBesideP1 = Invoke-SoSeat -Skus @('STANDARDPACK', 'EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -Traits $script:boAx -Off @{ STANDARDPACK = @('EXCHANGE_S_STANDARD') }
        $script:boP1OffBesideE1 = Invoke-SoSeat -Skus @('STANDARDPACK', 'EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -Traits $script:boAx -Off @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') }
        $script:boBothOff = Invoke-SoSeat -Skus @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -Traits $script:boAx -Off @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD'); EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') }
    }

    It 'NON-VACUITY: each switched-off seat really reads its base plan as off' {
        foreach ($p in $script:boPairs) {
            $tok = if ($p.Base -eq 'EXCHANGEDESKLESS') { 'EXCHANGEDESKLESS' } else { 'EXCHANGESTANDARD' }
            $script:boOff[$p.Base].Set.Contains($tok) | Should -BeTrue -Because "$($p.Base) has $($p.Plan) switched off"
            $script:boOn[$p.Base].Set.Count | Should -Be 0
        }
    }

    It 'Plan 1, Kiosk or E1 switched off: the pair is kept, the figure is the switched-on one, and the card adds only the switch' {
        foreach ($p in $script:boPairs) {
            $on = (Get-SoRec $script:boOn[$p.Base] 'ROOM_EQUIPMENT')[0]
            $off = (Get-SoRec $script:boOff[$p.Base] 'ROOM_EQUIPMENT')[0]
            $on.Savings | Should -Be 0
            $off.Savings | Should -Be 0 -Because "$($p.Base) switched off is held and paid for; master booked the pair (EUR $((& $script:boPrice @($p.Base, 'EXCHANGEARCHIVE_ADDON')).ToString('N2')))"
            $clause = & $script:boClause $p.Name 'auto-expanding archive'
            $off.Text.Contains($clause) | Should -BeTrue -Because $p.Base
            $off.Text.Replace($clause, '') | Should -BeExactly $on.Text -Because $p.Base
        }
    }

    It 'the same under a litigation hold' {
        $on = (Get-SoRec $script:boP1HoldOn 'ROOM_EQUIPMENT')[0]
        $off = (Get-SoRec $script:boP1HoldOff 'ROOM_EQUIPMENT')[0]
        $clause = & $script:boClause 'Exchange Online (Plan 1)' 'litigation hold'
        $off.Text.Contains($clause) | Should -BeTrue
        $off.Text.Replace($clause, '') | Should -BeExactly $on.Text
    }

    It 'PER LICENCE: E1 switched off beside a live standalone Plan 1 -- 070 claims the standalone at Review, and 160 keeps E1 with the add-on and names E1, never the live Plan 1' {
        $dup = Get-SoRec $script:boE1OffBesideP1 'DUPLICATE'
        $dup.Count | Should -Be 1
        @($dup[0].Metadata.FlaggedSkus) | Should -Be @('EXCHANGESTANDARD')
        $dup[0].Confidence | Should -Be 'Review'
        $r = (Get-SoRec $script:boE1OffBesideP1 'ROOM_EQUIPMENT')[0]
        $r.Savings | Should -Be 0
        $r.Text | Should -Match 'The held Office 365 E1; Exchange Online Archiving for Exchange Online is not counted as a removal candidate here\.'
        $r.Text.Contains((& $script:boClause 'Office 365 E1' 'auto-expanding archive')) | Should -BeTrue
        $r.Text | Should -Not -Match 'The held Exchange Online \(Plan 1\) has its Exchange Online plan switched off'
    }

    It 'PER LICENCE: the standalone Plan 1 switched off beside a live E1 -- E1 is a live base, so nothing is said to be switched off' {
        # Read through the flat set, Plan 1 switched off on the standalone reads as off on E1 too
        # (the token is per user, not per licence), and the card named a switched-off base on a
        # seat whose base is live.
        $script:boP1OffBesideE1.Set.Contains('EXCHANGESTANDARD') | Should -BeTrue -Because 'non-vacuity: the flat set says Plan 1 is off for the user'
        $dup = Get-SoRec $script:boP1OffBesideE1 'DUPLICATE'
        @($dup[0].Metadata.FlaggedSkus) | Should -Be @('EXCHANGESTANDARD')
        $r = (Get-SoRec $script:boP1OffBesideE1 'ROOM_EQUIPMENT')[0]
        $r.Savings | Should -Be 0
        $r.Text | Should -Match 'which the held Office 365 E1 carries\.'
        $r.Text | Should -Not -Match 'switched off'
    }

    It 'PER LICENCE: Business Premium''s own archive switched off beside a live add-on -- 070 claims the add-on at Review, and 160 keeps Business Premium and says to switch its archive back on' {
        # The flat set leaves the archive token out while the add-on provides it live, so read
        # through it Business Premium still supplied the archive and the card never said its plan
        # was off. Per licence it does not, and the archive-off list finds it there.
        $seat = Invoke-SoSeat -Skus @('SPB', 'EXCHANGEARCHIVE_ADDON') -Traits $script:boAx -Off @{ SPB = @('EXCHANGE_S_ARCHIVE_ADDON') }
        $seat.Set.Contains('EXCHANGE_ARCHIVE') | Should -BeFalse -Because 'non-vacuity: the flat set does not say the archive is off'
        $dup = Get-SoRec $seat 'DUPLICATE'
        @($dup[0].Metadata.FlaggedSkus) | Should -Be @('EXCHANGEARCHIVE_ADDON')
        $dup[0].Confidence | Should -Be 'Review'
        $r = (Get-SoRec $seat 'ROOM_EQUIPMENT')[0]
        $r.Savings | Should -Be 0
        $r.Text | Should -Match 'The held Microsoft 365 Business Premium is not counted as a removal candidate here\.'
        $r.Text | Should -Match 'The held Microsoft 365 Business Premium has its archive plan switched off for this account, and switching it back on is what licenses the auto-expanding archive\.'
    }

    It '160 ON ITS OWN: the add-on and E1 switched off beside a live standalone Plan 1 -- the card names E1 as switched off, never the live Plan 1' {
        # In the full chain 070 claims one of two licences carrying the same Exchange plan, so a
        # live base and a switched-off one never both reach 160; run alone, 160 must still name
        # only the licence whose OWN plan is off -- the flat set says Plan 1 is off for the user.
        $only160 = @($script:soScenarios | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' })
        $seat = Invoke-SoSeat -Skus @('STANDARDPACK', 'EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -Traits $script:boAx -Scenarios $only160 `
            -Off @{ STANDARDPACK = @('EXCHANGE_S_STANDARD'); EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') }
        $seat.Set.Contains('EXCHANGESTANDARD') | Should -BeTrue -Because 'non-vacuity: the flat set reads Plan 1 off'
        $r = (Get-SoRec $seat 'ROOM_EQUIPMENT')[0]
        $r.Savings | Should -Be 0
        $r.Text | Should -Match 'The held Exchange Online Archiving for Exchange Online has its archive plan switched off for this account'
        $r.Text | Should -Match 'The held Office 365 E1 has its Exchange Online plan switched off for this account, and it must be switched back on as well\.'
        $r.Text | Should -Not -Match 'Exchange Online \(Plan 1\) ha(s|ve) (its|their) Exchange Online plans? switched off'
        $r.Text | Should -Not -Match 'Office 365 E1 and Exchange Online \(Plan 1\) have their'
    }

    It 'the base AND the add-on switched off: both named, both to switch back on' {
        $r = (Get-SoRec $script:boBothOff 'ROOM_EQUIPMENT')[0]
        $r.Savings | Should -Be 0
        $r.Text | Should -Match 'The held Exchange Online Archiving for Exchange Online has its archive plan switched off for this account, and switching it back on is what licenses the auto-expanding archive\. The held Exchange Online \(Plan 1\) has its Exchange Online plan switched off for this account, and it must be switched back on as well\.'
    }
}

Describe 'Frontline compliance add-ons -- the archive they carry needs an Exchange Online plan beside it in 160 too (2026-10-03)' {
    # Microsoft 365 F5 Compliance, F5 Security + Compliance and Security and Compliance for
    # Firstline Workers carry Exchange Online Archiving and no mailbox plan (PR #329 gave their rows
    # the archive token; Test-SkuIsArchiveAddOn classes them with the archiving add-on). Read
    # through their rows alone they counted as licensing a room's hold on their own, so 160 kept
    # F5 Compliance and booked the F3 or Plan 1 its archive sits on.
    BeforeAll {
        $script:frRoom = @{ IsRoomOrEquipment = $true; MailboxType = 'RoomMailbox'; LastSignIn = ''; DaysSinceSignIn = ''; IsAccountEnabled = $false }
        $script:frAx = Join-SoTraits $script:frRoom @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; AutoExpandingArchive = $true }
        $script:frPrice = { param([string[]]$Skus) $m = [decimal]0; foreach ($s in $Skus) { $m += [decimal](Get-SkuMonthlyPrice $s) }; [math]::Round($m * 12, 2) }
        $script:frF3Hold = Invoke-SoSeat -Skus @('SPE_F1', 'SPE_F5_COMP') -Traits $script:soRoomHold
        $script:frP1Ax   = Invoke-SoSeat -Skus @('EXCHANGESTANDARD', 'SPE_F5_COMP') -Traits $script:frAx
        $script:frF3AxF5Off = Invoke-SoSeat -Skus @('SPE_F1', 'SPE_F5_COMP') -Traits $script:frAx -Off @{ SPE_F5_COMP = @('EXCHANGE_S_ARCHIVE_ADDON') }
        $script:frAlone  = Invoke-SoSeat -Skus @('SPE_F5_COMP') -Traits $script:frAx
    }

    It 'NON-VACUITY: F5 Compliance is an archive add-on and F3 carries Exchange Online Kiosk' {
        Test-SkuIsArchiveAddOn -Sku 'SPE_F5_COMP' -SkuData $script:soSkuData | Should -BeTrue
        @($script:soSkuData.SuiteIncludes['SPE_F1']) | Should -Contain 'EXCHANGEDESKLESS'
        (& $script:frPrice @('SPE_F5_COMP')) | Should -BeGreaterThan 0
    }

    It 'beside F3 on a held room: F3 and F5 Compliance are kept together, and the card names F3 as the plan it sits on' {
        $r = (Get-SoRec $script:frF3Hold 'ROOM_EQUIPMENT')[0]
        $r.Savings | Should -Be 0
        $r.Text | Should -Match 'The held Microsoft 365 F3; Microsoft 365 F5 Compliance Add-on is not counted as a removal candidate here\.'
        $r.Text | Should -Match 'Microsoft 365 F5 Compliance Add-on licenses the litigation hold only together with an Exchange Online plan, which the held Microsoft 365 F3 carries\.'
    }

    It 'beside Plan 1 with an auto-expanding archive: nothing booked (master booked the Plan 1 the archive sits on)' {
        (Get-SoRec $script:frP1Ax 'ROOM_EQUIPMENT')[0].Savings | Should -Be 0
    }

    It 'switched off beside F3: kept the same way, and the card says to switch its archive back on' {
        $r = (Get-SoRec $script:frF3AxF5Off 'ROOM_EQUIPMENT')[0]
        $r.Savings | Should -Be 0
        $r.Text | Should -Match 'The held Microsoft 365 F5 Compliance Add-on has its archive plan switched off for this account, and switching it back on is what licenses the auto-expanding archive\.'
    }

    It 'ALONE it licenses nothing: no Exchange Online plan to add the archive to, so it stays a removal candidate' {
        $r = (Get-SoRec $script:frAlone 'ROOM_EQUIPMENT')[0]
        $r.Savings | Should -Be (& $script:frPrice @('SPE_F5_COMP'))
        $r.Text | Should -Not -Match 'is not counted as a removal candidate here'
    }
}

Describe 'Archive switched off -- 170 says switch it back on, and why the 50 GB archive reference applies' {
    BeforeAll {
        $nearQuota = Join-SoTraits $script:soExchangeWeb @{ MailboxSizeMB = 95000 }
        $script:so170BpOff = Get-SoRec (Invoke-SoSeat -Skus @('SPB') -Off @{ SPB = @('EXCHANGE_S_ARCHIVE_ADDON') } -Traits $nearQuota) 'MAILBOX_STORAGE'
        $script:so170BpOn = Get-SoRec (Invoke-SoSeat -Skus @('SPB') -Traits $nearQuota) 'MAILBOX_STORAGE'
        $p1NearQuota = Join-SoTraits $script:soExchangeWeb @{ MailboxSizeMB = 48000 }
        $script:so170LiveAddon = Get-SoRec (Invoke-SoSeat -Skus @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -Traits $p1NearQuota) 'MAILBOX_STORAGE'
        $script:so170NoArchive = Get-SoRec (Invoke-SoSeat -Skus @('EXCHANGESTANDARD') -Traits $p1NearQuota) 'MAILBOX_STORAGE'
        $script:so170AddonOff = Get-SoRec (Invoke-SoSeat -Skus @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -Off @{ EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') } -Traits $p1NearQuota) 'MAILBOX_STORAGE'
        # The grid's nonGuestArchiveWarningNative shape: Exchange rows, email only, a 45 GB archive.
        $warn = Join-SoTraits $script:soEmailRowsOnly @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 46080 }
        $script:so170ArcOff = Get-SoRec (Invoke-SoSeat -Skus @('SPB') -Off @{ SPB = @('EXCHANGE_S_ARCHIVE_ADDON') } -Traits $warn) 'ARCHIVE_STORAGE'
        $script:so170ArcOn = Get-SoRec (Invoke-SoSeat -Skus @('SPB') -Traits $warn) 'ARCHIVE_STORAGE'
    }
    It 'CONTROL: Business Premium with its archive on is told to enable the included archive' {
        $script:so170BpOn.Count | Should -Be 1
        $script:so170BpOn[0].Text | Should -Match 'Enabling the included archive \(already bundled with the held license\) and moving older data there or upgrading'
    }
    It 'Business Premium with its archive switched off is told to switch it back on -- not to add it' {
        $script:so170BpOff.Count | Should -Be 1
        $script:so170BpOff[0].Text | Should -Match 'Switching the archive plan of the held Microsoft 365 Business Premium back on \(it is switched off for this account\) and moving older data there or upgrading'
        $script:so170BpOff[0].Text | Should -Not -Match 'Adding Exchange Online Archiving'
    }
    It 'Plan 1 beside a live archiving add-on is told to enable the archive it holds, not to add one' {
        $script:so170LiveAddon.Count | Should -Be 1
        $script:so170LiveAddon[0].Text | Should -Match 'Enabling the archive that the held Exchange Online Archiving add-on provides and moving older data there or upgrading to Plan 2'
        $script:so170LiveAddon[0].Text | Should -Not -Match 'Adding Exchange Online Archiving'
    }
    It 'Plan 1 beside a switched-off archiving add-on is told to switch the add-on back on' {
        $script:so170AddonOff.Count | Should -Be 1
        $script:so170AddonOff[0].Text | Should -Match 'Switching the archive plan of the held Exchange Online Archiving for Exchange Online back on \(it is switched off for this account\) and moving older data there or upgrading to Plan 2'
        $script:so170AddonOff[0].Text | Should -Not -Match 'Enabling the included archive'
    }
    It 'CONTROL: Plan 1 with no archive license is still told to add Exchange Online Archiving' {
        $script:so170NoArchive.Count | Should -Be 1
        $script:so170NoArchive[0].Text | Should -Match 'Adding Exchange Online Archiving or upgrading to Plan 2'
    }
    It 'an archive near 50 GB on Business Premium with its archive switched off warns, and says why the 50 GB reference applies' {
        $script:so170ArcOn.Count | Should -Be 0 -Because 'with the archive on, the reference is the 100 GB initial allocation'
        $script:so170ArcOff.Count | Should -Be 1
        $script:so170ArcOff[0].Text | Should -Match 'Archive contains 45 GB, near the 50 GB native archive reference for the current assignment\. The held Microsoft 365 Business Premium has its archive plan switched off for this account, so the expanded archive does not apply\.'
    }
}

Describe 'Archive switched off -- 205 keeps the held archiving add-on in the Kiosk target' {
    BeforeAll {
        $kiosk = Join-SoTraits $script:soExchangeWeb @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 1536 }
        $script:so205Off = Get-SoRec (Invoke-SoSeat -Skus @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -Off @{ EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') } -Traits $kiosk) 'EXO_KIOSK'
        $script:so205On = Get-SoRec (Invoke-SoSeat -Skus @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -Traits $kiosk) 'EXO_KIOSK'
        $script:so205None = Get-SoRec (Invoke-SoSeat -Skus @('EXCHANGESTANDARD') -Traits $kiosk) 'EXO_KIOSK'
    }
    It 'CONTROL: with the add-on on, Kiosk plus the retained add-on books the Plan 1 to Kiosk saving' {
        $script:so205On.Count | Should -Be 1
        $script:so205On[0].Savings | Should -Be (21.24d)
        $script:so205On[0].Text | Should -Match 'The retained Exchange Online Archiving add-on remains separately licensed'
        $script:so205On[0].Text | Should -Not -Match 'switched off'
    }
    It 'with the add-on switched off, the same saving stands and the card says to switch the add-on back on' {
        $script:so205Off.Count | Should -Be 1
        $script:so205Off[0].Savings | Should -Be $script:so205On[0].Savings
        $script:so205Off[0].Confidence | Should -Be $script:so205On[0].Confidence
        $script:so205Off[0].Text | Should -Match 'The retained Exchange Online Archiving add-on remains separately licensed at .{1,12}/mo\. Its archive plan is switched off for this account, and switching it back on is what keeps the archive protected on Exchange Kiosk\.'
        $script:so205Off[0].Text | Should -Not -Match 'paired with Exchange Online Archiving'
    }
    It 'CONTROL: with no archiving license held, the target prices a new add-on' {
        $script:so205None.Count | Should -Be 1
        $script:so205None[0].Text | Should -Match 'Exchange Kiosk paired with Exchange Online Archiving'
    }
}

Describe 'Archive switched off -- the money where another held license still provides the archive' {
    BeforeAll {
        $script:soDupOff = Get-SoRec (Invoke-SoSeat -Skus @('SPB', 'EXCHANGEARCHIVE_ADDON') -Off @{ EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') } -Traits $script:soActive) 'DUPLICATE'
        $script:soDupOn = Get-SoRec (Invoke-SoSeat -Skus @('SPB', 'EXCHANGEARCHIVE_ADDON') -Traits $script:soActive) 'DUPLICATE'
        $script:soServerOff = Get-SoRec (Invoke-SoSeat -Skus @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE') -Off @{ EXCHANGEARCHIVE = @('EXCHANGE_S_ARCHIVE') } -Traits $script:soActive) 'REDUNDANT_ARCHIVE'
        $script:soServerOn = Get-SoRec (Invoke-SoSeat -Skus @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE') -Traits $script:soActive) 'REDUNDANT_ARCHIVE'
    }
    It 'the archiving add-on switched off beside Business Premium is still booked as its duplicate (070)' {
        $script:soDupOn.Count | Should -Be 1
        [decimal]$script:soDupOn[0].Savings | Should -BeGreaterThan 0 -Because 'CONTROL: the duplicate is booked with the add-on on'
        $script:soDupOff.Count | Should -Be 1
        $script:soDupOff[0].Savings | Should -Be $script:soDupOn[0].Savings
        $script:soDupOff[0].Confidence | Should -Be $script:soDupOn[0].Confidence
    }
    It 'the Exchange Server archive add-on switched off beside Plan 2 is still booked as redundant (210)' {
        $script:soServerOn.Count | Should -Be 1
        [decimal]$script:soServerOn[0].Savings | Should -BeGreaterThan 0 -Because 'CONTROL: redundant beside Plan 2 with its plan on'
        $script:soServerOff.Count | Should -Be 1
        $script:soServerOff[0].Savings | Should -Be $script:soServerOn[0].Savings
        $script:soServerOff[0].Confidence | Should -Be 'High'
    }
}

Describe 'Archive switched off -- only the archive is attributed per licence (review, 2026-10-02)' {
    # The per-user set cannot say WHICH licence has a plan off. For the archive that is answered
    # by the rule (a licence still providing it live keeps the token out); for a mailbox plan it
    # cannot be: a suite's own Exchange plan off beside a live standalone reads exactly like the
    # standalone's off beside the suite, and withholding the token made 070 flag the live
    # standalone -- the mailbox's only plan -- for removal at High. Those tokens enter as before.
    # Since 2026-10-02 (later) 070 reads the per-licence map, which CAN say which licence has it
    # off: the standalone's own plan off beside the suite is put forward at High, and the suite's
    # own plan off beside a live standalone puts the standalone forward at Review, with the suite's
    # plan to switch back on first (owner decision; #320 stood down there).
    BeforeAll {
        $script:soAttrBpOwnOff = Get-SoRec (Invoke-SoSeat -Skus @('SPB', 'EXCHANGESTANDARD') -Off @{ SPB = @('EXCHANGE_S_STANDARD') } -Traits $script:soActive) 'DUPLICATE'
        $script:soAttrBpOn = Get-SoRec (Invoke-SoSeat -Skus @('SPB', 'EXCHANGESTANDARD') -Traits $script:soActive) 'DUPLICATE'
        $script:soAttrE3OwnOff = Get-SoRec (Invoke-SoSeat -Skus @('ENTERPRISEPACK', 'EXCHANGEENTERPRISE') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') } -Traits $script:soActive) 'DUPLICATE'
        $script:soAttrE3On = Get-SoRec (Invoke-SoSeat -Skus @('ENTERPRISEPACK', 'EXCHANGEENTERPRISE') -Traits $script:soActive) 'DUPLICATE'
        $script:soAttrP1Off = Get-SoRec (Invoke-SoSeat -Skus @('SPB', 'EXCHANGESTANDARD') -Off @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') } -Traits $script:soActive) 'DUPLICATE'
        $script:soAttrP2Off = Get-SoRec (Invoke-SoSeat -Skus @('ENTERPRISEPACK', 'EXCHANGEENTERPRISE') -Off @{ EXCHANGEENTERPRISE = @('EXCHANGE_S_ENTERPRISE') } -Traits $script:soActive) 'DUPLICATE'
        $script:soAttrP1OffSet = Get-SoDisabledSet -Skus @('SPB', 'EXCHANGESTANDARD') -Off @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') }
        $script:soAttrP2OffSet = Get-SoDisabledSet -Skus @('ENTERPRISEPACK', 'EXCHANGEENTERPRISE') -Off @{ EXCHANGEENTERPRISE = @('EXCHANGE_S_ENTERPRISE') }
        $serverStack = @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON', 'EXCHANGEARCHIVE')
        $addonOff = @{ EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') }
        $script:soAttrServerHoldOff = Get-SoRec (Invoke-SoSeat -Skus $serverStack -Off $addonOff -Traits $script:soDisabledHold) 'INACTIVE_HOLD'
        $script:soAttrServerHoldOn = Get-SoRec (Invoke-SoSeat -Skus $serverStack -Traits $script:soDisabledHold) 'INACTIVE_HOLD'
        $script:soAttrServerMbxOff = Get-SoRec (Invoke-SoSeat -Skus $serverStack -Off $addonOff -Traits (Join-SoTraits $script:soExchangeWeb @{ MailboxSizeMB = 95000 })) 'MAILBOX_STORAGE'
    }
    It 'Business Premium''s own Exchange plan switched off beside a live standalone Plan 1: the standalone is put forward at Review, the suite''s plan to be switched back on first' {
        $script:soAttrBpOn.Count | Should -Be 1 -Because 'CONTROL: with every plan on, the standalone Plan 1 is the duplicate'
        $script:soAttrBpOn[0].Confidence | Should -Be 'High'
        $script:soAttrBpOwnOff.Count | Should -Be 1
        $script:soAttrBpOwnOff[0].Confidence | Should -Be 'Review' -Because 'the standalone is the mailbox''s only live Exchange plan until the suite''s is back on'
        $script:soAttrBpOwnOff[0].Savings | Should -Be $script:soAttrBpOn[0].Savings
        $script:soAttrBpOwnOff[0].Text | Should -Match 'Switch that plan back on before removing Exchange Online \(Plan 1\), which provides the service until then\.'
    }
    It 'Office 365 E3''s own Exchange plan switched off beside a live Plan 2: the standalone is put forward at Review, the suite''s plan to be switched back on first' {
        $script:soAttrE3On.Count | Should -Be 1 -Because 'CONTROL: with every plan on, the standalone Plan 2 is the duplicate'
        $script:soAttrE3On[0].Confidence | Should -Be 'High'
        $script:soAttrE3OwnOff.Count | Should -Be 1
        $script:soAttrE3OwnOff[0].Confidence | Should -Be 'Review' -Because 'the standalone is the mailbox''s only live Exchange plan until the suite''s is back on'
        $script:soAttrE3OwnOff[0].Savings | Should -Be $script:soAttrE3On[0].Savings
        $script:soAttrE3OwnOff[0].Text | Should -Match 'Exchange Online \(Plan 2\) \(included in Office 365 E3, whose Exchange Online \(Plan 2\) plan is switched off for this user\)'
    }
    It 'the standalone''s own plan switched off beside the suite enters the flat set the same way round, and 070 reads the per-licence map instead' {
        # Here the suite's row WOULD provide the token, so only the archive-only scope keeps it in
        # the flat set (which cannot tell this seat from the two above). 070 reads which licence
        # has it off (2026-10-02): the standalone provides nothing, the suite provides it live.
        $script:soAttrP1OffSet | Should -Contain 'EXCHANGESTANDARD' -Because 'the flat set: a standalone Plan 1 switched off beside Business Premium'
        $script:soAttrP2OffSet | Should -Contain 'EXCHANGEENTERPRISE' -Because 'the flat set: a standalone Plan 2 switched off beside Office 365 E3'
        $script:soAttrP1Off.Count | Should -Be 1 -Because 'a standalone Plan 1 switched off beside Business Premium is redundant'
        $script:soAttrP1Off[0].Confidence | Should -Be 'High'
        $script:soAttrP1Off[0].Text | Should -Match 'Exchange Online \(Plan 1\) \(included in Microsoft 365 Business Premium\)'
        # Office 365 E3's row carries Plan 2 itself, live here: Pass 1's direct match.
        $script:soAttrP2Off.Count | Should -Be 1 -Because 'a standalone Plan 2 switched off beside Office 365 E3 is redundant'
        $script:soAttrP2Off[0].Confidence | Should -Be 'High'
        $script:soAttrP2Off[0].Text | Should -Match 'Exchange Online \(Plan 2\) \(included in Office 365 E3\)'
    }
    It 'the Exchange Server archive does not keep a switched-off archiving add-on on: 010 says switch it back on, at Review' {
        $script:soAttrServerHoldOn.Count | Should -Be 1
        $script:soAttrServerHoldOn[0].Confidence | Should -Be 'High' -Because 'CONTROL: Plan 1 plus a live add-on qualifies'
        $script:soAttrServerHoldOff.Count | Should -Be 1
        $script:soAttrServerHoldOff[0].Confidence | Should -Be 'Review'
        $script:soAttrServerHoldOff[0].Text | Should -Match 'The held Exchange Online Archiving for Exchange Online has its archive plan switched off for this account'
        $script:soAttrServerHoldOff[0].Text | Should -Not -Match 'together support Litigation Hold'
    }
    It 'the Exchange Server archive does not keep a switched-off archiving add-on on: 170 says switch it back on, not enable it' {
        $script:soAttrServerMbxOff.Count | Should -Be 1
        $script:soAttrServerMbxOff[0].Text | Should -Match 'Switching the archive plan of the held Exchange Online Archiving for Exchange Online back on'
        $script:soAttrServerMbxOff[0].Text | Should -Not -Match 'Enabling the archive that the held'
    }
}

Describe 'Get-SwitchedOffArchiveLicenses / Get-SwitchedOffArchiveClause -- held, switched off, named' {
    BeforeAll {
        function script:New-SoHelperCtx { param([string[]]$Skus) $c = [UserContext]::new(); $c.UPN = 'archive-off@contoso.com'; $c.SkuList = [string[]]$Skus; return $c }
        function script:New-SoHelperTenant { param($Disabled) @{ SkuData = $script:soSkuData; UserDisabledPlansMap = @{ 'archive-off@contoso.com' = [string[]]$Disabled } } }
    }
    It 'names every held license that carries the archive, in held order, and never the Exchange Server archive' {
        $got = @(Get-SwitchedOffArchiveLicenses -Ctx (New-SoHelperCtx @('EXCHANGEARCHIVE', 'EXCHANGEARCHIVE_ADDON', 'WIN10_PRO_ENT_SUB', 'SPB')) -Tenant (New-SoHelperTenant @('EXCHANGE_ARCHIVE', 'EXCHANGE_S_ARCHIVE_ADDON')))
        $got | Should -Be @('EXCHANGEARCHIVE_ADDON', 'SPB')
    }
    It 'fails closed to nothing: no map, no entry for the user, no archive token, no catalogue' {
        $ctx = New-SoHelperCtx @('SPB')
        @(Get-SwitchedOffArchiveLicenses -Ctx $ctx -Tenant @{ SkuData = $script:soSkuData }).Count | Should -Be 0
        @(Get-SwitchedOffArchiveLicenses -Ctx $ctx -Tenant @{ SkuData = $script:soSkuData; UserDisabledPlansMap = @{ 'someone.else@contoso.com' = [string[]]@('EXCHANGE_ARCHIVE') } }).Count | Should -Be 0
        @(Get-SwitchedOffArchiveLicenses -Ctx $ctx -Tenant (New-SoHelperTenant @('EXCHANGE_S_ARCHIVE_ADDON'))).Count | Should -Be 0 -Because 'the raw plan name alone means the archive is still provided live somewhere'
        @(Get-SwitchedOffArchiveLicenses -Ctx $ctx -Tenant @{ SkuData = @{}; UserDisabledPlansMap = @{ 'archive-off@contoso.com' = [string[]]@('EXCHANGE_ARCHIVE') } } -SkuData @{}).Count | Should -Be 0
        @(Get-SwitchedOffArchiveLicenses -Ctx $ctx -Tenant (New-SoHelperTenant @('EXCHANGE_ARCHIVE'))) | Should -Be @('SPB') -Because 'CONTROL: the same seat with the token names Business Premium'
    }
    It 'words one license, several, and none' {
        Get-SwitchedOffArchiveClause -Skus @('SPB') | Should -BeExactly 'The held Microsoft 365 Business Premium has its archive plan switched off for this account'
        Get-SwitchedOffArchiveClause -Skus @('SPB', 'EXCHANGEARCHIVE_ADDON') | Should -BeExactly 'The held Microsoft 365 Business Premium and Exchange Online Archiving for Exchange Online have their archive plans switched off for this account'
        Get-SwitchedOffArchiveClause -Skus @() | Should -BeExactly ''
    }
}