using module ..\modules\Classes.psm1
Set-StrictMode -Version Latest

# AuditLogKeepSignals.Tests.ps1 -- audit-log collector PR 2 ("keep signals and hedges"): the first consumers of the audit-log fields PR 1 collects.
#
# This container starts with Task 2 of the plan: the confirmation gate, the positive reader, the eligibility rule and the state helper.
#   * AuditLogCollection's confirmation list (Get-AuditLogConfirmedFamilies): empty today, a literal, a copy, with the criteria written beside it.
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
# (a separate flag at its money guard, never a term of the absorbing-claimant flag and never a top-of-Evaluate return).
# Later tasks add their own Describes below (080 and 081, 265, 125).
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

    # A TenantContext carrying the audit-log keys the way the orchestrator threads them. -Confirmed $null leaves the key OUT; @() is the real, empty list of today.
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
        $context.UPN = $Upn
        Set-AuditLogContextFields -Ctx $context -Upn $Upn -Tenant $Tenant
        return $context
    }

    # A fresh context with the named counts set DIRECTLY (nothing stamped them), the way a test or a trait can put a count on a context.
    function script:New-KsBareContext {
        param([hashtable]$Counts = @{})
        $context = [UserContext]::new()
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
            SkuData                   = $script:ksNaSku
            AvailableData             = $available
            ReportPeriod              = 'D90'
            InactiveSignInDays        = $InactiveSignInDays
            MdoCoverageChecked        = $true
            BusinessFamilyProvisioned = 0
            UserDisabledPlansMap      = @{ $script:ksUpn = @() }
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
        # The copy test sets the module's own list; whatever happened, the list is empty again.
        InModuleScope AuditLogCollection { $script:AuditLogConfirmedFamilies = [string[]]@() }
    }

    It 'lists no family today: the first probe run returned no record, so no family has met its criteria' {
        @(Get-AuditLogConfirmedFamilies).Count | Should -Be 0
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
            InModuleScope AuditLogCollection { $script:AuditLogConfirmedFamilies = [string[]]@() }
        }
    }
    It 'is a literal in the module that nothing else assigns, so a family can join only by a commit that edits it' {
        $script:ksModuleParseErrors.Count | Should -Be 0 -Because 'the module must parse for its assignments to be read'
        $assignments = @($script:ksModuleAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$script:AuditLogConfirmedFamilies' }, $true))
        $assignments.Count | Should -Be 1 -Because 'one assignment, no += and no second write anywhere in the module'
        $assignments[0].Operator | Should -Be ([System.Management.Automation.Language.TokenKind]::Equals)
        $assignments[0].Right.Extent.Text | Should -BeExactly '[string[]]@()' -Because 'the shipped list is the empty literal; a confirming commit edits exactly this line'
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
    It 'CONTROL: the real, empty list of today and an absent key read alike -- no family is confirmed, whatever the collection read' {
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
}

Describe 'Test-AuditLogHumanUse -- the five counts' {
    It 'reads <Metric> alone as a person at work once <Family> is confirmed, and as nothing while it is not' -ForEach @(
        @{ Metric = 'PpAppLaunches'; Family = 'powerapps' }
        @{ Metric = 'PpFlowAuthoringEvents'; Family = 'flow' }
        @{ Metric = 'PpAgentInteractions'; Family = 'copilot' }
        @{ Metric = 'PpAgentAuthoringEvents'; Family = 'copilot' }
        @{ Metric = 'CopilotInteractions'; Family = 'copilot' }
    ) {
        $context = New-KsBareContext @{ $Metric = 1 }
        $confirmed = Test-AuditLogHumanUse -Ctx $context -Tenant (New-KsTenant -Confirmed @($Family))
        $confirmed | Should -BeOfType ([bool])
        $confirmed | Should -BeTrue -Because "$Metric of 1 in a confirmed $Family family"
        $others = @('powerapps', 'flow', 'copilot') | Where-Object { $_ -ne $Family }
        $unconfirmed = Test-AuditLogHumanUse -Ctx $context -Tenant (New-KsTenant -Confirmed $others)
        $unconfirmed | Should -BeOfType ([bool])
        $unconfirmed | Should -BeFalse -Because "$Family is not on the list, however many other families are"
        (Test-AuditLogHumanUse -Ctx $context -Tenant (New-KsTenant -Confirmed @())) | Should -BeFalse -Because 'the real, empty list'
        (Test-AuditLogHumanUse -Ctx $context -Tenant (New-KsTenant -Confirmed $null)) | Should -BeFalse -Because 'no list at all'
    }
    It 'reads a count of 1, 3 and the numeric texts "3" and " 3 " as positive, and never a 0, a blank, an unreadable or a negative value, for any of the five' {
        $metrics = @(
            @{ Metric = 'PpAppLaunches'; Family = 'powerapps' }, @{ Metric = 'PpFlowAuthoringEvents'; Family = 'flow' }, @{ Metric = 'PpAgentInteractions'; Family = 'copilot' },
            @{ Metric = 'PpAgentAuthoringEvents'; Family = 'copilot' }, @{ Metric = 'CopilotInteractions'; Family = 'copilot' })
        $tenant = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot')
        $positives = @(1, 3, '3', ' 3 ', [long]7)
        $neverPositive = @(0, '', '   ', 'abc', -1, '-1', 3.5, '3.5', '1,234', $null, $true, $false, @(), @(3), @{ n = 3 }, [long]3000000000, '3 apples')
        $checked = 0
        foreach ($entry in $metrics) {
            foreach ($value in $positives) {
                $answer = Test-AuditLogHumanUse -Ctx (New-KsBareContext @{ $entry.Metric = $value }) -Tenant $tenant
                $answer | Should -BeOfType ([bool])
                $answer | Should -BeTrue -Because "$($entry.Metric) = '$value' is a positive count"
                $checked++
            }
            foreach ($value in $neverPositive) {
                $answer = Test-AuditLogHumanUse -Ctx (New-KsBareContext @{ $entry.Metric = $value }) -Tenant $tenant
                $answer | Should -BeOfType ([bool])
                $answer | Should -BeFalse -Because "$($entry.Metric) = '$value' is no positive count"
                $checked++
            }
        }
        $checked | Should -Be 110 -Because 'non-vacuity: 5 metrics x (5 positive + 17 never-positive) values were decided'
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
    It 'words <Metric> at one and at many: "<One>" / "<Many>"' -ForEach @(
        @{ Metric = 'PpAppLaunches'; Family = 'powerapps'; One = '1 Power Apps launch'; Many = '3 Power Apps launches' }
        @{ Metric = 'PpFlowAuthoringEvents'; Family = 'flow'; One = '1 flow authoring event'; Many = '3 flow authoring events' }
        @{ Metric = 'PpAgentInteractions'; Family = 'copilot'; One = '1 agent interaction'; Many = '3 agent interactions' }
        @{ Metric = 'PpAgentAuthoringEvents'; Family = 'copilot'; One = '1 agent authoring event'; Many = '3 agent authoring events' }
        @{ Metric = 'CopilotInteractions'; Family = 'copilot'; One = '1 Copilot interaction'; Many = '3 Copilot interactions' }
    ) {
        $tenant = New-KsTenant -Confirmed @($Family)
        (Get-AuditLogUseItem -Ctx (New-KsBareContext @{ $Metric = 1 }) -Tenant $tenant) | Should -BeExactly "$One observed in the last 90 days"
        (Get-AuditLogUseItem -Ctx (New-KsBareContext @{ $Metric = 3 }) -Tenant $tenant) | Should -BeExactly "$Many observed in the last 90 days"
    }
    It 'joins the legs "A, B and C" in the fixed order -- launches, flow authoring, agent interactions, agent authoring, Copilot interactions' {
        $tenant = New-KsTenant -Confirmed @('powerapps', 'flow', 'copilot')
        $all = New-KsBareContext @{ PpAppLaunches = 3; PpFlowAuthoringEvents = 2; PpAgentInteractions = 4; PpAgentAuthoringEvents = 1; CopilotInteractions = 5 }
        (Get-AuditLogUseItem -Ctx $all -Tenant $tenant) | Should -BeExactly '3 Power Apps launches, 2 flow authoring events, 4 agent interactions, 1 agent authoring event and 5 Copilot interactions observed in the last 90 days'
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
            @{ Name = 'agent interactions and agent authoring'; Families = @('copilot'); Counts = @{ PpAgentInteractions = 4; PpAgentAuthoringEvents = 1 }; Use = '4 agent interactions and 1 agent authoring event observed in the last 90 days' }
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

    # The five legs: the profile key the stamper reads, the context property it writes, the family that confirms it and the count phrase at three.
    $ksLegs = @(
        @{ Entry = 'AppLaunches'; Prop = 'PpAppLaunches'; Family = 'powerapps'; Many = '3 Power Apps launches' }
        @{ Entry = 'FlowAuthoringEvents'; Prop = 'PpFlowAuthoringEvents'; Family = 'flow'; Many = '3 flow authoring events' }
        @{ Entry = 'AgentInteractions'; Prop = 'PpAgentInteractions'; Family = 'copilot'; Many = '3 agent interactions' }
        @{ Entry = 'AgentAuthoringEvents'; Prop = 'PpAgentAuthoringEvents'; Family = 'copilot'; Many = '3 agent authoring events' }
        @{ Entry = 'CopilotInteractions'; Prop = 'CopilotInteractions'; Family = 'copilot'; Many = '3 Copilot interactions' }
    )

    It 'adds <Entry> alone as ONE item once <Family> is confirmed, through the real stamper: "<Many> observed in the last 90 days"' -ForEach $ksLegs {
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ $Entry = 3 } } -Confirmed @($Family)
        $context = New-KsContext $tenant
        Assert-KsInt $context.$Prop 3 $Prop
        $items = @(Get-HumanAppUseEvidence -Ctx $context -Tenant $tenant)
        $items.Count | Should -Be 1 -Because 'nothing but the audit log was measured, and it is one item'
        $items[0] | Should -BeOfType ([string])
        $items[0] | Should -BeExactly "$Many observed in the last 90 days"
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
        # CONTROL: the same context under today's real, empty confirmation list gives no item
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
        # CONTROL: confirm the family and the same profile gives the item
        $good = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ $Entry = 3 } } -Confirmed @($Family)
        @(Get-HumanAppUseEvidence -Ctx (New-KsContext $good) -Tenant $good).Count | Should -Be 1
    }

    It 'shares ONE item between confirmed legs, in the fixed order: <Name>' -ForEach @(
        @{ Name = 'launches and flow authoring'; Counts = @{ AppLaunches = 3; FlowAuthoringEvents = 2 }; Item = '3 Power Apps launches and 2 flow authoring events observed in the last 90 days' }
        @{ Name = 'flow authoring, agent interactions and agent authoring (entered in another order)'; Counts = @{ AgentAuthoringEvents = 1; AgentInteractions = 4; FlowAuthoringEvents = 2 }; Item = '2 flow authoring events, 4 agent interactions and 1 agent authoring event observed in the last 90 days' }
        @{ Name = 'all five legs'; Counts = @{ CopilotInteractions = 5; AgentAuthoringEvents = 1; AgentInteractions = 4; FlowAuthoringEvents = 2; AppLaunches = 3 }; Item = '3 Power Apps launches, 2 flow authoring events, 4 agent interactions, 1 agent authoring event and 5 Copilot interactions observed in the last 90 days' }
    ) {
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = $Counts } -Confirmed @('powerapps', 'flow', 'copilot')
        $context = New-KsContext $tenant
        $items = @(Get-HumanAppUseEvidence -Ctx $context -Tenant $tenant)
        $items.Count | Should -Be 1 -Because 'the legs share one item, so 130 and 135 list the audit log once'
        $items[0] | Should -BeExactly $Item
    }

    It 'names a confirmed leg beside an unconfirmed one by the confirmed leg only: <Name>' -ForEach @(
        @{ Name = 'launches confirmed, flow and agents not'; Confirmed = @('powerapps'); Item = '3 Power Apps launches observed in the last 90 days' }
        @{ Name = 'flow confirmed, launches and agents not'; Confirmed = @('flow'); Item = '2 flow authoring events observed in the last 90 days' }
        @{ Name = 'copilot confirmed, launches and flow not'; Confirmed = @('copilot'); Item = '4 agent interactions observed in the last 90 days' }
    ) {
        $tenant = New-KsTenant -AuditProfile @{ $script:ksUpn = @{ AppLaunches = 3; FlowAuthoringEvents = 2; AgentInteractions = 4 } } -Confirmed $Confirmed
        $context = New-KsContext $tenant
        Assert-KsInt $context.PpAppLaunches 3 'PpAppLaunches (all three are stamped)'
        Assert-KsInt $context.PpFlowAuthoringEvents 2 'PpFlowAuthoringEvents'
        Assert-KsInt $context.PpAgentInteractions 4 'PpAgentInteractions'
        $items = @(Get-HumanAppUseEvidence -Ctx $context -Tenant $tenant)
        $items.Count | Should -Be 1
        $items[0] | Should -BeExactly $Item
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
            $tenant['AvailableData'] = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            $tenant['ReportPeriod'] = 'D90'
            $tenant['InactiveSignInDays'] = 30
            $tenant['MdoCoverageChecked'] = $true
            $tenant['BusinessFamilyProvisioned'] = 0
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

    $ksChainLegs = @(
        @{ Name = 'a Power Apps launch'; Entry = 'AppLaunches'; Prop = 'PpAppLaunches'; Family = 'powerapps'; Many = '3 Power Apps launches' }
        @{ Name = 'a flow authoring event'; Entry = 'FlowAuthoringEvents'; Prop = 'PpFlowAuthoringEvents'; Family = 'flow'; Many = '3 flow authoring events' }
        @{ Name = 'an agent interaction'; Entry = 'AgentInteractions'; Prop = 'PpAgentInteractions'; Family = 'copilot'; Many = '3 agent interactions' }
        @{ Name = 'an agent authoring event'; Entry = 'AgentAuthoringEvents'; Prop = 'PpAgentAuthoringEvents'; Family = 'copilot'; Many = '3 agent authoring events' }
        @{ Name = 'a Copilot interaction'; Entry = 'CopilotInteractions'; Prop = 'CopilotInteractions'; Family = 'copilot'; Many = '3 Copilot interactions' }
    )

    It '130 on a legacy-protocol seat: <Name>, once its family is confirmed, zeroes the figure at Review and the card names it -- the seat without the trait and the unconfirmed twin book as on master' -ForEach $ksChainLegs {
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
            foreach ($leg in $ksChainLegs) { @{ Arm = $arm.Arm; Forward = $arm.Forward; Clause = $arm.Clause; Name = $leg.Name; Entry = $leg.Entry; Prop = $leg.Prop; Family = $leg.Family; Many = $leg.Many } }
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
}

Describe 'Task 4 -- 050 reads the audit log: its activity gate and its passive-sync exclusion (the real Evaluate; the confirmed seat, its unconfirmed twin and the seat with no audit data)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Initialize-KsNa
    }

    # The five counts the audit predicate reads: the profile key the stamper reads, the context property it writes, the family that confirms it and the value the fixture uses.
    $ksNaLegs = @(
        @{ Name = 'a Power Apps launch'; Entry = 'AppLaunches'; Prop = 'PpAppLaunches'; Family = 'powerapps'; Value = 3 }
        @{ Name = 'a flow authoring event'; Entry = 'FlowAuthoringEvents'; Prop = 'PpFlowAuthoringEvents'; Family = 'flow'; Value = 2 }
        @{ Name = 'an agent authoring event'; Entry = 'AgentAuthoringEvents'; Prop = 'PpAgentAuthoringEvents'; Family = 'copilot'; Value = 1 }
        @{ Name = 'an agent interaction'; Entry = 'AgentInteractions'; Prop = 'PpAgentInteractions'; Family = 'copilot'; Value = 4 }
        @{ Name = 'a Copilot interaction'; Entry = 'CopilotInteractions'; Prop = 'CopilotInteractions'; Family = 'copilot'; Value = 5 }
    )
    $ksNaGateCases = foreach ($gateArm in @('removal', 'rightsize')) {
        foreach ($leg in $ksNaLegs) { @{ Arm = $gateArm; Name = $leg.Name; Entry = $leg.Entry; Prop = $leg.Prop; Family = $leg.Family; Value = $leg.Value } }
    }
    # BACKGROUND_SYNC has three arms; the sign-in age and the tenant's inactivity threshold put a sync-only seat on each (050 reads a sign-in within 30 days as "recent", and a seat is dormant
    # from the run's -InactiveSignInDays: a sign-in 45 days ago needs a threshold above 45 to be neither recent nor dormant, which is the grid trait syncStaleSignIn).
    $ksNaSyncArms = @(
        @{ SyncArm = 'the 10-day Review arm'; SignIn = 10; Inactive = 30; Unmeasured = $false; Tier = 2; Booked = $false; Lead = 'which contradicts the abandoned-device reading this pattern usually indicates' }
        @{ SyncArm = 'the apps-unmeasured Review arm'; SignIn = 45; Inactive = 60; Unmeasured = $true; Tier = 2; Booked = $false; Lead = 'could not be measured this run (the Microsoft 365 Apps usage report was not collected)' }
        @{ SyncArm = 'the stale Tier-1 arm'; SignIn = 45; Inactive = 60; Unmeasured = $false; Tier = 1; Booked = $true; Lead = 'This usually indicates an abandoned, powered-on device.' }
    )
    $ksNaSyncCases = foreach ($syncArm in $ksNaSyncArms) {
        foreach ($leg in $ksNaLegs) {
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

    $ksNaLegs170 = @(
        @{ Name = 'a Power Apps launch'; Entry = 'AppLaunches'; Family = 'powerapps'; Value = 3; Phrase = '3 Power Apps launches' }
        @{ Name = 'a flow authoring event'; Entry = 'FlowAuthoringEvents'; Family = 'flow'; Value = 2; Phrase = '2 flow authoring events' }
        @{ Name = 'an agent authoring event'; Entry = 'AgentAuthoringEvents'; Family = 'copilot'; Value = 1; Phrase = '1 agent authoring event' }
        @{ Name = 'an agent interaction'; Entry = 'AgentInteractions'; Family = 'copilot'; Value = 4; Phrase = '4 agent interactions' }
        @{ Name = 'a Copilot interaction'; Entry = 'CopilotInteractions'; Family = 'copilot'; Value = 5; Phrase = '5 Copilot interactions' }
    )
    $ksNaR2Cases = foreach ($seatKind in @('sync', 'audit-only')) {
        foreach ($leg in $ksNaLegs170) { @{ SeatKind = $seatKind; Name = $leg.Name; Entry = $leg.Entry; Family = $leg.Family; Value = $leg.Value; Phrase = $leg.Phrase } }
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
        @{ State = 'loaded, the coverage stated, no family confirmed (the real state today)'; Case = 'unconfirmed'; Kind = 'unread'; Window = '' }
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
            'observed' { ' Note: user holds Power Apps Premium -- the audit log shows no Power Apps launch, flow authoring or agent event by this account ' + $Window + ', but it may not cover every environment. Flow runs and model-driven app use are not in the audit log, so review usage in the Power Platform admin center before ' + $action + '.' }
            'measured' { ' Note: user holds Power Apps Premium -- the audit log shows no Power Apps launch, flow authoring or agent event by this account ' + $Window + '. Flow runs and model-driven app use are not in the audit log, so verify those in the Power Platform admin center if the account relies on them.' }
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
    }

    # The five counts the audit predicate reads: the profile key the stamper reads, the context property it writes, the family that confirms it and the value the fixture uses.
    $ksCpLegs = @(
        @{ Name = 'a Power Apps launch'; Entry = 'AppLaunches'; Prop = 'PpAppLaunches'; Family = 'powerapps'; Value = 3 }
        @{ Name = 'a flow authoring event'; Entry = 'FlowAuthoringEvents'; Prop = 'PpFlowAuthoringEvents'; Family = 'flow'; Value = 2 }
        @{ Name = 'an agent authoring event'; Entry = 'AgentAuthoringEvents'; Prop = 'PpAgentAuthoringEvents'; Family = 'copilot'; Value = 1 }
        @{ Name = 'an agent interaction'; Entry = 'AgentInteractions'; Prop = 'PpAgentInteractions'; Family = 'copilot'; Value = 4 }
        @{ Name = 'a Copilot interaction'; Entry = 'CopilotInteractions'; Prop = 'CopilotInteractions'; Family = 'copilot'; Value = 5 }
    )
    $ksCpCases = foreach ($cpArm in @('removal', 'rightsize')) {
        foreach ($leg in $ksCpLegs) { @{ Arm = $cpArm; Name = $leg.Name; Entry = $leg.Entry; Prop = $leg.Prop; Family = $leg.Family; Value = $leg.Value } }
    }

    It '<Arm> arm: <Name>, once <Family> is confirmed, voids the reclaim of an idle Copilot seat -- 100 alone books nothing and beside 050 the seat has no card; the unconfirmed twin and the twin confirmed for another family are master''s cards' -ForEach $ksCpCases {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }

        # master, 100 alone: nothing claims the seat, so the reclaim books the whole add-on
        $master = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -NoAudit) -Scenarios $script:ksNaCopilotOnly
        ($master.Tags -join ',') | Should -BeExactly 'COPILOT_RECLAIM' -Because 'non-vacuity: with nothing else on the seat, 100 books the reclaim on this idle Copilot seat'
        $reclaim = Select-KsNaRec $master 'COPILOT_RECLAIM'
        $reclaim.Savings | Should -BeGreaterThan 0
        $reclaim.Confidence | Should -BeExactly 'High'
        $reclaim.Tier | Should -Be 2

        # 100 alone, the leg confirmed: the reclaim is void, and it was the only card 100 wrote for this seat
        $hit = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family)) -Scenarios $script:ksNaCopilotOnly
        Assert-KsInt $hit.Seat.$Prop $Value $Prop
        ($hit.Tags -contains 'COPILOT_RECLAIM') | Should -BeFalse -Because "$Name in a confirmed $Family family contradicts 'zero M365 workload activity'"
        $hit.Recs.Count | Should -Be 0 -Because 'the reclaim was the only card 100 wrote for this seat'

        # beside 050: master has 050's whole-licence card and 100 stands down on its presence; on audit use 050 withdraws it and 100 must not take its place with the add-on's money
        $pairBase = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -NoAudit) -Scenarios $script:ksNaCopilotPair
        ($pairBase.Tags -join ',') | Should -BeExactly 'NO_ACTIVITY' -Because 'non-vacuity: on master 050 books this seat and 100 stands down on its presence'
        $pair = Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family)) -Scenarios $script:ksNaCopilotPair
        Assert-KsInt $pair.Seat.$Prop $Value $Prop
        $pair.Recs.Count | Should -Be 0 -Because '050 withdraws its card on the audit use and 100 books no Copilot money in its place'
        @($pair.Recs | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0

        # the unconfirmed twin and the twin confirmed for another family are master's cards, byte for byte
        Assert-KsNaSameRun (Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @()) -Scenarios $script:ksNaCopilotOnly) $master 'the unconfirmed twin, 100 alone'
        Assert-KsNaSameRun (Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @()) -Scenarios $script:ksNaCopilotPair) $pairBase 'the unconfirmed twin, beside 050'
        $others = @('powerapps', 'flow', 'copilot') | Where-Object { $_ -ne $Family }
        Assert-KsNaSameRun (Get-KsNaRun (New-KsNaSeat -Arm $Arm -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed $others) -Scenarios $script:ksNaCopilotOnly) $master 'a twin whose family is not the confirmed one'
    }

    It 'the reclaim''s other forms are void too, for every form asserts "no M365 workload activity": <Form>' -ForEach @(
        @{ Form = 'the Copilot usage report unavailable (Review, no figure)'; Case = 'unmeasured'; Marker = 'the Copilot usage report was unavailable this run' }
        @{ Form = 'the account inside its onboarding window (Review, no figure)'; Case = 'onboarding'; Marker = 'still inside its onboarding window' }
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
        @($hit.Recs | Where-Object { $_.Tag -ne 'ONBOARDING_WATCH' }).Count | Should -Be 0 -Because 'the stub''s card is not 100''s; 100 writes nothing else for this seat'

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

    It 'an ACTIVE seat (it reads and writes mail) keeps master''s WATCHLIST card byte for byte when <Name> is confirmed: the stand-down is a guard on the reclaim, not a gate on the pipeline' -ForEach $ksCpLegs {
        $auditProfile = @{ $script:ksUpn = @{ $Entry = $Value } }
        $base = Get-KsNaRun (New-KsNaSeat -Arm rightsize -Skus $script:ksCpSkus) (New-KsNaTenant -NoAudit) -ByHand $script:ksCpActive -Scenarios $script:ksNaCopilotPair
        ($base.Tags -join ',') | Should -BeExactly 'COPILOT_WATCHLIST' -Because 'non-vacuity: an active seat with no Copilot usage is 100''s training candidate, and 050 does not fire on it'
        $hit = Get-KsNaRun (New-KsNaSeat -Arm rightsize -Skus $script:ksCpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @($Family)) -ByHand $script:ksCpActive -Scenarios $script:ksNaCopilotPair
        Assert-KsInt $hit.Seat.$Prop $Value $Prop
        Assert-KsNaSameRun $hit $base "$Name confirmed on an active seat"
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
        Assert-KsNaSameRun $hit $base "$Name confirmed on an active seat with Teams Premium"
    }

    It 'CONSEQUENCE of the separate flag (a design call): an idle seat with Teams Premium that the log shows at work gets the overlap card any active seat gets, and no reclaim; its unconfirmed twin is 050''s whole-licence card' {
        $auditProfile = @{ $script:ksUpn = @{ AppLaunches = 3 } }
        $active = Get-KsNaRun (New-KsNaSeat -Arm removal -Skus $script:ksCpTpSkus) (New-KsNaTenant -NoAudit) -ByHand $script:ksCpActive -Scenarios $script:ksNaCopilotPair
        $activeOverlap = Select-KsNaRec $active 'AI_ADDON_OVERLAP'
        $activeOverlap | Should -Not -BeNullOrEmpty -Because 'non-vacuity: an active seat with both add-ons gets the overlap card'

        $base = Get-KsNaRun (New-KsNaSeat -Arm removal -Skus $script:ksCpTpSkus) (New-KsNaTenant -NoAudit) -Scenarios $script:ksNaCopilotPair
        ($base.Tags -join ',') | Should -BeExactly 'NO_ACTIVITY' -Because 'non-vacuity: on master 050 books the whole licence of the idle seat and 100 stands down on its presence'

        $hit = Get-KsNaRun (New-KsNaSeat -Arm removal -Skus $script:ksCpTpSkus) (New-KsNaTenant -AuditProfile $auditProfile -Confirmed @('powerapps')) -Scenarios $script:ksNaCopilotPair
        ($hit.Tags -join ',') | Should -BeExactly 'AI_ADDON_OVERLAP' -Because '050 withdraws, the reclaim stands down on the audit use, and the overlap card (its premise is the meetings organized, not idleness) is the one an active seat gets'
        $overlap = Select-KsNaRec $hit 'AI_ADDON_OVERLAP'
        $overlap.Text | Should -BeExactly $activeOverlap.Text
        $overlap.Savings | Should -Be $activeOverlap.Savings
        $overlap.Confidence | Should -BeExactly 'High'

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

Describe 'No scenario reads the audit-log gate, a family block or a raw count itself' {
    It 'finds none of the gate''s functions, tenant keys or context counts in any scenario file -- they reach the audit log through the three shared helpers only' {
        $forbiddenCommands = @('Test-AuditLogAbsenceMeasurable', 'Test-AuditLogFamilyConfirmed', 'Get-AuditLogEligiblePositives', 'Get-AuditLogPositiveCount', 'Get-AuditLogConfirmedFamilies', 'Get-AuditLogFamilyFlag', 'Set-AuditLogContextFields')
        $forbiddenNames = @('AuditLogConfirmedFamilies', 'AuditLogFamilies', 'AuditLogProfile', 'AuditLogCoverageConfirmed', 'AuditLogIngestionEnabled', 'PpAppLaunches', 'PpFlowAuthoringEvents', 'PpAgentInteractions', 'PpAgentAuthoringEvents', 'CopilotInteractions')
        $files = @(Get-ChildItem -Path (Join-Path $script:ksRoot 'scenarios') -Filter '*.ps1' -File)
        $files.Count | Should -BeGreaterThan 50 -Because 'non-vacuity: the scenario files must be found'
        foreach ($file in $files) {
            $tokens = $null
            $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
            @($errors).Count | Should -Be 0 -Because "$($file.Name) must parse for its calls to be read"
            $commandNames = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() })
            foreach ($forbidden in $forbiddenCommands) { $commandNames | Should -Not -Contain $forbidden -Because "$($file.Name) must not call $forbidden" }
            $constants = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { $_.Value })
            foreach ($forbidden in $forbiddenNames) { $constants | Should -Not -Contain $forbidden -Because "$($file.Name) must not read $forbidden" }
        }
    }
}
