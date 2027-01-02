using module ..\modules\Classes.psm1
Set-StrictMode -Version Latest

# AuditLogKeepSignals.Tests.ps1 -- audit-log collector PR 2 ("keep signals and hedges"): the first consumers of the audit-log fields PR 1 collects.
#
# This container starts with Task 2 of the plan: the confirmation gate, the positive reader, the eligibility rule and the state helper.
#   * AuditLogCollection's confirmation list (Get-AuditLogConfirmedFamilies): flow and copilot since 2026-10-25 (empty before), a literal, a copy, with the criteria written beside it.
#   * Helpers' eligibility rule, once, for three consumers: Test-AuditLogHumanUse, Get-AuditLogUseItem and Get-PowerPlatformUseClause. A count is read only
#     when the TENANT's collection is loaded (N1), the count is positive and its family is confirmed (strict D1, owner decision 2026-10-22). A positive of an
#     unconfirmed family stays on the context and in the CSV and changes nothing; it is never read as a zero either.
#   * The state helper's four states, in order: Positive, Unread, MeasuredZero, ObservedZero (R1: an unreadable raw count is an unknown, never an absence).
# Task 3 adds the builder's audit-log item (Get-HumanAppUseEvidence appends Get-AuditLogUseItem's phrase LAST, as ONE item after the web, Cloud PC and Power BI items), the
# chains through the REAL 130 and 135 Evaluate blocks (Invoke-Scenarios, with the scenario error total asserted) and the Task 2 review's polish pins: the private family-flag
# reader (a text or a number is no flag), the -Subject case, and the confirmation list's tenant type (only a [hashtable] speaks).
# Task 4 adds 050 and its 170 twin (spec 6.2), every case through the REAL Evaluate blocks (Invoke-Scenarios over the pair, the seat stamped by the real Set-AuditLogContextFields, the
# scenario error total asserted): 050's activity gate and its passive-sync exclusion read Test-AuditLogHumanUse, so an account the log shows at work gets no NO_ACTIVITY, COLD_STORAGE or
# BACKGROUND_SYNC and its UNCONFIRMED twin fires exactly as the seat with no audit data; 170's conjunct is the gate's complement and its sync-only wording excludes audit use, naming the
# audit item in the activity sentence (R2); 050's Power Platform note is three-state, today's two sentences byte for byte while the log cannot speak. The lockstep Describe of
# tests/Scenarios.Tests.ps1 (BF-073) proves the 050/170 partition exclusive and exhaustive over the audit axis. The fix round after the Task 4 review adds scenario 100: its Copilot
# reclaim asserts "zero M365 workload activity" and stood down on the PRESENCE of 050's card, which 050 now withdraws on audit use, so the reclaim stands down on the same evidence
# (PR 2: a separate flag at its money guard; PR 3, Task 3: a term of 100's own workload gate, so the idle holder the log shows at work takes the WATCHLIST card at Savings 0; never a term of the
# absorbing-claimant flag and never a top-of-Evaluate return).
# Task 5 adds 080 and 081, the two scenarios that offer Microsoft 365 F1 (spec 6.3, owner decision D2), every case through the REAL Evaluate blocks (each scenario alone, the seat stamped by the real
# stamper, the scenario error total asserted): a launch or a flow authoring event of a CONFIRMED family sends the F1-fit seat to the F3 target the files already fall back to for a mail read (BF-063),
# at the F3 figure; its unconfirmed twin and the seat with no audit data keep F1 and today's text byte for byte; and the F1 sentences are three-state, today's wording while the log cannot speak.
# Task 6 adds 265, the one scenario whose only target is Microsoft 365 F1 (spec 6.3), every case through the REAL Evaluate block (the scenario alone, the seat stamped by the real stamper, the scenario error total
# asserted): a launch or a flow authoring event of a CONFIRMED family leaves nothing to fall back to (F1 lacks Power Apps and Power Automate), so the card stays at Tier 2, books nothing and drops to Review, its
# figure in the comparison voice and no stamp (265 stamps nothing); a confirmed hold keeps the hold voice and a SharePoint contradiction keeps its evidence sentence; its note is three-state, today's wording byte
# for byte while the log cannot speak. The F1-fit helpers of Task 5 are reused (the seat is the same shape on an F3 holder).
# Task 7 adds 125, the guest review (spec 6.3), every case through the REAL Evaluate block (the scenario alone, or beside a stub prior card where the arm books beside an earlier one; the seat stamped by the real
# stamper; the scenario error total asserted): its four Power Platform notes (the swap, increment, covered-outright and no-dependency cards) are built by ONE local function and are three-state -- today's note byte for
# byte while the log cannot speak, the absence following it when it can (a measured zero narrows the note to what THIS AUDIT does not read: model-driven app use IS in the audit log wherever Dataverse logging is on, only
# flow runs are not) -- and a confirmed Power Apps launch or flow authoring event is named in the note, which asks which license supports the use and never claims the assignment under review is its prerequisite. A
# Tier-1 card is never zeroed in place: ANY confirmed audit-log use (a launch, a flow, an agent or Copilot count: the same reader as 050, 170, 100 and 265's fallback, owner decision 2026-10-23) changes the no-dependency card's confidence (High to Review) and adds its activity sentence, never a figure, while the note stays keyed on the Power Apps and flow families (round 2). The same task re-bases 050's observed and measured notes ("are not read by this
# audit": the early adversarial pass, a card may only say what this audit reads) and adds the measured and partial states of 265's "No activity detected" sentence to the Task 6 Describe.
# Task 8a (the items the gates task carried) adds two things to existing Describes: the eligibility rule fails closed on a collection whose AuditLogProfile is not a dictionary (a positive prepopulated on a
# context counts for nothing under it; the N1 Describe, mutant KS-21b), and scenario 100's stand-down is run for a GUEST, with a mailbox and with none (owner decision 2026-10-23: kept for every confirmed
# count, guests included; mutant KS-25e).
# Task 9b (the owner's "maximize usable signals" rule, 2026-08-28) makes 125's no-dependency card NAME the confirmed audit-log evidence that made it Review when nothing else on the card does: the activity sentence
# is followed by "The audit log shows <evidence> by this guest." (Helpers' Get-AuditLogUseItem, the phrase 170 and the 130 / 135 builder use) for an agent interaction, an agent authoring event or a Copilot
# interaction. A Power Apps launch or a flow authoring event is named by the Power Platform note and never twice, and because Get-AuditLogUseItem cannot be scoped to families the rule that never repeats a fact
# is "write the sentence only while the note names no use": a seat holding BOTH a launch and a Copilot count renders the note's launch alone, and its Copilot count is not named on the card. PR 3 (review finding N2) scopes the phrase with -Families @('copilot') instead: the same seat renders the note's launch AND the sentence for its copilot-family counts, each fact once.
# Later tasks add their own Describes below.
#
# Re-pinned 2026-10-25 for the confirming commit (owner go-ahead: flow and copilot confirmed, the unresolved parts kept unread). Three things moved the expectations below:
#   * THE LIST: Get-AuditLogConfirmedFamilies answers flow and copilot, and powerapps stays off. Tests that build their own tenant through New-KsTenant thread the list they name and are not affected.
#   * THE GUEST RULE: no audit-log zero is ever read for a guest, in any family. The stamper writes the empty text (never a measured 0) and the Power Platform clause answers Unread for a guest
#     once no positive answered; a guest's POSITIVE is unchanged. Scenario 125 sees only guests, so its observed-zero and measured-zero Power Platform notes are unreachable: those states keep
#     their rows here, suffixed " -- guest rule 2026-10-25: unread", expect today's unread note byte for byte and carry a member control, so they flip back when the rule is lifted.
#   * THE STUDIO HOLD: the positive of a Copilot Studio agent interaction (PpAgentInteractions, entry key AgentInteractions) is HELD: never eligible, so it is no human use, no evidence phrase and
#     no Positive, and a seat holding only that count behaves exactly as the seat with no audit data. Its zero is read as any zero. The leg tables below carry Held = $true on its row; the held
#     row keeps its case with the held expectation and the generic path is covered by the non-held legs of the same table (agent authoring, Copilot interactions, launches, flow authoring).
# tests/AuditLogConfirmedFamilies.Tests.ps1 pins both rules at the helper level; the lines below pin what each scenario does with them.
#
# Every value that matters is pinned BY TYPE. `'' | Should -Be 0` passes and `Should -BeFalse` accepts $null (measured on Pester 5.7.1), so a measured zero is
# asserted with -BeOfType [int], a blank with a [string] of length 0 and a decision with -BeOfType [bool].
#
# Every fixture is synthetic (contoso.com); the profile key is testuser@contoso.com. Mutants: ~/.claude/tools/mutants/AuditLogKeepSignals.mutants.ps1.

BeforeAll {
    Set-StrictMode -Version Latest
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\AuditLogCollection.psm1" -Force -DisableNameChecking
    $script:ksRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:ksUpn = 'testuser@contoso.com'
    $script:ksLaunches = '3 Power Apps launches observed in the last 90 days'

    # One family as the drain returns it.
    function script:New-KsFamily {
        param([bool]$Complete = $true, [bool]$Observed = $true, [int]$DaysRead = 90, [bool]$Loaded = $true)
        return @{ Loaded = $Loaded; Complete = $Complete; PipelineObserved = $Observed; DaysRead = $DaysRead; RecordCount = [int]$Observed }
    }

    # A TenantContext carrying the audit-log keys the way the orchestrator threads them. -Confirmed $null leaves the key OUT; @() is an empty list (the shipped list was empty until 2026-10-25).
    function script:New-KsTenant {
        param($AuditProfile = @{}, $Confirmed = @(), [bool]$Coverage = $false, [bool]$Loaded = $true, $Families = $null, $Ingestion = $true, [int]$WindowDays = 90)
        if ($null -eq $Families) { $Families = @{ powerapps = (New-KsFamily); flow = (New-KsFamily); copilot = (New-KsFamily) } }
        $tenant = @{
            AuditLogLoaded            = $Loaded
            AuditLogComplete          = $true
            AuditLogWindowDays        = $WindowDays
            AuditLogDaysRead          = $WindowDays
            AuditLogProfile           = $AuditProfile
            AuditLogFamilies          = $Families
            AuditLogIngestionEnabled  = $Ingestion
            AuditLogCoverageConfirmed = $Coverage
        }
        if ($null -ne $Confirmed) { $tenant['AuditLogConfirmedFamilies'] = [string[]]@($Confirmed) }
        return $tenant
    }

    # A fresh context stamped ONCE through the real stamper, as the orchestrator's loop does.
    function script:New-KsContext {
        param($Tenant, [string]$Upn = $script:ksUpn)
        $context = [UserContext]::new()
        $context.HoldEvidenceState = 'Affirmative'; $context.HoldEvidenceKinds = [string[]]@('LitigationHold')   # a set hold flag means a measured litigation hold
        $context.UPN = $Upn
        Set-AuditLogContextFields -Ctx $context -Upn $Upn -Tenant $Tenant
        return $context
    }

    # A fresh context with the named counts set DIRECTLY (nothing stamped them), the way a test or a trait can put a count on a context.
    function script:New-KsBareContext {
        param([hashtable]$Counts = @{})
        $context = [UserContext]::new()
        $context.HoldEvidenceState = 'Affirmative'; $context.HoldEvidenceKinds = [string[]]@('LitigationHold')   # a set hold flag means a measured litigation hold
        $context.UPN = $script:ksUpn
        foreach ($name in $Counts.Keys) { $context.$name = $Counts[$name] }
        return $context
    }

    # What the three consumers say about one context and tenant.
    function script:Get-KsAnswers {
        param($Ctx, $Tenant, [string[]]$Families = @('powerapps', 'flow'))
        return [pscustomobject]@{
            HumanUse = (Test-AuditLogHumanUse -Ctx $Ctx -Tenant $Tenant)
            Item     = (Get-AuditLogUseItem -Ctx $Ctx -Tenant $Tenant)
            Clause   = (Get-PowerPlatformUseClause -Ctx $Ctx -Tenant $Tenant -Families $Families)
        }
    }

    # The family the consumers know nothing about: no human use, no item, a clause that is Unread and says nothing at all.
    function script:Assert-KsReadsNothing {
        param($Answers, [string]$What)
        $Answers.HumanUse | Should -BeOfType ([bool]) -Because $What
        $Answers.HumanUse | Should -BeFalse -Because "${What}: no human use"
        $Answers.Item | Should -BeOfType ([string]) -Because $What
        $Answers.Item.Length | Should -Be 0 -Because "${What}: no builder item"
        $Answers.Clause.State | Should -BeExactly 'Unread' -Because $What
        $Answers.Clause.Window.Length | Should -Be 0 -Because "${What}: an unread clause quotes no window"
        $Answers.Clause.Absence.Length | Should -Be 0 -Because "${What}: an unread clause states no absence"
        $Answers.Clause.Use.Length | Should -Be 0 -Because "${What}: an unread clause names no use"
    }

    function script:Assert-KsBlank {
        param($Value, [string]$What)
        $Value | Should -BeOfType ([string]) -Because "$What is unread and must be the empty text, not a number"
        ([string]$Value).Length | Should -Be 0 -Because "$What is unread"
    }

    function script:Assert-KsInt {
        param($Value, [int]$Expected, [string]$What)
        $Value | Should -BeOfType ([int]) -Because "$What must be the number $Expected, not text"
        $Value | Should -Be $Expected -Because $What
    }

    # ---- Task 4: 050 and 170 through their REAL Evaluate blocks -------------------------------------------------------------------------------------------------
    # The BeforeAll of each Task 4 Describe imports ScenarioEngine and calls Initialize-KsNa: a helper parked in another Describe's BeforeAll is invisible under a Describe
    # filter, and the mutation runner runs one Describe at a time.
    function script:Initialize-KsNa {
        $script:ksNaSku = Initialize-SkuData -ScriptRoot $script:ksRoot -WarningAction SilentlyContinue
        $all = @(Import-Scenarios -Path (Join-Path $script:ksRoot 'scenarios'))
        $pair = @($all | Where-Object { $_.Tag -in @('NO_ACTIVITY', 'STORAGE_WARNING') } | Sort-Object { $_.Priority })
        if ($pair.Count -ne 2) { throw "non-vacuity: expected scenarios 050 and 170, found $($pair.Count)" }
        $script:ksNaPair = $pair
        # Scenario 100 (the Copilot pipeline), alone and beside 050 in priority order (the pair the reclaim stand-down is about).
        $copilot = @($all | Where-Object { $_.Tag -eq 'COPILOT' })
        if ($copilot.Count -ne 1) { throw "non-vacuity: expected scenario 100, found $($copilot.Count)" }
        $script:ksNaCopilotOnly = $copilot
        $copilotPair = @($all | Where-Object { $_.Tag -in @('NO_ACTIVITY', 'COPILOT') } | Sort-Object { $_.Priority })
        if ($copilotPair.Count -ne 2) { throw "non-vacuity: expected scenarios 050 and 100, found $($copilotPair.Count)" }
        $script:ksNaCopilotPair = $copilotPair
    }

    # A licensed, enabled member with NO activity at all, the way 050 reads one: -Arm removal (a sign-in 200 days ago, no Cloud PC: the flat removal) or rightsize (a sign-in 15
    # days ago: the right-size arm, which keeps a licence); -SignInDays overrides the arm's sign-in age; -OdSync adds the OneDrive client's sync traffic and nothing else (050's
    # BACKGROUND_SYNC seat); -MeetingsOrganized adds organized Teams meetings (a human Teams signal that no counter sees).
    function script:New-KsNaSeat {
        param([ValidateSet('removal', 'rightsize')] [string]$Arm = 'removal', [int]$SignInDays = -1, [int]$MailboxMB = 1500, [switch]$OdSync, [string[]]$Skus = @('SPE_E3'), [int]$MeetingsOrganized = 0)
        $seat = [UserContext]::new()
        $seat.HoldEvidenceState = 'Affirmative'; $seat.HoldEvidenceKinds = [string[]]@('LitigationHold')   # a set hold flag means a measured litigation hold
        $seat.UPN = $script:ksUpn
        $seat.IsLicensed = $true
        $seat.IsAccountEnabled = $true
        [decimal]$monthly = 0
        $seat.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($held in $Skus) {
            foreach ($token in (@($held) + @(@($script:ksNaSku.SuiteIncludes[$held]) | Where-Object { $_ }))) { [void]$seat.EffectiveSkuSet.Add($token) }
            $monthly += [decimal](Get-SkuMonthlyPrice $held)
        }
        $seat.SkuList = [string[]]$Skus
        $seat.MonthlyCost = [math]::Round($monthly, 2)
        $seat.AnnualCost = [math]::Round($monthly * 12, 2)
        $seat.LicenseFriendly = ($Skus -join '+')
        $seat.SignInDataLoaded = $true
        $seat.LastSignIn = '2025-03-01'
        $seat.DaysSinceSignIn = $(if ($SignInDays -ge 0) { $SignInDays } elseif ($Arm -eq 'rightsize') { 15 } else { 200 })
        $seat.CaPolicies = ''
        $seat.RiskPolicies = ''
        $seat.MdoPolicyCoverage = ''
        $seat.ForwardingTarget = ''
        $seat.MailboxType = 'UserMailbox'
        $seat.MailboxLocation = 'Cloud'
        $seat.MailboxSizeMB = $MailboxMB
        $seat.HasExchangeEntitlement = $true
        $seat.ActiveUser = [pscustomobject]@{ 'User Principal Name' = $script:ksUpn }
        $seat.MissingDataSources = [string[]]@()
        # The account's own row in the usage report, with no activity on it (audit finding 31: a missing row is said on the card).
        $seat.CopilotUsage = [pscustomobject]@{ 'Report Refresh Date' = '2026-10-16'; 'Report Period' = '90'; 'Last Activity Date' = '' }
        if ($OdSync) { $seat.ODSynced = 5; $seat.ODTotal = 5; $seat.HasAnyActivity = $true }
        if ($MeetingsOrganized -gt 0) { $seat.TeamsMeetingsOrganized = $MeetingsOrganized }
        return $seat
    }

    # The tenant the pair reads, plus the audit-log keys the way the orchestrator threads them (New-KsTenant); -NoAudit leaves every audit key out (a tenant as it was before the
    # audit-log collector); -Partial reads every family 63 of the 90 days; -DeadPipeline lets no family return a record; -AppsUnmeasured withholds the Microsoft 365 Apps usage report;
    # -CopilotUnmeasured withholds the Copilot usage report (scenario 100's unmeasured form of the reclaim).
    function script:New-KsNaTenant {
        param($AuditProfile = @{}, [string[]]$Confirmed = @(), [bool]$Coverage = $false, [bool]$Loaded = $true, [switch]$Partial, [switch]$DeadPipeline, [switch]$NoAudit, [switch]$AppsUnmeasured, [switch]$CopilotUnmeasured, [int]$InactiveSignInDays = 30)
        $available = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
        if ($AppsUnmeasured) { $available = @($available | Where-Object { $_ -ne 'M365AppUsageData' }) }
        if ($CopilotUnmeasured) { $available = @($available | Where-Object { $_ -ne 'CopilotData' }) }
        $tenant = @{
            AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData                   = $script:ksNaSku
            # A complete, empty DLP read: without one a move that removes the Exchange DLP right is held (audit finding 37).
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            AvailableData             = $available
            ReportPeriod              = 'D90'
            InactiveSignInDays        = $InactiveSignInDays
            MdoCoverageChecked        = $true
            BusinessFamilyProvisioned = 0
            UserDisabledPlansMap      = @{ $script:ksUpn = @() }
            UserLicenseOffTokensMap   = @{}
            Lookups                   = @{ Activations = @{} }
            ExoConnected              = $true
            ExoDataPopulated          = $true
        }
        if ($NoAudit) { return $tenant }
        $days = $(if ($Partial) { 63 } else { 90 })
        $familyOf = { New-KsFamily -Complete (-not $Partial) -Observed (-not $DeadPipeline) -DaysRead $days }
        $audit = New-KsTenant -AuditProfile $AuditProfile -Confirmed $Confirmed -Coverage $Coverage -Loaded $Loaded -Families @{ powerapps = (& $familyOf); flow = (& $familyOf); copilot = (& $familyOf) }
        foreach ($key in $audit.Keys) { $tenant[$key] = $audit[$key] }
        $tenant['AuditLogComplete'] = (-not $Partial)
        $tenant['AuditLogDaysRead'] = $days
        return $tenant
    }

    # One real run of 050 and 170 (or, with -Scenarios, of the scenarios given: 100 alone, 100 beside 050) over a seat stamped by the REAL stamper. -ByHand puts values on the seat BEFORE
    # the stamping (the way a test or a trait can put a count on a context). The assertion on the scenario error total is here so that EVERY case checks it: an unresolved command
    # inside an Evaluate block is swallowed as a skipped scenario.
    function script:Get-KsNaRun {
        param($Seat, $Tenant, [hashtable]$ByHand = @{}, [hashtable[]]$Scenarios = $null)
        foreach ($name in $ByHand.Keys) { $Seat.$name = $ByHand[$name] }
        Set-AuditLogContextFields -Ctx $Seat -Upn $script:ksUpn -Tenant $Tenant
        Reset-ScenarioErrorTotal
        $scenarioList = $(if ($null -ne $Scenarios) { $Scenarios } else { $script:ksNaPair })
        $recs = @(Invoke-Scenarios -Scenarios $scenarioList -Context $Seat -TenantContext $Tenant)
        (Get-ScenarioErrorTotal) | Should -Be 0 -Because 'an unresolved command inside an Evaluate block is swallowed as a skipped scenario, so the card text alone would fail for the wrong reason'
        return [pscustomobject]@{ Recs = $recs; Seat = $Seat; Tenant = $Tenant; Tags = @($recs | ForEach-Object { $_.Tag } | Sort-Object) }
    }

    # The run's card of one tag, or $null (under Set-StrictMode an index into an empty array throws, so the empty case is answered first).
    function script:Select-KsNaRec {
        param($Run, [string]$Tag)
        $matched = @($Run.Recs | Where-Object { $_.Tag -eq $Tag })
        if ($matched.Count -eq 0) { return $null }
        return $matched[0]
    }

    # The run as master books it: the same cards, and on each the same figure, confidence, tier, category and text, byte for byte.
    function script:Assert-KsNaSameRun {
        param($Actual, $Expected, [string]$What)
        ($Actual.Tags -join ',') | Should -BeExactly ($Expected.Tags -join ',') -Because "$What : the same cards fire"
        foreach ($tag in $Expected.Tags) {
            $a = Select-KsNaRec $Actual $tag
            $e = Select-KsNaRec $Expected $tag
            $a.Savings | Should -Be $e.Savings -Because "$What : $tag figure"
            $a.Confidence | Should -BeExactly $e.Confidence -Because "$What : $tag confidence"
            $a.Tier | Should -Be $e.Tier -Because "$What : $tag tier"
            $a.Category | Should -BeExactly $e.Category -Because "$What : $tag category"
            $a.Text | Should -BeExactly $e.Text -Because "$What : $tag text"
        }
    }

    # ---- Task 5: 080 and 081 through their REAL Evaluate blocks (the F1 targets, spec 6.3 and owner decision D2) ---------------------------------------------------
    # 080 and 081 each run ALONE (Invoke-Scenarios over the one scenario), the seat stamped by the real stamper and the scenario error total asserted by Get-KsNaRun. The seat is the grid's f1Fit
    # shape: the web apps alone, no mail, no OneDrive, no SharePoint, a mailbox under 5 MB, and the Exchange and OneDrive report rows present (the F1 gate of both files wants all of it).
    function script:Initialize-KsF1 {
        Initialize-KsNa
        $everything = @(Import-Scenarios -Path (Join-Path $script:ksRoot 'scenarios'))
        $frontline = @($everything | Where-Object { $_._SourceFile -like '*080-FrontlinePipeline.ps1' })
        $downgrade = @($everything | Where-Object { $_._SourceFile -like '*081-BusinessToFrontline.ps1' })
        if ($frontline.Count -ne 1) { throw "non-vacuity: expected scenario 080, found $($frontline.Count)" }
        if ($downgrade.Count -ne 1) { throw "non-vacuity: expected scenario 081, found $($downgrade.Count)" }
        $script:ksF1Only080 = $frontline
        $script:ksF1Only081 = $downgrade
        # Task 6: 265 reads the same F1-fit counters on an F3 holder, so it runs on the same seat and tenant helpers.
        $f3Downgrade = @($everything | Where-Object { $_._SourceFile -like '*265-F3ToF1Downgrade.ps1' })
        if ($f3Downgrade.Count -ne 1) { throw "non-vacuity: expected scenario 265, found $($f3Downgrade.Count)" }
        $script:ksF1Only265 = $f3Downgrade
    }

    # -MailReads puts reads on the mailbox: the BF-063 fallback to F3, the idiom D2 reuses.
    function script:New-KsF1Seat {
        param([string[]]$Skus = @('SPE_E3'), [int]$MailReads = 0)
        # A Windows VDA license (no list price) keeps the Azure Virtual Desktop rights, so card 265's other guards stay the subject here (finding 17).
        if (@($Skus | Where-Object { $_ -in 'SPE_F1', 'Microsoft_365_F3_EEA_(no_Teams)' }).Count -gt 0) { $Skus = @($Skus) + 'E3_VDA_only' }
        $seat = New-KsNaSeat -Arm rightsize -Skus $Skus -MailboxMB 1
        $seat.UsesWeb = $true
        $seat.M365App = [pscustomobject]@{ 'User Principal Name' = $script:ksUpn }
        $seat.HasAnyActivity = $true
        $seat.EmailTotal = 0
        $seat.EmailRead = $MailReads
        $seat.ODTotal = 0
        $seat.SPTotal = 0
        # Card 265 reads a measured zero and the stored mail size before it moves a mailbox to F1 (owner, 2026-12-14).
        $seat.Email = [pscustomobject]@{ 'User Principal Name' = $script:ksUpn; 'Send Count' = '0'; 'Receive Count' = '0'; 'Read Count' = "$MailReads" }
        $seat.Mailbox = [pscustomobject]@{ 'User Principal Name' = $script:ksUpn; 'Storage Used (Byte)' = '1048576' }
        $seat.OneDrive = [pscustomobject]@{ 'User Principal Name' = $script:ksUpn }
        return $seat
    }

    # The tenant of New-KsNaTenant, plus -ExoUnverified (081's unverified-hold arm: Exchange Online was not read for this account).
    function script:New-KsF1Tenant {
        param($AuditProfile = @{}, [string[]]$Confirmed = @(), [bool]$Coverage = $false, [bool]$Loaded = $true, [switch]$Partial, [switch]$DeadPipeline, [switch]$NoAudit, [switch]$AppsUnmeasured, [switch]$ExoUnverified)
        $tenant = New-KsNaTenant -AuditProfile $AuditProfile -Confirmed $Confirmed -Coverage $Coverage -Loaded $Loaded -Partial:$Partial -DeadPipeline:$DeadPipeline -NoAudit:$NoAudit -AppsUnmeasured:$AppsUnmeasured
        if ($ExoUnverified) {
            $tenant['ExoConnected'] = $false
            $tenant.Remove('ExoDataPopulated')
        }
        return $tenant
    }

    # The card of one run of 080 or 081, which must be the ONE card the scenario writes for this seat.
    function script:Get-KsF1Card {
        param($Run, [string]$Tag)
        $Run.Recs.Count | Should -Be 1 -Because "the scenario writes exactly one $Tag card for this seat"
        $Run.Recs[0].Tag | Should -BeExactly $Tag
        return $Run.Recs[0]
    }

    # The tenant of one named audit state, the way the three-state Describes of Task 5 read them. Every state is a tenant the REAL stamper then stamps the seat from.
    #   none          no audit keys at all (a tenant as it was before the collector)         oneConfirmed  the coverage stated, only powerapps confirmed (the clause asks two families)
    #   unconfirmed   loaded, the coverage stated, no family confirmed (the real state until 2026-10-25) dead          every family confirmed, the coverage stated, no family returned a record
    #   unreadable    the launch count is text the stamper cannot read                         unloaded      every family confirmed, the coverage stated, the collection not loaded
    #   observed      every family confirmed, NO coverage statement (an observed zero)         partial       every family confirmed and read 63 of the 90 days, the coverage stated (an observed zero)
    #   twoConfirmed  powerapps and flow confirmed, copilot not, the coverage stated (a measured zero for the two families the card asks)   measured  every family confirmed, the coverage stated
    function script:New-KsF1StateTenant {
        param([string]$Case, [switch]$ExoUnverified, [switch]$AppsUnmeasured)
        $quiet = @{ $script:ksUpn = @{} }
        $allThree = @('powerapps', 'flow', 'copilot')
        $arm = @{ ExoUnverified = $ExoUnverified; AppsUnmeasured = $AppsUnmeasured }
        switch ($Case) {
            'none' { return (New-KsF1Tenant -NoAudit @arm) }
            'unconfirmed' { return (New-KsF1Tenant -AuditProfile $quiet -Confirmed @() -Coverage $true @arm) }
            'oneConfirmed' { return (New-KsF1Tenant -AuditProfile $quiet -Confirmed @('powerapps') -Coverage $true @arm) }
            'dead' { return (New-KsF1Tenant -AuditProfile $quiet -Confirmed $allThree -Coverage $true -DeadPipeline @arm) }
            'unreadable' { return (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 'abc' } } -Confirmed $allThree -Coverage $true @arm) }
            'unloaded' { return (New-KsF1Tenant -AuditProfile $quiet -Confirmed $allThree -Coverage $true -Loaded $false @arm) }
            'observed' { return (New-KsF1Tenant -AuditProfile $quiet -Confirmed $allThree -Coverage $false @arm) }
            'partial' { return (New-KsF1Tenant -AuditProfile $quiet -Confirmed $allThree -Coverage $true -Partial @arm) }
            'twoConfirmed' { return (New-KsF1Tenant -AuditProfile $quiet -Confirmed @('powerapps', 'flow') -Coverage $true @arm) }
            'measured' { return (New-KsF1Tenant -AuditProfile $quiet -Confirmed $allThree -Coverage $true @arm) }
        }
        throw "unknown audit state '$Case'"
    }

    # Task 6: the two sentences that close 265's card on a confirmed launch or flow authoring event (the audit log's use, what F1 lacks, and the figure in the comparison voice).
    function script:Get-KsF3PositiveClosing {
        param([string]$Use, [string]$Money)
        return "The audit log shows $Use, and F1 includes no Power Apps or Power Automate for Microsoft 365. The downgrade would otherwise save about $Money/yr -- shown for comparison only and not booked here while the account's Power Platform activity stands."
    }

    # ---- Task 7: 125, the guest review, through its REAL Evaluate block (spec 6.3: its four Power Platform notes, and the no-dependency card's activity test) --------------
    # 125 runs ALONE (Invoke-Scenarios over the one scenario; an arm that books beside an earlier card gets a stub prior card first), the seat stamped by the real stamper and the
    # scenario error total asserted by Get-KsNaRun. Each arm is the seat that reaches one card of 125's decision:
    #   swap        a Microsoft 365 E3 guest with a mailbox: the replacement (Exchange Online Plan 1) is priced and the card is the Tier-2 swap
    #   increment   the same beside Power BI Pro that an earlier card claimed: the WHOLE-account route books the increment over that claim
    #   residual    Office 365 E3 beside a Windows licence, the Office licence claimed: the RESIDUAL route (hand back the Windows licence) wins the increment
    #   covered     an Office 365 E3 guest in Conditional Access scope with no mailbox: the suite supplies no Entra ID P1, so the covered-outright Tier-1 removal
    #   nodep       a guest holding Power BI Pro alone, no mailbox, nothing in scope: the Tier-1 no-dependency removal at HIGH (no licence on the seat grants a mailbox, so the
    #               mailbox axis is verified and nothing demotes the card)
    #   nodepSuite  the same on Microsoft 365 E3: the suite owes a mailbox that was not found, the mailbox axis is unverified, so master's card is already Review
    # and three arms whose cards carry NO Power Platform note: outclaimed (a Savings-0 card), claimed (an earlier Tier-1 removal already claims the stack) and free (the free-SKU card).
    function script:Initialize-KsGuest {
        Initialize-KsNa
        $everything = @(Import-Scenarios -Path (Join-Path $script:ksRoot 'scenarios'))
        $review = @($everything | Where-Object { $_._SourceFile -like '*125-GuestReview.ps1' })
        if ($review.Count -ne 1) { throw "non-vacuity: expected scenario 125, found $($review.Count)" }
        $script:ksGuestOnly125 = $review
        $noMailbox = @{ MailboxType = ''; MailboxLocation = 'None'; HasExchangeEntitlement = $false; MailboxSizeMB = $null }
        $script:ksGuestArms = @{
            swap       = @{ Skus = @('SPE_E3'); Set = @{ MailboxSizeMB = 2000; ODStorageMB = 5000 }; Ending = 'may require the current license' }
            increment  = @{ Skus = @('SPE_E3', 'POWER_BI_PRO'); Set = @{ MailboxSizeMB = 2000; ODStorageMB = 5000 }; Ending = 'may require the current license'; Claim = @{ Sku = 'POWER_BI_PRO'; Savings = 100; Tier = 2 } }
            residual   = @{ Skus = @('ENTERPRISEPACK', 'WIN10_PRO_ENT_SUB'); Set = @{ MailboxSizeMB = 1500 }; Ending = 'may require the current license'; Claim = @{ Sku = 'ENTERPRISEPACK'; Savings = 330.96; Tier = 2 } }
            covered    = @{ Skus = @('ENTERPRISEPACK'); Set = ($noMailbox + @{ CaPolicies = 'Require MFA'; MatchedScopedCaPolicy = $true; ODStorageMB = 5000 }); Ending = 'may require the current license' }
            nodep      = @{ Skus = @('POWER_BI_PRO'); Set = $noMailbox; Ending = 'require a license' }
            nodepSuite = @{ Skus = @('SPE_E3'); Set = $noMailbox; Ending = 'require a license' }
            outclaimed = @{ Skus = @('STANDARDPACK'); Set = @{ MailboxSizeMB = 60000; ODStorageMB = 5000 }; Claim = @{ Sku = 'STANDARDPACK'; Savings = 33.84; Tier = 2 } }
            claimed    = @{ Skus = @('POWER_BI_PRO'); Set = $noMailbox; Claim = @{ Sku = 'POWER_BI_PRO'; Savings = 145.20; Tier = 1 } }
            free       = @{ Skus = @('FLOW_FREE'); Set = @{} }
        }
    }

    # A prior card as an earlier scenario would leave it: it claims one licence at a booked figure (the FlaggedSkus convention). Tier 2 is a swap or a downgrade, Tier 1 a whole-stack removal.
    function script:New-KsGuestClaim {
        param([string]$Sku, [decimal]$Savings = 100, [int]$Tier = 2)
        @{
            Tag = 'ZZ_CLAIM'; Category = 'Stub'; Tier = $Tier; Confidence = 'Medium'; Priority = 1; DependsOn = @()
            Evaluate = {
                param($ctx, $pr, $tenant)
                $r = [Recommendation]::new()
                $r.Tag = 'ZZ_CLAIM'; $r.Text = 'prior stub'; $r.Savings = $Savings; $r.Tier = $Tier; $r.Confidence = 'Medium'
                $r.Metadata.FlaggedSkus = [string[]]@($Sku)
                return $r
            }.GetNewClosure()
        }
    }

    function script:New-KsGuestSeat {
        param([string]$Arm)
        $spec = $script:ksGuestArms[$Arm]
        $seat = New-KsNaSeat -Arm rightsize -Skus $spec.Skus -MailboxMB 2000
        $seat.IsGuest = $true; $seat.UserType = 'Guest'; $seat.IsGuestWithLicense = $true
        $seat.Capabilities = Merge-UserCapabilities -SkuList $seat.SkuList
        foreach ($name in $spec.Set.Keys) { $seat.$name = $spec.Set[$name] }
        return $seat
    }

    # One real run of 125 for an arm (a fresh seat each time). -ByHand puts values on the seat BEFORE the stamping, as Get-KsNaRun does.
    function script:Get-KsGuestRun {
        param([string]$Arm, $Tenant, [hashtable]$ByHand = @{})
        $spec = $script:ksGuestArms[$Arm]
        $scenarios = @($script:ksGuestOnly125)
        if ($spec.ContainsKey('Claim')) { $scenarios = @(New-KsGuestClaim -Sku $spec.Claim.Sku -Savings $spec.Claim.Savings -Tier $spec.Claim.Tier) + $scenarios }
        return (Get-KsNaRun (New-KsGuestSeat $Arm) $Tenant -ByHand $ByHand -Scenarios $scenarios)
    }

    # The ONE GUEST_REVIEW card a run writes (the stub's card is not part of it).
    function script:Get-KsGuestCard {
        param($Run)
        $cards = @($Run.Recs | Where-Object { $_.Tag -eq 'GUEST_REVIEW' })
        $cards.Count | Should -Be 1 -Because 'the scenario writes exactly one GUEST_REVIEW card for this seat'
        return $cards[0]
    }

    # What the card claims on the licences it holds (the FlaggedSkus stamp), as one text; '' when it stamps nothing.
    function script:Get-KsStamp {
        param($Rec)
        if ($Rec.Metadata.ContainsKey('FlaggedSkus')) { return (@($Rec.Metadata['FlaggedSkus']) -join ',') }
        return ''
    }

    # Today's note of one arm (the unread wording, byte for byte) and the sentences the states add. The ending is the arm's own: "may require the current license" on the three
    # dependency cards, "require a license" on the no-dependency card.
    function script:Get-KsGuestUnreadNote {
        param([string]$Arm)
        return "Note: verify the guest does not actively use Power Platform services (Power Apps, Power Automate) -- these are not visible in usage reports and $($script:ksGuestArms[$Arm].Ending)."
    }
    function script:Get-KsGuestAbsence {
        param([string]$Window)
        return "The audit log shows no Power Apps launch or flow authoring by this guest $Window"
    }
    function script:Get-KsGuestMeasuredNote {
        param([string]$Arm, [string]$Window)
        return "Note: verify the guest does not run flows or model-driven apps -- this audit does not read them, and they $($script:ksGuestArms[$Arm].Ending). $(Get-KsGuestAbsence $Window)."
    }
    function script:Get-KsGuestPositiveNote {
        param([string]$Use)
        return "Note: the audit log shows $Use by this guest -- verify which license supports that use before changing the guest's assigned licenses."
    }
    # Task 9b: the no-dependency card's activity sentence (a seat with no report counters, so no parenthetical) and the sentence that names the confirmed evidence the note does not. -Item is the text
    # Get-AuditLogUseItem builds ("4 agent interactions observed in the last 90 days"). Both end with the space that separates them from the next piece of the card.
    function script:Get-KsGuestActivitySentence {
        param([string]$Licence)
        return "This guest holds $Licence and shows activity in the period -- review what that access is used for before treating the license as removable. "
    }
    function script:Get-KsGuestEvidenceSentence {
        param([string]$Item)
        return "The audit log shows $Item by this guest. "
    }
}

Describe 'Get-AuditLogConfirmedFamilies -- the collector''s confirmation list' {
    BeforeAll {
        $script:ksModulePath = (Resolve-Path "$PSScriptRoot\..\modules\AuditLogCollection.psm1").Path
        $ksTokens = $null
        $ksErrors = $null
        $script:ksModuleAst = [System.Management.Automation.Language.Parser]::ParseFile($script:ksModulePath, [ref]$ksTokens, [ref]$ksErrors)
        $script:ksModuleParseErrors = @($ksErrors)
        $script:ksModuleLines = [System.IO.File]::ReadAllLines($script:ksModulePath)
    }
    AfterAll {
        # The copy test sets the module's own list; whatever happened, the list is the shipped one again (the literal the last-but-one It pins).
        InModuleScope AuditLogCollection { $script:AuditLogConfirmedFamilies = [string[]]@('flow', 'copilot') }
    }

    It 'lists flow and copilot since 2026-10-25: the owner''s probe runs met their criteria; powerapps returned no record and stays off' {
        @(Get-AuditLogConfirmedFamilies) | Should -Be @('flow', 'copilot')
    }
    It 'is exported by the module and is a function of that module' {
        $command = Get-Command Get-AuditLogConfirmedFamilies
        $command.Module.Name | Should -Be 'AuditLogCollection'
        (Get-Module AuditLogCollection).ExportedFunctions.ContainsKey('Get-AuditLogConfirmedFamilies') | Should -BeTrue
    }
    It 'returns a COPY: a caller that changes what it received cannot change the module''s list' {
        try {
            InModuleScope AuditLogCollection { $script:AuditLogConfirmedFamilies = [string[]]@('powerapps', 'flow') }
            $received = @(Get-AuditLogConfirmedFamilies)
            $received | Should -Be @('powerapps', 'flow')
            $received[0] = 'changed'
            $received += 'extra'
            @(Get-AuditLogConfirmedFamilies) | Should -Be @('powerapps', 'flow') -Because 'the module''s own list is not touched by what a caller does to its result'
            (InModuleScope AuditLogCollection { , $script:AuditLogConfirmedFamilies }) | Should -Be @('powerapps', 'flow')
            # An unwrapped capture of two names is a fresh array, never the module's own array.
            $direct = Get-AuditLogConfirmedFamilies
            $moduleArray = InModuleScope AuditLogCollection { , $script:AuditLogConfirmedFamilies }
            [object]::ReferenceEquals($direct, $moduleArray) | Should -BeFalse
            $direct[1] = 'also changed'
            (InModuleScope AuditLogCollection { , $script:AuditLogConfirmedFamilies }) | Should -Be @('powerapps', 'flow')
        }
        finally {
            InModuleScope AuditLogCollection { $script:AuditLogConfirmedFamilies = [string[]]@('flow', 'copilot') }
        }
    }
    It 'is a literal in the module that nothing else assigns, so a family can join only by a commit that edits it' {
        $script:ksModuleParseErrors.Count | Should -Be 0 -Because 'the module must parse for its assignments to be read'
        $assignments = @($script:ksModuleAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$script:AuditLogConfirmedFamilies' }, $true))
        $assignments.Count | Should -Be 1 -Because 'one assignment, no += and no second write anywhere in the module'
        $assignments[0].Operator | Should -Be ([System.Management.Automation.Language.TokenKind]::Equals)
        $assignments[0].Right.Extent.Text | Should -BeExactly "[string[]]@('flow', 'copilot')" -Because 'the shipped list is this literal (2026-10-25); a confirming commit edits exactly this line'
    }
    It 'carries a comment that names the acceptance criteria of each family and the confirmation-by-commit rule' {
        $at = -1
        for ($index = 0; $index -lt $script:ksModuleLines.Count; $index++) { if ($script:ksModuleLines[$index] -match '^\$script:AuditLogConfirmedFamilies\s*=') { $at = $index; break } }
        $at | Should -BeGreaterThan 10 -Because 'non-vacuity: the literal must be found'
        $comment = ($script:ksModuleLines[($at - 12)..($at - 1)] -join "`n")
        $comment | Should -Match 'section 9'
        $comment | Should -Match 'probe run' -Because 'a family joins only by a commit that cites the probe run'
        $comment | Should -Match 'timestamp'
        $comment | Should -Match 'commit'
        $comment | Should -Match 'powerAppsApp' -Because 'the powerapps criterion'
        $comment | Should -Match 'LaunchPowerApp'
        $comment | Should -Match 'microsoftFlow' -Because 'the flow criterion'
        $comment | Should -Match 'CreateFlow'
        $comment | Should -Match 'CopilotInteraction' -Because 'the copilot criterion'
        $comment | Should -Match 'Bot\*'
        $comment | Should -Match 'AppIdentity'
    }
}

Describe 'Strict D1 through the real stamper -- an unconfirmed family changes nothing, a confirmed one counts (the five rows)' {
    It 'row 1: an unconfirmed launch is stamped on the context and changes nothing -- no human use, no builder item, a clause that is Unread with no absence' {
        $auditProfile = @{ $script:ksUpn = @{ AppLaunches = 3; AppsDistinct = 1; AppLastLaunchUtc = '2026-10-10T08:30:15Z' } }
        $tenant = New-KsTenant -AuditProfile $auditProfile -Confirmed @() -Coverage $true
        $context = New-KsContext $tenant
        Assert-KsInt $context.PpAppLaunches 3 'PpAppLaunches (preserved: the stamper ignores confirmation for a positive)'
        Assert-KsInt $context.PpAppsDistinct 1 'PpAppsDistinct'
        $context.PpAppLastLaunchUtc | Should -BeExactly '2026-10-10T08:30:15Z'
        Assert-KsReadsNothing (Get-KsAnswers $context $tenant) 'an unconfirmed launch'
    }
    It 'row 2: the same launch with powerapps confirmed -> human use, the item "3 Power Apps launches observed in the last 90 days", a Positive clause' {
        $auditProfile = @{ $script:ksUpn = @{ AppLaunches = 3; AppsDistinct = 1; AppLastLaunchUtc = '2026-10-10T08:30:15Z' } }
        $tenant = New-KsTenant -AuditProfile $auditProfile -Confirmed @('powerapps') -Coverage $true
        $context = New-KsContext $tenant
        $answers = Get-KsAnswers $context $tenant
        $answers.HumanUse | Should -BeOfType ([bool])
        $answers.HumanUse | Should -BeTrue
        $answers.Item | Should -BeExactly $script:ksLaunches
        $answers.Clause.State | Should -BeExactly 'Positive'
        $answers.Clause.Use | Should -BeExactly $script:ksLaunches
        $answers.Clause.Window | Should -BeExactly 'observed in the last 90 days'
        $answers.Clause.Absence.Length | Should -Be 0 -Because 'a Positive states no absence'
    }
    It 'row 3: a confirmed launch from a PARTIAL read with the coverage switch off is consumed, worded with the partial phrase' {
        $auditProfile = @{ $script:ksUpn = @{ AppLaunches = 3 } }
        $families = @{ powerapps = (New-KsFamily -Complete $false -DaysRead 63); flow = (New-KsFamily); copilot = (New-KsFamily) }
        $tenant = New-KsTenant -AuditProfile $auditProfile -Confirmed @('powerapps') -Coverage $false -Families $families
        $context = New-KsContext $tenant
        Assert-KsInt $context.PpAppLaunches 3 'PpAppLaunches'
        $answers = Get-KsAnswers $context $tenant
        $answers.HumanUse | Should -BeTrue
        $answers.Item | Should -BeExactly '3 Power Apps launches observed in the collected portions of the last 90 days'
        $answers.Clause.State | Should -BeExactly 'Positive'
        $answers.Clause.Window | Should -BeExactly 'observed in the collected portions of the last 90 days'
        $answers.Clause.Use | Should -BeExactly '3 Power Apps launches observed in the collected portions of the last 90 days'
    }
    It 'row 4: a confirmed launch beside an UNCONFIRMED flow positive is consumed, the flow count is omitted from the item and from Use, and no flow absence is stated' {
        $auditProfile = @{ $script:ksUpn = @{ AppLaunches = 3; FlowAuthoringEvents = 2 } }
        $tenant = New-KsTenant -AuditProfile $auditProfile -Confirmed @('powerapps') -Coverage $true
        $context = New-KsContext $tenant
        Assert-KsInt $context.PpFlowAuthoringEvents 2 'PpFlowAuthoringEvents (preserved on the context although flow is not confirmed)'
        $answers = Get-KsAnswers $context $tenant
        $answers.HumanUse | Should -BeTrue
        $answers.Item | Should -BeExactly $script:ksLaunches
        $answers.Item | Should -Not -Match 'flow'
        $answers.Clause.State | Should -BeExactly 'Positive'
        $answers.Clause.Use | Should -BeExactly $script:ksLaunches
        $answers.Clause.Use | Should -Not -Match 'flow'
        $answers.Clause.Absence.Length | Should -Be 0
        # Flow on its own is not confirmed: the log cannot speak for it, positive or not.
        $flowOnly = Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('flow')
        $flowOnly.State | Should -BeExactly 'Unread'
        $flowOnly.Absence.Length | Should -Be 0
        $flowOnly.Use.Length | Should -Be 0
        # CONTROL: confirm flow too and both legs are named, in the fixed order.
        $both = New-KsTenant -AuditProfile $auditProfile -Confirmed @('powerapps', 'flow') -Coverage $true
        (Get-AuditLogUseItem -Ctx $context -Tenant $both) | Should -BeExactly '3 Power Apps launches and 2 flow authoring events observed in the last 90 days'
    }
    It 'row 5: a confirmed family whose only metric is unreadable reads Unread, with no absence, however measurable it is otherwise' {
        $auditProfile = @{ $script:ksUpn = @{ FlowAuthoringEvents = 'abc' } }
        $tenant = New-KsTenant -AuditProfile $auditProfile -Confirmed @('flow') -Coverage $true
        $context = New-KsContext $tenant
        Assert-KsBlank $context.PpFlowAuthoringEvents 'PpFlowAuthoringEvents (an unreadable count is unread, not a zero)'
        $answers = Get-KsAnswers $context $tenant @('flow')
        Assert-KsReadsNothing $answers 'a confirmed flow family whose only count is unreadable'
        # CONTROL: the same tenant with a readable zero is a measured zero, so the Unread above comes from the unreadable count and nothing else.
        $readable = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ FlowAuthoringEvents = 0 } } -Confirmed @('flow') -Coverage $true
        $readableContext = New-KsContext $readable
        Assert-KsInt $readableContext.PpFlowAuthoringEvents 0 'PpFlowAuthoringEvents (control)'
        (Get-PowerPlatformUseClause -Ctx $readableContext -Tenant $readable -Families @('flow')).State | Should -BeExactly 'MeasuredZero'
    }
    It 'CONTROL: an empty list and an absent key read alike -- no family is confirmed, whatever the collection read (the shipped list was empty until 2026-10-25)' {
        $auditProfile = @{ $script:ksUpn = @{ AppLaunches = 3; FlowAuthoringEvents = 2; AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 5 } }
        foreach ($confirmed in @($null, @())) {
            $tenant = New-KsTenant -AuditProfile $auditProfile -Confirmed $confirmed -Coverage $true
            $context = New-KsContext $tenant
            Assert-KsInt $context.CopilotInteractions 5 'CopilotInteractions (preserved)'
            Assert-KsReadsNothing (Get-KsAnswers $context $tenant @('powerapps', 'flow', 'copilot')) 'every positive of a tenant with no confirmed family'
        }
    }
}

Describe 'N1 -- a count on a context is not proof of a loaded collection' {
    It 'a count set on a context counts for nothing in any consumer while the TENANT''s collection is not loaded (<Name>), though the family is confirmed' -ForEach @(
        @{ Name = 'AuditLogLoaded false'; Case = 'false' }
        @{ Name = 'AuditLogLoaded null'; Case = 'null' }
        @{ Name = 'AuditLogLoaded the text True'; Case = 'text' }
        @{ Name = 'AuditLogLoaded the number 1'; Case = 'number' }
        @{ Name = 'no AuditLogLoaded key'; Case = 'absent' }
    ) {
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true
        switch ($Case) {
            'false' { $tenant['AuditLogLoaded'] = $false }
            'null' { $tenant['AuditLogLoaded'] = $null }
            'text' { $tenant['AuditLogLoaded'] = 'True' }
            'number' { $tenant['AuditLogLoaded'] = 1 }
            'absent' { $tenant.Remove('AuditLogLoaded') }
        }
        $context = New-KsBareContext @{ PpAppLaunches = 3; PpFlowAuthoringEvents = 2; CopilotInteractions = 5 }
        Assert-KsInt $context.PpAppLaunches 3 'the prepopulated count'
        Assert-KsReadsNothing (Get-KsAnswers $context $tenant @('powerapps', 'flow', 'copilot')) "a prepopulated context under $Name"
    }
    It 'CONTROL: the same prepopulated context under a loaded collection counts, so the flag alone decides' {
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps') -Coverage $true
        $context = New-KsBareContext @{ PpAppLaunches = 3 }
        $answers = Get-KsAnswers $context $tenant
        $answers.HumanUse | Should -BeTrue
        $answers.Item | Should -BeExactly $script:ksLaunches
        $answers.Clause.State | Should -BeExactly 'Positive'
    }
    It 'the builder returns its web, Cloud PC and Power BI items on that context whatever the audit state, and names the prepopulated count only under a loaded collection' {
        $context = New-KsBareContext @{ PpAppLaunches = 3 }
        $context.UsesWeb = $true
        $context.WebApps = [string[]]@('Word')
        $context.CpcUsageHours = 5
        $context.PbiRole = 'Viewer'
        $context.PbiEventCount = 2
        foreach ($loaded in @($false, $true)) {
            $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps') -Coverage $true -Loaded $loaded
            $items = @(Get-HumanAppUseEvidence -Ctx $context -Tenant $tenant)
            $items | Should -Contain 'Office on the web (Word)' -Because "loaded = $loaded"
            $items | Should -Contain '5 connected hours on a Cloud PC' -Because "loaded = $loaded"
            @($items | Where-Object { $_ -like '*Power BI report views*' }).Count | Should -Be 1 -Because "loaded = $loaded"
            if ($loaded) {
                $items.Count | Should -Be 4 -Because 'a loaded collection adds the audit item, last'
                $items[3] | Should -BeExactly $script:ksLaunches
            }
            else {
                $items.Count | Should -Be 3 -Because 'an unloaded collection adds nothing'
            }
        }
        # With the collection NOT loaded the audit log adds nothing to those three: exactly three items, none about Power Apps.
        $unloaded = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps') -Coverage $true -Loaded $false
        $unloadedItems = @(Get-HumanAppUseEvidence -Ctx $context -Tenant $unloaded)
        $unloadedItems.Count | Should -Be 3
        @($unloadedItems | Where-Object { $_ -like '*Power Apps*' }).Count | Should -Be 0
    }
    # Task 8a, item 2 (the early adversarial pass): the eligibility rule asked only for a real AuditLogLoaded $true. A collection whose AuditLogProfile is not a dictionary is a
    # collection nobody can read (the stamper stamps nothing for it and the clause reads it as Unread), so a positive PREPOPULATED on a context under it must count for nothing in
    # every consumer too. Production cannot reach it (the loop builds a fresh context and stamps it once); the rule exists so that a test, a trait or a future caller cannot either.
    It 'fails closed on a collection whose profile is not a dictionary: a positive PREPOPULATED on a context counts for nothing in any consumer (<Name>), though AuditLogLoaded reads true and every family is confirmed' -ForEach @(
        @{ Name = 'AuditLogProfile a text'; Case = 'text' }
        @{ Name = 'AuditLogProfile an array'; Case = 'array' }
        @{ Name = 'AuditLogProfile a list'; Case = 'list' }
        @{ Name = 'AuditLogProfile a number'; Case = 'number' }
        @{ Name = 'AuditLogProfile null'; Case = 'null' }
        @{ Name = 'no AuditLogProfile key'; Case = 'absent' }
    ) {
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true
        switch ($Case) {
            'text' { $tenant['AuditLogProfile'] = $script:ksUpn }
            'array' { $tenant['AuditLogProfile'] = @(@{ $script:ksUpn = @{ AppLaunches = 3 } }) }
            'list' {
                $entries = [System.Collections.Generic.List[object]]::new()
                $entries.Add(@{ $script:ksUpn = @{ AppLaunches = 3 } })
                $tenant['AuditLogProfile'] = $entries
            }
            'number' { $tenant['AuditLogProfile'] = 3 }
            'null' { $tenant['AuditLogProfile'] = $null }
            'absent' { $tenant.Remove('AuditLogProfile') }
        }
        # non-vacuity: the collection reads loaded, and the only thing wrong with this tenant is the profile
        $tenant['AuditLogLoaded'] | Should -BeOfType ([bool])
        $tenant['AuditLogLoaded'] | Should -BeTrue
        $context = New-KsBareContext @{ PpAppLaunches = 3; PpFlowAuthoringEvents = 2; CopilotInteractions = 5 }
        Assert-KsInt $context.PpAppLaunches 3 'the prepopulated count'
        Assert-KsReadsNothing (Get-KsAnswers $context $tenant @('powerapps', 'flow', 'copilot')) "a prepopulated context under $Name"
        @(Get-HumanAppUseEvidence -Ctx $context -Tenant $tenant).Count | Should -Be 0 -Because "the builder names no audit item under $Name"
    }
    It 'CONTROL: the same prepopulated context under a profile that IS a dictionary counts, whatever kind of dictionary it is (<Kind>), so the type of the profile alone decides' -ForEach @(
        @{ Kind = 'a hashtable'; Make = 'hashtable' }
        @{ Kind = 'an empty hashtable, a quiet tenant'; Make = 'empty' }
        @{ Kind = 'an ordered dictionary'; Make = 'ordered' }
        @{ Kind = 'a case-insensitive Dictionary[string, hashtable], the kind the drain returns'; Make = 'typed' }
    ) {
        $tenant = New-KsTenant -Confirmed @('powerapps') -Coverage $true
        $tenant['AuditLogProfile'] = switch ($Make) {
            'hashtable' { @{ $script:ksUpn = @{ AppLaunches = 3 } } }
            'empty' { @{} }
            'ordered' { [ordered]@{ $script:ksUpn = @{ AppLaunches = 3 } } }
            'typed' {
                $typed = [System.Collections.Generic.Dictionary[string, hashtable]]::new([System.StringComparer]::OrdinalIgnoreCase)
                $typed[$script:ksUpn] = @{ AppLaunches = 3 }
                $typed
            }
        }
        ($tenant['AuditLogProfile'] -is [System.Collections.IDictionary]) | Should -BeTrue -Because 'non-vacuity: the profile is a dictionary of the kind named'
        $answers = Get-KsAnswers (New-KsBareContext @{ PpAppLaunches = 3 }) $tenant
        $answers.HumanUse | Should -BeOfType ([bool])
        $answers.HumanUse | Should -BeTrue -Because $Kind
        $answers.Item | Should -BeExactly $script:ksLaunches
        $answers.Clause.State | Should -BeExactly 'Positive'
    }
}

Describe 'Test-AuditLogHumanUse -- the six counts' {
    It 'reads <Metric> alone as a person at work once <Family> is confirmed unless the metric is held (<Held>), and as nothing while it is not' -ForEach @(
        @{ Metric = 'PpAppLaunches'; Family = 'powerapps'; Held = $false }
        @{ Metric = 'PpFlowAuthoringEvents'; Family = 'flow'; Held = $false }
        # THE STUDIO HOLD (owner decision 2026-10-25, ledger OQ2): the positive of a Copilot Studio agent interaction is never read, though copilot is confirmed.
        @{ Metric = 'PpAgentInteractions'; Family = 'copilot'; Held = $true }
        @{ Metric = 'PpAgentAuthoringEvents'; Family = 'copilot'; Held = $false }
        @{ Metric = 'CopilotInteractions'; Family = 'copilot'; Held = $false }
        @{ Metric = 'MicrosoftAgentInteractions'; Family = 'copilot'; Held = $false }
    ) {
        $context = New-KsBareContext @{ $Metric = 1 }
        Assert-KsInt $context.$Metric 1 "$Metric (on the context: a held metric's positive is kept there and never read)"
        $confirmed = Test-AuditLogHumanUse -Ctx $context -Tenant (New-KsTenant -Confirmed @($Family))
        $confirmed | Should -BeOfType ([bool])
        if ($Held) { $confirmed | Should -BeFalse -Because "$Metric is HELD (owner decision 2026-10-25): its positive in a confirmed $Family family is read as nothing, like the seat with no audit data" }
        else { $confirmed | Should -BeTrue -Because "$Metric of 1 in a confirmed $Family family" }
        $others = @('powerapps', 'flow', 'copilot') | Where-Object { $_ -ne $Family }
        $unconfirmed = Test-AuditLogHumanUse -Ctx $context -Tenant (New-KsTenant -Confirmed $others)
        $unconfirmed | Should -BeOfType ([bool])
        $unconfirmed | Should -BeFalse -Because "$Family is not on the list, however many other families are"
        (Test-AuditLogHumanUse -Ctx $context -Tenant (New-KsTenant -Confirmed @())) | Should -BeFalse -Because 'an empty list (the shipped list until 2026-10-25)'
        (Test-AuditLogHumanUse -Ctx $context -Tenant (New-KsTenant -Confirmed $null)) | Should -BeFalse -Because 'no list at all'
    }
    It 'reads a count of 1, 3 and the numeric texts "3" and " 3 " as positive, and never a 0, a blank, an unreadable or a negative value, for any of the six (a HELD metric''s positives are read as nothing, 2026-10-25)' {
        $metrics = @(
            @{ Metric = 'PpAppLaunches'; Family = 'powerapps'; Held = $false }, @{ Metric = 'PpFlowAuthoringEvents'; Family = 'flow'; Held = $false }, @{ Metric = 'PpAgentInteractions'; Family = 'copilot'; Held = $true },
            @{ Metric = 'PpAgentAuthoringEvents'; Family = 'copilot'; Held = $false }, @{ Metric = 'CopilotInteractions'; Family = 'copilot'; Held = $false }, @{ Metric = 'MicrosoftAgentInteractions'; Family = 'copilot'; Held = $false })
        $tenant = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot')
        $positives = @(1, 3, '3', ' 3 ', [long]7)
        $neverPositive = @(0, '', '   ', 'abc', -1, '-1', 3.5, '3.5', '1,234', $null, $true, $false, @(), @(3), @{ n = 3 }, [long]3000000000, '3 apples')
        $checked = 0
        foreach ($entry in $metrics) {
            foreach ($value in $positives) {
                $answer = Test-AuditLogHumanUse -Ctx (New-KsBareContext @{ $entry.Metric = $value }) -Tenant $tenant
                $answer | Should -BeOfType ([bool])
                if ($entry.Held) { $answer | Should -BeFalse -Because "$($entry.Metric) = '$value' is a positive count of a HELD metric (owner decision 2026-10-25): never read, like the seat with no audit data" }
                else { $answer | Should -BeTrue -Because "$($entry.Metric) = '$value' is a positive count" }
                $checked++
            }
            foreach ($value in $neverPositive) {
                $answer = Test-AuditLogHumanUse -Ctx (New-KsBareContext @{ $entry.Metric = $value }) -Tenant $tenant
                $answer | Should -BeOfType ([bool])
                $answer | Should -BeFalse -Because "$($entry.Metric) = '$value' is no positive count"
                $checked++
            }
        }
        $checked | Should -Be 132 -Because 'non-vacuity: 6 metrics x (5 positive + 17 never-positive) values were decided'
    }
    It 'needs one positive count only: a zero or a blank beside it changes nothing' {
        $tenant = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot')
        (Test-AuditLogHumanUse -Ctx (New-KsBareContext @{ PpAppLaunches = 0; PpFlowAuthoringEvents = ''; PpAgentAuthoringEvents = 1 }) -Tenant $tenant) | Should -BeTrue
        (Test-AuditLogHumanUse -Ctx (New-KsBareContext @{ PpAppLaunches = 0; PpFlowAuthoringEvents = ''; PpAgentAuthoringEvents = 0; CopilotInteractions = 'abc' }) -Tenant $tenant) | Should -BeFalse
    }
    It 'reads each family on its own: the positive of a confirmed family counts beside the positive of an unconfirmed one' {
        $context = New-KsBareContext @{ PpAppLaunches = 3; PpAgentAuthoringEvents = 1 }
        (Test-AuditLogHumanUse -Ctx $context -Tenant (New-KsTenant -Confirmed @('copilot'))) | Should -BeTrue -Because 'the agent authoring event is confirmed'
        (Test-AuditLogHumanUse -Ctx $context -Tenant (New-KsTenant -Confirmed @('powerapps'))) | Should -BeTrue -Because 'the launch is confirmed'
        (Test-AuditLogHumanUse -Ctx $context -Tenant (New-KsTenant -Confirmed @('flow'))) | Should -BeFalse -Because 'neither family is confirmed'
    }
    It 'counts a positive from a partial read and without the coverage switch, once its family is confirmed' {
        $partial = @{ powerapps = (New-KsFamily -Complete $false -DaysRead 63); flow = (New-KsFamily -Complete $false -DaysRead 63); copilot = (New-KsFamily -Complete $false -DaysRead 63) }
        $tenant = New-KsTenant -Confirmed @('powerapps') -Coverage $false -Families $partial -Ingestion $null
        (Test-AuditLogHumanUse -Ctx (New-KsBareContext @{ PpAppLaunches = 1 }) -Tenant $tenant) | Should -BeTrue
    }
    It 'answers false and never throws for a null context or tenant, a context without the properties and a tenant without keys: <Name>' -ForEach @(
        @{ Name = 'a null context'; Case = 'nullContext' }
        @{ Name = 'a null tenant'; Case = 'nullTenant' }
        @{ Name = 'an empty tenant'; Case = 'emptyTenant' }
        @{ Name = 'a tenant that is text'; Case = 'textTenant' }
        @{ Name = 'a tenant that is an ordered dictionary'; Case = 'orderedTenant' }
        @{ Name = 'a context object without the audit properties'; Case = 'bareObject' }
        @{ Name = 'a context that is a table'; Case = 'tableContext' }
    ) {
        $good = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot')
        $context = New-KsBareContext @{ PpAppLaunches = 3 }
        switch ($Case) {
            'nullContext' { $context = $null; $tenant = $good }
            'nullTenant' { $tenant = $null }
            'emptyTenant' { $tenant = @{} }
            'textTenant' { $tenant = 'AuditLogLoaded' }
            'orderedTenant' { $tenant = [ordered]@{ AuditLogLoaded = $true; AuditLogConfirmedFamilies = [string[]]@('powerapps') } }
            'bareObject' { $context = [pscustomobject]@{ Marker = 1 }; $tenant = $good }
            'tableContext' { $context = @{ PpAppLaunches = 3 }; $tenant = $good }
        }
        $answer = $null
        { $script:ksAnswer = Test-AuditLogHumanUse -Ctx $context -Tenant $tenant } | Should -Not -Throw
        $answer = $script:ksAnswer
        $answer | Should -BeOfType ([bool])
        $answer | Should -BeFalse
    }
}

Describe 'Get-AuditLogUseItem -- the one audit-log evidence phrase' {
    It 'words <Metric> at one and at many: "<One>" / "<Many>" (a HELD metric, <Held>, is worded as nothing, 2026-10-25)' -ForEach @(
        @{ Metric = 'PpAppLaunches'; Family = 'powerapps'; One = '1 Power Apps launch'; Many = '3 Power Apps launches'; Held = $false }
        @{ Metric = 'PpFlowAuthoringEvents'; Family = 'flow'; One = '1 flow authoring event'; Many = '3 flow authoring events'; Held = $false }
        # THE STUDIO HOLD (owner decision 2026-10-25, ledger OQ2): the phrase table still knows the words, but a held metric's positive is never eligible, so no phrase is built.
        @{ Metric = 'PpAgentInteractions'; Family = 'copilot'; One = '1 agent interaction'; Many = '3 agent interactions'; Held = $true }
        @{ Metric = 'PpAgentAuthoringEvents'; Family = 'copilot'; One = '1 agent authoring event'; Many = '3 agent authoring events'; Held = $false }
        @{ Metric = 'CopilotInteractions'; Family = 'copilot'; One = '1 Copilot interaction'; Many = '3 Copilot interactions'; Held = $false }
    ) {
        $tenant = New-KsTenant -Confirmed @($Family)
        $atOne = Get-AuditLogUseItem -Ctx (New-KsBareContext @{ $Metric = 1 }) -Tenant $tenant
        $atMany = Get-AuditLogUseItem -Ctx (New-KsBareContext @{ $Metric = 3 }) -Tenant $tenant
        if ($Held) {
            $atOne | Should -BeOfType ([string]) -Because "$Metric is HELD: the empty text, not a missing answer"
            $atOne.Length | Should -Be 0 -Because "$Metric of 1 is a held positive: no phrase, though $Family is confirmed"
            $atMany | Should -BeOfType ([string])
            $atMany.Length | Should -Be 0 -Because "$Metric of 3 is a held positive: no phrase, though $Family is confirmed"
        }
        else {
            $atOne | Should -BeExactly "$One observed in the last 90 days"
            $atMany | Should -BeExactly "$Many observed in the last 90 days"
        }
    }
    It 'joins the legs "A, B and C" in the fixed order -- launches, flow authoring, agent authoring, Copilot interactions -- and words no HELD agent interaction (2026-10-25)' {
        $tenant = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot')
        $all = New-KsBareContext @{ PpAppLaunches = 3; PpFlowAuthoringEvents = 2; PpAgentInteractions = 4; PpAgentAuthoringEvents = 1; CopilotInteractions = 5 }
        Assert-KsInt $all.PpAgentInteractions 4 'PpAgentInteractions (the held count is on the context beside the others: kept, never worded)'
        (Get-AuditLogUseItem -Ctx $all -Tenant $tenant) | Should -BeExactly '3 Power Apps launches, 2 flow authoring events, 1 agent authoring event and 5 Copilot interactions observed in the last 90 days' -Because 'the held leg (agent interactions, third in the metric table) is left out of the words; the legs around it keep the fixed order'
        $two = New-KsBareContext @{ CopilotInteractions = 5; PpAppLaunches = 3 }
        (Get-AuditLogUseItem -Ctx $two -Tenant $tenant) | Should -BeExactly '3 Power Apps launches and 5 Copilot interactions observed in the last 90 days'
        $three = New-KsBareContext @{ PpAgentAuthoringEvents = 1; PpFlowAuthoringEvents = 2; PpAppLaunches = 3 }
        (Get-AuditLogUseItem -Ctx $three -Tenant $tenant) | Should -BeExactly '3 Power Apps launches, 2 flow authoring events and 1 agent authoring event observed in the last 90 days'
    }
    It 'names a confirmed leg only: an unconfirmed leg, a zero, a blank and an unreadable count are left out of the words as well as out of the decision' {
        $context = New-KsBareContext @{ PpAppLaunches = 3; PpFlowAuthoringEvents = 2; PpAgentInteractions = 0; PpAgentAuthoringEvents = ''; CopilotInteractions = 'abc' }
        (Get-AuditLogUseItem -Ctx $context -Tenant (New-KsTenant -Confirmed @('powerapps', 'copilot'))) | Should -BeExactly $script:ksLaunches
        (Get-AuditLogUseItem -Ctx $context -Tenant (New-KsTenant -Confirmed @('flow'))) | Should -BeExactly '2 flow authoring events observed in the last 90 days'
    }
    It 'is the empty text -- a real [string] -- when nothing is eligible: <Name>' -ForEach @(
        @{ Name = 'no positive count'; Case = 'quiet' }
        @{ Name = 'an unconfirmed family'; Case = 'unconfirmed' }
        @{ Name = 'a collection that is not loaded'; Case = 'unloaded' }
        @{ Name = 'a null context'; Case = 'nullContext' }
        @{ Name = 'a null tenant'; Case = 'nullTenant' }
    ) {
        $tenant = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot')
        $context = New-KsBareContext @{ PpAppLaunches = 3 }
        switch ($Case) {
            'quiet' { $context = New-KsBareContext @{ PpAppLaunches = 0 } }
            'unconfirmed' { $tenant = New-KsTenant -Confirmed @('flow') }
            'unloaded' { $tenant = New-KsTenant -Confirmed @('powerapps') -Loaded $false }
            'nullContext' { $context = $null }
            'nullTenant' { $tenant = $null }
        }
        $item = Get-AuditLogUseItem -Ctx $context -Tenant $tenant
        $item | Should -BeOfType ([string])
        $item.Length | Should -Be 0
    }
    It 'words the window as the families behind the counted legs were read: <Name>' -ForEach @(
        @{ Name = 'every family read completely'; Powerapps = @(1, 1, 90); Flow = @(1, 1, 90); Expect = '3 Power Apps launches and 2 flow authoring events observed in the last 90 days' }
        @{ Name = 'one family read incompletely'; Powerapps = @(1, 1, 90); Flow = @(0, 1, 63); Expect = '3 Power Apps launches and 2 flow authoring events observed in the collected portions of the last 90 days' }
        @{ Name = 'two families read incompletely, over the same number of days'; Powerapps = @(0, 1, 63); Flow = @(0, 1, 63); Expect = '3 Power Apps launches and 2 flow authoring events observed in the collected portions of the last 90 days' }
        @{ Name = 'two families read incompletely, one of them no whole day (the phrases differ)'; Powerapps = @(0, 1, 63); Flow = @(0, 1, 0); Expect = '3 Power Apps launches and 2 flow authoring events observed in the collected audit log window' }
        @{ Name = 'two families called complete over different days (the mixed-window fallback)'; Powerapps = @(1, 1, 90); Flow = @(1, 1, 63); Expect = '3 Power Apps launches and 2 flow authoring events observed in the collected portions of the last 90 days' }
    ) {
        $families = @{
            powerapps = (New-KsFamily -Complete ([bool]$Powerapps[0]) -Observed ([bool]$Powerapps[1]) -DaysRead $Powerapps[2])
            flow      = (New-KsFamily -Complete ([bool]$Flow[0]) -Observed ([bool]$Flow[1]) -DaysRead $Flow[2])
            copilot   = (New-KsFamily)
        }
        $tenant = New-KsTenant -Confirmed @('powerapps', 'flow') -Families $families
        (Get-AuditLogUseItem -Ctx (New-KsBareContext @{ PpAppLaunches = 3; PpFlowAuthoringEvents = 2 }) -Tenant $tenant) | Should -BeExactly $Expect
    }
    It 'asks only the families it names: an incomplete family whose count is not named does not turn the phrase partial' {
        $families = @{ powerapps = (New-KsFamily); flow = (New-KsFamily -Complete $false -DaysRead 63); copilot = (New-KsFamily) }
        $tenant = New-KsTenant -Confirmed @('powerapps') -Families $families
        (Get-AuditLogUseItem -Ctx (New-KsBareContext @{ PpAppLaunches = 3; PpFlowAuthoringEvents = 2 }) -Tenant $tenant) | Should -BeExactly $script:ksLaunches
    }
    It 'says "the collected audit log window" when the window cannot be read, even for a family read completely' {
        $tenant = New-KsTenant -Confirmed @('powerapps') -WindowDays 0
        (Get-AuditLogUseItem -Ctx (New-KsBareContext @{ PpAppLaunches = 3 }) -Tenant $tenant) | Should -BeExactly '3 Power Apps launches observed in the collected audit log window'
    }
}

Describe 'Get-PowerPlatformUseClause -- the four states' {
    It 'returns a table with exactly State, Window, Absence and Use, all of them text, on every path' {
        $tenant = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true
        $contexts = @(
            (New-KsContext $tenant),
            (New-KsBareContext @{ PpAppLaunches = 3 }))
        $clauses = @(
            (Get-PowerPlatformUseClause -Ctx $contexts[0] -Tenant $tenant -Families @('powerapps', 'flow')),
            (Get-PowerPlatformUseClause -Ctx $contexts[1] -Tenant $tenant -Families @('powerapps', 'flow')),
            (Get-PowerPlatformUseClause -Ctx $contexts[0] -Tenant $tenant -Families @('powerapps')),
            (Get-PowerPlatformUseClause -Ctx $null -Tenant $tenant -Families @('powerapps')),
            (Get-PowerPlatformUseClause -Ctx $contexts[0] -Tenant $null -Families @('powerapps')),
            (Get-PowerPlatformUseClause -Ctx $contexts[0] -Tenant $tenant -Families @()))
        $states = @($clauses | ForEach-Object { $_.State })
        $states | Should -Be @('MeasuredZero', 'Positive', 'MeasuredZero', 'Unread', 'Unread', 'Unread')
        foreach ($clause in $clauses) {
            $clause | Should -BeOfType ([hashtable])
            @($clause.Keys | Sort-Object) | Should -Be @('Absence', 'State', 'Use', 'Window')
            foreach ($key in 'State', 'Window', 'Absence', 'Use') { $clause[$key] | Should -BeOfType ([string]) -Because $key }
        }
    }

    Context 'Positive' {
        It 'names the legs it counts, per family set: <Name>' -ForEach @(
            @{ Name = 'a launch'; Families = @('powerapps'); Counts = @{ PpAppLaunches = 1 }; Use = '1 Power Apps launch observed in the last 90 days' }
            @{ Name = 'flow authoring'; Families = @('flow'); Counts = @{ PpFlowAuthoringEvents = 2 }; Use = '2 flow authoring events observed in the last 90 days' }
            # THE STUDIO HOLD (owner decision 2026-10-25): the agent interaction beside the authoring event is held, so only the authoring event is named; the authoring event alone is the generic path.
            @{ Name = 'a HELD agent interaction beside agent authoring (only the authoring event is named)'; Families = @('copilot'); Counts = @{ PpAgentInteractions = 4; PpAgentAuthoringEvents = 1 }; Use = '1 agent authoring event observed in the last 90 days' }
            @{ Name = 'agent authoring alone'; Families = @('copilot'); Counts = @{ PpAgentAuthoringEvents = 1 }; Use = '1 agent authoring event observed in the last 90 days' }
            @{ Name = 'all three families'; Families = @('powerapps', 'flow', 'copilot'); Counts = @{ PpAgentAuthoringEvents = 1; PpAppLaunches = 3; PpFlowAuthoringEvents = 2 }; Use = '3 Power Apps launches, 2 flow authoring events and 1 agent authoring event observed in the last 90 days' }
        ) {
            $tenant = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true
            $clause = Get-PowerPlatformUseClause -Ctx (New-KsBareContext $Counts) -Tenant $tenant -Families $Families
            $clause.State | Should -BeExactly 'Positive'
            $clause.Use | Should -BeExactly $Use
            $clause.Window | Should -BeExactly 'observed in the last 90 days'
            $clause.Absence.Length | Should -Be 0
        }
        It 'does not request CopilotInteractions: a Copilot interaction alone is no Power Platform use' {
            $tenant = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true
            $context = New-KsBareContext @{ CopilotInteractions = 5; PpAgentInteractions = 0; PpAgentAuthoringEvents = 0 }
            $clause = Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('copilot')
            $clause.State | Should -BeExactly 'MeasuredZero' -Because 'the two agent metrics are measured zeros, and the clause does not speak about Copilot interactions'
            $clause.Absence | Should -BeExactly 'the audit log shows no agent event by this account in the last 90 days'
            # ... while the builder's item and the human-use decision do read it.
            (Test-AuditLogHumanUse -Ctx $context -Tenant $tenant) | Should -BeTrue
        }
        It 'puts a positive first: a positive in one family beats an unread other (an unconfirmed family, a dead pipeline, an unreadable count)' {
            $profileWithBadFlow = @{ $script:ksUpn = @{ AppLaunches = 3; FlowAuthoringEvents = 'abc' } }
            $deadFlow = @{ powerapps = (New-KsFamily); flow = (New-KsFamily -Observed $false -DaysRead 0); copilot = (New-KsFamily) }
            $cases = @(
                @{ Tenant = (New-KsTenant -AuditProfile $profileWithBadFlow -Confirmed @('powerapps') -Coverage $true); What = 'flow unconfirmed' }
                @{ Tenant = (New-KsTenant -AuditProfile $profileWithBadFlow -Confirmed @('powerapps', 'flow') -Coverage $true -Families $deadFlow); What = 'flow never observed' }
                @{ Tenant = (New-KsTenant -AuditProfile $profileWithBadFlow -Confirmed @('powerapps', 'flow') -Coverage $true); What = 'flow count unreadable' })
            foreach ($case in $cases) {
                $context = New-KsContext $case.Tenant
                $clause = Get-PowerPlatformUseClause -Ctx $context -Tenant $case.Tenant -Families @('powerapps', 'flow')
                $clause.State | Should -BeExactly 'Positive' -Because $case.What
                $clause.Use | Should -BeExactly $script:ksLaunches -Because $case.What
                $clause.Absence.Length | Should -Be 0 -Because "$($case.What): no absence is manufactured for the family the log cannot speak for"
            }
        }
    }

    Context 'Unread' {
        It 'reads Unread, with Window, Absence and Use empty, when <Name> -- and the control with the one thing put right is MeasuredZero' -ForEach @(
            @{ Name = 'the family''s pipeline was never observed'; Case = 'dead' }
            @{ Name = 'the family is not confirmed'; Case = 'unconfirmed' }
            @{ Name = 'the family was not loaded'; Case = 'notLoaded' }
            @{ Name = 'the collection is not loaded'; Case = 'unloaded' }
            @{ Name = 'the profile is not a table'; Case = 'textProfile' }
            @{ Name = 'one of two requested families is unconfirmed'; Case = 'oneUnconfirmed' }
            @{ Name = 'one of two requested families was never observed'; Case = 'oneDead' }
        ) {
            $families = @{ powerapps = (New-KsFamily); flow = (New-KsFamily); copilot = (New-KsFamily) }
            $confirmed = @('powerapps', 'flow', 'copilot')
            $loaded = $true
            $auditProfile = @{}
            $ask = @('powerapps')
            switch ($Case) {
                'dead' { $families['powerapps'] = New-KsFamily -Observed $false -DaysRead 0 }
                'unconfirmed' { $confirmed = @('flow', 'copilot') }
                'notLoaded' { $families['powerapps'] = New-KsFamily -Loaded $false -DaysRead 0 }
                'unloaded' { $loaded = $false }
                'textProfile' { $auditProfile = 'not a profile' }
                'oneUnconfirmed' { $confirmed = @('powerapps', 'copilot'); $ask = @('powerapps', 'flow') }
                'oneDead' { $families['flow'] = New-KsFamily -Observed $false -DaysRead 0; $ask = @('powerapps', 'flow') }
            }
            $tenant = New-KsTenant -AuditProfile $auditProfile -Confirmed $confirmed -Coverage $true -Loaded $loaded -Families $families
            $context = New-KsContext $tenant
            Assert-KsReadsNothing (Get-KsAnswers $context $tenant $ask) $Name
            # CONTROL: the same request against a tenant where nothing is wrong measures the zero.
            $good = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true
            (Get-PowerPlatformUseClause -Ctx (New-KsContext $good) -Tenant $good -Families $ask).State | Should -BeExactly 'MeasuredZero'
        }
        It 'reads Unread for a request it cannot answer: <Name>' -ForEach @(
            @{ Name = 'no family'; Families = @() }
            @{ Name = 'a null family list'; Families = $null }
            @{ Name = 'a family the audit log does not have'; Families = @('sharepoint') }
            @{ Name = 'a known family beside an unknown one'; Families = @('powerapps', 'sharepoint') }
            @{ Name = 'blank names'; Families = @('', '  ') }
        ) {
            $tenant = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true
            $context = New-KsContext $tenant
            $clause = Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families $Families
            $clause.State | Should -BeExactly 'Unread'
            $clause.Absence.Length | Should -Be 0
            $clause.Use.Length | Should -Be 0
            $clause.Window.Length | Should -Be 0
        }
        It 'reads a family name without regard to case and padding, and each family once' {
            $tenant = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true
            $context = New-KsContext $tenant
            $clause = Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @(' PowerApps ', 'FLOW', 'flow')
            $clause.State | Should -BeExactly 'MeasuredZero'
            $clause.Absence | Should -BeExactly 'the audit log shows no Power Apps launch or flow authoring by this account in the last 90 days'
        }
    }

    Context 'MeasuredZero and ObservedZero' {
        It 'states the absence for <Name>, a measured zero with the switch on and every family read completely' -ForEach @(
            @{ Name = 'powerapps'; Families = @('powerapps'); Absence = 'the audit log shows no Power Apps launch by this account in the last 90 days' }
            @{ Name = 'flow'; Families = @('flow'); Absence = 'the audit log shows no flow authoring by this account in the last 90 days' }
            @{ Name = 'copilot'; Families = @('copilot'); Absence = 'the audit log shows no agent event by this account in the last 90 days' }
            @{ Name = 'powerapps and flow'; Families = @('powerapps', 'flow'); Absence = 'the audit log shows no Power Apps launch or flow authoring by this account in the last 90 days' }
            @{ Name = 'all three, whichever order they are asked in'; Families = @('copilot', 'flow', 'powerapps'); Absence = 'the audit log shows no Power Apps launch, flow authoring or agent event by this account in the last 90 days' }
        ) {
            $tenant = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true
            $context = New-KsContext $tenant
            $clause = Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families $Families
            $clause.State | Should -BeExactly 'MeasuredZero'
            $clause.Window | Should -BeExactly 'in the last 90 days'
            $clause.Absence | Should -BeExactly $Absence
            $clause.Use.Length | Should -Be 0
        }
        It 'names a guest as "this guest" and an account as "this account"' {
            $tenant = New-KsTenant -Confirmed @('powerapps', 'flow') -Coverage $true
            $context = New-KsContext $tenant
            (Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('powerapps', 'flow') -Subject guest).Absence | Should -BeExactly 'the audit log shows no Power Apps launch or flow authoring by this guest in the last 90 days'
            (Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('powerapps', 'flow') -Subject account).Absence | Should -BeExactly 'the audit log shows no Power Apps launch or flow authoring by this account in the last 90 days'
            { Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('flow') -Subject 'visitor' } | Should -Throw
        }
        It 'reads an observed zero, not a measured one, when <Name>' -ForEach @(
            @{ Name = 'the coverage switch is off'; Case = 'noSwitch'; Window = 'in the last 90 days' }
            @{ Name = 'the ingestion preflight could not be read'; Case = 'noIngestion'; Window = 'in the last 90 days' }
            @{ Name = 'every family was read incompletely (63 of 90 days)'; Case = 'incomplete'; Window = 'in the 63 of the last 90 days the audit log covered' }
        ) {
            $families = @{ powerapps = (New-KsFamily); flow = (New-KsFamily); copilot = (New-KsFamily) }
            $coverage = $true
            $ingestion = $true
            switch ($Case) {
                'noSwitch' { $coverage = $false }
                'noIngestion' { $ingestion = $null }
                'incomplete' { $families = @{ powerapps = (New-KsFamily -Complete $false -DaysRead 63); flow = (New-KsFamily -Complete $false -DaysRead 63); copilot = (New-KsFamily -Complete $false -DaysRead 63) } }
            }
            $tenant = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $coverage -Ingestion $ingestion -Families $families
            $context = New-KsContext $tenant
            Assert-KsBlank $context.PpAppLaunches 'PpAppLaunches (the stamper wrote no zero)'
            Assert-KsBlank $context.PpFlowAuthoringEvents 'PpFlowAuthoringEvents (the stamper wrote no zero)'
            $clause = Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('powerapps', 'flow')
            $clause.State | Should -BeExactly 'ObservedZero'
            $clause.Window | Should -BeExactly $Window
            $clause.Absence | Should -BeExactly "the audit log shows no Power Apps launch or flow authoring by this account $Window"
        }
        It 'needs every requested family for a measured zero: one family measurable and another read incompletely is an observed zero for the pair, and a measured zero for the first alone' {
            $families = @{ powerapps = (New-KsFamily); flow = (New-KsFamily -Complete $false -DaysRead 63); copilot = (New-KsFamily) }
            $tenant = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true -Families $families
            $context = New-KsContext $tenant
            Assert-KsInt $context.PpAppLaunches 0 'PpAppLaunches (powerapps was read completely)'
            Assert-KsBlank $context.PpFlowAuthoringEvents 'PpFlowAuthoringEvents (flow was read incompletely)'
            (Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('powerapps', 'flow')).State | Should -BeExactly 'ObservedZero'
            (Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('flow', 'powerapps')).State | Should -BeExactly 'ObservedZero'
            (Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('powerapps')).State | Should -BeExactly 'MeasuredZero'
            (Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('flow')).State | Should -BeExactly 'ObservedZero'
            (Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('powerapps', 'flow', 'copilot')).State | Should -BeExactly 'ObservedZero'
        }
        It 'quotes the families'' window only when they agree: equal days read -> their phrase, unequal -> "in the collected audit log window"' {
            $unequal = @{ powerapps = (New-KsFamily -Complete $false -DaysRead 63); flow = (New-KsFamily -Complete $false -DaysRead 14); copilot = (New-KsFamily) }
            $tenantUnequal = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true -Families $unequal
            $contextUnequal = New-KsContext $tenantUnequal
            $clause = Get-PowerPlatformUseClause -Ctx $contextUnequal -Tenant $tenantUnequal -Families @('powerapps', 'flow')
            $clause.State | Should -BeExactly 'ObservedZero'
            $clause.Window | Should -BeExactly 'in the collected audit log window'
            $clause.Absence | Should -BeExactly 'the audit log shows no Power Apps launch or flow authoring by this account in the collected audit log window'
            # Each family on its own still has a day count to quote.
            (Get-PowerPlatformUseClause -Ctx $contextUnequal -Tenant $tenantUnequal -Families @('powerapps')).Window | Should -BeExactly 'in the 63 of the last 90 days the audit log covered'
            (Get-PowerPlatformUseClause -Ctx $contextUnequal -Tenant $tenantUnequal -Families @('flow')).Window | Should -BeExactly 'in the 14 of the last 90 days the audit log covered'
            # CONTROL: the same two families over the same days agree.
            $equal = @{ powerapps = (New-KsFamily -Complete $false -DaysRead 63); flow = (New-KsFamily -Complete $false -DaysRead 63); copilot = (New-KsFamily) }
            $tenantEqual = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true -Families $equal
            $contextEqual = New-KsContext $tenantEqual
            (Get-PowerPlatformUseClause -Ctx $contextEqual -Tenant $tenantEqual -Families @('powerapps', 'flow')).Window | Should -BeExactly 'in the 63 of the last 90 days the audit log covered'
        }
    }

    It 'runs clean under Set-StrictMode -Version Latest on odd inputs, answering the fail-closed value and never throwing' {
        $result = InModuleScope Helpers {
            Set-StrictMode -Version Latest
            $bare = [pscustomobject]@{ Marker = 1 }
            $sparse = @{ AuditLogLoaded = $true }
            $odd = [ordered]@{ AuditLogLoaded = $true }
            @(
                (Test-AuditLogFamilyConfirmed -Family 'flow' -Tenant $sparse),
                (Test-AuditLogFamilyConfirmed -Family 'flow' -Tenant $null),
                (Test-AuditLogHumanUse -Ctx $bare -Tenant $sparse),
                (Test-AuditLogHumanUse -Ctx $null -Tenant $null),
                (Get-AuditLogUseItem -Ctx $bare -Tenant $sparse),
                (Get-AuditLogUseItem -Ctx $null -Tenant $odd),
                (Get-PowerPlatformUseClause -Ctx $bare -Tenant $sparse -Families 'flow').State,
                (Get-PowerPlatformUseClause -Ctx $null -Tenant $null -Families 'flow').State,
                (Get-PowerPlatformUseClause -Ctx $bare -Tenant $odd -Families @()).State
            )
        }
        @($result).Count | Should -Be 9
        $result[0] | Should -BeOfType ([bool]); $result[0] | Should -BeFalse
        $result[1] | Should -BeOfType ([bool]); $result[1] | Should -BeFalse
        $result[2] | Should -BeOfType ([bool]); $result[2] | Should -BeFalse
        $result[3] | Should -BeOfType ([bool]); $result[3] | Should -BeFalse
        $result[4] | Should -BeOfType ([string]); $result[4].Length | Should -Be 0
        $result[5] | Should -BeOfType ([string]); $result[5].Length | Should -Be 0
        $result[6] | Should -BeExactly 'Unread'
        $result[7] | Should -BeExactly 'Unread'
        $result[8] | Should -BeExactly 'Unread'
    }
}

Describe 'R1 -- an unreadable count or profile is never an absence (the real stamper, then the clause)' {
    It 'reads a raw <Metric> of <Name> as Unread, with no absence, though its family is confirmed, observed and measurable' -ForEach @(
        @{ Metric = 'AppLaunches'; Family = 'powerapps'; Name = 'text'; Raw = 'abc' }
        @{ Metric = 'AppLaunches'; Family = 'powerapps'; Name = 'minus one'; Raw = -1 }
        @{ Metric = 'FlowAuthoringEvents'; Family = 'flow'; Name = 'text'; Raw = 'abc' }
        @{ Metric = 'FlowAuthoringEvents'; Family = 'flow'; Name = 'minus one'; Raw = -1 }
        @{ Metric = 'FlowAuthoringEvents'; Family = 'flow'; Name = 'a fraction'; Raw = 3.5 }
        @{ Metric = 'FlowAuthoringEvents'; Family = 'flow'; Name = 'a number with a thousands separator'; Raw = '1,234' }
        @{ Metric = 'FlowAuthoringEvents'; Family = 'flow'; Name = 'a list of two'; Raw = @(1, 2) }
        @{ Metric = 'FlowAuthoringEvents'; Family = 'flow'; Name = 'an empty list'; Raw = @() }
        @{ Metric = 'AgentInteractions'; Family = 'copilot'; Name = 'text'; Raw = 'abc' }
        @{ Metric = 'AgentAuthoringEvents'; Family = 'copilot'; Name = 'minus one'; Raw = -1 }
    ) {
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ $Metric = $Raw } } -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true
        $context = New-KsContext $tenant
        $clause = Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @($Family)
        $clause.State | Should -BeExactly 'Unread'
        $clause.Absence.Length | Should -Be 0
        $clause.Window.Length | Should -Be 0
        # The family set that holds the metric is Unread as a whole, whatever else it asks.
        $wide = Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('powerapps', 'flow', 'copilot')
        $wide.State | Should -BeExactly 'Unread'
        $wide.Absence.Length | Should -Be 0
        # CONTROL: a readable 0 in the same place is a measured zero.
        $good = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ $Metric = 0 } } -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true
        (Get-PowerPlatformUseClause -Ctx (New-KsContext $good) -Tenant $good -Families @($Family)).State | Should -BeExactly 'MeasuredZero'
    }
    It 'reads a profile that is text as Unread: the stamper stamps nothing and the clause says nothing' {
        $tenant = New-KsTenant -AuditProfile 'not a profile' -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true
        $context = New-KsContext $tenant
        Assert-KsBlank $context.PpAppLaunches 'PpAppLaunches'
        Assert-KsReadsNothing (Get-KsAnswers $context $tenant @('powerapps', 'flow')) 'a text profile'
    }
    It 'reads a valid empty profile as a measured zero when the family was read completely, and as an observed zero when it was not' {
        $complete = New-KsTenant -AuditProfile @{} -Confirmed @('flow') -Coverage $true
        $completeContext = New-KsContext $complete
        Assert-KsInt $completeContext.PpFlowAuthoringEvents 0 'PpFlowAuthoringEvents'
        (Get-PowerPlatformUseClause -Ctx $completeContext -Tenant $complete -Families @('flow')).State | Should -BeExactly 'MeasuredZero'
        $cut = New-KsTenant -AuditProfile @{} -Confirmed @('flow') -Coverage $true -Families @{ powerapps = (New-KsFamily); flow = (New-KsFamily -Complete $false -DaysRead 63); copilot = (New-KsFamily) }
        $cutContext = New-KsContext $cut
        Assert-KsBlank $cutContext.PpFlowAuthoringEvents 'PpFlowAuthoringEvents (an incomplete read stamps no zero)'
        (Get-PowerPlatformUseClause -Ctx $cutContext -Tenant $cut -Families @('flow')).State | Should -BeExactly 'ObservedZero'
    }
    It 'reads a blank or missing raw count of an entry as no activity, not as unreadable: the entry may hold other counts only' {
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppsDistinct = 0; FlowAuthoringEvents = '' } } -Confirmed @('powerapps', 'flow') -Coverage $true
        $context = New-KsContext $tenant
        (Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('powerapps', 'flow')).State | Should -BeExactly 'MeasuredZero'
    }
    It 'answers Positive on powerapps and Unread on flow for a positive launch beside an unreadable flow count' {
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3; FlowAuthoringEvents = 'abc' } } -Confirmed @('powerapps', 'flow') -Coverage $true
        $context = New-KsContext $tenant
        $both = Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('powerapps', 'flow')
        $both.State | Should -BeExactly 'Positive'
        $both.Use | Should -BeExactly $script:ksLaunches
        $both.Absence.Length | Should -Be 0
        (Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('powerapps')).State | Should -BeExactly 'Positive'
        $flowOnly = Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('flow')
        $flowOnly.State | Should -BeExactly 'Unread'
        $flowOnly.Absence.Length | Should -Be 0
    }
    It 'reads a raw positive count that the context does not show as Unread, never as an absence (a context nobody stamped)' {
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ FlowAuthoringEvents = 2 } } -Confirmed @('powerapps', 'flow') -Coverage $true
        $unstamped = New-KsBareContext @{ PpAppLaunches = 0; PpFlowAuthoringEvents = 0 }
        $clause = Get-PowerPlatformUseClause -Ctx $unstamped -Tenant $tenant -Families @('powerapps', 'flow')
        $clause.State | Should -BeExactly 'Unread'
        $clause.Absence.Length | Should -Be 0
        # CONTROL: stamped through the real stamper, the same profile is a Positive for flow.
        $stamped = New-KsContext $tenant
        (Get-PowerPlatformUseClause -Ctx $stamped -Tenant $tenant -Families @('powerapps', 'flow')).State | Should -BeExactly 'Positive'
    }
    It 'finds the account''s entry by the context''s UPN whatever its case, and reads a context without a UPN as an account with no entry' {
        $tenant = New-KsTenant -AuditProfile @{ 'TestUser@Contoso.com' = @{ FlowAuthoringEvents = 'abc' } } -Confirmed @('flow') -Coverage $true
        $context = New-KsContext $tenant -Upn 'TESTUSER@contoso.com'
        (Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('flow')).State | Should -BeExactly 'Unread' -Because 'the entry is found case-insensitively and its count is unreadable'
        $noUpn = New-KsBareContext @{ PpFlowAuthoringEvents = 0 }
        $noUpn.UPN = ''
        (Get-PowerPlatformUseClause -Ctx $noUpn -Tenant $tenant -Families @('flow')).State | Should -BeExactly 'MeasuredZero' -Because 'with no UPN there is no entry to re-read, and the stamped zero stands'
    }
    It 'reads the measured zero by type: a blank the stamper left (the empty text) is never a measured zero, though PowerShell''s 0 -eq the empty text is true' {
        # The alZeroPartial shape: confirmed, switch on, every family read incompletely -> the stamper writes the empty text, and the clause must say ObservedZero.
        $partial = @{ powerapps = (New-KsFamily -Complete $false -DaysRead 63); flow = (New-KsFamily -Complete $false -DaysRead 63); copilot = (New-KsFamily -Complete $false -DaysRead 63) }
        $tenant = New-KsTenant -AuditProfile @{} -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true -Families $partial
        $context = New-KsContext $tenant
        Assert-KsBlank $context.PpAppLaunches 'PpAppLaunches'
        (0 -eq $context.PpAppLaunches) | Should -BeTrue -Because 'the premise of the pin: a coerced compare reads the blank as zero'
        (Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('powerapps')).State | Should -BeExactly 'ObservedZero'
        (Get-PowerPlatformUseClause -Ctx $context -Tenant $tenant -Families @('powerapps', 'flow', 'copilot')).State | Should -BeExactly 'ObservedZero'
    }
}

Describe 'Get-HumanAppUseEvidence -- the audit-log item, ONE item after the web, Cloud PC and Power BI items (strict D1)' {
    BeforeAll {
        # A context carrying the builder's other three uses (Office on the web, Cloud PC hours, Power BI views); stamped through the REAL stamper when a tenant is given.
        function script:New-KsUseContext {
            param($Tenant = $null)
            $context = [UserContext]::new()
            $context.HoldEvidenceState = 'Affirmative'; $context.HoldEvidenceKinds = [string[]]@('LitigationHold')   # a set hold flag means a measured litigation hold
            $context.UPN = $script:ksUpn
            $context.UsesWeb = $true
            $context.WebApps = [string[]]@('Word')
            $context.CpcUsageHours = 5
            $context.PbiRole = 'Viewer'
            $context.PbiEventCount = 2
            if ($null -ne $Tenant) { Set-AuditLogContextFields -Ctx $context -Upn $script:ksUpn -Tenant $Tenant }
            return $context
        }
        $script:ksOtherItems = @('Office on the web (Word)', '5 connected hours on a Cloud PC', '2 Power BI report views in the last 30 days')
    }

    # The five legs: the profile key the stamper reads, the context property it writes, the family that confirms it and the count phrase at three. Held = the metric's POSITIVE is never read
    # (the Studio hold, owner decision 2026-10-25): the Copilot Studio agent interaction. Lifting the hold flips that one word.
    $ksLegs = @(
        @{ Entry = 'AppLaunches'; Prop = 'PpAppLaunches'; Family = 'powerapps'; Many = '3 Power Apps launches'; Held = $false }
        @{ Entry = 'FlowAuthoringEvents'; Prop = 'PpFlowAuthoringEvents'; Family = 'flow'; Many = '3 flow authoring events'; Held = $false }
        @{ Entry = 'AgentInteractions'; Prop = 'PpAgentInteractions'; Family = 'copilot'; Many = '3 agent interactions'; Held = $true }
        @{ Entry = 'AgentAuthoringEvents'; Prop = 'PpAgentAuthoringEvents'; Family = 'copilot'; Many = '3 agent authoring events'; Held = $false }
        @{ Entry = 'CopilotInteractions'; Prop = 'CopilotInteractions'; Family = 'copilot'; Many = '3 Copilot interactions'; Held = $false }
    )

    It 'adds <Entry> alone as ONE item once <Family> is confirmed (nothing for a HELD metric, <Held>), through the real stamper: "<Many> observed in the last 90 days"' -ForEach $ksLegs {
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ $Entry = 3 } } -Confirmed @($Family)
        $context = New-KsContext $tenant
        Assert-KsInt $context.$Prop 3 $Prop
        $items = @(Get-HumanAppUseEvidence -Ctx $context -Tenant $tenant)
        if ($Held) {
            $items.Count | Should -Be 0 -Because "$Entry is HELD (owner decision 2026-10-25): the count is stamped on the context and never read, so the builder names nothing, as for the seat with no audit data"
        }
        else {
            $items.Count | Should -Be 1 -Because 'nothing but the audit log was measured, and it is one item'
            $items[0] | Should -BeOfType ([string])
            $items[0] | Should -BeExactly "$Many observed in the last 90 days"
        }
    }

    It 'an agent authoring event alone is a person at work: one item, "1 agent authoring event observed in the last 90 days"' {
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AgentAuthoringEvents = 1 } } -Confirmed @('copilot')
        $context = New-KsContext $tenant
        Assert-KsInt $context.PpAgentAuthoringEvents 1 'PpAgentAuthoringEvents'
        $items = @(Get-HumanAppUseEvidence -Ctx $context -Tenant $tenant)
        $items.Count | Should -Be 1
        $items[0] | Should -BeExactly '1 agent authoring event observed in the last 90 days'
        # 050's decision point reads the same eligible positive: the account is a person at work there too
        (Test-AuditLogHumanUse -Ctx $context -Tenant $tenant) | Should -BeTrue
        # CONTROL: the same context under an empty confirmation list (the shipped list until 2026-10-25) gives no item
        $today = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AgentAuthoringEvents = 1 } } -Confirmed @()
        @(Get-HumanAppUseEvidence -Ctx $context -Tenant $today).Count | Should -Be 0
    }

    It 'gives nothing for <Entry> while <Family> is not confirmed: the value is stamped on the context and never read' -ForEach $ksLegs {
        $others = @('powerapps', 'flow', 'copilot') | Where-Object { $_ -ne $Family }
        foreach ($confirmed in @($others, @(), $null)) {
            $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ $Entry = 3 } } -Confirmed $confirmed
            $context = New-KsContext $tenant
            Assert-KsInt $context.$Prop 3 "$Prop (preserved on the context)"
            @(Get-HumanAppUseEvidence -Ctx $context -Tenant $tenant).Count | Should -Be 0 -Because "$Family is not on the confirmation list"
        }
        # CONTROL: confirm the family and the same profile gives the item -- except for a HELD metric (2026-10-25), which still gives nothing, so its silence above is the hold's and not the missing confirmation's
        $good = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ $Entry = 3 } } -Confirmed @($Family)
        $goodItems = @(Get-HumanAppUseEvidence -Ctx (New-KsContext $good) -Tenant $good)
        if ($Held) { $goodItems.Count | Should -Be 0 -Because "$Entry is HELD: confirming $Family does not release it" }
        else { $goodItems.Count | Should -Be 1 }
    }

    It 'shares ONE item between confirmed legs, in the fixed order: <Name>' -ForEach @(
        @{ Name = 'launches and flow authoring'; Counts = @{ AppLaunches = 3; FlowAuthoringEvents = 2 }; Item = '3 Power Apps launches and 2 flow authoring events observed in the last 90 days' }
        @{ Name = 'flow authoring, a HELD agent interaction and agent authoring (entered in another order; the held count is not named, 2026-10-25)'; Counts = @{ AgentAuthoringEvents = 1; AgentInteractions = 4; FlowAuthoringEvents = 2 }; Item = '2 flow authoring events and 1 agent authoring event observed in the last 90 days' }
        @{ Name = 'all five legs (the held agent interaction is not named, 2026-10-25)'; Counts = @{ CopilotInteractions = 5; AgentAuthoringEvents = 1; AgentInteractions = 4; FlowAuthoringEvents = 2; AppLaunches = 3 }; Item = '3 Power Apps launches, 2 flow authoring events, 1 agent authoring event and 5 Copilot interactions observed in the last 90 days' }
    ) {
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = $Counts } -Confirmed @('powerapps', 'flow', 'copilot')
        $context = New-KsContext $tenant
        if ($Counts.ContainsKey('AgentInteractions')) { Assert-KsInt $context.PpAgentInteractions 4 'PpAgentInteractions (the held count is stamped beside the others and never named)' }
        $items = @(Get-HumanAppUseEvidence -Ctx $context -Tenant $tenant)
        $items.Count | Should -Be 1 -Because 'the legs share one item, so 130 and 135 list the audit log once'
        $items[0] | Should -BeExactly $Item
    }

    It 'names a confirmed leg beside an unconfirmed one by the confirmed leg only: <Name>' -ForEach @(
        @{ Name = 'launches confirmed, flow and agents not'; Confirmed = @('powerapps'); Authoring = $false; Item = '3 Power Apps launches observed in the last 90 days' }
        @{ Name = 'flow confirmed, launches and agents not'; Confirmed = @('flow'); Authoring = $false; Item = '2 flow authoring events observed in the last 90 days' }
        # THE STUDIO HOLD (owner decision 2026-10-25): the only copilot-family count in this profile is the held agent interaction, so confirming copilot names nothing.
        @{ Name = 'copilot confirmed, launches and flow not (the profile holds only a HELD agent interaction: nothing is named)'; Confirmed = @('copilot'); Authoring = $false; Item = '' }
        # The generic path of the same row: the profile gains an agent authoring event, the copilot leg that is read, and only it is named beside the held count.
        @{ Name = 'copilot confirmed, launches and flow not (an agent authoring event beside the held agent interaction: only the authoring event is named)'; Confirmed = @('copilot'); Authoring = $true; Item = '1 agent authoring event observed in the last 90 days' }
    ) {
        $entry = @{ AppLaunches = 3; FlowAuthoringEvents = 2; AgentInteractions = 4 }
        if ($Authoring) { $entry['AgentAuthoringEvents'] = 1 }
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = $entry } -Confirmed $Confirmed
        $context = New-KsContext $tenant
        Assert-KsInt $context.PpAppLaunches 3 'PpAppLaunches (all three are stamped)'
        Assert-KsInt $context.PpFlowAuthoringEvents 2 'PpFlowAuthoringEvents'
        Assert-KsInt $context.PpAgentInteractions 4 'PpAgentInteractions'
        if ($Authoring) { Assert-KsInt $context.PpAgentAuthoringEvents 1 'PpAgentAuthoringEvents' }
        $items = @(Get-HumanAppUseEvidence -Ctx $context -Tenant $tenant)
        if ($Item.Length -eq 0) { $items.Count | Should -Be 0 -Because 'a held count is stamped and never named: copilot is confirmed and nothing else of its family is in the profile' }
        else {
            $items.Count | Should -Be 1
            $items[0] | Should -BeExactly $Item
        }
    }

    It 'gives nothing for a 0, a blank or an unreadable count, however confirmed and measurable the families are: <Name>' -ForEach @(
        @{ Name = 'a measured 0'; Raw = 0 }
        @{ Name = 'a blank'; Raw = '' }
        @{ Name = 'text'; Raw = 'abc' }
        @{ Name = 'minus one'; Raw = -1 }
        @{ Name = 'a fraction'; Raw = 3.5 }
        @{ Name = 'a list of two'; Raw = @(1, 2) }
    ) {
        $entry = @{ AppLaunches = $Raw; FlowAuthoringEvents = $Raw; AgentInteractions = $Raw; AgentAuthoringEvents = $Raw; CopilotInteractions = $Raw }
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = $entry } -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true
        $context = New-KsContext $tenant
        @(Get-HumanAppUseEvidence -Ctx $context -Tenant $tenant).Count | Should -Be 0
        (Get-AuditLogUseItem -Ctx $context -Tenant $tenant).Length | Should -Be 0
    }

    It 'gives nothing while the collection is not loaded, though the count is on the context and the family is confirmed (N1), and the other items stay: <Name>' -ForEach @(
        @{ Name = 'AuditLogLoaded false'; Case = 'false' }
        @{ Name = 'no AuditLogLoaded key'; Case = 'absent' }
        @{ Name = 'AuditLogLoaded the text True'; Case = 'text' }
    ) {
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps') -Coverage $true
        $tenant['PbiActivityWindowDays'] = 30
        switch ($Case) {
            'false' { $tenant['AuditLogLoaded'] = $false }
            'absent' { $tenant.Remove('AuditLogLoaded') }
            'text' { $tenant['AuditLogLoaded'] = 'True' }
        }
        $context = New-KsUseContext
        $context.PpAppLaunches = 3
        $items = @(Get-HumanAppUseEvidence -Ctx $context -Tenant $tenant)
        $items.Count | Should -Be 3
        @($items | Where-Object { $_ -like '*Power Apps*' }).Count | Should -Be 0
        $items | Should -Be $script:ksOtherItems
        # CONTROL: the same context under a loaded collection names the count, last
        $tenant['AuditLogLoaded'] = $true
        $loadedItems = @(Get-HumanAppUseEvidence -Ctx $context -Tenant $tenant)
        $loadedItems.Count | Should -Be 4
        $loadedItems[3] | Should -BeExactly $script:ksLaunches
    }

    It 'words the window as the family behind the counted leg was read: <Name>' -ForEach @(
        @{ Name = 'read completely'; Complete = $true; DaysRead = 90; Item = '3 Power Apps launches observed in the last 90 days' }
        @{ Name = 'read incompletely (63 of 90 days)'; Complete = $false; DaysRead = 63; Item = '3 Power Apps launches observed in the collected portions of the last 90 days' }
        @{ Name = 'read incompletely, no whole day'; Complete = $false; DaysRead = 0; Item = '3 Power Apps launches observed in the collected audit log window' }
    ) {
        $families = @{ powerapps = (New-KsFamily -Complete $Complete -DaysRead $DaysRead); flow = (New-KsFamily); copilot = (New-KsFamily) }
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps') -Coverage $false -Families $families
        $context = New-KsContext $tenant
        $items = @(Get-HumanAppUseEvidence -Ctx $context -Tenant $tenant)
        $items.Count | Should -Be 1
        $items[0] | Should -BeExactly $Item
    }

    It 'asks only the families whose legs it names: a flow family cut short does not make a launches-only item partial, and does when the flow leg is named' {
        $families = @{ powerapps = (New-KsFamily); flow = (New-KsFamily -Complete $false -DaysRead 63); copilot = (New-KsFamily) }
        $launchesOnly = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps', 'flow') -Families $families
        @(Get-HumanAppUseEvidence -Ctx (New-KsContext $launchesOnly) -Tenant $launchesOnly)[0] | Should -BeExactly '3 Power Apps launches observed in the last 90 days'
        $both = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3; FlowAuthoringEvents = 2 } } -Confirmed @('powerapps', 'flow') -Families $families
        @(Get-HumanAppUseEvidence -Ctx (New-KsContext $both) -Tenant $both)[0] | Should -BeExactly '3 Power Apps launches and 2 flow authoring events observed in the collected portions of the last 90 days'
    }

    It 'words a family whose Complete flag is not a real [bool] as NOT complete: <Name>' -ForEach @(
        @{ Name = 'the text True'; Raw = 'True' }
        @{ Name = 'the text False'; Raw = 'False' }
        @{ Name = 'the number 1'; Raw = 1 }
    ) {
        $families = @{ powerapps = @{ Loaded = $true; Complete = $Raw; PipelineObserved = $true; DaysRead = 90; RecordCount = 1 }; flow = (New-KsFamily); copilot = (New-KsFamily) }
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps') -Families $families
        $context = New-KsContext $tenant
        Assert-KsInt $context.PpAppLaunches 3 'PpAppLaunches'
        $items = @(Get-HumanAppUseEvidence -Ctx $context -Tenant $tenant)
        $items.Count | Should -Be 1
        $items[0] | Should -BeExactly '3 Power Apps launches observed in the collected portions of the last 90 days' -Because 'only a real $true is a complete read'
        # CONTROL: the real $true is the plain phrase
        $good = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps')
        @(Get-HumanAppUseEvidence -Ctx (New-KsContext $good) -Tenant $good)[0] | Should -BeExactly $script:ksLaunches
    }

    It 'leaves the web, Cloud PC and Power BI items exactly as they are in every audit state, and adds the audit item LAST: <Name>' -ForEach @(
        @{ Name = 'no audit keys on the tenant'; State = 'none' }
        @{ Name = 'a collection that is not loaded, with a count put on the context by hand'; State = 'unloaded' }
        @{ Name = 'an unconfirmed launch (stamped, never read)'; State = 'unconfirmed' }
        @{ Name = 'a confirmed launch'; State = 'confirmed' }
        @{ Name = 'a measured zero (everything confirmed, coverage stated)'; State = 'zero' }
        @{ Name = 'an unreadable count'; State = 'unreadable' }
    ) {
        $expectAudit = ($State -eq 'confirmed')
        switch ($State) {
            'none' { $tenant = @{}; $context = New-KsUseContext }
            'unloaded' {
                $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps') -Coverage $true -Loaded $false
                $context = New-KsUseContext
                $context.PpAppLaunches = 3
            }
            'unconfirmed' {
                $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @()
                $context = New-KsUseContext -Tenant $tenant
                Assert-KsInt $context.PpAppLaunches 3 'PpAppLaunches (stamped)'
            }
            'confirmed' {
                $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps')
                $context = New-KsUseContext -Tenant $tenant
            }
            'zero' {
                $tenant = New-KsTenant -AuditProfile @{} -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true
                $context = New-KsUseContext -Tenant $tenant
                Assert-KsInt $context.PpAppLaunches 0 'PpAppLaunches (a measured zero)'
            }
            'unreadable' {
                $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 'abc' } } -Confirmed @('powerapps') -Coverage $true
                $context = New-KsUseContext -Tenant $tenant
                Assert-KsBlank $context.PpAppLaunches 'PpAppLaunches (unreadable)'
            }
        }
        $tenant['PbiActivityWindowDays'] = 30
        $items = @(Get-HumanAppUseEvidence -Ctx $context -Tenant $tenant)
        $items.Count | Should -Be $(if ($expectAudit) { 4 } else { 3 })
        $items[0] | Should -BeExactly $script:ksOtherItems[0]
        $items[1] | Should -BeExactly $script:ksOtherItems[1]
        $items[2] | Should -BeExactly $script:ksOtherItems[2]
        if ($expectAudit) { $items[3] | Should -BeExactly $script:ksLaunches -Because 'the audit item comes after the Power BI item' }
    }

    It 'runs clean under Set-StrictMode -Version Latest on a context with no audit properties, and on a tenant with only some of the keys' {
        $result = InModuleScope Helpers {
            Set-StrictMode -Version Latest
            $bare = [pscustomobject]@{ UsesWeb = $true; WebApps = [string[]]@('Word'); CpcUsageHours = $null; PbiRole = 'Unmeasured'; PbiEventCount = '' }
            @{
                NoTenant   = @(Get-HumanAppUseEvidence -Ctx $bare)
                SparseKeys = @(Get-HumanAppUseEvidence -Ctx $bare -Tenant @{ AuditLogLoaded = $true })
                NullCtx    = @(Get-HumanAppUseEvidence -Ctx $null -Tenant @{ AuditLogLoaded = $true })
            }
        }
        @($result.NoTenant) | Should -Be @('Office on the web (Word)')
        @($result.SparseKeys) | Should -Be @('Office on the web (Word)')
        @($result.NullCtx).Count | Should -Be 0
    }
}

Describe 'Polish from the Task 2 review -- the family flag reader, the subject case and the confirmation list''s tenant type' {
    It 'reads Unread when the <Flag> flag of a requested family is <Name>, not a real [bool] -- and the control with a real $true is MeasuredZero' -ForEach @(
        @{ Flag = 'Loaded'; Name = 'the text True'; Value = 'True' }
        @{ Flag = 'Loaded'; Name = 'the text False'; Value = 'False' }
        @{ Flag = 'Loaded'; Name = 'the number 1'; Value = 1 }
        @{ Flag = 'PipelineObserved'; Name = 'the text True'; Value = 'True' }
        @{ Flag = 'PipelineObserved'; Name = 'the text False'; Value = 'False' }
        @{ Flag = 'PipelineObserved'; Name = 'the number 1'; Value = 1 }
    ) {
        $families = @{ powerapps = (New-KsFamily); flow = (New-KsFamily); copilot = (New-KsFamily) }
        $families['powerapps'][$Flag] = $Value
        $tenant = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true -Families $families
        $context = New-KsContext $tenant
        Assert-KsReadsNothing (Get-KsAnswers $context $tenant @('powerapps')) "a powerapps $Flag flag that is $Name"
        # CONTROL: the same tenant with real booleans measures the zero
        $good = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true
        (Get-PowerPlatformUseClause -Ctx (New-KsContext $good) -Tenant $good -Families @('powerapps')).State | Should -BeExactly 'MeasuredZero'
    }

    It 'reads -Subject without regard to case and prints it in lower case: <Subject>' -ForEach @(
        @{ Subject = 'guest'; Said = 'guest' }
        @{ Subject = 'Guest'; Said = 'guest' }
        @{ Subject = 'GUEST'; Said = 'guest' }
        @{ Subject = 'account'; Said = 'account' }
        @{ Subject = 'Account'; Said = 'account' }
        @{ Subject = 'ACCOUNT'; Said = 'account' }
    ) {
        $measured = New-KsTenant -Confirmed @('powerapps', 'flow') -Coverage $true
        $clause = Get-PowerPlatformUseClause -Ctx (New-KsContext $measured) -Tenant $measured -Families @('powerapps', 'flow') -Subject $Subject
        $clause.State | Should -BeExactly 'MeasuredZero'
        $clause.Absence | Should -BeExactly "the audit log shows no Power Apps launch or flow authoring by this $Said in the last 90 days"
        # the observed form says it the same way
        $observed = New-KsTenant -Confirmed @('powerapps', 'flow') -Coverage $false
        $observedClause = Get-PowerPlatformUseClause -Ctx (New-KsContext $observed) -Tenant $observed -Families @('powerapps', 'flow') -Subject $Subject
        $observedClause.State | Should -BeExactly 'ObservedZero'
        $observedClause.Absence | Should -BeExactly "the audit log shows no Power Apps launch or flow authoring by this $Said in the last 90 days"
    }

    It 'Test-AuditLogFamilyConfirmed speaks only for a [hashtable] tenant that carries the list: <Name>' -ForEach @(
        @{ Name = 'a plain hashtable (the control)'; Case = 'hashtable'; Expect = $true }
        @{ Name = 'an [ordered] dictionary with the same list'; Case = 'ordered'; Expect = $false }
        @{ Name = 'a Dictionary[string, object] with the same list'; Case = 'dictionary'; Expect = $false }
        @{ Name = 'a [pscustomobject] with the same property'; Case = 'object'; Expect = $false }
        @{ Name = 'a text'; Case = 'text'; Expect = $false }
        @{ Name = '$null'; Case = 'null'; Expect = $false }
    ) {
        $list = [string[]]@('powerapps')
        switch ($Case) {
            'hashtable' { $tenant = @{ AuditLogConfirmedFamilies = $list } }
            'ordered' { $tenant = [ordered]@{ AuditLogConfirmedFamilies = $list } }
            'dictionary' {
                $tenant = [System.Collections.Generic.Dictionary[string, object]]::new()
                $tenant['AuditLogConfirmedFamilies'] = $list
            }
            'object' { $tenant = [pscustomobject]@{ AuditLogConfirmedFamilies = $list } }
            'text' { $tenant = 'AuditLogConfirmedFamilies' }
            'null' { $tenant = $null }
        }
        $answer = Test-AuditLogFamilyConfirmed -Family 'powerapps' -Tenant $tenant
        $answer | Should -BeOfType ([bool])
        $answer | Should -Be $Expect
    }
}

Describe 'Chains through Invoke-Scenarios -- 130 and 135 name the audit item and stand down on it (the real Evaluate blocks)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        $script:ksSku = Initialize-SkuData -ScriptRoot $script:ksRoot -WarningAction SilentlyContinue
        $script:ksChainScenarios = @(Import-Scenarios -Path (Join-Path $script:ksRoot 'scenarios') | Where-Object { $_.Tag -in @('LEGACY_SERVICE', 'FORWARDING_MAILBOX') })
        if ($script:ksChainScenarios.Count -ne 2) { throw "non-vacuity: expected scenarios 130 and 135, found $($script:ksChainScenarios.Count)" }

        # A licensed seat the way UserContext builds one: 130's legacy-protocol seat (-Client pop3) or a modern-client seat that only 135 reads (-Client outlook),
        # optionally forwarding all mail to an external address (-Forward low = the low-mail arm, dormant = the dormant arm), optionally with Office on the web.
        function script:New-KsSeat {
            param([ValidateSet('pop3', 'outlook')] [string]$Client = 'pop3', [ValidateSet('none', 'low', 'dormant')] [string]$Forward = 'none', [string[]]$Web = @())
            $seat = [UserContext]::new()
            $seat.HoldEvidenceState = 'Affirmative'; $seat.HoldEvidenceKinds = [string[]]@('LitigationHold')   # a set hold flag means a measured litigation hold
            $seat.UPN = $script:ksUpn
            $seat.IsLicensed = $true
            $seat.IsAccountEnabled = $true
            [decimal]$monthly = 0
            $seat.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($token in (@('SPE_E3') + @(@($script:ksSku.SuiteIncludes['SPE_E3']) | Where-Object { $_ }))) { [void]$seat.EffectiveSkuSet.Add($token) }
            $monthly += [decimal](Get-SkuMonthlyPrice 'SPE_E3')
            $seat.SkuList = [string[]]@('SPE_E3')
            $seat.MonthlyCost = [math]::Round($monthly, 2)
            $seat.AnnualCost = [math]::Round($monthly * 12, 2)
            $seat.LicenseFriendly = 'SPE_E3'
            $seat.SignInDataLoaded = $true
            $seat.LastSignIn = '2025-03-01'
            $seat.DaysSinceSignIn = 10
            $seat.CaPolicies = ''
            $seat.RiskPolicies = ''
            $seat.MdoPolicyCoverage = ''
            $seat.ForwardingTarget = ''
            $seat.MailboxType = 'UserMailbox'
            $seat.MailboxLocation = 'Cloud'
            $seat.MailboxSizeMB = 1500
            $seat.HasExchangeEntitlement = $true
            $seat.ActiveUser = [pscustomobject]@{ 'User Principal Name' = $script:ksUpn }
            $seat.MissingDataSources = [string[]]@()
            $seat.Mailbox = [pscustomobject]@{ 'User Principal Name' = $script:ksUpn }
            $seat.Email = [pscustomobject]@{ 'User Principal Name' = $script:ksUpn }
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
                $seat.Email = [pscustomobject]@{ 'User Principal Name' = $script:ksUpn; 'Send Count' = '0'; 'Receive Count' = '100'; 'Read Count' = '0' }
                $seat.ForwardingIsExternal = $true
                $seat.DeliverAndForward = $false
            }
            if ($Forward -eq 'dormant') {
                $seat.IsDormant = $true
                $seat.LastSignIn = '2025-01-01'
                $seat.DaysSinceSignIn = 200
            }
            if ($Web.Count -gt 0) {
                $seat.UsesWeb = $true
                $seat.M365App = $true
                $seat.WebApps = [string[]]$Web
            }
            return $seat
        }

        # The tenant the two scenarios read plus the audit-log keys; -NoAudit leaves every audit key out (a tenant as it was before the audit-log collector).
        function script:New-KsChainTenant {
            param($AuditProfile = @{}, [string[]]$Confirmed = @(), [bool]$Partial = $false, [bool]$Loaded = $true, [switch]$NoAudit)
            $families = @{ powerapps = (New-KsFamily); flow = (New-KsFamily); copilot = (New-KsFamily) }
            if ($Partial) { $families = @{ powerapps = (New-KsFamily -Complete $false -DaysRead 63); flow = (New-KsFamily -Complete $false -DaysRead 63); copilot = (New-KsFamily -Complete $false -DaysRead 63) } }
            $tenant = New-KsTenant -AuditProfile $AuditProfile -Confirmed $Confirmed -Families $families -Loaded $Loaded
            $tenant['SkuData'] = $script:ksSku
            $tenant['AvdEvidence'] = @{ Loaded = $true; AppPresent = $false }
            $tenant['AvailableData'] = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            $tenant['ReportPeriod'] = 'D90'
            $tenant['InactiveSignInDays'] = 30
            $tenant['MdoCoverageChecked'] = $true
            $tenant['BusinessFamilyProvisioned'] = 0
            # A completed DLP read with no policy: unread, a suite or Plan 2 downgrade is held (Get-LoaExchangeDlpGate).
            $tenant['ComplianceData'] = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0; DlpUserScope = @{}; DlpSenderGroups = @{}; SensitivityLabelsLoaded = $false; RetentionPoliciesLoaded = $false }
            $tenant['UserDisabledPlansMap'] = @{ $script:ksUpn = @() }
            $tenant['Lookups'] = @{ Activations = @{} }
            $tenant['ExoConnected'] = $true
            $tenant['ExoDataPopulated'] = $true
            if ($NoAudit) { foreach ($key in @($tenant.Keys | Where-Object { $_ -like 'AuditLog*' })) { $tenant.Remove($key) } }
            return $tenant
        }

        # One real run of 130 and 135 over a seat stamped through the REAL stamper; returns the one card of the tag, the seat and the tenant. The assertion on the
        # scenario error total is here so that EVERY chain checks it: an unresolved command inside an Evaluate block is swallowed as a skipped scenario.
        function script:Get-KsRun {
            param([string]$Tag, [hashtable]$SeatArgs = @{}, $AuditProfile = @{}, [string[]]$Confirmed = @(), [bool]$Partial = $false, [bool]$Loaded = $true, [hashtable]$ByHand = @{}, [switch]$NoAudit)
            $tenant = New-KsChainTenant -AuditProfile $AuditProfile -Confirmed $Confirmed -Partial $Partial -Loaded $Loaded -NoAudit:$NoAudit
            $seat = New-KsSeat @SeatArgs
            foreach ($name in $ByHand.Keys) { $seat.$name = $ByHand[$name] }
            Set-AuditLogContextFields -Ctx $seat -Upn $script:ksUpn -Tenant $tenant
            Reset-ScenarioErrorTotal
            $recs = @(Invoke-Scenarios -Scenarios $script:ksChainScenarios -Context $seat -TenantContext $tenant)
            (Get-ScenarioErrorTotal) | Should -Be 0 -Because 'an unresolved command inside an Evaluate block is swallowed as a skipped scenario, so the card text alone would fail for the wrong reason'
            $own = @($recs | Where-Object { $_.Tag -eq $Tag })
            $own.Count | Should -Be 1 -Because "$Tag fires once on this seat"
            return [pscustomobject]@{ Rec = $own[0]; Seat = $seat; Tenant = $tenant }
        }

        # The card as master books it: the same fields on the twin, byte for byte.
        function script:Assert-KsSameCard {
            param($Actual, $Expected, [string]$What)
            $Actual.Savings | Should -Be $Expected.Savings -Because "$What : the figure"
            $Actual.Confidence | Should -BeExactly $Expected.Confidence -Because "$What : the confidence"
            $Actual.Tier | Should -Be $Expected.Tier -Because "$What : the tier"
            $Actual.Text | Should -BeExactly $Expected.Text -Because "$What : the text"
        }
    }

    # Held = the metric's POSITIVE is never read (the Studio hold, owner decision 2026-10-25): the held leg keeps its case in the dedicated Its below, with the held expectation; the other four
    # legs (130 and 135 read all of them through the one builder) cover the generic path.
    $ksChainLegs = @(
        @{ Name = 'a Power Apps launch'; Entry = 'AppLaunches'; Prop = 'PpAppLaunches'; Family = 'powerapps'; Many = '3 Power Apps launches'; Held = $false }
        @{ Name = 'a flow authoring event'; Entry = 'FlowAuthoringEvents'; Prop = 'PpFlowAuthoringEvents'; Family = 'flow'; Many = '3 flow authoring events'; Held = $false }
        @{ Name = 'an agent interaction'; Entry = 'AgentInteractions'; Prop = 'PpAgentInteractions'; Family = 'copilot'; Many = '3 agent interactions'; Held = $true }
        @{ Name = 'an agent authoring event'; Entry = 'AgentAuthoringEvents'; Prop = 'PpAgentAuthoringEvents'; Family = 'copilot'; Many = '3 agent authoring events'; Held = $false }
        @{ Name = 'a Copilot interaction'; Entry = 'CopilotInteractions'; Prop = 'CopilotInteractions'; Family = 'copilot'; Many = '3 Copilot interactions'; Held = $false }
    )
    $ksChainReadLegs = @($ksChainLegs | Where-Object { -not $_.Held })
    $ksChainHeldLegs = @($ksChainLegs | Where-Object { $_.Held })

    It '130 on a legacy-protocol seat: <Name>, once its family is confirmed, zeroes the figure at Review and the card names it -- the seat without the trait and the unconfirmed twin book as on master' -ForEach $ksChainReadLegs {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = 3 } }
        $base = Get-KsRun 'LEGACY_SERVICE' -NoAudit
        $base.Rec.Savings | Should -BeGreaterThan 0 -Because 'non-vacuity: this seat books its Exchange-only replacement on master'
        $base.Rec.Confidence | Should -BeExactly 'Medium'
        $base.Rec.Tier | Should -Be 2
        $base.Rec.Text | Should -Not -Match 'activity beyond email'
        $base.Rec.Text | Should -Match 'Potential savings:'

        $hit = Get-KsRun 'LEGACY_SERVICE' -AuditProfile $auditProfile -Confirmed @($Family)
        Assert-KsInt $hit.Seat.$Prop 3 $Prop
        $hit.Rec.Savings | Should -BeOfType ([decimal])
        $hit.Rec.Savings | Should -Be 0
        $hit.Rec.Confidence | Should -BeExactly 'Review'
        $hit.Rec.Tier | Should -Be 2
        $sentence = "This account also shows activity beyond email ($Many observed in the last 90 days). A working user, not just a background integration, may be behind the legacy-protocol pattern. That activity contradicts the Exchange-only premise, so no savings are booked here"
        $hit.Rec.Text | Should -Match ([regex]::Escape($sentence))
        $hit.Rec.Text | Should -Match 'shown for comparison only and not booked here' -Because 'the figure is quoted in the comparison voice, decided before the text is built'
        $hit.Rec.Text | Should -Not -Match 'Potential savings:'

        $twin = Get-KsRun 'LEGACY_SERVICE' -AuditProfile $auditProfile -Confirmed @()
        Assert-KsInt $twin.Seat.$Prop 3 "$Prop (stamped on the unconfirmed twin)"
        Assert-KsSameCard $twin.Rec $base.Rec 'the unconfirmed twin'
        # ... and a different family confirmed changes nothing either
        $others = @('powerapps', 'flow', 'copilot') | Where-Object { $_ -ne $Family }
        Assert-KsSameCard (Get-KsRun 'LEGACY_SERVICE' -AuditProfile $auditProfile -Confirmed $others).Rec $base.Rec 'a twin whose family is not the confirmed one'
    }

    It '130: the audit item follows the web item inside the one sentence, and a partial read is worded as one' {
        $auditProfile = @{ $script:ksUpn = @{ AppLaunches = 3; FlowAuthoringEvents = 2 } }
        $complete = Get-KsRun 'LEGACY_SERVICE' @{ Web = @('Word') } -AuditProfile $auditProfile -Confirmed @('powerapps', 'flow')
        $complete.Rec.Text | Should -Match ([regex]::Escape('This account also shows activity beyond email (Office on the web (Word), 3 Power Apps launches and 2 flow authoring events observed in the last 90 days). A working user'))
        $partial = Get-KsRun 'LEGACY_SERVICE' @{ Web = @('Word') } -AuditProfile $auditProfile -Confirmed @('powerapps', 'flow') -Partial $true
        $partial.Rec.Text | Should -Match ([regex]::Escape('This account also shows activity beyond email (Office on the web (Word), 3 Power Apps launches and 2 flow authoring events observed in the collected portions of the last 90 days). A working user'))
        # CONTROL: the web item alone is the sentence as it was, split in two
        $webOnly = Get-KsRun 'LEGACY_SERVICE' @{ Web = @('Word') } -NoAudit
        $webOnly.Rec.Savings | Should -Be 0
        $webOnly.Rec.Text | Should -Match ([regex]::Escape('This account also shows activity beyond email (Office on the web (Word)). A working user, not just a background integration, may be behind the legacy-protocol pattern. That activity contradicts the Exchange-only premise'))
    }

    It '130: a count put on the context by hand books as on master while the collection is not loaded (N1)' {
        $base = Get-KsRun 'LEGACY_SERVICE' -NoAudit
        $unloaded = Get-KsRun 'LEGACY_SERVICE' -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps', 'flow', 'copilot') -Loaded $false -ByHand @{ PpAppLaunches = 3 }
        Assert-KsInt $unloaded.Seat.PpAppLaunches 3 'PpAppLaunches (set by hand: an unloaded collection stamps nothing)'
        Assert-KsSameCard $unloaded.Rec $base.Rec 'a prepopulated count under an unloaded collection'
    }

    It '135 <Arm>: <Name>, once its family is confirmed, zeroes the card at Review and the evidence clause names it -- the seat without the trait and the unconfirmed twin book as on master' -ForEach @(
        foreach ($arm in @(
                @{ Arm = 'dormant arm'; Forward = 'dormant'; Clause = 'This account also shows app use beyond email ({0} observed in the last 90 days), which an interactive sign-in record does not capture.' }
                @{ Arm = 'low-mail arm'; Forward = 'low'; Clause = 'This account also shows active non-email workloads ({0} observed in the last 90 days). The license is serving more than the forwarding mailbox, so its full cost is not booked as reclaimable.' }
            )) {
            foreach ($leg in $ksChainReadLegs) { @{ Arm = $arm.Arm; Forward = $arm.Forward; Clause = $arm.Clause; Name = $leg.Name; Entry = $leg.Entry; Prop = $leg.Prop; Family = $leg.Family; Many = $leg.Many } }
        }
    ) {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = 3 } }
        $seatArgs = @{ Client = 'outlook'; Forward = $Forward }
        $base = Get-KsRun 'FORWARDING_MAILBOX' $seatArgs -NoAudit
        $base.Rec.Savings | Should -Be ([decimal]$base.Seat.AnnualCost) -Because 'non-vacuity: this seat books the whole licence as a Mail Contact reclaim on master'
        $base.Rec.Confidence | Should -BeExactly 'Medium'
        $base.Rec.Tier | Should -Be 2
        $base.Rec.Text | Should -Not -Match 'app use beyond email|active non-email workloads'

        $hit = Get-KsRun 'FORWARDING_MAILBOX' $seatArgs -AuditProfile $auditProfile -Confirmed @($Family)
        Assert-KsInt $hit.Seat.$Prop 3 $Prop
        $hit.Rec.Savings | Should -BeOfType ([decimal])
        $hit.Rec.Savings | Should -Be 0
        $hit.Rec.Confidence | Should -BeExactly 'Review'
        $hit.Rec.Tier | Should -Be 2
        $hit.Rec.Text | Should -Match ([regex]::Escape(($Clause -f $Many)))
        $hit.Rec.Text | Should -Not -Match ([regex]::Escape(" -- the license is serving")) -Because "the evidence sentence ends at its closing parenthesis and the booking consequence stands alone (the R4 split of 135, as in 130)"

        $twin = Get-KsRun 'FORWARDING_MAILBOX' $seatArgs -AuditProfile $auditProfile -Confirmed @()
        Assert-KsInt $twin.Seat.$Prop 3 "$Prop (stamped on the unconfirmed twin)"
        Assert-KsSameCard $twin.Rec $base.Rec 'the unconfirmed twin'
    }

    It '135 <Arm>: a partial read is worded with the partial phrase' -ForEach @(
        @{ Arm = 'dormant arm'; Forward = 'dormant'; Clause = 'This account also shows app use beyond email (3 Power Apps launches observed in the collected portions of the last 90 days), which an interactive sign-in record does not capture.' }
        @{ Arm = 'low-mail arm'; Forward = 'low'; Clause = 'This account also shows active non-email workloads (3 Power Apps launches observed in the collected portions of the last 90 days). The license is serving more than the forwarding mailbox' }
    ) {
        $partial = Get-KsRun 'FORWARDING_MAILBOX' @{ Client = 'outlook'; Forward = $Forward } -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps') -Partial $true
        $partial.Rec.Savings | Should -Be 0
        $partial.Rec.Text | Should -Match ([regex]::Escape($Clause))
        $partial.Rec.Text | Should -Not -Match ([regex]::Escape(" -- the license is serving")) -Because "the evidence sentence ends at its closing parenthesis and the booking consequence stands alone (the R4 split of 135, as in 130)"
    }

    # THE STUDIO HOLD (owner decision 2026-10-25, ledger OQ2): the held leg keeps its case, with the held expectation. Its family is confirmed and its count is on the seat, yet nothing reads it:
    # the card is the seat-without-the-trait card, byte for byte, exactly as for the unconfirmed twin -- no zeroed figure, no Review demotion, no evidence sentence.
    It '130 on a legacy-protocol seat: <Name>, though its family is confirmed, is HELD and changes nothing -- the card books as on master, like the seat with no audit data and the unconfirmed twin' -ForEach $ksChainHeldLegs {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = 3 } }
        $base = Get-KsRun 'LEGACY_SERVICE' -NoAudit
        $base.Rec.Savings | Should -BeGreaterThan 0 -Because 'non-vacuity: this seat books its Exchange-only replacement on master'
        $base.Rec.Confidence | Should -BeExactly 'Medium'
        $hit = Get-KsRun 'LEGACY_SERVICE' -AuditProfile $auditProfile -Confirmed @($Family)
        Assert-KsInt $hit.Seat.$Prop 3 "$Prop (stamped on the context, held: never read)"
        (Test-AuditLogHumanUse -Ctx $hit.Seat -Tenant $hit.Tenant) | Should -BeFalse -Because 'non-vacuity: the held count is no human use, so nothing below can come from the audit log'
        Assert-KsSameCard $hit.Rec $base.Rec 'a held agent interaction in a confirmed copilot family'
        $hit.Rec.Text | Should -Not -Match 'activity beyond email'
        $hit.Rec.Text | Should -Match 'Potential savings:' -Because 'the booking voice stays: nothing contradicts the Exchange-only premise'
        # ... and it is the unconfirmed twin's card too: confirming copilot changes nothing for a held count
        $twin = Get-KsRun 'LEGACY_SERVICE' -AuditProfile $auditProfile -Confirmed @()
        Assert-KsInt $twin.Seat.$Prop 3 "$Prop (stamped on the unconfirmed twin)"
        Assert-KsSameCard $twin.Rec $base.Rec 'the unconfirmed twin'
        Assert-KsSameCard $hit.Rec $twin.Rec 'the held seat against its unconfirmed twin'
    }

    It '135 <Arm>: <Name>, though its family is confirmed, is HELD and changes nothing -- the card books as on master, like the seat with no audit data and the unconfirmed twin' -ForEach @(
        foreach ($arm in @(
                @{ Arm = 'dormant arm'; Forward = 'dormant' }
                @{ Arm = 'low-mail arm'; Forward = 'low' }
            )) {
            foreach ($leg in $ksChainHeldLegs) { @{ Arm = $arm.Arm; Forward = $arm.Forward; Name = $leg.Name; Entry = $leg.Entry; Prop = $leg.Prop; Family = $leg.Family } }
        }
    ) {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = 3 } }
        $seatArgs = @{ Client = 'outlook'; Forward = $Forward }
        $base = Get-KsRun 'FORWARDING_MAILBOX' $seatArgs -NoAudit
        $base.Rec.Savings | Should -Be ([decimal]$base.Seat.AnnualCost) -Because 'non-vacuity: this seat books the whole licence as a Mail Contact reclaim on master'
        $base.Rec.Confidence | Should -BeExactly 'Medium'
        $hit = Get-KsRun 'FORWARDING_MAILBOX' $seatArgs -AuditProfile $auditProfile -Confirmed @($Family)
        Assert-KsInt $hit.Seat.$Prop 3 "$Prop (stamped on the context, held: never read)"
        (Test-AuditLogHumanUse -Ctx $hit.Seat -Tenant $hit.Tenant) | Should -BeFalse -Because 'non-vacuity: the held count is no human use, so nothing below can come from the audit log'
        Assert-KsSameCard $hit.Rec $base.Rec 'a held agent interaction in a confirmed copilot family'
        $hit.Rec.Text | Should -Not -Match 'app use beyond email|active non-email workloads'
        # ... and it is the unconfirmed twin's card too: confirming copilot changes nothing for a held count
        $twin = Get-KsRun 'FORWARDING_MAILBOX' $seatArgs -AuditProfile $auditProfile -Confirmed @()
        Assert-KsInt $twin.Seat.$Prop 3 "$Prop (stamped on the unconfirmed twin)"
        Assert-KsSameCard $twin.Rec $base.Rec 'the unconfirmed twin'
        Assert-KsSameCard $hit.Rec $twin.Rec 'the held seat against its unconfirmed twin'
    }
}

Describe 'Task 4 -- 050 reads the audit log: its activity gate and its passive-sync exclusion (the real Evaluate; the confirmed seat, its unconfirmed twin and the seat with no audit data)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Initialize-KsNa
    }

    # The five counts the audit predicate reads: the profile key the stamper reads, the context property it writes, the family that confirms it and the value the fixture uses. Held = the metric's
    # POSITIVE is never read (the Studio hold, owner decision 2026-10-25): the held leg keeps its case in the dedicated Its below, with the held expectation (050 fires exactly as for the seat with no
    # audit data); the other four legs cover the generic path.
    $ksNaLegs = @(
        @{ Name = 'a Power Apps launch'; Entry = 'AppLaunches'; Prop = 'PpAppLaunches'; Family = 'powerapps'; Value = 3; Held = $false }
        @{ Name = 'a flow authoring event'; Entry = 'FlowAuthoringEvents'; Prop = 'PpFlowAuthoringEvents'; Family = 'flow'; Value = 2; Held = $false }
        @{ Name = 'an agent authoring event'; Entry = 'AgentAuthoringEvents'; Prop = 'PpAgentAuthoringEvents'; Family = 'copilot'; Value = 1; Held = $false }
        @{ Name = 'an agent interaction'; Entry = 'AgentInteractions'; Prop = 'PpAgentInteractions'; Family = 'copilot'; Value = 4; Held = $true }
        @{ Name = 'a Copilot interaction'; Entry = 'CopilotInteractions'; Prop = 'CopilotInteractions'; Family = 'copilot'; Value = 5; Held = $false }
    )
    $ksNaReadLegs = @($ksNaLegs | Where-Object { -not $_.Held })
    $ksNaHeldLegs = @($ksNaLegs | Where-Object { $_.Held })
    $ksNaGateCases = foreach ($gateArm in @('removal', 'rightsize')) {
        foreach ($leg in $ksNaReadLegs) { @{ Arm = $gateArm; Name = $leg.Name; Entry = $leg.Entry; Prop = $leg.Prop; Family = $leg.Family; Value = $leg.Value } }
    }
    $ksNaHeldGateCases = foreach ($gateArm in @('removal', 'rightsize')) {
        foreach ($leg in $ksNaHeldLegs) { @{ Arm = $gateArm; Name = $leg.Name; Entry = $leg.Entry; Prop = $leg.Prop; Family = $leg.Family; Value = $leg.Value } }
    }
    # BACKGROUND_SYNC has three arms; the sign-in age and the tenant's inactivity threshold put a sync-only seat on each (050 reads a sign-in within 30 days as "recent", and a seat is dormant
    # from the run's -InactiveSignInDays: a sign-in 45 days ago needs a threshold above 45 to be neither recent nor dormant, which is the grid trait syncStaleSignIn).
    $ksNaSyncArms = @(
        @{ SyncArm = 'the 10-day Review arm'; SignIn = 10; Inactive = 30; Unmeasured = $false; Tier = 2; Booked = $false; Lead = 'which contradicts the abandoned-device reading this pattern usually indicates' }
        @{ SyncArm = 'the apps-unmeasured Review arm'; SignIn = 45; Inactive = 60; Unmeasured = $true; Tier = 2; Booked = $false; Lead = 'could not be measured this run (the Microsoft 365 Apps usage report was not collected)' }
        @{ SyncArm = 'the stale Tier-1 arm'; SignIn = 45; Inactive = 60; Unmeasured = $false; Tier = 1; Booked = $true; Lead = 'This usually indicates an abandoned, powered-on device.' }
    )
    $ksNaSyncCases = foreach ($syncArm in $ksNaSyncArms) {
        foreach ($leg in $ksNaReadLegs) {
            @{ SyncArm = $syncArm.SyncArm; SignIn = $syncArm.SignIn; Inactive = $syncArm.Inactive; Unmeasured = $syncArm.Unmeasured; Tier = $syncArm.Tier; Booked = $syncArm.Booked; Lead = $syncArm.Lead
               Name = $leg.Name; Entry = $leg.Entry; Prop = $leg.Prop; Family = $leg.Family; Value = $leg.Value }
        }
    }
    $ksNaHeldSyncCases = foreach ($syncArm in $ksNaSyncArms) {
        foreach ($leg in $ksNaHeldLegs) {
            @{ SyncArm = $syncArm.SyncArm; SignIn = $syncArm.SignIn; Inactive = $syncArm.Inactive; Unmeasured = $syncArm.Unmeasured; Tier = $syncArm.Tier; Booked = $syncArm.Booked; Lead = $syncArm.Lead
               Name = $leg.Name; Entry = $leg.Entry; Prop = $leg.Prop; Family = $leg.Family; Value = $leg.Value }
        }
    }

    It '<Arm> arm: <Name>, once <Family> is confirmed, takes the seat out of NO_ACTIVITY; the unconfirmed twin and the twin confirmed for another family fire exactly as the seat with no audit data' -ForEach $ksNaGateCases {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }
        $base = Get-KsNaRun (New-KsNaSeat -Arm $Arm) (New-KsNaTenant -NoAudit)
        $baseRec = Select-KsNaRec $base 'NO_ACTIVITY'
        $baseRec | Should -Not -BeNullOrEmpty -Because 'non-vacuity: this seat is idle on master, and 050 books its Tier-1 card'
        $baseRec.Tier | Should -Be 1
        $baseRec.Savings | Should -BeGreaterThan 0

        $hit = Get-KsNaRun (New-KsNaSeat -Arm $Arm) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family))
        Assert-KsInt $hit.Seat.$Prop $Value $Prop
        ($hit.Tags -contains 'NO_ACTIVITY') | Should -BeFalse -Because "$Name in a confirmed $Family family is a person at work"
        ($hit.Tags -contains 'COLD_STORAGE') | Should -BeFalse
        ($hit.Tags -contains 'BACKGROUND_SYNC') | Should -BeFalse
        $hit.Recs.Count | Should -Be 0 -Because 'the Tier-1 card is withdrawn, never zeroed in place (OutputWriter would book the whole licence for a Tier-1 rec at 0), and a small mailbox leaves 170 nothing to say'

        $twin = Get-KsNaRun (New-KsNaSeat -Arm $Arm) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @())
        Assert-KsInt $twin.Seat.$Prop $Value "$Prop (stamped on the unconfirmed twin)"
        Assert-KsNaSameRun $twin $base 'the unconfirmed twin'
        $others = @('powerapps', 'flow', 'copilot') | Where-Object { $_ -ne $Family }
        Assert-KsNaSameRun (Get-KsNaRun (New-KsNaSeat -Arm $Arm) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed $others)) $base 'a twin whose family is not the confirmed one'
    }

    It 'on <SyncArm>: <Name>, once <Family> is confirmed, takes the sync-only seat out of BACKGROUND_SYNC; the unconfirmed twin fires exactly as the seat with no audit data' -ForEach $ksNaSyncCases {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }
        $seatArgs = @{ OdSync = $true; SignInDays = $SignIn }
        $tenantArgs = @{ InactiveSignInDays = $Inactive; AppsUnmeasured = $Unmeasured }
        $base = Get-KsNaRun (New-KsNaSeat @seatArgs) (New-KsNaTenant -NoAudit @tenantArgs)
        $sync = Select-KsNaRec $base 'BACKGROUND_SYNC'
        $sync | Should -Not -BeNullOrEmpty -Because 'non-vacuity: this seat is the abandoned-device shape on master'
        $sync.Text | Should -Match ([regex]::Escape($Lead)) -Because "non-vacuity: the seat is on $SyncArm"
        $sync.Tier | Should -Be $Tier
        if ($Booked) {
            $sync.Savings | Should -Be $base.Seat.AnnualCost -Because 'the Tier-1 arm books the whole licence on the abandoned-device premise'
            $sync.Confidence | Should -BeExactly 'Medium'
        }
        else {
            $sync.Savings | Should -Be 0
            $sync.Confidence | Should -BeExactly 'Review'
        }

        $hit = Get-KsNaRun (New-KsNaSeat @seatArgs) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family) @tenantArgs)
        Assert-KsInt $hit.Seat.$Prop $Value $Prop
        ($hit.Tags -contains 'BACKGROUND_SYNC') | Should -BeFalse -Because "$Name is a person at work, not an abandoned device"
        $hit.Recs.Count | Should -Be 0 -Because 'the seat has a person behind it: 050 reports nothing and a small mailbox leaves 170 nothing to say'

        $twin = Get-KsNaRun (New-KsNaSeat @seatArgs) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @() @tenantArgs)
        Assert-KsInt $twin.Seat.$Prop $Value "$Prop (stamped on the unconfirmed twin)"
        Assert-KsNaSameRun $twin $base 'the unconfirmed twin'
    }

    # THE STUDIO HOLD (owner decision 2026-10-25, ledger OQ2): the held leg keeps its case, with the held expectation. The count is on the seat and its family is confirmed, yet 050 reads no person at
    # work: every card fires exactly as for the seat with no audit data (the same cards, the same figures, confidence, tier, category and text).
    It '<Arm> arm: <Name>, though <Family> is confirmed, is HELD and takes nothing out of NO_ACTIVITY: the seat fires exactly as the seat with no audit data' -ForEach $ksNaHeldGateCases {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }
        $base = Get-KsNaRun (New-KsNaSeat -Arm $Arm) (New-KsNaTenant -NoAudit)
        $baseRec = Select-KsNaRec $base 'NO_ACTIVITY'
        $baseRec | Should -Not -BeNullOrEmpty -Because 'non-vacuity: this seat is idle on master, and 050 books its Tier-1 card'
        $baseRec.Tier | Should -Be 1
        $baseRec.Savings | Should -BeGreaterThan 0

        $hit = Get-KsNaRun (New-KsNaSeat -Arm $Arm) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family))
        Assert-KsInt $hit.Seat.$Prop $Value "$Prop (stamped on the context, held: never read)"
        (Test-AuditLogHumanUse -Ctx $hit.Seat -Tenant $hit.Tenant) | Should -BeFalse -Because 'non-vacuity: the held count is no human use, so the gate has nothing to read'
        ($hit.Tags -contains 'NO_ACTIVITY') | Should -BeTrue -Because "$Name is held (2026-10-25): the seat stays idle"
        Assert-KsNaSameRun $hit $base "$Name in a confirmed $Family family, held"
        # ... and it is the unconfirmed twin's run too: confirming copilot changes nothing for a held count
        $twin = Get-KsNaRun (New-KsNaSeat -Arm $Arm) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @())
        Assert-KsInt $twin.Seat.$Prop $Value "$Prop (stamped on the unconfirmed twin)"
        Assert-KsNaSameRun $twin $base 'the unconfirmed twin'
        Assert-KsNaSameRun $hit $twin "$Name in a confirmed $Family family, held, against its unconfirmed twin"
    }

    It 'on <SyncArm>: <Name>, though <Family> is confirmed, is HELD and leaves the sync-only seat in BACKGROUND_SYNC: the seat fires exactly as the seat with no audit data' -ForEach $ksNaHeldSyncCases {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }
        $seatArgs = @{ OdSync = $true; SignInDays = $SignIn }
        $tenantArgs = @{ InactiveSignInDays = $Inactive; AppsUnmeasured = $Unmeasured }
        $base = Get-KsNaRun (New-KsNaSeat @seatArgs) (New-KsNaTenant -NoAudit @tenantArgs)
        $sync = Select-KsNaRec $base 'BACKGROUND_SYNC'
        $sync | Should -Not -BeNullOrEmpty -Because 'non-vacuity: this seat is the abandoned-device shape on master'
        $sync.Text | Should -Match ([regex]::Escape($Lead)) -Because "non-vacuity: the seat is on $SyncArm"
        $sync.Tier | Should -Be $Tier

        $hit = Get-KsNaRun (New-KsNaSeat @seatArgs) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family) @tenantArgs)
        Assert-KsInt $hit.Seat.$Prop $Value "$Prop (stamped on the context, held: never read)"
        (Test-AuditLogHumanUse -Ctx $hit.Seat -Tenant $hit.Tenant) | Should -BeFalse -Because 'non-vacuity: the held count is no human use, so the exclusion has nothing to read'
        ($hit.Tags -contains 'BACKGROUND_SYNC') | Should -BeTrue -Because "$Name is held (2026-10-25): the seat is still the abandoned-device shape"
        Assert-KsNaSameRun $hit $base "$Name in a confirmed $Family family, held ($SyncArm)"
        # ... and it is the unconfirmed twin's run too: confirming copilot changes nothing for a held count
        $twin = Get-KsNaRun (New-KsNaSeat @seatArgs) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @() @tenantArgs)
        Assert-KsInt $twin.Seat.$Prop $Value "$Prop (stamped on the unconfirmed twin)"
        Assert-KsNaSameRun $twin $base 'the unconfirmed twin'
        Assert-KsNaSameRun $hit $twin "$Name in a confirmed $Family family, held ($SyncArm), against its unconfirmed twin"
    }

    It 'reads the audit contribution alone, not the human-use builder: connected hours on a Cloud PC (one of the builder''s other items) leave an idle seat idle, with or without the audit log' {
        $set = @{ CpcUsageHours = 5 }
        $base = Get-KsNaRun (New-KsNaSeat -Arm removal) (New-KsNaTenant -NoAudit) -ByHand $set
        (Select-KsNaRec $base 'NO_ACTIVITY') | Should -Not -BeNullOrEmpty -Because '050 does not read Cloud PC hours: they are not activity this gate counts'
        @(Get-HumanAppUseEvidence -Ctx $base.Seat -Tenant $base.Tenant).Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the builder WOULD name the hours, so a gate that read the builder would take the seat'
        $quiet = Get-KsNaRun (New-KsNaSeat -Arm removal) (New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{} } -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true) -ByHand $set
        Assert-KsNaSameRun $quiet $base 'connected Cloud PC hours beside a measured zero in the log'
    }

    It 'counts a confirmed launch from a PARTIAL read with no coverage statement: the seat leaves NO_ACTIVITY on both arms (a positive is a lower bound, and needs neither a complete read nor the switch)' {
        foreach ($arm in @('removal', 'rightsize')) {
            $base = Get-KsNaRun (New-KsNaSeat -Arm $arm) (New-KsNaTenant -NoAudit)
            (Select-KsNaRec $base 'NO_ACTIVITY') | Should -Not -BeNullOrEmpty -Because "non-vacuity: the $arm seat is idle on master"
            $hit = Get-KsNaRun (New-KsNaSeat -Arm $arm) (New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps') -Coverage $false -Partial)
            Assert-KsInt $hit.Seat.PpAppLaunches 3 'PpAppLaunches'
            $hit.Recs.Count | Should -Be 0 -Because "a launch seen in 63 of the 90 days is a person at work ($arm arm)"
        }
    }

    It 'leaves an idle seat idle while the log cannot speak for it, on both arms: <Name>' -ForEach @(
        @{ Name = 'a launch put on the context by hand while the collection is not loaded (N1)'; Case = 'unloaded' }
        @{ Name = 'a measured zero (every family confirmed, the coverage stated)'; Case = 'measured' }
        @{ Name = 'an observed zero (every family confirmed, no coverage statement)'; Case = 'observed' }
        @{ Name = 'an unreadable launch count under a confirmed family'; Case = 'unreadable' }
    ) {
        $allThree = @('powerapps', 'flow', 'copilot')
        foreach ($arm in @('removal', 'rightsize')) {
            $byHand = @{}
            switch ($Case) {
                'unloaded' {
                    $tenant = New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed $allThree -Coverage $true -Loaded $false
                    $byHand = @{ PpAppLaunches = 3 }
                }
                'measured' { $tenant = New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{} } -Confirmed $allThree -Coverage $true }
                'observed' { $tenant = New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{} } -Confirmed $allThree -Coverage $false }
                'unreadable' { $tenant = New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 'abc' } } -Confirmed $allThree -Coverage $true }
            }
            $base = Get-KsNaRun (New-KsNaSeat -Arm $arm) (New-KsNaTenant -NoAudit)
            $run = Get-KsNaRun (New-KsNaSeat -Arm $arm) $tenant -ByHand $byHand
            (Select-KsNaRec $base 'NO_ACTIVITY') | Should -Not -BeNullOrEmpty -Because "non-vacuity: the $arm seat is idle on master"
            switch ($Case) {
                'unloaded' { Assert-KsInt $run.Seat.PpAppLaunches 3 'PpAppLaunches (set by hand: an unloaded collection stamps nothing)' }
                'measured' { Assert-KsInt $run.Seat.PpAppLaunches 0 'PpAppLaunches (a measured zero is stamped, and is not use)' }
                'observed' { Assert-KsBlank $run.Seat.PpAppLaunches 'PpAppLaunches (an observed zero stamps nothing)' }
                'unreadable' { Assert-KsBlank $run.Seat.PpAppLaunches 'PpAppLaunches (an unreadable count is unread)' }
            }
            Assert-KsNaSameRun $run $base "$Name ($arm arm)"
        }
    }
}

Describe 'Task 4 -- 170 reads the audit log: the twin of 050''s gate, and the sync-only wording (R2) (the real Evaluate)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Initialize-KsNa
        $script:ksNaClosing = 'The account is in use, so this is a data-hygiene observation rather than a licensing finding.'
    }

    # Held = the metric's POSITIVE is never read (the Studio hold, owner decision 2026-10-25): the held leg keeps its case in the dedicated It below, with the held expectation.
    $ksNaLegs170 = @(
        @{ Name = 'a Power Apps launch'; Entry = 'AppLaunches'; Prop = 'PpAppLaunches'; Family = 'powerapps'; Value = 3; Phrase = '3 Power Apps launches'; Held = $false }
        @{ Name = 'a flow authoring event'; Entry = 'FlowAuthoringEvents'; Prop = 'PpFlowAuthoringEvents'; Family = 'flow'; Value = 2; Phrase = '2 flow authoring events'; Held = $false }
        @{ Name = 'an agent authoring event'; Entry = 'AgentAuthoringEvents'; Prop = 'PpAgentAuthoringEvents'; Family = 'copilot'; Value = 1; Phrase = '1 agent authoring event'; Held = $false }
        @{ Name = 'an agent interaction'; Entry = 'AgentInteractions'; Prop = 'PpAgentInteractions'; Family = 'copilot'; Value = 4; Phrase = '4 agent interactions'; Held = $true }
        @{ Name = 'a Copilot interaction'; Entry = 'CopilotInteractions'; Prop = 'CopilotInteractions'; Family = 'copilot'; Value = 5; Phrase = '5 Copilot interactions'; Held = $false }
    )
    $ksNaR2Cases = foreach ($seatKind in @('sync', 'audit-only')) {
        foreach ($leg in @($ksNaLegs170 | Where-Object { -not $_.Held })) { @{ SeatKind = $seatKind; Name = $leg.Name; Entry = $leg.Entry; Family = $leg.Family; Value = $leg.Value; Phrase = $leg.Phrase } }
    }
    $ksNaR2HeldCases = foreach ($seatKind in @('sync', 'audit-only')) {
        foreach ($leg in @($ksNaLegs170 | Where-Object { $_.Held })) { @{ SeatKind = $seatKind; Name = $leg.Name; Entry = $leg.Entry; Prop = $leg.Prop; Family = $leg.Family; Value = $leg.Value; Phrase = $leg.Phrase } }
    }

    It 'on a <SeatKind> seat with a 15 GB mailbox, <Name> in a confirmed family makes STORAGE_WARNING name it in the activity sentence and close with the standard wording, never "the only measured activity is OneDrive sync"; the unconfirmed twin is the card master writes' -ForEach $ksNaR2Cases {
        $seatArgs = @{ MailboxMB = 15360 }
        if ($SeatKind -eq 'sync') { $seatArgs['OdSync'] = $true; $seatArgs['SignInDays'] = 10 }
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }
        $base = Get-KsNaRun (New-KsNaSeat @seatArgs) (New-KsNaTenant -NoAudit)
        if ($SeatKind -eq 'sync') {
            ($base.Tags -join ',') | Should -BeExactly 'BACKGROUND_SYNC,STORAGE_WARNING' -Because 'non-vacuity: master reports this seat as an abandoned device and its storage card says the only activity is sync'
            (Select-KsNaRec $base 'STORAGE_WARNING').Text | Should -Match 'The only measured activity is OneDrive sync traffic'
        }
        else {
            ($base.Tags -join ',') | Should -BeExactly 'COLD_STORAGE,NO_ACTIVITY' -Because 'non-vacuity: master reports this seat as idle with a big mailbox'
        }

        $hit = Get-KsNaRun (New-KsNaSeat @seatArgs) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family))
        ($hit.Tags -join ',') | Should -BeExactly 'STORAGE_WARNING' -Because 'the seat is no longer idle: 050 books nothing and 170 reports the data'
        $card = Select-KsNaRec $hit 'STORAGE_WARNING'
        $counters = $(if ($SeatKind -eq 'sync') { '5 OneDrive actions; ' } else { '' })
        $card.Text | Should -Match ([regex]::Escape(" Measured activity in the report period: $counters$Phrase observed in the last 90 days. All measured workloads sit below"))
        $card.Text | Should -Not -Match 'only measured activity is OneDrive sync'
        $card.Text | Should -Match ([regex]::Escape($script:ksNaClosing))
        $card.Savings | Should -Be 0
        $card.Tier | Should -Be 2
        $card.Confidence | Should -BeExactly 'Review'

        $twin = Get-KsNaRun (New-KsNaSeat @seatArgs) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @())
        Assert-KsNaSameRun $twin $base 'the unconfirmed twin'
    }

    # THE STUDIO HOLD (owner decision 2026-10-25, ledger OQ2): the held leg keeps its case, with the held expectation. The count is on the seat and its family is confirmed, yet 170 reads no person at work:
    # the seat's cards are exactly the cards of the seat with no audit data (050's card stays, and the storage card keeps its sync-only wording where the seat is a sync-only one).
    It 'on a <SeatKind> seat with a 15 GB mailbox, <Name>, though <Family> is confirmed, is HELD: the cards are the cards of the seat with no audit data, the sync-only wording and 050''s card included' -ForEach $ksNaR2HeldCases {
        $seatArgs = @{ MailboxMB = 15360 }
        if ($SeatKind -eq 'sync') { $seatArgs['OdSync'] = $true; $seatArgs['SignInDays'] = 10 }
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }
        $base = Get-KsNaRun (New-KsNaSeat @seatArgs) (New-KsNaTenant -NoAudit)
        if ($SeatKind -eq 'sync') {
            ($base.Tags -join ',') | Should -BeExactly 'BACKGROUND_SYNC,STORAGE_WARNING' -Because 'non-vacuity: master reports this seat as an abandoned device and its storage card says the only activity is sync'
            (Select-KsNaRec $base 'STORAGE_WARNING').Text | Should -Match 'The only measured activity is OneDrive sync traffic'
        }
        else {
            ($base.Tags -join ',') | Should -BeExactly 'COLD_STORAGE,NO_ACTIVITY' -Because 'non-vacuity: master reports this seat as idle with a big mailbox'
        }

        $hit = Get-KsNaRun (New-KsNaSeat @seatArgs) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family))
        Assert-KsInt $hit.Seat.$Prop $Value "$Prop (stamped on the context, held: never read)"
        (Test-AuditLogHumanUse -Ctx $hit.Seat -Tenant $hit.Tenant) | Should -BeFalse -Because 'non-vacuity: the held count is no human use, so neither 050 nor 170 has anything to read'
        Assert-KsNaSameRun $hit $base "$Name in a confirmed $Family family, held ($SeatKind seat)"
        # ... and it is the unconfirmed twin's run too: confirming copilot changes nothing for a held count
        $twin = Get-KsNaRun (New-KsNaSeat @seatArgs) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @())
        Assert-KsInt $twin.Seat.$Prop $Value "$Prop (stamped on the unconfirmed twin)"
        Assert-KsNaSameRun $twin $base 'the unconfirmed twin'
        Assert-KsNaSameRun $hit $twin "$Name in a confirmed $Family family, held ($SeatKind seat), against its unconfirmed twin"
    }

    It 'keeps the sentence of a true sync-only seat byte for byte: the sync traffic named, the sync-only closing, no audit item' {
        $run = Get-KsNaRun (New-KsNaSeat -OdSync -SignInDays 10 -MailboxMB 15360) (New-KsNaTenant -NoAudit)
        (Select-KsNaRec $run 'STORAGE_WARNING').Text | Should -BeExactly "Significant stored data on an account with low measured activity: mailbox 15 GB. Measured activity in the report period: 5 OneDrive actions. All measured workloads sit below this tool's Low-activity thresholds (Exchange 50, Teams 20, OneDrive 10, SharePoint 10). The only measured activity is OneDrive sync traffic, which a powered-on device generates without a person -- confirming the account is genuinely in use may be worth doing before treating this as a data-hygiene question."
        # ... and with the log loaded, the coverage stated and every family confirmed but nothing seen (a measured zero), it is the same sentence
        $quiet = Get-KsNaRun (New-KsNaSeat -OdSync -SignInDays 10 -MailboxMB 15360) (New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{} } -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true)
        Assert-KsNaSameRun $quiet $run 'a measured zero'
    }

    It 'words a PARTIAL read of the family with the partial phrase, in the same activity sentence' {
        $hit = Get-KsNaRun (New-KsNaSeat -OdSync -SignInDays 10 -MailboxMB 15360) (New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps') -Partial)
        (Select-KsNaRec $hit 'STORAGE_WARNING').Text | Should -Match ([regex]::Escape(' Measured activity in the report period: 5 OneDrive actions; 3 Power Apps launches observed in the collected portions of the last 90 days. All measured workloads sit below'))
        (Select-KsNaRec $hit 'STORAGE_WARNING').Text | Should -Match ([regex]::Escape($script:ksNaClosing))
    }

    It 'names the audit item LAST, after the counters and the mail reads, and keeps the organized-meetings fallback for the counters it was written for' {
        # organized meetings are a human Teams signal no counter sees: the fallback names them, then the audit item follows
        $meetings = Get-KsNaRun (New-KsNaSeat -MailboxMB 15360 -MeetingsOrganized 6) (New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps'))
        (Select-KsNaRec $meetings 'STORAGE_WARNING').Text | Should -Match ([regex]::Escape(' Measured activity in the report period: 6 Teams meetings organized; 3 Power Apps launches observed in the last 90 days. All measured workloads sit below'))
        # a mailbox somebody reads is named before the audit item
        $reads = Get-KsNaRun (New-KsNaSeat -MailboxMB 15360) (New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{ FlowAuthoringEvents = 2 } } -Confirmed @('flow')) -ByHand @{ EmailRead = 25 }
        (Select-KsNaRec $reads 'STORAGE_WARNING').Text | Should -Match ([regex]::Escape(' Measured activity in the report period: 25 messages read; 2 flow authoring events observed in the last 90 days. All measured workloads sit below'))
        # CONTROL: the same two seats without the audit log say what master says
        (Select-KsNaRec (Get-KsNaRun (New-KsNaSeat -MailboxMB 15360 -MeetingsOrganized 6) (New-KsNaTenant -NoAudit)) 'STORAGE_WARNING').Text | Should -Match ([regex]::Escape(' Measured activity in the report period: 6 Teams meetings organized. All measured workloads sit below'))
        (Select-KsNaRec (Get-KsNaRun (New-KsNaSeat -MailboxMB 15360) (New-KsNaTenant -NoAudit) -ByHand @{ EmailRead = 25 }) 'STORAGE_WARNING').Text | Should -Match ([regex]::Escape(' Measured activity in the report period: 25 messages read. All measured workloads sit below'))
    }

    It 'names the audit contribution ALONE, never the human-use builder''s other items: a seat that also has Cloud PC hours gets only the audit item in the activity sentence' {
        $hit = Get-KsNaRun (New-KsNaSeat -MailboxMB 15360) (New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps')) -ByHand @{ CpcUsageHours = 5 }
        @(Get-HumanAppUseEvidence -Ctx $hit.Seat -Tenant $hit.Tenant).Count | Should -Be 2 -Because 'non-vacuity: the builder names the Cloud PC hours AND the audit item for this seat'
        $text = (Select-KsNaRec $hit 'STORAGE_WARNING').Text
        $text | Should -Match ([regex]::Escape(' Measured activity in the report period: 3 Power Apps launches observed in the last 90 days. All measured workloads sit below'))
        $text | Should -Not -Match 'Cloud PC'
    }

    It 'still needs the size bars: a confirmed launch on a small mailbox gets no storage card, and a big mailbox with busy counters gets none either' {
        (Get-KsNaRun (New-KsNaSeat -MailboxMB 1500) (New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps'))).Recs.Count | Should -Be 0
        $busy = Get-KsNaRun (New-KsNaSeat -MailboxMB 15360) (New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps')) -ByHand @{ EmailSend = 60; EmailReceive = 60; EmailTotal = 120; HasAnyActivity = $true }
        (Select-KsNaRec $busy 'STORAGE_WARNING') | Should -BeNullOrEmpty -Because 'the Low bars are 170''s own, and the audit term widens the activity conjunct only'
    }
}

Describe 'Task 4 -- 050''s Power Platform note is three-state: today''s two sentences while the log cannot speak, the absence stated when it can (both forms, the real Evaluate)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Initialize-KsNa
        $script:ksNaPpSkus = @('SPE_E3', 'POWERAPPS_PER_USER')
        # non-vacuity: the friendly name the literals below are written with
        (Resolve-SkuFriendlyName 'POWERAPPS_PER_USER') | Should -BeExactly 'Power Apps Premium'
    }

    $ksNaPpStates = @(
        @{ State = 'no audit keys on the tenant'; Case = 'none'; Kind = 'unread'; Window = '' }
        @{ State = 'loaded, the coverage stated, no family confirmed (the real state until 2026-10-25)'; Case = 'unconfirmed'; Kind = 'unread'; Window = '' }
        @{ State = 'the coverage stated, but only two of the three families confirmed'; Case = 'twoConfirmed'; Kind = 'unread'; Window = '' }
        @{ State = 'every family confirmed, the coverage stated, but no family returned a record'; Case = 'dead'; Kind = 'unread'; Window = '' }
        @{ State = 'every family confirmed, the coverage stated, and the launch count unreadable'; Case = 'unreadable'; Kind = 'unread'; Window = '' }
        @{ State = 'every family confirmed and the coverage stated, but the collection is not loaded'; Case = 'unloaded'; Kind = 'unread'; Window = '' }
        @{ State = 'every family confirmed, no coverage statement (an observed zero)'; Case = 'observed'; Kind = 'observed'; Window = 'in the last 90 days' }
        @{ State = 'every family confirmed, the coverage stated, but read incompletely (an observed zero)'; Case = 'partial'; Kind = 'observed'; Window = 'in the 63 of the last 90 days the audit log covered' }
        @{ State = 'every family confirmed and the coverage stated (a measured zero)'; Case = 'measured'; Kind = 'measured'; Window = 'in the last 90 days' }
    )
    $ksNaPpCases = foreach ($ppArm in @('removal', 'rightsize')) {
        foreach ($ppState in $ksNaPpStates) { @{ Arm = $ppArm; State = $ppState.State; Case = $ppState.Case; Kind = $ppState.Kind; Window = $ppState.Window } }
    }

    It '<Arm> form, <State>: the note reads as the <Kind> note, nothing else in the card moves, and the card stays at Review' -ForEach $ksNaPpCases {
        $allThree = @('powerapps', 'flow', 'copilot')
        $unreadNote = $(if ($Arm -eq 'removal') {
                ' Note: user holds Power Apps Premium -- Power Automate flows and Power Apps run server-side without generating M365 app activity. Review usage via Power Platform admin center before removing.'
            } else {
                ' Note: user holds Power Apps Premium -- Power Automate flows and Power Apps run server-side without generating M365 app activity. Review usage via Power Platform admin center before changing the license.'
            })
        $action = $(if ($Arm -eq 'removal') { 'removing' } else { 'changing the license' })
        $expected = switch ($Kind) {
            'unread' { $unreadNote }
            'observed' { ' Note: user holds Power Apps Premium -- the audit log shows no Power Apps launch, flow authoring or agent event by this account ' + $Window + ', but it may not cover every environment. Flow runs and model-driven app use are not read by this audit, so review usage in the Power Platform admin center before ' + $action + '.' }
            'measured' { ' Note: user holds Power Apps Premium -- the audit log shows no Power Apps launch, flow authoring or agent event by this account ' + $Window + '. Flow runs and model-driven app use are not read by this audit, so verify those in the Power Platform admin center if the account relies on them.' }
        }
        $quiet = @{ $script:ksUpn = @{} }
        $tenant = switch ($Case) {
            'none' { New-KsNaTenant -NoAudit }
            'unconfirmed' { New-KsNaTenant -AuditProfile $quiet -Confirmed @() -Coverage $true }
            'twoConfirmed' { New-KsNaTenant -AuditProfile $quiet -Confirmed @('powerapps', 'flow') -Coverage $true }
            'dead' { New-KsNaTenant -AuditProfile $quiet -Confirmed $allThree -Coverage $true -DeadPipeline }
            'unreadable' { New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 'abc' } } -Confirmed $allThree -Coverage $true }
            'unloaded' { New-KsNaTenant -AuditProfile $quiet -Confirmed $allThree -Coverage $true -Loaded $false }
            'observed' { New-KsNaTenant -AuditProfile $quiet -Confirmed $allThree -Coverage $false }
            'partial' { New-KsNaTenant -AuditProfile $quiet -Confirmed $allThree -Coverage $true -Partial }
            'measured' { New-KsNaTenant -AuditProfile $quiet -Confirmed $allThree -Coverage $true }
        }

        $base = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksNaPpSkus) (New-KsNaTenant -NoAudit)
        $baseRec = Select-KsNaRec $base 'NO_ACTIVITY'
        $baseRec | Should -Not -BeNullOrEmpty -Because 'non-vacuity: master books the card'
        ([regex]::Matches($baseRec.Text, [regex]::Escape($unreadNote))).Count | Should -Be 1 -Because 'non-vacuity: master''s note is in master''s card once'
        $baseRec.Confidence | Should -BeExactly 'Review'

        $run = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksNaPpSkus) $tenant
        $rec = Select-KsNaRec $run 'NO_ACTIVITY'
        $rec | Should -Not -BeNullOrEmpty -Because 'the seat is idle in every state: the note is all that changes'
        $rec.Text | Should -BeExactly $baseRec.Text.Replace($unreadNote, $expected) -Because "$State : only the Power Platform note changes"
        if ($Kind -eq 'unread') { $rec.Text | Should -BeExactly $baseRec.Text -Because "$State : the unread card is master's card, byte for byte" }
        else { $rec.Text | Should -Not -BeExactly $baseRec.Text }
        $rec.Confidence | Should -BeExactly 'Review' -Because 'the note is non-empty in every state, so the Review demotion stays (a zero from the log never raises confidence)'
        $rec.Tier | Should -Be $baseRec.Tier
        $rec.Savings | Should -Be $baseRec.Savings
        $rec.Category | Should -BeExactly $baseRec.Category
        @($rec.Metadata.Keys | Sort-Object) -join ',' | Should -BeExactly (@($baseRec.Metadata.Keys | Sort-Object) -join ',') -Because 'no hatch and no stamp is added or lost'
        if ($baseRec.Metadata.ContainsKey('NoActRightsizeSave')) { $rec.Metadata['NoActRightsizeSave'] | Should -Be $baseRec.Metadata['NoActRightsizeSave'] }
        if ($baseRec.Metadata.ContainsKey('FlaggedSkus')) { (@($rec.Metadata['FlaggedSkus']) -join ',') | Should -BeExactly (@($baseRec.Metadata['FlaggedSkus']) -join ',') }
    }

    It 'speaks only for a holder of a Power Platform licence: without one the flat removal carries no note in any state and stays High (the demotion rests on the note)' -ForEach @(
        @{ Case = 'none' }
        @{ Case = 'observed' }
        @{ Case = 'measured' }
    ) {
        $allThree = @('powerapps', 'flow', 'copilot')
        $tenant = switch ($Case) {
            'none' { New-KsNaTenant -NoAudit }
            'observed' { New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{} } -Confirmed $allThree -Coverage $false }
            'measured' { New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{} } -Confirmed $allThree -Coverage $true }
        }
        $base = Get-KsNaRun (New-KsNaSeat -Arm removal) (New-KsNaTenant -NoAudit)
        $run = Get-KsNaRun (New-KsNaSeat -Arm removal) $tenant
        (Select-KsNaRec $base 'NO_ACTIVITY').Confidence | Should -BeExactly 'High' -Because 'non-vacuity: a licence-only flat removal is High on master'
        (Select-KsNaRec $run 'NO_ACTIVITY').Text | Should -Not -Match 'user holds'
        Assert-KsNaSameRun $run $base "no Power Platform licence, $Case"
    }

    It 'never reaches the note for a holder the log shows at work: the gate takes the seat first (the clause''s Positive state is unreachable here)' -ForEach @(
        @{ Arm = 'removal' }
        @{ Arm = 'rightsize' }
    ) {
        $hit = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksNaPpSkus) (New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3; FlowAuthoringEvents = 2 } } -Confirmed @('powerapps', 'flow'))
        $hit.Recs.Count | Should -Be 0
        (Get-PowerPlatformUseClause -Ctx $hit.Seat -Tenant $hit.Tenant -Families @('powerapps', 'flow', 'copilot')).State | Should -BeExactly 'Positive' -Because 'non-vacuity: the clause does answer Positive for this seat, and 050 never builds the note'
    }
}

Describe 'Task 4 -- 100''s Copilot reclaim stands down on the audit log: the premise it asserts is the one the log contradicts (the real Evaluate of 100, alone and beside 050)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Initialize-KsNa
        # A Business Premium seat holding Copilot Business (a stack the seat sweep's grid holds), with and without Teams Premium. The add-ons are priced, so the money the cases look for exists.
        $script:ksCpSkus = @('SPB', 'MICROSOFT_365_COPILOT_FOR_BUSINESS')
        $script:ksCpTpSkus = @('SPB', 'MICROSOFT_365_COPILOT_FOR_BUSINESS', 'M365_TEAMS_PREMIUM')
        (Get-SkuMonthlyPrice 'MICROSOFT_365_COPILOT_FOR_BUSINESS') | Should -BeGreaterThan 0
        (Get-SkuMonthlyPrice 'M365_TEAMS_PREMIUM') | Should -BeGreaterThan 0
        # An account that works in its mailbox: any human activity routes 100 to its WATCHLIST branch and keeps 050 silent.
        $script:ksCpActive = @{ HasAnyActivity = $true; EmailSend = 60; EmailReceive = 40; EmailTotal = 100 }
        # ONBOARDING_WATCH is 030's card for an account inside its onboarding window and 100 reads its presence: a stub plays 030's part so that the REAL 100 still runs through Invoke-Scenarios.
        $script:ksCpWatchStub = @{
            Tag = 'ONBOARDING_WATCH'; Category = 'Onboarding'; Tier = 2; Confidence = 'Review'; Priority = 30; DependsOn = @()
            Evaluate = {
                param($ctx, $priorResults, $tenant)
                $watch = [Recommendation]::new()
                $watch.Tag = 'ONBOARDING_WATCH'; $watch.Category = 'Onboarding'; $watch.Savings = 0; $watch.Confidence = 'Review'; $watch.Tier = 2
                return $watch
            }
        }
        # Task 8a, item 1: an idle Copilot GUEST, the seat of the grid's gMbxAl* (with a mailbox) and gNoMbxAl* (with no mailbox) shapes. IsGuest, UserType and IsGuestWithLicense are
        # what the grid's `guest` trait sets; the mailbox facts are the grid's `noMbx` trait. Nothing else differs from the member seat New-KsNaSeat builds.
        function script:New-KsCpGuestSeat {
            param([ValidateSet('with a mailbox', 'with no mailbox')] [string]$Kind)
            $seat = New-KsNaSeat -Arm removal -Skus $script:ksCpSkus
            $seat.IsGuest = $true; $seat.UserType = 'Guest'; $seat.IsGuestWithLicense = $true
            if ($Kind -eq 'with no mailbox') {
                $seat.MailboxType = ''; $seat.MailboxLocation = 'None'; $seat.HasExchangeEntitlement = $false; $seat.MailboxSizeMB = $null
            }
            return $seat
        }
        # PR 3 (Task 3), the re-pointing: the confirmed count is now workload activity in 100's gate, so the idle holder the log shows at work takes the WATCHLIST card (Savings 0) where PR 2
        # asserted "no card". The helpers below say what that card is. The evidence sentence of its own (and, beside Copilot interactions, the prompt sentence) follow the lead. Owner decision
        # 2026-10-24 (ledger I3-5): the card never says "zero", whatever the audit state. The measured lead is the licence and the workloads, then "No Copilot activity recorded in the usage
        # report." as a sentence of its own, on every run and beside every kind of evidence (it no longer depends on the log); the unmeasured arm says "Copilot usage could not be measured from
        # the usage report (the Copilot usage report was unavailable)". -Measured is the arm (the usage report was downloaded) and decides the sentence that follows the evidence.
        function script:Get-KsCpWatchMiddle {
            param([string]$Phrase, [bool]$CopilotUse, [bool]$Measured = $true)
            $audit = " The audit log shows $Phrase observed in the last 90 days."
            if ($CopilotUse) { $audit += ' None of the Copilot interactions is a verified prompt.' }
            if (-not $Measured) { return " assigned; user is active in M365 workloads.$audit Copilot usage could not be measured from the usage report (the Copilot usage report was unavailable)" }
            return " assigned, and the user is active in M365 workloads. No Copilot activity recorded in the usage report.$audit Candidate for enablement/training before reclaiming."
        }
        function script:Assert-KsCpWatchCard {
            param($Rec, [string]$Phrase, [bool]$CopilotUse, [bool]$Measured = $true, [string]$What)
            $Rec | Should -Not -BeNullOrEmpty -Because "$What : the holder the log shows at work gets a card"
            $Rec.Tag | Should -BeExactly 'COPILOT_WATCHLIST' -Because $What
            $Rec.Savings | Should -Be 0 -Because "$What : the watchlist card books nothing"
            $Rec.Tier | Should -Be 2 -Because $What
            $Rec.Category | Should -BeExactly 'Copilot At Risk' -Because $What
            $Rec.Confidence | Should -BeExactly $(if ($Measured) { 'Medium' } else { 'Review' }) -Because "$What : the confidence is the arm's own, as on master"
            $Rec.Text | Should -BeLike ('M365 Copilot (Business) (*' + [WildcardPattern]::Escape((Get-KsCpWatchMiddle -Phrase $Phrase -CopilotUse $CopilotUse -Measured $Measured)) + '*') -Because "$What : the lead (with, on the measured arm, the owner's usage-report sentence), the evidence sentence of its own and (beside Copilot interactions) the prompt sentence, in this order"
            $Rec.Text | Should -Not -BeLike '*zero Copilot activity*' -Because "$What : being on the watchlist never establishes zero Copilot use, so no form of the card says it (owner decision 2026-10-24)"
            $Rec.Text | Should -Not -BeLike '*The usage report showed no Copilot activity*' -Because "$What : those are the audit-only ACTIVE card's words; the watchlist card says what the report recorded"
            if ($CopilotUse) { $Rec.Text | Should -BeLike '*None of the Copilot interactions is a verified prompt.*' -Because "$What : Copilot interactions are named, so the prompt sentence follows" }
            else { $Rec.Text | Should -Not -BeLike '*None of the Copilot interactions*' -Because "$What : no Copilot interaction is named, so no sentence about a verified prompt" }
        }
    }

    # The five counts the audit predicate reads: the profile key the stamper reads, the context property it writes, the family that confirms it and the value the fixture uses. PR 3 (Task 3)
    # adds the evidence phrase the WATCHLIST card names ("3 Power Apps launches") and whether the evidence is a Copilot interaction (CopilotUse: adds the sentence "None of the Copilot
    # interactions is a verified prompt."). The lead is the same beside every leg (owner decision 2026-10-24). No leg carries a prompt: a verified prompt makes the holder COPILOT_ACTIVE,
    # which the Intensity container pins.
    # Held = the metric's POSITIVE is never read (the Studio hold, owner decision 2026-10-25): the held leg keeps its case in the dedicated Its below, with the held expectation (100 behaves as for the
    # seat with no audit data); the other four legs cover the generic path. Agent authoring is the generic twin of the held agent interaction here (same family, no side effect on 100's cards).
    $ksCpLegs = @(
        @{ Name = 'a Power Apps launch'; Entry = 'AppLaunches'; Prop = 'PpAppLaunches'; Family = 'powerapps'; Value = 3; Phrase = '3 Power Apps launches'; CopilotUse = $false; Held = $false }
        @{ Name = 'a flow authoring event'; Entry = 'FlowAuthoringEvents'; Prop = 'PpFlowAuthoringEvents'; Family = 'flow'; Value = 2; Phrase = '2 flow authoring events'; CopilotUse = $false; Held = $false }
        @{ Name = 'an agent authoring event'; Entry = 'AgentAuthoringEvents'; Prop = 'PpAgentAuthoringEvents'; Family = 'copilot'; Value = 1; Phrase = '1 agent authoring event'; CopilotUse = $false; Held = $false }
        @{ Name = 'an agent interaction'; Entry = 'AgentInteractions'; Prop = 'PpAgentInteractions'; Family = 'copilot'; Value = 4; Phrase = '4 agent interactions'; CopilotUse = $false; Held = $true }
        @{ Name = 'a Copilot interaction'; Entry = 'CopilotInteractions'; Prop = 'CopilotInteractions'; Family = 'copilot'; Value = 5; Phrase = '5 Copilot interactions'; CopilotUse = $true; Held = $false }
    )
    $ksCpReadLegs = @($ksCpLegs | Where-Object { -not $_.Held })
    $ksCpHeldLegs = @($ksCpLegs | Where-Object { $_.Held })
    $ksCpCases = foreach ($cpArm in @('removal', 'rightsize')) {
        foreach ($leg in $ksCpReadLegs) { @{ Arm = $cpArm; Name = $leg.Name; Entry = $leg.Entry; Prop = $leg.Prop; Family = $leg.Family; Value = $leg.Value; Phrase = $leg.Phrase; CopilotUse = $leg.CopilotUse } }
    }
    $ksCpHeldCases = foreach ($cpArm in @('removal', 'rightsize')) {
        foreach ($leg in $ksCpHeldLegs) { @{ Arm = $cpArm; Name = $leg.Name; Entry = $leg.Entry; Prop = $leg.Prop; Family = $leg.Family; Value = $leg.Value } }
    }
    # Task 8a, item 1: the same legs on a GUEST, with a mailbox and with none.
    $ksCpGuestCases = foreach ($cpGuestKind in @('with a mailbox', 'with no mailbox')) {
        foreach ($leg in $ksCpReadLegs) { @{ Guest = $cpGuestKind; Name = $leg.Name; Entry = $leg.Entry; Prop = $leg.Prop; Family = $leg.Family; Value = $leg.Value; Phrase = $leg.Phrase; CopilotUse = $leg.CopilotUse } }
    }
    $ksCpHeldGuestCases = foreach ($cpGuestKind in @('with a mailbox', 'with no mailbox')) {
        foreach ($leg in $ksCpHeldLegs) { @{ Guest = $cpGuestKind; Name = $leg.Name; Entry = $leg.Entry; Prop = $leg.Prop; Family = $leg.Family; Value = $leg.Value } }
    }

    It '<Arm> arm: <Name>, once <Family> is confirmed, voids the reclaim of an idle Copilot seat -- 100 alone writes the WATCHLIST card at Savings 0 and beside 050 (which withdraws its own card) the same card and no money; the unconfirmed twin and the twin confirmed for another family are master''s cards' -ForEach $ksCpCases {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }

        # master, 100 alone: nothing claims the seat, so the reclaim books the whole add-on
        $master = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -NoAudit) -Scenarios $script:ksNaCopilotOnly
        ($master.Tags -join ',') | Should -BeExactly 'COPILOT_RECLAIM' -Because 'non-vacuity: with nothing else on the seat, 100 books the reclaim on this idle Copilot seat'
        $reclaim = Select-KsNaRec $master 'COPILOT_RECLAIM'
        $reclaim.Savings | Should -BeGreaterThan 0
        $reclaim.Confidence | Should -BeExactly 'High'
        $reclaim.Tier | Should -Be 2

        # 100 alone, the leg confirmed (PR 3, Task 3): the reclaim is void -- the confirmed count is workload activity in 100's gate -- and the one card 100 writes is the watchlist card
        $hit = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family)) -Scenarios $script:ksNaCopilotOnly
        Assert-KsInt $hit.Seat.$Prop $Value $Prop
        ($hit.Tags -contains 'COPILOT_RECLAIM') | Should -BeFalse -Because "$Name in a confirmed $Family family contradicts 'zero M365 workload activity'"
        ($hit.Tags -join ',') | Should -BeExactly 'COPILOT_WATCHLIST' -Because 'the reclaim was the only card 100 wrote for this seat; the log shows the holder at work, so the watchlist card takes its place'
        Assert-KsCpWatchCard -Rec (Select-KsNaRec $hit 'COPILOT_WATCHLIST') -Phrase $Phrase -CopilotUse $CopilotUse -What "100 alone, $Name"

        # beside 050: master has 050's whole-licence card and 100 stands down on its presence; on audit use 050 withdraws it and 100 must not take its place with the add-on's money
        $pairBase = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -NoAudit) -Scenarios $script:ksNaCopilotPair
        ($pairBase.Tags -join ',') | Should -BeExactly 'NO_ACTIVITY' -Because 'non-vacuity: on master 050 books this seat and 100 stands down on its presence'
        $pair = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family)) -Scenarios $script:ksNaCopilotPair
        Assert-KsInt $pair.Seat.$Prop $Value $Prop
        ($pair.Tags -join ',') | Should -BeExactly 'COPILOT_WATCHLIST' -Because '050 withdraws its card on the audit use and 100 writes the watchlist card, not the add-on''s money, in its place'
        Assert-KsCpWatchCard -Rec (Select-KsNaRec $pair 'COPILOT_WATCHLIST') -Phrase $Phrase -CopilotUse $CopilotUse -What "100 beside 050, $Name"
        (Select-KsNaRec $pair 'COPILOT_WATCHLIST').Text | Should -BeExactly (Select-KsNaRec $hit 'COPILOT_WATCHLIST').Text -Because 'beside 050 the card is the one 100 writes alone'
        @($pair.Recs | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0

        # the unconfirmed twin and the twin confirmed for another family are master's cards, byte for byte
        Assert-KsNaSameRun (Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @()) -Scenarios $script:ksNaCopilotOnly) $master 'the unconfirmed twin, 100 alone'
        Assert-KsNaSameRun (Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @()) -Scenarios $script:ksNaCopilotPair) $pairBase 'the unconfirmed twin, beside 050'
        $others = @('powerapps', 'flow', 'copilot') | Where-Object { $_ -ne $Family }
        Assert-KsNaSameRun (Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed $others) -Scenarios $script:ksNaCopilotOnly) $master 'a twin whose family is not the confirmed one'
    }

    # Task 8a, item 1. Owner decision 2026-10-23: the stand-down is kept for EVERY confirmed count, guests included (a confirmed count is workload activity, never Copilot use). Nothing in 100 reads
    # IsGuest and 050 never claims a guest, so on master the reclaim books the add-on of an idle guest and this stand-down is all that separates a guest the log shows at work from that card. No test
    # ran a guest through 100, so the reviewer's mutant "the stand-down skips guests" (-not ($auditHumanUse100 -and -not $ctx.IsGuest) for -not $auditHumanUse100) survived twice (RX-2, MF-A): KS-25e.
    It 'a GUEST <Guest> is no exception: <Name>, once <Family> is confirmed, voids the reclaim of an idle Copilot guest and takes the watchlist card -- master books the reclaim, and the unconfirmed twin and the twin confirmed for another family are master''s card byte for byte' -ForEach $ksCpGuestCases {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }

        # master (no audit keys at all), 100 alone: nothing claims the guest, so the reclaim books the whole add-on
        $baseSeat = New-KsCpGuestSeat -Kind $Guest
        $baseSeat.IsGuest | Should -BeTrue -Because 'non-vacuity: the seat IS a guest, which is the whole point of this row'
        $master = Get-KsNaRun $baseSeat (New-KsNaTenant -NoAudit) -Scenarios $script:ksNaCopilotOnly
        ($master.Tags -join ',') | Should -BeExactly 'COPILOT_RECLAIM' -Because 'non-vacuity: with nothing else on the seat, 100 books the reclaim on this idle Copilot guest'
        $reclaim = Select-KsNaRec $master 'COPILOT_RECLAIM'
        $reclaim.Savings | Should -BeGreaterThan 0
        $reclaim.Confidence | Should -BeExactly 'High'
        $reclaim.Tier | Should -Be 2

        # the count confirmed: the reclaim is void for the guest too (PR 3, Task 3: the confirmed count is workload activity in 100's gate, whoever the account is), and the one card
        # 100 writes for this guest is the watchlist card at Savings 0
        $hit = Get-KsNaRun (New-KsCpGuestSeat -Kind $Guest) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family)) -Scenarios $script:ksNaCopilotOnly
        $hit.Seat.IsGuest | Should -BeTrue
        Assert-KsInt $hit.Seat.$Prop $Value $Prop
        ($hit.Tags -contains 'COPILOT_RECLAIM') | Should -BeFalse -Because "$Name in a confirmed $Family family contradicts 'zero M365 workload activity' for a guest as for a member"
        ($hit.Tags -join ',') | Should -BeExactly 'COPILOT_WATCHLIST' -Because 'the reclaim was the only card 100 wrote for this guest; the log shows the guest at work, so the watchlist card takes its place'
        Assert-KsCpWatchCard -Rec (Select-KsNaRec $hit 'COPILOT_WATCHLIST') -Phrase $Phrase -CopilotUse $CopilotUse -What "100 on a guest $Guest, $Name"

        # the unconfirmed twin and the twin confirmed for another family are master's card, byte for byte
        Assert-KsNaSameRun (Get-KsNaRun (New-KsCpGuestSeat -Kind $Guest) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @()) -Scenarios $script:ksNaCopilotOnly) $master 'the unconfirmed guest twin'
        $others = @('powerapps', 'flow', 'copilot') | Where-Object { $_ -ne $Family }
        Assert-KsNaSameRun (Get-KsNaRun (New-KsCpGuestSeat -Kind $Guest) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed $others) -Scenarios $script:ksNaCopilotOnly) $master 'a guest twin whose family is not the confirmed one'
    }

    # THE STUDIO HOLD (owner decision 2026-10-25, ledger OQ2): the held leg keeps its case, with the held expectation. The count is on the seat and its family is confirmed, yet it is no workload
    # activity in 100's gate, so the reclaim is NOT void: every card is master's card, byte for byte, as for the unconfirmed twin.
    It '<Arm> arm: <Name>, though <Family> is confirmed, is HELD and does NOT void the reclaim of an idle Copilot seat -- 100 alone and beside 050 write master''s cards, byte for byte' -ForEach $ksCpHeldCases {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }

        # 100 alone: nothing claims the seat, so the reclaim books the whole add-on, held count or not
        $master = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -NoAudit) -Scenarios $script:ksNaCopilotOnly
        ($master.Tags -join ',') | Should -BeExactly 'COPILOT_RECLAIM' -Because 'non-vacuity: with nothing else on the seat, 100 books the reclaim on this idle Copilot seat'
        (Select-KsNaRec $master 'COPILOT_RECLAIM').Savings | Should -BeGreaterThan 0
        $hit = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family)) -Scenarios $script:ksNaCopilotOnly
        Assert-KsInt $hit.Seat.$Prop $Value "$Prop (stamped on the context, held: never read)"
        (Test-AuditLogHumanUse -Ctx $hit.Seat -Tenant $hit.Tenant) | Should -BeFalse -Because 'non-vacuity: the held count is no human use, so 100''s workload gate has nothing to read'
        ($hit.Tags -join ',') | Should -BeExactly 'COPILOT_RECLAIM' -Because "$Name is held (2026-10-25): it does not contradict 'zero M365 workload activity', so the reclaim stands"
        Assert-KsNaSameRun $hit $master "$Name in a confirmed $Family family, held (100 alone)"

        # beside 050: master has 050's whole-licence card and 100 stands down on its presence; 050 reads no person at work either, so the pair is master's pair
        $pairBase = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -NoAudit) -Scenarios $script:ksNaCopilotPair
        ($pairBase.Tags -join ',') | Should -BeExactly 'NO_ACTIVITY' -Because 'non-vacuity: on master 050 books this seat and 100 stands down on its presence'
        $pair = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family)) -Scenarios $script:ksNaCopilotPair
        Assert-KsNaSameRun $pair $pairBase "$Name in a confirmed $Family family, held (100 beside 050)"

        # ... and both are the unconfirmed twin's runs too: confirming copilot changes nothing for a held count
        $twinAlone = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @()) -Scenarios $script:ksNaCopilotOnly
        Assert-KsNaSameRun $twinAlone $master 'the unconfirmed twin, 100 alone'
        Assert-KsNaSameRun $hit $twinAlone "$Name in a confirmed $Family family, held, against its unconfirmed twin (100 alone)"
        $twinPair = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @()) -Scenarios $script:ksNaCopilotPair
        Assert-KsNaSameRun $twinPair $pairBase 'the unconfirmed twin, beside 050'
        Assert-KsNaSameRun $pair $twinPair "$Name in a confirmed $Family family, held, against its unconfirmed twin (100 beside 050)"
    }

    It 'a GUEST <Guest>: <Name>, though <Family> is confirmed, is HELD and does NOT void the reclaim of an idle Copilot guest -- the card is master''s card byte for byte, as for a member' -ForEach $ksCpHeldGuestCases {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }
        $baseSeat = New-KsCpGuestSeat -Kind $Guest
        $baseSeat.IsGuest | Should -BeTrue -Because 'non-vacuity: the seat IS a guest, which is the whole point of this row'
        $master = Get-KsNaRun $baseSeat (New-KsNaTenant -NoAudit) -Scenarios $script:ksNaCopilotOnly
        ($master.Tags -join ',') | Should -BeExactly 'COPILOT_RECLAIM' -Because 'non-vacuity: with nothing else on the seat, 100 books the reclaim on this idle Copilot guest'
        $hit = Get-KsNaRun (New-KsCpGuestSeat -Kind $Guest) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family)) -Scenarios $script:ksNaCopilotOnly
        $hit.Seat.IsGuest | Should -BeTrue
        Assert-KsInt $hit.Seat.$Prop $Value "$Prop (a guest's positive is kept: stamped on the context, held: never read)"
        (Test-AuditLogHumanUse -Ctx $hit.Seat -Tenant $hit.Tenant) | Should -BeFalse -Because 'non-vacuity: the held count is no human use, for a guest as for a member'
        ($hit.Tags -join ',') | Should -BeExactly 'COPILOT_RECLAIM' -Because "$Name is held (2026-10-25): the reclaim stands for a guest as for a member"
        Assert-KsNaSameRun $hit $master "$Name in a confirmed $Family family, held (guest $Guest)"
        # ... and it is the unconfirmed twin's run too: confirming copilot changes nothing for a held count
        $twin = Get-KsNaRun (New-KsCpGuestSeat -Kind $Guest) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @()) -Scenarios $script:ksNaCopilotOnly
        Assert-KsNaSameRun $twin $master 'the unconfirmed guest twin'
        Assert-KsNaSameRun $hit $twin "$Name in a confirmed $Family family, held (guest $Guest), against its unconfirmed twin"
    }

    It 'an ACTIVE seat (it reads and writes mail): <Name>, though <Family> is confirmed, is HELD -- the WATCHLIST card is the card of a seat the log says nothing about, byte for byte, with no audit sentence' -ForEach $ksCpHeldLegs {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }
        $base = Get-KsNaRun (New-KsNaSeat -Arm rightsize -Skus $script:ksCpSkus) (New-KsNaTenant -NoAudit) -ByHand $script:ksCpActive -Scenarios $script:ksNaCopilotPair
        ($base.Tags -join ',') | Should -BeExactly 'COPILOT_WATCHLIST' -Because 'non-vacuity: an active seat with no Copilot usage is 100''s training candidate, and 050 does not fire on it'
        $hit = Get-KsNaRun (New-KsNaSeat -Arm rightsize -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family)) -ByHand $script:ksCpActive -Scenarios $script:ksNaCopilotPair
        Assert-KsInt $hit.Seat.$Prop $Value "$Prop (stamped on the context, held: never read)"
        $hit.Tags | Should -Be $base.Tags
        Assert-KsNaSameRun $hit $base "$Name in a confirmed $Family family, held (active seat)"
        (Select-KsNaRec $hit 'COPILOT_WATCHLIST').Text | Should -Not -BeLike '*The audit log shows*' -Because 'a held count is named nowhere: the card carries no audit sentence'
        # ... and it is the unconfirmed twin's run too: confirming copilot changes nothing for a held count
        $twin = Get-KsNaRun (New-KsNaSeat -Arm rightsize -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @()) -ByHand $script:ksCpActive -Scenarios $script:ksNaCopilotPair
        Assert-KsNaSameRun $twin $base 'the unconfirmed twin'
        Assert-KsNaSameRun $hit $twin "$Name in a confirmed $Family family, held (active seat), against its unconfirmed twin"
    }

    It 'the reclaim''s other forms are void too, for every form asserts "no M365 workload activity", and the watchlist card of that arm takes their place: <Form>' -ForEach @(
        @{ Form = 'the Copilot usage report unavailable (Review, no figure)'; Case = 'unmeasured'; Marker = 'the Copilot usage report was unavailable this run'; Measured = $false }
        @{ Form = 'the account inside its onboarding window (Review, no figure)'; Case = 'onboarding'; Marker = 'still inside its onboarding window'; Measured = $true }
    ) {
        $auditProfile = @{ $script:ksUpn = @{ AppLaunches = 3 } }
        $scenarios = @($(if ($Case -eq 'onboarding') { @($script:ksCpWatchStub) + @($script:ksNaCopilotOnly) } else { @($script:ksNaCopilotOnly) }))
        $tenantArgs = @{ CopilotUnmeasured = ($Case -eq 'unmeasured') }
        $master = Get-KsNaRun (New-KsNaSeat -Arm rightsize -Skus $script:ksCpSkus) (New-KsNaTenant -NoAudit @tenantArgs) -Scenarios $scenarios
        $form = Select-KsNaRec $master 'COPILOT_RECLAIM'
        $form | Should -Not -BeNullOrEmpty -Because "non-vacuity: master writes the $Form card"
        $form.Text | Should -Match ([regex]::Escape($Marker))
        $form.Savings | Should -Be 0
        $form.Confidence | Should -BeExactly 'Review'

        $hit = Get-KsNaRun (New-KsNaSeat -Arm rightsize -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @('powerapps') @tenantArgs) -Scenarios $scenarios
        ($hit.Tags -contains 'COPILOT_RECLAIM') | Should -BeFalse -Because "a launch in a confirmed family contradicts the premise of the $Form card as it does the booked one"
        $copilotCards = @($hit.Recs | Where-Object { $_.Tag -ne 'ONBOARDING_WATCH' })
        $copilotCards.Count | Should -Be 1 -Because 'the stub''s card is not 100''s; 100 writes the one watchlist card for this seat'
        Assert-KsCpWatchCard -Rec $copilotCards[0] -Phrase '3 Power Apps launches' -CopilotUse $false -Measured $Measured -What "100, $Form"

        Assert-KsNaSameRun (Get-KsNaRun (New-KsNaSeat -Arm rightsize -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @() @tenantArgs) -Scenarios $scenarios) $master 'the unconfirmed twin'
    }

    It 'stands down on a POSITIVE only: <Name> leaves the reclaim exactly as master writes it' -ForEach @(
        @{ Name = 'a measured zero (every family confirmed, the coverage stated)'; Case = 'measured' }
        @{ Name = 'an observed zero (every family confirmed, no coverage statement)'; Case = 'observed' }
        @{ Name = 'an unreadable launch count under a confirmed family'; Case = 'unreadable' }
        @{ Name = 'a launch put on the context by hand while the collection is not loaded (N1)'; Case = 'unloaded' }
    ) {
        $allThree = @('powerapps', 'flow', 'copilot')
        $byHand = @{}
        $tenant = switch ($Case) {
            'measured' { New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{} } -Confirmed $allThree -Coverage $true }
            'observed' { New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{} } -Confirmed $allThree -Coverage $false }
            'unreadable' { New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 'abc' } } -Confirmed $allThree -Coverage $true }
            'unloaded' {
                $byHand = @{ PpAppLaunches = 3 }
                New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed $allThree -Coverage $true -Loaded $false
            }
        }
        $master = Get-KsNaRun (New-KsNaSeat -Arm removal -Skus $script:ksCpSkus) (New-KsNaTenant -NoAudit) -Scenarios $script:ksNaCopilotOnly
        (Select-KsNaRec $master 'COPILOT_RECLAIM') | Should -Not -BeNullOrEmpty -Because 'non-vacuity: master books the reclaim on this idle Copilot seat'
        $run = Get-KsNaRun (New-KsNaSeat -Arm removal -Skus $script:ksCpSkus) $tenant -ByHand $byHand -Scenarios $script:ksNaCopilotOnly
        (Select-KsNaRec $run 'COPILOT_RECLAIM') | Should -Not -BeNullOrEmpty -Because "$Name is no use: only a positive count stands the reclaim down"
        Assert-KsNaSameRun $run $master $Name
    }

    It 'an ACTIVE seat (it reads and writes mail) gets the WATCHLIST card of a seat the log says nothing about (the owner''s wording) with the audit sentence added after the usage-report sentence when <Name> is confirmed: the stand-down is no gate on the pipeline, and the card is otherwise that card' -ForEach $ksCpReadLegs {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }
        $base = Get-KsNaRun (New-KsNaSeat -Arm rightsize -Skus $script:ksCpSkus) (New-KsNaTenant -NoAudit) -ByHand $script:ksCpActive -Scenarios $script:ksNaCopilotPair
        ($base.Tags -join ',') | Should -BeExactly 'COPILOT_WATCHLIST' -Because 'non-vacuity: an active seat with no Copilot usage is 100''s training candidate, and 050 does not fire on it'
        $hit = Get-KsNaRun (New-KsNaSeat -Arm rightsize -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family)) -ByHand $script:ksCpActive -Scenarios $script:ksNaCopilotPair
        Assert-KsInt $hit.Seat.$Prop $Value $Prop
        # the unaudited seat's card plus exactly the sentences the log adds, after the lead and the usage-report sentence: the lead is the owner's wording (decision 2026-10-24) beside every
        # leg, so it no longer depends on what the log holds
        $baseCard = Select-KsNaRec $base 'COPILOT_WATCHLIST'
        $hitCard = Select-KsNaRec $hit 'COPILOT_WATCHLIST'
        $baseCard.Text | Should -BeLike '*assigned, and the user is active in M365 workloads (100 emails). No Copilot activity recorded in the usage report. Candidate for enablement/training*' -Because 'non-vacuity: the owner''s lead and usage-report sentence stand on a seat the log says nothing about, and the seat''s workload detail follows the lead'
        $audit = " The audit log shows $Phrase observed in the last 90 days."
        if ($CopilotUse) { $audit += ' None of the Copilot interactions is a verified prompt.' }
        $expectedText = $baseCard.Text.Replace(' Candidate for enablement/training', "$audit Candidate for enablement/training")
        $expectedText | Should -Not -BeExactly $baseCard.Text -Because 'non-vacuity: the expected card differs from the unaudited seat''s'
        $hitCard.Text | Should -BeExactly $expectedText -Because "$Name confirmed on an active seat: the unaudited seat's card with the evidence sentence of its own after the usage-report sentence"
        $hitCard.Savings | Should -Be $baseCard.Savings
        $hitCard.Confidence | Should -BeExactly $baseCard.Confidence
        $hitCard.Tier | Should -Be $baseCard.Tier
        $hitCard.Category | Should -BeExactly $baseCard.Category
        $hit.Tags | Should -Be $base.Tags
    }

    It 'an ACTIVE seat with Teams Premium keeps master''s Teams Premium overlap card, the figure included, when <Name> is confirmed: the audit reading is not a term of the flag that card reads' -ForEach $ksCpLegs {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }
        $base = Get-KsNaRun (New-KsNaSeat -Arm rightsize -Skus $script:ksCpTpSkus) (New-KsNaTenant -NoAudit) -ByHand $script:ksCpActive -Scenarios $script:ksNaCopilotPair
        ($base.Tags -join ',') | Should -BeExactly 'AI_ADDON_OVERLAP,COPILOT_WATCHLIST' -Because 'non-vacuity: an active seat with both add-ons and no meetings organized gets the overlap card beside the watchlist'
        $overlap = Select-KsNaRec $base 'AI_ADDON_OVERLAP'
        $overlap.Savings | Should -BeGreaterThan 0
        $overlap.Confidence | Should -BeExactly 'High'
        $hit = Get-KsNaRun (New-KsNaSeat -Arm rightsize -Skus $script:ksCpTpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family)) -ByHand $script:ksCpActive -Scenarios $script:ksNaCopilotPair
        Assert-KsInt $hit.Seat.$Prop $Value $Prop
        $hit.Tags | Should -Be $base.Tags -Because 'the same two cards fire'
        # the overlap card alone, byte for byte (the watchlist card beside it is the one the previous It pins)
        $hitOverlap = [pscustomobject]@{ Recs = @(Select-KsNaRec $hit 'AI_ADDON_OVERLAP'); Tags = @('AI_ADDON_OVERLAP') }
        $baseOverlap = [pscustomobject]@{ Recs = @($overlap); Tags = @('AI_ADDON_OVERLAP') }
        Assert-KsNaSameRun $hitOverlap $baseOverlap "$Name confirmed on an active seat with Teams Premium"
    }

    It 'CONSEQUENCE of keeping the audit reading out of the absorbing-claimant flag (a design call): an idle seat with Teams Premium that the log shows at work gets the two cards an active seat gets (the overlap card and the watchlist card) and no reclaim; its unconfirmed twin is 050''s whole-licence card' {
        $auditProfile = @{ $script:ksUpn = @{ AppLaunches = 3 } }
        $active = Get-KsNaRun (New-KsNaSeat -Arm removal -Skus $script:ksCpTpSkus) (New-KsNaTenant -NoAudit) -ByHand $script:ksCpActive -Scenarios $script:ksNaCopilotPair
        $activeOverlap = Select-KsNaRec $active 'AI_ADDON_OVERLAP'
        $activeOverlap | Should -Not -BeNullOrEmpty -Because 'non-vacuity: an active seat with both add-ons gets the overlap card'

        $base = Get-KsNaRun (New-KsNaSeat -Arm removal -Skus $script:ksCpTpSkus) (New-KsNaTenant -NoAudit) -Scenarios $script:ksNaCopilotPair
        ($base.Tags -join ',') | Should -BeExactly 'NO_ACTIVITY' -Because 'non-vacuity: on master 050 books the whole licence of the idle seat and 100 stands down on its presence'

        $hit = Get-KsNaRun (New-KsNaSeat -Arm removal -Skus $script:ksCpTpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @('powerapps')) -Scenarios $script:ksNaCopilotPair
        ($hit.Tags -join ',') | Should -BeExactly 'AI_ADDON_OVERLAP,COPILOT_WATCHLIST' -Because '050 withdraws, the reclaim stands down on the audit use, the watchlist card takes the holder, and the overlap card (its premise is the meetings organized, not idleness) is the one an active seat gets'
        $overlap = Select-KsNaRec $hit 'AI_ADDON_OVERLAP'
        $overlap.Text | Should -BeExactly $activeOverlap.Text
        $overlap.Savings | Should -Be $activeOverlap.Savings
        $overlap.Confidence | Should -BeExactly 'High'
        (Select-KsNaRec $hit 'COPILOT_RECLAIM') | Should -BeNullOrEmpty
        (Select-KsNaRec $hit 'COPILOT_WATCHLIST').Savings | Should -Be 0

        $twin = Get-KsNaRun (New-KsNaSeat -Arm removal -Skus $script:ksCpTpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @()) -Scenarios $script:ksNaCopilotPair
        Assert-KsNaSameRun $twin $base 'the unconfirmed twin'
    }

    It 'the Savings-0 information cards are untouched: a Copilot add-on with no qualifying base keeps its PREREQUISITE card whether or not the log shows the account at work' {
        $skus = @('MICROSOFT_365_COPILOT_FOR_BUSINESS')
        $base = Get-KsNaRun (New-KsNaSeat -Arm removal -Skus $skus) (New-KsNaTenant -NoAudit) -Scenarios $script:ksNaCopilotOnly
        ($base.Tags -join ',') | Should -BeExactly 'COPILOT_PREREQUISITE' -Because 'non-vacuity: master writes the prerequisite card for an add-on with no base'
        $hit = Get-KsNaRun (New-KsNaSeat -Arm removal -Skus $skus) (New-KsNaTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps')) -Scenarios $script:ksNaCopilotOnly
        Assert-KsInt $hit.Seat.PpAppLaunches 3 'PpAppLaunches'
        Assert-KsNaSameRun $hit $base 'a confirmed launch beside an add-on with no base'
    }
}

Describe 'Task 5 -- 080 falls back from F1 to F3 on a confirmed Power Apps launch or flow authoring event (D2) (the real Evaluate; the confirmed seat, its unconfirmed twin and the seat with no audit data)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Initialize-KsF1
        $script:ksF1Source = [decimal](Get-SkuMonthlyPrice 'SPE_E3')
        $script:ksF1PriceF1 = [decimal](Get-SkuMonthlyPrice 'M365_F1')
        $script:ksF1PriceF3 = [decimal](Get-SkuMonthlyPrice 'SPE_F1')
        # non-vacuity: the names the literals below are written with, and F3 costs more than F1, so the fall-back moves the row down
        (Resolve-SkuFriendlyName 'M365_F1') | Should -BeExactly 'Microsoft 365 F1'
        (Resolve-SkuFriendlyName 'SPE_F1') | Should -BeExactly 'Microsoft 365 F3'
        $script:ksF1PriceF1 | Should -BeGreaterThan 0
        $script:ksF1PriceF3 | Should -BeGreaterThan $script:ksF1PriceF1
        $script:ksF1Source | Should -BeGreaterThan $script:ksF1PriceF3
        $script:ksF1FigureF1 = [math]::Round(($script:ksF1Source - $script:ksF1PriceF1) * 12, 2)
        $script:ksF1FigureF3 = [math]::Round(($script:ksF1Source - $script:ksF1PriceF3) * 12, 2)
    }

    $ksF1Legs = @(
        @{ Name = 'a Power Apps launch'; Entry = 'AppLaunches'; Prop = 'PpAppLaunches'; Family = 'powerapps'; Value = 3 }
        @{ Name = 'a flow authoring event'; Entry = 'FlowAuthoringEvents'; Prop = 'PpFlowAuthoringEvents'; Family = 'flow'; Value = 2 }
    )

    It '<Name>, once <Family> is confirmed, sends the seat to the F3 target at the F3 figure; the seat with no audit data, the unconfirmed twin and the twin confirmed for another family keep F1 and master''s text' -ForEach $ksF1Legs {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }

        # master: no audit data at all -> the F1 card, at the F1 figure
        $master = Get-KsNaRun (New-KsF1Seat) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only080
        $masterCard = Get-KsF1Card $master 'FRONTLINE'
        $masterCard.Savings | Should -Be $script:ksF1FigureF1 -Because 'non-vacuity: master books the F1 delta for this seat'
        $masterCard.Confidence | Should -BeExactly 'Medium'
        $masterCard.Text | Should -BeLike '*A downgrade to Microsoft 365 F1 (*'
        $masterCard.Text | Should -BeLike '*F1 also has NO Power Apps/Automate rights*'

        # the leg, confirmed -> the F3 target and the F3 figure
        $hit = Get-KsNaRun (New-KsF1Seat) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @($Family)) -Scenarios $script:ksF1Only080
        Assert-KsInt $hit.Seat.$Prop $Value $Prop
        $card = Get-KsF1Card $hit 'FRONTLINE'
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be $script:ksF1FigureF3
        $card.Savings | Should -BeGreaterThan 0 -Because 'the F3 saving is booked, never zeroed'
        $card.Savings | Should -BeLessThan $script:ksF1FigureF1 -Because 'the row moves DOWN by the F1/F3 price difference'
        $card.Confidence | Should -BeExactly 'Medium'
        $card.Tier | Should -Be 2
        $card.Category | Should -BeExactly $masterCard.Category
        $card.Text | Should -BeLike '*A downgrade to Microsoft 365 F3 (*'
        $card.Text | Should -Not -BeLike '*Microsoft 365 F1*'
        $card.Text | Should -Not -BeLike '*NO Power Apps/Automate rights*'
        $card.Text | Should -Not -BeLike '*audit log*' -Because 'the F3 card says nothing of the use that sent it there: those F3 rights are not proof that the use needs no premium entitlement'
        (@($card.Metadata['FlaggedSkus']) -join ',') | Should -BeExactly 'SPE_E3' -Because 'the stamp is the source suite, as on master'

        # the unconfirmed twin (the value is stamped, nothing reads it) and the twin confirmed for another family are master's card, byte for byte
        $twin = Get-KsNaRun (New-KsF1Seat) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @()) -Scenarios $script:ksF1Only080
        Assert-KsInt $twin.Seat.$Prop $Value "$Prop (stamped on the unconfirmed twin)"
        Assert-KsNaSameRun $twin $master 'the unconfirmed twin'
        $others = @('powerapps', 'flow', 'copilot') | Where-Object { $_ -ne $Family }
        Assert-KsNaSameRun (Get-KsNaRun (New-KsF1Seat) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed $others) -Scenarios $script:ksF1Only080) $master 'a twin whose family is not the confirmed one'
    }

    It 'the F3 card of a confirmed <Name> is, text and figure, the card master writes for the same seat when it READS its mail (BF-063): the existing F3 resolution, unchanged' -ForEach $ksF1Legs {
        $reads = Get-KsNaRun (New-KsF1Seat -MailReads 25) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only080
        $readsCard = Get-KsF1Card $reads 'FRONTLINE'
        $readsCard.Text | Should -BeLike '*A downgrade to Microsoft 365 F3 (*' -Because 'non-vacuity: a mail read is what sends master''s seat to F3'
        $hit = Get-KsNaRun (New-KsF1Seat) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ $Entry = $Value } } -Confirmed @($Family)) -Scenarios $script:ksF1Only080
        Assert-KsNaSameRun $hit $reads "a confirmed $Name against a mail read"
    }

    It 'a confirmed launch from a PARTIAL read, with no coverage statement, falls back too (a confirmed positive counts from a partial read)' {
        $hit = Get-KsNaRun (New-KsF1Seat) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps') -Coverage $false -Partial) -Scenarios $script:ksF1Only080
        $card = Get-KsF1Card $hit 'FRONTLINE'
        $card.Savings | Should -Be $script:ksF1FigureF3
        $card.Text | Should -BeLike '*A downgrade to Microsoft 365 F3 (*'
    }

    It 'a launch AND a flow authoring event at once are one F3 card, not two' {
        $hit = Get-KsNaRun (New-KsF1Seat) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3; FlowAuthoringEvents = 2 } } -Confirmed @('powerapps', 'flow')) -Scenarios $script:ksF1Only080
        (Get-KsF1Card $hit 'FRONTLINE').Savings | Should -Be $script:ksF1FigureF3
    }

    It 'a launch put on the context by hand while the collection is NOT loaded (N1) is no use: the card is master''s F1 card' {
        $master = Get-KsNaRun (New-KsF1Seat) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only080
        $run = Get-KsNaRun (New-KsF1Seat) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true -Loaded $false) -ByHand @{ PpAppLaunches = 3 } -Scenarios $script:ksF1Only080
        Assert-KsInt $run.Seat.PpAppLaunches 3 'PpAppLaunches (set by hand: an unloaded collection stamps nothing)'
        Assert-KsNaSameRun $run $master 'a prepopulated launch under an unloaded collection'
    }

    It 'the fall-back keeps the no-Teams variant: a Microsoft 365 E3 (no Teams) seat goes to the no-Teams F3 at that price, and its F1 card is the no-Teams F1' {
        $source = 'Microsoft_365_E3_(no_Teams)'
        $f1 = 'Microsoft_365_F1_EEA_(no_Teams)'
        $f3 = 'Microsoft_365_F3_EEA_(no_Teams)'
        foreach ($sku in @($source, $f1, $f3)) { [decimal](Get-SkuMonthlyPrice $sku) | Should -BeGreaterThan 0 -Because "non-vacuity: $sku is priced" }
        $master = Get-KsF1Card (Get-KsNaRun (New-KsF1Seat -Skus @($source)) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only080) 'FRONTLINE'
        $master.Text | Should -BeLike "*A downgrade to $(Resolve-SkuFriendlyName $f1) (*"
        $master.Savings | Should -Be ([math]::Round(([decimal](Get-SkuMonthlyPrice $source) - [decimal](Get-SkuMonthlyPrice $f1)) * 12, 2))
        $hit = Get-KsF1Card (Get-KsNaRun (New-KsF1Seat -Skus @($source)) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps')) -Scenarios $script:ksF1Only080) 'FRONTLINE'
        $hit.Text | Should -BeLike "*A downgrade to $(Resolve-SkuFriendlyName $f3) (*"
        $hit.Savings | Should -Be ([math]::Round(([decimal](Get-SkuMonthlyPrice $source) - [decimal](Get-SkuMonthlyPrice $f3)) * 12, 2))
        (@($hit.Metadata['FlaggedSkus']) -join ',') | Should -BeExactly $source
    }

    It 'the fall-back keeps the hold hedge of the F3 path: on a run whose Exchange Online data is unverified the F3 card is Review at Savings 0, with the figure kept in prose' {
        $hit = Get-KsF1Card (Get-KsNaRun (New-KsF1Seat) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps') -ExoUnverified) -Scenarios $script:ksF1Only080) 'FRONTLINE'
        $hit.Text | Should -BeLike '*A downgrade to Microsoft 365 F3 (*'
        $hit.Text | Should -BeLike '*Hold status could not be verified this run*'
        $hit.Savings | Should -Be 0
        $hit.Confidence | Should -BeExactly 'Review'
        $hit.Text | Should -BeLike '*Potential savings if confirmed:*' -Because 'a zeroed card keeps its figure in the conditional label, which never chips'
    }
}

Describe 'Task 5 -- 081 falls back from F1 to F3 on a confirmed Power Apps launch or flow authoring event (D2) in all three F1 arms (the real Evaluate)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Initialize-KsF1
        $script:ksF1Basic = @('O365_BUSINESS_ESSENTIALS')
        $script:ksF1Source = [decimal](Get-SkuMonthlyPrice 'O365_BUSINESS_ESSENTIALS')
        $script:ksF1PriceF1 = [decimal](Get-SkuMonthlyPrice 'M365_F1')
        $script:ksF1PriceF3 = [decimal](Get-SkuMonthlyPrice 'DESKLESSPACK')
        (Resolve-SkuFriendlyName 'M365_F1') | Should -BeExactly 'Microsoft 365 F1'
        (Resolve-SkuFriendlyName 'DESKLESSPACK') | Should -BeExactly 'Office 365 F3'
        $script:ksF1PriceF1 | Should -BeGreaterThan 0
        $script:ksF1PriceF3 | Should -BeGreaterThan $script:ksF1PriceF1
        $script:ksF1Source | Should -BeGreaterThan $script:ksF1PriceF3
        $script:ksF1FigureF1 = [math]::Round(($script:ksF1Source - $script:ksF1PriceF1) * 12, 2)
        $script:ksF1FigureF3 = [math]::Round(($script:ksF1Source - $script:ksF1PriceF3) * 12, 2)
    }

    $ksF1Legs = @(
        @{ Name = 'a Power Apps launch'; Entry = 'AppLaunches'; Prop = 'PpAppLaunches'; Family = 'powerapps'; Value = 3 }
        @{ Name = 'a flow authoring event'; Entry = 'FlowAuthoringEvents'; Prop = 'PpFlowAuthoringEvents'; Family = 'flow'; Value = 2 }
    )
    # The three F1 arms of 081: the booked card (Medium, the figure booked), the unverified-hold card (Review at Savings 0) and the hedge for a run whose Microsoft 365 Apps usage report was not collected.
    $ksF1Arms = foreach ($armName in @('booked', 'hold', 'hedge')) {
        foreach ($leg in $ksF1Legs) { @{ Arm = $armName; Name = $leg.Name; Entry = $leg.Entry; Prop = $leg.Prop; Family = $leg.Family; Value = $leg.Value } }
    }

    It '<Arm> arm: <Name>, once <Family> is confirmed, sends the Business Basic seat to the F3 target (Office 365 F3); the seat with no audit data, the unconfirmed twin and the twin confirmed for another family keep F1 and master''s text' -ForEach $ksF1Arms {
        $armSwitches = @{ ExoUnverified = ($Arm -eq 'hold'); AppsUnmeasured = ($Arm -eq 'hedge') }
        # Register item 35: with Exchange Online not read, F1 is named only where a full mailbox stays on the account.
        $armSkus = if ($Arm -eq 'hold') { @($script:ksF1Basic) + 'EXCHANGESTANDARD' } else { $script:ksF1Basic }
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }
        $booksMoney = ($Arm -eq 'booked')

        $master = Get-KsNaRun (New-KsF1Seat -Skus $armSkus) (New-KsF1Tenant -NoAudit @armSwitches) -Scenarios $script:ksF1Only081
        $masterCard = Get-KsF1Card $master 'FRONTLINE_DOWNGRADE'
        $masterCard.Text | Should -BeLike '*Microsoft 365 F1 (*' -Because 'non-vacuity: master offers F1 to this seat'
        $masterCard.Text | Should -BeLike '*no Power Apps or Power Automate for Microsoft 365*'
        if ($booksMoney) {
            $masterCard.Savings | Should -Be $script:ksF1FigureF1
            $masterCard.Confidence | Should -BeExactly 'Medium'
        }
        else {
            $masterCard.Savings | Should -Be 0
            $masterCard.Confidence | Should -BeExactly 'Review'
        }

        $hit = Get-KsNaRun (New-KsF1Seat -Skus $armSkus) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @($Family) @armSwitches) -Scenarios $script:ksF1Only081
        Assert-KsInt $hit.Seat.$Prop $Value $Prop
        $card = Get-KsF1Card $hit 'FRONTLINE_DOWNGRADE'
        $card.Tier | Should -Be 2
        $card.Text | Should -BeLike '*Office 365 F3 (*'
        $card.Text | Should -Not -BeLike '*Microsoft 365 F1*'
        $card.Text | Should -Not -BeLike '*Power Apps*' -Because 'the F3 arms carry no Power Platform sentence'
        $card.Text | Should -Not -BeLike '*audit log*'
        if ($booksMoney) {
            $card.Savings | Should -BeOfType ([decimal])
            $card.Savings | Should -Be $script:ksF1FigureF3
            $card.Savings | Should -BeGreaterThan 0 -Because 'the F3 saving is booked, never zeroed'
            $card.Savings | Should -BeLessThan $script:ksF1FigureF1
            $card.Confidence | Should -BeExactly 'Medium'
        }
        else {
            $card.Savings | Should -Be 0
            $card.Confidence | Should -BeExactly 'Review'
            $card.Text | Should -BeLike "*approximately $([char]0x20AC)$($script:ksF1FigureF3.ToString('N2', [cultureinfo]::InvariantCulture))/yr*" -Because 'the Review card quotes the F3 figure in prose'
        }
        (@($card.Metadata['FlaggedSkus']) -join ',') | Should -BeExactly 'O365_BUSINESS_ESSENTIALS'

        $twin = Get-KsNaRun (New-KsF1Seat -Skus $armSkus) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @() @armSwitches) -Scenarios $script:ksF1Only081
        Assert-KsInt $twin.Seat.$Prop $Value "$Prop (stamped on the unconfirmed twin)"
        Assert-KsNaSameRun $twin $master 'the unconfirmed twin'
        $others = @('powerapps', 'flow', 'copilot') | Where-Object { $_ -ne $Family }
        Assert-KsNaSameRun (Get-KsNaRun (New-KsF1Seat -Skus $armSkus) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed $others @armSwitches) -Scenarios $script:ksF1Only081) $master 'a twin whose family is not the confirmed one'
    }

    It 'the F3 card of a confirmed launch is, text and figure, the card master writes for the same seat when it READS its mail (BF-063), on every arm: <Arm>' -ForEach @(@{ Arm = 'booked' }, @{ Arm = 'hold' }, @{ Arm = 'hedge' }) {
        $armSwitches = @{ ExoUnverified = ($Arm -eq 'hold'); AppsUnmeasured = ($Arm -eq 'hedge') }
        $reads = Get-KsNaRun (New-KsF1Seat -Skus $script:ksF1Basic -MailReads 25) (New-KsF1Tenant -NoAudit @armSwitches) -Scenarios $script:ksF1Only081
        (Get-KsF1Card $reads 'FRONTLINE_DOWNGRADE').Text | Should -BeLike '*Office 365 F3 (*' -Because 'non-vacuity: a mail read is what sends master''s seat to F3'
        $hit = Get-KsNaRun (New-KsF1Seat -Skus $script:ksF1Basic) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps') @armSwitches) -Scenarios $script:ksF1Only081
        Assert-KsNaSameRun $hit $reads "a confirmed launch against a mail read, $Arm arm"
    }

    It 'a launch put on the context by hand while the collection is NOT loaded (N1) is no use: the card is master''s F1 card' {
        $master = Get-KsNaRun (New-KsF1Seat -Skus $script:ksF1Basic) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only081
        $run = Get-KsNaRun (New-KsF1Seat -Skus $script:ksF1Basic) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true -Loaded $false) -ByHand @{ PpAppLaunches = 3 } -Scenarios $script:ksF1Only081
        Assert-KsInt $run.Seat.PpAppLaunches 3 'PpAppLaunches (set by hand: an unloaded collection stamps nothing)'
        Assert-KsNaSameRun $run $master 'a prepopulated launch under an unloaded collection'
    }

    It 'the fall-back goes through the file''s own F3 resolution: a Business Basic (no Teams) seat, whose no-Teams F3 costs MORE than the source, gets NO card on a confirmed launch -- exactly as it gets none for a mail read -- where its F1 card books on master' {
        $source = @('Microsoft_365_Business_Basic_EEA_(no_Teams)')
        $f1 = 'Microsoft_365_F1_EEA_(no_Teams)'
        $f3 = 'Microsoft_365_F3_EEA_(no_Teams)'
        [decimal](Get-SkuMonthlyPrice $f3) | Should -BeGreaterThan ([decimal](Get-SkuMonthlyPrice $source[0])) -Because 'non-vacuity: this F3 price inverts against its source'
        $master = Get-KsF1Card (Get-KsNaRun (New-KsF1Seat -Skus $source) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only081) 'FRONTLINE_DOWNGRADE'
        $master.Text | Should -BeLike "*$(Resolve-SkuFriendlyName $f1) (*"
        $master.Savings | Should -Be ([math]::Round(([decimal](Get-SkuMonthlyPrice $source[0]) - [decimal](Get-SkuMonthlyPrice $f1)) * 12, 2))
        $reads = Get-KsNaRun (New-KsF1Seat -Skus $source -MailReads 25) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only081
        $reads.Recs.Count | Should -Be 0 -Because 'a mail read already ends in the silent price guard for this source'
        $hit = Get-KsNaRun (New-KsF1Seat -Skus $source) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps')) -Scenarios $script:ksF1Only081
        $hit.Recs.Count | Should -Be 0 -Because 'the F3 target is resolved as it is for a mail read, and this price guard is silent'
        $twin = Get-KsNaRun (New-KsF1Seat -Skus $source) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @()) -Scenarios $script:ksF1Only081
        Assert-KsNaSameRun $twin (Get-KsNaRun (New-KsF1Seat -Skus $source) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only081) 'the unconfirmed twin'
    }
}

Describe 'Task 5 -- 080''s F1 body note is three-state: today''s sentence while the log cannot speak, the absence stated when it can (the real Evaluate)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Initialize-KsF1
    }

    $ksF1States = @(
        @{ State = 'no audit keys on the tenant'; Case = 'none'; Kind = 'unread'; Window = '' }
        @{ State = 'loaded, the coverage stated, no family confirmed (the real state until 2026-10-25)'; Case = 'unconfirmed'; Kind = 'unread'; Window = '' }
        @{ State = 'the coverage stated, but only powerapps confirmed (the card asks two families)'; Case = 'oneConfirmed'; Kind = 'unread'; Window = '' }
        @{ State = 'every family confirmed, the coverage stated, but no family returned a record'; Case = 'dead'; Kind = 'unread'; Window = '' }
        @{ State = 'every family confirmed, the coverage stated, and the launch count unreadable'; Case = 'unreadable'; Kind = 'unread'; Window = '' }
        @{ State = 'every family confirmed and the coverage stated, but the collection is not loaded'; Case = 'unloaded'; Kind = 'unread'; Window = '' }
        @{ State = 'every family confirmed, no coverage statement (an observed zero)'; Case = 'observed'; Kind = 'observed'; Window = 'in the last 90 days' }
        @{ State = 'every family confirmed, the coverage stated, but read incompletely (an observed zero)'; Case = 'partial'; Kind = 'observed'; Window = 'in the 63 of the last 90 days the audit log covered' }
        @{ State = 'powerapps and flow confirmed (copilot is not asked), the coverage stated (a measured zero)'; Case = 'twoConfirmed'; Kind = 'measured'; Window = 'in the last 90 days' }
        @{ State = 'every family confirmed and the coverage stated (a measured zero)'; Case = 'measured'; Kind = 'measured'; Window = 'in the last 90 days' }
    )

    It '<State>: the F1 note reads as the <Kind> note, the F1 target and the figure stay, and nothing else in the card moves' -ForEach $ksF1States {
        $unreadSentence = ' F1 also has NO Power Apps/Automate rights (Power Platform usage is invisible to activity reports -- verify manually).'
        $expected = switch ($Kind) {
            'unread' { $unreadSentence }
            'observed' { " F1 also has NO Power Apps/Automate rights. The audit log shows no Power Apps launch or flow authoring by this account $Window, but it may not cover every environment, so verify Power Platform use manually." }
            'measured' { " F1 also has NO Power Apps/Automate rights. The audit log shows no Power Apps launch or flow authoring by this account $Window, so of the Power Platform checks only flow runs and model-driven app use remain to verify manually." }
        }
        $base = Get-KsNaRun (New-KsF1Seat) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only080
        $baseCard = Get-KsF1Card $base 'FRONTLINE'
        ([regex]::Matches($baseCard.Text, [regex]::Escape($unreadSentence))).Count | Should -Be 1 -Because 'non-vacuity: master''s sentence is in master''s card once'
        $baseCard.Text | Should -BeLike '*A downgrade to Microsoft 365 F1 (*'

        $run = Get-KsNaRun (New-KsF1Seat) (New-KsF1StateTenant $Case) -Scenarios $script:ksF1Only080
        $card = Get-KsF1Card $run 'FRONTLINE'
        $card.Text | Should -BeExactly $baseCard.Text.Replace($unreadSentence, $expected) -Because "$State : only the second sentence of the F1 rights note changes"
        if ($Kind -eq 'unread') { $card.Text | Should -BeExactly $baseCard.Text -Because "$State : the unread card is master's card, byte for byte" }
        else { $card.Text | Should -Not -BeExactly $baseCard.Text }
        $card.Text | Should -BeLike '*A downgrade to Microsoft 365 F1 (*' -Because "$State : a zero never changes the target"
        $card.Savings | Should -Be $baseCard.Savings
        $card.Confidence | Should -BeExactly $baseCard.Confidence
        $card.Tier | Should -Be $baseCard.Tier
        $card.Category | Should -BeExactly $baseCard.Category
        @($card.Metadata.Keys | Sort-Object) -join ',' | Should -BeExactly (@($baseCard.Metadata.Keys | Sort-Object) -join ',') -Because 'no stamp is added or lost'
        (@($card.Metadata['FlaggedSkus']) -join ',') | Should -BeExactly (@($baseCard.Metadata['FlaggedSkus']) -join ',')
    }

    It 'the clause behind every non-unread state has an absence sentence to quote (non-vacuity: the sentences above are built from it)' -ForEach @(
        @{ Case = 'observed'; Expect = 'ObservedZero' }
        @{ Case = 'partial'; Expect = 'ObservedZero' }
        @{ Case = 'twoConfirmed'; Expect = 'MeasuredZero' }
        @{ Case = 'measured'; Expect = 'MeasuredZero' }
    ) {
        $seat = New-KsF1Seat
        $tenant = New-KsF1StateTenant $Case
        Set-AuditLogContextFields -Ctx $seat -Upn $script:ksUpn -Tenant $tenant
        $clause = Get-PowerPlatformUseClause -Ctx $seat -Tenant $tenant -Families @('powerapps', 'flow')
        $clause.State | Should -BeExactly $Expect
        $clause.Absence | Should -BeLike 'the audit log shows no Power Apps launch or flow authoring by this account in the*'
    }
}

Describe 'Task 5 -- 081''s F1 callouts are three-state: today''s callout while the log cannot speak, the absence following it when it can, on all three F1 arms (the real Evaluate)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Initialize-KsF1
        $script:ksF1Basic = @('O365_BUSINESS_ESSENTIALS')
    }

    $ksF1States = @(
        @{ State = 'no audit keys on the tenant'; Case = 'none'; Kind = 'unread'; Window = '' }
        @{ State = 'loaded, the coverage stated, no family confirmed (the real state until 2026-10-25)'; Case = 'unconfirmed'; Kind = 'unread'; Window = '' }
        @{ State = 'the coverage stated, but only powerapps confirmed (the card asks two families)'; Case = 'oneConfirmed'; Kind = 'unread'; Window = '' }
        @{ State = 'every family confirmed, the coverage stated, but no family returned a record'; Case = 'dead'; Kind = 'unread'; Window = '' }
        @{ State = 'every family confirmed, the coverage stated, and the launch count unreadable'; Case = 'unreadable'; Kind = 'unread'; Window = '' }
        @{ State = 'every family confirmed and the coverage stated, but the collection is not loaded'; Case = 'unloaded'; Kind = 'unread'; Window = '' }
        @{ State = 'every family confirmed, no coverage statement (an observed zero)'; Case = 'observed'; Kind = 'observed'; Window = 'in the last 90 days' }
        @{ State = 'every family confirmed, the coverage stated, but read incompletely (an observed zero)'; Case = 'partial'; Kind = 'observed'; Window = 'in the 63 of the last 90 days the audit log covered' }
        @{ State = 'powerapps and flow confirmed (copilot is not asked), the coverage stated (a measured zero)'; Case = 'twoConfirmed'; Kind = 'measured'; Window = 'in the last 90 days' }
        @{ State = 'every family confirmed and the coverage stated (a measured zero)'; Case = 'measured'; Kind = 'measured'; Window = 'in the last 90 days' }
    )
    $ksF1CalloutCases = foreach ($armName in @('booked', 'hold', 'hedge')) {
        foreach ($stateRow in $ksF1States) { @{ Arm = $armName; State = $stateRow.State; Case = $stateRow.Case; Kind = $stateRow.Kind; Window = $stateRow.Window } }
    }

    It '<Arm> arm, <State>: the callout reads as the <Kind> callout, the absence follows it as a sentence of its own, and nothing else in the card moves' -ForEach $ksF1CalloutCases {
        # The callout of each arm in today's words, its lead (what F1 lacks) and its ending; a measured zero narrows only the part that asks the reader to confirm.
        $callout = switch ($Arm) {
            'booked' { @{ Lead = 'F1 has NO mailbox rights and no Power Apps or Power Automate for Microsoft 365'; End = 'before considering a downgrade.'; Narrow = 'the mailbox, and on flow runs or model-driven apps,' } }
            'hold' { @{ Lead = 'F1 has NO mailbox rights and no Power Apps or Power Automate for Microsoft 365'; End = 'before any change.'; Narrow = 'the mailbox, and on flow runs or model-driven apps,' } }
            'hedge' { @{ Lead = 'Microsoft 365 F1 has NO mailbox rights, view-only Office web apps, and no Power Apps or Power Automate for Microsoft 365'; End = 'before any change.'; Narrow = 'the mailbox or on editing in the Office web apps, and on flow runs or model-driven apps,' } }
        }
        $unreadCallout = " Note: $($callout.Lead) -- confirm the user does not rely on these $($callout.End)"
        $measuredCallout = " Note: $($callout.Lead) -- confirm the user does not rely on $($callout.Narrow) $($callout.End)"
        $expected = switch ($Kind) {
            'unread' { $unreadCallout }
            'observed' { "$unreadCallout The audit log shows no Power Apps launch or flow authoring by this account $Window, but it may not cover every environment." }
            'measured' { "$measuredCallout The audit log shows no Power Apps launch or flow authoring by this account $Window." }
        }
        $armSwitches = @{ ExoUnverified = ($Arm -eq 'hold'); AppsUnmeasured = ($Arm -eq 'hedge') }
        # Register item 35: with Exchange Online not read, F1 is named only where a full mailbox stays on the account.
        $armSkus = if ($Arm -eq 'hold') { @($script:ksF1Basic) + 'EXCHANGESTANDARD' } else { $script:ksF1Basic }

        $base = Get-KsNaRun (New-KsF1Seat -Skus $armSkus) (New-KsF1Tenant -NoAudit @armSwitches) -Scenarios $script:ksF1Only081
        $baseCard = Get-KsF1Card $base 'FRONTLINE_DOWNGRADE'
        ([regex]::Matches($baseCard.Text, [regex]::Escape($unreadCallout))).Count | Should -Be 1 -Because 'non-vacuity: master''s callout is in master''s card once'

        $run = Get-KsNaRun (New-KsF1Seat -Skus $armSkus) (New-KsF1StateTenant $Case @armSwitches) -Scenarios $script:ksF1Only081
        $card = Get-KsF1Card $run 'FRONTLINE_DOWNGRADE'
        $card.Text | Should -BeExactly $baseCard.Text.Replace($unreadCallout, $expected) -Because "$Arm arm, $State : only the callout and the sentence after it change"
        if ($Kind -eq 'unread') { $card.Text | Should -BeExactly $baseCard.Text -Because "$State : the unread card is master's card, byte for byte" }
        else { $card.Text | Should -Not -BeExactly $baseCard.Text }
        $card.Text | Should -BeLike '*Microsoft 365 F1 (*' -Because "$State : a zero never changes the target"
        $card.Savings | Should -Be $baseCard.Savings
        $card.Confidence | Should -BeExactly $baseCard.Confidence
        $card.Tier | Should -Be $baseCard.Tier
        $card.Category | Should -BeExactly $baseCard.Category
        @($card.Metadata.Keys | Sort-Object) -join ',' | Should -BeExactly (@($baseCard.Metadata.Keys | Sort-Object) -join ',') -Because 'no stamp is added or lost'
        (@($card.Metadata['FlaggedSkus']) -join ',') | Should -BeExactly (@($baseCard.Metadata['FlaggedSkus']) -join ',')
        if ($Arm -eq 'booked') {
            $card.Text | Should -Match 'Potential annual savings: \S+\.$' -Because 'the money sentence stays last, so the euro chip lifts it'
            if ($Kind -ne 'unread') {
                $card.Text.IndexOf('The audit log shows') | Should -BeLessThan $card.Text.IndexOf('Potential annual savings:') -Because 'the new sentence sits BEFORE the money sentence'
            }
        }
    }
}

Describe 'Task 5 -- 080 and 081 ask the state helper once, for the two families the F1 rights concern' {
    It 'each file calls Get-PowerPlatformUseClause exactly once, with -Families @(''powerapps'', ''flow'') and no other family' -ForEach @(
        @{ File = '080-FrontlinePipeline.ps1' }
        @{ File = '081-BusinessToFrontline.ps1' }
    ) {
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path (Join-Path $script:ksRoot 'scenarios') $File), [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0 -Because "$File must parse for its calls to be read"
        $calls = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Get-PowerPlatformUseClause' }, $true))
        $calls.Count | Should -Be 1 -Because "$File asks the one state helper once, for both the gate and the sentences"
        $elements = @($calls[0].CommandElements)
        $familyIndex = -1
        for ($index = 0; $index -lt $elements.Count; $index++) {
            if ($elements[$index] -is [System.Management.Automation.Language.CommandParameterAst] -and $elements[$index].ParameterName -eq 'Families') { $familyIndex = $index }
        }
        $familyIndex | Should -BeGreaterThan 0 -Because 'the call names -Families'
        ($elements[$familyIndex + 1].Extent.Text -replace '\s+', '') | Should -BeExactly "@('powerapps','flow')"
    }
}

Describe 'Task 6 -- 265 books nothing on a confirmed Power Apps launch or flow authoring event: Savings 0 at Review, Tier 2, the figure in the comparison voice, no stamp (the real Evaluate; the confirmed seat, its unconfirmed twin and the seat with no audit data)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Initialize-KsF1
        $script:ksF3Held = @('SPE_F1')
        $script:ksF3Source = [decimal](Get-SkuMonthlyPrice 'SPE_F1')
        $script:ksF3Target = [decimal](Get-SkuMonthlyPrice 'M365_F1')
        # non-vacuity: the names the literals below are written with, and F3 costs more than F1, so master books a saving that the positive withdraws
        (Resolve-SkuFriendlyName 'SPE_F1') | Should -BeExactly 'Microsoft 365 F3'
        (Resolve-SkuFriendlyName 'M365_F1') | Should -BeExactly 'Microsoft 365 F1'
        $script:ksF3Target | Should -BeGreaterThan 0
        $script:ksF3Source | Should -BeGreaterThan $script:ksF3Target
        $script:ksF3Figure = [math]::Round(($script:ksF3Source - $script:ksF3Target) * 12, 2)
        $script:ksF3Money = "$([char]0x20AC)$($script:ksF3Figure.ToString('N2', [cultureinfo]::InvariantCulture))"
        $script:ksF3Booking = "Potential annual savings: $($script:ksF3Money)"
    }

    $ksF3Legs = @(
        @{ Name = 'a Power Apps launch'; Entry = 'AppLaunches'; Prop = 'PpAppLaunches'; Family = 'powerapps'; Value = 3; Use = '3 Power Apps launches observed in the last 90 days' }
        @{ Name = 'a flow authoring event'; Entry = 'FlowAuthoringEvents'; Prop = 'PpFlowAuthoringEvents'; Family = 'flow'; Value = 2; Use = '2 flow authoring events observed in the last 90 days' }
    )

    It '<Name>, once <Family> is confirmed, books nothing -- Savings 0, Review, Tier 2, the figure in the comparison voice, no stamp; the seat with no audit data, the unconfirmed twin and the twin confirmed for another family keep master''s booked card' -ForEach $ksF3Legs {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }

        # master: no audit data at all -> the booked card, in the booking voice, stamping nothing
        $master = Get-KsNaRun (New-KsF1Seat -Skus $script:ksF3Held) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only265
        $masterCard = Get-KsF1Card $master 'F3_TO_F1'
        $masterCard.Savings | Should -Be $script:ksF3Figure -Because 'non-vacuity: master books the F3 to F1 delta for this seat'
        $masterCard.Confidence | Should -BeExactly 'Medium'
        $masterCard.Tier | Should -Be 2
        $masterCard.Text.EndsWith($script:ksF3Booking, [StringComparison]::Ordinal) | Should -BeTrue -Because 'non-vacuity: master''s card ends in the booking voice'
        $masterCard.Metadata.Count | Should -Be 0 -Because 'non-vacuity: 265 stamps nothing today (no FlaggedSkus, no hatch), so a zeroed card has nothing to withdraw'

        # the leg, confirmed -> Savings 0 at Review, the comparison voice, no stamp
        $hit = Get-KsNaRun (New-KsF1Seat -Skus $script:ksF3Held) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @($Family)) -Scenarios $script:ksF1Only265
        Assert-KsInt $hit.Seat.$Prop $Value $Prop
        $card = Get-KsF1Card $hit 'F3_TO_F1'
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be 0
        $card.Confidence | Should -BeExactly 'Review'
        $card.Tier | Should -Be 2
        $card.Category | Should -BeExactly $masterCard.Category
        $closing = Get-KsF3PositiveClosing $Use $script:ksF3Money
        $card.Text | Should -BeExactly $masterCard.Text.Replace($script:ksF3Booking, $closing) -Because 'the card is master''s card except for its closing money sentence, which the two audit-log sentences replace'
        $card.Text.EndsWith($closing, [StringComparison]::Ordinal) | Should -BeTrue
        $card.Text | Should -BeLike "*The audit log shows $Use, and F1 includes no Power Apps or Power Automate for Microsoft 365.*"
        $card.Text | Should -Not -BeLike '*Potential annual savings:*' -Because 'the booking voice at Savings 0 would be chipped into a euro badge on a EUR-0 card'
        $card.Text | Should -Not -BeLike '*A confirmed downgrade would reduce spend by*'
        $card.Text | Should -Not -BeLike '*litigation hold*'
        $card.Metadata.Count | Should -Be 0 -Because 'a zeroed card claims nothing (PR #182): the positive card carries no stamp either'
        $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse

        # the unconfirmed twin (the value is stamped, nothing reads it) and the twin confirmed for another family are master's card, byte for byte
        $twin = Get-KsNaRun (New-KsF1Seat -Skus $script:ksF3Held) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @()) -Scenarios $script:ksF1Only265
        Assert-KsInt $twin.Seat.$Prop $Value "$Prop (stamped on the unconfirmed twin)"
        Assert-KsNaSameRun $twin $master 'the unconfirmed twin'
        $others = @('powerapps', 'flow', 'copilot') | Where-Object { $_ -ne $Family }
        Assert-KsNaSameRun (Get-KsNaRun (New-KsF1Seat -Skus $script:ksF3Held) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed $others) -Scenarios $script:ksF1Only265) $master 'a twin whose family is not the confirmed one'
    }

    It 'a launch AND a flow authoring event at once are one card that names both in one sentence' {
        $hit = Get-KsNaRun (New-KsF1Seat -Skus $script:ksF3Held) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3; FlowAuthoringEvents = 2 } } -Confirmed @('powerapps', 'flow')) -Scenarios $script:ksF1Only265
        $card = Get-KsF1Card $hit 'F3_TO_F1'
        $card.Savings | Should -Be 0
        $card.Confidence | Should -BeExactly 'Review'
        $card.Text.EndsWith((Get-KsF3PositiveClosing '3 Power Apps launches and 2 flow authoring events observed in the last 90 days' $script:ksF3Money), [StringComparison]::Ordinal) | Should -BeTrue
    }

    It 'a confirmed launch from a PARTIAL read, with no coverage statement, counts and is worded with the partial form of the window' {
        $hit = Get-KsNaRun (New-KsF1Seat -Skus $script:ksF3Held) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps') -Coverage $false -Partial) -Scenarios $script:ksF1Only265
        $card = Get-KsF1Card $hit 'F3_TO_F1'
        $card.Savings | Should -Be 0
        $card.Confidence | Should -BeExactly 'Review'
        $card.Text.EndsWith((Get-KsF3PositiveClosing '3 Power Apps launches observed in the collected portions of the last 90 days' $script:ksF3Money), [StringComparison]::Ordinal) | Should -BeTrue
    }

    It 'a launch put on the context by hand while the collection is NOT loaded (N1) is no use: the card is master''s booked card' {
        $master = Get-KsNaRun (New-KsF1Seat -Skus $script:ksF3Held) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only265
        $run = Get-KsNaRun (New-KsF1Seat -Skus $script:ksF3Held) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true -Loaded $false) -ByHand @{ PpAppLaunches = 3 } -Scenarios $script:ksF1Only265
        Assert-KsInt $run.Seat.PpAppLaunches 3 'PpAppLaunches (set by hand: an unloaded collection stamps nothing)'
        Assert-KsNaSameRun $run $master 'a prepopulated launch under an unloaded collection'
    }

    It 'a CONFIRMED litigation hold keeps the hold voice beside a confirmed launch: the card is the hold card master writes, byte for byte, and the audit log is not in it (a held mailbox blocks first)' {
        $holdSeat = { $held = New-KsF1Seat -Skus $script:ksF3Held; $held.IsLitigationHold = $true; $held }
        $master = Get-KsNaRun (& $holdSeat) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only265
        $masterCard = Get-KsF1Card $master 'F3_TO_F1'
        $masterCard.Savings | Should -Be 0 -Because 'non-vacuity: the hold already zeroes master''s card'
        $masterCard.Confidence | Should -BeExactly 'Review'
        $masterCard.Text.EndsWith('the litigation hold blocks the swap until it is released.', [StringComparison]::Ordinal) | Should -BeTrue -Because 'non-vacuity: master''s card closes in the hold voice'
        $hit = Get-KsNaRun (& $holdSeat) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps')) -Scenarios $script:ksF1Only265
        Assert-KsInt $hit.Seat.PpAppLaunches 3 'PpAppLaunches'
        (Get-PowerPlatformUseClause -Ctx $hit.Seat -Tenant $hit.Tenant -Families @('powerapps', 'flow')).State | Should -BeExactly 'Positive' -Because 'non-vacuity: the clause does answer Positive for this seat'
        Assert-KsNaSameRun $hit $master 'a confirmed launch beside a confirmed hold'
        (Get-KsF1Card $hit 'F3_TO_F1').Text | Should -Not -BeLike '*audit log*'
    }

    It 'SharePoint activity beside a confirmed launch keeps the SharePoint evidence sentence, and the positive''s two sentences replace only the closing money sentence' {
        $sharePointSeat = { $shared = New-KsF1Seat -Skus $script:ksF3Held; $shared.SPTotal = 7; $shared }
        $master = Get-KsNaRun (& $sharePointSeat) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only265
        $masterCard = Get-KsF1Card $master 'F3_TO_F1'
        $masterCard.Savings | Should -Be 0 -Because 'non-vacuity: the SharePoint contradiction already zeroes master''s card'
        $reduce = "A confirmed downgrade would reduce spend by $($script:ksF3Money)/yr."
        $masterCard.Text.EndsWith($reduce, [StringComparison]::Ordinal) | Should -BeTrue -Because 'non-vacuity: master''s card closes in the SharePoint voice'
        $masterCard.Text | Should -BeLike '*SharePoint activity in the period (7 actions) suggests the user is working with content*'
        $hit = Get-KsNaRun (& $sharePointSeat) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps')) -Scenarios $script:ksF1Only265
        $card = Get-KsF1Card $hit 'F3_TO_F1'
        $card.Savings | Should -Be 0
        $card.Confidence | Should -BeExactly 'Review'
        $card.Text | Should -BeLike '*SharePoint activity in the period (7 actions) suggests the user is working with content*'
        $card.Text | Should -BeExactly $masterCard.Text.Replace($reduce, (Get-KsF3PositiveClosing '3 Power Apps launches observed in the last 90 days' $script:ksF3Money))
        $card.Text | Should -Not -BeLike '*A confirmed downgrade would reduce spend by*'
        Assert-KsNaSameRun (Get-KsNaRun (& $sharePointSeat) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @()) -Scenarios $script:ksF1Only265) $master 'SharePoint activity beside the unconfirmed twin'
    }

    It 'the fallback "No activity detected across any workload" does not stand beside a confirmed launch, the "Other activity" list is kept, and every other state keeps master''s card' {
        $fallback = ' No activity detected across any workload in the report period.'
        $quietSeat = { $quiet = New-KsF1Seat -Skus $script:ksF3Held; $quiet.HasAnyActivity = $false; $quiet }
        $master = Get-KsNaRun (& $quietSeat) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only265
        $masterCard = Get-KsF1Card $master 'F3_TO_F1'
        $masterCard.Text.Contains($fallback) | Should -BeTrue -Because 'non-vacuity: master''s card claims no activity at all for this seat'
        $auditProfile = @{ $script:ksUpn = @{ AppLaunches = 3 } }

        $hit = Get-KsNaRun (& $quietSeat) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @('powerapps')) -Scenarios $script:ksF1Only265
        $card = Get-KsF1Card $hit 'F3_TO_F1'
        $card.Text | Should -Not -BeLike '*No activity detected*' -Because 'the card says the log shows a launch'
        $card.Text | Should -BeExactly $masterCard.Text.Replace($fallback, '').Replace($script:ksF3Booking, (Get-KsF3PositiveClosing '3 Power Apps launches observed in the last 90 days' $script:ksF3Money))

        # the unconfirmed twin, an unloaded collection and an observed zero cannot show use: master's sentence stays
        Assert-KsNaSameRun (Get-KsNaRun (& $quietSeat) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @()) -Scenarios $script:ksF1Only265) $master 'the unconfirmed twin'
        (Get-KsF1Card (Get-KsNaRun (& $quietSeat) (New-KsF1StateTenant 'observed') -Scenarios $script:ksF1Only265) 'F3_TO_F1').Text.Contains($fallback) | Should -BeTrue
        # ... and so do a MEASURED zero (both the two-family and the three-family form) and an observed zero from a PARTIAL read: a zero shows no use, so it is no contradiction of "no activity detected" (the
        # Task 6 review's N1 / RV6-2: a guard keyed on the measured zero as well drops the sentence from a quiet seat the log has just measured as quiet)
        foreach ($zeroState in @('measured', 'twoConfirmed', 'partial')) {
            $zeroCard = Get-KsF1Card (Get-KsNaRun (& $quietSeat) (New-KsF1StateTenant $zeroState) -Scenarios $script:ksF1Only265) 'F3_TO_F1'
            $zeroCard.Text.Contains($fallback) | Should -BeTrue -Because "the $zeroState state shows no use, so master's sentence stays"
            $zeroCard.Savings | Should -Be $masterCard.Savings -Because "the $zeroState state moves no money"
        }

        # an "Other activity" list is true whatever the log shows and stays
        $teamsSeat = { $chat = New-KsF1Seat -Skus $script:ksF3Held; $chat.HasAnyActivity = $false; $chat.TeamsChatMsg = 12; $chat }
        $other = Get-KsF1Card (Get-KsNaRun (& $teamsSeat) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @('powerapps')) -Scenarios $script:ksF1Only265) 'F3_TO_F1'
        $other.Text | Should -BeLike '*Other activity: 12 Teams chat messages.*'
        $other.Text | Should -Not -BeLike '*No activity detected*'
        $other.Savings | Should -Be 0
    }

    # PR 3, plan decision D1 (owner-approved 2026-10-24): a confirmed agent AUTHORING event is no longer one of the rows below. It keeps the seat off F1, so the card is not "master's card minus
    # the fallback sentence" any more but the blocked card (Savings 0 at Review, the authoring closing); that card, and the fallback sentence going from it, are pinned in
    # tests/AuditLogCopilotIntensity.Tests.ps1 (Task 4, 265). Agent and Copilot CHAT never block (owner decision 2026-10-23), so the Copilot interaction is the row that remains here as the generic
    # path: the same family and no side effect on 265's figure. Since 2026-10-25 the agent interaction is not a row here either: it is HELD (the Studio hold), so it contradicts nothing -- it keeps its
    # case in the next It, with the held expectation.
    It 'the fallback "No activity detected across any workload" is dropped beside <Name> too (any confirmed use contradicts it): master''s card without that sentence, at master''s figure, confidence, tier and category; the unconfirmed twins and a count put on the context by hand are master''s card byte for byte; a launch beside it still zeroes the card as before' -ForEach @(
        @{ Name = 'a confirmed Copilot interaction'; Entry = 'CopilotInteractions'; Prop = 'CopilotInteractions'; Value = 5 }
    ) {
        $fallback = ' No activity detected across any workload in the report period.'
        $unreadNote = " Note: F1's Office web and mobile apps are view-only (not full edit like F3), and Power Apps/Power Automate for Microsoft 365, Forms, and To Do are not included in F1 -- confirm the user does not rely on these before downgrading."
        $observedSentence = ' The audit log shows no Power Apps launch or flow authoring by this account in the last 90 days, but it may not cover every environment.'
        $quietSeat = { $quiet = New-KsF1Seat -Skus $script:ksF3Held; $quiet.HasAnyActivity = $false; $quiet }
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }
        $master = Get-KsNaRun (& $quietSeat) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only265
        $masterCard = Get-KsF1Card $master 'F3_TO_F1'
        $masterCard.Text.Contains($fallback) | Should -BeTrue -Because 'non-vacuity: master''s card claims no activity at all for this seat'
        $masterCard.Savings | Should -Be $script:ksF3Figure -Because 'non-vacuity: master books the delta'
        $masterCard.Confidence | Should -BeExactly 'Medium'

        # the copilot family confirmed alone: the log shows use but says nothing of Power Apps or flows (the clause for those two families is Unread), so ONLY the fallback sentence goes
        $hit = Get-KsNaRun (& $quietSeat) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @('copilot')) -Scenarios $script:ksF1Only265
        Assert-KsInt $hit.Seat.$Prop $Value $Prop
        (Test-AuditLogHumanUse -Ctx $hit.Seat -Tenant $hit.Tenant) | Should -BeTrue -Because 'non-vacuity: the log shows use'
        (Get-PowerPlatformUseClause -Ctx $hit.Seat -Tenant $hit.Tenant -Families @('powerapps', 'flow')).State | Should -BeExactly 'Unread' -Because 'non-vacuity: the Power Platform note keeps today''s wording'
        $card = Get-KsF1Card $hit 'F3_TO_F1'
        $card.Text | Should -Not -BeLike '*No activity detected*'
        $card.Text | Should -BeExactly $masterCard.Text.Replace($fallback, '') -Because 'the card is master''s card minus that one sentence'
        $card.Savings | Should -Be $masterCard.Savings
        $card.Confidence | Should -BeExactly $masterCard.Confidence
        $card.Tier | Should -Be $masterCard.Tier
        $card.Category | Should -BeExactly $masterCard.Category
        $card.Metadata.Count | Should -Be 0

        # every family confirmed, no coverage statement (the grid's shape): an observed zero for the two Power Platform families, so the observed sentence follows the note; the money is master's
        $obs = Get-KsF1Card (Get-KsNaRun (& $quietSeat) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @('powerapps', 'flow', 'copilot')) -Scenarios $script:ksF1Only265) 'F3_TO_F1'
        $obs.Text | Should -BeExactly $masterCard.Text.Replace($fallback, '').Replace($unreadNote, "$unreadNote$observedSentence")
        $obs.Savings | Should -Be $masterCard.Savings
        $obs.Confidence | Should -BeExactly $masterCard.Confidence
        $obs.Tier | Should -Be $masterCard.Tier

        # the unconfirmed twin (stamped, nothing confirmed) and the count on the context by hand under an unloaded collection are master's card byte for byte, the fallback included
        Assert-KsNaSameRun (Get-KsNaRun (& $quietSeat) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @()) -Scenarios $script:ksF1Only265) $master 'the unconfirmed twin'
        $unloaded = Get-KsNaRun (& $quietSeat) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true -Loaded $false) -ByHand @{ $Prop = $Value } -Scenarios $script:ksF1Only265
        Assert-KsInt $unloaded.Seat.$Prop $Value "$Prop (set by hand: an unloaded collection stamps nothing)"
        Assert-KsNaSameRun $unloaded $master 'a count by hand under an unloaded collection'

        # a launch beside it still behaves as it does without it: zeroed, at Review, the closing sentences name the launch alone (the agent and Copilot counts are not Power Platform use), no fallback
        $launchOnly = Get-KsF1Card (Get-KsNaRun (& $quietSeat) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps', 'flow', 'copilot')) -Scenarios $script:ksF1Only265) 'F3_TO_F1'
        $launchOnly.Savings | Should -Be 0 -Because 'non-vacuity: the launch alone zeroes the card'
        $both = Get-KsF1Card (Get-KsNaRun (& $quietSeat) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3; $Entry = $Value } } -Confirmed @('powerapps', 'flow', 'copilot')) -Scenarios $script:ksF1Only265) 'F3_TO_F1'
        $both.Savings | Should -Be 0
        $both.Confidence | Should -BeExactly 'Review'
        $both.Text | Should -Not -BeLike '*No activity detected*'
        $both.Text | Should -BeExactly $launchOnly.Text -Because 'the card names the launch alone, exactly as without the agent or Copilot count'
    }

    # THE STUDIO HOLD (owner decision 2026-10-25, ledger OQ2): the held agent interaction keeps its case, with the held expectation. The count is on the seat and copilot is confirmed, yet nothing reads it:
    # the quiet seat's card keeps its "No activity detected across any workload" sentence (a held count contradicts nothing) and is master's card, byte for byte, exactly as for the unconfirmed twin.
    It 'the fallback "No activity detected across any workload" STAYS beside a confirmed agent interaction: the metric is HELD, so the card is master''s card byte for byte, as for the unconfirmed twin; a launch beside it still zeroes the card as before' {
        $fallback = ' No activity detected across any workload in the report period.'
        $unreadNote = " Note: F1's Office web and mobile apps are view-only (not full edit like F3), and Power Apps/Power Automate for Microsoft 365, Forms, and To Do are not included in F1 -- confirm the user does not rely on these before downgrading."
        $observedSentence = ' The audit log shows no Power Apps launch or flow authoring by this account in the last 90 days, but it may not cover every environment.'
        $quietSeat = { $quiet = New-KsF1Seat -Skus $script:ksF3Held; $quiet.HasAnyActivity = $false; $quiet }
        $auditProfile = @{ $script:ksUpn = @{ AgentInteractions = 4 } }
        $master = Get-KsNaRun (& $quietSeat) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only265
        $masterCard = Get-KsF1Card $master 'F3_TO_F1'
        $masterCard.Text.Contains($fallback) | Should -BeTrue -Because 'non-vacuity: master''s card claims no activity at all for this seat'
        $masterCard.Savings | Should -Be $script:ksF3Figure -Because 'non-vacuity: master books the delta'
        $masterCard.Confidence | Should -BeExactly 'Medium'

        # the copilot family confirmed alone: the held count is stamped and read as nothing, so the card is master's card, fallback sentence included
        $hit = Get-KsNaRun (& $quietSeat) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @('copilot')) -Scenarios $script:ksF1Only265
        Assert-KsInt $hit.Seat.PpAgentInteractions 4 'PpAgentInteractions (stamped on the context, held: never read)'
        (Test-AuditLogHumanUse -Ctx $hit.Seat -Tenant $hit.Tenant) | Should -BeFalse -Because 'non-vacuity: the held count is no human use'
        (Get-PowerPlatformUseClause -Ctx $hit.Seat -Tenant $hit.Tenant -Families @('powerapps', 'flow')).State | Should -BeExactly 'Unread' -Because 'the Power Platform note keeps today''s wording'
        (Get-KsF1Card $hit 'F3_TO_F1').Text.Contains($fallback) | Should -BeTrue -Because 'a held count contradicts nothing: the sentence stays'
        Assert-KsNaSameRun $hit $master 'a confirmed agent interaction, held'

        # every family confirmed, no coverage statement (the grid's shape): the observed zero for the two Power Platform families follows the note, and the held count changes nothing else
        $obs = Get-KsF1Card (Get-KsNaRun (& $quietSeat) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @('powerapps', 'flow', 'copilot')) -Scenarios $script:ksF1Only265) 'F3_TO_F1'
        $obs.Text | Should -BeExactly $masterCard.Text.Replace($unreadNote, "$unreadNote$observedSentence") -Because 'the fallback sentence stays; only the observed sentence is added'
        $obs.Savings | Should -Be $masterCard.Savings
        $obs.Confidence | Should -BeExactly $masterCard.Confidence

        # the unconfirmed twin is master's card byte for byte, as the held seat is
        Assert-KsNaSameRun (Get-KsNaRun (& $quietSeat) (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @()) -Scenarios $script:ksF1Only265) $master 'the unconfirmed twin'

        # a launch beside it still behaves as it does without it: zeroed, at Review, the closing sentences name the launch alone, no fallback
        $launchOnly = Get-KsF1Card (Get-KsNaRun (& $quietSeat) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps', 'flow', 'copilot')) -Scenarios $script:ksF1Only265) 'F3_TO_F1'
        $launchOnly.Savings | Should -Be 0 -Because 'non-vacuity: the launch alone zeroes the card'
        $both = Get-KsF1Card (Get-KsNaRun (& $quietSeat) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3; AgentInteractions = 4 } } -Confirmed @('powerapps', 'flow', 'copilot')) -Scenarios $script:ksF1Only265) 'F3_TO_F1'
        $both.Savings | Should -Be 0
        $both.Confidence | Should -BeExactly 'Review'
        $both.Text | Should -BeExactly $launchOnly.Text -Because 'the card names the launch alone, exactly as without the held agent interaction'
    }

    It 'the no-Teams F3 keeps its own target and figure: the comparison sentence quotes the delta against the no-Teams F1' {
        $source = @('Microsoft_365_F3_EEA_(no_Teams)')
        $f1 = 'Microsoft_365_F1_EEA_(no_Teams)'
        foreach ($sku in @($source[0], $f1)) { [decimal](Get-SkuMonthlyPrice $sku) | Should -BeGreaterThan 0 -Because "non-vacuity: $sku is priced" }
        $figure = [math]::Round(([decimal](Get-SkuMonthlyPrice $source[0]) - [decimal](Get-SkuMonthlyPrice $f1)) * 12, 2)
        $money = "$([char]0x20AC)$($figure.ToString('N2', [cultureinfo]::InvariantCulture))"
        $master = Get-KsF1Card (Get-KsNaRun (New-KsF1Seat -Skus $source) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only265) 'F3_TO_F1'
        $master.Savings | Should -Be $figure
        $master.Text | Should -BeLike "*$(Resolve-SkuFriendlyName $f1) provides calendar-only Exchange access*"
        $card = Get-KsF1Card (Get-KsNaRun (New-KsF1Seat -Skus $source) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps')) -Scenarios $script:ksF1Only265) 'F3_TO_F1'
        $card.Savings | Should -Be 0
        $card.Text | Should -BeLike "*$(Resolve-SkuFriendlyName $f1) provides calendar-only Exchange access*"
        $card.Text.EndsWith((Get-KsF3PositiveClosing '3 Power Apps launches observed in the last 90 days' $money), [StringComparison]::Ordinal) | Should -BeTrue
    }

    It 'an unread mailbox holds the downgrade before the audit-log legs: a confirmed launch adds nothing to the held card' {
        $master = Get-KsF1Card (Get-KsNaRun (New-KsF1Seat -Skus $script:ksF3Held) (New-KsF1Tenant -NoAudit -ExoUnverified) -Scenarios $script:ksF1Only265) 'F3_TO_F1'
        $master.Savings | Should -Be 0
        $master.Text | Should -BeLike '*hold status and mailbox use could not be checked -- confirm no hold or retention policy applies.*no saving is booked*'
        $card = Get-KsF1Card (Get-KsNaRun (New-KsF1Seat -Skus $script:ksF3Held) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps') -ExoUnverified) -Scenarios $script:ksF1Only265) 'F3_TO_F1'
        $card.Savings | Should -Be 0
        $card.Confidence | Should -BeExactly 'Review'
        $card.Text | Should -BeExactly $master.Text -Because 'the move is not proposed, so the launch has nothing to hold back'
    }

    It 'the Cloud PC blocker card is reached before the clause and does not change: a confirmed launch leaves it byte for byte' {
        $cloudPcSeat = { $cloudPc = New-KsF1Seat -Skus $script:ksF3Held; $cloudPc.SkuList = $script:ksF3Held; $cloudPc.HasCpcEnterprise = $true; $cloudPc }
        $master = Get-KsNaRun (& $cloudPcSeat) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only265
        $masterCard = Get-KsF1Card $master 'F3_TO_F1'
        $masterCard.Savings | Should -Be 0 -Because 'non-vacuity: the blocker card books nothing'
        $masterCard.Text | Should -BeLike '*acting on this downgrade would break the Cloud PC assignment*'
        $hit = Get-KsNaRun (& $cloudPcSeat) (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed @('powerapps')) -Scenarios $script:ksF1Only265
        Assert-KsNaSameRun $hit $master 'the Cloud PC blocker card beside a confirmed launch'
    }
}

Describe 'Task 6 -- 265''s note is three-state: today''s note while the log cannot speak, the absence following it when it can, on the booked card, the hold card and the SharePoint card (the real Evaluate)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Initialize-KsF1
        $script:ksF3Held = @('SPE_F1')
    }

    $ksF3States = @(
        @{ State = 'no audit keys on the tenant'; Case = 'none'; Kind = 'unread'; Window = '' }
        @{ State = 'loaded, the coverage stated, no family confirmed (the real state until 2026-10-25)'; Case = 'unconfirmed'; Kind = 'unread'; Window = '' }
        @{ State = 'the coverage stated, but only powerapps confirmed (the card asks two families)'; Case = 'oneConfirmed'; Kind = 'unread'; Window = '' }
        @{ State = 'every family confirmed, the coverage stated, but no family returned a record'; Case = 'dead'; Kind = 'unread'; Window = '' }
        @{ State = 'every family confirmed, the coverage stated, and the launch count unreadable'; Case = 'unreadable'; Kind = 'unread'; Window = '' }
        @{ State = 'every family confirmed and the coverage stated, but the collection is not loaded'; Case = 'unloaded'; Kind = 'unread'; Window = '' }
        @{ State = 'every family confirmed, no coverage statement (an observed zero)'; Case = 'observed'; Kind = 'observed'; Window = 'in the last 90 days' }
        @{ State = 'every family confirmed, the coverage stated, but read incompletely (an observed zero)'; Case = 'partial'; Kind = 'observed'; Window = 'in the 63 of the last 90 days the audit log covered' }
        @{ State = 'powerapps and flow confirmed (copilot is not asked), the coverage stated (a measured zero)'; Case = 'twoConfirmed'; Kind = 'measured'; Window = 'in the last 90 days' }
        @{ State = 'every family confirmed and the coverage stated (a measured zero)'; Case = 'measured'; Kind = 'measured'; Window = 'in the last 90 days' }
    )
    $ksF3NoteCases = foreach ($armName in @('booked', 'hold', 'sharepoint')) {
        foreach ($stateRow in $ksF3States) { @{ Arm = $armName; State = $stateRow.State; Case = $stateRow.Case; Kind = $stateRow.Kind; Window = $stateRow.Window } }
    }

    It '<Arm> card, <State>: the note reads as the <Kind> note, the absence follows it as a sentence of its own, and nothing else in the card moves' -ForEach $ksF3NoteCases {
        # master's note in today's words; a measured zero narrows only the Power Platform part of the confirmation, and keeps the rest of the question
        $unreadNote = " Note: F1's Office web and mobile apps are view-only (not full edit like F3), and Power Apps/Power Automate for Microsoft 365, Forms, and To Do are not included in F1 -- confirm the user does not rely on these before downgrading."
        $measuredNote = " Note: F1's Office web and mobile apps are view-only (not full edit like F3), and Power Apps/Power Automate for Microsoft 365, Forms, and To Do are not included in F1 -- confirm the user does not rely on editing in the Office web and mobile apps, on Forms or To Do, or on flow runs or model-driven apps, before downgrading."
        $expected = switch ($Kind) {
            'unread' { $unreadNote }
            'observed' { "$unreadNote The audit log shows no Power Apps launch or flow authoring by this account $Window, but it may not cover every environment." }
            'measured' { "$measuredNote The audit log shows no Power Apps launch or flow authoring by this account $Window." }
        }
        $armSeat = {
            $arm265 = New-KsF1Seat -Skus $script:ksF3Held
            if ($Arm -eq 'hold') { $arm265.IsLitigationHold = $true }
            if ($Arm -eq 'sharepoint') { $arm265.SPTotal = 7 }
            $arm265
        }

        $base = Get-KsNaRun (& $armSeat) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksF1Only265
        $baseCard = Get-KsF1Card $base 'F3_TO_F1'
        ([regex]::Matches($baseCard.Text, [regex]::Escape($unreadNote))).Count | Should -Be 1 -Because 'non-vacuity: master''s note is in master''s card once'
        if ($Arm -eq 'booked') { $baseCard.Savings | Should -BeGreaterThan 0 -Because 'non-vacuity: the booked card books' } else { $baseCard.Savings | Should -Be 0 -Because 'non-vacuity: the hold and SharePoint cards book nothing already' }

        $run = Get-KsNaRun (& $armSeat) (New-KsF1StateTenant $Case) -Scenarios $script:ksF1Only265
        $card = Get-KsF1Card $run 'F3_TO_F1'
        $card.Text | Should -BeExactly $baseCard.Text.Replace($unreadNote, $expected) -Because "$Arm card, $State : only the note and the sentence after it change"
        if ($Kind -eq 'unread') { $card.Text | Should -BeExactly $baseCard.Text -Because "$State : the unread card is master's card, byte for byte" }
        else { $card.Text | Should -Not -BeExactly $baseCard.Text }
        $card.Savings | Should -Be $baseCard.Savings -Because 'a zero from the log never moves the money'
        $card.Confidence | Should -BeExactly $baseCard.Confidence
        $card.Tier | Should -Be $baseCard.Tier
        $card.Category | Should -BeExactly $baseCard.Category
        $card.Metadata.Count | Should -Be 0 -Because 'no stamp is added'
        if ($Arm -eq 'booked') {
            $card.Text | Should -Match 'Potential annual savings: \S+$' -Because 'the money sentence stays last, so the euro chip lifts it'
        }
    }

    It 'the clause behind every non-unread state has an absence sentence to quote (non-vacuity: the sentences above are built from it)' -ForEach @(
        @{ Case = 'observed'; Expect = 'ObservedZero' }
        @{ Case = 'partial'; Expect = 'ObservedZero' }
        @{ Case = 'twoConfirmed'; Expect = 'MeasuredZero' }
        @{ Case = 'measured'; Expect = 'MeasuredZero' }
    ) {
        $seat = New-KsF1Seat -Skus @('SPE_F1')
        $tenant = New-KsF1StateTenant $Case
        Set-AuditLogContextFields -Ctx $seat -Upn $script:ksUpn -Tenant $tenant
        $clause = Get-PowerPlatformUseClause -Ctx $seat -Tenant $tenant -Families @('powerapps', 'flow')
        $clause.State | Should -BeExactly $Expect
        $clause.Absence | Should -BeLike 'the audit log shows no Power Apps launch or flow authoring by this account in the*'
    }
}

Describe 'Task 6 -- 265''s source asks the state helper once, for the two families the F1 rights concern, and claims no license' {
    It 'the file calls Get-PowerPlatformUseClause exactly once, with -Families @(''powerapps'', ''flow'') and no other family' {
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path (Join-Path $script:ksRoot 'scenarios') '265-F3ToF1Downgrade.ps1'), [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0 -Because '265 must parse for its calls to be read'
        $calls = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Get-PowerPlatformUseClause' }, $true))
        $calls.Count | Should -Be 1 -Because '265 asks the one state helper once, for the savings, the confidence, the note and the closing sentence'
        $elements = @($calls[0].CommandElements)
        $familyIndex = -1
        for ($index = 0; $index -lt $elements.Count; $index++) {
            if ($elements[$index] -is [System.Management.Automation.Language.CommandParameterAst] -and $elements[$index].ParameterName -eq 'Families') { $familyIndex = $index }
        }
        $familyIndex | Should -BeGreaterThan 0 -Because 'the call names -Families'
        ($elements[$familyIndex + 1].Extent.Text -replace '\s+', '') | Should -BeExactly "@('powerapps','flow')"
    }

    It 'the file claims no license: no FlaggedSkus anywhere, and only the hold markers are written to Metadata (PR #182)' {
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path (Join-Path $script:ksRoot 'scenarios') '265-F3ToF1Downgrade.ps1'), [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0
        @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.MemberExpressionAst] }, $true) | ForEach-Object { $_.Member.Extent.Text }) |
            Should -Not -Contain 'FlaggedSkus'
        @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { $_.Value }) |
            Should -Not -Contain 'FlaggedSkus'
        # Every assignment whose left side touches Metadata, in any spelling: only an index write of a hold marker is allowed.
        $written = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -match '\.Metadata\b' }, $true) |
                ForEach-Object {
                    $left = $_.Left
                    if ($left -is [System.Management.Automation.Language.IndexExpressionAst] -and $left.Target.Extent.Text -like '*.Metadata' -and
                        $left.Index -is [System.Management.Automation.Language.StringConstantExpressionAst]) { $left.Index.Value } else { "other: $($left.Extent.Text)" }
                } | Sort-Object -Unique)
        $written | Should -Be @('ExchangeDlpBlockedSkus', 'MailboxHeldSkus', 'ReliedUponSkus', 'RemediationIneligible')
        @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
                    $node.Expression.Extent.Text -like '*.Metadata' -and $node.Member.Extent.Text -ne 'ContainsKey' }, $true)).Count |
            Should -Be 0 -Because 'a key added by method call would escape the list above'
    }
}

Describe 'Task 7 -- 125''s four Power Platform notes are three-state and built by one function: today''s note while the log cannot speak, the absence following it when it can, on the swap, increment, residual-removal, covered-outright and no-dependency cards (the real Evaluate)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Initialize-KsGuest
    }

    # THE GUEST RULE (owner decision 2026-10-25, ledger T7): no audit-log zero is read for a guest, so 125 -- which sees only guests -- gets the unread note in the four zero states. Those rows keep their
    # case, suffixed " -- guest rule 2026-10-25: unread", with Kind = 'unread' (today's note, byte for byte); MemberState is what a MEMBER's context reads on the same tenant (the control that
    # shows the guest rule, and nothing else, makes the note unread). When the rule is lifted the four rows flip back by setting Kind to MemberState's kind (observed / measured).
    $ksGuestStates = @(
        @{ State = 'no audit keys on the tenant'; Case = 'none'; Kind = 'unread'; MemberState = 'Unread'; Window = '' }
        @{ State = 'loaded, the coverage stated, no family confirmed (the real state until 2026-10-25)'; Case = 'unconfirmed'; Kind = 'unread'; MemberState = 'Unread'; Window = '' }
        @{ State = 'the coverage stated, but only powerapps confirmed (the card asks two families)'; Case = 'oneConfirmed'; Kind = 'unread'; MemberState = 'Unread'; Window = '' }
        @{ State = 'every family confirmed, the coverage stated, but no family returned a record'; Case = 'dead'; Kind = 'unread'; MemberState = 'Unread'; Window = '' }
        @{ State = 'every family confirmed, the coverage stated, and the launch count unreadable'; Case = 'unreadable'; Kind = 'unread'; MemberState = 'Unread'; Window = '' }
        @{ State = 'every family confirmed and the coverage stated, but the collection is not loaded'; Case = 'unloaded'; Kind = 'unread'; MemberState = 'Unread'; Window = '' }
        @{ State = 'every family confirmed, no coverage statement (an observed zero) -- guest rule 2026-10-25: unread'; Case = 'observed'; Kind = 'unread'; MemberState = 'ObservedZero'; Window = 'in the last 90 days' }
        @{ State = 'every family confirmed, the coverage stated, but read incompletely (an observed zero) -- guest rule 2026-10-25: unread'; Case = 'partial'; Kind = 'unread'; MemberState = 'ObservedZero'; Window = 'in the 63 of the last 90 days the audit log covered' }
        @{ State = 'powerapps and flow confirmed (copilot is not asked), the coverage stated (a measured zero) -- guest rule 2026-10-25: unread'; Case = 'twoConfirmed'; Kind = 'unread'; MemberState = 'MeasuredZero'; Window = 'in the last 90 days' }
        @{ State = 'every family confirmed and the coverage stated (a measured zero) -- guest rule 2026-10-25: unread'; Case = 'measured'; Kind = 'unread'; MemberState = 'MeasuredZero'; Window = 'in the last 90 days' }
    )
    $ksGuestNoteCases = foreach ($armName in @('swap', 'increment', 'residual', 'covered', 'nodep', 'nodepSuite')) {
        foreach ($stateRow in $ksGuestStates) { @{ Arm = $armName; State = $stateRow.State; Case = $stateRow.Case; Kind = $stateRow.Kind; MemberState = $stateRow.MemberState; Window = $stateRow.Window } }
    }

    It '<Arm> card, <State>: the note reads as the <Kind> note (a guest''s zero is never read, 2026-10-25), the absence sentence follows it only where the note is not unread, and nothing else in the card moves' -ForEach $ksGuestNoteCases {
        $unreadNote = Get-KsGuestUnreadNote $Arm
        $expected = switch ($Kind) {
            'unread' { $unreadNote }
            'observed' { "$unreadNote $(Get-KsGuestAbsence $Window), but it may not cover every environment." }
            'measured' { Get-KsGuestMeasuredNote $Arm $Window }
        }
        $base = Get-KsGuestRun $Arm (New-KsF1StateTenant 'none')
        $baseCard = Get-KsGuestCard $base
        ([regex]::Matches($baseCard.Text, [regex]::Escape($unreadNote))).Count | Should -Be 1 -Because 'non-vacuity: master''s note is in master''s card once, at the site this arm reaches'
        $baseCard.Savings | Should -BeGreaterThan 0 -Because 'non-vacuity: the card books'

        $run = Get-KsGuestRun $Arm (New-KsF1StateTenant $Case)
        $card = Get-KsGuestCard $run
        $card.Text | Should -BeExactly $baseCard.Text.Replace($unreadNote, $expected) -Because "$Arm card, $State : only the note and the sentence after it change"
        if ($Kind -eq 'unread') { $card.Text | Should -BeExactly $baseCard.Text -Because "$State : the unread card is master's card, byte for byte" }
        else { $card.Text | Should -Not -BeExactly $baseCard.Text }
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be $baseCard.Savings -Because 'a zero from the log never moves the money'
        $card.Confidence | Should -BeExactly $baseCard.Confidence -Because 'a zero from the log never moves the confidence'
        $card.Tier | Should -Be $baseCard.Tier
        $card.Category | Should -BeExactly $baseCard.Category
        (Get-KsStamp $card) | Should -BeExactly (Get-KsStamp $baseCard) -Because 'no stamp is added or lost'
        # THE GUEST RULE (2026-10-25): what the clause answers for THIS guest, and for a MEMBER on the very same tenant. The two differ in exactly the four zero states, so the unread note above is the
        # guest rule's doing and nothing else's; in the six unread states member and guest agree.
        (Get-PowerPlatformUseClause -Ctx $run.Seat -Tenant $run.Tenant -Families @('powerapps', 'flow') -Subject guest).State | Should -BeExactly 'Unread' -Because "$State : a guest's zero is never read"
        $memberTenant = New-KsF1StateTenant $Case
        $member = New-KsContext $memberTenant
        (Get-PowerPlatformUseClause -Ctx $member -Tenant $memberTenant -Families @('powerapps', 'flow') -Subject guest).State | Should -BeExactly $MemberState -Because "CONTROL: a MEMBER on this tenant ($State) reads $MemberState"
        if ($MemberState -in @('ObservedZero', 'MeasuredZero')) {
            if ($MemberState -eq 'MeasuredZero') { Assert-KsInt $member.PpAppLaunches 0 'CONTROL: the member''s launch count (the measured zero that the guest rule withholds from a guest)' }
            Assert-KsBlank $run.Seat.PpAppLaunches 'the guest''s launch count (the guest rule: the stamper writes no measured 0 for a guest)'
            Assert-KsBlank $run.Seat.PpFlowAuthoringEvents 'the guest''s flow authoring count (the guest rule)'
            # The markers of the two zero notes are absent and the unread note is present, once: the arm the state is named for is no longer reached.
            $card.Text.Contains((Get-KsGuestAbsence $Window)) | Should -BeFalse -Because "$State : the absence sentence is the marker of the observed and measured notes, and a guest's zero is never read"
            $card.Text.Contains('does not run flows or model-driven apps') | Should -BeFalse -Because "$State : the measured note's narrowed wording is not written for a guest"
            ([regex]::Matches($card.Text, [regex]::Escape($unreadNote))).Count | Should -Be 1 -Because "$State : today's unread note stands in the card once"
        }
        if ($Kind -ne 'unread') {
            $card.Text | Should -BeLike "*$(Get-KsGuestAbsence $Window)*"
            $card.Text | Should -Not -Match 'would end'
        }
    }

    It 'the cards that carry no Power Platform note (<Arm>) are master''s card, byte for byte, in every state the log can be in -- a zero or a confirmed use changes nothing on them' -ForEach @(
        @{ Arm = 'outclaimed' }
        @{ Arm = 'claimed' }
        @{ Arm = 'free' }
    ) {
        $master = Get-KsGuestRun $Arm (New-KsF1StateTenant 'none')
        $masterCard = Get-KsGuestCard $master
        $masterCard.Text | Should -Not -BeLike '*Power Platform services*' -Because 'non-vacuity: master''s card has no Power Platform note to change'
        $upn = $script:ksUpn
        $tenants = [System.Collections.Generic.List[hashtable]]::new()
        foreach ($stateName in @('unconfirmed', 'oneConfirmed', 'dead', 'unreadable', 'unloaded', 'observed', 'partial', 'twoConfirmed', 'measured')) { $tenants.Add((New-KsF1StateTenant $stateName)) }
        $tenants.Add((New-KsF1Tenant -AuditProfile @{ $upn = @{ AppLaunches = 3 } } -Confirmed @('powerapps')))
        $tenants.Add((New-KsF1Tenant -AuditProfile @{ $upn = @{ FlowAuthoringEvents = 2 } } -Confirmed @('powerapps', 'flow', 'copilot')))
        $tenants.Add((New-KsF1Tenant -AuditProfile @{ $upn = @{ AppLaunches = 3; FlowAuthoringEvents = 2 } } -Confirmed @('powerapps', 'flow', 'copilot') -Partial))
        $index = 0
        foreach ($tenant in $tenants) {
            $index++
            Assert-KsNaSameRun (Get-KsGuestRun $Arm $tenant) $master "$Arm card, audit state #$index"
        }
        $tenants.Count | Should -Be 12 -Because 'non-vacuity: twelve states were compared'
    }
}

Describe 'Task 7 -- 125 names a confirmed Power Apps launch or flow authoring event in its note, never as the license''s prerequisite, books the same figure at the same tier, and the no-dependency card drops from High to Review (the real Evaluate; the confirmed seat, its unconfirmed twin and the seat with no audit data)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Initialize-KsGuest
    }

    $ksGuestLegs = @(
        @{ Name = 'a Power Apps launch'; Entry = 'AppLaunches'; Prop = 'PpAppLaunches'; Family = 'powerapps'; Value = 3; Use = '3 Power Apps launches observed in the last 90 days' }
        @{ Name = 'a flow authoring event'; Entry = 'FlowAuthoringEvents'; Prop = 'PpFlowAuthoringEvents'; Family = 'flow'; Value = 2; Use = '2 flow authoring events observed in the last 90 days' }
    )
    $ksGuestPositiveCases = foreach ($armName in @('swap', 'increment', 'residual', 'covered', 'nodep', 'nodepSuite')) {
        foreach ($leg in ($ksGuestLegs)) { $leg + @{ Arm = $armName } }
    }

    It '<Arm> card, <Name>, once <Family> is confirmed: the note names the use and asks which license supports it, the figure and tier are master''s, only the no-dependency card''s confidence moves (High to Review); the unconfirmed twin, the twin confirmed for another family and a count put on the context by hand are master''s card' -ForEach $ksGuestPositiveCases {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }
        $noDependency = ($Arm -in @('nodep', 'nodepSuite'))
        $unreadNote = Get-KsGuestUnreadNote $Arm
        $positiveNote = Get-KsGuestPositiveNote $Use

        # master: no audit data at all
        $master = Get-KsGuestRun $Arm (New-KsF1Tenant -NoAudit)
        $masterCard = Get-KsGuestCard $master
        ([regex]::Matches($masterCard.Text, [regex]::Escape($unreadNote))).Count | Should -Be 1 -Because 'non-vacuity: master''s note is in master''s card once'
        $masterCard.Savings | Should -BeGreaterThan 0 -Because 'non-vacuity: the card books'
        $masterCard.Text | Should -Not -BeLike '*shows activity in the period*' -Because 'non-vacuity: master''s card names no activity (the seat shows none)'
        if ($Arm -eq 'nodep') { $masterCard.Confidence | Should -BeExactly 'High' -Because 'non-vacuity: master''s no-dependency card on this seat is High' } else { $masterCard.Confidence | Should -BeExactly 'Review' }

        # the leg, confirmed
        $hit = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @($Family))
        Assert-KsInt $hit.Seat.$Prop $Value $Prop
        (Get-PowerPlatformUseClause -Ctx $hit.Seat -Tenant $hit.Tenant -Families @('powerapps', 'flow') -Subject guest).State | Should -BeExactly 'Positive' -Because 'non-vacuity: the clause does answer Positive for this seat'
        $card = Get-KsGuestCard $hit
        $expectedText = $masterCard.Text.Replace($unreadNote, $positiveNote)
        if ($noDependency) {
            # the activity clause: a Positive is activity, in the same two places the Teams signal is (the clause, and the confidence)
            $anchor = 'The license may be a candidate for removal. '
            $clause = "This guest holds $($hit.Seat.LicenseFriendly) and shows activity in the period -- review what that access is used for before treating the license as removable. "
            ([regex]::Matches($expectedText, [regex]::Escape($anchor))).Count | Should -Be 1
            $expectedText = $expectedText.Replace($anchor, "$anchor$clause")
        }
        $card.Text | Should -BeExactly $expectedText -Because "$Arm card: master's card with the note replaced by the one that names the use (and, on the no-dependency card, the activity clause)"
        $card.Text | Should -BeLike "*$positiveNote*"
        $card.Text | Should -Not -Match 'would end' -Because 'no sentence claims the assignment under review is the use''s prerequisite (the audit log shows a launch, not which license authorises it)'
        $card.Text | Should -Not -BeLike '*actively use Power Platform services*'
        $card.Text | Should -Not -BeLike '*not visible in usage reports*'
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be $masterCard.Savings -Because 'the figure is master''s on every arm: a Tier-1 card is never zeroed in place'
        $card.Tier | Should -Be $masterCard.Tier
        $card.Category | Should -BeExactly $masterCard.Category
        (Get-KsStamp $card) | Should -BeExactly (Get-KsStamp $masterCard) -Because 'no stamp is added or lost'
        if ($noDependency) { $card.Confidence | Should -BeExactly 'Review' -Because 'a person the log shows at work makes the removal advice Review, not High' }
        else { $card.Confidence | Should -BeExactly $masterCard.Confidence }

        # the unconfirmed twin (the value is stamped, nothing reads it) and the twin confirmed for the OTHER families are master's card, byte for byte
        $twin = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @())
        Assert-KsInt $twin.Seat.$Prop $Value "$Prop (stamped on the unconfirmed twin)"
        Assert-KsNaSameRun $twin $master 'the unconfirmed twin'
        $others = @('powerapps', 'flow', 'copilot') | Where-Object { $_ -ne $Family }
        Assert-KsNaSameRun (Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed $others)) $master 'a twin whose family is not the confirmed one'

        # a count put on the context by hand while the collection is NOT loaded (N1) is no use
        $byHand = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true -Loaded $false) -ByHand @{ $Prop = $Value }
        Assert-KsInt $byHand.Seat.$Prop $Value "$Prop (set by hand: an unloaded collection stamps nothing)"
        Assert-KsNaSameRun $byHand $master 'a count by hand under an unloaded collection'
    }

    It '<Arm> card: a launch AND a flow authoring event at once are one note that names both; a launch beside an unconfirmed flow count names the launch alone; a launch from a PARTIAL read is worded with the partial form of the window' -ForEach @(
        @{ Arm = 'swap' }
        @{ Arm = 'covered' }
        @{ Arm = 'nodep' }
    ) {
        $unreadNote = Get-KsGuestUnreadNote $Arm
        $master = Get-KsGuestRun $Arm (New-KsF1Tenant -NoAudit)
        $masterText = (Get-KsGuestCard $master).Text
        $all3 = @('powerapps', 'flow', 'copilot')
        $bothProfile = @{ $script:ksUpn = @{ AppLaunches = 3; FlowAuthoringEvents = 2 } }
        $cases = @(
            @{ Run = (Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile $bothProfile -Confirmed $all3)); Use = '3 Power Apps launches and 2 flow authoring events observed in the last 90 days' }
            @{ Run = (Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile $bothProfile -Confirmed @('powerapps'))); Use = '3 Power Apps launches observed in the last 90 days' }
            @{ Run = (Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile $bothProfile -Confirmed @('flow'))); Use = '2 flow authoring events observed in the last 90 days' }
            @{ Run = (Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3 } } -Confirmed $all3 -Partial)); Use = '3 Power Apps launches observed in the collected portions of the last 90 days' }
        )
        foreach ($case in $cases) {
            $text = (Get-KsGuestCard $case.Run).Text
            $text.Contains((Get-KsGuestPositiveNote $case.Use)) | Should -BeTrue -Because "the note names: $($case.Use)"
            $text.Contains($unreadNote) | Should -BeFalse
            $text | Should -Not -Match 'would end'
        }
        $masterText.Contains($unreadNote) | Should -BeTrue -Because 'non-vacuity: master''s note is in master''s card'
    }

    It 'the cards that carry no Power Platform note (<Arm>) stay master''s card beside a confirmed launch, a flow event or both: nothing in them reads the log' -ForEach @(
        @{ Arm = 'outclaimed' }
        @{ Arm = 'claimed' }
        @{ Arm = 'free' }
    ) {
        $master = Get-KsGuestRun $Arm (New-KsF1Tenant -NoAudit)
        foreach ($profileEntry in @(@{ AppLaunches = 3 }, @{ FlowAuthoringEvents = 2 }, @{ AppLaunches = 3; FlowAuthoringEvents = 2 })) {
            $hit = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = $profileEntry } -Confirmed @('powerapps', 'flow', 'copilot'))
            (Get-PowerPlatformUseClause -Ctx $hit.Seat -Tenant $hit.Tenant -Families @('powerapps', 'flow') -Subject guest).State | Should -BeExactly 'Positive' -Because 'non-vacuity: the clause does answer Positive for this seat'
            Assert-KsNaSameRun $hit $master "$Arm card beside $(($profileEntry.Keys | Sort-Object) -join ' and ')"
        }
    }

    It 'a confirmed launch on a guest who already shows workload activity or a human Teams signal leaves the no-dependency card''s activity sentence as master wrote it (one clause, not two) and its Review as it was' {
        $upn = $script:ksUpn
        foreach ($variant in @(@{ Set = @{ HasAnyActivity = $true; ODTotal = 7 } }, @{ Set = @{ TeamsMeetingsOrganized = 3 } })) {
            $seatOf = { $seat = New-KsGuestSeat 'nodep'; foreach ($key in $variant.Set.Keys) { $seat.$key = $variant.Set[$key] }; $seat }
            $masterRun = Get-KsNaRun (& $seatOf) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksGuestOnly125
            $masterCard = Get-KsGuestCard $masterRun
            $masterCard.Confidence | Should -BeExactly 'Review' -Because 'non-vacuity: workload activity already makes master''s card Review'
            ([regex]::Matches($masterCard.Text, 'shows activity in the period')).Count | Should -Be 1 -Because 'non-vacuity: master''s card already names the activity'
            $hitRun = Get-KsNaRun (& $seatOf) (New-KsF1Tenant -AuditProfile @{ $upn = @{ AppLaunches = 3 } } -Confirmed @('powerapps')) -Scenarios $script:ksGuestOnly125
            $hitCard = Get-KsGuestCard $hitRun
            ([regex]::Matches($hitCard.Text, 'shows activity in the period')).Count | Should -Be 1
            $hitCard.Text | Should -BeExactly $masterCard.Text.Replace((Get-KsGuestUnreadNote 'nodep'), (Get-KsGuestPositiveNote '3 Power Apps launches observed in the last 90 days'))
            $hitCard.Confidence | Should -BeExactly 'Review'
            $hitCard.Savings | Should -Be $masterCard.Savings
        }
    }
}

Describe 'Task 7 (round 2) -- 125''s no-dependency card reads ANY confirmed audit-log use as activity: an agent authoring event, an agent interaction or a Copilot interaction gives it the activity sentence and Review, the Power Platform note unchanged (the real Evaluate; the copilot family confirmed alone, all three confirmed, the unconfirmed twin, the twin confirmed for the other families and a count put on the context by hand)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Initialize-KsGuest
    }

    # Held = the metric's POSITIVE is never read (the Studio hold, owner decision 2026-10-25): the held leg keeps its case in the dedicated It below, with the held expectation (nothing is read, so the
    # card is master's card); the agent authoring event and the Copilot interaction cover the generic path (same family, same reach on 125's no-dependency card).
    $ksGuestUseLegs = @(
        @{ Name = 'an agent authoring event'; Entry = 'AgentAuthoringEvents'; Prop = 'PpAgentAuthoringEvents'; Value = 1; Phrase = '1 agent authoring event'; Held = $false }
        @{ Name = 'an agent interaction'; Entry = 'AgentInteractions'; Prop = 'PpAgentInteractions'; Value = 4; Phrase = '4 agent interactions'; Held = $true }
        @{ Name = 'a Copilot interaction'; Entry = 'CopilotInteractions'; Prop = 'CopilotInteractions'; Value = 5; Phrase = '5 Copilot interactions'; Held = $false }
    )
    $ksGuestUseReadLegs = @($ksGuestUseLegs | Where-Object { -not $_.Held })
    $ksGuestUseHeldLegs = @($ksGuestUseLegs | Where-Object { $_.Held })
    # The note is keyed on the Power Platform clause (powerapps and flow), which an agent or Copilot count is neither a launch nor a flow event for: with the copilot family confirmed ALONE the clause cannot
    # speak (Unread: today's note). With all three confirmed it would state the zero it reads (observed without the coverage statement, measured with it) for a MEMBER; since 2026-10-25 (THE GUEST RULE) a
    # guest's zero is never read, so the clause is Unread for the guest and the note is today's note. The two zero forms keep their rows, suffixed, with MemberState = what a member reads on the same tenant.
    $ksGuestUseForms = @(
        @{ Form = 'the copilot family confirmed alone, the coverage stated'; Families = @('copilot'); Coverage = $true; Kind = 'unread'; Window = ''; ClauseState = 'Unread'; MemberState = 'Unread' }
        @{ Form = 'all three families confirmed, no coverage statement -- guest rule 2026-10-25: unread'; Families = @('powerapps', 'flow', 'copilot'); Coverage = $false; Kind = 'unread'; Window = 'in the last 90 days'; ClauseState = 'Unread'; MemberState = 'ObservedZero' }
        @{ Form = 'all three families confirmed and the coverage stated -- guest rule 2026-10-25: unread'; Families = @('powerapps', 'flow', 'copilot'); Coverage = $true; Kind = 'unread'; Window = 'in the last 90 days'; ClauseState = 'Unread'; MemberState = 'MeasuredZero' }
    )
    $ksGuestUseCases = foreach ($armName in @('nodep', 'nodepSuite')) {
        foreach ($leg in $ksGuestUseReadLegs) { foreach ($form in $ksGuestUseForms) { $leg + $form + @{ Arm = $armName } } }
    }
    $ksGuestUseHeldCases = foreach ($armName in @('nodep', 'nodepSuite')) {
        foreach ($leg in $ksGuestUseHeldLegs) { foreach ($form in $ksGuestUseForms) { $leg + $form + @{ Arm = $armName } } }
    }
    $ksGuestUseArmLegs = foreach ($armName in @('nodep', 'nodepSuite')) { foreach ($leg in $ksGuestUseLegs) { $leg + @{ Arm = $armName } } }

    It '<Arm> card, <Name>, <Form>: the card gains the activity sentence and, right after it, one sentence naming the evidence (Task 9b); it drops to Review, the figure, tier and stamp are master''s, and the Power Platform note is the <Kind> note (never a Positive one)' -ForEach $ksGuestUseCases {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }
        $unreadNote = Get-KsGuestUnreadNote $Arm
        $expectedNote = switch ($Kind) {
            'unread' { $unreadNote }
            'observed' { "$unreadNote $(Get-KsGuestAbsence $Window), but it may not cover every environment." }
            'measured' { Get-KsGuestMeasuredNote $Arm $Window }
        }
        $master = Get-KsGuestRun $Arm (New-KsF1Tenant -NoAudit)
        $masterCard = Get-KsGuestCard $master
        $masterCard.Text | Should -Not -BeLike '*shows activity in the period*' -Because 'non-vacuity: master''s card names no activity'
        if ($Arm -eq 'nodep') { $masterCard.Confidence | Should -BeExactly 'High' -Because 'non-vacuity: master''s no-dependency card on this seat is High' } else { $masterCard.Confidence | Should -BeExactly 'Review' }

        $hit = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed $Families -Coverage $Coverage)
        Assert-KsInt $hit.Seat.$Prop $Value $Prop
        (Test-AuditLogHumanUse -Ctx $hit.Seat -Tenant $hit.Tenant) | Should -BeTrue -Because 'non-vacuity: the confirmed log shows use'
        (Get-PowerPlatformUseClause -Ctx $hit.Seat -Tenant $hit.Tenant -Families @('powerapps', 'flow') -Subject guest).State | Should -BeExactly $ClauseState -Because 'non-vacuity: the clause the note is keyed on is not a Positive -- an agent or Copilot count is no launch and no flow authoring'
        # THE GUEST RULE (owner decision 2026-10-25): a MEMBER on this very tenant reads the zero (MemberState), a guest never does -- so the note below is today's unread note in every form.
        $memberTenant = New-KsF1Tenant -AuditProfile $auditProfile -Confirmed $Families -Coverage $Coverage
        (Get-PowerPlatformUseClause -Ctx (New-KsContext $memberTenant) -Tenant $memberTenant -Families @('powerapps', 'flow') -Subject guest).State | Should -BeExactly $MemberState -Because "CONTROL: a MEMBER on this tenant ($Form) reads $MemberState"
        $card = Get-KsGuestCard $hit
        $anchor = 'The license may be a candidate for removal. '
        $clause = "This guest holds $($hit.Seat.LicenseFriendly) and shows activity in the period -- review what that access is used for before treating the license as removable. "
        # Task 9b: the Power Platform note names no use here (an agent or Copilot count is no launch and no flow event), so the card names the evidence itself, right after the activity sentence
        $evidence = "The audit log shows $Phrase observed in the last 90 days by this guest. "
        ([regex]::Matches($masterCard.Text, [regex]::Escape($anchor))).Count | Should -Be 1 -Because 'non-vacuity: the anchor the activity sentence follows is in master''s card once'
        $card.Text | Should -BeExactly $masterCard.Text.Replace($unreadNote, $expectedNote).Replace($anchor, "$anchor$clause$evidence") -Because "$Arm card: master's card with the activity sentence and the evidence sentence added and the note as the $Kind note"
        ([regex]::Matches($card.Text, 'shows activity in the period')).Count | Should -Be 1 -Because 'one activity sentence, not two'
        ([regex]::Matches($card.Text, [regex]::Escape($evidence.TrimEnd()))).Count | Should -Be 1 -Because 'the confirmed evidence is named once'
        ([regex]::Matches($card.Text, 'The audit log shows (?!no )')).Count | Should -Be 1 -Because 'one sentence states what the log shows; the other (when there is one) states what it does not show'
        $card.Text | Should -Not -BeLike '*Note: the audit log shows*' -Because 'the note is the Power Platform one: an agent or Copilot count is no Positive for it'
        $card.Confidence | Should -BeExactly 'Review' -Because 'a person the confirmed log shows at work makes the removal advice Review, not High'
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be $masterCard.Savings -Because 'the figure is master''s: a Tier-1 card is never zeroed in place'
        $card.Tier | Should -Be $masterCard.Tier
        $card.Category | Should -BeExactly $masterCard.Category
        (Get-KsStamp $card) | Should -BeExactly (Get-KsStamp $masterCard) -Because 'no stamp is added or lost'
    }

    # THE STUDIO HOLD (owner decision 2026-10-25, ledger OQ2): the held leg keeps its case, with the held expectation, in every form. The count is on the seat and copilot is confirmed, yet nothing reads
    # it: no human use, no activity sentence, no evidence sentence, master's confidence -- and, for a guest, the note is today's unread note whatever the form (the guest rule). The card is master's card.
    It '<Arm> card, <Name>, <Form>: a HELD agent interaction is read as nothing (2026-10-25) -- the card is master''s card byte for byte: no activity sentence, no evidence sentence, master''s confidence, the unread note' -ForEach $ksGuestUseHeldCases {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }
        $master = Get-KsGuestRun $Arm (New-KsF1Tenant -NoAudit)
        $masterCard = Get-KsGuestCard $master
        $masterCard.Text | Should -Not -BeLike '*shows activity in the period*' -Because 'non-vacuity: master''s card names no activity'
        if ($Arm -eq 'nodep') { $masterCard.Confidence | Should -BeExactly 'High' -Because 'non-vacuity: master''s no-dependency card on this seat is High' } else { $masterCard.Confidence | Should -BeExactly 'Review' }

        $hit = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed $Families -Coverage $Coverage)
        Assert-KsInt $hit.Seat.$Prop $Value "$Prop (stamped on the context, held: never read)"
        (Test-AuditLogHumanUse -Ctx $hit.Seat -Tenant $hit.Tenant) | Should -BeFalse -Because 'non-vacuity: the held count is no human use, so the activity test has nothing to read'
        (Get-AuditLogUseItem -Ctx $hit.Seat -Tenant $hit.Tenant -Families @('copilot')).Length | Should -Be 0 -Because 'non-vacuity: no evidence phrase is built for a held count'
        (Get-PowerPlatformUseClause -Ctx $hit.Seat -Tenant $hit.Tenant -Families @('powerapps', 'flow') -Subject guest).State | Should -BeExactly $ClauseState -Because 'the clause the note is keyed on is not a Positive'
        $card = Get-KsGuestCard $hit
        $card.Text | Should -BeExactly $masterCard.Text -Because "$Arm card ($Form): nothing is read, so the card is master's card, byte for byte"
        $card.Text | Should -Not -BeLike '*shows activity in the period*'
        $card.Text | Should -Not -BeLike '*The audit log shows*'
        $card.Confidence | Should -BeExactly $masterCard.Confidence -Because 'a held count does not make the removal advice Review'
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be $masterCard.Savings
        $card.Tier | Should -Be $masterCard.Tier
        $card.Category | Should -BeExactly $masterCard.Category
        (Get-KsStamp $card) | Should -BeExactly (Get-KsStamp $masterCard) -Because 'no stamp is added or lost'
        Assert-KsNaSameRun $hit $master "$Arm card, $Name, $Form"
    }

    It '<Arm> card, <Name>: the unconfirmed twin (stamped, nothing confirmed) and a count put on the context by hand under an unloaded collection are master''s card byte for byte; the twin confirmed for powerapps and flow ALONE (the count''s own family unconfirmed) is no use, and a guest''s measured zero is never read (2026-10-25): master''s card, the unread note, no activity sentence, master''s confidence' -ForEach $ksGuestUseArmLegs {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }
        $unreadNote = Get-KsGuestUnreadNote $Arm
        $master = Get-KsGuestRun $Arm (New-KsF1Tenant -NoAudit)
        $masterCard = Get-KsGuestCard $master

        $twin = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @() -Coverage $true)
        Assert-KsInt $twin.Seat.$Prop $Value "$Prop (stamped on the unconfirmed twin)"
        (Test-AuditLogHumanUse -Ctx $twin.Seat -Tenant $twin.Tenant) | Should -BeFalse -Because 'non-vacuity: the unconfirmed count is no use'
        Assert-KsNaSameRun $twin $master 'the unconfirmed twin'

        $byHand = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true -Loaded $false) -ByHand @{ $Prop = $Value }
        Assert-KsInt $byHand.Seat.$Prop $Value "$Prop (set by hand: an unloaded collection stamps nothing)"
        Assert-KsNaSameRun $byHand $master 'a count by hand under an unloaded collection'

        $other = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @('powerapps', 'flow') -Coverage $true)
        Assert-KsInt $other.Seat.$Prop $Value "$Prop (stamped; its family is not confirmed)"
        (Test-AuditLogHumanUse -Ctx $other.Seat -Tenant $other.Tenant) | Should -BeFalse -Because 'non-vacuity: a count of an unconfirmed family is no use'
        $otherCard = Get-KsGuestCard $other
        # THE GUEST RULE (owner decision 2026-10-25): a MEMBER on this tenant reads the measured zero for powerapps and flow, a guest never does -- so the guest's note is today's unread note and the card is master's.
        $otherTenant = New-KsF1Tenant -AuditProfile $auditProfile -Confirmed @('powerapps', 'flow') -Coverage $true
        (Get-PowerPlatformUseClause -Ctx (New-KsContext $otherTenant) -Tenant $otherTenant -Families @('powerapps', 'flow') -Subject guest).State | Should -BeExactly 'MeasuredZero' -Because 'CONTROL: a MEMBER on this tenant reads the measured zero for powerapps and flow'
        (Get-PowerPlatformUseClause -Ctx $other.Seat -Tenant $other.Tenant -Families @('powerapps', 'flow') -Subject guest).State | Should -BeExactly 'Unread' -Because 'the guest rule: a guest''s zero is never read'
        $otherCard.Text | Should -BeExactly $masterCard.Text -Because 'the guest''s measured zero is never read (2026-10-25), so the note is today''s unread note; nothing else in the card moves'
        ([regex]::Matches($otherCard.Text, [regex]::Escape($unreadNote))).Count | Should -Be 1 -Because 'the unread note, the one master wrote, stands in the card once'
        $otherCard.Text | Should -Not -BeLike '*shows activity in the period*'
        $otherCard.Confidence | Should -BeExactly $masterCard.Confidence
    }

    It '<Arm> card: only the no-dependency card reads the human-use reader -- an agent or Copilot count (every leg, every form) leaves this card''s note as master wrote it (a guest''s zero is never read, 2026-10-25), adds no activity sentence, and leaves the figure, tier, confidence and stamp as they were' -ForEach @(
        @{ Arm = 'swap' }
        @{ Arm = 'increment' }
        @{ Arm = 'residual' }
        @{ Arm = 'covered' }
    ) {
        $unreadNote = Get-KsGuestUnreadNote $Arm
        $master = Get-KsGuestRun $Arm (New-KsF1Tenant -NoAudit)
        $masterCard = Get-KsGuestCard $master
        $masterCard.Text.Contains($unreadNote) | Should -BeTrue -Because 'non-vacuity: master''s note is in master''s card'
        $runs = 0
        # Held = the Studio hold (owner decision 2026-10-25): a held agent interaction is no human use, though the leg stays in the loop with its held expectation.
        foreach ($leg in @(
                @{ Entry = 'AgentAuthoringEvents'; Value = 1; Held = $false }
                @{ Entry = 'AgentInteractions'; Value = 4; Held = $true }
                @{ Entry = 'CopilotInteractions'; Value = 5; Held = $false })) {
            # The two zero forms read as the unread note for a guest (THE GUEST RULE, 2026-10-25); MemberState is what a MEMBER reads on the same tenant.
            foreach ($form in @(
                    @{ Families = @('copilot'); Coverage = $true; Kind = 'unread'; Window = ''; MemberState = 'Unread' }
                    @{ Families = @('powerapps', 'flow', 'copilot'); Coverage = $false; Kind = 'unread'; Window = 'in the last 90 days'; MemberState = 'ObservedZero' }
                    @{ Families = @('powerapps', 'flow', 'copilot'); Coverage = $true; Kind = 'unread'; Window = 'in the last 90 days'; MemberState = 'MeasuredZero' })) {
                $expectedNote = switch ($form.Kind) {
                    'unread' { $unreadNote }
                    'observed' { "$unreadNote $(Get-KsGuestAbsence $form.Window), but it may not cover every environment." }
                    'measured' { Get-KsGuestMeasuredNote $Arm $form.Window }
                }
                $hit = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ $leg.Entry = $leg.Value } } -Confirmed $form.Families -Coverage $form.Coverage)
                $humanUse = Test-AuditLogHumanUse -Ctx $hit.Seat -Tenant $hit.Tenant
                $humanUse | Should -BeOfType ([bool])
                if ($leg.Held) { $humanUse | Should -BeFalse -Because "non-vacuity: $($leg.Entry) is HELD (owner decision 2026-10-25): its positive is read as nothing" }
                else { $humanUse | Should -BeTrue -Because 'non-vacuity: the confirmed log shows use' }
                $memberTenant = New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ $leg.Entry = $leg.Value } } -Confirmed $form.Families -Coverage $form.Coverage
                (Get-PowerPlatformUseClause -Ctx (New-KsContext $memberTenant) -Tenant $memberTenant -Families @('powerapps', 'flow') -Subject guest).State | Should -BeExactly $form.MemberState -Because "CONTROL: a MEMBER on this tenant ($Arm, $($leg.Entry)) reads $($form.MemberState)"
                $card = Get-KsGuestCard $hit
                $card.Text | Should -BeExactly $masterCard.Text.Replace($unreadNote, $expectedNote) -Because "$Arm card, $($leg.Entry), $($form.Kind): the note only (a guest's zero is never read)"
                $card.Text | Should -Not -BeLike '*shows activity in the period*'
                $card.Savings | Should -Be $masterCard.Savings
                $card.Confidence | Should -BeExactly $masterCard.Confidence
                $card.Tier | Should -Be $masterCard.Tier
                (Get-KsStamp $card) | Should -BeExactly (Get-KsStamp $masterCard)
                $runs++
            }
        }
        $runs | Should -Be 9 -Because 'non-vacuity: nine states were compared'
    }

    It 'the cards that carry no Power Platform note (<Arm>) are master''s card beside any agent or Copilot count, in every form' -ForEach @(
        @{ Arm = 'outclaimed' }
        @{ Arm = 'claimed' }
        @{ Arm = 'free' }
    ) {
        $master = Get-KsGuestRun $Arm (New-KsF1Tenant -NoAudit)
        $runs = 0
        # Held = the Studio hold (owner decision 2026-10-25): a held agent interaction is no human use, though the entry stays in the loop; these cards read nothing, so master's card holds either way.
        foreach ($entry in @(
                @{ Profile = @{ AgentAuthoringEvents = 1 }; Held = $false }
                @{ Profile = @{ AgentInteractions = 4 }; Held = $true }
                @{ Profile = @{ CopilotInteractions = 5 }; Held = $false })) {
            foreach ($form in @(
                    @{ Families = @('copilot'); Coverage = $true }
                    @{ Families = @('powerapps', 'flow', 'copilot'); Coverage = $false }
                    @{ Families = @('powerapps', 'flow', 'copilot'); Coverage = $true })) {
                $hit = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = $entry.Profile } -Confirmed $form.Families -Coverage $form.Coverage)
                $humanUse = Test-AuditLogHumanUse -Ctx $hit.Seat -Tenant $hit.Tenant
                $humanUse | Should -BeOfType ([bool])
                if ($entry.Held) { $humanUse | Should -BeFalse -Because 'non-vacuity: a HELD agent interaction is read as nothing (2026-10-25)' }
                else { $humanUse | Should -BeTrue -Because 'non-vacuity: the confirmed log shows use' }
                Assert-KsNaSameRun $hit $master "$Arm card beside $(($entry.Profile.Keys | Sort-Object) -join ' and ')"
                $runs++
            }
        }
        $runs | Should -Be 9
    }

    # The agent authoring event is the generic path (it is named in a sentence of its own); the agent interaction keeps its case with the held expectation (2026-10-25: a HELD count adds nothing).
    It 'a confirmed <Name> on a guest who already shows workload activity or a human Teams signal leaves the no-dependency card''s activity sentence as master wrote it (one clause, not two) and keeps its Review as it was; <Outcome>' -ForEach @(
        @{ Name = 'agent authoring event'; Entry = @{ AgentAuthoringEvents = 1 }; Item = '1 agent authoring event observed in the last 90 days'; Outcome = 'the evidence is named in a sentence right after the activity sentence' }
        @{ Name = 'agent interaction (HELD, 2026-10-25)'; Entry = @{ AgentInteractions = 4 }; Item = ''; Outcome = 'the held count adds no sentence, so the card is master''s card byte for byte' }
    ) {
        $upn = $script:ksUpn
        foreach ($variant in @(@{ Set = @{ HasAnyActivity = $true; ODTotal = 7 } }, @{ Set = @{ TeamsMeetingsOrganized = 3 } })) {
            $seatOf = { $seat = New-KsGuestSeat 'nodep'; foreach ($key in $variant.Set.Keys) { $seat.$key = $variant.Set[$key] }; $seat }
            $masterRun = Get-KsNaRun (& $seatOf) (New-KsF1Tenant -NoAudit) -Scenarios $script:ksGuestOnly125
            $masterCard = Get-KsGuestCard $masterRun
            $masterCard.Confidence | Should -BeExactly 'Review' -Because 'non-vacuity: the activity already makes master''s card Review'
            ([regex]::Matches($masterCard.Text, 'shows activity in the period')).Count | Should -Be 1 -Because 'non-vacuity: master''s card already names the activity'
            $hitRun = Get-KsNaRun (& $seatOf) (New-KsF1Tenant -AuditProfile @{ $upn = $Entry } -Confirmed @('copilot')) -Scenarios $script:ksGuestOnly125
            $hitCard = Get-KsGuestCard $hitRun
            # master's activity sentence (with its own counters) stands once; the evidence sentence is the only thing added, right after it
            $activityEnd = 'review what that access is used for before treating the license as removable. '
            ([regex]::Matches($masterCard.Text, [regex]::Escape($activityEnd))).Count | Should -Be 1 -Because 'non-vacuity: master''s activity sentence is in master''s card once'
            $expectedHit = $masterCard.Text
            if ($Item.Length -gt 0) { $expectedHit = $masterCard.Text.Replace($activityEnd, $activityEnd + (Get-KsGuestEvidenceSentence $Item)) }
            else { (Test-AuditLogHumanUse -Ctx $hitRun.Seat -Tenant $hitRun.Tenant) | Should -BeFalse -Because 'non-vacuity: a HELD count is no human use (owner decision 2026-10-25), so nothing is added to the card' }
            $hitCard.Text | Should -BeExactly $expectedHit
            ([regex]::Matches($hitCard.Text, 'shows activity in the period')).Count | Should -Be 1
            $hitCard.Confidence | Should -BeExactly 'Review'
            $hitCard.Savings | Should -Be $masterCard.Savings
        }
    }
}

Describe 'Task 9b -- 125''s no-dependency card names the confirmed audit-log evidence the Power Platform note does not, once: a sentence of its own right after the activity sentence for an agent interaction, an agent authoring event or a Copilot interaction, none for a Power Apps launch or a flow authoring event (the note names it), and a seat holding both renders the note''s launch AND that sentence for the copilot family, each fact once (PR 3: the phrase is scoped with -Families; the real Evaluate)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Initialize-KsGuest
        $tokens = $null
        $errors = $null
        $script:ksGuestAst9b = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path (Join-Path $script:ksRoot 'scenarios') '125-GuestReview.ps1'), [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0 -Because '125 must parse for its calls to be read'
    }

    $ks9bAll3 = @('powerapps', 'flow', 'copilot')
    # The copilot family's counts, alone and together, on a complete and on a partial read, under every Power Platform note the clause can speak. Kind 'unread': the copilot family confirmed alone (the clause
    # cannot speak for powerapps and flow); 'observed': every family confirmed and the read incomplete (or the coverage not stated); 'measured': every family confirmed, a complete read, the coverage stated.
    # Withheld names what the card must NOT say (a stamped count of a family nobody confirmed is never named).
    # THE STUDIO HOLD (owner decision 2026-10-25): Held marks the form whose only copilot-family count is the held agent interaction; it keeps its case in the dedicated It below with the held expectation.
    # Where a held agent interaction sits beside other counts it is stamped and never named, so the Item of those forms leaves it out. THE GUEST RULE (same date): the two forms that were a measured and an
    # observed zero for the note read as the unread note for a guest; they keep their rows, suffixed, with Kind 'unread' and MemberState = what a MEMBER reads on the same tenant.
    $ks9bForms = @(
        @{ Form = 'one agent interaction, the copilot family confirmed alone'; Entry = @{ AgentInteractions = 4 }; Families = @('copilot'); Coverage = $true; Partial = $false; Kind = 'unread'; MemberState = 'Unread'; Window = ''; Item = ''; Withheld = @('agent interaction'); Held = $true }
        @{ Form = 'one agent authoring event, the copilot family confirmed alone'; Entry = @{ AgentAuthoringEvents = 1 }; Families = @('copilot'); Coverage = $true; Partial = $false; Kind = 'unread'; MemberState = 'Unread'; Window = ''; Item = '1 agent authoring event observed in the last 90 days'; Withheld = @(); Held = $false }
        @{ Form = 'one Copilot interaction, the copilot family confirmed alone'; Entry = @{ CopilotInteractions = 12 }; Families = @('copilot'); Coverage = $true; Partial = $false; Kind = 'unread'; MemberState = 'Unread'; Window = ''; Item = '12 Copilot interactions observed in the last 90 days'; Withheld = @(); Held = $false }
        @{ Form = 'all three counts, the copilot family confirmed alone (the items in the metrics'' own order; the held agent interaction is not named)'; Entry = @{ AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 12 }; Families = @('copilot'); Coverage = $true; Partial = $false; Kind = 'unread'; MemberState = 'Unread'; Window = ''; Item = '1 agent authoring event and 12 Copilot interactions observed in the last 90 days'; Withheld = @('agent interaction'); Held = $false }
        @{ Form = 'all three counts from a partial read, the copilot family confirmed alone (the partial form of the window; the held agent interaction is not named)'; Entry = @{ AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 12 }; Families = @('copilot'); Coverage = $true; Partial = $true; Kind = 'unread'; MemberState = 'Unread'; Window = ''; Item = '1 agent authoring event and 12 Copilot interactions observed in the collected portions of the last 90 days'; Withheld = @('agent interaction'); Held = $false }
        @{ Form = 'all three counts, every family confirmed and the coverage stated (a measured zero for the note) -- guest rule 2026-10-25: unread; the held agent interaction is not named'; Entry = @{ AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 12 }; Families = $ks9bAll3; Coverage = $true; Partial = $false; Kind = 'unread'; MemberState = 'MeasuredZero'; Window = 'in the last 90 days'; Item = '1 agent authoring event and 12 Copilot interactions observed in the last 90 days'; Withheld = @('agent interaction'); Held = $false }
        @{ Form = 'all three counts from a partial read, every family confirmed (an observed zero for the note) -- guest rule 2026-10-25: unread; the held agent interaction is not named'; Entry = @{ AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 12 }; Families = $ks9bAll3; Coverage = $true; Partial = $true; Kind = 'unread'; MemberState = 'ObservedZero'; Window = 'in the 63 of the last 90 days the audit log covered'; Item = '1 agent authoring event and 12 Copilot interactions observed in the collected portions of the last 90 days'; Withheld = @('agent interaction'); Held = $false }
        @{ Form = 'a Copilot interaction beside a STAMPED launch whose family is not confirmed (only the confirmed count is named)'; Entry = @{ AppLaunches = 3; CopilotInteractions = 12 }; Families = @('copilot'); Coverage = $true; Partial = $false; Kind = 'unread'; MemberState = 'Unread'; Window = ''; Item = '12 Copilot interactions observed in the last 90 days'; Withheld = @('Power Apps launch'); Held = $false }
    )
    $ks9bCases = foreach ($armName in @('nodep', 'nodepSuite')) { foreach ($form in @($ks9bForms | Where-Object { -not $_.Held })) { $form + @{ Arm = $armName } } }
    $ks9bHeldCases = foreach ($armName in @('nodep', 'nodepSuite')) { foreach ($form in @($ks9bForms | Where-Object { $_.Held })) { $form + @{ Arm = $armName } } }

    It '<Arm> card, <Form>: the confirmed evidence is named in ONE sentence of its own right after the activity sentence, the Power Platform note is the <Kind> note (a guest''s zero is never read, 2026-10-25), and the figure, tier, stamp and Review are the card''s' -ForEach $ks9bCases {
        $unreadNote = Get-KsGuestUnreadNote $Arm
        $expectedNote = switch ($Kind) {
            'unread' { $unreadNote }
            'observed' { "$unreadNote $(Get-KsGuestAbsence $Window), but it may not cover every environment." }
            'measured' { Get-KsGuestMeasuredNote $Arm $Window }
        }
        $master = Get-KsGuestRun $Arm (New-KsF1Tenant -NoAudit)
        $masterCard = Get-KsGuestCard $master
        $anchor = 'The license may be a candidate for removal. '
        ([regex]::Matches($masterCard.Text, [regex]::Escape($anchor))).Count | Should -Be 1 -Because 'non-vacuity: the anchor the activity sentence follows is in master''s card once'
        $masterCard.Text | Should -Not -BeLike '*audit log*' -Because 'non-vacuity: master''s card names no audit log'

        $hit = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = $Entry } -Confirmed $Families -Coverage $Coverage -Partial:$Partial)
        (Test-AuditLogHumanUse -Ctx $hit.Seat -Tenant $hit.Tenant) | Should -BeTrue -Because 'non-vacuity: the confirmed log shows use'
        (Get-AuditLogUseItem -Ctx $hit.Seat -Tenant $hit.Tenant) | Should -BeExactly $Item -Because 'non-vacuity: the builder says what the card is expected to repeat'
        (Get-PowerPlatformUseClause -Ctx $hit.Seat -Tenant $hit.Tenant -Families @('powerapps', 'flow') -Subject guest).State | Should -Not -BeExactly 'Positive' -Because 'non-vacuity: the note names none of this evidence'
        # THE GUEST RULE (owner decision 2026-10-25): a MEMBER on this very tenant reads MemberState, a guest never reads a zero -- so the guest's note is today's unread note in every form.
        $memberTenant = New-KsF1Tenant -AuditProfile @{ $script:ksUpn = $Entry } -Confirmed $Families -Coverage $Coverage -Partial:$Partial
        (Get-PowerPlatformUseClause -Ctx (New-KsContext $memberTenant) -Tenant $memberTenant -Families @('powerapps', 'flow') -Subject guest).State | Should -BeExactly $MemberState -Because "CONTROL: a MEMBER on this tenant ($Form) reads $MemberState"
        (Get-PowerPlatformUseClause -Ctx $hit.Seat -Tenant $hit.Tenant -Families @('powerapps', 'flow') -Subject guest).State | Should -BeExactly 'Unread' -Because 'the guest rule: a guest''s zero is never read'
        $card = Get-KsGuestCard $hit
        $sentence = Get-KsGuestEvidenceSentence $Item
        $expected = $masterCard.Text.Replace($unreadNote, $expectedNote).Replace($anchor, $anchor + (Get-KsGuestActivitySentence $hit.Seat.LicenseFriendly) + $sentence)
        $card.Text | Should -BeExactly $expected -Because "$Arm card: master's card with the note as the $Kind note, the activity sentence and the evidence sentence right after it"
        ([regex]::Matches($card.Text, [regex]::Escape($sentence.TrimEnd()))).Count | Should -Be 1 -Because 'the evidence is named once'
        ([regex]::Matches($card.Text, 'The audit log shows (?!no )')).Count | Should -Be 1
        foreach ($phrase in $Withheld) { $card.Text | Should -Not -BeLike "*$phrase*" -Because "a count of a family nobody confirmed is never named: $phrase" }
        $card.Confidence | Should -BeExactly 'Review'
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be $masterCard.Savings -Because 'the figure is master''s: a Tier-1 card is never zeroed in place'
        $card.Tier | Should -Be $masterCard.Tier
        $card.Category | Should -BeExactly $masterCard.Category
        (Get-KsStamp $card) | Should -BeExactly (Get-KsStamp $masterCard) -Because 'no stamp is added or lost'
    }

    # THE STUDIO HOLD (owner decision 2026-10-25, ledger OQ2): the form whose only copilot-family count is the held agent interaction keeps its case, with the held expectation. Nothing is read, so no activity
    # sentence and no evidence sentence are written: the card is master's card, byte for byte, with master's confidence.
    It '<Arm> card, <Form>: a HELD agent interaction is named nowhere (2026-10-25) -- the card is master''s card byte for byte, with no activity sentence, no evidence sentence and master''s confidence' -ForEach $ks9bHeldCases {
        $master = Get-KsGuestRun $Arm (New-KsF1Tenant -NoAudit)
        $masterCard = Get-KsGuestCard $master
        $masterCard.Text | Should -Not -BeLike '*audit log*' -Because 'non-vacuity: master''s card names no audit log'
        $hit = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = $Entry } -Confirmed $Families -Coverage $Coverage -Partial:$Partial)
        Assert-KsInt $hit.Seat.PpAgentInteractions 4 'PpAgentInteractions (stamped on the context, held: never read)'
        (Test-AuditLogHumanUse -Ctx $hit.Seat -Tenant $hit.Tenant) | Should -BeFalse -Because 'non-vacuity: the held count is no human use'
        $builder = Get-AuditLogUseItem -Ctx $hit.Seat -Tenant $hit.Tenant
        $builder | Should -BeOfType ([string]) -Because 'non-vacuity: the builder answers with the empty text, not with nothing'
        $builder.Length | Should -Be 0 -Because 'non-vacuity: the builder names nothing the card could repeat'
        $card = Get-KsGuestCard $hit
        $card.Text | Should -BeExactly $masterCard.Text -Because "$Arm card ($Form): nothing is read, so the card is master's card"
        $card.Text | Should -Not -BeLike '*audit log*'
        $card.Text | Should -Not -BeLike '*agent interaction*'
        $card.Text | Should -Not -BeLike '*shows activity in the period*'
        $card.Confidence | Should -BeExactly $masterCard.Confidence -Because 'a held count does not make the removal advice Review'
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be $masterCard.Savings
        $card.Tier | Should -Be $masterCard.Tier
        $card.Category | Should -BeExactly $masterCard.Category
        (Get-KsStamp $card) | Should -BeExactly (Get-KsStamp $masterCard) -Because 'no stamp is added or lost'
        Assert-KsNaSameRun $hit $master "$Arm card, $Form"
    }

    # A launch or a flow authoring event is named by the Power Platform note ("Note: the audit log shows <use> by this guest"), so the card says nothing more about it.
    $ks9bNamedByNote = @(
        @{ Name = 'a Power Apps launch'; Entry = @{ AppLaunches = 3 }; Families = @('powerapps'); Partial = $false; Use = '3 Power Apps launches observed in the last 90 days' }
        @{ Name = 'a flow authoring event'; Entry = @{ FlowAuthoringEvents = 2 }; Families = @('flow'); Partial = $false; Use = '2 flow authoring events observed in the last 90 days' }
        @{ Name = 'a launch and a flow authoring event, every family confirmed'; Entry = @{ AppLaunches = 3; FlowAuthoringEvents = 2 }; Families = $ks9bAll3; Partial = $false; Use = '3 Power Apps launches and 2 flow authoring events observed in the last 90 days' }
        @{ Name = 'a launch from a partial read'; Entry = @{ AppLaunches = 3 }; Families = $ks9bAll3; Partial = $true; Use = '3 Power Apps launches observed in the collected portions of the last 90 days' }
    )
    $ks9bNamedCases = foreach ($armName in @('nodep', 'nodepSuite')) { foreach ($leg in $ks9bNamedByNote) { $leg + @{ Arm = $armName } } }

    It '<Arm> card, <Name>: the note names the use and the card says nothing more about it -- no evidence sentence, the use stands in the card once, and the card is the Task 7 card' -ForEach $ks9bNamedCases {
        $unreadNote = Get-KsGuestUnreadNote $Arm
        $anchor = 'The license may be a candidate for removal. '
        $master = Get-KsGuestRun $Arm (New-KsF1Tenant -NoAudit)
        $masterCard = Get-KsGuestCard $master
        $hit = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = $Entry } -Confirmed $Families -Coverage $true -Partial:$Partial)
        (Get-PowerPlatformUseClause -Ctx $hit.Seat -Tenant $hit.Tenant -Families @('powerapps', 'flow') -Subject guest).State | Should -BeExactly 'Positive' -Because 'non-vacuity: the note does name this use'
        (Get-AuditLogUseItem -Ctx $hit.Seat -Tenant $hit.Tenant) | Should -BeExactly $Use -Because 'non-vacuity: the builder holds exactly what the note holds, so a second sentence would repeat it word for word'
        $card = Get-KsGuestCard $hit
        $expected = $masterCard.Text.Replace($unreadNote, (Get-KsGuestPositiveNote $Use)).Replace($anchor, $anchor + (Get-KsGuestActivitySentence $hit.Seat.LicenseFriendly))
        $card.Text | Should -BeExactly $expected -Because "$Arm card: master's card with the note naming the use and the activity sentence, nothing else"
        ([regex]::Matches($card.Text, [regex]::Escape($Use))).Count | Should -Be 1 -Because 'the use is named once, by the note'
        ([regex]::Matches($card.Text, 'The audit log shows (?!no )')).Count | Should -Be 0 -Because 'no sentence of its own repeats what the note names'
        $card.Confidence | Should -BeExactly 'Review'
        $card.Savings | Should -Be $masterCard.Savings
        $card.Tier | Should -Be $masterCard.Tier
        (Get-KsStamp $card) | Should -BeExactly (Get-KsStamp $masterCard)
    }

    # A seat that holds BOTH a launch (or a flow event) AND a copilot-family count. PR 2 left the copilot-family count off the card there (Get-AuditLogUseItem could not be scoped to the
    # families the note does not cover); PR 3 (review finding N2) scopes the phrase with -Families @('copilot'), so the card renders the note's launch AND the sentence for the copilot family:
    # each fact once, the launch by the note and the copilot-family counts by the sentence right after the activity sentence. CopilotItem is what that sentence names.
    # THE STUDIO HOLD (owner decision 2026-10-25): 'a launch and an agent interaction' is no row here any more -- its agent interaction is held, so the seat has no copilot-family count to name; it keeps its case
    # in the dedicated It below with the held expectation, and 'a launch and an agent authoring event' is its generic twin (same family, same reach). Where a held agent interaction sits beside other
    # counts it is stamped and never named, so the all-counts row leaves it out of both items.
    $ks9bMixed = @(
        @{ Name = 'a launch and a Copilot interaction'; Entry = @{ AppLaunches = 3; CopilotInteractions = 12 }; Families = $ks9bAll3; Use = '3 Power Apps launches observed in the last 90 days'; Item = '3 Power Apps launches and 12 Copilot interactions observed in the last 90 days'; CopilotItem = '12 Copilot interactions observed in the last 90 days' }
        @{ Name = 'a launch and an agent authoring event'; Entry = @{ AppLaunches = 3; AgentAuthoringEvents = 1 }; Families = $ks9bAll3; Use = '3 Power Apps launches observed in the last 90 days'; Item = '3 Power Apps launches and 1 agent authoring event observed in the last 90 days'; CopilotItem = '1 agent authoring event observed in the last 90 days' }
        @{ Name = 'a flow authoring event and an agent authoring event'; Entry = @{ FlowAuthoringEvents = 2; AgentAuthoringEvents = 1 }; Families = $ks9bAll3; Use = '2 flow authoring events observed in the last 90 days'; Item = '2 flow authoring events and 1 agent authoring event observed in the last 90 days'; CopilotItem = '1 agent authoring event observed in the last 90 days' }
        @{ Name = 'a launch, a flow authoring event and all three copilot-family counts (the held agent interaction is not named)'; Entry = @{ AppLaunches = 3; FlowAuthoringEvents = 2; AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 12 }; Families = $ks9bAll3; Use = '3 Power Apps launches and 2 flow authoring events observed in the last 90 days'; Item = '3 Power Apps launches, 2 flow authoring events, 1 agent authoring event and 12 Copilot interactions observed in the last 90 days'; CopilotItem = '1 agent authoring event and 12 Copilot interactions observed in the last 90 days' }
    )
    $ks9bMixedCases = foreach ($armName in @('nodep', 'nodepSuite')) { foreach ($leg in $ks9bMixed) { $leg + @{ Arm = $armName } } }

    It '<Arm> card, <Name>: the seat renders the note''s launch (or flow event) AND the sentence for the copilot family''s counts -- each fact once, the sentence right after the activity sentence (PR 3: the phrase is scoped to the copilot family)' -ForEach $ks9bMixedCases {
        $unreadNote = Get-KsGuestUnreadNote $Arm
        $anchor = 'The license may be a candidate for removal. '
        $master = Get-KsGuestRun $Arm (New-KsF1Tenant -NoAudit)
        $masterCard = Get-KsGuestCard $master
        $hit = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = $Entry } -Confirmed $Families -Coverage $true)
        (Get-PowerPlatformUseClause -Ctx $hit.Seat -Tenant $hit.Tenant -Families @('powerapps', 'flow') -Subject guest).State | Should -BeExactly 'Positive' -Because 'non-vacuity: the note names a use'
        if ($Entry.ContainsKey('AgentInteractions')) { Assert-KsInt $hit.Seat.PpAgentInteractions 4 'PpAgentInteractions (a held count beside the others: stamped and never named, 2026-10-25)' }
        $builder = Get-AuditLogUseItem -Ctx $hit.Seat -Tenant $hit.Tenant
        $builder | Should -BeExactly $Item -Because 'non-vacuity: the unscoped builder holds the launch and the copilot-family counts together'
        (Get-AuditLogUseItem -Ctx $hit.Seat -Tenant $hit.Tenant -Families @('copilot')) | Should -BeExactly $CopilotItem -Because 'non-vacuity: the scoped phrase holds the copilot family alone'
        $card = Get-KsGuestCard $hit
        $expected = $masterCard.Text.Replace($unreadNote, (Get-KsGuestPositiveNote $Use)).Replace($anchor, $anchor + (Get-KsGuestActivitySentence $hit.Seat.LicenseFriendly) + (Get-KsGuestEvidenceSentence $CopilotItem))
        $card.Text | Should -BeExactly $expected -Because "$Arm card: the Task 7 card of the launch or flow event plus the copilot-family sentence right after the activity sentence"
        ([regex]::Matches($card.Text, [regex]::Escape($Use))).Count | Should -Be 1 -Because 'the launch (and the flow event) is named once, by the note'
        ([regex]::Matches($card.Text, [regex]::Escape($CopilotItem))).Count | Should -Be 1 -Because 'the copilot-family counts are named once, by the sentence'
        ([regex]::Matches($card.Text, 'The audit log shows (?!no )')).Count | Should -Be 1 -Because 'the sentence is the only one that opens "The audit log shows <evidence>" (the note''s own is lower case)'
        $card.Text | Should -Not -BeLike '*agent interaction*' -Because 'a HELD agent interaction is named nowhere (owner decision 2026-10-25)'
        $card.Confidence | Should -BeExactly 'Review'
        $card.Savings | Should -Be $masterCard.Savings
    }
    # THE STUDIO HOLD (owner decision 2026-10-25, ledger OQ2): the seat that holds a launch AND only a held agent interaction keeps its case, with the held expectation: the card is the Task 7 launch card
    # (the note names the launch, the activity sentence follows the anchor) and carries NO sentence of its own for the held count -- the scoped copilot phrase is empty.
    It '<Arm> card: a launch beside a HELD agent interaction is the Task 7 launch card (2026-10-25): the held count is stamped and named nowhere, so there is no evidence sentence' -ForEach @(@{ Arm = 'nodep' }, @{ Arm = 'nodepSuite' }) {
        $unreadNote = Get-KsGuestUnreadNote $Arm
        $anchor = 'The license may be a candidate for removal. '
        $use = '3 Power Apps launches observed in the last 90 days'
        $masterCard = Get-KsGuestCard (Get-KsGuestRun $Arm (New-KsF1Tenant -NoAudit))
        $hit = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3; AgentInteractions = 4 } } -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true)
        Assert-KsInt $hit.Seat.PpAgentInteractions 4 'PpAgentInteractions (stamped on the context, held: never read)'
        (Get-PowerPlatformUseClause -Ctx $hit.Seat -Tenant $hit.Tenant -Families @('powerapps', 'flow') -Subject guest).State | Should -BeExactly 'Positive' -Because 'non-vacuity: the launch is named by the note'
        (Get-AuditLogUseItem -Ctx $hit.Seat -Tenant $hit.Tenant) | Should -BeExactly $use -Because 'non-vacuity: the builder holds the launch alone, the held count is left out of the words'
        $scoped = Get-AuditLogUseItem -Ctx $hit.Seat -Tenant $hit.Tenant -Families @('copilot')
        $scoped | Should -BeOfType ([string]) -Because 'non-vacuity: the scoped phrase answers with the empty text, not with nothing'
        $scoped.Length | Should -Be 0 -Because 'the copilot family holds nothing that is read: the card has no evidence sentence to write'
        $card = Get-KsGuestCard $hit
        $card.Text | Should -BeExactly $masterCard.Text.Replace($unreadNote, (Get-KsGuestPositiveNote $use)).Replace($anchor, $anchor + (Get-KsGuestActivitySentence $hit.Seat.LicenseFriendly)) -Because "$Arm card: the Task 7 launch card, nothing for the held count"
        ([regex]::Matches($card.Text, 'The audit log shows (?!no )')).Count | Should -Be 0 -Because 'no sentence of its own: the launch is named by the note and the held count by nobody'
        $card.Text | Should -Not -BeLike '*agent interaction*'
        $card.Confidence | Should -BeExactly 'Review'
        $card.Savings | Should -Be $masterCard.Savings
    }
    It '<Arm> card: a launch beside a Copilot count whose family is NOT confirmed is the Task 7 launch card (the unconfirmed count is never named)' -ForEach @(@{ Arm = 'nodep' }, @{ Arm = 'nodepSuite' }) {
        $unreadNote = Get-KsGuestUnreadNote $Arm
        $anchor = 'The license may be a candidate for removal. '
        $masterCard = Get-KsGuestCard (Get-KsGuestRun $Arm (New-KsF1Tenant -NoAudit))
        $hit = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3; CopilotInteractions = 12 } } -Confirmed @('powerapps') -Coverage $true)
        Assert-KsInt $hit.Seat.CopilotInteractions 12 'CopilotInteractions (stamped, its family unconfirmed)'
        $card = Get-KsGuestCard $hit
        $card.Text | Should -BeExactly $masterCard.Text.Replace($unreadNote, (Get-KsGuestPositiveNote '3 Power Apps launches observed in the last 90 days')).Replace($anchor, $anchor + (Get-KsGuestActivitySentence $hit.Seat.LicenseFriendly))
        $card.Text | Should -Not -BeLike '*Copilot interaction*'
    }

    It '<Arm> card: the three copilot-family counts stamped but NOT confirmed -- and the same counts put on the context by hand under an unloaded collection -- are master''s card byte for byte, with no evidence sentence and no audit log named' -ForEach @(@{ Arm = 'nodep' }, @{ Arm = 'nodepSuite' }) {
        $entry = @{ AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 12 }
        $master = Get-KsGuestRun $Arm (New-KsF1Tenant -NoAudit)
        $masterCard = Get-KsGuestCard $master

        $twin = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = $entry } -Confirmed @() -Coverage $true)
        Assert-KsInt $twin.Seat.PpAgentInteractions 4 'PpAgentInteractions (stamped on the unconfirmed twin)'
        Assert-KsInt $twin.Seat.CopilotInteractions 12 'CopilotInteractions (stamped on the unconfirmed twin)'
        (Test-AuditLogHumanUse -Ctx $twin.Seat -Tenant $twin.Tenant) | Should -BeFalse -Because 'non-vacuity: nothing is confirmed, so the counts are no use'
        $twinItem = Get-AuditLogUseItem -Ctx $twin.Seat -Tenant $twin.Tenant
        $twinItem | Should -BeOfType ([string]) -Because 'non-vacuity: the builder answers with the empty text, not with nothing'
        $twinItem.Length | Should -Be 0 -Because 'non-vacuity: the builder names nothing the card could repeat'
        Assert-KsNaSameRun $twin $master 'the unconfirmed twin of the three-count profile'
        (Get-KsGuestCard $twin).Text | Should -BeExactly $masterCard.Text
        (Get-KsGuestCard $twin).Text | Should -Not -BeLike '*audit log*'

        $byHand = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = $entry } -Confirmed @('powerapps', 'flow', 'copilot') -Coverage $true -Loaded $false) -ByHand @{ PpAgentInteractions = 4; PpAgentAuthoringEvents = 1; CopilotInteractions = 12 }
        Assert-KsInt $byHand.Seat.PpAgentInteractions 4 'PpAgentInteractions (set by hand: an unloaded collection stamps nothing)'
        (Test-AuditLogHumanUse -Ctx $byHand.Seat -Tenant $byHand.Tenant) | Should -BeFalse -Because 'non-vacuity: a count on a context is no proof of a loaded collection (N1)'
        Assert-KsNaSameRun $byHand $master 'the three counts by hand under an unloaded collection'
        (Get-KsGuestCard $byHand).Text | Should -BeExactly $masterCard.Text
        (Get-KsGuestCard $byHand).Text | Should -Not -BeLike '*audit log*'
    }

    It 'the dependency cards (swap, increment, residual, covered) never carry the evidence sentence: only the no-dependency card has an activity sentence for it to follow' -ForEach @(
        @{ Arm = 'swap' }, @{ Arm = 'increment' }, @{ Arm = 'residual' }, @{ Arm = 'covered' }
    ) {
        $runs = 0
        # Held = the Studio hold (owner decision 2026-10-25): the held agent interaction alone is no human use, so its entry keeps its case with the held expectation of the non-vacuity check; no entry makes these cards carry the sentence.
        foreach ($entry in @(
                @{ Profile = @{ AgentInteractions = 4 }; Held = $true }
                @{ Profile = @{ AgentAuthoringEvents = 1 }; Held = $false }
                @{ Profile = @{ CopilotInteractions = 12 }; Held = $false }
                @{ Profile = @{ AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 12 }; Held = $false })) {
            $hit = Get-KsGuestRun $Arm (New-KsF1Tenant -AuditProfile @{ $script:ksUpn = $entry.Profile } -Confirmed @('copilot') -Coverage $true)
            $humanUse = Test-AuditLogHumanUse -Ctx $hit.Seat -Tenant $hit.Tenant
            $humanUse | Should -BeOfType ([bool])
            if ($entry.Held) { $humanUse | Should -BeFalse -Because 'non-vacuity: a HELD agent interaction is read as nothing (2026-10-25)' }
            else { $humanUse | Should -BeTrue -Because 'non-vacuity: the confirmed log shows use' }
            (Get-KsGuestCard $hit).Text | Should -Not -MatchExactly 'The audit log shows (?!no )' -Because "$Arm card: no evidence sentence"
            $runs++
        }
        $runs | Should -Be 4
    }

    It 'the source asks the audit-log evidence builder exactly once, as -Ctx $ctx -Tenant $tenant -Families @(''copilot'') (PR 3)' {
        $calls = @($script:ksGuestAst9b.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Get-AuditLogUseItem' }, $true))
        $calls.Count | Should -Be 1 -Because '125 names the evidence from the one builder the other cards use, once'
        ($calls[0].Extent.Text -replace '\s+', ' ') | Should -BeExactly 'Get-AuditLogUseItem -Ctx $ctx -Tenant $tenant -Families @(''copilot'')' -Because 'PR 3 scopes the phrase to the copilot family: the Power Platform note names a launch or a flow event, so the two never name one fact twice'
    }
}

Describe 'Task 7 -- 125''s source asks the state helper once, for the two families a guest''s Power Platform use leaves records in, as the guest, and builds its four notes through one function' {
    BeforeAll {
        $tokens = $null
        $errors = $null
        $script:ksGuestAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path (Join-Path $script:ksRoot 'scenarios') '125-GuestReview.ps1'), [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0 -Because '125 must parse for its calls to be read'
    }

    It 'the file calls Get-PowerPlatformUseClause exactly once, with -Families @(''powerapps'', ''flow'') and -Subject guest' {
        $calls = @($script:ksGuestAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Get-PowerPlatformUseClause' }, $true))
        $calls.Count | Should -Be 1 -Because '125 asks the one state helper once, for the notes, the activity clause and the confidence'
        $elements = @($calls[0].CommandElements)
        $familyIndex = -1
        $subjectIndex = -1
        for ($index = 0; $index -lt $elements.Count; $index++) {
            if ($elements[$index] -is [System.Management.Automation.Language.CommandParameterAst] -and $elements[$index].ParameterName -eq 'Families') { $familyIndex = $index }
            if ($elements[$index] -is [System.Management.Automation.Language.CommandParameterAst] -and $elements[$index].ParameterName -eq 'Subject') { $subjectIndex = $index }
        }
        $familyIndex | Should -BeGreaterThan 0 -Because 'the call names -Families'
        ($elements[$familyIndex + 1].Extent.Text -replace '\s+', '') | Should -BeExactly "@('powerapps','flow')"
        $subjectIndex | Should -BeGreaterThan 0 -Because 'the call names -Subject, so the absence sentence says "this guest"'
        $elements[$subjectIndex + 1].Extent.Text | Should -BeExactly 'guest'
    }

    It 'the four notes come from ONE local function: today''s sentence stands once in the file, and the function is invoked at exactly four sites -- three with the dependency cards'' ending and one with the no-dependency card''s' {
        $sentenceNodes = @($script:ksGuestAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] -or $node -is [System.Management.Automation.Language.ExpandableStringExpressionAst] }, $true) |
            Where-Object { $_.Extent.Text.Contains('does not actively use Power Platform services') })
        $sentenceNodes.Count | Should -Be 1 -Because 'a second copy of the unread note is a site that bypasses the function and can drift'
        $invocations = @($script:ksGuestAst.FindAll({ param($node)
                    $node -is [System.Management.Automation.Language.CommandAst] -and $node.InvocationOperator -eq [System.Management.Automation.Language.TokenKind]::Ampersand -and
                    $node.CommandElements[0] -is [System.Management.Automation.Language.VariableExpressionAst] -and $node.CommandElements[0].VariablePath.UserPath -eq 'guestPpNote125' }, $true))
        $invocations.Count | Should -Be 4
        $endings = @($invocations | ForEach-Object { $_.CommandElements[1].Value } | Sort-Object)
        ($endings -join '|') | Should -BeExactly 'may require the current license|may require the current license|may require the current license|require a license'
    }

    It 'the activity test asks the shared human-use reader exactly once, as -Ctx $ctx -Tenant $tenant (round 2: any confirmed use is activity; the note''s clause is not the activity test)' {
        $calls = @($script:ksGuestAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Test-AuditLogHumanUse' }, $true))
        $calls.Count | Should -Be 1 -Because '125 reads the one decision point for "a person at work, by the audit log" once, for the activity sentence and the confidence'
        ($calls[0].Extent.Text -replace '\s+', ' ') | Should -BeExactly 'Test-AuditLogHumanUse -Ctx $ctx -Tenant $tenant'
    }
}

Describe 'No scenario reads the audit-log gate, a family block or a raw count itself' {
    BeforeAll {
        # PR 3 (the Copilot readers): the pin's two lists live HERE, once. The scan of the scenario files and the self-check below read the SAME two lists, so a name taken out of
        # one is seen by the self-check (which spells the seven Copilot fields and every reader out literally). Commands: the PR 2 gate, then the stamper's raw readers and every
        # PRIVATE Copilot helper of Helpers.psm1 (the exported readers are the only way a scenario reaches the Copilot fields). Names: the tenant keys and the context counts, then the
        # seven Copilot fields PR 3 adds (CopilotInteractions was already here), then MicrosoftAgentInteractions (the Copilot identity fix, 2026-10-24: a scenario reads the
        # first-party agent evidence through the exported readers only, like every other count).
        $script:ksPinCommands = @(
            'Test-AuditLogAbsenceMeasurable', 'Test-AuditLogFamilyConfirmed', 'Get-AuditLogEligiblePositives', 'Get-AuditLogPositiveCount', 'Get-AuditLogConfirmedFamilies', 'Get-AuditLogFamilyFlag', 'Set-AuditLogContextFields',
            'Read-AuditLogEntryCount', 'Get-AuditLogCopilotStamp', 'Get-AuditLogPromptValue',
            'Test-AuditLogCopilotEligible', 'Get-AuditLogCopilotCountMember', 'ConvertFrom-AuditLogCopilotHostList', 'Get-AuditLogCopilotHostSentence'
        )
        $script:ksPinNames = @(
            'AuditLogConfirmedFamilies', 'AuditLogFamilies', 'AuditLogProfile', 'AuditLogCoverageConfirmed', 'AuditLogIngestionEnabled', 'PpAppLaunches', 'PpFlowAuthoringEvents', 'PpAgentInteractions', 'PpAgentAuthoringEvents', 'CopilotInteractions',
            'CopilotPrompts', 'CopilotDaysActive', 'CopilotLastInteractionUtc', 'CopilotHosts', 'CopilotGroundedInteractions', 'CopilotPluginsEnabled', 'CopilotOtherInteractions',
            'MicrosoftAgentInteractions'
        )
        # What one parsed source breaks: "calls <command>" for each forbidden command it invokes by name and "reads <name>" for each forbidden name it spells as a string constant
        # (a member name after a dot is one). Emits the findings one by one, nothing when the source is clean: callers wrap the call in @(...).
        function script:Get-KsPinFinding {
            param($Ast)
            $commandNames = @($Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() })
            foreach ($forbidden in $script:ksPinCommands) { if ($commandNames -contains $forbidden) { "calls $forbidden" } }
            $constants = @($Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { $_.Value })
            foreach ($forbidden in $script:ksPinNames) { if ($constants -contains $forbidden) { "reads $forbidden" } }
        }
    }

    It 'finds none of the gate''s functions, tenant keys or context counts in any scenario file -- they reach the audit log through the three shared helpers only' {
        $files = @(Get-ChildItem -Path (Join-Path $script:ksRoot 'scenarios') -Filter '*.ps1' -File)
        $files.Count | Should -BeGreaterThan 50 -Because 'non-vacuity: the scenario files must be found'
        foreach ($file in $files) {
            $tokens = $null
            $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
            @($errors).Count | Should -Be 0 -Because "$($file.Name) must parse for its calls to be read"
            @(Get-KsPinFinding $ast) | Should -BeNullOrEmpty -Because "$($file.Name) must not call a forbidden audit-log function or read a forbidden name"
        }
    }

    It 'the pin can FAIL (PR 3, the seven Copilot fields and every private reader): a planted <What> in a scenario is reported as "<Expected>"' -ForEach @(
        @{ What = 'read of $ctx.CopilotPrompts'; Source = '$null = $ctx.CopilotPrompts'; Expected = 'reads CopilotPrompts' }
        @{ What = 'read of $ctx.CopilotDaysActive'; Source = '$null = $ctx.CopilotDaysActive'; Expected = 'reads CopilotDaysActive' }
        @{ What = 'read of $ctx.CopilotLastInteractionUtc'; Source = '$null = $ctx.CopilotLastInteractionUtc'; Expected = 'reads CopilotLastInteractionUtc' }
        @{ What = 'read of $ctx.CopilotHosts'; Source = '$null = $ctx.CopilotHosts'; Expected = 'reads CopilotHosts' }
        @{ What = 'read of $ctx.CopilotGroundedInteractions'; Source = '$null = $ctx.CopilotGroundedInteractions'; Expected = 'reads CopilotGroundedInteractions' }
        @{ What = 'read of $ctx.CopilotPluginsEnabled'; Source = '$null = $ctx.CopilotPluginsEnabled'; Expected = 'reads CopilotPluginsEnabled' }
        @{ What = 'read of $ctx.CopilotOtherInteractions'; Source = '$null = $ctx.CopilotOtherInteractions'; Expected = 'reads CopilotOtherInteractions' }
        @{ What = 'read of $ctx.CopilotInteractions (PR 2)'; Source = '$null = $ctx.CopilotInteractions'; Expected = 'reads CopilotInteractions' }
        @{ What = 'read of $ctx.MicrosoftAgentInteractions (the Copilot identity fix)'; Source = '$null = $ctx.MicrosoftAgentInteractions'; Expected = 'reads MicrosoftAgentInteractions' }
        @{ What = 'read of a context count by an indexer string'; Source = '$null = $ctx[''CopilotPrompts'']'; Expected = 'reads CopilotPrompts' }
        @{ What = 'metric name handed to Get-AuditLogUseItem -Metrics (the authoring metric is the F1 reader''s alone)'; Source = '$null = Get-AuditLogUseItem -Ctx $ctx -Tenant $tenant -Metrics @(''PpAgentAuthoringEvents'')'; Expected = 'reads PpAgentAuthoringEvents' }
        @{ What = 'call of Read-AuditLogEntryCount'; Source = '$null = Read-AuditLogEntryCount -Entry $entry -Key ''CopilotPrompts'''; Expected = 'calls Read-AuditLogEntryCount' }
        @{ What = 'call of Get-AuditLogCopilotStamp'; Source = '$null = Get-AuditLogCopilotStamp -Entry $entry -Tenant $tenant'; Expected = 'calls Get-AuditLogCopilotStamp' }
        @{ What = 'call of Get-AuditLogPromptValue'; Source = '$null = Get-AuditLogPromptValue -Entry $entry -AbsenceMeasurable $true'; Expected = 'calls Get-AuditLogPromptValue' }
        @{ What = 'call of Test-AuditLogCopilotEligible'; Source = '$null = Test-AuditLogCopilotEligible -Tenant $tenant'; Expected = 'calls Test-AuditLogCopilotEligible' }
        @{ What = 'call of Get-AuditLogCopilotCountMember'; Source = '$null = Get-AuditLogCopilotCountMember -Ctx $ctx -Name ''x'''; Expected = 'calls Get-AuditLogCopilotCountMember' }
        @{ What = 'call of ConvertFrom-AuditLogCopilotHostList'; Source = '$null = ConvertFrom-AuditLogCopilotHostList -HostList ''Teams 1'''; Expected = 'calls ConvertFrom-AuditLogCopilotHostList' }
        @{ What = 'call of Get-AuditLogCopilotHostSentence'; Source = '$null = Get-AuditLogCopilotHostSentence -HostList ''Teams 1'''; Expected = 'calls Get-AuditLogCopilotHostSentence' }
    ) {
        # The planted source sits INSIDE an Evaluate block, the way every scenario file is written (review finding RV-1): a pin that stopped searching nested script blocks would see nothing
        # of a real scenario and would still find a statement planted at the top level of a source.
        $tokens = $null
        $errors = $null
        $scenario = '@{ Tag = ''PLANTED''; Evaluate = { param($ctx, $priorResults, $tenant) ' + $Source + ' } }'
        $planted = [System.Management.Automation.Language.Parser]::ParseInput($scenario, [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0 -Because 'the planted source must parse for the pin to read it'
        $shallow = @($planted.FindAll({ param($node) $true }, $false)).Count
        $deep = @($planted.FindAll({ param($node) $true }, $true)).Count
        $deep | Should -BeGreaterThan $shallow -Because 'non-vacuity: the planted source sits in a nested script block, as it does in a real scenario file'
        @(Get-KsPinFinding $planted) | Should -Contain $Expected
    }

    It 'CONTROL: a scenario that reaches the Copilot evidence through the exported readers only is clean, so the pin does not ban the way in' {
        $source = @'
$use = Get-AuditLogCopilotUse -Ctx $ctx -Tenant $tenant
if ($use.State -eq 'Positive' -and $use.Interactions -gt 0 -and (Test-AuditLogCopilotPromptVerified -Ctx $ctx -Tenant $tenant)) { $use.Sentence; $use.HostSentence; $use.Hosts; $use.Prompts; $use.DaysActive; $use.Grounded }
$teams = Get-AuditLogCopilotHostCount -Ctx $ctx -Tenant $tenant -Host 'Teams'
$summary = Get-AuditLogCopilotSummaryState -Tenant $tenant
$blocked = Test-AuditLogAgentAuthoringBlocksF1 -Ctx $ctx -Tenant $tenant -SourceSku 'DESKLESSPACK'
$item = Get-AuditLogUseItem -Ctx $ctx -Tenant $tenant -Families @('copilot')
$human = Test-AuditLogHumanUse -Ctx $ctx -Tenant $tenant
$clause = Get-PowerPlatformUseClause -Ctx $ctx -Tenant $tenant -Families @('powerapps')
$rights = Get-AuditLogF1RightsItem -Ctx $ctx -Tenant $tenant
$authoring = Get-AuditLogF1RightsItem -Ctx $ctx -Tenant $tenant -AuthoringOnly
'@
        $tokens = $null
        $errors = $null
        $scenario = '@{ Tag = ''CLEAN''; Evaluate = { param($ctx, $priorResults, $tenant)' + "`r`n" + $source + "`r`n" + '} }'
        $clean = [System.Management.Automation.Language.Parser]::ParseInput($scenario, [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0
        @(Get-KsPinFinding $clean) | Should -BeNullOrEmpty
    }
}

# ---- Task 3 (scenario 100) Describes go below this line ----

Describe 'Task 3 (PR 3) -- scenario 100 beside 050 and 125 through Invoke-Scenarios: the veto and the watchlist routing move no row upward (the real engine, seats stamped by the real stamper, master''s own scenario 100 as the twin)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
        Initialize-KsGuest
        # Master's scenario 100: the immutable base commit of PR 3 (origin/master after PR #366), read with git show into a folder of its own and imported the way the engine imports the real
        # scenarios, so that the twin runs through the same Invoke-Scenarios as the code under test.
        $script:ks3BaseCommit = '4254313'
        $masterLines = @(& git -C $script:ksRoot show "$($script:ks3BaseCommit):scenarios/100-CopilotAdoption.ps1" 2>$null)
        $script:ks3GitExit = $LASTEXITCODE
        $masterFolder = Join-Path $TestDrive 'master-scenario-100'
        New-Item -ItemType Directory -Force -Path $masterFolder | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $masterFolder '100-CopilotAdoption.ps1'), ($masterLines -join "`n"), [System.Text.UTF8Encoding]::new($false))
        $script:ks3Master100 = @(Import-Scenarios -Path $masterFolder)
        $script:ks3This100 = @($script:ksNaCopilotOnly)
        $script:ks3Skus = @('SPB', 'MICROSOFT_365_COPILOT_FOR_BUSINESS')
        # 050 beside 100 (the pair), with master's 100 or this tree's.
        $script:ks3Pair050 = @($script:ksNaCopilotPair | Where-Object { $_.Tag -eq 'NO_ACTIVITY' })
        # An idle Copilot GUEST (the grid's gMbxAl* and gNoMbxAl* seats): a licensed guest holding Copilot Business on Business Premium, with a mailbox or with none.
        function script:New-Ks3GuestSeat {
            param([ValidateSet('with a mailbox', 'with no mailbox')] [string]$Kind)
            $seat = New-KsNaSeat -Arm removal -Skus $script:ks3Skus
            $seat.IsGuest = $true; $seat.UserType = 'Guest'; $seat.IsGuestWithLicense = $true
            if ($Kind -eq 'with no mailbox') { $seat.MailboxType = ''; $seat.MailboxLocation = 'None'; $seat.HasExchangeEntitlement = $false; $seat.MailboxSizeMB = $null }
            return $seat
        }
        # The row Build-UserRow writes for a run: its booked figure is what the report sums, so the figure of the whole row (not of one card) is what "no row higher" is asked of.
        function script:Get-Ks3RowSavings {
            param($Run)
            $row = Build-UserRow -Context $Run.Seat -Recommendations $Run.Recs -PrimaryCategory (Get-PrimaryCategory -Results $Run.Recs) -SkuInventoryData @{}
            return [decimal]$row.'Estimated Annual Savings (EUR)'
        }
    }

    It 'non-vacuity: the twin is master''s scenario 100 (the PR 2 guard term, no veto) and this tree''s is the PR 3 code' {
        $script:ks3GitExit | Should -Be 0 -Because "git show $($script:ks3BaseCommit):scenarios/100-CopilotAdoption.ps1 failed: the twin would compare a tree with nothing"
        $script:ks3Master100.Count | Should -Be 1
        $script:ks3Master100[0].Tag | Should -BeExactly 'COPILOT'
        $script:ks3Master100[0].Evaluate.ToString() | Should -BeLike '*if (-not $deferMoneyToRemoval -and -not $auditHumanUse100) {*'
        $script:ks3Master100[0].Evaluate.ToString() | Should -Not -BeLike '*Test-AuditLogCopilotPromptVerified*'
        $script:ks3This100[0].Evaluate.ToString() | Should -BeLike '*Test-AuditLogCopilotPromptVerified*'
        $script:ks3Pair050.Count | Should -Be 1
    }

    Context 'an idle member seat beside 050 (the pair): the evidence that withdraws 050''s card hands the seat to 100''s own cards, and no card books money' {
        It '<Arm> arm: unconfirmed = master''s NO_ACTIVITY alone; a confirmed verified prompt = COPILOT_ACTIVE alone; confirmed interactions without a prompt = COPILOT_WATCHLIST alone -- none of the three books more than master''s row' -ForEach @(
            @{ Arm = 'removal' }
            @{ Arm = 'rightsize' }
        ) {
            $prompt = @{ CopilotInteractions = 12; CopilotPrompts = 9; CopilotPromptsVerified = $true; CopilotDaysActive = 5; CopilotDaysVerified = $true; CopilotHosts = 'Teams 7; Word 3; Chat 2'; CopilotGroundedInteractions = 4 }
            $interactions = @{ CopilotInteractions = 12 }
            $masterPair = @($script:ks3Pair050) + $script:ks3Master100
            $thisPair = $script:ksNaCopilotPair
            $master = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ks3Skus) (New-KsNaTenant -NoAudit) -Scenarios $masterPair
            ($master.Tags -join ',') | Should -BeExactly 'NO_ACTIVITY' -Because 'non-vacuity: master''s 050 books the idle seat and 100 stands down on its presence'
            $masterSavings = Get-Ks3RowSavings $master
            $masterSavings | Should -BeGreaterThan 0

            $twin = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ks3Skus) (New-KsNaTenant -AuditProfile @{ $script:ksUpn = $prompt } -Confirmed @()) -Scenarios $thisPair
            Assert-KsNaSameRun $twin $master 'the unconfirmed twin (this tree) against master''s own scenario 100'
            (Get-Ks3RowSavings $twin) | Should -Be $masterSavings

            $veto = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ks3Skus) (New-KsNaTenant -AuditProfile @{ $script:ksUpn = $prompt } -Confirmed @('copilot')) -Scenarios $thisPair
            ($veto.Tags -join ',') | Should -BeExactly 'COPILOT_ACTIVE' -Because '050 withdraws on the audit use and the verified prompt makes the holder active'
            (Select-KsNaRec $veto 'COPILOT_ACTIVE').Savings | Should -Be 0
            (Get-Ks3RowSavings $veto) | Should -BeLessOrEqual $masterSavings

            $watch = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ks3Skus) (New-KsNaTenant -AuditProfile @{ $script:ksUpn = $interactions } -Confirmed @('copilot')) -Scenarios $thisPair
            ($watch.Tags -join ',') | Should -BeExactly 'COPILOT_WATCHLIST' -Because '050 withdraws on the audit use; Copilot interactions without a verified prompt are workload activity, not Copilot use'
            (Select-KsNaRec $watch 'COPILOT_WATCHLIST').Savings | Should -Be 0
            (Get-Ks3RowSavings $watch) | Should -BeLessOrEqual $masterSavings
        }
    }

    Context 'an idle Copilot GUEST beside 125 (100 runs first, so 125 nets 100''s claim): the veto withdraws the reclaim and 125 books what it had netted -- the row does not move' {
        It 'a guest <Kind>: the unconfirmed twin is master''s two cards byte for byte; a confirmed verified prompt or confirmed Copilot interactions replace the reclaim by a Savings-0 card and the guest review books the whole figure; the row is master''s' -ForEach @(
            @{ Kind = 'with a mailbox' }
            @{ Kind = 'with no mailbox' }
        ) {
            $prompt = @{ CopilotInteractions = 12; CopilotPrompts = 9; CopilotPromptsVerified = $true; CopilotDaysActive = 5; CopilotDaysVerified = $true; CopilotHosts = 'Teams 7; Word 3; Chat 2'; CopilotGroundedInteractions = 4 }
            $interactions = @{ CopilotInteractions = 12 }
            $masterChain = @($script:ks3Master100) + $script:ksGuestOnly125
            $thisChain = @($script:ks3This100) + $script:ksGuestOnly125
            # Master's scenario writes amounts in the host culture and this tree's writes them invariant (finding 05b), so the twin runs under the invariant culture.
            $thread = [System.Threading.Thread]::CurrentThread; $saved = $thread.CurrentCulture
            try {
                $thread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
                $master = Get-KsNaRun (New-Ks3GuestSeat -Kind $Kind) (New-KsNaTenant -NoAudit) -Scenarios $masterChain
            } finally { $thread.CurrentCulture = $saved }
            ($master.Tags -join ',') | Should -BeExactly 'COPILOT_RECLAIM,GUEST_REVIEW' -Because 'non-vacuity: master books the reclaim of the idle Copilot guest and the guest review beside it'
            $masterReclaim = Select-KsNaRec $master 'COPILOT_RECLAIM'
            $masterReclaim.Savings | Should -BeGreaterThan 0
            $masterSavings = Get-Ks3RowSavings $master

            $twin = Get-KsNaRun (New-Ks3GuestSeat -Kind $Kind) (New-KsNaTenant -AuditProfile @{ $script:ksUpn = $prompt } -Confirmed @()) -Scenarios $thisChain
            Assert-KsNaSameRun $twin $master 'the unconfirmed guest twin against master''s own scenario 100'
            (Get-Ks3RowSavings $twin) | Should -Be $masterSavings

            foreach ($case in @(@{ Name = 'a verified prompt'; Entry = $prompt; Tag = 'COPILOT_ACTIVE' }, @{ Name = 'Copilot interactions without a verified prompt'; Entry = $interactions; Tag = 'COPILOT_WATCHLIST' })) {
                $hit = Get-KsNaRun (New-Ks3GuestSeat -Kind $Kind) (New-KsNaTenant -AuditProfile @{ $script:ksUpn = $case.Entry } -Confirmed @('copilot')) -Scenarios $thisChain
                ($hit.Tags -join ',') | Should -BeExactly "$($case.Tag),GUEST_REVIEW" -Because "$($case.Name): the reclaim is withdrawn, the guest review stays"
                (Select-KsNaRec $hit $case.Tag).Savings | Should -Be 0
                (Select-KsNaRec $hit 'GUEST_REVIEW').Savings | Should -BeGreaterThan 0
                # the cascade, measured: with the reclaim gone 125 books the figure it had netted off the claim, so the row is the one master books -- and never higher
                $hitSavings = Get-Ks3RowSavings $hit
                $hitSavings | Should -BeLessOrEqual $masterSavings -Because "$($case.Name) on a guest $Kind : money moves down only"
                $hitSavings | Should -Be $masterSavings -Because "$($case.Name) on a guest $Kind : 125 re-books exactly what 100's claim had taken out of its figure"
            }
        }
    }
}



# ---- Task 4 (090 / 091 / 125 / 095 / 080 / 081 / 265) Describes go below this line ----

Describe 'Task 4 (PR 3) -- the seven scenario consumers call the PR 3 readers where the plan puts them (source pins read off the AST: 090 and 091 the Teams host term, 095 the audit sentence, 080, 081 and 265 the F1 block)' {
    BeforeAll {
        # The parsed source of one scenario file, its tokens kept (the lockstep comment is read off them).
        function script:Get-KsT4Source {
            param([string]$File)
            $tokens = $null
            $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path (Join-Path $script:ksRoot 'scenarios') $File), [ref]$tokens, [ref]$errors)
            @($errors).Count | Should -Be 0 -Because "$File must parse for its calls to be read"
            return [pscustomobject]@{ Ast = $ast; Tokens = $tokens }
        }
        # The commands of one name in a parsed source, as normalised text (white space folded).
        function script:Get-KsT4Calls {
            param($Ast, [string]$Name)
            return @($Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq $Name }, $true) | ForEach-Object { $_.Extent.Text -replace '\s+', ' ' })
        }
        # How many times a variable is mentioned in a parsed source (an assignment's left side is a mention too).
        function script:Get-KsT4Mentions {
            param($Ast, [string]$Variable)
            return @($Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.VariableExpressionAst] -and $node.VariablePath.UserPath -eq $Variable }, $true)).Count
        }
    }

    It '<File>: the zero-Teams gate carries Get-AuditLogCopilotHostCount exactly once, as -Ctx $ctx -Tenant $tenant -Host ''Teams'', and it is the LAST operand of the gate (decision D2)' -ForEach @(
        @{ File = '090-TeamsUnbundling.ps1' }
        @{ File = '091-TeamsStandaloneShelfware.ps1' }
        @{ File = '256-ExoOnlyDowngrade.ps1' }
    ) {
        $source = Get-KsT4Source $File
        $calls = @(Get-KsT4Calls $source.Ast 'Get-AuditLogCopilotHostCount')
        $calls.Count | Should -Be 1 -Because "$File reads the Teams host count once, in the gate"
        $calls[0] | Should -BeExactly "Get-AuditLogCopilotHostCount -Ctx `$ctx -Tenant `$tenant -Host 'Teams'" -Because 'the exact host label Teams, never a pattern, never the aggregated Chat label'
        $gates = @($source.Ast.FindAll({ param($node)
                    $node -is [System.Management.Automation.Language.IfStatementAst] -and $node.Clauses[0].Item1.Extent.Text.Contains('TeamsPlatStr') -and $node.Clauses[0].Item1.Extent.Text.Contains('TeamsMeetingsOrganized') }, $true))
        $gates.Count | Should -Be 1 -Because 'non-vacuity: the file has exactly one zero-Teams gate (the Teams client, platform and organiser terms of BF-057)'
        $condition = $gates[0].Clauses[0].Item1
        $condition.Extent.Text | Should -BeLike '*Get-AuditLogCopilotHostCount*' -Because 'the call is inside the gate'
        $top = $condition.PipelineElements[0].Expression
        $top | Should -BeOfType ([System.Management.Automation.Language.BinaryExpressionAst]) -Because 'the gate is a chain of -or terms'
        ($top.Right.Extent.Text -replace '\s+', ' ') | Should -BeExactly "((Get-AuditLogCopilotHostCount -Ctx `$ctx -Tenant `$tenant -Host 'Teams') -gt 0)" -Because 'the Teams host term is the gate''s LAST operand, as the plan words it'
        # the six terms that were there before it are all still in the gate
        foreach ($term in 'TeamsTotal', 'TeamsUsesDesktop', 'TeamsUsesWeb', 'TeamsUsesMobile', 'TeamsPlatStr', 'TeamsMeetingsOrganized') { $condition.Extent.Text | Should -BeLike "*$term*" -Because "the PR 3 term joins the gate, it does not replace $term" }
    }

    It '090, 091 and 256 carry the SAME comment sentence for the Teams host term (lockstep, the BF-057 comment): three comment lines, word for word' {
        $blocks = foreach ($file in @('090-TeamsUnbundling.ps1', '091-TeamsStandaloneShelfware.ps1', '256-ExoOnlyDowngrade.ps1')) {
            $source = Get-KsT4Source $file
            $comments = @($source.Tokens | Where-Object { $_.Kind -eq [System.Management.Automation.Language.TokenKind]::Comment })
            $start = -1
            for ($index = 0; $index -lt $comments.Count; $index++) { if ($comments[$index].Text -like '# Audit log (PR 3, plan decision D2*') { $start = $index; break } }
            $start | Should -BeGreaterOrEqual 0 -Because "$file carries the D2 sentence in its BF-057 comment"
            $lines = [System.Collections.Generic.List[string]]::new()
            $lines.Add($comments[$start].Text.Trim())
            $next = $start + 1
            while ($next -lt $comments.Count -and $comments[$next].Extent.StartLineNumber -eq ($comments[$next - 1].Extent.StartLineNumber + 1)) { $lines.Add($comments[$next].Text.Trim()); $next++ }
            , @($lines)
        }
        @($blocks).Count | Should -Be 3
        $blocks[0].Count | Should -BeGreaterOrEqual 3 -Because 'the sentence is spelled over its comment lines'
        ($blocks[0] -join "`n") | Should -BeExactly ($blocks[1] -join "`n") -Because 'the same words in 090 and 091'
        ($blocks[0] -join "`n") | Should -BeExactly ($blocks[2] -join "`n") -Because 'and the same words in 256, the third file whose gate reads the Teams host'
        ($blocks[0] -join ' ') | Should -BeLike '*the exact host label Teams*' -Because 'the sentence names the label rule'
    }

    It '095: the audit item is asked once, as -Ctx $ctx -Tenant $tenant (the whole item), and EVERY site that carries the activity note carries the audit sentence right after it -- seventeen sites, never an eighteenth without it' {
        $source = Get-KsT4Source '095-Shelfware.ps1'
        $calls = @(Get-KsT4Calls $source.Ast 'Get-AuditLogUseItem')
        $calls.Count | Should -Be 1
        $calls[0] | Should -BeExactly 'Get-AuditLogUseItem -Ctx $ctx -Tenant $tenant'
        $strings = @($source.Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.ExpandableStringExpressionAst] }, $true))
        $carriers = @($strings | Where-Object { $_.Extent.Text.Contains('$swActNote') })
        $carriers.Count | Should -Be 17 -Because 'non-vacuity: seventeen strings carry the activity note (the plan listed ten lines; the catalogue''s generic branches add two more; the per-window grace adds one deferred card per arm, four more; Planner Plan 1 adds one)'
        foreach ($carrier in $carriers) {
            ([regex]::Matches($carrier.Extent.Text, [regex]::Escape('$swActNote'))).Count | Should -Be 1 -Because 'each site mentions the note once'
            $carrier.Extent.Text | Should -BeLike '*$swActNote$swAuditNote095*' -Because "this site must carry the audit sentence right after the activity note: $($carrier.Extent.StartLineNumber)"
        }
        (Get-KsT4Mentions $source.Ast 'swAuditNote095') | Should -Be 18 -Because 'one assignment and the seventeen sites: the sentence stands nowhere else'
        (Get-KsT4Mentions $source.Ast 'swActNote') | Should -Be 18 -Because 'one assignment and the seventeen sites'
    }

    It '<File>: the F1 block reader is asked exactly once, as -Ctx $ctx -Tenant $tenant -SourceSku and the HELD source spelling, and its result stands in the F1 gate and nowhere else but where the plan puts it (decision D1)' -ForEach @(
        @{ File = '080-FrontlinePipeline.ps1'; Variable = 'authoringBlocks080'; Held = '$userPremiumSku'; Mentions = 2 }
        @{ File = '081-BusinessToFrontline.ps1'; Variable = 'authoringBlocks081'; Held = '$sourceSku'; Mentions = 2 }
        @{ File = '265-F3ToF1Downgrade.ps1'; Variable = 'authoringBlocks265'; Held = '$userF3'; Mentions = 4 }
    ) {
        $parsed = Get-KsT4Source $File
        $calls = @(Get-KsT4Calls $parsed.Ast 'Test-AuditLogAgentAuthoringBlocksF1')
        $calls.Count | Should -Be 1
        $calls[0] | Should -BeExactly "Test-AuditLogAgentAuthoringBlocksF1 -Ctx `$ctx -Tenant `$tenant -SourceSku $Held" -Because 'the HELD source spelling (a canonical or literal source would read another licence''s off entry)'
        (Get-KsT4Mentions $parsed.Ast $Variable) | Should -Be $Mentions -Because "$Variable is assigned once and read only at the sites the plan names (the F3 arms of 080 and 081 carry no new sentence; 265 reads it in its confidence, its figure and its closing voice)"
    }

    It '080 and 081: the F1 gate ends in -not and the block variable, so a block sends the seat to the F3 target the file already resolves' {
        $source080 = Get-KsT4Source '080-FrontlinePipeline.ps1'
        $gates = @($source080.Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.IfStatementAst] -and $node.Clauses[0].Item1.Extent.Text.Contains('$ppUse080.State -ne') }, $true))
        $gates.Count | Should -Be 1
        ($gates[0].Clauses[0].Item1.Extent.Text -replace '\s+', ' ') | Should -BeLike "*-and `$ppUse080.State -ne 'Positive' -and -not `$authoringBlocks080" -Because 'the condition of the if, without its own parentheses'
        $source081 = Get-KsT4Source '081-BusinessToFrontline.ps1'
        $assignments = @($source081.Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$isF1' }, $true))
        $assignments.Count | Should -Be 1
        ($assignments[0].Right.Extent.Text -replace '\s+', ' ') | Should -BeLike "*-and `$ppUse081.State -ne 'Positive' -and -not `$authoringBlocks081)"
    }

    It '265: the block zeroes the figure and demotes to Review (the zero-fork voice is decided with the savings); the evidence is the F1 rights reader asked twice -- plain beside a Power Platform positive, -AuthoringOnly otherwise -- never Get-AuditLogUseItem (a family scope names the chat counts), never a metric name' {
        $source = Get-KsT4Source '265-F3ToF1Downgrade.ps1'
        foreach ($name in 'confidence', 'bookedSavings') {
            $assignments = @($source.Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq ('$' + $name) }, $true))
            $assignments.Count | Should -Be 1
            ($assignments[0].Right.Extent.Text -replace '\s+', ' ') | Should -BeLike '*-or $authoringBlocks265) *' -Because "the block is the last term of `$$name"
        }
        @(Get-KsT4Calls $source.Ast 'Get-AuditLogUseItem').Count | Should -Be 0 -Because 'chat never blocks F1 (owner 2026-10-23): the closing must not be able to name it, and the use item is the one reader that can (a family scope is not an authoring scope)'
        $calls = @(Get-KsT4Calls $source.Ast 'Get-AuditLogF1RightsItem')
        $calls.Count | Should -Be 2 -Because 'the closing voice asks for the evidence twice: over the three F1 rights beside a Power Platform positive, over the authoring metric alone otherwise'
        @($calls | Sort-Object) | Should -Be @('Get-AuditLogF1RightsItem -Ctx $ctx -Tenant $tenant', 'Get-AuditLogF1RightsItem -Ctx $ctx -Tenant $tenant -AuthoringOnly' | Sort-Object)
        # which call sits in which arm: the if/else on the Power Platform positive inside the authoring arm (the outer chain's elseif has four clauses and a different first condition)
        $arms = @($source.Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.IfStatementAst] -and $node.Clauses.Count -eq 1 -and $null -ne $node.ElseClause -and ($node.Clauses[0].Item1.Extent.Text -replace '\s+', '') -eq '$ppPositive265' }, $true))
        $arms.Count | Should -Be 1 -Because 'non-vacuity: the authoring arm holds exactly one if/else on the Power Platform positive'
        @(Get-KsT4Calls $arms[0].Clauses[0].Item2 'Get-AuditLogF1RightsItem') | Should -Be @('Get-AuditLogF1RightsItem -Ctx $ctx -Tenant $tenant') -Because 'beside a Power Platform positive the evidence is over the launches, the flow events and the authoring events'
        @(Get-KsT4Calls $arms[0].ElseClause 'Get-AuditLogF1RightsItem') | Should -Be @('Get-AuditLogF1RightsItem -Ctx $ctx -Tenant $tenant -AuthoringOnly') -Because 'authoring alone: the one metric the block rests on'
        ($source.Ast.Extent.Text -match 'PpAgentAuthoringEvents') | Should -BeFalse -Because 'a scenario never names the authoring metric: the F1 rights reader owns it'
    }
}

