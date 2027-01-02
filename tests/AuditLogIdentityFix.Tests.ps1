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
# 2026-10-25, the confirming commit (flow and copilot confirmed): the metric PpAgentInteractions (Copilot Studio agent interactions) is HELD, so its positive is never eligible -- not human use, not in the
# evidence phrase, not a first-party agent count. The cases below that used a Copilot Studio agent interaction as one leg of a phrase therefore name the other legs only, a seat with that count alone is the
# seat with no audit data, and the generic paths are carried by non-held metrics of the same family (agent authoring, Copilot interactions, first-party agent interactions).
#
# Task 3 (scenario 100 and the consumer census) adds, below the marker at the end of the file, six Describes, all through the REAL code (the real store, the real stamper, the real Evaluate blocks via
# Invoke-Scenarios, the scenario error total asserted on every run):
#   * Test-AuditLogFirstPartyAgentUse, the one Helpers reader that says the confirmed log shows first-party agent interactions (a real boolean, true only for an eligible positive of a confirmed copilot
#     family). Scenario 100 asks it, and the scenario pin of tests/AuditLogKeepSignals.Tests.ps1 bans a scenario from naming the metric, so the name lives in Helpers once.
#   * Scenario 100's COPILOT_WATCHLIST card (owner decisions ID-8 and DB): an idle holder whose confirmed log shows only first-party agent interactions takes the Savings-0 watchlist card with the evidence sentence
#     and the owner's caveat, in the measured and in the unavailable-report form; the unconfirmed twin, the seat with no audit data and every card the caveat does not concern are MERGED MASTER'S card byte for byte
#     (scenario 100 as `git show` reads it at the commit PR #367 merged as, run through the same Evaluate on the same seat), and a verified prompt beside the agent count is COPILOT_ACTIVE from the prompts alone.
#   * ID-6, the owner's regression pins from RAW alias records (Apps-in-Outlook records with prompt flags and no prompt; a Bizchat record with a prompt), through the real store.
#   * C3, the observed alias against Learn's form through aggregation, stamping and the consumers (100, 090, 091, 256), and a first-party agent record hosted in Teams.
#   * The consumer census: an agent-only CONFIRMED seat against its UNCONFIRMED twin for every consumer of the shared human-use check (050, 170, 125, 265, 130, 135, 095, 100) and the consumers that must not move
#     (080, 081, 265's F1 card, 090, 091, 256, 050's Power Platform note).
#   * Scenario 100's source: the caveat is decided by the Helpers reader and spliced into the one string both WATCHLIST forms carry.
# Mutants: ~/.claude/tools/mutants/AuditLogIdentityFix-T3.mutants.ps1 (ID-M13 and its variants, ID-T3-n). Needs git for the master twin (the mutation runner's -Include names '.git').

BeforeAll {
    Set-StrictMode -Version Latest
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\AuditLogCollection.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    $script:idfRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:idfUpn = 'testuser@contoso.com'
    $script:idfColumn = 'Microsoft First-Party Agent Interactions'
    $script:idfAll = [string[]]@('powerapps', 'flow', 'copilot')
    $script:idfHolderSkus = [string[]]@('SPE_E3', 'Microsoft_365_Copilot')
    $script:idfPlainSkus = [string[]]@('SPE_E3')
    $script:idfInventory = @{ LkpCloudPcType = @{}; LkpCloudPcLastActive = @{}; LkpCloudPcDeviceName = @{}; CloudLicensingData = $null; UserDisabledPlansMap = @{} }
    # Test-HoldsCopilotLicence (which Build-UserRow asks) reads the module-scope catalogue Initialize-SkuData loads; load the real one and give the module-scope variable back afterwards.
    $script:idfSavedCatalogue = & (Get-Module Helpers) { $script:SkuData }
    $script:idfSkuData = Initialize-SkuData -ScriptRoot $script:idfRoot -WarningAction SilentlyContinue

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
    # confirmation list ($null leaves the key OUT, @() is the empty list, the real one until 2026-10-25). -Loaded is passed as it is (a test hands it $false, $null or the text 'True'), -NoLoadedKey and -NoProfileKey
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

    # ---- Task 3: raw audit records, scenarios, seats and real runs (scenario 100 and the consumer census) --------------------------------------------------------------------------------
    # The idiom of tests/AuditLogKeepSignals.Tests.ps1 and tests/AuditLogCopilotIntensity.Tests.ps1, re-made here because a function parked in another container is invisible to this one. Every card
    # below is the REAL Evaluate of a scenario file on a seat the REAL stamper (Set-AuditLogContextFields) stamped, run through the real Invoke-Scenarios with the scenario error total asserted: an
    # unresolved command inside an Evaluate block is swallowed as a skipped scenario, so a card that is missing would otherwise read as "no card" for the wrong reason.
    $script:idfNow = [datetime]::new(2026, 10, 18, 12, 0, 0, [System.DateTimeKind]::Utc)
    $script:idfScenarioCache = @{}
    # The merge commit of PR #367, the base this fix was cut from: scenario 100 as it stood before Task 3, read with `git show` (the twin every "master's card" claim below compares with).
    $script:idfMasterCommit = '0b4be729'
    $script:idfCopilotBusiness = [string[]]@('SPB', 'MICROSOFT_365_COPILOT_FOR_BUSINESS')
    $script:idfCopilotEnterprise = [string[]]@('SPE_E3', 'Microsoft_365_Copilot')
    $script:idfWorking = @{ HasAnyActivity = $true; EmailSend = 60; EmailReceive = 40; EmailTotal = 100; TeamsChatMsg = 12 }
    $script:idfNoMailbox = @{ MailboxType = ''; MailboxLocation = 'None'; HasExchangeEntitlement = $false; MailboxSizeMB = $null }
    # The two sentences of the identity fix the cards below carry (owner decisions ID-8 and DB), written out once here and never derived from the code under test.
    $script:idfEvidence6 = 'The audit log shows 6 interactions with Microsoft first-party agents observed in the last 90 days.'
    $script:idfCaveat = 'The interactions with Microsoft first-party agents show activity, but do not establish use of the paid Microsoft 365 Copilot license.'
    $script:idfNoneOf = 'None of the Copilot interactions is a verified prompt.'

    # A Graph auditLogRecord as Invoke-MgGraphRequest returns it, for the testuser: -Identity '' leaves the AppIdentity out (a HOST-ONLY record), -Messages is the message list (one prompt is
    # @(@{ Id = 'p'; isPrompt = $true })), -Operation 'BotCreate' an authoring record, -Licence the CopilotEventData.LicenseType the first probe showed (it decides nothing, ID-4).
    function script:New-IdfRecord {
        param(
            [Parameter(Mandatory)] [string]$Id,
            [string]$Identity = 'Copilot.MicrosoftCopilot.Microsoft365Copilot',
            [string]$AppHost = 'Word',
            $Messages = $null,
            [string]$Operation = 'CopilotInteraction',
            [string]$UserType = 'regular',
            [string]$Licence = '',
            [hashtable]$Extra = @{},
            $At = $script:idfNow
        )
        $eventData = @{ AppHost = $AppHost }
        if ($null -ne $Messages) { $eventData['Messages'] = $Messages }
        if (-not [string]::IsNullOrEmpty($Licence)) { $eventData['LicenseType'] = $Licence }
        foreach ($key in $Extra.Keys) { $eventData[$key] = $Extra[$key] }
        $auditData = @{ CopilotEventData = $eventData }
        if (-not [string]::IsNullOrEmpty($Identity)) { $auditData['AppIdentity'] = $Identity }
        return @{ id = $Id; createdDateTime = $At; operation = $Operation; userPrincipalName = $script:idfUpn; userType = $UserType; service = 'Test'; auditData = $auditData }
    }

    # The finalized profile of some copilot-family records, through the real store: upn -> entry.
    function script:Get-IdfProfile {
        param([Parameter(Mandatory)] [object[]]$Records)
        $store = New-AuditLogProfileStore
        $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($record in $Records) { [void](Add-AuditLogRecord -Store $store -Family 'copilot' -Record $record -SeenIds $seen) }
        return (Complete-AuditLogProfile -Store $store)
    }

    # The TenantContext a scenario reads: the audit-log keys of New-IdfTenant (left out with -NoAudit: a tenant as it was before the collector) plus the report tokens, the catalogue and the Exchange flags
    # the scenarios look at. -Entry is the account's profile entry; -UseProfileValue/-ProfileValue hand the whole profile over (the one Get-IdfProfile built from raw records). -CopilotUnavailable withholds
    # the Copilot usage report token (scenario 100's unavailable-report forms); -Partial reads every family 63 of the 90 days; -ExoUnverified is a run whose Exchange Online data was not read.
    function script:New-IdfScenarioTenant {
        param(
            $Entry = $null,
            $Confirmed = @('copilot'),
            [bool]$Coverage = $false,
            $Loaded = $true,
            [switch]$NoAudit,
            [switch]$Partial,
            [switch]$CopilotUnavailable,
            [switch]$ExoUnverified,
            [switch]$UseProfileValue,
            $ProfileValue = $null
        )
        $available = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
        if ($CopilotUnavailable) { $available = @($available | Where-Object { $_ -ne 'CopilotData' }) }
        $tenant = @{
            AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:idfSkuData; AvailableData = $available; ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
            UserDisabledPlansMap = @{ $script:idfUpn = @() }; UserLicenseOffTokensMap = @{}; Lookups = @{ Activations = @{} }; ExoConnected = (-not $ExoUnverified)
            # A completed DLP read with no policy: unread, a suite or Plan 2 downgrade is held (Get-LoaExchangeDlpGate).
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0; DlpUserScope = @{}; DlpSenderGroups = @{}; SensitivityLabelsLoaded = $false; RetentionPoliciesLoaded = $false }
        }
        if (-not $ExoUnverified) { $tenant['ExoDataPopulated'] = $true }
        if ($NoAudit) { return $tenant }
        $days = $(if ($Partial) { 63 } else { 90 })
        $auditArguments = @{ Confirmed = $Confirmed; Coverage = $Coverage; Loaded = $Loaded; Complete = (-not $Partial); DaysRead = $days }
        if ($UseProfileValue) { $auditArguments['UseProfileValue'] = $true; $auditArguments['ProfileValue'] = $ProfileValue } else { $auditArguments['Entry'] = $Entry }
        $audit = New-IdfTenant @auditArguments
        foreach ($key in $audit.Keys) { $tenant[$key] = $audit[$key] }
        return $tenant
    }

    # A licensed, enabled member the way the scenarios read one: the licences' catalogue tokens in EffectiveSkuSet, their price in the cost, a mailbox, sign-in data loaded. -Set puts values on the context
    # AFTER it is built (activity, guest flags, forwarding ...). The three policy fields are '' (the BF-126 fixture contract).
    function script:New-IdfScenarioSeat {
        param([string[]]$Skus = @('SPE_E3'), [int]$SignInDays = 15, [int]$MailboxMB = 1500, [hashtable]$Set = @{})
        $seat = [UserContext]::new()
        $seat.UPN = $script:idfUpn
        $seat.IsLicensed = $true
        $seat.IsAccountEnabled = $true
        [decimal]$monthly = 0
        $seat.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($held in $Skus) {
            foreach ($token in (@($held) + @(@($script:idfSkuData.SuiteIncludes[$held]) | Where-Object { $_ }))) { [void]$seat.EffectiveSkuSet.Add($token) }
            $monthly += [decimal](Get-SkuMonthlyPrice $held)
        }
        $seat.SkuList = [string[]]$Skus
        $seat.MonthlyCost = [math]::Round($monthly, 2)
        $seat.AnnualCost = [math]::Round($monthly * 12, 2)
        $seat.LicenseFriendly = ($Skus -join '+')
        $seat.SignInDataLoaded = $true
        $seat.LastSignIn = '2025-03-01'
        $seat.DaysSinceSignIn = $SignInDays
        $seat.CaPolicies = ''
        $seat.RiskPolicies = ''
        $seat.MdoPolicyCoverage = ''
        $seat.ForwardingTarget = ''
        $seat.MailboxType = 'UserMailbox'
        $seat.MailboxLocation = 'Cloud'
        $seat.MailboxSizeMB = $MailboxMB
        $seat.HasExchangeEntitlement = $true
        $seat.ActiveUser = [pscustomobject]@{ 'User Principal Name' = $script:idfUpn }
        $seat.MissingDataSources = [string[]]@()
        # The account's own row in the usage report, with no activity on it (audit finding 31: a missing row is said on the card).
        $seat.CopilotUsage = [pscustomobject]@{ 'Report Refresh Date' = '2026-10-16'; 'Report Period' = '90'; 'Last Activity Date' = '' }
        foreach ($name in $Set.Keys) { $seat.$name = $Set[$name] }
        return $seat
    }

    # The seats of the consumers, one function each (scenario 100: an idle Copilot holder; 050 and 170: an idle member; 080, 081, 265: the grid's F1-fit shape; 125: a guest holding Power BI Pro
    # alone with no mailbox; 130 and 135: a licensed seat read through POP3 or forwarding all mail; 090, 091, 256: the Teams seats of tests/Scenarios.Tests.ps1 (BF-057); 095: an add-on holder active elsewhere).
    function script:New-IdfCopilotSeat {
        param([string[]]$Skus = $script:idfCopilotBusiness, [hashtable]$Set = @{})
        return (New-IdfScenarioSeat -Skus $Skus -SignInDays 15 -MailboxMB 1500 -Set $Set)
    }
    function script:New-IdfIdleSeat {
        param([int]$MailboxMB = 1500, [string[]]$Skus = @('SPE_E3'), [hashtable]$Set = @{})
        return (New-IdfScenarioSeat -Skus $Skus -SignInDays 200 -MailboxMB $MailboxMB -Set $Set)
    }
    function script:New-IdfF1Seat {
        param([string[]]$Skus = @('SPE_E3'), [hashtable]$Set = @{})
        # A Windows VDA license (no list price) keeps the Azure Virtual Desktop rights, so card 265's other guards stay the subject here (finding 17).
        if ($Skus -contains 'SPE_F1') { $Skus = @($Skus) + 'E3_VDA_only' }
        $seat = New-IdfScenarioSeat -Skus $Skus -SignInDays 15 -MailboxMB 1
        $seat.UsesWeb = $true
        $seat.M365App = [pscustomobject]@{ 'User Principal Name' = $script:idfUpn }
        $seat.HasAnyActivity = $true
        $seat.EmailTotal = 0
        $seat.EmailRead = 0
        $seat.ODTotal = 0
        $seat.SPTotal = 0
        # Card 265 reads a measured zero and the stored mail size before it moves a mailbox to F1 (owner, 2026-12-14).
        $seat.Email = [pscustomobject]@{ 'User Principal Name' = $script:idfUpn; 'Send Count' = '0'; 'Receive Count' = '0'; 'Read Count' = '0' }
        $seat.Mailbox = [pscustomobject]@{ 'User Principal Name' = $script:idfUpn; 'Storage Used (Byte)' = '1048576' }
        $seat.OneDrive = [pscustomobject]@{ 'User Principal Name' = $script:idfUpn }
        foreach ($name in $Set.Keys) { $seat.$name = $Set[$name] }
        return $seat
    }
    function script:New-IdfGuestSeat {
        $seat = New-IdfScenarioSeat -Skus @('POWER_BI_PRO') -SignInDays 15 -MailboxMB 2000 -Set (@{ IsGuest = $true; UserType = 'Guest'; IsGuestWithLicense = $true } + $script:idfNoMailbox)
        $seat.Capabilities = Merge-UserCapabilities -SkuList $seat.SkuList
        return $seat
    }
    function script:New-IdfLegacySeat {
        param([ValidateSet('pop3', 'outlook')] [string]$Client = 'pop3', [ValidateSet('none', 'low', 'dormant')] [string]$Forward = 'none')
        $seat = New-IdfScenarioSeat -Skus @('SPE_E3') -SignInDays 10 -MailboxMB 1500
        $seat.Mailbox = [pscustomobject]@{ 'User Principal Name' = $script:idfUpn }
        $seat.Email = [pscustomobject]@{ 'User Principal Name' = $script:idfUpn }
        $seat.HasTeamsEntitlement = $false
        $seat.EmailSend = 50
        $seat.EmailReceive = 100
        $seat.EmailTotal = 150
        $seat.HasAnyActivity = $true
        $seat.EmailIntensity = 'Low'
        if ($Client -eq 'pop3') {
            $seat.EmailApp = [pscustomobject]@{ 'POP3 App' = 'True' }
            $seat.EmailClientsStr = 'POP3'
        }
        else {
            $seat.EmailApp = [pscustomobject]@{ 'Outlook For Windows' = 'True' }
            $seat.EmailClientsStr = 'Outlook Windows'
        }
        if ($Forward -ne 'none') {
            $seat.ForwardingTarget = 'ext@partner.example'
            # A forward that only receives: one that sends is held (audit finding 29).
            $seat.EmailSend = 0; $seat.EmailTotal = 100
            $seat.Email = [pscustomobject]@{ 'User Principal Name' = $script:idfUpn; 'Send Count' = '0'; 'Receive Count' = '100'; 'Read Count' = '0' }
            $seat.ForwardingIsExternal = $true
            $seat.DeliverAndForward = $false
        }
        if ($Forward -eq 'dormant') {
            $seat.IsDormant = $true
            $seat.LastSignIn = '2025-01-01'
            $seat.DaysSinceSignIn = 200
        }
        return $seat
    }
    function script:New-IdfTeamsSeat {
        param([ValidateSet('090', '091', '256')] [string]$Which)
        switch ($Which) {
            '090' { return (New-IdfScenarioSeat -Skus @('STANDARDPACK') -SignInDays 10 -Set @{ HasTeamsEntitlement = $true; TeamsTotal = 0 }) }
            '091' { return (New-IdfScenarioSeat -Skus @('Microsoft_Teams_EEA_New') -SignInDays 10 -Set @{ TeamsTotal = 0; EmailTotal = 0; ODTotal = 0; SPTotal = 0; UsesWeb = $false }) }
            '256' {
                return (New-IdfScenarioSeat -Skus @('SPE_E5') -SignInDays 10 -MailboxMB 1000 -Set @{
                        HasTeamsEntitlement = $true; TeamsTotal = 0; UsesDesktop = $false; UsesWeb = $false; UsesMobile = $false; SPTotal = 0; ODTotal = 0
                        EmailTotal = 150; HasAnyActivity = $true; HasArchiveMailbox = $false; IsLitigationHold = $false; ArchiveStatus = 'None'
                    })
            }
        }
    }
    function script:New-IdfAddOnSeat {
        param([string[]]$Skus, [hashtable]$Set = @{})
        return (New-IdfScenarioSeat -Skus $Skus -SignInDays 15 -MailboxMB 2000 -Set $Set)
    }

    # The scenario definition of one file, loaded once through the real Import-Scenarios (the cache is a table, so a lazy fill from inside an It reaches every later It).
    function script:Get-IdfScenario {
        param([Parameter(Mandatory)] [string]$File)
        if (-not $script:idfScenarioCache.ContainsKey('all')) { $script:idfScenarioCache['all'] = @(Import-Scenarios -Path (Join-Path $script:idfRoot 'scenarios')) }
        $matched = @($script:idfScenarioCache['all'] | Where-Object { $_._SourceFile -like "*$File" })
        if ($matched.Count -ne 1) { throw "non-vacuity: expected one scenario file matching *$File, found $($matched.Count)" }
        return $matched[0]
    }

    # One real run of the scenario files given (in priority order, through Invoke-Scenarios) over a seat the REAL stamper stamps first. -ByHand puts values on the seat BEFORE the stamping (a count a test
    # or a trait can put on a context). Returns { Recs; Tags; Seat; Tenant }.
    function script:Get-IdfRun {
        param([Parameter(Mandatory)] $Seat, [Parameter(Mandatory)] [hashtable]$Tenant, [Parameter(Mandatory)] [string[]]$Files, [hashtable]$ByHand = @{})
        foreach ($name in $ByHand.Keys) { $Seat.$name = $ByHand[$name] }
        Set-AuditLogContextFields -Ctx $Seat -Upn $script:idfUpn -Tenant $Tenant
        $scenarios = @($Files | ForEach-Object { Get-IdfScenario $_ } | Sort-Object { $_.Priority })
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $scenarios -Context $Seat -TenantContext $Tenant | Where-Object { $null -ne $_ })
        (Get-ScenarioErrorTotal) | Should -Be 0 -Because 'an unresolved command inside an Evaluate block is swallowed as a skipped scenario, so a missing card would read as "no card" for the wrong reason'
        return [pscustomobject]@{ Recs = $recs; Seat = $Seat; Tenant = $Tenant; Tags = @($recs | ForEach-Object { $_.Tag } | Sort-Object) }
    }

    # Scenario 100 as it stood at the merge of PR #367, read with `git show` and run through its own Evaluate on the same seat and tenant (the seat is stamped first). The definition is cached; the file is a
    # unique temp file removed at once, so no block's TestDrive is needed.
    function script:Get-IdfMasterDefinition {
        if (-not $script:idfScenarioCache.ContainsKey('master100')) {
            $lines = @(& git -C $script:idfRoot show "$($script:idfMasterCommit):scenarios/100-CopilotAdoption.ps1" 2>$null)
            if ($LASTEXITCODE -ne 0 -or $lines.Count -lt 100) { throw "non-vacuity: git show $($script:idfMasterCommit):scenarios/100-CopilotAdoption.ps1 failed (exit $LASTEXITCODE): the master twin would compare a tree with nothing" }
            $path = Join-Path ([System.IO.Path]::GetTempPath()) ('idf-master-100-' + [guid]::NewGuid().ToString('N') + '.ps1')
            try {
                [System.IO.File]::WriteAllText($path, ($lines -join "`n"), [System.Text.UTF8Encoding]::new($false))
                $definition = InModuleScope ScenarioEngine -Parameters @{ scenarioPath = $path } { param($scenarioPath) & $scenarioPath }
            }
            finally { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue }
            if ($definition -isnot [hashtable] -or $definition['Evaluate'] -isnot [scriptblock]) { throw 'non-vacuity: the master scenario 100 did not load as a definition' }
            $script:idfScenarioCache['master100'] = $definition
        }
        return $script:idfScenarioCache['master100']
    }
    function script:Get-IdfMasterRun {
        param([Parameter(Mandatory)] $Seat, [Parameter(Mandatory)] [hashtable]$Tenant, [hashtable]$Prior = @{})
        Set-AuditLogContextFields -Ctx $Seat -Upn $script:idfUpn -Tenant $Tenant
        $definition = Get-IdfMasterDefinition
        # Master's scenario writes amounts in the host culture and this tree's writes them invariant (finding 05b), so the twin runs under the invariant culture.
        $thread = [System.Threading.Thread]::CurrentThread; $saved = $thread.CurrentCulture
        try {
            $thread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
            $recs = @(& $definition['Evaluate'] $Seat $Prior $Tenant | Where-Object { $null -ne $_ })
        } finally { $thread.CurrentCulture = $saved }
        return [pscustomobject]@{ Recs = $recs; Seat = $Seat; Tenant = $Tenant; Tags = @($recs | ForEach-Object { $_.Tag } | Sort-Object) }
    }

    # The run's card of one tag ($null when there is none), the one card a run must hold, and what a card claims on the licences it holds (the FlaggedSkus stamp, '' when it stamps nothing).
    function script:Select-IdfRec {
        param($Run, [string]$Tag)
        $matched = @($Run.Recs | Where-Object { $_.Tag -eq $Tag })
        if ($matched.Count -eq 0) { return $null }
        return $matched[0]
    }
    function script:Get-IdfCard {
        param($Run, [string]$Tag)
        $cards = @($Run.Recs | Where-Object { $_.Tag -eq $Tag })
        $cards.Count | Should -Be 1 -Because "the run writes exactly one $Tag card (it wrote: $($Run.Tags -join ', '))"
        return $cards[0]
    }
    function script:Get-IdfStamp {
        param($Rec)
        if ($Rec.Metadata.ContainsKey('FlaggedSkus')) { return (@($Rec.Metadata['FlaggedSkus']) -join ',') }
        return ''
    }
    # Two runs are the same run: the same cards and, on each, the same figure, confidence, tier, category, stamp and text, byte for byte.
    function script:Assert-IdfSameRun {
        param($Actual, $Expected, [string]$What)
        ($Actual.Tags -join ',') | Should -BeExactly ($Expected.Tags -join ',') -Because "$What : the same cards fire"
        foreach ($tag in $Expected.Tags) {
            $actualCard = Select-IdfRec $Actual $tag
            $expectedCard = Select-IdfRec $Expected $tag
            $actualCard.Savings | Should -Be $expectedCard.Savings -Because "$What : $tag figure"
            $actualCard.Confidence | Should -BeExactly $expectedCard.Confidence -Because "$What : $tag confidence"
            $actualCard.Tier | Should -Be $expectedCard.Tier -Because "$What : $tag tier"
            $actualCard.Category | Should -BeExactly $expectedCard.Category -Because "$What : $tag category"
            (Get-IdfStamp $actualCard) | Should -BeExactly (Get-IdfStamp $expectedCard) -Because "$What : $tag stamp"
            $actualCard.Text | Should -BeExactly $expectedCard.Text -Because "$What : $tag text"
        }
    }
    # The four tenants of a census row: none (a tenant as it was before the collector: master), confirmed (an agent-only entry, the named families confirmed), unconfirmed (the same entry, nothing
    # confirmed: the real state until 2026-10-25) and quiet (an entry with NO agent count, the named families confirmed: the control that isolates the agent count as the only difference).
    function script:New-IdfCensusTenant {
        param([ValidateSet('none', 'confirmed', 'unconfirmed', 'quiet')] [string]$Kind, [string[]]$Families = @('copilot'), [bool]$Coverage = $false)
        switch ($Kind) {
            'none' { return (New-IdfScenarioTenant -NoAudit) }
            'confirmed' { return (New-IdfScenarioTenant -Entry (New-IdfEntry -Agent 6) -Confirmed $Families -Coverage $Coverage) }
            'unconfirmed' { return (New-IdfScenarioTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @() -Coverage $Coverage) }
            'quiet' { return (New-IdfScenarioTenant -Entry (New-IdfEntry -Agent 0) -Confirmed $Families -Coverage $Coverage) }
        }
    }
    # The four runs of one consumer (-Make builds a FRESH seat each time): { Master; Confirmed; Unconfirmed; Quiet }.
    function script:Get-IdfCensus {
        param([Parameter(Mandatory)] [scriptblock]$Make, [Parameter(Mandatory)] [string[]]$Files, [string[]]$Families = @('copilot'), [bool]$Coverage = $false)
        return [pscustomobject]@{
            Master      = Get-IdfRun (& $Make) (New-IdfCensusTenant none) $Files
            Confirmed   = Get-IdfRun (& $Make) (New-IdfCensusTenant confirmed -Families $Families -Coverage $Coverage) $Files
            Unconfirmed = Get-IdfRun (& $Make) (New-IdfCensusTenant unconfirmed -Families $Families -Coverage $Coverage) $Files
            Quiet       = Get-IdfRun (& $Make) (New-IdfCensusTenant quiet -Families $Families -Coverage $Coverage) $Files
        }
    }

    # The money parts of a Copilot card, formatted the way the scenario formats them (invariant culture, never typed).
    function script:Get-IdfCopilotMoney {
        param([string]$Sku = 'MICROSOFT_365_COPILOT_FOR_BUSINESS')
        $euro = [string][char]0x20AC
        $monthly = [decimal](Get-SkuMonthlyPrice $Sku)
        $annual = [math]::Round($monthly * 12, 2)
        return @{
            Tag    = "($euro$($monthly.ToString('N2', [cultureinfo]::InvariantCulture))/mo)"
            AtRisk = " At-risk spend: $euro$($monthly.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($euro$($annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
            Annual = $annual
        }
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
            @{ Kind = $kind; Name = 'an empty confirmation list (the real one until 2026-10-25)'; Confirmed = @(); Coverage = $true }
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
        # 2026-10-25, the Studio hold: the 4 Copilot Studio agent interactions are on the seat (retention is not eligibility) but the metric is HELD, so the join keeps the five other legs and the
        # first-party leg is still the LAST one.
        Assert-IdfInt $seat.Ctx.PpAgentInteractions 4 'non-vacuity: the held count is on the context'
        (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant) | Should -BeExactly '3 Power Apps launches, 2 flow authoring events, 1 agent authoring event, 5 Copilot interactions and 6 interactions with Microsoft first-party agents observed in the last 90 days' -Because 'the Copilot Studio agent interactions (4) are HELD since 2026-10-25 and are not named, and the first-party leg is still joined LAST'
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
        # 2026-10-25, the Studio hold: the 4 Copilot Studio agent interactions are on the seat but HELD, so the copilot family scope names the two eligible legs only.
        Assert-IdfInt $seat.Ctx.PpAgentInteractions 4 'non-vacuity: the held count is on the context'
        (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant -Families @('copilot')) | Should -BeExactly '5 Copilot interactions and 6 interactions with Microsoft first-party agents observed in the last 90 days' -Because 'the Copilot Studio agent interactions (4) are HELD since 2026-10-25: the family scope names the eligible counts only'
        (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant -Families @('powerapps')) | Should -BeExactly '3 Power Apps launches observed in the last 90 days'
        Assert-IdfBlank (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant -Families @('flow')) 'the flow family has no count on this seat'
        (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant -Metrics @('MicrosoftAgentInteractions')) | Should -BeExactly '6 interactions with Microsoft first-party agents observed in the last 90 days'
        (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant -Metrics @('CopilotInteractions')) | Should -BeExactly '5 Copilot interactions observed in the last 90 days'
        Assert-IdfBlank (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant -Metrics @('PpAgentAuthoringEvents')) 'a metric the seat has no count of'
        Assert-IdfBlank (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $tenant -Metrics @('PpAgentInteractions')) 'a HELD metric (2026-10-25): the seat has the count, 4, but its positive is never eligible, so even an explicit -Metrics names nothing'
        # The generic path with a NON-held metric of the same family (agent authoring in the place of the held Studio chat count): the family scope names all three eligible legs, the first-party leg last.
        $authoringTenant = New-IdfTenant -Confirmed $script:idfAll
        $authoringTenant['AuditLogProfile'] = @{ $script:idfUpn = (New-IdfEntry -Agent 6 -Set @{ AppLaunches = 3; AgentAuthoringEvents = 1; CopilotInteractions = 5 }) }
        $authoringSeat = New-IdfSeat -Tenant $authoringTenant -Kind 'non-holder'
        (Get-AuditLogUseItem -Ctx $authoringSeat.Ctx -Tenant $authoringTenant -Families @('copilot')) | Should -BeExactly '1 agent authoring event, 5 Copilot interactions and 6 interactions with Microsoft first-party agents observed in the last 90 days'
        (Get-AuditLogUseItem -Ctx $authoringSeat.Ctx -Tenant $authoringTenant -Metrics @('PpAgentAuthoringEvents')) | Should -BeExactly '1 agent authoring event observed in the last 90 days'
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

    It 'the row has 129 columns, column 122 follows Copilot Other Interactions directly and only the routing marker, the evidence columns and the booked plans follow it' {
        $seat = New-IdfSeat -Tenant (New-IdfTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @())
        $names = @($seat.Row.PSObject.Properties.Name)
        $names.Count | Should -Be 129
        $names[121] | Should -BeExactly 'Microsoft First-Party Agent Interactions'
        $names[122] | Should -BeExactly 'Remediation Ineligible Tags'
        $names[123] | Should -BeExactly 'Mailbox Hold Evidence'
        $names[124] | Should -BeExactly 'Telephone Activity Evidence'
        $names[125] | Should -BeExactly 'Copilot Plan Evidence'
        $names[126] | Should -BeExactly 'Azure Virtual Desktop Evidence'
        $names[127] | Should -BeExactly 'Booked Move Plans'
        $names[128] | Should -BeExactly 'Shared Computer Activation Evidence'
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
        $header | Should -Match '"Copilot Other Interactions","Microsoft First-Party Agent Interactions","Remediation Ineligible Tags","Mailbox Hold Evidence","Telephone Activity Evidence","Copilot Plan Evidence","Azure Virtual Desktop Evidence","Booked Move Plans","Shared Computer Activation Evidence"$'
        $back = @(Import-Csv -LiteralPath $path)
        $back.Count | Should -Be 3
        $back[0].'Microsoft First-Party Agent Interactions' | Should -BeExactly '' -Because 'row zero read nothing'
        $back[1].'Microsoft First-Party Agent Interactions' | Should -BeExactly '6' -Because 'the non-holder row keeps its count'
        $back[2].'Microsoft First-Party Agent Interactions' | Should -BeExactly '6' -Because 'the holder row keeps its count'
    }

    It 'the customer workbook list holds it: M365-SummaryXLS.ps1 hides Savings Breakdown and exactly the columns the row builder writes after column 108 (the fourteen audit-log columns and the routing marker), in order' {
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:idfRoot 'postprocess\M365-SummaryXLS.ps1'), [ref]$tokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0 -Because 'the script must parse for its list to be read'
        $assignments = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$customerHiddenColumns' }, $true))
        $assignments.Count | Should -Be 1 -Because 'the script names its hidden columns once'
        $hidden = @($assignments[0].Right.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { $_.Value })
        $seat = New-IdfSeat -Tenant (New-IdfTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @())
        $names = @($seat.Row.PSObject.Properties.Name)
        $after = [array]::IndexOf($names, 'Unassessed Licence Claimed (EUR)') + 1
        # The customer workbook keeps two columns after 108: 'Mailbox Hold Evidence' (124) explains 'Litigation Hold', and the owner approved
        # 'Telephone Activity Evidence' (125) for the customer on 2026-12-15. 'Copilot Plan Evidence' (126) and
        # 'Azure Virtual Desktop Evidence' (127) feed the right-sizing view, as do 'Booked Move Plans' (128) and
        # 'Shared Computer Activation Evidence' (129, last).
        $names[-6] | Should -BeExactly 'Mailbox Hold Evidence'
        $names[-5] | Should -BeExactly 'Telephone Activity Evidence'
        @($names[-4..-1]) | Should -Be @('Copilot Plan Evidence', 'Azure Virtual Desktop Evidence', 'Booked Move Plans', 'Shared Computer Activation Evidence')
        @($hidden[-4..-1]) | Should -Be @($names[-4..-1])
        $hidden | Should -Not -Contain 'Telephone Activity Evidence'
        $auditColumns = @($names[$after..($names.Count - 7)])
        $auditColumns.Count | Should -Be 15 -Because 'non-vacuity: the thirteen of audit-log PR 1, the first-party agent column and the routing marker of audit finding 01'
        $auditColumns | Should -Contain 'Microsoft First-Party Agent Interactions'
        $auditColumns[-1] | Should -BeExactly 'Remediation Ineligible Tags'
        $hidden.Count | Should -Be 20
        $hidden[0] | Should -BeExactly 'Savings Breakdown'
        @($hidden[1..15]) | Should -Be $auditColumns -Because 'a column the row builder appends after column 108 is hidden from the customer by decision: add it to the list, or change this pin on purpose'
    }
}

# ---- Task 3 (scenario 100 and the consumer census) Describes go below this line ----

Describe 'Test-AuditLogFirstPartyAgentUse -- the one reader that says the confirmed log shows first-party agent interactions: a real boolean, true only for an eligible positive of a confirmed copilot family (identity fix, Task 3: ID-8 and DB)' {
    It 'is TRUE, as a real [bool], for an agent-only seat of a confirmed copilot family -- <Read>' -ForEach @(
        @{ Read = 'a complete read, no coverage statement'; Partial = $false; Coverage = $false }
        @{ Read = 'a complete read, the coverage stated'; Partial = $false; Coverage = $true }
        @{ Read = 'a partial read, no coverage statement (a positive counts from a read cut short)'; Partial = $true; Coverage = $false }
    ) {
        $tenant = New-IdfScenarioTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @('copilot') -Coverage $Coverage -Partial:$Partial
        $seat = New-IdfCopilotSeat
        Set-AuditLogContextFields -Ctx $seat -Upn $script:idfUpn -Tenant $tenant
        Assert-IdfInt $seat.MicrosoftAgentInteractions 6 'the stamped first-party agent count'
        Assert-IdfDecision (Test-AuditLogFirstPartyAgentUse -Ctx $seat -Tenant $tenant) $true $Read
        # CONTROL: the seat is a person at work by the shared check too, so the reader is the narrower question and not another name for it
        Assert-IdfDecision (Test-AuditLogHumanUse -Ctx $seat -Tenant $tenant) $true "$Read : the shared check agrees that the seat is at work"
    }

    It 'is FALSE, as a real [bool], when the log shows no eligible first-party agent count: <Case> (the shared check says "at work": <Human>)' -ForEach @(
        @{ Case = 'the copilot family unconfirmed (the real state until 2026-10-25)'; Entry = { New-IdfEntry -Agent 6 }; Confirmed = @(); Coverage = $false; Human = $false }
        @{ Case = 'no confirmation list at all'; Entry = { New-IdfEntry -Agent 6 }; Confirmed = $null; Coverage = $false; Human = $false }
        @{ Case = 'only powerapps and flow confirmed (the count''s own family is not)'; Entry = { New-IdfEntry -Agent 6 }; Confirmed = @('powerapps', 'flow'); Coverage = $true; Human = $false }
        @{ Case = 'a measured zero (every family confirmed, the coverage stated)'; Entry = { New-IdfEntry -Agent 0 }; Confirmed = @('powerapps', 'flow', 'copilot'); Coverage = $true; Human = $false }
        @{ Case = 'an observed zero (no coverage statement)'; Entry = { New-IdfEntry -Agent 0 }; Confirmed = @('copilot'); Coverage = $false; Human = $false }
        @{ Case = 'an entry without the key (a measured zero once the coverage is stated)'; Entry = { New-IdfEntry -Without @('MicrosoftAgentInteractions') }; Confirmed = @('copilot'); Coverage = $true; Human = $false }
        @{ Case = 'an unreadable count (the text abc)'; Entry = { New-IdfEntry -Agent 'abc' }; Confirmed = @('copilot'); Coverage = $true; Human = $false }
        @{ Case = 'a negative count'; Entry = { New-IdfEntry -Agent -3 }; Confirmed = @('copilot'); Coverage = $true; Human = $false }
        @{ Case = 'Microsoft 365 Copilot interactions only (CopilotInteractions, not the first-party agent count)'; Entry = { New-IdfEntry -Agent 0 -Set @{ CopilotInteractions = 12 } }; Confirmed = @('copilot'); Coverage = $false; Human = $true }
        @{ Case = 'a verified Copilot prompt only'; Entry = { New-IdfEntry -Agent 0 -Set @{ CopilotInteractions = 12; CopilotPrompts = 9; CopilotPromptsVerified = $true; CopilotDaysActive = 5; CopilotDaysVerified = $true } }; Confirmed = @('copilot'); Coverage = $false; Human = $true }
        @{ Case = 'Copilot Studio agent interactions only (AgentInteractions, a different count; HELD since 2026-10-25, so the shared check no longer reads it either)'; Entry = { New-IdfEntry -Agent 0 -Set @{ AgentInteractions = 4 } }; Confirmed = @('copilot'); Coverage = $false; Human = $false }
        @{ Case = 'agent authoring events only'; Entry = { New-IdfEntry -Agent 0 -Set @{ AgentAuthoringEvents = 1 } }; Confirmed = @('copilot'); Coverage = $false; Human = $true }
        @{ Case = 'a Power Apps launch only'; Entry = { New-IdfEntry -Agent 0 -Set @{ AppLaunches = 3; AppsDistinct = 1 } }; Confirmed = @('powerapps'); Coverage = $false; Human = $true }
        @{ Case = 'a flow authoring event only'; Entry = { New-IdfEntry -Agent 0 -Set @{ FlowAuthoringEvents = 2 } }; Confirmed = @('flow'); Coverage = $false; Human = $true }
    ) {
        $tenant = New-IdfScenarioTenant -Entry (& $Entry) -Confirmed $Confirmed -Coverage $Coverage
        $seat = New-IdfCopilotSeat
        Set-AuditLogContextFields -Ctx $seat -Upn $script:idfUpn -Tenant $tenant
        Assert-IdfDecision (Test-AuditLogHumanUse -Ctx $seat -Tenant $tenant) $Human "non-vacuity: the shared check says $Human for this seat"
        Assert-IdfDecision (Test-AuditLogFirstPartyAgentUse -Ctx $seat -Tenant $tenant) $false $Case
    }

    It 'is FALSE for a count put on the context by hand while the collection is not loaded, or under a profile that is no table: <Case>' -ForEach @(
        @{ Case = 'AuditLogLoaded false'; Loaded = $false; NoTable = $false }
        @{ Case = 'AuditLogLoaded the text True'; Loaded = 'True'; NoTable = $false }
        @{ Case = 'a profile that is text'; Loaded = $true; NoTable = $true }
    ) {
        $tenant = $(if ($NoTable) { New-IdfScenarioTenant -UseProfileValue -ProfileValue 'not a profile' -Confirmed @('copilot') } else { New-IdfScenarioTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @('copilot') -Loaded $Loaded })
        $seat = New-IdfCopilotSeat -Set @{ MicrosoftAgentInteractions = 6 }
        Set-AuditLogContextFields -Ctx $seat -Upn $script:idfUpn -Tenant $tenant
        Assert-IdfInt $seat.MicrosoftAgentInteractions 6 'the hand-set count is still on the context (nothing is stamped for a collection nobody can read)'
        Assert-IdfDecision (Test-AuditLogFirstPartyAgentUse -Ctx $seat -Tenant $tenant) $false $Case
    }

    It 'is FALSE, never an error, for a null context, a null tenant, a tenant that is no hashtable and a context without the field' {
        $tenant = New-IdfScenarioTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @('copilot')
        $seat = New-IdfCopilotSeat
        Set-AuditLogContextFields -Ctx $seat -Upn $script:idfUpn -Tenant $tenant
        Assert-IdfDecision (Test-AuditLogFirstPartyAgentUse -Ctx $seat -Tenant $tenant) $true 'non-vacuity: the reader says TRUE for the real seat and tenant'
        Assert-IdfDecision (Test-AuditLogFirstPartyAgentUse -Ctx $null -Tenant $tenant) $false 'a null context'
        Assert-IdfDecision (Test-AuditLogFirstPartyAgentUse -Ctx $seat -Tenant $null) $false 'a null tenant'
        $ordered = [ordered]@{}
        foreach ($key in $tenant.Keys) { $ordered[$key] = $tenant[$key] }
        Assert-IdfDecision (Test-AuditLogFirstPartyAgentUse -Ctx $seat -Tenant $ordered) $false 'a tenant that is an ordered dictionary, not a hashtable'
        Assert-IdfDecision (Test-AuditLogFirstPartyAgentUse -Ctx $seat -Tenant 'a tenant') $false 'a tenant that is text'
        Assert-IdfDecision (Test-AuditLogFirstPartyAgentUse -Ctx ([pscustomobject]@{ UPN = $script:idfUpn }) -Tenant $tenant) $false 'a context that has no such field'
    }

    It 'asks for the ONE metric: the agent count beside a launch and Copilot interactions is TRUE, and the same seat without the agent count is FALSE although the shared check says it is at work' {
        $everything = New-IdfEntry -Agent 6 -Set @{ AppLaunches = 3; AppsDistinct = 1; CopilotInteractions = 12 }
        $without = New-IdfEntry -Agent 0 -Set @{ AppLaunches = 3; AppsDistinct = 1; CopilotInteractions = 12 }
        $withTenant = New-IdfScenarioTenant -Entry $everything -Confirmed $script:idfAll
        $withoutTenant = New-IdfScenarioTenant -Entry $without -Confirmed $script:idfAll
        $withSeat = New-IdfCopilotSeat
        $withoutSeat = New-IdfCopilotSeat
        Set-AuditLogContextFields -Ctx $withSeat -Upn $script:idfUpn -Tenant $withTenant
        Set-AuditLogContextFields -Ctx $withoutSeat -Upn $script:idfUpn -Tenant $withoutTenant
        Assert-IdfDecision (Test-AuditLogFirstPartyAgentUse -Ctx $withSeat -Tenant $withTenant) $true 'the agent count is positive'
        Assert-IdfDecision (Test-AuditLogHumanUse -Ctx $withoutSeat -Tenant $withoutTenant) $true 'non-vacuity: the launch and the Copilot interactions make the seat at work'
        Assert-IdfDecision (Test-AuditLogFirstPartyAgentUse -Ctx $withoutSeat -Tenant $withoutTenant) $false 'a launch and Copilot interactions are not first-party agent interactions'
    }

    It 'is exported by Helpers (scenario 100 reaches it through the module) with a boolean output type' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Test-AuditLogFirstPartyAgentUse') | Should -BeTrue -Because 'the scenario runs inside the ScenarioEngine module and sees only what Helpers exports'
        $command = Get-Command -Name Test-AuditLogFirstPartyAgentUse -Module Helpers
        $command.Parameters.ContainsKey('Ctx') | Should -BeTrue
        $command.Parameters.ContainsKey('Tenant') | Should -BeTrue
        @($command.OutputType | ForEach-Object { $_.Type.FullName }) | Should -Be @('System.Boolean')
    }
}

Describe 'Scenario 100 -- the first-party-agent caveat on the COPILOT_WATCHLIST card (identity fix, Task 3: ID-8 and DB), through the real Evaluate on stamped seats' {
    $variants = @(
        @{ Variant = 'M365 Copilot (Business)'; Skus = @('SPB', 'MICROSOFT_365_COPILOT_FOR_BUSINESS'); PriceSku = 'MICROSOFT_365_COPILOT_FOR_BUSINESS' }
        @{ Variant = 'M365 Copilot'; Skus = @('SPE_E3', 'Microsoft_365_Copilot'); PriceSku = 'Microsoft_365_Copilot' }
    )

    It '<Variant>, measured form: an idle holder whose CONFIRMED log shows 6 interactions with Microsoft first-party agents is COPILOT_WATCHLIST at Savings 0 -- the lead, the usage-report sentence, the evidence sentence, the owner''s caveat, the closing advice -- never the reclaim, never the verified-prompt sentence' -ForEach $variants {
        $money = Get-IdfCopilotMoney -Sku $PriceSku
        $run = Get-IdfRun (New-IdfCopilotSeat -Skus $Skus) (New-IdfScenarioTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @('copilot')) @('100-CopilotAdoption.ps1')
        Assert-IdfInt $run.Seat.MicrosoftAgentInteractions 6 'the stamped first-party agent count'
        Assert-IdfDecision (Test-AuditLogFirstPartyAgentUse -Ctx $run.Seat -Tenant $run.Tenant) $true 'non-vacuity: the log shows first-party agent use'
        ($run.Tags -join ',') | Should -BeExactly 'COPILOT_WATCHLIST' -Because 'one card, the watchlist card: the log shows the holder at work, so there is no reclaim, and the agent count is not Copilot use, so there is no active card'
        $card = Get-IdfCard $run 'COPILOT_WATCHLIST'
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be 0
        $card.Tier | Should -Be 2
        $card.Confidence | Should -BeExactly 'Medium'
        $card.Category | Should -BeExactly 'Copilot At Risk'
        $card.Text | Should -BeExactly "$Variant $($money.Tag) assigned, and the user is active in M365 workloads. No Copilot activity recorded in the usage report. $($script:idfEvidence6) $($script:idfCaveat) Candidate for enablement/training before reclaiming.$($money.AtRisk)"
        $card.Text | Should -Not -BeLike "*$($script:idfNoneOf)*" -Because 'no Copilot interaction is named, so no sentence says one is an unverified prompt'
        $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'a card that books nothing claims no licence'
        Assert-IdfDecision (Test-AuditLogCopilotPromptVerified -Ctx $run.Seat -Tenant $run.Tenant) $false 'the agent count is no verified prompt'
        (Get-AuditLogCopilotUse -Ctx $run.Seat -Tenant $run.Tenant).State | Should -Not -BeExactly 'Positive' -Because 'the Copilot statistics never read the first-party agent count'
    }

    It '<Variant>, unavailable-report form: the same seat on a run whose Copilot usage report never downloaded is the Review card with the evidence sentence AND the caveat before the unavailable-report notice' -ForEach $variants {
        $money = Get-IdfCopilotMoney -Sku $PriceSku
        $run = Get-IdfRun (New-IdfCopilotSeat -Skus $Skus) (New-IdfScenarioTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @('copilot') -CopilotUnavailable) @('100-CopilotAdoption.ps1')
        ($run.Tags -join ',') | Should -BeExactly 'COPILOT_WATCHLIST'
        $card = Get-IdfCard $run 'COPILOT_WATCHLIST'
        $card.Savings | Should -Be 0
        $card.Tier | Should -Be 2
        $card.Confidence | Should -BeExactly 'Review'
        $card.Text | Should -BeExactly "$Variant $($money.Tag) assigned; user is active in M365 workloads. $($script:idfEvidence6) $($script:idfCaveat) Copilot usage could not be measured from the usage report (the Copilot usage report was unavailable) -- verify actual usage before treating this as a training candidate.$($money.AtRisk)"
        $card.Text | Should -Not -BeLike '*No Copilot activity recorded*' -Because 'the report was not available, so it recorded nothing to quote'
        $card.Text | Should -Not -BeLike "*$($script:idfNoneOf)*"
    }

    It '<Variant>: the card is MERGED MASTER''S card (scenario 100 at the commit of PR #367, run on the same seat and tenant) plus exactly the caveat, right after the evidence sentence -- in the measured form and in the unavailable-report form; figure, tier, confidence, category and stamp are master''s' -ForEach $variants {
        foreach ($unavailable in $false, $true) {
            $tenantOf = { New-IdfScenarioTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @('copilot') -CopilotUnavailable:$unavailable }
            $mine = Get-IdfRun (New-IdfCopilotSeat -Skus $Skus) (& $tenantOf) @('100-CopilotAdoption.ps1')
            $master = Get-IdfMasterRun (New-IdfCopilotSeat -Skus $Skus) (& $tenantOf)
            ($master.Tags -join ',') | Should -BeExactly 'COPILOT_WATCHLIST' -Because 'non-vacuity: master''s scenario already routes this seat to the watchlist card and names the agent evidence (the metric is in the shared table)'
            $masterCard = Get-IdfCard $master 'COPILOT_WATCHLIST'
            $card = Get-IdfCard $mine 'COPILOT_WATCHLIST'
            $masterCard.Text | Should -BeLike "*$($script:idfEvidence6)*" -Because 'non-vacuity: master''s card carries the evidence sentence'
            $masterCard.Text | Should -Not -BeLike '*establish use of the paid*' -Because 'non-vacuity: master''s card has no caveat'
            $card.Text | Should -BeExactly $masterCard.Text.Replace($script:idfEvidence6, "$($script:idfEvidence6) $($script:idfCaveat)") -Because "unavailable report: $unavailable"
            $card.Savings | Should -Be $masterCard.Savings
            $card.Tier | Should -Be $masterCard.Tier
            $card.Confidence | Should -BeExactly $masterCard.Confidence
            $card.Category | Should -BeExactly $masterCard.Category
            (Get-IdfStamp $card) | Should -BeExactly (Get-IdfStamp $masterCard)
        }
    }

    It '<Variant>: beside 050 (the pair) the seat gets the same watchlist card and no money -- 050 withdraws its own whole-licence card on the confirmed agent count, and the unconfirmed twin is master''s 050 card alone' -ForEach $variants {
        $files = @('050-NoActivity.ps1', '100-CopilotAdoption.ps1')
        $idle = { New-IdfIdleSeat -Skus $Skus }
        $master = Get-IdfRun (& $idle) (New-IdfScenarioTenant -NoAudit) $files
        ($master.Tags -join ',') | Should -BeExactly 'NO_ACTIVITY' -Because 'non-vacuity: on master 050 books this idle seat and 100 stands down on its presence'
        (Select-IdfRec $master 'NO_ACTIVITY').Savings | Should -BeGreaterThan 0
        $alone = Get-IdfRun (New-IdfCopilotSeat -Skus $Skus) (New-IdfScenarioTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @('copilot')) @('100-CopilotAdoption.ps1')
        $pair = Get-IdfRun (& $idle) (New-IdfScenarioTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @('copilot')) $files
        ($pair.Tags -join ',') | Should -BeExactly 'COPILOT_WATCHLIST' -Because '050 withdraws on the confirmed agent count and 100 writes the watchlist card in its place'
        @($pair.Recs | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0 -Because 'no card of the pair books money'
        (Get-IdfCard $pair 'COPILOT_WATCHLIST').Text | Should -BeExactly (Get-IdfCard $alone 'COPILOT_WATCHLIST').Text -Because 'beside 050 the card is the one 100 writes alone, caveat included'
        (Get-IdfCard $pair 'COPILOT_WATCHLIST').Text | Should -BeLike "* $($script:idfCaveat) *"

        $twin = Get-IdfRun (& $idle) (New-IdfScenarioTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @()) $files
        Assert-IdfInt $twin.Seat.MicrosoftAgentInteractions 6 'the unconfirmed twin keeps the count on the context (retention is not eligibility)'
        Assert-IdfSameRun $twin $master 'the unconfirmed twin beside 050'
    }

    It '<Variant>: the same idle seat UNCONFIRMED -- or with no confirmation list, or confirmed for the other two families only -- is master''s card, the reclaim of an idle holder, byte for byte; the count stays on the context' -ForEach $variants {
        $files = @('100-CopilotAdoption.ps1')
        $master = Get-IdfMasterRun (New-IdfCopilotSeat -Skus $Skus) (New-IdfScenarioTenant -NoAudit)
        ($master.Tags -join ',') | Should -BeExactly 'COPILOT_RECLAIM' -Because 'non-vacuity: master books the reclaim of this idle holder'
        (Get-IdfCard $master 'COPILOT_RECLAIM').Savings | Should -BeGreaterThan 0
        Assert-IdfSameRun (Get-IdfRun (New-IdfCopilotSeat -Skus $Skus) (New-IdfScenarioTenant -NoAudit) $files) $master 'a tenant with no audit data: this tree against merged master'
        foreach ($state in @(
                @{ Name = 'the unconfirmed twin'; Confirmed = @() }
                @{ Name = 'no confirmation list at all'; Confirmed = $null }
                @{ Name = 'only powerapps and flow confirmed'; Confirmed = @('powerapps', 'flow') })) {
            $run = Get-IdfRun (New-IdfCopilotSeat -Skus $Skus) (New-IdfScenarioTenant -Entry (New-IdfEntry -Agent 6) -Confirmed $state.Confirmed) $files
            Assert-IdfInt $run.Seat.MicrosoftAgentInteractions 6 "$($state.Name) : the count is stamped and kept"
            Assert-IdfDecision (Test-AuditLogFirstPartyAgentUse -Ctx $run.Seat -Tenant $run.Tenant) $false "$($state.Name) : nothing is decided"
            Assert-IdfSameRun $run $master $state.Name
        }
    }

    It '<Variant>, a holder who WORKS in M365 (the watchlist card on master too): the no-audit and the unconfirmed cards are master''s byte for byte, and the confirmed card is master''s plus the evidence sentence and the caveat in the place the evidence always takes -- measured and unavailable-report forms' -ForEach $variants {
        $files = @('100-CopilotAdoption.ps1')
        foreach ($unavailable in $false, $true) {
            $seatOf = { New-IdfCopilotSeat -Skus $Skus -Set $script:idfWorking }
            $master = Get-IdfMasterRun (& $seatOf) (New-IdfScenarioTenant -NoAudit -CopilotUnavailable:$unavailable)
            ($master.Tags -join ',') | Should -BeExactly 'COPILOT_WATCHLIST' -Because "non-vacuity: master writes the watchlist card for a working holder (usage report unavailable: $unavailable)"
            $masterCard = Get-IdfCard $master 'COPILOT_WATCHLIST'
            $anchor = $(if ($unavailable) { ' Copilot usage could not be measured' } else { ' Candidate for enablement/training' })
            ([regex]::Matches($masterCard.Text, [regex]::Escape($anchor))).Count | Should -Be 1 -Because 'non-vacuity: the anchor the audit sentences take their place before is in master''s card once'
            Assert-IdfSameRun (Get-IdfRun (& $seatOf) (New-IdfScenarioTenant -NoAudit -CopilotUnavailable:$unavailable) $files) $master "no audit data (unavailable: $unavailable)"
            Assert-IdfSameRun (Get-IdfRun (& $seatOf) (New-IdfScenarioTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @() -CopilotUnavailable:$unavailable) $files) $master "the unconfirmed twin (unavailable: $unavailable)"
            $hit = Get-IdfRun (& $seatOf) (New-IdfScenarioTenant -Entry (New-IdfEntry -Agent 6) -Confirmed @('copilot') -CopilotUnavailable:$unavailable) $files
            $card = Get-IdfCard $hit 'COPILOT_WATCHLIST'
            $card.Text | Should -BeExactly $masterCard.Text.Replace($anchor, " $($script:idfEvidence6) $($script:idfCaveat)$anchor") -Because "the confirmed card is master's card with the two sentences added (unavailable: $unavailable)"
            $card.Savings | Should -Be $masterCard.Savings
            $card.Confidence | Should -BeExactly $masterCard.Confidence
            $card.Tier | Should -Be $masterCard.Tier
            $card.Category | Should -BeExactly $masterCard.Category
        }
    }

    It '<Variant>: 6 first-party agent interactions beside VERIFIED Copilot prompts are COPILOT_ACTIVE from the prompts alone -- the card is the one the same prompts write without the agent count (and merged master''s), and it names no first-party agent count' -ForEach $variants {
        $files = @('100-CopilotAdoption.ps1')
        $prompts = @{ CopilotInteractions = 12; CopilotPrompts = 9; CopilotPromptsVerified = $true; CopilotDaysActive = 5; CopilotDaysVerified = $true; CopilotHosts = 'Word 12'; CopilotGroundedInteractions = 4 }
        $tenantOf = { param([int]$Agent) New-IdfScenarioTenant -Entry (New-IdfEntry -Agent $Agent -Set $prompts) -Confirmed @('copilot') }
        $with = Get-IdfRun (New-IdfCopilotSeat -Skus $Skus) (& $tenantOf 6) $files
        $without = Get-IdfRun (New-IdfCopilotSeat -Skus $Skus) (& $tenantOf 0) $files
        $master = Get-IdfMasterRun (New-IdfCopilotSeat -Skus $Skus) (& $tenantOf 6)
        Assert-IdfDecision (Test-AuditLogCopilotPromptVerified -Ctx $with.Seat -Tenant $with.Tenant) $true 'non-vacuity: the log shows a verified prompt'
        Assert-IdfInt $with.Seat.MicrosoftAgentInteractions 6 'the agent count is on the seat'
        ($with.Tags -join ',') | Should -BeExactly 'COPILOT_ACTIVE' -Because 'the verified prompts make the holder active, whatever else the log holds'
        $card = Get-IdfCard $with 'COPILOT_ACTIVE'
        $card.Savings | Should -Be 0
        $card.Confidence | Should -BeExactly 'High'
        $card.Text | Should -BeExactly "$Variant license assigned. The usage report showed no Copilot activity. The audit log shows 12 Copilot interactions on 5 days observed in the last 90 days, 4 with accessed resources, 9 prompts. Most used in Word (12). Monitor adoption depth for ROI."
        $card.Text | Should -Not -BeLike '*first-party*' -Because 'the intensity sentence reads Copilot interactions only'
        $card.Text | Should -Not -BeLike '*establish use of the paid*'
        Assert-IdfSameRun $with $without 'the agent count beside the prompts changes nothing of the card'
        Assert-IdfSameRun $with $master 'merged master''s card for the same seat'
    }

    It '<Variant>: 6 first-party agent interactions beside 12 Copilot interactions WITHOUT a verified prompt: the one evidence sentence lists both, the verified-prompt sentence follows it, and the caveat comes last -- each sentence of its own' -ForEach $variants {
        $money = Get-IdfCopilotMoney -Sku $PriceSku
        $run = Get-IdfRun (New-IdfCopilotSeat -Skus $Skus) (New-IdfScenarioTenant -Entry (New-IdfEntry -Agent 6 -Set @{ CopilotInteractions = 12 }) -Confirmed @('copilot')) @('100-CopilotAdoption.ps1')
        ($run.Tags -join ',') | Should -BeExactly 'COPILOT_WATCHLIST' -Because 'the Copilot interactions carry no verified prompt, and the agent count is no Copilot use'
        (Get-AuditLogCopilotUse -Ctx $run.Seat -Tenant $run.Tenant).State | Should -BeExactly 'Positive' -Because 'non-vacuity: the Copilot interactions are real, so the verified-prompt sentence belongs on the card'
        (Get-IdfCard $run 'COPILOT_WATCHLIST').Text | Should -BeExactly "$Variant $($money.Tag) assigned, and the user is active in M365 workloads. No Copilot activity recorded in the usage report. The audit log shows 12 Copilot interactions and 6 interactions with Microsoft first-party agents observed in the last 90 days. $($script:idfNoneOf) $($script:idfCaveat) Candidate for enablement/training before reclaiming.$($money.AtRisk)"
    }

    # 2026-10-25, the Studio hold: a Copilot Studio agent interaction is HELD, so it is no evidence at all -- the idle holder it leaves is the reclaim of the seat with no audit data (the master twin is
    # merged master's scenario run on this tree's Helpers, which hold the metric, so it routes the seat there too), and the other rows still reach the watchlist card. Tag is the card each row is routed to.
    It 'evidence that is NOT a first-party agent count gets MERGED MASTER''S watchlist card, byte for byte, and no caveat: <Name>' -ForEach @(
        @{ Name = 'a Power Apps launch (powerapps confirmed)'; Entry = { New-IdfEntry -Agent 0 -Set @{ AppLaunches = 3; AppsDistinct = 1 } }; Confirmed = @('powerapps'); Tag = 'COPILOT_WATCHLIST' }
        @{ Name = 'a flow authoring event (flow confirmed)'; Entry = { New-IdfEntry -Agent 0 -Set @{ FlowAuthoringEvents = 2 } }; Confirmed = @('flow'); Tag = 'COPILOT_WATCHLIST' }
        @{ Name = 'Copilot Studio agent interactions (HELD since 2026-10-25: no evidence at all, so master''s reclaim of the idle holder, not the watchlist card)'; Entry = { New-IdfEntry -Agent 0 -Set @{ AgentInteractions = 4 } }; Confirmed = @('copilot'); Tag = 'COPILOT_RECLAIM' }
        @{ Name = 'an agent authoring event'; Entry = { New-IdfEntry -Agent 0 -Set @{ AgentAuthoringEvents = 1 } }; Confirmed = @('copilot'); Tag = 'COPILOT_WATCHLIST' }
        @{ Name = 'Copilot interactions without a verified prompt'; Entry = { New-IdfEntry -Agent 0 -Set @{ CopilotInteractions = 12 } }; Confirmed = @('copilot'); Tag = 'COPILOT_WATCHLIST' }
        @{ Name = 'all five counts the identity fix did not touch (the Studio agent interactions among them are held since 2026-10-25, the four others route the holder to the watchlist card)'; Entry = { New-IdfEntry -Agent 0 -Set @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 12 } }; Confirmed = @('powerapps', 'flow', 'copilot'); Tag = 'COPILOT_WATCHLIST' }
    ) {
        foreach ($unavailable in $false, $true) {
            $tenantOf = { New-IdfScenarioTenant -Entry (& $Entry) -Confirmed $Confirmed -CopilotUnavailable:$unavailable }
            $mine = Get-IdfRun (New-IdfCopilotSeat) (& $tenantOf) @('100-CopilotAdoption.ps1')
            $master = Get-IdfMasterRun (New-IdfCopilotSeat) (& $tenantOf)
            ($master.Tags -join ',') | Should -BeExactly $Tag -Because "non-vacuity: this evidence routes the idle holder to $Tag on master too"
            if ($Tag -eq 'COPILOT_RECLAIM') { Assert-IdfInt $mine.Seat.PpAgentInteractions 4 'non-vacuity: the held count is on the context (retention is not eligibility), so the reclaim is the hold''s doing' }
            Assert-IdfDecision (Test-AuditLogFirstPartyAgentUse -Ctx $mine.Seat -Tenant $mine.Tenant) $false 'non-vacuity: the log shows no first-party agent use'
            Assert-IdfSameRun $mine $master "$Name (unavailable: $unavailable)"
            (Get-IdfCard $mine $Tag).Text | Should -Not -BeLike '*first-party*'
        }
    }

    It 'the shared phrase and the caveat in their other shapes: <Name>' -ForEach @(
        @{ Name = 'ONE interaction (the singular noun phrase, the same caveat sentence)'; Count = 1; Partial = $false; NoMailbox = $false; Guest = $false; Evidence = 'The audit log shows 1 interaction with Microsoft first-party agents observed in the last 90 days.' }
        @{ Name = 'a read cut short (the partial window phrase)'; Count = 6; Partial = $true; NoMailbox = $false; Guest = $false; Evidence = 'The audit log shows 6 interactions with Microsoft first-party agents observed in the collected portions of the last 90 days.' }
        @{ Name = 'a holder with no Exchange Online mailbox (the NOTE sentence stays the last of the card)'; Count = 6; Partial = $false; NoMailbox = $true; Guest = $false; Evidence = 'The audit log shows 6 interactions with Microsoft first-party agents observed in the last 90 days.' }
        @{ Name = 'a licensed GUEST (a confirmed count is workload activity for a guest too)'; Count = 6; Partial = $false; NoMailbox = $false; Guest = $true; Evidence = 'The audit log shows 6 interactions with Microsoft first-party agents observed in the last 90 days.' }
    ) {
        $set = @{}
        if ($NoMailbox) { foreach ($key in $script:idfNoMailbox.Keys) { $set[$key] = $script:idfNoMailbox[$key] } }
        if ($Guest) { $set['IsGuest'] = $true; $set['UserType'] = 'Guest'; $set['IsGuestWithLicense'] = $true }
        $run = Get-IdfRun (New-IdfCopilotSeat -Set $set) (New-IdfScenarioTenant -Entry (New-IdfEntry -Agent $Count) -Confirmed @('copilot') -Partial:$Partial) @('100-CopilotAdoption.ps1')
        ($run.Tags -join ',') | Should -BeExactly 'COPILOT_WATCHLIST'
        $card = Get-IdfCard $run 'COPILOT_WATCHLIST'
        $card.Savings | Should -Be 0
        $card.Text | Should -BeLike "* No Copilot activity recorded in the usage report. $Evidence $($script:idfCaveat) Candidate for enablement/training before reclaiming.*"
        $card.Text | Should -Not -BeLike "*$($script:idfNoneOf)*"
        if ($NoMailbox) {
            $card.Text | Should -Match 'Exchange Online\.$' -Because 'the NOTE: sentence is the last sentence of the card'
            $card.Text | Should -BeLike "*$($script:idfCaveat) Candidate*NOTE: this account has no Exchange Online mailbox*" -Because 'the audit sentences come before the mailbox note'
        }
    }
}

Describe 'ID-6 -- the owner''s regression pins from RAW alias records, through the real store, the real stamper and scenario 100 (identity fix, Task 3)' {
    $variants = @(
        @{ Variant = 'M365 Copilot (Business)'; Skus = @('SPB', 'MICROSOFT_365_COPILOT_FOR_BUSINESS') }
        @{ Variant = 'M365 Copilot'; Skus = @('SPE_E3', 'Microsoft_365_Copilot') }
    )

    It '<Variant>: Apps-in-Outlook alias records that carry prompt flags and NO prompt stand the reclaim down and give NO audit-driven COPILOT_ACTIVE once the family is confirmed -- the holder takes the watchlist card; the same records UNCONFIRMED are master''s reclaim' -ForEach $variants {
        $files = @('100-CopilotAdoption.ps1')
        $records = @(
            (New-IdfRecord -Id 'ol-1' -Identity 'Copilot.M365Copilot.Apps' -AppHost 'Outlook' -Messages @(@{ Id = 'm1'; isPrompt = $false }))
            (New-IdfRecord -Id 'ol-2' -Identity 'Copilot.M365Copilot.Apps' -AppHost 'Outlook' -Messages @(@{ Id = 'm2'; isPrompt = $false }))
        )
        $built = Get-IdfProfile $records
        $built[$script:idfUpn].CopilotInteractions | Should -Be 2 -Because 'non-vacuity: the store reads both alias records as identity-confirmed Microsoft 365 Copilot interactions (master read them as another product)'
        $built[$script:idfUpn].CopilotOtherInteractions | Should -Be 0
        $built[$script:idfUpn].CopilotPrompts | Should -Be 0 -Because 'the records carry prompt flags and no prompt'

        $master = Get-IdfMasterRun (New-IdfCopilotSeat -Skus $Skus) (New-IdfScenarioTenant -NoAudit)
        ($master.Tags -join ',') | Should -BeExactly 'COPILOT_RECLAIM' -Because 'non-vacuity: master books the reclaim of this idle holder'

        $hit = Get-IdfRun (New-IdfCopilotSeat -Skus $Skus) (New-IdfScenarioTenant -UseProfileValue -ProfileValue $built -Confirmed @('copilot')) $files
        Assert-IdfInt $hit.Seat.CopilotInteractions 2 'the stamped Copilot interactions'
        Assert-IdfDecision (Test-AuditLogCopilotPromptVerified -Ctx $hit.Seat -Tenant $hit.Tenant) $false 'no verified prompt: the veto does not fire'
        Assert-IdfDecision (Test-AuditLogFirstPartyAgentUse -Ctx $hit.Seat -Tenant $hit.Tenant) $false 'and these are not first-party agent interactions either'
        ($hit.Tags -join ',') | Should -BeExactly 'COPILOT_WATCHLIST' -Because 'a confirmed Copilot interaction without a verified prompt stands the reclaim down (workload activity) and gives no audit-driven COPILOT_ACTIVE'
        $hit.Tags | Should -Not -Contain 'COPILOT_RECLAIM'
        $hit.Tags | Should -Not -Contain 'COPILOT_ACTIVE'
        $card = Get-IdfCard $hit 'COPILOT_WATCHLIST'
        $card.Savings | Should -Be 0
        $card.Text | Should -BeLike "* The audit log shows 2 Copilot interactions observed in the last 90 days. $($script:idfNoneOf) Candidate for enablement/training before reclaiming.*"
        $card.Text | Should -Not -BeLike '*first-party*'

        $twin = Get-IdfRun (New-IdfCopilotSeat -Skus $Skus) (New-IdfScenarioTenant -UseProfileValue -ProfileValue $built -Confirmed @()) $files
        Assert-IdfInt $twin.Seat.CopilotInteractions 2 'the unconfirmed twin keeps the count on the context'
        Assert-IdfSameRun $twin $master 'the unconfirmed twin'
    }

    It '<Variant>: a Bizchat alias record WITH a prompt makes the holder COPILOT_ACTIVE once the family is confirmed (the verified-prompt route, observed product activity) and is master''s reclaim while it is not' -ForEach $variants {
        $files = @('100-CopilotAdoption.ps1')
        $built = Get-IdfProfile @((New-IdfRecord -Id 'bz-1' -Identity 'Copilot.M365Copilot.Bizchat' -AppHost 'Office' -Messages @(@{ Id = 'm1'; isPrompt = $true }) -Licence 'Premium'))
        $built[$script:idfUpn].CopilotPrompts | Should -Be 1 -Because 'non-vacuity: the alias record is identity-confirmed, so its prompt counts'
        $master = Get-IdfMasterRun (New-IdfCopilotSeat -Skus $Skus) (New-IdfScenarioTenant -NoAudit)
        ($master.Tags -join ',') | Should -BeExactly 'COPILOT_RECLAIM'

        $hit = Get-IdfRun (New-IdfCopilotSeat -Skus $Skus) (New-IdfScenarioTenant -UseProfileValue -ProfileValue $built -Confirmed @('copilot')) $files
        Assert-IdfDecision (Test-AuditLogCopilotPromptVerified -Ctx $hit.Seat -Tenant $hit.Tenant) $true 'the verified prompt'
        ($hit.Tags -join ',') | Should -BeExactly 'COPILOT_ACTIVE'
        $card = Get-IdfCard $hit 'COPILOT_ACTIVE'
        $card.Savings | Should -Be 0
        $card.Text | Should -BeExactly "$Variant license assigned. The usage report showed no Copilot activity. The audit log shows 1 Copilot interaction on 1 day observed in the last 90 days, 1 prompt. Most used in Chat (1). Monitor adoption depth for ROI."

        $twin = Get-IdfRun (New-IdfCopilotSeat -Skus $Skus) (New-IdfScenarioTenant -UseProfileValue -ProfileValue $built -Confirmed @()) $files
        Assert-IdfInt $twin.Seat.CopilotPrompts 1 'the unconfirmed twin keeps the prompt count on the context'
        Assert-IdfSameRun $twin $master 'the unconfirmed twin'
    }

    It 'every observed alias surface carries a verified prompt to COPILOT_ACTIVE when confirmed -- the licence type decides nothing (ID-4): <Surface> on <AppHost> (<Licence>)' -ForEach @(
        @{ Surface = 'Apps'; AppHost = 'Word'; Licence = '' }
        @{ Surface = 'Apps'; AppHost = 'Outlook'; Licence = '' }
        @{ Surface = 'Bizchat'; AppHost = 'OutlookSidepane'; Licence = 'Premium' }
        @{ Surface = 'WebChat'; AppHost = 'Office'; Licence = 'Starter' }
        @{ Surface = 'WebChat'; AppHost = 'Office'; Licence = 'Gold' }
        @{ Surface = 'CoworkChat'; AppHost = 'cowork'; Licence = '' }
    ) {
        $built = Get-IdfProfile @((New-IdfRecord -Id 'sf-1' -Identity "Copilot.M365Copilot.$Surface" -AppHost $AppHost -Messages @(@{ Id = 'm1'; isPrompt = $true }) -Licence $Licence))
        $built[$script:idfUpn].CopilotPrompts | Should -Be 1 -Because 'non-vacuity: the surface is identity-confirmed whatever its licence type says'
        $hit = Get-IdfRun (New-IdfCopilotSeat) (New-IdfScenarioTenant -UseProfileValue -ProfileValue $built -Confirmed @('copilot')) @('100-CopilotAdoption.ps1')
        ($hit.Tags -join ',') | Should -BeExactly 'COPILOT_ACTIVE' -Because "$Surface on $AppHost with the licence type '$Licence'"
        $twin = Get-IdfRun (New-IdfCopilotSeat) (New-IdfScenarioTenant -UseProfileValue -ProfileValue $built -Confirmed @()) @('100-CopilotAdoption.ps1')
        ($twin.Tags -join ',') | Should -BeExactly 'COPILOT_RECLAIM' -Because 'unconfirmed: master''s reclaim'
    }

    It 'the five records of the first probe (evidence E3) end to end on the new code: the holder is COPILOT_ACTIVE from the three alias prompts, the first-party agent record is workload activity and is named nowhere on the card' {
        $records = @(
            (New-IdfRecord -Id 'e3-1' -Identity 'Copilot.M365Copilot.Bizchat' -AppHost 'Office' -Messages @(@{ Id = 'm'; isPrompt = $true }) -Licence 'Premium')
            (New-IdfRecord -Id 'e3-2' -Identity 'Copilot.M365Copilot.Apps' -AppHost 'Word' -Messages @(@{ Id = 'm'; isPrompt = $true }))
            (New-IdfRecord -Id 'e3-3' -Identity 'Copilot.M365Copilot.Apps' -AppHost 'Outlook' -Messages @(@{ Id = 'm'; isPrompt = $false }))
            (New-IdfRecord -Id 'e3-4' -Identity 'Copilot.M365Copilot.WebChat' -AppHost 'Office' -Messages @(@{ Id = 'm'; isPrompt = $true }) -Licence 'Starter')
            (New-IdfRecord -Id 'e3-5' -Identity 'MicrosoftAgent.OutlookDraftsChatSteering.BuiltIn_OutlookDraftsChatSteeringAgent' -AppHost 'OutlookSidepane' -Messages @(@{ Id = 'm'; isPrompt = $true }) -Licence 'Premium')
        )
        $built = Get-IdfProfile $records
        $entry = $built[$script:idfUpn]
        $entry.CopilotInteractions | Should -Be 4
        $entry.CopilotPrompts | Should -Be 3
        $entry.MicrosoftAgentInteractions | Should -Be 1
        $entry.CopilotOtherInteractions | Should -Be 0
        $hit = Get-IdfRun (New-IdfCopilotSeat) (New-IdfScenarioTenant -UseProfileValue -ProfileValue $built -Confirmed @('copilot')) @('100-CopilotAdoption.ps1')
        Assert-IdfInt $hit.Seat.CopilotInteractions 4 'the stamped Copilot interactions (master read them as 0 beside real use)'
        Assert-IdfInt $hit.Seat.CopilotPrompts 3 'the stamped prompts'
        Assert-IdfInt $hit.Seat.MicrosoftAgentInteractions 1 'the stamped first-party agent interactions'
        ($hit.Tags -join ',') | Should -BeExactly 'COPILOT_ACTIVE'
        $text = (Get-IdfCard $hit 'COPILOT_ACTIVE').Text
        $text | Should -BeLike '*The audit log shows 4 Copilot interactions on 1 day observed in the last 90 days, 3 prompts. Most used in Chat (2), Outlook (1) and Word (1).*'
        $text | Should -Not -BeLike '*first-party*' -Because 'the first-party agent record is no Copilot interaction, prompt, day or host'
        (Get-AuditLogUseItem -Ctx $hit.Seat -Tenant $hit.Tenant) | Should -BeExactly '4 Copilot interactions and 1 interaction with Microsoft first-party agents observed in the last 90 days' -Because 'the shared evidence phrase does name the agent record, last'
    }
}

Describe 'C3 -- the observed alias through aggregation, stamping and the consumers: the same decisions as Learn''s form, and a first-party agent record on a Teams host moves nothing (identity fix, Task 3)' {
    It 'the same raw records with every alias identity rewritten to Learn''s form give an identical STAMPED context on every Copilot field and identical readers (the twin comparison, a Teams-hosted record included)' {
        $rows = @(
            @{ Identity = 'Copilot.M365Copilot.Bizchat'; AppHost = 'Office'; Prompt = $true; Licence = 'Premium'; Days = 2; Extra = @{} }
            @{ Identity = 'Copilot.M365Copilot.Apps'; AppHost = 'Word'; Prompt = $true; Licence = ''; Days = 1; Extra = @{ AccessedResources = @(@{ Name = 'a' }); AISystemPlugin = @(@{ Id = 'p1'; Name = 'Plugin' }) } }
            @{ Identity = 'Copilot.M365Copilot.Apps'; AppHost = 'Outlook'; Prompt = $false; Licence = ''; Days = 1; Extra = @{} }
            @{ Identity = 'Copilot.M365Copilot.Apps'; AppHost = 'Teams'; Prompt = $true; Licence = ''; Days = 3; Extra = @{ AISystemPlugin = @(@{ Id = 'p2'; Name = 'Other plugin' }) } }
            @{ Identity = 'Copilot.M365Copilot.WebChat'; AppHost = 'Office'; Prompt = $true; Licence = 'Starter'; Days = 4; Extra = @{} }
            @{ Identity = 'Copilot.M365Copilot.CoworkChat'; AppHost = 'cowork'; Prompt = $false; Licence = ''; Days = 4; Extra = @{} }
        )
        $build = {
            param([bool]$Rewrite)
            $n = 0
            foreach ($row in $rows) {
                $n++
                $identity = $row.Identity
                if ($Rewrite) { $identity = $identity -replace '^Copilot\.M365Copilot\.', 'Copilot.MicrosoftCopilot.' }
                New-IdfRecord -Id "tw-$n" -Identity $identity -AppHost $row.AppHost -Messages @(@{ Id = "m$n"; isPrompt = $row.Prompt }) -Licence $row.Licence -Extra $row.Extra -At $script:idfNow.AddDays(-$row.Days)
            }
        }
        $aliasRecords = @(& $build $false)
        $learnRecords = @(& $build $true)
        foreach ($record in $aliasRecords) { $record.auditData.AppIdentity | Should -BeLike 'Copilot.M365Copilot.*' }
        foreach ($record in $learnRecords) { $record.auditData.AppIdentity | Should -BeLike 'Copilot.MicrosoftCopilot.*' -Because 'every alias identity is rewritten, or the comparison compares a set with itself' }
        $aliasTenant = New-IdfScenarioTenant -UseProfileValue -ProfileValue (Get-IdfProfile $aliasRecords) -Confirmed $script:idfAll -Coverage $true
        $learnTenant = New-IdfScenarioTenant -UseProfileValue -ProfileValue (Get-IdfProfile $learnRecords) -Confirmed $script:idfAll -Coverage $true
        $aliasSeat = New-IdfCopilotSeat
        $learnSeat = New-IdfCopilotSeat
        Set-AuditLogContextFields -Ctx $aliasSeat -Upn $script:idfUpn -Tenant $aliasTenant
        Set-AuditLogContextFields -Ctx $learnSeat -Upn $script:idfUpn -Tenant $learnTenant
        Assert-IdfInt $aliasSeat.CopilotInteractions 6 'non-vacuity: the alias records are read as Copilot interactions, or the comparison below proves nothing'
        $aliasSeat.CopilotHosts | Should -Match 'Teams 1' -Because 'the Teams-hosted alias record is a Copilot interaction of the Teams host'
        foreach ($field in 'PpAgentInteractions', 'PpAgentAuthoringEvents', 'MicrosoftAgentInteractions', 'CopilotInteractions', 'CopilotPrompts', 'CopilotDaysActive', 'CopilotLastInteractionUtc', 'CopilotHosts', 'CopilotGroundedInteractions', 'CopilotPluginsEnabled', 'CopilotOtherInteractions') {
            $aliasSeat.$field | Should -BeOfType $learnSeat.$field.GetType() -Because "$field keeps the type that tells a blank from a zero"
            $aliasSeat.$field | Should -BeExactly $learnSeat.$field -Because "$field must be identical for the alias and for Learn's form"
        }
        $aliasUse = Get-AuditLogCopilotUse -Ctx $aliasSeat -Tenant $aliasTenant
        $learnUse = Get-AuditLogCopilotUse -Ctx $learnSeat -Tenant $learnTenant
        $aliasUse.State | Should -BeExactly 'Positive' -Because 'non-vacuity'
        foreach ($member in 'State', 'Interactions', 'DaysActive', 'Prompts', 'Hosts', 'Grounded', 'Sentence', 'HostSentence') { $aliasUse[$member] | Should -BeExactly $learnUse[$member] -Because "Get-AuditLogCopilotUse.$member" }
        (Test-AuditLogCopilotPromptVerified -Ctx $aliasSeat -Tenant $aliasTenant) | Should -Be (Test-AuditLogCopilotPromptVerified -Ctx $learnSeat -Tenant $learnTenant)
        (Get-AuditLogCopilotHostCount -Ctx $aliasSeat -Tenant $aliasTenant -Host 'Teams') | Should -Be (Get-AuditLogCopilotHostCount -Ctx $learnSeat -Tenant $learnTenant -Host 'Teams')
        (Get-AuditLogCopilotHostCount -Ctx $aliasSeat -Tenant $aliasTenant -Host 'Teams') | Should -Be 1 -Because 'non-vacuity: one Teams-hosted interaction'
        (Get-AuditLogUseItem -Ctx $aliasSeat -Tenant $aliasTenant) | Should -BeExactly (Get-AuditLogUseItem -Ctx $learnSeat -Tenant $learnTenant)
        (Test-AuditLogHumanUse -Ctx $aliasSeat -Tenant $aliasTenant) | Should -Be (Test-AuditLogHumanUse -Ctx $learnSeat -Tenant $learnTenant)
        $aliasState = Get-AuditLogCopilotSummaryState -Tenant $aliasTenant
        $learnState = Get-AuditLogCopilotSummaryState -Tenant $learnTenant
        foreach ($key in 'State', 'Reason', 'Window') { $aliasState[$key] | Should -BeExactly $learnState[$key] -Because "Get-AuditLogCopilotSummaryState.$key" }
    }

    It '<File>: a Teams-hosted ALIAS interaction is Teams activity exactly as Learn''s form is -- no card on a confirmed family; the unconfirmed twin and an alias on another host are master''s card' -ForEach @(
        @{ File = '090-TeamsUnbundling.ps1'; Seat = '090'; Tag = 'TEAMS_UNBUNDLING' }
        @{ File = '091-TeamsStandaloneShelfware.ps1'; Seat = '091'; Tag = 'TEAMS_STANDALONE_SHELFWARE' }
        @{ File = '256-ExoOnlyDowngrade.ps1'; Seat = '256'; Tag = 'EXO_ONLY_DOWNGRADE' }
    ) {
        $teams = @(New-IdfRecord -Id 'tm-1' -Identity 'Copilot.M365Copilot.Bizchat' -AppHost 'Teams' -Messages @(@{ Id = 'm'; isPrompt = $true }))
        $learn = @(New-IdfRecord -Id 'tm-1' -Identity 'Copilot.MicrosoftCopilot.Bizchat' -AppHost 'Teams' -Messages @(@{ Id = 'm'; isPrompt = $true }))
        $word = @(New-IdfRecord -Id 'wd-1' -Identity 'Copilot.M365Copilot.Apps' -AppHost 'Word' -Messages @(@{ Id = 'm'; isPrompt = $true }))
        $master = Get-IdfRun (New-IdfTeamsSeat $Seat) (New-IdfScenarioTenant -NoAudit) @($File)
        ($master.Tags -join ',') | Should -BeExactly $Tag -Because 'non-vacuity: master books this seat'

        $alias = Get-IdfRun (New-IdfTeamsSeat $Seat) (New-IdfScenarioTenant -UseProfileValue -ProfileValue (Get-IdfProfile $teams) -Confirmed @('copilot')) @($File)
        $alias.Seat.CopilotHosts | Should -BeExactly 'Teams 1' -Because 'non-vacuity: the stamper wrote the Teams host of the alias record'
        (Get-AuditLogCopilotHostCount -Ctx $alias.Seat -Tenant $alias.Tenant -Host 'Teams') | Should -Be 1
        $alias.Recs.Count | Should -Be 0 -Because 'a confirmed Teams-hosted alias interaction is Teams activity, and the card premises zero Teams activity'
        $learnRun = Get-IdfRun (New-IdfTeamsSeat $Seat) (New-IdfScenarioTenant -UseProfileValue -ProfileValue (Get-IdfProfile $learn) -Confirmed @('copilot')) @($File)
        Assert-IdfSameRun $alias $learnRun 'the alias against Learn''s form'

        $unconfirmed = Get-IdfRun (New-IdfTeamsSeat $Seat) (New-IdfScenarioTenant -UseProfileValue -ProfileValue (Get-IdfProfile $teams) -Confirmed @()) @($File)
        $unconfirmed.Seat.CopilotHosts | Should -BeExactly 'Teams 1' -Because 'the unconfirmed twin keeps the host list on the context'
        Assert-IdfSameRun $unconfirmed $master 'the unconfirmed twin'

        $elsewhere = Get-IdfRun (New-IdfTeamsSeat $Seat) (New-IdfScenarioTenant -UseProfileValue -ProfileValue (Get-IdfProfile $word) -Confirmed @('copilot')) @($File)
        (Get-AuditLogCopilotHostCount -Ctx $elsewhere.Seat -Tenant $elsewhere.Tenant -Host 'Teams') | Should -Be 0 -Because 'non-vacuity: the alias record on Word names no Teams host'
        if ($Tag -eq 'EXO_ONLY_DOWNGRADE') {
            # Audit finding 31 (owner decision 2026-12-16): the record holds a verified prompt, and an Exchange plan alone has no Word.
            $elsewhere.Recs.Count | Should -Be 1
            $elsewhere.Recs[0].Savings | Should -Be 0
            $elsewhere.Recs[0].Text | Should -BeLike '*The audit log shows a verified Copilot prompt for this account.*No smaller plan is proposed on this card until that use is reviewed.'
        } else { Assert-IdfSameRun $elsewhere $master 'an alias interaction on another host' }
    }

    It '<File>: a first-party agent record HOSTED IN TEAMS -- with a prompt in its metadata -- is no Teams activity: the card is master''s, confirmed or not, and the stamped host list is empty' -ForEach @(
        @{ File = '090-TeamsUnbundling.ps1'; Seat = '090'; Tag = 'TEAMS_UNBUNDLING' }
        @{ File = '091-TeamsStandaloneShelfware.ps1'; Seat = '091'; Tag = 'TEAMS_STANDALONE_SHELFWARE' }
        @{ File = '256-ExoOnlyDowngrade.ps1'; Seat = '256'; Tag = 'EXO_ONLY_DOWNGRADE' }
    ) {
        $agent = @(New-IdfRecord -Id 'ag-1' -Identity 'MicrosoftAgent.Word.BuiltIn_WordAgent' -AppHost 'Teams' -Messages @(@{ Id = 'm'; isPrompt = $true }) -Licence 'Premium')
        $built = Get-IdfProfile $agent
        $built[$script:idfUpn].MicrosoftAgentInteractions | Should -Be 1 -Because 'non-vacuity: the store counts the record as a first-party agent interaction'
        $built[$script:idfUpn].CopilotHosts | Should -BeExactly '' -Because 'no host of a first-party agent record reaches the host list'
        $master = Get-IdfRun (New-IdfTeamsSeat $Seat) (New-IdfScenarioTenant -NoAudit) @($File)
        ($master.Tags -join ',') | Should -BeExactly $Tag -Because 'non-vacuity: master books this seat'
        foreach ($state in @(@{ Name = 'confirmed'; Confirmed = @('copilot') }, @{ Name = 'every family confirmed'; Confirmed = $script:idfAll }, @{ Name = 'unconfirmed'; Confirmed = @() })) {
            $run = Get-IdfRun (New-IdfTeamsSeat $Seat) (New-IdfScenarioTenant -UseProfileValue -ProfileValue $built -Confirmed $state.Confirmed) @($File)
            Assert-IdfInt $run.Seat.MicrosoftAgentInteractions 1 "$($state.Name) : the count is stamped"
            (Get-AuditLogCopilotHostCount -Ctx $run.Seat -Tenant $run.Tenant -Host 'Teams') | Should -Be 0 -Because "$($state.Name) : no Teams host"
            Assert-IdfSameRun $run $master "a first-party agent record on a Teams host, $($state.Name)"
        }
    }

    It 'scenario 100 decides the same on the alias and on Learn''s form: the same card, text and figure (the identity is named nowhere on a card)' {
        $recordsOf = { param([string]$Prefix) @((New-IdfRecord -Id 'd-1' -Identity "$Prefix.Bizchat" -AppHost 'Office' -Messages @(@{ Id = 'm'; isPrompt = $true })), (New-IdfRecord -Id 'd-2' -Identity "$Prefix.Apps" -AppHost 'Word' -Messages @(@{ Id = 'm'; isPrompt = $false }))) }
        $alias = Get-IdfRun (New-IdfCopilotSeat) (New-IdfScenarioTenant -UseProfileValue -ProfileValue (Get-IdfProfile (& $recordsOf 'Copilot.M365Copilot')) -Confirmed @('copilot')) @('100-CopilotAdoption.ps1')
        $learn = Get-IdfRun (New-IdfCopilotSeat) (New-IdfScenarioTenant -UseProfileValue -ProfileValue (Get-IdfProfile (& $recordsOf 'Copilot.MicrosoftCopilot')) -Confirmed @('copilot')) @('100-CopilotAdoption.ps1')
        ($alias.Tags -join ',') | Should -BeExactly 'COPILOT_ACTIVE' -Because 'non-vacuity: one verified prompt makes the holder active'
        Assert-IdfSameRun $alias $learn 'the alias against Learn''s form'
    }
}

Describe 'The consumer census -- an agent-only CONFIRMED seat against its UNCONFIRMED twin, consumer by consumer (identity fix, Task 3: ID-8)' {
    # Every consumer of the shared human-use check follows the metric through the one table, and every reader that must not see it does not move. Each row runs the REAL Evaluate of the consumer's
    # scenario on four tenants over a fresh seat each time: none (a tenant as it was before the collector: master), confirmed (6 first-party agent interactions, the copilot family confirmed),
    # unconfirmed (the same entry, nothing confirmed: the real state until 2026-10-25) and quiet (the same tenant flags with NO agent count: the control that isolates the agent count as the only difference).
    # The card, tag and figure are asserted on both twins; the unconfirmed twin and the quiet control are master's run byte for byte in every row.

    It '050: a confirmed first-party agent count is a person at work -- the Tier-1 whole-licence card is WITHDRAWN (never zeroed in place); the unconfirmed twin and the quiet control are master''s card' {
        $census = Get-IdfCensus -Make { New-IdfIdleSeat } -Files @('050-NoActivity.ps1')
        ($census.Master.Tags -join ',') | Should -BeExactly 'NO_ACTIVITY' -Because 'non-vacuity: on master 050 books this idle seat'
        $masterCard = Get-IdfCard $census.Master 'NO_ACTIVITY'
        $masterCard.Tier | Should -Be 1
        $masterCard.Savings | Should -BeGreaterThan 0
        Assert-IdfInt $census.Confirmed.Seat.MicrosoftAgentInteractions 6 'the stamped count'
        Assert-IdfDecision (Test-AuditLogHumanUse -Ctx $census.Confirmed.Seat -Tenant $census.Confirmed.Tenant) $true 'non-vacuity: the shared check says the seat is at work'
        $census.Confirmed.Recs.Count | Should -Be 0 -Because 'no NO_ACTIVITY, COLD_STORAGE or BACKGROUND_SYNC: the card is withdrawn, never zeroed in place (OutputWriter would book a Tier-1 rec at 0 for the whole licence)'
        Assert-IdfSameRun $census.Unconfirmed $census.Master 'the unconfirmed twin'
        Assert-IdfSameRun $census.Quiet $census.Master 'the quiet control'
    }

    It '170 (the twin conjunct of 050''s gate): on an idle seat with a 15 GB mailbox the confirmed count turns master''s NO_ACTIVITY and COLD_STORAGE into the one STORAGE_WARNING card, which names the agent item in its activity sentence at Savings 0 and Review' {
        $census = Get-IdfCensus -Make { New-IdfIdleSeat -MailboxMB 15360 } -Files @('050-NoActivity.ps1', '170-StorageWarnings.ps1')
        ($census.Master.Tags -join ',') | Should -BeExactly 'COLD_STORAGE,NO_ACTIVITY' -Because 'non-vacuity: master reports this seat as idle with a big mailbox'
        ($census.Confirmed.Tags -join ',') | Should -BeExactly 'STORAGE_WARNING' -Because '050 books nothing and 170 reports the data'
        $card = Get-IdfCard $census.Confirmed 'STORAGE_WARNING'
        $card.Savings | Should -Be 0
        $card.Tier | Should -Be 2
        $card.Confidence | Should -BeExactly 'Review'
        $card.Text | Should -BeLike '* Measured activity in the report period: 6 interactions with Microsoft first-party agents observed in the last 90 days. All measured workloads sit below*'
        $card.Text | Should -Not -BeLike '*only measured activity is OneDrive sync*'
        $card.Text | Should -BeLike '*The account is in use, so this is a data-hygiene observation rather than a licensing finding.*'
        Assert-IdfSameRun $census.Unconfirmed $census.Master 'the unconfirmed twin'
        Assert-IdfSameRun $census.Quiet $census.Master 'the quiet control'
    }

    It '125: the no-dependency guest card drops from High to Review and gains the activity sentence and a sentence naming the agent item -- the figure, tier, category and stamp are master''s (a Tier-1 card is never zeroed in place); the unconfirmed twin and the quiet control are master''s card' {
        $census = Get-IdfCensus -Make { New-IdfGuestSeat } -Files @('125-GuestReview.ps1')
        ($census.Master.Tags -join ',') | Should -BeExactly 'GUEST_REVIEW'
        $masterCard = Get-IdfCard $census.Master 'GUEST_REVIEW'
        $masterCard.Confidence | Should -BeExactly 'High' -Because 'non-vacuity: master''s no-dependency card on this seat is High'
        $masterCard.Tier | Should -Be 1
        $anchor = 'The license may be a candidate for removal. '
        ([regex]::Matches($masterCard.Text, [regex]::Escape($anchor))).Count | Should -Be 1 -Because 'non-vacuity: the anchor the activity sentence follows is in master''s card once'
        $card = Get-IdfCard $census.Confirmed 'GUEST_REVIEW'
        $activity = "This guest holds $($census.Confirmed.Seat.LicenseFriendly) and shows activity in the period -- review what that access is used for before treating the license as removable. "
        $evidence = 'The audit log shows 6 interactions with Microsoft first-party agents observed in the last 90 days by this guest. '
        $card.Text | Should -BeExactly $masterCard.Text.Replace($anchor, $anchor + $activity + $evidence)
        $card.Confidence | Should -BeExactly 'Review'
        $card.Savings | Should -Be $masterCard.Savings
        $card.Tier | Should -Be $masterCard.Tier
        $card.Category | Should -BeExactly $masterCard.Category
        (Get-IdfStamp $card) | Should -BeExactly (Get-IdfStamp $masterCard)
        Assert-IdfSameRun $census.Unconfirmed $census.Master 'the unconfirmed twin'
        Assert-IdfSameRun $census.Quiet $census.Master 'the quiet control'
    }

    It '265: the fallback "No activity detected across any workload" is dropped beside the confirmed count -- master''s card minus that one sentence, at master''s figure, confidence, tier and category; the unconfirmed twin and the quiet control keep the sentence' {
        $census = Get-IdfCensus -Make { New-IdfF1Seat -Skus @('SPE_F1') -Set @{ HasAnyActivity = $false } } -Files @('265-F3ToF1Downgrade.ps1')
        $fallback = ' No activity detected across any workload in the report period.'
        $masterCard = Get-IdfCard $census.Master 'F3_TO_F1'
        $masterCard.Text.Contains($fallback) | Should -BeTrue -Because 'non-vacuity: master''s card claims no activity at all for this seat'
        $figure = [math]::Round(([decimal](Get-SkuMonthlyPrice 'SPE_F1') - [decimal](Get-SkuMonthlyPrice 'M365_F1')) * 12, 2)
        $masterCard.Savings | Should -Be $figure -Because 'non-vacuity: master books the F3 to F1 delta'
        $card = Get-IdfCard $census.Confirmed 'F3_TO_F1'
        $card.Text | Should -BeExactly $masterCard.Text.Replace($fallback, '') -Because 'the card is master''s card minus that one sentence'
        $card.Savings | Should -Be $masterCard.Savings -Because 'no authoring event, no launch: the F1 saving stands'
        $card.Confidence | Should -BeExactly $masterCard.Confidence
        $card.Tier | Should -Be $masterCard.Tier
        $card.Category | Should -BeExactly $masterCard.Category
        Assert-IdfSameRun $census.Unconfirmed $census.Master 'the unconfirmed twin'
        Assert-IdfSameRun $census.Quiet $census.Master 'the quiet control'
    }

    It '130: a legacy-protocol seat the log shows at work books nothing -- Savings 0 at Review, the figure in the comparison voice, the evidence naming the agent item; the unconfirmed twin and the quiet control are master''s booked card' {
        $census = Get-IdfCensus -Make { New-IdfLegacySeat -Client pop3 } -Files @('130-LegacyServiceAccount.ps1')
        $masterCard = Get-IdfCard $census.Master 'LEGACY_SERVICE'
        $masterCard.Savings | Should -BeGreaterThan 0 -Because 'non-vacuity: this seat books its Exchange-only replacement on master'
        $masterCard.Confidence | Should -BeExactly 'Medium'
        $masterCard.Text | Should -BeLike '*Potential savings:*'
        $card = Get-IdfCard $census.Confirmed 'LEGACY_SERVICE'
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be 0
        $card.Confidence | Should -BeExactly 'Review'
        $card.Tier | Should -Be 2
        $card.Text | Should -BeLike '*This account also shows activity beyond email (6 interactions with Microsoft first-party agents observed in the last 90 days). A working user, not just a background integration, may be behind the legacy-protocol pattern. That activity contradicts the Exchange-only premise, so no savings are booked here*'
        $card.Text | Should -BeLike '*shown for comparison only and not booked here*'
        $card.Text | Should -Not -BeLike '*Potential savings:*'
        Assert-IdfSameRun $census.Unconfirmed $census.Master 'the unconfirmed twin'
        Assert-IdfSameRun $census.Quiet $census.Master 'the quiet control'
    }

    It '135, <Arm>: a forwarding mailbox the log shows at work books nothing -- Savings 0 at Review, the evidence clause naming the agent item; the unconfirmed twin and the quiet control are master''s booked card' -ForEach @(
        @{ Arm = 'low-mail arm'; Forward = 'low'; Clause = 'This account also shows active non-email workloads (6 interactions with Microsoft first-party agents observed in the last 90 days). The license is serving more than the forwarding mailbox, so its full cost is not booked as reclaimable.' }
        @{ Arm = 'dormant arm'; Forward = 'dormant'; Clause = 'This account also shows app use beyond email (6 interactions with Microsoft first-party agents observed in the last 90 days), which an interactive sign-in record does not capture.' }
    ) {
        $census = Get-IdfCensus -Make { New-IdfLegacySeat -Client outlook -Forward $Forward } -Files @('135-ForwardingMailbox.ps1')
        $masterCard = Get-IdfCard $census.Master 'FORWARDING_MAILBOX'
        $masterCard.Savings | Should -Be ([decimal]$census.Master.Seat.AnnualCost) -Because 'non-vacuity: master books the whole licence as a Mail Contact reclaim'
        $masterCard.Confidence | Should -BeExactly 'Medium'
        $card = Get-IdfCard $census.Confirmed 'FORWARDING_MAILBOX'
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be 0
        $card.Confidence | Should -BeExactly 'Review'
        $card.Tier | Should -Be 2
        $card.Text | Should -BeLike "*$Clause*"
        Assert-IdfSameRun $census.Unconfirmed $census.Master 'the unconfirmed twin'
        Assert-IdfSameRun $census.Quiet $census.Master 'the quiet control'
    }

    It '095, <Arm>: the add-on reclaim card gains the evidence as a sentence of its own in the place the audit item always takes -- the figure, tier, confidence and stamp are master''s; the unconfirmed twin and the quiet control are master''s card' -ForEach @(
        @{ Arm = 'Teams Premium after an organizer-silent period (the sentence follows the activity note)'; Skus = @('SPE_E3', 'Microsoft_Teams_Premium'); Set = @{ TeamsMeetingsOrganized = 0; TeamsTotal = 0; EmailTotal = 120 }; Tag = 'INACTIVE_ADDON'; Anchor = 'activeNote' }
        @{ Arm = 'Power BI Pro with no activity note (the sentence goes BEFORE the closing money sentence)'; Skus = @('SPE_E3', 'POWER_BI_PRO'); Set = @{ UsesDesktop = $false; UsesWeb = $false; UsesMobile = $false; SPTotal = 0 }; Tag = 'INACTIVE_ADDON'; Anchor = 'money' }
    ) {
        $census = Get-IdfCensus -Make { New-IdfAddOnSeat -Skus $Skus -Set $Set } -Files @('095-Shelfware.ps1')
        $masterCard = Get-IdfCard $census.Master $Tag
        $masterCard.Savings | Should -BeGreaterThan 0 -Because 'non-vacuity: master books the idle add-on'
        $masterCard.Text | Should -Not -BeLike '*audit log*'
        $anchorText = $(if ($Anchor -eq 'activeNote') { [regex]::Match($masterCard.Text, ' User is active elsewhere: [^.]*\.').Value } else { [regex]::Match($masterCard.Text, ' Annual cost: [^ ]+\.$').Value })
        $anchorText | Should -Not -BeNullOrEmpty -Because 'non-vacuity: master''s card carries the anchor the audit sentence takes its place at'
        $card = Get-IdfCard $census.Confirmed $Tag
        $expected = $(if ($Anchor -eq 'activeNote') { $masterCard.Text.Replace($anchorText, "$anchorText $($script:idfEvidence6)") } else { $masterCard.Text.Replace($anchorText, " $($script:idfEvidence6)$anchorText") })
        $card.Text | Should -BeExactly $expected
        $card.Savings | Should -Be $masterCard.Savings
        $card.Tier | Should -Be $masterCard.Tier
        $card.Confidence | Should -BeExactly $masterCard.Confidence
        (Get-IdfStamp $card) | Should -BeExactly (Get-IdfStamp $masterCard)
        Assert-IdfSameRun $census.Unconfirmed $census.Master 'the unconfirmed twin'
        Assert-IdfSameRun $census.Quiet $census.Master 'the quiet control'
    }

    It '100: an idle Copilot holder the confirmed log shows at work takes the Savings-0 watchlist card with the caveat (the rows above and below pin its text); the unconfirmed twin and the quiet control are master''s reclaim' {
        $census = Get-IdfCensus -Make { New-IdfCopilotSeat } -Files @('100-CopilotAdoption.ps1')
        ($census.Master.Tags -join ',') | Should -BeExactly 'COPILOT_RECLAIM' -Because 'non-vacuity: master books the reclaim of this idle holder'
        ($census.Confirmed.Tags -join ',') | Should -BeExactly 'COPILOT_WATCHLIST'
        (Get-IdfCard $census.Confirmed 'COPILOT_WATCHLIST').Savings | Should -Be 0
        (Get-IdfCard $census.Confirmed 'COPILOT_WATCHLIST').Text | Should -BeLike "* $($script:idfEvidence6) $($script:idfCaveat) *"
        Assert-IdfSameRun $census.Unconfirmed $census.Master 'the unconfirmed twin'
        Assert-IdfSameRun $census.Quiet $census.Master 'the quiet control'
    }

    It '<Name>: a confirmed first-party agent count moves NOTHING -- the card this tree writes with no audit data (these consumers are master''s code), byte for byte, with the copilot family confirmed (the unconfirmed twin and the quiet control too), and the quiet control''s card with every family confirmed and the coverage stated -- <Why>' -ForEach @(
        @{ Name = '080 F1 body note'; Files = @('080-FrontlinePipeline.ps1'); Make = { New-IdfF1Seat }; Tag = 'FRONTLINE'; Why = 'no launch, no flow event and no authoring event: F1 is neither blocked nor sent to F3' }
        @{ Name = '081 F1 callout (Business Basic)'; Files = @('081-BusinessToFrontline.ps1'); Make = { New-IdfF1Seat -Skus @('O365_BUSINESS_ESSENTIALS') }; Tag = 'FRONTLINE_DOWNGRADE'; Why = 'the same, on 081''s booked arm' }
        @{ Name = '265 booked F1 card (F3 holder)'; Files = @('265-F3ToF1Downgrade.ps1'); Make = { New-IdfF1Seat -Skus @('SPE_F1') }; Tag = 'F3_TO_F1'; Why = 'the F1 saving stands: chat never blocks F1' }
        @{ Name = '090'; Files = @('090-TeamsUnbundling.ps1'); Make = { New-IdfTeamsSeat '090' }; Tag = 'TEAMS_UNBUNDLING'; Why = 'a first-party agent record counts no host, so there is no Teams activity' }
        @{ Name = '091'; Files = @('091-TeamsStandaloneShelfware.ps1'); Make = { New-IdfTeamsSeat '091' }; Tag = 'TEAMS_STANDALONE_SHELFWARE'; Why = 'the same, at Tier-1 stakes' }
        @{ Name = '256'; Files = @('256-ExoOnlyDowngrade.ps1'); Make = { New-IdfTeamsSeat '256' }; Tag = 'EXO_ONLY_DOWNGRADE'; Why = 'the same, on the third zero-Teams gate' }
    ) {
        $census = Get-IdfCensus -Make $Make -Files $Files
        (Select-IdfRec $census.Master $Tag) | Should -Not -BeNullOrEmpty -Because "non-vacuity: master writes the $Tag card on this seat"
        Assert-IdfInt $census.Confirmed.Seat.MicrosoftAgentInteractions 6 'the stamped count'
        Assert-IdfDecision (Test-AuditLogHumanUse -Ctx $census.Confirmed.Seat -Tenant $census.Confirmed.Tenant) $true 'non-vacuity: the shared check says the seat is at work, so the consumer''s silence is its own'
        Assert-IdfSameRun $census.Confirmed $census.Master "$Name beside the confirmed count"
        Assert-IdfSameRun $census.Unconfirmed $census.Master "$Name beside the unconfirmed count"
        Assert-IdfSameRun $census.Quiet $census.Master "$Name with no count"
        $wide = Get-IdfCensus -Make $Make -Files $Files -Families $script:idfAll -Coverage $true
        Assert-IdfSameRun $wide.Confirmed $wide.Quiet "$Name with every family confirmed and the coverage stated: the agent count against the same tenant without it"
    }

    It '050''s Power Platform note: the agent count is no Power Platform use -- 050 never reaches the note for the seat (the gate takes it first), the clause 050 asks answers the state the quiet control gets, and the unconfirmed twin carries master''s unread note byte for byte' {
        $census = Get-IdfCensus -Make { New-IdfIdleSeat -Skus @('SPE_E3', 'POWERAPPS_PER_USER') } -Files @('050-NoActivity.ps1')
        $masterCard = Get-IdfCard $census.Master 'NO_ACTIVITY'
        $masterCard.Text | Should -BeLike '*Note: user holds Power Apps Premium -- Power Automate flows and Power Apps run server-side without generating M365 app activity. Review usage via Power Platform admin center before removing.*' -Because 'non-vacuity: master''s card carries the unread note'
        $census.Confirmed.Recs.Count | Should -Be 0 -Because 'the gate takes the seat before the note is built'
        Assert-IdfSameRun $census.Unconfirmed $census.Master 'the unconfirmed twin: the unread note'
        Assert-IdfSameRun $census.Quiet $census.Master 'the quiet control'
        foreach ($coverage in $false, $true) {
            $wide = Get-IdfCensus -Make { New-IdfIdleSeat -Skus @('SPE_E3', 'POWERAPPS_PER_USER') } -Files @('050-NoActivity.ps1') -Families $script:idfAll -Coverage $coverage
            $withAgent = Get-PowerPlatformUseClause -Ctx $wide.Confirmed.Seat -Tenant $wide.Confirmed.Tenant -Families @('powerapps', 'flow', 'copilot')
            $without = Get-PowerPlatformUseClause -Ctx $wide.Quiet.Seat -Tenant $wide.Quiet.Tenant -Families @('powerapps', 'flow', 'copilot')
            $withAgent.State | Should -Not -BeExactly 'Positive' -Because "the first-party agent count is not a Power Platform metric (coverage stated: $coverage)"
            foreach ($member in 'State', 'Window', 'Absence', 'Use') { $withAgent[$member] | Should -BeExactly $without[$member] -Because "the clause 050 asks answers the same $member with and without the agent count (coverage stated: $coverage)" }
            $wide.Confirmed.Recs.Count | Should -Be 0 -Because 'and 050 still stands down on the seat'
        }
    }

    It '283 (the Power Apps review card, PR 4 of the lane): a confirmed first-party agent count moves NOTHING -- silent on every twin while only copilot is confirmed, and with every family confirmed and the coverage stated the card beside the agent count is the quiet control''s card byte for byte (decision D4: a person at work, not Power Apps use)' {
        # 283 declares DependsOn AuditLogData, which the orchestrator adds on a loaded collection: the census tenants carry the token whenever they carry audit data, so the engine reaches the
        # card and its silence is its own, never the token gate's.
        $files283 = @('283-PowerAppsActivityReview.ps1')
        $run283 = {
            param([string]$Kind, [string[]]$Families, [bool]$Coverage)
            $tenant = New-IdfCensusTenant $Kind -Families $Families -Coverage $Coverage
            if ($Kind -ne 'none') { $tenant['AvailableData'] = [string[]](@($tenant['AvailableData']) + 'AuditLogData') }
            Get-IdfRun (New-IdfScenarioSeat -Skus @('SPE_E3', 'POWERAPPS_PER_USER') -SignInDays 10) $tenant $files283
        }
        $master = & $run283 'none' $script:idfAll $false
        $master.Recs.Count | Should -Be 0 -Because 'master (no audit data) writes no review card'
        foreach ($kind in 'confirmed', 'unconfirmed', 'quiet') {
            $narrow = & $run283 $kind @('copilot') $false
            (Get-PowerPlatformUseClause -Ctx $narrow.Seat -Tenant $narrow.Tenant -Families $script:idfAll).State | Should -Not -BeExactly 'MeasuredZero' -Because "non-vacuity: with only copilot confirmed the clause is no measured zero ($kind)"
            Assert-IdfSameRun $narrow $master "283 with only copilot confirmed, $kind"
        }
        $wideConfirmed = & $run283 'confirmed' $script:idfAll $true
        $wideQuiet = & $run283 'quiet' $script:idfAll $true
        $wideUnconfirmed = & $run283 'unconfirmed' $script:idfAll $true
        Assert-IdfInt $wideConfirmed.Seat.MicrosoftAgentInteractions 6 'the stamped count'
        Assert-IdfDecision (Test-AuditLogHumanUse -Ctx $wideConfirmed.Seat -Tenant $wideConfirmed.Tenant) $true 'non-vacuity: the shared check says the seat is at work'
        (Get-PowerPlatformUseClause -Ctx $wideConfirmed.Seat -Tenant $wideConfirmed.Tenant -Families $script:idfAll).State | Should -BeExactly 'MeasuredZero' -Because 'the agent count is not one of the four Power Platform counts'
        ($wideQuiet.Tags -join ',') | Should -BeExactly 'POWER_APPS_REVIEW' -Because 'non-vacuity: the quiet control (every family confirmed, coverage stated, measured zeros) writes the card'
        (Get-IdfCard $wideQuiet 'POWER_APPS_REVIEW').Savings | Should -Be 0
        Assert-IdfSameRun $wideConfirmed $wideQuiet '283 with every family confirmed and the coverage stated: the agent count against the same tenant without it'
        $wideUnconfirmed.Recs.Count | Should -Be 0 -Because 'with nothing confirmed the clause is Unread and the card is silent'
    }

    It 'the census covers every scenario that reads the shared human-use check or the Teams host, the F1 block or the Power Platform clause: a new consumer fails this pin until it is added' {
        $moving = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($name in '050-NoActivity.ps1', '095-Shelfware.ps1', '100-CopilotAdoption.ps1', '125-GuestReview.ps1', '130-LegacyServiceAccount.ps1', '135-ForwardingMailbox.ps1', '170-StorageWarnings.ps1', '265-F3ToF1Downgrade.ps1') { [void]$moving.Add($name) }
        $unmoving = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($name in '050-NoActivity.ps1', '080-FrontlinePipeline.ps1', '081-BusinessToFrontline.ps1', '090-TeamsUnbundling.ps1', '091-TeamsStandaloneShelfware.ps1', '125-GuestReview.ps1', '256-ExoOnlyDowngrade.ps1', '265-F3ToF1Downgrade.ps1', '283-PowerAppsActivityReview.ps1') { [void]$unmoving.Add($name) }
        $humanUseReaders = @('Test-AuditLogHumanUse', 'Get-AuditLogUseItem', 'Get-HumanAppUseEvidence', 'Test-AuditLogFirstPartyAgentUse')
        $otherReaders = @('Get-AuditLogCopilotHostCount', 'Test-AuditLogAgentAuthoringBlocksF1', 'Get-AuditLogF1RightsItem', 'Get-PowerPlatformUseClause')
        $files = @(Get-ChildItem -Path (Join-Path $script:idfRoot 'scenarios') -Filter '*.ps1' -File)
        $files.Count | Should -BeGreaterThan 50 -Because 'non-vacuity: the scenario files must be found'
        $foundMoving = [System.Collections.Generic.List[string]]::new()
        $foundOther = [System.Collections.Generic.List[string]]::new()
        foreach ($file in $files) {
            $tokens = $null
            $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
            @($errors).Count | Should -Be 0 -Because "$($file.Name) must parse for its calls to be read"
            $called = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() })
            if (@($humanUseReaders | Where-Object { $_ -in $called }).Count -gt 0) { $foundMoving.Add($file.Name) }
            if (@($otherReaders | Where-Object { $_ -in $called }).Count -gt 0) { $foundOther.Add($file.Name) }
        }
        $foundMoving.Count | Should -BeGreaterThan 4 -Because 'non-vacuity: the pin found consumers'
        @($foundMoving | Where-Object { -not $moving.Contains($_) }) | Should -BeNullOrEmpty -Because 'a scenario that reads the shared human-use check is not in the census: add its row (moving) above'
        @($foundOther | Where-Object { -not $unmoving.Contains($_) -and -not $moving.Contains($_) }) | Should -BeNullOrEmpty -Because 'a scenario that reads the Teams host, the F1 block or the Power Platform clause is not in the census: add its row (unchanged) above'
    }
}

Describe 'Scenario 100 source -- the caveat is decided by the Helpers reader, spliced into the one string both WATCHLIST forms carry, and no metric is named (identity fix, Task 3)' {
    BeforeAll {
        $tokens = $null
        $errors = $null
        $script:idfAst100 = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path (Join-Path $script:idfRoot 'scenarios') '100-CopilotAdoption.ps1'), [ref]$tokens, [ref]$errors)
        $script:idfAst100Errors = @($errors).Count
        $script:idfAst100Strings = @($script:idfAst100.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true))
    }

    It 'the scenario parses and asks Test-AuditLogFirstPartyAgentUse exactly once, as -Ctx $ctx -Tenant $tenant' {
        $script:idfAst100Errors | Should -Be 0
        $calls = @($script:idfAst100.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Test-AuditLogFirstPartyAgentUse' }, $true))
        $calls.Count | Should -Be 1
        ($calls[0].Extent.Text -replace '\s+', ' ') | Should -BeExactly 'Test-AuditLogFirstPartyAgentUse -Ctx $ctx -Tenant $tenant'
    }

    It 'the call is the condition of an if whose body is ONE statement -- $wlAuditText100 += the owner''s caveat -- inside the guard that the evidence item is non-blank, so an unconfirmed or audit-free card never carries it' {
        $call = @($script:idfAst100.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Test-AuditLogFirstPartyAgentUse' }, $true))[0]
        $ifStatement = $call.Parent
        while ($null -ne $ifStatement -and $ifStatement -isnot [System.Management.Automation.Language.IfStatementAst]) { $ifStatement = $ifStatement.Parent }
        $ifStatement | Should -Not -BeNullOrEmpty -Because 'the reader is an if condition'
        $ifStatement.Clauses.Count | Should -Be 1
        ($ifStatement.Clauses[0].Item1.Extent.Text -replace '\s+', ' ') | Should -BeExactly 'Test-AuditLogFirstPartyAgentUse -Ctx $ctx -Tenant $tenant' -Because 'the condition is the reader alone'
        $ifStatement.ElseClause | Should -BeNullOrEmpty
        $body = @($ifStatement.Clauses[0].Item2.Statements)
        $body.Count | Should -Be 1
        $body[0] | Should -BeOfType ([System.Management.Automation.Language.AssignmentStatementAst])
        $body[0].Operator | Should -Be ([System.Management.Automation.Language.TokenKind]::PlusEquals)
        $body[0].Left.Extent.Text | Should -BeExactly '$wlAuditText100'
        $body[0].Right.Extent.Text | Should -BeExactly "' $($script:idfCaveat)'" -Because 'the sentence the owner approved (DB), with its leading space, in the US spelling'
        # the guard: some enclosing if tests the evidence item
        $outer = $ifStatement.Parent
        $guarded = $false
        while ($null -ne $outer) {
            if ($outer -is [System.Management.Automation.Language.IfStatementAst] -and $outer.Clauses[0].Item1.Extent.Text -like '*$wlAuditItem100*') { $guarded = $true }
            $outer = $outer.Parent
        }
        $guarded | Should -BeTrue -Because 'the caveat follows the evidence sentence and exists only beside it'
    }

    It 'the caveat is one string constant of the file and sits in NO other arm; $wlAuditText100 is spliced into BOTH card forms (the measured one and the unavailable-report one) and nowhere else' {
        @($script:idfAst100Strings | Where-Object { $_.Value -like '*establish use of the paid*' }).Count | Should -Be 1 -Because 'COPILOT_ACTIVE, RECLAIM and the other cards carry no caveat'
        @($script:idfAst100Strings | Where-Object { $_.Value -eq " $($script:idfCaveat)" }).Count | Should -Be 1
        $splices = @($script:idfAst100.FindAll({ param($node) $node -is [System.Management.Automation.Language.VariableExpressionAst] -and $node.VariablePath.UserPath -ceq 'wlAuditText100' }, $true) | Where-Object { $_.Parent -is [System.Management.Automation.Language.ExpandableStringExpressionAst] })
        $splices.Count | Should -Be 3 -Because 'the measured, the unavailable-report and the unestablished-use (audit finding 31) WATCHLIST forms splice the audit text'
        $forms = @($splices | ForEach-Object { $_.Parent.Value })
        @($forms | Where-Object { $_ -like '*Candidate for enablement/training before reclaiming.*' }).Count | Should -Be 1
        @($forms | Where-Object { $_ -like '*Copilot usage could not be measured from the usage report (the Copilot usage report was unavailable)*' }).Count | Should -Be 1
    }

    It 'the scenario names no metric: no string, variable or member called MicrosoftAgentInteractions, and the evidence is asked from Helpers exactly once, unscoped' {
        @($script:idfAst100Strings | Where-Object { $_.Value -ceq 'MicrosoftAgentInteractions' }).Count | Should -Be 0
        @($script:idfAst100.FindAll({ param($node) $node -is [System.Management.Automation.Language.VariableExpressionAst] -and $node.VariablePath.UserPath -match 'MicrosoftAgent' }, $true)).Count | Should -Be 0
        @($script:idfAst100.FindAll({ param($node) $node -is [System.Management.Automation.Language.MemberExpressionAst] -and $node.Member.Extent.Text -match 'MicrosoftAgent' }, $true)).Count | Should -Be 0
        $uses = @($script:idfAst100.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Get-AuditLogUseItem' }, $true))
        $uses.Count | Should -Be 1
        ($uses[0].Extent.Text -replace '\s+', ' ') | Should -BeExactly 'Get-AuditLogUseItem -Ctx $ctx -Tenant $tenant'
    }
}

# ---- end of the Task 3 Describes ----
