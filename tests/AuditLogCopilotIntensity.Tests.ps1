using module ..\modules\Classes.psm1
Set-StrictMode -Version Latest

# AuditLogCopilotIntensity.Tests.ps1 -- audit-log collector PR 3 ("Copilot intensity", prefix CI): the Copilot half of the audit-log evidence reaching the assessments.
#
# This container starts with Task 1 of the plan: the collector's day flag, the stamper's day rule and the six Copilot readers of Helpers.psm1.
#   * The collector (R4): the finalized profile entry carries CopilotDaysVerified, a real [bool] that is $true only when the user has a Microsoft 365 Copilot interaction and EVERY one
#     of them carried a readable timestamp. The stamper copies a positive day count only on a real $true (the way a zero prompt count needs CopilotPromptsVerified), so no exact
#     day range rests on a count the records could not fully date. Proved through the REAL store (New-AuditLogProfileStore, Add-AuditLogRecord, Complete-AuditLogProfile) and the REAL
#     stamper (Set-AuditLogContextFields).
#   * Test-AuditLogCopilotPromptVerified (THE veto), Get-AuditLogCopilotUse (a state, the stamped figures, the intensity sentence and the host sentence), Get-AuditLogCopilotHostCount,
#     Get-AuditLogCopilotSummaryState (the one tenant-wide state with the reason), the -Families and -Metrics scope of Get-AuditLogUseItem and Test-AuditLogAgentAuthoringBlocksF1
#     (two decisions in order, each with its own direction of doubt: the fifteen-cell table). Strict D1 governs every one of them: a family nobody confirmed is Unread everywhere.
#   * The two sentences are measured THROUGH THE DASHBOARD'S RENDERER (plan evidence E2c: the intensity sentence at its longest 26 words, the host sentence with the three longest labels 20).
#
# THE FIXTURE LIBRARY (file-level BeforeAll, below) is shared by Tasks 3 and 4, who add their Describes at the end of this file (markers at the bottom). Every name starts New-Ci, Invoke-Ci,
# Get-Ci, Measure-Ci or Assert-Ci; the parameters are documented above each function. The ones the later tasks need first:
#   New-CiTenant     a TenantContext carrying the audit-log keys the way the orchestrator threads them. Parameters: -Entry (one profile entry, put under the CI user), -AuditProfile (the whole
#                    profile; an explicit $null or a non-table value is passed as it is), -Confirmed (AuditLogConfirmedFamilies; $null leaves the key OUT, @() is the empty list, the real one until 2026-10-25),
#                    -Coverage, -Loaded, -Ingestion (a real bool, or $null = unread), -WindowDays, -Complete / -Observed / -DaysRead / -FamilyLoaded (the flags of EVERY family block),
#                    -Families (the whole AuditLogFamilies table), -OffMap (licence -> plan names switched off on it) with -OffMapUpn, -Extra (more TenantContext keys, merged last).
#   New-CiEntry      a profile entry as Complete-AuditLogProfile writes it, every key present, defaulting to a verified, confirmed-identity Copilot user; -Set overrides keys, -Without removes some.
#   New-CiContext    a [UserContext] stamped ONCE through the REAL Set-AuditLogContextFields from -Tenant. New-CiSeat does both: -Entry and -TenantArgs (splatted to New-CiTenant) give { Ctx; Tenant }.
#   New-CiBareContext  a [UserContext] with counts set DIRECTLY, nothing stamped (a count a test or a trait can put on a context).
#   New-CiMixedTenant  a tenant whose COPILOT family block differs from the block powerapps and flow share (-Copilot / -Others: the New-CiFamily parameters of each as a table), with the tenant-level
#                    AuditLogComplete / AuditLogDaysRead set the way the orchestrator sets them; -Entry and -TenantArgs as above. Every row that must show WHICH family's flags a reader reads uses it.
#   Invoke-CiScenario  runs ONE scenario file's REAL Evaluate block (loaded inside the ScenarioEngine module, as Import-Scenarios loads it) with -Ctx, -PriorResults and -Tenant and returns what
#                    it returns; an error inside the block FAILS the test (Invoke-Scenarios would swallow it as a skipped scenario). -ScenarioFile is a name under scenarios/ or a full path.
#                    Get-CiScenarioDefinition returns the definition itself (Tag, Priority, Evaluate).
#   Invoke-CiRender  renders card texts through the REAL dashboard chain (the page M365-Heatmap.ps1 emits, its formatRec lifted and run in node); needs node.
# Pester keeps ONE BeforeAll per block, so the library lives in the single file-level BeforeAll and a Describe adds nothing to it.
#
# Every value that matters is pinned BY TYPE: `'' | Should -Be 0` passes and `Should -BeFalse` accepts $null (measured on Pester 5.7.1), so a measured zero is an [int], a blank an empty
# [string] and a decision a [bool], each asserted with -BeOfType. Every fixture is synthetic (contoso.com); the profile key is testuser@contoso.com.
# Mutants: ~/.claude/tools/mutants/AuditLogCopilotIntensity-T1.mutants.ps1 (CI-1 .. CI-29).
# 2026-10-25, the confirming commit (flow and copilot confirmed): the metric PpAgentInteractions (Copilot Studio agent interactions) is HELD, so its positive is never eligible -- not human use, not in
# the evidence phrase, not a Positive of the Power Platform clause. Every case below that used a Copilot Studio agent interaction therefore names the other counts only, and a seat with that count alone
# is the seat with no audit data (an idle holder is master's reclaim, an active one master's watchlist card); the count is still kept on the context (retention is not eligibility), and the generic paths
# are carried by non-held metrics of the same family (agent authoring, Copilot interactions, first-party agent interactions).

# Top-level variables are discovery-phase only in Pester 5, so the run phase asks again (in the BeforeAll below).
$script:ciHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)

BeforeAll {
    Set-StrictMode -Version Latest
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\AuditLogCollection.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:ciRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:ciUpn = 'testuser@contoso.com'
    $script:ciHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)
    # The identity of a Microsoft 365 Copilot interaction as Learn writes it, and of a Copilot Studio agent (a made-up application id).
    $script:ciIdentity = 'Copilot.MicrosoftCopilot.Microsoft365Copilot'
    $script:ciStudio = 'Copilot.Studio.f4d97b45-1deb-40ce-9004-b473b79eab85'
    $script:ciNow = [datetime]::new(2026, 10, 18, 12, 0, 0, [System.DateTimeKind]::Utc)
    $script:ciAll = @('powerapps', 'flow', 'copilot')

    # ---- tenants, entries, contexts -----------------------------------------------------------------------------------------------------------------------------------
    # One family block as the drain returns it.
    function script:New-CiFamily {
        param([bool]$Complete = $true, [bool]$Observed = $true, [int]$DaysRead = 90, [bool]$Loaded = $true)
        return @{ Loaded = $Loaded; Complete = $Complete; PipelineObserved = $Observed; DaysRead = $DaysRead; RecordCount = [int]$Observed }
    }

    # A TenantContext (see the header for the parameters). The default is the state the readers speak in: the collection loaded, ingestion on, every family complete and observed over 90
    # days, ONLY the copilot family confirmed, the coverage switch off (so a zero is observed, not measured).
    function script:New-CiTenant {
        param(
            [hashtable]$Entry = $null,
            $AuditProfile = $null,
            $Confirmed = @('copilot'),
            [bool]$Coverage = $false,
            [bool]$Loaded = $true,
            $Ingestion = $true,
            [int]$WindowDays = 90,
            [bool]$Complete = $true,
            [bool]$Observed = $true,
            [int]$DaysRead = 90,
            [bool]$FamilyLoaded = $true,
            [hashtable]$Families = $null,
            [hashtable]$OffMap = $null,
            [string]$OffMapUpn = $script:ciUpn,
            [hashtable]$Extra = @{}
        )
        # (PowerShell variables ignore case: a local named $auditProfile WOULD BE the parameter $AuditProfile.)
        $profileTable = @{}
        if ($PSBoundParameters.ContainsKey('AuditProfile')) { $profileTable = $AuditProfile }
        elseif ($null -ne $Entry) { $profileTable = @{ $script:ciUpn = $Entry } }
        if ($null -eq $Families) {
            $block = { New-CiFamily -Complete $Complete -Observed $Observed -DaysRead $DaysRead -Loaded $FamilyLoaded }
            $Families = @{ powerapps = (& $block); flow = (& $block); copilot = (& $block) }
        }
        $tenant = @{
            # A complete, empty DLP read: without one a move that removes the Exchange DLP right is held (audit finding 37).
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            AuditLogLoaded            = $Loaded
            AuditLogComplete          = $Complete
            AuditLogWindowDays        = $WindowDays
            AuditLogDaysRead          = $DaysRead
            AuditLogProfile           = $profileTable
            AuditLogFamilies          = $Families
            AuditLogIngestionEnabled  = $Ingestion
            AuditLogCoverageConfirmed = $Coverage
        }
        if ($null -ne $Confirmed) { $tenant['AuditLogConfirmedFamilies'] = [string[]]@($Confirmed) }
        if ($null -ne $OffMap) {
            $perLicence = @{}
            foreach ($licence in $OffMap.Keys) { $perLicence[$licence] = [System.Collections.Generic.HashSet[string]]::new([string[]]@($OffMap[$licence]), [StringComparer]::OrdinalIgnoreCase) }
            $tenant['UserLicenseOffTokensMap'] = @{ $OffMapUpn = $perLicence }
        }
        foreach ($key in $Extra.Keys) { $tenant[$key] = $Extra[$key] }
        return $tenant
    }

    # A profile entry with every key Complete-AuditLogProfile writes. The default is a user the collector verified end to end: 12 interactions on 5 dated days, 9 prompts on identity-confirmed
    # records, 4 grounded, three hosts, no agent use.
    function script:New-CiEntry {
        param([hashtable]$Set = @{}, [string[]]$Without = @())
        $entry = @{
            AppLaunches = 0; AppsDistinct = 0; AppLastLaunchUtc = ''; FlowAuthoringEvents = 0
            CopilotInteractions = 12; CopilotPrompts = 9; CopilotPromptsVerified = $true; CopilotDaysActive = 5; CopilotDaysVerified = $true
            CopilotLastInteractionUtc = '2026-10-17T09:15:00Z'; CopilotHosts = 'Teams 7; Word 3; Chat 2'; CopilotGroundedInteractions = 4; CopilotPluginsEnabled = 1
            AgentInteractions = 0; AgentAuthoringEvents = 0; CopilotOtherInteractions = 0; MicrosoftAgentInteractions = 0
        }
        foreach ($key in $Set.Keys) { $entry[$key] = $Set[$key] }
        foreach ($key in $Without) { $entry.Remove($key) }
        return $entry
    }

    # A fresh context stamped ONCE through the real stamper, as the orchestrator's loop does.
    function script:New-CiContext {
        param($Tenant, [string]$Upn = $script:ciUpn)
        $context = [UserContext]::new()
        $context.HoldEvidenceState = 'Affirmative'; $context.HoldEvidenceKinds = [string[]]@('LitigationHold')   # a set hold flag means a measured litigation hold
        $context.UPN = $Upn
        Set-AuditLogContextFields -Ctx $context -Upn $Upn -Tenant $Tenant
        return $context
    }

    # A fresh context with the named fields set DIRECTLY (nothing stamped them), the way a test or a trait can put a count on a context.
    function script:New-CiBareContext {
        param([hashtable]$Counts = @{})
        $context = [UserContext]::new()
        $context.HoldEvidenceState = 'Affirmative'; $context.HoldEvidenceKinds = [string[]]@('LitigationHold')   # a set hold flag means a measured litigation hold
        $context.UPN = $script:ciUpn
        foreach ($name in $Counts.Keys) { $context.$name = $Counts[$name] }
        return $context
    }

    # The tenant of -Entry (TenantArgs are splatted to New-CiTenant) and the context the real stamper makes from it: { Ctx; Tenant }.
    function script:New-CiSeat {
        param([hashtable]$Entry = (New-CiEntry), [hashtable]$TenantArgs = @{})
        $tenant = New-CiTenant -Entry $Entry @TenantArgs
        return [pscustomobject]@{ Ctx = (New-CiContext -Tenant $tenant); Tenant = $tenant }
    }

    # A tenant whose COPILOT family block differs from the block powerapps and flow share (review findings RV-2 and RV-3). New-CiTenant's own -Complete / -Observed / -DaysRead / -FamilyLoaded give
    # EVERY block the same flags, so a tenant built that way cannot tell a reader that reads the copilot block from one that reads another family's. -Copilot and -Others are the New-CiFamily
    # parameters of each block as a table (@{ Complete = $false; DaysRead = 63 }; @{} is a loaded, complete, observed 90-day read). The tenant-level AuditLogComplete and AuditLogDaysRead are set the
    # way the orchestrator sets them (complete only when every block is, and the fewest days read), so a reader that took them for the copilot block's would see a value the block does not hold.
    # -Entry goes into the profile as New-CiTenant puts it; -TenantArgs (Coverage, Confirmed, WindowDays, Ingestion, Loaded, OffMap, Extra ...) are splatted to New-CiTenant and must not name
    # -Families, -Complete or -DaysRead.
    function script:New-CiMixedTenant {
        param([hashtable]$Copilot = @{}, [hashtable]$Others = @{}, [hashtable]$Entry = $null, [hashtable]$TenantArgs = @{})
        $copilotBlock = New-CiFamily @Copilot
        $othersBlock = New-CiFamily @Others
        $tenantBuild = @{
            Families = @{ powerapps = $othersBlock; flow = $othersBlock; copilot = $copilotBlock }
            Complete = [bool]($copilotBlock.Complete -and $othersBlock.Complete)
            DaysRead = [int][math]::Min($copilotBlock.DaysRead, $othersBlock.DaysRead)
        }
        if ($null -ne $Entry) { $tenantBuild['Entry'] = $Entry }
        return (New-CiTenant @tenantBuild @TenantArgs)
    }

    # ---- assertions ---------------------------------------------------------------------------------------------------------------------------------------------------
    function script:Assert-CiBlank {
        param($Value, [string]$What)
        $Value | Should -BeOfType ([string]) -Because "$What is unread and must be the empty text, not a number"
        ([string]$Value).Length | Should -Be 0 -Because "$What is unread"
    }
    function script:Assert-CiInt {
        param($Value, [int]$Expected, [string]$What)
        $Value | Should -BeOfType ([int]) -Because "$What must be the number $Expected, not text"
        $Value | Should -Be $Expected -Because $What
    }
    # The answer of Get-AuditLogCopilotUse when nothing may be said: State Unread and every member the empty text.
    function script:Assert-CiUseUnread {
        param($Use, [string]$What)
        $Use.State | Should -BeExactly 'Unread' -Because $What
        foreach ($member in 'Interactions', 'DaysActive', 'Prompts', 'Hosts', 'Grounded', 'Sentence', 'HostSentence') { Assert-CiBlank $Use[$member] "$What : $member" }
    }
    function script:Measure-CiWords { param([string]$Text) return @($Text -split '\s+' | Where-Object { $_ }).Count }

    # ---- the collector through the REAL store -------------------------------------------------------------------------------------------------------------------------
    # A Graph auditLogRecord as Invoke-MgGraphRequest returns it (a Hashtable whose createdDateTime is whatever -At holds: a [datetime], text, $null ...). -Identity '' leaves the AppIdentity out
    # (a HOST-ONLY record); -Messages is the message list (@(@{ Id = 'p'; isPrompt = $true }) is one prompt).
    function script:New-CiRecord {
        param(
            [Parameter(Mandatory)] [string]$Id,
            $At = $script:ciNow,
            [string]$Operation = 'CopilotInteraction',
            [string]$Upn = $script:ciUpn,
            [string]$Identity = $script:ciIdentity,
            [string]$AppHost = 'Word',
            $Messages = $null,
            [string]$UserType = 'regular'
        )
        $eventData = @{ AppHost = $AppHost }
        if ($null -ne $Messages) { $eventData['Messages'] = $Messages }
        $auditData = @{ CopilotEventData = $eventData }
        if (-not [string]::IsNullOrEmpty($Identity)) { $auditData['AppIdentity'] = $Identity }
        return @{ id = $Id; createdDateTime = $At; operation = $Operation; userPrincipalName = $Upn; userType = $UserType; service = 'Test'; auditData = $auditData }
    }
    # The finalized profile of the records, through the real store (the copilot family unless -Family says otherwise): upn -> entry.
    function script:New-CiProfile {
        param([Parameter(Mandatory)] [object[]]$Records, [string]$Family = 'copilot')
        $store = New-AuditLogProfileStore
        $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($record in $Records) { [void](Add-AuditLogRecord -Store $store -Family $Family -Record $record -SeenIds $seen) }
        return (Complete-AuditLogProfile -Store $store)
    }

    # ---- scenarios: ONE file's REAL Evaluate ----------------------------------------------------------------------------------------------------------------------------
    $script:ciScenarioCache = @{}
    # The definition a scenario file returns (Tag, Category, Tier, Confidence, Priority, Evaluate ...), loaded the way Import-Scenarios loads it -- INSIDE the ScenarioEngine module, whose
    # `using module` of Classes.psm1 is what lets the block's [UserContext] parameter bind (a script file run from a test scope cannot resolve the type) -- and cached by path. A bare file
    # name is read from the scenarios folder of the repository under test; a rooted path is read as it is (a scratch scenario).
    function script:Get-CiScenarioDefinition {
        param([Parameter(Mandatory)] [string]$ScenarioFile)
        $path = $ScenarioFile
        if (-not [System.IO.Path]::IsPathRooted($path)) { $path = Join-Path (Join-Path $script:ciRoot 'scenarios') $ScenarioFile }
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Get-CiScenarioDefinition: there is no scenario file $path" }
        if (-not $script:ciScenarioCache.ContainsKey($path)) {
            $definition = InModuleScope ScenarioEngine -Parameters @{ scenarioPath = $path } { param($scenarioPath) & $scenarioPath }
            if ($definition -isnot [hashtable] -or $definition['Evaluate'] -isnot [scriptblock]) { throw "Get-CiScenarioDefinition: $path does not return a scenario definition" }
            $script:ciScenarioCache[$path] = $definition
        }
        return $script:ciScenarioCache[$path]
    }
    # Runs the file's real Evaluate once with ($Ctx, $PriorResults, $Tenant) -- the three arguments Invoke-Scenarios passes -- WITHOUT its try/catch, and returns what it returns ($null, a
    # [Recommendation] or an array of them: wrap the call in @()). PriorResults is the table of earlier cards by tag (a stub card goes in as @{ TAG = @(<rec>) }).
    function script:Invoke-CiScenario {
        param([Parameter(Mandatory)] [string]$ScenarioFile, [Parameter(Mandatory)] $Ctx, [Parameter(Mandatory)] [hashtable]$Tenant, [hashtable]$PriorResults = @{})
        $definition = Get-CiScenarioDefinition -ScenarioFile $ScenarioFile
        return (& $definition['Evaluate'] $Ctx $PriorResults $Tenant)
    }

    # ---- the dashboard's renderer (needs node) ------------------------------------------------------------------------------------------------------------------------
    # The text between two literal anchors of the emitted page (the lift CardWordingRender.Tests.ps1 does).
    function script:Get-CiJsBlock {
        param([string]$Html, [string]$Start, [string]$End)
        $from = $Html.IndexOf($Start, [StringComparison]::Ordinal)
        if ($from -lt 0) { throw "Rendered heatmap did not contain: $Start" }
        $to = $Html.IndexOf($End, $from, [StringComparison]::Ordinal)
        if ($to -lt $from) { throw "Rendered heatmap did not contain, after '$Start': $End" }
        return $Html.Substring($from, $to - $from)
    }
    # Renders each case as the dashboard renders a card: a one-row CSV built by the real Build-UserRow feeds the real M365-Heatmap.ps1, and cleanBody / extractAmount / styleNotes /
    # formatRecBody / formatRec are lifted out of the EMITTED page and run in node. -Cases is an ordered table: name -> @{ Text; Tags; Category }. -Folder is an existing empty folder. Returns
    # name -> the card's HTML.
    function script:Invoke-CiRender {
        param([Parameter(Mandatory)] [System.Collections.IDictionary]$Cases, [Parameter(Mandatory)] [string]$Folder)
        $context = [UserContext]::new()
        $context.HoldEvidenceState = 'Affirmative'; $context.HoldEvidenceKinds = [string[]]@('LitigationHold')   # a set hold flag means a measured litigation hold
        $context.UPN = 'render@contoso.com'; $context.DisplayName = 'Render'; $context.CaPolicies = ''; $context.RiskPolicies = ''; $context.MdoPolicyCoverage = ''
        $row = Build-UserRow -Context $context -Recommendations @() -PrimaryCategory 'No Findings' -SkuInventoryData @{}
        @($row) | Export-Csv -LiteralPath (Join-Path $Folder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        & "$script:ciRoot\postprocess\M365-Heatmap.ps1" -OutputFolder $Folder *> $null
        $htmlPath = Get-ChildItem -LiteralPath $Folder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1 -ExpandProperty FullName
        if (-not $htmlPath) { throw 'Heatmap emitted no HTML' }
        $html = Get-Content -Raw -LiteralPath $htmlPath
        $jobs = [System.Collections.Generic.List[object]]::new()
        foreach ($name in $Cases.Keys) { $jobs.Add([ordered]@{ name = $name; text = [string]$Cases[$name].Text; tags = @($Cases[$name].Tags); category = [string]$Cases[$name].Category }) }
        $inputPath = Join-Path $Folder 'cases.json'
        $outputPath = Join-Path $Folder 'cards.json'
        [System.IO.File]::WriteAllText($inputPath, ($jobs | ConvertTo-Json -Depth 5 -AsArray), [System.Text.UTF8Encoding]::new($false))
        $js = @(
            Get-CiJsBlock $html 'const TAG_DISPLAY_LABELS =' 'const TAG_ROUTE_MAP ='
            Get-CiJsBlock $html 'const TAG_LABEL_STYLE_MAP =' 'function showTab('
            Get-CiJsBlock $html 'function escHtml(s)' '// ---- Universal sortable'
            Get-CiJsBlock $html 'function cleanBody(s)' 'function renderSubAlerts('
            Get-CiJsBlock $html 'function extractAmount(body)' 'const REC_LABEL_COLORS'
            Get-CiJsBlock $html 'function styleNotes(html)' '// TAG_DISPLAY_LABELS is declared'
            Get-CiJsBlock $html 'function getTagLabelStyle(tag)' '// Render a segment body'
            Get-CiJsBlock $html 'function formatRecBody(body)' 'function formatRec(raw, tags, category)'
            Get-CiJsBlock $html 'function formatRec(raw, tags, category)' 'function renderDashboard('
            "const fs = require('fs');"
            "const jobs = JSON.parse(fs.readFileSync($($inputPath | ConvertTo-Json -Compress), 'utf8'));"
            'const out = {};'
            'for (const j of jobs) { out[j.name] = formatRec(j.text, j.tags, j.category); }'
            "fs.writeFileSync($($outputPath | ConvertTo-Json -Compress), JSON.stringify(out), 'utf8');"
        ) -join "`n"
        $scriptPath = Join-Path $Folder 'render-cards.js'
        [System.IO.File]::WriteAllText($scriptPath, $js, [System.Text.UTF8Encoding]::new($false))
        $raw = (& node $scriptPath 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0) { throw "formatRec failed in node: $raw" }
        $rendered = [System.IO.File]::ReadAllText($outputPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $cards = @{}
        foreach ($card in $rendered.PSObject.Properties) { $cards[$card.Name] = [string]$card.Value }
        return $cards
    }
    # The bullets of a rendered card, decoded; the chip texts it carries.
    function script:Get-CiBullets {
        param([string]$Card)
        return @([regex]::Matches($Card, '<li style="margin-bottom:4px;line-height:1.5">(?<text>.*?)</li>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
    }
    function script:Get-CiChips {
        param([string]$Card)
        return @([regex]::Matches($Card, 'font-weight:600;padding:2px 8px;border-radius:3px">(?<text>[^<]*)</div>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
    }
    # The rule every card bullet obeys (the dashboard's splitter makes a bullet of every sentence): it opens on a capital (or a digit), ends on a full stop, question or exclamation mark and
    # holds at most 40 words. Throws a Pester failure on the first bullet of the rendered card HTML that breaks it.
    function script:Assert-CiWholeBullets {
        param([string]$Card)
        $bullets = Get-CiBullets $Card
        $bullets.Count | Should -BeGreaterThan 1 -Because 'the card renders as a bullet list'
        foreach ($bullet in $bullets) {
            $bullet | Should -MatchExactly '^[A-Z0-9]' -Because "a bullet opens on a capital: $bullet"
            $bullet | Should -Match '[.!?]$' -Because "a bullet is a whole sentence: $bullet"
            (Measure-CiWords $bullet) | Should -BeLessOrEqual 40 -Because "a rendered bullet is at most 40 words: $bullet"
        }
    }
}

Describe 'The fixture library -- the pieces Tasks 3 and 4 build on, and the strict mode the file runs under' {
    It 'strict mode reaches the checks: reading a variable nobody set throws inside an It body' {
        $threw = $false
        try { $null = $ciNobodySetThis } catch { $threw = $true }
        $threw | Should -BeTrue -Because 'Set-StrictMode at file scope does not reach BeforeAll or It in Pester 5; the file-level BeforeAll sets it again'
    }

    It 'New-CiTenant threads the keys the orchestrator threads, and the parameters change exactly one thing each' {
        $tenant = New-CiTenant
        foreach ($key in 'AuditLogLoaded', 'AuditLogComplete', 'AuditLogWindowDays', 'AuditLogDaysRead', 'AuditLogProfile', 'AuditLogFamilies', 'AuditLogIngestionEnabled', 'AuditLogCoverageConfirmed', 'AuditLogConfirmedFamilies') {
            $tenant.ContainsKey($key) | Should -BeTrue -Because $key
        }
        $tenant.AuditLogConfirmedFamilies | Should -BeOfType ([string])
        @($tenant.AuditLogConfirmedFamilies) | Should -Be @('copilot')
        (New-CiTenant -Confirmed $null).ContainsKey('AuditLogConfirmedFamilies') | Should -BeFalse -Because '$null leaves the key out'
        @((New-CiTenant -Confirmed @()).AuditLogConfirmedFamilies).Count | Should -Be 0 -Because '@() is the empty list, the real one until 2026-10-25'
        (New-CiTenant -Confirmed @()).AuditLogConfirmedFamilies.GetType().Name | Should -Be 'String[]'
        (New-CiTenant -Coverage $true).AuditLogCoverageConfirmed | Should -BeTrue
        (New-CiTenant -Loaded $false).AuditLogLoaded | Should -BeFalse
        (New-CiTenant -Ingestion $null).AuditLogIngestionEnabled | Should -BeNullOrEmpty
        (New-CiTenant -WindowDays 180).AuditLogWindowDays | Should -Be 180
        $partial = New-CiTenant -Complete $false -Observed $false -DaysRead 63 -FamilyLoaded $false
        foreach ($family in $script:ciAll) {
            $partial.AuditLogFamilies[$family].Complete | Should -BeFalse -Because $family
            $partial.AuditLogFamilies[$family].PipelineObserved | Should -BeFalse -Because $family
            $partial.AuditLogFamilies[$family].DaysRead | Should -Be 63 -Because $family
            $partial.AuditLogFamilies[$family].Loaded | Should -BeFalse -Because $family
        }
        $entry = New-CiEntry
        [object]::ReferenceEquals((New-CiTenant -Entry $entry).AuditLogProfile[$script:ciUpn], $entry) | Should -BeTrue -Because 'the entry is put into the profile as it is'
        (New-CiTenant -AuditProfile $null).AuditLogProfile | Should -BeNullOrEmpty -Because 'an explicit $null profile is passed as it is'
        (New-CiTenant -AuditProfile 'text').AuditLogProfile | Should -Be 'text'
        (New-CiTenant -Extra @{ Marker = 7 }).Marker | Should -Be 7
        $withMap = New-CiTenant -OffMap @{ DESKLESSPACK = @('POWER_VIRTUAL_AGENTS_O365_F1') }
        $withMap.UserLicenseOffTokensMap[$script:ciUpn]['DESKLESSPACK'].Contains('power_virtual_agents_o365_f1') | Should -BeTrue -Because 'the off set is a case-insensitive set of plan names, held per licence'
        (New-CiTenant -OffMap @{ DESKLESSPACK = @('X') } -OffMapUpn 'other@contoso.com').UserLicenseOffTokensMap.ContainsKey($script:ciUpn) | Should -BeFalse
    }

    It 'New-CiMixedTenant gives the copilot block flags of its own, the other two blocks one set, and the tenant-level keys the orchestrator''s values' {
        $cutShort = New-CiMixedTenant -Copilot @{ Complete = $false; DaysRead = 63 } -Others @{}
        $cutShort.AuditLogFamilies.copilot.Complete | Should -BeFalse
        $cutShort.AuditLogFamilies.copilot.DaysRead | Should -Be 63
        foreach ($family in 'powerapps', 'flow') {
            $cutShort.AuditLogFamilies[$family].Complete | Should -BeTrue -Because $family
            $cutShort.AuditLogFamilies[$family].DaysRead | Should -Be 90 -Because $family
        }
        $cutShort.AuditLogComplete | Should -BeFalse -Because 'one block is cut short, so the tenant as a whole is not complete'
        $cutShort.AuditLogDaysRead | Should -Be 63 -Because 'the fewest days any block read'
        $flipped = New-CiMixedTenant -Copilot @{} -Others @{ Loaded = $false; Observed = $false; Complete = $false; DaysRead = 30 }
        foreach ($flag in 'Loaded', 'Complete', 'PipelineObserved') { $flipped.AuditLogFamilies.copilot[$flag] | Should -BeTrue -Because "copilot $flag" }
        $flipped.AuditLogFamilies.copilot.DaysRead | Should -Be 90
        foreach ($family in 'powerapps', 'flow') {
            foreach ($flag in 'Loaded', 'Complete', 'PipelineObserved') { $flipped.AuditLogFamilies[$family][$flag] | Should -BeFalse -Because "$family $flag" }
            $flipped.AuditLogFamilies[$family].DaysRead | Should -Be 30 -Because $family
        }
        $flipped.AuditLogComplete | Should -BeFalse
        $flipped.AuditLogDaysRead | Should -Be 30
        $whole = New-CiMixedTenant
        $whole.AuditLogComplete | Should -BeTrue
        $whole.AuditLogDaysRead | Should -Be 90
        $entry = New-CiEntry
        [object]::ReferenceEquals((New-CiMixedTenant -Entry $entry).AuditLogProfile[$script:ciUpn], $entry) | Should -BeTrue -Because 'the entry is put into the profile as it is'
        (New-CiMixedTenant).AuditLogProfile.Count | Should -Be 0 -Because 'no entry given, a quiet tenant'
        $tenantArgs = New-CiMixedTenant -TenantArgs @{ Coverage = $true; Confirmed = @(); WindowDays = 180 }
        $tenantArgs.AuditLogCoverageConfirmed | Should -BeTrue
        @($tenantArgs.AuditLogConfirmedFamilies).Count | Should -Be 0
        $tenantArgs.AuditLogWindowDays | Should -Be 180
    }

    It 'New-CiEntry carries every key Complete-AuditLogProfile writes, and New-CiSeat stamps it through the real stamper' {
        $built = New-CiProfile -Records @((New-CiRecord -Id 'k1'))
        @((New-CiEntry).Keys | Sort-Object) | Should -Be @($built[$script:ciUpn].Keys | Sort-Object) -Because 'the fixture entry must have the keys of a real entry'
        @((New-CiEntry -Without 'CopilotHosts').Keys) | Should -Not -Contain 'CopilotHosts'
        (New-CiEntry -Set @{ CopilotInteractions = 3 }).CopilotInteractions | Should -Be 3
        $seat = New-CiSeat
        Assert-CiInt $seat.Ctx.CopilotInteractions 12 'CopilotInteractions'
        Assert-CiInt $seat.Ctx.CopilotDaysActive 5 'CopilotDaysActive'
        $seat.Ctx.UPN | Should -BeExactly $script:ciUpn
        (New-CiSeat -TenantArgs @{ Confirmed = @() }).Tenant.AuditLogConfirmedFamilies.Count | Should -Be 0
        $bare = New-CiBareContext @{ CopilotPrompts = 3 }
        Assert-CiInt $bare.CopilotPrompts 3 'CopilotPrompts'
        Assert-CiBlank $bare.CopilotInteractions 'a field nobody set stays at the unread default'
    }

    It 'Invoke-CiScenario loads a scenario file the way the engine does, hands its Evaluate block (ctx, prior results, tenant) in that order and lets an error through' {
        (Get-CiScenarioDefinition -ScenarioFile '100-CopilotAdoption.ps1').Tag | Should -BeExactly 'COPILOT'
        (Get-CiScenarioDefinition -ScenarioFile '265-F3ToF1Downgrade.ps1').Tag | Should -BeExactly 'F3_TO_F1'
        { Get-CiScenarioDefinition -ScenarioFile 'no-such-scenario.ps1' } | Should -Throw '*no scenario file*'
        # A scratch scenario that returns what it was handed, and one that throws.
        $echo = Join-Path $TestDrive 'echo-scenario.ps1'
        [System.IO.File]::WriteAllText($echo, "@{ Tag = 'ECHO'; Category = 'Test'; Tier = 2; Confidence = 'Low'; Priority = 1; Evaluate = { param(`$ctx, `$priorResults, `$tenant) return @(`$ctx.UPN, @(`$priorResults.Keys).Count, `$tenant.Marker) } }")
        $answer = @(Invoke-CiScenario -ScenarioFile $echo -Ctx (New-CiBareContext) -Tenant @{ Marker = 'M' } -PriorResults @{ ONE = @(); TWO = @() })
        $answer | Should -Be @($script:ciUpn, 2, 'M')
        $boom = Join-Path $TestDrive 'boom-scenario.ps1'
        [System.IO.File]::WriteAllText($boom, "@{ Tag = 'BOOM'; Category = 'Test'; Tier = 2; Confidence = 'Low'; Priority = 1; Evaluate = { param(`$ctx, `$priorResults, `$tenant) throw 'the block threw' } }")
        { Invoke-CiScenario -ScenarioFile $boom -Ctx (New-CiBareContext) -Tenant @{} } | Should -Throw '*the block threw*'
        # The real file: scenario 100 returns $null for an unlicensed seat (its first gate) and does not throw.
        $null = Invoke-CiScenario -ScenarioFile '100-CopilotAdoption.ps1' -Ctx (New-CiBareContext) -Tenant @{}
    }
}

Describe 'CopilotDaysVerified -- the collector says whether the day count rests on every interaction (R4, through the real store)' {
    It 'three interactions, one dated and two whose timestamp cannot be read: interactions 3, days 1, CopilotDaysVerified a real $false (the undated ones count as interactions and never as days)' {
        $built = New-CiProfile -Records @((New-CiRecord -Id 'd1' -At $script:ciNow), (New-CiRecord -Id 'd2' -At 'not a date'), (New-CiRecord -Id 'd3' -At $null))
        $entry = $built[$script:ciUpn]
        Assert-CiInt $entry.CopilotInteractions 3 'CopilotInteractions'
        Assert-CiInt $entry.CopilotDaysActive 1 'CopilotDaysActive'
        $entry.CopilotDaysVerified | Should -BeOfType ([bool])
        $entry.CopilotDaysVerified | Should -BeFalse -Because 'two of the three interactions carry no readable timestamp'
    }

    It 'every interaction dated: CopilotDaysVerified a real $true and the day count exact (three interactions on two UTC days)' {
        $built = New-CiProfile -Records @((New-CiRecord -Id 'a1' -At $script:ciNow), (New-CiRecord -Id 'a2' -At $script:ciNow.AddHours(-3)), (New-CiRecord -Id 'a3' -At $script:ciNow.AddDays(-1)))
        $entry = $built[$script:ciUpn]
        Assert-CiInt $entry.CopilotInteractions 3 'CopilotInteractions'
        Assert-CiInt $entry.CopilotDaysActive 2 'CopilotDaysActive'
        $entry.CopilotDaysVerified | Should -BeOfType ([bool])
        $entry.CopilotDaysVerified | Should -BeTrue
    }

    It 'a timestamp written as <Form> is readable: the single interaction is dated, so the flag is true and the day count 1' -ForEach @(
        @{ Form = 'a [datetime] of Kind Utc'; At = [datetime]::new(2026, 10, 10, 8, 30, 15, [System.DateTimeKind]::Utc) }
        @{ Form = 'a [datetime] of Kind Unspecified'; At = [datetime]::new(2026, 10, 10, 8, 30, 15, [System.DateTimeKind]::Unspecified) }
        @{ Form = 'a [datetimeoffset]'; At = [datetimeoffset]::new(2026, 10, 10, 8, 30, 15, [timespan]::Zero) }
        @{ Form = 'ISO text with a trailing Z'; At = '2026-10-10T08:30:15Z' }
        @{ Form = 'ISO text with an offset'; At = '2026-10-10T10:30:15+02:00' }
        @{ Form = 'a date alone'; At = '2026-10-10' }
    ) {
        $entry = (New-CiProfile -Records @((New-CiRecord -Id 'r1' -At $At)))[$script:ciUpn]
        Assert-CiInt $entry.CopilotInteractions 1 'CopilotInteractions'
        Assert-CiInt $entry.CopilotDaysActive 1 'CopilotDaysActive'
        $entry.CopilotDaysVerified | Should -BeOfType ([bool])
        $entry.CopilotDaysVerified | Should -BeTrue -Because $Form
    }

    It 'a timestamp that is <Form> cannot be read: the interaction still counts, adds no day, and the flag is false' -ForEach @(
        @{ Form = 'missing ($null)'; At = $null }
        @{ Form = 'the empty text'; At = '' }
        @{ Form = 'text that is no date'; At = 'not a date' }
        @{ Form = 'a number'; At = 42 }
        @{ Form = 'a boolean'; At = $true }
    ) {
        $entry = (New-CiProfile -Records @((New-CiRecord -Id 'u1' -At $At)))[$script:ciUpn]
        Assert-CiInt $entry.CopilotInteractions 1 'CopilotInteractions'
        Assert-CiInt $entry.CopilotDaysActive 0 'CopilotDaysActive'
        $entry.CopilotDaysVerified | Should -BeOfType ([bool])
        $entry.CopilotDaysVerified | Should -BeFalse -Because $Form
    }

    It 'one undated interaction among five dated ones: the day count is the five dated days and the flag is false -- a lower bound is never called exact' {
        $records = @(1..5 | ForEach-Object { New-CiRecord -Id "m$_" -At $script:ciNow.AddDays(-$_) }) + @(New-CiRecord -Id 'm6' -At $null)
        $entry = (New-CiProfile -Records $records)[$script:ciUpn]
        Assert-CiInt $entry.CopilotInteractions 6 'CopilotInteractions'
        Assert-CiInt $entry.CopilotDaysActive 5 'CopilotDaysActive'
        $entry.CopilotDaysVerified | Should -BeFalse
    }

    It 'an undated HOST-ONLY interaction (no identity) is an interaction like any other: it makes the day count a lower bound' {
        $entry = (New-CiProfile -Records @((New-CiRecord -Id 'h1' -At $script:ciNow), (New-CiRecord -Id 'h2' -At $null -Identity '' -AppHost 'Word')))[$script:ciUpn]
        Assert-CiInt $entry.CopilotInteractions 2 'CopilotInteractions'
        Assert-CiInt $entry.CopilotDaysActive 1 'CopilotDaysActive'
        $entry.CopilotDaysVerified | Should -BeFalse
    }

    It 'only a Microsoft 365 Copilot interaction can make the day count a lower bound: an undated other-identity record, authoring event and Studio conversation leave the flag true' {
        $entry = (New-CiProfile -Records @(
                (New-CiRecord -Id 'c1' -At $script:ciNow),
                (New-CiRecord -Id 'o1' -At $null -Identity 'Copilot.Security.SecurityCopilot'),
                (New-CiRecord -Id 'b1' -At $null -Operation 'BotCreate' -Identity ''),
                (New-CiRecord -Id 's1' -At $null -Identity $script:ciStudio -AppHost 'Teams')))[$script:ciUpn]
        Assert-CiInt $entry.CopilotInteractions 1 'CopilotInteractions'
        Assert-CiInt $entry.CopilotOtherInteractions 1 'CopilotOtherInteractions (the control: the other-identity record was counted)'
        Assert-CiInt $entry.AgentAuthoringEvents 1 'AgentAuthoringEvents (the control)'
        Assert-CiInt $entry.AgentInteractions 1 'AgentInteractions (the control)'
        Assert-CiInt $entry.CopilotDaysActive 1 'CopilotDaysActive'
        $entry.CopilotDaysVerified | Should -BeTrue
    }

    It 'a user with no Microsoft 365 Copilot interaction has no day count to verify: the flag is false (<Case>)' -ForEach @(
        @{ Case = 'a Studio agent conversation alone'; Operation = 'CopilotInteraction'; Identity = 'studio'; AppHost = 'Teams' }
        @{ Case = 'an authoring event alone'; Operation = 'BotCreate'; Identity = ''; AppHost = 'Word' }
        @{ Case = 'an other-identity record alone'; Operation = 'CopilotInteraction'; Identity = 'other'; AppHost = 'Word' }
    ) {
        $identityText = switch ($Identity) { 'studio' { $script:ciStudio } 'other' { 'Copilot.Security.SecurityCopilot' } default { '' } }
        $entry = (New-CiProfile -Records @((New-CiRecord -Id 'n1' -At $script:ciNow -Operation $Operation -Identity $identityText -AppHost $AppHost)))[$script:ciUpn]
        Assert-CiInt $entry.CopilotInteractions 0 'CopilotInteractions'
        $entry.CopilotDaysVerified | Should -BeOfType ([bool])
        $entry.CopilotDaysVerified | Should -BeFalse -Because $Case
    }
}

Describe 'Get-AuditLogCopilotStamp -- THE DAY RULE (R4): a positive day count is stamped only when the entry says every interaction was dated' {
    It 'CopilotDaysVerified <Case>: the day count is <Outcome>, and every figure beside it is kept' -ForEach @(
        @{ Case = 'a real $true'; Outcome = 'stamped'; Set = @{ CopilotDaysVerified = $true }; Without = @(); Expect = 5 }
        @{ Case = 'a real $false'; Outcome = 'left unread'; Set = @{ CopilotDaysVerified = $false }; Without = @(); Expect = '' }
        @{ Case = 'missing from the entry'; Outcome = 'left unread'; Set = @{}; Without = @('CopilotDaysVerified'); Expect = '' }
        @{ Case = '$null'; Outcome = 'left unread'; Set = @{ CopilotDaysVerified = $null }; Without = @(); Expect = '' }
        @{ Case = 'the text True'; Outcome = 'left unread'; Set = @{ CopilotDaysVerified = 'True' }; Without = @(); Expect = '' }
        @{ Case = 'the text yes'; Outcome = 'left unread'; Set = @{ CopilotDaysVerified = 'yes' }; Without = @(); Expect = '' }
        @{ Case = 'the number 1'; Outcome = 'left unread'; Set = @{ CopilotDaysVerified = 1 }; Without = @(); Expect = '' }
        @{ Case = 'a list holding $true'; Outcome = 'left unread'; Set = @{ CopilotDaysVerified = @($true) }; Without = @(); Expect = '' }
    ) {
        $seat = New-CiSeat -Entry (New-CiEntry -Set $Set -Without $Without)
        if ($Expect -is [int]) { Assert-CiInt $seat.Ctx.CopilotDaysActive $Expect 'CopilotDaysActive' } else { Assert-CiBlank $seat.Ctx.CopilotDaysActive 'CopilotDaysActive' }
        Assert-CiInt $seat.Ctx.CopilotInteractions 12 'CopilotInteractions'
        Assert-CiInt $seat.Ctx.CopilotPrompts 9 'CopilotPrompts'
        Assert-CiInt $seat.Ctx.CopilotGroundedInteractions 4 'CopilotGroundedInteractions'
        $seat.Ctx.CopilotHosts | Should -BeExactly 'Teams 7; Word 3; Chat 2'
        $seat.Ctx.CopilotLastInteractionUtc | Should -BeExactly '2026-10-17T09:15:00Z'
    }

    It 'a verified entry whose day count is <Case> leaves the day count unread (the day count above 0 rule)' -ForEach @(
        @{ Case = '0, a count the records could not name'; Set = @{ CopilotDaysActive = 0 }; Without = @() }
        @{ Case = 'blank'; Set = @{ CopilotDaysActive = '' }; Without = @() }
        @{ Case = 'missing'; Set = @{}; Without = @('CopilotDaysActive') }
        @{ Case = 'negative'; Set = @{ CopilotDaysActive = -2 }; Without = @() }
        @{ Case = 'text that is no number'; Set = @{ CopilotDaysActive = 'abc' }; Without = @() }
        @{ Case = 'a fraction'; Set = @{ CopilotDaysActive = 2.5 }; Without = @() }
    ) {
        $seat = New-CiSeat -Entry (New-CiEntry -Set (@{ CopilotDaysVerified = $true } + $Set) -Without $Without)
        Assert-CiBlank $seat.Ctx.CopilotDaysActive 'CopilotDaysActive'
        Assert-CiInt $seat.Ctx.CopilotInteractions 12 'CopilotInteractions'
    }

    It 'a verified entry whose day count is the text 5 stamps the number 5 (the stamper reads counts the way it always has)' {
        $seat = New-CiSeat -Entry (New-CiEntry -Set @{ CopilotDaysActive = '5' })
        Assert-CiInt $seat.Ctx.CopilotDaysActive 5 'CopilotDaysActive'
    }

    # THE RULE IS UNCONDITIONAL (review finding on the no-interaction branch): a positive day count beside NO positive interaction count is copied only beside the same real $true flag. The
    # entries below are hand-built (the collector never writes days without interactions), which is exactly why the rule has to hold on its own.
    It 'interactions 0, days 3, CopilotDaysVerified a real $false: the day count is unread -- the no-interaction branch obeys the day rule too (coverage stated: <Stated>)' -ForEach @(
        @{ Stated = $true }
        @{ Stated = $false }
    ) {
        $seat = New-CiSeat -Entry (New-CiEntry -Set @{ CopilotInteractions = 0; CopilotDaysActive = 3; CopilotDaysVerified = $false }) -TenantArgs @{ Coverage = $Stated }
        Assert-CiBlank $seat.Ctx.CopilotDaysActive 'CopilotDaysActive'
        if ($Stated) { Assert-CiInt $seat.Ctx.CopilotInteractions 0 'CopilotInteractions (a measured zero beside the unverified day count)' } else { Assert-CiBlank $seat.Ctx.CopilotInteractions 'CopilotInteractions (the coverage is not stated)' }
        $use = Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $seat.Tenant
        if ($Stated) { $use.State | Should -BeExactly 'MeasuredZero' } else { $use.State | Should -BeExactly 'ObservedZero' }
        Assert-CiBlank $use.DaysActive 'DaysActive (the reader shows what the stamper wrote: no day count beside a measured or an observed zero)'
    }

    It 'interactions blank, days 3, CopilotDaysVerified a real $false: the day count is unread (coverage stated: <Stated>)' -ForEach @(
        @{ Stated = $true }
        @{ Stated = $false }
    ) {
        $seat = New-CiSeat -Entry (New-CiEntry -Set @{ CopilotInteractions = ''; CopilotDaysActive = 3; CopilotDaysVerified = $false }) -TenantArgs @{ Coverage = $Stated }
        Assert-CiBlank $seat.Ctx.CopilotDaysActive 'CopilotDaysActive'
        if ($Stated) { Assert-CiInt $seat.Ctx.CopilotInteractions 0 'CopilotInteractions (a blank count of a measurable family is the stamper''s measured zero)' } else { Assert-CiBlank $seat.Ctx.CopilotInteractions 'CopilotInteractions (the coverage is not stated)' }
        $use = Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $seat.Tenant
        Assert-CiBlank $use.DaysActive 'DaysActive'
    }

    It 'days 3 beside interactions <Case>: the flag decides -- a real $true stamps the number 3, anything else leaves the day count unread' -ForEach @(
        @{ Case = 'missing from the entry'; Set = @{}; Without = @('CopilotInteractions') }
        @{ Case = '0'; Set = @{ CopilotInteractions = 0 }; Without = @() }
        @{ Case = 'blank'; Set = @{ CopilotInteractions = '' }; Without = @() }
        @{ Case = 'a negative number'; Set = @{ CopilotInteractions = -7 }; Without = @() }
        @{ Case = 'text that is no number'; Set = @{ CopilotInteractions = 'abc' }; Without = @() }
        @{ Case = 'a fraction'; Set = @{ CopilotInteractions = 2.5 }; Without = @() }
    ) {
        $verified = New-CiSeat -Entry (New-CiEntry -Set ($Set + @{ CopilotDaysActive = 3; CopilotDaysVerified = $true }) -Without $Without) -TenantArgs @{ Coverage = $true }
        Assert-CiInt $verified.Ctx.CopilotDaysActive 3 'CopilotDaysActive (verified: a positive day count is a count, whatever the interaction count says)'
        foreach ($flag in @($false, 'True', 1, $null)) {
            $unverified = New-CiSeat -Entry (New-CiEntry -Set ($Set + @{ CopilotDaysActive = 3; CopilotDaysVerified = $flag }) -Without $Without) -TenantArgs @{ Coverage = $true }
            Assert-CiBlank $unverified.Ctx.CopilotDaysActive "CopilotDaysActive (the flag is $(if ($null -eq $flag) { 'null' } else { "the $($flag.GetType().Name) $flag" }))"
        }
        $missingFlag = New-CiSeat -Entry (New-CiEntry -Set ($Set + @{ CopilotDaysActive = 3 }) -Without ($Without + @('CopilotDaysVerified'))) -TenantArgs @{ Coverage = $true }
        Assert-CiBlank $missingFlag.Ctx.CopilotDaysActive 'CopilotDaysActive (the flag is missing from the entry)'
    }

    It 'the rule is about POSITIVE day counts only: a day count of 0 with no interaction is still a measured zero where the coverage is stated, and blank where it is not, whatever the flag says' -ForEach @(
        @{ Flag = 'a real $false'; Set = @{ CopilotDaysVerified = $false }; Without = @() }
        @{ Flag = 'a real $true'; Set = @{ CopilotDaysVerified = $true }; Without = @() }
        @{ Flag = 'missing'; Set = @{}; Without = @('CopilotDaysVerified') }
    ) {
        $entrySet = $Set + @{ CopilotInteractions = 0; CopilotDaysActive = 0 }
        $stated = New-CiSeat -Entry (New-CiEntry -Set $entrySet -Without $Without) -TenantArgs @{ Coverage = $true }
        Assert-CiInt $stated.Ctx.CopilotDaysActive 0 "CopilotDaysActive (a measured zero; the flag is $Flag)"
        $unstated = New-CiSeat -Entry (New-CiEntry -Set $entrySet -Without $Without) -TenantArgs @{ Coverage = $false }
        Assert-CiBlank $unstated.Ctx.CopilotDaysActive "CopilotDaysActive (the coverage is not stated; the flag is $Flag)"
    }

    It 'the rule holds under every state of the collection the positives are copied from: <Case>' -ForEach @(
        @{ Case = 'every family read to its end, the coverage stated'; TenantArgs = @{ Coverage = $true } }
        @{ Case = 'the copilot family cut short'; TenantArgs = @{ Complete = $false; DaysRead = 14 } }
        @{ Case = 'no family observed, the coverage not stated'; TenantArgs = @{ Observed = $false; DaysRead = 0 } }
        @{ Case = 'the family not confirmed (strict D1 keeps the stamped value, changes nothing)'; TenantArgs = @{ Confirmed = @() } }
    ) {
        $unverified = New-CiSeat -Entry (New-CiEntry -Set @{ CopilotDaysVerified = $false }) -TenantArgs $TenantArgs
        Assert-CiBlank $unverified.Ctx.CopilotDaysActive 'CopilotDaysActive (not verified)'
        Assert-CiInt $unverified.Ctx.CopilotInteractions 12 'CopilotInteractions (kept)'
        $verified = New-CiSeat -Entry (New-CiEntry) -TenantArgs $TenantArgs
        Assert-CiInt $verified.Ctx.CopilotDaysActive 5 'CopilotDaysActive (verified)'
    }

    It 'through the real store: the mixed-date profile stamps no day count and keeps the three interactions; the all-dated profile stamps the exact count' {
        $mixed = New-CiProfile -Records @((New-CiRecord -Id 'x1' -At $script:ciNow), (New-CiRecord -Id 'x2' -At 'not a date'), (New-CiRecord -Id 'x3' -At $null))
        $context = New-CiContext -Tenant (New-CiTenant -AuditProfile $mixed)
        Assert-CiInt $context.CopilotInteractions 3 'CopilotInteractions'
        Assert-CiBlank $context.CopilotDaysActive 'CopilotDaysActive (two of three interactions undated)'
        $dated = New-CiProfile -Records @((New-CiRecord -Id 'y1' -At $script:ciNow), (New-CiRecord -Id 'y2' -At $script:ciNow.AddDays(-2)), (New-CiRecord -Id 'y3' -At $script:ciNow.AddDays(-2)))
        $datedContext = New-CiContext -Tenant (New-CiTenant -AuditProfile $dated)
        Assert-CiInt $datedContext.CopilotInteractions 3 'CopilotInteractions'
        Assert-CiInt $datedContext.CopilotDaysActive 2 'CopilotDaysActive (every interaction dated)'
    }
}

Describe 'Test-AuditLogCopilotPromptVerified -- THE veto: a verified prompt on a loaded, confirmed collection and nothing else' {
    It '<Case>: the veto is <Expect>' -ForEach @(
        @{ Case = 'prompts 3 on a confirmed family'; Set = @{ CopilotPrompts = 3 }; TenantArgs = @{}; Expect = $true }
        @{ Case = 'prompts 3 beside a partial read, no coverage statement and no ingestion confirmation (a positive needs none of them)'; Set = @{ CopilotPrompts = 3 }; TenantArgs = @{ Complete = $false; DaysRead = 14; Ingestion = $null }; Expect = $true }
        @{ Case = 'prompts 3, the family UNCONFIRMED (the real state until 2026-10-25)'; Set = @{ CopilotPrompts = 3 }; TenantArgs = @{ Confirmed = @() }; Expect = $false }
        @{ Case = 'prompts 3, the confirmation list missing from the tenant'; Set = @{ CopilotPrompts = 3 }; TenantArgs = @{ Confirmed = $null }; Expect = $false }
        @{ Case = 'prompts 3, only powerapps and flow confirmed'; Set = @{ CopilotPrompts = 3 }; TenantArgs = @{ Confirmed = @('powerapps', 'flow') }; Expect = $false }
        @{ Case = 'interactions 12 with a BLANK prompt count (no prompt metadata): the interactions are not prompts'; Set = @{ CopilotPrompts = ''; CopilotPromptsVerified = $false }; TenantArgs = @{}; Expect = $false }
        @{ Case = 'interactions 12 with a verified zero prompt count (the coverage stated)'; Set = @{ CopilotPrompts = 0 }; TenantArgs = @{ Coverage = $true }; Expect = $false }
        @{ Case = 'interactions 12 with a zero prompt count the coverage switch does not let through (stamped blank)'; Set = @{ CopilotPrompts = 0 }; TenantArgs = @{}; Expect = $false }
        @{ Case = 'prompts 3, the collection not loaded (the stamper stamps nothing)'; Set = @{ CopilotPrompts = 3 }; TenantArgs = @{ Loaded = $false }; Expect = $false }
    ) {
        $seat = New-CiSeat -Entry (New-CiEntry -Set $Set) -TenantArgs $TenantArgs
        $answer = Test-AuditLogCopilotPromptVerified -Ctx $seat.Ctx -Tenant $seat.Tenant
        $answer | Should -BeOfType ([bool])
        $answer | Should -Be $Expect -Because $Case
    }

    It 'a hand-set prompt count of <Case> (nothing stamped it) is <Expect> on a loaded, confirmed collection' -ForEach @(
        @{ Case = '3'; Value = 3; Expect = $true }
        @{ Case = 'the text 3'; Value = '3'; Expect = $true }
        @{ Case = 'the empty text'; Value = ''; Expect = $false }
        @{ Case = '$null'; Value = $null; Expect = $false }
        @{ Case = 'only blanks'; Value = '   '; Expect = $false }
        @{ Case = '0'; Value = 0; Expect = $false }
        @{ Case = 'the text 0'; Value = '0'; Expect = $false }
        @{ Case = 'a negative number'; Value = -1; Expect = $false }
        @{ Case = 'text that is no number'; Value = 'abc'; Expect = $false }
        @{ Case = 'a fraction'; Value = 3.5; Expect = $false }
        @{ Case = 'a list'; Value = @(1, 2); Expect = $false }
        @{ Case = 'the boolean true'; Value = $true; Expect = $false }
        @{ Case = 'a number beyond Int32'; Value = [long]3000000000; Expect = $false }
    ) {
        $answer = Test-AuditLogCopilotPromptVerified -Ctx (New-CiBareContext @{ CopilotPrompts = $Value }) -Tenant (New-CiTenant)
        $answer | Should -BeOfType ([bool])
        $answer | Should -Be $Expect -Because $Case
    }

    It 'a hand-set prompt count of 3 is no veto when the collection cannot speak: <Case>' -ForEach @(
        @{ Case = 'the collection is not loaded'; Tenant = { New-CiTenant -Loaded $false } }
        @{ Case = 'the family is unconfirmed'; Tenant = { New-CiTenant -Confirmed @() } }
        @{ Case = 'the confirmation list is missing'; Tenant = { New-CiTenant -Confirmed $null } }
        @{ Case = 'the profile is $null'; Tenant = { New-CiTenant -AuditProfile $null } }
        @{ Case = 'the profile is text'; Tenant = { New-CiTenant -AuditProfile 'a profile' } }
        @{ Case = 'the profile is an array'; Tenant = { New-CiTenant -AuditProfile @('a', 'b') } }
        @{ Case = 'the tenant is empty'; Tenant = { @{} } }
        @{ Case = 'the tenant is $null'; Tenant = { $null } }
        @{ Case = 'the tenant is text'; Tenant = { 'a tenant' } }
        @{ Case = 'the tenant is an array'; Tenant = { @(1, 2) } }
        @{ Case = 'the tenant is an ordered dictionary, which is no hashtable'; Tenant = { [ordered]@{ AuditLogLoaded = $true; AuditLogProfile = @{}; AuditLogConfirmedFamilies = [string[]]@('copilot') } } }
    ) {
        $answer = Test-AuditLogCopilotPromptVerified -Ctx (New-CiBareContext @{ CopilotPrompts = 3 }) -Tenant (& $Tenant)
        $answer | Should -BeOfType ([bool])
        $answer | Should -BeFalse -Because $Case
    }

    It 'a context that cannot hold a count is no veto and no error: <Case>' -ForEach @(
        @{ Case = '$null'; Ctx = { $null } }
        @{ Case = 'an object without the property'; Ctx = { [pscustomobject]@{ Other = 1 } } }
        @{ Case = 'text'; Ctx = { 'a context' } }
        @{ Case = 'a number'; Ctx = { 5 } }
        @{ Case = 'a table holding the key (a context is an object, not a table)'; Ctx = { @{ CopilotPrompts = 3 } } }
    ) {
        $answer = Test-AuditLogCopilotPromptVerified -Ctx (& $Ctx) -Tenant (New-CiTenant)
        $answer | Should -BeOfType ([bool])
        $answer | Should -BeFalse -Because $Case
    }

    It 'an interaction that is <Case> never supplies a prompt: the real store counts none, so the stamped figure is blank and the veto stays false' -ForEach @(
        @{ Case = 'HOST-ONLY (no identity, a host the fallback table lists) even with a prompt in its messages'; Operation = 'CopilotInteraction'; Identity = ''; AppHost = 'Word'; Messages = 'prompt' }
        @{ Case = 'a Copilot Studio agent conversation with a prompt in its messages'; Operation = 'CopilotInteraction'; Identity = 'studio'; AppHost = 'Teams'; Messages = 'prompt' }
        @{ Case = 'an agent AUTHORING event'; Operation = 'BotCreate'; Identity = ''; AppHost = 'Word'; Messages = 'none' }
        @{ Case = 'an interaction of ANOTHER product (an unknown identity) with a prompt in its messages'; Operation = 'CopilotInteraction'; Identity = 'other'; AppHost = 'Word'; Messages = 'prompt' }
        @{ Case = 'identity-confirmed but its messages hold no prompt'; Operation = 'CopilotInteraction'; Identity = 'confirmed'; AppHost = 'Word'; Messages = 'noprompt' }
        @{ Case = 'identity-confirmed with no message metadata at all'; Operation = 'CopilotInteraction'; Identity = 'confirmed'; AppHost = 'Word'; Messages = 'none' }
    ) {
        $messageList = switch ($Messages) { 'prompt' { @(@{ Id = 'p1'; isPrompt = $true }, @{ Id = 'p2'; isPrompt = $false }) } 'noprompt' { @(@{ Id = 'p3'; isPrompt = $false }) } default { $null } }
        $identityText = switch ($Identity) { 'studio' { $script:ciStudio } 'other' { 'Copilot.Security.SecurityCopilot' } 'confirmed' { $script:ciIdentity } default { '' } }
        $built = New-CiProfile -Records @((New-CiRecord -Id 'e1' -Operation $Operation -Identity $identityText -AppHost $AppHost -Messages $messageList))
        $tenant = New-CiTenant -AuditProfile $built
        $context = New-CiContext -Tenant $tenant
        Assert-CiBlank $context.CopilotPrompts 'CopilotPrompts'
        $answer = Test-AuditLogCopilotPromptVerified -Ctx $context -Tenant $tenant
        $answer | Should -BeOfType ([bool])
        $answer | Should -BeFalse -Because $Case
    }

    It 'CONTROL: an identity-confirmed interaction with a prompt in its messages is the veto, through the same real store, stamper and reader' {
        $built = New-CiProfile -Records @((New-CiRecord -Id 'c1' -Messages @(@{ Id = 'p1'; isPrompt = $true }, @{ Id = 'p2'; isPrompt = $false })))
        $tenant = New-CiTenant -AuditProfile $built
        $context = New-CiContext -Tenant $tenant
        Assert-CiInt $context.CopilotPrompts 1 'CopilotPrompts'
        $answer = Test-AuditLogCopilotPromptVerified -Ctx $context -Tenant $tenant
        $answer | Should -BeOfType ([bool])
        $answer | Should -BeTrue
        (Test-AuditLogCopilotPromptVerified -Ctx $context -Tenant (New-CiTenant -AuditProfile $built -Confirmed @())) | Should -BeFalse -Because 'the same seat with the family unconfirmed'
    }
}

Describe 'Get-AuditLogCopilotUse -- the states, in order: Positive, Unread, MeasuredZero, ObservedZero' {
    BeforeAll {
        # The entry of a user the collector saw nothing of: every count 0, no prompt figure, no day count, no hosts.
        $script:ciQuiet = @{ CopilotInteractions = 0; CopilotPrompts = ''; CopilotPromptsVerified = $false; CopilotDaysActive = 0; CopilotDaysVerified = $false; CopilotHosts = ''; CopilotGroundedInteractions = 0; CopilotLastInteractionUtc = '' }
    }

    It 'Positive: the members are the stamped values by type, and nothing else is a member' {
        $seat = New-CiSeat
        $use = Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $seat.Tenant
        $use | Should -BeOfType ([hashtable])
        @($use.Keys | Sort-Object) | Should -Be @('DaysActive', 'Grounded', 'HostSentence', 'Hosts', 'Interactions', 'Prompts', 'Sentence', 'State' | Sort-Object)
        $use.State | Should -BeExactly 'Positive'
        Assert-CiInt $use.Interactions 12 'Interactions'
        Assert-CiInt $use.DaysActive 5 'DaysActive'
        Assert-CiInt $use.Prompts 9 'Prompts'
        Assert-CiInt $use.Grounded 4 'Grounded'
        $use.Hosts | Should -BeExactly 'Teams 7; Word 3; Chat 2'
        $use.Sentence | Should -BeExactly 'The audit log shows 12 Copilot interactions on 5 days observed in the last 90 days, 4 with accessed resources, 9 prompts.'
        $use.HostSentence | Should -BeExactly 'Most used in Teams (7), Word (3) and Chat (2).'
    }

    It 'Positive, <Case>: the intensity sentence and the host sentence read as written' -ForEach @(
        @{ Case = 'a day count that is unread (not every interaction dated) leaves " on M days" out'; Set = @{ CopilotDaysVerified = $false }; TenantArgs = @{}
            Sentence = 'The audit log shows 12 Copilot interactions observed in the last 90 days, 4 with accessed resources, 9 prompts.'; HostSentence = 'Most used in Teams (7), Word (3) and Chat (2).' }
        @{ Case = 'nothing grounded and no prompt figure leave both parts out'; Set = @{ CopilotGroundedInteractions = 0; CopilotPrompts = ''; CopilotPromptsVerified = $false }; TenantArgs = @{}
            Sentence = 'The audit log shows 12 Copilot interactions on 5 days observed in the last 90 days.'; HostSentence = 'Most used in Teams (7), Word (3) and Chat (2).' }
        @{ Case = 'a verified zero prompt count (the coverage stated) is no prompt part'; Set = @{ CopilotPrompts = 0 }; TenantArgs = @{ Coverage = $true }
            Sentence = 'The audit log shows 12 Copilot interactions on 5 days observed in the last 90 days, 4 with accessed resources.'; HostSentence = 'Most used in Teams (7), Word (3) and Chat (2).' }
        @{ Case = 'a measured zero grounded count (the coverage stated) is no grounded part'; Set = @{ CopilotGroundedInteractions = 0 }; TenantArgs = @{ Coverage = $true }
            Sentence = 'The audit log shows 12 Copilot interactions on 5 days observed in the last 90 days, 9 prompts.'; HostSentence = 'Most used in Teams (7), Word (3) and Chat (2).' }
        @{ Case = 'one of each reads in the singular'; Set = @{ CopilotInteractions = 1; CopilotDaysActive = 1; CopilotGroundedInteractions = 1; CopilotPrompts = 1; CopilotHosts = 'Word 1' }; TenantArgs = @{}
            Sentence = 'The audit log shows 1 Copilot interaction on 1 day observed in the last 90 days, 1 with accessed resources, 1 prompt.'; HostSentence = 'Most used in Word (1).' }
        @{ Case = 'a partial read (63 of the 90 days) says so'; Set = @{}; TenantArgs = @{ Complete = $false; DaysRead = 63 }
            Sentence = 'The audit log shows 12 Copilot interactions on 5 days observed in the collected portions of the last 90 days, 4 with accessed resources, 9 prompts.'; HostSentence = 'Most used in Teams (7), Word (3) and Chat (2).' }
        @{ Case = 'a read that covered no whole day uses the generic window'; Set = @{}; TenantArgs = @{ Complete = $false; DaysRead = 0 }
            Sentence = 'The audit log shows 12 Copilot interactions on 5 days observed in the collected audit log window, 4 with accessed resources, 9 prompts.'; HostSentence = 'Most used in Teams (7), Word (3) and Chat (2).' }
        @{ Case = 'the longest form: four-digit counts and a 180-day window read in part'; Set = @{ CopilotInteractions = 1234; CopilotDaysActive = 90; CopilotGroundedInteractions = 1000; CopilotPrompts = 2000 }; TenantArgs = @{ WindowDays = 180; Complete = $false; DaysRead = 120 }
            Sentence = 'The audit log shows 1234 Copilot interactions on 90 days observed in the collected portions of the last 180 days, 1000 with accessed resources, 2000 prompts.'; HostSentence = 'Most used in Teams (7), Word (3) and Chat (2).' }
        @{ Case = 'a family that was neither loaded nor observed still speaks: a positive survives every partial state'; Set = @{}; TenantArgs = @{ FamilyLoaded = $false; Observed = $false; Complete = $false; DaysRead = 0 }
            Sentence = 'The audit log shows 12 Copilot interactions on 5 days observed in the collected audit log window, 4 with accessed resources, 9 prompts.'; HostSentence = 'Most used in Teams (7), Word (3) and Chat (2).' }
        @{ Case = 'no coverage statement and an unread ingestion preflight change nothing (a positive needs neither)'; Set = @{}; TenantArgs = @{ Coverage = $false; Ingestion = $null }
            Sentence = 'The audit log shows 12 Copilot interactions on 5 days observed in the last 90 days, 4 with accessed resources, 9 prompts.'; HostSentence = 'Most used in Teams (7), Word (3) and Chat (2).' }
        @{ Case = 'an empty host list leaves the host sentence blank'; Set = @{ CopilotHosts = '' }; TenantArgs = @{}
            Sentence = 'The audit log shows 12 Copilot interactions on 5 days observed in the last 90 days, 4 with accessed resources, 9 prompts.'; HostSentence = '' }
        @{ Case = 'a host list with no readable part leaves the host sentence blank'; Set = @{ CopilotHosts = 'Teams; Word x' }; TenantArgs = @{}
            Sentence = 'The audit log shows 12 Copilot interactions on 5 days observed in the last 90 days, 4 with accessed resources, 9 prompts.'; HostSentence = '' }
    ) {
        $seat = New-CiSeat -Entry (New-CiEntry -Set $Set) -TenantArgs $TenantArgs
        $use = Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $seat.Tenant
        $use.State | Should -BeExactly 'Positive'
        $use.Sentence | Should -BeExactly $Sentence
        if ($HostSentence.Length -eq 0) { Assert-CiBlank $use.HostSentence 'HostSentence' } else { $use.HostSentence | Should -BeExactly $HostSentence }
    }

    It 'Positive, a hand-set 0 for the day count, the grounded count and the prompt count is no phrase: the sentence names positives only' {
        $bare = New-CiBareContext @{ CopilotInteractions = 12; CopilotDaysActive = 0; CopilotGroundedInteractions = 0; CopilotPrompts = 0; CopilotHosts = 'Teams 7' }
        $use = Get-AuditLogCopilotUse -Ctx $bare -Tenant (New-CiTenant)
        $use.State | Should -BeExactly 'Positive'
        Assert-CiInt $use.DaysActive 0 'DaysActive (a stamped zero is read as the number 0)'
        Assert-CiInt $use.Grounded 0 'Grounded'
        Assert-CiInt $use.Prompts 0 'Prompts'
        $use.Sentence | Should -BeExactly 'The audit log shows 12 Copilot interactions observed in the last 90 days.'
        $use.HostSentence | Should -BeExactly 'Most used in Teams (7).'
    }

    It 'Positive, a day count that is unread is a blank member and the figures beside it are kept' {
        $seat = New-CiSeat -Entry (New-CiEntry -Set @{ CopilotDaysVerified = $false })
        $use = Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $seat.Tenant
        $use.State | Should -BeExactly 'Positive'
        Assert-CiBlank $use.DaysActive 'DaysActive'
        Assert-CiInt $use.Interactions 12 'Interactions'
        Assert-CiInt $use.Prompts 9 'Prompts'
    }

    It 'MeasuredZero: <Case> -- the state, and the stamped zeros as [int] 0 beside a blank prompt figure' -ForEach @(
        @{ Case = 'a quiet entry with all five conditions met'; Quiet = $true }
        @{ Case = 'no entry for the user at all (a quiet tenant)'; Quiet = $false }
    ) {
        if ($Quiet) { $seat = New-CiSeat -Entry (New-CiEntry -Set $script:ciQuiet) -TenantArgs @{ Coverage = $true } }
        else { $tenant = New-CiTenant -Coverage $true; $seat = [pscustomobject]@{ Ctx = (New-CiContext -Tenant $tenant); Tenant = $tenant } }
        $use = Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $seat.Tenant
        $use.State | Should -BeExactly 'MeasuredZero'
        Assert-CiInt $use.Interactions 0 'Interactions (a measured zero is the number 0)'
        Assert-CiInt $use.DaysActive 0 'DaysActive'
        Assert-CiInt $use.Grounded 0 'Grounded'
        Assert-CiBlank $use.Prompts 'Prompts (a zero prompt count needs its own verification)'
        foreach ($member in 'Hosts', 'Sentence', 'HostSentence') { Assert-CiBlank $use[$member] $member }
    }

    It 'ObservedZero: <Case> -- the stamper left the count blank, and the reader says so: State ObservedZero, Interactions the empty text and never the number 0' -ForEach @(
        @{ Case = 'the coverage switch is off'; TenantArgs = @{ Coverage = $false } }
        @{ Case = 'the read is incomplete (63 of the 90 days) with the coverage stated'; TenantArgs = @{ Coverage = $true; Complete = $false; DaysRead = 63 } }
        @{ Case = 'the ingestion preflight is unread, with the coverage stated'; TenantArgs = @{ Coverage = $true; Ingestion = $null } }
        @{ Case = 'auditing is off, with the coverage stated'; TenantArgs = @{ Coverage = $true; Ingestion = $false } }
    ) {
        $seat = New-CiSeat -Entry (New-CiEntry -Set $script:ciQuiet) -TenantArgs $TenantArgs
        Assert-CiBlank $seat.Ctx.CopilotInteractions 'the stamped count (the control: the stamper left it blank)'
        $use = Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $seat.Tenant
        $use.State | Should -BeExactly 'ObservedZero'
        Assert-CiBlank $use.Interactions 'Interactions'
        foreach ($member in 'DaysActive', 'Prompts', 'Grounded', 'Hosts', 'Sentence', 'HostSentence') { Assert-CiBlank $use[$member] $member }
    }

    It 'a stamped value of <Case> on an eligible, observed family is <Expect> -- only an [int] 0 is a measured zero (0 -eq the empty text is true, and a reversed compare would read a blank as one)' -ForEach @(
        @{ Case = 'the [int] 0'; Value = 0; Expect = 'MeasuredZero' }
        @{ Case = 'the empty text'; Value = ''; Expect = 'ObservedZero' }
        @{ Case = 'only blanks'; Value = '   '; Expect = 'ObservedZero' }
        @{ Case = '$null'; Value = $null; Expect = 'ObservedZero' }
        @{ Case = 'the text 0'; Value = '0'; Expect = 'ObservedZero' }
        @{ Case = 'a [long] 0'; Value = [long]0; Expect = 'ObservedZero' }
        @{ Case = 'a [double] 0'; Value = 0.0; Expect = 'ObservedZero' }
        @{ Case = 'the boolean false'; Value = $false; Expect = 'ObservedZero' }
        @{ Case = 'a negative [int]'; Value = -1; Expect = 'ObservedZero' }
    ) {
        $use = Get-AuditLogCopilotUse -Ctx (New-CiBareContext @{ CopilotInteractions = $Value }) -Tenant (New-CiTenant)
        $use.State | Should -BeExactly $Expect -Because $Case
        if ($Expect -eq 'MeasuredZero') { Assert-CiInt $use.Interactions 0 'Interactions' } else { Assert-CiBlank $use.Interactions 'Interactions (a blank is never turned into a zero)' }
    }

    It 'Unread, strict D1: <Case> -- every member is the empty text although the context holds the positives' -ForEach @(
        @{ Case = 'the family is UNCONFIRMED (the real state until 2026-10-25)'; TenantArgs = @{ Confirmed = @() } }
        @{ Case = 'the confirmation list is missing from the tenant'; TenantArgs = @{ Confirmed = $null } }
        @{ Case = 'only powerapps and flow are confirmed'; TenantArgs = @{ Confirmed = @('powerapps', 'flow') } }
    ) {
        $seat = New-CiSeat -TenantArgs $TenantArgs
        Assert-CiInt $seat.Ctx.CopilotInteractions 12 'the positive stays on the context (the control)'
        Assert-CiInt $seat.Ctx.CopilotPrompts 9 'the prompt count stays on the context (the control)'
        Assert-CiUseUnread (Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $seat.Tenant) $Case
    }

    It 'Unread, strict D1: <Case>, with a QUIET entry and the coverage stated -- no zero is claimed for a family nobody confirmed, observed or measured' -ForEach @(
        @{ Case = 'the family is UNCONFIRMED (the real state until 2026-10-25)'; TenantArgs = @{ Confirmed = @(); Coverage = $true } }
        @{ Case = 'the confirmation list is missing from the tenant'; TenantArgs = @{ Confirmed = $null; Coverage = $true } }
        @{ Case = 'only powerapps and flow are confirmed'; TenantArgs = @{ Confirmed = @('powerapps', 'flow'); Coverage = $true } }
    ) {
        $seat = New-CiSeat -Entry (New-CiEntry -Set $script:ciQuiet) -TenantArgs $TenantArgs
        Assert-CiBlank $seat.Ctx.CopilotInteractions 'the stamped count (the stamper leaves a zero of an unconfirmed family blank)'
        Assert-CiUseUnread (Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $seat.Tenant) $Case
        # CONTROL: the same seat with the family confirmed is a measured zero.
        $control = New-CiSeat -Entry (New-CiEntry -Set $script:ciQuiet) -TenantArgs @{ Coverage = $true }
        (Get-AuditLogCopilotUse -Ctx $control.Ctx -Tenant $control.Tenant).State | Should -BeExactly 'MeasuredZero'
    }

    It 'Unread: a hand-set positive count counts for nothing when <Case>' -ForEach @(
        @{ Case = 'the collection is not loaded'; Tenant = { New-CiTenant -Loaded $false } }
        @{ Case = 'the profile is $null'; Tenant = { New-CiTenant -AuditProfile $null } }
        @{ Case = 'the profile is text'; Tenant = { New-CiTenant -AuditProfile 'a profile' } }
        @{ Case = 'the profile is an array'; Tenant = { New-CiTenant -AuditProfile @('a', 'b') } }
        @{ Case = 'the tenant is empty'; Tenant = { @{} } }
        @{ Case = 'the tenant is $null'; Tenant = { $null } }
        @{ Case = 'the tenant is text'; Tenant = { 'a tenant' } }
        @{ Case = 'the tenant is an ordered dictionary, which is no hashtable'; Tenant = { [ordered]@{ AuditLogLoaded = $true; AuditLogProfile = @{}; AuditLogConfirmedFamilies = [string[]]@('copilot') } } }
    ) {
        $context = New-CiBareContext @{ CopilotInteractions = 12; CopilotPrompts = 9; CopilotDaysActive = 5; CopilotHosts = 'Teams 7'; CopilotGroundedInteractions = 4 }
        Assert-CiUseUnread (Get-AuditLogCopilotUse -Ctx $context -Tenant (& $Tenant)) $Case
    }

    It 'Unread: <Case> -- nothing positive on the context and the family cannot vouch for a zero' -ForEach @(
        @{ Case = 'the copilot family was not Loaded'; TenantArgs = @{ Coverage = $true; FamilyLoaded = $false } }
        @{ Case = 'the copilot pipeline was never observed'; TenantArgs = @{ Coverage = $true; Observed = $false } }
    ) {
        $seat = New-CiSeat -Entry (New-CiEntry -Set $script:ciQuiet) -TenantArgs $TenantArgs
        Assert-CiUseUnread (Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $seat.Tenant) $Case
    }

    It 'Unread (R1): a raw profile count that is <Case> is an unknown, never an absence -- and the same seat with a real 0 is not Unread' -ForEach @(
        @{ Case = 'text the stamper cannot read'; Raw = 'abc' }
        @{ Case = 'a negative number'; Raw = -3 }
        @{ Case = 'a fraction'; Raw = 2.5 }
        @{ Case = 'a list'; Raw = @(1, 2) }
    ) {
        $unreadable = @{}
        foreach ($key in $script:ciQuiet.Keys) { $unreadable[$key] = $script:ciQuiet[$key] }
        $unreadable['CopilotInteractions'] = $Raw
        $seat = New-CiSeat -Entry (New-CiEntry -Set $unreadable) -TenantArgs @{ Coverage = $true }
        Assert-CiBlank $seat.Ctx.CopilotInteractions 'the stamped count (an unreadable raw count is stamped unread)'
        Assert-CiUseUnread (Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $seat.Tenant) $Case
        $control = New-CiSeat -Entry (New-CiEntry -Set $script:ciQuiet) -TenantArgs @{ Coverage = $true }
        (Get-AuditLogCopilotUse -Ctx $control.Ctx -Tenant $control.Tenant).State | Should -BeExactly 'MeasuredZero'
    }

    It 'Unread (R1): the raw profile entry holds a positive the context does not show (a context nobody stamped), but the same positive ON the context is Positive' {
        $tenant = New-CiTenant -Entry (New-CiEntry -Set @{ CopilotInteractions = 5 })
        Assert-CiUseUnread (Get-AuditLogCopilotUse -Ctx (New-CiBareContext) -Tenant $tenant) 'a blank context beside a positive raw entry'
        (Get-AuditLogCopilotUse -Ctx (New-CiBareContext @{ CopilotInteractions = 5 }) -Tenant $tenant).State | Should -BeExactly 'Positive'
    }

    It 'a context that cannot hold a count is Unread with every member blank, and an error is never raised: <Case>' -ForEach @(
        @{ Case = '$null'; Ctx = { $null } }
        @{ Case = 'an object without the properties'; Ctx = { [pscustomobject]@{ Other = 1 } } }
        @{ Case = 'text'; Ctx = { 'a context' } }
        @{ Case = 'a number'; Ctx = { 5 } }
        @{ Case = 'a table holding the keys'; Ctx = { @{ CopilotInteractions = 3 } } }
    ) {
        Assert-CiUseUnread (Get-AuditLogCopilotUse -Ctx (& $Ctx) -Tenant (New-CiTenant)) $Case
    }

    It 'the intensity sentence carries no host list, whatever the host list is (a three-word label made a one-sentence form 41 words: plan evidence E2c)' {
        $seat = New-CiSeat -Entry (New-CiEntry -Set @{ CopilotHosts = 'Security Copilot Standalone 400; Copilot in Azure 300; Copilot in Defender 200' })
        $use = Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $seat.Tenant
        $use.Sentence | Should -Not -Match 'Azure|Defender|Security|Most used|\('
        $use.HostSentence | Should -BeExactly 'Most used in Security Copilot Standalone (400), Copilot in Azure (300) and Copilot in Defender (200).'
    }
}

Describe 'Get-AuditLogCopilotUse -- the host sentence: the three busiest hosts named, the rest counted, the full list left to the CSV' {
    It 'a host list of <Hosts> reads "<Expect>"' -ForEach @(
        @{ Hosts = 'Word 12'; Expect = 'Most used in Word (12).' }
        @{ Hosts = 'Teams 7; Word 3'; Expect = 'Most used in Teams (7) and Word (3).' }
        @{ Hosts = 'Teams 7; Word 3; Chat 2'; Expect = 'Most used in Teams (7), Word (3) and Chat (2).' }
        @{ Hosts = 'Teams 7; Word 3; Chat 1; Loop 1'; Expect = 'Most used in Teams (7), Word (3) and Chat (1), with 1 other host.' }
        @{ Hosts = 'Teams 7; Word 3; Chat 2; Loop 1; Excel 1'; Expect = 'Most used in Teams (7), Word (3) and Chat (2), with 2 other hosts.' }
        @{ Hosts = 'Chat 1; Word 9; Teams 5'; Expect = 'Most used in Word (9), Teams (5) and Chat (1).' }
        @{ Hosts = 'Word 5; Teams 5; Chat 5; Loop 5'; Expect = 'Most used in Chat (5), Loop (5) and Teams (5), with 1 other host.' }
        @{ Hosts = 'teams 5; Chat 5'; Expect = 'Most used in Chat (5) and teams (5).' }
        @{ Hosts = 'Security Copilot Standalone 400; Copilot in Azure 300; Copilot in Defender 200; Word 1'; Expect = 'Most used in Security Copilot Standalone (400), Copilot in Azure (300) and Copilot in Defender (200), with 1 other host.' }
        @{ Hosts = 'Teams 7; Word; Chat x; ; Loop 0; Planner 2; Excel -1; Forms 1.5'; Expect = 'Most used in Teams (7) and Planner (2).' }
        @{ Hosts = '  Teams   7 ;Word 3  '; Expect = 'Most used in Teams (7) and Word (3).' }
        @{ Hosts = ''; Expect = '' }
        @{ Hosts = 'Teams; Word'; Expect = '' }
    ) {
        $seat = New-CiSeat -Entry (New-CiEntry -Set @{ CopilotHosts = $Hosts })
        $use = Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $seat.Tenant
        $use.State | Should -BeExactly 'Positive'
        if ($Expect.Length -eq 0) { Assert-CiBlank $use.HostSentence 'HostSentence' } else { $use.HostSentence | Should -BeExactly $Expect }
    }

    It 'the 36 labels the collector can write, through the real store: the three busiest are named, the other 33 are counted, and the full list stays on the context' {
        $labelNames = @(InModuleScope AuditLogCollection { $script:AuditLogCopilotHostLabelNames })
        $records = [System.Collections.Generic.List[object]]::new()
        $serial = 0
        foreach ($labelName in $labelNames) {
            $times = switch ($labelName) { 'Security Copilot Standalone' { 40 } 'Copilot in Azure' { 30 } 'Copilot in Defender' { 20 } default { 1 } }
            for ($index = 0; $index -lt $times; $index++) { $serial++; $records.Add((New-CiRecord -Id "h$serial" -AppHost $labelName)) }
        }
        $serial++; $records.Add((New-CiRecord -Id "h$serial" -AppHost 'NoSuchHost'))
        $built = New-CiProfile -Records $records.ToArray()
        @($built[$script:ciUpn].CopilotHosts -split ';').Count | Should -Be 36 -Because 'the collector writes at most 36 host labels: 34 names of their own, Chat for five surfaces and Other'
        $tenant = New-CiTenant -AuditProfile $built
        $context = New-CiContext -Tenant $tenant
        @($context.CopilotHosts -split ';').Count | Should -Be 36 -Because 'the full list stays on the context (and in the CSV and the dashboard)'
        $use = Get-AuditLogCopilotUse -Ctx $context -Tenant $tenant
        $use.State | Should -BeExactly 'Positive'
        $use.HostSentence | Should -BeExactly 'Most used in Security Copilot Standalone (40), Copilot in Azure (30) and Copilot in Defender (20), with 33 other hosts.'
        $use.Sentence | Should -Not -Match 'Azure|Defender|Security|Most used'
    }
}

Describe 'Get-AuditLogCopilotHostCount -- the count after one label, never a substring' {
    BeforeAll {
        $script:ciHostList = 'Teams 12; Word 3; Chat 40; Copilot in Azure 300; Teams Rooms 5'
    }

    It 'the label <Label> counts <Expect> in "Teams 12; Word 3; Chat 40; Copilot in Azure 300; Teams Rooms 5"' -ForEach @(
        @{ Label = 'Teams'; Expect = 12 }
        @{ Label = 'teams'; Expect = 12 }
        @{ Label = '  TEAMS  '; Expect = 12 }
        @{ Label = 'Word'; Expect = 3 }
        @{ Label = 'Chat'; Expect = 40 }
        @{ Label = 'Copilot in Azure'; Expect = 300 }
        @{ Label = 'copilot in azure'; Expect = 300 }
        @{ Label = 'Teams Rooms'; Expect = 5 }
        @{ Label = 'Loop'; Expect = 0 }
        @{ Label = 'Team'; Expect = 0 }
        @{ Label = 'eams'; Expect = 0 }
        @{ Label = 'Azure'; Expect = 0 }
        @{ Label = 'Copilot'; Expect = 0 }
        @{ Label = 'Rooms'; Expect = 0 }
        @{ Label = 'Teams 12'; Expect = 0 }
        @{ Label = ''; Expect = 0 }
        @{ Label = '   '; Expect = 0 }
    ) {
        $seat = New-CiSeat -Entry (New-CiEntry -Set @{ CopilotHosts = $script:ciHostList })
        $answer = Get-AuditLogCopilotHostCount -Ctx $seat.Ctx -Tenant $seat.Tenant -Host $Label
        $answer | Should -BeOfType ([int])
        $answer | Should -Be $Expect -Because "the label '$Label'"
        (Get-AuditLogCopilotHostCount -Ctx $seat.Ctx -Tenant $seat.Tenant -HostLabel $Label) | Should -Be $Expect -Because 'the parameter by its own name'
    }

    It 'a host part whose count cannot be read counts 0, and the parts beside it are read on their own: "<Hosts>"' -ForEach @(
        @{ Hosts = 'Teams x; Word 3'; Label = 'Teams'; Expect = 0 }
        @{ Hosts = 'Teams x; Word 3'; Label = 'Word'; Expect = 3 }
        @{ Hosts = 'Teams 0; Word 3'; Label = 'Teams'; Expect = 0 }
        @{ Hosts = 'Teams -4; Word 3'; Label = 'Teams'; Expect = 0 }
        @{ Hosts = 'Teams 1.5; Word 3'; Label = 'Teams'; Expect = 0 }
        @{ Hosts = 'Teams; Word 3'; Label = 'Teams'; Expect = 0 }
        @{ Hosts = 'Teams 3; teams 2'; Label = 'Teams'; Expect = 5 }
    ) {
        $seat = New-CiSeat -Entry (New-CiEntry -Set @{ CopilotHosts = $Hosts })
        $answer = Get-AuditLogCopilotHostCount -Ctx $seat.Ctx -Tenant $seat.Tenant -Host $Label
        $answer | Should -BeOfType ([int])
        $answer | Should -Be $Expect -Because "the label '$Label' in '$Hosts'"
    }

    It 'the answer is 0 unless the use is Positive: <Case>' -ForEach @(
        @{ Case = 'the family is UNCONFIRMED although the host list is stamped'; Make = { $seat = New-CiSeat -Entry (New-CiEntry -Set @{ CopilotHosts = 'Teams 12' }) -TenantArgs @{ Confirmed = @() }; @($seat.Ctx, $seat.Tenant) } }
        @{ Case = 'the collection is not loaded and the list is hand-set'; Make = { @((New-CiBareContext @{ CopilotInteractions = 12; CopilotHosts = 'Teams 12' }), (New-CiTenant -Loaded $false)) } }
        @{ Case = 'the interaction count is blank beside a hand-set list'; Make = { @((New-CiBareContext @{ CopilotHosts = 'Teams 12' }), (New-CiTenant)) } }
        @{ Case = 'the interaction count is a measured zero beside a hand-set list'; Make = { @((New-CiBareContext @{ CopilotInteractions = 0; CopilotHosts = 'Teams 12' }), (New-CiTenant)) } }
        @{ Case = 'the context is $null'; Make = { @($null, (New-CiTenant)) } }
        @{ Case = 'the tenant is $null'; Make = { @((New-CiBareContext @{ CopilotInteractions = 12; CopilotHosts = 'Teams 12' }), $null) } }
    ) {
        $pair = & $Make
        $answer = Get-AuditLogCopilotHostCount -Ctx $pair[0] -Tenant $pair[1] -Host 'Teams'
        $answer | Should -BeOfType ([int])
        $answer | Should -Be 0 -Because $Case
    }

    It 'CONTROL: the same hand-set seat on a loaded, confirmed collection counts Teams' {
        $answer = Get-AuditLogCopilotHostCount -Ctx (New-CiBareContext @{ CopilotInteractions = 12; CopilotHosts = 'Teams 12' }) -Tenant (New-CiTenant) -Host 'Teams'
        $answer | Should -BeOfType ([int])
        $answer | Should -Be 12
    }
}

Describe 'Get-AuditLogCopilotSummaryState -- the ONE tenant-wide state with its reason: Unread, Observed (period incomplete / coverage not confirmed) or Measured' {
    It 'Measured: <Case>' -ForEach @(
        @{ Case = 'all five conditions hold (ingestion on, the family complete and observed, the coverage stated, confirmed)'; TenantArgs = @{ Coverage = $true }; Window = 'in the last 90 days' }
        @{ Case = 'the same on a 180-day window'; TenantArgs = @{ Coverage = $true; WindowDays = 180; DaysRead = 180 }; Window = 'in the last 180 days' }
    ) {
        $state = Get-AuditLogCopilotSummaryState -Tenant (New-CiTenant @TenantArgs)
        $state | Should -BeOfType ([hashtable])
        @($state.Keys | Sort-Object) | Should -Be @('Reason', 'State', 'Window')
        $state.State | Should -BeExactly 'Measured'
        Assert-CiBlank $state.Reason 'Reason'
        $state.Window | Should -BeExactly $Window
    }

    It 'Observed, <Reason>: <Case>' -ForEach @(
        @{ Case = 'the read is incomplete and the coverage stated'; TenantArgs = @{ Coverage = $true; Complete = $false; DaysRead = 63 }; Reason = 'period incomplete'; Window = 'in the 63 of the last 90 days the audit log covered' }
        @{ Case = 'the coverage switch is off over a complete read'; TenantArgs = @{ Coverage = $false }; Reason = 'coverage not confirmed'; Window = 'in the last 90 days' }
        @{ Case = 'the read is incomplete AND the coverage is not stated: the first failing condition (the read) is named'; TenantArgs = @{ Coverage = $false; Complete = $false; DaysRead = 63 }; Reason = 'period incomplete'; Window = 'in the 63 of the last 90 days the audit log covered' }
        @{ Case = 'the ingestion preflight is unread over a complete read with the coverage stated (the log''s coverage is unconfirmed either way)'; TenantArgs = @{ Coverage = $true; Ingestion = $null }; Reason = 'coverage not confirmed'; Window = 'in the last 90 days' }
        @{ Case = 'auditing is reported off over a complete read with the coverage stated'; TenantArgs = @{ Coverage = $true; Ingestion = $false }; Reason = 'coverage not confirmed'; Window = 'in the last 90 days' }
        @{ Case = 'the read covered no whole day'; TenantArgs = @{ Coverage = $true; Complete = $false; DaysRead = 0 }; Reason = 'period incomplete'; Window = 'in the collected audit log window' }
    ) {
        $state = Get-AuditLogCopilotSummaryState -Tenant (New-CiTenant @TenantArgs)
        $state.State | Should -BeExactly 'Observed'
        $state.Reason | Should -BeExactly $Reason
        $state.Window | Should -BeExactly $Window
    }

    It 'Unread: <Case> -- the reason and the window are the empty text' -ForEach @(
        @{ Case = 'the family is UNCONFIRMED (the real state until 2026-10-25), however complete and observed it is'; Tenant = { New-CiTenant -Coverage $true -Confirmed @() } }
        @{ Case = 'the confirmation list is missing from the tenant'; Tenant = { New-CiTenant -Coverage $true -Confirmed $null } }
        @{ Case = 'only powerapps and flow are confirmed'; Tenant = { New-CiTenant -Coverage $true -Confirmed @('powerapps', 'flow') } }
        @{ Case = 'the collection is not loaded although every family flag reads true'; Tenant = { New-CiTenant -Coverage $true -Loaded $false } }
        @{ Case = 'the profile is $null'; Tenant = { New-CiTenant -Coverage $true -AuditProfile $null } }
        @{ Case = 'the profile is text'; Tenant = { New-CiTenant -Coverage $true -AuditProfile 'a profile' } }
        @{ Case = 'the copilot family was not Loaded and the read is incomplete'; Tenant = { New-CiTenant -Coverage $true -FamilyLoaded $false -Complete $false } }
        @{ Case = 'the copilot pipeline was never observed'; Tenant = { New-CiTenant -Coverage $true -Observed $false } }
        @{ Case = 'the tenant carries no family table'; Tenant = { New-CiTenant -Coverage $true -Families @{} } }
        @{ Case = 'the tenant is empty'; Tenant = { @{} } }
        @{ Case = 'the tenant is $null'; Tenant = { $null } }
        @{ Case = 'the tenant is text'; Tenant = { 'a tenant' } }
        @{ Case = 'the tenant is an ordered dictionary, which is no hashtable'; Tenant = { [ordered]@{ AuditLogLoaded = $true; AuditLogProfile = @{}; AuditLogConfirmedFamilies = [string[]]@('copilot') } } }
    ) {
        $state = Get-AuditLogCopilotSummaryState -Tenant (& $Tenant)
        $state.State | Should -BeExactly 'Unread' -Because $Case
        Assert-CiBlank $state.Reason 'Reason'
        Assert-CiBlank $state.Window 'Window'
    }

    It 'the state belongs to the copilot family alone: a tenant that confirms every OTHER family is still Unread' {
        (Get-AuditLogCopilotSummaryState -Tenant (New-CiTenant -Coverage $true -Confirmed @('powerapps', 'flow'))).State | Should -BeExactly 'Unread'
        (Get-AuditLogCopilotSummaryState -Tenant (New-CiTenant -Coverage $true -Confirmed @('POWERAPPS', ' Copilot ', 'flow'))).State | Should -BeExactly 'Measured' -Because 'the list is read the way every reader reads it: trimmed, without regard to case'
    }
}

Describe 'The readers read the COPILOT block''s own flags -- a tenant whose three family blocks differ shows which family a reader reads (review findings RV-2 and RV-3)' {
    BeforeAll {
        # The entry of a user the collector saw nothing of: every count 0, no prompt figure, no day count, no hosts.
        $script:ciQuietMixed = @{ CopilotInteractions = 0; CopilotPrompts = ''; CopilotPromptsVerified = $false; CopilotDaysActive = 0; CopilotDaysVerified = $false; CopilotHosts = ''; CopilotGroundedInteractions = 0; CopilotLastInteractionUtc = '' }
    }

    # Every tenant of this Describe is built by New-CiMixedTenant, so the copilot block and the block powerapps and flow share hold DIFFERENT flags, each way round: a reader that read the
    # wrong family (or the tenant-level keys) answers differently from the copilot block's own reading.
    It 'the intensity sentence words its window from the copilot block alone: <Case>' -ForEach @(
        @{ Case = 'copilot cut short (63 of the 90 days), powerapps and flow read whole'; Copilot = @{ Complete = $false; DaysRead = 63 }; Others = @{}; Phrase = 'observed in the collected portions of the last 90 days' }
        @{ Case = 'copilot read whole, powerapps and flow cut short (63 of the 90 days)'; Copilot = @{}; Others = @{ Complete = $false; DaysRead = 63 }; Phrase = 'observed in the last 90 days' }
        @{ Case = 'copilot read no whole day, powerapps and flow read whole'; Copilot = @{ Complete = $false; DaysRead = 0 }; Others = @{}; Phrase = 'observed in the collected audit log window' }
        @{ Case = 'copilot read whole, powerapps and flow read no whole day'; Copilot = @{}; Others = @{ Complete = $false; DaysRead = 0 }; Phrase = 'observed in the last 90 days' }
        @{ Case = 'copilot neither loaded, observed nor complete (a positive survives every partial state), powerapps and flow fine'; Copilot = @{ Loaded = $false; Observed = $false; Complete = $false; DaysRead = 0 }; Others = @{}; Phrase = 'observed in the collected audit log window' }
    ) {
        $tenant = New-CiMixedTenant -Copilot $Copilot -Others $Others -Entry (New-CiEntry)
        $context = New-CiContext -Tenant $tenant
        Assert-CiInt $context.CopilotInteractions 12 'the stamped count (the control: a positive is copied from every state)'
        $use = Get-AuditLogCopilotUse -Ctx $context -Tenant $tenant
        $use.State | Should -BeExactly 'Positive'
        $use.Sentence | Should -BeExactly "The audit log shows 12 Copilot interactions on 5 days $Phrase, 4 with accessed resources, 9 prompts."
    }

    It 'the summary state reads the copilot block alone: <Case>' -ForEach @(
        @{ Case = 'copilot cut short (63), powerapps and flow read whole, the coverage stated'; Copilot = @{ Complete = $false; DaysRead = 63 }; Others = @{}; Coverage = $true; ExpectState = 'Observed'; ExpectReason = 'period incomplete'; ExpectWindow = 'in the 63 of the last 90 days the audit log covered' }
        @{ Case = 'copilot cut short (63), powerapps and flow read whole, the coverage NOT stated: the read is the first failing condition'; Copilot = @{ Complete = $false; DaysRead = 63 }; Others = @{}; Coverage = $false; ExpectState = 'Observed'; ExpectReason = 'period incomplete'; ExpectWindow = 'in the 63 of the last 90 days the audit log covered' }
        @{ Case = 'copilot cut short at 63, powerapps and flow cut short at 30: the window is the copilot block''s'; Copilot = @{ Complete = $false; DaysRead = 63 }; Others = @{ Complete = $false; DaysRead = 30 }; Coverage = $true; ExpectState = 'Observed'; ExpectReason = 'period incomplete'; ExpectWindow = 'in the 63 of the last 90 days the audit log covered' }
        @{ Case = 'copilot read no whole day, powerapps and flow read whole, the coverage stated'; Copilot = @{ Complete = $false; DaysRead = 0 }; Others = @{}; Coverage = $true; ExpectState = 'Observed'; ExpectReason = 'period incomplete'; ExpectWindow = 'in the collected audit log window' }
        @{ Case = 'copilot read whole, powerapps and flow cut short (63), the coverage NOT stated'; Copilot = @{}; Others = @{ Complete = $false; DaysRead = 63 }; Coverage = $false; ExpectState = 'Observed'; ExpectReason = 'coverage not confirmed'; ExpectWindow = 'in the last 90 days' }
        @{ Case = 'copilot read whole, powerapps and flow cut short (63), the coverage stated: Measured, the predicate asks the copilot block'; Copilot = @{}; Others = @{ Complete = $false; DaysRead = 63 }; Coverage = $true; ExpectState = 'Measured'; ExpectReason = ''; ExpectWindow = 'in the last 90 days' }
        @{ Case = 'copilot read whole, powerapps and flow read no whole day, the coverage stated'; Copilot = @{}; Others = @{ Complete = $false; DaysRead = 0 }; Coverage = $true; ExpectState = 'Measured'; ExpectReason = ''; ExpectWindow = 'in the last 90 days' }
        @{ Case = 'copilot not Loaded (nothing read), powerapps and flow fine, the coverage stated'; Copilot = @{ Loaded = $false; Complete = $false; DaysRead = 0 }; Others = @{}; Coverage = $true; ExpectState = 'Unread'; ExpectReason = ''; ExpectWindow = '' }
        @{ Case = 'copilot never observed (read to its end, no record returned), powerapps and flow fine, the coverage stated'; Copilot = @{ Observed = $false }; Others = @{}; Coverage = $true; ExpectState = 'Unread'; ExpectReason = ''; ExpectWindow = '' }
        @{ Case = 'copilot Loaded $false with Complete and PipelineObserved true (a block that claims a complete, observed read it never made: the absence predicate does not read Loaded), powerapps and flow fine, the coverage stated'; Copilot = @{ Loaded = $false }; Others = @{}; Coverage = $true; ExpectState = 'Unread'; ExpectReason = ''; ExpectWindow = '' }
        @{ Case = 'powerapps and flow not Loaded (nothing read), copilot fine, the coverage NOT stated'; Copilot = @{}; Others = @{ Loaded = $false; Complete = $false; DaysRead = 0 }; Coverage = $false; ExpectState = 'Observed'; ExpectReason = 'coverage not confirmed'; ExpectWindow = 'in the last 90 days' }
        @{ Case = 'powerapps and flow never observed, copilot fine, the coverage NOT stated'; Copilot = @{}; Others = @{ Observed = $false }; Coverage = $false; ExpectState = 'Observed'; ExpectReason = 'coverage not confirmed'; ExpectWindow = 'in the last 90 days' }
        @{ Case = 'powerapps and flow not Loaded, copilot fine, the coverage stated'; Copilot = @{}; Others = @{ Loaded = $false; Complete = $false; DaysRead = 0 }; Coverage = $true; ExpectState = 'Measured'; ExpectReason = ''; ExpectWindow = 'in the last 90 days' }
        @{ Case = 'powerapps and flow never observed, copilot fine, the coverage stated'; Copilot = @{}; Others = @{ Observed = $false }; Coverage = $true; ExpectState = 'Measured'; ExpectReason = ''; ExpectWindow = 'in the last 90 days' }
    ) {
        # (A row key becomes a variable and PowerShell variables ignore case: the answer is $summary, because a local $state would BE the row's $State -- hence the Expect prefix on the keys.)
        $tenant = New-CiMixedTenant -Copilot $Copilot -Others $Others -TenantArgs @{ Coverage = $Coverage }
        $summary = Get-AuditLogCopilotSummaryState -Tenant $tenant
        $summary.State | Should -BeExactly $ExpectState -Because $Case
        if ($ExpectReason.Length -eq 0) { Assert-CiBlank $summary.Reason 'Reason' } else { $summary.Reason | Should -BeExactly $ExpectReason -Because $Case }
        if ($ExpectWindow.Length -eq 0) { Assert-CiBlank $summary.Window 'Window' } else { $summary.Window | Should -BeExactly $ExpectWindow -Because $Case }
    }

    It 'a quiet seat: the copilot block''s Loaded and PipelineObserved flags decide Unread, never another family''s, and nothing positive is said -- <Case>' -ForEach @(
        @{ Case = 'copilot not Loaded (nothing read), powerapps and flow fine, the coverage stated'; Copilot = @{ Loaded = $false; Complete = $false; DaysRead = 0 }; Others = @{}; Coverage = $true; UseState = 'Unread' }
        @{ Case = 'copilot never observed, powerapps and flow fine, the coverage stated'; Copilot = @{ Observed = $false }; Others = @{}; Coverage = $true; UseState = 'Unread' }
        @{ Case = 'copilot Loaded $false with Complete and PipelineObserved true, powerapps and flow fine, the coverage stated (the stamper wrote a measured zero for it; the reader says Unread, as the summary state does)'; Copilot = @{ Loaded = $false }; Others = @{}; Coverage = $true; UseState = 'Unread' }
        @{ Case = 'powerapps and flow not Loaded, copilot fine, the coverage stated'; Copilot = @{}; Others = @{ Loaded = $false; Complete = $false; DaysRead = 0 }; Coverage = $true; UseState = 'MeasuredZero' }
        @{ Case = 'powerapps and flow not Loaded, copilot fine, the coverage NOT stated'; Copilot = @{}; Others = @{ Loaded = $false; Complete = $false; DaysRead = 0 }; Coverage = $false; UseState = 'ObservedZero' }
        @{ Case = 'powerapps and flow never observed, copilot fine, the coverage stated'; Copilot = @{}; Others = @{ Observed = $false }; Coverage = $true; UseState = 'MeasuredZero' }
        @{ Case = 'powerapps and flow never observed, copilot fine, the coverage NOT stated'; Copilot = @{}; Others = @{ Observed = $false }; Coverage = $false; UseState = 'ObservedZero' }
    ) {
        $tenant = New-CiMixedTenant -Copilot $Copilot -Others $Others -Entry $script:ciQuietMixed -TenantArgs @{ Coverage = $Coverage }
        $context = New-CiContext -Tenant $tenant
        $use = Get-AuditLogCopilotUse -Ctx $context -Tenant $tenant
        $use.State | Should -BeExactly $UseState -Because $Case
        if ($UseState -eq 'Unread') { Assert-CiUseUnread $use $Case }
        elseif ($UseState -eq 'MeasuredZero') { Assert-CiInt $use.Interactions 0 'Interactions (a measured zero is the number 0)' }
        else { Assert-CiBlank $use.Interactions 'Interactions (a blank is never turned into a zero)' }
        Assert-CiInt (Get-AuditLogCopilotHostCount -Ctx $context -Tenant $tenant -Host 'Teams') 0 'the Teams count of a seat that is not Positive'
        $veto = Test-AuditLogCopilotPromptVerified -Ctx $context -Tenant $tenant
        $veto | Should -BeOfType ([bool])
        $veto | Should -BeFalse -Because 'a quiet seat has no verified prompt'
    }

    # The two readers of ONE tenant must never disagree: Get-AuditLogCopilotSummaryState (tenant-wide) and Get-AuditLogCopilotUse on a quiet seat (the account's own state). Every shape of the copilot
    # block (Loaded x Complete x PipelineObserved) with the coverage stated or not, powerapps and flow fine. What each must say is derived from the flags alone: Unread when the block was not read
    # or returned no record, otherwise Measured / MeasuredZero when the read was complete and the coverage stated, else Observed / ObservedZero. (Built at discovery, from literals.)
    $ciAgreementRows = foreach ($blockLoaded in $true, $false) {
        foreach ($blockComplete in $true, $false) {
            foreach ($blockObserved in $true, $false) {
                foreach ($coverageStated in $true, $false) {
                    @{ Loaded = $blockLoaded; Complete = $blockComplete; Observed = $blockObserved; Stated = $coverageStated }
                }
            }
        }
    }

    It 'the two readers never disagree on one tenant: copilot block Loaded <Loaded>, Complete <Complete>, PipelineObserved <Observed>, the coverage stated <Stated>' -ForEach $ciAgreementRows {
        $tenant = New-CiMixedTenant -Copilot @{ Loaded = $Loaded; Complete = $Complete; Observed = $Observed } -Others @{} -Entry $script:ciQuietMixed -TenantArgs @{ Coverage = $Stated }
        $context = New-CiContext -Tenant $tenant
        $summary = Get-AuditLogCopilotSummaryState -Tenant $tenant
        $use = Get-AuditLogCopilotUse -Ctx $context -Tenant $tenant
        if (-not ($Loaded -and $Observed)) { $expectSummary = 'Unread'; $expectUse = 'Unread' }
        elseif ($Stated -and $Complete) { $expectSummary = 'Measured'; $expectUse = 'MeasuredZero' }
        else { $expectSummary = 'Observed'; $expectUse = 'ObservedZero' }
        $summary.State | Should -BeExactly $expectSummary -Because 'the summary state is the tenant-wide reading of the copilot block'
        $use.State | Should -BeExactly $expectUse -Because 'the quiet seat reads the same block'
        if ($expectSummary -eq 'Unread') { Assert-CiBlank $summary.Reason 'Reason'; Assert-CiBlank $summary.Window 'Window'; Assert-CiUseUnread $use 'the quiet seat of an unread block' }
    }
}

Describe 'Get-AuditLogUseItem -Families and -Metrics -- the phrase scoped AFTER the eligibility rule has run' {
    BeforeAll {
        # Every family confirmed; a launch, a flow authoring event, agent chat, an agent authoring event, Copilot interactions and first-party agent interactions. 2026-10-25, the Studio hold: the agent
        # chat count (Copilot Studio agent interactions, 4) is on the seat but HELD, so no phrase names it; the first-party agent count (6, not held) takes its place as the third eligible leg of the
        # copilot family, so a family scope still joins three legs.
        $script:ciWide = New-CiEntry -Set @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 12; MicrosoftAgentInteractions = 6 }
        $script:ciWideSeat = New-CiSeat -Entry $script:ciWide -TenantArgs @{ Confirmed = $script:ciAll }
        Assert-CiInt $script:ciWideSeat.Ctx.PpAgentInteractions 4 'non-vacuity: the held agent chat count is on the context (retention is not eligibility)'
        $script:ciFullPhrase = '3 Power Apps launches, 2 flow authoring events, 1 agent authoring event, 12 Copilot interactions and 6 interactions with Microsoft first-party agents observed in the last 90 days'
    }

    It 'with <Case> the phrase is PR 2''s phrase, byte for byte' -ForEach @(
        @{ Case = 'neither parameter'; Scope = @{} }
        @{ Case = '-Families $null'; Scope = @{ Families = $null } }
        @{ Case = '-Families an empty list'; Scope = @{ Families = @() } }
        @{ Case = '-Metrics an empty list'; Scope = @{ Metrics = @() } }
        @{ Case = 'only blank names'; Scope = @{ Families = @('', '  '); Metrics = @(' ') } }
    ) {
        $phrase = Get-AuditLogUseItem -Ctx $script:ciWideSeat.Ctx -Tenant $script:ciWideSeat.Tenant @Scope
        $phrase | Should -BeOfType ([string])
        $phrase | Should -BeExactly $script:ciFullPhrase -Because 'with no scope the phrase names every eligible count in table order; the Copilot Studio agent interactions (4) are HELD since 2026-10-25 and are not among them'
    }

    It 'the scope <Case> gives "<Expect>"' -ForEach @(
        @{ Case = '-Families copilot (the authoring event, Copilot interactions and first-party agent interactions: the family holds three eligible metrics here; the agent chat count is HELD since 2026-10-25 and is not named)'; Scope = @{ Families = @('copilot') }; Expect = '1 agent authoring event, 12 Copilot interactions and 6 interactions with Microsoft first-party agents observed in the last 90 days' }
        @{ Case = '-Families COPILOT (case does not matter)'; Scope = @{ Families = @('COPILOT') }; Expect = '1 agent authoring event, 12 Copilot interactions and 6 interactions with Microsoft first-party agents observed in the last 90 days' }
        @{ Case = '-Families powerapps, flow'; Scope = @{ Families = @('powerapps', 'flow') }; Expect = '3 Power Apps launches and 2 flow authoring events observed in the last 90 days' }
        @{ Case = '-Metrics PpAgentAuthoringEvents (the authoring event ALONE, beside a launch and Copilot interactions)'; Scope = @{ Metrics = @('PpAgentAuthoringEvents') }; Expect = '1 agent authoring event observed in the last 90 days' }
        @{ Case = '-Metrics ppagentauthoringevents (case does not matter)'; Scope = @{ Metrics = @('ppagentauthoringevents') }; Expect = '1 agent authoring event observed in the last 90 days' }
        @{ Case = '-Metrics PpAppLaunches, CopilotInteractions'; Scope = @{ Metrics = @('PpAppLaunches', 'CopilotInteractions') }; Expect = '3 Power Apps launches and 12 Copilot interactions observed in the last 90 days' }
        @{ Case = '-Metrics CopilotInteractions'; Scope = @{ Metrics = @('CopilotInteractions') }; Expect = '12 Copilot interactions observed in the last 90 days' }
        @{ Case = '-Families copilot -Metrics PpAgentInteractions, CopilotInteractions (a positive must pass both; PpAgentInteractions is HELD since 2026-10-25, so only the Copilot interactions are named)'; Scope = @{ Families = @('copilot'); Metrics = @('PpAgentInteractions', 'CopilotInteractions') }; Expect = '12 Copilot interactions observed in the last 90 days' }
        @{ Case = '-Families copilot -Metrics PpAgentAuthoringEvents, CopilotInteractions (a positive must pass both; the generic path with two non-held metrics)'; Scope = @{ Families = @('copilot'); Metrics = @('PpAgentAuthoringEvents', 'CopilotInteractions') }; Expect = '1 agent authoring event and 12 Copilot interactions observed in the last 90 days' }
        @{ Case = '-Metrics PpAgentInteractions alone (a HELD metric: the seat holds the count, 4, but its positive is never eligible, so even an explicit metric names nothing)'; Scope = @{ Metrics = @('PpAgentInteractions') }; Expect = '' }
        @{ Case = '-Families copilot -Metrics PpAppLaunches (no positive passes both)'; Scope = @{ Families = @('copilot'); Metrics = @('PpAppLaunches') }; Expect = '' }
        @{ Case = '-Metrics Bogus (a name the use table does not hold)'; Scope = @{ Metrics = @('Bogus') }; Expect = '' }
        @{ Case = '-Families bogus'; Scope = @{ Families = @('bogus') }; Expect = '' }
        @{ Case = '-Metrics a blank name beside PpFlowAuthoringEvents'; Scope = @{ Metrics = @('', 'PpFlowAuthoringEvents') }; Expect = '2 flow authoring events observed in the last 90 days' }
    ) {
        $phrase = Get-AuditLogUseItem -Ctx $script:ciWideSeat.Ctx -Tenant $script:ciWideSeat.Tenant @Scope
        if ($Expect.Length -eq 0) { Assert-CiBlank $phrase 'the phrase' } else { $phrase | Should -BeExactly $Expect }
    }

    It 'a scope cannot admit what the eligibility rule refused: with only flow confirmed, -Families copilot and -Metrics PpAgentAuthoringEvents name nothing' {
        $seat = New-CiSeat -Entry $script:ciWide -TenantArgs @{ Confirmed = @('flow') }
        Assert-CiInt $seat.Ctx.PpAgentAuthoringEvents 1 'the unconfirmed positive stays on the context (the control)'
        (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $seat.Tenant) | Should -BeExactly '2 flow authoring events observed in the last 90 days'
        (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $seat.Tenant -Families @('flow')) | Should -BeExactly '2 flow authoring events observed in the last 90 days'
        Assert-CiBlank (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $seat.Tenant -Families @('copilot')) 'the copilot family is unconfirmed'
        Assert-CiBlank (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $seat.Tenant -Metrics @('PpAgentAuthoringEvents')) 'the authoring metric belongs to the unconfirmed family'
    }

    It 'the window is worded over the families that REMAIN after the scope, not over the families that were eligible' {
        $families = @{ powerapps = (New-CiFamily); flow = (New-CiFamily); copilot = (New-CiFamily -Complete $false -DaysRead 63) }
        $seat = New-CiSeat -Entry $script:ciWide -TenantArgs @{ Confirmed = $script:ciAll; Families = $families }
        Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $seat.Tenant | Should -BeExactly '3 Power Apps launches, 2 flow authoring events, 1 agent authoring event, 12 Copilot interactions and 6 interactions with Microsoft first-party agents observed in the collected portions of the last 90 days' -Because 'the Copilot Studio agent interactions (4) are HELD since 2026-10-25 and are not named'
        Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $seat.Tenant -Families @('powerapps') | Should -BeExactly '3 Power Apps launches observed in the last 90 days'
        Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $seat.Tenant -Families @('powerapps', 'flow') | Should -BeExactly '3 Power Apps launches and 2 flow authoring events observed in the last 90 days'
        Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $seat.Tenant -Metrics @('PpAppLaunches') | Should -BeExactly '3 Power Apps launches observed in the last 90 days'
        Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $seat.Tenant -Metrics @('PpAgentAuthoringEvents') | Should -BeExactly '1 agent authoring event observed in the collected portions of the last 90 days'
        Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $seat.Tenant -Families @('copilot') | Should -BeExactly '1 agent authoring event, 12 Copilot interactions and 6 interactions with Microsoft first-party agents observed in the collected portions of the last 90 days' -Because 'the copilot family alone, cut short, with the held agent chat count left out'
    }
}

Describe 'Test-AuditLogAgentAuthoringBlocksF1 -- two decisions in order, each with its own direction of doubt (Q2): the fifteen cells' {
    BeforeAll {
        # An account whose ONLY audit-log evidence is agent authoring (no chat, no Copilot interactions), so the table isolates the one metric the reader asks for; and the same account with
        # the count at 0 (stamped blank, because the coverage switch is off).
        $script:ciAuthoringSet = @{ AgentAuthoringEvents = 1; CopilotInteractions = 0; CopilotPrompts = ''; CopilotPromptsVerified = $false; CopilotDaysActive = 0; CopilotDaysVerified = $false; CopilotHosts = ''; CopilotGroundedInteractions = 0 }
        $script:ciNoAuthoringSet = @{ AgentAuthoringEvents = 0; CopilotInteractions = 0; CopilotPrompts = ''; CopilotPromptsVerified = $false; CopilotDaysActive = 0; CopilotDaysVerified = $false; CopilotHosts = ''; CopilotGroundedInteractions = 0 }
        # The source licence is an F3 edition and its Power Virtual Agents plan is the F1 spelling.
        $script:ciF1Source = 'DESKLESSPACK'
        $script:ciF1Plan = 'POWER_VIRTUAL_AGENTS_O365_F1'
    }

    # The fifteen cells: three states of the authoring evidence x five states of the off map. Built at discovery from literals.
    $ciF1Maps = [ordered]@{
        none         = 'there is no off map at all: nothing says whether the source licence''s plan is on, and an unknown must never let the saving through'
        otherUser    = 'the map holds an entry for ANOTHER account only: nothing is known to be switched off for this one'
        blankSource  = 'no source licence is named, so no entry can be found for it: an unknown again'
        sourceOff    = 'the source licence''s own Power Virtual Agents plan is EXPLICITLY switched off for this account: the right is not provided today'
        otherLicence = 'the switched-off plan sits on ANOTHER held licence, which says nothing about the source'
    }
    $ciF1Rows = foreach ($authoring in @(
            @{ Key = 'confirmed'; Why = 'a confirmed authoring event: the evidence exists' }
            @{ Key = 'unconfirmed'; Why = 'the copilot family is UNCONFIRMED: no evidence, strict D1' }
            @{ Key = 'blank'; Why = 'no authoring event was seen: nothing to block' })) {
        foreach ($mapKey in $ciF1Maps.Keys) {
            $expectBlock = ($authoring.Key -eq 'confirmed' -and $mapKey -ne 'sourceOff')
            @{ Authoring = $authoring.Key; Map = $mapKey; Expect = $expectBlock; Why = $(if ($authoring.Key -eq 'confirmed') { $ciF1Maps[$mapKey] } else { $authoring.Why }) }
        }
    }

    It 'authoring <Authoring>, map "<Map>": the block is <Expect> -- <Why>' -ForEach $ciF1Rows {
        $tenantArgs = @{}
        $source = $script:ciF1Source
        switch ($Map) {
            'otherUser' { $tenantArgs['OffMap'] = @{ DESKLESSPACK = @($script:ciF1Plan) }; $tenantArgs['OffMapUpn'] = 'someone.else@contoso.com' }
            'blankSource' { $tenantArgs['OffMap'] = @{ DESKLESSPACK = @($script:ciF1Plan) }; $source = '' }
            'sourceOff' { $tenantArgs['OffMap'] = @{ DESKLESSPACK = @($script:ciF1Plan) } }
            'otherLicence' { $tenantArgs['OffMap'] = @{ SPE_E3 = @('POWER_VIRTUAL_AGENTS_O365_P2') } }
        }
        if ($Authoring -eq 'unconfirmed') { $tenantArgs['Confirmed'] = @() }
        $authoringSet = $script:ciAuthoringSet
        if ($Authoring -eq 'blank') { $authoringSet = $script:ciNoAuthoringSet }
        $seat = New-CiSeat -Entry (New-CiEntry -Set $authoringSet) -TenantArgs $tenantArgs
        if ($Authoring -eq 'blank') { Assert-CiBlank $seat.Ctx.PpAgentAuthoringEvents 'the authoring count (stamped blank)' } else { Assert-CiInt $seat.Ctx.PpAgentAuthoringEvents 1 'the authoring count stays on the context' }
        $answer = Test-AuditLogAgentAuthoringBlocksF1 -Ctx $seat.Ctx -Tenant $seat.Tenant -SourceSku $source
        $answer | Should -BeOfType ([bool])
        $answer | Should -Be $Expect -Because "$Authoring authoring, map '$Map': $Why"
    }

    It 'agent interactions and Copilot interactions alone never block, whatever the map says -- the metric is authoring, not the copilot family: <Case>' -ForEach @(
        @{ Case = 'agent interactions 4'; Set = @{ AgentInteractions = 4 } }
        @{ Case = 'Copilot interactions 12'; Set = @{ CopilotInteractions = 12 } }
        @{ Case = 'both'; Set = @{ AgentInteractions = 4; CopilotInteractions = 12 } }
    ) {
        $merged = @{}
        foreach ($key in $script:ciNoAuthoringSet.Keys) { $merged[$key] = $script:ciNoAuthoringSet[$key] }
        foreach ($key in $Set.Keys) { $merged[$key] = $Set[$key] }
        $seat = New-CiSeat -Entry (New-CiEntry -Set $merged) -TenantArgs @{ Confirmed = $script:ciAll }
        $answer = Test-AuditLogAgentAuthoringBlocksF1 -Ctx $seat.Ctx -Tenant $seat.Tenant -SourceSku $script:ciF1Source
        $answer | Should -BeOfType ([bool])
        $answer | Should -BeFalse -Because $Case
        # CONTROL: add one authoring event to the same seat and the block stands.
        $merged['AgentAuthoringEvents'] = 1
        $control = New-CiSeat -Entry (New-CiEntry -Set $merged) -TenantArgs @{ Confirmed = $script:ciAll }
        (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $control.Ctx -Tenant $control.Tenant -SourceSku $script:ciF1Source) | Should -BeTrue
    }

    It 'a Power Apps launch or a flow authoring event never blocks: they send the card to F3, they do not hold it on F1 (<Case>)' -ForEach @(
        @{ Case = 'a launch'; Set = @{ AppLaunches = 3; AppsDistinct = 1 } }
        @{ Case = 'a flow authoring event'; Set = @{ FlowAuthoringEvents = 2 } }
    ) {
        $merged = @{}
        foreach ($key in $script:ciNoAuthoringSet.Keys) { $merged[$key] = $script:ciNoAuthoringSet[$key] }
        foreach ($key in $Set.Keys) { $merged[$key] = $Set[$key] }
        $seat = New-CiSeat -Entry (New-CiEntry -Set $merged) -TenantArgs @{ Confirmed = $script:ciAll }
        (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $seat.Ctx -Tenant $seat.Tenant -SourceSku $script:ciF1Source) | Should -BeFalse -Because $Case
    }

    It 'an authoring event the collection cannot vouch for never blocks: <Case>' -ForEach @(
        @{ Case = 'the collection is not loaded'; Tenant = { New-CiTenant -Loaded $false } }
        @{ Case = 'the profile is text'; Tenant = { New-CiTenant -AuditProfile 'a profile' } }
        @{ Case = 'the profile is $null'; Tenant = { New-CiTenant -AuditProfile $null } }
        @{ Case = 'the confirmation list is missing'; Tenant = { New-CiTenant -Confirmed $null } }
        @{ Case = 'only powerapps and flow are confirmed'; Tenant = { New-CiTenant -Confirmed @('powerapps', 'flow') } }
        @{ Case = 'the tenant is empty'; Tenant = { @{} } }
        @{ Case = 'the tenant is $null'; Tenant = { $null } }
        @{ Case = 'the tenant is text'; Tenant = { 'a tenant' } }
        @{ Case = 'the tenant is an ordered dictionary, which is no hashtable'; Tenant = { [ordered]@{ AuditLogLoaded = $true; AuditLogProfile = @{}; AuditLogConfirmedFamilies = [string[]]@('copilot') } } }
    ) {
        $answer = Test-AuditLogAgentAuthoringBlocksF1 -Ctx (New-CiBareContext @{ PpAgentAuthoringEvents = 1 }) -Tenant (& $Tenant) -SourceSku $script:ciF1Source
        $answer | Should -BeOfType ([bool])
        $answer | Should -BeFalse -Because $Case
        # CONTROL: the same hand-set count on a loaded, confirmed collection blocks.
        (Test-AuditLogAgentAuthoringBlocksF1 -Ctx (New-CiBareContext @{ PpAgentAuthoringEvents = 1 }) -Tenant (New-CiTenant) -SourceSku $script:ciF1Source) | Should -BeTrue
    }

    It 'a context that cannot hold a count never blocks and never raises an error: <Case>' -ForEach @(
        @{ Case = '$null'; Ctx = { $null } }
        @{ Case = 'an object without the properties'; Ctx = { [pscustomobject]@{ Other = 1 } } }
        @{ Case = 'text'; Ctx = { 'a context' } }
        @{ Case = 'a table holding the key'; Ctx = { @{ PpAgentAuthoringEvents = 1 } } }
    ) {
        $answer = Test-AuditLogAgentAuthoringBlocksF1 -Ctx (& $Ctx) -Tenant (New-CiTenant) -SourceSku $script:ciF1Source
        $answer | Should -BeOfType ([bool])
        $answer | Should -BeFalse -Because $Case
    }

    It 'the source licence is matched without regard to case, spaces or zero-width characters: <Case>' -ForEach @(
        @{ Case = 'lower case'; Source = 'desklesspack' }
        @{ Case = 'surrounding spaces'; Source = '  DESKLESSPACK  ' }
        @{ Case = 'a zero-width space after the name'; Source = ('DESKLESSPACK' + [char]0x200B) }
        @{ Case = 'a byte-order mark before the name'; Source = ([string][char]0xFEFF + 'DESKLESSPACK') }
    ) {
        $seat = New-CiSeat -Entry (New-CiEntry -Set $script:ciAuthoringSet) -TenantArgs @{ OffMap = @{ DESKLESSPACK = @($script:ciF1Plan) } }
        $answer = Test-AuditLogAgentAuthoringBlocksF1 -Ctx $seat.Ctx -Tenant $seat.Tenant -SourceSku $Source
        $answer | Should -BeOfType ([bool])
        $answer | Should -BeFalse -Because "the source '$Case' is the licence whose plan is off"
    }

    It 'the map''s own licence key is read the same way: <Case>' -ForEach @(
        @{ Case = 'a zero-width space after the key'; Key = ('DESKLESSPACK' + [char]0x200B) }
        @{ Case = 'a byte-order mark before the key'; Key = ([string][char]0xFEFF + 'DESKLESSPACK') }
        @{ Case = 'lower case'; Key = 'desklesspack' }
        @{ Case = 'surrounding spaces'; Key = '  DESKLESSPACK  ' }
    ) {
        $seat = New-CiSeat -Entry (New-CiEntry -Set $script:ciAuthoringSet) -TenantArgs @{ OffMap = @{ $Key = @($script:ciF1Plan) } }
        $answer = Test-AuditLogAgentAuthoringBlocksF1 -Ctx $seat.Ctx -Tenant $seat.Tenant -SourceSku $script:ciF1Source
        $answer | Should -BeOfType ([bool])
        $answer | Should -BeFalse -Because "the key '$Case' is the source licence, whose plan is off"
    }

    It 'the plan is any Power Virtual Agents for Office 365 spelling: <Plan> switched off on the source releases the block' -ForEach @(
        @{ Plan = 'POWER_VIRTUAL_AGENTS_O365_F1' }
        @{ Plan = 'POWER_VIRTUAL_AGENTS_O365_P1' }
        @{ Plan = 'POWER_VIRTUAL_AGENTS_O365_P2' }
        @{ Plan = 'power_virtual_agents_o365_f1' }
    ) {
        $seat = New-CiSeat -Entry (New-CiEntry -Set $script:ciAuthoringSet) -TenantArgs @{ OffMap = @{ DESKLESSPACK = @('EXCHANGE_S_DESKLESS', $Plan) } }
        (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $seat.Ctx -Tenant $seat.Tenant -SourceSku $script:ciF1Source) | Should -BeFalse
    }

    It 'another plan switched off on the source does not release the block: <Plan>' -ForEach @(
        @{ Plan = 'EXCHANGE_S_DESKLESS' }
        @{ Plan = 'POWER_VIRTUAL_AGENTS_BASE' }
        @{ Plan = 'MICROSOFT_POWER_VIRTUAL_AGENTS_O365_F1' }
        @{ Plan = 'VIRTUAL_AGENT_USL' }
    ) {
        $seat = New-CiSeat -Entry (New-CiEntry -Set $script:ciAuthoringSet) -TenantArgs @{ OffMap = @{ DESKLESSPACK = @($Plan) } }
        (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $seat.Ctx -Tenant $seat.Tenant -SourceSku $script:ciF1Source) | Should -BeTrue
    }

    # The cells above reach "no entry for the account" through 'none' and 'otherUser'. These are the cells where the ACCOUNT has an entry in the map and the SOURCE licence still has none that releases.
    It 'the account HAS an off-map entry and the source licence has no switched-off plan of its own that releases: <Case> -- the block stands' -ForEach @(
        @{ Case = 'the entry holds another licence only, with the plan off there'; OffMap = @{ SPE_E3 = @('POWER_VIRTUAL_AGENTS_O365_P2') } }
        @{ Case = 'the entry holds another licence only, with an unrelated plan off there'; OffMap = @{ SPE_E3 = @('EXCHANGE_S_DESKLESS') } }
        @{ Case = 'the entry holds the source licence with NOTHING switched off on it, and the plan off on another licence'; OffMap = @{ DESKLESSPACK = @(); SPE_E3 = @('POWER_VIRTUAL_AGENTS_O365_P2') } }
        @{ Case = 'the entry holds the source licence with an unrelated plan off, and the plan off on another licence'; OffMap = @{ DESKLESSPACK = @('EXCHANGE_S_DESKLESS'); SPE_E3 = @('POWER_VIRTUAL_AGENTS_O365_P2') } }
        @{ Case = 'the entry exists and is empty (nothing is switched off on any licence of the account)'; OffMap = @{} }
    ) {
        $seat = New-CiSeat -Entry (New-CiEntry -Set $script:ciAuthoringSet) -TenantArgs @{ OffMap = $OffMap }
        $seat.Tenant.UserLicenseOffTokensMap.ContainsKey($script:ciUpn) | Should -BeTrue -Because 'non-vacuity: the account has an entry in the map'
        $answer = Test-AuditLogAgentAuthoringBlocksF1 -Ctx $seat.Ctx -Tenant $seat.Tenant -SourceSku $script:ciF1Source
        $answer | Should -BeOfType ([bool])
        $answer | Should -BeTrue -Because $Case
        # CONTROL: the same entry with the plan also switched off on the SOURCE licence releases the block.
        $withSource = @{}
        foreach ($licence in $OffMap.Keys) { $withSource[$licence] = $OffMap[$licence] }
        $withSource['DESKLESSPACK'] = @('EXCHANGE_S_DESKLESS', $script:ciF1Plan)
        $released = New-CiSeat -Entry (New-CiEntry -Set $script:ciAuthoringSet) -TenantArgs @{ OffMap = $withSource }
        $releasedAnswer = Test-AuditLogAgentAuthoringBlocksF1 -Ctx $released.Ctx -Tenant $released.Tenant -SourceSku $script:ciF1Source
        $releasedAnswer | Should -BeOfType ([bool])
        $releasedAnswer | Should -BeFalse -Because 'the source licence''s own plan is switched off'
    }

    It 'a read that was cut short still blocks: an authoring positive is kept from a partial read, the way every positive is' {
        $seat = New-CiSeat -Entry (New-CiEntry -Set $script:ciAuthoringSet) -TenantArgs @{ Complete = $false; DaysRead = 14 }
        (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $seat.Ctx -Tenant $seat.Tenant -SourceSku $script:ciF1Source) | Should -BeTrue
    }
}

Describe 'Strict D1 across the readers -- on an UNCONFIRMED family every one fails closed while the context still holds every positive, and the confirmed twin speaks' {
    BeforeAll {
        $script:ciEverything = New-CiEntry -Set @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 12 }
    }

    It 'the unconfirmed seat: no veto, Unread, no Teams count, an Unread summary, no F1 block and no evidence phrase -- the confirmed twin answers each' {
        $unconfirmed = New-CiSeat -Entry $script:ciEverything -TenantArgs @{ Confirmed = @(); Coverage = $true }
        # The control: the stamper kept every positive on the context.
        Assert-CiInt $unconfirmed.Ctx.CopilotInteractions 12 'CopilotInteractions'
        Assert-CiInt $unconfirmed.Ctx.CopilotPrompts 9 'CopilotPrompts'
        Assert-CiInt $unconfirmed.Ctx.PpAgentAuthoringEvents 1 'PpAgentAuthoringEvents'
        $unconfirmed.Ctx.CopilotHosts | Should -BeExactly 'Teams 7; Word 3; Chat 2'
        (Test-AuditLogCopilotPromptVerified -Ctx $unconfirmed.Ctx -Tenant $unconfirmed.Tenant) | Should -BeFalse
        Assert-CiUseUnread (Get-AuditLogCopilotUse -Ctx $unconfirmed.Ctx -Tenant $unconfirmed.Tenant) 'the unconfirmed seat'
        Assert-CiInt (Get-AuditLogCopilotHostCount -Ctx $unconfirmed.Ctx -Tenant $unconfirmed.Tenant -Host 'Teams') 0 'the Teams count of the unconfirmed seat'
        $summary = Get-AuditLogCopilotSummaryState -Tenant $unconfirmed.Tenant
        $summary.State | Should -BeExactly 'Unread'
        (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $unconfirmed.Ctx -Tenant $unconfirmed.Tenant -SourceSku 'DESKLESSPACK') | Should -BeFalse
        Assert-CiBlank (Get-AuditLogUseItem -Ctx $unconfirmed.Ctx -Tenant $unconfirmed.Tenant) 'the evidence phrase'
        Assert-CiBlank (Get-AuditLogUseItem -Ctx $unconfirmed.Ctx -Tenant $unconfirmed.Tenant -Families @('copilot') -Metrics @('PpAgentAuthoringEvents')) 'the scoped evidence phrase'

        $confirmed = New-CiSeat -Entry $script:ciEverything -TenantArgs @{ Confirmed = $script:ciAll; Coverage = $true }
        (Test-AuditLogCopilotPromptVerified -Ctx $confirmed.Ctx -Tenant $confirmed.Tenant) | Should -BeTrue
        (Get-AuditLogCopilotUse -Ctx $confirmed.Ctx -Tenant $confirmed.Tenant).State | Should -BeExactly 'Positive'
        Assert-CiInt (Get-AuditLogCopilotHostCount -Ctx $confirmed.Ctx -Tenant $confirmed.Tenant -Host 'Teams') 7 'the Teams count of the confirmed twin'
        (Get-AuditLogCopilotSummaryState -Tenant $confirmed.Tenant).State | Should -BeExactly 'Measured'
        (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $confirmed.Ctx -Tenant $confirmed.Tenant -SourceSku 'DESKLESSPACK') | Should -BeTrue
        Assert-CiInt $confirmed.Ctx.PpAgentInteractions 4 'PpAgentInteractions (non-vacuity: the held count is on the confirmed twin too, retention is not eligibility)'
        Get-AuditLogUseItem -Ctx $confirmed.Ctx -Tenant $confirmed.Tenant | Should -BeExactly '3 Power Apps launches, 2 flow authoring events, 1 agent authoring event and 12 Copilot interactions observed in the last 90 days' -Because 'the confirmed twin names every eligible count; the Copilot Studio agent interactions (4) are HELD since 2026-10-25 and are not among them'
    }

    It 'the unloaded seat: a collection that is not loaded speaks through no reader even when a count sits on the context' {
        $tenant = New-CiTenant -Loaded $false -Coverage $true -Confirmed $script:ciAll
        $context = New-CiBareContext @{ CopilotInteractions = 12; CopilotPrompts = 9; CopilotHosts = 'Teams 7'; PpAgentAuthoringEvents = 1 }
        (Test-AuditLogCopilotPromptVerified -Ctx $context -Tenant $tenant) | Should -BeFalse
        Assert-CiUseUnread (Get-AuditLogCopilotUse -Ctx $context -Tenant $tenant) 'the unloaded seat'
        Assert-CiInt (Get-AuditLogCopilotHostCount -Ctx $context -Tenant $tenant -Host 'Teams') 0 'the Teams count of the unloaded seat'
        (Get-AuditLogCopilotSummaryState -Tenant $tenant).State | Should -BeExactly 'Unread'
        (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $context -Tenant $tenant -SourceSku 'DESKLESSPACK') | Should -BeFalse
        Assert-CiBlank (Get-AuditLogUseItem -Ctx $context -Tenant $tenant) 'the evidence phrase'
    }
}

Describe 'The Helpers exports of PR 3 -- six readers exported (Get-AuditLogF1RightsItem is the sixth), the helpers they share private, -Host an alias, -Families and -Metrics optional string arrays' {
    It 'exports the six readers (and Get-AuditLogUseItem, which gained -Families and -Metrics) and keeps the helpers they share private' {
        $exported = (Get-Module Helpers).ExportedFunctions.Keys
        foreach ($name in 'Test-AuditLogCopilotPromptVerified', 'Get-AuditLogCopilotUse', 'Get-AuditLogCopilotHostCount', 'Get-AuditLogCopilotSummaryState', 'Test-AuditLogAgentAuthoringBlocksF1', 'Get-AuditLogF1RightsItem', 'Get-AuditLogUseItem') { $exported | Should -Contain $name }
        foreach ($name in 'Test-AuditLogCopilotEligible', 'Get-AuditLogCopilotCountMember', 'ConvertFrom-AuditLogCopilotHostList', 'Get-AuditLogCopilotHostSentence', 'Get-AuditLogCopilotStamp', 'Get-AuditLogPromptValue', 'Read-AuditLogEntryCount') {
            $exported | Should -Not -Contain $name -Because "$name is private"
            InModuleScope Helpers -Parameters @{ name = $name } { param($name) [bool](Get-Command $name -ErrorAction SilentlyContinue) } | Should -BeTrue -Because "the pin must see $name, which the module is expected to define"
        }
    }

    It 'Get-AuditLogCopilotHostCount takes -Host as an alias of -HostLabel (PowerShell''s $Host is a constant and cannot be a parameter name)' {
        $parameter = (Get-Command Get-AuditLogCopilotHostCount).Parameters['HostLabel']
        $parameter | Should -Not -BeNullOrEmpty
        $parameter.Aliases | Should -Contain 'Host'
        (Get-Command Get-AuditLogCopilotHostCount).Parameters.ContainsKey('Host') | Should -BeFalse -Because 'the alias is not a parameter of its own'
        $parameter.ParameterType | Should -Be ([string])
    }

    It 'Get-AuditLogUseItem gains -Families and -Metrics, both optional string arrays' {
        $command = Get-Command Get-AuditLogUseItem
        foreach ($name in 'Families', 'Metrics') {
            $command.Parameters.ContainsKey($name) | Should -BeTrue -Because $name
            $command.Parameters[$name].ParameterType | Should -Be ([string[]]) -Because $name
            @($command.Parameters[$name].Attributes | Where-Object { $_ -is [System.Management.Automation.ParameterAttribute] })[0].Mandatory | Should -BeFalse -Because "$name is optional"
        }
    }

    It 'the readers declare the answers they give' {
        (Get-Command Test-AuditLogCopilotPromptVerified).OutputType.Type | Should -Be ([bool])
        (Get-Command Test-AuditLogAgentAuthoringBlocksF1).OutputType.Type | Should -Be ([bool])
        (Get-Command Get-AuditLogCopilotHostCount).OutputType.Type | Should -Be ([int])
        (Get-Command Get-AuditLogCopilotUse).OutputType.Type | Should -Be ([hashtable])
        (Get-Command Get-AuditLogCopilotSummaryState).OutputType.Type | Should -Be ([hashtable])
    }
}

Describe 'The two sentences through the dashboard''s renderer (plan evidence E2c) -- the intensity sentence at its longest 26 words, the host sentence with the three longest labels 20, every bullet whole and at most 40 words' {
    BeforeAll {
        $script:ciCards = @{}
        $script:ciUses = @{}
        if ($script:ciHasNode) {
            # The 36 labels the collector can write, the three longest first at three-digit counts and the other 33 once each: the longest host sentence there is.
            $labels = @(@(InModuleScope AuditLogCollection { $script:AuditLogCopilotHostLabels.Values }) | Sort-Object -Unique) + @('Other')
            $labels.Count | Should -Be 36 -Because 'non-vacuity: the collector writes at most 36 host labels'
            $longestThree = @('Security Copilot Standalone', 'Copilot in Azure', 'Copilot in Defender')
            foreach ($label in $longestThree) { $labels | Should -Contain $label -Because 'non-vacuity: the three longest labels are labels the collector can write' }
            $others = @($labels | Where-Object { $_ -notin $longestThree })
            $others.Count | Should -Be 33
            $longestHosts = 'Security Copilot Standalone 400; Copilot in Azure 300; Copilot in Defender 200; ' + (@($others | ForEach-Object { "$_ 1" }) -join '; ')
            $forms = [ordered]@{
                'longest'     = @{ Set = @{ CopilotInteractions = 1234; CopilotDaysActive = 90; CopilotGroundedInteractions = 1000; CopilotPrompts = 2000; CopilotHosts = $longestHosts }; TenantArgs = @{ WindowDays = 180; Complete = $false; DaysRead = 120 } }
                'four-hosts'  = @{ Set = @{ CopilotHosts = 'Teams 7; Word 3; Chat 1; Loop 1' }; TenantArgs = @{} }
                'three-hosts' = @{ Set = @{ CopilotHosts = 'Teams 7; Word 3; Chat 2' }; TenantArgs = @{} }
                'two-hosts'   = @{ Set = @{ CopilotHosts = 'Teams 7; Word 3' }; TenantArgs = @{} }
                'one-host'    = @{ Set = @{ CopilotHosts = 'Word 12' }; TenantArgs = @{} }
            }
            foreach ($form in $forms.Keys) {
                $seat = New-CiSeat -Entry (New-CiEntry -Set $forms[$form].Set) -TenantArgs $forms[$form].TenantArgs
                $script:ciUses[$form] = Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $seat.Tenant
            }
            $unavailable = 'Microsoft 365 Copilot license assigned. The Copilot usage report was unavailable this run.'
            $silent = 'Microsoft 365 Copilot license assigned. The usage report showed no Copilot activity.'
            $reportActive = 'Microsoft 365 Copilot license assigned, active in: Teams (3d ago), Word (12d ago). Monitor adoption depth for ROI.'
            $closing = 'Monitor adoption depth for ROI.'
            $text = [ordered]@{
                'longest-unavailable' = "$unavailable $($script:ciUses['longest'].Sentence) $($script:ciUses['longest'].HostSentence) $closing"
                'longest-both'        = "$reportActive $($script:ciUses['longest'].Sentence) $($script:ciUses['longest'].HostSentence)"
                'four-hosts'          = "$silent $($script:ciUses['four-hosts'].Sentence) $($script:ciUses['four-hosts'].HostSentence) $closing"
                'three-hosts'         = "$silent $($script:ciUses['three-hosts'].Sentence) $($script:ciUses['three-hosts'].HostSentence) $closing"
                'two-hosts'           = "$silent $($script:ciUses['two-hosts'].Sentence) $($script:ciUses['two-hosts'].HostSentence) $closing"
                'one-host'            = "$silent $($script:ciUses['one-host'].Sentence) $($script:ciUses['one-host'].HostSentence) $closing"
                # The REJECTED one-sentence form (plan revision 2): the host list inside the intensity sentence. It proves the 40-word check can fail.
                'rejected-one-sentence' = "$unavailable The audit log shows 1,234 Copilot interactions on 90 days observed in the collected portions of the last 180 days (Security Copilot Standalone 400, Copilot in Azure 300, Copilot in Defender 200 and 33 others), 1,000 with accessed resources, 2,000 prompts. $closing"
            }
            $script:ciUses['longest-unavailable'] = $script:ciUses['longest']; $script:ciUses['longest-both'] = $script:ciUses['longest']
            $cases = [ordered]@{}
            foreach ($name in $text.Keys) { $cases[$name] = @{ Text = $text[$name]; Tags = @('COPILOT_ACTIVE'); Category = 'Copilot Active' } }
            $folder = Join-Path $TestDrive 'ci-render'
            New-Item -ItemType Directory -Force -Path $folder | Out-Null
            $script:ciCards = Invoke-CiRender -Cases $cases -Folder $folder
        }
    }

    It 'the harness runs: every case rendered a card, and the 40-word check can FAIL (the rejected one-sentence form renders a 41-word bullet and is caught; the split form is not)' -Skip:(-not $script:ciHasNode) {
        foreach ($name in 'longest-unavailable', 'longest-both', 'four-hosts', 'three-hosts', 'two-hosts', 'one-host', 'rejected-one-sentence') { $script:ciCards[$name] | Should -Not -BeNullOrEmpty -Because "$name rendered" }
        $tooLong = @(Get-CiBullets $script:ciCards['rejected-one-sentence'] | Where-Object { (Measure-CiWords $_) -gt 40 })
        $tooLong.Count | Should -Be 1
        (Measure-CiWords $tooLong[0]) | Should -Be 41 -Because 'plan evidence E2c measured the rejected form at 41 words'
        { Assert-CiWholeBullets $script:ciCards['rejected-one-sentence'] } | Should -Throw
        { Assert-CiWholeBullets $script:ciCards['longest-unavailable'] } | Should -Not -Throw
    }

    It '<Case>: the intensity sentence is ONE whole bullet of <SentenceWords> words, the host sentence ONE whole bullet of <HostWords>, the card has <BulletCount> bullets, every bullet is whole and at most 40 words, and no chip is lifted' -Skip:(-not $script:ciHasNode) -ForEach @(
        @{ Case = 'longest-unavailable'; BulletCount = 5; SentenceWords = 26; HostWords = 20 }
        @{ Case = 'longest-both'; BulletCount = 4; SentenceWords = 26; HostWords = 20 }
        @{ Case = 'four-hosts'; BulletCount = 5; SentenceWords = 22; HostWords = 14 }
        @{ Case = 'three-hosts'; BulletCount = 5; SentenceWords = 22; HostWords = 10 }
        @{ Case = 'two-hosts'; BulletCount = 5; SentenceWords = 22; HostWords = 8 }
        @{ Case = 'one-host'; BulletCount = 5; SentenceWords = 22; HostWords = 5 }
    ) {
        $card = $script:ciCards[$Case]
        $use = $script:ciUses[$Case]
        $cardBullets = Get-CiBullets $card
        $cardBullets.Count | Should -Be $BulletCount
        @($cardBullets | Where-Object { $_ -ceq $use.Sentence }).Count | Should -Be 1 -Because 'the intensity sentence is a bullet of its own, exactly as the reader wrote it'
        @($cardBullets | Where-Object { $_ -ceq $use.HostSentence }).Count | Should -Be 1 -Because 'the host sentence is a bullet of its own, exactly as the reader wrote it'
        (Measure-CiWords $use.Sentence) | Should -Be $SentenceWords
        (Measure-CiWords $use.HostSentence) | Should -Be $HostWords
        Assert-CiWholeBullets $card
        @(Get-CiChips $card).Count | Should -Be 0 -Because 'no euro chip is lifted out of either sentence'
    }
}

# ---- Task 3 (scenario 100) Describes go below this line ----

# Scenario 100 (Task 3). ONE Describe with Contexts, because the helpers live in its BeforeAll (Pester keeps one BeforeAll per block, and a helper parked in another Describe is invisible when a
# Describe filter runs one Describe alone, which is how the mutation runner calls it). Every card is the REAL Evaluate of scenarios\100-CopilotAdoption.ps1 on a seat the REAL stamper
# (Set-AuditLogContextFields) stamped from a profile entry; the master twin is the SAME scenario as it stood at the immutable base commit of PR 3 (origin/master after PR #366), read with
# `git show` and run on the same seat, so "byte for byte master" is a comparison with master's own code and not with a copy typed here. The prices in the expected texts are computed from the
# catalogue and formatted the way the scenario formats them (invariant culture), never typed.
Describe 'Scenario 100 (PR 3, Task 3) -- the veto, the intensity sentences and the watchlist routing, through the real Evaluate on stamped seats, against master''s own code' {
    BeforeAll {
        $script:ci100Sku = Initialize-SkuData -ScriptRoot $script:ciRoot -WarningAction SilentlyContinue
        $script:ci100Eur = [string][char]0x20AC
        # The two Copilot stacks: Copilot Business on Business Premium (the stack the seat sweep's grid holds) and the Enterprise add-on on Microsoft 365 E3.
        $script:ci100Business = @('SPB', 'MICROSOFT_365_COPILOT_FOR_BUSINESS')
        $script:ci100Enterprise = @('SPE_E3', 'Microsoft_365_Copilot')
        # The account around the holder: one that works in its mailbox, one with no Exchange Online mailbox (the NOTE: sentence of the card), a guest, and a usage-report row with two apps.
        $script:ci100Active = @{ HasAnyActivity = $true; EmailSend = 60; EmailReceive = 40; EmailTotal = 100; TeamsChatMsg = 12 }
        $script:ci100NoMailbox = @{ MailboxType = ''; MailboxLocation = 'None'; HasExchangeEntitlement = $false; MailboxSizeMB = $null }
        $script:ci100Guest = @{ IsGuest = $true; UserType = 'Guest'; IsGuestWithLicense = $true }
        $script:ci100UsageApps = [pscustomobject]@{ 'Report Refresh Date' = '2026-10-15'; 'Report Period' = '90'; 'Microsoft Teams Copilot Last Activity Date' = '2026-10-15'; 'Word Copilot Last Activity Date' = '2026-10-10' }

        # Master's scenario 100: the immutable base commit of PR 3, written to a scratch file the fixtures can load.
        $script:ci100BaseCommit = '4254313'
        $masterLines = @(& git -C $script:ciRoot show "$($script:ci100BaseCommit):scenarios/100-CopilotAdoption.ps1" 2>$null)
        $script:ci100GitExit = $LASTEXITCODE
        $script:ci100MasterText = $masterLines -join "`n"
        $script:ci100MasterPath = Join-Path $TestDrive 'master-100-CopilotAdoption.ps1'
        [System.IO.File]::WriteAllText($script:ci100MasterPath, $script:ci100MasterText, [System.Text.UTF8Encoding]::new($false))

        # The money parts of a Copilot card, formatted the way the scenario formats them.
        function script:Get-Ci100Money {
            param([string]$Sku)
            $monthly = [decimal](Get-SkuMonthlyPrice $Sku)
            $annual = [math]::Round($monthly * 12, 2)
            return @{
                Monthly = $monthly
                Annual  = $annual
                Tag     = "($($script:ci100Eur)$($monthly.ToString('N2', [cultureinfo]::InvariantCulture))/mo)"
                AtRisk  = " At-risk spend: $($script:ci100Eur)$($monthly.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($($script:ci100Eur)$($annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
            }
        }

        # A seat: a licensed, enabled member holding the Copilot stack, with no activity at all, whose audit fields the REAL stamper wrote from -Entry (the profile entry under the CI user) on a
        # tenant built by New-CiTenant (-TenantArgs are its parameters: Confirmed, Coverage, Complete, DaysRead, WindowDays ...). -NoAudit gives a tenant as it was before the collector (no audit
        # key at all, every Copilot field blank). -Set puts values on the context AFTER the stamping (activity, mailbox, guest, a hand-set count). -Unmeasured withholds the CopilotData token (the
        # Copilot usage report never downloaded).
        function script:New-Ci100Seat {
            param(
                $Entry = $null,
                [hashtable]$TenantArgs = @{},
                [switch]$NoAudit,
                [string[]]$Skus = $script:ci100Business,
                [hashtable]$Set = @{},
                [switch]$Unmeasured
            )
            $available = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            if ($Unmeasured) { $available = @($available | Where-Object { $_ -ne 'CopilotData' }) }
            $tenant = @{}
            if (-not $NoAudit) {
                $tenantParameters = @{}
                foreach ($key in $TenantArgs.Keys) { $tenantParameters[$key] = $TenantArgs[$key] }
                if ($null -ne $Entry) { $tenantParameters['Entry'] = $Entry }
                $tenant = New-CiTenant @tenantParameters
            }
            $tenant['SkuData'] = $script:ci100Sku
            $tenant['AvailableData'] = $available
            $tenant['ReportPeriod'] = 'D90'
            $tenant['InactiveSignInDays'] = 30
            $tenant['MdoCoverageChecked'] = $true
            $tenant['BusinessFamilyProvisioned'] = 0
            $tenant['UserDisabledPlansMap'] = @{ $script:ciUpn = @() }
            $tenant['Lookups'] = @{ Activations = @{} }
            $tenant['ExoConnected'] = $true
            $tenant['ExoDataPopulated'] = $true
            $ctx = [UserContext]::new()
            $ctx.HoldEvidenceState = 'Affirmative'; $ctx.HoldEvidenceKinds = [string[]]@('LitigationHold')   # a set hold flag means a measured litigation hold
            $ctx.UPN = $script:ciUpn
            Set-AuditLogContextFields -Ctx $ctx -Upn $script:ciUpn -Tenant $tenant
            $ctx.IsLicensed = $true
            $ctx.IsAccountEnabled = $true
            [decimal]$monthly = 0
            $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($held in $Skus) {
                foreach ($token in (@($held) + @(@($script:ci100Sku.SuiteIncludes[$held]) | Where-Object { $_ }))) { [void]$ctx.EffectiveSkuSet.Add($token) }
                $monthly += [decimal](Get-SkuMonthlyPrice $held)
            }
            $ctx.SkuList = [string[]]$Skus
            $ctx.MonthlyCost = [math]::Round($monthly, 2)
            $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
            $ctx.LicenseFriendly = ($Skus -join '+')
            $ctx.SignInDataLoaded = $true
            $ctx.LastSignIn = '2025-03-01'
            $ctx.DaysSinceSignIn = 15
            $ctx.CaPolicies = ''
            $ctx.RiskPolicies = ''
            $ctx.MdoPolicyCoverage = ''
            $ctx.ForwardingTarget = ''
            $ctx.MailboxType = 'UserMailbox'
            $ctx.MailboxLocation = 'Cloud'
            $ctx.MailboxSizeMB = 1500
            $ctx.HasExchangeEntitlement = $true
            $ctx.ActiveUser = [pscustomobject]@{ 'User Principal Name' = $script:ciUpn }
            $ctx.MissingDataSources = [string[]]@()
            # The holder's own row in a loaded usage report, with no activity on it (audit finding 31: a missing row is said on the card).
            if (-not $Unmeasured) { $ctx.CopilotUsage = [pscustomobject]@{ 'Report Refresh Date' = '2026-10-16'; 'Report Period' = '90'; 'Last Activity Date' = '' } }
            foreach ($name in $Set.Keys) { $ctx.$name = $Set[$name] }
            return [pscustomobject]@{ Ctx = $ctx; Tenant = $tenant }
        }

        # The cards scenario 100 writes for a seat: this tree's, or master's (-Master). The scenario returns $null for nothing and the engine drops it, so a $null is never a card.
        function script:Invoke-Ci100 {
            param([Parameter(Mandatory)] $Seat, [switch]$Master, [hashtable]$Prior = @{})
            $file = $(if ($Master) { $script:ci100MasterPath } else { '100-CopilotAdoption.ps1' })
            # Master's scenario writes amounts in the host culture and this tree's writes them invariant (finding 05b), so the twin runs under the invariant culture.
            $thread = [System.Threading.Thread]::CurrentThread; $saved = $thread.CurrentCulture
            try {
                if ($Master) { $thread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture }
                return @(Invoke-CiScenario -ScenarioFile $file -Ctx $Seat.Ctx -Tenant $Seat.Tenant -PriorResults $Prior | Where-Object { $null -ne $_ })
            } finally { $thread.CurrentCulture = $saved }
        }
        function script:Get-Ci100Card {
            param($Cards, [string]$Tag)
            $matched = @($Cards | Where-Object { $_.Tag -eq $Tag })
            if ($matched.Count -eq 0) { return $null }
            return $matched[0]
        }
        # What a card says and books, as one text: every field a reader of the report could see change.
        function script:Get-Ci100CardKey {
            param($Card)
            $stamp = ''
            if ($Card.Metadata.ContainsKey('FlaggedSkus')) { $stamp = @($Card.Metadata['FlaggedSkus']) -join ',' }
            return "$($Card.Tag)|$($Card.Category)|$($Card.Tier)|$($Card.Confidence)|$($Card.Savings)|$stamp|$($Card.Text)"
        }
        # The cards of two runs are the same cards: the same tags and, on each, the same category, tier, confidence, figure, stamp and text, byte for byte.
        function script:Assert-Ci100SameCards {
            param($Actual, $Expected, [string]$What)
            $actualTags = @($Actual | ForEach-Object { $_.Tag } | Sort-Object)
            $expectedTags = @($Expected | ForEach-Object { $_.Tag } | Sort-Object)
            ($actualTags -join ',') | Should -BeExactly ($expectedTags -join ',') -Because "$What : the same cards fire"
            foreach ($tag in $expectedTags) {
                $actualCard = Get-Ci100Card -Cards $Actual -Tag $tag
                $expectedCard = Get-Ci100Card -Cards $Expected -Tag $tag
                $actualCard.Text | Should -BeExactly $expectedCard.Text -Because "$What : $tag text"
                (Get-Ci100CardKey -Card $actualCard) | Should -BeExactly (Get-Ci100CardKey -Card $expectedCard) -Because "$What : $tag category, tier, confidence, figure and stamp"
            }
        }
        # THE named differences between master's WATCHLIST card and this tree's on a seat the log adds nothing to (owner decision 2026-10-24, ledger I3-5 -- the only wording that changed on a card
        # nothing audit-driven touches): (1) the measured lead "assigned with zero Copilot activity, but user is active in M365 workloads<detail>." reads "assigned, and the user is active in M365
        # workloads<detail>. No Copilot activity recorded in the usage report." and (2) the unmeasured notice "Copilot usage could not be measured this run (the Copilot usage report was
        # unavailable)" reads "Copilot usage could not be measured from the usage report (the Copilot usage report was unavailable)". Applied to MASTER's cards (fresh objects of one run), so a
        # comparison with the result pins every other character, field and card to master's. Cards of any other tag pass through untouched. The caller wraps the call in @().
        function script:ConvertTo-Ci100OwnerWording {
            param($Cards)
            foreach ($card in @($Cards)) {
                if ($card.Tag -ceq 'COPILOT_WATCHLIST') {
                    $card.Text = $card.Text.Replace('assigned with zero Copilot activity, but user is active', 'assigned, and the user is active').Replace(' Candidate for enablement/training', ' No Copilot activity recorded in the usage report. Candidate for enablement/training').Replace('could not be measured this run (the Copilot usage report was unavailable)', 'could not be measured from the usage report (the Copilot usage report was unavailable)')
                }
                $card
            }
        }
        # The profile entry the REAL store writes for some records (the first user's), for the shapes a hand-written entry could get wrong.
        function script:Get-Ci100StoreEntry {
            param([Parameter(Mandatory)] [object[]]$Records)
            $built = New-CiProfile -Records $Records
            return $built[$script:ciUpn]
        }
    }

    Context 'the master twin is master: the base commit was fetched and holds PR 2''s code' {
        It 'git show of the base commit returned scenario 100 as PR 2 left it (the separate guard term, no veto, no Copilot reader), and this tree''s scenario is the PR 3 code' {
            $script:ci100GitExit | Should -Be 0 -Because "git show $($script:ci100BaseCommit):scenarios/100-CopilotAdoption.ps1 failed: every master twin below would compare a tree with nothing"
            $script:ci100MasterText.Length | Should -BeGreaterThan 20000 -Because 'non-vacuity: the snapshot holds the whole scenario'
            $script:ci100MasterText | Should -BeLike '*if (-not $deferMoneyToRemoval -and -not $auditHumanUse100) {*'
            $script:ci100MasterText | Should -Not -BeLike '*Test-AuditLogCopilotPromptVerified*'
            $script:ci100MasterText | Should -Not -BeLike '*Get-AuditLogCopilotUse*'
            $candidate = Get-Content -Raw -LiteralPath (Join-Path (Join-Path $script:ciRoot 'scenarios') '100-CopilotAdoption.ps1')
            $candidate | Should -BeLike '*Test-AuditLogCopilotPromptVerified*'
            $candidate | Should -BeLike '*Get-AuditLogCopilotUse*'
            $candidate | Should -Not -BeLike '*if (-not $deferMoneyToRemoval -and -not $auditHumanUse100) {*' -Because 'the separate guard term is gone: the stand-down lives in the workload gate'
            (Get-CiScenarioDefinition -ScenarioFile $script:ci100MasterPath).Tag | Should -BeExactly 'COPILOT'
        }
    }

    Context 'THE veto: a verified prompt makes the holder COPILOT_ACTIVE whatever the usage report shows (Review Focus 1)' {
        It 'Review Focus 1: an idle <Variant> holder whose log shows a verified prompt (the copilot family confirmed) is COPILOT_ACTIVE at Savings 0: the lead says the usage report showed no Copilot activity, then the intensity sentence and the host sentence, and no reclaim is written' -ForEach @(
            @{ Variant = 'M365 Copilot (Business)'; Enterprise = $false }
            @{ Variant = 'M365 Copilot'; Enterprise = $true }
        ) {
            $seat = New-Ci100Seat -Entry (New-CiEntry) -Skus $(if ($Enterprise) { $script:ci100Enterprise } else { $script:ci100Business })
            Assert-CiInt $seat.Ctx.CopilotPrompts 9 'the stamped prompt count (the control: the veto reads it)'
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1 -Because 'the one card 100 writes for this holder: no reclaim, no watchlist card'
            $card = $cards[0]
            $card.Tag | Should -BeExactly 'COPILOT_ACTIVE'
            $card.Category | Should -BeExactly 'Copilot Active'
            $card.Savings | Should -Be 0 -Because 'a holder the log shows prompting books nothing'
            $card.Confidence | Should -BeExactly 'High'
            $card.Tier | Should -Be 2
            $card.Text | Should -BeExactly "$Variant license assigned. The usage report showed no Copilot activity. The audit log shows 12 Copilot interactions on 5 days observed in the last 90 days, 4 with accessed resources, 9 prompts. Most used in Teams (7), Word (3) and Chat (2). Monitor adoption depth for ROI."
            $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'the card claims no licence'
            Assert-CiBlank $seat.Ctx.CopilotActiveApps 'CopilotActiveApps (the CSV column reports the usage report, not the log)'
        }

        It 'Review Focus 1, the same seat on a run whose Copilot usage report never downloaded: COPILOT_ACTIVE, the lead says the report was unavailable and never that it showed no activity' -ForEach @(
            @{ Variant = 'M365 Copilot (Business)'; Enterprise = $false }
            @{ Variant = 'M365 Copilot'; Enterprise = $true }
        ) {
            $seat = New-Ci100Seat -Entry (New-CiEntry) -Unmeasured -Skus $(if ($Enterprise) { $script:ci100Enterprise } else { $script:ci100Business })
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_ACTIVE'
            $cards[0].Savings | Should -Be 0
            $cards[0].Text | Should -BeExactly "$Variant license assigned. The Copilot usage report was unavailable this run. The audit log shows 12 Copilot interactions on 5 days observed in the last 90 days, 4 with accessed resources, 9 prompts. Most used in Teams (7), Word (3) and Chat (2). Monitor adoption depth for ROI."
            $cards[0].Text | Should -Not -BeLike '*showed no Copilot activity*'
            Assert-CiBlank $seat.Ctx.CopilotActiveApps 'CopilotActiveApps'
        }

        It 'the unavailable-report lead is the phrase the dashboard''s availability flag reads (M365-Heatmap.ps1), and the measured lead is not: the two leads are told apart by that very pattern' {
            $heatmap = Get-Content -Raw -LiteralPath (Join-Path $script:ciRoot 'postprocess\M365-Heatmap.ps1')
            $match = [regex]::Match($heatmap, '\$copilotUsageMeasured = -not \(.*?-match ''(?<phrase>[^'']+)''')
            $match.Success | Should -BeTrue -Because 'the page''s flag must be found in the heatmap source for this pin to mean anything'
            $pattern = $match.Groups['phrase'].Value
            $unavailable = (Invoke-Ci100 -Seat (New-Ci100Seat -Entry (New-CiEntry) -Unmeasured))[0].Text
            $measured = (Invoke-Ci100 -Seat (New-Ci100Seat -Entry (New-CiEntry)))[0].Text
            $unavailable | Should -Match $pattern -Because 'the dashboard must read a run whose usage report never downloaded as unmeasured'
            $measured | Should -Not -Match $pattern -Because 'and a run whose report was read and silent as measured'
        }

        It 'the unconfirmed twin is master''s card byte for byte (the reclaim of an idle holder), the figure and the stamp included' {
            $money = Get-Ci100Money -Sku 'MICROSOFT_365_COPILOT_FOR_BUSINESS'
            $twin = New-Ci100Seat -Entry (New-CiEntry) -TenantArgs @{ Confirmed = @() }
            Assert-CiInt $twin.Ctx.CopilotPrompts 9 'the prompt count stays on the context of the unconfirmed twin (the control)'
            $masterCards = @(Invoke-Ci100 -Seat (New-Ci100Seat -Entry (New-CiEntry) -TenantArgs @{ Confirmed = @() }) -Master)
            $masterCards.Count | Should -Be 1
            $masterCards[0].Tag | Should -BeExactly 'COPILOT_RECLAIM' -Because 'non-vacuity: master books the reclaim on this idle holder'
            $masterCards[0].Savings | Should -Be $money.Annual
            Assert-Ci100SameCards -Actual @(Invoke-Ci100 -Seat $twin) -Expected $masterCards -What 'the unconfirmed twin'
        }

        It 'a family other than copilot confirmed does not make the holder active: <Case> -- master''s card' -ForEach @(
            @{ Case = 'only powerapps and flow confirmed'; Confirmed = @('powerapps', 'flow') }
            @{ Case = 'no family confirmed'; Confirmed = @() }
            @{ Case = 'the confirmation list missing from the tenant'; Confirmed = $null }
        ) {
            $masterCards = @(Invoke-Ci100 -Seat (New-Ci100Seat -Entry (New-CiEntry) -TenantArgs @{ Confirmed = $Confirmed }) -Master)
            $masterCards[0].Tag | Should -BeExactly 'COPILOT_RECLAIM' -Because 'non-vacuity'
            Assert-Ci100SameCards -Actual @(Invoke-Ci100 -Seat (New-Ci100Seat -Entry (New-CiEntry) -TenantArgs @{ Confirmed = $Confirmed })) -Expected $masterCards -What $Case
        }

        It 'a count put on the context by hand while the collection is not loaded is no veto: master''s card' {
            $byHand = @{ CopilotInteractions = 12; CopilotPrompts = 9 }
            $seatOf = { New-Ci100Seat -Entry (New-CiEntry) -TenantArgs @{ Loaded = $false } -Set $byHand }
            $probe = & $seatOf
            Assert-CiInt $probe.Ctx.CopilotPrompts 9 'the hand-set prompt count (the control)'
            $masterCards = @(Invoke-Ci100 -Seat (& $seatOf) -Master)
            $masterCards[0].Tag | Should -BeExactly 'COPILOT_RECLAIM' -Because 'non-vacuity'
            Assert-Ci100SameCards -Actual @(Invoke-Ci100 -Seat (& $seatOf)) -Expected $masterCards -What 'an unloaded collection'
        }

        It 'a partial read still vetoes (a positive is evidence whatever else was read), and its sentence says so: "observed in the collected portions of the last 90 days"' {
            $seat = New-Ci100Seat -Entry (New-CiEntry) -TenantArgs @{ Complete = $false; DaysRead = 63 }
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_ACTIVE'
            $cards[0].Text | Should -BeLike '*The audit log shows 12 Copilot interactions on 5 days observed in the collected portions of the last 90 days, 4 with accessed resources, 9 prompts. Most used in*'
        }

        It 'the usage report''s apps and the veto together: today''s text, then the audit sentences BEFORE the mailbox note (<Case>)' -ForEach @(
            @{ Case = 'a cloud mailbox: the card ends on the closing sentence'; Mailbox = $true }
            @{ Case = 'no Exchange Online mailbox: the NOTE: sentence stays the last of the card'; Mailbox = $false }
        ) {
            $set = @{ CopilotUsage = $script:ci100UsageApps }
            if (-not $Mailbox) { foreach ($name in $script:ci100NoMailbox.Keys) { $set[$name] = $script:ci100NoMailbox[$name] } }
            $masterCard = (Invoke-Ci100 -Seat (New-Ci100Seat -NoAudit -Set $set) -Master)[0]
            $masterCard.Tag | Should -BeExactly 'COPILOT_ACTIVE' -Because 'non-vacuity: the usage report already makes this holder active on master'
            $masterCard.Text | Should -BeLike '*active in: Teams (*d ago), Word (*d ago). Monitor adoption depth for ROI.*'
            $audit = 'The audit log shows 12 Copilot interactions on 5 days observed in the last 90 days, 4 with accessed resources, 9 prompts. Most used in Teams (7), Word (3) and Chat (2).'
            $expected = $masterCard.Text.Replace(' Monitor adoption depth for ROI.', " Monitor adoption depth for ROI. $audit")
            $expected | Should -Not -BeExactly $masterCard.Text -Because 'non-vacuity: the expected text differs from master''s'
            $seat = New-Ci100Seat -Entry (New-CiEntry) -Set $set
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_ACTIVE'
            $cards[0].Text | Should -BeExactly $expected -Because 'the sentences sit after the closing sentence and before the NOTE: sentence'
            if (-not $Mailbox) {
                $cards[0].Text | Should -BeLike '*Monitor adoption depth for ROI. The audit log shows 12 Copilot interactions*Chat (2). NOTE: this account has no Exchange Online mailbox*'
                $cards[0].Text | Should -Not -BeLike '*Exchange Online. The audit log*' -Because 'nothing follows the NOTE: sentence'
            }
            $cards[0].Savings | Should -Be 0
            $cards[0].Confidence | Should -BeExactly 'High'
            $seat.Ctx.CopilotActiveApps | Should -BeExactly 'Teams, Word' -Because 'the CSV column keeps the usage report''s apps'
        }

        It 'the veto alone beside a mailbox note: the audit sentences come BEFORE the NOTE: sentence, which stays the card''s last' {
            $seat = New-Ci100Seat -Entry (New-CiEntry) -Set $script:ci100NoMailbox
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_ACTIVE'
            $cards[0].Text | Should -BeLike '*license assigned. The usage report showed no Copilot activity. The audit log shows 12 Copilot interactions*Chat (2). Monitor adoption depth for ROI. NOTE: this account has no Exchange Online mailbox*'
            $cards[0].Text | Should -Match 'Exchange Online\.$' -Because 'the NOTE: sentence is the last sentence of the card'
        }

        It 'R4: interactions the collector could not fully date leave the day count unread, and the sentence has no " on M days" (the real store: one dated interaction and two whose timestamp cannot be read)' {
            $prompt = @(@{ Id = 'p'; isPrompt = $true })
            $entry = Get-Ci100StoreEntry -Records @(
                (New-CiRecord -Id 'r4-1' -At $script:ciNow -Messages $prompt)
                (New-CiRecord -Id 'r4-2' -At 'not a date' -Messages $prompt)
                (New-CiRecord -Id 'r4-3' -At $null -Messages $prompt))
            Assert-CiInt $entry.CopilotInteractions 3 'the store counted three interactions'
            Assert-CiInt $entry.CopilotDaysActive 1 'one of them could be dated'
            $entry.CopilotDaysVerified | Should -BeFalse -Because 'non-vacuity: the collector says the day count is a lower bound'
            $seat = New-Ci100Seat -Entry $entry
            Assert-CiBlank $seat.Ctx.CopilotDaysActive 'CopilotDaysActive (the stamper leaves the unverified day count unread)'
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards[0].Tag | Should -BeExactly 'COPILOT_ACTIVE'
            $cards[0].Text | Should -BeLike '*The audit log shows 3 Copilot interactions observed in the last 90 days, 3 prompts.*'
            $cards[0].Text | Should -Not -Match ' on \d+ days?\b' -Because 'a day count the records could not fully date is never quoted'
            # CONTROL: the same three interactions, all dated, name the days.
            $verified = Get-Ci100StoreEntry -Records @(
                (New-CiRecord -Id 'r4-1' -At $script:ciNow -Messages $prompt)
                (New-CiRecord -Id 'r4-2' -At $script:ciNow.AddDays(-1) -Messages $prompt)
                (New-CiRecord -Id 'r4-3' -At $script:ciNow.AddDays(-2) -Messages $prompt))
            $verified.CopilotDaysVerified | Should -BeTrue
            $controlCards = @(Invoke-Ci100 -Seat (New-Ci100Seat -Entry $verified))
            $controlCards[0].Text | Should -BeLike '*The audit log shows 3 Copilot interactions on 3 days observed in the last 90 days, 3 prompts.*'
        }

        It 'Review Focus 8: a holder with 36 hosts in the log -- the host sentence names the three busiest and counts the rest ("with 33 other hosts"), and the card never prints the other 33' {
            $hosts = 'Security Copilot Standalone 400; Copilot in Azure 300; Copilot in Defender 200; ' + ((1..33 | ForEach-Object { 'Host{0:D2} 1' -f $_ }) -join '; ')
            $seat = New-Ci100Seat -Entry (New-CiEntry -Set @{ CopilotHosts = $hosts })
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_ACTIVE'
            $cards[0].Text | Should -BeLike '* Most used in Security Copilot Standalone (400), Copilot in Azure (300) and Copilot in Defender (200), with 33 other hosts. Monitor adoption depth for ROI.'
            $cards[0].Text | Should -Not -BeLike '*Host01*'
        }

        It 'a guest is a holder like any other: the confirmed prompt makes an idle Copilot guest COPILOT_ACTIVE (with the mailbox note on a guest with no mailbox), and the unconfirmed twin is master''s reclaim' -ForEach @(
            @{ Kind = 'with a mailbox'; NoMailbox = $false }
            @{ Kind = 'with no mailbox'; NoMailbox = $true }
        ) {
            $set = @{}
            foreach ($name in $script:ci100Guest.Keys) { $set[$name] = $script:ci100Guest[$name] }
            if ($NoMailbox) { foreach ($name in $script:ci100NoMailbox.Keys) { $set[$name] = $script:ci100NoMailbox[$name] } }
            $seat = New-Ci100Seat -Entry (New-CiEntry) -Set $set
            $seat.Ctx.IsGuest | Should -BeTrue -Because 'non-vacuity: the seat is a guest'
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_ACTIVE'
            $cards[0].Savings | Should -Be 0
            ($cards[0].Text -like '*NOTE: this account has no Exchange Online mailbox*') | Should -Be $NoMailbox
            $masterCards = @(Invoke-Ci100 -Seat (New-Ci100Seat -Entry (New-CiEntry) -TenantArgs @{ Confirmed = @() } -Set $set) -Master)
            $masterCards[0].Tag | Should -BeExactly 'COPILOT_RECLAIM' -Because 'non-vacuity: master books the reclaim on an idle Copilot guest'
            Assert-Ci100SameCards -Actual @(Invoke-Ci100 -Seat (New-Ci100Seat -Entry (New-CiEntry) -TenantArgs @{ Confirmed = @() } -Set $set)) -Expected $masterCards -What "the unconfirmed guest twin $Kind"
        }

        # The veto is NOT a reclaim and is not gated by the money flag: master writes the informational COPILOT_ACTIVE trail for a holder the usage report shows active beside a booked removal, an
        # onboarding watch card or 050's card too (the flag gates the money-bearing branches only), so a verified prompt keeps that trail. A veto that asked the flag (or the onboarding watch) would
        # turn the card into the watchlist one (the log's use is still workload activity): mutants CI-T3-20 and CI-T3-21.
        It 'a verified prompt beside a term of the money flag stays COPILOT_ACTIVE at Savings 0 and High, the trail a usage-report-active seat gets on master -- never the watchlist card and never a reclaim: <Case>' -ForEach @(
            @{ Case = '040''s DORMANT removal booked at the whole licence cost'; Kind = 'dormant' }
            @{ Case = 'a booked shared-mailbox removal'; Kind = 'sharedMailbox' }
            @{ Case = 'the presence of 050''s NO_ACTIVITY card'; Kind = 'noActivity' }
        ) {
            $seat = New-Ci100Seat -Entry (New-CiEntry)
            $claim = [Recommendation]::new()
            $claim.Tier = 1; $claim.Confidence = 'High'; $claim.Savings = $seat.Ctx.AnnualCost
            switch ($Kind) {
                'dormant' { $claim.Tag = 'DORMANT'; $claim.Category = 'Dormant Account' }
                'sharedMailbox' { $claim.Tag = 'SHARED_MAILBOX'; $claim.Category = 'Shared Mailbox' }
                'noActivity' { $claim.Tag = 'NO_ACTIVITY'; $claim.Category = 'No Activity' }
            }
            $claim.Savings | Should -BeGreaterThan 0 -Because 'non-vacuity: the stub books the whole licence cost'
            $prior = @{ $claim.Tag = @($claim) }
            # NON-VACUITY: master's idle seat beside the same card gets NO card (its reclaim, the only card an idle seat gets, is deferred), so the claim makes the money flag true;
            # and master's usage-report-active seat beside it still gets its COPILOT_ACTIVE trail
            @(Invoke-Ci100 -Master -Seat (New-Ci100Seat -NoAudit) -Prior $prior).Count | Should -Be 0 -Because "$Case defers master's reclaim"
            $masterActive = @(Invoke-Ci100 -Master -Seat (New-Ci100Seat -NoAudit -Set @{ CopilotUsage = $script:ci100UsageApps }) -Prior $prior)
            $masterActive.Count | Should -Be 1
            $masterActive[0].Tag | Should -BeExactly 'COPILOT_ACTIVE' -Because "$Case : on master the money flag leaves the informational card alone"
            # the verified-prompt seat keeps the same trail
            $cards = @(Invoke-Ci100 -Seat $seat -Prior $prior)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_ACTIVE' -Because "$Case : the veto is not asked for permission by the money flag"
            $cards[0].Savings | Should -Be 0
            $cards[0].Confidence | Should -BeExactly 'High'
            $cards[0].Tier | Should -Be 2
            $cards[0].Text | Should -BeLike '*The usage report showed no Copilot activity. The audit log shows 12 Copilot interactions*'
            # the unconfirmed twin is master's (no card at all)
            $twin = @(Invoke-Ci100 -Seat (New-Ci100Seat -Entry (New-CiEntry) -TenantArgs @{ Confirmed = @() }) -Prior $prior)
            Assert-Ci100SameCards -Actual $twin -Expected @(Invoke-Ci100 -Master -Seat (New-Ci100Seat -Entry (New-CiEntry) -TenantArgs @{ Confirmed = @() }) -Prior $prior) -What "the unconfirmed twin beside $Case"
        }

        It 'a verified prompt inside the onboarding window stays COPILOT_ACTIVE at Savings 0 and High -- never the watchlist card: the account is held back from reclaim by its age, and a verified prompt asks for no reclaim' {
            $watch = [Recommendation]::new()
            $watch.Tag = 'ONBOARDING_WATCH'; $watch.Category = 'Onboarding'; $watch.Savings = 0; $watch.Confidence = 'Review'; $watch.Tier = 2
            $prior = @{ ONBOARDING_WATCH = @($watch) }
            # NON-VACUITY: master's idle seat beside the watch card writes the onboarding form of the reclaim (Review, Savings 0), so the watch is read
            $masterCards = @(Invoke-Ci100 -Master -Seat (New-Ci100Seat -NoAudit) -Prior $prior)
            $masterCards.Count | Should -Be 1
            $masterCards[0].Tag | Should -BeExactly 'COPILOT_RECLAIM'
            $masterCards[0].Text | Should -BeLike '*still inside its onboarding window*'
            $cards = @(Invoke-Ci100 -Seat (New-Ci100Seat -Entry (New-CiEntry)) -Prior $prior)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_ACTIVE' -Because 'the onboarding watch is not a term of the veto'
            $cards[0].Savings | Should -Be 0
            $cards[0].Confidence | Should -BeExactly 'High'
            $cards[0].Tier | Should -Be 2
            $cards[0].Text | Should -BeLike '*The usage report showed no Copilot activity. The audit log shows 12 Copilot interactions*'
            # the unconfirmed twin is master's onboarding card byte for byte
            $twinSeat = { New-Ci100Seat -Entry (New-CiEntry) -TenantArgs @{ Confirmed = @() } }
            Assert-Ci100SameCards -Actual @(Invoke-Ci100 -Seat (& $twinSeat) -Prior $prior) -Expected @(Invoke-Ci100 -Master -Seat (& $twinSeat) -Prior $prior) -What 'the unconfirmed twin inside the onboarding window'
        }

        It 'a verified prompt on a context whose interaction count is blank (a shape the collector never writes: it counts a prompt only beside its interaction) is still the veto, and the card then has no audit sentence to quote' {
            $entry = New-CiEntry -Set @{ CopilotInteractions = 0; CopilotDaysActive = 0; CopilotGroundedInteractions = 0; CopilotHosts = '' }
            $seat = New-Ci100Seat -Entry $entry
            Assert-CiBlank $seat.Ctx.CopilotInteractions 'the stamped interaction count (blank: not measurable without the coverage statement)'
            Assert-CiInt $seat.Ctx.CopilotPrompts 9 'the stamped prompt count'
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_ACTIVE'
            $cards[0].Text | Should -BeExactly 'M365 Copilot (Business) license assigned. The usage report showed no Copilot activity. Monitor adoption depth for ROI.'
        }
    }

    Context 'the idle holder the log shows at work takes COPILOT_WATCHLIST (Review Focus 2, T4f): the evidence is a sentence of its own after the lead, and no WATCHLIST card says zero on any run (owner decision 2026-10-24, ledger I3-5)' {
        It 'Review Focus 2: an idle holder with 12 Copilot interactions and no verified prompt is COPILOT_WATCHLIST at Savings 0: the lead names the licence and the workloads, then "No Copilot activity recorded in the usage report.", the evidence sentence and the prompt sentence, each of its own' {
            $money = Get-Ci100Money -Sku 'MICROSOFT_365_COPILOT_FOR_BUSINESS'
            $entry = New-CiEntry -Set @{ CopilotPrompts = ''; CopilotPromptsVerified = $false }
            $seat = New-Ci100Seat -Entry $entry
            Assert-CiInt $seat.Ctx.CopilotInteractions 12 'the stamped interaction count'
            Assert-CiBlank $seat.Ctx.CopilotPrompts 'the stamped prompt count (blank: no message metadata)'
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1 -Because 'no reclaim: the log shows the holder at work'
            $card = $cards[0]
            $card.Tag | Should -BeExactly 'COPILOT_WATCHLIST'
            $card.Category | Should -BeExactly 'Copilot At Risk'
            $card.Savings | Should -Be 0
            $card.Confidence | Should -BeExactly 'Medium'
            $card.Tier | Should -Be 2
            $card.Text | Should -BeExactly "M365 Copilot (Business) $($money.Tag) assigned, and the user is active in M365 workloads. No Copilot activity recorded in the usage report. The audit log shows 12 Copilot interactions observed in the last 90 days. None of the Copilot interactions is a verified prompt. Candidate for enablement/training before reclaiming.$($money.AtRisk)"
            $card.Text | Should -Not -BeLike '*zero Copilot activity*'
            $card.Text | Should -Not -BeLike '*The usage report showed no Copilot activity*' -Because 'those are the audit-only ACTIVE card''s words; the watchlist card says what the report recorded'
        }

        It 'Review Focus 2, the same seat on a run whose Copilot usage report never downloaded: the Review card with the two audit sentences before the unmeasured notice, which says the usage "could not be measured from the usage report" and keeps the parenthesis the dashboard reads' {
            $money = Get-Ci100Money -Sku 'MICROSOFT_365_COPILOT_FOR_BUSINESS'
            $seat = New-Ci100Seat -Entry (New-CiEntry -Set @{ CopilotPrompts = ''; CopilotPromptsVerified = $false }) -Unmeasured
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_WATCHLIST'
            $cards[0].Savings | Should -Be 0
            $cards[0].Confidence | Should -BeExactly 'Review'
            $cards[0].Text | Should -BeExactly "M365 Copilot (Business) $($money.Tag) assigned; user is active in M365 workloads. The audit log shows 12 Copilot interactions observed in the last 90 days. None of the Copilot interactions is a verified prompt. Copilot usage could not be measured from the usage report (the Copilot usage report was unavailable) -- verify actual usage before treating this as a training candidate.$($money.AtRisk)"
            $cards[0].Text | Should -Not -BeLike '*No Copilot activity recorded*' -Because 'the report was not available, so it recorded nothing to quote'
        }

        It 'a launch alone (the powerapps family confirmed): COPILOT_WATCHLIST has the same lead and usage-report sentence as beside Copilot interactions (no "zero": nothing depends on the evidence) and names the launch in a sentence of its own; the unconfirmed twin is master''s reclaim' {
            $money = Get-Ci100Money -Sku 'MICROSOFT_365_COPILOT_FOR_BUSINESS'
            $entry = New-CiEntry -Set @{ AppLaunches = 3; AppsDistinct = 1; CopilotInteractions = 0; CopilotPrompts = ''; CopilotPromptsVerified = $false; CopilotDaysActive = 0; CopilotHosts = ''; CopilotGroundedInteractions = 0 }
            $seat = New-Ci100Seat -Entry $entry -TenantArgs @{ Confirmed = @('powerapps') }
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_WATCHLIST'
            $cards[0].Text | Should -BeExactly "M365 Copilot (Business) $($money.Tag) assigned, and the user is active in M365 workloads. No Copilot activity recorded in the usage report. The audit log shows 3 Power Apps launches observed in the last 90 days. Candidate for enablement/training before reclaiming.$($money.AtRisk)"
            $cards[0].Text | Should -Not -BeLike '*None of the Copilot interactions*'
            $masterCards = @(Invoke-Ci100 -Seat (New-Ci100Seat -Entry $entry -TenantArgs @{ Confirmed = @() }) -Master)
            $masterCards[0].Tag | Should -BeExactly 'COPILOT_RECLAIM' -Because 'non-vacuity'
            Assert-Ci100SameCards -Actual @(Invoke-Ci100 -Seat (New-Ci100Seat -Entry $entry -TenantArgs @{ Confirmed = @() })) -Expected $masterCards -What 'the unconfirmed launch twin'
        }

        It 'a launch beside a MEASURED zero of Copilot interactions (every family confirmed, the coverage stated): the lead still never says "zero Copilot activity" (it says what the usage report recorded), and no sentence about a verified prompt is written -- no Copilot interaction was seen' {
            $money = Get-Ci100Money -Sku 'MICROSOFT_365_COPILOT_FOR_BUSINESS'
            $entry = New-CiEntry -Set @{ AppLaunches = 3; AppsDistinct = 1; CopilotInteractions = 0; CopilotPrompts = ''; CopilotPromptsVerified = $false; CopilotDaysActive = 0; CopilotHosts = ''; CopilotGroundedInteractions = 0 }
            $seat = New-Ci100Seat -Entry $entry -TenantArgs @{ Confirmed = $script:ciAll; Coverage = $true }
            Assert-CiInt $seat.Ctx.CopilotInteractions 0 'the stamped interaction count is a measured zero (the control)'
            (Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $seat.Tenant).State | Should -BeExactly 'MeasuredZero'
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_WATCHLIST'
            $cards[0].Text | Should -BeExactly "M365 Copilot (Business) $($money.Tag) assigned, and the user is active in M365 workloads. No Copilot activity recorded in the usage report. The audit log shows 3 Power Apps launches observed in the last 90 days. Candidate for enablement/training before reclaiming.$($money.AtRisk)"
        }

        It 'the mixed-evidence form (every one of the five signals on a partial read; the Copilot Studio agent interactions are HELD since 2026-10-25, so the sentence names the other four): the lead, the usage-report sentence, ONE evidence sentence of its own, the prompt sentence, then the closing advice' {
            $money = Get-Ci100Money -Sku 'MICROSOFT_365_COPILOT_FOR_BUSINESS'
            $entry = New-CiEntry -Set @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotPrompts = ''; CopilotPromptsVerified = $false }
            $seat = New-Ci100Seat -Entry $entry -TenantArgs @{ Complete = $false; DaysRead = 63; Confirmed = $script:ciAll } -Set @{ EmailTotal = 45; HasAnyActivity = $true; TeamsChatMsg = 12 }
            Assert-CiInt $seat.Ctx.PpAgentInteractions 4 'non-vacuity: the held Copilot Studio agent interactions are on the context (retention is not eligibility)'
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_WATCHLIST'
            $cards[0].Text | Should -BeExactly "M365 Copilot (Business) $($money.Tag) assigned, and the user is active in M365 workloads (45 emails, 12 Teams chats). No Copilot activity recorded in the usage report. The audit log shows 3 Power Apps launches, 2 flow authoring events, 1 agent authoring event and 12 Copilot interactions observed in the collected portions of the last 90 days. None of the Copilot interactions is a verified prompt. Candidate for enablement/training before reclaiming.$($money.AtRisk)" -Because 'the evidence sentence names the four eligible counts; the Copilot Studio agent interactions (4) are HELD since 2026-10-25'
        }

        # 2026-10-25, the Studio hold: the Copilot Studio agent interactions are never named (an empty Item is a card with no audit sentence: the card the same seat gets with no audit data at all).
        It 'copilot-family evidence WITHOUT a Copilot interaction (agent interactions -- HELD since 2026-10-25 -- or an agent authoring event, alone or beside a launch) gets the same lead and usage-report sentence, and writes no sentence about a verified prompt: <Case>' -ForEach @(
            @{ Case = 'agent interactions alone (HELD: nothing to name, so no audit sentence and the card is the active seat''s card with no audit data)'; Set = @{ AgentInteractions = 4 }; Confirmed = @('copilot'); Item = '' }
            @{ Case = 'an agent authoring event alone'; Set = @{ AgentAuthoringEvents = 1 }; Confirmed = @('copilot'); Item = '1 agent authoring event' }
            @{ Case = 'a launch beside agent interactions (HELD: only the launch is named)'; Set = @{ AppLaunches = 3; AppsDistinct = 1; AgentInteractions = 4 }; Confirmed = @('powerapps', 'copilot'); Item = '3 Power Apps launches' }
            @{ Case = 'a launch beside an agent authoring event'; Set = @{ AppLaunches = 3; AppsDistinct = 1; AgentAuthoringEvents = 1 }; Confirmed = @('powerapps', 'copilot'); Item = '3 Power Apps launches and 1 agent authoring event' }
        ) {
            $money = Get-Ci100Money -Sku 'MICROSOFT_365_COPILOT_FOR_BUSINESS'
            $entrySet = @{ CopilotInteractions = 0; CopilotPrompts = ''; CopilotPromptsVerified = $false; CopilotDaysActive = 0; CopilotHosts = ''; CopilotGroundedInteractions = 0 }
            foreach ($key in $Set.Keys) { $entrySet[$key] = $Set[$key] }
            $seat = New-Ci100Seat -Entry (New-CiEntry -Set $entrySet) -TenantArgs @{ Confirmed = $Confirmed } -Set $script:ci100Active
            if ($Set.ContainsKey('AgentInteractions')) { Assert-CiInt $seat.Ctx.PpAgentInteractions 4 'non-vacuity: the held count is on the context (retention is not eligibility)' }
            (Get-AuditLogCopilotUse -Ctx $seat.Ctx -Tenant $seat.Tenant).State | Should -Not -BeExactly 'Positive' -Because 'non-vacuity: no Copilot interaction was seen, so this is not the Copilot-interaction form'
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_WATCHLIST'
            $auditSentence = $(if ($Item.Length -gt 0) { " The audit log shows $Item observed in the last 90 days." } else { '' })
            $cards[0].Text | Should -BeExactly "M365 Copilot (Business) $($money.Tag) assigned, and the user is active in M365 workloads (100 emails, 12 Teams chats). No Copilot activity recorded in the usage report.$auditSentence Candidate for enablement/training before reclaiming.$($money.AtRisk)"
            if ($Item.Length -eq 0) {
                Assert-Ci100SameCards -Actual $cards -Expected @(Invoke-Ci100 -Seat (New-Ci100Seat -NoAudit -Set $script:ci100Active)) -What "$Case : the card of the same seat with no audit data"
            }
        }

        It 'a seat that works in its mailbox gets master''s watchlist card with the owner''s lead and the audit sentences added after it (the card is otherwise master''s)' {
            $entry = New-CiEntry -Set @{ CopilotPrompts = ''; CopilotPromptsVerified = $false }
            $masterCard = (Invoke-Ci100 -Seat (New-Ci100Seat -NoAudit -Set $script:ci100Active) -Master)[0]
            $masterCard.Tag | Should -BeExactly 'COPILOT_WATCHLIST' -Because 'non-vacuity: an active seat with no Copilot usage is 100''s training candidate'
            $masterCard.Text | Should -BeLike '*assigned with zero Copilot activity, but user is active in M365 workloads (100 emails, 12 Teams chats). Candidate for enablement/training before reclaiming.*'
            $audit = ' The audit log shows 12 Copilot interactions observed in the last 90 days. None of the Copilot interactions is a verified prompt.'
            # master's lead is replaced on every run (owner decision 2026-10-24): "assigned with zero Copilot activity, but user is active" becomes "assigned, and the user is active", and "No Copilot
            # activity recorded in the usage report." follows the workload list; the audit sentences come after that sentence and before the closing advice
            $expected = $masterCard.Text.Replace('assigned with zero Copilot activity, but user is active', 'assigned, and the user is active').Replace(' Candidate for enablement/training', " No Copilot activity recorded in the usage report.$audit Candidate for enablement/training")
            $expected | Should -Not -BeExactly $masterCard.Text -Because 'non-vacuity: the expected card differs from master''s'
            $cards = @(Invoke-Ci100 -Seat (New-Ci100Seat -Entry $entry -Set $script:ci100Active))
            $cards.Count | Should -Be 1
            $cards[0].Text | Should -BeExactly $expected
            $cards[0].Savings | Should -Be $masterCard.Savings
            $cards[0].Confidence | Should -BeExactly $masterCard.Confidence
            $cards[0].Tier | Should -Be $masterCard.Tier
            $cards[0].Category | Should -BeExactly $masterCard.Category
        }

        It 'a holder with no Exchange Online mailbox: the audit sentences follow the lead and the NOTE: sentence stays the last of the card (the money tail before it, as on master)' {
            $money = Get-Ci100Money -Sku 'MICROSOFT_365_COPILOT_FOR_BUSINESS'
            $entry = New-CiEntry -Set @{ CopilotPrompts = ''; CopilotPromptsVerified = $false }
            $cards = @(Invoke-Ci100 -Seat (New-Ci100Seat -Entry $entry -Set $script:ci100NoMailbox))
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_WATCHLIST'
            $cards[0].Text | Should -BeLike ("M365 Copilot (Business) $($money.Tag) assigned, and the user is active in M365 workloads. No Copilot activity recorded in the usage report. The audit log shows 12 Copilot interactions observed in the last 90 days. None of the Copilot interactions is a verified prompt. Candidate for enablement/training before reclaiming.$($money.AtRisk) NOTE: this account has no Exchange Online mailbox*")
            $cards[0].Text | Should -Match 'Exchange Online\.$'
        }

        It 'the watchlist card of an idle holder the log shows at work books nothing and writes no stamp, whatever the evidence is: <Case> (and its lead is the owner''s wording whatever the evidence is)' -ForEach @(
            @{ Case = 'a launch'; Set = @{ AppLaunches = 3 }; Confirmed = @('powerapps') }
            @{ Case = 'a flow authoring event'; Set = @{ FlowAuthoringEvents = 2 }; Confirmed = @('flow') }
            @{ Case = 'an agent authoring event'; Set = @{ AgentAuthoringEvents = 1 }; Confirmed = @('copilot') }
            @{ Case = 'a Copilot interaction'; Set = @{ CopilotInteractions = 12 }; Confirmed = @('copilot') }
        ) {
            # An entry with no Copilot evidence at all beside the one count of the row (the default entry holds a verified prompt, which would make the holder active).
            $entrySet = @{ CopilotInteractions = 0; CopilotPrompts = ''; CopilotPromptsVerified = $false; CopilotDaysActive = 0; CopilotHosts = ''; CopilotGroundedInteractions = 0 }
            foreach ($key in $Set.Keys) { $entrySet[$key] = $Set[$key] }
            $seat = New-Ci100Seat -Entry (New-CiEntry -Set $entrySet) -TenantArgs @{ Confirmed = $Confirmed }
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_WATCHLIST'
            $cards[0].Savings | Should -Be 0
            $cards[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'a card that books nothing claims no licence'
            $cards[0].Text | Should -BeLike '*The audit log shows *'
            # the lead and the usage-report sentence are the owner's wording beside EVERY kind of evidence (decision 2026-10-24): nothing keys them on what the log holds, and none says zero
            $cards[0].Text | Should -BeLike '*assigned, and the user is active in M365 workloads. No Copilot activity recorded in the usage report. The audit log shows *'
            $cards[0].Text | Should -Not -BeLike '*zero Copilot activity*'
        }

        # The row 'an agent interaction' of the table above, with its expectation changed to the HELD outcome (2026-10-25, the Studio hold): a Copilot Studio agent interaction is never eligible, so the log
        # shows the idle holder nothing the reader may use and the holder takes the reclaim -- the card the same seat gets on a tenant with no audit data, and merged master's.
        It 'the idle holder whose only evidence is a Copilot Studio agent interaction is NOT on the watchlist (HELD since 2026-10-25: the count is never eligible, so the log shows the holder nothing): it is master''s reclaim, the card of the seat with no audit data' {
            $entrySet = @{ CopilotInteractions = 0; CopilotPrompts = ''; CopilotPromptsVerified = $false; CopilotDaysActive = 0; CopilotHosts = ''; CopilotGroundedInteractions = 0; AgentInteractions = 4 }
            $seat = New-Ci100Seat -Entry (New-CiEntry -Set $entrySet) -TenantArgs @{ Confirmed = @('copilot') }
            Assert-CiInt $seat.Ctx.PpAgentInteractions 4 'non-vacuity: the held count is on the context (retention is not eligibility)'
            (Test-AuditLogHumanUse -Ctx $seat.Ctx -Tenant $seat.Tenant) | Should -BeFalse -Because 'a held count is no workload activity'
            $masterCards = @(Invoke-Ci100 -Seat (New-Ci100Seat -NoAudit) -Master)
            $masterCards.Count | Should -Be 1
            $masterCards[0].Tag | Should -BeExactly 'COPILOT_RECLAIM' -Because 'non-vacuity: master books the reclaim on this idle holder'
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_RECLAIM' -Because 'the held count shows the holder at work to no reader, so the holder is idle'
            $cards[0].Savings | Should -BeGreaterThan 0 -Because 'the reclaim books the licence, as on the seat with no audit data'
            Assert-Ci100SameCards -Actual $cards -Expected $masterCards -What 'a held Copilot Studio agent interaction against master''s reclaim of the seat with no audit data'
        }

        # THE OWNER'S WORDING RULE (decision 2026-10-24, ledger I3-5): being on the watchlist never establishes zero Copilot use -- the usage report may be unavailable, or the confirmed log may show
        # Copilot activity -- so no form says "zero", whatever the audit state, and each arm carries the phrase the owner chose: the report that was read and recorded nothing says "No Copilot
        # activity recorded in the usage report.", the report that was not available says "Copilot usage could not be measured from the usage report" (the parenthesis kept: the dashboard reads it).
        It 'every WATCHLIST form follows the owner''s wording rule: <Form> -- Savings 0 at <Confidence>, no "zero", and the arm''s own phrase' -ForEach @(
            @{ Form = 'measured, no audit key (a tenant as before the collector)'; Kind = 'plain'; Measured = $true; Confidence = 'Medium' }
            @{ Form = 'measured, the family unconfirmed (the real state until 2026-10-25)'; Kind = 'unconfirmed'; Measured = $true; Confidence = 'Medium' }
            @{ Form = 'measured, the Enterprise licence'; Kind = 'enterprise'; Measured = $true; Confidence = 'Medium' }
            @{ Form = 'measured, an idle holder with Copilot interactions in the confirmed log'; Kind = 'interactions'; Measured = $true; Confidence = 'Medium' }
            @{ Form = 'measured, an idle holder with a launch in the confirmed log'; Kind = 'launch'; Measured = $true; Confidence = 'Medium' }
            @{ Form = 'unmeasured, no audit key'; Kind = 'plain'; Measured = $false; Confidence = 'Review' }
            @{ Form = 'unmeasured, the family unconfirmed'; Kind = 'unconfirmed'; Measured = $false; Confidence = 'Review' }
            @{ Form = 'unmeasured, the Enterprise licence'; Kind = 'enterprise'; Measured = $false; Confidence = 'Review' }
            @{ Form = 'unmeasured, an idle holder with Copilot interactions in the confirmed log'; Kind = 'interactions'; Measured = $false; Confidence = 'Review' }
            @{ Form = 'unmeasured, an idle holder with a launch in the confirmed log'; Kind = 'launch'; Measured = $false; Confidence = 'Review' }
        ) {
            $quiet = @{ CopilotInteractions = 0; CopilotPrompts = ''; CopilotPromptsVerified = $false; CopilotDaysActive = 0; CopilotHosts = ''; CopilotGroundedInteractions = 0 }
            $seat = switch ($Kind) {
                'plain' { New-Ci100Seat -NoAudit -Set $script:ci100Active -Unmeasured:(-not $Measured) }
                'unconfirmed' { New-Ci100Seat -Entry (New-CiEntry -Set @{ AppLaunches = 3; AppsDistinct = 1 }) -TenantArgs @{ Confirmed = @() } -Set $script:ci100Active -Unmeasured:(-not $Measured) }
                'enterprise' { New-Ci100Seat -NoAudit -Skus $script:ci100Enterprise -Set $script:ci100Active -Unmeasured:(-not $Measured) }
                'interactions' { New-Ci100Seat -Entry (New-CiEntry -Set @{ CopilotPrompts = ''; CopilotPromptsVerified = $false }) -Unmeasured:(-not $Measured) }
                'launch' { New-Ci100Seat -Entry (New-CiEntry -Set ($quiet + @{ AppLaunches = 3; AppsDistinct = 1 })) -TenantArgs @{ Confirmed = @('powerapps') } -Unmeasured:(-not $Measured) }
            }
            if ($Kind -in @('interactions', 'launch')) { (Test-AuditLogHumanUse -Ctx $seat.Ctx -Tenant $seat.Tenant) | Should -BeTrue -Because 'non-vacuity: the log shows the holder at work, so the idle seat takes the watchlist card' }
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $card = $cards[0]
            $card.Tag | Should -BeExactly 'COPILOT_WATCHLIST'
            $card.Category | Should -BeExactly 'Copilot At Risk'
            $card.Savings | Should -Be 0
            $card.Tier | Should -Be 2
            $card.Confidence | Should -BeExactly $Confidence
            $card.Text | Should -Not -Match '(?i)\bzero\b' -Because "$Form : being on the watchlist establishes no zero use, so the card never says zero"
            if ($Measured) {
                $card.Text | Should -BeLike '*workloads*. No Copilot activity recorded in the usage report. *' -Because "$Form : the report was read and recorded no Copilot activity, which is the owner's sentence after the lead"
                $card.Text | Should -Not -BeLike '*could not be measured*' -Because "$Form : the usage report was available"
            }
            else {
                $card.Text | Should -BeLike '*Copilot usage could not be measured from the usage report (the Copilot usage report was unavailable) -- verify actual usage before treating this as a training candidate.*' -Because "$Form : the owner's phrase, with the parenthesis the dashboard reads"
                $card.Text | Should -Not -BeLike '*No Copilot activity recorded*' -Because "$Form : the report was not available, so it recorded nothing to quote"
                $card.Text | Should -Not -BeLike '*measured this run*' -Because "$Form : the old notice's closing words are gone"
            }
        }

        # The dashboard's availability flag (M365-Heatmap.ps1 $copilotUsageMeasured) must still read a run whose usage report never downloaded as unmeasured when the only unmeasured cards are WATCHLIST
        # cards (plan finding T1): the owner's rewording of the notice keeps the parenthesis the flag matches. The pattern is read OUT OF the heatmap source, so a change of either side fails here.
        It 'the unmeasured WATCHLIST notice still matches the dashboard''s availability flag, and no measured WATCHLIST form does (the flag is read out of M365-Heatmap.ps1)' {
            $heatmap = Get-Content -Raw -LiteralPath (Join-Path $script:ciRoot 'postprocess\M365-Heatmap.ps1')
            $match = [regex]::Match($heatmap, '\$copilotUsageMeasured = -not \(.*?-match ''(?<phrase>[^'']+)''')
            $match.Success | Should -BeTrue -Because 'the page''s flag must be found in the heatmap source for this pin to mean anything'
            $pattern = $match.Groups['phrase'].Value
            $entry = New-CiEntry -Set @{ CopilotPrompts = ''; CopilotPromptsVerified = $false }
            foreach ($form in @(
                    @{ Name = 'an active seat, no audit key'; Seat = { New-Ci100Seat -NoAudit -Set $script:ci100Active -Unmeasured } }
                    @{ Name = 'an idle holder with Copilot interactions in the confirmed log'; Seat = { New-Ci100Seat -Entry $entry -Unmeasured } })) {
                $text = (Invoke-Ci100 -Seat (& $form.Seat))[0].Text
                $text | Should -BeLike '*could not be measured from the usage report*' -Because "non-vacuity: $($form.Name) is the unmeasured WATCHLIST arm"
                $text | Should -Match $pattern -Because "$($form.Name): the dashboard must read a run whose only unmeasured cards are watchlist cards as unmeasured"
            }
            foreach ($form in @(
                    @{ Name = 'an active seat, no audit key'; Seat = { New-Ci100Seat -NoAudit -Set $script:ci100Active } }
                    @{ Name = 'an idle holder with Copilot interactions in the confirmed log'; Seat = { New-Ci100Seat -Entry $entry } })) {
                $text = (Invoke-Ci100 -Seat (& $form.Seat))[0].Text
                $text | Should -BeLike '*No Copilot activity recorded in the usage report.*' -Because "non-vacuity: $($form.Name) is the measured WATCHLIST arm"
                $text | Should -Not -Match $pattern -Because "$($form.Name): a run whose usage report was read reads as measured"
            }
        }
    }

    Context 'the exclusion table (N3): what is no proof of Copilot use never makes the holder active (records through the real store, then the real Evaluate)' {
        # (The row 'a Copilot Studio agent conversation only' of this table has its own case below since 2026-10-25: the metric is HELD, so it is no workload activity.)
        It '<Case>: no verified prompt, so not COPILOT_ACTIVE; the confirmed count is workload activity, so the holder takes COPILOT_WATCHLIST (Savings 0) and never the reclaim' -ForEach @(
            @{ Case = 'an agent authoring event only'; Kind = 'authoring'; Item = '1 agent authoring event'; CopilotUse = $false }
            @{ Case = 'host-only Copilot interactions (no identity: no message metadata is read)'; Kind = 'hostOnly'; Item = '2 Copilot interactions'; CopilotUse = $true }
            @{ Case = 'identity-confirmed interactions that carried no message metadata'; Kind = 'noMetadata'; Item = '2 Copilot interactions'; CopilotUse = $true }
            @{ Case = 'identity-confirmed interactions whose messages hold no prompt'; Kind = 'noPrompt'; Item = '2 Copilot interactions'; CopilotUse = $true }
        ) {
            $noPrompt = @(@{ Id = 'm'; isPrompt = $false })
            $records = switch ($Kind) {
                'authoring' { @(New-CiRecord -Id 'x1' -Operation 'BotCreate') }
                'hostOnly' { @((New-CiRecord -Id 'x1' -Identity '' -AppHost 'Word'), (New-CiRecord -Id 'x2' -Identity '' -AppHost 'Word')) }
                'noMetadata' { @((New-CiRecord -Id 'x1'), (New-CiRecord -Id 'x2')) }
                'noPrompt' { @((New-CiRecord -Id 'x1' -Messages $noPrompt), (New-CiRecord -Id 'x2' -Messages $noPrompt)) }
            }
            $seat = New-Ci100Seat -Entry (Get-Ci100StoreEntry -Records $records)
            (Test-AuditLogCopilotPromptVerified -Ctx $seat.Ctx -Tenant $seat.Tenant) | Should -BeFalse -Because "non-vacuity: $Case supplies no verified prompt"
            (Test-AuditLogHumanUse -Ctx $seat.Ctx -Tenant $seat.Tenant) | Should -BeTrue -Because "non-vacuity: $Case is a confirmed count, which is workload activity"
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_WATCHLIST'
            $cards[0].Savings | Should -Be 0
            $cards[0].Text | Should -BeLike "*The audit log shows $Item observed in the last 90 days.*"
            ($cards[0].Text -like '*None of the Copilot interactions is a verified prompt.*') | Should -Be $CopilotUse -Because 'the prompt sentence belongs to Copilot interactions alone, not to agent use'
            # every row of the table is copilot-family use (an agent conversation, an authoring event or Copilot interactions): the lead names the licence and the workloads, and what the usage report recorded is a sentence of its own
            $cards[0].Text | Should -BeLike "*assigned, and the user is active in M365 workloads. No Copilot activity recorded in the usage report. The audit log shows $Item observed in the last 90 days.*" -Because "$Case : the lead names the licence and the workloads, and what the usage report recorded is a sentence of its own"
            $cards[0].Text | Should -Not -BeLike '*zero Copilot activity*' -Because "$Case : the log HAS shown Copilot-related use"
        }

        It 'a Copilot Studio agent conversation only is HELD (2026-10-25): no verified prompt and no eligible count, so the log shows the holder nothing -- not COPILOT_ACTIVE and not COPILOT_WATCHLIST, but master''s reclaim of an idle holder' {
            $records = @((New-CiRecord -Id 'x1' -Identity $script:ciStudio), (New-CiRecord -Id 'x2' -Identity $script:ciStudio))
            $entry = Get-Ci100StoreEntry -Records $records
            Assert-CiInt $entry.AgentInteractions 2 'the real store counted the two Copilot Studio agent interactions'
            $seat = New-Ci100Seat -Entry $entry
            Assert-CiInt $seat.Ctx.PpAgentInteractions 2 'non-vacuity: the held count is on the context (retention is not eligibility)'
            (Test-AuditLogCopilotPromptVerified -Ctx $seat.Ctx -Tenant $seat.Tenant) | Should -BeFalse -Because 'a Studio agent conversation supplies no verified prompt'
            (Test-AuditLogHumanUse -Ctx $seat.Ctx -Tenant $seat.Tenant) | Should -BeFalse -Because 'the held count is no workload activity, so the holder is not shown at work'
            $masterCards = @(Invoke-Ci100 -Seat (New-Ci100Seat -NoAudit) -Master)
            $masterCards.Count | Should -Be 1
            $masterCards[0].Tag | Should -BeExactly 'COPILOT_RECLAIM' -Because 'non-vacuity: master books the reclaim on this idle holder'
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_RECLAIM' -Because 'the Copilot Studio agent conversation is neither a verified prompt nor eligible workload activity'
            Assert-Ci100SameCards -Actual $cards -Expected $masterCards -What 'a held Copilot Studio agent conversation against master''s reclaim of the seat with no audit data'
        }

        It 'the same records with ONE verified prompt among them make the holder COPILOT_ACTIVE (the control for the table above)' {
            $prompt = @(@{ Id = 'm'; isPrompt = $true })
            $entry = Get-Ci100StoreEntry -Records @((New-CiRecord -Id 'x1'), (New-CiRecord -Id 'x2' -Messages $prompt))
            $seat = New-Ci100Seat -Entry $entry
            (Test-AuditLogCopilotPromptVerified -Ctx $seat.Ctx -Tenant $seat.Tenant) | Should -BeTrue
            $cards = @(Invoke-Ci100 -Seat $seat)
            $cards.Count | Should -Be 1
            $cards[0].Tag | Should -BeExactly 'COPILOT_ACTIVE'
        }

        It 'an interaction of ANOTHER product or an unknown identity (CopilotOtherInteractions) is no signal of the workload gate and no proof of Copilot use: <Kind> -- master''s card, the reclaim of an idle holder' -ForEach @(
            @{ Kind = 'a member'; Guest = $false }
            @{ Kind = 'a guest'; Guest = $true }
        ) {
            $entry = Get-Ci100StoreEntry -Records @((New-CiRecord -Id 'o1' -Identity 'Copilot.OtherProduct.Thing'), (New-CiRecord -Id 'o2' -Identity 'Contoso.Custom.Bot'))
            Assert-CiInt $entry.CopilotOtherInteractions 2 'the store counted two other-identity interactions'
            Assert-CiInt $entry.CopilotInteractions 0 'and no Microsoft 365 Copilot interaction'
            $set = @{}
            if ($Guest) { foreach ($name in $script:ci100Guest.Keys) { $set[$name] = $script:ci100Guest[$name] } }
            $seat = New-Ci100Seat -Entry $entry -Set $set
            Assert-CiInt $seat.Ctx.CopilotOtherInteractions 2 'the stamped count (the control: it is on the context and read by nothing)'
            (Test-AuditLogHumanUse -Ctx $seat.Ctx -Tenant $seat.Tenant) | Should -BeFalse
            $masterCards = @(Invoke-Ci100 -Seat (New-Ci100Seat -Entry $entry -Set $set -TenantArgs @{ Confirmed = @() }) -Master)
            $masterCards[0].Tag | Should -BeExactly 'COPILOT_RECLAIM' -Because 'non-vacuity: master books the reclaim on this idle holder'
            Assert-Ci100SameCards -Actual @(Invoke-Ci100 -Seat $seat) -Expected $masterCards -What "another product's interactions on $Kind"
        }

        It 'Copilot or agent use in a family that is NOT confirmed is no signal either: <Case> -- master''s card' -ForEach @(
            @{ Case = 'a verified prompt, the copilot family unconfirmed'; Set = @{}; Confirmed = @('powerapps', 'flow') }
            @{ Case = 'agent authoring, the copilot family unconfirmed'; Set = @{ AgentAuthoringEvents = 1; CopilotInteractions = 0; CopilotPrompts = ''; CopilotPromptsVerified = $false; CopilotDaysActive = 0; CopilotHosts = ''; CopilotGroundedInteractions = 0 }; Confirmed = @('powerapps', 'flow') }
        ) {
            $masterCards = @(Invoke-Ci100 -Seat (New-Ci100Seat -Entry (New-CiEntry -Set $Set) -TenantArgs @{ Confirmed = $Confirmed }) -Master)
            $masterCards[0].Tag | Should -BeExactly 'COPILOT_RECLAIM' -Because 'non-vacuity'
            Assert-Ci100SameCards -Actual @(Invoke-Ci100 -Seat (New-Ci100Seat -Entry (New-CiEntry -Set $Set) -TenantArgs @{ Confirmed = $Confirmed })) -Expected $masterCards -What $Case
        }
    }

    Context 'unread is master byte for byte: every card form on a seat whose Copilot fields are blank, and on a seat whose positives nothing confirmed' {
        It '<Form>: <Tag> is master''s card byte for byte (figure, tier, confidence, stamp and text; the WATCHLIST forms apart from the two named wording differences of the owner''s decision) on a tenant with no audit key and on a tenant whose confirmation list is empty' -ForEach @(
            @{ Form = 'active-apps'; Tag = 'COPILOT_ACTIVE' }
            @{ Form = 'active-apps-note'; Tag = 'COPILOT_ACTIVE' }
            @{ Form = 'active-apps-enterprise'; Tag = 'COPILOT_ACTIVE' }
            @{ Form = 'watch-measured'; Tag = 'COPILOT_WATCHLIST' }
            @{ Form = 'watch-unmeasured'; Tag = 'COPILOT_WATCHLIST' }
            @{ Form = 'watch-note'; Tag = 'COPILOT_WATCHLIST' }
            @{ Form = 'watch-enterprise'; Tag = 'COPILOT_WATCHLIST' }
            @{ Form = 'reclaim-measured'; Tag = 'COPILOT_RECLAIM' }
            @{ Form = 'reclaim-enterprise'; Tag = 'COPILOT_RECLAIM' }
            @{ Form = 'reclaim-unmeasured'; Tag = 'COPILOT_RECLAIM' }
            @{ Form = 'reclaim-onboarding'; Tag = 'COPILOT_RECLAIM' }
            @{ Form = 'reclaim-guest'; Tag = 'COPILOT_RECLAIM' }
            @{ Form = 'prerequisite'; Tag = 'COPILOT_PREREQUISITE' }
        ) {
            $set = @{}
            $skus = $script:ci100Business
            $unmeasured = $false
            $prior = @{}
            switch ($Form) {
                'active-apps' { $set = @{ CopilotUsage = $script:ci100UsageApps } }
                'active-apps-note' { $set = @{ CopilotUsage = $script:ci100UsageApps }; foreach ($name in $script:ci100NoMailbox.Keys) { $set[$name] = $script:ci100NoMailbox[$name] } }
                'active-apps-enterprise' { $set = @{ CopilotUsage = $script:ci100UsageApps }; $skus = $script:ci100Enterprise }
                'watch-measured' { $set = $script:ci100Active }
                'watch-unmeasured' { $set = $script:ci100Active; $unmeasured = $true }
                'watch-note' { $set = @{}; foreach ($name in $script:ci100Active.Keys) { $set[$name] = $script:ci100Active[$name] }; foreach ($name in $script:ci100NoMailbox.Keys) { $set[$name] = $script:ci100NoMailbox[$name] } }
                'watch-enterprise' { $set = $script:ci100Active; $skus = $script:ci100Enterprise }
                'reclaim-measured' { }
                'reclaim-enterprise' { $skus = $script:ci100Enterprise }
                'reclaim-unmeasured' { $unmeasured = $true }
                'reclaim-onboarding' {
                    $watch = [Recommendation]::new()
                    $watch.Tag = 'ONBOARDING_WATCH'; $watch.Category = 'Onboarding'; $watch.Savings = 0; $watch.Confidence = 'Review'; $watch.Tier = 2
                    $prior = @{ ONBOARDING_WATCH = @($watch) }
                }
                'reclaim-guest' { $set = $script:ci100Guest }
                'prerequisite' { $skus = @('MICROSOFT_365_COPILOT_FOR_BUSINESS') }
            }
            $masterCards = @(Invoke-Ci100 -Master -Prior $prior -Seat (New-Ci100Seat -NoAudit -Skus $skus -Set $set -Unmeasured:$unmeasured))
            (Get-Ci100Card -Cards $masterCards -Tag $Tag) | Should -Not -BeNullOrEmpty -Because "non-vacuity: master writes $Tag on the $Form seat"
            # The WATCHLIST forms differ from master in exactly the wording the owner decided on 2026-10-24 (ledger I3-5): master's cards are amended by those two named differences and by nothing else.
            if ($Tag -ceq 'COPILOT_WATCHLIST') {
                $masterText = (Get-Ci100Card -Cards $masterCards -Tag $Tag).Text
                $masterCards = @(ConvertTo-Ci100OwnerWording -Cards $masterCards)
                (Get-Ci100Card -Cards $masterCards -Tag $Tag).Text | Should -Not -BeExactly $masterText -Because "non-vacuity: the owner's wording differs from master's on the $Form seat"
                (Get-Ci100Card -Cards $masterCards -Tag $Tag).Text | Should -Not -BeLike '*zero Copilot activity*' -Because "$Form : no form of the card says zero any more"
            }
            # a tenant as it was before the collector: every Copilot field blank
            $blankSeat = New-Ci100Seat -NoAudit -Skus $skus -Set $set -Unmeasured:$unmeasured
            Assert-CiBlank $blankSeat.Ctx.CopilotInteractions 'the blank seat''s Copilot interaction count'
            Assert-Ci100SameCards -Actual @(Invoke-Ci100 -Prior $prior -Seat $blankSeat) -Expected $masterCards -What "$Form, no audit key"
            # the same seat on a tenant whose collection loaded and whose context holds every positive, with nothing confirmed (the real state until 2026-10-25)
            $unconfirmed = New-Ci100Seat -Entry (New-CiEntry -Set @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentInteractions = 4; AgentAuthoringEvents = 1 }) -TenantArgs @{ Confirmed = @(); Coverage = $true } -Skus $skus -Set $set -Unmeasured:$unmeasured
            Assert-CiInt $unconfirmed.Ctx.CopilotPrompts 9 'the unconfirmed seat holds the prompt count (the control)'
            Assert-Ci100SameCards -Actual @(Invoke-Ci100 -Prior $prior -Seat $unconfirmed) -Expected $masterCards -What "$Form, the family unconfirmed"
        }
    }

    Context 'the scenario source: the veto joins the active test, the audit reading joins the workload gate only, and each reader is asked once' {
        BeforeAll {
            $tokens = $null
            $errors = $null
            $script:ci100Ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path (Join-Path $script:ciRoot 'scenarios') '100-CopilotAdoption.ps1'), [ref]$tokens, [ref]$errors)
            $script:ci100AstErrors = @($errors).Count
            # The right-hand side of the one assignment to a variable, as one line of text.
            function script:Get-Ci100AssignmentText {
                param([string]$Variable)
                $assignments = @($script:ci100Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $node.Left.VariablePath.UserPath -eq $Variable }, $true))
                if ($assignments.Count -ne 1) { throw "expected one assignment to `$$Variable, found $($assignments.Count)" }
                return ($assignments[0].Right.Extent.Text -replace '\s+', ' ')
            }
        }

        It 'the scenario parses, and calls <Command> exactly once (each reader is asked once, as -Ctx $ctx -Tenant $tenant)' -ForEach @(
            @{ Command = 'Test-AuditLogCopilotPromptVerified' }
            @{ Command = 'Test-AuditLogHumanUse' }
            @{ Command = 'Get-AuditLogCopilotUse' }
        ) {
            $script:ci100AstErrors | Should -Be 0
            $calls = @($script:ci100Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq $Command }, $true))
            $calls.Count | Should -Be 1
            ($calls[0].Extent.Text -replace '\s+', ' ') | Should -Match '-Ctx \$ctx -Tenant \$tenant$'
        }

        It 'Get-AuditLogUseItem is asked exactly once, on the watchlist arm, for the whole evidence -- and the watchlist lead is ONE fixed string: nothing keys it on what the log holds (owner decision 2026-10-24)' {
            $calls = @($script:ci100Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Get-AuditLogUseItem' }, $true))
            $calls.Count | Should -Be 1
            ($calls[0].Extent.Text -replace '\s+', ' ') | Should -BeExactly 'Get-AuditLogUseItem -Ctx $ctx -Tenant $tenant'
            $lead = $script:ci100Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $node.Left.VariablePath.UserPath -eq 'wlLead100' }, $true)
            @($lead).Count | Should -Be 1
            @($lead)[0].Right.Extent.Text | Should -BeExactly '"assigned, and the user is active in M365 workloads$wlDetail. $wlNoUse100"' -Because 'the lead is the owner''s wording on every run: a fixed string, with no condition on the audit evidence'
            $keyed = @($script:ci100Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.VariableExpressionAst] -and $node.VariablePath.UserPath -ceq 'wlCopilotItem100' }, $true))
            $keyed.Count | Should -Be 0 -Because 'the copilot-family item that used to key the split lead is gone'
        }

        It '$copilotActive is the usage report''s apps OR the veto, and $workloadReady is the audit reading beside the other activity (nothing else reads the audit reading)' {
            Get-Ci100AssignmentText -Variable 'copilotActive' | Should -BeExactly '$copilotUse.State -eq ''Qualifying'' -or $copilotPromptVerified100'
            Get-Ci100AssignmentText -Variable 'workloadReady' | Should -BeLike '*-or $auditHumanUse100'
            $reads = @($script:ci100Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.VariableExpressionAst] -and $node.VariablePath.UserPath -eq 'auditHumanUse100' }, $true))
            $reads.Count | Should -Be 2 -Because 'the assignment and the one read in the workload gate: a third mention would be a guard term that cannot fail beside the gate (PR 2''s term at the reclaim, which moved here)'
        }
    }
}



# ---- Task 4 (090 / 091 / 125 / 095 / 080 / 081 / 265) Describes go below this line ----

Describe 'Task 4 -- 125 and 095 name what the CONFIRMED audit log shows: 125 the copilot family beside the launch its Power Platform note names (-Families, each fact once), 095 the whole item as a sentence of its own after its activity note (the real Evaluate, the seat stamped by the real stamper)' {
    BeforeAll {
        $script:t4Sku = Initialize-SkuData -ScriptRoot $script:ciRoot -WarningAction SilentlyContinue
        $script:t4All3 = @('powerapps', 'flow', 'copilot')

        # A licensed, enabled member the way 095 and 125 read one: the licences' catalogue tokens in EffectiveSkuSet, their price in the cost, sign-in data loaded, the report rows 125 and 095 look at.
        function script:New-T4Seat {
            param([string[]]$Skus, [hashtable]$Set = @{})
            $seat = [UserContext]::new()
            $seat.HoldEvidenceState = 'Affirmative'; $seat.HoldEvidenceKinds = [string[]]@('LitigationHold')   # a set hold flag means a measured litigation hold
            $seat.UPN = $script:ciUpn
            $seat.IsLicensed = $true
            $seat.IsAccountEnabled = $true
            [decimal]$monthly = 0
            $seat.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($held in $Skus) {
                foreach ($token in (@($held) + @(@($script:t4Sku.SuiteIncludes[$held]) | Where-Object { $_ }))) { [void]$seat.EffectiveSkuSet.Add($token) }
                $monthly += [decimal](Get-SkuMonthlyPrice $held)
            }
            $seat.SkuList = [string[]]$Skus
            $seat.MonthlyCost = [math]::Round($monthly, 2)
            $seat.AnnualCost = [math]::Round($monthly * 12, 2)
            $seat.LicenseFriendly = ($Skus -join '+')
            $seat.SignInDataLoaded = $true
            $seat.LastSignIn = '2025-03-01'
            $seat.DaysSinceSignIn = 15
            $seat.CaPolicies = ''
            $seat.RiskPolicies = ''
            $seat.MdoPolicyCoverage = ''
            $seat.ForwardingTarget = ''
            $seat.MailboxType = 'UserMailbox'
            $seat.MailboxLocation = 'Cloud'
            $seat.MailboxSizeMB = 2000
            $seat.HasExchangeEntitlement = $true
            $seat.ActiveUser = [pscustomobject]@{ 'User Principal Name' = $script:ciUpn }
            $seat.MissingDataSources = [string[]]@()
            $seat.CopilotUsage = [pscustomobject]@{ 'Report Refresh Date' = '2026-10-16'; 'Report Period' = '90'; 'Last Activity Date' = '' }
            foreach ($name in $Set.Keys) { $seat.$name = $Set[$name] }
            return $seat
        }

        # 125's seats (the KS harness's two no-dependency arms): a guest holding Power BI Pro alone (nodep: no licence on it grants a mailbox, so the mailbox axis is verified and master's card is High) or
        # Microsoft 365 E3 (nodepSuite: the suite owes a mailbox that was not found, so the axis is unverified and master's card is already Review), with no mailbox and nothing in scope.
        function script:New-T4GuestSeat {
            param([ValidateSet('nodep', 'nodepSuite')] [string]$Arm)
            $skus = $(if ($Arm -eq 'nodep') { @('POWER_BI_PRO') } else { @('SPE_E3') })
            $seat = New-T4Seat -Skus $skus -Set @{ MailboxType = ''; MailboxLocation = 'None'; HasExchangeEntitlement = $false; MailboxSizeMB = $null }
            $seat.IsGuest = $true
            $seat.UserType = 'Guest'
            $seat.IsGuestWithLicense = $true
            $seat.Capabilities = Merge-UserCapabilities -SkuList $seat.SkuList
            return $seat
        }

        # The tenant the two scenarios read, with the audit-log keys the way the orchestrator threads them (New-CiTenant) unless -NoAudit (a tenant as it was before the collector): -Entry is the
        # account's profile entry, -Confirmed the confirmed families (the PR 3 default is the copilot family alone, the one that decides the copilot sentence), -TenantArgs go to New-CiTenant.
        function script:New-T4Tenant {
            param([hashtable]$Entry = $null, $Confirmed = @('copilot'), [switch]$NoAudit, [hashtable]$TenantArgs = @{}, [string[]]$Without = @(), [string[]]$With = @(), [hashtable]$Extra = @{})
            $available = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData') + @($With)
            foreach ($token in $Without) { $available = @($available | Where-Object { $_ -ne $token }) }
            $base = @{
                AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:t4Sku; AvailableData = $available; ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
                UserDisabledPlansMap = @{ $script:ciUpn = @() }; Lookups = @{ Activations = @{} }; ExoConnected = $true; ExoDataPopulated = $true
                # A complete, empty DLP read: without one a move that removes the Exchange DLP right is held (audit finding 37).
                ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            }
            foreach ($key in $Extra.Keys) { $base[$key] = $Extra[$key] }
            if ($NoAudit) { return $base }
            return (New-CiTenant -Entry $Entry -Confirmed $Confirmed -Extra $base @TenantArgs)
        }

        # One real run of ONE scenario file over a seat (stamped by the real stamper first): the cards it writes, nothing but real cards ($null is no card).
        function script:Get-T4Cards {
            param([Parameter(Mandatory)] [string]$File, [Parameter(Mandatory)] $Seat, [Parameter(Mandatory)] [hashtable]$Tenant, [hashtable]$PriorResults = @{})
            Set-AuditLogContextFields -Ctx $Seat -Upn $script:ciUpn -Tenant $Tenant
            return @(Invoke-CiScenario -ScenarioFile $File -Ctx $Seat -Tenant $Tenant -PriorResults $PriorResults | Where-Object { $null -ne $_ })
        }
        function script:Get-T4Stamp {
            param($Rec)
            if ($Rec.Metadata.ContainsKey('FlaggedSkus')) { return (@($Rec.Metadata['FlaggedSkus']) -join ',') }
            return ''
        }
        # The figure, tier and stamp of a card are the other card's: the money fields of two cards that differ in words (and, on 125's no-dependency card, in confidence: any confirmed use
        # takes it from High to Review, which the callers assert on their own); -WithConfidence adds the confidence for the cards that differ in words only (095's).
        function script:Assert-T4SameMoney {
            param($Actual, $Expected, [string]$What, [switch]$WithConfidence)
            $Actual.Savings | Should -BeOfType ([decimal]) -Because $What
            $Actual.Savings | Should -Be $Expected.Savings -Because "$What : the figure"
            $Actual.Tier | Should -Be $Expected.Tier -Because "$What : the tier"
            (Get-T4Stamp $Actual) | Should -BeExactly (Get-T4Stamp $Expected) -Because "$What : the stamp"
            if ($WithConfidence) { $Actual.Confidence | Should -BeExactly $Expected.Confidence -Because "$What : the confidence" }
        }
        # The count of a text inside another (ordinal): "named once" is a count, not a -Match.
        function script:Get-T4Occurrences {
            param([string]$Text, [string]$Part)
            return ([regex]::Matches($Text, [regex]::Escape($Part))).Count
        }
    }

    Context '125 -- the guest card names the copilot family''s evidence beside the launch its note names, each fact once (N2: Get-AuditLogUseItem -Families @(''copilot''))' {
        BeforeAll {
            $script:t4Anchor = 'The license may be a candidate for removal. '
            $script:t4Unread = 'Note: verify the guest does not actively use Power Platform services (Power Apps, Power Automate) -- these are not visible in usage reports and require a license.'
        }

        # The mixed seats PR 2 left half-named: a launch (or a flow event) beside copilot-family counts. Use is what the Power Platform note names; Item is what the new sentence names.
        It '<Arm>, <Name>: the note names the launch (and the flow event) once, the sentence names the copilot family''s counts once right after the activity sentence, and the figure, tier, stamp and Review are the card''s' -ForEach @(
            foreach ($armName in @('nodep', 'nodepSuite')) {
                @{ Arm = $armName; Name = 'a launch and a Copilot interaction'; Entry = @{ AppLaunches = 3; AppsDistinct = 1; CopilotInteractions = 12 }; Use = '3 Power Apps launches observed in the last 90 days'; Item = '12 Copilot interactions observed in the last 90 days' }
                @{ Arm = $armName; Name = 'a launch and an agent authoring event'; Entry = @{ AppLaunches = 3; AppsDistinct = 1; AgentAuthoringEvents = 1 }; Use = '3 Power Apps launches observed in the last 90 days'; Item = '1 agent authoring event observed in the last 90 days' }
                @{ Arm = $armName; Name = 'a flow authoring event and an agent authoring event'; Entry = @{ FlowAuthoringEvents = 2; AgentAuthoringEvents = 1 }; Use = '2 flow authoring events observed in the last 90 days'; Item = '1 agent authoring event observed in the last 90 days' }
                @{ Arm = $armName; Name = 'all five counts (the Studio agent interactions among them are HELD since 2026-10-25 and are not named)'; Entry = @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 12 }; Use = '3 Power Apps launches and 2 flow authoring events observed in the last 90 days'; Item = '1 agent authoring event and 12 Copilot interactions observed in the last 90 days' }
            }
        ) {
            $master = @(Get-T4Cards -File '125-GuestReview.ps1' -Seat (New-T4GuestSeat $Arm) -Tenant (New-T4Tenant -NoAudit))
            $master.Count | Should -Be 1 -Because 'non-vacuity: master writes the one GUEST_REVIEW card'
            (Get-T4Occurrences $master[0].Text $script:t4Anchor) | Should -Be 1 -Because 'non-vacuity: the anchor the activity sentence follows is in master''s card once'
            (Get-T4Occurrences $master[0].Text $script:t4Unread) | Should -Be 1 -Because 'non-vacuity: master''s card carries today''s Power Platform note once'
            $master[0].Text | Should -Not -BeLike '*audit log*' -Because 'non-vacuity: master''s card names no audit log'

            $seat = New-T4GuestSeat $Arm
            $tenant = New-T4Tenant -Entry $Entry -Confirmed $script:t4All3
            $cards = @(Get-T4Cards -File '125-GuestReview.ps1' -Seat $seat -Tenant $tenant)
            $cards.Count | Should -Be 1
            if ($Entry.ContainsKey('AgentInteractions')) { Assert-CiInt $seat.PpAgentInteractions 4 'PpAgentInteractions (non-vacuity: the held count is on the context, retention is not eligibility)' }
            (Get-AuditLogUseItem -Ctx $seat -Tenant $tenant -Families @('copilot')) | Should -BeExactly $Item -Because 'non-vacuity: the scoped phrase is the one the card is expected to carry'
            (Get-PowerPlatformUseClause -Ctx $seat -Tenant $tenant -Families @('powerapps', 'flow') -Subject guest).Use | Should -BeExactly $Use -Because 'non-vacuity: the note names exactly this use'
            $activity = "This guest holds $($seat.LicenseFriendly) and shows activity in the period -- review what that access is used for before treating the license as removable. "
            $sentence = "The audit log shows $Item by this guest. "
            $note = "Note: the audit log shows $Use by this guest -- verify which license supports that use before changing the guest's assigned licenses."
            $expected = $master[0].Text.Replace($script:t4Unread, $note).Replace($script:t4Anchor, $script:t4Anchor + $activity + $sentence)
            $cards[0].Text | Should -BeExactly $expected -Because "$Arm card: master's card with the Positive note, the activity sentence and the copilot-family sentence right after it"
            (Get-T4Occurrences $cards[0].Text $Use) | Should -Be 1 -Because 'the launch (and the flow event) is named once, by the note'
            (Get-T4Occurrences $cards[0].Text $Item) | Should -Be 1 -Because 'the copilot family''s counts are named once, by the sentence'
            (Get-T4Occurrences $cards[0].Text 'Power Apps launch') | Should -Be $(if ($Use -like '*Power Apps launch*') { 1 } else { 0 }) -Because 'a launch is never named twice: -Families @(''copilot'') leaves it out of the sentence'
            $cards[0].Confidence | Should -BeExactly 'Review'
            Assert-T4SameMoney $cards[0] $master[0] "$Arm card, $Name"
            $cards[0].Tier | Should -Be 1 -Because 'a Tier-1 card is never zeroed in place'
        }

        It '<Arm>: the unconfirmed twin (every count stamped, nothing confirmed) is master''s card byte for byte, and the twin whose copilot family alone is confirmed names the copilot counts and NEVER the stamped launch' -ForEach @(@{ Arm = 'nodep' }, @{ Arm = 'nodepSuite' }) {
            $entry = @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 12 }
            $master = @(Get-T4Cards -File '125-GuestReview.ps1' -Seat (New-T4GuestSeat $Arm) -Tenant (New-T4Tenant -NoAudit))
            $master.Count | Should -Be 1

            $twinSeat = New-T4GuestSeat $Arm
            $twinTenant = New-T4Tenant -Entry $entry -Confirmed @()
            $twin = @(Get-T4Cards -File '125-GuestReview.ps1' -Seat $twinSeat -Tenant $twinTenant)
            Assert-CiInt $twinSeat.PpAppLaunches 3 'PpAppLaunches (stamped on the unconfirmed twin)'
            Assert-CiInt $twinSeat.CopilotInteractions 12 'CopilotInteractions (stamped on the unconfirmed twin)'
            $twin.Count | Should -Be 1
            $twin[0].Text | Should -BeExactly $master[0].Text -Because 'nothing is confirmed: the card is master''s, with no audit log named'
            Assert-T4SameMoney $twin[0] $master[0] 'the unconfirmed twin' -WithConfidence

            $aloneSeat = New-T4GuestSeat $Arm
            $alone = @(Get-T4Cards -File '125-GuestReview.ps1' -Seat $aloneSeat -Tenant (New-T4Tenant -Entry $entry -Confirmed @('copilot')))
            $alone.Count | Should -Be 1
            $activity = "This guest holds $((New-T4GuestSeat $Arm).LicenseFriendly) and shows activity in the period -- review what that access is used for before treating the license as removable. "
            $sentence = 'The audit log shows 1 agent authoring event and 12 Copilot interactions observed in the last 90 days by this guest. '
            Assert-CiInt $aloneSeat.PpAgentInteractions 4 'PpAgentInteractions (non-vacuity: the held count is on the context of the copilot-only twin, retention is not eligibility)'
            $alone[0].Text | Should -BeExactly $master[0].Text.Replace($script:t4Anchor, $script:t4Anchor + $activity + $sentence) -Because 'the copilot family alone is confirmed: today''s note, and the eligible copilot counts named once; the stamped launch and flow event are nobody''s evidence, and the Copilot Studio agent interactions (4) are HELD since 2026-10-25'
            $alone[0].Text | Should -Not -BeLike '*Power Apps launch*'
            $alone[0].Text | Should -Not -BeLike '*flow authoring*'
        }

        # 2026-10-25, the Studio hold: a launch beside Copilot Studio agent interactions is the launch alone for this card -- the held count names nothing, so the copilot family has nothing to say.
        It '<Arm>, <Name>: with no eligible copilot-family count the card writes the Positive note and NO audit sentence of its own (the scoped item is empty)' -ForEach @(
            foreach ($armName in @('nodep', 'nodepSuite')) {
                @{ Arm = $armName; Name = 'a launch alone'; Entry = @{ AppLaunches = 3; AppsDistinct = 1 } }
                @{ Arm = $armName; Name = 'a launch beside Copilot Studio agent interactions (HELD since 2026-10-25: nothing of the copilot family to name)'; Entry = @{ AppLaunches = 3; AppsDistinct = 1; AgentInteractions = 4 } }
            }
        ) {
            $master = @(Get-T4Cards -File '125-GuestReview.ps1' -Seat (New-T4GuestSeat $Arm) -Tenant (New-T4Tenant -NoAudit))
            $seat = New-T4GuestSeat $Arm
            $tenant = New-T4Tenant -Entry $Entry -Confirmed $script:t4All3
            $cards = @(Get-T4Cards -File '125-GuestReview.ps1' -Seat $seat -Tenant $tenant)
            if ($Entry.ContainsKey('AgentInteractions')) { Assert-CiInt $seat.PpAgentInteractions 4 'PpAgentInteractions (non-vacuity: the held count is on the context, retention is not eligibility)' }
            (Get-AuditLogUseItem -Ctx $seat -Tenant $tenant -Families @('copilot')) | Should -BeExactly '' -Because 'non-vacuity: the copilot family has nothing to name'
            $activity = "This guest holds $($seat.LicenseFriendly) and shows activity in the period -- review what that access is used for before treating the license as removable. "
            $note = "Note: the audit log shows 3 Power Apps launches observed in the last 90 days by this guest -- verify which license supports that use before changing the guest's assigned licenses."
            $cards.Count | Should -Be 1
            $cards[0].Text | Should -BeExactly $master[0].Text.Replace($script:t4Unread, $note).Replace($script:t4Anchor, $script:t4Anchor + $activity)
            (Get-T4Occurrences $cards[0].Text 'The audit log shows') | Should -Be 0 -Because 'only the note says "the audit log shows" (lower case), and no sentence of its own does'
            Assert-T4SameMoney $cards[0] $master[0] "$Arm card, $Name"
        }

        It 'each phrase is worded over its OWN family''s read: the launch whole, the copilot counts from a partial read (a mixed tenant), and the other way round' {
            $entry = @{ AppLaunches = 3; AppsDistinct = 1; CopilotInteractions = 12 }
            $partialCopilot = New-CiMixedTenant -Copilot @{ Complete = $false; DaysRead = 63 } -Others @{} -Entry $entry -TenantArgs @{ Confirmed = $script:t4All3 }
            $tenantA = New-T4Tenant -NoAudit
            foreach ($key in $partialCopilot.Keys) { $tenantA[$key] = $partialCopilot[$key] }
            $seatA = New-T4GuestSeat 'nodep'
            $cardsA = @(Get-T4Cards -File '125-GuestReview.ps1' -Seat $seatA -Tenant $tenantA)
            $cardsA.Count | Should -Be 1
            $cardsA[0].Text | Should -BeLike '*Note: the audit log shows 3 Power Apps launches observed in the last 90 days by this guest -- verify*' -Because 'powerapps was read whole: the note''s window is the plain one'
            $cardsA[0].Text | Should -BeLike '*The audit log shows 12 Copilot interactions observed in the collected portions of the last 90 days by this guest. *' -Because 'the copilot family was cut short: its sentence says so, whatever the other families read'

            $partialOthers = New-CiMixedTenant -Copilot @{} -Others @{ Complete = $false; DaysRead = 63 } -Entry $entry -TenantArgs @{ Confirmed = $script:t4All3 }
            $tenantB = New-T4Tenant -NoAudit
            foreach ($key in $partialOthers.Keys) { $tenantB[$key] = $partialOthers[$key] }
            $cardsB = @(Get-T4Cards -File '125-GuestReview.ps1' -Seat (New-T4GuestSeat 'nodep') -Tenant $tenantB)
            $cardsB.Count | Should -Be 1
            $cardsB[0].Text | Should -BeLike '*Note: the audit log shows 3 Power Apps launches observed in the collected portions of the last 90 days by this guest -- verify*'
            $cardsB[0].Text | Should -BeLike '*The audit log shows 12 Copilot interactions observed in the last 90 days by this guest. *' -Because 'the copilot family was read whole: its sentence is the plain one'
        }
    }

    Context '095 -- the INACTIVE_ADDON card names what the confirmed log shows as a sentence of its own right after the activity note, at every site that carries it, and moves no figure' {
        BeforeAll {
            $script:t4AllFive = @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 12; CopilotDaysActive = 5; CopilotDaysVerified = $true }
            # The log holds five counts; the Copilot Studio agent interactions (4) are HELD since 2026-10-25, so the item names the other four, worded once.
            $script:t4AllFiveItem = '3 Power Apps launches, 2 flow authoring events, 1 agent authoring event and 12 Copilot interactions observed in the last 90 days'
            # The add-on a seat's card is about: the card whose FlaggedSkus names it (095 writes one card per idle add-on).
            function script:Select-T4AddOnCard {
                param($Cards, [string]$Sku)
                $matched = @($Cards | Where-Object { @($_.Metadata['FlaggedSkus']) -contains $Sku })
                $matched.Count | Should -Be 1 -Because "095 writes exactly one card for $Sku"
                return $matched[0]
            }
        }

        # 095 carries the audit sentence at seventeen sites: thirteen booking or hedge sites and, since the per-window grace rule, four deferred cards (the Teams Premium organiser arm, Audio
        # Conferencing, the Visio/Project activation arm and the generic arm). The rows below are twelve of the thirteen, reachable with the catalogue's real add-ons; the thirteenth (the generic
        # fall-through of the foot of the loop) holds no real SKU today. The four deferred sites are pinned in tests/LicenseGrace.Tests.ps1 (the audit sentence right after the activity note
        # on each deferred card), and the source pin of tests/AuditLogKeepSignals.Tests.ps1 reads all seventeen. Each seat is active elsewhere (120 emails, 45 Teams actions) so every card
        # carries the activity note the audit sentence follows; the Teams Premium seat that must stay organiser-silent has no Teams actions.
        It '<Arm> (<Marker>): the confirmed log''s item is ONE sentence right after the activity note and nothing else of the card moves; the unconfirmed twin is master''s card byte for byte' -ForEach @(
            @{ Arm = 'tp-silent'; Sku = 'Microsoft_Teams_Premium'; Skus = @('SPE_E3', 'Microsoft_Teams_Premium'); Set = @{ TeamsMeetingsOrganized = 0; TeamsTotal = 0; EmailTotal = 120 }; With = @(); Without = @(); Extra = @{}; Marker = 'Premium features are organizer-driven.' }
            @{ Arm = 'tp-attendee'; Sku = 'Microsoft_Teams_Premium'; Skus = @('SPE_E3', 'Microsoft_Teams_Premium'); Set = @{ TeamsMeetingsOrganized = 2; TeamsTotal = 8; EmailTotal = 120 }; With = @(); Without = @(); Extra = @{}; Marker = 'Attendee-level usage cannot be confirmed' }
            @{ Arm = 'audio-authoritative'; Sku = 'MCOMEETADV'; Skus = @('STANDARDPACK', 'MCOMEETADV'); Set = @{ EmailTotal = 120; TeamsTotal = 45 }; With = @('PstnData'); Without = @()
               Extra = @{ PstnCallProfile = @{ 'testuser@contoso.com' = @{ Total = 0; Conference = 0 } }; PstnDirectRoutingLoaded = $true }; Marker = 'records no Audio Conferencing dial-in' }
            @{ Arm = 'audio-unmeasured'; Sku = 'MCOMEETADV'; Skus = @('STANDARDPACK', 'MCOMEETADV'); Set = @{ TeamsCalls = 0; EmailTotal = 120 }; With = @(); Without = @(); Extra = @{}; Marker = 'Authoritative PSTN dial-in data was not available' }
            @{ Arm = 'visio-downgrade'; Sku = 'VISIOCLIENT'; Skus = @('SPE_E3', 'VISIOCLIENT'); Set = @{ EmailTotal = 120; TeamsTotal = 45 }; With = @(); Without = @(); Extra = @{}; Marker = 'Option 1: downgrade to Visio Plan 1' }
            @{ Arm = 'project-downgrade'; Sku = 'PROJECTPROFESSIONAL'; Skus = @('SPE_E3', 'PROJECTPROFESSIONAL'); Set = @{ EmailTotal = 120; TeamsTotal = 45 }; With = @(); Without = @(); Extra = @{}; Marker = 'which keeps basic web-based task updates but drops full Project Online access' }
            @{ Arm = 'visio-holds-its-downgrade'; Sku = 'VISIOCLIENT'; Skus = @('SPE_E3', 'VISIOCLIENT', 'VISIOONLINE_PLAN1'); Set = @{ EmailTotal = 120; TeamsTotal = 45 }; With = @(); Without = @(); Extra = @{}; Marker = 'The user already holds' }
            @{ Arm = 'visio-activations-unavailable'; Sku = 'VISIOCLIENT'; Skus = @('SPE_E3', 'VISIOCLIENT'); Set = @{ EmailTotal = 120; TeamsTotal = 45 }; With = @(); Without = @('ActivationsData'); Extra = @{}; Marker = 'the activations report was unavailable for this run' }
            @{ Arm = 'powerbi'; Sku = 'POWER_BI_PRO'; Skus = @('SPE_E3', 'POWER_BI_PRO'); Set = @{ UsesDesktop = $false; UsesWeb = $false; UsesMobile = $false; SPTotal = 0; EmailTotal = 120; TeamsTotal = 45 }; With = @(); Without = @(); Extra = @{}; Marker = 'Power BI Service usage is not captured' }
            @{ Arm = 'visio-web'; Sku = 'VISIOONLINE_PLAN1'; Skus = @('SPE_E3', 'VISIOONLINE_PLAN1'); Set = @{ UsesDesktop = $false; UsesWeb = $false; UsesMobile = $false; SPTotal = 0; EmailTotal = 120; TeamsTotal = 45 }; With = @(); Without = @(); Extra = @{}; Marker = 'Visio web app usage is not captured' }
            @{ Arm = 'project-web'; Sku = 'PROJECTESSENTIALS'; Skus = @('SPE_E3', 'PROJECTESSENTIALS'); Set = @{ UsesDesktop = $false; UsesWeb = $false; UsesMobile = $false; SPTotal = 0; EmailTotal = 120; TeamsTotal = 45 }; With = @(); Without = @(); Extra = @{}; Marker = 'Project Online web app usage is not captured' }
            @{ Arm = 'planner-web'; Sku = 'PROJECT_P1'; Skus = @('SPE_E3', 'PROJECT_P1'); Set = @{ UsesDesktop = $false; UsesWeb = $false; UsesMobile = $false; SPTotal = 0; EmailTotal = 120; TeamsTotal = 45 }; With = @(); Without = @(); Extra = @{}; Marker = 'Planner and Project web app usage is not captured' }
        ) {
            $masterCards = @(Get-T4Cards -File '095-Shelfware.ps1' -Seat (New-T4Seat -Skus $Skus -Set $Set) -Tenant (New-T4Tenant -NoAudit -With $With -Without $Without -Extra $Extra))
            $master = Select-T4AddOnCard $masterCards $Sku
            $master.Text | Should -BeLike "*$Marker*" -Because 'non-vacuity: the seat reached the arm this row names'
            $activeNote = [regex]::Match($master.Text, ' User is active elsewhere: [^.]*\.')
            $activeNote.Success | Should -BeTrue -Because 'non-vacuity: master''s card carries the activity note the audit sentence follows'
            (Get-T4Occurrences $master.Text $activeNote.Value) | Should -Be 1
            $master.Text | Should -Not -BeLike '*audit log*' -Because 'non-vacuity: master''s card names no audit log'

            $seat = New-T4Seat -Skus $Skus -Set $Set
            $tenant = New-T4Tenant -Entry $script:t4AllFive -Confirmed $script:t4All3 -With $With -Without $Without -Extra $Extra
            $cards = @(Get-T4Cards -File '095-Shelfware.ps1' -Seat $seat -Tenant $tenant)
            $card = Select-T4AddOnCard $cards $Sku
            Assert-CiInt $seat.PpAgentInteractions 4 'PpAgentInteractions (non-vacuity: the held count is on the context, retention is not eligibility)'
            (Get-AuditLogUseItem -Ctx $seat -Tenant $tenant) | Should -BeExactly $script:t4AllFiveItem -Because 'non-vacuity: the log holds five counts and the item names the four eligible ones (the Copilot Studio agent interactions are HELD since 2026-10-25), worded once'
            $sentence = " The audit log shows $($script:t4AllFiveItem)."
            $card.Text | Should -BeExactly $master.Text.Replace($activeNote.Value, $activeNote.Value + $sentence) -Because "$Arm : master's card with the audit sentence right after the activity note and nowhere else"
            (Get-T4Occurrences $card.Text $script:t4AllFiveItem) | Should -Be 1
            Assert-T4SameMoney $card $master "$Arm card" -WithConfidence

            # the unconfirmed twin: the same counts stamped, nothing confirmed
            $twinSeat = New-T4Seat -Skus $Skus -Set $Set
            $twinCards = @(Get-T4Cards -File '095-Shelfware.ps1' -Seat $twinSeat -Tenant (New-T4Tenant -Entry $script:t4AllFive -Confirmed @() -With $With -Without $Without -Extra $Extra))
            Assert-CiInt $twinSeat.PpAppLaunches 3 'PpAppLaunches (stamped on the unconfirmed twin)'
            $twin = Select-T4AddOnCard $twinCards $Sku
            $twin.Text | Should -BeExactly $master.Text -Because "$Arm : nothing confirmed, so master's card byte for byte"
            Assert-T4SameMoney $twin $master "$Arm unconfirmed twin" -WithConfidence
        }

        It 'the sentence is worded as every card words the item: a launch alone, from a partial read (the partial window), and a log that shows nothing writes no sentence at all' {
            $master = Select-T4AddOnCard @(Get-T4Cards -File '095-Shelfware.ps1' -Seat (New-T4Seat -Skus @('SPE_E3', 'VISIOCLIENT') -Set @{ EmailTotal = 120 }) -Tenant (New-T4Tenant -NoAudit)) 'VISIOCLIENT'
            $activeNote = [regex]::Match($master.Text, ' User is active elsewhere: [^.]*\.').Value
            $activeNote | Should -Be ' User is active elsewhere: 120 emails.'

            $partial = Select-T4AddOnCard @(Get-T4Cards -File '095-Shelfware.ps1' -Seat (New-T4Seat -Skus @('SPE_E3', 'VISIOCLIENT') -Set @{ EmailTotal = 120 }) -Tenant (New-T4Tenant -Entry @{ AppLaunches = 3; AppsDistinct = 1 } -Confirmed $script:t4All3 -TenantArgs @{ Complete = $false; DaysRead = 63 })) 'VISIOCLIENT'
            $partial.Text | Should -BeExactly $master.Text.Replace($activeNote, "$activeNote The audit log shows 3 Power Apps launches observed in the collected portions of the last 90 days.")

            # confirmed, loaded, but the entry holds no positive count: the item is empty and the card is master's
            $quiet = Select-T4AddOnCard @(Get-T4Cards -File '095-Shelfware.ps1' -Seat (New-T4Seat -Skus @('SPE_E3', 'VISIOCLIENT') -Set @{ EmailTotal = 120 }) -Tenant (New-T4Tenant -Entry @{} -Confirmed $script:t4All3)) 'VISIOCLIENT'
            $quiet.Text | Should -BeExactly $master.Text -Because 'a quiet log has nothing to name: no empty sentence'
            $quiet.Text | Should -Not -BeLike '*The audit log shows*'
        }

        It 'a seat with NO activity note still gets the sentence (it follows where the note would stand), and the card''s closing money sentence stays last' {
            $master = Select-T4AddOnCard @(Get-T4Cards -File '095-Shelfware.ps1' -Seat (New-T4Seat -Skus @('SPE_E3', 'POWER_BI_PRO') -Set @{ UsesDesktop = $false; UsesWeb = $false; UsesMobile = $false; SPTotal = 0 }) -Tenant (New-T4Tenant -NoAudit)) 'POWER_BI_PRO'
            $master.Text | Should -Not -BeLike '*User is active elsewhere*' -Because 'non-vacuity: this seat has no activity to name'
            $hit = Select-T4AddOnCard @(Get-T4Cards -File '095-Shelfware.ps1' -Seat (New-T4Seat -Skus @('SPE_E3', 'POWER_BI_PRO') -Set @{ UsesDesktop = $false; UsesWeb = $false; UsesMobile = $false; SPTotal = 0 }) -Tenant (New-T4Tenant -Entry @{ AppLaunches = 3; AppsDistinct = 1 } -Confirmed $script:t4All3)) 'POWER_BI_PRO'
            $money = ([regex]::Match($master.Text, ' Annual cost: [^ ]+\.$')).Value
            $money | Should -Not -BeNullOrEmpty -Because 'non-vacuity: master''s card ends in its money sentence'
            $hit.Text | Should -BeExactly $master.Text.Replace($money, " The audit log shows 3 Power Apps launches observed in the last 90 days.$money")
            $hit.Text.EndsWith($money, [StringComparison]::Ordinal) | Should -BeTrue -Because 'the sentence goes BEFORE the money sentence, which the dashboard lifts into the euro badge only from the end of the body'
            Assert-T4SameMoney $hit $master 'the Power BI card with no activity note' -WithConfidence
        }
    }
}

Describe 'Task 4 -- D1: a confirmed agent AUTHORING event keeps the seat off Microsoft 365 F1 while the source''s Copilot Studio for Teams plan is live -- 080 and 081 fall back to the F3 target as on a launch, 265 books nothing (the real Evaluate on F1-fit seats, the seat stamped by the real stamper)' {
    BeforeAll {
        $script:t4fSku = Initialize-SkuData -ScriptRoot $script:ciRoot -WarningAction SilentlyContinue
        $script:t4fAll3 = @('powerapps', 'flow', 'copilot')
        $script:t4fAuthoring = @{ AgentAuthoringEvents = 1 }
        $script:t4fLaunch = @{ AppLaunches = 3; AppsDistinct = 1 }
        $script:t4fBoth = @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentAuthoringEvents = 1 }
        # The same entries with agent and Copilot CHAT counts beside them (fix round, 2026-10-24): chat never blocks F1 (owner 2026-10-23), so no sentence about F1 may name it.
        $script:t4fAuthoringChat = @{ AgentAuthoringEvents = 1; AgentInteractions = 4; CopilotInteractions = 12; CopilotDaysActive = 5; CopilotDaysVerified = $true }
        $script:t4fBothChat = @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentAuthoringEvents = 1; AgentInteractions = 4; CopilotInteractions = 12; CopilotDaysActive = 5; CopilotDaysVerified = $true }

        # The seat 080, 081 and 265 offer Microsoft 365 F1 to (the grid's f1Fit shape): the web apps alone, no mail, no OneDrive, no SharePoint, a mailbox under 5 MB, and the Exchange and OneDrive
        # report rows present (the F1 gate of all three wants all of it).
        function script:New-T4FSeat {
            param([string[]]$Skus, [hashtable]$Set = @{})
            # A Windows VDA license (no list price) keeps the Azure Virtual Desktop rights, so card 265's other guards stay the subject here (finding 17).
            if (-not $Set['HasCpcEnterprise'] -and @($Skus | Where-Object { $_ -in 'SPE_F1', 'Microsoft_365_F3_EEA_(no_Teams)' }).Count -gt 0) { $Skus = @($Skus) + 'E3_VDA_only' }
            $seat = [UserContext]::new()
            $seat.HoldEvidenceState = 'Affirmative'; $seat.HoldEvidenceKinds = [string[]]@('LitigationHold')   # a set hold flag means a measured litigation hold
            $seat.UPN = $script:ciUpn
            $seat.IsLicensed = $true
            $seat.IsAccountEnabled = $true
            [decimal]$monthly = 0
            $seat.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($held in $Skus) {
                foreach ($token in (@($held) + @(@($script:t4fSku.SuiteIncludes[$held]) | Where-Object { $_ }))) { [void]$seat.EffectiveSkuSet.Add($token) }
                $monthly += [decimal](Get-SkuMonthlyPrice $held)
            }
            $seat.SkuList = [string[]]$Skus
            $seat.MonthlyCost = [math]::Round($monthly, 2)
            $seat.AnnualCost = [math]::Round($monthly * 12, 2)
            $seat.LicenseFriendly = ($Skus -join '+')
            $seat.SignInDataLoaded = $true
            $seat.LastSignIn = '2025-03-01'
            $seat.DaysSinceSignIn = 15
            $seat.CaPolicies = ''
            $seat.RiskPolicies = ''
            $seat.MdoPolicyCoverage = ''
            $seat.ForwardingTarget = ''
            $seat.MailboxType = 'UserMailbox'
            $seat.MailboxLocation = 'Cloud'
            $seat.MailboxSizeMB = 1
            $seat.HasExchangeEntitlement = $true
            $seat.ActiveUser = [pscustomobject]@{ 'User Principal Name' = $script:ciUpn }
            $seat.MissingDataSources = [string[]]@()
            $seat.CopilotUsage = [pscustomobject]@{ 'Report Refresh Date' = '2026-10-16'; 'Report Period' = '90'; 'Last Activity Date' = '' }
            $seat.UsesWeb = $true
            $seat.M365App = [pscustomobject]@{ 'User Principal Name' = $script:ciUpn }
            $seat.HasAnyActivity = $true
            $seat.EmailTotal = 0
            $seat.EmailRead = 0
            $seat.ODTotal = 0
            $seat.SPTotal = 0
            # Card 265 reads a measured zero and the stored mail size before it moves a mailbox to F1 (owner, 2026-12-14).
            $seat.Email = [pscustomobject]@{ 'User Principal Name' = $script:ciUpn; 'Send Count' = '0'; 'Receive Count' = '0'; 'Read Count' = '0' }
            $seat.Mailbox = [pscustomobject]@{ 'User Principal Name' = $script:ciUpn; 'Storage Used (Byte)' = '1048576' }
            $seat.OneDrive = [pscustomobject]@{ 'User Principal Name' = $script:ciUpn }
            foreach ($name in $Set.Keys) { $seat.$name = $Set[$name] }
            return $seat
        }

        # The tenant the three scenarios read. -NoAudit: a tenant as it was before the collector (master's seat). -Entry / -Confirmed / -OffMap / -TenantArgs go to New-CiTenant (the default
        # confirmation is the copilot family alone: the Power Platform clause the F1 cards also read is then Unread and every F1 card is master's card word for word, which is what lets the
        # controls compare byte for byte); -ExoUnverified is 081's and 080's unverified-hold arm, -AppsUnmeasured 081's hedge arm.
        function script:New-T4FTenant {
            param([hashtable]$Entry = $null, $Confirmed = @('copilot'), [hashtable]$OffMap = $null, [switch]$NoAudit, [switch]$ExoUnverified, [switch]$AppsUnmeasured, [hashtable]$TenantArgs = @{})
            $available = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            if ($AppsUnmeasured) { $available = @($available | Where-Object { $_ -ne 'M365AppUsageData' }) }
            $base = @{
                AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:t4fSku; AvailableData = $available; ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
                UserDisabledPlansMap = @{ $script:ciUpn = @() }; Lookups = @{ Activations = @{} }; ExoConnected = (-not $ExoUnverified)
                # A complete, empty DLP read, also on the -NoAudit tenant: without one the Frontline move is held (audit finding 37).
                ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            }
            if (-not $ExoUnverified) { $base['ExoDataPopulated'] = $true }
            if ($null -eq $OffMap) { $base['UserLicenseOffTokensMap'] = @{} }
            if ($NoAudit) { return $base }
            return (New-CiTenant -Entry $Entry -Confirmed $Confirmed -OffMap $OffMap -Extra $base @TenantArgs)
        }

        # One real run of one scenario file on one seat: the seat is stamped by the real stamper, Cards holds the cards the Evaluate wrote ($null is no card), Card the first.
        function script:Get-T4FRun {
            param([Parameter(Mandatory)] [string]$File, [Parameter(Mandatory)] [string[]]$Skus, [Parameter(Mandatory)] [hashtable]$Tenant, [hashtable]$Set = @{})
            $seat = New-T4FSeat -Skus $Skus -Set $Set
            Set-AuditLogContextFields -Ctx $seat -Upn $script:ciUpn -Tenant $Tenant
            $cards = @(Invoke-CiScenario -ScenarioFile $File -Ctx $seat -Tenant $Tenant | Where-Object { $null -ne $_ })
            $first = $null
            if ($cards.Count -gt 0) { $first = $cards[0] }
            return [pscustomobject]@{ Seat = $seat; Tenant = $Tenant; Cards = $cards; Card = $first }
        }
        function script:Get-T4FStamp {
            param($Rec)
            if ($Rec.Metadata.ContainsKey('FlaggedSkus')) { return (@($Rec.Metadata['FlaggedSkus']) -join ',') }
            return ''
        }
        # Two cards are the same card: the text byte for byte, the figure, the tier, the confidence and the stamp.
        function script:Assert-T4FSame {
            param($Actual, $Expected, [string]$What)
            $Actual | Should -Not -BeNullOrEmpty -Because "$What : a card was written"
            $Actual.Text | Should -BeExactly $Expected.Text -Because "$What : the text, byte for byte"
            $Actual.Savings | Should -BeOfType ([decimal]) -Because $What
            $Actual.Savings | Should -Be $Expected.Savings -Because "$What : the figure"
            $Actual.Tier | Should -Be $Expected.Tier -Because "$What : the tier"
            $Actual.Confidence | Should -BeExactly $Expected.Confidence -Because "$What : the confidence"
            (Get-T4FStamp $Actual) | Should -BeExactly (Get-T4FStamp $Expected) -Because "$What : the stamp"
        }
        function script:Get-T4FFigure {
            param([string]$Source, [string]$Target)
            return [math]::Round(([decimal](Get-SkuMonthlyPrice $Source) - [decimal](Get-SkuMonthlyPrice $Target)) * 12, 2)
        }
        function script:Format-T4FMoney {
            param([decimal]$Figure)
            return "$([char]0x20AC)$($Figure.ToString('N2', [cultureinfo]::InvariantCulture))"
        }
        # The row Build-UserRow writes for the cards one scenario file writes on a seat (the downstream surface: the savings column the headline sums).
        function script:Get-T4FRow {
            param([Parameter(Mandatory)] [string]$File, [Parameter(Mandatory)] [string[]]$Skus, [Parameter(Mandatory)] [hashtable]$Tenant)
            $seat = New-T4FSeat -Skus $Skus
            Set-AuditLogContextFields -Ctx $seat -Upn $script:ciUpn -Tenant $Tenant
            Reset-ScenarioErrorTotal
            $recs = @(Invoke-Scenarios -Scenarios @(Get-CiScenarioDefinition -ScenarioFile $File) -Context $seat -TenantContext $Tenant)
            (Get-ScenarioErrorTotal) | Should -Be 0 -Because 'an error inside an Evaluate block is swallowed as a skipped scenario'
            return (Build-UserRow -Context $seat -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData @{})
        }
    }

    Context '265 -- a confirmed authoring event leaves nothing to fall back to (F1 is the only target): Savings 0 at Review, Tier 2, no stamp, the figure in the comparison voice, in the plan''s two forms' {
        BeforeAll {
            $script:t4fBooking = 'Potential annual savings: '
            # The two closing forms the plan words exactly. Each sentence stands alone (the dashboard turns every sentence into a bullet; the one-sentence form measured 41 words).
            function script:Get-T4FAuthoringClosing {
                param([string]$Item, [string]$Money)
                return "The audit log shows $Item, and F1 includes no Copilot Studio for Teams. The downgrade would otherwise save about $Money/yr -- shown for comparison only and not booked here while the account's agent authoring stands."
            }
            function script:Get-T4FBothClosing {
                param([string]$Item, [string]$Money)
                return "The audit log shows $Item. F1 includes no Power Apps or Power Automate for Microsoft 365 and no Copilot Studio for Teams. The downgrade would otherwise save about $Money/yr -- shown for comparison only and not booked here while the account's Power Platform and agent authoring activity stands."
            }
        }

        It '<Sku>: authoring alone (the copilot family confirmed) books nothing -- Savings 0, Review, Tier 2, no stamp -- and the card is master''s card with its money sentence replaced by the authoring sentence and the comparison sentence' -ForEach @(
            @{ Sku = 'SPE_F1'; Name = 'Microsoft 365 F3' }
            @{ Sku = 'DESKLESSPACK'; Name = 'Office 365 F3' }
        ) {
            $figure = Get-T4FFigure $Sku 'M365_F1'
            $money = Format-T4FMoney $figure
            $master = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -NoAudit)
            $master.Card.Savings | Should -Be $figure -Because 'non-vacuity: master books the F3 to F1 delta for this seat'
            $master.Card.Confidence | Should -BeExactly 'Medium'
            $master.Card.Text.EndsWith("$($script:t4fBooking)$money", [StringComparison]::Ordinal) | Should -BeTrue -Because 'non-vacuity: master''s card ends in the booking voice'
            $master.Card.Metadata.Count | Should -Be 0 -Because 'non-vacuity: 265 stamps nothing'

            $hit = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring)
            Assert-CiInt $hit.Seat.PpAgentAuthoringEvents 1 'PpAgentAuthoringEvents'
            (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $hit.Seat -Tenant $hit.Tenant -SourceSku $Sku) | Should -BeTrue -Because 'non-vacuity: the reader blocks this seat'
            (Get-PowerPlatformUseClause -Ctx $hit.Seat -Tenant $hit.Tenant -Families @('powerapps', 'flow')).State | Should -BeExactly 'Unread' -Because 'non-vacuity: only the copilot family is confirmed, so the note keeps today''s wording'
            $hit.Cards.Count | Should -Be 1
            $card = $hit.Card
            $card.Savings | Should -BeOfType ([decimal])
            $card.Savings | Should -Be 0
            $card.Confidence | Should -BeExactly 'Review'
            $card.Tier | Should -Be 2
            $closing = Get-T4FAuthoringClosing '1 agent authoring event observed in the last 90 days' $money
            $card.Text | Should -BeExactly $master.Card.Text.Replace("$($script:t4fBooking)$money", $closing) -Because 'the card is master''s card except for its closing money sentence'
            $card.Text.EndsWith($closing, [StringComparison]::Ordinal) | Should -BeTrue
            $card.Text | Should -Not -BeLike '*Potential annual savings:*' -Because 'the booking voice at Savings 0 would be chipped into a euro badge on a EUR-0 card'
            $card.Text | Should -Not -BeLike '*No activity detected*'
            $card.Metadata.Count | Should -Be 0 -Because 'a zeroed card claims nothing (PR #182): the blocked card carries no stamp either'
        }

        It '<Sku>: a seat that also holds agent and Copilot CHAT counts -- chat never blocks F1 (owner 2026-10-23), so the closing names the authoring event ONLY, alone and beside a launch and a flow event (fix round)' -ForEach @(
            @{ Sku = 'SPE_F1' }
            @{ Sku = 'DESKLESSPACK' }
        ) {
            $figure = Get-T4FFigure $Sku 'M365_F1'
            $money = Format-T4FMoney $figure
            $master = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -NoAudit)
            $booking = "$($script:t4fBooking)$money"

            # authoring alone, the copilot family confirmed alone (the Power Platform note keeps today's wording, so master's card is the oracle of everything but the closing sentence)
            $alone = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fAuthoringChat)
            Assert-CiInt $alone.Seat.PpAgentAuthoringEvents 1 'PpAgentAuthoringEvents'
            Assert-CiInt $alone.Seat.PpAgentInteractions 4 'PpAgentInteractions (non-vacuity: the chat counts are on the seat)'
            Assert-CiInt $alone.Seat.CopilotInteractions 12 'CopilotInteractions (non-vacuity: the chat counts are on the seat)'
            (Get-AuditLogUseItem -Ctx $alone.Seat -Tenant $alone.Tenant -Families @('copilot')) | Should -BeExactly '1 agent authoring event and 12 Copilot interactions observed in the last 90 days' -Because 'non-vacuity: the copilot family WOULD name the Copilot chat count, which is the sentence this card must not write (the Studio agent chat count is HELD since 2026-10-25 and no phrase names it)'
            (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $alone.Seat -Tenant $alone.Tenant -SourceSku $Sku) | Should -BeTrue -Because 'non-vacuity: the authoring event blocks F1 on this seat'
            $alone.Cards.Count | Should -Be 1
            $alone.Card.Text | Should -BeExactly $master.Card.Text.Replace($booking, (Get-T4FAuthoringClosing '1 agent authoring event observed in the last 90 days' $money)) -Because 'the authoring-alone sentence names the authoring event and nothing else'
            $alone.Card.Text | Should -Not -BeLike '*agent interaction*'
            $alone.Card.Text | Should -Not -BeLike '*Copilot interaction*'
            $alone.Card.Savings | Should -Be 0
            $alone.Card.Confidence | Should -BeExactly 'Review'
            $alone.Card.Tier | Should -Be 2
            $alone.Card.Metadata.Count | Should -Be 0

            # beside a launch and a flow event (every family confirmed): the launches, the flow events and the authoring event, never the chat counts
            $both = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fBothChat -Confirmed $script:t4fAll3)
            Assert-CiInt $both.Seat.PpAgentInteractions 4 'PpAgentInteractions (non-vacuity: the chat counts are on the seat)'
            Assert-CiInt $both.Seat.CopilotInteractions 12 'CopilotInteractions (non-vacuity: the chat counts are on the seat)'
            (Get-AuditLogUseItem -Ctx $both.Seat -Tenant $both.Tenant) | Should -BeExactly '3 Power Apps launches, 2 flow authoring events, 1 agent authoring event and 12 Copilot interactions observed in the last 90 days' -Because 'non-vacuity: the unscoped item WOULD name the Copilot chat count (the Studio agent chat count is HELD since 2026-10-25 and is not named)'
            (Get-PowerPlatformUseClause -Ctx $both.Seat -Tenant $both.Tenant -Families @('powerapps', 'flow')).State | Should -BeExactly 'Positive' -Because 'non-vacuity: the launch is a Power Platform positive, so the both-form is the one written'
            $both.Cards.Count | Should -Be 1
            $both.Card.Text | Should -BeExactly $master.Card.Text.Replace($booking, (Get-T4FBothClosing '3 Power Apps launches, 2 flow authoring events and 1 agent authoring event observed in the last 90 days' $money)) -Because 'the both-form names the launches, the flow events and the authoring event, and nothing else'
            $both.Card.Text | Should -Not -BeLike '*agent interaction*'
            $both.Card.Text | Should -Not -BeLike '*Copilot interaction*'
            $both.Card.Savings | Should -Be 0
            $both.Card.Confidence | Should -BeExactly 'Review'
            $both.Card.Tier | Should -Be 2
            $both.Card.Metadata.Count | Should -Be 0
        }

        It '<Sku>: with every family confirmed and no coverage statement the Power Platform note is the OBSERVED one and the authoring closing follows it; with a launch and a flow event as well the closing is the three-sentence form' -ForEach @(
            @{ Sku = 'SPE_F1' }
            @{ Sku = 'DESKLESSPACK' }
        ) {
            $figure = Get-T4FFigure $Sku 'M365_F1'
            $money = Format-T4FMoney $figure
            $master = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -NoAudit)
            $booking = "$($script:t4fBooking)$money"

            # an observed zero for the two Power Platform families: the quiet twin's card is the oracle of everything but the closing sentence
            $quiet = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry @{} -Confirmed $script:t4fAll3)
            $quiet.Card.Text | Should -BeLike '*The audit log shows no Power Apps launch or flow authoring by this account in the last 90 days, but it may not cover every environment.*' -Because 'non-vacuity: the quiet twin is the observed card'
            $quiet.Card.Text.EndsWith($booking, [StringComparison]::Ordinal) | Should -BeTrue
            $observed = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -Confirmed $script:t4fAll3)
            $observed.Card.Text | Should -BeExactly $quiet.Card.Text.Replace($booking, (Get-T4FAuthoringClosing '1 agent authoring event observed in the last 90 days' $money))
            $observed.Card.Savings | Should -Be 0
            $observed.Card.Confidence | Should -BeExactly 'Review'
            $observed.Card.Metadata.Count | Should -Be 0

            # a launch, a flow event and an authoring event: the PR 2 positive note (today's wording), then the evidence, the two missing rights and the comparison, each sentence alone
            $both = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fBoth -Confirmed $script:t4fAll3)
            (Get-PowerPlatformUseClause -Ctx $both.Seat -Tenant $both.Tenant -Families @('powerapps', 'flow')).State | Should -BeExactly 'Positive' -Because 'non-vacuity: the launch is a Power Platform positive'
            $bothClosing = Get-T4FBothClosing '3 Power Apps launches, 2 flow authoring events and 1 agent authoring event observed in the last 90 days' $money
            $both.Card.Text | Should -BeExactly $master.Card.Text.Replace($booking, $bothClosing)
            $both.Card.Savings | Should -Be 0
            $both.Card.Confidence | Should -BeExactly 'Review'
            $both.Card.Tier | Should -Be 2
            $both.Card.Metadata.Count | Should -Be 0
            @($bothClosing -split '(?<=[.!?])\s+(?=[A-Z0-9])').Count | Should -Be 3 -Because 'the evidence, the rights and the comparison are three sentences, never one'

            # a launch alone is still PR 2's card (the authoring term adds nothing without an authoring event)
            $launchOnly = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fLaunch -Confirmed $script:t4fAll3)
            $launchOnly.Card.Text | Should -BeExactly $master.Card.Text.Replace($booking, "The audit log shows 3 Power Apps launches observed in the last 90 days, and F1 includes no Power Apps or Power Automate for Microsoft 365. The downgrade would otherwise save about $money/yr -- shown for comparison only and not booked here while the account's Power Platform activity stands.")
        }

        It 'a read cut short words the evidence with the partial window; the no-Teams F3 spelling quotes the delta against the no-Teams F1; a seat with no activity at all loses master''s "No activity detected" sentence (the log shows it at work)' {
            $money = Format-T4FMoney (Get-T4FFigure 'SPE_F1' 'M365_F1')
            $master = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @('SPE_F1') -Tenant (New-T4FTenant -NoAudit)
            $partial = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @('SPE_F1') -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -TenantArgs @{ Complete = $false; DaysRead = 63 })
            $partial.Card.Text | Should -BeExactly $master.Card.Text.Replace("$($script:t4fBooking)$money", (Get-T4FAuthoringClosing '1 agent authoring event observed in the collected portions of the last 90 days' $money))

            $noTeams = 'Microsoft_365_F3_EEA_(no_Teams)'
            $noTeamsF1 = 'Microsoft_365_F1_EEA_(no_Teams)'
            $noTeamsMoney = Format-T4FMoney (Get-T4FFigure $noTeams $noTeamsF1)
            $noTeamsMaster = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($noTeams) -Tenant (New-T4FTenant -NoAudit)
            $noTeamsMaster.Card.Text | Should -BeLike "*$(Resolve-SkuFriendlyName $noTeamsF1) provides calendar-only Exchange access*" -Because 'non-vacuity: the no-Teams F3 has its own F1 target'
            $noTeamsHit = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($noTeams) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring)
            $noTeamsHit.Card.Savings | Should -Be 0
            $noTeamsHit.Card.Text | Should -BeExactly $noTeamsMaster.Card.Text.Replace("$($script:t4fBooking)$noTeamsMoney", (Get-T4FAuthoringClosing '1 agent authoring event observed in the last 90 days' $noTeamsMoney))

            $fallback = ' No activity detected across any workload in the report period.'
            $quietMaster = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @('SPE_F1') -Tenant (New-T4FTenant -NoAudit) -Set @{ HasAnyActivity = $false }
            $quietMaster.Card.Text.Contains($fallback) | Should -BeTrue -Because 'non-vacuity: master claims no activity at all for this seat'
            $quietHit = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @('SPE_F1') -Tenant (New-T4FTenant -Entry $script:t4fAuthoring) -Set @{ HasAnyActivity = $false }
            $quietHit.Card.Text | Should -Not -BeLike '*No activity detected*' -Because 'the log shows an authoring event: the card cannot claim there is no activity'
            $quietHit.Card.Text | Should -BeExactly $quietMaster.Card.Text.Replace($fallback, '').Replace("$($script:t4fBooking)$money", (Get-T4FAuthoringClosing '1 agent authoring event observed in the last 90 days' $money))
            $quietHit.Card.Savings | Should -Be 0
        }

        It 'a confirmed litigation hold keeps the hold voice (the authoring sentence stays out of it), SharePoint activity keeps its evidence sentence beside the authoring closing, and the Cloud PC blocker card is reached first and does not change' {
            $money = Format-T4FMoney (Get-T4FFigure 'SPE_F1' 'M365_F1')
            $holdMaster = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @('SPE_F1') -Tenant (New-T4FTenant -NoAudit) -Set @{ IsLitigationHold = $true }
            $holdMaster.Card.Savings | Should -Be 0 -Because 'non-vacuity: the hold already zeroes master''s card'
            $holdMaster.Card.Text.EndsWith('the litigation hold blocks the swap until it is released.', [StringComparison]::Ordinal) | Should -BeTrue
            $holdHit = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @('SPE_F1') -Tenant (New-T4FTenant -Entry $script:t4fAuthoring) -Set @{ IsLitigationHold = $true }
            Assert-T4FSame $holdHit.Card $holdMaster.Card 'a confirmed authoring event beside a confirmed hold'
            $holdHit.Card.Text | Should -Not -BeLike '*audit log*'

            $spMaster = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @('SPE_F1') -Tenant (New-T4FTenant -NoAudit) -Set @{ SPTotal = 7 }
            $reduce = "A confirmed downgrade would reduce spend by $money/yr."
            $spMaster.Card.Text.EndsWith($reduce, [StringComparison]::Ordinal) | Should -BeTrue -Because 'non-vacuity: master''s card closes in the SharePoint voice'
            $spHit = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @('SPE_F1') -Tenant (New-T4FTenant -Entry $script:t4fAuthoring) -Set @{ SPTotal = 7 }
            $spHit.Card.Text | Should -BeExactly $spMaster.Card.Text.Replace($reduce, (Get-T4FAuthoringClosing '1 agent authoring event observed in the last 90 days' $money))
            $spHit.Card.Text | Should -BeLike '*SharePoint activity in the period (7 actions) suggests the user is working with content*'
            $spHit.Card.Savings | Should -Be 0

            $cpcMaster = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @('SPE_F1') -Tenant (New-T4FTenant -NoAudit) -Set @{ HasCpcEnterprise = $true }
            $cpcMaster.Card.Text | Should -BeLike '*acting on this downgrade would break the Cloud PC assignment*' -Because 'non-vacuity: the blocker card'
            $cpcHit = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @('SPE_F1') -Tenant (New-T4FTenant -Entry $script:t4fAuthoring) -Set @{ HasCpcEnterprise = $true }
            Assert-T4FSame $cpcHit.Card $cpcMaster.Card 'the Cloud PC blocker card beside a confirmed authoring event'
        }

        It '<Sku>: the controls keep master''s F1 card byte for byte -- the unconfirmed twin, agent and Copilot CHAT alone, the source''s own Power Virtual Agents plan switched off -- and a plan off on ANOTHER licence, or another plan off on the source, keeps the block' -ForEach @(
            @{ Sku = 'SPE_F1'; Plan = 'POWER_VIRTUAL_AGENTS_O365_F1' }
            @{ Sku = 'DESKLESSPACK'; Plan = 'POWER_VIRTUAL_AGENTS_O365_F1' }
        ) {
            $master = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -NoAudit)
            $master.Card.Savings | Should -BeGreaterThan 0 -Because 'non-vacuity: master books'

            $twin = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -Confirmed @())
            Assert-CiInt $twin.Seat.PpAgentAuthoringEvents 1 'PpAgentAuthoringEvents (stamped on the unconfirmed twin)'
            Assert-T4FSame $twin.Card $master.Card 'the unconfirmed twin'

            $chat = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry @{ AgentInteractions = 4; CopilotInteractions = 12; CopilotDaysActive = 5; CopilotDaysVerified = $true })
            Assert-CiInt $chat.Seat.PpAgentInteractions 4 'PpAgentInteractions'
            (Test-AuditLogHumanUse -Ctx $chat.Seat -Tenant $chat.Tenant) | Should -BeTrue -Because 'non-vacuity: the log shows use'
            Assert-T4FSame $chat.Card $master.Card 'agent and Copilot chat alone'

            $off = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -OffMap @{ $Sku = @('EXCHANGE_S_DESKLESS', $Plan) })
            (Get-LoaUserLicenseOffEntry -Ctx $off.Seat -Tenant $off.Tenant).ContainsKey($Sku) | Should -BeTrue -Because 'non-vacuity: the off map names the source'
            Assert-T4FSame $off.Card $master.Card "the plan $Plan switched off on $Sku"

            foreach ($stands in @(
                    @{ Name = 'the plan off on another licence only'; OffMap = @{ SPE_E3 = @('POWER_VIRTUAL_AGENTS_O365_P2') } }
                    @{ Name = 'another plan off on the source'; OffMap = @{ $Sku = @('EXCHANGE_S_DESKLESS') } }
                    @{ Name = 'nothing off on the source, the plan off elsewhere'; OffMap = @{ $Sku = @(); SPE_E3 = @('POWER_VIRTUAL_AGENTS_O365_P2') } })) {
                $kept = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -OffMap $stands.OffMap)
                $kept.Card.Savings | Should -Be 0 -Because "$($stands.Name): an unknown never lets the saving through"
                $kept.Card.Confidence | Should -BeExactly 'Review'
            }
        }

        It '<Sku>: the downstream row books nothing for a confirmed authoring event (Tier 2, so the full-cost fallback of Tier 1 never applies), master''s row books the F1 delta, and the released controls book it again' -ForEach @(
            @{ Sku = 'SPE_F1'; Plan = 'POWER_VIRTUAL_AGENTS_O365_F1' }
            @{ Sku = 'DESKLESSPACK'; Plan = 'POWER_VIRTUAL_AGENTS_O365_F1' }
        ) {
            $figure = Get-T4FFigure $Sku 'M365_F1'
            [decimal](Get-T4FRow -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -NoAudit)).'Estimated Annual Savings (EUR)' | Should -Be $figure -Because 'non-vacuity: master''s row'
            [decimal](Get-T4FRow -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring)).'Estimated Annual Savings (EUR)' | Should -Be 0
            [decimal](Get-T4FRow -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -OffMap @{ $Sku = @($Plan) })).'Estimated Annual Savings (EUR)' | Should -Be $figure
            [decimal](Get-T4FRow -File '265-F3ToF1Downgrade.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -Confirmed @())).'Estimated Annual Savings (EUR)' | Should -Be $figure
        }

        It 'a held VARIANT spelling is read with its OWN off entry, never with the canonical one (RV-1 twin): Microsoft_365_F3_EEA_(no_Teams) with POWER_VIRTUAL_AGENTS_O365_F1 (the plan Learn lists on its row) switched off on that spelling releases the block (master''s card); the same plan off on the canonical SPE_F1 only keeps it' {
            $held = 'Microsoft_365_F3_EEA_(no_Teams)'
            $plan = 'POWER_VIRTUAL_AGENTS_O365_F1'
            $figure = Get-T4FFigure $held 'Microsoft_365_F1_EEA_(no_Teams)'
            $money = Format-T4FMoney $figure
            $booking = "$($script:t4fBooking)$money"
            (Resolve-SkuCanonicalBase -Sku $held -SkuData $script:t4fSku) | Should -BeExactly 'SPE_F1' -Because 'non-vacuity: the canonical spelling of the held variant is another licence, and an off entry is kept per licence'
            $master = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($held) -Tenant (New-T4FTenant -NoAudit)
            $master.Card.Savings | Should -Be $figure -Because 'non-vacuity: master books the no-Teams F3 to F1 delta for this seat'
            $master.Card.Confidence | Should -BeExactly 'Medium'
            $master.Card.Text.EndsWith($booking, [StringComparison]::Ordinal) | Should -BeTrue -Because 'non-vacuity: master''s card ends in the booking voice'

            # the block: authoring confirmed, no off map
            $blocked = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($held) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring)
            (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $blocked.Seat -Tenant $blocked.Tenant -SourceSku $held) | Should -BeTrue -Because 'non-vacuity: the authoring event blocks F1 on this seat'
            $blocked.Card.Savings | Should -Be 0
            $blocked.Card.Confidence | Should -BeExactly 'Review'
            $blocked.Card.Text | Should -BeExactly $master.Card.Text.Replace($booking, (Get-T4FAuthoringClosing '1 agent authoring event observed in the last 90 days' $money))

            # the plan off on the HELD spelling: the entry is the held licence's own, the block is released, and the card is master's byte for byte
            $released = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($held) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -OffMap @{ $held = @($plan) })
            (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $released.Seat -Tenant $released.Tenant -SourceSku $held) | Should -BeFalse
            Assert-T4FSame $released.Card $master.Card 'the plan off on the held variant releases the block'

            # the same plan off on the CANONICAL spelling only: this seat holds the variant, so the entry is another licence's and the block stands
            $other = Get-T4FRun -File '265-F3ToF1Downgrade.ps1' -Skus @($held) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -OffMap @{ 'SPE_F1' = @($plan) })
            (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $other.Seat -Tenant $other.Tenant -SourceSku $held) | Should -BeTrue
            (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $other.Seat -Tenant $other.Tenant -SourceSku 'SPE_F1') | Should -BeFalse -Because 'non-vacuity: the entry is the canonical licence''s own, so a reader asked with the canonical spelling WOULD release'
            Assert-T4FSame $other.Card $blocked.Card 'the plan off on the canonical SPE_F1 only keeps the block'
        }
    }

    Context '081 -- a confirmed authoring event sends the seat to the F3 target the file already resolves for a launch or a mail read, in all three F1 arms' {
        It '<Arm> arm, <Sku>: authoring (the copilot family alone, then every family) is, text and figure, the card a confirmed launch writes and master writes for a mail read; the F1 card is master''s for the seat with no audit data' -ForEach @(
            foreach ($armName in @('booked', 'hold', 'hedge')) {
                @{ Arm = $armName; Sku = 'O365_BUSINESS_ESSENTIALS' }
                @{ Arm = $armName; Sku = 'STANDARDPACK' }
            }
        ) {
            $switches = @{ ExoUnverified = ($Arm -eq 'hold'); AppsUnmeasured = ($Arm -eq 'hedge') }
            # Register item 35: with Exchange Online not read, F1 is named only where a full mailbox stays on the account.
            $armSkus = if ($Arm -eq 'hold') { @($Sku, 'EXCHANGESTANDARD') } else { @($Sku) }
            $master = Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus $armSkus -Tenant (New-T4FTenant -NoAudit @switches)
            $master.Card.Text | Should -BeLike '*Microsoft 365 F1 (*' -Because 'non-vacuity: master offers F1 to this seat'
            $reads = Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus $armSkus -Tenant (New-T4FTenant -NoAudit @switches) -Set @{ EmailRead = 25 }
            $reads.Card.Text | Should -BeLike '*Office 365 F3 (*' -Because 'non-vacuity: a mail read is what sends master''s seat to F3'
            $launch = Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus $armSkus -Tenant (New-T4FTenant -Entry $script:t4fLaunch -Confirmed @('powerapps') @switches)
            Assert-T4FSame $launch.Card $reads.Card 'a confirmed launch against a mail read'

            $f1Figure = Get-T4FFigure $Sku 'M365_F1'
            $f3Figure = Get-T4FFigure $Sku 'DESKLESSPACK'
            $f3Figure | Should -BeLessThan $f1Figure -Because 'non-vacuity: the fall-back moves the row down'
            foreach ($confirmed in @(@('copilot'), $script:t4fAll3)) {
                $hit = Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus $armSkus -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -Confirmed $confirmed @switches)
                Assert-CiInt $hit.Seat.PpAgentAuthoringEvents 1 'PpAgentAuthoringEvents'
                (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $hit.Seat -Tenant $hit.Tenant -SourceSku $Sku) | Should -BeTrue -Because 'non-vacuity: the reader blocks this seat'
                $hit.Cards.Count | Should -Be 1
                Assert-T4FSame $hit.Card $launch.Card "authoring against a launch, $($confirmed -join '+') confirmed"
                $hit.Card.Tier | Should -Be 2
                $hit.Card.Text | Should -Not -BeLike '*Microsoft 365 F1*'
                $hit.Card.Text | Should -Not -BeLike '*Power Apps*' -Because 'the F3 arms carry no Power Platform sentence'
                $hit.Card.Text | Should -Not -BeLike '*audit log*' -Because 'the F3 arms carry no audit sentence either: the authoring is no premise of this card'
                if ($Arm -eq 'booked') {
                    $hit.Card.Savings | Should -Be $f3Figure -Because 'the F3 saving is booked, never zeroed'
                    $hit.Card.Confidence | Should -BeExactly 'Medium'
                }
                else {
                    $hit.Card.Savings | Should -Be 0
                    $hit.Card.Confidence | Should -BeExactly 'Review'
                }
            }
        }

        It '<Sku>: the controls keep master''s F1 card byte for byte (the unconfirmed twin, agent and Copilot chat alone, the source''s own plan switched off); a plan off elsewhere or another plan off on the source keeps the F3 fall-back' -ForEach @(
            @{ Sku = 'O365_BUSINESS_ESSENTIALS'; Plan = 'POWER_VIRTUAL_AGENTS_O365_P1' }
            @{ Sku = 'STANDARDPACK'; Plan = 'POWER_VIRTUAL_AGENTS_O365_P1' }
        ) {
            $master = Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -NoAudit)
            $master.Card.Savings | Should -Be (Get-T4FFigure $Sku 'M365_F1') -Because 'non-vacuity: master books the F1 delta'
            $f3Card = Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fLaunch -Confirmed @('powerapps'))

            $twin = Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -Confirmed @())
            Assert-CiInt $twin.Seat.PpAgentAuthoringEvents 1 'PpAgentAuthoringEvents (stamped on the unconfirmed twin)'
            Assert-T4FSame $twin.Card $master.Card 'the unconfirmed twin'
            $chat = Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry @{ AgentInteractions = 4; CopilotInteractions = 12; CopilotDaysActive = 5; CopilotDaysVerified = $true })
            (Test-AuditLogHumanUse -Ctx $chat.Seat -Tenant $chat.Tenant) | Should -BeTrue -Because 'non-vacuity: the log shows use'
            Assert-T4FSame $chat.Card $master.Card 'agent and Copilot chat alone'
            $off = Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -OffMap @{ $Sku = @($Plan) })
            Assert-T4FSame $off.Card $master.Card "the plan $Plan switched off on $Sku"
            foreach ($stands in @(
                    @{ Name = 'the plan off on another licence only'; OffMap = @{ SPE_E3 = @('POWER_VIRTUAL_AGENTS_O365_P2') } }
                    @{ Name = 'another plan off on the source'; OffMap = @{ $Sku = @('EXCHANGE_S_ENTERPRISE') } })) {
                $kept = Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -OffMap $stands.OffMap)
                Assert-T4FSame $kept.Card $f3Card.Card "$($stands.Name): the block stands, the F3 card is written"
            }
        }

        It 'the fall-back goes through the file''s own F3 resolution: a Business Basic (no Teams) seat, whose no-Teams F3 costs MORE than the source, gets NO card on a confirmed authoring event -- exactly as for a launch and a mail read -- where its F1 card books on master; the downstream rows follow' {
            $source = 'Microsoft_365_Business_Basic_EEA_(no_Teams)'
            [decimal](Get-SkuMonthlyPrice 'Microsoft_365_F3_EEA_(no_Teams)') | Should -BeGreaterThan ([decimal](Get-SkuMonthlyPrice $source)) -Because 'non-vacuity: this F3 price inverts against its source'
            $master = Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus @($source) -Tenant (New-T4FTenant -NoAudit)
            $master.Card.Savings | Should -Be (Get-T4FFigure $source 'Microsoft_365_F1_EEA_(no_Teams)') -Because 'non-vacuity: master books the no-Teams F1 delta'
            (Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus @($source) -Tenant (New-T4FTenant -NoAudit) -Set @{ EmailRead = 25 }).Cards.Count | Should -Be 0 -Because 'a mail read already ends in the silent price guard'
            (Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus @($source) -Tenant (New-T4FTenant -Entry $script:t4fLaunch -Confirmed @('powerapps'))).Cards.Count | Should -Be 0
            (Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus @($source) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring)).Cards.Count | Should -Be 0 -Because 'the F3 target is resolved as it is for a mail read, and this price guard is silent'
            (Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus @($source) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -Confirmed @())).Cards.Count | Should -Be 1 -Because 'the unconfirmed twin is master''s F1 card'
        }

        It '<Sku>: the downstream row books the F3 saving for a confirmed authoring event -- the launch case''s row -- below master''s F1 row, and the released controls book the F1 delta again' -ForEach @(
            @{ Sku = 'O365_BUSINESS_ESSENTIALS'; Plan = 'POWER_VIRTUAL_AGENTS_O365_P1' }
            @{ Sku = 'STANDARDPACK'; Plan = 'POWER_VIRTUAL_AGENTS_O365_P1' }
        ) {
            $f1Row = [decimal](Get-T4FRow -File '081-BusinessToFrontline.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -NoAudit)).'Estimated Annual Savings (EUR)'
            $launchRow = [decimal](Get-T4FRow -File '081-BusinessToFrontline.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fLaunch -Confirmed @('powerapps'))).'Estimated Annual Savings (EUR)'
            $f1Row | Should -Be (Get-T4FFigure $Sku 'M365_F1') -Because 'non-vacuity: master''s row is the F1 delta'
            $launchRow | Should -Be (Get-T4FFigure $Sku 'DESKLESSPACK')
            [decimal](Get-T4FRow -File '081-BusinessToFrontline.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring)).'Estimated Annual Savings (EUR)' | Should -Be $launchRow
            [decimal](Get-T4FRow -File '081-BusinessToFrontline.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -OffMap @{ $Sku = @($Plan) })).'Estimated Annual Savings (EUR)' | Should -Be $f1Row
            [decimal](Get-T4FRow -File '081-BusinessToFrontline.ps1' -Skus @($Sku) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -Confirmed @())).'Estimated Annual Savings (EUR)' | Should -Be $f1Row
        }

        It 'a held VARIANT spelling is read with its OWN off entry, never with the canonical one (RV-1, third consumer): Office_365_E1_(no_Teams) with POWER_VIRTUAL_AGENTS_O365_P1 (the plan Learn lists on its row) switched off on that spelling releases the block (master''s F1 card); the same plan off on the canonical STANDARDPACK only keeps it (no card: the no-Teams F3 price-inverts)' {
            $held = 'Office_365_E1_(no_Teams)'
            $plan = 'POWER_VIRTUAL_AGENTS_O365_P1'
            (Resolve-SkuCanonicalBase -Sku $held -SkuData $script:t4fSku) | Should -BeExactly 'STANDARDPACK' -Because 'non-vacuity: the canonical spelling of the held variant is another licence, and an off entry is kept per licence'
            [decimal](Get-SkuMonthlyPrice 'Office_365_F3_EEA_(no_Teams)') | Should -BeGreaterThan ([decimal](Get-SkuMonthlyPrice $held)) -Because 'non-vacuity: the no-Teams F3 price-inverts against this source, so the fall-back card is silent (the file''s own price guard)'
            $master = Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus @($held) -Tenant (New-T4FTenant -NoAudit)
            $master.Card.Savings | Should -Be (Get-T4FFigure $held 'Microsoft_365_F1_EEA_(no_Teams)') -Because 'non-vacuity: master books the no-Teams F1 delta for this seat'
            (Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus @($held) -Tenant (New-T4FTenant -Entry $script:t4fLaunch -Confirmed @('powerapps'))).Cards.Count | Should -Be 0 -Because 'non-vacuity: a launch already ends in the silent price guard on this seat'

            # the block: authoring confirmed, no off map -- no card
            $blocked = Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus @($held) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring)
            (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $blocked.Seat -Tenant $blocked.Tenant -SourceSku $held) | Should -BeTrue -Because 'non-vacuity: the authoring event blocks F1 on this seat'
            $blocked.Cards.Count | Should -Be 0

            # the plan off on the HELD spelling releases the block: master's F1 card byte for byte
            $released = Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus @($held) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -OffMap @{ $held = @($plan) })
            (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $released.Seat -Tenant $released.Tenant -SourceSku $held) | Should -BeFalse
            Assert-T4FSame $released.Card $master.Card 'the plan off on the held variant releases the block'

            # the same plan off on the CANONICAL spelling only: the entry is another licence's, the block stands, no card
            $other = Get-T4FRun -File '081-BusinessToFrontline.ps1' -Skus @($held) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -OffMap @{ 'STANDARDPACK' = @($plan) })
            (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $other.Seat -Tenant $other.Tenant -SourceSku $held) | Should -BeTrue
            (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $other.Seat -Tenant $other.Tenant -SourceSku 'STANDARDPACK') | Should -BeFalse -Because 'non-vacuity: the entry is the canonical licence''s own, so a reader asked with the canonical spelling WOULD release'
            $other.Cards.Count | Should -Be 0
        }
    }

    Context '080 -- a confirmed authoring event sends the Microsoft 365 E3 seat to the F3 target the file already resolves for a launch or a mail read' {
        It '<Source>, <Arm> arm: authoring (the copilot family alone, then every family) is, text and figure, the card a confirmed launch writes and master writes for a mail read; the F1 card is master''s for the seat with no audit data' -ForEach @(
            @{ Source = 'SPE_E3'; Arm = 'booked'; F3 = 'SPE_F1'; F1 = 'M365_F1' }
            @{ Source = 'SPE_E3'; Arm = 'hold'; F3 = 'SPE_F1'; F1 = 'M365_F1' }
            @{ Source = 'Microsoft_365_E3_(no_Teams)'; Arm = 'booked'; F3 = 'Microsoft_365_F3_EEA_(no_Teams)'; F1 = 'Microsoft_365_F1_EEA_(no_Teams)' }
        ) {
            $switches = @{ ExoUnverified = ($Arm -eq 'hold') }
            # Register item 35: with Exchange Online not read, F1 is named only where a full mailbox stays on the account.
            $armSkus = if ($Arm -eq 'hold') { @($Source, 'EXCHANGESTANDARD') } else { @($Source) }
            $master = Get-T4FRun -File '080-FrontlinePipeline.ps1' -Skus $armSkus -Tenant (New-T4FTenant -NoAudit @switches)
            $master.Card.Text | Should -BeLike "*A downgrade to $(Resolve-SkuFriendlyName $F1) (*" -Because 'non-vacuity: master offers F1 to this seat'
            $reads = Get-T4FRun -File '080-FrontlinePipeline.ps1' -Skus $armSkus -Tenant (New-T4FTenant -NoAudit @switches) -Set @{ EmailRead = 25 }
            $reads.Card.Text | Should -BeLike "*A downgrade to $(Resolve-SkuFriendlyName $F3) (*" -Because 'non-vacuity: a mail read is what sends master''s seat to F3'
            $launch = Get-T4FRun -File '080-FrontlinePipeline.ps1' -Skus $armSkus -Tenant (New-T4FTenant -Entry $script:t4fLaunch -Confirmed @('powerapps') @switches)
            Assert-T4FSame $launch.Card $reads.Card 'a confirmed launch against a mail read'

            $f1Figure = Get-T4FFigure $Source $F1
            $f3Figure = Get-T4FFigure $Source $F3
            $f3Figure | Should -BeLessThan $f1Figure -Because 'non-vacuity: the fall-back moves the row down'
            foreach ($confirmed in @(@('copilot'), $script:t4fAll3)) {
                $hit = Get-T4FRun -File '080-FrontlinePipeline.ps1' -Skus $armSkus -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -Confirmed $confirmed @switches)
                Assert-CiInt $hit.Seat.PpAgentAuthoringEvents 1 'PpAgentAuthoringEvents'
                (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $hit.Seat -Tenant $hit.Tenant -SourceSku $Source) | Should -BeTrue -Because 'non-vacuity: the reader blocks this seat'
                $hit.Cards.Count | Should -Be 1
                Assert-T4FSame $hit.Card $launch.Card "authoring against a launch, $($confirmed -join '+') confirmed"
                $hit.Card.Tier | Should -Be 2
                $hit.Card.Text | Should -Not -BeLike "*$(Resolve-SkuFriendlyName $F1)*"
                $hit.Card.Text | Should -Not -BeLike '*NO Power Apps/Automate rights*' -Because 'the F3 arms carry no Power Platform sentence'
                $hit.Card.Text | Should -Not -BeLike '*audit log*' -Because 'the F3 arms carry no audit sentence either: the authoring is no premise of this card'
                if ($Arm -eq 'booked') {
                    $hit.Card.Savings | Should -Be $f3Figure -Because 'the F3 saving is booked, never zeroed'
                    $hit.Card.Confidence | Should -BeExactly 'Medium'
                }
                else {
                    $hit.Card.Savings | Should -Be 0
                    $hit.Card.Confidence | Should -BeExactly 'Review'
                }
            }
        }

        It 'the controls keep master''s F1 card byte for byte (the unconfirmed twin, agent and Copilot chat alone, the source''s own Power Virtual Agents plan switched off); a plan off elsewhere or another plan off on the source keeps the F3 fall-back' {
            $source = 'SPE_E3'
            $master = Get-T4FRun -File '080-FrontlinePipeline.ps1' -Skus @($source) -Tenant (New-T4FTenant -NoAudit)
            $master.Card.Savings | Should -Be (Get-T4FFigure $source 'M365_F1') -Because 'non-vacuity: master books the F1 delta'
            $f3Card = Get-T4FRun -File '080-FrontlinePipeline.ps1' -Skus @($source) -Tenant (New-T4FTenant -Entry $script:t4fLaunch -Confirmed @('powerapps'))

            $twin = Get-T4FRun -File '080-FrontlinePipeline.ps1' -Skus @($source) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -Confirmed @())
            Assert-CiInt $twin.Seat.PpAgentAuthoringEvents 1 'PpAgentAuthoringEvents (stamped on the unconfirmed twin)'
            Assert-T4FSame $twin.Card $master.Card 'the unconfirmed twin'
            $chat = Get-T4FRun -File '080-FrontlinePipeline.ps1' -Skus @($source) -Tenant (New-T4FTenant -Entry @{ AgentInteractions = 4; CopilotInteractions = 12; CopilotDaysActive = 5; CopilotDaysVerified = $true })
            (Test-AuditLogHumanUse -Ctx $chat.Seat -Tenant $chat.Tenant) | Should -BeTrue -Because 'non-vacuity: the log shows use'
            Assert-T4FSame $chat.Card $master.Card 'agent and Copilot chat alone'
            $off = Get-T4FRun -File '080-FrontlinePipeline.ps1' -Skus @($source) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -OffMap @{ $source = @('POWER_VIRTUAL_AGENTS_O365_P2') })
            Assert-T4FSame $off.Card $master.Card 'the plan POWER_VIRTUAL_AGENTS_O365_P2 switched off on SPE_E3'
            foreach ($stands in @(
                    @{ Name = 'the plan off on another licence only'; OffMap = @{ SPE_F1 = @('POWER_VIRTUAL_AGENTS_O365_F1') } }
                    @{ Name = 'another plan off on the source'; OffMap = @{ $source = @('EXCHANGE_S_ENTERPRISE') } })) {
                $kept = Get-T4FRun -File '080-FrontlinePipeline.ps1' -Skus @($source) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -OffMap $stands.OffMap)
                Assert-T4FSame $kept.Card $f3Card.Card "$($stands.Name): the block stands, the F3 card is written"
            }
        }

        It 'the downstream row books the F3 saving for a confirmed authoring event -- the launch case''s row -- below master''s F1 row, and the released controls book the F1 delta again' {
            $source = 'SPE_E3'
            $f1Row = [decimal](Get-T4FRow -File '080-FrontlinePipeline.ps1' -Skus @($source) -Tenant (New-T4FTenant -NoAudit)).'Estimated Annual Savings (EUR)'
            $launchRow = [decimal](Get-T4FRow -File '080-FrontlinePipeline.ps1' -Skus @($source) -Tenant (New-T4FTenant -Entry $script:t4fLaunch -Confirmed @('powerapps'))).'Estimated Annual Savings (EUR)'
            $f1Row | Should -Be (Get-T4FFigure $source 'M365_F1') -Because 'non-vacuity: master''s row is the F1 delta'
            $launchRow | Should -Be (Get-T4FFigure $source 'SPE_F1')
            [decimal](Get-T4FRow -File '080-FrontlinePipeline.ps1' -Skus @($source) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring)).'Estimated Annual Savings (EUR)' | Should -Be $launchRow
            [decimal](Get-T4FRow -File '080-FrontlinePipeline.ps1' -Skus @($source) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -OffMap @{ $source = @('POWER_VIRTUAL_AGENTS_O365_P2') })).'Estimated Annual Savings (EUR)' | Should -Be $f1Row
            [decimal](Get-T4FRow -File '080-FrontlinePipeline.ps1' -Skus @($source) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -Confirmed @())).'Estimated Annual Savings (EUR)' | Should -Be $f1Row
        }

        It 'a held VARIANT spelling is read with its OWN off entry, never with the canonical one (RV-1): Microsoft_365_E3_(no_Teams) with POWER_VIRTUAL_AGENTS_O365_P2 (the plan Learn lists on its row) switched off on that spelling releases the block (master''s F1 card); the same plan off on the canonical SPE_E3 only keeps the F3 fall-back' {
            $held = 'Microsoft_365_E3_(no_Teams)'
            $plan = 'POWER_VIRTUAL_AGENTS_O365_P2'
            (Resolve-SkuCanonicalBase -Sku $held -SkuData $script:t4fSku) | Should -BeExactly 'SPE_E3' -Because 'non-vacuity: the canonical spelling of the held variant is another licence, and an off entry is kept per licence'
            $master = Get-T4FRun -File '080-FrontlinePipeline.ps1' -Skus @($held) -Tenant (New-T4FTenant -NoAudit)
            $master.Card.Savings | Should -Be (Get-T4FFigure $held 'Microsoft_365_F1_EEA_(no_Teams)') -Because 'non-vacuity: master books the no-Teams F1 delta for this seat'
            $launch = Get-T4FRun -File '080-FrontlinePipeline.ps1' -Skus @($held) -Tenant (New-T4FTenant -Entry $script:t4fLaunch -Confirmed @('powerapps'))
            $launch.Card.Savings | Should -Be (Get-T4FFigure $held 'Microsoft_365_F3_EEA_(no_Teams)') -Because 'non-vacuity: the launch case is the F3 fall-back card'
            $launch.Card.Savings | Should -Not -Be $master.Card.Savings

            # the block: authoring confirmed, no off map -- the F3 fall-back, exactly the launch case's card
            $blocked = Get-T4FRun -File '080-FrontlinePipeline.ps1' -Skus @($held) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring)
            (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $blocked.Seat -Tenant $blocked.Tenant -SourceSku $held) | Should -BeTrue -Because 'non-vacuity: the authoring event blocks F1 on this seat'
            Assert-T4FSame $blocked.Card $launch.Card 'authoring on the no-Teams variant: the F3 fall-back, as on a launch'

            # the plan off on the HELD spelling: the entry is the held licence's own, the block is released, and the card is master's F1 card byte for byte
            $released = Get-T4FRun -File '080-FrontlinePipeline.ps1' -Skus @($held) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -OffMap @{ $held = @($plan) })
            (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $released.Seat -Tenant $released.Tenant -SourceSku $held) | Should -BeFalse
            Assert-T4FSame $released.Card $master.Card 'the plan off on the held variant releases the block'

            # the same plan off on the CANONICAL spelling only: this seat holds the variant, so the entry is another licence's and the F3 fall-back stands
            $other = Get-T4FRun -File '080-FrontlinePipeline.ps1' -Skus @($held) -Tenant (New-T4FTenant -Entry $script:t4fAuthoring -OffMap @{ 'SPE_E3' = @($plan) })
            (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $other.Seat -Tenant $other.Tenant -SourceSku $held) | Should -BeTrue
            (Test-AuditLogAgentAuthoringBlocksF1 -Ctx $other.Seat -Tenant $other.Tenant -SourceSku 'SPE_E3') | Should -BeFalse -Because 'non-vacuity: the entry is the canonical licence''s own, so a reader asked with the canonical spelling WOULD release'
            Assert-T4FSame $other.Card $launch.Card 'the plan off on the canonical SPE_E3 only keeps the F3 fall-back'
        }
    }

    Context 'Get-AuditLogF1RightsItem -- the evidence a card about F1 may name is Power Apps launches, flow authoring events and agent AUTHORING events, never agent or Copilot chat (fix round, 2026-10-24)' {
        It '<Name>: the phrase and the -AuthoringOnly phrase are exactly what the F1 rights concern' -ForEach @(
            @{ Name = 'authoring alone'; Entry = @{ AgentAuthoringEvents = 1 }; Confirmed = @('copilot'); TenantArgs = @{}; Expected = '1 agent authoring event observed in the last 90 days'; ExpectedAuthoring = '1 agent authoring event observed in the last 90 days' }
            @{ Name = 'authoring with agent and Copilot interactions also present'; Entry = @{ AgentAuthoringEvents = 1; AgentInteractions = 4; CopilotInteractions = 12 }; Confirmed = @('copilot'); TenantArgs = @{}; Expected = '1 agent authoring event observed in the last 90 days'; ExpectedAuthoring = '1 agent authoring event observed in the last 90 days' }
            @{ Name = 'a launch, a flow event and an authoring event'; Entry = @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentAuthoringEvents = 1 }; Confirmed = @('powerapps', 'flow', 'copilot'); TenantArgs = @{}; Expected = '3 Power Apps launches, 2 flow authoring events and 1 agent authoring event observed in the last 90 days'; ExpectedAuthoring = '1 agent authoring event observed in the last 90 days' }
            @{ Name = 'a launch, a flow event and an authoring event with agent and Copilot interactions also present'; Entry = @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentAuthoringEvents = 1; AgentInteractions = 4; CopilotInteractions = 12 }; Confirmed = @('powerapps', 'flow', 'copilot'); TenantArgs = @{}; Expected = '3 Power Apps launches, 2 flow authoring events and 1 agent authoring event observed in the last 90 days'; ExpectedAuthoring = '1 agent authoring event observed in the last 90 days' }
            @{ Name = 'a launch alone'; Entry = @{ AppLaunches = 3; AppsDistinct = 1 }; Confirmed = @('powerapps', 'flow', 'copilot'); TenantArgs = @{}; Expected = '3 Power Apps launches observed in the last 90 days'; ExpectedAuthoring = '' }
            @{ Name = 'a flow event alone'; Entry = @{ FlowAuthoringEvents = 2 }; Confirmed = @('powerapps', 'flow', 'copilot'); TenantArgs = @{}; Expected = '2 flow authoring events observed in the last 90 days'; ExpectedAuthoring = '' }
            @{ Name = 'agent and Copilot interactions alone: chat is no reason'; Entry = @{ AgentInteractions = 4; CopilotInteractions = 12 }; Confirmed = @('powerapps', 'flow', 'copilot'); TenantArgs = @{}; Expected = ''; ExpectedAuthoring = '' }
            @{ Name = 'a read cut short words the partial window'; Entry = @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentAuthoringEvents = 1; AgentInteractions = 4; CopilotInteractions = 12 }; Confirmed = @('powerapps', 'flow', 'copilot'); TenantArgs = @{ Complete = $false; DaysRead = 63 }; Expected = '3 Power Apps launches, 2 flow authoring events and 1 agent authoring event observed in the collected portions of the last 90 days'; ExpectedAuthoring = '1 agent authoring event observed in the collected portions of the last 90 days' }
            @{ Name = 'nothing confirmed: every count stays out'; Entry = @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentAuthoringEvents = 1; AgentInteractions = 4; CopilotInteractions = 12 }; Confirmed = @(); TenantArgs = @{}; Expected = ''; ExpectedAuthoring = '' }
            @{ Name = 'the copilot family confirmed alone: the launch and the flow event of unconfirmed families stay out'; Entry = @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentAuthoringEvents = 1; AgentInteractions = 4; CopilotInteractions = 12 }; Confirmed = @('copilot'); TenantArgs = @{}; Expected = '1 agent authoring event observed in the last 90 days'; ExpectedAuthoring = '1 agent authoring event observed in the last 90 days' }
            @{ Name = 'a collection that is not loaded'; Entry = @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentAuthoringEvents = 1 }; Confirmed = @('powerapps', 'flow', 'copilot'); TenantArgs = @{ Loaded = $false }; Expected = ''; ExpectedAuthoring = '' }
            @{ Name = 'a measured zero is no positive'; Entry = @{ AgentAuthoringEvents = 0; AgentInteractions = 4 }; Confirmed = @('powerapps', 'flow', 'copilot'); TenantArgs = @{}; Expected = ''; ExpectedAuthoring = '' }
        ) {
            $tenant = New-T4FTenant -Entry $Entry -Confirmed $Confirmed -TenantArgs $TenantArgs
            $seat = New-T4FSeat -Skus @('SPE_F1')
            Set-AuditLogContextFields -Ctx $seat -Upn $script:ciUpn -Tenant $tenant
            $item = Get-AuditLogF1RightsItem -Ctx $seat -Tenant $tenant
            $authoringItem = Get-AuditLogF1RightsItem -Ctx $seat -Tenant $tenant -AuthoringOnly
            $item | Should -BeOfType ([string]) -Because 'a real string on every path, never $null'
            $authoringItem | Should -BeOfType ([string])
            $item | Should -BeExactly $Expected
            $authoringItem | Should -BeExactly $ExpectedAuthoring
            # the reader adds nothing of its own: it is the use item asked for exactly the metrics the F1 rights concern
            $item | Should -BeExactly (Get-AuditLogUseItem -Ctx $seat -Tenant $tenant -Metrics @('PpAppLaunches', 'PpFlowAuthoringEvents', 'PpAgentAuthoringEvents'))
            $authoringItem | Should -BeExactly (Get-AuditLogUseItem -Ctx $seat -Tenant $tenant -Metrics @('PpAgentAuthoringEvents'))
            # chat is never named, whatever else the seat holds
            foreach ($phrase in @($item, $authoringItem)) {
                $phrase | Should -Not -BeLike '*agent interaction*'
                $phrase | Should -Not -BeLike '*Copilot interaction*'
            }
        }

        It 'non-vacuity: on a seat that holds chat counts the copilot family WOULD name them -- the very phrase the reader must not write' {
            $tenant = New-T4FTenant -Entry @{ AgentAuthoringEvents = 1; AgentInteractions = 4; CopilotInteractions = 12 } -Confirmed @('copilot')
            $seat = New-T4FSeat -Skus @('SPE_F1')
            Set-AuditLogContextFields -Ctx $seat -Upn $script:ciUpn -Tenant $tenant
            Assert-CiInt $seat.PpAgentAuthoringEvents 1 'PpAgentAuthoringEvents'
            Assert-CiInt $seat.PpAgentInteractions 4 'PpAgentInteractions'
            Assert-CiInt $seat.CopilotInteractions 12 'CopilotInteractions'
            (Get-AuditLogUseItem -Ctx $seat -Tenant $tenant -Families @('copilot')) | Should -BeExactly '1 agent authoring event and 12 Copilot interactions observed in the last 90 days' -Because 'the Copilot chat count is named; the Studio agent chat count (4) is HELD since 2026-10-25 and is not'
            (Get-AuditLogUseItem -Ctx $seat -Tenant $tenant) | Should -BeExactly '1 agent authoring event and 12 Copilot interactions observed in the last 90 days' -Because 'the same for the unscoped phrase'
            (Get-AuditLogF1RightsItem -Ctx $seat -Tenant $tenant) | Should -BeExactly '1 agent authoring event observed in the last 90 days'
            (Get-AuditLogF1RightsItem -Ctx $seat -Tenant $tenant -AuthoringOnly) | Should -BeExactly '1 agent authoring event observed in the last 90 days'
        }

        It 'counts put on the context by hand count for nothing without a loaded collection, a profile table and a confirmed family: <Name>' -ForEach @(
            @{ Name = 'an unloaded collection'; Tenant = @{ AuditLogLoaded = $false; AuditLogProfile = @{}; AuditLogConfirmedFamilies = [string[]]@('powerapps', 'flow', 'copilot') } }
            @{ Name = 'a loaded collection whose profile is no table'; Tenant = @{ AuditLogLoaded = $true; AuditLogProfile = 'not a table'; AuditLogConfirmedFamilies = [string[]]@('powerapps', 'flow', 'copilot') } }
            @{ Name = 'a loaded collection with no family confirmed'; Tenant = @{ AuditLogLoaded = $true; AuditLogProfile = @{}; AuditLogConfirmedFamilies = [string[]]@() } }
            @{ Name = 'a loaded flag that is the text true, not a real boolean'; Tenant = @{ AuditLogLoaded = 'true'; AuditLogProfile = @{}; AuditLogConfirmedFamilies = [string[]]@('powerapps', 'flow', 'copilot') } }
            @{ Name = 'a tenant without any audit-log key'; Tenant = @{} }
        ) {
            $seat = New-T4FSeat -Skus @('SPE_F1')
            $seat.PpAppLaunches = 3
            $seat.PpFlowAuthoringEvents = 2
            $seat.PpAgentAuthoringEvents = 1
            $seat.PpAgentInteractions = 4
            $seat.CopilotInteractions = 12
            $control = New-T4FTenant -Entry @{} -Confirmed $script:t4fAll3
            (Get-AuditLogF1RightsItem -Ctx $seat -Tenant $control) | Should -BeExactly '3 Power Apps launches, 2 flow authoring events and 1 agent authoring event observed in the last 90 days' -Because 'CONTROL: the same context under a loaded collection with a profile table and the families confirmed names the three counts, so the empty answers below come from the tenant alone'
            (Get-AuditLogF1RightsItem -Ctx $seat -Tenant $Tenant) | Should -BeExactly ''
            (Get-AuditLogF1RightsItem -Ctx $seat -Tenant $Tenant -AuthoringOnly) | Should -BeExactly ''
        }

        It 'fails closed: a null context, a null tenant and a tenant that is no table give the empty text (a real string), never a throw' {
            $tenant = New-T4FTenant -Entry $script:t4fBothChat -Confirmed $script:t4fAll3
            $seat = New-T4FSeat -Skus @('SPE_F1')
            Set-AuditLogContextFields -Ctx $seat -Upn $script:ciUpn -Tenant $tenant
            (Get-AuditLogF1RightsItem -Ctx $seat -Tenant $tenant) | Should -Not -BeNullOrEmpty -Because 'non-vacuity: this seat and tenant do give a phrase'
            foreach ($case in @(
                    @{ What = 'a null context'; Ctx = $null; Tenant = $tenant }
                    @{ What = 'a null tenant'; Ctx = $seat; Tenant = $null }
                    @{ What = 'a text for a tenant'; Ctx = $seat; Tenant = 'tenant' }
                    @{ What = 'an array for a tenant'; Ctx = $seat; Tenant = @($tenant) })) {
                foreach ($authoringOnly in @($false, $true)) {
                    $answer = if ($authoringOnly) { Get-AuditLogF1RightsItem -Ctx $case.Ctx -Tenant $case.Tenant -AuthoringOnly } else { Get-AuditLogF1RightsItem -Ctx $case.Ctx -Tenant $case.Tenant }
                    $answer | Should -BeOfType ([string]) -Because "$($case.What), AuthoringOnly $authoringOnly"
                    $answer | Should -BeExactly '' -Because "$($case.What), AuthoringOnly $authoringOnly"
                }
            }
        }

        It 'is exported, takes -Ctx, -Tenant and a [switch] -AuthoringOnly and declares a [string] answer' {
            (Get-Module Helpers).ExportedFunctions.Keys | Should -Contain 'Get-AuditLogF1RightsItem'
            $command = Get-Command Get-AuditLogF1RightsItem
            (@($command.Parameters.Keys | Where-Object { $_ -notin [System.Management.Automation.PSCmdlet]::CommonParameters } | Sort-Object) -join ',') | Should -BeExactly 'AuthoringOnly,Ctx,Tenant'
            $command.Parameters['AuthoringOnly'].SwitchParameter | Should -BeTrue
            $command.OutputType.Type | Should -Be ([string])
        }
    }
}
