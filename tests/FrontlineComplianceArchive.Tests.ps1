# FrontlineComplianceArchive.Tests.ps1 -- the frontline compliance add-ons carry Exchange Online
# Archiving (2026-10-03).
#
# Microsoft 365 F5 Compliance, Microsoft 365 F5 Security + Compliance and Microsoft 365 Security and
# Compliance for Firstline Workers each include Exchange Online Archiving: EXCHANGE_S_ARCHIVE_ADDON,
# the same plan as the archiving add-on and Business Premium (Microsoft Learn, "Product names and
# service plan identifiers for licensing", page updated 2026-09-29, read 2026-10-03; the Exchange
# Online Archiving service description also lists Microsoft 365 F5 Compliance among the plans that
# already include archiving). Their catalogue rows did not carry the EXCHANGE_ARCHIVE token, so
# every card that reads the token from a row saw no archive on them. The rows now carry it.
#
# An archive plan is not a mailbox: none of the three carries an Exchange mailbox plan, so the
# token must not make them mailbox licences (Helpers' Test-SkuGrantsMailbox skips it on its row
# leg). The government spellings of F5 Compliance stay rowless by decision (see that Describe).
#
# 125-GuestReview asks a third question of each licence it hands back (owner decision 2026-10-03):
# does it carry the archive the mailbox needs? Where it does, the hand-back owes a replacement, so a
# guest mailbox on hold is never left without an archive licence. Microsoft 365 F1 seats keep their
# wording (calendar-only, owner ruling 2026-08-17).
#
# Seats are built as tests/ArchivePlanSwitchedOff.Tests.ps1 builds them: the per-user disabled set
# from Microsoft plan names through SkuInventory's own helpers, EffectiveSkuSet filtered against it
# the way UserContext.psm1 does, and the full scenario set through Invoke-Scenarios. Seat values
# follow tools/SeatSweep.Grid.psd1. Every fixture is synthetic (contoso.com).
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:fcSku = Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -DisableNameChecking -PassThru
    $script:fcSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:fcScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:fcUpn = 'frontline-archive@contoso.com'
    # The three add-ons, with Microsoft's plan names on every license these seats hold -- the plans
    # that matter here only (Learn, read 2026-10-03).
    $script:fcAddOns = @('SPE_F5_COMP', 'SPE_F5_SECCOMP', 'M365_SECURITY_COMPLIANCE_FOR_FLW')
    $script:fcCarried = @{
        'SPE_F5_COMP'                      = @('EXCHANGE_S_ARCHIVE_ADDON')
        'SPE_F5_SECCOMP'                   = @('EXCHANGE_S_ARCHIVE_ADDON')
        'M365_SECURITY_COMPLIANCE_FOR_FLW' = @('EXCHANGE_S_ARCHIVE_ADDON')
        'EXCHANGEARCHIVE_ADDON'            = @('EXCHANGE_S_ARCHIVE_ADDON')
        'EXCHANGESTANDARD'                 = @('EXCHANGE_S_STANDARD')
        'SPE_F1'                           = @('EXCHANGE_S_DESKLESS')
    }

    # The per-user disabled set, or with -PerLicense the same plans per held licence (070 reads that
    # map since PR #326).
    function script:Get-FcDisabledSet {
        param([string[]]$Skus, [hashtable]$Off, [switch]$PerLicense)
        $plans = @{}; $parts = @{}; $names = [System.Collections.Generic.List[string]]::new()
        foreach ($s in $Skus) {
            $plans[$s] = @(foreach ($n in @($script:fcCarried[$s])) { if ($n) { [PSCustomObject]@{ ServicePlanId = $n; ServicePlanName = $n } } })
            $parts[$s] = $s
            foreach ($n in @($script:fcCarried[$s])) { if ($n) { $names.Add($n) } }
        }
        $map = & $script:fcSku { param($N, $S) Get-LoaPlanNameToStringIdMap -ServicePlanNames $N -SuiteIncludes $S } $names.ToArray() $script:fcSkuData.SuiteIncludes
        $assigned = @(foreach ($s in $Skus) { @{ skuId = $s; disabledPlans = @(if ($Off.ContainsKey($s)) { $Off[$s] }) } })
        if ($PerLicense) {
            return (& $script:fcSku { param($A, $P, $M, $I, $S) Get-LoaUserLicenseOffTokenMap -AssignedLicenses $A -SkuIdToServicePlans $P -PlanNameToStringId $M -SkuIdToPartNumber $I -SuiteIncludes $S } $assigned $plans $map $parts $script:fcSkuData.SuiteIncludes)
        }
        $set = & $script:fcSku { param($A, $P, $M, $I, $S) Get-LoaUserDisabledPlanSet -AssignedLicenses $A -SkuIdToServicePlans $P -PlanNameToStringId $M -SkuIdToPartNumber $I -SuiteIncludes $S } $assigned $plans $map $parts $script:fcSkuData.SuiteIncludes
        return , $set
    }

    function script:New-FcCtx {
        param([string[]]$Skus, [hashtable]$Off = @{}, [hashtable]$Traits = @{})
        $set = Get-FcDisabledSet -Skus $Skus -Off $Off
        $ctx = [UserContext]::new()
        $ctx.HoldEvidenceState = 'Affirmative'; $ctx.HoldEvidenceKinds = [string[]]@('LitigationHold')   # a set hold flag means a measured litigation hold
        $base = @{
            UPN = $script:fcUpn; IsLicensed = $true; IsAccountEnabled = $true; SignInDataLoaded = $true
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
        $byLicense = Get-FcDisabledSet -Skus $Skus -Off $Off -PerLicense
        $offEntry = $null
        if ($byLicense.Count -gt 0) { $offEntry = $byLicense }
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:fcSkuData.SuiteIncludes -DisabledPlans $set -LicenseOffTokens $offEntry
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        return @{ Ctx = $ctx; Set = $set }
    }

    # With -Only, that one scenario runs alone with the earlier claims -Prior hands it, for claim
    # shapes a full run does not produce on these stacks.
    function script:Invoke-FcSeat {
        param([string[]]$Skus, [hashtable]$Off = @{}, [hashtable]$Traits = @{}, [hashtable]$TenantOverrides = @{},
              [string]$Only, [object[]]$Prior = @())
        $built = New-FcCtx -Skus $Skus -Off $Off -Traits $Traits
        $byLicense = Get-FcDisabledSet -Skus $Skus -Off $Off -PerLicense
        $map = @{}
        if ($built.Set.Count -gt 0) { $map[$script:fcUpn] = $built.Set }
        $tenant = @{
            SkuData = $script:fcSkuData; TenantFamily = 'Enterprise'
            AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
            UserDisabledPlansMap = $map; ExoConnected = $true; CaDataLoaded = $true; ManagedDevicesLoaded = $true
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }; E1ToBasicEligible = $true; E3ToBpEligible = $true; AppsEntToBizEligible = $true
            BusinessFamilyConsumed = 0; Lookups = @{ Activations = @{} }; UserLicenseOffTokensMap = @{}
        }
        if ($byLicense.Count -gt 0) { $tenant.UserLicenseOffTokensMap[$script:fcUpn] = $byLicense }
        foreach ($k in $TenantOverrides.Keys) { $tenant[$k] = $TenantOverrides[$k] }
        if ($Only) {
            $def = @($script:fcScenarios | Where-Object { $_.Tag -eq $Only })[0]
            # Not $prior: PowerShell names are case-insensitive, so it would overwrite -Prior.
            $priorMap = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($p in $Prior) {
                if (-not $priorMap.ContainsKey($p.Tag)) { $priorMap[$p.Tag] = [System.Collections.Generic.List[Recommendation]]::new() }
                $priorMap[$p.Tag].Add($p)
            }
            # The engine stamps the tag on what a scenario returns; alone, this does.
            $recs = @(& $def.Evaluate $built.Ctx $priorMap $tenant | Where-Object { $_ } | ForEach-Object { if (-not $_.Tag) { $_.Tag = $Only }; $_ })
            return @{ Recs = $recs; Set = $built.Set; Ctx = $built.Ctx }
        }
        $recs = @(Invoke-Scenarios -Scenarios $script:fcScenarios -Context $built.Ctx -TenantContext $tenant)
        return @{ Recs = $recs; Set = $built.Set; Ctx = $built.Ctx }
    }
    function script:Get-FcRec { param($Seat, [string]$Tag) return @($Seat.Recs | Where-Object { $_.Tag -eq $Tag }) }

    # Trait values, as tools/SeatSweep.Grid.psd1 spells them.
    $script:fcActive = @{ TeamsTotal = 80; TeamsChatMsg = 40; EmailSend = 100; EmailReceive = 400; EmailRead = 200; EmailTotal = 500; ODTotal = 50; SPTotal = 50
                          HasAnyActivity = $true; UsesDesktop = $true; UsesWeb = $true; TeamsUsesDesktop = $true }
    $script:fcDisabledHold = @{ IsAccountEnabled = $false; IsLitigationHold = $true }
    $script:fcDisabledSharedArchive = @{ IsAccountEnabled = $false; IsSharedMailbox = $true; MailboxType = 'SharedMailbox'; LastSignIn = ''; DaysSinceSignIn = ''
                                         EmailReceive = 300; EmailTotal = 300; HasAnyActivity = $true; HasArchiveMailbox = $true; ArchiveStatus = 'Active' }
    $script:fcRoomHold = @{ IsRoomOrEquipment = $true; MailboxType = 'RoomMailbox'; LastSignIn = ''; DaysSinceSignIn = ''; IsLitigationHold = $true }
}

Describe 'Frontline compliance archive -- the catalogue carries the archive Microsoft lists, on every row it has (Learn, read 2026-10-03)' {
    BeforeAll {
        # Parsed from the JSON SOURCE, as the BF-135 block in Helpers.Tests.ps1 does, so a loader
        # change cannot mask a catalogue regression.
        $doc = (Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'data\M365SkuData.json') -Raw) | ConvertFrom-Json
        $script:fcRows = @{}
        foreach ($p in $doc.suiteIncludes.PSObject.Properties) { $script:fcRows[$p.Name] = @($p.Value) }
        $script:fcNames = @{}
        foreach ($p in $doc.skuFriendlyNames.PSObject.Properties) { $script:fcNames[$p.Name] = [string]$p.Value }
        # Every product the reference lists with an Exchange Online Archiving plan
        # (EXCHANGE_S_ARCHIVE_ADDON 176a09a6-7ec5-4039-ac02-b2791c6ba793, or EXCHANGE_S_ARCHIVE for
        # Exchange Server), by its String ID -- eleven on the page updated 2026-09-29, read
        # 2026-10-03. Exchange Online (Plan 2) and the suites carrying it are not here: their
        # archive rides on the Plan 2 mailbox plan, and their rows carry the token by that route.
        $script:fcLearnArchive = @(
            'EXCHANGEARCHIVE_ADDON', 'EXCHANGEARCHIVE', 'SPB',
            'Microsoft_365_ Business_ Premium_(no Teams)', 'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)',
            'Office_365_w/o_Teams_Bundle_Business_Premium',
            'SPE_F5_COMP', 'SPE_F5_COMP_AR_USGOV_GCCHIGH', 'SPE_F5_COMP_GCC', 'SPE_F5_SECCOMP', 'M365_SECURITY_COMPLIANCE_FOR_FLW'
        )
    }
    It 'every catalogue row for a product Microsoft lists with Exchange Online Archiving carries the archive token' {
        $withRow = @($script:fcLearnArchive | Where-Object { $script:fcRows.ContainsKey($_) })
        @($withRow | Sort-Object) | Should -Be @(@('M365_SECURITY_COMPLIANCE_FOR_FLW', 'Microsoft_365_ Business_ Premium_(no Teams)', 'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)', 'Office_365_w/o_Teams_Bundle_Business_Premium', 'SPB', 'SPE_F5_COMP', 'SPE_F5_SECCOMP') | Sort-Object) `
            -Because 'non-vacuity: Business Premium, its two no-Teams spellings Microsoft uses, Business Premium Donation (a row since 2026-10-03, equal to SPB''s) and the three frontline compliance add-ons have rows'
        foreach ($s in $withRow) { $script:fcRows[$s] | Should -Contain 'EXCHANGE_ARCHIVE' -Because "$s carries Exchange Online Archiving" }
    }
    It 'the three frontline compliance add-ons carry it; the security-only F5 add-on and Microsoft 365 E5 Compliance, listed without it, do not' {
        foreach ($s in $script:fcAddOns) { $script:fcRows[$s] | Should -Contain 'EXCHANGE_ARCHIVE' -Because $s }
        # Both are on the reference with no archive plan: the token is never spread to a sibling.
        foreach ($s in @('SPE_F5_SEC', 'INFORMATION_PROTECTION_COMPLIANCE')) {
            $script:fcRows.ContainsKey($s) | Should -BeTrue -Because "non-vacuity: $s has a row"
            $script:fcRows[$s] | Should -Not -Contain 'EXCHANGE_ARCHIVE' -Because "Microsoft lists no archive plan for $s"
        }
    }
    It 'the government spellings of F5 Compliance stay rowless, by decision' {
        # Microsoft lists the archive plan on the GCC and GCC High spellings (not on the DoD one),
        # but a row is a claim about the WHOLE bundle: a row holding the archive alone would turn
        # an unknown bundle -- which blocks a downgrade and accuses nothing -- into one known to hold
        # nothing else. The catalogue names more than a hundred US-government spellings and carries a
        # row or a price for none of them, so the two stay as their family is. Revisit this pin
        # together with a full row for each, never with the archive token alone.
        foreach ($s in @('SPE_F5_COMP_GCC', 'SPE_F5_COMP_AR_USGOV_GCCHIGH', 'SPE_F5_COMP_AR_D_USGOV_DOD')) {
            $script:fcNames.ContainsKey($s) | Should -BeTrue -Because "non-vacuity: $s is a catalogue spelling"
            $script:fcRows.ContainsKey($s) | Should -BeFalse -Because "$s stays rowless"
        }
        'SPE_F5_COMP_AR_D_USGOV_DOD' | Should -Not -BeIn $script:fcLearnArchive -Because 'the DoD spelling is listed without the archive plan'
        @($script:fcRows.Keys | Where-Object { $_ -match '(?i)(GCC|USGOV|_DOD$)' }) | Should -BeNullOrEmpty -Because 'no US-government spelling has a row'
    }
}

Describe 'Frontline compliance archive -- an archive plan is not a mailbox' {
    It 'each add-on''s row carries the archive, and none of the three reads as a mailbox license' {
        foreach ($s in $script:fcAddOns) {
            @($script:fcSkuData.SuiteIncludes[$s]) | Should -Contain 'EXCHANGE_ARCHIVE' -Because "non-vacuity: $s carries the token the guard skips"
            Test-SkuGrantsMailbox -Sku $s -SkuData $script:fcSkuData | Should -BeFalse -Because "$s carries no mailbox plan"
            Get-SkuMailboxGrant -Sku $s -SkuData $script:fcSkuData | Should -Be 'No' -Because "$s's bundle is enumerated and holds no mailbox plan"
        }
    }
    It 'CONTROL: the archive token is skipped, not the row -- a mailbox plan beside it still grants one, and the archiving add-on''s part number still does' {
        Test-SkuGrantsMailbox -Sku 'SPB' -SkuData $script:fcSkuData | Should -BeTrue -Because 'Business Premium carries Exchange Online (Plan 1) beside the archive'
        Test-SkuGrantsMailbox -Sku 'EXCHANGEENTERPRISE' -SkuData $script:fcSkuData | Should -BeTrue -Because 'its row is the archive alone, and its part number answers first'
        Test-SkuGrantsMailbox -Sku 'EXCHANGEARCHIVE_ADDON' -SkuData $script:fcSkuData | Should -BeTrue -Because 'the add-on part numbers read true deliberately (the cross-premises shape)'
        $synthetic = @{ SuiteIncludes = @{ 'ZZ_ARCHIVE_ONLY' = @('EXCHANGE_ARCHIVE'); 'ZZ_ARCHIVE_AND_P1' = @('EXCHANGE_ARCHIVE', 'EXCHANGESTANDARD') } }
        Test-SkuGrantsMailbox -Sku 'ZZ_ARCHIVE_ONLY' -SkuData $synthetic | Should -BeFalse
        Test-SkuGrantsMailbox -Sku 'ZZ_ARCHIVE_AND_P1' -SkuData $synthetic | Should -BeTrue
    }
    It 'Microsoft 365 F1 beside F5 Compliance: the archive token in the plan set is no mailbox evidence' {
        $noMbx = @{ MailboxType = ''; MailboxLocation = 'None'; HasExchangeEntitlement = $false; MailboxSizeMB = $null }
        $f5 = (New-FcCtx -Skus @('M365_F1', 'SPE_F5_COMP') -Traits $noMbx).Ctx
        $f5.EffectiveSkuSet.Contains('EXCHANGE_ARCHIVE') | Should -BeTrue -Because 'non-vacuity: the token reached the plan set'
        Test-HasMailboxEvidence -Ctx $f5 | Should -BeFalse -Because 'neither license provides a mailbox'
        # CONTROL: the archiving add-on held as a part number keeps its deliberate reading.
        $addOn = (New-FcCtx -Skus @('M365_F1', 'EXCHANGEARCHIVE_ADDON') -Traits $noMbx).Ctx
        Test-HasMailboxEvidence -Ctx $addOn | Should -BeTrue
    }
}

Describe 'Frontline compliance archive -- 070 puts the archiving add-on forward beside an add-on that already carries the archive' {
    BeforeAll {
        $script:fc070 = @{}
        foreach ($s in $script:fcAddOns) {
            $script:fc070[$s] = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', $s, 'EXCHANGEARCHIVE_ADDON') -Traits $script:fcActive) 'DUPLICATE'
        }
        $script:fc070None = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'EXCHANGEARCHIVE_ADDON') -Traits $script:fcActive) 'DUPLICATE'
        $script:fc070AddonOff = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP', 'EXCHANGEARCHIVE_ADDON') -Off @{ EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') } -Traits $script:fcActive) 'DUPLICATE'
        # The mirror, read through PR #326's per-licence map: the add-on's OWN archive plan switched
        # off beside a live archiving add-on, which is then the archive's only live copy.
        $script:fc070OwnOff = @{}
        foreach ($s in $script:fcAddOns) {
            $script:fc070OwnOff[$s] = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', $s, 'EXCHANGEARCHIVE_ADDON') -Off @{ $s = @('EXCHANGE_S_ARCHIVE_ADDON') } -Traits $script:fcActive) 'DUPLICATE'
        }
    }
    It 'each add-on beside the archiving add-on: the add-on''s own archive covers it, put forward at the add-on''s price' {
        foreach ($s in $script:fcAddOns) {
            $r = $script:fc070[$s]
            $r.Count | Should -Be 1 -Because $s
            @($r[0].Metadata.FlaggedSkus) | Should -Be @('EXCHANGEARCHIVE_ADDON') -Because "$s is kept"
            $r[0].Savings | Should -Be (31.2d) -Because 'the add-on at 2.60 a month'
            $r[0].Confidence | Should -Be 'High'
            $r[0].Text | Should -Match ([regex]::Escape("Exchange Online Archiving for Exchange Online (included in $(Resolve-SkuFriendlyName $s))"))
        }
    }
    It 'CONTROL: Microsoft 365 F3 beside the archiving add-on alone raises no duplicate' {
        $script:fc070None.Count | Should -Be 0
    }
    It 'the archiving add-on switched off beside a live F5 Compliance archive is still the one put forward' {
        $script:fc070AddonOff.Count | Should -Be 1
        @($script:fc070AddonOff[0].Metadata.FlaggedSkus) | Should -Be @('EXCHANGEARCHIVE_ADDON')
        $script:fc070AddonOff[0].Savings | Should -Be (31.2d)
    }
    It 'the mirror: the add-on''s own archive plan switched off beside a live archiving add-on -- put forward at review, that plan to be switched back on first' {
        foreach ($s in $script:fcAddOns) {
            $r = $script:fc070OwnOff[$s]
            $r.Count | Should -Be 1 -Because $s
            @($r[0].Metadata.FlaggedSkus) | Should -Be @('EXCHANGEARCHIVE_ADDON') -Because $s
            $r[0].Confidence | Should -Be 'Review' -Because "the archiving add-on is the only live archive until $s's plan is back on"
            $r[0].Savings | Should -Be (31.2d)
            $r[0].Text | Should -Match ([regex]::Escape("included in $(Resolve-SkuFriendlyName $s), whose Exchange Online Archiving plan is switched off for this user)"))
            $r[0].Text | Should -Match 'Switch that plan back on before removing Exchange Online Archiving for Exchange Online, which provides the service until then\.'
        }
    }
}

Describe 'Frontline compliance archive -- 160 keeps the F1 or F3 base a kept frontline compliance add-on is licensed on' {
    # The add-ons are licensed on top of Microsoft 365 F1 or F3 (Product Terms, License Prerequisites:
    # "Microsoft 365 F1/F3; Office 365 F3 and Enterprise Mobility + Security E3 (K)"). Since #337 the
    # supply oracle pairs a kept add-on with the Exchange Online Plan 1 or Kiosk plan it sits on, so
    # an F3 (its Kiosk plan) is kept as that base and named there. This rule only adds the licensing
    # base when no F1 or F3 stays: an F1 beside a standalone Plan 1 or Kiosk plan that the add-on
    # pairs with. Without it the room kept the add-on and booked the F1 it is licensed on.
    BeforeAll {
        $script:fcRoomAux = @{ IsRoomOrEquipment = $true; MailboxType = 'RoomMailbox'; LastSignIn = ''; DaysSinceSignIn = ''; AutoExpandingArchive = $true; IsAccountEnabled = $false }
        $script:fcF3Annual = [math]::Round([decimal](Get-SkuMonthlyPrice 'SPE_F1') * 12, 2)
        $script:fcF1Annual = [math]::Round([decimal](Get-SkuMonthlyPrice 'M365_F1') * 12, 2)
    }

    It 'an F1 beside the Plan 1 the add-on pairs with is kept too and named; nothing is booked (hold and blocked room)' {
        foreach ($traits in @($script:fcRoomHold, $script:fcRoomAux)) {
            $r = Get-FcRec (Invoke-FcSeat -Skus @('M365_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Traits $traits) 'ROOM_EQUIPMENT'
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be 0
            $r[0].Text | Should -Match 'The held Microsoft 365 F1 is kept too, because the Microsoft 365 F5 Compliance Add-on is licensed as an add-on to Microsoft 365 F1 or F3\.'
            $r[0].Text | Should -Match 'which the held Exchange Online \(Plan 1\) carries\.' -Because 'the pairing names the Exchange base; this rule names the licensing base'
        }
    }

    It 'every F1 spelling beside an Exchange Online base counts: <_>' -ForEach @('M365_F1', 'Microsoft_365_F1_EEA_(no_Teams)') {
        foreach ($base in @('EXCHANGESTANDARD', 'EXCHANGEDESKLESS')) {
            $r = Get-FcRec (Invoke-FcSeat -Skus @($_, $base, 'SPE_F5_COMP') -Traits $script:fcRoomAux) 'ROOM_EQUIPMENT'
            $r.Count | Should -Be 1 -Because $base
            $r[0].Savings | Should -Be 0 -Because $base
            $r[0].Text | Should -Match ([regex]::Escape("The held $(Resolve-SkuFriendlyName $_) is kept too")) -Because $base
        }
    }

    It 'CONTROL: the same F1 beside Plan 1 is booked when nothing it licenses is kept -- F5 Security carries no archive' {
        $script:fcF1Annual | Should -BeGreaterThan 0 -Because 'non-vacuity: F1 is priced'
        $r = Get-FcRec (Invoke-FcSeat -Skus @('M365_F1', 'EXCHANGESTANDARD', 'SPE_F5_SEC') -Traits $script:fcRoomAux) 'ROOM_EQUIPMENT'
        $r.Count | Should -Be 1
        @($r[0].Metadata.FlaggedSkus) | Should -Contain 'M365_F1'
        $r[0].Text | Should -Not -Match 'is kept too'
        # The F1's euros are in the figure: the same seat without F1 books exactly F1's year less.
        $noF1 = Get-FcRec (Invoke-FcSeat -Skus @('EXCHANGESTANDARD', 'SPE_F5_SEC') -Traits $script:fcRoomAux) 'ROOM_EQUIPMENT'
        $noF1.Count | Should -Be 1
        ([decimal]$r[0].Savings - [decimal]$noF1[0].Savings) | Should -Be $script:fcF1Annual
    }

    It 'an F3 kept as the add-on''s Kiosk base is not added a second time: <_>' -ForEach @('SPE_F5_COMP', 'SPE_F5_SECCOMP', 'M365_SECURITY_COMPLIANCE_FOR_FLW') {
        $r = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', $_) -Traits $script:fcRoomAux) 'ROOM_EQUIPMENT'
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be 0
        $r[0].Text | Should -Match ([regex]::Escape("which the held Microsoft 365 F3 carries."))
        $r[0].Text | Should -Not -Match 'is kept too' -Because 'the F3 already stays, so this rule adds no sentence'
    }

    It 'beside a Teams Rooms license on hold the F3 stays with the add-on; CONTROL: without the add-on it is booked' {
        $r = Get-FcRec (Invoke-FcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'SPE_F1', 'SPE_F5_COMP') -Traits $script:fcRoomHold) 'ROOM_EQUIPMENT'
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be 0
        $r[0].Text | Should -Not -Match 'is kept too'
        $control = Get-FcRec (Invoke-FcSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'SPE_F1') -Traits $script:fcRoomHold) 'ROOM_EQUIPMENT'
        $control.Count | Should -Be 1
        $control[0].Savings | Should -Be $script:fcF3Annual
    }

    It 'CONTROL: the same blocked room with F3 alone still books the F3 removal' {
        $script:fcF3Annual | Should -BeGreaterThan 0 -Because 'non-vacuity: F3 is priced'
        $r = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1') -Traits $script:fcRoomAux) 'ROOM_EQUIPMENT'
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be $script:fcF3Annual
        $r[0].Text | Should -Not -Match 'is kept too'
    }

    It 'F1 beside F3: one base is enough -- the F3 the add-on pairs with stays and F1 stays a removal candidate' {
        # In a full run 070 puts F1 forward as covered by F3 first, so 160 never sees it (the
        # chained CONTROL below); 160 alone shows that this rule does not add F1 beside the kept F3.
        $r = Get-FcRec (Invoke-FcSeat -Skus @('M365_F1', 'SPE_F1', 'SPE_F5_COMP') -Traits $script:fcRoomAux -Only 'ROOM_EQUIPMENT') 'ROOM_EQUIPMENT'
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be $script:fcF1Annual
        @($r[0].Metadata.FlaggedSkus) | Should -Be @('M365_F1')
        $r[0].Text | Should -Not -Match 'is kept too'
        # CONTROL, chained: 070 books F1 first and 160 keeps F3 with nothing left to book.
        $seat = Invoke-FcSeat -Skus @('M365_F1', 'SPE_F1', 'SPE_F5_COMP') -Traits $script:fcRoomAux
        @((Get-FcRec $seat 'DUPLICATE').Metadata.FlaggedSkus) | Should -Be @('M365_F1')
        (Get-FcRec $seat 'ROOM_EQUIPMENT')[0].Savings | Should -Be 0
    }

    It 'CONTROL: an add-on that is not kept leaves the base a removal candidate -- F1 with no Exchange base, and a held Exchange Online (Plan 2) supplying the hold' {
        $alone = Get-FcRec (Invoke-FcSeat -Skus @('M365_F1', 'SPE_F5_COMP') -Traits $script:fcRoomAux) 'ROOM_EQUIPMENT'
        $alone.Count | Should -Be 1
        @($alone[0].Metadata.FlaggedSkus) | Should -Contain 'M365_F1' -Because 'the add-on pairs with no Exchange plan, so nothing is kept (#337)'
        $alone[0].Savings | Should -Be ([math]::Round(([decimal](Get-SkuMonthlyPrice 'M365_F1') + [decimal](Get-SkuMonthlyPrice 'SPE_F5_COMP')) * 12, 2)) -Because 'both are booked, F1 included'
        $alone[0].Text | Should -Not -Match 'is kept too'
        $plan2 = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP', 'EXCHANGEENTERPRISE') -Traits $script:fcRoomAux) 'ROOM_EQUIPMENT'
        $plan2.Count | Should -Be 1
        $plan2[0].Text | Should -Not -Match 'is kept too'
        $plan2[0].Savings | Should -Be ([math]::Round(([decimal](Get-SkuMonthlyPrice 'SPE_F1') + [decimal](Get-SkuMonthlyPrice 'SPE_F5_COMP')) * 12, 2))
    }

    It 'CONTROL: Office 365 F3 is not read as the base -- the add-ons are licensed on Microsoft 365 F1 or F3' {
        # Product Terms, License Prerequisites (read 2026-10-03): "Microsoft 365 F1/F3; Office 365 F3
        # and Enterprise Mobility + Security E3 (K)" -- Office 365 F3 alone does not qualify.
        $r = Get-FcRec (Invoke-FcSeat -Skus @('DESKLESSPACK', 'SPE_F5_COMP') -Traits $script:fcRoomAux) 'ROOM_EQUIPMENT'
        $r.Count | Should -Be 1
        $r[0].Text | Should -Not -Match 'is kept too'
    }
}
Describe 'Frontline compliance archive -- the cards that read the archive token see F5 Compliance''s' {
    BeforeAll {
        $script:fcF5Off = @{ SPE_F5_COMP = @('EXCHANGE_S_ARCHIVE_ADDON') }
        $script:fc160 = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP') -Traits $script:fcRoomHold) 'ROOM_EQUIPMENT'
        $script:fc160Off = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP') -Off $script:fcF5Off -Traits $script:fcRoomHold) 'ROOM_EQUIPMENT'
        $script:fc160Sec = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_SEC') -Traits $script:fcRoomHold) 'ROOM_EQUIPMENT'
        $script:fc010Shared = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP') -Traits $script:fcDisabledSharedArchive) 'DISABLED_SHARED_MAILBOX'
        $script:fc010SharedOff = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP') -Off $script:fcF5Off -Traits $script:fcDisabledSharedArchive) 'DISABLED_SHARED_MAILBOX'
        $script:fc010Hold = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Traits $script:fcDisabledHold) 'INACTIVE_HOLD'
        $script:fc010HoldNoF5 = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD') -Traits $script:fcDisabledHold) 'INACTIVE_HOLD'
        $nearQuota = @{ Mailbox = @{ 'User Principal Name' = $script:fcUpn }; Email = @{ 'User Principal Name' = $script:fcUpn }; EmailIntensity = 'Low'
                        HasTeamsEntitlement = $false; UsesWeb = $true; M365App = $true; EmailSend = 20; EmailReceive = 80; EmailTotal = 100; HasAnyActivity = $true; MailboxSizeMB = 95000 }
        $script:fc170 = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Traits $nearQuota) 'MAILBOX_STORAGE'
        $script:fc170NoF5 = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD') -Traits $nearQuota) 'MAILBOX_STORAGE'
    }
    It '160: a room on hold keeps F5 Compliance as the license its hold relies on -- with the F3 its archive sits on; the security-only F5 add-on is not kept' {
        # 2026-10-03 (the archive add-on beside its base): F5 Compliance carries the archive and no
        # mailbox plan, so it licenses the hold only beside an Exchange Online plan -- F3's Kiosk
        # here -- and 160 keeps the two together and names the plan it sits on.
        $script:fc160.Count | Should -Be 1
        $script:fc160[0].Text | Should -Match 'The held Microsoft 365 F3; Microsoft 365 F5 Compliance Add-on is not counted as a removal candidate here\. The litigation hold on this mailbox requires a qualifying Exchange Online license, and nothing else on this account supplies one\.'
        $script:fc160[0].Text | Should -Match 'Microsoft 365 F5 Compliance Add-on licenses the litigation hold only together with an Exchange Online plan, which the held Microsoft 365 F3 carries\.'
        $script:fc160Sec.Count | Should -Be 1
        $script:fc160Sec[0].Text | Should -Not -Match 'is not counted as a removal candidate here' -Because 'CONTROL: Microsoft 365 F5 Security carries no archive, so it supplies no hold'
    }
    It '160: with F5 Compliance''s archive switched off, the card says switching it back on licenses the hold' {
        $script:fc160Off.Count | Should -Be 1
        $script:fc160Off[0].Text | Should -Match 'The held Microsoft 365 F5 Compliance Add-on has its archive plan switched off for this account, and switching it back on is what licenses the litigation hold\.'
        $script:fc160Off[0].Savings | Should -Be $script:fc160[0].Savings
        $script:fc160Off[0].Text | Should -Not -Match 'is kept too' -Because 'the F3 the add-on pairs with stays, plan on or off, so this rule adds no sentence'
    }
    It '010: a disabled shared mailbox with an archive names F5 Compliance as licensing it, and names it switched off when it is' {
        $script:fc010Shared.Count | Should -Be 1
        $script:fc010Shared[0].Text | Should -Match 'The Microsoft 365 F5 Compliance Add-on it holds licenses that archive\. Keeping that license keeps the archive\.'
        $script:fc010Shared[0].Text | Should -Not -Match 'Removing the license will disable the archive'
        $script:fc010SharedOff.Count | Should -Be 1
        $script:fc010SharedOff[0].Text | Should -Match 'The held Microsoft 365 F5 Compliance Add-on has its archive plan switched off for this account\.'
        $script:fc010SharedOff[0].Text | Should -Not -Match 'it holds licenses that archive'
        $script:fc010Shared[0].Savings | Should -Be 0
    }
    It '010: the cheaper archive option is compared against the mailbox license it replaces as well as the add-on, and names both' -ForEach @(
        @{ Base = 'SPE_F1'; AddOn = 'SPE_F5_COMP' }
        @{ Base = 'SPE_F1'; AddOn = 'M365_SECURITY_COMPLIANCE_FOR_FLW' }
        @{ Base = 'SPE_F1'; AddOn = 'EXCHANGEARCHIVE_ADDON' }
    ) {
        # The options are mailbox plans carrying the archive, so they replace the F3 mailbox too.
        # Figures come from the price list, so a price change moves both sides of the assertion.
        $p = { param($s) [decimal](Get-SkuMonthlyPrice $s) }
        $cheapest = [math]::Min((& $p 'EXCHANGEENTERPRISE'), (& $p 'EXCHANGESTANDARD') + (& $p 'EXCHANGEARCHIVE_ADDON'))
        $delta = (& $p $Base) + (& $p $AddOn) - $cheapest
        $delta | Should -BeGreaterOrEqual ([decimal]1.00) -Because 'non-vacuity: the option clears the floor once the mailbox license is counted'
        $r = Get-FcRec (Invoke-FcSeat -Skus @($Base, $AddOn) -Traits $script:fcDisabledSharedArchive) 'DISABLED_SHARED_MAILBOX'
        $r.Count | Should -Be 1
        $r[0].Text | Should -Match ([regex]::Escape("which would cost about $([char]0x20AC)$($delta.ToString('N2', [cultureinfo]::InvariantCulture))/mo less than the $(Resolve-SkuFriendlyName $Base) and $(Resolve-SkuFriendlyName $AddOn) it holds."))
        $r[0].Savings | Should -Be 0
    }

    It '010: with the archiving add-on itself held, the Plan 1 option keeps it -- never a second add-on bought beside it' {
        $p = { param($s) [decimal](Get-SkuMonthlyPrice $s) }
        $p1 = & $p 'EXCHANGESTANDARD'; $eoa = & $p 'EXCHANGE_ARCHIVE'
        ($p1 + $eoa) | Should -BeLessThan (& $p 'EXCHANGEENTERPRISE') -Because 'non-vacuity: the Plan 1 option is the cheaper one named'
        $delta = (& $p 'SPE_F1') + (& $p 'EXCHANGEARCHIVE_ADDON') - ($p1 + $eoa)
        $r = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'EXCHANGEARCHIVE_ADDON') -Traits $script:fcDisabledSharedArchive) 'DISABLED_SHARED_MAILBOX'
        $r.Count | Should -Be 1
        $r[0].Text | Should -Match ([regex]::Escape("Consider Exchange Online Plan 1 beside the $(Resolve-SkuFriendlyName 'EXCHANGEARCHIVE_ADDON') it already holds ($([char]0x20AC)$($p1.ToString('N2', [cultureinfo]::InvariantCulture)) + $([char]0x20AC)$($eoa.ToString('N2', [cultureinfo]::InvariantCulture)) = $([char]0x20AC)$(($p1 + $eoa).ToString('N2', [cultureinfo]::InvariantCulture))/mo combined), which would cost about $([char]0x20AC)$($delta.ToString('N2', [cultureinfo]::InvariantCulture))/mo less than the $(Resolve-SkuFriendlyName 'SPE_F1') and $(Resolve-SkuFriendlyName 'EXCHANGEARCHIVE_ADDON') it holds."))
        $r[0].Text | Should -Not -Match 'Plan 1 \+ Archiving add-on'
        $r[0].Savings | Should -Be 0
    }

    It '010 CONTROL: an archiving add-on whose own archive plan is switched off is not one the option keeps -- the purchase label stays' {
        # F5 Compliance keeps the archive live, so the per-user set reads it on; the add-on's own
        # plan is read per licence.
        $r = Get-FcRec (Invoke-FcSeat -Skus @('EXCHANGESTANDARD', 'SPE_F5_COMP', 'EXCHANGEARCHIVE_ADDON') -Off @{ EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') } -Traits $script:fcDisabledSharedArchive) 'DISABLED_SHARED_MAILBOX'
        $r.Count | Should -Be 1
        $r[0].Text | Should -Match 'Consider Exchange Online Plan 1 \+ Archiving add-on \(' -Because 'non-vacuity: the Plan 1 option is named'
        $r[0].Text | Should -Not -Match 'it already holds'
    }

    It '010 CONTROL: the EXCHANGE_ARCHIVE spelling is not read as the add-on the option keeps' {
        # Test-SkuIsArchiveAddOn reads EXCHANGE_ARCHIVE as no archive add-on, so the comparison
        # leaves out the mailbox licence; the label stays the purchase one rather than pairing
        # "already holds" with that figure.
        $r = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP', 'EXCHANGE_ARCHIVE') -Traits $script:fcDisabledSharedArchive) 'DISABLED_SHARED_MAILBOX'
        $r.Count | Should -Be 1
        $r[0].Text | Should -Match 'Consider Exchange Online Plan 1 \+ Archiving add-on \(' -Because 'non-vacuity: the Plan 1 option is named'
        $r[0].Text | Should -Not -Match 'it already holds'
    }

    It '010 CONTROL: F5 Compliance licenses the archive but is not the archiving add-on, so the Plan 1 option still prices the add-on to buy' -ForEach @(
        @{ AddOn = 'SPE_F5_COMP' }
        @{ AddOn = 'M365_SECURITY_COMPLIANCE_FOR_FLW' }
    ) {
        $r = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', $AddOn) -Traits $script:fcDisabledSharedArchive) 'DISABLED_SHARED_MAILBOX'
        $r.Count | Should -Be 1
        $r[0].Text | Should -Match 'Consider Exchange Online Plan 1 \+ Archiving add-on \(' -Because 'non-vacuity: the Plan 1 option is named'
        $r[0].Text | Should -Not -Match 'it already holds'
    }

    It '010 CONTROL: where a held mailbox plan already licenses the archive, the comparison stays on the licensing set -- the F3 beside it is not added' {
        $p = { param($s) [decimal](Get-SkuMonthlyPrice $s) }
        $cheapest = [math]::Min((& $p 'EXCHANGEENTERPRISE'), (& $p 'EXCHANGESTANDARD') + (& $p 'EXCHANGEARCHIVE_ADDON'))
        $delta = (& $p 'EXCHANGESTANDARD') + (& $p 'SPE_F5_COMP') - $cheapest
        $r = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Traits $script:fcDisabledSharedArchive) 'DISABLED_SHARED_MAILBOX'
        $r.Count | Should -Be 1
        $r[0].Text | Should -Match ([regex]::Escape("which would cost about $([char]0x20AC)$($delta.ToString('N2', [cultureinfo]::InvariantCulture))/mo less than the licenses it holds."))
    }

    It '010: Exchange Online (Plan 1) beside F5 Compliance supports Inactive Mailbox conversion, at High' {
        $script:fc010HoldNoF5.Count | Should -Be 1
        $script:fc010HoldNoF5[0].Confidence | Should -Be 'Review' -Because 'CONTROL: Plan 1 alone does not support the conversion'
        $script:fc010Hold.Count | Should -Be 1
        $script:fc010Hold[0].Confidence | Should -Be 'High'
        $script:fc010Hold[0].Text | Should -Match "This account's licensing includes Exchange Online Plan 1 with Exchange Online Archiving, which together support Litigation Hold and Inactive Mailbox conversion\."
        $script:fc010Hold[0].Savings | Should -Be ($script:fc010HoldNoF5[0].Savings + [decimal](Get-SkuMonthlyPrice 'SPE_F5_COMP') * 12) -Because 'the figure is the account cost either way'
    }
    It '170: a Plan 1 mailbox near its limit beside F5 Compliance is told to enable the archive it holds, not to add one' {
        $script:fc170.Count | Should -Be 1
        $script:fc170[0].Text | Should -Match 'Enabling the included archive \(already bundled with the held license\) and moving older data there or upgrading to Plan 2'
        $script:fc170[0].Text | Should -Not -Match 'Adding Exchange Online Archiving'
        $script:fc170NoF5.Count | Should -Be 1
        $script:fc170NoF5[0].Text | Should -Match 'Adding Exchange Online Archiving or upgrading to Plan 2' -Because 'CONTROL: without F5 Compliance there is no archive to enable'
    }
}

Describe 'Frontline compliance archive -- 070 claims nothing between F5 Compliance and the Purview Suite for frontline workers' {
    It 'F5 Compliance beside the Purview Suite FLW: no duplicate is put forward (2026-10-13; the v0.9.230 known limit 2, closed; 2026-10-14 the FLW suite is F5 Compliance renamed, one product under two part numbers, and the FLW part number has no price row)' {
        # Until 2026-10-13 the Purview Suite (FLW)'s row was a subset of F5 Compliance's and 070 booked
        # the suite as "included in" the add-on, 72.00 a year, on the catalogue rows alone. Learn's
        # "Product names and service plan identifiers for licensing" has no Purview Suite (FLW) row,
        # and no Microsoft page names it as F5 Compliance under a new name, so the audit cannot say
        # that either includes the other. The (FLW) suite is a partial-row licence now
        # (M365SkuData.json partialSuiteRows): only a parent row that names it or its coverage alias
        # covers it, and F5 Compliance's row names neither (tests/PurviewSuiteCoverage.Tests.ps1).
        $r = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP', 'PURVIEW_SUITE_FLW') -Traits $script:fcActive) 'DUPLICATE'
        $r.Count | Should -Be 0
    }
    It 'CONTROL: F5 Compliance beside F5 Security + Compliance is still put forward -- the bigger add-on''s row names it' {
        $r = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_SECCOMP', 'SPE_F5_COMP') -Traits $script:fcActive) 'DUPLICATE'
        $r.Count | Should -Be 1
        @($r[0].Metadata.FlaggedSkus) | Should -Be @('SPE_F5_COMP')
        $r[0].Savings | Should -Be (88.8d)
        $r[0].Text | Should -Match ([regex]::Escape("$(Resolve-SkuFriendlyName 'SPE_F5_COMP') (included in $(Resolve-SkuFriendlyName 'SPE_F5_SECCOMP'))"))
    }
}

Describe 'Frontline compliance archive -- 125 prices a replacement where the licence it hands back carries the archive the mailbox needs' {
    BeforeAll {
        # An invited guest in Conditional Access scope (the B2B shapes of tools/SeatSweep.Grid.psd1).
        # 090's no-Teams swap keeps F3 (11.64) and, where the archiving add-on is held, 070 puts it
        # forward as included in F5 Compliance (31.20), so 125's residual route hands back the
        # frontline add-on alone. Owner decision 2026-10-03: where the mailbox needs an archive, that
        # hand-back owes a replacement, and the whole route wins again.
        $b2b = @{ IsGuest = $true; UserType = 'Guest'; IsGuestWithLicense = $true; CaPolicies = 'Require MFA'; MatchedScopedCaPolicy = $true
                  IsB2BInvitedGuest = $true; ExternalUserState = 'Accepted' }
        $hold = $b2b + @{ IsLitigationHold = $true }
        $script:fc125Hold        = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP', 'EXCHANGEARCHIVE_ADDON') -Traits $hold) 'GUEST_REVIEW'
        $script:fc125HoldNoAddon = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP') -Traits $hold) 'GUEST_REVIEW'
        $script:fc125FlwHold     = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW') -Traits $hold) 'GUEST_REVIEW'
        $script:fc125Archive     = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP', 'EXCHANGEARCHIVE_ADDON') -Traits ($b2b + @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active' })) 'GUEST_REVIEW'
        # The other facts that mean the mailbox needs the archive, one seat each, on a guest created
        # in this tenant (not invited) in Conditional Access scope. An INVITED guest with no mail
        # activity whose only archive fact is a measured archive size reads as an idle mailbox (that
        # rule reads hold, archive and auto-expanding archive), and 125 drops its Exchange leg before
        # this rule is reached -- so that seat would pass either way.
        #
        # Each seat holds the facts UserContext.psm1 gives such a mailbox together (#329 review F3):
        # a measured archive size arrives with the archive the same Exchange sweep reports Active,
        # and a cloud archive for an on-premises mailbox arrives with no cloud mailbox at all. So
        # neither fact ever stands alone on a seat with a cloud mailbox, and a mutant dropping
        # either from the rule survives this file: equivalent on every seat a run can produce.
        #
        # THE MARGINS (#329 review F5). With 090's no-Teams claim on F3, the residual route without
        # this rule beats a whole route that prices Exchange Online Kiosk by (F3 no-Teams - Entra ID
        # P1 - Kiosk) x 12 = 0.24/yr on today's price list, whatever the add-on costs. A seat whose
        # whole route prices Kiosk therefore proves nothing about this rule (a price move of a few
        # cents flips it either way). Every seat here prices a dearer whole leg -- an archive, a hold,
        # unverified data, or a mailbox past Kiosk's 1843 MB bar -- so either route wins by about 20/yr.
        $internal = @{ IsGuest = $true; UserType = 'Guest'; IsGuestWithLicense = $true; CaPolicies = 'Require MFA'; MatchedScopedCaPolicy = $true }
        $script:fc125AutoExp  = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP') -Traits ($internal + @{ AutoExpandingArchive = $true })) 'GUEST_REVIEW'
        $script:fc125Sized    = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP') -Traits ($internal + @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 1536 })) 'GUEST_REVIEW'
        $script:fc125Unverif  = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP') -Traits $internal -TenantOverrides @{ ExoConnected = $false }) 'GUEST_REVIEW'
        # A cloud archive for an on-premises mailbox: no cloud mailbox (HasCrossPremisesArchive is
        # set only for an account with no Exchange Online mailbox record).
        $script:fc125Xprem    = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP') -Traits ($internal + @{ HasCrossPremisesArchive = $true; MailboxType = ''; MailboxLocation = 'OnPremises'; MailboxSizeMB = $null })) 'GUEST_REVIEW'
        # CONTROL: the same guest with none of those facts keeps the residual route. Its mailbox sits
        # past Kiosk's 1843 MB bar (inside Kiosk's 2 GB cap), so the whole route prices Plan 1 and
        # the margin is about 21/yr, not 0.24.
        $script:fc125IntPlain = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP') -Traits ($internal + @{ MailboxSizeMB = 1950 })) 'GUEST_REVIEW'
        # F5 Compliance with its archive plan switched off for this account: held and paid for, not
        # missing (PR #323), so it still carries the archive the hold relies on.
        $script:fc125HoldOff = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP') -Off @{ 'SPE_F5_COMP' = @('EXCHANGE_S_ARCHIVE_ADDON') } -Traits $hold) 'GUEST_REVIEW'
        # CONTROL: the same guest whose mailbox needs no archive -- handing F5 Compliance back loses
        # nothing the mailbox uses, and F3 keeps the mailbox.
        $script:fc125Plain   = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP', 'EXCHANGEARCHIVE_ADDON') -Traits ($b2b + @{ EmailSend = 100; EmailReceive = 400; EmailRead = 200; EmailTotal = 500; HasAnyActivity = $true })) 'GUEST_REVIEW'
        # CONTROL: the Purview Suite for Business carries no archive, so on a hold it owes nothing.
        $script:fc125PurHold = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'M365_PURVIEW_SUITE_BUSINESS') -Traits $hold) 'GUEST_REVIEW'
        # 2026-10-14: the Purview Suite FLW is F5 Compliance renamed and carries its archive (unpriced part number).
        $script:fc125FlwSuiteHold = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'PURVIEW_SUITE_FLW') -Traits $hold) 'GUEST_REVIEW'
        # CONTROL, Microsoft 365 F1 (calendar-only, owner ruling 2026-08-17): no licence on the seat
        # carries a mailbox, so the archive has none to attach to and the mailbox stays a separate purchase.
        $guest = @{ IsGuest = $true; UserType = 'Guest'; IsGuestWithLicense = $true }
        $script:fc125F1Plain   = Get-FcRec (Invoke-FcSeat -Skus @('M365_F1', 'SPE_F5_COMP') -Traits $guest) 'GUEST_REVIEW'
        $script:fc125F1Hold    = Get-FcRec (Invoke-FcSeat -Skus @('M365_F1', 'SPE_F5_COMP') -Traits ($guest + @{ IsLitigationHold = $true })) 'GUEST_REVIEW'
        $script:fc125F1B2bHold = Get-FcRec (Invoke-FcSeat -Skus @('M365_F1', 'SPE_F5_COMP') -Traits $hold) 'GUEST_REVIEW'
        $script:fcHandBackF5 = 'Handing back Microsoft 365 F5 Compliance Add-on while keeping'
        $script:fcWholeRoute = 'Removing every license on this account outright and replacing it with Entra ID P1'
    }
    It 'on hold: F5 Compliance is no longer handed back unreplaced -- the whole route wins, at master''s figure' {
        $script:fc125Hold.Count | Should -Be 1
        $script:fc125Hold[0].Text | Should -Not -Match $script:fcHandBackF5 -Because '070 already put the archiving add-on forward, so F5 Compliance carries the only archive left'
        $script:fc125Hold[0].Text | Should -Match $script:fcWholeRoute
        $script:fc125Hold[0].Text | Should -Match 'the mailbox is on litigation hold, so a replacement plan is priced for it'
        $script:fc125Hold[0].Savings | Should -Be (36.12d) -Because 'the whole route (78.96) less the 42.84 that 070 and 090 already put forward'
    }
    It 'on hold without the archiving add-on, and on the Security and Compliance add-on for frontline workers: the same rule' {
        $script:fc125HoldNoAddon.Count | Should -Be 1
        $script:fc125HoldNoAddon[0].Text | Should -Not -Match $script:fcHandBackF5
        $script:fc125HoldNoAddon[0].Savings | Should -Be (36.12d) -Because 'the whole route (47.76) less the 11.64 that 090 already put forward'
        $script:fc125FlwHold.Count | Should -Be 1
        $script:fc125FlwHold[0].Text | Should -Not -Match 'Handing back Microsoft 365 Security and Compliance for Firstline Workers while keeping'
        $script:fc125FlwHold[0].Savings | Should -Be (127.32d) -Because 'the whole route (138.96) less the 11.64 that 090 already put forward'
    }
    It 'with an archive, an auto-expanding archive, a measured archive or unverified Exchange data: the same rule' {
        $script:fc125Archive[0].Text | Should -Match 'the mailbox has an archive mailbox attached, so a replacement plan is priced for it'
        foreach ($r in @($script:fc125Archive, $script:fc125AutoExp, $script:fc125Sized, $script:fc125Unverif)) {
            $r.Count | Should -Be 1
            $r[0].Text | Should -Not -Match $script:fcHandBackF5
            $r[0].Text | Should -Match $script:fcWholeRoute
            $r[0].Text | Should -Not -Match 'Exchange Online Kiosk' -Because 'a mailbox that needs its archive is never replaced by Kiosk, which has none'
        }
    }
    It 'a measured archive under 50 GB: the whole route prices Exchange Online Plan 1, whose native archive holds it' {
        $p = { param($s) [decimal](Get-SkuMonthlyPrice $s) }
        $whole = [math]::Round(((& $p 'SPE_F1') + (& $p 'SPE_F5_COMP') - (& $p 'AAD_PREMIUM') - (& $p 'EXCHANGESTANDARD')) * 12, 2)
        $script:fc125Sized[0].Text | Should -Match ([regex]::Escape("+ Exchange Online Plan 1 ($([char]0x20AC)$((& $p 'EXCHANGESTANDARD').ToString('N2', [cultureinfo]::InvariantCulture))/mo) would free $([char]0x20AC)$($whole.ToString('N2', [cultureinfo]::InvariantCulture))/yr in total."))
    }
    It 'a cloud archive for an on-premises mailbox: no cloud mailbox, so no Exchange Online plan is priced -- never Kiosk on a seat with an archive' {
        # The rule's cross-premises fact cannot move this card: its Exchange leg is gated on a cloud
        # mailbox, which such an account never has. KNOWN LIMIT, not pinned here: neither route
        # prices a license for the cloud archive itself.
        $script:fc125Xprem.Count | Should -Be 1
        $script:fc125Xprem[0].Text | Should -Not -Match 'Exchange Online Kiosk'
        $script:fc125Xprem[0].Text | Should -Not -Match 'with no archive'
    }
    It 'only an archive license THIS card hands back owes the replacement -- one an earlier card already claims does not' {
        # #329 review F4. A hold, F5 Compliance (the archive) claimed by an earlier card and F3 by
        # 090: the commercial Purview Suite, which carries no archive (since 2026-10-14 the FLW suite carries
        # one, as F5 Compliance renamed), is all this card hands back, so no
        # replacement is owed and the residual route wins. A rule reading every archive license on
        # the seat would price one and hand the whole route the win (19.32 instead of 72.00).
        # LOGIC-ONLY: no full run produces this claim on this stack (since 2026-10-13 070 puts
        # neither licence forward there -- pinned above); the pin holds the scoping rule itself.
        $mk = { param([string]$Tag, [decimal]$Save, [string[]]$Skus)
            $c = [Recommendation]::new(); $c.Tag = $Tag; $c.Savings = $Save; $c.Tier = 2; $c.Confidence = 'High'
            $c.Metadata = @{ FlaggedSkus = [string[]]$Skus }; $c }
        $claims = @((& $mk 'TEAMS_UNBUNDLING' 11.64 @('SPE_F1')), (& $mk 'DUPLICATE' 88.80 @('SPE_F5_COMP')))
        $internal = @{ IsGuest = $true; UserType = 'Guest'; IsGuestWithLicense = $true; CaPolicies = 'Require MFA'; MatchedScopedCaPolicy = $true; IsLitigationHold = $true }
        $r = Get-FcRec (Invoke-FcSeat -Skus @('SPE_F1', 'SPE_F5_COMP', 'INFORMATION_PROTECTION_COMPLIANCE') -Traits $internal -Only 'GUEST_REVIEW' -Prior $claims) 'GUEST_REVIEW'
        $r.Count | Should -Be 1
        $r[0].Text | Should -Match 'Handing back Microsoft Purview Suite while keeping'
        $r[0].Savings | Should -Be ([math]::Round([decimal](Get-SkuMonthlyPrice 'INFORMATION_PROTECTION_COMPLIANCE') * 12, 2))
    }
    It 'F5 Compliance with its archive plan switched off still carries the archive the hold relies on (PR #323: held, not missing)' {
        $script:fc125HoldOff.Count | Should -Be 1
        $script:fc125HoldOff[0].Text | Should -Not -Match $script:fcHandBackF5
        $script:fc125HoldOff[0].Savings | Should -Be (36.12d)
    }
    It 'CONTROL: no archive needed -- F5 Compliance is still handed back with nothing priced' {
        $script:fc125IntPlain.Count | Should -Be 1
        $script:fc125IntPlain[0].Text | Should -Match $script:fcHandBackF5
        $script:fc125Plain.Count | Should -Be 1
        $script:fc125Plain[0].Text | Should -Match $script:fcHandBackF5
    }
    It 'CONTROL: a handed-back licence without the archive owes nothing on a hold -- the term reads the archive, not the hold' {
        $script:fc125PurHold.Count | Should -Be 1
        $script:fc125PurHold[0].Text | Should -Match 'Handing back Microsoft Purview Suite for Business while keeping'
    }
    It 'the Purview Suite FLW on a hold is read as F5 Compliance is (2026-10-14): a replacement with the archive is priced, and with the part number unpriced it costs more than the account, so nothing is booked' {
        # F5 Compliance on the same seat books 36.12 (above): the whole route less 090's claim. The FLW
        # suite carries the same archive now, so the same replacement (Entra ID P1 + Plan 1 + Exchange
        # Online Archiving) is priced; its part number has no price row, so the account reads as F3 alone
        # and the replacement costs more -- Savings 0, the licence never handed back unreplaced.
        $script:fc125FlwSuiteHold.Count | Should -Be 1
        $script:fc125FlwSuiteHold[0].Savings | Should -Be ([decimal]0)
        $script:fc125FlwSuiteHold[0].Text | Should -Not -Match 'Handing back Microsoft Purview Suite FLW while keeping' -Because 'the archive the hold relies on rides on it'
        $script:fc125FlwSuiteHold[0].Text | Should -Match 'the mailbox is on litigation hold, so a replacement plan is priced for it'
        $script:fc125FlwSuiteHold[0].Text | Should -Match 'Entra ID P1 \+ Exchange Online Plan 1 \+ Exchange Online Archiving'
        $script:fc125FlwSuiteHold[0].Text | Should -Match 'costs more than the license itself, so no saving is put forward'
    }
    It 'CONTROL: Microsoft 365 F1 beside F5 Compliance keeps its wording -- the mailbox is a separate purchase, not a replacement' {
        foreach ($r in @($script:fc125F1Plain, $script:fc125F1Hold)) {
            $r.Count | Should -Be 1
            $r[0].Tier | Should -Be 1
            $r[0].Text | Should -Match 'The dependencies detected on this account \(a mailbox\) are not supplied by the licenses held on it'
        }
        $script:fc125F1B2bHold.Count | Should -Be 1
        $script:fc125F1B2bHold[0].Text | Should -Match 'Handing back Microsoft 365 F5 Compliance Add-on while keeping what a separate assessment of Microsoft 365 F1 already puts forward'
        $script:fc125F1B2bHold[0].Savings | Should -Be (88.8d) -Because 'master''s figure: F1 carries no mailbox for the archive to attach to'
    }
}
