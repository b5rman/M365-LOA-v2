using module ..\modules\Classes.psm1
Set-StrictMode -Version Latest

# AuditLogIdentityFix.Tests.ps1 -- the Copilot identity fix of the audit-log collector (2026-10-24): plan docs/superpowers/plans/2026-10-24-audit-log-identity-fix.md, owner decisions
# ID-1 .. ID-8, review rows IFR-1 .. IFR-3, questions DA / DB / DC as recommended. Prefix Idf.
#
# This container starts with Task 2 of the plan (Helpers, the context, the row and the workbooks). The collector's half -- the Copilot.M365Copilot alias, the first-party-agent record
# class and the probe's diagnostics -- is Task 1's and is tested in tests/AuditLogCollection.Tests.ps1; the profile entries below are built BY HAND with the key the collector writes,
# MicrosoftAgentInteractions, so nothing here depends on that half.
#   * RETENTION is not ELIGIBILITY (IF-R2), the five paired cases, each through the REAL stamper (Set-AuditLogContextFields), the REAL row builder (Build-UserRow) and the shared readers
#     (Test-AuditLogHumanUse, Get-AuditLogUseItem), on a Copilot holder AND on an account that holds no Copilot licence (DC):
#       (1) a loaded, readable profile with a positive count of an UNCONFIRMED family: the context and the CSV hold it, nothing is decided;
#       (2) the same positive on a partial drain or with the coverage switch off: held on the context and in the CSV, decided only once the family is confirmed (both shown);
#       (3) a zero or a missing count where the absence predicate is false: blank, nothing decided;
#       (4) a zero or a missing count where the absence predicate is true: a measured [int] 0, nothing decided;
#       (5) the collection not loaded, the profile or the count unreadable: blank, nothing decided.
#   * The count is read against the absence predicate of its OWN family (copilot), never another family's.
#   * The metric table: the count is human workload activity through the ONE table (Test-AuditLogHumanUse, Get-AuditLogUseItem, the human-use builder), worded
#     "interactions with Microsoft first-party agents" and joined LAST; it is NOT a Power Platform clause metric and NOT Copilot use, so the Power Platform clause, the F1 readers, the veto
#     and the Copilot statistics (Test-AuditLogCopilotPromptVerified, Get-AuditLogCopilotUse, Get-AuditLogCopilotHostCount, Get-AuditLogCopilotSummaryState) do not change.
#   * Column 122 'Microsoft First-Party Agent Interactions' is written for EVERY account (DC) and left out of the customer workbook.
# Pester pins in this file are typed: `'' | Should -Be 0` passes and `Should -BeFalse` accepts $null (measured on Pester 5.7.1), so a measured zero is an [int], a blank an empty [string]
# and a decision a [bool], each asserted with -BeOfType. Every fixture is synthetic (contoso.com); the profile key is testuser@contoso.com.
# Mutants: ~/.claude/tools/mutants/AuditLogIdentityFix-T2.mutants.ps1 (ID-M8 .. ID-M12 and their variants).

BeforeAll {
    Set-StrictMode -Version Latest
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:idfRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:idfUpn = 'testuser@contoso.com'
    $script:idfColumn = 'Microsoft First-Party Agent Interactions'
    $script:idfAll = [string[]]@('powerapps', 'flow', 'copilot')
    $script:idfHolderSkus = [string[]]@('SPE_E3', 'Microsoft_365_Copilot')
    $script:idfPlainSkus = [string[]]@('SPE_E3')
    $script:idfInventory = @{ LkpCloudPcType = @{}; LkpCloudPcLastActive = @{}; LkpCloudPcDeviceName = @{}; CloudLicensingData = $null; UserDisabledPlansMap = @{} }
    # Test-HoldsCopilotLicence (which Build-UserRow asks) reads the module-scope catalogue Initialize-SkuData loads; load the real one and give the module-scope variable back afterwards.
    $script:idfSavedCatalogue = & (Get-Module Helpers) { $script:SkuData }
    Initialize-SkuData -ScriptRoot $script:idfRoot -WarningAction SilentlyContinue | Out-Null

    # ---- fixtures --------------------------------------------------------------------------------------------------------------------------------------------------------
    # One family block as the drain returns it.
    function script:New-IdfFamily {
        param([bool]$Complete = $true, [bool]$Observed = $true, [int]$DaysRead = 90, [bool]$Loaded = $true)
        return @{ Loaded = $Loaded; Complete = $Complete; PipelineObserved = $Observed; DaysRead = $DaysRead; RecordCount = [int]$Observed }
    }

    # A profile entry with every key Complete-AuditLogProfile writes plus the first-party agent count, for a user whose ONLY audit-log activity is -Agent (any value: a number, '' or text).
    # -Set overrides keys, -Without removes keys.
    function script:New-IdfEntry {
        param($Agent = 6, [hashtable]$Set = @{}, [string[]]$Without = @())
        $entry = @{
            AppLaunches = 0; AppsDistinct = 0; AppLastLaunchUtc = ''; FlowAuthoringEvents = 0
            CopilotInteractions = 0; CopilotPrompts = ''; CopilotPromptsVerified = $false; CopilotDaysActive = 0; CopilotDaysVerified = $false
            CopilotLastInteractionUtc = ''; CopilotHosts = ''; CopilotGroundedInteractions = 0; CopilotPluginsEnabled = 0
            AgentInteractions = 0; AgentAuthoringEvents = 0; CopilotOtherInteractions = 0
            MicrosoftAgentInteractions = $Agent
        }
        foreach ($key in $Set.Keys) { $entry[$key] = $Set[$key] }
        foreach ($key in $Without) { $entry.Remove($key) }
        return $entry
    }

    # An entry shape by name: the four ways the profile can say "no first-party agent interaction".
    function script:Get-IdfShapeEntry {
        param([string]$Shape)
        switch ($Shape) {
            'a zero' { return (New-IdfEntry -Agent 0) }
            'a missing key' { return (New-IdfEntry -Without @('MicrosoftAgentInteractions')) }
            'a blank' { return (New-IdfEntry -Agent '') }
            'no entry at all' { return $null }
            default { throw "unknown entry shape $Shape" }
        }
    }

    # A TenantContext carrying the audit-log keys the way the orchestrator threads them. -Entry goes under the test user ($null = the user is not in the profile). -Confirmed is the
    # confirmation list ($null leaves the key OUT, @() is the real empty list of today). -Loaded is passed as it is (a test hands it $false, $null or the text 'True'), -NoLoadedKey and -NoProfileKey
    # leave the key out, -ProfileValue replaces the whole profile with any value. -Families replaces the three family blocks.
    function script:New-IdfTenant {
        param(
            [hashtable]$Entry = $null,
            $Confirmed = @('copilot'),
            [bool]$Coverage = $false,
            $Loaded = $true,
            [switch]$NoLoadedKey,
            $Ingestion = $true,
            [bool]$Complete = $true,
            [bool]$Observed = $true,
            [int]$DaysRead = 90,
            [int]$WindowDays = 90,
            [hashtable]$Families = $null,
            $ProfileValue = $null,
            [switch]$UseProfileValue,
            [switch]$NoProfileKey
        )
        $profileTable = @{}
        if ($null -ne $Entry) { $profileTable = @{ $script:idfUpn = $Entry } }
        if ($UseProfileValue) { $profileTable = $ProfileValue }
        if ($null -eq $Families) {
            $Families = @{
                powerapps = (New-IdfFamily -Complete $Complete -Observed $Observed -DaysRead $DaysRead)
                flow      = (New-IdfFamily -Complete $Complete -Observed $Observed -DaysRead $DaysRead)
                copilot   = (New-IdfFamily -Complete $Complete -Observed $Observed -DaysRead $DaysRead)
            }
        }
        $tenant = @{
            AuditLogLoaded            = $Loaded
            AuditLogComplete          = $Complete
            AuditLogWindowDays        = $WindowDays
            AuditLogDaysRead          = $DaysRead
            AuditLogProfile           = $profileTable
            AuditLogFamilies          = $Families
            AuditLogIngestionEnabled  = $Ingestion
            AuditLogCoverageConfirmed = $Coverage
        }
        if ($NoLoadedKey) { $tenant.Remove('AuditLogLoaded') }
        if ($NoProfileKey) { $tenant.Remove('AuditLogProfile') }
        if ($null -ne $Confirmed) { $tenant['AuditLogConfirmedFamilies'] = [string[]]@($Confirmed) }
        return $tenant
    }

    # A fresh [UserContext] stamped ONCE through the real stamper, as the orchestrator's loop does. The three policy fields are '' (the BF-126 fixture contract).
    function script:New-IdfContext {
        param($Tenant, [string[]]$Skus = $script:idfPlainSkus)
        $context = [UserContext]::new()
        $context.UPN = $script:idfUpn
        $context.DisplayName = 'Testuser Contoso'
        $context.CaPolicies = ''
        $context.RiskPolicies = ''
        $context.MdoPolicyCoverage = ''
        $context.SkuList = $Skus
        Set-AuditLogContextFields -Ctx $context -Upn $script:idfUpn -Tenant $Tenant
        return $context
    }

    # One account of a kind ('holder' holds Microsoft 365 Copilot, 'non-holder' holds a suite only): { Ctx; Row; Tenant; Kind }, the row the REAL Build-UserRow writes for it.
    function script:New-IdfSeat {
        param($Tenant, [ValidateSet('holder', 'non-holder')] [string]$Kind = 'non-holder')
        $skus = $(if ($Kind -eq 'holder') { $script:idfHolderSkus } else { $script:idfPlainSkus })
        $context = New-IdfContext -Tenant $Tenant -Skus $skus
        $row = Build-UserRow -Context $context -Recommendations @() -PrimaryCategory 'No Findings' -SkuInventoryData $script:idfInventory
        return [pscustomobject]@{ Ctx = $context; Row = $row; Tenant = $Tenant; Kind = $Kind }
    }

    # ---- assertions ------------------------------------------------------------------------------------------------------------------------------------------------------
    function script:Assert-IdfBlank {
        param($Value, [string]$What)
        $Value | Should -BeOfType ([string]) -Because "$What is unread and must be the empty text, not a number"
        ([string]$Value).Length | Should -Be 0 -Because "$What is unread"
    }
    function script:Assert-IdfInt {
        param($Value, [int]$Expected, [string]$What)
        $Value | Should -BeOfType ([int]) -Because "$What must be the number $Expected, not text"
        $Value | Should -Be $Expected -Because $What
    }
    # A decision is a real [bool] with the stated value ($null and 0 are falsy and would pass a bare -BeFalse).
    function script:Assert-IdfDecision {
        param($Value, [bool]$Expected, [string]$What)
        $Value | Should -BeOfType ([bool]) -Because "$What must be a real boolean"
        ($Value -eq $Expected) | Should -BeTrue -Because $What
    }
}

AfterAll {
    & (Get-Module Helpers) { param($saved) $script:SkuData = $saved } $script:idfSavedCatalogue
}

Describe 'Fixtures (non-vacuity) -- the two seat kinds really differ by the Copilot holder rule, and the real stamper and row builder are the ones in play' {
    It 'a holder is a Copilot licence holder and a non-holder is not, so column 122 can be shown to ignore the licence' {
        Assert-IdfDecision (Test-HoldsCopilotLicence -SkuList $script:idfHolderSkus) $true 'the holder seat'
        Assert-IdfDecision (Test-HoldsCopilotLicence -SkuList $script:idfPlainSkus) $false 'the non-holder seat'
    }
    It 'a Copilot column is blank for the non-holder and filled for the holder when the context holds a count, so the kinds are told apart by the licence alone' {
        $tenant = New-IdfTenant -Entry (New-IdfEntry -Agent 0 -Set @{ CopilotInteractions = 3 }) -Confirmed @()
        $holder = New-IdfSeat -Tenant $tenant -Kind 'holder'
        $plain = New-IdfSeat -Tenant $tenant -Kind 'non-holder'
        Assert-IdfInt $holder.Row.'Copilot Interactions' 3 'the Copilot Interactions column of the holder'
        Assert-IdfBlank $plain.Row.'Copilot Interactions' 'the Copilot Interactions column of the non-holder'
    }
    It 'the first-party agent field exists on the context, starts as the empty text and is stamped by the real stamper' {
        $fresh = [UserContext]::new()
        $fresh.MicrosoftAgentInteractions | Should -BeOfType ([string])
        ([string]$fresh.MicrosoftAgentInteractions).Length | Should -Be 0
        $seat = New-IdfSeat -Tenant (New-IdfTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @())
        Assert-IdfInt $seat.Ctx.MicrosoftAgentInteractions 6 'the stamped field'
    }
}

Describe 'MicrosoftAgentInteractions -- retention is not eligibility: the five cases through the real stamper, the real row builder and the shared readers' {
    # Case 1: a loaded, readable profile, a positive count of an UNCONFIRMED family.
    It 'case 1 -- <Name> (coverage <Coverage>): a positive 6 of an unconfirmed family stays on the context and in column 122 of a <Kind> seat and decides nothing' -ForEach @(
        foreach ($kind in 'holder', 'non-holder') {
            @{ Kind = $kind; Name = 'the real, empty confirmation list of today'; Confirmed = @(); Coverage = $true }
            @{ Kind = $kind; Name = 'no confirmation list at all'; Confirmed = $null; Coverage = $true }
            @{ Kind = $kind; Name = 'a list naming the other two families only'; Confirmed = @('powerapps', 'flow'); Coverage = $true }
            @{ Kind = $kind; Name = 'the empty list'; Confirmed = @(); Coverage = $false }
        }
    ) {
        $tenant = New-IdfTenant -Entry (New-IdfEntry -Agent 6) -Confirmed $Confirmed -Coverage $Coverage
        $seat = New-IdfSeat -Tenant $tenant -Kind $Kind
        Assert-IdfInt $seat.Ctx.MicrosoftAgentInteractions 6 'the context keeps a readable positive whatever the confirmation'
        Assert-IdfInt $seat.Row.'Microsoft First-Party Agent Interactions' 6 'column 122 keeps it too'
        Assert-IdfDecision (Test-AuditLogHumanUse -Ctx $seat.Ctx -Tenant $tenant) $false 'human use: an unconfirmed family decides nothing'
        Assert-IdfBlank (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant) 'the evidence phrase of an unconfirmed family'
        @(Get-HumanAppUseEvidence -Ctx $seat.Ctx -Tenant $tenant).Count | Should -Be 0 -Because 'the 130 / 135 builder names no audit item for an unconfirmed family'
    }

    # Case 2: the same positive on a partial drain or with the coverage switch off. Held either way; DECIDED only when the existing positive-eligibility conditions hold, confirmation included.
    It 'case 2 -- on <Read>, a <Kind> seat keeps the 6 on the context and in column 122; with the family confirmed (<Confirmed>) it is a person at work, worded "<Phrase>"' -ForEach @(
        foreach ($kind in 'holder', 'non-holder') {
            foreach ($confirmed in $true, $false) {
                @{ Kind = $kind; Confirmed = $confirmed; Read = 'a partial drain'; Complete = $false; Coverage = $true; Phrase = 'observed in the collected portions of the last 90 days' }
                @{ Kind = $kind; Confirmed = $confirmed; Read = 'the coverage switch off'; Complete = $true; Coverage = $false; Phrase = 'observed in the last 90 days' }
                @{ Kind = $kind; Confirmed = $confirmed; Read = 'a partial drain with the coverage switch off'; Complete = $false; Coverage = $false; Phrase = 'observed in the collected portions of the last 90 days' }
            }
        }
    ) {
        $list = [string[]]@()
        if ($Confirmed) { $list = [string[]]@('copilot') }
        $days = 90
        if (-not $Complete) { $days = 63 }
        $tenant = New-IdfTenant -Entry (New-IdfEntry -Agent 6) -Confirmed $list -Coverage $Coverage -Complete $Complete -DaysRead $days
        $seat = New-IdfSeat -Tenant $tenant -Kind $Kind
        Assert-IdfInt $seat.Ctx.MicrosoftAgentInteractions 6 'the context keeps the positive from a partial read and without the coverage switch'
        Assert-IdfInt $seat.Row.'Microsoft First-Party Agent Interactions' 6 'column 122 keeps it too'
        Assert-IdfDecision (Test-AuditLogHumanUse -Ctx $seat.Ctx -Tenant $tenant) $Confirmed 'eligible exactly when the copilot family is confirmed'
        $item = Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant
        if ($Confirmed) { $item | Should -BeExactly "6 interactions with Microsoft first-party agents $Phrase" }
        else { Assert-IdfBlank $item 'the evidence phrase of the unconfirmed twin' }
    }

    # Case 3: a zero or a missing count where the absence predicate is FALSE: blank, nothing decided. One reason at a time fails the five conditions of the predicate.
    It 'case 3 -- <Shape> on a <Kind> seat where <Reason>: blank on the context and in column 122, nothing decided' -ForEach @(
        foreach ($kind in 'holder', 'non-holder') {
            foreach ($shape in 'a zero', 'a missing key', 'a blank', 'no entry at all') {
                @{ Kind = $kind; Shape = $shape; Reason = 'the coverage switch is off'; Coverage = $false; Ingestion = $true; Complete = $true; Observed = $true; Confirmed = $true }
                @{ Kind = $kind; Shape = $shape; Reason = 'the drain was partial'; Coverage = $true; Ingestion = $true; Complete = $false; Observed = $true; Confirmed = $true }
                @{ Kind = $kind; Shape = $shape; Reason = 'the family is unconfirmed'; Coverage = $true; Ingestion = $true; Complete = $true; Observed = $true; Confirmed = $false }
                @{ Kind = $kind; Shape = $shape; Reason = 'ingestion was never confirmed on'; Coverage = $true; Ingestion = $null; Complete = $true; Observed = $true; Confirmed = $true }
                @{ Kind = $kind; Shape = $shape; Reason = 'the pipeline returned no record'; Coverage = $true; Ingestion = $true; Complete = $true; Observed = $false; Confirmed = $true }
            }
        }
    ) {
        $list = [string[]]@()
        if ($Confirmed) { $list = [string[]]@('copilot') }
        $tenant = New-IdfTenant -Entry (Get-IdfShapeEntry $Shape) -Confirmed $list -Coverage $Coverage -Ingestion $Ingestion -Complete $Complete -Observed $Observed
        $seat = New-IdfSeat -Tenant $tenant -Kind $Kind
        Assert-IdfBlank $seat.Ctx.MicrosoftAgentInteractions 'the context: an absence nobody may state is unread, not a zero'
        Assert-IdfBlank $seat.Row.'Microsoft First-Party Agent Interactions' 'column 122'
        Assert-IdfDecision (Test-AuditLogHumanUse -Ctx $seat.Ctx -Tenant $tenant) $false 'human use: a blank decides nothing'
        Assert-IdfBlank (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant) 'the evidence phrase'
        # CONTROL: the same entry with the failing condition repaired (every condition of the predicate holding) is a measured [int] 0, so the blank above comes from the named reason alone
        $repaired = New-IdfTenant -Entry (Get-IdfShapeEntry $Shape) -Confirmed @('copilot') -Coverage $true
        Assert-IdfInt (New-IdfContext -Tenant $repaired).MicrosoftAgentInteractions 0 "the repaired twin of: $Reason"
    }

    # Case 4: a zero or a missing count where the absence predicate is TRUE: a measured [int] 0 (never blank text), still nothing decided.
    It 'case 4 -- <Shape> on a <Kind> seat where the absence predicate holds: a measured [int] 0 on the context and in column 122, nothing decided' -ForEach @(
        foreach ($kind in 'holder', 'non-holder') {
            foreach ($shape in 'a zero', 'a missing key', 'a blank', 'no entry at all') {
                @{ Kind = $kind; Shape = $shape }
            }
        }
    ) {
        $tenant = New-IdfTenant -Entry (Get-IdfShapeEntry $Shape) -Confirmed @('copilot') -Coverage $true
        # non-vacuity: this tenant really passes the five-condition predicate for the copilot family
        Assert-IdfDecision (Test-AuditLogAbsenceMeasurable -Family 'copilot' -Tenant $tenant) $true 'the absence predicate holds for the copilot family'
        $seat = New-IdfSeat -Tenant $tenant -Kind $Kind
        Assert-IdfInt $seat.Ctx.MicrosoftAgentInteractions 0 'the context: a measured zero is the number 0'
        Assert-IdfInt $seat.Row.'Microsoft First-Party Agent Interactions' 0 'column 122: a measured zero is the number 0'
        Assert-IdfDecision (Test-AuditLogHumanUse -Ctx $seat.Ctx -Tenant $tenant) $false 'human use: a zero is no person at work'
        Assert-IdfBlank (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant) 'the evidence phrase'
    }

    # Case 5: the collection not loaded, or the profile unreadable: nothing stamped, nothing decided -- a profile nobody can read is a collection nobody can read.
    It 'case 5 -- <Name> on a <Kind> seat: blank on the context and in column 122, nothing decided, though the family is confirmed and the read complete' -ForEach @(
        foreach ($kind in 'holder', 'non-holder') {
            @{ Kind = $kind; Name = 'AuditLogLoaded false'; Variant = 'loadedFalse' }
            @{ Kind = $kind; Name = 'AuditLogLoaded null'; Variant = 'loadedNull' }
            @{ Kind = $kind; Name = 'AuditLogLoaded the text True'; Variant = 'loadedText' }
            @{ Kind = $kind; Name = 'no AuditLogLoaded key'; Variant = 'loadedAbsent' }
            @{ Kind = $kind; Name = 'a profile that is null'; Variant = 'profileNull' }
            @{ Kind = $kind; Name = 'a profile that is text'; Variant = 'profileText' }
            @{ Kind = $kind; Name = 'a profile that is an array'; Variant = 'profileArray' }
            @{ Kind = $kind; Name = 'no AuditLogProfile key'; Variant = 'profileAbsent' }
        }
    ) {
        $entry = New-IdfEntry -Agent 6
        $tenant = switch ($Variant) {
            'loadedFalse' { New-IdfTenant -Entry $entry -Coverage $true -Loaded $false }
            'loadedNull' { New-IdfTenant -Entry $entry -Coverage $true -Loaded $null }
            'loadedText' { New-IdfTenant -Entry $entry -Coverage $true -Loaded 'True' }
            'loadedAbsent' { New-IdfTenant -Entry $entry -Coverage $true -NoLoadedKey }
            'profileNull' { New-IdfTenant -Coverage $true -UseProfileValue -ProfileValue $null }
            'profileText' { New-IdfTenant -Coverage $true -UseProfileValue -ProfileValue 'not a profile' }
            'profileArray' { New-IdfTenant -Coverage $true -UseProfileValue -ProfileValue @($script:idfUpn, 'other@contoso.com') }
            'profileAbsent' { New-IdfTenant -Coverage $true -NoProfileKey }
        }
        $seat = New-IdfSeat -Tenant $tenant -Kind $Kind
        Assert-IdfBlank $seat.Ctx.MicrosoftAgentInteractions 'the context: nothing is stamped for a collection nobody can read'
        Assert-IdfBlank $seat.Row.'Microsoft First-Party Agent Interactions' 'column 122'
        Assert-IdfDecision (Test-AuditLogHumanUse -Ctx $seat.Ctx -Tenant $tenant) $false 'human use'
        Assert-IdfBlank (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant) 'the evidence phrase'
        # CONTROL: a count PUT on the context by hand counts for nothing under the same tenant (eligibility reads the tenant, not the context alone)
        $bare = [UserContext]::new()
        $bare.UPN = $script:idfUpn
        $bare.MicrosoftAgentInteractions = 6
        Assert-IdfDecision (Test-AuditLogHumanUse -Ctx $bare -Tenant $tenant) $false 'a prepopulated count under a collection nobody can read'
        Assert-IdfBlank (Get-AuditLogUseItem -Ctx $bare -Tenant $tenant) 'the phrase of a prepopulated count under a collection nobody can read'
    }

    # Case 5 (the other half): the COUNT is unreadable. The entry says something is there that cannot be read, which is not the fact "nothing was seen".
    It 'case 5 -- <Name> in the entry of a <Kind> seat in a family whose absence IS measurable: unread, never a measured zero, nothing decided' -ForEach @(
        foreach ($kind in 'holder', 'non-holder') {
            @{ Kind = $kind; Name = 'the text abc'; Raw = 'abc' }
            @{ Kind = $kind; Name = 'a fraction'; Raw = 3.5 }
            @{ Kind = $kind; Name = 'a number with a thousands separator'; Raw = '1,234' }
            @{ Kind = $kind; Name = 'a number beyond Int32'; Raw = [long]3000000000 }
            @{ Kind = $kind; Name = 'the boolean true'; Raw = $true }
            @{ Kind = $kind; Name = 'an empty list'; Raw = @() }
            @{ Kind = $kind; Name = 'a list of two values'; Raw = @(1, 2) }
            @{ Kind = $kind; Name = 'a negative number'; Raw = -3 }
            @{ Kind = $kind; Name = 'a negative number as text'; Raw = '-3' }
        }
    ) {
        $tenant = New-IdfTenant -Entry (New-IdfEntry -Agent $Raw) -Confirmed @('copilot') -Coverage $true
        Assert-IdfDecision (Test-AuditLogAbsenceMeasurable -Family 'copilot' -Tenant $tenant) $true 'non-vacuity: the family passes the predicate, so a plain missing count would be a measured 0'
        $seat = New-IdfSeat -Tenant $tenant -Kind $Kind
        Assert-IdfBlank $seat.Ctx.MicrosoftAgentInteractions 'the context'
        Assert-IdfBlank $seat.Row.'Microsoft First-Party Agent Interactions' 'column 122'
        Assert-IdfDecision (Test-AuditLogHumanUse -Ctx $seat.Ctx -Tenant $tenant) $false 'human use'
        Assert-IdfBlank (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant) 'the evidence phrase'
    }

    It 'a readable count in text form is a number: "6", " 6 " and [long] 6 are positives, kept as [int] 6' -ForEach @(
        @{ Raw = '6' }, @{ Raw = ' 6 ' }, @{ Raw = [long]6 }
    ) {
        $seat = New-IdfSeat -Tenant (New-IdfTenant -Entry (New-IdfEntry -Agent $Raw) -Confirmed @())
        Assert-IdfInt $seat.Ctx.MicrosoftAgentInteractions 6 'the context'
        Assert-IdfInt $seat.Row.'Microsoft First-Party Agent Interactions' 6 'column 122'
    }
}

Describe 'MicrosoftAgentInteractions -- read against the predicate of its OWN family, copilot, and never against another family' {
    It 'with only <Only> passing the absence predicate (all three confirmed, the switch on) the count of a user with no such records is <Expect>' -ForEach @(
        @{ Only = 'copilot'; Expect = 'a measured 0' }
        @{ Only = 'powerapps'; Expect = 'unread' }
        @{ Only = 'flow'; Expect = 'unread' }
    ) {
        $unmeasurable = New-IdfFamily -Complete $false -Observed $false -DaysRead 0
        $families = @{ powerapps = $unmeasurable; flow = $unmeasurable; copilot = $unmeasurable }
        $families[$Only] = New-IdfFamily
        $tenant = New-IdfTenant -Entry (New-IdfEntry -Without @('MicrosoftAgentInteractions')) -Confirmed $script:idfAll -Coverage $true -Families $families
        Assert-IdfDecision (Test-AuditLogAbsenceMeasurable -Family $Only -Tenant $tenant) $true 'non-vacuity: the named family passes the predicate'
        $seat = New-IdfSeat -Tenant $tenant -Kind 'non-holder'
        if ($Only -eq 'copilot') { Assert-IdfInt $seat.Ctx.MicrosoftAgentInteractions 0 'the count follows the copilot family' }
        else { Assert-IdfBlank $seat.Ctx.MicrosoftAgentInteractions "the count does not follow the $Only family" }
    }

    It 'a positive is kept whichever family passes the predicate: it needs none' -ForEach @(
        @{ Only = 'copilot' }, @{ Only = 'powerapps' }, @{ Only = 'flow' }
    ) {
        $unmeasurable = New-IdfFamily -Complete $false -Observed $false -DaysRead 0
        $families = @{ powerapps = $unmeasurable; flow = $unmeasurable; copilot = $unmeasurable }
        $families[$Only] = New-IdfFamily
        $tenant = New-IdfTenant -Entry (New-IdfEntry -Agent 6) -Confirmed $script:idfAll -Coverage $true -Families $families
        $seat = New-IdfSeat -Tenant $tenant -Kind 'non-holder'
        Assert-IdfInt $seat.Ctx.MicrosoftAgentInteractions 6 'a readable positive'
    }
}

Describe 'MicrosoftAgentInteractions -- the metric table row, by structure: its place, family, entry key, noun phrases and Clause flag' {
    # The private table read as it stands (the BEHAVIOUR of the row is pinned in the Describe below through the readers, so that a reordered or retitled structure pin cannot be the only guard).
    It 'the use table ends with the first-party agent row: copilot family, its own entry key, the exact noun phrases, not a Power Platform clause metric' {
        $rows = @(InModuleScope Helpers { $script:AuditLogUseMetrics })
        $rows.Count | Should -Be 6 -Because 'the five metrics of audit-log PR 2 and the first-party agent count'
        @($rows | ForEach-Object { $_.Name }) | Should -Be @('PpAppLaunches', 'PpFlowAuthoringEvents', 'PpAgentInteractions', 'PpAgentAuthoringEvents', 'CopilotInteractions', 'MicrosoftAgentInteractions')
        $last = $rows[$rows.Count - 1]
        $last.Name | Should -BeExactly 'MicrosoftAgentInteractions'
        $last.Family | Should -BeExactly 'copilot'
        $last.EntryKey | Should -BeExactly 'MicrosoftAgentInteractions'
        $last.Singular | Should -BeExactly 'interaction with Microsoft first-party agents'
        $last.Plural | Should -BeExactly 'interactions with Microsoft first-party agents'
        $last.Clause | Should -BeOfType ([bool])
        $last.Clause | Should -BeFalse -Because 'it is not a Power Platform metric: the clause requests Clause rows only'
        @($rows | Where-Object { $_.Clause } | ForEach-Object { $_.Name }) | Should -Be @('PpAppLaunches', 'PpFlowAuthoringEvents', 'PpAgentInteractions', 'PpAgentAuthoringEvents')
    }
}

Describe 'MicrosoftAgentInteractions -- human workload activity through the one metric table: the phrase, its place in the join, its family and the human-use builder' {
    It 'an agent-only seat of a confirmed copilot family is a person at work; its unconfirmed twin, one where only the other two families are confirmed and an unloaded collection are not' {
        $entry = New-IdfEntry -Agent 6
        $confirmed = New-IdfTenant -Entry $entry -Confirmed @('copilot')
        $seat = New-IdfSeat -Tenant $confirmed -Kind 'non-holder'
        Assert-IdfDecision (Test-AuditLogHumanUse -Ctx $seat.Ctx -Tenant $confirmed) $true 'confirmed copilot family'
        foreach ($case in @(
                @{ Name = 'the unconfirmed twin'; Tenant = (New-IdfTenant -Entry $entry -Confirmed @()) }
                @{ Name = 'only powerapps and flow confirmed'; Tenant = (New-IdfTenant -Entry $entry -Confirmed @('powerapps', 'flow')) }
                @{ Name = 'an unloaded collection'; Tenant = (New-IdfTenant -Entry $entry -Confirmed @('copilot') -Loaded $false) })) {
            Assert-IdfDecision (Test-AuditLogHumanUse -Ctx $seat.Ctx -Tenant $case.Tenant) $false $case.Name
            Assert-IdfBlank (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $case.Tenant) $case.Name
        }
    }

    It 'the phrase for a count of <Count> reads "<Phrase>" (singular at one, plural otherwise, the window phrase of the copilot family)' -ForEach @(
        @{ Count = 1; Phrase = '1 interaction with Microsoft first-party agents observed in the last 90 days' }
        @{ Count = 6; Phrase = '6 interactions with Microsoft first-party agents observed in the last 90 days' }
        @{ Count = 40; Phrase = '40 interactions with Microsoft first-party agents observed in the last 90 days' }
    ) {
        $tenant = New-IdfTenant -Entry (New-IdfEntry -Agent $Count) -Confirmed @('copilot')
        $seat = New-IdfSeat -Tenant $tenant -Kind 'non-holder'
        (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant) | Should -BeExactly $Phrase
    }

    It 'the phrase joins the sixth leg LAST, after the Copilot interactions, in "A, B and C" form' {
        $tenant = New-IdfTenant -Confirmed $script:idfAll
        $everything = New-IdfEntry -Agent 6 -Set @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 5 }
        $tenant['AuditLogProfile'] = @{ $script:idfUpn = $everything }
        $seat = New-IdfSeat -Tenant $tenant -Kind 'holder'
        (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant) | Should -BeExactly '3 Power Apps launches, 2 flow authoring events, 4 agent interactions, 1 agent authoring event, 5 Copilot interactions and 6 interactions with Microsoft first-party agents observed in the last 90 days'
        # two legs: after the Copilot interactions, "A and B"
        $two = New-IdfTenant -Entry (New-IdfEntry -Agent 6 -Set @{ CopilotInteractions = 5 }) -Confirmed @('copilot')
        $twoSeat = New-IdfSeat -Tenant $two -Kind 'non-holder'
        (Get-AuditLogUseItem -Ctx $twoSeat.Ctx -Tenant $two) | Should -BeExactly '5 Copilot interactions and 6 interactions with Microsoft first-party agents observed in the last 90 days'
    }

    It 'the scope: -Families copilot includes it, -Families powerapps and flow do not, and -Metrics selects it alone' {
        $tenant = New-IdfTenant -Confirmed $script:idfAll
        $entry = New-IdfEntry -Agent 6 -Set @{ AppLaunches = 3; AgentInteractions = 4; CopilotInteractions = 5 }
        $tenant['AuditLogProfile'] = @{ $script:idfUpn = $entry }
        $seat = New-IdfSeat -Tenant $tenant -Kind 'non-holder'
        (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant -Families @('copilot')) | Should -BeExactly '4 agent interactions, 5 Copilot interactions and 6 interactions with Microsoft first-party agents observed in the last 90 days'
        (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant -Families @('powerapps')) | Should -BeExactly '3 Power Apps launches observed in the last 90 days'
        Assert-IdfBlank (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant -Families @('flow')) 'the flow family has no count on this seat'
        (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant -Metrics @('MicrosoftAgentInteractions')) | Should -BeExactly '6 interactions with Microsoft first-party agents observed in the last 90 days'
        (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant -Metrics @('CopilotInteractions')) | Should -BeExactly '5 Copilot interactions observed in the last 90 days'
        Assert-IdfBlank (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant -Metrics @('PpAgentAuthoringEvents')) 'a metric the seat has no count of'
    }

    It 'the count follows the COPILOT family confirmation: confirmed alone it counts, with only the other two families confirmed it does not' {
        $entry = New-IdfEntry -Agent 6
        foreach ($case in @(
                @{ Confirmed = @('copilot'); Expect = $true }
                @{ Confirmed = @('powerapps', 'flow'); Expect = $false }
                @{ Confirmed = @('powerapps'); Expect = $false })) {
            $tenant = New-IdfTenant -Entry $entry -Confirmed $case.Confirmed
            $seat = New-IdfSeat -Tenant $tenant -Kind 'non-holder'
            Assert-IdfDecision (Test-AuditLogHumanUse -Ctx $seat.Ctx -Tenant $tenant) $case.Expect "confirmed: $($case.Confirmed -join ', ')"
        }
    }

    It 'the human-use builder of 130 and 135 lists it inside its ONE audit item, last, and nothing else for an agent-only seat' {
        $tenant = New-IdfTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @('copilot')
        $seat = New-IdfSeat -Tenant $tenant -Kind 'non-holder'
        $items = @(Get-HumanAppUseEvidence -Ctx $seat.Ctx -Tenant $tenant)
        $items.Count | Should -Be 1
        $items[0] | Should -BeExactly '6 interactions with Microsoft first-party agents observed in the last 90 days'
        # beside the other legs it is part of the same single item, not an item of its own
        $mixed = New-IdfTenant -Entry (New-IdfEntry -Agent 6 -Set @{ AppLaunches = 3; CopilotInteractions = 5 }) -Confirmed $script:idfAll
        $mixedSeat = New-IdfSeat -Tenant $mixed -Kind 'non-holder'
        $mixedItems = @(Get-HumanAppUseEvidence -Ctx $mixedSeat.Ctx -Tenant $mixed)
        $mixedItems.Count | Should -Be 1 -Because 'the audit log is listed once however many legs are positive'
        $mixedItems[0] | Should -BeExactly '3 Power Apps launches, 5 Copilot interactions and 6 interactions with Microsoft first-party agents observed in the last 90 days'
    }
}

Describe 'MicrosoftAgentInteractions -- the readers that must NOT see it: the Power Platform clause, the F1 readers, the veto, the Copilot statistics and the summary state' {
    It 'on an agent-only seat of a confirmed family (coverage <Coverage>) the clause, the F1 phrase and the F1 block read nothing of it' -ForEach @(
        @{ Coverage = $false; ExpectedState = 'ObservedZero' }
        @{ Coverage = $true; ExpectedState = 'MeasuredZero' }
    ) {
        $tenant = New-IdfTenant -Entry (New-IdfEntry -Agent 6) -Confirmed $script:idfAll -Coverage $Coverage
        $seat = New-IdfSeat -Tenant $tenant -Kind 'holder'
        # non-vacuity: the seat IS a person at work by the shared check, so every "nothing" below comes from the reader and not from the seat
        Assert-IdfDecision (Test-AuditLogHumanUse -Ctx $seat.Ctx -Tenant $tenant) $true 'the seat is at work'
        foreach ($asked in @(@('copilot'), @('powerapps', 'flow', 'copilot'))) {
            $answer = Get-PowerPlatformUseClause -Ctx $seat.Ctx -Tenant $tenant -Families $asked
            $answer.State | Should -BeExactly $ExpectedState -Because "the clause requests Clause rows only (families $($asked -join ', ')); the first-party agent count is none of them"
            Assert-IdfBlank $answer.Use 'the clause names no use'
        }
        Assert-IdfBlank (Get-AuditLogF1RightsItem -Ctx $seat.Ctx -Tenant $tenant) 'the F1 rights phrase'
        Assert-IdfBlank (Get-AuditLogF1RightsItem -Ctx $seat.Ctx -Tenant $tenant -AuthoringOnly) 'the F1 authoring phrase'
        Assert-IdfDecision (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $seat.Ctx -Tenant $tenant -SourceSku 'DESKLESSPACK') $false 'the F1 block: a first-party agent interaction is not an authoring event'
    }

    It 'on an agent-only seat of a confirmed family (coverage <Coverage>) the veto is false and the Copilot statistics read no interaction, host or sentence: state <UseState>' -ForEach @(
        @{ Coverage = $false; UseState = 'ObservedZero'; SummaryState = 'Observed' }
        @{ Coverage = $true; UseState = 'MeasuredZero'; SummaryState = 'Measured' }
    ) {
        $tenant = New-IdfTenant -Entry (New-IdfEntry -Agent 6) -Confirmed $script:idfAll -Coverage $Coverage
        $seat = New-IdfSeat -Tenant $tenant -Kind 'holder'
        Assert-IdfDecision (Test-AuditLogCopilotPromptVerified -Ctx $seat.Ctx -Tenant $tenant) $false 'the veto: a first-party agent interaction is no verified prompt'
        $use = Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $tenant
        $use.State | Should -BeExactly $UseState
        $use.State | Should -Not -BeExactly 'Positive'
        # a measured zero is the number 0 on the members the stamper wrote as a zero, and blank where it wrote nothing
        if ($UseState -eq 'MeasuredZero') {
            Assert-IdfInt $use.Interactions 0 'the Copilot interactions'
            Assert-IdfInt $use.Grounded 0 'the grounded interactions'
        }
        else {
            Assert-IdfBlank $use.Interactions 'the Copilot interactions'
            Assert-IdfBlank $use.Grounded 'the grounded interactions'
        }
        foreach ($member in 'Prompts', 'Hosts', 'Sentence', 'HostSentence') { Assert-IdfBlank $use[$member] "Get-AuditLogCopilotUse.$member" }
        Assert-IdfInt (Get-AuditLogCopilotHostCount -Ctx $seat.Ctx -Tenant $tenant -Host 'Teams') 0 'the Teams host count'
        Assert-IdfInt (Get-AuditLogCopilotHostCount -Ctx $seat.Ctx -Tenant $tenant -Host 'Word') 0 'the Word host count'
        # the tenant-wide summary state does not depend on the profile at all: it is the one an empty profile gives
        $twinTenant = New-IdfTenant -Entry $null -Confirmed $script:idfAll -Coverage $Coverage
        $stateNow = Get-AuditLogCopilotSummaryState -Tenant $tenant
        $stateTwin = Get-AuditLogCopilotSummaryState -Tenant $twinTenant
        $stateNow.State | Should -BeExactly $SummaryState
        foreach ($key in 'State', 'Reason', 'Window') { $stateNow[$key] | Should -BeExactly $stateTwin[$key] -Because "the summary state's $key is unchanged by the first-party agent count" }
    }

    It 'a mixed seat -- verified Copilot prompts, interactions and first-party agent interactions -- is Copilot use from the prompts and the Copilot interactions ALONE: the intensity sentence and the veto never count the agent interactions' {
        $entry = New-IdfEntry -Agent 6 -Set @{ CopilotInteractions = 5; CopilotPrompts = 3; CopilotPromptsVerified = $true; CopilotDaysActive = 2; CopilotDaysVerified = $true; CopilotHosts = 'Teams 2; Word 3' }
        $tenant = New-IdfTenant -Entry $entry -Confirmed $script:idfAll -Coverage $true
        $seat = New-IdfSeat -Tenant $tenant -Kind 'holder'
        Assert-IdfDecision (Test-AuditLogCopilotPromptVerified -Ctx $seat.Ctx -Tenant $tenant) $true 'the veto reads the prompts'
        $use = Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $tenant
        $use.State | Should -BeExactly 'Positive'
        Assert-IdfInt $use.Interactions 5 'the Copilot interactions do not include the 6 first-party agent interactions'
        $use.Sentence | Should -BeExactly 'The audit log shows 5 Copilot interactions on 2 days observed in the last 90 days, 3 prompts.'
        $use.Sentence | Should -Not -Match 'first-party' -Because 'the intensity sentence is about Microsoft 365 Copilot'
        Assert-IdfInt (Get-AuditLogCopilotHostCount -Ctx $seat.Ctx -Tenant $tenant -Host 'Teams') 2 'the host count follows the stamped host list alone'
        # the F1 phrase names launches, flow events and authoring only -- the agent count is on the seat and stays out
        Assert-IdfBlank (Get-AuditLogF1RightsItem -Ctx $seat.Ctx -Tenant $tenant) 'the F1 rights phrase of a seat with no launch, flow event or authoring event'
        # the evidence phrase DOES name it (it is a person at work), after the Copilot interactions
        (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant) | Should -BeExactly '5 Copilot interactions and 6 interactions with Microsoft first-party agents observed in the last 90 days'
    }
}

Describe 'Column 122 -- Microsoft First-Party Agent Interactions is written for EVERY account (DC), after column 121, and left out of the customer workbook' {
    It 'a <Kind> seat with a positive count shows it in column 122: the same [int] on both, though the seven Copilot columns are blank for the non-holder' -ForEach @(
        @{ Kind = 'holder' }, @{ Kind = 'non-holder' }
    ) {
        $tenant = New-IdfTenant -Entry (New-IdfEntry -Agent 6 -Set @{ CopilotInteractions = 5; CopilotPrompts = 3; CopilotHosts = 'Teams 5' }) -Confirmed @()
        $seat = New-IdfSeat -Tenant $tenant -Kind $Kind
        Assert-IdfInt $seat.Row.'Microsoft First-Party Agent Interactions' 6 'column 122 does not depend on the licence'
        if ($Kind -eq 'holder') { Assert-IdfInt $seat.Row.'Copilot Interactions' 5 'the holder''s Copilot Interactions column' }
        else { Assert-IdfBlank $seat.Row.'Copilot Interactions' 'the non-holder''s Copilot Interactions column (the Copilot columns follow the licence)' }
    }

    It 'a <Kind> seat with no entry in a measurable collection shows a measured [int] 0 in column 122, and a blank where nothing was read' -ForEach @(
        @{ Kind = 'holder' }, @{ Kind = 'non-holder' }
    ) {
        $measurable = New-IdfTenant -Entry $null -Confirmed @('copilot') -Coverage $true
        Assert-IdfInt (New-IdfSeat -Tenant $measurable -Kind $Kind).Row.'Microsoft First-Party Agent Interactions' 0 'a measured zero'
        $unmeasured = New-IdfTenant -Entry $null -Confirmed @('copilot') -Coverage $false
        Assert-IdfBlank (New-IdfSeat -Tenant $unmeasured -Kind $Kind).Row.'Microsoft First-Party Agent Interactions' 'nothing read'
    }

    It 'the row has 122 columns, column 122 is the LAST one and follows Copilot Other Interactions directly' {
        $seat = New-IdfSeat -Tenant (New-IdfTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @())
        $names = @($seat.Row.PSObject.Properties.Name)
        $names.Count | Should -Be 122
        $names[121] | Should -BeExactly 'Microsoft First-Party Agent Interactions'
        $names[120] | Should -BeExactly 'Copilot Other Interactions'
    }

    It 'the CSV carries the header last and the cell survives the file: a non-holder row written first (row zero decides the header) then a holder row' {
        $folder = Join-Path $TestDrive 'idf-csv'
        $plainTenant = New-IdfTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @()
        $zeroTenant = New-IdfTenant -Entry $null -Confirmed @()
        $rows = @(
            (New-IdfSeat -Tenant $zeroTenant -Kind 'non-holder').Row
            (New-IdfSeat -Tenant $plainTenant -Kind 'non-holder').Row
            (New-IdfSeat -Tenant $plainTenant -Kind 'holder').Row
        )
        $path = Export-LicenseOptimizationCsv -Rows $rows -OutputFolder $folder -Timestamp '20261024_100000'
        $header = [System.IO.File]::ReadAllLines($path)[0]
        $header | Should -Match '"Copilot Other Interactions","Microsoft First-Party Agent Interactions"$'
        $back = @(Import-Csv -LiteralPath $path)
        $back.Count | Should -Be 3
        $back[0].'Microsoft First-Party Agent Interactions' | Should -BeExactly '' -Because 'row zero read nothing'
        $back[1].'Microsoft First-Party Agent Interactions' | Should -BeExactly '6' -Because 'the non-holder row keeps its count'
        $back[2].'Microsoft First-Party Agent Interactions' | Should -BeExactly '6' -Because 'the holder row keeps its count'
    }

    It 'the customer workbook list holds it: M365-SummaryXLS.ps1 hides Savings Breakdown and exactly the fourteen audit-log columns the row builder writes after column 108, in order' {
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:idfRoot 'M365-SummaryXLS.ps1'), [ref]$tokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0 -Because 'the script must parse for its list to be read'
        $assignments = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$customerHiddenColumns' }, $true))
        $assignments.Count | Should -Be 1 -Because 'the script names its hidden columns once'
        $hidden = @($assignments[0].Right.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { $_.Value })
        $seat = New-IdfSeat -Tenant (New-IdfTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @())
        $names = @($seat.Row.PSObject.Properties.Name)
        $after = [array]::IndexOf($names, 'Unassessed Licence Claimed (EUR)') + 1
        $auditColumns = @($names[$after..($names.Count - 1)])
        $auditColumns.Count | Should -Be 14 -Because 'non-vacuity: the thirteen of audit-log PR 1 and the first-party agent column'
        $auditColumns | Should -Contain 'Microsoft First-Party Agent Interactions'
        $hidden.Count | Should -Be 15
        $hidden[0] | Should -BeExactly 'Savings Breakdown'
        @($hidden[1..14]) | Should -Be $auditColumns -Because 'a column the row builder appends after column 108 is hidden from the customer by decision: add it to the list, or change this pin on purpose'
    }
}

# ---- Task 3 (scenario 100 and the consumer census) Describes go below this line ----
