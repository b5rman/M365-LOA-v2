# TrialReaders.Tests.ps1 -- the trial ruling reaches the last readers that asked the raw FreeSkuSet whether a licence is free.
#
# Owner ruling 2026-10-09: "In LOA reporting and partner incentive claims, an unpriced trial must be counted as $0 / free, and it
# cannot be used to justify paid license claims." Test-SkuRecognisedFree is the one "is this free" predicate (an explicit 0.00 price
# row, a trial or free sign-up part number, or a product name that says Trial, Free or Viral; a catalogue with no price list
# recognises nothing as free; a positive price always wins). 010, 125, SummaryEngine, Get-PaidSkuStack and Get-LoaUnknownSkus
# were moved onto it first. This file pins the readers that followed:
#   - Test-IdentityOnlyLicenseStack, which reads the predicate whenever a caller hands it the catalogue (-SkuData), and its four
#     callers: 030 and 040 (the sentence that names the paid licences), 050 and 280 (the suppression);
#   - the all-free arms in 050 and 280, which ask Get-PaidSkuStack for nothing;
#   - 030's and 040's mixed-price note on the blocked SHARED_MBX_CANDIDATE card (Get-LoaUnpricedPaidSkus);
#   - UserContext's IsPhoneResource.
# Left alone on purpose, so nothing here pins them: 274's residual test (an allowlist AND a 0.00 row) and the Power BI entitlement
# helper (an unpriced trial reads 'Unknown' rather than 'No', the safe direction for an accusing card).
#
# Every scenario runs through its REAL Evaluate on a synthetic contoso.com seat. Invoke-Scenarios swallows an Evaluate that
# throws, which reads as "the card did not fire": every case counts the errors and fails loudly instead, so no absence assertion
# here can pass on a crash. Every suppression has a control that proves the card can fire on the same fixture.
#
# One fact the cases are built around (found while writing them): 050 returns at its cost gate for a seat whose licences all book
# 0, so on a coherent trial-only seat the all-free arm and the cost gate give the same answer. The case that isolates the arm hands
# 050 a context whose cost was set from elsewhere (a stale AnnualCost on a trial-only stack).
using module ..\modules\Classes.psm1

# Pester 5 runs this file's top-level code at discovery only; the code that runs the tests (BeforeAll, It, the helpers below)
# sees strict mode only if it is set inside the file-level BeforeAll. Both are set, and the last Describe proves the run phase has it.
Set-StrictMode -Version Latest

BeforeAll {
    Set-StrictMode -Version Latest
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\GraphCollection.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force -DisableNameChecking
    $script:trRoot = Split-Path -Parent $PSScriptRoot
    $script:trSkuData = Initialize-SkuData -ScriptRoot $script:trRoot
    $script:trScenarios = @(Import-Scenarios -Path (Join-Path $script:trRoot 'scenarios'))
    $script:trTrial = 'TEAMS_COMMERCIAL_TRIAL'

    # A seat the way the orchestrator hands it to the scenarios: the BF-126 fixture contract (the three policy fields are '', not
    # the class default $null), a real EffectiveSkuSet and Capabilities derived from the catalogue, the cost summed from the same
    # price list the audit uses, a recent sign-in and no activity. -Set overrides any property afterwards.
    function script:New-TrCtx {
        param([Parameter(Mandatory)] [string[]]$Skus, [hashtable]$Set = @{})
        $ctx = [UserContext]::new()
        $ctx.UPN = 'testuser@contoso.com'
        $ctx.IsLicensed = $true
        $ctx.IsAccountEnabled = $true
        $ctx.IsAdmin = $false
        $ctx.SkuList = $Skus
        $monthly = [decimal]0
        foreach ($s in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $s) }
        $ctx.MonthlyCost = [math]::Round($monthly, 2)
        $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:trSkuData.SuiteIncludes -DisabledPlans $null
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $Skus
        $ctx.SignInDataLoaded = $true
        $ctx.LastSignIn = '2025-03-24'
        $ctx.DaysSinceSignIn = 7
        $ctx.IsDormant = $false
        $ctx.HasAnyActivity = $false
        $ctx.HasCpcEnterprise = $false
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        foreach ($key in $Set.Keys) { $ctx.$key = $Set[$key] }
        return $ctx
    }
    # The tenant the orchestrator builds, reduced to what these scenarios read: the real catalogue and every report token.
    function script:New-TrTenant {
        return @{
            SkuData              = $script:trSkuData
            AvailableData        = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod         = 'D90'
            InactiveSignInDays   = 30
            MdoCoverageChecked   = $true
            BusinessFamilyProvisioned = 0
            UserDisabledPlansMap = @{}
            Lookups              = @{ Activations = @{} }
        }
    }
    # One scenario's real Evaluate through Invoke-Scenarios. Returns the recommendations as an array (empty when none fired).
    function script:Invoke-TrScenario {
        param([Parameter(Mandatory)] [string]$Tag, [Parameter(Mandatory)] $Ctx, [hashtable]$Tenant = (New-TrTenant))
        $definition = @($script:trScenarios | Where-Object { $_.Tag -eq $Tag })
        if ($definition.Count -ne 1) { throw "expected exactly one scenario tagged '$Tag', found $($definition.Count)" }
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios @($definition[0]) -Context $Ctx -TenantContext $Tenant | Where-Object { $_ })
        if ((Get-ScenarioErrorTotal) -gt 0) { throw "the $Tag Evaluate threw (Invoke-Scenarios swallows it, so an absence assertion would pass on a crash)" }
        return , $recs
    }
    function script:Get-TrRec { param($Recs, [string]$Tag) return @($Recs | Where-Object { $_.Tag -eq $Tag }) }

    # The properties of a defaults table with the overrides applied on top (the + operator throws on a key both tables hold).
    function script:Merge-TrSet {
        param([Parameter(Mandatory)] [hashtable]$Defaults, [hashtable]$Overrides = @{})
        $merged = @{}
        foreach ($key in $Defaults.Keys) { $merged[$key] = $Defaults[$key] }
        foreach ($key in $Overrides.Keys) { $merged[$key] = $Overrides[$key] }
        return $merged
    }
    # 030: an account that never signed in, no activity (the existing identity-sentence fixture of Scenarios.Tests).
    function script:Get-Tr030 {
        param([Parameter(Mandatory)] [string[]]$Skus, [hashtable]$Set = @{})
        $ctx = New-TrCtx -Skus $Skus -Set (Merge-TrSet -Defaults @{ LastSignIn = ''; DaysSinceSignIn = '' } -Overrides $Set)
        return , (Invoke-TrScenario -Tag 'NEVER_SIGNED_IN' -Ctx $ctx)
    }
    # 040: a dormant account whose only sign-ins are non-interactive, no workload activity (the NI-recency AUTOMATION_ACCOUNT card,
    # the one whose workload line the identity sentence replaces).
    function script:Get-Tr040 {
        param([Parameter(Mandatory)] [string[]]$Skus, [hashtable]$Set = @{})
        $defaults = @{ IsDormant = $true; DaysSinceSignIn = 60; HasRecentNonInteractive = $true; DaysSinceNonInteractive = 2; LastNonInteractiveSignIn = '2025-03-27' }
        $ctx = New-TrCtx -Skus $Skus -Set (Merge-TrSet -Defaults $defaults -Overrides $Set)
        return , (Invoke-TrScenario -Tag 'DORMANT' -Ctx $ctx)
    }
    # 050: a licensed, enabled, non-admin account that signed in a week ago and shows no activity. -AnnualCost states a cost that does
    # not come from the stack (the isolating case for the all-free arm).
    function script:Get-Tr050 {
        param([Parameter(Mandatory)] [string[]]$Skus, [decimal]$AnnualCost = -1)
        $ctx = New-TrCtx -Skus $Skus
        if ($AnnualCost -ge 0) { $ctx.AnnualCost = $AnnualCost; $ctx.MonthlyCost = [math]::Round($AnnualCost / 12, 2) }
        return , (Invoke-TrScenario -Tag 'NO_ACTIVITY' -Ctx $ctx)
    }
    # 280: an account with measured workload activity and no desktop, web or mobile app use, so it reaches NO_APP_CLIENT unless the
    # identity-only suppression applies (which needs a PIM role).
    function script:Get-Tr280 {
        param([Parameter(Mandatory)] [string[]]$Skus, [switch]$Pim)
        $ctx = New-TrCtx -Skus $Skus -Set @{ HasAnyActivity = $true; UsesDesktop = $false; UsesWeb = $false; UsesMobile = $false }
        if ($Pim) { $ctx.PimEligibleRoles = 'Global Reader' }
        return , (Invoke-TrScenario -Tag 'USAGE_OBSERVATION' -Ctx $ctx)
    }
    # The blocked SHARED_MBX_CANDIDATE card of 030 / 040 (a distribution-shape mailbox with an archive, so the free conversion is
    # blocked and the card quotes a figure): ENTERPRISEPACK is the priced anchor, -Extra the licence whose count is under test.
    # The mixed-price note rides on this card only.
    function script:Get-TrBlockedCandidate {
        param([Parameter(Mandatory)] [ValidateSet('030', '040')] [string]$Scenario, [string[]]$Extra = @())
        $set = @{ MailboxType = 'UserMailbox'; EmailSend = 0; MailboxSizeMB = 3000; TeamsTotal = 0; ODTotal = 0; SPTotal = 0; ArchiveStatus = 'Active' }
        if ($Scenario -eq '030') {
            $set += @{ LastSignIn = ''; DaysSinceSignIn = ''; EmailReceive = 250; DaysSinceAccountCreated = 400 }
            $recs = Get-Tr030 -Skus (@('ENTERPRISEPACK') + $Extra) -Set $set
        } else {
            $set += @{ DaysSinceSignIn = 279; HasAnyActivity = $true; IsSharedMailbox = $false; EmailReceive = 1053 }
            $recs = Get-Tr040 -Skus (@('ENTERPRISEPACK') + $Extra) -Set $set
        }
        $card = @(Get-TrRec -Recs $recs -Tag 'SHARED_MBX_CANDIDATE')
        if ($card.Count -ne 1) { throw "the $Scenario fixture did not land on exactly one SHARED_MBX_CANDIDATE card (found $($card.Count))" }
        return $card[0]
    }
    # Build-UserContext on one seat holding the given licences (UserContext.Tests' mock idiom).
    function script:Get-TrBuiltCtx {
        param([Parameter(Mandatory)] [string]$Licenses, $SkuData = $script:trSkuData)
        $lookups = @{
            ActiveUser = @{ 'user@contoso.com' = [PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com'; 'Is Deleted' = 'False' } }
            M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}
            TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{}
        }
        $inventory = @{
            LkpUserObj = @{ 'user@contoso.com' = [PSCustomObject]@{ DisplayName = 'Test User'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $true } }
            UserLicenseMap = @{ 'user@contoso.com' = $Licenses }
            UserDisabledPlansMap = @{}
            LkpSignIn = @{}; SignInDataLoaded = $true
            LkpMailboxType = @{}; LkpLitigationHold = @{}; LkpArchiveStatus = @{}
            LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}
        }
        $entra = @{ AdminRoles = @{}; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true }
        $exo = @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
        $thresholds = @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        return Build-UserContext -UPN 'user@contoso.com' -Lookups $lookups -SkuInventoryData $inventory -EntraData $entra `
            -ExoData $exo -SkuData $SkuData -Thresholds $thresholds
    }
}

Describe 'TrialReaders helper -- Test-IdentityOnlyLicenseStack reads a trial as free when handed the catalogue' {
    BeforeAll {
        $script:thFree = $script:trSkuData.FreeSkuSet
        # A catalogue that carries a free set and a name table but no price list: the load gate of Test-SkuRecognisedFree reads
        # nothing as free from it.
        $script:thNoPrices = @{ FreeSkuSet = $script:trSkuData.FreeSkuSet; FriendlyNames = $script:trSkuData.FriendlyNames }
    }

    It 'non-vacuity: the catalogue facts every case rests on' {
        $cat = $script:trSkuData
        $cat.MonthlyPrices.ContainsKey($script:trTrial) | Should -BeFalse -Because 'the trial has no price row'
        $cat.FreeSkuSet.Contains($script:trTrial) | Should -BeFalse -Because 'so the raw free set reads it as PAID, the reading the SkuData branch moves off'
        Test-SkuRecognisedFree -Sku $script:trTrial -SkuData $cat | Should -BeTrue -Because 'the predicate reads the part number marker'
        $cat.MonthlyPrices.ContainsKey('FLOW_FREE') | Should -BeTrue
        [decimal]$cat.MonthlyPrices['FLOW_FREE'] | Should -Be 0 -Because 'an explicit 0.00 row'
        $cat.FreeSkuSet.Contains('FLOW_FREE') | Should -BeTrue
        [decimal]$cat.MonthlyPrices['AAD_PREMIUM'] | Should -BeGreaterThan 0
        [decimal]$cat.MonthlyPrices['STANDARDPACK'] | Should -BeGreaterThan 0
        Test-SkuRecognisedFree -Sku 'STANDARDPACK' -SkuData $cat | Should -BeFalse
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM') -FreeSkuSet $script:thFree | Should -BeTrue -Because 'AAD_PREMIUM is on the helper identity list'
    }

    It 'with the catalogue, an identity licence beside an unpriced trial is identity-only' {
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', $script:trTrial) -FreeSkuSet $script:thFree -SkuData $script:trSkuData | Should -BeTrue
    }

    It 'with the catalogue, an identity licence beside a licence free by its product NAME is identity-only' {
        Test-SkuRecognisedFree -Sku 'MS_TEAMS_IW' -SkuData $script:trSkuData | Should -BeTrue -Because 'non-vacuity: the name says Trial, the part number does not'
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', 'MS_TEAMS_IW') -FreeSkuSet $script:thFree -SkuData $script:trSkuData | Should -BeTrue
    }

    It 'control: with the catalogue, an identity licence beside a PAID licence is not identity-only' {
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', 'STANDARDPACK') -FreeSkuSet $script:thFree -SkuData $script:trSkuData | Should -BeFalse
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', $script:trTrial, 'STANDARDPACK') -FreeSkuSet $script:thFree -SkuData $script:trSkuData | Should -BeFalse
    }

    It 'control: a licence paid at an unknown price (named, no price row, not a trial) still counts as paid' {
        Test-SkuRecognisedFree -Sku 'DYN365_BUSCENTRAL_TEAM_MEMBER' -SkuData $script:trSkuData | Should -BeFalse -Because 'non-vacuity'
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', 'DYN365_BUSCENTRAL_TEAM_MEMBER') -FreeSkuSet $script:thFree -SkuData $script:trSkuData | Should -BeFalse
    }

    It 'a trial alone is not identity-only: there is no paid identity licence to name (the documented contract)' {
        Test-IdentityOnlyLicenseStack -SkuList @($script:trTrial) -FreeSkuSet $script:thFree -SkuData $script:trSkuData | Should -BeFalse
    }

    It 'an explicit 0.00 row reads the same with and without the catalogue' {
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', 'FLOW_FREE') -FreeSkuSet $script:thFree -SkuData $script:trSkuData | Should -BeTrue
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', 'FLOW_FREE') -FreeSkuSet $script:thFree | Should -BeTrue
    }

    It 'without the catalogue the raw reading is unchanged, pinned on purpose: the trial is paid' {
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', $script:trTrial) -FreeSkuSet $script:thFree | Should -BeFalse
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', $script:trTrial) | Should -BeFalse
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', $script:trTrial) -FreeSkuSet $script:thFree -SkuData $null | Should -BeFalse
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', 'FLOW_FREE') -FreeSkuSet $script:thFree -SkuData 'not a catalogue' | Should -BeTrue -Because 'anything that is not a dictionary reads as not supplied'
    }

    It 'a catalogue that has a free set but no price list reads nothing as free (the load gate), documented as the contract' {
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', 'FLOW_FREE') -FreeSkuSet $script:thFree | Should -BeTrue -Because 'non-vacuity: the raw reading frees it'
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', 'FLOW_FREE') -FreeSkuSet $script:thFree -SkuData $script:thNoPrices | Should -BeFalse
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', 'FLOW_FREE') -FreeSkuSet $script:thFree -SkuData @{ MonthlyPrices = @{}; FreeSkuSet = $script:thFree } | Should -BeFalse
    }

    It 'the run''s own free set replaces the catalogue''s when a caller passes one, and a positive price still wins over it' {
        $probe = 'ZZ_TR_PROBE_UNPRICED'
        $own = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$own.Add($probe)
        [void]$own.Add('STANDARDPACK')
        $script:trSkuData.MonthlyPrices.ContainsKey($probe) | Should -BeFalse -Because 'non-vacuity: the probe has no price row and no marker'
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', $probe) -FreeSkuSet $script:thFree -SkuData $script:trSkuData | Should -BeFalse -Because 'the catalogue''s set does not hold it'
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', $probe) -FreeSkuSet $own -SkuData $script:trSkuData | Should -BeTrue
        Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', 'STANDARDPACK') -FreeSkuSet $own -SkuData $script:trSkuData | Should -BeFalse -Because 'STANDARDPACK is priced above zero, and a positive price wins over a free-set entry'
    }
}

Describe 'TrialReaders 050 -- a trial leaves the identity-only and the all-free guards' {
    It 'non-vacuity: the control stack reaches a NO_ACTIVITY card on this fixture' {
        $recs = Get-Tr050 -Skus @('AAD_PREMIUM', 'STANDARDPACK')
        @(Get-TrRec -Recs $recs -Tag 'NO_ACTIVITY').Count | Should -Be 1
    }

    It 'an identity licence beside an unpriced trial is identity-only: 050 stands down' {
        $recs = Get-Tr050 -Skus @('AAD_PREMIUM', $script:trTrial)
        $recs.Count | Should -Be 0
    }

    It 'an identity licence beside a licence free by its product NAME (MS_TEAMS_IW) is identity-only too' {
        $recs = Get-Tr050 -Skus @('AAD_PREMIUM', 'MS_TEAMS_IW')
        $recs.Count | Should -Be 0
    }

    It 'an identity licence beside an explicit 0.00 row is unchanged: 050 stands down' {
        $recs = Get-Tr050 -Skus @('AAD_PREMIUM', 'FLOW_FREE')
        $recs.Count | Should -Be 0
    }

    It 'control: a trial beside a PAID productivity licence does not make the stack identity-only' {
        $recs = Get-Tr050 -Skus @('AAD_PREMIUM', $script:trTrial, 'STANDARDPACK')
        @(Get-TrRec -Recs $recs -Tag 'NO_ACTIVITY').Count | Should -Be 1
    }

    It 'a coherent trial-only seat books nothing: the stack costs 0, so the cost gate and the all-free arm agree' {
        $recs = Get-Tr050 -Skus @($script:trTrial)
        $recs.Count | Should -Be 0
    }

    It 'a trial-only stack is all free for the all-free arm, whatever the cost on the context says' {
        # AnnualCost 100 on a stack that prices at 0: the cost gate further down would pass it, so only the arm can stand it down.
        $recs = Get-Tr050 -Skus @($script:trTrial) -AnnualCost 100
        $recs.Count | Should -Be 0
    }

    It 'control: a licence paid at an unknown price is NOT all free, on the same stale-cost fixture' {
        $recs = Get-Tr050 -Skus @('DYN365_BUSCENTRAL_TEAM_MEMBER') -AnnualCost 100
        @(Get-TrRec -Recs $recs -Tag 'NO_ACTIVITY').Count | Should -Be 1
    }
}

Describe 'TrialReaders 280 -- a trial leaves the identity-only and the all-free arms' {
    It 'non-vacuity: a PIM-eligible holder of a paid productivity licence reaches the app-client observation' {
        $recs = Get-Tr280 -Skus @('AAD_PREMIUM', 'EXCHANGESTANDARD') -Pim
        @(Get-TrRec -Recs $recs -Tag 'NO_APP_CLIENT').Count | Should -Be 1
    }

    It 'a PIM-eligible identity licence beside an unpriced trial is identity-only: 280 stands down' {
        $recs = Get-Tr280 -Skus @('AAD_PREMIUM', $script:trTrial) -Pim
        $recs.Count | Should -Be 0
    }

    It 'control: the same stack with no PIM role still gets its observation (the PIM gate is what suppresses)' {
        $recs = Get-Tr280 -Skus @('AAD_PREMIUM', $script:trTrial)
        @(Get-TrRec -Recs $recs -Tag 'NO_APP_CLIENT').Count | Should -Be 1
    }

    It 'a PIM-eligible holder of a licence free by its product NAME beside an identity licence is identity-only too' {
        $recs = Get-Tr280 -Skus @('AAD_PREMIUM', 'MS_TEAMS_IW') -Pim
        $recs.Count | Should -Be 0
    }

    It 'a PIM-eligible trial-only stack is all free: 280 stands down' {
        $recs = Get-Tr280 -Skus @($script:trTrial) -Pim
        $recs.Count | Should -Be 0
    }

    It 'control: the same trial-only stack with no PIM role still gets its observation' {
        $recs = Get-Tr280 -Skus @($script:trTrial)
        @(Get-TrRec -Recs $recs -Tag 'NO_APP_CLIENT').Count | Should -Be 1
    }

    It 'control: a trial beside a PAID productivity licence does not suppress, PIM role or not' {
        $recs = Get-Tr280 -Skus @('AAD_PREMIUM', $script:trTrial, 'EXCHANGESTANDARD') -Pim
        @(Get-TrRec -Recs $recs -Tag 'NO_APP_CLIENT').Count | Should -Be 1
    }

    It 'control: a licence paid at an unknown price is NOT all free' {
        $recs = Get-Tr280 -Skus @('DYN365_BUSCENTRAL_TEAM_MEMBER') -Pim
        @(Get-TrRec -Recs $recs -Tag 'NO_APP_CLIENT').Count | Should -Be 1
    }
}

Describe 'TrialReaders 030 and 040 -- the identity sentence names the paid licences only' {
    BeforeAll {
        $script:t4P1 = Resolve-SkuFriendlyName 'AAD_PREMIUM'
        $script:t4P2 = Resolve-SkuFriendlyName 'AAD_PREMIUM_P2'
        $script:t4TrialName = Resolve-SkuFriendlyName $script:trTrial
        $script:t4P1Annual = [math]::Round([decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM') * 12, 2)
        $script:t4P12Annual = [math]::Round(([decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM') + [decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM_P2')) * 12, 2)
    }

    It 'non-vacuity: the names the cases look for are real and distinct' {
        $script:t4P1 | Should -Not -BeNullOrEmpty
        $script:t4P2 | Should -Not -BeNullOrEmpty
        $script:t4TrialName | Should -Not -BeNullOrEmpty
        $script:t4TrialName | Should -Not -Be $script:t4P1
        $script:t4TrialName | Should -Not -Be $script:trTrial -Because 'the catalogue names the trial, so a leak would show as a name, not only as a part number'
        $script:t4P1Annual | Should -BeGreaterThan 0
    }

    It '030: an identity licence beside a trial takes the identity-only branch, not the zero-activity line' {
        $recs = Get-Tr030 -Skus @('AAD_PREMIUM', $script:trTrial)
        $card = @(Get-TrRec -Recs $recs -Tag 'NEVER_SIGNED_IN')
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match 'Holds only identity-class paid licenses \('
        $card[0].Text | Should -Not -Match '0 sent, 0 received'
    }

    It '030: an identity licence beside a trial gets the identity sentence, naming Entra ID P1 alone' {
        $recs = Get-Tr030 -Skus @('AAD_PREMIUM', $script:trTrial)
        $card = @(Get-TrRec -Recs $recs -Tag 'NEVER_SIGNED_IN')
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match ([regex]::Escape("Holds only identity-class paid licenses ($($script:t4P1)) -- these carry no Exchange, Teams, OneDrive or SharePoint services, so no workload activity is expected."))
        $card[0].Text | Should -Not -Match ([regex]::Escape($script:t4TrialName))
        $card[0].Text | Should -Not -Match ([regex]::Escape($script:trTrial))
        $card[0].Text | Should -Not -Match '0 sent, 0 received'
        # Money pins: only the evidence sentence changes; 030 still books the whole annual cost of the paid licence at Tier 1.
        $card[0].Savings | Should -Be $script:t4P1Annual
        $card[0].Tier | Should -Be 1
        $card[0].Confidence | Should -Be 'High'
    }

    It '030: two identity licences and a trial are named in held order, without the trial' {
        $recs = Get-Tr030 -Skus @('AAD_PREMIUM', 'AAD_PREMIUM_P2', $script:trTrial)
        $card = @(Get-TrRec -Recs $recs -Tag 'NEVER_SIGNED_IN')
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match ([regex]::Escape("Holds only identity-class paid licenses ($($script:t4P1), $($script:t4P2)) -- "))
        $card[0].Text | Should -Not -Match ([regex]::Escape($script:t4TrialName))
        $card[0].Savings | Should -Be $script:t4P12Annual
    }

    It '030: an identity licence beside an explicit 0.00 row is unchanged' {
        $recs = Get-Tr030 -Skus @('AAD_PREMIUM', 'FLOW_FREE')
        $card = @(Get-TrRec -Recs $recs -Tag 'NEVER_SIGNED_IN')
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match ([regex]::Escape("Holds only identity-class paid licenses ($($script:t4P1)) -- "))
        $card[0].Text | Should -Not -Match ([regex]::Escape((Resolve-SkuFriendlyName 'FLOW_FREE')))
    }

    It '030 control: an identity licence beside a PAID licence keeps the zero-activity line' {
        $recs = Get-Tr030 -Skus @('AAD_PREMIUM', 'STANDARDPACK')
        $card = @(Get-TrRec -Recs $recs -Tag 'NEVER_SIGNED_IN')
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match ([regex]::Escape('Last 90d -- emails: 0 sent, 0 received, Teams 0, OneDrive 0, SharePoint 0.'))
        $card[0].Text | Should -Not -Match 'Holds only identity-class'
    }

    It '040: an identity licence beside a trial takes the identity-only branch, not the workload line' {
        $recs = Get-Tr040 -Skus @('AAD_PREMIUM', $script:trTrial)
        $card = @(Get-TrRec -Recs $recs -Tag 'AUTOMATION_ACCOUNT')
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match 'Holds only identity-class paid licenses \('
        $card[0].Text | Should -Not -Match '0 emails sent, 0 received'
    }

    It '040: an identity licence beside a trial gets the identity sentence, naming Entra ID P1 alone' {
        $recs = Get-Tr040 -Skus @('AAD_PREMIUM', $script:trTrial)
        $card = @(Get-TrRec -Recs $recs -Tag 'AUTOMATION_ACCOUNT')
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match ([regex]::Escape("Holds only identity-class paid licenses ($($script:t4P1)) -- no M365 workloads to measure."))
        $card[0].Text | Should -Not -Match ([regex]::Escape($script:t4TrialName))
        $card[0].Text | Should -Not -Match ([regex]::Escape($script:trTrial))
        $card[0].Text | Should -Not -Match '0 emails sent, 0 received'
        $card[0].Savings | Should -Be $script:t4P1Annual
        $card[0].Tier | Should -Be 1
        $card[0].Confidence | Should -Be 'Medium'
    }

    It '040: two identity licences and a trial are named in held order, without the trial' {
        $recs = Get-Tr040 -Skus @('AAD_PREMIUM', 'AAD_PREMIUM_P2', $script:trTrial)
        $card = @(Get-TrRec -Recs $recs -Tag 'AUTOMATION_ACCOUNT')
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match ([regex]::Escape("Holds only identity-class paid licenses ($($script:t4P1), $($script:t4P2)) -- "))
        $card[0].Text | Should -Not -Match ([regex]::Escape($script:t4TrialName))
        $card[0].Savings | Should -Be $script:t4P12Annual
    }

    It '040: an identity licence beside an explicit 0.00 row is unchanged' {
        $recs = Get-Tr040 -Skus @('AAD_PREMIUM', 'FLOW_FREE')
        $card = @(Get-TrRec -Recs $recs -Tag 'AUTOMATION_ACCOUNT')
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match ([regex]::Escape("Holds only identity-class paid licenses ($($script:t4P1)) -- "))
        $card[0].Text | Should -Not -Match ([regex]::Escape((Resolve-SkuFriendlyName 'FLOW_FREE')))
    }

    It '040 control: an identity licence beside a PAID licence keeps the workload line' {
        $recs = Get-Tr040 -Skus @('AAD_PREMIUM', 'STANDARDPACK')
        $card = @(Get-TrRec -Recs $recs -Tag 'AUTOMATION_ACCOUNT')
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match ([regex]::Escape('Workload activity (last 90d): 0 emails sent, 0 received; Teams 0; OneDrive 0; SharePoint 0.'))
        $card[0].Text | Should -Not -Match 'Holds only identity-class'
    }
}

Describe 'TrialReaders 030 and 040 -- the mixed-price note does not count a trial' {
    It 'non-vacuity: both fixtures land on the blocked candidate card and quote a figure, so the note is reachable' {
        foreach ($scenario in @('030', '040')) {
            $card = Get-TrBlockedCandidate -Scenario $scenario
            $card.Text | Should -Match 'Conversion to an unlicensed shared mailbox is blocked' -Because "the $scenario fixture must land on the blocked card"
            $card.Text | Should -Match 'would free approximately' -Because "a figure is quoted on the $scenario card, so the note's absence is a decision"
        }
    }

    It '030: a priced licence beside an unpriced trial raises no mixed-price note' {
        $card = Get-TrBlockedCandidate -Scenario '030' -Extra @($script:trTrial)
        $card.Text | Should -Not -Match 'no price on record'
        $card.Text | Should -Not -Match 'covers this account.s priced licenses only'
    }

    It '030 control: beside a named, unpriced, non-trial licence the note is raised, counting that licence alone' {
        $card = Get-TrBlockedCandidate -Scenario '030' -Extra @('DYN365_BUSCENTRAL_TEAM_MEMBER')
        $card.Text | Should -Match 'covers this account.s priced licenses only'
        $card.Text | Should -Match '\b1 held license\(s\) have no price on record'
    }

    It '030: with both held, the trial is left out of the COUNT' {
        $card = Get-TrBlockedCandidate -Scenario '030' -Extra @($script:trTrial, 'DYN365_BUSCENTRAL_TEAM_MEMBER')
        $card.Text | Should -Match '\b1 held license\(s\) have no price on record'
        $card.Text | Should -Not -Match '\b2 held license\(s\)'
    }

    It '040: a priced licence beside an unpriced trial raises no mixed-price note' {
        $card = Get-TrBlockedCandidate -Scenario '040' -Extra @($script:trTrial)
        $card.Text | Should -Not -Match 'no price on record'
        $card.Text | Should -Not -Match 'covers this account.s priced licenses only'
    }

    It '040 control: beside a named, unpriced, non-trial licence the note is raised, counting that licence alone' {
        $card = Get-TrBlockedCandidate -Scenario '040' -Extra @('DYN365_BUSCENTRAL_TEAM_MEMBER')
        $card.Text | Should -Match 'covers this account.s priced licenses only'
        $card.Text | Should -Match '\b1 held license\(s\) have no price on record'
    }

    It '040: with both held, the trial is left out of the COUNT' {
        $card = Get-TrBlockedCandidate -Scenario '040' -Extra @($script:trTrial, 'DYN365_BUSCENTRAL_TEAM_MEMBER')
        $card.Text | Should -Match '\b1 held license\(s\) have no price on record'
        $card.Text | Should -Not -Match '\b2 held license\(s\)'
    }

    It 'the note is prose only: Savings, Tier, Confidence and Tag are the same with and without the trial' {
        foreach ($scenario in @('030', '040')) {
            foreach ($extra in @(@(), @($script:trTrial), @('DYN365_BUSCENTRAL_TEAM_MEMBER'))) {
                $card = Get-TrBlockedCandidate -Scenario $scenario -Extra $extra
                $card.Tag | Should -Be 'SHARED_MBX_CANDIDATE'
                $card.Savings | Should -Be 0
                $card.Tier | Should -Be 2
                $card.Confidence | Should -Be 'Review'
            }
        }
    }

    It 'the two cards stay byte-identical from the blocker clause onward, with a trial and with an unpriced licence' {
        $marker = 'Conversion to an unlicensed shared mailbox is blocked'
        foreach ($extra in @(@($script:trTrial), @('DYN365_BUSCENTRAL_TEAM_MEMBER'))) {
            $text030 = (Get-TrBlockedCandidate -Scenario '030' -Extra $extra).Text
            $text040 = (Get-TrBlockedCandidate -Scenario '040' -Extra $extra).Text
            $at030 = $text030.IndexOf($marker)
            $at040 = $text040.IndexOf($marker)
            $at030 | Should -BeGreaterThan -1
            $at040 | Should -BeGreaterThan -1
            $text030.Substring($at030) | Should -BeExactly $text040.Substring($at040)
        }
    }
}

Describe 'TrialReaders UserContext -- a trial beside the phone resource licence is still a phone resource' {
    BeforeAll {
        $script:t6Phone = 'PHONESYSTEM_VIRTUALUSER'
    }

    It 'non-vacuity: the phone licence alone is a phone resource, and a paid licence beside it is not' {
        (Get-TrBuiltCtx -Licenses $script:t6Phone).IsPhoneResource | Should -BeTrue
        (Get-TrBuiltCtx -Licenses "$($script:t6Phone); STANDARDPACK").IsPhoneResource | Should -BeFalse
    }

    It 'a trial beside the phone licence: still a phone resource' {
        (Get-TrBuiltCtx -Licenses "$($script:t6Phone); $($script:trTrial)").IsPhoneResource | Should -BeTrue
    }

    It 'a licence free by its product NAME beside the phone licence: still a phone resource' {
        (Get-TrBuiltCtx -Licenses "$($script:t6Phone); MS_TEAMS_IW").IsPhoneResource | Should -BeTrue
    }

    It 'an explicit 0.00 row beside the phone licence: still a phone resource (unchanged)' {
        (Get-TrBuiltCtx -Licenses "$($script:t6Phone); FLOW_FREE").IsPhoneResource | Should -BeTrue
    }

    It 'control: a licence paid at an unknown price beside the phone licence is a paid co-hold' {
        (Get-TrBuiltCtx -Licenses "$($script:t6Phone); DYN365_BUSCENTRAL_TEAM_MEMBER").IsPhoneResource | Should -BeFalse
    }

    It 'reads the catalogue the caller passes: one that prices the trial above zero makes it a paid co-hold again' {
        $prices = $script:trSkuData.MonthlyPrices.Clone()
        $prices[$script:trTrial] = [decimal]5.00
        $priced = $script:trSkuData.Clone()
        $priced.MonthlyPrices = $prices
        (Get-TrBuiltCtx -Licenses "$($script:t6Phone); $($script:trTrial)" -SkuData $priced).IsPhoneResource | Should -BeFalse
        (Get-TrBuiltCtx -Licenses "$($script:t6Phone); $($script:trTrial)" -SkuData $script:trSkuData).IsPhoneResource | Should -BeTrue -Because 'non-vacuity: the unpriced catalogue frees it'
    }

    It 'a catalogue that has no price list recognises nothing as free, so a free co-held licence is a paid co-hold there' {
        $unpriced = $script:trSkuData.Clone()
        $unpriced.MonthlyPrices = @{}
        (Get-TrBuiltCtx -Licenses "$($script:t6Phone); FLOW_FREE" -SkuData $unpriced).IsPhoneResource | Should -BeFalse
        (Get-TrBuiltCtx -Licenses "$($script:t6Phone); FLOW_FREE" -SkuData $script:trSkuData).IsPhoneResource | Should -BeTrue -Because 'non-vacuity'
    }
}

Describe 'TrialReaders grid -- the two stacks the seat sweep measures' {
    BeforeAll {
        $script:t7Grid = Import-PowerShellDataFile -Path (Join-Path $script:trRoot 'tools\SeatSweep.Grid.psd1')
        $script:t7Keys = @($script:t7Grid.Stacks | ForEach-Object { (@($_) -join '+') })
    }

    It 'carries Entra ID P1 beside the trial and beside an explicit 0.00 row, once each' {
        @($script:t7Keys | Where-Object { $_ -eq "AAD_PREMIUM+$($script:trTrial)" }).Count | Should -Be 1
        @($script:t7Keys | Where-Object { $_ -eq 'AAD_PREMIUM+FLOW_FREE' }).Count | Should -Be 1
    }

    It 'the catalogue reads them as the stacks claim: the trial is free by the predicate but not by the raw set, the control by both' {
        Test-SkuRecognisedFree -Sku $script:trTrial -SkuData $script:trSkuData | Should -BeTrue
        $script:trSkuData.FreeSkuSet.Contains($script:trTrial) | Should -BeFalse
        Test-SkuRecognisedFree -Sku 'FLOW_FREE' -SkuData $script:trSkuData | Should -BeTrue
        $script:trSkuData.FreeSkuSet.Contains('FLOW_FREE') | Should -BeTrue
    }
}

Describe 'TrialReaders harness -- the run phase is under strict mode' {
    It 'an unset variable throws, so a misspelled fixture field fails loudly' {
        { $trUndefinedProbeVariable } | Should -Throw
    }
}
